#!/usr/bin/env bash
# Tests for lib/pr-opening-check.sh, the check a session runs before gh pr create, and for
# lib/ci-direct-checks.py, which reads the scripts a pull request workflow runs (claude-config#5136).
#
# Every answer the check has is PRODUCED here, on a throwaway repository with a bare origin: a pass,
# a base brought in by a merge, a merge that conflicts and is undone, a suite failing on the branch
# alone, one failing on the base too, one failing more on the branch than on the base, a workflow
# script failing, a listing that lists nothing, a run still going, a run stopped at its deadline, a
# run killed from outside, a record past its keep time, and the lessons review with findings. The
# repository's push gate, its runner and the lessons review are stand ins this suite writes, so
# nothing here runs a real suite, reaches the network or reads a real review.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
CHECK="$DIR/lib/pr-opening-check.sh"
DIRECT="$DIR/lib/ci-direct-checks.py"
# Its real path, which is what git names a checkout by.
W="$(cd "$(mktemp -d)" && pwd -P)"
case "${W%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$W'" >&2; exit 2 ;; esac
trap 'rm -rf "$W"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

export HOOK_TESTS_RUNNING=1
export AI_REVIEW_STATE_DIR="$W/state"
export FAKE_HANG_S="$HANG_S"
mkdir -p "$W/bin"
printf '#!/usr/bin/env bash\nexec /bin/sleep 0.1\n' > "$W/bin/nap"; chmod +x "$W/bin/nap"
export PR_OPENING_CHECK_SLEEP="$W/bin/nap" PR_OPENING_CHECK_BEAT_SECONDS=0 PR_OPENING_CHECK_POLL_SECONDS=1

# The lessons review's stand in: `check` exits what review-rc holds (0 with no file) and prints
# review-said; `outcome` prints the record line the gate reads, its status from review-status.
cat > "$W/review.sh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$REVIEW_DIR/calls"
case "$1" in
  check) cat "$REVIEW_DIR/review-said" 2>/dev/null; exit "$(cat "$REVIEW_DIR/review-rc" 2>/dev/null || echo 0)" ;;
  outcome) printf 'finished\t%s\t-\t-\n' "$(cat "$REVIEW_DIR/review-status" 2>/dev/null || echo ok)"; exit 0 ;;
esac
exit 9
EOS
export REVIEW_DIR="$W" PR_OPENING_CHECK_REVIEW="$W/review.sh"

