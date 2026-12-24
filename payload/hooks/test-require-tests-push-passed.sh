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

# --- claude-config#4555: a commit the gate passed on an earlier push is not judged again ---------
# A branch whose upstream is the default branch (as `git worktree add -b` leaves it) is read from
# where it left that branch on every push, so each push judged every earlier commit again. Now a
# pass is recorded for the commit the push ended at, by its tree and parents, and a later push of
# the same branch that still holds that commit is judged from it on.
PASSED_REC="$PUSH_GATE_LEDGER_DIR/passed-pushes.tsv"
PASSED_KEEP=1
PASS_4555='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}'
mk_tracking_branch() {   # $1 = repo  ->  branch feat, its upstream the default branch, one tested change
  (
    cd "$1" || exit 1
    def="$(git symbolic-ref --short HEAD)"
    git checkout -qb feat
    git branch -q --set-upstream-to="origin/$def"
  ) >/dev/null 2>&1
  seed_source_and_test "$1"
}
add_other_change() {   # $1 = repo  ->  a second commit, another source file and its test
  (
    cd "$1" || exit 1
    printf 'export function sub(a, b) { return a - b; }\n' > lib/other.js
    printf 'test("sub", () => { expect(sub(3,2)).toBe(1); });\n' > tests/other.test.js
    git add lib/other.js tests/other.test.js
    git commit -qm "add other"
  ) >/dev/null 2>&1
}
first_call() { cat "$1/call.1" 2>/dev/null; }
# The later push is judged on its own commit alone.
rm -f "$PASSED_REC"
JUDGE_LOG="$TMPROOT/judge-log-4555b"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_code 0 "#4555 the first push of the branch is judged and passed"
rec="$(cat "$PASSED_REC" 2>/dev/null)"
case "$rec" in '# '*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 the record of passed pushes does not open by saying what it holds: [${rec:0:80}]" ;; esac
case "$rec" in *$'\tfeat\t'*$'\tpass') pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a passed push left no line for its branch in $PASSED_REC" ;; esac
add_other_change "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_code 0 "#4555 the next push of the branch is judged and passed"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/other.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 the judge was not shown the new commit's change" ;; esac
case "$call" in *lib/calc.js*|*'add calc'*) fail=$((fail+1)); echo "FAIL: #4555 the judge was shown again the commit an earlier push of the branch passed" ;; *) pass=$((pass+1)) ;; esac
case "$(ledger_last 14)" in *'passed on an earlier push'*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 the record does not say the range started after a passed commit: [$(ledger_last 14)]" ;; esac
# The same head sent again is not judged at all.
JUDGE_LOG="$TMPROOT/judge-log-4555c"; mkdir -p "$JUDGE_LOG"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#4555 a head the gate passed, sent again, is allowed"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4555 a head already passed was judged again, in $n_calls calls"; fi
# A refusal of a later push says what was not judged again, and still names the change.
(
  cd "$W" || exit 1
  printf 'export function mul(a, b) { return a * b; }\n' > lib/third.js
  printf 'test("pads", () => { expect(pad(1)).toBe(1); });\n' > tests/third.test.js
  git add lib/third.js tests/third.test.js
  git commit -qm "add third"
) >/dev/null 2>&1
STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#4555 a later commit with no test is still refused"
want_stderr "the stand in reading the new field" "#4555 naming the change"
want_stderr "passed on an earlier push" "#4555 and saying which commits were not judged again"
# A rewritten commit is judged afresh: same branch, same subject, another tree.
JUDGE_LOG="$TMPROOT/judge-log-4555d"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
(
  cd "$W" || exit 1
  printf 'export function add(a, b) { return a - b; }\n' > lib/calc.js
  git add lib/calc.js
  git commit -q --amend -m "add calc"
) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/calc.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a rewritten commit was not judged afresh" ;; esac
# A pass is of the push's commits together: with the commit that carried the test dropped, the
# source commit before it is judged again, and refused at the floor.
rm -f "$PASSED_REC"
W="$(mk_repo)"
(
  cd "$W" || exit 1
  def="$(git symbolic-ref --short HEAD)"
  git checkout -qb feat
  git branch -q --set-upstream-to="origin/$def"
  mkdir -p lib tests
  printf 'export function add(a, b) { return a + b; }\n' > lib/calc.js
  git add lib/calc.js; git commit -qm "add calc"
  printf 'test("add", () => { expect(add(1,2)).toBe(3); });\n' > tests/calc.test.js
  git add tests/calc.test.js; git commit -qm "test calc"
) >/dev/null 2>&1
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_code 0 "#4555 a source commit and its test commit pass together"
git -C "$W" reset -q --hard HEAD~1 >/dev/null 2>&1
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_code 2 "#4555 with the test commit dropped, the source commit is judged again and refused"
want_stderr "adds or modifies no tests" "#4555 at the zero test floor"
# What is not a pass leaves no line: after an override the next push judges every commit.
JUDGE_LOG="$TMPROOT/judge-log-4555e"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
run_hook "$W" "SKIP_TEST_CHECK=1 git push"
want_code 0 "#4555 an override is allowed"
if [ -e "$PASSED_REC" ]; then fail=$((fail+1)); echo "FAIL: #4555 an override was recorded as a passed push"; else pass=$((pass+1)); fi
STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#4555 a refused push is refused"
if [ -e "$PASSED_REC" ]; then fail=$((fail+1)); echo "FAIL: #4555 a refused push was recorded as a passed push"; else pass=$((pass+1)); fi
add_other_change "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/calc.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a commit let through by an override was not judged on the next push" ;; esac
# A record that cannot be trusted means judge again: a line past its expiry, a line for another
# branch, a line whose range started somewhere this range does not reach, and a file that is not
# the record at all. Each starts from a real line a pass wrote, changed in one way.
passed_case() {   # $1 = what was changed  $2 = an awk program rewriting the line, or "" for none
  local log="$TMPROOT/judge-log-4555-$3" w tmp call
  mkdir -p "$log"; rm -f "$PASSED_REC"
  w="$(mk_repo)"; mk_tracking_branch "$w"
  STUB_CLAUDE_OUT="$PASS_4555" run_hook "$w" "git push"
  if [ -n "$2" ]; then
    tmp="$(mktemp)"; awk -F '\t' -v OFS='\t' -v head="$(git -C "$w" rev-parse HEAD)" "$2" "$PASSED_REC" > "$tmp"; cat "$tmp" > "$PASSED_REC"; rm -f "$tmp"
  fi
  [ "$3" = branch ] && git -C "$w" branch -q -m feat renamed >/dev/null 2>&1
  [ "$3" = garbage ] && printf 'not the record\n\x00\xff\n' > "$PASSED_REC"
  add_other_change "$w"
  STUB_CLAUDE_LOG="$log" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$w" "git push"
  call="$(first_call "$log")"
  case "$call" in *lib/calc.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 $1: the earlier commit was not judged again" ;; esac
  [ "$CODE" = 0 ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: #4555 $1: the push the judge passed was not allowed (exit $CODE)"; }
}
passed_case "a line past its expiry" '/^#/ { print; next } { $1 = $1 - 31 * 86400; print }' expired
passed_case "a line whose range started at a commit this range does not reach" '/^#/ { print; next } { $6 = head; print }' start
passed_case "a line for another branch" "" branch
passed_case "a file that is not the record" "" garbage
# A command that commits before it pushes is recorded by the commit it is about to make.
JUDGE_LOG="$TMPROOT/judge-log-4555f"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"
(
  cd "$W" || exit 1
  def="$(git symbolic-ref --short HEAD)"
  git checkout -qb feat
  git branch -q --set-upstream-to="origin/$def"
  mkdir -p lib tests
  printf 'export function add(a, b) { return a + b; }\n' > lib/calc.js
  printf 'test("add", () => { expect(add(1,2)).toBe(3); });\n' > tests/calc.test.js
) >/dev/null 2>&1
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git add lib/calc.js tests/calc.test.js && git commit -m 'add calc' && git push"
want_code 0 "#4555 a command that commits and pushes is judged and passed"
(
  cd "$W" || exit 1
  git add lib/calc.js tests/calc.test.js && git commit -qm 'add calc'
) >/dev/null 2>&1
add_other_change "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/other.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 after a commit and push command the judge was not shown the new commit" ;; esac
case "$call" in *lib/calc.js*) fail=$((fail+1)); echo "FAIL: #4555 the commit a commit and push command was passed for was judged again" ;; *) pass=$((pass+1)) ;; esac
# A record that cannot be written is said, and the push the judge passed is still allowed.
rm -f "$PASSED_REC"; mkdir -p "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_allowed_notice "#4555 a passed push whose record could not be written" "could not write its record of passed pushes"
rmdir "$PASSED_REC" 2>/dev/null
feat_tracking_default() {   # $1 = repo  ->  branch feat, its upstream the default branch
  (
    cd "$1" || exit 1
    def="$(git symbolic-ref --short HEAD)"
    git checkout -qb feat
    git branch -q --set-upstream-to="origin/$def"
  ) >/dev/null 2>&1
}
JUDGE_LOG="$TMPROOT/judge-log-4555g"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; feat_tracking_default "$W"; seed_late_source "$W" 80 90
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_code 0 "#5703 a push every part of whose code the judge passes is allowed"
rec="$(cat "$PASSED_REC" 2>/dev/null)"
case "$rec" in *$'\tfeat\t'*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #5703 a pass over code read in parts, all of it, was not written to the record of passed pushes" ;; esac
case "$(ledger_last 14)" in *'code read in '*' parts'*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #5703 the ledger does not say the code was read in parts: [$(ledger_last 14)]" ;; esac
add_other_change "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/stand-in.js*) fail=$((fail+1)); echo "FAIL: #5703 after a pass over code read in parts the next push judged that range again" ;; *) pass=$((pass+1)) ;; esac
case "$call" in *lib/other.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #5703 after a pass over code read in parts the next push was not shown its own new commit" ;; esac
# A recorded pass rests on the tests as they stood. A later commit that changes or removes lines of
# a test file is judged with the commits before it, as it was before there was a record: alone it
# is a push with no source, which the gate lets through without a judge.
JUDGE_LOG="$TMPROOT/judge-log-4555h"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
(
  cd "$W" || exit 1
  printf 'test("add", () => {});\n' > tests/calc.test.js
  git add tests/calc.test.js; git commit -qm "loosen the calc test"
) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#4555 a later commit that changes test lines is judged, and refused on the judge's word"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/calc.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a commit changing test lines was not judged with the source commit before it" ;; esac
want_stderr "changes or removes lines of a test" "#4555 the refusal says why the earlier pass was not relied on"
want_stderr "tests/calc.test.js" "#4555 naming the test file"
# The same for a later commit that deletes the test file: the source is left with no test at all.
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
(
  cd "$W" || exit 1
  git rm -q tests/calc.test.js; git commit -qm "drop the calc test"
) >/dev/null 2>&1
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
want_code 2 "#4555 a later commit that deletes the test file leaves the source refused as untested"
want_stderr "adds or modifies no tests" "#4555 at the zero test floor"
# And for a command that commits such a change before it pushes.
JUDGE_LOG="$TMPROOT/judge-log-4555i"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
printf 'test("add", () => {});\n' > "$W/tests/calc.test.js"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git add tests/calc.test.js && git commit -m 'loosen the calc test' && git push"
want_code 2 "#4555 a command committing a change to test lines is judged with the commits before it"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/calc.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a command committing a change to test lines was not judged with the source commit before it" ;; esac
# The control: a later commit that only ADDS lines to that test file still starts after the pass.
JUDGE_LOG="$TMPROOT/judge-log-4555j"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
(
  cd "$W" || exit 1
  printf 'export function sub(a, b) { return a - b; }\n' > lib/other.js
  printf 'test("sub", () => { expect(sub(3,2)).toBe(1); });\n' >> tests/calc.test.js
  git add lib/other.js tests/calc.test.js; git commit -qm "add other"
) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/other.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a commit adding test lines was not judged at all" ;; esac
case "$call" in *lib/calc.js*) fail=$((fail+1)); echo "FAIL: #4555 a commit that only adds test lines made the gate judge the passed commit again" ;; *) pass=$((pass+1)) ;; esac
# A test file whose name git quotes (it holds a quote mark) is still seen to lose lines.
JUDGE_LOG="$TMPROOT/judge-log-4555k"; mkdir -p "$JUDGE_LOG"
rm -f "$PASSED_REC"
W="$(mk_repo)"; mk_tracking_branch "$W"
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
(
  cd "$W" || exit 1
  printf 'export function sub(a, b) { return a - b; }\n' > lib/other.js
  printf 'test("sub", () => { expect(sub(3,2)).toBe(1); });\ntest("sub0", () => { expect(sub(0,0)).toBe(0); });\n' > 'tests/odd"name.test.js'
  git add lib/other.js 'tests/odd"name.test.js'; git commit -qm "add other"
) >/dev/null 2>&1
STUB_CLAUDE_OUT="$PASS_4555" run_hook "$W" "git push"
(
  cd "$W" || exit 1
  printf 'test("sub", () => {});\n' > 'tests/odd"name.test.js'
  git add 'tests/odd"name.test.js'; git commit -qm "loosen the odd test"
) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#4555 a later commit that changes lines of a test whose name git quotes is judged"
call="$(first_call "$JUDGE_LOG")"
case "$call" in *lib/other.js*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #4555 a commit changing a quoted name test was not judged with the source commit before it" ;; esac
PASSED_KEEP=0

require_tests_suite_result
