#!/usr/bin/env bash
#
# test-load-window.sh: tools/load-window.sh, the one helper a deliberate load reproduction runs in,
# and lib/load-window.sh, the record of its windows the merge helper and the suite pile notice name
# (claude-config#1618).
#
# The clock and the sleep are injected (L524): the clock is a file, and the sleep advances it and
# runs whatever the case has queued for that moment (clearing a process table, starting a merge), so
# nothing here waits on time passing. The process table is a fixture (SYNC_PS_FIXTURE) except in the
# one case that proves the real one is read. What the helper STARTS is real (busy loops, a command),
# because whether those are stopped is the point, and every check of that is on a condition: a
# process gone, a file present, never a duration (L290). The waits on a background helper have a
# ceiling only a hang reaches.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/load-window.sh"
LIB="$DIR/../payload/hooks/lib/load-window.sh"

W="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.loadwindow.XXXXXXXX")" || W=""
case "${W%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$W'" >&2; exit 2 ;; esac
BG=""
cleanup(){ [ -z "$BG" ] || { pkill -9 -P "$BG" 2>/dev/null; kill -9 "$BG" 2>/dev/null; }; rm -rf "$W"; }
trap cleanup EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
says(){ case "$3" in *"$2"*) ok ;; *) bad "$1 (wanted [$2] in: ${3:0:600})" ;; esac; }
lacks(){ case "$3" in *"$2"*) bad "$1 (did not want [$2] in: ${3:0:600})" ;; *) ok ;; esac; }
eq(){ if [ "$2" = "$3" ]; then ok; else bad "$1 (wanted '$2', got '$3')"; fi; }

# A wait on a condition, with the one ceiling only a hang reaches (lib/hang-wait.sh, #1620).
. "$DIR/../payload/hooks/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
# The gate the slowed copy of the tool waits at is a pipe made by lib/fifo-gate.sh, which holds it
# open until the same ceiling.
. "$DIR/../payload/hooks/lib/fifo-gate.sh" || { echo "FAIL: lib/fifo-gate.sh could not be read, so this suite's pipes would have no keeper"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
# Each wait is hang_wait on a condition written out at the call, 0 once true, 1 at the ceiling: one
# handed through a function of this suite, or built from a value, is a condition the Slack drafts gate
# cannot read, so it stops following this suite's variables there (#2538).
# Gone means not running: a killed process waiting to be reaped (state Z) is gone, since it runs
# nothing and holds nothing, and whether the system has reaped it yet is not the helper's to decide.
gone(){ ! kill -0 "$1" 2>/dev/null || case "$(ps -o stat= -p "$1" 2>/dev/null)" in *Z*) true ;; *) false ;; esac; }
group_empty(){ local p; for p in $(pgrep -g "$1" 2>/dev/null); do gone "$p" || return 1; done; return 0; }

mkdir -p "$W/bin"
# The fake sleep: advances the clock by its argument, then runs the case's queued hook, if any.
cat > "$W/bin/fake-sleep" <<'SH'
#!/usr/bin/env bash
c="$(cat "$LW_CLOCK")"; echo $(( c + ${1%.*} )) > "$LW_CLOCK"
n="$(cat "$LW_CLOCK.sleeps" 2>/dev/null || echo 0)"; n=$((n + 1)); echo "$n" > "$LW_CLOCK.sleeps"
[ ! -f "$LW_HOOK.$n" ] || HELPER_PID="$PPID" bash "$LW_HOOK.$n"
exit 0
SH
chmod +x "$W/bin/fake-sleep"

T0=1792800000   # 2026-10-23 03:20:00 UTC, 20:00:00 ET the day before
case_dir=""
fresh(){   # a world of its own for each case
  case_dir="$W/case.$1"; mkdir -p "$case_dir/turns" "$case_dir/merge-turns"
  : > "$case_dir/ps"
  echo "$T0" > "$case_dir/clock"
  export LW_CLOCK="$case_dir/clock" LW_HOOK="$case_dir/hook"
  export LOAD_WINDOW_NOW="cat $case_dir/clock" LOAD_WINDOW_SLEEP="$W/bin/fake-sleep"
  export SYNC_PS_FIXTURE="$case_dir/ps" LOAD_WINDOW_MERGE_TURNS="$case_dir/merge-turns" LOAD_WINDOW_MERGE_PHASES="$case_dir/merge-phases"
  export LOAD_WINDOW_DIR="$case_dir/lw" LOAD_WINDOW_WAIT_POLL=5 LOAD_WINDOW_POLL=1
  unset LOAD_WINDOW_WAIT_SECONDS LOAD_WINDOW_HOLD_SECONDS
}
record(){ cat "$LOAD_WINDOW_DIR/windows.tsv" 2>/dev/null; }
run(){ OUT="$(bash "$TOOL" "$@" 2>&1)"; RC=$?; }

# A command that says where it is: its own pid, the workers' group, and how many workers are running
# in that group. The workers' shell is started beside the command, never before it, so a command can
# be running before any worker is: on GitHub's runner on 2026-11-20 a count taken the moment the
# command started found 3 in the group, its shell and the watchdog's two, where this Mac found all 6
# in five runs of five (#3333). So a case that wants workers says how many (its third word), and the
# command waits for that many, a condition with the ceiling only a hang reaches (L290), before it
# counts. A worker is counted as what it is: a child of the group's shell, whose pid is the group's
# id, running the loop with its limit written in as a number. The shell and its watchdog do not
# carry that command line, and a process a launching worker has just started is not the shell's
# child, so the count is the workers and nothing else.
export LW_HANG_LIB="$DIR/../payload/hooks/lib/hang-wait.sh"
cat > "$W/report.sh" <<'SH'
#!/usr/bin/env bash
echo "$$" > "$1.pid"
echo "$LOAD_WINDOW_WORKERS_PGID" > "$1.wgroup"
workers(){
  [ -n "$LOAD_WINDOW_WORKERS_PGID" ] || { echo 0; return; }
  pgrep -g "$LOAD_WINDOW_WORKERS_PGID" -P "$LOAD_WINDOW_WORKERS_PGID" -f 'SECONDS -lt [0-9]' | wc -l | tr -d ' '
}
want="${3:-}"   # by name: inside hang_wait a numbered word is hang_wait's own
if [ -n "$want" ] && [ -z "${LW_COUNT_AT_ONCE:-}" ]; then
  . "$LW_HANG_LIB"
  hang_wait '[ "$(workers)" -ge "$want" ]' 0.05 || :
