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

# Every case sets what it means the tool and the runner to read, so whatever they read from outside
# is cleared here, and a case that leaves one unset gets the default rather than the caller's. The
# night runs this suite from the step that names its report in SHIFTED_CLOCK_REPORT, and a git hook
# hands it GIT_DIR and GIT_INDEX_FILE, which outrank every -C below; inherited, the cases would write
# to that report and stage their fixtures in that repository. Arming above has already cleared git's
# names (suite_isolation_no_git_repo, lib/suite-isolation.sh, claude-config#5058). Kept: the
# platform's settings, the preload the suite is judged under, its own deadline's, and the guards the
# runner sets to keep a suite off real state; the case at the end names each one kept and fails on any
# other read and not cleared here or by arming.
unset SHIFTED_CLOCK_CONFINED SHIFTED_CLOCK_READER SHIFTED_CLOCK_REPORT SHIFTED_CLOCK_ROOT SHIFTED_CLOCK_WORK_ROOT \
  SHIFTED_CLOCK_RUNNER CLOCK_SHIFT CLOCK_SHIFT_SECONDS FAKETIME_LIB \
  GITHUB_ACTIONS GITHUB_JOB GITHUB_STEP_SUMMARY GITHUB_WORKFLOW_REF GITHUB_WORKSPACE \
  HOOK_KILL_TREE LOAD_AVERAGE_CMD LOAD_AVERAGE_CORES RUN_ALL_TESTS_CHECKOUT SUITE_NOTE_MAX \
  SUITE_PART_UNMEASURED_MAX KEPT_OUTPUT_KEEP KEPT_OUTPUT_MAX_DAYS KEPT_OUTPUT_MAX_KB \
  KEPT_OUTPUT_NOW_EPOCH KEPT_OUTPUT_PER_LABEL \
  HOOK_TESTS_BACKSTOP_PIDFILE HOOK_TESTS_BACKSTOP_POLL HOOK_TESTS_BACKSTOP_RESERVE \
  HOOK_TESTS_BEGUN_FILE HOOK_TESTS_BUDGET HOOK_TESTS_CORES HOOK_TESTS_DEADLINE \
  HOOK_TESTS_DEADLINE_RESERVE HOOK_TESTS_DEAL HOOK_TESTS_DEAL_MAX_PARTS \
  HOOK_TESTS_DEAL_PART_SECONDS HOOK_TESTS_DEALT HOOK_TESTS_FAIL_DETAIL_MAX \
  HOOK_TESTS_FLAKE_RECHECK HOOK_TESTS_FLAKE_RECHECK_MAX HOOK_TESTS_FLAKE_RECHECK_POLL \
  HOOK_TESTS_FLAKY_OUTPUT HOOK_TESTS_JOB_STARTED HOOK_TESTS_JOBS HOOK_TESTS_LIST_ONLY \
  HOOK_TESTS_LIVE_BRACKETED HOOK_TESTS_LIVE_BRACKETED_RUN HOOK_TESTS_LOCK_WAIT HOOK_TESTS_NOW \
  HOOK_TESTS_PART HOOK_TESTS_PARTS HOOK_TESTS_RESULTS HOOK_TESTS_ROOT HOOK_TESTS_RUN_CLOCK \
  HOOK_TESTS_SLOT HOOK_TESTS_SLOT_DIR HOOK_TESTS_SLOT_HOLD HOOK_TESTS_SLOT_NOW \
  HOOK_TESTS_SLOT_POLL HOOK_TESTS_SLOT_SAY_EVERY HOOK_TESTS_SLOT_SLEEP HOOK_TESTS_SLOT_STILL \
  HOOK_TESTS_SLOT_WAIT HOOK_TESTS_SLOTS HOOK_TESTS_SUITE_SECONDS HOOK_TESTS_TIMINGS \
  HOOK_TESTS_UNMEASURED_FILE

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
gap bash-epochseconds 1797038212 1828574212'
judge "$GOOD"
exits "every clock the suites read moved by the shift passes" 0 "$rc" "$out"
has "... saying each one moved" "shifted: date" "$out"
has "... and naming a known gap as measured, not as a failure" "not shifted, a known gap: bash-epochseconds" "$out"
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
judge 'gap bash-epochseconds 1797038212 1828574212'
exits "readings of known gaps alone measured no clock the probe stands on" 1 "$rc" "$out"

# ---- the run's refusals ----
: > "$WORK/fake.so"
# On Linux the loader really preloads it into every program the tool starts, and refuses an empty
# file, which the probe's loader check rightly fails on; there it is a real shared object with
# nothing in it. macOS does not read LD_PRELOAD, so the empty file stands there.
if [ "$(uname -s)" = Linux ]; then
  printf 'int shifted_clock_test_stand_in;\n' > "$WORK/fake.c"
  cc -shared -fPIC -o "$WORK/fake.so" "$WORK/fake.c" 2>&1 || {
    echo "FAIL: $(basename "$0"): no C compiler made a loadable stand in library, so every probe here would fail on the loader, not on what it tests"
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  }
fi
run(){ out="$(env "$@" bash "$TOOL" run 2>&1)"; rc=$?; }
run CLOCK_SHIFT= CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/fake.so"
exits "a run with no shift named is refused" 2 "$rc" "$out"
run CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=a-year FAKETIME_LIB="$WORK/fake.so"
exits "a shift in seconds that is not a whole number is refused" 2 "$rc" "$out"
run CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/missing.so"
exits "a preload library that is not there is refused" 2 "$rc" "$out"
has "... naming it" "$WORK/missing.so" "$out"
# The build prints two libraries, the statx stand in first, as LD_PRELOAD takes them.
run CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/fake.so:$WORK/missing.so"
exits "a list of preload libraries with one not there is refused" 2 "$rc" "$out"
has "... naming the one missing" "'$WORK/missing.so' is not a file" "$out"
run CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/fake.so:"
exits "a list with an empty entry is refused" 2 "$rc" "$out"

