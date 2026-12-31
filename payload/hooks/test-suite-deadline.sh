#!/usr/bin/env bash
# A suite started DIRECTLY bounds its own wall clock, and takes its children with it when it is
# stopped (claude-config#444).
#
# The runner has never had a deadline of its own, and a suite typed straight into a shell has no
# runner at all. On 2026-09-18 a pile of 559 suite processes ran for seven hours at zero CPU on a Mac
# that six agents were working on, and nothing on the machine said so. Reproduced here the same day:
# test-run-all-tests.sh stopped by a signal to its own pid (what a deadline in a caller sends) left
# its runner and three fixture suites looping `sleep 3600` for ever, because the suite never killed
# its own children and the fixtures never ended on their own.
#
# lib/suite-deadline.sh is the one place that answers both halves, so these checks drive it through
# small suites built here, with the deadline's clock INJECTED rather than waited out (L524).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/suite-deadline.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

if [ ! -f "$LIB" ]; then
  echo "FAIL: there is no helper at $LIB, so no suite can bound its own wall clock"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.deadline-test.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-suite-deadline: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
ALL_PIDS=""
cleanup(){
  # Everything this suite started, whatever happened. A test about leaked processes that leaks its
  # own is the defect it is testing.
  [ -n "$ALL_PIDS" ] && kill -9 $ALL_PIDS 2>/dev/null
  rm -rf "$TMPROOT"
  return 0
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

alive(){ kill -0 "$1" 2>/dev/null; }
# Waits on the CONDITION, with the one ceiling only a hang reaches (lib/hang-wait.sh). The ceiling is
# what makes a broken helper fail rather than hang this suite; it is never what a pass waits for.
# These were 30, 10 and 5 seconds counted in tenths, the shape a loaded Mac reaches with nothing
# broken (claude-config#1620; settings, not measurements).
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
# Each condition is written out in single quotes, its values read from a local when it is evaluated,
# never pasted into it: the Slack drafts gate cannot read a condition built from a value, so it stops
# following this suite's variables at the first one (#2538).
wait_gone(){ local _wg_pid="$1"; hang_wait '! alive "$_wg_pid"'; }    # wait_gone <pid>
wait_file(){ local _wf_path="$1"; hang_wait '[ -s "$_wf_path" ]'; }   # wait_file <path>
# seen_by_watchdog <pid> <seen file> [blank]: the watchdog recorded pid (with no command line, if blank).
seen_by_watchdog(){
  awk -F'\t' -v p="$1" -v blank="${3:-}" '$1 == p && (blank == "" || $2 == "") { f = 1 } END { exit !f }' "$2" 2>/dev/null
}

# A child that blocks for as long as THIS suite is alive and no longer, so nothing here can outlive
# a run of it however the run ends. That bound is the fix this issue is about, applied to its own
# fixtures.
HOLDER="$TMPROOT/holder.sh"
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo $$ > "$1"\n'
  printf 'while kill -0 %s 2>/dev/null; do sleep 1 & wait "$!" || true; done\n' "$$"
} > "$HOLDER"

# mk_armed <file> <body>: a suite that arms the helper and then runs <body>.
mk_armed(){
  {
    printf '#!/usr/bin/env bash\n'
    printf 'trap %s EXIT\n' "'echo exit-trap-ran > \"$TMPROOT/\$(basename \"\$0\").exit\"'"
    printf '. "%s"\n' "$LIB"
    printf 'suite_deadline_arm 60 || exit $?\n'
    printf '%s\n' "$2"
    printf 'echo finished\n'
  } > "$1"
}

now="$(date +%s)"

# The load average a stopped suite reads, SET rather than measured on whatever this Mac is doing
# (claude-config#1330, L290), through the shared reader's own seam. A stub prints one figure.
mk_load(){   # mk_load <name> <figure> -> the stub's path
  printf '#!/bin/sh\necho %s\n' "$2" > "$TMPROOT/load-$1"
  chmod +x "$TMPROOT/load-$1"
  printf '%s' "$TMPROOT/load-$1"
}
QUIET_LOAD="$(mk_load quiet 0.5)"

# ---------------------------------------------------------------------------
# A suite blocked on a child that never ends is stopped at its deadline.
# ---------------------------------------------------------------------------
# Blocked the way the real pile was: a command substitution waiting on a child. Bash defers a
# trapped signal until the foreground command returns, so a handler alone could never fire here,
# and the deadline has to reach the child to get the suite moving again.
mk_armed "$TMPROOT/overrun.sh" "out=\"\$(bash '$HOLDER' '$TMPROOT/overrun.child')\""
# On a quiet machine, so what this judges is the deadline and never how busy the Mac running it is.
LOAD_AVERAGE_CMD="$QUIET_LOAD" LOAD_AVERAGE_CORES=12 \
SUITE_WALL_STARTED=$(( now - 1000 )) SUITE_WALL_POLL=0.05 SUITE_WALL_PIDFILE="$TMPROOT/overrun.wd" \
SUITE_WALL_RECORD="$TMPROOT/overrun.watch" SUITE_WALL_RECORD_OF="$TMPROOT/overrun.sh" \
  bash "$TMPROOT/overrun.sh" > "$TMPROOT/overrun.out" 2>&1 &
ov=$!
ALL_PIDS="$ALL_PIDS $ov"
wait_file "$TMPROOT/overrun.child" && ov_child="$(cat "$TMPROOT/overrun.child")" || ov_child=""
ALL_PIDS="$ALL_PIDS $ov_child"
if wait_gone "$ov"; then
  wait "$ov"; ov_rc=$?
  check "#444 a suite past its own deadline is stopped" ok
else
  ov_rc="still running"
  check "#444 a suite past its own deadline is stopped" "it was still running after ${HANG_S}s"
fi
[ "$ov_rc" = 124 ] \
  && check "#444 and it exits 124, the status a deadline means" ok \
  || check "#444 and it exits 124, the status a deadline means" "exit=$ov_rc out=$(cat "$TMPROOT/overrun.out")"
case "$(cat "$TMPROOT/overrun.out")" in
  *"FAIL: overrun.sh ran past its own wall clock of 60s"*)
    check "#444 and it says so, naming the suite and the limit" ok ;;
  *) check "#444 and it says so, naming the suite and the limit" "out=$(cat "$TMPROOT/overrun.out")" ;;
esac
case "$(cat "$TMPROOT/overrun.out")" in
  *finished*) check "#444 and nothing after the blocked step ran" "out=$(cat "$TMPROOT/overrun.out")" ;;
  *) check "#444 and nothing after the blocked step ran" ok ;;
esac
case "$(cat "$TMPROOT/overrun.watch" 2>/dev/null)" in
  "clock="[0-9]*" started=$(( now - 1000 )) limit=60 fired")
    check "#5699 its watchdog recorded its last clock reading, and that it fired" ok ;;
  *) check "#5699 its watchdog recorded its last clock reading, and that it fired" "record=$(cat "$TMPROOT/overrun.watch" 2>/dev/null)" ;;
esac
if [ -n "$ov_child" ] && wait_gone "$ov_child"; then
  check "#444 and the child it was blocked on went with it" ok
else
  check "#444 and the child it was blocked on went with it" "child pid '${ov_child:-never started}' is still running"
fi
[ -s "$TMPROOT/overrun.sh.exit" ] \
  && check "#444 and the suite's own EXIT cleanup still ran" ok \
  || check "#444 and the suite's own EXIT cleanup still ran" "no marker from its EXIT trap"
ov_wd="$(cat "$TMPROOT/overrun.wd" 2>/dev/null || true)"
case "$ov_wd" in
  ''|*[!0-9]*) check "#444 the watchdog recorded itself" "pidfile held '$ov_wd'" ;;
  *) ALL_PIDS="$ALL_PIDS $ov_wd"
     wait_gone "$ov_wd" \
       && check "#444 and the watchdog is gone once it has fired" ok \
       || check "#444 and the watchdog is gone once it has fired" "pid $ov_wd is still running" ;;
esac

# ---------------------------------------------------------------------------
# A suite the watchdog may not signal-test is still watched to its deadline (claude-config#4163).
# ---------------------------------------------------------------------------
# kill -0 exits 1 for a process the shell may not signal (under a sandbox that refuses signals) as
# for one that has gone. A watchdog that read the refusal as gone stopped watching at once, and the
# suite ran on past its deadline. The suite exports a kill that refuses kill -0 of the suite's own
# pid while it lives, in bash's words, and passes every other signal to the real kill, so the
# watchdog it starts can still stop it, and a suite that has gone still reads as gone.
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "$$" > %q\n' "$TMPROOT/refused.pid"
  printf 'kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && [ "$2" = "$(cat %q 2>/dev/null)" ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }\n' "$TMPROOT/refused.pid"
  printf 'export -f kill\n'
  printf '. %q\n' "$LIB"
  printf 'suite_deadline_arm 60 || exit $?\n'
  printf 'out="$(bash %q %q)"\n' "$HOLDER" "$TMPROOT/refused.child"
  printf 'echo finished\n'
} > "$TMPROOT/refused.sh"
LOAD_AVERAGE_CMD="$QUIET_LOAD" LOAD_AVERAGE_CORES=12 \
SUITE_WALL_STARTED=$(( now - 1000 )) SUITE_WALL_POLL=0.05 SUITE_WALL_PIDFILE="$TMPROOT/refused.wd" \
  bash "$TMPROOT/refused.sh" > "$TMPROOT/refused.out" 2>&1 &
