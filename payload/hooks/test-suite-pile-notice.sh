#!/usr/bin/env bash
# Tests for suite-pile-notice.sh, the per prompt notice that this repo's test suites have piled up
# on this Mac (claude-config#466).
#
# On 2026-09-18 559 suite processes ran for up to seven hours at zero CPU, and PR #462 taught
# `claude-sync status` to say so. Nobody runs status while a pile is slowing every session, so the
# delivery was still missing.
#
# What has to be proven is as much the QUIET as the speaking: this runs on every prompt in every
# project, so a notice on every prompt is the noise that teaches a person to skip it (L36), and a
# notice that fires on a busy but healthy afternoon is worse. Every loud case is followed by the
# prompt after it, in the same fixture, and the silent cases run where the loud ones can fire (L159).
#
# The predicate is NOT copied here, and not stubbed. The hook and `claude-sync status` both call
# hooks/lib/suite-pile.sh, and the last section runs the real status against the same fixtures and
# asserts the two agree, so this suite fails the day they stop agreeing (L41, L52).
#
# The process table and the clock are INJECTED on every run (SYNC_PS_FIXTURE and
# CLAUDE_SUITE_PILE_NOW). Nothing here reads the real process table, because what happens to be
# running on this Mac is not a fixture anybody chose (L2).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
HOOK="$DIR/suite-pile-notice.sh"
# The checkout is found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663),
# which prints nothing for an installed copy or a copy inside some other repository.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
# The installed copy of these hooks has no claude-sync beside it, and the agreement checks drive the
# real one, so there it reports NOT RUN in the shape the runner reads (the rule
# test-sync-stuck-notice.sh follows).
if [ -z "$REPO" ]; then
  echo "test-suite-pile-notice: $DIR/.. is not the payload of a claude-config checkout, so the status this suite compares against is not there." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository above it, and $DIR/.. is not the payload of one"
  echo "passed: 0, failed: 0"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
says() { # says <description> <text> <substring>
  case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "did not say '$3' (said: ${2:0:300})" ;; esac
}
never_says() { # never_says <description> <text> <substring>
  case "$2" in *"$3"*) check "$1" "it said '$3' (said: ${2:0:300})" ;; *) check "$1" ok ;; esac
}
silent() { # silent <description> <text>
  if [ -z "$(printf '%s' "$2" | tr -d '[:space:]')" ]; then check "$1" ok; else check "$1" "it said: ${2:0:300}"; fi
}
# fault_said <description> <stdout> <ERE>: a fault is said to the person and to nobody else. stdout
# is one JSON object whose systemMessage says it, with no plain text and no additionalContext, which
# are what reach the session on a UserPromptSubmit hook (claude-config#1906). It used to go to
# stderr, which Claude Code discards on exit 0, so the person never heard it either.
. "$DIR/lib/hook-notice.sh"
fault_said() {
  local why; why="$(hook_notice_verdict "$2" "$3")"
  [ -z "$why" ] && case "$2" in *hookSpecificOutput*) why="it also handed the session context: ${2:0:300}" ;; esac
  if [ -z "$why" ]; then check "$1" ok; else check "$1" "$why"; fi
}

