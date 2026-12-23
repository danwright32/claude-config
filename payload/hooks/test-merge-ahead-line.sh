#!/usr/bin/env bash
# Tests for the merge line at depth 2 in lib/merge-ahead.sh (claude-config#4772): tick (the run next
# behind the holder builds main + PR1 + PR2 on GitHub and starts its ahead run), at-turn, after-update,
# the spending brake, record-merge's note on the tree a merge consumed, and the sweep. GitHub is a
# fake gh on PATH answering from fixture files by method and endpoint, logging every call, so nothing
# reaches the network.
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
# 1. tick builds main + PR1 + PR2 on GitHub, ledger first, and starts its ahead run.
# =================================================================================================
world
out="$(tick)"; rc=$?
check_eq "#4772 tick answers with exit 0" "0" "$rc"
check "#4772 a first tick starts the ahead run and names it" "tick: running run=501 " "$out"
check_eq "#4772 the tree is named by the base, the ordered pull requests and heads and the workflows" "yes" "$([ -f "$LD/ahead/$H.json" ] && echo yes || echo no)"
check_eq "#4772 its branch is merge-line/ and the name's first sixteen" "$B" "$(entry "$H" | jq -r .branch)"
check "#4772 the branch is made at the holder's head" "api -X POST repos/$R/git/refs -f ref=refs/heads/$B -f sha=$H1" "$(cat "$FX/gh-calls")"
check "#4772 the second head is merged into it by the merges API" "api -X POST repos/$R/merges -f base=$B -f head=$H2" "$(cat "$FX/gh-calls")"
check_eq "#4772 the entry records the merge commit the line made" "$M" "$(entry "$H" | jq -r .merge_sha)"
check "#4772 the run is started by hand on that branch with the ahead input" "api -X POST repos/$R/actions/workflows/tests.yml/dispatches -f ref=$B -f inputs[ahead]=true" "$(cat "$FX/gh-calls")"
check_eq "#4772 and found by its head, its id recorded" "501" "$(entry "$H" | jq -r '.runs[0].id')"
check_eq "#4772 the entry is held by this run's ticket and pid" "5 $$" "$(entry "$H" | jq -r '"\(.holder.ticket) \(.holder.pid)"')"
check_not "#4772 no run is ever started on a pull request's head" "dispatches -f ref=$H1" "$(cat "$FX/gh-calls")"
check_eq "#4772 every ref the line writes is under merge-line/" "" "$(grep -e '-X POST repos/acme/widget/git/refs' -e '-X DELETE repos/acme/widget/git/refs' "$FX/gh-calls" | grep -v 'merge-line/')"
check_eq "#4772 no dispatch names a commit that is a pull request's head" "" "$(grep dispatches "$FX/gh-calls" | grep -e "$H1" -e "$H2")"
# Run again on the same main and heads: nothing is built or started twice.
before="$(grep -c -e '-X POST' "$FX/gh-calls")"
out="$(tick)"
check "#4772 a second tick reports the same run" "tick: running run=501" "$out"
check_eq "#4772 and writes nothing to GitHub" "$before" "$(grep -c -e '-X POST' "$FX/gh-calls")"

