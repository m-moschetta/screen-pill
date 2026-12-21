#!/bin/zsh
# Compila Schermo Agenti e lo fa partire a ogni login (LaunchAgent utente).
# Opzioni passate qui finiscono al programma, es: ./install.sh --idle 120 --off-after 60
set -e
DIR="${0:A:h}"
LABEL="local.schermo-agenti"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$DIR/bin"
swiftc -O "$DIR/main.swift" -o "$DIR/bin/schermo-agenti"

ARGS=""
for a in "$@"; do ARGS="$ARGS<string>$a</string>"; done

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$DIR/bin/schermo-agenti</string>$ARGS</array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/schermo-agenti.log</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
# bootout è asincrono: aspetta che il servizio vecchio sia sparito.
for i in {1..20}; do launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || break; sleep 0.5; done
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installato. Log: ~/Library/Logs/schermo-agenti.log"
