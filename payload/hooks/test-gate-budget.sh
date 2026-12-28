#!/usr/bin/env bash
# Suite for lib/gate-budget.sh (claude-config#4715): a run that answers is passed on as it
# answered, a run still going at the stop is ended with everything it started and refused in the
# gate's words, and the stop comes at the moment counted from the shell's own start. And a gate
# killed outright has its run ended by its timer (claude-config#4359).
#
# The library is driven by a stand in for a gate, written below, whose run holds a child process
# open on a file. Four cases reach the stop by the clock the library itself reads: one sets the
# shell's clock past the stop before the run starts, so the stop is due at once, one lets two
# real seconds pass, and two let three pass with the run's start or the date slowed
# (claude-config#5819). Those three are the only cases here that wait on time and that run the
# timer's own wait to its moment. Every other stop is brought by a file or a signal.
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
if ! cp "${LIB%/*}/own-group.sh" "$WORK/own-group.sh"; then
  echo "FAIL: ${LIB%/*}/own-group.sh could not be copied beside the library under test, so every case would run a gate with no stop of its own."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1200}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1200}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

bare_loaded="$(cd "$WORK" && PATH=/usr/bin:/bin /bin/bash -c '. gate-budget.sh; declare -F og_start og_wait og_said og_restore >/dev/null && echo loaded' 2>&1)"
check_eq "#5163 sourced by a bare file name from its own folder, the library still loads lib/own-group.sh beside it" "loaded" "$bare_loaded"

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
. "${BASH_SOURCE[0]%/*}/gate-budget.sh" || exit 9
gb_test_settings STAND_IN
told_to_end() { : > "$W/told-to-end"; }
if [ -n "${D_SLOW_START:-}" ]; then
  eval "og__start_now$(declare -f og_start | sed '1s/^og_start//')"
  og_start() { /bin/sleep "$D_SLOW_START"; og__start_now "$@"; }
fi
[ -z "${D_ON_SIGNAL:-}" ] || GB_ON_SIGNAL=told_to_end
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
    numbers) gb_left; echo "budget=$GB_BUDGET left=$GB_LEFT when=$GB_STOP_WHEN"; exit 0 ;;
    bash-said-moved|bash-said-unmoved)
      perl -e 'print getppid(), "\n"' > "$W/me"; read -r me < "$W/me"
      printf '%s: child setpgid (%s to %s): Operation not permitted\n' "$0" "$me" "$me" >> "$GB_DIR/start"
      [ "$D_MODE" = bash-said-moved ] && printf '%s\n' "$me" > "$GB_DIR/start.led"
      [ "$D_MODE" = bash-said-unmoved ] && echo "the run's own line" >&2
      exit 0 ;;
    run-said-alike)
      perl -e 'print getppid(), "\n"' > "$W/me"; read -r me < "$W/me"
      printf '%s: child setpgid (%s to %s): Operation not permitted\n' "$0" "$me" "$me" >&2
      exit 0 ;;
    first-step) : > "$W/ran"; echo "the run's first step was taken" >&2; exit 0 ;;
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
unset HOOK_TESTS_RUNNING STAND_IN_BUDGET_SECONDS STAND_IN_STOP_WHEN D_SECONDS D_STOP D_LIMIT D_BUDGET 2>/dev/null || true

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

# 2a. A stop whose file is already there when the gate starts (claude-config#5441): the run is
#     never started, so its outcome does not hang on how soon the timer starts and signals. The
#     run's first step writes a file, and before this the run always started ahead of its timer.
fresh 3a
: > "$W/stop-now"
out="$(HOOK_TESTS_RUNNING=1 STAND_IN_STOP_WHEN="$W/stop-now" D_MODE=first-step bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "#5441 a gate whose stop file is already there refuses" "2" "$rc"
[ ! -e "$W/ran" ] && ok || bad "#5441 without taking its run's first step"
check "#5441 in the gate's words, as a stop" "AT STOP: stand-in-gate.sh stopped itself" "$out"
check "#5441 naming where it was" "while it was starting its run" "$out"
check_not "#5441 and with nothing the run would have printed" "first step was taken" "$out"
check_eq "#5441 and the folder its output would have gone through is removed" "0" "$(left_behind)"
fresh 3b
out="$(STAND_IN_STOP_WHEN="$W/hold" D_MODE=first-step bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "#5441 control: without the test marker the same file stops nothing, and the run answers" "0" "$rc"
[ -e "$W/ran" ] && ok || bad "#5441 control: and its first step is taken"

# 3. The stop by the clock. First two real seconds in, which runs the timer's own wait to the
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

