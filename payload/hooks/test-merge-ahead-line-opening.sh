#!/usr/bin/env bash

set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MA="${MERGE_AHEAD_UNDER_TEST:-$DIR/lib/merge-ahead.sh}"
. "$DIR/lib/merge-ahead-line-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-ahead-line-harness.sh is missing, so there is no fake gh and no world to run the cases in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}


OH="$(printf 'opening %s %s %s %s' main "$T" "$H2" "tests.yml" | shasum -a 256 | cut -d ' ' -f 1)"; OB="merge-line/${OH:0:16}"
ORUNS="repos/$R/actions/workflows/tests.yml/runs?branch=$OB&event=workflow_dispatch&head_sha=$M&per_page=5"
oworld(){
  rm -rf "$FX" "$MWR_LINE_DIR"; mkdir -p "$FX"
  main_at "$T"
  put POST "repos/$R/git/refs" '{}'
  put POST "repos/$R/merges" "{\"sha\":\"$M\",\"parents\":[{\"sha\":\"$T\"},{\"sha\":\"$H2\"}]}"
  put GET "repos/$R/compare/$T...$H2" "{\"status\":\"diverged\",\"ahead_by\":1,\"behind_by\":1,\"merge_base_commit\":{\"sha\":\"$W\"}}"
  putn GET "$ORUNS" 1 '{"workflow_runs":[]}'
  put GET "$ORUNS" "{\"workflow_runs\":[{\"id\":601,\"head_sha\":\"$M\"}]}"
  put POST "repos/$R/actions/workflows/tests.yml/dispatches" ''
  run_is 601 in_progress null "$M"; put POST "repos/$R/actions/runs/601/cancel" ''
  put GET "repos/$R/actions/runs/601/jobs?per_page=100" '{"jobs":[{"name":"unit","conclusion":"failure"}]}'
  put DELETE "repos/$R/git/refs/heads/$OB" ''
}
opening(){ bash "$MA" opening --repo "$R" --base main --head "$H2" --workflows tests.yml --pid "${OPEN_PID:-$$}" --now "${OPEN_NOW:-$NOW}" 2>"$WORKDIR/stderr"; }
oentry(){ cat "$LD/opening/$OH.json" 2>/dev/null; }
orerun(){
  rm -f "$FX/$(key GET "$ORUNS").count"
  putn GET "$ORUNS" 1 "{\"workflow_runs\":[{\"id\":601,\"head_sha\":\"$M\"}]}"
  put GET "$ORUNS" "{\"workflow_runs\":[{\"id\":601,\"head_sha\":\"$M\"},{\"id\":602,\"head_sha\":\"$M\"}]}"
  run_is 602 in_progress null "$M"
}

oworld
out="$(opening)"; rc=$?
check_eq "#5640 opening answers with exit 0" "0" "$rc"
check "#5640 a first opening call starts the ahead run of main plus the head and names it" "opening: running run=601 " "$out"
check "#5640 and says each workflow's run" " runs=tests.yml=601=in_progress " "$out"
check "#5640 the branch is made at the base's tip, under merge-line/" "api -X POST repos/$R/git/refs -f ref=refs/heads/$OB -f sha=$T" "$(cat "$FX/gh-calls")"
check "#5640 the head is merged into it by the merges API" "api -X POST repos/$R/merges -f base=$OB -f head=$H2" "$(cat "$FX/gh-calls")"
check "#5640 the run is started on that branch with the ahead input" "api -X POST repos/$R/actions/workflows/tests.yml/dispatches -f ref=$OB -f inputs[ahead]=true" "$(cat "$FX/gh-calls")"
check_eq "#5640 no run is started on the head's own branch or commit" "" "$(grep dispatches "$FX/gh-calls" | grep -v -e "-f ref=$OB ")"
check_eq "#5640 every ref it writes is under merge-line/" "" "$(grep -e '-X POST repos/acme/widget/git/refs' -e '-X DELETE repos/acme/widget/git/refs' "$FX/gh-calls" | grep -v 'merge-line/')"
check_eq "#5640 its entry is kept apart from the line's ledger, which the spending brake reads" "yes no" "$([ -f "$LD/opening/$OH.json" ] && echo yes || echo no) $([ -d "$LD/ahead" ] && echo yes || echo no)"
check_eq "#5640 the entry records the merge commit, the two parents and its holder" "$M $T $H2 $$" "$(oentry | jq -r '"\(.merge_sha) \(.prs[0].head) \(.prs[1].head) \(.holder.pid)"')"
check_eq "#5640 the line's switch is not read" "0" "$(callsof 'merge-ahead.json')"
run_is 601 queued null "$M"
check "#5640 a run still queued is running, never passed" "opening: running run=601 " "$(opening)"
main_at "$T2"
check "#5640 main moving under a tree being tested does not start another" "opening: running run=601 " "$(opening)"
check_eq "#5640 one branch, one merge and one start in all" "1 1 1" "$(callsof 'POST repos/acme/widget/git/refs') $(callsof 'POST repos/acme/widget/merges') $(callsof dispatches)"
run_is 601 completed success "$M"
out="$(opening)"
check "#5640 a run that ended as success passes" "opening: passed run=601 " "$out"
check "#5640 naming the workflow that passed" " runs=tests.yml=601=success " "$out"
check_eq "#5640 and its branch is deleted by its exact name, the entry cleaned" "1 cleaned" "$(callsof "DELETE repos/$R/git/refs/heads/$OB") $(oentry | jq -r .state)"

