#!/usr/bin/env bash
#
# claude-share.sh: how much of this disk Claude Code's own files take, for the low free space warning
# (claude-config#3235).
#
# Dan, 2026-11-18: "I never had disk issues before I started using claude code". The warning said how
# much was free and nothing about whose files filled the rest. Measuring Claude's folders took 5 to 30
# seconds on the personal MacBook on 2026-12-05, and the prompt hook that speaks the warning has 10 in
# all, so the warning never waits on it: it starts the measure in the background and says what the
# last one that FINISHED found, with how old that is.
#
#   claude-share.sh --warn    what the warning says: the last figure (or why there is none), then
#                             starts a new measure and says whether it started. Exits 0.
#   claude-share.sh --last    the last figure, its share of the space in use and its age, or that the
#                             last measure failed or died; nothing when none has run. Exits 0.
#   claude-share.sh --start   starts a measure, detached. 0 started, 75 one is already running (two
#                             never run at once), 2 it could not start.
#   claude-share.sh --auto    the detached measure itself, only ever started by --start, whose lock
#                             it runs under; run by hand it refuses (exit 2)
#
# THE FIGURE is the sum of the whole size of every disk-clean kind counted in Claude's share (each
# module's size call, run by `scan.sh --sizes`): Claude Code's temp folder, transcripts, the rest of
# ~/.claude/projects, ~/.claude and every home entry named for Claude, its installed versions, its
# entries in the user temp folder, and git worktrees. Its share is of the space in use on the data
# volume when the measure finished (df's size less what is available, the same reading the warning's
# free space comes from). A kind that could not be measured, or only in part, makes the figure "at
# least" and is named. A measure where no kind could be sized, or that exited non-zero, is a failure
# and is said as one, never as 0 GB; the last figure that did finish is given beside it, with its own
# age. A measure marked in progress whose lock nobody holds died partway, and is said as such.
#
# The lock, the in-progress mark and the detached start are lib/detached-start.sh's, shared with the
# Xcode build cache sweep the same warning starts.
#
# Environment, the seams the suite uses so it never measures this Mac (L2):
#   CLAUDE_SHARE_STATE_DIR  where the lock, the mark, the records and the log are kept (default
#                           ~/.claude/state/disk-clean/claude-share, per Mac and never synced)
#   CLAUDE_SHARE_NOW        epoch seconds, instead of the clock
#   CLAUDE_SHARE_MEASURE    an executable run instead of `bash <skills>/disk-clean/scan.sh --sizes`
#   CLAUDE_SHARE_USED_KIB   the space in use in KiB, instead of df's reading
#   CLAUDE_SHARE_VOLUME     the volume df reads (default the data volume, else /)
set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"
. "$DIR/lib/detached-start.sh" || { echo "claude-share: lib/detached-start.sh is missing beside it, so it measured nothing."; exit 2; }
. "$DIR/lib/disk-clean-units.sh" || { echo "claude-share: lib/disk-clean-units.sh is missing beside it, so it measured nothing."; exit 2; }

MODE=""
for arg in "$@"; do
  case "$arg" in
    --warn|--last|--start|--auto) [ -z "$MODE" ] || { echo "claude-share: only one of --warn, --last, --start and --auto can be given, so it did nothing."; exit 2; }; MODE="${arg#--}" ;;
    *) echo "claude-share: it does not know the argument '$arg' (the only ones are --warn, --last, --start and --auto), so it did nothing."; exit 2 ;;
  esac
done
[ -n "$MODE" ] || { echo "claude-share: give one of --warn, --last, --start or --auto."; exit 2; }

STATE_DIR="${CLAUDE_SHARE_STATE_DIR:-${HOME}/.claude/state/disk-clean/claude-share}"
LOCK="$STATE_DIR/lock"
IN_PROGRESS="$STATE_DIR/in-progress"
RECORD="$STATE_DIR/last-result"
GOOD="$STATE_DIR/last-figure"
LOG="$STATE_DIR/run.log"
SCAN="$DIR/../skills/disk-clean/scan.sh"
WHAT="how much of this disk Claude Code's own files take"
S=$'\037'

is_number() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
now() { if is_number "${CLAUDE_SHARE_NOW:-}"; then printf '%s' "$CLAUDE_SHARE_NOW"; else date +%s; fi; }

