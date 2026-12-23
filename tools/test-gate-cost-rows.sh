#!/usr/bin/env bash
# Tests for tools/gate-cost-rows.py: one row per drafts gate cost case per run, read from saved log
# text (claude-config#3170). Since 2026-11-21 every run of test-slack-drafts-only-gate.sh prints, for
# each cost case, the gate's processor seconds for each reading, the yardstick each reading was
# divided by, and every yardstick sample, so that timing the yardstick the way the gate is timed can
# be judged from a few days of CI runs (Dan's decision of 2026-11-21, "Measure more first"). The
# tool reads the three shapes those figures are printed in, and its check subcommand is what the
# drafts gate suite uses to hold the printed figures to the verdict.
#
# Every fixture line here is invented, its arithmetic worked by hand: eleven yardstick samples, three
# readings each divided by the least of the samples taken by then (the first 7, 9 and 11).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/gate-cost-rows.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }

# The body every record shares, with yardstick samples whose least of the first 7 is 0.0832 and of
# the first 9 and 11 is 0.0829: 2.560 / 0.0832 is 30.8, 2.541 / 0.0829 is 30.7, 2.600 / 0.0829 is 31.4.
Y='0.0850, 0.0832, 0.0841, 0.0839, 0.0845, 0.0836, 0.0844, 0.0829, 0.0851, 0.0838, 0.0833'
BODY="2.54 s of processor time, unit 0.083 s, ceiling 36.0, samples 30.8, 30.7, 31.4; seconds per reading 2.560, 2.541, 2.600; yardstick per reading 0.0832 from 7, 0.0829 from 9, 0.0829 from 11; yardstick 11 samples $Y; yardstick least 0.0829, median 0.0839, greatest 0.0851"
GOOD="one-lesson nfig/claude-sync lesson L174: 30.7 ($BODY)"
ROW="$(printf 'one-lesson\t36.0\t30.7\t30.8, 30.7, 31.4\t2.560, 2.541, 2.600\t0.083\t0.0832, 0.0829, 0.0829\t11\t0.0829\t0.0839\t0.0851\tno\tno')"

# 1. A line as the suite prints it, prefixed "cost measured (#2918): ".
printf 'noise before\ncost measured (#2918): %s\nnoise after\n' "$GOOD" > "$WORK/local.txt"
out="$(python3 -B "$TOOL" rows "$WORK/local.txt" 2>&1)"; rc=$?
check "rows exits 0 on a file holding a cost line" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "the header names every column" "$(printf 'run\tcase\tlimit\tleast\treadings in units\treadings in seconds\tyardstick used\tyardstick per reading\tyardstick samples\tyardstick least\tyardstick median\tyardstick greatest\tstep clock\tcache never filled')" "$out"
has "a cost measured line becomes one row with every figure" "$(printf 'local.txt\t%s' "$ROW")" "$out"
n="$(printf '%s\n' "$out" | grep -c '^local.txt' || true)"
check "and only one row" "$([ "$n" = 1 ] && echo ok || echo "$n rows")"