fi
workers > "$1.wcount"
echo "the command ran"
exit "${2:-0}"
SH
# While that command waits for its workers the window's clock must not run out under it: each look
# of the window moves the injected clock on a second without a second passing. So a case that
# counts workers holds the window's first look until the count is written, or the command has gone
# without writing one, which the case's own check of the count then fails on.
hold_look_for_count(){   # adds to the hook of the case's first look
  cat >> "$case_dir/hook.1" <<SH
. "$LW_HANG_LIB"
$(declare -f gone)
hang_wait '[ -s "$case_dir/r.wcount" ] || { [ -s "$case_dir/r.pid" ] && gone "\$(cat "$case_dir/r.pid")"; }'
SH
}
# A command that never ends on its own.
cat > "$W/forever.sh" <<'SH'
#!/usr/bin/env bash
echo "$$" > "$1.pid"
echo "$LOAD_WINDOW_WORKERS_PGID" > "$1.wgroup"
exec sleep 617
SH

# =================================================================================================
# 1. Usage: a window is bounded at three minutes, and needs something to run.
# =================================================================================================
fresh usage
run --seconds 181 --workers 1
eq "#1618 a window past 180 seconds is refused as a usage fault" 2 "$RC"
says "#1618 and the refusal names the cap" "outside 1 to 180" "$OUT"
run --workers 1
eq "#1618 a window with no --seconds is refused" 2 "$RC"
run --seconds 5 --workers 0 --spawners 0
eq "#1618 a window with no workers and no command is refused" 2 "$RC"
says "#2568 and the refusal says it has nothing to run" "a window with no command needs at least one worker" "$OUT"
eq "#1618 and none of these recorded a window" "" "$(record)"
# A window given a command may add no load of its own (#2568): a measurement needs the window only
# for its turn, its wait for merges and full suites, its ceiling and its cleanup.
fresh noworkers
run --seconds 30 --workers 0 --spawners 0 --label "measure only" -- bash "$W/report.sh" "$case_dir/r" 4
eq "#2568 a command with no workers runs, and its exit comes back" 4 "$RC"
says "#2568 the command's output is passed through" "the command ran" "$OUT"
says "#2568 the start says plainly there were no busy workers" "Window started at 20:00:00 ET, until 20:00:30 ET at the latest: no busy workers, \"measure only\"" "$OUT"
lacks "#2568 and never as a count of zero" "0 busy and 0 process launching" "$OUT"
eq "#2568 no workers' group was started for the command to find" "" "$(cat "$case_dir/r.wgroup" 2>/dev/null)"
rec="$(record)"
says "#2568 the window is recorded with no workers" "$(printf '\t0\t0\tmeasure only')" "$rec"
says "#2568 and its end" "the command finished (exit 4)" "$rec"
run --status
says "#2568 --status says plainly the window had no busy workers" "no busy workers, \"measure only\"" "$OUT"
lacks "#2568 and never as a count of zero" "0 busy and 0 process launching" "$OUT"
eq "#2568 the window's turn is given up" "" "$(ls "$LOAD_WINDOW_DIR/queue/turn" 2>/dev/null | grep -E '^[0-9]+$')"
n="$( . "$LIB" && load_window_note "$((T0 + 60))" )"
says "#2568 the sentence the merge helper appends says it had no busy workers" "(tools/load-window.sh, pid " "$n"
says "#2568 in words" "no busy workers, \"measure only\")" "$n"
lacks "#2568 and never as a count of zero" "0 busy and 0 process launching" "$n"
# A leading zero is a number, never an octal error that kills the run (lessons review, #1640).
fresh zeros
run --seconds 09 --workers 08 --spawners 09 -- bash "$W/report.sh" "$case_dir/r"
eq "#1618 numbers with a leading zero are read as base ten" 0 "$RC"
says "#1618 and said as such" "8 busy and 9 process launching workers" "$OUT"

