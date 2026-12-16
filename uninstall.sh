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
rm -f "$DEST/tracker.sh" "$DEST/safari-time" "$DEST/uninstall.sh" "$DEST/dashboard.template.html" "$DEST/dashboard.html" "$DEST/data-history.js" "$DEST/data-today.js" "$DEST/data-history.js.tmp" "$DEST/data-today.js.tmp" "$DEST/state" "$DEST/.osascript.err" "$DEST/config-errors"
for dir in "$HOME/.local/bin" "$HOME/bin" "/opt/homebrew/bin" "/usr/local/bin"; do
  link="$dir/safari-time"
  if [ -L "$link" ] && [ "$(readlink "$link")" = "$DEST/safari-time" ]; then rm -f "$link"; fi
done

# Take out the PATH line the installer may have added (and only that line).
for rc in "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.config/fish/config.fish"; do
  [ -f "$rc" ] && grep -q '^# Added by Safari Time Tracker$' "$rc" || continue
  tmp="$rc.safari-time.tmp"
  # Drop the marker, the PATH line after it (only if it is one), and the blank line before it.
  awk -v m="# Added by Safari Time Tracker" '
    $0 == m { if (held && prev == "") held = 0; skip = 1; next }
    skip    { skip = 0; if ($0 ~ /\.local\/bin/) next }
            { if (held) print prev; prev = $0; held = 1 }
    END     { if (held) print prev }' "$rc" > "$tmp" &&
    cat "$tmp" > "$rc" && rm -f "$tmp" && echo "Removed the PATH line it added to ${rc/#$HOME/\~}."
  [ -s "$rc" ] || rm -f "$rc"   # it held nothing but that line (the installer created it)
done

PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1
if [ $PURGE -eq 0 ] && [ -t 0 ] && [ -t 1 ] && [ -f "$DEST/history.db" ]; then
  printf "Also delete your recorded history in %s? [y/N] " "$DEST"
  read -r answer || { answer=n; echo; }
  case "$answer" in [Yy]*) PURGE=1 ;; esac
fi

if [ $PURGE -eq 1 ]; then
  # Delete only the tracker's own files, never the folder's other contents.
  rm -f "$DEST/history.db" "$DEST/history.db-wal" "$DEST/history.db-shm" "$DEST/history.db-journal" \
        "$DEST/config" "$DEST/tracker.log" "$DEST"/.report.* "$DEST/dashboard.html.tmp"
  if rmdir "$DEST" 2>/dev/null; then
    echo "Tracker removed, and all recorded history deleted."
  else
    echo "Tracker removed, and all recorded history deleted. Other files in $DEST were left alone."
  fi
else
  echo "Tracker removed. Your history is kept in $DEST (to delete it too: rm -f \"$DEST\"/history.db*)."
fi
echo "To also withdraw the Safari permission: System Settings > Privacy & Security > Automation > bash (or osascript) > turn off Safari."
