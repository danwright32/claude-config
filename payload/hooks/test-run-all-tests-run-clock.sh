#!/usr/bin/env bash
# Tests that run-all-tests.sh times every suite, and its own progress, on one clock that a time
# preload cannot move (claude-config#4987).
#
# Under libfaketime the runner's bash read the real clock for its first ten seconds and the shifted
# clock after (bash answers libfaketime's getenv from its own variable table, which does not hold
# FAKETIME yet when bash first reads the time, and libfaketime keeps that answer for ten seconds).
# So the suites launched at once were recorded at a year, and every progress line said "8760h in".
# The runner now reads Linux's /proc/uptime, a file the preload does not touch, and the shell's
# SECONDS where there is none. HOOK_TESTS_RUN_CLOCK names a file read in its place, so here the
# clock is SET: each fixture suite moves it while it runs, as a year's jump did, and the runner
# must report exactly what the file says, never what the shell's own clock read.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$DIR/run-all-tests.sh"

. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [ "$2" = "ok" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
has() { case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "expected to contain [$2], got: ${3:0:3000}" ;; esac; }
# line_is <regex> <text>: 0 when one line of <text> matches <regex> whole.
line_is() { local l; while IFS= read -r l; do [[ "$l" =~ ^$1$ ]] && return 0; done <<< "$2"; return 1; }
has_line() { if grep -qxF -- "$2" <<< "$3"; then check "$1" ok; else check "$1" "expected the whole line [$2], got: ${3:0:3000}"; fi; }
lacks() { case "$3" in *"$2"*) check "$1" "expected NOT to contain [$2], got: ${3:0:3000}" ;; *) check "$1" ok ;; esac; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.run-clock.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$TMPROOT'" >&2; exit 2 ;; esac
trap 'rm -rf "$TMPROOT"' EXIT

