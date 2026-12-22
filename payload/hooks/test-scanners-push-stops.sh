#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# --- the gate's watchdog is gone when its scanners finish, even when it could not act on a plain
#     kill (claude-config#1889). The watchdog is started in the background and, on a push whose
#     scanners finish in time, stopped straight after. A plain kill sent before the background job
#     has finished starting is caught by the handler the gate's EXIT trap installs, and is lost when
#     the job becomes perl (L240). Measured 2026-10-29 with a bare loop of that shape: 1 in 40
#     starts under the Mac's bash 3.2 and 2 in 80 under bash 5.3 outlived the kill. On Linux CI two
#     runs of this suite were cancelled with a gate and its watchdog both still alive and all of
#     that gate's scanners gone, which is the state this race leaves: the gate waits for the
#     watchdog to sleep out the whole budget, so the push takes its full budget and still passes.
#
#     A race cannot be hit on demand, so the case below makes the plain kill fail EVERY time: the
#     gate runs with the termination signal ignored, which its watchdog inherits. Only a kill that
#     cannot be caught or ignored ends it, so the gate must return in about a second rather than at
#     its budget, and a gate that relies on the plain kill is stopped by the call deadline instead.
R1889="$(mkrepo watchdogkill)"; add_scanner "$R1889" alpha 0; commit_all "$R1889"
_t0="$(date +%s)"
o1889="$( trap '' TERM
          SCANNERS_STATE_DIR="$TMPROOT/watchdog-state" SCANNERS_BUDGET_SECONDS=100 FIRE_DEADLINE=20 \
            fire "$R1889" "git push")"; c1889=$?
_took=$(( $(date +%s) - _t0 ))
# Well under the call deadline of 20, which is itself well under the budget of 100: a gate that
# waited for its watchdog is cut off at 20 and exits 124.
[ "$c1889" -eq 0 ] && [ "$_took" -lt 15 ] \
  && check "#1889 the gate stops its watchdog with a kill that cannot be lost, and returns at once" ok \
  || check "#1889 the gate stops its watchdog with a kill that cannot be lost, and returns at once" "exit=$c1889 took ${_took}s out=$o1889"

# --- the call deadline itself, seen to fire (L1). A stand in for the gate ignores the termination
#     signal and waits on a child of its own, which is the shape of a hang the deadline exists for.
#     It must come back at the deadline with exit 124 and the line that names it, and leave
#     neither the stand in nor its child running. Its record goes to a log of its own, so the
#     check at the end, which reads the real log, is not tripped by this deliberate hang.
HANGHOOKS="$TMPROOT/hanghooks"; mkdir -p "$HANGHOOKS"
cat > "$HANGHOOKS/scanners-before-push.sh" <<EOF
#!/usr/bin/env bash
trap '' TERM
echo \$\$ > "$TMPROOT/hang.pid"
sleep 30 &
echo \$! > "$TMPROOT/hang-child.pid"
wait
EOF
chmod +x "$HANGHOOKS/scanners-before-push.sh"
_t0="$(date +%s)"
oHang="$(H="$HANGHOOKS/scanners-before-push.sh" FIRE_DEADLINE=2 FIRE_DEADLINE_LOG="$TMPROOT/selftest-deadlines" \
         fire "$R1889" "git push")"; cHang=$?
_took=$(( $(date +%s) - _t0 ))
[ "$cHang" -eq 124 ] && grep -q 'FIRE-DEADLINE: the gate did not return within 2 seconds' <<< "$oHang" && [ "$_took" -lt 15 ] \
  && check "#1889 a gate call that hangs is stopped at its own deadline and says so" ok \
  || check "#1889 a gate call that hangs is stopped at its own deadline and says so" "exit=$cHang took ${_took}s out=$oHang"
grep -q '^watchdogkill: git push$' "$TMPROOT/selftest-deadlines" 2>/dev/null \
  && check "#1889 and the call is recorded by fixture and command, for the check at the end" ok \
  || check "#1889 and the call is recorded by fixture and command, for the check at the end" "log=$(cat "$TMPROOT/selftest-deadlines" 2>/dev/null)"
_hangpid="$(cat "$TMPROOT/hang.pid" 2>/dev/null)"; _hangchild="$(cat "$TMPROOT/hang-child.pid" 2>/dev/null)"
if [ -z "$_hangpid" ] || [ -z "$_hangchild" ]; then
  check "#1889 and nothing the hung call started is still running" "the stand in never recorded its process ids"
