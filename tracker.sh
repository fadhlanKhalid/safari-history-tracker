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

DATA_DIR="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
DB="$DATA_DIR/history.db"
INTERVAL="${SAFARI_TIME_INTERVAL:-5}"        # seconds between samples
IDLE_LIMIT="${SAFARI_TIME_IDLE_LIMIT:-120}"  # stop counting after this many idle seconds
COUNT_MEDIA="${SAFARI_TIME_COUNT_MEDIA:-1}"  # 1 = keep counting while Safari plays video
GAP=$((INTERVAL * 3))                        # a longer silence (sleep, lock) ends a visit

mkdir -p "$DATA_DIR"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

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

# Safari (WebKit) holds a "prevent display sleep" assertion while a video plays.
safari_playing_media() {
  pmset -g assertions 2>/dev/null | grep -E 'PreventUserIdle(Display|System)Sleep' | grep -qiE 'webkit|safari'
}

user_is_present() {
  screen_locked && return 1
  local idle
  idle=$(idle_seconds)
  [ -z "$idle" ] && return 0
  [ "$idle" -lt "$IDLE_LIMIT" ] && return 0
  [ "$COUNT_MEDIA" = "1" ] && safari_playing_media && return 0
  return 1
}

warned_permission=0

# Prints "URL<TAB>title" of the tab in front, or nothing.
safari_tab() {
  local out
  out=$(osascript 2>&1 <<'APPLESCRIPT'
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
  if [ $? -ne 0 ]; then
    if [ $warned_permission -eq 0 ]; then
      case "$out" in
        *-1743*|*"Not authorized"*)
          log "ERROR: not allowed to read Safari's tabs. Open System Settings > Privacy & Security > Automation and allow it to control Safari." ;;
        *) log "osascript error: $out" ;;
      esac
      warned_permission=1
    fi
    return
  fi
  warned_permission=0
  printf '%s' "$out"
}

domain_of() {
  local h="${1#*://}"
  h="${h%%/*}"; h="${h%%\?*}"; h="${h%%#*}"; h="${h##*@}"; h="${h%%:*}"
  h=$(printf '%s' "$h" | tr 'A-Z' 'a-z')
  printf '%s' "${h#www.}"
}

log "tracker started (interval ${INTERVAL}s, idle limit ${IDLE_LIMIT}s, db $DB)"

last_id=""
last_url=""
last_ts=0

while true; do
  now=$(date +%s)
  url=""
  title=""

  if safari_is_front && user_is_present; then
    tab=$(safari_tab)
    url="${tab%%	*}"
    if [ "$url" != "$tab" ]; then title="${tab#*	}"; fi
    case "$url" in
      http://*|https://*|file://*) ;;
      *) url="" ;;   # start page, blank tabs, settings, etc.
    esac
  fi

  sql=""
  continuous=0
  if [ -n "$last_id" ] && [ $((now - last_ts)) -le $GAP ]; then
    continuous=1
    # The previous page stayed in front until now.
    sql="UPDATE visits SET end_ts=$now WHERE id=$last_id;"
  fi

  if [ -z "$url" ]; then
    [ -n "$sql" ] && db "$sql"
    last_id=""
    last_url=""
  elif [ $continuous -eq 1 ] && [ "$url" = "$last_url" ]; then
    db "$sql UPDATE visits SET title='$(q "$title")' WHERE id=$last_id AND title IS NOT '$(q "$title")';"
  else
    new_id=$(db "$sql INSERT INTO visits(start_ts,end_ts,domain,url,title) VALUES($now,$now,'$(q "$(domain_of "$url")")','$(q "$url")','$(q "$title")'); SELECT last_insert_rowid();")
    if [ -n "$new_id" ]; then
      last_id="$new_id"
      last_url="$url"
    else
      last_id=""
      last_url=""
    fi
  fi

  last_ts=$now
  sleep "$INTERVAL"
done
