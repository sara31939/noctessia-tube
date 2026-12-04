#!/usr/bin/env bash
set -euo pipefail

source_dir=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT

mkdir -p "$fixture/Payload/Example.app"
printf 'fixture\n' > "$fixture/Payload/Example.app/Info.plist"
(cd "$fixture" && /usr/bin/zip -q "Base with spaces.ipa" "Payload/Example.app/Info.plist")
mkdir -p "$fixture/Payload/Example.app/Frameworks"
touch "$fixture/Payload/Example.app/Frameworks/YTLite.dylib"
(cd "$fixture" && /usr/bin/zip -q "Patched.ipa" "Payload/Example.app/Info.plist" "Payload/Example.app/Frameworks/YTLite.dylib")
touch "$fixture/ytlite.deb"

cat > "$fixture/mock-cyan" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$#" == 14 && "$1" == '-i' && "$3" == '-o' ]] || exit 2
[[ "$5" == '-u' && "$6" == '-w' && "$7" == '-e' && "$8" == '-l' ]] || exit 2
[[ "$(/usr/libexec/PlistBuddy -c 'Print :NSPhotoLibraryAddUsageDescription' "$9")" == 'Save downloaded videos to Photos.' ]] || exit 2
python3 -c 'import sys, unicodedata; sys.exit(unicodedata.normalize("NFC", sys.argv[1]) != "-n=テスト アプリ")' "${10}" || exit 2
[[ "${11}" == '-b' && "${12}" == 'space.noctessia.test' ]] || exit 2
[[ "${13}" == '-f' && "${14}" == */ytlite.deb ]] || exit 2
cp "$2" "$4"
MOCK
cat > "$fixture/failing-cyan" <<'MOCK'
#!/bin/bash
printf 'broken output\n' > "$4"
printf 'fixture failure\n' >&2
exit 1
MOCK
chmod +x "$fixture/"*-cyan
xcrun swiftc -swift-version 6 -parse-as-library "$source_dir/Sources/BuilderEngine.swift" \
    "$source_dir/Checks/EngineSmokeTest.swift" -o "$fixture/smoke"
"$fixture/smoke" "$fixture"