elif kill -0 "$_hangpid" 2>/dev/null || kill -0 "$_hangchild" 2>/dev/null; then
  check "#1889 and nothing the hung call started is still running" "still alive: stand in $_hangpid or its child $_hangchild"
  kill -9 "$_hangpid" "$_hangchild" 2>/dev/null
else
  check "#1889 and nothing the hung call started is still running" ok
fi

# --- THE GATE STOPS ITSELF, WHATEVER IT WAS DOING, BEFORE CLAUDE CODE'S LIMIT (claude-config#3357).
#     On 2026-11-20, at load averages of 110 to 160, pushes were refused with only Claude Code's
#     "[command hook 23]: timed out; blocking because onFailure is "block"" (hook 23 is this gate,
#     counted as Claude Code 2.1.330 counts them), so the gate's own words never reached anyone. Its
#     budget bounded only the wait on its scanners; every step before that wait (the commit message
#     check and its live list, the listings, the key, a five second lock per scanner) and after it
#     ran unbounded. Here a stand in for shasum never returns, so the gate hangs while working out
#     its key, before any scanner starts, and FIRE_DEADLINE plays Claude Code's registered timeout:
#     the gate must refuse in its own words well before it, and leave nothing it started running.
SLOWBIN="$TMPROOT/slowbin"; mkdir -p "$SLOWBIN"
cat > "$SLOWBIN/shasum" <<EOF
#!/usr/bin/env bash
echo \$\$ >> "$TMPROOT/slowshim.pids"
sleep 120
EOF
chmod +x "$SLOWBIN/shasum"
R3357="$(mkrepo hardstop)"; add_scanner "$R3357" alpha 0; commit_all "$R3357"
_t0="$(date +%s)"
o3357="$(PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=2 \
          SCANNERS_STOP_GRACE_SECONDS=2 FIRE_DEADLINE=40 FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
          fire "$R3357" "git push")"; c3357=$?
_took3357=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: a gate stuck working out its key, with a stop at 4 seconds, returned in ${_took3357}s (exit $c3357)"
[ "$c3357" -eq 2 ] && [ "$_took3357" -lt 30 ] \
  && check "#3357 a gate stuck before its scanners refuses in its own words before the registered timeout" ok \
  || check "#3357 a gate stuck before its scanners refuses in its own words before the registered timeout" "exit=$c3357 took ${_took3357}s out=$o3357"
grep -q 'PUSH BLOCKED' <<< "$o3357" && grep -q 'not scanned' <<< "$o3357" \
  && check "#3357 and says the push was not scanned, so nothing went out unscanned" ok \
  || check "#3357 and says the push was not scanned, so nothing went out unscanned" "out=$o3357"
grep -q '^PUSH BLOCKED: out of time, and not a finding\. The whole tree scanners gate stopped itself' <<< "$o3357" \
  && check "#4359 and opens in the words for time that ran out, apart from a finding's" ok \
  || check "#4359 and opens in the words for time that ran out, apart from a finding's" "out=$o3357"
grep -q 'working out what the scanners will read' <<< "$o3357" \
  && check "#3357 and names what it was doing when it stopped" ok \
  || check "#3357 and names what it was doing when it stopped" "out=$o3357"
grep -q 'Send the same push again' <<< "$o3357" \
  && check "#3357 and says the remedy is to send the same push again" ok \
  || check "#3357 and says the remedy is to send the same push again" "out=$o3357"
# With a key, a scanner already started is left going for the next push to count, and the stop says
# so; the case for a run WITHOUT a key, further down, checks this same sentence is then absent.
grep -q 'goes on in the background' <<< "$o3357" \
  && check "#3357 and, with a key, that a scanner it started goes on for the next push to count" ok \
  || check "#3357 and, with a key, that a scanner it started goes on for the next push to count" "out=$o3357"
