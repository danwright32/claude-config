#!/usr/bin/env bash
# tools/ci-suite-growth.py names, on a CI run, any suite whose time grew by more than half against
# its own recent median (claude-config#4934). Each part collects its suites' seconds from the
# runner's results folder; the suite job judges them against a history of earlier readings kept in
# the timings store, and adds this run's readings to it.
#
# Driven against fixtures of the results folder, the parts' artifacts and the store: a cold store,
# a suite under the minimum sample count, a suite that doubled, growth under half, growth under the
# seconds floor, a reading no slower than one already in the window, a part whose every suite ran
# slow, the sync suite's sections, a run where nothing grew, and unreadable input. It reports; it
# never fails a run.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/ci-suite-growth.py"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [${3:0:1500}]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [${3:0:1500}]" ;; *) check "$1" ok ;; esac; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [${3:0:1500}]"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/ci-suite-growth.XXXXXXXX")" || T=""
case "${T%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-suite-growth: refusing to run: the throwaway directory came back as '$T'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$T"' EXIT

grow(){ python3 -I "$TOOL" "$@"; }
key(){ printf '%s' "$1" | sed 's/%/%25/g; s#/#%2F#g'; }
# hist <suite> <readings, newest first>: what earlier runs left in the store for that suite.
hist(){ mkdir -p "$STORE/suite-history"; printf '%s\n' "$2" > "$STORE/suite-history/$(key "$1")"; }
histof(){ cat "$STORE/suite-history/$(key "$1")" 2>/dev/null; }
# reading <part> <suite> <seconds>: one line of a part's suite-seconds.tsv.
reading(){ mkdir -p "$PARTS/part-timings-$1"; printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$PARTS/part-timings-$1/suite-seconds.tsv"; }
fresh(){ rm -rf "$T/run"; STORE="$T/run/store"; PARTS="$T/run/parts"; SUMMARY="$T/run/summary.md"; mkdir -p "$STORE" "$PARTS"; }
judge(){ out="$(grow judge --parts "$PARTS" --store "$STORE" --summary "$SUMMARY" 2>"$T/run/err")"; code=$?; err="$(cat "$T/run/err")"; }

# ==== collect: each passing suite's seconds from the runner's results folder ====
R="$T/results"; mkdir -p "$R"
# The runner names a result by the suite's path inside payload/, or by its whole path outside it.
printf '12' > "$R/hooks%2Ftest-a.sh.sec"; printf '0' > "$R/hooks%2Ftest-a.sh.rc"
printf '30' > "$R/%2Fwork%2Frepo%2Ftests%2Ftest-b.sh.sec"; printf '0' > "$R/%2Fwork%2Frepo%2Ftests%2Ftest-b.sh.rc"
printf '9' > "$R/hooks%2Ftest-red.sh.sec"; printf '1' > "$R/hooks%2Ftest-red.sh.rc"
printf '7' > "$R/hooks%2Ftest-killed.sh.sec"
printf 'x' > "$R/hooks%2Ftest-word.sh.sec"; printf '0' > "$R/hooks%2Ftest-word.sh.rc"
printf '5' > "$R/%2Felsewhere%2Ftest-c.sh.sec"; printf '0' > "$R/%2Felsewhere%2Ftest-c.sh.rc"
printf '4' > "$R/hooks%2Ftest-100%25.sh.sec"; printf '0' > "$R/hooks%2Ftest-100%25.sh.rc"
out="$(grow collect --results "$R" --root /work/repo --part 3 2>"$T/collect.err")"; code=$?
same "#4934 collect exits 0" 0 "$code"
has "#4934 a suite inside payload is named by its path in the repository" "$(printf '3\tpayload/hooks/test-a.sh\t12')" "$out"
has "#4934 a suite outside payload is named by its path under the root" "$(printf '3\ttests/test-b.sh\t30')" "$out"
has "#4934 a name's percent sign is read back" "$(printf '3\tpayload/hooks/test-100%%.sh\t4')" "$out"
lacks "#4934 a suite that failed is not a reading" "test-red.sh" "$out"
lacks "#4934 a suite with no exit status was killed and is not a reading" "test-killed.sh" "$out"
lacks "#4934 seconds that are not a number are not a reading" "test-word.sh" "$out"
lacks "#4934 a suite outside the root has no stable name and is not a reading" "test-c.sh" "$out"
same "#4934 collect gives one line per reading" 3 "$(printf '%s\n' "$out" | grep -c .)"
out="$(grow collect --results "$T/nowhere" --root /work/repo --part 3 2>&1)"; code=$?
same "#4934 a results folder that is not there is said, exit 2" 2 "$code"
has "#4934 naming the folder" "$T/nowhere" "$out"

# ==== cold: nothing earlier to judge against ====
fresh
reading 1 tests/test-a.sh 40
judge
same "#4934 a cold store exits 0" 0 "$code"
lacks "#4934 a cold store names nothing" "::warning" "$out"
has "#4934 and says how many suites it could not judge, and why" "1 of 1 suite(s) had fewer than 5 earlier readings" "$out"
has "#4934 and how many parts handed back seconds, so a missing part shows" "from 1 part(s)" "$out"
same "#4934 this run's reading is kept" "40" "$(histof tests/test-a.sh)"
same "#4934 and nothing goes on the summary" "no" "$([ -s "$SUMMARY" ] && echo yes || echo no)"

# ==== under the minimum sample count: unmeasured, however much it grew ====
fresh
hist tests/test-a.sh "20 20 20 20"
reading 1 tests/test-a.sh 90
judge
lacks "#4934 four earlier readings are too few to judge" "::warning" "$out"
has "#4934 and it is counted as unmeasured" "1 of 1 suite(s) had fewer than 5 earlier readings" "$out"
same "#4934 the reading goes first, newest first" "90 20 20 20 20" "$(histof tests/test-a.sh)"

# ==== doubled: named, with its median and how many runs that came from ====
fresh
hist tests/test-a.sh "20 21 19 20 22 20"
reading 1 tests/test-a.sh 45
reading 1 tests/test-quiet.sh 10
hist tests/test-quiet.sh "10 10 11 9 10"
judge
same "#4934 a run with a slowed suite still exits 0" 0 "$code"
has "#4934 the slowed suite is named in a warning" "::warning title=A suite slowed by more than half::tests/test-a.sh took 45s" "$out"
has "#4934 against its median and the runs it came from" "against a median of 20s over its last 6 runs" "$out"
has "#4934 and by how much" "(+125%)" "$out"
lacks "#4934 a suite that kept its time is not named" "test-quiet.sh took" "$out"
has "#4934 where its time went is said to be unrecorded for a suite that keeps no sections" "Where its time went is not recorded for this suite" "$out"
has "#4934 the summary names it too" "tests/test-a.sh took 45s" "$(cat "$SUMMARY" 2>/dev/null)"
has "#4934 the log says how many were judged" "judged 2 of 2 suite(s)" "$out"
same "#4934 history keeps this run's reading first" "45 20 21 19 20 22 20" "$(histof tests/test-a.sh)"

# ==== the edges of the rule, each in a part of its own so no part has a pace ====
fresh
hist tests/test-half.sh "20 20 20 20 20"; reading 1 tests/test-half.sh 31
hist tests/test-exact.sh "20 20 20 20 20"; reading 2 tests/test-exact.sh 30
hist tests/test-small.sh "12 12 12 12 12"; reading 3 tests/test-small.sh 21
hist tests/test-seen.sh "20 20 46 20 20"; reading 4 tests/test-seen.sh 45
hist tests/test-long.sh "40 40 40 40 40 40 9 9 9 9 9 9 9 9"; reading 5 tests/test-long.sh 45
judge
has "#4934 more than half again, and ten seconds more, is named" "tests/test-half.sh took 31s" "$out"
lacks "#4934 exactly half again is not more than half" "test-exact.sh took" "$out"
lacks "#4934 under ten seconds more is not, however large the share" "test-small.sh took" "$out"
lacks "#4934 a time already reached in the window is not new, so not named" "test-seen.sh took" "$out"
lacks "#4934 only the last ten readings make the median" "test-long.sh took" "$out"
same "#4934 history keeps ten readings" "45 40 40 40 40 40 40 9 9 9" "$(histof tests/test-long.sh)"

# ==== a part whose every suite ran slow is a slow runner, said once for the part ====
fresh
for s in a b c d e f; do hist "tests/test-$s.sh" "20 20 20 20 20"; reading 2 "tests/test-$s.sh" 34; done
hist tests/test-g.sh "20 20 20 20 20"; reading 2 tests/test-g.sh 70
hist tests/test-h.sh "20 20 20 20 20"; reading 1 tests/test-h.sh 34
judge
lacks "#4934 suites that slowed with their whole part are not each named" "test-a.sh took" "$out"
has "#4934 the part is named once, with its factor" "::warning title=A part ran its suites slow::part 2 ran its suites at 1.7 times their medians" "$out"
has "#4934 a suite slow even for its part is still named" "tests/test-g.sh took 70s" "$out"
has "#4934 and its median is said as the part's pace made it" "against a median of 20s over its last 5 runs, 34s at part 2's pace" "$out"
has "#4934 another part is judged on its own" "tests/test-h.sh took 34s" "$out"

# ==== where the sync suite's time went: its sections, from the records this run wrote ====
fresh
hist tests/test-claude-sync-part2.sh "100 100 100 100 100"; reading 2 tests/test-claude-sync-part2.sh 180
mkdir -p "$STORE/section-timings" "$T/tar/section-timings"
printf '50 10 10 10 10\n' > "$STORE/section-timings/== #7: slow section =="
printf '14 10 10 10 10\n' > "$STORE/section-timings/== #8: a little slower =="
printf '30 30 30 30 30\n' > "$STORE/section-timings/== #9: same as ever =="
printf '90 10 10 10 10\n' > "$STORE/section-timings/== #10: not run this run =="
cp "$STORE/section-timings/== #7: slow section ==" "$STORE/section-timings/== #8: a little slower ==" "$STORE/section-timings/== #9: same as ever ==" "$T/tar/section-timings/"
tar -C "$T/tar" -cf "$PARTS/part-timings-2/measured.tar" .
judge
has "#4934 the sync suite names the section its time went to" "== #7: slow section == took 50s against 10s" "$out"
has "#4934 and the next" "== #8: a little slower == took 14s against 10s" "$out"
lacks "#4934 a section that kept its time is not named" "#9: same as ever" "$out"
lacks "#4934 a section this run did not write is not this run's" "#10: not run this run" "$out"

# ==== nothing grew: silent ====
fresh
hist tests/test-a.sh "20 20 20 20 20"; reading 1 tests/test-a.sh 21
judge
lacks "#4934 nothing grew, so no warning" "::warning" "$out"
same "#4934 and no summary" "no" "$([ -s "$SUMMARY" ] && echo yes || echo no)"
same "#4934 and exit 0" 0 "$code"

# ==== what it cannot read ====
fresh
judge
same "#4934 parts with no readings at all are said, exit 2" 2 "$code"
has "#4934 saying none were handed back" "no suite-seconds.tsv" "$err"
fresh
reading 1 tests/test-a.sh 20
printf 'garbage line\n' >> "$PARTS/part-timings-1/suite-seconds.tsv"
hist tests/test-a.sh "20 20 20 20 20"
judge
same "#4934 a line it cannot read does not stop the rest" 0 "$code"
has "#4934 and is said" "1 line(s) of the parts' readings could not be read" "$out"
fresh
hist tests/test-a.sh "20 x 20 20 20 20"; reading 1 tests/test-a.sh 50
judge
has "#4934 a history word that is not a number is dropped, not guessed" "against a median of 20s over its last 5 runs" "$out"
fresh
reading 1 tests/test-a.sh 20
printf 'not a folder\n' > "$STORE/suite-history"
judge
same "#4934 a history that cannot be written is said, and still exits 0" 0 "$code"
has "#4934 naming what was not kept" "could not keep" "$out$err"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
