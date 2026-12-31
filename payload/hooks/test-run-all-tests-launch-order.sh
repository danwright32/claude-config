#!/usr/bin/env bash
# Tests that the launch order of a full run does not depend on which lane a suite was given in the
# run before (claude-config#3388).
#
# The runner launches longest first and gives lane 1, the first launch, the largest share of the
# budget. A suite that divides its own work by that share (tests/test-claude-sync.sh,
# tests/test-hang-wait-suites-gate.sh, payload/hooks/test-gates-fail-closed.sh) finishes far sooner
# in lane 1: the sync suite took about 7 minutes there and 23 to 27 outside it on the 18 core Mac.
# The record kept only the last wall clock, so a run that gave it lane 1 recorded it as quick, the
# next run launched it third or sixth and recorded it as slow, and the order alternated across all
# nine runs measured on 2026-11-20 and 21 (#2589).
#
# Every fixture suite here finishes at once, so each one, launched first, measures what a sharding
# suite measures in lane 1: much less than its record from an ordinary lane. The store is
# read back with the runner's own key, so nothing here agrees with a scheme only this file believes in.
#
# What each fixture suite reads as its time is set through HOOK_TESTS_SUITE_SECONDS, never left to the
# clock (claude-config#4116): a suite that does nothing reads 0 or 1 by where a second boundary falls,
# and more at a load average of 100, so a row left to the clock asserts about the machine's load.
#
# Its own file rather than more lines in test-run-all-tests.sh, which #2463 is splitting.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$DIR/run-all-tests.sh"

. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [ "$2" = "ok" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.launch-order.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$TMPROOT'" >&2; exit 2 ;; esac
trap 'rm -rf "$TMPROOT"' EXIT

mk_suite() { # mk_suite <dir> <name> [seconds to sleep]   -- a suite that passes one check
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    [ -n "${3:-}" ] && printf 'sleep %s\n' "$3"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
key() { printf '%s' "suites/test-$1.sh" | sed 's/%/%25/g; s#/#%2F#g'; }   # the runner's suite_key
record() { awk 'NR == 1 { print $1, $2, $3 }' "$1/$(key "$2")" 2>/dev/null; }
order_of() { printf '%s\n' "$1" | sed -n 's/^run-all-tests: launch order: //p' | awk 'END { print }'; }
# reads <root> <name> <seconds>...: what the runner reads as each named suite's time on its next run,
# in place of the clock (HOOK_TESTS_SUITE_SECONDS, claude-config#4116). A fixture suite finishes in
# milliseconds, but on a loaded machine it can read a whole second, so a row that left its time to the
# clock was asserting about the machine's load (L290).
reads() {
  local r="$1"; shift
  mkdir -p "$r/seconds"
  while [ "$#" -ge 2 ]; do printf '%s\n' "$2" > "$r/seconds/$(key "$1")"; shift 2; done
}
# Four suites against four lanes at a budget of 8, so lane 1 is granted 4 slots and the others 2, 1
# and 1. Every run keeps out of the real cache, the flaky output store and this Mac's full suite slot.
run_fixture() { # run_fixture <root> <store> [budget] [jobs]
  mkdir -p "$1/seconds"
  env -u HOOK_TESTS_BUDGET -u HOOK_TESTS_JOBS HOOK_TESTS_ROOT="$1" HOOK_TESTS_TIMINGS="$2" \
    HOOK_TESTS_SUITE_SECONDS="$1/seconds" \
    HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 HOOK_TESTS_BUDGET="${3:-8}" HOOK_TESTS_JOBS="${4:-4}" \
    bash "$RUNNER" "$1/suites" 2>&1
}
# record_after <root> <store> <name> [budget] [jobs]: runs the fixture once, then prints <name>'s
# record, or says the run printed no launch order naming it. Several rows expect the record they
# seeded, which a runner that refused or crashed before writing anything also leaves (L98).
record_after() {
  local out code
  out="$(run_fixture "$1" "$2" "${4:-8}" "${5:-4}")"; code=$?
  case " $(order_of "$out") " in
    *" test-$3.sh "*) record "$2" "$3" ;;
    *) printf 'the run printed no launch order naming test-%s.sh (exit %s)' "$3" "$code" ;;
  esac
}

# ---------------------------------------------------------------------------
# The order holds still across runs (the issue's own done line).
# ---------------------------------------------------------------------------
# `lead` is seeded at 5 seconds in an ordinary lane, `runnerup` at 3 (records this file writes, not
# measured). `runnerup` is the larger
# FILE, so a runner whose records all read 0 after one quick run orders by size and puts it first:
# that is the flip, reproduced without a minute of real waiting.
FX="$TMPROOT/flip"
ST="$TMPROOT/flip-store"
mkdir -p "$ST"
for n in lead runnerup q1 q2; do mk_suite "$FX/suites" "$n"; done
printf '# %s\n' "$(head -c 400 /dev/zero | tr '\0' 'x')" >> "$FX/suites/test-runnerup.sh"
printf '5 1 1\n' > "$ST/$(key lead)"
printf '3 1 1\n' > "$ST/$(key runnerup)"
printf '0 1 1\n' > "$ST/$(key q1)"
printf '0 1 1\n' > "$ST/$(key q2)"
# Each of them reads 0 seconds on every run, as a suite that does nothing does on a quiet machine, so
# the back to back row below is about the runner and never about how busy the machine was.
reads "$FX" lead 0 runnerup 0 q1 0 q2 0

