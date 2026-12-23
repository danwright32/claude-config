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
# kill_each <label> <setup> <step> <state>: <state> and the answer after <setup> and one whole <step>;
# then, for each write in turn, <setup>, <step> killed just after that write, <step> again, whose
# answer must be the whole run's, and <state>, which must read as the whole run left it. The caller
# acts on the answer, so a rerun that leaves the ledger whole and answers none still loses the
# outcome. It goes on until a kill point lies past the step's last write, so every write the step
# makes is reached, and sets kills to how many it killed.
# answer_of: an answer without its calls= count, which counts this run's own GitHub requests: a run
# again reads what the killed run wrote instead of making it, so it asks GitHub less.
answer_of(){ sed -E 's/ calls=[0-9]+//'; }
# A fifth argument says how many of the step's writes come after its answer is printed (the sweep's
# clear of what its answer carried, default none). A kill after one of those drops an answer already
# whole, which the caller throws away as a killed run's; the script's comment on that order says why.
kill_each(){
  local label="$1" setup="$2" step="$3" state="$4" after="${5:-0}" want said out rc=0 n late=0
  kills=0
  "$setup"; said="$("$step" | answer_of)"; want="$("$state")"
  check_eq "#4976 $label run whole answers one line" "1" "$(printf '%s\n' "$said" | grep -c .)"
  for n in $(seq 1 40); do
    "$setup"
    # A killed run skips its exit trap, so its temp folders go under WORKDIR, which the suite removes.
    mkdir -p "$WORKDIR/killed"
    out="$(TMPDIR="$WORKDIR/killed" MERGE_AHEAD_KILL_AT="$n" "$step")"; rc=$?
    [ "$rc" -eq 137 ] || break
    kills=$((kills + 1))
    if [ -n "$out" ]; then
      late=$((late + 1))
      check_eq "#4976 $label killed after write $n, past its answer, had printed the whole answer" "$said" "$(printf '%s\n' "$out" | answer_of)"
      # Every write was made, so it already reads as one whole run; a run again would be the next
      # step, which a world moved on since (a canceled run ended) lets go further.
      check_eq "#4976 $label killed after write $n, past its answer, reads as one whole run" "$want" "$("$state")"
      continue
    fi
    check_eq "#4933 $label killed after write $n has answered nothing" "" "$out"
    check_eq "#4976 $label killed after write $n, then run again, answers as one whole run" "$said" "$("$step" | answer_of)"
    check_eq "#4933 $label killed after write $n, then run again, reads as one whole run" "$want" "$("$state")"
  done
  check_eq "#4933 $label with a kill point past its last write runs to its answer" "0" "$rc"
  check_eq "#4976 $label writes after its answer only what it is said to" "$after" "$late"
}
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
both_entries(){ entry "$H"; entry "${H_T2:-none}"; printf 'unsaid: %s\n' "$(cat "$LD/sweep-unsaid" 2>/dev/null)"; }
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
sweep_consumed(){
  consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
  put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":901}]}'
  put GET "repos/$R/actions/jobs/901/logs" "ran every suite"
  put GET "repos/$R/actions/runs/801/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:07:00Z)"
}
sweep_wasted(){
  world; TICK_PID="$DEAD" tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
  run_is 501 completed cancelled "$M"
  put GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:10:00Z)"
}
# GitHub lists no branch an earlier call deleted, so a sweep run again reads the list as it then
# stands rather than the one the fixture began with.
sweep_listed(){
  local f b; f="$FX/$(key GET "repos/$R/git/matching-refs/heads/merge-line/?per_page=100")"
  for b in $(sed -n 's|^api -X DELETE repos/[^ ]*/git/refs/heads/||p' "$FX/gh-calls" 2>/dev/null); do
    jq -c --arg r "refs/heads/$b" '[.[] | select(.ref != $r)]' "$f" > "$f.t" && mv "$f.t" "$f"
  done
  sweep
}
kill_each "the sweep of a consumed tree" sweep_consumed sweep_listed both_entries 1
check "#4933 the sweep of a consumed tree is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
kill_each "the sweep of a tree never consumed" sweep_wasted sweep_listed both_entries 1
check "#4933 the sweep of a tree never consumed is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
# GitHub reads a run whose cancel was sent as ended, so a sweep run again after a killed one that
# sent a cancel finds that run over, not still going.
sweep_seen(){
  local id f
  for id in $(sed -n 's|^api -X POST repos/[^ ]*/actions/runs/\([0-9]*\)/cancel$|\1|p' "$FX/gh-calls" 2>/dev/null); do
    f="$FX/$(key GET "repos/$R/actions/runs/$id")"
    [ ! -f "$f" ] || run_is "$id" completed cancelled "$(jq -r .head_sha "$f")"
    for f in "$FX"/GET_repos_*_actions_runs_head_sha_*; do
      case "$f" in *.count|*.t) continue ;; esac
      [ -f "$f" ] && jq -c --argjson i "$id" '.workflow_runs |= map(if .id == $i then .status = "completed" else . end)' "$f" > "$f.t" && mv "$f.t" "$f"
    done
  done
  sweep_listed
}
# A gone holder's run still going: the sweep cancels it and keeps the branch while it ends.
sweep_cancel_world(){
  world; TICK_PID="$DEAD" tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
  put GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:10:00Z)"
}
sweep_cancel_world; check "#4976 the sweep of a gone holder's run still going cancels it and keeps its branch" "deleted=0 canceled=1 kept=1" "$(sweep_seen)"
kill_each "the sweep canceling a gone holder's run" sweep_cancel_world sweep_seen both_entries 1
check "#4976 the sweep canceling a gone holder's run is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
# A branch with no entry here, old enough to go: deleted by age, its run of that branch canceled
# first when one is still going.
orphan_world(){
  world; refs "[{\"ref\":\"refs/heads/merge-line/abc\",\"object\":{\"sha\":\"$T2\"}}]"
  put GET "repos/$R/git/commits/$T2" '{"committer":{"date":"2033-05-18T03:00:00Z"}}'
  put GET "repos/$R/actions/runs?head_sha=$T2&per_page=20" "{\"workflow_runs\":[{\"id\":555,\"head_branch\":\"merge-line/abc\",\"status\":\"${1:-completed}\"},{\"id\":556,\"head_branch\":\"feat/x\",\"status\":\"queued\"}]}"
  put POST "repos/$R/actions/runs/555/cancel" ''
  put DELETE "repos/$R/git/refs/heads/merge-line/abc" ''
}
orphan_running(){ orphan_world queued; }
sweep_aged(){ SWEEP_NOW=$(( $(jq -rn '"2033-05-18T03:00:00Z" | fromdateiso8601') + 30001 )) sweep_seen; }
orphan_world; check "#4976 the sweep of an old branch with no entry deletes it" "canceled=0 kept=0 orphans=1" "$(sweep_aged)"
kill_each "the sweep of an old branch with no entry" orphan_world sweep_aged both_entries 1
check "#4976 the sweep of an old branch with no entry is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"
orphan_running; check "#4976 the sweep of an old branch with no entry cancels its run still going and keeps it" "canceled=1 kept=1 orphans=0" "$(sweep_aged)"
kill_each "the sweep canceling the run of an old branch with no entry" orphan_running sweep_aged both_entries 1
check "#4976 the sweep canceling the run of an old branch with no entry is killed at least once" "1" "$([ "$kills" -gt 0 ] && echo 1)"

