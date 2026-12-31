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

echo "a head that holds its base and passes every check is recorded as passed"
mk pass
verdict
check_eq "before any run, the verdict is that none has run" "4" "$VRC"
check "naming the command to run" "lib/pr-opening-check.sh --dir" "$VOUT"
run
check_eq "the check exits 0" "0" "$RC"
check "it says it started, naming the branch and what runs" "STARTED: checking feat/x at" "$OUT"
check "it runs the suite the gate lists and the one it runs only when a suite changes" "All 2 whole repository suites passed" "$OUT"
check "it says the pass and what it is for" "PASSED: feat/x at" "$OUT"
check "and that origin does not have the head yet" "push it first" "$OUT"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
passed_head="$(G rev-parse HEAD)"
VOUT="$(bash "$CHECK" verdict --dir "$REPO" --sha "${passed_head:0:10}" 2>&1)"; VRC=$?
check_eq "a shortened id of that head is read as the same commit, never as one no check ran on" "0" "$VRC"
VOUT="$(bash "$CHECK" verdict --dir "$REPO" --sha "0123456789abcdef0123456789abcdef01234567" 2>&1)"; VRC=$?
check_eq "an id that names no commit of the repository is a record not read" "2" "$VRC"
check "said as that, never as a commit no check has run on" "names no commit" "$VOUT"
check_not "and it is not told to run a check" "No opening check has run" "$VOUT"
check_eq "the workflow's script was run once, on the base and then the head" "$(G rev-parse origin/main) $(G rev-parse HEAD)" "$(cat "$DIRECT_LOG")"
check "the lessons review was asked the push gate's question of the head" "check --gate push --dir $REPO --sha $(G rev-parse HEAD) --branch feat/x" "$(cat "$W/calls")"
check_not "a suite the gate does not list, which would fail, was not run" "test-unlisted.sh" "$OUT"
run
check "a second run of the same head runs no suite again" "already passed on" "$OUT"
check_eq "and still exits 0" "0" "$RC"

echo "a record is kept as long as the lessons review of its head is, and removed by a later run after that"
theirs="$(sed -n 's/.*-type f -mtime +\([0-9][0-9]*\) -delete.*/\1/p' "$DIR/lib/ai-review-common.sh")"; theirs="${theirs%%$'\n'*}"
mine="$(sed -n 's/^RECORD_KEEP_DAYS=\([0-9][0-9]*\).*/\1/p' "$CHECK")"; mine="${mine%%$'\n'*}"
if [ -n "$theirs" ]; then ok; else bad "lib/ai-review-common.sh no longer removes the review's files with a find by age in days, so the days this suite compares could not be read"; fi
check_eq "a record is kept the days the lessons review's own files are" "$theirs" "$mine"
rec_dir="$(in_repo "$passed_head")"; rec_dir="${rec_dir%/*}"
out_dir="$(in_repo "$passed_head*.out")"; out_dir="${out_dir%/*}"
if [ -n "$rec_dir" ] && [ -n "$out_dir" ] && [ -n "$theirs" ]; then
  young="$rec_dir/1111111111111111111111111111111111111111"; old="$rec_dir/2222222222222222222222222222222222222222"
  old_out="$out_dir/2222222222222222222222222222222222222222.1.1.out"
  printf 'state\tpassed\n' > "$young"; aged "$young" "$(( theirs - 2 ))"
  printf 'state\tpassed\n' > "$old"; : > "$old_out"; aged "$old" "$(( theirs + 2 ))"; aged "$old_out" "$(( theirs + 2 ))"
  printf 'more\n' >> "$REPO/notes.txt"; G commit -q -am "more work"
  run
  check_eq "a later run of another head exits 0" "0" "$RC"
  if [ -f "$young" ]; then ok; else bad "a record $(( theirs - 2 )) days old was removed while the lessons review of its head is kept $theirs days"; fi
  if [ ! -e "$old" ]; then ok; else bad "a record $(( theirs + 2 )) days old was not removed by a later run"; fi
  if [ ! -e "$old_out" ]; then ok; else bad "the kept output of a record $(( theirs + 2 )) days old was not removed by a later run"; fi
  if [ -f "$rec_dir/$passed_head" ]; then ok; else bad "the record of the head that passed a moment ago was removed"; fi
else
  bad "the folder the passed head's record is kept in, or the one its output is, was not found under the state folder, so the keep time was not measured"
fi

echo "a pass is read only from a record the command wrote and signed"
mk signed
run
verdict
check_eq "a record the command made is read as a pass" "0" "$VRC"
signed_head="$(G rev-parse HEAD)"
rec_file="$(in_repo "$signed_head")"
if [ -n "$rec_file" ]; then ok; else bad "the record of the head that passed was not found under the state folder"; fi
printf 'again\n' >> "$REPO/notes.txt"; G commit -q -am "another head"
other_head="$(G rev-parse HEAD)"
printf 'state\tpassed\nbranch\tfeat/x\nbase\tmain\t%s\nstarted\t%s\nended\t%s\n' "$(G rev-parse origin/main)" "$(date +%s)" "$(date +%s)" > "${rec_file%/*}/$other_head"
verdict
check_eq "a record written by hand, in the command's own shape, is not a pass" "7" "$VRC"
check "said as a record the command did not write" "was not written by the opening check" "$VOUT"
check "naming the command to run" "lib/pr-opening-check.sh --dir" "$VOUT"
cp "$rec_file" "${rec_file%/*}/$other_head"
verdict
check_eq "the signed record of another head, copied under this one's name, is not a pass" "7" "$VRC"
run
check_eq "the command runs on a head whose record it did not write" "0" "$RC"
check_not "never taking the copy for a pass of its own" "already passed" "$OUT"
check "it runs the checks" "All 2 whole repository suites passed" "$OUT"
verdict
check_eq "and its own record is then a pass" "0" "$VRC"
secret="$W/state/helper-keys.secret"
if [ -f "$secret" ]; then ok; else bad "the command left no secret to sign under at $secret"; fi
mv "$secret" "$secret.away" 2>/dev/null
verdict
check_eq "with no secret to check a record against, there is no pass" "7" "$VRC"
check "said as that" "no secret" "$VOUT"
mv "$secret.away" "$secret" 2>/dev/null
verdict
check_eq "with the secret back, the pass is read again" "0" "$VRC"

