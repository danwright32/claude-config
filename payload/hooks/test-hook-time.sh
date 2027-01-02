#!/bin/bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
unset HOOK_TESTS_RUNNING HOOK_TIME_TESTED HOOK_TIME_OFF _SC_SUPERVISED PS_READING

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so no wait here would have a ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$HERE/lib/settings-file.sh" || {
  echo "FAIL: $(basename "$0"): lib/settings-file.sh is missing, so the hooks registered for Bash could not be read. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
passed=0; failed=0
pass() { passed=$((passed + 1)); }
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }

T="$(mktemp -d "${TMPDIR:-/tmp}/hook-time.XXXXXX")" || T=""
case "${T%/}" in ''|"${HOME%/}")
  echo "FAIL: $(basename "$0"): no scratch folder could be made (mktemp gave '$T'), so there is nowhere to put the stand in hooks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1 ;;
esac
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/conf/hooks/lib"
python3 -B "$HERE/lib/install-hook-libs.py" "$HERE/lib" "$T/conf/hooks/lib" hook-time.sh hook-time.pl hang-wait.sh > /dev/null \
  || fail "the recorder could not be installed beside the stand in hooks"
cat > "$T/conf/settings.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/fake-gate.sh", "timeout": 7, "onFailure": "block"}]},
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "/h/hooks/fake-gate.sh", "timeout": 12}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/plain-gate.sh"}]}
]}}
JSON
make_gate() {
  { printf '%s\n' '#!/bin/bash' '. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true' 'cat > /dev/null'; cat; } > "$T/conf/hooks/$1"
  chmod +x "$T/conf/hooks/$1"
}
make_gate fake-gate.sh <<'GATE'
sleep 0.4
printf '%s\n' '{"decision":"block"}'
exit 2
GATE
make_gate kept-child.sh <<'GATE'
sleep 6 &
exit 0
GATE
make_gate killed-gate.sh <<'GATE'
exec sleep 300
GATE
make_gate group-gate.sh <<'GATE'
sleep 300
GATE
make_gate child-gate.sh <<'GATE'
. "${BASH_SOURCE[0]%/*}/lib/hang-wait.sh" || exit 3
hang_wait 'ps -A -ww -o command= | grep -q "[h]ook-time[.]pl record child-gate[.]sh .* $$\$"' || exit 3
ps -A -ww -o ppid= -o command= | awk -v p=$$ '$1 == p && /hook-time[.]pl/' > "$KIDS"
GATE
for name in plain-gate.sh inner-gate.sh suite-run-gate.sh after-inner.sh after-suite-run.sh armed-gate.sh armed-control.sh; do
  make_gate "$name" <<< 'exit 0'
done
cp -R "$T/conf/hooks" "$T/hooks-kept"
LOG="$T/conf/state/hook-times.tsv"

wait_line() {
  local want="$1"
  hang_wait 'grep -q "	$want	" "$LOG" 2>/dev/null'
}
field() { grep "	$1	" "$LOG" | tail -1 | cut -f "$2"; }
recorder_ready() {
  local want="hook-time.pl record $1 $T/conf $2" hook_group="$2"
  hang_wait 'ps -A -ww -o pgid= -o command= | WANT="$want" OF="$hook_group" awk '"'"'$1 != ENVIRON["OF"] && index($0, ENVIRON["WANT"]) { n++ } END { exit !n }'"'"
}

echo "hook-time: a hook's answer and exit code pass through unchanged (#5688)"
out="$(printf '%s' '{"tool_input":{"command":"echo SECRET-WORD-5688"}}' | "$T/conf/hooks/fake-gate.sh")"; rc=$?
if [ "$rc" = 2 ]; then pass; else fail "the gate's exit code was $rc, not 2"; fi
if [ "$out" = '{"decision":"block"}' ]; then pass; else fail "the gate's output changed: [$out]"; fi

echo "hook-time: each run records its name, time, limit and load, and never the command (#5688)"
if wait_line fake-gate.sh; then pass; else fail "no line for fake-gate.sh in $LOG"; fi
ms="$(field fake-gate.sh 3)"
if [ -n "$ms" ] && [ "$ms" -ge 380 ] && [ "$ms" -lt 5000 ]; then pass; else fail "fake-gate.sh ran about 400 ms, recorded [$ms]"; fi
if [ "$(field fake-gate.sh 4)" = 7 ]; then pass; else fail "the limit recorded was [$(field fake-gate.sh 4)], not the strictest registered, 7"; fi
case "$(field fake-gate.sh 5)" in [0-9]*.[0-9]*) pass ;; *) fail "the load recorded was [$(field fake-gate.sh 5)]" ;; esac
if grep -q SECRET-WORD-5688 "$LOG"; then fail "the record holds the command's text"; else pass; fi
printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh"
if wait_line plain-gate.sh && [ "$(field plain-gate.sh 4)" = 600 ]; then pass; else fail "a registration with no timeout is not recorded with Claude Code's default of 600: [$(field plain-gate.sh 4)]"; fi

