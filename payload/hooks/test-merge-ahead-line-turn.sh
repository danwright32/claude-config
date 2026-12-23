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
# 5. at-turn: when the holder has merged and this run takes the turn.
# =================================================================================================
turn_world; run_is 501 completed success "$M"
out="$(at_turn)"
check "#4772 main as predicted and the ahead run green: update at once" "at-turn: passed run=501" "$out"
check "#4772 naming the main it was measured on" "sha=$MSQ record=" "$out"
turn_world; run_is 501 completed success "$M"
f="$LD/ahead/$H.json"; jq -c '.workflows += ["lint.yml"]' "$f" > "$f.t" && mv "$f.t" "$f"
check_not "#4772 fewer runs than workflows is never a pass" "at-turn: passed" "$(at_turn)"
turn_world
check "#4772 still running: how long it has run, to wait on" "at-turn: running run=501 elapsed=$(( NOW - $(jq -rn '"2033-05-18T03:30:00Z" | fromdateiso8601') ))" "$(at_turn)"
turn_world; put GET "repos/$R/git/commits/$MSQ" "{\"tree\":{\"sha\":\"$TREE_B\"}}"
out="$(at_turn)"
check "#4772 main moved by something other than the holder's squash cancels" "at-turn: canceled outside-move sha=$MSQ" "$out"
check "#4772 by the recorded run id" "api -X POST repos/$R/actions/runs/501/cancel" "$(cat "$FX/gh-calls")"
# The holder stopped without merging: main is still the tip the tree was built on, so nothing moved
# it, and the cancel names that rather than a merge outside the line (claude-config#5018).
turn_world; main_at "$T"; put GET "repos/$R/git/commits/$T" "{\"tree\":{\"sha\":\"$TREE_B\"}}"
out="$(at_turn)"
check "#5018 a holder that stopped without merging cancels, said as that" "at-turn: canceled holder-not-merged sha=$T" "$out"
check_not "#5018 and never as an outside move" "outside-move" "$out"
check_eq "#5018 the entry records why" "holder-not-merged:$T" "$(entry "$H" | jq -r .why)"
check "#5018 by the recorded run id" "api -X POST repos/$R/actions/runs/501/cancel" "$(cat "$FX/gh-calls")"
turn_world; put GET "repos/$R/pulls/2" "$(pull 2 "$H2B")"
check "#4772 a new head on this pull request at its turn cancels" "at-turn: canceled new-head-2 sha=$H2B" "$(at_turn)"
turn_world; run_is 501 completed failure "$M"; put GET "repos/$R/actions/runs/501/jobs?per_page=100" '{"jobs":[{"name":"suite","conclusion":"failure"}]}'
check "#4772 a red ahead run at the turn is said, and the real run decides" "at-turn: failed run=501" "$(at_turn)"
world
check "#4772 no entry: nothing to wait on" "at-turn: none" "$(at_turn)"
# How long ahead runs take here (claude-config#5083): the longest that passed on its first attempt on
# a branch under merge-line/, queued to done, read once a tree. A run on any other branch, and a run
# again, are left out.
turn_world
ahead_runs '{"workflow_runs":[{"head_branch":"merge-line/aaaa","run_attempt":1,"created_at":"2033-05-17T03:00:00Z","updated_at":"2033-05-17T03:10:00Z"},{"head_branch":"merge-line/bbbb","run_attempt":1,"created_at":"2033-05-17T04:00:00Z","updated_at":"2033-05-17T04:06:40Z"},{"head_branch":"main","run_attempt":1,"created_at":"2033-05-17T05:00:00Z","updated_at":"2033-05-17T07:00:00Z"},{"head_branch":"merge-line/cccc","run_attempt":2,"created_at":"2033-05-17T06:00:00Z","updated_at":"2033-05-17T09:00:00Z"}]}'
out="$(at_turn)"
check "#5083 a test still running says how long ahead runs here took, the longest on merge-line/ on a first attempt" "at-turn: running run=501 elapsed=" "$out"
check "#5083 that is 10m 00s here" " took=600 url=" "$out"
check_eq "#5083 and it is kept in the tree's entry" "600" "$(entry "$H" | jq -r .took)"
out="$(at_turn)"
check "#5083 asked again, it answers the same" " took=600 url=" "$out"
check_eq "#5083 reading the runs once a tree" "1" "$(callsof "$AHEAD_RUNS_EP")"
turn_world; ahead_runs '{"workflow_runs":[{"head_branch":"main","run_attempt":1,"created_at":"2033-05-17T05:00:00Z","updated_at":"2033-05-17T07:00:00Z"}]}'
check "#5083 no ahead run passed yet is none" " took=none url=" "$(at_turn)"
turn_world; status GET "$AHEAD_RUNS_EP" 502
check "#5083 runs it could not read are unread" " took=unread url=" "$(at_turn)"
unstatus GET "$AHEAD_RUNS_EP"
check "#5083 and are read again at the next look" " took=600 url=" "$(at_turn)"
# The reuse record of the tree the update will make: a live artifact named green-tree-<tree>, the
# tree of the merge commit the line made.
turn_world; run_is 501 completed success "$M"
check "#5083 a passed test names whether its tree's reuse record is stored, and the tree" "at-turn: passed run=501 url=https://github.com/$R/actions/runs/501 sha=$MSQ record=yes tree=$TREE_A calls=" "$(at_turn)"
turn_world; run_is 501 completed success "$M"; put GET "$ART_EP" '{"total_count":0,"artifacts":[]}'
check "#5083 no record yet is no" " record=no tree=$TREE_A " "$(at_turn)"
turn_world; run_is 501 completed success "$M"; put GET "$ART_EP" "{\"total_count\":1,\"artifacts\":[{\"name\":\"green-tree-$TREE_A\",\"expired\":true}]}"
check "#5083 an expired record is no record" " record=no tree=$TREE_A " "$(at_turn)"
turn_world; run_is 501 completed success "$M"; status GET "$ART_EP" 502
check "#5083 a list of artifacts it could not read is unread, never no" " record=unread tree=$TREE_A " "$(at_turn)"
turn_world; run_is 501 completed success "$M"; status GET "repos/$R/git/commits/$M" 502
check "#5083 a tree it could not read is unread" " record=unread tree=none " "$(at_turn)"

