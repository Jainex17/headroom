#!/bin/sh
# Builds dist/Headroom.app.
set -e
cd "$(dirname "$0")/.."
nice swift build -c release -j 2
app=dist/Headroom.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Headroom .build/release/HeadroomPanel "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/"*
if [ ! -f .build/Headroom.icns ]; then
  swift scripts/make-icon.swift .build/Headroom.iconset
  iconutil -c icns .build/Headroom.iconset -o .build/Headroom.icns
fi
cp .build/Headroom.icns "$app/Contents/Resources/Headroom.icns"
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
  <!-- macOS reserves less memory for small allocations. Saves about 2 MB. -->
  <key>LSEnvironment</key><dict><key>MallocSpaceEfficient</key><string>2</string><key>MallocNanoZone</key><string>0</string></dict>
  <key>NSAppleEventsUsageDescription</key><string>Headroom asks Finder to count and empty the Trash.</string>
</dict>
</plist>
P
codesign --force --sign - "$app/Contents/MacOS/HeadroomPanel"
codesign --force --sign - "$app"
echo "Built $app"
