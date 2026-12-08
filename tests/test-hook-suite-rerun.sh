#!/usr/bin/env bash
# A pull whose hook suite could not finish leaves it owed, and a later receive runs it again
# (claude-config#3195).
#
# On 2026-11-17 a pull on the work MacBook landed a hook at 19:13 ET and ran the hook suite, which
# was stopped at SYNC_HOOK_TESTS_TIMEOUT (1800s) at a load average of 36 to 86 on 18 cores. The
# pull exited 0 saying nothing that landed had been verified, the hooks were live from 19:13 either
# way, and nothing ran the suite again once the Mac was quiet.
#
# This suite holds:
#   1. A run stopped at its deadline is recorded as owed (when it became owed, how many runs were
#      stopped), nobody is notified for it, the pull still exits 0, and status says it is waiting.
#   2. A later receive on a busy Mac runs nothing, says the load it read, and keeps the record.
#   3. The change watcher never runs it.
#   4. A receive while another run holds the rerun leaves it alone and names that run; a claim
#      left by a run that has died is taken over.
#   5. A rerun stopped again notifies ONCE, and nothing runs it again by itself after that.
#   6. A rerun that passes clears the record; one that fails is recorded and notified like any
#      failed run (the failure path).
#   7. A record owed for longer than a rerun is given ends in one notification even when the load
#      never allowed a rerun, and  claude-sync recheck, the remedy it names, clears it.
#   8. A claim whose holder could not be read, because ps failed, is missing or printed nothing, is
#      not taken: the receive says so and runs nothing, and status says so too. It is taken over
#      only when the reading before the takeover and the one under the break lock both settle that
#      no claude-sync holds it (claude-config#3584). That holds through a pull's own take of the
#      claim, for a process the shell may not signal (#3601).
#   9. A suite being stopped whose state ps cannot read is KILLed after its whole grace, never at
#      the first look and never left to a bare wait until it ends by itself, and the stop says so
#      (claude-config#3601).
#  10. A suite whose kill -0 is refused, as under a sandbox that refuses signals, is still held to
#      its deadline rather than waited on until it ends by itself (claude-config#3601).
#  11. A suite that cannot be read and survives KILL is given up on at the reap's bound, never
#      waited on until it ends by itself (claude-config#3601).
#  12. A suite this run's shell has already collected is ended, whatever kill -0 says of its old
#      number, and is never signalled by that number (claude-config#3601).
#  13. A record owed past the bound while its claim stays unread is given up on as an aged one is:
#      recorded, one notification however many receives reach it at once, the claim left as it
#      was; a record the holder settled meanwhile is not given up on (claude-config#3601).
#  14. The lock every write of the record takes is never stuck in silence. One naming a process
#      that has gone, or a running process that is no claude-sync, is taken over. One a running
#      claude-sync holds, or whose holder could not be read, is left with it: no give up is
#      notified until it is recorded, the receive and status name the lock and the step that frees
#      it, and that is notified once (claude-config#3601).
#
# Everything runs as a fixture home: CLAUDE_HOME and SYNC_REPO are throwaways in WORK, so
# claude-sync touches nothing that belongs to the Mac (README "A fixture home touches nothing that
# belongs to the Mac"). A stand in runner is told what to do by a file outside the payload, so
# changing what it does lands no hook. The deadline is judged on a clock that moves 1000 seconds a
# read, so a runner that never ends is stopped on the second look rather than after a real wait,
# and the load is SET through lib/load-average.sh's own seams rather than read off this Mac (L290,
# L524).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
# The lock library claude-sync loads, for the one case that runs the record lock's takeover alone:
# the takeover asks the library whether a lock is an empty file. It only defines functions.
# shellcheck source=../payload/hooks/lib/pid-lock.sh
. "$HERE/../payload/hooks/lib/pid-lock.sh"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# The one ceiling a wait on a condition gives up at (claude-config#1620).
. "$HERE/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,20p' | sed 's/^/    /'
  fi
  return 0
}
# Every pattern on ONE line of the output, so two halves of different sentences cannot pass it.
line_has(){   # $1 = output  $2.. = fixed strings
  local cur="$1" p
  [ -n "$cur" ] || return 1
  shift
  for p in "$@"; do cur="$(printf '%s\n' "$cur" | grep -F -- "$p")" || return 1; done
  [ -n "$cur" ]
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/hook-suite-rerun.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
STANDIN_PID=""; OTHER_PID=""
trap '[ -n "$STANDIN_PID" ] && kill "$STANDIN_PID" 2>/dev/null; [ -n "$OTHER_PID" ] && kill "$OTHER_PID" 2>/dev/null; rm -rf "$WORK"' EXIT

export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
# The environment claude-sync itself runs this suite in: its send gate starts every suite it picks
# with both switches set, and this suite is picked whenever lib/suite-deadline.sh or
# lib/load-average.sh is sent. SYNC_NO_HOOK_TESTS=1 makes a pull skip its hook suite, which is every
# case here, so each claude-sync call below clears the two for itself, as test-claude-sync.sh's
# send gate cases do. Set here on every run, so a call that forgets fails on a person's run too and
# not only under the gate (claude-config#3195, the follow up to pull request #3199).
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1

RRH="$WORK/home"; mkdir -p "$RRH/hooks"; echo '{"hooks":{}}' > "$RRH/settings.json"
RRR="$WORK/repo"; mkdir -p "$RRR/payload/hooks"
RRT="$WORK/t"; mkdir -p "$RRT"
cat > "$RRR/payload/hooks/run-all-tests.sh" <<RRRUN
#!/usr/bin/env bash
echo run >> "$RRT/runs"
echo "\$\$" > "$RRT/suite.pid"
echo "\${HOOK_TESTS_SLOT_WAIT:-none}" > "$RRT/slot-wait"
case "\$(cat "$RRT/mode" 2>/dev/null)" in
  hang) while :; do sleep 3600 & wait "\$!" || true; done ;;
  # A suite that does not end on TERM, bounded by its own count so a run that never KILLs it
  # still ends, and saying so in a file only a suite that was never KILLed writes (#3601).
  stubborn) trap '' TERM; n=0; while [ "\$n" -lt 150 ]; do sleep 0.1; n=\$(( n + 1 )); done; echo outlived >> "$RRT/outlived" ;;
  # A suite that passes once a file appears, bounded by its own count.
  held) n=0; while [ ! -e "$RRT/go" ] && [ "\$n" -lt 300 ]; do sleep 0.1; n=\$(( n + 1 )); done; echo "ALL 1 SUITES PASSED"; exit 0 ;;
  fail) echo "1 suite failed"; exit 1 ;;
  *) echo "ALL 1 SUITES PASSED"; exit 0 ;;
esac
RRRUN
chmod +x "$RRR/payload/hooks/run-all-tests.sh"
# The clock: each read answers the time and moves it on a step this suite sets (not measured),
# written beside and renamed over, so a reader sees the whole number or the old one
# (claude-config#2765).
cat > "$RRT/clock" <<RRCLK
#!/usr/bin/env bash
n="\$(cat "$RRT/now" 2>/dev/null || echo 5000000)"
printf '%s\n' "\$(( n + 1000 ))" > "$RRT/now.\$\$" && mv -f "$RRT/now.\$\$" "$RRT/now"
printf '%s\n' "\$n"
RRCLK
# The notifier: one line per notification, its message.
cat > "$RRT/notifier" <<RRNOT
#!/usr/bin/env bash
while [ "\$#" -gt 0 ]; do
  if [ "\$1" = -message ]; then printf '%s\n' "\$2" >> "$RRT/told"; shift; fi
  shift
