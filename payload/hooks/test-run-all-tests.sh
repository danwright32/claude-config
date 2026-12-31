#!/usr/bin/env bash
# Tests for run-all-tests.sh, the thing that decides whether "all the tests passed" is true
# (claude-config#120).
#
# It discovered suites from disk rather than from a list, which was the right idea, but it looked
# in ONE directory: the one it lives in. Three suites live outside it and were run only because
# four hand-written steps in the CI workflow named them, and a fourth, payload/skills/milestone,
# was named by nothing at all and had never run anywhere. 233 checks, written down 2026-08-21, found by
# asking the repo
# rather than by reading the workflow. A suite nobody runs is indistinguishable from one that
# passes (L98), and a boundary drawn at one directory is the same hand-maintained list the runner's
# own header says it exists to avoid (L96).
#
# So the checks below care about two things: that a suite in a directory the runner does not live
# in is actually RUN, and that every way of reading nothing stays a failure rather than a quiet
# pass.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
RUNNER="$DIR/run-all-tests.sh"

# Its own wall clock, however it was started (claude-config#444). Agents run this file directly, with
# no runner above it, and the runner has no deadline of its own either, so before this a run that
# waited without end held everything it had started for as long as the Mac stayed up: 152 copies
# of this file were found at 0 percent CPU on 2026-09-18, the oldest seven hours old. The limit is
# derived in DESIGN.md's measured numbers table. Refused rather than skipped when the helper is
# missing, because a suite that quietly runs unbounded is the state this exists to end (L488).
if [ ! -f "$DIR/lib/suite-deadline.sh" ]; then
  echo "FAIL: test-run-all-tests: no helper at $DIR/lib/suite-deadline.sh, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$DIR/lib/suite-deadline.sh"
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

