#!/usr/bin/env bash
# send-gate: scans hooks/lib/pr-opening-check.sh hooks/lib/ci-direct-checks.py hooks/lib/ai-review-common.sh hooks/lib/merge-ahead.sh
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

echo "a suite failing on the base too is main being red: said, and not held against the branch"
mk mainred
main_moves tests/test-alpha.sh.fails "1"
run
check_eq "the check exits 0" "0" "$RC"
check "it says main is red, naming the suite by its path" "MAIN IS RED: tests/test-alpha.sh fails on origin/main itself too" "$OUT"
check "and the pass says so" "(with main red, named above)" "$OUT"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that carries main's red for the gate to say" "MAIN IS RED: tests/test-alpha.sh fails on origin/main itself too" "$VOUT"

echo "but a suite failing more checks on the branch than on the base is the branch's as well"
printf '3\n' > "$REPO/tests/test-alpha.sh.fails"; G add -A; G commit -q -m "break alpha more"
run
check_eq "the check exits 1" "1" "$RC"
check "it says how many checks fail on the branch alone" "2 of the checks failing here do not fail there" "$OUT"
check "and names the first" "FAIL: check 2 of test-alpha.sh" "$OUT"
verdict
check_eq "and the verdict is a failure" "1" "$VRC"

echo "a suite failing fewer checks on the branch, each of them failing on the base too, is still main's"
mk fewer
printf 'check 1 of test-alpha.sh\n' > "$REPO/tests/test-alpha.sh.names"; G add -A; G commit -q -m "alpha fails one check"
main_moves tests/test-alpha.sh.fails "3"
run
check_eq "the check exits 0" "0" "$RC"
check "main is red" "MAIN IS RED: tests/test-alpha.sh fails on origin/main itself too" "$OUT"

echo "a suite failing a check on the branch that does not fail on the base is the branch's, however many fail there"
mk newcheck
printf 'a check only the branch fails\n' > "$REPO/tests/test-alpha.sh.names"; G add -A; G commit -q -m "alpha fails a new check"
main_moves tests/test-alpha.sh.fails "3"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the suite as failed" "FAILED: tests/test-alpha.sh:" "$OUT"
check "and the check that fails on the branch alone" "a check only the branch fails" "$OUT"
check_not "main is not called red for it" "MAIN IS RED" "$OUT"
verdict
check_eq "and the verdict is a failure" "1" "$VRC"

echo "a suite that crashed on the branch is never set aside, though it fails on the base"
mk crashed
printf 'boom\n' > "$REPO/tests/test-alpha.sh.says"; G add -A; G commit -q -m "alpha crashes"
main_moves tests/test-alpha.sh.fails "1"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the suite as failed" "FAILED: tests/test-alpha.sh:" "$OUT"
check "saying its run printed no result line" "printed no result line" "$OUT"
check_not "main is not called red for it" "MAIN IS RED" "$OUT"
verdict
check_eq "and the verdict is a failure" "1" "$VRC"

echo "nor one stopped at its wall clock, though the base's is stopped the same way and both print a result"
mk stoppedboth
main_moves tests/test-alpha.sh.says $'FAIL: test-alpha.sh ran past its own wall clock of 5s and was stopped (SUITE_WALL_TIMEOUT).\nSUITE-RESULT passed=3 failed=1'
run
check_eq "the check exits 1" "1" "$RC"
check "it names the suite as failed" "FAILED: tests/test-alpha.sh:" "$OUT"
check "saying it was stopped before it finished" "stopped at its wall clock" "$OUT"
check_not "main is not called red for it" "MAIN IS RED" "$OUT"

echo "nor one that said it could not be measured on a busy machine"
mk overloaded
printf 'SUITE-DEADLINE-UNMEASURED stopped at its 5s wall clock at a load average of 40 on 12 cores\n' > "$REPO/tests/test-alpha.sh.says"; G add -A; G commit -q -m "alpha unmeasured"
main_moves tests/test-alpha.sh.fails "1"
run
check_eq "the check exits 1" "1" "$RC"
check "it says the suite could not be measured, by its path" "FAILED: tests/test-alpha.sh: it could not be run or measured here" "$OUT"
check_not "main is not called red for it" "MAIN IS RED" "$OUT"

echo "nor one whose failing checks the runner did not all name"
mk capped
main_moves tests/test-alpha.sh.fails "3"
OUT="$(FAKE_DETAIL_MAX=2 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it says not every failing check was named" "not every check that failed" "$OUT"
check_not "main is not called red for it" "MAIN IS RED" "$OUT"

echo "a failing check that names the clone it ran in is the same check in the base's clone"
mk clonepath
main_moves tests/test-alpha.sh.names "a file under @ROOT@ is wrong"
run
check_eq "the check exits 0" "0" "$RC"
check "main is red" "MAIN IS RED: tests/test-alpha.sh fails on origin/main itself too" "$OUT"

echo "two suites with one file name are told apart by their paths, never matched by the name"
mk samename
main_moves tests/test-alpha.sh.fails "1"
G fetch -q origin 2>/dev/null; G merge -q --no-edit origin/main 2>/dev/null
suite_text > "$REPO/tools/test-alpha.sh"; printf '1\n' > "$REPO/tools/test-alpha.sh.fails"; printf '0\n' > "$REPO/tests/test-alpha.sh.fails"
printf 'SUITE tests/test-alpha.sh\nSUITE tools/test-alpha.sh\nWHEN-A-SUITE-CHANGES tests/test-beta.sh\n' > "$REPO/scanner-list.txt"
G add -A; G commit -q -m "a second test-alpha.sh, failing, and the first one fixed"
run
check_eq "the check exits 1: the suite failing on the branch is not the one failing on the base" "1" "$RC"
check "it says the result could not be matched to one suite by its name" "share the file name test-alpha.sh" "$OUT"
check "naming one path" "tests/test-alpha.sh" "$OUT"
check "and the other" "tools/test-alpha.sh" "$OUT"
check_not "main is not called red for it" "MAIN IS RED" "$OUT"

echo "a failure set aside as main being red leaves every other suite listed to have reported"
mk dropped
main_moves tests/test-alpha.sh.fails "1"
printf '2\n' > "$REPO/tests/test-beta.sh.fails"; printf 'test-beta.sh\n' > "$REPO/runner-leaves-out"
G add -A; G commit -q -m "beta fails, and the runner leaves it out of its report"
run
check_eq "the check exits 1" "1" "$RC"
check "the suite the report leaves out is held, by its path" "FAILED: tests/test-beta.sh:" "$OUT"
check "saying the runner's report holds no result line for it" "holds no result line for it" "$OUT"
check_not "and nothing is said as passed" "PASSED:" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"

