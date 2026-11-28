#!/bin/bash
set -euo pipefail
# Inputs: the signed bundle and the destination disk image.
app=$1
output=$2
scripts=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/notchdock-installer.XXXXXX")
mount="$scratch/mount"
mounted=false
cleanup() {
    if $mounted; then hdiutil detach "$mount" -quiet || return; fi
    rm -rf "$scratch"
}
trap cleanup EXIT
mkdir -p "$mount" "$scratch/stage/.background"
ditto "$app" "$scratch/stage/NotchDock.app"
ln -s /Applications "$scratch/stage/Applications"
cp "$scripts/../Resources/InstallerBackground.png" "$scratch/stage/.background/install.png"
hdiutil create -quiet -format UDRW -fs HFS+ -size 24m -volname "NotchDock Installer" -srcfolder "$scratch/stage" "$scratch/layout.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$scratch/layout.dmg"
mounted=true
osascript "$scripts/installer-layout.applescript" "$mount"
for attempt in {1..20}; do
    if [[ -s "$mount/.DS_Store" ]]; then break; fi
    sleep 1
done
test -s "$mount/.DS_Store"
hdiutil detach -quiet "$mount"
mounted=false
hdiutil convert -quiet "$scratch/layout.dmg" -format UDZO -o "$scratch/install.dmg"
hdiutil verify "$scratch/install.dmg"
mv "$scratch/install.dmg" "$output"
