#!/usr/bin/env bash
# Tests for lib/pr-opening-check.sh, the check a session runs before gh pr create, and for
# lib/ci-direct-checks.py, which reads the scripts a pull request workflow runs (claude-config#5136).
#
# Every answer the check has is PRODUCED here, on a throwaway repository with a bare origin: a pass,
# a base brought in by a merge, a merge that conflicts and is undone, a suite failing on the branch
# alone, one failing on the base too, one failing a check the base does not, one that crashed,
# was stopped, could not be measured or had its failures cut short while the base failed, two
# suites sharing a file name, a workflow script failing, a listing that lists nothing, a run still
# going, two runs started together, a run stopped at its deadline, a run killed outright with its
# runner left behind, a record written by hand or copied from another head, a pass after the base
# moved and after a day, a record past its keep time, and the lessons review with findings. The
# repository's push gate, its runner and the lessons review are stand ins this suite writes, in
# the shape the real runner prints, so nothing here runs a real suite, reaches the network or
# reads a real review.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: lib/wall-yardstick.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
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
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-none.tsv"; : > "$PR_OPENING_CHECK_HOLD_LIST"
# Every repository mk makes holds the same files, so two made within one second hold the same
# commits, and a head's record then sits in each one's folder (claude-config#5260). Every commit is
# made at one fixed time, so on every run every repository shares its heads with the others: a
# record looked up by its head alone, rather than in this repository's folder, fails every time.
export GIT_AUTHOR_DATE='@1767225600 +0000' GIT_COMMITTER_DATE='@1767225600 +0000'
export FAKE_HANG_S="$HANG_S"
mkdir -p "$W/bin"
printf '#!/usr/bin/env bash\nexec /bin/sleep 0.1\n' > "$W/bin/nap"; chmod +x "$W/bin/nap"
export PR_OPENING_CHECK_SLEEP="$W/bin/nap" PR_OPENING_CHECK_BEAT_SECONDS=0 PR_OPENING_CHECK_POLL_SECONDS=1

# The lessons review's stand in: `check` exits what review-rc holds (0 with no file) and prints
# review-said; `outcome` prints the record line the gate reads, its status from review-status.
# While the file REVIEW_HOLD names is there, the first `check` to arrive waits on it and every
# later one answers at once, so one run can be held between starting and running its suites.
cat > "$W/review.sh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$REVIEW_DIR/calls"
case "$1" in
  check)
    if [ -n "${REVIEW_HOLD:-}" ] && [ -e "$REVIEW_HOLD" ] && mkdir "$REVIEW_HOLD.taken" 2>/dev/null; then
      t0=$SECONDS
      while [ -e "$REVIEW_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
    fi
    cat "$REVIEW_DIR/review-said" 2>/dev/null; exit "$(cat "$REVIEW_DIR/review-rc" 2>/dev/null || echo 0)" ;;
  outcome) printf 'finished\t%s\t-\t-\n' "$(cat "$REVIEW_DIR/review-status" 2>/dev/null || echo ok)"; exit 0 ;;
esac
exit 9
EOS
export REVIEW_DIR="$W" PR_OPENING_CHECK_REVIEW="$W/review.sh"

