#!/bin/bash
# Builds dist/MintSIP.app and a drag-to-Applications installer, dist/MintSIP-<version>.dmg.
#
# Signing is ad hoc by default. To sign with your own certificate:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build-app.sh
# (A stable identity also stops macOS asking for microphone and Keychain access after every rebuild.)
set -euo pipefail
NAME="MintSIP"
BUNDLE_ID="nz.co.chaya.mintsip"
VERSION="1.0.0"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

cd "$(dirname "$0")"
swift build -c release
APP="dist/$NAME.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/$NAME" "$APP/Contents/MacOS/$NAME"
cp Resources/*.wav Resources/AppIcon.icns LICENSE "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.business</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Free software under the GNU GPL v3</string>
  <key>NSMicrophoneUsageDescription</key><string>$NAME needs the microphone for calls.</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>Phone links</string>
    <key>CFBundleURLSchemes</key><array><string>sip</string><string>tel</string><string>callto</string></array>
  </dict></array>
  <key>MSDataFolder</key><string>$NAME</string>
</dict></plist>
PLIST
xattr -cr "$APP"
codesign --force --sign "$SIGN_IDENTITY" "$APP"

# Installer: the app next to an Applications shortcut.
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "dist/$NAME-$VERSION.dmg"
rm -rf "$STAGE"
echo "Built $APP and dist/$NAME-$VERSION.dmg"
