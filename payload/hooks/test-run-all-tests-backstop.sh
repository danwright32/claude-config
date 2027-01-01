#!/usr/bin/env bash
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
check() { if [ "$2" = "ok" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has() { case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "expected to contain [$2], got: ${3:0:600}" ;; esac; }
lacks() { case "$3" in *"$2"*) check "$1" "expected NOT to contain [$2], got: ${3:0:600}" ;; *) check "$1" ok ;; esac; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.backstop.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$TMPROOT'" >&2; exit 2 ;; esac
trap 'rm -rf "$TMPROOT"' EXIT
. "$DIR/lib/fixture-runner-home.sh" && fixture_runner_home "$TMPROOT/fixture-home" || {
  echo "test-run-all-tests-backstop: the fixture runs could not be given a config folder of their own, so nothing was tested" >&2
  exit 2
}

mk_hanging() {
  mkdir -p "$1"
  {
    printf '#!/usr/bin/env bash\n'
    printf '# %s\n' "$(printf 'pad%.0s' $(seq 1 400))"
    printf '. "%s/lib/hang-wait.sh"\n' "$DIR"
    if [ "${5:-}" = arm ]; then
      printf 'rec="${SUITE_WALL_RECORD:-}"\n'
      printf '. "%s/lib/suite-deadline.sh" && SUITE_WALL_POLL=0.2 SUITE_WALL_TIMEOUT=900 suite_deadline_arm\n' "$DIR"
      printf "hang_wait '[ -s \"\$rec\" ]'\n"
    fi
    [ -z "${6:-}" ] || printf 'echo "%s"\n' "$6"
    printf 'printf "half a line"\n'
    printf 'printf "5000.00 5.00\\n" > "%s"\n' "$3"
    printf "hang_wait '[ -e \"%s.never\" ]'\n" "$4"
    printf ': > "%s"\n' "$4"
    printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
  } > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
mk_quick() {
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\n: > "%s"\nprintf "SUITE-RESULT passed=1 failed=0\\n"\n' "$3" > "$1/test-$2.sh"
  chmod +x "$1/test-$2.sh"
}
run_fixture() {
  local root="$1" clock="$2"; shift 2
  exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV or exit 127' env -u HOOK_TESTS_BUDGET -u HOOK_TESTS_JOBS -u HOOK_TESTS_SUITE_SECONDS -u HOOK_TESTS_DEADLINE \
    -u HOOK_TESTS_DEADLINE_RESERVE -u HOOK_TESTS_NOW -u HOOK_TESTS_JOB_STARTED -u HOOK_TESTS_RESULTS \
    -u HOOK_TESTS_BACKSTOP_RESERVE -u HOOK_TESTS_BACKSTOP_POLL -u HOOK_TESTS_BACKSTOP_PIDFILE \
    -u GITHUB_ACTIONS -u GITHUB_WORKFLOW_REF -u GITHUB_JOB -u GITHUB_WORKSPACE \
    HOOK_TESTS_ROOT="$root" HOOK_TESTS_TIMINGS="$root/store" HOOK_TESTS_RUN_CLOCK="$clock" \
    HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 HOOK_TESTS_BUDGET=1 HOOK_TESTS_JOBS=1 \
    HOOK_TESTS_BACKSTOP_POLL=0.2 SUITE_HANG_SECONDS=30 HOOK_TESTS_FLAKE_RECHECK=1 "$@" bash "$RUNNER" "$root/suites" 2>&1
}

R="$TMPROOT/stop"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_hanging "$R/suites" hangs "$C" "$R/hangs-finished"
mk_quick "$R/suites" quick "$R/quick-ran"
mkdir -p "$R/results/run-work"; : > "$R/results/run-work/an-earlier-run.lane"
out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150 \
  HOOK_TESTS_BACKSTOP_PIDFILE="$R/backstop.pid" HOOK_TESTS_RESULTS="$R/results")"; code=$?
check "an earlier run's records are gone from run-work, so none reads as this run's" "$([ ! -e "$R/results/run-work/an-earlier-run.lane" ] && echo ok || echo "it is still there")"
grep -q '^STOPPED BY THE RUN: test-quick.sh was not started' "$R"/results/*test-quick.sh.out 2>/dev/null \
  && check "a suite never started keeps its own output saying so" ok \
  || check "a suite never started keeps its own output saying so" "results: $(ls "$R/results" 2>/dev/null | tr '\n' ' ')"
check "a run whose suite the backstop stopped fails" "$([ "$code" -eq 1 ] && echo ok || echo "exit $code: ${out:0:2000}")"
has "the run says when its backstop will stop what is still running" "run-all-tests: the backstop stops every suite still running 150s before the deadline in HOOK_TESTS_DEADLINE" "$out"
has "the backstop names the suite still running" "run-all-tests: BACKSTOP: test-hangs.sh was still running 150s before the deadline in HOOK_TESTS_DEADLINE, so it was stopped" "$out"
check "... and stopped it before it finished its work" "$([ ! -e "$R/hangs-finished" ] && echo ok || echo "the fixture wrote its marker, so it ran to the end")"
has "... saying the suite armed no deadline of its own" "test-hangs.sh armed no wall clock of its own, so nothing else would have stopped it" "$out"
has "... and listing what it was running when stopped" "bash $R/suites/test-hangs.sh" "$out"
has "its FAIL line carries the reason in the suite's own output" "STOPPED BY THE RUN: test-hangs.sh was still running 150s before the deadline in HOOK_TESTS_DEADLINE" "$out"
check "#5892 and a suite the run stopped or never started is not recorded as having failed lately" \
  "$([ -d "$R/store" ] && [ -z "$(find "$R/store/.failed-lately" -type f 2>/dev/null)" ] && echo ok || echo "kept: $(ls -A "$R/store" "$R/store/.failed-lately" 2>&1 | tr '\n' ' ')")"
has "a suite the backstop stopped is not run again" "not rechecked: the run's backstop stopped it" "$out"
check "the suite waiting for a lane is not started once the backstop has fired" "$([ ! -e "$R/quick-ran" ] && echo ok || echo "test-quick.sh ran")"
has "... and is named as not started" "STOPPED BY THE RUN: test-quick.sh was not started, because the run's backstop had fired" "$out"
has "... and its FAIL line says it was never run, not that the backstop stopped it" "(not measured) (not run: the run's backstop had fired before it started)" "$out"
grep -q '^STOPPED BY THE RUN: test-hangs.sh was still running' "$R"/results/*test-hangs.sh.out 2>/dev/null \
  && check "the stop line starts a line of its own after a suite stopped halfway through a line" ok \
  || check "the stop line starts a line of its own after a suite stopped halfway through a line" "kept: $(cat "$R"/results/*test-hangs.sh.out 2>/dev/null)"
for f in '*.lane' '*.stopped' 'backstop.fired'; do
  compgen -G "$R/results/run-work/$f" > /dev/null && check "the run keeps its own record $f among the results before it removes its work folder" ok \
    || check "the run keeps its own record $f among the results before it removes its work folder" "results: $(ls -R "$R/results" 2>/dev/null | tr '\n' ' ')"
done
kept="$(cat "$R"/results/*test-hangs.sh.out 2>/dev/null)"
has "the stopped suite's output is kept with the reason in it" "STOPPED BY THE RUN: test-hangs.sh" "$kept"
bp="$(cat "$R/backstop.pid" 2>/dev/null)"
check "the backstop recorded its pid" "$(case "$bp" in (''|*[!0-9]*) echo "it recorded '$bp'" ;; (*) echo ok ;; esac)"
case "$bp" in ''|*[!0-9]*) ;; *) check "the backstop is gone once the run has ended" "$(kill -0 "$bp" 2>/dev/null && echo "pid $bp is still running" || echo ok)" ;; esac

REAL_SLEEP="$(command -v sleep)"; REAL_CAT="$(command -v cat)"
FROZEN="$TMPROOT/frozen-bin"; mkdir -p "$FROZEN"
cat > "$FROZEN/sleep" <<EOF
#!/bin/sh
backstop="\$("$REAL_CAT" "$TMPROOT/preload/backstop.pid" 2>/dev/null)"
case "\$PPID" in "\$backstop")
  printf 'FAKETIME=%s FAKETIME_DONT_FAKE_MONOTONIC=%s FAKE_UTIME=%s LD_PRELOAD=%s\n' "\${FAKETIME-unset}" "\${FAKETIME_DONT_FAKE_MONOTONIC-unset}" "\${FAKE_UTIME-unset}" "\${LD_PRELOAD-unset}" > "$TMPROOT/backstop-env"
  [ -z "\${FAKETIME:-}" ] || exec "$REAL_SLEEP" "\${FROZEN_SLEEP_S:-60}" ;;
esac
exec "$REAL_SLEEP" "\$@"
EOF
chmod +x "$FROZEN/sleep"
R="$TMPROOT/preload"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_hanging "$R/suites" hangs "$C" "$R/hangs-finished"
out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150 \
  HOOK_TESTS_BACKSTOP_PIDFILE="$R/backstop.pid" PATH="$FROZEN:$PATH" FAKETIME=-1d FAKETIME_DONT_FAKE_MONOTONIC=1 FAKE_UTIME=1)"; code=$?
has "under the shifted clock's settings, whose sleep in the backstop never returns, the backstop still stops the suite" "run-all-tests: BACKSTOP: test-hangs.sh was still running" "$out"
check "... before it finished its work" "$([ ! -e "$R/hangs-finished" ] && echo ok || echo "the fixture wrote its marker, so the backstop never fired")"
has "... because the backstop runs with none of the shifted clock's settings" "FAKETIME=unset FAKETIME_DONT_FAKE_MONOTONIC=unset FAKE_UTIME=unset LD_PRELOAD=unset" "$(cat "$TMPROOT/backstop-env" 2>/dev/null)"

. "$DIR/lib/hang-wait.sh"
for sig in TERM INT; do
  R="$TMPROOT/signal-$sig"; C="$R/clock"; mkdir -p "$R"
  printf '100.00 5.00\n' > "$C"
  mk_hanging "$R/suites" hangs "$C" "$R/hangs-finished"
  set -m
  run_fixture "$R" "$C" HOOK_TESTS_RESULTS="$R/results" > "$R/out" 2>&1 &
  rp=$!
  set +m
  hang_wait 'grep -q 5000 "$C" 2>/dev/null || ! kill -0 "$rp" 2>/dev/null'
  kill -"$sig" "$rp" 2>/dev/null; wait "$rp" 2>/dev/null
  grep -q 'half a line' "$R"/results/*test-hangs.sh.out 2>/dev/null \
    && check "a run stopped by $sig before its backstop keeps the output so far of the suite it was running" ok \
    || check "a run stopped by $sig before its backstop keeps the output so far of the suite it was running" "results: $(ls -R "$R/results" 2>/dev/null | tr '\n' ' ') out: $(cat "$R/out")"
  has "... and says the suite had not finished" "test-hangs.sh had not finished when the run was stopped" "$(cat "$R/out")"
  compgen -G "$R/results/run-work/*.lane" > /dev/null && check "... and keeps its lane among the run's records" ok \
    || check "... and keeps its lane among the run's records" "results: $(ls -R "$R/results" 2>/dev/null | tr '\n' ' ')"
done

REAL_CP="$(command -v cp)"
FAILCP="$TMPROOT/fail-cp-bin"; mkdir -p "$FAILCP"
cat > "$FAILCP/cp" <<EOF
#!/bin/sh
case "\$*" in *run-work*) exit 1 ;; esac
exec "$REAL_CP" "\$@"
EOF
chmod +x "$FAILCP/cp"
R="$TMPROOT/failcp"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_quick "$R/suites" alone "$R/alone-ran"
out="$(run_fixture "$R" "$C" HOOK_TESTS_RESULTS="$R/results" PATH="$FAILCP:$PATH")"
has "a record of the run that could not be copied is named, never kept in silence" "could not be kept in $R/results/run-work:" "$out"

SLOWCAT="$TMPROOT/slow-cat-bin"; mkdir -p "$SLOWCAT"
cat > "$SLOWCAT/cat" <<EOF
#!/bin/sh
case "\$*" in *.stopped*) "$REAL_SLEEP" "\${SLOW_CAT_S:-2}" ;; esac
exec "$REAL_CAT" "\$@"
EOF
chmod +x "$SLOWCAT/cat"
R="$TMPROOT/race"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_hanging "$R/suites" hangs "$C" "$R/hangs-finished"
out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150 \
  HOOK_TESTS_RESULTS="$R/results" PATH="$SLOWCAT:$PATH")"
has "the backstop stops only the suite, never the lane's own work after it, so the stop line still reaches the kept output" \
  "STOPPED BY THE RUN: test-hangs.sh" "$(cat "$R"/results/*test-hangs.sh.out 2>/dev/null)"

R="$TMPROOT/recheck"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_hanging "$R/suites" hangs "$C" "$R/hangs-finished"
printf '#!/usr/bin/env bash\nprintf x >> "%s"\nprintf "FAIL: it fails\\nSUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$R/fails-ran" > "$R/suites/test-fails.sh"
chmod +x "$R/suites/test-fails.sh"
out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150 \
  HOOK_TESTS_BUDGET=2 HOOK_TESTS_JOBS=2 HOOK_TESTS_FLAKE_RECHECK=1)"
check "no flake recheck starts once the backstop has fired" "$([ "$(cat "$R/fails-ran" 2>/dev/null)" = x ] && echo ok || echo "test-fails.sh ran '$(cat "$R/fails-ran" 2>/dev/null)' times by mark: ${out:0:1500}")"
has "... and the suite not rechecked says why" "not rechecked: the run's backstop had fired" "$out"

R="$TMPROOT/note"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_hanging "$R/suites" hangs "$C" "$R/hangs-finished" plain "SUITE-UNMEASURED it has no tool"
mk_quick "$R/suites" quick "$R/quick-ran"
printf '#!/usr/bin/env bash\n# %s\nprintf "FAIL: it fails\\nSUITE-RESULT passed=0 failed=1\\n"\nexit 1\n' "$(printf 'pad%.0s' $(seq 1 900))" > "$R/suites/test-fails.sh"
chmod +x "$R/suites/test-fails.sh"
out="$(run_fixture "$R" "$C" CI=true GITHUB_ACTIONS=true HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150)"
raw="$(grep '^::error title=Suites failed::' <<< "$out")"
note="${raw#::error title=Suites failed::}"; note="${note//%0A/$'\n'}"
said="$(sed 1d <<< "$note" | sort | tr '\n' '|')"
want="test-fails.sh|test-hangs.sh STOPPED BY THE RUN|test-quick.sh NOT STARTED|"
check "a CI job's note marks the suite the backstop stopped and the one it never started, and leaves an ordinary failure plain" \
  "$([ "$said" = "$want" ] && echo ok || echo "the note says '$said': ${out:0:1500}")"
has "... and the runner's own last line still names all three as they were" "3 of 3 SUITES FAILED: test-fails.sh test-hangs.sh test-quick.sh"$'\n' "$out"$'\n'
. "$DIR/lib/suites-failed-note.sh"
for s in hangs quick; do
  line="$(grep "^test-$s.sh" <<< "$note")"
  read_back="$(suites_failed_entries "why"$'\n'"$line")"; code=$?
  check "the note's reader refuses what it says of test-$s.sh as no suite" "$([ "$code" -eq 1 ] && [ "$read_back" = "$line" ] && echo ok || echo "exit $code: $read_back")"
done
read_back="$(suites_failed_entries "why"$'\n'"$(grep '^test-fails.sh' <<< "$note")")"; code=$?
check "... and still reads the ordinary failure beside them as a suite" "$([ "$code $read_back" = "0 test-fails.sh" ] && echo ok || echo "exit $code: $read_back")"
judge_note() (
  . "$DIR/lib/merge-untouched-red.sh"
  head=abc1234; base=main; slug=acme/widget; note_read="$1"
  uc_cleanup() { :; }
  signin_or_unread() { printf 'unread'; }
  with_retries() { shift; "$@"; }
  failed_verdicts() { printf '{"url":"https://github.com/acme/widget/actions/runs/5100/job/611","result":"FAILURE","name":"suites part 2"}\n'; }
  ut_api_read() {
    case "$ut_q" in
      */check-runs/611/annotations*) ut_ans="$(jq -nc --arg t "$SUITES_FAILED_TITLE" --arg m "$note_read" '[{title: $t, message: $m}]')" ;;
      *) return 5 ;;
    esac
  }
  untouched_red; printf '%s %s' "$?" "$uc_why"
)
got="$(judge_note "$note")"
check "the merge helper stops at a job whose backstop fired, never going on to read whether the pull request touches its suites" \
  "$([ "$got" = "1 job suites part 2 of run 5100 is red for test-hangs.sh STOPPED BY THE RUN, which is not a suite" ] && echo ok || echo "it answered '$got'")"