# The repository's own runner and push gate, as stand ins it tracks. The runner deals every
# test-*.sh under the tree it is told, and on a part run runs each suite of part 1, waiting after
# the first while the file RUNNER_HOLD names is there. What it prints has the runner's own shape:
# a progress line as each suite ends, then every result line together, a failed suite's FAIL lines
# set under its own (at most FAKE_DETAIL_MAX of them, saying how many were left out), a suite that
# said it was stopped on a busy machine as UNMEASURED, and the suites that printed no result line
# named at the end.
runner_text(){ cat <<'EOS'
#!/usr/bin/env bash
root="${HOOK_TESTS_ROOT:-.}"
if [ -n "${HOOK_TESTS_DEAL:-}" ]; then
  (cd "$root" && find . -name 'test-*.sh' -not -path './.git/*' | sed 's|^\./||' | LC_ALL=C sort) | while IFS= read -r s; do printf '1\t%s\t1\tmeasured\n' "$s"; done
  exit 0
fi
t0=$SECONDS
# The real runner ends every child it still has on every way out, a finish included, with
# lib/kill-tree.sh. Where RUNNER_KILL_TREE names that file this one does the same, and writes
# down in the file RUNNER_KILL_REPORT names what that ended and, beside it, that it ran.
[ -z "${RUNNER_KILL_TREE:-}" ] || trap 'bash "$RUNNER_KILL_TREE" "$$" "$RUNNER_KILL_REPORT"; echo ran >> "$RUNNER_KILL_REPORT.ran"' EXIT
[ -z "${RUNNER_ROOT_LOG:-}" ] || printf '%s\n' "$root" >> "$RUNNER_ROOT_LOG"
# The job the check started it as is its process group, whose first process is not this one.
[ -z "${RUNNER_PID_LOG:-}" ] || ps -o pgid= -p "$$" | tr -d ' ' >> "$RUNNER_PID_LOG"
total="$(awk -F'\t' -v p="$HOOK_TESTS_PART" '$1 == p' "$HOOK_TESTS_DEALT" | grep -c . || true)"
echo "run-all-tests: part $HOOK_TESTS_PART of ${HOOK_TESTS_PARTS:-1}: $total suite(s), as dealt in $HOOK_TESTS_DEALT"
ran=0; failed=0; unmeasured=0; notrun=0; notrun_names=""; table=""; guessed=""; failed_names=""
# The runner's word for a suite it could not measure, kept out of the print below: a suite's source
# is read for a print that begins with it, which is how a suite says a part of itself was not
# measured, and this is the runner's table, which says it of a whole suite.
not_measured="UNMEASURED"
while IFS=$'\t' read -r part s; do
  [ "$part" = "$HOOK_TESTS_PART" ] || continue
  name="$(basename "$s")"
  # A runner whose report is short: a suite runner-leaves-out names is neither run nor counted.
  if [ -f "$root/runner-leaves-out" ] && grep -qxF "$name" "$root/runner-leaves-out"; then continue; fi
  ran=$((ran + 1))
  out="$(bash "$root/$s" 2>&1)"; rc=$?
  sum="$(printf '%s\n' "$out" | sed -n 's/^SUITE-RESULT passed=\([0-9]*\) failed=\([0-9]*\)$/\1 passed, \2 failed/p')"
  stop="$(printf '%s\n' "$out" | sed -n 's/^SUITE-DEADLINE-UNMEASURED //p')"
  echo "run-all-tests progress: $ran of $total suite(s) finished, 0m 1s in, $name exited $rc"
  blind="$(printf '%s\n' "$out" | sed -n 's/^SUITE-UNMEASURED //p')"
  if [ -n "$stop" ]; then
    unmeasured=$((unmeasured + 1)); table+="$(printf '  %s %-34s %s (1s)' "$not_measured" "$name" "$stop")"$'\n'
  elif [ -n "$blind" ]; then
    notrun=$((notrun + 1)); notrun_names="$notrun_names $name"; table+="$(printf '  NOT RUN %-37s %s' "$name" "could not measure: $blind")"$'\n'
  elif [ "$rc" -eq 0 ]; then
    table+="$(printf '  ok    %-38s %-26s (1s)' "$name" "$sum")"$'\n'
  else
    failed=$((failed + 1)); failed_names="$failed_names $name"
    [ -n "$sum" ] || { sum="(no result line, and no tally could be read)"; guessed="$guessed $name"; }
    table+="$(printf '  FAIL  %-38s %-26s (1s)' "$name" "$sum")"$'\n'
    table+="          load average 1.00 on 12 cores"$'\n'
    detail="$(printf '%s\n' "$out" | awk -v max="${FAKE_DETAIL_MAX:-40}" '
      /^ *(FAIL|not ok)/ { n++; if (n <= max) print "          " $0 }
      END { if (n > max) printf "          ...and %d more failure(s), %d line(s) in all, not shown\n", n - max, n - max }')"
    [ -z "$detail" ] || table+="$detail"$'\n'
  fi
  # Held after its first suite, so a run can be met with one suite finished and one to go.
  while [ "$ran" -eq 1 ] && [ -n "${RUNNER_HOLD:-}" ] && [ -e "$RUNNER_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
done < "$HOOK_TESTS_DEALT"
printf '%s' "$table"
[ -z "$guessed" ] || { echo "NO RESULT LINE from:$guessed"; echo "  Their scores were guessed from their prose."; }
# Its total and its exit, as the runner gives them, or as runner-says-ran and runner-exits say for
# a runner whose total or exit disagrees with its report.
said_ran="$(cat "$root/runner-says-ran" 2>/dev/null || echo "$ran")"
[ "$failed" -eq 0 ] || { echo "$failed of $said_ran SUITES FAILED:$failed_names"; exit "$(cat "$root/runner-exits" 2>/dev/null || echo 1)"; }
[ "$unmeasured" -eq 0 ] || { echo "$unmeasured of $ran suite(s) UNMEASURED, so this run did not measure everything it judges"; exit 1; }
[ "$notrun" -eq 0 ] || { echo "$notrun SUITE(S) COULD NOT RUN HERE:$notrun_names"; echo "ALL $((ran - notrun)) SUITES THAT COULD RUN PASSED, and $notrun could not run here"; exit 0; }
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
# What it says of its floor, only when asked: a gate older than claude-config#5161 is never asked
# in a way it answers, and floor-says.txt is absent for it.
[ "${SCANNERS_FLOOR:-}" != 1 ] || [ ! -f "$here/floor-says.txt" ] || cat "$here/floor-says.txt"
EOS
}
# A fixture suite. It fails as many checks as the number in the file beside it named
# <suite>.fails, each named "check <n> of <suite>", or the checks <suite>.names lists one a line
# (@ROOT@ there is the folder the suite is run from). With <suite>.says beside it, it prints that
# file and exits what <suite>.exit holds (1 with none): a suite that crashed, was stopped, or said
# it could not be measured.
suite_text(){ cat <<'EOS'
#!/usr/bin/env bash
me="${BASH_SOURCE[0]}"
if [ -f "$me.says" ]; then cat "$me.says"; exit "$(cat "$me.exit" 2>/dev/null || echo 1)"; fi
n=0
if [ -f "$me.names" ]; then
  here="$(cd "$(dirname "$me")" && pwd -P)"
  while IFS= read -r nm; do
    [ -n "$nm" ] || continue
    n=$((n + 1)); echo "FAIL: ${nm//@ROOT@/$here}"
  done < "$me.names"
else
  want="$(cat "$me.fails" 2>/dev/null || echo 0)"
  while [ "$n" -lt "$want" ]; do n=$((n + 1)); echo "FAIL: check $n of $(basename "$me")"; done
fi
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
    # It writes down the number of its process group as well, which is the job the check started
    # it as.
    printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" "$1" "$2" >> "$DIRECT_LOG"\nps -o pgid= -p "$$" | tr -d " " >> "$DIRECT_LOG.pids"\n[ ! -f direct-fails ]\n' > "$REPO/tools/ci-direct.sh"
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
  export DIRECT_LOG="$W/$1-direct.log"; : > "$DIRECT_LOG"; : > "$DIRECT_LOG.pids"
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
# in_repo <name>: the first file of that name (a find pattern) under the state folder, looked for
# only in the folder of REPO's own key, since another repository's folder can hold the same head.
# Nothing when there is none or the key could not be read.
in_repo(){
  local key
  key="$(bash -c '. "$1"; ar_repo_key "$2"' _ "$DIR/lib/ai-review-common.sh" "$REPO")" || return 0
  [ -n "$key" ] || return 0
  find "$W/state" -type f -path "*/$key/$1" 2>/dev/null | sed -n 1p
}
run(){ OUT="$(bash "$CHECK" --dir "$REPO" "$@" 2>&1)"; RC=$?; }
verdict(){ VOUT="$(PATH="$W/ghbin:$PATH" bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" "$@" 2>&1)"; VRC=$?; }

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

# ---------------------------------------------------------------------------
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
# Written by hand, in the shape the command writes and where it would write it.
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
# The secret the lessons review keeps, which the record is signed under.
secret="$W/state/helper-keys.secret"
if [ -f "$secret" ]; then ok; else bad "the command left no secret to sign under at $secret"; fi
mv "$secret" "$secret.away" 2>/dev/null
verdict
check_eq "with no secret to check a record against, there is no pass" "7" "$VRC"
check "said as that" "no secret" "$VOUT"
mv "$secret.away" "$secret" 2>/dev/null
verdict
check_eq "with the secret back, the pass is read again" "0" "$VRC"

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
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
check "it names the suite that failed, by its path" "FAILED: tests/test-beta.sh:" "$OUT"
check "it ran the suite on the base itself to tell the two apart" "again on origin/main itself" "$OUT"
check "and says the branch is not ready, naming it once more" "is not ready to open. 1 failed: tests/test-beta.sh" "$OUT"
check_not "main is not called red" "MAIN IS RED" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
check "naming the suite" "tests/test-beta.sh" "$VOUT"

# ---------------------------------------------------------------------------
echo "every suite that names a library the branch changes is run, with the rows main added since the branch was cut (claude-config#5422, #5515)"
# The shape of PR 5453: the branch changed a library, main then added rows to a suite reading it
# that the branch's library answers differently, and only the merged head shows the two disagree.
# And the shape of PR 5503: a second suite naming the library, which main never changed, fails on
# the branch's library too, and CI was the first to run it.
# reader_suite <rows>: a suite holding its rows, each of which must be a line of the library.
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
# mk_readers <name>: main holds the library, the suite with no rows and a second suite reading the
# library that main never changes, which passes with main's library and fails with the branch's;
# the branch merges that main in and changes the library.
mk_readers(){
  mk "$1"
  main_moves payload/hooks/lib/widget.sh "answer a"
  main_moves tests/test-widget-rows.sh "$(reader_suite "")"
  main_moves tests/test-widget-other.sh "$(reader_suite "answer a")"
  G fetch -q origin; G merge -q --no-edit origin/main
  printf 'answer b\n' > "$REPO/payload/hooks/lib/widget.sh"; G commit -q -am "the library answers b"
  main_moves tests/test-widget-rows.sh "$(reader_suite "answer a")"
  # It fails if run, so running it would show.
  main_moves tests/test-elsewhere.sh "$(suite_text)"
  main_moves tests/test-elsewhere.sh.fails "1"
}
mk_readers readers
run
check_eq "the check exits 1" "1" "$RC"
check "it runs the two suites that name the library beside the ones the push gate lists" "Running 4 whole repository suites" "$OUT"
check "saying how many it picked, and why" "(2 the push gate lists, 2 more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does, each with every part of its suite where that is run in parts)" "$OUT"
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
# The stand in's deal sets every suite's cost to 1s, not measured, so the four chosen cost 4s.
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

echo "a branch whose fault shows only in part 2 of a suite run in parts does not pass (claude-config#5668)"
split_suite='#!/usr/bin/env bash
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
says="${BASH_SOURCE[0]}.part${SUITE_PART:-1}.says"
if [ -f "$says" ]; then cat "$says"; exit 0; fi
n=0
case "${SUITE_PART:-1}" in
  2) grep -qxF "answer a" "$here/payload/hooks/lib/widget.sh" || { n=1; echo "FAIL: part 2: the row answer a"; } ;;
esac
printf "SUITE-RESULT passed=1 failed=%s\n" "$n"
[ "$n" -eq 0 ]'
split_part='#!/usr/bin/env bash
me="${BASH_SOURCE[0]##*/}"; me="${me#test-split-part}"
SUITE_PART="${me%.sh}" exec bash "$(dirname "${BASH_SOURCE[0]}")/test-split.sh"'
mk_split(){
  mk "$1"
  main_moves payload/hooks/lib/widget.sh "answer a"
  main_moves tests/test-split.sh "$split_suite"
  main_moves tests/test-split-part2.sh "$split_part"
  main_moves tests/test-split-part3.sh "$split_part"
  G fetch -q origin; G checkout -q -B feat/x origin/main
}
widget_answers(){ printf '%s\n' "$@" > "$REPO/payload/hooks/lib/widget.sh"; }
SPLIT_PICKED="more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does, each with every part of its suite where that is run in parts)"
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
printf '%s\n' "$split_part" 'exit 1' > "$REPO/tests/test-split-part3.sh"; G commit -q -am "a line after part 3 hands over"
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
widget_answers "answer a" "answer b"; G commit -q -am "the library answers b too"
cp -RL "$DIR/lib" "$W/lib-short"
printf '%s\n' 'touched_suites_whole(){ awk -F"\t" '"'"'FILENAME == ARGV[1] { if (!($1 in w)) w[$1] = $2; next } ($0 in w) { print $0 "\t" w[$0] }'"'"' "$2" "$3"; }' >> "$W/lib-short/touched-suites.sh"
OUT="$(bash "$W/lib-short/pr-opening-check.sh" --dir "$REPO" 2>&1)"; RC=$?
check "(fixture) a pick that takes a suite's parts one by one runs the suite file alone" "Running 3 whole repository suites" "$OUT"
check_eq "the check exits 1" "1" "$RC"
check "it names the suite and each part that was not run" "FAILED: tests/test-split.sh part 2 of 3 (tests/test-split-part2.sh): it was not among the 3 suites run here, and a suite run in parts passes only when every part of it does" "$OUT"
check "the third as well" "FAILED: tests/test-split.sh part 3 of 3 (tests/test-split-part3.sh): it was not among the 3 suites run here" "$OUT"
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
# The shape of test-merge-helper-sources.sh on PR 5503: the branch changed the suite, no other
# suite names it, and CI was the first to run it on the branch's head.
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
# The shape of PR 5417: a suite that runs other suites by name, the branch changing one of those.
# The branch is cut from the base it holds. The suite it changes is run with them, being a suite
# of the head that the branch changed.
mk suitereaders
runs_all='#!/usr/bin/env bash
# Runs tests/test-walk.sh by name and refuses it where it says forbidden.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
n=0
grep -q forbidden "$here/tests/test-walk.sh" && { n=1; echo "FAIL: tests/test-walk.sh is refused"; }
printf "SUITE-RESULT passed=1 failed=%s\n" "$n"
[ "$n" -eq 0 ]'
# As the drafts suite reaches its suites, through a pattern of their names that no path names.
runs_pattern='#!/usr/bin/env bash
# Refuses each walk suite where it says forbidden.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
n=0
for s in "$here"/tests/test-walk*.sh; do grep -q forbidden "$s" && { n=$((n + 1)); echo "FAIL: $s is refused"; }; done
printf "SUITE-RESULT passed=1 failed=%s\n" "$n"
[ "$n" -eq 0 ]'
main_moves tests/test-runs-all.sh "$runs_all"
main_moves tests/test-runs-pattern.sh "$runs_pattern"
# One that reads every suite through a bare test-*.sh, as the push gate's own suites do: those are
# the gate's to run when a suite changes, so this one fails if run here.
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

echo "with nothing the branch changes read by a suite the gate does not list, only the listed suites run"
mk noreaders
main_moves tests/test-runs-all.sh "$runs_all"
main_moves tests/test-walk.sh "$(suite_text)"
G fetch -q origin; G merge -q --no-edit origin/main
printf 'more\n' >> "$REPO/notes.txt"; G commit -q -am "more notes"
run
check_eq "the check exits 0" "0" "$RC"
check "it ran the two suites the gate lists" "All 2 whole repository suites passed" "$OUT"

# ---------------------------------------------------------------------------
echo "a suite marked to run when a folder changes is run when the branch changes or deletes a file under it, and only then (claude-config#5482)"
# The shape of the head of 2026-12-19: tests/test-mods-shared-parts.sh reads every mod under
# payload/mods without naming the file a branch changes, so neither the gate's listing nor a suite
# naming the file picked it, and CI failed it after the pull request opened. The fixture's mark is
# the real suite's own line where this runs in a checkout, so the line it carries is the one read.
MARK_ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
mark_line='OPENING_CHECK_WHEN_CHANGED="payload/mods/"'
if [ -n "$MARK_ROOT" ] && [ -f "$MARK_ROOT/tests/test-mods-shared-parts.sh" ]; then
  mark_line="$(grep -m 1 -E '^OPENING_CHECK_WHEN_CHANGED=' "$MARK_ROOT/tests/test-mods-shared-parts.sh")"
  check "the real tests/test-mods-shared-parts.sh asks to run when payload/mods changes" 'OPENING_CHECK_WHEN_CHANGED="payload/mods/"' "$mark_line"
fi
# folder_suite <its mark line>: a suite that passes on main and fails, if run, where a file under
# payload/mods, or beside it under a name that begins the same way, says forbidden, or where
# payload/mods/one/old.ts is gone. It fails on the branch alone, so its failure is never main's.
# It names no file under the folder as a whole path, as a suite that reads a whole folder does not,
# so nothing but its mark can pick it.
folder_suite(){ printf '%s\n' '#!/usr/bin/env bash' "$1" \
  'here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"' \
  'n=0' \
  'grep -r -q -s forbidden "$here"/payload/mods* && { n=$((n + 1)); echo "FAIL: a mod says forbidden"; }' \
  '[ -f "$here/payload/mods/one/"old.ts ] || { n=$((n + 1)); echo "FAIL: old.ts is gone"; }' \
  'printf "SUITE-RESULT passed=1 failed=%s\n" "$n"' \
  '[ "$n" -eq 0 ]'; }
# mk_marked <name>: main holds a suite carrying the mark, one whose mark is only in a comment, and a
# file under the folder; the branch is cut from main.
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
check "saying what picked it" "(2 the push gate lists, 1 more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does, each with every part of its suite where that is run in parts)" "$OUT"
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

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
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
# A gate that says both is not believed on the equal line.
printf 'FLOOR-EQUAL 2\nFLOOR-UNSELECTED tests/test-gone.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a gate that says both"
run
check_eq "a difference beside a line saying equal still fails the check" "1" "$RC"
printf 'FLOOR-NOT-JUDGED .claude/scanners-floor.txt names no suite\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a floor that names nothing"
run
check_eq "a floor the head's gate could not judge fails the check, as CI's row fails it" "1" "$RC"
check "under the floor's own name, with the gate's reason" "FAILED: .claude/scanners-floor.txt: the push gate at" "$OUT"
check "the reason in the gate's words" "could not judge it against the suites it lists (.claude/scanners-floor.txt names no suite)" "$OUT"
# A floor word from a gate newer than this check: said as a floor line, and the floor not called equal.
printf 'FLOOR-EQUAL 2\nFLOOR-RENAMED tests/test-alpha.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a gate with a floor word this check does not know"
run
check_eq "a floor line under a word this check does not know does not fail the check" "0" "$RC"
check "it is said as a floor line this check cannot read, in full" "says of its floor a line this check cannot read (FLOOR-RENAMED tests/test-alpha.sh)" "$OUT"
check "and the floor is said not judged here" "was not judged against the listing" "$OUT"
check_not "the floor is not called equal beside it" "The floor names exactly" "$OUT"
check_not "and the line is not read as a listing of a suite" "under FLOOR-RENAMED" "$OUT"
check "what runs is what the gate lists" "All 2 whole repository suites passed" "$OUT"

# ---------------------------------------------------------------------------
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
# The branch adds a difference of its own to the one main holds.
printf 'FLOOR-UNNAMED tests/test-new.sh\nFLOOR-UNSELECTED tests/test-gone.sh\n' > "$REPO/floor-says.txt"; G add -A; G commit -q -m "a difference of the branch's own"
run
check_eq "a difference the branch adds to main's fails the check" "1" "$RC"
check "saying which part main holds too" "origin/main itself (" "$OUT"
check "by its line, the rest being the branch's" "holds part of it too (add tests/test-new.sh); the rest is this branch's" "$OUT"
check_not "and main is not called red for it" "MAIN IS RED" "$OUT"

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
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
echo "a job is judged by the exit it gave, even where the shell no longer holds that exit when it is waited on"
# The shell drops a finished job's exit once it starts another process under the job's number,
# and its wait then says the number is not a child of this shell and returns 127 (claude-config#5345).
# Here wait is a function, read from the file BASH_ENV names, that does the same to the job
# LOSE_EXIT_OF names, direct (a workflow's script) or runner, every time: it collects the job first,
# so the wait the check makes finds nothing. With LOSE_EXIT_TOO it also removes the exit the job
# wrote down for itself, so nothing anywhere says what the job exited with. With LOSE_EXIT_TOO=zero
# it removes that record and returns 0 saying nothing, as a wait on the number does once the shell
# has handed it to another of its background jobs that exited 0. Each job it did this to is written
# to LOSE_EXIT_LOG.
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
lose_run(){   # $1 = direct or runner, $2 = too, zero or nothing -> OUT, RC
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
  # Held by a process that is running, this suite, and ten minutes old (in days): its age is no
  # reason to take it from a holder that is still there.
  printf '%s\n' "$$" > "$lock"; aged "$lock" "0.007"
  OUT="$(PR_OPENING_CHECK_LOCK_SECONDS=2 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
  check_eq "with the lock held by a process still running, however long ago it took it, the run exits 2" "2" "$RC"
  check "saying another run holds it" "holds the lock on its record" "$OUT"
  check_not "and it ran nothing" "STARTED" "$OUT"
  check_eq "the lock is left as its holder made it" "$$" "$(cat "$lock" 2>/dev/null)"
  # Left by a process that has gone: only a run that died between reading the record and writing it leaves one.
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
# Each of these runs makes its clone under a temp folder of its own, so the runner it started is
# found by that folder's name: the runner is the clone's, and no other process names the folder.
mkdir -p "$W/t-late" "$W/t-killed" "$W/t-killed2" "$W/t-next" "$W/t-signaled"
OUT="$(TMPDIR="$W/t-late" PR_OPENING_CHECK_DEADLINE_SECONDS=1 bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "the check exits 1" "1" "$RC"
check "it says it stopped at its bound, and what it was waiting on" "STOPPED after 1s, the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on the whole repository suites" "$OUT"
check "and that nothing counts as passed" "not one check is counted as passed" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
# Read the moment the check returns: the runner is held and would outlive it by the whole hang
# bound if the check had not stopped it.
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
# The runner is held throughout, so it ends only if something stops it.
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
# Every signal here goes to a stand in that writes it down and sends nothing, so a version that
# would signal the wrong group fails these rows without doing it. Its looks (kill -0) are real.
mk groups
g_head="$(G rev-parse HEAD)"
g_key="$(bash -c '. "$1"; ar_repo_key "$2"' _ "$DIR/lib/ai-review-common.sh" "$REPO")"
# The stand in. A look is real and says what the shell says, but for a number the file KILL_DENY
# names, which it answers as a process this user may not signal. Anything else is written to
# KILL_LOG and not sent, with two things a row may ask for: the process the file KILL_FIRST_GOES
# names, one of this suite's own, is killed and waited out, once, when something is first asked to
# end, and a signal to a number the file KILL_SEND_ONLY names is sent as well, so a job a row left
# running for the check to stop is stopped.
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
# A record of a run that has gone, signed as the command signs one. $1 = when that run started;
# the group lines come on stdin.
left(){
  { printf 'state\trunning\nbranch\tfeat/x\nbase\tmain\t%s\nstarted\t%s\nended\t%s\npid\t99999999\tMon Jan  1 00:00:00 2001\n' "$(G rev-parse origin/main)" "$1" "$1"; cat; } \
    | bash -c '. "$1"; ar_opening_pass_record "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$g_key" "$g_head" \
    || bad "the fixture's record could not be written through the library's recorder"
}
g_verdict(){ : > "$KILL_LOG"; VOUT="$(PR_OPENING_CHECK_KILL="$W/bin/kill-log" PR_OPENING_CHECK_SLEEP=true bash "$CHECK" verdict --dir "$REPO" --sha "$g_head" 2>&1)"; VRC=$?; }
signaled(){ grep -c -x -E -- "-(TERM|KILL) -- -$1" "$KILL_LOG" 2>/dev/null || true; }
own_group="$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')"
if [ -n "$own_group" ]; then ok; else bad "ps did not say which process group this suite is in, so the row on the reader's own group was not measured"; fi
# A group of this suite's own making whose first process is alive: one a record may name.
perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' /bin/sleep 300 &
ctl=$!
hang_wait '[ "$(ps -o pgid= -p "$ctl" 2>/dev/null | tr -d " ")" = "$ctl" ]' || bad "the fixture's process never became the first of a group of its own"
# And one whose first process has gone, leaving a member behind.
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
# Older than a run's own deadline and ten minutes more, read from the command.
g_deadline="$(sed -n 's/^DEADLINE="\$(num_or "\${PR_OPENING_CHECK_DEADLINE_SECONDS:-}" \([0-9][0-9]*\))"$/\1/p' "$CHECK")"
if [ -n "$g_deadline" ]; then ok; else bad "the command's deadline could not be read from it, so the age below is a guess"; fi
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(( $(date +%s) - ${g_deadline:-1800} - 660 ))"
g_verdict
check_eq "a group with no first process is left alone once the run that named it is older than any run lasts" "0" "$(signaled "$orphan")"
check_eq "and the verdict is still stopped without finishing" "5" "$VRC"
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(( $(date +%s) + 86400 ))"
g_verdict
check_eq "nor is one signaled for a record stamped later than now" "0" "$(signaled "$orphan")"
# The same group, its run begun a moment ago, with the look at its first process answered as a
# process this user may not signal: that is not a group with no first process.
printf '%s\n' "$orphan" > "$W/kill.deny"
printf 'group\t%s\tMon Jan  1 00:00:00 2001\n' "$orphan" | left "$(date +%s)"
KILL_DENY="$W/kill.deny" g_verdict
check_eq "a group whose first process could not be looked at is not read as one with none" "0" "$(signaled "$orphan")"
check_eq "and the verdict is still stopped without finishing" "5" "$VRC"

echo "each group is looked at again just before it is killed, and one that changed since it was asked to end is left"
# A group with its first process and a member. The first process is started by a shell that ends
# at once, so when it is killed nothing holds its number as a process waiting to be collected.
led_group(){   # $1 = the file its first process's number is written to
  ( perl -e 'setpgrp(0, 0); my $c = fork(); if (defined $c && $c == 0) { exec @ARGV or exit 127 } sleep 300' /bin/sleep 300 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$1" ) </dev/null >/dev/null 2>&1
}
killed_count(){ grep -c -x -- "-KILL -- -$1" "$KILL_LOG" 2>/dev/null || true; }
asked_count(){ grep -c -x -- "-TERM -- -$1" "$KILL_LOG" 2>/dev/null || true; }
# What the stand in does as the group is asked to end: its first process goes, the member stays.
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
# A second stand in, in front of the first, for the rows below. A look at a process the file
# KILL_GONE names is answered as no such process, and at one KILL_THERE names as a process that is
# running, so a row can leave a group's number as the one thing left to refuse it by. And once
# something is first asked to end, the member the file KILL_TURNS names (its second line) is made
# to start another and end, by the file its first line names. Everything is passed on.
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
# A group whose member is replaced as it is asked to end: the member starts another process and
# ends once the file it waits for is there, so what is left in the group was never seen in it.
turn_group(){   # $1 = the file its first process's number is written to, $2 = the file its member waits for, $3 = the file the member's number is written to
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
# Each record's run began a moment ago, and the look at the group's first process is answered for
# the row, so neither the look nor the record's age is what refuses the group. A signal the check
# sends here is written down and not sent.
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
# The shell collects a job the moment it ends, and from then its number is free for any process.
# Every signal goes to the stand in, which sends only those to the runner this row leaves held.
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
# The workflow's script and a suite each start a process that outlives them. Every signal the run
# itself sends goes to the stand in, which sends none of them here, so whatever stops the two is
# not a signal to a number the run kept. The script ends as the file leaves-exit says, and what it
# leaves does not end when asked where the file leaves-deaf is there.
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
# left_gone <file> <what>: the process the file's first line names has gone, or a failure naming it.
# One still there is ended here, so a row that fails leaves nothing running.
left_gone(){
  left_pid="$(sed -n 1p "$1" 2>/dev/null)"
  if [ -n "$left_pid" ]; then ok; else bad "$2 never wrote the number of the process it left, so the row on it measured nothing"; return; fi
  if hang_wait '! kill -0 "$left_pid" 2>/dev/null'; then ok; else bad "the process $2 left running in its group was still running after it ended"; kill -KILL "$left_pid" 2>/dev/null; fi
}
# The runner ends its own children on its way out as the real one does, with the real
# lib/kill-tree.sh: a watcher that was the runner's child would be ended there, before the runner
# had ended, and what the suite left would live on.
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
# leaves_failed <what>: a run of a head whose workflow script fails and leaves a process. The
# runner is held until the script's group holds nothing, its watcher included, so the script's
# output is read only after the watcher has written its last line to it. Sets OUT, RC and
# leaves_failed_script, the script's number.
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
# The script has ended and the runner is held, so the run is still going when what the script left
# is looked for: it is stopped when its job ends, not when the run does.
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
passed_line="$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check "its PASSED line says the lessons review did not finish, and that the merge gate asks for it again" "its whole repository checks passed. Its lessons review did not finish, so the merge gate asks for it again. The pass is recorded for" "$passed_line"
check_not "and no line of that run calls the review done" "its lessons review is done" "$OUT"
rm -f "$W/review-rc" "$W/review-said" "$W/review-status"
run
check_eq "the same head with a review that passed exits 0" "0" "$RC"
check "and only then is the review said to be done" "its whole repository checks passed and its lessons review is done. The pass is recorded for" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_not "with nothing said of a review that did not finish" "did not finish" "$OUT"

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
check "its PASSED line says the lessons review is done" "and its lessons review is done. This repository has no whole repository checks, so none was run." "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
printf '1\n' > "$W/review-rc"; printf 'failed\n' > "$W/review-status"
run
check_eq "there too, a review that did not finish as a review is not held" "0" "$RC"
check "and its PASSED line says the review did not finish and that the merge gate asks for it again" "). Its lessons review did not finish, so the merge gate asks for it again. This repository has no whole repository checks, so none was run." "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_not "and no line of that run calls the review done" "its lessons review is done" "$OUT"
rm -f "$W/review-rc" "$W/review-status"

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

echo "lib/ci-direct-checks.py --dispatch reads which pull request workflows can be started by hand (#5640)"
P="$W/plan-fixture"; mkdir -p "$P/.github/workflows"
cat > "$P/.github/workflows/ci.yml" <<'YML'
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main, 'release/**']
  workflow_dispatch:
    inputs:
      ahead:
        type: boolean
        default: false
jobs: {}
YML
cat > "$P/.github/workflows/db.yml" <<'YML'
"on":
  pull_request:
    paths:
      - "db/**"
      - '!db/notes/**'
      - "**/migrate-*.sql"
  schedule:
    - cron: "40 7 * * *"   # nightly
  workflow_dispatch:
jobs: {}
YML
cat > "$P/.github/workflows/docs.yml" <<'YML'
on:
  pull_request:
    paths-ignore: ['docs/**', '*.md']
  workflow_dispatch:
jobs: {}
YML
printf 'on: [push, pull_request]\njobs: {}\n' > "$P/.github/workflows/lint.yml"
printf 'on:\n  workflow_dispatch:\n  schedule:\n    - cron: "0 8 * * *"\njobs:\n  a:\n    steps:\n      - run: echo pull_request\n' > "$P/.github/workflows/nightly.yml"
printf 'on:\n  pull_request_target:\n  workflow_dispatch:\njobs: {}\n' > "$P/.github/workflows/target.yml"
printf 'on:\n  - pull_request\n  - workflow_dispatch\njobs: {}\n' > "$P/.github/workflows/list.yaml"
got="$(python3 "$DIRECT" --dispatch "$P" 2>&1)"; drc=$?
check_eq "asked with no base and no changes, every workflow a pull request and a hand start both run is one to run, and one with no hand start is named" \
  $'0:run\tci.yml\t\nrun\tdb.yml\t\nrun\tdocs.yml\t\nunstartable\tlint.yml\t\nrun\tlist.yaml\t' "$drc:$got"
got="$(printf 'src/app.ts\nREADME.md\n' | python3 "$DIRECT" --dispatch "$P" --base main --changed - 2>&1)"
check "a workflow whose paths none of the changes match is skipped, with why" $'skip\tdb.yml\tits pull_request trigger names paths, and none of this branch'"'"'s changes match them' "$got"
check "one whose ignored paths leave a changed file over is run" $'run\tdocs.yml\t' "$got"
check "and one whose branches hold the base is run" $'run\tci.yml\t' "$got"
got="$(printf 'db/notes/a.md\n' | python3 "$DIRECT" --dispatch "$P" --base release/2 --changed - 2>&1)"
check "a path a later ! pattern takes back out does not match" $'skip\tdb.yml\t' "$got"
check "a base a ** pattern holds is run" $'run\tci.yml\t' "$got"
got="$(printf 'docs/x.md\nREADME.md\n' | python3 "$DIRECT" --dispatch "$P" --base main --changed - 2>&1)"
check "a branch every changed file of which is ignored is skipped" $'skip\tdocs.yml\tits pull_request trigger ignores paths, and every one of this branch'"'"'s changes is among them' "$got"
got="$(printf 'tools/db/migrate-12.sql\n' | python3 "$DIRECT" --dispatch "$P" --base develop --changed - 2>&1)"
check "a base its branches do not hold is skipped, naming the base" $'skip\tci.yml\tits pull_request trigger names branches, and develop is not among them' "$got"
check "a path **/ matches at any depth" $'run\tdb.yml\t' "$got"
got="$(python3 "$DIRECT" --dispatch "$W/no-such-folder" 2>&1)"; drc=$?
check_eq "a folder with no workflows lists nothing to start and exits 0" "0:" "$drc:$got"
got="$(python3 "$DIRECT" --dispatch 2>&1)"; drc=$?
check_eq "asked wrongly it exits 2" "2" "$drc"

Q="$W/plan-odd"; mkdir -p "$Q/.github/workflows"
printf 'on:  # what starts it\n  pull_request:\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/comment.yml"
printf 'on: [\n  pull_request,\n  workflow_dispatch ]\njobs: {}\n' > "$Q/.github/workflows/twoline.yml"
printf 'on:\n  pull_request:\n    types: [closed]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/closed.yml"
printf 'on:\n  pull_request:\n    types:\n      - labeled\n      - unlabeled\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/labeled.yml"
printf 'on:\n  pull_request:\n    types: [opened, synchronize, reopened]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/opened.yml"
printf 'on:\n  pull_request:\n    paths-ignore: ["[z-a]x"]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/badignore.yml"
printf 'on:\n  pull_request:\n    paths: ["[z-a]x"]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/badpaths.yml"
got="$(python3 "$DIRECT" --dispatch "$Q" 2>&1)"
check "a trigger line that ends in a comment is still read" $'run\tcomment.yml\t' "$got"
check "a list of triggers written over two lines is still read" $'run\ttwoline.yml\t' "$got"
check "a workflow whose types leave opening out is not one opening a pull request starts" $'skip\tclosed.yml\tits pull_request trigger names types, and opened is not among them' "$got"
check "the same for types written one a line" $'skip\tlabeled.yml\tits pull_request trigger names types, and opened is not among them' "$got"
check "one whose types name opening is run" $'run\topened.yml\t' "$got"
printf "on:\n  pull_request:\n    paths: ['db/**',\n            'src/**']\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/flowlines.yml"
printf "on:\n  pull_request:\n    paths: [ 'src/[ab]/**',   # the two halves\n      'lib/**' ]\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/flowclass.yml"
printf 'on:\n  pull_request:\n    types: [labeled,\n      opened]\n    branches:\n      - main\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/flowtypes.yml"
got="$(printf 'src/app.ts\n' | python3 "$DIRECT" --dispatch "$Q" --base main --changed - 2>&1)"
check "a list of paths written over two lines keeps the second line's entries, so a change they match starts the workflow" $'run\tflowlines.yml\t' "$got"
check "a list of types written over two lines keeps them too" $'run\tflowtypes.yml\t' "$got"
check "a list over two lines none of whose entries match the change skips the workflow" $'skip\tflowclass.yml\tits pull_request trigger names paths' "$got"
got="$(printf 'lib/x.py\n' | python3 "$DIRECT" --dispatch "$Q" --base develop --changed - 2>&1)"
check "a pattern holding a ] does not end a list that goes on to the next line" $'run\tflowclass.yml\t' "$got"
check "a path no line of the list matches still skips the workflow" $'skip\tflowlines.yml\tits pull_request trigger names paths' "$got"
check "and the key after a list over two lines still decides" $'skip\tflowtypes.yml\tits pull_request trigger names branches, and develop is not among them' "$got"
printf "on:\n  pull_request:\n    paths-ignore: ['docs/**',\n      '*.md']\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/ignlines.yml"
printf "on:\n  pull_request:\n    branches: [main,\n      'release/**']\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/brlines.yml"
got="$(printf 'docs/x.md\nREADME.md\n' | python3 "$DIRECT" --dispatch "$Q" --base release/2 --changed - 2>&1)"
check "ignored paths written over two lines are all read: a branch every change of which is among them is skipped, as GitHub would not start it" $'skip\tignlines.yml\tits pull_request trigger ignores paths, and every one of this branch'"'"'s changes is among them' "$got"
check "branches written over two lines are all read: a base the second line holds is run" $'run\tbrlines.yml\t' "$got"
got="$(printf 'docs/x.md\nsrc/a.ts\n' | python3 "$DIRECT" --dispatch "$Q" --base develop --changed - 2>&1)"
check "a change no line of the ignored paths holds still runs the workflow" $'run\tignlines.yml\t' "$got"
check "and a base no line of the branches holds still skips it" $'skip\tbrlines.yml\tits pull_request trigger names branches, and develop is not among them' "$got"
got="$(printf 'a.txt\n' | python3 "$DIRECT" --dispatch "$Q" --base main --changed - 2>&1)"
check "an ignored path pattern that cannot be read ignores nothing, so the workflow is run" $'run\tbadignore.yml\t' "$got"
check "and a path pattern that cannot be read is taken as matching, so the workflow is run" $'run\tbadpaths.yml\t' "$got"

mkdir -p "$W/ghbin"
cat > "$W/ghbin/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_DIR/calls"
case "$1 ${2:-}" in
  "auth status") cat "$GH_DIR/auth-status" 2>/dev/null; exit 0 ;;
  "auth token") [ ! -f "$GH_DIR/token-sleep" ] || sleep "$(cat "$GH_DIR/token-sleep")"; printf 'token-of-%s\n' "$4"; exit 0 ;;
esac
if [ -f "$GH_DIR/only-account" ] && [ "${GH_TOKEN:-}" != "token-of-$(cat "$GH_DIR/only-account")" ]; then
  echo "gh: Not Found (HTTP 404)" >&2; exit 1
fi
[ ! -f "$GH_DIR/gh-sleep" ] || sleep "$(cat "$GH_DIR/gh-sleep")"
case "$1 ${2:-}" in
  "api repos/acme/widget")
    if [ -f "$GH_DIR/probe-fails" ]; then cat "$GH_DIR/probe-fails" >&2; exit 1; fi
    if [ -f "$GH_DIR/probe-fails-once" ]; then cat "$GH_DIR/probe-fails-once" >&2; rm -f "$GH_DIR/probe-fails-once"; exit 1; fi
    printf '{"full_name":"acme/widget","default_branch":"%s"}\n' "$(cat "$GH_DIR/default-branch" 2>/dev/null || echo main)"; exit 0 ;;
  "api repos/acme/widget/contents/.github/workflows?ref="*)
    if [ -f "$GH_DIR/contents-fails" ]; then cat "$GH_DIR/contents-fails" >&2; exit 1; fi
    [ ! -f "$GH_DIR/contents-empty" ] || exit 0
    names="$(git --git-dir="$GH_ORIGIN" ls-tree --name-only "refs/heads/${2##*ref=}:.github/workflows" 2>/dev/null)" || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    printf '%s\n' "$names" | jq -R -s -c 'split("\n") | map(select(length > 0) | {name: ., type: "file"})'; exit 0 ;;
  "api "*"/jobs"*) cat "$GH_DIR/jobs.json" 2>/dev/null || printf '{"jobs":[]}\n'; exit 0 ;;