echo "hook-time: the hook's own life is timed, not a child it leaves running (#5688)"
printf '%s' '{}' | "$T/conf/hooks/kept-child.sh" > /dev/null 2>&1
if wait_line kept-child.sh && [ "$(field kept-child.sh 3)" -lt 4000 ]; then pass; else fail "a hook that left a child running was recorded as [$(field kept-child.sh 3)] ms"; fi

echo "hook-time: a hook killed at its limit is still recorded (#5688)"
"$T/conf/hooks/killed-gate.sh" < /dev/null > /dev/null 2>&1 &
gate_pid=$!
if recorder_ready killed-gate.sh "$gate_pid"; then pass; else fail "no recorder was seen timing the hook that is killed"; fi
kill -KILL "$gate_pid"
if wait_line killed-gate.sh; then pass; else fail "a killed hook left no line"; fi
wait "$gate_pid" 2>/dev/null

echo "hook-time: a hook killed with its whole process group is still recorded (#5688)"
/usr/bin/perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' "$T/conf/hooks/group-gate.sh" < /dev/null > /dev/null 2>&1 &
group_pid=$!
if recorder_ready group-gate.sh "$group_pid"; then pass; else fail "no recorder outside the hook's process group was seen timing it"; fi
kill -KILL -- "-$group_pid"
if wait_line group-gate.sh; then pass; else fail "a hook killed with its process group left no line"; fi
wait "$group_pid" 2>/dev/null

echo "hook-time: the recorder is no child of the hook's shell, so no wait of the hook's can be held by it (#5688)"
export KIDS="$T/kids"
printf '%s' '{}' | "$T/conf/hooks/child-gate.sh"
if [ -f "$KIDS" ] && [ ! -s "$KIDS" ]; then pass; else fail "the hook's shell has the recorder as its child: [$(cat "$KIDS" 2>/dev/null)]"; fi

echo "hook-time: a run a hook starts of itself is not recorded twice (#5688)"
printf '%s' '{}' | PS_READING=second:1 "$T/conf/hooks/inner-gate.sh"
printf '%s' '{}' | PS_READING=first:1 "$T/conf/hooks/inner-gate.sh"
printf '%s' '{}' | _SC_SUPERVISED=1 "$T/conf/hooks/inner-gate.sh"
printf '%s' '{}' | "$T/conf/hooks/after-inner.sh"
if wait_line after-inner.sh; then pass; else fail "the run after the inner ones left no line, so their absence shows nothing"; fi
window_wait 1 'grep -q "	inner-gate.sh	" "$LOG"'; inner_seen=$?
if [ "$inner_seen" = 1 ]; then pass; else fail "a hook's own inner run was recorded"; fi

echo "hook-time: a run inside the hooks' own suites is not recorded (#5688)"
printf '%s' '{}' | HOOK_TESTS_RUNNING=1 "$T/conf/hooks/suite-run-gate.sh"
printf '%s' '{}' | "$T/conf/hooks/after-suite-run.sh"
if wait_line after-suite-run.sh; then pass; else fail "the run after the suite's left no line, so its absence shows nothing"; fi
window_wait 1 'grep -q "	suite-run-gate.sh	" "$LOG"'; suite_run_seen=$?
if [ "$suite_run_seen" = 1 ]; then pass; else fail "a run the hooks' suites made was recorded among the real ones"; fi
cat > "$T/armed-suite.sh" <<'SUITE'
. "$1/suite-deadline.sh" && suite_deadline_arm || exit 3
printf '%s' '{}' | "$2/armed-gate.sh"
unset HOOK_TIME_OFF
printf '%s' '{}' | "$2/armed-control.sh"
SUITE
bash "$T/armed-suite.sh" "$HERE/lib" "$T/conf/hooks" > "$T/armed.out" 2>&1; armed_rc=$?
if [ "$armed_rc" = 0 ] && wait_line armed-control.sh; then pass; else fail "a suite run by itself did not run the two hooks (exit $armed_rc): $(cat "$T/armed.out")"; fi
window_wait 1 'grep -q "	armed-gate.sh	" "$LOG"'; armed_seen=$?
if [ "$armed_seen" = 1 ]; then pass; else fail "a suite run by itself, outside the runner, had its hooks recorded among the real ones"; fi

