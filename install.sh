#!/bin/zsh
# Compila Schermo Agenti, la mette in Applicazioni e la avvia. Si apre da sola al login
# (si toglie dal suo menu). Le opzioni passate qui restano salvate,
# es: ./install.sh --idle 120 --off-after 60
set -e
DIR="${0:A:h}"
ID="io.github.m-moschetta.schermo-agenti"
DEST="/Applications/Schermo Agenti.app"
OLD="$HOME/Library/LaunchAgents/local.schermo-agenti.plist"

"$DIR/scripts/make-app.sh"

# Fino alla 1.1 girava come LaunchAgent. Ora è un'app: serve per l'attività nativa.
if [[ -f "$OLD" ]]; then
  launchctl bootout "gui/$(id -u)/local.schermo-agenti" 2>/dev/null || true
  # bootout è asincrono: aspetta che il servizio vecchio sia sparito.
  for i in {1..20}; do launchctl print "gui/$(id -u)/local.schermo-agenti" >/dev/null 2>&1 || break; sleep 0.5; done
  rm "$OLD"
fi

# Chiude la copia in esecuzione, se c'è, e la sostituisce.
pkill -TERM -f "^$DEST/Contents/MacOS/" 2>/dev/null || true
for i in {1..20}; do pgrep -f "^$DEST/Contents/MacOS/" >/dev/null || break; sleep 0.3; done
rm -rf "$DEST"
mv "$DIR/dist/Schermo Agenti.app" "$DEST"

if (( $# )); then
  defaults write "$ID" opzioni -array "$@"
else
  defaults delete "$ID" opzioni 2>/dev/null || true
fi

# macOS accetta l'attività nativa solo da un'app registrata.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
open -g "$DEST"
echo "Installata in $DEST. Log: ~/Library/Logs/schermo-agenti.log"
