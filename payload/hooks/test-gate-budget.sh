#!/usr/bin/env bash
# Suite for lib/gate-budget.sh (claude-config#4715): a run that answers is passed on as it
# answered, a run still going at the stop is ended with everything it started and refused in the
# gate's words, and the stop comes at the moment counted from the shell's own start. And a gate
# that asks to says it is alive while its run goes on (claude-config#4359).
#
# The library is driven by a stand in for a gate, written below, whose run holds a child process
# open on a file. Two cases reach the stop by the clock the library itself reads: one sets the
# shell's clock past the stop before the run starts, so the stop is due at once, and one lets two
# real seconds pass, the only case here that waits on time and the only one that runs the timer's
# own sleep. Every other stop is brought by a file or a signal.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$DIR/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-gate-budget.XXXXXX")"
case "${WORK%/}" in
  ''|/|"${HOME%/}")
    echo "FAIL: $(basename "$0"): refusing to run: the throwaway directory came back as '$WORK'."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1 ;;
esac
trap 'rm -rf "$WORK"' EXIT

# GATE_BUDGET_UNDER_TEST names another copy of the library, for seeing a case fail on a copy
# changed by hand.
LIB="${GATE_BUDGET_UNDER_TEST:-$DIR/lib/gate-budget.sh}"
if [ ! -f "$LIB" ]; then
  echo "FAIL: $LIB is missing, so there is no library to test."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
cp "$LIB" "$WORK/gate-budget.sh"

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1200}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1200}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

# The stand in for a gate. Its numbers, its clock and what its run does come from the
# environment. W is the folder the run leaves its marks in: child.pid for the step it holds open,
# kept.pid for what it started under nohup, gave-up when the held step reached the hang ceiling.
cat > "$WORK/drive.sh" <<'DRIVE'
#!/usr/bin/env bash
set -uo pipefail
[ -n "${D_SECONDS:-}" ] && SECONDS="$D_SECONDS"
GB_NAME=stand-in-gate.sh
GB_LIMIT="${D_LIMIT:-60}"
GB_STOP="${D_STOP:-45}"
GB_BUDGET="${D_BUDGET:-40}"
GB_BEAT_EVERY="${D_BEAT:-0}"
. "${BASH_SOURCE[0]%/*}/gate-budget.sh" || exit 9
gb_test_settings STAND_IN
hold() {
  # The file is whole from the moment it is there, since a stop is asked for on its presence.
  /bin/bash -c 'echo $$ > "$1/child.new"; mv "$1/child.new" "$1/child.pid"
    t0=$SECONDS
    while [ -e "$1/hold" ] && [ $((SECONDS - t0)) -lt "$((${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done
    if [ -e "$1/hold" ]; then : > "$1/gave-up"; fi
    exit 0' hold "$W"
}
run() {
  case "$D_MODE" in
    pass) echo "said on out"; echo "said on err" >&2; exit 0 ;;
    refuse) echo "Refusing: the run's own refusal" >&2; exit 2 ;;
    held)
      gb_phase "holding a step that does not come back"
      ( nohup /bin/bash -c 'echo $$ > "$1/kept.pid"
          t0=$SECONDS
          while [ -e "$1/keep" ] && [ $((SECONDS - t0)) -lt "$((${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done' kept "$W" </dev/null >/dev/null 2>&1 & )
      echo "a line the run had printed" >&2
      hold
      exit 0 ;;
    refused-then-held)
      echo "Refusing: the run's own refusal" >&2
      gb_refused
      hold
      exit 2 ;;
    numbers) gb_left; echo "budget=$GB_BUDGET left=$GB_LEFT beat=$GB_BEAT_EVERY when=$GB_STOP_WHEN"; exit 0 ;;
  esac
  exit 7
}
at_stop() {
  : > "$W/at-stop-called"
  gb_run_printed
  echo "AT STOP: $GB_SAID" >&2
}
gb_supervise run at_stop
DRIVE

# What the stand in holds open gives up later than this suite stops looking, so a process that
# outlived its stop is still there to be found.
export FAKE_HANG_S="$HANG_S"
export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"
W=""
fresh(){ W="$WORK/w$1"; rm -rf "$W"; mkdir -p "$W"; : > "$W/hold"; : > "$W/keep"; export W; }
pid_of(){ cat "$W/$1.pid" 2>/dev/null; }
gone(){ ! kill -0 "$1" 2>/dev/null; }
left_behind(){ ls "$TMPDIR" 2>/dev/null | grep -c . ; }
unset HOOK_TESTS_RUNNING STAND_IN_BUDGET_SECONDS STAND_IN_STOP_WHEN STAND_IN_BEAT_SECONDS D_SECONDS D_STOP D_LIMIT D_BUDGET D_BEAT 2>/dev/null || true