echo "hook-time: the time counts from the hook's own start, not the recorder's (#5688)"
late_from=$SECONDS
sleep 4 &
late_pid=$!
window_wait 2 '! kill -0 "$late_pid" 2>/dev/null'; late_ended=$?
if [ "$late_ended" = 1 ]; then pass; else fail "the process to be timed ended before its recorder was started"; fi
/usr/bin/perl "$T/conf/hooks/lib/hook-time.pl" record late-start.sh "$T/conf" "$late_pid" < /dev/null
late_ms="$(field late-start.sh 3)"
late_most=$(( (SECONDS - late_from + 1) * 1000 ))
if [ -n "$late_ms" ] && [ "$late_ms" -ge 3800 ] && [ "$late_ms" -le "$late_most" ]; then pass; else fail "a hook that ran 4 s, its recorder started over a second in, was recorded as [$late_ms] ms, of $late_most at most"; fi
wait "$late_pid" 2>/dev/null

echo "hook-time: on Linux the hook's age is read from the kernel's own count since boot, so a clock that disagrees with the kernel's changes no time (#5911)"
proc_age_run() {
  local name="$1" kernel_ahead="$2" from=$SECONDS pid
  sleep 2 &
  pid=$!
  mkdir -p "$T/proc/$pid"
  printf 'cpu 0 0 0 0\nbtime %d\n' "$(( $(date +%s) + kernel_ahead - 5000 ))" > "$T/proc/stat"
  printf '%d (an (odd) name) S 1 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 497050 0 0\n' "$pid" > "$T/proc/$pid/stat"
  HOOK_TIME_PROC="$T/proc" /usr/bin/perl "$T/conf/hooks/lib/hook-time.pl" record "$name" "$T/conf" "$pid" < /dev/null
  wait "$pid" 2>/dev/null
  proc_ms="$(field "$name" 3)"
  proc_most=$(( 30000 + (SECONDS - from + 1) * 1000 ))
}
mkdir -p "$T/proc"
printf '5000.50 9000.00\n' > "$T/proc/uptime"
proc_age_run kernel-ahead.sh 86400
if [ -n "$proc_ms" ] && [ "$proc_ms" -ge 30000 ] && [ "$proc_ms" -le "$proc_most" ]; then pass; else fail "a hook 30 s old when its recorder started, the clock a day behind the kernel's, was recorded as [$proc_ms] ms, not 30000 to $proc_most"; fi
proc_age_run kernel-behind.sh -10
if [ -n "$proc_ms" ] && [ "$proc_ms" -ge 30000 ] && [ "$proc_ms" -le "$proc_most" ]; then pass; else fail "a hook 30 s old when its recorder started, the clock 10 s ahead of the kernel's, was recorded as [$proc_ms] ms, not 30000 to $proc_most"; fi
proc_age_run kernel-year-behind.sh -31536000
if [ -n "$proc_ms" ] && [ "$proc_ms" -ge 30000 ] && [ "$proc_ms" -le "$proc_most" ]; then pass; else fail "a hook 30 s old when its recorder started, the clock a year ahead of the kernel's, was recorded as [$proc_ms] ms, not 30000 to $proc_most"; fi
rm -f "$T/proc/uptime"
proc_age_run no-uptime.sh 0
if [ -n "$proc_ms" ] && [ "$proc_ms" -lt 30000 ]; then pass; else fail "with the count since boot unreadable, the time was not counted from the recorder's own start: [$proc_ms] ms"; fi

echo "hook-time: the record is capped and rotated (#5688)"
awk 'BEGIN { for (i = 0; i < 9000; i++) print "2026-01-01T00:00:00-0500\told.sh\t1\t10\t1.0" }' > "$LOG"
printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh"
hang_wait '[ -f "$LOG.1" ]'
if [ -f "$LOG.1" ] && [ "$(wc -l < "$LOG.1")" -ge 9000 ]; then pass; else fail "a record past its cap was not moved aside"; fi
if wait_line plain-gate.sh && [ "$(wc -l < "$LOG")" -lt 10 ]; then pass; else fail "the record was not started again after the cap"; fi
awk 'BEGIN { for (i = 0; i < 9000; i++) print "2026-01-01T00:00:00-0500\told.sh\t1\t10\t1.0" }' > "$LOG"
rm -f "$LOG.1"
for k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh" & done
wait
plain_lines() { cat "$LOG" "$LOG.1" 2>/dev/null | grep -c '	plain-gate.sh	'; }
hang_wait '[ "$(plain_lines)" -ge 20 ]'
if [ "$(grep -c '	old.sh	' "$LOG.1" 2>/dev/null)" = 9000 ]; then pass; else fail "twenty recorders ending together lost the moved aside record: $(grep -c '	old.sh	' "$LOG.1" 2>/dev/null) of 9000 old lines left"; fi