# =================================================================================================
# 2. A quiet Mac: the window runs the command with its workers, records its start and end in ET,
#    passes the command's exit back, and leaves nothing running.
# =================================================================================================
fresh quiet
hold_look_for_count
run --seconds 30 --workers 2 --spawners 1 --label "quiet case" -- bash "$W/report.sh" "$case_dir/r" 3 3
eq "#1618 the command's own exit comes back" 3 "$RC"
says "#1618 the command's output is passed through" "the command ran" "$OUT"
says "#1618 the start is said in ET" "Window started at 20:00:00 ET, until 20:00:30 ET at the latest: 2 busy and 1 process launching workers, \"quiet case\"" "$OUT"
says "#1618 and the end, with how it ended" "the command finished (exit 3)" "$OUT"
# All 3 workers, the 2 busy and the 1 launching processes, ran while the command did.
eq "#1618 the workers were running while the command ran" 3 "$(cat "$case_dir/r.wcount" 2>/dev/null)"
wg="$(cat "$case_dir/r.wgroup" 2>/dev/null)"
if [ -n "$wg" ] && group_empty "$wg"; then ok; else bad "#1618 the workers' group is empty once the window ends (group '$wg')"; fi
rec="$(record)"
says "#1618 the record holds the start" "$(printf 'start\t%s.' "$T0")" "$rec"
says "#1618 with its deadline, workers and label" "$(printf '\t%s\t' $((T0 + 30)))" "$rec"
says "#1618 and the end" "the command finished (exit 3)" "$rec"
eq "#1618 the window's turn is given up" "" "$(ls "$LOAD_WINDOW_DIR/queue/turn" 2>/dev/null | grep -E '^[0-9]+$')"
# The order GitHub's runner met (#3333), staged and not left to chance: a copy of the tool whose
# workers' shell starts its watchdog and then waits at a gate before it starts any worker, so the
# command is running with no worker beside it for as long as the gate is shut. The gate is a named
# pipe the shell reads, which waits without a process of its own.
SLOW="$W/slow"
mkdir -p "$SLOW/tools" "$SLOW/payload/hooks"
awk '{ print } /^    \(sleep "\$lim"; kill -KILL 0\) &$/ { print "    read _ < \"$LW_SLOW_GATE\" || :" }' "$TOOL" > "$SLOW/tools/load-window.sh"
cp -R "$DIR/../payload/hooks/lib" "$SLOW/payload/hooks/lib"
eq "#3333 the copy's workers wait at the gate, in one place" 1 "$(grep -c 'LW_SLOW_GATE' "$SLOW/tools/load-window.sh")"
# Control: the gate is never opened and the command counts the moment it starts, as it did until
# #3333. It finds no worker, which is what the runner's count of 3 was.
fresh slowatonce
fifo_gate_make "$case_dir/gate"; export LW_SLOW_GATE="$case_dir/gate"
OUT="$(LW_COUNT_AT_ONCE=1 bash "$SLOW/tools/load-window.sh" --seconds 30 --workers 2 --spawners 1 -- bash "$W/report.sh" "$case_dir/r" 0 3 2>&1)"; RC=$?
eq "#3333 control: the command ran beside a workers' shell that had started none" 0 "$RC"
eq "#3333 control: and a count taken at once finds no worker" 0 "$(cat "$case_dir/r.wcount" 2>/dev/null)"
wg="$(cat "$case_dir/r.wgroup" 2>/dev/null)"
if [ -n "$wg" ] && hang_wait 'group_empty "$wg"'; then ok; else bad "#3333 control: a workers' shell still at the gate is stopped with the window (group '$wg')"; fi
# The same order with the command waiting for its workers: the window's first look finds none, opens
# the gate, and holds until the command has counted. It keeps the gate open until then, so the word
# it wrote is still there whenever the shell comes to read it.
fresh slowwaits
fifo_gate_make "$case_dir/gate"; export LW_SLOW_GATE="$case_dir/gate"
cat > "$case_dir/hook.1" <<SH
. "$LW_HANG_LIB"
hang_wait '[ -s "$case_dir/r.wgroup" ]'
g="\$(cat "$case_dir/r.wgroup")"
pgrep -g "\$g" -P "\$g" -f 'SECONDS -lt [0-9]' | wc -l | tr -d ' ' > "$case_dir/before"
exec 3<>"$case_dir/gate"
echo go >&3
SH
hold_look_for_count
OUT="$(bash "$SLOW/tools/load-window.sh" --seconds 30 --workers 2 --spawners 1 -- bash "$W/report.sh" "$case_dir/r" 0 3 2>&1)"; RC=$?
eq "#3333 a command started before any worker still finishes inside the window" 0 "$RC"
eq "#3333 it was running with no worker beside it when the window first looked" 0 "$(cat "$case_dir/before" 2>/dev/null)"
eq "#3333 and it counted its workers once all 3 were running" 3 "$(cat "$case_dir/r.wcount" 2>/dev/null)"
wg="$(cat "$case_dir/r.wgroup" 2>/dev/null)"
if [ -n "$wg" ] && hang_wait 'group_empty "$wg"'; then ok; else bad "#3333 the workers' group is empty once that window ends (group '$wg')"; fi
unset LW_SLOW_GATE

# =================================================================================================
# 3. Waits for a merge-when-ready.sh run, without starting anything, and runs once it has gone.
# =================================================================================================
fresh waitmerge
printf '%s\n' "4242 1 00:05 /bin/bash /Users/x/.claude/hooks/lib/merge-when-ready.sh 7 --squash" > "$case_dir/ps"
printf '%s\n' "cp \"$LOAD_WINDOW_DIR/windows.tsv\" \"$case_dir/record-while-waiting\" 2>/dev/null; : > \"$case_dir/ps\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
eq "#1618 once the merge has gone the window runs" 0 "$RC"
says "#1618 it said what it waited for" "Waiting for a merge-when-ready.sh run (/bin/bash /Users/x/.claude/hooks/lib/merge-when-ready.sh 7 --squash)" "$OUT"
eq "#1618 and nothing was recorded while it waited" "" "$(cat "$case_dir/record-while-waiting" 2>/dev/null)"
says "#1618 and the window started after the wait, on the injected clock" "Window started at 20:00:05 ET" "$OUT"

# =================================================================================================
# 4. A full suite run is waited for too; a command line merely NAMING the scripts is not a run.
# =================================================================================================
fresh suite
printf '%s\n' "5151 1 01:05 bash payload/hooks/run-all-tests.sh" > "$case_dir/ps"
printf '%s\n' ": > \"$case_dir/ps\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1618 a full suite run is waited for" "Waiting for a full suite run (bash payload/hooks/run-all-tests.sh)" "$OUT"
fresh namers
printf '%s\n' "6161 1 00:01 grep -n merge-when-ready.sh notes.txt" "6162 1 00:01 vim payload/hooks/run-all-tests.sh" "6163 1 00:01 bash payload/hooks/test-run-all-tests.sh" > "$case_dir/ps"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
lacks "#1618 a grep, an editor and a single suite are not runs to wait for" "Waiting for" "$OUT"
eq "#1618 so the window ran at once" 0 "$RC"
# A suite's own fixtures are not runs either (#1620): the runner started by test-run-all-tests.sh and
# the merge helper started by test-merge-when-ready.sh, as on 2026-10-24, when one builder's full run
# read as five full suite runs. Only the root run counts.
fresh fixtures
printf '%s\n' "7001 1 00:01 bash /w/payload/hooks/test-run-all-tests.sh" \
  "7002 7001 00:01 bash /tmp/claude-sync-work.runner.x/run-all-tests.sh" \
  "7003 1 00:01 bash /w/payload/hooks/test-merge-when-ready.sh" \
  "7004 7003 00:01 bash /w/payload/hooks/lib/merge-when-ready.sh 7 --squash" > "$case_dir/ps"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
