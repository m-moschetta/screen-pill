#!/bin/zsh
# Crea dist/Schermo Agenti.app (universale: Apple Silicon e Intel) e dist/SchermoAgenti.zip.
# Firma: con SIGN_IDENTITY="Developer ID Application: …" se ce l'hai, altrimenti firma locale (ad-hoc).
set -e
ROOT="${0:A:h:h}"
VERSION="${VERSION:-1.0.0}"
APP="$ROOT/dist/Schermo Agenti.app"
BUILD="$ROOT/dist/build"

rm -rf "$ROOT/dist"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD"

for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos14.4" "$ROOT"/*.swift -o "$BUILD/schermo-agenti-$arch"
done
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
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
EOF

codesign --force --deep --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"

(cd "$ROOT/dist" && ditto -c -k --keepParent "Schermo Agenti.app" SchermoAgenti.zip)
rm -rf "$BUILD"
echo "Pronta: $APP"
echo "Zip:    $ROOT/dist/SchermoAgenti.zip"