echo "hook-time: the report names each hook past a third of the limit it is judged by (#5688)"
printf '%s\n' "2026-01-01T00:00:00-0500	slow-gate.sh	4200	10	99.1" "2026-01-01T00:00:00-0500	quick-gate.sh	90	10	99.1" >> "$LOG"
report="$(/usr/bin/perl "$T/conf/hooks/lib/hook-time.pl" report "$T/conf")"
if printf '%s\n' "$report" | grep -q '^slow-gate.sh	1	4200	4200	10	yes$'; then pass; else fail "the report does not name slow-gate.sh as slow: $report"; fi
if [ "${report%%$'\n'*}" = "hook	runs	median_ms	max_ms	limit_s	slow" ]; then pass; else fail "the report's heading does not call the mark slow: ${report%%$'\n'*}"; fi
if printf '%s\n' "$report" | grep -q '^quick-gate.sh	.*	yes$'; then fail "the report names quick-gate.sh as slow"; else pass; fi

S="$T/slow"
SLOW="$S/state/hook-times-slow.tsv"
ALL="$S/state/hook-times.tsv"
slow_cap=16777216
make_gate past-third.sh <<'GATE'
sleep 0.6
printf '%s\n' '{"decision":"block"}'
exit 2
GATE
mkdir -p "$S/aged"
cp -R "$T/conf/hooks" "$S/hooks"
printf '5000.50 9000.00\n' > "$S/aged/uptime"
cat > "$S/settings.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/seven.sh", "timeout": 7}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/past-third.sh", "timeout": 1}]}
]}}
JSON
fresh_state() { rm -rf "$S/state"; mkdir -p "$S/state"; }
aged_run() {
  local name="$1" hundredths="$2" pid
  sleep 0 &
  pid=$!
  wait "$pid"
  mkdir -p "$S/aged/$pid"
  printf '%d (x) S 1 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 %d 0 0\n' "$pid" "$(( 500050 - hundredths ))" > "$S/aged/$pid/stat"
  HOOK_TIME_PROC="$S/aged" /usr/bin/perl "$S/hooks/lib/hook-time.pl" record "$name" "$S" "$pid" < /dev/null
}
rows() { cat "$@" 2>/dev/null | wc -l | tr -d ' '; }
bytes() { wc -c < "$1" 2>/dev/null | tr -d ' '; }
fill_rows() {
  awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) print "2026-12-25T04:23:00-0500\tno-session-link-in-comments.sh\t12345\t15\t70.25" }'
}
fill_row_bytes=$(fill_rows 1 | wc -c | tr -d ' ')

echo "hook-time: a run past a third of the limit it is judged by is kept in the record of slow runs too, and one short of it is not (#6163)"
fresh_state
aged_run seven.sh 240
if [ "$(rows "$SLOW")" = 1 ] && cmp -s "$SLOW" "$ALL"; then pass; else fail "a run of 2.4 s of a 7 s limit left [$(cat "$SLOW" 2>/dev/null)] in the slow record and [$(cat "$ALL" 2>/dev/null)] in the ordinary one, not the same row in both"; fi
aged_run seven.sh 190
if [ "$(rows "$ALL")" = 2 ]; then pass; else fail "the run of 1.9 s is not in the ordinary record, so its absence from the slow one shows nothing: $(cat "$ALL" 2>/dev/null)"; fi
if [ "$(rows "$SLOW")" = 1 ]; then pass; else fail "a run of 1.9 s of a 7 s limit was kept as slow: [$(cat "$SLOW" 2>/dev/null)]"; fi

echo "hook-time: a run whose limit could not be read is kept as an ordinary run and never as a slow one (#6163)"
fresh_state
aged_run not-registered.sh 300000
aged_run seven.sh 300
if [ "$(cut -f 2,4 "$ALL" 2>/dev/null | head -1)" = "not-registered.sh	?" ]; then pass; else fail "the run with no limit to be read is not in the ordinary record with ?: $(cat "$ALL" 2>/dev/null)"; fi
if [ "$(cut -f 2 "$SLOW" 2>/dev/null)" = seven.sh ]; then pass; else fail "the slow record should hold the run of seven.sh alone: [$(cat "$SLOW" 2>/dev/null)]"; fi

echo "hook-time: the slow record holds a week at the rate measured on 2027-01-01, 12 slow runs a minute, before any of it is moved aside (#6163)"
fresh_state
week=$(( 12 * 60 * 24 * 7 ))
fill_rows "$week" > "$SLOW"
aged_run seven.sh 300
if [ "$(rows "$SLOW")" = $(( week + 1 )) ] && [ ! -e "$SLOW.1" ]; then pass; else fail "after a week of slow runs and one more, the slow record holds $(rows "$SLOW") rows, not $(( week + 1 )), and the older copy $(rows "$SLOW.1")"; fi