lacks "#1620 a suite's own runner and merge helper are fixtures, not runs to wait for" "Waiting for" "$OUT"
fresh nested
printf '%s\n' "7101 1 05:00 bash /w/payload/hooks/run-all-tests.sh" \
  "7102 7101 01:00 bash /w/payload/hooks/test-run-all-tests.sh" \
  "7103 7102 00:01 bash /tmp/claude-sync-work.runner.x/run-all-tests.sh" > "$case_dir/ps"
printf '%s\n' ": > \"$case_dir/ps\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1620 a full run is one run however many fixtures it starts" "Waiting for a full suite run (bash /w/payload/hooks/run-all-tests.sh)," "$OUT"
# Several runs are said by kind and count, once while the kinds and counts stay as they are, rather
# than once per look as the runs inside them come and go.
fresh many
printf '%s\n' "7201 1 05:00 bash /w/a/payload/hooks/run-all-tests.sh" "7202 1 05:00 bash /w/b/payload/hooks/run-all-tests.sh" \
  "7203 1 00:30 bash /x/.claude/hooks/lib/merge-when-ready.sh 9 --squash" > "$case_dir/ps"
printf '%s\n' "printf '%s\n' '7201 1 05:00 bash /w/a/payload/hooks/run-all-tests.sh' '7204 1 00:01 bash /w/c/payload/hooks/run-all-tests.sh' '7203 1 00:30 bash /x/.claude/hooks/lib/merge-when-ready.sh 9 --squash' > \"$case_dir/ps\"" > "$case_dir/hook.1"
printf '%s\n' ": > \"$case_dir/ps\"" > "$case_dir/hook.2"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1620 several runs are said by kind and count" "Waiting for 1 merge-when-ready.sh run and 2 full suite runs, among them a full suite run (bash /w/a/payload/hooks/run-all-tests.sh)" "$OUT"
eq "#1620 and said once while the kinds and counts stay the same" 1 "$(printf '%s\n' "$OUT" | grep -c 'Waiting for')"

# =================================================================================================
# 5. The merge helper's own turn folders: a live ticket is a run whatever its command line says
#    (L1011); a dead one is not.
# =================================================================================================
fresh ticket
mkdir -p "$LOAD_WINDOW_MERGE_TURNS/acme/widget"
printf 'pr 9\npid %s\nstart %s\njoined 1\n' "$$" "$(ps -o lstart= -p $$ | sed -e 's/^ *//' -e 's/ *$//')" > "$LOAD_WINDOW_MERGE_TURNS/acme/widget/1"
printf '%s\n' "rm -f \"$LOAD_WINDOW_MERGE_TURNS/acme/widget/1\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1618 a live merge turn ticket is waited for" "Waiting for a merge-when-ready.sh run holding a place to merge acme/widget#9" "$OUT"
eq "#1618 and the window ran once it was gone" 0 "$RC"
fresh deadticket
mkdir -p "$LOAD_WINDOW_MERGE_TURNS/acme/widget"
printf 'pr 9\npid 99999999\nstart x\njoined 1\n' > "$LOAD_WINDOW_MERGE_TURNS/acme/widget/1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
lacks "#1618 a dead merge ticket is not waited for" "Waiting for" "$OUT"

# =================================================================================================
# 6. Still busy at the wait's ceiling: refused, nothing started, nothing recorded.
# =================================================================================================
fresh refuse
printf '%s\n' "4242 1 00:05 bash /x/merge-when-ready.sh 7" > "$case_dir/ps"
LOAD_WINDOW_WAIT_SECONDS=30 run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
eq "#1618 refused at the wait's ceiling with exit 75" 75 "$RC"
says "#1618 naming what it was still waiting for" "Refused: after 30s this is still waiting for a merge-when-ready.sh run" "$OUT"
eq "#1618 the command never ran" "" "$(cat "$case_dir/r.pid" 2>/dev/null)"
eq "#1618 and no window was recorded" "" "$(record)"
eq "#1618 and the turn was given up" "" "$(ls "$LOAD_WINDOW_DIR/queue/turn" 2>/dev/null | grep -E '^[0-9]+$')"

# =================================================================================================
# 7. The ceiling: a command still running at the deadline is cut off, with everything it started.
# =================================================================================================
fresh ceiling
run --seconds 3 --workers 1 -- bash "$W/forever.sh" "$case_dir/f"
eq "#1618 a command running past the ceiling ends the window with 124" 124 "$RC"
says "#1618 and says it was cut off" "cut off at its 3s ceiling, the command still running" "$OUT"
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"
if [ -n "$fp" ] && gone "$fp"; then ok; else bad "#1618 the command cut off at the ceiling is gone the moment the helper returns (pid '$fp')"; fi
wg="$(cat "$case_dir/f.wgroup" 2>/dev/null)"
if [ -n "$wg" ] && group_empty "$wg"; then ok; else bad "#1618 and so are its workers (group '$wg')"; fi
says "#1618 the record's end says so" "cut off at its 3s ceiling" "$(record)"