# Two sweeps at once on one Mac (two helpers start together): the first stands between listing its
# notes and clearing them while the second deletes a branch with no entry and answers. Each note is
# carried by exactly one answer, and none is left behind.
# seen <tenths> <test command...>: whether the test holds within that many tenths of a second.
seen(){ local n="$1" i=0; shift; until "$@"; do [ "$i" -lt "$n" ] || return 1; sleep 0.1; i=$((i + 1)); done; }
waiting_on_notes(){ ls "$LD"/sweep-unsaid.lock.[0-9]* >/dev/null 2>&1; }
sweep_wasted
rm -f "$WORKDIR/hold" "$WORKDIR/hold.held"
( MERGE_AHEAD_SWEEP_HOLD="$WORKDIR/hold" sweep > "$WORKDIR/first.out" ) & first=$!
seen 100 test -e "$WORKDIR/hold.held"
check_eq "#4976 the first sweep stands between its list and its clear" "0" "$?"
refs '[{"ref":"refs/heads/merge-line/abc","object":{"sha":"'"$T2"'"}}]'
put GET "repos/$R/git/commits/$T2" '{"committer":{"date":"2033-05-18T03:00:00Z"}}'
put GET "repos/$R/actions/runs?head_sha=$T2&per_page=20" '{"workflow_runs":[{"id":555,"head_branch":"merge-line/abc","status":"completed"}]}'
put DELETE "repos/$R/git/refs/heads/merge-line/abc" ''
( SWEEP_NOW=$(( $(jq -rn '"2033-05-18T03:00:00Z" | fromdateiso8601') + 30001 )) sweep > "$WORKDIR/second.out" ) & second=$!
seen 50 waiting_on_notes
: > "$WORKDIR/hold"
wait "$first"; wait "$second"
check "#4976 the first sweep's answer carries its own deletion and not the second's" "deleted=1 canceled=0 kept=0 orphans=0" "$(cat "$WORKDIR/first.out")"
check "#4976 the second sweep's answer carries its own deletion and not the first's" "deleted=0 canceled=0 kept=0 orphans=1" "$(cat "$WORKDIR/second.out")"
check_eq "#4976 and no note is left for a later answer" "" "$(cat "$LD/sweep-unsaid" 2>/dev/null)"
# A sweep that cannot take the notes in time says so as unreadable, never a count it cannot stand
# behind. A tree whose branch it deleted and could not note is left unmarked, so the next sweep
# deletes it again (GitHub answers it gone) and counts it.
sweep_wasted
mkdir -p "$LD"; printf '%s\n' "$$" > "$LD/sweep-unsaid.lock"
out="$(MERGE_AHEAD_LEDGER_LOCK_SECONDS=1 sweep)"
check_eq "#4976 a sweep whose notes another holds past the wait answers unreadable" "sweep: unreadable notes-locked" "$(printf '%s\n' "$out" | answer_of)"
check_eq "#4976 and leaves the tree it could not note unmarked" "canceled" "$(entry "$H" | jq -r .state)"
rm -f "$LD/sweep-unsaid.lock"
check "#4976 the next sweep counts that deletion" "deleted=1 canceled=0 kept=0" "$(sweep_listed)"

ahead_line_result