esac
echo "gh stand in: no answer for: $*" >&2; exit 9
EOS
cat > "$W/bin/ahead" <<'EOS'
#!/usr/bin/env bash
[ "${1:-}" != declares-ahead ] || exec bash "$REAL_AHEAD" "$@"
printf '%s\n' "$*" >> "$GH_DIR/ahead-calls"
[ -z "${GH_TOKEN:-}" ] || printf '%s\t%s\n' "$GH_TOKEN" "$1" >> "$GH_DIR/asked-as"
case "${1:-}" in
  sweep) cat "$GH_DIR/sweep" 2>/dev/null || printf 'sweep: clean calls=0\n'; exit 0 ;;
  opening)
    n=$(( $(cat "$GH_DIR/looks" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$GH_DIR/looks"
    [ ! -f "$GH_DIR/ahead-sleep" ] || sleep "$(cat "$GH_DIR/ahead-sleep")"
    [ ! -f "$GH_DIR/ahead-exit.$n" ] || exit "$(cat "$GH_DIR/ahead-exit.$n")"
    if [ -f "$GH_DIR/ahead.$n" ]; then cat "$GH_DIR/ahead.$n"; else cat "$GH_DIR/ahead" 2>/dev/null; fi
    exit 0 ;;
esac
exit 9
EOS
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "$GH_DIR/sleeps"\n' > "$W/bin/vsleep"
printf '#!/usr/bin/env bash\nawk -v t="$VCLOCK_BASE" '"'"'{ t += $1 } END { printf "%%d\\n", t }'"'"' "$GH_DIR/sleeps"\n' > "$W/bin/vclock"
chmod +x "$W/ghbin/gh" "$W/bin/ahead" "$W/bin/vsleep" "$W/bin/vclock"
export REAL_AHEAD="$DIR/lib/merge-ahead.sh"
ci_workflow(){ printf 'name: CI\non:\n  push:\n    branches: [main]\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\n        default: false\njobs: {}\n'; }
ci_workflow_plain(){ printf 'name: CI\non:\n  pull_request:\n  workflow_dispatch:\njobs: {}\n'; }
ci_workflow_paths(){ printf 'name: DB\non:\n  pull_request:\n    paths: ["db/**"]\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\njobs: {}\n'; }
mk_ci(){
  mk "$1" bare
  mkdir -p "$REPO/.github/workflows"
  ci_workflow > "$REPO/.github/workflows/ci.yml"
  G add -A; G commit -q -m "its workflows"
  G remote set-url origin https://github.com/acme/widget.git
  G config "url.$ORIGIN.insteadOf" https://github.com/acme/widget.git
  GH_DIR="$W/$1-gh"; mkdir -p "$GH_DIR"; : > "$GH_DIR/calls"; : > "$GH_DIR/sleeps"; : > "$GH_DIR/ahead-calls"
  export GH_DIR VCLOCK_BASE; VCLOCK_BASE="$(date +%s)"
  export GH_ORIGIN="$ORIGIN"
  export GH_POLL_STATE_DIR="$W/$1-ghpoll" GH_ALLOWANCE_STATE_DIR="$W/$1-gha" GHA_RUN="t$1"
  on_base
}
on_base(){
  G push -q origin HEAD:main 2>/dev/null
  printf 'more\n' >> "$REPO/notes.txt"; G commit -q -am "more work"
  HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
}
answer(){ printf 'opening: %s calls=3\n' "$1"; }
ci_run(){
  OUT="$(PATH="$W/ghbin:$PATH" CLAUDE_CODE_SESSION_ID=t5640 GH_ALLOWANCE_SLEEP="$W/bin/vsleep" PR_OPENING_CHECK_AHEAD="${AHEAD_IS:-$W/bin/ahead}" \
    PR_OPENING_CHECK_SLEEP="$W/bin/vsleep" PR_OPENING_CHECK_CLOCK="$W/bin/vclock" bash "$CHECK" --dir "$REPO" "$@" 2>&1)"; RC=$?
}
starts(){ grep -c '^opening ' "$GH_DIR/ahead-calls" || true; }
slept(){ awk '{ t += $1 } END { printf "%d\n", t }' "$GH_DIR/sleeps"; }

echo "R1 where a repository has no suites and its CI takes the merge line's ahead start, a head needs a pass (#5640)"
mk_ci ci
verdict
check_eq "R1 before any run, the verdict is that no check has run, never that none is needed" "4" "$VRC"
check "R1 naming the command to run" "lib/pr-opening-check.sh --dir" "$VOUT"
ci_run
check_eq "a head origin does not hold is not checked" "2" "$RC"
check "it says origin does not hold the head" "origin has no branch feat/x" "$OUT"
check "and the push that puts it there" "push origin HEAD:feat/x" "$OUT"
check_eq "and asks the merge line for nothing" "0" "$(starts)"
check_eq "the check itself pushed nothing" "" "$(git --git-dir="$ORIGIN" rev-parse --verify -q refs/heads/feat/x 2>/dev/null)"
verdict
check_eq "R1 and nothing is recorded as passed" "4" "$VRC"

G push -q origin HEAD:feat/x 2>/dev/null
answer "started branch=merge-line/abc run=pending prev=none runs=" > "$GH_DIR/ahead.1"
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=queued" > "$GH_DIR/ahead.2"
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=in_progress" > "$GH_DIR/ahead.3"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
wall_begin opening-waits-injected
ci_run
wall_within 30 60; waits_rc=$?
check_eq "once origin holds the head and its ahead run passes, the check exits 0" "0" "$RC"
check "it says what runs" "this repository's own CI (ci.yml), on origin/main plus $SHORT_NOW as the merge line starts it, and the lessons review" "$OUT"
check "it asks the merge line's own script for the run of the base plus the exact head" "opening --repo acme/widget --base main --head $HEAD_NOW --workflows ci.yml --pid " "$(cat "$GH_DIR/ahead-calls")"
check "a run not listed yet is waited on" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml (started, no run listed yet)" "$OUT"
check "a run still queued is waited on, never passed" "ci.yml run 601 (queued)" "$OUT"
check "it says the run is still going while it is" "ci.yml run 601 (in_progress)" "$OUT"
check "its PASSED line names the workflow and the run that passed" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 601)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_eq "it asked four times, and never after the pass" "4" "$(starts)"
check "the opening trees earlier checks left are swept the merge line's way, once this one is held" "sweep --repo acme/widget --now " "$(sed -n 2p "$GH_DIR/ahead-calls")"
check "and only those, never the line's own" " --only opening" "$(grep '^sweep ' "$GH_DIR/ahead-calls")"
check_eq "one sweep in the whole run" "1" "$(grep -c '^sweep ' "$GH_DIR/ahead-calls")"
check_not "no workflow is started on the pull request's own branch" "workflow run" "$(cat "$GH_DIR/calls")"
[ "$(slept)" -ge 60 ] && ok || bad "the waits between looks went through the sleep it was handed (asked for $(slept)s in all)"
[ "$waits_rc" = 0 ] && ok || bad "no wait on GitHub was a real one (the run $WALL_SAID)"
[ -f "$GH_POLL_STATE_DIR/t5640/polls" ] && ok || bad "each look was counted against the session's looks a minute (lib/gh-poll.sh)"
verdict
check_eq "R1 the verdict is then a pass" "0" "$VRC"
calls_before="$(wc -l < "$GH_DIR/ahead-calls")"; gh_before="$(wc -l < "$GH_DIR/calls")"
ci_run
check_eq "a second run of a head that passed exits 0" "0" "$RC"
check "saying its CI is not run again" "CI already passed on $SHORT_NOW" "$OUT"
check_eq "and asks the merge line nothing" "$calls_before" "$(wc -l < "$GH_DIR/ahead-calls")"
check_eq "and GitHub only which workflows its default branch holds" $'api repos/acme/widget\napi repos/acme/widget/contents/.github/workflows?ref=main' "$(tail -n +$(( gh_before + 1 )) "$GH_DIR/calls")"

echo "R2 only a run read as passed for the exact commit passes; every other answer holds the opening by the workflow's name (#5640)"
for kind in neutral skipped timed_out stale action_required startup_failure; do
  mk_ci "ci-$kind"; G push -q origin HEAD:feat/x 2>/dev/null
  printf 'opening: failed run=601 url=u runs=ci.yml=601=%s calls=3 job=unit\n' "$kind" > "$GH_DIR/ahead"
  ci_run
  check_eq "R2 a run that ended as $kind is not a pass" "1" "$RC"
  check "R2 it is named by the workflow, with how it ended" "FAILED: ci.yml: run 601 of origin/main plus $SHORT_NOW ended as $kind" "$OUT"
done
mk_ci ci-canceled; G push -q origin HEAD:feat/x 2>/dev/null
answer "canceled run=601 url=u runs=ci.yml=601=cancelled" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a canceled run is not a pass" "1" "$RC"
check "R2 a canceled run the merge line's script reads is failed, named by the workflow: one a sweep of this Mac canceled is never read" "FAILED: ci.yml: run 601 of origin/main plus $SHORT_NOW ended as cancelled" "$OUT"
check "R2 saying that a job killed by its own time limit ends this way" "GitHub ends a run as cancelled when a job outgrows its own time limit" "$OUT"
check_not "R2 and it does not say the workflow will be started again" "it starts the workflow again on that tree" "$OUT"
check_not "R2 and nothing says it passed" "PASSED" "$OUT"
verdict
check_eq "R2 the verdict is a failure" "1" "$VRC"
check "R2 naming the workflow" "ci.yml: run 601" "$VOUT"

mk_ci ci-mixed; G push -q origin HEAD:feat/x 2>/dev/null
answer "failed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer that says failed while every run it names passed is not a pass" "1" "$RC"
check "R2 and is said as not read" "NOT READ: ci.yml: the merge line answered failed and named no run that did not pass" "$OUT"
mk_ci ci-mixed2; G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=failure" > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer that says passed while a run it names failed is not a pass" "1" "$RC"
check "R2 and the run is named as failed" "FAILED: ci.yml: run 601 of origin/main plus $SHORT_NOW ended as failure" "$OUT"
mk_ci ci-norun; G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=other.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer that says passed and names no run of the workflow is not a pass" "1" "$RC"
check "R2 and the workflow is named" "NOT READ: ci.yml: the merge line's answer names no run of it" "$OUT"
mk_ci ci-odd; G push -q origin HEAD:feat/x 2>/dev/null
printf 'opening: passed-ish run=601\n' > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer the check does not know is never read as a pass" "1" "$RC"
check "R2 it is said as not read, by the workflow's name" "NOT READ: ci.yml: the merge line's script gave no answer this check could read on 3 looks in a row" "$OUT"
mk_ci ci-crash; G push -q origin HEAD:feat/x 2>/dev/null
for n in 1 2 3; do printf '2\n' > "$GH_DIR/ahead-exit.$n"; done
ci_run
check_eq "R2 a script that failed is not a pass" "1" "$RC"
check "R2 with its exit" "it exited 2" "$OUT"
mk_ci ci-unanswered; G push -q origin HEAD:feat/x 2>/dev/null
answer "unreadable api-error dispatch of ci.yml on merge-line/abc (422)" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a start GitHub refuses is not a pass" "1" "$RC"
check "R2 it is named by the workflow, with what GitHub was asked and its status" "NOT READ: ci.yml: GitHub did not answer the merge line's calls on 3 looks in a row (api-error dispatch of ci.yml on merge-line/abc (422))" "$OUT"
check_eq "R2 after three looks and no more" "3" "$(starts)"
mk_ci ci-address; G push -q origin HEAD:feat/x 2>/dev/null
G remote set-url origin ssh://git@github.com/acme/widget.git; G config "url.$ORIGIN.insteadOf" ssh://git@github.com/acme/widget.git
ci_run
check_eq "R2 an origin address that names no repository this check can read is not a pass" "1" "$RC"
check "R2 and the hold names the workflow and the shapes read" "NOT READ: ci.yml: origin's address in $REPO names no GitHub repository as <owner>/<name> (the shapes read are git@github.com:<owner>/<name> and https://github.com/<owner>/<name>)" "$OUT"
check_eq "R2 with nothing asked of the merge line" "0" "$(starts)"
mk_ci ci-recovers; G push -q origin HEAD:feat/x 2>/dev/null
answer "unreadable api-error main" > "$GH_DIR/ahead.1"; answer "unreadable api-error main" > "$GH_DIR/ahead.2"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "two looks GitHub did not answer, then a pass, is a pass" "0" "$RC"

mk_ci ci-floor; G push -q origin HEAD:feat/x 2>/dev/null
answer "unreadable allowance-floor" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a look stopped for the allowance kept for merges is not a pass" "1" "$RC"
check "R2 it is named by the workflow, as the allowance" "NOT READ: ci.yml: the look at GitHub was stopped for the allowance kept for merges" "$OUT"
check_eq "R2 and it is not asked again in that run" "1" "$(starts)"
mk_ci ci-probefloor; G push -q origin HEAD:feat/x 2>/dev/null
mkdir -p "$GH_ALLOWANCE_STATE_DIR"; printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.$GHA_RUN"
ci_run
check_eq "R2 a first look stopped for the allowance kept for merges is not a pass" "1" "$RC"
check "R2 it is named by the workflow, with what the allowance said" "NOT READ: ci.yml: the look at GitHub was stopped for the allowance kept for merges (" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"
check_eq "R2 nor GitHub" "" "$(cat "$GH_DIR/calls")"
mk_ci ci-conflict; G push -q origin HEAD:feat/x 2>/dev/null
answer "conflict branch=merge-line/abc" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a head that does not merge with the base as GitHub holds it is not a pass" "1" "$RC"
check "R2 named by the workflow, with what to do" "NOT READ: ci.yml: origin/main as GitHub holds it now and $SHORT_NOW do not merge" "$OUT"
mk_ci ci-off; G push -q origin HEAD:feat/x 2>/dev/null
answer "off off-file" > "$GH_DIR/ahead"
ci_run
check_eq "R2 with the merge line switched off on this Mac, nothing is started and nothing passes" "1" "$RC"
check "R2 and it says which file switches it off" "NOT READ: ci.yml: the merge line is switched off on this Mac" "$OUT"
check_eq "R2 and no sweep is asked for while the line is off, so nothing is written to GitHub" "0" "$(grep -c '^sweep ' "$GH_DIR/ahead-calls" || true)"

echo "R2 a call that does not answer is stopped at its bound, and holds the opening by name (#5640)"
mk_ci ci-hang; G push -q origin HEAD:feat/x 2>/dev/null
printf '5\n' > "$GH_DIR/ahead-sleep"
PR_OPENING_CHECK_CALL_SECONDS=1 ci_run
check_eq "R2 an opening call that never answers is not a pass" "1" "$RC"
check "R2 it is stopped at the bound, and named with the bound" "NOT READ: ci.yml: lib/merge-ahead.sh opening did not answer within 1s and was stopped" "$OUT"
check_eq "R2 and it is not asked again in that run" "1" "$(starts)"
mk_ci ci-ghhang; G push -q origin HEAD:feat/x 2>/dev/null
printf '5\n' > "$GH_DIR/gh-sleep"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
PR_OPENING_CHECK_CALL_SECONDS=1 ci_run
check_eq "R2 a look at GitHub that never answers is not a pass" "1" "$RC"
check "R2 the call that was stopped is named, with the bound" "gh api repos/acme/widget did not answer within 1s and was stopped" "$OUT"
check "R2 as a workflow not read" "NOT READ: ci.yml: GitHub did not answer for acme/widget" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"
mk_ci ci-tokenhang; G push -q origin HEAD:feat/x 2>/dev/null
printf 'work\n' > "$GH_DIR/only-account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
printf '15\n' > "$GH_DIR/token-sleep"
wall_begin opening-token-bound
PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=3 verdict
wall_within 12 15; token_rc=$?
check "R2 a read of another account's token that never answers is stopped inside the verdict's bound, and named" "the read of another account's token did not answer within" "$VOUT"
[ "$VRC" = 4 ] && [ "$token_rc" = 0 ] && ok || bad "R2 the verdict is no pass, and its whole look at GitHub stayed inside its bound (exit $VRC, and it $WALL_SAID, for a bound of 3)"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
PR_OPENING_CHECK_CALL_SECONDS=3 ci_run
check_eq "R2 nor in the run, which holds the opening" "1" "$RC"
check "R2 by the workflow's name, naming the call that was stopped" "NOT READ: ci.yml: GitHub did not answer for acme/widget (the read of another account's token did not answer within 3s and was stopped)" "$OUT"
check_eq "R2 with the merge line asked for nothing" "0" "$(starts)"
rm -f "$GH_DIR/token-sleep"
mk_ci ci-vhang
printf '5\n' > "$GH_DIR/gh-sleep"
PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=1 verdict
check_eq "R2 the gate's reading of a GitHub that never answers is no pass" "4" "$VRC"
check "R2 and it is stopped at its own bound, which it names" "gh api repos/acme/widget did not answer within 1s and was stopped" "$VOUT"
mk_ci ci-vshare
printf '2\n' > "$GH_DIR/gh-sleep"
PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=3 verdict
check_eq "R2 the verdict's looks at GitHub share one bound, so two calls of two seconds each do not fit in three" "4" "$VRC"
check "R2 and the list the second call asked for is said as not read" "Which workflows the default branch holds could not be read from GitHub" "$VOUT"
rm -f "$GH_DIR/gh-sleep"
mk_ci ci-nothing; G push -q origin HEAD:feat/x 2>/dev/null
answer "off nothing-to-merge" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a head the base already holds has no run that could pass" "1" "$RC"
check "R2 and it says so" "NOT READ: ci.yml: origin/main as GitHub holds it already holds $SHORT_NOW" "$OUT"
mk_ci ci-declined; G push -q origin HEAD:feat/x 2>/dev/null
answer "off not-two-parents" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a tree the merge line declined is not a pass" "1" "$RC"
check "R2 with the line's own reason" "NOT READ: ci.yml: the merge line would not build origin/main plus $SHORT_NOW (not-two-parents)" "$OUT"

echo "a failed ahead run is named with each job that failed, read again without a second start, and passes once its failed jobs are run again"
mk_ci ci-red; G push -q origin HEAD:feat/x 2>/dev/null
printf 'opening: failed run=777 url=u runs=ci.yml=777=failure calls=3 job=web tests (2)\n' > "$GH_DIR/ahead"
printf '{"jobs":[{"name":"lint","status":"completed","conclusion":"success"},{"name":"web tests (2)","status":"completed","conclusion":"failure"},{"name":"replay","status":"completed","conclusion":"cancelled"}]}\n' > "$GH_DIR/jobs.json"
ci_run
check_eq "a head whose ahead run failed exits 1" "1" "$RC"
check "naming the workflow, the run and each job that failed" "FAILED: ci.yml: run 777 of origin/main plus $SHORT_NOW ended as failure: web tests (2) (failure), replay (cancelled)." "$OUT"
check "with where the run is" "https://github.com/acme/widget/actions/runs/777" "$OUT"
check "and how to run it again where the failure is not the branch's" "gh run rerun 777 --repo acme/widget --failed" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
check "naming the job" "web tests (2) (failure)" "$VOUT"
answer "running run=777 since=1 url=u prev=none runs=ci.yml=777=in_progress" > "$GH_DIR/ahead.2"
answer "passed run=777 url=u runs=ci.yml=777=success" > "$GH_DIR/ahead"
ci_run
check_eq "run again after its failed jobs were, the same run is read and passes" "0" "$RC"
check "by its number" "ci.yml run 777" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"

echo "each of several workflows is judged by its own run"
mk_ci ci-two
ci_workflow > "$REPO/.github/workflows/sql.yml"; G add -A; G commit -q -m "a second workflow"
on_base
G push -q origin HEAD:feat/x 2>/dev/null
printf 'opening: failed run=778 url=u runs=ci.yml=777=success,sql.yml=778=failure calls=5 job=replay\n' > "$GH_DIR/ahead"
printf '{"jobs":[{"name":"replay","status":"completed","conclusion":"failure"}]}\n' > "$GH_DIR/jobs.json"
answer "running run=778 since=1 url=u prev=none runs=ci.yml=777=success,sql.yml=778=in_progress" > "$GH_DIR/ahead.1"
ci_run
check "one workflow done and one still going is still running" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml run 777 (passed), sql.yml run 778 (in_progress)." "$OUT"
check_eq "one workflow failed, so the check exits 1" "1" "$RC"
check "both workflows were named to the merge line" "--workflows ci.yml,sql.yml " "$(cat "$GH_DIR/ahead-calls")"
check "the failed one is named with its job" "FAILED: sql.yml: run 778 of origin/main plus $SHORT_NOW ended as failure: replay (failure)." "$OUT"
check "the other is said to have passed" "ci.yml passed on origin/main plus $SHORT_NOW as run 777" "$OUT"
check_not "and is not held" "FAILED: ci.yml" "$OUT"

echo "an answer that says failed or canceled while a run it names is still going is not the end (#5640)"
mk_ci ci-going
ci_workflow > "$REPO/.github/workflows/sql.yml"; G add -A; G commit -q -m "a second workflow"
on_base
G push -q origin HEAD:feat/x 2>/dev/null
printf '{"jobs":[{"name":"replay","status":"completed","conclusion":"failure"}]}\n' > "$GH_DIR/jobs.json"
n=0
for going in in_progress queued requested waiting pending; do
  n=$((n + 1))
  printf 'opening: failed run=778 url=u runs=ci.yml=777=failure,sql.yml=778=%s calls=5 job=replay\n' "$going" > "$GH_DIR/ahead.$n"
done
printf 'opening: failed run=778 url=u runs=ci.yml=777=failure,sql.yml=778=success calls=5 job=replay\n' > "$GH_DIR/ahead"
ci_run
for going in in_progress queued requested waiting pending; do
  check "R2 one run failed and one $going is waited on" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml run 777 (failure), sql.yml run 778 ($going)." "$OUT"
done
check_not "R2 a run still going is never said to have ended" "sql.yml: run 778 of origin/main plus $SHORT_NOW ended as" "$OUT"
check "R2 it is read once it has ended, as it ended" "sql.yml passed on origin/main plus $SHORT_NOW as run 778" "$OUT"
check "R2 the run that failed is named" "FAILED: ci.yml: run 777 of origin/main plus $SHORT_NOW ended as failure" "$OUT"
check_eq "R2 the check exits 1, at the sixth look" "1 6" "$RC $(cat "$GH_DIR/looks")"
rm -f "$GH_DIR"/ahead.* "$GH_DIR/looks"
printf '{"jobs":[{"name":"replay","status":"completed","conclusion":"cancelled"}]}\n' > "$GH_DIR/jobs.json"
answer "canceled run=778 url=u runs=ci.yml=777=cancelled,sql.yml=778=in_progress" > "$GH_DIR/ahead.1"
answer "canceled run=778 url=u runs=ci.yml=777=cancelled,sql.yml=778=success" > "$GH_DIR/ahead"
ci_run
check "R2 one run canceled and one still going is waited on" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml run 777 (cancelled), sql.yml run 778 (in_progress)." "$OUT"
check_not "R2 and the run still going is not said to have ended" "sql.yml: run 778 of origin/main plus $SHORT_NOW ended as" "$OUT"
check "R2 the run that was canceled is named once both have ended" "FAILED: ci.yml: run 777 of origin/main plus $SHORT_NOW ended as cancelled" "$OUT"
check_eq "R2 the check exits 1, at the second look" "1 2" "$RC $(cat "$GH_DIR/looks")"
rm -f "$GH_DIR"/ahead.* "$GH_DIR/looks"
printf 'opening: failed run=778 url=u runs=ci.yml=777=failure,sql.yml=778=in_progress calls=5 job=replay\n' > "$GH_DIR/ahead"
PR_OPENING_CHECK_DEADLINE_SECONDS=900 ci_run
check_eq "R2 a run still going at the deadline beside one that failed stops the check" "1" "$RC"
check "R2 saying what it was waiting on" "STOPPED after 15m 00s" "$OUT"
check_not "R2 and the run still going is not said to have ended" "sql.yml: run 778 of origin/main plus $SHORT_NOW ended as" "$OUT"

echo "a commit's workflows are read from its tree, whatever its attributes say of an archive (#5640)"
mk_ci ci-attr
for marked in '.github export-ignore' '.github/workflows export-ignore' '*.yml export-ignore' '.github/** export-ignore'; do
  printf '%s\n' "$marked" > "$REPO/.gitattributes"; G add .gitattributes; G commit -q -m "what an archive leaves out"
  on_base
  verdict
  check_eq "R1 with $marked in .gitattributes the head still needs its pass, never no check" "4" "$VRC"
done
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check "R1 and its workflow is started the merge line's way" "opening --repo acme/widget --base main --head $HEAD_NOW --workflows ci.yml --pid " "$(cat "$GH_DIR/ahead-calls")"
check "R1 and named in the pass" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 601)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
G rm -q .gitattributes
ln -s ci.yml "$REPO/.github/workflows/link.yml"; G add -A; G commit -q -m "a link among the workflows"
on_base
verdict
check_eq "R2 a workflow that is a link in the commit is not read through, so nothing is known to need no check" "2" "$VRC"
check "R2 and it is named" ".github/workflows/link.yml is not a plain file" "$VOUT"
G push -q origin HEAD:feat/x 2>/dev/null
: > "$GH_DIR/ahead-calls"
ci_run
check_eq "R2 the run says the same and checks nothing" "2 0" "$RC $(starts)"
G rm -q .github/workflows/link.yml
mkdir -p "$REPO/.github/workflows/deep.yml"; ci_workflow > "$REPO/.github/workflows/deep.yml/inner.yml"
ci_workflow > "$REPO/.github/workflows/notes.txt"; G add -A; G commit -q -m "a folder named as a workflow"
on_base
verdict
check_eq "R2 a folder named as a workflow is not passed over either" "2" "$VRC"
check "R2 and it is named" ".github/workflows/deep.yml is not a plain file" "$VOUT"

echo "an ahead run still going at the deadline is not a pass, and the wait for it is on the injected clock"
mk_ci ci-slow; G push -q origin HEAD:feat/x 2>/dev/null
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=queued" > "$GH_DIR/ahead"
wall_begin opening-deadline-injected
PR_OPENING_CHECK_DEADLINE_SECONDS=900 ci_run
wall_within 30 900; deadline_rc=$?
check_eq "it exits 1" "1" "$RC"
check "it says it stopped, and on what" "STOPPED after 15m 00s" "$OUT"
check "naming the run it was waiting on" "ci.yml run 601 (queued)" "$OUT"
check "and that the run goes on at GitHub for the next check to read" "The run goes on at GitHub" "$OUT"
[ "$(slept)" -ge 900 ] && ok || bad "the deadline was reached on the injected clock (slept $(slept)s)"
[ "$deadline_rc" = 0 ] && ok || bad "and not by waiting for real (the run $WALL_SAID)"
looks="$(cat "$GH_DIR/looks")"
[ "$looks" -ge 5 ] && [ "$looks" -le 8 ] && ok || bad "the wait between looks grew from a minute to three while nothing changed, as lib/gh-poll.sh has it ($looks looks in 15 minutes, where a look a minute is 15)"

echo "a repository the active account cannot see is asked as an account that can"
mk_ci ci-account; G push -q origin HEAD:feat/x 2>/dev/null
printf 'work\n' > "$GH_DIR/only-account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes" "0" "$RC"
check "the merge line's script was run as the account that can see the repository" $'token-of-work\topening' "$(cat "$GH_DIR/asked-as" 2>/dev/null)"
check_not "and gh's active account was never changed" "auth switch" "$(cat "$GH_DIR/calls")"
mk_ci ci-reach; G push -q origin HEAD:feat/x 2>/dev/null
printf 'gh: could not resolve host: api.github.com\n' > "$GH_DIR/probe-fails-once"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check "a first look at GitHub that fails is said, and no workflow is counted as new for it" "Which workflows the default branch holds could not be read from GitHub (GitHub did not answer for acme/widget: gh: could not resolve host" "$OUT"
check_eq "and GitHub is asked again before the opening is held: the run that then passes is the pass" "0" "$RC"
check "named by its workflow and run" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 601)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
on_base; G push -q origin HEAD:feat/x 2>/dev/null
printf 'gh: could not resolve host: api.github.com\n' > "$GH_DIR/probe-fails"
: > "$GH_DIR/ahead-calls"; : > "$GH_DIR/calls"
ci_run
check_eq "R2 where GitHub answers neither look, nothing passes" "1" "$RC"
check "R2 and it says so, by the workflow's name" "NOT READ: ci.yml: GitHub did not answer for acme/widget" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"
check_eq "R2 after two looks at the repository, never more" "2" "$(grep -c -x 'api repos/acme/widget' "$GH_DIR/calls")"
rm -f "$GH_DIR/probe-fails"
mk_ci ci-noaccount; G push -q origin HEAD:feat/x 2>/dev/null
printf 'nobody\n' > "$GH_DIR/only-account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
ci_run
check_eq "R2 where no account gh has can see the repository, nothing passes" "1" "$RC"
check "R2 and it says so, by the workflow's name" "NOT READ: ci.yml: no account gh is logged in as here could read acme/widget" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"

