#!/bin/zsh
# Firma dist/Screen Pill.app con Developer ID e la fa notarizzare da Apple, usando
# l'account già collegato a Xcode. Rifà dist/ScreenPill.zip con la versione notarizzata.
# Uso: TEAM_ID=XXXXXXXXXX ./scripts/notarize.sh   (dopo make-app.sh)
set -e
ROOT="${0:A:h:h}"
: "${TEAM_ID:?Set TEAM_ID to your Apple Developer team ID}"
APP="$ROOT/dist/Screen Pill.app"
[[ -d "$APP" ]] || { mkdir -p "$ROOT/dist"; ditto -x -k "$ROOT/dist/ScreenPill.zip" "$ROOT/dist"; }
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
ID="$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
ARCHIVE="$WORK/ScreenPill.xcarchive"

mkdir -p "$ARCHIVE/Products/Applications"
ditto "$APP" "$ARCHIVE/Products/Applications/Screen Pill.app"
cat > "$ARCHIVE/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>ArchiveVersion</key><integer>2</integer>
  <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
  <key>Name</key><string>Screen Pill</string>
  <key>SchemeName</key><string>Screen Pill</string>
  <key>ApplicationProperties</key><dict>
    <key>ApplicationPath</key><string>Applications/Screen Pill.app</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>Team</key><string>$TEAM_ID</string>
    <key>Architectures</key><array><string>arm64</string><string>x86_64</string></array>
  </dict>
</dict></plist>
EOF
cat > "$WORK/opzioni.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
</dict></plist>
EOF

echo "Signing and sending to Apple…"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$WORK/opzioni.plist" \
  -exportPath "$WORK/invio" -allowProvisioningUpdates > "$WORK/invio.log" 2>&1 || { tail -20 "$WORK/invio.log"; exit 1; }

echo "Waiting for the result…"
for i in {1..60}; do
  rm -rf "$WORK/pronta"
  xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$WORK/pronta" > "$WORK/esito.log" 2>&1 && break
  sleep 10
done
[[ -d "$WORK/pronta/Screen Pill.app" ]] || { tail -20 "$WORK/esito.log"; exit 1; }

rm -rf "$APP" "$ROOT/dist/ScreenPill.zip"
ditto "$WORK/pronta/Screen Pill.app" "$APP"
xcrun stapler validate "$APP"
spctl -a -t exec "$APP"
(cd "$ROOT/dist" && ditto -c -k --norsrc --noextattr --keepParent "Screen Pill.app" ScreenPill.zip)
echo "Notarized: $ROOT/dist/ScreenPill.zip ($VERSION)"
