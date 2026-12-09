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
# Opened (createdAt, which is what busy counts from): #1 09:00, #2 09:10, #3 09:20, #4 11:00.
# Gaps: 10:00 to 10:30 (30m, busy: #2 and #3 were both open at 10:00), 10:30 to 11:30 (60m, #3
# alone open at 10:30), 11:30 to 11:50 (20m, #4 the only one open at 11:30).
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
# Prices as lib/merge-ahead.sh prints them: 10, 20, 30 and 40 minutes (made up for the example, not measured).
for n in 1 2 3 4; do printf 'priced pr=%s merged=true minutes=%s0 pr_minutes=%s0 main_minutes=0 runs=1 main_runs=0 jobs=1 unpriced=0 unsure=0\n' "$n" "$n" "$n" > "$C/pr-$n/price.txt"; done
# #3 has one job on a runner priced on a guess. #4 was priced while one job was still running, so
# its 40 is a floor, not a price: a cache written before fetch kept such prices out holds this.
sed -i.bak 's/unpriced=0 unsure=0/unpriced=0 unsure=1/' "$C/pr-3/price.txt"
sed -i.bak 's/unpriced=0 unsure=0/unpriced=1 unsure=1/' "$C/pr-4/price.txt"
# The span fetch read, 2026-12-05 12:00 to 2026-12-09 12:00 UTC, the four days the report asks for.
printf '{"ranges":[["2026-12-05T12:00:00Z","2026-12-09T12:00:00Z"]],"price":"busy"}\n' > "$C/fetched.json"