rf=$!
ALL_PIDS="$ALL_PIDS $rf"
wait_file "$TMPROOT/refused.child" && rf_child="$(cat "$TMPROOT/refused.child")" || rf_child=""
ALL_PIDS="$ALL_PIDS $rf_child"
if wait_gone "$rf"; then wait "$rf"; rf_rc=$?; else rf_rc="still running after ${HANG_S}s"; fi
[ "$rf_rc" = 124 ] \
  && check "#4163 a suite whose kill -0 is refused is still stopped at its deadline, exit 124" ok \
  || check "#4163 a suite whose kill -0 is refused is still stopped at its deadline, exit 124" "exit=$rf_rc out=$(cat "$TMPROOT/refused.out")"
case "$(cat "$TMPROOT/refused.out")" in
  *"FAIL: refused.sh ran past its own wall clock of 60s"*) check "#4163 and it says why it was stopped" ok ;;
  *) check "#4163 and it says why it was stopped" "out=$(cat "$TMPROOT/refused.out")" ;;
esac
rf_wd="$(cat "$TMPROOT/refused.wd" 2>/dev/null || true)"
case "$rf_wd" in
  ''|*[!0-9]*) check "#4163 control: the watchdog ends once the suite has really gone" "pidfile held '$rf_wd'" ;;
  *) ALL_PIDS="$ALL_PIDS $rf_wd"
     wait_gone "$rf_wd" \
       && check "#4163 control: the watchdog ends once the suite has really gone" ok \
       || check "#4163 control: the watchdog ends once the suite has really gone" "pid $rf_wd is still running" ;;
esac

# ---------------------------------------------------------------------------
# A deadline missed on a machine busier than its cores is UNMEASURED, not a failure (#1330).
# ---------------------------------------------------------------------------
# On 2026-10-18 seven suites ran past their deadlines in one full run at a load average of about 30
# on 12 cores, and all seven passed when run again. A suite starved of the processor cannot be told
# from one that waits without end, so where the shared reader (lib/load-average.sh) says the load
# beyond the suite's own share was more than the machine has cores, the stop says UNMEASURED with
# the figures it read, on the agreed line the runner reads. Everywhere else, including every way the
# figure cannot be read, it stays a FAIL: busy excuses a failure, so nothing unreadable may (L90).
#
# overrun_with <name> [VAR=value...]: a suite past its deadline, blocked on a child, run with only
# the load seams given here, since an inherited share or seam would decide the case (L169). Leaves
# the exit status in ow_rc and the output in ow_out.
overrun_with(){
  local n="$1" p; shift
  mk_armed "$TMPROOT/$n.sh" "out=\"\$(bash '$HOLDER' '$TMPROOT/$n.child')\""
  env -u HOOK_TESTS_SLOTS -u LOAD_AVERAGE_CMD -u LOAD_AVERAGE_CORES "$@" \
    SUITE_WALL_STARTED=$(( now - 1000 )) SUITE_WALL_POLL=0.05 \
    bash "$TMPROOT/$n.sh" > "$TMPROOT/$n.out" 2>&1 &
  p=$!
  ALL_PIDS="$ALL_PIDS $p"
  wait_file "$TMPROOT/$n.child" && ALL_PIDS="$ALL_PIDS $(cat "$TMPROOT/$n.child")"
  if wait_gone "$p"; then wait "$p"; ow_rc=$?; else ow_rc="still running"; fi
  ow_out="$(cat "$TMPROOT/$n.out")"
}
STOP_MARK="SUITE""-DEADLINE-UNMEASURED"
said_fail(){ printf '%s\n' "$1" | grep -E '^ *FAIL' > /dev/null; }
said_mark(){ printf '%s\n' "$1" | grep -E "^$STOP_MARK " > /dev/null; }

# The figures from 2026-10-18: about 30 on 12 cores.
overrun_with busy LOAD_AVERAGE_CMD="$(mk_load busy 30.5)" LOAD_AVERAGE_CORES=12
[ "$ow_rc" = 124 ] \
  && check "#1330 a suite stopped on an overloaded machine still exits 124" ok \
  || check "#1330 a suite stopped on an overloaded machine still exits 124" "exit=$ow_rc out=$ow_out"
case "$ow_out" in
  *"UNMEASURED: busy.sh ran past its own wall clock of 60s"*"load average of 30.5 on 12 cores"*)
    check "#1330 and it says UNMEASURED, naming the suite, the limit and the load it read" ok ;;
  *) check "#1330 and it says UNMEASURED, naming the suite, the limit and the load it read" "out=$ow_out" ;;
esac
printf '%s\n' "$ow_out" | grep -E "^$STOP_MARK .*load average of 30\.5 on 12 cores" > /dev/null \
  && check "#1330 and prints the agreed line the runner reads, with the load" ok \
  || check "#1330 and prints the agreed line the runner reads, with the load" "out=$ow_out"
said_fail "$ow_out" \
  && check "#1330 and says no FAIL" "out=$ow_out" \
  || check "#1330 and says no FAIL" ok
case "$ow_out" in
  *finished*) check "#1330 and it was still stopped: nothing after the blocked step ran" "out=$ow_out" ;;
  *) check "#1330 and it was still stopped: nothing after the blocked step ran" ok ;;
esac

# The control: the same stop on a quiet machine is the failure it always was, with the figure.
overrun_with quiet LOAD_AVERAGE_CMD="$(mk_load low 2.5)" LOAD_AVERAGE_CORES=12
case "$ow_rc:$ow_out" in
  "124:"*"FAIL: quiet.sh ran past its own wall clock of 60s"*"load average was 2.5 on 12 cores"*)
    check "#1330 the same stop on a quiet machine is a FAIL that names the load" ok ;;
  *) check "#1330 the same stop on a quiet machine is a FAIL that names the load" "exit=$ow_rc out=$ow_out" ;;
esac
said_mark "$ow_out" \
  && check "#1330 and it is not marked unmeasured" "out=$ow_out" \
  || check "#1330 and it is not marked unmeasured" ok

# A figure that cannot be read excuses nothing.
overrun_with unreadable LOAD_AVERAGE_CMD="$(mk_load junk nonsense)" LOAD_AVERAGE_CORES=12
if [ "$ow_rc" = 124 ] && said_fail "$ow_out" && ! said_mark "$ow_out"; then
  case "$ow_out" in
    *"could not be read"*) check "#1330 a load average that cannot be read leaves it a FAIL, and says why" ok ;;
    *) check "#1330 a load average that cannot be read leaves it a FAIL, and says why" "out=$ow_out" ;;
  esac
else
  check "#1330 a load average that cannot be read leaves it a FAIL, and says why" "exit=$ow_rc out=$ow_out"
fi
# Nor does a core count that cannot be read, however high the figure.
overrun_with nocores LOAD_AVERAGE_CMD="$(mk_load busy2 30.5)" LOAD_AVERAGE_CORES=0
[ "$ow_rc" = 124 ] && said_fail "$ow_out" && ! said_mark "$ow_out" \
  && check "#1330 a core count that cannot be read leaves it a FAIL" ok \
  || check "#1330 a core count that cannot be read leaves it a FAIL" "exit=$ow_rc out=$ow_out"
# Nor a share from the runner that is not a number, since the load beyond it cannot be judged.
overrun_with badshare LOAD_AVERAGE_CMD="$(mk_load busy3 30.5)" LOAD_AVERAGE_CORES=12 HOOK_TESTS_SLOTS=many
[ "$ow_rc" = 124 ] && said_fail "$ow_out" && ! said_mark "$ow_out" \
  && check "#1330 a share that is not a number leaves it a FAIL" ok \
  || check "#1330 a share that is not a number leaves it a FAIL" "exit=$ow_rc out=$ow_out"

# The suite's own share, handed to it by the runner in HOOK_TESTS_SLOTS, is not load from elsewhere
# (the rule #1259 set): 15 less a share of 4 is 11, not more than 12 cores. Moved both ways (L497):
# 17 less 4 is 13, which is.
overrun_with ownshare LOAD_AVERAGE_CMD="$(mk_load fifteen 15)" LOAD_AVERAGE_CORES=12 HOOK_TESTS_SLOTS=4
[ "$ow_rc" = 124 ] && said_fail "$ow_out" && ! said_mark "$ow_out" \
  && check "#1330 load that is only the suite's own share does not excuse the stop" ok \
  || check "#1330 load that is only the suite's own share does not excuse the stop" "exit=$ow_rc out=$ow_out"
overrun_with pastshare LOAD_AVERAGE_CMD="$(mk_load seventeen 17)" LOAD_AVERAGE_CORES=12 HOOK_TESTS_SLOTS=4
[ "$ow_rc" = 124 ] && said_mark "$ow_out" && ! said_fail "$ow_out" \
  && check "#1330 and load past that share does" ok \
  || check "#1330 and load past that share does" "exit=$ow_rc out=$ow_out"

