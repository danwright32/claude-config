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