# ---- node's file times are a clock the probe stands on ----
# node reads a file's times through statx by a raw system call, which the preload cannot reach, so
# the build puts a stand in before it that answers that call as absent, and node falls back to stat,
# which the preload shifts. A file's age read by node is how several tools judge a lock or a record
# stale, so a node file time left real fails the probe, never passes it as a known gap.
reads="$(CLOCK_SHIFT_SECONDS=0 bash "$TOOL" read 2>/dev/null)"
has "the reader reads node's file time as a core clock" "core node-file-time " "$reads"
lacks "... and no longer as a known gap" "gap node-file-time" "$reads"

ps_row="$(grep '^gap ps-lstart ' <<< "$reads" || true)"
has "the reader reads a process's start time as ps prints it, as a known gap" "gap ps-lstart " "$ps_row"
lacks "... and never as a clock the probe stands on" "core ps-lstart" "$reads"
read -r _ _ ps_value ps_expected <<< "$ps_row"
ps_off=unread
case "${ps_value:-}:${ps_expected:-}" in *[!0-9:]*|:*|*:) ;; *) ps_off=$(( ps_value - ps_expected )); ps_off=${ps_off#-} ;; esac
if [ "$ps_off" != unread ] && [ "$ps_off" -le 120 ]; then ok; else bad "... and with no shift it reads a process started just now as started just now" "the row was [$ps_row]"; fi
judge "$ps_row"$'\n''core date 1828574212 1828574212'
has "... which the judge calls closed where it moved" "shifted: ps-lstart read" "$out"
judge 'gap ps-lstart 1797038212 1828574212'$'\n''core date 1828574212 1828574212'
exits "a start time ps left where it was does not fail the probe" 0 "$rc" "$out"
has "... and is named as a known gap" "not shifted, a known gap: ps-lstart" "$out"

# ---- the run, with stand ins ----
# A repository of three suites: one fails on any clock, one fails only when the clock is moved, and
# one passes on both. The stand in runner reports the first two failed, as run-all-tests.sh does.
R="$WORK/repo"; mkdir -p "$R/a" "$R/b"
printf '#!/usr/bin/env bash\necho "FAIL: broken on any clock"\nexit 1\n' > "$R/a/test-always.sh"
# Tied to the date: fails on a moved clock, and passes with the preload at the real clock (+0).
printf '#!/usr/bin/env bash\necho "${FAKETIME:-}|${LD_PRELOAD:-}" >> "%s/dated-runs"\ncase "${FAKETIME:-}" in ""|+0) exit 0 ;; esac\necho "FAIL: tied to the date"\nexit 1\n' "$WORK" > "$R/b/test-dated.sh"
# Fails on the preload itself, as a processor time check does on its cost, whatever the clock reads.
printf '#!/usr/bin/env bash\necho "${FAKETIME:-}|${LD_PRELOAD:-}" >> "%s/preload-runs"\nif [ -n "${LD_PRELOAD:-}" ]; then echo "FAIL: dearer under the preload"; exit 1; fi\nexit 0\n' "$WORK" > "$R/b/test-preload.sh"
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
# Stand ins for a program AppArmor confines: one the preload loads into, which says nothing on
# stderr, and one the loader refuses it in, which prints the loader's own words as glibc does.
LOADS="$WORK/loads.sh"
printf '#!/usr/bin/env bash\necho a-host-name\n' > "$LOADS"; chmod +x "$LOADS"
REFUSES="$WORK/refuses.sh"
printf '#!/usr/bin/env bash\necho "ERROR: ld.so: object '"'"'/home/runner/work/_temp/libfaketime/src/libfaketime.so.1'"'"' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored." >&2\necho a-host-name\n' > "$REFUSES"; chmod +x "$REFUSES"
base=(CLOCK_SHIFT=+365d CLOCK_SHIFT_SECONDS=31536000 FAKETIME_LIB="$WORK/fake.so" SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_READER="$READER" SHIFTED_CLOCK_CONFINED="$LOADS" GITHUB_STEP_SUMMARY="$WORK/summary")

: > "$WORK/summary"
rm -f "$WORK/part-report/part-1.md"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$RUNNER" HOOK_TESTS_JOB_STARTED=1000 SHIFTED_CLOCK_REPORT="$WORK/part-report/part-1.md"
exits "a run where suites fail at the shifted clock fails" 1 "$rc" "$out"
[ "$(cat "$WORK/part-report/part-1.md" 2>/dev/null)" = "$(cat "$WORK/summary")" ] && ok \
  || bad "... writing its summary for the night's report too, line for line" "$(cat "$WORK/part-report/part-1.md" 2>&1)"
has "... the runner ran with the shift" "shift seen by the runner: [+365d] [$WORK/fake.so]" "$out"
has "... and the job's start moved by it, so its deadline is read on the clock it runs on" "started [31537000]" "$out"
summary="$(cat "$WORK/summary")"
has "... the summary names a suite that passes at the real clock as tied to the date" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date" "$summary"
has "... and one that fails at the real clock too as not a clock finding" "test-always.sh (a/test-always.sh): fails at the real clock too, so this run says nothing about its clock" "$summary"
has "... and says which shift it ran" "a year ahead (FAKETIME=+365d)" "$summary"
lacks "... and never names a suite that passed" "test-fine.sh" "$summary"
# A repository that cannot be listed is said to be one, never taken for a suite with no file of its name.
U="$WORK/unlisted"; cp -R "$R" "$U" && rm -rf "$U/.git"
: > "$WORK/summary"
run "${base[@]}" SHIFTED_CLOCK_ROOT="$U" GIT_CEILING_DIRECTORIES="$WORK" SHIFTED_CLOCK_RUNNER="$RUNNER"
exits "a run whose repository cannot be listed still fails on its failed suites" 1 "$rc" "$out"
summary="$(cat "$WORK/summary")"
has "... saying the repository's files could not be listed" "test-dated.sh: failed with the clock a year ahead, and the files of $U could not be listed, so which file it is is not known and it was not run again" "$summary"
lacks "... never that no tracked file has its name" "no tracked file" "$summary"

: > "$WORK/summary"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$GREEN"
exits "a run where every suite passes at the shifted clock passes" 0 "$rc" "$out"
has "... and says so of the suites it ran, not of every suite" "Every suite this part ran passed with the clock a year ahead" "$(cat "$WORK/summary")"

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
printf '#!/usr/bin/env bash\nif [ -n "${SUITE_WALL_TIMEOUT:-}" ] || [ -n "${SUITE_WALL_SCALE:-}" ] || [ -n "${LD_PRELOAD:-}" ]; then exit 1; fi\nexit 0\n' > "$R/b/test-walls.sh"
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
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$STOPPED" SUITE_WALL_SCALE=2 SUITE_WALL_TIMEOUT=2400
exits "a run with a suite stopped at its time limit fails" 1 "$rc" "$out"
summary="$(cat "$WORK/summary")"
has "... naming it as stopped at its time limit, not as failed" "test-slow.sh (b/test-slow.sh): stopped at its time limit with the clock a year ahead, so it timed out rather than failed" "$summary"
[ ! -e "$WORK/slow-rerun" ] && ok || bad "... and never running it again at the real clock, where passing would say nothing about a time limit"
has "... while a suite that failed is still judged at the real clock" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date" "$summary"
has "... the cost ceiling named as the suites over it, never as a missing file" "the cost ceiling: b/test-fine.sh took 1300s, over the 1200s ceiling" "$summary"
lacks "... and never looked for as a file" "suite-cost-ceiling: failed" "$summary"
# It fails under the preload on any clock, so it reaches the rerun without the preload, which must
# also run without the limits the run raised.
has "... and the real clock rerun runs with the suite's own limits, not the raised one" "test-walls.sh (b/test-walls.sh): fails with the clock a year ahead and with the preload at the real clock too, and passes without the preload" "$summary"

printf '#!/usr/bin/env bash\n: > "%s/late-rerun"\nexit 0\n' "$WORK" > "$R/b/test-late.sh"
printf '#!/usr/bin/env bash\n: > "%s/unstarted-rerun"\nexit 0\n' "$WORK" > "$R/b/test-unstarted.sh"
printf '#!/usr/bin/env bash\n: > "%s/held-rerun"\nexit 0\n' "$WORK" > "$R/b/test-held.sh"
git -C "$R" add -A
FIRED="$WORK/fired.sh"
cat > "$FIRED" <<'EOF'
#!/usr/bin/env bash
mkdir -p "$HOOK_TESTS_RESULTS/run-work"
: > "$HOOK_TESTS_RESULTS/run-work/backstop.fired"
printf 'half a line STOPPED BY THE RUN: test-late.sh quoted\nSTOPPED BY THE RUN: test-held.sh was still running 150s before the CI job'"'"'s 65 minute limit, and was stopped by the run'"'"'s backstop so the run could report it (claude-config#5699).\n' > "$HOOK_TESTS_RESULTS/b%2Ftest-held.sh.out"
printf 'STOPPED BY THE RUN: test-unstarted.sh was not started, because the run'"'"'s backstop had fired 150s before the CI job'"'"'s 65 minute limit.\n' > "$HOOK_TESTS_RESULTS/b%2Ftest-unstarted.sh.out"
printf 'FAIL: a check\n' > "$HOOK_TESTS_RESULTS/b%2Ftest-late.sh.out"
echo "3 of 3 SUITES FAILED: test-late.sh test-unstarted.sh test-held.sh"
exit 1
EOF
: > "$WORK/summary"; rm -f "$WORK/late-rerun" "$WORK/unstarted-rerun" "$WORK/held-rerun"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$FIRED"
summary="$(cat "$WORK/summary")"
has "a suite the run's backstop stopped is named as stopped by the run" "test-held.sh (b/test-held.sh): stopped by the run with the clock a year ahead, because the job's limit was near" "$summary"
lacks "... and never as overrunning a limit of its own" "test-held.sh (b/test-held.sh): stopped at its time limit" "$summary"
has "a suite the backstop never started is named as not run, never as timed out" "test-unstarted.sh (b/test-unstarted.sh): not run, because the run's backstop had fired before it started" "$summary"
lacks "... and never as stopped at a time limit" "test-unstarted.sh (b/test-unstarted.sh): stopped" "$summary"
has "once the backstop has fired, a failed suite is not run again at the real clock, since the job's limit is near" "test-late.sh (b/test-late.sh): failed with the clock a year ahead, and was not run again at the real clock, since the run's backstop had fired" "$summary"
[ ! -e "$WORK/late-rerun" ] && [ ! -e "$WORK/unstarted-rerun" ] && [ ! -e "$WORK/held-rerun" ] && ok || bad "... and none of the three is run again" "$(ls "$WORK" | grep rerun)"
lacks "... and its heading never says a failed suite was run again at the real clock" "and each that failed run again at the real clock" "$summary"
has "... but that none was, since the backstop had fired" "none was run again at the real clock, since the run's backstop had fired" "$summary"

# ---- the real clock rerun runs a suite without this run's own settings ----
# run-all-tests.sh takes the settings that belong to its own run out of the environment before any
# suite starts, so the rerun does too: a suite that starts the runner on a fixture tree would
# otherwise refuse the part it inherits, on any clock, and be named as failing there too.
printf '#!/usr/bin/env bash\ncase "${FAKETIME:-}" in ""|+0) ;; *) exit 1 ;; esac\nfor v in HOOK_TESTS_PART HOOK_TESTS_PARTS HOOK_TESTS_DEALT HOOK_TESTS_RESULTS HOOK_TESTS_BEGUN_FILE HOOK_TESTS_UNMEASURED_FILE HOOK_TESTS_ROOT HOOK_TESTS_SLOT; do [ -z "${!v:-}" ] || { echo "FAIL: inherited $v"; exit 1; }; done\nexit 0\n' > "$R/b/test-parted.sh"
git -C "$R" add -A
PARTED="$WORK/parted.sh"
printf '#!/usr/bin/env bash\necho "1 of 1 SUITES FAILED: test-parted.sh"\nexit 1\n' > "$PARTED"
: > "$WORK/summary"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$PARTED" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=18 HOOK_TESTS_DEALT="$WORK/deal.tsv" HOOK_TESTS_BEGUN_FILE="$WORK/begun" HOOK_TESTS_UNMEASURED_FILE="$WORK/unmeasured" HOOK_TESTS_ROOT="$R" HOOK_TESTS_SLOT=0
has "a dealt part's suite that passes at the real clock without the part's settings is tied to the date" "test-parted.sh (b/test-parted.sh): fails with the clock a year ahead and passes at the real clock" "$(cat "$WORK/summary")"
: > "$WORK/summary"
out="$(env "${base[@]}" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=18 HOOK_TESTS_DEALT="$WORK/deal.tsv" bash "$TOOL" suites b/test-parted.sh 2>&1)"
has "... and so is a named suite's" "test-parted.sh (b/test-parted.sh): fails with the clock a year ahead and passes at the real clock" "$(cat "$WORK/summary")"

# ---- stopped at a time limit only by the line that stops a suite, never by its words quoted ----
cat > "$R/b/test-quotes.sh" <<'EOF'
#!/usr/bin/env bash
case "${FAKETIME:-}" in ""|+0) exit 0 ;; esac
echo "FAIL: #1901 a suite stopped at its wall clock is named (got: FAIL: test-x.sh ran past its own wall clock of 60s and was stopped (SUITE_WALL_TIMEOUT).)"
echo "STOPPED, UNMEASURED: test-other.sh ran past its own wall clock of 600s and was stopped, at a load average of 30.12"
echo "  out: test suite: TIMED OUT: 4s of wall clock, still inside section: == push =="
echo "FAIL: #2403 the refusal says it has grown into its own deadline"
echo "STOPPED BY THE RUN: test-other.sh was still running 150s before the CI job's 65 minute limit, and was stopped by the run's backstop"
exit 1
EOF
cat > "$R/b/test-backstopped.sh" <<'EOF'
#!/usr/bin/env bash
case "${FAKETIME:-}" in ""|+0) : > "$STOP_RERUN"; exit 0 ;; esac
echo "STOPPED BY THE RUN: test-backstopped.sh was still running 150s before the CI job's 65 minute limit, and was stopped by the run's backstop so the run could report it (claude-config#5699)."
exit 1
EOF
cat > "$R/b/test-own-stop.sh" <<'EOF'
#!/usr/bin/env bash
case "${FAKETIME:-}" in ""|+0) : > "$STOP_RERUN"; exit 0 ;; esac
echo "STOPPED, UNMEASURED: test-own-stop.sh ran past its own wall clock of 2400s and was stopped, at a load average of 30.12"
exit 1
EOF
cat > "$R/b/test-hangs.sh" <<'EOF'
#!/usr/bin/env bash
case "${FAKETIME:-}" in ""|+0) : > "$STOP_RERUN"; exit 0 ;; esac
echo "test suite: TIMED OUT: no progress for 480s, still inside section: == push ==" >&2
exit 1
EOF
cat > "$R/b/test-grown.sh" <<'EOF'
#!/usr/bin/env bash
case "${FAKETIME:-}" in ""|+0) : > "$STOP_RERUN"; exit 0 ;; esac
echo "FAIL: test suite: this run took 1000s of wall clock against a 1800s deadline, which is less than twice it, and 900s of that was the suite's own work. It has grown into its own deadline rather than waited on a busy machine." >&2
exit 1
EOF
git -C "$R" add -A
: > "$WORK/summary"; rm -f "$WORK/stop-rerun"
SUITES=(b/test-quotes.sh b/test-own-stop.sh b/test-hangs.sh b/test-grown.sh b/test-backstopped.sh)
out="$(env "${base[@]}" STOP_RERUN="$WORK/stop-rerun" bash "$TOOL" suites "${SUITES[@]}" 2>&1)"
summary="$(cat "$WORK/summary")"
has "a suite whose failing checks quote the stop lines is judged as failed, at the real clock" "test-quotes.sh (b/test-quotes.sh): fails with the clock a year ahead and passes at the real clock" "$summary"
lacks "... never as stopped" "test-quotes.sh (b/test-quotes.sh): stopped" "$summary"
has "a suite the deadline library stopped, by its own name, is stopped" "test-own-stop.sh (b/test-own-stop.sh): stopped at its time limit" "$summary"
has "... as is one the sync suite's watchdog stopped" "test-hangs.sh (b/test-hangs.sh): stopped at its time limit" "$summary"
has "... and one refused as grown into its deadline" "test-grown.sh (b/test-grown.sh): stopped at its time limit" "$summary"
has "... and one the run's backstop stopped before the job's limit, as stopped by the run" "test-backstopped.sh (b/test-backstopped.sh): stopped by the run" "$summary"
[ ! -e "$WORK/stop-rerun" ] && ok || bad "... none of which is run again at the real clock"
QUOTES="$WORK/quotes.sh"
cat > "$QUOTES" <<'EOF'
#!/usr/bin/env bash
mkdir -p "$HOOK_TESTS_RESULTS"
FAKETIME=+365d bash "$SHIFTED_CLOCK_ROOT/b/test-quotes.sh" > "$HOOK_TESTS_RESULTS/b%2Ftest-quotes.sh.out" 2>&1
FAKETIME=+365d bash "$SHIFTED_CLOCK_ROOT/b/test-own-stop.sh" > "$HOOK_TESTS_RESULTS/b%2Ftest-own-stop.sh.out" 2>&1
echo "2 of 2 SUITES FAILED: test-quotes.sh test-own-stop.sh"
exit 1
EOF
: > "$WORK/summary"; rm -f "$WORK/stop-rerun"
run "${base[@]}" SHIFTED_CLOCK_RUNNER="$QUOTES" STOP_RERUN="$WORK/stop-rerun"
summary="$(cat "$WORK/summary")"
has "a part's suite whose kept output quotes the stop lines is judged at the real clock" "test-quotes.sh (b/test-quotes.sh): fails with the clock a year ahead and passes at the real clock" "$summary"
has "... while one the deadline library stopped is named stopped" "test-own-stop.sh (b/test-own-stop.sh): stopped at its time limit" "$summary"
[ ! -e "$WORK/stop-rerun" ] && ok || bad "... and not run again"

