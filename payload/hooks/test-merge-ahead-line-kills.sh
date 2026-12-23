#!/usr/bin/env bash

set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-ahead-line-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-ahead-line-harness.sh is missing, so there is no fake gh and no world to run the cases in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# Every other step that records, killed after each of its writes in turn.
move_world(){
  world; tick >/dev/null
  main_at "$T2"; put GET "repos/$R/compare/$T2...$H1" '{"behind_by":0}'; workflows_at "$T2"; built "$T2" "$H1" "$H2" "$MSQ" 502
}
kill_each "tick building a tree" world tick both_entries
check "#4933 tick building a tree is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
kill_each "tick building again after main moved" move_world tick both_entries
check "#4933 tick building again is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
turn_passed(){ turn_world; run_is 501 completed success "$M"; }
turn_moved(){ turn_world; put GET "repos/$R/git/commits/$MSQ" "{\"tree\":{\"sha\":\"$TREE_B\"}}"; }
kill_each "at-turn with main as predicted" turn_passed at_turn both_entries
check "#4933 at-turn with main as predicted is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
kill_each "at-turn after an outside move" turn_moved at_turn both_entries
check "#4933 at-turn after an outside move is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
kill_each after-update upd_world after both_entries
check "#4933 after-update is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"

ahead_line_result
