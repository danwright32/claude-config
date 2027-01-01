#!/usr/bin/env bash
# Tests for lib/merge-turn.sh (claude-config#1515): the per repository turn merge-when-ready.sh takes,
# so a pull request already waiting on its checks is not overtaken by another helper's merge.
#
# The turn is a queue of numbered tickets in a folder per repository. These tests drive the queue
# directly: who holds the turn, a holder whose process has gone or whose turn has run past its bound
# (L409, L523), two repositories, and claimants racing in separate processes (assume it runs twice).
# Time is passed in as a number, so nothing here reads a clock or waits on one (L524, L290). A live
# holder that is not this test is pid 1, which always runs, with its real start time; a dead one is a
# pid no system issues.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/merge-turn.sh"
. "$DIR/lib/hang-wait.sh" && . "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh or lib/fifo-gate.sh could not be read, so its gates would have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

if ! . "$LIB" 2>/dev/null; then
  bad "#1515 lib/merge-turn.sh is missing or does not load"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 1
fi

LIVE=1
LIVE_START="$(ps -o lstart= -p 1 2>/dev/null | sed -e 's/^ *//' -e 's/ *$//')"
DEAD=99999999
export MWR_TURN_DIR="$WORKDIR/turns"

# A holder that is somebody else: its own process, pid and start time, joining at a time given.
other_joins(){   # $1 = slug, $2 = pr, $3 = now, $4 = pid, $5 = start time it claims
  ( TURN_PID="$4"; TURN_PID_START="$5"; turn_open "$1" && turn_join "$2" "$3" && printf '%s' "$TURN_TICKET" )
}
# Somebody else joining at the front of the line (claude-config#2474, section 10).
other_joins_first(){   # $1 = slug, $2 = pr, $3 = now, $4 = pid, $5 = start time it claims
  ( TURN_PID="$4"; TURN_PID_START="$5"; turn_open "$1" && turn_join "$2" "$3" first && printf '%s' "$TURN_TICKET" )
}
# A look by a run that is not in line, as every waiter's look does: it marks the holder as holding.
observer_looks(){ ( TURN_TICKET=""; turn_open acme/widget; turn_look "$1" 3600 ); }
# A look from a waiter's own place in line: prints what it was told, then how many are ahead of it.
waiter_looks(){   # $1 = its ticket, $2.. = the times it looks at
  ( local tk="$1"; shift; TURN_TICKET="$tk"; TURN_PID="$LIVE"; TURN_PID_START="$LIVE_START"; turn_open acme/widget
    for t in "$@"; do turn_look "$t" 3600; printf 'said[%s] ahead[%s] head[%s]\n' "$TURN_SAID" "$TURN_AHEAD" "$TURN_HEAD_PR"; done )
}
reset(){ rm -rf "$MWR_TURN_DIR"; TURN_TICKET=""; TURN_PID="$$"; TURN_PID_START=""; }

# =================================================================================================
# 1. Alone, a run holds the turn at once; leaving it gives it up.
# =================================================================================================
reset
turn_open acme/widget; turn_join 7 1000; rc=$?
check_eq "#1515 a run alone takes a place" "0" "$rc"
check_eq "#1515 the first place is ticket 1" "1" "$TURN_TICKET"
turn_look 1000 3600
check_eq "#1515 alone, it holds the turn" "1" "$TURN_MINE"
check_eq "#1515 with nobody ahead" "0" "$TURN_AHEAD"
check_eq "#1515 and the holder is its own pull request" "7" "$TURN_HEAD_PR"
turn_leave
check_eq "#1515 leaving removes its ticket" "" "$(ls "$MWR_TURN_DIR/acme/widget" 2>/dev/null | grep -E '^[0-9]+(\.head)?$')"

# =================================================================================================
# 2. A live holder ahead: this run waits, and is told who holds it and since when.
# =================================================================================================
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#1515 behind a live holder, it does not hold the turn" "0" "$TURN_MINE"
check_eq "#1515 one pull request ahead of it" "1" "$TURN_AHEAD"
check_eq "#1515 the holder is #9" "9" "$TURN_HEAD_PR"
check_eq "#1515 held since the first look that saw it hold the turn" "1000" "$TURN_HEAD_SINCE"
turn_look 1500 3600
check_eq "#1515 still held later, since the same moment" "1000" "$TURN_HEAD_SINCE"
check_eq "#1515 and still not this run's" "0" "$TURN_MINE"
check_eq "#1515 the live holder's ticket is kept" "1" "$(ls "$MWR_TURN_DIR/acme/widget" | grep -cxE '1')"
# The holder's ticket is named, so a run in line can tell the turn passing from the line standing
# still (claude-config#1697): the same while #9 holds it, another once it has passed.
check_eq "#1697 the holder's ticket is named" "1" "${TURN_HEAD_TICKET:-unset}"
# Its ticket going (its run finished) passes the turn on.
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
turn_look 1600 3600
check_eq "#1515 once the holder leaves, the next in line holds it" "1" "$TURN_MINE"
check_eq "#1697 and the holder's ticket named is now this run's" "$TURN_TICKET" "${TURN_HEAD_TICKET:-unset}"
check_eq "#1515 held from the look that saw it pass" "1600" "$TURN_HEAD_SINCE"

