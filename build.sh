#!/bin/bash
# Builds April.app (a cat who lives on your Dock). Usage: ./build.sh [--run]
set -euo pipefail
cd "$(dirname "$0")"
APP=build/April.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# universal binary: runs on Apple silicon and Intel Macs (macOS 14+)
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos14.0 -o "build/April-$arch" Sources/main.swift \
    -framework Cocoa -framework ApplicationServices -framework ServiceManagement
done
lipo -create build/April-arm64 build/April-x86_64 -output "$APP/Contents/MacOS/April"
rm build/April-arm64 build/April-x86_64
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/frames "$APP/Contents/Resources/frames"

# App icon from her sitting frame
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -s format png -Z $s Resources/frames/sit_0.png --padToHeightWidth $s $s --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s*2)); sips -s format png -Z $d Resources/frames/sit_0.png --padToHeightWidth $d $d --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" || true

codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
# zip for copying to another Mac
rm -f build/April.zip
ditto -c -k --keepParent "$APP" build/April.zip
echo "Built $APP and build/April.zip"
if [[ "${1:-}" == "--run" ]]; then pkill -x April 2>/dev/null || true; open "$APP"; fi