# Crash and rerun: the merge fails after the branch was made; the next tick adopts the branch (a 422
# read back at the holder's head) and goes on from there, once.
world
status POST "repos/$R/merges" 502
out="$(tick)"
check "#4772 a merge GitHub refuses is unreadable, never a pass" "tick: unreadable api-error merging into $B (502)" "$out"
check_eq "#4772 the entry stays at the step it reached" "ref-created" "$(entry "$H" | jq -r .state)"
unstatus POST "repos/$R/merges"
out="$(tick)"
check "#4772 the rerun goes on from the branch already made" "tick: running run=501" "$out"
check_eq "#4772 and the branch was made once" "1" "$(callsof "POST repos/$R/git/refs")"
# Killed after the merge landed and before the ledger said so: the retried merge gets GitHub's 204,
# and the branch already holding the merge of both heads is adopted, never declined.
world
tick >/dev/null
f="$LD/ahead/$H.json"; jq -c '.state = "ref-created" | .merge_sha = null | .runs = []' "$f" > "$f.t" && mv "$f.t" "$f"
put POST "repos/$R/merges" ''
put GET "repos/$R/git/ref/heads/$B" "{\"object\":{\"sha\":\"$M\"}}"
put GET "repos/$R/git/commits/$M" "{\"parents\":[{\"sha\":\"$H1\"},{\"sha\":\"$H2\"}]}"
out="$(tick)"
check "#4772 a merge that landed before a kill is adopted on the retry's 204" "tick: running run=501" "$out"
check_eq "#4772 and the entry records that merge, not nothing-to-merge" "dispatched $M" "$(entry "$H" | jq -r '"\(.state) \(.merge_sha)"')"
check_eq "#4772 and its branch is kept" "0" "$(callsof "DELETE repos/$R/git/refs/heads/$B")"
# A 204 with the branch still at the holder's head is a real nothing to merge.
world
put POST "repos/$R/merges" ''
put GET "repos/$R/git/ref/heads/$B" "{\"object\":{\"sha\":\"$H1\"}}"
check "#4772 a 204 with the branch still at the holder's head is nothing to merge" "tick: off nothing-to-merge" "$(tick)"
# A branch already there at the holder's head (a run that crashed before recording it) is adopted.
world
entry_dir="$LD/ahead"; mkdir -p "$entry_dir"
status POST "repos/$R/git/refs" 422
put GET "repos/$R/git/ref/heads/$B" "{\"object\":{\"sha\":\"$H1\"}}"
out="$(tick)"
check "#4772 a branch already made at the holder's head is adopted" "tick: running run=501" "$out"
# One holding anything else is never built on.
world
status POST "repos/$R/git/refs" 422
put GET "repos/$R/git/ref/heads/$B" "{\"object\":{\"sha\":\"$T2\"}}"
put GET "repos/$R/git/commits/$T2" "{\"parents\":[{\"sha\":\"$T\"}]}"
out="$(tick)"
check "#4772 a branch of that name holding another commit is refused" "tick: off branch-taken $B" "$out"
check_eq "#4772 and nothing is merged into it or started" "0 0" "$(callsof "repos/$R/merges") $(callsof dispatches)"
# A dispatch whose run GitHub has not shown yet is looked for again at the next tick, never sent twice.
world
rm -f "$FX/$(key GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5")"
put GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5" '{"workflow_runs":[]}'
out="$(tick)"
check "#4772 a run not shown yet is reported as started, its id pending" "tick: started branch=$B run=pending" "$out"
out="$(tick)"
check_eq "#4772 the next tick does not dispatch again" "1" "$(callsof dispatches)"
# The dispatch is written down before it is sent, so a kill between leaves a record the sweep can find.
world
printf '%s' "$LD/ahead/$H.json" > "$FX/$(key POST "repos/$R/actions/workflows/tests.yml/dispatches").snap"
tick >/dev/null
check_eq "#4772 the ledger records the dispatch before it is sent" "tests.yml true" "$(jq -r '.runs[0] | "\(.workflow) \(.dispatched)"' "$FX/$(key POST "repos/$R/actions/workflows/tests.yml/dispatches").snapped" 2>/dev/null)"
# A dispatch recorded and never sent (a kill between the record and the send) shows no run: past a
# few minutes it is read as never started, said, and sent again, never left for the turn to cancel.
RUNS_KEY="$(key GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5")"
unsent(){ world; tick >/dev/null; local f="$LD/ahead/$H.json"
  jq -c --argjson at "$1" '.runs = [{workflow: "tests.yml", id: null, dispatched: true, at: $at}] | .state = "dispatched"' "$f" > "$f.t" && mv "$f.t" "$f"
  rm -f "$FX/$RUNS_KEY".[0-9]*; put GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5" '{"workflow_runs":[]}'; }
unsent "$((NOW - 600))"; out="$(tick)"
check "#4772 a dispatch recorded minutes ago that started no run is said as never started and sent again" "resent=tests.yml" "$out"
check_eq "#4772 so it is sent twice in all" "2" "$(callsof dispatches)"
unsent "$((NOW - 10))"; out="$(tick)"
check_not "#4772 one recorded seconds ago is waited for, never sent again" "resent=" "$out"
check_eq "#4772 and not sent again" "1" "$(callsof dispatches)"
# Only a lookup that read GitHub's list of runs may say no run started: a refused lookup, or an
# answer that is not that list, leaves the record as it is for the next tick, said as unreadable.
unsent "$((NOW - 600))"; status GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5" 502; out="$(tick)"
check "#4772 a refused lookup of runs is said as unreadable" "tick: unreadable api-error runs of $B" "$out"
check_eq "#4772 and the old dispatch is not sent again" "1" "$(callsof dispatches)"
check_eq "#4772 and its record is kept for the next tick" "true" "$(jq -r '.runs[0].dispatched' "$LD/ahead/$H.json")"
unstatus GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5"
for body in 'not json' '{"message":"Server Error"}'; do
  unsent "$((NOW - 600))"; put GET "repos/$R/actions/workflows/tests.yml/runs?branch=$B&event=workflow_dispatch&head_sha=$M&per_page=5" "$body"; out="$(tick)"
  check "#4772 a runs answer that is not a list of runs ($body) is said as unreadable" "tick: unreadable api-error runs of $B" "$out"
  check_eq "#4772 and the old dispatch is not sent again ($body)" "1" "$(callsof dispatches)"
done
# A dispatch GitHub refuses is taken back out of the record, so the next tick sends it again.
world; status POST "repos/$R/actions/workflows/tests.yml/dispatches" 502
check "#4772 a dispatch GitHub refuses is unreadable" "tick: unreadable api-error dispatch of tests.yml on $B (502)" "$(tick)"
check_eq "#4772 and leaves no dispatch in the record" "merged 0" "$(entry "$H" | jq -r '"\(.state) \(.runs | length)"')"
unstatus POST "repos/$R/actions/workflows/tests.yml/dispatches"
check "#4772 so the next tick sends it" "tick: running run=501" "$(tick)"

# =================================================================================================
# 2. Ineligible pairs, and a switch that does not ask for the line, write nothing to GitHub.
# =================================================================================================
nowrite(){ check_eq "#4772 $1: nothing is written to GitHub" "" "$(grep -e '-X POST' -e '-X DELETE' "$FX/gh-calls" 2>/dev/null)"; }
world; put GET "repos/$R/pulls/2" "$(pull 2 "$H2" teammate)"; out="$(tick)"
check "#4772 a teammate's pull request is never tested ahead" "tick: off not-own" "$out"; nowrite "a teammate's pull request"
# A helper merging as gh's active account names none: the account is the one gh answers as.
world; put GET "repos/$R/pulls/2" "$(pull 2 "$H2" teammate)"; put GET user '{"login":"helper"}'
out="$(bash "$MA" tick --repo "$R" --pr 2 --holder-pr 1 --ticket 5 --pid $$ --now "$NOW" 2>/dev/null)"
check "#4772 with no account named, the login gh answers as is judged as the merging account" "tick: off not-own" "$out"
check_eq "#4772 read once" "1" "$(callsof '^api user$')"
world; put GET user '{"login":"teammate"}'
out="$(bash "$MA" tick --repo "$R" --pr 2 --holder-pr 1 --ticket 5 --pid $$ --now "$NOW" 2>/dev/null)"
check "#4772 and a login the switch does not list is no account of the line's" "tick: off account-not-listed" "$out"
world; out="$(bash "$MA" tick --repo "$R" --pr 2 --holder-pr 1 --ticket 5 --pid $$ --now "$NOW" 2>/dev/null)"
check "#4772 a login gh will not give is unreadable, never a guess" "tick: unreadable api-error user" "$out"; nowrite "an unread login"
world; put GET "repos/$R/pulls/2/files?per_page=100&page=1" '[{"filename":".github/workflows/tests.yml"}]'; out="$(tick)"
check "#4772 a pull request touching a reuse input is ineligible, by the one predicate" "tick: off ineligible reuse-input:2" "$out"; nowrite "a reuse input"
world; put GET "$(recentq acme/other)" '{"total_count":2}'; out="$(tick)"
check "#4772 jobs queued in the owner's recently pushed repositories hold the ahead run back" "tick: off ineligible queue:both" "$out"; nowrite "jobs queued"
# The holder's own run, queued at the head the line waits on, is not a reason to hold back.
world; put GET "$(recentq "$R")" '{"total_count":2}'
put GET "$(recentq "$R" "$H1")" '{"total_count":2}'
check "#4772 runs queued at the holder's head are left out of the queue" "tick: running run=501" "$(tick)"
world; put GET "$(recentq "$R")" '{"total_count":3}'
put GET "$(recentq "$R" "$H1")" '{"total_count":2}'
check "#4772 and any other queued run still holds it back" "tick: off ineligible queue:both" "$(tick)"
# GitHub can leave a run queued for ever with no job in it, so a run queued over an hour ago is not load.
world; put GET "$(oldq "$R")" '{"total_count":6}'; put GET "$(oldq acme/other)" '{"total_count":3}'; out="$(tick)"
check "#5069 runs queued over an hour ago do not hold the ahead run back" "tick: running run=501" "$out"
check "#5069 and how many were left out is said, so a stuck run stays visible" "9 runs queued before $CUT" "$(cat "$WORKDIR/stderr")"
world; put GET "$(oldq acme/other)" '{"total_count":9}'; put GET "$(recentq acme/other)" '{"total_count":1}'; out="$(tick)"
check "#5069 a recent queued run still holds it back, and the old ones are named beside it" "tick: off ineligible queue:both all=queue:both stale-queued=9" "$out"
world; status GET "$(oldq acme/other)" 502; out="$(tick)"
check "#5069 a count of old runs GitHub did not give is unreadable, never a zero" "tick: unreadable api-error queued runs of acme/other" "$out"
world; put GET "repos/$R/pulls/1" "$(pull 1 "$H1" helper main Bot)"; out="$(tick)"
check "#4772 a bot's pull request never enters a tree" "tick: off ineligible bot:1" "$out"; nowrite "a bot"
world; put POST graphql_2 '{"data":{"repository":{"pullRequest":{"closingIssuesReferences":{"totalCount":1,"nodes":[{"title":"Match the settled design"}]}}}}}'; out="$(tick)"
check "#4772 a pull request closing a Match the settled design issue is ineligible" "tick: off ineligible design-issue:2" "$out"
world; put GET "repos/$R/rules/branches/main" '[{"type":"pull_request","parameters":{"required_approving_review_count":1}}]'; out="$(tick)"
check "#4772 a required approval with the bypass applying stays eligible (the line's own pull requests)" "tick: running run=501" "$out"
world; put GET "repos/$R/pulls/1" "$(pull 1 "$H1")"; put GET "repos/$R/compare/$T...$H1" '{"behind_by":1}'; out="$(tick)"
check "#4772 a holder not yet up to date with main is waited for" "tick: wait holder-behind" "$out"; nowrite "a holder behind main"
world; put GET "repos/$R/contents/.github/workflows/tests.yml?ref=$T" "$WF_NO_AHEAD"; out="$(tick)"
check "#4772 a workflow on main that does not declare the ahead input is never started" "tick: off undeclared tests.yml" "$out"; nowrite "an undeclared workflow"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.depth = 3')"; out="$(tick)"
check "#4772 a switch asking for more depth than is built is refused" "tick: off depth-unbuilt 3" "$out"
check_eq "#4772 and asks GitHub nothing past the switch" "1" "$(grep -c . "$FX/gh-calls")"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.depth = 1')"; out="$(tick)"
check "#4772 depth 1 is no ahead test" "tick: off depth-1" "$out"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c 'del(.testAhead)')"; out="$(tick)"
check "#4772 a switch on for the line's scaffolding but not for ahead tests starts nothing" "tick: off ahead-off" "$out"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.accounts = ["someone"]')"; out="$(tick)"
check "#4772 an account the switch does not name never starts an ahead run" "tick: off account-not-listed" "$out"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.brake = {min_merges: 2.5}')"; out="$(tick)"
check "#4772 a brake setting that is not a whole number is malformed" "tick: off malformed-brake" "$out"
world; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/OFF"; out="$(tick)"
check "#4772 the OFF file on this Mac starts nothing and asks nothing" "tick: off off-file calls=0" "$out"
# A personal account's queue is readable only by its owner: for another account the clause is not
# applied, which the predicate's answer names, and the ahead run goes on.
world; put GET "repos/$R" '{"default_branch":"main","private":false,"owner":{"type":"User","login":"acme"}}'; out="$(tick)"
check "#4772 a personal account's queue unreadable by another account is not applied, and the run goes on" "tick: running run=501" "$out"
check_eq "#4772 no queue is read for it" "0" "$(callsof 'actions/runs?status=queued')"

