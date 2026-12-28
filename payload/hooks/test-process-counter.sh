#!/usr/bin/env bash
# The resident process counter, lib/process_counter.py (claude-config#4036): one small program that
# launchd keeps running, counts the live copies of each whole command line of Dan's user from inside
# itself, and writes a warning a session notice reads when one line passes the threshold or the user
# passes half its process limit. It stops nothing.
#
# The process list is a canned file handed over in PROCESS_COUNTER_FIXTURE (pid, start, program,
# command line, tab separated; a line of `-` is a process whose arguments could not be read), so no
# row here starts a crowd of processes to be counted. "git merge" is only text in those lists: no git
# runs anywhere in this suite. One row reads the real process list, and it starts three sleepers,
# each ending by itself within 30 seconds (a setting, not measured) and stopped by this suite's trap
# if it has not.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PC="$HERE/lib/process_counter.py"
ORDINARY="$HERE/process-counter-fixtures/ordinary-load-2026-12-03.tsv"
. "$HERE/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$HERE/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0; fail=0
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/process-counter.XXXXXX")"
SLEEPERS=""
cleanup(){
  local p
  for p in $SLEEPERS; do kill "$p" 2>/dev/null; done
  rm -rf "$WORK"
}
trap cleanup EXIT
WORK="$(cd "$WORK" && pwd -P)"
STUBS="$WORK/bin"; mkdir -p "$STUBS"
NOTIFIED="$WORK/notified"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$NOTIFIED" > "$STUBS/notifier"
chmod +x "$STUBS/notifier"

# Each case's counter state, under WORK. Not named DIR, which in this folder's suites is the hooks
# folder itself, and a write there is shared by every run.
STATE_DIR=""
fresh(){ STATE_DIR="$WORK/state-$1"; rm -rf "$STATE_DIR"; : > "$NOTIFIED"; }
pc(){   # $1 = fixture (or "live"), then the program's arguments
  local fx="$1"; shift
  if [ "$fx" = live ]; then
    env -u PROCESS_COUNTER_FIXTURE PROCESS_COUNTER_DIR="$STATE_DIR" PROCESS_COUNTER_NOTIFIER="$STUBS/notifier" \
      CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record" python3 -B "$PC" "$@" 2>&1
  else
    env TZ=America/New_York PROCESS_COUNTER_DIR="$STATE_DIR" PROCESS_COUNTER_FIXTURE="$fx" PROCESS_COUNTER_LIMIT="${LIMIT:-10666}" \
      PROCESS_COUNTER_NOTIFIER="${NOTIFIER:-$STUBS/notifier}" CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record" \
      ${NOW:+PROCESS_COUNTER_NOW="$NOW"} python3 -B "$PC" "$@" 2>&1
  fi
}
# A canned list: $1 copies of the line $2 run by program $3, the copies started one second apart
# from $4, numbered from pid $5. Appended to the file $6.
copies(){
  awk -v n="$1" -v line="$2" -v prog="$3" -v start="$4" -v pid="$5" \
    'BEGIN { for (i = 0; i < n; i++) printf "%d\t%d\t%s\t%s\n", pid + i, start + i, prog, line }' >> "$6"
}
field(){ awk -F'\t' -v k="$2" -v f="$3" '$1 == k { print $f; exit }' "$1" 2>/dev/null; }
OLDEST=1796276700   # 2026-12-03 00:45:00 ET

# ==== 1. copies are counted per whole command line, and the warning starts AT the threshold ====
fresh threshold
FX="$WORK/299.tsv"; : > "$FX"
copies 299 "git merge --no-edit origin/main" git "$OLDEST" 20000 "$FX"
copies 299 "git merge --no-edit origin/other" git "$OLDEST" 30000 "$FX"
out="$(pc "$FX" poll)"; rc=$?
check "299 copies: the poll exits 0" test "$rc" -eq 0
check "299 copies of each of two lines: no warning (they are two lines, not one of 598)" test ! -e "$STATE_DIR/warning"
copies 1 "git merge --no-edit origin/main" git "$(( OLDEST + 500 ))" 40000 "$FX"
out="$(pc "$FX" poll)"
check "300 copies: a warning is written" test -f "$STATE_DIR/warning"
check "300 copies: it names the count" test "$(field "$STATE_DIR/warning" line 2)" = 300
check "300 copies: it names the program" test "$(field "$STATE_DIR/warning" line 3)" = git
check "300 copies: it names the first word" test "$(field "$STATE_DIR/warning" line 4)" = merge
check "300 copies: it keeps the OLDEST start time, not the newest" test "$(field "$STATE_DIR/warning" line 6)" = "$OLDEST"
check "300 copies: it names the oldest copy's process number" test "$(field "$STATE_DIR/warning" line 7)" = 20000
check "300 copies: the line id is ten characters" grep -qE '^line	300	git	merge	[0-9a-f]{10}	' "$STATE_DIR/warning"
check "300 copies: the reason is the line" test "$(field "$STATE_DIR/warning" why 2)" = line