_alive3357=""
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do
  [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null && { _alive3357="$_alive3357 $_p"; kill -9 "$_p" 2>/dev/null; }
done <<PIDS
$_pids3357
PIDS
[ -s "$TMPROOT/slowshim.pids" ] && [ -z "$_alive3357" ] \
  && check "#3357 and nothing it started before its scanners is left running" ok \
  || check "#3357 and nothing it started before its scanners is left running" "recorded: $(tr '\n' ' ' < "$TMPROOT/slowshim.pids" 2>/dev/null) still alive:${_alive3357:- none}"

# --- THE TIME BEFORE THE GATE'S CLOCK, said (claude-config#3357, open question 1). Claude Code's
#     limit runs from before it starts the hook's shell; the gate's clock starts at its first
#     line. Here the shell's start is held back three seconds by a BASH_ENV file that sleeps once,
#     the first time any bash reads it, which is the gate's own start, and the gate then hangs as
#     above. Its stop must say how long its clock started after its process did, so the next time
#     this happens on a loaded Mac the start up is measured rather than guessed at.
cat > "$TMPROOT/slowstart.sh" <<EOF
mkdir "$TMPROOT/slowstart.once" 2>/dev/null && sleep 3
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3357s="$(BASH_ENV="$TMPROOT/slowstart.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=2 SCANNERS_STOP_GRACE_SECONDS=2 FIRE_DEADLINE=40 \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3357s=$?
_took3357s=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: with its start held 3 seconds, the gate returned in ${_took3357s}s (exit $c3357s)"
_lag3357="$(sed -n 's/.*[Ii]ts clock started \([0-9][0-9]*\) seconds after its process did.*/\1/p' <<< "$o3357s")"
_lag3357="${_lag3357%%$'\n'*}"
# And the refusal is the gate's words only: bash's own report of the run it stopped ("Killed: 9" and
# a line of source) reached it on 2026-11-20's first green run of this case.
grep -q 'Killed' <<< "$o3357$o3357s" \
  && check "#3357 the stop's refusal carries no shell report of the run it stopped" "out=$o3357s" \
  || check "#3357 the stop's refusal carries no shell report of the run it stopped" ok
[ "$c3357s" -eq 2 ] && [ -n "$_lag3357" ] && [ "$_lag3357" -ge 2 ] \
  && check "#3357 a held start up is measured and said in the stop" ok \
  || check "#3357 a held start up is measured and said in the stop" "exit=$c3357s took ${_took3357s}s lag=${_lag3357:-unsaid} out=$o3357s"
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS


# --- A STOP SIGNAL THE GATE HANDLES BEFORE IT IS WAITING FOR IT is not the only one it gets
#     (claude-config#3333). The timer told the gate to stop with one signal. A signal bash handles
#     before `wait` has begun does not end that wait: measured on 2026-11-21 under bash 3.2, a wait
#     begun one second after the signal ran for the whole life of what it waited on. So a gate that
#     reached its wait after its stop time waited on its run with no stop at all, which is the hang
#     the stop exists to end. Staged with no setting in the gate: a BASH_ENV file gives the gate's
#     own shell, the first bash to read it, a function named wait that removes itself, sleeps three
#     seconds, and then calls wait, which is by then the real one. (Never `builtin wait`: measured
#     the same day, a wait reached through `builtin` is one no trapped signal ends at all, so it
#     would hold a gate that stops correctly.) The stop is at 2 seconds on a clock of whole seconds,
#     so its signal comes under 3 seconds after the gate's clock started, which is before that sleep
#     can end: it is always handled before the real wait begins. The run hangs on the stand in
#     shasum as above. The gate must still refuse in its own words; one that waits on is ended by
#     FIRE_DEADLINE.
cat > "$TMPROOT/earlysignal.sh" <<EOF
mkdir "$TMPROOT/earlysignal.once" 2>/dev/null && wait(){ unset -f wait; sleep 3; wait "\$@"; }
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3333e="$(BASH_ENV="$TMPROOT/earlysignal.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=1 SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE=40 \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3333e=$?
_took3333e=$(( $(date +%s) - _t0 ))
echo "MEASURED #3333: with its stop signal handled before its wait began, the gate returned in ${_took3333e}s (exit $c3333e)"
[ -d "$TMPROOT/earlysignal.once" ] && [ "$c3333e" -eq 2 ] && grep -q 'PUSH BLOCKED' <<< "$o3333e" && grep -q 'not scanned' <<< "$o3333e" \
  && check "#3333 a stop signal handled before the gate's wait began still stops the gate, in its own words" ok \
  || check "#3333 a stop signal handled before the gate's wait began still stops the gate, in its own words" "exit=$c3333e took ${_took3333e}s out=$o3333e"
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

# --- THE TIMER'S END IS NEVER IN THE REFUSAL, however late it comes (claude-config#3333). The stop
#     kills the timer and the run, and bash reports a child it finds killed ("Killed: 9", with a
#     line of source) on its own standard error at the next command it waits for, unless that child
#     was waited on with standard error closed. A stop that waited on the run alone left a timer
#     that was slow to die to be reported in the refusal itself: seen on 2026-11-21 on this Mac at a
#     load average above 100, where the check above for a shell report failed with the timer's line
#     in the refusal, once in 6 runs. Staged with no setting in the gate: a BASH_ENV file gives the
#     gate's own shell, the first bash to read it, a function named kill that hands the first
#     kill -9 it is asked for, which is the timer's, to a process that holds it back for as long as
#     the gate is still there, up to 3 seconds (a setting, not measured), and records which it was:
#     "waited" when the gate was still there at the end, "left" when the gate had gone on and ended
#     with its timer alive. A gate that waits for its timer is still there at the end whatever the
#     machine's load; load can only make a gate that does not wait look as if it did.
cat > "$TMPROOT/latekill.sh" <<EOF
mkdir "$TMPROOT/latekill.once" 2>/dev/null && kill(){
  if [ "\$1" = -9 ] && [ ! -e "$TMPROOT/latekill.asked" ]; then
    : > "$TMPROOT/latekill.asked"
    ( n=0; while builtin kill -0 "\$\$" 2>/dev/null && [ "\$n" -lt 30 ]; do sleep 0.1; n=\$((n + 1)); done
      if builtin kill -0 "\$\$" 2>/dev/null; then echo waited; else echo left; fi > "$TMPROOT/latekill.verdict"
      builtin kill -9 "\$2" ) </dev/null >/dev/null 2>&1 &
  else
    builtin kill "\$@"
  fi
}
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3333k="$(BASH_ENV="$TMPROOT/latekill.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=1 SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE=40 \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3333k=$?
_took3333k=$(( $(date +%s) - _t0 ))
echo "MEASURED #3333: with the end of its timer held back, the gate returned in ${_took3333k}s (exit $c3333k)"
[ -e "$TMPROOT/latekill.asked" ] && hang_wait '[ -s "$TMPROOT/latekill.verdict" ]'
_v3333k="$(cat "$TMPROOT/latekill.verdict" 2>/dev/null)"
[ "$c3333k" -eq 2 ] && [ "$_v3333k" = waited ] && grep -q 'PUSH BLOCKED' <<< "$o3333k" && ! grep -q 'Killed' <<< "$o3333k" \
  && check "#3333 a stopped gate waits for its timer to be gone before it refuses, so the timer's end is never in the refusal" ok \
  || check "#3333 a stopped gate waits for its timer to be gone before it refuses, so the timer's end is never in the refusal" "exit=$c3333k took ${_took3333k}s the held kill recorded: ${_v3333k:-nothing, so the gate never asked for its timer to be killed} out=$o3333k"
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

# --- A STOP THAT COMES BEFORE THE RUN HAS BECOME A PROCESS GROUP OF ITS OWN still ends the run
#     (claude-config#3333). The run is started by a perl that makes itself a group and then becomes
#     the run, and the stop killed that group and nothing else. Until perl has made the group there
#     is none to kill: the kill fails, and the gate then waited for the run to end by itself and
#     passed on its exit code as the verdict. Measured 2026-11-21 under bash 3.2 with a run that
#     never made a group: the kill failed, the wait ran the run's whole 6 seconds and gave 0. Staged
#     by a stand in for perl that, asked to start the run, records its pid and the gate's and sleeps
#     in the gate's own group, and is the real perl for every other call. The call deadline's own
#     perl is one of those, which is why the stand in matches the whole of the run's script and
#     nothing shorter; the check below fails if it never matched. The stand in sleeps for twice the
#     ceiling of hang_wait, so the wait for the run to be gone ends at once for a run the gate
#     stopped and runs out for one nobody stopped, whatever that ceiling is set to.
PERLBIN="$TMPROOT/perlbin"; mkdir -p "$PERLBIN"
REALPERL="$(command -v perl)"
cat > "$PERLBIN/perl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -e ] && [ "\$2" = 'setpgrp(0, 0); exec @ARGV or exit 127' ]; then
  echo \$\$ >> "$TMPROOT/nogroup.pids"
  echo \$PPID > "$TMPROOT/nogroup.gate"
  exec sleep $(( HANG_S * 2 ))
fi
exec "$REALPERL" "\$@"
EOF
chmod +x "$PERLBIN/perl"
_t0="$(date +%s)"
o3333g="$(PATH="$PERLBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=1 \
           SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE=40 FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
           fire "$R3357" "git push")"; c3333g=$?
