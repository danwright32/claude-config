#!/usr/bin/env bash
# tools/merge-gap-report.sh splits each gap between consecutive merges into a repository's default
# branch, while the later pull request was already waiting, into where the time went: turn wait,
# settle wait, update to first job started, CI, lessons review, approval wait, poll lag and the merge
# itself (claude-config#4769). It joins the merge helper's own timing record where this Mac has one,
# and GitHub's records otherwise, and counts the merges with no record rather than leaving them out
# (L90). Over several windows it gives the spread (L395).
#
# Driven against a fake gh answering from fixture files and a fixture timing record, on a fixed clock.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/merge-gap-report.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:3000}"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:3000}"; fi; }

# --- the fake gh, as in payload/hooks/test-merge-ahead.sh: the endpoint names its answer file.
BIN="$WORKDIR/bin"; mkdir -p "$BIN"
export FX="$WORKDIR/fx"
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance.sh).
export GHA_FAKE_LOG_LIB="$DIR/../payload/hooks/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
# Checkpoints in the suite's own folder; every wait and retry recorded, never slept (L524). The
# recording sleep stands in for GitHub's reset too: it puts the allowance back.
export GH_ALLOWANCE_CHECKPOINT_DIR="$WORKDIR/checkpoints"
export GH_ALLOWANCE_SLEEP="$BIN/fake-sleep"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT GHA_CHECKPOINT GH_ALLOWANCE_NOTICE_FD GHA_FAKE_REMAINING_FILE 2>/dev/null || true
cat > "$BIN/fake-sleep" <<'EOS'
#!/usr/bin/env bash
printf '%s after %s\n' "$1" "$(grep -c . "$FX/gh-calls" 2>/dev/null || echo 0)" >> "$FX/sleeps"
[ -z "${GHA_FAKE_REMAINING_FILE:-}" ] || echo 5000 > "$GHA_FAKE_REMAINING_FILE"
EOS
chmod +x "$BIN/fake-sleep"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FX/gh-calls"
[ "${1:-}" = api ] || { echo "fake gh: only api is faked" >&2; exit 3; }
shift
ep=""; q=""
while [ $# -gt 0 ]; do
  case "$1" in
    -f|-F) case "${2:-}" in query=*) q="${2#query=}" ;; esac; shift 2 ;;
    -X|-H) shift 2 ;;
    *) [ -z "$ep" ] && ep="$1"; shift ;;
  esac
