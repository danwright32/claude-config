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
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
H="$DIR/scanners-before-push.sh"
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

STOP_KILL="$(wall_deadline 40)"
HANG_KILL=$(( HANG_S + 40 ))
REALPERL="$(command -v perl)"
R1889="$(mkrepo watchdogkill)"
cat > "$R1889/payload/hooks/test-alpha.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
n=0
while [ ! -s "$TMPROOT/watchdog.pid" ] && [ "\$n" -lt $(( HANG_S * 10 )) ]; do sleep 0.1; n=\$((n + 1)); done
echo "scanner alpha ran"
EOF
chmod +x "$R1889/payload/hooks/test-alpha.sh"; commit_all "$R1889"
WATCHBIN="$TMPROOT/watchbin"; mkdir -p "$WATCHBIN"
cat > "$WATCHBIN/perl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -e ] && [ "\$2" = 'sleep shift; kill "USR1", shift' ]; then
  echo \$\$ > "$TMPROOT/watchdog.pid"
  exec "$REALPERL" -e 'my (\$left, \$pid, \$out) = @ARGV; sleep \$left; open(my \$f, ">", \$out); close \$f; kill "USR1", \$pid' "\$3" "\$4" "$TMPROOT/watchdog.sleptout"
fi
exec "$REALPERL" "\$@"
EOF
chmod +x "$WATCHBIN/perl"
o1889="$( trap '' TERM
          PATH="$WATCHBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/watchdog-state" SCANNERS_BUDGET_SECONDS="$HANG_S" \
            FIRE_DEADLINE="$HANG_KILL" fire "$R1889" "git push")"; c1889=$?
_pid1889="$(cat "$TMPROOT/watchdog.pid" 2>/dev/null)"
_fault1889=""
[ "$c1889" -eq 0 ] || _fault1889="it exited $c1889"
if [ -z "$_pid1889" ]; then _fault1889="${_fault1889:+$_fault1889, and }the stand in for its watchdog was never started"
elif kill -0 "$_pid1889" 2>/dev/null; then
  _fault1889="${_fault1889:+$_fault1889, and }its watchdog, process $_pid1889, was left running"
  kill -9 "$_pid1889" 2>/dev/null
fi
[ ! -e "$TMPROOT/watchdog.sleptout" ] || _fault1889="${_fault1889:+$_fault1889, and }it waited until its watchdog had slept out the $HANG_S second budget"
[ -z "$_fault1889" ] \
  && check "#1889 the gate stops its watchdog with a kill that cannot be lost, and returns without waiting it out" ok \
  || check "#1889 the gate stops its watchdog with a kill that cannot be lost, and returns without waiting it out" "$_fault1889 out=$o1889"

HANGHOOKS="$TMPROOT/hanghooks"; mkdir -p "$HANGHOOKS"
cat > "$HANGHOOKS/scanners-before-push.sh" <<EOF
#!/usr/bin/env bash
trap '' TERM
echo \$\$ > "$TMPROOT/hang.pid"
sleep $(( HANG_S * 2 )) > /dev/null 2>&1 &
echo \$! > "$TMPROOT/hang-child.pid"
wait
EOF
chmod +x "$HANGHOOKS/scanners-before-push.sh"
CUTBIN="$TMPROOT/cutbin"; mkdir -p "$CUTBIN"
cat > "$CUTBIN/perl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -e ] && [[ "\$2" == *'alarm \$t;'* ]]; then
  held='BEGIN { *CORE::GLOBAL::alarm = sub { my \$t = shift; if (\$t) { my \$end = time + $HANG_S; until ((-s "$TMPROOT/hang.pid" && -s "$TMPROOT/hang-child.pid") || time >= \$end) { select(undef, undef, undef, 0.05); } system("$CUTBIN/reading"); } CORE::alarm(\$t); }; } '
  program="\$2"; shift 2
  exec "$REALPERL" -e "\$held\$program" "\$@"
fi
exec "$REALPERL" "\$@"
EOF
cat > "$CUTBIN/reading" <<EOF
#!/usr/bin/env bash
. "$DIR/lib/wall-yardstick.sh"
wall_begin hung-gate-deadline
printf '%s %s\n' "\$WALL_T0" "\$WALL_U0" > "$TMPROOT/hang.held"
EOF
chmod +x "$CUTBIN/perl" "$CUTBIN/reading"
oHang="$(PATH="$CUTBIN:$PATH" H="$HANGHOOKS/scanners-before-push.sh" FIRE_DEADLINE=2 FIRE_DEADLINE_LOG="$TMPROOT/selftest-deadlines" \
         fire "$R1889" "git push")"; cHang=$?