echo "a pass stands while its head still merges cleanly with the base, and for a day"
mk moved
run
verdict
check_eq "the verdict is a pass" "0" "$VRC"
main_moves other.txt "moved"
G fetch -q origin 2>/dev/null
verdict
check_eq "a base that moved without touching what the branch changed leaves the pass standing" "0" "$VRC"
main_moves notes.txt "main's line"
G fetch -q origin 2>/dev/null
verdict
check_eq "a base that moved so the head no longer merges cleanly ends it" "6" "$VRC"
check "said as that, naming the base" "no longer merges cleanly with origin/main" "$VOUT"
check "and the command to run again" "lib/pr-opening-check.sh --dir" "$VOUT"
mk aged
run
t_pass="$(date +%s)"
VOUT="$(PR_OPENING_CHECK_NOW=$(( t_pass + 23 * 3600 )) bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "23 hours on, the pass still stands" "0" "$VRC"
VOUT="$(PR_OPENING_CHECK_NOW=$(( t_pass + 25 * 3600 )) bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "25 hours on, it does not" "6" "$VRC"
check "said as that" "more than 24 hours ago" "$VOUT"
check "naming the command to run again" "lib/pr-opening-check.sh --dir" "$VOUT"
OUT="$(PR_OPENING_CHECK_NOW=$(( t_pass + 25 * 3600 )) bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "a run then, on a head that still holds its base, exits 0" "0" "$RC"
check "running no suite again" "already passed on" "$OUT"
VOUT="$(PR_OPENING_CHECK_NOW=$(( t_pass + 26 * 3600 )) bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "and the pass stands for a day from that run" "0" "$VRC"
mk future
OUT="$(PR_OPENING_CHECK_NOW=4102444800 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "a run whose clock reads a time yet to come exits 0" "0" "$RC"
verdict
check_eq "and a pass stamped later than now is not one" "6" "$VRC"
check "said as that" "later than this Mac's clock reads now" "$VOUT"
check "naming the command to run again" "lib/pr-opening-check.sh --dir" "$VOUT"

echo "a pass is for the base it was made against, and the verdict is asked for the pull request's"
mk based
git -C "$ORIGIN" branch release main 2>/dev/null; G fetch -q origin 2>/dev/null
run
b_head="$(G rev-parse HEAD)"
vb(){ VOUT="$(bash "$CHECK" verdict --dir "$REPO" --sha "$b_head" "$@" 2>&1)"; VRC=$?; }
vb --base main
check_eq "asked for the base the run was made against, the verdict is a pass" "0" "$VRC"
vb
check_eq "asked for no base, it is judged against origin's default, which is that base" "0" "$VRC"
vb --base release
check_eq "asked for another base, it is not a pass" "6" "$VRC"
check "naming the base the pass was made against" "against origin/main" "$VOUT"
check "and the command that runs the check against the one asked for" "--base release" "$VOUT"
run --base release
check_eq "a run against the other base exits 0" "0" "$RC"
check "and runs the checks again, never renewing a pass made against another base" "All 2 whole repository suites passed" "$OUT"
vb --base release
check_eq "the verdict for that base is then a pass" "0" "$VRC"
vb
check_eq "and for origin's default it no longer is" "6" "$VRC"

echo "with no base named, the base is the one gh opens the pull request on: the branch's gh-merge-base setting first"
mk stacked
git -C "$ORIGIN" branch release main 2>/dev/null; G fetch -q origin 2>/dev/null
run
s_head="$(G rev-parse HEAD)"
vs(){ VOUT="$(bash "$CHECK" verdict --dir "$REPO" --sha "$s_head" "$@" 2>&1)"; VRC=$?; }
vs
check_eq "a pass against origin's default is a pass while the branch names no base of its own" "0" "$VRC"
G config "branch.feat/x.gh-merge-base" release
vs
check_eq "once the branch's gh-merge-base setting names another base, that pass is not one" "6" "$VRC"
check "naming the base gh would open the pull request on" "the pull request opens on release" "$VOUT"
vs --branch feat/other
check_eq "the setting read is that of the branch the caller says the pull request opens from" "0" "$VRC"
vs --base main
check_eq "and a base the caller names is taken before the setting" "0" "$VRC"
run
check_eq "a run with no base named exits 0" "0" "$RC"
check "and checks against the base the setting names" "against origin/release" "$OUT"
check "running the checks again, never renewing the pass made against origin's default" "All 2 whole repository suites passed" "$OUT"
vs
check_eq "after which the verdict with no base named is a pass" "0" "$VRC"

echo "the clone the checks run in is spelled as a checkout is, whatever the temp folder is called"
mk spelled
mkdir -p "$W/tmp-real"; ln -s "$W/tmp-real" "$W/tmp-link"
export RUNNER_ROOT_LOG="$W/roots.log"; : > "$RUNNER_ROOT_LOG"
OUT="$(TMPDIR="$W/tmp-link/" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
unset RUNNER_ROOT_LOG
check_eq "the check exits 0" "0" "$RC"
told="$(sed -n '$p' "$W/roots.log")"
check "the runner was told a folder under the temp folder's real path" "$W/tmp-real/pr-opening-check." "$told"
check_not "never one spelled through the link" "tmp-link" "$told"
check_not "and never one with a doubled slash" "//" "$told"