out_a="$(run_fixture "$FX" "$ST")"; code_a=$?
order_a="$(order_of "$out_a")"
# The control: the seeded records are read as measurements, so the first run leads with `lead`.
# Without it, every check below could pass on a runner that ignored the store (L159).
[ "$code_a" -eq 0 ] && case "$order_a" in "test-lead.sh "*) true ;; *) false ;; esac \
  && check "the control: the first run leads with the suite recorded slowest" ok \
  || check "the control: the first run leads with the suite recorded slowest" "exit=$code_a order='$order_a' out=$out_a"

out_b="$(run_fixture "$FX" "$ST")"; code_b=$?
order_b="$(order_of "$out_b")"
case "$order_b" in
  "test-lead.sh "*) check "#3388 a suite that ran quickly in lane 1 still leads the next run" ok ;;
  *) check "#3388 a suite that ran quickly in lane 1 still leads the next run" "order was '$order_b', after '$order_a'; lead's record now reads '$(record "$ST" lead)'" ;;
esac
out_c="$(run_fixture "$FX" "$ST")"
order_c="$(order_of "$out_c")"
[ -n "$order_b" ] && [ "$order_c" = "$order_b" ] \
  && check "#3388 and two runs back to back of an unchanged tree launch in the same order" ok \
  || check "#3388 and two runs back to back of an unchanged tree launch in the same order" "'$order_b' then '$order_c'"

# The record keeps the share its figure was measured at, so a lane 1 time is never read as one from
# an ordinary lane. Five seconds at one slot (seeded above, not measured), then under a second at
# four slots: four slots cannot
# make a suite more than four times quicker, so its time at one slot is at most 4 seconds (the
# measurement rounds down, so one second more than it read), and that is what is kept, with its
# share still 1. A runner keeping the last wall clock writes '0 1 4'.
case "$(record "$ST" lead)" in
  '4 1 1') check "#3388 lead's record keeps its one slot time, bounded by what four slots measured" ok ;;
  *) check "#3388 lead's record keeps its one slot time, bounded by what four slots measured" "it reads '$(record "$ST" lead)', expected '4 1 1'" ;;
esac

# And the run that led correctly says nothing about it. The check that names a wrong lead judged
# THIS run's wall clock, so a lead that finished quickly because it had lane 1 was named as wrong on
# every run that got the order right (L11, L36).
case "$out_a$out_b" in
  *"launched first is not the one"*) check "#3388 a lead that finished quickly in lane 1 is not reported as the wrong lead" "out=$out_a $out_b" ;;
  *) [ -n "$order_a" ] && [ -n "$order_b" ] \
       && check "#3388 a lead that finished quickly in lane 1 is not reported as the wrong lead" ok \
       || check "#3388 a lead that finished quickly in lane 1 is not reported as the wrong lead" "a run printed no launch order, so nothing was said about it: first '$order_a', second '$order_b'" ;;
esac

# ---------------------------------------------------------------------------
# Suites the clock cannot tell apart launch in name order, however their records lean.
# ---------------------------------------------------------------------------
# A suite's time is whole seconds read off the clock at each end of its run, so one that takes a
# fraction of a second reads 0 or 1 by where a second boundary falls, and each run writes the record
# the next run sorts by (claude-config#3674). Planted here rather than left to the clock: records
# this file writes, not measured, set before each run because every run rewrites them. Five such
# suites rather than two, so a runner settling their ties at random matches name order by chance
# once in 120 runs, not once in 2.
FX5="$TMPROOT/near-zero"
ST5="$TMPROOT/near-zero-store"
mkdir -p "$ST5"
for n in lead runnerup q1 q2 q3 q4 q5; do mk_suite "$FX5/suites" "$n"; done
printf '# %s\n' "$(head -c 400 /dev/zero | tr '\0' 'x')" >> "$FX5/suites/test-runnerup.sh"
near_zero_run() { # near_zero_run <runnerup> <q1> <q2> <q3> <q4> <q5> -> the launch order
  local n
  printf '5 1 1\n' > "$ST5/$(key lead)"
  printf '%s 1 1\n' "$1" > "$ST5/$(key runnerup)"; shift
  for n in q1 q2 q3 q4 q5; do printf '%s 1 1\n' "$1" > "$ST5/$(key "$n")"; shift; done
  order_of "$(run_fixture "$FX5" "$ST5")"
}
NZ_NAMES="test-lead.sh test-q1.sh test-q2.sh test-q3.sh test-q4.sh test-q5.sh test-runnerup.sh"
order_n1="$(near_zero_run 3 1 0 1 0 1)"
order_n2="$(near_zero_run 3 0 1 0 1 0)"
order_n3="$(near_zero_run 3 0 0 0 0 0)"
[ "$order_n1" = "$NZ_NAMES" ] && [ "$order_n2" = "$NZ_NAMES" ] && [ "$order_n3" = "$NZ_NAMES" ] \
  && check "#3674 suites recorded at 0 and 1 seconds launch in name order, whichever of them reads 1" ok \
  || check "#3674 suites recorded at 0 and 1 seconds launch in name order, whichever of them reads 1" "'$order_n1', '$order_n2', '$order_n3', expected '$NZ_NAMES' each time"