# ==== 2. half the per user limit ====
fresh total
FX="$WORK/total.tsv"; : > "$FX"
for l in a b c d; do copies 100 "node worker-$l.js" node "$OLDEST" 20000 "$FX"; done; copies 99 "node worker-e.js" node "$OLDEST" 20000 "$FX"
LIMIT=1000 pc "$FX" poll >/dev/null
check "499 processes of a limit of 1000: no warning" test ! -e "$STATE_DIR/warning"
copies 1 "zsh -l" zsh "$OLDEST" 30000 "$FX"
LIMIT=1000 pc "$FX" poll >/dev/null
check "500 processes of a limit of 1000: a warning" test -f "$STATE_DIR/warning"
check "half the limit: the reason is the total" test "$(field "$STATE_DIR/warning" why 2)" = total
check "half the limit: it names the total and the limit" test "$(field "$STATE_DIR/warning" total 2) $(field "$STATE_DIR/warning" total 3)" = "500 1000"
check "half the limit: it still names the top line" test "$(field "$STATE_DIR/warning" line 2)" = 100
fresh no-limit
LIMIT=0 pc "$FX" poll >/dev/null
check "a limit that cannot be read: the heartbeat says half the limit is not judged" grep -q "limit could not be read" "$STATE_DIR/heartbeat"

# ==== 3. an ordinary evening's load, read from this Mac, is silent ====
fresh ordinary
check "the ordinary load fixture is there" test -s "$ORDINARY"
out="$(pc "$ORDINARY" poll)"; rc=$?
check "ordinary load: the poll exits 0" test "$rc" -eq 0
check "ordinary load: no warning" test ! -e "$STATE_DIR/warning"
check "ordinary load: the heartbeat says ok" test "$(cut -f4 "$STATE_DIR/heartbeat" 2>/dev/null)" = ok
check "ordinary load: the heartbeat carries the top count it read (22)" test "$(cut -f5 "$STATE_DIR/heartbeat" 2>/dev/null)" = 22
check "ordinary load: the heartbeat carries the total it read (725)" test "$(cut -f7 "$STATE_DIR/heartbeat" 2>/dev/null)" = 725
check "ordinary load: no Mac notification" test ! -s "$NOTIFIED"

# ==== 4. processes whose arguments cannot be read are counted by their short name ====
fresh unreadable
FX="$WORK/unreadable.tsv"; : > "$FX"
copies 300 "-" git "$OLDEST" 20000 "$FX"
pc "$FX" poll >/dev/null
check "300 unreadable git processes: still a warning" test "$(field "$STATE_DIR/warning" line 2)" = 300
check "unreadable: named by the program" test "$(field "$STATE_DIR/warning" line 3)" = git
check "unreadable: the heartbeat counts them" test "$(cut -f9 "$STATE_DIR/heartbeat" 2>/dev/null)" = "unreadable=300"
fresh unreadable-name
FX="$WORK/unreadable-name.tsv"; : > "$FX"
copies 300 "-" "?" "$OLDEST" 20000 "$FX"
pc "$FX" poll >/dev/null
check "unreadable name and arguments: named ? in the warning, not a made up name" test "$(field "$STATE_DIR/warning" line 3)" = "?"

