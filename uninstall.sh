#!/bin/zsh
# Ferma Schermo Agenti e lo toglie dall'avvio automatico.
LABEL="local.schermo-agenti"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
echo "Disinstallato."