# The watchdog's own kill must never reach what the stop handler starts (claude-config#1454). The
# handler reads the load through a child, and the watchdog used to flag the suite with USR1 BEFORE
# stopping it and killing its tree. A watchdog descheduled between those two steps, which is what a
# loaded machine does to it, let the handler start reading the load first, and the kill then took
# that reader: the load came back unreadable and a stop that had to be UNMEASURED was a FAIL. Seen
# on 2026-10-21 at a load average of 42, through test-scanners-before-push.sh, and reproduced 1 in
# 200 under load. Made certain here rather than left to the scheduler: BASH_ENV hands the watchdog
# (and only it sends USR1) a kill that, after that signal, waits until the handler's load reader
# has STARTED, the gap load leaves, waited on as a condition rather than a fixed time (L290), for a
# two second WINDOW (window_wait, #1679), because once fixed the reader cannot start until the
# watchdog moves on, so a sound run always runs the window out, and load can only make it miss the
# fault, never fail a sound run. The suite idles in
# builtins, so nothing defers its handler, and the reader stays alive after it starts, so the kill
# finds it. The fix stops and kills first and flags last, so whatever the gap, the handler cannot
# start until the kill is over. The window's outcome is recorded and asserted to be 1, ran out
# (#1721): a 0 is the reader starting inside it, the fault itself, and no record at all is a
# watchdog that never sent USR1, so the window this case depends on never opened (L98).
printf '. %q\nkill(){ builtin kill "$@"; local r=$?; if [ "${1:-}" = -USR1 ]; then window_wait 2 %q; gap_ww=$?; echo "$gap_ww" > %q; fi; return "$r"; }\n' \
  "$DIR/lib/hang-wait.sh" "[ -e '$TMPROOT/gap-reader-started' ]" "$TMPROOT/gap-window.rc" > "$TMPROOT/slow-watchdog.env"
printf '#!/bin/sh\n: > %q\nsleep 2\necho 30.5\n' "$TMPROOT/gap-reader-started" > "$TMPROOT/load-slowbusy"; chmod +x "$TMPROOT/load-slowbusy"
mk_armed "$TMPROOT/gap.sh" 'while :; do :; done'
env -u HOOK_TESTS_SLOTS BASH_ENV="$TMPROOT/slow-watchdog.env" \
  LOAD_AVERAGE_CMD="$TMPROOT/load-slowbusy" LOAD_AVERAGE_CORES=12 \
  SUITE_WALL_STARTED=$(( now - 1000 )) SUITE_WALL_POLL=0.2 \
  bash "$TMPROOT/gap.sh" > "$TMPROOT/gap.out" 2>&1 &
gp=$!
ALL_PIDS="$ALL_PIDS $gp"
if wait_gone "$gp"; then wait "$gp"; gp_rc=$?; else gp_rc="still running"; fi
gp_out="$(cat "$TMPROOT/gap.out")"
[ "$gp_rc" = 124 ] && said_mark "$gp_out" && ! said_fail "$gp_out" \
  && check "#1454 a watchdog slow between its steps does not kill the handler's own load reading" ok \
  || check "#1454 a watchdog slow between its steps does not kill the handler's own load reading" "exit=$gp_rc out=$gp_out"
gap_ww="$(cat "$TMPROOT/gap-window.rc" 2>/dev/null)"
[ "$gap_ww" = 1 ] \
  && check "#1721 the slowed watchdog's window ran out with no load reader started inside it" ok \
  || check "#1721 the slowed watchdog's window ran out with no load reader started inside it" "window_wait ended '${gap_ww:-no record, so USR1 was never sent}', where 1 (ran out) was wanted"

# Nor may the time the handler is given be the POLL seam (claude-config#1454). The watchdog gave a
# flagged suite twenty polls to finish its handler before TERM, so every test that shortens the poll
# to look quickly (0.05s here, in the runner's suite and in the scanners suite) also cut that grace
# from 40 seconds to one, and a handler slowed by load past one second was killed before it said
# anything: 2 of 800 runs under load ended 143 with no line at all (measured 2026-10-21). The grace
# is now its own number of seconds on the clock, whatever the poll. Shown with a load reader that
# takes 2 seconds, longer than twenty short polls and far inside the real grace. Load can only make
# this pass on the old code (twenty polls stretched past 2 seconds), never fail on the new one.
printf '#!/bin/sh\nsleep 2\necho 30.5\n' > "$TMPROOT/load-slowreader"; chmod +x "$TMPROOT/load-slowreader"
overrun_with slowreader LOAD_AVERAGE_CMD="$TMPROOT/load-slowreader" LOAD_AVERAGE_CORES=12
[ "$ow_rc" = 124 ] && said_mark "$ow_out" && ! said_fail "$ow_out" \
  && check "#1454 a handler slower than twenty short polls still finishes and says UNMEASURED" ok \
  || check "#1454 a handler slower than twenty short polls still finishes and says UNMEASURED" "exit=$ow_rc out=$ow_out"

# A copy of the helper with no load reader beside it cannot read a figure, so it fails as before
# and says the reader is missing rather than printing nothing (L90).
NOLOAD="$TMPROOT/noload-lib"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOLOAD" suite-deadline.sh kill-tree.sh suite-isolation.sh >/dev/null \
  || check "#2204 suite-deadline.sh could be installed with what it sources" "the install refused"
rm -f "$NOLOAD/load-average.sh"   # the copy without the load reader, on purpose
[ ! -e "$NOLOAD/load-average.sh" ] && [ -f "$NOLOAD/suite-deadline.sh" ] \
  && check "control: the noload copy has the helper and no load reader" ok \
  || check "control: the noload copy has the helper and no load reader" "$(ls "$NOLOAD")"
{
  printf '#!/usr/bin/env bash\n'
  printf '. "%s"\n' "$NOLOAD/suite-deadline.sh"
  printf 'suite_deadline_arm 60 || exit $?\n'
  printf 'out="$(bash %q %q)"\n' "$HOLDER" "$TMPROOT/noload.child"
  printf 'echo finished\n'
} > "$TMPROOT/noload.sh"
env -u HOOK_TESTS_SLOTS LOAD_AVERAGE_CMD="$(mk_load busy4 30.5)" LOAD_AVERAGE_CORES=12 \
  SUITE_WALL_STARTED=$(( now - 1000 )) SUITE_WALL_POLL=0.05 \
  bash "$TMPROOT/noload.sh" > "$TMPROOT/noload.out" 2>&1 &
nl=$!
ALL_PIDS="$ALL_PIDS $nl"
wait_file "$TMPROOT/noload.child" && ALL_PIDS="$ALL_PIDS $(cat "$TMPROOT/noload.child")"
if wait_gone "$nl"; then wait "$nl"; nl_rc=$?; else nl_rc="still running"; fi
nl_out="$(cat "$TMPROOT/noload.out")"
if [ "$nl_rc" = 124 ] && said_fail "$nl_out" && ! said_mark "$nl_out"; then
  case "$nl_out" in
    *"load-average.sh is missing"*) check "#1330 a helper with no load reader beside it fails as before, saying the reader is missing" ok ;;
    *) check "#1330 a helper with no load reader beside it fails as before, saying the reader is missing" "out=$nl_out" ;;
  esac
else
  check "#1330 a helper with no load reader beside it fails as before, saying the reader is missing" "exit=$nl_rc out=$nl_out"
fi

# The helper finds what it sources from inside its functions (lib/suite-isolation.sh when a suite
# arms, lib/load-average.sh when one is stopped) from the file's own BASH_SOURCE, which the Slack
# drafts gate can read where it cannot read a global (claude-config#2465). Sourced the ways #1104
# allows, by a path relative to where the suite stands and by a bare name from the helper's own
# folder, it must still arm and still read the load: a busy stop says UNMEASURED, rather than
# refusing to arm or calling the reader missing. Seen to fail with ${BASH_SOURCE[0]%/*}, which turns
# a bare name into a folder that does not exist.
sourced_as(){   # sourced_as <name> <folder the suite stands in> <path as its source command writes it>
  {
    printf '#!/usr/bin/env bash\n'
    printf 'cd %q || exit 9\n' "$2"
    printf '. %q || exit 9\n' "$3"
    printf 'suite_deadline_arm 60 || exit $?\n'
    printf 'out="$(bash %q %q)"\n' "$HOLDER" "$TMPROOT/$1.child"
    printf 'echo finished\n'
  } > "$TMPROOT/$1.sh"
  env -u HOOK_TESTS_SLOTS LOAD_AVERAGE_CMD="$(mk_load "$1" 30.5)" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( now - 1000 )) SUITE_WALL_POLL=0.05 \
    bash "$TMPROOT/$1.sh" > "$TMPROOT/$1.out" 2>&1 &
  local p=$!
  ALL_PIDS="$ALL_PIDS $p"
  wait_file "$TMPROOT/$1.child" && ALL_PIDS="$ALL_PIDS $(cat "$TMPROOT/$1.child")"
  if wait_gone "$p"; then wait "$p"; sa_rc=$?; else sa_rc="still running"; fi
  sa_out="$(cat "$TMPROOT/$1.out")"
}
sourced_as relpath "$DIR" lib/suite-deadline.sh
[ "$sa_rc" = 124 ] && said_mark "$sa_out" && ! said_fail "$sa_out" \
  && check "#2465 sourced by a relative path, it still arms and still reads the load when stopped" ok \
  || check "#2465 sourced by a relative path, it still arms and still reads the load when stopped" "exit=$sa_rc out=$sa_out"