done
# A GraphQL query is answered by the file named after its first pull request alias, graphql_p<n>.
if [ "$ep" = graphql ] && [[ "$q" =~ (p[0-9]+): ]]; then ep="graphql_${BASH_REMATCH[1]}"; fi
key="$(printf '%s' "$ep" | tr -c 'A-Za-z0-9' '_')"
# <name>.502 answers HTTP 502 with gh's log of it, so the helper sees a server error.
[ -e "$FX/$key.502" ] && GHA_FAKE_STATUS="502 Bad Gateway"
# <name>.429 answers a secondary rate limit: HTTP 429 with the allowance left.
[ -e "$FX/$key.429" ] && GHA_FAKE_STATUS="429 Too Many Requests"
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
[ -e "$FX/$key.502" ] && { printf '%s' '{"message":"Server Error"}'; echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
[ -e "$FX/$key.429" ] && { printf '%s' '{"message":"You have exceeded a secondary rate limit"}'; echo "gh: Too Many Requests (HTTP 429)" >&2; exit 1; }
[ -e "$FX/$key.fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
[ -e "$FX/$key" ] && { cat "$FX/$key"; exit 0; }
echo "fake gh: unexpected call $ep" >&2; exit 3
EOS
chmod +x "$BIN/gh"
export PATH="$BIN:$PATH"
key(){ printf '%s' "$1" | tr -c 'A-Za-z0-9' '_'; }
put(){ printf '%s' "$2" > "$FX/$(key "$1")"; }
breaks(){ : > "$FX/$(key "$1").fail"; }
server_errors(){ : > "$FX/$(key "$1").502"; }

R=acme/widget
export MERGE_GAP_DIR="$WORKDIR/out"
export MWR_TIMINGS_DIR="$WORKDIR/timings"
T="$(jq -rn '"2026-11-02T10:00:00Z" | fromdateiso8601')"
iso(){ jq -rn --argjson t "$(( T + $1 ))" '$t | todateiso8601'; }
ep(){ printf '%s' "$(( T + $1 ))"; }
S=2026-11-01T00:00:00Z; U=2026-11-08T00:00:00Z
pulls_ep(){ printf 'repos/%s/pulls?state=closed&base=main&sort=updated&direction=desc&per_page=100&page=%s' "$R" "$1"; }
runs_ep(){ printf 'repos/%s/actions/runs?head_sha=%s&per_page=100&page=%s' "$R" "$1" "$2"; }
# A window's green pull request runs and its failed pushes to main, listed by GitHub's created filter,
# which takes both ends, so a window ends a second before the next begins.
green_ep(){ printf 'repos/%s/actions/runs?event=pull_request&status=success&created=%s..%s&per_page=100&page=%s' "$R" "$1" "$2" "$3"; }
red_ep(){ printf 'repos/%s/actions/runs?branch=main&event=push&status=failure&created=%s..%s&per_page=100&page=%s' "$R" "$1" "$2" "$3"; }
U1=2026-11-07T23:59:59Z
quiet_window(){ # quiet_window <since> <last second>: no green pull request run and no red main run
  put "$(green_ep "$1" "$2" 1)" '{"total_count":0,"workflow_runs":[]}'
  put "$(red_ep "$1" "$2" 1)" '{"total_count":0,"workflow_runs":[]}'
}
# jobs <run id> <step conclusion, or none>: one job, carrying the reuse step or not
jobs(){
  if [ "$2" = none ]; then
    put "repos/$R/actions/runs/$1/jobs?filter=latest&per_page=100&page=1" '{"total_count":1,"jobs":[{"name":"lint","steps":[{"name":"Run","conclusion":"success"}]}]}'
  else
    put "repos/$R/actions/runs/$1/jobs?filter=latest&per_page=100&page=1" "$(jq -nc --arg c "$2" '{total_count: 1, jobs: [{name: "suite", steps: [{name: "Record when the job started", conclusion: "success"}, {name: "Reused a green run of this exact tree", conclusion: $c}]}]}')"
  fi
}
pr(){ # pr <number> <created offset> <merged offset> <head>
  jq -nc --argjson n "$1" --arg c "$(iso "$2")" --arg m "$(iso "$3")" --arg h "$4" \
    '{number: $n, created_at: $c, merged_at: $m, updated_at: $m, head: {sha: $h}, user: {type: "User"}}'
}
# trees <pr> <head> <merge commit tree> <head tree> ...: GitHub's GraphQL answer for those pull
# requests, each aliased p<number>, its last commit being its head.
trees(){
  local items=()
  while [ $# -ge 4 ]; do
    items+=("$(jq -nc --arg n "p$1" --arg h "$2" --arg mt "$3" --arg ht "$4" '{key: $n, value: {headRefOid: $h, mergeCommit: {oid: ("m" + $h), tree: {oid: $mt}}, commits: {nodes: [{commit: {oid: $h, tree: {oid: $ht}}}]}}}')")
    shift 4
  done
  printf '%s\n' "${items[@]}" | jq -sc '{data: {repository: from_entries}}'
}
world(){
  rm -rf "$FX" "$MERGE_GAP_DIR" "$MWR_TIMINGS_DIR" "$GH_ALLOWANCE_CHECKPOINT_DIR"; mkdir -p "$FX" "$MWR_TIMINGS_DIR/acme"
  put "repos/$R" '{"default_branch":"main"}'
  # Four merges: #1, then #2 (waiting before #1 merged, with a timing record), then #3 (opened after
  # #2 merged, so not waiting), then #4 (waiting before #3 merged, with no record). A closed pull
  # request that never merged, and one merged before the window, are on the list too.
  put "$(pulls_ep 1)" "$(jq -sc . <(pr 4 3000 5600 h4) <(pr 3 1600 5000 h3) <(pr 9 0 0 h9 | jq -c '.merged_at = null') <(pr 2 -900 1500 h2) <(pr 1 -5000 0 h1))"
  put "$(pulls_ep 2)" "$(jq -sc . <(pr 0 -900000 -800000 h0))"
  # #2's run: created 25s after its update, its job started 60s later and finished at 880 (fixture
  # times, not measured).
  put "$(runs_ep h2 1)" "$(jq -nc --arg c "$(iso 25)" '{total_count: 1, workflow_runs: [{id: 21, created_at: $c}]}')"
  put "repos/$R/actions/runs/21/jobs?filter=latest&per_page=100&page=1" "$(jq -nc --arg c "$(iso 25)" --arg s "$(iso 85)" --arg e "$(iso 880)" '{total_count: 1, jobs: [{created_at: $c, started_at: $s, completed_at: $e}]}')"
  put "repos/$R/pulls/2/reviews?per_page=100" '[]'
  # #4's run, created before #3 merged: the job waited 100s for a runner and ran to 5300; approved at
  # 5400 (fixture times, not measured).
  # They come over two pages.
  put "$(runs_ep h4 1)" "$(jq -nc --arg c "$(iso 4000)" '{total_count: 2, workflow_runs: [{id: 41, created_at: $c}]}')"
  put "$(runs_ep h4 2)" "$(jq -nc --arg l "$(iso 9000)" '{total_count: 2, workflow_runs: [{id: 42, created_at: $l}]}')"
  # Its jobs come over two pages, the one that finishes last on the second.
  put "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=1" "$(jq -nc --arg c "$(iso 4000)" --arg s "$(iso 4100)" --arg e "$(iso 4500)" '{total_count: 2, jobs: [{created_at: $c, started_at: $s, completed_at: $e}]}')"
  put "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=2" "$(jq -nc --arg c "$(iso 4050)" --arg s "$(iso 4150)" --arg e "$(iso 5300)" '{total_count: 2, jobs: [{created_at: $c, started_at: $s, completed_at: $e}]}')"
  put "repos/$R/pulls/4/reviews?per_page=100" "$(jq -nc --arg a "$(iso 5400)" --arg x "$(iso 5500)" '[{state: "APPROVED", submitted_at: $a}, {state: "COMMENTED", submitted_at: $x}]')"
  # #2's timing record: joined the line 600s before #1 merged, took the turn 10s after, updated at 20,
  # checks green at 900, review done at 960, merge sent at 1400 (fixture times, not measured). An older
  # stopped run of #2 is there too, and two lines that are not records: a line cut short, before them,
  # and a JSON value that is not an object, after.
  printf '{"v":1,"pr":\n' > "$MWR_TIMINGS_DIR/acme/widget.jsonl"
  jq -nc --argjson j "$(ep -600)" --argjson t "$(ep 10)" --argjson u "$(ep 20)" --argjson g "$(ep 900)" --argjson r "$(ep 960)" --argjson m "$(ep 1400)" \
    '{v: 1, repo: "acme/widget", pr: 2, outcome: "merged", exit: 0, head: "h2", started: $j, ended: ($m + 5), turn_joined: [$j], turn_taken: [$t],
      updates: [$u], settle_waits: [], checks_green: [{head: "h1x", at: ($u - 100)}, {head: "h2", at: $g}], review_done: [{head: "h2", at: $r}], merge_sent: [$m]}' >> "$MWR_TIMINGS_DIR/acme/widget.jsonl"
  jq -nc --argjson j "$(ep -4000)" '{v: 1, repo: "acme/widget", pr: 2, outcome: "stopped", exit: 1, head: "h2", started: $j, ended: ($j + 50), turn_joined: [$j], turn_taken: [], updates: [], settle_waits: [], checks_green: [], review_done: [], merge_sent: []}' >> "$MWR_TIMINGS_DIR/acme/widget.jsonl"
  printf '[1,2]\n' >> "$MWR_TIMINGS_DIR/acme/widget.jsonl"
  # The window's green pull request runs, newest first: two of workflow 7, which carries the reuse
  # step (501 stood on an earlier run, 502 ran in full), and two of workflow 8, which does not.
  put "$(green_ep "$S" "$U1" 1)" '{"total_count":4,"workflow_runs":[{"id":501,"workflow_id":7},{"id":503,"workflow_id":8},{"id":502,"workflow_id":7},{"id":504,"workflow_id":8}]}'
  jobs 501 success; jobs 502 skipped; jobs 503 none
  # Its failed pushes to main: 601 merged #11, whose last run of the same workflow was green; 602
  # merged #12, whose last run of it was red; 603 merged no pull request; 604 merged #13, whose last
  # run of it was canceled, so it neither passed nor failed.
  put "$(red_ep "$S" "$U1" 1)" '{"total_count":4,"workflow_runs":[{"id":601,"workflow_id":7,"head_sha":"m1"},{"id":602,"workflow_id":7,"head_sha":"m2"},{"id":603,"workflow_id":7,"head_sha":"m3"},{"id":604,"workflow_id":7,"head_sha":"m4"}]}'
  put "repos/$R/commits/m4/pulls?per_page=100" '[{"number":13,"merge_commit_sha":"m4","head":{"sha":"p4"}}]'
  put "repos/$R/actions/runs?head_sha=p4&event=pull_request&per_page=100&page=1" '{"total_count":1,"workflow_runs":[{"id":705,"workflow_id":7,"conclusion":"cancelled","created_at":"2026-11-03T01:00:00Z"}]}'
  put "repos/$R/commits/m1/pulls?per_page=100" '[{"number":11,"merge_commit_sha":"m1","head":{"sha":"p1"}}]'
  put "repos/$R/commits/m2/pulls?per_page=100" '[{"number":12,"merge_commit_sha":"m2","head":{"sha":"p2"}}]'
  put "repos/$R/commits/m3/pulls?per_page=100" '[]'
  put "repos/$R/actions/runs?head_sha=p1&event=pull_request&per_page=100&page=1" '{"total_count":2,"workflow_runs":[{"id":701,"workflow_id":7,"conclusion":"success","created_at":"2026-11-03T01:00:00Z"},{"id":702,"workflow_id":9,"conclusion":"failure","created_at":"2026-11-03T02:00:00Z"}]}'
  put "repos/$R/actions/runs?head_sha=p2&event=pull_request&per_page=100&page=1" '{"total_count":2,"workflow_runs":[{"id":703,"workflow_id":7,"conclusion":"failure","created_at":"2026-11-03T03:00:00Z"},{"id":704,"workflow_id":7,"conclusion":"success","created_at":"2026-11-03T01:00:00Z"}]}'
  # The trees of the window's four merges: #1 and #2 merged exactly the tree their head had, #3's
  # merge commit has another tree, and #4's merge commit GitHub does not name.
  put graphql_p1 "$(trees 1 h1 tA tA 2 h2 tB tB 3 h3 tC tD | jq -c '.data.repository.p4 = {headRefOid: "h4", mergeCommit: null, commits: {nodes: [{commit: {oid: "h4", tree: {oid: "tE"}}}]}}')"
}

# =================================================================================================
# 1. One window: each waiting gap split into its parts, the ones with no record split as far as
#    GitHub's records go, and the merges with no record counted.
# =================================================================================================
world
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 the report exits 0" "0" "$rc"
check "#4769 a line of the record that is not a JSON object is skipped and counted, never the records after it" "timing records: 2 read, 2 lines skipped that are not a JSON object" "$out"
check "#4769 the window's merges, gaps, waiting gaps, records and calls" "merge-gap: window $S..$U merges=4 pairs=3 busy=2 under_20m=1/3 busy_median_gap=600s no_record=3 calls=" "$out"
pairs="$(cat "$MERGE_GAP_DIR"/acme/widget/*-pairs.tsv 2>/dev/null)"
check "#4769 the pairs file has a header naming every part" $'prev\tpr\tgap\tbusy\trecord\tturn_wait\tsettle_wait\tupdate_to_first_job\tci\tlessons_review\tapproval_wait\tpoll_lag\tmerge\tother\trunner_queue\tunsplit_before_ci\tunsplit_after_green' "$pairs"
check "#4769 #2's gap, with its record: turn 10, update to first job 65, CI 815, review 60, poll lag 440, merge 100, 10 unaccounted" \
  $'1\t2\t1500\tjoined\tyes\t10\t0\t65\t815\t60\t0\t440\t100\t10\t60\t\t' "$pairs"
check "#4769 #3's gap is not a waiting one, since it opened after #2 merged" $'2\t3\t3500\tno\t' "$pairs"
check "#4769 #4's gap, with no record: CI 300 inside the gap, approval 100, runner queue 100, 200 after green unsplit" \
  $'3\t4\t600\topened\tno\t\t\t\t300\t\t100\t\t\t\t100\t0\t200' "$pairs"
check "#4769 the parts are summarized over the waiting gaps that measured them" "part ci: median=300s p75=815s n=2" "$out"
check "#4769 a part only a record measures is summarized over those" "part poll_lag: median=440s p75=440s n=1" "$out"
check "#4769 the report says where its files are" "$MERGE_GAP_DIR/acme/widget/" "$out"
check "#4769 only the waiting gaps' runs were read" "head_sha=h2" "$(cat "$FX/gh-calls")"
check_eq "#4769 and not those of a gap that was not waiting" "0" "$(grep -c 'head_sha=h3' "$FX/gh-calls")"
check "#4769 a run created after the merge is not counted" "runs/41/jobs" "$(cat "$FX/gh-calls")"
check_eq "#4769 so its jobs are never read" "0" "$(grep -c 'runs/42/jobs' "$FX/gh-calls")"
check "#4769 the summary file holds what was printed" "busy_median_gap=600s" "$(cat "$MERGE_GAP_DIR"/acme/widget/*-summary.txt 2>/dev/null)"

# Under the allowance floor (#4841) the report stops at its next call: the distinct exit, the reason
# and the reset in ET, and no window that reads as measured.
world
out="$(GH_ALLOWANCE_WAIT=0 GHA_FAKE_ALLOWANCE="core 400" bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4841 under the allowance floor the report exits 75" "75" "$rc"
check "#4841 ... saying it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE: the merge gap report stopped" "$out"
check "#4841 ... how much was left and when it resets" "400 of 5000 left this hour" "$out"
check_eq "#4841 ... after the one call that read it" "1" "$(awk 'END { print NR }' "$FX/gh-calls")"
case "$out" in *"merge-gap: window"*) bad "#4841 ... with no window printed as measured" ;; *) ok ;; esac
world
out="$(GHA_FAKE_ALLOWANCE="core 600" bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4841 over the floor the report runs as before" "0" "$rc"