order_n4="$(near_zero_run 3 1 0 2 1 0)"
[ "$order_n4" = "test-lead.sh test-q1.sh test-q2.sh test-q4.sh test-q5.sh test-q3.sh test-runnerup.sh" ] \
  && check "#3674 a suite recorded at 2 seconds is told apart from suites at 0 and 1, and launches after them" ok \
  || check "#3674 a suite recorded at 2 seconds is told apart from suites at 0 and 1, and launches after them" "order was '$order_n4'"
order_n5="$(near_zero_run 3 0 0 0 0 9)"
[ "$order_n5" = "test-q5.sh test-q1.sh test-q2.sh test-q3.sh test-q4.sh test-runnerup.sh test-lead.sh" ] \
  && check "#3674 a suite whose record rises to 9 seconds launches first" ok \
  || check "#3674 a suite whose record rises to 9 seconds launches first" "order was '$order_n5'"

# The check naming a wrong lead compares at the same resolution as the launch order, or it names a
# correct lead as wrong whenever another suite read 1 against its 0. `q1` is the larger file, so it
# leads its tie with `q2`; `q2` leaves no result line, so its figure stays the 1 its record holds,
# while `q1` reads 0 seconds, set and never left to the clock: on a reading of 1, a runner whose
# warning compared raw seconds would see 1 against 1, say nothing, and pass this row.
FX6="$TMPROOT/near-zero-lead"
ST6="$TMPROOT/near-zero-lead-store"
mkdir -p "$ST6" "$FX6/suites"
mk_suite "$FX6/suites" q1
printf '# %s\n' "$(head -c 400 /dev/zero | tr '\0' 'x')" >> "$FX6/suites/test-q1.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FX6/suites/test-q2.sh"; chmod +x "$FX6/suites/test-q2.sh"
printf '0 1 1\n' > "$ST6/$(key q1)"
printf '1 1 1\n' > "$ST6/$(key q2)"
reads "$FX6" q1 0
out_n6="$(run_fixture "$FX6" "$ST6" 2 2)"
case "$(order_of "$out_n6"):$out_n6" in
  *"launched first is not the one"*) check "#3674 a lead recorded at 0 against a suite at 1 is not reported as the wrong lead" "out=$out_n6" ;;
  "test-q1.sh test-q2.sh:"*) check "#3674 a lead recorded at 0 against a suite at 1 is not reported as the wrong lead" ok ;;
  *) check "#3674 a lead recorded at 0 against a suite at 1 is not reported as the wrong lead" "the larger file did not lead its tie: order was '$(order_of "$out_n6")'" ;;
esac

# ---------------------------------------------------------------------------
# A figure that is provably stale is brought down, so a suite that really got faster gives lane 1 up.
# ---------------------------------------------------------------------------
# Without the bound a suite holding lane 1 could never be measured anywhere else, and a figure from
# before it got quicker would keep lane 1 for it for good.
FX2="$TMPROOT/stale"
ST2="$TMPROOT/stale-store"
mkdir -p "$ST2"
for n in lead runnerup q1 q2; do mk_suite "$FX2/suites" "$n"; done
printf '50 1 1\n' > "$ST2/$(key lead)"
printf '3 1 1\n' > "$ST2/$(key runnerup)"
reads "$FX2" lead 0
r="$(record_after "$FX2" "$ST2" lead)"
# 4 from a reading of 0 seconds at four slots: far below 50, which is what a runner without the
# ceiling keeps.
case "$r" in
  '4 1 1') check "#3388 a figure four slots prove too high is brought down to what they allow" ok ;;
  *) check "#3388 a figure four slots prove too high is brought down to what they allow" "it reads '$r', expected '4 1 1'" ;;
esac

# ---------------------------------------------------------------------------
# A suite that got slower even with the larger share raises its figure.
# ---------------------------------------------------------------------------
# More of the machine never makes a suite slower, so a time at four slots is also a floor for its
# time at one. A reading of whole seconds can be one more than the time it reads (claude-config#4116),
# so the floor is the reading less one second: 3 seconds at four slots raises a figure of 0 to 2
# (the reading and the figure are both set here, not measured).
FX3="$TMPROOT/slower"
ST3="$TMPROOT/slower-store"
mkdir -p "$ST3"
mk_suite "$FX3/suites" only
printf '0 1 1\n' > "$ST3/$(key only)"
reads "$FX3" only 3
r="$(record_after "$FX3" "$ST3" only 4 4)"
case "$r" in
  '2 1 1') check "#3388 a suite slower at four slots than its one slot figure raises that figure" ok ;;
  *) check "#3388 a suite slower at four slots than its one slot figure raises that figure" "it reads '$r', expected '2 1 1'" ;;