sourced_as barename "$DIR/lib" suite-deadline.sh
[ "$sa_rc" = 124 ] && said_mark "$sa_out" && ! said_fail "$sa_out" \
  && check "#2465 sourced by a bare name from its own folder, it still arms and still reads the load when stopped" ok \
  || check "#2465 sourced by a bare name from its own folder, it still arms and still reads the load when stopped" "exit=$sa_rc out=$sa_out"

# ---------------------------------------------------------------------------
# The control: a suite that finishes inside its deadline is not touched, and leaves nothing behind.
# ---------------------------------------------------------------------------
# Without this, a helper that stopped every suite at once would pass every check above (L159).
mk_armed "$TMPROOT/quick.sh" ": nothing to wait for"
# Given the hang ceiling as its deadline for this run, so the one check below judging a duration
# compares it with something only a hang reaches (claude-config#1620): it was 30 s against a 60 s
# deadline, and a loaded Mac can take 30 s to start a suite with nothing broken (the 30 s was a setting, not a measurement).
q_start="$(date +%s)"
q_out="$(SUITE_WALL_TIMEOUT="$HANG_S" SUITE_WALL_POLL=0.05 SUITE_WALL_PIDFILE="$TMPROOT/quick.wd" bash "$TMPROOT/quick.sh" 2>&1)"; q_rc=$?
q_took=$(( $(date +%s) - q_start ))
[ "$q_rc" -eq 0 ] && [ "$q_out" = finished ] \
  && check "#444 a suite inside its deadline runs to the end untouched" ok \
  || check "#444 a suite inside its deadline runs to the end untouched" "exit=$q_rc out=$q_out"
# Captured through a command substitution on purpose. The watchdog outlives the suite by up to one
# poll, and a watchdog still holding the suite's output would keep every caller that captures it
# waiting (L235). Judged against the deadline it was given, not a guessed number: a capture held
# open by the watchdog would last until the deadline itself.
[ "$q_took" -lt "$HANG_S" ] \
  && check "#444 and a caller capturing its output is not held open by the watchdog" ok \
  || check "#444 and a caller capturing its output is not held open by the watchdog" "the capture took ${q_took}s"
# Waited for rather than read at once: the watchdog is started in the background, and a suite with
# nothing to do can be gone before it has written its pidfile. Seen once on the Linux runner.
wait_file "$TMPROOT/quick.wd" || true
q_wd="$(cat "$TMPROOT/quick.wd" 2>/dev/null || true)"
case "$q_wd" in
  ''|*[!0-9]*) check "#444 the quick suite armed a watchdog at all" "pidfile held '$q_wd'" ;;
  *) ALL_PIDS="$ALL_PIDS $q_wd"
     wait_gone "$q_wd" \
       && check "#444 and its watchdog leaves once the suite has gone" ok \
       || check "#444 and its watchdog leaves once the suite has gone" "pid $q_wd is still running" ;;
esac


# ---------------------------------------------------------------------------
# A suite stopped from OUTSIDE takes its children with it.
# ---------------------------------------------------------------------------
# This is the half that was reproduced: a signal to the suite's own pid, which is what a caller with
# a deadline sends, ended the suite and left everything it had started running for ever.
#
# stop_and_check <name> <signal> <body> <status the signal means>
stop_and_check(){
  local name="$1" sig="$2" body="$3" want="$4" pid child rc n=0
  mk_armed "$TMPROOT/$name.sh" "$body"
  # The hang ceiling as its limit, so its own deadline can never be what stops it first on a loaded
  # Mac: what this judges is the signal sent from outside (#1620).
  SUITE_WALL_TIMEOUT="$HANG_S" SUITE_WALL_POLL=0.05 SUITE_WALL_PIDFILE="$TMPROOT/$name.wd" \
    bash "$TMPROOT/$name.sh" > "$TMPROOT/$name.out" 2>&1 &
  pid=$!
  ALL_PIDS="$ALL_PIDS $pid"
  wait_file "$TMPROOT/$name.child" && child="$(cat "$TMPROOT/$name.child")" || child=""
  ALL_PIDS="$ALL_PIDS $child"
  # Stopped only once the watchdog has SEEN the child, which it records beside its pidfile. Stopping
  # sooner would test the gap the helper states it has, a child started within the last poll.
  hang_wait 'seen_by_watchdog "$child" "$TMPROOT/$name.wd.seen"'
  kill -"$sig" "$pid" 2>/dev/null
  if wait_gone "$pid"; then wait "$pid"; rc=$?; else rc="still running"; fi
  [ "$rc" = "$want" ] \
    && check "#444 a suite sent $sig ($name) stops with the status $sig means" ok \
    || check "#444 a suite sent $sig ($name) stops with the status $sig means" "exit=$rc out=$(cat "$TMPROOT/$name.out")"
  if [ -n "$child" ] && wait_gone "$child"; then
    check "#444 and the child it had started ($name) is gone too" ok
  else
    check "#444 and the child it had started ($name) is gone too" "child pid '${child:-never started}' is still running"
  fi
}
# TERM between two commands, which is where the reproduced pile was stopped: the suite ends, its
# EXIT trap runs, and the child it had started in the background is orphaned.
stop_and_check between TERM \
  "bash '$HOLDER' '$TMPROOT/between.child' & while :; do sleep 0.2; done" 143
# KILL while blocked on the child, which no handler of the suite's own could ever answer.
stop_and_check blocked KILL "out=\"\$(bash '$HOLDER' '$TMPROOT/blocked.child')\"" 137

# The same TERM, with the watchdog's kill -0 of the suite refused while it lives (claude-config#4163):
# the watchdog still remembers what the suite started, and takes it once the suite has gone. The
# suite exports a stand in like the deadline case's, refusing kill -0 of its own pid.
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "$$" > %q\n' "$TMPROOT/rterm.pid"
  printf 'kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && [ "$2" = "$(cat %q 2>/dev/null)" ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }\n' "$TMPROOT/rterm.pid"
  printf 'export -f kill\n'
  printf '. %q\n' "$LIB"
  printf 'suite_deadline_arm 60 || exit $?\n'
  printf 'bash %q %q & while :; do sleep 0.2; done\n' "$HOLDER" "$TMPROOT/rterm.child"
} > "$TMPROOT/rterm.sh"
SUITE_WALL_TIMEOUT="$HANG_S" SUITE_WALL_POLL=0.05 SUITE_WALL_PIDFILE="$TMPROOT/rterm.wd" \
  bash "$TMPROOT/rterm.sh" > "$TMPROOT/rterm.out" 2>&1 &
rt=$!
ALL_PIDS="$ALL_PIDS $rt"
wait_file "$TMPROOT/rterm.child" && rt_child="$(cat "$TMPROOT/rterm.child")" || rt_child=""
ALL_PIDS="$ALL_PIDS $rt_child"
hang_wait 'seen_by_watchdog "$rt_child" "$TMPROOT/rterm.wd.seen"' \
  && check "#4163 the watchdog remembers the children of a suite whose kill -0 is refused" ok \
  || check "#4163 the watchdog remembers the children of a suite whose kill -0 is refused" "child '$rt_child' never recorded in $(cat "$TMPROOT/rterm.wd.seen" 2>/dev/null)"
kill -TERM "$rt" 2>/dev/null
wait_gone "$rt" && wait "$rt" 2>/dev/null
if [ -n "$rt_child" ] && wait_gone "$rt_child"; then
  check "#4163 and takes them once that suite has really gone" ok
else
  check "#4163 and takes them once that suite has really gone" "child pid '${rt_child:-never started}' is still running"
fi

# A child the watchdog saw in the instant it was becoming what it runs (claude-config#1909). On
# Linux a process inside execve shows an EMPTY command line for that instant, and on both systems a
# child between fork and exec shows its parent's. The watchdog remembers each child's command line
# and kills only what still shows the same one, so a child caught in that instant read as somebody
# else's process once the suite had gone, and was left running for ever: the misreading PR #1897
# found in the scanners gate. A stand in for ps that shows no command lines while the suite is alive
# plays that instant on every look the watchdog keeps, and the real ones after, on any system.
BLANKPS="$TMPROOT/blankps"; mkdir -p "$BLANKPS"
cat > "$BLANKPS/ps" <<EOF
#!/usr/bin/env bash
t="\$(cat '$TMPROOT/blank.target' 2>/dev/null)"
case " \$* " in
  *" pid=,ppid=,command= "*)
    if [ -n "\$t" ] && kill -0 "\$t" 2>/dev/null; then exec "$(command -v ps)" -axo pid=,ppid=; fi ;;
esac
exec "$(command -v ps)" "\$@"
EOF
chmod +x "$BLANKPS/ps"
mk_armed "$TMPROOT/blank.sh" "echo \$\$ > '$TMPROOT/blank.target'; bash '$HOLDER' '$TMPROOT/blank.child' & while :; do sleep 0.2; done"
PATH="$BLANKPS:$PATH" SUITE_WALL_TIMEOUT="$HANG_S" SUITE_WALL_POLL=0.05 SUITE_WALL_PIDFILE="$TMPROOT/blank.wd" \
  bash "$TMPROOT/blank.sh" > "$TMPROOT/blank.out" 2>&1 &
