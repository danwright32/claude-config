#!/usr/bin/env bash
# Tests for tools/shifted-clock.sh, which runs every suite with the clock moved (claude-config#4987):
# the judge of what the preload shifted, the refusals, and the run itself with stand ins for the
# readings and for run-all-tests.sh, so each verdict and each line of the summary is seen here.
# Whether libfaketime really shifts each clock is measured where it runs, by the probe as the
# first step of the nightly job; a Mac cannot preload it into its system shell.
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

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
