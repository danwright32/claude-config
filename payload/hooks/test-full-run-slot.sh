#!/usr/bin/env bash
# test-full-run-slot.sh: whole runs of run-all-tests.sh take one Mac wide slot, so parallel full runs
# queue instead of competing (claude-config#2012).
#
# On 2026-11-01 five builders each ran the full suite at once: load averages of 270 to 410 on 12
# cores, one run finishing 9 of 243 suites in 30 minutes, and test-merge-when-ready.sh stopped at its
# own wall clock by load alone. Every case here runs a COPY of the runner inside a throwaway git
# repository holding one fixture suite, so a "whole run" is a whole run of that repository, and the
# slot's folder is a throwaway one (HOOK_TESTS_SLOT_DIR), never this Mac's real slot.
#
# Waits are on conditions (lib/hang-wait.sh), never fixed sleeps (L290). The cases that would
# otherwise wait out a bound read an injected clock and sleep instead (HOOK_TESTS_SLOT_NOW,
# HOOK_TESTS_SLOT_SLEEP, L524), so they cost no real time.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$DIR/run-all-tests.sh"

# The code under test is the runner and lib/full-run-slot.sh, which the runner sources. The runner
# runs on without the library (failing open), so its absence is refused here by name.
if [ ! -f "$DIR/lib/full-run-slot.sh" ] || [ ! -f "$DIR/lib/merge-turn.sh" ]; then
  echo "FAIL: test-full-run-slot: lib/full-run-slot.sh or lib/merge-turn.sh is missing beside the runner, so the slot cannot be tested."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
if [ ! -f "$DIR/lib/suite-deadline.sh" ]; then
  echo "FAIL: test-full-run-slot: no helper at $DIR/lib/suite-deadline.sh, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$DIR/lib/suite-deadline.sh"
suite_deadline_arm || exit $?
. "$DIR/lib/hang-wait.sh" || {
  echo "FAIL: test-full-run-slot: lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check(){ # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [ "$2" = "ok" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
has(){ # has <description> <fixed text> <output>
  case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no '$2' in: $3" ;; esac
}
lacks(){ # lacks <description> <fixed text> <output>
  case "$3" in *"$2"*) check "$1" "'$2' was said: $3" ;; *) check "$1" ok ;; esac
}

T="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.full-run-slot.XXXXXXXX")" || T=""
case "${T%/}" in
  ''|/|"${HOME%/}") echo "test-full-run-slot: refusing to run: throwaway directory came back as '$T'." >&2; exit 2 ;;
esac
# Every stand in holder writes its pid into one folder, and cleanup reads it there: new_holder is
# called inside $(...), so a list it kept in a variable would be lost on return.
mkdir -p "$T/holders"
cleanup(){
  local f
  for f in "$T"/holders/*; do [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null; done
  rm -rf "$T"
}
trap cleanup EXIT

# Every fixture run gets a config folder of its own, so none of them brackets the real ~/.claude.
. "$DIR/lib/fixture-runner-home.sh" && fixture_runner_home "$T/home" || {
  echo "FAIL: test-full-run-slot: could not give the fixture runs a config folder of their own. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export CLAUDE_ISSUE_SPOOL_DIR="$T/spool"; mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
export HOOK_TESTS_FLAKY_OUTPUT="$T/flaky"
unset HOOK_TESTS_DEADLINE HOOK_TESTS_DEADLINE_RESERVE HOOK_TESTS_JOB_STARTED HOOK_TESTS_NOW GITHUB_ACTIONS GITHUB_WORKFLOW_REF GITHUB_JOB
unset HOOK_TESTS_SLOT HOOK_TESTS_SLOT_WAIT HOOK_TESTS_SLOT_STILL HOOK_TESTS_SLOT_HOLD HOOK_TESTS_SLOT_POLL HOOK_TESTS_SLOT_SAY_EVERY HOOK_TESTS_SLOT_NOW HOOK_TESTS_SLOT_SLEEP

# The fixture repository: the runner and its libraries copied in, and one suite, all tracked, so the
# copy's own `git rev-parse` finds this repository and a bare run of it is a whole run.
FX="$T/fx"
mkdir -p "$FX/payload/hooks"
cp "$RUNNER" "$FX/payload/hooks/run-all-tests.sh"
cp -RL "$DIR/lib" "$FX/payload/hooks/lib"
cat > "$FX/payload/hooks/test-a.sh" <<'SUITE'
#!/usr/bin/env bash
# Marks that it ran. In the race case it also records whether another copy of itself was inside at
# the same moment, waiting up to a bound for the other copy to arrive, so two runs that are NOT
# queued always overlap here however loaded the Mac is.
[ -n "${SLOT_MARK:-}" ] && : > "$SLOT_MARK"
if [ -n "${SLOT_RACE:-}" ]; then
  : > "$SLOT_RACE/arrived.$$"
  if mkdir "$SLOT_RACE/inside" 2>/dev/null; then
    # Queued correctly, the other copy never arrives while this one is inside, so the window runs
    # out (status 1); the other copy arriving inside it is the overlap.
    . "$(dirname "$0")/lib/hang-wait.sh"
    window_wait 3 '[ "$(ls "$SLOT_RACE" | grep -c "^arrived\.")" -ge 2 ]'; ran_out=$?
    [ "$ran_out" = 1 ] || echo OVERLAP >> "$SLOT_RACE/log"
    rm -f "$SLOT_RACE/arrived.$$"
    rmdir "$SLOT_RACE/inside"
  else
    echo OVERLAP >> "$SLOT_RACE/log"
  fi
  echo done >> "$SLOT_RACE/log"
fi
echo "SUITE-RESULT passed=1 failed=0"
SUITE
chmod +x "$FX/payload/hooks/test-a.sh"
git -C "$FX" init -q 2>/dev/null
git -C "$FX" add -A >/dev/null 2>&1
git -C "$FX" -c user.email=t@t -c user.name=t commit -q -m fixture >/dev/null 2>&1
FXR="$FX/payload/hooks/run-all-tests.sh"

SLOT="$T/slot"
# A run of the fixture copy as a person types it: a fresh shell (no HOOK_TESTS_RUNNING), not CI.
fx_run(){ # fx_run <output file> [env assignments...] [-- runner args...]
  local out="$1"; shift
  local envs=() args=()
  while [ $# -gt 0 ]; do
    if [ "$1" = "--" ]; then shift; args=("$@"); break; fi
    envs+=("$1"); shift
  done
  env -u HOOK_TESTS_RUNNING -u CI -u HOOK_TESTS_ROOT HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=2 \
    HOOK_TESTS_SLOT_DIR="$SLOT" ${envs[@]+"${envs[@]}"} bash "$FXR" ${args[@]+"${args[@]}"} > "$out" 2>&1
}

# A process that holds the slot, standing in for another builder's full run. Started from a subshell
# that exits at once, so it is not this shell's child: when it dies something else reaps it, and a
# dead holder is gone rather than a zombie that still answers kill -0.
new_holder(){ # new_holder <name> -> its pid, also kept in $T/holders/<name> for cleanup
  # The subshell writes nowhere either, so nothing it does after the fork can reach a pipe (#2040).
  ( sleep 900 > /dev/null 2>&1 < /dev/null & printf '%s\n' "$!" > "$T/holders/$1" ) </dev/null >/dev/null 2>&1
  cat "$T/holders/$1"
}
# A ticket in the slot's queue for pid $1, through the queue's own writer, marked as holding the turn
# since epoch $3 so "held for" has a known value.
hold_slot(){ # hold_slot <pid> <worktree label> <held since> [seconds it may hold]
  ( . "$DIR/lib/merge-turn.sh"
    TURN_PID="$1"; TURN_PID_START=""; TURN_LIMIT="${4:-}"
    MWR_TURN_DIR="$SLOT" turn_open "full-run"
    turn_join "$2" "$3" || exit 1
    turn_look "$3" 999999 )
}
tickets(){ # the live ticket files in the slot's queue, one per line
  local f
  for f in "$SLOT"/full-run/*; do case "${f##*/}" in ''|*[!0-9]*) ;; *) printf '%s\n' "${f##*/}" ;; esac; done
}
clear_slot(){ rm -rf "$SLOT"; }

