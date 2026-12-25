#!/bin/zsh
# Builds Cutroom in release mode and wraps it into Cutroom.app (next to this script).
set -e
cd "$(dirname "$0")"
swift build -c release
APP=Cutroom.app
ROOT=$(cd .. && pwd | sed 's/&/\&amp;/g; s/</\&lt;/g')     # the project folder the app opens
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"
cp .build/release/Cutroom "$APP/Contents/MacOS/Cutroom"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Cutroom</string>
<key>CFBundleIdentifier</key><string>local.cutroom</string>
<key>CFBundleExecutable</key><string>Cutroom</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CutroomRoot</key><string>$ROOT</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
echo "built $(pwd)/$APP"