for c in neutral skipped timed_out stale action_required startup_failure; do
  oworld; run_is 601 completed "$c" "$M"
  out="$(opening)"
  check "#5640 a run that ended as $c is failed, never passed" "opening: failed run=601 " "$out"
  check "#5640 and the answer carries that conclusion" "runs=tests.yml=601=$c " "$out"
done
oworld; run_is 601 completed cancelled "$M"
check "#5640 a canceled run is canceled, never passed" "opening: canceled run=601 " "$(opening)"
put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$M\"}}"
orerun
out="$(opening)"
check "#5640 asked again, a run that ended canceled with no sweep of this Mac behind it is read as it ended: a job killed by its own time limit ends this way too" "opening: canceled run=601 " "$out"
check_eq "#5640 with no second start, and nothing recorded as a sweep's" "1 0" "$(callsof dispatches) $(oentry | jq -r '(.spent // []) | length')"

oworld; run_is 601 completed failure "$M"
out="$(opening)"
check "#5640 a failed run is failed, with the job" "opening: failed run=601 " "$out"
check "#5640 a failed run names its job" "job=unit" "$out"
check_eq "#5640 a failed tree keeps its branch, for a run of its failed jobs again" "0" "$(callsof "DELETE repos/$R/git/refs/heads/$OB")"
put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$M\"}}"
check "#5640 asked again, the same failed run is read" "opening: failed run=601 " "$(opening)"
check_eq "#5640 and no second run is started" "1" "$(callsof dispatches)"
run_is 601 in_progress null "$M"
check "#5640 its failed jobs run again show as running" "opening: running run=601 " "$(opening)"
run_is 601 completed success "$M"
check "#5640 and pass when they do" "opening: passed run=601 " "$(opening)"

oworld; run_is 601 completed failure "$M"; opening >/dev/null
status GET "repos/$R/git/ref/heads/$OB" 404
run_is 601 in_progress null "$M"; rm -f "$FX/$(key GET "$ORUNS").count"
out="$(opening)"
check_eq "#5640 a failed tree whose branch is gone is built again" "2 2" "$(callsof 'POST repos/acme/widget/git/refs') $(callsof dispatches)"
check "#5640 and its new run is reported" "opening: running run=601 " "$out"

oworld; put GET "$ORUNS" "{\"workflow_runs\":[{\"id\":590,\"head_sha\":\"$H2\"},{\"id\":601,\"head_sha\":\"$M\"}]}"; run_is 590 completed success "$H2"
out="$(opening)"
check "#5640 an older run of another commit is never the one read, though it passed" "opening: running run=601 " "$out"
check_not "#5640 and it is not named" "590" "$out"

oworld; status POST "repos/$R/merges" 409
check "#5640 a head that does not merge with the base is a conflict" "opening: conflict branch=$OB" "$(opening)"
check_eq "#5640 its branch is deleted" "1" "$(callsof "DELETE repos/$R/git/refs/heads/$OB")"
check "#5640 asked again for the same base and head, it answers the same" "opening: conflict branch=$OB" "$(opening)"
check_eq "#5640 without building again" "1" "$(callsof 'POST repos/acme/widget/merges')"