# =================================================================================================
# 3. A holder whose process is gone is passed over at once (L409): a lock file outlives its holder.
# =================================================================================================
reset
other_joins acme/widget 9 900 "$DEAD" "Thu Jan  1 00:00:00 1970" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#1515 a dead holder does not keep the turn" "1" "$TURN_MINE"
check "#1515 saying whose turn was passed over, and why" "#9" "$TURN_SAID"
check "#1515 because its run is no longer running" "no longer running" "$TURN_SAID"
check_eq "#1515 and its ticket is gone" "0" "$(ls "$MWR_TURN_DIR/acme/widget" | grep -cxE '1')"

# A live pid that is not the process that joined (the pid was reused): dead too.
reset
other_joins acme/widget 9 900 "$LIVE" "Thu Jan  1 00:00:00 1970" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#1515 a reused pid is not its holder" "1" "$TURN_MINE"
check "#1515 and is said as no longer running" "no longer running" "$TURN_SAID"

# Control: the same live pid WITH its real start time holds.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#1515 control: pid 1 with its own start time is a live holder" "0" "$TURN_MINE"
check_eq "#1515 control: and nothing was said about passing it over" "" "$TURN_SAID"

# =================================================================================================
# 4. A turn held past its bound is passed on (L523): a stuck pull request must not starve the rest.
# =================================================================================================
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 600
check_eq "#1515 within its bound the holder keeps it" "0" "$TURN_MINE"
turn_look 1599 600
check_eq "#1515 one second short of the bound it still keeps it" "0" "$TURN_MINE"
turn_look 1600 600
check_eq "#1515 at its bound the turn passes to the next in line" "1" "$TURN_MINE"
check "#1515 saying whose turn ran out" "#9" "$TURN_SAID"
check "#1515 and for how long it was held" "ran out after 10m" "$TURN_SAID"
check_eq "#1515 the new holder's time starts now" "1600" "$TURN_HEAD_SINCE"