fresh 4c
out="$(D_MODE=held D_STOP=3 D_SLOW_START=1 bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "#5819 a run whose start took a second, still going at its stop of 3, is refused" "2" "$rc"
waited=""; [[ "$out" =~ stopped\ itself\ ([0-9]+)s\ after\ it\ started ]] && waited="${BASH_REMATCH[1]}"
if [ -n "$waited" ] && [ "$waited" -ge 3 ] && [ "$waited" -lt "$HANG_S" ]; then ok
else bad "#5819 a second spent starting the run does not bring the stop forward (said '${waited:-nothing}', the stop is at 3)"; fi
child="$(pid_of child)"
if [ -z "$child" ] || hang_wait 'gone "$child"'; then ok; else bad "#5819 the held step is ended there too (pid $child)"; fi
rm -f "$W/hold" "$W/keep"
fresh 4d
mkdir -p "$W/bin"
cat > "$W/bin/date" <<'STALE'
#!/bin/sh
t="$(/bin/date "$@")" || exit 1
if [ -e "$W/date-asked" ]; then : > "$W/date-asked-again"; else : > "$W/date-asked"; /bin/sleep 1.1; fi
printf '%s\n' "$t"
STALE
chmod +x "$W/bin/date"
out="$(PATH="$W/bin:$PATH" D_MODE=held D_STOP=3 bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "#5819 a run whose date answered a second late, still going at its stop of 3, is refused" "2" "$rc"
waited=""; [[ "$out" =~ stopped\ itself\ ([0-9]+)s\ after\ it\ started ]] && waited="${BASH_REMATCH[1]}"
if [ -n "$waited" ] && [ "$waited" -ge 3 ] && [ "$waited" -lt "$HANG_S" ]; then ok
else bad "#5819 a date a second old when it arrives does not bring the stop forward (said '${waited:-nothing}', the stop is at 3)"; fi
[ -e "$W/date-asked-again" ] && ok || bad "#5819 a date that arrived in a later second of the shell's clock than it was asked in is asked for again"
child="$(pid_of child)"
if [ -z "$child" ] || hang_wait 'gone "$child"'; then ok; else bad "#5819 the held step is ended there too (pid $child)"; fi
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
[ ! -e "$W/told-to-end" ] && ok || bad "a gate that names no function for a signal has none called"

# 5a. A gate may name a function of its own for that case (claude-config#5147): its stop function
#     is never called there, so what only that function cleared would stay. The name is the
#     gate's to set after it has loaded the library, never the environment's.
fresh 6a
D_ON_SIGNAL=1 D_MODE=held D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 bash "$WORK/drive.sh" > "$W/out" 2>&1 &
gate=$!
hang_wait '[ -s "$W/child.pid" ]' || bad "the stand in's run reached its held step (5a)"
kill -TERM "$gate" 2>/dev/null
wait "$gate" 2>/dev/null; rc=$?
check_eq "a gate told to end, with a function named for that, is still a refusal" "2" "$rc"
[ -e "$W/told-to-end" ] && ok || bad "the function a gate names for a signal is called when its shell is told to end"
[ ! -e "$W/at-stop-called" ] && ok || bad "and its stop function is not: no stop came"
child="$(pid_of child)"
if [ -n "$child" ] && hang_wait 'gone "$child"'; then ok; else bad "and the step its run held is ended first (pid '${child:-none}')"; fi
rm -f "$W/hold" "$W/keep"
fresh 6b
GB_ON_SIGNAL=told_to_end D_MODE=held D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 bash "$WORK/drive.sh" > "$W/out" 2>&1 &
gate=$!
hang_wait '[ -s "$W/child.pid" ]' || bad "the stand in's run reached its held step (5a, from the environment)"
kill -TERM "$gate" 2>/dev/null
wait "$gate" 2>/dev/null; rc=$?
check_eq "a gate told to end with that name set only in its environment is a refusal" "2" "$rc"
[ ! -e "$W/told-to-end" ] && ok || bad "a function named only in the environment is not called"
rm -f "$W/hold" "$W/keep"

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