# A check that the report NAMES a suite matches the report's own line for it, never the bare name
# (claude-config#1988). The launch order header names every suite before any of them has run, and
# since #1979 so does each one's progress line, so `grep -q 'test-alpha.sh'` passed on a report that
# left the suite out altogether.
#
# So each such check is made twice: on the real output, and on the same output with the name taken
# out of every line but the header and the progress lines, which is a report leaving the suite out.
# There it must fail (L1). The control beside it, that the name is still in that output, is what
# shows the bare grep it replaced would have passed there.
named_in_report(){   # named_in_report <description> <regex for the report line> <suite name> <runner output>
  local _nr_esc _nr_without
  grep -q -E -- "$2" <<< "$4" \
    && check "$1" ok \
    || check "$1" "no line matching $2: out=$4"
  _nr_esc="$(printf '%s' "$3" | sed 's/[.]/\\./g')"
  _nr_without="$(printf '%s\n' "$4" | sed -E "/^run-all-tests( progress)?: /!s/$_nr_esc//g")"
  grep -q -F -- "$3" <<< "$_nr_without" && ! grep -q -E -- "$2" <<< "$_nr_without" \
    && check "$1 (and that check fails on a report leaving $3 out, which the header alone still names)" ok \
    || check "$1 (and that check fails on a report leaving $3 out, which the header alone still names)" "out=$_nr_without"
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.runner-test.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-run-all-tests: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT
# Every launch below that sees a FLAKY suite keeps its first run's output here, never in this Mac's
# real record of flakes (#1788).
export HOOK_TESTS_FLAKY_OUTPUT="$TMPROOT/flaky-output"

# EVERY launch below reads a throwaway spool, not Dan's real one. 65 of the 69 launches in this
# file named no spool, so they bracketed the live one, and the cost of a launch was then set by how
# many files that happened to hold: 157 on this Mac on 2026-09-03, and the bracket forked once per
# file. That is a suite whose duration is a measurement of somebody else's machine (L224, L364),
# and it is a suite reading live data on every case (L2). The four cases that are ABOUT the spool
# bracket still name their own, which overrides this.
export CLAUDE_ISSUE_SPOOL_DIR="$TMPROOT/spool-default"

# No launch below inherits the deadline of the run this suite is part of (#1901). Under CI the
# outer run exports the job's own, so a fixture run near the end of the job would skip the very
# recheck a case is asserting on, and with GITHUB_ACTIONS left set a fixture run would read the real
# workflow. The cases that are ABOUT the deadline set their own, and the clock it is read against.
unset HOOK_TESTS_DEADLINE HOOK_TESTS_DEADLINE_RESERVE HOOK_TESTS_JOB_STARTED HOOK_TESTS_NOW GITHUB_ACTIONS GITHUB_WORKFLOW_REF GITHUB_JOB
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"

# And EVERY launch below runs against a config folder of its own, never Dan's real ~/.claude
# (claude-config#1970). Left alone, each launch bracketed the real folder, and run on its own, the
# way builders run one suite, nothing enclosed it, so a sync install or a Claude Code settings save
# landing in one fixture run's window failed a case about something else entirely (#1964). The
# library plants every store the runner reads, so a fixture run still reads and compares real files,
# and names the Mac's stores through their seams too. The cases that are ABOUT a home or a seam name
# their own on the launch, which overrides this.
. "$DIR/lib/fixture-runner-home.sh" && fixture_runner_home "$TMPROOT/fixture-home" || {
  echo "FAIL: test-run-all-tests: could not give the fixture runs a config folder of their own, so they would judge the real ~/.claude. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# NOTHING below runs the runner without either naming a directory or pointing HOOK_TESTS_ROOT at a
# fixture. This file is itself a `test-*.sh` in a directory the runner reads, so a bare invocation
# would discover this suite and run it, from inside itself, for as long as the machine held out.
mk_suite() { # mk_suite <dir> <name> <exit code>
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\necho "passed: 1, failed: %s"\nexit %s\n' \
    "$( [ "$3" -eq 0 ] && echo 0 || echo 1 )" "$3" > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
mk_chatty_suite() { # mk_chatty_suite <dir> <name> <tally line>   -- a suite that talks first
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "%s"\n' "$3"
    printf 'echo "  ok: a check whose wording mentions a thing that passed"\n'
    printf 'echo "  ok: and another about something that failed"\n'
    printf 'exit 0\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}

# A suite that says it cannot run HERE rather than reporting a score (claude-config#155).
mk_notrun_suite() { # mk_notrun_suite <dir> <name> <reason>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "%s: %s"\n' "test-$2" "$3"
    printf 'printf %s\\\\n "SUITE-NOT-RUN %s"\n' "'%s'" "$3"
    printf 'exit 2\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}

# ---------------------------------------------------------------------------
# Several directories, named outright.
# ---------------------------------------------------------------------------
A="$TMPROOT/dir-a"; B="$TMPROOT/dir-b"
mk_suite "$A" alpha 0
mk_suite "$B" beta 0
out_two="$(bash "$RUNNER" "$A" "$B" 2>&1)"; code_two=$?
[ "$code_two" -eq 0 ] \
  && check "two directories of passing suites pass" ok \
  || check "two directories of passing suites pass" "exit=$code_two out=$out_two"
named_in_report "and every suite in both is named in the report (alpha)" '^ +ok +test-alpha\.sh ' test-alpha.sh "$out_two"
named_in_report "and every suite in both is named in the report (beta)" '^ +ok +test-beta\.sh ' test-beta.sh "$out_two"

# A failure in the SECOND directory has to fail the run. The first directory being green is what
# the old single-directory reading amounted to, so this is the shape that used to pass.
mk_suite "$B" gamma 1
out_bad="$(bash "$RUNNER" "$A" "$B" 2>&1)"; code_bad=$?
[ "$code_bad" -ne 0 ] \
  && check "a failing suite outside the first directory fails the run" ok \
  || check "a failing suite outside the first directory fails the run" "exit=$code_bad out=$out_bad"
named_in_report "and the failure names which suite it was" '^ +FAIL +test-gamma\.sh ' test-gamma.sh "$out_bad"
rm -f "$B/test-gamma.sh"

# ---------------------------------------------------------------------------
# The score column has to hold the suite's own TALLY, and not merely the last line that happened
# to contain the word "passed". The sync suite prints hundreds of per-check lines and its verdict
# was reported as `ok: #105 even though every check inside it passed`, which is a line about
# something else standing where the verdict goes (L11). Every suite in this repo writes its total
# differently, so all four spellings are fed through.
# ---------------------------------------------------------------------------
T="$TMPROOT/dir-tally"
mk_chatty_suite "$T" equals   'PASS=805 FAIL=0'
mk_chatty_suite "$T" colons   'passed: 8, failed: 0'
mk_chatty_suite "$T" reversed '12 passed, 0 failed'
mk_chatty_suite "$T" spaced   'passed 15, failed 0'
out_tally="$(bash "$RUNNER" "$T" 2>&1)"
for want in 'PASS=805 FAIL=0' 'passed: 8, failed: 0' '12 passed, 0 failed' 'passed 15, failed 0'; do
  grep -qF "$want" <<< "$out_tally" \
    && check "the score column shows the tally '$want'" ok \
    || check "the score column shows the tally '$want'" "out=$out_tally"
done
grep -q 'wording mentions' <<< "$out_tally" \
  && check "and not a chattier line from further down" "it printed a per-check line instead" \
  || check "and not a chattier line from further down" ok

# The tally is not decoration: a suite that exits 0 while its own count says otherwise is caught by
# it, and that is the only thing reading it. Both spellings, because the two forms are read in a
# fixed order and the fallback is the half that is easy to leave broken (L151).
for spelling in 'PASS=1 FAIL=3' '1 passed, 3 failed'; do
  L="$TMPROOT/dir-liar-$(printf '%s' "$spelling" | tr -c 'a-zA-Z0-9' '-')"
  mk_chatty_suite "$L" liar "$spelling"
  out_liar="$(bash "$RUNNER" "$L" 2>&1)"; code_liar=$?
  [ "$code_liar" -ne 0 ] \
    && check "a suite exiting 0 while reporting '$spelling' is still a failure" ok \
    || check "a suite exiting 0 while reporting '$spelling' is still a failure" "exit=$code_liar out=$out_liar"
done
# And the control: the same shape reporting ZERO failures must still pass, or the check above is
# satisfied by a runner that calls everything a failure.
Z="$TMPROOT/dir-zero"; mk_chatty_suite "$Z" honest 'PASS=1 FAIL=0'
bash "$RUNNER" "$Z" >/dev/null 2>&1 \
  && check "and the same shape reporting no failures still passes" ok \
  || check "and the same shape reporting no failures still passes" "it was called a failure"

# ---------------------------------------------------------------------------
# The agreed result line. Every suite in this repo prints `SUITE-RESULT passed=<n> failed=<n>` as
# the last thing it says, and the runner reads that EXACTLY rather than recognising a score in
# prose (claude-config#126). The marker is assembled at runtime so this file is not itself an
# occurrence of it.
# ---------------------------------------------------------------------------
MARK="SUITE""-RESULT"
mk_result_suite() { # mk_result_suite <dir> <name> <passed> <failed> <exit>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "  ok: a line that mentions something that passed"\n'
    printf 'echo "  ok: and something else that failed"\n'
    printf 'echo "PASS=999 FAIL=42"\n'
    printf 'printf %s\\\\n "%s passed=%s failed=%s"\n' "'%s'" "$MARK" "$3" "$4"
    printf 'exit %s\n' "$5"
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}

R="$TMPROOT/dir-resultline"
mk_result_suite "$R" clean 12 0 0
out_r="$(bash "$RUNNER" "$R" 2>&1)"; code_r=$?
[ "$code_r" -eq 0 ] \
  && check "a suite whose result line says no failures passes" ok \
  || check "a suite whose result line says no failures passes" "exit=$code_r out=$out_r"
grep -q '12 passed, 0 failed' <<< "$out_r" \
  && check "and its score is shown in one uniform shape" ok \
  || check "and its score is shown in one uniform shape" "out=$out_r"
# The fixture deliberately also prints `PASS=999 FAIL=42` and two chatty lines. The result line
# has to win, or the runner is still recognising a score rather than reading one.
grep -q '999' <<< "$out_r" \
  && check "and a misleading prose tally on the same run is ignored" "it read 999" \
  || check "and a misleading prose tally on the same run is ignored" ok
grep -qi 'NO RESULT LINE' <<< "$out_r" \
  && check "and nothing is reported as having been guessed" "it said it guessed" \
  || check "and nothing is reported as having been guessed" ok

# A suite that exits 0 while its own result line reports failures is still a failure. The line is
# the authority on the count, and the exit code is the authority on the run; either one saying
# something went wrong is enough.
R2="$TMPROOT/dir-resultliar"
mk_result_suite "$R2" liar 3 2 0
out_r2="$(bash "$RUNNER" "$R2" 2>&1)"; code_r2=$?
[ "$code_r2" -ne 0 ] \
  && check "a suite exiting 0 while its result line reports failures is caught" ok \
  || check "a suite exiting 0 while its result line reports failures is caught" "exit=$code_r2 out=$out_r2"

# A suite with NO result line is still run and still judged, and the runner SAYS it had to guess.
# A reader that quietly falls back is how two scoring defects survived, so drift back to guessing
# has to be visible rather than comfortable.
R3="$TMPROOT/dir-noresult"
mk_chatty_suite "$R3" oldstyle 'passed: 5, failed: 0'
out_r3="$(bash "$RUNNER" "$R3" 2>&1)"; code_r3=$?
[ "$code_r3" -eq 0 ] \
  && check "a suite with no result line still runs and still passes" ok \
  || check "a suite with no result line still runs and still passes" "exit=$code_r3 out=$out_r3"
grep -qi 'NO RESULT LINE' <<< "$out_r3" \
  && check "and the runner says out loud that it guessed" ok \
  || check "and the runner says out loud that it guessed" "out=$out_r3"
named_in_report "and names which suite it guessed for" '^NO RESULT LINE from:.* test-oldstyle\.sh( |$)' test-oldstyle.sh "$out_r3"

# ---------------------------------------------------------------------------
# Running several suites at once (claude-config#125). The suites are independent and each writes a
# self contained verdict, so the only things that can go wrong are ordering and bookkeeping: a
# report whose lines arrive in whatever order the machine finished them is not comparable between
# runs, and a failure that lands while another suite is still going must still fail the run.
#
# The fixtures below finish in a deliberately different order from the one they must be REPORTED
# in, so a runner that simply prints as results arrive cannot pass.
# ---------------------------------------------------------------------------
mk_slow_suite() { # mk_slow_suite <dir> <name> <sleep seconds> <failed count> <exit>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    # Each one records when it STARTED and when it FINISHED. The check below asks whether their
    # intervals OVERLAP, which is a fact about what happened rather than a duration, so a loaded
    # machine cannot turn it into a false failure. Comparing wall clock did exactly that: with the
    # whole repo running side by side, three sleeps of 3, 1 and 0 seconds took 4 seconds together,
    # written down 2026-08-21, and the check called that "no better than sequential" when they had
    # in fact all overlapped.
    printf 'date +%%s > "$(dirname "$0")/%s.start"\n' "$2"
    printf 'sleep %s\n' "$3"
    printf 'date +%%s > "$(dirname "$0")/%s.end"\n' "$2"
    printf 'printf %s\\\\n "%s passed=1 failed=%s"\n' "'%s'" "$MARK" "$4"
    printf 'exit %s\n' "$5"
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
overlaps() { # overlaps <dir> <nameA> <nameB>  -> true when the two ran at the same time
  local as ae bs be
  as="$(cat "$1/$2.start" 2>/dev/null)"; ae="$(cat "$1/$2.end" 2>/dev/null)"
  bs="$(cat "$1/$3.start" 2>/dev/null)"; be="$(cat "$1/$3.end" 2>/dev/null)"
  case "$as$ae$bs$be" in ''|*[!0-9]*) return 1 ;; esac
  [ "$as" -le "$be" ] && [ "$bs" -le "$ae" ]
}

P="$TMPROOT/dir-parallel"
mk_slow_suite "$P" aaa 3 0 0     # first alphabetically, finishes LAST
mk_slow_suite "$P" bbb 1 0 0
mk_slow_suite "$P" ccc 0 0 0     # last alphabetically, finishes FIRST

wall_begin staggered-parallel-run
out_par="$(HOOK_TESTS_JOBS=4 bash "$RUNNER" "$P" 2>&1)"; code_par=$?
wall_at_least 3; par_rc=$?; par_elapsed="$WALL_TOOK"

[ "$code_par" -eq 0 ] \
  && check "three suites run at once all pass" ok \
  || check "three suites run at once all pass" "exit=$code_par out=$out_par"
for n in aaa bbb ccc; do
  grep -q "test-$n.sh" <<< "$out_par" \
    && check "and test-$n.sh was run and reported" ok \
    || check "and test-$n.sh was run and reported" "out=$out_par"
done
# The order on the page is the order they were FOUND, not the order they finished. Without this a
# report cannot be compared against the last one, and a suite that moved is indistinguishable from
# a suite that got slower.
# Read off the RESULT LINES alone, not off the whole page. Since #150 the run also ends with the
# slowest suites named, which is deliberately in duration order, so a match over everything counts
# each suite twice and the two orders are read as one (L135).
order="$(printf '%s\n' "$out_par" | grep -E '^ +(ok|FAIL) +test-' | grep -oE 'test-(aaa|bbb|ccc)\.sh' | tr '\n' ' ')"
[ "$order" = "test-aaa.sh test-bbb.sh test-ccc.sh " ] \
  && check "and they are reported in a stable order, not in the order they finished" ok \
  || check "and they are reported in a stable order, not in the order they finished" "order was: $order"
# The control for the fixture: the sleeps really do make them finish in the opposite order, so the
# ordering check is not satisfied by three suites that all finished instantly (L159).
[ "$par_rc" = 0 ] \
  && check "the fixture really did stagger their finishing times" ok \
  || check "the fixture really did stagger their finishing times" "the whole run took ${par_elapsed}s, so nothing was staggered"
# And they really did run AT THE SAME TIME. Asked as an overlap of the intervals they recorded for
# themselves, never as a wall clock comparison: this suite runs alongside every other one in the
# repo, so an absolute duration measures the machine's load rather than the runner (L102, L209).
overlaps "$P" aaa ccc \
  && check "and they ran at the same time rather than one after another" ok \
  || check "and they ran at the same time rather than one after another" "aaa ran $(cat "$P/aaa.start" 2>/dev/null) to $(cat "$P/aaa.end" 2>/dev/null), ccc ran $(cat "$P/ccc.start" 2>/dev/null) to $(cat "$P/ccc.end" 2>/dev/null)"
# The control for THAT: one at a time, they must NOT overlap, or the check above is satisfied by an
# overlap test that always says yes (L159).
rm -f "$P"/*.start "$P"/*.end
HOOK_TESTS_JOBS=1 bash "$RUNNER" "$P" >/dev/null 2>&1
overlaps "$P" aaa ccc \
  && check "and one at a time they do not overlap, so the test can tell the difference" "they overlapped anyway" \
  || check "and one at a time they do not overlap, so the test can tell the difference" ok

# A lane whose suite the runner may not signal-test is not freed (claude-config#4163). kill -0 exits
# 1 for a process the shell may not signal, under a sandbox that refuses signals, as for one that has
# gone, and the runner freed the lane and ran more suites at once than its cap. The first suite to
# start names its lane's process; the stand in refuses kill -0 of it while it lives, in bash's words,
# counts each refusal, and passes the rest to the real kill. The first suite waits for two looks at
# its lane, or for the second suite to start beside it, and says which came first.
LR="$TMPROOT/dir-lane-refused"
mkdir -p "$LR"
LR_LIB="$DIR/lib/hang-wait.sh"
mk_lane_suite(){ # mk_lane_suite <name>
  {
    printf '#!/usr/bin/env bash\n'
    printf 'if mkdir %q 2>/dev/null; then\n' "$LR/first"
    printf '  echo "$PPID" > %q\n' "$LR/refused.pid"
    printf '  . %q\n' "$LR_LIB"
    # Braced, because bash opens `< looks` before the 2>/dev/null after it, so a look before the
    # file exists said so on stderr in the shape of a line that did not run.
    printf '  hang_wait %q 0.05\n' "[ \"\$({ wc -l < '$LR/looks'; } 2>/dev/null || echo 0)\" -ge 2 ] || [ -e '$LR/second.started' ]"
    printf '  if [ -e %q ]; then echo overlapped > %q; else echo apart > %q; fi\n' "$LR/second.started" "$LR/verdict" "$LR/verdict"
    printf 'else\n'
    printf '  touch %q\n' "$LR/second.started"
    printf 'fi\n'
    printf 'echo "SUITE-RESULT passed=1 failed=0"\n'
  } > "$LR/test-$1.sh"
  chmod +x "$LR/test-$1.sh"
}
mk_lane_suite lanea
mk_lane_suite laneb
out_lr="$(kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && [ "$2" = "$(cat "$LR/refused.pid" 2>/dev/null)" ] && builtin kill -0 "$2" 2>/dev/null; then echo "$2" >> "$LR/looks"; echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }
  export -f kill; export LR; HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 HOOK_TESTS_JOBS=1 bash "$RUNNER" "$LR" 2>&1)"; code_lr=$?
[ "$(cat "$LR/verdict" 2>/dev/null)" = apart ] \
  && check "#4163 a lane whose suite cannot be signal-tested is not freed, so one at a time stays one at a time" ok \
  || check "#4163 a lane whose suite cannot be signal-tested is not freed, so one at a time stays one at a time" "verdict=$(cat "$LR/verdict" 2>/dev/null) looks=$(wc -l < "$LR/looks" 2>/dev/null) exit=$code_lr"
[ "$code_lr" -eq 0 ] && [ -e "$LR/second.started" ] \
  && check "#4163 control: once that suite has gone its lane is freed and the next suite runs" ok \
  || check "#4163 control: once that suite has gone its lane is freed and the next suite runs" "exit=$code_lr out=$out_lr"

# A failure among them still fails the run and is still named, even though it finishes first.
PF="$TMPROOT/dir-parallel-fail"
mk_slow_suite "$PF" slow 2 0 0
mk_slow_suite "$PF" quick 0 2 1
out_pf="$(HOOK_TESTS_JOBS=4 bash "$RUNNER" "$PF" 2>&1)"; code_pf=$?
[ "$code_pf" -ne 0 ] \
  && check "a suite that fails while another is still running fails the run" ok \
  || check "a suite that fails while another is still running fails the run" "exit=$code_pf out=$out_pf"
named_in_report "and is named" '^ +FAIL +test-quick\.sh ' test-quick.sh "$out_pf"

# A SUITE THAT READS ITS STDIN must not eat the runner's list of what to launch next. The launch
# loop read that list from a here-document, and under the Mac's bash 3.2 every suite started inside
# the loop shared it as stdin, so a suite reading stdin to the end (a hook driven with no input
# given) took every name still waiting. Each of those then reported "left no exit status, so it
# was killed or never started", with "load average could not be read" beside it, and passed when
# rerun alone: 93 of 101 on 2026-10-13. Linux CI's bash never showed it. The reader goes first and
# holds both slots' attention, so the names after it are still waiting when it reads.
SI="$TMPROOT/dir-stdin"
mkdir -p "$SI"
printf '#!/usr/bin/env bash\ncat > "$(dirname "$0")/aaa.stdin"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$SI/test-aaa.sh"
for n in bbb ccc ddd eee fff; do mk_suite "$SI" "$n" 0; done
out_si="$(HOOK_TESTS_TIMINGS= HOOK_TESTS_JOBS=2 HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$SI" 2>&1)"; code_si=$?
si_ran="$(printf '%s\n' "$out_si" | grep -cE '^ +ok +test-' || true)"
[ "$code_si" -eq 0 ] && [ "$si_ran" = "6" ] \
  && check "a suite reading its stdin does not stop the suites after it from being launched" ok \
  || check "a suite reading its stdin does not stop the suites after it from being launched" "exit=$code_si, $si_ran of 6 ran: $out_si"
[ -f "$SI/aaa.stdin" ] && [ ! -s "$SI/aaa.stdin" ] \
  && check "and the suite reading stdin is handed nothing, never the runner's own input" ok \
  || check "and the suite reading stdin is handed nothing, never the runner's own input" "it read: $(head -c 300 "$SI/aaa.stdin" 2>/dev/null)"

# And no suite reads the Mac's REAL sleep record (2026-10-13). Sleep aware hooks go quiet while it
# says asleep, so their suites failed on the first run made during a night of sleep mode and passed
# on CI, which has no record. Every suite is handed a record of its own, which does not exist.
SR="$TMPROOT/dir-sleep-record"
mkdir -p "$SR"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${CLAUDE_SLEEP_RECORD:-}" > "$(dirname "$0")/record.seen"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$SR/test-sleep-record.sh"
HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$SR" >/dev/null 2>&1
sr_seen="$(cat "$SR/record.seen" 2>/dev/null)"
case "$sr_seen" in
  '') check "every suite is handed a sleep record of its own" "it was handed none, so it read the real one" ;;
  "$HOME/.claude/"*) check "every suite is handed a sleep record of its own" "it was handed the real one: $sr_seen" ;;
  *) [ ! -e "$sr_seen" ] \
       && check "every suite is handed a sleep record of its own" ok \
       || check "every suite is handed a sleep record of its own" "the record it was handed exists: $sr_seen" ;;
esac

# And no suite appends to the Mac's REAL sync log (claude-config#1486). claude-sync logs into
# ~/.claude-sync.log only for this user's own config, so a suite that runs it against a fixture home
# logs nowhere; but one that points HOME at the real home, or names the user's own config, would
# still append there, and the watcher's log is not a place test lines belong. Every suite is handed
# a log of its own, which does not exist yet. Run with the variable cleared, so a value an outer
# runner exported cannot pass for this runner's own.
SL="$TMPROOT/dir-sync-log"
mkdir -p "$SL"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${SYNC_LOG_FILE:-}" > "$(dirname "$0")/log.seen"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$SL/test-sync-log.sh"
env -u SYNC_LOG_FILE HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$SL" >/dev/null 2>&1
sl_seen="$(cat "$SL/log.seen" 2>/dev/null)"
case "$sl_seen" in
  '') check "every suite is handed a sync log of its own" "it was handed none, so claude-sync run as the user's own config would append to the real one" ;;
  "$HOME/.claude-sync.log") check "every suite is handed a sync log of its own" "it was handed the real one: $sl_seen" ;;
  *) [ ! -e "$sl_seen" ] \
       && check "every suite is handed a sync log of its own" ok \
       || check "every suite is handed a sync log of its own" "the log it was handed exists: $sl_seen" ;;
esac

# And no suite records a refusal in the Mac's REAL record of wrapped command refusals
# (claude-config#1492), whose counts decide how that refusal is narrowed: a suite driving
# check-wrapped-commands.sh without pointing it elsewhere would count its fixtures as real use.
WR="$TMPROOT/dir-wrapped-refusals"
mkdir -p "$WR"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${WRAPPED_REFUSAL_LEDGER_DIR:-}" > "$(dirname "$0")/ledger.seen"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$WR/test-wrapped-ledger.sh"
env -u WRAPPED_REFUSAL_LEDGER_DIR HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$WR" >/dev/null 2>&1
wr_seen="$(cat "$WR/ledger.seen" 2>/dev/null)"
case "$wr_seen" in
  '') check "every suite is handed a wrapped refusal record of its own" "it was handed none, so the gate would record into the real one" ;;
  "$HOME/.claude/"*) check "every suite is handed a wrapped refusal record of its own" "it was handed the real one: $wr_seen" ;;
  *) [ ! -e "$wr_seen" ] \
       && check "every suite is handed a wrapped refusal record of its own" ok \
       || check "every suite is handed a wrapped refusal record of its own" "the record it was handed exists: $wr_seen" ;;
esac

# And none records a refused GitHub sign in in the Mac's REAL record (claude-config#1626), whose count
# across runs is what says this Mac's keyring read is failing often: a suite faking a 401 through any
# merge gate without pointing it elsewhere would raise that count with fixtures.
GS="$TMPROOT/dir-signin-ledger"
mkdir -p "$GS"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${MT_SIGNIN_LEDGER_DIR:-}" > "$(dirname "$0")/ledger.seen"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$GS/test-signin-ledger.sh"
env -u MT_SIGNIN_LEDGER_DIR HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$GS" >/dev/null 2>&1
gs_seen="$(cat "$GS/ledger.seen" 2>/dev/null)"
case "$gs_seen" in
  '') check "every suite is handed a refused sign in record of its own" "it was handed none, so a merge gate would record into the real one" ;;
  "$HOME/.claude/"*) check "every suite is handed a refused sign in record of its own" "it was handed the real one: $gs_seen" ;;
  *) [ ! -e "$gs_seen" ] \
       && check "every suite is handed a refused sign in record of its own" ok \
       || check "every suite is handed a refused sign in record of its own" "the record it was handed exists: $gs_seen" ;;
esac

# And none publishes a phase record where the load window reads the Mac's real ones (claude-config#1730):
# a suite that starts a lessons review without pointing it elsewhere would have the window wait for
# its fixture reviews.
PH="$TMPROOT/dir-merge-phases"
mkdir -p "$PH"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${MWR_PHASE_DIR:-}" > "$(dirname "$0")/phases.seen"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$PH/test-merge-phases.sh"
env -u MWR_PHASE_DIR HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$PH" >/dev/null 2>&1
ph_seen="$(cat "$PH/phases.seen" 2>/dev/null)"
case "$ph_seen" in
  '') check "every suite is handed a phase record folder of its own" "it was handed none, so a lessons review would publish into the real one" ;;
  "$HOME/.claude/"*) check "every suite is handed a phase record folder of its own" "it was handed the real one: $ph_seen" ;;
  *) [ ! -e "$ph_seen" ] \
       && check "every suite is handed a phase record folder of its own" ok \
       || check "every suite is handed a phase record folder of its own" "the folder it was handed exists: $ph_seen" ;;
esac

# And every launch in THIS file runs against a config folder of its own, never Dan's real ~/.claude
# (claude-config#1970). Measured on 2026-10-31 with every runner launch of a full run traced: 151
# launches from this file had CLAUDE_HOME unset, so each bracketed the real folder, and run on its own
# nothing enclosed them (#1964 covers only a run under the runner). Asked of a fixture suite, as the
# seams above are, so it is what a launch here really inherits rather than what an assignment says.
FH="$TMPROOT/dir-fixture-home"
mkdir -p "$FH"
printf '#!/usr/bin/env bash\nfor v in CLAUDE_HOME SYNC_CLONE_REGISTRY SYNC_ZSHRC SYNC_WATCH_PID_FILE SYNC_HOLD_FILE; do printf "%%s=%%s\\n" "$v" "${!v-unset}"; done > "$(dirname "$0")/home.seen"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$FH/test-fixture-home.sh"
HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$FH" >/dev/null 2>&1
fh_bad=""
fh_n=0
while IFS= read -r fh_line; do
  [ -n "$fh_line" ] || continue
  fh_n=$((fh_n + 1))
  case "${fh_line#*=}" in "$TMPROOT"/*) ;; *) fh_bad="$fh_bad $fh_line" ;; esac
done < "$FH/home.seen"
[ "$fh_n" -eq 5 ] && [ -z "$fh_bad" ] \
  && check "#1970 every launch here runs against a config folder and Mac stores of its own" ok \
  || check "#1970 every launch here runs against a config folder and Mac stores of its own" "read $fh_n of 5, outside this suite's throwaway directory:$fh_bad"

# One at a time is the escape hatch, and it has to keep working: it is what somebody reaches for
# when a suite only fails alongside others.
out_seq="$(HOOK_TESTS_JOBS=1 bash "$RUNNER" "$P" 2>&1)"; code_seq=$?
[ "$code_seq" -eq 0 ] \
  && check "one at a time still works" ok || check "one at a time still works" "exit=$code_seq out=$out_seq"
seq_order="$(printf '%s\n' "$out_seq" | grep -E '^ +(ok|FAIL) +test-' | grep -oE 'test-(aaa|bbb|ccc)\.sh' | tr '\n' ' ')"
[ "$seq_order" = "$order" ] \
  && check "and reports in the same order as a parallel run" ok \
  || check "and reports in the same order as a parallel run" "sequential: $seq_order  parallel: $order"

# A job count nobody can read must be refused, not guessed at: it decides how much runs at once,
# and guessing could mean either no parallelism at all or a fork bomb (L50).
# A count with a leading zero is the number written, never octal (claude-config#1948): bash
# arithmetic read 08 as an error and 010 as 8, so the counts are handed back with the zeros cut.
out_oct="$(HOOK_TESTS_BUDGET=08 HOOK_TESTS_JOBS=02 bash "$RUNNER" "$P" 2>&1)"; code_oct=$?
[ "$code_oct" -eq 0 ] \
  && check "#1948 a budget of 08 and a job count of 02 run as 8 and 2" ok \
  || check "#1948 a budget of 08 and a job count of 02 run as 8 and 2" "exit $code_oct: ${out_oct:0:300}"
# 00 is zero too (claude-config#1948): only a literal 0 was refused, so 00 passed as a count.
for bad in 0 00 -2 lots ''; do
  out_bad_jobs="$(HOOK_TESTS_JOBS="$bad" bash "$RUNNER" "$P" 2>&1)"; code_bad_jobs=$?
  [ "$code_bad_jobs" -ne 0 ] \
    && check "a job count of '$bad' is refused rather than guessed at" ok \
    || check "a job count of '$bad' is refused rather than guessed at" "it ran anyway"
done

# ---------------------------------------------------------------------------
# A directory it was told to read that holds no suite at all. This is the one that has to stay a
# failure: reading nothing and reading everything green look identical otherwise (L98), and now
# that several directories are read, one of them going empty is a real way to lose coverage.
# ---------------------------------------------------------------------------
EMPTY="$TMPROOT/dir-empty"; mkdir -p "$EMPTY"
out_empty="$(bash "$RUNNER" "$A" "$EMPTY" 2>&1)"; code_empty=$?
[ "$code_empty" -ne 0 ] \
  && check "a directory holding no suite is a failure, not a quiet pass" ok \
  || check "a directory holding no suite is a failure, not a quiet pass" "exit=$code_empty out=$out_empty"
grep -q "$EMPTY" <<< "$out_empty" \
  && check "and it says which directory was empty" ok \
  || check "and it says which directory was empty" "out=$out_empty"

out_missing="$(bash "$RUNNER" "$TMPROOT/not-here" 2>&1)"; code_missing=$?
[ "$code_missing" -ne 0 ] \
  && check "a directory that does not exist is a failure too" ok \
  || check "a directory that does not exist is a failure too" "exit=$code_missing"

# ---------------------------------------------------------------------------
# Discovery: with nothing named, every directory in the repo holding a suite is read, not just the
# one the runner lives in. The fixture puts one WHERE THE RUNNER IS and one three levels away, and
# the far one is the whole point.
# ---------------------------------------------------------------------------
REPO="$TMPROOT/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
mk_suite "$REPO/payload/hooks" near 0
mk_suite "$REPO/payload/skills/thing" faraway 0
mk_suite "$REPO/tests" middle 0
printf 'not a suite\n' > "$REPO/payload/hooks/helper.sh"
git -C "$REPO" add -A >/dev/null 2>&1
out_disc="$(HOOK_TESTS_ROOT="$REPO" bash "$RUNNER" 2>&1)"; code_disc=$?
[ "$code_disc" -eq 0 ] \
  && check "discovery over a repo passes when every suite passes" ok \
  || check "discovery over a repo passes when every suite passes" "exit=$code_disc out=$out_disc"
named_in_report "a suite three directories away from the runner is run" '^ +ok +test-faraway\.sh ' test-faraway.sh "$out_disc"
named_in_report "and so is every other one in the repo (middle)" '^ +ok +test-middle\.sh ' test-middle.sh "$out_disc"
named_in_report "and so is every other one in the repo (near)" '^ +ok +test-near\.sh ' test-near.sh "$out_disc"
grep -q 'helper.sh' <<< "$out_disc" \
  && check "a script that is not a suite is not run" "it ran helper.sh" \
  || check "a script that is not a suite is not run" ok

# The count is said out loud, both halves. A run that read four directories and one that read one
# are different facts, and neither can be told from the other by "everything passed" (L11).
grep -qE '3 (suite|director)' <<< "$out_disc" \
  && check "it says how much it read" ok \
  || check "it says how much it read" "out=$out_disc"

# A failing suite in the far directory still fails the discovered run, or the discovery is
# decoration: it would have found the suite and not cared what it said.
mk_suite "$REPO/payload/skills/thing" broken 1
git -C "$REPO" add -A >/dev/null 2>&1
out_disc_bad="$(HOOK_TESTS_ROOT="$REPO" bash "$RUNNER" 2>&1)"; code_disc_bad=$?
[ "$code_disc_bad" -ne 0 ] \
  && check "and a failure in a discovered directory fails the run" ok \
  || check "and a failure in a discovered directory fails the run" "exit=$code_disc_bad out=$out_disc_bad"

# ---------------------------------------------------------------------------
# A repo with no suites at all, and a root that is not a repo. Both are ways of discovering
# nothing, and both must refuse rather than report a clean run.
# ---------------------------------------------------------------------------
BARE="$TMPROOT/bare"; mkdir -p "$BARE"; git -C "$BARE" init -q
printf 'x\n' > "$BARE/readme.md"; git -C "$BARE" add -A >/dev/null 2>&1
out_bare="$(HOOK_TESTS_ROOT="$BARE" bash "$RUNNER" 2>&1)"; code_bare=$?
[ "$code_bare" -ne 0 ] \
  && check "a repo holding no suite at all is refused" ok \
  || check "a repo holding no suite at all is refused" "exit=$code_bare out=$out_bare"

# ---------------------------------------------------------------------------
# The real repo this file lives in is asked which directories the runner would read in
# test-run-all-tests-real-tree.sh, beside the other checks that read this repository rather than a
# fixture, so the gate before a push runs those without running this whole file (claude-config#1997).
# Every other case here reads a tree it builds itself, not the repository.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# A deployed copy, reproduced rather than reasoned about (claude-config#155).
# ---------------------------------------------------------------------------
# That suite's branch for a copy with no repository above it only runs where there is no
# repository, which is never true from the checkout,
# so on its own it is a branch nothing exercises: every outcome a contract names has to be
# PRODUCED by a test, not merely be reachable (L151). So a copy of the runner and two suites is
# put somewhere with no repository above it, and run exactly as the documented command runs it.
DEP="$TMPROOT/deployed"
mkdir -p "$DEP"
cp "$RUNNER" "$DEP/run-all-tests.sh"
# The libraries it cannot run without, as an installed copy always has them beside it (#1948,
# #2156: the list of throwaway records every suite is handed).
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$DEP/lib" whole-number.sh suite-isolation.sh pid-lock.sh run-clock.sh >/dev/null \
  || check "#2204 the runner's helpers could be installed with what they source" "the install refused"
mk_suite "$DEP" plain 0
mk_notrun_suite "$DEP" auditsrepo "needs the repository, and there is none here"
# HOOK_TESTS_RUNNING is unset for this one call. It is set whenever this suite is itself being run
# by the runner, and a bare invocation from inside a run is refused outright because that is how
# the runner recurses into itself without end. Here it cannot: this directory holds two fixture
# suites and neither invokes a runner. Unsetting it is also what the real case looks like, since
# the documented command is typed into a fresh shell.
out_dep="$(cd "$DEP" && env -u HOOK_TESTS_RUNNING bash "$DEP/run-all-tests.sh" 2>&1)"; code_dep=$?
[ "$code_dep" -eq 0 ] \
  && check "#155 a deployed copy with no repo above it does not report red" ok \
  || check "#155 a deployed copy with no repo above it does not report red" "exit=$code_dep out=$out_dep"
# The control for the fixture (L159): it really is a place with no repository, or the check above
# is passing because it quietly found one and ran normally.
case "$out_dep" in
  *"no repo above"*) check "#155 the fixture really is a copy with no repo above it" ok ;;
  *) check "#155 the fixture really is a copy with no repo above it" "out=$out_dep" ;;
esac
printf '%s\n' "$out_dep" | grep -E '^ +NOT RUN +test-auditsrepo\.sh' > /dev/null \
  && check "#155 and the repo-auditing suite there is reported as NOT RUN" ok \
  || check "#155 and the repo-auditing suite there is reported as NOT RUN" "out=$out_dep"
printf '%s\n' "$out_dep" | grep -E '^ +ok +test-plain\.sh' > /dev/null \
  && check "#155 while the suite beside it is still run and still reported" ok \
  || check "#155 while the suite beside it is still run and still reported" "out=$out_dep"

# ---------------------------------------------------------------------------
# How much of the machine a run may take is ONE number (claude-config#136).
#
# The runner starts up to HOOK_TESTS_JOBS suites at once, and one of those suites splits itself
# into shards of its own. Nothing related the two, so a four core runner could be running a dozen
# heavy processes, each spawning git and python. It never failed outright, which is the problem:
# oversubscription makes timing sensitive checks intermittently wrong rather than red, and the
# suite's own deadline guard was measured firing at 1192s against a normal 200 on a loaded Mac,
# written down 2026-08-21.
#
# So the runner now holds a budget and derives BOTH halves from it: how many suites run at once,
# and how many slots each of them may take. Their product is the budget rather than the product of
# two numbers nobody compared. The budget is pinned in every check below rather than read off this
# machine, because the arithmetic is what is being tested and a machine's core count would decide
# the answer (L504).
# ---------------------------------------------------------------------------
# The grant is written to a FILE rather than printed. A passing suite's own output is not shown by
# the runner at all, so a fixture that only echoed would be checked against a report that never
# carries it, and every check below would fail for a reason unrelated to the grant.
mk_slot_suite() { # mk_slot_suite <dir> <name>   -- a suite that records the grant it was handed
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf "%%s\\n" "${HOOK_TESTS_SLOTS:-<unset>}" > "$(dirname "$0")/%s.slots"\n' "$2"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
slots_seen() { # slots_seen <dir> <name>   -- what that suite was handed, or nothing
  cat "$1/$2.slots" 2>/dev/null
}

S2="$TMPROOT/slots-two"
mk_slot_suite "$S2" one
mk_slot_suite "$S2" two
out_sl="$(HOOK_TESTS_BUDGET=8 bash "$RUNNER" "$S2" 2>&1)"; code_sl=$?
[ "$code_sl" -eq 0 ] \
  && check "a run with a budget of 8 and two suites passes" ok \
  || check "a run with a budget of 8 and two suites passes" "exit=$code_sl out=$out_sl"
# Two suites, so two run at once, so each may take four of the eight. The grant has to REACH the
# suite: a budget the runner works out and keeps to itself changes nothing about what starts (L3).
[ "$(slots_seen "$S2" one)" = 4 ] && [ "$(slots_seen "$S2" two)" = 4 ] \
  && check "and both suites were handed four slots each" ok \
  || check "and both suites were handed four slots each" "one=$(slots_seen "$S2" one) two=$(slots_seen "$S2" two)"
# Said out loud, on one line, with the product spelled out. The number that matters is what will
# be in flight, and it was previously the product of two numbers printed nowhere (L182).
case "$out_sl" in
  *"at most 8 process(es) at once, against a budget of 8"*) check "and the run says how many processes that adds up to" ok ;;
  *) check "and the run says how many processes that adds up to" "out=$out_sl" ;;
esac

# One suite takes the whole budget, because nothing else is running beside it. This is what keeps
# `run-all-tests.sh tests/` fast: the long suite still shards as wide as the machine allows.
S1="$TMPROOT/slots-one"
mk_slot_suite "$S1" only
out_s1="$(HOOK_TESTS_BUDGET=6 bash "$RUNNER" "$S1" 2>&1)"
[ "$(slots_seen "$S1" only)" = 6 ] \
  && check "a single suite is handed the whole budget" ok \
  || check "a single suite is handed the whole budget" "it was handed '$(slots_seen "$S1" only)', out=$out_s1"

# The long pole (claude-config#139). The budget used to divide itself equally between the suites
# running at once, so the one suite taking most of the wall clock got no more of the machine than a
# suite finishing in a second: measured on this Mac on 2026-08-21, 124 seconds against 88 the old
# oversubscribed way. The suites are launched longest first, so the first launch is the one worth spending on, and
# it is granted the largest share the budget allows while still leaving every other suite that can
# run alongside it a slot of its own.
#
# Never more than half the budget while anything else has to run, which is the other half of the
# rule: a grant is fixed for the life of the suite, so handing one suite most of the machine would
# leave a second long suite crawling on the remainder for the whole run, which is the same defect
# one level down.
#
# Asserted on the FIRST launch only. Which grant a later suite receives depends on which share came
# free first, and asserting on that would be asserting on the machine's mood.
SLP="$TMPROOT/slots-long-pole"
mk_slot_suite "$SLP" biggest
for n in two three four five; do mk_slot_suite "$SLP" "$n"; done
# Longest first is judged by file size, so the one that must launch first is made the largest.
printf '# %s\n' "$(head -c 400 /dev/zero | tr '\0' 'x')" >> "$SLP/test-biggest.sh"
out_lp="$(HOOK_TESTS_BUDGET=8 HOOK_TESTS_JOBS=4 bash "$RUNNER" "$SLP" 2>&1)"
[ "$(slots_seen "$SLP" biggest)" = 4 ] \
  && check "the suite launched first is granted half the budget, not an equal share" ok \
  || check "the suite launched first is granted half the budget, not an equal share" "it was handed '$(slots_seen "$SLP" biggest)', out=$out_lp"
# Every other suite still gets a real grant. A share that starves the rest to pay for the first one
# would be the same idle budget, moved.
# `sort -n | awk NR==1` rather than `head -1`, which leaves on its first line and can kill its own
# producer under pipefail (#132, L183).
lp_min="$(cat "$SLP"/*.slots 2>/dev/null | sort -n | awk 'NR==1')"
lp_n="$(cat "$SLP"/*.slots 2>/dev/null | grep -c .)"
[ "$lp_n" -eq 5 ] && [ -n "$lp_min" ] && [ "$lp_min" -ge 1 ] \
  && check "and every other suite is still granted at least one slot" ok \
  || check "and every other suite is still granted at least one slot" "5 expected, $lp_n recorded, smallest '$lp_min'"
# And the whole point of the budget: what is in flight still adds up to it and no more.
case "$out_lp" in
  *"at most 8 process(es) at once, against a budget of 8"*)
    check "and the shares still add up to the budget, not past it" ok ;;
  *) check "and the shares still add up to the budget, not past it" "out=$out_lp" ;;
esac

# And the other end: as many suites at once as the budget, so one slot each and no more in flight
# than before. The grant can never be zero, or a suite reading it would be told to start nothing.
S4="$TMPROOT/slots-four"
for n in one two three four; do mk_slot_suite "$S4" "$n"; done
out_s4="$(HOOK_TESTS_BUDGET=4 HOOK_TESTS_JOBS=4 bash "$RUNNER" "$S4" 2>&1)"
[ "$(cat "$S4"/*.slots 2>/dev/null | sort -u)" = 1 ] && [ "$(cat "$S4"/*.slots 2>/dev/null | grep -c .)" -eq 4 ] \
  && check "four suites against a budget of four get one slot each" ok \
  || check "four suites against a budget of four get one slot each" "they were handed: $(cat "$S4"/*.slots 2>/dev/null | tr '\n' ' ')"
# The floor, proven rather than assumed: more suites at once than the budget still grants 1, never
# 0. Integer division is where a floor like this goes missing.
rm -f "$S4"/*.slots
out_s0="$(HOOK_TESTS_BUDGET=2 HOOK_TESTS_JOBS=4 bash "$RUNNER" "$S4" 2>&1)"
[ "$(cat "$S4"/*.slots 2>/dev/null | sort -u)" = 1 ] && [ "$(cat "$S4"/*.slots 2>/dev/null | grep -c .)" -eq 4 ] \
  && check "and a budget smaller than the suites at once still grants one slot, not none" ok \
  || check "and a budget smaller than the suites at once still grants one slot, not none" "they were handed: $(cat "$S4"/*.slots 2>/dev/null | tr '\n' ' ')"

# The configuration CI actually runs, pinned here rather than only described in the workflow. Two
# cores and a budget of four, with the job count left at its default: two suites at once and two
# slots each, so the sync suite still shards and #137's coverage check still runs somewhere other
# than the machine of whoever wrote it (L88, L98). Nothing else in this suite covers this shape,
# and a change to the shares could quietly take CI back to one process per suite.
out_ci="$(HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$S2" 2>&1)"
case "$out_ci" in
  *"up to 2 suite(s) at once, 2 slot(s) each, so at most 4 process(es) at once, against a budget of 4"*)
    check "the budget CI sets still buys two suites at once with two slots each" ok ;;
  *) check "the budget CI sets still buys two suites at once with two slots each" "out=$out_ci" ;;
esac

# A small machine is where the arithmetic goes wrong quietly. The CI runner has two cores, and
# half of two is one, which would have run the 38 suites counted on 2026-08-21 strictly one after
# another while holding two slots for whichever one of them can use them. So the count of suites at once has a floor of two,
# capped by the budget itself, and the share follows from it. The numbers are asserted through the
# line the runner prints, which is the same line a person reads to see what is happening.
out_sm="$(HOOK_TESTS_BUDGET=2 bash "$RUNNER" "$S2" 2>&1)"
case "$out_sm" in
  *"up to 2 suite(s) at once, 1 slot(s) each, so at most 2 process(es) at once, against a budget of 2"*)
    check "a two core machine still runs two suites at once, one slot each" ok ;;
  *) check "a two core machine still runs two suites at once, one slot each" "out=$out_sm" ;;
esac
# And the floor never exceeds the budget: one core is one process, not two.
out_sm1="$(HOOK_TESTS_BUDGET=1 bash "$RUNNER" "$S2" 2>&1)"
case "$out_sm1" in
  *"up to 1 suite(s) at once, 1 slot(s) each, so at most 1 process(es) at once, against a budget of 1"*)
    check "a one core machine runs one suite at a time, one slot" ok ;;
  *) check "a one core machine runs one suite at a time, one slot" "out=$out_sm1" ;;
esac

# A budget nobody can read decides how many processes start, so it is refused rather than guessed
# at, exactly as HOOK_TESTS_JOBS already is (L50).
for bad in two 1.5 -3 0; do
  out_bb="$(HOOK_TESTS_BUDGET="$bad" bash "$RUNNER" "$S2" 2>&1)"; code_bb=$?
  case "$out_bb" in
    *"HOOK_TESTS_BUDGET='$bad'"*) named=1 ;;
    *) named=0 ;;
  esac
  [ "$code_bb" -ne 0 ] && [ "$named" -eq 1 ] \
    && check "a budget of '$bad' is refused, and named in the refusal" ok \
    || check "a budget of '$bad' is refused, and named in the refusal" "exit=$code_bb out=$out_bb"
done
# The control: a well formed budget is NOT refused, or every check above is satisfied by a runner
# that refuses everything (L159).
out_bg="$(HOOK_TESTS_BUDGET=8 bash "$RUNNER" "$S2" 2>&1)"
case "$out_bg" in
  *"HOOK_TESTS_BUDGET="*) check "the control: a well formed budget is not refused" "it refused 8: $out_bg" ;;
  *) check "the control: a well formed budget is not refused" ok ;;
esac

# ---------------------------------------------------------------------------
# The launch order follows MEASURED wall clock, not file size (claude-config#144).
# ---------------------------------------------------------------------------
# Lane 1 carries the largest share of the budget, and lane 1 is whatever launches first, so the
# launch order decides which suite the machine is spent on. It was decided by file SIZE, and the
# comment beside it said what that costs: bytes are not seconds. It was right only because the
# largest file happened to be the slowest suite, and the day that stopped being true the big share
# would go to a suite that cannot use it while the slow one ran on one slot, with nothing anywhere
# reporting a problem. The run would simply be slower, which is the symptom #139 existed to remove.
#
# So each run RECORDS what every suite actually cost, and the next run orders by that. The record
# is written by the run itself, never by hand: a hand written list of the slow ones is the thing
# the runner exists not to have (L96).
#
# Four suites against four lanes, deliberately. With five, the last one launches into whichever
# lane frees first, which can be lane 1 again, and then two suites report the largest share and
# the check cannot tell the order it was written to prove from the machine's mood.
TR="$TMPROOT/timed"
TSTORE="$TMPROOT/timed-store"
mkdir -p "$TR/suites" "$TSTORE"
for n in bigfile slowpoke three four; do mk_slot_suite "$TR/suites" "$n"; done
# The largest FILE is a suite that will turn out to be fast. That is the whole defect in one line.
printf '# %s\n' "$(head -c 400 /dev/zero | tr '\0' 'x')" >> "$TR/suites/test-bigfile.sh"

# First run: nothing has ever been measured, so the order falls back to size and the big file
# leads. This is also the control for every check below (L159): the store starts empty, so a run
# that wrote nothing and a run that read nothing would look alike without it.
out_t1="$(HOOK_TESTS_ROOT="$TR" HOOK_TESTS_TIMINGS="$TSTORE" HOOK_TESTS_BUDGET=8 HOOK_TESTS_JOBS=4 bash "$RUNNER" "$TR/suites" 2>&1)"; code_t1=$?
[ "$code_t1" -eq 0 ] \
  && check "#144 a first run, with nothing ever measured, passes" ok \
  || check "#144 a first run, with nothing ever measured, passes" "exit=$code_t1 out=$out_t1"
[ "$(slots_seen "$TR/suites" bigfile)" = 4 ] \
  && check "#144 and with no record to read, the largest file still leads" ok \
  || check "#144 and with no record to read, the largest file still leads" "bigfile=$(slots_seen "$TR/suites" bigfile) out=$out_t1"
# The run has to WRITE what it measured, or the next run has nothing to order by (L3, L46).
t_recs="$(ls "$TSTORE" 2>/dev/null | grep -c 'test-.*\.sh$' || true)"
[ "${t_recs:-0}" -eq 4 ] \
  && check "#144 the run records a wall clock for every suite it ran" ok \
  || check "#144 the run records a wall clock for every suite it ran" "$t_recs record(s) in $TSTORE: $(ls "$TSTORE" 2>/dev/null | tr '\n' ' ')"
# `awk NR==1` rather than `head -1`, which leaves on its first line and can kill its own producer
# under pipefail (#132, L183).
t_slow_rec="$(ls "$TSTORE" 2>/dev/null | grep 'test-slowpoke\.sh$' | awk 'NR==1')"
t_slow_line="$(cat "$TSTORE/$t_slow_rec" 2>/dev/null)"
case "$(printf '%s\n' "$t_slow_line" | awk 'NR == 1 { print $1 }')" in
  ''|*[!0-9]*) check "#144 and what it records is a whole number of seconds" "the record for test-slowpoke.sh reads '$t_slow_line'" ;;
  *) check "#144 and what it records is a whole number of seconds" ok ;;
esac
case "$(sed -E 's/[0-9]+/N/g' <<< "$t_slow_line")" in
  'N N N -') check "#219 #5664 and the record is that field, a check count, the share and a dash for no part unmeasured, and nothing else" ok ;;
  *) check "#219 #5664 and the record is that field, a check count, the share and a dash for no part unmeasured, and nothing else" "the record reads '$t_slow_line'" ;;
esac

# Now the measurement disagrees with the file size, which is the case the issue is about. The
# record is EDITED rather than fabricated from nothing, so the check runs against the same key the
# runner itself wrote and cannot pass by agreeing with a scheme only this file believes in.
printf '99\n' > "$TSTORE/$t_slow_rec"
rm -f "$TR/suites"/*.slots
out_t2="$(HOOK_TESTS_ROOT="$TR" HOOK_TESTS_TIMINGS="$TSTORE" HOOK_TESTS_BUDGET=8 HOOK_TESTS_JOBS=4 bash "$RUNNER" "$TR/suites" 2>&1)"; code_t2=$?
[ "$code_t2" -eq 0 ] \
  && check "#144 a run with a measured record passes" ok \
  || check "#144 a run with a measured record passes" "exit=$code_t2 out=$out_t2"
[ "$(slots_seen "$TR/suites" slowpoke)" = 4 ] \
  && check "#144 the suite measured slowest leads, though its file is small" ok \
  || check "#144 the suite measured slowest leads, though its file is small" "slowpoke=$(slots_seen "$TR/suites" slowpoke) out=$out_t2"
# And the other half of the same fact, read off the announced order rather than off a lane
# (claude-config#209). Without it, a runner that launched everything in one fixed order would
# satisfy the check above (L178). It used to assert that bigfile did NOT come out holding lane 1's
# share, which is true only while lane 1 is still occupied when the second suite launches: these
# fixtures finish in milliseconds, so a runner that paused between two launches would recycle lane
# 1 to bigfile and this would fail with nothing wrong (L290).
order_t2="$(printf '%s\n' "$out_t2" | sed -n 's/^run-all-tests: launch order: //p' | tail -1)"
case "$order_t2" in
  "test-slowpoke.sh "*)
    check "#144 and the largest file no longer leads" ok ;;
  *)
    check "#144 and the largest file no longer leads" "launch order was '$order_t2'" ;;
esac
# Said out loud. Which of the two orders a run used decides where the minutes went, and a run that
# silently fell back to size reads exactly like one that ordered by measurement (L11).
case "$out_t2" in
  *"measured wall clock for 4 of 4"*) check "#144 the run says how many suites it had a measurement for" ok ;;
  *) check "#144 the run says how many suites it had a measurement for" "out=$out_t2" ;;
esac

# A record nobody can read is not a measurement, so it falls back to size rather than being
# guessed at as a number. It must not fail the run either: the store is a cache, and a corrupt
# cache entry is not a broken test suite.
#
# What is read here is the DECISION and the ORDER IT PRODUCED, never the lane a suite was handed
# (claude-config#209). This check used to assert that bigfile came out of the run holding lane 1's
# share, and a lane is two removes from the rule under test: the launch order decides it, and the
# launch order among the three suites that DO have a record is decided by whatever those fixtures
# happened to measure on the previous run. Three suites that all measure 0s are separated by file
# size and bigfile leads; one of them measuring 1s on a loaded two core runner puts it in front,
# and the check reads bigfile=2 and fails. That is the machine's mood, not the runner's rule. It
# happened once in 233 CI runs, on 2026-08-27 (run 33119513948), and cost a full re-run of
# everything to learn nothing at all (L293, L294).
#
# The runner now says both things before a single suite launches, so neither can be perturbed by
# load: how many suites it had a measurement for, and the order it is about to launch them in.
printf 'not-a-number\n' > "$TSTORE/$t_slow_rec"
rm -f "$TR/suites"/*.slots
out_t3="$(HOOK_TESTS_ROOT="$TR" HOOK_TESTS_TIMINGS="$TSTORE" HOOK_TESTS_BUDGET=8 HOOK_TESTS_JOBS=4 bash "$RUNNER" "$TR/suites" 2>&1)"; code_t3=$?
[ "$code_t3" -eq 0 ] \
  && check "#144 a record that is not a number does not fail the run" ok \
  || check "#144 a record that is not a number does not fail the run" "exit=$code_t3 out=$out_t3"
# The decision. Three of the four records are readable numbers this run wrote itself; the fourth
# was made unreadable above, so the run must count three. Its pair is the check a few lines up,
# where every record is readable and the same sentence reads 4 of 4: without that one, a runner
# that had given up on the store entirely would satisfy this (L159, L178).
case "$out_t3" in
  *"measured wall clock for 3 of 4 suite(s)"*)
    check "#209 an unreadable record is counted as unmeasured, not guessed at as a number" ok ;;
  *)
    check "#209 an unreadable record is counted as unmeasured, not guessed at as a number" "out=$out_t3" ;;
esac
# And what that decision DID: the suite whose record cannot be read is ordered by size, so it goes
# behind the three that were measured. bigfile is the largest file in the fixture and slowpoke is
# the one with the broken record, so slowpoke is last no matter what the other three measured.
order_t3="$(printf '%s\n' "$out_t3" | sed -n 's/^run-all-tests: launch order: //p' | tail -1)"
case "$order_t3" in
  *"test-slowpoke.sh")
    check "#209 and the suite it could not measure is launched last, behind the three it could" ok ;;
  *)
    check "#209 and the suite it could not measure is launched last, behind the three it could" "launch order was '$order_t3'" ;;
esac

# A suite OUTSIDE the repo gets no record at all. The key is the suite's path within the repo, so
# a suite that has no such path has no stable identity to key one on, and this is also what keeps
# every fixture in this file structurally unable to write into the real store (L2). Nothing here
# sets HOOK_TESTS_ROOT, so the root is the real repo and these suites are nowhere under it.
TOUT="$TMPROOT/outside-store"
mkdir -p "$TOUT"
out_t4="$(HOOK_TESTS_TIMINGS="$TOUT" HOOK_TESTS_BUDGET=8 bash "$RUNNER" "$TR/suites" 2>&1)"; code_t4=$?
t_out_n="$(ls "$TOUT" 2>/dev/null | grep -c . || true)"
[ "$code_t4" -eq 0 ] && [ "${t_out_n:-0}" -eq 0 ] \
  && check "#144 a suite outside the repo is recorded nowhere" ok \
  || check "#144 a suite outside the repo is recorded nowhere" "exit=$code_t4, $t_out_n record(s): $(ls "$TOUT" 2>/dev/null | tr '\n' ' ')"

# And the store can be switched off outright, which is what a run that must leave no trace needs.
TOFF="$TMPROOT/off-store"
mkdir -p "$TOFF"
out_t5="$(HOOK_TESTS_ROOT="$TR" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=8 bash "$RUNNER" "$TR/suites" 2>&1)"; code_t5=$?
[ "$code_t5" -eq 0 ] \
  && check "#144 an empty HOOK_TESTS_TIMINGS turns the record off and the run still passes" ok \
  || check "#144 an empty HOOK_TESTS_TIMINGS turns the record off and the run still passes" "exit=$code_t5 out=$out_t5"

# ---------------------------------------------------------------------------
# Each suite's measured duration reaches the report (claude-config#150).
# ---------------------------------------------------------------------------
# #144 made every run measure what each suite cost and write it down, and the next run orders the
# launches by it. Nothing said that number to a PERSON: the report printed a pass and fail count
# per suite and no duration at all, so "the full run got slower" named no suite anybody could act
# on. That is the same gap #107 closed one level down, inside the sync suite, by giving every
# section its own duration and ending the run with the slowest ones named.
#
# The number comes from the run's OWN measurement rather than from the timing store. Both hold the
# same figure by the time the report is printed, and the measurement is the one that survives the
# store being switched off, unwritable, or absent for a suite that lives outside the repo.
D="$TMPROOT/dir-durations"
mk_slow_suite "$D" longone 3 0 0
mk_slow_suite "$D" quick 0 0 0
out_dur="$(HOOK_TESTS_JOBS=1 bash "$RUNNER" "$D" 2>&1)"; code_dur=$?
[ "$code_dur" -eq 0 ] \
  && check "#150 a run whose suites are timed passes" ok \
  || check "#150 a run whose suites are timed passes" "exit=$code_dur out=$out_dur"
# The duration is read off the slow suite's OWN line, so a figure printed against the wrong suite
# cannot pass (L135: a match over the whole page is answered by any part of it).
dur_of() { # dur_of <output> <suite name> -> the seconds on that suite's result line, or nothing
  printf '%s\n' "$1" | grep -E "^ +(ok|FAIL) +test-$2\.sh " | tail -1 \
    | grep -oE '\(([0-9]+)s\)' | grep -oE '[0-9]+'
}
d_long="$(dur_of "$out_dur" longone)"
d_quick="$(dur_of "$out_dur" quick)"
case "$d_long" in
  ''|*[!0-9]*) check "#150 a suite's own result line carries the seconds it took" "test-longone.sh line: $(printf '%s\n' "$out_dur" | grep -E 'test-longone\.sh')" ;;
  *) [ "$d_long" -ge 3 ] \
       && check "#150 a suite's own result line carries the seconds it took" ok \
       || check "#150 a suite's own result line carries the seconds it took" "it slept 3s and reported ${d_long}s" ;;
esac
# And the control (L159, L178). Without it, a runner printing one constant against every suite, or
# printing the whole run's duration on each line, would satisfy the check above.
case "$d_quick" in
  ''|*[!0-9]*) check "#150 and a suite that took no time reports its own smaller figure" "test-quick.sh line: $(printf '%s\n' "$out_dur" | grep -E 'test-quick\.sh')" ;;
  *) [ "$d_quick" -lt "${d_long:-0}" ] \
       && check "#150 and a suite that took no time reports its own smaller figure" ok \
       || check "#150 and a suite that took no time reports its own smaller figure" "longone=${d_long}s quick=${d_quick}s, so the figure is not per suite" ;;
esac
# The run ends with the slowest named, which is what somebody reads when a run got slower. Same
# shape as #107's profile one level down.
#
# Written to a file and grepped from the file, rather than piped into a quiet grep, which leaves on
# its first match and can kill its own producer under pipefail (claude-config#132, #153, L183).
printf '%s\n' "$out_dur" > "$TMPROOT/durations.out"
grep -qi 'slowest suites' "$TMPROOT/durations.out" \
  && check "#150 the run ends with a profile of the slowest suites" ok \
  || check "#150 the run ends with a profile of the slowest suites" "out=$out_dur"
sed -n '/[Ss]lowest suites/,$p' "$TMPROOT/durations.out" > "$TMPROOT/durations.profile"
grep -qE '^ +[0-9]+s +test-longone\.sh' "$TMPROOT/durations.profile" \
  && check "#150 and the slowest suite is the one that slept longest" ok \
  || check "#150 and the slowest suite is the one that slept longest" "profile was: $(tr '\n' '|' < "$TMPROOT/durations.profile")"

# The measurement, not the store. With the record switched off entirely, nothing is written and
# nothing is read back, and the durations must still be there: a report fed from the store would go
# blank here and a run would read as one where everything was instant (L90, L98).
out_dur_off="$(HOOK_TESTS_JOBS=1 HOOK_TESTS_TIMINGS= bash "$RUNNER" "$D" 2>&1)"; code_dur_off=$?
d_long_off="$(dur_of "$out_dur_off" longone)"
case "$d_long_off" in
  ''|*[!0-9]*) check "#150 the durations survive the timing store being switched off" "exit=$code_dur_off, test-longone.sh line: $(printf '%s\n' "$out_dur_off" | grep -E 'test-longone\.sh')" ;;
  *) [ "$d_long_off" -ge 3 ] \
       && check "#150 the durations survive the timing store being switched off" ok \
       || check "#150 the durations survive the timing store being switched off" "it reported ${d_long_off}s with the store off" ;;
esac

# A suite that left NO measurement must say so, never read as 0s. A suite killed before it could
# write one is exactly that case, and zero is the most reassuring figure available: it reads as a
# suite that cost nothing rather than as one nobody measured (L11, L90).
DK="$TMPROOT/dir-duration-killed"
mkdir -p "$DK"
mk_slow_suite "$DK" survivor 1 0 0
# It kills the subshell that is timing it, which is its own parent, so neither the duration nor the
# exit status is ever written. Built by killing rather than by planting a missing file, because the
# runner's throwaway directory is its own and nothing here can reach into it.
printf '#!/usr/bin/env bash\nkill -9 "$PPID"\nsleep 30\n' > "$DK/test-vanish.sh"
chmod +x "$DK/test-vanish.sh"
out_dk="$(HOOK_TESTS_JOBS=2 bash "$RUNNER" "$DK" 2>&1)"; code_dk=$?
[ "$code_dk" -ne 0 ] \
  && check "#150 a suite that vanished still fails the run" ok \
  || check "#150 a suite that vanished still fails the run" "exit=$code_dk out=$out_dk"
vanish_line="$(printf '%s\n' "$out_dk" | grep -E '^ +(ok|FAIL) +test-vanish\.sh ' | tail -1)"
grep -qE '\(0s\)' <<< "$vanish_line" \
  && check "#150 and it is not reported as having taken no time" "its line reads: $vanish_line" \
  || check "#150 and it is not reported as having taken no time" ok
grep -qi 'not measured' <<< "$vanish_line" \
  && check "#150 and its line says outright that nothing measured it" ok \
  || check "#150 and its line says outright that nothing measured it" "its line reads: $vanish_line"
# The control for that pair: the suite beside it in the same run WAS measured, so "not measured" is
# a fact about the one that vanished and not about a runner that measures nothing (L159).
d_survivor="$(dur_of "$out_dk" survivor)"
case "$d_survivor" in
  ''|*[!0-9]*) check "#150 the suite beside it in the same run was measured" "test-survivor.sh line: $(printf '%s\n' "$out_dk" | grep -E 'test-survivor\.sh')" ;;
  *) check "#150 the suite beside it in the same run was measured" ok ;;
esac

# ---------------------------------------------------------------------------
# A suite that CANNOT run here is not a suite that failed (claude-config#155).
# ---------------------------------------------------------------------------
# `bash ~/.claude/hooks/run-all-tests.sh` is the command CLAUDE.md tells people to run, and it
# reported "3 of 32 SUITES FAILED" on 2026-08-22. All three fail for one reason: they audit the
# REPOSITORY, and a deployed copy under the config directory has no repository above it. The same
# tree passes 38 of 38 from the checkout. Repeated fake failures are how a real one gets skimmed
# past (L36), and this one was on the documented command.
#
# So a suite may say `SUITE-NOT-RUN <reason>` instead of a result line, and that is reported as its
# own outcome, never folded into either ok or FAIL. A suite that did not run must never read as one
# that passed (L98), and it must not read as broken code either (L11).
NR_DIR="$TMPROOT/dir-notrun"
mk_suite "$NR_DIR" ran 0
mk_notrun_suite "$NR_DIR" needsrepo "needs the repo, and this is a deployed copy"
# HOOK_TESTS_ROOT names somewhere that is NOT a git work tree, which is what the deployed hooks
# directory looks like to the runner: it has no repository above it.
NOREPO="$TMPROOT/not-a-repo"; mkdir -p "$NOREPO"
out_nr="$(HOOK_TESTS_ROOT="$NOREPO" bash "$RUNNER" "$NR_DIR" 2>&1)"; code_nr=$?
[ "$code_nr" -eq 0 ] \
  && check "#155 a suite that could not run here does not fail the run" ok \
  || check "#155 a suite that could not run here does not fail the run" "exit=$code_nr out=$out_nr"
printf '%s\n' "$out_nr" | grep -E '^ +NOT RUN +test-needsrepo\.sh' > /dev/null \
  && check "#155 and it is reported as its own outcome, not as ok and not as FAIL" ok \
  || check "#155 and it is reported as its own outcome, not as ok and not as FAIL" "out=$out_nr"
# The reason, or the reader is told a suite did not run and not why (L11).
case "$out_nr" in
  *"needs the repo, and this is a deployed copy"*) check "#155 and the reason it gave is printed" ok ;;
  *) check "#155 and the reason it gave is printed" "out=$out_nr" ;;
esac
# The suite beside it still ran and is still reported, so this is not a runner that gave up.
printf '%s\n' "$out_nr" | grep -E '^ +ok +test-ran\.sh' > /dev/null \
  && check "#155 the suite beside it still ran and is still reported" ok \
  || check "#155 the suite beside it still ran and is still reported" "out=$out_nr"
# And the verdict must not claim everything passed, because everything did not run (L98).
# Matched with `case` rather than a piped quiet grep, which leaves on its first match and can kill
# its own producer under pipefail (claude-config#132, #153, L183). The glob is exact enough to tell
# the two verdicts apart: "ALL 30 SUITES THAT COULD RUN PASSED" does not contain " SUITES PASSED".
case "$out_nr" in
  *"ALL "*" SUITES PASSED"*) check "#155 the verdict does not read as a run where everything passed" "it said ALL SUITES PASSED while one did not run: $out_nr" ;;
  *) check "#155 the verdict does not read as a run where everything passed" ok ;;
esac
case "$out_nr" in
  *"COULD NOT RUN"*) check "#155 the verdict says how many could not run here" ok ;;
  *) check "#155 the verdict says how many could not run here" "out=$out_nr" ;;
esac

# The guard, and the half that stops this becoming a way for any suite to excuse itself. The
# claim is "there is no repository here", and the RUNNER knows that answer independently. Where a
# repository IS present, the same line is a broken suite and must fail the run: without this, a
# suite could opt out of being run anywhere at all and the runner would agree with it (L70, the
# two sides of this comparison come from different places on purpose).
# A repository is named OUTRIGHT rather than relied on from the surroundings. This suite runs both
# from the checkout and from the deployed copy, and in the second there is no repository at all, so
# a check meaning "where a repo IS present" has to bring one (L134).
WITHREPO="$TMPROOT/with-repo"; mkdir -p "$WITHREPO"; git -C "$WITHREPO" init -q
out_nr_repo="$(HOOK_TESTS_ROOT="$WITHREPO" bash "$RUNNER" "$NR_DIR" 2>&1)"; code_nr_repo=$?
[ "$code_nr_repo" -ne 0 ] \
  && check "#155 the same claim where a repo IS present fails the run" ok \
  || check "#155 the same claim where a repo IS present fails the run" "exit=$code_nr_repo out=$out_nr_repo"
named_in_report "#155 and it names the suite that claimed it" '^ +FAIL +test-needsrepo\.sh +claimed it could not run' test-needsrepo.sh "$out_nr_repo"

# ---- and before giving up on it, the CHECKOUT is tried (claude-config#237) ----
# Every pull ended with "3 SUITE(S) COULD NOT RUN HERE" and told the operator to run them from the
# checkout. The checkout is on the SAME Mac, so the pull was announcing a gap it could close
# itself, on every single run, which is how a line stops being read (L36). It also meant a hook
# change could ship having been checked by 46 of 49 suites with nobody noticing which three sat
# out (measured 2026-09-02).
#
# The checkout is NAMED by the caller, never guessed here. claude-sync passes its own SYNC_REPO,
# which is the one directory that certainly holds the payload these hooks came from.
CO_ROOT="$TMPROOT/checkout"; mkdir -p "$CO_ROOT/payload/hooks"
# The copy in the checkout is the SAME suite, and it passes there because a repository is above it.
mk_suite "$CO_ROOT/payload/hooks" needsrepo 0
out_co="$(HOOK_TESTS_ROOT="$NOREPO" RUN_ALL_TESTS_CHECKOUT="$CO_ROOT" bash "$RUNNER" "$NR_DIR" 2>&1)"; code_co=$?
case "$out_co" in
  *"passed from the checkout"*) check "#237 a suite that cannot run here is re-run from the checkout" ok ;;
  *) check "#237 a suite that cannot run here is re-run from the checkout" "out=$out_co" ;;
esac
[ "$code_co" -eq 0 ] \
  && check "#237 and a run whose skipped suites all passed there is green" ok \
  || check "#237 and a run whose skipped suites all passed there is green" "exit=$code_co out=$out_co"
case "$out_co" in
  *"COULD NOT RUN"*) check "#237 and nothing is left reported as unverified" "it still said COULD NOT RUN: $out_co" ;;
  *) check "#237 and nothing is left reported as unverified" ok ;;
esac

# A suite that FAILS from the checkout fails the run. Re-running it is not a way to excuse it: the
# whole point is that its verdict is now real rather than absent (L98).
CO_BAD="$TMPROOT/checkout-bad"; mkdir -p "$CO_BAD/payload/hooks"
mk_suite "$CO_BAD/payload/hooks" needsrepo 1
out_cob="$(HOOK_TESTS_ROOT="$NOREPO" RUN_ALL_TESTS_CHECKOUT="$CO_BAD" bash "$RUNNER" "$NR_DIR" 2>&1)"; code_cob=$?
[ "$code_cob" -ne 0 ] \
  && check "#237 a suite that fails from the checkout fails the run" ok \
  || check "#237 a suite that fails from the checkout fails the run" "exit=$code_cob out=$out_cob"
case "$out_cob" in
  *"failed from the checkout"*) check "#237 and it says where that verdict came from" ok ;;
  *) check "#237 and it says where that verdict came from" "out=$out_cob" ;;
esac

# A checkout that cannot answer either is its own outcome, distinct from having no checkout at
# all: a re-run that changed nothing must not read like one that was never attempted (L11).
CO_NR="$TMPROOT/checkout-notrun"; mkdir -p "$CO_NR/payload/hooks"
mk_notrun_suite "$CO_NR/payload/hooks" needsrepo "no repository there either"
out_conr="$(HOOK_TESTS_ROOT="$NOREPO" RUN_ALL_TESTS_CHECKOUT="$CO_NR" bash "$RUNNER" "$NR_DIR" 2>&1)"
case "$out_conr" in
  *"no repository there either"*) check "#237 a checkout that cannot answer either says so" ok ;;
  *) check "#237 a checkout that cannot answer either says so" "out=$out_conr" ;;
esac

# The control. With no checkout named, the run behaves exactly as it did before, or this would be
# a change nobody could turn off and the NOT RUN path would be dead code (L29).
case "$out_nr" in
  *"COULD NOT RUN"*) check "#237 with no checkout named, the old NOT RUN path still runs" ok ;;
  *) check "#237 with no checkout named, the old NOT RUN path still runs" "out=$out_nr" ;;
esac

# ---- and the re-run says WHICH copy it verified (claude-config#274) ----
# The re-run above closes the gap, and in doing so it makes one report mean two different things.
# Every other suite in a pull's run is checking what the pull just installed. A re-run suite is
# checking the CHECKOUT's copy of the same file, and the line read as an ordinary pass either way.
# The gap is normally nil, since the pull installed from that checkout moments earlier, and it is
# exactly non nil in the case that matters: a local edit nobody has sent, or a checkout behind what
# is deployed (L11).
#
# The checkout also holds .last-applied, which the pull writes with the commit whose payload is on
# this Mac, so the runner can say whether the two agree rather than assume they do.
co_git_fixture(){ # co_git_fixture <dir> <exit code for the suite>   -> a checkout that is a repo
  mkdir -p "$1/payload/hooks"
  mk_suite "$1/payload/hooks" needsrepo "$2"
  git -C "$1" init -q
  git -C "$1" -c user.email=t@example.invalid -c user.name=t -c commit.gpgsign=false \
      add -A >/dev/null 2>&1
  git -C "$1" -c user.email=t@example.invalid -c user.name=t -c commit.gpgsign=false \
      commit -qm "the payload this Mac is running" >/dev/null 2>&1
  git -C "$1" rev-parse HEAD 2>/dev/null
}
CO_SAME="$TMPROOT/checkout-same"
co_head="$(co_git_fixture "$CO_SAME" 0)"
printf '%s\n' "$co_head" > "$CO_SAME/.last-applied"
out_pv="$(HOOK_TESTS_ROOT="$NOREPO" RUN_ALL_TESTS_CHECKOUT="$CO_SAME" bash "$RUNNER" "$NR_DIR" 2>&1)"; code_pv=$?
[ "$code_pv" -eq 0 ] \
  && check "#274 a re-run from a checkout that matches what was applied still passes" ok \
  || check "#274 a re-run from a checkout that matches what was applied still passes" "exit=$code_pv out=$out_pv"
case "$out_pv" in
  *"$CO_SAME"*)
    check "#274 and the line names the checkout it verified" ok ;;
  *)
    check "#274 and the line names the checkout it verified" "out=$out_pv" ;;
esac
case "$out_pv" in
  *"not the copy installed here"*)
    check "#274 and says that copy is not the installed one" ok ;;
  *)
    check "#274 and says that copy is not the installed one" "out=$out_pv" ;;
esac
case "$out_pv" in
  *"which is what the pull applied"*)
    check "#274 and says the two agree when they do" ok ;;
  *)
    check "#274 and says the two agree when they do" "out=$out_pv" ;;
esac

# The case the line exists for: a checkout that is not what was applied. The verdict is still real,
# and it is a verdict about a different revision, so it is reported as one rather than as coverage
# of what is installed.
CO_DRIFT="$TMPROOT/checkout-drift"
co_git_fixture "$CO_DRIFT" 0 > /dev/null
printf '%s\n' "0000000000000000000000000000000000000000" > "$CO_DRIFT/.last-applied"
out_dv="$(HOOK_TESTS_ROOT="$NOREPO" RUN_ALL_TESTS_CHECKOUT="$CO_DRIFT" bash "$RUNNER" "$NR_DIR" 2>&1)"
case "$out_dv" in
  *"is NOT what the pull applied"*)
    check "#274 a checkout ahead of or behind what was applied says so" ok ;;
  *)
    check "#274 a checkout ahead of or behind what was applied says so" "out=$out_dv" ;;
esac
case "$out_dv" in
  *0000000*)
    check "#274 and names the commit that was applied, so the two can be compared" ok ;;
  *)
    check "#274 and names the commit that was applied, so the two can be compared" "out=$out_dv" ;;
esac

# An uncommitted edit is the same defect arriving by the other route, and the one a person is most
# likely to hit: the suite that passed is the one on the screen, not the one anybody else can get.
CO_DIRTY="$TMPROOT/checkout-dirty"
co_head_d="$(co_git_fixture "$CO_DIRTY" 0)"
printf '%s\n' "$co_head_d" > "$CO_DIRTY/.last-applied"
printf '\n# an edit that has not been committed\n' >> "$CO_DIRTY/payload/hooks/test-needsrepo.sh"
out_uv="$(HOOK_TESTS_ROOT="$NOREPO" RUN_ALL_TESTS_CHECKOUT="$CO_DIRTY" bash "$RUNNER" "$NR_DIR" 2>&1)"
case "$out_uv" in
  *"uncommitted"*)
    check "#274 a checkout with an uncommitted edit says the verdict is about that edit" ok ;;
  *)
    check "#274 a checkout with an uncommitted edit says the verdict is about that edit" "out=$out_uv" ;;
esac

# A checkout that is not a repository at all cannot be compared, and saying nothing would leave the
# reader with the same unmarked pass this issue is about. It says it could not read the revision.
case "$out_co" in
  *"could not be read"*)
    check "#274 a checkout whose revision cannot be read says so rather than staying quiet" ok ;;
  *)
    check "#274 a checkout whose revision cannot be read says so rather than staying quiet" "out=$out_co" ;;
esac

# And a FAILING re-run carries the same provenance. The verdict a person acts on hardest is the red
# one, and "it failed" over an unnamed copy sends them to the wrong file.
case "$out_cob" in
  *"$CO_BAD"*)
    check "#274 a failing re-run names the checkout its verdict came from" ok ;;
  *)
    check "#274 a failing re-run names the checkout its verdict came from" "out=$out_cob" ;;
esac

# A run where nothing could not run keeps the wording it had, so an ordinary green run reads
# exactly as it did before (L103: a guard that asserts a rendering fails the first refinement of
# it, and this is the rendering everybody reads).
OK_DIR="$TMPROOT/dir-notrun-clean"
mk_suite "$OK_DIR" onlyone 0
out_nr_clean="$(bash "$RUNNER" "$OK_DIR" 2>&1)"
case "$out_nr_clean" in
  *"ALL "*" SUITES PASSED"*) check "#155 a run with nothing skipped still says ALL SUITES PASSED" ok ;;
  *) check "#155 a run with nothing skipped still says ALL SUITES PASSED" "out=$out_nr_clean" ;;
esac

# ---------------------------------------------------------------------------
# A runner killed from outside takes the suites it started with it (claude-config#165).
# ---------------------------------------------------------------------------
# The runner installs a cleanup on EXIT, which covers a run that ENDS. It did not cover one killed
# from OUTSIDE, which is how a run in development actually stops: a harness timeout, a Ctrl-C, a
# terminal closing. It launches as many suites at once as its own budget allows, so what was left
# behind was every one of them, each still holding whatever lock its own suite takes and all of them
# competing for the machine. That is the same gap claude-config#163 closed one level down, and the runner is the
# thing a person actually interrupts.
#
# The hang is held for as long as THIS suite is alive and not a moment longer (claude-config#444).
# It was `while :; do sleep 3600 & wait; done`, which never ends at all, so the only thing that ever
# stopped these fixtures was this suite surviving to kill them. Reproduced 2026-09-18: this suite
# stopped by TERM at the #171 control below left the three of them looping, orphaned, at 0 percent
# CPU, with the runner that had started them orphaned beside them and waiting on them for ever. Bounding the fixture by its
# owner rather than by a time keeps it hanging for exactly as long as any check here needs it to,
# with no number to be wrong. The owner is a parameter so the bound itself can be checked below.
hang_while_owner() { # hang_while_owner <owner pid>   -> the line that hangs, for a fixture
  # A durable CHILD it is waiting on, not a foreground sleep: bash defers a trapped signal until the
  # foreground command finishes, so a suite stalled inside a long sleep could not run any handler of
  # its own, and the child is what makes an orphan observable after the parent has gone.
  printf 'while kill -0 %s 2>/dev/null; do bash -c %s & wait "$!" || true; done\n' \
    "$1" "'while kill -0 $1 2>/dev/null; do sleep 1; done'"
}
mk_hanging_suite() { # mk_hanging_suite <dir> <name> [owner pid, default this suite]
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo $$ > "$(dirname "$0")/%s.pid"\n' "$2"
    hang_while_owner "${3:-$$}"
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}

# The bound, seen working rather than assumed: a hanging fixture whose owner has gone ends by itself,
# and so does the child it was waiting on. The owner is a stand in started here, so this can end it
# without ending the suite. Without this, a fixture that ignored its owner would pass every check
# below, because each of them kills the fixture itself (L1).
OWN="$TMPROOT/dir-owned"
sleep 600 &
own_pid=$!
mk_hanging_suite "$OWN" owned "$own_pid"
bash "$OWN/test-owned.sh" &
owned_pid=$!
owned_kid=""
owned_kid_found(){ owned_kid="$(pgrep -P "$owned_pid" 2>/dev/null | awk 'NR <= 1')"; [ -n "$owned_kid" ]; }
hang_wait owned_kid_found
kill "$own_pid" 2>/dev/null; wait "$own_pid" 2>/dev/null
hang_wait '! { kill -0 "$owned_pid" 2>/dev/null || { [ -n "$owned_kid" ] && kill -0 "$owned_kid" 2>/dev/null; }; }'
if [ -z "$owned_kid" ]; then
  check "#444 a hanging fixture had a child to leave behind" "no child appeared, so the check below measures nothing"
elif kill -0 "$owned_pid" 2>/dev/null || kill -0 "$owned_kid" 2>/dev/null; then
  check "#444 a hanging fixture ends by itself once the suite that made it has gone" "fixture $owned_pid or its child $owned_kid is still running ${HANG_S}s after its owner ended, the hang ceiling"
else
  check "#444 a hanging fixture ends by itself once the suite that made it has gone" ok
fi
kill -9 "$owned_pid" "$owned_kid" 2>/dev/null; wait "$owned_pid" 2>/dev/null
# SEVERAL of them, not one (claude-config#171). Running many at once is the runner's whole shape,
# and leaving all of them behind is what made this worth closing. With a single suite in flight, a
# cleanup that reaped only the most recently launched child, or stopped at the first one it found,
# would pass every check here (L101: a fixture is minimal by construction, so the mode that
# actually ships is the one never exercised). The negative control at the end of this block is what
# proves the difference is visible.
K="$TMPROOT/dir-killed"
for k_n in one two three; do mk_hanging_suite "$K" "$k_n"; done

# Runs the interrupt and leaves the surviving pids in k_left. Taken as a function because the
# negative control below has to do the identical thing against a deliberately broken copy of the
# runner, and two spellings of "do the identical thing" is how a control ends up proving something
# else (L107).
k_left=""; k_started=""
run_and_interrupt() { # run_and_interrupt <runner path>
  local r="$1" n p
  rm -f "$K"/*.pid
  HOOK_KILL_TREE="${HOOK_KILL_TREE:-}" bash "$r" "$K" > "$TMPROOT/killed.out" 2>&1 &
  k_runner=$!
  # Each suite names its own pid, so what is checked afterwards is what the runner really started
  # rather than whatever the process table happens to hold. Waited for, never assumed: a fixture
  # that never got going satisfies every assertion after it while proving nothing (L159).
  k_two_started(){
    local n p
    k_started=""
    for n in one two three; do
      p="$(cat "$K/$n.pid" 2>/dev/null || true)"
      case "$p" in ''|*[!0-9]*) continue ;; esac
      kill -0 "$p" 2>/dev/null && k_started="$k_started $p"
    done
    [ "$(printf '%s' "$k_started" | wc -w | tr -d ' ')" -ge 2 ]
  }
  hang_wait k_two_started 0.2
  k_kids=""
  for p in $k_started; do k_kids="$k_kids $(pgrep -P "$p" 2>/dev/null | tr '\n' ' ')"; done
  kill -TERM "$k_runner" 2>/dev/null || true
  hang_wait '! kill -0 "$k_runner" 2>/dev/null' 0.2
  # What the runner stopped is waited on as the condition the passing case meets, every suite and
  # child gone, never a fixed second a loaded Mac can outlast (#1743, L290).
  k_none_left(){ local p; for p in $k_started $k_kids; do kill -0 "$p" 2>/dev/null && return 1; done; return 0; }
  # The negative control (a second argument of "leaves") runs a cleanup that leaves grandchildren
  # behind by design, so for it nothing left is the FAULT, and the passing control runs out a short
  # window instead (#2463): a hang_wait there waited its whole ceiling on every run.
  k_wait_t0=$SECONDS
  k_ctrl_ww=""
  if [ "${2:-}" = leaves ]; then
    window_wait 2 k_none_left 0.2; k_ctrl_ww=$?
  else
    hang_wait k_none_left 0.2
  fi
  k_wait_s=$(( SECONDS - k_wait_t0 ))
  k_runner_left=""
  kill -0 "$k_runner" 2>/dev/null && k_runner_left="$k_runner"
  k_left=""
  for p in $k_started $k_kids; do kill -0 "$p" 2>/dev/null && k_left="$k_left $p"; done
  for p in $k_started $k_kids; do kill -9 "$p" 2>/dev/null || true; done
  kill -9 "$k_runner" 2>/dev/null
  wait "$k_runner" 2>/dev/null || true
}

run_and_interrupt "$RUNNER"
k_n_started="$(printf '%s' "$k_started" | wc -w | tr -d ' ')"
[ "${k_n_started:-0}" -ge 2 ] \
  && check "#171 the runner really had several suites going at once ($k_n_started)" ok \
  || check "#171 the runner really had several suites going at once" "only $k_n_started started, so one suite could satisfy the rest"
case "$(printf '%s' "$k_kids" | tr -d ' ')" in
  ?*) check "#165 and those suites had children of their own to leave behind" ok ;;
  *)  check "#165 and those suites had children of their own to leave behind" "no children found" ;;
esac
case "$k_runner_left" in
  "") check "#165 the interrupted runner itself is gone" ok ;;
  *)  check "#165 the interrupted runner itself is gone" "pid $k_runner_left is still running" ;;
esac
case "$k_left" in
  "") check "#165 an interrupted runner takes every suite and child with it" ok ;;
  *)  check "#165 an interrupted runner takes every suite and child with it" "still running:$k_left" ;;
esac

# The negative control. A cleanup that stops after the first child it finds leaves the rest behind,
# and with one suite in flight that is indistinguishable from a correct one. Run against a COPY
# with exactly that defect, so the difference between the two is measured rather than argued
# (L1: a guard is only real once it has been watched failing).
# The negative control. A cleanup that reaches only the runner's DIRECT children leaves each
# suite's own children behind, and with one suite in flight that is indistinguishable from a
# correct one. Run against a copy of the shared helper with exactly that defect, pointed at through
# the seam, so the difference between the two is measured rather than argued (L1).
REALTREE="$(dirname "$RUNNER")/lib/kill-tree.sh"
BROKEN="$TMPROOT/kill-tree-no-recursion.sh"
sed '/^    kill_tree "\$c"$/d' "$REALTREE" > "$BROKEN"
if [ ! -f "$REALTREE" ]; then
  check "#171 the negative control really is a different implementation" "no helper at $REALTREE to break"
elif cmp -s "$BROKEN" "$REALTREE"; then
  check "#171 the negative control really is a different implementation" "the edit matched nothing, so this control tests the same code twice"
else
  check "#171 the negative control really is a different implementation" ok
  HOOK_KILL_TREE="$BROKEN" run_and_interrupt "$RUNNER" leaves
  case "$k_left" in
    "") check "#171 and a cleanup that misses grandchildren WOULD be caught" "it left nothing behind, so these checks cannot tell the two apart" ;;
    *)  check "#171 and a cleanup that misses grandchildren WOULD be caught" ok ;;
  esac
  [ "$k_ctrl_ww" = 1 ] \
    && check "#2463 the negative control's window for its leftovers ran out with them still running" ok \
    || check "#2463 the negative control's window for its leftovers ran out with them still running" "window_wait ended '$k_ctrl_ww', where 1 (ran out) was wanted"
  # The broken cleanup leaves its grandchildren behind by design, and they wait on this suite, so
  # nothing left is a condition this run never meets. Waiting for it with the hang ceiling cost the
  # whole ceiling on every run, 300 s of every CI job from 2026-10-26 (#2463): only a hang may reach it.
  [ "$k_wait_s" -lt "$HANG_S" ] \
    && check "#2463 the negative control's wait for its leftovers ends inside the hang ceiling" ok \
    || check "#2463 the negative control's wait for its leftovers ends inside the hang ceiling" "it waited ${k_wait_s}s, the whole ${HANG_S}s ceiling, for children it leaves behind by design"
fi

# ---------------------------------------------------------------------------
# A suite that finishes early with FEWER checks is SAID to have (claude-config#219).
# ---------------------------------------------------------------------------
# The runner reads each suite's `SUITE-RESULT passed=N failed=M` line exactly, and a suite that
# dies leaves none, which it catches. What it could not catch is a suite that finishes honestly
# and EARLY: a fixture glob that matches nothing, a loop over an empty list, a case table that
# lost a row. That suite reports `12 passed, 0 failed` and reads as green, and the only thing
# wrong with it is a number nobody is comparing against anything (L288).
#
# So the store that already holds what each suite COST also holds how many checks it ran, and a
# suite reporting fewer than last time says so where the verdict is read. Not a failure: counts
# legitimately fall when tests are deleted. Visible, so the fall is a decision rather than a
# discovery (L11).
CK="$TMPROOT/checks"
CKSTORE="$TMPROOT/checks-store"
mkdir -p "$CK/suites" "$CKSTORE"
mk_counting_suite() { # mk_counting_suite <dir> <name> <how many checks it reports>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf "SUITE-RESULT passed=%%s failed=0\\n" "%s"\n' "$3"
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
mk_counting_suite "$CK/suites" steady 40
mk_counting_suite "$CK/suites" shrinker 30

# The first run has nothing to compare against. It must say so: a run that compared nothing and a
# run in which nothing dropped print the same silence otherwise, and the silence is the whole
# signal here (L98).
out_c1="$(HOOK_TESTS_ROOT="$CK" HOOK_TESTS_TIMINGS="$CKSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$CK/suites" 2>&1)"; code_c1=$?
[ "$code_c1" -eq 0 ] \
  && check "#219 a first run, with no counts to compare against, passes" ok \
  || check "#219 a first run, with no counts to compare against, passes" "exit=$code_c1 out=$out_c1"
case "$out_c1" in
  *"check counts compared against their records for 0 of 2 suite(s)"*)
    check "#219 and it says it had no stored count for any of them" ok ;;
  *)
    check "#219 and it says it had no stored count for any of them" "out=$out_c1" ;;
esac
case "$out_c1" in
  *"fewer checks"*)
    check "#219 and a suite with no stored count is not reported as having dropped everything" "out=$out_c1" ;;
  *)
    check "#219 and a suite with no stored count is not reported as having dropped everything" ok ;;
esac

# Now one of them shrinks and the other holds. The run that just finished wrote both counts, so
# what this compares against is what the runner itself recorded, not a number this file invented
# (L48).
mk_counting_suite "$CK/suites" shrinker 12
out_c2="$(HOOK_TESTS_ROOT="$CK" HOOK_TESTS_TIMINGS="$CKSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$CK/suites" 2>&1)"; code_c2=$?
[ "$code_c2" -eq 0 ] \
  && check "#219 a drop is reported, not failed: counts legitimately fall when tests are deleted" ok \
  || check "#219 a drop is reported, not failed: counts legitimately fall when tests are deleted" "exit=$code_c2 out=$out_c2"
case "$out_c2" in
  *"check counts compared against their records for 2 of 2 suite(s)"*)
    check "#219 and the second run says it had a count for both" ok ;;
  *)
    check "#219 and the second run says it had a count for both" "out=$out_c2" ;;
esac
# BOTH numbers, on the line, because "fewer checks" alone sends the reader to run the suite again
# to find out how many fewer (L11, L80).
c2_drop="$(printf '%s\n' "$out_c2" | grep -F 'fewer checks' | tr -s ' ')"
c2_ok=1
case "$c2_drop" in *shrinker*) ;; *) c2_ok=0 ;; esac
case "$c2_drop" in *12*) ;; *) c2_ok=0 ;; esac
case "$c2_drop" in *30*) ;; *) c2_ok=0 ;; esac
[ "$c2_ok" -eq 1 ] \
  && check "#219 the shrinking suite's line names it and both counts" ok \
  || check "#219 the shrinking suite's line names it and both counts" "the drop line was '$c2_drop'"
# And the suite that did NOT shrink says nothing, or the line is noise on every run and stops
# being read (L36).
[ "$(printf '%s\n' "$out_c2" | grep -cF 'fewer checks' | tr -d ' ')" = 1 ] \
  && check "#219 and the suite whose count held is not mentioned" ok \
  || check "#219 and the suite whose count held is not mentioned" "$(printf '%s\n' "$out_c2" | grep -F 'fewer checks')"

# A count that GROWS is not a drop. Without this, a runner reporting every change would satisfy
# the checks above (L178, L159).
mk_counting_suite "$CK/suites" shrinker 99
out_c3="$(HOOK_TESTS_ROOT="$CK" HOOK_TESTS_TIMINGS="$CKSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$CK/suites" 2>&1)"; code_c3=$?
[ "$code_c3" -eq 0 ] && [ "$(printf '%s\n' "$out_c3" | grep -cF 'fewer checks' | tr -d ' ')" = 0 ] \
  && check "#219 a count that grew is not reported as a drop" ok \
  || check "#219 a count that grew is not reported as a drop" "exit=$code_c3 out=$out_c3"

# The store switched off compares nothing, and says so rather than reading as a run in which
# nothing dropped, exactly as the timing half of the same store already does.
out_c4="$(HOOK_TESTS_ROOT="$CK" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$CK/suites" 2>&1)"; code_c4=$?
[ "$code_c4" -eq 0 ] \
  && check "#219 an empty HOOK_TESTS_TIMINGS turns the comparison off and the run still passes" ok \
  || check "#219 an empty HOOK_TESTS_TIMINGS turns the comparison off and the run still passes" "exit=$code_c4 out=$out_c4"
case "$out_c4" in
  *"check counts compared against their records for 0 of 2 suite(s)"*)
    check "#219 and a run with the store off says it compared nothing" ok ;;
  *)
    check "#219 and a run with the store off says it compared nothing" "out=$out_c4" ;;
esac

# The count lives BESIDE the duration in one record, so nothing that reads the duration may be
# disturbed by it. A record holding seconds alone is what every store on disk contains the first
# time this ships, and it must still order the launches (L255, L267).
CKOLD="$TMPROOT/checks-old-store"
mkdir -p "$CKOLD"
ck_key="$(ls "$CKSTORE" 2>/dev/null | grep 'test-shrinker\.sh$' | awk 'NR==1')"
printf '77\n' > "$CKOLD/$ck_key"
out_c5="$(HOOK_TESTS_ROOT="$CK" HOOK_TESTS_TIMINGS="$CKOLD" HOOK_TESTS_BUDGET=4 HOOK_TESTS_JOBS=2 bash "$RUNNER" "$CK/suites" 2>&1)"; code_c5=$?
order_c5="$(printf '%s\n' "$out_c5" | sed -n 's/^run-all-tests: launch order: //p' | tail -1)"
c5_ok=0
case "$order_c5" in "test-shrinker.sh "*) c5_ok=1 ;; esac
[ "$code_c5" -eq 0 ] && [ "$c5_ok" -eq 1 ] \
  && check "#219 a record written before counts existed still orders the launches by its seconds" ok \
  || check "#219 a record written before counts existed still orders the launches by its seconds" "exit=$code_c5 launch order was '$order_c5'"
case "$out_c5" in
  *"check counts compared against their records for 0 of 2 suite(s)"*)
    check "#219 and it carries no count, so nothing is compared against it" ok ;;
  *)
    check "#219 and it carries no count, so nothing is compared against it" "out=$out_c5" ;;
esac

CKP="$TMPROOT/checks-part"
CKPSTORE="$TMPROOT/checks-part-store"
mkdir -p "$CKP/suites" "$CKPSTORE"
parted_drop(){
  local n="$1" p; shift
  { printf '#!/usr/bin/env bash\n'
    for p in "$@"; do printf 'echo "SUITE-PART-UNMEASURED %s"\n' "$p"; done
    printf 'echo "SUITE-RESULT passed=%s failed=0"\n' "$n"; } > "$CKP/suites/test-parted.sh"
  chmod +x "$CKP/suites/test-parted.sh"
  HOOK_TESTS_ROOT="$CKP" HOOK_TESTS_TIMINGS="$CKPSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$CKP/suites" 2>&1 \
    | sed -n 's/.*\(ran fewer checks than its record: [0-9]* now, [0-9]* then\).*/\1/p'
}
ckp_first="$(parted_drop 30 "#1 the case no Mac here runs, at a load of 4.2")"
ckp_drop="$(parted_drop 12 "#1 the case no Mac here runs, at a load of 11.9")"
ckp_after="$(parted_drop 12 "#1 the case no Mac here runs, at a load of 3")"
[ "$ckp_first|$ckp_drop|$ckp_after" = "|ran fewer checks than its record: 12 now, 30 then|" ] \
  && check "#5664 a suite that leaves the same part unmeasured every run says its drop once" ok \
  || check "#5664 a suite that leaves the same part unmeasured every run says its drop once" "it said '$ckp_first', '$ckp_drop' and '$ckp_after'"
ckp_more="$(parted_drop 5 "#1 the case no Mac here runs, at a load of 3" "#2 the case no Mac here runs, at a load of 3")"
ckp_still="$(parted_drop 5 "#1 the case no Mac here runs, at a load of 3" "#2 the case no Mac here runs, at a load of 3")"
[ "$ckp_more|$ckp_still" = "ran fewer checks than its record: 5 now, 12 then|ran fewer checks than its record: 5 now, 12 then" ] \
  && check "#5664 one that leaves another part unmeasured too keeps the recorded count" ok \
  || check "#5664 one that leaves another part unmeasured too keeps the recorded count" "it said '$ckp_more' and '$ckp_still'"
ckp_fewer="$(parted_drop 4)"
ckp_whole="$(parted_drop 4)"
[ "$ckp_fewer|$ckp_whole" = "ran fewer checks than its record: 4 now, 12 then|" ] \
  && check "#5664 and one that measured everything replaces it" ok \
  || check "#5664 and one that measured everything replaces it" "it said '$ckp_fewer' and '$ckp_whole'"
printf '3 40 2\n' > "$CKPSTORE/suites%2Ftest-parted.sh"
ckp_old="$(parted_drop 12 "#1 the case no Mac here runs, at a load of 3")"
ckp_named="$(parted_drop 12 "#1 the case no Mac here runs, at a load of 3")"
[ "$ckp_old|$ckp_named" = "ran fewer checks than its record: 12 now, 40 then|" ] \
  && check "#5664 a record from before parts were named is replaced by a run that passed" ok \
  || check "#5664 a record from before parts were named is replaced by a run that passed" "it said '$ckp_old' and '$ckp_named'"
rm -f "$CKPSTORE/suites%2Ftest-parted.sh"
parted_drop 12 "#1 the case: could not unpack 0a1b2c3d4 in /tmp/one.Xa81/x" > /dev/null
ckp_moved="$(parted_drop 9 "#1 the case: could not unpack ffe09b771 in /tmp/one.Qz07/x")"
ckp_moved_after="$(parted_drop 9 "#1 the case: could not unpack 77ab01c2e in /tmp/one.Lm55/x")"
[ "$ckp_moved|$ckp_moved_after" = "ran fewer checks than its record: 9 now, 12 then|" ] \
  && check "#5664 a part whose text carries a commit and a temp folder is the same part on the next run" ok \
  || check "#5664 a part whose text carries a commit and a temp folder is the same part on the next run" "it said '$ckp_moved' and '$ckp_moved_after'"

# ---------------------------------------------------------------------------
# A timing that measured a REFUSAL is not a measurement (claude-config#229).
# ---------------------------------------------------------------------------
# The store held 0 for tests/test-claude-sync.sh, which is the slowest suite in this repo by a
# factor of four and was measured at 231 seconds in the same session. The launch order that record
# produced put it 41st of 44, so the slowest suite ran last on the smallest share of the budget
# with everything else already finished, while this runner reported "launch order from measured
# wall clock for 44 of 44 suite(s)". The run is simply slower, which is the symptom #139 existed to
# remove, and nothing in the output reads as wrong.
#
# A suite that exits at once leaves a real measurement of zero, and the runner recorded what a
# suite COST without asking whether it did anything. The sync suite exits in well under a second
# when it refuses its own lock, so a moment of overlap between two runs governs every run
# afterwards until a clean one happens to overwrite it (L330).
#
# What tells the two apart is already in front of the runner: a suite that did its work prints its
# own SUITE-RESULT line, and one that refused, died or could not run here does not.
RF="$TMPROOT/refusal"
RFSTORE="$TMPROOT/refusal-store"
mkdir -p "$RF/suites" "$RFSTORE"
mk_counting_suite "$RF/suites" honest 12
# A suite that refuses at once, exactly as the sync suite does when it meets its own lock: no
# result line, non-zero, instantly.
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "another run is already going. Refusing rather than queueing behind it." >&2\n'
  printf 'exit 2\n'
} > "$RF/suites/test-refuser.sh"
chmod +x "$RF/suites/test-refuser.sh"

out_rf="$(HOOK_TESTS_ROOT="$RF" HOOK_TESTS_TIMINGS="$RFSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$RF/suites" 2>&1)"; code_rf=$?
[ "$code_rf" -ne 0 ] \
  && check "#229 a suite that refused still fails the run" ok \
  || check "#229 a suite that refused still fails the run" "exit=$code_rf out=$out_rf"
rf_key="$(ls "$RFSTORE" 2>/dev/null | grep 'test-refuser\.sh$' | awk 'NR==1')"
[ -z "$rf_key" ] \
  && check "#229 and no timing is recorded for it, because it measured a refusal" ok \
  || check "#229 and no timing is recorded for it, because it measured a refusal" "it recorded '$(cat "$RFSTORE/$rf_key" 2>/dev/null)' under $rf_key"
# The control, and the whole of what makes the check above mean anything: the suite that DID its
# work in the same run is recorded. Without it a runner that stopped recording altogether would
# pass (L159, L1).
rf_ok_key="$(ls "$RFSTORE" 2>/dev/null | grep 'test-honest\.sh$' | awk 'NR==1')"
[ -n "$rf_ok_key" ] \
  && check "#229 and the suite that did its work in the same run IS recorded" ok \
  || check "#229 and the suite that did its work in the same run IS recorded" "$(ls "$RFSTORE" 2>/dev/null | tr '\n' ' ')"

# A record that already exists is LEFT ALONE by a run that refused, rather than overwritten with
# the refusal's zero. That is the case that actually bit on 2026-08-30: the store held a good
# record, measured at 231 seconds in that same session, and one overlapping run replaced it.
printf '231 900\n' > "$RFSTORE/$(ls "$RFSTORE" | grep 'test-honest' | awk 'NR==1')" 2>/dev/null || true
RFK="$(printf '%s' "suites/test-refuser.sh" | sed 's/%/%25/g; s#/#%2F#g')"
printf '231 900\n' > "$RFSTORE/$RFK"
HOOK_TESTS_ROOT="$RF" HOOK_TESTS_TIMINGS="$RFSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$RF/suites" >/dev/null 2>&1
[ "$(awk 'NR==1{print $1}' "$RFSTORE/$RFK" 2>/dev/null)" = 231 ] \
  && check "#229 a good record survives a run in which that suite refused" ok \
  || check "#229 a good record survives a run in which that suite refused" "it now reads '$(cat "$RFSTORE/$RFK" 2>/dev/null)'"

# And the run SAYS when the suite it launched first is not the one that costs the most, which is the
# single line that would have made the original defect visible without reading the cache by hand
# (L11). The refuser has no record so it is launched last by size among the unmeasured, and the
# honest suite leads; the fixture below is the other way round.
LEAD="$TMPROOT/lead"
LEADSTORE="$TMPROOT/lead-store"
mkdir -p "$LEAD/suites" "$LEADSTORE"
mk_slot_suite "$LEAD/suites" quick
{
  printf '#!/usr/bin/env bash\n'
  printf 'sleep 2\n'
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$LEAD/suites/test-slowest.sh"
chmod +x "$LEAD/suites/test-slowest.sh"
# A record that makes the FAST suite lead, which is exactly the shape a poisoned store produces.
printf '99\n' > "$LEADSTORE/$(printf '%s' "suites/test-quick.sh" | sed 's/%/%25/g; s#/#%2F#g')"
printf '0\n'  > "$LEADSTORE/$(printf '%s' "suites/test-slowest.sh" | sed 's/%/%25/g; s#/#%2F#g')"
out_lead="$(HOOK_TESTS_ROOT="$LEAD" HOOK_TESTS_TIMINGS="$LEADSTORE" HOOK_TESTS_BUDGET=4 HOOK_TESTS_JOBS=2 bash "$RUNNER" "$LEAD/suites" 2>&1)"
case "$out_lead" in
  *"launched first is not the one that costs the most"*)
    check "#229 the run says when the suite it launched first was not the slowest" ok ;;
  *)
    check "#229 the run says when the suite it launched first was not the slowest" "out=$out_lead" ;;
esac
# The control: a run whose order was right says nothing, or the line is on every run and stops
# being read (L36, L159). The store now holds what the run above measured, so this one leads with
# the suite that really is slowest.
out_lead2="$(HOOK_TESTS_ROOT="$LEAD" HOOK_TESTS_TIMINGS="$LEADSTORE" HOOK_TESTS_BUDGET=4 HOOK_TESTS_JOBS=2 bash "$RUNNER" "$LEAD/suites" 2>&1)"
case "$out_lead2" in
  *"launched first is not the one that costs the most"*)
    check "#229 and a run that led with the slowest suite says nothing" "out=$out_lead2" ;;
  *)
    check "#229 and a run that led with the slowest suite says nothing" ok ;;
