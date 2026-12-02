#!/bin/bash
# Baut ColorPicker.app, signiert mit Developer ID (Hardened Runtime) und installiert nach /Applications.
#   ./build.sh            -> bauen, signieren, installieren, starten
#   ./build.sh --release  -> zusätzlich notarisierte DMG in dist/ erzeugen (zum Weitergeben)
set -e
cd "$(dirname "$0")"
VERSION="1.2.1"
BUILD="$(date +%Y%m%d%H%M)"
SIGN_ID="${SIGN_ID:-Developer ID Application: Finlay Sippel (R35VV5N63J)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-TextBoxNotary}"
REPO="finlay28/color-picker-macOS"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
SPARKLE_KEY="WjHN1KsZJXdIQueaFEH4MmK+wPebiFMJJddz17jJG/4="

swift build -c release --arch arm64 --arch x86_64
BIN=".build/apple/Products/Release/ColorPicker"
SPARKLE_FW=".build/apple/Products/Release/Sparkle.framework"

APP="dist/ColorPicker.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/"
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE_FW" "$APP/Contents/Frameworks/Sparkle.framework"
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
<key>SUFeedURL</key><string>https://github.com/$REPO/releases/latest/download/appcast.xml</string>
<key>SUPublicEDKey</key><string>$SPARKLE_KEY</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUScheduledCheckInterval</key><integer>3600</integer>
<key>SUAutomaticallyUpdate</key><false/>
<key>NSScreenCaptureUsageDescription</key><string>Color Picker liest die Pixel auf dem Bildschirm, um Farben zu bestimmen.</string>
<key>CFBundleDevelopmentRegion</key><string>de</string>
<key>CFBundleLocalizations</key><array><string>de</string></array>
</dict></plist>
PL
# Sparkle-Komponenten von innen nach außen signieren
FW="$APP/Contents/Frameworks/Sparkle.framework"
codesign -f -s "$SIGN_ID" -o runtime --timestamp "$FW/Versions/B/XPCServices/Installer.xpc"
codesign -f -s "$SIGN_ID" -o runtime --timestamp --preserve-metadata=entitlements "$FW/Versions/B/XPCServices/Downloader.xpc"
codesign -f -s "$SIGN_ID" -o runtime --timestamp "$FW/Versions/B/Autoupdate"
codesign -f -s "$SIGN_ID" -o runtime --timestamp "$FW/Versions/B/Updater.app"
codesign -f -s "$SIGN_ID" -o runtime --timestamp "$FW"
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
  # 3) Appcast für Sparkle (wird als Asset an die GitHub-Release gehängt)
  SIG="$("$SPARKLE_BIN/sign_update" --account ColorPicker "$DMG")"
  cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Color Picker</title>
    <item>
      <title>Version $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/$REPO/releases/tag/v$VERSION</sparkle:releaseNotesLink>
      <enclosure url="https://github.com/$REPO/releases/download/v$VERSION/ColorPicker-$VERSION.dmg" type="application/octet-stream" $SIG />
    </item>
  </channel>
</rss>
XML
  echo "Release: $(pwd)/$DMG"
  echo "Appcast: $(pwd)/dist/appcast.xml"
  echo "Veröffentlichen: gh release create v$VERSION $DMG dist/appcast.xml --title \"Color Picker $VERSION\" --notes …"
fi

if [[ " $* " == *" --no-install "* ]]; then echo "Nicht installiert (--no-install)"; exit 0; fi

# Installieren nach /Applications (alte Kopie aus ~/Applications entfernen)
pkill -x ColorPicker 2>/dev/null || true
sleep 0.5
rm -rf "$HOME/Applications/ColorPicker.app" "/Applications/ColorPicker.app"
ditto "$APP" "/Applications/ColorPicker.app"
spctl -a -vv "/Applications/ColorPicker.app" || true
echo "Installiert: /Applications/ColorPicker.app"
if [[ " $* " != *" --no-open "* ]]; then open "/Applications/ColorPicker.app"; fi