esac
# And a reading one second above the figure at the larger share raises nothing: it is what a suite
# taking between one and two seconds reads on one run in two, with no change in the suite at all.
# A runner whose floor is the reading itself writes '2 1 1'.
printf '1 1 1\n' > "$ST3/$(key only)"
reads "$FX3" only 2
r="$(record_after "$FX3" "$ST3" only 4 4)"
case "$r" in
  '1 1 1') check "#4116 a reading one second above the figure at a larger share does not raise it" ok ;;
  *) check "#4116 a reading one second above the figure at a larger share does not raise it" "it reads '$r', expected '1 1 1'" ;;
esac

# ---------------------------------------------------------------------------
# A measurement at a smaller share than the figure's replaces it.
# ---------------------------------------------------------------------------
# One suite alone is granted the whole budget, so a budget of 4 measures it at four slots, which is
# closer to an ordinary lane than the eight its record was measured at.
FX4="$TMPROOT/smaller"
ST4="$TMPROOT/smaller-store"
mkdir -p "$ST4"
mk_suite "$FX4/suites" only
printf '50 1 8\n' > "$ST4/$(key only)"
reads "$FX4" only 0
r="$(record_after "$FX4" "$ST4" only 4 4)"
# Its own reading, 0 seconds, at share 4: never the 50 seeded above, which is not measured.
case "$r" in
  '0 1 4') check "#3388 a measurement at a smaller share replaces a figure from a larger one" ok ;;
  *) check "#3388 a measurement at a smaller share replaces a figure from a larger one" "it reads '$r', expected '0 1 4'" ;;
esac
# Within one second of the figure, the smaller share is kept and the seconds are not: 1 second at
# eight slots read as 0 at four is the same time read off a whole second clock (both set here, not
# measured). A runner replacing the figure writes '0 1 4'.
printf '1 1 8\n' > "$ST4/$(key only)"
r="$(record_after "$FX4" "$ST4" only 4 4)"
case "$r" in
  '1 1 4') check "#4116 a reading within one second at a smaller share keeps the figure and takes the share" ok ;;
  *) check "#4116 a reading within one second at a smaller share keeps the figure and takes the share" "it reads '$r', expected '1 1 4'" ;;
esac

# A record written before the share was kept has no third field, so nothing says what share its
# seconds were measured at. It is replaced by the next measurement, the way every record was before
# (L255): a reader refusing it would make the first run after this ships a cold start.
printf '50 1\n' > "$ST4/$(key only)"
r="$(record_after "$FX4" "$ST4" only 4 4)"
case "$r" in
  '0 1 4') check "#3388 a record with no share is replaced by the next measurement and its share" ok ;;
  *) check "#3388 a record with no share is replaced by the next measurement and its share" "it reads '$r', expected '0 1 4'" ;;
esac

printf '1200 3 1\n' > "$ST4/$(key only)"
reads "$FX4" only 149
r="$(record_after "$FX4" "$ST4" only 4 4)"
case "$r" in
  '149 1 4') check "#5664 a suite with fewer checks than its record is recorded at its own time, not the old file's" ok ;;
  *) check "#5664 a suite with fewer checks than its record is recorded at its own time, not the old file's" "it reads '$r', expected '149 1 4'" ;;
esac
FX8="$TMPROOT/fewer-not-clean"
ST8="$TMPROOT/fewer-not-clean-store"
mkdir -p "$ST8" "$FX8/suites"
fewer_run() {
  { printf '#!/usr/bin/env bash\n'; cat; } > "$FX8/suites/test-only.sh"
  chmod +x "$FX8/suites/test-only.sh"
  printf '1200 3 1 -\n' > "$ST8/$(key only)"
  reads "$FX8" only 149
  record_after "$FX8" "$ST8" only 4 4
}
fewer_clean="$(fewer_run <<'SUITE'
echo "SUITE-RESULT passed=1 failed=0"
SUITE
)"
fewer_failed="$(fewer_run <<'SUITE'
echo "FAIL: one"
echo "SUITE-RESULT passed=1 failed=1"
exit 1
SUITE
)"
fewer_exit="$(fewer_run <<'SUITE'
echo "SUITE-RESULT passed=2 failed=0"
exit 1
SUITE
)"
fewer_part="$(fewer_run <<'SUITE'
echo "SUITE-PART-UNMEASURED a case this Mac could not run"
echo "SUITE-RESULT passed=2 failed=0"
SUITE
)"
[ "$fewer_clean" = '149 1 4' ] \
  && check "#5664 the control: the same fixture, clean with fewer checks, is recorded at its own time" ok \
  || check "#5664 the control: the same fixture, clean with fewer checks, is recorded at its own time" "it reads '$fewer_clean', expected '149 1 4'"
