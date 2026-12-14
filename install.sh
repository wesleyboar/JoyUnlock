#!/usr/bin/env bash
# Builds JoyUnlock, the lone Joy-Con helper, and runs it at login for the current user.
#
#   install.sh                  build, install, (re)start
#   install.sh --config <path>  the same, reading the config from <path> (for example one
#                               file several Mac accounts share); without it, JoyUnlock
#                               reads ~/Library/Application Support/JoyUnlock/config.json
#   install.sh uninstall        stop it and remove it
#
# After the first install, and after any new build (macOS ties the permission to the
# exact build), remove JoyUnlock from System Settings > Privacy & Security > Input
# Monitoring and Accessibility and add it again, then run `install.sh` again.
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

CONFIG=""
if [ "${1:-}" = "--config" ]; then
  [ -n "${2:-}" ] || { echo "usage: install.sh --config <path>" >&2; exit 1; }
  CONFIG="$(cd -- "$(dirname -- "$2")" && pwd)/$(basename -- "$2")"
  [ -f "$CONFIG" ] || { echo "no config at $CONFIG" >&2; exit 1; }
fi

if [ "${1:-}" = "uninstall" ]; then
  stop
  rm -f "$PLIST" "$BIN"
  echo "Removed $LABEL."
  exit 0
fi

mkdir -p "$DIR" "$HOME/Library/LaunchAgents"
tmp="$(mktemp -d)"
swiftc -O "$SRC" -o "$tmp/JoyUnlock"
codesign --force -s - --identifier "$LABEL" "$tmp/JoyUnlock" 2>/dev/null
if [ -f "$BIN" ] && cmp -s "$tmp/JoyUnlock" "$BIN"; then
  echo "Same build as installed: the permissions already granted still apply."
else
  stop
  mv "$tmp/JoyUnlock" "$BIN"
  echo "Installed a new build of $BIN. In System Settings > Privacy & Security, remove JoyUnlock (-) from Input Monitoring and Accessibility, add it again (+), then run install.sh again: switching the old entry off and on is not enough."
fi
rm -rf "$tmp"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string><string>-v</string>${CONFIG:+<string>-c</string><string>$CONFIG</string>}</array>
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
