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
MA="${MERGE_AHEAD_UNDER_TEST:-$DIR/lib/merge-ahead.sh}"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:2000}"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:2000}"; fi; }

# --- the fake gh. "gh api [-X M] [-H h] [-f k=v]... <endpoint>" is answered from $FX/<M>_<endpoint>,
# every character but letters and digits made _, the method GET unless named (a call with fields and
# no method is a POST, as gh makes it). <key>.<n> answers the nth call of that key, before <key>.
# <key>.status makes it fail with that HTTP status, printing <key> first when there is one. A graphql
# call's key carries its p= field, the pull request it asks about.
BIN="$WORKDIR/bin"; mkdir -p "$BIN"
export FX="$WORKDIR/fx"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FX/gh-calls"
[ "${1:-}" = api ] || { echo "fake gh: only api is faked" >&2; exit 3; }
shift
ep=""; m=""; fields=""; p=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) m="$2"; shift 2 ;;
    -H) shift 2 ;;
    -f|-F) fields=1; case "$2" in p=*) p="${2#p=}" ;; esac; shift 2 ;;
    *) [ -z "$ep" ] && ep="$1"; shift ;;
  esac
done
[ -n "$m" ] || { if [ -n "$fields" ]; then m=POST; else m=GET; fi; }
[ "$ep" = graphql ] && ep="graphql_$p"
key="$(printf '%s_%s' "$m" "$ep" | tr -c 'A-Za-z0-9' '_')"
n=$(( $(cat "$FX/$key.count" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FX/$key.count"
# <key>.snap names a file copied to <key>.snapped as it stood when this call came: what was on disk
# before the write.
[ -e "$FX/$key.snap" ] && cp "$(cat "$FX/$key.snap")" "$FX/$key.snapped" 2>/dev/null
if [ -e "$FX/$key.status" ]; then
  [ -e "$FX/$key" ] && cat "$FX/$key"
  echo "gh: error (HTTP $(cat "$FX/$key.status"))" >&2; exit 1
fi
[ -e "$FX/$key.$n" ] && { cat "$FX/$key.$n"; exit 0; }
[ -e "$FX/$key" ] && { cat "$FX/$key"; exit 0; }
echo "fake gh: unexpected call $m $ep" >&2; exit 3
EOS
chmod +x "$BIN/gh"
export PATH="$BIN:$PATH"
# The allowance floor's state is this suite's own, never the Mac's or a run the shell carries.
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true
key(){ printf '%s_%s' "$1" "$2" | tr -c 'A-Za-z0-9' '_'; }
put(){ printf '%s' "$3" > "$FX/$(key "$1" "$2")"; }      # put <method> <endpoint> <answer>
putn(){ printf '%s' "$4" > "$FX/$(key "$1" "$2").$3"; }  # putn <method> <endpoint> <nth call> <answer>
status(){ printf '%s' "$3" > "$FX/$(key "$1" "$2").status"; }
unstatus(){ rm -f "$FX/$(key "$1" "$2").status"; }
callsof(){ grep -c -e "$1" "$FX/gh-calls" 2>/dev/null || true; }
export MWR_LINE_DIR="$WORKDIR/line"
export MERGE_AHEAD_FIND_WAIT=0
LD="$MWR_LINE_DIR/acme/widget"

R=acme/widget
sha(){ printf '%040d' "$1" | tr 0 "$2"; }
T="$(sha 0 a)"; T2="$(sha 0 b)"; H1="$(sha 0 1)"; H2="$(sha 0 2)"; H2B="$(sha 0 3)"; M="$(sha 0 4)"; W="$(sha 0 5)"
TREE_A="$(sha 0 6)"; TREE_B="$(sha 0 7)"; MSQ="$(sha 0 8)"
NOW=2000000000
# The queue clause's reads: runs queued since an hour before NOW (recent) and those queued before it (old).
CUT="$(jq -rn --argjson n "$NOW" '$n - 3600 | strftime("%Y-%m-%dT%H:%M:%SZ")')"
recentq(){ printf 'repos/%s/actions/runs?status=queued&created=%%3E%%3D%s%s&per_page=1' "$1" "$CUT" "${2:+&head_sha=$2}"; }
oldq(){ printf 'repos/%s/actions/runs?status=queued&created=%%3C%s&per_page=1' "$1" "$CUT"; }
SWITCH='{"enabled":true,"testAhead":true,"depth":2,"workflows":["tests.yml"],"accounts":["helper"],"reuse_inputs":[".github/workflows/*","tools/ci-reuse-green-tree.sh"]}'
WF_YAML='name: tests
on:
  pull_request:
  workflow_dispatch:
    inputs:
      ahead:
        description: started by the merge line
        type: boolean
jobs: {}
'
WF_NO_AHEAD='name: tests
on:
  pull_request:
  workflow_dispatch:
jobs: {}
'
# The branch and ledger name of a tree: the base, the ordered pull requests and heads, the workflows
# and their folder's hash.
tree_h(){ printf '%s 1@%s 2@%s tests.yml %s' "$1" "$2" "$3" "$W" | shasum -a 256 | cut -d ' ' -f 1; }
pull(){ # pull <number> <head> [login] [base] [user type]
  jq -nc --arg h "$2" --arg l "${3:-helper}" --arg b "${4:-main}" --arg t "${5:-User}" \
    '{head: {sha: $h, repo: {full_name: "acme/widget"}}, user: {login: $l, type: $t}, base: {ref: $b}, draft: false, state: "open", changed_files: 1}'
}
world(){ # main at T, PR1 (#1) at H1 holding T, PR2 (#2) at H2, both by helper, eligible, nothing queued
  rm -rf "$FX" "$MWR_LINE_DIR"; mkdir -p "$FX"
  put GET "repos/$R/contents/.claude/merge-ahead.json" "$SWITCH"
  put GET "repos/$R" '{"default_branch":"main","private":true,"owner":{"type":"Organization","login":"acme"}}'
  main_at "$T"
  put GET "repos/$R/pulls/1" "$(pull 1 "$H1")"
  put GET "repos/$R/pulls/2" "$(pull 2 "$H2")"
  put GET "repos/$R/compare/$T...$H1" '{"behind_by":0}'
  put GET "repos/$R/pulls/1/files?per_page=100&page=1" '[{"filename":"a.sh"}]'
  put GET "repos/$R/pulls/2/files?per_page=100&page=1" '[{"filename":"b.sh"}]'
  put GET "repos/$R/rules/branches/main" '[]'
  put POST graphql_1 '{"data":{"repository":{"pullRequest":{"closingIssuesReferences":{"totalCount":0,"nodes":[]}}}}}'
  put POST graphql_2 '{"data":{"repository":{"pullRequest":{"closingIssuesReferences":{"totalCount":0,"nodes":[]}}}}}'
  put GET "orgs/acme/repos?sort=pushed&per_page=5" '[{"full_name":"acme/widget"},{"full_name":"acme/other"}]'
  put GET "$(recentq acme/widget)" '{"total_count":0}'
  put GET "$(recentq acme/widget "$H1")" '{"total_count":0}'
  put GET "$(recentq acme/other)" '{"total_count":0}'
  put GET "$(oldq acme/widget)" '{"total_count":0}'
  put GET "$(oldq acme/other)" '{"total_count":0}'
  workflows_at "$T"
  built "$T" "$H1" "$H2" "$M"
}
main_at(){ put GET "repos/$R/git/ref/heads/main" "{\"object\":{\"sha\":\"$1\"}}"; }
workflows_at(){
  put GET "repos/$R/contents/.github?ref=$1" "[{\"name\":\"workflows\",\"type\":\"dir\",\"sha\":\"$W\"}]"
  put GET "repos/$R/contents/.github/workflows/tests.yml?ref=$1" "$WF_YAML"
}
# built <base> <head 1> <head 2> <merge commit>: GitHub's answers for building that tree, its run 501
# shown at the second look for it, after the dispatch.
built(){
  local h b
  h="$(tree_h "$1" "$2" "$3")"; b="merge-line/${h:0:16}"
  put POST "repos/$R/git/refs" '{}'
  put POST "repos/$R/merges" "{\"sha\":\"$4\",\"parents\":[{\"sha\":\"$2\"},{\"sha\":\"$3\"}]}"
  putn GET "repos/$R/actions/workflows/tests.yml/runs?branch=$b&event=workflow_dispatch&head_sha=$4&per_page=5" 1 '{"workflow_runs":[]}'
  put GET "repos/$R/actions/workflows/tests.yml/runs?branch=$b&event=workflow_dispatch&head_sha=$4&per_page=5" "{\"workflow_runs\":[{\"id\":${5:-501},\"head_sha\":\"$4\"}]}"
  put POST "repos/$R/actions/workflows/tests.yml/dispatches" ''
  run_is "${5:-501}" in_progress null "$4"; put POST "repos/$R/actions/runs/${5:-501}/cancel" ''
  put DELETE "repos/$R/git/refs/heads/$b" ''
}
run_is(){ # run_is <id> <status> <conclusion> <head>
  put GET "repos/$R/actions/runs/$1" "{\"id\":$1,\"status\":\"$2\",\"conclusion\":$( [ "$3" = null ] && echo null || echo "\"$3\""),\"html_url\":\"https://github.com/$R/actions/runs/$1\",\"created_at\":\"2033-05-18T03:30:00Z\",\"head_sha\":\"$4\"}"
}
H="$(tree_h "$T" "$H1" "$H2")"; B="merge-line/${H:0:16}"
tick(){ bash "$MA" tick --repo "$R" --pr 2 --holder-pr 1 --ticket 5 --pid "${TICK_PID:-$$}" --account helper --now "${TICK_NOW:-$NOW}" 2>"$WORKDIR/stderr"; }
entry(){ cat "$LD/ahead/$1.json" 2>/dev/null; }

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
H_T2="$(tree_h "$T2" "$H1" "$H2")"; built "$T2" "$H1" "$H2" "$MSQ" 502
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
merges(){ local i; mkdir -p "$LD"; for i in $(seq 1 "$1"); do printf '{"v":1,"pr":%s,"recorded":%s}\n' "$((100 + i))" "$((NOW - 50))" >> "$LD/merged.jsonl"; done; }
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

# =================================================================================================
# 5. at-turn: when the holder has merged and this run takes the turn.
# =================================================================================================
# The tree's merge commit holds TREE_A, whose reuse record is stored, and one earlier ahead run passed
# in 10m 00s.
AHEAD_RUNS_EP="repos/$R/actions/workflows/tests.yml/runs?event=workflow_dispatch&status=success&per_page=30"
ART_EP="repos/$R/actions/artifacts?name=green-tree-$TREE_A&per_page=20"
ahead_runs(){ put GET "$AHEAD_RUNS_EP" "$1"; }
turn_world(){
  world; tick >/dev/null; main_at "$MSQ"; put GET "repos/$R/git/commits/$MSQ" "{\"tree\":{\"sha\":\"$TREE_A\"}}"; put GET "repos/$R/git/commits/$H1" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "repos/$R/git/commits/$M" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "$ART_EP" "{\"total_count\":1,\"artifacts\":[{\"name\":\"green-tree-$TREE_A\",\"expired\":false}]}"
  ahead_runs '{"workflow_runs":[{"head_branch":"merge-line/aaaa","run_attempt":1,"created_at":"2033-05-17T03:00:00Z","updated_at":"2033-05-17T03:10:00Z"}]}'
}
at_turn(){ bash "$MA" at-turn --repo "$R" --pr 2 --now "$NOW" 2>"$WORKDIR/stderr"; }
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
NH="$(sha 0 d)"
job_json(){ jq -nc --arg s "2033-05-18T03:00:00Z" --arg c "$1" '{total_count: 1, jobs: [{id: 701, status: "completed", started_at: $s, completed_at: $c, labels: ["ubuntu-latest"], runner_group_name: "GitHub Actions", runner_name: "GitHub Actions 2"}]}'; }
upd_world(){
  turn_world; run_is 501 completed success "$M"
  put GET "repos/$R/actions/runs?head_sha=$NH&event=pull_request&per_page=30" '{"workflow_runs":[{"id":601,"status":"completed","path":".github/workflows/tests.yml"}]}'
  put GET "repos/$R/git/commits/$NH" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "repos/$R/git/commits/$M" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "repos/$R/actions/runs/601/jobs?per_page=100" '{"jobs":[{"id":701}]}'
  put GET "repos/$R/actions/jobs/701/logs" "x NOT RUN AGAIN. Tree $TREE_A already passed in run https://github.com/$R/actions/runs/501 on commit $M y"
  put GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:10:00Z)"
  put GET "repos/$R/actions/runs/601/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:02:00Z)"
}
after(){ bash "$MA" after-update --repo "$R" --pr 2 --head "$NH" --now "$NOW" 2>"$WORKDIR/stderr"; }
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
sweep(){ bash "$MA" sweep --repo "$R" --now "${SWEEP_NOW:-$NOW}" --turn-dir "$WORKDIR/turns" --orphan-age 30000 --retention 7200 2>"$WORKDIR/stderr"; }
refs(){ put GET "repos/$R/git/matching-refs/heads/merge-line/?per_page=100" "$1"; }
DEAD=99999999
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
consumed(){ upd_world; after >/dev/null; bash "$MA" record-merge --repo "$R" --pr 2 --head "$NH" --now "$NOW" --sha "$MSQ" --merged-at 2033-05-18T04:00:00Z >/dev/null
  refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"; entry_holder_gone; }
entry_holder_gone(){ local f="$LD/ahead/$H.json"; jq -c --argjson d "$DEAD" '.holder.pid = $d' "$f" > "$f.t" && mv "$f.t" "$f"; }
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

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
