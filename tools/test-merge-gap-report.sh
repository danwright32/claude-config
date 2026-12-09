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

# --- the fake gh, as in payload/hooks/test-merge-ahead.sh: the endpoint names its answer file.
BIN="$WORKDIR/bin"; mkdir -p "$BIN"
export FX="$WORKDIR/fx"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FX/gh-calls"
[ "${1:-}" = api ] || { echo "fake gh: only api is faked" >&2; exit 3; }
shift
ep=""
while [ $# -gt 0 ]; do
  case "$1" in -X|-f|-F|-H) shift 2 ;; *) [ -z "$ep" ] && ep="$1"; shift ;; esac
done
key="$(printf '%s' "$ep" | tr -c 'A-Za-z0-9' '_')"
[ -e "$FX/$key.fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
[ -e "$FX/$key" ] && { cat "$FX/$key"; exit 0; }
echo "fake gh: unexpected call $ep" >&2; exit 3
EOS
chmod +x "$BIN/gh"
export PATH="$BIN:$PATH"
key(){ printf '%s' "$1" | tr -c 'A-Za-z0-9' '_'; }
put(){ printf '%s' "$2" > "$FX/$(key "$1")"; }
breaks(){ : > "$FX/$(key "$1").fail"; }

R=acme/widget
export MERGE_GAP_DIR="$WORKDIR/out"
export MWR_TIMINGS_DIR="$WORKDIR/timings"
T="$(jq -rn '"2026-11-02T10:00:00Z" | fromdateiso8601')"
iso(){ jq -rn --argjson t "$(( T + $1 ))" '$t | todateiso8601'; }
ep(){ printf '%s' "$(( T + $1 ))"; }
S=2026-11-01T00:00:00Z; U=2026-11-08T00:00:00Z
pulls_ep(){ printf 'repos/%s/pulls?state=closed&base=main&sort=updated&direction=desc&per_page=100&page=%s' "$R" "$1"; }
pr(){ # pr <number> <created offset> <merged offset> <head>
  jq -nc --argjson n "$1" --arg c "$(iso "$2")" --arg m "$(iso "$3")" --arg h "$4" \
    '{number: $n, created_at: $c, merged_at: $m, updated_at: $m, head: {sha: $h}, user: {type: "User"}}'
}
world(){
  rm -rf "$FX" "$MERGE_GAP_DIR" "$MWR_TIMINGS_DIR"; mkdir -p "$FX" "$MWR_TIMINGS_DIR/acme"
  put "repos/$R" '{"default_branch":"main"}'
  # Four merges: #1, then #2 (waiting before #1 merged, with a timing record), then #3 (opened after
  # #2 merged, so not waiting), then #4 (waiting before #3 merged, with no record). A closed pull
  # request that never merged, and one merged before the window, are on the list too.
  put "$(pulls_ep 1)" "$(jq -sc . <(pr 4 3000 5600 h4) <(pr 3 1600 5000 h3) <(pr 9 0 0 h9 | jq -c '.merged_at = null') <(pr 2 -900 1500 h2) <(pr 1 -5000 0 h1))"
  put "$(pulls_ep 2)" "$(jq -sc . <(pr 0 -900000 -800000 h0))"
  # #2's run: created 25s after its update, its job started 60s later and finished at 880 (fixture
  # times, not measured).
  put "repos/$R/actions/runs?head_sha=h2&per_page=100" "$(jq -nc --arg c "$(iso 25)" '{total_count: 1, workflow_runs: [{id: 21, created_at: $c}]}')"
  put "repos/$R/actions/runs/21/jobs?filter=latest&per_page=100&page=1" "$(jq -nc --arg c "$(iso 25)" --arg s "$(iso 85)" --arg e "$(iso 880)" '{total_count: 1, jobs: [{created_at: $c, started_at: $s, completed_at: $e}]}')"
  put "repos/$R/pulls/2/reviews?per_page=100" '[]'
  # #4's run, created before #3 merged: the job waited 100s for a runner and ran to 5300; approved at
  # 5400 (fixture times, not measured).
  put "repos/$R/actions/runs?head_sha=h4&per_page=100" "$(jq -nc --arg c "$(iso 4000)" --arg l "$(iso 9000)" '{total_count: 2, workflow_runs: [{id: 41, created_at: $c}, {id: 42, created_at: $l}]}')"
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

# =================================================================================================
# 2. Several windows: each said alone, then the spread across the ones that measured anything.
# =================================================================================================
world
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
world; breaks "repos/$R/actions/runs?head_sha=h4&per_page=100"
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a waiting gap's runs it cannot read exit 1" "1" "$rc"
check "#4769 naming the pull request" "UNMEASURED: GitHub did not answer for the runs of #4" "$out"
world; put "repos/$R/actions/runs/41/jobs?filter=latest&per_page=100&page=2" '{"total_count":2,"jobs":[]}'
out="$(bash "$TOOL" --repo "$R" --window "$S..$U" --windows 1 2>&1)"; rc=$?
check_eq "#4769 a run whose jobs come back short of GitHub's count exits 1" "1" "$rc"
check "#4769 and is unmeasured, never measured as if whole" "UNMEASURED: the jobs of run 41 of #4 came back 1 of 2" "$out"
out="$(bash "$TOOL" --repo "$R" --window nonsense 2>&1)"; rc=$?
check_eq "#4769 a window it cannot read is refused" "64" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