# ==== 5. one Mac notification at the first crossing, and only one ====
fresh notify
FX="$WORK/notify.tsv"; : > "$FX"
copies 400 "git merge x" git "$OLDEST" 20000 "$FX"
pc "$FX" poll >/dev/null
check "first crossing: one notification" test "$(wc -l < "$NOTIFIED" | tr -d ' ')" = 1
check "first crossing: it names the count and the program" grep -q '400 copies.*git' "$NOTIFIED"
check "first crossing: the warning says it was posted" test "$(field "$STATE_DIR/warning" notified 2)" = posted
pc "$FX" poll >/dev/null
check "second poll of the same episode: no second notification" test "$(wc -l < "$NOTIFIED" | tr -d ' ')" = 1
fresh notify-fail
PROCESS_COUNTER_SHELL="$WORK/no-such-shell" pc "$FX" poll >/dev/null
check "a notifier that cannot start: nothing posted" test ! -s "$NOTIFIED"
check "a notifier that cannot start: recorded as failed, to be tried again" test "$(field "$STATE_DIR/warning" notified 2)" = failed
pc "$FX" poll >/dev/null
check "a notifier that could not start is tried again on the next poll" test "$(wc -l < "$NOTIFIED" | tr -d ' ')" = 1
fresh notify-none
NOTIFIER="$WORK/no-such-notifier" pc "$FX" poll >/dev/null
check "no notifier on this Mac: said as such in the warning" test "$(field "$STATE_DIR/warning" notified 2)" = "no-notifier"

# ==== 6. an episode ends after three polls below half the threshold, and is kept in history ====
fresh episode
NOW=1796277000 pc "$FX" poll >/dev/null
QUIET="$WORK/quiet.tsv"; : > "$QUIET"; copies 149 "git merge x" git "$OLDEST" 20000 "$QUIET"
NOW=1796277020 pc "$QUIET" poll >/dev/null
NOW=1796277040 pc "$QUIET" poll >/dev/null
check "two quiet polls: the warning still stands" test -f "$STATE_DIR/warning"
NOW=1796277060 pc "$QUIET" poll >/dev/null
check "three quiet polls: the warning is gone" test ! -e "$STATE_DIR/warning"
check "the ended episode is in the history" grep -qE '^1796277000	1796277060	400	git	merge	[0-9a-f]{10}	400	10666	no$' "$STATE_DIR/history"
fresh episode-near
NOW=1796277000 pc "$FX" poll >/dev/null
HALF="$WORK/half.tsv"; : > "$HALF"; copies 150 "git merge x" git "$OLDEST" 20000 "$HALF"
NOW=1796277020 pc "$HALF" poll >/dev/null; NOW=1796277040 pc "$HALF" poll >/dev/null; NOW=1796277060 pc "$HALF" poll >/dev/null
check "150 copies is not below half of 300: the episode goes on" test -f "$STATE_DIR/warning"
fresh filled
FULL="$WORK/full.tsv"; : > "$FULL"; copies 995 "git merge x" git "$OLDEST" 20000 "$FULL"
LIMIT=1000 NOW=1796277000 pc "$FULL" poll >/dev/null
LIMIT=1000 NOW=1796277020 pc "$QUIET" poll >/dev/null; LIMIT=1000 NOW=1796277040 pc "$QUIET" poll >/dev/null; LIMIT=1000 NOW=1796277060 pc "$QUIET" poll >/dev/null
check "an episode that came within 10 of the limit is recorded as having filled the table" grep -q '	yes$' "$STATE_DIR/history"

# ==== 7. one row an hour, kept 30 days ====
fresh hourly
mkdir -p "$STATE_DIR"
printf '2026-10-01T03\t5\tzsh\tabcdef0123\t300\t10666\t0\t180\n' > "$STATE_DIR/hourly.log"
NOW=1796277000 pc "$ORDINARY" poll >/dev/null
NOW=1796277020 pc "$ORDINARY" poll >/dev/null
check "within one hour: no row yet for it" test "$(grep -c '^2026-12-03' "$STATE_DIR/hourly.log")" = 0
NOW=1796280600 pc "$ORDINARY" poll >/dev/null
check "the next hour: one row for the hour that ended, with its top count and total" grep -qE '^2026-12-03T00	22	prog1	[0-9a-f]{10}	725	10666	9	2$' "$STATE_DIR/hourly.log"
check "a row older than 30 days is dropped" test "$(grep -c '^2026-10-01' "$STATE_DIR/hourly.log")" = 0

