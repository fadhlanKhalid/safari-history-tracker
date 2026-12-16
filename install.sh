#!/bin/bash
# Installs Safari Time Tracker for the current user and starts it.
#
#   ./install.sh                     install, or update keeping your settings
#   ./install.sh --interval 10       check every 10 seconds (default 5)
#   ./install.sh --idle-limit 300    stop counting after 5 minutes idle (default 120 s)
#   ./install.sh --no-video          don't count idle time while a video plays
#
# Code and data live in ~/.safari-time; a LaunchAgent keeps the tracker running
# in the background and starts it at every login.
set -eu
umask 077

SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
LABEL="com.safari-time.tracker"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"
CONFIG="$DEST/config"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then B=$'\033[1m'; DIM=$'\033[2m'; GRN=$'\033[32m'; RED=$'\033[31m'; R=$'\033[0m'
else B=""; DIM=""; GRN=""; RED=""; R=""; fi
die() { echo "${RED}Error:${R} $*" >&2; exit 1; }

[ "$(uname)" = "Darwin" ] || die "this needs macOS."

# --- settings: keep what's in the config, change only what was passed --------
INTERVAL=5; IDLE_LIMIT=120; COUNT_VIDEO=1
# The config is parsed, never run as code (same rules as tracker.sh), so a
# hand-edited "INTERVAL = 10" or a typo can't break the installer.
CONFIG_BAD=""; CONFIG_DUP=""
read_config() {  # file
  local raw line val key n=0 seen=""
  [ -f "$1" ] || return 0
  while IFS= read -r raw || [ -n "$raw" ]; do
    n=$((n + 1))
    line="${raw%%#*}"
    line="${line//[[:space:]]/}"
    [ -z "$line" ] && continue
    val="${line#*=}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
    key=$(printf '%s' "${line%%=*}" | tr '[:lower:]' '[:upper:]')   # "interval=5" works too
    case "$line" in *=*) ;; *) key="" ;; esac
    case "$key" in
      INTERVAL|IDLE_LIMIT|COUNT_VIDEO)
        case " $seen " in *" $key "*) CONFIG_DUP="$CONFIG_DUP    $key is set more than once; keeping line $n's value"$'\n' ;; esac
        seen="$seen $key"
        eval "$key=\$val" ;;
      *) CONFIG_BAD="$CONFIG_BAD    line $n: $raw"$'\n' ;;
    esac
  done < "$1"
}
read_config "$CONFIG"
FLAG_INTERVAL=0; FLAG_IDLE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --interval)   INTERVAL="${2:-}"; FLAG_INTERVAL=1; shift 2 || die "--interval needs a number" ;;
    --idle-limit) IDLE_LIMIT="${2:-}"; FLAG_IDLE=1; shift 2 || die "--idle-limit needs a number" ;;
    --no-video)   COUNT_VIDEO=0; shift ;;
    --video)      COUNT_VIDEO=1; shift ;;
    -h|--help)    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option '$1' (see ./install.sh --help)" ;;
  esac
