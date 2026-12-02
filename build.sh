#!/bin/bash
# Baut ColorPicker.app, signiert mit Developer ID (Hardened Runtime) und installiert nach /Applications.
#   ./build.sh            -> bauen, signieren, installieren, starten
#   ./build.sh --release  -> zusätzlich notarisierte DMG in dist/ erzeugen (zum Weitergeben)
set -e
cd "$(dirname "$0")"
VERSION="1.0.1"
BUILD="$(date +%Y%m%d%H%M)"
SIGN_ID="${SIGN_ID:-Developer ID Application: Finlay Sippel (R35VV5N63J)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-TextBoxNotary}"

swift build -c release --arch arm64 --arch x86_64
BIN=".build/apple/Products/Release/ColorPicker"

APP="dist/ColorPicker.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/"
# App-Icon (Icon Composer .icon -> Assets.car + AppIcon.icns)
xcrun actool Icon/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist /dev/null >/dev/null
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.finlay.ColorPicker</string>
<key>CFBundleName</key><string>Color Picker</string>
<key>CFBundleDisplayName</key><string>Color Picker</string>
<key>CFBundleExecutable</key><string>ColorPicker</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIconName</key><string>AppIcon</string>
<key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
<key>NSScreenCaptureUsageDescription</key><string>Color Picker liest die Pixel auf dem Bildschirm, um Farben zu bestimmen.</string>
<key>CFBundleDevelopmentRegion</key><string>de</string>
<key>CFBundleLocalizations</key><array><string>de</string></array>
</dict></plist>
PL
codesign --force --options runtime --timestamp --sign "$SIGN_ID" --identifier com.finlay.ColorPicker "$APP"
codesign --verify --strict --verbose=1 "$APP"

if [ "$1" == "--release" ]; then
  ZIP="dist/ColorPicker-notarize.zip"
  DMG="dist/ColorPicker-$VERSION.dmg"
  STAGE="dist/dmg-stage"
  rm -rf "$STAGE" "$DMG" "$ZIP"; mkdir -p "$STAGE"
  # 1) App notarisieren + stapeln (damit sie auch ohne DMG offline geprüft werden kann)
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP"
  # 2) DMG mit App + Programme-Verknüpfung, signieren, notarisieren, stapeln
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Programme"
  hdiutil create -volname "Color Picker" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl -a -vv -t install "$DMG"
  echo "Release: $(pwd)/$DMG"
fi

# Installieren nach /Applications (alte Kopie aus ~/Applications entfernen)
pkill -x ColorPicker 2>/dev/null || true
sleep 0.5
rm -rf "$HOME/Applications/ColorPicker.app" "/Applications/ColorPicker.app"
ditto "$APP" "/Applications/ColorPicker.app"
spctl -a -vv "/Applications/ColorPicker.app" || true
echo "Installiert: /Applications/ColorPicker.app"
if [ "$1" != "--no-open" ]; then open "/Applications/ColorPicker.app"; fi
