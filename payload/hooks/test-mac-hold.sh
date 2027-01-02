#!/usr/bin/env bash
# Tests for lib/mac-hold.sh (claude-config#3927): the one line an agent reads before a long run,
# HOLD while merge-when-ready.sh runs suites here or a deliberate load window runs, FREE otherwise,
# with a full suite slot holder said on a line of its own that never makes HOLD.
#
# What matters most is what a record says once its process has gone (L409, L617): a suites record
# holds only while the runner it names runs with the start time recorded, and never past its until;
# a pid that ps cannot read holds until that until. Time is handed in through MAC_HOLD_NOW, so
# nothing here reads a clock (L524). A live process that is not this shell is pid 1, which always
# runs, with its real start time; a dead one is a pid no system issues.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
READER="$DIR/lib/mac-hold.sh"
WORKDIR="$(mktemp -d)"
trap 'chmod -R u+rwx "$WORKDIR" 2>/dev/null; rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  expected not to contain: $2"; echo "  actual: ${3:0:1000}"; fi; }

if ! . "$DIR/lib/merge-turn.sh" 2>/dev/null || ! . "$DIR/lib/merge-phase.sh" 2>/dev/null; then
  bad "#3927 lib/merge-turn.sh or lib/merge-phase.sh is missing or does not load"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 1
fi

export CLAUDE_HOME="$WORKDIR/home"
export MWR_PHASE_DIR="$WORKDIR/phases"
export LOAD_WINDOW_DIR="$WORKDIR/load-window"
export HOOK_TESTS_SLOT_DIR="$WORKDIR/slot"
LIVE_START="$(ps -o lstart= -p 1 2>/dev/null | sed -e 's/^ *//' -e 's/ *$//')"
DEAD=99999999
reset(){ chmod -R u+rwx "$WORKDIR" 2>/dev/null; rm -rf "$MWR_PHASE_DIR" "$LOAD_WINDOW_DIR" "$HOOK_TESTS_SLOT_DIR" "$CLAUDE_HOME"; }
# The reader at a time: its whole output, then its exit on the last line.
hold(){ local out rc; out="$(MAC_HOLD_NOW="$1" bash "$READER" 2>&1)"; rc=$?; printf '%s\nexit %s' "$out" "$rc"; }
first(){ printf '%s' "${1%%$'\n'*}"; }
code(){ printf '%s' "${1##*$'\n'exit }"; }
# A suites record as merge-when-ready.sh writes it: through mp_set, as the runner's own process.
suites(){   # $1 = pid, $2 = start it claims, $3 = now, $4 = until
  ( TURN_PID="$1"; TURN_PID_START="$2"; mp_set suites "the suites the checks left untested at 1111111 of acme/widget#7" "$3" "$4" )
}

# =================================================================================================
# 1. Nothing recorded: FREE, exit 0. No folder at all is nothing recorded, never a read failure.
# =================================================================================================
reset
out="$(hold 1000)"
check_eq "#3927 with nothing recorded the Mac is free" "FREE" "$(first "$out")"
check "#3927 and the reader exits 0" "exit 0" "$out"