# =================================================================================================
# 3. A move cancels by the recorded id and builds again from the new main; a merge conflict and a red
#    ahead run each answer for themselves.
# =================================================================================================
world; tick >/dev/null
main_at "$T2"; put GET "repos/$R/compare/$T2...$H1" '{"behind_by":0}'; workflows_at "$T2"
built "$T2" "$H1" "$H2" "$MSQ" 502
out="$(tick)"
check "#4772 an outside move of main cancels the run and builds again from the new main" "prev=outside-move:$T2" "$out"
check "#4772 the old run is canceled by its recorded id" "api -X POST repos/$R/actions/runs/501/cancel" "$(cat "$FX/gh-calls")"
check "#4772 the old branch is deleted by its exact name" "api -X DELETE repos/$R/git/refs/heads/$B" "$(cat "$FX/gh-calls")"
check_eq "#4772 the old entry is canceled with why" "canceled outside-move:$T2" "$(entry "$H" | jq -r '"\(.state) \(.why)"')"
check_eq "#4772 the new tree is its own entry, its restart counted" "1" "$(entry "$H_T2" | jq -r .restarts)"
# A new head on the second pull request does the same.
world; tick >/dev/null
put GET "repos/$R/pulls/2" "$(pull 2 "$H2B")"; built "$T" "$H1" "$H2B" "$MSQ" 502
out="$(tick)"
check "#4772 a new head on the second pull request cancels and builds again" "prev=new-head-2:$H2B" "$out"
# A run whose head is not the line's commit is never canceled.
world; tick >/dev/null
run_is 501 in_progress null "$H2"
main_at "$T2"; put GET "repos/$R/compare/$T2...$H1" '{"behind_by":0}'; workflows_at "$T2"; built "$T2" "$H1" "$H2" "$MSQ" 502
tick >/dev/null
check_eq "#4772 a recorded run whose head is not the line's commit is not canceled" "0" "$(callsof 'runs/501/cancel')"
# At most two rebuilds per wait.
world; tick >/dev/null
for i in 1 2 3; do
  nt="$(sha "$i" c)"; main_at "$nt"; put GET "repos/$R/compare/$nt...$H1" '{"behind_by":0}'; workflows_at "$nt"; built "$nt" "$H1" "$H2" "$MSQ" "50$((i + 2))"
  out="$(tick)"