# ---- the file time find reads, judged within the tolerance on both sides ----
# Read with no preload, a file written now has an unmoved time, which only a shift of none may pass:
# a reading bounded below alone took a day behind as moved. GNU find parses -newermt @<epoch>, as the
# runner's does; where find is BSD's, which cannot, a stand in reads the file time for this test.
FINDDIR=""
find_version="$(find --version 2>/dev/null)"
if [[ "$find_version" != *GNU* ]]; then
  # A space in its name, as a PATH entry under Application Support has, so find_reads must quote it.
  FINDDIR="$WORK/gnu find"; mkdir -p "$FINDDIR"
  cat > "$FINDDIR/find" <<'EOF'
#!/usr/bin/env python3
# Stand in for GNU find's: find <dir> -maxdepth 1 -name <name> [!] -newermt @<epoch> ...
import os, sys
a = sys.argv[1:]
path, i, conds = a[0], 1, []
while i < len(a):
    if a[i] == '-maxdepth':
        i += 2
    elif a[i] == '-name':
        path = os.path.join(path, a[i + 1]); i += 2
    elif a[i] == '!' and a[i + 1] == '-newermt':
        conds.append((False, a[i + 2])); i += 3
    elif a[i] == '-newermt':
        conds.append((True, a[i + 1])); i += 2
    else:
        sys.exit('stand in find: cannot read ' + a[i])