[ -f "$HOOK" ] || { echo "FAIL: no hook at $HOOK"; echo "passed: 0, failed: 1"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.pilenotice.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/state" "$WORK/home/.claude" "$WORK/repo"
# status also reads the launch agents and the register of clones, and every other clone's hook
# suite record they lead to (claude-config#1453). Pointed at nothing, so the only machine state
# these status runs judge is the process table each one is handed.
export SYNC_LAUNCHAGENTS="$WORK/no-launch-agents"
export SYNC_CLONE_REGISTRY="$WORK/no-clone-registry"

# The limits are READ from the library that ships them, never written here as literals at their
# edge, so the day a default moves these fixtures still mean what they say (L401). Asserted where
# they are read, because a pattern that stopped matching would make every fixture read as young.
LIB="$DIR/lib/suite-pile.sh"
MAXAGE="$(sed -n 's/^SYNC_SUITE_MAX_AGE="\${SYNC_SUITE_MAX_AGE:-\([0-9][0-9]*\)}"$/\1/p' "$LIB" 2>/dev/null)"
MAXROOTS="$(sed -n 's/^SYNC_SUITE_MAX_ROOTS="\${SYNC_SUITE_MAX_ROOTS:-\([0-9][0-9]*\)}"$/\1/p' "$LIB" 2>/dev/null)"
REARM="$(sed -n 's/^SYNC_SUITE_PILE_REARM="\${SYNC_SUITE_PILE_REARM:-\([0-9][0-9]*\)}"$/\1/p' "$HOOK" 2>/dev/null)"
case "$MAXAGE$MAXROOTS$REARM" in
  ''|*[!0-9]*) check "the shipped limits can be read from the library and the hook" "read '$MAXAGE' '$MAXROOTS' '$REARM'"
               MAXAGE=3600; MAXROOTS=8; REARM=600 ;;
  *) check "the shipped limits can be read from the library and the hook" ok ;;
esac

et() { printf '%02d:%02d:%02d' $(( $1 / 3600 )) $(( $1 % 3600 / 60 )) $(( $1 % 60 )); }
OLD="$(et $(( MAXAGE * 2 )))"
YOUNG="00:00:04"
WT="/opt/fixture/Apps/claude-config/.claude/worktrees/agent-1/payload/hooks"
FX="/var/folders/T/claude-sync-work.runner-test.AAAA/dir-killed"

# One whole run of the runner, young, beside another project's old suite: a busy afternoon.
{
  printf '  900     1 %s /bin/bash %s/run-all-tests.sh\n' "$YOUNG" "$WT"
  printf '  901   900 %s bash %s/test-run-all-tests.sh\n' "$YOUNG" "$WT"
  printf '  902   901 %s bash %s/run-all-tests.sh %s\n' "$YOUNG" "$WT" "$FX"
  printf '  903   902 %s bash %s/test-one.sh\n' "$YOUNG" "$FX"
  printf '  905     1 %s bash /opt/fixture/.overture-verify-worktree/scripts/test-all.sh\n' "$OLD"
} > "$WORK/healthy"
# The shape found on 2026-09-18: a root past the age limit with what it waits on, and one young
# suite beside it that must never be named for killing.
{
  printf '  700     1 %s bash %s/test-run-all-tests.sh\n' "$OLD" "$WT"
  printf '  701   700 %s bash %s/run-all-tests.sh %s\n' "$OLD" "$WT" "$FX"
  printf '  702   701 %s bash %s/test-one.sh\n' "$OLD" "$FX"
  printf '  703     1 %s bash %s/test-kill-tree.sh\n' "$YOUNG" "$WT"
} > "$WORK/old"
# Breadth before age: one more independent start than the limit, and exactly the limit.
: > "$WORK/wide"; : > "$WORK/edge"
i=1
while [ "$i" -le $(( MAXROOTS + 1 )) ]; do
  printf '  %d     1 %s bash %s/test-%d.sh\n' $(( 600 + i )) "$YOUNG" "$WT" "$i" >> "$WORK/wide"
  [ "$i" -le "$MAXROOTS" ] && printf '  %d     1 %s bash %s/test-%d.sh\n' $(( 600 + i )) "$YOUNG" "$WT" "$i" >> "$WORK/edge"
  i=$(( i + 1 ))