# 2. A passing CI run: only the notes run-all-tests prints, the suite-cold note and the one note
# carrying every other case, whose entries are separated by " | ". One of them read on the step clock.
SC="suite-cold LINE: 60.4 (5.62 s of processor time, unit 0.093 s, ceiling 77.0, samples 60.4; seconds per reading 5.620; yardstick per reading 0.0930 from 7; yardstick 7 samples 0.0931, 0.0930, 0.0950, 0.0940, 0.0933, 0.0960, 0.0944; yardstick least 0.0930, median 0.0940, greatest 0.0960)"
cold_body="${SC#*: 60.4 (}"; cold_body="${cold_body%)}"
STEP="short-budget 1.9 (0.19 s of processor time, unit 0.100 s, ceiling 36.0, samples 1.9; the gate's 11 s ran out on this machine, after 0.3 s at 0.100 s a unit, so those were read on the step clock; seconds per reading 0.190; yardstick per reading 0.1000 from 9; yardstick 9 samples 0.1000, 0.1010, 0.1020, 0.1030, 0.1040, 0.1050, 0.1060, 0.1070, 0.1080; yardstick least 0.1000, median 0.1040, greatest 0.1080)"
{
  printf '  ok    payload/hooks/test-slack-drafts-only-gate.sh   900 passed   540s\n'
  printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 60.4 (%s) (#3167)\n' "$cold_body"
  printf '          note: drafts gate costs on Linux, in units of the yardstick, each case read from an empty cache unless named warm: one-lesson 30.7 (%s) | %s (#3170)\n' "$BODY" "$STEP"
} > "$WORK/ci.txt"
out="$(python3 -B "$TOOL" rows "$WORK/ci.txt" 2>&1)"
n="$(printf '%s\n' "$out" | grep -c '^ci.txt' || true)"
check "a CI log's two notes give a row for each of their three cases" "$([ "$n" = 3 ] && echo ok || echo "$n rows: $out")"
has "the suite-cold note gives its row" "$(printf 'ci.txt\tsuite-cold\t77.0\t60.4\t60.4\t5.620\t0.093\t0.0930\t7\t0.0930\t0.0940\t0.0960\tno\tno')" "$out"
has "an entry of the costs note gives its row" "$(printf 'ci.txt\t%s' "$ROW")" "$out"
has "a reading taken on the step clock says so" "$(printf 'ci.txt\tshort-budget\t36.0\t1.9\t1.9\t0.190\t0.100\t0.1000\t9\t0.1000\t0.1040\t0.1080\tyes\tno')" "$out"
# The cold note names the copy of the suite both gates judged where there is a reference commit
# (#4870), and a run from before that names none: both are the suite-cold row, and keep picks both.
printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh as it stands at e360e95f9 from an empty cache: at 60.4 (%s) (#3167)\n' "$cold_body" > "$WORK/frozen.txt"
out="$(python3 -B "$TOOL" rows "$WORK/frozen.txt" 2>&1)"
has "#4870 a cold note naming the frozen copy gives the suite-cold row" "$(printf 'frozen.txt\tsuite-cold\t77.0\t60.4\t60.4\t5.620\t0.093\t0.0930\t7\t0.0930\t0.0940\t0.0960\tno\tno')" "$out"
out="$(python3 -B "$TOOL" keep "$WORK/frozen.txt" 2>&1)"
check "#4870 and keep picks it out of a log" "$([ "$out" = "$(cat "$WORK/frozen.txt")" ] && echo ok || echo "$out")"

# A costs note holding one case has no " | " in it, and its record's own "; yardstick 9 samples"
# must not be read as the start of a second, older style entry.
printf '          note: drafts gate costs on Linux, every case but suite-cold, in units of the yardstick and how each was read: %s (#3170)\n' "$STEP" > "$WORK/one.txt"
out="$(python3 -B "$TOOL" rows "$WORK/one.txt" 2>&1)"
has "a costs note with one case gives that case whole" "$(printf 'one.txt\tshort-budget\t36.0\t1.9\t1.9\t0.190\t0.100\t0.1000\t9\t0.1000\t0.1040\t0.1080\tyes\tno')" "$out"

# A cached case whose cache was never filled (#3170): the judgement that fills it ran out of the
# gate's seconds, so the suite reports the case unmeasured and its record says the cache was never
# filled. The row says so in its last column, so how often a runner could not measure the case can
# be counted from saved logs. The figures are those of run 44965167694 (2026-11-21) where the log
# held them, 52.0 and 1.7 units at 0.151 s a unit after 10.4 s; the yardstick samples are invented.
# 7.852 / 0.1510 is 52.0 and 0.257 / 0.1510 is 1.7.
WARM="suite-warm 1.7 (0.26 s of processor time, unit 0.151 s, ceiling 6.0, samples 52.0, 1.7; the cache was never filled, the judgement that fills it having run out of the gate's seconds after 10.4 s at 0.151 s a unit, so the first reading here filled it; seconds per reading 7.852, 0.257; yardstick per reading 0.1510 from 7, 0.1510 from 9; yardstick 9 samples 0.1530, 0.1510, 0.1520, 0.1540, 0.1550, 0.1560, 0.1525, 0.1535, 0.1545; yardstick least 0.1510, median 0.1535, greatest 0.1560)"
printf '          note: drafts gate costs on Linux, every case but suite-cold, in units of the yardstick and how each was read: %s | %s (#3170)\n' "$STEP" "$WARM" > "$WORK/unfilled.txt"
out="$(python3 -B "$TOOL" rows "$WORK/unfilled.txt" 2>&1)"
has "the header's last column is whether the cache was never filled" "$(printf '\tstep clock\tcache never filled')" "$(printf '%s\n' "$out" | sed -n 1p)"
has "a cached case whose cache was never filled says so in its row" "$(printf 'unfilled.txt\tsuite-warm\t6.0\t1.7\t52.0, 1.7\t7.852, 0.257\t0.151\t0.1510, 0.1510\t9\t0.1510\t0.1535\t0.1560\tno\tyes')" "$out"
has "and the case beside it, whose cache was not in question, says no" "$(printf 'unfilled.txt\tshort-budget\t36.0\t1.9\t1.9\t0.190\t0.100\t0.1000\t9\t0.1000\t0.1040\t0.1080\tyes\tno')" "$out"
n="$(printf '%s\n' "$out" | awk -F'\t' 'NF != 14' | grep -c . || true)"
check "every row and the header have the same 14 columns" "$([ "$n" = 0 ] && echo ok || echo "$n lines with another count: $out")"
printf '%s\n' "$WARM" | sed 's/^suite-warm /suite-warm LINE: /' > "$WORK/unfilled.log"
out="$(python3 -B "$TOOL" check "$WORK/unfilled.log" 2>&1)"
check "check passes the record of a cached case whose cache was never filled" "$([ "$out" = ok ] && echo ok || echo "$out")"

# 3. One run's file holding both shapes (a red run's kept output prints the cost lines and the notes):
# each case once, from the cost lines, never twice.
cat "$WORK/local.txt" "$WORK/ci.txt" > "$WORK/both.txt"
printf 'cost measured (#2918): %s\n' "$SC" >> "$WORK/both.txt"
out="$(python3 -B "$TOOL" rows "$WORK/both.txt" 2>&1)"
got="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "both.txt" { print $2 }' | sort | paste -s -d ' ' -)"
check "a file holding cost lines and notes gives each case once, the note's short-budget beside the two lines" "$([ "$got" = "one-lesson short-budget suite-cold" ] && echo ok || echo "rows for '$got': $out")"
# #5659: the cost cases are dealt across three suites, so a red run's log holds the cost lines of a
# suite that failed beside the notes of one that passed. The cases only the notes carry are rows too.
{
  printf 'cost measured (#2918): %s\n' "$GOOD"
  printf '  ok    payload/hooks/test-slack-drafts-only-gate-cost-startup.sh   20 passed   40s\n'
  printf '          note: drafts gate costs on Linux, in units of the yardstick, each case read from an empty cache unless named warm: own-suite 9.0 (%s) (#3170)\n' "$BODY"
} > "$WORK/split.txt"
out="$(python3 -B "$TOOL" rows "$WORK/split.txt" 2>&1)"
got="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "split.txt" { print $2 }' | sort | paste -s -d ' ' -)"
check "#5659 cost lines of one suite and the note of another give a row for each case" "$([ "$got" = "one-lesson own-suite" ] && echo ok || echo "rows for '$got': $out")"

# 4. A line from before 2026-11-21, without the new figures: still a row, the missing figures as "-".
printf 'cost measured (#2918): three-lessons LINE: 55.0 (4.40 s of processor time, unit 0.080 s, ceiling 66.0, samples 55.0)\n' > "$WORK/old.txt"
out="$(python3 -B "$TOOL" rows "$WORK/old.txt" 2>&1)"
has "an older line gives a row with what it holds and a dash for the rest" "$(printf 'old.txt\tthree-lessons\t66.0\t55.0\t55.0\t-\t0.080\t-\t-\t-\t-\t-\tno\tno')" "$out"
# And the older costs note, whose entries were "<case> <least> (<readings>)" separated by "; ".
printf '          note: drafts gate costs on Linux from an empty cache, in units of the yardstick, the least and then every reading: one-lesson 30.1 (30.1, 30.4, 31.0); suite-warm 1.9 (1.9) (#3170)\n' > "$WORK/oldnote.txt"
out="$(python3 -B "$TOOL" rows "$WORK/oldnote.txt" 2>&1)"
has "the older costs note gives a row per case" "$(printf 'oldnote.txt\tone-lesson\t-\t30.1\t30.1, 30.4, 31.0\t-')" "$out"
has "including its last case" "$(printf 'oldnote.txt\tsuite-warm\t-\t1.9\t1.9\t-')" "$out"

# 5. Two files, two runs: each row names its own.
out="$(python3 -B "$TOOL" rows "$WORK/local.txt" "$WORK/old.txt" 2>&1)"
has "rows from the first file name it" "$(printf 'local.txt\tone-lesson')" "$out"
has "rows from the second file name it" "$(printf 'old.txt\tthree-lessons')" "$out"

# 6. A file with no cost line at all is said, and fails, rather than printing an empty table (L98).
printf 'nothing here\n' > "$WORK/empty.txt"
out="$(python3 -B "$TOOL" rows "$WORK/empty.txt" 2>&1)"; rc=$?
check "a file with no cost line exits 1" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc")"
has "and names the file" "empty.txt holds no drafts gate cost line" "$out"
out="$(python3 -B "$TOOL" rows "$WORK/missing.txt" 2>&1)"; rc=$?
check "a file that is not there exits 1, never a row" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"

# 7. check: the verdict reading is the gate's seconds over the least yardstick sample taken by then,
# and nothing printed beside it. Each doctored record breaks one link and must be refused (L1).
printf '%s\n' "$GOOD" > "$WORK/good.log"
out="$(python3 -B "$TOOL" check "$WORK/good.log" 2>&1)"; rc=$?
check "check passes a record whose figures agree with its verdict" "$([ "$rc" = 0 ] && [ "$out" = ok ] && echo ok || echo "exit $rc: $out")"
printf '%s\n' "$STEP" | sed 's/^short-budget /short-budget LINE: /' > "$WORK/step.log"
out="$(python3 -B "$TOOL" check "$WORK/step.log" 2>&1)"
check "check passes a reading taken on the step clock, 9 samples before its first reading" "$([ "$out" = ok ] && echo ok || echo "$out")"
# The median put where the least was: what using a printed only figure for the verdict looks like.
printf '%s\n' "$GOOD" | sed 's/0\.0829 from 11/0.0839 from 11/; s/samples 30\.8, 30\.7, 31\.4/samples 30.8, 30.7, 31.0/' > "$WORK/median.log"
out="$(python3 -B "$TOOL" check "$WORK/median.log" 2>&1)"; rc=$?
check "check refuses a reading divided by the median rather than the least sample" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "and says which reading" "reading 3 was divided by 0.0839, but the least of the first 11 yardstick samples is 0.0829" "$out"
printf '%s\n' "$GOOD" | sed 's/samples 30\.8, 30\.7, 31\.4/samples 30.8, 29.0, 31.4/; s/: 30\.7 (/: 29.0 (/' > "$WORK/ratio.log"
out="$(python3 -B "$TOOL" check "$WORK/ratio.log" 2>&1)"
has "check refuses a reading that is not its seconds over its yardstick" "reading 2 is 29.0 units, but 2.541 s over 0.0829 s is 30.7" "$out"
printf '%s\n' "$GOOD" | sed 's/: 30\.7 (/: 31.4 (/' > "$WORK/least.log"
out="$(python3 -B "$TOOL" check "$WORK/least.log" 2>&1)"
has "check refuses a judged reading that is not the least of the readings" "judged at 31.4, but the least reading is 30.7" "$out"
printf '%s\n' "$GOOD" | sed 's/from 7, /from 5, /' > "$WORK/count.log"
out="$(python3 -B "$TOOL" check "$WORK/count.log" 2>&1)"
has "check refuses a sample schedule other than 5 before and 2 after each judgement" "the first reading was divided by the least of 5 samples, not of 7 (or 9 where the seconds ran out)" "$out"
printf 'one-lesson LINE: 30.1 (2.50 s of processor time, unit 0.083 s, ceiling 36.0, samples 30.1)\n' > "$WORK/bare.log"
out="$(python3 -B "$TOOL" check "$WORK/bare.log" 2>&1)"; rc=$?
check "check refuses a record without the per reading figures" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "and names what is missing" "one-lesson: no seconds per reading" "$out"
# Two readings printed alike with different seconds and yardsticks, invented figures and not
# measured: the judged figures are those of either one, so the second one's must be accepted. The
# first and second readings below print the same, and the record's seconds are the second's.
printf '%s\n' "$GOOD" | sed 's/seconds per reading 2\.560, 2\.541, 2\.600; yardstick per reading 0\.0832 from 7, 0\.0829 from 9/seconds per reading 2.551, 2.541, 2.600; yardstick per reading 0.0832 from 7, 0.0829 from 9/; s/samples 30\.8, 30\.7, 31\.4/samples 30.7, 30.7, 31.4/' > "$WORK/tie.log"
out="$(python3 -B "$TOOL" check "$WORK/tie.log" 2>&1)"
check "check accepts the judged figures of either of two readings that print alike" "$([ "$out" = ok ] && echo ok || echo "$out")"
# A cost log holds cost records only, so a line in it that is not one is a record whose shape the
# check no longer reads, and its case would otherwise go unchecked.
{ printf '%s\n' "$GOOD"; printf 'three-lessons LINE: 37.3 [a shape nobody reads]\n'; } > "$WORK/odd.log"
out="$(python3 -B "$TOOL" check "$WORK/odd.log" 2>&1)"; rc=$?
check "check refuses a cost log line it cannot read rather than skipping it" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "and quotes it" "line 2 is not a cost record this check reads: three-lessons LINE" "$out"
: > "$WORK/none.log"
out="$(python3 -B "$TOOL" check "$WORK/none.log" 2>&1)"; rc=$?
check "check on a log holding no record fails rather than passing nothing" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"

# 7b. A case divided by the median yardstick sample (#3406: suite-cold on Linux, Dan's choices of
# 2026-11-26, "3.65.1" and "3.71.1 Whole run median") says so per reading, "median of N", and check
# holds every such reading to the median of ALL the samples the case took, N being all of them. The
# same eleven invented samples, whose median is 0.0839: 2.560 / 0.0839 is 30.5, 2.541 / 0.0839 is
# 30.3 and 2.600 / 0.0839 is 31.0.
MED="suite-cold LINE: 30.3 (2.54 s of processor time, unit 0.084 s, ceiling 83.2, samples 30.5, 30.3, 31.0; seconds per reading 2.560, 2.541, 2.600; yardstick per reading 0.0839 median of 11, 0.0839 median of 11, 0.0839 median of 11; yardstick 11 samples $Y; yardstick least 0.0829, median 0.0839, greatest 0.0851)"
printf '%s\n' "$MED" > "$WORK/med.log"
out="$(python3 -B "$TOOL" check "$WORK/med.log" 2>&1)"; rc=$?
check "check passes a record whose readings are each divided by the median of every sample the case took" "$([ "$rc" = 0 ] && [ "$out" = ok ] && echo ok || echo "exit $rc: $out")"
printf '%s\n' "$MED" | sed 's/0\.0839 median of 11, 0\.0839 median of 11, 0\.0839 median of 11/0.0839 median of 11, 0.0839 median of 11, 0.0829 median of 11/; s/samples 30\.5, 30\.3, 31\.0/samples 30.5, 30.3, 31.4/' > "$WORK/med-least.log"
out="$(python3 -B "$TOOL" check "$WORK/med-least.log" 2>&1)"; rc=$?
check "check refuses a reading said to be divided by the median that was divided by the least" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "and says which reading" "reading 3 was divided by 0.0829, but the median of the 11 yardstick samples the case took is 0.0839" "$out"
# A reading left divided by the median of the samples taken by its own time, 0.0841 of the first 7,
# is a provisional figure: the record must hold the final one.
printf '%s\n' "$MED" | sed 's/yardstick per reading 0\.0839 median of 11, /yardstick per reading 0.0841 median of 7, /; s/samples 30\.5, 30\.3, 31\.0/samples 30.4, 30.3, 31.0/' > "$WORK/med-provisional.log"
out="$(python3 -B "$TOOL" check "$WORK/med-provisional.log" 2>&1)"; rc=$?
check "check refuses a median reading divided by fewer than all the samples the case took" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "and says so" "reading 1 was divided by the median of 7 samples, and a median unit is of all 11 the case took" "$out"
printf '%s\n' "$MED" | sed 's/yardstick per reading 0\.0839 median of 11, 0\.0839 median of 11, /yardstick per reading 0.0839 median of 11, 0.0829 from 9, /; s/samples 30\.5, 30\.3, 31\.0/samples 30.5, 30.7, 31.0/' > "$WORK/med-mixed.log"
out="$(python3 -B "$TOOL" check "$WORK/med-mixed.log" 2>&1)"; rc=$?
check "check refuses a record whose readings are divided by the least and the median both" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "and says so" "suite-cold: its readings are divided by the least sample and by the median both" "$out"
printf 'cost measured (#2918): %s\n' "$MED" > "$WORK/med-rows.txt"
out="$(python3 -B "$TOOL" rows "$WORK/med-rows.txt" 2>&1)"
has "rows marks each yardstick a median where the record says so" "$(printf '\t0.084\t0.0839 median, 0.0839 median, 0.0839 median\t11\t')" "$out"

# 8. It reads files and calls nothing: only these modules, so no network library can creep in.
imports="$(python3 -B -c 'import ast, sys
names = set()
for n in ast.walk(ast.parse(open(sys.argv[1]).read())):
    if isinstance(n, ast.Import):
        names.update(a.name.split(".")[0] for a in n.names)
    elif isinstance(n, ast.ImportFrom):
        names.add((n.module or "").split(".")[0])
    elif isinstance(n, ast.Call) and getattr(n.func, "id", "") == "__import__":
        names.add("__import__")
print(" ".join(sorted(names)))' "$TOOL" 2>&1)"
# verdicts (#4054): a case held to a reference gate prints, beside its limit, what the limit in units
# it had before would have said of the same reading, and this counts the two over saved runs.
REFB="; ceiling by the reference gate, 16.5 percent over its least of 2 readings, 2.500 and 2.520 s; by the unit limit alone"
printf 'cost measured (#2918): one-lesson nfig/claude-sync lesson L174: 30.7 (%s)\n' "${BODY/ceiling 36.0/ceiling 35.0}$REFB, 30.0, past" > "$WORK/v1.txt"
printf 'cost measured (#2918): one-lesson nfig/claude-sync lesson L174: 30.7 (%s)\ncost measured (#2918): %s\n' "${BODY/ceiling 36.0/ceiling 30.1}$REFB, 36.0, inside" "${GOOD/one-lesson/own-suite}" > "$WORK/v2.txt"
out="$(python3 -B "$TOOL" verdicts "$WORK/v1.txt" "$WORK/v2.txt" 2>&1)"; rc=$?
check "verdicts exits 0 on runs holding a case held to a reference gate" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "verdicts counts, for each such case, the runs past the reference gate's limit and the runs past the unit limit alone" "$(printf 'one-lesson\t2\t1\t1')" "$out"
check "verdicts leaves out a case no reference gate held" "$(if [[ "$out" == *own-suite* ]]; then echo "it listed own-suite: $out"; else echo ok; fi)"
out="$(python3 -B "$TOOL" verdicts "$WORK/local.txt" 2>&1)"; rc=$?
check "verdicts on runs with no case held to a reference gate exits 1, never an empty table" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
# A log cut short, or the wrong file, beside good ones: its run is missing from every count, so it
# is named and the answer is not a clean one.
printf 'noise only, the run was cut off before its cost lines\n' > "$WORK/cut.txt"
out="$(python3 -B "$TOOL" verdicts "$WORK/v1.txt" "$WORK/cut.txt" 2>&1)"; rc=$?
check "verdicts exits 1 when a file named holds no cost record, even beside a file that does" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "verdicts names the file that held no cost record" "cut.txt holds no cost record, so its run is in no count" "$out"
# A record that says what the unit limit alone would have said, but prints no ceiling to judge the
# reference gate's limit by, is left out of the counts and said to be.
printf 'cost measured (#2918): one-lesson nfig/claude-sync lesson L174: 30.7 (%s)\n' "${BODY/ceiling 36.0, /}$REFB, 30.0, past" > "$WORK/v3.txt"
out="$(python3 -B "$TOOL" verdicts "$WORK/v1.txt" "$WORK/v3.txt" 2>&1)"; rc=$?
check "verdicts exits 1 when it skips a record that prints no ceiling, as that run is short in the counts" "$([ "$rc" = 1 ] && echo ok || echo "exit $rc: $out")"
has "verdicts names a record it skipped for printing no ceiling" "v3.txt: the one-lesson record prints no ceiling, so it was skipped and is in no count" "$out"
has "verdicts counts only the records it could judge" "$(printf 'one-lesson\t1\t')" "$out"

check "the tool imports only os, re, statistics and sys" "$([ "$imports" = "os re statistics sys" ] && echo ok || echo "it imports: $imports")"

# 9. EVERY ROW A DRAFTS GATE SUITE PRINTS (#4370). Beside the two notes of the main suite, the
# scripts suite prints how much of the gate's budget one judgement took (#4328) and the runners
# suite how long two shortcuts took against their limit (#4427). Each is a row with a reading and
# the limit that run was held to.
BUDGET_NOTE='          note: drafts gate budget on Linux, judging bash payload/hooks/test-pr-review.sh: 6.710 s of the 11 second budget (61 percent), 6.800 s of processor time (#4328)'
LONG_NOTE='          note: long lines (#4427): sh_binds_outside 0.423 s against 0.402 s cutting and asking, limit 0.513 s; sh_binds 0.339 s against 0.329 s searching, limit 0.362 s'
LONG_OLD='          note: long lines (#4427): sh_binds_outside 0.423 s against 0.402 s cutting and asking; sh_binds 0.339 s against 0.329 s searching'
printf '%s\n%s\n' "$BUDGET_NOTE" "$LONG_NOTE" > "$WORK/other-suites.txt"
out="$(python3 -B "$TOOL" rows "$WORK/other-suites.txt" 2>&1)"; rc=$?
check "#4370 rows reads the budget note and the long lines note" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "#4370 the budget note is a row held to the budget it names" "$(printf 'other-suites.txt\tbudget-test-pr-review\t11\t6.710\t6.710\t')" "$out"
has "#4370 the long lines note gives the row of its first shortcut" "$(printf 'other-suites.txt\tlong-lines-outside\t0.513\t0.423\t0.423\t')" "$out"
has "#4370 and of its second" "$(printf 'other-suites.txt\tlong-lines-binds\t0.362\t0.339\t0.339\t')" "$out"
# Since #5428 the runners suite prints the outside figures to four places, as a cut of 0.013 s
# printed to three moves its share by up to 4 percent. The fixture's figures are made up.
LONG_FOUR='          note: long lines (#4427): sh_binds_outside 0.0140 s against 0.0130 s cutting and asking, limit 0.0163 s; sh_binds 0.205 s against 0.204 s searching, limit 0.259 s; medians of 7 readings'
printf '%s\n' "$LONG_FOUR" > "$WORK/long-four.txt"
out="$(python3 -B "$TOOL" shares "$WORK/long-four.txt" 2>&1)"
has "#5428 an outside row printed to four places is read to four places" "$(printf 'long-lines-outside\t0.859\twithin')" "$out"
# Since #4991 the budget note also times a yardstick by the wall clock, before and after the
# judgement, and names what one sample of it takes on the personal MacBook. The row is then the
# judgement's seconds over the median sample, held to the budget over the MacBook's sample: the
# share of the budget the same work would take there. The fixture's figures are made up, not
# measured, so the share is 0.500: 13.2 s over a median of 0.24 s is 55.0 units, and 11 s over 0.1
# s is 110.0.
YARD_NOTE='          note: drafts gate budget on Linux, judging bash payload/hooks/test-pr-review.sh: 13.200 s of the 11 second budget (120 percent), 9.000 s of processor time; yardstick 8 wall samples 0.2300, 0.2400, 0.2500, 0.2400, 0.2600, 0.2400, 0.2300, 0.2500, at 0.1000 s a sample on the personal MacBook, so 50 percent of the budget there (#4328)'
printf '%s\n' "$YARD_NOTE" > "$WORK/yard-note.txt"
out="$(python3 -B "$TOOL" rows "$WORK/yard-note.txt" 2>&1)"; rc=$?
has "#4991 a budget note with a yardstick is a row of units of the median sample, held to the budget in the MacBook's samples" "$(printf 'yard-note.txt\tbudget-test-pr-review\t110.000\t55.000\t55.000\t')" "$out"
out="$(python3 -B "$TOOL" shares "$WORK/yard-note.txt" 2>&1)"; rc=$?
check "#4991 its share is the judgement's units over the budget's, 55.0 of 110.0, marked as read against a yardstick" "$([ "$rc" = 0 ] && [ "$out" = "$(printf 'budget-test-pr-review\t0.500\twithin\tyardstick')" ] && echo ok || echo "exit $rc: $out")"
# The same work on a runner twice as slow: twice the seconds and every sample twice as long.
YARD_SLOW="${YARD_NOTE/13.200 s/26.400 s}"
YARD_SLOW="${YARD_SLOW/0.2300, 0.2400, 0.2500, 0.2400, 0.2600, 0.2400, 0.2300, 0.2500/0.4600, 0.4800, 0.5000, 0.4800, 0.5200, 0.4800, 0.4600, 0.5000}"
printf '%s\n' "$YARD_SLOW" > "$WORK/yard-slow.txt"
out="$(python3 -B "$TOOL" shares "$WORK/yard-slow.txt" 2>&1)"; rc=$?
check "#4991 the same judgement on a runner twice as slow has the same share, so runner speed alone moves no verdict" "$([ "$rc" = 0 ] && [ "$out" = "$(printf 'budget-test-pr-review\t0.500\twithin\tyardstick')" ] && echo ok || echo "exit $rc: $out")"
# Twice the seconds on the same runner is twice the share: the yardstick cancels speed, not cost.
printf '%s\n' "${YARD_NOTE/13.200 s/26.400 s}" > "$WORK/yard-dear.txt"
out="$(python3 -B "$TOOL" shares "$WORK/yard-dear.txt" 2>&1)"
check "#4991 a judgement twice as dear on the same runner has twice the share" "$([ "$out" = "$(printf 'budget-test-pr-review\t1.000\twithin\tyardstick')" ] && echo ok || echo "$out")"
# A yardstick that cannot place a limit gives no share, never one of zero or of the raw seconds, and
# shares exits 4 naming it, so the walk over main's runs says the reader failed on that run rather
# than reading it as a run with one row fewer. The two notes below are what the scripts suite
# prints when its samples' median took no time and when it timed none.
printf '%s\n' "${YARD_NOTE/yardstick 8 wall samples/yardstick 7 wall samples}" > "$WORK/yard-count.txt"
out="$(python3 -B "$TOOL" shares "$WORK/yard-count.txt" 2>&1)"; rc=$?
check "#4991 a note whose sample count is not the samples it lists gives no share, says why and exits 4" "$([ "$rc" = 4 ] && [[ "$out" != *"budget-test-pr-review"$'\t'* ]] && [[ "$out" == *"budget-test-pr-review"*"says 7 yardstick samples and lists 8"* ]] && echo ok || echo "exit $rc: $out")"
YARD_ZERO="${YARD_NOTE/0.2300, 0.2400, 0.2500, 0.2400, 0.2600, 0.2400, 0.2300, 0.2500/0.0000, 0.0000, 0.0000, 0.0000, 0.0000, 0.0000, 0.0000, 0.0000}"
printf '%s\n' "${YARD_ZERO/so 50 percent/so no percent}" > "$WORK/yard-zero.txt"
out="$(python3 -B "$TOOL" shares "$WORK/yard-zero.txt" 2>&1)"; rc=$?
check "#4991 a note whose median sample took no time, as the suite prints it, gives no share, says why and exits 4" "$([ "$rc" = 4 ] && [[ "$out" != *"budget-test-pr-review"$'\t'* ]] && [[ "$out" == *"budget-test-pr-review"*"no time"* ]] && echo ok || echo "exit $rc: $out")"
YARD_NONE="${YARD_NOTE/yardstick 8 wall samples 0.2300, 0.2400, 0.2500, 0.2400, 0.2600, 0.2400, 0.2300, 0.2500/yardstick 0 wall samples none}"
printf '%s\n' "${YARD_NONE/so 50 percent/so no percent}" > "$WORK/yard-none.txt"
out="$(python3 -B "$TOOL" shares "$WORK/yard-none.txt" 2>&1)"; rc=$?
check "#4991 a note that timed no yardstick sample, as the suite prints it, gives no share, says why and exits 4" "$([ "$rc" = 4 ] && [[ "$out" != *"budget-test-pr-review"$'\t'* ]] && [[ "$out" == *"budget-test-pr-review"*"no time"* ]] && echo ok || echo "exit $rc: $out")"
# A budget note the reader cannot read at all fails the same way and is still handed on whole, so
# it never vanishes from a run.
YARD_ODD="${YARD_NOTE/so 50 percent/so most of the budget}"
printf '%s\n' "$YARD_ODD" > "$WORK/yard-odd.txt"
out="$(python3 -B "$TOOL" shares "$WORK/yard-odd.txt" 2>&1)"; rc=$?
check "#4991 a budget note the reader cannot read gives no share, names the note and exits 4" "$([ "$rc" = 4 ] && [[ "$out" == *"budget-test-pr-review"*"cannot be read"* ]] && [[ "$out" != *"holds no drafts gate cost line"* ]] && echo ok || echo "exit $rc: $out")"
out="$(python3 -B "$TOOL" keep "$WORK/yard-odd.txt" 2>&1)"; rc=$?
check "#4991 keep hands on a budget note it cannot read, whole, for the walk to fail on" "$([ "$rc" = 0 ] && [ "$out" = "$YARD_ODD" ] && echo ok || echo "exit $rc: $out")"
out="$(python3 -B "$TOOL" keep "$WORK/yard-note.txt" 2>&1)"
check "#4991 keep hands on the budget note with its yardstick whole" "$([ "$out" = "$YARD_NOTE" ] && echo ok || echo "printed: $out")"
printf '%s\n' "$LONG_OLD" > "$WORK/long-old.txt"
out="$(python3 -B "$TOOL" rows "$WORK/long-old.txt" 2>&1)"
has "#4370 a long lines note that prints no limit gives its rows without one" "$(printf 'long-old.txt\tlong-lines-binds\t-\t0.339\t')" "$out"
# Since #4816 the note goes on to say how many readings each figure is the median of, and what each
# part of sh_binds beyond the search cost, so CI shows where sh_binds' time goes. The rows are the
# same two.
LONG_PARTS="$LONG_NOTE; medians of 7 readings; inside sh_binds (#4816): sh_quote_open 0.0010 s, sh_command_at 0.0008 s, sh_quoted_word_at 0.0010 s"
printf '%s\n' "$LONG_PARTS" > "$WORK/long-parts.txt"
out="$(python3 -B "$TOOL" rows "$WORK/long-parts.txt" 2>&1)"; rc=$?
check "#4816 rows reads a long lines note that goes on to the parts of sh_binds" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "#4816 its first row keeps its reading and limit" "$(printf 'long-parts.txt\tlong-lines-outside\t0.513\t0.423\t0.423\t')" "$out"
has "#4816 and its second row too" "$(printf 'long-parts.txt\tlong-lines-binds\t0.362\t0.339\t0.339\t')" "$out"
out="$(python3 -B "$TOOL" keep "$WORK/long-parts.txt" 2>&1)"
check "#4816 keep hands on the whole note, its parts included, for the walk over main's runs" "$([ "$out" = "$LONG_PARTS" ] && echo ok || echo "printed: $out")"

# keep: the lines of a part's log the reader reads, as they stand, so the part hands on exactly
# what the walk over main's runs reads back, whatever else the log holds.
{
  printf 'noise\n'; printf '%s\n' "$BUDGET_NOTE"
  printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 60.4 (%s) (#3167)\n' "$cold_body"
  printf '  ok    payload/hooks/test-other.sh   12 passed   3s\n'
  printf '          note: drafts gate costs on Linux, every case but suite-cold: one-lesson 30.7 (%s) | %s (#3170)\n' "$BODY" "$STEP"
  printf '%s\n' "$LONG_NOTE"; printf 'cost measured (#2918): %s\n' "$GOOD"
  printf '          note: drafts gate phases on Linux, bash tests/test-claude-sync.sh cold (#3170): read 1.0 s\n'
} > "$WORK/part.log"
out="$(python3 -B "$TOOL" keep "$WORK/part.log" 2>&1)"; rc=$?
check "#4370 keep exits 0 on a log holding cost lines" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
want="$(grep -v -e '^noise' -e 'test-other.sh' -e 'phases on' "$WORK/part.log")"
check "#4370 keep prints every cost line of the log and nothing else, as written" "$([ "$out" = "$want" ] && echo ok || echo "printed: $out")"
printf 'noise only\n' > "$WORK/bare.log"
out="$(python3 -B "$TOOL" keep "$WORK/bare.log" 2>&1)"; rc=$?
check "#4370 keep exits 3 and says so on a log holding no cost line, so nothing empty is handed on" "$([ "$rc" = 3 ] && [[ "$out" == *"holds no drafts gate cost line"* ]] && echo ok || echo "exit $rc: $out")"

# shares: each row's first reading over the limit that run was held to, and which way it is held.
# A control is held to read past its limit, and its record says so.
CTRL="slow-reader 67.9 (11.54 s of processor time, unit 0.170 s, ceiling 34.4, samples 67.9; seconds per reading 11.538; yardstick per reading 0.1699 from 7; yardstick 7 samples 0.1718, 0.1912, 0.1706, 0.1795, 0.1899, 0.1714, 0.1699; yardstick least 0.1699, median 0.1718, greatest 0.1912; held past this ceiling, a control)"
WARM="suite-warm 2.1 (0.34 s of processor time, unit 0.160 s, ceiling 6.0, samples 66.9, 2.1; the cache was never filled, the judgement that fills it having run out of the gate's seconds after 11.2 s, so the first reading here filled it; seconds per reading 10.7, 0.336; yardstick per reading 0.1600 from 7, 0.1600 from 9; yardstick 9 samples 0.1600, 0.1600, 0.1600, 0.1600, 0.1600, 0.1600, 0.1600, 0.1600, 0.1600; yardstick least 0.1600, median 0.1600, greatest 0.1600)"
{
  printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 60.4 (%s) (#3167)\n' "$cold_body"
  printf '          note: drafts gate costs on Linux, every case but suite-cold: one-lesson 30.7 (%s) | %s | %s (#3170)\n' "${BODY/samples 30.8, 30.7, 31.4/samples 31.4, 30.7, 30.8}" "$CTRL" "$WARM"
  printf '%s\n%s\n' "$BUDGET_NOTE" "$LONG_OLD"
} > "$WORK/run.txt"
out="$(python3 -B "$TOOL" shares "$WORK/run.txt" 2>&1)"; rc=$?
check "#4370 shares exits 0 on a run holding cost rows" "$([ "$rc" = 0 ] && echo ok || echo "exit $rc: $out")"
has "#4370 a row's share is its FIRST reading over its limit: 31.4 of 36.0" "$(printf 'one-lesson\t0.872\twithin')" "$out"
has "#4370 the cold row's share is its reading over its limit: 60.4 of 77.0" "$(printf 'suite-cold\t0.784\twithin')" "$out"
has "#4370 the budget row's share is its seconds over the budget: 6.710 of 11" "$(printf 'budget-test-pr-review\t0.610\twithin')" "$out"
check "#4991 a budget note from before the yardstick carries no mark, so it is never counted as read against one" "$(grep -q "$(printf '^budget-test-pr-review\t0.610\twithin$')" <<< "$out" && echo ok || echo "$out")"
has "#4370 a control's share is read too, held past its limit" "$(printf 'slow-reader\t1.974\tpast')" "$out"
has "#4370 a row whose cache was never filled has no share, its reading being of another case, and says so rather than being left out" "$(printf 'suite-warm\tunfilled\twithin')" "$out"
check "#4370 a row that prints no limit has no share" "$([[ "$out" != *long-lines* ]] && echo ok || echo "$out")"
{ cat "$WORK/run.txt"; printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 40.0 (%s) (#3167)\n' "${cold_body/samples 60.4/samples 40.0}"; } > "$WORK/twice.txt"
out="$(python3 -B "$TOOL" shares "$WORK/twice.txt" 2>&1)"
check "#4370 a row printed twice in one run has no share, and the others still do" "$([[ "$out" != *"suite-cold"$'\t'* ]] && [[ "$out" == *"one-lesson"$'\t'* ]] && [[ "$out" == *"suite-cold: 2 readings"* ]] && echo ok || echo "$out")"
# suite-live (#4870) is this tree's own claude-sync suite, judged from an empty cache, while the
# cold row reads the copy at the reference commit. No run fails on it alone, so it is watched here
# like every row: rows and shares both give it.
LIVE="suite-live 60.4 ($cold_body)"
printf '          note: drafts gate costs on Linux, every case but suite-cold: one-lesson 30.7 (%s) | %s (#3170)\n' "$BODY" "$LIVE" > "$WORK/live.txt"
out="$(python3 -B "$TOOL" rows "$WORK/live.txt" 2>&1)"
has "#4870 rows gives the live suite's row, as every case's" "$(printf 'live.txt\tsuite-live\t77.0\t60.4\t')" "$out"
out="$(python3 -B "$TOOL" shares "$WORK/live.txt" 2>&1)"; rc=$?
check "#4870 shares gives the live suite its share of its limit, 60.4 of 77.0, and the case beside it one" "$([ "$rc" = 0 ] && [[ "$out" == *"suite-live"$'\t'"0.784"$'\t'"within"* ]] && [[ "$out" == *"one-lesson"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
out="$(python3 -B "$TOOL" shares "$WORK/bare.log" 2>&1)"; rc=$?
check "#4370 shares exits 1 on a run holding no cost line" "$([ "$rc" = 1 ] && [[ "$out" == *"holds no drafts gate cost line"* ]] && echo ok || echo "exit $rc: $out")"
# The main suite's cost lines, when its log shows them, stand in for its two notes, never for the
# other suites' notes, which are rows of their own (#4370 review).
{ printf 'cost measured (#2918): %s\n' "$GOOD"; printf '%s\n%s\n' "$BUDGET_NOTE" "$LONG_NOTE"; } > "$WORK/marked.txt"
out="$(python3 -B "$TOOL" shares "$WORK/marked.txt" 2>&1)"
check "#4370 a run whose log shows the main suite's cost lines still gives the budget row and both long lines rows" "$([[ "$out" == *"budget-test-pr-review"$'\t'* ]] && [[ "$out" == *"long-lines-outside"$'\t'* ]] && [[ "$out" == *"long-lines-binds"$'\t'* ]] && echo ok || echo "$out")"

# THE ONE RULE (#4370, #4619): over the newest runs that have a reading of a row, the middle share
# of RUNS of them against that row's line. A row held within its limit is red past its line, a
# control under its line, and a row with fewer readings than RUNS is unmeasured, never green.
RUNS="$(python3 -B "$TOOL" runs 2>&1)"
check "#4370 the rule reads nine runs" "$([ "$RUNS" = 9 ] && echo ok || echo "runs said '$RUNS'")"
# judge_tsv <name> <case> <held> <share>...: one line per run, newest first, run n named r<n>.
judge_tsv(){ local f="$WORK/$1.tsv" c="$2" h="$3" n=0 s; shift 3; : > "$f"; for s in "$@"; do n=$((n + 1)); printf 'r%s\t%s\t%s\t%s\n' "$n" "$c" "$s" "$h" >> "$f"; done; }
line_of(){ python3 -B "$TOOL" line "$1" "$2" 2>&1; }
check "#4370 #4619 a row held within its limit has a line of 0.800 unless its own was measured: a margin of 20 percent" "$([ "$(line_of own-suite within)" = 0.800 ] && echo ok || echo "it said $(line_of own-suite within)")"
check "#4370 a control's line is 1.200, the same margin past its limit" "$([ "$(line_of slow-reader past)" = 1.200 ] && echo ok || echo "it said $(line_of slow-reader past)")"
# The cold row's line is read here, never written, so a refit edits it in tools/gate-cost-rows.py
# and the fit's own readings below (#4870); at it the middle is within, and one thousandth past it, red.
cold_line="$(line_of suite-cold within)"
check "#4370 #4870 the cold row has a line of its own, a share of its limit under one" "$([[ "$cold_line" =~ ^0\.[0-9]{3}$ ]] && [ "$cold_line" != 0.000 ] && echo ok || echo "it said $cold_line")"
cold_past="$(python3 -c 'import sys; print("%.3f" % (float(sys.argv[1]) + 0.001))' "$cold_line" 2>&1)"
judge_tsv cold-at suite-cold within "$cold_line" "$cold_line" "$cold_line" "$cold_line" "$cold_line" "$cold_line" "$cold_line" "$cold_line" "$cold_line"
out="$(python3 -B "$TOOL" judge "$WORK/cold-at.tsv" 2>&1)"; rc=$?
check "#4870 a cold row whose middle is at its line of $cold_line is green" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"suite-cold"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv cold-past suite-cold within "$cold_past" "$cold_past" "$cold_past" "$cold_past" "$cold_past" "$cold_past" "$cold_past" "$cold_past" "$cold_past"
out="$(python3 -B "$TOOL" judge "$WORK/cold-past.tsv" 2>&1)"; rc=$?
check "#4870 and at $cold_past, one thousandth past it, red" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"suite-cold"$'\t'*"took $cold_past of its limit, past its line of $cold_line"* ]] && echo ok || echo "exit $rc: $out")"
# The line against the readings it was fitted from (#4870), so a refit replaces these two with its
# own: the busiest window of nine main saw on the frozen input with no change to the gate, runner
# load alone (trees 513f2824b to 598e2fe6f, newest first), and the median of all of them. The busy
# window stays green, and nine runs 10 percent over the median are red.
cold_fit_median=0.795
judge_tsv cold-busy-night suite-cold within 0.861 0.916 0.927 0.939 0.875 0.831 0.857 0.806 0.804
out="$(python3 -B "$TOOL" judge "$WORK/cold-busy-night.tsv" 2>&1)"; rc=$?
check "#4870 the cold line of $cold_line keeps the busiest window it was fitted from, a middle of 0.861, green (after a refit, put the new fit's busiest window here)" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"suite-cold"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
cold_rise="$(python3 -c 'import sys; print("%.3f" % (float(sys.argv[1]) * 1.10))' "$cold_fit_median" 2>&1)"
judge_tsv cold-rise suite-cold within "$cold_rise" "$cold_rise" "$cold_rise" "$cold_rise" "$cold_rise" "$cold_rise" "$cold_rise" "$cold_rise" "$cold_rise"
out="$(python3 -B "$TOOL" judge "$WORK/cold-rise.tsv" 2>&1)"; rc=$?
check "#4870 the cold line of $cold_line turns a row 10 percent over its fit's median of $cold_fit_median, $cold_rise, red (after a refit, set cold_fit_median to the new fit's)" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"suite-cold"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
# suite-live's line is its own, read here as the cold row's is (#4870): at it green, one thousandth
# past it red.
live_line="$(line_of suite-live within)"
check "#4870 the live suite's row has a line of its own, a share of its limit under one, not the rule's" "$([[ "$live_line" =~ ^0\.[0-9]{3}$ ]] && [ "$live_line" != 0.000 ] && [ "$live_line" != 0.800 ] && echo ok || echo "it said $live_line")"
live_past="$(python3 -c 'import sys; print("%.3f" % (float(sys.argv[1]) + 0.001))' "$live_line" 2>&1)"
judge_tsv live-at suite-live within "$live_line" "$live_line" "$live_line" "$live_line" "$live_line" "$live_line" "$live_line" "$live_line" "$live_line"
out="$(python3 -B "$TOOL" judge "$WORK/live-at.tsv" 2>&1)"; rc=$?
check "#4870 a live suite row whose middle is at its line of $live_line is green" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"suite-live"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv live-past suite-live within "$live_past" "$live_past" "$live_past" "$live_past" "$live_past" "$live_past" "$live_past" "$live_past" "$live_past"
out="$(python3 -B "$TOOL" judge "$WORK/live-past.tsv" 2>&1)"; rc=$?
check "#4870 and at $live_past, one thousandth past it, red" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"suite-live"$'\t'*"took $live_past of its limit, past its line of $live_line"* ]] && echo ok || echo "exit $rc: $out")"
check "#4370 a row nobody named gets the rule's line, so no row is left out" "$([ "$(line_of a-row-added-tomorrow within)" = 0.800 ] && echo ok || echo "it said $(line_of a-row-added-tomorrow within)")"