done
# Same limits as tracker.sh; "08" means 8 (bash would read it as bad octal).
whole() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ ${#1} -le 6 ] || return 1
          local n=$((10#$1)); [ "$n" -ge "$2" ] && [ "$n" -le "$3" ] || return 1; echo "$n"; }
# A bad value from a flag is an error; a bad value left in the config is
# replaced by the default (re-running the installer is how you fix it).
if v=$(whole "$INTERVAL" 1 3600); then INTERVAL=$v
elif [ $FLAG_INTERVAL -eq 1 ]; then die "--interval must be a whole number of seconds from 1 to 3600"
else echo "Note: INTERVAL='$INTERVAL' in $CONFIG was invalid; resetting it to 5."; INTERVAL=5; fi
if v=$(whole "$IDLE_LIMIT" 10 86400); then IDLE_LIMIT=$v
elif [ $FLAG_IDLE -eq 1 ]; then die "--idle-limit must be a whole number of seconds from 10 to 86400"
else echo "Note: IDLE_LIMIT='$IDLE_LIMIT' in $CONFIG was invalid; resetting it to 120."; IDLE_LIMIT=120; fi
case "$COUNT_VIDEO" in 0|1) ;; *) echo "Note: COUNT_VIDEO='$COUNT_VIDEO' in $CONFIG was invalid; resetting it to 1."; COUNT_VIDEO=1 ;; esac
if [ -n "$CONFIG_DUP" ]; then echo "Note: in $CONFIG:"; printf '%s' "$CONFIG_DUP"; fi
if [ -n "$CONFIG_BAD" ]; then
  echo "Note: these lines in $CONFIG weren't NAME=number, so they were dropped:"
  printf '%s' "$CONFIG_BAD"
fi

# --- files --------------------------------------------------------------------
mkdir -p "$DEST" "$HOME/Library/LaunchAgents"
chmod 700 "$DEST"
cp "$SRC/tracker.sh" "$SRC/safari-time" "$SRC/uninstall.sh" "$SRC/dashboard.template.html" "$DEST/"
chmod 700 "$DEST/tracker.sh" "$DEST/safari-time" "$DEST/uninstall.sh"
chmod 600 "$DEST/dashboard.template.html"
cp "$SRC/dashboard.template.html" "$DEST/dashboard.html"   # the live page (it reads data-*.js beside it)
for f in history.db history.db-wal history.db-shm tracker.log dashboard.html data-history.js data-today.js state; do
  [ -f "$DEST/$f" ] && chmod 600 "$DEST/$f"
done

# Rewrite the config with the values above. An existing file keeps its
# comments, blank lines and order; only unreadable lines (reported above) go.
if [ -f "$CONFIG" ]; then
  awk -v I="$INTERVAL" -v L="$IDLE_LIMIT" -v V="$COUNT_VIDEO" '
    function emit(k, v, c) { printf "%-18s # %s\n", k "=" v, c; seen[k] = 1 }
    function cmt(raw, d) { if (!index(raw, "#")) return d; raw = substr(raw, index(raw, "#") + 1); sub(/^[ \t]+/, "", raw); sub(/\r$/, "", raw); return raw == "" ? d : raw }
    { raw = $0; line = raw; sub(/#.*/, "", line); gsub(/[ \t\r]/, "", line)
      if (line == "") { sub(/\r$/, "", raw); print raw; next }
      k = toupper(line); sub(/=.*/, "", k)
      if (!index(line, "=") || seen[k]) next
      if (k == "INTERVAL")    { emit(k, I, cmt(raw, "seconds between checks (1-3600)")); next }
      if (k == "IDLE_LIMIT")  { emit(k, L, cmt(raw, "seconds without keyboard/mouse input before time stops counting (10-86400)")); next }
      if (k == "COUNT_VIDEO") { emit(k, V, cmt(raw, "1 = keep counting while a video plays in Safari, 0 = don'"'"'t")); next }
    }
    END {
      if (!seen["INTERVAL"])    emit("INTERVAL", I, "seconds between checks (1-3600)")
      if (!seen["IDLE_LIMIT"])  emit("IDLE_LIMIT", L, "seconds without keyboard/mouse input before time stops counting (10-86400)")
      if (!seen["COUNT_VIDEO"]) emit("COUNT_VIDEO", V, "1 = keep counting while a video plays in Safari, 0 = don'"'"'t")
    }' "$CONFIG" > "$CONFIG.tmp" && mv -f "$CONFIG.tmp" "$CONFIG"
else
  {
    echo "# Safari Time Tracker settings: one NAME=number per line."
    echo "# Change them with: safari-time config --edit   (that also restarts the tracker)"
    printf '%-18s # %s\n' "INTERVAL=$INTERVAL" "seconds between checks (1-3600)" \
      "IDLE_LIMIT=$IDLE_LIMIT" "seconds without keyboard/mouse input before time stops counting (10-86400)" \
      "COUNT_VIDEO=$COUNT_VIDEO" "1 = keep counting while a video plays in Safari, 0 = don't"
  } > "$CONFIG"
fi

xml() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
XDEST=$(xml "$DEST")
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$XDEST/tracker.sh</string></array>
  <key>EnvironmentVariables</key>
  <dict><key>SAFARI_TIME_HOME</key><string>$XDEST</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$XDEST/tracker.log</string>
  <key>StandardErrorPath</key><string>$XDEST/tracker.log</string>
</dict>
</plist>
PLIST

# --- (re)start the LaunchAgent -----------------------------------------------
if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  # bootout returns before the job is gone; bootstrapping too early fails.
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || break
    sleep 0.5
  done
fi
PREV_ACCESS=$(sed -n 's/^safari=//p' "$DEST/state" 2>/dev/null || true)
rm -f "$DEST/state"   # so the checks below only see the new run
ok=0; err=""
for _ in 1 2 3 4 5; do
  if err=$(launchctl bootstrap "$DOMAIN" "$PLIST" 2>&1); then ok=1; break; fi
  sleep 1
done
[ $ok -eq 1 ] || die "could not start the tracker. launchctl said: ${err:-nothing}. Try again in a few seconds."

# Make sure it actually runs (its first check writes the state file).
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$DEST/state" ] && break; sleep 0.5; done
if [ ! -f "$DEST/state" ]; then
  echo "${RED}✗${R} The tracker was started but isn't running properly. Last lines of $DEST/tracker.log:" >&2
  tail -n 5 "$DEST/tracker.log" 2>/dev/null | sed 's/^/    /' >&2
  exit 1
fi
if [ "$(sed -n 's/^config_ok=//p' "$DEST/state")" = "0" ]; then
  echo "${RED}Note:${R} some settings in $CONFIG are invalid, so defaults are used. See $DEST/tracker.log"
fi

echo
echo "${GRN}✓${R} Tracker installed and running ${DIM}(every ${INTERVAL}s, idle limit ${IDLE_LIMIT}s)${R}"

# --- put `safari-time` on the PATH -------------------------------------------
# Link into a personal bin folder that is already on PATH (creating it if
# needed); never into Homebrew's folders.
linked=""
for dir in "$HOME/.local/bin" "$HOME/bin"; do
  case ":$PATH:" in *":$dir:"*) ;; *) continue ;; esac
  mkdir -p "$dir" 2>/dev/null || continue
  [ -w "$dir" ] || continue
  ln -sf "$DEST/safari-time" "$dir/safari-time" && linked="$dir/safari-time" && break
done
if [ -z "$linked" ]; then
  mkdir -p "$HOME/.local/bin"
  ln -sf "$DEST/safari-time" "$HOME/.local/bin/safari-time"
  case "${SHELL:-}" in
    */fish) RC="$HOME/.config/fish/config.fish"; LINE='fish_add_path $HOME/.local/bin' ;;
    */bash) RC="$HOME/.bash_profile"; LINE='export PATH="$HOME/.local/bin:$PATH"' ;;
    *)      RC="$HOME/.zshrc";        LINE='export PATH="$HOME/.local/bin:$PATH"' ;;
  esac
  SHORT_RC="~${RC#$HOME}"
  if grep -qsF "$LINE" "$RC"; then
    linked="pending"   # already added earlier; a new terminal window picks it up
  elif [ -t 0 ] && [ -t 1 ]; then
    printf "Add ~/.local/bin to your PATH in %s, so you can type just 'safari-time'? [Y/n] " "$SHORT_RC"
    read -r answer || { answer=n; echo; }
    case "$answer" in
      ""|[Yy]*) mkdir -p "$(dirname "$RC")"
                printf '\n# Added by Safari Time Tracker\n%s\n' "$LINE" >> "$RC" && linked="pending" ;;
    esac
  fi