echo "the check's call reaches the merge line's own script, which builds the base plus the head and starts the run with the ahead input"
mkdir -p "$W/ghapi"
cat > "$W/ghapi/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_DIR/calls"
case "$*" in
  "api repos/acme/widget") printf '{"full_name":"acme/widget","default_branch":"main"}\n' ;;
  "api repos/acme/widget/contents/.github/workflows?ref=main") printf '[{"name":"ci.yml","type":"file"}]\n' ;;
  "api repos/acme/widget/git/ref/heads/main") printf '{"object":{"sha":"%s"}}\n' "$TIP" ;;
  "api repos/acme/widget/compare/$TIP...$HEAD_NOW") cat "$GH_DIR/compare" ;;
  "api repos/acme/widget/git/commits/$HEAD_NOW") printf '{"sha":"%s","tree":{"sha":"%s"}}\n' "$HEAD_NOW" "$TREE_NOW" ;;
  "api -X POST repos/acme/widget/git/commits "*) printf '{"sha":"%s","tree":{"sha":"%s"},"parents":[{"sha":"%s"},{"sha":"%s"}]}\n' "$MSHA" "$TREE_NOW" "$TIP" "$HEAD_NOW" ;;
  "api -X POST repos/acme/widget/git/refs "*) printf '{}\n' ;;
  "api -X POST repos/acme/widget/merges "*)
    if [ -f "$GH_DIR/fast-forwards" ]; then printf '{"sha":"%s","parents":[{"sha":"%s"}]}\n' "$HEAD_NOW" "$TIP"
    else printf '{"sha":"%s","parents":[{"sha":"%s"},{"sha":"%s"}]}\n' "$MSHA" "$TIP" "$HEAD_NOW"; fi ;;
  "api -X POST repos/acme/widget/actions/workflows/ci.yml/dispatches "*) : > "$GH_DIR/dispatched" ;;
  "api repos/acme/widget/actions/workflows/ci.yml/runs?"*)
    if [ -f "$GH_DIR/dispatched" ]; then printf '{"workflow_runs":[{"id":701,"head_sha":"%s"}]}\n' "$MSHA"; else printf '{"workflow_runs":[]}\n'; fi ;;
  "api repos/acme/widget/actions/runs/701") printf '{"id":701,"status":"completed","conclusion":"success","html_url":"https://github.com/acme/widget/actions/runs/701","created_at":"2033-05-18T03:30:00Z","head_sha":"%s"}\n' "$MSHA" ;;
  "api -X DELETE repos/acme/widget/git/refs/heads/merge-line/"*) : ;;
  *) echo "gh stand in: no answer for: $*" >&2; exit 9 ;;
