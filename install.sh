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

if [ -t 1 ]; then B=$'\033[1m'; DIM=$'\033[2m'; GRN=$'\033[32m'; RED=$'\033[31m'; R=$'\033[0m'
else B=""; DIM=""; GRN=""; RED=""; R=""; fi
die() { echo "${RED}Error:${R} $*" >&2; exit 1; }

[ "$(uname)" = "Darwin" ] || die "this needs macOS."

# --- settings: keep what's in the config, change only what was passed --------
INTERVAL=5; IDLE_LIMIT=120; COUNT_VIDEO=1
# shellcheck disable=SC1090
[ -f "$CONFIG" ] && . "$CONFIG"
while [ $# -gt 0 ]; do
  case "$1" in
    --interval)   INTERVAL="${2:-}"; shift 2 || die "--interval needs a number" ;;
    --idle-limit) IDLE_LIMIT="${2:-}"; shift 2 || die "--idle-limit needs a number" ;;
    --no-video)   COUNT_VIDEO=0; shift ;;
    --video)      COUNT_VIDEO=1; shift ;;
    -h|--help)    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option '$1' (see ./install.sh --help)" ;;
  esac
done
case "$INTERVAL" in ''|*[!0-9]*|0) die "--interval must be a whole number of seconds, 1 or more" ;; esac
case "$IDLE_LIMIT" in ''|*[!0-9]*|0) die "--idle-limit must be a whole number of seconds, 1 or more" ;; esac

# --- files --------------------------------------------------------------------
mkdir -p "$DEST" "$HOME/Library/LaunchAgents"
chmod 700 "$DEST"
cp "$SRC/tracker.sh" "$SRC/safari-time" "$SRC/dashboard.template.html" "$DEST/"
chmod 700 "$DEST/tracker.sh" "$DEST/safari-time"
chmod 600 "$DEST/dashboard.template.html"
for f in history.db history.db-wal history.db-shm tracker.log dashboard.html state; do
  [ -f "$DEST/$f" ] && chmod 600 "$DEST/$f"
done

cat > "$CONFIG" <<CFG
# Safari Time Tracker settings. After editing, run: safari-time restart
INTERVAL=$INTERVAL        # seconds between checks
IDLE_LIMIT=$IDLE_LIMIT     # seconds without keyboard/mouse input before time stops counting
COUNT_VIDEO=$COUNT_VIDEO       # 1 = keep counting while a video plays in Safari, 0 = don't
CFG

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

# --- (re)start the LaunchAgent -----------------------------------------------
if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  # bootout returns before the job is gone; bootstrapping too early fails.
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || break
    sleep 0.5
  done
fi
rm -f "$DEST/state"   # so the permission check below only sees the new run
ok=0
for _ in 1 2 3 4 5; do
  if launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null; then ok=1; break; fi
  sleep 1
done
[ $ok -eq 1 ] || die "could not start the tracker (launchctl bootstrap failed). Try again in a few seconds."

# --- put `safari-time` on the PATH -------------------------------------------
linked=""
for dir in "$HOME/.local/bin" "$HOME/bin" "/opt/homebrew/bin" "/usr/local/bin"; do
  case ":$PATH:" in *":$dir:"*) ;; *) continue ;; esac
  if [ -d "$dir" ] && [ -w "$dir" ]; then
    ln -sf "$DEST/safari-time" "$dir/safari-time" && linked="$dir/safari-time" && break
  fi
done
if [ -z "$linked" ]; then
  mkdir -p "$HOME/.local/bin"
  ln -sf "$DEST/safari-time" "$HOME/.local/bin/safari-time"
fi

echo
echo "${GRN}✓${R} Tracker installed and running ${DIM}(every ${INTERVAL}s, idle limit ${IDLE_LIMIT}s)${R}"
if [ -n "$linked" ]; then
  echo "${GRN}✓${R} Command installed: ${B}safari-time${R}"
  CMD="safari-time"
else
  echo "${DIM}  To type just 'safari-time', add this line to ~/.zshrc and open a new terminal:${R}"
  echo "    export PATH=\"\$HOME/.local/bin:\$PATH\""
  CMD="~/.local/bin/safari-time"
fi

# --- one-time macOS permission ------------------------------------------------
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
    sleep 1
  fi
  i=$((i + 1))
done
[ -t 1 ] && printf "\r%-72s\r" ""
case "$result" in
  ok)
    echo "${GRN}✓${R} Recording. Browse as usual, then run ${B}$CMD report${R} to see your time." ;;
  denied)
    echo "${RED}✗${R} macOS blocked access to Safari."
    echo "  Open System Settings > Privacy & Security > Automation, find \"bash\" (or \"osascript\"), turn on \"Safari\","
    echo "  then run: $CMD restart" ;;
  *)
    echo "No problem. The next time you open a page in Safari, macOS will ask for the permission;"
    echo "then check that it's recording with: ${B}$CMD status${R}" ;;
esac
