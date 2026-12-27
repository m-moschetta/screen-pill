#!/bin/zsh
# Compila Screen Pill, la mette in Applicazioni e la avvia. Si apre da sola al login
# (si toglie dal suo menu). Le opzioni passate qui restano salvate,
# es: ./install.sh --idle 120 --off-after 60
set -e
DIR="${0:A:h}"
ID="io.github.m-moschetta.screen-pill"
DEST="/Applications/Screen Pill.app"
BEFORE="/Applications/Schermo Agenti.app"   # il nome fino alla 1.2
OLD="$HOME/Library/LaunchAgents/local.schermo-agenti.plist"

"$DIR/scripts/make-app.sh"

# Fino alla 1.1 girava come LaunchAgent. Ora è un'app: serve per l'attività nativa.
if [[ -f "$OLD" ]]; then
  launchctl bootout "gui/$(id -u)/local.schermo-agenti" 2>/dev/null || true
  # bootout è asincrono: aspetta che il servizio vecchio sia sparito.
  for i in {1..20}; do launchctl print "gui/$(id -u)/local.schermo-agenti" >/dev/null 2>&1 || break; sleep 0.5; done
  rm "$OLD"
fi

# Fino alla 1.2 si chiamava Schermo Agenti: toglie quella copia.
if [[ -d "$BEFORE" ]]; then
  "$BEFORE/Contents/MacOS/Schermo Agenti" --remove-login-item || true
  pkill -TERM -f "^$BEFORE/Contents/MacOS/" 2>/dev/null || true
  for i in {1..20}; do pgrep -f "^$BEFORE/Contents/MacOS/" >/dev/null || break; sleep 0.3; done
  rm -rf "$BEFORE"
fi

# A coperchio chiuso è l'app a tenere sveglio il Mac: chiuderla ora lo manderebbe in stop.
while ioreg -r -k AppleClamshellState -d 1 | grep -q '"AppleClamshellState" = Yes' && pgrep -f -- "--lid-guard" >/dev/null; do
  [[ -n "$WAITED" ]] || echo "Waiting for the lid to open…"; WAITED=1; sleep 2
done

# Chiude la copia in esecuzione, se c'è, e la sostituisce.
pkill -TERM -f "^$DEST/Contents/MacOS/" 2>/dev/null || true
for i in {1..20}; do pgrep -f "^$DEST/Contents/MacOS/" >/dev/null || break; sleep 0.3; done
rm -rf "$DEST"
mv "$DIR/dist/Screen Pill.app" "$DEST"

if (( $# )); then
  defaults write "$ID" opzioni -array "$@"
else
  defaults delete "$ID" opzioni 2>/dev/null || true
  defaults delete io.github.m-moschetta.schermo-agenti opzioni 2>/dev/null || true
fi

# macOS accetta l'attività nativa solo da un'app registrata.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
# Subito dopo la sostituzione macOS può rifiutare l'avvio (errore -600): si riprova.
for i in {1..5}; do open -g "$DEST" 2>/dev/null && break; sleep 1; done
pgrep -f "^$DEST/Contents/MacOS/" >/dev/null || { sleep 2; pgrep -f "^$DEST/Contents/MacOS/" >/dev/null; } || { echo "Could not start $DEST: open it by hand."; exit 1; }
echo "Installed in $DEST. Log: ~/Library/Logs/schermo-agenti.log"