# mk_moving <dir> <name> <clock file> <reading>: a suite that passes one check and, while it runs,
# sets the run's clock to <reading>, written as /proc/uptime writes it.
mk_moving() {
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\nprintf "%%s 5.00\\n" "%s" > "%s"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' "$4" "$3" > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
key() { printf '%s' "suites/test-$1.sh" | sed 's/%/%25/g; s#/#%2F#g'; }   # the runner's suite_key
# A run under CI exports its deadline to every runner started inside it, so a fixture's run has none
# unless FIX_DEADLINE gives it one.
run_fixture() { # run_fixture <root> <clock file>
  env -u HOOK_TESTS_BUDGET -u HOOK_TESTS_JOBS -u HOOK_TESTS_SUITE_SECONDS -u HOOK_TESTS_DEADLINE \
    -u GITHUB_ACTIONS ${FIX_DEADLINE:+"HOOK_TESTS_DEADLINE=$FIX_DEADLINE"} HOOK_TESTS_ROOT="$1" \
    HOOK_TESTS_TIMINGS="$1/store" HOOK_TESTS_RUN_CLOCK="$2" \
    HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 HOOK_TESTS_BUDGET=2 HOOK_TESTS_JOBS=1 \
    bash "$RUNNER" "$1/suites" 2>&1
}

# ---- one suite, during which the fixture sets the run's clock 7 seconds on (set, not measured) ----
R="$TMPROOT/seven"; C="$R/clock"; mkdir -p "$R"
printf '1000.50 5.00\n' > "$C"
mk_moving "$R/suites" alpha "$C" 1007.20
out="$(run_fixture "$R" "$C")"; code=$?
check "a run whose suite passes exits 0" "$([ "$code" -eq 0 ] && echo ok || echo "exit $code: ${out:0:2000}")"
check "the suite is reported at the seconds the run's clock moved while it ran" \
  "$(line_is '  ok +test-alpha\.sh .*\(7s\)' "$out" && echo ok || echo "${out:0:2000}")"
check "... and recorded at them, so the next run's order is dealt from them" \
  "$(rec="$(cat "$R/store/$(key alpha)" 2>/dev/null)"; [ "${rec%% *}" = 7 ] && echo ok || echo "record reads '$rec'")"
has "its progress line counts from the run's start on the same clock" "1 of 1 suite(s) finished, 7s in, test-alpha.sh exited 0" "$out"

# ---- a suite during which the clock moves a year: reported at exactly that ----
# What the shifted run met, a year between a suite's two readings, SET on the run's clock: the report
# gives the reading the clock gave, so what the cost ceiling and the record are fed is the run
# clock's difference and nothing else's.
R="$TMPROOT/year"; C="$R/clock"; mkdir -p "$R"
printf '200.00 5.00\n' > "$C"
mk_moving "$R/suites" beta "$C" 31536200.00
out="$(run_fixture "$R" "$C")"
check "a suite the clock moved a year during is reported at that reading" \
  "$(line_is '  ok +test-beta\.sh .*\(31536000s\)' "$out" && echo ok || echo "${out:0:2000}")"

# ---- the clock is chosen once: a reading that fails mid run is said, never taken from SECONDS ----
# The run starts on a clock reading 0, so a suite's end read from SECONDS instead would come out as a
# plausible few seconds, a time from two clocks; the suite here leaves the clock unreadable.
R="$TMPROOT/lost"; C="$R/clock"; mkdir -p "$R"
printf '0.50 5.00\n' > "$C"
mk_moving "$R/suites" epsilon "$C" gone
out="$(run_fixture "$R" "$C")"
check "a suite whose end the run clock could not read is reported as not measured" \
  "$(line_is '  ok +test-epsilon\.sh .*\(not measured\)' "$out" && echo ok || echo "${out:0:2000}")"
has "... and the run says the clock could not be read, naming it" "the run clock, $C, could not be read" "$out"
check "... and records no time for it" "$([ ! -e "$R/store/$(key epsilon)" ] && echo ok || echo "record reads '$(cat "$R/store/$(key epsilon)")'")"

# ---- a lock wait has nothing to come off when the suite was not measured ----
# The time a suite says it waited on another run's lock is taken off its own, and with no reading
# there is nothing to take it from: the suite stays not measured, never a negative record.
R="$TMPROOT/lost-wait"; C="$R/clock"; mkdir -p "$R/suites"
printf '0.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\necho "SUITE-LOCK-WAITED 3"\nprintf "gone 5.00\\n" > "%s"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' "$C" > "$R/suites/test-eta.sh"
chmod +x "$R/suites/test-eta.sh"
out="$(run_fixture "$R" "$C")"
check "a suite that waited on a lock and whose end the clock could not read is not measured" \
  "$(line_is '  ok +test-eta\.sh .*\(not measured\)' "$out" && echo ok || echo "${out:0:2000}")"
check "... with no record, never the wait taken off nothing" "$([ ! -e "$R/store/$(key eta)" ] && echo ok || echo "record reads '$(cat "$R/store/$(key eta)")'")"
lacks "... and no comparison made on an empty reading" "integer expression" "$out"

# ---- a recheck the run clock cannot time is unmeasured, never a timeout ----
# A failed suite is run once more, held to a limit on the run clock. With the clock unreadable before
# it would start, it is not started; with a reading failing while it runs, it is stopped and said to
# be stopped for that, never for running past its allowance, which nothing measured. The second
# stand in's recheck hangs until it is stopped, so only the runner's own stop ends it.
R="$TMPROOT/recheck-unread"; C="$R/clock"; mkdir -p "$R/suites"
printf '10.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\nprintf "gone 5.00\\n" > "%s"\necho "FAIL: theta failed"\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-theta.sh"
chmod +x "$R/suites/test-theta.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
has "a failed suite is not rechecked when the run clock cannot be read before the recheck" \
  "not rechecked: the run clock could not be read, so the recheck's wait could not be timed" "$out"
lacks "... and is never said to have timed out" "timed out after" "$out"
lacks "... nor said to have a deadline it could not keep, when the run has none" "deadline" "$out"
printf '10.50 5.00\n' > "$C"
out="$(FIX_DEADLINE=$(( $(date +%s) + 86400 )) HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
has "under a deadline, a failed suite the run clock cannot time is not rechecked, for the same reason" \
  "not rechecked: the run clock could not be read, so the recheck's wait could not be timed" "$out"
has "... nor the deadline kept" ", nor the deadline in HOOK_TESTS_DEADLINE kept" "$out"
R="$TMPROOT/recheck-lost"; C="$R/clock"; mkdir -p "$R/suites"
printf '10.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\nif [ "${HOOK_TESTS_FLAKE_RECHECK:-}" = 0 ]; then printf "gone 5.00\\n" > "%s"; exec sleep 300; fi\necho "FAIL: iota failed"\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-iota.sh"
chmod +x "$R/suites/test-iota.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
has "a recheck whose run clock fails while it runs is stopped for that" \
  "recheck stopped: the run clock could not be read while it ran, so how long it ran is not measured" "$out"
lacks "... and is never said to have timed out" "timed out after" "$out"
check "... and its progress line says how long it ran in words, once" \
  "$(line_is 'run-all-tests progress: flake recheck 1 stopped, .* in, [^ ]*test-iota\.sh still running after a time the run clock could not read' "$out" && echo ok || echo "${out:0:3000}")"

# ---- each line saying how long a recheck ran says it once, read or not ----
# A recheck the fixture moves the clock on while it hangs runs past its allowance and is stopped
# (the seconds here are the fixture's settings, not measured).
R="$TMPROOT/recheck-long"; C="$R/clock"; mkdir -p "$R/suites"
printf '10.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\nif [ "${HOOK_TESTS_FLAKE_RECHECK:-}" = 0 ]; then printf "210.50 5.00\\n" > "%s"; exec sleep 300; fi\necho "FAIL: nu failed"\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-nu.sh"
chmod +x "$R/suites/test-nu.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
has "a recheck past its allowance is said to have timed out after the time it ran, once" \
  "(recheck timed out after 200s, its allowance of 60s)" "$out"
check "... and its progress line says the same time, once" \
  "$(line_is 'run-all-tests progress: flake recheck 1 stopped, .* in, [^ ]*test-nu\.sh still running after 200s' "$out" && echo ok || echo "${out:0:3000}")"
# The same recheck under a deadline that leaves it less than its allowance is stopped for that.
printf '10.50 5.00\n' > "$C"
out="$(FIX_DEADLINE=$(( $(date +%s) + 170 )) HOOK_TESTS_DEADLINE_RESERVE=120 HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
has "a recheck stopped for the run's deadline is said to have run the time it ran, once" \
  "(recheck stopped after 200s, so this report is printed before the deadline in HOOK_TESTS_DEADLINE)" "$out"
# A recheck the fixture moves the clock on a few seconds while it runs, and then fails.
R="$TMPROOT/recheck-ends"; C="$R/clock"; mkdir -p "$R/suites"
printf '10.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\nif [ "${HOOK_TESTS_FLAKE_RECHECK:-}" = 0 ]; then printf "13.50 5.00\\n" > "%s"; exit 1; fi\necho "FAIL: omicron failed"\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-omicron.sh"
chmod +x "$R/suites/test-omicron.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
check "a recheck that ends is said to have run the time it ran, once" \
  "$(line_is 'run-all-tests progress: flake recheck 1 ended, .* in, [^ ]*test-omicron\.sh exited 1 after 3s' "$out" && echo ok || echo "${out:0:3000}")"
# A recheck whose end the clock cannot read. Whether the runner sees it end or still running when
# the reading fails is a race; either way the line says the time was not read.
R="$TMPROOT/recheck-ends-unread"; C="$R/clock"; mkdir -p "$R/suites"
printf '10.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\nif [ "${HOOK_TESTS_FLAKE_RECHECK:-}" = 0 ]; then printf "gone 5.00\\n" > "%s"; exit 1; fi\necho "FAIL: pi failed"\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-pi.sh"
chmod +x "$R/suites/test-pi.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=1 run_fixture "$R" "$C")"
check "a recheck whose end the clock cannot read is said to have run a time not read, once" \
  "$(line_is 'run-all-tests progress: flake recheck 1 (ended|stopped), .* in, [^ ]*test-pi\.sh (exited 1|still running) after a time the run clock could not read' "$out" && echo ok || echo "${out:0:3000}")"

# ---- a suite stopped at its own wall clock is named with how long it really ran ----
# Its record has the lock wait taken off; the line naming it says how long after it started it was
# stopped, which is the whole time, wait included.
R="$TMPROOT/stopped"; C="$R/clock"; mkdir -p "$R/suites"
printf '1000.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\necho "SUITE-LOCK-WAITED 3"\nprintf "1010.50 5.00\\n" > "%s"\necho "FAIL: test-zeta.sh ran past its own wall clock of 1200s and was stopped (SUITE_WALL_TIMEOUT)."\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-zeta.sh"
chmod +x "$R/suites/test-zeta.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=0 run_fixture "$R" "$C")"
has_line "a stopped suite is named with the whole time since it started, its lock wait included, once" \
  "run-all-tests: STOPPED test-zeta.sh ran past its own wall clock of 1200s and was stopped after it ran for 10s. Named now, while other suites may still be running; its verdict is printed with the rest." "$out"
R="$TMPROOT/stopped-unread"; C="$R/clock"; mkdir -p "$R/suites"
printf '1000.50 5.00\n' > "$C"
printf '#!/usr/bin/env bash\nprintf "gone 5.00\\n" > "%s"\necho "FAIL: test-kappa.sh ran past its own wall clock of 1200s and was stopped (SUITE_WALL_TIMEOUT)."\nprintf "SUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$C" > "$R/suites/test-kappa.sh"
chmod +x "$R/suites/test-kappa.sh"
out="$(HOOK_TESTS_FLAKE_RECHECK=0 run_fixture "$R" "$C")"
has_line "a stopped suite whose end the run clock could not read is named, with its time said to be unread" \
  "run-all-tests: STOPPED test-kappa.sh ran past its own wall clock of 1200s and was stopped after it ran for a time the run clock could not read. Named now, while other suites may still be running; its verdict is printed with the rest." "$out"

# ---- a clock file that cannot be read, or holds no time, is refused before any suite runs ----
R="$TMPROOT/missing"; mkdir -p "$R"
mk_moving "$R/suites" gamma "$R/unused" 1.00
out="$(run_fixture "$R" "$R/no-such-clock")"; code=$?
check "a clock file that cannot be read is refused, exit 1" "$([ "$code" -eq 1 ] && echo ok || echo "exit $code: ${out:0:2000}")"
has "... naming the setting and the file" "HOOK_TESTS_RUN_CLOCK='$R/no-such-clock'" "$out"
lacks "... and running no suite" "test-gamma.sh" "$out"
R="$TMPROOT/garbled"; mkdir -p "$R"; printf 'soon\n' > "$R/clock"
mk_moving "$R/suites" delta "$R/unused" 1.00
out="$(run_fixture "$R" "$R/clock")"; code=$?
check "a clock file holding no reading is refused, exit 1" "$([ "$code" -eq 1 ] && echo ok || echo "exit $code: ${out:0:2000}")"
has "... saying what it held" "holds 'soon'" "$out"

# ---- where the system has one, the default is /proc/uptime, and it moves with the time ----
if [ -r /proc/uptime ]; then
  R="$TMPROOT/uptime"; mkdir -p "$R/suites"
  printf '#!/usr/bin/env bash\nsleep 2\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' > "$R/suites/test-sleeper.sh"
  out="$(env -u HOOK_TESTS_RUN_CLOCK -u HOOK_TESTS_SUITE_SECONDS -u HOOK_TESTS_BUDGET -u HOOK_TESTS_JOBS \
    HOOK_TESTS_ROOT="$R" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 HOOK_TESTS_BUDGET=2 \
    HOOK_TESTS_JOBS=1 bash "$RUNNER" "$R/suites" 2>&1)"
  check "a suite that sleeps two seconds reads two or three on /proc/uptime" \
    "$(line_is '  ok +test-sleeper\.sh .*\((2|3)s\)' "$out" && echo ok || echo "${out:0:2000}")"
else
  echo "SUITE-PART-UNMEASURED the default clock: this system has no /proc/uptime, so the runner times suites by the shell's SECONDS here"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