judge_tsv creep own-suite within 0.700 0.710 0.720 0.730 0.740 0.750 0.760 0.770 0.780
out="$(python3 -B "$TOOL" judge "$WORK/creep.tsv" 2>&1)"; rc=$?
check "#4370 a row creeping from 0.700 to 0.780, each run inside its 20 percent margin, is green while its middle is 0.740" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"own-suite"$'\t'*"0.740"* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv creep-on own-suite within 0.850 0.840 0.830 0.820 0.810 0.800 0.790 0.780 0.770 0.700 0.700
out="$(python3 -B "$TOOL" judge "$WORK/creep-on.tsv" 2>&1)"; rc=$?
check "#4370 and as it goes on rising, under 1.000 in every run, its middle passes 0.800 and it is red" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"own-suite"$'\t'*"took 0.810 of its limit"*"past its line of 0.800"*"r1 0.850"*"r9 0.770"* ]] && [[ "$out" != *r10* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv middle own-suite within 0.400 0.450 0.500 0.550 0.500 0.450 0.400 0.500 0.500
out="$(python3 -B "$TOOL" judge "$WORK/middle.tsv" 2>&1)"; rc=$?
check "#4370 a row in the middle of its limit is green" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"own-suite"$'\t'*"0.500"* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv eight own-suite within 0.400 0.400 0.400 0.400 0.400 0.400 0.400 0.400
out="$(python3 -B "$TOOL" judge "$WORK/eight.tsv" 2>&1)"; rc=$?
check "#4370 a row with eight readings is unmeasured, never green" "$([ "$rc" = 1 ] && [[ "$out" == "unmeasured"$'\t'"own-suite"$'\t'*"only 8 runs had a reading"* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv at-line own-suite within 0.800 0.800 0.800 0.800 0.800 0.800 0.800 0.800 0.800
out="$(python3 -B "$TOOL" judge "$WORK/at-line.tsv" 2>&1)"
check "#4370 a middle at its line exactly is within it" "$([[ "$out" == green* ]] && echo ok || echo "$out")"
judge_tsv ctrl-close slow-reader past 1.150 1.150 1.150 1.150 1.150 1.900 1.900 1.900 1.900
out="$(python3 -B "$TOOL" judge "$WORK/ctrl-close.tsv" 2>&1)"; rc=$?
check "#4370 a control whose middle falls under 1.200 of its limit is red: it is near passing a gate it must fail" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"slow-reader"$'\t'*"1.150"*"under its line of 1.200"* ]] && echo ok || echo "exit $rc: $out")"
judge_tsv ctrl-far slow-reader past 1.900 1.900 1.900 1.900 1.900 1.900 1.900 1.900 1.900
out="$(python3 -B "$TOOL" judge "$WORK/ctrl-far.tsv" 2>&1)"
check "#4370 a control well past its limit is green" "$([[ "$out" == green* ]] && echo ok || echo "$out")"
# Two rows, one run missing one of them: that run is passed over for that row alone, and named.
{ cat "$WORK/middle.tsv"; printf 'r10\town-suite\t0.500\twithin\n'; } > "$WORK/gap.tsv"
for n in 1 3 4 5 6 7 8 9 10; do printf 'r%s\tone-lesson\t0.700\twithin\n' "$n" >> "$WORK/gap.tsv"; done
out="$(python3 -B "$TOOL" judge "$WORK/gap.tsv" 2>&1)"; rc=$?
check "#4370 a run without one row's reading is passed over for that row, the next older run read in its place, and named" "$([ "$rc" = 0 ] && [[ "$out" == *"green"$'\t'"one-lesson"$'\t'*"r10 0.700"*"passed over, having no reading of it: r2"* ]] && echo ok || echo "exit $rc: $out")"
check "#4370 and every row of the runs is judged, one line each" "$([ "$(grep -c . <<< "$out")" = 2 ] && echo ok || echo "$out")"
judge_tsv mixed-dir own-suite within 0.500 0.500 0.500 0.500 0.500 0.500 0.500 0.500 0.500
printf 'r1\town-suite\t0.500\tpast\n' >> "$WORK/mixed-dir.tsv"
out="$(python3 -B "$TOOL" judge "$WORK/mixed-dir.tsv" 2>&1)"; rc=$?
check "#4370 a row whose runs disagree on which way it is held is unmeasured, never judged either way" "$([ "$rc" = 1 ] && [[ "$out" == unmeasured*"held within its limit in some runs and past it in others"* ]] && echo ok || echo "exit $rc: $out")"