fi

if [ "$linked" = "pending" ]; then
  echo "${GRN}✓${R} Command installed: ${B}safari-time${R} ${DIM}(works in new terminal windows; in this one use ~/.local/bin/safari-time)${R}"
  CMD="safari-time"
elif [ -n "$linked" ]; then
  echo "${GRN}✓${R} Command installed: ${B}safari-time${R}"
  CMD="safari-time"
else
  echo "${DIM}  To type just 'safari-time', run this once, then open a new terminal window:${R}"
  echo "    echo '$LINE' >> $SHORT_RC"
  CMD="~/.local/bin/safari-time"
fi

# The live dashboard: opened once in Safari so it can be bookmarked; it then
# updates itself while the tracker runs. No terminal needed after this.
show_dashboard() {
  bash "$DEST/safari-time" _data all >/dev/null 2>&1 || true
  echo
  echo "${B}Your dashboard:${R} $DEST/dashboard.html"
  if command -v open >/dev/null 2>&1 && open -a Safari "$DEST/dashboard.html" 2>/dev/null; then
    echo "It's open in Safari now. ${B}Bookmark it (⌘D)${R} and open the bookmark whenever you like:"
  else
    echo "Open that file in Safari and ${B}bookmark it (⌘D)${R}:"
  fi
  echo "it updates itself every 30 seconds, with all of your history."
}

