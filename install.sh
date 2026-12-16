#!/bin/bash
# Installs Safari Time Tracker for the current user and starts it.
# Code and data live in ~/.safari-time; a LaunchAgent keeps the tracker running
# in the background and starts it again at every login.
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
LABEL="com.safari-time.tracker"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [ "$(uname)" != "Darwin" ]; then
  echo "This needs macOS." >&2; exit 1
fi

mkdir -p "$DEST" "$HOME/Library/LaunchAgents"
cp "$SRC/tracker.sh" "$SRC/safari-time" "$SRC/dashboard.html" "$DEST/"
chmod +x "$DEST/tracker.sh" "$DEST/safari-time"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DEST/tracker.sh</string></array>
  <key>EnvironmentVariables</key>
  <dict><key>SAFARI_TIME_HOME</key><string>$DEST</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$DEST/tracker.log</string>
  <key>StandardErrorPath</key><string>$DEST/tracker.log</string>
</dict>
</plist>
PLIST

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"

cat <<MSG

Safari Time Tracker is installed and running.

One more step: switch to Safari and open any web page. macOS will ask whether
"bash" (or "osascript") may control Safari. Click Allow. Without that, nothing
is recorded. If you missed the prompt, turn it on under
System Settings > Privacy & Security > Automation.

Then, any time:
  $DEST/safari-time report     # open the dashboard
  $DEST/safari-time today      # quick summary in the terminal
  $DEST/safari-time status     # check that it is recording

Tip: add an alias to ~/.zshrc so you can just type "safari-time":
  alias safari-time="$DEST/safari-time"
MSG