if os.path.exists(path):
    m = os.stat(path).st_mtime
    if all((m > float(t.lstrip('@'))) == want for want, t in conds):
        print(path)
EOF
  chmod +x "$FINDDIR/find"
fi
# With the preload taken off, as the comment above says: the nightly run sets it for this suite too,
# and a find that a year's preload reaches reads the file a year ahead, which is what moved means.
find_reads(){ env -u LD_PRELOAD -u FAKETIME ${FINDDIR:+PATH="$FINDDIR:$PATH"} CLOCK_SHIFT_SECONDS="$1" bash "$TOOL" read 2>/dev/null | awk '$2 == "file-time-find" { print ($3 == $4) ? "moved" : "not moved" }'; }
[ "$(find_reads 0)" = moved ] && ok || bad "a file time read where no shift was asked for reads as where it should be (the control)" "$(find_reads 0)"
[ "$(find_reads -86400)" = "not moved" ] && ok || bad "a file time left real reads as not moved a day behind" "$(find_reads -86400)"
[ "$(find_reads 31536000)" = "not moved" ] && ok || bad "... and a year ahead" "$(find_reads 31536000)"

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

# ---- the preload loads into the programs AppArmor confines ----
# On the runner image AppArmor lets hostname, locale and others map libraries only from the system's
# own folders, so a preload left in the workspace is refused in them: the program runs on the real
# clock and the loader's refusal lands in the output of whatever started it, where claude-sync's
# watch log put it in place of the line its tests read.
probe "${base[@]}"
has "a probe says the preload loaded into each confined program it started" "loaded: the preload went into '$LOADS'" "$out"
: > "$WORK/summary"
probe "${base[@]}" SHIFTED_CLOCK_CONFINED="$REFUSES"
exits "a probe where the loader refused the preload in a confined program fails" 1 "$rc" "$out"
has "... naming the program and quoting the loader" "NOT LOADED: the loader refused the preload in '$REFUSES': ERROR: ld.so: object '/home/runner/work/_temp/libfaketime/src/libfaketime.so.1' from LD_PRELOAD cannot be preloaded" "$out"
has "... on the job's summary too" "NOT LOADED: the loader refused the preload in '$REFUSES'" "$(cat "$WORK/summary")"
probe "${base[@]}" SHIFTED_CLOCK_CONFINED="$LOADS"$'\n'"$REFUSES"
exits "... and one refusal among several programs is enough to fail" 1 "$rc" "$out"
probe "${base[@]}" SHIFTED_CLOCK_CONFINED="$WORK/no-such-program"
exits "a confined program that is not on this machine fails the probe, since nothing was checked" 1 "$rc" "$out"
has "... saying so" "'$WORK/no-such-program' is not on this machine" "$out"
probe "${base[@]}" SHIFTED_CLOCK_CONFINED=
exits "a probe given no confined program to start checked nothing, so it fails" 1 "$rc" "$out"
rm -f "$WORK/green-ran"
run "${base[@]}" SHIFTED_CLOCK_CONFINED="$REFUSES" SHIFTED_CLOCK_RUNNER="$GREEN"
exits "a run whose preload a confined program refused fails" 1 "$rc" "$out"
[ ! -e "$WORK/green-ran" ] && ok || bad "... before any suite runs"