reset
( TURN_LIMIT=9000; other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" ) >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 600
turn_look 9999 600
check_eq "#5726 a holder whose ticket says how long it may hold keeps the turn past the looker's own bound" "0" "$TURN_MINE"
check_eq "#5726 and the looker is told that limit" "9000" "$TURN_HEAD_LIMIT"
turn_look 10000 600
check_eq "#5726 at the limit on its ticket the turn passes on" "1" "$TURN_MINE"
check "#5726 naming that limit, and where it came from" "past the 150m its own ticket gives it" "$TURN_SAID"
for lim in soon 0 -5 "90 00"; do
  reset
  ( TURN_LIMIT="$lim"; other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" ) >/dev/null
  turn_open acme/widget; turn_join 7 1000
  turn_look 1000 600; turn_look 1600 600
  check_eq "#5726 a limit that is no number of seconds above zero ('$lim') is not read: the looker's bound holds" "1" "$TURN_MINE"
done
reset

# The holder itself is never passed over by its own look, however long it holds: only a run that
# is waiting can take a turn over, so with nobody waiting the holder simply goes on.
reset
turn_open acme/widget; turn_join 7 1000
turn_look 1000 600
turn_look 9000 600
check_eq "#1515 a holder with nobody waiting keeps its turn past the bound" "1" "$TURN_MINE"

# A holder whose ticket a waiter took over finds it gone, and is told so.
reset
turn_open acme/widget; turn_join 7 1000
turn_look 1000 600
rm -f "$MWR_TURN_DIR/acme/widget/$TURN_TICKET" "$MWR_TURN_DIR/acme/widget/$TURN_TICKET.head"
turn_look 1700 600
check_eq "#1515 a run whose ticket was taken over knows it" "1" "$TURN_GONE"
check_eq "#1515 and does not hold the turn" "0" "$TURN_MINE"

# =================================================================================================
# 5. Different repositories never block each other.
# =================================================================================================
reset
other_joins acme/other 9 900 "$LIVE" "$LIVE_START" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#1515 a holder in another repository does not hold this one's turn" "1" "$TURN_MINE"
reset
other_joins Acme/Widget 9 900 "$LIVE" "$LIVE_START" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#1515 the same repository in another case is the same turn" "0" "$TURN_MINE"

# =================================================================================================
# 6. Places are handed out in order and never twice, even after the tickets ahead have gone.
# =================================================================================================
reset
a="$(other_joins acme/widget 9 900 "$LIVE" "$LIVE_START")"
b="$(other_joins acme/widget 8 901 "$LIVE" "$LIVE_START")"
check_eq "#1515 the second place is after the first" "1 2" "$a $b"
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/2"
c="$(other_joins acme/widget 6 902 "$LIVE" "$LIVE_START")"
check_eq "#1515 a number once given is not given again" "3" "$c"

# =================================================================================================
# 7. Claimants racing, each its own process (assume it runs twice). Six processes join at once, and
#    while all six are alive each looks: every place is different and exactly one holds the turn.
#    They are held together by fifos, so nothing here waits on a clock.
# =================================================================================================
reset
fifo_gate_make "$WORKDIR/report" "$WORKDIR/look" "$WORKDIR/done"
exec 4<>"$WORKDIR/report" 5<>"$WORKDIR/look" 6<>"$WORKDIR/done"
N=6
racers=""
for i in 1 2 3 4 5 6; do
  bash -c '
    . "$1"; turn_open acme/widget; turn_join "$2" 1000 || { echo "join-failed" > "$3/report"; exit 1; }
    echo "ticket $TURN_TICKET" > "$3/report"
    read -r _ < "$3/look"
    turn_look 1000 3600
    echo "mine $TURN_MINE $TURN_TICKET" > "$3/report"
    read -r _ < "$3/done"
  ' racer "$LIB" "$i" "$WORKDIR" &
  racers="$racers $!"
done
# The waits on the claimants are bounded by the hang ceiling and name their step (lib/fifo-gate.sh,
# claude-config#5000), so a claimant that never reports fails here rather than at the deadline.
tickets=""
for _ in 1 2 3 4 5 6; do
  fifo_gate_wait 4 "#1515 racing claimants: waiting for six places" || { bad "#1515 racing claimants: not every claimant reported its place"; break; }
  tickets="$tickets ${FIFO_GATE_LINE#ticket }"
done
distinct="$(printf '%s\n' $tickets | sort -u | grep -c .)"
check_eq "#1515 six racing claimants get six different places" "$N" "$distinct"
check_eq "#1515 numbered one to six" "1 2 3 4 5 6" "$(printf '%s\n' $tickets | sort -n | tr '\n' ' ' | sed 's/ $//')"
for _ in 1 2 3 4 5 6; do printf 'go\n' >&5; done
holders=0; holder_ticket=""
for _ in 1 2 3 4 5 6; do
  fifo_gate_wait 4 "#1515 racing claimants: waiting for six looks" || { bad "#1515 racing claimants: not every claimant reported its look"; break; }
  case "$FIFO_GATE_LINE" in "mine 1 "*) holders=$((holders + 1)); holder_ticket="${FIFO_GATE_LINE#mine 1 }" ;; esac
done
check_eq "#1515 exactly one of the six holds the turn" "1" "$holders"
check_eq "#1515 and it is the first place" "1" "$holder_ticket"
for _ in 1 2 3 4 5 6; do printf 'go\n' >&6; done
for p in $racers; do
  fifo_gate_reap "$p" "#1515 racing claimants: waiting for each claimant to end" || bad "#1515 racing claimants: claimant $p did not end cleanly"
done
exec 4>&- 5>&- 6>&-

# =================================================================================================
# 8. A folder that cannot be written says so, rather than reading as a turn held.
# =================================================================================================
reset
: > "$WORKDIR/not-a-folder"
MWR_TURN_DIR="$WORKDIR/not-a-folder" turn_open acme/widget; rc=$?
if [ "$rc" -eq 0 ]; then MWR_TURN_DIR="$WORKDIR/not-a-folder" turn_join 7 1000; rc=$?; fi
check_eq "#1515 a turn folder that cannot be made is a failure" "1" "$rc"
check "#1515 naming where" "$WORKDIR/not-a-folder" "$TURN_ERR"

# =================================================================================================
# 9. Whether a run is still in line for a pull request, asked from outside (claude-config#2403).
# =================================================================================================
# is-it-live asks this of a merge it has waited on past its window: lib/merge-in-line.sh answers
# "running" only on a ticket for that pull request whose run is alive by the same rule the line
# uses, "gone" otherwise, and it only reads, so asking can never pass anybody over.
INLINE="$DIR/lib/merge-in-line.sh"
reset
other_joins acme/widget 41 1000 "$LIVE" "$LIVE_START" >/dev/null
other_joins acme/widget 42 1000 "$DEAD" "Thu Jan  1 00:00:00 1970" >/dev/null
check_eq "#2403 a pull request whose run is alive in line is running" "running" "$(bash "$INLINE" acme/widget 41 2>&1)"
check_eq "#2403 asked in another case, the same line answers" "running" "$(bash "$INLINE" ACME/Widget 41 2>&1)"
check_eq "#2403 one whose run has gone is not" "gone" "$(bash "$INLINE" acme/widget 42 2>&1)"
check_eq "#2403 asking left that dead run's ticket where it was" "2" "$(ls "$MWR_TURN_DIR/acme/widget" | grep -cE '^[0-9]+$')"
check_eq "#2403 one with no ticket at all is not" "gone" "$(bash "$INLINE" acme/widget 43 2>&1)"
check_eq "#2403 nor is one in a repository with no line" "gone" "$(bash "$INLINE" acme/other 41 2>&1)"
out="$(bash "$INLINE" acme/widget 2>&1)"; rc=$?
check_eq "#2403 asked without a pull request it refuses rather than answering" "2" "$rc"
check "#2403 saying how it is used" "usage" "$out"
out="$(bash "$INLINE" acme/widget 4x1 2>&1)"; rc=$?
check_eq "#2403 a pull request that is not a number is refused too" "2" "$rc"
# A line that is there but cannot be read is no answer, never "gone": nothing was read to say so.
: > "$WORKDIR/line-is-a-file"
out="$(MWR_TURN_DIR="$WORKDIR/line-is-a-file" bash "$INLINE" acme/widget 41 2>&1)"; rc=$?
check_eq "#2403 a turn folder that is a file is a failure to ask" "2" "$rc"
check "#2403 naming where it looked" "$WORKDIR/line-is-a-file" "$out"
[[ "$out" != *gone* ]] && ok || bad "#2403 and it never says gone (said: $out)"
# #2466: a ticket that is there but cannot be read could be the asked pull request's, alive, so it
# is no answer either, never skipped on the way to "gone".
reset
other_joins acme/widget 41 1000 "$LIVE" "$LIVE_START" >/dev/null
locked=""
for t in "$MWR_TURN_DIR/acme/widget"/*; do
  case "${t##*/}" in ''|*[!0-9]*) ;; *) locked="${t##*/}"; break ;; esac
done
if [ -z "$locked" ]; then
  bad "#2466 the line should hold a ticket to make unreadable"
else
  chmod 000 "$MWR_TURN_DIR/acme/widget/$locked"
  if [ -r "$MWR_TURN_DIR/acme/widget/$locked" ]; then
    echo "SUITE-PART-UNMEASURED #2466 an unreadable ticket: this user can read a mode 000 file"
  else
    out="$(bash "$INLINE" acme/widget 41 2>&1)"; rc=$?
    check_eq "#2466 a ticket that cannot be read is a failure to ask" "2" "$rc"
    check "#2466 naming the ticket" "ticket $locked" "$out"
    [[ "$out" != *gone* ]] && ok || bad "#2466 and it never says gone (said: $out)"
  fi
  chmod 600 "$MWR_TURN_DIR/acme/widget/$locked"
fi

# =================================================================================================
# 10. The front of the line (claude-config#2474). On 2026-11-08 #2471 made the sync suite cheaper,
#     which the five pull requests ahead of it needed to pass CI, and it was moved forward by hand by
#     stopping all five helpers. A run joining with "first" goes ahead of every run still waiting,
#     never ahead of the one holding the turn, and runs joining with "first" keep their own order.
# =================================================================================================
# (other_joins_first, observer_looks and waiter_looks are defined beside other_joins, above.)
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null   # ticket 1, holding the turn
observer_looks 900 >/dev/null
other_joins acme/widget 8 950 "$LIVE" "$LIVE_START" >/dev/null   # ticket 2, waiting
turn_open acme/widget; turn_join 7 1000 first; rc=$?
check_eq "#2474 a run takes a place at the front" "0" "$rc"
check_eq "#2474 with the next number, like any other" "3" "$TURN_TICKET"
turn_look 1000 3600
check_eq "#2474 it never takes the turn from the run holding it" "0" "$TURN_MINE"
check_eq "#2474 which is still #9's" "9" "$TURN_HEAD_PR"
check_eq "#2474 only the holder is ahead of it" "1" "$TURN_AHEAD"
check_eq "#2474 and it knows it went ahead of one run waiting" "1" "$TURN_OVERTOOK"
out="$(waiter_looks 2 1000 1010)"
check "#2474 the run it passed is told who went ahead of it" "#7 went to the front of the line" "$(sed -n 1p <<<"$out")"
check "#2474 and why" "--first" "$(sed -n 1p <<<"$out")"
check "#2474 the run it passed now has two ahead of it" "ahead[2]" "$(sed -n 1p <<<"$out")"
check_eq "#2474 and is told once, not at every look" "said[] ahead[2] head[9]" "$(sed -n 2p <<<"$out")"
# The holder leaves: the turn goes to the front of the line, not to the lowest number.
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
turn_look 1100 3600
check_eq "#2474 once the holder leaves, the run at the front holds the turn" "1" "$TURN_MINE"
check "#2474 and the run it passed waits for it" "head[7]" "$(waiter_looks 2 1100)"
# Control: without "first", the same arrival waits behind both, as before.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null
observer_looks 900 >/dev/null
other_joins acme/widget 8 950 "$LIVE" "$LIVE_START" >/dev/null
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#2474 control: a run joining without first has both ahead of it" "2" "$TURN_AHEAD"
check_eq "#2474 control: and went ahead of nobody" "0" "$TURN_OVERTOOK"
check "#2474 control: the waiter is told nothing about it" "said[] ahead[1]" "$(waiter_looks 2 1000)"

# Two at the front keep their order between themselves, both ahead of the run waiting.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null          # 1, holding
observer_looks 900 >/dev/null
other_joins acme/widget 8 950 "$LIVE" "$LIVE_START" >/dev/null          # 2, waiting
other_joins_first acme/widget 5 960 "$LIVE" "$LIVE_START" >/dev/null    # 3, at the front
turn_open acme/widget; turn_join 7 1000 first                            # 4, at the front after #5
turn_look 1000 3600
check_eq "#2474 the second run at the front has the holder and the first one ahead of it" "2" "$TURN_AHEAD"
check_eq "#2474 so the first run at the front keeps its place" "9" "$TURN_HEAD_PR"
check_not "#2474 and it is not told #5 went ahead of it, since #5 was there first" "#5 went to the front" "$TURN_SAID"
check "#2474 the run waiting is behind both" "ahead[3]" "$(waiter_looks 2 1000)"
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
turn_look 1100 3600
check_eq "#2474 when the holder leaves, the earlier run at the front holds it" "5" "$TURN_HEAD_PR"
check_eq "#2474 not the later one" "0" "$TURN_MINE"

# A held turn is never taken by a run at the front, even one whose number is lower than the holder's.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null          # 1
other_joins_first acme/widget 5 905 "$LIVE" "$LIVE_START" >/dev/null    # 2, at the front, holds it
observer_looks 905 >/dev/null
turn_open acme/widget; turn_join 7 1000 first                            # 3
turn_look 1000 3600
check_eq "#2474 a run at the front waits for the run at the front that holds the turn" "5" "$TURN_HEAD_PR"
check_eq "#2474 and goes ahead of the waiting run, not the holder" "1" "$TURN_AHEAD"

# A run of a helper started before the front of line existed reads the line in number order, so a
# run at the front never goes ahead of its ticket (one with no "order 2" line): if it did, once the
# holder left, both would decide the turn was theirs and update or merge at once.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null          # 1, holding
observer_looks 900 >/dev/null
t2="$(other_joins acme/widget 8 950 "$LIVE" "$LIVE_START")"             # 2, an older helper's ticket
grep -v '^order ' "$MWR_TURN_DIR/acme/widget/$t2" > "$WORKDIR/old-ticket" && mv "$WORKDIR/old-ticket" "$MWR_TURN_DIR/acme/widget/$t2"
other_joins acme/widget 6 960 "$LIVE" "$LIVE_START" >/dev/null          # 3, a current helper's ticket
turn_open acme/widget; turn_join 7 1000 first                            # 4
turn_look 1000 3600
check_eq "#2474 a run at the front stays behind an older helper's ticket, passing only the current one" "2" "$TURN_AHEAD"
check_eq "#2474 so it went ahead of one run, not two" "1" "$TURN_OVERTOOK"
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
turn_look 1100 3600
check_eq "#2474 when the holder leaves, the older helper's run holds the turn, as it believes it does" "8" "$TURN_HEAD_PR"
check_eq "#2474 and the run at the front does not" "0" "$TURN_MINE"
check "#2474 a ticket this version writes says it reads the front of the line" "order 2" "$(cat "$MWR_TURN_DIR/acme/widget/$TURN_TICKET")"

# Failure paths: an unknown way of joining is refused, never taken as "first" or as an ordinary place.
reset
turn_open acme/widget; turn_join 7 1000 frist; rc=$?
check_eq "#2474 an unknown way of joining is refused" "1" "$rc"
check "#2474 naming what it was given" "frist" "$TURN_ERR"
check_eq "#2474 and no place is taken" "" "$(ls "$MWR_TURN_DIR/acme/widget" 2>/dev/null | grep -E '^[0-9]+$')"
# A ticket whose front of line mark cannot be read is not honoured, and every run it would have
# passed says so, once.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null          # 1, holding
observer_looks 900 >/dev/null
turn_open acme/widget; turn_join 7 950                                   # 2, waiting
t3="$(other_joins acme/widget 5 960 "$LIVE" "$LIVE_START")"
printf 'first maybe\n' >> "$MWR_TURN_DIR/acme/widget/$t3"
turn_look 1000 3600
check_eq "#2474 an unreadable front of line mark does not put #5 ahead" "1" "$TURN_AHEAD"
check "#2474 it is said that the mark was ignored" "#5's place at the front of the line was ignored" "$TURN_SAID"
turn_look 1010 3600
check_eq "#2474 and said once, not at every look" "" "$TURN_SAID"

# =================================================================================================
# 11. A live run is judged alive whatever time zone wrote or reads its ticket (claude-config#2828).
#     ps prints a start time in the reading process's time zone and language, so a run started
#     under TZ=UTC0 and read under another zone looked like a reused pid: its ticket was removed and
#     it lost its place in line. Each ticket now also carries its start in one fixed form (startc),
#     read the same way by every reader. Asia/Tokyo and UTC0 differ on every host, CI included.
# =================================================================================================
# The fault the fixture must be able to see (L1): a ticket with only the zone dependent start, as a
# helper before this version writes, is judged dead by a reader in another zone.
reset
other_joins acme/widget 9 900 "$LIVE" "$(turn__trim "$(TZ=UTC0 ps -o lstart= -p "$LIVE")")" >/dev/null
said="$( export TZ=Asia/Tokyo; TURN_TICKET=""; turn_open acme/widget; turn_look 1000 3600; printf '%s' "$TURN_SAID" )"
check "#2828 (control) an old ticket written in UTC0 and read in Tokyo is judged dead" "no longer running" "$said"
# The fix: a ticket this version writes for a run it reads itself carries the fixed form, and a
# reader in another zone finds the run alive and leaves its place alone.
reset
( export TZ=UTC0; TURN_PID="$LIVE"; TURN_PID_START=""; turn_open acme/widget && turn_join 9 900 ) >/dev/null
check "#2828 a ticket says when its run started in the fixed form" "startc " "$(cat "$MWR_TURN_DIR/acme/widget/1")"
said="$( export TZ=Asia/Tokyo; TURN_TICKET=""; turn_open acme/widget; turn_look 1000 3600; printf '%s|%s' "$TURN_SAID" "$TURN_HEAD_PR" )"
check_eq "#2828 a live run written in UTC0 and read in Tokyo keeps the turn, and nothing is said" "|9" "$said"
check_eq "#2828 and its ticket is still there" "1" "$(ls "$MWR_TURN_DIR/acme/widget" | grep -cxE '1')"
# A reused pid is still caught through the fixed form: the same live pid with another start.
reset
( TURN_PID="$LIVE"; TURN_PID_START=""; turn_open acme/widget && turn_join 9 900 ) >/dev/null
sed -e 's/^startc .*/startc Thu Jan  1 00:00:00 1970/' "$MWR_TURN_DIR/acme/widget/1" > "$WORKDIR/t1" && mv "$WORKDIR/t1" "$MWR_TURN_DIR/acme/widget/1"
turn_open acme/widget; turn_join 7 1000
turn_look 1000 3600
check_eq "#2828 a live pid whose fixed form start differs is not its holder" "1" "$TURN_MINE"
check "#2828 and is said as no longer running" "no longer running" "$TURN_SAID"
# A start given by the caller is not paired with a fixed form read from the pid: tests and helpers
# that name a start (a reused pid among them) are judged by that start alone, as before.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null
check_not "#2828 a ticket whose start the caller named carries no fixed form of its own" "startc " "$(cat "$MWR_TURN_DIR/acme/widget/1")"

# =================================================================================================
# 12. A run whose place was removed while it waited takes the same place back (claude-config#2828),
#     so it is still served in the order it arrived. Joining again at the back put every run that
#     arrived after it ahead of it.
# =================================================================================================
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null           # 1, holding
observer_looks 900 >/dev/null
turn_open acme/widget; turn_join 7 1000                                  # 2, this run
other_joins acme/widget 5 1001 "$LIVE" "$LIVE_START" >/dev/null          # 3, arrived after it
rm -f "$MWR_TURN_DIR/acme/widget/2"
turn_look 1002 3600
check_eq "#2828 fixture: a run whose ticket was removed finds it gone" "1" "$TURN_GONE"
turn_retake 7 1000; rc=$?
check_eq "#2828 the run takes its place back" "0" "$rc"
check_eq "#2828 under the same number it arrived with" "2" "$TURN_TICKET"
check "#2828 the place keeps when the run first joined" "joined 1000" "$(cat "$MWR_TURN_DIR/acme/widget/2")"
turn_look 1003 3600
check_eq "#2828 back in its place, only the holder is ahead of it" "1|" "$TURN_AHEAD|$TURN_GONE"
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
turn_look 1004 3600
check_eq "#2828 when the holder leaves, the turn is this run's, not the run that arrived after it" "1" "$TURN_MINE"
# Failure paths: a place somebody else now holds is never taken over, and a run that never had a
# place has none to take back. Each says why.
reset
turn_open acme/widget; turn_join 7 1000
rm -f "$MWR_TURN_DIR/acme/widget/1"
printf 'pr 4\npid %s\nstart %s\njoined 1001\norder 2\n' "$LIVE" "$LIVE_START" > "$MWR_TURN_DIR/acme/widget/1"
turn_retake 7 1000; rc=$?
check_eq "#2828 a place now holding another run's ticket is not taken back" "1" "$rc"
check "#2828 and the refusal says the place is taken" "is taken" "$TURN_ERR"
check "#2828 and the other run's ticket is untouched" "pr 4" "$(cat "$MWR_TURN_DIR/acme/widget/1")"
TURN_TICKET=""
turn_retake 7 1000; rc=$?
check_eq "#2828 a run that never had a place has none to take back" "1" "$rc"
check "#2828 and says so" "no place in line" "$TURN_ERR"

# No file that sources merge-turn.sh defines a function of the same name (#2835). bash keeps the
# last definition, so a caller's own function silently replaces the queue's for every reader in that
# process: the slot's first shared movement check was named after a function merge-when-ready.sh
# already had, which calls back into the check, and the helper's suite hung at its wall clock.
_mt_funcs="$(sed -n 's/^\([a-z_][a-z0-9_]*\)().*/\1/p' "$DIR/lib/merge-turn.sh" | sort -u)"
_mt_clash=""
for _mt_f in $(grep -rl -e 'merge-turn\.sh' "$DIR/lib" "$DIR"/*.sh 2>/dev/null | grep -v -e '/lib/merge-turn\.sh$' -e '/test-'); do
  for _mt_n in $_mt_funcs; do
    grep -q "^${_mt_n}()" "$_mt_f" && _mt_clash="$_mt_clash ${_mt_f##*/}:$_mt_n"
  done
done
check_eq "#2835 no file sourcing merge-turn.sh redefines one of its functions" "" "$_mt_clash"
case $'\n'"$_mt_funcs"$'\n' in *$'\n'turn_look$'\n'*) _mt_read=yes ;; *) _mt_read=no ;; esac
check_eq "#2835 (fixture) the scan read merge-turn.sh's functions" "yes" "$_mt_read"