echo "hook-time: neither record ever grows past its cap, and what is moved aside is whole (#6163)"
for pair in "$SLOW $slow_cap" "$ALL 262144"; do
  file="${pair% *}" cap="${pair##* }"
  fresh_state
  fill_rows $(( cap / fill_row_bytes + 1 )) | head -c "$(( cap - 20 ))" > "$file"
  printf '\n' >> "$file"
  full="$(rows "$file")"
  printf '%s\n' older > "$file.1"
  room=$(( cap - $(bytes "$file") ))
  aged_run seven.sh 300
  if [ "$room" = 19 ] && [ "$(bytes "$file")" -le "$cap" ] && [ "$(bytes "$file.1")" -le "$cap" ]; then pass; else fail "$(basename "$file"), $room bytes short of its cap of $cap, went to $(bytes "$file") bytes, its older copy to $(bytes "$file.1")"; fi
  if [ "$(rows "$file.1")" = "$full" ] && [ "$(rows "$file")" = 1 ]; then pass; else fail "$(basename "$file") was not moved aside whole: $(rows "$file.1") rows of $full in the older copy, $(rows "$file") in the new one"; fi
done
fresh_state
fill_rows $(( slow_cap / fill_row_bytes + 1 )) | head -c "$(( slow_cap - 1 ))" > "$SLOW"
printf '\n' >> "$SLOW"
mkdir -p "$SLOW.1/in-the-way"
aged_run seven.sh 300
if [ "$(bytes "$SLOW")" -le "$slow_cap" ] && [ "$(rows "$ALL")" = 1 ]; then pass; else fail "a slow record that could not be moved aside grew to $(bytes "$SLOW") bytes past its cap of $slow_cap, or the ordinary row was lost ($(rows "$ALL") rows)"; fi

echo "hook-time: slow hooks that end together write whole rows, and lose none when the record is moved aside (#6163)"
fresh_state
full=$(( slow_cap / fill_row_bytes ))
fill_rows "$full" > "$SLOW"
for k in 1 2 3 4 5 6 7 8 9 10 11 12; do aged_run seven.sh 300 & done
wait
whole="$(cat "$SLOW" "$SLOW.1" 2>/dev/null | grep -cE '^[0-9T:-]+[+-][0-9]{4}	seven[.]sh	[0-9]+	7	[0-9.]+$')"
if [ "$whole" = 12 ] && [ "$(rows "$SLOW" "$SLOW.1")" = $(( full + 12 )) ]; then pass; else fail "twelve slow hooks ending together left $whole whole rows, and $(rows "$SLOW" "$SLOW.1") rows in all, not 12 and $(( full + 12 ))"; fi

echo "hook-time: a record that cannot be written does not stop the other (#6163)"
for blocked in "$SLOW" "$SLOW.lock"; do
  fresh_state
  mkdir -p "$blocked"
  aged_run seven.sh 300
  if [ "$(rows "$ALL")" = 1 ]; then pass; else fail "with $(basename "$blocked") not writable, the ordinary record holds $(rows "$ALL") rows, not 1"; fi
done
for blocked in "$ALL" "$ALL.lock"; do
  fresh_state
  mkdir -p "$blocked"
  aged_run seven.sh 300
  if [ "$(rows "$SLOW")" = 1 ]; then pass; else fail "with $(basename "$blocked") not writable, the slow record holds $(rows "$SLOW") rows, not 1"; fi
done

echo "hook-time: a hook whose slow row cannot be written yet answers and ends all the same (#6163)"
fresh_state
/usr/bin/perl -e 'use Fcntl ":flock"; open(my $l, ">>", $ARGV[0]) or exit 1; flock($l, LOCK_EX) or exit 1; open(my $r, ">", $ARGV[1]) or exit 1; close $r; sleep 300' "$SLOW.lock" "$S/held" < /dev/null > /dev/null 2>&1 &
holder=$!
if hang_wait '[ -e "$S/held" ]'; then pass; else fail "the slow record's lock was never held, so the rows below show nothing"; fi
out="$(printf '%s' '{}' | "$S/hooks/past-third.sh")"; rc=$?
if [ "$rc" = 2 ] && [ "$out" = '{"decision":"block"}' ]; then pass; else fail "with the slow record held by another process the hook exited $rc saying [$out]"; fi
if hang_wait '[ "$(rows "$ALL")" = 1 ]' && kill -0 "$holder" 2>/dev/null; then pass; else fail "the ordinary row was not written while the slow record was held"; fi
window_wait 1 '[ "$(rows "$SLOW")" != 0 ]'; past_lock=$?
if [ "$past_lock" = 1 ]; then pass; else fail "the slow row was written past the lock another process held"; fi
kill -KILL "$holder"; wait "$holder" 2>/dev/null
if hang_wait '[ "$(rows "$SLOW")" = 1 ]' && cmp -s "$SLOW" "$ALL"; then pass; else fail "the slow row was not written once the lock was free: [$(cat "$SLOW" 2>/dev/null)]"; fi

