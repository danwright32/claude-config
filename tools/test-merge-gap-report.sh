#!/usr/bin/env bash
# Tests for merge-gap-report.py (claude-config#4769, which absorbed #4366): the gap between merges in
# each repository the merge helper merges in, its busy stretches split into parts, the timings lines
# the helper writes, and the measurements the merge line's phase 0 asks for.
#
# The report's figures are only as good as its arithmetic, so the cases below run it on a small made
# up record, four pull requests in one morning, whose every expected figure is worked out by hand in
# the comments beside it. The real numbers come from running it on GitHub's records (see the issue).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
R="$DIR/merge-gap-report.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/merge-gap-report.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
check_eq(){ if [ "$3" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fi; }
check(){ case "$3" in *"$2"*) pass=$((pass + 1)) ;; *) fail=$((fail + 1)); printf 'FAIL: %s\n  expected to contain: %s\n  got: %s\n' "$1" "$2" "${3:0:1500}" ;; esac; }
check_not(){ case "$3" in *"$2"*) fail=$((fail + 1)); printf 'FAIL: %s\n  must not contain: %s\n' "$1" "$2" ;; *) pass=$((pass + 1)) ;; esac; }

# --- the record: acme/widget on 2026-12-08, times UTC ----------------------------------------------
#   PR  first run  merged  final head's run (created, job started, job done)  approved  tree same
#   1   09:05      10:00   09:05, 09:06, 09:30                               none      yes
#   2   09:12      10:30   10:05, 10:07, 10:20                               10:25     no
#   3   09:22      11:30   10:40, 10:41, 11:10                               none      yes
#   4   11:35      11:50   11:35, 11:36, 11:45                               none      yes
# Gaps: 10:00 to 10:30 (30m, busy: #2 and #3 both had a run by 10:00 and merged after it), 10:30 to
# 11:30 (60m, #3 alone waiting), 11:30 to 11:50 (20m, #4's first run came after 11:30).
# The busy gap, #2's: before its final head's run 5m (300s), its runner queue 2m (120s), CI to 10:20
# 13m (780s), then 10m (600s) to the merge, 5m (300s) of it waiting on the approval after CI.
C="$WORK/cache/acme__widget"
mkdir -p "$C"
pr(){ # pr <n> <created> <merged> <head> <head tree> <merge tree> <approved or empty>
  jq -nc --argjson n "$1" --arg c "$2" --arg m "$3" --arg h "$4" --arg ht "$5" --arg mt "$6" --arg a "$7" \
    '{number: $n, createdAt: $c, mergedAt: $m, headRefOid: $h, headTree: $ht, mergeTree: $mt, approvedAt: (if $a == "" then null else $a end)}'
}
{
  pr 1 2026-12-08T09:00:00Z 2026-12-08T10:00:00Z h1 t1 t1 ""
  pr 2 2026-12-08T09:10:00Z 2026-12-08T10:30:00Z h2 t2 tX 2026-12-08T10:25:00Z
  pr 3 2026-12-08T09:20:00Z 2026-12-08T11:30:00Z h3 t3 t3 ""
  pr 4 2026-12-08T11:00:00Z 2026-12-08T11:50:00Z h4 t4 t4 ""
} | jq -s . > "$C/prs.json"
run(){ # run <pr> <run id> <head> <part> <created> <started> <done> <conclusion>
  local d="$C/pr-$1"; mkdir -p "$d"
  jq -nc --argjson id "$2" --arg h "$3" --arg p "$4" --arg c "$5" --arg k "$8" \
    '{id: $id, head_sha: $h, part: $p, created_at: $c, status: "completed", conclusion: $k}' >> "$d/runs.jsonl"
  jq -nc --argjson id "$2" --arg c "$5" --arg s "$6" --arg d "$7" --arg k "$8" \
    '{jobs: [{run_id: $id, name: "tests", status: "completed", conclusion: $k, created_at: $c, started_at: $s, completed_at: $d, labels: ["ubuntu-latest"]}]}' > "$d/jobs-$2.json"
}
run 1 101 h1 pr 2026-12-08T09:05:00Z 2026-12-08T09:06:00Z 2026-12-08T09:30:00Z success
run 2 200 h2old pr 2026-12-08T09:12:00Z 2026-12-08T09:13:00Z 2026-12-08T09:40:00Z success
run 2 201 h2 pr 2026-12-08T10:05:00Z 2026-12-08T10:07:00Z 2026-12-08T10:20:00Z success
run 3 300 h3old pr 2026-12-08T09:22:00Z 2026-12-08T09:23:00Z 2026-12-08T09:50:00Z success
run 3 301 h3 pr 2026-12-08T10:40:00Z 2026-12-08T10:41:00Z 2026-12-08T11:10:00Z success
run 3 302 m3 main 2026-12-08T11:31:00Z 2026-12-08T11:32:00Z 2026-12-08T11:40:00Z failure
run 4 401 h4 pr 2026-12-08T11:35:00Z 2026-12-08T11:36:00Z 2026-12-08T11:45:00Z success
for n in 1 2 3 4; do jq -s . "$C/pr-$n/runs.jsonl" > "$C/pr-$n/runs.json"; rm "$C/pr-$n/runs.jsonl"; done
# Prices as lib/merge-ahead.sh prints them: 10, 20, 30 and 40 minutes.
for n in 1 2 3 4; do printf 'priced pr=%s merged=true minutes=%s0 pr_minutes=%s0 main_minutes=0 runs=1 main_runs=0 jobs=1 unpriced=0 unsure=0\n' "$n" "$n" "$n" > "$C/pr-$n/price.txt"; done
# #4's price has one job still running and one on a runner priced on a guess.
sed -i.bak 's/unpriced=0 unsure=0/unpriced=1 unsure=1/' "$C/pr-4/price.txt"