# One run finishes the job (#4830). The allowance runs down a call at a time from 503, so the fifth
# answer leaves it under the floor of 500, and the reset puts it back. The yardstick is the same
# report read with the allowance never low.
NOW=1796938000
gap(){ MERGE_GAP_NOW="$NOW" GH_ALLOWANCE_NOW="$NOW" GHA_FAKE_ALLOWANCE="core 0" GHA_FAKE_REMAINING_FILE="$FX/remaining" bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>"$WORKDIR/gap-err"; }
world; echo 5000 > "$FX/remaining"
whole="$(gap)"; whole_calls="$(grep -c . "$FX/gh-calls")"; whole_pairs="$(cat "$MERGE_GAP_DIR"/acme/widget/*-pairs.tsv)"
check "#4830 the yardstick report reads more calls than the floor case below stops at" "calls=" "$whole"
world; echo 503 > "$FX/remaining"
out="$(gap)"; rc=$?
check_eq "#4830 a report that goes under the floor part way waits for the reset and finishes in one run" "0" "$rc"
check_eq "#4830 ... printing what the run with the allowance never low printed" "$whole" "$out"
check_eq "#4830 ... waiting once, from the clock to the reset and 5 seconds more, before the sixth call" "3605 after 5" "$(cat "$FX/sleeps" 2>/dev/null)"
check "#4830 ... saying it waits, on stderr" "gh-allowance: waiting until" "$(cat "$WORKDIR/gap-err")"
check_eq "#4830 ... and closing its checkpoint once it ends" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-gap-report/ 2>/dev/null)"