slow_report() { TZ=America/New_York /usr/bin/perl "$S/hooks/lib/hook-time.pl" report "$S" 2>&1; }
has_line() { printf '%s\n' "$report" | grep -cxF -- "$1"; }
says() { case "$report" in *"$1"*) return 0 ;; esac; return 1; }

echo "hook-time: the report gives the slow runs a part of their own, by hook and by day in this Mac's time, and adds none of them to the medians (#6163)"
fresh_state
both="2026-12-31T04:23:00-0500	a.sh	9751	10	70.1"
printf '%s\n' "$both" "2026-12-31T04:23:01-0500	a.sh	90	10	70.1" "2026-12-31T04:23:02-0500	a.sh	80	10	70.1" > "$ALL"
printf '%s\n' "2026-12-25T23:30:00-0500	a.sh	4000	10	60.0" "2026-12-26T04:45:00+0000	a.sh	10040	10	60.0" > "$SLOW.1"
printf '%s\n' "2026-12-30T12:00:00-0500	b.sh	70000	180	60.0" "2026-12-31T04:22:00-0500	a.sh	9749	10	70.1" "$both" > "$SLOW"
report="$(slow_report)"; rc=$?
if [ "$rc" = 0 ] && [ "$(has_line "a.sh	3	90	9751	10	yes")" = 1 ]; then pass; else fail "the slow record changed the ordinary table (exit $rc): $report"; fi
if [ "$(has_line "day	hook	slow_runs	at_limit	longest_ms	limit_s")" = 1 ]; then pass; else fail "the slow runs have no part of their own: $report"; fi
if [ "$(has_line "2026-12-25	a.sh	2	1	10040	10")" = 1 ]; then pass; else fail "two slow runs of one evening in this Mac's time, one written at another offset, are not counted on that day: $report"; fi
if [ "$(has_line "2026-12-31	a.sh	2	1	9751	10")" = 1 ]; then pass; else fail "of two runs, 249 ms and 251 ms short of a 10 s limit, one should count as at its limit: $report"; fi
if [ "$(has_line "2026-12-30	b.sh	1	0	70000	180")" = 1 ]; then pass; else fail "the day and hook of a third slow run are not shown: $report"; fi
if says "from 2026-12-25 23:30 to 2026-12-31 04:23"; then pass; else fail "the report does not say from when to when the slow record reaches: $report"; fi
if says "not in the slow record"; then fail "the report says slow runs are missing from the slow record when none is: $report"; else pass; fi

echo "hook-time: the report says which slow runs never reached the slow record, and how runs with no readable limit count (#6163)"
printf '%s\n' "2026-12-31T04:24:00-0500	c.sh	9000	10	70.1" "2026-12-31T04:25:00-0500	d.sh	9000	?	70.1" >> "$ALL"
report="$(slow_report)"
if says "1 slow run counted in the first table is not in the slow record"; then pass; else fail "a slow run missing from the slow record is not mentioned: $report"; fi
if [ "$(has_line "d.sh	1	9000	9000	?	?")" = 1 ] && says "1 run in the first table had no limit that could be read, of d.sh. "; then pass; else fail "a run with no readable limit is not said, with its hook's name, to be neither slow nor fast: $report"; fi
printf '%s\n' "2026-12-31T04:24:00-0500	e.sh	4000	10	70.1" "2026-12-31T04:25:00-0500	e.sh	90	?	70.1" "2026-12-31T04:26:00-0500	f.sh	9000	?	70.1" "2026-12-31T04:27:00-0500	f.sh	100	10	70.1" > "$ALL"
report="$(slow_report)"
if [ "$(has_line "e.sh	2	90	4000	10	yes")" = 1 ]; then pass; else fail "a newer run with no readable limit took away the limit of the hook's other run: $report"; fi
if [ "$(has_line "f.sh	2	100	9000	10	")" = 1 ]; then pass; else fail "a run with no readable limit was judged by the limit of the hook's other run: $report"; fi
if says "2 runs in the first table had no limit that could be read, of e.sh, f.sh. " && ! says "shown as ?"; then pass; else fail "the note on runs with no readable limit does not name their hooks, or says the table shows a ? it does not: $report"; fi

