#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/ci-reuse-ahead-run.sh"
ACTION="$DIR/../.github/actions/reuse-ahead-run/action.yml"

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:800}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:800}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:400}')"; fi; }

command -v jq > /dev/null 2>&1 || {
  echo "SUITE-NOT-RUN jq is not installed, so the helper's reading of GitHub's answers cannot be exercised"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.reuseahead.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-reuse-ahead-run: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

REPO="owner/repo"
T="1111111111111111111111111111111111111111"
OTHER_T="2222222222222222222222222222222222222222"
B="cccc000000000000000000000000000000000003"
H="bbbb000000000000000000000000000000000002"
M="dddd000000000000000000000000000000000004"
A="aaaa000000000000000000000000000000000001"
OTHER="eeee000000000000000000000000000000000005"
RUN=900
ME=901
NOW=1798000000
WF=".github/workflows/ci.yml"
BRANCH="merge-line/0123456789abcdef"
iso(){ jq -rn --argjson t "$1" '$t | todate'; }

mkdir -p "$TMPROOT/bin"
cat > "$TMPROOT/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
serve(){ if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi; }
case "$1 $2" in
  "api repos/owner/repo/actions/workflows/ci.yml/runs?event=workflow_dispatch&status=success&per_page=100") serve runs.json ;;
  "api repos/owner/repo/actions/runs/"*"/attempts/1/jobs?per_page=100")
    id="${2#repos/owner/repo/actions/runs/}"; serve "jobs-${id%%/*}.json" ;;
  "api repos/owner/repo/actions/runs/"*) serve "run-${2##*/}.json" ;;
  "api repos/owner/repo/git/commits/"*) serve "commit-${2##*/}.json" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$TMPROOT/bin/gh"

n=0
STEPS='steps: [{name: "Set up job", conclusion: "success"}, {name: "run the tests", conclusion: "success"}]'
commit_json(){ jq -nc --arg s "$1" --arg t "$2" --args '{sha: $s, tree: {sha: $t}, parents: [$ARGS.positional[2:][] | {sha: .}]}' "$@"; }
fresh(){
  n=$((n + 1)); C="$TMPROOT/case-$n"; mkdir -p "$C"; : > "$C/calls"
  commit_json "$M" "$T" "$B" "$H" > "$C/commit-$M.json"
  commit_json "$A" "$T" "$B" "$H" > "$C/commit-$A.json"
  jq -nc --arg b "$BRANCH" --arg a "$A" --arg t "$T" --arg at "$(iso $((NOW - 3600)))" \
    '{total_count: 1, workflow_runs: [{id: 900, head_branch: $b, head_sha: $a, head_commit: {tree_id: $t}, created_at: $at}]}' > "$C/runs.json"
  jq -nc --arg b "$BRANCH" --arg a "$A" --arg at "$(iso $((NOW - 3600)))" --arg wf "$WF" \
    '{id: 900, status: "completed", conclusion: "success", path: $wf, repository: {full_name: "owner/repo"}, head_repository: {full_name: "owner/repo"},
      head_sha: $a, head_branch: $b, event: "workflow_dispatch", run_attempt: 1, created_at: $at, actor: {login: "dan"}, triggering_actor: {login: "dan"},
      html_url: "https://github.com/owner/repo/actions/runs/900"}' > "$C/run-900.json"
  jq -nc "{total_count: 2, jobs: [{name: \"reuse\", conclusion: \"success\", $STEPS}, {name: \"test\", conclusion: \"success\", $STEPS}]}" > "$C/jobs-900.json"
}
edit(){ local f="$1"; shift; jq -c "$@" "$C/$f" > "$C/$f.new" && mv "$C/$f.new" "$C/$f"; }
decide(){
  OUT="$(FAKE="$C" REUSE_GH="$TMPROOT/bin/gh" REUSE_REPO="${REUSE_REPO-$REPO}" REUSE_EVENT="${REUSE_EVENT-pull_request}" REUSE_SHA="${REUSE_SHA-$M}" \
    REUSE_HEAD="${REUSE_HEAD-$H}" REUSE_AUTHOR="${REUSE_AUTHOR-dan}" REUSE_WORKFLOW_REF="${REUSE_WORKFLOW_REF-owner/repo/$WF@refs/pull/7/merge}" \
    REUSE_RUN_ID="${REUSE_RUN_ID-$ME}" REUSE_JOBS="${REUSE_JOBS-test}" REUSE_NOW="${REUSE_NOW-$NOW}" bash "$HELPER" 2> "$C/err")"; RC=$?
  ERR="$(cat "$C/err")"
}
full(){
  decide
  check_eq "$1: it exits 0" "0" "$RC"
  check_eq "$1: nothing is written for GITHUB_OUTPUT, so every job runs" "" "$OUT"
  check "$1: the log says the run is in full" "Running in full: " "$ERR"
  [ -z "${2:-}" ] || check "$1: and why" "$2" "$ERR"
}