# The repository's own runner and push gate, as stand ins it tracks. The runner deals every
# test-*.sh under the tree it is told, and on a part run runs each suite of part 1, waiting after
# the first while the file RUNNER_HOLD names is there. What it prints has the runner's own shape. A suite fails as many checks as the number in the
# file beside it named <suite>.fails.
runner_text(){ cat <<'EOS'
#!/usr/bin/env bash
root="${HOOK_TESTS_ROOT:-.}"
if [ -n "${HOOK_TESTS_DEAL:-}" ]; then
  (cd "$root" && find . -name 'test-*.sh' -not -path './.git/*' | sed 's|^\./||' | LC_ALL=C sort) | while IFS= read -r s; do printf '1\t%s\t1\tmeasured\n' "$s"; done
  exit 0
fi
t0=$SECONDS
[ -z "${RUNNER_ROOT_LOG:-}" ] || printf '%s\n' "$root" >> "$RUNNER_ROOT_LOG"
total="$(awk -F'\t' -v p="$HOOK_TESTS_PART" '$1 == p' "$HOOK_TESTS_DEALT" | grep -c . || true)"
echo "run-all-tests: part $HOOK_TESTS_PART of ${HOOK_TESTS_PARTS:-1}: $total suite(s), as dealt in $HOOK_TESTS_DEALT"
ran=0; failed=0; table=""
while IFS=$'\t' read -r part s; do
  [ "$part" = "$HOOK_TESTS_PART" ] || continue
  ran=$((ran + 1))
  out="$(bash "$root/$s" 2>&1)"; rc=$?
  sum="$(printf '%s\n' "$out" | sed -n 's/^SUITE-RESULT passed=\([0-9]*\) failed=\([0-9]*\)$/\1 passed, \2 failed/p')"
  # As the runner it stands in for does: one progress line as each suite ends, and every result
  # line together once all have.
  echo "run-all-tests progress: $ran of $total suite(s) finished, 0m 1s in, $(basename "$s") exited $rc"
  if [ "$rc" -eq 0 ]; then table+="$(printf '  ok    %-38s %-26s 1s' "$(basename "$s")" "$sum")"$'\n'
  else failed=$((failed + 1)); table+="$out"$'\n'"$(printf '  FAIL  %-38s %-26s 1s' "$(basename "$s")" "$sum")"$'\n'; fi
  # Held after its first suite, so a run can be met with one suite finished and one to go.
  while [ "$ran" -eq 1 ] && [ -n "${RUNNER_HOLD:-}" ] && [ -e "$RUNNER_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
done < "$HOOK_TESTS_DEALT"
printf '%s' "$table"
[ "$failed" -eq 0 ] || { echo "$failed OF $ran SUITES FAILED"; exit 1; }
echo "ALL $ran SUITES PASSED"
EOS
}
gate_text(){ cat <<'EOS'
#!/usr/bin/env bash
payload="$(cat)"
[ "${SCANNERS_LIST:-}" = 1 ] || exit 0
case "$payload" in *'"cwd"'*) ;; *) echo "no folder named" >&2; exit 2 ;; esac
here="$(printf '%s' "$payload" | sed -n 's/.*"cwd": *"\([^"]*\)".*/\1/p')"
[ -d "$here/payload/hooks" ] || { echo "the folder named holds no payload/hooks" >&2; exit 2; }
[ ! -f "$here/list-refuses" ] || { echo "PUSH BLOCKED: the stand in refuses to list" >&2; exit 2; }
cat "$here/scanner-list.txt"
EOS
}
suite_text(){ cat <<'EOS'
#!/usr/bin/env bash
n="$(cat "${BASH_SOURCE[0]}.fails" 2>/dev/null || echo 0)"
printf 'SUITE-RESULT passed=1 failed=%s\n' "$n"
[ "$n" -eq 0 ]
EOS
}

# mk <name> [bare]: a repository with a bare origin, main pushed, and the branch feat/x one commit
# ahead of it. With `bare` it has no whole repository checks at all.
G(){ git -C "$REPO" -c commit.gpgsign=false "$@"; }
mk(){
  REPO="$W/$1"; ORIGIN="$W/$1-origin.git"
  git init -q "$REPO"
  G config user.name t; G config user.email t@t; G config commit.gpgsign false
  G symbolic-ref HEAD refs/heads/main
  printf 'seed\n' > "$REPO/notes.txt"
  if [ "${2:-}" != bare ]; then
    mkdir -p "$REPO/payload/hooks" "$REPO/tests" "$REPO/tools" "$REPO/.github/workflows"
    runner_text > "$REPO/payload/hooks/run-all-tests.sh"
    gate_text > "$REPO/payload/hooks/scanners-before-push.sh"
    suite_text > "$REPO/tests/test-alpha.sh"; suite_text > "$REPO/tests/test-beta.sh"; suite_text > "$REPO/tests/test-unlisted.sh"
    printf 'SUITE tests/test-alpha.sh\nWHEN-A-SUITE-CHANGES tests/test-beta.sh\n' > "$REPO/scanner-list.txt"
    printf '5\n' > "$REPO/tests/test-unlisted.sh.fails"
    printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" "$1" "$2" >> "$DIRECT_LOG"\n[ ! -f direct-fails ]\n' > "$REPO/tools/ci-direct.sh"
    cat > "$REPO/.github/workflows/tests.yml" <<'YML'
on:
  pull_request:
jobs:
  deal:
    steps:
      - name: A step that reads the pull request
        if: github.event_name == 'pull_request'
        run: |
          set -- a b
          bash tools/ci-direct.sh "$1" "$2"
YML
  fi
  G add -A; G commit -q -m seed
  # The origin is made FROM the repository and then fetched, so this suite sends nothing anywhere.
  git clone -q --bare "$REPO" "$ORIGIN" 2>/dev/null
  G remote add origin "$ORIGIN"
  G fetch -q origin 2>/dev/null
  G remote set-head origin main 2>/dev/null || true
  G checkout -q -b feat/x
  printf 'work\n' >> "$REPO/notes.txt"; G commit -q -am "work"
  rm -f "$W/review-rc" "$W/review-said" "$W/review-status" "$W/calls"
  export DIRECT_LOG="$W/$1-direct.log"; : > "$DIRECT_LOG"
}
# A commit on main that the branch does not hold, made in a second clone and taken by the origin
# with a fetch of its own.
main_moves(){   # $1 = a file, $2 = its content
  local other="$W/other.$RANDOM"
  git clone -q "$ORIGIN" "$other" 2>/dev/null
  mkdir -p "$other/$(dirname "$1")"
  printf '%s\n' "$2" > "$other/$1"
  git -C "$other" -c user.name=t -c user.email=t@t -c commit.gpgsign=false add -A
  git -C "$other" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m "main moves"
  git -C "$ORIGIN" fetch -q "$other" main:main 2>/dev/null
  rm -rf "$other"
}
run(){ OUT="$(bash "$CHECK" --dir "$REPO" "$@" 2>&1)"; RC=$?; }
verdict(){ VOUT="$(bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?; }

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
echo "a record is kept as long as the lessons review of its head is, and removed by a later run after that"
# The gate reads the two together for one head, so one must not leave before the other.
theirs="$(sed -n 's/.*-type f -mtime +\([0-9][0-9]*\) -delete.*/\1/p' "$DIR/lib/ai-review-common.sh")"; theirs="${theirs%%$'\n'*}"
mine="$(sed -n 's/^RECORD_KEEP_DAYS=\([0-9][0-9]*\).*/\1/p' "$CHECK")"; mine="${mine%%$'\n'*}"
if [ -n "$theirs" ]; then ok; else bad "lib/ai-review-common.sh no longer removes the review's files with a find by age in days, so the days this suite compares could not be read"; fi
check_eq "a record is kept the days the lessons review's own files are" "$theirs" "$mine"
# A file's age, set in days: the two below stand either side of that number.
aged(){ python3 -c 'import os, sys, time; t = time.time() - float(sys.argv[2]) * 86400; os.utime(sys.argv[1], (t, t))' "$1" "$2"; }
rec_dir="$(find "$W/state/pr-opening-checks" -type f -name "$passed_head" 2>/dev/null)"; rec_dir="${rec_dir%%$'\n'*}"; rec_dir="${rec_dir%/*}"
if [ -n "$rec_dir" ] && [ -n "$theirs" ]; then
  young="$rec_dir/1111111111111111111111111111111111111111"; old="$rec_dir/2222222222222222222222222222222222222222"
  printf 'state\tpassed\n' > "$young"; aged "$young" "$(( theirs - 2 ))"
  printf 'state\tpassed\n' > "$old"; : > "$old.out"; aged "$old" "$(( theirs + 2 ))"; aged "$old.out" "$(( theirs + 2 ))"
  printf 'more\n' >> "$REPO/notes.txt"; G commit -q -am "more work"
  run
  check_eq "a later run of another head exits 0" "0" "$RC"
  if [ -f "$young" ]; then ok; else bad "a record $(( theirs - 2 )) days old was removed while the lessons review of its head is kept $theirs days"; fi
  if [ ! -e "$old" ]; then ok; else bad "a record $(( theirs + 2 )) days old was not removed by a later run"; fi
  if [ ! -e "$old.out" ]; then ok; else bad "the kept output of a record $(( theirs + 2 )) days old was not removed by a later run"; fi
  if [ -f "$rec_dir/$passed_head" ]; then ok; else bad "the record of the head that passed a moment ago was removed"; fi
else
  bad "the folder the passed head's record is kept in was not found under the state folder, so the keep time was not measured"
fi

# ---------------------------------------------------------------------------
echo "the clone the checks run in is spelled as a checkout is, whatever the temp folder is called"
# A suite that compares paths fails in a folder reached through a link or spelled with a doubled
# slash, and it fails the same way in the clone of the base, which would read as main being red.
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

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
echo "a suite failing on the branch alone is named, and no pass is recorded"
mk red
printf '2\n' > "$REPO/tests/test-beta.sh.fails"; G add -A; G commit -q -m "break beta"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the suite that failed" "FAILED: test-beta.sh:" "$OUT"
check "it ran the suite on the base itself to tell the two apart" "again on origin/main itself" "$OUT"
check "and says the branch is not ready, naming it once more" "is not ready to open. 1 failed: test-beta.sh" "$OUT"
check_not "main is not called red" "MAIN IS RED" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
check "naming the suite" "test-beta.sh" "$VOUT"

# ---------------------------------------------------------------------------
echo "a suite failing on the base too is main being red: said, and not held against the branch"
mk mainred
main_moves tests/test-alpha.sh.fails "1"
run
check_eq "the check exits 0" "0" "$RC"
check "it says main is red, naming the suite" "MAIN IS RED: test-alpha.sh fails on origin/main itself too" "$OUT"
check "and the pass says so" "(with main red, named above)" "$OUT"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that carries main's red for the gate to say" "MAIN IS RED: test-alpha.sh fails on origin/main itself too" "$VOUT"

echo "but a suite failing more on the branch than on the base is the branch's as well"
printf '3\n' > "$REPO/tests/test-alpha.sh.fails"; G add -A; G commit -q -m "break alpha more"
run
check_eq "the check exits 1" "1" "$RC"
check "it says the branch adds to it, with both counts" "with 1 failed there and 3 here, so the branch adds to it" "$OUT"
verdict
check_eq "and the verdict is a failure" "1" "$VRC"

# ---------------------------------------------------------------------------
echo "a script a pull request workflow runs fails the check by name"
mk direct
printf 'x\n' > "$REPO/direct-fails"; G add -A; G commit -q -m "break the direct check"
run
check_eq "the check exits 1" "1" "$RC"
check "it names the script" "FAILED: tools/ci-direct.sh: exit 1" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
echo "a folder with changes not committed is refused before anything runs"
mk dirty
printf 'more\n' >> "$REPO/notes.txt"
run
check_eq "the check exits 2" "2" "$RC"
check "naming the file" "has changes that are not committed (notes.txt)" "$OUT"
check_not "nothing started" "STARTED" "$OUT"

# ---------------------------------------------------------------------------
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

echo "a run that reaches its deadline stops what it started and records no pass"
mk late
: > "$RUNNER_HOLD"
# Each of these runs makes its clone under a temp folder of its own, so the runner it started is
# found by that folder's name: the runner is the clone's, and no other process names the folder.
mkdir -p "$W/t-late" "$W/t-killed" "$W/t-signaled"
OUT="$(TMPDIR="$W/t-late" PR_OPENING_CHECK_DEADLINE_SECONDS=1 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it says it stopped at its bound, and what it was waiting on" "STOPPED after 1s, the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on the whole repository suites" "$OUT"
check "and that nothing counts as passed" "not one check is counted as passed" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
# Read the moment the check returns: the runner is held and would outlive it by the whole hang
# bound if the check had not stopped it.
if pgrep -f "$W/t-late/" >/dev/null 2>&1; then bad "the runner the stopped check started was still running when the check returned"; else ok; fi

echo "a run killed from outside reads as stopped without finishing, never as running"
mk killed
TMPDIR="$W/t-killed" bash "$CHECK" --dir "$REPO" > "$W/killed.out" 2>&1 &
killed_pid=$!
hang_wait 'grep -q "Running 2 whole repository suites" "$W/killed.out" 2>/dev/null' || bad "the run never started its suites: $(tail -n 3 "$W/killed.out" | sed '2,$s/^/  /')"
kill -KILL "$killed_pid" 2>/dev/null; wait "$killed_pid" 2>/dev/null
verdict
check_eq "the verdict is stopped without finishing" "5" "$VRC"
check "and says to run it again" "stopped without finishing" "$VOUT"
rm -f "$RUNNER_HOLD"
hang_wait '! pgrep -f "$W/t-killed/" >/dev/null 2>&1' || bad "the killed run's runner was still running ${HANG_S}s later"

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

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
echo "a repository with no whole repository checks asks for none, and still brings the base in"
mk plain bare
verdict
check_eq "the verdict is that none is needed" "10" "$VRC"
main_moves other.txt "from main"
run
check_eq "the check exits 0" "0" "$RC"
check "it brought the base in" "was brought into feat/x with a merge commit" "$OUT"
check "and says no whole repository check was run" "This repository has no whole repository checks, so none was run" "$OUT"

# ---------------------------------------------------------------------------
echo "lib/ci-direct-checks.py reads the scripts a pull request workflow runs on the base and head"
D="$W/direct-fixture"; mkdir -p "$D/.github/workflows" "$D/tools" "$D/tests"
: > "$D/tools/ci-one.sh"; : > "$D/tests/audit.sh"; : > "$D/tools/ci-infra.sh"; : > "$D/tools/ci-push-only.sh"
cat > "$D/.github/workflows/a.yml" <<'YML'
on:
  push:
  pull_request:
jobs:
  one:
    steps:
      - name: Reads the pull request in its condition
        if: github.event_name == 'pull_request'
        run: |
          # bash tools/ci-commented.sh "$1"
          bash tools/ci-one.sh "$1" "$2"
      - name: Reads the pull request in its environment
        env:
          PR_BASE: ${{ github.event.pull_request.base.sha }}
        run: |
          base="$PR_BASE"
          bash tests/audit.sh "$base"
      - name: Reads the pull request and runs a script on files
        env:
          REUSE_BASE: ${{ github.event.pull_request.base.sha }}
        run: |
          REUSE_TREE="$tree" bash tools/ci-infra.sh > "$RUNNER_TEMP/out"
          bash tools/ci-infra.sh "$RUNNER_TEMP/a" "$COUNT"
          bash tools/ci-missing.sh "$1"
      - name: Does not read the pull request
        run: bash tools/ci-push-only.sh "$1"
YML
cat > "$D/.github/workflows/b.yml" <<'YML'
on:
  schedule:
    - cron: '0 5 * * *'
jobs:
  nightly:
    steps:
      - name: Not a pull request workflow
        if: github.event_name == 'pull_request'
        run: bash tools/ci-one.sh "$1"
YML
got="$(python3 "$DIRECT" "$D" 2>&1)"; drc=$?
check_eq "it exits 0" "0" "$drc"
check_eq "it lists each script a step that reads the pull request runs on simple arguments, with how many" $'tests/audit.sh\t1\ntools/ci-one.sh\t2' "$got"
got="$(python3 "$DIRECT" "$W/no-such-folder" 2>&1)"; drc=$?
check_eq "a folder with no workflows lists nothing and exits 0" "0:" "$drc:$got"
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -n "$ROOT" ] && [ -d "$ROOT/.github/workflows" ]; then
  real="$(python3 "$DIRECT" "$ROOT" 2>&1)"; drc=$?
  check_eq "on this repository's own workflows it exits 0" "0" "$drc"
  [ -n "$real" ] && ok || bad "this repository's workflows run scripts on the pull request's base, and none was read"
  while IFS=$'\t' read -r p n; do
    [ -n "$p" ] || continue
    [ -f "$ROOT/$p" ] && ok || bad "it read $p from the workflows, which this tree does not hold"
  done <<REAL
$real
REAL
  # Its own head, which the state folder this suite reads holds no record of.
  bash "$CHECK" verdict --dir "$ROOT" --sha "$(git -C "$ROOT" rev-parse HEAD)" >/dev/null 2>&1; vrc=$?
  check_eq "this repository is one that has whole repository checks: a head never checked is not passed" "4" "$vrc"
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