# A byte that is not UTF-8 in a kept row (a program name, say) leaves that row kept and the new row written.
fresh hourly-bad-byte
mkdir -p "$STATE_DIR"
printf '2026-12-02T10\t5\tz\377sh\tabcdef0123\t300\t10666\t0\t180\n' > "$STATE_DIR/hourly.log"
odd_locale=""
if . "$HERE/lib/test_bad_byte_locale.sh"; then odd_locale="$(bad_byte_locale)"
else fail=$((fail + 1)); echo "FAIL: lib/test_bad_byte_locale.sh is missing, so the hourly row with a byte that is not UTF-8 has no locale to run under"; fi
if [ -n "$odd_locale" ] && bad_byte_measured python-file "the hourly row with a byte that is not UTF-8"; then
  LC_ALL="$odd_locale" NOW=1796277000 pc "$ORDINARY" poll >/dev/null
  LC_ALL="$odd_locale" NOW=1796280600 pc "$ORDINARY" poll >/dev/null
  check "a byte that is not UTF-8 in a kept hourly row: the next hour's row is still written" grep -qE '^2026-12-03T00	22	prog1	' "$STATE_DIR/hourly.log"
  check "a byte that is not UTF-8 in a kept hourly row: that row is kept" test "$(grep -c '^2026-12-02T10' "$STATE_DIR/hourly.log")" = 1
fi

# ==== 8. a poll that cannot read the list is recorded as failed, with why ====
fresh failed
printf 'not a process list\n' > "$WORK/garbage.tsv"
out="$(pc "$WORK/garbage.tsv" poll)"; rc=$?
check "an unreadable list: the poll exits non zero" test "$rc" -ne 0
check "an unreadable list: the heartbeat says failed" test "$(cut -f4 "$STATE_DIR/heartbeat" 2>/dev/null)" = failed
check "an unreadable list: the heartbeat says why" grep -q 'line 1' "$STATE_DIR/heartbeat"
check "an unreadable list: it says why on its output too" has "$out" "line 1"
check "an unreadable list: no warning is made up from it" test ! -e "$STATE_DIR/warning"

# ==== 9. secrets: no whole command line reaches any file the counter writes ====
fresh secrets
FAKE="fake4036credential"
FX="$WORK/secret.tsv"; : > "$FX"
copies 2 "curl --header=Authorization:$FAKE https://example.invalid" curl "$OLDEST" 20000 "$FX"
PROCESS_COUNTER_THRESHOLD=2 pc "$FX" poll >/dev/null
check "secrets: the threshold of 2 warned" test -f "$STATE_DIR/warning"
check "secrets: the token is in no file the counter wrote" test -z "$(grep -rlF "$FAKE" "$STATE_DIR" 2>/dev/null)"
check "secrets: nor is the rest of the line" test -z "$(grep -rlF "example.invalid" "$STATE_DIR" 2>/dev/null)"
check "secrets: the program name is there" test "$(field "$STATE_DIR/warning" line 3)" = curl
check "secrets: a first word that is not plain letters is left out" test "$(field "$STATE_DIR/warning" line 4)" = "-"
check "secrets: the line id is there" grep -qE '^line	2	curl	-	[0-9a-f]{10}	' "$STATE_DIR/warning"
mode="$(stat -c '%a' "$STATE_DIR/secret" 2>/dev/null || stat -f '%Lp' "$STATE_DIR/secret" 2>/dev/null)"
check "secrets: the key for line ids is readable by this user only" test "$mode" = 600

# ==== 10. top: an inspection that writes nothing ====
fresh top
out="$(pc "$ORDINARY" top 3)"; rc=$?
check "top: exits 0" test "$rc" -eq 0
check "top: prints the highest count first" has "$(printf '%s\n' "$out" | awk 'NR == 1')" "22"
check "top: writes nothing" test ! -e "$STATE_DIR"

# ==== 11. the real process list, through the system library ====
# macOS only: the counter reads libproc, which a Linux runner does not have. There the row says it
# was not measured rather than passing or failing (L411).
if [ "$(uname -s)" != Darwin ]; then
  echo "SUITE-PART-UNMEASURED the live row reads the macOS process library, and this is $(uname -s), so it did not run"