got="$(judge_note "why"$'\n'"test-fails.sh")"
check "... and goes on past the note of a job red only for the ordinary failure" "$([ "$got" = "5 " ] && echo ok || echo "it answered '$got'")"

R="$TMPROOT/watched"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_hanging "$R/suites" watched "$C" "$R/watched-finished" arm
out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150)"
has "an armed suite still running is named" "run-all-tests: BACKSTOP: test-watched.sh was still running" "$out"
has "... with what its own wall clock's watchdog last read" "the watchdog of its own 900s wall clock last read the clock" "$out"
check "... and is stopped before it finished its work" "$([ ! -e "$R/watched-finished" ] && echo ok || echo "the fixture wrote its marker")"

R="$TMPROOT/none"; C="$R/clock"; mkdir -p "$R"
printf '100.00 5.00\n' > "$C"
mk_quick "$R/suites" alone "$R/alone-ran"
out="$(run_fixture "$R" "$C")"; code=$?
check "a run with no deadline passes" "$([ "$code" -eq 0 ] && echo ok || echo "exit $code: ${out:0:2000}")"
lacks "... and arms no backstop" "the backstop stops every suite" "$out"
out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000)"; code=$?
check "a run handed a deadline by the run around it passes" "$([ "$code" -eq 0 ] && echo ok || echo "exit $code: ${out:0:2000}")"
lacks "... and leaves the backstop to that run" "the backstop stops every suite" "$out"
lacks "... saying nothing of having none" "no backstop" "$out"

