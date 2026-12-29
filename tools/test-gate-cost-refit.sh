#!/usr/bin/env bash
# Tests for tools/gate-cost-refit.py (claude-config#5135): reading main's proved trees since a
# commit the caller names, it prints each row's shares, the middle of the last nine, one run's sd,
# the line THE ONE RULE's fit gives, and every commit in the window that changed the gate's code,
# and never edits ROW_LINES. main is a throwaway repository, and gh a stand in answering from files,
# called through the GitHub allowance helper as the real one is. Every share is invented, and the
# figures asserted were worked from them by hand: newest first 0.600, 0.580, 0.620, 0.590, 0.610,
# 0.570, 0.605 | 0.500, 0.520, 0.480, 0.510, 0.490, the bar where the gate's code changed. The
# newest nine's middle is 0.590, the twelve's median 0.575, their sd 0.0522, and the fitted line
# 0.590 + 3.29 x 1.25 x 0.0522 / 3 = 0.662. The middles of nine from each run back are 0.590,
# 0.580, 0.570 and 0.520 for the four newest; the runs above the change have a median of 0.600 and
# those below 0.500.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/gate-cost-refit.py"
ROWS="$DIR/gate-cost-rows.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
hasnt(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (should not contain '$2')"; echo "  actual: ${3:0:3000}"; fi; }

# The stand in gh: a tree's green record is art-<tree>.json, a run's records the folder run-<id>; a
# missing record is an empty answer, a missing folder a download that finds nothing, and a file
# named fail-<tree> a search that fails.
FAKE="$WORK/fake"; mkdir -p "$FAKE" "$WORK/bin"
cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
case "$1 $2" in
  "api repos/owner/repo/actions/artifacts?name=green-tree-"*)
    t="${2#*green-tree-}"; t="${t%%&*}"
    [ ! -f "$FAKE/fail-$t" ] || { echo "gh: Server Error (HTTP 500)" >&2; exit 1; }
    if [ -f "$FAKE/art-$t.json" ]; then cat "$FAKE/art-$t.json"; else echo '{"total_count":0,"artifacts":[]}'; fi ;;
  "run download")
    id="$3"; dest=""; prev=""
    for a in "$@"; do [ "$prev" != "-D" ] || dest="$a"; prev="$a"; done
    [ -d "$FAKE/run-$id" ] || { echo "no valid artifacts found to download" >&2; exit 1; }
    mkdir -p "$dest" && cp -R "$FAKE/run-$id/." "$dest/" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$WORK/bin/gh"
export FAKE
export GHA_FAKE_LOG_LIB="$DIR/../payload/hooks/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$WORK/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_REMAINING_FILE GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT GH_ALLOWANCE_NOTICE_FD 2>/dev/null || true
export GHA_FAKE_ALLOWANCE="core 4000"
export REFIT_GH="$WORK/bin/gh" REFIT_REPO=owner/repo REFIT_GIT_DIR="$WORK/repo" REFIT_REF=main

# main: a gate change before the window, the start, then commits whose trees each hold a run. c6
# changes a lib the gate loads; c13 is empty, so its tree is c12's and is read once, for c13.
R="$WORK/repo"
git init -q -b main "$R"
git -C "$R" config user.email t@example.invalid; git -C "$R" config user.name t
mkdir -p "$R/payload/hooks/lib"
commit(){ # commit <name> <file to change>
  printf '%s\n' "$1" >> "$R/$2"
  git -C "$R" add -A && git -C "$R" commit -q -m "$1 subject"
}
commit pre payload/hooks/slack-drafts-only-gate.sh
commit c0 n.txt
for i in 1 2 3 4 5; do commit "c$i" n.txt; done
commit c6 payload/hooks/lib/sh-walk-shapes.py
for i in 7 8 9 10 11 12; do commit "c$i" n.txt; done
git -C "$R" commit -q --allow-empty -m "c13 subject"
sha(){ git -C "$R" log --format='%H %s' | awk -v s="$1 subject" '$0 ~ " " s "$" && !f { f = $1 } END { print f }'; }
tree(){ git -C "$R" rev-parse "$(sha "$1")^{tree}"; }
START="$(sha c0)"; C6="$(sha c6)"; PRE="$(sha pre)"