# ---- place: the libraries copied where every confined program may map them ----
mkdir -p "$WORK/built/src"; : > "$WORK/built/no-statx.so"; : > "$WORK/built/src/libfaketime.so.1"
place(){ out="$(bash "$TOOL" place "$@" 2>&1)"; rc=$?; }
place "$WORK/built/no-statx.so:$WORK/built/src/libfaketime.so.1" "$WORK/usr/lib/shifted-clock"
exits "place copies each library and passes" 0 "$rc" "$out"
[ "$out" = "$WORK/usr/lib/shifted-clock/no-statx.so:$WORK/usr/lib/shifted-clock/libfaketime.so.1" ] && ok \
  || bad "... printing the new list in the same order, as LD_PRELOAD takes it" "$out"
[ -f "$WORK/usr/lib/shifted-clock/no-statx.so" ] && [ -f "$WORK/usr/lib/shifted-clock/libfaketime.so.1" ] && ok \
  || bad "... and both are there" "$(ls -R "$WORK/usr" 2>&1)"
place "$WORK/built/no-statx.so:$WORK/built/missing.so" "$WORK/usr/lib/other"
exits "place refuses a list with a library that is not there" 2 "$rc" "$out"
has "... naming it" "'$WORK/built/missing.so' is not a file" "$out"
[ ! -e "$WORK/usr/lib/other" ] && ok || bad "... before copying any of them"
place "$WORK/built/no-statx.so:$WORK/built/no-statx.so" "$WORK/usr/lib/twice"
exits "place refuses two libraries of one name, which would land on one file" 2 "$rc" "$out"
place "$WORK/built/no-statx.so" ""
exits "place refuses an empty folder" 2 "$rc" "$out"
place "" "$WORK/usr/lib/none"
exits "place refuses an empty list" 2 "$rc" "$out"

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
# A suite that reads the declared shift, as one holding a kernel time to the real clock does, fails
# on the preload and on any shift declared; run again without the preload, it is at the real clock,
# so the shift it is told must be none.
printf '#!/usr/bin/env bash\necho "[${LD_PRELOAD:-}] [${CLOCK_SHIFT_SECONDS:-}]" >> "%s/shift-told"\nif [ -n "${LD_PRELOAD:-}" ] || [ "${CLOCK_SHIFT_SECONDS:-0}" != 0 ]; then echo "FAIL: told a shift"; exit 1; fi\nexit 0\n' "$WORK" > "$R/b/test-told.sh"
git -C "$R" add -A
: > "$WORK/summary"; rm -f "$WORK/shift-told"
SUITES=(b/test-told.sh)
suites
has "a suite run again without the preload is told the real clock's shift, none" \
  "test-told.sh (b/test-told.sh): fails with the clock a year ahead and with the preload at the real clock too, and passes without the preload" "$(cat "$WORK/summary")"