_took3333g=$(( $(date +%s) - _t0 ))
echo "MEASURED #3333: with a run that had not become a group of its own, the gate returned in ${_took3333g}s (exit $c3333g)"
_pid3333g="$(sed -n 1p "$TMPROOT/nogroup.pids" 2>/dev/null)"
if [ "$c3333g" -eq 2 ] && grep -q 'PUSH BLOCKED' <<< "$o3333g" && [ -n "$_pid3333g" ] \
   && hang_wait '! kill -0 "$_pid3333g" 2>/dev/null'; then
  check "#3333 a stop that comes before the run is a group of its own still ends the run and refuses" ok
else
  check "#3333 a stop that comes before the run is a group of its own still ends the run and refuses" "exit=$c3333g took ${_took3333g}s run pid=${_pid3333g:-none recorded, so the stand in never matched} out=$o3333g"
fi
[ -n "$_pid3333g" ] && kill -9 "$_pid3333g" 2>/dev/null
# The same before a polite stop of the gate itself, which ends the run with it: the gate is fired
# in the background, told to end once its run has started, and the run must be gone. It is told
# only once it says it is waiting for its run (the record it leaves in a temporary folder of its
# own), since a gate told to end in the instant between starting its run and noting the run's pid
# has no pid to end. A gate that never says so runs to its call deadline, which ends the wait and
# fails the check on the exit code, and is then not signalled at all, its pid being nobody's.
gate_in_background(){   # $1 = a name for its files  $2 = the log its deadline goes to  [$3 = the folder of another stand in for perl, which records the same two files] -> starts a gate behind the stand in for perl
  : > "$TMPROOT/nogroup.pids"; rm -f "$TMPROOT/nogroup.gate" "$TMPROOT/$1.rc"
  mkdir -p "$TMPROOT/$1.tmp"
  ( TMPDIR="$TMPROOT/$1.tmp" PATH="${3:-$PERLBIN}:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=100 \
      FIRE_DEADLINE=40 FIRE_DEADLINE_LOG="$2" fire "$R3357" "git push" > "$TMPROOT/$1.out" 2>&1
    echo $? > "$TMPROOT/$1.rc" ) &
  _bg3333=$!
  _name3333="$1"
  # The gate says it is waiting as soon as it has started its run, which can be before the stand in
  # has recorded the run's pid and the gate's, so the wait is for all three (seen on 2026-11-21 with
  # the stand in held back 2 seconds: the gate was never told to end and ran to its call deadline).
  hang_wait '[ -s "$TMPROOT/$_name3333.rc" ] || { [ -s "$TMPROOT/nogroup.gate" ] && [ -s "$TMPROOT/nogroup.pids" ] && grep -q "waiting for its run" "$TMPROOT/$_name3333.tmp"/scanners-gate.*/supervisor 2>/dev/null; }'
  _gate3333="$(cat "$TMPROOT/nogroup.gate" 2>/dev/null)"; _run3333="$(sed -n 1p "$TMPROOT/nogroup.pids" 2>/dev/null)"
}
gate_in_background nogroup-term "$TMPROOT/hardstop-deadlines"
[ -s "$TMPROOT/nogroup-term.rc" ] || { [ -n "$_gate3333" ] && kill -TERM "$_gate3333" 2>/dev/null; }
wait "$_bg3333" 2>/dev/null
_pid3333t="$_run3333"
if [ "$(cat "$TMPROOT/nogroup-term.rc" 2>/dev/null)" = 2 ] && [ -n "$_pid3333t" ] \
   && hang_wait '! kill -0 "$_pid3333t" 2>/dev/null'; then
  check "#3333 and a gate told to end before its run is a group of its own takes the run with it" ok