done
check "#4772 a third move in one wait builds no more" "tick: off restarts-spent" "$out"
check "#4933 nor does the next tick of that wait, which finds no live tree" "tick: off restarts-spent" "$(tick)"
# A conflict between the two pull requests: no ahead test, its branch deleted, nothing started.
world; status POST "repos/$R/merges" 409
out="$(tick)"
check "#4772 a merge conflict is its own answer" "tick: conflict branch=$B" "$out"
check_eq "#4772 its branch is deleted and nothing is started" "1 0" "$(callsof "DELETE repos/$R/git/refs/heads/$B") $(callsof dispatches)"
out="$(tick)"
check "#4772 the same conflicting tree is not built again" "tick: conflict" "$out"
check_eq "#4772 and its branch was made once" "1" "$(callsof "POST repos/$R/git/refs")"
# A merge commit with any parents but the two heads, holder first, is refused.
world; put POST "repos/$R/merges" "{\"sha\":\"$M\",\"parents\":[{\"sha\":\"$H2\"},{\"sha\":\"$H1\"}]}"
out="$(tick)"
check "#4772 a merge commit whose first parent is not the holder's head is refused" "tick: off not-two-parents" "$out"
check_eq "#4772 and never started" "0" "$(callsof dispatches)"
# A red ahead run names its failing job, for the helper's status line.
world; tick >/dev/null
run_is 501 completed failure "$M"
put GET "repos/$R/actions/runs/501/jobs?per_page=100" '{"jobs":[{"name":"lint","conclusion":"success"},{"name":"suite (part 2)","conclusion":"failure"}]}'
out="$(tick)"
check "#4772 a red ahead run is said with the job that failed" "tick: failed run=501 url=https://github.com/$R/actions/runs/501" "$out"
check "#4772 the job named last, words and all" "job=suite (part 2)" "$out"

