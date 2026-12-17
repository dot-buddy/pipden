#!/bin/bash
# Replaces the running pipden with a new build: build → wait until recordings end and every Claude is idle → quit (saves) → install → reopen.
# Can be called from a tab (it detaches). Other programs running in shells stop with it.
# "Recordings" are the programs listed in ~/.config/pipden/busy-programs.
# Rehearsal: with PIPDEN_DEST=<app> PIPDEN_HOME=<folder> only that app is replaced (it opens in the background) and recordings are not waited for.
# PIPDEN_NOW=1: do not wait for everyone. Once this tab is idle, give the others at most 90 seconds and go (cut-off replies are told to continue after the restart). An update that is already waiting is cancelled.
# Usage: scripts/update.sh ["message for this tab's Claude after the restart"]    Log: ~/Library/Application Support/pipden/update.log
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
DIR="${PIPDEN_HOME:-$HOME/Library/Application Support/pipden}"; LOG="$DIR/update.log"; NEXT="$DIR/next.app"
if [ "${1:-}" = --child ]; then shift; else
  # The waiting part runs outside the tab, where the app takes no commands unless the user allows it.
  if [ "$("${PIPDEN_DEST:-$HOME/Applications/pipden.app}/Contents/Helpers/pipden" ping --outside 2>/dev/null)" = no ]; then
    echo 'Turn on "Let programs outside pipden control it" in Settings first. This script needs it.' >&2; exit 1
  fi   # an environment variable would leak into the new app's tabs and the next update would run inside a tab (2026-12-15)
  [ -n "${PIPDEN_FROM:-}" ] || ./scripts/build.sh || exit 1
  # Set this build aside: it is the one installed even if the source changes while waiting, and nothing is built while the app is down.
  rm -rf "$NEXT"; mv "${PIPDEN_FROM:-dist/pipden.app}" "$NEXT" || exit 1
  if P=$(cat "$DIR/update.pid" 2>/dev/null) && [[ "$(ps -o command= -p "$P")" = *"update.sh --child"* ]]; then
    [ -n "${PIPDEN_NOW:-}" ] || { echo "An update is already waiting (pid $P) and will install this build."; exit 0; }
    kill "$P"; while ps -p "$P" >/dev/null; do sleep .2; done
  fi
  perl -MPOSIX -e 'exit if fork; POSIX::setsid(); exec @ARGV' "$PWD/scripts/update.sh" --child "$@" </dev/null >>"$LOG" 2>&1
  echo "Waiting: it will swap when nothing is recording and every Claude is idle. Log: $LOG"; exit 0
fi
{   # read the whole file before starting, so editing it while waiting changes nothing
APP="${PIPDEN_DEST:-$HOME/Applications/pipden.app}"; OPEN=()
[ -n "${PIPDEN_DEST:-}" ] && { OPEN=(-g -n --env PIPDEN_BACKGROUND=1 --env "PIPDEN_HOME=$PIPDEN_HOME"); export PIPDEN_SOCKET="$PIPDEN_HOME/control.sock"; }
BUSY="$HOME/.config/pipden/busy-programs"   # programs that must not be interrupted, such as a recorder: one pgrep -f pattern per line
recording() { [ -z "${PIPDEN_DEST:-}" ] && [ -s "$BUSY" ] && while IFS= read -r p || [ -n "$p" ]; do [ -z "$p" ] || ! pgrep -f "$p" >/dev/null || return 0; done <"$BUSY" && return 1; return 1; }
BIN="^$APP/Contents/MacOS/pipden"; CLI="$APP/Contents/Helpers/pipden"; TAB="${PIPDEN_TAB_ID:-}"   # BIN is a pattern: only the app itself, not a command that mentions its path
echo "== $(date '+%F %T') start"
echo $$ >"$DIR/update.pid"; trap 'rm -f "$DIR/update.pid"' EXIT
gone=0   # the app is not running
calm=0 limit=1800   # background shells and subagents do not come back and a pending question (<ask>) is lost, so wait up to 30 minutes after the last work
mine() { pgrep -a -f "$BIN" >/dev/null || return 0   # not running: nothing to wait for
"$CLI" tree --json 2>/dev/null | /usr/bin/python3 -c 'import json,sys
t=[s for w in json.load(sys.stdin)["all"] for p in w["panes"] for s in p["surfaces"] if s["id"]==sys.argv[1]]
sys.exit(not(not t or t[0].get("claude",{}).get("status","idle")=="idle"))' "$TAB"; }
if [ -n "${PIPDEN_NOW:-}" ]; then
  until mine && ! recording; do sleep 2; done
  for _ in $(seq 45); do grep -q '<running>' <<<"$("$CLI" tree 2>/dev/null)" || break; sleep 2; done
  calm=4
fi
unset PIPDEN_NOW
while [ $calm -lt 4 ]; do   # must be quiet four times in a row, 5 seconds apart
  if T=$("$CLI" tree 2>/dev/null); then gone=0; else gone=$((gone+1)); [ $gone -lt 60 ] || { echo "the app has not been running for 5 minutes, giving up"; exit 1; }; fi
  grep -q '<running>' <<<"$T" && limit=$((SECONDS+1800))
  if [ $gone -gt 0 ] || recording || grep -q '<running>' <<<"$T" || { [ $SECONDS -lt $limit ] && grep -qE '[0-9]+ (BG|Sub)|<ask>' <<<"$T"; }; then calm=0; else calm=$((calm+1)); fi
  sleep 5
done
export CLI; DRAFTS="$(dirname "$LOG")/drafts.json"
rm -f "$DRAFTS"   # an old one must never be typed in again
/usr/bin/python3 scripts/drafts.py save "$DRAFTS" || { echo "could not save the unsent texts, giving up"; exit 1; }
pkill -TERM -f "$BIN"
for _ in $(seq 60); do pgrep -f "$BIN" >/dev/null || break; sleep .5; done
pgrep -f "$BIN" >/dev/null && { echo "it did not quit, giving up"; exit 1; }
PIPDEN_FROM="$NEXT" ./scripts/install.sh || echo "install failed, reopening the existing version"
rm -f "$DIR/update.pid"; trap - EXIT   # installed: an update started from here on must not be told that this one will install it
: >"$DIR/updated"   # everything comes back, even with "Resume Claude conversations" off
# Open with an empty environment so this tab's variables do not get into the new app.
env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" SHELL="$SHELL" TMPDIR="$TMPDIR" SSH_AUTH_SOCK="${SSH_AUTH_SOCK:-}" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  open "${OPEN[@]+"${OPEN[@]}"}" "$APP"
/usr/bin/python3 scripts/drafts.py restore "$DRAFTS" "$TAB" "${1:-}"   # last argument: what to tell the tab that started this
echo "== $(date '+%F %T') end"
exit; }