# 7b. A command the shell may not signal-test is still held to the ceiling (claude-config#4163).
# kill -0 exits 1 for a process the shell may not signal, under a sandbox that refuses signals, as
# for one that has gone, and the window read the refusal as the command finishing. The stand in
# refuses kill -0 of the command's own process while it lives, in bash's words, and passes the rest
# to the real kill, so a command that has finished still reads as finished.
LW_REFUSING_KILL='kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && builtin kill -0 "$2" 2>/dev/null; then case "$(ps -ww -o command= -p "$2" 2>/dev/null)" in *load-window-command*) echo "bash: kill: ($2) - Operation not permitted" >&2; return 1 ;; esac; fi; builtin kill "$@"; }'
run_refused(){ OUT="$(eval "$LW_REFUSING_KILL"; export -f kill; bash "$TOOL" "$@" 2>&1)"; RC=$?; }
fresh refusedceiling
run_refused --seconds 3 --workers 1 -- bash "$W/forever.sh" "$case_dir/f"
eq "#4163 a command whose kill -0 is refused is still cut off at the ceiling with 124" 124 "$RC"
says "#4163 and says it was cut off rather than finished" "cut off at its 3s ceiling, the command still running" "$OUT"
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"
if [ -n "$fp" ] && gone "$fp"; then ok; else bad "#4163 and the command is gone when the helper returns (pid '$fp')"; fi
fresh refusedfinish
run_refused --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r" 3
eq "#4163 control: a command that has finished still ends the window with its own exit" 3 "$RC"
says "#4163 control: and it ran" "the command ran" "$OUT"

# =================================================================================================
# 8. A merge or full suite starting DURING the window: the window yields. One its own command starts
#    is not counted: the table is written with the helper as that process's ancestor.
# =================================================================================================
fresh yield
cat > "$case_dir/hook.2" <<SH
printf '%s\n' "\$HELPER_PID 1 00:01 bash tools/load-window.sh" "50001 \$HELPER_PID 00:01 bash /x/run-all-tests.sh" > "$case_dir/ps"
SH
cat > "$case_dir/hook.4" <<SH
printf '%s\n' "50002 1 00:01 bash /Users/x/.claude/hooks/lib/merge-when-ready.sh 12 --squash" >> "$case_dir/ps"
SH
run --seconds 60 --workers 1 -- bash "$W/forever.sh" "$case_dir/f"
eq "#1618 a merge starting during the window makes it yield with 75" 75 "$RC"
says "#1618 and says why" "Stopping early: a merge-when-ready.sh run (bash /Users/x/.claude/hooks/lib/merge-when-ready.sh 12 --squash) started" "$OUT"
lacks "#1618 a full suite its own command started did not end it" "a full suite run" "$OUT"
says "#1618 the end recorded is the yield, on the injected clock" "yielded after 4s to a merge-when-ready.sh run" "$(record)"
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"
if [ -n "$fp" ] && gone "$fp"; then ok; else bad "#1618 the yielded window's command is gone (pid '$fp')"; fi

# The yielding line is printed only once the workers and the command are stopped and reaped (#2015):
# they are this run's own children, and on bash 3.2 one that exits while the run is writing into a
# pipe cuts the line short (L1035). A stand in pgrep marks, in the same output, each look the run
# takes at whether a group it is stopping is empty, which only the stopping does.
fresh yieldorder
cat > "$case_dir/hook.2" <<SH
printf '%s\n' "\$HELPER_PID 1 00:01 bash tools/load-window.sh" > "$case_dir/ps"
SH
cat > "$case_dir/hook.4" <<SH
printf '%s\n' "50002 1 00:01 bash /Users/x/.claude/hooks/lib/merge-when-ready.sh 12 --squash" >> "$case_dir/ps"
SH
mkdir -p "$case_dir/bin"
REAL_PGREP="$(command -v pgrep)"
cat > "$case_dir/bin/pgrep" <<SH
#!/bin/sh
[ "\$1" != -g ] || echo "pgrep-mark: looked at group \$2" >> "$case_dir/out"
exec "$REAL_PGREP" "\$@"
SH
chmod +x "$case_dir/bin/pgrep"
: > "$case_dir/out"
PATH="$case_dir/bin:$PATH" bash "$TOOL" --seconds 60 --workers 1 -- bash "$W/forever.sh" "$case_dir/f" >> "$case_dir/out" 2>&1; RC=$?
first_mark="$(awk '/pgrep-mark: / { print NR; exit }' "$case_dir/out")"
first_early="$(awk '/Stopping early: / { print NR; exit }' "$case_dir/out")"
eq "#2015 the window still yields with 75" 75 "$RC"
if [ -n "$first_mark" ] && [ -n "$first_early" ] && [ "$first_early" -gt "$first_mark" ]; then ok; else
  bad "#2015 the yielding line comes after the workers and the command are stopped (first stop look at line '${first_mark:-none}', yielding line at '${first_early:-none}'): $(head -c 1500 "$case_dir/out")"
fi
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"
if [ -n "$fp" ] && gone "$fp"; then ok; else bad "#2015 the yielded window's command is gone (pid '$fp')"; fi

# =================================================================================================
# 9. One window at a time: another window's live ticket is waited for; a dead holder is passed over
#    at once (L409); a live holder past the bound is passed over by the one waiting (L523).
# =================================================================================================
fresh turnlive
sleep 600 & holder=$!; BG="$holder"
hstart="$(ps -o lstart= -p "$holder" | sed -e 's/^ *//' -e 's/ *$//')"
mkdir -p "$LOAD_WINDOW_DIR/queue/turn"
printf 'pr %s\npid %s\nstart %s\njoined %s\n' "$holder" "$holder" "$hstart" "$T0" > "$LOAD_WINDOW_DIR/queue/turn/1"
printf '%s\n' "rm -f \"$LOAD_WINDOW_DIR/queue/turn/1\" \"$LOAD_WINDOW_DIR/queue/turn/1.head\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1618 another window holding the turn is waited for" "Waiting for another load window, run by pid $holder (1 ahead of this one)" "$OUT"
eq "#1618 and this one runs once it has left" 0 "$RC"
fresh turnstuck
mkdir -p "$LOAD_WINDOW_DIR/queue/turn"
printf 'pr %s\npid %s\nstart %s\njoined %s\n' "$holder" "$holder" "$hstart" "$T0" > "$LOAD_WINDOW_DIR/queue/turn/1"
LOAD_WINDOW_HOLD_SECONDS=20 run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1618 a live holder past the bound is passed over" "the window run by pid $holder ran out after 20s, past the 20s any one window may hold it" "$OUT"
eq "#1618 and the window runs" 0 "$RC"
kill -9 "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; BG=""
fresh turndead
mkdir -p "$LOAD_WINDOW_DIR/queue/turn"
printf 'pr 99999999\npid 99999999\nstart x\njoined %s\n' "$T0" > "$LOAD_WINDOW_DIR/queue/turn/1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1618 a dead holder is passed over at once" "the window run by pid 99999999 was passed over: its run (pid 99999999) is no longer running" "$OUT"
lacks "#1618 without waiting for it" "Waiting for" "$OUT"