else
  check "#3333 and a gate told to end before its run is a group of its own takes the run with it" "exit=$(cat "$TMPROOT/nogroup-term.rc" 2>/dev/null) run pid=${_pid3333t:-none recorded} out=$(cat "$TMPROOT/nogroup-term.out" 2>/dev/null)"
fi
[ -n "$_pid3333t" ] && kill -9 "$_pid3333t" 2>/dev/null

# gate_left, seen to print (L1; and L322: the folder is where the call's TMPDIR says only if the
# gate honours it). A gate started the same way is killed outright, its whole group, the moment it
# says it is waiting for its run, as a call deadline kills one. Nothing waits a fixed time: the
# stand in keeps the run at its first step, so what the folder holds is the same on any machine.
gate_in_background left-behind "$TMPROOT/selftest-deadlines"
[ -s "$TMPROOT/left-behind.rc" ] || { [ -n "$_gate3333" ] && kill -KILL -- "-$_gate3333" 2>/dev/null; }
wait "$_bg3333" 2>/dev/null
_left3333d="$(gate_left "$TMPROOT/left-behind.tmp")"
grep -q -F '[supervisor: waiting for its run to finish' <<< "$_left3333d" && grep -q -F '[phase: starting its run' <<< "$_left3333d" \
  && check "#3333 a gate killed from outside leaves what it and its run were doing, and the suite prints it" ok \
  || check "#3333 a gate killed from outside leaves what it and its run were doing, and the suite prints it" "exit=$(cat "$TMPROOT/left-behind.rc" 2>/dev/null) left behind:$_left3333d"