# 8. A gate killed outright cannot end its run, so its timer does. The timer looks for its gate as
#    it waits, and once the gate has gone it ends the run as the stop would, and then itself. What
#    the run started under nohup goes on, as at the stop. The stop is set 1000 seconds off
#    (not measured), so nothing
#    here ends by the clock, and the suite waits on each process going, never on a length of time.
fresh 9
D_MODE=held D_STOP=1000 D_LIMIT=1200 D_BUDGET=900 bash "$WORK/drive.sh" > "$W/out" 2>&1 &
gate=$!
hang_wait '[ -s "$W/child.pid" ] && [ -s "$W/kept.pid" ]' || bad "the stand in's run reached its held step"
child="$(pid_of child)"; kept="$(pid_of kept)"
# The run's shell leads the group its held step is in.
run_shell="$(ps -o pgid= -p "${child:-0}" 2>/dev/null | tr -d ' ')"
timer="$(pgrep -P "$gate" -f 'USR1' 2>/dev/null)"; timer="${timer%%$'\n'*}"
kill -KILL "$gate" 2>/dev/null
wait "$gate" 2>/dev/null
left=""
if [ -n "$child" ] && hang_wait 'gone "$child"'; then ok
else bad "the step a killed gate's run was holding is ended by the gate's timer (pid '${child:-none}' is still running)"; left="$left $child"; fi
if [ -e "$W/hold" ] && [ ! -e "$W/gave-up" ]; then ok
else bad "and ended while it still held, not let go or given up at the hang ceiling"; fi
if [ -n "$run_shell" ] && [ "$run_shell" != "$gate" ] && hang_wait 'gone "$run_shell"'; then ok
else bad "and the run's own shell with it (pid '${run_shell:-none found}')"; left="$left $run_shell"; fi
if [ -n "$timer" ] && hang_wait 'gone "$timer"'; then ok
else bad "and the timer ends itself once it has done so (pid '${timer:-none found}')"; left="$left $timer"; fi
if [ -n "$kept" ] && kill -0 "$kept" 2>/dev/null; then ok
else bad "what the run started under nohup goes on past a killed gate (pid '${kept:-none}' is gone)"; fi
rm -f "$W/hold" "$W/keep"
if [ -n "$kept" ]; then hang_wait 'gone "$kept"' || bad "the nohup stand in ended once its file was removed"; fi
# A failed check above leaves its process to be ended here, by the process id it was watched
# under, so a red run leaves nothing going behind the suite.
for p in $left; do
  case "$p" in ''|*[!0-9]*|"$gate") continue ;; esac
  kill -KILL "$p" 2>/dev/null
done
# A gate killed outright cannot remove the folder its run's output went through.
rm -rf "$TMPDIR"/gate-budget.* 2>/dev/null

cat > "$WORK/one.sh" <<'ONE'
#!/usr/bin/env bash
GB_NAME=stand-in-gate.sh; GB_LIMIT=60; GB_STOP=45; GB_BUDGET=40
. "${BASH_SOURCE[0]%/*}/gate-budget.sh" || exit 9
quick() { :; }
never() { echo "AT STOP" >&2; }
gb_supervise quick never
ONE
starts="${GATE_BUDGET_STARTS:-300}"
case "$starts" in ''|*[!0-9]*) starts=300 ;; esac
i=0; : > "$WORK/many-said"
while [ "$i" -lt "$starts" ]; do bash "$WORK/one.sh" >/dev/null 2>> "$WORK/many-said"; i=$((i + 1)); done
said="$(cat "$WORK/many-said")"
check_eq "#5163 $starts starts of a run that answers at once put nothing on the gate's standard error" "" "$said"
fresh 10
out="$(D_MODE=bash-said-moved bash "$WORK/drive.sh" 2>&1)"; rc=$?
check_eq "#5163 a run whose start drew bash's line, once seen leading its group, answers as it answered" "0" "$rc"
check_eq "#5163 with nothing of that line on the gate's standard error" "" "$out"
fresh 11
out="$(D_MODE=bash-said-unmoved bash "$WORK/drive.sh" 2>&1)"
check "#5163 the same line, with the run never seen leading its group, is passed on" "child setpgid (" "$out"
check "#5163 before what the run itself said, as bash said it first" "child setpgid (" "${out%%$'\n'*}"
check_eq "#5163 and said once" "1" "$(grep -c "child setpgid (" <<< "$out")"
fresh 12
out="$(D_MODE=run-said-alike bash "$WORK/drive.sh" 2>&1)"
check "#5163 a line the run itself prints that reads like bash's is passed on word for word" "child setpgid (" "$out"
fresh 13
mkdir -p "$W/bin"
printf '#!/bin/sh\nd="$(/usr/bin/mktemp "$@")" || exit 1\nmkdir "$d/out" && printf "%%s\\n" "$d"\n' > "$W/bin/mktemp"
chmod +x "$W/bin/mktemp"
out="$(PATH="$W/bin:$PATH" D_MODE=pass bash "$WORK/drive.sh" 2>&1)"; rc=$?
check "#5163 what bash says when it cannot open the run's own output still reaches the gate" "/out: Is a directory" "$out"
check_not "#5163 and the run, which never started, said nothing" "said on out" "$out"
rm -rf "$TMPDIR"/gate-budget.* 2>/dev/null

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
