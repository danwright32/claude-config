#!/usr/bin/env bash
#
# gate-deadline.sh: the deadline a push gate keeps inside the time limit Claude Code gives it.
#
# Sourced, never executed, by require-tests-before-push.sh and simplify-before-push.sh. Claude Code
# stops a hook at its registered limit and refuses the call with no reason, and the stopped hook
# writes no record. A gate whose work grows with the files a push carries therefore asks gate_over
# for every file it reads, and once its deadline has gone refuses in words with time_cut, recorded
# as cantjudge, while there is still time to say so (claude-config#4969).
#
# The gate sets, before the first check:
#   GD_DEADLINE   its finish line, in seconds since the hook started
#   GD_CLOCK_FILE a file whose whole number above zero is added to the clock, so a suite can move
#                 the clock forward with no real wait; empty outside the suites. Moving the clock
#                 only ever ends the gate's work sooner, which refuses, so it never lets a push by.
#   GD_WHO        the gate as the refusal names it ("the test gate")
#   GD_OVERRIDE   the variable that lets a push past it (SKIP_TEST_CHECK)
# and has loaded lib/whole-number.sh (whole_above_zero) and lib/push-changes.sh (pc_record).
# gate_now sets GATE_NOW; nothing else outside these functions is touched.

# The gate's clock, left in GATE_NOW: the seconds the hook has run, plus what GD_CLOCK_FILE holds.
# With no clock file, the only case outside the suites, it starts no subshell, so it is cheap
# enough to ask for every file.
gate_now() {
  local skew=0 v=""
  if [ -n "${GD_CLOCK_FILE:-}" ] && [ -r "$GD_CLOCK_FILE" ]; then
    IFS= read -r v < "$GD_CLOCK_FILE" || :
    v="$(whole_above_zero "$v" 2>/dev/null)" && skew=$v
  fi
  GATE_NOW=$(( SECONDS + skew ))
}

# 0 once the deadline has gone.
gate_over() {
  gate_now
  [ "$GATE_NOW" -ge "$GD_DEADLINE" ]
}

# Refuses the push for time, says where the time ran out, records it as cantjudge, and exits 2.
time_cut() {   # $1 = what the gate was doing, completing "ran out of time while"  $2 = judged, when a judge was started
  {
    echo "PUSH BLOCKED: $GD_WHO ran out of time while $1."
    echo ""
    echo "${GATE_NOW:-$SECONDS} seconds had gone and the hook must finish inside 120, so this push was"
    echo "not judged. This is not a finding about the push: how long the gate takes depends on how"
    echo "many files the push carries and how busy the Mac is. Send the same push again, when fewer"
    echo "test suites are running if you can."
    echo ""
    echo "OVERRIDE: to push without this check, re-run with:"
    echo "    $GD_OVERRIDE=1 <your original git push command>"
    echo "BEFORE overriding you MUST explain to the user, in plain non-technical language, that the"
    echo "gate ran out of time and why shipping unchecked is the right call, so they can judge."
    echo "Never override silently."
    pc_record cantjudge "ran out of time while $1, at ${GATE_NOW:-$SECONDS} seconds" "${2:-}" \
      || echo "(This refusal could not be written to the gate's record, $(pc_ledger_path).)"
  } >&2
  exit 2
}