bl_pid=$!
ALL_PIDS="$ALL_PIDS $bl_pid"
wait_file "$TMPROOT/blank.child" && bl_child="$(cat "$TMPROOT/blank.child")" || bl_child=""
ALL_PIDS="$ALL_PIDS $bl_child"
# Stopped only once the watchdog has seen the child WITH NO COMMAND LINE, so what is judged is the
# instant this case is about rather than a look that happened to read it whole.
if hang_wait 'seen_by_watchdog "$bl_child" "$TMPROOT/blank.wd.seen" blank'; then
  kill -TERM "$bl_pid" 2>/dev/null
  # Reaped here, before either check below is printed (L1035, #2040): the stand in suite is this
  # suite's own child, and one that exited while a line was being written would cut it short.
  wait_gone "$bl_pid" || kill -KILL "$bl_pid" 2>/dev/null
  wait "$bl_pid" 2>/dev/null
  if [ -n "$bl_child" ] && wait_gone "$bl_child"; then
    check "#1909 a child seen with no command line, moments before the suite was stopped, is gone too" ok
  else
    check "#1909 a child seen with no command line, moments before the suite was stopped, is gone too" "child pid '${bl_child:-never started}' is still running"
  fi
else
  # Stopped and reaped before the failure is printed, rather than left to end at its own deadline
  # partway through a later line (L1035, #2040).
  kill -0 "$bl_pid" 2>/dev/null && kill -KILL "$bl_pid" 2>/dev/null
  wait "$bl_pid" 2>/dev/null
  check "#1909 a child seen with no command line, moments before the suite was stopped, is gone too" "the watchdog never saw the child with no command line: $(cat "$TMPROOT/blank.wd.seen" 2>/dev/null)"
fi


# ---------------------------------------------------------------------------
# What the limit may be.
# ---------------------------------------------------------------------------
# A value that is not a whole number is REFUSED rather than guessed at: it decides whether a suite
# is killed, and an unreadable one must not land on either side quietly (L50).
mk_armed "$TMPROOT/badlimit.sh" ": nothing"
bl_out="$(SUITE_WALL_TIMEOUT=soon bash "$TMPROOT/badlimit.sh" 2>&1)"; bl_rc=$?
[ "$bl_rc" -ne 0 ] \
  && check "#444 a limit that is not a whole number is refused" ok \
  || check "#444 a limit that is not a whole number is refused" "exit=$bl_rc out=$bl_out"
case "$bl_out" in
  *"SUITE_WALL_TIMEOUT='soon'"*) check "#444 and the refusal names the value" ok ;;
  *) check "#444 and the refusal names the value" "out=$bl_out" ;;
esac
# 0 is off, and off means no watchdog at all rather than one that never fires.
off_out="$(SUITE_WALL_TIMEOUT=0 SUITE_WALL_PIDFILE="$TMPROOT/off.wd" SUITE_WALL_RECORD="$TMPROOT/off.watch" SUITE_WALL_RECORD_OF="$TMPROOT/quick.sh" bash "$TMPROOT/quick.sh" 2>&1)"; off_rc=$?
mkdir -p "$TMPROOT/selfcopy-dir"
cat > "$TMPROOT/selfcopy.sh" <<EOF
#!/usr/bin/env bash
if [ -z "\${FROM_COPY:-}" ]; then cat "\$0" > "$TMPROOT/selfcopy-dir/selfcopy.sh"; FROM_COPY=1 exec bash "$TMPROOT/selfcopy-dir/selfcopy.sh"; fi
. "$DIR/lib/suite-deadline.sh" && suite_deadline_arm
EOF
SUITE_WALL_TIMEOUT=0 SUITE_WALL_RECORD="$TMPROOT/selfcopy.watch" SUITE_WALL_RECORD_OF="$TMPROOT/selfcopy.sh" bash "$TMPROOT/selfcopy.sh" > /dev/null 2>&1
grep -qE '^clock=[0-9]+ started=[0-9]+ limit=0$' "$TMPROOT/selfcopy.watch" 2>/dev/null \
  && check "#5699 a suite that runs itself from a copy, as the sync suite does, still writes the record handed to it" ok \
  || check "#5699 a suite that runs itself from a copy, as the sync suite does, still writes the record handed to it" "record=$(cat "$TMPROOT/selfcopy.watch" 2>/dev/null)"
SUITE_WALL_TIMEOUT=0 SUITE_WALL_RECORD="$TMPROOT/other.watch" SUITE_WALL_RECORD_OF="$TMPROOT/the-suite-that-started-it.sh" bash "$TMPROOT/quick.sh" > /dev/null 2>&1
[ ! -e "$TMPROOT/other.watch" ] \
  && check "#5699 a suite never writes a watchdog record handed to the suite that started it" ok \
  || check "#5699 a suite never writes a watchdog record handed to the suite that started it" "it wrote: $(cat "$TMPROOT/other.watch")"
cat > "$TMPROOT/hands-on.sh" <<EOF
#!/usr/bin/env bash
. "$DIR/lib/suite-deadline.sh" && suite_deadline_arm 0 && suite_deadline_record_goes_to "$TMPROOT/handed.sh"
exec bash "$TMPROOT/handed.sh"
EOF
cat > "$TMPROOT/handed.sh" <<EOF
#!/usr/bin/env bash
. "$DIR/lib/hang-wait.sh"
rec="\${SUITE_WALL_RECORD:-}"
. "$DIR/lib/suite-deadline.sh" && SUITE_WALL_POLL=0.05 suite_deadline_arm 847
echo "left to its children: \${SUITE_WALL_RECORD:-nothing}"
[ -z "\$rec" ] || hang_wait "grep -q limit=847 '\$rec'"
EOF
handed_out="$(SUITE_WALL_RECORD="$TMPROOT/handed.watch" SUITE_WALL_RECORD_OF="$TMPROOT/hands-on.sh" bash "$TMPROOT/hands-on.sh" 2>&1)"
grep -qE '^clock=[0-9]+ started=[0-9]+ limit=847$' "$TMPROOT/handed.watch" 2>/dev/null \
  && check "#5699 a suite that starts another in its place hands its record on, so the limit read is the one really set" ok \
  || check "#5699 a suite that starts another in its place hands its record on, so the limit read is the one really set" "record=$(cat "$TMPROOT/handed.watch" 2>/dev/null) out=$handed_out"
[ "$handed_out" = "left to its children: nothing" ] \
  && check "#5699 and the one it started leaves the record to nothing it runs" ok \
  || check "#5699 and the one it started leaves the record to nothing it runs" "out=$handed_out"
SUITE_WALL_RECORD="$TMPROOT/unhanded.watch" SUITE_WALL_RECORD_OF="$TMPROOT/the-suite-that-started-it.sh" bash "$TMPROOT/hands-on.sh" > /dev/null 2>&1
[ ! -e "$TMPROOT/unhanded.watch" ] \
  && check "#5699 a suite hands on no record that was not its own" ok \
  || check "#5699 a suite hands on no record that was not its own" "it wrote: $(cat "$TMPROOT/unhanded.watch")"
[ "$off_rc" -eq 0 ] && [ ! -e "$TMPROOT/off.wd" ] \
  && check "#444 a limit of 0 turns the deadline off and starts no watchdog" ok \
  || check "#444 a limit of 0 turns the deadline off and starts no watchdog" "exit=$off_rc out=$off_out pidfile=$(cat "$TMPROOT/off.wd" 2>/dev/null)"
grep -qE '^clock=[0-9]+ started=[0-9]+ limit=0$' "$TMPROOT/off.watch" 2>/dev/null \
  && check "#5699 and it records that it set no limit, so a reader can tell off from a watchdog gone quiet" ok \
  || check "#5699 and it records that it set no limit, so a reader can tell off from a watchdog gone quiet" "record=$(cat "$TMPROOT/off.watch" 2>/dev/null)"

# The seams describe ONE run. A suite started by an armed suite must not read the injected start or
# pidfile as its own (L169), or every nested suite would inherit a deadline that has already passed.
mk_armed "$TMPROOT/parent.sh" "env | grep -E '^SUITE_WALL_(STARTED|PIDFILE)=' || echo clean"
# Its start is read from the clock NOW, and its limit is the hang ceiling: this checks what the suite
# passes on, never how fast it runs. With the start taken from the top of this suite and its 60 s
# limit (a setting, not a measurement), a load window at 08:55 ET on 2026-10-24 (load average 152)
# reached this case after its deadline had passed, and the suite was stopped before it could say
# anything (#1620).
pe_out="$(SUITE_WALL_TIMEOUT="$HANG_S" SUITE_WALL_STARTED=$(( $(date +%s) - 5 )) SUITE_WALL_PIDFILE="$TMPROOT/parent.wd" bash "$TMPROOT/parent.sh" 2>&1)"
case "$pe_out" in
  clean*) check "#444 the injected start and pidfile are not passed on to what the suite runs" ok ;;
  *) check "#444 the injected start and pidfile are not passed on to what the suite runs" "out=$pe_out" ;;
esac

# ---------------------------------------------------------------------------
# A suite that names no limit takes the one shared default (claude-config#465).
# ---------------------------------------------------------------------------
# Read from the helper rather than written here as a literal, so the day the default moves this
# still means what it says (L401).
SHARED_DEFAULT="$(sed -n 's/^SUITE_WALL_DEFAULT=\([0-9][0-9]*\)$/\1/p' "$LIB")"
case "$SHARED_DEFAULT" in
  ''|*[!0-9]*) check "#465 the helper declares one shared default limit" "read '$SHARED_DEFAULT' from $LIB" ;;
  *) check "#465 the helper declares one shared default limit" ok ;;
