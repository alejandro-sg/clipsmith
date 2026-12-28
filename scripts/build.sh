#!/bin/sh
# Builds build/Clipsmith.app, signed for this Mac only.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
app=build/Clipsmith.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
mkdir "$app/Contents/Resources/Live" "$app/Contents/Resources/Live/Clipsmith"
cp live/Clipsmith/*.py "$app/Contents/Resources/Live/Clipsmith/"
cp .build/release/Clipsmith "$app/Contents/MacOS/Clipsmith"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.alejandro-sg.clipsmith</string>
  <key>CFBundleName</key><string>Clipsmith</string>
  <key>CFBundleExecutable</key><string>Clipsmith</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
P
codesign --force --sign - "$app"
echo "$app"
