#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/require-tests-before-push.sh"
. "$DIR/lib/require-tests-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/require-tests-suite-harness.sh is missing, so there is no stand in reviewer, scratch repository or gate call to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

seed_big_tests() {
  local w="$1" kb="$2"
  (
    cd "$w" || exit 1
    mkdir -p lib tests
    printf 'export function windDown() { return 1; }\n' > lib/wind.js
    python3 -c 'import sys
kb = int(sys.argv[1])
for i in range(kb * 1024 // 64):
    print("test(\"case %05d\", () => { expect(pad(%05d)).toBe(%05d); });" % (i, i, i))
print("test(\"winds down\", () => { expect(windDown()).toBe(1); }); // WINDING_DOWN_MARKER")' "$kb" > tests/register.test.js
    git add lib/wind.js tests/register.test.js
    git commit -qm "wind down"
  ) >/dev/null 2>&1
}
JUDGE_IN="$TMPROOT/judge-stdin"

W="$(mk_repo)"; seed_big_tests "$W" 40; rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
  run_hook "$W" "git push"
want_code 0 "#723 a push with 40 KB of tests is judged"
if grep -q 'WINDING_DOWN_MARKER' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #723 a test past 30 KB of test changes never reached the reviewer"; fi
if grep -q 'TRUNCATED' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: #723 a push that fits was labelled truncated"
else pass=$((pass+1)); fi

JUDGE_LOG="$TMPROOT/judge-log-723"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_big_tests "$W" 90; rm -f "$JUDGE_IN"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the wind down change\"]}"}' \
  run_hook "$W" "git push"
cp "$JUDGE_LOG/call.1" "$JUDGE_IN" 2>/dev/null
want_code 2 "#723 a truncated push the reviewer calls untested is still refused"
want_stderr "could not judge" "#723 the refusal says the gate could not judge the push in full"
want_stderr "tests/register.test.js" "#723 and names the test file that was cut"
want_stderr "send the same push again" "#723 and says what to do"
case "$ERR" in
  *'have no test covering them'*) fail=$((fail+1)); echo "FAIL: #723 a truncated push was refused as missing tests: [$ERR]" ;;
  *) pass=$((pass+1)) ;;
esac
if grep -q 'every one of them shown whole' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: #723 the prompt claims every test change is shown whole over a cut"
else pass=$((pass+1)); fi
if grep -q 'TRUNCATED' "$JUDGE_IN" 2>/dev/null && grep -q 'tests/register.test.js' "$JUDGE_IN"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #723 the prompt does not say the test changes were cut, naming the file"; fi

W="$(mk_repo)"; seed_big_tests "$W" 90
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#723 a truncated push the reviewer passes is allowed"