esac
{
  printf '#!/usr/bin/env bash\n'
  printf 'set -u\n'
  printf '. "%s"\n' "$LIB"
  printf 'suite_deadline_arm || exit $?\n'
  printf 'out="$(bash %q %q)"\n' "$HOLDER" "$TMPROOT/default.child"
  printf 'echo finished\n'
} > "$TMPROOT/default.sh"
# Started past the shared default, so a suite that silently took some other limit (or none, which
# is what an unset argument under `set -u` used to give) either runs on or names a different one.
LOAD_AVERAGE_CMD="$QUIET_LOAD" LOAD_AVERAGE_CORES=12 \
SUITE_WALL_STARTED=$(( now - ${SHARED_DEFAULT:-0} - 5 )) SUITE_WALL_POLL=0.05 \
  bash "$TMPROOT/default.sh" > "$TMPROOT/default.out" 2>&1 &
df=$!
ALL_PIDS="$ALL_PIDS $df"
wait_file "$TMPROOT/default.child" && ALL_PIDS="$ALL_PIDS $(cat "$TMPROOT/default.child")"
if wait_gone "$df"; then wait "$df"; df_rc=$?; else df_rc="still running"; fi
case "$df_rc:$(cat "$TMPROOT/default.out")" in
  "124:"*"wall clock of ${SHARED_DEFAULT}s"*) check "#465 a suite arming with no limit is held to the shared default" ok ;;
  *) check "#465 a suite arming with no limit is held to the shared default" "exit=$df_rc out=$(cat "$TMPROOT/default.out")" ;;
esac

# ---------------------------------------------------------------------------
# SUITE_WALL_SCALE multiplies the limit a suite arms, whichever it is, for one run (#4987).
# ---------------------------------------------------------------------------
# The nightly run at a shifted clock sets it to the measured slowdown, so every suite keeps its own
# limit, doubled: the default, a number a suite arms itself, and none for a suite that arms none.
# Each case starts the clock just past the doubled limit, so the limit the watchdog names is read
# rather than waited for, and a factor not applied names the undoubled one.
mk_scaled(){ # mk_scaled <name> <arm argument, or empty for the default> <hold: 1 waits to be stopped>
  {
    printf '#!/usr/bin/env bash\n'
    printf '. "%s"\n' "$LIB"
    printf 'suite_deadline_arm %s || exit $?\n' "$2"
    printf 'echo "after arming the factor is ${SUITE_WALL_SCALE-unset}"\n'
    [ "$3" = 1 ] && printf 'out="$(bash %q %q)"\n' "$HOLDER" "$TMPROOT/$1.child"
    printf 'echo finished\n'
  } > "$TMPROOT/$1.sh"
}
run_scaled(){ # run_scaled <name> <seconds already past> <env words...> -> sc_rc and the output in <name>.out
  local name="$1" past="$2" p
  shift 2
  env LOAD_AVERAGE_CMD="$QUIET_LOAD" LOAD_AVERAGE_CORES=12 SUITE_WALL_STARTED=$(( $(date +%s) - past )) \
    SUITE_WALL_POLL=0.05 "$@" bash "$TMPROOT/$name.sh" > "$TMPROOT/$name.out" 2>&1 &
  p=$!
  ALL_PIDS="$ALL_PIDS $p"
  if wait_gone "$p"; then wait "$p"; sc_rc=$?; else sc_rc="still running"; fi
  [ ! -s "$TMPROOT/$name.child" ] || ALL_PIDS="$ALL_PIDS $(cat "$TMPROOT/$name.child")"
}
mk_scaled scaled-own 60 1
run_scaled scaled-own 125 SUITE_WALL_SCALE=2
case "$sc_rc:$(cat "$TMPROOT/scaled-own.out")" in
  "124:"*"wall clock of 120s"*) check "#4987 a factor of 2 doubles the number a suite arms itself, exactly" ok ;;
  *) check "#4987 a factor of 2 doubles the number a suite arms itself, exactly" "exit=$sc_rc out=$(cat "$TMPROOT/scaled-own.out")" ;;
esac
case "$(cat "$TMPROOT/scaled-own.out")" in
  *"after arming the factor is unset"*) check "#4987 the factor is this run's alone, so a suite this one starts does not double again" ok ;;
  *) check "#4987 the factor is this run's alone, so a suite this one starts does not double again" "out=$(cat "$TMPROOT/scaled-own.out")" ;;
esac
mk_scaled scaled-default "" 1
run_scaled scaled-default $(( 2 * ${SHARED_DEFAULT:-0} + 5 )) SUITE_WALL_SCALE=2
case "$sc_rc:$(cat "$TMPROOT/scaled-default.out")" in
  "124:"*"wall clock of $(( 2 * ${SHARED_DEFAULT:-0} ))s"*) check "#4987 a factor of 2 doubles the shared default, exactly" ok ;;
  *) check "#4987 a factor of 2 doubles the shared default, exactly" "exit=$sc_rc out=$(cat "$TMPROOT/scaled-default.out")" ;;
esac
mk_scaled scaled-override "" 1
run_scaled scaled-override 25 SUITE_WALL_SCALE=2 SUITE_WALL_TIMEOUT=10
case "$sc_rc:$(cat "$TMPROOT/scaled-override.out")" in
  "124:"*"wall clock of 20s"*) check "#4987 ... and a limit SUITE_WALL_TIMEOUT sets" ok ;;
  *) check "#4987 ... and a limit SUITE_WALL_TIMEOUT sets" "exit=$sc_rc out=$(cat "$TMPROOT/scaled-override.out")" ;;
esac
mk_scaled scaled-none 0 0
run_scaled scaled-none 100000 SUITE_WALL_SCALE=2
case "$sc_rc:$(cat "$TMPROOT/scaled-none.out")" in
  "0:"*finished*) check "#4987 a suite that arms no limit still has none under a factor" ok ;;
  *) check "#4987 a suite that arms no limit still has none under a factor" "exit=$sc_rc out=$(cat "$TMPROOT/scaled-none.out")" ;;
esac
# The factor is read by lib/whole-number.sh; with that file missing, the refusal names it, never the
# factor, which may be a whole number for all that was read. The library is installed with every
# helper it needs and then whole-number.sh alone is taken away.
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$TMPROOT/lone" suite-deadline.sh >/dev/null \
  || check "#4987 suite-deadline.sh and its helpers were installed for the missing library case" "lib/install-hook-libs.py failed"
rm -f "$TMPROOT/lone/whole-number.sh"
check "#4987 the missing library case really has no whole-number.sh beside suite-deadline.sh" \
  "$([ -f "$TMPROOT/lone/suite-deadline.sh" ] && [ ! -e "$TMPROOT/lone/whole-number.sh" ] && echo ok || echo "lone folder holds: $(ls "$TMPROOT/lone" 2>&1 | tr '\n' ' ')")"
printf '#!/usr/bin/env bash\n. "%s" || exit 3\nsuite_deadline_scale\n' "$TMPROOT/lone/suite-deadline.sh" > "$TMPROOT/lone.sh"
lone_out="$(SUITE_WALL_SCALE=2 bash "$TMPROOT/lone.sh" 2>&1)"; lone_rc=$?
case "$lone_rc:$lone_out" in
  "2:"*"lib/whole-number.sh, which reads it, could not be loaded"*) check "#4987 a factor the missing whole-number.sh cannot read is refused naming the missing file" ok ;;
  *) check "#4987 a factor the missing whole-number.sh cannot read is refused naming the missing file" "exit=$lone_rc out=$lone_out" ;;
esac
case "$lone_out" in
  *"is not a whole number"*) check "#4987 ... and never as a factor that is not a whole number" "out=$lone_out" ;;
  *) check "#4987 ... and never as a factor that is not a whole number" ok ;;
esac
for bad in two 0 00 1.5 -2 ''; do
  run_scaled scaled-own 125 SUITE_WALL_SCALE="$bad"
  case "$sc_rc:$(cat "$TMPROOT/scaled-own.out")" in
    "2:"*"SUITE_WALL_SCALE='$bad' is not a whole number above zero"*) check "#4987 a factor of '$bad' is refused, loudly, before the suite runs" ok ;;
    *) check "#4987 a factor of '$bad' is refused, loudly, before the suite runs" "exit=$sc_rc out=$(cat "$TMPROOT/scaled-own.out")" ;;
  esac
done

# ---------------------------------------------------------------------------
# Every suite arms it, and one that does not fails here (claude-config#465).
# ---------------------------------------------------------------------------
# #444 armed only the suite it reproduced, so the other suites went on having no wall clock when
# run directly, and nothing required one: a behaviour each suite must opt into is a convention
# until something fails on the one that does not (L621, L613).
#
# Whether a suite arms is lib/suite-arms-check.sh's answer, the one scanners-before-push.sh also
# asks of each suite a push adds or changes (claude-config#2330), so the push and this scan cannot
# disagree about a file. Missing, this check cannot be made, and that is a failure, never a pass.
if . "$DIR/lib/suite-arms-check.sh" 2>/dev/null && declare -F suite_arms_deadline >/dev/null; then
  arms_deadline(){ suite_arms_deadline "$1"; }