[ "$fewer_failed" = '600 3 1' ] \
  && check "#5664 a run that failed with fewer checks does not replace the one slot figure" ok \
  || check "#5664 a run that failed with fewer checks does not replace the one slot figure" "it reads '$fewer_failed', expected '600 3 1'"
[ "$fewer_exit" = '600 3 1' ] \
  && check "#5664 nor does one that exited 1 with no failure counted" ok \
  || check "#5664 nor does one that exited 1 with no failure counted" "it reads '$fewer_exit', expected '600 3 1'"
[ "$fewer_part" = '600 3 1' ] \
  && check "#5664 nor does a pass with a part unmeasured" ok \
  || check "#5664 nor does a pass with a part unmeasured" "it reads '$fewer_part', expected '600 3 1'"
printf '1200 3 1\n' > "$ST8/$(key only)"
printf '#!/usr/bin/env bash\necho "FAIL: one"\necho "SUITE-RESULT passed=1 failed=1"\nexit 1\n' > "$FX8/suites/test-only.sh"
record_after "$FX8" "$ST8" only 4 4 > /dev/null
printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=2 failed=0"\n' > "$FX8/suites/test-only.sh"
r="$(record_after "$FX8" "$ST8" only 4 4)"
case "$r" in
  '149 2 4') check "#5664 a clean run with fewer checks is recorded at its own time after a failed run counted as few" ok ;;
  *) check "#5664 a clean run with fewer checks is recorded at its own time after a failed run counted as few" "it reads '$r', expected '149 2 4'" ;;
esac
printf '1200 1 1\n' > "$ST4/$(key only)"
r="$(record_after "$FX4" "$ST4" only 4 4)"
case "$r" in
  '600 1 1') check "#5664 a suite with the checks its record counts keeps its figure at one slot, lowered only to the most this run proves it takes there" ok ;;
  *) check "#5664 a suite with the checks its record counts keeps its figure at one slot, lowered only to the most this run proves it takes there" "it reads '$r', expected '600 1 1'" ;;
esac

# ---------------------------------------------------------------------------
# A reading within one second of the figure at the same share leaves it alone (claude-config#4116).
# ---------------------------------------------------------------------------
# A suite's time is whole seconds read off the clock at each end of its run, so a reading can be one
# more or one less than the time it reads, and a suite taking 1.0 to 1.9 seconds reads 1 or 2 by
# where a second boundary falls. Every reading here is set, not measured. One suite alone, so it is
# granted the whole budget of 4 on every run and every reading is at the figure's own share.
FX7="$TMPROOT/hold"
ST7="$TMPROOT/hold-store"
mkdir -p "$ST7"
mk_suite "$FX7/suites" only
hold_run() { # hold_run <stored seconds> <reading> -> the record afterwards
  printf '%s 1 4\n' "$1" > "$ST7/$(key only)"
  reads "$FX7" only "$2"
  record_after "$FX7" "$ST7" only 4 4
}
h_up="$(hold_run 1 2)"; h_down="$(hold_run 2 1)"
[ "$h_up" = '1 1 4' ] && [ "$h_down" = '2 1 4' ] \
  && check "#4116 a reading one second above or below the figure at the same share leaves it alone" ok \
  || check "#4116 a reading one second above or below the figure at the same share leaves it alone" "1 then a reading of 2 left '$h_up', 2 then a reading of 1 left '$h_down', expected '1 1 4' and '2 1 4'"
# The control: a figure that held for every reading would pass the row above. Two seconds away is
# more than the clock's error, so the reading replaces the figure, upward and downward.
h_rise="$(hold_run 1 3)"; h_fall="$(hold_run 3 1)"
[ "$h_rise" = '3 1 4' ] && [ "$h_fall" = '1 1 4' ] \
  && check "#4116 a reading two seconds from the figure replaces it, either way" ok \
  || check "#4116 a reading two seconds from the figure replaces it, either way" "1 then a reading of 3 left '$h_rise', 3 then a reading of 1 left '$h_fall', expected '3 1 4' and '1 1 4'"