JUDGE_LOG="$TMPROOT/judge-log-1998a"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#1998 a push whose covering test sits past the cut is judged and allowed"
if [ -f "$JUDGE_LOG/call.1" ] && ! grep -q 'NEW_FIELD_MARKER' "$JUDGE_LOG/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 the first call held the covering test, so this case never exercised the cut"; fi
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 the issue's push took $n_calls judge calls, expected 2 (the first and one more for the 34 KB of tests)"; fi
big=0
for f in "$JUDGE_LOG"/call.*; do [ -f "$f" ] && [ "$(wc -c < "$f")" -gt 70000 ] && big=1; done
if [ "$big" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 a judge call was sent more than 70,000 bytes"; fi
if grep -q -h 'case 00000' "$JUDGE_LOG"/call.* && grep -q -h 'NEW_FIELD_MARKER' "$JUDGE_LOG"/call.*; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 some of the test changes reached no judge call"; fi
if [ "$(ledger_last 4)" = pass ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 the record says $(ledger_last 4), expected pass"; fi
sent=0; for f in "$JUDGE_LOG"/call.*; do [ -f "$f" ] && sent=$((sent + $(wc -c < "$f"))); done
rec_bytes="$(ledger_last 12)"
if [ -n "$rec_bytes" ] && [ "$rec_bytes" -ge $((sent - 64)) ] 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 the record says $rec_bytes bytes were sent, the calls were sent $sent"; fi

JUDGE_LOG="$TMPROOT/judge-log-1998b"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#1998 a change no part of the tests covers is refused"
want_stderr "have no test covering them" "#1998 and refused as missing a test, every test change having been shown"
want_stderr "in [0-9]+ parts" "#1998 and the refusal says the tests were read in parts"
case "$ERR" in *'could not judge'*) fail=$((fail+1)); echo "FAIL: #1998 a fully read push was refused as could not judge" ;; *) pass=$((pass+1)) ;; esac
if [ "$(ledger_last 4)" = block ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 the record says $(ledger_last 4), expected block"; fi

JUDGE_LOG="$TMPROOT/judge-log-1998c"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" '{"result":"I could not tell"}' > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#1998 a later call with an unreadable answer still refuses"
want_stderr "could not judge" "#1998 as could not judge"
want_stderr "not readable|could not be read" "#1998 naming why the later call failed"
want_stderr "tests/stand-in.test.js" "#1998 and naming the test file not judged"

printf '%s\t\n' "$LATER_CALL" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#1998 a later call that returns nothing still refuses"
want_stderr "returned nothing" "#1998 naming that the later call returned nothing"
if [ "$(ledger_last 4)" = cantjudge ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 the record says $(ledger_last 4), expected cantjudge"; fi

JUDGE_LOG="$TMPROOT/judge-log-1998d"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 260
REQUIRE_TESTS_MAX_PARTS=3 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#1998 tests past what the cap of readings can show are refused"
want_stderr "could not judge" "#1998 as could not judge"
want_stderr "tests/register.test.js" "#1998 naming the test file not shown in full"
want_stderr "at most 4 " "#1998 naming the cap it stopped at"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 4 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 260 KB of tests under a cap of 3 parts took $n_calls judge calls, expected 4"; fi
JUDGE_LOG="$TMPROOT/judge-log-2153cap"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_big_tests "$W" 260
REQUIRE_TESTS_MAX_PARTS=9999 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 260 KB of tests no part covers is refused"
want_stderr "have no test covering them" "#2153 a setting above the cap reads every part, then refuses as missing a test"

JUDGE_LOG="$TMPROOT/judge-log-2153big"; mkdir -p "$JUDGE_LOG"
MEET="$TMPROOT/meet-2153"; mkdir -p "$MEET"
printf 'WINDING_DOWN_MARKER\t%s\n%s\t%s\n' "$COVERED_ONE" "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
STUB_CLAUDE_MEET="$MEET" STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#2153 a 400 KB batch whose covering test is in its last part is read whole and allowed"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" -gt 4 ] 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 400 KB of tests took $n_calls judge calls, expected more than the old cap of 4 (each part under 60 KB)"; fi
if grep -q -h 'case 00000' "$JUDGE_LOG"/call.* && grep -q -h 'case 06399' "$JUDGE_LOG"/call.* \
   && grep -q -h 'WINDING_DOWN_MARKER' "$JUDGE_LOG"/call.*; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 some of the 400 KB of test changes reached no judge call"; fi
if [ -f "$JUDGE_LOG/call.1" ] && ! grep -q 'WINDING_DOWN_MARKER' "$JUDGE_LOG/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 the first call held the covering test, so this case never exercised the later parts"; fi
if [ -e "$MEET/met" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 no two readings of the rest ran at once, so 16 readings cannot fit the deadline"; fi
big=0
for f in "$JUDGE_LOG"/call.*; do [ -f "$f" ] && [ "$(wc -c < "$f")" -gt 70000 ] && big=1; done
if [ "$big" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2153 a judge call was sent more than 70,000 bytes"; fi
if [ "$(ledger_last 4)" = pass ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2153 the record says $(ledger_last 4), expected pass"; fi
JUDGE_LOG="$TMPROOT/judge-log-2153none"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 a 400 KB batch no part covers is still refused"
want_stderr "have no test covering them" "#2153 as missing a test, every part having been read"
printf '%s\t%s\n' "$LATER_CALL" '{"result":"I could not tell"}' > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 readings at once that fail still refuse"
want_stderr "could not judge" "#2153 as could not judge"
want_stderr "tests/register.test.js" "#2153 naming the test file not judged"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
cp "$STUB_DIR/claude" "$STUB_DIR/claude.keep"
STUB_CLAUDE_VANISH=1 STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
cp "$STUB_DIR/claude.keep" "$STUB_DIR/claude"; chmod +x "$STUB_DIR/claude"
want_code 2 "#2153 readings that fail before launch still refuse"
case "$ERR" in *'asked 2 times'*|*'asked 3 times'*) fail=$((fail+1)); echo "FAIL: #3327 a reading with no claude to run was asked again" ;; *) pass=$((pass+1)) ;; esac
want_stderr "once that reason is cleared" "#3327 a reading that could not start gets its own advice"
rec_start="$(ledger_last 13)"
case "$rec_start" in
  ''|*[!0-9]*) fail=$((fail+1)); echo "FAIL: #2153 the record's start is '$rec_start', expected epoch seconds" ;;
  *) if [ "$rec_start" -gt 1000000000 ]; then pass=$((pass+1))
     else fail=$((fail+1)); echo "FAIL: #2153 a reading that never launched shifted the record's start to $rec_start (its byte count)"; fi ;;
esac

mk_branch_with_earlier_test() {
  (
    cd "$1" || exit 1
    git checkout -qb feat
    mkdir -p tests lib
    printf 'test("adds", () => { expect(add(1,2)).toBe(3); }); // EARLIER_TEST_MARKER\n' > tests/calc.test.js
    git add tests/calc.test.js
    git commit -qm "Add failing calc case"
    git push -qu origin feat
    printf 'export function add(a, b) { return a + b; }\n' > lib/calc.js
    git add lib/calc.js
    git commit -qm "add calc"
  ) >/dev/null 2>&1
}
JUDGE_LOG="$TMPROOT/judge-log-2153branch"; mkdir -p "$JUDGE_LOG"
printf 'EARLIER_TEST_MARKER\t%s\n' '{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' > "$RULES"
W="$(mk_repo)"; mk_branch_with_earlier_test "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#2153 a push whose test went up in an earlier push of the branch is judged and allowed"
if grep -q 'EARLIER_TEST_MARKER' "$JUDGE_LOG/call.1" 2>/dev/null && grep -q 'tests/calc.test.js' "$JUDGE_LOG/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 the judge was not shown the test the branch pushed earlier"; fi
if grep -q 'ALREADY ON THIS BRANCH' "$JUDGE_LOG/call.1" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 the judge was not told which tests were pushed earlier on the branch"; fi
src_section="$(awk '/^SOURCE FILES CHANGED IN THIS PUSH/,/^FAILURE HANDLING/' "$JUDGE_LOG/call.1" 2>/dev/null)"
case "$src_section" in *'lib/calc.js'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #2153 the pushed source was not listed as the push's source" ;; esac

JUDGE_LOG="$TMPROOT/judge-log-2153none2"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p tests lib
  printf 'test("old", () => { expect(1).toBe(1); });\n' > tests/old.test.js
  git add tests/old.test.js; git commit -qm "an old test on main"; git push -q origin HEAD
  git checkout -qb feat
  printf 'export const a = 1;\n' > lib/a.js
  git add lib/a.js; git commit -qm "a"; git push -qu origin feat
  printf 'export const b = 2;\n' > lib/b.js
  git add lib/b.js; git commit -qm "b"
) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 2 "#2153 a code only push on a branch with no test anywhere is still refused"
want_stderr "adds or modifies no tests" "#2153 at the zero test floor"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2153 a branch with no test reached the judge, so the floor no longer holds"; fi