[ "$(tail -1 "$WORK/shift-told" 2>/dev/null)" = "[] [0]" ] && ok || bad "... its last run had no preload and a shift of 0" "$(cat "$WORK/shift-told" 2>&1)"
: > "$WORK/summary"
SUITES=(b/test-sees.sh b/test-fine.sh)
suites
exits "named suites that all pass at the shifted clock pass" 0 "$rc" "$out"
has "... and say so" "Each named suite passed with the clock a year ahead" "$(cat "$WORK/summary")"
rm -f "$WORK/seen"
suites SHIFTED_CLOCK_READER="$BADREADER"
exits "a probe that finds a clock not shifted fails named suites too" 1 "$rc" "$out"
[ ! -e "$WORK/seen" ] && ok || bad "... before any of them runs"
# A suite failed at the shift is run again at the real clock with the same preload (FAKETIME=+0)
# before it is called tied to the date, and without the preload only when it fails there too, so a
# failure the preload causes on any clock is never named as a date fault.
: > "$WORK/summary"; rm -f "$WORK/dated-runs" "$WORK/preload-runs"
SUITES=(b/test-dated.sh b/test-preload.sh)
suites
exits "named suites, one tied to the date and one to the preload, fail" 1 "$rc" "$out"
summary="$(cat "$WORK/summary")"
has "... the one that passes at the real clock under the preload is tied to the date" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date" "$summary"
has "... the one that fails under the preload at the real clock too, and passes without it, is named for the preload, not the date" "test-preload.sh (b/test-preload.sh): fails with the clock a year ahead and with the preload at the real clock too, and passes without the preload, so the preload, not the date, is what it fails on" "$summary"
lacks "... and is never called tied to the date" "test-preload.sh (b/test-preload.sh): fails with the clock a year ahead and passes at the real clock" "$summary"
[ "$(cat "$WORK/dated-runs" 2>/dev/null)" = "+365d|$WORK/fake.so"$'\n'"+0|$WORK/fake.so" ] && ok \
  || bad "... the dated one ran at the shift, then at the real clock under the same preload, and no more" "$(cat "$WORK/dated-runs" 2>&1)"