# THE WINDOW (#4370 review): a row is read from main's newest WINDOW runs and no further, with or
# without a reading of it, so a row missing from the newest runs is never judged on older ones, and
# the walk reads a bounded number of trees.
WINDOW="$(python3 -B "$TOOL" window 2>&1)"
check "#4370 the rule reads a row from main's newest 12 runs and no further" "$([ "$WINDOW" = 12 ] && echo ok || echo "window said '$WINDOW'")"
[[ "$WINDOW" =~ ^[0-9]+$ ]] || WINDOW=12
# late <name> <runs without the row>: one-lesson in every one of WINDOW + 1 runs, own-suite in
# none of the newest <n> and in every one after them.
late(){ local f="$WORK/$1.tsv" n; : > "$f"; for n in $(seq 1 $((WINDOW + 1))); do printf 'r%s\tone-lesson\t0.500\twithin\n' "$n" >> "$f"; [ "$n" -le "$2" ] || printf 'r%s\town-suite\t0.500\twithin\n' "$n" >> "$f"; done; }
late late-ok $((WINDOW - RUNS))
out="$(python3 -B "$TOOL" judge "$WORK/late-ok.tsv" 2>&1)"; rc=$?
check "#4370 a row missing from the newest $((WINDOW - RUNS)) runs still has its $RUNS inside the window and is judged" "$([ "$rc" = 0 ] && [[ "$out" == *"green"$'\t'"own-suite"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
late late-out $((WINDOW - RUNS + 1))
out="$(python3 -B "$TOOL" judge "$WORK/late-out.tsv" 2>&1)"; rc=$?
check "#4370 a row missing from one more of the newest runs is unmeasured, never green on runs older than the window" "$([ "$rc" = 1 ] && [[ "$out" == *"unmeasured"$'\t'"own-suite"$'\t'*"only $((RUNS - 1)) runs had a reading"* ]] && [[ "$out" != *"r$((WINDOW + 1)) "* ]] && echo ok || echo "exit $rc: $out")"
# A run with no row at all, which the walk writes as its name alone, is one of the window's runs.
{ printf 'r0\n'; cat "$WORK/late-ok.tsv"; } > "$WORK/late-bare.tsv"
out="$(python3 -B "$TOOL" judge "$WORK/late-bare.tsv" 2>&1)"; rc=$?
check "#4370 a run with no row at all is one of the window's runs, so the row it pushes out is unmeasured" "$([ "$rc" = 1 ] && [[ "$out" == *"unmeasured"$'\t'"own-suite"$'\t'*"only $((RUNS - 1)) runs had a reading in the newest $WINDOW"* ]] && echo ok || echo "exit $rc: $out")"
check "#4370 and is named by whoever read it, not again under each row" "$([[ "$out" != *"r0"* ]] && echo ok || echo "$out")"
# A row whose cache was never filled in some runs printed a reading of another case there. Short
# of its runs for that reason alone it is not judged, and says why, but it does not stand for a row
# the runs stopped printing. It is never green either: nothing else watches a cache that stays
# unfilled, so the answer is not all green and the walk counts the push.
: > "$WORK/warm.tsv"
for n in $(seq 1 "$WINDOW"); do
  printf 'r%s\tone-lesson\t0.500\twithin\n' "$n" >> "$WORK/warm.tsv"
  if [ $((n % 3)) = 0 ]; then printf 'r%s\tsuite-warm\tunfilled\twithin\n' "$n"; else printf 'r%s\tsuite-warm\t0.300\twithin\n' "$n"; fi >> "$WORK/warm.tsv"