done
printf '  710     1 1-02:03:04 bash %s/test-run-all-tests.sh\n' "$WT" > "$WORK/days"
: > "$WORK/empty"
# A whole run older than the age limit that is still finishing suites (claude-config#2106). The
# shape named on 2026-11-02: a session's zsh wrapper, the runner under it, and the per suite
# subshell the runner forks (which ps shows with the runner's own command) holding a fresh suite.
# The runner is judged by its newest suite, so none of it is a pile.
ZSH_WRAP="/bin/zsh -c source /x/.claude/shell-snapshots/snap.sh && eval 'bash $WT/run-all-tests.sh 2>&1 | tail -40'"
{
  printf '  500     1 %s %s\n' "$OLD" "$ZSH_WRAP"
  printf '  501   500 %s /bin/bash %s/run-all-tests.sh\n' "$OLD" "$WT"
  printf '  502   501 %s /bin/bash %s/run-all-tests.sh\n' "$YOUNG" "$WT"
  printf '  503   502 %s bash %s/test-one.sh\n' "$YOUNG" "$WT"
} > "$WORK/progressing"
# The same run with one suite of its own past the limit beside it: that suite is still named, and
# the progressing run around the fresh one is not.
{
  cat "$WORK/progressing"
  printf '  510     1 %s bash %s/test-stuck.sh\n' "$OLD" "$WT"
} > "$WORK/mixed"
# A run older than the limit with no suite of its own younger than it is still named, wrapper and
# all: a young process under it that is not a suite, and a young suite that is not its own, are not
# progress of that run.
{
  printf '  520     1 %s %s\n' "$OLD" "$ZSH_WRAP"
  printf '  521   520 %s /bin/bash %s/run-all-tests.sh\n' "$OLD" "$WT"
  printf '  522   521 %s sleep 0.2\n' "$YOUNG"
  printf '  523     1 %s bash %s/test-elsewhere.sh\n' "$YOUNG" "$WT"
} > "$WORK/stalled"

NOW=1800000000
prompt() { # prompt <session> <table file> [now]  -> runs the hook as a UserPromptSubmit would
  printf '{"session_id":"%s","transcript_path":"/x/%s.jsonl","cwd":".","prompt":"carry on"}' "$1" "$1" \
    | HOME="$WORK/home" CLAUDE_HOME="$WORK/home/.claude" SYNC_PS_FIXTURE="$2" \
      CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" CLAUDE_SUITE_PILE_NOW="${3:-$NOW}" \
      bash "$HOOK" 2>/dev/null
}

echo "suite pile notice: a healthy table says nothing"
out="$(prompt calm "$WORK/healthy")"
silent "one young run of the runner, and another project's old suite, are not a pile" "$out"
out="$(prompt calm "$WORK/edge")"
silent "exactly the limit of independent suites is not a pile" "$out"
out="$(prompt calm "$WORK/empty")"
silent "nothing running says nothing" "$out"

echo "suite pile notice: an old pile is said once per stretch, per session"
out="$(prompt s1 "$WORK/old")"
says "a suite older than any suite may run is said" "$out" "piled up"
says "with the count past the limit, in the words status uses" "$out" "3 of them older than ${MAXAGE}s"
says "and it names the command that stops them" "$out" "kill -9"
kills="$(printf '%s\n' "$out" | grep -oE 'kill -9( [0-9]+)+' | tr ' ' '\n' | grep -xE '[0-9]+' | sort | tr '\n' ' ')"
if [ "$kills" = "700 701 702 " ]; then check "naming exactly the three past the limit, never the young one" ok
else check "naming exactly the three past the limit, never the young one" "named: '$kills'"; fi
says "and points at status for the whole list" "$out" "claude-sync status"
out="$(prompt s1 "$WORK/old" $(( NOW + 60 )))"
silent "the next prompt in the same session is quiet" "$out"
out="$(prompt s1 "$WORK/old" $(( NOW + 7200 )))"
silent "and so is one two hours later, the pile never having gone" "$out"
out="$(prompt s2 "$WORK/old" $(( NOW + 7200 )))"
says "a different session is told once too" "$out" "piled up"