WALL_NAME=hung-gate-deadline; WALL_T0=""; WALL_U0=""
[ ! -s "$TMPROOT/hang.held" ] || read -r WALL_T0 WALL_U0 < "$TMPROOT/hang.held"
wall_within 15 $(( HANG_S * 2 )); _took_rc=$?
[ "$cHang" -eq 124 ] && grep -q 'FIRE-DEADLINE: the gate did not return within 2 seconds' <<< "$oHang" && [ "$_took_rc" = 0 ] \
  && check "#1889 a gate call that hangs is stopped at its own deadline and says so" ok \
  || check "#1889 a gate call that hangs is stopped at its own deadline and says so" "exit=$cHang $WALL_SAID out=$oHang"
grep -q '^watchdogkill: git push$' "$TMPROOT/selftest-deadlines" 2>/dev/null \
  && check "#1889 and the call is recorded by fixture and command, for the check at the end" ok \
  || check "#1889 and the call is recorded by fixture and command, for the check at the end" "log=$(cat "$TMPROOT/selftest-deadlines" 2>/dev/null)"
_hangpid="$(cat "$TMPROOT/hang.pid" 2>/dev/null)"; _hangchild="$(cat "$TMPROOT/hang-child.pid" 2>/dev/null)"
if [ ! -s "$TMPROOT/hang.held" ]; then
  check "#1889 and nothing the hung call started is still running" "the call's cut off was never held for the stand in, so whether its process ids came first is not known"
elif [ -z "$_hangpid" ] || [ -z "$_hangchild" ]; then
  check "#1889 and nothing the hung call started is still running" "the stand in never recorded its process ids"
elif hang_wait '! kill -0 "$_hangpid" 2>/dev/null && ! kill -0 "$_hangchild" 2>/dev/null'; then
  check "#1889 and nothing the hung call started is still running" ok
else
  check "#1889 and nothing the hung call started is still running" "still alive: stand in $_hangpid or its child $_hangchild"
  kill -9 "$_hangpid" "$_hangchild" 2>/dev/null
fi

harness_given()(
  export WALL_YARDSTICK_UNIT="$1" SCANNERS_TEST_FIRE_DEADLINE=7
  H=/dev/null
  . "$DIR/lib/scanners-suite-harness.sh" > /dev/null 2>&1 || { echo "the harness could not be sourced"; exit 0; }
  bounded_run(){ GIVEN="$1"; BOUNDED_OUT=""; BOUNDED_RC=0; }
  fire /dev/null "git push" > /dev/null
  printf '%s\n' "${GIVEN:-no deadline}"
)
_given_quiet="$(harness_given quiet)"; _given_slow="$(harness_given 0.2)"
[ "$_given_quiet" = 7 ] && [ "$_given_slow" = 35 ] \
  && check "#5677 the harness gives the gate call its 7 s deadline on a quiet Mac and 35 s under a yardstick reading five times slower" ok \
  || check "#5677 the harness gives the gate call its 7 s deadline on a quiet Mac and 35 s under a yardstick reading five times slower" "quiet gave ${_given_quiet:-nothing}, five times slower gave ${_given_slow:-nothing}"

NOYARD="$TMPROOT/no-yardstick"; mkdir -p "$NOYARD/lib"
printf '%s\n' '#!/usr/bin/env bash' '. "$(dirname "$0")/lib/scanners-suite-harness.sh" || exit 3' "printf 'SUITE-RESULT passed=1 failed=0\n'" > "$NOYARD/test-no-yardstick.sh"
if oNoYard="$(python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOYARD/lib" scanners-suite-harness.sh 2>&1)"; then
  rm -f "$NOYARD/lib/wall-yardstick.sh"
  oNoYard="$(env -u TMPROOT bash "$NOYARD/test-no-yardstick.sh" 2>&1)"; cNoYard=$?
else
  cNoYard="none, lib/install-hook-libs.py could not install the harness: $oNoYard"
fi
[ "$cNoYard" = 1 ] && grep -q '^FAIL: test-no-yardstick.sh: lib/wall-yardstick.sh is missing' <<< "$oNoYard" \
  && grep -q '^SUITE-RESULT passed=0 failed=1$' <<< "$oNoYard" && ! grep -q 'passed=1' <<< "$oNoYard" \
  && check "#5677 a suite whose harness cannot source lib/wall-yardstick.sh fails loudly rather than running unscaled" ok \
  || check "#5677 a suite whose harness cannot source lib/wall-yardstick.sh fails loudly rather than running unscaled" "exit=$cNoYard out=$oNoYard"