# =================================================================================================
# 10. Every way out stops everything: TERM to the helper mid window, and a SIGKILL that leaves it no
#     chance at all, which the groups' own watchdogs answer.
# =================================================================================================
fresh term
LOAD_WINDOW_SLEEP=sleep LOAD_WINDOW_NOW="" bash "$TOOL" --seconds 120 --workers 1 -- bash "$W/forever.sh" "$case_dir/f" > "$case_dir/out" 2>&1 &
hp=$!; BG="$hp"
if hang_wait '[ -s "$case_dir/f.pid" ] && [ -s "$case_dir/f.wgroup" ]'; then ok; else bad "#1618 the TERM case's command started"; fi
kill -TERM "$hp"; wait "$hp"; rc=$?; BG=""
eq "#1618 TERM ends the window with 143" 143 "$rc"
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"; wg="$(cat "$case_dir/f.wgroup" 2>/dev/null)"
if [ -n "$fp" ] && gone "$fp"; then ok; else bad "#1618 after TERM the command is gone (pid '$fp')"; fi
if [ -n "$wg" ] && group_empty "$wg"; then ok; else bad "#1618 after TERM the workers are gone (group '$wg')"; fi
says "#1618 and the end recorded says how" "stopped by signal TERM" "$(record)"
eq "#1618 and the turn was given up" "" "$(ls "$LOAD_WINDOW_DIR/queue/turn" 2>/dev/null | grep -E '^[0-9]+$')"

fresh sigkill
LOAD_WINDOW_SLEEP=sleep LOAD_WINDOW_NOW="" bash "$TOOL" --seconds 1 --workers 1 -- bash "$W/forever.sh" "$case_dir/f" > "$case_dir/out" 2>&1 &
hp=$!; BG="$hp"
if hang_wait '[ -s "$case_dir/f.pid" ] && [ -s "$case_dir/f.wgroup" ]'; then ok; else bad "#1618 the SIGKILL case's command started"; fi
kill -9 "$hp"; wait "$hp" 2>/dev/null; BG=""
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"; wg="$(cat "$case_dir/f.wgroup" 2>/dev/null)"
if [ -n "$fp" ] && hang_wait 'gone "$fp"'; then ok; else bad "#1618 a helper killed outright still leaves no command behind: its group's watchdog ends it (pid '$fp')"; fi
if [ -n "$wg" ] && hang_wait 'group_empty "$wg"'; then ok; else bad "#1618 nor any worker (group '$wg')"; fi

# =================================================================================================
# 11. The sentence the merge helper and the suite pile notice append (lib/load-window.sh).
# =================================================================================================
fresh note
note(){ ( . "$LIB" && load_window_note "$1" ); }
eq "#1618 no record: no sentence" "" "$(note $T0)"
( . "$LIB" && load_window_begin "a" "$T0" $((T0 + 180)) 4242 24 6 "repro of #1620, many words" )
n="$(note $((T0 + 60)))"
says "#1618 a running window is named with its ET times" "A deliberate load window is running on this Mac (tools/load-window.sh, pid 4242, 24 busy and 6 process launching workers, \"repro of #1620, many words\"), from 20:00:00 ET until 20:03:00 ET at the latest" "$n"
( . "$LIB" && load_window_finish "a" $((T0 + 120)) "the command finished (exit 0)" )
n="$(note $((T0 + 300)))"
says "#1618 an ended one is named with its end" "A deliberate load window ran on this Mac from 20:00:00 ET to 20:02:00 ET" "$n"
says "#1618 and how long ago" "ended 3m 00s ago" "$n"
eq "#1618 past the recent span it is not named" "" "$(note $((T0 + 120 + 901)))"
( . "$LIB" && load_window_begin "b" $((T0 + 1000)) $((T0 + 1100)) 4343 1 0 "no end" )
n="$(note $((T0 + 1200)))"
says "#1618 a window whose run recorded no end is taken to have ended at its deadline" "from 20:16:40 ET until 20:18:20 ET (tools/load-window.sh, pid 4343" "$n"
says "#1618 and says why that time" "its run recorded no end" "$n"

# =================================================================================================
# 12. The real process table (positive control): --status, which changes nothing, names a real
#     process running a script called merge-when-ready.sh by its pid.
# =================================================================================================
fresh real
unset SYNC_PS_FIXTURE
# Started from a subshell that exits at once, so its parent is no longer this suite: a run under a
# suite is a fixture and is rightly not counted (#1620), and a real merge is not started by one.
mkdir -p "$W/real"; printf 'echo $$ > "%s"\nsleep 600\n' "$W/real/pid" > "$W/real/merge-when-ready.sh"
( bash "$W/real/merge-when-ready.sh" >/dev/null 2>&1 & )
hang_wait '[ -s "$W/real/pid" ]' || true
dummy="$(cat "$W/real/pid" 2>/dev/null)"; BG="$dummy"
run --status
says "#1618 --status reads the real process table" "a merge-when-ready.sh run (bash $W/real/merge-when-ready.sh)" "$OUT"
child="$(pgrep -P "$dummy")"; kill -9 "$dummy" 2>/dev/null; [ -z "$child" ] || kill -9 $child 2>/dev/null; BG=""