# The issue's own case, with the readings set: `s` takes between one and two seconds and reads 1 or
# 2, `q` takes under a second and reads 0 or 1, the two files are the same size and `s` loses a tie
# by its path. Two suites at a budget of 8 are granted 4 slots each, so every reading is at the same
# share. The first run has no records and goes by size and path; every run after it must launch the
# same way, whichever reading `s` got first. A runner replacing the figure flips on every run.
FX8="$TMPROOT/one-to-two"
ST8="$TMPROOT/one-to-two-store"
mk_suite "$FX8/suites" q
mk_suite "$FX8/suites" s
# Every run, the first included, must print an order naming both suites: runs that all print nothing
# agree with each other, and a row comparing only them passes on a runner that never launched a thing.
same_order_after_first() { # same_order_after_first <q,s reading>... -> empty when every run names both and runs 2 on agree
  local pair first="" out code o n=0 seen=""
  rm -rf "$ST8"; mkdir -p "$ST8"
  for pair in "$@"; do
    reads "$FX8" q "${pair%,*}" s "${pair#*,}"
    out="$(run_fixture "$FX8" "$ST8")"; code=$?
    o="$(order_of "$out")"
    n=$((n + 1)); seen="$seen [$o]"
    [ -n "$o" ] || { printf 'run %s printed no launch order (exit %s)' "$n" "$code"; return 0; }
    case " $o " in *" test-q.sh "*) ;; *) o="" ;; esac
    case " $o " in *" test-s.sh "*) ;; *) o="" ;; esac
    [ -n "$o" ] || { printf 'run %s printed a launch order that does not name both test-q.sh and test-s.sh:%s' "$n" "$seen"; return 0; }
    [ "$n" -ge 2 ] || continue
    [ -n "$first" ] || first="$o"
    [ "$o" = "$first" ] || { printf 'the order changed between runs:%s' "$seen"; return 0; }
  done
}
o_from2="$(same_order_after_first 1,2 0,1 1,2 0,1 1,2 0,1 1,1 0,2)"
o_from1="$(same_order_after_first 0,1 1,2 0,1 1,2 0,1 1,2 1,1 0,2)"
[ -z "$o_from2" ] && [ -z "$o_from1" ] \
  && check "#4116 a suite taking between one and two seconds launches in the same place on every run" ok \
  || check "#4116 a suite taking between one and two seconds launches in the same place on every run" "first read 2: ${o_from2:-steady}; first read 1: ${o_from1:-steady}"

# The seam refuses a reading it cannot read rather than timing that suite by the clock, which would
# turn a row meant to be load proof back into one about the machine's load without a word (L50).
printf 'soon\n' > "$FX8/seconds/$(key q)"
out_bad="$(run_fixture "$FX8" "$ST8")"; code_bad=$?
case "$code_bad:$out_bad" in
  1:*"not a whole number of seconds"*) check "#4116 a set reading that is not whole seconds is refused, not replaced by the clock" ok ;;
  *) check "#4116 a set reading that is not whole seconds is refused, not replaced by the clock" "exit=$code_bad out=$out_bad" ;;
esac
out_nodir="$(env HOOK_TESTS_ROOT="$FX8" HOOK_TESTS_TIMINGS="$ST8" HOOK_TESTS_SUITE_SECONDS="$FX8/no-such-dir" \
  HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 HOOK_TESTS_BUDGET=2 HOOK_TESTS_JOBS=2 bash "$RUNNER" "$FX8/suites" 2>&1)"; code_nodir=$?
case "$code_nodir:$out_nodir" in
  1:*"is not a directory"*) check "#4116 a set reading folder that is not there is refused" ok ;;
  *) check "#4116 a set reading folder that is not there is refused" "exit=$code_nodir out=$out_nodir" ;;
esac

FX9="$TMPROOT/quick-first"
ST9="$TMPROOT/quick-first-store"
NOW9=2000000000
DAY=86400
QF_SEED="big:100 mid:60 long1:40 long2:30 q16:16 q15:15 q3:3 q0:0"
mkdir -p "$FX9/suites"
for n in big mid long1 long2 q16 q15 q3 q0 unmeasured; do
  mk_suite "$FX9/suites" "$n"
  printf 'printf "%%s\\n" "${HOOK_TESTS_SLOTS:-unset}" > "$(dirname "$0")/%s.slots"\n' "$n" >> "$FX9/suites/test-$n.sh"
done
failed_store() { printf '%s/.failed-lately' "$1"; }
failed_at() { # failed_at <store> <name> <days ago>...
  local st n d
  st="$(failed_store "$1")"; n="$2"; shift 2
  mkdir -p "$st"
  for d in "$@"; do : > "$st/$(( NOW9 - d * DAY )).$RANDOM.$(key "$n")"; done
}
failures_kept() { find "$(failed_store "$1")" -type f -name "*.$(key "$2")" 2>/dev/null | grep -c . || true; }
seed9() { # seed9 -> a fresh store holding QF_SEED
  local pair
  rm -rf "$ST9"; mkdir -p "$ST9"
  for pair in $QF_SEED; do
    printf '%s 1 1\n' "${pair#*:}" > "$ST9/$(key "${pair%:*}")"
    reads "$FX9" "${pair%:*}" "${pair#*:}"
  done
}
run9() { HOOK_TESTS_NOW="$NOW9" run_fixture "$FX9" "$ST9" 8 "${1:-4}"; }
names() { local n out=""; for n in "$@"; do out="$out${out:+ }test-$n.sh"; done; printf '%s' "$out"; }
expect_order() { # expect_order <row> <what the run printed> <name>...
  local row="$1" got want
  got="$(order_of "$2")"; shift 2
  want="$(names "$@")"
  [ "$got" = "$want" ] && check "$row" ok || check "$row" "order was '$got', expected '$want'"
}