echo "hook-time: a third of the limit a run is judged by is one rule for the recorder and the report (#6163)"
printf '%s\n' "2026-12-31T04:24:00-0500	at-third.sh	3000	9	1.0" "2026-12-31T04:24:00-0500	past-third.sh	3001	9	1.0" > "$ALL"
report="$(slow_report)"
if [ "$(has_line "at-third.sh	1	3000	3000	9	")" = 1 ] && [ "$(has_line "past-third.sh	1	3001	3001	9	yes")" = 1 ]; then pass; else fail "3000 ms of 9 s should not be near the limit and 3001 ms should: $report"; fi
shares="$(grep -cE '/ *3([^0-9]|$)|SLOW_SHARE *=' "$HERE/lib/hook-time.pl")"
if [ "$shares" = 1 ]; then pass; else fail "a third of the limit is written $shares times in hook-time.pl, not once"; fi

echo "hook-time: a limit over 10 s and up to 60 s is judged as 10 s, so a longer limit never hides a run that was slow before it (#5138)"
for limit in 10 11 15 30 60; do
  printf '%s\n' "2026-12-31T04:24:00-0500	at-bar.sh	3333	$limit	1.0" "2026-12-31T04:24:00-0500	past-bar.sh	3334	$limit	1.0" > "$ALL"
  report="$(slow_report)"
  if [ "$(has_line "at-bar.sh	1	3333	3333	$limit	")" = 1 ] && [ "$(has_line "past-bar.sh	1	3334	3334	$limit	yes")" = 1 ]; then pass; else fail "with a limit of $limit s, 3333 ms should not be slow and 3334 ms should: $report"; fi
done
printf '%s\n' "2026-12-31T04:24:00-0500	long-at.sh	60000	180	1.0" "2026-12-31T04:24:00-0500	long-past.sh	60001	180	1.0" "2026-12-31T04:24:00-0500	just-over.sh	20000	61	1.0" > "$ALL"
report="$(slow_report)"
if [ "$(has_line "long-at.sh	1	60000	60000	180	")" = 1 ] && [ "$(has_line "long-past.sh	1	60001	60001	180	yes")" = 1 ] && [ "$(has_line "just-over.sh	1	20000	20000	61	")" = 1 ]; then pass; else fail "a limit over 60 s should still be judged by a third of itself: $report"; fi
fresh_state
sed 's/"timeout": 7/"timeout": 30/' "$S/settings.json" > "$S/settings.thirty" && mv "$S/settings.json" "$S/settings.seven" && mv "$S/settings.thirty" "$S/settings.json"
aged_run seven.sh 400
aged_run seven.sh 200
if [ "$(rows "$ALL")" = 2 ] && [ "$(cut -f 4 "$ALL" | sort -u)" = 30 ] && [ "$(rows "$SLOW")" = 1 ] && [ "$(cat "$SLOW")" = "$(head -1 "$ALL")" ]; then pass; else fail "of runs of 4 s and 2 s under a limit of 30 s, the first alone should be in the slow record: [$(cat "$SLOW" 2>/dev/null)] of [$(cat "$ALL" 2>/dev/null)]"; fi
printf '%s\n' "2026-12-31T04:24:00-0500	a.sh	15000	30	1.0" "2026-12-31T04:25:00-0500	a.sh	29800	30	1.0" > "$SLOW"
report="$(slow_report)"
if [ "$(has_line "2026-12-31	a.sh	2	1	29800	30")" = 1 ]; then pass; else fail "only a run that reached its own limit of 30 s should count as at its limit: $report"; fi
mv "$S/settings.seven" "$S/settings.json"

echo "hook-time: an empty slow record and one that cannot be read are two different lines (#6163)"
none_said="The slow record holds no run"
unread_said="The slow record cannot be read"
fresh_state
report="$(slow_report)"; rc=$?
if [ "$rc" = 0 ] && says "$none_said" && ! says "cannot be read"; then pass; else fail "with no slow record yet the report exited $rc saying: $report"; fi
: > "$SLOW"
report="$(slow_report)"; rc=$?
if [ "$rc" = 0 ] && says "$none_said" && ! says "cannot be read"; then pass; else fail "with an empty slow record the report exited $rc saying: $report"; fi
rm -f "$SLOW"; mkdir "$SLOW"
report="$(slow_report)"; rc=$?
if [ "$rc" = 1 ] && says "$unread_said: $SLOW" && ! says "$none_said"; then pass; else fail "with a folder where the slow record goes the report exited $rc saying: $report"; fi
rmdir "$SLOW"; ln -s "$SLOW" "$SLOW"
printf '%s\n' "$both" > "$SLOW.1"
report="$(slow_report)"; rc=$?
if [ "$rc" = 1 ] && says "$unread_said: $SLOW" && [ "$(has_line "2026-12-31	a.sh	1	1	9751	10")" = 1 ]; then pass; else fail "with the newer slow record unreadable and the older one sound the report exited $rc saying: $report"; fi
rm -f "$SLOW" "$SLOW.1"
printf '%s\n' "half a r" "2026-13-45T04:23:00-0500	a.sh	9751	10	70.1" > "$SLOW"
report="$(slow_report)"; rc=$?
if [ "$rc" = 1 ] && says "2 lines of the slow record could not be read" && ! says "$none_said"; then pass; else fail "with nothing but broken lines in the slow record the report exited $rc saying: $report"; fi
fresh_state
mkdir "$ALL"
report="$(slow_report)"; rc=$?
if [ "$rc" = 1 ] && says "The record of every run cannot be read: $ALL"; then pass; else fail "with the ordinary record unreadable the report exited $rc saying: $report"; fi