esac
EOS
chmod +x "$W/ghapi/gh"
wired(){
  mk_ci "$1"; G push -q origin HEAD:feat/x 2>/dev/null
  TIP="$(git --git-dir="$ORIGIN" rev-parse refs/heads/main)"; MSHA="$(printf '%040d' 0 | tr 0 4)"; TREE_NOW="$(G rev-parse 'HEAD^{tree}')"
  OH="$(printf 'opening %s %s %s %s' main "$TIP" "$HEAD_NOW" "ci.yml" | shasum -a 256 | cut -d ' ' -f 1)"; OB="merge-line/${OH:0:16}"
  export TIP MSHA HEAD_NOW TREE_NOW
  if [ "$2" = holds ]; then
    printf '{"status":"ahead","ahead_by":2,"behind_by":0,"merge_base_commit":{"sha":"%s"}}\n' "$TIP" > "$GH_DIR/compare"
    : > "$GH_DIR/fast-forwards"
  else
    printf '{"status":"diverged","ahead_by":1,"behind_by":1,"merge_base_commit":{"sha":"%s"}}\n' "$(printf '%040d' 0 | tr 0 9)" > "$GH_DIR/compare"
  fi
  OUT="$(PATH="$W/ghapi:$PATH" CLAUDE_CODE_SESSION_ID=t5640 MWR_LINE_DIR="$W/$1-line" MERGE_AHEAD_FIND_WAIT=0 \
    PR_OPENING_CHECK_SLEEP="$W/bin/vsleep" PR_OPENING_CHECK_CLOCK="$W/bin/vclock" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
}
wired ci-wired holds
check_eq "a head that holds the base's tip, where GitHub's merge would only move the branch to the head: the check passes on a green run" "0" "$RC"
check "the commit is made of the head's own tree, with the base's tip then the head as its parents" "api -X POST repos/acme/widget/git/commits -f message=merge-line: $SHORT_NOW on main, before its pull request opens -f tree=$TREE_NOW -f parents[]=$TIP -f parents[]=$HEAD_NOW" "$(cat "$GH_DIR/calls")"
check "the branch is made at that commit, under merge-line/" "api -X POST repos/acme/widget/git/refs -f ref=refs/heads/$OB -f sha=$MSHA" "$(cat "$GH_DIR/calls")"
check_eq "GitHub's merge is not asked for" "0" "$(grep -c -e '-X POST repos/acme/widget/merges' "$GH_DIR/calls" || true)"
check "the workflow is started on that branch with the ahead input" "actions/workflows/ci.yml/dispatches -f ref=$OB -f inputs[ahead]=true" "$(cat "$GH_DIR/calls")"
check_eq "nothing is written to the pull request's own branch" "" "$(grep -e '-X POST' -e '-X DELETE' "$GH_DIR/calls" | grep -e 'feat/x' || true)"
check "the pass names the run of the merged tree" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 701)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check "and its branch is deleted once it passed" "api -X DELETE repos/acme/widget/git/refs/heads/$OB" "$(cat "$GH_DIR/calls")"
wired ci-wired-apart apart
check_eq "a head that does not hold the base's tip as GitHub has it: the check passes on a green run of GitHub's merge" "0" "$RC"
check "the branch is made at the base's tip, under merge-line/" "api -X POST repos/acme/widget/git/refs -f ref=refs/heads/$OB -f sha=$TIP" "$(cat "$GH_DIR/calls")"
check "the exact head is merged into it" "api -X POST repos/acme/widget/merges -f base=$OB -f head=$HEAD_NOW" "$(cat "$GH_DIR/calls")"
check_eq "and no commit is made by the check" "0" "$(grep -c -e '-X POST repos/acme/widget/git/commits' "$GH_DIR/calls" || true)"

