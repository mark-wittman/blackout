#!/bin/bash
# Build from any working directory with either the Command Line Tools or Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${DEVELOPER_DIR:-} && -x /Library/Developer/CommandLineTools/usr/bin/clang ]]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

case "${1:-}" in
    --release) ./Source/test.sh ;;
    "") ;;
    *) echo "Usage: $0 [--release]" >&2; exit 2 ;;
esac

mkdir -p build
stage=$(mktemp -d build/.blackout.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Blackout.app"
icons="$stage/Blackout.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
plutil -lint Source/Info.plist
cp Source/Info.plist "$app/Contents/Info.plist"
minimum=$(plutil -extract LSMinimumSystemVersion raw Source/Info.plist)
clang -arch arm64 -arch x86_64 -fobjc-arc -Os -mmacosx-version-min="$minimum" \
    -Wall -Wextra -Wno-unused-parameter -framework Cocoa -framework Carbon \
    -framework IOKit -framework ServiceManagement Source/Blackout.m -o "$app/Contents/MacOS/Blackout"

for size in 16 32 128 256 512; do
    name="$icons/icon_${size}x${size}"
    sips -s format png -z "$size" "$size" assets/icon.svg --out "$name.png" >/dev/null
    sips -s format png -z "$((size*2))" "$((size*2))" assets/icon.svg --out "$name@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Blackout.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --all-architectures "$app"

rm -rf build/Blackout.app
mv "$app" build/
echo "Built build/Blackout.app"
if [[ ${1:-} == --release ]]; then
    version=$(plutil -extract CFBundleShortVersionString raw Source/Info.plist)
    zip="Blackout-$version-macOS.zip"
    ditto -c -k --norsrc --keepParent build/Blackout.app "$stage/$zip"
    mv "$stage/$zip" build/
    (cd build && shasum -a 256 "$zip" | tee "$zip.sha256")
fi