# =================================================================================================
# 2. Merge suites running here: HOLD while the runner it names runs with the start recorded, until
#    the time the record names, and FREE once the runner has gone or that time has passed.
# =================================================================================================
reset
suites 1 "$LIVE_START" 1000 3800
out="$(hold 1000)"
check "#3927 a live merge suites record holds the Mac" "HOLD merge-when-ready.sh is running suites on this Mac" "$(first "$out")"
check "#3927 naming what runs" "the suites the checks left untested at 1111111 of acme/widget#7" "$(first "$out")"
check "#3927 and until when, in ET" "until $(. "$DIR/lib/load-window.sh"; load_window_et 3800) at the latest" "$(first "$out")"
check_eq "#5168 a hold exits 3, its own code, so mac-hold.sh && <suite> waits" "3" "$(code "$out")"
check_eq "#3927 held up to the time it names" "HOLD" "$(first "$(hold 3800)" | cut -d' ' -f1)"
check_eq "#5168 exiting 3 up to that time" "3" "$(code "$(hold 3800)")"
check_eq "#3927 and free after it, however the runner fares" "FREE" "$(first "$(hold 3801)")"
check_eq "#5168 exiting 0 once free" "0" "$(code "$(hold 3801)")"
reset
suites "$DEAD" "Thu Jan  1 00:00:00 1970" 1000 3800
check_eq "#3927 a suites record whose runner has gone frees the Mac" "FREE" "$(first "$(hold 1000)")"
reset
suites 1 "Thu Jan  1 00:00:00 1970" 1000 3800
check_eq "#3927 a suites record whose pid now runs with another start time is not believed" "FREE" "$(first "$(hold 1000)")"
reset
suites 1 "$LIVE_START" 1000 ""
check_eq "#3927 a suites record with no until, which could otherwise hold for ever, is not believed" "FREE" "$(first "$(hold 1000)")"
reset
( TURN_PID=1; TURN_PID_START="$LIVE_START"; mp_set local "running the suites the checks left untested at 1111111" 1000 "" )
check_eq "#3927 a merge helper's local record (its gates, its lessons review) is not a hold" "FREE" "$(first "$(hold 1000)")"
( TURN_PID=1; TURN_PID_START="$LIVE_START"; mp_set waiting "checks still running (1 of 3)" 1000 1300 )
check_eq "#3927 nor is one waiting on GitHub" "FREE" "$(first "$(hold 1000)")"

# A pid ps cannot read counts as held, until the record's own time: a ps that answers nothing.
mkdir -p "$WORKDIR/blind"
printf '#!/bin/sh\nexit 0\n' > "$WORKDIR/blind/ps"; chmod +x "$WORKDIR/blind/ps"
reset
suites 1 "$LIVE_START" 1000 3800
out="$(PATH="$WORKDIR/blind:$PATH" hold 1000)"
check "#3927 a runner ps cannot read still holds the Mac" "HOLD merge-when-ready.sh is running suites on this Mac" "$(first "$out")"
check "#3927 saying its process could not be read" "its process could not be read, so it counts until then" "$(first "$out")"
check_eq "#3927 and only until the time it names" "FREE" "$(first "$(PATH="$WORKDIR/blind:$PATH" hold 3801)")"
reset
suites "$DEAD" "Thu Jan  1 00:00:00 1970" 1000 3800
check_eq "#3927 while one the system says is gone frees it even then" "FREE" "$(first "$(PATH="$WORKDIR/blind:$PATH" hold 1000)")"

# The clear the merge helper runs takes away its suites record and nothing else.
reset
suites 1 "$LIVE_START" 1000 3800
mp_suites_clear 1
check_eq "#3927 a suites record's clear removes it" "no" "$( [ -e "$MWR_PHASE_DIR/1" ] && echo yes || echo no)"
( TURN_PID=1; TURN_PID_START="$LIVE_START"; mp_set local "asking the gates" 1000 "" )
mp_suites_clear 1
check_eq "#3927 and leaves a record of any other phase at that pid" "yes" "$( [ -e "$MWR_PHASE_DIR/1" ] && echo yes || echo no)"

# =================================================================================================
# 3. A deliberate load window running: HOLD until its deadline, FREE once it ended or passed it.
# =================================================================================================
reset
mkdir -p "$LOAD_WINDOW_DIR"
printf 'start\tw1\t1000\t1180\t4242\t24\t12\t#1620 repro\n' > "$LOAD_WINDOW_DIR/windows.tsv"
out="$(hold 1100)"
check "#3927 a running load window holds the Mac" "HOLD a deliberate load window is running on this Mac" "$(first "$out")"
check "#3927 naming it and its deadline" "#1620 repro\") until $(. "$DIR/lib/load-window.sh"; load_window_et 1180)" "$(first "$out")"
check_eq "#5168 a load window's hold exits 3 too" "3" "$(code "$out")"
check_eq "#3927 free once past its deadline" "FREE" "$(first "$(hold 1180)")"
check_eq "#5168 exiting 0 once past it" "0" "$(code "$(hold 1180)")"
printf 'end\tw1\t1120\tthe command finished\n' >> "$LOAD_WINDOW_DIR/windows.tsv"
check_eq "#3927 and once it ended" "FREE" "$(first "$(hold 1130)")"