[ "$(cat "$WORK/preload-runs" 2>/dev/null)" = "+365d|$WORK/fake.so"$'\n'"+0|$WORK/fake.so"$'\n'"|" ] && ok \
  || bad "... the other at the shift, under the preload at the real clock, then with no preload at all" "$(cat "$WORK/preload-runs" 2>&1)"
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
deal SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_RUNNER="$DEALER" HOOK_TESTS_DEAL_PART_SECONDS=745 HOOK_TESTS_DEAL_MAX_PARTS=20
has "a night's deal runs one copy of each part" "copies=[1]" "$out"
named(){ out="$(env SHIFTED_CLOCK_ROOT="$R" SHIFTED_CLOCK_RUNNER="$DEALER" bash "$TOOL" named "$WORK/named.tsv" "$@" 2>&1)"; rc=$?; }
named 3 b/test-fine.sh
exits "a run of named suites by hand is dealt" 0 "$rc" "$out"
has "... into two parts" "count=2" "$out"
has "... of which only the first runs" "parts=[1]" "$out"
has "... in as many copies as asked" "copies=[1,2,3]" "$out"
[ "$(awk -F'\t' '$1 == 1 { print $2 }' "$WORK/named.tsv")" = b/test-fine.sh ] && ok || bad "... with the named suite alone in that part" "$(cat "$WORK/named.tsv")"
[ "$(awk -F'\t' '$1 == 2' "$WORK/named.tsv" | wc -l | tr -d ' ')" = 2 ] && ok || bad "... and every other suite in the part no job runs" "$(cat "$WORK/named.tsv")"
named 1 b/test-fine.sh b/test-missing.sh
exits "a named suite the deal does not hold is refused" 1 "$rc" "$out"
has "... naming it" "b/test-missing.sh is not a suite this tree's deal holds" "$out"
here="$PWD"; cd "$R" || exit 1
named 1 'b/test-f*.sh'
cd "$here" || exit 1
exits "a named suite written as a pattern is refused" 1 "$rc" "$out"
has "... naming it as it was typed" "b/test-f*.sh is not a suite this tree's deal holds" "$out"
lacks "... never a suite the deal does hold" "b/test-fine.sh is not" "$out"
named 6 b/test-fine.sh
exits "more than five copies is refused" 2 "$rc" "$out"
named 1
exits "a run by hand naming no suite is refused" 2 "$rc" "$out"
WR="$WORK/workroot"; mkdir -p "$WR/claude-sync-work.runner.abc"
printf 'half a suite\n' > "$WR/claude-sync-work.runner.abc/3.out"
printf 'clock=1 started=1 limit=2400\n' > "$WR/claude-sync-work.runner.abc/3.watch"
printf 'ended at 12\n' > "$WR/claude-sync-work.runner.abc/3.ended"
printf '4242\n' > "$WR/claude-sync-work.runner.abc/3.stop-pids"
out="$(SHIFTED_CLOCK_WORK_ROOT="$WR" bash "$TOOL" left "$WORK/left" 2>&1)"; rc=$?
exits "what was left running is read once a part ends" 0 "$rc" "$out"
has "... keeping each suite's output so far" "half a suite" "$(cat "$WORK/left/run-1/3.out" 2>/dev/null)"
has "... and what its watchdog last read" "limit=2400" "$(cat "$WORK/left/run-1/3.watch" 2>/dev/null)"
has "... and that a suite had ended" "ended at 12" "$(cat "$WORK/left/run-1/3.ended" 2>/dev/null)"
has "... and which processes the backstop tried to stop" "4242" "$(cat "$WORK/left/run-1/3.stop-pids" 2>/dev/null)"
has "... and the process table" "PID" "$(cat "$WORK/left/processes.txt" 2>/dev/null)"
mkdir -p "$WORK/ps-linux" "$WORK/ps-bsd" "$WORK/ps-none"
{ echo "    PID    PPID    PGID STAT ELAPSED WCHAN COMMAND"
  awk 'BEGIN { for (i = 1; i <= 250; i++) printf "%7d 1 1 S %d - %s\n", i, (i == 7 ? 3 : (i == 240 ? 5 : 90000 - i)), (i == 1 ? "/sbin/init" : (i == 7 ? "bash wrapped-leftover.sh" : (i == 240 ? "bash late-leftover.sh" : "service-" i))) }'
} > "$WORK/ps-linux/table"
{ echo "  PID  PPID  PGID STAT     ELAPSED COMMAND"
  echo "    1     0     1 Ss   01-02:03:04 /sbin/launchd"
  echo "  300     1   300 S       01:00:00 an-hour-old"
  echo "  200     1   200 S          59:59 bash bsd-leftover.sh"
} > "$WORK/ps-bsd/table"
printf '#!/usr/bin/env bash\n[ "$1" = -eo ] && exec cat "${0%%/*}/table"\nexit 1\n' > "$WORK/ps-linux/ps"
printf '#!/usr/bin/env bash\n[ "$1" = -axo ] && exec cat "${0%%/*}/table"\necho "ps: etimes: keyword not found" >&2\nexit 1\n' > "$WORK/ps-bsd/ps"
printf '#!/usr/bin/env bash\necho "ps: no process table here" >&2\nexit 1\n' > "$WORK/ps-none/ps"
chmod +x "$WORK/ps-linux/ps" "$WORK/ps-bsd/ps" "$WORK/ps-none/ps"
left_with(){ out="$(PATH="$WORK/$1:$PATH" SHIFTED_CLOCK_WORK_ROOT="$WR" bash "$TOOL" left "$WORK/left-$1" 2>&1)"; rc=$?; }
left_with ps-linux
exits "a table of 250 processes is read" 0 "$rc" "$out"
has "... counting the processes and not the heading" "250 process(es)" "$out"
has "... saying how many of the oldest the log leaves out" "the 50 oldest left out" "$out"
has "... printing the newest process, whose id is high" "late-leftover.sh" "$out"
has "... and a newer one whose id is low" "wrapped-leftover.sh" "$out"
lacks "... and not the oldest" "/sbin/init" "$out"
has "... which the kept table still holds" "/sbin/init" "$(cat "$WORK/left-ps-linux/processes.txt" 2>/dev/null)"
[ "$(awk '/COMMAND/ { on = 1; next } on { print $NF; exit }' <<< "$out")" = wrapped-leftover.sh ] && ok || bad "... with the newest first, under the heading" "$(awk '/COMMAND/ { on = 1 } on && n++ < 4' <<< "$out")"
left_with ps-bsd
has "a table whose ages are days, hours and minutes is counted" "3 process(es)" "$out"
[ "$(awk '/COMMAND/ { on = 1; next } on { printf "%s ", $NF }' <<< "$out")" = "bsd-leftover.sh an-hour-old /sbin/launchd " ] && ok || bad "... and printed newest first" "$out"
lacks "... with nothing said to be left out" "left out" "$out"
left_with ps-none
has "a process table that could not be read is said" "the process table could not be read" "$out"
has "... with what ps said" "no process table here" "$out"
lacks "... and never as a count of processes" "process(es)" "$out"
has "... while the runs' output is still kept" "1 of 1 run(s) whose suites' output was kept whole" "$out"
printf 'unreadable\n' > "$WR/claude-sync-work.runner.abc/4.out"; chmod 000 "$WR/claude-sync-work.runner.abc/4.out"
out="$(SHIFTED_CLOCK_WORK_ROOT="$WR" bash "$TOOL" left "$WORK/left2" 2>&1)"; rc=$?
chmod 644 "$WR/claude-sync-work.runner.abc/4.out"
has "a file of a runner's work folder that could not be copied is named" "could not be copied into $WORK/left2/run-1: 4.out" "$out"
lacks "... and the run is never said to have been kept whole" "1 of 1 run(s) whose suites' output was kept whole" "$out"
has "... but that none of its runs was" "0 of 1 run(s) whose suites' output was kept whole" "$out"
mkdir -p "$WORK/no-runs"
out="$(SHIFTED_CLOCK_WORK_ROOT="$WORK/no-runs" bash "$TOOL" left "$WORK/left3" 2>&1)"; rc=$?
exits "a part whose runner left no work folder is read" 0 "$rc" "$out"
has "... saying none was left behind" "no runner left a work folder behind" "$out"
lacks "... never as runs whose output was not kept" "0 of 0" "$out"
# The real runner, dealing a tree of four suites into two parts by the seconds it is handed.
T="$WORK/tree"; mkdir -p "$T/t"
for s in one two three four; do printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=1 failed=0"\n' > "$T/t/test-$s.sh"; done
git -C "$T" init -q && git -C "$T" add t
deal SHIFTED_CLOCK_ROOT="$T" SHIFTED_CLOCK_RUNNER="$DIR/../payload/hooks/run-all-tests.sh" HOOK_TESTS_ROOT="$T" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL_PART_SECONDS=1 HOOK_TESTS_DEAL_MAX_PARTS=2
exits "the real runner's deal of a small tree passes" 0 "$rc" "$out"
has "... into the parts its cap allows" "count=2" "$out"
[ "$(grep -c 't/test-' "$WORK/deal.tsv" 2>/dev/null)" = 4 ] && ok || bad "... with every suite dealt once" "$(cat "$WORK/deal.tsv")"
out="$(env SHIFTED_CLOCK_ROOT="$T" SHIFTED_CLOCK_RUNNER="$DIR/../payload/hooks/run-all-tests.sh" HOOK_TESTS_ROOT="$T" HOOK_TESTS_TIMINGS= \
  HOOK_TESTS_DEAL_PART_SECONDS=1 HOOK_TESTS_DEAL_MAX_PARTS=2 bash "$TOOL" named "$WORK/named-real.tsv" 2 t/test-two.sh 2>&1)"; rc=$?