esac

# ---------------------------------------------------------------------------
# A spool write is ATTRIBUTED before the run is failed for it (claude-config#230).
# ---------------------------------------------------------------------------
# The runner brackets every run with a listing and a byte count of the live issue spool, and
# reports ANY change as a suite violating L2. That is the right shape for the defect it was built
# for, a suite that sources lib/issue-spool.sh before setting CLAUDE_ISSUE_SPOOL_DIR. But the spool
# is a machine wide store with other legitimate writers, and this Mac routinely runs several Claude
# sessions at once: measured 2026-08-30, a run in which all 44 suites passed was failed by 1,180
# bytes a session working in a completely different repository had written while it ran.
#
# Every record carries the working directory it came from, so the added lines are read and judged
# one at a time. This is the same shape as #159, where a global watchdog count was made specific by
# tagging so it could only ever include the run's own.
SPOOL="$TMPROOT/live-spool"
SP="$TMPROOT/spooltest"
mkdir -p "$SPOOL" "$SP/suites"
sp_record(){   # sp_record <cwd> -> one spool line
  printf '{"ts":"2026-08-30T12:00:00Z","status":"found","agent":"","session":"s","cwd":"%s","findings":["x"]}\n' "$1"
}
# A suite that writes into the live spool from ELSEWHERE, standing in for another session's
# harvest firing mid-run. It is a suite only so that something writes while the runner is watching.
mk_spool_writer(){   # mk_spool_writer <name> <cwd to record>
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf %s >> "%s/other.jsonl"\n' "'$(sp_record "$2")'" "$SPOOL"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$SP/suites/test-$1.sh"
  chmod +x "$SP/suites/test-$1.sh"
}

# Another project's session. The run must PASS, and must say the spool grew without blaming itself.
# A path outside this repo and outside any temp directory, which is what makes it somebody else's.
# Not under /Users: check-home-paths refuses a line naming one machine's home directory, and it is
# right to, because such a line is wrong on every other Mac (measured, it caught this).
mk_spool_writer elsewhere "/opt/another-project/checkout"
out_sp="$(CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" HOOK_TESTS_ROOT="$SP" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$SP/suites" 2>&1)"; code_sp=$?
[ "$code_sp" -eq 0 ] \
  && check "#230 a spool write from another project does not fail the run" ok \
  || check "#230 a spool write from another project does not fail the run" "exit=$code_sp out=$out_sp"
case "$out_sp" in
  *"from work in other directories"*)
    check "#230 and the run says the spool grew and that it was not its doing" ok ;;
  *)
    check "#230 and the run says the spool grew and that it was not its doing" "out=$out_sp" ;;
esac
case "$out_sp" in
  *"SUITES WROTE INTO THE LIVE SPOOL"*)
    check "#230 and it does not accuse a suite of writing it" "out=$out_sp" ;;
  *)
    check "#230 and it does not accuse a suite of writing it" ok ;;
esac