# Stopped (GH_ALLOWANCE_WAIT=0), then run again an hour later: it resumes the stopped run, its
# window ending where that run's did, reads back what that run read, and asks GitHub for the rest.
world; echo 503 > "$FX/remaining"
out="$(GH_ALLOWANCE_WAIT=0 gap)"; rc=$?
check_eq "#4830 without the wait the report stops at the floor, 75" "75" "$rc"
check "#4830 ... saying it picks up from its checkpoint" "picks up from its checkpoint" "$(cat "$WORKDIR/gap-err")"
out="$(NOW=$((NOW + 3600)) gap)"; rc=$?
check_eq "#4830 run again, it finishes" "0" "$rc"
check "#4830 ... saying it resumed the run stopped before" "merge-gap: resumed the run started at" "$out"
check_eq "#4830 ... the same rows as the whole run" "$whole_pairs" "$(cat "$MERGE_GAP_DIR"/acme/widget/*-pairs.tsv)"
check_eq "#4830 ... with as many calls over both runs as the one whole run, none asked twice" "$whole_calls" "$(grep -c . "$FX/gh-calls")"
check_eq "#4830 ... and the checkpoint closed" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-gap-report/ 2>/dev/null)"

# Two reports with the same arguments at once: the second stops, asking nothing, while the first lives.
world; echo 503 > "$FX/remaining"
GH_ALLOWANCE_WAIT=0 gap >/dev/null
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-gap-report/*)"; lock="${ck%/*}/.${ck##*/}.lock"
check_eq "#4830 a report stopped at the floor lets go of its checkpoint's lock" "gone" "$([ -e "$lock" ] && echo left || echo gone)"
printf '%s\n' "$$" > "$lock"; : > "$FX/gh-calls"
out="$(gap 2>&1)"; rc=$?
check_eq "#4830 a report whose checkpoint another live run holds exits 4" "4" "$rc"
check "#4830 ... saying another report with the same arguments is running" "another run (pid $$) has the checkpoint" "$(cat "$WORKDIR/gap-err")"
check_eq "#4830 ... having asked GitHub nothing" "0" "$(grep -c . "$FX/gh-calls")"
check_eq "#4830 ... and left the first run's checkpoint as it was" "yes" "$([ -f "$ck/started" ] && echo yes || echo no)"
rm -f "$lock"