SLOWBIN="$TMPROOT/slowbin"; mkdir -p "$SLOWBIN"
cat > "$SLOWBIN/shasum" <<EOF
#!/usr/bin/env bash
echo \$\$ >> "$TMPROOT/slowshim.pids"
exec sleep $(( HANG_S * 2 ))
EOF
chmod +x "$SLOWBIN/shasum"
HOLDBIN="$TMPROOT/holdbin"; mkdir -p "$HOLDBIN"
cat > "$HOLDBIN/perl" <<EOF
#!/usr/bin/env bash
case "\$1:\$2" in -e:*getppid*)
  printf '%s %s\n' "\$3" "\$(date +%s)" > "$TMPROOT/hardstop.stop"
  . "$DIR/lib/hang-wait.sh"; . "$DIR/lib/wall-yardstick.sh"
  if hang_wait '[ -s "$TMPROOT/slowshim.pids" ]'; then
    wall_begin hardstop-key
    printf '%s %s\n' "\$WALL_T0" "\$WALL_U0" > "$TMPROOT/hardstop.told"
    set -- "\$1" "\$2" "\$(date +%s)" "\$4" "\$5"
  fi ;;
esac
exec "$REALPERL" "\$@"
EOF
chmod +x "$HOLDBIN/perl"
R3357="$(mkrepo hardstop)"; add_scanner "$R3357" alpha 0; commit_all "$R3357"
_before3357="$(date +%s)"
o3357="$(PATH="$HOLDBIN:$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS="$HANG_S" \
          SCANNERS_STOP_GRACE_SECONDS=2 FIRE_DEADLINE="$HANG_KILL" FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
          fire "$R3357" "git push")"; c3357=$?
_stop3357=""; _seen3357=""
[ ! -s "$TMPROOT/hardstop.stop" ] || read -r _stop3357 _seen3357 < "$TMPROOT/hardstop.stop"
_told3357=$(( HANG_S + 2 ))
[ -n "$_stop3357" ] && [ "$_stop3357" -ge "$(( _before3357 + _told3357 ))" ] && [ "$_stop3357" -le "$(( _seen3357 + _told3357 ))" ] \
  && check "#3357 the gate sets its own stop at its budget and its grace after it started" ok \
  || check "#3357 the gate sets its own stop at its budget and its grace after it started" "stop at ${_stop3357:-nothing}, gate started between $_before3357 and ${_seen3357:-nothing}, budget and grace $_told3357 s"
WALL_NAME=hardstop-key; WALL_T0=""; WALL_U0=""
[ ! -s "$TMPROOT/hardstop.told" ] || read -r WALL_T0 WALL_U0 < "$TMPROOT/hardstop.told"
wall_within 9 "$HANG_S"; _took3357_rc=$?
echo "MEASURED #3357: a gate stuck working out its key, timed from the moment it was told to stop, $WALL_SAID (exit $c3357)"
[ "$c3357" -eq 2 ] && [ "$_took3357_rc" = 0 ] \
  && check "#3357 a gate stuck before its scanners refuses in its own words before the registered timeout" ok \
  || check "#3357 a gate stuck before its scanners refuses in its own words before the registered timeout" "exit=$c3357 $WALL_SAID out=$o3357"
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
grep -q 'goes on in the background' <<< "$o3357" \
  && check "#3357 and, with a key, that a scanner it started goes on for the next push to count" ok \
  || check "#3357 and, with a key, that a scanner it started goes on for the next push to count" "out=$o3357"
_alive3357=""
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do
  [ -z "$_p" ] || hang_wait '! kill -0 "$_p" 2>/dev/null' || { _alive3357="$_alive3357 $_p"; kill -9 "$_p" 2>/dev/null; }
done <<PIDS
$_pids3357
PIDS
if [ -z "$_pids3357" ]; then
  check "#3357 and nothing it started before its scanners is left running" "the stand in for shasum never recorded its process id, so what the gate left running could not be seen (exit=$c3357)"
else
  [ -z "$_alive3357" ] \
    && check "#3357 and nothing it started before its scanners is left running" ok \
    || check "#3357 and nothing it started before its scanners is left running" "recorded: ${_pids3357//$'\n'/ } still alive:$_alive3357"
fi