echo "suite pile notice: a pile that flickers is one stretch, and one that stays gone ends it"
T=$(( NOW + 10000 ))
out="$(prompt s3 "$WORK/wide" "$T")"
says "more independent suites than one run keeps going is said" "$out" "$(( MAXROOTS + 1 )) started independently"
never_says "and names nothing to kill, since none is past the age limit" "$out" "kill -9"
out="$(prompt s3 "$WORK/edge" $(( T + 60 )))"
silent "dropping to the limit says nothing" "$out"
out="$(prompt s3 "$WORK/wide" $(( T + 120 )))"
silent "and coming back within the quiet window is the same stretch" "$out"
out="$(prompt s3 "$WORK/edge" $(( T + 200 )))"
silent "healthy again says nothing" "$out"
out="$(prompt s3 "$WORK/edge" $(( T + 200 + REARM )))"
silent "and healthy for the whole quiet window still says nothing" "$out"
out="$(prompt s3 "$WORK/wide" $(( T + 260 + REARM )))"
says "so a pile after that is a new stretch, and is said" "$out" "piled up"

echo "suite pile notice: a deliberate load window is named beside a pile (claude-config#1618)"
never_says "with no window recorded, nothing is said of one" "$(prompt w0 "$WORK/old")" "load window"
LW="$WORK/home/.claude/state/load-window"; mkdir -p "$LW"
printf 'start\tw1\t%s\t%s\t4242\t24\t6\trepro of #1620\n' $(( NOW - 30 )) $(( NOW + 150 )) > "$LW/windows.tsv"
out="$(prompt w1 "$WORK/old")"
says "a pile said during a window names it" "$out" "A deliberate load window is running on this Mac (tools/load-window.sh, pid 4242, 24 busy and 6 process launching workers, \"repro of #1620\")"
says "with its end in ET" "$out" "until 03:02:30 ET at the latest"
silent "and no window is said without a pile" "$(prompt w2 "$WORK/healthy")"
rm -rf "$LW"

echo "suite pile notice: an age written in days is read as days"
out="$(prompt d1 "$WORK/days")"
says "a suite a day old is said, with its units" "$out" "the oldest running 1d 2h"
never_says "and never as the bare form ps writes" "$out" "1-02:03:04"

# Every age ps writes is said with its units (claude-config#3033). On 2026-11-15 a session read
# `running 04:41`, which is four minutes, as four hours, took a live builder's suites for orphans and
# nearly had them stopped. Each form ps can write is converted by the ONE function in the library,
# and an age it cannot read is said to be unreadable rather than passed through as if it were one.
echo "suite pile library: every form of elapsed time ps writes is said with its units (claude-config#3033)"
units() { ( . "$LIB" && etime_in_units "$1" ) 2>&1; }
for pair in "41|41s" "7|7s" "00:04|4s" "04:41|4m 41s" "59:59|59m 59s" "10:05|10m 05s" \
            "02:05:09|2h 05m" "1:00:00|1h 00m" "23:59:59|23h 59m" \
            "3-04:05:06|3d 4h" "1-02:03:04|1d 2h" "12-00:00:00|12d 0h"; do
  got="$(units "${pair%%|*}")"
  if [ "$got" = "${pair#*|}" ]; then check "ps age ${pair%%|*} is said as ${pair#*|}" ok
  else check "ps age ${pair%%|*} is said as ${pair#*|}" "said '$got'"; fi
done
for bad in "" "abc" "1:2:3:4" "-05"; do
  got="$(units "$bad")"
  case "$got" in
    "an unreadable age ($bad)") check "an age ps never writes ('$bad') is said to be unreadable" ok ;;
    *) check "an age ps never writes ('$bad') is said to be unreadable" "said '$got'" ;;
  esac
done

echo "suite pile notice: a run of the runner is judged by its newest suite, not its own age (claude-config#2106)"
out="$(prompt r1 "$WORK/progressing")"
silent "a run past the age limit that is still finishing suites is not a pile" "$out"
never_says "and none of it is named for killing" "$out" "kill -9"
out="$(prompt r2 "$WORK/mixed")"
says "a lone suite past the limit beside that run is still said" "$out" "1 of them older than ${MAXAGE}s"
kills="$(printf '%s\n' "$out" | grep -oE 'kill -9( [0-9]+)+' | tr ' ' '\n' | grep -xE '[0-9]+' | sort | tr '\n' ' ')"
if [ "$kills" = "510 " ]; then check "naming only that suite, never the progressing run or its wrapper" ok
else check "naming only that suite, never the progressing run or its wrapper" "named: '$kills'"; fi
out="$(prompt r3 "$WORK/stalled")"
says "a run past the limit with no young suite of its own is still said" "$out" "2 of them older than ${MAXAGE}s"
kills="$(printf '%s\n' "$out" | grep -oE 'kill -9( [0-9]+)+' | tr ' ' '\n' | grep -xE '[0-9]+' | sort | tr '\n' ' ')"
if [ "$kills" = "520 521 " ]; then check "naming the runner and its wrapper, never the young suite beside them" ok
else check "naming the runner and its wrapper, never the young suite beside them" "named: '$kills'"; fi