else
  check "#2330 lib/suite-arms-check.sh loads, the one answer to whether a suite arms" "it is missing or holds no suite_arms_deadline"
  arms_deadline(){ return 2; }
fi
# Whether a suite runs git before it arms, the same library's answer (claude-config#5058). Missing,
# every suite reads as unread below, never as one that runs git only once armed.
if declare -F suite_git_before_arm >/dev/null; then
  git_before_arm(){ suite_git_before_arm "$1"; }
else
  check "#5058 lib/suite-arms-check.sh holds suite_git_before_arm, the one answer to whether a suite runs git before it arms" "it holds no suite_git_before_arm"
  git_before_arm(){ return 2; }
fi
# A file it cannot read is said to be unread (2), never judged unarmed or armed.
arms_deadline "$TMPROOT/probe-not-there.sh"; ad_rc=$?
[ "$ad_rc" -eq 2 ] \
  && check "#2330 a suite that cannot be read is reported unread, not judged" ok \
  || check "#2330 a suite that cannot be read is reported unread, not judged" "returned $ad_rc"
# Seen to fail before it is trusted (L1): each way of not arming is refused, and the real shape
# passes. Without the pass, a predicate refusing everything would satisfy the refusals.
printf '#!/usr/bin/env bash\necho no deadline here\n' > "$TMPROOT/probe-none.sh"
printf '#!/usr/bin/env bash\n# . lib/suite-deadline.sh\n# suite_deadline_arm\n' > "$TMPROOT/probe-comment.sh"
printf '#!/usr/bin/env bash\n. "$DIR/lib/suite-deadline.sh" || exit 1\n' > "$TMPROOT/probe-sourced-only.sh"
printf '#!/usr/bin/env bash\nsuite_deadline_arm || exit $?\n' > "$TMPROOT/probe-armed-only.sh"
printf '#!/usr/bin/env bash\n. "$DIR/lib/suite-deadline.sh" || exit 1\nsuite_deadline_arm || exit $?\n' > "$TMPROOT/probe-armed.sh"
probe_bad=""
for p in none comment sourced-only armed-only; do
  arms_deadline "$TMPROOT/probe-$p.sh" && probe_bad="$probe_bad $p"
done
[ -z "$probe_bad" ] \
  && check "#465 the scan refuses a suite that does not arm, or only mentions it, or does half" ok \
  || check "#465 the scan refuses a suite that does not arm, or only mentions it, or does half" "it accepted:$probe_bad"
arms_deadline "$TMPROOT/probe-armed.sh" \
  && check "#465 and accepts one that sources the helper and arms it" ok \
  || check "#465 and accepts one that sources the helper and arms it" "it refused the armed probe"

# ---------------------------------------------------------------------------
# Arming takes git's own repository settings out of the suite (claude-config#5058).
# ---------------------------------------------------------------------------
# Git hands GIT_DIR and the rest to every hook it runs, and a GIT_DIR outranks every git -C, so a
# suite started from a hook made its fixture checkouts' commits, branches and worktrees in the hook's
# repository. Arming clears them, the runner clears them too, and every suite arms (above), so the
# one way left to reach them is git run before the arm, which the scan below refuses as far as a
# plain reading of the suite's own lines can see (lib/suite-arms-check.sh says what it reads). The
# names are written out here rather than read from lib/suite-isolation.sh, so one dropped there
# fails here. GIT_ALLOW_PROTOCOL is kept: it narrows what git may fetch.
GE_NAMES="GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_NAMESPACE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CONFIG GIT_SHALLOW_FILE GIT_GRAFT_FILE GIT_IMPLICIT_WORK_TREE GIT_NO_REPLACE_OBJECTS GIT_REPLACE_REF_BASE"
ge_git(){ ( for n in $GE_NAMES; do unset "$n"; done; git "$@" ); }
mk_armed "$TMPROOT/git-env.sh" "for n in $GE_NAMES GIT_ALLOW_PROTOCOL; do printf '%s=%s\n' \"\$n\" \"\${!n-<unset>}\"; done"
ge_out="$(GIT_DIR="$TMPROOT/nowhere/.git" GIT_WORK_TREE="$TMPROOT/nowhere" GIT_INDEX_FILE="$TMPROOT/nowhere/index" \
  GIT_PREFIX=sub/ GIT_COMMON_DIR="$TMPROOT/nowhere/.git" GIT_OBJECT_DIRECTORY="$TMPROOT/nowhere/objects" \
  GIT_ALTERNATE_OBJECT_DIRECTORIES="$TMPROOT/nowhere/objects" GIT_QUARANTINE_PATH="$TMPROOT/nowhere/objects" \
  GIT_NAMESPACE=decoy GIT_CONFIG_PARAMETERS="'user.name'='decoy'" GIT_CONFIG_COUNT=1 GIT_ALLOW_PROTOCOL=file \
  GIT_CONFIG="$TMPROOT/nowhere/config" GIT_SHALLOW_FILE="$TMPROOT/nowhere/shallow" \
  GIT_GRAFT_FILE="$TMPROOT/nowhere/grafts" GIT_IMPLICIT_WORK_TREE=0 GIT_NO_REPLACE_OBJECTS=1 \
  GIT_REPLACE_REF_BASE=refs/decoy/ SUITE_WALL_POLL=1 bash "$TMPROOT/git-env.sh" 2>&1)"
ge_left=""
for n in $GE_NAMES; do grep -qx "$n=<unset>" <<< "$ge_out" || ge_left="$ge_left $n"; done
grep -q '^finished$' <<< "$ge_out" && [ -z "$ge_left" ] \
  && check "#5058 a suite that arms is left none of git's repository settings it inherited" ok \
  || check "#5058 a suite that arms is left none of git's repository settings it inherited" "still set:${ge_left:- none, but it did not finish} out=$ge_out"
grep -qx 'GIT_ALLOW_PROTOCOL=file' <<< "$ge_out" \
  && check "#5058 and keeps GIT_ALLOW_PROTOCOL" ok \
  || check "#5058 and keeps GIT_ALLOW_PROTOCOL" "out=$ge_out"
# The library writes the names out twice, once to clear and once to list for a check that plants
# them (tools/test-shifted-clock.sh), so the two are held to the same names here.
ge_listed="$( . "$DIR/lib/suite-isolation.sh" && suite_isolation_git_repo_vars | tr '\n' ' ')"
[ "$ge_listed" = "$GE_NAMES " ] \
  && check "#5058 suite_isolation_git_repo_vars lists exactly the names cleared" ok \
  || check "#5058 suite_isolation_git_repo_vars lists exactly the names cleared" "it listed '$ge_listed'"
ge_kept="$( . "$DIR/lib/suite-isolation.sh" || exit 1
  for n in $ge_listed; do export "$n=planted"; done
  suite_isolation_no_git_repo
  for n in $ge_listed; do [ -z "${!n+set}" ] || printf '%s ' "$n"; done )"
[ -n "$ge_listed" ] && [ -z "$ge_kept" ] \
  && check "#5058 and suite_isolation_no_git_repo clears every name it lists" ok \
  || check "#5058 and suite_isolation_no_git_repo clears every name it lists" "left set: ${ge_kept:-(nothing was listed)}"
# Git's own list of the settings that belong to one repository, from the git on the machine running
# this, so a name a later git adds fails here rather than passing through to every suite.
ge_local="$(git rev-parse --local-env-vars 2>/dev/null)"
ge_missing=""
for n in $ge_local; do
  case " $ge_listed " in *" $n "*) ;; *) ge_missing="$ge_missing $n" ;; esac
done
[ -n "$ge_local" ] && [ -z "$ge_missing" ] \
  && check "#5058 the list covers every name git rev-parse --local-env-vars prints" ok \
  || check "#5058 the list covers every name git rev-parse --local-env-vars prints" "missing:${ge_missing:- nothing, but git printed no names}"

# End to end, against a decoy named by GIT_DIR as a git hook names its own repository: a fixture
# checkout's init, commit, branch and worktree, made first by a script that does not arm (the
# control, which must land in the decoy, or an untouched decoy proves nothing, L1) and then by one
# that does.
GE_DECOY="$TMPROOT/git-env-decoy"
ge_git init -q "$GE_DECOY"
ge_git -C "$GE_DECOY" -c user.name=d -c user.email=d@d.invalid commit -q --allow-empty -m decoy
ge_state(){ ge_git -C "$GE_DECOY" for-each-ref --format='%(refname) %(objectname)'; ge_git -C "$GE_DECOY" worktree list --porcelain | grep -c '^worktree '; }
GE_FIXTURE='fx="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.git-env-fx.XXXXXXXX")"
git -C "$fx" init -q
git -C "$fx" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m fixture
git -C "$fx" branch fixture-branch
git -C "$fx" worktree add -q "$fx.wt" fixture-branch
rm -rf "$fx" "$fx.wt"'
printf '#!/usr/bin/env bash\n%s\necho finished\n' "$GE_FIXTURE" > "$TMPROOT/git-env-unarmed.sh"
mk_armed "$TMPROOT/git-env-armed.sh" "$GE_FIXTURE"
ge_before="$(ge_state)"
GIT_DIR="$GE_DECOY/.git" bash "$TMPROOT/git-env-unarmed.sh" > /dev/null 2>&1
ge_control="$(ge_state)"
[ "$ge_control" != "$ge_before" ] \
  && check "#5058 control: a fixture checkout made with GIT_DIR inherited lands in the decoy" ok \
  || check "#5058 control: a fixture checkout made with GIT_DIR inherited lands in the decoy" "the decoy stayed at $ge_before"
