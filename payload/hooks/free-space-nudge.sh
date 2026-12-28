#!/usr/bin/env bash
#
# free-space-nudge.sh: put check-free-space.sh on a real event (claude-config#363).
#
# A check nothing invokes fires only when somebody types the command, which for this one is the
# occasion it adds nothing: a person typing it already suspects the disk. Built is not wired (L3).
# The failure it exists to catch is silent by nature, and on 2026-09-10 the first sign of a full
# disk inside Claude Code was an unrelated hook failing on a temp file it could not create.
#
# So it runs on UserPromptSubmit, the same shape project-list-nudge.sh and rule-files-changed.sh
# use for the same reason (L175): there is no event inside the program for "the disk filled up",
# so a prompt is the thing to hang it on.
#
# The verdict comes from check-free-space.sh rather than being worked out again here, so there is
# one implementation of the question and no second one to drift beside it (L107). This file decides
# only WHEN to speak.
#
# ONE notice per distinct answer per session, and "distinct" is the verdict plus how much is left,
# rounded down to the nearest 5 GB. That is deliberate on both sides. A notice on every prompt is
# the noise the warning exists to escape, and would teach a reader to skip it (L36). But a disk
# that goes on falling is not the same answer as one that has stopped, and going quiet about it
# would leave the most urgent case saying least (L152). So it is quiet while nothing changes, and
# speaks again for every further 5 GB lost. A new session hears it too: that session has been told
# nothing and loaded nothing. And a session that saw the disk or swap recover hears the warning
# again if it comes back (claude-config#2635): the healthy answer clears what it was last told.
#
# It NEVER blocks the prompt. A UserPromptSubmit hook exiting non-zero stops the turn, and a
# filling disk is something to mention, not a reason to refuse to work (L54). Every path exits 0.
#
# Environment:
#   FREE_SPACE_*                 passed straight through to the check, which owns all of them
#   FREE_SPACE_NUDGE_STATE_DIR   where the per session record is kept (default TMPDIR). A
#                                DIRECTORY, so two sessions at once each get their own and neither
#                                is told about the other's answer.
set -uo pipefail

input="$(cat 2>/dev/null || true)"
# Cleaned by the shared reader when it loads: a lone surrogate escape anywhere in the payload
# (an emoji cut in half is enough) makes jq read none of it (claude-config#1944). Without the
# library the payload is read as it came, as before.
case "${BASH_SOURCE[0]}" in */*) _ps_dir="${BASH_SOURCE[0]%/*}" ;; *) _ps_dir=. ;; esac
. "$_ps_dir/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"
CHECK="$DIR/check-free-space.sh"
[ -f "$CHECK" ] || exit 0

# The answer, and its exit code, which is what separates the outcomes. Judged by the CODE and
# never by a line of the output (L184).
answer="$(bash "$CHECK" 2>&1)"; verdict=$?

STATE_DIR="${FREE_SPACE_NUDGE_STATE_DIR:-${TMPDIR:-/tmp}/claude-free-space-nudge}"

# 0 is measured, and there is room. Nothing to say, but the recovery is remembered: a warning is
# said once each time the state changes, so swap or the disk that recovers and then fills again is
# said again in the same session (claude-config#2635, as #2559 asked). Forgetting what this session
# was last told is what makes the next warning new. This runs on every prompt, so it stays in bash:
# the session id is matched from the payload here rather than parsed by python as below, and a
# payload this cannot match changes nothing, which is only the old behaviour of staying quiet. The
# match is asked again under LC_ALL=C when it fails, since in the session locale a byte that is not
# UTF-8 hides every word after it (claude-config#1885); the same line as every other hook's copy.
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }
if [ "$verdict" -eq 0 ]; then
  if payload_match "$input" '"session_id"[[:space:]]*:[[:space:]]*"([^"]+)"'; then
    healthy_session="${BASH_REMATCH[1]//[^A-Za-z0-9]/_}"
    [ -f "$STATE_DIR/$healthy_session" ] && rm -f "$STATE_DIR/$healthy_session" 2>/dev/null
  fi
  exit 0
fi

session="$(printf '%s' "$input" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    d = {}
print(d.get("session_id") or d.get("transcript_path") or "")
' 2>/dev/null || true)"
[ -n "$session" ] || session="no-session"
session="$(printf '%s' "$session" | tr -c 'A-Za-z0-9' '_')"

mkdir -p "$STATE_DIR" 2>/dev/null || true
STATE="$STATE_DIR/$session"

# What counts as the same answer. The GB figure is taken from the check's own sentence rather than
# measured again here, so the two cannot disagree about what was reported (L70). A verdict carrying
# no figure (the check could not measure) keys on the verdict alone, which is right: there is one
# such answer and repeating it every prompt would say nothing new.
# Pure shell rather than a pipeline into `head`. A short circuiting consumer kills its producer,
# and under pipefail that is a failure that never happened, which this repo tracks as a hazard of
# its own (L183). There is nothing to pipe here anyway: the figure is the word before the phrase.
# The check words the figure by the one size rule (lib/disk-clean-units.sh, #1807): "7.5 GB" with
# one decimal place, and MB or KB under a GB. The whole GB are what the bands are made of, so the
# decimal part is dropped and anything under a GB is band 0, never a figure this cannot read.
gb=""
case "$answer" in
  *" GB free on "*)
    gb="${answer%% GB free on *}"
    gb="${gb##* }"
    gb="${gb%%.*}"
    ;;
  *" MB free on "*|*" KB free on "*) gb=0 ;;
esac
case "$gb" in ''|*[!0-9]*) key="$verdict" ;; *) key="$verdict-$((gb / 5))" ;; esac
# Swap crossing its share of the disk is a different answer even when the free space figure has not
# moved, so the memory holders the check names are said once when swap appears, and then not on
# every prompt (claude-config#1770). Keyed on the check's own sentence, like the figure above.
case "$answer" in *"Swap holds "*) key="$key-swap" ;; esac

if [ -f "$STATE" ] && [ "$(cat "$STATE" 2>/dev/null || true)" = "$key" ]; then
  exit 0
fi
printf '%s' "$key" > "$STATE" 2>/dev/null || true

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
