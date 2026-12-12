#!/usr/bin/env bash
# Tests for tools/shifted-clock.sh, which runs every suite with the clock moved (claude-config#4987):
# the judge of what the preload shifted, the refusals, and the run itself with stand ins for the
# readings and for run-all-tests.sh, so each verdict and each line of the summary is seen here.
# Whether libfaketime really shifts each clock is measured where it runs, by the probe that opens
# each part's run step, before any suite; a Mac cannot preload it into its system shell.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/shifted-clock.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/shifted-clock.XXXXXXXX")" || WORK=""
case "${WORK%/}" in ''|/) echo "FAIL: no throwaway folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1 ;; esac
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; [ -z "${2:-}" ] || echo "  ${2:0:3000}"; }
has(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1" "expected to contain [$2], got: $3"; fi; }
lacks(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1" "expected NOT to contain [$2], got: $3"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then ok; else bad "$1" "exit $3, expected $2: $4"; fi; }

# ---- the judge: each reading is `<class> <name> <value> <expected>` ----
judge(){ out="$(printf '%s\n' "$1" | bash "$TOOL" judge 2>&1)"; rc=$?; }
GOOD='core date 1828574212 1828574212
core python 1828574213 1828574212
core node 1828574212 1828574212
gap node-file-time 1797038212 1828574212'
judge "$GOOD"
exits "every clock the suites read moved by the shift passes" 0 "$rc" "$out"
has "... saying each one moved" "shifted: date" "$out"
has "... and naming a known gap as measured, not as a failure" "not shifted, a known gap: node-file-time" "$out"
judge "$(printf '%s\n' "$GOOD" | sed 's/^core python 1828574213/core python 1797038212/')"
exits "a clock left on the real time fails the probe" 1 "$rc" "$out"
has "... naming it, what it read and what the shift should have read" "NOT SHIFTED: python read 1797038212, the shift puts it at 1828574212" "$out"
judge "$(printf '%s\n' "$GOOD" | sed 's/^core node 1828574212/core node 1828574612/')"
exits "a clock off by more than two minutes is not shifted" 1 "$rc" "$out"
judge ''
exits "no readings at all measured nothing, so it fails" 1 "$rc" "$out"
has "... saying so" "no clock was read" "$out"
judge 'core date notanumber 1828574212'
exits "a reading that is not a number fails" 1 "$rc" "$out"
judge 'gap node-file-time 1797038212 1828574212'
exits "readings of known gaps alone measured no clock the probe stands on" 1 "$rc" "$out"

# ---- the run's refusals ----
: > "$WORK/fake.so"
run(){ out="$(env "$@" bash "$TOOL" run 2>&1)"; rc=$?; }
run CLOCK_SHIFT= CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/fake.so"
exits "a run with no shift named is refused" 2 "$rc" "$out"
run CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=a-year FAKETIME_LIB="$WORK/fake.so"
exits "a shift in seconds that is not a whole number is refused" 2 "$rc" "$out"
run CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/missing.so"
exits "a preload library that is not there is refused" 2 "$rc" "$out"
has "... naming it" "$WORK/missing.so" "$out"

# ---- the run, with stand ins ----
# A repository of three suites: one fails on any clock, one fails only when the clock is moved, and
# one passes on both. The stand in runner reports the first two failed, as run-all-tests.sh does.
R="$WORK/repo"; mkdir -p "$R/a" "$R/b"
printf '#!/usr/bin/env bash\necho "FAIL: broken on any clock"\nexit 1\n' > "$R/a/test-always.sh"
printf '#!/usr/bin/env bash\nif [ -n "${FAKETIME:-}" ] || [ -n "${LD_PRELOAD:-}" ]; then echo "FAIL: tied to the date"; exit 1; fi\nexit 0\n' > "$R/b/test-dated.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/b/test-fine.sh"
git -C "$R" init -q && git -C "$R" add -A
READER="$WORK/reader.sh"
printf '#!/usr/bin/env bash\nprintf "core date %%s %%s\\n" 1828574212 1828574212\n' > "$READER"
BADREADER="$WORK/badreader.sh"
printf '#!/usr/bin/env bash\nprintf "core date %%s %%s\\n" 1797038212 1828574212\n' > "$BADREADER"
RUNNER="$WORK/runner.sh"
printf '#!/usr/bin/env bash\necho "shift seen by the runner: [$FAKETIME] [$LD_PRELOAD] started [${HOOK_TESTS_JOB_STARTED:-}]"\necho "2 of 3 SUITES FAILED: test-always.sh test-dated.sh"\nexit 1\n' > "$RUNNER"
GREEN="$WORK/green.sh"
printf '#!/usr/bin/env bash\necho "ALL 3 SUITES PASSED"\n: > "%s/green-ran"\nexit 0\n' "$WORK" > "$GREEN"
CRASH="$WORK/crash.sh"
printf '#!/usr/bin/env bash\necho "killed"\nexit 137\n' > "$CRASH"
base=(CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/fake.so" SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_READER="$READER" GITHUB_STEP_SUMMARY="$WORK/summary")

: > "$WORK/summary"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$RUNNER" HOOK_TESTS_JOB_STARTED=1000
exits "a run where suites fail at the shifted clock fails" 1 "$rc" "$out"
has "... the runner ran with the shift" "shift seen by the runner: [+365d] [$WORK/fake.so]" "$out"
has "... and the job's start moved by it, so its deadline is read on the clock it runs on" "started [31537000]" "$out"
summary="$(cat "$WORK/summary")"
has "... the summary names a suite that passes at the real clock as tied to the date" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date" "$summary"
has "... and one that fails at the real clock too as not a clock finding" "test-always.sh (a/test-always.sh): fails at the real clock too, so this run says nothing about its clock" "$summary"
has "... and says which shift it ran" "a year ahead (FAKETIME=+365d)" "$summary"
lacks "... and never names a suite that passed" "test-fine.sh" "$summary"

: > "$WORK/summary"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$GREEN"
exits "a run where every suite passes at the shifted clock passes" 0 "$rc" "$out"
has "... and says so" "Every suite passed with the clock a year ahead" "$(cat "$WORK/summary")"

printf '#!/usr/bin/env bash\nprintf "core date %%s %%s\\n" 1796951833 1796951833\n' > "$WORK/behind-reader.sh"
run "${base[@]}" CLOCK_SHIFT=-1d CLOCK_SHIFT_SECONDS=-86400 SHIFTED_CLOCK_RUNNER="$GREEN" SHIFTED_CLOCK_READER="$WORK/behind-reader.sh"
exits "a shift behind is run the same way" 0 "$rc" "$out"
has "... and named as a day behind" "a day behind (FAKETIME=-1d)" "$(cat "$WORK/summary")"

rm -f "$WORK/green-ran"
run "${base[@]}" SHIFTED_CLOCK_READER="$BADREADER" SHIFTED_CLOCK_RUNNER="$GREEN"
exits "a probe that finds a clock not shifted fails the run" 1 "$rc" "$out"
[ ! -e "$WORK/green-ran" ] && ok || bad "... before any suite runs, since a pass there would measure nothing"
has "... saying why" "the shift did not reach every clock the suites read" "$out"

run "${base[@]}" SHIFTED_CLOCK_RUNNER="$CRASH"
exits "a runner that fails naming no suite fails the run" 1 "$rc" "$out"
has "... and says it could not name them" "exited 137 and named no failed suite" "$out"

# ---- a suite stopped at its time limit, and the cost ceiling, told apart from a failure ----
# The stand in keeps each suite's output where run-all-tests.sh does (HOOK_TESTS_RESULTS), under the
# name it gives a suite: its path with every / written as %2F.
printf '#!/usr/bin/env bash\nif [ -n "${SUITE_WALL_TIMEOUT:-}" ] || [ -n "${LD_PRELOAD:-}" ]; then exit 1; fi\nexit 0\n' > "$R/b/test-walls.sh"
printf '#!/usr/bin/env bash\n: > "%s/slow-rerun"\nexit 0\n' "$WORK" > "$R/b/test-slow.sh"
git -C "$R" add -A
STOPPED="$WORK/stopped.sh"
cat > "$STOPPED" <<'EOF'
#!/usr/bin/env bash
[ -n "${HOOK_TESTS_RESULTS:-}" ] || { echo "no results folder handed to the runner"; exit 3; }
mkdir -p "$HOOK_TESTS_RESULTS"
printf 'FAIL: test-slow.sh ran past its own wall clock of 2400s and was stopped (SUITE_WALL_TIMEOUT).\n' > "$HOOK_TESTS_RESULTS/b%2Ftest-slow.sh.out"
printf 'FAIL: tied to the date\n' > "$HOOK_TESTS_RESULTS/b%2Ftest-dated.sh.out"
echo "SUITES TOO SLOW FOR THE WALL LIMIT: each took more than 1200s, half the 2400s at which every suite is stopped, so a slower runner would stop it with no check failing first (claude-config#3575):"
echo "  b/test-fine.sh took 1300s, over the 1200s ceiling"
echo "  Split each into suites that share one harness, as claude-config#3581 and #3588 did, until every piece is well under 1200s."
echo "4 of 4 SUITES FAILED: test-slow.sh test-dated.sh test-walls.sh suite-cost-ceiling"
exit 1
EOF
: > "$WORK/summary"; rm -f "$WORK/slow-rerun"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$STOPPED" SUITE_WALL_TIMEOUT=2400
exits "a run with a suite stopped at its time limit fails" 1 "$rc" "$out"
summary="$(cat "$WORK/summary")"
has "... naming it as stopped at its time limit, not as failed" "test-slow.sh (b/test-slow.sh): stopped at its time limit with the clock a year ahead, so it timed out rather than failed" "$summary"
[ ! -e "$WORK/slow-rerun" ] && ok || bad "... and never running it again at the real clock, where passing would say nothing about a time limit"
has "... while a suite that failed is still judged at the real clock" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date" "$summary"
has "... the cost ceiling named as the suites over it, never as a missing file" "the cost ceiling: b/test-fine.sh took 1300s, over the 1200s ceiling" "$summary"
lacks "... and never looked for as a file" "suite-cost-ceiling: failed" "$summary"
has "... and the real clock rerun runs with the suite's own limits, not the raised one" "test-walls.sh (b/test-walls.sh): fails with the clock a year ahead and passes at the real clock" "$summary"

# ---- the probe alone, as the pull request job runs it on GitHub's runner each way ----
probe(){ out="$(env "$@" bash "$TOOL" probe 2>&1)"; rc=$?; }
: > "$WORK/summary"
probe "${base[@]}"
exits "a probe where every clock moved passes" 0 "$rc" "$out"
has "... naming each clock it read" "shifted: date read 1828574212" "$out"
has "... and saying which shift it judged, on the job's summary" "a year ahead (FAKETIME=+365d)" "$(cat "$WORK/summary")"
probe "${base[@]}" SHIFTED_CLOCK_READER="$BADREADER"
exits "a probe that finds a clock left on the real time fails" 1 "$rc" "$out"
has "... naming it" "NOT SHIFTED: date read 1797038212" "$out"
probe "${base[@]}" CLOCK_SHIFT=
exits "a probe with no shift named is refused" 2 "$rc" "$out"
probe "${base[@]}" FAKETIME_LIB="$WORK/missing.so"
exits "a probe with no preload library is refused" 2 "$rc" "$out"

# ---- named suites, run at the shift and judged one by one ----
suites(){ out="$(env "${base[@]}" "$@" bash "$TOOL" suites ${SUITES[@]+"${SUITES[@]}"} 2>&1)"; rc=$?; }
printf '#!/usr/bin/env bash\necho "[$FAKETIME] [$LD_PRELOAD]" > "%s/seen"\nexit 0\n' "$WORK" > "$R/b/test-sees.sh"
printf '#!/usr/bin/env bash\nif [ -n "${LD_PRELOAD:-}" ]; then echo "FAIL: test-stops.sh ran past its own wall clock of 1200s and was stopped (SUITE_WALL_TIMEOUT)."; exit 1; fi\n: > "%s/stops-rerun"\nexit 0\n' "$WORK" > "$R/b/test-stops.sh"
git -C "$R" add -A
: > "$WORK/summary"; rm -f "$WORK/seen" "$WORK/stops-rerun"
SUITES=(b/test-sees.sh b/test-dated.sh a/test-always.sh b/test-stops.sh)
suites
exits "named suites where one fails at the shifted clock fail" 1 "$rc" "$out"
[ "$(cat "$WORK/seen" 2>/dev/null)" = "[+365d] [$WORK/fake.so]" ] && ok || bad "... each suite runs with the shift" "$(cat "$WORK/seen" 2>/dev/null)"
summary="$(cat "$WORK/summary")"
has "... a suite that passed is named as passing, since these were chosen by name" "b/test-sees.sh: passed with the clock a year ahead" "$summary"
has "... one that passes at the real clock as tied to the date" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date" "$summary"
has "... one that fails at the real clock too as not a clock finding" "test-always.sh (a/test-always.sh): fails at the real clock too, so this run says nothing about its clock" "$summary"
has "... one stopped at its time limit as stopped" "test-stops.sh (b/test-stops.sh): stopped at its time limit with the clock a year ahead, so it timed out rather than failed" "$summary"
[ ! -e "$WORK/stops-rerun" ] && ok || bad "... and never run again at the real clock"
: > "$WORK/summary"
SUITES=(b/test-sees.sh b/test-fine.sh)
suites
exits "named suites that all pass at the shifted clock pass" 0 "$rc" "$out"
has "... and say so" "Each named suite passed with the clock a year ahead" "$(cat "$WORK/summary")"
rm -f "$WORK/seen"
suites SHIFTED_CLOCK_READER="$BADREADER"
exits "a probe that finds a clock not shifted fails named suites too" 1 "$rc" "$out"
[ ! -e "$WORK/seen" ] && ok || bad "... before any of them runs"
SUITES=(b/test-sees.sh b/test-gone.sh)
rm -f "$WORK/seen"
suites
exits "a named suite that is not a file is refused" 2 "$rc" "$out"
has "... naming it" "b/test-gone.sh" "$out"
[ ! -e "$WORK/seen" ] && ok || bad "... before any suite runs"
SUITES=()
suites
exits "no suite named at all is refused, never a pass" 2 "$rc" "$out"

# ---- which way the clock moves tonight: decided by the date, so any two nights cover both ----
dir(){ out="$(bash "$TOOL" direction "$@" 2>&1)"; rc=$?; }
dir 0
exits "an even day since the epoch is a night ahead" 0 "$rc" "$out"
has "... a year ahead" "name=a year ahead" "$out"
has "... in libfaketime's words" "faketime=+365d" "$out"
has "... and in seconds" "seconds=31536000" "$out"
dir 86399
has "... the whole of that day" "faketime=+365d" "$out"
dir 86400
has "the next day is a night behind" "name=a day behind" "$out"
has "... in libfaketime's words" "faketime=-1d" "$out"
has "... and in seconds" "seconds=-86400" "$out"
both=1
for night in 1797000000 1797086400 1797172800 1797259200; do
  dir "$night"; a="$out"; dir "$((night + 86400))"
  [ "$(grep '^faketime=' <<< "$a")" != "$(grep '^faketime=' <<< "$out")" ] || both=0
done
[ "$both" -eq 1 ] && ok || bad "any two nights in a row move the clock both ways"
dir 86400 "a year ahead"
has "a direction chosen by hand wins over the date" "faketime=+365d" "$out"
dir 0 "a day behind"
has "... either way" "faketime=-1d" "$out"
dir 86400 ""
has "an empty choice, as a scheduled run hands it, is by the date" "faketime=-1d" "$out"
dir 0 "by the date"
has "... as is the choice by the date" "faketime=+365d" "$out"
dir 0 sideways
exits "a direction that is none of them is refused" 2 "$rc" "$out"
dir yesterday
exits "a time that is not an epoch second is refused" 2 "$rc" "$out"
dir
exits "no time at all is refused" 2 "$rc" "$out"

# ---- the deal: the runner's own, into parts the matrix reads ----
deal(){ out="$(env "$@" bash "$TOOL" deal "$WORK/deal.tsv" 2>&1)"; rc=$?; }
DEALER="$WORK/dealer.sh"
printf '#!/usr/bin/env bash\necho "deal mode [$HOOK_TESTS_DEAL] [$HOOK_TESTS_DEAL_PART_SECONDS] [$HOOK_TESTS_DEAL_MAX_PARTS]" >&2\nprintf "1\\ta/test-always.sh\\t10\\tmeasured\\n2\\tb/test-dated.sh\\t5\\tmeasured\\n2\\tb/test-fine.sh\\t4\\tmeasured\\n"\n' > "$DEALER"
deal SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_RUNNER="$DEALER" HOOK_TESTS_DEAL_PART_SECONDS=745 HOOK_TESTS_DEAL_MAX_PARTS=20
exits "a deal into two parts passes" 0 "$rc" "$out"
has "... asking the runner for its own deal, sized by measured seconds" "deal mode [auto] [745] [20]" "$out"
has "... counting the parts it made" "count=2" "$out"
has "... as the list the matrix reads" "parts=[1,2]" "$out"
has "... and keeping the deal itself for the parts" "b/test-fine.sh" "$(cat "$WORK/deal.tsv")"
deal SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_RUNNER="$DEALER" HOOK_TESTS_DEAL_PART_SECONDS=745 HOOK_TESTS_DEAL_MAX_PARTS=1
exits "a deal into more parts than the cap is refused" 1 "$rc" "$out"
printf '#!/usr/bin/env bash\nexit 0\n' > "$WORK/nodeal.sh"
deal SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_RUNNER="$WORK/nodeal.sh" HOOK_TESTS_DEAL_PART_SECONDS=745 HOOK_TESTS_DEAL_MAX_PARTS=20
exits "a deal into no part is refused, never an empty matrix" 1 "$rc" "$out"
printf '#!/usr/bin/env bash\necho "refusing" >&2\nexit 4\n' > "$WORK/baddeal.sh"
deal SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_RUNNER="$WORK/baddeal.sh" HOOK_TESTS_DEAL_PART_SECONDS=745 HOOK_TESTS_DEAL_MAX_PARTS=20
exits "a deal the runner refused fails with its status" 4 "$rc" "$out"
has "... saying why" "refusing" "$out"
out="$(bash "$TOOL" deal 2>&1)"; rc=$?
exits "a deal with nowhere to keep it is refused" 2 "$rc" "$out"
# The real runner, dealing a tree of four suites into two parts by the seconds it is handed.
T="$WORK/tree"; mkdir -p "$T/t"
for s in one two three four; do printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=1 failed=0"\n' > "$T/t/test-$s.sh"; done
git -C "$T" init -q && git -C "$T" add t
deal SHIFTED_CLOCK_ROOT="$T" SHIFTED_CLOCK_RUNNER="$DIR/../payload/hooks/run-all-tests.sh" HOOK_TESTS_ROOT="$T" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL_PART_SECONDS=1 HOOK_TESTS_DEAL_MAX_PARTS=2
exits "the real runner's deal of a small tree passes" 0 "$rc" "$out"
has "... into the parts its cap allows" "count=2" "$out"
[ "$(grep -c 't/test-' "$WORK/deal.tsv" 2>/dev/null)" = 4 ] && ok || bad "... with every suite dealt once" "$(cat "$WORK/deal.tsv")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