done
RRNOT
chmod +x "$RRT/clock" "$RRT/notifier"
rr_runs(){ if [ -f "$RRT/runs" ]; then wc -l < "$RRT/runs" | tr -d ' '; else echo 0; fi; }
rr_told(){ if [ -f "$RRT/told" ]; then wc -l < "$RRT/told" | tr -d ' '; else echo 0; fi; }
rr_field(){ head -1 "$RRR/.hook-tests" 2>/dev/null | tr '\t' '\n' | sed -n "s/^$1=//p"; }
rr_arrive(){ printf '# marker %s\n' "$1" > "$RRR/payload/hooks/rr-marker.sh"; }
# A pull as the receive timer or a person runs one, with the load set per call.
rr_pull(){ # rr_pull <load> [env assignments...] -> the pull's output; its exit code in $RRT/rc
  local load="$1" rc=0; shift
  env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS \
    CLAUDE_HOME="$RRH" SYNC_REPO="$RRR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=0 SYNC_NOTIFIER="$RRT/notifier" \
    SYNC_POLL_INTERVAL=0.05 SYNC_HOOK_TESTS_TIMEOUT=1800 SYNC_SUITE_STOP_GRACE=1 \
    SYNC_TEST_SUITE_CLOCK="$RRT/clock" LOAD_AVERAGE_CMD="echo $load" LOAD_AVERAGE_CORES=12 \
    "$@" bash "$SCRIPT" pull 2>&1 || rc=$?
  echo "$rc" > "$RRT/rc"
}
rr_status(){ env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS CLAUDE_HOME="$RRH" SYNC_REPO="$RRR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 "$@" bash "$SCRIPT" status 2>&1; }
# A record as a stopped run writes one, owed since the time given.
rr_forge(){ # rr_forge <owed since> [stopped]
  printf 'outcome=incomplete\tat=%s\texit=0\tran=?\tnotrun=?\tseconds=1800\tnotrun_names=?\towed_since=%s\tstopped=%s\n' \
    "$(date +%s)" "$1" "${2:-1}" > "$RRR/.hook-tests"
}

# ---- 1. the first run is stopped at its deadline: owed, recorded, and nobody is notified yet ----
echo hang > "$RRT/mode"; rr_arrive one
out1="$(rr_pull 50)"
check "(fixture) the first pull landed a hook and ran the stand in runner once" "[ \"\$(rr_runs)\" = 1 ]" "$out1"
check "a pull whose suite was stopped at its deadline says nothing that landed is verified" \
  "line_has \"\$out1\" 'could NOT be completed here' 'still running after 1800s'" "$out1"
check "and says it is owed a second run once the load allows" \
  "line_has \"\$out1\" 'could NOT be completed here' 'runs it again' 'load average'" "$out1"
check "the record says incomplete, owed since that run, with one stopped run" \
  "grep -q '^outcome=incomplete' '$RRR/.hook-tests' && [ -n \"\$(rr_field owed_since)\" ] && [ \"\$(rr_field stopped)\" = 1 ]" \
  "$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "nobody is notified for the first stopped run, which a later run may clear by itself" \
  "[ \"\$(rr_told)\" = 0 ]" "$(cat "$RRT/told" 2>/dev/null)"
check "an unverified pull still exits 0" "[ \"\$(cat '$RRT/rc')\" = 0 ]"
st1="$(rr_status)"
check "status says an unverified pull is waiting to be run again" \
  "line_has \"\$st1\" 'hook suite: could NOT be completed' 'owed a second run' 'load average'" "$st1"
# claude-config#3396: the per prompt session notice reads `claude-sync stuck`, and until this a pull
# whose suite was stopped at its limit was said only in the pull's own output and in status.
rr_stuck(){ env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS CLAUDE_HOME="$RRH" SYNC_REPO="$RRR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" stuck 2>&1; }
sk1="$(rr_stuck)"
check "#3396 stuck reports what landed as unverified, so the session notice can say it" \
  "printf '%s\n' \"\$sk1\" | awk -F '\t' '\$1 == \"unverified\" { f = 1 } END { exit !f }'" "$sk1"
check "#3396 keyed on when it became owed, so the notice says it once for the whole stretch" \
  "printf '%s\n' \"\$sk1\" | awk -F '\t' -v o=\"\$(rr_field owed_since)\" '\$1 == \"unverified\" && \$3 == o { f = 1 } END { exit !f }'" "$sk1"
check "#3396 and its sentence says plainly that what landed here is unverified, and why" \
  "line_has \"\$sk1\" 'UNVERIFIED' 'stopped at its 1800 second limit'" "$sk1"
check "#3396 status says it once, on its hook suite line, not a second time from the stuck records" \
  "[ \"\$(printf '%s\n' \"\$st1\" | grep -c 'UNVERIFIED')\" = 0 ] && line_has \"\$st1\" 'Nothing that landed has been verified'" "$st1"

# ---- 2. a busy Mac: the next receive runs nothing, says why, and keeps the record ----
out2="$(rr_pull 50)"
check "a receive with the load above the core count does not run the suite again" "[ \"\$(rr_runs)\" = 1 ]" "$out2"
check "and says it was not run again, with the load it read" \
  "line_has \"\$out2\" 'was not run again yet' 'load average 50 on 12 cores'" "$out2"
check "and the record is still owed, with when it last tried" \
  "grep -q '^outcome=incomplete' '$RRR/.hook-tests' && [ -n \"\$(rr_field deferred_at)\" ] && [ \"\$(rr_field stopped)\" = 1 ]" \
  "$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "and nobody is notified for a deferral" "[ \"\$(rr_told)\" = 0 ]"
st2="$(rr_status)"
check "status names the load the last try found" "line_has \"\$st2\" 'owed a second run' 'load average 50 on 12 cores'" "$st2"

# ---- 3. the change watcher never runs it: every tick would sit out a whole suite ----
out3w="$(rr_pull 1 SYNC_IN_WATCH=1)"
check "a receive in the change watcher leaves the owed run for a pull or the timer" \
  "[ \"\$(rr_runs)\" = 1 ] && grep -q '^outcome=incomplete' '$RRR/.hook-tests'" "$out3w"

# ---- 4. a run already acting on the record: a second receive leaves it alone ----
printf 'sleep 60\n' > "$RRT/claude-sync-standin"
# Its output goes nowhere, so the sleep it leaves behind cannot hold this suite's own output open.
bash "$RRT/claude-sync-standin" >/dev/null 2>&1 < /dev/null & STANDIN_PID=$!
printf '%s\n' "$STANDIN_PID" > "$RRR/.hook-tests-rerun"
out3="$(rr_pull 1)"
check "a receive while another run holds the rerun does not run the suite a second time" "[ \"\$(rr_runs)\" = 1 ]" "$out3"
check "and names the run that holds it" "line_has \"\$out3\" 'not run again here' \"another run (pid $STANDIN_PID)\"" "$out3"
check "and leaves that run's claim alone" "[ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = '$STANDIN_PID' ]"
st3="$(rr_status)"
check "status says it is being run again now" "line_has \"\$st3\" 'being run again now' \"pid $STANDIN_PID\"" "$st3"
# The holder goes, so its claim is stale and is taken over below rather than waited on for ever.
kill "$STANDIN_PID" 2>/dev/null; wait "$STANDIN_PID" 2>/dev/null; STANDIN_PID=""

# ---- 5. the quiet moment: run again, stopped again, told ONCE, and not run again by itself ----
out4="$(rr_pull 1)"
check "a receive on a quiet Mac runs the owed suite again, taking over a dead run's claim" "[ \"\$(rr_runs)\" = 2 ]" "$out4"
check "and says the suite left unverified was run again" "line_has \"\$out4\" 'left unverified' 'was run again'" "$out4"
check "a second run that cannot finish either says it will not be run again by itself" \
  "line_has \"\$out4\" 'could NOT be completed here' 'will not be run again by itself' 'claude-sync recheck'" "$out4"
check "and that is the one notification" "[ \"\$(rr_told)\" = 1 ] && grep -q 'claude-sync recheck' '$RRT/told'" \
  "$(cat "$RRT/told" 2>/dev/null)"
check "the record counts two stopped runs and says it gave up" \
  "[ \"\$(rr_field stopped)\" = 2 ] && [ -n \"\$(rr_field gave_up)\" ]" "$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "the claim is released once the run ends" "[ ! -e '$RRR/.hook-tests-rerun' ]"
out5="$(rr_pull 1)"
check "a record that cannot be cleared here is not run again every cycle" "[ \"\$(rr_runs)\" = 2 ]" "$out5"
check "and nobody is notified a second time" "[ \"\$(rr_told)\" = 1 ]"
st5="$(rr_status)"
check "status says it will not be run again by itself, and what to run" \
  "line_has \"\$st5\" 'could NOT be completed' 'will not be run again by itself' 'claude-sync recheck'" "$st5"

# ---- 6. a rerun that passes clears the record, and one that fails is the failed run it is ----
rr_forge "$(date +%s)"; echo pass > "$RRT/mode"
out6="$(rr_pull 1)"
check "a rerun that passes replaces the owed record with a pass" \
  "[ \"\$(rr_runs)\" = 3 ] && grep -q '^outcome=passed' '$RRR/.hook-tests' && [ -z \"\$(rr_field owed_since)\" ]" "$out6"
check "and says so on its closing line" "line_has \"\$out6\" 'was run again' 'hook suite passed here'" "$out6"
sk6="$(rr_stuck)"
check "#3396 once a later run completes, stuck no longer reports anything unverified" \
  "! printf '%s\n' \"\$sk6\" | awk -F '\t' '\$1 == \"unverified\" { f = 1 } END { exit !f }'" "$sk6"
check "and notifies nobody" "[ \"\$(rr_told)\" = 1 ]"
out7="$(rr_pull 1)"
check "(control) once passed, a receive landing no hook runs nothing" "[ \"\$(rr_runs)\" = 3 ]" "$out7"

rr_forge "$(date +%s)"; echo fail > "$RRT/mode"
out8="$(rr_pull 1)"
check "a rerun that fails is recorded as failed and said" \
  "[ \"\$(rr_runs)\" = 4 ] && grep -q '^outcome=failed' '$RRR/.hook-tests' && line_has \"\$out8\" 'hook suite FAILED here' 'exited 1'" "$out8"
rr_last_told="$(tail -1 "$RRT/told" 2>/dev/null)"
check "and notifies once" "[ \"\$(rr_told)\" = 2 ] && [ \"\${rr_last_told#*FAILED}\" != \"\$rr_last_told\" ]" "$(cat "$RRT/told" 2>/dev/null)"
out9="$(rr_pull 1)"
check "a failed record is not run again by itself, and not notified again" \
  "[ \"\$(rr_runs)\" = 4 ] && [ \"\$(rr_told)\" = 2 ]" "$out9"

# ---- 7. owed for longer than a rerun is given, the load never allowing: told once, then left ----
rr_forge 1000; echo pass > "$RRT/mode"
out10="$(rr_pull 50)"
check "a record owed past the bound runs nothing and says it will not be run again by itself" \
  "[ \"\$(rr_runs)\" = 4 ] && line_has \"\$out10\" 'unverified since' 'will not be run again by itself' 'claude-sync recheck'" "$out10"
check "and that is one notification" "[ \"\$(rr_told)\" = 3 ] && [ -n \"\$(rr_field gave_up)\" ]" "$(cat "$RRT/told" 2>/dev/null)"
out11="$(rr_pull 1)"
check "and no later receive runs it or notifies again" "[ \"\$(rr_runs)\" = 4 ] && [ \"\$(rr_told)\" = 3 ]" "$out11"
outr="$(env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS CLAUDE_HOME="$RRH" SYNC_REPO="$RRR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" recheck 2>&1)"
check "claude-sync recheck, the remedy it names, runs the suite and clears the record" \
  "[ \"\$(rr_runs)\" = 5 ] && grep -q '^outcome=passed' '$RRR/.hook-tests'" "$outr"

# ---- a hook landing after a give up starts a chain of its own, owed again and not notified ----
printf 'outcome=incomplete\tat=%s\texit=0\tran=?\tnotrun=?\tseconds=1800\tnotrun_names=?\towed_since=1000\tstopped=2\tgave_up=%s\tgave_up_why=twice\n' \
  "$(date +%s)" "$(date +%s)" > "$RRR/.hook-tests"
echo hang > "$RRT/mode"; rr_arrive two
out12="$(rr_pull 50)"
check "a hook landing after a give up is checked, and its stopped run starts a new chain" \
  "[ \"\$(rr_runs)\" = 6 ] && [ \"\$(rr_field stopped)\" = 1 ] && [ -z \"\$(rr_field gave_up)\" ] && [ \"\$(rr_field owed_since)\" != 1000 ]" \
  "$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "and it is owed a rerun again, with nobody notified" \
  "line_has \"\$out12\" 'could NOT be completed here' 'runs it again' && [ \"\$(rr_told)\" = 3 ]" "$out12"

# ---- #3396: a suite that never got the full suite slot is unverified too, in its own words ----
printf 'outcome=slotwait\tat=%s\texit=0\tran=?\tnotrun=?\tseconds=900\tnotrun_names=?\towed_since=%s\tstopped=0\n' \
  "$(date +%s)" "$(( $(date +%s) - 120 ))" > "$RRR/.hook-tests"
sk13="$(rr_stuck)"
check "#3396 a run that waited out its bound for the suite slot is reported as unverified, saying it never ran" \
  "line_has \"\$sk13\" 'UNVERIFIED' 'never started' && ! line_has \"\$sk13\" 'stopped at its'" "$sk13"
printf 'outcome=passed\tat=%s\texit=0\tran=3\tnotrun=0\tseconds=40\tnotrun_names=\n' "$(date +%s)" > "$RRR/.hook-tests"

# ---- 8. a ps that cannot run is not a claim nobody holds (claude-config#3584) ----
# What holds the claim is read with ps. A ps that cannot run prints nothing, as it does for a pid
# that is something else, so a reading that discarded its failure would take the claim from a run
# that still holds it and run the suite beside that run. The runner passes at once in this part, so
# a claim wrongly taken shows as one more run, and nothing is left running by a stop that itself
# needs ps.
#
# A PATH that reaches everything this one does except ps: each folder holding a ps is stood in for
# by a folder of links to everything else in it.
rr_no_ps_path(){ # rr_no_ps_path <where to build it> -> the PATH
  local d out="" n=0 IFS=:
  for d in $PATH; do
    [ -n "$d" ] || continue
    if [ -e "$d/ps" ]; then
      n=$((n + 1)); mkdir -p "$1/$n"
      ln -s "$d"/* "$1/$n/" 2>/dev/null || true
      rm -f "$1/$n/ps"
      d="$1/$n"
    fi
    out="${out:+$out:}$d"
  done
  printf '%s' "$out"
}
mkdir -p "$RRT/badps"
printf '#!/bin/sh\necho "ps: operation not permitted" >&2\nexit 1\n' > "$RRT/badps/ps"; chmod +x "$RRT/badps/ps"
RR_BADPS="$RRT/badps:$PATH"; RR_NOPS="$(rr_no_ps_path "$RRT/nops")"
bash "$RRT/claude-sync-standin" >/dev/null 2>&1 < /dev/null & STANDIN_PID=$!
# The stand ins' own premise, asserted rather than assumed (L159).
check "(fixture) the stand in ps fails for a process that is running" \
  "! PATH=\"\$RR_BADPS\" ps -o command= -p $STANDIN_PID >/dev/null 2>&1"
check "(fixture) the PATH with ps taken out reaches no ps, and still reaches bash" \
  "! PATH=\"\$RR_NOPS\" command -v ps >/dev/null 2>&1 && PATH=\"\$RR_NOPS\" command -v bash >/dev/null 2>&1" "$RR_NOPS"
rr_forge "$(date +%s)"; echo pass > "$RRT/mode"
printf '%s\n' "$STANDIN_PID" > "$RRR/.hook-tests-rerun"
rr8_runs="$(rr_runs)"
out8a="$(rr_pull 1 PATH="$RR_BADPS")"
check "#3584 a receive whose ps fails does not take the rerun from a run that may still hold it" \
  "[ \"\$(rr_runs)\" = $rr8_runs ]" "$out8a"
check "#3584 and says what holds it could not be read, naming the command that failed and how it ended" \
  "line_has \"\$out8a\" 'not run again here' 'could not be read' \"ps -o command= -p $STANDIN_PID\" 'exited 1'" "$out8a"
check "#3584 and that this is not the same as no run holding it, with a step that settles it" \
  "line_has \"\$out8a\" 'not the same as' 'claude-sync recheck'" "$out8a"
check "#3584 and leaves the claim and the owed record as they were" \
  "[ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = '$STANDIN_PID' ] && grep -q '^outcome=incomplete' '$RRR/.hook-tests'" \
  "$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
st8a="$(rr_status PATH="$RR_BADPS")"
check "#3584 status says the same, and does not promise a run by the next pull" \
  "line_has \"\$st8a\" 'could not be read' \"ps -o command= -p $STANDIN_PID\" && ! line_has \"\$st8a\" 'owed a second run'" "$st8a"
out8b="$(rr_pull 1 PATH="$RR_NOPS")"
check "#3584 with no ps on PATH at all the rerun is not taken either" \
  "[ \"\$(rr_runs)\" = $rr8_runs ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = '$STANDIN_PID' ]" "$out8b"
check "#3584 and the reason is that no ps is on PATH, told from one that failed" \
  "line_has \"\$out8b\" 'not run again here' 'could not be read' 'no ps is on' && ! line_has \"\$out8b\" 'without saying what it is'" "$out8b"
# The controls: what ps settles stays settled, and what is settled without ps does not need it (L248).
out8c="$(rr_pull 1)"
check "#3584 (control) with ps answering, the same claim is one another run holds" \
  "[ \"\$(rr_runs)\" = $rr8_runs ] && line_has \"\$out8c\" 'not run again here' \"another run (pid $STANDIN_PID)\"" "$out8c"
# A process the shell may not signal: kill -0 exits 1 for it exactly as for one that has gone. Pid 1
# is running on every machine and belongs to another account. Read through status, which only
# reads: lib/pid-lock.sh, which takes the claim, tests the pid for itself.
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED a claim naming a process this shell may not signal: this account may signal pid 1, so none could be found"
else
  printf '1\n' > "$RRR/.hook-tests-rerun"
  st8p="$(rr_status PATH="$RR_BADPS")"
  check "#3584 a claim naming a process the shell may not signal is unread, never unheld, when ps cannot say what it is" \
    "line_has \"\$st8p\" 'could not be read' 'kill -0' 'ps -o command= -p 1'" "$st8p"
  st8q="$(rr_status)"
  check "#3584 (control) and is no run's claim once ps says what that process is" \
    "! line_has \"\$st8q\" 'could not be read' && line_has \"\$st8q\" 'owed a second run'" "$st8q"
  # And through a pull, which takes the claim with lib/pid-lock.sh. A kill -0 that is refused does
  # not show its holder has gone, so that lock leaves the claim with it (claude-config#3601).
  rr8p_runs="$(rr_runs)"
  out8p="$(rr_pull 1 PATH="$RR_BADPS")"
  check "#3601 a pull whose ps fails does not take a claim naming a process the shell may not signal" \
    "[ \"\$(rr_runs)\" = $rr8p_runs ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = 1 ]" "$out8p"
  check "#3601 and says what holds it could not be read, never that no run does" \
    "line_has \"\$out8p\" 'not run again here' 'could not be read' 'kill -0'" "$out8p"
  # The control: with ps answering, pid 1 is settled as something else, and the claim is taken over
  # though the shell still may not signal it.
  out8r="$(rr_pull 1)"
  check "#3601 (control) with ps answering, the same claim is taken over and the suite runs again" \
    "[ \"\$(rr_runs)\" = $(( rr8p_runs + 1 )) ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" != 1 ]" "$out8r"
  # The cases below count runs from the one this control added.
  rr_forge "$(date +%s)"; rr8_runs="$(rr_runs)"
fi
# A claim that is there and cannot be read is the same discarded failure one step earlier. Read
# through status for the same reason.
printf '%s\n' "$STANDIN_PID" > "$RRR/.hook-tests-rerun"; chmod 000 "$RRR/.hook-tests-rerun"
if [ -r "$RRR/.hook-tests-rerun" ]; then
  echo "SUITE-PART-UNMEASURED a rerun claim that cannot be read: this account reads a file with no permissions, so one could not be made"
else
  st8s="$(rr_status)"
  check "#3584 a claim that is there and cannot be read is unread, never unheld, and the file is named" \
    "line_has \"\$st8s\" 'could not be read' \"$RRR/.hook-tests-rerun is there and cannot be read\" && ! line_has \"\$st8s\" 'owed a second run'" "$st8s"
fi
chmod 600 "$RRR/.hook-tests-rerun"
kill "$STANDIN_PID" 2>/dev/null; wait "$STANDIN_PID" 2>/dev/null; rr8_dead="$STANDIN_PID"; STANDIN_PID=""
# A running process that ps says is something else is a pid reused since that run ended.
sleep 60 >/dev/null 2>&1 < /dev/null & STANDIN_PID=$!
printf '%s\n' "$STANDIN_PID" > "$RRR/.hook-tests-rerun"
out8d="$(rr_pull 1)"
check "#3584 (control) a claim naming a running process that ps says is something else is taken over, as before" \
  "[ \"\$(rr_runs)\" = $(( rr8_runs + 1 )) ] && grep -q '^outcome=passed' '$RRR/.hook-tests'" "$out8d"
kill "$STANDIN_PID" 2>/dev/null; wait "$STANDIN_PID" 2>/dev/null; STANDIN_PID=""
# ps is asked only about a pid that is running, so a claim left by a run that has gone is taken
# over with or without it.
rr_forge "$(date +%s)"; printf '%s\n' "$rr8_dead" > "$RRR/.hook-tests-rerun"
out8e="$(rr_pull 1 PATH="$RR_BADPS")"
check "#3584 (control) a claim left by a run that has gone is still taken over when ps cannot run" \
  "[ \"\$(rr_runs)\" = $(( rr8_runs + 2 )) ] && grep -q '^outcome=passed' '$RRR/.hook-tests'" "$out8e"
# Zero names no process: to kill it names this shell's own process group, which is always there,
# so it is settled without asking ps, and with ps failing it is still taken over.
rr_forge "$(date +%s)"; printf '0\n' > "$RRR/.hook-tests-rerun"
out8z="$(rr_pull 1 PATH="$RR_BADPS")"
check "#3584 (control) a claim holding zero, which names no process, is taken over when ps cannot run" \
  "[ \"\$(rr_runs)\" = $(( rr8_runs + 3 )) ] && grep -q '^outcome=passed' '$RRR/.hook-tests'" "$out8z"

# The third kind of ps that has not answered: it exits 0 and prints nothing.
mkdir -p "$RRT/silentps"
printf '#!/bin/sh\nexit 0\n' > "$RRT/silentps/ps"; chmod +x "$RRT/silentps/ps"
RR_SILENTPS="$RRT/silentps:$PATH"
bash "$RRT/claude-sync-standin" >/dev/null 2>&1 < /dev/null & STANDIN_PID=$!
check "(fixture) the silent stand in ps exits 0 and prints nothing about a process that is running" \
  "PATH=\"\$RR_SILENTPS\" ps -o command= -p $STANDIN_PID >/dev/null 2>&1 && [ -z \"\$(PATH=\"\$RR_SILENTPS\" ps -o command= -p $STANDIN_PID 2>&1)\" ]"
rr_forge "$(date +%s)"; printf '%s\n' "$STANDIN_PID" > "$RRR/.hook-tests-rerun"
rr8q_runs="$(rr_runs)"
out8q="$(rr_pull 1 PATH="$RR_SILENTPS")"
check "#3584 a receive whose ps exits 0 and prints nothing does not take the rerun either" \
  "[ \"\$(rr_runs)\" = $rr8q_runs ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = '$STANDIN_PID' ]" "$out8q"
check "#3584 and says what holds it could not be read, naming the command that printed nothing" \
  "line_has \"\$out8q\" 'not run again here' 'could not be read' \"ps -o command= -p $STANDIN_PID printed nothing about it\"" "$out8q"

# Taken over only when two readings both settle that no claude-sync holds it: one before the
# takeover and one under the break lock. Each alone keeps the claim when the other would give it
# up, so each is pinned by a ps whose first answer differs from its later ones. Any other question
# goes to the real ps.
mkdir -p "$RRT/turnps"
cat > "$RRT/turnps/ps" <<RRPS
#!/bin/sh
case "\$*" in *command=*) ;; *) exec /bin/ps "\$@" ;; esac
n=\$(cat "$RRT/turn-count" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$RRT/turn-count"
if [ "\$n" -eq 1 ]; then say=\$(cat "$RRT/turn-first"); else say=\$(cat "$RRT/turn-later"); fi
if [ "\$say" = fail ]; then echo "ps: operation not permitted" >&2; exit 1; fi
printf '%s\n' "\$say"
RRPS
chmod +x "$RRT/turnps/ps"
RR_TURNPS="$RRT/turnps:$PATH"
rr_turn(){ printf '%s\n' "$1" > "$RRT/turn-first"; printf '%s\n' "$2" > "$RRT/turn-later"; rm -f "$RRT/turn-count"; }
rr_turn fail "sleep 60"
out8t="$(rr_pull 1 PATH="$RR_TURNPS")"
check "#3584 a holder the first reading could not read is not taken over, even when ps answers by the second" \
  "[ \"\$(rr_runs)\" = $rr8q_runs ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = '$STANDIN_PID' ] && line_has \"\$out8t\" 'not run again here' 'could not be read'" "$out8t"
rr_turn "sleep 60" fail
out8u="$(rr_pull 1 PATH="$RR_TURNPS")"
check "#3584 a holder the first reading settled is read again under the break lock" \
  "[ \"\$(cat '$RRT/turn-count' 2>/dev/null)\" -ge 2 ]" "$out8u"
check "#3584 a holder the first reading settled but the reading under the break lock could not read is not taken over" \
  "[ \"\$(rr_runs)\" = $rr8q_runs ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = '$STANDIN_PID' ] && line_has \"\$out8u\" 'not run again here' 'could not be read'" "$out8u"
kill "$STANDIN_PID" 2>/dev/null; wait "$STANDIN_PID" 2>/dev/null; STANDIN_PID=""
rm -f "$RRR/.hook-tests-rerun"

# ---- 9. a suite being stopped whose state ps cannot read is not taken as ended (claude-config#3601) ----
# An empty answer from `ps -o stat=` does not show the suite has ended: a ps that cannot run answers
# the same. So stop_suite_tree looks through the whole grace, then KILLs, and never waits without a
# bound on a suite it has not KILLed. The stand in suite ignores TERM and ends by itself after about
# fifteen seconds, writing a line only a suite that was never KILLed writes, so an unbounded wait
# is seen by what it left rather than timed.
rm -f "$RRR/.hook-tests-rerun" "$RRT/outlived"; rr_forge "$(date +%s)"; echo stubborn > "$RRT/mode"
rr9_runs="$(rr_runs)"
out9="$(rr_pull 1 PATH="$RR_BADPS")"
check "(fixture) the pull ran the stubborn stand in suite and stopped it at its deadline" \
  "[ \"\$(rr_runs)\" = $(( rr9_runs + 1 )) ] && line_has \"\$out9\" 'still running after 1800s'" "$out9"
check "#3601 a suite whose state ps cannot read is KILLed after its grace, never waited on until it ends by itself" \
  "[ ! -e '$RRT/outlived' ]" "$out9"
check "#3601 and the stop says it could not read whether the suite had ended, naming the command" \
  "line_has \"\$out9\" 'could not be read' 'ps -o stat= -p'" "$out9"
# The grace runs its whole time while the suite cannot be read: KILL comes only once it is over, never
# at the first look. The deadline clock moves 1000 seconds a read, so a grace of 5000 is five looks
# (both set by this suite, not measured), and a ps that notes each question asked of the suite's
# state counts them.
mkdir -p "$RRT/countps"
printf '#!/bin/sh\ncase "$*" in *stat=*) echo stat >> "%s" ;; esac\necho "ps: operation not permitted" >&2\nexit 1\n' "$RRT/stat-asked" > "$RRT/countps/ps"
chmod +x "$RRT/countps/ps"
rm -f "$RRR/.hook-tests-rerun" "$RRT/outlived" "$RRT/stat-asked"; rr_forge "$(date +%s)"; echo stubborn > "$RRT/mode"
out9b="$(rr_pull 1 PATH="$RRT/countps:$PATH" SYNC_SUITE_STOP_GRACE=5000)"
check "#3601 a suite whose state ps cannot read is looked at through its whole grace before the KILL" \
  "[ \"\$(grep -c . '$RRT/stat-asked' 2>/dev/null)\" -ge 5 ] && [ ! -e '$RRT/outlived' ]" "$out9b
looks: $(grep -c . "$RRT/stat-asked" 2>/dev/null)"
echo pass > "$RRT/mode"

# ---- 10. a suite whose kill -0 is refused is held to its deadline (claude-config#3601) ----
# A refused kill -0 does not show the suite has ended: under a sandbox that refuses signals it is
# refused for a running process exactly as it fails for one that has gone. So the loop that holds
# the suite to its deadline goes on through a refusal, and the pull never waits on the suite past
# that deadline. The sandbox is stood in for by a kill that answers kill -0
# of a running process as a refusal, in bash's words, and passes everything else to the real one,
# so a gone process is still gone and TERM and KILL still land.
# Defined and exported only inside the command substitution each use runs in, so this suite's own
# kill is never the stand in.
RR_KILL_DEF='kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }'
rr_refusing_kill(){ eval "$RR_KILL_DEF"; export -f kill; rr_pull 1 "$@"; }
rr_kill_says(){ eval "$RR_KILL_DEF"; export -f kill; bash -c 'kill -0 "$1" 2>&1 && echo signalled' _ "$1"; }
check "(fixture) the stand in kill refuses kill -0 of a running process, in bash's words" \
  "line_has \"\$(rr_kill_says \$\$)\" 'Operation not permitted' && ! line_has \"\$(rr_kill_says \$\$)\" 'signalled'" "$(rr_kill_says $$)"
check "(fixture) and says a process that has gone is gone" \
  "line_has \"\$(rr_kill_says $rr8_dead)\" 'No such process'" "$(rr_kill_says "$rr8_dead")"
rm -f "$RRR/.hook-tests-rerun" "$RRT/outlived"; rr_forge "$(date +%s)"; echo stubborn > "$RRT/mode"
rr10_runs="$(rr_runs)"
out10="$(rr_refusing_kill)"
check "(fixture) the pull ran the stubborn stand in suite under the refusing kill" \
  "[ \"\$(rr_runs)\" = $(( rr10_runs + 1 )) ]" "$out10"
check "#3601 a suite whose kill -0 is refused is stopped at its deadline, never waited on until it ends by itself" \
  "[ ! -e '$RRT/outlived' ] && line_has \"\$out10\" 'still running after 1800s'" "$out10"
echo pass > "$RRT/mode"

# ---- 11. a suite that cannot be read and does not go after KILL is not waited on (claude-config#3601) ----
# Under a sandbox that refuses every signal, the suite survives the KILL, and with ps refused too
# whether it has ended could not be told. The reap must give up on its bound and say so, never fall
# to a bare wait on a suite that may run for as long as it likes. The sandbox is stood in for by a
# kill that refuses every signal to the suite's own pid, which the stand in runner records, and
# passes everything else to the real one.
RR_SANDBOX_DEF='kill(){ local sp; sp="$(cat "$RR_SUITE_PID_FILE" 2>/dev/null)"; if [ -n "$sp" ] && [ "${!#}" = "$sp" ]; then echo "bash: kill: ($sp) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }'
rr_sandboxed(){ eval "$RR_SANDBOX_DEF"; export -f kill; export RR_SUITE_PID_FILE="$RRT/suite.pid"; rr_pull 1 "$@"; }
rm -f "$RRR/.hook-tests-rerun" "$RRT/outlived" "$RRT/suite.pid"; rr_forge "$(date +%s)"; echo stubborn > "$RRT/mode"
out11="$(rr_sandboxed PATH="$RR_BADPS")"
check "#3601 a suite that cannot be read and survives KILL is given up on at the reap's bound, never waited on until it ends by itself" \
  "[ ! -e '$RRT/outlived' ] && line_has \"\$out11\" 'whether it has ended could not be read' 'without waiting for it'" "$out11"
# The stand in suite outlives this pull by design; it is ended here so no later case reads its line.
rr11_pid="$(cat "$RRT/suite.pid" 2>/dev/null)"
[ -n "$rr11_pid" ] && kill -9 "$rr11_pid" 2>/dev/null
rm -f "$RRT/outlived"
echo pass > "$RRT/mode"

# ---- 12. a suite this run has already collected is not signalled by its old number (claude-config#3601) ----
# bash collects a background child that has ended before any wait, so its number is free again at
# once. A reading that still says the number is there, or could not tell, is about whatever holds it
# now. The stand in kill answers kill -0 of the suite's number as refused for as long as this pull
# runs, as a number another account's process took over would be, and notes every other signal sent
# to it. The suite passes at once; a deadline of 100000 seconds is a hundred looks on this suite's
# clock (set here, not measured), plenty for it to end.
RR_REUSED_DEF='kill(){ local sp; sp="$(cat "$RR_SUITE_PID_FILE" 2>/dev/null)"; if [ -n "$sp" ] && [ "${!#}" = "$sp" ]; then if [ "${1:-}" = -0 ]; then echo "bash: kill: ($sp) - Operation not permitted" >&2; return 1; fi; echo "$*" >> "$RR_SIGNALS"; return 1; fi; builtin kill "$@"; }'
rr_reused(){ eval "$RR_REUSED_DEF"; export -f kill; export RR_SUITE_PID_FILE="$RRT/suite.pid" RR_SIGNALS="$RRT/signals"; rr_pull 1 "$@"; }
rm -f "$RRR/.hook-tests-rerun" "$RRT/suite.pid" "$RRT/signals"; rr_forge "$(date +%s)"; echo pass > "$RRT/mode"
out12r="$(rr_reused SYNC_HOOK_TESTS_TIMEOUT=100000)"
check "#3601 a suite that ended is taken as ended once this run has collected it, whatever kill -0 says of its number" \
  "grep -q '^outcome=passed' '$RRR/.hook-tests' && ! line_has \"\$out12r\" 'still running after'" "$out12r"
check "#3601 and no signal is sent to that number afterwards" \
  "[ ! -s '$RRT/signals' ]" "$(cat "$RRT/signals" 2>/dev/null)"
# The stop itself looks before it signals: the loop's last look at the suite comes before a read of
# the clock, and a suite can end and be collected during that read. The stand in clock answers its
# first read at once; on the next it lets the suite end, waits until its number is free, and only
# then answers a time past the deadline, so the stop is reached for a suite already collected.
cat > "$RRT/clock-end" <<RRCLKEND
#!/usr/bin/env bash
if [ ! -e "$RRT/clock-end.started" ]; then : > "$RRT/clock-end.started"; echo 5000000; exit 0; fi
n=0; while [ ! -s "$RRT/suite.pid" ] && [ "\$n" -lt 300 ]; do sleep 0.1; n=\$(( n + 1 )); done
: > "$RRT/go"
sp="\$(cat "$RRT/suite.pid" 2>/dev/null)"
n=0; while [ -n "\$sp" ] && builtin kill -0 "\$sp" 2>/dev/null && [ "\$n" -lt 300 ]; do sleep 0.1; n=\$(( n + 1 )); done
builtin kill -0 "\$sp" 2>/dev/null || : > "$RRT/clock-end.gone"
echo 9000000
RRCLKEND
chmod +x "$RRT/clock-end"
rm -f "$RRR/.hook-tests-rerun" "$RRT/suite.pid" "$RRT/signals" "$RRT/go" "$RRT/clock-end.started" "$RRT/clock-end.gone"
rr_forge "$(date +%s)"; echo held > "$RRT/mode"
out12s="$(rr_reused SYNC_TEST_SUITE_CLOCK="$RRT/clock-end")"; echo pass > "$RRT/mode"
check "(fixture) the suite had ended, its number free, before the clock answered past the deadline, so the stop was reached" \
  "[ -e '$RRT/clock-end.gone' ] && grep -q '^outcome=incomplete' '$RRR/.hook-tests'" "$out12s"
check "#3601 a stop reached for a suite this run has already collected sends its old number nothing" \
  "[ ! -s '$RRT/signals' ]" "$(cat "$RRT/signals" 2>/dev/null)"

# ---- 13. a claim that stays unread reaches the same give up, decided without the claim (claude-config#3601) ----
# The two day give up is decided under the claim, which a claim whose holder could not be read never
# gives, so that record needs a give up of its own or it is skipped on every receive with nobody
# told. It gives up as an aged record does: recorded, one notification, and the sync stops trying by
# itself, while the claim itself is never taken from a process that could not be read. Pid 1 is
# running on every machine, belongs to another account, and with ps refused it cannot be read at
# all. The age is set through the record's own owed_since, never a wait.
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED the give up of a claim that stays unread: this account may signal pid 1, so no unread holder could be made"
else
  rr_forge 1000; printf '1\n' > "$RRR/.hook-tests-rerun"
  rr13_runs="$(rr_runs)"; rr13_told="$(rr_told)"
  out13="$(rr_pull 1 PATH="$RR_BADPS")"
  check "#3601 a record owed past the bound while its claim stays unread is given up on, in its own why" \
    "[ -n \"\$(rr_field gave_up)\" ] && [ \"\$(rr_field gave_up_why)\" = unread ] && [ \"\$(rr_runs)\" = $rr13_runs ]" \
    "$out13
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
  check "#3601 and that is one notification" "[ \"\$(rr_told)\" = $(( rr13_told + 1 )) ]" "$(cat "$RRT/told" 2>/dev/null)"
  check "#3601 and the receive says it gave up and why, and that the claim was left as it was" \
    "line_has \"\$out13\" 'will not be run again by itself' 'could not be read' 'claim was left as it was' 'claude-sync recheck'" "$out13"
  check "#3601 and the claim is never taken from a process that could not be read" \
    "[ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = 1 ]" "$(ls -la "$RRR" 2>&1)"
  out13b="$(rr_pull 1 PATH="$RR_BADPS")"
  check "#3601 and no later receive notifies again or runs it" \
    "[ \"\$(rr_told)\" = $(( rr13_told + 1 )) ] && [ \"\$(rr_runs)\" = $rr13_runs ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = 1 ]" "$out13b"
  st13="$(rr_status PATH="$RR_BADPS")"
  check "#3601 status says it was given up on because whether a run held it could not be read, and was notified once" \
    "line_has \"\$st13\" 'will not be run again by itself' 'could not be read' 'notified once' 'claude-sync recheck'" "$st13"
  out13r="$(env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS CLAUDE_HOME="$RRH" SYNC_REPO="$RRR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 PATH="$RR_BADPS" bash "$SCRIPT" recheck 2>&1)"
  check "#3601 claude-sync recheck, the step it names, runs the suite and records what it says" \
    "[ \"\$(rr_runs)\" = $(( rr13_runs + 1 )) ] && grep -q '^outcome=passed' '$RRR/.hook-tests'" "$out13r"
  # The control: an unread claim on a record owed for less than the bound is skipped as before.
  rr_forge "$(date +%s)"; rr13_told="$(rr_told)"
  out13c="$(rr_pull 1 PATH="$RR_BADPS")"
  check "#3601 (control) inside the bound an unread claim is still only skipped and said, with nobody told" \
    "[ -z \"\$(rr_field gave_up)\" ] && [ \"\$(rr_told)\" = $rr13_told ] && line_has \"\$out13c\" 'not run again here' 'could not be read'" "$out13c"

  # Two receives reach the give up at once: exactly one notification. The first holds still inside its
  # give up, through a seam, while the second is started and seen waiting for the record's lock: its
  # take of the lock leaves a file beside it while it waits. Each receive is this shell's child, and
  # is waited for.
  rr_forge 1000; rr13_told="$(rr_told)"; rm -f "$RRT/hold" "$RRT/hold.reached" "$RRT/a.done" "$RRT/b.done"
  ( rr_pull 1 PATH="$RR_BADPS" SYNC_TEST_GIVE_UP_HOLD="$RRT/hold" > "$RRT/a.out"; : > "$RRT/a.done" ) &
  rr13_a=$!
  hang_wait '[ -e "$RRT/hold.reached" ] || [ -e "$RRT/a.done" ]'
  ( rr_pull 1 PATH="$RR_BADPS" SYNC_HOOK_RECORD_LOCK_WAIT=60 > "$RRT/b.out"; : > "$RRT/b.done" ) &
  rr13_b=$!
  hang_wait '[ -n "$(ls "$RRR"/.hook-tests-rerun-record.lock.* 2>/dev/null)" ] || [ -e "$RRT/b.done" ]'
  : > "$RRT/hold"
  wait "$rr13_a"; wait "$rr13_b"
  check "#3601 two receives giving up on the same record at once notify exactly once" \
    "[ \"\$(rr_told)\" = $(( rr13_told + 1 )) ] && [ \"\$(rr_field gave_up_why)\" = unread ]" \
    "$(cat "$RRT/a.out" "$RRT/b.out" "$RRT/told" 2>/dev/null)"
  check "#3601 and the one that waited, finding the record given up on, does not say a later pull looks again" \
    "grep -q 'will not be run again by itself' '$RRT/a.out' && ! grep -q 'looks again' '$RRT/b.out' && ! grep -q 'not run again here' '$RRT/b.out'" \
    "$(cat "$RRT/a.out" "$RRT/b.out" 2>/dev/null)"

  # The holder settles the record while a receive is inside its give up: nothing is given up, and
  # nobody is told.
  rr_forge 1000; rr13_told="$(rr_told)"; rm -f "$RRT/hold" "$RRT/hold.reached" "$RRT/a.done"
  ( rr_pull 1 PATH="$RR_BADPS" SYNC_TEST_GIVE_UP_HOLD="$RRT/hold" > "$RRT/a.out"; : > "$RRT/a.done" ) &
  rr13_a=$!
  hang_wait '[ -e "$RRT/hold.reached" ] || [ -e "$RRT/a.done" ]'
  printf 'outcome=passed\tat=%s\texit=0\tran=3\tnotrun=0\tseconds=40\tnotrun_names=\n' "$(( $(date +%s) + 7 ))" > "$RRR/.hook-tests"
  : > "$RRT/hold"
  wait "$rr13_a"
  check "#3601 a record the holder settled meanwhile is not given up on, and nobody is told" \
    "[ \"\$(rr_told)\" = $rr13_told ] && grep -q '^outcome=passed' '$RRR/.hook-tests' && [ -z \"\$(rr_field gave_up)\" ]" \
    "$(cat "$RRT/a.out" 2>/dev/null)
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
  check "#3601 and that receive does not call the settled record unverified, or say a later pull looks again" \
    "! grep -q 'looks again' '$RRT/a.out' && ! grep -q 'not run again here' '$RRT/a.out'" "$(cat "$RRT/a.out" 2>/dev/null)"
  check "#3601 and the claim is still left as it was" "[ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = 1 ]"
  rm -f "$RRR/.hook-tests-rerun"
fi

# ---- 14. the lock every write of the record takes is never stuck in silence (claude-config#3601) ----
# That lock is held for the moment a write takes, so one still held after a writer's whole wait
# names a holder that is not writing: a run that died holding it, whose number may since belong to
# another process. A give up that cannot be recorded must not be notified, or every receive
# notifies again; and a lock nothing can take must be said, with the step that frees it, or the
# give up never arrives and nobody learns why. Each wait is one second (set here, not measured).
RR_RLOCK="$RRR/.hook-tests-rerun-record.lock"
rr14_reset(){ rm -rf "$RR_RLOCK" "$RR_RLOCK.break" "$RR_RLOCK.told" "$RRR/.hook-tests-rerun"; }
rr14_pull(){ local load="$1"; shift; rr_pull "$load" SYNC_HOOK_RECORD_LOCK_WAIT=1 "$@"; }
rr_last_told(){ tail -1 "$RRT/told" 2>/dev/null || true; }

# A running process that is no claude-sync: the number of a run that has gone, given out again.
sleep 300 >/dev/null 2>&1 < /dev/null & OTHER_PID=$!
check "(fixture) ps reads the stand in for a reused number as something that is no claude-sync" \
  "ps -o command= -p $OTHER_PID 2>/dev/null | grep -q sleep && ! ps -o command= -p $OTHER_PID 2>/dev/null | grep -q claude-sync"
rr14_reset; rr_forge 1000; printf '%s\n' "$OTHER_PID" > "$RR_RLOCK"; rr14_told="$(rr_told)"
out14a="$(rr14_pull 50)"; out14a2="$(rr14_pull 50)"
check "#3601 a record lock naming a running process that is no claude-sync is taken over, and the give up is recorded" \
  "[ \"\$(rr_field gave_up_why)\" = age ] && [ ! -e '$RR_RLOCK' ] && line_has \"\$out14a\" 'will not be run again by itself'" \
  "$out14a
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "#3601 and two receives over it notify once, never once each" \
  "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ]" "$out14a2
$(cat "$RRT/told" 2>/dev/null)"
check "#3601 and the process that held the number is left running" "kill -0 $OTHER_PID 2>/dev/null"
kill "$OTHER_PID" 2>/dev/null; wait "$OTHER_PID" 2>/dev/null; OTHER_PID=""

# The control: a lock left by a process that has gone is taken over, as lib/pid-lock.sh always did.
( exit 0 ) & rr14_gone=$!
wait "$rr14_gone"
rr14_reset; rr_forge 1000; printf '%s\n' "$rr14_gone" > "$RR_RLOCK"; rr14_told="$(rr_told)"
out14d="$(rr14_pull 50)"
check "#3601 (control) a record lock left by a process that has gone is taken over and the give up is recorded, once" \
  "[ \"\$(rr_field gave_up_why)\" = age ] && [ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && [ ! -e '$RR_RLOCK' ]" "$out14d"

# A running claude-sync holds the lock for the whole wait: it may be writing, so the lock is its own.
bash "$RRT/claude-sync-standin" >/dev/null 2>&1 < /dev/null & STANDIN_PID=$!
rr14_reset; rr_forge 1000; printf '%s\n' "$STANDIN_PID" > "$RR_RLOCK"; rr14_told="$(rr_told)"
out14b="$(rr14_pull 50)"
check "#3601 a give up that could not be recorded, its lock held by a running claude-sync, is not said as given up" \
  "[ -z \"\$(rr_field gave_up)\" ] && ! line_has \"\$out14b\" 'will not be run again by itself' && [ \"\$(cat '$RR_RLOCK' 2>/dev/null)\" = '$STANDIN_PID' ]" \
  "$out14b
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "#3601 and the receive names the lock, the run holding it, and the step that settles it, with the ps that prints the whole command line" \
  "line_has \"\$out14b\" 'could not be recorded' '.hook-tests-rerun-record.lock' \"process $STANDIN_PID\" 'a claude-sync run' \"ps -ww -o command= -p $STANDIN_PID \" \"names no claude-sync, remove it with  rm $RR_RLOCK  and, if $RR_RLOCK.break is there, remove that folder with  rmdir $RR_RLOCK.break\" 'an error or nothing' 'leave the lock'" "$out14b"
check "#3601 and what is notified is the lock, not a give up that did not happen" \
  "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'lock' 'claude-sync status' && ! line_has \"\$(rr_last_told)\" 'will not be run again by itself'" \
  "$(cat "$RRT/told" 2>/dev/null)"
out14b2="$(rr14_pull 50)"
check "#3601 and a second receive meeting the same lock says it again and notifies nobody again" \
  "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && [ -z \"\$(rr_field gave_up)\" ] && line_has \"\$out14b2\" '.hook-tests-rerun-record.lock' \"ps -ww -o command= -p $STANDIN_PID \"" \
  "$out14b2
$(cat "$RRT/told" 2>/dev/null)"
# Status speaks of a lock older than a write waits for it, so a write in progress is never reported.
# The wait and the lock's age are both set here, never waited for.
st14b0="$(rr_status SYNC_HOOK_RECORD_LOCK_WAIT=600)"
check "#3601 (control) status says nothing of a record lock younger than a write waits for it" \
  "line_has \"\$st14b0\" 'hook suite' && ! line_has \"\$st14b0\" '.hook-tests-rerun-record.lock'" "$st14b0"
touch -t 200001010000 "$RR_RLOCK"
st14b="$(rr_status SYNC_HOOK_RECORD_LOCK_WAIT=1)"
check "#3601 status names the held lock, its holder and the step" \
  "line_has \"\$st14b\" '.hook-tests-rerun-record.lock' \"process $STANDIN_PID\" \"ps -ww -o command= -p $STANDIN_PID \" 'names no claude-sync, remove' 'an error or nothing' 'leave the lock'" "$st14b"
# The step, taken: with the lock removed, the give up is recorded and notified, once.
rm -f "$RR_RLOCK"
out14b3="$(rr14_pull 50)"; out14b4="$(rr14_pull 50)"
check "#3601 once the lock is removed the give up is recorded and notified once" \
  "[ \"\$(rr_field gave_up_why)\" = age ] && [ \"\$(rr_told)\" = $(( rr14_told + 2 )) ] && line_has \"\$(rr_last_told)\" 'will not be run again by itself'" \
  "$out14b3
$out14b4
$(cat "$RRT/told" 2>/dev/null)"
st14b3="$(rr_status SYNC_HOOK_RECORD_LOCK_WAIT=1)"
check "#3601 and status no longer speaks of the lock" "! line_has \"\$st14b3\" '.hook-tests-rerun-record.lock'" "$st14b3"

# A deferral that could not be recorded says so too, and notifies nobody.
rr14_reset; rr_forge "$(date +%s)"; printf '%s\n' "$STANDIN_PID" > "$RR_RLOCK"; rr14_told="$(rr_told)"
out14h="$(rr14_pull 50)"
check "#3601 a busy Mac's wait that could not be recorded says the lock and its step, and notifies nobody" \
  "line_has \"\$out14h\" 'not run again yet' 'could not be recorded' '.hook-tests-rerun-record.lock' \"ps -ww -o command= -p $STANDIN_PID \" && [ -z \"\$(rr_field deferred_at)\" ] && [ \"\$(rr_told)\" = $rr14_told ]" "$out14h"

# A second stopped run is the give up, and it goes on the record with the verdict itself, which is
# written past the lock's wait. Left off the record there, the run stays owed, and every receive
# runs the whole suite again for as long as the lock stays held.
rr14_reset; rr_forge "$(date +%s)"; printf '%s\n' "$STANDIN_PID" > "$RR_RLOCK"; rr14_told="$(rr_told)"; rr14_runs="$(rr_runs)"; echo hang > "$RRT/mode"
out14g="$(rr14_pull 1)"
check "#3601 a second stopped run is recorded as given up on though the record's lock stayed held, and the lock is left with its holder" \
  "[ \"\$(rr_field stopped)\" = 2 ] && [ \"\$(rr_field gave_up_why)\" = twice ] && [ \"\$(cat '$RR_RLOCK' 2>/dev/null)\" = '$STANDIN_PID' ]" "$out14g
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
check "#3601 and it is said as given up and notified once, as the give up it is" \
  "line_has \"\$out14g\" 'will not be run again by itself' && ! line_has \"\$out14g\" 'could not be recorded' && [ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'nor when it was run again'" \
  "$out14g
$(cat "$RRT/told" 2>/dev/null)"
out14g2="$(rr14_pull 1)"; out14g3="$(rr14_pull 1)"; echo pass > "$RRT/mode"
check "#3601 and the next two receives, the lock still held, run no suite and notify nobody" \
  "[ \"\$(rr_runs)\" = $(( rr14_runs + 1 )) ] && [ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && [ \"\$(rr_field stopped)\" = 2 ] && [ \"\$(cat '$RR_RLOCK' 2>/dev/null)\" = '$STANDIN_PID' ]" \
  "runs $(rr_runs), $rr14_runs before; told $(rr_told), $rr14_told before
$out14g2
$out14g3"
check "#3601 and neither of them says anything of the hook suite" \
  "! line_has \"\$out14g2\" 'hook suite' && ! line_has \"\$out14g3\" 'hook suite'" "$out14g2
$out14g3"
st14g="$(rr_status SYNC_HOOK_RECORD_LOCK_WAIT=1)"
check "#3601 and status says it will not be run again by itself, why, and what to run" \
  "line_has \"\$st14g\" 'It will not be run again by itself' 'could not be completed when it was run again either' 'claude-sync recheck'" "$st14g"
kill "$STANDIN_PID" 2>/dev/null; wait "$STANDIN_PID" 2>/dev/null; STANDIN_PID=""

# A takeover's own lock left behind stops every takeover, so it is named with the lock.
( exit 0 ) & rr14_gone=$!
wait "$rr14_gone"
rr14_reset; rr_forge 1000; printf '%s\n' "$rr14_gone" > "$RR_RLOCK"; mkdir "$RR_RLOCK.break"; rr14_told="$(rr_told)"
out14f="$(rr14_pull 50)"
check "#3601 a record lock that cannot be taken over because a takeover's own lock was left behind names both" \
  "[ -z \"\$(rr_field gave_up)\" ] && line_has \"\$out14f\" 'could not be recorded' '.hook-tests-rerun-record.lock.break' 'remove' && ! line_has \"\$out14f\" 'will not be run again by itself'" "$out14f"

# An empty lock is no run's: a run's lock is a hard link to a file that already holds its number,
# so no run is ever between making the lock and writing into it. It is what a crash that lost the
# file's contents leaves, and it is taken over, or it would stop every give up until a person came.
rr14_reset; rr_forge 1000; : > "$RR_RLOCK"; rr14_told="$(rr_told)"
out14i="$(rr14_pull 50)"; out14i2="$(rr14_pull 50)"
check "#3601 an empty record lock is taken over, and the give up is recorded and notified once" \
  "[ \"\$(rr_field gave_up_why)\" = age ] && [ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'will not be run again by itself' && line_has \"\$out14i\" 'will not be run again by itself'" \
  "$out14i
$out14i2
$(cat "$RRT/told" 2>/dev/null)"
check "#3601 and neither the lock nor a takeover's own folder is left behind" \
  "[ ! -e '$RR_RLOCK' ] && [ ! -e '$RR_RLOCK.break' ] && [ ! -e '$RR_RLOCK.told' ]" "$(ls -a "$RRR" 2>&1)"
# A lock holding something that is no number is nobody's either, but who wrote it is not known, so
# it is kept and said, with what to look at and the command that removes it.
rr14_reset; rr_forge 1000; printf 'not a number\n' > "$RR_RLOCK"; rr14_told="$(rr_told)"
out14j="$(rr14_pull 50)"
check "#3601 a record lock holding no number is kept, and the receive says so with the step that removes it" \
  "[ -z \"\$(rr_field gave_up)\" ] && [ \"\$(cat '$RR_RLOCK' 2>/dev/null)\" = 'not a number' ] && line_has \"\$out14j\" 'could not be recorded' 'holds no process number' \"cat $RR_RLOCK \" \"rm $RR_RLOCK\"" \
  "$out14j"
check "#3601 and it is notified once, about the lock" \
  "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'lock' 'claude-sync status'" "$(cat "$RRT/told" 2>/dev/null)"
touch -t 200001010000 "$RR_RLOCK"
st14j="$(rr_status SYNC_HOOK_RECORD_LOCK_WAIT=1)"
check "#3601 and status says the same of it, never that a run waited for it" \
  "line_has \"\$st14j\" 'holds no process number' \"rm $RR_RLOCK\" && ! line_has \"\$st14j\" 'this run waited'" "$st14j"
# Status reads an empty lock before any receive has met it: it says the next write takes it over.
rr14_reset; rr_forge 1000; : > "$RR_RLOCK"; touch -t 200001010000 "$RR_RLOCK"
st14i="$(rr_status SYNC_HOOK_RECORD_LOCK_WAIT=1)"
check "#3601 status says of an empty record lock that no run holds it and the next write takes it over, never that a run waited" \
  "line_has \"\$st14i\" '.hook-tests-rerun-record.lock' 'the next write of the record takes it over' && ! line_has \"\$st14i\" 'this run waited' && [ -e '$RR_RLOCK' ]" "$st14i"

# The takeover of an empty lock must remove no lock a run holds, whatever other runs do between its
# steps. Another run can do three things to this lock: let go of one it holds; take one that is not
# there, which then appears already holding a number; and, as a takeover of its own, remove an empty
# one while it holds the takeover folder, after which a run may take it. So the takeover is run
# with the next of those moves made, or not, before each of its steps up to its own rm, in every
# combination, from a lock a run holds, from an empty one, and from an empty one whose folder
# another takeover holds. Its rm is watched: what it removes must be empty at that moment, and it
# must not run at all while another takeover holds the folder. The steps are counted from the
# takeover as it is read, so the moves reach every step it has, however many looks it takes.
rr14_fn="$(sed -n '/^hook_record_lock_drop_empty(){/,/^}/p' "$SCRIPT")"
rr14_drop_sched(){   # $1 = the schedule, bit i set = a move before step i+1  $2 = held|empty|folder -> "bad" for each lock removed while it held a number, "unheld" for each rm run while another takeover held the folder
  (
    L="$RRT/sched.lock"; O="$RRT/sched.other"; HOOK_RECORD_LOCK="$L"
    command rm -rf "$L" "$L.break" "$O"
    case "$2" in
      held) printf '%s\n' "$$" > "$L" ;;
      empty) : > "$L" ;;
      folder) : > "$L"; mkdir "$L.break"; : > "$O" ;;
    esac
    # The takeover's one look at the lock is the library's, loaded at the top of this suite, so its
    # steps are counted as well.
    eval "$rr14_fn"
    n=0; sched="$1"; depth="$BASH_SUBSHELL"; was_cmd=""; was_fn=""
    rm(){
      echo "$n" > "$RRT/sched.steps"
      if [ -s "$L" ]; then echo bad; fi
      if [ -e "$O" ]; then echo unheld; fi
      command rm "$@"
    }
    rr14_move(){
      local fn="${FUNCNAME[1]:-}" entry=0
      # Entering a function fires once more for the call that entered it, which is no step of its own.
      [ "$BASH_COMMAND" != "$was_cmd" ] || [ "$fn" = "$was_fn" ] || entry=1
      was_cmd="$BASH_COMMAND"; was_fn="$fn"
      [ "$entry" -eq 0 ] || return 0
      case "$fn" in hook_record_lock_drop_empty|pid_lock_is_empty_file) ;; *) return 0 ;; esac
      # A step inside a command substitution is part of the step that holds it.
      [ "$BASH_SUBSHELL" = "$depth" ] || return 0
      n=$(( n + 1 ))
      [ $(( (sched >> (n - 1)) & 1 )) -eq 1 ] || return 0
      if [ -s "$L" ]; then command rm -f "$L"; echo let-go >> "$RRT/sched.moves"
      elif [ ! -e "$L" ]; then printf '%s\n' "$$" > "$L"; echo taken >> "$RRT/sched.moves"
      # A removal by another takeover frees the lock for a run, which can take it at once, so the
      # two are made as one move: a takeover that lets go of its folder before its rm is caught
      # only by both falling between two of its steps.
      elif [ -e "$O" ]; then
        # The folder is the other takeover's until this move, so it must still be there for it.
        [ -d "$L.break" ] || echo folder-lost
        command rm -f "$L" "$O"; rmdir "$L.break" 2>/dev/null; printf '%s\n' "$$" > "$L"; echo removed-by-the-folder-holder >> "$RRT/sched.moves"
      # An empty lock under this takeover's own folder is one no other run may touch.
      elif [ ! -d "$L.break" ]; then command rm -f "$L"; printf '%s\n' "$$" > "$L"; echo removed-by-a-takeover >> "$RRT/sched.moves"; fi
    }
    set -T
    trap rr14_move DEBUG
    hook_record_lock_drop_empty
    trap - DEBUG
    # Another takeover that has not yet made its removal still holds its folder.
    if [ -e "$O" ] && [ ! -d "$L.break" ]; then echo folder-lost; fi
  )
}
rm -f "$RRT/sched.steps"
rr14_drop_sched 0 empty; rr14_e0="$(ls "$RRT/sched.lock" 2>&1)"
# The step at which the takeover reached its rm: the schedules below make moves up to that one.
rr14_steps="$(cat "$RRT/sched.steps" 2>/dev/null || true)"
case "$rr14_steps" in ''|*[!0-9]*) rr14_steps=0 ;; esac
check "(fixture) the takeover read from claude-sync removes an empty lock, in few enough steps to run every schedule of them" \
  "line_has \"\$rr14_fn\" 'hook_record_lock_drop_empty(){' && line_has \"\$rr14_e0\" 'No such file' && [ $rr14_steps -ge 1 ] && [ $rr14_steps -le 9 ]" \
  "$rr14_e0
steps up to the rm: $rr14_steps"
[ "$rr14_steps" -le 9 ] || rr14_steps=0
rr14_every=$(( (1 << rr14_steps) - 1 ))
# With every move asked, a run may take the lock once the empty one is out of the way.
rr14_drop_sched "$rr14_every" empty; rr14_eall=gone
if [ -e "$RRT/sched.lock" ]; then rr14_eall=still-empty; [ ! -s "$RRT/sched.lock" ] || rr14_eall=taken-since; fi
check "(fixture) and with a move asked before every step the empty lock is out of the way too" "[ '$rr14_eall' != still-empty ]" "$rr14_eall"
rr14_bad=""; rr14_unheld=""; rr14_lost=""
for rr14_from in held empty folder; do
  rr14_s=0
  while [ "$rr14_s" -le "$rr14_every" ]; do
    rr14_got="$(rr14_drop_sched "$rr14_s" "$rr14_from")"
    case "$rr14_got" in *bad*) rr14_bad="$rr14_bad $rr14_from:$rr14_s" ;; esac
    case "$rr14_got" in *unheld*) rr14_unheld="$rr14_unheld $rr14_from:$rr14_s" ;; esac
    case "$rr14_got" in *folder-lost*) rr14_lost="$rr14_lost $rr14_from:$rr14_s" ;; esac
    rr14_s=$(( rr14_s + 1 ))
  done
done
check "(fixture) the schedules made every move another run can make between the takeover's steps" \
  "grep -q let-go '$RRT/sched.moves' && grep -q taken '$RRT/sched.moves' && grep -q removed-by-a-takeover '$RRT/sched.moves' && grep -q removed-by-the-folder-holder '$RRT/sched.moves'" "$(sort "$RRT/sched.moves" 2>&1 | uniq -c)"
check "#3601 the takeover of an empty record lock removes no lock a run holds, whatever other runs do between its steps" \
  "[ -z '$rr14_bad' ]" "schedules (the start, then the moves as a bit mask) in which a lock holding a number was removed:$rr14_bad"
check "#3601 and it removes nothing while another takeover holds the takeover folder" \
  "[ -z '$rr14_unheld' ]" "schedules (the start, then the moves as a bit mask) in which its rm ran while another takeover held the folder:$rr14_unheld"
check "#3601 and the takeover folder another takeover holds is still there for it afterwards" \
  "[ -z '$rr14_lost' ]" "schedules (the start, then the moves as a bit mask) in which the folder another takeover held was gone before that takeover let go of it:$rr14_lost"
rm -rf "$RRT/sched.lock" "$RRT/sched.lock.break" "$RRT/sched.other" "$RRT/sched.moves" "$RRT/sched.steps"

# A holder that could not be read keeps the lock: pid 1 with ps refused, as in case 13.
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED the record lock whose holder could not be read: this account may signal pid 1, so no unread holder could be made"
else
  rr14_reset; rr_forge 1000; printf '1\n' > "$RRR/.hook-tests-rerun"; printf '1\n' > "$RR_RLOCK"; rr14_told="$(rr_told)"
  out14c="$(rr14_pull 1 PATH="$RR_BADPS")"
  check "#3601 a record lock whose holder could not be read is left with it, and the unread claim's give up is not recorded" \
    "[ \"\$(cat '$RR_RLOCK' 2>/dev/null)\" = 1 ] && [ -z \"\$(rr_field gave_up)\" ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = 1 ]" \
    "$out14c
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"
  check "#3601 and the receive says the give up could not be recorded, the lock, why its holder could not be told, and the step" \
    "line_has \"\$out14c\" 'could not be recorded' '.hook-tests-rerun-record.lock' 'could not be told' 'ps -ww -o command= -p 1 ' \"names no claude-sync, remove it with  rm $RR_RLOCK  and, if $RR_RLOCK.break is there, remove that folder with  rmdir $RR_RLOCK.break\" 'an error or nothing' 'leave the lock' && ! line_has \"\$out14c\" 'will not be run again by itself'" "$out14c"
  out14c2="$(rr14_pull 1 PATH="$RR_BADPS")"
  check "#3601 and two receives meeting it notify once, about the lock" \
    "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'lock' 'claude-sync status'" "$out14c2
$(cat "$RRT/told" 2>/dev/null)"
  # The notification claims only what its run measured: the lock was not free for as long as the
  # run waited. A writer that is only slow gives the same reading, so it is never said to be stuck.
  check "#3601 and the notification says how long that run waited for the lock, never that the lock stayed held" \
    "line_has \"\$(rr_last_told)\" 'was not free in the 1 second this run waited for it' 'If it is free again, the next pull records the give up' && ! line_has \"\$(rr_last_told)\" 'stayed held'" \
    "$(rr_last_told)"
  # One notification is per stuck lock, not per record: a later record owed behind the same lock
  # is said in the receive and in status, and notifies nobody again.
  rr_forge 900
  out14c4="$(rr14_pull 1 PATH="$RR_BADPS")"
  check "#3601 a later owed record behind the same held lock is said in the receive and notifies nobody again" \
    "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$out14c4\" 'could not be recorded' '.hook-tests-rerun-record.lock'" "$out14c4
$(cat "$RRT/told" 2>/dev/null)"
  touch -t 200001010000 "$RR_RLOCK"
  st14c="$(rr_status PATH="$RR_BADPS" SYNC_HOOK_RECORD_LOCK_WAIT=1)"
  check "#3601 status names that lock, that its holder could not be told, and the step" \
    "line_has \"\$st14c\" '.hook-tests-rerun-record.lock' 'could not be told' 'ps -ww -o command= -p 1 ' 'names no claude-sync, remove' 'an error or nothing' 'leave the lock'" "$st14c"
  rm -f "$RR_RLOCK"
  out14c3="$(rr14_pull 1 PATH="$RR_BADPS")"
  check "#3601 once that lock is removed the unread claim's give up is recorded and notified once, the claim left as it was" \
    "[ \"\$(rr_field gave_up_why)\" = unread ] && [ \"\$(rr_told)\" = $(( rr14_told + 2 )) ] && [ \"\$(cat '$RRR/.hook-tests-rerun' 2>/dev/null)\" = 1 ]" \
    "$out14c3
$(cat "$RRT/told" 2>/dev/null)"
  # With ps answering, pid 1 is read as a running process that is no claude-sync, so no run holds the lock.
  rr14_reset; rr_forge 1000; printf '1\n' > "$RR_RLOCK"; rr14_told="$(rr_told)"
  out14e="$(rr14_pull 50)"
  check "#3601 a record lock naming a process the shell may not signal, which ps reads as no claude-sync, is taken over" \
    "[ \"\$(rr_field gave_up_why)\" = age ] && [ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && [ ! -e '$RR_RLOCK' ]" "$out14e
$(head -1 "$RRR/.hook-tests" 2>/dev/null)"

  # A writer that only holds the lock longer than another receive waits. The first receive holds
  # still inside its give up, through the seam, with the lock held; the second waits one second
  # and is told. When the first lets go, the mark of that notification has to go with the lock,
  # or the next lock that really sticks notifies nobody.
  rr14_reset; rr_forge 1000; printf '1\n' > "$RRR/.hook-tests-rerun"; rr14_told="$(rr_told)"
  rm -f "$RRT/hold" "$RRT/hold.reached" "$RRT/a.done"
  ( rr_pull 1 PATH="$RR_BADPS" SYNC_TEST_GIVE_UP_HOLD="$RRT/hold" > "$RRT/a.out"; : > "$RRT/a.done" ) &
  rr14_a=$!
  hang_wait '[ -e "$RRT/hold.reached" ] || [ -e "$RRT/a.done" ]'
  out14s="$(rr14_pull 1 PATH="$RR_BADPS")"
  check "#3601 a receive that waited out a writer still holding the lock is told what it measured, and its mark is made" \
    "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'was not free in the 1 second this run waited for it' && [ -d '$RR_RLOCK.told' ]" \
    "$out14s
$(cat "$RRT/told" 2>/dev/null)"
  : > "$RRT/hold"
  wait "$rr14_a"
  check "#3601 when that writer lets the lock go, its give up is recorded and the mark goes with the lock" \
    "[ \"\$(rr_field gave_up_why)\" = unread ] && [ ! -e '$RR_RLOCK' ] && [ ! -e '$RR_RLOCK.told' ]" \
    "$(cat "$RRT/a.out" 2>/dev/null)
$(ls -a "$RRR" 2>&1)"
  rr_forge 1000; printf '1\n' > "$RR_RLOCK"; rr14_told="$(rr_told)"
  out14s2="$(rr14_pull 1 PATH="$RR_BADPS")"
  check "#3601 so a lock that sticks afterwards is notified, never silenced by the earlier mark" \
    "[ \"\$(rr_told)\" = $(( rr14_told + 1 )) ] && line_has \"\$(rr_last_told)\" 'could not be recorded' 'lock'" "$out14s2
$(cat "$RRT/told" 2>/dev/null)"
fi
rr14_reset

# ---- 15. recheck, the remedy the give up notice names, has the nightly run's limit (claude-config#4514) ----
# A whole run took 2,317 seconds on the personal MacBook on 2026-11-22, past the receive's 1800, so
# a recheck held to the receive's limit failed the way the receive it was sent to settle did. The
# receive's limit is set to 1800 here and the deadline is judged on the clock that moves 1000
# seconds a read, so how far that clock moved is how long the recheck was let run, never waited out.
rr_recheck(){
  env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS CLAUDE_HOME="$RRH" SYNC_REPO="$RRR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
    SYNC_POLL_INTERVAL=0.05 SYNC_HOOK_TESTS_TIMEOUT=1800 SYNC_SUITE_STOP_GRACE=1 SYNC_TEST_SUITE_CLOCK="$RRT/clock" \
    "$@" bash "$SCRIPT" recheck 2>&1
}
rm -f "$RRR/.hook-tests" "$RRT/slot-wait"; echo pass > "$RRT/mode"
out15="$(rr_recheck)"
check "#4514 recheck says it has the nightly run's three hours, not the receive's half hour" \
  "line_has \"\$out15\" 'for at most 3 hours'" "$out15"
check "#4514 and the runner is handed the slot wait that limit gives, half of three hours" \
  "[ \"\$(cat '$RRT/slot-wait' 2>/dev/null)\" = 5400 ]" "slot wait handed down: $(cat "$RRT/slot-wait" 2>/dev/null)"
check "#4514 and a recheck that passes is reported against the limit it was given" \
  "grep -q '^outcome=passed' '$RRR/.hook-tests' && line_has \"\$out15\" 'hook suite: passed' 'of the 10800s it is given'" "$out15"
echo hang > "$RRT/mode"
rr15_before="$(cat "$RRT/now" 2>/dev/null || echo 5000000)"
out15h="$(rr_recheck)"
rr15_after="$(cat "$RRT/now" 2>/dev/null || echo 5000000)"
check "#4514 a recheck still running is let run past the receive's 1800 seconds, to the nightly run's 10800" \
  "[ \$(( rr15_after - rr15_before )) -ge 10800 ] && grep -q '^outcome=incomplete' '$RRR/.hook-tests'" \
  "the clock moved $(( rr15_after - rr15_before )) seconds; $out15h"
echo pass > "$RRT/mode"
out15n="$(rr_recheck SYNC_NIGHTLY_SUITE_TIMEOUT=7200)"
check "#4514 recheck takes its limit from the nightly run's one setting" \
  "line_has \"\$out15n\" 'for at most 2 hours'" "$out15n"
rm -f "$RRR/.hook-tests-rerun"

# ---- where the writes landed (L322): the fixture, and nothing of this Mac's ----
check "every record and claim this suite caused is inside the fixture clone" \
  "[ -f '$RRR/.hook-tests' ] && [ ! -e '$HERE/../.hook-tests-rerun' ]"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