echo "a branch behind its base has the base merged in, and the pass is for the new head"
mk behind
old="$(G rev-parse HEAD)"
main_moves other.txt "from main"
run
check_eq "the check exits 0" "0" "$RC"
check "it says the base was brought in and the head moved" "was brought into feat/x with a merge commit" "$OUT"
[ "$(G rev-parse HEAD)" != "$old" ] && ok || bad "the head should have moved to a merge commit"
[ -f "$REPO/other.txt" ] && ok || bad "the branch should hold what main added"
verdict
check_eq "the new head has a pass" "0" "$VRC"
VOUT="$(bash "$CHECK" verdict --dir "$REPO" --sha "$old" 2>&1)"; VRC=$?
check_eq "the head before the merge has none: a pass is for the exact head" "4" "$VRC"

echo "a base that does not merge cleanly is named, and the branch is left as it was"
mk clash
old="$(G rev-parse HEAD)"
main_moves notes.txt "main's line"
run
check_eq "the check exits 2" "2" "$RC"
check "it names the file both changed" "does not merge into feat/x cleanly: both changed notes.txt" "$OUT"
check "and says nothing is recorded as passed" "nothing is recorded as passed" "$OUT"
check_eq "the branch is where it was" "$old" "$(G rev-parse HEAD)"
check_eq "and no merge is left half done" "" "$(G status --porcelain --untracked-files=no)"
verdict
check_eq "the verdict is that none has run" "4" "$VRC"

echo "a suite failing on the branch alone is named, and no pass is recorded"
mk red
printf '2\n' > "$REPO/tests/test-beta.sh.fails"; G add -A; G commit -q -m "break beta"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the suite that failed, by its path" "FAILED: tests/test-beta.sh:" "$OUT"
check "it ran the suite on the base itself to tell the two apart" "again on origin/main itself" "$OUT"
check "and says the branch is not ready, naming it once more" "is not ready to open. 1 failed: tests/test-beta.sh" "$OUT"
check_not "main is not called red" "MAIN IS RED" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
check "naming the suite" "tests/test-beta.sh" "$VOUT"

echo "every suite that names a library the branch changes is run, with the rows main added since the branch was cut (claude-config#5422, #5515)"
reader_suite(){ printf '%s\n' '#!/usr/bin/env bash' \
  '# Every row below must be a line of payload/hooks/lib/widget.sh.' \
  "rows='$1'" \
  'here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"' \
  'n=0' \
  'while IFS= read -r row; do' \
  '  [ -n "$row" ] || continue' \
  '  grep -qxF -- "$row" "$here/payload/hooks/lib/widget.sh" || { n=$((n + 1)); echo "FAIL: the row $row"; }' \
  'done <<< "$rows"' \
  'printf "SUITE-RESULT passed=1 failed=%s\n" "$n"' \
  '[ "$n" -eq 0 ]'; }
mk_readers(){
  mk "$1"
  main_moves payload/hooks/lib/widget.sh "answer a"
  main_moves tests/test-widget-rows.sh "$(reader_suite "")"
  main_moves tests/test-widget-other.sh "$(reader_suite "answer a")"
  G fetch -q origin; G merge -q --no-edit origin/main
  printf 'answer b\n' > "$REPO/payload/hooks/lib/widget.sh"; G commit -q -am "the library answers b"
  main_moves tests/test-widget-rows.sh "$(reader_suite "answer a")"
  main_moves tests/test-elsewhere.sh "$(suite_text)"
  main_moves tests/test-elsewhere.sh.fails "1"
}
mk_readers readers
run
check_eq "the check exits 1" "1" "$RC"
check "it runs the two suites that name the library beside the ones the push gate lists" "Running 4 whole repository suites" "$OUT"
check "saying how many it picked, and why" "(2 the push gate lists, 2 more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that reach one through what they source or become, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does, each with every part of its suite where that is run in parts)" "$OUT"
check "it names the suite main changed as failed, by its path" "FAILED: tests/test-widget-rows.sh:" "$OUT"
check "and the suite naming the library that main never changed (claude-config#5515)" "FAILED: tests/test-widget-other.sh:" "$OUT"
check "and says the branch is not ready, counting both" "is not ready to open. 2 failed: " "$OUT"
check_not "main passes both with main's library, so main is not called red" "MAIN IS RED" "$OUT"
check_not "a suite main changed that names nothing the branch changes is not run" "test-elsewhere.sh" "$OUT"
check_not "nor a suite that reads nothing the branch changes" "test-unlisted.sh" "$OUT"

echo "a branch that merged main in itself has the suites naming its library run the same"
mk_readers ownmerge
G fetch -q origin; G merge -q --no-edit origin/main
run
check_eq "the check exits 1" "1" "$RC"
check_not "the branch already held the base, so the check merged nothing" "was brought into feat/x" "$OUT"
check "and still names the suite main changed" "FAILED: tests/test-widget-rows.sh:" "$OUT"
check "and the one main never changed" "FAILED: tests/test-widget-other.sh:" "$OUT"

echo "a branch cut from the base it holds, which main has brought nothing to, still has the suite naming its library run (claude-config#5515)"
mk cutnow
main_moves payload/hooks/lib/widget.sh "answer a"
main_moves tests/test-widget-rows.sh "$(reader_suite "answer a")"
G fetch -q origin; G checkout -q -B feat/x origin/main
printf 'answer a\nanswer b\n' > "$REPO/payload/hooks/lib/widget.sh"; G commit -q -am "the library answers b too"
run
check_eq "the check exits 0" "0" "$RC"
check "it ran the suite naming the library beside the two the gate lists" "All 3 whole repository suites passed" "$OUT"

