#!/bin/bash
# Safari Time Tracker - background sampler.
#
# Every few seconds it checks whether Safari is the app in front and you are
# actually at the computer. If so, it reads the URL and title of the current
# tab and records how long that page stays in front. Consecutive samples of the
# same page are merged into one visit with a start and an end time.
#
# Uses only tools that ship with macOS: bash 3.2, osascript, sqlite3,
# lsappinfo, ioreg and pmset. Runs as a LaunchAgent (see install.sh).

set -u
umask 077

DATA_DIR="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
DB="$DATA_DIR/history.db"
STATE="$DATA_DIR/state"
CONFIG="$DATA_DIR/config"

# Defaults; ~/.safari-time/config can override them (see README).
INTERVAL=5        # seconds between samples
IDLE_LIMIT=120    # stop counting after this many seconds without input
COUNT_VIDEO=1     # 1 = keep counting while a video plays in Safari
# shellcheck disable=SC1090
[ -f "$CONFIG" ] && . "$CONFIG"
INTERVAL="${SAFARI_TIME_INTERVAL:-$INTERVAL}"
IDLE_LIMIT="${SAFARI_TIME_IDLE_LIMIT:-$IDLE_LIMIT}"
COUNT_VIDEO="${SAFARI_TIME_COUNT_VIDEO:-$COUNT_VIDEO}"

mkdir -p "$DATA_DIR"
chmod 700 "$DATA_DIR"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

# A hand-edited config must not crash or busy-loop the tracker.
CONFIG_OK=1
is_count() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -ge "$2" ] 2>/dev/null; }
if ! is_count "$INTERVAL" 1 || [ "$INTERVAL" -gt 3600 ]; then
  log "WARNING: INTERVAL='$INTERVAL' in $CONFIG is not a number of seconds (1-3600); using 5"; INTERVAL=5; CONFIG_OK=0
fi
if ! is_count "$IDLE_LIMIT" 1; then
  log "WARNING: IDLE_LIMIT='$IDLE_LIMIT' in $CONFIG is not a number of seconds; using 120"; IDLE_LIMIT=120; CONFIG_OK=0
fi
case "$COUNT_VIDEO" in 0|1) ;; *) log "WARNING: COUNT_VIDEO='$COUNT_VIDEO' in $CONFIG must be 0 or 1; using 1"; COUNT_VIDEO=1; CONFIG_OK=0 ;; esac
GAP=$((INTERVAL * 3))   # a longer silence (sleep, lock) ends a visit

db() { sqlite3 -cmd ".timeout 3000" "$DB" "$@"; }

db >/dev/null <<'SQL'
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS visits(
  id       INTEGER PRIMARY KEY,
  start_ts INTEGER NOT NULL,   -- unix seconds
  end_ts   INTEGER NOT NULL,   -- unix seconds
  domain   TEXT,
  url      TEXT,
  title    TEXT
);
CREATE INDEX IF NOT EXISTS visits_start ON visits(start_ts);
SQL

# SQL string literal escaping.
q() { printf '%s' "$1" | sed "s/'/''/g"; }

safari_is_front() {
  local asn
  asn=$(lsappinfo front 2>/dev/null) || return 1
  lsappinfo info -only bundleid "$asn" 2>/dev/null | grep -q '"com.apple.Safari"'
}

idle_seconds() {
  ioreg -c IOHIDSystem 2>/dev/null | awk '/HIDIdleTime/ { print int($NF / 1000000000); exit }'
}

screen_locked() {
  ioreg -n Root -d1 2>/dev/null | grep -q '"CGSSessionScreenIsLocked"=Yes'
}

# WebKit keeps the display awake while a video plays (audio alone only keeps
# the system awake, so background music does not count).
safari_playing_video() {
  pmset -g assertions 2>/dev/null | grep 'PreventUserIdleDisplaySleep' | grep -qiE 'webkit|safari'
}

# Sets IDLE to the idle seconds. Returns 0 if the user is at the computer.
IDLE=0
user_is_present() {
  IDLE=$(idle_seconds)
  [ -z "$IDLE" ] && IDLE=0
  screen_locked && return 1
  [ "$IDLE" -lt "$IDLE_LIMIT" ] && return 0
  [ "$COUNT_VIDEO" = "1" ] && safari_playing_video && return 0
  return 1
}

SAFARI_ACCESS="unknown"   # ok | denied | error | unknown
ERRFILE="$DATA_DIR/.osascript.err"