seed9
out="$(run9)"; code=$?
expect_order "#5892 the longest suite leads, then every suite of 15 seconds or less, shortest first, then the rest longest first and the unmeasured last" \
  "$out" big q0 q3 q15 mid long1 long2 q16 unmeasured
check "#5892 and every suite still runs" "$([ "$code" -eq 0 ] && grep -qx 'ALL 9 SUITES PASSED' <<< "$out" && echo ok || echo "exit=$code out=$out")"
check "#5892 the longest suite holds the largest share of the budget, not a quick one" \
  "$([ "$(cat "$FX9/suites/big.slots" 2>/dev/null)" = 4 ] && echo ok || echo "big was granted '$(cat "$FX9/suites/big.slots" 2>/dev/null)' of 8")"
case "$out" in
  *"launched first is not the one"*) check "#5892 and a run ordered this way is not reported as led by the wrong suite" "out=$out" ;;
  *) check "#5892 and a run ordered this way is not reported as led by the wrong suite" ok ;;
esac

seed9
out="$(run9 1)"
expect_order "#5892 with one suite at a time there is no share to keep, so the quick ones go before the longest" \
  "$out" q0 q3 q15 big mid long1 long2 q16 unmeasured
case "$out" in
  *"launched first is not the one"*) check "#5892 and that run is not reported as led by the wrong suite" "out=$out" ;;
  *) check "#5892 and that run is not reported as led by the wrong suite" ok ;;
esac

seed9; failed_at "$ST9" long2 1 2; failed_at "$ST9" long1 1 2 3; failed_at "$ST9" q15 1; failed_at "$ST9" mid 1; failed_at "$ST9" unmeasured 1 2
out="$(run9)"
expect_order "#5892 a quick suite that failed lately goes first, then long ones that failed twice or more, most failures first; one failure moves no long suite and a suite with no time stays last" \
  "$out" big q15 long1 long2 q0 q3 mid q16 unmeasured

seed9; failed_at "$ST9" long2 15 16 17; failed_at "$ST9" q15 15; failed_at "$ST9" long1 1 15
out="$(run9)"
expect_order "#5892 a failure older than 14 days no longer moves a suite" "$out" big q0 q3 q15 mid long1 long2 q16 unmeasured

seed9; printf 'not a folder\n' > "$(failed_store "$ST9")"
out="$(run9)"; code=$?
expect_order "#5892 a record of failures that cannot be read means longest first throughout" "$out" big mid long1 long2 q16 q15 q3 q0 unmeasured
check "#5892 and does not fail the run" "$([ "$code" -eq 0 ] && echo ok || echo "exit=$code out=$out")"
case "$out" in
  *"$(failed_store "$ST9")"*"could not be read"*"longest first"*) check "#5892 and is said" ok ;;
  *) check "#5892 and is said" "out=$out" ;;
esac

rm -rf "$ST9"; mkdir -p "$ST9"; failed_at "$ST9" q3 1 2 3
size_order="$(names $(for n in big mid long1 long2 q16 q15 q3 q0 unmeasured; do printf '%s %s\n' "$(wc -c < "$FX9/suites/test-$n.sh" | tr -d ' ')" "$n"; done | sort -k1,1nr -k2,2 | awk '{ print $2 }'))"
out="$(run9)"
check "#5892 a machine with no timing records keeps its order by file size, whatever has failed" \
  "$([ "$(order_of "$out")" = "$size_order" ] && echo ok || echo "order was '$(order_of "$out")', expected '$size_order'")"

FX10="$TMPROOT/failures"
ST10="$TMPROOT/failures-store"
mkdir -p "$ST10" "$FX10/suites"
mk_suite "$FX10/suites" passes
printf '#!/usr/bin/env bash\necho "FAIL: one"\necho "SUITE-RESULT passed=1 failed=1"\nexit 1\n' > "$FX10/suites/test-fails.sh"
printf '#!/usr/bin/env bash\nif [ -e "%s" ]; then echo "SUITE-RESULT passed=1 failed=0"; exit 0; fi\n: > "%s"\necho "FAIL: once"\necho "SUITE-RESULT passed=0 failed=1"\nexit 1\n' \
  "$FX10/flaked" "$FX10/flaked" > "$FX10/suites/test-flakes.sh"