# Unstamped records are no longer judged by their directory, or by having none (claude-config#880):
# every such rule red healthy runs when another session drained or rewrote the spool. The one rule
# left, a line stamped with this run's id, is tested in the #275 and #880 sections below.
rm -f "$SPOOL"/*.jsonl "$SP/suites"/test-elsewhere.sh

# And the control for all of it: a run that touched the spool not at all says nothing about it.
rm -f "$SPOOL"/*.jsonl "$SP/suites"/test-anon.sh
mk_counting_suite "$SP/suites" quiet 3
out_sp4="$(CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" HOOK_TESTS_ROOT="$SP" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$SP/suites" 2>&1)"; code_sp4=$?
case "$out_sp4" in
  *"LIVE SPOOL"*|*"other directories"*)
    check "#230 a run that wrote nothing to the spool says nothing about it" "out=$out_sp4" ;;
  *)
    [ "$code_sp4" -eq 0 ] \
      && check "#230 a run that wrote nothing to the spool says nothing about it" ok \
      || check "#230 a run that wrote nothing to the spool says nothing about it" "exit=$code_sp4" ;;
esac

# ---------------------------------------------------------------------------
# What each suite said about dividing its OWN work reaches the log (claude-config#232).
# ---------------------------------------------------------------------------
# A passing suite's output is printed NOWHERE, so a suite that went back to counting its sections
# instead of using what it measured would simply be slower, on every run, with nothing anywhere
# saying so. That is the silent regression the whole timings milestone existed to remove, one level
# up (L3, L98). The suites report it in a line a machine can read and the runner echoes it.
DV="$TMPROOT/divisions"; mkdir -p "$DV/suites"
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "SUITE-DIVISION measured=7 total=9 by=section-time"\n'
  printf 'echo "SUITE-DIVISION measured=7 total=9 by=section-time"\n'
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$DV/suites/test-divider.sh"
chmod +x "$DV/suites/test-divider.sh"
mk_counting_suite "$DV/suites" quietone 2
out_dv="$(HOOK_TESTS_ROOT="$DV" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$DV/suites" 2>&1)"; code_dv=$?
[ "$code_dv" -eq 0 ] \
  && check "#232 a suite reporting its own division still passes" ok \
  || check "#232 a suite reporting its own division still passes" "exit=$code_dv out=$out_dv"
case "$out_dv" in
  *"how each suite divided its own work"*"test-divider.sh: SUITE-DIVISION measured=7 total=9"*)
    check "#232 and the runner echoes what it said, naming the suite" ok ;;
  *)
    check "#232 and the runner echoes what it said, naming the suite" "out=$out_dv" ;;
esac
# Each shard of a sharded suite prints its own copy, so the same line arrives several times and the
# echo would say it several times. Deduplicated, or the log grows with the shard count and says
# nothing more.
_dv_n="$(printf '%s\n' "$out_dv" | grep -c 'test-divider.sh: SUITE-DIVISION' || true)"
[ "${_dv_n:-0}" -eq 1 ] \
  && check "#232 and it says it once however many times the suite said it" ok \
  || check "#232 and it says it once however many times the suite said it" "it appeared ${_dv_n:-0} times"
# The control: a run where nothing divides anything says nothing about division, or the line is
# printed on every run and stops being read (L36, L159).
rm -f "$DV/suites/test-divider.sh"
out_dv2="$(HOOK_TESTS_ROOT="$DV" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$DV/suites" 2>&1)"
case "$out_dv2" in
  *"how each suite divided its own work"*)
    check "#232 a run where nothing reported a division says nothing about it" "out=$out_dv2" ;;
  *)
    check "#232 a run where nothing reported a division says nothing about it" ok ;;
esac

# ---------------------------------------------------------------------------
# WHO wrote is answered by a marker the suites carry, not by where the record came from
# (claude-config#275).
# ---------------------------------------------------------------------------
# The attribution above splits on the record's own working directory: inside this repo means a
# suite, elsewhere means another session. That split cannot see the normal case on this machine,
# which is a second Claude session working in THIS repo. Measured 2026-09-02, a run was failed by
# two HARVEST FAILED records the real SubagentStop hook wrote for another session, cwd this repo,
# and no suite in the tree can write there because they all set CLAUDE_ISSUE_SPOOL_DIR first.
#
# So the runner stamps every write a suite makes: it exports a run id, and the spool library puts
# it in the record. A record carrying one was written under a test run and is the L2 violation this
# exists to catch. A record carrying none was not, whatever directory it names. That is positive
# identification rather than a second heuristic on top of the first (L70).
#
# TMPDIR is pointed away from the fixture on purpose, so a record naming a fixture path is judged
# by the rule under test rather than by the throwaway-directory branch above it.
SP2="$TMPROOT/spool275"
SPOOL2="$TMPROOT/live-spool-275"
mkdir -p "$SPOOL2" "$SP2/suites" "$SP2/nottmp"
# The repo the records claim to come from is a path that is under NEITHER temp root. The guard
# treats anything under TMPDIR or under /tmp as a throwaway directory, and on the Linux runner
# TMPDIR is unset so the fixture itself lived under /tmp and every record read as a suite's doing.
# Pointing TMPDIR away is not enough, because /tmp is checked outright. Not under /Users either:
# check-home-paths refuses a line naming one machine's home directory, and it is right to.
SP2_REPO="/opt/a-repo-of-its-own"
sp2_run(){ # sp2_run [extra env assignments...]   -> one runner run over the #275 fixtures
  env TMPDIR="$SP2/nottmp" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL2" HOOK_TESTS_ROOT="$SP2_REPO" \
      HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 "$@" bash "$RUNNER" "$SP2/suites" 2>&1
}
# Another session, working in this repo: a record naming a path inside the root, with no marker.
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf %s >> "%s/other.jsonl"\n' \
    "'{\"ts\":\"2026-09-02T12:00:00Z\",\"status\":\"error\",\"agent\":\"subagent\",\"cwd\":\"$SP2_REPO/a/b\",\"error\":\"no transcript\"}'" "$SPOOL2"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$SP2/suites/test-othersession.sh"
chmod +x "$SP2/suites/test-othersession.sh"
out_m1="$(sp2_run)"; code_m1=$?
[ "$code_m1" -eq 0 ] \
  && check "#275 an unmarked record from inside this repo does not fail the run" ok \
  || check "#275 an unmarked record from inside this repo does not fail the run" "exit=$code_m1 out=$out_m1"
case "$out_m1" in
  *"from work in other directories"*)
    check "#275 and the run says the spool grew without blaming itself" ok ;;
  *)
    check "#275 and the run says the spool grew without blaming itself" "out=$out_m1" ;;
esac

# THE SEAM (claude-config#880): the runner hands every suite a throwaway spool of its own, so a
# suite that writes through the library WITHOUT setting the override, which is what the original
# defect looked like, lands there and never in the live store. The run passes and the live spool is
# untouched; the record is found in the throwaway, which proves the write happened at all (L159).
rm -f "$SPOOL2"/*.jsonl "$SP2/suites"/test-othersession.sh
{
  printf '#!/usr/bin/env bash\n'
  printf '. "%s/lib/issue-spool.sh"\n' "$DIR"
  printf 'issue_spool_note "$PWD" "a finding no suite may leave in the live spool" suite-fixture >/dev/null 2>&1\n'
  printf 'cat "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl > "%s/seam-copy" 2>/dev/null\n' "$SP2"
  printf 'printf "%%s\\n" "$CLAUDE_ISSUE_SPOOL_DIR" > "%s/seam-dir"\n' "$SP2"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$SP2/suites/test-seamwriter.sh"
chmod +x "$SP2/suites/test-seamwriter.sh"
rm -f "$SP2/seam-copy" "$SP2/seam-dir"
out_s1="$(sp2_run)"; code_s1=$?
[ "$code_s1" -eq 0 ] \
  && check "#880 a suite writing through the library with no override does not fail the run" ok \
  || check "#880 a suite writing through the library with no override does not fail the run" "exit=$code_s1 out=$out_s1"
[ -z "$(cat "$SPOOL2"/*.jsonl 2>/dev/null)" ] \
  && check "#880 and nothing reached the live spool" ok \
  || check "#880 and nothing reached the live spool" "live=$(cat "$SPOOL2"/*.jsonl 2>/dev/null)"
if grep -q "suite_run" "$SP2/seam-copy" 2>/dev/null && [ "$(cat "$SP2/seam-dir" 2>/dev/null)" != "$SPOOL2" ]; then
  check "#880 and the record landed, stamped, in the throwaway spool the runner handed it" ok
else
  check "#880 and the record landed, stamped, in the throwaway spool the runner handed it" "dir=$(cat "$SP2/seam-dir" 2>/dev/null) copy=$(cat "$SP2/seam-copy" 2>/dev/null)"
fi
rm -f "$SP2/suites"/test-seamwriter.sh

# The half that must still fire: a suite that points the library at the LIVE spool itself, past the
# seam, carries the run's stamp and fails the run. Through the REAL library rather than a hand
# written record, so it is the stamping itself under test and not a fixture's imitation (L52).
{
  printf '#!/usr/bin/env bash\n'
  printf 'export CLAUDE_ISSUE_SPOOL_DIR="%s"\n' "$SPOOL2"
  printf '. "%s/lib/issue-spool.sh"\n' "$DIR"
  printf 'issue_spool_note "$PWD" "a finding no suite may leave in the live spool" suite-fixture >/dev/null 2>&1\n'
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$SP2/suites/test-libwriter.sh"
chmod +x "$SP2/suites/test-libwriter.sh"
out_m2="$(sp2_run)"; code_m2=$?
[ "$code_m2" -ne 0 ] \
  && check "#275 a suite writing through the library still fails the run" ok \
  || check "#275 a suite writing through the library still fails the run" "exit=$code_m2 out=$out_m2"
case "$out_m2" in
  *"SUITES WROTE INTO THE LIVE SPOOL"*)
    check "#275 and it is named as the L2 violation it is" ok ;;
  *)
    check "#275 and it is named as the L2 violation it is" "out=$out_m2" ;;
esac
case "$out_m2" in
  *"written under this test run"*)
    check "#275 and the record is attributed to the run that stamped it" ok ;;
  *)
    check "#275 and the record is attributed to the run that stamped it" "out=$out_m2" ;;
esac

# The marker is only evidence while the stamping works, and a stamping that has quietly stopped
# makes every write read as somebody else's, which is the guard going blind while passing (L345).
# So the runner proves the mechanism on a throwaway spool before it trusts an absence, and says so
# and counts every line the live spool gains against itself when it cannot. The proof is pointed at a
# library that does not stamp by a copy of the runner staged beside one: the runner reads only the
# library beside it, never one the environment names, as the Slack drafts gate cannot read a sourced
# path the environment chooses (claude-config#2538).
rm -f "$SPOOL2"/*.jsonl "$SP2/suites"/test-libwriter.sh
mkdir -p "$SP2/runner"
cp "$RUNNER" "$SP2/runner/run-all-tests.sh"
cp -RL "$DIR/lib" "$SP2/runner/lib"
STUBLIB="$SP2/runner/lib/issue-spool.sh"
{
  printf '#!/usr/bin/env bash\n'
  printf 'issue_spool_note(){ printf %s >> "$CLAUDE_ISSUE_SPOOL_DIR/stub.jsonl"; }\n' \
    "'{\"ts\":\"2026-09-02T12:00:00Z\",\"status\":\"found\",\"cwd\":\"/nowhere\",\"findings\":[\"x\"]}\\n'"
} > "$STUBLIB"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf %s >> "%s/other.jsonl"\n' \
    "'{\"ts\":\"2026-09-02T12:00:00Z\",\"status\":\"error\",\"agent\":\"subagent\",\"cwd\":\"$SP2_REPO/a/b\",\"error\":\"no transcript\"}'" "$SPOOL2"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$SP2/suites/test-othersession.sh"
chmod +x "$SP2/suites/test-othersession.sh"
out_m3="$(env TMPDIR="$SP2/nottmp" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL2" HOOK_TESTS_ROOT="$SP2_REPO" \
  HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 bash "$SP2/runner/run-all-tests.sh" "$SP2/suites" 2>&1)"; code_m3=$?
case "$out_m3" in
  *"could not be proved"*)
    check "#275 a marker that cannot be proved is announced rather than trusted" ok ;;
  *)
    check "#275 a marker that cannot be proved is announced rather than trusted" "out=$out_m3" ;;
esac
[ "$code_m3" -ne 0 ] \
  && check "#275 and every added line then counts against the run, which fails closed" ok \
  || check "#275 and every added line then counts against the run, which fails closed" "exit=$code_m3 out=$out_m3"

# The control: with the real library the proof passes, so the fallback line is NOT printed. Without
# this, a runner that could never prove the marker would satisfy every check above (L159).
out_m4="$(sp2_run)"
case "$out_m4" in
  *"could not be proved"*)
    check "#275 and a run whose marker works says nothing about proving it" "out=$out_m4" ;;
  *)
    check "#275 and a run whose marker works says nothing about proving it" ok ;;
esac


# ---------------------------------------------------------------------------
# Another session DRAINING or rewriting the spool mid run is not a suite writing it
# (claude-config#880).
# ---------------------------------------------------------------------------
# The bracket used to judge the bytes past each file's old size. The spool has writers that do not
# append: a clear moves records out of a pending file into its archive, file-errors rewrites a file
# in place, compaction rewrites the lot. Any of those during a run made the old offset land on
# records nobody added, or in the middle of one, and the run was failed with every suite passing.
# Measured 2026-10-06, at least three full runs of 116 green suites were failed that way, one of
# them while the spool SHRANK, from 11035050 bytes to 11032745.
#
# So the fixtures below seed the live spool with records that WOULD be blamed if they were read as
# new (no working directory, a throwaway directory, an old run's stamp), and then a suite moves,
# rewrites, truncates or re-stamps them the way another session's drain does. None of that is a
# suite writing: each run must pass. Where the same suite also appends a record from elsewhere, the
# run must still SEE that, so the bracket is shown to be looking (L159).
SP880="$TMPROOT/spool880"
SPOOL880="$TMPROOT/live-spool-880"
mkdir -p "$SPOOL880" "$SP880/suites" "$SP880/nottmp"
sp880_run(){ # sp880_run [extra env assignments...]   -> one runner run over the #880 fixtures
  env TMPDIR="$SP880/nottmp" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL880" HOOK_TESTS_ROOT="$SP2_REPO" \
      HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 "$@" bash "$RUNNER" "$SP880/suites" 2>&1
}
sp880_seed(){ # three records already in the live spool, each blamed by the old reading
  rm -f "$SPOOL880"/*.jsonl "$SP880/suites"/*.sh
  {
    printf '{"ts":"2026-10-06T10:00:00Z","status":"found","findings":["no directory recorded"]}\n'
    printf '{"ts":"2026-10-06T10:00:01Z","status":"found","cwd":"%s/scratch","findings":["a throwaway directory"]}\n' "$SP880/nottmp"
    printf '{"ts":"2026-10-06T10:00:02Z","status":"found","cwd":"/opt/elsewhere","suite_run":"run-all-tests.1.1","findings":["an old run"]}\n'
  } > "$SPOOL880/pending.jsonl"
  printf '{"ts":"2026-10-01T09:00:00Z","status":"found","cwd":"/opt/elsewhere","findings":["filed long ago"]}\n' \
    > "$SPOOL880/pending.filed.jsonl"
}
sp880_suite(){ # sp880_suite <name> <shell body>   -> a suite that does <body> to the live spool, then passes
  {
    printf '#!/usr/bin/env bash\n'
    printf 'S="%s"\n' "$SPOOL880"
    printf '%s\n' "$2"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$SP880/suites/test-$1.sh"
  chmod +x "$SP880/suites/test-$1.sh"
}
SP880_ELSEWHERE='{"ts":"2099-01-01T00:00:00Z","status":"found","cwd":"/opt/another-project/checkout","findings":["written by another session"]}'

# A drain: the pending records are appended to the archive and the pending file is emptied. The
# archive GROWS by exactly the records that were already there.
sp880_seed
sp880_suite drain "cat \"\$S/pending.jsonl\" >> \"\$S/pending.filed.jsonl\"; : > \"\$S/pending.jsonl\"
printf '%s\\n' '$SP880_ELSEWHERE' >> \"\$S/pending.jsonl\""
out_d1="$(sp880_run)"; code_d1=$?
[ "$code_d1" -eq 0 ] \
  && check "#880 another session draining the spool mid run does not fail the run" ok \
  || check "#880 another session draining the spool mid run does not fail the run" "exit=$code_d1 out=$out_d1"
case "$out_d1" in
  *"SUITES WROTE INTO THE LIVE SPOOL"*)
    check "#880 and the moved records are not blamed on a suite" "out=$out_d1" ;;
  *)
    check "#880 and the moved records are not blamed on a suite" ok ;;
esac
case "$out_d1" in
  *"from work in other directories"*"/opt/another-project/checkout"*)
    check "#880 and the record that really was added during the drain is still seen" ok ;;
  *)
    check "#880 and the record that really was added during the drain is still seen" "out=$out_d1" ;;
esac
case "$out_d1" in
  *"/opt/elsewhere"*)
    check "#880 and a record that only moved is not reported as added" "out=$out_d1" ;;
  *)
    check "#880 and a record that only moved is not reported as added" ok ;;
esac

# A rewrite in place that leaves the file LARGER: one more record at the FRONT, then the same
# records in another order. Past the old size now sits the middle of a record nobody added, which
# the old reading counted as a record with no working directory.
sp880_seed
sp880_suite rewrite "{ printf '%s\\n' '$SP880_ELSEWHERE'; sort -r \"\$S/pending.jsonl\"; } > \"\$S/pending.next\"
mv \"\$S/pending.next\" \"\$S/pending.jsonl\""
out_d2="$(sp880_run)"; code_d2=$?
[ "$code_d2" -eq 0 ] \
  && check "#880 a file rewritten in place and grown mid run does not fail the run" ok \
  || check "#880 a file rewritten in place and grown mid run does not fail the run" "exit=$code_d2 out=$out_d2"
case "$out_d2" in
  *"could not be attributed"*|*"SUITES WROTE INTO THE LIVE SPOOL"*)
    check "#880 and no fragment of a record is read as one" "out=$out_d2" ;;
  *)
    check "#880 and no fragment of a record is read as one" ok ;;
esac

# A shrink and nothing else. Removing records can never be a suite polluting the store, so it can
# never fail the run, and there is nothing to report either.
sp880_seed
sp880_suite shrink ": > \"\$S/pending.jsonl\"; rm -f \"\$S/pending.filed.jsonl\""
out_d3="$(sp880_run)"; code_d3=$?
[ "$code_d3" -eq 0 ] \
  && check "#880 a spool that only shrank does not fail the run" ok \
  || check "#880 a spool that only shrank does not fail the run" "exit=$code_d3 out=$out_d3"
case "$out_d3" in
  *"LIVE SPOOL"*|*"other directories"*)
    check "#880 and it says nothing about the spool" "out=$out_d3" ;;
  *)
    check "#880 and it says nothing about the spool" ok ;;
esac

# A record an EARLIER run stamped, re-stamped by another session's clear (which adds the session
# it left the record for). The line is new, and its stamp is not this run's: an old pollution
# being tidied is not this run polluting.
sp880_seed
sp880_suite restamp "sed 's/\"suite_run\"/\"seen_by\":[\"s2\"],\"suite_run\"/' \"\$S/pending.jsonl\" > \"\$S/pending.next\"
mv \"\$S/pending.next\" \"\$S/pending.jsonl\""
out_d4="$(sp880_run)"; code_d4=$?
[ "$code_d4" -eq 0 ] \
  && check "#880 another run's old stamp, rewritten mid run, does not fail this run" ok \
  || check "#880 another run's old stamp, rewritten mid run, does not fail this run" "exit=$code_d4 out=$out_d4"
# The fixture has to have actually changed the line, or this passes for having done nothing.
grep -q '"seen_by"' "$SPOOL880/pending.jsonl" \
  && check "#880 and the fixture really did rewrite the stamped record" ok \
  || check "#880 and the fixture really did rewrite the stamped record" "spool=$(cat "$SPOOL880/pending.jsonl")"

# An UNSTAMPED record rewritten with changed content: the no-directory and throwaway-directory
# records, each given the field a clear adds. The lines are new to the comparison, and either one
# read as a write fails the run. The new field goes FIRST, so the keys are reordered too. None of
# them carries this run's stamp, so none is this run's doing.
sp880_seed
sp880_suite rewriteplain "sed 's/^{/{\"seen_by\":[\"s2\"],/' \"\$S/pending.jsonl\" > \"\$S/pending.next\"
mv \"\$S/pending.next\" \"\$S/pending.jsonl\""
out_d7="$(sp880_run)"; code_d7=$?
[ "$code_d7" -eq 0 ] \
  && check "#880 an unstamped existing record rewritten mid run does not fail the run" ok \
  || check "#880 an unstamped existing record rewritten mid run does not fail the run" "exit=$code_d7 out=$out_d7"
[ "$(grep -c '^{"seen_by"' "$SPOOL880/pending.jsonl")" -eq 3 ] \
  && check "#880 and the fixture really did rewrite every record, ts no longer first" ok \
  || check "#880 and the fixture really did rewrite every record, ts no longer first" "spool=$(cat "$SPOOL880/pending.jsonl")"

# The half that must still fire, through the same fixtures: a suite writing a record that carries
# THIS run's stamp goes red even while another session drains around it.
sp880_seed
sp880_suite drainplus "cat \"\$S/pending.jsonl\" >> \"\$S/pending.filed.jsonl\"; : > \"\$S/pending.jsonl\"
printf '{\"ts\":\"2026-10-06T11:00:00Z\",\"status\":\"found\",\"cwd\":\"/opt/elsewhere\",\"suite_run\":\"%s\",\"findings\":[\"x\"]}\\n' \"\$CLAUDE_SUITE_RUN_ID\" >> \"\$S/pending.jsonl\""
out_d5="$(sp880_run)"; code_d5=$?
[ "$code_d5" -ne 0 ] \
  && check "#880 a suite writing the live spool during a drain still fails the run" ok \
  || check "#880 a suite writing the live spool during a drain still fails the run" "exit=$code_d5 out=$out_d5"
case "$out_d5" in
  *"SUITES WROTE INTO THE LIVE SPOOL"*"written under this test run"*)
    check "#880 and it is named as this run's write" ok ;;
  *)
    check "#880 and it is named as this run's write" "out=$out_d5" ;;
esac

# The same write hidden by a SAME SIZE drain (claude-config#884). The bracket used to compare
# records only when the file list or the total byte count had moved, and another session removing
# exactly as many bytes as a suite added leaves both unchanged. The suite below empties a file
# holding one seeded record and appends a stamped record padded to that record's exact length, so
# every file is still there and the total is identical; the run must still go red.
sp880_seed
printf '{"ts":"2026-10-06T10:00:03Z","status":"found","cwd":"/opt/elsewhere","findings":["%s"]}\n' \
  "$(printf 'p%.0s' $(seq 1 400))" > "$SPOOL880/samesize.jsonl"
sp880_suite samesize "want=\$(wc -c < \"\$S/samesize.jsonl\" | tr -d ' ')
base=\$(printf '{\"ts\":\"2026-10-06T11:00:00Z\",\"status\":\"found\",\"cwd\":\"/opt/elsewhere\",\"suite_run\":\"%s\",\"findings\":[\"\"]}\\n' \"\$CLAUDE_SUITE_RUN_ID\" | wc -c | tr -d ' ')
pad=\$(printf 'q%.0s' \$(seq 1 \$((want - base))))
: > \"\$S/samesize.jsonl\"
printf '{\"ts\":\"2026-10-06T11:00:00Z\",\"status\":\"found\",\"cwd\":\"/opt/elsewhere\",\"suite_run\":\"%s\",\"findings\":[\"%s\"]}\\n' \"\$CLAUDE_SUITE_RUN_ID\" \"\$pad\" >> \"\$S/pending.jsonl\""
out_d8="$(sp880_run)"; code_d8=$?
[ "$code_d8" -ne 0 ] \
  && check "#884 a stamped write hidden by a same size drain still fails the run" ok \
  || check "#884 a stamped write hidden by a same size drain still fails the run" "exit=$code_d8 out=$out_d8"
# And the fixture really did keep the total identical, or the case above is the ordinary one.
case "$out_d8" in
  *"Bytes went from "*)
    _d8_from="$(printf '%s\n' "$out_d8" | sed -n 's/.*Bytes went from \([0-9]*\) to \([0-9]*\)\..*/\1/p')"
    _d8_to="$(printf '%s\n' "$out_d8" | sed -n 's/.*Bytes went from \([0-9]*\) to \([0-9]*\)\..*/\2/p')"
    [ -n "$_d8_from" ] && [ "$_d8_from" = "$_d8_to" ] \
      && check "#884 and the fixture left the spool's total size unchanged" ok \
      || check "#884 and the fixture left the spool's total size unchanged" "from=$_d8_from to=$_d8_to" ;;
  *)
    check "#884 and the fixture left the spool's total size unchanged" "out=$out_d8" ;;
esac
rm -f "$SPOOL880/samesize.jsonl"

# A NESTED run: a suite that starts a runner of its own hands its children a different id, and a
# record from one of them is still a test writing the live store. The inner id therefore carries
# the outer one as its prefix, and the outer run claims it by that prefix.
sp880_seed
sp880_suite nested "printf '{\"ts\":\"2026-10-06T11:00:00Z\",\"status\":\"found\",\"cwd\":\"/opt/elsewhere\",\"suite_run\":\"%s/run-all-tests.99.99\",\"findings\":[\"x\"]}\\n' \"\$CLAUDE_SUITE_RUN_ID\" >> \"\$S/pending.jsonl\""
out_d6="$(sp880_run)"; code_d6=$?
[ "$code_d6" -ne 0 ] \
  && check "#880 a record from a run nested inside this one fails this run" ok \
  || check "#880 a record from a run nested inside this one fails this run" "exit=$code_d6 out=$out_d6"
# And the runner really does build the inner id that way, or the prefix above is a fixture's guess.
sp880_seed
sp880_suite showid "printf '%s\\n' \"\$CLAUDE_SUITE_RUN_ID\" > \"$SP880/seen-id\""
rm -f "$SP880/seen-id"
sp880_run CLAUDE_SUITE_RUN_ID=outer-run-880 >/dev/null
case "$(cat "$SP880/seen-id" 2>/dev/null)" in
  outer-run-880/run-all-tests.*)
    check "#880 a runner started under another run extends that run's id" ok ;;
  *)
    check "#880 a runner started under another run extends that run's id" "id=$(cat "$SP880/seen-id" 2>/dev/null)" ;;