mkdir -p "$TMPROOT/runner-copy"; COPY="$(cd "$TMPROOT/runner-copy" && pwd)"
cp "$RUNNER" "$COPY/" && cp -RL "$DIR/lib" "$COPY/lib"
copy_run() {
  RUNNER="$COPY/run-all-tests.sh" run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=150
}
out="$(copy_run)"; code=$?
has "the control: a copy of the runner with its backstop's file promises one" "the backstop stops every suite still running 150s before" "$out"
{ printf 'run_clock() { return 1; }\n'; cat "$DIR/lib/run-backstop.sh"; } > "$COPY/lib/run-backstop.sh"
rm -f "$R/alone-ran"
out="$(copy_run)"; code=$?
lacks "#6109 a run whose backstop could not read the clock promises none" "the backstop stops every suite" "$out"
has "#6109 ... and says it has none, with the backstop's own reason" "run-all-tests: this run has no backstop, so nothing stops a suite before the deadline in HOOK_TESTS_DEADLINE: it could not read the run clock" "$out"
check "#6109 ... and still runs every suite, and passes" "$([ "$code" -eq 0 ] && [ -e "$R/alone-ran" ] && echo ok || echo "exit $code: ${out:0:2000}")"
printf 'exit 3\n' > "$COPY/lib/run-backstop.sh"
out="$(copy_run)"; code=$?
lacks "#6109 a run whose backstop ended without a word promises none" "the backstop stops every suite" "$out"
has "#6109 ... and says it ended before it was armed" "run-all-tests: this run has no backstop, so nothing stops a suite before the deadline in HOOK_TESTS_DEADLINE: it ended before it was armed, and gave no reason" "$out"
printf 'while kill -0 "$1" 2>/dev/null; do "%s" 0.2; done\n' "$REAL_SLEEP" > "$COPY/lib/run-backstop.sh"
QUICKNAP="$TMPROOT/quick-nap-bin"; mkdir -p "$QUICKNAP"
printf '#!/bin/sh\n[ "$1" = 0.1 ] || exec "%s" "$@"\n' "$REAL_SLEEP" > "$QUICKNAP/sleep"; chmod +x "$QUICKNAP/sleep"
out="$(PATH="$QUICKNAP:$PATH" copy_run)"; code=$?
lacks "#6109 a run whose backstop never says it is armed promises none" "the backstop stops every suite" "$out"
has "#6109 ... says so, and goes on rather than waiting for it" "the backstop had not said it was armed after 300 looks, so this run does not promise that a suite is stopped before" "$out"
check "#6109 ... and passes" "$([ "$code" -eq 0 ] && echo ok || echo "exit $code: ${out:0:2000}")"
rm -f "$COPY/lib/run-backstop.sh" "$R/alone-ran"
out="$(copy_run)"; code=$?
lacks "#6109 a run with no backstop file promises none" "the backstop stops every suite" "$out"
has "#6109 ... and names the missing file" "run-all-tests: this run has no backstop, so nothing stops a suite before the deadline in HOOK_TESTS_DEADLINE: $COPY/lib/run-backstop.sh is missing" "$out"
check "#6109 ... and still runs every suite, and passes" "$([ "$code" -eq 0 ] && [ -e "$R/alone-ran" ] && echo ok || echo "exit $code: ${out:0:2000}")"