# turn_line_moved: the ONE answer to whether the line moved between two looks, read by the merge helper's
# time in line (#1697) and the full suite slot's wait (#2835), so the two can never disagree on it.
# It moved when the turn passed to another ticket, or fewer tickets are ahead of this run.
reset
other_joins acme/widget 9 900 "$LIVE" "$LIVE_START" >/dev/null           # 1, holding
other_joins acme/widget 5 900 "$LIVE" "$LIVE_START" >/dev/null           # 2, waiting ahead
turn_open acme/widget; turn_join 7 1000                                  # 3, this run
turn_look 1000 3600
seen_head="$TURN_HEAD_TICKET"; seen_ahead="$TURN_AHEAD"
check_eq "turn_line_moved fixture: two runs ahead, the first holding" "1|2" "$seen_head|$seen_ahead"
turn_line_moved "" 0; rc=$?
check_eq "turn_line_moved: with no earlier look there is nothing to compare, so no movement" "1" "$rc"
turn_line_moved "$seen_head" "$seen_ahead"; rc=$?
check_eq "turn_line_moved: the same holder and the same count ahead is the line standing still" "1" "$rc"
other_joins acme/widget 4 1001 "$LIVE" "$LIVE_START" >/dev/null          # 4, behind this run
turn_look 1001 3600
turn_line_moved "$seen_head" "$seen_ahead"; rc=$?
check_eq "turn_line_moved: a run joining behind is not movement" "1" "$rc"
rm -f "$MWR_TURN_DIR/acme/widget/2"
turn_look 1002 3600
turn_line_moved "$seen_head" "$seen_ahead"; rc=$?
check_eq "turn_line_moved: a run waiting ahead leaving is movement" "0" "$rc"
seen_head="$TURN_HEAD_TICKET"; seen_ahead="$TURN_AHEAD"
rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
turn_look 1003 3600
turn_line_moved "$seen_head" "$seen_ahead"; rc=$?
check_eq "turn_line_moved: the turn passing is movement" "0" "$rc"
check_eq "turn_line_moved fixture: and the turn is now this run's" "1" "$TURN_MINE"