esac
rm -f "$SPOOL880"/*.jsonl "$SP880/suites"/*.sh

# ---------------------------------------------------------------------------
# One layer under the bracket: the library REFUSES the write (claude-config#278).
# ---------------------------------------------------------------------------
# Everything above is a DETECTION. The record has already landed in Dan's real store by the time
# the run reports it, and two of them were sitting there when this was written, agent
# `suite-fixture`, from a scratch copy of this suite assembled by hand while profiling
# claude-config#239. The copy carried no CLAUDE_ISSUE_SPOOL_DIR, so it wrote where the library
# defaults to, which is the live one.
#
# A detection that fires afterwards asks every suite to remember a seam, and the ones that forget
# are exactly the ones nobody is looking at (L2). claude-sync already made this decision one layer
# along in claude-config#277: it refuses to apply the payload into the real config while a run id
# is set rather than reporting it later. This is the same refusal in issue_spool_append, which is
# the one function every writer goes through and therefore the one place it can be forgotten from
# (L30).
#
# HOME is pointed at a throwaway directory here, so the case that PROVES a write into the default
# store is structurally unable to reach the real one (L2). The library resolves its root every time
# it is needed, so the fake takes effect.
SP278="$TMPROOT/spool278"
REAL278="$SP278/home/.claude-issue-spool"
mkdir -p "$SP278/home" "$SP278/work" "$SP278/own"

# Empty rather than unset for both seams: the library treats an empty value as absent on each, and
# this suite inherits a real run id and a real spool directory from the runner that started it.
sp278_note(){ # sp278_note [env assignments...] -> one note through the REAL library
  env HOME="$SP278/home" CLAUDE_SUITE_RUN_ID= CLAUDE_ISSUE_SPOOL_DIR= "$@" \
      bash "$DIR/lib/issue-spool.sh" note "$SP278/work" \
      "a finding no suite may leave in the live spool" suite-fixture 2>&1
}

# The control first, and it is not optional: without it a refusal below is satisfied by a fixture
# that could never write at all, whatever the reason (L159).
rm -rf "$REAL278"
out_r1="$(sp278_note)"; code_r1=$?
if [ "$code_r1" -eq 0 ] && [ -n "$(ls -1 "$REAL278" 2>/dev/null)" ]; then
  check "#278 outside a test run a write into the default store still lands" ok
else
  check "#278 outside a test run a write into the default store still lands" "exit=$code_r1 out=$out_r1"
fi

rm -rf "$REAL278"
out_r2="$(sp278_note CLAUDE_SUITE_RUN_ID=run-278)"; code_r2=$?
[ "$code_r2" -ne 0 ] \
  && check "#278 the same write under a test run is refused" ok \
  || check "#278 the same write under a test run is refused" "exit=$code_r2 out=$out_r2"
[ -z "$(ls -1 "$REAL278" 2>/dev/null)" ] \
  && check "#278 and nothing reaches the store it was refused for" ok \
  || check "#278 and nothing reaches the store it was refused for" "left=$(ls -1 "$REAL278" 2>/dev/null | tr '\n' ' ')"
case "$out_r2" in
  *CLAUDE_ISSUE_SPOOL_DIR*)
    check "#278 and the refusal names the seam that fixes it" ok ;;
  *)
    check "#278 and the refusal names the seam that fixes it" "out=$out_r2" ;;
esac

# The case every suite in this tree is actually in, and the reason the refusal is safe to ship: a
# run id set AND a throwaway root of its own still writes. Without this the refusal could be a
# blanket one and satisfy everything above (L142).
out_r3="$(sp278_note CLAUDE_SUITE_RUN_ID=run-278 CLAUDE_ISSUE_SPOOL_DIR="$SP278/own")"; code_r3=$?
if [ "$code_r3" -eq 0 ] && [ -n "$(ls -1 "$SP278/own" 2>/dev/null)" ]; then
  check "#278 a run that points the spool at its own root still writes" ok
else
  check "#278 a run that points the spool at its own root still writes" "exit=$code_r3 out=$out_r3"
fi
# ---------------------------------------------------------------------------
# The other LIVE STORES are bracketed too, and the list has to cover every seam a suite can
# write through (claude-config#216, claude-config#272).
# ---------------------------------------------------------------------------
# The spool bracket above covers the store the first incident happened in. The same mistake reaches
# the rule files, the settings, the clone registry, the shell rc, and the two markers the watcher
# keeps in the real home. Nothing here had a test at all, so the list was a claim: the guard's own
# contract says a store on it is compared and an absent one is recorded as absent, and neither half
# had ever been seen to fire (L1, L151).
#
# The watcher marker is the one with teeth. A stale ~/.claude-sync-watch.pid makes the live daemon
# refuse to start, so a suite that runs `claude-sync watch` without pointing the seam at its own
# throwaway path stops config reaching the other Mac, silently, from a green run.
LS="$TMPROOT/livestores"
mkdir -p "$LS/claude-home" "$LS/suites" "$LS/spool"
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
printf 'a clone registry\n' > "$LS/registry"
printf 'a shell rc\n' > "$LS/zshrc"
# Every seam the runner reads, pointed at the fixture, so the "live" stores under test are these
# and the real ones are untouched. The runner is asked about the fixture's home, not Dan's.
ls_run(){ # ls_run   -> runs the fixture suites with every live-store seam pointed at $LS
  CLAUDE_HOME="$LS/claude-home" \
  SYNC_CLONE_REGISTRY="$LS/registry" \
  SYNC_ZSHRC="$LS/zshrc" \
  SYNC_WATCH_PID_FILE="$LS/watch.pid" \
  SYNC_HOLD_FILE="$LS/hold" \
  CLAUDE_ISSUE_SPOOL_DIR="$LS/spool" \
  HOOK_TESTS_ROOT="$LS" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 \
  bash "$RUNNER" "$LS/suites" 2>&1
}
# It REWRITES the store rather than appending to it, which is what a suite bound to the real path
# does: an apply installs whole files. An append is a different shape with different writers behind
# it, and it has its own fixture below (claude-config#277).
mk_store_writer(){ # mk_store_writer <name> <path it writes> <what it writes>
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf %s > "%s"\n' "'$3'" "$2"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$LS/suites/test-$1.sh"
  chmod +x "$LS/suites/test-$1.sh"
}
mk_store_appender(){ # mk_store_appender <name> <path it adds to> <what it adds>
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf %s >> "%s"\n' "'$3\n'" "$2"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$LS/suites/test-$1.sh"
  chmod +x "$LS/suites/test-$1.sh"
}

# The positive control FIRST, because everything below is a claim that this bracket notices a
# write, and a green on a new store would otherwise be satisfied by a fixture that never reached
# the guard (L246, L159).
mk_store_writer rules "$LS/claude-home/CLAUDE.md" 'a line no suite may add'
out_ls1="$(ls_run)"; code_ls1=$?
[ "$code_ls1" -ne 0 ] \
  && check "#216 a suite that changes a live rule file fails the run" ok \
  || check "#216 a suite that changes a live rule file fails the run" "exit=$code_ls1 out=$out_ls1"
case "$out_ls1" in
  *"SUITES CHANGED A LIVE STORE"*"$LS/claude-home/CLAUDE.md"*)
    check "#216 and the store that changed is named" ok ;;
  *)
    check "#216 and the store that changed is named" "out=$out_ls1" ;;
esac

# The watcher marker. A suite CREATES it rather than editing it, which is what running
# `claude-sync watch` against the real home actually does, and is the case a list that skipped
# absent paths could not see at all (L214).
rm -f "$LS/suites"/test-rules.sh
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
# It writes its OWN pid, which is what a suite that started a watcher and stopped it leaves behind,
# and which is certainly dead by the time the run is judged. A number picked out of the air would
# be a fixture whose meaning depends on what else the machine happens to be running (L224).
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "%%s\\n" "$$" > "%s"\n' "$LS/watch.pid"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$LS/suites/test-watchpid.sh"
chmod +x "$LS/suites/test-watchpid.sh"
out_ls2="$(ls_run)"; code_ls2=$?
[ "$code_ls2" -ne 0 ] \
  && check "#272 a suite that writes the watcher pid marker fails the run" ok \
  || check "#272 a suite that writes the watcher pid marker fails the run" "exit=$code_ls2 out=$out_ls2"
case "$out_ls2" in
  *"$LS/watch.pid"*)
    check "#272 and the marker it created is named, not just counted" ok ;;
  *)
    check "#272 and the marker it created is named, not just counted" "out=$out_ls2" ;;
esac

# The hold marker, the other store added in the same commit and left off the same list. A stale
# hold silences the automatic send rather than stopping it, so it fails quieter than the pid file.
rm -f "$LS/suites"/test-watchpid.sh "$LS/watch.pid"
mk_store_writer hold "$LS/hold" '99999999 1 a-mac a suite took a hold'
out_ls3="$(ls_run)"; code_ls3=$?
[ "$code_ls3" -ne 0 ] \
  && check "#272 a suite that writes the watcher hold marker fails the run" ok \
  || check "#272 a suite that writes the watcher hold marker fails the run" "exit=$code_ls3 out=$out_ls3"
case "$out_ls3" in
  *"$LS/hold"*)
    check "#272 and the hold marker is named too" ok ;;
  *)
    check "#272 and the hold marker is named too" "out=$out_ls3" ;;
esac

# The watcher marker has a legitimate writer that is NOT a suite, and the comparison has to know
# it. launchd keeps the live daemon alive and it restarts on its own: 562 restarts were recorded in
# the sync log by 2026-09-02, and one of them landed inside the very run that added this store to
# the list, which failed a green run of 49 suites. A guard that cries wolf is one nobody reads
# (L36), and the price of each cry is a full re-run (L293).
#
# So the marker is judged rather than compared. It names a pid: a watcher a SUITE started is a
# descendant of the run, and one the run started and stopped leaves a pid that is dead. Anything
# else alive on this machine is somebody else's. This fixture writes the pid of the process running
# THIS file, which is alive and is an ancestor of the run rather than a descendant, so it stands in
# for the daemon without needing one.
rm -f "$LS/suites"/test-hold.sh "$LS/hold"
mk_store_writer daemonpid "$LS/watch.pid" "$$"
out_ls5="$(ls_run)"; code_ls5=$?
[ "$code_ls5" -eq 0 ] \
  && check "#272 a watcher marker owned by something outside the run does not fail it" ok \
  || check "#272 a watcher marker owned by something outside the run does not fail it" "exit=$code_ls5 out=$out_ls5"
case "$out_ls5" in
  *"not because of these tests"*)
    check "#272 and the change is reported rather than passed over in silence" ok ;;
  *)
    check "#272 and the change is reported rather than passed over in silence" "out=$out_ls5" ;;
esac
# The same marker, with the runner's kill -0 of its pid refused (claude-config#4163). kill -0 exits 1
# for a process the shell may not signal, under a sandbox that refuses signals, as for one that has
# gone, and the runner read the refusal as a dead watcher and blamed a suite. The stand in refuses
# kill -0 of that one pid while it lives, in bash's words, and passes the rest to the real kill.
# The marker is removed first, so the suite's write is a change the runner has to judge.
rm -f "$LS/watch.pid"
out_ls5r="$(kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && [ "$2" = "$RUN_ALL_REFUSED_PID" ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }
  export -f kill; export RUN_ALL_REFUSED_PID="$$"; ls_run)"; code_ls5r=$?
[ "$code_ls5r" -eq 0 ] \
  && check "#4163 a watcher marker whose pid the runner may not signal-test does not fail the run" ok \
  || check "#4163 a watcher marker whose pid the runner may not signal-test does not fail the run" "exit=$code_ls5r out=$out_ls5r"

# The rule files have a legitimate writer too, and it is the sync itself (claude-config#277). The
# watch daemon pulls whatever the other Mac recorded and applies it into the live config, which is
# the daemon doing its job, and on 2026-09-02 a run of 44 suites was failed by LESSONS.md growing by
# 1,177 bytes while it ran. The guard's own comment stated the assumption it rested on, that nothing
# else legitimately writes these during a run, and it was false for three stores in one day (L375).
#
# Attributed from evidence the sync writes itself: each clone rewrites .last-applied on every apply,
# so its mtime says WHEN. The fixture touches that file from inside the run, which is the only way
# to land it in a window the runner computes from its own start (L130).
rm -f "$LS/suites"/test-hold.sh "$LS/suites"/test-daemonpid.sh "$LS/hold" "$LS/watch.pid"
mkdir -p "$LS/clone"
printf 'a commit\n' > "$LS/clone/.last-applied"
printf '%s\n' "$LS/clone" > "$LS/registry"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "a whole file the sync installed\\n" > "%s"\n' "$LS/claude-home/CLAUDE.md"
  printf 'printf "a newer commit\\n" > "%s"\n' "$LS/clone/.last-applied"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$LS/suites/test-syncapply.sh"
chmod +x "$LS/suites/test-syncapply.sh"
out_ls6="$(ls_run)"; code_ls6=$?
[ "$code_ls6" -eq 0 ] \
  && check "#277 a rule file the sync applied during the run does not fail it" ok \
  || check "#277 a rule file the sync applied during the run does not fail it" "exit=$code_ls6 out=$out_ls6"
case "$out_ls6" in
  *"applied config into this Mac while these ran"*)
    check "#277 and the run says the sync did it, naming the clone" ok ;;
  *)
    check "#277 and the run says the sync did it, naming the clone" "out=$out_ls6" ;;
esac

# The control, and the half that must never loosen: the same store changing with no apply behind it
# is still the L2 violation the bracket exists to catch. Same fixture, minus the touch (L159).
rm -f "$LS/suites"/test-syncapply.sh
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
# The apply is pinned into the PAST rather than merely left alone. Both ends of this comparison are
# whole seconds off the same clock, and the run above touched that file a moment ago, so leaving it
# would put the two inside one second of each other and the control would pass for the reason it is
# meant to catch (L130, L134).
touch -t 202001010000 "$LS/clone/.last-applied"
mk_store_writer rulesagain "$LS/claude-home/CLAUDE.md" 'a line no suite may add'
out_ls7="$(ls_run)"; code_ls7=$?
[ "$code_ls7" -ne 0 ] \
  && check "#277 the same change with no apply behind it still fails the run" ok \
  || check "#277 the same change with no apply behind it still fails the run" "exit=$code_ls7 out=$out_ls7"

# The register a run against a FIXTURE home reads (claude-config#1470). Every run above names it
# through SYNC_CLONE_REGISTRY. Left unnamed it defaulted to $HOME/.claude-sync-clones whatever
# CLAUDE_HOME was, so a run against a throwaway home read this Mac's real register: a real apply
# landing in the window excused the fixture's own store being rewritten, and the real register being
# rewritten by somebody else failed the fixture run. It now follows claude-sync's own rule: the real
# register only for this user's own ~/.claude, none for any other home. The planted "real" Mac is a
# throwaway HOME, and the control runs AS its own config to show the plant is reachable (L1).
rm -f "$LS/suites"/test-rulesagain.sh
RH="$LS/realhome"; mkdir -p "$RH/.claude" "$LS/realclone"
printf 'a commit\n' > "$LS/realclone/.last-applied"
touch -t 202001010000 "$LS/realclone/.last-applied"
printf '%s\n' "$LS/realclone" > "$RH/.claude-sync-clones"
# The shell rc and the watcher's two markers are the Mac's in the same way, so they follow the same
# rule and are left unnamed here too.
ls_run_home(){ # ls_run_home <CLAUDE_HOME> -> as ls_run, with HOME at the planted Mac and no Mac seams
  env -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_WATCH_PID_FILE -u SYNC_HOLD_FILE \
    HOME="$RH" CLAUDE_HOME="$1" \
    CLAUDE_ISSUE_SPOOL_DIR="$LS/spool" HOOK_TESTS_ROOT="$LS" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 \
    bash "$RUNNER" "$LS/suites" 2>&1
}
mk_real_apply(){ # mk_real_apply <rule file it rewrites> -> a suite standing in for a real apply
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf "a whole file the sync installed\\n" > "%s"\n' "$1"
    printf 'printf "a newer commit\\n" > "%s"\n' "$LS/realclone/.last-applied"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$LS/suites/test-realapply.sh"
  chmod +x "$LS/suites/test-realapply.sh"
}
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
mk_real_apply "$LS/claude-home/CLAUDE.md"
out_lsf1="$(ls_run_home "$LS/claude-home")"; code_lsf1=$?
[ "$code_lsf1" -ne 0 ] \
  && check "#1470 a fixture run is not excused by an apply the real register names" ok \
  || check "#1470 a fixture run is not excused by an apply the real register names" "exit=$code_lsf1 out=$out_lsf1"
case "$out_lsf1" in
  *"applied config into this Mac while these ran"*)
    check "#1470 and it does not credit the real clone with the change" "out=$out_lsf1" ;;
  *) check "#1470 and it does not credit the real clone with the change" ok ;;
esac
rm -f "$LS/suites"/test-realapply.sh
touch -t 202001010000 "$LS/realclone/.last-applied"

# Each of the Mac's stores, rewritten by somebody else while a fixture run goes on.
MAC_STORES="$RH/.claude-sync-clones
$RH/.zshrc
$RH/.claude-sync-watch.pid
$RH/.claude-sync-hold"
mk_mac_writers(){ # mk_mac_writers <what each writes> -> one writer suite per store above
  local f n=0
  while IFS= read -r f; do
    n=$((n + 1))
    mk_store_writer "macstore$n" "$f" "$1"
  done <<< "$MAC_STORES"
}
mk_mac_writers 'a store somebody else rewrote'
out_lsf2="$(ls_run_home "$LS/claude-home")"; code_lsf2=$?
while IFS= read -r f; do
  case "$out_lsf2" in
    *"$f"*) check "#1470 a fixture run does not judge $(basename "$f") as its own store" "exit=$code_lsf2 out=$out_lsf2" ;;
    *) check "#1470 a fixture run does not judge $(basename "$f") as its own store" ok ;;
  esac
done <<< "$MAC_STORES"
rm -f "$LS/suites"/test-macstore*.sh
printf '%s\n' "$LS/realclone" > "$RH/.claude-sync-clones"

# The control: the same two runs AS the planted home's own config read its register.
printf 'the real rules\n' > "$RH/.claude/CLAUDE.md"
mk_real_apply "$RH/.claude/CLAUDE.md"
out_lsf3="$(ls_run_home "$RH/.claude")"; code_lsf3=$?
case "$out_lsf3" in
  *"applied config into this Mac while these ran"*)
    [ "$code_lsf3" -eq 0 ] \
      && check "#1470 control: this user's own run is excused by the apply its register names" ok \
      || check "#1470 control: this user's own run is excused by the apply its register names" "exit=$code_lsf3 out=$out_lsf3" ;;
  *) check "#1470 control: this user's own run is excused by the apply its register names" "exit=$code_lsf3 out=$out_lsf3" ;;
esac
rm -f "$LS/suites"/test-realapply.sh
touch -t 202001010000 "$LS/realclone/.last-applied"

mk_mac_writers 'a store a suite rewrote'
out_lsf4="$(ls_run_home "$RH/.claude")"; code_lsf4=$?
while IFS= read -r f; do
  case "$out_lsf4" in
    *"SUITES CHANGED A LIVE STORE"*"$f"*)
      check "#1470 control: this user's own run still guards its real $(basename "$f")" ok ;;
    *) check "#1470 control: this user's own run still guards its real $(basename "$f")" "exit=$code_lsf4 out=$out_lsf4" ;;
  esac
done <<< "$MAC_STORES"
rm -f "$LS/suites"/test-macstore*.sh "$RH/.zshrc" "$RH/.claude-sync-watch.pid" "$RH/.claude-sync-hold"

# A RUN STARTED UNDER ANOTHER RUN LEAVES THE STORES THAT RUN BRACKETS TO IT (claude-config#1964).
#
# On 2026-10-30 two checks in this file failed once: the fixture runs inside them reported
# live-store-pollution for ~/.claude/settings.json. Measured afterwards, the change was the line
# "outputStyle": "Explanatory" appended at 18:41 ET, which claude-sync did not write then (a hand
# edit; the sync has shared it since #1962). The fixture run read the real clone register
# (nothing here points CLAUDE_HOME elsewhere), so no sync record could ever have explained it, and
# none was written in its window. Its suites were fixtures that cannot touch that file, so the only
# change its bracket could see was somebody else's, while the run it was started under bracketed the
# very same files over a window that contains it.
#
# So a nested run judges only the stores no enclosing run already brackets. Reproduced here as it
# happened: the planted Mac's own run, a suite in it starting a second run of the runner, and a
# writer OUTSIDE both rewriting settings.json the way Claude Code does (a key appended at the end,
# which changes the line before it) at a moment the inner run is certainly inside its window.
N64="$LS/n1964"
mkdir -p "$N64"
n64_layers(){ # n64_layers <inner suite body> [CLAUDE_HOME for the inner run] -> builds outer and inner
  rm -rf "$N64/outer" "$N64/inner" "$N64/inner.out" "$N64/inner.code"
  mkdir -p "$N64/outer" "$N64/inner"
  {
    printf '#!/usr/bin/env bash\n'
    printf '%s\n' "$1"
  } > "$N64/inner/test-inner.sh"
  chmod +x "$N64/inner/test-inner.sh"
  # The middle suite passes whatever the inner run says, so the outer run's verdict is about its
  # live stores alone. The inner run's own verdict is kept beside it to be read.
  {
    printf '#!/usr/bin/env bash\n'
    if [ -n "${2:-}" ]; then
      printf 'CLAUDE_HOME="%s" bash "%s" "%s" > "%s" 2>&1\n' "$2" "$RUNNER" "$N64/inner" "$N64/inner.out"
    else
      printf 'bash "%s" "%s" > "%s" 2>&1\n' "$RUNNER" "$N64/inner" "$N64/inner.out"
    fi
    printf 'printf "%%s\\n" "$?" > "%s"\n' "$N64/inner.code"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$N64/outer/test-middle.sh"
  chmod +x "$N64/outer/test-middle.sh"
}
n64_run(){ # n64_run -> the planted Mac's own run over the outer layer, with no run enclosing it
  env -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_WATCH_PID_FILE -u SYNC_HOLD_FILE \
    -u HOOK_TESTS_LIVE_BRACKETED -u HOOK_TESTS_LIVE_BRACKETED_RUN \
    HOME="$RH" CLAUDE_HOME="$RH/.claude" \
    CLAUDE_ISSUE_SPOOL_DIR="$LS/spool" HOOK_TESTS_ROOT="$LS" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 \
    bash "$RUNNER" "$N64/outer" 2>&1
}
HW_LIB="$DIR/lib/hang-wait.sh"
printf '{\n  "model": "opus"\n}\n' > "$RH/.claude/settings.json"
touch -t 202001010000 "$LS/realclone/.last-applied"
rm -f "$N64/go" "$N64/done"
n64_layers ". \"$HW_LIB\"
: > \"$N64/go\"
if hang_wait '[ -f \"$N64/done\" ]'; then printf 'SUITE-RESULT passed=1 failed=0\n'; else printf 'the outside writer never wrote\nSUITE-RESULT passed=0 failed=1\n'; exit 1; fi"
# The outside writer: a child of THIS file, so a descendant of neither run, and timed by the inner
# suite's signal rather than by a clock, so it lands inside the inner window however loaded the Mac.
(
  hang_wait '[ -f "$N64/go" ]' || exit 0
  printf '{\n  "model": "opus",\n  "outputStyle": "Explanatory"\n}\n' > "$RH/.claude/settings.json"
  : > "$N64/done"
) &
n64_writer=$!
out_n64a="$(n64_run)"; code_n64a=$?
kill "$n64_writer" 2>/dev/null; wait "$n64_writer" 2>/dev/null
inner_n64a="$(cat "$N64/inner.out" 2>/dev/null)"
code_inner_n64a="$(cat "$N64/inner.code" 2>/dev/null)"
# The positive control first: the write really landed while the inner run was going (L246).
[ -f "$N64/done" ] && grep -q outputStyle "$RH/.claude/settings.json" \
  && printf '%s\n' "$inner_n64a" | grep -E '^ +ok +test-inner\.sh' > /dev/null \
  && check "#1964 (control) the outside writer rewrote settings.json inside the inner run" ok \
  || check "#1964 (control) the outside writer rewrote settings.json inside the inner run" "outer=$out_n64a inner=$inner_n64a"
[ "$code_inner_n64a" = 0 ] \
  && check "#1964 a run started under another run is not failed by somebody else rewriting a store that run brackets" ok \
  || check "#1964 a run started under another run is not failed by somebody else rewriting a store that run brackets" "exit=$code_inner_n64a inner=$inner_n64a"
case "$inner_n64a" in
  *"live-store-pollution"*|*"SUITES CHANGED A LIVE STORE"*)
    check "#1964 and it does not call the change pollution" "inner=$inner_n64a" ;;
  *) check "#1964 and it does not call the change pollution" ok ;;
esac
case "$inner_n64a" in
  *"judged by the run this one was started under"*)
    check "#1964 and it says which run judges those stores instead" ok ;;
  *) check "#1964 and it says which run judges those stores instead" "inner=$inner_n64a" ;;
esac

# The half that must never loosen: a fixture suite inside the inner run that DOES write the real
# home is still caught, by the outer run, whose window contains every write its nested runs' suites
# make. Without this the deferral would be a hole rather than a handover (L2).
printf 'the real rules\n' > "$RH/.claude/CLAUDE.md"
n64_layers "printf 'a whole file a suite bound to the real path wrote\n' > \"$RH/.claude/CLAUDE.md\"
printf 'SUITE-RESULT passed=1 failed=0\n'"
out_n64b="$(n64_run)"; code_n64b=$?
[ "$code_n64b" -ne 0 ] \
  && check "#1964 a nested run's suite writing the real home still fails the run it was started under" ok \
  || check "#1964 a nested run's suite writing the real home still fails the run it was started under" "exit=$code_n64b out=$out_n64b"
case "$out_n64b" in
  *"SUITES CHANGED A LIVE STORE"*"$RH/.claude/CLAUDE.md"*)
    check "#1964 and that run names the store" ok ;;
  *) check "#1964 and that run names the store" "out=$out_n64b" ;;
esac

# A list this run is NOT nested under is no bracket at all: one left in a shell, or exported by an
# unrelated run, would otherwise switch the guard off for a run nobody encloses. Same polluting
# suite, run on its own with such a list in its environment.
printf 'the real rules\n' > "$RH/.claude/CLAUDE.md"
out_n64d="$(env -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_WATCH_PID_FILE -u SYNC_HOLD_FILE \
  HOOK_TESTS_LIVE_BRACKETED="$RH/.claude/CLAUDE.md" HOOK_TESTS_LIVE_BRACKETED_RUN="run-all-tests.1.1" \
  CLAUDE_SUITE_RUN_ID="some-other-run" \
  HOME="$RH" CLAUDE_HOME="$RH/.claude" \
  CLAUDE_ISSUE_SPOOL_DIR="$LS/spool" HOOK_TESTS_ROOT="$LS" HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=4 \
  bash "$RUNNER" "$N64/inner" 2>&1)"; code_n64d=$?
case "$out_n64d" in
  *"SUITES CHANGED A LIVE STORE"*"$RH/.claude/CLAUDE.md"*)
    [ "$code_n64d" -ne 0 ] \
      && check "#1964 a bracket list from a run this one is not nested in hands nothing over" ok \
      || check "#1964 a bracket list from a run this one is not nested in hands nothing over" "exit=$code_n64d out=$out_n64d" ;;
  *) check "#1964 a bracket list from a run this one is not nested in hands nothing over" "exit=$code_n64d out=$out_n64d" ;;
esac

# And a nested run whose stores are NOT the enclosing run's still judges its own: a different home
# is not bracketed by anybody else, so handing it over would leave it unwatched.
mkdir -p "$N64/cfg"
printf 'the fixture rules\n' > "$N64/cfg/CLAUDE.md"
n64_layers "printf 'a whole file a suite wrote\n' > \"$N64/cfg/CLAUDE.md\"
printf 'SUITE-RESULT passed=1 failed=0\n'" "$N64/cfg"
out_n64c="$(n64_run)"; code_n64c=$?
inner_n64c="$(cat "$N64/inner.out" 2>/dev/null)"
code_inner_n64c="$(cat "$N64/inner.code" 2>/dev/null)"
case "$inner_n64c" in
  *"SUITES CHANGED A LIVE STORE"*"$N64/cfg/CLAUDE.md"*)
    [ "$code_inner_n64c" != 0 ] \
      && check "#1964 a nested run against a home nobody else brackets still guards it" ok \
      || check "#1964 a nested run against a home nobody else brackets still guards it" "exit=$code_inner_n64c inner=$inner_n64c" ;;
  *) check "#1964 a nested run against a home nobody else brackets still guards it" "exit=$code_inner_n64c inner=$inner_n64c" ;;
esac
rm -rf "$N64"
printf 'the real rules\n' > "$RH/.claude/CLAUDE.md"
rm -f "$RH/.claude/settings.json"

# Lines ADDED to a rule file, with none removed, is what the other writers of these stores do:
# another Claude session recording a lesson inserts it into the section it belongs in, and that
# failed two green runs on 2026-09-02 with the message saying a suite had written it. A checksum
# cannot tell the two apart, so the SHAPE is read from a copy taken before the run.
rm -f "$LS/suites"/test-rulesagain.sh
printf 'the live rules\nand a second line\n' > "$LS/claude-home/CLAUDE.md"
touch -t 202001010000 "$LS/clone/.last-applied"
mk_store_appender lessonlike "$LS/claude-home/CLAUDE.md" 'a lesson another session recorded'
out_ls8="$(ls_run)"; code_ls8=$?
[ "$code_ls8" -eq 0 ] \
  && check "#277 a rule file that only gained lines does not fail the run" ok \
  || check "#277 a rule file that only gained lines does not fail the run" "exit=$code_ls8 out=$out_ls8"
case "$out_ls8" in
  *"none were removed or changed"*)
    check "#277 and it says what shape of change it saw" ok ;;
  *)
    check "#277 and it says what shape of change it saw" "out=$out_ls8" ;;
esac

# The control that keeps the teeth: a line REMOVED from the same file, with no apply behind it, is
# the destructive shape and still fails the run. Same fixture, one line taken out instead of added.
rm -f "$LS/suites"/test-lessonlike.sh
printf 'the live rules\nand a second line\n' > "$LS/claude-home/CLAUDE.md"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "the live rules\\n" > "%s"\n' "$LS/claude-home/CLAUDE.md"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
} > "$LS/suites/test-linetaker.sh"
chmod +x "$LS/suites/test-linetaker.sh"
out_ls9="$(ls_run)"; code_ls9=$?
[ "$code_ls9" -ne 0 ] \
  && check "#277 a rule file that LOST a line still fails the run" ok \
  || check "#277 a rule file that LOST a line still fails the run" "exit=$code_ls9 out=$out_ls9"

# A LESSONS FILE THE SYNC GENERATES is rewritten whole, never appended to, when a lesson is recorded
# (claude-config#1694). On 2026-10-24 a full run failed because LESSONS-CORE-_TOC.md changed in place
# with the same number of lines (a section's count went up by one) while another session recorded
# L1030: LESSONS.md and the section's index file only gained lines and were excused, the table of
# contents was not. Excused only beside LESSONS.md gaining lines in the same window, and only when
# the generated file kept at least as many lines; each half has a control below.
rm -f "$LS/suites"/test-linetaker.sh
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
lessons_seed(){
  printf 'L1. the first lesson\nL2. the second lesson\n' > "$LS/claude-home/LESSONS.md"
  printf '# table of contents\n- Honest failure: 109 lessons\n- Data safety: 45 lessons\n' > "$LS/claude-home/LESSONS-CORE-_TOC.md"
}
mk_lessons_suite(){ # mk_lessons_suite <name> <grow LESSONS.md: yes|no> <what the table of contents becomes>
  {
    printf '#!/usr/bin/env bash\n'
    [ "$2" = yes ] && printf 'printf "L1030. a lesson another session recorded\\n" >> "%s"\n' "$LS/claude-home/LESSONS.md"
    printf 'printf "%s" > "%s"\n' "$3" "$LS/claude-home/LESSONS-CORE-_TOC.md"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$LS/suites/test-$1.sh"
  chmod +x "$LS/suites/test-$1.sh"
}
lessons_seed
mk_lessons_suite tocregen yes '# table of contents\n- Honest failure: 110 lessons\n- Data safety: 45 lessons\n'
out_lt1="$(ls_run)"; code_lt1=$?
[ "$code_lt1" -eq 0 ] \
  && check "#1694 the table of contents rewritten beside LESSONS.md gaining a lesson does not fail the run" ok \
  || check "#1694 the table of contents rewritten beside LESSONS.md gaining a lesson does not fail the run" "exit=$code_lt1 out=$out_lt1"
case "$out_lt1" in
  *"LESSONS-CORE-_TOC.md: regenerated"*) check "#1694 and it says the file was regenerated beside the lesson" ok ;;
  *) check "#1694 and it says the file was regenerated beside the lesson" "out=$out_lt1" ;;
esac
# The same rewrite with no lesson recorded is a suite writing the store, and still fails.
rm -f "$LS/suites"/test-tocregen.sh; lessons_seed
mk_lessons_suite toconly no '# table of contents\n- Honest failure: 110 lessons\n- Data safety: 45 lessons\n'
out_lt2="$(ls_run)"; code_lt2=$?
case "$code_lt2:$out_lt2" in
  0:*) check "#1694 the table of contents rewritten with no lesson recorded still fails the run" "exit=0 out=$out_lt2" ;;
  *"SUITES CHANGED A LIVE STORE"*"LESSONS-CORE-_TOC.md"*) check "#1694 the table of contents rewritten with no lesson recorded still fails the run" ok ;;
  *) check "#1694 the table of contents rewritten with no lesson recorded still fails the run" "exit=$code_lt2 out=$out_lt2" ;;
esac
# A lesson recorded while a suite TRUNCATES the table of contents is not a regeneration.
rm -f "$LS/suites"/test-toconly.sh; lessons_seed
mk_lessons_suite toccut yes '# table of contents\n'
out_lt3="$(ls_run)"; code_lt3=$?
case "$code_lt3:$out_lt3" in
  0:*) check "#1694 a table of contents that lost lines still fails the run, lesson or not" "exit=0 out=$out_lt3" ;;
  *"SUITES CHANGED A LIVE STORE"*"LESSONS-CORE-_TOC.md"*) check "#1694 a table of contents that lost lines still fails the run, lesson or not" ok ;;
  *) check "#1694 a table of contents that lost lines still fails the run, lesson or not" "exit=$code_lt3 out=$out_lt3" ;;
esac
# And only a GENERATED lessons file is excused: CLAUDE.md rewritten beside the same lesson still fails.
rm -f "$LS/suites"/test-toccut.sh; lessons_seed
mk_lessons_suite tocsame yes '# table of contents\n- Honest failure: 109 lessons\n- Data safety: 45 lessons\n'
mk_store_writer rulesbeside "$LS/claude-home/CLAUDE.md" 'a rule file rewritten beside a lesson'
out_lt4="$(ls_run)"; code_lt4=$?
case "$code_lt4:$out_lt4" in
  0:*) check "#1694 a rule file that is not generated, rewritten beside a lesson, still fails the run" "exit=0 out=$out_lt4" ;;
  *"SUITES CHANGED A LIVE STORE"*"CLAUDE.md"*) check "#1694 a rule file that is not generated, rewritten beside a lesson, still fails the run" ok ;;
  *) check "#1694 a rule file that is not generated, rewritten beside a lesson, still fails the run" "exit=$code_lt4 out=$out_lt4" ;;
esac
rm -f "$LS/suites"/test-tocsame.sh "$LS/suites"/test-rulesbeside.sh "$LS/claude-home/LESSONS.md" "$LS/claude-home/LESSONS-CORE-_TOC.md"

# And the control: a run that touched none of them says nothing about any of them. Without this a
# guard that failed every run would pass every check above (L159).
rm -f "$LS/suites"/test-linetaker.sh "$LS/hold" "$LS/watch.pid"
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
mk_counting_suite "$LS/suites" storequiet 3
out_ls4="$(ls_run)"; code_ls4=$?
case "$out_ls4" in
  *"CHANGED A LIVE STORE"*)
    check "#216 a run that touched no live store says nothing about them" "out=$out_ls4" ;;
  *)
    [ "$code_ls4" -eq 0 ] \
      && check "#216 a run that touched no live store says nothing about them" ok \
      || check "#216 a run that touched no live store says nothing about them" "exit=$code_ls4 out=$out_ls4" ;;
esac

# The COPIES the bracket keeps of every live store are the run's own scratch, and they go with it
# however it ends (claude-config#1494). They were removed only inside the branch that reports a
# changed store, so every run that changed nothing, which is nearly every run, left its copies in
# TMPDIR: 2,971 directories of about 1.2MB each in this Mac's TMPDIR on 2026-10-22, and every sync
# suite's scratch sweep walked all of them. Counted in a TMPDIR of the fixture's own, both for a run
# that changed nothing and for one that did, so the check cannot pass on a TMPDIR something else
# keeps clean.
LSTMP="$TMPROOT/livestores-tmpdir"
rm -rf "$LSTMP"; mkdir -p "$LSTMP"
TMPDIR="$LSTMP" ls_run >/dev/null 2>&1
ls_left="$(find "$LSTMP" -mindepth 1 -maxdepth 1 | grep -c . || true)"
[ "${ls_left:-x}" = 0 ] \
  && check "#1494 a run that changed no live store leaves nothing in TMPDIR" ok \
  || check "#1494 a run that changed no live store leaves nothing in TMPDIR" "left: $(ls "$LSTMP" 2>/dev/null | tr '\n' ' ')"
mk_store_writer rules "$LS/claude-home/CLAUDE.md" 'a line no suite may add'
rm -rf "$LSTMP"; mkdir -p "$LSTMP"
TMPDIR="$LSTMP" ls_run >/dev/null 2>&1
ls_left2="$(find "$LSTMP" -mindepth 1 -maxdepth 1 | grep -c . || true)"
[ "${ls_left2:-x}" = 0 ] \
  && check "#1494 and neither does a run that did change one" ok \
  || check "#1494 and neither does a run that did change one" "left: $(ls "$LSTMP" 2>/dev/null | tr '\n' ' ')"
rm -f "$LS/suites"/test-rules.sh
printf 'the live rules\n' > "$LS/claude-home/CLAUDE.md"
rm -rf "$LSTMP"

# ---------------------------------------------------------------------------
# A failing suite's WHOLE diagnosis reaches the reader (claude-config#253).
#
# The runner printed the failing suite name and then the FAIL lines, but only the FIRST line of
# each. Every FAIL message in test-pipefail-shortcircuit.sh is multi line: the first line states the
# rule that was broken, and the lines under it name the files, the counts and the remedy. On the red
# run of b94b29a both messages ended mid sentence, on an open parenthesis, and diagnosing it meant
# checking out the failing commit in a worktree and running the suite by hand to read a message the
# runner had already been handed. That is L148: the reason exists, and the only surface carrying it
# dies with the run.
FD="$TMPROOT/faildetail"
mkdir -p "$FD"
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "FAIL: the baseline has been lowered as sites were converted (these are stale:"\n'
  printf 'echo "  payload/hooks/block-red-merge.sh: 1 recorded, 0 now"\n'
  printf 'echo "  Lower the recorded number, so what is left keeps meaning something."\n'
  printf 'echo "SUITE-RESULT passed=0 failed=1"\n'
  printf 'exit 1\n'
} > "$FD/test-detail.sh"
chmod +x "$FD/test-detail.sh"
out_fd="$(HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$FD" 2>&1)"
case "$out_fd" in
  *"1 recorded, 0 now"*)
    check "#253 a multi line FAIL carries the line naming the file and the count" ok ;;
  *)
    check "#253 a multi line FAIL carries the line naming the file and the count" "out=$out_fd" ;;
esac
case "$out_fd" in
  *"Lower the recorded number"*)
    check "#253 and it carries the remedy under it" ok ;;
  *)
    check "#253 and it carries the remedy under it" "out=$out_fd" ;;
esac
# The control: a line after the NEXT result line belongs to another check, not to the message, and
# carrying it would turn every failing suite's whole output into the detail block. A passed check
# (`ok`, `PASS`) and an agreed SUITE- line each end the message.
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "FAIL: the rule that was broken"\n'
  printf 'echo "  the indented reason"\n'
  printf 'echo "ok: a later check passed"\n'
  printf 'echo "an unrelated line at the margin"\n'
  printf 'echo "PASS: another check passed"\n'
  printf 'echo "a second unrelated line"\n'
  printf 'echo "SUITE-RESULT passed=2 failed=1"\n'
  printf 'echo "chatter after the score"\n'
  printf 'exit 1\n'
} > "$FD/test-detail.sh"
out_fd2="$(HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$FD" 2>&1)"
case "$out_fd2" in
  *"the indented reason"*) check "#253 the indented continuation is carried" ok ;;
  *) check "#253 the indented continuation is carried" "out=$out_fd2" ;;
esac
case "$out_fd2" in
  *"an unrelated line at the margin"*|*"a second unrelated line"*|*"chatter after the score"*)
    check "#253 #2928 and a line after the next result line is not swept in" "out=$out_fd2" ;;
  *)
    check "#253 #2928 and a line after the next result line is not swept in" ok ;;
esac

# ---------------------------------------------------------------------------
# EVERY line of a value of several lines a failing check prints (claude-config#2928).
#
# The #253 rule above carried only lines indented further than the FAIL, and most suites' own
# helpers print the value they are handed as is (about 270 of them, counted for #2928 on
# 2026-11-14): `echo "FAIL: $1 ($2)"`, `echo "  actual: $3"`.
# When that value has several lines at run time (a scan's output held in a variable, a hook's
# output), every line after the first sits at the margin, and the full run's report dropped it, so
# the report said a scan found something and never said what. #2916's scan of the source could not
# see these, since the extra lines exist only while the suite runs. So the runner keeps every line
# after a FAIL up to the next result line, and sits the ones that came at the margin under their
# FAIL. test-fail-margin.sh measures the same thing from its side.
fd_suite() { # fd_suite <the suite's body, read as is>
  { printf '#!/usr/bin/env bash\n'; printf '%s\n' "$1"; } > "$FD/test-detail.sh"
  chmod +x "$FD/test-detail.sh"
  HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$FD" 2>&1
}
out_mv="$(fd_suite '
check() { if [ "$2" = ok ]; then :; else echo "FAIL: $1 ($2)"; fi; }
found="$(printf "%s\n" "first.sh:1: one" "second.sh:2: two" "third.sh:3: three")"
check "the scan found nothing" "$found"
echo "SUITE-RESULT passed=0 failed=1"
exit 1')"
for want in "first.sh:1: one" "second.sh:2: two" "third.sh:3: three)"; do
  case "$out_mv" in
    *"$want"*) check "#2928 a value of several lines handed to a failing check reaches the report: $want" ok ;;
    *) check "#2928 a value of several lines handed to a failing check reaches the report: $want" "out=$out_mv" ;;
  esac
done
# Under its FAIL, not at the report's own margin for a failure's detail, so it reads as part of it.
fail_col="$(printf '%s\n' "$out_mv" | grep -E '^ *FAIL: the scan found nothing' | sed -n '1s/FAIL.*//p' | awk '{ print length($0) }')"
cont_col="$(printf '%s\n' "$out_mv" | grep -E 'second\.sh:2: two' | sed -n '1s/second.*//p' | awk '{ print length($0) }')"
[ -n "$fail_col" ] && [ -n "$cont_col" ] && [ "$cont_col" -gt "$fail_col" ] \
  && check "#2928 and the lines that came at the margin sit under their FAIL line" ok \
  || check "#2928 and the lines that came at the margin sit under their FAIL line" "fail at ${fail_col:-none}, continuation at ${cont_col:-none}"
# The other shape: the value on an indented line of its own, its first line indented and the rest
# at the margin, with a blank line inside it, which is part of the value and does not end it.
out_mv2="$(fd_suite '
echo "FAIL: the hook said the wrong thing"
echo "  expected: nothing"
echo "  actual: refused
the second line of what it said

the line after a blank one"
echo "SUITE-RESULT passed=0 failed=1"
exit 1')"
for want in "the second line of what it said" "the line after a blank one"; do
  case "$out_mv2" in
    *"$want"*) check "#2928 a value of several lines on an indented line of its own reaches the report: $want" ok ;;
    *) check "#2928 a value of several lines on an indented line of its own reaches the report: $want" "out=$out_mv2" ;;
  esac
done
# The suite's own `passed: <n>` total, which most suites print before their SUITE-RESULT line (273
# suites print one, counted on 2026-11-14), ends a message too: it is the score, not the finding.
out_tot="$(fd_suite '
echo "FAIL: the last check of the suite"
echo "passed: 3, failed: 1"
echo "SUITE-RESULT passed=3 failed=1"
exit 1')"
case "$out_tot" in
  *"passed: 3, failed: 1"*) check "#2928 a suite's own passed total is not carried as part of a message" "out=$out_tot" ;;
  *) check "#2928 a suite's own passed total is not carried as part of a message" ok ;;
esac
# And the cap on a failure's detail never hides a FAIL line behind another one's long message: the
# message is cut, every FAIL line is printed, and the cut is said.
out_cap="$(fd_suite '
echo "FAIL: the first rule, with a long list"
i=0; while [ $i -lt 80 ]; do echo "  finding number $i"; i=$((i + 1)); done
echo "FAIL: the second rule, said after it"
echo "  why the second rule failed"
echo "SUITE-RESULT passed=0 failed=2"
exit 1')"
case "$out_cap" in
  *"FAIL: the second rule, said after it"*)
    check "#2928 a FAIL line after a message longer than the cap is still printed" ok ;;
  *) check "#2928 a FAIL line after a message longer than the cap is still printed" "out=$out_cap" ;;
esac
case "$out_cap" in
  *"why the second rule failed"*)
    check "#2928 and so is the start of its own message" ok ;;
  *) check "#2928 and so is the start of its own message" "out=$out_cap" ;;
esac
case "$out_cap" in
  *"more line(s) of this message not shown"*) check "#2928 and the cut is said" ok ;;
  *) check "#2928 and the cut is said" "out=$out_cap" ;;
esac
case "$out_cap" in
  *"finding number 79"*) check "#2928 and what was cut is not printed as well" "out=$out_cap" ;;
  *) check "#2928 and what was cut is not printed as well" ok ;;
esac

# ---------------------------------------------------------------------------
# A suite that passes only on a second run is COUNTED as a flake (claude-config#245).
#
# Three suites failed three separate full runs on 2026-08-31 on three different assertions, and
# passed cleanly every time they were run on their own. A suite that fails at random teaches
# everyone to re-run rather than read, so a real regression there arrives looking exactly like the
# noise. L293 is the rule: a flake is a speed cost priced at a full re-run, and a RETRY HIDES THE
# PRICE, so count flakes on every run and put the count where a reviewer looks.
#
# So the re-run does not rescue the suite. It stays failed, and the run stays red; what the re-run
# buys is the word FLAKY next to it, which is the thing a reviewer needs and could not otherwise
# get without reproducing it by hand.
FL="$TMPROOT/flaky"
mkdir -p "$FL"
MARKER="$TMPROOT/flaky-marker"
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [ -e "%s" ]; then echo "SUITE-RESULT passed=1 failed=0"; exit 0; fi\n' "$MARKER"
  printf 'touch "%s"\n' "$MARKER"
  printf 'echo "FAIL: it failed the first time only"\n'
  printf 'echo "SUITE-RESULT passed=0 failed=1"\n'
  printf 'exit 1\n'
} > "$FL/test-flaky.sh"
chmod +x "$FL/test-flaky.sh"
rm -f "$MARKER"
out_fl="$(HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FL" 2>&1)"; code_fl=$?
case "$out_fl" in
  *FLAKY*) check "#245 a suite that passes on a second run is named FLAKY" ok ;;
  *) check "#245 a suite that passes on a second run is named FLAKY" "out=$out_fl" ;;