echo "a workflow a pull request of this branch would not start is not started, and is named"
mk_ci ci-paths
ci_workflow_paths > "$REPO/.github/workflows/db.yml"
printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/labels.yml"
ci_workflow_plain > "$REPO/.github/workflows/plain.yml"
G add -A; G commit -q -m "more workflows"; on_base
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes on the workflow that would run" "0" "$RC"
check "only that workflow is named to the merge line" "--workflows ci.yml --pid" "$(cat "$GH_DIR/ahead-calls")"
check "it names the workflow whose paths the branch does not touch" "Not run before the opening: db.yml: its pull_request trigger names paths" "$OUT"
check "the one that cannot be started by hand" "Not run before the opening: labels.yml: it runs on pull requests and has no workflow_dispatch trigger" "$OUT"
check "and the one whose hand start declares no ahead input" "Not run before the opening: plain.yml: it runs on pull requests and its workflow_dispatch declares no ahead input" "$OUT"
verdict
check "the verdict of the pass names each one not run" "NOT RUN BEFORE OPENING: plain.yml: it runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"

echo "a workflow new on the branch is not started and not held: GitHub starts by hand only what the default branch holds"
mk_ci ci-new
ci_workflow > "$REPO/.github/workflows/fresh.yml"; G add -A; G commit -q -m "a new workflow"
HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes on the workflow the default branch holds" "0" "$RC"
check "only that workflow is named to the merge line" "--workflows ci.yml --pid" "$(cat "$GH_DIR/ahead-calls")"
check "the new one is named, with why" "Not run before the opening: fresh.yml: it is new on this branch, and GitHub starts a workflow by hand only once it is on the default branch" "$OUT"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that names the workflow not run" "NOT RUN BEFORE OPENING: fresh.yml: it is new on this branch" "$VOUT"
mk_ci ci-newonly
G mv .github/workflows/ci.yml .github/workflows/fresh.yml; G commit -q -m "its CI under a new name"
HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
verdict
check_eq "a repository whose only ahead workflow is new on the branch asks for no check" "10" "$VRC"
check "and the verdict names it, with why" "NOT RUN BEFORE OPENING: fresh.yml runs on pull requests and is new on this branch, and GitHub starts a workflow by hand only once it is on the default branch" "$VOUT"
check "GitHub was asked which workflows its default branch holds" "api repos/acme/widget/contents/.github/workflows?ref=main" "$(cat "$GH_DIR/calls")"

