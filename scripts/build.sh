#!/bin/sh
# Builds dist/Headroom.app.
set -e
cd "$(dirname "$0")/.."
nice swift build -c release -j 2
app=dist/Headroom.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Headroom .build/release/HeadroomPanel .build/release/HeadroomClip "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/"*
if [ ! .build/icon/Headroom.icns -nt scripts/make-icon.swift ]; then
  mkdir -p .build/icon
  swift scripts/make-icon.swift .build/icon/Headroom.iconset
  iconutil -c icns .build/icon/Headroom.iconset -o .build/icon/Headroom.icns
fi
cp .build/icon/Headroom.icns "$app/Contents/Resources/Headroom.icns"
cp Resources/emoji.tsv "$app/Contents/Resources/emoji.tsv"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.headroom.mac</string>
  <key>CFBundleName</key><string>Headroom</string>
  <key>CFBundleExecutable</key><string>Headroom</string>
  <key>CFBundleIconFile</key><string>Headroom</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <!-- macOS reserves less memory for small allocations, in one pool instead of one per core.
       The menu bar part needs a third less. The first value must be 1. With 2 nothing is saved. -->
  <key>LSEnvironment</key><dict><key>MallocSpaceEfficient</key><string>1</string><key>MallocMaxMagazines</key><string>1</string></dict>
  <key>NSAppleEventsUsageDescription</key><string>Headroom asks Finder to count and empty the Trash.</string>
</dict>
</plist>
P
./scripts/sign.sh "$app"
echo "Built $app"
