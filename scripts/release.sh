#!/bin/zsh
# Pubblica una versione: GitHub (da cui l'app si aggiorna), Homebrew e sito.
#
#   1. cambia VERSION in scripts/make-app.sh e scrivi le novità in note/<versione>.en.md e .it.md
#   2. porta tutto su main
#   3. ./scripts/release.sh            prepara, fa notarizzare, chiede conferma e pubblica
#
#   ./scripts/release.sh prepare       si ferma prima di pubblicare
#   ./scripts/release.sh publish       pubblica quello che è già pronto in dist/
#
# La chiave che firma gli aggiornamenti è nel Portachiavi ("screen-pill", creata con generate_keys
# di Sparkle). Senza quella chiave chi ha già l'app non può più aggiornarsi: tienine una copia.
# Il sito si pubblica solo se c'è: git config screenpill.site /cartella/del/sito
set -e
ROOT="${0:A:h:h}"; cd "$ROOT"
REPO="m-moschetta/screen-pill"; TAP="m-moschetta/homebrew-tap"
VERSION="$(sed -n 's/^VERSION="${VERSION:-\(.*\)}"$/\1/p' scripts/make-app.sh)"
ZIP="$ROOT/dist/ScreenPill.zip"; CAST="$ROOT/dist/appcast.xml"
SIGN="$(scripts/sparkle.sh)/bin/sign_update"
stop() { echo "$1" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
for l in en it; do [[ -f note/$VERSION.$l.md ]] || stop "Missing note/$VERSION.$l.md"; done

prepare() {
  HARDENED=1 scripts/make-app.sh
  TEAM_ID="${TEAM_ID:-PQJZK5AC5C}" scripts/notarize.sh
  python3 scripts/appcast.py "$VERSION" "https://github.com/$REPO/releases/download/v$VERSION/ScreenPill.zip" \
    "$("$SIGN" --account screen-pill "$ZIP" | sed 's/sparkle:length/length/')" note > "$CAST"
  xmllint --noout "$CAST"
  echo "Ready: Screen Pill $VERSION, $(sha "$ZIP")"
}

publish() {
  git fetch -q origin
  [[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] || stop "Publish from a clean main."
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || stop "main differs from GitHub: push or pull first."
  # Lo zip dev'essere proprio questa versione, notarizzata, e la firma nell'appcast la sua.
  local work; work="$(mktemp -d)"
  ditto -x -k "$ZIP" "$work/app"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$work/app/Screen Pill.app/Contents/Info.plist")" == "$VERSION" ]] || stop "dist/ holds another version: run prepare."
  spctl -a -t exec "$work/app/Screen Pill.app" || stop "The app is not notarized."
  "$SIGN" --account screen-pill --verify "$ZIP" "$(sed -n 's/.*edSignature="\([^"]*\)".*/\1/p' "$CAST")" || stop "The update signature doesn't match: run prepare."

  { cat note/$VERSION.en.md; printf '\n---\n\n**In italiano**\n\n'; cat note/$VERSION.it.md; } > "$work/note.md"
  gh release create "v$VERSION" "$ZIP" "$CAST" -R "$REPO" --target "$(git rev-parse HEAD)" --title "Screen Pill $VERSION" --notes-file "$work/note.md" --latest

  gh repo clone "$TAP" "$work/tap" -- -q
  sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$(sha "$ZIP")\"/" "$work/tap/Casks/screen-pill.rb"
  # L'app si aggiorna da sola: così brew non la sostituisce a ogni upgrade.
  grep -q auto_updates "$work/tap/Casks/screen-pill.rb" || sed -i '' 's/^  depends_on macos/  auto_updates true\n  depends_on macos/' "$work/tap/Casks/screen-pill.rb"
  git -C "$work/tap" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -qam "Screen Pill $VERSION"
  git -C "$work/tap" push -q

  local site; site="$(git config screenpill.site || true)"
  if [[ -n "$site" ]]; then
    git -C "$site" fetch -q origin
    [[ -z "$(git -C "$site" status --porcelain)" && "$(git -C "$site" rev-parse HEAD)" == "$(git -C "$site" rev-parse origin/main)" ]] \
      || stop "GitHub and Homebrew are done. The site folder isn't in line with its main: publish it by hand."
    cp "$ZIP" "$site/public/download/ScreenPill.zip"
    git -C "$site" commit -qam "Screen Pill $VERSION"
    git -C "$site" push -q origin HEAD:main
    (cd "$site" && npx --yes vercel@latest --prod --yes >/dev/null)
  fi
  curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml" | cmp - "$CAST" && echo "Published: Screen Pill $VERSION"
  rm -rf "$work"
}

case "${1:-all}" in
  prepare) prepare ;;
  publish) publish ;;
  all) prepare; read -q "?Publish $VERSION? (y/n) " || exit 0; echo; publish ;;
  *) stop "Usage: release.sh [prepare|publish]" ;;
esac