# Reads a record of key=value lines into REC_<key>, only the keys it knows and only numbers where a
# number is meant (L50).
read_record() { # <file>
  local k v
  REC_started="" REC_finished="" REC_exit="" REC_kib="" REC_used_kib="" REC_short="" REC_why="" REC_log="" REC_died=""
  [ -r "$1" ] || return 1
  while IFS='=' read -r k v; do
    case "$k" in
      started|finished|exit|kib|used_kib|died) is_number "$v" && printf -v "REC_$k" '%s' "$v" ;;
      short|why|log) printf -v "REC_$k" '%s' "$v" ;;
    esac
  done < "$1"
  return 0
}

# The figure sentence from the record read last.
figure_words() {
  local t="$(( $(now) - ${REC_finished:-0} ))" least="" pct
  [ -z "$REC_short" ] || least="at least "
  if is_number "$REC_used_kib" && [ "$REC_used_kib" -gt 0 ]; then
    pct=$(( REC_kib * 100 / REC_used_kib ))
    printf "Claude Code's own files took %s%s, %s%s%% of the %s in use, when measured %s" \
      "$least" "$(dcu_human "$REC_kib")" "$least" "$pct" "$(dcu_human "$REC_used_kib")" "$(detached_age_words "$t")"
  else
    printf "Claude Code's own files took %s%s when measured %s; the space in use then could not be read, so their share of it is not known" \
      "$least" "$(dcu_human "$REC_kib")" "$(detached_age_words "$t")"
  fi
  if [ -n "$REC_short" ]; then printf '. Not all of it could be measured: %s.\n' "$REC_short"; else printf '.\n'; fi
}

# The last figure that finished, after a sentence saying the latest measure gave none.
good_words() {
  read_record "$GOOD" && [ "$REC_exit" = 0 ] && is_number "$REC_kib" || return 0
  printf 'The last one that finished: %s' "$(figure_words)"
}

last_report() {
  local t ip1 ip2
  t="$(now)"
  # A measure marked in progress that holds no lock died partway. Read the mark, test the lock, read
  # it again: only a mark that stayed the same with nobody holding the lock is called a death.
  ip1="$(cat "$IN_PROGRESS" 2>/dev/null || true)"
  if [ -n "$ip1" ] && detached_lock_free "$LOCK"; then
    ip2="$(cat "$IN_PROGRESS" 2>/dev/null || true)"
    if [ "$ip1" = "$ip2" ]; then
      read_record "$IN_PROGRESS"
      echo "The last measure of $WHAT, started $(detached_age_words "$((t - ${REC_started:-t}))"), stopped before it finished, so it gave no figure. What it said is in $LOG."
      good_words
      return 0
    fi
  fi
  [ -e "$RECORD" ] || return 0
  if read_record "$RECORD" && [ "$REC_died" = 1 ]; then
    echo "The last measure of $WHAT, started $(detached_age_words "$((t - ${REC_started:-t}))"), stopped before it finished, so it gave no figure. What it said is in $LOG."
    good_words
    return 0
  fi
  if [ -z "$REC_exit" ]; then
    echo "The record of the last measure of $WHAT, $RECORD, could not be read, so what it found is not known."
    return 0
  fi
  if [ "$REC_exit" = 0 ] && is_number "$REC_kib"; then figure_words; return 0; fi
  echo "The last measure of $WHAT, which finished $(detached_age_words "$((t - ${REC_finished:-t}))"), failed: ${REC_why:-it recorded no reason}. What it said is in $LOG."
  good_words
  return 0
}

start_measure() { # -> 0 started, 75 running, 2 could not
  if [ -z "${CLAUDE_SHARE_MEASURE:-}" ] && [ ! -f "$SCAN" ]; then
    echo "claude-share: disk-clean's scan.sh is not at $SCAN, so nothing was started."; return 2
  fi
  mkdir -p "$STATE_DIR" 2>/dev/null || { echo "claude-share: could not make $STATE_DIR, so nothing was started."; return 2; }
  detached_start claude-share "$LOCK" "$IN_PROGRESS" "$RECORD" "$LOG" "$(now)" CLAUDE_SHARE bash "$0" --auto
}

case "$MODE" in
  last) last_report; exit 0 ;;
  start)
    start_measure; rc=$?
    [ "$rc" -ne 75 ] || echo "claude-share: a measure is already running (it holds $LOCK), so it did not start another."
    exit "$rc" ;;
  warn)
    last="$(last_report)"
    out="$(start_measure)"; rc=$?
    [ -z "$last" ] || printf '%s\n' "$last"
    case "$rc" in
      0) if [ -z "$last" ]; then echo "Started measuring $WHAT, in the background. The next warning says what it found."
         else echo "A new measure has started in the background, and the next warning says what it found."; fi ;;
      75) echo "A measure of $WHAT is already running, so this warning did not start another. The next warning says what it found." ;;
      *) echo "The measure of $WHAT could not be started (it exited $rc)${out:+: $out}" ;;
    esac
    exit 0 ;;