# turn_line: every ticket, held or waiting, for a reader outside the line (claude-config#4676). A
# ticket holds only while its mark names its own pid; a mark left by an earlier ticket naming
# another pid does not make it hold, and the reader writes nothing.
reset
other_joins acme/widget 1 1000 "$LIVE" "$LIVE_START" >/dev/null
other_joins acme/widget 2 1001 "$DEAD" "gone" >/dev/null
other_joins acme/widget 3 1002 "$LIVE" "$LIVE_START" >/dev/null
check_eq "turn_line: before anyone looks, no ticket holds, and a dead run's ticket is listed too" "waits $LIVE 1000|waits $DEAD 1001|waits $LIVE 1002" \
  "$( ( turn_open acme/widget; turn_line ) | paste -sd '|' - )"
observer_looks 1003 >/dev/null
printf '1000 %s\n' "$DEAD" > "$MWR_TURN_DIR/acme/widget/3.head"
check_eq "turn_line: the ticket a look marked holds, and a mark naming another pid holds nothing" \
  "held $LIVE 1000|waits $LIVE 1002" "$( ( turn_open acme/widget; turn_line ) | paste -sd '|' - )"
check_eq "turn_line fixture: the look passed over the dead run's ticket" "" "$(ls "$MWR_TURN_DIR/acme/widget" | grep -x 2)"
printf 'pr 4\npid 77\n' > "$MWR_TURN_DIR/acme/widget/4"
before="$(ls -l "$MWR_TURN_DIR/acme/widget" | sort)"
check_eq "turn_line: a field left empty is written -, so every line keeps three words" \
  "held $LIVE 1000|waits $LIVE 1002|waits 77 -" "$( ( turn_open acme/widget; turn_line ) | paste -sd '|' - )"