# Timings lines, made up for the example, not measured: #2's run lost its turn at 300s, took it back at 400s and then waited 120s for main
# to settle; #3's run waited 5s in line, took its turn and settled 60s.
T="$WORK/timings/acme"; mkdir -p "$T"
{
  jq -nc '{v:1, repo:"acme/widget", pr:2, head:"h2", exit:0, merged:true, seconds:1800, parts:{turn:400, settle:120, checks:900, review:0, merge:10, look:370}, turns:[{taken:0},{taken:400}], lost:[{at:300}], settles:[{at:420, seconds:120}], updates:[{at:540, behind:1}], runs:[], poll:30}'
  jq -nc '{v:1, repo:"acme/widget", pr:3, head:"h3", exit:0, merged:true, seconds:3600, parts:{turn:5, settle:60, checks:3000, review:0, merge:10, look:525}, turns:[{taken:5}], lost:[], settles:[{at:10, seconds:60}], updates:[], runs:[], poll:null}'
  jq -nc '{v:1, repo:"acme/widget", pr:9, head:"h9", exit:3, merged:false, seconds:100, parts:{turn:100}, turns:[], lost:[], settles:[], updates:[], runs:[], poll:null}'
  # A line two runs ending together tore, or a full disk cut short: left out, and counted.
  printf '{"v":1,"repo":"acme/widget","pr":10,"he\n'
  # A line holding a byte that is not UTF-8 is unreadable too, never a crash of the whole report.
  printf '{"v":1,"repo":"acme/widget","pr":11,"head":"\377"}\n'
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
check_eq "#4769 out of the four whose runs were read" "4" "$(w .main_red_read)"
check_eq "#4769 the final heads' runner queue median is 60s" "60" "$(w .queue_median)"
check_eq "#4769 the median price is 20 minutes, #4's floor left out" "20" "$(w .minutes_median)"
check_eq "#4769 and the mean" "20" "$(w .minutes_mean)"
check_eq "#4769 over three whole prices" "3" "$(w .priced)"
check_eq "#4769 with the one priced while a job still ran counted apart" "1" "$(w .price_partial)"
check_eq "#4769 and the jobs priced on a guess counted" "1" "$(w .priced_unsure)"
check_eq "#4769 one pull request was wanted priced, #2 ending the busy gap" "1" "$(w .price_wanted)"
check_eq "#4769 and none of those went unpriced" "0" "$(w .price_missing)"
check_eq "#4769 the window was fetched" "true" "$(w .fetched)"

# The settle waits that follow a retaken turn, from the timings lines (merged or not).
s(){ printf '%s' "$J" | jq -r ".repos[0].settle_after_retake$1"; }
check_eq "#4769 timings lines read" "3" "$(s .lines)"
check_eq "#4769 the torn line and the one that is not UTF-8 are counted, not dropped without a word" "2" "$(s .unreadable)"

# The report records the span it covers, so two reports can be compared: --days 4 back from now.
check_eq "#4769 the JSON records where the report starts" "2026-12-05T12:00:00Z" "$(printf '%s' "$J" | jq -r '.covered.from')"
check_eq "#4769 and where it ends" "2026-12-09T12:00:00Z" "$(printf '%s' "$J" | jq -r '.covered.to')"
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
check "#4769 it names the price left out" "1 left out, priced while a run was still going" "$txt"
check "#4769 and how many wanted a price and have none" "not priced 0 of 1 wanted" "$txt"
check "#4769 and the unreadable timings lines" "2 unreadable, left out" "$txt"
check "#4769 the text names the span it covers in Eastern time" "covering 2026-12-05 07:00 ET to 2026-12-09 07:00 ET" "$txt"

# A window the cache never fetched is said, never reported as having no merges (L171): 8 days back
# reaches four days before the fetch began.
J8="$(rep --json --days 8)"
check_eq "#4769 a window before the fetched span is not fetched" "false" "$(printf '%s' "$J8" | jq -r '.repos[0].windows[0].fetched')"
check_eq "#4769 and carries no merge count" "null" "$(printf '%s' "$J8" | jq -r '.repos[0].windows[0].merges')"
check_eq "#4769 the window inside it still counts its four" "4" "$(printf '%s' "$J8" | jq -r '.repos[0].windows[1].merges')"
txt8="$(rep --days 8)"
check "#4769 the text says it was not fetched, with the span the cache holds in Eastern time" "not fetched (the cache holds 2026-12-05 07:00 ET to 2026-12-09 07:00 ET)" "$txt8"
check "#4769 window times are in Eastern time too" "window 1 of 2, 2026-12-01 07:00 ET to 2026-12-05 07:00 ET" "$txt8"

# A report run later than the fetch, with no --now, ends at the fetch's end rather than labeling the
# newest window not fetched, and says so. This Mac's clock is past the fixture's 2026-12-09 12:00.
JL="$(python3 -I "$R" report --cache "$WORK/cache" --timings "$WORK/timings" --days 4 --windows 2 --json)"
check_eq "#4769 a later report ends where the fetch ended" "2026-12-09T12:00:00Z" "$(printf '%s' "$JL" | jq -r '.covered.to')"
check_eq "#4769 so its newest window still counts its four merges" "4" "$(printf '%s' "$JL" | jq -r '.repos[0].windows[1].merges')"
check_eq "#4769 and the JSON says the end was held to the fetch" "true" "$(printf '%s' "$JL" | jq -r '.now_capped')"
check "#4769 the text says so" "ending where the latest fetch ended" "$(python3 -I "$R" report --cache "$WORK/cache" --timings "$WORK/timings" --days 4 --windows 2)"

# A window inside a span fetched with --price all wants every merge in it priced, while one fetched
# by default wants only those ending a busy gap, whatever the cache's last fetch used.
cp -R "$WORK/cache" "$WORK/cache-all"
printf '{"ranges":[["2026-12-05T12:00:00Z","2026-12-09T12:00:00Z"]],"priced_all":[["2026-12-07T12:00:00Z","2026-12-09T12:00:00Z"]],"price":"busy"}\n' > "$WORK/cache-all/acme__widget/fetched.json"
rp(){ python3 -I "$R" report --cache "$1" --timings "$WORK/timings" --now 2026-12-09T12:00:00Z --days 4 --windows 2 "${@:2}"; }

# Main red after green counts only pull requests whose runs were read: #3's were never read, so the
# one red main run is unknown, not absent.
cp -R "$WORK/cache" "$WORK/cache-unread"; rm "$WORK/cache-unread/acme__widget/pr-3/runs.json"
check_eq "#4769 with #3's runs unread no red main run is seen" "0" "$(rp "$WORK/cache-unread" --json | jq -r '.repos[0].windows[1].main_red_after_green')"
check_eq "#4769 out of three read, not four" "3" "$(rp "$WORK/cache-unread" --json | jq -r '.repos[0].windows[1].main_red_read')"
check "#4769 the text says how many were read" "main red after its head passed: 0 of 3 read" "$(rp "$WORK/cache-unread")"
rm "$WORK/cache-unread/acme__widget"/pr-*/runs.json
check_eq "#4769 with none read it is not measured" "null" "$(rp "$WORK/cache-unread" --json | jq -r '.repos[0].windows[1].main_red_after_green')"
check "#4769 and says so" "main red after its head passed: not measured" "$(rp "$WORK/cache-unread")"

# A merge whose previous merge lies in another fetched span, across a hole never fetched, has no
# gap: #0 merged at 05:00 on 2026-12-07, inside the first span, and the hole runs 06:00 to 12:00.
cp -R "$WORK/cache" "$WORK/cache-hole"
jq '[{number: 0, createdAt: "2026-12-07T04:00:00Z", mergedAt: "2026-12-07T05:00:00Z", headRefOid: "h0", headTree: "t0", mergeTree: "t0", approvedAt: null}] + .' "$WORK/cache/acme__widget/prs.json" > "$WORK/cache-hole/acme__widget/prs.json"
printf '{"ranges":[["2026-12-05T12:00:00Z","2026-12-07T06:00:00Z"],["2026-12-07T12:00:00Z","2026-12-09T12:00:00Z"]],"priced_all":[]}\n' > "$WORK/cache-hole/acme__widget/fetched.json"
JH="$(rp "$WORK/cache-hole" --json)"
check_eq "#4769 #1's gap back across the hole is left out" "3" "$(printf '%s' "$JH" | jq -r '.repos[0].windows[1].gaps')"
check_eq "#4769 and counted as not measured" "1" "$(printf '%s' "$JH" | jq -r '.repos[0].windows[1].gaps_unmeasured')"
check_eq "#4769 the median gap is still 30 minutes" "1800" "$(printf '%s' "$JH" | jq -r '.repos[0].windows[1].median_gap')"
check "#4769 the text says why" "1 gap not measured, previous merge not fetched" "$(rp "$WORK/cache-hole")"

# A write cut short leaves the file it was replacing whole and no part file beside it. The object
# raises part way through being written, after some of it has gone to the part file.
cat > "$WORK/cut.py" <<'EOPY'
import importlib.util, json, os, sys
spec = importlib.util.spec_from_file_location("mgr", sys.argv[1])
mgr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mgr)
path = os.path.join(sys.argv[2], "prs.json")
with open(path, "w", encoding="utf-8", errors="strict") as f:
    f.write("[1]\n")
