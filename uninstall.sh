#!/bin/bash
# Stops and removes Safari Time Tracker. Your recorded history is kept unless
# you pass --purge.
set -u
DEST="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
LABEL="com.safari-time.tracker"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$PLIST"
rm -f "$DEST/tracker.sh" "$DEST/safari-time" "$DEST/uninstall.sh" "$DEST/dashboard.template.html" "$DEST/dashboard.html" "$DEST/state" "$DEST/.osascript.err"
for dir in "$HOME/.local/bin" "$HOME/bin" "/opt/homebrew/bin" "/usr/local/bin"; do
  link="$dir/safari-time"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$DEST/safari-time" ]; then rm -f "$link"; fi
done

if [ "${1:-}" = "--purge" ]; then
  rm -rf "$DEST"
  echo "Tracker removed, and all recorded history deleted."
else
  echo "Tracker removed. Your history is kept in $DEST (to delete it as well: rm -rf \"$DEST\")."
fi
echo "To also withdraw the Safari permission: System Settings > Privacy & Security > Automation > bash (or osascript) > turn off Safari."
