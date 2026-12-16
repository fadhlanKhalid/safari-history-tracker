#!/bin/bash
# Stops and removes Safari Time Tracker. Your recorded history is kept unless
# you pass --purge.
set -u
LABEL="com.safari-time.tracker"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
# Where it was installed: read it from the LaunchAgent if there is one.
DEST=""
[ -f "$PLIST" ] && DEST=$(sed -n 's|.*<key>SAFARI_TIME_HOME</key><string>\(.*\)</string>.*|\1|p' "$PLIST" |
                        sed 's/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g')
DEST="${DEST:-${SAFARI_TIME_HOME:-$HOME/.safari-time}}"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$PLIST"
rm -f "$DEST/tracker.sh" "$DEST/safari-time" "$DEST/uninstall.sh" "$DEST/dashboard.template.html" "$DEST/dashboard.html" "$DEST/state" "$DEST/.osascript.err" "$DEST/config-errors"
for dir in "$HOME/.local/bin" "$HOME/bin" "/opt/homebrew/bin" "/usr/local/bin"; do
  link="$dir/safari-time"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$DEST/safari-time" ]; then rm -f "$link"; fi
done

# Take out the PATH line the installer may have added (and only that line).
for rc in "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.config/fish/config.fish"; do
  [ -f "$rc" ] && grep -q '^# Added by Safari Time Tracker$' "$rc" || continue
  tmp="$rc.safari-time.tmp"
  awk 'skip { skip = 0; next } $0 == "# Added by Safari Time Tracker" { skip = 1; next } { print }' "$rc" > "$tmp" &&
    cat "$tmp" > "$rc" && rm -f "$tmp" && echo "Removed the PATH line it added to ${rc/#$HOME/\~}."
done

if [ "${1:-}" = "--purge" ]; then
  # Only delete a folder that is clearly ours.
  case "$DEST" in ""|/|"$HOME"|"$HOME/") echo "Refusing to delete '$DEST'." >&2; exit 1 ;; esac
  if [ -d "$DEST" ] && [ ! -f "$DEST/history.db" ] && [ ! -f "$DEST/config" ] && [ ! -f "$DEST/tracker.log" ]; then
    echo "Refusing to delete '$DEST': it doesn't look like a Safari Time Tracker folder." >&2; exit 1
  fi
  rm -rf "$DEST"
  echo "Tracker removed, and all recorded history deleted."
else
  echo "Tracker removed. Your history is kept in $DEST (to delete it as well: rm -rf \"$DEST\")."
fi
echo "To also withdraw the Safari permission: System Settings > Privacy & Security > Automation > bash (or osascript) > turn off Safari."