[ -n "$_run3333" ] && kill -9 "$_run3333" 2>/dev/null

# --- A RUN THAT ENDS BY ITSELF JUST AS THE STOP COMES is refused in words, never passed on under an
#     exit code bash made up (claude-config#3333, from the lessons review of pull request 3382). The
#     stop killed the run and waited for it a second time, and whatever that second wait gave was
#     the gate's exit code unless it was 137. Measured on 2026-11-21 on this Mac, bash 3.2, in 5
#     staged calls of 5: when the run has ended and the stop signal is waiting at the moment bash
#     comes back from its wait, bash leaves the wait for the signal and drops the exit code it had
#     just been handed. The second wait then finds no child and gives -1, and the gate exited 255
#     over a run that had printed a refusal and ended with 2. Staged with signals and no setting in
#     the gate, and nothing waits a fixed time: a stand in for perl is the run, which prints a
#     refusal, records its pid and the gate's, and ends with 2 once a file exists. The gate is held
#     (SIGSTOP) once it is asleep in its wait, the run is let go and seen to have ended, the stop
#     signal is sent, and the gate is let go on. Held like that, macOS finishes the wait inside the
#     kernel, so the run is gone from the process list; a system that leaves it there as a zombie
#     (Linux, as recalled and not measured here) may leave bash knowing its exit code. On either,
#     the gate must exit 2 and the run's own words must reach the reader. Which of its two routes
#     the gate took is printed as a note. A gate never seen held fails the check by name.
#
#     The staged run also leaves what a run without a key leaves in its work folder: a scanner in a
#     process group of its own, its pid recorded and no exit code beside it. A gate that refuses for
#     want of its run's exit code cannot know the run stopped that scanner itself, and no later
#     push could count it, so the gate must stop it and say so, as its refusal at the stop does
#     (from the lessons review of this case's own change, 2026-11-21).
OWNBIN="$TMPROOT/ownendbin"; mkdir -p "$OWNBIN"
cat > "$OWNBIN/perl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -e ] && [ "\$2" = 'setpgrp(0, 0); exec @ARGV or exit 127' ]; then
  echo "PUSH BLOCKED: the staged run refused this push." >&2
  mkdir -p "\$_SC_WORK_PARENT/scanners-before-push.staged/runs/one"
  "$REALPERL" -e 'setpgrp(0, 0); open(my \$f, ">", \$ARGV[0]) or exit 1; print \$f \$\$; close \$f; rename \$ARGV[0], \$ARGV[1]; exec "sleep", \$ARGV[2]' \\
    "$TMPROOT/ownend.keyless.tmp" "$TMPROOT/ownend.keyless" $(( HANG_S * 2 )) </dev/null >/dev/null 2>&1 &
  n=0
  while [ ! -s "$TMPROOT/ownend.keyless" ] && [ "\$n" -lt $(( HANG_S * 10 )) ]; do sleep 0.1; n=\$((n + 1)); done
  cp "$TMPROOT/ownend.keyless" "\$_SC_WORK_PARENT/scanners-before-push.staged/runs/one/pid"
  echo \$\$ >> "$TMPROOT/nogroup.pids"
  echo \$PPID > "$TMPROOT/nogroup.gate"
  n=0
  while [ ! -e "$TMPROOT/ownend.release" ] && [ "\$n" -lt $(( HANG_S * 20 )) ]; do sleep 0.1; n=\$((n + 1)); done
  exit 2