# 1. A run that answers in time is passed on as it answered.
fresh 1
out="$(D_MODE=pass bash "$WORK/drive.sh" 2> "$W/err")"; rc=$?
check_eq "a run that passes is passed on with its exit code" "0" "$rc"
check_eq "and what it printed" "said on out" "$out"
check_eq "and what it said on standard error" "said on err" "$(cat "$W/err")"
check_eq "and the folder its output went through is removed" "0" "$(left_behind)"
fresh 2
out="$(D_MODE=refuse bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "a run that refuses is passed on with its exit code" "2" "$rc"
check_eq "and its own words, with nothing added" "Refusing: the run's own refusal" "$out"
[ ! -e "$W/at-stop-called" ] && ok || bad "a run that refused in time is not refused a second time at a stop"

# 2. The stop brought by a file, the suites' own way to it, once the run holds its step: the
#    step is ended with the run, and what the run started under nohup goes on.
fresh 3
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_STOP_WHEN="$W/child.pid" D_MODE=held bash "$WORK/drive.sh" 2>&1)"; rc=$?
gave_up=no; [ -e "$W/gave-up" ] && gave_up=yes
check_eq "a run still going at the stop is refused" "2" "$rc"
check_eq "at the stop, not when the held step gave up at the hang ceiling" "no" "$gave_up"
check "in the gate's words" "AT STOP: stand-in-gate.sh stopped itself" "$out"
check "naming the step" "while it was holding a step that does not come back" "$out"
check "and the stop inside the limit" "no later than 45s into the 60s Claude Code gives it" "$out"
check "with what the run had printed" "What the run of stand-in-gate.sh had printed before its stop:" "$out"
check "word for word" "a line the run had printed" "$out"
child="$(pid_of child)"
if [ -n "$child" ] && hang_wait 'gone "$child"'; then ok
else bad "the step the stopped run was holding is ended with it (pid '${child:-none}' is still running)"; fi
hang_wait '[ -s "$W/kept.pid" ]' || bad "what the run started under nohup wrote its process id"
kept="$(pid_of kept)"
if [ -n "$kept" ] && kill -0 "$kept" 2>/dev/null; then ok
else bad "what the run started under nohup goes on past the stop (pid '${kept:-none}' is gone)"; fi
rm -f "$W/hold" "$W/keep"
if [ -n "$kept" ]; then hang_wait 'gone "$kept"' || bad "the nohup stand in ended once its file was removed"; fi
check_eq "and the folder its output went through is removed" "0" "$(left_behind)"

# 3. The stop by the clock. First two real seconds in, which runs the timer's own sleep to the
#    moment it was given. Then with the shell's clock already at the stop when the run starts:
#    the stop is counted from the shell's start, so it is due at once, however long the gate took
#    to reach its run. Neither case says what the run had reached, which is this Mac's speed.
fresh 4
out="$(D_MODE=held D_STOP=2 bash "$WORK/drive.sh" 2>&1)"; rc=$?
gave_up=no; [ -e "$W/gave-up" ] && gave_up=yes
check_eq "a run still going two seconds in, with its stop at 2, is refused" "2" "$rc"
check_eq "by the clock, not when the held step gave up at the hang ceiling" "no" "$gave_up"
check "in the gate's words" "AT STOP: stand-in-gate.sh stopped itself" "$out"
check "and the stop inside the limit" "no later than 2s into the 60s Claude Code gives it" "$out"
waited=""; [[ "$out" =~ stopped\ itself\ ([0-9]+)s\ after\ it\ started ]] && waited="${BASH_REMATCH[1]}"
if [ -n "$waited" ] && [ "$waited" -ge 2 ] && [ "$waited" -lt "$HANG_S" ]; then ok
else bad "the stop comes at its second, not before it and not at the hang ceiling (said '${waited:-nothing}', the stop is at 2)"; fi
child="$(pid_of child)"
if [ -z "$child" ] || hang_wait 'gone "$child"'; then ok; else bad "the held step is ended there too (pid $child)"; fi
rm -f "$W/hold" "$W/keep"
fresh 4b
out="$(D_MODE=held D_SECONDS=1000 D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 bash "$WORK/drive.sh" 2>&1)"; rc=$?
gave_up=no; [ -e "$W/gave-up" ] && gave_up=yes
check_eq "a shell already at its stop when the run starts is refused" "2" "$rc"
check_eq "at once, not when the held step gave up at the hang ceiling" "no" "$gave_up"
[[ "$out" =~ stopped\ itself\ 1[0-9][0-9][0-9]s\ after\ it\ started ]] && ok || bad "saying how long the shell had run, on its own clock: ${out:0:400}"
child="$(pid_of child)"
if [ -z "$child" ] || hang_wait 'gone "$child"'; then ok; else bad "the held step is ended there too (pid $child)"; fi
rm -f "$W/hold" "$W/keep"

