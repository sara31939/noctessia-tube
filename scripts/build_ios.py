#!/usr/bin/env python3
"""Assemble a SideStore IPA locally using only Python's standard library."""

import argparse
import copy
import os
from pathlib import Path
import plistlib
import shutil
import stat
import struct
import tempfile
import zipfile


LOAD_DYLIB = 0xC
DYLIB_COMMANDS = {LOAD_DYLIB, 0x80000018, 0x8000001F, 0x20, 0x80000023}
TWEAK = b"@executable_path/Frameworks/YTLite.dylib"
SUBSTRATE = b"/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"
LOCAL_SUBSTRATE = b"@loader_path/CydiaSubstrate.framework/CydiaSubstrate"


def commands(file, file_type):
    header = file.read(32)
    if len(header) != 32:
        raise ValueError("実行ファイルのヘッダーを読み取れません。")
    magic, cpu, _, kind, count, size, _, _ = struct.unpack("<8I", header)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, file_type):
        raise ValueError("単一の arm64 Mach-O が必要です。")
    if size > 4 * 1024 * 1024 or count > size // 8:
        raise ValueError("Mach-O のロードコマンドが不正です。")
    area = file.read(size)
    if len(area) != size:
        raise ValueError("Mach-O のロードコマンドが途中で切れています。")
    offset = 0
    entries = []
    for _ in range(count):
        if offset + 8 > size:
            raise ValueError("Mach-O のロードコマンドが不正です。")
        command, length = struct.unpack_from("<II", area, offset)
        if length < 8 or length % 8 or offset + length > size:
            raise ValueError("Mach-O のロードコマンドが不正です。")
        entries.append((command, offset, area[offset:offset + length]))
        offset += length
    if offset != size:
        raise ValueError("Mach-O のロードコマンドのサイズが一致しません。")
    return count, size, entries


def dylib_name(entry):
    if len(entry) < 24:
        raise ValueError("ライブラリのロードコマンドが不正です。")
    start, = struct.unpack_from("<I", entry, 8)
    end = entry.find(b"\0", start)
    if start < 24 or end < 0:
        raise ValueError("ライブラリのパスが不正です。")
    return start, end, entry[start:end]


def patch_app(file):
    count, size, entries = commands(file, 2)
    first_data = []
    for command, _, entry in entries:
        if command in {0x21, 0x2C}:
            if len(entry) < 20 or struct.unpack_from("<I", entry, 16)[0]:
                raise ValueError("暗号化されていないベース IPA が必要です。")
        if command in DYLIB_COMMANDS and dylib_name(entry)[2].split(b"/")[-1].lower() == b"ytlite.dylib":
            raise ValueError("YTLite が組み込み済みです。組み込み前の IPA を選んでください。")
        if command == 0x19:  # LC_SEGMENT_64
            if len(entry) < 72:
                raise ValueError("Mach-O セグメントが不正です。")
            file_offset, file_size = struct.unpack_from("<QQ", entry, 40)
            sections, = struct.unpack_from("<I", entry, 64)
            if len(entry) != 72 + 80 * sections:
                raise ValueError("Mach-O セクションが不正です。")
            if file_offset and file_size:
                first_data.append(file_offset)
            for index in range(sections):
                offset, = struct.unpack_from("<I", entry, 72 + 80 * index + 48)
                if offset:
                    first_data.append(offset)
    length = (24 + len(TWEAK) + 1 + 7) & ~7
    start = 32 + size
    if not first_data or start + length > min(first_data):
        raise ValueError("実行ファイルに拡張を追加する領域がありません。")
    file.seek(start)
    if file.read(length) != bytes(length):
        raise ValueError("ロードコマンドの追加位置に既存データがあります。")
    file.seek(start)
    file.write(struct.pack("<6I", LOAD_DYLIB, length, 24, 0, 0, 0))
    file.write(TWEAK.ljust(length - 24, b"\0"))
    file.seek(16)
    file.write(struct.pack("<II", count + 1, size + length))


def patch_tweak(path):
    with path.open("r+b") as file:
        _, _, entries = commands(file, 6)
        for command, offset, entry in entries:
            if command in DYLIB_COMMANDS:
                start, end, name = dylib_name(entry)
                if name == LOCAL_SUBSTRATE:
                    return
                if name == SUBSTRATE:
                    file.seek(32 + offset + start)
                    file.write(LOCAL_SUBSTRATE.ljust(end - start, b"\0"))
                    return
    raise ValueError("YTLite の CydiaSubstrate 依存関係を確認できません。")