done
out="$(python3 -B "$TOOL" judge "$WORK/warm.tsv" 2>&1)"; rc=$?
check "#4370 a row printed in every run but unfilled in a third of them is not judged, and says its cache was never filled" "$([[ "$out" == *"unfilled"$'\t'"suite-warm"$'\t'*"never filled"*"r3"* ]] && echo ok || echo "exit $rc: $out")"
check "#4370 and it leaves the answer short of all green, while the other row is still judged green" "$([ "$rc" = 1 ] && [[ "$out" == *"green"$'\t'"one-lesson"$'\t'* ]] && echo ok || echo "exit $rc: $out")"

# WARN ONLY UNTIL ITS LINE IS FITTED (#4991, Dan's decisions of 2026-12-14). A row on warn only
# whose every reading counts turns nothing red until nine runs carry a reading of it: with fewer
# than nine it is "watched" and judge exits 0, and with nine it is "ended", which fails like red, so
# it cannot stay warn only for good. A row whose line waits on a mark its shares carry is "warn"
# past its line until nine carry the mark. No row in the table is on warn only now, so both are
# checked on a row put on warn only for the check. Every other row is judged exactly as before.
# The shares below are made up around each row's line, read from the rule.
# warn_tsv <name> <case> <mark> <share>...: as judge_tsv, each line ending in <mark> when it is not "-".
warn_tsv(){ local f="$WORK/$1.tsv" c="$2" m="$3" n=0 s; shift 3; : > "$f"; for s in "$@"; do n=$((n + 1)); if [ "$m" = - ]; then printf 'r%s\t%s\t%s\twithin\n' "$n" "$c" "$s"; else printf 'r%s\t%s\t%s\twithin\t%s\n' "$n" "$c" "$s" "$m"; fi >> "$f"; done; }
# warn_run <mode> <file>: gate-cost-rows.py <mode> <file> with folder-row put on warn only, every
# reading of it counting.
warn_run(){ python3 -B - "$TOOL" "$@" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate_cost_rows", sys.argv[1])
rows = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rows)
rows.WARN_ONLY["folder-row"] = (None, "a reading of it")
sys.exit(rows.main(sys.argv[2:]))
PY
}
warn_tsv folder-few folder-row - 0.500 0.500 0.500
out="$(warn_run judge "$WORK/folder-few.tsv" 2>&1)"; rc=$?
check "#4991 a warn only row with too few readings to judge is watched, never unmeasured, so it holds no answer back" "$([ "$rc" = 0 ] && [[ "$out" == "watched"$'\t'"folder-row"$'\t'*"only 3 runs had a reading"* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv folder-eight folder-row - 1.100 1.100 1.100 1.100 1.100 1.100 1.100 1.100
out="$(warn_run judge "$WORK/folder-eight.tsv" 2>&1)"; rc=$?
check "#4991 a warn only row with eight readings past its line, is watched and turns nothing red" "$([ "$rc" = 0 ] && [[ "$out" == "watched"$'\t'"folder-row"$'\t'*"warn only until 9 runs of main carry a reading of it"*"8 of the last 8"* ]] && echo ok || echo "exit $rc: $out")"
{ cat "$WORK/folder-eight.tsv"; for n in 1 2 3 4 5 6 7 8 9; do printf 'r%s\town-suite\t0.850\twithin\n' "$n"; done; } > "$WORK/warn-beside.tsv"
out="$(warn_run judge "$WORK/warn-beside.tsv" 2>&1)"; rc=$?
check "#4991 another row past its line beside it is red as before" "$([ "$rc" = 1 ] && [[ "$out" == *"red"$'\t'"own-suite"$'\t'*"past its line of 0.800"* ]] && [[ "$out" == *"watched"$'\t'"folder-row"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv folder-nine folder-row - 0.790 0.790 0.790 0.790 0.790 0.790 0.790 0.790 0.790
out="$(warn_run judge "$WORK/folder-nine.tsv" 2>&1)"; rc=$?
check "#4991 and with nine it is ended, a verdict of its own that fails like red however far under its line, and names a fit that nine runs can give" "$([ "$rc" = 1 ] && [[ "$out" == "ended"$'\t'"folder-row"$'\t'*"warn only has ended"*"fit its line from those 9 runs: the middle one of them plus 3.29 times 1.25 of one run's standard deviation over 3"*"WARN_ONLY"*"Dan"* ]] && [[ "$out" != *"windows of nine that share no run"* ]] && echo ok || echo "exit $rc: $out")"
out="$(warn_run room "$WORK/folder-nine.tsv" 2>&1)"; rc=$?
check "#4991 room names no row on warn only, even one with nine readings under 5 percent from its line" "$([ "$rc" = 0 ] && [ -z "$out" ] && echo ok || echo "exit $rc: $out")"
printf 'r1\tone-lesson\t0.500\twithin\tsomething\n' > "$WORK/warn-odd-mark.tsv"
out="$(python3 -B "$TOOL" judge "$WORK/warn-odd-mark.tsv" 2>&1)"; rc=$?
check "#4991 a share marked with anything but the yardstick is a line judge cannot read" "$([ "$rc" = 2 ] && [[ "$out" == *"not run, case, share"* ]] && echo ok || echo "exit $rc: $out")"
# A row put on warn only for the check, its line waiting on the yardstick mark: past its line it is
# warn while eight of nine carry the mark, under it watched with its reading printed, and ended once
# all nine carry it.
out="$(python3 -B - "$TOOL" <<'PY' 2>&1
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate_cost_rows", sys.argv[1])
rows = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rows)
rows.WARN_ONLY["marked-row"] = (rows.YARDSTICK, "a yardstick timed beside the judgement")
def runs(share, marked):
    return [("r%d" % n, {"marked-row": (share, "within") + ((rows.YARDSTICK,) if n <= marked else ())}) for n in range(1, 10)]