# 4. A run that had already refused when the stop came: its refusal is the one answer, and the
#    gate adds none of its own.
fresh 5
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_STOP_WHEN="$W/child.pid" D_MODE=refused-then-held bash "$WORK/drive.sh" 2>&1)"; rc=$?
gave_up=no; [ -e "$W/gave-up" ] && gave_up=yes
check_eq "a run stopped after it had refused is still a refusal" "2" "$rc"
check_eq "stopped while it held, not at the hang ceiling" "no" "$gave_up"
check_eq "and its refusal is the only one said" "Refusing: the run's own refusal" "$out"
[ ! -e "$W/at-stop-called" ] && ok || bad "the gate's refusal for the stop is not called over a refusal the run had made"
child="$(pid_of child)"
if [ -n "$child" ] && hang_wait 'gone "$child"'; then ok; else bad "what that run was still doing is ended (pid '${child:-none}')"; fi
rm -f "$W/hold" "$W/keep"

# 5. A polite stop of the gate's shell from outside ends the run and what it held, and refuses.
fresh 6
D_MODE=held D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 bash "$WORK/drive.sh" > "$W/out" 2>&1 &
gate=$!
hang_wait '[ -s "$W/child.pid" ]' || bad "the stand in's run reached its held step"
kill -TERM "$gate" 2>/dev/null
wait "$gate" 2>/dev/null; rc=$?
check_eq "a gate told to end is a refusal" "2" "$rc"
child="$(pid_of child)"
if [ -n "$child" ] && hang_wait 'gone "$child"'; then ok; else bad "and the step its run held is ended (pid '${child:-none}')"; fi
rm -f "$W/hold" "$W/keep"
check_eq "and the folder its output went through is removed" "0" "$(left_behind)"

# 6. No stop can be set up (no temporary folder): the run goes on in the gate's own shell, as it
#    did before the library, and the gate says what bounds it.
fresh 7
out="$(TMPDIR="$WORK/no-such-folder" D_MODE=refuse bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "a run that cannot be supervised still answers with its own code" "2" "$rc"
check "in its own words" "Refusing: the run's own refusal" "$out"
check "after the gate said its stop could not be set up" "stand-in-gate.sh: its own stop could not be set up" "$out"
check "and what bounds the run" "bounded only by the 60s Claude Code gives it" "$out"

# 7. The two settings for a suite are read only under the hooks' test marker, and the time for
#    waits can only be made shorter.
fresh 8
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_BUDGET_SECONDS=7 STAND_IN_STOP_WHEN="$W/never" D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "under the test marker a shorter time for waits is taken" "budget=7 " "$out"
check "and the file that brings the stop" "when=$W/never" "$out"
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_BUDGET_SECONDS=999 D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "a longer one is not" "budget=40 " "$out"
out="$(STAND_IN_BUDGET_SECONDS=7 STAND_IN_STOP_WHEN="$W/never" D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "without the marker neither is read" "budget=40 " "$out"
check "the file included" "when=" "$out"
check_not "the file included (its path)" "never" "$out"
out="$(D_SECONDS=1000 D_MODE=numbers D_STOP=2000 D_LIMIT=3000 bash "$WORK/drive.sh" 2>&1)"
check "a time for waits already gone leaves 0, never less" "left=0 " "$out"

