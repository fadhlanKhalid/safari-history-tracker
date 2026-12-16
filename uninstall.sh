#!/bin/bash
# Stops and removes Safari Time Tracker. Your recorded history is kept unless
# you pass --purge.
set -u
DEST="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
LABEL="com.safari-time.tracker"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$PLIST"
rm -f "$DEST/tracker.sh" "$DEST/safari-time" "$DEST/dashboard.html"

if [ "${1:-}" = "--purge" ]; then
  rm -rf "$DEST"
  echo "Tracker removed, and all recorded history deleted."
else
  echo "Tracker removed. Your history is still in $DEST/history.db (run with --purge to delete it)."
fi