oworld; put POST "repos/$R/merges" ''; put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$T\"}}"
check "#5640 a head the base already holds has nothing to test" "opening: off nothing-to-merge" "$(opening)"
oworld; put POST "repos/$R/merges" "{\"sha\":\"$M\",\"parents\":[{\"sha\":\"$T\"}]}"
check "#5640 a merge that is not the base and the head as two parents is refused" "opening: off not-two-parents" "$(opening)"
check_eq "#5640 and no run is started on it" "0" "$(callsof dispatches)"

echo "#5640 a head that already holds the base's tip, which is the usual one: the check brings the base in first"
holds(){
  put GET "repos/$R/compare/$T...$H2" "{\"status\":\"ahead\",\"ahead_by\":2,\"behind_by\":0,\"merge_base_commit\":{\"sha\":\"$T\"}}"
  put GET "repos/$R/git/commits/$H2" "{\"sha\":\"$H2\",\"tree\":{\"sha\":\"$TREE_A\"},\"parents\":[{\"sha\":\"$H2B\"}]}"
  put POST "repos/$R/git/commits" "{\"sha\":\"$M\",\"tree\":{\"sha\":\"$TREE_A\"},\"parents\":[{\"sha\":\"$T\"},{\"sha\":\"$H2\"}]}"
  put POST "repos/$R/merges" "{\"sha\":\"$H2\",\"parents\":[{\"sha\":\"$H2B\"}]}"
}
made(){ printf '%s %s %s' "$(callsof 'POST repos/acme/widget/git/commits')" "$(callsof 'POST repos/acme/widget/git/refs')" "$(callsof 'POST repos/acme/widget/merges')"; }
oworld; holds
out="$(opening)"
check "#5640 where GitHub's merge would only move the branch to the head, a run is still started" "opening: running run=601 " "$out"
check "#5640 the commit is made here: the head's own tree, with the base's tip then the head as its parents" "api -X POST repos/$R/git/commits -f message=merge-line: ${H2:0:7} on main, before its pull request opens -f tree=$TREE_A -f parents[]=$T -f parents[]=$H2" "$(cat "$FX/gh-calls")"
check "#5640 the branch under merge-line/ is made at that commit" "api -X POST repos/$R/git/refs -f ref=refs/heads/$OB -f sha=$M" "$(cat "$FX/gh-calls")"
check_eq "#5640 one commit, one branch, and GitHub's merge never asked for, so no fast forward stands in for the tree" "1 1 0" "$(made)"
check_eq "#5640 the entry records that commit as the tree's, with the base's tip and the head" "$M $T $H2 dispatched" "$(oentry | jq -r '"\(.merge_sha) \(.prs[0].head) \(.prs[1].head) \(.state)"')"
check "#5640 the workflow is started on that branch with the ahead input" "dispatches -f ref=$OB -f inputs[ahead]=true" "$(cat "$FX/gh-calls")"
check_eq "#5640 and no run is ever asked for on the head itself" "0" "$(callsof "head_sha=$H2")"
run_is 601 completed success "$M"
check "#5640 a green run of that commit passes" "opening: passed run=601 " "$(opening)"
check_eq "#5640 and its branch is deleted" "1" "$(callsof "DELETE repos/$R/git/refs/heads/$OB")"

