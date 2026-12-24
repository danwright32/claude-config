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

# --- claude-config#723: the reviewer sees every test change, or is told it does not ---------
# The test changes used to be cut to half the 60 KB budget and then labelled as shown "in full".
# On 2026-10-05 the #714 push's winding down tests sat in tests/register.test.tsx past the cut, the
# reviewer called that change untested, and the push was refused for a test it carried.
seed_big_tests() {   # $1 = repo  $2 = KB of test diff  ->  a source change plus tests, the last line a marker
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

# 40 KB of tests and a small source change fit the budget together: the tests are given what
# they need first, so the test at the end is in front of the reviewer, and the label is true.
W="$(mk_repo)"; seed_big_tests "$W" 40; rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
  run_hook "$W" "git push"
want_code 0 "#723 a push with 40 KB of tests is judged"
if grep -q 'WINDING_DOWN_MARKER' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #723 a test past 30 KB of test changes never reached the reviewer"; fi
if grep -q 'TRUNCATED' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: #723 a push that fits was labelled truncated"
else pass=$((pass+1)); fi

# Tests larger than the whole budget: the prompt says they are cut and names the file, never
# "in full", and a "no test" verdict is refused as COULD NOT JUDGE, naming the file, rather than
# as a finding that tests are missing. It still refuses: a gate that cannot read the push does not
# wave it through (L42); the remedy it names is the same push sent again (#3327). Since #1998 the rest of the test
# changes go to further calls, and this stub answers every call with a verdict, never the list of
# covered changes those calls ask for, so the push is still refused as could not judge; the first
# call's input is the prompt asserted on.
JUDGE_LOG="$TMPROOT/judge-log-723"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_big_tests "$W" 90; rm -f "$JUDGE_IN"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the wind down change\"]}"}' \
  run_hook "$W" "git push"
cp "$JUDGE_LOG/call.1" "$JUDGE_IN" 2>/dev/null
want_code 2 "#723 a truncated push the reviewer calls untested is still refused"
want_stderr "could not judge" "#723 the refusal says the gate could not judge the push in full"
want_stderr "tests/register.test.js" "#723 and names the test file that was cut"
# Its readings answer without the list asked for, so the remedy since #3327 is the same push sent
# again (the old advice, a smaller push, read the same branch and did nothing).
want_stderr "send the same push again" "#723 and says what to do"
case "$ERR" in
  *'have no test covering them'*) fail=$((fail+1)); echo "FAIL: #723 a truncated push was refused as missing tests: [$ERR]" ;;
  *) pass=$((pass+1)) ;;
esac
if grep -q 'in full' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: #723 the prompt claims test changes in full over a cut"
else pass=$((pass+1)); fi
if grep -q 'TRUNCATED' "$JUDGE_IN" 2>/dev/null && grep -q 'tests/register.test.js' "$JUDGE_IN"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #723 the prompt does not say the test changes were cut, naming the file"; fi

# And a truncated push the reviewer PASSES is allowed: the cut only ever withholds a refusal's
# accusation, never adds one.
W="$(mk_repo)"; seed_big_tests "$W" 90
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#723 a truncated push the reviewer passes is allowed"

# --- claude-config#1998: test changes past the cut are judged, not refused unseen -----------
# On 2026-10-31 a push carrying 34,407 bytes of test changes beside a large code change was refused:
# the reviewer was shown the first 30,000 bytes of the tests, called a change untested whose test
# sat past the cut, and the push got through only one commit at a time. Now the test changes the
# first call could not show go to further calls, each shown the changes still called untested, the
# code, and the next part of the tests, so a refusal rests only on tests a reviewer was shown.
#
# The judge stubbed here answers by what it is SHOWN: it calls the change covered only when its
# input holds the covering test (the marker), and untested otherwise.

