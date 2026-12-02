#!/usr/bin/env bash
set -euo pipefail

package=${1:?Path to ytlite.deb required}
substrate=${2:?Path to the CydiaSubstrate framework required}
output=${3:?Output ZIP path required}
scripts=$(cd "$(dirname "$0")" && pwd)
output="$(cd "$(dirname "$output")" && pwd)/$(basename "$output")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
builder="$work/NoctessiaTube-iOS"

dpkg-deb -x "$package" "$work/tweak"
mkdir -p "$builder/payload/Frameworks/CydiaSubstrate.framework" "$builder/licenses"
cp "$scripts/build_ios.py" "$builder/"
cp "$work/tweak/Library/MobileSubstrate/DynamicLibraries/YTLite.dylib" "$builder/payload/Frameworks/"
cp -R "$work/tweak/Library/Application Support/YTLite.bundle" "$builder/payload/"
cp "$substrate"/{Info.plist,CydiaSubstrate} "$builder/payload/Frameworks/CydiaSubstrate.framework/"
cp "$substrate/LICENSE" "$builder/licenses/LICENSE.ElleKit"
cp "$work/tweak/usr/share/doc/com.dvntm.ytlite/"LICENSE* "$builder/licenses/"

PYTHONPATH="$scripts" PYTHONDONTWRITEBYTECODE=1 python3 - "$builder/payload/Frameworks/YTLite.dylib" <<'PY'
from pathlib import Path
import sys
from build_ios import patch_tweak

patch_tweak(Path(sys.argv[1]))
PY
cd "$work"
zip -rq "$output" NoctessiaTube-iOS
