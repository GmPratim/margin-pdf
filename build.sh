#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/build"
mkdir -p "$out/cache"
app="$out/Margin.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Configuration/Info.plist "$app/Contents/"
cp Resources/Margin.icns LICENSE "$app/Contents/Resources/"
for arch in arm64 x86_64; do
  xcrun swiftc -parse-as-library -module-name Margin -module-cache-path "$out/cache" -swift-version 6 -strict-concurrency=complete -O -whole-module-optimization -target "$arch-apple-macos14.0" App/*.swift Documents/*.swift Viewer/*.swift Workspace/*.swift -o "$out/Margin-$arch"
done
xcrun lipo -create "$out/Margin-arm64" "$out/Margin-x86_64" -output "$app/Contents/MacOS/Margin"
codesign --force --options runtime --timestamp=none --sign - --entitlements Configuration/Margin.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
xcrun lipo -archs "$app/Contents/MacOS/Margin"
echo "$app"