# An injected clock: each call prints the epoch in the file and moves it on by 30 seconds, a step
# this suite sets (not measured).
CLOCK="$T/clock"; printf '1000000\n' > "$T/clock.now"
cat > "$CLOCK" <<CLK
#!/usr/bin/env bash
n="\$(cat "$T/clock.now")"; printf '%s\n' "\$(( n + 30 ))" > "$T/clock.now"; printf '%s\n' "\$n"
CLK
chmod +x "$CLOCK"

# ---- 1. a whole run waits for a live holder, says for whom, and refuses at its bound -------------
clear_slot
HP="$(new_holder hp1)"
hold_slot "$HP" "/work/trees/other-builder" 999700 || check "fixture: the holder's ticket was written" "turn_join failed"
# And a second run already waiting behind it, so this run is third in line.
HW="$(new_holder hw1)"
hold_slot "$HW" "/work/trees/second-builder" 999800 || check "fixture: the second waiter's ticket was written" "turn_join failed"
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark1"
fx_run "$T/out1" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP=true HOOK_TESTS_SLOT_WAIT=150 HOOK_TESTS_SLOT_SAY_EVERY=60 SLOT_MARK="$T/mark1"; rc1=$?
o1="$(cat "$T/out1")"
[ "$rc1" -eq 75 ] && check "#2012 a whole run that waited out its bound exits 75, refused rather than run" ok \
  || check "#2012 a whole run that waited out its bound exits 75, refused rather than run" "exit=$rc1 out=$o1"
[ ! -f "$T/mark1" ] && check "#2012 a refused run ran no suite" ok || check "#2012 a refused run ran no suite" "the suite ran: $o1"
has "#2012 the wait is said at once, naming the slot" "waiting for this Mac's full suite slot" "$o1"
has "#2012 the wait names the holder's pid" "pid $HP" "$o1"
has "#2012 the wait names the holder's worktree" "/work/trees/other-builder" "$o1"
has "#2012 the wait says how long the holder has held it" "has held it for 5m, and 1 other run is waiting ahead of this one." "$o1"
has "#2012 a heartbeat says it is still waiting, with the time so far" "still waiting for this Mac's full suite slot, 1m so far" "$o1"
has "#2012 the refusal is plain and names the bound" "REFUSED" "$o1"
has "#2012 the refusal names the way to a focused check that never waits" "never waits for the slot" "$o1"
[ "$(tickets | wc -l | tr -d ' ')" = 2 ] && check "#2012 a refused run leaves its place in the queue, only the two ahead of it remain" ok \
  || check "#2012 a refused run leaves its place in the queue, only the two ahead of it remain" "tickets: $(tickets | tr '\n' ' ')"

# ---- 2. a holder that died frees the slot (L409) -------------------------------------------------
clear_slot
HD="$(new_holder hp2)"
hold_slot "$HD" "/work/trees/crashed" "$(date +%s)"
kill -9 "$HD" 2>/dev/null
hang_wait '! kill -0 "$HD" 2>/dev/null' || check "fixture: the dead holder really ended" "pid $HD still answers"
rm -f "$T/mark2"
fx_run "$T/out2" HOOK_TESTS_SLOT_POLL=0.1 SLOT_MARK="$T/mark2"; rc2=$?
o2="$(cat "$T/out2")"
{ [ "$rc2" -eq 0 ] && [ -f "$T/mark2" ]; } && check "#2012 a holder that died does not hold the slot: the run goes ahead" ok \
  || check "#2012 a holder that died does not hold the slot: the run goes ahead" "exit=$rc2 out=$o2"
has "#2012 passing over a dead holder is said, with its pid" "pid $HD) is no longer running" "$o2"
[ -z "$(tickets)" ] && check "#2012 a finished run gives the slot back" ok || check "#2012 a finished run gives the slot back" "tickets: $(tickets | tr '\n' ' ')"

# ---- 3. a holder that finishes hands the slot on, and the waiter says how long it waited ---------
clear_slot
HR="$(new_holder hp3)"
hold_slot "$HR" "/work/trees/finishing" 999970
cat > "$T/release-sleep" <<REL
#!/usr/bin/env bash
# The holder finishing normally is its ticket leaving the queue, which is what turn_leave does.
for f in "$SLOT"/full-run/*; do case "\${f##*/}" in ''|*[!0-9]*) ;; *) grep -q "^pid $HR\$" "\$f" && rm -f "\$f" "\$f.head" ;; esac; done
REL
chmod +x "$T/release-sleep"
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark3"
fx_run "$T/out3" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP="$T/release-sleep" SLOT_MARK="$T/mark3"; rc3=$?
o3="$(cat "$T/out3")"
{ [ "$rc3" -eq 0 ] && [ -f "$T/mark3" ]; } && check "#2012 once the holder finishes, the waiting run takes the slot and runs" ok \
  || check "#2012 once the holder finishes, the waiting run takes the slot and runs" "exit=$rc3 out=$o3"
has "#2012 the run says it took the slot and how long it waited" "took this Mac's full suite slot after waiting" "$o3"

# ---- 4. two whole runs racing for the slot never overlap (assume it runs twice) ------------------
# The control first (L1): with the slot off, the same two runs DO overlap, so the fixture can see an
# overlap and a clean log below is the slot's doing.
clear_slot
mkdir -p "$T/race0"
fx_run "$T/out4c0" HOOK_TESTS_SLOT=0 SLOT_RACE="$T/race0" &
r0a=$!
fx_run "$T/out4c1" HOOK_TESTS_SLOT=0 SLOT_RACE="$T/race0" &
r0b=$!
wait "$r0a"; wait "$r0b"
grep -q OVERLAP "$T/race0/log" 2>/dev/null && check "#2012 (control) two whole runs with the slot off do overlap in the fixture" ok \
  || check "#2012 (control) two whole runs with the slot off do overlap in the fixture" "log: $(cat "$T/race0/log" 2>/dev/null)"
clear_slot
mkdir -p "$T/race"
fx_run "$T/out4a" HOOK_TESTS_SLOT_POLL=0.1 SLOT_RACE="$T/race" &
ra=$!
fx_run "$T/out4b" HOOK_TESTS_SLOT_POLL=0.1 SLOT_RACE="$T/race" &
rb=$!
wait "$ra"; rca=$?
wait "$rb"; rcb=$?
o4="$(cat "$T/out4a" "$T/out4b")"
{ [ "$rca" -eq 0 ] && [ "$rcb" -eq 0 ]; } && check "#2012 both racing runs finish green" ok \
  || check "#2012 both racing runs finish green" "exits $rca $rcb out=$o4"
