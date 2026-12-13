#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-$PWD/build/Margin-1.5.1.dmg}"
temp=$(mktemp -d /tmp/MarginPackage.XXXXXX)
trap 'rm -rf "$temp"' EXIT
app="$PWD/build/Margin.app"
codesign --verify --strict "$app"
stage="$temp/install"
mkdir -p "$stage/.background"
ditto --norsrc "$app" "$stage/Margin.app"
ln -s /Applications "$stage/Applications"
swiftc -module-cache-path "$PWD/build/cache" Installer/Artwork.swift -o "$temp/artwork"
"$temp/artwork" "$stage/.background/Install.tiff"
python3 Installer/layout.py "$stage/.DS_Store"
hdiutil makehybrid -hfs -hfs-volume-name 'Install Margin' -o "$temp/Volume.dmg" "$stage"
python3 Installer/layout.py "$temp/Volume.dmg"
hdiutil convert "$temp/Volume.dmg" -format UDZO -o "$out"
hdiutil verify "$out"