for share, marked in (("1.100", 8), ("0.500", 0), ("0.500", 9)):
    kind, case, words, brief = rows.judge_runs(runs(share, marked))[0]
    print("%s %d: %s" % (kind, marked, words))
PY
)"
check "#4991 a row whose line waits on a mark, past its line with eight of nine runs carrying it, is warn" "$([[ "$out" == "warn 8: marked-row is on warn only until 9 runs of main carry a yardstick timed beside the judgement, and 8 of the last 9"*"took 1.100 of its limit, past its line of 0.800"* ]] && echo ok || echo "$out")"
check "#4991 under its line with none carrying it, it is watched, its reading still printed" "$([[ "$out" == *$'\n'"watched 0: "*"0 of the last 9"*"took 0.500 of its limit"* ]] && echo ok || echo "$out")"
check "#4991 and once all nine carry it, it is ended" "$([[ "$out" == *$'\n'"ended 9: marked-row: its warn only has ended"* ]] && echo ok || echo "$out")"
out="$(python3 -B - "$TOOL" <<'PY' 2>&1
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate_cost_rows", sys.argv[1])
rows = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rows)
print("ok" if getattr(rows, "WARN_ONLY", None) == {} else "warn only holds %s" % sorted(getattr(rows, "WARN_ONLY", {})))
PY
)"
check "#4991 no row is on warn only once own-suite-folder's line is fitted, so every row is judged by its line" "$out"

