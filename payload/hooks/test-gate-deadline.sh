#!/usr/bin/env bash
# lib/gate-deadline.sh, the deadline both push gates keep inside their 120 second hook limit (a
# setting, not measured; claude-config#4969): the clock and what a suite's clock file adds to it, the test of the
# deadline, and the refusal for time, which must exit 2, say where the time ran out, name the
# gate's override and be recorded as cantjudge. The two gates' suites drive it through the gates;
# this one holds each part to its contract alone, with no gate around it.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/gate-deadline.sh"
pass=0
fail=0
TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }

# A gate as the library expects one, loaded in the subshell of each case: whole_above_zero from
# lib/whole-number.sh, and a pc_record that writes its arguments where the case can read them,
# answering PC_RECORD_RC.
load() {
  . "$DIR/lib/whole-number.sh" || exit 90
  pc_record() { printf "%s|%s|%s\n" "$1" "$2" "$3" > "$RECORD"; return "${PC_RECORD_RC:-0}"; }
  pc_ledger_path() { printf "%s" "/the/ledger"; }
  . "$LIB" || exit 91
  GD_DEADLINE=110 GD_WHO="the example gate" GD_OVERRIDE=SKIP_EXAMPLE_CHECK
}
CLOCK="$TMPROOT/clock"
RECORD="$TMPROOT/record"; export RECORD

# The clock: the seconds the hook has run, plus a whole number above zero from the clock file.
got="$(load; GD_CLOCK_FILE=""; SECONDS=7; gate_now; echo "$GATE_NOW")"
[ "$got" = 7 ] && ok || bad "with no clock file the clock read [$got], expected the 7 seconds the hook had run"
printf '100\n' > "$CLOCK"
got="$(load; GD_CLOCK_FILE="$CLOCK"; SECONDS=7; gate_now; echo "$GATE_NOW")"
[ "$got" = 107 ] && ok || bad "with 100 in the clock file the clock read [$got], expected 107"
printf 'soon\n' > "$CLOCK"
got="$(load; GD_CLOCK_FILE="$CLOCK"; SECONDS=7; gate_now; echo "$GATE_NOW")"
[ "$got" = 7 ] && ok || bad "a clock file holding no number moved the clock to [$got], expected it left at 7"
got="$(load; GD_CLOCK_FILE="$TMPROOT/none"; SECONDS=7; gate_now; echo "$GATE_NOW")"
[ "$got" = 7 ] && ok || bad "a clock file that is not there moved the clock to [$got], expected it left at 7"

# The deadline: over once the clock reaches GD_DEADLINE, not before.
printf '110\n' > "$CLOCK"
(load; GD_CLOCK_FILE="$CLOCK"; SECONDS=0; gate_over) && ok || bad "a clock at the deadline of 110 did not read as over"
printf '109\n' > "$CLOCK"
(load; GD_CLOCK_FILE="$CLOCK"; SECONDS=0; gate_over) && bad "a clock at 109 read as over a deadline of 110" || ok

# The refusal: exit 2, in words, naming where the time ran out and the gate's override, recorded.
printf '200\n' > "$CLOCK"; rm -f "$RECORD"
err="$( (load; GD_CLOCK_FILE="$CLOCK"; SECONDS=0; gate_now; time_cut "reading the files this push carries"; echo after) 2>&1 >/dev/null )"; rc=$?
[ "$rc" = 2 ] && ok || bad "time_cut exited $rc, expected 2"
case "$err" in *"PUSH BLOCKED: the example gate ran out of time while reading the files this push carries."*) ok ;; *) bad "the refusal did not name the gate and where its time ran out: $err" ;; esac
case "$err" in *"SKIP_EXAMPLE_CHECK=1"*) ok ;; *) bad "the refusal did not name the gate's override: $err" ;; esac
case "$err" in *"200 seconds had gone"*) ok ;; *) bad "the refusal did not say how long had gone: $err" ;; esac
got="$(cat "$RECORD" 2>/dev/null)"
[ "$got" = "cantjudge|ran out of time while reading the files this push carries, at 200 seconds|" ] && ok \
  || bad "the refusal was recorded as [$got], expected cantjudge with where the time ran out"
rm -f "$RECORD"
(load; GD_CLOCK_FILE="$CLOCK"; SECONDS=0; gate_now; time_cut "the review was running" judged) >/dev/null 2>&1
got="$(cat "$RECORD" 2>/dev/null)"
[ "$got" = "cantjudge|ran out of time while the review was running, at 200 seconds|judged" ] && ok \
  || bad "a refusal after the judge was started was recorded as [$got], expected it marked judged"
err="$( (load; PC_RECORD_RC=1; GD_CLOCK_FILE="$CLOCK"; SECONDS=0; gate_now; time_cut "reading") 2>&1 >/dev/null )"; rc=$?
[ "$rc" = 2 ] && ok || bad "a refusal whose record could not be written exited $rc, expected it still refused with 2"
case "$err" in *"could not be written to the gate's record, /the/ledger"*) ok ;; *) bad "a record that could not be written was not said: $err" ;; esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