echo "which workflows are new on a branch is read from GitHub's default branch, never from this folder's refs (#5640)"
printf 'gh: could not resolve host: api.github.com\n' > "$GH_DIR/probe-fails"
verdict
check_eq "where GitHub cannot be read, no workflow is taken for new and the head needs its pass" "4" "$VRC"
check "and the verdict says what could not be read" "Which workflows the default branch holds could not be read from GitHub (GitHub did not answer for acme/widget: gh: could not resolve host" "$VOUT"
rm -f "$GH_DIR/probe-fails"
printf 'gh: the list was cut short\n' > "$GH_DIR/contents-fails"
verdict
check_eq "where the list of the default branch's workflows cannot be read, the same" "4" "$VRC"
check "said with what GitHub answered" "could not be read from GitHub (gh: the list was cut short)" "$VOUT"
G push -q origin HEAD:feat/x 2>/dev/null
ci_run
check_eq "the run holds it too" "1" "$RC"
check "saying what could not be read" "Which workflows the default branch holds could not be read from GitHub (gh: the list was cut short)" "$OUT"
check_not "and the workflow is never passed over as new" "it is new on this branch" "$OUT"
rm -f "$GH_DIR/contents-fails"
mk_ci ci-emptylist
G mv .github/workflows/ci.yml .github/workflows/fresh.yml; G commit -q -m "its CI under a new name"
: > "$GH_DIR/contents-empty"
verdict
check_eq "where GitHub answers the list of the default branch's workflows with nothing at all, no workflow is taken for new and the head needs its pass" "4" "$VRC"
check "and the verdict says the list could not be read" "could not be read from GitHub (GitHub's list of the workflows on main in acme/widget could not be read)" "$VOUT"
rm -f "$GH_DIR/contents-empty"
mk_ci ci-stale
ROOT="$(G rev-list --max-parents=0 HEAD)"
G update-ref refs/remotes/origin/master "$ROOT"; G symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
verdict
check_eq "a stale origin/HEAD here, naming a branch from before the workflow, does not make the workflow new: the head needs its pass" "4" "$VRC"
mk_ci ci-nohead
ROOT="$(G rev-list --max-parents=0 HEAD)"
G symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null; G update-ref refs/remotes/origin/old "$ROOT"
verdict --base old
check_eq "with no origin/HEAD here, the base named for the pull request does not decide it either" "4" "$VRC"
mk_ci ci-trunk
ROOT="$(G rev-list --max-parents=0 HEAD)"
git --git-dir="$ORIGIN" update-ref refs/heads/trunk "$ROOT"; printf 'trunk\n' > "$GH_DIR/default-branch"
verdict
check_eq "a workflow this folder's origin/main holds, and GitHub's default branch does not, is new: GitHub could not start it" "10" "$VRC"
check "and it is named, with why" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests and is new on this branch" "$VOUT"

echo "a file moved out of a workflow's paths still starts that workflow"
mk_ci ci-rename
mkdir -p "$REPO/db" "$REPO/src"; printf 'select 1;\nselect 2;\nselect 3;\n' > "$REPO/db/a.sql"
ci_workflow_paths > "$REPO/.github/workflows/db.yml"
G add -A; G commit -q -m "a table"; G push -q origin HEAD:main 2>/dev/null
G mv db/a.sql src/a.sql; G commit -q -m "the table moves"; HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success,db.yml=602=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes" "0" "$RC"
check "the workflow that watches the folder the file left is started too" "--workflows ci.yml,db.yml --pid" "$(cat "$GH_DIR/ahead-calls")"

echo "where a pull request of this branch would start no workflow, the pass says so and claims no CI passed"
mk_ci ci-none
ci_workflow_paths > "$REPO/.github/workflows/ci.yml"
G add -A; G commit -q -m "CI for the database alone"; on_base
ci_run
check_eq "the check exits 0" "0" "$RC"
check "its PASSED line says no workflow would start" "no workflow of its repository's CI is one a pull request of this branch would start" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_not "and does not say CI passed" "its repository's CI passed" "$OUT"
check_eq "GitHub and the merge line were asked nothing" "" "$(cat "$GH_DIR/calls" "$GH_DIR/ahead-calls")"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that names the workflow not run" "NOT RUN BEFORE OPENING: ci.yml: its pull_request trigger names paths" "$VOUT"

echo "a repository whose pull request workflows do not take the ahead start asks for no check, and says which"
mk plain-ci bare
mkdir -p "$REPO/.github/workflows"; printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/tests.yml"
ci_workflow_plain > "$REPO/.github/workflows/build.yml"
G add -A; G commit -q -m "its workflows"
verdict
check_eq "the verdict is that none is needed" "10" "$VRC"
check "naming the workflow with no hand start" "NOT RUN BEFORE OPENING: tests.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check "and the one whose hand start declares no ahead input, which is never started" "NOT RUN BEFORE OPENING: build.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"
GH_DIR="$W/plain-ci-gh"; mkdir -p "$GH_DIR"; : > "$GH_DIR/calls"; : > "$GH_DIR/sleeps"; : > "$GH_DIR/ahead-calls"; export GH_DIR
ci_run
check_eq "its run exits 0, as it did before" "0" "$RC"
check_eq "and asks GitHub and the merge line nothing" "" "$(cat "$GH_DIR/calls" "$GH_DIR/ahead-calls")"

echo "R2 workflows that cannot be read refuse the opening, where the repository has no suites"
mk_ci ci-unread
BROKEN="$W/broken-direct.py"; printf 'import sys\nsys.stderr.write("the reader broke\\n")\nsys.exit(3)\n' > "$BROKEN"
VOUT="$(PR_OPENING_CHECK_DIRECT="$BROKEN" bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "R2 the verdict is that the record could not be read, never that none is needed" "2" "$VRC"
check "R2 saying the workflows could not be read" "(.github/workflows) could not be read (the reader broke" "$VOUT"
OUT="$(PATH="$W/ghbin:$PATH" PR_OPENING_CHECK_DIRECT="$BROKEN" PR_OPENING_CHECK_AHEAD="$W/bin/ahead" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "R2 and the run checks nothing" "2" "$RC"
check "R2 saying why" "could not be read (the reader broke" "$OUT"
printf '#!/usr/bin/env bash\nexit 2\n' > "$W/bin/ahead-broken"; chmod +x "$W/bin/ahead-broken"
VOUT="$(PR_OPENING_CHECK_AHEAD="$W/bin/ahead-broken" bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "R2 a workflow whose ahead input could not be read is not read as having none" "2" "$VRC"

echo "a trial run by hand checks the head's CI the same way and records nothing"
mk_ci ci-trial; G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run --ci-trial
check_eq "a trial whose ahead run passed exits 0" "0" "$RC"
check "it says it is a trial" "TRIAL: " "$OUT"
check "and that the run passed" "ci.yml passed on origin/main plus $SHORT_NOW as run 601" "$OUT"
check "and that nothing is recorded" "Nothing is recorded" "$OUT"
verdict
check_eq "the gate still reads no pass for that head" "4" "$VRC"
answer "canceled run=601 url=u runs=ci.yml=601=cancelled" > "$GH_DIR/ahead"
ci_run --ci-trial
check_eq "a trial whose ahead run did not pass exits 1" "1" "$RC"
verdict
check_eq "and records no failure either" "4" "$VRC"

echo "R3 a repository with whole repository checks runs them as before, and asks GitHub nothing"
mk r3
ci_workflow > "$REPO/.github/workflows/ci.yml"; G add -A; G commit -q -m "a workflow a hand start runs too"
GH_DIR="$W/r3-gh"; mkdir -p "$GH_DIR"; : > "$GH_DIR/calls"; : > "$GH_DIR/sleeps"; : > "$GH_DIR/ahead-calls"; export GH_DIR
OUT="$(PATH="$W/ghbin:$PATH" PR_OPENING_CHECK_AHEAD="$W/bin/ahead" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "R3 the check exits 0" "0" "$RC"
check "R3 on its suites" "All 2 whole repository suites passed" "$OUT"
check "R3 with the PASSED line it always had" "its whole repository checks passed and its lessons review is done." "$OUT"
check_eq "R3 and gh was never run" "" "$(cat "$GH_DIR/calls")"
check_eq "R3 nor the merge line's script" "" "$(cat "$GH_DIR/ahead-calls")"