# 8. A gate that asks for it says it is alive while its run goes on (claude-config#4359): a line
#    on the gate's own standard error, as the run goes and not when it ends, with the time gone
#    since the shell started, what the run is doing and when the gate answers at the latest. The
#    shell's clock is set 125 seconds on, so the time said is in minutes without a minute passing,
#    and the suite waits on the line being there, never on a length of time (L290).
BEAT_RE='^stand-in-gate\.sh: [0-9]+m( [0-9]+s)? so far\. It is holding a step that does not come back\. It answers no later than 16m 40s after it started\.$'
fresh 9
D_MODE=held D_SECONDS=125 D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 D_BEAT=1 bash "$WORK/drive.sh" > "$W/out" 2> "$W/err" &
gate=$!
if hang_wait 'grep -q -E "$BEAT_RE" "$W/err" 2>/dev/null'; then ok
else bad "#4359 a gate whose run is still going says so, with the time gone, the step and its latest answer (said: $(head -c 600 "$W/err" 2>/dev/null))"; fi
if kill -0 "$gate" 2>/dev/null && [ -e "$W/hold" ]; then ok
else bad "#4359 and says it while the run is still held, not once it has ended"; fi
said_min="$(sed -n -E 's/^stand-in-gate\.sh: ([0-9]+)m.*/\1/p' "$W/err" 2>/dev/null | head -1)"
if [ -n "$said_min" ] && [ "$said_min" -ge 2 ]; then ok
else bad "#4359 the time said is counted from the shell's own start (said '${said_min:-nothing}' minutes, the shell's clock began at 125s)"; fi
rm -f "$W/hold" "$W/keep"
wait "$gate" 2>/dev/null; rc=$?
check_eq "#4359 and the run's own answer is passed on once it comes" "0" "$rc"
check "#4359 with what the run printed" "a line the run had printed" "$(cat "$W/err")"
check_eq "#4359 and the folder its output went through is removed" "0" "$(left_behind)"
# Read through a pipe, which returns only once nothing holds it: what says the gate is alive does
# not outlive the gate (L235). The interval is one no quick run reaches, so nothing is added.
fresh 10
out="$(D_MODE=refuse D_BEAT=300 bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "#4359 a gate that would say it is alive still passes a refusal on" "2" "$rc"
check_eq "#4359 with nothing added to a run that answered before the first interval" "Refusing: the run's own refusal" "$out"
# A gate killed outright cannot stop what it started, so the line's writer ends by itself.
fresh 11
D_MODE=held D_SECONDS=125 D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 D_BEAT=1 bash "$WORK/drive.sh" > "$W/out" 2> "$W/err" &
gate=$!
hang_wait 'grep -q -E "$BEAT_RE" "$W/err" 2>/dev/null' || bad "#4359 the gate about to be killed said it was alive first"
beat="$(pgrep -P "$gate" -f 'so far' 2>/dev/null | head -1)"
timer_left="$(pgrep -P "$gate" -f 'USR1' 2>/dev/null | head -1)"
kill -KILL "$gate" 2>/dev/null
wait "$gate" 2>/dev/null
if [ -n "$beat" ] && hang_wait 'gone "$beat"'; then ok
else bad "#4359 what says a gate is alive ends by itself once the gate is killed (pid '${beat:-none found}')"; fi
# The gate's timer sleeps to its stop moment before it looks for its gate, so a gate killed
# outright leaves it asleep until then. It is ended here by the process id read while the gate
# was alive, so this case leaves nothing running behind the suite.
[ -n "$timer_left" ] && kill -KILL "$timer_left" 2>/dev/null
if [ -n "$timer_left" ] && hang_wait 'gone "$timer_left"'; then ok
else bad "#4359 the killed gate's timer was found and ended, so the case leaves no process behind (pid '${timer_left:-none found}')"; fi
child="$(pid_of child)"
rm -f "$W/hold" "$W/keep"
[ -n "$child" ] && { hang_wait 'gone "$child"' || kill -KILL "$child" 2>/dev/null; }
rm -rf "$TMPDIR"/gate-budget.* 2>/dev/null
# The interval a suite may ask for is read only under the hooks' test marker. There it may be any
# length, or 0 for no line at all, since the line decides nothing about a push; and it never makes
# a gate speak that did not ask to.
fresh 12
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_BEAT_SECONDS=1 D_BEAT=30 D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "#4359 under the test marker a suite's interval is taken" " beat=1 " "$out"
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_BEAT_SECONDS=0 D_BEAT=30 D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "#4359 and 0 there turns the line off" " beat=0 " "$out"
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_BEAT_SECONDS=soon D_BEAT=30 D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "#4359 one that is no whole number is not taken" " beat=30 " "$out"
out="$(STAND_IN_BEAT_SECONDS=1 D_BEAT=30 D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "#4359 without the marker it is not read" " beat=30 " "$out"
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_BEAT_SECONDS=1 D_MODE=numbers bash "$WORK/drive.sh" 2>&1)"
check "#4359 and a gate that set no interval is given none" " beat=0 " "$out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