# A relative window resumes with the clock of the run it resumes, so its windows end where that
# run's did, not an hour later.
world; quiet_window 2026-10-25T00:00:00Z 2026-10-31T23:59:59Z; echo 503 > "$FX/remaining"
U_EPOCH="$(jq -rn '"2026-11-08T00:00:00Z" | fromdateiso8601')"
MERGE_GAP_NOW="$U_EPOCH" GH_ALLOWANCE_WAIT=0 GHA_FAKE_ALLOWANCE="core 0" GHA_FAKE_REMAINING_FILE="$FX/remaining" bash "$TOOL" --repo "$R" --window 7d --windows 2 >/dev/null 2>&1
out="$(MERGE_GAP_NOW=$((U_EPOCH + 3600)) bash "$TOOL" --repo "$R" --window 7d --windows 2 2>&1)"
check "#4830 a resumed 7d report keeps the stopped run's clock" "merge-gap: window $S..$U merges=4" "$out"

# A server error on every try is named beside the window it leaves unmeasured, never waited on as
# a reset. The run's checkpoint is kept, so the good answers read before it are not lost: run
# again once GitHub answers, the report asks only for what failed.
world; server_errors "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=1"
out="$(GHA_FAKE_ALLOWANCE="core 4000" bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4830 a run's jobs GitHub answers 502 on every try leave the report exiting 1" "1" "$rc"
check "#4830 ... the window unmeasured" "UNMEASURED: GitHub did not answer for the jobs of run 41 of #4" "$out"
check "#4830 ... and the server error named in the report" "merge-gap: GitHub answered HTTP 502 on each of 4 tries to gh api repos/$R/actions/runs/41/jobs" "$out"
check_eq "#4830 ... after waits of 2, 8 and 32 seconds and none for a reset" "2|8|32" "$(cut -d' ' -f1 "$FX/sleeps" | paste -sd'|' -)"
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-gap-report/* 2>/dev/null)"; lock="${ck%/*}/.${ck##*/}.lock"
check_eq "#4830 ... and its checkpoint kept, with its lock let go" "kept|gone" "$([ -n "$ck" ] && [ -f "$ck/started" ] && echo kept || echo gone)|$([ -e "$lock" ] && echo left || echo gone)"
check "#4830 ... saying so, and what running it again does" "merge-gap: kept the checkpoint" "$out"
grep -v 'runs/41/jobs?filter=latest&per_page=100&page=1' "$FX/gh-calls" > "$WORKDIR/answered-first"
rm -f "$FX/$(key "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=1").502"; : > "$FX/gh-calls"
out="$(GHA_FAKE_ALLOWANCE="core 4000" bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4830 run again once GitHub answers, the report is whole" "0" "$rc"
check_eq "#4830 ... asking GitHub first for the answer that failed" "api repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=1" "$(head -1 "$FX/gh-calls")"
check_eq "#4830 ... and never again for one the first run was answered" "0" "$(grep -c -F -x -f "$WORKDIR/answered-first" "$FX/gh-calls")"
check_eq "#4830 ... and closing the checkpoint once whole" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-gap-report/ 2>/dev/null)"

# A secondary rate limit on every try is named as one, never as a server error.
world; : > "$FX/$(key "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=1").429"
out="$(GHA_FAKE_ALLOWANCE="core 4000" bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#4830 a run's jobs GitHub answers 429 on every try are named in the report" "merge-gap: GitHub answered HTTP 429 on each of 4 tries to gh api repos/$R/actions/runs/41/jobs" "$out"
check "#4830 ... as a secondary rate limit" "page=1, a secondary rate limit, not the hourly allowance." "$out"
check_not "#4830 ... never as a server error" "server error" "$out"

# A setting it cannot read is refused before anything is asked or kept.
world
out="$(MERGE_GAP_TREE_BATCH=0 bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4830 a tree batch it cannot read is a usage error" "64" "$rc"
check_eq "#4830 ... before any call" "0" "$(cat "$FX/gh-calls" 2>/dev/null | grep -c .)"
check_eq "#4830 ... and before a checkpoint is opened, so the next run starts fresh" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-gap-report/ 2>/dev/null)"

# Started under a run id a parent already tried past server errors in, it counts only its own tries.
world
own="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1 | grep -o 'merges=4 .* calls=[0-9]*')"
world; printf '...' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.gapparent.tries"
out="$(GHA_RUN=gapparent bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#4830 a report under a parent's run id counts none of the parent's extra tries as its calls" "$own" "$out"

# =================================================================================================
# 2. Several windows: each said alone, then the spread across the ones that measured anything.
# =================================================================================================
world; quiet_window 2026-10-25T00:00:00Z 2026-10-31T23:59:59Z; quiet_window 2026-10-18T00:00:00Z 2026-10-24T23:59:59Z
out="$(MERGE_GAP_NOW="$(jq -rn '"2026-11-08T00:00:00Z" | fromdateiso8601')" bash "$TOOL" --repo "$R" --window 7d --windows 3 2>&1)"; rc=$?
check_eq "#4769 three windows exit 0" "0" "$rc"
check "#4769 the newest window ends at the clock" "merge-gap: window $S..$U merges=4" "$out"
check "#4769 an older window with no merges says so, never a gap of zero" "merge-gap: window 2026-10-25T00:00:00Z..$S merges=0: no gaps to measure" "$out"
check "#4769 the spread is over the windows that measured a waiting gap" "spread busy_median_gap: min=600s median=600s max=600s over 1 of 3 windows" "$out"

