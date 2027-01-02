#!/usr/bin/env bash
set -uo pipefail

runner="${1:-}"; work="${2:-}"; after="${3:-}"; poll="${4:-}"; reserve="${5:-}"; what="${6:-}"
kill_tree="${7:-}"; at="${8:-}"
refuse(){
  echo "$3" >&2
  [ ! -d "$work" ] || { printf '%s\n' "$2" > "$work/backstop.refused"; } 2>/dev/null
  exit "$1"
}
case "$runner:$after:$reserve" in
  *[!0-9:-]*|:*|*::*|*:) refuse 2 "it was not handed the runner's pid, the seconds until it fires and the reserve as whole numbers" \
    "run-backstop: needs the runner's pid, the seconds until it fires and the reserve, as whole numbers (got '$runner' '$after' '$reserve')" ;;
esac
[ -d "$work" ] || { echo "run-backstop: the work folder '$work' is not there" >&2; exit 2; }
type run_clock > /dev/null 2>&1 || refuse 2 "it was started without lib/run-clock.sh" \
  "run-backstop: the shell that sources this has not loaded lib/run-clock.sh, so no backstop is kept"

alive(){ kill -0 "$runner" 2>/dev/null && [ -d "$work" ]; }
nap(){ sleep "$poll" < /dev/null > /dev/null 2>&1; }

run_clock 2>/dev/null || refuse 1 "it could not read the run clock, $RUN_CLOCK_FILE" \
  "run-all-tests: the backstop could not read the run clock, $RUN_CLOCK_FILE, so no suite will be stopped before the deadline."
if [ "$RUN_CLOCK_KIND" = file ]; then
  case "$at" in
    ''|*[!0-9]*) refuse 2 "it was handed the firing time '$at', which is not a whole second" \
      "run-all-tests: the backstop was handed the firing time '$at', which is not a whole second on the run clock $RUN_CLOCK_FILE that it shares with the runner, so it refuses rather than counting from its own start; no suite will be stopped before the deadline." ;;
  esac
  fire_at="$at"
else
  fire_at=$(( _rc_now + after ))
fi
{ : > "$work/backstop.armed"; } 2>/dev/null || refuse 1 "it could not write in the run's work folder" \
  "run-all-tests: the backstop could not write in $work, so no suite will be stopped before the deadline."
while alive; do
  if run_clock 2>/dev/null && [ "$_rc_now" -ge "$fire_at" ]; then break; fi
  nap
done
alive || exit 0
: > "$work/backstop.fired"

watch_sentence(){
  local rec="" clock="" read_at="" started="" limit="" fired="" now
  [ -s "$2" ] && rec="$(cat "$2" 2>/dev/null)"
  if [ -z "$rec" ]; then
    printf '%s armed no wall clock of its own, so nothing else would have stopped it.' "$1"
    return
  fi
  read_at="$(printf '%s' "$rec" | sed -n 's/.*clock=\([0-9]*\).*/\1/p')"
  clock="$(stat -c %Y "$2" 2>/dev/null || stat -f %m "$2" 2>/dev/null)"
  started="$(printf '%s' "$rec" | sed -n 's/.*started=\([0-9]*\).*/\1/p')"
  limit="$(printf '%s' "$rec" | sed -n 's/.*limit=\([0-9]*\).*/\1/p')"
  case "$rec" in *fired*) fired=1 ;; esac
  now="$(date +%s)"
  case "$clock$read_at$started$limit" in
    ''|*[!0-9]*) printf 'its own wall clock'"'"'s watchdog left a record this could not read: %s' "$rec"; return ;;
  esac
  if [ "$limit" -eq 0 ]; then
    printf '%s turned its own wall clock off (SUITE_WALL_TIMEOUT=0), so nothing else would have stopped it.' "$1"
  elif [ -n "$fired" ]; then
    printf 'the watchdog of its own %ss wall clock fired %ss ago, and the suite is still running.' "$limit" "$(( now - clock ))"
  else
    printf 'the watchdog of its own %ss wall clock last read the clock %ss ago, %ss into that limit.' "$limit" "$(( now - clock ))" "$(( read_at - started ))"
  fi
}

tree(){
  local table
  table="$(ps -axo pid=,ppid=,stat=,wchan:24=,etime=,command= 2>/dev/null)" || table="$(ps -axo pid=,ppid=,stat=,etime=,command= 2>/dev/null)"
  printf '%s\n' "$table" | awk -v root="$1" '
    { pid = $1; parent[pid] = $2; row[pid] = $0 }
    END {
      want[root] = 1
      for (pass = 0; pass < 64; pass++) {
        grew = 0
        for (p in parent) if (!(p in want) && (parent[p] in want)) { want[p] = 1; grew = 1 }
        if (!grew) break
      }
      n = 0
      for (p in want) if (p != root && n < 20) { print substr(row[p], 1, 220); n++ }
    }'
}

while alive; do
  for lane in "$work"/*.lane; do
    [ -e "$lane" ] || continue
    idx="${lane##*/}"; idx="${idx%.lane}"
    [ -e "$work/$idx.ended" ] && continue
    IFS="$(printf '\t')" read -r lpid began suite < "$lane" || continue
    case "$lpid" in ''|*[!0-9]*) continue ;; esac
    if [ ! -e "$work/$idx.stopped" ]; then
      pids="$(pgrep -P "$lpid" 2>/dev/null | tr '\n' ' ')"
      [ -e "$work/$idx.ended" ] && continue
      case "$pids" in *[0-9]*) ;; *) continue ;; esac
      printf '%s\n' "$pids" > "$work/$idx.stop-pids"
      name="${suite##*/}"
      ran=""
      [ "$RUN_CLOCK_KIND" = file ] && run_clock 2>/dev/null && case "$began" in ''|*[!0-9]*) ;; *) ran=", $(( _rc_now - began ))s after it started" ;; esac
      printf 'STOPPED BY THE RUN: %s was still running %ss before %s, and was stopped by the run'"'"'s backstop so the run could report it (claude-config#5699).\n' "$name" "$reserve" "$what" > "$work/$idx.stopped"
      echo "run-all-tests: BACKSTOP: $name was still running ${reserve}s before $what, so it was stopped$ran, and the run reports it as failed rather than being cancelled with no word. $(watch_sentence "$name" "$work/$idx.watch") What it was running:"
      tree "$lpid" | sed 's/^/    /'
    fi
    pids=""; read -r pids < "$work/$idx.stop-pids" 2>/dev/null
    for p in $pids; do
      case "$p" in ''|*[!0-9]*) continue ;; esac
      kill -STOP "$p" 2>/dev/null
      [ -f "$kill_tree" ] && bash "$kill_tree" "$p" 2>/dev/null
      kill -9 "$p" 2>/dev/null
    done
  done
  nap
done
exit 0