class Cut:
    pass
try:
    mgr.write_json(path, [{"number": n} for n in range(500)] + [Cut()])
except TypeError:
    pass
with open(path, encoding="utf-8", errors="strict") as f:
    print("kept" if f.read() == "[1]\n" else "replaced")
print(" ".join(sorted(x for x in os.listdir(sys.argv[2]) if x.endswith(".part"))) or "no part files")
EOPY
mkdir -p "$WORK/cut"
out="$(python3 -I "$WORK/cut.py" "$R" "$WORK/cut")"
check "#4769 a write cut short keeps the file it was replacing" "kept" "$out"
check "#4769 and leaves no part file beside it" "no part files" "$out"

check_eq "#4769 a window fetched with --price all wants all four" "4" "$(python3 -I "$R" report --cache "$WORK/cache-all" --timings "$WORK/timings" --now 2026-12-09T12:00:00Z --days 4 --windows 2 --json | jq -r '.repos[0].windows[1].price_wanted')"
check_not "#4769 and never no merges for it" "no merges" "$txt8"
# A cache from before the span was recorded holds no span, so every window says not fetched.
cp -R "$WORK/cache" "$WORK/cache-old"; rm "$WORK/cache-old/acme__widget/fetched.json"
txt="$(python3 -I "$R" report --cache "$WORK/cache-old" --timings "$WORK/timings" --now 2026-12-09T12:00:00Z --days 4 --windows 2)"
check "#4769 with no span recorded every window says so" "not fetched (the cache records no fetched span: run fetch again)" "$txt"

