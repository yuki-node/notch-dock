#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build dist
work=$(mktemp -d "$PWD/build/package.XXXXXX")
trap 'rm -rf "$work"' EXIT
stage="$work/volume"
app="$stage/NotchDock.app"
icons="$work/AppIcon.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp Resources/Info.plist "$app/Contents/Info.plist"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" NotchDock-Icon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" NotchDock-Icon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -module-cache-path "$PWD/build/ModuleCache" -target "$arch-apple-macos14.0" Sources/*.swift -o "$work/NotchDock-$arch"
done
lipo -create "$work/NotchDock-arm64" "$work/NotchDock-x86_64" -output "$app/Contents/MacOS/NotchDock"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict --verbose=2 "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
scripts/make-dmg.sh "$app" "dist/NotchDock-$version.dmg"