oworld; holds; status GET "repos/$R/compare/$T...$H2" 500
check "#5640 where GitHub will not say whether the head holds the base's tip, the answer is unreadable" "opening: unreadable api-error comparing the base's tip with the head" "$(opening)"
check_eq "#5640 and nothing is made" "0 0 0" "$(made)"
oworld; holds; put GET "repos/$R/compare/$T...$H2" '{"status":"ahead"}'
check "#5640 a comparison that names no merge base is unreadable too, never taken for either answer" "opening: unreadable api-error comparing the base's tip with the head" "$(opening)"
check_eq "#5640 and nothing is made" "0 0 0" "$(made)"
oworld; holds; put GET "repos/$R/git/commits/$H2" '{}'
check "#5640 a head whose tree GitHub does not name makes no commit" "opening: unreadable api-error the tree of $H2" "$(opening)"
check_eq "#5640 and no branch" "0 0 0" "$(made)"
oworld; holds; status POST "repos/$R/git/commits" 422
check "#5640 a commit GitHub refuses to make is unreadable, with the status" "opening: unreadable api-error making the commit of the base's tip and the head (422)" "$(opening)"
check_eq "#5640 and no branch is made" "0" "$(callsof 'POST repos/acme/widget/git/refs')"
oworld; holds; put POST "repos/$R/git/commits" "{\"sha\":\"$M\",\"tree\":{\"sha\":\"$TREE_A\"},\"parents\":[{\"sha\":\"$T\"}]}"
check "#5640 a commit GitHub answers with other parents is not taken for the tree" "opening: unreadable api-error the commit made of the base's tip and the head" "$(opening)"
check_eq "#5640 and no branch is made at it" "0" "$(callsof 'POST repos/acme/widget/git/refs')"
oworld; holds; put POST "repos/$R/git/commits" "{\"sha\":\"$M\",\"tree\":{\"sha\":\"$TREE_B\"},\"parents\":[{\"sha\":\"$T\"},{\"sha\":\"$H2\"}]}"
check "#5640 nor one answered with another tree" "opening: unreadable api-error the commit made of the base's tip and the head" "$(opening)"
check_eq "#5640 and no branch is made at it" "0" "$(callsof 'POST repos/acme/widget/git/refs')"
oworld; holds; status POST "repos/$R/git/refs" 422
put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$M\"}}"
put GET "repos/$R/git/commits/$M" "{\"parents\":[{\"sha\":\"$T\"},{\"sha\":\"$H2\"}]}"
check "#5640 a branch an earlier try left at such a commit is adopted" "opening: running run=601 " "$(opening)"
check_eq "#5640 with that commit recorded" "$M" "$(oentry | jq -r .merge_sha)"

oworld
out="$(opening)"
check_eq "#5640 a head that does not hold the base's tip is asked about once, merged by GitHub, and no commit is made here" "1 0 1 1" "$(callsof "repos/$R/compare/$T...$H2") $(made)"
check "#5640 into a branch made at the base's tip" "api -X POST repos/$R/git/refs -f ref=refs/heads/$OB -f sha=$T" "$(cat "$FX/gh-calls")"
check "#5640 with the exact head merged into it" "api -X POST repos/$R/merges -f base=$OB -f head=$H2" "$(cat "$FX/gh-calls")"
run_is 601 completed success "$M"
check "#5640 and the run judged is the run of that two parent commit" "opening: passed run=601 " "$(opening)"
oworld; put GET "repos/$R/compare/$T...$H2" "{\"status\":\"behind\",\"ahead_by\":0,\"behind_by\":3,\"merge_base_commit\":{\"sha\":\"$H2\"}}"
put POST "repos/$R/merges" ''; put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$T\"}}"
check "#5640 a head the base already holds is still nothing to test, and no commit is made for it" "opening: off nothing-to-merge" "$(opening)"
check_eq "#5640 no commit" "0" "$(callsof 'POST repos/acme/widget/git/commits')"

oworld; status POST "repos/$R/actions/workflows/tests.yml/dispatches" 422
out="$(opening)"
check "#5640 a start GitHub refuses is unreadable, naming the workflow and the status" "opening: unreadable api-error dispatch of tests.yml on $OB (422)" "$out"
check_eq "#5640 and records no run" "0" "$(oentry | jq -r '.runs | length')"

oworld; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/OFF"
out="$(opening)"
check_eq "#5640 with the line switched off on this Mac no ahead run is started, and GitHub is asked nothing" "opening: off off-file calls=0|0" "$out|$(cat "$FX/gh-calls" 2>/dev/null | grep -c . || true)"
rm -f "$MWR_LINE_DIR/OFF"

oworld
printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.held"
out="$(GHA_RUN=held opening)"
check_eq "#5640 an opening call in a run stopped at the allowance floor is unreadable for the floor, asking nothing" "opening: unreadable allowance-floor calls=0|0" "$out|$(cat "$FX/gh-calls" 2>/dev/null | grep -c . || true)"
rm -f "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.held"

