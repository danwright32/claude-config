#!/usr/bin/env bash
set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"
. "$DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
input="$(cat 2>/dev/null || true)"
. "$DIR/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"
. "$DIR/lib/free-space-answer.sh" 2>/dev/null \
  || hook_allow_notice "LOW DISK WARNING DID NOT RUN: lib/free-space-answer.sh is missing beside free-space-nudge.sh, so the free space was not checked."

fs_setup "$DIR" || exit 0
fs_measure
case "$verdict" in 0|5) fs_recovered "$input" ;; esac
[ "$verdict" -eq 0 ] && exit 0
session="$(fs_session "$input")"
fs_level
fs_told "$session" && exit 0
fs_tell "$session"

# 5 is swap nearly full on a disk with room (claude-config#2559): memory, not files. The check's own
# answer names the holders and the restart that gives it back; clearing Xcode caches or the disk-full
# skill would free none of it, so neither is offered.
if [ "$verdict" -eq 5 ]; then
  echo "$answer"
  exit 0
fi

# The remedy is named, and it is a skill rather than a sequence written out here, because the
# sequence is long, it has to be ready before the disk is full, and a message is not where it can
# live (L111: name an action that changes the state they are stuck in).
echo "$answer"
# Xcode's build caches whose project folder is gone (claude-config#1369): the one leak that is
# measured rather than suspected, since every agent worktree starts a cache of its own and nothing
# removes it. Which folders those are is decided by derived-data-sweep.sh, the one copy of the orphan
# rule (L370). Asked only here, once the notice is going to be said, never on every prompt.
#
# CLEARED ON ITS OWN, by Dan's decision on #1369 (2026-10-20, L9): when this warning fires it starts
# the sweep, which deletes only orphans nothing has written to in the last hour or is building with,
# and keeps every cache whose project is still on disk, on a volume that is not mounted, or that no
# info.plist attributes. It never deletes in this hook's own time: `--start` takes the sweep's lock
# and hands the work to a detached process in a session of its own, so the hook returns at once and
# its 10 second timeout can neither wait on the deletion nor kill it (L235, L240). A warning while a
# sweep runs starts no second one. What the last sweep did, freed, failed or died partway, is read
# back with `--last` the next time this speaks (L13, L98).
#
# FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0 turns the deletion off for one Mac; this then falls back to
# the count and the commands (`--summary`). Any value but 0 or 1 is said and treated as off, so a
# switch nobody can read never deletes (L50). Off is said every time this speaks, so it is never a
# suppression nobody can find (L523).
#
# The whole Xcode step is bounded, by FREE_SPACE_DERIVED_DATA_SECONDS (default 6), shared by its
# calls rather than given to each, and 0 turns the step off. The count reads each folder's info.plist and forks a reader per folder, and a
# hook killed at its 10 second timeout would lose the free space warning with it (both are settings,
# not measurements). The call runs in a process group of its own and the WHOLE group is killed when
# the bound runs out: killing only the sweep left its children (du, the plist reader) holding this
# capture open until they finished, which the suite caught as a 1 second bound taking 5 (L235,
# L321). A call stopped by it says so rather than saying nothing (L98).
SWEEP="${FREE_SPACE_DERIVED_DATA_SWEEP:-$DIR/derived-data-sweep.sh}"
SWEEP_SECONDS="${FREE_SPACE_DERIVED_DATA_SECONDS:-6}"
case "$SWEEP_SECONDS" in ''|*[!0-9]*) SWEEP_SECONDS=6 ;; esac
AUTO_DELETE="${FREE_SPACE_DERIVED_DATA_AUTO_DELETE-1}"
LIST_CMD="bash ~/.claude/hooks/derived-data-sweep.sh"

# The bound, and the process group kill that makes it hold, live in lib/bounded-run.sh, the one copy
# this and check-free-space.sh's `top` share (claude-config#1770). Missing, the step says so and runs
# nothing, rather than running unbounded.
. "$DIR/lib/bounded-run.sh" 2>/dev/null || bounded_run() { BOUNDED_OUT="lib/bounded-run.sh is missing, so nothing was run"; BOUNDED_RC=127; }
bounded_sweep() {   # bounded_sweep <seconds> <args...> -> sets SWEEP_OUT and SWEEP_RC (124 when the bound ran out)
  local seconds="$1"; shift
  bounded_run "$seconds" bash "$SWEEP" "$@"
  SWEEP_OUT="$BOUNDED_OUT"; SWEEP_RC="$BOUNDED_RC"
}