esac
[ "$code_fl" -ne 0 ]   && check "#245 and the run is still red, because a retry must not hide the price" ok   || check "#245 and the run is still red, because a retry must not hide the price" "exit=$code_fl"
named_in_report "#245 and the flake is named, not just counted" '^1 PASSED ON A SECOND RUN, .*: test-flaky\.sh$' test-flaky.sh "$out_fl"
# The first, failing run's whole output is kept, and its FAIL line names where (#1788, L297). It
# lived in the run's work folder, which is removed at the end, so a flake left nothing to read.
fl_kept="$(printf '%s\n' "$out_fl" | sed -n "s/.*first run's whole output kept in \(.*\.log\).*/\1/p")"
fl_kept="${fl_kept%%$'\n'*}"
case "$fl_kept" in
  "$HOOK_TESTS_FLAKY_OUTPUT"/*) check "#1788 a FLAKY suite's FAIL line names where its first run's output is kept" ok ;;
  *) check "#1788 a FLAKY suite's FAIL line names where its first run's output is kept" "named '$fl_kept'; out=$out_fl" ;;
esac
{ [ -n "$fl_kept" ] && [ -f "$fl_kept" ] && grep -q 'it failed the first time only' "$fl_kept"; } \
  && check "#1788 and that file holds the first run's output, after the run's work folder is gone" ok \
  || check "#1788 and that file holds the first run's output, after the run's work folder is gone" "file '$fl_kept': $(cat "$fl_kept" 2>&1)"
# A run whose suite passes keeps nothing, not even the folder.
FLP="$TMPROOT/flaky-pass"; mkdir -p "$FLP"
mk_suite "$FLP" fine 0
FLP_KEPT="$TMPROOT/flaky-pass-kept"
HOOK_TESTS_FLAKY_OUTPUT="$FLP_KEPT" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FLP" >/dev/null 2>&1
[ ! -e "$FLP_KEPT" ] && check "#1788 a passing run keeps no output" ok \
  || check "#1788 a passing run keeps no output" "$(ls -R "$FLP_KEPT" 2>&1)"
# The runner keeps that output by age per suite, never the newest 20 overall (#2895, L202). The
# newest 20 was about ten days of flakes, so the one log #1919 named was deleted before anyone read
# it. A folder past 20, one suite flaking over and over and another flaking once long ago: the rare
# suite's log survives as its suite's newest, and the busy suite's oldest copies go.
FLR_KEPT="$TMPROOT/flaky-retention"; mkdir -p "$FLR_KEPT"
for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31; do
  printf 'busy\n' > "$FLR_KEPT/202001${i}T000000Z-test-busy.sh.Bz${i}xx.log"
done
printf 'rare\n' > "$FLR_KEPT/20191201T000000Z-test-rare.sh.Rare01.log"
rm -f "$MARKER"
HOOK_TESTS_FLAKY_OUTPUT="$FLR_KEPT" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FL" >/dev/null 2>&1
[ -f "$FLR_KEPT/20191201T000000Z-test-rare.sh.Rare01.log" ] \
  && check "#2895 a FLAKY suite's kept output stays while it is its suite's newest, past 20 files" ok \
  || check "#2895 a FLAKY suite's kept output stays while it is its suite's newest, past 20 files" "$(ls "$FLR_KEPT" 2>&1)"
{ [ ! -e "$FLR_KEPT/20200110T000000Z-test-busy.sh.Bz10xx.log" ] && [ -f "$FLR_KEPT/20200131T000000Z-test-busy.sh.Bz31xx.log" ] \
  && [ "$(find "$FLR_KEPT" -name '*-test-flaky.sh.*.log' | wc -l | tr -d ' ')" = 1 ]; } \
  && check "#2895 and a busy suite's oldest copies go, its newest and this run's stay" ok \
  || check "#2895 and a busy suite's oldest copies go, its newest and this run's stay" "$(ls "$FLR_KEPT" 2>&1)"

# A suite's flake recheck starts it exactly as its first run did (claude-config#5102). The recheck
# was started by code of its own and had drifted twice: it ran without the gh call recording the
# first run had, so a failure the recording caused read FLAKY, and without HOOK_TESTS_SLOTS, so the
# suite read a share of 1. Here a suite that names gh, so it is recorded, writes everything the
# runner hands it on each run and fails the first time; any difference between the two runs that is
# not one of the recheck's named overrides fails. The root carries a stand-in for the gh call check,
# so the recording is armed wherever this file runs from, and the stand-in names the records it read.
RSS="$TMPROOT/recheck-same-start"
mkdir -p "$RSS/suites" "$RSS/root/tools" "$RSS/seen"
printf 'import sys\nprint("gh call check stand-in read: " + " ".join(sys.argv[2:]))\n' > "$RSS/root/tools/gh-call-check.py"
sed "s#@SEEN@#$RSS/seen#g" > "$RSS/suites/test-env-both-runs.sh" <<'SH'
#!/usr/bin/env bash
# Its text names gh, so the runner records it.
n=1; [ -e "@SEEN@/env.1" ] && n=2
{
  declare -px
  printf 'cwd %s\n' "$(pwd -P)"
  printf 'umask %s\n' "$(umask)"
  printf 'ulimit-n %s\n' "$(ulimit -n)"
  printf 'fds %s\n' "$(echo /dev/fd/*)"
  printf 'traps %s\n' "$(trap -p | tr '\n' ' ')"
  if IFS= read -r -t 1 _line; then echo 'stdin gave a line'; else echo "stdin read exited $?"; fi
} > "@SEEN@/env.$n"
if [ "$n" = 1 ]; then echo "FAIL: it fails on its first run only"; echo "SUITE-RESULT passed=0 failed=1"; exit 1; fi
echo "SUITE-RESULT passed=1 failed=0"
SH
# And one that fails only while its gh calls are recorded, as #5095's did: a recheck run unrecorded
# passed it and called it FLAKY, which sent #4499 back to be run again twice.
cat > "$RSS/suites/test-fails-recorded.sh" <<'SH'
#!/usr/bin/env bash
# Its text names gh, so the runner records it.
case "${BASH_ENV:-}" in
  */gh-call-record.sh) echo "FAIL: it fails while its gh calls are recorded"; echo "SUITE-RESULT passed=0 failed=1"; exit 1 ;;
esac
echo "SUITE-RESULT passed=1 failed=0"
SH
out_rss="$(env -u BASH_ENV -u GH_CALL_RECORD -u GH_CALL_RECORD_ROOT HOOK_TESTS_ROOT="$RSS/root" HOOK_TESTS_TIMINGS= \
  HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$RSS/suites" 2>&1)"
# What each run saw, by name: a variable by its name, any other line by its first word. A value
# running over several lines adds lines with no name of their own, which fail as unnamed.
rss_names(){ sed -E 's/^declare -x ([A-Za-z_][A-Za-z0-9_]*).*/\1/; s/^([^ ]*).*/\1/' | sort -u; }
rss_var(){ sed -n -E "s/^declare -x $1=\"(.*)\"\$/\\1/p" "$2"; }
if [ -f "$RSS/seen/env.1" ] && [ -f "$RSS/seen/env.2" ]; then
  # The recheck's named overrides (run-all-tests.sh, suite_start), and nothing else, may differ.
  rss_unnamed="$(diff "$RSS/seen/env.1" "$RSS/seen/env.2" | sed -n 's/^[<>] //p' | rss_names \
    | grep -v -x -E 'HOOK_TESTS_FLAKE_RECHECK|SUITE_LOCK_WAIT|GH_CALL_RECORD|SUITE_WALL_RECORD')"
  [ -z "$rss_unnamed" ] \
    && check "#5102 a suite's recheck sees what its first run saw, but for the recheck's named overrides" ok \
    || check "#5102 a suite's recheck sees what its first run saw, but for the recheck's named overrides" \
      "differs in: $(printf '%s ' $rss_unnamed); first run and recheck: $(diff "$RSS/seen/env.1" "$RSS/seen/env.2")"
  { [ "$(rss_var HOOK_TESTS_FLAKE_RECHECK "$RSS/seen/env.2")" = 0 ] && [ "$(rss_var SUITE_LOCK_WAIT "$RSS/seen/env.2")" = 0 ]; } \
    && check "#5102 and the recheck runs with no recheck of its own and no wait for a lock" ok \
    || check "#5102 and the recheck runs with no recheck of its own and no wait for a lock" "recheck saw: $(cat "$RSS/seen/env.2")"
  rss_rec1="$(rss_var GH_CALL_RECORD "$RSS/seen/env.1")"; rss_rec2="$(rss_var GH_CALL_RECORD "$RSS/seen/env.2")"
  { [ -n "$rss_rec1" ] && [ -n "$rss_rec2" ] && [ "$rss_rec1" != "$rss_rec2" ]; } \
    && check "#5102 and both runs are recorded, the recheck to a record of its own" ok \
    || check "#5102 and both runs are recorded, the recheck to a record of its own" "first '$rss_rec1', recheck '$rss_rec2'"
  rss_read="$(printf '%s\n' "$out_rss" | sed -n 's/^gh call check stand-in read: //p')"
  if [ -z "$rss_rec1" ] || [ -z "$rss_rec2" ]; then
    check "#5102 and the gh call check counts a rechecked suite's calls once, from its first run" "a run was not recorded, so what the check read says nothing"
  else
    case "$rss_read" in
      *"$rss_rec2"*) check "#5102 and the gh call check counts a rechecked suite's calls once, from its first run" "it read the recheck's record too: $rss_read" ;;
      *"$rss_rec1"*) check "#5102 and the gh call check counts a rechecked suite's calls once, from its first run" ok ;;
      *) check "#5102 and the gh call check counts a rechecked suite's calls once, from its first run" "it read: '$rss_read'; out=$out_rss" ;;
    esac
  fi
else
  check "#5102 a suite's recheck sees what its first run saw, but for the recheck's named overrides" \
    "the suite did not write both runs: $(ls "$RSS/seen" 2>&1); out=$out_rss"
fi
rss_fail="$(printf '%s\n' "$out_rss" | grep -E '^  FAIL  test-fails-recorded\.sh ')"
case "$rss_fail" in
  '') check "#5102 a suite that fails only while recorded reads FAIL, not FLAKY" "no FAIL line; out=$out_rss" ;;
  *FLAKY*) check "#5102 a suite that fails only while recorded reads FAIL, not FLAKY" "$rss_fail" ;;
  *) check "#5102 a suite that fails only while recorded reads FAIL, not FLAKY" ok ;;
esac
case "$rss_fail" in
  *"gh calls recorded"*) check "#5102 and its FAIL line says its runs were recorded" ok ;;
  *) check "#5102 and its FAIL line says its runs were recorded" "line: '$rss_fail'" ;;
esac

# A recheck that HANGS is a third outcome, and it has its own words (L11). A suite that fails and
# then hangs on the second run is not a flake and is not a clean failure, and without a deadline it
# would hold the whole run open on a suite that had already misbehaved once (L110).
#
# Driven through an allowance of two seconds and a short poll rather than the default minute, so
# this costs about two seconds (L524). The allowance is seconds on the clock since #1901, so it is
# the number to shorten; the poll only sets how often the recheck is looked at.
HG="$TMPROOT/hangs"
mkdir -p "$HG"
HG_MARKER="$TMPROOT/hang-marker"
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [ -e "%s" ]; then\n' "$HG_MARKER"
  hang_while_owner "$$"
  printf 'fi\n'
  printf 'touch "%s"\n' "$HG_MARKER"
  printf 'echo "FAIL: it failed, and it will hang if run again"\n'
  printf 'echo "SUITE-RESULT passed=0 failed=1"\n'
  printf 'exit 1\n'
} > "$HG/test-hangs.sh"
chmod +x "$HG/test-hangs.sh"
rm -f "$HG_MARKER"
out_hg="$(HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_FLAKE_RECHECK_MAX=2 \
  HOOK_TESTS_FLAKE_RECHECK_POLL=0.05 bash "$RUNNER" "$HG" 2>&1)"; code_hg=$?
case "$out_hg" in
  *"recheck timed out"*) check "#245 a recheck that hangs is named as timed out" ok ;;
  *) check "#245 a recheck that hangs is named as timed out" "out=$out_hg" ;;
esac
case "$out_hg" in
  *FLAKY*) check "#245 and a hung recheck is not counted as a flake" "out=$out_hg" ;;
  *) check "#245 and a hung recheck is not counted as a flake" ok ;;
esac
[ "$code_hg" -ne 0 ] \
  && check "#245 and the run is still red after a hung recheck" ok \
  || check "#245 and the run is still red after a hung recheck" "exit=$code_hg"
rm -f "$HG_MARKER"

# The same hang, with the runner's kill -0 of the recheck refused (claude-config#4163). kill -0 exits
# 1 for a process the shell may not signal, under a sandbox that refuses signals, as for one that has
# gone, and the runner read the refusal as the recheck finished and waited on it with no deadline.
# The recheck names its own process; the stand in refuses kill -0 of it while it lives, in bash's
# words, and passes the rest to the real kill. The hang ends by itself after about eight seconds, so
# the old reading costs that once rather than holding this suite.
HGR="$TMPROOT/hangs-refused"
mkdir -p "$HGR"
HGR_MARKER="$TMPROOT/hang-refused-marker"
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [ -e %q ]; then\n' "$HGR_MARKER"
  printf '  echo "$PPID" > %q\n' "$HGR/refused.pid"
  printf '  SUITE_HANG_SECONDS=8 . %q\n' "$DIR/lib/hang-wait.sh"
  printf "  hang_wait '! kill -0 %s 2>/dev/null' 0.2\n" "$$"
  printf 'fi\n'
  printf 'touch %q\n' "$HGR_MARKER"
  printf 'echo "FAIL: it failed, and it will hang if run again"\n'
  printf 'echo "SUITE-RESULT passed=0 failed=1"\n'
  printf 'exit 1\n'
} > "$HGR/test-hangsrefused.sh"
chmod +x "$HGR/test-hangsrefused.sh"
rm -f "$HGR_MARKER"
out_hgr="$(kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && [ "$2" = "$(cat "$HGR/refused.pid" 2>/dev/null)" ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }
  export -f kill; export HGR; HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_FLAKE_RECHECK_MAX=2 \
  HOOK_TESTS_FLAKE_RECHECK_POLL=0.05 bash "$RUNNER" "$HGR" 2>&1)"; code_hgr=$?
case "$out_hgr" in
  *"recheck timed out"*) check "#4163 a hung recheck the runner may not signal-test is still cut off at its allowance" ok ;;
  *) check "#4163 a hung recheck the runner may not signal-test is still cut off at its allowance" "out=$out_hgr" ;;
esac
[ "$code_hgr" -ne 0 ] \
  && check "#4163 and the run is still red" ok \
  || check "#4163 and the run is still red" "exit=$code_hgr"
rm -f "$HGR_MARKER"

# The control: a suite that fails BOTH times is a failure, not a flake. Without this the word
# FLAKY would attach to every red suite and stop meaning anything (L159).
mk_suite "$FL" solid 1
rm -f "$MARKER" "$FL/test-flaky.sh"
out_fl2="$(HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FL" 2>&1)"; code_fl2=$?
case "$out_fl2" in
  *FLAKY*) check "#245 a suite that fails twice is not called a flake" "out=$out_fl2" ;;
  *) [ "$code_fl2" -ne 0 ]        && check "#245 a suite that fails twice is not called a flake" ok        || check "#245 a suite that fails twice is not called a flake" "exit=$code_fl2" ;;
esac

# Under GitHub Actions a red run names its failed suites in one annotation on the job, FLAKY where
# the recheck passed, which the merge helper reads instead of the log (claude-config#4777). Outside
# Actions it prints none, and a green run prints none either.
FN="$TMPROOT/failed-note"; FN_MARK="$TMPROOT/failed-note-marker"
mk_suite "$FN" solid 1
mk_suite "$FN" fine 0
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [ -e "%s" ]; then echo "SUITE-RESULT passed=1 failed=0"; exit 0; fi\n' "$FN_MARK"
  printf 'touch "%s"\n' "$FN_MARK"
  printf 'echo "FAIL: it failed the first time only"\n'
  printf 'echo "SUITE-RESULT passed=0 failed=1"\n'
  printf 'exit 1\n'
} > "$FN/test-flaky.sh"
chmod +x "$FN/test-flaky.sh"
rm -f "$FN_MARK"
out_fn="$(GITHUB_ACTIONS=true HOOK_TESTS_DEADLINE="$(( $(date +%s) + 3600 ))" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FN" 2>&1)"; code_fn=$?
fn_note="$(printf '%s\n' "$out_fn" | grep '^::error title=Suites failed::' || true)"
check_eq_fn(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected '$2', got '$3'; out=$out_fn"; fi; }
check_eq_fn "#4777 a red run under Actions prints one note naming its failed suites" 1 "$(printf '%s' "$fn_note" | grep -c . || true)"
check_eq_fn "#4777 one suite a line, FLAKY where the recheck passed, and never a suite that passed" \
  "$(printf 'test-flaky.sh FLAKY\ntest-solid.sh')" "$(printf '%s' "${fn_note#*::error title=Suites failed::}" | sed 's/%0A/\n/g' | tail -n +2 | sort)"
[ "$code_fn" -ne 0 ] && check "#4777 and the run is still red" ok || check "#4777 and the run is still red" "exit=$code_fn"
rm -f "$FN_MARK"
out_fn2="$(env -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FN" 2>&1)"
case "$out_fn2" in
  *"::error title=Suites failed"*) check "#4777 outside Actions the run prints no note" "out=$out_fn2" ;;
  *) check "#4777 outside Actions the run prints no note" ok ;;
esac
rm -f "$FN/test-solid.sh" "$FN/test-flaky.sh"
out_fn3="$(GITHUB_ACTIONS=true HOOK_TESTS_DEADLINE="$(( $(date +%s) + 3600 ))" HOOK_TESTS_TIMINGS= bash "$RUNNER" "$FN" 2>&1)"
case "$out_fn3" in
  *"::error title=Suites failed"*) check "#4777 a green run under Actions prints no note" "out=$out_fn3" ;;
  *) check "#4777 a green run under Actions prints no note" ok ;;
esac

# ---------------------------------------------------------------------------
# A SUITE THAT HANGS IN CI IS NAMED BEFORE THE JOB'S TIME LIMIT CANCELS IT (claude-config#1901).
#
# A suite stopped at its own wall clock (1200s) was named only in the report, which waits for every
# suite to finish and then runs the failed one again with a deadline of three times what it took,
# about 3600s. The CI job is cancelled at its timeout-minutes, so on 2026-10-29 both cancelled runs
# of #1889 (40810536330, 40820063314) ended inside that recheck with no FAIL line at all, and the
# hanging suite was found by reading the report's alphabetical order.
#
# Two halves. The suite is named the moment it is stopped, while the others are still running. And
# a recheck is held to end before the run's deadline, which under GitHub Actions the runner reads
# from the workflow file and job it is running in, never from a number copied here. Every wait
# below is on a condition or a deadline the case sets, never real minutes (L290, L524).
# ---------------------------------------------------------------------------
NM="$TMPROOT/dir-named-at-stop"; mkdir -p "$NM"
NM_LOG="$TMPROOT/named-at-stop.log"
NM_LOW="$TMPROOT/loadavg-named-low"; printf '#!/bin/sh\necho 2.5\n' > "$NM_LOW"; chmod +x "$NM_LOW"
# A real suite armed with the real helper and put past its deadline through the helper's clock
# seam, so the line the runner recognises is the helper's own wording, not a copy of it (L3).
{
  printf '#!/usr/bin/env bash\n'
  printf '. "%s"\n' "$DIR/lib/suite-deadline.sh"
  printf 'suite_deadline_arm 60 || exit $?\n'
  printf 'out="$(sleep 30)"\n'
  printf 'printf %s\\\\n "%s passed=1 failed=0"\n' "'%s'" "$MARK"
} > "$NM/test-stopped.sh"
# Running beside it, and it passes only if the runner named the stopped suite while it was still
# running: it watches the runner's own log for the line, for at most about thirty seconds.
{
  printf '#!/usr/bin/env bash\n'
  printf 'i=0\n'
  printf 'while [ "$i" -lt 600 ]; do\n'
  printf '  if grep -E "^run-all-tests: .*test-stopped\\.sh ran past its own wall clock of 60s" "%s" > /dev/null 2>&1; then\n' "$NM_LOG"
  printf '    printf %s\\\\n "%s passed=1 failed=0"; exit 0\n' "'%s'" "$MARK"
  printf '  fi\n'
  printf '  sleep 0.05; i=$((i + 1))\n'
  printf 'done\n'
  printf 'echo "FAIL: the stopped suite was not named while this one was still running"\n'
  printf 'printf %s\\\\n "%s passed=0 failed=1"\n' "'%s'" "$MARK"
  printf 'exit 1\n'
} > "$NM/test-watcher.sh"
chmod +x "$NM/test-stopped.sh" "$NM/test-watcher.sh"
env -u CI -u HOOK_TESTS_DEADLINE -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_JOBS=2 HOOK_TESTS_FLAKE_RECHECK=0 \
  LOAD_AVERAGE_CMD="$NM_LOW" LOAD_AVERAGE_CORES=12 SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05 \
  bash "$RUNNER" "$NM" > "$NM_LOG" 2>&1; code_nm=$?
out_nm="$(cat "$NM_LOG" 2>/dev/null)"
printf '%s\n' "$out_nm" | grep -E '^ +ok +test-watcher\.sh' > /dev/null \
  && check "#1901 a suite stopped at its wall clock is named while the others are still running" ok \
  || check "#1901 a suite stopped at its wall clock is named while the others are still running" "exit=$code_nm out=$out_nm"
nm_named="$(printf '%s\n' "$out_nm" | grep -n -E '^run-all-tests: .*test-stopped\.sh ran past its own wall clock' | sed -n '1s/:.*//p')"
nm_fail="$(printf '%s\n' "$out_nm" | grep -n -E '^ +FAIL +test-stopped\.sh' | sed -n '1s/:.*//p')"
{ [ -n "$nm_named" ] && [ -n "$nm_fail" ] && [ "$nm_named" -lt "$nm_fail" ]; } \
  && check "#1901 and that line comes before the report, which still fails the suite" ok \
  || check "#1901 and that line comes before the report, which still fails the suite" "named at line '${nm_named}', FAIL at line '${nm_fail}': $out_nm"
printf '%s\n' "$out_nm" | grep -E '^run-all-tests: .*test-watcher\.sh ran past' > /dev/null \
  && check "#1901 and a suite that was not stopped is not named so" "out=$out_nm" \
  || check "#1901 and a suite that was not stopped is not named so" ok

# A recheck the deadline leaves no room for is not started at all, and the FAIL line says why.
mk_counted_failing_suite() { # mk_counted_failing_suite <dir> <name>: fails every time, counting its runs
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo ran >> "%s"\n' "$1/$2.runs"
    printf 'echo "FAIL: it failed"\n'
    printf 'printf %s\\\\n "%s passed=0 failed=1"\n' "'%s'" "$MARK"
    printf 'exit 1\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
DLP="$TMPROOT/dir-deadline-past"
mk_counted_failing_suite "$DLP" late
out_dlp="$(env -u CI -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 \
  HOOK_TESTS_DEADLINE=$(( $(date +%s) - 5 )) bash "$RUNNER" "$DLP" 2>&1)"; code_dlp=$?
[ "$(grep -c . "$DLP/late.runs" 2>/dev/null)" = 1 ] \
  && check "#1901 a failed suite is not rechecked once the run's deadline leaves no time for it" ok \
  || check "#1901 a failed suite is not rechecked once the run's deadline leaves no time for it" "runs=$(grep -c . "$DLP/late.runs" 2>/dev/null) out=$out_dlp"
{ [ "$code_dlp" -ne 0 ] && printf '%s\n' "$out_dlp" | grep -E '^ +FAIL +test-late\.sh.*not rechecked.*HOOK_TESTS_DEADLINE' > /dev/null; } \
  && check "#1901 and its FAIL line says it was not rechecked, naming the deadline" ok \
  || check "#1901 and its FAIL line says it was not rechecked, naming the deadline" "exit=$code_dlp out=$out_dlp"
case "$(printf '%s\n' "$out_dlp" | grep -E '^ +FAIL +test-late\.sh')" in
  *FLAKY*|*"recheck timed out"*) check "#1901 and it is neither a flake nor a recheck that hung" "out=$out_dlp" ;;
  *) check "#1901 and it is neither a flake nor a recheck that hung" ok ;;
esac
# A non-numeric deadline is refused rather than guessed at (L50).
out_dlb="$(env -u CI -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_DEADLINE=soon bash "$RUNNER" "$DLP" 2>&1)"; code_dlb=$?
{ [ "$code_dlb" -ne 0 ] && printf '%s\n' "$out_dlb" | grep -F "HOOK_TESTS_DEADLINE='soon'" > /dev/null; } \
  && check "#1901 a deadline that is not an epoch second is refused" ok \
  || check "#1901 a deadline that is not an epoch second is refused" "exit=$code_dlb out=$out_dlb"

# The recheck's allowance is SECONDS on the clock, the unit its FAIL line prints (#1901). It was a
# count of polls, so HOOK_TESTS_FLAKE_RECHECK_MAX=4 with a poll of 0.05 gave up after a fifth of a
# second and said "recheck timed out after 4s" (seen on this case's red run, 2026-10-29), and on a
# loaded machine every poll ran longer than
# its sleep, so the real allowance drifted the other way. The hanging recheck records the clock
# every 0.2 seconds, so how long it was really let run is read from what it saw, not from the runner.
DLU="$TMPROOT/dir-recheck-seconds"; mkdir -p "$DLU"
DLU_MARKER="$TMPROOT/recheck-seconds-marker"
DLU_TICKS="$TMPROOT/recheck-seconds-ticks"
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [ -e "%s" ]; then\n' "$DLU_MARKER"
  printf '  while kill -0 %s 2>/dev/null; do date +%%s >> "%s"; sleep 0.2; done\n' "$$" "$DLU_TICKS"
  printf 'fi\n'
  printf 'touch "%s"\n' "$DLU_MARKER"
  printf 'echo "FAIL: it failed, and it will hang if run again"\n'
  printf 'printf %s\\\\n "%s passed=0 failed=1"\n' "'%s'" "$MARK"
  printf 'exit 1\n'
} > "$DLU/test-slowrecheck.sh"
chmod +x "$DLU/test-slowrecheck.sh"
rm -f "$DLU_MARKER" "$DLU_TICKS"
out_dlu="$(env -u CI -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_FLAKE_RECHECK_MAX=4 \
  HOOK_TESTS_FLAKE_RECHECK_POLL=0.05 bash "$RUNNER" "$DLU" 2>&1)"
dlu_first="$(sed -n '1p' "$DLU_TICKS" 2>/dev/null)"; dlu_last="$(sed -n '$p' "$DLU_TICKS" 2>/dev/null)"
dlu_span=$(( ${dlu_last:-0} - ${dlu_first:-0} ))
[ "$dlu_span" -ge 2 ] \
  && check "#1901 a recheck allowed 4 seconds really runs for seconds, not 4 polls" ok \
  || check "#1901 a recheck allowed 4 seconds really runs for seconds, not 4 polls" "it ran for about ${dlu_span}s by its own clock; out=$out_dlu"
dlu_said="$(printf '%s\n' "$out_dlu" | sed -n 's/.*recheck timed out after \([0-9][0-9]*\)s.*/\1/p' | sed -n 1p)"
{ [ -n "$dlu_said" ] && [ "$dlu_said" -ge 3 ] && [ "$dlu_said" -le $(( dlu_span + 2 )) ]; } \
  && check "#1901 and the seconds its FAIL line names are the seconds it was let run" ok \
  || check "#1901 and the seconds its FAIL line names are the seconds it was let run" "said '${dlu_said}', ran about ${dlu_span}s; out=$out_dlu"
rm -f "$DLU_MARKER"
# Seconds are whole: a fraction that used to be read as a count of polls is refused, not guessed at (L50).
out_dlx="$(env -u CI -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK_MAX=0.5 bash "$RUNNER" "$DLU" 2>&1)"; code_dlx=$?
{ [ "$code_dlx" -ne 0 ] && printf '%s\n' "$out_dlx" | grep -F "HOOK_TESTS_FLAKE_RECHECK_MAX='0.5'" > /dev/null; } \
  && check "#1901 a recheck allowance that is not whole seconds is refused" ok \
  || check "#1901 a recheck allowance that is not whole seconds is refused" "exit=$code_dlx out=$out_dlx"

# A recheck that HANGS is stopped at the deadline, well before its own measured allowance, and says
# which of the two stopped it (L11). The allowance here is set far past the deadline, which is two
# seconds away with no reserve, so a run that went on past a few seconds was not held to the
# deadline, and one that says it timed out ran out the wrong limit.
# The two seconds are SET, on the runner's clock (HOOK_TESTS_NOW), never counted from a real
# deadline taken before the runner starts (#1937). Counted that way, the runner's own start and the
# suite's first run came out of those two seconds, so on a busy Mac the recheck was never started
# and the FAIL line said "not rechecked": at a load average of 87 to 102 on 2026-10-29, and 8 times
# in 8 under tools/load-window.sh (96 busy workers, load 58 to 251) on 2026-10-30. The deadline is
# an epoch second long past by the real clock, so a runner that ignored the clock it was given
# would not recheck at all, and this case would fail.
DLH="$TMPROOT/dir-deadline-hang"; mkdir -p "$DLH"
DLH_MARKER="$TMPROOT/deadline-hang-marker"
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [ -e "%s" ]; then\n' "$DLH_MARKER"
  hang_while_owner "$$"
  printf 'fi\n'
  printf 'touch "%s"\n' "$DLH_MARKER"
  printf 'echo "FAIL: it failed, and it will hang if run again"\n'
  printf 'printf %s\\\\n "%s passed=0 failed=1"\n' "'%s'" "$MARK"
  printf 'exit 1\n'
} > "$DLH/test-hangsagain.sh"
chmod +x "$DLH/test-hangsagain.sh"
rm -f "$DLH_MARKER"
out_dlh="$(env -u CI -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_FLAKE_RECHECK_MAX=200 \
  HOOK_TESTS_FLAKE_RECHECK_POLL=0.05 HOOK_TESTS_DEADLINE_RESERVE=0 HOOK_TESTS_NOW=1000000 HOOK_TESTS_DEADLINE=1000002 \
  bash "$RUNNER" "$DLH" 2>&1)"; code_dlh=$?
{ [ "$code_dlh" -ne 0 ] && printf '%s\n' "$out_dlh" | grep -E '^ +FAIL +test-hangsagain\.sh.*recheck stopped after [0-9]+s.*HOOK_TESTS_DEADLINE' > /dev/null; } \
  && check "#1901 a recheck that hangs is stopped at the run's deadline, and says so" ok \
  || check "#1901 a recheck that hangs is stopped at the run's deadline, and says so" "exit=$code_dlh out=$out_dlh"
case "$(printf '%s\n' "$out_dlh" | grep -E '^ +FAIL +test-hangsagain\.sh')" in
  *"recheck timed out"*|*FLAKY*) check "#1901 and not as a recheck that ran out its own allowance" "out=$out_dlh" ;;
  *) check "#1901 and not as a recheck that ran out its own allowance" ok ;;
esac
rm -f "$DLH_MARKER"
# A clock that is not an epoch second is refused rather than guessed at (L50), because it decides
# whether a failed suite is run again at all, exactly as the deadline it is read against does.
out_dln="$(env -u CI -u GITHUB_ACTIONS HOOK_TESTS_TIMINGS= HOOK_TESTS_NOW=later bash "$RUNNER" "$DLP" 2>&1)"; code_dln=$?
{ [ "$code_dln" -ne 0 ] && printf '%s\n' "$out_dln" | grep -F "HOOK_TESTS_NOW='later'" > /dev/null; } \
  && check "#1937 a clock that is not an epoch second is refused" ok \
  || check "#1937 a clock that is not an epoch second is refused" "exit=$code_dln out=$out_dln"

# Under GitHub Actions the deadline is READ from the workflow file and job the run is in, counted
# from the start the job's first step recorded. Two jobs with different limits, so a number copied
# into the runner would answer the same for both and fail one of these (L1).
WS="$TMPROOT/ci-workspace"; mkdir -p "$WS/.github/workflows"
printf 'name: fixture\non: [push]\njobs:\n  quick:\n    runs-on: ubuntu-26.04\n    timeout-minutes: 90\n    steps:\n      - run: true\n  suite:\n    runs-on: ubuntu-26.04\n    timeout-minutes: 40\n    steps:\n      - run: true\n' \
  > "$WS/.github/workflows/fixture.yml"
GHA="$TMPROOT/dir-gha"
GHA_CLOCK="$TMPROOT/gha-clock"; printf '1000.00 1000.00\n' > "$GHA_CLOCK"
gha_run(){ # gha_run <job> <seconds since the job started, or empty for none recorded>
  rm -f "$GHA/gha.runs"
  env -u CI -u HOOK_TESTS_DEADLINE -u HOOK_TESTS_DEADLINE_RESERVE -u HOOK_TESTS_JOB_STARTED \
    ${2:+HOOK_TESTS_JOB_STARTED=$(( $(date +%s) - $2 ))} \
    GITHUB_ACTIONS=true GITHUB_WORKSPACE="$WS" GITHUB_JOB="$1" \
    GITHUB_WORKFLOW_REF="owner/repo/.github/workflows/fixture.yml@refs/heads/branch" \
    HOOK_TESTS_RUN_CLOCK="$GHA_CLOCK" \
    HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_BACKSTOP_RESERVE=0 bash "$RUNNER" "$GHA" 2>&1
}
mk_counted_failing_suite "$GHA" gha
# Thirty nine and a half minutes into a forty minute job: inside the reserve, so not rechecked.
out_gha="$(gha_run suite 2370)"
{ [ "$(grep -c . "$GHA/gha.runs" 2>/dev/null)" = 1 ] \
    && printf '%s\n' "$out_gha" | grep -E '^ +FAIL +test-gha\.sh.*not rechecked.*40 minute' > /dev/null; } \
  && check "#1901 under GitHub Actions the job's own timeout-minutes decides there is no time to recheck" ok \
  || check "#1901 under GitHub Actions the job's own timeout-minutes decides there is no time to recheck" "runs=$(grep -c . "$GHA/gha.runs" 2>/dev/null) out=$out_gha"
printf '%s\n' "$out_gha" | grep -E "^run-all-tests: .*40 minute.*job 'suite'.*\.github/workflows/fixture\.yml" > /dev/null \
  && check "#1901 and the run says the limit it read, which job and which file" ok \
  || check "#1901 and the run says the limit it read, which job and which file" "out=$out_gha"
case "$out_gha" in
  *"backstop had fired"*|*"BACKSTOP:"*) check "#5699 the backstop, its reserve held inside the time left, stays out of this case" "out=$out_gha" ;;
  *) check "#5699 the backstop, its reserve held inside the time left, stays out of this case" ok ;;
esac
# The same moment in the job whose limit is ninety minutes leaves fifty, so it is rechecked.
out_ghq="$(gha_run quick 2370)"
[ "$(grep -c . "$GHA/gha.runs" 2>/dev/null)" = 2 ] \
  && check "#1901 and a job with a longer limit at the same moment is rechecked" ok \
  || check "#1901 and a job with a longer limit at the same moment is rechecked" "runs=$(grep -c . "$GHA/gha.runs" 2>/dev/null) out=$out_ghq"
# A job with no timeout to read is said out loud, and the recheck is not cut short on a guess.
out_ghn="$(gha_run nosuchjob 2370)"
{ [ "$(grep -c . "$GHA/gha.runs" 2>/dev/null)" = 2 ] \
    && printf '%s\n' "$out_ghn" | grep -E "^run-all-tests: the CI job's time limit could not be read.*nosuchjob" > /dev/null; } \
  && check "#1901 a job whose limit cannot be read says so and is still rechecked" ok \
  || check "#1901 a job whose limit cannot be read says so and is still rechecked" "runs=$(grep -c . "$GHA/gha.runs" 2>/dev/null) out=$out_ghn"
# With no start recorded, the limit is counted from the run's own start, and the run says so.
out_ghs="$(gha_run suite '')"
{ [ "$(grep -c . "$GHA/gha.runs" 2>/dev/null)" = 2 ] \
    && printf '%s\n' "$out_ghs" | grep -E "^run-all-tests: .*40 minute.*this run's own start" > /dev/null; } \
  && check "#1901 with no job start recorded the limit is counted from the run's own start, said out loud" ok \
  || check "#1901 with no job start recorded the limit is counted from the run's own start, said out loud" "runs=$(grep -c . "$GHA/gha.runs" 2>/dev/null) out=$out_ghs"

# ---------------------------------------------------------------------------
# A LINE A PASSING SUITE WANTS THE READER TO SEE (claude-config#505).
#
# This runner prints its own one line summary per suite plus, for a failure, the FAIL lines and
# their indented continuations. Everything else a suite says is dropped. That is right for the
# chatter and wrong for a MEASUREMENT: claude-config#492 added a budget on the sync suite's total
# section time and put the figure on that suite's own headline, where CI never sees it, so the
# budget could be totalling nothing on every run and the job log would read exactly the same. A
# guard nobody can watch pass is not measuring anything as far as any reader can tell (L98, L557).
#
# So a suite may mark ONE kind of line as worth carrying through, and the runner prints it whether
# the suite passed or failed. It is a general mechanism rather than a special case for one suite,
# because the next measurement worth seeing should not need the runner changed again (L621).
NOTE_MARK="SUITE""-NOTE"
mk_note_suite() { # mk_note_suite <dir> <name> <exit> <note>..
  local d="$1" n="$2" x="$3"; shift 3
  mkdir -p "$d"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "  ok: ordinary chatter nobody needs to see"\n'
    local one
    for one in "$@"; do printf 'printf %s\\\\n "%s %s"\n' "'%s'" "$NOTE_MARK" "$one"; done
    [ "$x" -eq 0 ] || printf 'echo "FAIL: something went wrong"\n'
    printf 'printf %s\\\\n "%s passed=1 failed=%s"\n' "'%s'" "$MARK" "$x"
    printf 'exit %s\n' "$x"
  } > "$d/test-$n.sh"
  chmod +x "$d/test-$n.sh"
}

N1="$TMPROOT/dir-note-pass"
mk_note_suite "$N1" noted 0 "892s of section time against a 2520s budget"
out_n1="$(bash "$RUNNER" "$N1" 2>&1)"; code_n1=$?
[ "$code_n1" -eq 0 ] \
  && check "#505 a suite that marks a line still passes" ok \
  || check "#505 a suite that marks a line still passes" "exit=$code_n1 out=$out_n1"
grep -q '892s of section time against a 2520s budget' <<< "$out_n1" \
  && check "#505 and the marked line reaches the runner's output" ok \
  || check "#505 and the marked line reaches the runner's output" "out=$out_n1"
grep -q 'ordinary chatter' <<< "$out_n1" \
  && check "#505 while the rest of what it said is still dropped" "the chatter came through too: $out_n1" \
  || check "#505 while the rest of what it said is still dropped" ok

