#!/usr/bin/env bash
# Builds JoyUnlock, the lone Joy-Con helper, and runs it at login for the current user.
#
#   install.sh           build, install, (re)start
#   install.sh uninstall stop it and remove it
#
# After the first install (and after any rebuild: macOS ties the permission to the
# exact build), allow JoyUnlock in System Settings > Privacy & Security >
# Input Monitoring and Accessibility, then run `install.sh` again to restart it.
# Log: ~/Library/Logs/JoyUnlock.log
set -euo pipefail

readonly LABEL="local.accessibility.joyunlock"
readonly SRC="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/main.swift"
readonly DIR="$HOME/Library/Application Support/JoyUnlock"
readonly BIN="$DIR/JoyUnlock"
readonly PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
readonly LOG="$HOME/Library/Logs/JoyUnlock.log"
readonly DOMAIN="gui/$(id -u)"

stop() {
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
}

if [ "${1:-}" = "uninstall" ]; then
  stop
  rm -f "$PLIST" "$BIN"
  echo "Removed $LABEL."
  exit 0
fi

mkdir -p "$DIR" "$HOME/Library/LaunchAgents"
tmp="$(mktemp -d)"
swiftc -O "$SRC" -o "$tmp/JoyUnlock"
codesign --force -s - --identifier "$LABEL" "$tmp/JoyUnlock"
if [ -f "$BIN" ] && cmp -s "$tmp/JoyUnlock" "$BIN"; then
  echo "Unchanged build; permissions still apply."
else
  stop
  mv "$tmp/JoyUnlock" "$BIN"
  echo "Installed $BIN (new build: allow it again in Input Monitoring and Accessibility)."
fi
rm -rf "$tmp"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string><string>-v</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF

stop
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "Started $LABEL. Log: $LOG"