# Claude Code's own share of the disk (claude-config#3235, Dan's question 2 on it). claude-share.sh
# --warn says the last figure that finished, in GB with its share of the space in use and its age
# (or that the last measure failed or died, or that none has finished yet), and starts the next one
# detached, never waiting on it: measuring took 5 to 30 seconds on the personal MacBook on 2026-12-05,
# against this hook's 10. Two never run at once. It normally answers in well under a second, and is
# bounded by FREE_SPACE_CLAUDE_SHARE_SECONDS (default 1, 0 turns it off). The seconds it used come
# off the Xcode step's bound below, so the hook's worst case is what it was before this step.
SHARE="${FREE_SPACE_CLAUDE_SHARE:-$DIR/claude-share.sh}"
SHARE_SECONDS="${FREE_SPACE_CLAUDE_SHARE_SECONDS:-1}"
case "$SHARE_SECONDS" in ''|*[!0-9]*) SHARE_SECONDS=1 ;; esac
if [ -f "$SHARE" ] && [ "$SHARE_SECONDS" -gt 0 ]; then
  share_start="$(date +%s)"
  bounded_run "$SHARE_SECONDS" bash "$SHARE" --warn
  if [ "$BOUNDED_RC" -eq 124 ]; then
    echo "Measuring Claude Code's own files did not answer within ${SHARE_SECONDS}s, so Claude Code's share of the disk is not known here. To see the last figure: bash ~/.claude/hooks/claude-share.sh --last"
  elif [ -n "$BOUNDED_OUT" ]; then
    printf '%s\n' "$BOUNDED_OUT"
  fi
  # Never below one second for a step that is on: 0 would turn it off without a word.
  if [ "$SWEEP_SECONDS" -gt 0 ]; then
    SWEEP_SECONDS=$(( SWEEP_SECONDS - ($(date +%s) - share_start) ))
    [ "$SWEEP_SECONDS" -ge 1 ] || SWEEP_SECONDS=1
  fi
fi

summary() {
  bounded_sweep "$SWEEP_SECONDS" --summary
  if [ "$SWEEP_RC" -eq 124 ]; then
    echo "Counting Xcode build caches whose project folder is gone did not finish within ${SWEEP_SECONDS}s, so how many there are is not known here. To list them: $LIST_CMD"
  elif [ -n "$SWEEP_OUT" ]; then
    printf '%s\n' "$SWEEP_OUT"
  fi
}

# 0 turns the step off. perl's `alarm 0` would cancel the bound instead, leaving it unbounded.
if [ -f "$SWEEP" ] && [ "$SWEEP_SECONDS" -gt 0 ]; then
  case "$AUTO_DELETE" in
    1)
      # ONE budget for the whole step, never one per call: two calls each given the full bound would
      # add up to twice it, 12 seconds at the default, past the hook's 10 second timeout (all three are
      # settings, not measurements). --start gets only what --last left, and none left means it is not
      # tried, which is said.
      step_start="$(date +%s)"
      bounded_sweep "$SWEEP_SECONDS" --last
      if [ "$SWEEP_RC" -eq 124 ]; then
        echo "Reading what the last automatic sweep of Xcode build caches did did not answer within ${SWEEP_SECONDS}s, so it is not known here. To see it: $LIST_CMD --last"
      elif [ -n "$SWEEP_OUT" ]; then
        printf '%s\n' "$SWEEP_OUT"
      fi
      left=$(( SWEEP_SECONDS - ($(date +%s) - step_start) ))
      if [ "$left" -gt 0 ]; then
        bounded_sweep "$left" --start
      else
        SWEEP_RC=-1
      fi
      case "$SWEEP_RC" in
        -1) echo "Reading the last sweep's record used all ${SWEEP_SECONDS}s this warning allows, so no time was left to start a new sweep of Xcode build caches; the next warning tries again. To list them: $LIST_CMD" ;;
        0)
          echo "Started clearing Xcode build caches whose project folder is gone, in the background. It deletes only those nothing has written to in the last hour or is building with, and keeps any whose project is still on disk or on a drive that is not mounted. The next warning says what it freed, and so does: $LIST_CMD --last"
          echo "To stop this deleting on its own on this Mac, set FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0 (the README's section on Xcode build caches says where)." ;;
        75) echo "A sweep of Xcode build caches whose project folder is gone is already running, so this warning did not start another. The next warning says what it freed." ;;
        3) ;;   # no DerivedData on this Mac: nothing to sweep and nothing to say
        124) echo "Starting the automatic sweep of Xcode build caches did not answer within ${SWEEP_SECONDS}s, so whether it started is not known. To see: $LIST_CMD --last" ;;
        *) echo "The automatic sweep of Xcode build caches could not be started (it exited $SWEEP_RC)${SWEEP_OUT:+: $SWEEP_OUT}. To list them: $LIST_CMD" ;;
      esac ;;
    0)
      echo "Automatic deletion of orphaned Xcode build caches is off on this Mac (FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0)."
      summary ;;
    *)
      echo "FREE_SPACE_DERIVED_DATA_AUTO_DELETE is set to '$AUTO_DELETE', which is neither 0 nor 1, so automatic deletion of orphaned Xcode build caches is off on this Mac."
      summary ;;
  esac
fi
echo "What to do about it is the disk-full skill, which holds the measured triage sequence. It takes readings before it names anything, because a static size cannot say what is filling the disk."
exit 0