# The issue's push: refused before #1998, judged after.
JUDGE_LOG="$TMPROOT/judge-log-1998a"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#1998 a push whose covering test sits past the cut is judged and allowed"
# The control: the first call really was cut short of the covering test, so the pass above came
# from a later call that was shown it, not from a first call that could see everything.
if [ -f "$JUDGE_LOG/call.1" ] && ! grep -q 'NEW_FIELD_MARKER' "$JUDGE_LOG/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 the first call held the covering test, so this case never exercised the cut"; fi
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 the issue's push took $n_calls judge calls, expected 2 (the first and one more for the 34 KB of tests)"; fi
# Every call stays inside the one call budget: 60,000 bytes of diff and the lists around it.
big=0
for f in "$JUDGE_LOG"/call.*; do [ -f "$f" ] && [ "$(wc -c < "$f")" -gt 70000 ] && big=1; done
if [ "$big" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 a judge call was sent more than 70,000 bytes"; fi
# Every test line was in front of some call: the first case and the last.
if grep -q -h 'case 00000' "$JUDGE_LOG"/call.* && grep -q -h 'NEW_FIELD_MARKER' "$JUDGE_LOG"/call.*; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 some of the test changes reached no judge call"; fi
if [ "$(ledger_last 4)" = pass ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 the record says $(ledger_last 4), expected pass"; fi
# The record carries what every call was sent, not only the last one.
sent=0; for f in "$JUDGE_LOG"/call.*; do [ -f "$f" ] && sent=$((sent + $(wc -c < "$f"))); done
rec_bytes="$(ledger_last 12)"
if [ -n "$rec_bytes" ] && [ "$rec_bytes" -ge $((sent - 64)) ] 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #1998 the record says $rec_bytes bytes were sent, the calls were sent $sent"; fi

# No part of the tests covers the change: an ordinary refusal for a missing test, which the gate
# can now say because every test change was shown, and it says the tests were read in parts.
JUDGE_LOG="$TMPROOT/judge-log-1998b"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#1998 a change no part of the tests covers is refused"
want_stderr "have no test covering them" "#1998 and refused as missing a test, every test change having been shown"
want_stderr "in [0-9]+ parts" "#1998 and the refusal says the tests were read in parts"
case "$ERR" in *'could not judge'*) fail=$((fail+1)); echo "FAIL: #1998 a fully read push was refused as could not judge" ;; *) pass=$((pass+1)) ;; esac
if [ "$(ledger_last 4)" = block ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1998 the record says $(ledger_last 4), expected block"; fi

# A later call whose answer cannot be read, or that returns nothing: still refused as could not
# judge, never allowed. Before #1998 this push was refused at the first call, so letting it through
# now would loosen the gate (it fails closed here, where the first call fails open).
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

# The cost stays bounded: past the gate's cap on readings, what is left is refused as could not
# judge, naming the file, never judged on what was unseen. The cap is 40 parts (#2153), lowered to
# 3 here through the setting that may only lower it, so the case stays the size it was.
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
# The setting can only lower the cap: a value above it, or one that is not a number, leaves 40.
JUDGE_LOG="$TMPROOT/judge-log-2153cap"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_big_tests "$W" 260
REQUIRE_TESTS_MAX_PARTS=9999 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 260 KB of tests no part covers is refused"
want_stderr "have no test covering them" "#2153 a setting above the cap reads every part, then refuses as missing a test"

# --- claude-config#2153: a large push is read whole, however many parts it needs ----------------
# On 2026-11-03 batch/8's test changes came to 436 KB, needing 16 readings where the gate stopped at
# 4, and it called four tested issues untested. Now the rest of the tests is read in as many parts
# as it takes, up to 40, several at once so they fit the deadline: real judge calls took a median
# of 9 and at most 58 seconds over the 1,836 judged rows in the gate's record on 2026-11-03, so 16
# one after another would not fit the 110 seconds the gate allows itself.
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
# The same batch with no part covering the change: every part read, then refused as missing a test.
JUDGE_LOG="$TMPROOT/judge-log-2153none"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 a 400 KB batch no part covers is still refused"
want_stderr "have no test covering them" "#2153 as missing a test, every part having been read"
# A reading in a wave that fails, with the change in no part that answered: could not judge, never
# allowed, naming the file.
printf '%s\t%s\n' "$LATER_CALL" '{"result":"I could not tell"}' > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2153 readings at once that fail still refuse"
want_stderr "could not judge" "#2153 as could not judge"
want_stderr "tests/register.test.js" "#2153 naming the test file not judged"
# A reading that fails BEFORE it launches leaves its start and end empty. The record of the run must
# not take the reading's byte count for a start time (the fields were once split on a tab, which
# collapses empty ones).
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; seed_big_tests "$W" 400
cp "$STUB_DIR/claude" "$STUB_DIR/claude.keep"
STUB_CLAUDE_VANISH=1 STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
cp "$STUB_DIR/claude.keep" "$STUB_DIR/claude"; chmod +x "$STUB_DIR/claude"
want_code 2 "#2153 readings that fail before launch still refuse"
# A reading that could not start is not asked again (#3327): it would only fail the same way.
case "$ERR" in *'asked 2 times'*|*'asked 3 times'*) fail=$((fail+1)); echo "FAIL: #3327 a reading with no claude to run was asked again" ;; *) pass=$((pass+1)) ;; esac
want_stderr "once that reason is cleared" "#3327 a reading that could not start gets its own advice"
rec_start="$(ledger_last 13)"
case "$rec_start" in
  ''|*[!0-9]*) fail=$((fail+1)); echo "FAIL: #2153 the record's start is '$rec_start', expected epoch seconds" ;;
  *) if [ "$rec_start" -gt 1000000000 ]; then pass=$((pass+1))
     else fail=$((fail+1)); echo "FAIL: #2153 a reading that never launched shifted the record's start to $rec_start (its byte count)"; fi ;;