# =================================================================================================
# 13. A merge helper only waiting on GitHub is not waited for (claude-config#1676). On 2026-10-24 a
#     window got a turn once in 42 tries between 3:13 and 7:50 AM ET, because another session's
#     helper, mostly sitting in a CI wait that puts no load on this Mac, was nearly always running.
#     The helper now publishes its phase (lib/merge-phase.sh), and a window waits only for one doing
#     local work, one whose phase cannot be believed, or one that publishes none. The helper here is
#     this suite's own shell, a live pid with a real start time, so its record can be believed.
# =================================================================================================
SELF_START="$(ps -o lstart= -p $$ | sed -e 's/^ *//' -e 's/ *$//')"
helper_ps(){ printf '%s\n' "$$ 1 00:30 bash /Users/x/.claude/hooks/lib/merge-when-ready.sh 7 --squash" > "$case_dir/ps"; }
# phase <phase> <what> <until>: the record the helper publishes, written through the library itself.
phase(){ ( . "$DIR/../payload/hooks/lib/merge-turn.sh" && . "$DIR/../payload/hooks/lib/merge-phase.sh" && TURN_PID=$$ TURN_PID_START="$SELF_START" MWR_PHASE_DIR="$LOAD_WINDOW_MERGE_PHASES" mp_set "$1" "$2" "$T0" "$3" ); }
fresh phasewait
helper_ps; phase waiting "Head 1111111: waiting, checks still running (1 of 3)." $((T0 + 600))
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
eq "#1676 a merge helper only waiting on GitHub does not hold a window back" 0 "$RC"
lacks "#1676 so the window does not wait for it" "Waiting for" "$OUT"
says "#1676 and the command ran in the window" "the command ran" "$OUT"
# Control, the other way (L497): the same helper doing local work is waited for, as before.
fresh phaselocal
helper_ps; phase local "asking block-red-merge.sh about the merge of #7" ""
printf '%s\n' ": > \"$case_dir/ps\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1676 control: a merge helper doing local work is waited for" "Waiting for a merge-when-ready.sh run" "$OUT"
eq "#1676 control: and the window runs once it has gone" 0 "$RC"
# A record that cannot be believed is busy: expired, or none at all (a helper from before #1676).
fresh phasestale
helper_ps; phase waiting "waiting for its turn" $((T0 - 1))
printf '%s\n' ": > \"$case_dir/ps\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1676 a waiting record past the time it names is waited for" "Waiting for a merge-when-ready.sh run" "$OUT"
fresh phasenone
helper_ps
printf '%s\n' ": > \"$case_dir/ps\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1676 a helper that publishes no phase is waited for, as before" "Waiting for a merge-when-ready.sh run" "$OUT"
# A helper seen only by its live turn ticket is judged by its phase the same way.
fresh phaseticket
mkdir -p "$LOAD_WINDOW_MERGE_TURNS/acme/widget"
printf 'pr 9\npid %s\nstart %s\njoined 1\n' "$$" "$SELF_START" > "$LOAD_WINDOW_MERGE_TURNS/acme/widget/1"
phase waiting "waiting for its turn to merge in acme/widget" $((T0 + 600))
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
lacks "#1676 a ticket holder only waiting on GitHub is not waited for" "Waiting for" "$OUT"
eq "#1676 and the window ran" 0 "$RC"
# During the window: a helper that turns to local work makes it yield, as one starting would.
fresh phaseflip
helper_ps; phase waiting "Head 1111111: waiting, checks still running (1 of 3)." $((T0 + 600))
cat > "$case_dir/hook.3" <<SH
( . "$DIR/../payload/hooks/lib/merge-turn.sh" && . "$DIR/../payload/hooks/lib/merge-phase.sh" && TURN_PID=$$ TURN_PID_START="$SELF_START" MWR_PHASE_DIR="$LOAD_WINDOW_MERGE_PHASES" mp_set local "asking the merge gates" "$T0" "" )
SH
run --seconds 60 --workers 1 -- bash "$W/forever.sh" "$case_dir/f"
eq "#1676 a helper turning to local work during the window makes it yield" 75 "$RC"
says "#1676 and says so" "Stopping early: a merge-when-ready.sh run" "$OUT"
fp="$(cat "$case_dir/f.pid" 2>/dev/null)"
if [ -n "$fp" ] && gone "$fp"; then ok; else bad "#1676 the yielded window's command is gone (pid '$fp')"; fi
# --status names a helper it does not count, and why, so the two are told apart.
fresh phasestatus
helper_ps; phase waiting "waiting for its turn to merge in acme/widget" $((T0 + 600))
run --status
says "#1676 --status names a helper only waiting on GitHub, as not counted" "pid $$, only waiting on GitHub (waiting for its turn to merge in acme/widget) since 20:00:00 ET, which a window does not wait for" "$OUT"
says "#1676 and says nothing it waits for is running" "Running now: no merge-when-ready.sh run, no lessons review and no full suite run" "$OUT"