check_eq "turn_line: reading the line changes nothing in it" "$before" "$(ls -l "$MWR_TURN_DIR/acme/widget" | sort)"

# THE HOLDER'S HINT (claude-config#4772). The holder writes the head it has brought up to date with
# the base beside its ticket, so the run next in line can start testing ahead at once, from the queue
# on this Mac, rather than at its next look at GitHub. The hint is removed on every path that
# removes its ticket, so a hint never outlives the ticket it belongs to.
reset
turn_open acme/widget; turn_join 7 1000 >/dev/null
turn_hint_write 1111111111111111111111111111111111111111
check_eq "#4772 the holder's hint is read back by its ticket" "1111111111111111111111111111111111111111" "$(turn_hint_read "$TURN_TICKET")"
check_eq "#4772 a ticket with no hint reads as none" "" "$(turn_hint_read 99)"
turn_hint_write 2222222222222222222222222222222222222222
check_eq "#4772 a newer head replaces the hint" "2222222222222222222222222222222222222222" "$(turn_hint_read "$TURN_TICKET")"
check_eq "#4772 the hint is not a ticket in the line" "$TURN_TICKET" "$(turn_tickets | paste -sd ' ' -)"
hint_ticket="$TURN_TICKET"
turn_leave
check_eq "#4772 leaving removes the hint with the ticket" "no" "$([ -e "$MWR_TURN_DIR/acme/widget/$hint_ticket.updated" ] && echo yes || echo no)"
# A dead holder's ticket is passed over, and its hint goes with it.
reset
t_dead="$(other_joins acme/widget 1 1000 "$DEAD" gone)"
printf '3333333333333333333333333333333333333333\n' > "$MWR_TURN_DIR/acme/widget/$t_dead.updated"
observer_looks 1001 >/dev/null
check_eq "#4772 a dead run's hint is removed with its ticket" "no" "$([ -e "$MWR_TURN_DIR/acme/widget/$t_dead.updated" ] && echo yes || echo no)"
# A holder past its bound is passed over by a waiter, and its hint goes with it.
reset
t_old="$(other_joins acme/widget 1 1000 "$LIVE" "$LIVE_START")"
printf '4444444444444444444444444444444444444444\n' > "$MWR_TURN_DIR/acme/widget/$t_old.updated"
t_wait="$(other_joins acme/widget 2 1001 "$LIVE" "$LIVE_START")"
waiter_looks "$t_wait" 1002 9000 >/dev/null
check_eq "#4772 a holder passed over for its bound loses its hint with its ticket" "no" "$([ -e "$MWR_TURN_DIR/acme/widget/$t_old.updated" ] && echo yes || echo no)"
# A hint that is not a commit is read as none.
printf 'not a commit\n' > "$MWR_TURN_DIR/acme/widget/$t_wait.updated"
check_eq "#4772 a hint that is not a commit reads as none" "" "$(turn_hint_read "$t_wait")"