# run <commit> <id> <lines...>: commit's tree proved by run id, whose cost rows are the lines.
run(){
  local c="$1" id="$2"; shift 2
  printf '{"total_count":1,"artifacts":[{"expired":false,"created_at":"2026-12-10T00:00:00Z","workflow_run":{"id":%s}}]}\n' "$id" > "$FAKE/art-$(tree "$c").json"
  mkdir -p "$FAKE/run-$id/part-cost-rows-1"
  printf '%s\n' "$@" > "$FAKE/run-$id/part-cost-rows-1/cost-rows.txt"
}
cost(){ # cost <case> <reading>: a cost line whose first reading over its ceiling of 100 is the share
  printf 'cost measured (#2918): %s x: %s (1.00 s of processor time, unit 0.020 s, ceiling 100.0, samples %s)' "$1" "$2" "$2"
}
PLAIN='note: drafts gate budget on Linux, judging bash payload/hooks/test-pr-opening-check.sh: 6.710 s of the 11 second budget (61 percent), 6.800 s of processor time (#4328)'
YARD='note: drafts gate budget on Linux, judging bash payload/hooks/test-pr-opening-check.sh: 13.200 s of the 11 second budget (120 percent), 9.000 s of processor time; yardstick 8 wall samples 0.2300, 0.2400, 0.2500, 0.2400, 0.2600, 0.2400, 0.2300, 0.2500, at 0.1000 s a sample on the personal MacBook, so 50 percent of the budget there (#4328)'
id=1000
for pair in c13:60.0 c11:58.0 c10:62.0 c9:59.0 c8:61.0 c7:57.0 c6:60.5 c5:50.0 c4:52.0 c2:48.0 c1:51.0 c0:49.0; do
  c="${pair%%:*}"; v="${pair#*:}"; id=$((id + 1))
  lines=("$(cost one-lesson "$v")")
  case "$c" in c13|c11|c10|c9|c8) lines+=("$(cost suite-live 85.0)") ;; esac
  case "$c" in c13|c11|c10|c9) lines+=("$YARD") ;; c8|c7|c6|c5|c4) lines+=("$PLAIN") ;; esac
  run "$c" "$id" "${lines[@]}"
done
# c3's tree has no green record (its run failed, or the record expired).
before="$(shasum "$ROWS")"