esac

# --- claude-config#2153: a push is judged against the tests its whole branch adds -----------------
# On 2026-11-03 a work branch pushed its failing database tests first, then the migration and code
# in two later pushes, and the gate refused those as untested: it read only the pushed commits. Now
# the tests the branch changed since it left the default branch (their merge base) count too. The
# source judged is still only what the push carries.
mk_branch_with_earlier_test() {   # $1 = repo  ->  branch feat, its test already on the remote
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
# The source judged is the push's own: the earlier commit's test file is not listed as pushed source.
src_section="$(awk '/^SOURCE FILES CHANGED IN THIS PUSH/,/^FAILURE HANDLING/' "$JUDGE_LOG/call.1" 2>/dev/null)"
case "$src_section" in *'lib/calc.js'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #2153 the pushed source was not listed as the push's source" ;; esac

# A code only push on a branch with no test anywhere on it is still refused at the floor, without a
# judge call, even when the default branch had tests before the branch left it: those are not the
# branch's.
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

# The branch's base cannot be worked out (no default branch known for origin): judged as before, on
# the push's own tests alone, so the push is refused, and the refusal says why the branch's earlier
# tests were not counted.
W="$(mk_repo)"; mk_branch_with_earlier_test "$W"
( cd "$W" && git update-ref -d refs/remotes/origin/master && git update-ref -d refs/remotes/origin/main ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 2 "#2153 with no default branch known the push is judged as before and refused"
want_stderr "adds or modifies no tests" "#2153 at the zero test floor, as before"
want_stderr "earlier on this branch" "#2153 saying the branch's earlier tests could not be counted"

# Tests the branch pushed earlier that are more than the gate reads for one push are refused as
# could not judge, never allowed, and the refusal says a smaller push does not shrink them, since
# they are read with every push of the branch. The cap is lowered to 1 part here, as above.
mk_branch_with_big_earlier_tests() {   # $1 = repo  ->  branch feat, 120 KB of tests on the remote, code not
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
# The same branch stopped for a reason that is not its size (#3333): its readings never answer
# readably. It is refused as before, and is not told to split the branch, which would not help;
# the remedy is the same push sent again.
printf '%s\t%s\n' "$LATER_CALL" '{"result":"I could not tell"}' > "$RULES"
W="$(mk_repo)"; mk_branch_with_big_earlier_tests "$W"
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#3333 earlier branch tests whose readings never answer are still refused"
want_stderr "could not judge" "#3333 as could not judge"
want_stderr "asked 3 times" "#3333 for the reviewer never answering readably, so this case is not about size"
want_stderr "same push again" "#3333 with the advice to send the same push again"
case "$ERR" in *'split the branch'*|*'pushed earlier are read with every push'*) fail=$((fail+1)); echo "FAIL: #3333 a refusal for an unreadable reading still says to split the branch" ;; *) pass=$((pass+1)) ;; esac
# A reading that could not start (no claude to run) is the same: refused, with no advice to split.
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
W="$(mk_repo)"; mk_branch_with_big_earlier_tests "$W"
cp "$STUB_DIR/claude" "$STUB_DIR/claude.keep"
STUB_CLAUDE_VANISH=1 STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
cp "$STUB_DIR/claude.keep" "$STUB_DIR/claude"; chmod +x "$STUB_DIR/claude"
want_code 2 "#3333 earlier branch tests whose reading could not start are still refused"
want_stderr "once that reason is cleared" "#3333 for a reading that failed, so this case is not about size"
case "$ERR" in *'split the branch'*|*'pushed earlier are read with every push'*) fail=$((fail+1)); echo "FAIL: #3333 a refusal for a reading that could not start still says to split the branch" ;; *) pass=$((pass+1)) ;; esac

# Out of time: the hook must finish inside the 120 seconds its registration sets (a setting, not
# measured), so a later call is not started without time for it, and the push is refused saying so.
# Since #2249 the first call keeps to the deadline too, so the deadline here (25) leaves the first
# call its 20 seconds, and the stand in judge taking 6 seconds leaves the later call short of them.
# A machine slow enough to spend 5 seconds reading the push refuses before the first call instead,
# which measures nothing about the later one, so that case is reported unmeasured (L411).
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