# A window with merges but nothing priced says none, never a Python None.
cp -R "$WORK/cache" "$WORK/cache-np"; rm "$WORK/cache-np/acme__widget"/pr-*/price.txt
txt="$(python3 -I "$R" report --cache "$WORK/cache-np" --timings "$WORK/timings" --now 2026-12-09T12:00:00Z --days 4 --windows 2)"
check "#4769 nothing priced reads as none" "median none, mean none minutes over 0" "$txt"
check_not "#4769 never None" "None" "$txt"
check "#4769 and the busy gap's pull request is said not priced" "not priced 1 of 1 wanted" "$txt"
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
  "api graphql"*) if [ -f "$WORK/gh-empty" ]; then echo '{"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}'; exit 0; fi
    cat <<'EOJ'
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
check_eq "#4769 fetch exits 3 when a pricing it wanted failed" "3" "$rc"
check "#4769 saying how many of how many were not priced" "not priced 1 of 1" "$out"
check_eq "#4769 the span fetched is recorded" '[["2026-12-07T12:00:00Z","2026-12-08T12:00:00Z"]]' "$(jq -c .ranges "$WORK/fetched/acme__widget/fetched.json")"
F="$WORK/fetched/acme__widget/prs.json"
check_eq "#4769 every merged pull request is listed" "1 2 3" "$(jq -r '[.[].number] | join(" ")' "$F")"
check_eq "#4769 with the head's tree from its last commit" "t2" "$(jq -r '.[1].headTree' "$F")"
check_eq "#4769 none when the last commit is not the head" "null" "$(jq -r '.[2].headTree' "$F")"
check_eq "#4769 and the approval" "2026-12-08T10:25:00Z" "$(jq -r '.[1].approvedAt' "$F")"
check_eq "#4769 only #2 ends a busy gap, so only it is priced" "1" "$(grep -c 'pulls/2$' "$WORK/gh-calls")"
check_eq "#4769 and not #3" "0" "$(grep -c 'pulls/3$' "$WORK/gh-calls")"
check "#4769 a pricing that failed is said" "acme/widget#2 not priced" "$out"
check "#4769 and counted" "1 to price, 0 priced now" "$out"

# A later fetch of another span keeps what the first one read, and records both spans. Here GitHub
# has no merges in the later day.
: > "$WORK/gh-empty"
out="$(PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/fetched" --repo acme/widget --days 1 --now 2026-12-10T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 a fetch with nothing to price exits 0" "0" "$rc"
check_eq "#4769 the pull requests fetched before are kept" "1 2 3" "$(jq -r '[.[].number] | join(" ")' "$F")"
check_eq "#4769 both spans are recorded" '[["2026-12-07T12:00:00Z","2026-12-08T12:00:00Z"],["2026-12-09T12:00:00Z","2026-12-10T12:00:00Z"]]' "$(jq -c .ranges "$WORK/fetched/acme__widget/fetched.json")"
out="$(python3 -I "$R" report --cache "$WORK/fetched" --timings "$WORK/none" --now 2026-12-10T12:00:00Z --days 3 --windows 3 --json)"
check_eq "#4769 the day between the two spans is not fetched" "true false true" "$(printf '%s' "$out" | jq -r '[.repos[0].windows[].fetched] | map(tostring) | join(" ")')"
# A span that touches or overlaps one recorded joins it.
out="$(PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/fetched" --repo acme/widget --days 1 --now 2026-12-09T12:00:00Z 2>&1)"
check_eq "#4769 a span filling the gap joins all three" '[["2026-12-07T12:00:00Z","2026-12-10T12:00:00Z"]]' "$(jq -c .ranges "$WORK/fetched/acme__widget/fetched.json")"
rm "$WORK/gh-empty"
check_eq "#4769 the span priced in full is recorded apart, and none was" "[]" "$(jq -c .priced_all "$WORK/fetched/acme__widget/fetched.json")"