out="$(python3 -B "$TOOL" "$START" one-lesson 2>&1)"; rc=$?
check "refit exits 0 having printed a row" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "it says what it read main as, and from where" "main read as main at $(git -C "$R" rev-parse --short=10 main), from ${START:0:10} (c0 subject) on" "$out"
has "it gives each run's share newest first, with its commit and run" "$(printf '%-10s  %-15s  0.490' "${START:0:10}" "run 1012")" "$out"
has "the newest commit's run, with the middle of nine from it back" "$(printf '%-10s  %-15s  0.600  0.590' "$(sha c13 | cut -c1-10)" "run 1001")" "$out"
has "the next run's middle of nine" "$(printf '%-10s  %-15s  0.580  0.580' "$(sha c11 | cut -c1-10)" "run 1002")" "$out"
has "a run with fewer than nine behind it has no middle of its own" "$(printf '%-10s  %-15s  0.490  -' "${START:0:10}" "run 1012")" "$out"
has "the middle of the last nine, the median and one run's sd over the whole window" "middle of the last 9: 0.590; median of all 12: 0.575; one run's sd over all 12: 0.0522" "$out"
has "the fitted line by the rule above ROW_LINES, beside the line it has now" "fitted line: 0.590 + 3.29 x 1.25 x 0.0522 / 3 = 0.662, against its line now of 0.826" "$out"
has "a commit in the window that changed the gate's code is named with what it changed" "$(printf "changed in the window at:\n  %s 20" "${C6:0:10}")" "$out"
check "a git that cannot list the gate's changes is said, never read as no change" "$(python3 -B -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("refit", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
m.git = lambda args: None
print("ok" if m.gate_changes("a", "b") is None else "read as no change")' "$TOOL")"
has "and the files it changed there" "payload/hooks/lib/sh-walk-shapes.py" "$out"
hasnt "a gate change before the starting commit is not named" "${PRE:0:10}" "$out"
has "the runs either side of the change are summed up apart" "$(printf '    since %s: 7 runs, median 0.600\n    before %s: 5 runs, median 0.500' "${C6:0:10}" "${C6:0:10}")" "$out"
bar="$(printf '%s\n' "$out" | grep -n -- "---- ${C6:0:10} changed the gate's code" | cut -d: -f1 | sed -n 1p)"
c6row="$(printf '%s\n' "$out" | grep -n "^  ${C6:0:10}  run" | cut -d: -f1)"
c5row="$(printf '%s\n' "$out" | grep -n "^  $(sha c5 | cut -c1-10)  run" | cut -d: -f1)"
check "the bar where the gate changed sits under the changing commit's run and over the older ones" "$([ -n "$bar" ] && [ -n "$c6row" ] && [ -n "$c5row" ] && [ "$c6row" -lt "$bar" ] && [ "$bar" -lt "$c5row" ] && echo ok || echo "c6 at ${c6row:-none}, bar at ${bar:-none}, c5 at ${c5row:-none}")"
has "a tree with no green record is named as skipped, with why" "$(sha c3 | cut -c1-10): no live green record of its tree" "$out"
has "a commit whose tree was read already for a newer one is named as such" "$(sha c12 | cut -c1-10): its tree was read already for a newer commit" "$out"
hasnt "a row not asked for is left out" "suite-live" "$out"
check "ROW_LINES is never edited" "$([ "$(shasum "$ROWS")" = "$before" ] && echo ok || echo "the tool's file changed")"

out="$(python3 -B "$TOOL" "$START" 2>&1)"; rc=$?
check "refit with no row named exits 0" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "every row is printed: one-lesson" "one-lesson, held within its limit, its line now 0.826" "$out"
has "a row with fewer than nine readings gets no line" "suite-live: only 5 runs had a reading, fewer than the 9 a middle needs, so no line is fitted" "$out"
has "a row read two ways gets no line" "budget-test-pr-opening-check: 4 of its runs were read against a yardstick and 5 were not, two different measures, so no line is fitted" "$out"

out="$(python3 -B "$TOOL" "$START" no-such-row 2>&1)"; rc=$?
check "a row no run read exits 1 and says so" "$([ "$rc" = 1 ] && [[ "$out" == *"no-such-row: no run in the window read it"* ]] && echo ok || echo "exit $rc: $out")"

out="$(python3 -B "$TOOL" 0123456789abcdef0123456789abcdef01234567 2>&1)"; rc=$?
check "a starting commit not on main exits 2 and says so" "$([ "$rc" = 2 ] && [[ "$out" == *"is not a commit on main"* ]] && echo ok || echo "exit $rc: $out")"

: > "$FAKE/fail-$(tree c10)"
out="$(python3 -B "$TOOL" "$START" one-lesson 2>&1)"; rc=$?
has "a failed search for a tree's green record is named, not read as a tree without one" "$(sha c10 | cut -c1-10): the search for its tree's green record failed" "$out"
rm -f "$FAKE/fail-$(tree c10)"

: > "$FAKE/calls"
out="$(GHA_FAKE_ALLOWANCE="core 100" python3 -B "$TOOL" "$START" one-lesson 2>&1)"; rc=$?
check "under the allowance floor the walk stops with 75 and fits nothing" "$([ "$rc" = 75 ] && [[ "$out" == *"STOPPED FOR THE GITHUB ALLOWANCE"* ]] && [[ "$out" != *"fitted line"* ]] && echo ok || echo "exit $rc: $out")"
n="$(grep -c . "$FAKE/calls")"
check "and asks GitHub once, the call that read the floor" "$([ "$n" = 1 ] && echo ok || echo "$n calls")"

out="$(python3 -B "$TOOL" 2>&1)"; rc=$?
check "refit with no starting commit is a usage error" "$([ "$rc" = 2 ] && echo ok || echo "exit $rc: $out")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
