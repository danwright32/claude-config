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

# =================================================================================================
# 8. A step killed just after any one of its writes, then run again, leaves what one whole run does
#    (claude-config#4933). MERGE_AHEAD_KILL_AT=<n> kills the script outright just after its nth
#    write lands, as a caller's bound kills it, so nothing it would have done next is done.
# =================================================================================================
H_TWO="$(printf 'a second tree' | shasum -a 256 | cut -d ' ' -f 1)"
MERGED_AT=2033-05-18T04:00:00Z
# Two ahead trees the same merge consumed, so a kill can also land between their two marks, each
# held by a helper that has gone, with no push to main found after the merge.
rec_world(){
  upd_world; after >/dev/null; entry_holder_gone
  jq -c --arg h "$H_TWO" '.h = $h' "$LD/ahead/$H.json" > "$LD/ahead/$H_TWO.json"
  refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
  put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[]}'
}
record(){ bash "$MA" record-merge --repo "$R" --pr 2 --head "$NH" --now "$NOW" --sha "$MSQ" --merged-at "$MERGED_AT" 2>"$WORKDIR/stderr"; }
mark_of(){ entry "$1" | jq -r '"\(.merged.sha) \(.merged.at) \(.merged.recorded)"'; }
# The ledger's lines, each tree's mark, and what the sweep makes of them once the retention from the
# merge has passed: a tree with no mark is read as never merged, and kept for ever.
rec_state(){
  printf 'ledger=%s %s %s %s\n' "$(grep -c . "$LD/merged.jsonl" 2>/dev/null)" "$(mark_of "$H")" "$(mark_of "$H_TWO")" \
    "$(SWEEP_NOW=$(( $(jq -rn --arg a "$MERGED_AT" '$a | fromdateiso8601') + 7300 )) sweep | grep -o 'deleted=[0-9]* canceled=[0-9]* kept=[0-9]*')"
}
rec_world; record >/dev/null
check_eq "#4933 a whole record marks both trees it consumed, and the sweep reads both as merged" \
  "ledger=1 $MSQ $MERGED_AT $NOW $MSQ $MERGED_AT $NOW deleted=2 canceled=0 kept=0" "$(rec_state)"
kill_each record-merge rec_world record rec_state
check_eq "#4933 record-merge is killed once after each of its writes: the ledger line and each tree's mark" "3" "$kills"
rec_world; MERGE_AHEAD_KILL_AT=1 record >/dev/null
check_eq "#4976 a record run again over its own ledger line answers as the whole record did" "record-merge: recorded sha=$MSQ" "$(record)"
check_eq "#4933 and writes no second ledger line" "1" "$(grep -c . "$LD/merged.jsonl")"
check_eq "#4933 and writes the marks the killed record left unwritten" "$MSQ $MERGED_AT $NOW $MSQ $MERGED_AT $NOW" "$(mark_of "$H") $(mark_of "$H_TWO")"
# A merge first recorded before GitHub said its commit, and recorded again with it, while the push
# to main after it still runs: only a mark holding the commit lets the sweep find that push and keep
# both trees for it.
LATER=$((NOW + 60))
rec_no_sha(){
  rec_world
  put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"in_progress"}]}'
  bash "$MA" record-merge --repo "$R" --pr 2 --head "$NH" --now "$NOW" --merged-at "$MERGED_AT" >/dev/null 2>"$WORKDIR/stderr"
}
record_later(){ bash "$MA" record-merge --repo "$R" --pr 2 --head "$NH" --now "$LATER" --sha "$MSQ" --merged-at "$MERGED_AT" 2>"$WORKDIR/stderr"; }
rec_no_sha
check_eq "#4976 a record with no merge commit marks each tree without one" "null $MERGED_AT $NOW null $MERGED_AT $NOW" "$(mark_of "$H") $(mark_of "$H_TWO")"
record_later >/dev/null
check_eq "#4976 a later record of the same merge carrying its commit fills it in on each tree, from the first record's time" \
  "ledger=2 $MSQ $MERGED_AT $NOW $MSQ $MERGED_AT $NOW deleted=0 canceled=0 kept=2" "$(rec_state)"
kill_each "record-merge filling in a merge commit" rec_no_sha record_later rec_state
check_eq "#4976 that record is killed once after each of its writes: the ledger line and each tree's mark" "3" "$kills"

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