# A suite that marks nothing adds nothing, or the rule is really print everything (L159).
N2="$TMPROOT/dir-note-none"
mk_result_suite "$N2" quiet 3 0 0
out_n2="$(bash "$RUNNER" "$N2" 2>&1)"
grep -q 'a line that mentions something that passed' <<< "$out_n2" \
  && check "#505 a suite that marks nothing has nothing extra printed" "its chatter came through: $out_n2" \
  || check "#505 a suite that marks nothing has nothing extra printed" ok

# And on a FAILING suite, which is when a measurement is most worth having: the note must not be
# crowded out by the failure detail.
N3="$TMPROOT/dir-note-fail"
mk_note_suite "$N3" notedbad 1 "1400s of section time against a 1260s budget"
out_n3="$(bash "$RUNNER" "$N3" 2>&1)"; code_n3=$?
[ "$code_n3" -ne 0 ] \
  && check "#505 a failing suite still fails" ok \
  || check "#505 a failing suite still fails" "exit=$code_n3"
grep -q '1400s of section time' <<< "$out_n3" \
  && check "#505 and its marked line is printed too" ok \
  || check "#505 and its marked line is printed too" "out=$out_n3"

# A chatty suite must not be able to flood the report by marking everything (L36).
N4="$TMPROOT/dir-note-many"
mk_note_suite "$N4" noisy 0 one two three four five six
out_n4="$(bash "$RUNNER" "$N4" 2>&1)"
n_shown="$(grep -c 'note: ' <<< "$out_n4" || true)"
case "$n_shown" in ''|*[!0-9]*) n_shown=0 ;; esac
[ "$n_shown" -ge 1 ] && [ "$n_shown" -le 4 ] \
  && check "#505 a suite marking many lines is capped rather than allowed to flood" ok \
  || check "#505 a suite marking many lines is capped rather than allowed to flood" "it printed $n_shown"

# ---------------------------------------------------------------------------
# A SUITE THAT RAN, BUT NOT ALL OF IT (claude-config#1444).
#
# A suite that cannot drive some of its checks on this machine (no Chrome, no zsh, running as root)
# said so in a line of its own, and the runner dropped every such line. On main CI run 39519794207
# test-score-adapters.sh read "ok 26 passed, 0 failed" with six parts unmeasured, and nobody could
# tell from any CI log whether the settled design suite measured terminal widths in Chrome or fell
# back. Those suites said it four different ways (`UNMEASURED: <what>`, `UNMEASURED-SECTIONS <n>`, a
# SUITE-NOTE, a `note:` line), so the cure is one agreed line the runner reads and a guard on the
# others, rather than teaching the runner a fifth spelling (L83, L613).
#
# `SUITE-PART-UNMEASURED <what was not measured, and why>`, one line per part. The runner counts
# them on the suite's own line, prints each under it, and names the suites in the summary. It does
# not fail the run: a Linux runner legitimately cannot drive Chrome on a Mac path, and a red that
# means "this machine lacks a tool" teaches people to read past red. It is never silent instead.
# The markers are assembled at runtime, as MARK is, so this file is not itself an occurrence.
PART_MARK="SUITE""-PART-UNMEASURED"
STRAY_WORD="UNMEAS""URED"
mk_part_suite() { # mk_part_suite <dir> <name> <failed> <part>..
  local d="$1" n="$2" f="$3"; shift 3
  mkdir -p "$d"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "  ok: ordinary chatter nobody needs to see"\n'
    local one
    for one in "$@"; do printf 'printf %s\\\\n "%s %s"\n' "'%s'" "$PART_MARK" "$one"; done
    [ "$f" -eq 0 ] || printf 'echo "FAIL: something went wrong"\n'
    printf 'printf %s\\\\n "%s passed=26 failed=%s"\n' "'%s'" "$MARK" "$f"
    printf 'exit %s\n' "$f"
  } > "$d/test-$n.sh"
  chmod +x "$d/test-$n.sh"
}

PU1="$TMPROOT/dir-part-unmeasured"
mk_part_suite "$PU1" partial 0 "the SwiftUI adapter, because this is not macOS" "a settled email scored end to end, because there is no Chrome here"
mk_result_suite "$PU1" whole 3 0 0
out_pu1="$(bash "$RUNNER" "$PU1" 2>&1)"; code_pu1=$?
[ "$code_pu1" -eq 0 ] \
  && check "#1444 a suite with parts unmeasured does not fail the run" ok \
  || check "#1444 a suite with parts unmeasured does not fail the run" "exit=$code_pu1 out=$out_pu1"
grep -E '^  ok +test-partial\.sh +26 passed, 0 failed, 2 unmeasured' > /dev/null <<< "$out_pu1" \
  && check "#1444 its own line counts its unmeasured parts beside its passes" ok \
  || check "#1444 its own line counts its unmeasured parts beside its passes" "out=$out_pu1"
grep -E '^  ok +test-whole\.sh +3 passed, 0 failed +\(' > /dev/null <<< "$out_pu1" \
  && check "#1444 a suite that measured everything says nothing about unmeasured parts" ok \
  || check "#1444 a suite that measured everything says nothing about unmeasured parts" "out=$out_pu1"
grep -qE '^ +unmeasured: the SwiftUI adapter, because this is not macOS$' <<< "$out_pu1" \
  && grep -qE '^ +unmeasured: a settled email scored end to end, because there is no Chrome here$' <<< "$out_pu1" \
  && check "#1444 and each unmeasured part is printed under it, with its reason" ok \
  || check "#1444 and each unmeasured part is printed under it, with its reason" "out=$out_pu1"
grep -qE '^1 SUITE\(S\) RAN WITH PARTS UNMEASURED, so their passes do not cover them: test-partial\.sh$' <<< "$out_pu1" \
  && check "#1444 the summary counts and names the suites with parts unmeasured" ok \
  || check "#1444 the summary counts and names the suites with parts unmeasured" "out=$out_pu1"
# The verdict line keeps its exact shape, because claude-sync reads it as the measure of coverage.
grep -qE '^ALL 2 SUITES PASSED$' <<< "$out_pu1" \
  && check "#1444 the verdict line keeps the shape claude-sync reads" ok \
  || check "#1444 the verdict line keeps the shape claude-sync reads" "out=$out_pu1"

# A failing suite's unmeasured parts are printed too, and it is still named in the summary.
PU2="$TMPROOT/dir-part-unmeasured-fail"
mk_part_suite "$PU2" partbad 1 "the keyboard wiring, because there is no browser here"
out_pu2="$(HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$PU2" 2>&1)"; code_pu2=$?
[ "$code_pu2" -ne 0 ] \
  && grep -qE '^ +unmeasured: the keyboard wiring, because there is no browser here$' <<< "$out_pu2" \
  && grep -qE '^1 SUITE\(S\) RAN WITH PARTS UNMEASURED.*: test-partbad\.sh$' <<< "$out_pu2" \
  && check "#1444 a failing suite still fails, and its unmeasured parts are still shown and named" ok \
  || check "#1444 a failing suite still fails, and its unmeasured parts are still shown and named" "exit=$code_pu2 out=$out_pu2"

# Many parts are capped on screen, and the cap says how many it hid, while the count is exact.
PU3="$TMPROOT/dir-part-unmeasured-many"
mk_part_suite "$PU3" partmany 0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12
out_pu3="$(bash "$RUNNER" "$PU3" 2>&1)"
pu3_shown="$(grep -cE '^ +unmeasured: p[0-9]+$' <<< "$out_pu3" || true)"
case "$pu3_shown" in ''|*[!0-9]*) pu3_shown=0 ;; esac
[ "$pu3_shown" -ge 1 ] && [ "$pu3_shown" -lt 12 ] \
  && grep -qE '26 passed, 0 failed, 12 unmeasured' <<< "$out_pu3" \
  && grep -qE "^ +unmeasured: \.\.\.and $(( 12 - pu3_shown )) more, not shown$" <<< "$out_pu3" \
  && check "#1444 many unmeasured parts are capped on screen, saying how many were hidden, and counted exactly" ok \
  || check "#1444 many unmeasured parts are capped on screen, saying how many were hidden, and counted exactly" "shown=$pu3_shown out=$out_pu3"

# THE GUARD, at run time: a suite saying part of it was not measured in any other shape is FAILED,
# naming the line and the shape to use, so the next hand rolled spelling cannot vanish as the old
# ones did (L613). Judged by what the suite PRINTED, so a marker built in a variable, printed from
# python, or carried in a note is caught as surely as a literal (L247).
mk_stray_suite() { # mk_stray_suite <dir> <name> <the line it prints>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf %s\\\\n %q\n' "'%s'" "$3"
    printf 'printf %s\\\\n "%s passed=5 failed=0"\n' "'%s'" "$MARK"
    printf 'exit 0\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
pu_n=0
for pu_line in "$STRAY_WORD-SECTIONS 6" "$STRAY_WORD: no Chrome here, so the keyboard wiring was not tested" \
               "  $STRAY_WORD: \$label: no jq on this machine" "$NOTE_MARK $STRAY_WORD here, so not in the passed count: the SwiftUI adapter" \
               "$NOTE_MARK the claude-sync seam checks are $STRAY_WORD here" \
               "note: this copy is not in a checkout, so the real tree is reported $STRAY_WORD rather than passed." \
               "  $PART_MARK the agreed line, but indented, so it is not read"; do
  pu_n=$((pu_n + 1))
  PUS="$TMPROOT/dir-part-stray-$pu_n"
  mk_stray_suite "$PUS" stray "$pu_line"
  out_pus="$(HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$PUS" 2>&1)"; code_pus=$?
  [ "$code_pus" -ne 0 ] \
    && grep -qE '^  FAIL +test-stray\.sh' <<< "$out_pus" \
    && grep -qF "$pu_line" <<< "$out_pus" \
    && grep -qF "$PART_MARK <what was not measured, and why>" <<< "$out_pus" \
    && check "#1444 a suite saying part of it was unmeasured as [$pu_line] fails, quoting it and naming the agreed line" ok \
    || check "#1444 a suite saying part of it was unmeasured as [$pu_line] fails, quoting it and naming the agreed line" "exit=$code_pus out=$out_pus"
done
# And it is not a guard on the WORD: check names and the runner's own agreed lines that mention it
# are fine, or every suite that tests an unmeasured path would be failed for describing it (L36).
PUC="$TMPROOT/dir-part-clean"
mk_stray_suite "$PUC" mentions "  ok: a tree that cannot be listed is $STRAY_WORD with the reason"
mk_stray_suite "$PUC" passline "PASS: #1146 a FAIL line outranking SUITE-$STRAY_WORD"
out_puc="$(bash "$RUNNER" "$PUC" 2>&1)"; code_puc=$?
[ "$code_puc" -eq 0 ] \
  && check "#1444 a suite whose check names mention the word is not failed for it" ok \
  || check "#1444 a suite whose check names mention the word is not failed for it" "exit=$code_puc out=$out_puc"

# THE RECORD THE PULL REQUEST CHECKS READ (claude-config#3312). On screen the parts are capped and
# live only in a job log, so on 2026-11-19 a green check stood on 27 suites with parts nobody had
# tested. With HOOK_TESTS_UNMEASURED_FILE set, the runner writes every part, uncapped, as
# `<suite><TAB><why>`, for tools/ci-unmeasured-summary.sh to put on the run's summary. The file is
# started empty, so a run that left nothing untested says so rather than leaving last run's list, and
# no suite inherits the name, or a suite that runs this runner on fixtures would write its fixtures'
# parts into the real record.
PUR="$TMPROOT/part-record"
mkdir -p "$PUR"
printf 'stale\tleft by an earlier run\n' > "$PUR/pu1.tsv"
HOOK_TESTS_UNMEASURED_FILE="$PUR/pu1.tsv" bash "$RUNNER" "$PU1" > /dev/null 2>&1
want_pur="$(printf 'test-partial.sh\tthe SwiftUI adapter, because this is not macOS\ntest-partial.sh\ta settled email scored end to end, because there is no Chrome here')"
[ "$(cat "$PUR/pu1.tsv" 2>/dev/null)" = "$want_pur" ] \
  && check "#3312 the runner records each unmeasured part with its suite and reason, replacing an earlier record" ok \
  || check "#3312 the runner records each unmeasured part with its suite and reason, replacing an earlier record" "record: $(cat "$PUR/pu1.tsv" 2>&1)"
HOOK_TESTS_UNMEASURED_FILE="$PUR/pu3.tsv" bash "$RUNNER" "$PU3" > /dev/null 2>&1
[ "$(grep -c "^test-partmany.sh	p[0-9]*$" "$PUR/pu3.tsv" 2>/dev/null)" = 12 ] \
  && check "#3312 and records every part, past the cap on screen" ok \
  || check "#3312 and records every part, past the cap on screen" "record: $(cat "$PUR/pu3.tsv" 2>&1)"
PUW="$TMPROOT/dir-part-record-whole"
mkdir -p "$PUW"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "saw [%%s]\\n" "${HOOK_TESTS_UNMEASURED_FILE:-}" > "%s"\n' "$PUR/saw.txt"
  printf 'printf %s\\\\n "%s passed=1 failed=0"\n' "'%s'" "$MARK"
} > "$PUW/test-looks.sh"
chmod +x "$PUW/test-looks.sh"
printf 'stale\tleft by an earlier run\n' > "$PUR/whole.tsv"
HOOK_TESTS_UNMEASURED_FILE="$PUR/whole.tsv" bash "$RUNNER" "$PUW" > /dev/null 2>&1
[ -f "$PUR/whole.tsv" ] && [ ! -s "$PUR/whole.tsv" ] \
  && check "#3312 a run that left nothing unmeasured leaves the record empty, not missing or stale" ok \
  || check "#3312 a run that left nothing unmeasured leaves the record empty, not missing or stale" "record: $(ls -l "$PUR/whole.tsv" 2>&1; cat "$PUR/whole.tsv" 2>&1)"
[ "$(cat "$PUR/saw.txt" 2>/dev/null)" = "saw []" ] \
  && check "#3312 and no suite is handed the record's name" ok \
  || check "#3312 and no suite is handed the record's name" "the suite saw: $(cat "$PUR/saw.txt" 2>&1)"

# THE GUARD, in the source (#1444), and the check that declares itself unmeasured (#1452), read
# every suite in this repository rather than a fixture tree, so they live in
# test-run-all-tests-real-tree.sh, which the gate before a push runs, and not in this file, which it
# must not run whole (claude-config#1997).

# ---------------------------------------------------------------------------
# A SUITE THAT CALLED SOMETHING THAT DOES NOT EXIST (claude-config#1044).
#
# A case calling a helper before it is defined makes bash print `command not found` on stderr and
# carry on: the case adds no pass and no fail, the suite prints a clean result line, and the run is
# green. Three update refusal cases in the tracker suite never ran this way during #1031. A check
# that never ran reads exactly like one that passed (L98), so the runner fails the suite and names
# the line, whatever its own result line says.
# ---------------------------------------------------------------------------
mk_helper_suite() { # mk_helper_suite <dir> <name> <define the helper first: 1 or 0> <exit>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'pass=0\n'
    [ "$3" -eq 1 ] && printf 'helper_from_later(){ pass=$((pass + 1)); }\n'
    printf 'helper_from_later "a case that has to run to count"\n'
    printf 'printf %s\\\\n "%s passed=1 failed=0"\n' "'%s'" "$MARK"
    printf 'exit %s\n' "$4"
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
CNF_OK="$TMPROOT/dir-helper-defined"
mk_helper_suite "$CNF_OK" helper-defined 1 0
out_cnf_ok="$(bash "$RUNNER" "$CNF_OK" 2>&1)"; code_cnf_ok=$?
# The control: the same suite with its helper defined passes, so the red below is about the missing
# command and nothing else in the fixture (L1).
[ "$code_cnf_ok" -eq 0 ] \
  && check "#1044 the control: the same suite with its helper defined passes" ok \
  || check "#1044 the control: the same suite with its helper defined passes" "exit=$code_cnf_ok out=$out_cnf_ok"
CNF="$TMPROOT/dir-helper-undefined"
mk_helper_suite "$CNF" helper-undefined 0 0
out_cnf="$(HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$CNF" 2>&1)"; code_cnf=$?
[ "$code_cnf" -ne 0 ] \
  && check "#1044 a suite whose output says command not found fails the run, though it exited 0 with no failures" ok \
  || check "#1044 a suite whose output says command not found fails the run, though it exited 0 with no failures" "exit=$code_cnf out=$out_cnf"
printf '%s\n' "$out_cnf" | grep -E '^ +FAIL +test-helper-undefined\.sh' > /dev/null \
  && check "#1044 and the FAIL line names the suite" ok \
  || check "#1044 and the FAIL line names the suite" "out=$out_cnf"
printf '%s\n' "$out_cnf" | grep -F 'helper_from_later: command not found' > /dev/null \
  && check "#1044 and the line that said it is printed" ok \
  || check "#1044 and the line that said it is printed" "out=$out_cnf"
# A second run says the same thing, so it is not a flake, and calling it FLAKY because the second
# run exited 0 would send the reader looking for randomness that is not there (L11).
case "$out_cnf" in
  *FLAKY*) check "#1044 and a recheck that exits 0 but says it again is not called FLAKY" "out=$out_cnf" ;;
  *) check "#1044 and a recheck that exits 0 but says it again is not called FLAKY" ok ;;
esac

# The same class one step over: a recheck whose own result line still counts failures exited 0 too,
# and is no more a flake than the first run was (L30).
FLK="$TMPROOT/dir-tally-recheck"
mk_result_suite "$FLK" tallied 4 2 0
out_flk="$(HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$FLK" 2>&1)"
case "$out_flk" in
  *FLAKY*) check "#1044 a recheck whose result line still counts failures is not called FLAKY" "out=$out_flk" ;;
  *) check "#1044 a recheck whose result line still counts failures is not called FLAKY" ok ;;
esac

# ---------------------------------------------------------------------------
# A SUITE WITH A LINE THE SHELL COULD NOT RUN (claude-config#5120).
#
# `command not found` is only one of the ways bash says a line did not run. A command word holding a
# slash is run as a path and never says it: a row name glued to a path, `lands"$F" x`, prints
# `<suite>: line 3: lands/var/feat: No such file or directory`, exit 127, while the suite still
# prints a clean result line. Bash's own `<file>: line N: <word>: <reason>` shape, where the file is
# a suite, fails the suite as the words do, and a suite's own message (a program saying a file is
# missing, a builtin's error, a quoted line) is never read as one.
# ---------------------------------------------------------------------------
mk_unran_suite() { # mk_unran_suite <dir> <name> <a line of bash the suite runs>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'F="$(cd "$(dirname "$0")" && pwd)"\n'
    printf '%s\n' "$3"
    printf 'printf %s\\\\n "%s passed=1 failed=0"\n' "'%s'" "$MARK"
    printf 'exit 0\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
# The control: the same row with its name kept apart from the path passes, so each red below is
# about the line that did not run and nothing else in the fixture (L1).
UR_OK="$TMPROOT/dir-unran-control"
mk_unran_suite "$UR_OK" row-apart 'true lands "$F"/feat x'
out_ur_ok="$(bash "$RUNNER" "$UR_OK" 2>&1)"; code_ur_ok=$?
[ "$code_ur_ok" -eq 0 ] \
  && check "#5120 the control: the row with its name kept apart from the path passes" ok \
  || check "#5120 the control: the row with its name kept apart from the path passes" "exit=$code_ur_ok out=$out_ur_ok"

# Each way bash says a line of the suite did not run, measured on bash 3.2: a command word that is
# a path to nothing (exit 127), a file that is not executable (exit 126), and a redirect into a
# folder that is not there, which stops its command from running (exit 1).
for ur in 'glued|lands"$F"/feat x|lands/.*/feat: No such file or directory' \
          'not-executable|printf "echo hi\\n" > "$F/plain"; chmod 644 "$F/plain"; "$F/plain"|/plain: Permission denied' \
          'redirect|echo row > "$F/no-such-folder/out"|/no-such-folder/out: No such file or directory'; do
  ur_name="${ur%%|*}"; ur_rest="${ur#*|}"; ur_line="${ur_rest%%|*}"; ur_said="${ur_rest#*|}"
  UR="$TMPROOT/dir-unran-$ur_name"
  mk_unran_suite "$UR" "unran-$ur_name" "$ur_line"
  out_ur="$(HOOK_TESTS_FLAKE_RECHECK=1 bash "$RUNNER" "$UR" 2>&1)"; code_ur=$?
  [ "$code_ur" -ne 0 ] \
    && check "#5120 a suite with a line bash could not run ($ur_name) fails the run, though it exited 0 with no failures" ok \
    || check "#5120 a suite with a line bash could not run ($ur_name) fails the run, though it exited 0 with no failures" "exit=$code_ur out=$out_ur"
  printf '%s\n' "$out_ur" | grep -E "^ +FAIL +test-unran-$ur_name\\.sh" > /dev/null \
    && check "#5120 and the FAIL line names the suite ($ur_name)" ok \
    || check "#5120 and the FAIL line names the suite ($ur_name)" "out=$out_ur"
  printf '%s\n' "$out_ur" | grep -E "test-unran-$ur_name\\.sh: line [0-9]+: .*$ur_said" > /dev/null \
    && check "#5120 and the line bash printed is shown ($ur_name)" ok \
    || check "#5120 and the line bash printed is shown ($ur_name)" "out=$out_ur"
  case "$out_ur" in
    *FLAKY*) check "#5120 and a recheck that says it again is not called FLAKY ($ur_name)" "out=$out_ur" ;;
    *) check "#5120 and a recheck that says it again is not called FLAKY ($ur_name)" ok ;;
  esac
done

# A suite's own message is never read as one: a program saying a file is missing, a builtin that
# ran and refused its argument, and bash's shape quoted on an indented line all pass.
UR_OWN="$TMPROOT/dir-unran-own"
mk_unran_suite "$UR_OWN" own-messages 'cat "$F/no-such-file" 2>&1; ( cd "$F/no-such-folder" ) 2>&1; printf "  expected: %s\n" "x.sh: line 3: lands/feat: No such file or directory"; true'
out_ur_own="$(bash "$RUNNER" "$UR_OWN" 2>&1)"; code_ur_own=$?
[ "$code_ur_own" -eq 0 ] \
  && check "#5120 a suite's own message about a missing file is not read as a line bash could not run" ok \
  || check "#5120 a suite's own message about a missing file is not read as a line bash could not run" "exit=$code_ur_own out=$out_ur_own"

# Nor is what the things a suite runs say. Bash names the file the line is in, so a program under
# test whose redirect fails on purpose (claude-sync's own lines on CI), a library the suite sources
# (lib/hang-wait.sh evaluating a condition the suite handed it), and a `bash -c` child all print the
# shape under their own names, and the suite's own lines all ran.
UR_PROG="$TMPROOT/dir-unran-programs"
mk_unran_suite "$UR_PROG" programs-speak 'printf "%s\n" "echo row > \"\$1/no-such-folder/out\"" > "$F/prog"; bash "$F/prog" "$F"; printf "%s\n" "echo row > \"\$1/no-such-folder/lib-out\"" > "$F/helper.sh"; . "$F/helper.sh" "$F"; bash -c "lands$F/feat x"; true'
out_ur_prog="$(bash "$RUNNER" "$UR_PROG" 2>&1)"; code_ur_prog=$?
[ "$code_ur_prog" -eq 0 ] \
  && check "#5120 a line bash names in a program, a sourced library or a child shell is not read as a line of the suite" ok \
  || check "#5120 a line bash names in a program, a sourced library or a child shell is not read as a line of the suite" "exit=$code_ur_prog out=$out_ur_prog"
# The control for it: the fixture really made bash print the shape three times, or the pass above
# is about a fixture that printed nothing (L1).
ur_prog_said="$(bash "$UR_PROG/test-programs-speak.sh" 2>&1 | grep -cE ': (line [0-9]+: )?[^:]+: No such file or directory$')"
[ "$ur_prog_said" -eq 3 ] \
  && check "#5120 control: that fixture prints bash's line three times" ok \
  || check "#5120 control: that fixture prints bash's line three times" "printed $ur_prog_said"

# ---------------------------------------------------------------------------
# A SUITE REFUSED ITS LOCK DID NOT RUN, AND DID NOT FAIL (claude-config#1083).
#
# The sync suite takes a lock so two runs cannot share the machine, and refuses when another run
# holds it. The runner counted that refusal as FAIL, so a busy afternoon of agents read as broken
# code. A refusal is said in one agreed line carrying who holds the lock, and reported as NOT RUN.
# ---------------------------------------------------------------------------
LOCK_MARK="SUITE""-LOCK-REFUSED"
mk_locked_suite() { # mk_locked_suite <dir> <name> <holder> [also print a result line: 1]
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "test suite: another run is already going" >&2\n'
    printf 'printf %s\\\\n "%s %s"\n' "'%s'" "$LOCK_MARK" "$3"
    [ "${4:-0}" = 1 ] && printf 'printf %s\\\\n "%s passed=0 failed=3"\n' "'%s'" "$MARK"
    printf 'exit 5\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
LK="$TMPROOT/dir-locked"
mk_suite "$LK" beside 0
mk_locked_suite "$LK" locked "process 4242 on a-mac, started 31s ago"
out_lk="$(env -u CI bash "$RUNNER" "$LK" 2>&1)"; code_lk=$?
[ "$code_lk" -eq 0 ] \
  && check "#1083 a suite refused its lock does not fail the run" ok \
  || check "#1083 a suite refused its lock does not fail the run" "exit=$code_lk out=$out_lk"
printf '%s\n' "$out_lk" | grep -E '^ +NOT RUN +test-locked\.sh' > /dev/null \
  && check "#1083 and it is reported as NOT RUN" ok \
  || check "#1083 and it is reported as NOT RUN" "out=$out_lk"
printf '%s\n' "$out_lk" | grep -E '^ +FAIL +test-locked\.sh' > /dev/null \
  && check "#1083 and never as FAIL" "out=$out_lk" \
  || check "#1083 and never as FAIL" ok
printf '%s\n' "$out_lk" | grep -E 'test-locked\.sh.*suite lock.*process 4242 on a-mac, started 31s ago' > /dev/null \
  && check "#1083 and its line names the lock and who holds it" ok \
  || check "#1083 and its line names the lock and who holds it" "out=$out_lk"
case "$out_lk" in
  *"ALL "*" SUITES PASSED"*) check "#1083 and the verdict does not read as a run where everything passed" "out=$out_lk" ;;
  *) check "#1083 and the verdict does not read as a run where everything passed" ok ;;
esac
# The verdict keeps the one shape claude-sync reads its coverage from (hook_suite_coverage), so a
# pull that met a held lock reports the suite as not run rather than as an unreadable report.
printf '%s\n' "$out_lk" | grep -E '^ALL 1 SUITES THAT COULD RUN PASSED, and 1 could not run here$' > /dev/null \
  && check "#1083 and the verdict keeps the shape claude-sync reads" ok \
  || check "#1083 and the verdict keeps the shape claude-sync reads" "out=$out_lk"
case "$out_lk" in
  *"They audit the repository"*) check "#1083 and the summary does not give the no repository reason for a held lock" "out=$out_lk" ;;
  *) check "#1083 and the summary does not give the no repository reason for a held lock" ok ;;
esac

# Not a way out of being judged. A suite that printed the refusal and ALSO a score ran, and is
# judged by the score (L70).
LK2="$TMPROOT/dir-locked-and-scored"
mk_locked_suite "$LK2" scored "process 4242 on a-mac, started 31s ago" 1
out_lk2="$(env -u CI bash "$RUNNER" "$LK2" 2>&1)"; code_lk2=$?
[ "$code_lk2" -ne 0 ] \
  && check "#1083 a suite that claims the lock refusal and prints failures still fails" ok \
  || check "#1083 a suite that claims the lock refusal and prints failures still fails" "exit=$code_lk2 out=$out_lk2"

# And in CI, where one job owns the runner and nothing else should be holding the lock, a refusal
# means the suite never ran on the one run that decides the merge, so it fails there (L98).
out_lk3="$(CI=true bash "$RUNNER" "$LK" 2>&1)"; code_lk3=$?
[ "$code_lk3" -ne 0 ] \
  && check "#1083 under CI a lock refusal fails the run" ok \
  || check "#1083 under CI a lock refusal fails the run" "exit=$code_lk3 out=$out_lk3"
printf '%s\n' "$out_lk3" | grep -E '^ +FAIL +test-locked\.sh.*suite lock' > /dev/null \
  && check "#1083 and says it was the lock" ok \
  || check "#1083 and says it was the lock" "out=$out_lk3"

# ---------------------------------------------------------------------------
# NO SUITE THE RUNNER STARTS WRITES BYTECODE BESIDE WHAT IT IMPORTS (claude-config#2751).
#
# A part's suites run side by side, so one suite importing a module from lib/ with bytecode on left
# lib/__pycache__/work-names.*.pyc for test-work-names.sh's #2444 check to find, on a pull request
# that touched neither: the third such writer after #2444 and #2600. The runner hands every suite
# PYTHONDONTWRITEBYTECODE=1 whatever it inherited, so the next importer nobody has found is covered
# the day it lands. The fixture suite does not arm its deadline, so what it sees is the runner's, and
# it records the flag Python itself reads, not only the variable (L322). That the flag stops an
# import leaving bytecode is measured in test-lib-bytecode-importers.sh.
# ---------------------------------------------------------------------------
BC="$TMPROOT/dir-bytecode"
mkdir -p "$BC"
{
  printf '#!/usr/bin/env bash\n'
  printf 'python3 -c "import sys; print(sys.flags.dont_write_bytecode)" > "$(dirname "$0")/bc.seen"\n'
  printf 'printf "%s passed=1 failed=0\\n"\n' "$MARK"
} > "$BC/test-bytecode.sh"
chmod +x "$BC/test-bytecode.sh"
bc_control="$(env -u PYTHONDONTWRITEBYTECODE python3 -c 'import sys; print(sys.flags.dont_write_bytecode)')"
[ "$bc_control" = 0 ] \
  && check "#2751 control: with nothing handed down, Python writes bytecode" ok \
  || check "#2751 control: with nothing handed down, Python writes bytecode" "its flag read '$bc_control'"
env -u PYTHONDONTWRITEBYTECODE HOOK_TESTS_TIMINGS= bash "$RUNNER" "$BC" > /dev/null 2>&1
bc_seen="$(cat "$BC/bc.seen" 2>/dev/null)"
[ "$bc_seen" = 1 ] \
  && check "#2751 a suite the runner starts has bytecode off" ok \
  || check "#2751 a suite the runner starts has bytecode off" "its Python's flag read '$bc_seen'"
rm -f "$BC/bc.seen"
env PYTHONDONTWRITEBYTECODE= HOOK_TESTS_TIMINGS= bash "$RUNNER" "$BC" > /dev/null 2>&1
bc_seen="$(cat "$BC/bc.seen" 2>/dev/null)"
[ "$bc_seen" = 1 ] \
  && check "#2751 whatever the run inherited" ok \
  || check "#2751 whatever the run inherited" "with it inherited empty, the suite's Python's flag read '$bc_seen'"

# ---------------------------------------------------------------------------
# NO SUITE THE RUNNER STARTS, AND NOTHING THE RUNNER ASKS GIT, FOLLOWS GIT'S OWN REPOSITORY SETTINGS
# INHERITED FROM WHATEVER STARTED THE RUN (claude-config#5058).
#
# Git hands GIT_DIR and the rest to every hook it runs, and a GIT_DIR outranks every git -C, so a
# suite started from a hook made its fixture checkouts' commits in the hook's repository. The names
# are written out here, not read from lib/suite-isolation.sh, so one dropped there fails here. The
# fixture suite does not arm its deadline, so what it sees is the runner's. GIT_ALLOW_PROTOCOL is
# kept: it narrows what git may fetch, and clearing it would widen that.
# ---------------------------------------------------------------------------
GE="$TMPROOT/dir-git-env"
GE_DECOY="$TMPROOT/git-env-decoy"
GE_NAMES="GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_NAMESPACE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CONFIG GIT_SHALLOW_FILE GIT_GRAFT_FILE GIT_IMPLICIT_WORK_TREE GIT_NO_REPLACE_OBJECTS GIT_REPLACE_REF_BASE"
mkdir -p "$GE"
{
  printf '#!/usr/bin/env bash\n'
  printf 'here="$(cd "$(dirname "$0")" && pwd)"\n'
  printf 'for n in %s GIT_ALLOW_PROTOCOL; do printf "%%s=%%s\\n" "$n" "${!n-<unset>}"; done > "$here/env.seen"\n' "$GE_NAMES"
  printf 'rm -rf "$here/fx"; mkdir -p "$here/fx"\n'
  printf 'git -C "$here/fx" init -q\n'
  printf 'git -C "$here/fx" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m fixture\n'
  printf 'printf "%s passed=1 failed=0\\n"\n' "$MARK"
} > "$GE/test-git-env.sh"
chmod +x "$GE/test-git-env.sh"
ge_git(){ ( for n in $GE_NAMES; do unset "$n"; done; git "$@" ); }
# A control first (L1): the fixture suite's commit, run plainly with GIT_DIR naming the decoy, does
# land there, so an untouched decoy below is the runner's doing and not a commit that never happens.
ge_git init -q "$TMPROOT/git-env-control"
ge_git -C "$TMPROOT/git-env-control" -c user.name=d -c user.email=d@d.invalid commit -q --allow-empty -m control
ge_control_before="$(ge_git -C "$TMPROOT/git-env-control" rev-parse HEAD)"
GIT_DIR="$TMPROOT/git-env-control/.git" bash "$GE/test-git-env.sh" > /dev/null 2>&1
[ "$(ge_git -C "$TMPROOT/git-env-control" rev-parse HEAD)" != "$ge_control_before" ] \
  && check "#5058 control: with GIT_DIR inherited, the fixture suite's commit lands in the repository it names" ok \
  || check "#5058 control: with GIT_DIR inherited, the fixture suite's commit lands in the repository it names" "HEAD stayed at $ge_control_before"
ge_git init -q "$GE_DECOY"
ge_git -C "$GE_DECOY" -c user.name=d -c user.email=d@d.invalid commit -q --allow-empty -m decoy
ge_state(){ ge_git -C "$GE_DECOY" for-each-ref --format='%(refname) %(objectname)'; find "$GE_DECOY/.git/objects" -type f | wc -l | tr -d ' '; }
GIT_DIR="$GE_DECOY/.git" GIT_WORK_TREE="$GE_DECOY" GIT_INDEX_FILE="$GE_DECOY/.git/index" \
  GIT_PREFIX=sub/ GIT_COMMON_DIR="$GE_DECOY/.git" GIT_OBJECT_DIRECTORY="$GE_DECOY/.git/objects" \
  GIT_ALTERNATE_OBJECT_DIRECTORIES="$GE_DECOY/.git/objects" GIT_QUARANTINE_PATH="$GE_DECOY/.git/objects" \
  GIT_NAMESPACE=decoy GIT_CONFIG_PARAMETERS="'user.name'='decoy'" GIT_CONFIG_COUNT=1 \
  GIT_CONFIG_KEY_0=user.email GIT_CONFIG_VALUE_0=decoy@d.invalid GIT_ALLOW_PROTOCOL=file \
  GIT_CONFIG="$GE_DECOY/.git/config" GIT_SHALLOW_FILE="$GE_DECOY/.git/shallow" \
  GIT_GRAFT_FILE="$GE_DECOY/.git/info/grafts" GIT_IMPLICIT_WORK_TREE=0 GIT_NO_REPLACE_OBJECTS=1 \
  GIT_REPLACE_REF_BASE=refs/decoy/ \
  HOOK_TESTS_TIMINGS= bash "$RUNNER" "$GE" > "$TMPROOT/git-env.out" 2>&1
ge_seen="$(cat "$GE/env.seen" 2>/dev/null)"
ge_left=""
for n in $GE_NAMES; do
  grep -qx "$n=<unset>" <<< "$ge_seen" || ge_left="$ge_left $n"
done
[ -n "$ge_seen" ] && [ -z "$ge_left" ] \
  && check "#5058 a suite the runner starts inherits none of git's repository settings" ok \
  || check "#5058 a suite the runner starts inherits none of git's repository settings" "still set:${ge_left:- (the suite recorded nothing)} seen=$ge_seen out=$(tail -n 5 "$TMPROOT/git-env.out")"
grep -qx 'GIT_ALLOW_PROTOCOL=file' <<< "$ge_seen" \
  && check "#5058 and keeps GIT_ALLOW_PROTOCOL, which only narrows what git may fetch" ok \
  || check "#5058 and keeps GIT_ALLOW_PROTOCOL, which only narrows what git may fetch" "seen=$ge_seen"
# Run again with only the three a hook most often hands down, since a quarantine path alone makes git
# refuse every ref update and would hide the commit this looks for.
ge_before="$(ge_state)"
rm -f "$GE/env.seen"
GIT_DIR="$GE_DECOY/.git" GIT_WORK_TREE="$GE_DECOY" GIT_INDEX_FILE="$GE_DECOY/.git/index" \
  HOOK_TESTS_TIMINGS= bash "$RUNNER" "$GE" > "$TMPROOT/git-env-decoy.out" 2>&1
ge_after="$(ge_state)"
[ -s "$GE/env.seen" ] && [ "$ge_before" = "$ge_after" ] \
  && check "#5058 so the commit its fixture checkout makes leaves the repository GIT_DIR named untouched" ok \
  || check "#5058 so the commit its fixture checkout makes leaves the repository GIT_DIR named untouched" "before=$ge_before after=$ge_after"