# =================================================================================================
# 6. after-update: the real head's run, and whether it stood on the ahead run.
# =================================================================================================
upd_world
: > "$FX/gh-calls"
out="$(after)"
check "#4772 a real head that stood on the ahead run is a hit, its net the real head's own minutes" "after-update: hit run=501 net=2.00" "$out"
check_eq "#4772 the calls an answer counts include the ones pricing its runs made" "calls=$(wc -l < "$FX/gh-calls" | tr -d ' ')" "${out##* }"
check_eq "#4772 the outcome and both prices are in the ledger" "hit 10 2" "$(entry "$H" | jq -r '"\(.consumer.outcome) \(.cost.ahead) \(.cost.consumer)"')"
upd_world; put GET "repos/$R/actions/jobs/701/logs" "ran every suite"
check "#4772 a matching tree that ran in full is said as such" "after-update: full-despite-match run=501 net=10.00 calls=" "$(after)"
# OBSERVE MODE (#5126): a repository whose reuse switch is off runs every job, and its decide job
# says which run its jobs would have stood on. The sentence is the one a work repository's decide
# job printed, a line of its log with GitHub's time before it, the tree, repository, run and
# commit put in. observe_log <the run it names> [what stands between its two halves]
observe_log(){
  printf '2033-05-18T03:01:00.0000000Z Checking\n2033-05-18T03:01:01.0000000Z Reuse is switched off (REUSE_SKIPS in ci.yml), so every job runs. With it on, these jobs would not run: static-checks, node-tests, vitest, build.%sTree %s already passed in run https://github.com/%s/actions/runs/%s on commit %s.\n2033-05-18T03:01:02.0000000Z Done\n' "${2:- }" "$TREE_A" "$R" "$1" "$M"
}
upd_world; put GET "repos/$R/actions/jobs/701/logs" "$(observe_log 501)"
out="$(after)"
check "#5126 a matching tree that ran in full with reuse off, naming the ahead run as the one it would have stood on, is an observed match, priced as a run in full" "after-update: observed-match run=501 net=10.00 reuse=off calls=" "$out"
check_eq "#5126 the outcome, that reuse is off and both prices are in the ledger" "observed-match off 10 2" "$(entry "$H" | jq -r '"\(.consumer.outcome) \(.consumer.reuse) \(.cost.ahead) \(.cost.consumer)"')"
check "#5126 asked again for that head, it answers the same from the ledger" "after-update: observed-match run=501 net=10.00 reuse=off calls=" "$(after)"
upd_world; put GET "repos/$R/actions/jobs/701/logs" "$(observe_log 999)"
check "#5126 an observe mode log naming another run than the ahead run is still a run in full despite the match" "after-update: full-despite-match run=501 net=10.00 reuse=off calls=" "$(after)"
upd_world; put GET "repos/$R/actions/jobs/701/logs" "2033-05-18T03:01:01.0000000Z Reuse is switched off (REUSE_SKIPS in ci.yml), so every job runs. With it on, every job would still run: the reuse proof decided run."
check "#5126 and so is one naming no run, which still says reuse is off" "after-update: full-despite-match run=501 net=10.00 reuse=off calls=" "$(after)"
upd_world; put GET "repos/$R/actions/jobs/701/logs" "$(observe_log 501 $'\n2033-05-18T03:01:01.5000000Z ')"
check "#5126 a run named on another line of the log than the sentence is not the run it would have stood on" "after-update: full-despite-match run=501 net=10.00 reuse=off calls=" "$(after)"
# A decide job on a kind of runner with a switch of its own words the opening its own way: whatever
# stands between "Reuse is switched off" and ", so every job runs." on that line is taken.
upd_world; put GET "repos/$R/actions/jobs/701/logs" "2033-05-18T03:01:01.0000000Z Reuse is switched off for this kind of runner (REUSE_SKIPS_MAC in ci.yml), so every job runs. With it on, these jobs would not run: browser. Tree $TREE_A already passed in run https://github.com/$R/actions/runs/501 on commit $M."
check "#5126 a line saying reuse is switched off for a kind of runner, naming the ahead run, is an observed match too" "after-update: observed-match run=501 net=10.00 reuse=off calls=" "$(after)"
upd_world; put GET "repos/$R/actions/jobs/701/logs" "2033-05-18T03:01:01.0000000Z Reuse is switched off for this kind of runner (REUSE_SKIPS_MAC in ci.yml), so every job runs. With it on, every job would still run: the reuse proof decided run."
check "#5126 and one naming no run still says reuse is off" "after-update: full-despite-match run=501 net=10.00 reuse=off calls=" "$(after)"
upd_world
check_not "#5126 a hit says nothing of reuse being off" "reuse=" "$(after)"
upd_world; put GET "repos/$R/git/commits/$NH" "{\"tree\":{\"sha\":\"$TREE_B\"}}"
check "#4772 a real tree unlike the ahead tree is a miss" "after-update: miss-tree run=501" "$(after)"
upd_world; run_is 501 completed failure "$M"; put GET "repos/$R/actions/runs/501/jobs?per_page=100" '{"jobs":[]}'
check "#4772 a red ahead run is wasted" "after-update: wasted-failed run=501" "$(after)"
upd_world; put GET "repos/$R/actions/runs?head_sha=$NH&event=pull_request&per_page=30" '{"workflow_runs":[{"id":601,"status":"in_progress","path":".github/workflows/tests.yml"}]}'
check "#4772 a real run still going is waited for" "after-update: waiting running" "$(after)"
upd_world; rm -f "$FX/$(key GET "repos/$R/actions/runs/601/jobs?filter=all&per_page=100&page=1")"
check "#4772 a run that cannot be priced is unmeasured, never 0" "net=unmeasured" "$(after)"