reset
turn_open acme/widget; turn_join 7 1000; turn_look 1000 3600
t_wait="$(other_joins acme/widget 8 1001 "$LIVE" "$LIVE_START")"
turn_holding; check_eq "#5948 the run holding the turn reads that it does" "0" "$?"
turn_restart 4000
check_eq "#5948 its hour starts again when it says so" "4000 $$" "$(cat "$MWR_TURN_DIR/acme/widget/$TURN_TICKET.head")"
out="$(waiter_looks "$t_wait" 7599)"
check "#5948 so a waiter does not pass it over an hour after it first held it" "said[] ahead[1] head[7]" "$out"
out="$(waiter_looks "$t_wait" 7600)"
check "#5948 but does an hour after it started again" "#7's turn ran out after 60m" "$out"
turn_holding; check_eq "#5948 a run passed over reads that it no longer holds it" "1" "$?"
check_eq "#5948 and leaves no record of when it first held it" "" "$(ls "$MWR_TURN_DIR/acme/widget" | grep '\.held$')"
turn_restart 7601
check_eq "#5948 and starts nothing again" "no" "$([ -e "$MWR_TURN_DIR/acme/widget/$TURN_TICKET.head" ] && echo yes || echo no)"
reset
turn_open acme/widget; turn_join 7 1000; turn_look 1000 3600
turn_look 1500 3600; check_eq "#5948 a holder whose hour never started again has held it since it first did" "1000 1000" "${TURN_HEAD_HELD:-} $TURN_HEAD_SINCE"
turn_restart 2000; turn_restart 4000; turn_look 4500 3600
check_eq "#5948 one whose hour started again is still read as holding it from when it first did, apart from that hour" "1000 4000" "${TURN_HEAD_HELD:-} $TURN_HEAD_SINCE"
turn_leave
check_eq "#5948 leaving takes that record with it" "" "$(ls "$MWR_TURN_DIR/acme/widget" | grep '\.held$')"
reset
t_old="$(other_joins acme/widget 8 1000 "$LIVE" "$LIVE_START")"
turn_open acme/widget; turn_join 7 1001; turn_look 1002 3600
turn_holding; check_eq "#5948 a run waiting in line does not hold it" "1" "$?"
turn_restart 2000
check_eq "#5948 and cannot start the holder's hour again" "1002 $LIVE" "$(cat "$MWR_TURN_DIR/acme/widget/$t_old.head")"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
