#!/usr/bin/env bash
# Tests for lib/push-gate-report.py, the reader of the push gate ledger (claude-config#1075, #1077):
# a fixture ledger with known counts, read back, every figure checked against what was written.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORT="$DIR/lib/push-gate-report.py"
pass=0
fail=0
TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

L="$TMPROOT/push-gates.tsv"
NOW=2000000000
# finished host gate outcome repo head call model wall ms cost bytes started detail [tree]; the tree
# defaults to one per head, as a plain push's would be.
row() { printf '%s\th\t%s\t%s\t/r\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" "${11}" "${12}" "${13:-tree-$4}" >> "$L"; }
t=$((NOW - 3600))
# simplify: 4 passes, 2 blocks (c5, c6), 1 timeout, 1 no source, 1 override of the blocked commit c5.
for i in 1 2 3 4; do row "$((t + 20))" simplify pass "c$i" "id$i" haiku 10 9000 0.01 5000 "$t" ""; done
row "$((t + 20))" simplify block c5 id5 haiku 12 11000 0.01 5000 "$t" "unused|dead-code"
row "$((t + 20))" simplify block c6 id6 haiku 14 13000 0.01 5000 "$t" "debug-left"
row "$((t + 90))" simplify failopen c7 id7 haiku 90 "" "" 5000 "$t" "judge timed out after 90s"
row "$t" simplify nosource c8 id8 "" "" "" "" "" "$t" ""
# The block of c5 came from a command that committed first; the override came after the commit was
# made on its own, so its HEAD differs (c5x) while the content it delivers is the same tree.
row "$((t + 100))" simplify override c5x id9 "" "" "" "" "" "$((t + 100))" "" tree-c5
# Two refusals for time (#4969), one before the review started and one cut short once it had, and an
# override of the second: neither is a block, so neither counts toward the block rate or the false
# positive rate.
row "$((t + 112))" simplify cantjudge c11 id11 "" "" "" "" "" "$t" "ran out of time while reading the files this push carries, at 112 seconds"
row "$((t + 111))" simplify cantjudge c12 id12 haiku 40 "" "" 5000 "$((t + 71))" "ran out of time while the review was running, given only the 40 seconds left before the gate's deadline, at 111 seconds"
row "$((t + 200))" simplify override c12 id13 "" "" "" "" "" "$((t + 200))" ""
# tests: judged on id1..id5 (overlapping simplify's calls on id1..id4, not on id5), plus id10 alone.
for i in 1 2 3 4; do row "$((t + 30))" tests pass "c$i" "id$i" sonnet 30 29000 0.05 9000 "$t" ""; done
row "$((t + 200))" tests block c5 id5 sonnet 30 29000 0.05 9000 "$((t + 170))" "the x change"
row "$((t + 30))" tests pass c10 id10 sonnet 30 29000 0.05 9000 "$t" ""
# The test gate's own refusal for time before its first reading reads as one too.
row "$((t + 111))" tests cantjudge c14 id14 "" "" "" "" "" "$t" "The gate ran out of time before its first reading: 111 seconds had gone reading the push, and the hook must finish inside 120"
# Outside a 30 day window, and a line nothing can read.
row "$((NOW - 40 * 86400))" simplify block old idold haiku 10 9000 0.01 5000 "$((NOW - 40 * 86400))" "old"
printf 'garbage line\n' >> "$L"

out="$(python3 "$REPORT" --ledger "$L" --now "$NOW" --days 30 2>&1)"; rc=$?
want() { if grep -Fq -- "$1" <<< "$out"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2: no [$1] in:"; echo "$out"; fi; }
[ "$rc" = 0 ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: exit $rc"; }
want "1 lines could not be read" "an unreadable line is named, not dropped"
want "simplify gate (simplify-before-push.sh), judge: haiku" "the simplify gate and its model"
want "reached 12 pushes: judge called on 8, overridden 2, no source 1" "simplify reach counts, the old row left out"
want "of the 8 judged: passed 4, blocked 2 (33% of those it decided), judge failed 1" "simplify verdicts, a refusal for time counted as neither a block nor a decision"
want "ran out of time before a verdict 2 times, 1 of them with the judge already called: refused for time, neither a block nor a pass" "a refusal for time has its own line"
want "overridden after a block of the same content: 1 of 2 blocked pushes (UNMEASURED, under 5)" "an override is matched to its block by the tree, a thin rate is not printed as one, and an override after a refusal for time is not a false positive"
want "judge wall time: median 11s, slowest 90s, over 8 calls" "simplify judge time (10, 10, 10, 10, 12, 14, 40, 90)"
want "judge cost: \$0.06 in all, \$0.0100 a call, from the 6 calls that reported one" "simplify cost"
want "could not decide 1 times: judge timed out after 90s" "fail open reasons"
want "tests gate (require-tests-before-push.sh), judge: sonnet" "the test gate"
want "of the 6 judged: passed 5, blocked 1 (17% of those it decided)" "the test gate's refusal for time before its first reading is not a block"
want "ran out of time before a verdict 1 times, 0 of them with the judge already called" "the test gate's refusal for time before its first reading has its own line"
want "both judges on one push: 5 of the 9 pushes either judge was called on (56%); their calls overlapped in time on 4 of those 5" "co-firing and overlap"

# No ledger yet: said plainly, exit 0, never an empty report that reads as a quiet gate.
out="$(python3 "$REPORT" --ledger "$TMPROOT/none.tsv" 2>&1)"; rc=$?
[ "$rc" = 0 ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: a missing ledger exits $rc"; }
want "No push gate record on" "a missing ledger is said"

of_report="$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("report", sys.argv[1])
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)
print("\n".join(report.TIME_CUTS))' "$REPORT" 2>&1)"
of_writer="$( . "$DIR/lib/push-changes.sh" >/dev/null 2>&1; printf '%s\n' ${PC_TIME_CUTS[@]+"${PC_TIME_CUTS[@]}"} )"
if [ -n "$of_report" ] && [ "$of_report" = "$of_writer" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the wordings of a refusal for time the report reads and the ones the writer of the record keeps first (PC_TIME_CUTS in lib/push-changes.sh) differ: [$of_report] against [$of_writer]"; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