# Both at once: one HOLD line naming each.
reset
suites 1 "$LIVE_START" 1000 3800
mkdir -p "$LOAD_WINDOW_DIR"
printf 'start\tw1\t1000\t1180\t4242\t24\t12\t#1620 repro\n' > "$LOAD_WINDOW_DIR/windows.tsv"
out="$(first "$(hold 1100)")"
check "#3927 with both, the one line names the merge suites" "running suites on this Mac" "$out"
check "#3927 and the load window" "a deliberate load window is running" "$out"
check_eq "#5168 exiting 3 for both" "3" "$(code "$(hold 1100)")"

# =================================================================================================
# 4. A full suite slot holder is said on a line of its own and never holds the Mac: whole runs take
#    turns in that slot themselves (lib/full-run-slot.sh).
# =================================================================================================
reset
mkdir -p "$HOOK_TESTS_SLOT_DIR/full-run"
printf 'pr /repos/widget/.claude/worktrees/feat\npid 1\nstart %s\njoined 900\norder 2\n' "$LIVE_START" > "$HOOK_TESTS_SLOT_DIR/full-run/7"
out="$(hold 1000)"
check_eq "#3927 a full suite slot holder alone leaves the Mac free" "FREE" "$(first "$out")"
check "#3927 with a line naming the holder" "this Mac's full suite slot is held by pid 1, a large run in /repos/widget/.claude/worktrees/feat" "$out"
check "#3927 exiting 0" "exit 0" "$out"
printf 'pr /elsewhere\npid %s\nstart Thu Jan  1 00:00:00 1970\njoined 900\norder 2\n' "$DEAD" > "$HOOK_TESTS_SLOT_DIR/full-run/7"
check_not "#3927 a slot ticket whose run has gone names nobody" "full suite slot is held" "$(hold 1000)"

# =================================================================================================
# 5. What cannot be read is said, and the Mac is taken as held, exit 2, so nobody starts a long run
#    on a reading that never happened.
# =================================================================================================
reset
mkdir -p "$LOAD_WINDOW_DIR"
printf 'start\tw1\t1000\t1180\t4242\t24\t12\tx\n' > "$LOAD_WINDOW_DIR/windows.tsv"
chmod 000 "$LOAD_WINDOW_DIR/windows.tsv"
if [ -r "$LOAD_WINDOW_DIR/windows.tsv" ]; then
  echo "SUITE-PART-UNMEASURED the unreadable load window record case: this shell reads a file with no permissions (run as root?)"
else
  out="$(hold 2000)"
  check "#3927 a load window record that cannot be read holds the Mac" "HOLD could not read" "$(first "$out")"
  check "#3927 naming it" "$LOAD_WINDOW_DIR/windows.tsv" "$(first "$out")"
  check "#3927 and exits 2" "exit 2" "$out"
  check_eq "#5168 2, never the hold's 3, so a failed reading stays told apart from a hold" "2" "$(code "$out")"
fi
reset
mkdir -p "$MWR_PHASE_DIR"; chmod 000 "$MWR_PHASE_DIR"
if [ -r "$MWR_PHASE_DIR" ]; then
  echo "SUITE-PART-UNMEASURED the unreadable merge phase folder case: this shell reads a folder with no permissions (run as root?)"
else
  out="$(hold 1000)"
  check "#3927 a merge phase folder that cannot be read holds the Mac" "HOLD could not read" "$(first "$out")"
  check "#3927 and exits 2 for it too" "exit 2" "$out"
fi
reset
out="$(hold soon)"
check "#3927 a clock that is not a number is a reading that never happened" "HOLD could not read" "$(first "$out")"
check "#3927 and exits 2" "exit 2" "$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