# =================================================================================================
# 3. What it cannot read is said as unmeasured, never as a quiet window.
# =================================================================================================
world; breaks "$(pulls_ep 1)"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a list it cannot read exits 1" "1" "$rc"
check "#4769 and the window is unmeasured, naming what failed" "merge-gap: window $S..$U UNMEASURED: GitHub did not answer for the closed pull requests" "$out"
world; breaks "$(runs_ep h4 1)"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a waiting gap's runs it cannot read exit 1" "1" "$rc"
check "#4769 naming the pull request" "UNMEASURED: GitHub did not answer for the runs of #4" "$out"
world; put "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=2" '{"total_count":2,"jobs":[]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a run whose jobs come back short of GitHub's count exits 1" "1" "$rc"
check "#4769 and is unmeasured, never measured as if whole" "UNMEASURED: the jobs of run 41 of #4 came back 1 of 2" "$out"
world; put "$(runs_ep h4 2)" '{"total_count":2,"workflow_runs":[]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a head whose runs come back short of GitHub's count exits 1" "1" "$rc"
check "#4769 and is unmeasured, never measured as if whole" "UNMEASURED: the runs of #4 came back 1 of 2" "$out"
out="$(bash "$TOOL" --repo "$R" --window nonsense 2>&1)"; rc=$?
check_eq "#4769 a window it cannot read is refused" "64" "$rc"
# A copy with no allowance helper beside it asks GitHub nothing, with an exit of its own, never the
# argument error's 64.
mkdir -p "$WORKDIR/lone/tools"; cp "$TOOL" "$WORKDIR/lone/tools/"; : > "$FX/gh-calls"
out="$(bash "$WORKDIR/lone/tools/merge-gap-report.sh" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4889 a helper it cannot load exits 3, not the argument error's 64" "3" "$rc"
check "#4889 ... saying the helper could not be loaded" "gh-allowance.sh could not be loaded" "$out"
check_eq "#4889 ... and asking GitHub nothing" "0" "$(grep -c . "$FX/gh-calls")"

# =================================================================================================
# 4. A part the run measured as none is 0; a part nothing measured is empty.
# =================================================================================================
recs="$MWR_TIMINGS_DIR/acme/widget.jsonl"
world; jq -R -r '(fromjson? | if type == "object" and .outcome == "merged" then (.turn_taken = [] | .review_done = []) else . end | tojson) // .' "$recs" > "$recs.new"; mv "$recs.new" "$recs"
bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 > /dev/null 2>&1
pairs="$(cat "$MERGE_GAP_DIR"/acme/widget/*-pairs.tsv 2>/dev/null)"
check "#4769 a run that never took a turn or was reviewed leaves those parts empty, and a settle wait it never had and an approval nobody gave are 0" \
  $'1\t2\t1500\tjoined\tyes\t\t0\t65\t815\t\t0\t500\t100\t20\t60\t\t' "$pairs"
world; jq -R -r '(fromjson? | if type == "object" and .outcome == "merged" then (.checks_green = [] | .review_done = []) else . end | tojson) // .' "$recs" > "$recs.new"; mv "$recs.new" "$recs"
bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 > /dev/null 2>&1
pairs="$(cat "$MERGE_GAP_DIR"/acme/widget/*-pairs.tsv 2>/dev/null)"
check "#4769 with no green seen, the review and approval waits after it are empty, never 0" \
  $'1\t2\t1500\tjoined\tyes\t10\t0\t65\t\t\t\t\t100\t1325\t60\t\t' "$pairs"

# =================================================================================================
# 5. The share of green pull request runs that stood on an earlier run of the same tree, counted from
#    the step tests.yml runs only on a reuse.
# =================================================================================================
world
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4769 the runs that carry the reuse step are counted, reused over all of them, and the rest named apart" \
  "reuse: window $S..$U reused=1/2 green pull request runs carrying the step \"Reused a green run of this exact tree\"; 2 more are of workflows without it, calls=4" "$out"
check_eq "#4769 a workflow without the step is read once, never run by run" "0" "$(grep -c 'runs/504/jobs' "$FX/gh-calls")"
world; put "$(green_ep "$S" "$U1" 1)" '{"total_count":2,"workflow_runs":[{"id":503,"workflow_id":8},{"id":504,"workflow_id":8}]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a repository with no reuse step still exits 0" "0" "$rc"
check "#4769 and its reuse is unmeasured with the reason, never 0" \
  "reuse: window $S..$U unmeasured: none of the 2 green pull request runs carries the step \"Reused a green run of this exact tree\", so nothing GitHub records tells a reused run from a full one, calls=2" "$out"
world
out="$(MERGE_GAP_MAX_RUNS=2 bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4769 more runs to read than the limit is unmeasured, naming the count and the limit" \
  "reuse: window $S..$U unmeasured: too-many-runs 3 to read, over the limit of 2 (MERGE_GAP_MAX_RUNS), calls=3" "$out"
