#!/usr/bin/env bash
# send-gate: scans hooks/lib/pr-opening-check.sh hooks/lib/ci-direct-checks.py hooks/lib/ai-review-common.sh hooks/lib/merge-ahead.sh hooks/lib/full-run-slot.sh hooks/lib/merge-turn.sh hooks/lib/run-backstop.sh hooks/run-all-tests.sh
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/pr-opening-check-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/pr-opening-check-harness.sh is missing, so there is no fixture repository to check. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

printf '#!/usr/bin/env bash\ncat "%s"\n' "$W/now" > "$W/bin/set-clock"; chmod +x "$W/bin/set-clock"
at(){ printf '%s\n' "$1" > "$W/now.new" && mv -f "$W/now.new" "$W/now"; }
T0=5000000
at "$T0"
export PR_OPENING_CHECK_CLOCK="$W/bin/set-clock" HOOK_TESTS_SLOT_NOW="$W/bin/set-clock" HOOK_TESTS_SLOT_SLEEP="$W/bin/nap"
export FAKE_COSTS="$W/costs" RUNNER_ENV_LOG="$W/runner-env"
costs(){ : > "$FAKE_COSTS"; while [ $# -ge 3 ]; do printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$FAKE_COSTS"; shift 3; done; }
mk_large(){
  mk "$1"
  rm -f "$REPO/tests/test-unlisted.sh.fails"; printf '# changed on this branch\n' >> "$REPO/tests/test-unlisted.sh"
  G add -A; G commit -q -m "change a suite the push gate does not list"
}
told(){ sed -n "s/^$1=//p" "$RUNNER_ENV_LOG" 2>/dev/null; }
tickets(){ find "$W/slot/full-run" -type f -name '[0-9]*' ! -name '*.*' 2>/dev/null | grep -c . || true; }
holds(){
  ( . "$DIR/lib/merge-turn.sh"; TURN_PID="${3:-$LIVE}"; TURN_PID_START="$1"; TURN_LIMIT="$2"
    MWR_TURN_DIR="$W/slot" turn_open full-run; turn_join /work/other "$T0" && turn_look "$T0" 999999 )
}
( /bin/sleep 1200 & printf '%s\n' "$!" > "$W/live.pid" ) </dev/null >/dev/null 2>&1
LIVE="$(cat "$W/live.pid")"
trap 'kill "$LIVE" 2>/dev/null; rm -rf "$W"' EXIT
LIVE_BEGAN="$(ps -o lstart= -p "$LIVE" 2>/dev/null | sed -e 's/^ *//' -e 's/ *$//')"
[ -n "$LIVE_BEGAN" ] || bad "ps did not say when the fixture's holder began, so the rows on a live holder measure nothing"
start(){
  local began_job="$1.pid"
  rm -f "$1.pid" "$1.exit"
  ( ( bash "$CHECK" --dir "$REPO" > "$1" 2>&1 & kept=$!; printf '%s\n' "$kept" > "$1.pid"; wait "$kept"; printf '%s\n' "$?" > "$1.exit" ) & ) </dev/null >/dev/null 2>&1
  hang_wait '[ -s "$began_job" ]' || bad "a check could not be started"
  started_pid="$(cat "$began_job" 2>/dev/null)"
}
ended(){
  local said_exit="$1.exit"
  hang_wait '[ -s "$said_exit" ]'
  cat "$said_exit" 2>/dev/null || echo "still running"
}

echo "D1 the deadline is worked out from the recorded seconds of the suites picked, never under 30 minutes (#5790)"
mk_large short; costs
run
check_eq "D1 a check of quick suites passes" "0" "$RC"
check "D1 and keeps the 30 minutes" "It ends its own run after 30m 00s" "$OUT"
check_eq "D1 and its runner is told that time, and the time to report in past it" "$(( T0 + 1800 + 150 ))" "$(told HOOK_TESTS_DEADLINE)"
mk_large long; costs tests/test-alpha.sh 12000 measured
run
check_eq "D1 a check main refused in advance for its time runs, and passes" "0" "$RC"
check_not "D1 and is refused nothing for its cost" "FAILED: the suites chosen" "$OUT"
check "D1 saying the deadline and what it came from" "It ends its own run after 84m 00s, worked out from the 200m 02s its suites were last recorded at on this Mac" "$OUT"
check_eq "D1 the runner is handed that deadline" "$(( T0 + 5040 + 150 ))" "$(told HOOK_TESTS_DEADLINE)"
check_eq "D1 and stops what is still running when the deadline comes, not before it" "150" "$(told HOOK_TESTS_BACKSTOP_RESERVE)"

echo "D2 a deadline set by hand still wins"
mk_large hand; costs tests/test-alpha.sh 12000 measured
PR_OPENING_CHECK_DEADLINE_SECONDS=20000 run
check_eq "D2 a longer one is kept" "$(( T0 + 20000 + 150 ))" "$(told HOOK_TESTS_DEADLINE)"
check "D2 and said as set by hand" "It ends its own run after 333m 20s, set by PR_OPENING_CHECK_DEADLINE_SECONDS" "$OUT"
mk_large handshort; costs tests/test-alpha.sh 12000 measured
PR_OPENING_CHECK_DEADLINE_SECONDS=2000 run
check_eq "D2 one too short for the suites is refused in advance" "1" "$RC"
check "D2 naming the deadline that would fit" "run this again with PR_OPENING_CHECK_DEADLINE_SECONDS=5040" "$OUT"
mk_large handtiny; costs; : > "$RUNNER_ENV_LOG"
PR_OPENING_CHECK_DEADLINE_SECONDS=300 run
check_eq "D2 one under 10 minutes is kept by the check alone, and the check passes" "0" "$RC"
check_eq "D2 so the runner is handed none" "" "$(told HOOK_TESTS_DEADLINE)"

echo "D3 a suite with no recorded time is counted at a stated stand in, never at nothing"
mk_large stand; costs tests/test-alpha.sh 9000 measured tests/test-beta.sh 40 median
run
check "D3 at what the runner's deal gives it, the median" "1 of them with no recorded time, counted at 40s each" "$OUT"
check "D3 and that is in the sum" "the 150m 41s its suites" "$OUT"
mk_large standall; costs tests/test-alpha.sh 1 median tests/test-beta.sh 1 median tests/test-unlisted.sh 1 median
run
check "D3 and at 60 seconds each where no suite has a record to take a median from" "3 of them with no recorded time, counted at 60s each" "$OUT"
check "D3 which is in the sum too" "the 3m 00s its suites" "$OUT"
mk_large standbad; costs tests/test-alpha.sh soon measured
run
check "D3 a time that is no number is counted so too" "1 of them with no recorded time, counted at 60s each" "$OUT"

echo "D4 a suite the runner stopped at the deadline is named as late, and the finished ones are still reported"
for said in 'STOPPED BY THE RUN: %s was still running' 'STOPPED BY THE RUN: %s was not started'; do
  if cat "$DIR/lib/run-backstop.sh" "$DIR/run-all-tests.sh" | grep -F -- "$said" > /dev/null; then ok; else bad "D4 neither the runner nor its backstop prints '$said', which the check reads"; fi
done
mk_large lates; costs
printf 'STOPPED BY THE RUN: test-beta.sh was still running 150s before the deadline in HOOK_TESTS_DEADLINE, and was stopped by the run'"'"'s backstop\n' > "$REPO/tests/test-beta.sh.says"
printf 'STOPPED BY THE RUN: test-unlisted.sh was not started, because the run'"'"'s backstop had fired 150s before the deadline in HOOK_TESTS_DEADLINE.\n' > "$REPO/tests/test-unlisted.sh.says"
printf '1\n' > "$REPO/tests/test-alpha.sh.fails"
G add -A; G commit -q -m "two suites stopped at the deadline, and one that fails"
run
check_eq "D4 the check fails" "1" "$RC"
check "D4 the suite still running is named as late" "FAILED: tests/test-beta.sh: it was still running at this check's deadline of 30m 00s and was stopped there" "$OUT"
check "D4 the one never started is named as that" "FAILED: tests/test-unlisted.sh: it was not started before this check's deadline of 30m 00s" "$OUT"
check "D4 the suite that finished and failed is judged as ever" "FAILED: tests/test-alpha.sh: FAIL test-alpha.sh 1 passed, 1 failed" "$OUT"
check "D4 and it alone is run again on the base" "Running the 1 suite(s) that failed again on origin/main" "$OUT"

echo "D5 past the deadline the check gives the runner its time to report, and no more"
mk_large grace; costs
export RUNNER_HOLD="$W/hold-d5"; : > "$RUNNER_HOLD"
start "$W/d5.out"; d5=$started_pid
hang_wait 'grep -q "1 of 3 finished" "$W/d5.out" 2>/dev/null' || bad "D5 the run never said one suite had finished"
at "$(( T0 + 1800 + 100 ))"
n="$(grep -c 'STILL RUNNING' "$W/d5.out")"
hang_wait '[ "$(grep -c "STILL RUNNING" "$W/d5.out")" -ge "$((n + 3))" ] || ! kill -0 "$d5" 2>/dev/null'
if kill -0 "$d5" 2>/dev/null; then ok; else bad "D5 the check stopped the runner before its time to report was over: $(tail -n 3 "$W/d5.out")"; fi
at "$(( T0 + 1800 + 150 ))"
check_eq "D5 then it stops what it started and fails" "1" "$(ended "$W/d5.out")"
check "D5 saying it stopped at its deadline" "STOPPED after 30m 00s" "$(cat "$W/d5.out")"
rm -f "$RUNNER_HOLD"; at "$T0"

echo "Q1 two large checks started together take turns: their suites never run side by side (#5726)"
costs tests/test-alpha.sh 12000 measured
export RUNNER_SPAN_LOG="$W/spans"; : > "$RUNNER_SPAN_LOG"
export RUNNER_HOLD="$W/hold-q1"; : > "$RUNNER_HOLD"
mk_large first; first_repo="$REPO"
start "$W/first.out"
hang_wait 'grep -q "1 of 3 finished" "$W/first.out" 2>/dev/null' || bad "Q1 the first check never ran a suite: $(tail -n 3 "$W/first.out")"
at "$(( T0 + 60 ))"
mk_large second; second_repo="$REPO"
start "$W/second.out"
hang_wait 'grep -q "IN LINE: waiting" "$W/second.out" 2>/dev/null || [ "$(grep -c began "$RUNNER_SPAN_LOG")" -ge 2 ]'
check "Q1 the second says it is waiting, and for which run by folder and branch" "$first_repo, for the opening check of feat/x" "$(grep 'IN LINE: waiting' "$W/second.out")"
check "Q1 and since when" "has held it for 1m" "$(grep 'IN LINE: waiting' "$W/second.out")"
check "Q1 and that the wait is not counted against its deadline" "none of this wait counts against its own deadline" "$(grep 'IN LINE: waiting' "$W/second.out")"
verdict
check_eq "Q1 asked about, it is still running, not hung" "3" "$VRC"
check "Q1 and in line, running no suite yet" "is in line for its turn and has started no suite yet" "$VOUT"
at "$(( T0 + 4060 ))"
hang_wait 'grep -q "IN LINE: still waiting.*66m 40s so far" "$W/second.out" 2>/dev/null || [ "$(grep -c began "$RUNNER_SPAN_LOG")" -ge 2 ]'
check_eq "Q1 past the 45 minutes a run without a limit of its own may hold, the second still waits" "1" "$(grep -c began "$RUNNER_SPAN_LOG")"
rm -f "$RUNNER_HOLD"
check_eq "Q1 the first passes" "0" "$(ended "$W/first.out")"
check_eq "Q1 then the second runs and passes" "0" "$(ended "$W/second.out")"
check_eq "Q1 the first's suites had ended before the second's began" "began ended began ended" "$(cut -d' ' -f1 "$RUNNER_SPAN_LOG" | tr '\n' ' ' | sed 's/ $//')"
check_eq "Q1 the second's deadline is counted from when its turn came" "$(( T0 + 4060 + 5040 + 150 ))" "$(told HOOK_TESTS_DEADLINE)"
check_eq "Q1 both gave the line back" "0" "$(tickets)"
at "$T0"

echo "Q2 a check that picks nothing beyond the push gate's list never waits"
costs; holds "$LIVE_BEGAN" 99999 || bad "Q2 the fixture's holder could not join the line"
mk small
HOOK_TESTS_SLOT_STILL=0 run
check_eq "Q2 it passes beside a run holding the line" "0" "$RC"
check_not "Q2 without waiting" "IN LINE" "$OUT"
check_eq "Q2 and took no place in it" "1" "$(tickets)"
rm -rf "$W/slot"

echo "Q3 how long a holder may keep the line is on its own ticket, and 45 minutes where it holds none"
for row in "2700:" "9000:9000"; do
  from="${row%%:*}"; limit="${row#*:}"
  rm -rf "$W/slot"; at "$T0"; holds "$LIVE_BEGAN" "$limit" || bad "Q3 the fixture's holder could not join the line"
  : > "$RUNNER_SPAN_LOG"; mk_large "hold$from"
  at "$(( T0 + from - 1 ))"
  start "$W/q3.out"; q3=$started_pid
  hang_wait 'grep -q "IN LINE: waiting" "$W/q3.out" 2>/dev/null || ! kill -0 "$q3" 2>/dev/null'
  check_eq "Q3 a second short of ${from}s it waits" "0" "$(grep -c began "$RUNNER_SPAN_LOG")"
  at "$(( T0 + from ))"
  check_eq "Q3 at ${from}s it goes ahead" "0" "$(ended "$W/q3.out")"
done
rm -rf "$W/slot"; at "$T0"

echo "Q4 a holder that died, or whose number another program has now, does not hold the line"
holds "Mon Jan  1 00:00:00 2001" 99999 || bad "Q4 the fixture's holder could not join the line"
mk_large reused
run
check_eq "Q4 a live program under the holder's number that began at another time is no holder" "0" "$RC"
check "Q4 and passing it over is said" "was passed over" "$OUT"
holds "Mon Jan  1 00:00:00 2001" 99999 "$$" || bad "Q4 the fixture's holder could not join the line"
mk_large reusedabove
run
check "Q4 nor is one that started this check, for a run started inside the holder's" "was passed over" "$OUT"
export RUNNER_HOLD="$W/hold-q4"; : > "$RUNNER_HOLD"
mk_large dies; dies_repo="$REPO"
start "$W/dies.out"; dies=$started_pid
hang_wait 'grep -q "1 of 3 finished" "$W/dies.out" 2>/dev/null' || bad "Q4 the holder never ran a suite"
mk_large after
start "$W/after.out"; after=$started_pid
hang_wait 'grep -q "IN LINE: waiting" "$W/after.out" 2>/dev/null || ! kill -0 "$after" 2>/dev/null'
kill -KILL "$dies" 2>/dev/null; ended "$W/dies.out" > /dev/null
rm -f "$RUNNER_HOLD"
check_eq "Q4 the check behind one killed outright runs and passes" "0" "$(ended "$W/after.out")"
check_eq "Q4 and leaves the line empty" "0" "$(tickets)"

echo "Q5 the line is given back on every way out"
mk_large fails; printf '1\n' > "$REPO/tests/test-beta.sh.fails"; G add -A; G commit -q -m "break beta"
run
check_eq "Q5 a check that fails" "1:0" "$RC:$(tickets)"
mk_large conflict; main_moves tests/test-unlisted.sh "main changes the same suite"
run
check_eq "Q5 a check that stops at a conflict with main" "2:0" "$RC:$(tickets)"
: > "$RUNNER_HOLD"
mk_large signaled
start "$W/signaled.out"; signaled=$started_pid
hang_wait 'grep -q "1 of 3 finished" "$W/signaled.out" 2>/dev/null' || bad "Q5 the check to be stopped never ran a suite"
mk_large waiting
start "$W/waiting.out"; waiting=$started_pid
hang_wait 'grep -q "IN LINE: waiting" "$W/waiting.out" 2>/dev/null || ! kill -0 "$waiting" 2>/dev/null'
kill -TERM "$waiting" 2>/dev/null; ended "$W/waiting.out" > /dev/null
check_eq "Q5 a waiting check stopped by a signal leaves only the one ahead" "1" "$(tickets)"
check "Q5 and says it was stopped" "STOPPED: this run was ended before it finished" "$(cat "$W/waiting.out")"
kill -TERM "$signaled" 2>/dev/null; ended "$W/signaled.out" > /dev/null
check_eq "Q5 a running check stopped by a signal leaves none" "0" "$(tickets)"
rm -f "$RUNNER_HOLD"

echo "Q6 a check that cannot wait any longer runs nothing and says so, and is never a pass"
holds "$LIVE_BEGAN" 99999 || bad "Q6 the fixture's holder could not join the line"
: > "$RUNNER_SPAN_LOG"; mk_large refused
HOOK_TESTS_SLOT_STILL=0 run
check_eq "Q6 it fails" "1" "$RC"
check "Q6 naming the line and who holds it" "FAILED: this Mac's line for large runs: " "$OUT"
check_eq "Q6 no suite ran" "0" "$(grep -c began "$RUNNER_SPAN_LOG")"
verdict
check_eq "Q6 and no pass is recorded" "1" "$VRC"
mk_large badsetting
HOOK_TESTS_SLOT_HOLD=soon run
check_eq "Q6 a setting of the line nobody can read fails the check" "1" "$RC"
check "Q6 by name" "HOOK_TESTS_SLOT_HOLD='soon' is not a whole number of seconds" "$OUT"
rm -rf "$W/slot"

opening_result