# record-merge notes the merge beside the tree it consumed, for the sweep's keep rule.
upd_world; after >/dev/null
bash "$MA" record-merge --repo "$R" --pr 2 --head "$NH" --now "$NOW" --sha "$MSQ" --merged-at 2033-05-18T04:00:00Z >/dev/null
check_eq "#4772 a merge's commit and time are kept beside the ahead tree it consumed" "$MSQ 2033-05-18T04:00:00Z $NOW" "$(entry "$H" | jq -r '"\(.merged.sha) \(.merged.at) \(.merged.recorded)"')"

# =================================================================================================
# 7. The sweep: a gone holder's run canceled by id, a branch deleted by exact name only once nothing
#    can read it again, and a branch with no entry here deleted by age only.
# =================================================================================================
rm -rf "$WORKDIR/turns"; mkdir -p "$WORKDIR/turns"
world; refs '[]'
check_eq "#4772 nothing under merge-line/ and nothing in the ledger sweeps clean" "sweep: clean calls=1" "$(sweep)"
# Its holder alive: left alone.
world; tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
printf 'pr 2\npid %s\n' "$$" > "$WORKDIR/turns/5"
out="$(sweep)"
check "#4772 an entry whose holder is alive is left alone" "deleted=0 canceled=0 kept=1" "$out"
check_eq "#4772 and nothing is written" "" "$(grep -e '-X POST' -e '-X DELETE' "$FX/gh-calls" | grep -v -e 'git/refs -f' -e merges -e dispatches)"
# Its holder gone: its run canceled by id, its branch deleted, its spend priced as wasted.
world; TICK_PID="$DEAD" tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
put GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:10:00Z)"
out="$(sweep)"
check "#4772 a killed helper's run is canceled by the next sweep, its branch kept until the run has ended" "deleted=0 canceled=1 kept=1" "$out"
check_eq "#4772 and nothing is deleted while it runs" "0" "$(callsof "DELETE repos/$R/git/refs/heads/$B")"
run_is 501 completed cancelled "$M"
out="$(sweep)"
check "#4772 once its run has ended the next sweep deletes the branch" "deleted=1 canceled=0" "$out"
check_eq "#4772 its branch is deleted by its exact name" "1" "$(callsof "DELETE repos/$R/git/refs/heads/$B")"
check_eq "#4772 and its wasted run is priced into the ledger" "cleaned 10" "$(entry "$H" | jq -r '"\(.state) \(.cost.ahead)"')"
# A wasted run the sweep cannot price is written unpriced, so the brake counts it, and a later sweep
# prices it though its tree is cleaned.
world; TICK_PID="$DEAD" tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
run_is 501 completed cancelled "$M"; status GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" 502
sweep >/dev/null
check_eq "#4772 a wasted run the sweep could not price is cleaned and written unpriced" "cleaned null true" "$(entry "$H" | jq -r '"\(.state) \(.cost.ahead) \(.cost | has("ahead"))"')"
unstatus GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1"
put GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:10:00Z)"; refs '[]'
out="$(sweep)"
check "#4772 a later sweep prices it, cleaned as it is" "repriced=1 unpriced=0" "$out"
check_eq "#4772 with its run's own minutes" "10" "$(entry "$H" | jq -r .cost.ahead)"
# A run whose id was never recorded (a kill between its dispatch and the record) is found on the
# line's branch at the line's commit and canceled.
world; TICK_PID="$DEAD" tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
f="$LD/ahead/$H.json"; jq -c '.runs[0].id = null' "$f" > "$f.t" && mv "$f.t" "$f"
put GET "repos/$R/actions/runs?head_sha=$M&per_page=20" "{\"workflow_runs\":[{\"id\":501,\"head_branch\":\"$B\",\"status\":\"in_progress\"},{\"id\":502,\"head_branch\":\"feat/x\",\"status\":\"queued\"}]}"
out="$(sweep)"
check "#4772 a run of the line's branch with no recorded id is canceled by the sweep" "canceled=1 kept=1" "$out"
check_eq "#4772 and only that run" "1 0" "$(callsof 'runs/501/cancel') $(callsof 'runs/502/cancel')"
# A cancel GitHub refuses is counted and said, and its branch and entry are left for the next sweep.
world; TICK_PID="$DEAD" tick >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
status POST "repos/$R/actions/runs/501/cancel" 500
out="$(sweep)"
check "#4772 a cancel GitHub refuses is counted, never passed over" "deleted=0 canceled=0 kept=0 orphans=0 unread=0 uncanceled=1" "$out"
check_eq "#4772 and its branch stays, its entry not cleaned" "0 canceled" "$(callsof "DELETE repos/$R/git/refs/heads/$B") $(entry "$H" | jq -r .state)"
unstatus POST "repos/$R/actions/runs/501/cancel"
# Adoption: a helper is killed, a new helper adopts the tree, and a third helper's sweep leaves it.
world; TICK_PID="$DEAD" tick >/dev/null
TICK_PID=$$ tick >/dev/null
refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"
out="$(sweep)"
check "#4772 a tree adopted by a live helper is left alone by another's sweep" "deleted=0 canceled=0 kept=1" "$out"
# Consumed and merged: kept until the push to main after the merge has finished.
# A tree an at-turn ended, started over by a tick and then canceled by a sweep for a gone holder: the
# at-turn run again finds no live entry and must not answer with the sweep's cancel as its own.
world; tick >/dev/null; f="$LD/ahead/$H.json"
jq -c '.state = "canceled" | .why = "outside-move:abc" | .ended = 1 | .ended_by = "at-turn"' "$f" > "$f.t" && mv "$f.t" "$f"
tick >/dev/null
check_eq "#4976 a tree started over keeps nothing of who ended it before" "null null null" "$(entry "$H" | jq -r '"\(.ended_by) \(.why) \(.ended)"')"
entry_holder_gone; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"; sweep >/dev/null
check_eq "#4976 the sweep's cancel of a gone holder's tree is recorded as the sweep's" "canceled holder-gone sweep" "$(entry "$H" | jq -r '"\(.state) \(.why) \(.ended_by)"')"
check "#4976 and an at-turn run again never answers with it" "at-turn: none" "$(at_turn)"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"in_progress"}]}'
check "#4772 a consumed tree is kept while the push to main after its merge still runs" "deleted=0 canceled=0 kept=1" "$(sweep)"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":901}]}'
put GET "repos/$R/actions/jobs/901/logs" "NOT RUN AGAIN. Tree $TREE_A already passed in run https://github.com/$R/actions/runs/501 on commit $M"
check "#4772 once that push has finished, standing on it, the branch goes" "deleted=1" "$(sweep)"
check_eq "#4772 and a push that stood on it costs the line nothing" "0" "$(entry "$H" | jq -r .cost.main_push)"
# GitHub keeps no log for a job it skipped or canceled before it started, and answers 404 for one.
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":900,"conclusion":"skipped"},{"id":902,"conclusion":"cancelled","steps":[]},{"id":901,"conclusion":"success"}]}'
status GET "repos/$R/actions/jobs/900/logs" 404; status GET "repos/$R/actions/jobs/902/logs" 404
put GET "repos/$R/actions/jobs/901/logs" "NOT RUN AGAIN. Tree $TREE_A already passed in run https://github.com/$R/actions/runs/501 on commit $M"
sweep >/dev/null
check_eq "#5092 a push holding jobs that never ran reads its reuse from the jobs that did" "0" "$(entry "$H" | jq -r .cost.main_push)"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":900,"conclusion":"skipped"},{"id":901,"conclusion":"success"}]}'
status GET "repos/$R/actions/jobs/900/logs" 404
put GET "repos/$R/actions/jobs/901/logs" "ran every suite"
put GET "repos/$R/actions/runs/801/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:07:00Z)"
sweep >/dev/null
check_eq "#5092 and a push that ran in full beside a skipped job is priced as the line's cost" "7" "$(entry "$H" | jq -r .cost.main_push)"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":902,"conclusion":"cancelled","steps":[{"name":"Set up job"}]},{"id":901,"conclusion":"success"}]}'
status GET "repos/$R/actions/jobs/902/logs" 404
put GET "repos/$R/actions/jobs/901/logs" "ran every suite"
put GET "repos/$R/actions/runs/801/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:07:00Z)"
sweep >/dev/null
check_eq "#5092 a job that started and holds no log is still a fault, never read past" "null" "$(entry "$H" | jq -r .cost.main_push)"
unstatus GET "repos/$R/actions/jobs/900/logs"; unstatus GET "repos/$R/actions/jobs/902/logs"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":901}]}'
put GET "repos/$R/actions/jobs/901/logs" "ran every suite"
put GET "repos/$R/actions/runs/801/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:07:00Z)"
sweep >/dev/null
check_eq "#4772 a push to main that ran in full after a hit is priced as the line's cost" "7" "$(entry "$H" | jq -r .cost.main_push)"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[{"id":801,"status":"completed"}]}'
put GET "repos/$R/actions/runs/801/jobs?per_page=100" '{"jobs":[{"id":901}]}'
status GET "repos/$R/actions/jobs/901/logs" 502
put GET "repos/$R/actions/runs/801/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:07:00Z)"
sweep >/dev/null
check_eq "#4772 a push whose logs cannot be read is left unpriced, never priced as a full run" "null" "$(entry "$H" | jq -r .cost.main_push)"
unstatus GET "repos/$R/actions/jobs/901/logs"; put GET "repos/$R/actions/jobs/901/logs" "ran every suite"
out="$(sweep)"
check_eq "#4772 the next sweep prices that push again once its logs can be read" "7" "$(entry "$H" | jq -r .cost.main_push)"
check "#4772 and says so" "repriced=1 unpriced=0" "$out"
# A price the after-update could not read is taken again by each sweep until it can be.
JOBS501="repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1"
upd_world; status GET "$JOBS501" 502; after >/dev/null
check_eq "#4772 an ahead run the after-update could not price is written unpriced" "null" "$(entry "$H" | jq -r .cost.ahead)"
refs '[]'
out="$(sweep)"
check "#4772 a sweep whose price lookup still fails keeps it unpriced and counts it" "repriced=0 unpriced=1" "$out"
check_eq "#4772 and it stays unpriced" "null" "$(entry "$H" | jq -r .cost.ahead)"
unstatus GET "$JOBS501"
out="$(sweep)"
check "#4772 once the lookup answers the sweep prices it" "repriced=1 unpriced=0" "$out"
check_eq "#4772 with the run's own minutes" "10" "$(entry "$H" | jq -r .cost.ahead)"
upd_world; status GET "$JOBS501" 502; after >/dev/null; unstatus GET "$JOBS501"; run_is 501 in_progress null "$M"; refs '[]'
out="$(sweep)"
check "#4772 a run not ended yet is not priced" "repriced=0 unpriced=1" "$out"
consumed; put GET "repos/$R/actions/runs?head_sha=$MSQ&event=push&per_page=10" '{"workflow_runs":[]}'
out="$(SWEEP_NOW=$(( $(jq -rn '"2033-05-18T04:00:00Z" | fromdateiso8601') + 100 )) sweep)"
check "#4772 with no push run found it is kept for the retention from the merge" "deleted=0 canceled=0 kept=1" "$out"
out="$(SWEEP_NOW=$(( $(jq -rn '"2033-05-18T04:00:00Z" | fromdateiso8601') + 7300 )) sweep)"
check "#4772 and deleted once the retention has passed" "deleted=1" "$out"
# Consumed with no recorded merge time: kept, never deleted, however old.
upd_world; after >/dev/null; refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"; entry_holder_gone
out="$(SWEEP_NOW=$((NOW + 99999999)) sweep)"
check "#4772 a consumed tree with no recorded merge time is kept, never deleted" "deleted=0 canceled=0 kept=1" "$out"
# A branch with no entry here goes by age only, by its exact name, its runs canceled by head.
world; refs "[{\"ref\":\"refs/heads/merge-line/abc\",\"object\":{\"sha\":\"$T2\"}}]"
put GET "repos/$R/git/commits/$T2" '{"committer":{"date":"2033-05-18T03:00:00Z"}}'
put GET "repos/$R/actions/runs?head_sha=$T2&per_page=20" '{"workflow_runs":[{"id":555,"head_branch":"merge-line/abc","status":"queued"},{"id":556,"head_branch":"feat/x","status":"queued"}]}'
put POST "repos/$R/actions/runs/555/cancel" ''
put DELETE "repos/$R/git/refs/heads/merge-line/abc" ''
check "#4772 a young branch with no entry here is kept" "deleted=0 canceled=0 kept=1 orphans=0" "$(sweep)"
out="$(SWEEP_NOW=$(( $(jq -rn '"2033-05-18T03:00:00Z" | fromdateiso8601') + 30001 )) sweep)"
check "#4772 an old branch with no entry here has its run canceled, and is kept while the run ends" "canceled=1 kept=1 orphans=0" "$out"
check_eq "#4772 only its own run is canceled, never a run of another branch on that commit" "1 0" "$(callsof 'runs/555/cancel') $(callsof 'runs/556/cancel')"
put GET "repos/$R/actions/runs?head_sha=$T2&per_page=20" '{"workflow_runs":[{"id":555,"head_branch":"merge-line/abc","status":"completed"},{"id":556,"head_branch":"feat/x","status":"queued"}]}'
out="$(SWEEP_NOW=$(( $(jq -rn '"2033-05-18T03:00:00Z" | fromdateiso8601') + 30001 )) sweep)"
check "#4772 and is deleted by age once its run has ended" "canceled=0 kept=0 orphans=1" "$out"
world; status GET "repos/$R/git/matching-refs/heads/merge-line/?per_page=100" 502
check_eq "#4772 a list GitHub will not give is unreadable, never clean" "sweep: unreadable api-error calls=1" "$(sweep)"

# The line's own calls that send or read with a status keep the allowance floor too (#4841): in a
# run already stopped at it, a tick asks GitHub nothing, not even the switch, and starts no run.
world; tick >/dev/null
printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.held"
rm -f "$LD/ahead/$H.json"; : > "$FX/gh-calls"
out="$(GHA_RUN=held tick)"
check_eq "#4841 a tick in a run stopped at the allowance floor is unreadable for the floor, asking nothing" "tick: unreadable allowance-floor calls=0|0" "$out|$(grep -c . "$FX/gh-calls")"
rm -f "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.held"

ahead_line_result