def copy_entry(source, target, entry):
    if entry.is_dir():
        target.writestr(copy.copy(entry), b"")
        return
    with source.open(entry) as reader, target.open(copy.copy(entry), "w") as writer:
        shutil.copyfileobj(reader, writer, 1024 * 1024)


def assemble(base, output, payload):
    if output.exists():
        raise ValueError("出力先に同名のファイルがあります。別の名前を選んでください。")
    dylib = payload / "Frameworks/YTLite.dylib"
    runtime = payload / "Frameworks/CydiaSubstrate.framework/CydiaSubstrate"
    bundle = payload / "YTLite.bundle/Info.plist"
    if not all(path.is_file() for path in (dylib, runtime, bundle)):
        raise ValueError("展開したビルダーの payload フォルダが見つかりません。")

    with zipfile.ZipFile(base) as source, tempfile.TemporaryDirectory(dir=output.parent) as work:
        names = {}
        for entry in source.infolist():
            name = entry.filename.rstrip("/")
            if (not name or "\\" in name or any(part in {"", ".", ".."} for part in name.split("/")) or
                    stat.S_ISLNK(entry.external_attr >> 16) or name.casefold() in names):
                raise ValueError("ベース IPA に安全に扱えないパスがあります。")
            names[name.casefold()] = entry
        plists = [entry for entry in names.values()
                  if entry.filename.startswith("Payload/") and entry.filename.endswith(".app/Info.plist")
                  and entry.filename.count("/") == 2]
        if len(plists) != 1 or plists[0].file_size > 1024 * 1024:
            raise ValueError("ベース IPA のメインアプリを特定できません。")
        plist = plistlib.loads(source.read(plists[0]))
        if not isinstance(plist, dict):
            raise ValueError("ベース IPA の Info.plist が不正です。")
        app = plists[0].filename.rsplit("/", 1)[0] + "/"
        name = plist.get("CFBundleExecutable")
        if not isinstance(name, str) or not name or "/" in name or "\\" in name or name in {".", ".."}:
            raise ValueError("ベース IPA の実行ファイル名が不正です。")
        executable = app + name
        if executable.casefold() not in names:
            raise ValueError("ベース IPA の実行ファイルが見つかりません。")
        if any(path.split("/")[-1] in {"ytlite.dylib", "ytlite.bundle", "cydiasubstrate.framework"}
               for path in names):
            raise ValueError("組み込み前のベース IPA を選んでください。")

        app_file = Path(work) / "executable"
        with source.open(names[executable.casefold()]) as reader, app_file.open("wb") as writer:
            shutil.copyfileobj(reader, writer, 1024 * 1024)
        with app_file.open("r+b") as file:
            patch_app(file)
        patched_dylib = Path(work) / dylib.name
        shutil.copy2(dylib, patched_dylib)
        patch_tweak(patched_dylib)
        built = Path(work) / "result.ipa"
        with zipfile.ZipFile(built, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=1) as target:
            for entry in source.infolist():
                if entry.filename.casefold() == executable.casefold():
                    app_file.chmod((entry.external_attr >> 16) & 0o777 | 0o111)
                    target.write(app_file, executable)
                elif entry.filename == plists[0].filename:
                    plist.setdefault("NSPhotoLibraryAddUsageDescription", "Save downloaded videos to Photos.")
                    plist.pop("UISupportedDevices", None)
                    target.writestr(entry.filename, plistlib.dumps(plist, fmt=plistlib.FMT_BINARY))
                elif not entry.filename.startswith((app + "PlugIns/", app + "Watch/")):
                    copy_entry(source, target, entry)
            for file in sorted(payload.rglob("*")):
                if file.is_file():
                    destination = app + file.relative_to(payload).as_posix()
                    if destination.casefold() in names:
                        raise ValueError("ベース IPA に拡張と同名のファイルがあります。")
                    target.write(patched_dylib if file == dylib else file, destination)
        with output.open("xb"):
            pass
        try:
            os.replace(built, output)
        except OSError:
            output.unlink()
            raise


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base", type=Path, help="組み込み前の IPA")
    parser.add_argument("output", type=Path, help="出力する IPA")
    args = parser.parse_args()
    try:
        assemble(args.base, args.output, Path(__file__).resolve().parent / "payload")
    except (OSError, ValueError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        parser.exit(1, f"ビルドできませんでした。{error}\n")
    print(f"作成しました。{args.output}")


if __name__ == "__main__":
    main()