check_eq "#4769 and the run past the probe is never read" "0" "$(grep -c 'runs/502/jobs' "$FX/gh-calls")"
world; breaks "repos/$R/actions/runs/502/jobs?filter=latest&per_page=100&page=1"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a run's jobs it cannot read for the reuse exit 1" "1" "$rc"
check "#4769 and the reuse is unmeasured, naming the run" "reuse: window $S..$U UNMEASURED: GitHub did not answer for the jobs of run 502" "$out"
world
put "repos/$R/actions/runs/502/jobs?filter=latest&per_page=100&page=1" '{"total_count":2,"jobs":[{"name":"suite","steps":[{"name":"Reused a green run of this exact tree","conclusion":"skipped"}]}]}'
put "repos/$R/actions/runs/502/jobs?filter=latest&per_page=100&page=2" '{"total_count":2,"jobs":[]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a run's jobs for the reuse that come back short of GitHub's count exit 1" "1" "$rc"
check "#4769 and say they came back short, not that GitHub did not answer" "reuse: window $S..$U UNMEASURED: the jobs of run 502 came back 1 of 2" "$out"
world; put "repos/$R/actions/runs/502/jobs?filter=latest&per_page=100&page=1" '{"jobs":[]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4769 and jobs for the reuse answered with no count say so" "reuse: window $S..$U UNMEASURED: GitHub gave no count of the jobs of run 502" "$out"

# =================================================================================================
# 6. Main red though its pull request passed alone: a failed push run on main whose commit merged a
#    pull request whose last run of the same workflow was green.
# =================================================================================================
world
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4769 the red main runs are counted, with the ids of those whose pull request was green, and those that could not be judged" \
  "main_red: window $S..$U red_after_green_pr=1 (runs 601) of 4 failed push runs on main; 1 whose pull request was red itself; 2 could not be judged, calls=8" "$out"
world; put "$(red_ep "$S" "$U1" 1)" '{"total_count":0,"workflow_runs":[]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4769 a window whose main never failed says so as a measured 0" "main_red: window $S..$U red_after_green_pr=0 of 0 failed push runs on main" "$out"
world; breaks "repos/$R/commits/m2/pulls?per_page=100"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a red main run it cannot look up exits 1" "1" "$rc"
check "#4769 and main red is unmeasured, naming the run" "main_red: window $S..$U UNMEASURED: GitHub did not answer for the pull request merged as the commit of run 602" "$out"
world
out="$(MERGE_GAP_MAX_RUNS=2 bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4769 more red main runs than the limit is unmeasured" "main_red: window $S..$U unmeasured: too-many-runs 4 to judge, over the limit of 2 (MERGE_GAP_MAX_RUNS), calls=1" "$out"

# =================================================================================================
# 7. How often the merge commit has exactly the tree of the head that merged (claude-config#4833),
#    read from GitHub's GraphQL API, one call for each hundred merges of a window.
# =================================================================================================
world
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4833 the tree count leaves the report's exit at 0" "0" "$rc"
check "#4833 the merges whose merge commit has the merged head's tree are counted, and those it cannot judge said apart" \
  "tree: window $S..$U same_tree=2/3 merges whose merge commit has the merged head's tree; 1 of 4 could not be judged, calls=1" "$out"
check "#4833 the window's merges are asked for by number, in one query" "p1:" "$(grep graphql "$FX/gh-calls")"
check_eq "#4833 and a merge before the window is not asked for" "0" "$(grep graphql "$FX/gh-calls" | grep -c 'p0:')"
world; put graphql_p1 "$(trees 1 h1 tA tA 2 h2 tB tB 3 h3 tC tD | jq -c '.data.repository.p2.commits.nodes[0].commit.oid = "older" | .data.repository.p4 = null')"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#4833 a pull request whose last commit is not the head that merged, or that GitHub does not return, cannot be judged" \
  "tree: window $S..$U same_tree=1/2 merges whose merge commit has the merged head's tree; 2 of 4 could not be judged, calls=1" "$out"
world; put graphql_p3 "$(trees 3 h3 tC tD 4 h4 tE tE)"
out="$(MERGE_GAP_TREE_BATCH=2 bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#4833 more merges than one query takes are asked for in several, each counted" \
  "tree: window $S..$U same_tree=3/4 merges whose merge commit has the merged head's tree; 0 of 4 could not be judged, calls=2" "$out"
world; breaks graphql_p1
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4833 trees GitHub does not give exit 1" "1" "$rc"
check "#4833 and the count is unmeasured, never 0" "tree: window $S..$U UNMEASURED: GitHub did not answer for the trees of the merges" "$out"
world; put graphql_p1 '{"errors":[{"message":"Something went wrong"}]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#4833 a GraphQL answer carrying errors is unmeasured too" "tree: window $S..$U UNMEASURED: GitHub did not answer for the trees of the merges" "$out"
world; quiet_window 2026-10-25T00:00:00Z 2026-10-31T23:59:59Z
out="$(MERGE_GAP_NOW="$(jq -rn '"2026-11-08T00:00:00Z" | fromdateiso8601')" bash "$TOOL" --repo "$R" --window 7d --windows 2 2>&1)"
check "#4833 a window with no merges says so with no call" "tree: window 2026-10-25T00:00:00Z..$S merges=0: no merge to compare, calls=0" "$out"
world; breaks "$(pulls_ep 1)"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#4833 with no list of merges the count is unmeasured" "tree: window $S..$U UNMEASURED: GitHub did not answer for the closed pull requests" "$out"