else
fresh live
MARK="30.$$4036"
# Each sleeper is started by a subshell that ends at once, so it is never this script's child; its
# pid is kept in a file for the trap and the check below.
for n in 1 2 3; do
  ( sleep "$MARK" </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$WORK/sleeper-$n.pid" ) </dev/null >/dev/null 2>&1
  SLEEPERS="$SLEEPERS $(cat "$WORK/sleeper-$n.pid" 2>/dev/null)"
done
pc live poll >/dev/null
out="$(pc live top 100000)"
want="$(python3 -c 'import hashlib,hmac,sys; print(hmac.new(open(sys.argv[1],"rb").read(), ("sleep " + sys.argv[2]).encode(), hashlib.sha256).hexdigest()[:10])' "$STATE_DIR/secret" "$MARK" 2>/dev/null)"
check "live: the line id of the three sleepers could be worked out" test -n "$want"
check "live: the counter reads exactly 3 copies of that line" test "$(printf '%s\n' "$out" | awk -F'\t' -v w="$want" '$4 == w { print $1 }')" = 3
check "live: the heartbeat says ok" test "$(cut -f4 "$STATE_DIR/heartbeat" 2>/dev/null)" = ok
check "live: a total above zero was read" test "$(cut -f7 "$STATE_DIR/heartbeat" 2>/dev/null)" -gt 3
PROCESS_COUNTER_THRESHOLD=3 pc live poll >/dev/null
alive=0; for p in $SLEEPERS; do kill -0 "$p" 2>/dev/null && alive=$((alive + 1)); done
check "live: after a poll that warned about them, all three sleepers are still running (nothing was stopped)" test "$alive" = 3
for p in $SLEEPERS; do kill "$p" 2>/dev/null; done
SLEEPERS=""
fi

# ==== 12. the resident loop: one copy at a time, and a newer copy on disk takes over ====
fresh loop
COPY="$WORK/copy/process_counter.py"; mkdir -p "$WORK/copy"
python3 -B "$HERE/lib/install-hook-libs.py" "$HERE/lib" "$WORK/copy" process_counter.py >/dev/null 2>&1
check "loop: a copy of the program to edit is in place" test -f "$COPY"
runloop(){   # $1 = fixture, then env assignments; bounded by MAX_POLLS whatever happens
  local fx="$1"; shift
  env "$@" PROCESS_COUNTER_DIR="$STATE_DIR" PROCESS_COUNTER_FIXTURE="$fx" PROCESS_COUNTER_LIMIT=10666 \
    PROCESS_COUNTER_NOTIFIER="$STUBS/notifier" CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record" \
    PROCESS_COUNTER_INTERVAL=0.1 PROCESS_COUNTER_MAX_POLLS="$MAXP" python3 -B "$COPY" run > "$WORK/loop.out" 2>&1 &
  LOOP=$!; SLEEPERS="$SLEEPERS $LOOP"
}
MAXP=150 runloop "$ORDINARY"
check "loop: it writes a heartbeat" hang_wait '[ -s "$STATE_DIR/heartbeat" ]'
out="$(env PROCESS_COUNTER_DIR="$STATE_DIR" PROCESS_COUNTER_FIXTURE="$ORDINARY" python3 -B "$COPY" poll 2>&1)"
check "loop: a second copy does not write beside the first" has "$out" "another copy"
printf '\n# edited\n' >> "$COPY"
check "loop: a newer copy on disk with no warning active: it quits by itself" hang_wait '! kill -0 "$LOOP" 2>/dev/null'
wait "$LOOP" 2>/dev/null; rc=$?
check "loop: and exits 0, so launchd starts the newer copy" test "$rc" -eq 0
check "loop: and says why" grep -q "newer copy" "$WORK/loop.out"
fresh loop-warning
WARN="$WORK/warn.tsv"; : > "$WARN"; copies 400 "git merge x" git "$OLDEST" 20000 "$WARN"
MAXP=30 runloop "$WARN"
hang_wait '[ -s "$STATE_DIR/warning" ]'
polls(){ python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["polls"])' "$STATE_DIR/state.json" 2>/dev/null || echo 0; }
EDITED_AT="$(polls)"
printf '\n# edited again\n' >> "$COPY"
check "loop: a newer copy while a warning is active: it polls five more times" hang_wait '[ "$(polls)" -ge $(( EDITED_AT + 5 )) ]'
check "loop: a newer copy while a warning is active: it keeps counting" kill -0 "$LOOP"
wait "$LOOP" 2>/dev/null
check "loop: and ends only at its poll bound" grep -q "polls" "$WORK/loop.out"
check "loop: never said it was restarting" lacks "$(cat "$WORK/loop.out")" "newer copy"
SLEEPERS=""

# ==== 13. the program can stop nothing ====
code="$(grep -v '^[[:space:]]*#' "$PC" 2>/dev/null)"
check "text: the program is there to read" test -n "$code"
check "text: no call that stops or signals a process" test -z "$(printf '%s\n' "$code" | grep -nE '\bkill|killpg|terminate\(|send_signal|signal\.|import signal|os\.system|os\.exec|os\.spawn|os\.popen|posix_spawn|os\.fork|abort\(')"
check "text: exactly one process start, the notifier" test "$(printf '%s\n' "$code" | grep -cE 'subprocess\.(Popen|run|call|check_call|check_output)')" = 1

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