# Sets TAB to "URL<TAB>title" of the tab in front, or to nothing.
# (Not run in a subshell, so SAFARI_ACCESS updates stick.)
TAB=""
safari_tab() {
  local out rc
  TAB=""
  out=$(osascript 2>"$ERRFILE" <<'APPLESCRIPT'
-- "is running" never launches Safari, so a quit between checks can't reopen it.
if application "Safari" is not running then return ""
tell application "Safari"
  if (count of documents) is 0 then return ""
  set d to front document
  set u to URL of d
  if u is missing value then return ""
  set t to name of d
  if t is missing value then set t to ""
  return u & (character id 9) & t
end tell
APPLESCRIPT
)
  rc=$?
  if [ $rc -ne 0 ]; then
    local err new
    err=$(cat "$ERRFILE" 2>/dev/null)
    case "$err" in
      *-1743*|*"Not authorized"*|*"not allowed"*) new="denied" ;;
      *) new="error" ;;
    esac
    if [ "$new" != "$SAFARI_ACCESS" ]; then
      if [ "$new" = "denied" ]; then
        log "ERROR: macOS is not letting the tracker read Safari's tabs. Allow it under System Settings > Privacy & Security > Automation."
      else
        log "osascript error: $err"
      fi
    fi
    SAFARI_ACCESS="$new"
    return
  fi
  if [ "$SAFARI_ACCESS" != "ok" ]; then log "Reading Safari's tabs: OK"; fi
  SAFARI_ACCESS="ok"
  TAB="$out"
}

domain_of() {
  case "$1" in file://*) printf 'Local files'; return ;; esac
  local h="${1#*://}"
  h="${h%%/*}"; h="${h%%\?*}"; h="${h%%#*}"; h="${h##*@}"
  case "$h" in
    \[*) h="${h%%]*}]" ;;   # IPv6 literal, keep the brackets
    *) h="${h%%:*}" ;;
  esac
  h=$(printf '%s' "$h" | tr 'A-Z' 'a-z')
  printf '%s' "${h#www.}"
}

write_state() {
  printf 'tick=%s\nsafari=%s\ninterval=%s\nidle_limit=%s\ncount_video=%s\nconfig_ok=%s\npid=%s\n' \
    "$1" "$SAFARI_ACCESS" "$INTERVAL" "$IDLE_LIMIT" "$COUNT_VIDEO" "$CONFIG_OK" "$$" > "$STATE.tmp" && mv -f "$STATE.tmp" "$STATE"
}

log "tracker started (every ${INTERVAL}s, idle limit ${IDLE_LIMIT}s, count video: ${COUNT_VIDEO})"

OWN_REPORT="file://$DATA_DIR/"
OWN_REPORT_ENC="file://$(printf '%s' "$DATA_DIR" | sed 's/ /%20/g')/"

last_id=""
last_url=""
last_ts=0

while true; do
  now=$(date +%s)
  url=""
  title=""
  present=0
  front=0

  if safari_is_front; then
    front=1
    if user_is_present; then
      present=1
      safari_tab
      tab="$TAB"
      url="${tab%%	*}"
      if [ "$url" != "$tab" ]; then title="${tab#*	}"; fi
      case "$url" in
        "$OWN_REPORT"*|"$OWN_REPORT_ENC"*) url="" ;;   # our own dashboard
        http://*|https://*|file://*) ;;
        *) url="" ;;   # start page, blank tabs, settings, etc.
      esac
    fi
  fi

  # A switch (to another page, another app) happened at some point since the
  # last check; the midpoint is the best estimate of when.
  mid=$now
  if [ "$last_ts" -gt 0 ] && [ "$now" -ge "$last_ts" ] && [ $((now - last_ts)) -le $GAP ]; then
    mid=$(( (last_ts + now) / 2 ))
  fi

  sql=""
  continuous=0
  if [ -n "$last_id" ] && [ "$now" -ge "$last_ts" ] && [ $((now - last_ts)) -le $GAP ]; then
    continuous=1
    if [ -n "$url" ] && [ "$url" = "$last_url" ]; then
      end=$now                 # still on the same page
    elif [ $front -eq 1 ] && [ $present -eq 0 ] && [ "$IDLE" -gt 0 ]; then
      end=$((now - IDLE))      # went idle: it ended at the last input
    else
      end=$mid                 # switched page or app
    fi
    sql="UPDATE visits SET end_ts=MAX(start_ts, $end) WHERE id=$last_id;"
  fi

  if [ -z "$url" ]; then
    [ -n "$sql" ] && db "$sql"
    last_id=""
    last_url=""
  elif [ $continuous -eq 1 ] && [ "$url" = "$last_url" ]; then
    db "$sql UPDATE visits SET title='$(q "$title")' WHERE id=$last_id AND title IS NOT '$(q "$title")';"
  else
    new_id=$(db "$sql INSERT INTO visits(start_ts,end_ts,domain,url,title) VALUES($mid,$now,'$(q "$(domain_of "$url")")','$(q "$url")','$(q "$title")'); SELECT last_insert_rowid();")
    if [ -n "$new_id" ]; then
      last_id="$new_id"
      last_url="$url"
    else
      last_id=""
      last_url=""
    fi
  fi

  last_ts=$now
  write_state "$now"
  sleep "$INTERVAL"
done