# =================================================================================================
# 14. A lessons review is waited for on its own record (claude-config#1730). A review merge-when-ready.sh
#     starts keeps running after the helper exits (a helper that stops on a red check), and the window
#     saw it only through the helper. The review now publishes a "review" record for its own pid
#     (lib/merge-phase.sh), believed only for a pid running now with the start time recorded and only
#     until its deadline, so a review that crashed is never waited for. The review here is this
#     suite's own shell, a live pid, as for the helpers above; no helper is running at all.
# =================================================================================================
review(){ ( . "$DIR/../payload/hooks/lib/merge-turn.sh" && . "$DIR/../payload/hooks/lib/merge-phase.sh" && TURN_PID="$1" TURN_PID_START="$2" MWR_PHASE_DIR="$LOAD_WINDOW_MERGE_PHASES" mp_set review "the lessons review of acme/widget feat/x at 1111111" "$T0" "$3" ); }
fresh reviewbusy
review $$ "$SELF_START" $((T0 + 600))
printf '%s\n' "rm -f \"$LOAD_WINDOW_MERGE_PHASES/$$\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1730 a lessons review that outlived its helper is waited for" "Waiting for a lessons review (the lessons review of acme/widget feat/x at 1111111)" "$OUT"
eq "#1730 and the window runs once it has finished" 0 "$RC"
says "#1730 and then the command ran" "the command ran" "$OUT"
# Two reviews at once, as a branch read in groups runs them: both are waited for. The list once
# reached awk through -v, where a newline is refused by macOS awk, so two reviews read as none.
fresh reviewtwo
PID1_START="$(ps -o lstart= -p 1 | sed -e 's/^ *//' -e 's/ *$//')"
review $$ "$SELF_START" $((T0 + 600))
review 1 "$PID1_START" $((T0 + 600))
printf '%s\n' "rm -f \"$LOAD_WINDOW_MERGE_PHASES/$$\" \"$LOAD_WINDOW_MERGE_PHASES/1\"" > "$case_dir/hook.1"
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
says "#1730 two lessons reviews running at once are both waited for" "Waiting for 2 lessons reviews, among them a lessons review" "$OUT"
eq "#1730 and the window runs once both have finished" 0 "$RC"
# Controls (L497): a review that crashed, and one past its own deadline, are not waited for.
fresh reviewdead
review 99999999 "Thu Jan  1 00:00:00 1970" $((T0 + 600))
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
lacks "#1730 a review whose process has gone is not waited for" "Waiting for" "$OUT"
eq "#1730 and the window ran" 0 "$RC"
fresh reviewstale
review $$ "$SELF_START" $((T0 - 1))
run --seconds 10 --workers 1 -- bash "$W/report.sh" "$case_dir/r"
lacks "#1730 a review past its own deadline is not waited for" "Waiting for" "$OUT"
eq "#1730 and the window ran" 0 "$RC"
# During the window: a review starting makes it yield, as a helper turning to local work does.
fresh reviewflip
cat > "$case_dir/hook.3" <<SH
( . "$DIR/../payload/hooks/lib/merge-turn.sh" && . "$DIR/../payload/hooks/lib/merge-phase.sh" && TURN_PID=$$ TURN_PID_START="$SELF_START" MWR_PHASE_DIR="$LOAD_WINDOW_MERGE_PHASES" mp_set review "the lessons review of acme/widget feat/x at 1111111" "$T0" $((T0 + 600)) )
SH
run --seconds 60 --workers 1 -- bash "$W/forever.sh" "$case_dir/f"
eq "#1730 a review starting during the window makes it yield" 75 "$RC"
says "#1730 and says so" "Stopping early: a lessons review" "$OUT"
# --status names it among what a window waits for.
fresh reviewstatus
review $$ "$SELF_START" $((T0 + 600))
run --status
says "#1730 --status names a running lessons review" "a lessons review (the lessons review of acme/widget feat/x at 1111111)" "$OUT"
# A review the window's own command started is never counted, like anything else it started: the
# command writes a review record for itself, puts its own line and its parent's in the process table,
# and waits for two of the window's looks. Without that line (the control) the window yields to it.
cat > "$W/review-self.sh" <<SH
#!/usr/bin/env bash
me=\$\$; st="\$(ps -o lstart= -p \$me | sed -e 's/^ *//' -e 's/ *\$//')"
if [ "\$2" = own ]; then
  up=\$PPID; top="\$(ps -o ppid= -p \$up | tr -d ' ')"
  printf '%s %s 00:01 bash review-self.sh\n%s %s 00:01 bash -c load-window-command\n' "\$me" "\$up" "\$up" "\$top" >> "\$SYNC_PS_FIXTURE"
fi
( . "$DIR/../payload/hooks/lib/merge-turn.sh" && . "$DIR/../payload/hooks/lib/merge-phase.sh" && TURN_PID=\$me TURN_PID_START="\$st" MWR_PHASE_DIR="\$LOAD_WINDOW_MERGE_PHASES" mp_set review "a review the window's command started" "$T0" $((T0 + 600)) )
n0="\$(cat "\$LW_CLOCK.sleeps" 2>/dev/null || echo 0)"
. "$DIR/../payload/hooks/lib/hang-wait.sh"
hang_wait '[ "\$(cat "\$LW_CLOCK.sleeps" 2>/dev/null || echo 0)" -ge \$((n0 + 2)) ]' 0.05
echo "the command ran"
SH
fresh reviewown
run --seconds 60 --workers 1 -- bash "$W/review-self.sh" "$case_dir/s" own
eq "#1730 a review the window's own command started is not counted" 0 "$RC"
lacks "#1730 so the window does not yield to it" "Stopping early" "$OUT"
fresh reviewnotown
run --seconds 60 --workers 1 -- bash "$W/review-self.sh" "$case_dir/s" other
eq "#1730 control: a review it cannot trace to itself makes it yield" 75 "$RC"
says "#1730 control: naming the review" "Stopping early: a lessons review" "$OUT"

# Each helper is sourced on a line of its own (#2538), so a missing one still stops the tool before any
# window starts, and is named. A copy of the tool beside a copy of the hooks lib with one helper gone.
MISS="$W/miss"
mkdir -p "$MISS/tools" "$MISS/payload/hooks"
cp "$TOOL" "$MISS/tools/load-window.sh"
cp -R "$DIR/../payload/hooks/lib" "$MISS/payload/hooks/lib"
rm -f "$MISS/payload/hooks/lib/merge-phase.sh"
fresh misshelper
OUT="$(bash "$MISS/tools/load-window.sh" --status 2>&1)"; RC=$?
eq "#2538 a helper gone stops the tool" 1 "$RC"
says "#2538 naming the helper that is gone" "merge-phase.sh is missing, so no window was started." "$OUT"
eq "#2538 so no window was recorded" "" "$(record)"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