# OWN-SUITE-FOLDER'S LINE (#4991): fitted from the nine runs of main that carried a reading of it,
# as the ended verdict named: their middle plus 3.29 times 1.25 of one run's standard deviation
# over 3. It is judged as every row held within its limit is.
check "#4991 own-suite-folder's line is 1.328" "$([ "$(line_of own-suite-folder within)" = 1.328 ] && echo ok || echo "it said $(line_of own-suite-folder within)")"
warn_tsv folder-main own-suite-folder - 1.203 0.939 0.709 1.327 1.148 1.108 1.080 0.955 0.948
out="$(python3 -B "$TOOL" judge "$WORK/folder-main.tsv" 2>&1)"; rc=$?
check "#4991 the nine runs of main own-suite-folder's line was fitted from are green, their middle 1.080" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"own-suite-folder"$'\t'*"took 1.080 of its limit, at or under its line of 1.328"* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv folder-past own-suite-folder - 0.900 0.900 0.900 0.900 1.329 1.500 1.500 1.500 1.500
out="$(python3 -B "$TOOL" judge "$WORK/folder-past.tsv" 2>&1)"; rc=$?
check "#4991 a middle of nine own-suite-folder shares at 1.329, past its line, is red and judge exits 1" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"own-suite-folder"$'\t'*"took 1.329 of its limit, past its line of 1.328"* ]] && echo ok || echo "exit $rc: $out")"

# THE BUDGET ROW'S LINE (#4991, Dan's choice of 2026-12-14, refitted by its own rule on 2026-12-17
# for #5379 once the case it judges grew): fitted from nine runs of main that carried a yardstick,
# it is judged as every row held within its limit is, red past 0.583 and green at or under it,
# whether or not its shares carry the yardstick's mark.
check "#5379 the budget row's line is 0.583" "$([ "$(line_of budget-test-pr-review within)" = 0.583 ] && echo ok || echo "it said $(line_of budget-test-pr-review within)")"
warn_tsv budget-past budget-test-pr-review yardstick 0.300 0.300 0.300 0.300 0.584 0.900 0.900 0.900 0.900
out="$(python3 -B "$TOOL" judge "$WORK/budget-past.tsv" 2>&1)"; rc=$?
check "#4991 a middle of nine budget shares at 0.584, past its line, is red and judge exits 1" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"budget-test-pr-review"$'\t'*"took 0.584 of its limit, past its line of 0.583"* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv budget-at budget-test-pr-review yardstick 0.300 0.300 0.300 0.300 0.583 0.900 0.900 0.900 0.900
out="$(python3 -B "$TOOL" judge "$WORK/budget-at.tsv" 2>&1)"; rc=$?
check "#4991 a middle of 0.583, at its line, is green and judge exits 0" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"budget-test-pr-review"$'\t'*"took 0.583 of its limit, at or under its line of 0.583"* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv budget-main budget-test-pr-review yardstick 0.509 0.566 0.508 0.540 0.593 0.547 0.547 0.549 0.542
out="$(python3 -B "$TOOL" judge "$WORK/budget-main.tsv" 2>&1)"; rc=$?
check "#5379 the nine runs of main its line was refitted from are green, their middle 0.547" "$([ "$rc" = 0 ] && [[ "$out" == "green"$'\t'"budget-test-pr-review"$'\t'*"took 0.547 of its limit, at or under its line of 0.583"* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv budget-old budget-test-pr-review - 0.900 0.900 0.900 0.900 0.900 0.900 0.900 0.900 0.900
out="$(python3 -B "$TOOL" judge "$WORK/budget-old.tsv" 2>&1)"; rc=$?
check "#4991 shares without the yardstick's mark are judged too: past its line they are red, never warn" "$([ "$rc" = 1 ] && [[ "$out" == "red"$'\t'"budget-test-pr-review"$'\t'* ]] && echo ok || echo "exit $rc: $out")"
warn_tsv budget-near budget-test-pr-review yardstick 0.560 0.560 0.560 0.560 0.560 0.560 0.560 0.560 0.560
out="$(python3 -B "$TOOL" room "$WORK/budget-near.tsv" 2>&1)"; rc=$?
check "#4991 room names the budget row once its middle leaves under 5 percent of its line" "$([ "$rc" = 0 ] && [[ "$out" == "budget-test-pr-review has 3.9 percent of room under its line of 0.583"* ]] && echo ok || echo "exit $rc: $out")"