echo "a run started ahead on exactly this head and this base is stood on (#5694)"
fresh
decide
check_eq "the valid proof exits 0" "0" "$RC"
check "the valid proof says reused" "reused=true" "$OUT"
check "and which jobs it stands for" "reused-jobs=,test," "$OUT"
check "and names the run" "reused-run=$RUN" "$OUT"
check "and the commit that run tested" "reused-sha=$A" "$OUT"
check "and where the run is" "reused-url=https://github.com/owner/repo/actions/runs/$RUN" "$OUT"
. "$DIR/../payload/hooks/lib/reuse-outcome.sh"
if [[ "$ERR" =~ $REUSE_OUTCOME_RE ]]; then
  check_eq "the line the merge helper reads names this tree" "$T" "${BASH_REMATCH[1]}"
  check_eq "this repository" "$REPO" "${BASH_REMATCH[2]}"
  check_eq "the run stood on" "$RUN" "${BASH_REMATCH[3]}"
  check_eq "and the commit it tested" "$A" "${BASH_REMATCH[4]}"
else
  bad "the reuse prints the one line lib/reuse-outcome.sh matches"; echo "  actual: ${ERR:0:600}"
fi
check "the log names the head and the base it stood for" "head $H on base $B" "$ERR"

echo "a reused CI result is never used for a different head or base (#5694)"
fresh; commit_json "$A" "$T" "$B" "$OTHER" > "$C/commit-$A.json"
full "a run that tested another head" "not exactly this run's base $B then its head $H"
fresh; commit_json "$A" "$T" "$OTHER" "$H" > "$C/commit-$A.json"
full "a run that tested this head on another base" "not exactly this run's base $B then its head $H"
fresh; commit_json "$A" "$T" "$H" "$B" > "$C/commit-$A.json"
full "a run whose commit holds the head first and the base second" "not exactly this run's base $B then its head $H"
fresh; commit_json "$A" "$T" "$B" "$H" "$OTHER" > "$C/commit-$A.json"
full "a run whose commit has three parents" "not exactly this run's base $B then its head $H"
fresh; commit_json "$A" "$T" "$H" > "$C/commit-$A.json"
full "a run whose commit has one parent" "not exactly this run's base $B then its head $H"
fresh; commit_json "$M" "$T" "$B" "$OTHER" > "$C/commit-$M.json"
full "this run's own commit is not a merge of the pull request's head" "is not the pull request's head $H"
fresh; commit_json "$M" "$T" "$H" > "$C/commit-$M.json"
full "this run's own commit is not a merge of two parents" "has 1 parent(s)"
fresh; REUSE_HEAD="" full "a run told no pull request head" "names no head"

echo "nor for a different tree"
fresh; commit_json "$A" "$OTHER_T" "$B" "$H" > "$C/commit-$A.json"
full "a run whose commit holds another tree" "holds tree $OTHER_T, not $T"
fresh; edit runs.json --arg t "$OTHER_T" '.workflow_runs[0].head_commit.tree_id = $t'
full "no run listed for this tree" "no run of $WF started ahead on a merge-line/ branch tested tree $T"
check_eq "and no run is read by its id" "0" "$(grep -c 'actions/runs/900' "$C/calls")"
fresh; edit runs.json '.workflow_runs = []'
full "no run listed at all" "no run of $WF started ahead"

echo "only a run that passed, once, by hand on a merge-line/ branch, of this workflow, in this repository, started by the pull request's author"
fresh; edit run-900.json '.conclusion = "failure"'
full "a run that failed" "ended in failure, not success"
fresh; edit run-900.json '.status = "in_progress" | .conclusion = null'
full "a run still going" "is in_progress, not completed"
fresh; edit run-900.json '.run_attempt = 2'
full "a run that passed on a second attempt" "attempt 2"
fresh; edit run-900.json '.path = ".github/workflows/other.yml"'
full "a run of another workflow" "is of workflow .github/workflows/other.yml, not $WF"
fresh; edit run-900.json '.repository.full_name = "other/repo"'
full "a run of another repository" "belongs to other/repo"
fresh; edit run-900.json '.head_repository.full_name = "fork/repo"'
full "a run of a fork's head" "a fork"
fresh; edit run-900.json '.head_repository = null'
full "a run whose head repository is gone" "a fork"
fresh; edit run-900.json '.event = "pull_request"'
full "a pull request's own run" "is a pull_request run"
fresh; edit run-900.json '.head_branch = "feat/x"'
full "a run by hand on a branch outside merge-line/" "on 'feat/x'"
fresh; edit run-900.json '.actor.login = "somebody"'
full "a run somebody else started" "started by 'somebody'"
fresh; edit run-900.json '.triggering_actor.login = "somebody"'
full "a run somebody else ran again" "run by 'somebody'"
fresh; REUSE_AUTHOR="" full "a run told no pull request author" "names no author"
fresh; edit run-900.json --arg o "$OTHER" '.head_sha = $o'
full "a run whose record names another commit than the list did" "the list named $A"
fresh; REUSE_RUN_ID=900 full "this run itself" "no run of $WF started ahead"

