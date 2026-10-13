#!/bin/zsh
# Builds Diktat.app (ad-hoc signed menu-bar app) into ./build/
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Diktat.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Diktat "$APP/Contents/MacOS/Diktat"
# App icon: the binary renders its own logo (SwiftUI) into an .iconset, iconutil packs it.
mkdir -p "$APP/Contents/Resources"
ICONSET=$(mktemp -d)/AppIcon.iconset
.build/release/Diktat --render-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Diktat</string>
  <key>CFBundleIdentifier</key><string>local.diktat</string>
  <key>CFBundleExecutable</key><string>Diktat</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Diktat records your voice while you hold the hotkey.</string>
</dict></plist>
PLIST
# Fixed designated requirement (identifier only) so the Accessibility/Microphone grants survive rebuilds.
codesign --force --sign - -r='designated => identifier "local.diktat"' "$APP"
echo "Built $APP"
# Install on the Desktop, where the + dialog in Accessibility settings can find it.
rm -rf ~/Desktop/Diktat.app && cp -R "$APP" ~/Desktop/ && echo "Installed ~/Desktop/Diktat.app"
