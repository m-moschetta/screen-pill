#!/bin/zsh
# Scarica Sparkle (gli aggiornamenti dell'app) in vendor/, se manca, e controlla che sia
# proprio la versione attesa. Per cambiarla: nuova versione e nuova impronta, qui sotto.
set -e
ROOT="${0:A:h:h}"
VERSION="2.11.2"
SHA="5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528"
DIR="$ROOT/vendor/Sparkle-$VERSION"
if [[ ! -d "$DIR" ]]; then
  WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
  echo "Downloading Sparkle $VERSION…" >&2
  curl -fsSL -o "$WORK/s.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
  echo "$SHA  $WORK/s.tar.xz" | shasum -a 256 -c - >/dev/null || { echo "Sparkle: wrong checksum, stopping." >&2; exit 1; }
  mkdir -p "$WORK/x" "$ROOT/vendor"
  tar xf "$WORK/s.tar.xz" -C "$WORK/x"
  mv "$WORK/x" "$DIR"
fi
echo "$DIR"