cat > "$TMPROOT/slowstart.sh" <<EOF
mkdir "$TMPROOT/slowstart.once" 2>/dev/null && sleep 3
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3357s="$(BASH_ENV="$TMPROOT/slowstart.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=2 SCANNERS_STOP_GRACE_SECONDS=2 FIRE_DEADLINE="$STOP_KILL" \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3357s=$?
_took3357s=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: with its start held 3 seconds, the gate returned in ${_took3357s}s (exit $c3357s)"
_lag3357="$(sed -n 's/.*[Ii]ts clock started \([0-9][0-9]*\) seconds after its process did.*/\1/p' <<< "$o3357s")"
_lag3357="${_lag3357%%$'\n'*}"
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


cat > "$TMPROOT/earlysignal.sh" <<EOF
mkdir "$TMPROOT/earlysignal.once" 2>/dev/null && wait(){ unset -f wait; sleep 3; wait "\$@"; }
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3333e="$(BASH_ENV="$TMPROOT/earlysignal.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=1 SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE="$STOP_KILL" \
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
           SCANNERS_BUDGET_SECONDS=1 SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE="$STOP_KILL" \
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

PERLBIN="$TMPROOT/perlbin"; mkdir -p "$PERLBIN"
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
           SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE="$STOP_KILL" FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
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
gate_in_background(){
  : > "$TMPROOT/nogroup.pids"; rm -f "$TMPROOT/nogroup.gate" "$TMPROOT/$1.rc"
  mkdir -p "$TMPROOT/$1.tmp"
  ( TMPDIR="$TMPROOT/$1.tmp" PATH="${3:-$PERLBIN}:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=100 \
      FIRE_DEADLINE="$STOP_KILL" FIRE_DEADLINE_LOG="$2" fire "$R3357" "git push" > "$TMPROOT/$1.out" 2>&1
    echo $? > "$TMPROOT/$1.rc" ) &
  _bg3333=$!
  _name3333="$1"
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

gate_in_background left-behind "$TMPROOT/selftest-deadlines"
[ -s "$TMPROOT/left-behind.rc" ] || { [ -n "$_gate3333" ] && kill -KILL -- "-$_gate3333" 2>/dev/null; }
wait "$_bg3333" 2>/dev/null
_left3333d="$(gate_left "$TMPROOT/left-behind.tmp")"
grep -q -F '[supervisor: waiting for its run to finish' <<< "$_left3333d" && grep -q -F '[phase: starting its run' <<< "$_left3333d" \
  && check "#3333 a gate killed from outside leaves what it and its run were doing, and the suite prints it" ok \
  || check "#3333 a gate killed from outside leaves what it and its run were doing, and the suite prints it" "exit=$(cat "$TMPROOT/left-behind.rc" 2>/dev/null) left behind:$_left3333d"
[ -n "$_run3333" ] && kill -9 "$_run3333" 2>/dev/null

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
_state3333(){ ps -o stat= -p "$1" 2>/dev/null | tr -d ' '; }
rm -f "$TMPROOT/ownend.release"
gate_in_background ownend "$TMPROOT/hardstop-deadlines" "$OWNBIN"
_held3333o="no"
if [ ! -s "$TMPROOT/ownend.rc" ] && [ -n "$_gate3333" ] && [ -n "$_run3333" ]; then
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
  _gave3333o="$(sed -n 's/.*(bash gave \(-\{0,1\}[0-9][0-9]*\) for the run).*/\1/p' <<< "$o3333o")"
  _route3333o="refused in its own words, having lost the exit code of its run (bash gave ${_gave3333o:-an unread value} for it)"
else _route3333o="passed on what its run said"; fi
echo "SUITE-NOTE bash ${BASH_VERSION%%(*} on $(uname -s): a gate whose run ended by itself as its stop came ${_route3333o} (exit ${c3333o:-unread}) (#3333)"
if [ "$_held3333o" = yes ] && [ "$c3333o" = 2 ] && grep -q 'the staged run refused this push' <<< "$o3333o" && ! grep -q 'Killed' <<< "$o3333o"; then
  check "#3333 a run that ends by itself as the stop comes is refused with exit 2 and its own words, never passed on under a code bash made up" ok
else
  check "#3333 a run that ends by itself as the stop comes is refused with exit 2 and its own words, never passed on under a code bash made up" "exit=${c3333o:-unread} the gate was held: $_held3333o left behind:$(gate_left "$TMPROOT/ownend.tmp") out=$o3333o"
fi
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
