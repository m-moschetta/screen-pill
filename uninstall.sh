#!/bin/zsh
# Toglie Screen Pill: elementi di login, app e, se c'è ancora, il vecchio LaunchAgent.
DEST="/Applications/Screen Pill.app"
OLD="$HOME/Library/LaunchAgents/local.schermo-agenti.plist"
if [[ -d "$DEST" ]]; then
  "$DEST/Contents/MacOS/Screen Pill" --remove-login-item
  pkill -TERM -f "^$DEST/Contents/MacOS/" 2>/dev/null
  sleep 2
  rm -rf "$DEST"
fi
if [[ -f "$OLD" ]]; then
  launchctl bootout "gui/$(id -u)/local.schermo-agenti" 2>/dev/null
  rm "$OLD"
fi
defaults delete io.github.m-moschetta.screen-pill 2>/dev/null
defaults delete io.github.m-moschetta.schermo-agenti 2>/dev/null
echo "Disinstallata."