[ "$(grep -c '^done$' "$T/race/log" 2>/dev/null)" = 2 ] && check "#2012 both racing runs ran their suite" ok \
  || check "#2012 both racing runs ran their suite" "log: $(cat "$T/race/log" 2>/dev/null)"
grep -q OVERLAP "$T/race/log" 2>/dev/null && check "#2012 two whole runs never run their suites at the same moment" "they overlapped: $o4" \
  || check "#2012 two whole runs never run their suites at the same moment" ok
[ "$(printf '%s\n' "$o4" | grep -c "waiting for this Mac's full suite slot")" -ge 1 ] && check "#2012 the run that lost the race said it was waiting" ok \
  || check "#2012 the run that lost the race said it was waiting" "out=$o4"
[ -z "$(tickets)" ] && check "#2012 both racing runs gave the slot back" ok || check "#2012 both racing runs gave the slot back" "tickets: $(tickets | tr '\n' ' ')"

# ---- 5. focused and nested runs never wait behind a full run -------------------------------------
clear_slot
HF="$(new_holder hp5)"
hold_slot "$HF" "/work/trees/full-run" "$(date +%s)"
# The control (L1): with this holder in place a WHOLE run really is held, so the runs below that go
# ahead do so because they are focused, not because the holder was passed over. A wait of 0 refuses
# on the first look that finds the slot held.
fx_run "$T/out5ctl" HOOK_TESTS_SLOT_WAIT=0; rc5ctl=$?
[ "$rc5ctl" -eq 75 ] && check "#2012 (control) a whole run with this holder in place is held" ok \
  || check "#2012 (control) a whole run with this holder in place is held" "exit=$rc5ctl out=$(cat "$T/out5ctl")"
rm -f "$T/mark5a"
fx_run "$T/out5a" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=5 SLOT_MARK="$T/mark5a" -- "$FX/payload/hooks"; rc5a=$?
o5a="$(cat "$T/out5a")"
{ [ "$rc5a" -eq 0 ] && [ -f "$T/mark5a" ]; } && check "#2012 a run naming a folder of one suite runs at once while a full run holds the slot" ok \
  || check "#2012 a run naming a folder of one suite runs at once while a full run holds the slot" "exit=$rc5a out=$o5a"
lacks "#2012 a run naming a folder of one suite does not wait" "waiting for this Mac's full suite slot" "$o5a"
rm -f "$T/mark5b"
fx_run "$T/out5b" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=5 CI=true SLOT_MARK="$T/mark5b"; rc5b=$?
o5b="$(cat "$T/out5b")"
{ [ "$rc5b" -eq 0 ] && [ -f "$T/mark5b" ]; } && check "#2012 a whole run under CI, which owns its runner, does not wait" ok \
  || check "#2012 a whole run under CI, which owns its runner, does not wait" "exit=$rc5b out=$o5b"
rm -f "$T/mark5c"
fx_run "$T/out5c" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=5 HOOK_TESTS_SLOT=0 SLOT_MARK="$T/mark5c"; rc5c=$?
{ [ "$rc5c" -eq 0 ] && [ -f "$T/mark5c" ]; } && check "#2012 HOOK_TESTS_SLOT=0 turns the slot off for one run" ok \
  || check "#2012 HOOK_TESTS_SLOT=0 turns the slot off for one run" "exit=$rc5c out=$(cat "$T/out5c")"
# A run named a tree in HOOK_TESTS_ROOT reads a tree of somebody's choosing, never this Mac's whole
# run, so it does not queue. The runner takes the name out of its suites' environment before it
# decides about the slot (claude-config#5509), so this holds only while it decides on what it read.
rm -f "$T/mark5e"
fx_run "$T/out5e" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=5 HOOK_TESTS_ROOT="$FX" SLOT_MARK="$T/mark5e"; rc5e=$?
{ [ "$rc5e" -eq 0 ] && [ -f "$T/mark5e" ]; } && check "#5509 a whole run named a tree in HOOK_TESTS_ROOT runs at once while a full run holds the slot" ok \
  || check "#5509 a whole run named a tree in HOOK_TESTS_ROOT runs at once while a full run holds the slot" "exit=$rc5e out=$(cat "$T/out5e")"
# A run started from inside the run holding the slot (a suite running the runner on a fixture, with
# the marker wiped) must not queue behind its own ancestor, which would wait until it refused.
clear_slot
hold_slot "$$" "/work/trees/this-suite" "$(date +%s)"
rm -f "$T/mark5d"
fx_run "$T/out5d" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=5 SLOT_MARK="$T/mark5d"; rc5d=$?
o5d="$(cat "$T/out5d")"
{ [ "$rc5d" -eq 0 ] && [ -f "$T/mark5d" ]; } && check "#2012 a whole run started beneath the slot's holder runs at once" ok \
  || check "#2012 a whole run started beneath the slot's holder runs at once" "exit=$rc5d out=$o5d"
lacks "#2012 a run beneath the holder does not wait on its own ancestor" "waiting for this Mac's full suite slot" "$o5d"
[ "$(tickets | wc -l | tr -d ' ')" = 1 ] && check "#2012 a run beneath the holder takes no place in the queue" ok \
  || check "#2012 a run beneath the holder takes no place in the queue" "tickets: $(tickets | tr '\n' ' ')"

# ---- 6. a holder past the hold bound is passed over (L523) ---------------------------------------
clear_slot
HS="$(new_holder hp6)"
hold_slot "$HS" "/work/trees/stuck" 999000
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark6"
fx_run "$T/out6" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP=true HOOK_TESTS_SLOT_HOLD=600 SLOT_MARK="$T/mark6"; rc6=$?
o6="$(cat "$T/out6")"
{ [ "$rc6" -eq 0 ] && [ -f "$T/mark6" ]; } && check "#2012 a live holder past HOOK_TESTS_SLOT_HOLD is passed over and the run goes ahead" ok \
  || check "#2012 a live holder past HOOK_TESTS_SLOT_HOLD is passed over and the run goes ahead" "exit=$rc6 out=$o6"
has "#2012 passing over a holder past its bound is said, naming its worktree" "the large run in /work/trees/stuck" "$o6"

# ---- 7. a waiting run stopped by a signal leaves the queue --------------------------------------
clear_slot
HK="$(new_holder hp7)"
# Marked on the real clock, since this run reads the real clock: an injected epoch here reads as a
# holder decades past its bound, and is passed over.
hold_slot "$HK" "/work/trees/long" "$(date +%s)"
# Started directly rather than through fx_run, so $! is the runner itself (env execs it), which is
# what a signal has to reach.
env -u HOOK_TESTS_RUNNING -u CI -u HOOK_TESTS_ROOT HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=2 \
  HOOK_TESTS_SLOT_DIR="$SLOT" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=600 bash "$FXR" > "$T/out7" 2>&1 &
rk=$!
hang_wait 'grep -q "waiting for this Mac" "$T/out7" 2>/dev/null' || check "fixture: the run reached its wait" "out=$(cat "$T/out7")"
[ "$(tickets | wc -l | tr -d ' ')" = 2 ] && check "#2012 a waiting run holds a place in the queue" ok \
  || check "#2012 a waiting run holds a place in the queue" "tickets: $(tickets | tr '\n' ' ')"
# The suite pile check asks the slot which runs are only waiting, so it never names one for killing
# while a run holds the slot ahead of it (claude-config#4676): the holder, then this run, by the pid
# the process table shows for it.
line_now(){ ( . "$DIR/lib/merge-turn.sh" && . "$DIR/lib/full-run-slot.sh" && HOOK_TESTS_SLOT_DIR="$SLOT" full_run_slot_line ) 2>&1; }
w7="$(line_now)"
printf '%s\n' "$w7" > "$T/line7"
if awk -v h="$HK" -v r="$rk" 'NR == 1 && !($1 == "held" && $2 == h && $3 ~ /^[0-9]+$/) { bad = 1 }
    NR == 2 && !($1 == "waits" && $2 == r && $3 ~ /^[0-9]+$/) { bad = 1 } END { exit bad || NR != 2 }' "$T/line7"; then
  check "#4676 the slot lists the holder as holding and this run as waiting, by the runner's own pid" ok
else check "#4676 the slot lists the holder as holding and this run as waiting, by the runner's own pid" "listed: '$w7', the runner is $rk, the holder $HK"; fi
# And the pile check, handed a table where that runner has waited twice the age limit behind the
# holder, spares it.
printf '%s     1 00:10:00 sleep 900\n%s     1 02:00:00 /bin/bash %s\n' "$HK" "$rk" "$FXR" > "$T/table7"
pile7(){ ( . "$DIR/lib/suite-pile.sh" && . "$DIR/lib/merge-turn.sh" && . "$DIR/lib/full-run-slot.sh" && export HOOK_TESTS_SLOT_DIR="$SLOT" SYNC_PS_FIXTURE="$T/table7" \
  && suite_pile_table | suite_pile_scan 3600 8 | suite_pile_kill_pids ) 2>&1; }
k7="$(pile7)"
[ -z "$k7" ] && check "#4676 the pile check does not name a run waiting for the slot" ok \
  || check "#4676 the pile check does not name a run waiting for the slot" "named: $k7"
kill -TERM "$rk" 2>/dev/null; wait "$rk" 2>/dev/null
# Control: once the run has left the line, the same table names it.
k7="$(pile7)"
[ "$k7" = "$rk" ] && check "#4676 and once it has left the line, the same table names it" ok \
  || check "#4676 and once it has left the line, the same table names it" "named: '$k7'"
[ "$(tickets | wc -l | tr -d ' ')" = 1 ] && check "#2012 a waiting run stopped by TERM gives up its place" ok \
  || check "#2012 a waiting run stopped by TERM gives up its place" "tickets: $(tickets | tr '\n' ' ')"

# ---- 8. a slot nobody can write fails open, and says so ------------------------------------------
: > "$T/not-a-dir"; rm -f "$T/mark8"
fx_run "$T/out8" HOOK_TESTS_SLOT_DIR="$T/not-a-dir/slot" SLOT_MARK="$T/mark8"; rc8=$?
o8="$(cat "$T/out8")"
{ [ "$rc8" -eq 0 ] && [ -f "$T/mark8" ]; } && check "#2012 a slot folder that cannot be made does not stop the run" ok \
  || check "#2012 a slot folder that cannot be made does not stop the run" "exit=$rc8 out=$o8"
has "#2012 running without the slot is said" "could not take a place in this Mac's full suite slot" "$o8"

# ---- 9. settings nobody can read are refused, not guessed ----------------------------------------
clear_slot
fx_run "$T/out9" HOOK_TESTS_SLOT_WAIT=soon; rc9=$?
o9="$(cat "$T/out9")"
[ "$rc9" -eq 1 ] && check "#2012 HOOK_TESTS_SLOT_WAIT that is not a number is refused" ok \
  || check "#2012 HOOK_TESTS_SLOT_WAIT that is not a number is refused" "exit=$rc9 out=$o9"
has "#2012 the refusal names the setting" "HOOK_TESTS_SLOT_WAIT='soon'" "$o9"
fx_run "$T/out9b" HOOK_TESTS_SLOT=maybe; rc9b=$?
[ "$rc9b" -eq 1 ] && check "#2012 HOOK_TESTS_SLOT other than 0 or 1 is refused" ok \
  || check "#2012 HOOK_TESTS_SLOT other than 0 or 1 is refused" "exit=$rc9b out=$(cat "$T/out9b")"

# ---- 10. the scanners gate starts its suites itself, never through the runner --------------------
# So a push is never held behind somebody's full run in the slot, and its time budget
# (_sc_budget_default in scanners-before-push.sh, a setting, not measured) is spent
# only on its own scanners (and on the suite lock, which it already waits for and names).
_sc_run_line="$(grep -E '^_SC_RUN=' "$DIR/scanners-before-push.sh")"
if [ -z "$_sc_run_line" ]; then
  check "#2012 the scanners gate's suite command was found" "no _SC_RUN= line in scanners-before-push.sh"
else
  lacks "#2012 the scanners gate runs each scanner directly, so the full run slot never holds a push" "run-all-tests" "$_sc_run_line"
fi

# ---- 11. a folder run selecting half the tree's suites or more queues; a small one never does -----
# claude-config#2034. `run-all-tests.sh payload/hooks` selected 159 of the tree's 250 suites on
# 2026-11-01, yet skipped the slot because it named a folder, so a builder treating it as its full run
# still competed with every other. Each fixture here is a repository of its own, so its share is
# known: FX2 holds 9 suites (6 in payload/hooks, 1 in tests, 2 in tools), FX3 holds 3 (1 in
# payload/hooks, 2 in tools).
make_fx(){ # make_fx <repository> <suite path inside it>...
  local fx="$1" s
  shift
  mkdir -p "$fx/payload/hooks"
  cp "$RUNNER" "$fx/payload/hooks/run-all-tests.sh"
  cp -RL "$DIR/lib" "$fx/payload/hooks/lib"
  for s in "$@"; do
    mkdir -p "$fx/${s%/*}"
    printf '%s\n' '#!/usr/bin/env bash' '[ -n "${SLOT_MARK:-}" ] && : > "$SLOT_MARK"' 'echo "SUITE-RESULT passed=1 failed=0"' > "$fx/$s"
    chmod +x "$fx/$s"
  done
  git -C "$fx" init -q 2>/dev/null
  git -C "$fx" add -A >/dev/null 2>&1
  git -C "$fx" -c user.email=t@t -c user.name=t commit -q -m fixture >/dev/null 2>&1
}
FX2="$T/fx2"
make_fx "$FX2" payload/hooks/test-h1.sh payload/hooks/test-h2.sh payload/hooks/test-h3.sh \
  payload/hooks/test-h4.sh payload/hooks/test-h5.sh payload/hooks/test-h6.sh \
  tests/test-t1.sh tools/test-o1.sh tools/test-o2.sh
FX3="$T/fx3"
make_fx "$FX3" payload/hooks/test-a.sh tools/test-b.sh tools/test-c.sh
# Six suites outside any of these repositories, as a suite's own fixture folder is.
mkdir -p "$T/outside"
for _n in 1 2 3 4 5 6; do
  printf '%s\n' '#!/usr/bin/env bash' '[ -n "${SLOT_MARK:-}" ] && : > "$SLOT_MARK"' 'echo "SUITE-RESULT passed=1 failed=0"' > "$T/outside/test-x$_n.sh"
done
fx2_run(){ FXR="$FX2/payload/hooks/run-all-tests.sh" fx_run "$@"; }
fx3_run(){ FXR="$FX3/payload/hooks/run-all-tests.sh" fx_run "$@"; }
# held <exit> <mark file>: a run that queued behind the holder refuses at once (wait 0) with 75 and
# runs nothing.
held(){ [ "$1" -eq 75 ] && [ ! -f "$2" ]; }
ran_free(){ [ "$1" -eq 0 ] && [ -f "$2" ]; }

clear_slot
HB="$(new_holder hp11)"
hold_slot "$HB" "/work/trees/full-run" "$(date +%s)"

rm -f "$T/mark11a"
fx2_run "$T/out11a" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11a" -- "$FX2/payload/hooks"; rc=$?
o11a="$(cat "$T/out11a")"
held "$rc" "$T/mark11a" && check "#2034 a folder run selecting most of the tree's suites (6 of 9) queues behind a full run" ok \
  || check "#2034 a folder run selecting most of the tree's suites (6 of 9) queues behind a full run" "exit=$rc out=$o11a"
has "#2034 a queued folder run says why it queued, with its share" "selects 6 of the 9 suites" "$o11a"

rm -f "$T/mark11b"
( cd "$FX2" && fx2_run "$T/out11b" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11b" -- payload/hooks ); rc=$?
held "$rc" "$T/mark11b" && check "#2034 the same folder named by a relative path queues too" ok \
  || check "#2034 the same folder named by a relative path queues too" "exit=$rc out=$(cat "$T/out11b")"

rm -f "$T/mark11c"
fx2_run "$T/out11c" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11c" -- "$FX2/tools"; rc=$?
o11c="$(cat "$T/out11c")"
ran_free "$rc" "$T/mark11c" && check "#2034 a folder run of two suites never waits behind a full run" ok \
  || check "#2034 a folder run of two suites never waits behind a full run" "exit=$rc out=$o11c"
lacks "#2034 a small folder run does not say it is waiting" "waiting for this Mac's full suite slot" "$o11c"

rm -f "$T/mark11d"
fx2_run "$T/out11d" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11d" -- "$FX2/tests" "$FX2/tools"; rc=$?
ran_free "$rc" "$T/mark11d" && check "#2034 a run of three suites, a third of the tree, never waits" ok \
  || check "#2034 a run of three suites, a third of the tree, never waits" "exit=$rc out=$(cat "$T/out11d")"

rm -f "$T/mark11e"
fx3_run "$T/out11e" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11e" -- "$FX3/tools"; rc=$?
ran_free "$rc" "$T/mark11e" && check "#2034 two suites never wait even when they are most of a small tree (2 of 3)" ok \
  || check "#2034 two suites never wait even when they are most of a small tree (2 of 3)" "exit=$rc out=$(cat "$T/out11e")"

rm -f "$T/mark11f"
fx2_run "$T/out11f" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11f" -- "$T/outside"; rc=$?
ran_free "$rc" "$T/mark11f" && check "#2034 suites outside the repository count for nothing: six of them never wait" ok \
  || check "#2034 suites outside the repository count for nothing: six of them never wait" "exit=$rc out=$(cat "$T/out11f")"

rm -f "$T/mark11g"
fx2_run "$T/out11g" HOOK_TESTS_SLOT_WAIT=0 CI=true SLOT_MARK="$T/mark11g" -- "$FX2/payload/hooks"; rc=$?
ran_free "$rc" "$T/mark11g" && check "#2034 a large folder run under CI does not wait" ok \
  || check "#2034 a large folder run under CI does not wait" "exit=$rc out=$(cat "$T/out11g")"
rm -f "$T/mark11h"
fx2_run "$T/out11h" HOOK_TESTS_SLOT_WAIT=0 HOOK_TESTS_SLOT=0 SLOT_MARK="$T/mark11h" -- "$FX2/payload/hooks"; rc=$?
ran_free "$rc" "$T/mark11h" && check "#2034 HOOK_TESTS_SLOT=0 lets a large folder run skip the slot" ok \
  || check "#2034 HOOK_TESTS_SLOT=0 lets a large folder run skip the slot" "exit=$rc out=$(cat "$T/out11h")"
# A run a suite starts inside another run is handed HOOK_TESTS_RUNNING but no longer the outer run's
# HOOK_TESTS_SLOT=0 (claude-config#5509), so the marker alone must keep it out of the queue.
rm -f "$T/mark11n"
fx2_run "$T/out11n" HOOK_TESTS_SLOT_WAIT=0 HOOK_TESTS_RUNNING=1 SLOT_MARK="$T/mark11n" -- "$FX2/payload/hooks"; rc=$?
ran_free "$rc" "$T/mark11n" && check "#5509 a large folder run started inside another run, with no slot setting of its own, does not wait" ok \
  || check "#5509 a large folder run started inside another run, with no slot setting of its own, does not wait" "exit=$rc out=$(cat "$T/out11n")"

# Beneath the holder: a large folder run started inside the run that holds the slot.
clear_slot
hold_slot "$$" "/work/trees/this-suite" "$(date +%s)"
rm -f "$T/mark11i"
fx2_run "$T/out11i" HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark11i" -- "$FX2/payload/hooks"; rc=$?
o11i="$(cat "$T/out11i")"
ran_free "$rc" "$T/mark11i" && check "#2034 a large folder run beneath the slot's holder runs at once" ok \
  || check "#2034 a large folder run beneath the slot's holder runs at once" "exit=$rc out=$o11i"
lacks "#2034 a large folder run beneath the holder does not wait on its own ancestor" "waiting for this Mac's full suite slot" "$o11i"

# With nobody holding it, the large folder run takes the slot, runs, and gives it back.
clear_slot
rm -f "$T/mark11j"
fx2_run "$T/out11j" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=5 SLOT_MARK="$T/mark11j" -- "$FX2/payload/hooks"; rc=$?
ran_free "$rc" "$T/mark11j" && check "#2034 a large folder run with the slot free takes it and runs" ok \
  || check "#2034 a large folder run with the slot free takes it and runs" "exit=$rc out=$(cat "$T/out11j")"
[ -z "$(tickets)" ] && check "#2034 a large folder run gives the slot back" ok || check "#2034 a large folder run gives the slot back" "tickets: $(tickets | tr '\n' ' ')"

# The premise, re-measured on the real tree every run (L316): `payload/hooks`, the folder run the
# issue is about, still selects at least the share the runner queues at. Counted as discovery counts,
# every tracked test-*.sh.
_share="$(sed -n 's/^FOLDER_RUN_SLOT_SHARE=\([0-9][0-9]*\).*/\1/p' "$RUNNER")"
_share="${_share%%$'\n'*}"
_real="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -z "$_share" ]; then
  check "#2034 the runner states the share a folder run queues at" "no FOLDER_RUN_SLOT_SHARE= line in $RUNNER"
elif [ -z "$_real" ]; then
  echo "SUITE-PART-UNMEASURED #2034 premise: $DIR is not in a claude-config checkout, so the real tree's share for payload/hooks cannot be counted here"
else
  _all="$(git -C "$_real" ls-files | grep -c -E '(^|/)test-[^/]*\.sh$')"
  _hooks="$(git -C "$_real" ls-files | grep -c -E '^payload/hooks/test-[^/]*\.sh$')"
  [ $(( _hooks * 100 )) -ge $(( _all * _share )) ] && check "#2034 payload/hooks still holds at least ${_share}% of the real tree's suites, so a run of it queues" ok \
    || check "#2034 payload/hooks still holds at least ${_share}% of the real tree's suites, so a run of it queues" "$_hooks of $_all; re-measure the threshold in run-all-tests.sh"
fi

# ---- 12. a slot clock that prints no number refuses the run, never the real clock (#2828) --------
# The same class of fault as #2778: a wait started on the test clock and judged on the real one looks
# decades long, so the run was refused, or the holder passed over, for a reason that had nothing to
# do with the bad read.
clear_slot
HC="$(new_holder hp12)"
hold_slot "$HC" "/work/trees/clocked" 1000000
printf '#!/usr/bin/env bash\necho soon\n' > "$T/bad-clock"; chmod +x "$T/bad-clock"
rm -f "$T/mark12"
fx_run "$T/out12" HOOK_TESTS_SLOT_NOW="$T/bad-clock" HOOK_TESTS_SLOT_SLEEP=true HOOK_TESTS_SLOT_WAIT=0 SLOT_MARK="$T/mark12"; rc12=$?
o12="$(cat "$T/out12")"
[ "$rc12" -eq 1 ] && check "#2828 a slot clock printing no number refuses the run with exit 1" ok \
  || check "#2828 a slot clock printing no number refuses the run with exit 1" "exit=$rc12 out=$o12"
[ ! -f "$T/mark12" ] && check "#2828 a run refused over its clock ran no suite" ok || check "#2828 a run refused over its clock ran no suite" "the suite ran: $o12"
has "#2828 the refusal names the clock and what it printed" "HOOK_TESTS_SLOT_NOW ($T/bad-clock) printed 'soon'" "$o12"
has "#2828 the refusal is plain" "REFUSED" "$o12"
[ "$(tickets | wc -l | tr -d ' ')" = 1 ] && check "#2828 a run refused over its clock leaves no place in the queue" ok \
  || check "#2828 a run refused over its clock leaves no place in the queue" "tickets: $(tickets | tr '\n' ' ')"
# A clock that reads well and then goes blank part way through the wait: the run had a place, gives
# it back, and is refused at that read.
printf '0\n' > "$T/fading.n"
cat > "$T/fading-clock" <<CLK
#!/usr/bin/env bash
n="\$(cat "$T/fading.n")"; printf '%s\n' "\$(( n + 1 ))" > "$T/fading.n"
[ "\$n" -lt 3 ] && printf '1000000\n'
exit 0
CLK
chmod +x "$T/fading-clock"
rm -f "$T/mark12b"
fx_run "$T/out12b" HOOK_TESTS_SLOT_NOW="$T/fading-clock" HOOK_TESTS_SLOT_SLEEP=true HOOK_TESTS_SLOT_WAIT=600 SLOT_MARK="$T/mark12b"; rc12b=$?
o12b="$(cat "$T/out12b")"
[ "$rc12b" -eq 1 ] && check "#2828 a slot clock going blank mid wait refuses the run with exit 1" ok \
  || check "#2828 a slot clock going blank mid wait refuses the run with exit 1" "exit=$rc12b out=$o12b"
[ ! -f "$T/mark12b" ] && check "#2828 a run refused mid wait ran no suite" ok || check "#2828 a run refused mid wait ran no suite" "the suite ran: $o12b"
has "#2828 the mid wait refusal names what the clock printed" "printed ''" "$o12b"
[ "$(tickets | wc -l | tr -d ' ')" = 1 ] && check "#2828 a run refused mid wait gives its place back" ok \
  || check "#2828 a run refused mid wait gives its place back" "tickets: $(tickets | tr '\n' ' ')"
kill "$HC" 2>/dev/null

# ---- 13. a waiting run whose place was removed keeps the order it arrived in (#2828) -------------
# Another run reading this run's start time in a different time zone took it for a reused pid and
# removed its ticket; the run then joined again at the back, behind every run that arrived after it.
# W1 arrives, then W2 (a stand in), then W1's ticket is removed. When the holder ends, W1 must be next.
clear_slot
H13="$(new_holder hp13)"
hold_slot "$H13" "/work/trees/holder" "$(date +%s)"
env -u HOOK_TESTS_RUNNING -u CI -u HOOK_TESTS_ROOT HOOK_TESTS_TIMINGS= HOOK_TESTS_BUDGET=2 \
  HOOK_TESTS_SLOT_DIR="$SLOT" HOOK_TESTS_SLOT_POLL=0.1 HOOK_TESTS_SLOT_WAIT=40 SLOT_MARK="$T/mark13" bash "$FXR" > "$T/out13" 2>&1 &
w13=$!
hang_wait 'grep -q "waiting for this Mac" "$T/out13" 2>/dev/null' || check "fixture: the first waiter reached its wait" "out=$(cat "$T/out13")"
W13="$(new_holder hw13)"
hold_slot "$W13" "/work/trees/arrived-later" "$(date +%s)"
w1_ticket=""
for _t in $(tickets); do
  grep -q -e "^pid $H13\$" -e "^pid $W13\$" "$SLOT/full-run/$_t" || w1_ticket="$_t"
done
[ -n "$w1_ticket" ] && check "fixture: the first waiter's ticket was found" ok || check "fixture: the first waiter's ticket was found" "tickets: $(tickets | tr '\n' ' ')"
rm -f "$SLOT/full-run/$w1_ticket" "$SLOT/full-run/$w1_ticket.head"
hang_wait 'grep -q "took the same place back" "$T/out13" 2>/dev/null' || check "fixture: the first waiter noticed its place was removed" "out=$(cat "$T/out13")"
kill "$H13" 2>/dev/null
wait "$w13"; rc13=$?
o13="$(cat "$T/out13")"
{ [ "$rc13" -eq 0 ] && [ -f "$T/mark13" ]; } && check "#2828 a waiter whose place was removed is still served before a run that arrived after it" ok \
  || check "#2828 a waiter whose place was removed is still served before a run that arrived after it" "exit=$rc13 out=$o13"
has "#2828 taking its place back is said" "took the same place back" "$o13"
_left="$(tickets)"
{ [ "$(printf '%s\n' "$_left" | grep -c .)" = 1 ] && grep -q "^pid $W13\$" "$SLOT/full-run/$_left"; } \
  && check "#2828 the run that arrived later is still waiting, its place untouched" ok \
  || check "#2828 the run that arrived later is still waiting, its place untouched" "tickets: $(tickets | tr '\n' ' ')"
kill "$W13" 2>/dev/null

# ---- 14. a waiter that dies never holds up the runs behind it ------------------------------------
clear_slot
H14="$(new_holder hp14)"
hold_slot "$H14" "/work/trees/finishing" 999970
D14="$(new_holder hd14)"
hold_slot "$D14" "/work/trees/crashed-waiter" 999980
kill -9 "$D14" 2>/dev/null
hang_wait '! kill -0 "$D14" 2>/dev/null' || check "fixture: the dead waiter really ended" "pid $D14 still answers"
cat > "$T/release14" <<REL
#!/usr/bin/env bash
for f in "$SLOT"/full-run/*; do case "\${f##*/}" in ''|*[!0-9]*) ;; *) grep -q "^pid $H14\$" "\$f" && rm -f "\$f" "\$f.head" ;; esac; done
REL
chmod +x "$T/release14"
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark14"
fx_run "$T/out14" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP="$T/release14" HOOK_TESTS_SLOT_WAIT=600 SLOT_MARK="$T/mark14"; rc14=$?
o14="$(cat "$T/out14")"
{ [ "$rc14" -eq 0 ] && [ -f "$T/mark14" ]; } && check "#2828 a waiter that died ahead of this run does not hold it up once the holder ends" ok \
  || check "#2828 a waiter that died ahead of this run does not hold it up once the holder ends" "exit=$rc14 out=$o14"
has "#2828 passing over the dead waiter is said, with its pid" "pid $D14) is no longer running" "$o14"
[ -z "$(tickets)" ] && check "#2828 nothing is left in the queue" ok || check "#2828 nothing is left in the queue" "tickets: $(tickets | tr '\n' ' ')"

# ---- 15 to 17. the bound is on the line standing still, not on the whole wait (#2835) ------------
# A sleep that moves the line: every <every>th call it ends the lowest numbered ticket whose pid is
# listed in <pids file>, which is a run in front of this one finishing (turn_leave removes its
# ticket). The clock moves 30 seconds a look, so <every> calls are <every> x 30 seconds of the line.
# Every duration in 15 to 17 is set here, not measured.
line_mover(){ # line_mover <script> <pids file> <every>
  cat > "$1" <<MOVER
#!/usr/bin/env bash
c=\$(( \$(cat "$1.count" 2>/dev/null || echo 0) + 1 )); echo "\$c" > "$1.count"
[ \$(( c % $3 )) -eq 0 ] || exit 0
for n in \$(ls "$SLOT/full-run" | grep -E '^[0-9]+\$' | sort -n); do
  p="\$(sed -n 's/^pid //p' "$SLOT/full-run/\$n")"
  if grep -qx "\$p" "$2"; then rm -f "$SLOT/full-run/\$n" "$SLOT/full-run/\$n.head"; exit 0; fi
done
MOVER
  chmod +x "$1"; rm -f "$1.count"
}

# 15. Fourth in line behind three full runs of 25 minutes each (set here, not measured): the line
# moves every 25 minutes, so the run is served after 75, though that is past the hour the whole wait
# was once bounded by. Seen twice before #2835 (2026-11-11 and 12), both runs refused with nothing
# run while served in arrival order.
clear_slot
H15a="$(new_holder hp15a)"; H15b="$(new_holder hp15b)"; H15c="$(new_holder hp15c)"
hold_slot "$H15a" "/work/trees/first" 1000000 || check "fixture: the first run's ticket was written" "turn_join failed"
hold_slot "$H15b" "/work/trees/second" 1000000 || check "fixture: the second run's ticket was written" "turn_join failed"
hold_slot "$H15c" "/work/trees/third" 1000000 || check "fixture: the third run's ticket was written" "turn_join failed"
printf '%s\n%s\n%s\n' "$H15a" "$H15b" "$H15c" > "$T/pids15"
line_mover "$T/mover15" "$T/pids15" 50
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark15"
fx_run "$T/out15" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP="$T/mover15" HOOK_TESTS_SLOT_SAY_EVERY=600 SLOT_MARK="$T/mark15"; rc15=$?
o15="$(cat "$T/out15")"
{ [ "$rc15" -eq 0 ] && [ -f "$T/mark15" ]; } && check "#2835 a run fourth in line behind a moving line is served, however long the whole wait" ok \
  || check "#2835 a run fourth in line behind a moving line is served, however long the whole wait" "exit=$rc15 out=$o15"
has "#2835 it says it took the slot after the whole 75 minute wait" "took this Mac's full suite slot after waiting 75m" "$o15"
has "#2835 the wait says it lasts as long as the line keeps moving" "as long as the line keeps moving" "$o15"
[ -z "$(tickets)" ] && check "#2835 the served run gave the slot back" ok || check "#2835 the served run gave the slot back" "tickets: $(tickets | tr '\n' ' ')"

# 16. A line that moves once and then stands still: the run waiting second refuses once nothing has
# started or finished for HOOK_TESTS_SLOT_STILL, measured from the last movement, not from its
# arrival. The run ahead leaves at 5 minutes, then the holder keeps it (its hold bound lifted), so
# the run refuses at 15 minutes in all, 10 of them standing still (all set here, not measured).
clear_slot
H16="$(new_holder hp16)"; W16="$(new_holder hw16)"
hold_slot "$H16" "/work/trees/long-holder" 1000000 || check "fixture: the holder's ticket was written" "turn_join failed"
hold_slot "$W16" "/work/trees/leaves-early" 1000000 || check "fixture: the waiter's ticket was written" "turn_join failed"
printf '%s\n' "$W16" > "$T/pids16"
line_mover "$T/mover16" "$T/pids16" 10
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark16"
fx_run "$T/out16" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP="$T/mover16" HOOK_TESTS_SLOT_STILL=600 HOOK_TESTS_SLOT_HOLD=999999 HOOK_TESTS_SLOT_SAY_EVERY=6000 SLOT_MARK="$T/mark16"; rc16=$?
o16="$(cat "$T/out16")"
[ "$rc16" -eq 75 ] && check "#2835 a line that stands still past the bound refuses, exit 75" ok \
  || check "#2835 a line that stands still past the bound refuses, exit 75" "exit=$rc16 out=$o16"
[ ! -f "$T/mark16" ] && check "#2835 the refused run ran no suite" ok || check "#2835 the refused run ran no suite" "the suite ran: $o16"
has "#2835 the refusal says how long the whole wait was and how long the line stood still" \
  "REFUSED: waited 15m for this Mac's full suite slot, and the line stood still for the last 10m" "$o16"
has "#2835 the refusal names the setting that bounds it" "the most HOOK_TESTS_SLOT_STILL allows" "$o16"
has "#2835 the refusal names who holds the slot and for how long" "pid $H16, a large run in /work/trees/long-holder, has held it for 15m" "$o16"
has "#5726 and a suite run turned away is still told how to run the one suite it needs" "Nothing was run. Run it again once that run ends, or run the one suite you need directly (bash <its path>), which never waits for the slot" "$o16"
has "#2835 the wait names the bound on standing still" "stands still for 10m" "$o16"
_left16="$(tickets)"
{ [ "$(printf '%s\n' "$_left16" | grep -c .)" = 1 ] && grep -q "^pid $H16\$" "$SLOT/full-run/$_left16"; } \
  && check "#2835 the refused run gave its place back, and only the holder remains" ok \
  || check "#2835 the refused run gave its place back, and only the holder remains" "tickets: $(tickets | tr '\n' ' ')"

# 17. claude-sync's pull hands the runner HOOK_TESTS_SLOT_WAIT, half its 1800 second deadline (#2758),
# and that stays a bound on the WHOLE wait: a line that keeps moving does not carry the pull past its
# deadline. Same three run line as 15, moving every 10 minutes (settings, not measured); the pull's
# run gives up at 15, with
# the line claude-sync reads (its pattern is "REFUSED: waited <d> for this Mac's full suite slot, the
# most HOOK_TESTS_SLOT_WAIT allows, and <who>. Nothing was run.").
clear_slot
hold_slot "$H15a" "/work/trees/first" 1000000 || check "fixture: the first run's ticket was written" "turn_join failed"
hold_slot "$H15b" "/work/trees/second" 1000000 || check "fixture: the second run's ticket was written" "turn_join failed"
hold_slot "$H15c" "/work/trees/third" 1000000 || check "fixture: the third run's ticket was written" "turn_join failed"
line_mover "$T/mover17" "$T/pids15" 20
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark17"
fx_run "$T/out17" HOOK_TESTS_SLOT_NOW="$CLOCK" HOOK_TESTS_SLOT_SLEEP="$T/mover17" HOOK_TESTS_SLOT_WAIT=900 HOOK_TESTS_SLOT_SAY_EVERY=6000 SLOT_MARK="$T/mark17"; rc17=$?
o17="$(cat "$T/out17")"
{ [ "$rc17" -eq 75 ] && [ ! -f "$T/mark17" ]; } && check "#2835 with HOOK_TESTS_SLOT_WAIT set, a moving line still refuses at that bound, running nothing" ok \
  || check "#2835 with HOOK_TESTS_SLOT_WAIT set, a moving line still refuses at that bound, running nothing" "exit=$rc17 out=$o17"
_who17="$(sed -n "s/^run-all-tests: REFUSED: waited .* the most HOOK_TESTS_SLOT_WAIT allows, and \(.*\)\. Nothing was run\..*/\1/p" "$T/out17" | tail -1)"
_for17="$(sed -n "s/^run-all-tests: REFUSED: waited \(.*\) for this Mac's full suite slot, the most HOOK_TESTS_SLOT_WAIT allows.*/\1/p" "$T/out17" | tail -1)"
{ [ "$_for17" = 15m ] && [ -n "$_who17" ]; } && check "#2835 the refusal reads as claude-sync's pull parses it: 15m, and who holds it" ok \
  || check "#2835 the refusal reads as claude-sync's pull parses it: 15m, and who holds it" "for='$_for17' who='$_who17' out=$o17"
has "#2835 the wait names both bounds when the whole wait has one" "or once it has waited 15m in all" "$o17"
kill "$H15a" "$H15b" "$H15c" "$H16" "$W16" 2>/dev/null

clear_slot
H18="$(new_holder hp18)"
hold_slot "$H18" "/work/trees/long-check, for the opening check of sleep/long" 1000000 10000 || check "fixture: the long holder's ticket was written" "turn_join failed"
printf '1000000\n' > "$T/clock.now"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/clock.now" > "$T/clock18"
printf '#!/usr/bin/env bash\nn="$(cat "%s")"; printf "%%s\\n" "$(( n + 500 ))" > "%s"\n' "$T/clock.now" "$T/clock.now" > "$T/sleep18"
chmod +x "$T/clock18" "$T/sleep18"; rm -f "$T/mark18"
fx_run "$T/out18" HOOK_TESTS_SLOT_NOW="$T/clock18" HOOK_TESTS_SLOT_SLEEP="$T/sleep18" HOOK_TESTS_SLOT_SAY_EVERY=6000 SLOT_MARK="$T/mark18"; rc18=$?
o18="$(cat "$T/out18")"
{ [ "$rc18" -eq 0 ] && [ -f "$T/mark18" ]; } && check "#5726 a full run behind a holder that may keep the slot for hours waits that out, and is not refused after an hour" ok \
  || check "#5726 a full run behind a holder that may keep the slot for hours waits that out, and is not refused after an hour" "exit=$rc18 out=$o18"
has "#5726 it says how long it is ready to wait on that holder" "stands still for 181m 40s" "$o18"
has "#5726 and took the slot only at the limit on the holder's ticket" "took this Mac's full suite slot after waiting 166m 40s" "$o18"
has "#5726 naming the limit that ran out, and not this run's own setting" "past the 166m 40s its own ticket gives it" "$o18"
clear_slot
hold_slot "$H18" "/work/trees/long-check" 1000000 10000 || check "fixture: the long holder's ticket was written" "turn_join failed"
printf '1000000\n' > "$T/clock.now"; rm -f "$T/mark18"
fx_run "$T/out19" HOOK_TESTS_SLOT_NOW="$T/clock18" HOOK_TESTS_SLOT_SLEEP="$T/sleep18" HOOK_TESTS_SLOT_STILL=3600 SLOT_MARK="$T/mark18"; rc19=$?
{ [ "$rc19" -eq 75 ] && [ ! -f "$T/mark18" ]; } && check "#5726 a bound on the line standing still that a run was given is kept as it is" ok \
  || check "#5726 a bound on the line standing still that a run was given is kept as it is" "exit=$rc19 out=$(cat "$T/out19")"
kill "$H18" 2>/dev/null

# The settings are read by indirection, never eval (#2465, which the Slack drafts gate cannot follow):
# a set bad value is still refused by name, an unset one still skipped, a set good one still taken.
r="$(env -u HOOK_TESTS_SLOT_WAIT -u HOOK_TESTS_SLOT_SAY_EVERY -u HOOK_TESTS_SLOT_POLL HOOK_TESTS_SLOT_HOLD=soon bash -c \
  '. "$1"; full_run_slot_settings; printf "%s|%s" "$?" "$FULL_RUN_SLOT_ERR"' _ "$DIR/lib/full-run-slot.sh" 2>&1)"
check "#2465 a slot setting that is not a whole number is still refused, by name" \
  "$([ "$r" = "1|HOOK_TESTS_SLOT_HOLD='soon' is not a whole number of seconds" ] && echo ok || echo "got: $r")"
r="$(env -u HOOK_TESTS_SLOT_WAIT -u HOOK_TESTS_SLOT_HOLD -u HOOK_TESTS_SLOT_SAY_EVERY -u HOOK_TESTS_SLOT_POLL HOOK_TESTS_SLOT_STILL=soon bash -c \
  '. "$1"; full_run_slot_settings; printf "%s|%s" "$?" "$FULL_RUN_SLOT_ERR"' _ "$DIR/lib/full-run-slot.sh" 2>&1)"
check "#2835 HOOK_TESTS_SLOT_STILL that is not a whole number is refused, by name" \
  "$([ "$r" = "1|HOOK_TESTS_SLOT_STILL='soon' is not a whole number of seconds" ] && echo ok || echo "got: $r")"
r="$(env -u HOOK_TESTS_SLOT_WAIT -u HOOK_TESTS_SLOT_STILL -u HOOK_TESTS_SLOT_HOLD -u HOOK_TESTS_SLOT_SAY_EVERY -u HOOK_TESTS_SLOT_POLL bash -c \
  '. "$1"; full_run_slot_settings; printf "%s|%s" "$?" "$FULL_RUN_SLOT_ERR"' _ "$DIR/lib/full-run-slot.sh" 2>&1)"
check "#2465 and with none set, nothing is refused" "$([ "$r" = "0|" ] && echo ok || echo "got: $r")"
check "#2465 lib/full-run-slot.sh holds no eval" \
  "$(grep -nE '^[^#]*(^|[^[:alnum:]_])eval[[:space:]]' "$DIR/lib/full-run-slot.sh" >/dev/null && echo "it does" || echo ok)"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