fi
exec "$REALPERL" "\$@"
EOF
chmod +x "$OWNBIN/perl"
_state3333(){ ps -o stat= -p "$1" 2>/dev/null | tr -d ' '; }   # $1 = a pid -> its state as ps gives it, nothing once it has gone
rm -f "$TMPROOT/ownend.release"
gate_in_background ownend "$TMPROOT/hardstop-deadlines" "$OWNBIN"
_held3333o="no"
if [ ! -s "$TMPROOT/ownend.rc" ] && [ -n "$_gate3333" ] && [ -n "$_run3333" ]; then
  # Asleep, which is where a gate waiting for its run is; one still on its way there is running.
  hang_wait 'case "$(_state3333 "$_gate3333")" in S*|I*) true ;; *) false ;; esac'
  kill -STOP "$_gate3333" 2>/dev/null
  hang_wait 'case "$(_state3333 "$_gate3333")" in T*) true ;; *) false ;; esac' && _held3333o="yes"
  : > "$TMPROOT/ownend.release"
  hang_wait 'case "$(_state3333 "$_run3333")" in ""|Z*) true ;; *) false ;; esac' || _held3333o="yes, but its run was never seen to end"
  kill -USR1 "$_gate3333" 2>/dev/null
  kill -CONT "$_gate3333" 2>/dev/null
fi
: > "$TMPROOT/ownend.release"
wait "$_bg3333" 2>/dev/null
c3333o="$(cat "$TMPROOT/ownend.rc" 2>/dev/null)"; o3333o="$(cat "$TMPROOT/ownend.out" 2>/dev/null)"
if grep -q 'did not reach it' <<< "$o3333o"; then
  # What bash gave the gate for its run, as the refusal says it: -1 under bash 3.2 on 2026-11-21,
  # which is why the gate's test of it has an arm for below 0. Each machine's run prints its own.
  _gave3333o="$(sed -n 's/.*(bash gave \(-\{0,1\}[0-9][0-9]*\) for the run).*/\1/p' <<< "$o3333o")"
  _route3333o="refused in its own words, having lost the exit code of its run (bash gave ${_gave3333o:-an unread value} for it)"
else _route3333o="passed on what its run said"; fi
echo "SUITE-NOTE bash ${BASH_VERSION%%(*} on $(uname -s): a gate whose run ended by itself as its stop came ${_route3333o} (exit ${c3333o:-unread}) (#3333)"
if [ "$_held3333o" = yes ] && [ "$c3333o" = 2 ] && grep -q 'the staged run refused this push' <<< "$o3333o" && ! grep -q 'Killed' <<< "$o3333o"; then
  check "#3333 a run that ends by itself as the stop comes is refused with exit 2 and its own words, never passed on under a code bash made up" ok
else
  check "#3333 a run that ends by itself as the stop comes is refused with exit 2 and its own words, never passed on under a code bash made up" "exit=${c3333o:-unread} the gate was held: $_held3333o left behind:$(gate_left "$TMPROOT/ownend.tmp") out=$o3333o"
fi
# Judged only where the gate refused for want of the exit code; where bash still knew it, the gate
# passed on what its run said, as it does for any run that ends by itself, and that is said.
_keyless3333o="$(cat "$TMPROOT/ownend.keyless" 2>/dev/null)"
if ! grep -q 'did not reach it' <<< "$o3333o"; then
  printf 'SUITE-PART-UNMEASURED the check that a gate refusing for want of its run exit code stops the scanners that run started without a key: on this machine bash still knew the exit code, so the gate never refused that way (#3333)\n'
elif [ -n "$_keyless3333o" ] && hang_wait '! kill -0 "$_keyless3333o" 2>/dev/null' && grep -q 'were stopped too' <<< "$o3333o"; then
  check "#3333 and a gate refusing for want of its run's exit code stops the scanners that run started without a key, and says so" ok
else
  check "#3333 and a gate refusing for want of its run's exit code stops the scanners that run started without a key, and says so" "scanner pid=${_keyless3333o:-none recorded, so the staged run never started one} still there: $(kill -0 "$_keyless3333o" 2>/dev/null && echo yes || echo no) out=$o3333o"
fi
[ -n "$_keyless3333o" ] && kill -9 "$_keyless3333o" 2>/dev/null
[ -n "$_run3333" ] && kill -9 "$_run3333" 2>/dev/null

scanners_harness_result
