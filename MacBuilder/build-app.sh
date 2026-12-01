#!/usr/bin/env bash
set -euo pipefail

source_dir=$(cd "$(dirname "$0")" && pwd)
output_dir=${1:-"$source_dir/dist"}
mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Noctessia Tube Builder.app"
mkdir -p "$app/Contents/MacOS"
sdk=$(xcrun --sdk macosx --show-sdk-path)

for arch in arm64 x86_64; do
    xcrun --sdk macosx swiftc -parse-as-library -O -sdk "$sdk" \
        -target "$arch-apple-macosx13.0" "$source_dir"/Sources/*.swift -o "$work/builder-$arch"
done
lipo -create "$work"/builder-* -output "$app/Contents/MacOS/NoctessiaTubeBuilder"
cp "$source_dir/Info.plist" "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
ditto "$app" "$output_dir/Noctessia Tube Builder.app"