echo "suite pile notice: a full run waiting for this Mac's full suite slot is not stuck (claude-config#4676)"
# The stalled shape is also how a whole run looks while it waits in line for the slot: the runner
# polls with a sleep and starts no suite until its turn, however long the run ahead holds it, and
# the slot bounds that wait itself. The line is written by the slot's own queue, lib/merge-turn.sh:
# a ticket naming each run's pid and the epoch it joined, and a mark naming the pid holding it. The
# joined epochs are on the real clock, which is the clock the check compares them with.
line_ticket() { # line_ticket <slot folder> <pid> <joined> [held]
  ( . "$DIR/lib/merge-turn.sh" || exit 1
    TURN_PID="$2"; TURN_PID_START="fixture"
    MWR_TURN_DIR="$1" turn_open "full-run"
    turn_join "/x/wt-$2" "$3" || exit 1
    [ -z "${4:-}" ] || turn_mark "$TURN_TICKET" "$2" "$3" )
}
waiting_prompt() { HOOK_TESTS_SLOT_DIR="$1" prompt "$2" "$3"; }
waiting_status() { HOOK_TESTS_SLOT_DIR="$1" status_of "$2"; }
# The real claude-sync's status against a table; the agreement section below uses these too.
status_of() { SYNC_PS_FIXTURE="$1" CLAUDE_HOME="$WORK/home/.claude" SYNC_REPO="$WORK/repo" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$REPO/claude-sync" status 2>&1; }
pids_of() { printf '%s\n' "$1" | grep -oE 'kill -9( [0-9]+)+' | tr ' ' '\n' | grep -xE '[0-9]+' | sort | tr '\n' ' '; }
named() { # named <description> <output> <the pids expected, sorted, each followed by a space>
  if [ "$(pids_of "$2")" = "$3" ]; then check "$1" ok; else check "$1" "named: '$(pids_of "$2")', expected '$3'"; fi
}
# The stalled run waiting behind 4242, a full run that holds the slot and is still finishing suites.
{
  cat "$WORK/stalled"
  printf '  4242     1 %s /bin/bash %s/run-all-tests.sh\n' "$OLD" "$WT"
  printf '  4243  4242 %s bash %s/test-one.sh\n' "$YOUNG" "$WT"
} > "$WORK/queued"
# A suite of the waiting run's own, past the limit, which no slot can account for.
{ cat "$WORK/queued"; printf '  524   521 %s bash %s/test-hung.sh\n' "$OLD" "$WT"; } > "$WORK/queued-suite"
# Every ticket joins now. A run joins after its process starts, so any epoch from the process's
# start on is a run's own; written as now, the waiting cases hold however long status takes,
# rather than only while the clock is within a minute of a start the table puts in the past.
wall="$(date +%s)"
line_ticket "$WORK/slot-wait" 4242 "$wall" held || check "fixture: the holder's ticket was written" "turn_join failed"
line_ticket "$WORK/slot-wait" 521 "$wall" || check "fixture: the waiting run's ticket was written" "turn_join failed"
out="$(waiting_prompt "$WORK/slot-wait" slot1 "$WORK/queued")"
silent "a full run waiting past the age limit behind a run holding the slot is not a pile" "$out"
never_says "and neither it nor its wrapper is named for killing" "$out" "kill -9"
st="$(waiting_status "$WORK/slot-wait" "$WORK/queued")"
never_says "and status agrees" "$st" "test suites left running"
out="$(waiting_prompt "$WORK/slot-wait" slot5 "$WORK/queued-suite")"
named "a suite under a waiting run is still judged by its own age, and only it is named" "$out" "524 "
# Controls, each judged as before and named with its wrapper: the same run HOLDING the slot; the
# same waiting ticket with its holder's process gone; and a waiter alone in line, which only another
# full run looking at the line would ever mark as holding, so a hung one would otherwise be spared
# at any age.
line_ticket "$WORK/slot-held" 521 "$wall" held || check "fixture: the holding run's ticket was written" "turn_join failed"
out="$(waiting_prompt "$WORK/slot-held" slot2 "$WORK/queued")"
named "a full run holding the slot with no young suite is still named, with its wrapper" "$out" "520 521 "
named "and status names the same" "$(waiting_status "$WORK/slot-held" "$WORK/queued")" "520 521 "
out="$(waiting_prompt "$WORK/slot-wait" slot4 "$WORK/stalled")"
named "a waiter whose holder's process is gone is named" "$out" "520 521 "
line_ticket "$WORK/slot-lone" 521 "$wall" || check "fixture: the lone waiter's ticket was written" "turn_join failed"
out="$(waiting_prompt "$WORK/slot-lone" slot6 "$WORK/queued")"
named "a waiter past the age limit with no run holding the slot is named" "$out" "520 521 "
named "and status names the same" "$(waiting_status "$WORK/slot-lone" "$WORK/queued")" "520 521 "
# A ticket names its run by pid, and pids are reused: a process that started after the ticket was
# written is not the run that joined the line.
line_ticket "$WORK/slot-reused" 4242 "$wall" held || check "fixture: the holder's ticket was written" "turn_join failed"
line_ticket "$WORK/slot-reused" 521 $(( wall - MAXAGE * 3 )) || check "fixture: the stale ticket was written" "turn_join failed"
out="$(waiting_prompt "$WORK/slot-reused" slot3 "$WORK/queued")"
named "a ticket written before its pid's process started spares nothing" "$out" "520 521 "

echo "suite pile notice: a kill line too long for a notice is left to status, never cut short"
# Fifty one old suites under one root. A partial kill line would read as the whole of it.
printf '  800     1 %s bash %s/test-run-all-tests.sh\n' "$OLD" "$WT" > "$WORK/big"
i=1
while [ "$i" -le 50 ]; do
  printf '  %d   800 %s bash %s/test-one.sh\n' $(( 800 + i )) "$OLD" "$FX" >> "$WORK/big"
  i=$(( i + 1 ))
done
out="$(prompt big1 "$WORK/big")"
says "a pile of fifty one is said" "$out" "51 of them older than"
says "and sends the reader to status for the whole kill line" "$out" "kill -9 line for all 51"
case "$out" in
  *"kill -9 "[0-9]*) check "and names no partial list of pids" "it did: ${out:0:300}" ;;
  *) check "and names no partial list of pids" ok ;;
