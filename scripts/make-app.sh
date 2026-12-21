#!/bin/zsh
# Crea dist/Schermo Agenti.app (universale: Apple Silicon e Intel) e dist/SchermoAgenti.zip.
# Firma: con SIGN_IDENTITY="Developer ID Application: …" se ce l'hai, altrimenti firma locale (ad-hoc).
set -e
ROOT="${0:A:h:h}"
VERSION="${VERSION:-1.2.0}"
APP="$ROOT/dist/Schermo Agenti.app"
BUILD="$ROOT/dist/build"

rm -rf "$ROOT/dist"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD"

# L'attività nativa (Live Activity) c'è da macOS 27.3, solo su Apple Silicon: ActivityKit
# è collegato in modo debole, così l'app parte anche sui sistemi precedenti.
EXT="$APP/Contents/PlugIns/EstensioneAgenti.appex"
mkdir -p "$EXT/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.4 "$ROOT"/*.swift "$ROOT/estensione/Attributi.swift" \
  -Xlinker -weak_framework -Xlinker ActivityKit -o "$BUILD/schermo-agenti-arm64" & P1=$!
swiftc -O -target x86_64-apple-macos14.4 "$ROOT"/*.swift "$ROOT/estensione/Attributi.swift" \
  -o "$BUILD/schermo-agenti-x86_64" & P2=$!
swiftc -O -parse-as-library -application-extension -module-name EstensioneAgenti \
  -target arm64-apple-macos27.3 "$ROOT"/estensione/*.swift \
  -Xlinker -e -Xlinker _NSExtensionMain -o "$EXT/Contents/MacOS/EstensioneAgenti" & P3=$!
wait $P1; wait $P2; wait $P3
lipo -create "$BUILD"/schermo-agenti-* -output "$APP/Contents/MacOS/Schermo Agenti"

swift "$ROOT/scripts/icon.swift" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Schermo Agenti</string>
  <key>CFBundleDisplayName</key><string>Schermo Agenti</string>
  <key>CFBundleIdentifier</key><string>io.github.m-moschetta.schermo-agenti</string>
  <key>CFBundleExecutable</key><string>Schermo Agenti</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>LSUIElement</key><true/>
  <key>NSSupportsLiveActivities</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>io.github.m-moschetta.schermo-agenti</string>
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
  <key>CFBundleDisplayName</key><string>Schermo Agenti</string>
  <key>CFBundleIdentifier</key><string>io.github.m-moschetta.schermo-agenti.estensione</string>
  <key>CFBundleExecutable</key><string>EstensioneAgenti</string>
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
codesign --force --options runtime --entitlements "$ROOT/estensione/Estensione.entitlements" --sign "${SIGN_IDENTITY:--}" "$EXT"
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --deep --strict "$APP"

(cd "$ROOT/dist" && ditto -c -k --norsrc --noextattr --keepParent "Schermo Agenti.app" SchermoAgenti.zip)
rm -rf "$BUILD"
echo "Pronta: $APP"
echo "Zip:    $ROOT/dist/SchermoAgenti.zip"