# Timings lines: #2's run lost its turn at 300s, took it back at 400s and then waited 120s for main
# to settle; #3's run waited 5s in line, took its turn and settled 60s.
T="$WORK/timings/acme"; mkdir -p "$T"
{
  jq -nc '{v:1, repo:"acme/widget", pr:2, head:"h2", exit:0, merged:true, seconds:1800, parts:{turn:400, settle:120, checks:900, review:0, merge:10, look:370}, turns:[{taken:0},{taken:400}], lost:[{at:300}], settles:[{at:420, seconds:120}], updates:[{at:540, behind:1}], runs:[], poll:30}'
  jq -nc '{v:1, repo:"acme/widget", pr:3, head:"h3", exit:0, merged:true, seconds:3600, parts:{turn:5, settle:60, checks:3000, review:0, merge:10, look:525}, turns:[{taken:5}], lost:[], settles:[{at:10, seconds:60}], updates:[], runs:[], poll:null}'
  jq -nc '{v:1, repo:"acme/widget", pr:9, head:"h9", exit:3, merged:false, seconds:100, parts:{turn:100}, turns:[], lost:[], settles:[], updates:[], runs:[], poll:null}'
} > "$T/widget.jsonl"

rep(){ python3 -I "$R" report --cache "$WORK/cache" --timings "$WORK/timings" --now 2026-12-09T12:00:00Z --days 4 --windows 2 "$@"; }
J="$(rep --json)"; rc=$?
check_eq "#4769 the report runs" "0" "$rc"
w(){ printf '%s' "$J" | jq -r ".repos[0].windows[1]$1"; }
check_eq "#4769 one repository, from the cache" "acme/widget" "$(printf '%s' "$J" | jq -r '.repos[0].repo')"
check_eq "#4769 two windows" "2" "$(printf '%s' "$J" | jq -r '.repos[0].windows | length')"
check_eq "#4769 the first window had no merges" "0" "$(printf '%s' "$J" | jq -r '.repos[0].windows[0].merges')"
check_eq "#4769 and no gap median, not a median of zero" "null" "$(printf '%s' "$J" | jq -r '.repos[0].windows[0].median_gap')"
check_eq "#4769 four merges in the second" "4" "$(w .merges)"
check_eq "#4769 three gaps" "3" "$(w .gaps)"
check_eq "#4769 none under 20 minutes (20 is not under)" "0" "$(w .under_20)"
check_eq "#4769 median gap 30 minutes" "1800" "$(w .median_gap)"
check_eq "#4769 one busy gap" "1" "$(w .busy_gaps)"
check_eq "#4769 30 minutes long" "1800" "$(w .median_busy_gap)"
check_eq "#4769 split: before the final head's run" "300" "$(w .split.before)"
check_eq "#4769 split: runner queue" "120" "$(w .split.queue)"
check_eq "#4769 split: CI" "780" "$(w .split.ci)"
check_eq "#4769 split: after CI to the merge" "600" "$(w .split.after)"
check_eq "#4769 of which waiting on the approval" "300" "$(w .split.approval)"
check_eq "#4769 the split covers the one busy gap" "1" "$(w .split_n)"
check_eq "#4769 the busy gap's timings line is found" "1" "$(w .timings_n)"
check_eq "#4769 its settle part" "120" "$(w .timing_parts.settle)"
check_eq "#4769 its poll" "30" "$(w .poll)"
check_eq "#4769 the squash tree equals the head's tree in 3 of 4" "3 4" "$(w '.tree_equal | "\(.equal) \(.of)"')"
check_eq "#4769 one main run failed after the pull request's own head passed" "1" "$(w .main_red_after_green)"
check_eq "#4769 the final heads' runner queue median is 60s" "60" "$(w .queue_median)"
check_eq "#4769 the median price is 25 minutes" "25" "$(w .minutes_median)"
check_eq "#4769 over four priced pull requests" "4" "$(w .priced)"
check_eq "#4769 with the jobs unpriced or priced on a guess counted" "2" "$(w .priced_unsure)"

