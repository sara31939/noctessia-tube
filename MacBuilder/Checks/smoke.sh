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
[[ "$#" == 12 && "$1" == '-i' && "$3" == '-o' ]]
[[ "$5" == '-u' && "$6" == '-w' && "$7" == '-e' ]]
[[ "$8" == '-n=テスト アプリ' && "$9" == '-b' && "${10}" == 'space.noctessia.test' ]]
[[ "${11}" == '-f' && "${12}" == */ytlite.deb ]]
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