echo "never for a job the run started ahead did not itself run to success"
fresh; edit jobs-900.json '.jobs[1].conclusion = "skipped"'
full "a job the run started ahead skipped" "job 'test' ended as skipped"
fresh; edit jobs-900.json '.jobs = [.jobs[0]] | .total_count = 1'
full "a job the run started ahead does not have" "has no job named 'test'"
fresh; edit jobs-900.json "[{$STEPS}][0] as \$s | .jobs = [{name: \"reuse\", conclusion: \"success\"} + \$s, {name: \"test (macos-26)\", conclusion: \"success\"} + \$s, {name: \"test (ubuntu)\", conclusion: \"skipped\"} + \$s] | .total_count = 3"
full "one of a job's matrix of runs skipped" "job 'test (ubuntu)' ended as skipped"
fresh; edit jobs-900.json "[{$STEPS}][0] as \$s | .jobs = [{name: \"reuse\", conclusion: \"success\"} + \$s, {name: \"test (macos-26)\", conclusion: \"success\"} + \$s, {name: \"test (ubuntu)\", conclusion: \"success\"} + \$s, {name: \"lint / eslint\", conclusion: \"success\"} + \$s] | .total_count = 4"
REUSE_JOBS="test, lint" decide
check "every run of a job's matrix passed, and a job called through another workflow: reused" "reused=true" "$OUT"
check "and the jobs stood for are named one by one, for each job's own condition to read" "reused-jobs=,test,lint," "$OUT"
fresh; REUSE_JOBS="test,lint" full "one of two jobs named is not in the run started ahead" "has no job named 'lint'"
fresh; REUSE_JOBS="" full "no job named to stand for" "names no job"

echo "nor for a job that passed with a step it did not run: a step a start by hand skips runs in neither run otherwise"
fresh; edit jobs-900.json '.jobs[1].steps += [{name: "check the pull request base and head", conclusion: "skipped"}]'
full "a job that passed with a step skipped" "job 'test' did not run its step 'check the pull request base and head' (skipped)"
fresh; edit jobs-900.json "[{$STEPS}][0] as \$s | .jobs = [{name: \"reuse\", conclusion: \"success\"} + \$s, {name: \"test (macos-26)\", conclusion: \"success\"} + \$s, {name: \"test (ubuntu)\", conclusion: \"success\", steps: [{name: \"Set up job\", conclusion: \"success\"}, {name: \"upload the log\", conclusion: \"skipped\"}]}] | .total_count = 3"
full "one of a job's matrix of runs passed with a step skipped" "job 'test (ubuntu)' did not run its step 'upload the log' (skipped)"
fresh; edit jobs-900.json '.jobs[1].steps[1].conclusion = null'
full "a job with a step that has no result" "job 'test' did not run its step 'run the tests' (no result)"
fresh; edit jobs-900.json 'del(.jobs[1].steps)'
full "a job whose steps the answer does not name" "names no step of job 'test'"
fresh; edit jobs-900.json '.jobs[1].steps = []'
full "a job with no steps" "names no step of job 'test'"
fresh; edit jobs-900.json '.jobs[0].steps += [{name: "a step of another job", conclusion: "skipped"}]'
decide
check "a step skipped in a job that is not named does not count: reused" "reused=true" "$OUT"
fresh; edit jobs-900.json '.total_count = 140'
full "a run with more jobs than one page" "do not fit the one page read"
fresh; edit jobs-900.json '.jobs = [{name: "reuse", conclusion: "success"}, {name: "testing", conclusion: "success"}] | .total_count = 2'
full "a job whose name only begins with the one named" "has no job named 'test'"

