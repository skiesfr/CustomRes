#!/bin/bash
set -e
cd "$(dirname "$0")"
APP=CustomRes.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"
swiftc -O -import-objc-header Sources/bridge.h Sources/engine.swift -o "$APP/Contents/MacOS/customres-engine"
swiftc -O -parse-as-library Sources/App.swift -o "$APP/Contents/MacOS/CustomRes"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>CustomRes</string>
  <key>CFBundleIdentifier</key><string>dev.skiesfr.customres</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>CustomRes</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
codesign --force --deep -s - "$APP"
echo "Built $APP"