echo "nor does a pass stand where the runner's total is not the count of the suites listed"
mk total
main_moves tests/test-alpha.sh.fails "1"
printf '1\n' > "$REPO/runner-says-ran"; G add -A; G commit -q -m "the runner totals one suite of two"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the runner" "FAILED: the suite runner: its report does not add up" "$OUT"
check "quoting the total it gave" "1 of 1 SUITES FAILED" "$OUT"
check_not "and nothing is said as passed" "PASSED:" "$OUT"

echo "nor where the runner's exit is not that of a run with failed suites"
mk exits
main_moves tests/test-alpha.sh.fails "1"
printf '137\n' > "$REPO/runner-exits"; G add -A; G commit -q -m "the runner exits as one killed"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the runner" "FAILED: the suite runner: its report does not add up" "$OUT"
check "and its exit" "exit 137" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"

echo "a script a pull request workflow runs fails the check by name"
mk direct
printf 'x\n' > "$REPO/direct-fails"; G add -A; G commit -q -m "break the direct check"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the script" "FAILED: tools/ci-direct.sh: exit 1" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"

echo "a job is judged by the exit it gave, even where the shell no longer holds that exit when it is waited on"
cat > "$W/lose-wait.sh" <<'EOS'
wait(){
  if [ -n "${1:-}" ] && { { [ "${LOSE_EXIT_OF:-}" = direct ] && [ "$1" = "${d_pid:-}" ]; } || { [ "${LOSE_EXIT_OF:-}" = runner ] && [ "$1" = "${runner_pid:-}" ]; }; }; then
    builtin wait "$1" >/dev/null 2>&1
    [ -z "${LOSE_EXIT_TOO:-}" ] || rm -f "${work:-/nonexistent}"/*.exit
    printf '%s\n' "$1" >> "$LOSE_EXIT_LOG"
    [ "${LOSE_EXIT_TOO:-}" != zero ] || return 0
    echo "pr-opening-check.sh: line 1: wait: pid $1 is not a child of this shell" >&2
    return 127
  fi
  builtin wait "$@"
}
EOS
lose_run(){
  : > "$W/lose-exit.log"
  OUT="$(BASH_ENV="$W/lose-wait.sh" LOSE_EXIT_OF="$1" LOSE_EXIT_TOO="${2:-}" LOSE_EXIT_LOG="$W/lose-exit.log" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
  if [ -s "$W/lose-exit.log" ]; then ok; else bad "the stand in for wait never took the $1 job's exit, so the rows after it measured an ordinary run: ${OUT:0:600}"; fi
}
mk lost
lose_run direct
check_eq "a workflow's script that exited 0 passes the run, though the shell lost its exit" "0" "$RC"
check_not "and it is not said to have failed" "FAILED: tools/ci-direct.sh" "$OUT"
check_not "nor the 127 the shell's wait gave said as its exit" "exit 127" "$OUT"
printf 'x\n' > "$REPO/direct-fails"; G add -A; G commit -q -m "break the direct check"
lose_run direct
check_eq "a workflow's script that exited 1 fails the run, though the shell lost its exit" "1" "$RC"
check "by the exit it gave, never the 127 that begins the same way" "FAILED: tools/ci-direct.sh: exit 1: " "$OUT"
check "a run with nothing not read counts its failure in its last line as it always has" "is not ready to open. 1 failed: tools/ci-direct.sh. " "$OUT"
check "and says to fix it with a new commit" "Fix each with a new commit, then run this again: the record is for the exact head." "$OUT"
check_not "and calls nothing not read" "could not be read" "$OUT"
G rm -q direct-fails; G commit -q -m "the script passes again"
lose_run direct too
check_eq "a workflow's script whose exit nothing holds fails the run: it is not shown to have passed" "1" "$RC"
check "and is said as not read, never as failed" "NOT READ: tools/ci-direct.sh: " "$OUT"
check_not "with no exit it did not give" "FAILED: tools/ci-direct.sh" "$OUT"
check "the run's last line counts it as not read" "is not ready to open. 1 could not be read: tools/ci-direct.sh. " "$OUT"
check_not "and counts nothing as failed" "1 failed: " "$OUT"
check "and says only a rerun is needed" "Run this again: a check whose exit could not be read needs no change, only another run." "$OUT"
check_not "never a new commit" "Fix each with a new commit" "$OUT"
verdict
check_eq "and no pass is recorded: the verdict is a failure" "1" "$VRC"
printf '2\n' > "$REPO/tests/test-beta.sh.fails"; G add -A; G commit -q -m "break beta while the script's exit is lost"
lose_run direct too
check_eq "a run with one check not read and one suite failing fails" "1" "$RC"
check "and its last line counts the two apart" "is not ready to open. 1 failed: tests/test-beta.sh; and 1 could not be read: tools/ci-direct.sh. " "$OUT"
check "and says the failure needs a new commit" "Fix each with a new commit, then run this again: the record is for the exact head." "$OUT"
G rm -q tests/test-beta.sh.fails; G commit -q -m "beta passes again"
G commit -q --allow-empty -m "the runner's exit is lost"
lose_run runner
check_eq "a runner whose every suite passed passes the run, though the shell lost its exit" "0" "$RC"
check "and says they all passed" "All 2 whole repository suites passed" "$OUT"
check_not "and the runner is not said to have failed" "FAILED: the suite runner" "$OUT"
G commit -q --allow-empty -m "nothing holds the runner's exit"
lose_run runner too
check_eq "a runner whose exit nothing holds fails the run" "1" "$RC"
check "and is said as not read" "NOT READ: the suite runner: " "$OUT"
check_not "never as failed" "FAILED: the suite runner" "$OUT"
printf 'x\n' > "$REPO/direct-fails"; G add -A; G commit -q -m "the script fails, and the wait on its number gives 0"
lose_run direct zero
check_eq "a workflow's script that exited 1 and left no record of its exit fails the run, though the wait gave 0" "1" "$RC"
check "and is said as not read, the 0 not taken as its exit" "NOT READ: tools/ci-direct.sh: " "$OUT"
check_not "and the run is not said to have passed" "PASSED: " "$OUT"
verdict
check_eq "and no pass is recorded for it" "1" "$VRC"
G rm -q direct-fails; G commit -q -m "the script passes again, and the wait on its number gives 0"
lose_run direct zero
check_eq "a 0 from the wait alone passes no script, even one that passed" "1" "$RC"
check "and that one too is said as not read, needing only a rerun" "Run this again: a check whose exit could not be read needs no change, only another run." "$OUT"

echo "a push gate that lists nothing is a failure, never a pass over nothing"
mk nolist
: > "$REPO/scanner-list.txt"; G add -A; G commit -q -m "list nothing"
run
check_eq "an empty listing exits 1" "1" "$RC"
check "and says none was run" "did not list its whole repository suites" "$OUT"
printf 'SUITE tests/test-alpha.sh\n' > "$REPO/scanner-list.txt"; printf 'x\n' > "$REPO/list-refuses"; G add -A; G commit -q -m "refuse to list"
run
check_eq "a listing that refuses exits 1" "1" "$RC"
check "in the gate's own words" "the stand in refuses to list" "$OUT"
verdict
check_eq "and the verdict is a failure" "1" "$VRC"

echo "a folder with changes not committed is refused before anything runs"
mk dirty
printf 'more\n' >> "$REPO/notes.txt"
run
check_eq "the check exits 2" "2" "$RC"
check "naming the file" "has changes that are not committed (notes.txt)" "$OUT"
check_not "nothing started" "STARTED" "$OUT"

echo "a run still going says so, to the session and to the gate, and a second run starts nothing"
mk slow
export RUNNER_HOLD="$W/hold"; : > "$RUNNER_HOLD"
bash "$CHECK" --dir "$REPO" > "$W/slow.out" 2>&1 &
slow_pid=$!
hang_wait 'grep -q "STILL RUNNING: the whole repository suites.* 1 of 2 finished" "$W/slow.out" 2>/dev/null' || bad "the run never said it was still running with one suite finished: $(tail -n 3 "$W/slow.out" | sed '2,$s/^/  /')"
check "it said it started before it said it was still running" "STARTED: checking feat/x" "$(cat "$W/slow.out")"
check "the still running line carries how many have finished, read from the runner's progress lines" "1 of 2 finished" "$(cat "$W/slow.out")"
check_not "a suite that has finished is never counted as none" "0 of 2 finished" "$(grep 'STILL RUNNING' "$W/slow.out" | tail -n 1)"
verdict
check_eq "the verdict is that it is still running" "3" "$VRC"
check "with how long so far" "is still running," "$VOUT"
run
check_eq "a second run of the same head exits 3" "3" "$RC"
check "and starts nothing" "is already running" "$OUT"
rm -f "$RUNNER_HOLD"
wait "$slow_pid"; slow_rc=$?
check_eq "released, the first run passes" "0" "$slow_rc"
verdict
check_eq "and the verdict is a pass" "0" "$VRC"

check_not "a run in which nothing has failed says nothing of a failure" "First reading" "$(cat "$W/slow.out")"

echo "a suite that ends in an error is named as it happens, as a first reading and never as the verdict (claude-config#5892)"
mk early
printf '1\n' > "$REPO/tests/test-alpha.sh.fails"; G add -A; G commit -q -m "break alpha"
: > "$RUNNER_HOLD"
PR_OPENING_CHECK_BEAT_SECONDS=100000 bash "$CHECK" --dir "$REPO" > "$W/early.out" 2>&1 &
early_pid=$!
hang_wait 'grep -q "STILL RUNNING" "$W/early.out" 2>/dev/null || ! kill -0 "$early_pid" 2>/dev/null'
early_said="$(cat "$W/early.out")"
check "it is said while the rest still run, without waiting for the next beat" "1 of 2 finished. First reading, not the verdict: 1 ended in an error so far (test-alpha.sh), before any rerun." "$early_said"
check_not "that line is no verdict on the suite" "FAILED: tests/test-alpha.sh" "$early_said"
verdict
check_eq "and the gate still reads the check as running" "3" "$VRC"
check_eq "it is said once, not on every look" "1" "$(grep -c 'First reading' <<< "$early_said")"
rm -f "$RUNNER_HOLD"
wait "$early_pid"; early_rc=$?
check_eq "released, the run fails" "1" "$early_rc"
check "and the verdict names the suite as failed" "FAILED: tests/test-alpha.sh: " "$(cat "$W/early.out")"

echo "a first reading main clears does not hold the branch (claude-config#5892)"
mk earlymain
main_moves tests/test-alpha.sh.fails "1"
: > "$RUNNER_HOLD"; : > "$W/base-hold"
RUNNER_BASE_HOLD="$W/base-hold" bash "$CHECK" --dir "$REPO" > "$W/earlymain.out" 2>&1 &
early_pid=$!
hang_wait 'grep -q "First reading" "$W/earlymain.out" 2>/dev/null || ! kill -0 "$early_pid" 2>/dev/null'
rm -f "$RUNNER_HOLD"
hang_wait 'grep -q "on origin/main itself, 1 of 1 finished" "$W/earlymain.out" 2>/dev/null || ! kill -0 "$early_pid" 2>/dev/null'
on_main="$(grep 'on origin/main itself, 1 of 1 finished' "$W/earlymain.out")"
rm -f "$W/base-hold"
check "the run on main itself was seen with its suite finished" "1 of 1 finished" "$on_main"
check_not "and its failure there is not called a first reading of the branch" "First reading" "$on_main"
wait "$early_pid"; early_rc=$?
check "the failure is named as a first reading" "First reading, not the verdict: 1 ended in an error so far (test-alpha.sh)" "$(cat "$W/earlymain.out")"
check_eq "and the check still passes, because main fails it too" "0" "$early_rc"

echo "two runs of one head started together: one runs, and the other starts nothing"
mk twice
export REVIEW_HOLD="$W/review-hold"; : > "$REVIEW_HOLD"
bash "$CHECK" --dir "$REPO" > "$W/twice.out" 2>&1 &
twice_pid=$!
hang_wait '[ -d "$REVIEW_HOLD.taken" ]' || bad "the first run never asked the lessons review: $(tail -n 3 "$W/twice.out" | sed '2,$s/^/  /')"
run
check_eq "a second run, started before the first had begun its suites, exits 3" "3" "$RC"
check "and starts nothing" "is already running" "$OUT"
check_not "it runs no suite" "whole repository suites passed" "$OUT"
rm -f "$REVIEW_HOLD"
wait "$twice_pid"; twice_rc=$?
unset REVIEW_HOLD
check_eq "the first run passes" "0" "$twice_rc"

echo "a run waits for the lock another run holds on the head's record, and takes over only one whose holder has gone"
lock_dir="$(in_repo "$(G rev-parse HEAD)")"; lock_dir="${lock_dir%/*}"
printf 'next\n' >> "$REPO/notes.txt"; G commit -q -am "next"
if [ -n "$lock_dir" ]; then
  lock="$lock_dir/$(G rev-parse HEAD).lock"
  printf '%s\n' "$$" > "$lock"; aged "$lock" "0.007"
  OUT="$(PR_OPENING_CHECK_LOCK_SECONDS=2 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
  check_eq "with the lock held by a process still running, however long ago it took it, the run exits 2" "2" "$RC"
  check "saying another run holds it" "holds the lock on its record" "$OUT"
  check_not "and it ran nothing" "STARTED" "$OUT"
  check_eq "the lock is left as its holder made it" "$$" "$(cat "$lock" 2>/dev/null)"
  printf '99999999\n' > "$lock"
  OUT="$(PR_OPENING_CHECK_LOCK_SECONDS=5 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
  check_eq "a lock whose holder has gone is taken over, and the run passes" "0" "$RC"
  if [ ! -e "$lock" ]; then ok; else bad "the lock was still there after the run ended"; fi
else
  bad "the folder the head's record is kept in was not found under the state folder, so the lock was not tested"
fi

echo "each run of a head keeps its own output"
mk outputs
printf '2\n' > "$REPO/tests/test-beta.sh.fails"; G add -A; G commit -q -m "break beta"
run
out_1="$(printf '%s\n' "$OUT" | sed -n 's/.*What each said is in \(.*\)\. Fix each with.*/\1/p')"
run
out_2="$(printf '%s\n' "$OUT" | sed -n 's/.*What each said is in \(.*\)\. Fix each with.*/\1/p')"
if [ -n "$out_1" ] && [ -n "$out_2" ] && [ "$out_1" != "$out_2" ]; then ok; else bad "two runs of one head wrote their output to one file ('$out_1' and '$out_2')"; fi
check "the second run's output holds what the suite said" "FAIL: check 1 of test-beta.sh" "$(cat "$out_2" 2>/dev/null)"
check "and the first run's is still there" "FAIL: check 1 of test-beta.sh" "$(cat "$out_1" 2>/dev/null)"

echo "a run that reaches its deadline stops what it started and records no pass"
mk late
: > "$RUNNER_HOLD"
mkdir -p "$W/t-late" "$W/t-killed" "$W/t-killed2" "$W/t-next" "$W/t-signaled"
OUT="$(TMPDIR="$W/t-late" PR_OPENING_CHECK_DEADLINE_SECONDS=1 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it says it stopped at its bound, and what it was waiting on" "STOPPED after 1s, the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on the whole repository suites" "$OUT"
check "and that nothing counts as passed" "not one check is counted as passed" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
if pgrep -f "$W/t-late/" >/dev/null 2>&1; then bad "the runner the stopped check started was still running when the check returned"; else ok; fi

echo "a run stopped at its deadline names each part of a suite run in parts that had not finished (claude-config#5668)"
mk_split latesplit
widget_answers "answer a" "answer b"; G commit -q -am "the library answers b too"
mkdir -p "$W/t-latesplit"
OUT="$(TMPDIR="$W/t-latesplit" PR_OPENING_CHECK_DEADLINE_SECONDS=1 PR_OPENING_CHECK_SUITE_SECONDS=60 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it says it stopped at its bound while the suites ran" "STOPPED after 1s, the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on the whole repository suites" "$OUT"
check "and names the suite and each part that had not finished" "had finished; of tests/test-split.sh, run in 3 parts, these had not finished: part 1, part 2 (tests/test-split-part2.sh), part 3 (tests/test-split-part3.sh)). Everything it started was stopped" "$OUT"
if pgrep -f "$W/t-latesplit/" >/dev/null 2>&1; then bad "the runner the stopped check started was still running when the check returned"; else ok; fi

echo "a run killed outright reads as stopped without finishing, and the verdict stops what it left running"
mk killed
TMPDIR="$W/t-killed" bash "$CHECK" --dir "$REPO" > "$W/killed.out" 2>&1 &
killed_pid=$!
hang_wait 'grep -q "STILL RUNNING: the whole repository suites.* 1 of 2 finished" "$W/killed.out" 2>/dev/null' || bad "the run never said it was still running with one suite finished: $(tail -n 3 "$W/killed.out" | sed '2,$s/^/  /')"
kill -KILL "$killed_pid" 2>/dev/null; wait "$killed_pid" 2>/dev/null
if pgrep -f "$W/t-killed/" >/dev/null 2>&1; then ok; else bad "the killed run left no runner going, so nothing was there for the verdict to stop"; fi
verdict
check_eq "the verdict is stopped without finishing" "5" "$VRC"
check "and says to run it again" "stopped without finishing" "$VOUT"
if pgrep -f "$W/t-killed/" >/dev/null 2>&1; then bad "the runner the killed run left was still running after the verdict read its record"; else ok; fi
check_eq "and the clone it ran in is removed" "" "$(find "$W/t-killed" -mindepth 1 -maxdepth 1 2>/dev/null)"
killed_rec="$(in_repo "$(G rev-parse HEAD)")"
check_eq "the record no longer says the run is going" $'state\tstopped' "$(sed -n 1p "$killed_rec" 2>/dev/null)"
check_eq "nor names a process group for a later reader to look for again" "0" "$(grep -c $'^group\t' "$killed_rec" 2>/dev/null || true)"
verdict
check_eq "a later verdict still says it stopped without finishing" "5" "$VRC"
check "in the same words" "stopped without finishing" "$VOUT"

echo "and the next run of the branch stops what a killed run left, on whatever head that was"
mk killed2
: > "$W/hold2"
RUNNER_HOLD="$W/hold2" TMPDIR="$W/t-killed2" bash "$CHECK" --dir "$REPO" > "$W/killed2.out" 2>&1 &
killed_pid=$!
hang_wait 'grep -q "STILL RUNNING: the whole repository suites.* 1 of 2 finished" "$W/killed2.out" 2>/dev/null' || bad "the run never said it was still running with one suite finished: $(tail -n 3 "$W/killed2.out" | sed '2,$s/^/  /')"
kill -KILL "$killed_pid" 2>/dev/null; wait "$killed_pid" 2>/dev/null
if pgrep -f "$W/t-killed2/" >/dev/null 2>&1; then ok; else bad "the killed run left no runner going, so nothing was there for the next run to stop"; fi
killed2_head="$(G rev-parse HEAD)"
printf 'a fix\n' >> "$REPO/notes.txt"; G commit -q -am "a fix"
rm -f "$RUNNER_HOLD"
OUT="$(TMPDIR="$W/t-next" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the next run, of a new head, passes" "0" "$RC"
if pgrep -f "$W/t-killed2/" >/dev/null 2>&1; then bad "the runner the killed run left was still running after the next run of the branch"; else ok; fi
check_eq "and the clone the killed run left is removed" "" "$(find "$W/t-killed2" -mindepth 1 -maxdepth 1 2>/dev/null)"
check "it says what it stopped" "stopped what an earlier run of this repository left running" "$OUT"
rm -f "$W/hold2"
killed2_rec="$(in_repo "$killed2_head")"
check_eq "and the killed run's record no longer says it is going, so no later run looks for its groups" $'state\tstopped' "$(sed -n 1p "$killed2_rec" 2>/dev/null)"

echo "what a killed run left is stopped by the group its record names, and never group 0, group 1 or the reader's own"
mk groups
g_head="$(G rev-parse HEAD)"
g_key="$(bash -c '. "$1"; ar_repo_key "$2"' _ "$DIR/lib/ai-review-common.sh" "$REPO")"
cat > "$W/bin/kill-log" <<'EOS'
#!/usr/bin/env bash
if [ "$1" = "-0" ]; then
  if [ -n "${KILL_DENY:-}" ] && [ -f "$KILL_DENY" ] && grep -qxF -- "$2" "$KILL_DENY"; then
    echo "kill: ($2) - Operation not permitted" >&2; exit 1
  fi
  LC_ALL=C kill "$@"; exit $?
fi
printf '%s\n' "$*" >> "$KILL_LOG"
if [ "$1" = "-TERM" ] && [ -n "${KILL_FIRST_GOES:-}" ] && [ -f "$KILL_FIRST_GOES" ]; then
  first="$(cat "$KILL_FIRST_GOES")"; rm -f "$KILL_FIRST_GOES"
  kill -KILL "$first" 2>/dev/null
  t0=$SECONDS
  while kill -0 "$first" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
fi
for to in "$@"; do :; done
to="${to#-}"
if [ -n "${KILL_SEND_ONLY:-}" ] && [ -f "$KILL_SEND_ONLY" ] && grep -qxF -- "$to" "$KILL_SEND_ONLY"; then
  kill "$@" 2>/dev/null
fi
exit 0
EOS
chmod +x "$W/bin/kill-log"
export KILL_LOG="$W/kill.log"
began(){ local b; b="$(ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ')"; printf '%s' "${b# }"; }
left(){
  { printf 'state\trunning\nbranch\tfeat/x\nbase\tmain\t%s\nstarted\t%s\nended\t%s\npid\t99999999\tMon Jan  1 00:00:00 2001\n' "$(G rev-parse origin/main)" "$1" "$1"; cat; } \
    | bash -c '. "$1"; ar_opening_pass_record "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$g_key" "$g_head" \
    || bad "the fixture's record could not be written through the library's recorder"
}
g_verdict(){ : > "$KILL_LOG"; VOUT="$(PR_OPENING_CHECK_KILL="$W/bin/kill-log" PR_OPENING_CHECK_SLEEP=true bash "$CHECK" verdict --dir "$REPO" --sha "$g_head" 2>&1)"; VRC=$?; }
signaled(){ grep -c -x -E -- "-(TERM|KILL) -- -$1" "$KILL_LOG" 2>/dev/null || true; }
own_group="$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')"
if [ -n "$own_group" ]; then ok; else bad "ps did not say which process group this suite is in, so the row on the reader's own group was not measured"; fi
perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' /bin/sleep 300 &
ctl=$!
hang_wait '[ "$(ps -o pgid= -p "$ctl" 2>/dev/null | tr -d " ")" = "$ctl" ]' || bad "the fixture's process never became the first of a group of its own"
perl -e 'setpgrp(0, 0); if (fork()) { exit 0 } exec @ARGV or exit 127' /bin/sleep 300 &
orphan=$!
wait "$orphan" 2>/dev/null
hang_wait '! kill -0 "$orphan" 2>/dev/null && kill -0 -- "-$orphan" 2>/dev/null' || bad "the fixture's group never lost its first process while keeping a member"
printf 'group\t0\t%s\ngroup\t1\t%s\ngroup\t01\t%s\ngroup\t%s\t%s\ngroup\t%s\t%s\n' "$(began 0)" "$(began 1)" "$(began 1)" "$own_group" "$(began "$own_group")" "$ctl" "$(began "$ctl")" | left "$(date +%s)"
g_verdict
check_eq "the verdict is stopped without finishing" "5" "$VRC"
if [ "$(signaled "$ctl")" -ge 1 ]; then ok; else bad "the group the record named, its first process alive and begun when the record says, was not signaled: $(tr '\n' ';' < "$KILL_LOG")"; fi
check_eq "group 0 is never signaled" "0" "$(signaled 0)"
check_eq "nor group 1, which is every process the user may signal" "0" "$(signaled 1)"
check_eq "nor a group written any way but as its number" "0" "$(signaled 01)"
check_eq "nor the group the reader itself is in" "0" "$(signaled "$own_group")"
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(date +%s)"
g_verdict
if [ "$(signaled "$orphan")" -ge 1 ]; then ok; else bad "a group whose first process has gone was not signaled though the run that named it began a moment ago: $(tr '\n' ';' < "$KILL_LOG")"; fi
g_deadline="$(sed -n 's/^DEADLINE="\$(num_or "\${PR_OPENING_CHECK_DEADLINE_SECONDS:-}" \([0-9][0-9]*\))"$/\1/p' "$CHECK")"
if [ -n "$g_deadline" ]; then ok; else bad "the command's deadline could not be read from it, so the age below is a guess"; fi
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(( $(date +%s) - ${g_deadline:-1800} - 660 ))"
g_verdict
check_eq "a group with no first process is left alone once the run that named it is older than any run lasts" "0" "$(signaled "$orphan")"
check_eq "and the verdict is still stopped without finishing" "5" "$VRC"
printf 'lasts\t9000\ngroup\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(( $(date +%s) - 9000 ))"
g_verdict
if [ "$(signaled "$orphan")" -ge 1 ]; then ok; else bad "a group with no first process was not signaled though the run that named it said it may last that long (claude-config#5790): $(tr '\n' ';' < "$KILL_LOG")"; fi
printf 'lasts\t9000\ngroup\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(( $(date +%s) - 9660 ))"
g_verdict
check_eq "and is left alone once it is older than that run said it may last, and ten minutes" "0" "$(signaled "$orphan")"
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(( $(date +%s) + 86400 ))"
g_verdict
check_eq "nor is one signaled for a record stamped later than now" "0" "$(signaled "$orphan")"
printf '%s\n' "$orphan" > "$W/kill.deny"
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(date +%s)"
KILL_DENY="$W/kill.deny" g_verdict
check_eq "a group whose first process could not be looked at is not read as one with none" "0" "$(signaled "$orphan")"
check_eq "and the verdict is still stopped without finishing" "5" "$VRC"

echo "each group is looked at again just before it is killed, and one that changed since it was asked to end is left"
led_group(){
  ( perl -e 'setpgrp(0, 0); my $c = fork(); if (defined $c && $c == 0) { exec @ARGV or exit 127 } sleep 300' /bin/sleep 300 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$1" ) </dev/null >/dev/null 2>&1
}
killed_count(){ grep -c -x -- "-KILL -- -$1" "$KILL_LOG" 2>/dev/null || true; }
asked_count(){ grep -c -x -- "-TERM -- -$1" "$KILL_LOG" 2>/dev/null || true; }
first_goes(){ printf '%s\n' "$1" > "$W/first-goes"; }
led_group "$W/led-old.pid"; led_old="$(cat "$W/led-old.pid")"
led_group "$W/led-new.pid"; led_new="$(cat "$W/led-new.pid")"
hang_wait '[ "$(pgrep -g "$led_old" 2>/dev/null | grep -c .)" -ge 2 ] && [ "$(pgrep -g "$led_new" 2>/dev/null | grep -c .)" -ge 2 ]' || bad "the fixture's groups never held a first process and a member each"
printf 'group\t%s\t%s\n' "$led_old" "$(began "$led_old")" | left "$(( $(date +%s) - ${g_deadline:-1800} - 660 ))"
first_goes "$led_old"
KILL_FIRST_GOES="$W/first-goes" g_verdict
if [ "$(asked_count "$led_old")" -ge 1 ]; then ok; else bad "the group the record named, its first process alive and begun when the record says, was not asked to end: $(tr '\n' ';' < "$KILL_LOG")"; fi
if kill -0 "$led_old" 2>/dev/null; then bad "the fixture's first process was still there after the group was asked to end, so the row below measured nothing"; else ok; fi
if kill -0 -- "-$led_old" 2>/dev/null; then ok; else bad "the fixture's group kept no member once its first process went, so the row below measured nothing"; fi
if [ "$(killed_count "$led_old")" -ge 1 ]; then ok; else bad "a group that lost its first process when asked to end, named by a run older than any run lasts, was not killed though the member seen in it as it was asked is still in it: $(tr '\n' ';' < "$KILL_LOG")"; fi
printf 'group\t%s\t%s\n' "$led_new" "$(began "$led_new")" | left "$(date +%s)"
first_goes "$led_new"
KILL_FIRST_GOES="$W/first-goes" g_verdict
if [ "$(killed_count "$led_new")" -ge 1 ]; then ok; else bad "a group that lost its first process when asked to end, named by a run begun a moment ago, was not killed, so a member that does not end when asked lives on: $(tr '\n' ';' < "$KILL_LOG")"; fi
cat > "$W/bin/kill-look" <<'EOS'
#!/usr/bin/env bash
if [ "$1" = "-0" ] && [ "$#" -eq 2 ]; then
  if [ -n "${KILL_GONE:-}" ] && [ -f "$KILL_GONE" ] && grep -qxF -- "$2" "$KILL_GONE"; then
    echo "kill: ($2) - No such process" >&2; exit 1
  fi
  if [ -n "${KILL_THERE:-}" ] && [ -f "$KILL_THERE" ] && grep -qxF -- "$2" "$KILL_THERE"; then exit 0; fi
fi
if [ "$1" = "-TERM" ] && [ -n "${KILL_TURNS:-}" ] && [ -f "$KILL_TURNS" ]; then
  "$KILL_NEXT" "$@"
  go="$(sed -n 1p "$KILL_TURNS")"; member="$(sed -n 2p "$KILL_TURNS")"; rm -f "$KILL_TURNS"
  : > "$go"
  t0=$SECONDS
  while kill -0 "$member" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
  exit 0
fi
exec "$KILL_NEXT" "$@"
EOS
chmod +x "$W/bin/kill-look"
g_look(){ : > "$KILL_LOG"; VOUT="$(KILL_NEXT="$W/bin/kill-log" PR_OPENING_CHECK_KILL="$W/bin/kill-look" PR_OPENING_CHECK_SLEEP=true bash "$CHECK" verdict --dir "$REPO" --sha "$g_head" 2>&1)"; VRC=$?; }
turn_group(){
  ( perl -e 'setpgrp(0, 0); my ($go, $mine) = (shift, shift); my $c = fork();
      if (defined $c && $c == 0) {
        if (open(my $f, ">", $mine)) { print $f "$$\n"; close $f }
        my $t = time; select(undef, undef, undef, 0.05) until -e $go or time - $t > 300;
        exit 0 unless -e $go;
        my $n = fork(); if (defined $n && $n == 0) { exec @ARGV or exit 127 } exit 0 }
      sleep 300' "$2" "$3" /bin/sleep 300 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$1" ) </dev/null >/dev/null 2>&1
}
turn_group "$W/led-turn.pid" "$W/turn.go" "$W/turn.member"; led_turn="$(cat "$W/led-turn.pid")"
hang_wait '[ -s "$W/turn.member" ] && [ "$(pgrep -g "$led_turn" 2>/dev/null | grep -c .)" -ge 2 ]' || bad "the fixture's group never held a first process and a member that wrote its number"
turn_member="$(cat "$W/turn.member" 2>/dev/null)"
printf 'group\t%s\t%s\n' "$led_turn" "$(began "$led_turn")" | left "$(( $(date +%s) - ${g_deadline:-1800} - 660 ))"
first_goes "$led_turn"; printf '%s\n%s\n' "$W/turn.go" "$turn_member" > "$W/turns"
KILL_TURNS="$W/turns" KILL_FIRST_GOES="$W/first-goes" g_look
if [ "$(asked_count "$led_turn")" -ge 1 ]; then ok; else bad "the group the record named, its first process alive and begun when the record says, was not asked to end: $(tr '\n' ';' < "$KILL_LOG")"; fi
if kill -0 "$led_turn" 2>/dev/null || kill -0 "${turn_member:-0}" 2>/dev/null; then bad "the fixture's first process or its member was still there after the group was asked to end, so the row below measured nothing"; else ok; fi
if kill -0 -- "-$led_turn" 2>/dev/null; then ok; else bad "the fixture's group kept no process once its member was replaced, so the row below measured nothing"; fi
check_eq "a group none of whose processes was seen in it as it was asked to end, named by a run older than any run lasts, is not killed by its number" "0" "$(killed_count "$led_turn")"
kill -KILL -- "-$led_turn" 2>/dev/null

echo "group 0 and group 1 are refused by their numbers alone, whatever a look at their first process answers"
printf '0\n1\n%s\n' "$ctl" > "$W/kill.gone"; printf '1\n' > "$W/kill.there"
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$ctl" | left "$(date +%s)"
KILL_GONE="$W/kill.gone" g_look
if [ "$(signaled "$ctl")" -ge 1 ]; then ok; else bad "a group of a number a run records, its first process answered as gone and its run begun a moment ago, was not signaled, so the two rows below on the same answer measured nothing: $(tr '\n' ';' < "$KILL_LOG")"; fi
printf 'group\t0\tMon Jan  1 00:00:00 2001\n' | left "$(date +%s)"
KILL_GONE="$W/kill.gone" g_look
check_eq "the verdict read the record that names group 0" "5" "$VRC"
check_eq "group 0 is not signaled where its first process is answered as gone and its run began a moment ago" "0" "$(signaled 0)"
printf 'group\t1\tMon Jan  1 00:00:00 2001\n' | left "$(date +%s)"
KILL_GONE="$W/kill.gone" g_look
check_eq "the verdict read the record that names group 1" "5" "$VRC"
check_eq "nor group 1 on the same answer" "0" "$(signaled 1)"
one_began="$(began 1)"
if [ -n "$one_began" ]; then ok; else bad "ps did not say when process 1 began, so the row on group 1 with its first process there was not measured"; fi
printf 'group\t1\t%s\n' "$one_began" | left "$(date +%s)"
KILL_THERE="$W/kill.there" g_look
check_eq "the verdict read the record that names group 1 and when process 1 began" "5" "$VRC"
check_eq "nor group 1 where its first process is answered as running and began when the record says" "0" "$(signaled 1)"

kill -KILL -- "-$ctl" "-$orphan" "-$led_old" "-$led_new" 2>/dev/null
wait "$ctl" 2>/dev/null

echo "a run ended by a signal says so as its last line, stops what it started and records no pass"
mk signaled
: > "$RUNNER_HOLD"
TMPDIR="$W/t-signaled" bash "$CHECK" --dir "$REPO" > "$W/signaled.out" 2>&1 &
signaled_pid=$!
hang_wait 'pgrep -f "$W/t-signaled/" >/dev/null 2>&1' || bad "the run never started its runner: $(tail -n 3 "$W/signaled.out" | sed '2,$s/^/  /')"
kill -TERM "$signaled_pid" 2>/dev/null; wait "$signaled_pid" 2>/dev/null; signaled_rc=$?
check_eq "it exits as a run ended by that signal" "143" "$signaled_rc"
if pgrep -f "$W/t-signaled/" >/dev/null 2>&1; then bad "the runner the signaled check started was still running when the check ended"; else ok; fi
check "its last line says it was ended before it finished, and that nothing is recorded as passed" "STOPPED: this run was ended before it finished" "$(tail -n 1 "$W/signaled.out")"
verdict
check_eq "the verdict is a failure, never a pass and never still running" "1" "$VRC"
rm -f "$RUNNER_HOLD"; unset RUNNER_HOLD

echo "a run signals only a job of its own that is still running, never the number of one that has ended"
mk quiet
: > "$KILL_LOG"
OUT="$(PR_OPENING_CHECK_KILL="$W/bin/kill-log" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "a run whose jobs all ended passes" "0" "$RC"
if [ -s "$DIRECT_LOG.pids" ]; then ok; else bad "the workflow's script never wrote its process number, so no job of this run had a number to signal"; fi
check_eq "and signals nothing as it leaves: every job it started had ended and been collected" "" "$(tr '\n' ';' < "$KILL_LOG")"
mk ended
mkdir -p "$W/t-ended"
: > "$W/hold3"; : > "$W/ended-runner.pids"; : > "$KILL_LOG"
RUNNER_HOLD="$W/hold3" RUNNER_PID_LOG="$W/ended-runner.pids" KILL_SEND_ONLY="$W/ended-runner.pids" PR_OPENING_CHECK_KILL="$W/bin/kill-log" TMPDIR="$W/t-ended" \
  bash "$CHECK" --dir "$REPO" > "$W/ended.out" 2>&1 &
ended_pid=$!
hang_wait '[ -s "$W/ended-runner.pids" ] && [ -s "$DIRECT_LOG.pids" ] && ! kill -0 "$(sed -n 1p "$DIRECT_LOG.pids")" 2>/dev/null' \
  || bad "the run never had its runner going with the workflow's script ended: $(tail -n 3 "$W/ended.out" | sed '2,$s/^/  /')"
ended_script="$(sed -n 1p "$DIRECT_LOG.pids")"; ended_runner="$(sed -n 1p "$W/ended-runner.pids")"
kill -TERM "$ended_pid" 2>/dev/null; wait "$ended_pid" 2>/dev/null; ended_rc=$?
check_eq "ended by a signal while its runner is going, it exits as a run ended by that signal" "143" "$ended_rc"
if [ "$(grep -c -x -- "-TERM -- -$ended_runner" "$KILL_LOG" 2>/dev/null || true)" -ge 1 ]; then ok; else bad "the runner still going was not asked to end: $(tr '\n' ';' < "$KILL_LOG")"; fi
if pgrep -f "$W/t-ended/" >/dev/null 2>&1; then bad "the runner the signaled check started was still running when the check ended"; else ok; fi
check_eq "the script that had ended, not yet waited on, is signaled neither by its number nor as a group" "0" "$(grep -c -E -- "(^| -?)${ended_script:-none}\$" "$KILL_LOG" 2>/dev/null || true)"
rm -f "$W/hold3"

echo "what a job leaves running in its group when it ends is stopped from inside that group, never by the job's number"
mk leaves
cat > "$REPO/tools/ci-direct.sh" <<'EOS'
#!/usr/bin/env bash
ps -o pgid= -p "$$" | tr -d ' ' >> "$DIRECT_LOG.pids"
if [ -f leaves-deaf ]; then
  perl -e '$SIG{TERM} = "IGNORE"; sleep 300' </dev/null >/dev/null 2>&1 &
else
  /bin/sleep 300 </dev/null >/dev/null 2>&1 &
fi
printf '%s\n' "$!" >> "$DIRECT_LOG.left"
exit "$(cat leaves-exit 2>/dev/null || echo 0)"
EOS
cat > "$REPO/tests/test-alpha.sh" <<'EOS'
#!/usr/bin/env bash
/bin/sleep 300 </dev/null >/dev/null 2>&1 &
printf '%s\n' "$!" >> "$DIRECT_LOG.suite-left"
printf 'SUITE-RESULT passed=1 failed=0\n'
EOS
G commit -q -am "a script and a suite that each leave a process running"
export PR_OPENING_CHECK_LEFT_LOOK_SECONDS=0.02
left_gone(){
  left_pid="$(sed -n 1p "$1" 2>/dev/null)"
  if [ -n "$left_pid" ]; then ok; else bad "$2 never wrote the number of the process it left, so the row on it measured nothing"; return; fi
  if hang_wait '! kill -0 "$left_pid" 2>/dev/null'; then ok; else bad "the process $2 left running in its group was still running after it ended"; kill -KILL "$left_pid" 2>/dev/null; fi
}
: > "$DIRECT_LOG.left"; : > "$DIRECT_LOG.suite-left"; : > "$KILL_LOG"; rm -f "$W/kill-tree.report" "$W/kill-tree.report.ran"
OUT="$(RUNNER_KILL_TREE="$DIR/lib/kill-tree.sh" RUNNER_KILL_REPORT="$W/kill-tree.report" PR_OPENING_CHECK_KILL="$W/bin/kill-log" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "a run whose workflow script and suite each left a process running still passes" "0" "$RC"
left_gone "$DIRECT_LOG.left" "the workflow's script that exited 0"
if [ -s "$W/kill-tree.report.ran" ]; then ok; else bad "the runner's stand in never ran lib/kill-tree.sh on its way out, so the row below did not measure a runner that ends its own children"; fi
check_eq "the runner's own cleanup of its children on its way out finds no watcher among them to end" "" "$(tr '\n' ' ' < "$W/kill-tree.report" 2>/dev/null)"
left_gone "$DIRECT_LOG.suite-left" "a suite of a runner that ends its own children on its way out"
check_eq "and the run itself signaled nothing: every job it started had ended and been collected" "" "$(tr '\n' ';' < "$KILL_LOG")"
: > "$REPO/leaves-deaf"; G add leaves-deaf; G commit -q -m "what the script leaves does not end when asked"
: > "$DIRECT_LOG.left"; : > "$KILL_LOG"
OUT="$(PR_OPENING_CHECK_KILL="$W/bin/kill-log" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "a run whose workflow script left a process that does not end when asked still passes" "0" "$RC"
left_gone "$DIRECT_LOG.left" "the workflow's script, one that does not end when asked,"
check_eq "and again the run itself signaled nothing" "" "$(tr '\n' ';' < "$KILL_LOG")"
G rm -q leaves-deaf; printf '3\n' > "$REPO/leaves-exit"; G add leaves-exit; G commit -q -m "the script fails and leaves a process"
leaves_failed(){
  : > "$DIRECT_LOG.left"; : > "$DIRECT_LOG.pids"; : > "$KILL_LOG"; : > "$W/hold5"
  RUNNER_HOLD="$W/hold5" PR_OPENING_CHECK_KILL="$W/bin/kill-log" bash "$CHECK" --dir "$REPO" > "$W/leaves-failed.out" 2>&1 &
  leaves_failed_pid=$!
  hang_wait '[ -s "$DIRECT_LOG.left" ]' || bad "$1 never ran: $(tail -n 3 "$W/leaves-failed.out" | sed '2,$s/^/  /')"
  left_gone "$DIRECT_LOG.left" "$1"
  leaves_failed_script="$(sed -n 1p "$DIRECT_LOG.pids")"
  hang_wait '[ -z "$(pgrep -g "${leaves_failed_script:-0}" 2>/dev/null)" ]' || bad "the group of $1 still held a process after what it left had gone, so its watcher had not ended"
  rm -f "$W/hold5"
  wait "$leaves_failed_pid" 2>/dev/null; RC=$?; OUT="$(cat "$W/leaves-failed.out")"
}
leaves_failed "the workflow's script that failed"
check_eq "a workflow script that failed and left a process running fails the run" "1" "$RC"
check "by the exit the script itself gave, with what its watcher found and what came of asking it to end" "FAILED: tools/ci-direct.sh: exit 3: pr-opening-check: the job that ran as process $leaves_failed_script ended and left 1 other process of its group running. pr-opening-check: that group was asked to end, and nothing else of it is running now." "$OUT"
: > "$REPO/leaves-deaf"; G add leaves-deaf; G commit -q -m "the script fails and what it leaves does not end when asked"
leaves_failed "the workflow's script that failed, leaving a process that does not end when asked,"
check_eq "it fails the run as well" "1" "$RC"
check "and its watcher says the group was killed, and why" "FAILED: tools/ci-direct.sh: exit 3: pr-opening-check: the job that ran as process $leaves_failed_script ended and left 1 other process of its group running. pr-opening-check: that group was asked to end, and something of it was still running after that, so it is being killed." "$OUT"
G rm -q leaves-exit leaves-deaf; G commit -q -m "the script passes again"
mkdir -p "$W/t-leaves"
: > "$W/hold4"; : > "$W/leaves-runner.pids"; : > "$DIRECT_LOG.left"; : > "$DIRECT_LOG.pids"; : > "$KILL_LOG"
RUNNER_HOLD="$W/hold4" RUNNER_PID_LOG="$W/leaves-runner.pids" KILL_SEND_ONLY="$W/leaves-runner.pids" PR_OPENING_CHECK_KILL="$W/bin/kill-log" TMPDIR="$W/t-leaves" \
  bash "$CHECK" --dir "$REPO" > "$W/leaves.out" 2>&1 &
leaves_pid=$!
hang_wait '[ -s "$W/leaves-runner.pids" ] && [ -s "$DIRECT_LOG.left" ] && ! kill -0 "$(sed -n 1p "$DIRECT_LOG.pids")" 2>/dev/null' \
  || bad "the run never had its runner going with the workflow's script ended: $(tail -n 3 "$W/leaves.out" | sed '2,$s/^/  /')"
leaves_script="$(sed -n 1p "$DIRECT_LOG.pids")"
left_gone "$DIRECT_LOG.left" "the workflow's script that ended while the run went on"
if kill -0 "$leaves_pid" 2>/dev/null; then ok; else bad "the run had ended before what its script left was looked for, so the row above did not show it stopped while the run went on"; fi
kill -TERM "$leaves_pid" 2>/dev/null; wait "$leaves_pid" 2>/dev/null
check_eq "and the run, ended by a signal after that, signals the script that had ended neither by its number nor as a group" "0" "$(grep -c -E -- "(^| -?)${leaves_script:-none}\$" "$KILL_LOG" 2>/dev/null || true)"
if pgrep -f "$W/t-leaves/" >/dev/null 2>&1; then bad "the runner the signaled check started was still running when the check ended"; else ok; fi
rm -f "$W/hold4"
unset PR_OPENING_CHECK_LEFT_LOOK_SECONDS
unset KILL_LOG

echo "the lessons review's answer is the check's exit, and is kept out of the record"
mk findings
printf '1\n' > "$W/review-rc"; printf 'FINDING: engine/sync.py:3 swallows the error. PR_REVIEW_READ=abc123\n' > "$W/review-said"
run
check_eq "findings exit 1" "1" "$RC"
check "it says the review has findings" "FAILED: the lessons review of feat/x at" "$OUT"
check "and shows what the push gate says, the read key included" "PR_REVIEW_READ=abc123" "$OUT"
verdict
check_eq "the whole repository checks still read as passed: the gate asks the review itself" "0" "$VRC"
printf 'timed_out\n' > "$W/review-status"
run
check_eq "a review that did not finish as a review is not held here" "0" "$RC"
check "and is said" "did not finish as a review (it is recorded as timed_out)" "$OUT"
passed_line="$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check "its PASSED line says the lessons review did not finish, and that the merge gate asks for it again" "its whole repository checks passed. Its lessons review did not finish, so the merge gate asks for it again. The pass is recorded for" "$passed_line"
check_not "and no line of that run calls the review done" "its lessons review is done" "$OUT"
rm -f "$W/review-rc" "$W/review-said" "$W/review-status"
run
check_eq "the same head with a review that passed exits 0" "0" "$RC"
check "and only then is the review said to be done" "its whole repository checks passed and its lessons review is done. The pass is recorded for" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_not "with nothing said of a review that did not finish" "did not finish" "$OUT"

opening_result
