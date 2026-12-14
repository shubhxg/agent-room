#!/bin/bash
# Builds "Agent Room.app" and "Agent Room.dmg" (universal: Apple silicon + Intel).
# Needs Xcode Command Line Tools (xcode-select --install). Run from this folder: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
OUT="build"
APP="$OUT/Agent Room.app"
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling…"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" Sources/*.swift -o "$OUT/AgentRoom-$arch" \
    -framework Cocoa -framework WebKit -framework Network -framework ServiceManagement
done
lipo -create "$OUT/AgentRoom-arm64" "$OUT/AgentRoom-x86_64" -output "$APP/Contents/MacOS/AgentRoom"
rm "$OUT"/AgentRoom-*

echo "Bundling…"
cp Info.plist "$APP/Contents/Info.plist"
cp "$ROOT/public/index.html" "$APP/Contents/Resources/index.html"
cp -R "$ROOT/extension" "$APP/Contents/Resources/extension"
ICONSET="$OUT/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"
codesign --force --deep --sign - "$APP"   # ad-hoc signature (no Apple Developer account needed)

echo "Making the disk image…"
STAGE="$OUT/dmg"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Agent Room" -srcfolder "$STAGE" -ov -format UDZO "$OUT/Agent Room.dmg" >/dev/null
rm -rf "$STAGE"
echo "Done: $(pwd)/$OUT/Agent Room.dmg"
