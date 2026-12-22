#!/bin/bash
# Builds dist/Murmur.app (and dist/Murmur.dmg) from the Swift package.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.1.0}"
BUNDLE_ID="${BUNDLE_ID:-com.oliurahmanahin.murmur}"
APP="dist/Murmur.app"

swift build -c release --product Murmur
BIN="$(swift build -c release --show-bin-path)/Murmur"

rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Murmur"
cp -R Assets/Sounds "$APP/Contents/Resources/Sounds"
cp Assets/CREDITS.md "$APP/Contents/Resources/CREDITS.md"

# Icon
ICONSET="$(mktemp -d)/Murmur.iconset"; mkdir -p "$ICONSET"
swiftc -O scripts/make_icon.swift -o "$(dirname "$ICONSET")/make_icon" 2>/dev/null
"$(dirname "$ICONSET")/make_icon" "$ICONSET/base.png"
for s in 16 32 64 128 256 512; do
  sips -z $s $s "$ICONSET/base.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$ICONSET/base.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
rm "$ICONSET/base.png" "$ICONSET/icon_64x64.png" "$ICONSET/icon_64x64@2x.png" 2>/dev/null || true
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Murmur.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Murmur</string>
  <key>CFBundleDisplayName</key><string>Murmur</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Murmur</string>
  <key>CFBundleIconFile</key><string>Murmur</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
PLIST

# Ad-hoc signature (use SIGN_ID="Developer ID Application: ..." for distribution).
codesign --force --deep --sign "${SIGN_ID:--}" "$APP"
echo "Built $APP"

hdiutil create -volname Murmur -srcfolder "$APP" -ov -format UDZO dist/Murmur.dmg >/dev/null
echo "Built dist/Murmur.dmg"
