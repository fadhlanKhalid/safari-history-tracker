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
#
# Note for editors: macOS runs this with bash 3.2. Never put a heredoc inside
# $( ... ) there: bash 3.2 misreads quotes inside it.

set -u
umask 077

DATA_DIR="${SAFARI_TIME_HOME:-$HOME/.safari-time}"
DB="$DATA_DIR/history.db"
STATE="$DATA_DIR/state"
CONFIG="$DATA_DIR/config"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

# The config is parsed, never run as code: a hand-edited line such as
# "INTERVAL = 10" or a typo must neither kill nor silently confuse the tracker.
read_config() {  # file
  local raw line val key n=0 seen=""
  [ -f "$1" ] || return 0
  while IFS= read -r raw || [ -n "$raw" ]; do
    n=$((n + 1))
    line="${raw%%#*}"
    line="${line//[[:space:]]/}"     # values are numbers, so all blanks can go
    [ -z "$line" ] && continue
    val="${line#*=}"
    val="${val#[\"\']}"; val="${val%[\"\']}"
    key=$(printf '%s' "${line%%=*}" | tr '[:lower:]' '[:upper:]')   # "interval=5" works too
    case "$line" in *=*) ;; *) key="" ;; esac
    case "$key" in
      INTERVAL|IDLE_LIMIT|COUNT_VIDEO)
        case " $seen " in *" $key "*) CONFIG_DUP="$CONFIG_DUP${CONFIG_DUP:+, }$key (line $n wins)" ;; esac
        seen="$seen $key"
        eval "$key=\$val" ;;
      *) CONFIG_BAD="$CONFIG_BAD${CONFIG_BAD:+; }line $n: $raw" ;;
    esac
  done < "$1"
}

# Defaults; ~/.safari-time/config can override them (see README).
INTERVAL=5        # seconds between samples
IDLE_LIMIT=120    # stop counting after this many seconds without input
COUNT_VIDEO=1     # 1 = keep counting while a video plays in Safari
CONFIG_BAD=""   # config lines that could not be understood
CONFIG_DUP=""   # settings given more than once
read_config "$CONFIG"
INTERVAL="${SAFARI_TIME_INTERVAL:-$INTERVAL}"
IDLE_LIMIT="${SAFARI_TIME_IDLE_LIMIT:-$IDLE_LIMIT}"
COUNT_VIDEO="${SAFARI_TIME_COUNT_VIDEO:-$COUNT_VIDEO}"

mkdir -p "$DATA_DIR"
chmod 700 "$DATA_DIR"

# A hand-edited config must not crash or busy-loop the tracker. Problems are
# logged and also kept in config-errors, which `safari-time status` shows.
CONFIG_OK=1
CONFIG_ERRS=""
config_problem() {
  log "WARNING: $1"; CONFIG_OK=0; CONFIG_ERRS="$CONFIG_ERRS$1"$'\n'
}
# Prints the value as a plain decimal (so "08" is 8, not an octal error).
whole() {  # value min max
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  [ ${#1} -le 6 ] || return 1
  local n=$((10#$1))
  [ "$n" -ge "$2" ] && [ "$n" -le "$3" ] || return 1
  echo "$n"
}
[ -n "$CONFIG_BAD" ] && config_problem "not NAME=number, ignored: $CONFIG_BAD"
[ -n "$CONFIG_DUP" ] && config_problem "set more than once: $CONFIG_DUP"
if v=$(whole "$INTERVAL" 1 3600); then INTERVAL=$v
else config_problem "INTERVAL='$INTERVAL' must be 1-3600 seconds; using 5"; INTERVAL=5; fi
if v=$(whole "$IDLE_LIMIT" 10 86400); then IDLE_LIMIT=$v
else config_problem "IDLE_LIMIT='$IDLE_LIMIT' must be 10-86400 seconds; using 120"; IDLE_LIMIT=120; fi
case "$COUNT_VIDEO" in 0|1) ;; *) config_problem "COUNT_VIDEO='$COUNT_VIDEO' must be 0 or 1; using 1"; COUNT_VIDEO=1 ;; esac
if [ -n "$CONFIG_ERRS" ]; then printf '%s' "$CONFIG_ERRS" > "$DATA_DIR/config-errors"
else rm -f "$DATA_DIR/config-errors"; fi
GAP=$((INTERVAL * 3))   # a longer silence (sleep, lock) ends a visit
[ $GAP -lt 15 ] && GAP=15   # (but a slow check at a short interval must not split a visit)
FLUSH_EVERY=15          # seconds between database writes while on one page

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
  case "$IDLE" in ''|*[!0-9]*) IDLE=0 ;; esac
  screen_locked && return 1
  [ "$IDLE" -lt "$IDLE_LIMIT" ] && return 0
  [ "$COUNT_VIDEO" = "1" ] && safari_playing_video && return 0
  return 1
}

