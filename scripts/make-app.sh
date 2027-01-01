#!/bin/zsh
# Crea dist/Screen Pill.app (universale: Apple Silicon e Intel) e dist/ScreenPill.zip.
# Firma: con SIGN_IDENTITY="Developer ID Application: …" se ce l'hai, altrimenti firma locale (ad-hoc).
set -e
ROOT="${0:A:h:h}"
VERSION="${VERSION:-1.12.0}"
APP="$ROOT/dist/Screen Pill.app"
BUILD="$ROOT/dist/build"
# Dove l'app cerca gli aggiornamenti, e la chiave che li firma (vedi scripts/release.sh).
FEED_URL="${FEED_URL:-https://github.com/m-moschetta/screen-pill/releases/latest/download/appcast.xml}"
UPDATE_KEY="zUdGxdbINEFMncyNDJP4vRYC45D4Py/pawmK4ec3M30="
SPARKLE="$("$ROOT/scripts/sparkle.sh")"

rm -rf "$APP" "$BUILD" "$ROOT/dist/ScreenPill.zip"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" "$BUILD"

# Sparkle senza intestazioni e senza i servizi che servono solo alle app in sandbox.
FW="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$SPARKLE/Sparkle.framework" "$FW"
rm -rf "$FW"/{Headers,PrivateHeaders,Modules,XPCServices} "$FW"/Versions/B/{Headers,PrivateHeaders,Modules,XPCServices}
cp "$SPARKLE/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
LINK=(-F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)

# L'attività nativa (Live Activity) c'è da macOS 27.3, solo su Apple Silicon: ActivityKit
# è collegato in modo debole, così l'app parte anche sui sistemi precedenti.
EXT="$APP/Contents/PlugIns/EstensioneAgenti.appex"
mkdir -p "$EXT/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.4 "$ROOT"/*.swift "$ROOT/estensione/Attributi.swift" \
  -Xlinker -weak_framework -Xlinker ActivityKit $LINK -o "$BUILD/schermo-agenti-arm64" & P1=$!
swiftc -O -target x86_64-apple-macos14.4 "$ROOT"/*.swift "$ROOT/estensione/Attributi.swift" $LINK \
  -o "$BUILD/schermo-agenti-x86_64" & P2=$!
swiftc -O -parse-as-library -application-extension -module-name EstensioneAgenti \
  -target arm64-apple-macos27.3 "$ROOT"/estensione/*.swift \
  -Xlinker -e -Xlinker _NSExtensionMain -o "$EXT/Contents/MacOS/EstensioneAgenti" & P3=$!
wait $P1; wait $P2; wait $P3
lipo -create "$BUILD"/schermo-agenti-* -output "$APP/Contents/MacOS/Screen Pill"

swift "$ROOT/scripts/icon.swift" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Screen Pill</string>
  <key>CFBundleDisplayName</key><string>Screen Pill</string>
  <key>CFBundleIdentifier</key><string>io.github.m-moschetta.screen-pill</string>
  <key>CFBundleExecutable</key><string>Screen Pill</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>LSUIElement</key><true/>
  <key>NSSupportsLiveActivities</key><true/>
  <key>SUFeedURL</key><string>$FEED_URL</string>
  <key>SUPublicEDKey</key><string>$UPDATE_KEY</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>io.github.m-moschetta.screen-pill</string>
    <key>CFBundleURLSchemes</key><array><string>schermoagenti</string></array>
  </dict></array>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
EOF

cat > "$EXT/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>EstensioneAgenti</string>
  <key>CFBundleDisplayName</key><string>Screen Pill</string>
  <key>CFBundleIdentifier</key><string>io.github.m-moschetta.screen-pill.estensione</string>
  <key>CFBundleExecutable</key><string>EstensioneAgenti</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>27.3</string>
  <key>NSExtension</key>
  <dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
</dict>
</plist>
EOF

# Prima l'estensione, con la sua sandbox, poi l'app che la contiene.
# Con la firma locale macOS riconosce un'app dalla sua impronta esatta, che cambia a ogni
# versione: l'elemento di login verrebbe rifiutato dopo ogni aggiornamento. Il requisito
# basato sull'identificatore resta valido da una versione all'altra.
ID="io.github.m-moschetta.screen-pill"
sign() { # percorso, identificatore, altre opzioni
  local target="$1" id="$2"; shift 2
  local req=(); [[ -z "$SIGN_IDENTITY" ]] && req=(-r="designated => identifier \"$id\"")
  # Con la firma locale il "runtime" protetto rifiuterebbe Sparkle: lo mette solo chi poi notarizza.
  local run=(); [[ -n "$SIGN_IDENTITY$HARDENED" ]] && run=(--options runtime)
  codesign --force $run $req "$@" --sign "${SIGN_IDENTITY:--}" "$target"
}
for part in Versions/B/Autoupdate Versions/B/Updater.app ""; do
  codesign --force ${${SIGN_IDENTITY:-$HARDENED}:+--options=runtime} --sign "${SIGN_IDENTITY:--}" "$FW${part:+/$part}"
done
sign "$EXT" "$ID.estensione" --entitlements "$ROOT/estensione/Estensione.entitlements"
sign "$APP" "$ID"
codesign --verify --deep --strict "$APP"

(cd "$ROOT/dist" && ditto -c -k --norsrc --noextattr --keepParent "Screen Pill.app" ScreenPill.zip)
rm -rf "$BUILD"
echo "Ready: $APP"
echo "Zip:   $ROOT/dist/ScreenPill.zip"