# The runner's own git calls too: which folders hold suites is asked of git, and with GIT_DIR naming
# another repository that listing was the other repository's. Read the same with and without it.
ge_list_plain="$(env -u HOOK_TESTS_ROOT HOOK_TESTS_LIST_ONLY=1 bash "$RUNNER" 2>&1)"
ge_list_led="$(env -u HOOK_TESTS_ROOT GIT_DIR="$GE_DECOY/.git" HOOK_TESTS_LIST_ONLY=1 bash "$RUNNER" 2>&1)"
[ -n "$ge_list_plain" ] && [ "$ge_list_plain" = "$ge_list_led" ] \
  && check "#5058 the runner lists the same suite folders whatever repository an inherited GIT_DIR names" ok \
  || check "#5058 the runner lists the same suite folders whatever repository an inherited GIT_DIR names" "plain=$(head -n 3 <<< "$ge_list_plain") led=$(head -n 3 <<< "$ge_list_led")"

# ---------------------------------------------------------------------------
# A LOCAL RUN ASKS EACH SUITE TO WAIT A BOUNDED TIME FOR ITS LOCK (claude-config#1297).
#
# NOT RUN is honest, and on 2026-10-17 it was all four overlapping builders got for the sync suite:
# no full run on the merged head ever reported every suite. So a local run hands every suite
# SUITE_LOCK_WAIT, the sync suite waits that long for a lock another run holds and says so, and the
# time it waited is taken off what is recorded for it, or the wait would read as its cost.
# ---------------------------------------------------------------------------
LW="$TMPROOT/dir-lock-wait"
mkdir -p "$LW"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "%%s\\n" "${SUITE_LOCK_WAIT-<unset>}" >> "$(dirname "$0")/wait.seen"\n'
  printf 'printf "%s passed=1 failed=0\\n"\n' "$MARK"
} > "$LW/test-waits.sh"
chmod +x "$LW/test-waits.sh"
lw_seen() { cat "$LW/wait.seen" 2>/dev/null; rm -f "$LW/wait.seen"; }
# Whatever the run inherited, as SYNC_CLAUDE_BIN is set whatever it inherited: an inherited value
# would otherwise decide a wait nobody chose.
env -u CI -u HOOK_TESTS_LOCK_WAIT SUITE_LOCK_WAIT=5 HOOK_TESTS_TIMINGS= bash "$RUNNER" "$LW" > /dev/null 2>&1
lw_got="$(lw_seen)"
[ "$lw_got" = 1200 ] \
  && check "#1297 a local run asks each suite to wait up to twenty minutes for a lock, whatever it inherited" ok \
  || check "#1297 a local run asks each suite to wait up to twenty minutes for a lock, whatever it inherited" "the suite saw '$lw_got'"
env -u CI HOOK_TESTS_LOCK_WAIT=7 HOOK_TESTS_TIMINGS= bash "$RUNNER" "$LW" > /dev/null 2>&1
lw_got="$(lw_seen)"
[ "$lw_got" = 7 ] \
  && check "#1297 and HOOK_TESTS_LOCK_WAIT sets how long" ok \
  || check "#1297 and HOOK_TESTS_LOCK_WAIT sets how long" "the suite saw '$lw_got'"
# Under CI one job owns the runner and a refusal fails the suite, so there is nothing to wait for.
CI=true HOOK_TESTS_LOCK_WAIT=7 HOOK_TESTS_TIMINGS= bash "$RUNNER" "$LW" > /dev/null 2>&1
lw_got="$(lw_seen)"
[ "$lw_got" = 0 ] \
  && check "#1297 under CI a suite is asked to wait for nothing" ok \
  || check "#1297 under CI a suite is asked to wait for nothing" "the suite saw '$lw_got'"
out_lwb="$(env -u CI HOOK_TESTS_LOCK_WAIT=soon HOOK_TESTS_TIMINGS= bash "$RUNNER" "$LW" 2>&1)"; code_lwb=$?
lw_got="$(lw_seen)"
[ "$code_lwb" -ne 0 ] && [ -z "$lw_got" ] && case "$out_lwb" in *"HOOK_TESTS_LOCK_WAIT='soon'"*) true ;; *) false ;; esac \
  && check "#1297 a wait that is not a whole number of seconds is refused by name, and nothing runs" ok \
  || check "#1297 a wait that is not a whole number of seconds is refused by name, and nothing runs" "exit=$code_lwb seen='$lw_got' out=$out_lwb"

# The flake recheck is not asked to wait. Its deadline is set by what the suite measured, so a
# recheck queued behind a lock would be called hung for waiting, which is a different fault (L11).
LWF="$TMPROOT/dir-lock-wait-recheck"
mkdir -p "$LWF"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "%%s\\n" "${SUITE_LOCK_WAIT-<unset>}" >> "$(dirname "$0")/wait.seen"\n'
  printf 'printf "%s passed=0 failed=1\\n"\n' "$MARK"
  printf 'exit 1\n'
} > "$LWF/test-waits-red.sh"
chmod +x "$LWF/test-waits-red.sh"
env -u CI HOOK_TESTS_LOCK_WAIT=7 HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_TIMINGS= bash "$RUNNER" "$LWF" > /dev/null 2>&1
lw_got="$(cat "$LWF/wait.seen" 2>/dev/null | tr '\n' ' ')"
[ "$lw_got" = "7 0 " ] \
  && check "#1297 a failed suite's recheck is asked to wait for nothing" ok \
  || check "#1297 a failed suite's recheck is asked to wait for nothing" "the runs saw '$lw_got'"

# Asked to wait for nothing, a recheck meeting a lock another run holds is refused, and refused is
# not reproduced (claude-config#1312, L11). A suite that fails, then finds its lock held when it is
# run again, says on its FAIL line that the recheck could not run and who holds the lock, is never
# called FLAKY, and still leaves the run red, since the first failure stands.
# mk_recheck_locked <dir> <name> <marker> <scored>: fails on its first run; on the next, finds its lock
# held, and with <scored> 1 also prints a score, as a suite that ran despite claiming the refusal.
mk_recheck_locked() {
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'if [ -e "%s" ]; then\n' "$3"
    printf '  echo "test suite: another run is already going" >&2\n'
    printf '  printf "%%s\\n" "%s process 4343 on b-mac, started 12s ago"\n' "$LOCK_MARK"
    [ "$4" = 1 ] && printf '  printf "%%s\\n" "%s passed=0 failed=2"\n' "$MARK"
    printf '  exit 5\n'
    printf 'fi\n'
    printf 'touch "%s"\n' "$3"
    printf 'echo "FAIL: it failed, and its lock will be held when it is run again"\n'
    printf 'printf "%%s\\n" "%s passed=0 failed=1"\n' "$MARK"
    printf 'exit 1\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
RLK="$TMPROOT/dir-recheck-locked"
RLK_MARKER="$TMPROOT/recheck-locked-marker"
mk_recheck_locked "$RLK" recheck-locked "$RLK_MARKER" 0
rm -f "$RLK_MARKER"
out_rlk="$(env -u CI HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_FLAKE_RECHECK_POLL=0.05 bash "$RUNNER" "$RLK" 2>&1)"; code_rlk=$?
rm -f "$RLK_MARKER"
printf '%s\n' "$out_rlk" | grep -E '^ +FAIL +test-recheck-locked\.sh.*recheck could not run.*suite lock.*process 4343 on b-mac, started 12s ago' > /dev/null \
  && check "#1312 a recheck refused its lock says so on the FAIL line, naming who holds it" ok \
  || check "#1312 a recheck refused its lock says so on the FAIL line, naming who holds it" "out=$out_rlk"
case "$out_rlk" in
  *FLAKY*) check "#1312 and it is not called FLAKY" "out=$out_rlk" ;;
  *) check "#1312 and it is not called FLAKY" ok ;;
esac
[ "$code_rlk" -ne 0 ] \
  && check "#1312 and the run is still red, because the first failure stands" ok \
  || check "#1312 and the run is still red, because the first failure stands" "exit=$code_rlk"
# A recheck that printed the refusal AND a score ran, and is judged by the score, as the first run is.
RLK2="$TMPROOT/dir-recheck-locked-scored"
mk_recheck_locked "$RLK2" recheck-scored "$RLK_MARKER-2" 1
rm -f "$RLK_MARKER-2"
out_rlk2="$(env -u CI HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=1 HOOK_TESTS_FLAKE_RECHECK_POLL=0.05 bash "$RUNNER" "$RLK2" 2>&1)"
rm -f "$RLK_MARKER-2"
case "$out_rlk2" in
  *"recheck could not run"*) check "#1312 a recheck that claims the refusal and prints a score is not called unrun" "out=$out_rlk2" ;;
  *) check "#1312 a recheck that claims the refusal and prints a score is not called unrun" ok ;;
esac

# The wait is not the suite's cost. Two suites doing the same second of work, one of which also
# says it waited far longer than it ran: its record is clamped to zero rather than going negative,
# which can only happen if the wait was taken off, and the other keeps its real second (L323).
LT="$TMPROOT/lock-waited-time"
LTSTORE="$TMPROOT/lock-waited-store"
mkdir -p "$LT/suites" "$LTSTORE"
for lt_n in waited plain; do
  {
    printf '#!/usr/bin/env bash\n'
    printf 'sleep 1\n'
    if [ "$lt_n" = waited ]; then
      printf 'printf "SUITE-NOTE waited 1000s for the suite lock, held by process 4242\\n"\n'
      printf 'printf "SUITE-LOCK-WAITED 1000\\n"\n'
    fi
    printf 'printf "%s passed=1 failed=0\\n"\n' "$MARK"
  } > "$LT/suites/test-$lt_n.sh"
  chmod +x "$LT/suites/test-$lt_n.sh"
done
out_lt="$(env -u CI HOOK_TESTS_ROOT="$LT" HOOK_TESTS_TIMINGS="$LTSTORE" HOOK_TESTS_BUDGET=4 bash "$RUNNER" "$LT/suites" 2>&1)"; code_lt=$?
lt_waited="$(awk 'NR == 1 { print $1 }' "$LTSTORE/suites%2Ftest-waited.sh" 2>/dev/null)"
lt_plain="$(awk 'NR == 1 { print $1 }' "$LTSTORE/suites%2Ftest-plain.sh" 2>/dev/null)"
[ "$code_lt" -eq 0 ] && [ "$lt_waited" = 0 ] \
  && check "#1297 the time a suite waited for its lock is taken off the time recorded for it" ok \
  || check "#1297 the time a suite waited for its lock is taken off the time recorded for it" "exit=$code_lt waited='$lt_waited' store=$(ls "$LTSTORE" | tr '\n' ' ') out=$out_lt"
# shellcheck source=lib/whole-number.sh
. "$DIR/lib/whole-number.sh"
if _wn_got="$(whole_above_zero "$lt_plain")"; then lt_plain="$_wn_got";
  check "#1297 and a suite that did not wait keeps its measured time" ok
else
  check "#1297 and a suite that did not wait keeps its measured time" "plain='$lt_plain'"
fi
case "$out_lt" in *'note: waited 1000s for the suite lock'*) true ;; *) false ;; esac \
  && check "#1297 and the wait is said beside that suite's verdict" ok \
  || check "#1297 and the wait is said beside that suite's verdict" "out=$out_lt"

# ---------------------------------------------------------------------------
# A SUITE THAT RAN BUT COULD NOT MEASURE judged nothing, and did not fail (claude-config#1146).
#
# The secret scan once could not copy the tree it scans and reported a failing scan over "(0
# files)". It now says SUITE-UNMEASURED <why> and exits 3, and the pre push scanner gate reads that
# line as a fault in its own run. The runner reads the same line the same way the lock refusal is
# read: NOT RUN with the reason here, a failure under CI, where a run must never go green without
# measuring (L411, L98).
# ---------------------------------------------------------------------------
UNM_MARK="SUITE""-UNMEASURED"
mk_unmeasured_suite() { # mk_unmeasured_suite <dir> <name> <failed count in its score>
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf %s\\\\n "%s the whole tree could not be copied: tar: x: Cannot stat"\n' "'%s'" "$UNM_MARK"
    printf 'printf %s\\\\n "%s passed=4 failed=%s"\n' "'%s'" "$MARK" "$3"
    printf 'exit %s\n' "$( [ "$3" -eq 0 ] && echo 3 || echo 1 )"
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
UM="$TMPROOT/dir-unmeasured"
mk_suite "$UM" beside 0
mk_unmeasured_suite "$UM" blind 0
out_um="$(env -u CI bash "$RUNNER" "$UM" 2>&1)"; code_um=$?
[ "$code_um" -eq 0 ] \
  && check "#1146 a suite that could not measure does not fail the run here" ok \
  || check "#1146 a suite that could not measure does not fail the run here" "exit=$code_um out=$out_um"
printf '%s\n' "$out_um" | grep -E '^ +NOT RUN +test-blind\.sh.*could not measure.*tar: x: Cannot stat' > /dev/null \
  && check "#1146 and it is reported as NOT RUN, with its reason" ok \
  || check "#1146 and it is reported as NOT RUN, with its reason" "out=$out_um"
printf '%s\n' "$out_um" | grep -E '^ +FAIL +test-blind\.sh' > /dev/null \
  && check "#1146 and never as FAIL" "out=$out_um" || check "#1146 and never as FAIL" ok
printf '%s\n' "$out_um" | grep -E '^ALL 1 SUITES THAT COULD RUN PASSED, and 1 could not run here$' > /dev/null \
  && check "#1146 and the verdict keeps the shape claude-sync reads" ok \
  || check "#1146 and the verdict keeps the shape claude-sync reads" "out=$out_um"
case "$out_um" in
  *"They audit the repository"*) check "#1146 and the summary gives its own reason, not the no repository one" "out=$out_um" ;;
  *"measured nothing"*) check "#1146 and the summary gives its own reason, not the no repository one" ok ;;
  *) check "#1146 and the summary gives its own reason, not the no repository one" "out=$out_um" ;;
esac
out_um2="$(CI=true bash "$RUNNER" "$UM" 2>&1)"; code_um2=$?
[ "$code_um2" -ne 0 ] && printf '%s\n' "$out_um2" | grep -E '^ +FAIL +test-blind\.sh.*could not measure' > /dev/null \
  && check "#1146 under CI a suite that could not measure fails the run, saying so" ok \
  || check "#1146 under CI a suite that could not measure fails the run, saying so" "exit=$code_um2 out=$out_um2"
# Not a way out of being judged: a score with failures in it is judged by the score.
UM3="$TMPROOT/dir-unmeasured-and-failing"
mk_unmeasured_suite "$UM3" blindandbad 2
out_um3="$(env -u CI bash "$RUNNER" "$UM3" 2>&1)"; code_um3=$?
[ "$code_um3" -ne 0 ] && printf '%s\n' "$out_um3" | grep -E '^ +FAIL +test-blindandbad\.sh' > /dev/null \
  && check "#1146 a suite that could not measure and also counts failures still fails" ok \
  || check "#1146 a suite that could not measure and also counts failures still fails" "exit=$code_um3 out=$out_um3"

# ---------------------------------------------------------------------------
# A SUITE STOPPED AT ITS DEADLINE ON AN OVERLOADED MACHINE is UNMEASURED, not FAIL (#1330).
#
# On 2026-10-18 seven suites ran past their deadlines in one full run at a load average of about 30
# on 12 cores, and all seven passed on the recheck. lib/suite-deadline.sh now reads the shared load
# reader when it stops a suite, and on a machine busier than its cores beyond the suite's own share
# it says SUITE-DEADLINE-UNMEASURED <why> instead of FAIL. The runner gives that its own verdict and
# its own count: never ok and never folded into the passes (L98), never FAIL either (L11), and the
# run is not green, because a suite that was stopped verified nothing (L288). Under CI it fails.
# ---------------------------------------------------------------------------
STOP_MARK="SUITE""-DEADLINE-UNMEASURED"
mk_stopped_suite() { # mk_stopped_suite <dir> <name> [an earlier line it printed]
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo ran >> "%s"\n' "$1/$2.runs"
    [ -n "${3:-}" ] && printf 'echo "%s"\n' "$3"
    printf 'echo "STOPPED, UNMEASURED: test-%s.sh ran past its own wall clock of 60s and was stopped"\n' "$2"
    printf 'printf %s\\\\n "%s stopped at its 60s wall clock at a load average of 30.5 on 12 cores"\n' "'%s'" "$STOP_MARK"
    printf 'exit 124\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
SD="$TMPROOT/dir-stopped"
mk_suite "$SD" beside 0
mk_stopped_suite "$SD" starved
out_sd="$(env -u CI HOOK_TESTS_TIMINGS= bash "$RUNNER" "$SD" 2>&1)"; code_sd=$?
[ "$code_sd" -ne 0 ] \
  && check "#1330 a run with a suite stopped under load is not green" ok \
  || check "#1330 a run with a suite stopped under load is not green" "exit=$code_sd out=$out_sd"
printf '%s\n' "$out_sd" | grep -E '^ +UNMEASURED +test-starved\.sh .*load average of 30\.5 on 12 cores' > /dev/null \
  && check "#1330 and that suite's verdict is UNMEASURED, with the load it read" ok \
  || check "#1330 and that suite's verdict is UNMEASURED, with the load it read" "out=$out_sd"
printf '%s\n' "$out_sd" | grep -E '^ +(FAIL|ok|NOT RUN) +test-starved\.sh' > /dev/null \
  && check "#1330 and never FAIL, ok or NOT RUN" "out=$out_sd" \
  || check "#1330 and never FAIL, ok or NOT RUN" ok
printf '%s\n' "$out_sd" | grep -E '^1 SUITE\(S\) UNMEASURED.*: test-starved\.sh$' > /dev/null \
  && check "#1330 and the summary counts it on its own line" ok \
  || check "#1330 and the summary counts it on its own line" "out=$out_sd"
printf '%s\n' "$out_sd" | grep -E '^NO SUITE FAILED, but 1 of 2 SUITES WERE UNMEASURED: test-starved\.sh$' > /dev/null \
  && check "#1330 and the verdict says none failed but one was unmeasured" ok \
  || check "#1330 and the verdict says none failed but one was unmeasured" "out=$out_sd"
printf '%s\n' "$out_sd" | grep -E '^ALL [0-9]+ SUITES|COULD NOT RUN HERE' > /dev/null \
  && check "#1330 and it reads neither as a pass nor as could not run" "out=$out_sd" \
  || check "#1330 and it reads neither as a pass nor as could not run" ok
[ "$(grep -c . "$SD/starved.runs" 2>/dev/null)" = 1 ] \
  && check "#1330 and it is not rechecked as a flake" ok \
  || check "#1330 and it is not rechecked as a flake" "runs=$(grep -c . "$SD/starved.runs" 2>/dev/null)"
out_sd2="$(CI=true HOOK_TESTS_TIMINGS= bash "$RUNNER" "$SD" 2>&1)"; code_sd2=$?
[ "$code_sd2" -ne 0 ] && printf '%s\n' "$out_sd2" | grep -E '^ +FAIL +test-starved\.sh.*unmeasured' > /dev/null \
  && check "#1330 under CI a suite stopped under load fails, saying why" ok \
  || check "#1330 under CI a suite stopped under load fails, saying why" "exit=$code_sd2 out=$out_sd2"
# Not a way out of being judged: a suite that had already failed a check before it was stopped is a
# FAIL, whatever the load.
SD3="$TMPROOT/dir-stopped-and-failing"
mk_stopped_suite "$SD3" starvedbad "FAIL: an earlier check found something"
out_sd3="$(env -u CI HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$SD3" 2>&1)"; code_sd3=$?
[ "$code_sd3" -ne 0 ] && printf '%s\n' "$out_sd3" | grep -E '^ +FAIL +test-starvedbad\.sh' > /dev/null \
  && check "#1330 a suite stopped under load after a failed check is still a FAIL" ok \
  || check "#1330 a suite stopped under load after a failed check is still a FAIL" "exit=$code_sd3 out=$out_sd3"
# A failure elsewhere in the run is reported beside it, never instead of it.
SD4="$TMPROOT/dir-stopped-and-other"
mk_suite "$SD4" broken 1
mk_stopped_suite "$SD4" starvedtoo
out_sd4="$(env -u CI HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$SD4" 2>&1)"; code_sd4=$?
[ "$code_sd4" -ne 0 ] \
  && printf '%s\n' "$out_sd4" | grep -E '^1 of 2 SUITES FAILED: test-broken\.sh$' > /dev/null \
  && printf '%s\n' "$out_sd4" | grep -E '^and 1 SUITE\(S\) WERE UNMEASURED: test-starvedtoo\.sh$' > /dev/null \
  && check "#1330 a failure and an unmeasured suite in one run are each counted" ok \
  || check "#1330 a failure and an unmeasured suite in one run are each counted" "exit=$code_sd4 out=$out_sd4"

# The wiring, end to end (L3): a real suite armed with the real helper, put past its deadline
# through the helper's clock seam, under the runner. The load decides UNMEASURED or FAIL.
SDE="$TMPROOT/dir-stopped-real"
mkdir -p "$SDE"
{
  printf '#!/usr/bin/env bash\n'
  printf '. "%s"\n' "$DIR/lib/suite-deadline.sh"
  printf 'suite_deadline_arm 60 || exit $?\n'
  printf 'out="$(sleep 30)"\n'
  printf 'printf %s\\\\n "%s passed=1 failed=0"\n' "'%s'" "$MARK"
} > "$SDE/test-armed.sh"
chmod +x "$SDE/test-armed.sh"
SDE_BUSY="$TMPROOT/loadavg-sde-busy"; printf '#!/bin/sh\necho 30.5\n' > "$SDE_BUSY"; chmod +x "$SDE_BUSY"
SDE_LOW="$TMPROOT/loadavg-sde-low"; printf '#!/bin/sh\necho 2.5\n' > "$SDE_LOW"; chmod +x "$SDE_LOW"
out_sde="$(env -u CI HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 LOAD_AVERAGE_CMD="$SDE_BUSY" LOAD_AVERAGE_CORES=12 \
  SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05 bash "$RUNNER" "$SDE" 2>&1)"; code_sde=$?
[ "$code_sde" -ne 0 ] && printf '%s\n' "$out_sde" | grep -E '^ +UNMEASURED +test-armed\.sh .*load average of 30\.5 on 12 cores' > /dev/null \
  && check "#1330 a real suite stopped on an overloaded machine reaches the report as UNMEASURED" ok \
  || check "#1330 a real suite stopped on an overloaded machine reaches the report as UNMEASURED" "exit=$code_sde out=$out_sde"
out_sde2="$(env -u CI HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 LOAD_AVERAGE_CMD="$SDE_LOW" LOAD_AVERAGE_CORES=12 \
  SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05 bash "$RUNNER" "$SDE" 2>&1)"; code_sde2=$?
[ "$code_sde2" -ne 0 ] && printf '%s\n' "$out_sde2" | grep -E '^ +FAIL +test-armed\.sh' > /dev/null \
  && printf '%s\n' "$out_sde2" | grep -F 'ran past its own wall clock of 60s' > /dev/null \
  && check "#1330 and the same stop on a quiet machine reaches it as FAIL" ok \
  || check "#1330 and the same stop on a quiet machine reaches it as FAIL" "exit=$code_sde2 out=$out_sde2"

# ---------------------------------------------------------------------------
# HOW BUSY THE MACHINE WAS when a suite failed (claude-config#1083, L356).
#
# On 2026-10-10 one pull reported 32 of 94 suites failing and a rerun minutes later passed them all, on a Mac
# carrying several suite runs, a backup and iCloud. Nothing in the failure said the machine was
# loaded. The load average when the suite finished is printed beside its failure, read through a
# seam so the figure here is set rather than whatever this Mac happens to be doing (L290).
# ---------------------------------------------------------------------------
LA="$TMPROOT/dir-load"
mk_result_suite "$LA" loadfail 3 1 1
LA_CMD="$TMPROOT/loadavg-high"; printf '#!/bin/sh\necho 37.5\n' > "$LA_CMD"; chmod +x "$LA_CMD"
out_la="$(LOAD_AVERAGE_CMD="$LA_CMD" LOAD_AVERAGE_CORES=8 HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$LA" 2>&1)"
printf '%s\n' "$out_la" | grep -E 'load average 37\.5 on 8 cores' > /dev/null \
  && check "#1083 a failing suite carries the load average beside it" ok \
  || check "#1083 a failing suite carries the load average beside it" "out=$out_la"
printf '%s\n' "$out_la" | grep -E 'more than this machine has cores' > /dev/null \
  && check "#1083 and says when the machine was busier than its cores" ok \
  || check "#1083 and says when the machine was busier than its cores" "out=$out_la"
LA_LOW="$TMPROOT/loadavg-low"; printf '#!/bin/sh\necho 1.25\n' > "$LA_LOW"; chmod +x "$LA_LOW"
out_la2="$(LOAD_AVERAGE_CMD="$LA_LOW" LOAD_AVERAGE_CORES=8 HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$LA" 2>&1)"
printf '%s\n' "$out_la2" | grep -E 'load average 1\.25 on 8 cores' > /dev/null \
  && check "#1083 a quiet machine's figure is printed too" ok \
  || check "#1083 a quiet machine's figure is printed too" "out=$out_la2"
case "$out_la2" in
  *"more than this machine has cores"*) check "#1083 and is not called busy" "out=$out_la2" ;;
  *) check "#1083 and is not called busy" ok ;;
esac
# A passing suite carries none, or every line of a green run grows a number nobody needs.
out_la3="$(LOAD_AVERAGE_CMD="$LA_CMD" LOAD_AVERAGE_CORES=8 bash "$RUNNER" "$R" 2>&1)"
case "$out_la3" in
  *"load average"*) check "#1083 a passing suite carries no load average" "out=$out_la3" ;;
  *) check "#1083 a passing suite carries no load average" ok ;;
esac
# Unreadable is said, never printed as a zero (L90).
LA_BAD="$TMPROOT/loadavg-bad"; printf '#!/bin/sh\necho nonsense\n' > "$LA_BAD"; chmod +x "$LA_BAD"
out_la4="$(LOAD_AVERAGE_CMD="$LA_BAD" LOAD_AVERAGE_CORES=8 HOOK_TESTS_FLAKE_RECHECK=0 bash "$RUNNER" "$LA" 2>&1)"
printf '%s\n' "$out_la4" | grep -E 'load average could not be read' > /dev/null \
  && check "#1083 a load average that could not be read is said, not shown as a number" ok \
  || check "#1083 a load average that could not be read is said, not shown as a number" "out=$out_la4"

# ---------------------------------------------------------------------------
# No suite the runner starts can reach a real Claude Code through claude-sync (#828 review, L2).
# `claude-sync status` asks the claude command which model settings.json runs, and finds it on PATH
# when SYNC_CLAUDE_BIN is unset. A suite that forgot to set it (test-sync-stuck-notice.sh did, with
# the real payload behind its clone) started the real binary. The runner points the seam at nothing
# for every suite it starts. Proved with a claude on PATH that records every call: the same status
# reaches it outside the runner (the control) and does not inside it.
# ---------------------------------------------------------------------------
#
# WHICH claude-sync is driven (claude-config#865). It lives at the root of the CHECKOUT, two levels
# above payload/hooks, and is never installed. After a pull the suite runs from the INSTALLED copy in
# ~/.claude/hooks, where two levels up is the home directory, so the control drove a claude-sync
# that does not exist, status never ran, and the control failed with "no call was recorded" while
# the guard beside it passed for the same reason (L159). The checkout that run was handed is in
# RUN_ALL_TESTS_CHECKOUT, the one variable meant for it, so the script is looked for there when this
# copy is not inside one. Where neither holds it, both checks are said to be UNMEASURED here, never
# a red that is about the layout rather than the runner (L411). The checkout a suite's own copy sits
# in is asked of lib/checkout-root.sh (#1567), never counted two folders up (#2623).
# ---------------------------------------------------------------------------
claude_sync_for_suite(){ # claude_sync_for_suite <suite dir> <checkout or empty>: prints the path, or fails
  local here; here="$(bash "$DIR/lib/checkout-root.sh" "$1/.." 2>/dev/null)" || here=""
  if [ -n "$here" ] && [ -f "$here/claude-sync" ]; then printf '%s\n' "$here/claude-sync"; return 0; fi
  if [ -n "$2" ] && [ -f "${2%/}/claude-sync" ]; then printf '%s\n' "${2%/}/claude-sync"; return 0; fi
  return 1
}
# Resolved through cd and pwd -P, as git resolves the checkout the function asks for, so neither a
# TMPDIR ending in a slash nor one reached through a link can make the expected path differ from
# the found one. The fixture checkout is a git repository, which is what checkout-root.sh tests.
CSR="$(cd "$TMPROOT" && pwd -P)/claude-sync-resolve"; mkdir -p "$CSR/home/.claude/hooks" "$CSR/co/payload/hooks"
: > "$CSR/co/claude-sync"
git init -q "$CSR/co" 2>/dev/null
[ "$(claude_sync_for_suite "$CSR/co/payload/hooks" "")" = "$CSR/co/claude-sync" ] \
  && check "#865 a suite in a checkout drives that checkout's claude-sync" ok \
  || check "#865 a suite in a checkout drives that checkout's claude-sync" "got: $(claude_sync_for_suite "$CSR/co/payload/hooks" "")"
[ "$(claude_sync_for_suite "$CSR/home/.claude/hooks" "$CSR/co")" = "$CSR/co/claude-sync" ] \
  && check "#865 an installed suite drives the claude-sync of the checkout it was handed" ok \
  || check "#865 an installed suite drives the claude-sync of the checkout it was handed" "got: $(claude_sync_for_suite "$CSR/home/.claude/hooks" "$CSR/co")"
claude_sync_for_suite "$CSR/home/.claude/hooks" "" >/dev/null \
  && check "#865 an installed suite handed no checkout finds no claude-sync" "it found one" \
  || check "#865 an installed suite handed no checkout finds no claude-sync" ok

CT="$TMPROOT/claude-trap"; mkdir -p "$CT/bin" "$CT/repo/payload" "$CT/cfg"
if SYNC_SCRIPT_REAL="$(claude_sync_for_suite "$DIR" "${RUN_ALL_TESTS_CHECKOUT:-}")"; then
  # It also records the environment status ran it under, which is what #870's write check reads.
  printf '#!/usr/bin/env bash\necho "called: $*" >> "%s/calls"\nenv > "%s/env"\nexit 97\n' "$CT" "$CT" > "$CT/bin/claude"; chmod +x "$CT/bin/claude"
  # The two conditions status needs before it asks claude at all, set here rather than inherited:
  # a shared file naming an effort per model, and a settings.json naming the model.
  printf '{"modelSettings": {"claude-opus-5-5": {"effortLevel": "high"}}}\n' > "$CT/repo/payload/settings.shared.json"
  printf '{"model": "opus"}\n' > "$CT/cfg/settings.json"
  # The fixture's own home (claude-config#870). status reads the launch agents, the clone registry
  # and every other clone's hook suite record from HOME, so with the real one this fixture's output
  # was this Mac's live records (L2, L439), and anything status ever writes beside one of them would
  # land in the real file. A launch agent in the fixture's home names a clone holding a record, so a
  # status run that read this home says so by naming that clone, and one that read the real home
  # does not. Under the temp root on purpose: the clone registry drops temp entries, the launch
  # agents do not. The process table is this Mac's live state too, and status lists stray suite
  # processes from it with their command lines, so it reads an empty table here instead.
  # The launch agents and the register are NAMED, not left to follow HOME (claude-config#1453):
  # CLAUDE_HOME here is not HOME's own .claude, and status under such a home reads neither unless
  # its seam names one, so the fixture's agent is reached through the seam every suite now sets.
  mkdir -p "$CT/fixturehome/Library/LaunchAgents" "$CT/ct-marker-clone" "$CT/tmp" "$CT/scr"
  : > "$CT/ps"
  : > "$CT/ct-marker-clone/claude-sync"
  printf 'outcome=passed\tat=%s\texit=0\n' "$(date +%s)" > "$CT/ct-marker-clone/.hook-tests"
  printf '<plist><dict><key>ProgramArguments</key><array><string>/bin/bash</string><string>%s/ct-marker-clone/claude-sync</string></array></dict></plist>\n' "$CT" \
    > "$CT/fixturehome/Library/LaunchAgents/com.claudesync.ctmarker.plist"
  ct_status='HOME="$CT/fixturehome" TMPDIR="$CT/tmp" SYNC_PS_FIXTURE="$CT/ps" SYNC_LAUNCHAGENTS="$CT/fixturehome/Library/LaunchAgents" SYNC_CLONE_REGISTRY="$CT/fixturehome/.claude-sync-clones" CLAUDE_HOME="$CT/cfg" SYNC_REPO="$CT/repo" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_SCRATCH_ROOT="$CT/scr" PATH="$CT/bin:$PATH" bash "$SYNC_SCRIPT_REAL" status >"$CT/status.out" 2>&1'
  : > "$CT/calls"
  ct_rc=0
  ( unset SYNC_CLAUDE_BIN; CT="$CT" SYNC_SCRIPT_REAL="$SYNC_SCRIPT_REAL" eval "$ct_status" ) || ct_rc=$?
  # On a failure, what status itself said about the model check, so the reason it did not reach
  # the probe is in the report rather than re-derived by hand.
  # status is silent about the model when the shared file names no effort, so an absent section is
  # said as that, rather than as an empty quote.
  # Read by awk alone, never through head or tail after a producer, which a short circuiting
  # consumer can kill under pipefail (L183).
  ct_model="$(awk 'f { print; exit } $0 == "--- the model this Mac runs ---" { f = 1 }' "$CT/status.out" 2>/dev/null)"
  ct_model="${ct_model:0:400}"
  ct_last="$(awk 'END { print }' "$CT/status.out" 2>/dev/null)"; ct_last="${ct_last:0:300}"
  [ -n "$ct_model" ] || ct_model="no model section at all, so it never reached the claude check or the shared file named no effort"
  [ -s "$CT/calls" ] && check "the control: status with no seam set reaches the claude on PATH" ok \
    || check "the control: status with no seam set reaches the claude on PATH" "no call was recorded. status ($SYNC_SCRIPT_REAL) exited $ct_rc; about the model it said: $ct_model; its last line: $ct_last"
  # What that status run read and wrote stays inside the scratch root (claude-config#870). READS:
  # it reported the record of the clone only the fixture's home names, and named no path under the
  # real home once the scratch root and the script's own checkout are taken out of its output (so
  # a TMPDIR inside the home still measures). WRITES: the roots status derives its default write
  # paths from (HOME, CLAUDE_HOME, SYNC_REPO, SYNC_SCRATCH_ROOT, TMPDIR) are read back from the
  # environment the status process itself saw, by the stand in claude it runs, and each must sit
  # under the scratch root, rather than trusted from the assignment above (L188).
  grep -qF "ct-marker-clone, which a background job runs from" "$CT/status.out" \
    && check "#870 the claude probe's status reads the fixture's home, not this Mac's" ok \
    || check "#870 the claude probe's status reads the fixture's home, not this Mac's" "it never named the clone the fixture's launch agent points at, so it read another home. It said: $(awk '/hook suite/' "$CT/status.out" | cut -c1-300)"
  ct_seen="$(cat "$CT/status.out" 2>/dev/null)"
  for ct_strip in "$TMPROOT" "$(cd "$TMPROOT" && pwd -P)" "$(cd "$(dirname "$SYNC_SCRIPT_REAL")" && pwd)" "$(cd "$(dirname "$SYNC_SCRIPT_REAL")" && pwd -P)"; do
    [ -n "$ct_strip" ] && ct_seen="${ct_seen//"$ct_strip"/}"
  done
  case "$ct_seen" in
    *"${HOME%/}/"*) check "#870 the claude probe's status names nothing under the real home" "$(printf '%s\n' "$ct_seen" | grep -F "${HOME%/}/" | cut -c1-300)" ;;
    *) check "#870 the claude probe's status names nothing under the real home" ok ;;
  esac
  ct_env_bad=""
  ct_root_p="$(cd "$TMPROOT" && pwd -P)"
  for ct_var in HOME CLAUDE_HOME SYNC_REPO SYNC_SCRATCH_ROOT TMPDIR; do
    ct_val="$(awk -F= -v k="$ct_var" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$CT/env" 2>/dev/null)"
    ct_val_p="$( [ -n "$ct_val" ] && cd "$ct_val" 2>/dev/null && pwd -P)" || ct_val_p=""
    case "$ct_val_p" in "$ct_root_p"/*) ;; *) ct_env_bad="$ct_env_bad $ct_var=${ct_val:-unset}" ;; esac
  done
  if [ ! -s "$CT/env" ]; then
    check "#870 the home, config, repo, scratch and temp folders the claude probe's status ran with are under the scratch root" "no environment was recorded, so the stand in claude never ran and where status writes is unmeasured"
  elif [ -n "$ct_env_bad" ]; then
    check "#870 the home, config, repo, scratch and temp folders the claude probe's status ran with are under the scratch root" "outside it:$ct_env_bad"
  else
    check "#870 the home, config, repo, scratch and temp folders the claude probe's status ran with are under the scratch root" ok
  fi
  : > "$CT/calls"
  CS="$TMPROOT/dir-claude-trap"; mkdir -p "$CS"
  { printf '#!/usr/bin/env bash\nunset -v _unused\n'
    printf 'CT=%q; SYNC_SCRIPT_REAL=%q\n' "$CT" "$SYNC_SCRIPT_REAL"
    printf '%s || true\n' "$ct_status"
    printf 'echo "passed: 1, failed: 0"\n'; } > "$CS/test-claude-trap.sh"
  chmod +x "$CS/test-claude-trap.sh"
  ( unset SYNC_CLAUDE_BIN; bash "$RUNNER" "$CS" >/dev/null 2>&1 ) || true
  [ -f "$CT/calls" ] && [ ! -s "$CT/calls" ] \
    && check "a suite the runner starts cannot reach a claude command through claude-sync" ok \
    || check "a suite the runner starts cannot reach a claude command through claude-sync" "$(cat "$CT/calls" 2>&1)"
else
  printf '%s %s\n' "$PART_MARK" "the claude-sync seam checks, because there is no claude-sync above $DIR and no checkout was handed in RUN_ALL_TESTS_CHECKOUT"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