echo "a run older than a pass stands is not stood on"
fresh; edit run-900.json --arg at "$(iso $((NOW - 90000)))" '.created_at = $at'
full "a run started 25 hours ago" "25 hours ago"
fresh; edit run-900.json --arg at "$(iso $((NOW + 600)))" '.created_at = $at'
full "a run stamped later than this runner's clock" "later than this runner's clock"
fresh; edit run-900.json '.created_at = "soon"'
full "a run with no time it was started" "no time it was started"
fresh; edit run-900.json --arg at "$(iso $((NOW - 86399)))" '.created_at = $at'
decide
check "a run started just inside 24 hours is stood on" "reused=true" "$OUT"

echo "only a pull request's own run stands on one, and a run by hand never does, so a reuse never chains"
for ev in workflow_dispatch push schedule merge_group; do
  fresh; REUSE_EVENT="$ev" full "a $ev run" "this is a '$ev' run"
  check_eq "a $ev run asks GitHub nothing" "" "$(cat "$C/calls")"
done

echo "anything that cannot be read is the run in full"
fresh; rm -f "$C/commit-$M.json"; full "this run's commit unread" "could not read commit $M"
fresh; rm -f "$C/runs.json"; full "the list of runs unread" "could not list the runs"
fresh; rm -f "$C/run-900.json"; full "the run unread" "could not read run 900"
fresh; rm -f "$C/commit-$A.json"; full "the run's commit unread" "could not read commit $A"
fresh; rm -f "$C/jobs-900.json"; full "the run's jobs unread" "could not read the jobs of run 900"
fresh; printf 'not json\n' > "$C/runs.json"; full "a list that is not JSON" "could not read GitHub's list"
fresh; printf '{"message":"x"}\n' > "$C/runs.json"; full "a list that is not a list of runs" "could not read GitHub's list"
fresh; printf 'not json\n' > "$C/commit-$A.json"; full "a commit that is not JSON" "holds tree none"
fresh; REUSE_SHA="main" full "a commit named by something other than its whole id" "not a whole commit id"
fresh; REUSE_WORKFLOW_REF="owner/repo/scripts/ci.yml@refs/pull/7/merge" full "a workflow outside .github/workflows" "names no workflow file"
fresh; REUSE_WORKFLOW_REF="other/repo/$WF@refs/pull/7/merge" full "a workflow of another repository" "names no workflow file"
fresh; REUSE_REPO="" full "no repository named" "no repository was named"
fresh; REUSE_NOW="soon" full "a clock that is not a number" "this runner's clock"

echo "the action hands the helper what a pull request run knows"
action="$(cat "$ACTION" 2>/dev/null)"
check "it runs the helper" 'tools/ci-reuse-ahead-run.sh' "$action"
check "appending what it prints to the step's outputs" '>> "$GITHUB_OUTPUT"' "$action"
for pair in 'REUSE_REPO: ${{ github.repository }}' 'REUSE_EVENT: ${{ github.event_name }}' 'REUSE_SHA: ${{ github.sha }}' \
  'REUSE_HEAD: ${{ github.event.pull_request.head.sha }}' 'REUSE_AUTHOR: ${{ github.event.pull_request.user.login }}' \
  'REUSE_WORKFLOW_REF: ${{ github.workflow_ref }}' 'REUSE_RUN_ID: ${{ github.run_id }}' 'REUSE_JOBS: ${{ inputs.jobs }}' 'GH_TOKEN: ${{ inputs.github-token }}'; do
  check "it passes ${pair%%:*}" "$pair" "$action"
done
check "its reused output is the helper's" 'value: ${{ steps.decide.outputs.reused }}' "$action"
check "and so is the list of jobs stood for" 'value: ${{ steps.decide.outputs.reused-jobs }}' "$action"
for out in reused reused-jobs reused-run reused-sha reused-url; do
  check "what the helper prints as $out is an output of the action" "value: \${{ steps.decide.outputs.$out }}" "$action"
done
check "it tells a workflow to gate each job on its own name" "!contains(needs.reuse.outputs.reused-jobs, ',<the job>,')" "$action"
check "and to run the job when the decision itself failed" '!cancelled() && ' "$action"
check "it tells a workflow to put the time limit on the step that calls it" 'Put timeout-minutes on the step that calls this action, below the job' "$action"
check "because a step stopped at its limit fails the job, which runs the gated jobs" 'a step stopped at its limit fails the job, and the gated jobs then run' "$action"
check "where the job's own limit ends it as cancelled, and the gated jobs are skipped" 'ends as cancelled and the gated jobs are skipped' "$action"
check_not "it no longer says that a decision that times out runs every job, which the job's own limit does not do" 'times out' "$(tr '\n' ' ' <<< "$action" | tr -s ' ')"
check_not "it no longer tells a workflow to gate on the one word, which skips a job nobody named" "reused != 'true'" "$action"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