echo "hook-time: nothing is recorded where no settings.json sits above the hooks (#5688)"
mkdir -p "$T/later"
mv "$T/hooks-kept" "$T/later/hooks"
mv "$T/conf/settings.json" "$T/later/settings.json"; rm -rf "$T/conf/state"
printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh"
LOG="$T/later/state/hook-times.tsv"
printf '%s' '{}' | "$T/later/hooks/plain-gate.sh"
if wait_line plain-gate.sh; then pass; else fail "the run after the unrecorded one, under a settings.json, left no line, so the absence below shows nothing"; fi
if [ -e "$T/conf/state" ]; then fail "a hooks folder with no settings.json beside it wrote a record"; else pass; fi

echo "hook-time: every hook registered before a Bash command records its time, but rtk-rewrite.sh, whose text rtk holds to the checksum recorded in .rtk-hook.sha256 and refuses to run without (#5688)"
bash_hooks() {
  jq -r '.hooks.PreToolUse[] | (.matcher // "") as $m | select($m == "" or $m == "*" or ("Bash" | test("^(" + $m + ")$"))) | .hooks[] | .command | sub(".*/"; "")' "$1" < /dev/null
}
cat > "$T/matchers.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"hooks": [{"type": "command", "command": "/h/hooks/no-matcher.sh"}]},
  {"matcher": "", "hooks": [{"type": "command", "command": "/h/hooks/empty-matcher.sh"}]},
  {"matcher": "*", "hooks": [{"type": "command", "command": "/h/hooks/star-matcher.sh"}]},
  {"matcher": "Edit|Bash", "hooks": [{"type": "command", "command": "/h/hooks/one-of-two.sh"}]},
  {"matcher": "BashOutput", "hooks": [{"type": "command", "command": "/h/hooks/longer-name.sh"}]},
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "/h/hooks/other-tool.sh"}]}
]}}
JSON
matched="$(bash_hooks "$T/matchers.json" 2>&1 | tr '\n' ' ')"
if [ "$matched" = "no-matcher.sh empty-matcher.sh star-matcher.sh one-of-two.sh " ]; then pass; else fail "the hooks that run before a Bash command were read as [$matched]"; fi
missing=""; checked=0; exempt=""
timed_by='. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true'
if settings="$(hook_settings_file "$HERE/..")"; then pass; else fail "neither settings.hooks.json nor settings.json is beside $HERE, so the hooks registered for Bash could not be read"; fi
names="$(bash_hooks "$settings")"; jq_rc=$?
while IFS= read -r name; do
  [ -n "$name" ] && [ -f "$HERE/$name" ] || continue
  checked=$((checked + 1))
  head -5 "$HERE/$name" | grep -qF "$timed_by" && continue
  if [ "$name" = rtk-rewrite.sh ] && [ -f "$HERE/.rtk-hook.sha256" ]; then exempt="$name"; else missing+=" $name"; fi
done <<< "$(printf '%s\n' "$names" | sort -u)"
if [ "$jq_rc" = 0 ] && [ "$checked" -gt 20 ]; then pass; else fail "the hooks registered for Bash could not be listed (jq exit $jq_rc, $checked checked), so nothing was checked"; fi
if [ -z "$missing" ]; then pass; else fail "these hooks run before Bash commands and record no time:$missing"; fi
if [ "$exempt" = rtk-rewrite.sh ]; then pass; else fail "rtk-rewrite.sh is no longer a hook registered for Bash that records no time, so its exemption here and in the README can go"; fi

echo "hook-time: with no scratch folder this suite refuses to run (#5688)"
refused="$(TMPDIR="$T/not-there" bash "$HERE/test-hook-time.sh" 2>&1)"; refused_rc=$?
case "$refused_rc:$refused" in
  1:*"no scratch folder could be made"*"SUITE-RESULT passed=0 failed=1") pass ;;
  *) fail "with no scratch folder to be had the suite exited $refused_rc saying: ${refused:0:300}" ;;
esac

printf 'SUITE-RESULT passed=%d failed=%d\n' "$passed" "$failed"
[ "$failed" = 0 ]