W="$(mk_repo)"; mk_branch_with_earlier_test "$W"
( cd "$W" && git update-ref -d refs/remotes/origin/master && git update-ref -d refs/remotes/origin/main ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 2 "#2153 with no default branch known the push is judged as before and refused"
want_stderr "adds or modifies no tests" "#2153 at the zero test floor, as before"
want_stderr "earlier on this branch" "#2153 saying the branch's earlier tests could not be counted"

mk_branch_with_big_earlier_tests() {
  (
    cd "$1" || exit 1
    git checkout -qb feat
  ) >/dev/null 2>&1
  seed_big_tests "$1" 120
  (
    cd "$1" || exit 1
    git push -qu origin feat
    printf 'export const later = 1;\n' > lib/later.js
    git add lib/later.js; git commit -qm "later code"
  ) >/dev/null 2>&1
}
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; mk_branch_with_big_earlier_tests "$W"
REQUIRE_TESTS_MAX_PARTS=1 STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 earlier branch tests too many to read are refused, not allowed"
want_stderr "could not judge" "#2153 as could not judge"
want_stderr "at most 2 " "#2153 the gate stopped at its cap on readings, so this case is about size"
want_stderr "pushed earlier are read with every push" "#2153 saying a smaller push does not shrink the earlier tests"
want_stderr "split the branch" "#2153 and that the branch is what to split"
printf '%s\t%s\n' "$LATER_CALL" '{"result":"I could not tell"}' > "$RULES"
W="$(mk_repo)"; mk_branch_with_big_earlier_tests "$W"
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#3333 earlier branch tests whose readings never answer are still refused"
want_stderr "could not judge" "#3333 as could not judge"
want_stderr "asked 3 times" "#3333 for the reviewer never answering readably, so this case is not about size"
want_stderr "same push again" "#3333 with the advice to send the same push again"
case "$ERR" in *'split the branch'*|*'pushed earlier are read with every push'*) fail=$((fail+1)); echo "FAIL: #3333 a refusal for an unreadable reading still says to split the branch" ;; *) pass=$((pass+1)) ;; esac
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; mk_branch_with_big_earlier_tests "$W"
cp "$STUB_DIR/claude" "$STUB_DIR/claude.keep"
STUB_CLAUDE_VANISH=1 STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
cp "$STUB_DIR/claude.keep" "$STUB_DIR/claude"; chmod +x "$STUB_DIR/claude"
want_code 2 "#3333 earlier branch tests whose reading could not start are still refused"
want_stderr "once that reason is cleared" "#3333 for a reading that failed, so this case is not about size"
case "$ERR" in *'split the branch'*|*'pushed earlier are read with every push'*) fail=$((fail+1)); echo "FAIL: #3333 a refusal for a reading that could not start still says to split the branch" ;; *) pass=$((pass+1)) ;; esac

JUDGE_LOG="$TMPROOT/judge-log-1998e"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_DEADLINE_SECONDS=25 STUB_CLAUDE_SLEEP=6 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
n_calls="$(calls_in "$JUDGE_LOG")"
case "$ERR" in *"before its first reading"*) first_refused=1 ;; *) first_refused=0 ;; esac
if [ "$n_calls" = 0 ] && [ "$first_refused" = 1 ]; then
  echo "SUITE-PART-UNMEASURED #1998 later call deadline: reading the push took past 5 s, so the first call was refused instead"
else
  want_code 2 "#1998 no time left for a later call refuses"
  want_stderr "could not judge" "#1998 as could not judge"
  want_stderr "ran out of time" "#1998 saying it ran out of time"
  if [ "$n_calls" = 1 ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #1998 with no time left the gate made $n_calls calls, expected 1"; fi
fi

require_tests_suite_result