esac

# ---------- --auto: the measure, under the lock --start took ----------
[ "${CLAUDE_SHARE_LOCKED:-}" = 1 ] || { echo "claude-share: --auto runs only under the lock --start takes, so it measured nothing. To measure: bash $0 --start"; exit 2; }
STARTED="${CLAUDE_SHARE_STARTED:-}"
OUT="$STATE_DIR/measure.out"
R_EXIT=1 R_KIB="" R_USED="" R_SHORT="" R_WHY="the measure stopped before it said anything"

clean() { local v="${1//$'\n'/ }"; v="${v//$S/ }"; printf '%s' "${v//[[:cntrl:]]/}"; }

# The record goes in whole and is renamed into place, and the in-progress mark goes only after it, so
# a reader never sees neither. If the write fails (a full disk is the state that starts this), the
# mark is LEFT, so the next reader says the measure stopped rather than showing an older record.
auto_record() {
  local tmp="$RECORD.tmp.$$" text
  text="started=$STARTED
finished=$(now)
exit=$R_EXIT
kib=$R_KIB
used_kib=$R_USED
short=$(clean "$R_SHORT")
why=$(clean "$R_WHY")
log=$LOG
"
  if printf '%s' "$text" > "$tmp" 2>/dev/null && mv -f "$tmp" "$RECORD" 2>/dev/null; then
    # The last good figure is replaced only by a whole copy, so a copy cut short by the full disk that
    # started this leaves the figure before it, which a later failed measure still shows.
    if [ "$R_EXIT" = 0 ]; then
      if ! { cp -f "$RECORD" "$GOOD.tmp.$$" 2>/dev/null && mv -f "$GOOD.tmp.$$" "$GOOD" 2>/dev/null; }; then
        rm -f "$GOOD.tmp.$$" 2>/dev/null
        echo "claude-share: could not copy this figure to $GOOD, so the figure kept there is the one before it."
      fi
    fi
    rm -f "$IN_PROGRESS"
  else
    rm -f "$tmp" 2>/dev/null
    echo "claude-share: could not write its record to $RECORD, so the in-progress mark is left for the next reader."
  fi
}
trap auto_record EXIT

echo "Measure of Claude Code's own files started by the low free space warning, $(date '+%Y-%m-%d %H:%M %Z')."
if [ -n "${CLAUDE_SHARE_MEASURE:-}" ]; then "$CLAUDE_SHARE_MEASURE" > "$OUT"; else bash "$SCAN" --sizes > "$OUT"; fi
mrc=$?
total=0 got=0 short="" none=""
while IFS="$S" read -r kind kib st covers; do
  [ -n "$kind" ] || continue
  if ! is_number "$kib"; then none="${none:+$none; }$kind: ${st#unmeasured: }"; continue; fi
  total=$((total + kib)); got=$((got + 1))
  [ "$st" = measured ] || short="${short:+$short; }$kind: ${st#partial: }"
done < "$OUT"
[ -z "$none" ] || short="${none}${short:+; $short}"

if [ "$mrc" -ne 0 ]; then
  R_WHY="the measure exited $mrc"
elif [ "$got" -eq 0 ]; then
  R_WHY="no kind could be measured${none:+ ($none)}"
else
  R_EXIT=0 R_KIB="$total" R_SHORT="$short" R_WHY=""
fi

# The space in use when it finished: df's size less what is available, the warning's own reading.
if [ -n "${CLAUDE_SHARE_USED_KIB+x}" ]; then
  is_number "$CLAUDE_SHARE_USED_KIB" && R_USED="$CLAUDE_SHARE_USED_KIB"
else
  vol="${CLAUDE_SHARE_VOLUME:-}"
  [ -n "$vol" ] || { if [ -d /System/Volumes/Data ]; then vol=/System/Volumes/Data; else vol=/; fi; }
  row="$(df -Pk "$vol" 2>/dev/null | awk 'NR == 2 { print $2, $4 }')"
  size_k="${row%% *}"; avail_k="${row#* }"
  if is_number "$size_k" && is_number "$avail_k" && [ "$size_k" -gt "$avail_k" ]; then R_USED=$((size_k - avail_k)); fi
fi
echo "Measured: exit $R_EXIT, ${R_KIB:-no} KiB, ${R_USED:-unknown} KiB in use.${R_SHORT:+ Short: $R_SHORT.}${R_WHY:+ $R_WHY.}"
exit 0