# The AppleScript lives in a variable, not a heredoc inside $( ), for bash 3.2.
# "is running" never launches Safari, so a quit between checks can't reopen it.
read -r -d '' FRONT_TAB_SCRIPT <<'APPLESCRIPT'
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

SAFARI_ACCESS="unknown"   # ok | denied | error | unknown

# Sets TAB to "URL<TAB>title" of the tab in front, or to nothing.
# (Not run in a subshell, so SAFARI_ACCESS updates stick.)
TAB=""
safari_tab() {
  local out rc err new
  TAB=""
  # stderr is captured in memory, so a check writes nothing to disk.
  out=$(osascript -e "$FRONT_TAB_SCRIPT" 2>&1; printf '\n%s' "$?")
  rc=${out##*$'\n'}; out=${out%$'\n'*}
  while [ "${out%$'\n'}" != "$out" ]; do out=${out%$'\n'}; done   # as $( ) would
  if [ "$rc" != "0" ]; then
    err=$out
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
  h="${h#www.}"
  printf '%s' "${h:-(unknown)}"   # e.g. "http:///x": never store an empty site
}

# The state file feeds `safari-time status`. Written when something changes and
# at least once a minute, not every tick, to keep disk writes low.
last_state=""
last_state_ts=0
write_state() {
  local s="safari=$SAFARI_ACCESS interval=$INTERVAL idle=$IDLE_LIMIT video=$COUNT_VIDEO ok=$CONFIG_OK cur=$last_id"
  if [ "$s" = "$last_state" ] && [ $(($1 - last_state_ts)) -lt 60 ]; then return; fi
  # current/current_start: the visit being recorded right now (its newest
  # seconds may not be in the database yet; `safari-time status` adds them).
  printf 'tick=%s\nsafari=%s\ninterval=%s\nidle_limit=%s\ncount_video=%s\nconfig_ok=%s\npid=%s\nstarted=%s\ncurrent=%s\ncurrent_start=%s\n' \
    "$1" "$SAFARI_ACCESS" "$INTERVAL" "$IDLE_LIMIT" "$COUNT_VIDEO" "$CONFIG_OK" "$$" "$STARTED" "$last_id" "$last_start" > "$STATE.tmp" &&
    mv -f "$STATE.tmp" "$STATE"
  last_state="$s"
  last_state_ts=$1
}

STARTED=$(date +%s)
log "tracker started (every ${INTERVAL}s, idle limit ${IDLE_LIMIT}s, count video: ${COUNT_VIDEO})"

last_id=""       # visit being extended
last_start=0
last_url=""
last_title=""
last_end=0       # end time kept in memory, written every FLUSH_EVERY seconds
last_flush=0
last_ts=0
last_data=0      # when the dashboard's data files were last refreshed
data_access=""
data_pid=""
video_kept=0   # 1 = the last check counted only because a video was playing

flush() {  # write the current visit's end (and title) to the database
  [ -n "$last_id" ] || return
  db "UPDATE visits SET end_ts=MAX(start_ts, $1), title='$(q "$last_title")' WHERE id=$last_id;"
  last_flush=$2
}

on_stop() {
  flush "$last_end" "$(date +%s)"
  [ -n "$last_id" ] && db "DELETE FROM visits WHERE id=$last_id AND end_ts <= start_ts;"
  # (no state write here: a reinstall deletes the state file and must only see the new run)
  log "tracker stopped"; exit 0
}
trap on_stop TERM INT HUP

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
      url="${TAB%%	*}"
      if [ "$url" != "$TAB" ]; then title=$(printf '%s' "${TAB#*	}" | tr '\r\n\t' '   '); fi
      case "$url" in
        http://*|https://*) ;;
        file://*)
          # our own dashboard is not browsing
          case "$url" in */dashboard.html*) [ "$title" = "Safari time" ] && url="" ;; esac ;;
        *) url="" ;;   # start page, blank tabs, settings, etc.
      esac
    fi
  fi

  # A switch (to another page or app) happened some time since the last
  # check; the midpoint is the best estimate of when.
  steady=0
  if [ "$last_ts" -gt 0 ] && [ "$now" -ge "$last_ts" ] && [ $((now - last_ts)) -le $GAP ]; then steady=1; fi
  mid=$now
  [ $steady -eq 1 ] && mid=$(( (last_ts + now) / 2 ))

  if [ -n "$last_id" ] && [ $steady -eq 1 ] && [ -n "$url" ] && [ "$url" = "$last_url" ]; then
    # Still on the same page.
    last_end=$now
    [ -n "$title" ] && last_title="$title"
    [ $((now - last_flush)) -ge $FLUSH_EVERY ] && flush "$last_end" "$now"
  else
    # The previous visit (if any) is over.
    if [ -n "$last_id" ]; then
      if [ $steady -eq 0 ]; then
        end=$last_end                  # slept or the clock jumped: it ended at the last check
      elif [ $front -eq 1 ] && [ $present -eq 0 ] && [ $video_kept -eq 1 ]; then
        end=$mid                       # the video stopped since the last check: keep the watching time
      elif [ $front -eq 1 ] && [ $present -eq 0 ] && [ "$IDLE" -gt 0 ]; then
        end=$((now - IDLE))            # went idle: it ended at the last input
      else
        end=$mid                       # switched page or app
      fi
      flush "$end" "$now"
      # A page seen at a single check has no length: don't keep it as a visit.
      db "DELETE FROM visits WHERE id=$last_id AND end_ts <= start_ts;"
      last_id=""
      last_url=""
    fi
    if [ -n "$url" ]; then
      start=$mid
      [ $steady -eq 0 ] && start=$now
      new_id=$(db "INSERT INTO visits(start_ts,end_ts,domain,url,title) VALUES($start,$now,'$(q "$(domain_of "$url")")','$(q "$url")','$(q "$title")'); SELECT last_insert_rowid();")
      if [ -n "$new_id" ]; then
        last_id="$new_id"; last_url="$url"; last_title="$title"; last_end=$now; last_flush=$now; last_start=$start
      fi
    fi
  fi

  video_kept=0
  [ $present -eq 1 ] && [ "$IDLE" -ge "$IDLE_LIMIT" ] && video_kept=1
  last_ts=$now
  write_state "$now"
  # The live dashboard: refresh its data files every 30 s and as soon as
  # Safari access changes (in the background, so checks keep their pace).
  if [ $((now - last_data)) -ge 30 ] || [ "$SAFARI_ACCESS" != "$data_access" ]; then
    if [ -z "$data_pid" ] || ! kill -0 "$data_pid" 2>/dev/null; then
      flush "$last_end" "$now"
      last_state=""; write_state "$now"     # fresh state, so the page shows the current visit
      [ -f "$DATA_DIR/safari-time" ] && { bash "$DATA_DIR/safari-time" _data $( [ "$last_data" -eq 0 ] && echo all) >/dev/null 2>>"$DATA_DIR/tracker.log" & data_pid=$!; }
      last_data=$now; data_access=$SAFARI_ACCESS
    fi
  fi
  sleep "$INTERVAL" &
  wait $!   # (so a stop signal is handled right away)
done
