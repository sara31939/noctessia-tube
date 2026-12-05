import io
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
import zipfile

from build_ios import (
    LOAD_DYLIB, LOCAL_SUBSTRATE, SUBSTRATE, TWEAK,
    assemble, commands, dylib_name, patch_app, patch_tweak,
)


def dylib_command(path):
    size = (24 + len(path) + 8) & ~7
    return struct.pack("<6I", LOAD_DYLIB, size, 24, 0, 0, 0) + path.ljust(size - 24, b"\0")


def fixture(executable=True, encrypted=False, section_offset=512):
    if executable:
        segment = bytearray(152)
        struct.pack_into("<II", segment, 0, 0x19, len(segment))
        struct.pack_into("<I", segment, 64, 1)
        struct.pack_into("<I", segment, 120, section_offset)
        entries = [segment, struct.pack("<6I", 0x2C, 24, 0, 0, int(encrypted), 0)]
    else:
        entries = [dylib_command(SUBSTRATE)]
    header = struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2 if executable else 6,
                         len(entries), sum(map(len, entries)), 0, 0)
    return (header + b"".join(entries)).ljust(512, b"\0") + b"section content"


class IOSBuilderTests(unittest.TestCase):
    def test_executable_preserves_sections(self):
        executable = io.BytesIO(fixture())
        patch_app(executable)
        executable.seek(0)
        _, _, entries = commands(executable, 2)
        self.assertEqual(dylib_name(entries[-1][2])[2], TWEAK)
        self.assertEqual(executable.getvalue()[512:], b"section content")
        executable.seek(0)
        with self.assertRaisesRegex(ValueError, "組み込み済み"):
            patch_app(executable)

    def test_encryption_and_insufficient_padding_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "暗号化"):
            patch_app(io.BytesIO(fixture(encrypted=True)))
        with self.assertRaisesRegex(ValueError, "領域"):
            patch_app(io.BytesIO(fixture(section_offset=220)))

    def test_ipa_assembly_keeps_base_and_installs_dependencies(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            base, output, payload = root / "base.ipa", root / "built.ipa", root / "payload"
            runtime = payload / "Frameworks/CydiaSubstrate.framework"
            resources = payload / "YTLite.bundle"
            runtime.mkdir(parents=True)
            resources.mkdir()
            (runtime / "CydiaSubstrate").write_bytes(b"runtime")
            (resources / "Info.plist").write_bytes(plistlib.dumps({}))
            dylib = runtime.parent / "YTLite.dylib"
            dylib.write_bytes(fixture(executable=False))
            patch_tweak(dylib)
            with dylib.open("rb") as file:
                self.assertEqual(dylib_name(commands(file, 6)[2][0][2])[2], LOCAL_SUBSTRATE)
            dylib.write_bytes(fixture(executable=False))
            app = "Payload/Fixture.app/"
            with zipfile.ZipFile(base, "w") as ipa:
                ipa.writestr(app + "Fixture", fixture())
                ipa.writestr(app + "Info.plist", plistlib.dumps({
                    "CFBundleExecutable": "Fixture", "UISupportedDevices": ["test"]
                }))
                ipa.writestr(app + "PlugIns/Extension.appex/Info.plist", b"extension")
                ipa.writestr(app + "Resources/retained", b"resource")
            original = base.read_bytes()
            assemble(base, output, payload)
            self.assertEqual(base.read_bytes(), original)
            with zipfile.ZipFile(output) as ipa:
                self.assertIsNone(ipa.testzip())
                info = plistlib.loads(ipa.read(app + "Info.plist"))
                self.assertNotIn("UISupportedDevices", info)
                self.assertEqual(info["NSPhotoLibraryAddUsageDescription"], "Save downloaded videos to Photos.")
                self.assertNotIn(app + "PlugIns/Extension.appex/Info.plist", ipa.namelist())
                self.assertEqual(ipa.read(app + "Resources/retained"), b"resource")
                self.assertEqual(ipa.read(app + "Frameworks/CydiaSubstrate.framework/CydiaSubstrate"), b"runtime")
                built_tweak = io.BytesIO(ipa.read(app + "Frameworks/YTLite.dylib"))
                self.assertEqual(dylib_name(commands(built_tweak, 6)[2][0][2])[2], LOCAL_SUBSTRATE)
                self.assertEqual(dylib.read_bytes(), fixture(executable=False))
                self.assertIn(app + "YTLite.bundle/Info.plist", ipa.namelist())
            with self.assertRaisesRegex(ValueError, "同名"):
                assemble(base, output, payload)


if __name__ == "__main__":
    unittest.main()