esac

echo "suite pile notice: anything it cannot read is told to the person, never a guess and never a block"
out="$(prompt u1 "$WORK/no-such-table")"; rc=$?
fault_said "an unreadable process table says nothing to the session, and tells the person" "$out" "process table could not be read"
[ "$rc" -eq 0 ] && check "and the hook exits 0, so the prompt goes ahead" ok || check "and the hook exits 0, so the prompt goes ahead" "exit $rc"
says "and says it is said once in this session (#1931)" "$out" "once in this session"
# Once per session (#1931, L36): #1906 made a fault visible, and then said it on every prompt while it
# lasted, the repetition that teaches a person to skip it. The next prompt in the same session, the
# fault unchanged, is quiet; another session is told; and a different fault is new and is said.
out="$(prompt u1 "$WORK/no-such-table" $(( NOW + 60 )))"; rc=$?
silent "#1931 the same fault on the next prompt in the same session is quiet" "$out"
[ "$rc" -eq 0 ] && check "#1931 and exits 0" ok || check "#1931 and exits 0" "exit $rc"
out="$(prompt u2 "$WORK/no-such-table")"
fault_said "#1931 another session is told of it once too" "$out" "process table could not be read"
out="$(printf '{"session_id":"u1"}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" SYNC_SUITE_MAX_AGE=soon bash "$HOOK" 2>/dev/null)"
fault_said "#1931 a different fault in the same session is new, and is said" "$out" "is not a whole number"
out="$(prompt u1 "$WORK/old")"
says "and the next readable table is judged as a first sight" "$out" "piled up"
# A session that cannot be told apart from the next one cannot be told once.
out="$(printf '{"cwd":"."}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" bash "$HOOK" 2>/dev/null)"; rc=$?
fault_said "a payload with no session says nothing to the session, and tells the person" "$out" "neither a session id"
[ "$rc" -eq 0 ] && check "and exits 0" ok || check "and exits 0" "exit $rc"
# A record that cannot be written means it cannot stay quiet next time, so it says no pile now (once
# too few, L36), and tells the person why (#1906). That fault is the one whose own record cannot go
# where the others do, so it is kept in TMPDIR instead, and is said once per session like the rest
# (#1931).
: > "$WORK/state-is-a-file"; mkdir -p "$WORK/tmp"
unwritable() { printf '{"session_id":"%s"}' "$1" | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state-is-a-file" \
  TMPDIR="$2" CLAUDE_SUITE_PILE_NOW="$NOW" bash "$HOOK" 2>/dev/null; }
out="$(unwritable w1 "$WORK/tmp")"; rc=$?
fault_said "a state directory that cannot be written says no pile, and tells the person why" "$out" "could not write"
[ "$rc" -eq 0 ] && check "and exits 0" ok || check "and exits 0" "exit $rc"
out="$(unwritable w1 "$WORK/tmp")"; rc=$?
silent "#1931 and the next prompt in that session is quiet, its record kept in TMPDIR" "$out"
# With nowhere at all to keep a record, a fault cannot be held to once, and it is said on every
# prompt rather than never: a fault nobody hears is the defect #1906 closed.
: > "$WORK/tmp-is-a-file"
out="$(unwritable w2 "$WORK/tmp-is-a-file")"
fault_said "#1931 with nowhere to keep a record, the fault is still said" "$out" "could not write"
out="$(unwritable w2 "$WORK/tmp-is-a-file")"
fault_said "#1931 and said again on the next prompt, since it could not be recorded as said" "$out" "could not write"
# An unreadable limit is not guessed at; it is told to the person on each prompt while it lasts.
out="$(printf '{"session_id":"b1"}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" SYNC_SUITE_MAX_AGE=soon bash "$HOOK" 2>/dev/null)"; rc=$?
fault_said "an unreadable age limit says nothing to the session, and tells the person" "$out" "SYNC_SUITE_MAX_AGE='soon' is not a whole number"
[ "$rc" -eq 0 ] && check "and exits 0" ok || check "and exits 0" "exit $rc"
# It names only the setting that failed (#1948, L11). It used to list all three with their values
# and say they "must all be whole numbers", and a session reading it told Dan that a
# SYNC_SUITE_MAX_ROOTS of 8 was wrong too.
never_says "and names only that setting, not the two that are fine" "$out" "SYNC_SUITE_MAX_ROOTS"
never_says "nor the rearm" "$out" "SYNC_SUITE_PILE_REARM"
out="$(printf '{"session_id":"b2"}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" SYNC_SUITE_MAX_ROOTS=eight SYNC_SUITE_PILE_REARM=10m bash "$HOOK" 2>/dev/null)"
fault_said "two unreadable settings are both named, with their values" "$out" "SYNC_SUITE_MAX_ROOTS='eight' and SYNC_SUITE_PILE_REARM='10m' are not whole numbers"
never_says "and the one that is fine is not" "$out" "SYNC_SUITE_MAX_AGE"
out="$(printf '{"session_id":"b3"}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" SYNC_SUITE_MAX_AGE=1h SYNC_SUITE_MAX_ROOTS=lots SYNC_SUITE_PILE_REARM=x bash "$HOOK" 2>/dev/null)"
fault_said "three are named in one sentence" "$out" "SYNC_SUITE_MAX_AGE='1h', SYNC_SUITE_MAX_ROOTS='lots' and SYNC_SUITE_PILE_REARM='x' are not whole numbers"
# A setting of zero is a whole number and is not refused, as before.
out="$(printf '{"session_id":"b4"}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" SYNC_SUITE_PILE_REARM=0 bash "$HOOK" 2>/dev/null)"
never_says "control: a rearm of 0 is not called unreadable" "$out" "not a whole number"
# A copy of the hook with no library beside it.
mkdir -p "$WORK/bare"; cp "$HOOK" "$WORK/bare/"
out="$(printf '{"session_id":"l1"}' | SYNC_PS_FIXTURE="$WORK/old" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
  CLAUDE_SUITE_PILE_NOW="$NOW" bash "$WORK/bare/suite-pile-notice.sh" 2>/dev/null)"; rc=$?