ge_out="$(GIT_DIR="$GE_DECOY/.git" SUITE_WALL_POLL=1 bash "$TMPROOT/git-env-armed.sh" 2>&1)"
ge_after="$(ge_state)"
grep -q '^finished$' <<< "$ge_out" && [ "$ge_after" = "$ge_control" ] \
  && check "#5058 the same fixture checkout made by a suite that arms leaves the decoy untouched" ok \
  || check "#5058 the same fixture checkout made by a suite that arms leaves the decoy untouched" "before=$ge_control after=$ge_after out=$ge_out"

# The scan, seen to fail before it is trusted (L1): git before the arm is refused however it is
# spelled, and a mention of git in a comment, or git after the arm, is not.
ARM_LINES='. "$DIR/lib/suite-deadline.sh" || exit 1
suite_deadline_arm || exit $?'
printf '#!/usr/bin/env bash\ngit init -q "$1"\n%s\n' "$ARM_LINES" > "$TMPROOT/probe-git-first.sh"
printf '#!/usr/bin/env bash\nroot="$(git rev-parse --show-toplevel)"\n%s\n' "$ARM_LINES" > "$TMPROOT/probe-git-subst.sh"
printf '#!/usr/bin/env bash\ncd /tmp && command git -C x status\n%s\n' "$ARM_LINES" > "$TMPROOT/probe-git-command.sh"
printf '#!/usr/bin/env bash\ngit init -q "$1"\necho no deadline here\n' > "$TMPROOT/probe-git-unarmed.sh"
printf '#!/usr/bin/env bash\n# git init is what the fixture does below\n%s\ngit init -q "$1"\n' "$ARM_LINES" > "$TMPROOT/probe-git-after.sh"
probe_bad=""
for p in git-first git-subst git-command git-unarmed; do
  git_before_arm "$TMPROOT/probe-$p.sh" > /dev/null || probe_bad="$probe_bad $p"
done
[ -z "$probe_bad" ] \
  && check "#5058 the scan refuses a suite that runs git before it arms, or never arms" ok \
  || check "#5058 the scan refuses a suite that runs git before it arms, or never arms" "it accepted:$probe_bad"
ge_line="$(git_before_arm "$TMPROOT/probe-git-first.sh")"
[ "$ge_line" = 2 ] \
  && check "#5058 and names the line of that git command" ok \
  || check "#5058 and names the line of that git command" "it named '$ge_line'"
git_before_arm "$TMPROOT/probe-git-after.sh" > /dev/null; ge_rc=$?
[ "$ge_rc" -eq 1 ] \
  && check "#5058 and accepts one that arms first, whatever its comments say" ok \
  || check "#5058 and accepts one that arms first, whatever its comments say" "returned $ge_rc"
git_before_arm "$TMPROOT/probe-not-there.sh" > /dev/null; ge_rc=$?
[ "$ge_rc" -eq 2 ] \
  && check "#5058 a suite it cannot read is reported unread, not judged" ok \
  || check "#5058 a suite it cannot read is reported unread, not judged" "returned $ge_rc"

# One row per shape (claude-config#5058, review 1). Each probe is a whole suite text; the arm is the
# real two lines. refused_shape and accepted_shape say what the scan must answer for it.
mk_shape(){ { printf '#!/usr/bin/env bash\n'; cat; } > "$TMPROOT/shape-$1.sh"; }
refused_shape(){   # refused_shape <shape> <description>
  local rc; git_before_arm "$TMPROOT/shape-$1.sh" > /dev/null; rc=$?
  [ "$rc" -eq 0 ] && check "#5058 the scan refuses $2" ok || check "#5058 the scan refuses $2" "returned $rc"
}
accepted_shape(){   # accepted_shape <shape> <description>
  local rc; git_before_arm "$TMPROOT/shape-$1.sh" > /dev/null; rc=$?
  [ "$rc" -eq 1 ] && check "#5058 the scan accepts $2" ok || check "#5058 the scan accepts $2" "returned $rc"
}
mk_shape args <<EOF
git "\$@"
$ARM_LINES
EOF
refused_shape args 'git "$@" before the arm'
mk_shape abs <<EOF
/usr/bin/git init -q fx
$ARM_LINES
EOF
refused_shape abs 'git by an absolute path before the arm'
mk_shape quoted <<EOF
"git" init -q fx
$ARM_LINES
EOF
refused_shape quoted 'a quoted git before the arm'
mk_shape var <<EOF
G=git
\$G init -q fx
$ARM_LINES
EOF
refused_shape var 'git through a variable set to git, before the arm'
mk_shape array <<EOF
G=(/usr/bin/git -C fx)
"\${G[@]}" init -q
$ARM_LINES
EOF
refused_shape array 'git through an array set to git, before the arm'
mk_shape notgit <<EOF
G=gitk
\$G --version
$ARM_LINES
EOF
accepted_shape notgit 'a variable set to something other than git'
mk_shape fn-after <<EOF
mkfx() {
  git init -q "\$1"
}
$ARM_LINES
mkfx fx
EOF
accepted_shape fn-after 'git inside a function defined before the arm and called after it'
mk_shape fn-before <<EOF
mkfx() {
  git init -q "\$1"
}
mkfx fx
$ARM_LINES
EOF
refused_shape fn-before 'a call before the arm to a function of the suite that runs git'
mk_shape fn-oneline <<EOF
mkfx(){ git init -q "\$1"; }
mkfx fx
$ARM_LINES
EOF
refused_shape fn-oneline 'a call before the arm to a one line function that runs git'
mk_shape arm-in-fn-late <<EOF
setup() {
  . "\$DIR/lib/suite-deadline.sh" || exit 1
  suite_deadline_arm || exit \$?
}
git init -q fx
setup
EOF
refused_shape arm-in-fn-late 'git before the call to a function that arms'
mk_shape arm-in-fn-early <<EOF
setup() {
  . "\$DIR/lib/suite-deadline.sh" || exit 1
  suite_deadline_arm || exit \$?
}
setup
git init -q fx
EOF
accepted_shape arm-in-fn-early 'git after the call to a function that arms'
# A file the suite sources is not read, and the message says so rather than claiming it (the limit
# is pinned here so a change to it is a decision, not a drift).
mk_shape sourced <<EOF
. "\$DIR/lib/makes-a-fixture.sh"
$ARM_LINES
EOF
accepted_shape sourced 'a helper sourced before the arm, which it does not read'
case "$SUITE_GIT_BEFORE_ARM_WHY" in
  *"Not read: git run by a file the suite sources before it arms"*) check "#5058 and its message says it does not read a sourced file" ok ;;
  *) check "#5058 and its message says it does not read a sourced file" "message: $SUITE_GIT_BEFORE_ARM_WHY" ;;
esac

# The suites are the ones the RUNNER runs, asked of the runner itself, so the scan and the runner
# cannot disagree about what a suite is (L41, L247).
scan_dirs="$(HOOK_TESTS_LIST_ONLY=1 bash "$DIR/run-all-tests.sh" 2>/dev/null)"
scanned=0
unarmed=""
unread=""
git_early=""
while IFS= read -r d; do
  [ -n "$d" ] || continue
  for s in "$d"/test-*.sh; do
    [ -f "$s" ] || continue
    scanned=$((scanned + 1))
    arms_deadline "$s"
    case $? in
      0) ;;
      1) unarmed="$unarmed  $s
" ;;
      *) unread="$unread  $s
" ;;
    esac
    gb_line="$(git_before_arm "$s")"
    case $? in
      0) git_early="$git_early  $s line $gb_line
" ;;
      1) ;;
      *) unread="$unread  $s
" ;;
    esac
  done
done <<EOF
$scan_dirs
EOF
# Read as a count before it is read as a verdict: a scan that found nothing to scan passes every
# suite it never looked at (L98, L288).
[ "$scanned" -gt 0 ] \
  && check "#465 the scan read the suites the runner runs ($scanned of them)" ok \
  || check "#465 the scan read the suites the runner runs ($scanned of them)" "the runner listed: ${scan_dirs:-nothing}"
if [ -z "$unarmed" ]; then
  check "#465 every suite arms its own deadline" ok
else
  # The wording is the library's, the same words the push gate refuses with (#2330).
  check "#465 every suite arms its own deadline" "these $SUITE_ARMS_WHY:
$unarmed"
fi
[ -z "$git_early" ] \
  && check "#5058 no suite runs git before it arms" ok \
  || check "#5058 no suite runs git before it arms" "these $SUITE_GIT_BEFORE_ARM_WHY:
$git_early"
# A suite that could not be read, or a check that could not load, is said in those words: neither
# armed nor unarmed, and never a pass (#2330, L10).
[ -z "$unread" ] \
  && check "#2330 every suite could be read and judged" ok \
  || check "#2330 every suite could be read and judged" "these could not be read, or lib/suite-arms-check.sh did not load:
$unread"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