exits "the real runner deals named suites, under the night's own part cap" 0 "$rc" "$out"
has "... in the copies asked for" "copies=[1,2]" "$out"
[ "$(awk -F'\t' '$1 == 1 { print $2 }' "$WORK/named-real.tsv" 2>/dev/null)" = t/test-two.sh ] && ok || bad "... with the named suite alone in the part that runs" "$(cat "$WORK/named-real.tsv" 2>/dev/null)"

# ---- run where every setting it clears is already set, the suite touches nothing outside ----
# The night runs this suite from the step that set SHIFTED_CLOCK_REPORT, and a git hook hands it
# GIT_DIR and GIT_INDEX_FILE, which outrank a git -C elsewhere. Each setting cleared at the top, and
# each the tool and the runner read that it may not keep, is planted here naming a place outside the
# suite, the git ones a decoy repository, and the suite run again must leave every one of them as it
# found it, and still pass. The git names are the ones arming clears, read from the library.
if [ -z "${SHIFTED_CLOCK_SUITE_NESTED:-}" ]; then
  cleared="$( { awk '/^unset SHIFTED_CLOCK_CONFINED / { on = 1 } on { print } on && !/\\$/ { exit }' "$DIR/test-shifted-clock.sh"
    suite_isolation_git_repo_vars; } | tr ' \\' '\n\n' | grep -E '^[A-Z][A-Z0-9_]+$' | sort -u)"
  # Every setting the tool and the runner read from outside is cleared, but these, which the suite
  # may inherit: the platform's, the preload it is judged under, its own deadline's, and the guards
  # the runner sets to keep a suite off real state. A setting either reads later is named here until
  # it is cleared or added to this list.
  may_keep='CI CLAUDE_HOME CLAUDE_ISSUE_SPOOL_DIR CLAUDE_SUITE_RUN_ID EPOCHSECONDS HOOK_TESTS_RUNNING SUITE_WALL_SCALE SUITE_WALL_TIMEOUT SYNC_CLAUDE_BIN SYNC_CLONE_REGISTRY SYNC_HOLD_FILE SYNC_WATCH_PID_FILE SYNC_ZSHRC TMPDIR WORK XDG_CACHE_HOME'
  reads=("$DIR/shifted-clock.sh" "$DIR/../payload/hooks/run-all-tests.sh" "$DIR/../payload/hooks/lib/run-clock.sh" \
    "$DIR/../payload/hooks/lib/suite-isolation.sh" "$DIR/../payload/hooks/lib/workflow-job-timeout.sh" \
    "$DIR/../payload/hooks/lib/kept-output.sh" "$DIR/../payload/hooks/lib/load-average.sh")
  read_names="$( { grep -ohE '\b(SHIFTED_CLOCK_[A-Z0-9_]+|CLOCK_SHIFT[A-Z0-9_]*|FAKETIME_LIB|GITHUB_[A-Z0-9_]+|HOOK_TESTS_[A-Z0-9_]+)' "${reads[@]}"
    grep -ohE '\$\{[A-Z][A-Z0-9_]*(:-|-|:\+|\+)' "${reads[@]}" | sed -E 's/^\$\{//; s/(:-|-|:\+|\+)$//'; } | sort -u)"
  uncleared=""; to_plant="$cleared"
  for n in $read_names; do
    case " $may_keep " in *" $n "*) continue ;; esac
    grep -qx "$n" <<< "$cleared" || { uncleared="$uncleared $n"; to_plant="$to_plant
$n"; }
  done
  [ -n "$cleared" ] && [ -z "$uncleared" ] && ok || bad "every setting the tool and the runner read from outside is cleared at the suite's top, or named as one it may keep" "not cleared:$uncleared"

  O="$WORK/outside"; D="$O/decoy"; mkdir -p "$D"
  printf 'kept\n' > "$D/kept.txt"
  git -C "$D" init -q && git -C "$D" add kept.txt
  planted=()
  for n in $to_plant; do
    case "$n" in
      GIT_DIR) planted+=("GIT_DIR=$D/.git") ;;
      GIT_INDEX_FILE) planted+=("GIT_INDEX_FILE=$D/.git/index") ;;
      *) printf "the night's %s\n" "$n" > "$O/$n"; planted+=("$n=$O/$n") ;;
    esac
  done
  # Every name and byte outside, the decoy's index among them: a file written, staged, made or
  # appended to there changes this.
  snap(){ find "$O" -print | sort; find "$O" -type f -exec cksum {} + | sort; }
  before="$(snap)"
  nested="$(env "${planted[@]}" SHIFTED_CLOCK_SUITE_NESTED=1 bash "$DIR/test-shifted-clock.sh" 2>&1)"
  after="$(snap)"
  [ -s "$D/.git/index" ] && [ "$before" = "$after" ] && ok || bad "run with every setting it clears planted outside it, the suite left all of them as it found them" "changed: $(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | awk '/^[<>]/ && n++ < 20' | tr '\n' ' ')"
  has "... and passed there" "SUITE-RESULT passed=" "$nested"
  lacks "... with nothing failed" "FAIL:" "$nested"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