# SHORT OF ROOM (#4970): room names each judged row whose middle leaves under 5 percent of room
# against its line, one line each, by the same middle and the same line as judge. It is a report:
# it exits 0 with rows named and with none, and says nothing when every row has room. The shares
# below are made up around each row's line, which is read from the rule.
room_of(){ python3 -B "$TOOL" room "$WORK/$1.tsv" 2>&1; }
out="$(room_of middle)"; rc=$?
check "#4970 room says nothing of a row in the middle of its limit, and exits 0" "$([ "$rc" = 0 ] && [ -z "$out" ] && echo ok || echo "exit $rc: $out")"
judge_tsv room-tight own-suite within 0.761 0.761 0.761 0.761 0.761 0.700 0.700 0.700 0.700
out="$(room_of room-tight)"; rc=$?
check "#4970 a row whose middle of 0.761 leaves 4.875 percent of room under its line of 0.800 is named with it cut down to 4.8 (#5075), and the exit is still 0" "$([ "$rc" = 0 ] && [ "$out" = "own-suite has 4.8 percent of room under its line of 0.800: the middle one of the last 9 runs with a reading took 0.761 of its limit" ] && echo ok || echo "exit $rc: $out")"
judge_tsv room-at own-suite within 0.760 0.760 0.760 0.760 0.760 0.700 0.700 0.700 0.700
out="$(room_of room-at)"; rc=$?
check "#4970 at 0.760, 5 percent of room exactly, it is not named: the warning is for under 5 percent" "$([ "$rc" = 0 ] && [ -z "$out" ] && echo ok || echo "exit $rc: $out")"
live_tight="$(python3 -c 'import sys; print("%.3f" % (float(sys.argv[1]) - 0.030))' "$live_line" 2>&1)"
judge_tsv room-live suite-live within "$live_tight" "$live_tight" "$live_tight" "$live_tight" "$live_tight" "$live_tight" "$live_tight" "$live_tight" "$live_tight"
out="$(room_of room-live)"; rc=$?
check "#4970 a row with a line of its own is read against that line: suite-live at $live_tight, 0.030 under $live_line" "$([ "$rc" = 0 ] && [[ "$out" == "suite-live has "*" percent of room under its line of $live_line: "*"took $live_tight of its limit" ]] && echo ok || echo "exit $rc: $out")"
out="$(room_of creep-on)"; rc=$?
check "#4970 a row past its line is named as past it, by how much" "$([ "$rc" = 0 ] && [ "$out" = "own-suite is 1.2 percent past its line of 0.800: the middle one of the last 9 runs with a reading took 0.810 of its limit" ] && echo ok || echo "exit $rc: $out")"
judge_tsv room-ctrl slow-reader past 1.250 1.250 1.250 1.250 1.250 1.900 1.900 1.900 1.900
out="$(room_of room-ctrl)"; rc=$?
check "#4970 a control's room is how far past its limit it still reads: 1.250 is 4.17 percent over its line of 1.200, printed cut down to 4.1 (#5075)" "$([ "$rc" = 0 ] && [ "$out" = "slow-reader, a control held to read past its limit, has 4.1 percent of room over its line of 1.200: the middle one of the last 9 runs with a reading took 1.250 of its limit" ] && echo ok || echo "exit $rc: $out")"
out="$(room_of ctrl-close)"; rc=$?
check "#4970 a control under its line is named as under it" "$([ "$rc" = 0 ] && [[ "$out" == "slow-reader, a control held to read past its limit, is 4.2 percent under its line of 1.200: "*"took 1.150 of its limit" ]] && echo ok || echo "exit $rc: $out")"
out="$(room_of ctrl-far)"; rc=$?
check "#4970 a control well past its limit has room and is not named" "$([ "$rc" = 0 ] && [ -z "$out" ] && echo ok || echo "exit $rc: $out")"
out="$(room_of eight)"; rc=$?
check "#4970 a row with too few readings to judge has no middle, so room says nothing of it: judge names it unmeasured" "$([ "$rc" = 0 ] && [ -z "$out" ] && echo ok || echo "exit $rc: $out")"
{ cat "$WORK/room-tight.tsv"; for n in 1 2 3 4 5 6 7 8 9; do printf 'r%s\tone-lesson\t0.500\twithin\n' "$n"; done; } > "$WORK/room-two.tsv"
out="$(room_of room-two)"; rc=$?
check "#4970 of two rows only the one short of room is named" "$([ "$rc" = 0 ] && [ "$(grep -c . <<< "$out")" = 1 ] && [[ "$out" == "own-suite has 4.8 percent"* ]] && echo ok || echo "exit $rc: $out")"
out="$(python3 -B "$TOOL" room "$WORK/no-such-file.tsv" 2>&1)"; rc=$?
check "#4970 shares that cannot be read are an error of its own, never a silence that reads as room: the room mode names the file, where a tool without the mode would only print its usage (#5075)" "$([ "$rc" = 2 ] && [[ "$out" == "$WORK/no-such-file.tsv could not be read: "* ]] && [[ "$out" != *"usage:"* ]] && echo ok || echo "exit $rc: $out")"
# A row named under 5 percent of room never prints 5.0 (#5075): the room is cut down to one decimal,
# never rounded up. Every line from 0.600 to 1.199 for a row held within its limit, and from 1.000
# to 1.599 for a control, is read with every middle that leaves it under 6 percent of room, by the
# room mode itself with the lines set for the read, so no line of the rule is leaned on.
edge="$(python3 -B - "$TOOL" "$WORK/edge.tsv" <<'PY' 2>&1
import contextlib, importlib.util, io, re, sys
spec = importlib.util.spec_from_file_location("gate_cost_rows", sys.argv[1])
rows = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rows)
path, said, problems, edges = sys.argv[2], {}, [], 0
SAID = re.compile(r"^(\S+?)(?:, a control held to read past its limit,)? (has|is) ([0-9]+\.[0-9]) percent (?:of room )?(\S+) its line of ([0-9.]+): ")


def read(cases, held):
    with open(path, "w") as f:
        for n in range(1, 10):
            for case, mid_k in cases:
                f.write("r%d\t%s\t%.3f\t%s\n" % (n, case, mid_k / 1000, held))
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        rc = rows.room(path)
    if rc != 0:
        problems.append("room exited %r" % rc)
    return out.getvalue().splitlines()


def judge(lines, wanted):
    global edges
    got = {}
    for text in lines:
        m = SAID.match(text)
        if not m:
            problems.append("a sentence room should not say: %s" % text)
            continue
        got[m.group(1)] = (m.group(3), text)
    for case, (lim_k, left) in wanted.items():
        named = left * 100 < 5 * lim_k
        if named != (case in got):
            problems.append("%s, %d thousandths of room on a line of %d: named %s, should be %s" % (case, left, lim_k, case in got, named))
            continue
        if not named:
            continue
        cut = "%d.%d" % divmod(1000 * left // lim_k, 10)
        if got[case][0] != cut or float(got[case][0]) >= 5:
            problems.append("%s printed %s percent of room where its room cut down is %s: %s" % (case, got[case][0], cut, got[case][1]))
        if 100 * left / lim_k >= 4.95:
            edges += 1
        said[case] = got[case][1]


wanted, cases = {}, []
for lim_k in range(600, 1200):
    for left in range(0, lim_k * 6 // 100 + 1):
        case = "w%d-%d" % (lim_k, left)
        rows.ROW_LINES[case] = lim_k / 1000
        wanted[case] = (lim_k, left)
        cases.append((case, lim_k - left))
judge(read(cases, "within"), wanted)
for lim_k in range(1000, 1600):
    rows.LINE["past"] = lim_k / 1000
    wanted, cases = {}, []
    for left in range(0, lim_k * 6 // 100 + 1):
        case = "c%d-%d" % (lim_k, left)
        wanted[case] = (lim_k, left)
        cases.append((case, lim_k + left))
    judge(read(cases, "past"), wanted)
print(said.get("w826-41", "w826-41 not named"))
print("rows at the edge, with 4.95 percent of room or more and under 5: %d" % edges)
print("problems: %d" % len(problems))
for p in problems[:5]:
    print(p)
PY
)"
check "#5075 a row with 4.96 percent of room, 0.785 on a line of 0.826 as one-lesson read on main, is named with 4.9 percent, never 5.0" "$([[ "$edge" == "w826-41 has 4.9 percent of room under its line of 0.826: the middle one of the last 9 runs with a reading took 0.785 of its limit"$'\n'* ]] && echo ok || echo "${edge:0:600}")"
check "#5075 and on every line read, every row named under 5 percent prints its room cut down, under 5.0, the edge itself among them" "$([[ "$edge" == *$'\n'"problems: 0" ]] && [[ "$edge" =~ "the edge, with 4.95 percent of room or more and under 5: "[1-9] ]] && echo ok || echo "${edge:0:600}")"
printf 'r1\town-suite\tnot-a-share\twithin\n' > "$WORK/room-bad.tsv"
out="$(room_of room-bad)"; rc=$?
check "#4970 and so is a line that is no share" "$([ "$rc" = 2 ] && [[ "$out" == *"a line that is not run, case, share and which way it is held"* ]] && echo ok || echo "exit $rc: $out")"

# margins (#4619): the same rule over saved logs, one file per run, newest first, for a person
# reading CI's logs by hand. It reads the rows each log holds and judges them as the walk does.
for n in 1 2 3 4 5 6 7 8 9; do cp "$WORK/run.txt" "$WORK/m$n.txt"; done
out="$(python3 -B "$TOOL" margins "$WORK"/m1.txt "$WORK"/m2.txt "$WORK"/m3.txt "$WORK"/m4.txt "$WORK"/m5.txt "$WORK"/m6.txt "$WORK"/m7.txt "$WORK"/m8.txt "$WORK"/m9.txt 2>&1)"; rc=$?
check "#4619 margins exits 1 when a row's middle passes its line: one-lesson at 0.872 of its limit, a margin under 20 percent" "$([ "$rc" = 1 ] && [[ "$out" == *"red"$'\t'"one-lesson"$'\t'*"0.872"* ]] && echo ok || echo "exit $rc: $out")"
has "#4619 and judges every other row of the same runs by the same rule" "$(printf 'green\tsuite-cold\t')" "$out"
has "#4991 the budget row among them is judged as every row is: red at 0.610, past its line of 0.583" "$(printf 'red\tbudget-test-pr-review\t')" "$out"
has "#4619 a control among them is judged past its limit" "$(printf 'green\tslow-reader\t')" "$out"
out="$(python3 -B "$TOOL" margins "$WORK/m1.txt" "$WORK/bare.log" 2>&1)"; rc=$?
check "#4619 margins names a log holding no cost line, and is not green" "$([ "$rc" = 1 ] && [[ "$out" == *"bare.log holds no drafts gate cost line"* ]] && echo ok || echo "exit $rc: $out")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