chmod +x "$FX10/suites"/*.sh
out="$(HOOK_TESTS_NOW="$NOW9" HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$FX10" "$ST10")"; code=$?
got="fails $(failures_kept "$ST10" fails), flakes $(failures_kept "$ST10" flakes), passes $(failures_kept "$ST10" passes)"
check "#5892 a run records one failure for each suite that failed its first run, a flaky one too, and none for a suite that passed" \
  "$([ "$code" -eq 1 ] && [ "$got" = "fails 1, flakes 1, passes 0" ] && echo ok || echo "exit=$code, kept: $got, out=$out")"
record_left="$(ls "$ST10" | tr '\n' ' ')"
check "#5892 and the failures sit apart from the timing records, whose names stay one per suite" \
  "$([ "$record_left" = "$(key fails) $(key flakes) $(key passes) " ] && echo ok || echo "the store lists: $record_left")"

failed_at "$ST10" fails 1 2 3 4 5 6 7 8 9 10 11 12; failed_at "$ST10" passes 3 20 30
HOOK_TESTS_NOW="$NOW9" HOOK_TESTS_FLAKE_RECHECK=0 run_fixture "$FX10" "$ST10" > /dev/null
oldest="$(find "$(failed_store "$ST10")" -type f -name "*.$(key fails)" | sed 's#.*/##; s/\..*//' | sort -n | awk 'NR == 1')"
check "#5892 no more than the newest 10 failures of a suite are kept" \
  "$([ "$(failures_kept "$ST10" fails)" -eq 10 ] && [ "${oldest:-0}" -eq $(( NOW9 - 8 * DAY )) ] && echo ok || echo "$(failures_kept "$ST10" fails) kept, the oldest $(( (NOW9 - ${oldest:-0}) / DAY )) days old")"
check "#5892 and one past 14 days is removed, beside a newer one that stays" \
  "$([ "$(failures_kept "$ST10" passes)" -eq 1 ] && echo ok || echo "$(failures_kept "$ST10" passes) kept")"

rm -rf "$ST10"; mkdir -p "$ST10"
HOOK_TESTS_NOW="$NOW9" HOOK_TESTS_FLAKE_RECHECK=0 run_fixture "$FX10" "$ST10" > "$TMPROOT/both-a" & both_a=$!
HOOK_TESTS_NOW="$NOW9" HOOK_TESTS_FLAKE_RECHECK=0 run_fixture "$FX10" "$ST10" > "$TMPROOT/both-b" & both_b=$!
wait "$both_a" "$both_b"
check "#5892 two runs writing at once each leave their failure" \
  "$([ "$(failures_kept "$ST10" fails)" -eq 2 ] && echo ok || echo "$(failures_kept "$ST10" fails) kept: $(cat "$TMPROOT/both-a" "$TMPROOT/both-b")")"

rm -rf "$ST10"; mkdir -p "$ST10"; printf 'not a folder\n' > "$(failed_store "$ST10")"
out="$(HOOK_TESTS_NOW="$NOW9" HOOK_TESTS_FLAKE_RECHECK=0 run_fixture "$FX10" "$ST10")"; code=$?
check "#5892 a failure that could not be recorded is said, and the run's verdict is what it was" \
  "$([ "$code" -eq 1 ] && grep -q "could not be recorded in $(failed_store "$ST10")" <<< "$out" && grep -q '^1 of 3 SUITES FAILED: test-fails.sh$' <<< "$out" && echo ok || echo "exit=$code out=$out")"

FX11="$TMPROOT/ten-long"
ST11="$TMPROOT/ten-long-store"
mkdir -p "$ST11"
mk_suite "$FX11/suites" lead; printf '500 1 1\n' > "$ST11/$(key lead)"
want11="lead"
for n in 01 02 03 04 05 06 07 08 09 10 11 12; do
  mk_suite "$FX11/suites" "often$n"; printf '%s 1 1\n' "$(( 100 + 10#$n ))" > "$ST11/$(key "often$n")"
  failed_at "$ST11" "often$n" 1 2
  [ "$n" -gt 10 ] || want11="$want11 often$n"
done
mk_suite "$FX11/suites" quick; printf '2 1 1\n' > "$ST11/$(key quick)"
out="$(HOOK_TESTS_NOW="$NOW9" run_fixture "$FX11" "$ST11")"
expect_order "#5892 at most ten long suites go early for failing often, so a day when everything failed does not push the quick ones back" \
  "$out" $want11 quick often12 often11

sort_alone() ( # sort_alone [losing] -> what launch_first_sort prints for three suites, one step of it losing a row when asked
  TIMINGS=""
  suite_key_set() { _key="${1##*/}"; }
  . "$DIR/lib/launch-first.sh"
  [ "${1:-}" != losing ] || cut() { command cut "$@" | sed 1d; }
  printf '1\t100\t5\t0\t/x/test-a.sh\n1\t50\t5\t1\t/x/test-b.sh\n1\t2\t5\t2\t/x/test-c.sh\n' | launch_first_sort 4 2>&1
)
whole="$(sort_alone)"; whole_rc=$?
lost="$(sort_alone losing)"; lost_rc=$?
check "#5892 the control: three suites are put in order" \
  "$([ "$whole_rc" -eq 0 ] && [ "$(awk -F'\t' '{ printf "%s ", $5 }' <<< "$whole")" = "/x/test-a.sh /x/test-c.sh /x/test-b.sh " ] && echo ok || echo "exit $whole_rc: $whole")"
check "#5892 an order that lost a suite is refused, so the run keeps the order that names them all" \
  "$([ "$lost_rc" -eq 1 ] && grep -q 'without losing one' <<< "$lost" && ! grep -q '/x/test-' <<< "$lost" && echo ok || echo "exit $lost_rc: $lost")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