# =================================================================================================
# 4. The spending brake: the line's own net spend from its ledger, per merged pull request, never
#    total CI spend; a minimum sample; a step down with an expiry; recovery judged only on what came
#    after it; and a new baseline when main's workflows change.
# =================================================================================================
# seed <n> <ahead> <consumer> <outcome> [main push]: n ledger entries of this repository, priced.
seed(){
  local i
  mkdir -p "$LD/ahead"
  for i in $(seq 1 "$1"); do
    jq -nc --arg h "seed$i" --argjson a "$2" --argjson c "$3" --arg o "$4" --argjson mp "${5:-0}" --arg w "$W" --argjson now "$((NOW - 100))" \
      '{h: $h, branch: "merge-line/x", repo: "acme/widget", state: "cleaned", created: $now, workflows_sha: $w, prs: [{pr: 1}, {pr: 99}],
        runs: [{id: 1}], consumer: {outcome: $o}, cost: {ahead: $a, consumer: $c, main_push: $mp}}' > "$LD/ahead/seed$i.json"
  done
}
world; seed 3 20 20 miss-tree; merges 10
out="$(tick)"
check "#4772 wasted ahead runs above the tolerance step the line down, with an expiry" "tick: off brake-tripped until=$((NOW + 86400)) net=6.00 merges=10 tolerance=0" "$out"
check_eq "#4772 a step down writes nothing to GitHub" "" "$(grep -e '-X POST' -e '-X DELETE' "$FX/gh-calls")"
check_eq "#4772 the brake never prices total CI spend" "0" "$(callsof 'actions/runs?created')"
: > "$FX/gh-calls"; out="$(tick)"
check "#4772 while it stands every tick is off, asking GitHub only for the switch, which could turn the brake off" "tick: off brake until=$((NOW + 86400)) calls=1" "$out"
check_eq "#5018 and that one read is the switch" "1" "$(callsof 'contents/.claude/merge-ahead.json')"
world; seed 3 20 20 miss-tree; merges 9
out="$(tick)"
check "#4772 below the minimum sample the brake judges nothing" "tick: running run=501" "$out"
world; seed 10 20 0 hit; merges 10
out="$(tick)"
check "#4772 hits whose real heads skipped what the ahead run ran net to nothing, so it does not trip" "tick: running run=501" "$out"
world; seed 10 20 0 hit 30; merges 10
out="$(tick)"
check "#4772 a full main push after a hit raises the figure" "tick: off brake-tripped until=$((NOW + 86400)) net=30.00" "$out"
# What the brake cannot price or read never counts as nothing: no ahead run starts on it.
world; seed 10 20 0 hit; merges 10
f="$LD/ahead/seed1.json"; jq -c '.cost.ahead = null' "$f" > "$f.t" && mv "$f.t" "$f"
out="$(tick)"
check "#4772 an ahead run whose price could not be read keeps the line off, never counted as 0" "tick: off brake-unpriced entries=1" "$out"
world; seed 10 20 0 hit null; merges 10
out="$(tick)"
check "#4772 a main push whose price could not be read keeps the line off, never counted as 0" "tick: off brake-unpriced entries=10" "$out"
world; seed 10 20 0 hit; merges 10
f="$LD/ahead/seed1.json"; jq -c 'del(.cost.main_push)' "$f" > "$f.t" && mv "$f.t" "$f"
check "#4772 a main push not priced yet is no fault" "tick: running run=501" "$(tick)"
world; seed 10 20 0 hit; merges 10; printf 'not json' > "$LD/ahead/seed1.json"
check "#4772 a ledger entry that cannot be read keeps the line off" "tick: off brake-unreadable" "$(tick)"
world; seed 3 20 20 miss-tree; merges 10; chmod 000 "$LD/merged.jsonl"
out="$(tick)"; chmod 644 "$LD/merged.jsonl"
check "#4772 a merge record that cannot be read keeps the line off, never read as no merges" "tick: off brake-unreadable" "$out"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.brake = {tolerance: 10}')"; seed 3 20 20 miss-tree; merges 10
out="$(tick)"
check "#4772 a net figure under the tolerance does not trip" "tick: running run=501" "$out"
# Recovery: once a step down ends, the samples before it are not judged again.
world; seed 3 20 20 miss-tree; merges 10
printf 'until %s\nsince %s\nwhy x\n' "$((NOW - 10))" "$((NOW - 90000))" > "$LD/brake"
out="$(tick)"
check "#4772 after a step down ends the samples that tripped it are not judged again" "tick: running run=501" "$out"
check_eq "#4772 and its end is kept as where the window starts" "ended $((NOW - 10))" "$(cat "$LD/brake.ended")"
# A change to main's workflows starts the window again.
world; seed 3 20 20 miss-tree; merges 10
printf '%s %s\n' "$(sha 0 9)" "$((NOW - 1000))" > "$LD/workflows"
out="$(tick)"
check "#4772 a change to main's workflows re-baselines the brake" "tick: running run=501" "$out"
check_eq "#4772 the new workflows are recorded from this look" "$W $NOW" "$(cat "$LD/workflows")"
# The brake is turned off for a repository by its switch alone, "brake": "off" (claude-config#5018).
# Then nothing the brake would have said holds an ahead test, a brake already standing included.
brake_off(){ world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.brake = "off"')"; }
brake_off; seed 3 20 20 miss-tree; merges 10
out="$(tick)"
check "#5018 with the brake off in the switch, spend above the tolerance does not step the line down" "tick: running run=501" "$out"
[ ! -e "$LD/brake" ] && ok || bad "#5018 and no brake is written on this Mac"
brake_off; seed 10 20 0 hit; merges 10
f="$LD/ahead/seed1.json"; jq -c '.cost.ahead = null' "$f" > "$f.t" && mv "$f.t" "$f"
check "#5018 with the brake off, an ahead run whose price could not be read does not hold the ahead test" "tick: running run=501" "$(tick)"
brake_off; seed 10 20 0 hit null; merges 10
check "#5018 with the brake off, a main push whose price could not be read does not hold the ahead test" "tick: running run=501" "$(tick)"
brake_off; seed 10 20 0 hit; merges 10; printf 'not json' > "$LD/ahead/seed1.json"
check "#5018 with the brake off, a ledger entry that cannot be read does not hold the ahead test" "tick: running run=501" "$(tick)"
brake_off; seed 3 20 20 miss-tree; merges 10; chmod 000 "$LD/merged.jsonl"
out="$(tick)"; chmod 644 "$LD/merged.jsonl"
check "#5018 with the brake off, a merge record that cannot be read does not hold the ahead test" "tick: running run=501" "$out"
brake_off; mkdir -p "$LD"; printf 'until %s\nsince %s\nwhy x\n' "$((NOW + 1000))" "$((NOW - 100))" > "$LD/brake"
check "#5018 with the brake off, a brake already standing on this Mac does not hold the ahead test" "tick: running run=501" "$(tick)"
# On unless the switch says off: the same standing brake holds under a switch that says nothing of
# it, and any other value in place of "off" is a malformed switch, never a brake that is off.
world; mkdir -p "$LD"; printf 'until %s\nsince %s\nwhy x\n' "$((NOW + 1000))" "$((NOW - 100))" > "$LD/brake"
check "#5018 a brake standing on this Mac holds the ahead test under a switch that does not turn it off" "tick: off brake until=$((NOW + 1000)) calls=1" "$(tick)"
world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c '.brake = {tolerance: 10}')"
mkdir -p "$LD"; printf 'until %s\nsince %s\nwhy x\n' "$((NOW + 1000))" "$((NOW - 100))" > "$LD/brake"
check "#5018 and under a switch that only sets the brake's level" "tick: off brake until=$((NOW + 1000)) calls=1" "$(tick)"
for v in '"on"' '"OFF"' '"of"' '"off "' '""' true false null '["off"]' '{"off":true}' 0; do
  world; put GET "repos/$R/contents/.claude/merge-ahead.json" "$(printf '%s' "$SWITCH" | jq -c --argjson v "$v" '.brake = $v')"; seed 3 20 20 miss-tree; merges 10
  out="$(tick)"
  check "#5018 a switch whose brake is $v is malformed and starts no ahead test, never a brake that is off" "tick: off malformed-brake" "$out"; nowrite "a brake set to $v"
done


ahead_line_result