out="$(run_fixture "$R" "$C" HOOK_TESTS_NOW=1000 HOOK_TESTS_DEADLINE=2000 HOOK_TESTS_BACKSTOP_RESERVE=soon)"; code=$?
check "a backstop reserve that is not a whole number is refused" "$([ "$code" -eq 1 ] && echo ok || echo "exit $code")"
has "... saying so" "HOOK_TESTS_BACKSTOP_RESERVE='soon' is not a whole number of seconds" "$out"

backstop_on() (
  export HOOK_TESTS_RUN_CLOCK="$1"; shift
  . "$DIR/lib/run-clock.sh"
  . "$DIR/lib/run-backstop.sh" "$@"
)
out="$(unset -f run_clock; . "$DIR/lib/run-backstop.sh" "$$" "$TMPROOT" 10 1 150 x x 2>&1)"; code=$?
check "lib/run-backstop.sh sourced where the run clock is not loaded keeps no backstop" "$([ "$code" -eq 2 ] && [ ! -e "$TMPROOT/backstop.fired" ] && echo ok || echo "exit $code")"
has "... saying so" "has not loaded lib/run-clock.sh" "$out"
out="$(backstop_on "$TMPROOT/no-such-clock" "$$" "$TMPROOT/no-such-work" 10 1 150 x x 2>&1)"; code=$?
check "lib/run-backstop.sh with no work folder keeps no backstop" "$([ "$code" -eq 2 ] && echo ok || echo "exit $code")"
has "... saying so" "the work folder '$TMPROOT/no-such-work' is not there" "$out"
W="$TMPROOT/gone-runner"; mkdir -p "$W"; printf '100.00 5.00\n' > "$W/clock"
sh -c 'exit 0' & gone=$!; wait "$gone"
out="$(backstop_on "$W/clock" "$gone" "$W" 0 0.1 150 x x 100 2>&1)"; code=$?
. "$DIR/lib/hang-wait.sh"
W2="$TMPROOT/late-start"; mkdir -p "$W2"; printf '5000.00 5.00\n' > "$W2/clock"
"$REAL_SLEEP" 300 & holder=$!
backstop_on "$W2/clock" "$holder" "$W2" 850 0.1 150 x x 950 > /dev/null 2>&1 &
late=$!
hang_wait '[ -e "$W2/backstop.fired" ] || ! kill -0 "$late" 2>/dev/null'
check "a backstop that starts after the run clock has moved past the firing time the runner set still fires" \
  "$([ -e "$W2/backstop.fired" ] && echo ok || echo "it did not fire: $(ls "$W2")")"
kill "$late" "$holder" 2>/dev/null; wait "$late" "$holder" 2>/dev/null
check "lib/run-backstop.sh whose runner has already ended stops nothing and ends" "$([ "$code" -eq 0 ] && [ ! -e "$W/backstop.fired" ] && echo ok || echo "exit $code, fired: $(ls "$W")")"
for bad_at in soon ""; do
  out="$(backstop_on "$W/clock" "$gone" "$W" 0 0.1 150 x x "$bad_at" 2>&1)"; code=$?
  check "lib/run-backstop.sh on a clock the runner shares, handed a firing time of '$bad_at', refuses rather than counting from its own start" \
    "$([ "$code" -eq 2 ] && [ ! -e "$W/backstop.fired" ] && echo ok || echo "exit $code: $out")"
  has "... naming the value" "the firing time '$bad_at'" "$out"
done

echo "  $pass passed, $fail failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