# =================================================================================================
# The ahead line (#5126): of the window's merges whose timing record holds how its ahead test ended,
# how many CI accepted: a hit, and an observed match, where the repository's reuse is switched off.
# It reads the records and asks GitHub nothing.
# =================================================================================================
# line_rec <pr> <head> <joined offset> <merge sent offset> <what the line did>: a merged run's record.
line_rec(){
  jq -nc --argjson n "$1" --arg h "$2" --argjson j "$(ep "$3")" --argjson m "$(ep "$4")" --arg l "$5" \
    '{v: 2, repo: "acme/widget", pr: $n, outcome: "merged", exit: 0, head: $h, started: $j, ended: ($m + 5), turn_joined: [$j], turn_taken: [$j],
      updates: [], settle_waits: [], checks_green: [], review_done: [], merge_sent: [$m], line: $l}' >> "$MWR_TIMINGS_DIR/acme/widget.jsonl"
}
# #1 stood on its ahead test, #3 would have with reuse on, #4's own run tested another tree, #2's
# record is from before the line kept its outcome, and #0 merged before the window.
world; line_rec 1 h1 -100 -10 hit; line_rec 3 h3 1600 4990 observed-match; line_rec 4 h4 5100 5590 miss-tree; line_rec 0 h0 -900100 -800010 hit
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#5126 an observed match is counted beside a hit as an ahead test CI accepted, over the merges whose ahead test ended" \
  "ahead: window $S..$U accepted=2/3 ahead tests whose tree CI accepted, of the merges whose record holds how its ahead test ended: hit=1 (its own run stood on it), observed-match=1 (it would have with reuse on, which is switched off there); the rest: miss-tree=1, calls=0" "$out"
check_eq "#5126 and the report still exits 0" "0" "$rc"
check "#5126 the summary file holds the line" "ahead: window $S..$U accepted=2/3 " "$(cat "$MERGE_GAP_DIR"/acme/widget/*-summary.txt 2>/dev/null)"
world; line_rec 1 h1 -100 -10 hit; line_rec 3 h3 1600 4990 hit
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#5126 with every ahead test accepted the rest is none" "ahead: window $S..$U accepted=2/2 ahead tests whose tree CI accepted, of the merges whose record holds how its ahead test ended: hit=2 (its own run stood on it), observed-match=0 (it would have with reuse on, which is switched off there); the rest: none, calls=0" "$out"
# A run the line declined to test, and a record with no line value, hold no outcome of an ahead test.
world; line_rec 4 h4 5100 5590 declined:conflict
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#5126 with no ahead test ended in the window the count is unmeasured, never 0" "ahead: window $S..$U unmeasured: no merge in the window has a record holding how its ahead test ended, calls=0" "$out"
world; breaks "$(pulls_ep 1)"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#5126 with no list of merges the ahead count is unmeasured" "ahead: window $S..$U UNMEASURED: GitHub did not answer for the closed pull requests" "$out"

# =================================================================================================
# The declines line (#5486): every run whose record ended in the window, merged or not, counted by
# each decline and cancel it met. A version 3 record keeps them all in line_why; an older one has
# only its line value, and a bare declined:ineligible there names no clause.
# =================================================================================================
# why_rec <pr> <outcome> <ended offset> <line> [line_why as JSON]: a record with no line_why without the fifth.
why_rec(){
  jq -nc --argjson n "$1" --arg o "$2" --argjson e "$(ep "$3")" --arg l "$4" --arg w "${5:-}" \
    '{v: (if $w == "" then 2 else 3 end), repo: "acme/widget", pr: $n, outcome: $o, exit: 0, head: "h\($n)", started: ($e - 50), ended: $e,
      turn_joined: [], turn_taken: [], updates: [], settle_waits: [], checks_green: [], review_done: [], merge_sent: [], line: $l}
     + (if $w == "" then {} else {line_why: ($w | fromjson)} end)' >> "$MWR_TIMINGS_DIR/acme/widget.jsonl"
}
world
why_rec 1 merged 5 "declined:ineligible"
why_rec 5 stopped 300 "declined:ineligible:approval" '[{"line":"declined:ineligible:queue","why":"ineligible queue:both all=queue:both"},{"line":"declined:ineligible:approval","why":"ineligible approval:2 all=approval:2"}]'
why_rec 3 merged 4995 "attempted" '[{"line":"declined:ineligible:queue","why":"ineligible queue:1 all=queue:1"}]'
why_rec 6 stopped 700 "canceled:outside-move" '[{"line":"canceled:outside-move","why":"prev=outside-move:a1"},{"line":"canceled:outside-move","why":"outside-move sha=a2"}]'
why_rec 7 stopped 800 "declined:brake-tripped"
why_rec 8 merged -900000 "declined:ineligible"
why_rec 9 stopped -900000 "declined:conflict" '[{"line":"declined:conflict","why":"conflict"}]'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check "#5486 declines are counted by reason over every run that ended in the window, merged or not, each run once a reason" \
  "declines: window $S..$U runs=7, of which 5 met a decline or cancel; runs by reason: canceled:outside-move=1, declined:brake-tripped=1, declined:ineligible:approval=1, declined:ineligible:clause-not-recorded=1, declined:ineligible:queue=2, calls=0" "$out"
check "#5486 the old records whose ineligible decline names no clause are counted once, over the whole file" \
  "timing records: 2 hold declined:ineligible with no clause, written before version 3, so which clause declined them cannot be told" "$out"
check_eq "#5486 said once" "1" "$(printf '%s\n' "$out" | grep -c 'with no clause, written before version 3')"
check_eq "#5486 and the report still exits 0" "0" "$rc"
world
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#5486 runs that met no decline or cancel say so" "declines: window $S..$U runs=2, of which none met a decline or cancel, calls=0" "$out"
check_not "#5486 and with no old ineligible decline nothing is said of one" "with no clause, written before version 3" "$out"
world; rm -f "$MWR_TIMINGS_DIR/acme/widget.jsonl"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"
check "#5486 a window no record ended in is unmeasured, never 0" "declines: window $S..$U unmeasured: no timing record ended in the window, calls=0" "$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