# A cache file cut short never reads as empty: fetch and report stop naming it, and the file is
# left as it was for a person to look at.
cp -R "$WORK/fetched" "$WORK/torn"
printf '[{"number": 1, "createdAt"' > "$WORK/torn/acme__widget/prs.json"
out="$(PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/torn" --repo acme/widget --days 1 --now 2026-12-08T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 a torn prs.json stops fetch" "1" "$rc"
check "#4769 naming the file" "$WORK/torn/acme__widget/prs.json could not be read" "$out"
check_eq "#4769 and leaves it as it was" '[{"number": 1, "createdAt"' "$(cat "$WORK/torn/acme__widget/prs.json")"
out="$(python3 -I "$R" report --cache "$WORK/torn" --now 2026-12-10T12:00:00Z --days 3 --windows 3 2>&1)"; rc=$?
check_eq "#4769 and stops the report" "1" "$rc"
cp "$WORK/fetched/acme__widget/prs.json" "$WORK/torn/acme__widget/prs.json"
printf '{"ranges": [[' > "$WORK/torn/acme__widget/fetched.json"
out="$(PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/torn" --repo acme/widget --days 1 --now 2026-12-08T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 a torn fetched.json stops fetch" "1" "$rc"
check "#4769 naming it" "$WORK/torn/acme__widget/fetched.json could not be read" "$out"

# A price read while a run on the pull request or on main is still going is a floor: it is never
# kept as the price, so the next fetch prices it again, and fetch says so. The pricer here is a
# stand in that answers with one job still running.
cat > "$WORK/pricer" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WORK/pricer-calls"
printf 'priced pr=%s merged=true minutes=30 pr_minutes=30 main_minutes=0 runs=1 main_runs=1 jobs=2 unpriced=1 unsure=0\n' "\$3"
EOS
chmod +x "$WORK/pricer"
out="$(MERGE_GAP_REPORT_PRICER="$WORK/pricer" PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/partial" --repo acme/widget --days 1 --now 2026-12-08T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 a partial price is not a failure" "0" "$rc"
check "#4769 it is said, to be priced again later" "1 priced while a run was still going" "$out"
check_eq "#4769 no price is kept for it" "no" "$( [ -f "$WORK/partial/acme__widget/pr-2/price.txt" ] && echo yes || echo no)"
out="$(MERGE_GAP_REPORT_PRICER="$WORK/pricer" PATH="$BIN:$PATH" python3 -I "$R" fetch --cache "$WORK/partial" --repo acme/widget --days 1 --now 2026-12-08T12:00:00Z 2>&1)"
check_eq "#4769 the next fetch prices it again" "2" "$(grep -c . "$WORK/pricer-calls")"

# With no --cache the cache is this Mac's state folder, never the working folder, since it holds
# the names of every repository priced.
out="$(HOME="$WORK/home" python3 -I "$R" report --now 2026-12-09T12:00:00Z 2>&1)"
check "#4769 the cache defaults to the state folder" "no repository in the cache $WORK/home/.claude/state/merge-gap-cache" "$out"

# A cache with no repository is an error, never an empty report.
mkdir -p "$WORK/empty"
out="$(python3 -I "$R" report --cache "$WORK/empty" --now 2026-12-09T12:00:00Z 2>&1)"; rc=$?
check_eq "#4769 nothing to report is an error" "1" "$rc"
check "#4769 saying so" "no repository" "$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