# --- one-time macOS permission ------------------------------------------------
if [ "$PREV_ACCESS" = "ok" ]; then
  # Allowed before; confirm with the new run rather than trusting the old state.
  now_access=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    now_access=$(sed -n 's/^safari=//p' "$DEST/state" 2>/dev/null || true)
    case "$now_access" in ok|denied) break ;; esac
    sleep 0.5
  done
  case "$now_access" in
    ok)
      echo "${GRN}✓${R} Safari access confirmed. Updated and recording."
      show_dashboard; exit 0 ;;
    denied)
      echo "${RED}✗${R} Updated, but macOS now blocks access to Safari."
      echo "  Open System Settings > Privacy & Security > Automation, find \"bash\" (or \"osascript\") and turn on \"Safari\"."
      echo "  Recording then resumes by itself within a few seconds. The dashboard shows when it does."
      show_dashboard; exit 0 ;;
    *)
      echo "${GRN}✓${R} Updated. Safari access was allowed before; it's checked again the next time Safari is in front."
      show_dashboard; exit 0 ;;
  esac
fi
echo
echo "${B}Last step:${R} switch to Safari and open any web page."
echo "macOS will ask whether ${B}\"bash\"${R} (or ${B}\"osascript\"${R}) may control ${B}\"Safari\"${R}. Click ${B}OK${R}/${B}Allow${R}."
echo "${DIM}(The tracker is a script, so macOS names the program that runs it. It only reads the URL and title of the front tab.)${R}"
echo
result=""
spin='|/-\'
i=0
while [ $i -lt 180 ]; do
  s=$(sed -n 's/^safari=//p' "$DEST/state" 2>/dev/null || true)
  case "$s" in ok|denied) result="$s"; break ;; esac
  if [ -t 0 ] && [ -t 1 ]; then
    printf "\r%s Waiting for you to open a page in Safari... (press Enter to skip) " "${spin:$((i % 4)):1}"
    if read -r -t 1 _ 2>/dev/null; then result="skipped"; break; fi
  else
    [ $i -eq 0 ] && echo "Waiting up to 30 seconds for you to open a page in Safari..."
    [ $i -ge 30 ] && { result="timeout"; break; }
    sleep 1
  fi
  i=$((i + 1))
done
[ -t 1 ] && printf "\r%-72s\r" ""
case "$result" in
  ok)
    echo "${GRN}✓${R} Recording. Browse as usual." ;;
  denied)
    echo "${RED}✗${R} macOS blocked access to Safari."
    echo "  Open System Settings > Privacy & Security > Automation, find \"bash\" (or \"osascript\") and turn on \"Safari\"."
    echo "  Recording then resumes by itself within a few seconds; the dashboard shows when it does."
    echo "  ${DIM}If \"bash\" isn't in that list, see Troubleshooting in the README.${R}" ;;
  timeout)
    echo "Didn't see Safari in time; that's fine. The next time you open a page in Safari, macOS will ask for the permission."
    echo "The dashboard shows whether it's recording." ;;
  *)
    echo "No problem. The next time you open a page in Safari, macOS will ask for the permission."
    echo "The dashboard shows whether it's recording." ;;
esac
show_dashboard