echo "H1 where a repository's hold is switched on, a pull request workflow that cannot be run before the opening holds it (#5694)"
HOLD_NONE="$PR_OPENING_CHECK_HOLD_LIST"
HOLD_ON="$W/hold-on.tsv"; printf 'acme/widget\t2026-12-23\t%s\t1\n' "0123456789abcdef0123456789abcdef01234567" > "$HOLD_ON"
mk_hold(){
  mk_ci "$1"
  printf 'on:\n  pull_request:\n    types: [labeled]\njobs: {}\n' > "$REPO/.github/workflows/labels.yml"
  ci_workflow_plain > "$REPO/.github/workflows/plain.yml"
  G add -A; G commit -q -m "two workflows nothing can run ahead"; on_base
  G push -q origin HEAD:feat/x 2>/dev/null
  answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
}
mk_hold hold-on
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
verdict
check_eq "H1 the verdict is held, its own answer" "8" "$VRC"
check "H1 naming the workflow with no hand start" "HELD BEFORE OPENING: labels.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check "H1 and the one whose hand start declares no ahead input" "HELD BEFORE OPENING: plain.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"
check "H1 saying which file to add the trigger to" "to .github/workflows/labels.yml" "$VOUT"
check "H1 and what to add" "inputs: ahead: type: boolean" "$VOUT"
check "H1 and since when this repository holds" "acme/widget has held an opening on each since 2026-12-23" "$VOUT"
check_not "H1 a held workflow is never also said as let through" "NOT RUN BEFORE OPENING: labels.yml" "$VOUT"
check_eq "H1 the verdict of a held head asks GitHub nothing" "" "$(cat "$GH_DIR/calls")"
ci_run
check_eq "H1 the run of a held head exits 1" "1" "$RC"
check "H1 naming each workflow held" "HELD BEFORE OPENING: labels.yml runs on pull requests and has no workflow_dispatch trigger" "$OUT"
check "H1 the second too" "HELD BEFORE OPENING: plain.yml runs on pull requests" "$OUT"
check "H1 and that the branch is not ready to open" "FAILED: feat/x at $SHORT_NOW is not ready to open: 2 of its pull request workflows cannot be run before the opening" "$OUT"
check_eq "H1 no CI is started for a head that is held anyway" "0" "$(starts)"
verdict
check_eq "H1 and the verdict after the run is still held" "8" "$VRC"
ci_run --ci-trial
check_eq "H1 a trial by hand still tries the workflow that can run" "0" "$RC"

echo "H2 the hold never refuses in a repository that is not switched on"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"
verdict
check_eq "H2 the same head, in a repository the list does not hold, needs its pass as before" "4" "$VRC"
check_not "H2 and nothing is said as held" "HELD BEFORE OPENING" "$VOUT"
ci_run
check_eq "H2 its run passes on the workflow that can run" "0" "$RC"
check "H2 naming the others as not run, as before" "Not run before the opening: labels.yml: it runs on pull requests and has no workflow_dispatch trigger" "$OUT"
printf 'acme/other\t2026-12-23\t%s\t1\n' "0123456789abcdef0123456789abcdef01234567" > "$W/hold-other.tsv"
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-other.tsv"
verdict
check_eq "H2 a list that holds another repository alone holds nothing here" "0" "$VRC"
check "H2 and the pass still names what was not run" "NOT RUN BEFORE OPENING: plain.yml" "$VOUT"

echo "H3 a repository switched on, none of whose workflows can run ahead, is held and never asked for nothing"
mk plain-held bare
mkdir -p "$REPO/.github/workflows"; printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/tests.yml"
G add -A; G commit -q -m "its workflow"
G remote set-url origin git@github.com:Acme/Widget.git
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
verdict
check_eq "H3 the verdict is held, where it was that none is needed" "8" "$VRC"
check "H3 naming the workflow" "HELD BEFORE OPENING: tests.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check_not "H3 and never that no check is asked for" "no opening check is asked for" "$VOUT"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"
verdict
check_eq "H3 the same repository not switched on is asked for nothing, as before" "10" "$VRC"

echo "H4 a workflow new on the branch, and one a pull request of the branch would not start, are never held"
mk_ci hold-new
ci_workflow > "$REPO/.github/workflows/fresh.yml"; ci_workflow_paths > "$REPO/.github/workflows/db.yml"
G add -A; G commit -q -m "a new workflow, and one for the database"
HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
ci_run
check_eq "H4 the check passes with the hold on" "0" "$RC"
check "H4 the new workflow is named as not run" "Not run before the opening: fresh.yml: it is new on this branch" "$OUT"
check "H4 and so is the one this branch would not start" "Not run before the opening: db.yml: its pull_request trigger names paths" "$OUT"
check_not "H4 neither is held" "HELD BEFORE OPENING" "$OUT"
verdict
check_eq "H4 and the verdict is a pass" "0" "$VRC"
ci_workflow_plain > "$REPO/.github/workflows/fresh-plain.yml"
printf 'on:\n  pull_request:\n    paths: [db/**]\njobs: {}\n' > "$REPO/.github/workflows/fresh-db.yml"
G add -A; G commit -q -m "two more new workflows, neither of which takes the ahead start"
verdict
check_eq "H4 a workflow new on the branch that lacks the trigger or the input is held: only one that has both is let through" "8" "$VRC"
check "H4 naming the new one with no ahead input" "HELD BEFORE OPENING: fresh-plain.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"
check "H4 and the new one with no trigger, though this branch would not start it" "HELD BEFORE OPENING: fresh-db.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check_not "H4 the new one that has both is still not held" "HELD BEFORE OPENING: fresh.yml" "$VOUT"

echo "H5 a branch that adds the trigger to each workflow is no longer held"
mk_hold hold-fixed
ci_workflow > "$REPO/.github/workflows/labels.yml"; ci_workflow > "$REPO/.github/workflows/plain.yml"
G add -A; G commit -q -m "each takes the ahead start now"
verdict
check_eq "H5 the head needs its pass, and is not held" "4" "$VRC"
check_not "H5 nothing is said as held" "HELD BEFORE OPENING" "$VOUT"

echo "H6 a list that cannot be read is never read as a repository switched off"
mk_hold hold-unread
export PR_OPENING_CHECK_HOLD_LIST="$W/no-such-list.tsv"
verdict
check_eq "H6 with no list, the verdict is that it could not be read" "2" "$VRC"
check "H6 naming the list" "$W/no-such-list.tsv" "$VOUT"
ci_run
check_eq "H6 and the run checks nothing" "2" "$RC"
check_eq "H6 starting no CI" "0" "$(starts)"
printf 'acme/widget\n' > "$W/hold-bare.tsv"
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-bare.tsv"
verdict
check_eq "H6 a line naming a repository with no count behind it is not read as switched on, or off" "2" "$VRC"
check "H6 and the line is named" "line 1" "$VOUT"
mk_ci hold-unneeded
verdict
check_eq "H6 a head with no workflow to hold never reads the list, so a bad list does not stop it" "4" "$VRC"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"

echo "H7 a repository on the list is held however origin spells its address, and an address that names no repository is never read as off"
mk plain-forms bare
mkdir -p "$REPO/.github/workflows"; printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/tests.yml"
G add -A; G commit -q -m "its workflow"
LOCAL_ORIGIN="$(G config --get remote.origin.url)"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
for form in "https://github.com/acme/widget.git" "https://github.com/acme/widget" "https://github.com/acme/widget/" "https://github.com/acme/widget.git/" \
  "https://dan@github.com/acme/widget.git" "ssh://git@github.com/Acme/Widget" "ssh://git@github.com/acme/widget.git" "ssh://git@github.com:22/acme/widget.git" \
  "git@github.com:acme/widget.git" "git@github.com:acme/widget" "git@github-work:acme/widget.git" "github-work:acme/widget.git" "git@github.com:/acme/widget.git" "git://github.com/acme/widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_eq "H7 held with origin written as $form" "8" "$VRC"
done
G remote set-url origin "ssh://git@github.com/acme/other.git"
verdict
check_eq "H7 another repository, written the same way, is not held" "10" "$VRC"
check "H7 and it is said that it is not, and why, so a repository renamed since it was switched on is not let through in silence" "NOT HELD: acme/other has no line in the list of repositories whose hold is on" "$VOUT"
check "H7 with what to do where it was renamed, run from a worktree of claude-config and never as the installed copy, which refuses to write" "bash payload/hooks/lib/pr-opening-check.sh count --switch-on acme/other" "$VOUT"
check_not "H7 so the installed command is not the one given" "bash ~/.claude/hooks/lib/pr-opening-check.sh count --switch-on" "$VOUT"
check "H7 and which list was read here" "The list read here is $HOLD_ON" "$VOUT"
for pair in "gitlab.com https://gitlab.com/acme/widget.git" "bitbucket.org git@bitbucket.org:acme/widget.git" "git.example.org ssh://git@git.example.org:2222/acme/widget.git"; do
  form="${pair#* }"
  G remote set-url origin "$form"
  verdict
  check_eq "H7 the same owner and name on another host ($form) is not held" "10" "$VRC"
  check "H7 and it is said that origin is not on GitHub, naming the host ($form)" "NOT HELD: origin is on ${pair%% *}, which is not GitHub" "$VOUT"
done
for form in "git@github.com-work:acme/widget.git" "https://www.github.com/acme/widget" "ssh://git@ssh.github.com:443/acme/widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_eq "H7 a host that is GitHub under another name ($form) is held" "8" "$VRC"
done
HIDDEN="word-$$-kept-out"; with_user="https://x-access-token"
for form in "$with_user:$HIDDEN@github.com/acme" "$with_user:$HIDDEN@gitlab.com/acme/widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_not "H7 a password in origin's address is never printed (${form##*@})" "$HIDDEN" "$VOUT"
  check_not "H7 nor the user beside it (${form##*@})" "x-access-token" "$VOUT"
  check "H7 and the address is still named without them (${form##*@})" "https://${form##*@}" "$VOUT"
done
for form in "$LOCAL_ORIGIN" "file://$LOCAL_ORIGIN" "https://github.com/acme" "https://github.com/acme/widget/tree/main" "git@github.com:widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_eq "H7 an origin that names no repository ($form) is not read as off" "2" "$VRC"
  check "H7 and the address is named ($form)" "$form" "$VOUT"
  check_not "H7 nor is it said that no check is asked for ($form)" "no opening check is asked for" "$VOUT"
done
G remote remove origin
verdict
check_eq "H7 no origin at all is not read as off" "2" "$VRC"
check "H7 saying there is none" "has no origin" "$VOUT"
G remote add origin "$LOCAL_ORIGIN"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"
verdict
check_eq "H7 while the list holds no repository, nothing can be held, so no address is asked for" "10" "$VRC"
check_not "H7 and nothing is said about a hold" "NOT HELD" "$VOUT"
mk_hold hold-form
G remote set-url origin "https://github.com/acme"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
ci_run
check_eq "H7 the run stops too on an origin that names no repository" "2" "$RC"
check_eq "H7 starting no CI" "0" "$(starts)"
mk_hold hold-said
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-other.tsv"
ci_run
check_eq "H7 the run of a repository the list does not hold passes as before" "0" "$RC"
check "H7 and says that it is not held, and why" "NOT HELD: acme/widget has no line in the list of repositories whose hold is on" "$OUT"
G remote set-url origin "https://gitlab.com/acme/widget.git"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
verdict
check_not "H7 a listed name on another host is not held after its run either" "HELD BEFORE OPENING" "$VOUT"
check "H7 and the verdict says which host origin is on" "NOT HELD: origin is on gitlab.com, which is not GitHub" "$VOUT"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"

echo "H9 a held run that brought the base in says the head is new and not pushed"
mk_hold hold-merged
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
ci_run
check_eq "H9 control: a held run with nothing to bring in exits 1" "1" "$RC"
check_not "H9 and says nothing of a merge commit" "merge commit" "$OUT"
main_moves other.txt "from main"
WAS="$(G rev-parse HEAD)"
ci_run
NOW="$(G rev-parse HEAD)"
check_eq "H9 a held run that had to bring the base in exits 1" "1" "$RC"
check_eq "H9 the base was brought in with a merge commit" "2" "$(G rev-list --parents -n 1 HEAD | awk '{ print NF - 1 }')"
check "H9 and the run says so, with the head it made and the one it was" "origin/main was brought into feat/x with a merge commit just now, so ${NOW:0:7} is a new head (it was ${WAS:0:7}) that origin does not hold" "$OUT"
check "H9 and to push it with the commit that adds the trigger" "Push it with the commit that adds the trigger" "$OUT"
check_eq "H9 still starting no CI" "0" "$(starts)"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"

echo "H8 --help says how each form is run and what each exit means"
HELP="$(bash "$CHECK" --help 2>&1)"; HELP_RC=$?
check_eq "H8 it exits 0" "0" "$HELP_RC"
for form in "pr-opening-check.sh [--dir <folder standing on the branch>] [--base <branch>] [--ci-trial]" \
  "pr-opening-check.sh verdict --dir <checkout> --sha <commit>" "pr-opening-check.sh count [--repo <owner>/<name>]... [--switch-on <owner>/<name>]"; do
  check "H8 it names the form: ${form#pr-opening-check.sh }" "$form" "$HELP"
done
check "H8 it gives the verdict's exits" "verdict exits 0 passed, 1 failed, 2 the record could not be read, 3 running, 4 never run," "$HELP"
check "H8 the held one among them" "8 held on a workflow nothing can run before the opening" "$HELP"
check "H8 and the count's" "count exits 0 when every repository was read and none has a workflow that is not ready" "$HELP"
check_eq "H8 the same from count --help" "$HELP" "$(bash "$CHECK" count --help 2>&1)"
check_not "H8 it prints no line of the script itself" "set -uo pipefail" "$HELP"


printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