out="$(bash "$MA" opening --repo "$R" --base main --head "$H2" --workflows 'tests.yml,../x' --pid 1 --now "$NOW" 2>&1)"; rc=$?
check_eq "#5640 a workflow named by anything but a file name is refused before GitHub is asked" "2" "$rc"

osweep(){ bash "$MA" sweep --repo "$R" --now "$NOW" --orphan-age 30000 --retention 7200 --only opening 2>"$WORKDIR/stderr"; }
oworld; OPEN_PID="$DEAD" opening >/dev/null
out="$(osweep)"
check "#5640 a sweep of the opening trees cancels the run of one whose check is gone" "deleted=0 canceled=1 kept=1" "$out"
check_eq "#5640 by the run's id" "1" "$(callsof "POST repos/$R/actions/runs/601/cancel")"
check_eq "#5640 without listing the line's branches or pricing anything" "0 0" "$(callsof matching-refs) $(callsof 'jobs?filter=all')"
run_is 601 completed cancelled "$M"
out="$(osweep)"
check "#5640 once its run has ended the next sweep deletes the branch" "deleted=1 canceled=0" "$out"
check_eq "#5640 by its exact name, and the entry is cleaned with no price" "1 cleaned false" "$(callsof "DELETE repos/$R/git/refs/heads/$OB") $(oentry | jq -r '"\(.state) \((.cost // {}) | has("ahead"))"')"
orerun
check "#5640 the check that comes back for that head builds its tree again, and never reads the run the sweep canceled" "opening: running run=602 " "$(opening)"

echo "#5640 a check that stopped at its bound, a sibling's sweep, then the same head's next check"
oworld; OPEN_PID="$DEAD" opening >/dev/null
out="$(osweep)"
check "#5640 the sibling's sweep cancels the run the stopped check left" "deleted=0 canceled=1 kept=1" "$out"
check_eq "#5640 and records it as spent on the tree" "601 canceled" "$(oentry | jq -r '"\(.spent | join(",")) \(.state)"')"
run_is 601 completed cancelled "$M"
status POST "repos/$R/git/refs" 422
put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$M\"}}"
put GET "repos/$R/git/commits/$M" "{\"parents\":[{\"sha\":\"$T\"},{\"sha\":\"$H2\"}]}"
orerun
out="$(opening)"
check "#5640 the same head's next check starts the workflow again on the branch that still stands" "opening: running run=602 " "$out"
check_not "#5640 and the run the sweep canceled is never read as this head's" "601" "$out"
check_eq "#5640 with a second start" "2" "$(callsof dispatches)"
run_is 602 completed success "$M"
check "#5640 so the rerun can pass" "opening: passed run=602 " "$(opening)"

oworld; OPEN_PID="$DEAD" opening >/dev/null; run_is 601 completed cancelled "$M"
osweep >/dev/null
check_eq "#5640 a run the sweep finds already canceled, which it did not cancel, is not recorded as the sweep's" "0 0" "$(callsof "POST repos/$R/actions/runs/601/cancel") $(oentry | jq -r '(.spent // []) | length')"
oworld; OPEN_PID="$DEAD" opening >/dev/null; status POST "repos/$R/actions/runs/601/cancel" 500
out="$(osweep)"
check_eq "#5640 a cancel GitHub refuses is counted as not canceled, and the run is not recorded as one the sweep canceled" "uncanceled=1 0" "$(sed -n 's/.* \(uncanceled=[0-9]*\) .*/\1/p' <<< "$out") $(oentry | jq -r '(.spent // []) | length')"
status POST "repos/$R/git/refs" 422
put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$M\"}}"
put GET "repos/$R/git/commits/$M" "{\"parents\":[{\"sha\":\"$T\"},{\"sha\":\"$H2\"}]}"
check "#5640 so the next check of that head reads the run still going" "opening: running run=601 " "$(opening)"
check_eq "#5640 and starts no second one" "1" "$(callsof dispatches)"

oworld; run_is 601 completed failure "$M"; OPEN_PID="$DEAD" opening >/dev/null
run_is 601 in_progress null "$M"
out="$(osweep)"
check "#5640 a sweep cancels the second run of a failed tree's jobs once the check that held the tree is gone" "canceled=1" "$out"
check_eq "#5640 recording that run as the sweep's, on a tree that stays concluded" "601 concluded" "$(oentry | jq -r '"\((.spent // []) | join(",")) \(.state)"')"
run_is 601 completed cancelled "$M"
put GET "repos/$R/git/ref/heads/$OB" "{\"object\":{\"sha\":\"$M\"}}"
orerun
out="$(opening)"
check "#5640 the next check of that head starts the workflow again on the standing tree" "opening: running run=602 " "$out"
check_not "#5640 and never answers with the run the sweep canceled" "601" "$out"
check_eq "#5640 with a second start and no second branch or merge" "2 1 1" "$(callsof dispatches) $(callsof 'POST repos/acme/widget/git/refs') $(callsof 'POST repos/acme/widget/merges')"
run_is 602 completed success "$M"
check "#5640 and that run can pass" "opening: passed run=602 " "$(opening)"

oworld; OPEN_PID="$DEAD" opening >/dev/null; : > "$MWR_LINE_DIR/OFF"; : > "$FX/gh-calls"
check_eq "#5640 with the line switched off on this Mac the check's sweep writes nothing: no branch deleted, no run canceled, GitHub not asked" "sweep: off off-file calls=0|0" "$(osweep)|$(grep -c . "$FX/gh-calls" || true)"
check_eq "#5640 and the tree is left as it was" "dispatched" "$(oentry | jq -r .state)"
rm -f "$MWR_LINE_DIR/OFF"

oworld; mkdir -p "$LD"; printf 'branch merge-line/zz\nrun 77\n' > "$LD/sweep-unsaid"
check_eq "#5640 the check's sweep does not answer with the notes the line's own sweep left" "sweep: clean calls=0" "$(osweep)"
check_eq "#5640 and leaves them for the line's sweep to say" $'branch merge-line/zz\nrun 77' "$(cat "$LD/sweep-unsaid")"

oworld; opening >/dev/null
put GET "repos/$R/git/ref/heads/release" "{\"object\":{\"sha\":\"$T2\"}}"
put GET "repos/$R/compare/$T2...$H2" "{\"status\":\"diverged\",\"ahead_by\":1,\"behind_by\":1,\"merge_base_commit\":{\"sha\":\"$W\"}}"
out="$(bash "$MA" opening --repo "$R" --base release --head "$H2" --workflows tests.yml --pid "$$" --now "$NOW" 2>"$WORKDIR/stderr")"
check_eq "#5640 a tree built for main does not answer for another base: that base's tip is read and its own tree is built" "1 2" "$(callsof 'git/ref/heads/release') $(callsof 'POST repos/acme/widget/git/refs')"
check_not "#5640 and main's run is not its answer" "run=601" "$out"
check_eq "#5640 main's tree stands beside it" "main dispatched" "$(oentry | jq -r '"\(.base_ref) \(.state)"')"

oworld; opening >/dev/null
check "#5640 a tree whose check is alive is left alone" "deleted=0 canceled=0 kept=1" "$(osweep)"
refs "[{\"ref\":\"refs/heads/$OB\",\"object\":{\"sha\":\"$M\"}}]"
put GET "repos/$R/git/commits/$M" '{"committer":{"date":"2001-01-01T00:00:00Z"}}'
out="$(sweep)"
check "#5640 the line's own sweep keeps it too, and does not take its branch for one with no entry" "deleted=0 canceled=0 kept=1 orphans=0" "$out"
oworld; run_is 601 completed failure "$M"; OPEN_PID="$DEAD" opening >/dev/null
refs "[{\"ref\":\"refs/heads/$OB\",\"object\":{\"sha\":\"$M\"}}]"
out="$(sweep)"
check "#5640 the line's own sweep deletes the branch of an opening tree whose check read its failed run and is gone" "deleted=1 canceled=0" "$out"
check_eq "#5640 and prices none of its runs into the brake's ledger" "0" "$(callsof 'jobs?filter=all')"
oworld
check_eq "#5640 with no opening tree and no note, a sweep of them alone asks GitHub nothing" "sweep: clean calls=0|0" "$(osweep)|$(cat "$FX/gh-calls" 2>/dev/null | grep -c . || true)"

echo "#5640 a run that finished after its check stopped waiting is kept for the next check of that head"
for c in failure success cancelled; do
  case "$c" in failure) word=failed ;; success) word=passed ;; *) word=canceled ;; esac
  oworld; OPEN_PID="$DEAD" opening >/dev/null; run_is 601 completed "$c" "$M"
  out="$(osweep)"
  check "#5640 a sibling check's sweep keeps a tree whose run ended as $c with no check having read it" "deleted=0 canceled=0 kept=1" "$out"
  check_eq "#5640 its branch stands and its entry is as the check left it ($c)" "0 0 dispatched" "$(callsof "DELETE repos/$R/git/refs/heads/$OB") $(callsof "POST repos/$R/actions/runs/601/cancel") $(oentry | jq -r .state)"
  out="$(opening)"
  check "#5640 the same head's next check reads that run ($c)" "opening: $word run=601 " "$out"
  check_eq "#5640 with no second branch, merge or start ($c)" "1 1 1" "$(callsof 'POST repos/acme/widget/git/refs') $(callsof 'POST repos/acme/widget/merges') $(callsof dispatches)"
done
oworld; OPEN_PID="$DEAD" opening >/dev/null; run_is 601 completed failure "$M"
refs "[{\"ref\":\"refs/heads/$OB\",\"object\":{\"sha\":\"$M\"}}]"
out="$(sweep)"
check "#5640 the line's own sweep keeps such a tree too, and does not take its branch for one with no entry" "deleted=0 canceled=0 kept=1 orphans=0" "$out"
check_eq "#5640 leaving its entry for the next check" "0 dispatched" "$(callsof "DELETE repos/$R/git/refs/heads/$OB") $(oentry | jq -r .state)"
check "#5640 which reads the run after the line's sweep as after a sibling's" "opening: failed run=601 " "$(opening)"
oworld; OPEN_PID="$DEAD" OPEN_NOW=$(( NOW - 7199 )) opening >/dev/null; run_is 601 completed failure "$M"
check "#5640 a finished run nobody read is kept while its tree is younger than the sweep's retention" "deleted=0 canceled=0 kept=1" "$(osweep)"
oworld; OPEN_PID="$DEAD" OPEN_NOW=$(( NOW - 7200 )) opening >/dev/null; run_is 601 completed failure "$M"
out="$(osweep)"
check "#5640 and goes once the tree is as old as the retention" "deleted=1 canceled=0" "$out"
check_eq "#5640 by its branch's exact name, the entry cleaned" "1 cleaned" "$(callsof "DELETE repos/$R/git/refs/heads/$OB") $(oentry | jq -r .state)"
oworld; OPEN_PID="$DEAD" opening >/dev/null; run_is 601 completed failure "$(sha 0 9)"
check "#5640 a finished run that is not of the tree's own commit keeps nothing" "deleted=1 canceled=0" "$(osweep)"
oworld; OPEN_PID="$DEAD" opening >/dev/null; status GET "repos/$R/actions/runs/601" 500
out="$(osweep)"
check_eq "#5640 a run the sweep could not read is neither kept as finished nor deleted" "deleted=0 unread=1 0" "$(sed -n 's/.* \(deleted=[0-9]*\) .* \(unread=[0-9]*\) .*/\1 \2/p' <<< "$out") $(callsof "DELETE repos/$R/git/refs/heads/$OB")"

echo "#5640 one run of a tree ended while another is still going"
OH2="$(printf 'opening %s %s %s %s' main "$T" "$H2" "lint.yml,tests.yml" | shasum -a 256 | cut -d ' ' -f 1)"; OB2="merge-line/${OH2:0:16}"
two(){
  local wf id=611
  oworld
  for wf in lint.yml tests.yml; do
    putn GET "repos/$R/actions/workflows/$wf/runs?branch=$OB2&event=workflow_dispatch&head_sha=$M&per_page=5" 1 '{"workflow_runs":[]}'
    put GET "repos/$R/actions/workflows/$wf/runs?branch=$OB2&event=workflow_dispatch&head_sha=$M&per_page=5" "{\"workflow_runs\":[{\"id\":$id,\"head_sha\":\"$M\"}]}"
    put POST "repos/$R/actions/workflows/$wf/dispatches" ''
    id=$((id + 1))
  done
  put GET "repos/$R/actions/runs/611/jobs?per_page=100" '{"jobs":[{"name":"style","conclusion":"failure"}]}'
  put GET "repos/$R/actions/runs/612/jobs?per_page=100" '{"jobs":[{"name":"unit","conclusion":"failure"}]}'
  put GET "repos/$R/git/ref/heads/$OB2" "{\"object\":{\"sha\":\"$M\"}}"
  put DELETE "repos/$R/git/refs/heads/$OB2" ''
  run_is 611 "$1" "$2" "$M"; run_is 612 "$3" "$4" "$M"
}
opening2(){ bash "$MA" opening --repo "$R" --base main --head "$H2" --workflows lint.yml,tests.yml --pid "$$" --now "$NOW" 2>"$WORKDIR/stderr"; }
oentry2(){ cat "$LD/opening/$OH2.json" 2>/dev/null; }
two completed failure in_progress null
out="$(opening2)"
check "#5640 a tree with one run failed and one still going is running, never failed" "opening: running " "$out"
check "#5640 and the answer says how each run stands" " runs=lint.yml=611=failure,tests.yml=612=in_progress " "$out"
check_eq "#5640 the tree is not recorded as concluded while a run of it is going" "dispatched null" "$(oentry2 | jq -r '"\(.state) \(.result)"')"
two completed failure queued null
check "#5640 the same with the other run still queued" "opening: running " "$(opening2)"
two in_progress null completed failure
check "#5640 and with the failed run listed after the one still going" "opening: running " "$(opening2)"
two completed cancelled in_progress null
out="$(opening2)"
check "#5640 one run canceled and one still going is running, never canceled" "opening: running " "$out"
check_eq "#5640 and the tree is not concluded" "dispatched" "$(oentry2 | jq -r .state)"
two in_progress null completed failure; status GET "repos/$R/actions/runs/611" 500
out="$(opening2)"
check "#5640 one run failed and one GitHub did not answer for is not failed: the other run is not read yet" "opening: started " "$out"
check_eq "#5640 and the tree is not concluded on a run that was not read" "dispatched" "$(oentry2 | jq -r .state)"
two completed failure in_progress null; opening2 >/dev/null
run_is 612 completed success "$M"
out="$(opening2)"
check "#5640 once every run has ended the tree is failed" "opening: failed run=" "$out"
check "#5640 with each run as it ended, the one that passed too" " runs=lint.yml=611=failure,tests.yml=612=success " "$out"
check_eq "#5640 and only then recorded as concluded" "concluded failed" "$(oentry2 | jq -r '"\(.state) \(.result)"')"
check_eq "#5640 with one start of each workflow in all" "2" "$(callsof dispatches)"
two completed success completed success
check "#5640 two runs that both passed pass" "opening: passed " "$(opening2)"
world; tick >/dev/null
f="$LD/ahead/$H.json"; jq -c '.workflows += ["lint.yml"] | .runs += [{workflow: "lint.yml", id: 502, dispatched: true}]' "$f" > "$f.t" && mv "$f.t" "$f"
run_is 501 completed failure "$M"; run_is 502 in_progress null "$M"
put GET "repos/$R/actions/runs/501/jobs?per_page=100" '{"jobs":[{"name":"unit","conclusion":"failure"}]}'
check "#5640 a tick's answer is as it was: one run of the line's own tree failed and one still going is failed" "tick: failed run=" "$(tick)"

printf '%s' "$WF_YAML" > "$WORKDIR/with.yml"; printf '%s' "$WF_NO_AHEAD" > "$WORKDIR/without.yml"
check_eq "#5640 declares-ahead says which workflow files declare the ahead input, by the line's own reading" "declares-ahead: with.yml=yes without.yml=no calls=0" "$(bash "$MA" declares-ahead --file "$WORKDIR/with.yml" --file "$WORKDIR/without.yml" 2>/dev/null)"
out="$(bash "$MA" declares-ahead --file "$WORKDIR/none.yml" 2>/dev/null)"; rc=$?
check_eq "#5640 and a file it cannot read is a fault, never a no" "2" "$rc"

world
out="$(tick)"
check_not "#5640 a tick's answer is as it was, with no runs field" " runs=" "$out"
check "#5640 and its merge commit is still named for the two pull requests" "commit_message=merge-line: #2 on #1" "$(cat "$FX/gh-calls")"

ahead_line_result