fault_said "a hook whose library is missing says nothing to the session, and tells the person" "$out" "suite-pile.sh is missing"
[ "$rc" -eq 0 ] && check "and exits 0" ok || check "and exits 0" "exit $rc"
# A byte that is not UTF-8 in front of the session id stops bash's =~ under a UTF-8 locale
# (claude-config#1885), so the payload read as carrying no session and nothing was checked.
bad_byte_measured regex "#1885 the session id past a byte that is not UTF-8" || true
bad_prompt() { # bad_prompt <payload printf format>  -> stderr too, under a UTF-8 locale
  printf "$1" | SYNC_PS_FIXTURE="$WORK/empty" CLAUDE_SUITE_PILE_STATE_DIR="$WORK/state" \
    CLAUDE_SUITE_PILE_NOW="$NOW" LC_ALL="$BAD_BYTE_LOCALE" bash "$HOOK" 2>&1
}
out="$(bad_prompt '{"cwd":"/x/\377","prompt":"carry on"}')"
says "#1885 control: a byte that is not UTF-8 and no session is said to carry none" "$out" "neither a session id"
out="$(bad_prompt '{"cwd":"/x/\377","session_id":"bad1885","prompt":"carry on"}')"
never_says "#1885 a byte that is not UTF-8 in front of the session id does not hide it" "$out" "neither a session id"
out="$(bad_prompt '{"cwd":"/x/\377","transcript_path":"/x/bad1885.jsonl","prompt":"carry on"}')"
never_says "#1885 nor in front of the transcript path" "$out" "neither a session id"