# The settle waits that follow a retaken turn, from the timings lines (merged or not).
s(){ printf '%s' "$J" | jq -r ".repos[0].settle_after_retake$1"; }
check_eq "#4769 timings lines read" "3" "$(s .lines)"
check_eq "#4769 settle waits in them" "2" "$(s .settle_waits)"
check_eq "#4769 of which after a retaken turn" "1" "$(s .after_retake)"
check_eq "#4769 runs that retook a turn" "1" "$(s .runs_retook)"
check_eq "#4769 settle waits after a turn taken from the line (#3 waited 5s in line, then settled)" "1" "$(s .after_line_wait)"
check_eq "#4769 runs that took their turn from the line" "1" "$(s .runs_waited)"

# Spread over the windows: only windows with a figure count.
check_eq "#4769 the busy gap's spread over windows with one" "1800 1800 1" "$(printf '%s' "$J" | jq -r '.repos[0].spread.median_busy_gap | "\(.min) \(.max) \(.windows)"')"

# The text report says the same, and with --anonymous names no repository.
txt="$(rep)"
check "#4769 the text report names the repository" "acme/widget" "$txt"
check "#4769 and says a window with no merges plainly" "no merges" "$txt"
anon="$(rep --anonymous)"
check_not "#4769 --anonymous names no repository" "acme" "$anon"
check "#4769 it calls it by a letter" "repository A" "$anon"

# fetch: GitHub's search answer into prs.json, and only the pull requests ending a busy gap priced
# by default. The fake gh answers the search with #1 to #3 above and refuses every other read, so
# each pricing asked for is a pricing that failed, and is said.
BIN="$WORK/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WORK/gh-calls"
case "\$*" in
  "api graphql"*) cat <<'EOJ'
{"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[
 {"number":1,"createdAt":"2026-12-08T09:00:00Z","mergedAt":"2026-12-08T10:00:00Z","headRefOid":"h1","commits":{"nodes":[{"commit":{"oid":"h1","tree":{"oid":"t1"}}}]},"mergeCommit":{"oid":"m1","tree":{"oid":"t1"}},"reviews":{"nodes":[]}},
 {"number":2,"createdAt":"2026-12-08T09:10:00Z","mergedAt":"2026-12-08T10:30:00Z","headRefOid":"h2","commits":{"nodes":[{"commit":{"oid":"h2","tree":{"oid":"t2"}}}]},"mergeCommit":{"oid":"m2","tree":{"oid":"tX"}},"reviews":{"nodes":[{"submittedAt":"2026-12-08T10:25:00Z"}]}},
 {"number":3,"createdAt":"2026-12-08T09:20:00Z","mergedAt":"2026-12-08T11:30:00Z","headRefOid":"h3","commits":{"nodes":[{"commit":{"oid":"h2","tree":{"oid":"t2"}}}]},"mergeCommit":null,"reviews":{"nodes":[]}}
]}}}
EOJ
  ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
EOS
chmod +x "$BIN/gh"
out="$(PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/fetched" --repo acme/widget --days 1 --now 2026-12-08T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 fetch runs" "0" "$rc"
F="$WORK/fetched/acme__widget/prs.json"
check_eq "#4769 every merged pull request is listed" "1 2 3" "$(jq -r '[.[].number] | join(" ")' "$F")"
check_eq "#4769 with the head's tree from its last commit" "t2" "$(jq -r '.[1].headTree' "$F")"
check_eq "#4769 none when the last commit is not the head" "null" "$(jq -r '.[2].headTree' "$F")"
check_eq "#4769 and the approval" "2026-12-08T10:25:00Z" "$(jq -r '.[1].approvedAt' "$F")"
check_eq "#4769 only #2 ends a busy gap, so only it is priced" "1" "$(grep -c 'pulls/2$' "$WORK/gh-calls")"
check_eq "#4769 and not #3" "0" "$(grep -c 'pulls/3$' "$WORK/gh-calls")"
check "#4769 a pricing that failed is said" "acme/widget#2 not priced" "$out"
check "#4769 and counted" "1 to price, 0 priced now, 1 could not be" "$out"

# A cache with no repository is an error, never an empty report.
mkdir -p "$WORK/empty"
out="$(python3 -I "$R" report --cache "$WORK/empty" --now 2026-12-09T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 nothing to report is an error" "1" "$rc"
check "#4769 saying so" "no repository" "$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