echo "suites that cost more than a run takes on are refused at once by name, never cut down to what fits (claude-config#5422)"
mk_readers ceiling
OUT="$(PR_OPENING_CHECK_SUITE_SECONDS=3 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it names the cost, what chose the suites and the ceiling" "FAILED: the suites chosen: the 4 suites chosen (2 the push gate lists, 2 more picked for what this branch changes, most of them for payload/hooks/lib/widget.sh (2)) took 4s one after another when last measured on this Mac, past the 3s" "$OUT"
check "and the deadline that would run them all" "run this again with PR_OPENING_CHECK_DEADLINE_SECONDS=" "$OUT"
check_not "it runs no suite" "Running 4 whole repository suites" "$OUT"
check_not "and names no suite as failed" "FAILED: tests/test-widget-rows.sh" "$OUT"
verdict
check_eq "no pass is recorded" "1" "$VRC"
OUT="$(PR_OPENING_CHECK_SUITE_SECONDS=4 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check "at a ceiling the cost does not pass, the suites run" "Running 4 whole repository suites" "$OUT"
check_not "and nothing is refused for its cost" "FAILED: the suites chosen" "$OUT"
mk reachceiling
main_moves payload/hooks/lib/widget.sh "answer a"
main_moves payload/hooks/lib/outer.sh '. "${BASH_SOURCE[0]%/*}/widget.sh"'
main_moves tests/test-by-outer.sh "$(printf '%s\n' '#!/usr/bin/env bash' '. "$ROOT/payload/hooks/lib/outer.sh"' 'printf "SUITE-RESULT passed=1 failed=0\n"')"
G fetch -q origin; G checkout -q -B feat/x origin/main
printf 'answer b\n' > "$REPO/payload/hooks/lib/widget.sh"; G commit -q -am "the library answers b"
OUT="$(PR_OPENING_CHECK_SUITE_SECONDS=2 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check "a suite that reaches the changed library through another is counted for the library the branch changed (#5690)" "1 more picked for what this branch changes, most of them for payload/hooks/lib/widget.sh (1)) took 3s one after another" "$OUT"

echo "a branch whose fault shows only in part 2 of a suite run in parts does not pass (claude-config#5668)"
SPLIT_PICKED="more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that reach one through what they source or become, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does, each with every part of its suite where that is run in parts)"
mk_split split
widget_answers "answer b"; G commit -q -am "the library answers b"
run
check_eq "the check exits 1" "1" "$RC"
check "it runs every part of the suite beside the two the gate lists, and says why" "Running 5 whole repository suites (2 the push gate lists, 3 $SPLIT_PICKED" "$OUT"
check "it names the suite and the part that failed, with the part's own file" "FAILED: tests/test-split.sh part 2 of 3 (tests/test-split-part2.sh):" "$OUT"
check "and says the branch is not ready, naming the suite and the part" "is not ready to open. 1 failed: tests/test-split.sh part 2 of 3 (tests/test-split-part2.sh). What each said" "$OUT"
check_not "the first part passed, so it is not named as failed" "FAILED: tests/test-split.sh part 1" "$OUT"
check_not "nor the third" "FAILED: tests/test-split.sh part 3" "$OUT"
check_not "main passes part 2 with main's library, so main is not called red" "MAIN IS RED" "$OUT"
verdict
check_eq "no pass is recorded" "1" "$VRC"
check "and the record names the suite and the part" "tests/test-split.sh part 2 of 3 (tests/test-split-part2.sh)" "$VOUT"

echo "a suite run in parts passes when every part does (claude-config#5668)"
mk_split splitpass
widget_answers "answer a" "answer b"; G commit -q -am "the library answers b too"
run
check_eq "the check exits 0" "0" "$RC"
check "after running all three parts beside the two the gate lists" "All 5 whole repository suites passed" "$OUT"

echo "a branch that changes one part of a suite has the suite file and its other parts run (claude-config#5668)"
mk_split splitpart
printf 'exit 1\n' >> "$REPO/tests/test-split-part3.sh"; G commit -q -am "a line after part 3 hands over"
run
check_eq "the check exits 0" "0" "$RC"
check "it runs the three parts beside the two the gate lists" "Running 5 whole repository suites (2 the push gate lists, 3 more picked" "$OUT"
check "and all pass" "All 5 whole repository suites passed" "$OUT"

echo "a part the runner's report leaves out is held against the branch by suite and part (claude-config#5668)"
mk_split splitshort
widget_answers "answer a" "answer b"; printf 'test-split-part3.sh\n' > "$REPO/runner-leaves-out"
G add -A; G commit -q -m "the library answers b too, and the runner leaves part 3 out"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the suite and the part with no result" "FAILED: tests/test-split.sh part 3 of 3 (tests/test-split-part3.sh): the runner's report holds no result line for it" "$OUT"
check_not "and no pass is said" "whole repository suites passed" "$OUT"

echo "a part the pick left out is held against the branch, whatever picked the others (claude-config#5668)"
mk_split splitunpicked
printf 'exit 1\n' >> "$REPO/tests/test-split-part3.sh"; G commit -q -am "a line after part 3 hands over"
cp -RL "$DIR/lib" "$W/lib-short"
printf '%s\n' 'touched_suites_whole(){ awk -F"\t" '"'"'FILENAME == ARGV[1] { if (!($1 in w)) w[$1] = $2; next } ($0 in w) { print $0 "\t" w[$0] }'"'"' "$2" "$3"; }' >> "$W/lib-short/touched-suites.sh"
OUT="$(bash "$W/lib-short/pr-opening-check.sh" --dir "$REPO" 2>&1)"; RC=$?
check "(fixture) a pick that takes a suite's parts one by one runs the changed part alone" "Running 3 whole repository suites" "$OUT"
check_eq "the check exits 1" "1" "$RC"
check "it names the suite and each part that was not run, the suite file's own among them" "FAILED: tests/test-split.sh part 1 of 3: it was not among the 3 suites run here, and a suite run in parts passes only when every part of it does" "$OUT"
check "the second as well" "FAILED: tests/test-split.sh part 2 of 3 (tests/test-split-part2.sh): it was not among the 3 suites run here" "$OUT"
check_not "and no pass is said" "whole repository suites passed" "$OUT"
rm -rf "$W/lib-short"

echo "the parts of a suite count toward the cost a run takes on, by the file that chose them (claude-config#5668)"
mk_split splitceiling
widget_answers "answer a" "answer b"; G commit -q -am "the library answers b too"
OUT="$(PR_OPENING_CHECK_SUITE_SECONDS=4 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it names the cost of all five and the file that chose the three parts" "FAILED: the suites chosen: the 5 suites chosen (2 the push gate lists, 3 more picked for what this branch changes, most of them for payload/hooks/lib/widget.sh (3)) took 5s one after another when last measured on this Mac, past the 4s" "$OUT"

echo "a branch that deletes one part of a suite has the suite file and the parts that remain run (claude-config#5668)"
mk_split splitdeleted
G rm -q tests/test-split-part3.sh; G commit -q -m "part 3 is deleted"
run
check_eq "the check exits 0" "0" "$RC"
check "it runs the two parts that remain beside the two the gate lists" "Running 4 whole repository suites (2 the push gate lists, 2 more picked" "$OUT"
check "and all pass" "All 4 whole repository suites passed" "$OUT"

echo "a part that could not run here is held against the branch by suite and part (claude-config#5668)"
mk_split splitnotrun
widget_answers "answer a" "answer b"; printf 'SUITE-UNMEASURED no Chrome here\n' > "$REPO/tests/test-split.sh.part3.says"
G add -A; G commit -q -m "the library answers b too, and part 3 cannot measure here"
run
check_eq "the check exits 1" "1" "$RC"
check "(fixture) the runner said the part could not run, and that the rest passed" "ALL 4 SUITES THAT COULD RUN PASSED, and 1 could not run here" "$(cat "$(printf '%s\n' "$OUT" | sed -n 's/.*What each said is in \([^ ]*\)\. .*/\1/p' | sed -n 1p)" 2>/dev/null)"
check "it names the suite and the part that could not run, with the runner's line" "FAILED: tests/test-split.sh part 3 of 3 (tests/test-split-part3.sh): it could not be run or measured here (NOT RUN test-split-part3.sh could not measure: no Chrome here), which is not a pass" "$OUT"
check "and says the branch is not ready, naming it" "is not ready to open. 1 failed: tests/test-split.sh part 3 of 3 (tests/test-split-part3.sh). What each said" "$OUT"
check_not "and no pass is said" "whole repository suites passed" "$OUT"

echo "a suite the push gate does not list that the branch itself changes is run (claude-config#5515)"
mk changedsuite
main_moves tests/test-own.sh "$(suite_text)"
G fetch -q origin; G checkout -q -B feat/x origin/main
printf '%s\n' '#!/usr/bin/env bash' 'echo "FAIL: the row the branch added"' 'printf "SUITE-RESULT passed=1 failed=1\n"' 'exit 1' > "$REPO/tests/test-own.sh"
G commit -q -am "add a row to a suite"
run
check_eq "the check exits 1" "1" "$RC"
check "it runs the changed suite beside the two listed" "Running 3 whole repository suites" "$OUT"
check "and names it as failed, by its path" "FAILED: tests/test-own.sh:" "$OUT"
check_not "main's copy of it passes, so main is not called red" "MAIN IS RED" "$OUT"

echo "a suite the push gate does not list that runs a suite the branch changes by name is run, though main changed neither (claude-config#5422)"
mk suitereaders
runs_all='#!/usr/bin/env bash
# Runs tests/test-walk.sh by name and refuses it where it says forbidden.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
n=0
grep -q forbidden "$here/tests/test-walk.sh" && { n=1; echo "FAIL: tests/test-walk.sh is refused"; }
printf "SUITE-RESULT passed=1 failed=%s\n" "$n"
[ "$n" -eq 0 ]'
runs_pattern='#!/usr/bin/env bash
# Refuses each walk suite where it says forbidden.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
n=0
for s in "$here"/tests/test-walk*.sh; do grep -q forbidden "$s" && { n=$((n + 1)); echo "FAIL: $s is refused"; }; done
printf "SUITE-RESULT passed=1 failed=%s\n" "$n"
[ "$n" -eq 0 ]'
main_moves tests/test-runs-all.sh "$runs_all"
main_moves tests/test-runs-pattern.sh "$runs_pattern"
main_moves tests/test-every-suite.sh "$(printf '%s\n' '#!/usr/bin/env bash' 'ls tests/test-*.sh >/dev/null' 'echo "FAIL: every suite read"' 'printf "SUITE-RESULT passed=0 failed=1\n"' 'exit 1')"
main_moves tests/test-walk.sh "$(suite_text)"
G fetch -q origin; G checkout -q -B feat/x origin/main
printf '# forbidden\n' >> "$REPO/tests/test-walk.sh"; G commit -q -am "change a suite"
run
check_eq "the check exits 1" "1" "$RC"
check "it runs the changed suite and the two that run it, by path and by pattern, beside the two listed" "Running 5 whole repository suites" "$OUT"
check "it names the suite that names it as failed, by its path" "FAILED: tests/test-runs-all.sh:" "$OUT"
check "and the one that reaches it through a pattern" "FAILED: tests/test-runs-pattern.sh:" "$OUT"
check_not "a bare test-*.sh pattern picks nothing" "test-every-suite.sh" "$OUT"

echo "a suite that loads a library the head holds and nothing can read is said, never left out in silence (claude-config#5661)"
mk unreadlib
main_moves payload/hooks/lib/widget.sh "answer a"
main_moves tests/test-lost.sh "$(printf '%s\n' '#!/usr/bin/env bash' '. "$ROOT/payload/hooks/lib/gone.sh"' 'printf "SUITE-RESULT passed=1 failed=0\n"')"
G fetch -q origin; G checkout -q -B main origin/main
ln -s missing.sh "$REPO/payload/hooks/lib/gone.sh"; G add -A; G commit -q -m "a library that leads nowhere"
git -C "$ORIGIN" fetch -q "$REPO" main:main 2>/dev/null
G fetch -q origin; G checkout -q -B feat/x origin/main
printf 'answer b\n' > "$REPO/payload/hooks/lib/widget.sh"; G commit -q -am "the library answers b"
run
check_eq "the check exits 0" "0" "$RC"
check "it names the suite and the library it could not read" "tests/test-lost.sh loads payload/hooks/lib/gone.sh, which could not be read at $(G rev-parse HEAD | cut -c1-7), so whether it reads what this branch changes is not known" "$OUT"
check "and still runs the suites the gate lists" "All 2 whole repository suites passed" "$OUT"

echo "with nothing the branch changes read by a suite the gate does not list, only the listed suites run"
mk noreaders
main_moves tests/test-runs-all.sh "$runs_all"
main_moves tests/test-walk.sh "$(suite_text)"
G fetch -q origin; G merge -q --no-edit origin/main
printf 'more\n' >> "$REPO/notes.txt"; G commit -q -am "more notes"
run
check_eq "the check exits 0" "0" "$RC"
check "it ran the two suites the gate lists" "All 2 whole repository suites passed" "$OUT"

echo "a suite marked to run when a folder changes is run when the branch changes or deletes a file under it, and only then (claude-config#5482)"
MARK_ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
mark_line='OPENING_CHECK_WHEN_CHANGED="payload/mods/"'
if [ -n "$MARK_ROOT" ] && [ -f "$MARK_ROOT/tests/test-mods-shared-parts.sh" ]; then
  mark_line="$(grep -m 1 -E '^OPENING_CHECK_WHEN_CHANGED=' "$MARK_ROOT/tests/test-mods-shared-parts.sh")"
  check "the real tests/test-mods-shared-parts.sh asks to run when payload/mods changes" 'OPENING_CHECK_WHEN_CHANGED="payload/mods/"' "$mark_line"
fi
folder_suite(){ printf '%s\n' '#!/usr/bin/env bash' "$1" \
  'here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"' \
  'n=0' \
  'grep -r -q -s forbidden "$here"/payload/mods* && { n=$((n + 1)); echo "FAIL: a mod says forbidden"; }' \
  '[ -f "$here/payload/mods/one/"old.ts ] || { n=$((n + 1)); echo "FAIL: old.ts is gone"; }' \
  'printf "SUITE-RESULT passed=1 failed=%s\n" "$n"' \
  '[ "$n" -eq 0 ]'; }
mk_marked(){
  mk "$1"
  main_moves tests/test-parts.sh "$(folder_suite "$mark_line")"
  main_moves tests/test-commented.sh "$(folder_suite "# $mark_line")"
  main_moves payload/mods/one/old.ts "old"
  G fetch -q origin; G checkout -q -B feat/x origin/main
}
mk_marked markedchange
mkdir -p "$REPO/payload/mods/one"; printf 'forbidden\n' > "$REPO/payload/mods/one/register.ts"
G add -A; G commit -q -m "change a mod"
run
check_eq "a change under the folder: the check exits 1" "1" "$RC"
check "it runs the marked suite beside the two listed" "Running 3 whole repository suites" "$OUT"
check "saying what picked it" "(2 the push gate lists, 1 more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that reach one through what they source or become, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does, each with every part of its suite where that is run in parts)" "$OUT"
check "and names the marked suite as failed, by its path" "FAILED: tests/test-parts.sh:" "$OUT"
check_not "a mark in a comment is no mark" "test-commented.sh" "$OUT"

mk_marked markeddelete
G rm -q payload/mods/one/old.ts; G commit -q -m "delete a mod file"
run
check_eq "a deletion under the folder: the check exits 1" "1" "$RC"
check "and names the marked suite as failed" "FAILED: tests/test-parts.sh:" "$OUT"

mk_marked markedoutside
printf 'forbidden\n' >> "$REPO/notes.txt"; printf 'forbidden\n' > "$REPO/payload/mods-notes.txt"
G add -A; G commit -q -m "change files outside the folder"
run
check_eq "a change outside the folder, one whose path only begins with its name included: the check exits 0" "0" "$RC"
check "it ran the two suites the gate lists" "All 2 whole repository suites passed" "$OUT"
check_not "and not the marked suite" "test-parts.sh" "$OUT"

echo "a marked suite's folder is named as what chose it when the suites chosen cost too much (claude-config#5482)"
mk_marked markedceiling
mkdir -p "$REPO/payload/mods/one"; printf 'new\n' > "$REPO/payload/mods/one/register.ts"
G add -A; G commit -q -m "change a mod"
OUT="$(PR_OPENING_CHECK_SUITE_SECONDS=2 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "naming the folder" "most of them for payload/mods/ (1)" "$OUT"

echo "a suite the push gate lists to run at the opening check only is run here (claude-config#5161)"
mk atopening
suite_text > "$REPO/tests/test-gamma.sh"; printf '1\n' > "$REPO/tests/test-gamma.sh.fails"
printf 'SUITE tests/test-alpha.sh\nWHEN-A-SUITE-CHANGES tests/test-beta.sh\nAT-OPENING tests/test-gamma.sh\n' > "$REPO/scanner-list.txt"
G add -A; G commit -q -m "a suite too slow for every push"
run
check_eq "the check exits 1" "1" "$RC"
check "it ran the three suites the gate lists, the one for the opening check among them" "Running 3 whole repository suites" "$OUT"
check "and names that suite as failed, by its path" "FAILED: tests/test-gamma.sh:" "$OUT"
check_not "AT-OPENING is a word the check knows, so it is not said as one it does not" "a word this check does not know" "$OUT"

echo "the floor against the head's own listing is judged here, as the head's gate judges it (claude-config#5161)"
mk floor
run
check_eq "a head whose gate says nothing of its floor passes" "0" "$RC"
check "and the check says the floor was not judged, and who judges it first" "was not judged against the listing: the push gate at" "$OUT"
check "naming CI's row" "test-scanners-before-push.sh in CI is the first to judge it" "$OUT"
printf 'FLOOR-EQUAL 2\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a gate that judges its floor"
run
check_eq "a floor the head's gate says is equal passes" "0" "$RC"
check "and the check says so, which shows it asked" "The floor names exactly the 2 suites the push gate lists" "$OUT"
check_not "with no word of it not being judged" "was not judged" "$OUT"
printf 'FLOOR-UNNAMED tests/test-new.sh\nFLOOR-UNNAMED AT-OPENING tests/test-slow.sh\nFLOOR-UNSELECTED tests/test-gone.sh\n' > "$REPO/floor-says.txt"
G add -A; G commit -q -m "a floor that names other suites than the gate lists"
run
check_eq "a floor that differs from the listing fails the check" "1" "$RC"
check "under the floor's own name" "FAILED: .claude/scanners-floor.txt:" "$OUT"
check "naming each line to add, as the floor writes it" "add tests/test-new.sh, AT-OPENING tests/test-slow.sh" "$OUT"
check "and each line to take out" "take out tests/test-gone.sh" "$OUT"
check "the suites listed are still run, so every failure comes back at once" "All 2 whole repository suites passed" "$OUT"
check_not "and the floor is not called equal" "The floor names exactly" "$OUT"
check "origin/main's gate says nothing of its floor, and the check says it could not read whether main holds the same" "Whether origin/main holds the same could not be read (its push gate answers no question about its floor), so it is held against the branch" "$OUT"
check_not "so main is not called red" "MAIN IS RED" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
check "naming the floor" ".claude/scanners-floor.txt" "$VOUT"
printf 'FLOOR-EQUAL 2\nFLOOR-UNSELECTED tests/test-gone.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a gate that says both"
run
check_eq "a difference beside a line saying equal still fails the check" "1" "$RC"
printf 'FLOOR-NOT-JUDGED .claude/scanners-floor.txt names no suite\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a floor that names nothing"
run
check_eq "a floor the head's gate could not judge fails the check, as CI's row fails it" "1" "$RC"
check "under the floor's own name, with the gate's reason" "FAILED: .claude/scanners-floor.txt: the push gate at" "$OUT"
check "the reason in the gate's words" "could not judge it against the suites it lists (.claude/scanners-floor.txt names no suite)" "$OUT"
printf 'FLOOR-EQUAL 2\nFLOOR-RENAMED tests/test-alpha.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a gate with a floor word this check does not know"
run
check_eq "a floor line under a word this check does not know does not fail the check" "0" "$RC"
check "it is said as a floor line this check cannot read, in full" "says of its floor a line this check cannot read (FLOOR-RENAMED tests/test-alpha.sh)" "$OUT"
check "and the floor is said not judged here" "was not judged against the listing" "$OUT"
check_not "the floor is not called equal beside it" "The floor names exactly" "$OUT"
check_not "and the line is not read as a listing of a suite" "under FLOOR-RENAMED" "$OUT"
check "what runs is what the gate lists" "All 2 whole repository suites passed" "$OUT"

echo "a floor difference origin/main itself holds is main being red: said, and not held against the branch"
mk mainfloor
main_moves floor-says.txt "FLOOR-UNNAMED tests/test-new.sh"
run
check_eq "the check exits 0" "0" "$RC"
check "it says main is red on its floor, naming the line" "MAIN IS RED: .claude/scanners-floor.txt differs from the push gate's listing on origin/main itself too" "$OUT"
check "the line main holds" "add tests/test-new.sh" "$OUT"
check_not "and does not hold it against the branch" "FAILED: .claude/scanners-floor.txt" "$OUT"
check_not "nor call the floor equal" "The floor names exactly" "$OUT"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that still says main is red on the floor" "MAIN IS RED: .claude/scanners-floor.txt fails on origin/main itself too" "$VOUT"
printf 'FLOOR-UNNAMED tests/test-new.sh\nFLOOR-UNSELECTED tests/test-gone.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a difference of the branch's own"
run
check_eq "a difference the branch adds to main's fails the check" "1" "$RC"
check "saying which part main holds too" "origin/main itself (" "$OUT"
check "by its line, the rest being the branch's" "holds part of it too (add tests/test-new.sh); the rest is this branch's" "$OUT"
check_not "and main is not called red for it" "MAIN IS RED" "$OUT"

echo "a floor difference on a branch whose base is equal is said to be the branch's"
mk mainequal
main_moves floor-says.txt "FLOOR-EQUAL 2"
run
check_eq "with main's floor equal and the branch holding it, the check exits 0" "0" "$RC"
printf 'FLOOR-UNSELECTED tests/test-gone.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a floor line for a suite that is gone"
run
check_eq "the check exits 1" "1" "$RC"
check "it says main holds none of it" "holds none of this, so it is this branch's" "$OUT"
check_not "and main is not called red" "MAIN IS RED" "$OUT"

echo "a listing line under a word this check does not know is said, and run when it names a suite"
mk newword
suite_text > "$REPO/tests/test-gamma.sh"; printf '1\n' > "$REPO/tests/test-gamma.sh.fails"
printf 'SUITE tests/test-alpha.sh\nLATER tests/test-gamma.sh\nSOMETHING else entirely\n' > "$REPO/scanner-list.txt"
G add -A; G commit -q -m "a gate newer than the check installed"
run
check_eq "the check exits 1" "1" "$RC"
check "it says the word it does not know, and that the suite it names is run" "lists tests/test-gamma.sh under LATER, a word this check does not know. It is a suite of the head, so it is run with the rest" "$OUT"
check "it ran that suite with the one it knows" "Running 2 whole repository suites" "$OUT"
check "and names it as failed, by its path" "FAILED: tests/test-gamma.sh:" "$OUT"
check "a line that names no suite of the head is said not read, in full" "a line this check cannot read (SOMETHING else entirely), so nothing was run for it" "$OUT"

echo "a suite or a workflow script the check starts is given none of the check's own settings (#5802)"
mk settings
printf '#!/usr/bin/env bash\nenv | grep "^PR_OPENING_CHECK_" | LC_ALL=C sort > "%s"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' "$W/settings-seen" > "$REPO/tests/test-alpha.sh"
printf '#!/usr/bin/env bash\nenv | grep "^PR_OPENING_CHECK_" | LC_ALL=C sort > "%s"\n' "$W/settings-direct" > "$REPO/tools/ci-direct.sh"
G commit -q -am "a suite and a script that each write down the settings it was started with"
PR_OPENING_CHECK_DEADLINE_SECONDS=24900 PR_OPENING_CHECK_SUITE_SECONDS=90000 run
check_eq "a run given a longer deadline passes" "0" "$RC"
if [ -f "$W/settings-seen" ]; then ok; else bad "the suite never ran, so the settings it was started with were not measured"; fi
check_eq "and its suites were started with none of the check's settings, the deadline included" "" "$(tr '\n' ' ' < "$W/settings-seen" 2>/dev/null)"
if [ -f "$W/settings-direct" ]; then ok; else bad "the workflow's script never ran, so the settings it was started with were not measured"; fi
check_eq "nor was the workflow's script" "" "$(tr '\n' ' ' < "$W/settings-direct" 2>/dev/null)"
settings_lines="$(sed -n '/^WITHOUT_OWN_SETTINGS=()$/,/^for own_setting in /p' "$CHECK")"
if [ "$(grep -c . <<< "$settings_lines")" = 2 ]; then ok; else bad "the two lines that gather the settings were not found in the check, so the rows below measure nothing"; fi
settings_words(){ env -i PATH="$PATH" "$@" /bin/bash -c 'set -u; eval "$1"; printf "%s:" "${#WITHOUT_OWN_SETTINGS[@]}"; printf "[%s]" ${WITHOUT_OWN_SETTINGS[@]+"${WITHOUT_OWN_SETTINGS[@]}"}' _ "$settings_lines"; }
check_eq "with none of its settings set, the check puts no word in front of a suite" "0:[]" "$(settings_words)"
check_eq "and with one set, only that one is taken away" "2:[-u][PR_OPENING_CHECK_POLL_SECONDS]" "$(settings_words PR_OPENING_CHECK_POLL_SECONDS=1)"
settings_read="$(grep -o 'PR_OPENING_CHECK_[A-Z_]*[A-Z]' "$CHECK" | LC_ALL=C sort -u)"
settings_cleared="$(sed -n 's/^unset \(PR_OPENING_CHECK_.*\)$/\1/p' "$DIR/lib/pr-opening-check-harness.sh" | tr ' ' '\n' | LC_ALL=C sort -u)"
if [ "$(grep -c . <<< "$settings_read")" -ge 15 ]; then ok; else bad "fewer than 15 settings were found in the check, so the row below compares nothing"; fi
check_eq "these suites clear every setting the check reads before they start, so one set by hand reaches none of them" "$settings_read" "$settings_cleared"

echo "with no throwaway folder to be had, these suites refuse to run and remove nothing (#5941)"
mkdir -p "$W/no-mktemp" "$W/stand-here"; printf 'keep\n' > "$W/stand-here/kept"
printf '#!/bin/sh\nexit 1\n' > "$W/no-mktemp/mktemp"; chmod +x "$W/no-mktemp/mktemp"
OUT="$(cd "$W/stand-here" && PATH="$W/no-mktemp:$PATH" bash -c '. "$1"' _ "$DIR/lib/pr-opening-check-harness.sh" 2>&1)"; RC=$?
check_eq "the suite refuses" "1" "$RC"
check "saying no throwaway folder could be made" "no throwaway folder could be made" "$OUT"
check_eq "and the folder it was started in is left as it was" "keep" "$(cat "$W/stand-here/kept" 2>/dev/null)"

opening_result
