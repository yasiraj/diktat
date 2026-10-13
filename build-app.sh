#!/bin/zsh
# Builds Diktat.app (ad-hoc signed menu-bar app) into ./build/ and installs it on the Desktop.
# OUT_DIR=/some/dir ./build-app.sh builds /some/dir/Diktat.app instead and leaves the Desktop alone.
set -e
[[ -n "$OUT_DIR" ]] && OUT_DIR="${OUT_DIR:a}"  # absolute, before the cd below
cd "$(dirname "$0")"
swift build -c release
APP="${OUT_DIR:-build}/Diktat.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
cp .build/release/Diktat "$APP/Contents/MacOS/Diktat"
# whisper.cpp is linked as @rpath/whisper.framework, so the bundle carries it and the executable looks there.
ditto .build/release/whisper.framework "$APP/Contents/Frameworks/whisper.framework"
if ! otool -l "$APP/Contents/MacOS/Diktat" | grep -q "path @executable_path/../Frameworks "; then
    install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Diktat"
fi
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
# Sign inside out: the framework first, then the app that contains it.
codesign --force --sign - "$APP/Contents/Frameworks/whisper.framework"
# Fixed designated requirement (identifier only) so the Accessibility/Microphone grants survive rebuilds.
codesign --force --sign - -r='designated => identifier "local.diktat"' "$APP"
echo "Built $APP"
if [[ -n "$OUT_DIR" ]]; then exit 0; fi
# Install on the Desktop, where the + dialog in Accessibility settings can find it.
rm -rf ~/Desktop/Diktat.app && cp -R "$APP" ~/Desktop/ && echo "Installed ~/Desktop/Diktat.app"
