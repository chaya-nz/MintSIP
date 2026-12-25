#!/bin/bash
# Builds dist/MintSIP.app and a drag-to-Applications installer, dist/MintSIP-<version>.dmg.
#
# Signing is ad hoc by default. To sign with a Developer ID and have Apple notarize it, so the app
# opens without a Gatekeeper warning on other Macs:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=<profile> ./build-app.sh
# where <profile> was saved once with `xcrun notarytool store-credentials`.
# (A stable identity also stops macOS asking for microphone and Keychain access after every rebuild.)
set -euo pipefail
NAME="MintSIP"
BUNDLE_ID="nz.co.chaya.mintsip"
VERSION="1.0.4"
BUILD="5"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

cd "$(dirname "$0")"
# Keep build-machine paths (home folder, user name) out of the binary.
swift build -c release -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=."
APP="dist/$NAME.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/$NAME" "$APP/Contents/MacOS/$NAME"
strip -S -x "$APP/Contents/MacOS/$NAME"
if grep -aqF "$HOME" "$APP/Contents/MacOS/$NAME" || grep -aqF "/Users/$(id -un)" "$APP/Contents/MacOS/$NAME"; then
  echo "error: the app still contains a home-folder path; refusing to package it" >&2; exit 1
fi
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
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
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
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP"
else
  # Hardened runtime and a secure timestamp are required for notarization. Sign any nested code
  # (dylibs, frameworks, helpers) inside-out first; --deep isn't relied on.
  find "$APP/Contents" -type f ! -path "$APP/Contents/MacOS/$NAME" -print0 | while IFS= read -r -d '' f; do
    if file -b "$f" | grep -q Mach-O; then
      codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$f"
    fi
  done
  codesign --force --options runtime --timestamp --entitlements Resources/MintSIP.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"

# Installer: the app next to an Applications shortcut.
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="dist/$NAME-$VERSION.dmg"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
if [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
if [ -n "$NOTARY_PROFILE" ]; then
  OUT=$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
  echo "$OUT"
  echo "$OUT" | grep -q "status: Accepted" || { echo "error: notarization was not accepted (see: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE)" >&2; exit 1; }
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
fi
echo "Built $APP and dist/$NAME-$VERSION.dmg"