echo "suite pile notice: status and the notice agree on every fixture"
# The real claude-sync, against the same tables. Status speaks exactly when the notice does, and
# names exactly the same pids for killing (status_of and pids_of are defined above).
n=0
for f in healthy old wide edge days empty progressing mixed stalled; do
  st="$(status_of "$WORK/$f")"
  no="$(prompt "agree-$f" "$WORK/$f")"
  case "$st" in *"test suites left running"*) st_says=1 ;; *) st_says=0 ;; esac
  if [ -z "$(printf '%s' "$no" | tr -d '[:space:]')" ]; then no_says=0; else no_says=1; fi
  if [ "$st_says" = "$no_says" ]; then check "status and the notice agree whether '$f' is a pile" ok
  else check "status and the notice agree whether '$f' is a pile" "status $st_says, notice $no_says"; fi
  if [ "$(pids_of "$st")" = "$(pids_of "$no")" ]; then check "and on what to kill in '$f'" ok
  else check "and on what to kill in '$f'" "status '$(pids_of "$st")', notice '$(pids_of "$no")'"; fi
  [ "$st_says" = 1 ] && n=$(( n + 1 ))
done
# Both halves seen, or agreement could be two silences (L159).
[ "$n" -eq 5 ] && check "five of the fixtures are piles to status, so agreement was tested both ways" ok \
  || check "five of the fixtures are piles to status, so agreement was tested both ways" "$n were"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
