#!/usr/bin/env bash
#
# mac-hold.sh: whether a long run (a whole suite, a load window) should wait on this Mac, read by an
# agent or a session in any project just before it starts one (claude-config#3927).
#
#   bash ~/.claude/hooks/lib/mac-hold.sh
#
# The first line is the answer, one of:
#   HOLD <what holds this Mac, and until when at the latest, in ET>
#   FREE
# and any line after it is information that does not change the answer.
#
# THE EXIT CODE says the same, so `mac-hold.sh && <long run>` starts only on FREE:
#   0  FREE
#   3  HOLD: something named on the first line holds this Mac
#   2  HOLD: something it needs could not be read, so the Mac is taken as held (below)
# Any other code is the reader itself failing. Every code but 0 means do not start.
#
# WHAT HOLDS. Two things, each read from the record its own writer keeps on this Mac:
#   - merge-when-ready.sh running suites here: a "suites" record in lib/merge-phase.sh's folder,
#     written for the runner's own process and removed when the suites end. It counts while that
#     process runs with the start time recorded (or ps cannot read it), and never past the until the
#     record names, the suites' own bound plus slack, so a record nothing removed cannot hold for
#     ever (mp_suites_busy).
#   - a deliberate load window running (tools/load-window.sh, lib/load-window.sh's record), until its
#     deadline, which ends everything the window started even when its helper was killed.
# A merge helper only waiting on GitHub, or running its gates or lessons review, does not hold: it
# puts little or no load here, and holding agents for it sent them back with work left.
#
# WHAT IS ONLY SAID. A run holding this Mac's full suite slot (lib/full-run-slot.sh) is named on a
# line of its own and never makes HOLD: whole runs already take turns in that slot, and every
# builder's full run counted as a hold would stop every other agent while it ran.
#
# WHEN IT CANNOT READ. A record or folder that exists but cannot be read, a library it needs that
# will not load, or a clock that is not a number: the first line is HOLD, saying what could not be
# read, and it exits 2, so nobody starts a long run on a reading that never happened. A folder that
# does not exist is nothing recorded.
#
# Read only: it writes nothing and removes nothing. Settings, the same each writer reads:
# MWR_PHASE_DIR, LOAD_WINDOW_DIR, HOOK_TESTS_SLOT_DIR, CLAUDE_HOME. MAC_HOLD_NOW is the time in
# epoch seconds, for its tests (L524); unset, the real clock.
set -u

here="${BASH_SOURCE[0]%/*}"; [ "$here" != "${BASH_SOURCE[0]}" ] || here=.; here="$(cd "${here:-/}" && pwd)"
unread=""; holds=""; notes=""
add_unread(){ unread="${unread:+$unread; }$1"; }
add_hold(){ holds="${holds:+$holds; }$1"; }
unloaded(){
  printf 'HOLD could not read what holds this Mac: %s, which this reader needs, did not load, so this Mac is taken as held.\n' "$here/$1"
  exit 2
}

# shellcheck source=merge-turn.sh
. "$here/merge-turn.sh" 2>/dev/null || unloaded merge-turn.sh
# shellcheck source=merge-phase.sh
. "$here/merge-phase.sh" 2>/dev/null || unloaded merge-phase.sh
# shellcheck source=load-window.sh
. "$here/load-window.sh" 2>/dev/null || unloaded load-window.sh
# shellcheck source=full-run-slot.sh
. "$here/full-run-slot.sh" 2>/dev/null || unloaded full-run-slot.sh

now="${MAC_HOLD_NOW:-$(date +%s)}"
case "$now" in
  ''|*[!0-9]*)
    printf "HOLD could not read the time (MAC_HOLD_NOW is '%s', not a whole number of seconds), so this Mac is taken as held.\n" "$(printf '%s' "$now" | tr '\n\t' '  ' | cut -c1-80)"
    exit 2 ;;
esac

# A folder or file that is there but cannot be read: 0 when it can be read, or is not there.
readable(){
  [ -e "$1" ] || return 0
  if [ -d "$1" ]; then [ -r "$1" ] && [ -x "$1" ]; else [ -r "$1" ]; fi
}

# Merge suites running here.
phases="$(mp_dir)"
if ! readable "$phases"; then
  add_unread "$phases (the merge helpers' records)"
else
  for f in "$phases"/*; do
    b="${f##*/}"
    case "$b" in ''|*[!0-9]*) continue ;; esac
    readable "$f" || add_unread "$f (a merge helper's record)"
  done
  while IFS=$'\t' read -r pid until how what; do
    [ -n "$pid" ] || continue
    line="merge-when-ready.sh is running suites on this Mac ($what, pid $pid) until $(load_window_et "$until") at the latest"
    [ "$how" = checked ] || line="$line; its process could not be read, so it counts until then"
    add_hold "$line"
  done <<SUITES
$(mp_suites_busy "$now")
SUITES
fi

# A deliberate load window running.
record="$(load_window_record)"
if ! readable "$record" || ! readable "$(load_window_dir)"; then
  add_unread "$record (the load window record)"
else
  while IFS=$'\t' read -r id st dl en pid w s how lb; do
    [ -n "$id" ] || continue
    add_hold "a deliberate load window is running on this Mac (tools/load-window.sh, pid $pid, \"$lb\") until $(load_window_et "$dl")"
  done <<WINDOWS
$(load_window_running "$now")
WINDOWS
fi

# This Mac's full suite slot: said, never a hold. The holder is the first live ticket in the line.
MWR_TURN_DIR="$(full_run_slot_dir)" turn_open "full-run"
if ! readable "$TURN_REPO_DIR"; then
  notes="${notes}Also: could not read this Mac's full suite slot ($TURN_REPO_DIR), so who holds it is not known."$'\n'
else
  holder=""; waiting=0
  for n in $(turn_tickets); do
    f="$TURN_REPO_DIR/$n"
    [ -s "$f" ] || continue
    turn_alive "$(turn_field "$f" pid)" "$(turn_field "$f" start)" "$(turn_field "$f" startc)" || continue
    if [ -z "$holder" ]; then holder="pid $(turn_field "$f" pid), a large run in $(turn_field "$f" pr)"
    else waiting=$((waiting + 1)); fi
  done
  if [ -n "$holder" ]; then
    line="Also: this Mac's full suite slot is held by $holder"
    [ "$waiting" -eq 0 ] || line="$line, with $waiting more waiting for it"
    notes="$notes$line. A whole run waits its own turn in that slot, so this does not hold the Mac."$'\n'
  fi
fi

if [ -n "$unread" ]; then
  printf 'HOLD could not read %s, so this Mac is taken as held%s\n' "$unread" "${holds:+; $holds}"
  printf '%s' "$notes"
  exit 2
fi
if [ -n "$holds" ]; then
  printf 'HOLD %s\n%s' "$holds" "$notes"
  exit 3
fi
printf 'FREE\n%s' "$notes"
exit 0
