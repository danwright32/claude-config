#!/usr/bin/env bash
#
# check-free-space.sh: is the disk about to fill (claude-config#363)?
#
# On 2026-09-10 the boot volume hit zero free space. The first sign of it inside Claude Code was an
# unrelated hook failing with "cannot create temp file for here document", followed by every Bash
# call failing with ENOSPC before it could run. Reaching the actual cause took about forty minutes,
# most of it rediscovering a sequence of read only commands. A full disk is the one state where the
# tool that would diagnose it cannot run, so the warning has to arrive while there is still room to
# act, and the sequence has to be written down in advance. That sequence is the disk-full skill;
# this is the warning.
#
# It answers with an EXIT CODE, and a caller must judge by that rather than by a line of the output
# (L184). The answers are kept apart on purpose, because a check that reports "fine" when it
# could not read anything is indistinguishable from a healthy disk (L98, L11):
#
#   0  measured, and there is room
#   2  COULD NOT MEASURE, which is not the same as fine
#   3  under the floor
#   4  above the floor, but falling fast enough to reach zero inside the horizon
#   5  the disk has room, but swap is nearly full of its own total (claude-config#2559, see swap_full)
#
# WHY BOTH 3 AND 4. A floor alone is a threshold nobody measured: at the rate seen that night
# (about 19 GB an hour) a 20 GB floor is one hour of notice, which is not enough to find out what
# is writing. A rate alone says nothing about a disk that is already nearly full and not moving.
# Neither answers for the other, so both are here (L53).
#
# WHY THE RATE IS REFUSED MORE OFTEN THAN IT IS GIVEN. Two readings a few minutes apart measure
# whatever happened to be writing between two prompts, and extrapolating that produces a
# catastrophe on every ordinary build. So a rate is reported only across a span of real length, and
# only from readings inside a window this can honestly describe. Refusing is the common case, and
# it is what keeps the warning worth reading (L36, L253).
#
# IT MEASURES NO CAUSE. It reports how much is left and, when it can, how fast that is falling. What
# is eating the disk is the skill's job, from measurements taken at the time (L11: a message may
# claim only what its check measured).
#
# SUSPECTS ARE NAMED, AND SAID TO BE UNMEASURED. This does not contradict the paragraph above:
# the message still says nothing measured a cause, and names the folder as somewhere to look, never
# as what is using the disk. Measured 2026-10-04 on
# Daniels-MacBook-Pro-2: the disk fell from 25 GB to 8 GB free more than once while Overture agents
# built and crash tested, and neither this warning nor the disk-full skill could see why. Dan's
# cleaner app found /System/Library/Caches/com.apple.coresymbolicationd at 194 GB. That is macOS's
# symbol cache (coresymbolicationd(8)), added to whenever a crash report is written or a process is
# sampled (sample, spindump, Instruments), so every fresh build of an app that crashes or is sampled
# adds more. It is root only (drwx------ root wheel), so its size cannot be read here and the
# message says so rather than implying one. What CAN be read is the folder's own change time, which
# moves when a file is added or removed (not when one grows), so that is stated as exactly that.
# Clearing it is Dan's call and needs his password, so the message hands him the commands and runs
# nothing, sizing first and clearing only if Dan decides to. The folder carries no SIP restricted
# flag (ls -lO shows none), so sudo can empty it. `find -mindepth 1 -delete` rather than `rm -rf
# dir/*`: it takes hidden files too, and needs no glob, which Dan's zsh would refuse before sudo ran
# because his user cannot list the folder. Emptying rather than removing the folder keeps its root
# only permissions in place. The second suspect is a process left running with no parent, named the
# same way and never stopped (orphan_note, claude-config#3561).
#
# Environment, all of it a seam so the suite measures this code rather than the machine (L2, L504):
#   FREE_SPACE_PATH           the volume to measure (default the data volume, else /)
#   FREE_SPACE_BYTES          a reading supplied directly, instead of running df
#   FREE_SPACE_NOW            epoch seconds, instead of the clock
#   FREE_SPACE_FLOOR_GB       the floor in GiB (default 20); the warning words it, like every size, by dcu_human
#   FREE_SPACE_HORIZON_HOURS  reaching zero within this many hours is "falling fast" (default 6)
#   FREE_SPACE_MIN_SPAN_MIN   no rate is reported from a span shorter than this (default 10)
#   FREE_SPACE_WINDOW_HOURS   readings older than this are pruned and never used (default 6)
#   FREE_SPACE_RECOVERY_GB    a rise larger than this means the disk recovered, so no rate
#   FREE_SPACE_PERSIST_MIN    only a fall that has lasted this long is projected (default 30, #1754)
#   FREE_SPACE_STOPPED_MIN    a fast fall stands down once this many minutes on their own no longer
#                             reach zero within the horizon (default FREE_SPACE_PERSIST_MIN, 0 off, #3608)
#   FREE_SPACE_GIVEBACK_MIN   a rise after which free space falls to the level it rose from, or lower,
#                             within this many minutes is no recovery, so the trend runs on across it
#                             (default FREE_SPACE_PERSIST_MIN, 0 off, #3636)
#   FREE_SPACE_STATE_DIR      where the readings are kept
#   FREE_SPACE_WARNINGS_DIR   where each warning's copy of its readings is kept (claude-config#3157;
#                             default beside the readings when FREE_SPACE_STATE_DIR moves them, else
#                             ~/.claude/state/free-space-warnings)
#   FREE_SPACE_WARNING_KEEP_DAYS  how long each of those copies is kept (default 14, Dan's decision)
#   FREE_SPACE_SWAP_DAYS_DIR  where the daily swap record is kept (claude-config#1781; chosen by the
#                             same rule as the copies: beside the readings when FREE_SPACE_STATE_DIR
#                             moves them, else ~/.claude/state/free-space-swap-days)
#   FREE_SPACE_SYMBOL_CACHE   the macOS symbol cache folder to look for (default the real one)
#   FREE_SPACE_SWAP_SHARE_PCT swap above this share of the disk names the memory holders (default 2)
#   FREE_SPACE_SWAP_FULL_PCT  swap above this share of its own total is nearly full (default 90, #2559)
#   FREE_SPACE_TOP_SECONDS    the bound on `top` when it names them (default 2, 0 turns it off)
#   FREE_SPACE_SWAP_CMD, FREE_SPACE_TOP_CMD, FREE_SPACE_DISK_BYTES  the swap, top and disk size
#                             readers, described where swap is read (claude-config#1770)
#   FREE_SPACE_PS_CMD, FREE_SPACE_PS_SECONDS  the process table reader and its bound (default 1, 0
#                             off), described at orphan_note (claude-config#3561)
#
# ONE CAUSE IS MEASURED: SWAP (claude-config#1770). Swap lives on a volume of its own that shares
# the disk and that no folder size reaches, so when it is over its share of the disk the verdict says
# so, from sysctl, and names the processes holding the most memory, from top. That is a measurement,
# so the first line says swap is measured below rather than that nothing is.
#
# ONE ARGUMENT, --report (claude-config#683). The disk-full skill's rate step reads this check
# rather than measuring a rate a second way: its own copy used awk strftime, which macOS awk does
# not have, and a five minute foreground sleep the Bash tool refuses. Without --report a disk with
# room prints nothing, which is right for a warning run on every prompt and useless to somebody
# triaging. With it, every verdict says how much is left and then either the rate or exactly why
# there is none (first reading, span too short, a recovery, not falling). The exit codes are the
# same either way. Anything else on the command line is refused rather than ignored, because a
# mistyped flag would otherwise run the quiet mode and read as a report with nothing in it (L320).
set -uo pipefail

REPORT=0
for _arg in "$@"; do
  case "$_arg" in
    --report) REPORT=1 ;;
    *) echo "claude-sync: check-free-space.sh does not know the argument '$_arg' (the only one is --report), so it measured nothing."; exit 2 ;;
  esac
done

GIB=$((1024 * 1024 * 1024))

# Every size this warning states is worded by lib/disk-clean-units.sh, the one rule disk-clean's
# scan, review page and disk-remove use (decimal units as Finder writes them, #1807), so the free
# space, the floor, the rate, swap and the scan's total read in one unit on one warning (L118).
# Only the words: every threshold is still compared in GiB, as before. Should the library not
# load, the warning still speaks, in GiB and saying so, rather than not at all (L71).
_fs_here="."; case "${BASH_SOURCE[0]}" in */*) _fs_here="${BASH_SOURCE[0]%/*}" ;; esac
. "$_fs_here/lib/disk-clean-units.sh" 2>/dev/null || true
fs_words(){ # <bytes>: the size in words, printed for the caller to capture
  if declare -F dcu_human >/dev/null; then dcu_human $(( $1 / 1024 )); else printf '%s GiB' $(( $1 / GIB )); fi
}

VOLUME="${FREE_SPACE_PATH:-}"
if [ -z "$VOLUME" ]; then
  # The data volume is where a Mac's home directory actually lives; / is the read only system
  # snapshot and reports headroom that has nothing to do with anybody's files.
  if [ -d /System/Volumes/Data ]; then VOLUME=/System/Volumes/Data; else VOLUME=/; fi
fi
FLOOR_GB="${FREE_SPACE_FLOOR_GB:-20}"
HORIZON_HOURS="${FREE_SPACE_HORIZON_HOURS:-6}"
MIN_SPAN_MIN="${FREE_SPACE_MIN_SPAN_MIN:-10}"
WINDOW_HOURS="${FREE_SPACE_WINDOW_HOURS:-6}"
PERSIST_MIN="${FREE_SPACE_PERSIST_MIN:-30}"
STOPPED_MIN="${FREE_SPACE_STOPPED_MIN:-$PERSIST_MIN}"
GIVEBACK_MIN="${FREE_SPACE_GIVEBACK_MIN:-$PERSIST_MIN}"
SWAP_SHARE_PCT="${FREE_SPACE_SWAP_SHARE_PCT:-2}"
SWAP_FULL_PCT="${FREE_SPACE_SWAP_FULL_PCT:-90}"
TOP_SECONDS="${FREE_SPACE_TOP_SECONDS:-2}"
KEEP_DAYS="${FREE_SPACE_WARNING_KEEP_DAYS:-14}"
# A reading higher than an earlier one by MORE than this is a recovery rather than jitter.
# Every write and delete on a live machine moves the number a little, so a rule that refused
# on any increase at all would refuse always, which is the same as deleting the warning.
RECOVERY_GB="${FREE_SPACE_RECOVERY_GB:-1}"
STATE_DIR="${FREE_SPACE_STATE_DIR:-${TMPDIR:-/tmp}/claude-free-space}"

cannot(){   # $1 = what could not be done
  echo "claude-sync: could not measure free space on $VOLUME ($1), so nothing here says whether the disk is filling. Check it by hand with: df -h $VOLUME"
  exit 2
}

is_number(){ case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

say_room(){ [ "${FREE_SPACE_SAY_ROOM:-0}" != 1 ] || echo "GiB above the floor: $((free_gb - FLOOR_GB))"; }

# THE SETTINGS ARE VALIDATED TOO, not only the reading (L50). A floor of "abc" makes every
# arithmetic test below error, which the shell reads as false, so the check falls through to "there
# is room" on a disk with 1 GB left. A value parsed from input that feeds a comparison directly
# lands on the permissive side when it is bad, and nothing says so. Refused here instead, by name,
# because a message that does not say which of the four is wrong cannot be acted on (L11, L80).
for _setting in FREE_SPACE_FLOOR_GB:"$FLOOR_GB" FREE_SPACE_HORIZON_HOURS:"$HORIZON_HOURS" \
                FREE_SPACE_MIN_SPAN_MIN:"$MIN_SPAN_MIN" FREE_SPACE_WINDOW_HOURS:"$WINDOW_HOURS" FREE_SPACE_RECOVERY_GB:"$RECOVERY_GB" \
                FREE_SPACE_PERSIST_MIN:"$PERSIST_MIN" FREE_SPACE_STOPPED_MIN:"$STOPPED_MIN" FREE_SPACE_GIVEBACK_MIN:"$GIVEBACK_MIN" \
                FREE_SPACE_SWAP_SHARE_PCT:"$SWAP_SHARE_PCT" \
                FREE_SPACE_SWAP_FULL_PCT:"$SWAP_FULL_PCT" FREE_SPACE_TOP_SECONDS:"$TOP_SECONDS" \
                FREE_SPACE_WARNING_KEEP_DAYS:"$KEEP_DAYS"; do
  is_number "${_setting#*:}" || cannot "${_setting%%:*} is set to '${_setting#*:}', which is not a number"
done

now="${FREE_SPACE_NOW:-$(date +%s 2>/dev/null || true)}"
is_number "$now" || cannot "the clock gave '$now'"

# The disk's whole size, which the swap share is a share of (claude-config#1770). Read from the same
# df row as the free space when df is run; a reading supplied directly carries no size unless one is
# supplied beside it, and then the swap share is said to be unread rather than guessed.
disk_bytes="${FREE_SPACE_DISK_BYTES:-}"
if [ -n "${FREE_SPACE_BYTES:-}" ]; then
  free_bytes="$FREE_SPACE_BYTES"
else
  # -k, so the unit is stated rather than inherited from whatever BLOCKSIZE happens to be set to in
  # the environment this hook is invoked from. -P, so a long device name cannot wrap onto a second
  # line and make the row this reads a continuation of the header rather than the answer: the POSIX
  # format guarantees one line per filesystem, and macOS and Linux agree on it.
  df_row="$(df -Pk "$VOLUME" 2>/dev/null | awk 'NR == 2 { print $2, $4 }' || true)"
  avail_k="${df_row#* }"
  is_number "$avail_k" || cannot "df said '${avail_k:-<nothing>}'"
  free_bytes=$((avail_k * 1024))
  size_k="${df_row%% *}"
  if [ -z "$disk_bytes" ] && is_number "$size_k"; then disk_bytes=$((size_k * 1024)); fi
fi
is_number "$free_bytes" || cannot "the reading was '$free_bytes'"

free_gb=$((free_bytes / GIB))
free_words="$(fs_words "$free_bytes")"; floor_words="$(fs_words $((FLOOR_GB * GIB)))"

# ---------- the readings, which are what makes a rate possible at all ----------
# Keyed on the volume, so measuring two of them never mixes their histories (L15).
key="$(printf '%s' "$VOLUME" | tr -c 'A-Za-z0-9' '_')"
mkdir -p "$STATE_DIR" 2>/dev/null || true
STATE="$STATE_DIR/$key"

cutoff=$((now - WINDOW_HOURS * 3600))
kept=""
oldest_t=""
oldest_b=""
if [ -f "$STATE" ]; then
  while IFS=' ' read -r t b _rest; do
    is_number "$t" || continue
    is_number "$b" || continue
    # Anything at or past this instant is a reading from a clock that has moved backwards, or a
    # leftover from a run with a pinned time. Dropped rather than used as the other end of a span.
    [ "$t" -lt "$now" ] || continue
    [ "$t" -ge "$cutoff" ] || continue
    kept="$kept$t $b
"
    if [ -z "$oldest_t" ] || [ "$t" -lt "$oldest_t" ]; then oldest_t="$t"; oldest_b="$b"; fi
  done < "$STATE"
fi

# Written to a temp file and moved into place, so a run interrupted mid write leaves the previous
# readings rather than a truncated file (L5).
tmp="$STATE.$$"
{ printf '%s' "$kept"; printf '%s %s\n' "$now" "$free_bytes"; } > "$tmp" 2>/dev/null \
  && mv -f "$tmp" "$STATE" 2>/dev/null || rm -f "$tmp" 2>/dev/null || true

# ---------- a copy of the readings behind each warning (claude-config#3157) ----------
# The readings above are kept for FREE_SPACE_WINDOW_HOURS only, so by the morning after a warning
# the readings behind it are gone, and the 2026-11-16 night #3153 needed survived only because a
# session happened to print the file into its transcript (L202: evidence on a retention schedule is
# gone before the investigation arrives). So an exit 3 or 4 keeps a copy of the readings in the
# window, with the verdict line, its exit code and the settings it was judged by, so it can be
# replayed one reading at a time the way the #3153 tests replay that night.
#
# AT MOST ONE NEW FILE A WINDOW, WHATEVER THE DISK DOES. This runs on every prompt of every
# session, so a file per warning would write dozens of near identical files an hour, and a file per
# episode had no bound either: a disk hovering at the floor dips on every build, and a day crossing
# it every 10 to 20 minutes wrote 58 files (the lessons review at baed01d, measured by the suite).
# So a warning starts a new file only when the newest one for the volume began a whole window ago
# or more (FREE_SPACE_WINDOW_HOURS, at least an hour): at most 4 a day and 57 in 14 days at the
# default 6 hours. Every other warning ADDS to the newest file, appending the readings taken since
# its last one (those with room between dips included, since they are behind the new verdict) and,
# when the verdict is new rather than carrying on, a `# exit N at <epoch>: <verdict>` line. So no
# reading behind any warning is lost: a file holds its first window and every reading after it, up
# to its last warning. `<readings>.warning-copy` beside the readings records the file's start, its
# first exit code, its last reading and the last verdict (0 once the disk has room); a restart
# empties it with the readings, and the newest file in the folder is then found and added to.
#
# KEPT PER MAC, NOT IN THE TEMPORARY FOLDER. The readings live in TMPDIR, which macOS empties at
# every restart (measured 2026-11-17: nothing in it older than the last boot), and a copy has to
# outlive several. ~/.claude/state is per Mac and never synced. When FREE_SPACE_STATE_DIR moves the
# readings, as every suite does, the copies follow them, so no suite writes into the real folder.
#
# DELETED AFTER FREE_SPACE_WARNING_KEEP_DAYS (14, Dan's decision on #3157), by the first run an hour
# or more after the last sweep, healthy or not, so a copy does not outlive its keep just because no
# warning came to sweep it. Only a file this check named is ever deleted: a regular file in its own
# folder whose WHOLE name is the pattern it writes, the instant read from the name rather than from
# the file. A file of any other name, a link or a folder is never touched. Hourly, not every run,
# because the sweep is a bash loop over the folder: with 56 copies in it (57 is the most 14 days can
# hold for one volume) it added about 5 ms to a 50 ms run, measured 2026-11-17, where reading when
# it last ran adds nothing measurable. `<readings>.warnings-swept` records when; --report always sweeps,
# since it names the newest copy.
#
# A COPY THAT CANNOT BE WRITTEN NEVER COSTS THE WARNING. A full disk is exactly when this runs: the
# warning prints and keeps its exit code, the failure is one line, the episode record is removed so
# the next warning tries again, and nothing the shell says on the way spills into the warning.
#
# The one rule for where a record that must outlive a restart is kept, used by these copies and by
# the daily swap record (claude-config#1781): the folder named outright, else the given place beside
# the readings when FREE_SPACE_STATE_DIR moved them, else ~/.claude/state/<name>, else none (HOME is
# not set). Printed for the caller to capture, never set through printf -v into a variable the caller
# names: the Slack drafts gate cannot follow a name bound that way, and stops following this script's
# variables at it, so it refuses every command that runs this check (claude-config#2465).
per_mac_dir(){ # per_mac_dir <folder named outright> <folder when the readings moved> <name under ~/.claude/state>
  if [ -n "$1" ]; then printf '%s' "$1"
  elif [ -n "${FREE_SPACE_STATE_DIR:-}" ]; then printf '%s' "$2"
  elif [ -n "${HOME:-}" ]; then printf '%s' "$HOME/.claude/state/$3"
  fi
}
WARN_DIR="$(per_mac_dir "${FREE_SPACE_WARNINGS_DIR:-}" "$STATE_DIR/warnings" free-space-warnings)"
EPISODE="$STATE.warning-copy"
COPY_RE='^free-space-warning-[A-Za-z0-9_]+-([0-9]{1,12})-exit[34]\.readings(\.tmp[0-9]+)?$'
LATEST_COPY=""   # the newest copy kept for this volume, which --report names

sweep_copies(){
  [ -n "$WARN_DIR" ] && [ -d "$WARN_DIR" ] || return 0
  local f name t latest_t=0 cutoff=$((now - KEEP_DAYS * 86400))
  for f in "$WARN_DIR"/free-space-warning-*; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    name="${f##*/}"
    [[ "$name" =~ $COPY_RE ]] || continue
    t="${BASH_REMATCH[1]}"
    if [ "$t" -lt "$cutoff" ]; then
      rm -f "$f" 2>/dev/null
    elif [ -z "${BASH_REMATCH[2]}" ] && [ "${name#free-space-warning-"$key"-}" != "$name" ] && [ "$t" -ge "$latest_t" ]; then
      latest_t="$t"; LATEST_COPY="$f"
    fi
  done
}
SWEPT="$STATE.warnings-swept"
_swept=""
[ -f "$SWEPT" ] && { read -r _swept 2>/dev/null < "$SWEPT" || true; }
if [ "$REPORT" -eq 1 ] || ! is_number "$_swept" || [ "$_swept" -gt "$now" ] || [ $((now - _swept)) -ge 3600 ]; then
  sweep_copies
  # Recorded only when there is a folder to sweep: without one the sweep is a single test.
  [ -n "$WARN_DIR" ] && [ -d "$WARN_DIR" ] && printf '%s\n' "$now" 2>/dev/null > "$SWEPT"
fi

# A new file at most once this long, and never more often than hourly, so a window set to 0 cannot
# turn the bound off.
COPY_PERIOD=$((WINDOW_HOURS * 3600)); [ "$COPY_PERIOD" -ge 3600 ] || COPY_PERIOD=3600

# The episode record: "<file start> <its first exit code> <its last reading> <last verdict>".
# Anything else in it (a write cut short, an older shape) reads as no record.
read_episode(){
  EP_S=""; EP_R0=""; EP_L=""; EP_LR=""
  [ -s "$EPISODE" ] || return 1
  read -r EP_S EP_R0 EP_L EP_LR _ep_rest 2>/dev/null < "$EPISODE" || true
  is_number "$EP_S" && is_number "$EP_L" && is_number "${EP_LR:-x}" || return 1
  case "$EP_R0" in 3|4) return 0 ;; *) return 1 ;; esac
}
write_episode(){ printf '%s %s %s %s\n' "$1" "$2" "$3" "$4" 2>/dev/null > "$EPISODE"; }

# The disk has room: the next warning is a new verdict, so it gets its verdict line. One write, and
# only on the change, so a healthy prompt pays a read of the record at most.
end_episode(){
  read_episode || return 0
  [ "$EP_LR" = 0 ] || write_episode "$EP_S" "$EP_R0" "$EP_L" 0
  return 0
}

# With no record (a restart emptied it), the newest file for this volume that began less than a
# period ago is the one to add to, and its last reading is read from it. Runs only on a warning
# with no record, so its loops cost nothing on an ordinary prompt.
adopt_copy(){
  [ -n "$WARN_DIR" ] && [ -d "$WARN_DIR" ] || return 1
  local f name t best="" best_t=-1 r0="" a b
  for f in "$WARN_DIR"/free-space-warning-"$key"-*.readings; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    name="${f##*/}"
    [[ "$name" =~ $COPY_RE ]] && [ -z "${BASH_REMATCH[2]}" ] || continue
    t="${BASH_REMATCH[1]}"
    [ "$t" -le "$now" ] && [ $((now - t)) -lt "$COPY_PERIOD" ] && [ "$t" -gt "$best_t" ] || continue
    best="$f"; best_t="$t"; r0="${name##*-exit}"; r0="${r0%%.*}"
  done
  [ -n "$best" ] || return 1
  EP_S="$best_t"; EP_R0="$r0"; EP_L="$best_t"; EP_LR=""
  while read -r a b _rest; do
    is_number "${a:-}" && is_number "${b:-}" && [ "$a" -gt "$EP_L" ] && EP_L="$a"
  done < "$best"
  return 0
}

keep_copy(){ # keep_copy <exit code> <verdict line>
  local rc="$1" line="$2" name tmp why="" at add="" _t _b
  # The newest file, from the record or else the folder, if it began less than a period ago.
  if ! { read_episode && [ "$EP_S" -le "$now" ] && [ $((now - EP_S)) -lt "$COPY_PERIOD" ] \
         && [ -f "$WARN_DIR/free-space-warning-$key-$EP_S-exit$EP_R0.readings" ]; }; then
    adopt_copy || EP_S=""
  fi
  if [ -n "$EP_S" ]; then
    name="$WARN_DIR/free-space-warning-$key-$EP_S-exit$EP_R0.readings"
    while IFS=' ' read -r _t _b; do
      is_number "${_t:-}" && [ "$_t" -gt "$EP_L" ] && add="$add$_t $_b
"
    done <<EOF
$series
EOF
    # Appended rather than rewritten: a few lines, so a cut short write loses only them, and the
    # record is moved on only once they are in, so a failed append is tried again next time. Joined
    # with &&, so the group fails when the readings did, not only when the verdict line did: the
    # verdict line is skipped on a warning that carries on, and that skip is a success.
    if { printf '%s' "$add" && { [ "$EP_LR" = "$rc" ] || echo "# exit $rc at $now: $line"; }; } 2>/dev/null >> "$name"; then
      write_episode "$EP_S" "$EP_R0" "$now" "$rc"
      LATEST_COPY="$name"; keep_copy_note; return 0
    fi
    echo "claude-sync: could not add the readings behind this warning to $name, so the ones since its last are gone once they are $WINDOW_HOURS hour(s) old."
    return 0
  fi
  rm -f "$EPISODE" 2>/dev/null
  # Claimed with noclobber, so two sessions warning in the same instant keep one copy between them.
  # A claim that fails because the other got there first stops here; one that fails because nothing
  # can be written goes on and tries the copy anyway, since that is the copy that matters. Only a
  # record holding something is another session's claim: one left empty is this run's own claim
  # whose write failed (a disk too full for one line), and stopping there kept no copy, silently, on
  # every warning while the disk stayed full. Another session caught between creating its record and
  # writing it also reads as empty, which costs at most a second copy of the same readings.
  if ! ( set -C; printf '%s %s %s %s\n' "$now" "$rc" "$now" "$rc" > "$EPISODE" ) 2>/dev/null; then
    [ -s "$EPISODE" ] && { keep_copy_note; return 0; }
  fi
  if [ -z "$WARN_DIR" ]; then
    why="HOME is not set"
  elif ! mkdir -p "$WARN_DIR" 2>/dev/null; then
    why="the folder could not be made"
  else
    name="$WARN_DIR/free-space-warning-$key-$now-exit$rc.readings"; tmp="$name.tmp$$"
    at="$(date -u -r "$now" '+%Y-%m-%d %H:%M:%S UTC' 2>/dev/null || date -u -d "@$now" '+%Y-%m-%d %H:%M:%S UTC' 2>/dev/null || true)"
    if {
         echo "# The readings behind a low space warning, kept by check-free-space.sh (claude-config#3157)."
         echo "# verdict: $line"
         echo "# exit $rc"
         echo "# volume: $VOLUME"
         echo "# at: $now${at:+ ($at)}"
         echo "# settings: FREE_SPACE_FLOOR_GB=$FLOOR_GB FREE_SPACE_HORIZON_HOURS=$HORIZON_HOURS FREE_SPACE_MIN_SPAN_MIN=$MIN_SPAN_MIN FREE_SPACE_WINDOW_HOURS=$WINDOW_HOURS FREE_SPACE_RECOVERY_GB=$RECOVERY_GB FREE_SPACE_GIVEBACK_MIN=$GIVEBACK_MIN FREE_SPACE_PERSIST_MIN=$PERSIST_MIN FREE_SPACE_STOPPED_MIN=$STOPPED_MIN"
         echo "# To replay it, run the check once per line below, oldest first, with FREE_SPACE_NOW and FREE_SPACE_BYTES set to that line's two numbers, the settings above and a FREE_SPACE_STATE_DIR of its own."
         printf '%s\n' "$series"
       } 2>/dev/null > "$tmp" && mv -f "$tmp" "$name" 2>/dev/null; then
      # The claim's own write may have failed (above); record the episode now the copy is kept.
      [ -s "$EPISODE" ] || write_episode "$now" "$rc" "$now" "$rc"
      LATEST_COPY="$name"; keep_copy_note; return 0
    fi
    rm -f "$tmp" 2>/dev/null
    why="writing it failed"
  fi
  rm -f "$EPISODE" 2>/dev/null
  echo "claude-sync: could not keep a copy of the readings behind this warning in ${WARN_DIR:-<no folder>} ($why), so they are gone once they are $WINDOW_HOURS hour(s) old."
}

keep_copy_note(){
  [ "$REPORT" -eq 1 ] && [ -n "$LATEST_COPY" ] || return 0
  echo "claude-sync: the readings behind this warning are kept in $LATEST_COPY, deleted after $KEEP_DAYS days."
}

# ---------- did it ever go back up? ----------
# A SAWTOOTH IS NOT A FALL (claude-config#436). The rate used to come from the oldest reading and
# the newest, and every reading in between was kept and then ignored, so two points set the verdict
# however the disk behaved between them.
#
# That is not a rare shape, it is the ordinary one: an Xcode test build takes tens of GB and gives
# every one of them back when it finishes. Measured on 2026-09-18, three notices went out in a
# morning claiming 23, 135 and 163 GB an hour while the disk sat far above the floor the whole time.
#
# A rate is a claim about a TREND, and a series that recovered has no trend BEFORE the recovery.
# So the trend is measured only from the readings SINCE the last recovery.
#
# NOT "refuse once it has ever recovered", which was the first version of this fix and was wrong in
# the costly direction: a recovery is exactly what a finishing build looks like, so a genuine fill
# starting afterwards, a backup say, went unreported for up to the whole window. That is the failure
# this warning exists to prevent, and it is the shape L695 names: stand down on recent samples, never
# on an aggregate that cannot let go of an old event.
#
# AFTER A RECOVERY, TWO READINGS ARE NOT ENOUGH. The machine has just shown it gives space back, and
# two points after a recovery are one tooth of the same sawtooth: the 150 then 86 in the fixture is
# a build taking its space again, not a trend. So a segment that follows a recovery needs at least
# three readings falling together before it is believed (L656: several samples, never one pair).
# A series that has NOT recovered keeps the two reading rate it always had, because nothing has
# shown that machine is oscillating.
#
# Sorted by time rather than trusted to be in order: the file is appended to, but a clock that
# moved or a run with a pinned time can put a line out of sequence, and comparing unsorted readings
# would invent a recovery that never happened.
recovered=0
seg_t=""; seg_b=""; seg_n=0
seg_lines=""   # every reading of the current segment, oldest first, for the persistence rule below
_prev_b=""
# Kept whole, because a warning's copy of its readings is this same series (claude-config#3157).
series="$(printf '%s%s %s\n' "$kept" "$now" "$free_bytes" | sort -n -k1,1)"

# A GIVE BACK THAT IS TAKEN AGAIN IS NOT A RECOVERY (claude-config#3636). The rule above restarted
# the trend at every rise of more than FREE_SPACE_RECOVERY_GB, however briefly it lasted. Measured on
# 2026-11-25 on Daniels-MacBook-Pro-2 (the fixture check-free-space-fixtures/2026-11-25-drop-then-flat
# .readings): free space fell from 67.1 GB at 10:25 AM ET to 55.7 GB at 11:10, about 15 GB an hour,
# which reaches zero in under four hours, and gave back 1 to 3 GB three times on the way (60.4 to
# 63.2 GB at 10:58, 58.3 to 59.5 GB at 11:05, 55.7 to 58.0 GB at 11:15). Each rise restarted the
# trend, no stretch lasted the 30 minutes a fall needs before it is projected, and the check exited 0
# at every reading from 10:58 on.
#
# So a rise is a recovery only while it is not taken back: if, within FREE_SPACE_GIVEBACK_MIN minutes
# of it (default the persistence window, 30), free space falls to the level it rose FROM or lower,
# the give back did not last, and the trend runs on across it. The 10:58 and 11:05 rises were taken
# back within minutes and no longer restart it; the 11:15 one held, and still does.
#
# WHY "TO THE LEVEL IT ROSE FROM", NOT "TO WITHIN FREE_SPACE_RECOVERY_GB OF IT". Both were replayed
# on 2026-11-26, with every warning kept on Daniels-MacBook-Pro-2 (nine files, 696 readings) and the
# fixture above (97). The margin also counted as taken back a 1.1 GB rise at 2:13 AM ET on
# 2026-11-22 that held 0.6 to 1.1 GB above where it rose from: the trend then ran back to midnight,
# and seven readings between 3:25 and 3:35 AM, 24.6 to 25.8 GB free and falling about 9 GB an hour,
# went from exit 4 to 0 (with one more on 2026-11-21). Falling back to the level it rose from turned
# no warning silent, and warned at five readings of the 2026-11-25 fall, 11:01 to 11:10 AM.
#
# A RISE NOT YET TAKEN BACK IS STILL A RECOVERY, at the reading it happens and after. Treating a
# rise as no recovery until it had held for the whole window warned on the 2026-11-25 fall from
# 10:58, but went on warning after the fall had stopped at 11:15 (to 11:29), warned at 17 readings
# on 2026-11-18 and 11-19 where the old rule was silent, free space rising 27.5 to 32.8 GB, and broke the
# suite's case that --report after a recovery names the recovery.
# What this costs (L93): a fall broken by give backs is reported only once a give back has been
# taken back, at the first reading at or under the level it rose from: on 2026-11-25 the first
# warning came at 11:01:51 AM, 4 minutes after the 10:58 give back. 0 turns this off, which is the
# rule of #436 as it was: every rise restarts the trend.
# The undone list is every rise's epoch that was taken back, between spaces, for the loop below.
undone=" "
if [ "$GIVEBACK_MIN" -gt 0 ]; then
  undone=" $(printf '%s\n' "$series" | awk -v r="$((RECOVERY_GB * GIB))" -v h="$((GIVEBACK_MIN * 60))" '
    $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { n++; t[n] = $1 + 0; b[n] = $2 + 0 }
    END {
      for (i = 2; i <= n; i++) {
        if (b[i] - b[i - 1] <= r) continue
        for (j = i + 1; j <= n && t[j] <= t[i] + h; j++) if (b[j] <= b[i - 1]) { printf "%d ", t[i]; break }
      }
    }') "
fi
while IFS=' ' read -r _t _b; do
  is_number "${_t:-}" || continue
  is_number "${_b:-}" || continue
  if [ -n "$_prev_b" ] && [ $((_b - _prev_b)) -gt $((RECOVERY_GB * GIB)) ] && [ "${undone#* $_t }" = "$undone" ]; then
    recovered=1; seg_t="$_t"; seg_b="$_b"; seg_n=1; seg_lines=""
  elif [ -z "$seg_t" ]; then
    seg_t="$_t"; seg_b="$_b"; seg_n=1
  else
    seg_n=$((seg_n + 1))
  fi
  seg_lines="$seg_lines$_t $_b
"
  _prev_b="$_b"
done <<EOF
$series
EOF

# The other end of the span starts as the start of the current segment: the oldest reading when
# nothing recovered, the reading the disk recovered TO when something did. After a recovery the rate
# below then moves it to the level that recovery held for FREE_SPACE_PERSIST_MIN minutes (#3153).
# Why no rate is stated, kept for --report, which owes the reader the reason (L540: an absent
# answer carries a measured reason, never membership by failing to match the good case).
no_rate_clause=""
if [ -z "$kept" ]; then
  oldest_t=""
  no_rate_clause=" No rate yet: this is the first reading in the last $WINDOW_HOURS hour(s), so there is nothing to compare it with."
elif [ "$recovered" -eq 1 ] && [ "$seg_n" -lt 3 ]; then
  oldest_t=""
  no_rate_clause=" No rate: free space went back up by more than $RECOVERY_GB GB within the last $WINDOW_HOURS hour(s), which is space being given back, and too few readings have been taken since then to state a trend."
elif [ -n "$seg_t" ] && [ "$seg_t" -lt "$now" ]; then
  oldest_t="$seg_t"; oldest_b="$seg_b"
else
  oldest_t=""
  no_rate_clause=" No rate: there is no earlier reading to compare with."
fi

# ---------- the rate, when there is one worth stating ----------
# ONLY A FALL THAT HAS LASTED IS PROJECTED (claude-config#1754). Measured 2026-10-26 on the work
# MacBook: Claude sessions' pre push checks (lint, a production build and the test suite in a
# temporary tree, plus a local database stack) each took 1.4 to 4.4 GB and gave most of it back
# minutes later, two of them inside 27 minutes (36.0 GB free at 11:00 ET, 36.2 GB at 11:27). The
# recovery rule above helps only once a burst has given its space back. While one was still in
# progress, the oldest reading and the bottom of the dip made a slope, and the warning said "17 GB
# per hour ... zero in about 2 hour(s)" for space that came back within minutes (L36).
#
# So the newer end of the rate is not the latest reading but the MOST free space seen in the last
# FREE_SPACE_PERSIST_MIN minutes (default 30, longer than both bursts measured that morning took to
# fill and give back): the level the disk has stayed at or below for that long, which is the least
# space the disk has been USING over it. A dip that comes back inside the window never lowers it; a
# fall that lasts lowers it, a window late. The rate runs from the start of the segment (after a
# recovery, the least free space in the window from it, #3153) to the reading that set that level,
# and zero is projected from that level, less the time since it.
#
# WHAT THIS COSTS, said rather than hidden (L93): a real fall is not projected until readings span
# the window, so a fast fill starting from nothing is reported up to 30 minutes later than before,
# about 10 GB at the 19 GB an hour of 2026-09-10. The floor does not wait, and it is the warning for
# a disk already nearly full. A push check that holds its space for longer than the window is still
# projected, until it gives the space back and the recovery rule takes over. 0 turns the window off,
# which is the rule as it was before #1754: the latest reading is the newer end.
rate_clause=""
falling_fast=0
if [ -n "$oldest_t" ]; then
  span=$((now - oldest_t))
  if [ "$span" -lt $((MIN_SPAN_MIN * 60)) ]; then
    no_rate_clause=" No rate yet: the readings span only $((span / 60)) minute(s), and a rate is stated only over at least $MIN_SPAN_MIN minutes."
  elif [ "$span" -lt $((PERSIST_MIN * 60)) ]; then
    no_rate_clause=" No rate yet: the readings span only $((span / 60)) minute(s), and a fall is stated only once it has lasted $PERSIST_MIN minutes, longer than a build or push check that gives its space back when it ends."
  else
    # The level held over the window, and when it was last seen. Ties go to the later reading,
    # because the disk was at that level as late as that.
    held_b=""; held_t=""
    while IFS=' ' read -r _t _b; do
      is_number "${_t:-}" || continue
      is_number "${_b:-}" || continue
      [ "$_t" -ge $((now - PERSIST_MIN * 60)) ] || continue
      if [ -z "$held_b" ] || [ "$_b" -ge "$held_b" ]; then held_b="$_b"; held_t="$_t"; fi
    done <<EOF
$seg_lines
EOF
    [ -n "$held_b" ] || { held_b="$free_bytes"; held_t="$now"; }
    # A RISE THAT DOES NOT LAST IS NOT A BASELINE EITHER (claude-config#3153). After a recovery the
    # older end was the reading the disk recovered TO, which nothing required to last. On
    # 2026-11-16 free space jumped from 62 GB to 196 GB for about three minutes and settled at
    # 105 to 106 GB, and the 90 GB between the spike and the flat level was projected as "204.5 GB
    # per hour ... zero in under an hour" for half an hour while nothing moved. So after a recovery
    # the older end is the LEAST free space seen in the PERSIST_MIN minutes from it: the level the
    # recovery held for that long, as the newer end is the level a fall has held. Ties go to the
    # later reading. The window from the recovery has always passed by here, because a span shorter
    # than PERSIST_MIN was refused above. WHAT THIS COSTS (L93): a fall that begins right as a
    # recovery ends is projected up to PERSIST_MIN minutes later than before, about 70 minutes after
    # the recovery rather than 40. A series with no recovery keeps its oldest reading, unchanged,
    # and 0 turns this off with the rest of the window.
    if [ "$recovered" -eq 1 ] && [ "$PERSIST_MIN" -gt 0 ]; then
      _rec_t="$oldest_t"
      while IFS=' ' read -r _t _b; do
        is_number "${_t:-}" || continue
        is_number "${_b:-}" || continue
        [ "$_t" -le $((_rec_t + PERSIST_MIN * 60)) ] || continue
        if [ "$_b" -le "$oldest_b" ]; then oldest_b="$_b"; oldest_t="$_t"; fi
      done <<EOF
$seg_lines
EOF
    fi
    fall=$((oldest_b - held_b))
    span=$((held_t - oldest_t))
    if [ "$fall" -le 0 ] && [ "$recovered" -eq 1 ] && [ "$PERSIST_MIN" -gt 0 ]; then
      no_rate_clause=" It is not falling: free space went back up $(((now - _rec_t) / 60)) minute(s) ago, and the most seen in the last $PERSIST_MIN minutes is as much as the least it held in the $PERSIST_MIN minutes after that, or more, so a rise that did not last is not counted as space lost since."
    elif [ "$fall" -le 0 ]; then
      if [ "$PERSIST_MIN" -gt 0 ]; then
        no_rate_clause=" It is not falling: the most free space seen in the last $PERSIST_MIN minutes is as much as there was $(((now - oldest_t) / 60)) minute(s) ago, or more, so any drop since has not lasted."
      else
        no_rate_clause=" It is not falling: there is as much free space now as there was $(((now - oldest_t) / 60)) minute(s) ago, or more."
      fi
    elif [ "$span" -lt $((MIN_SPAN_MIN * 60)) ]; then
      no_rate_clause=" No rate yet: the fall that has lasted $PERSIST_MIN minutes spans only $((span / 60)) minute(s) of readings, and a rate is stated only over at least $MIN_SPAN_MIN minutes."
    else
      rate_words="$(fs_words $(( fall * 3600 / span )))"
      # Seconds rather than hours, so a fall that empties the disk inside an hour is not rounded down
      # to zero hours and read as no time at all.
      to_zero=$(( held_b * span / fall - (now - held_t) ))
      [ "$to_zero" -ge 0 ] || to_zero=0
      if [ "$span" -ge 3600 ]; then span_words="$((span / 3600)) hour(s)"; else span_words="$((span / 60)) minute(s)"; fi
      if [ "$to_zero" -ge 3600 ]; then zero_words="about $((to_zero / 3600)) hour(s)"; else zero_words="under an hour"; fi
      if [ "$PERSIST_MIN" -gt 0 ]; then
        rate_clause=" It is falling at about $rate_words per hour, measured over $span_words and counting only space that has stayed gone for $PERSIST_MIN minutes, which reaches zero in $zero_words."
      else
        rate_clause=" It is falling at about $rate_words per hour, measured over the last $span_words, which reaches zero in $zero_words."
      fi
      [ "$to_zero" -le $((HORIZON_HOURS * 3600)) ] && falling_fast=1
    fi
  fi
fi

# ---------- a fall that has stopped is stood down on recent readings (claude-config#3608) ----------
# The rate above runs from the start of the segment, which for a drop that happens once and stops
# stays at the level before the drop until that reading ages out of the window. Measured on
# 2026-11-25 on Daniels-MacBook-Pro-2: free space fell from 155.1 GB to 67.2 GB between 9:41 and
# 10:12 AM ET and then held within 1.7 GB until 10:48, and this said "zero in under an hour"
# (exit 4) at every reading from 10:19 to 10:57, and would have gone on to about 3:50 PM. A session
# reads exit 4 as "start nothing", and through the 36 minutes the level held it was a false alarm
# (L36). It is the shape L695 names: an alarm judged by one aggregate over a trailing window cannot
# stand down until the window clears.
#
# So a fall the rule above calls fast is judged again on the last FREE_SPACE_STOPPED_MIN minutes on
# their own (default the persistence window, 30): from the latest reading at least that old to now,
# the most free space seen minus the least, over that span, projected from the least. Every dip in
# there counts as space lost, even one that came back, so this can only overstate the pace. When
# that pace does not reach zero within the horizon, it is not falling fast now, and the warning
# stands down. It can only turn an exit 4 into 0: it never adds a warning, the floor (exit 3) is
# decided below without it, and 0 turns it off, which is the rule as it was.
#
# NOT the recovery margin the issue suggested (stand down once the level holds within
# FREE_SPACE_RECOVERY_GB for 30 minutes). On that day the level moved by 1.5 GB in the 30 minutes
# before 10:45 AM, so a 1 GB margin would still have warned then. A pace judged against the horizon
# is the question the warning asks in the first place.
#
# WHAT THIS COSTS (L93). A fall going at a steady pace fills the last 30 minutes, so it is reported
# at the same reading as before; the suite replays a 19 GB an hour fall, sampled four ways, to the
# same verdict at every reading. What is now reported later is a fall that PAUSES for 30 minutes or
# more and then starts again: before, the stale aggregate was still warning when it restarted; now
# the warning returns once the last 30 minutes reach zero within the horizon, never more than 30
# minutes after the restart, about 9.5 GB at the 19 GB an hour of 2026-09-10 (15 minutes in the
# suite's fixture).
stood_down=""
if [ "$falling_fast" -eq 1 ] && [ "$STOPPED_MIN" -gt 0 ]; then
  _w=$((STOPPED_MIN * 60))
  anc_t=""; r_max=""; r_min=""
  # Sorted oldest first, so the anchor is the LAST reading at least the window old, and the band is
  # every reading from it to now.
  while IFS=' ' read -r _t _b; do
    is_number "${_t:-}" || continue
    is_number "${_b:-}" || continue
    if [ "$_t" -le $((now - _w)) ]; then
      anc_t="$_t"; r_max="$_b"; r_min="$_b"
    elif [ -n "$anc_t" ]; then
      [ "$_b" -gt "$r_max" ] && r_max="$_b"
      [ "$_b" -lt "$r_min" ] && r_min="$_b"
    fi
  done <<EOF
$series
EOF
  if [ -n "$anc_t" ]; then
    r_span=$((now - anc_t)); r_range=$((r_max - r_min))
    if [ "$r_range" -le 0 ] || [ $((r_min * r_span)) -gt $((HORIZON_HOURS * 3600 * r_range)) ]; then
      falling_fast=0
      stood_down=1
    fi
  fi
fi

# The words for a fall that has stood down: how much went, between which times, and how little it
# has moved since. The drop ended at the first reading after the last one more than
# FREE_SPACE_RECOVERY_GB above the recent band, and began at the last reading before that at the
# level the rate above started from. Times are given in ET, as Dan reads every time.
et_time(){ # et_time <epoch>: "9:41 AM", with the day when it is not today's
  local f='%-I:%M %p' w
  [ "$(TZ=America/New_York date -r "$1" '+%Y%m%d' 2>/dev/null || TZ=America/New_York date -d "@$1" '+%Y%m%d' 2>/dev/null)" = \
    "$(TZ=America/New_York date -r "$now" '+%Y%m%d' 2>/dev/null || TZ=America/New_York date -d "@$now" '+%Y%m%d' 2>/dev/null)" ] || f='%a %-I:%M %p'
  w="$(TZ=America/New_York date -r "$1" "+$f" 2>/dev/null || TZ=America/New_York date -d "@$1" "+$f" 2>/dev/null || true)"
  [ -n "$w" ] && printf '%s' "$w" || printf '%s minute(s) before now' "$(((now - $1) / 60))"
}
if [ -n "$stood_down" ]; then
  _tol=$((RECOVERY_GB * GIB)); set_t=""; set_b=""; out_b=""
  while IFS=' ' read -r _t _b; do
    is_number "${_t:-}" || continue
    is_number "${_b:-}" || continue
    if [ "$_b" -gt $((r_max + _tol)) ] || [ "$_b" -lt $((r_min - _tol)) ]; then
      out_b="$_b"; set_t=""; set_b=""
    elif [ -z "$set_t" ]; then
      set_t="$_t"; set_b="$_b"; s_max="$_b"; s_min="$_b"
    else
      [ "$_b" -gt "$s_max" ] && s_max="$_b"
      [ "$_b" -lt "$s_min" ] && s_min="$_b"
    fi
  done <<EOF
$series
EOF
  start_t=""; start_b=""
  if [ -n "$set_t" ] && [ -n "$out_b" ] && [ "$out_b" -gt "$r_max" ] && [ "$oldest_b" -gt $((r_max + _tol)) ]; then
    while IFS=' ' read -r _t _b; do
      is_number "${_t:-}" || continue
      is_number "${_b:-}" || continue
      [ "$_t" -lt "$set_t" ] && [ "$_b" -ge "$oldest_b" ] && { start_t="$_t"; start_b="$_b"; }
    done <<EOF
$series
EOF
  fi
  if [ -n "$start_t" ]; then
    _moved=$((s_max - s_min))
    if [ "$_moved" -gt 0 ]; then _moved_words="has moved by no more than $(fs_words "$_moved")"; else _moved_words="has not moved"; fi
    rate_clause=" That fall stopped at $(et_time "$set_t") ET: $(fs_words $((start_b - set_b))) went between $(et_time "$start_t") and $(et_time "$set_t"), and in the $(((now - set_t) / 60)) minute(s) since free space $_moved_words. At its pace over the last $((r_span / 60)) minute(s) it would not reach zero within $HORIZON_HOURS hour(s)."
  else
    if [ "$r_range" -gt 0 ]; then _moved_words="has moved by no more than $(fs_words "$r_range")"; else _moved_words="has not moved"; fi
    rate_clause=" It is not falling fast now: in the last $((r_span / 60)) minute(s) free space $_moved_words, a pace that would not reach zero within $HORIZON_HOURS hour(s)."
  fi
fi

# ---------- swap, which fills this disk where no folder size reaches (claude-config#1770) ----------
# On 2026-10-26 the disk on Daniels-MacBook-Pro-2 reached 1.1 GB free and the cause was 95 GB of
# swap (`sysctl vm.swapusage`), held by two processes leaking memory: Backblaze's bzserv at 117 GB
# and fseventsd at 105 GB by top's MEM, both running since boot six days earlier. Swap is kept on
# /System/Volumes/VM, a volume of its own that shares the disk's space, so every `du` came back clean
# and this warning named only the symbol cache, which did not exist that day. A restart gave it all
# back.
#
# THE 2% IS MEASURED, AND THIN (L172). Every `sysctl vm.swapusage` reading found in this Mac's Claude
# transcripts (Daniels-MacBook-Pro-2: 96 GB of memory, a 926 GB disk), read on 2026-10-26, falls in
# two clusters with nothing between them. Ordinary days: 0 (2026-10-08, and twice on 2026-10-26 after
# the restart), 0.56 MB (2026-09-25), 136 MB (2026-10-04), all under 0.02% of the disk. Leaking: 34.6
# GB (2026-10-24, the disk at 94% used), 82.6 GB (2026-10-13), 94.7 GB (2026-10-26), 3.7% to 10.2%.
# 2% sits in the empty middle, a hundred times above the highest ordinary reading and under the
# lowest leaking one by almost half, so a small shift in either cluster moves nothing across it. The
# work MacBook has no reading at all, and a Mac with less memory swaps more on an ordinary day, which
# is why every reading is now recorded (below) and why the share is a setting,
# FREE_SPACE_SWAP_SHARE_PCT. On a warning that is already firing its false positive costs little.
# Since #2559 it is also half of a warning of its own on a disk with room, exit 5, where a false
# positive is a notice nobody needed: so that one asks for swap past 90% of its own total as well,
# and the nudge says it once per session (see swap_full).
#
# THE READINGS ARE RECORDED so the 2% can be recalibrated rather than re-argued: the highest reading
# of each day (UTC), with the disk's size, one line per day in <volume>.swap-days, kept per Mac (see
# where it is written, claude-config#1781), the newest 120 days kept. The readings file keeps six
# hours, too short to show an ordinary day. That is a sysctl and an awk on every prompt; `top`, which takes most of a second (0.6 s
# measured on 2026-10-26 at a load average of 159), runs only when swap is over the share AND the
# verdict is low or falling, or swap is nearly full (#2559), and is bounded by FREE_SPACE_TOP_SECONDS (default 2, 0 turns it off),
# its whole process group killed when the bound runs out, so the prompt hook stays inside its 10
# second timeout with the nudge's 6 second Xcode step beside it.
#
# Environment (seams, so the suite never reads this machine's swap or runs its top, L2):
#   FREE_SPACE_SWAP_CMD   an executable printing a `sysctl vm.swapusage` line (default that command)
#   FREE_SPACE_TOP_CMD    an executable printing top's PID COMMAND MEM table (default the real top)
#   FREE_SPACE_DISK_BYTES the disk's size, instead of df's
swap_bytes=""; swap_why=""
if [ -n "${FREE_SPACE_SWAP_CMD:-}" ]; then swap_out="$("$FREE_SPACE_SWAP_CMD" 2>&1)"; else swap_out="$(sysctl vm.swapusage 2>&1)"; fi
# Read from a here string rather than a pipe: awk stops at the first match, and a producer it stops
# reading from is a failure under pipefail that never happened (L183).
# Its total is read from the same line (claude-config#2559): "total = ... used = ...", printed as the
# used bytes and then the total, the total empty when the line has none.
swap_read="$(awk '{
  for (i = 1; i < NF - 1; i++) if (($i == "used" || $i == "total") && $(i + 1) == "=") {
    v = $(i + 2); u = substr(v, length(v)); n = substr(v, 1, length(v) - 1)
    m = (u == "K") ? 1024 : (u == "M") ? 1048576 : (u == "G") ? 1073741824 : (u == "T") ? 1099511627776 : 0
    if (m && n ~ /^[0-9]+(\.[0-9]+)?$/) b[$i] = sprintf("%.0f", n * m)
  }
  if ("used" in b) { print b["used"], (("total" in b) ? b["total"] : ""); exit }
}' <<< "$swap_out" 2>/dev/null || true)"
swap_bytes="${swap_read%% *}"; swap_total="${swap_read#* }"
is_number "$swap_total" || swap_total=""
if ! is_number "$swap_bytes"; then
  _said="${swap_out:-<nothing>}"; _said="${_said//$'\n'/ }"
  swap_bytes=""; swap_why="sysctl vm.swapusage said '${_said:0:120}'"
elif ! is_number "$disk_bytes" || [ "$disk_bytes" -le 0 ]; then
  swap_why="the disk's size could not be read, so swap's share of it is not known"
fi

# Over the share, swap is a measured cause, so the verdict's first line stops saying nothing here
# says what is using the disk (L11: a message claims what was measured, no less and no more).
swap_over=0
cause_clause=" Nothing here says what is using it."
if [ -z "$swap_why" ] && [ $((swap_bytes * 100)) -gt $((disk_bytes * SWAP_SHARE_PCT)) ]; then
  swap_over=1
  cause_clause=" Swap is measured below; nothing here says what else is using it."
fi

# SWAP NEARLY FULL OF ITS OWN TOTAL (claude-config#2559). On 2026-11-09 the personal MacBook had 54
# GB of its 55 GB swap in use, held by fseventsd (86 GB by top's MEM) and Backblaze's bzserv (67 GB),
# with the disk far from its floor, so the notes above (said only on a low or falling disk) said
# nothing, and every push, merge and area check gate timing out for over an hour was read as slow CI.
# So swap past FREE_SPACE_SWAP_FULL_PCT (90, a setting, not a measurement) of its own total is a
# verdict of its own on a disk with room, exit 5, and a sentence beside the holders on one without.
# Its total alone is not enough: macOS adds swap files as it needs them, so a Mac that has just begun
# to swap has a small total that is nearly all used, which is ordinary paging. It must also be past
# the 2% share of the disk above, measured for #1770 (ordinary days under 0.02%, leaking days 3.7% and
# up), so this speaks only where that measured line already says the memory is being held (L36).
swap_full=0
if [ "$swap_over" -eq 1 ] && [ -n "$swap_total" ] && [ "$swap_total" -gt 0 ] \
   && [ $((swap_bytes * 100)) -gt $((swap_total * SWAP_FULL_PCT)) ]; then
  swap_full=1
fi

# The day's highest swap reading, kept so the share above can be recalibrated (L172).
#
# KEPT PER MAC, NOT IN THE TEMPORARY FOLDER (claude-config#1781). The record needs a month of days,
# and beside the readings it would be in TMPDIR, which macOS empties at every restart. So it is
# kept where the warning copies are, by per_mac_dir: ~/.claude/state/free-space-swap-days, which the
# sync never carries, or FREE_SPACE_SWAP_DAYS_DIR, or beside the readings when FREE_SPACE_STATE_DIR
# moved them (every suite does), so no suite writes into the real folder.
#
# CARRIED ONCE FROM WHERE THE VERSION BEFORE KEPT IT. A record still in the temporary folder is
# merged in, a day both hold keeping the higher reading, since each line is that day's highest. It is
# removed only by a later run that finds every one of its days already in the new record, never by
# the run that merged it: a session writing its own reading in the same instant can replace the
# merged file with one read just before it, and the old record is then still there to carry again
# (L5). Two sessions merging at once write the same lines.
#
# A RECORD THAT CANNOT BE KEPT NEVER COSTS THE VERDICT. Its reason is said beside a warning and
# under --report (swap_days_note), never on a prompt with room, which prints nothing; the exit code
# is the same either way. A record that cannot be read is left as it is rather than replaced by
# today alone.
SWAP_DAYS_WHY=""; SWAP_DAYS=""; SWAP_DAYS_CARRY_FAILED=0
SWAP_DAYS_DIR="$(per_mac_dir "${FREE_SPACE_SWAP_DAYS_DIR:-}" "$STATE_DIR" free-space-swap-days)"
SWAP_DAYS_OLD="$STATE.swap-days"
# Prints, per day, the line holding its highest reading from the files given, oldest day first. A
# line that is not "<YYYY-MM-DD> <bytes> ..." is not a reading and is left out.
swap_days_merge(){
  awk 'BEGIN { D = "^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$" }
    $1 ~ D && $2 ~ /^[0-9]+$/ { if (!($1 in v) || $2 + 0 > v[$1] + 0) { v[$1] = $2; s[$1] = ($3 == "" ? "-" : $3) } }
    END { for (d in v) print d, v[d], s[d] }' "$@" | sort
}
# Succeeds when every day of the old record is in the new one with a reading as high. A day older
# than every day in a new record holding its 120 days counts as carried: the cap took it, as it would
# have taken it from the old record, so asking for it again would merge on every prompt for ever.
swap_days_carried(){
  awk 'BEGIN { D = "^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$" }
    FILENAME == ARGV[1] { if ($1 ~ D && $2 ~ /^[0-9]+$/) { have[$1] = $2; n++; if (oldest == "" || $1 < oldest) oldest = $1 }; next }
    $1 ~ D && $2 ~ /^[0-9]+$/ && !(n >= 120 && $1 < oldest) && (!($1 in have) || have[$1] + 0 < $2 + 0) { missing = 1 }
    END { exit missing }' "$SWAP_DAYS" "$SWAP_DAYS_OLD" 2>/dev/null
}
swap_day="$(date -u -r "$now" +%F 2>/dev/null || date -u -d "@$now" +%F 2>/dev/null || true)"
if [ -n "$swap_bytes" ] && [ -n "$swap_day" ]; then
  if [ -z "$SWAP_DAYS_DIR" ]; then
    SWAP_DAYS_WHY="HOME is not set"
  elif ! { [ -d "$SWAP_DAYS_DIR" ] || mkdir -p "$SWAP_DAYS_DIR" 2>/dev/null; }; then
    SWAP_DAYS_WHY="the folder could not be made"
  else
    SWAP_DAYS="$SWAP_DAYS_DIR/$key.swap-days"
    if [ -e "$SWAP_DAYS" ] && [ ! -r "$SWAP_DAYS" ]; then
      SWAP_DAYS_WHY="the record there could not be read, so it was left as it is"
    fi
    # A run cut short between writing a temporary copy and moving it into place leaves the copy here,
    # where no restart empties it, so each one whose writer is no longer running is removed.
    for _sd_left in "$SWAP_DAYS".[0-9]* "$SWAP_DAYS".carry[0-9]*; do
      [ -f "$_sd_left" ] || continue
      _sd_pid="${_sd_left##*.}"; _sd_pid="${_sd_pid#carry}"
      case "$_sd_pid" in ''|*[!0-9]*) continue ;; esac
      [ "$_sd_pid" != "$$" ] && ! kill -0 "$_sd_pid" 2>/dev/null && rm -f "$_sd_left" 2>/dev/null
    done
  fi
  # Compared as files too: the readings folder named as the record's folder in another spelling (a
  # trailing slash, a link, /private/tmp for /tmp) holds this run's own record, never an old one.
  if [ -z "$SWAP_DAYS_WHY" ] && [ "$SWAP_DAYS_OLD" != "$SWAP_DAYS" ] && ! [ "$SWAP_DAYS_OLD" -ef "$SWAP_DAYS" ] \
     && [ -f "$SWAP_DAYS_OLD" ]; then
    if [ -f "$SWAP_DAYS" ] && swap_days_carried; then
      rm -f "$SWAP_DAYS_OLD" 2>/dev/null
    else
      _new="$SWAP_DAYS"; [ -f "$_new" ] || _new=/dev/null
      _tmp="$SWAP_DAYS.carry$$"
      if ! { swap_days_merge "$_new" "$SWAP_DAYS_OLD" | tail -n 120 > "$_tmp" && mv -f "$_tmp" "$SWAP_DAYS"; } 2>/dev/null; then
        rm -f "$_tmp" 2>/dev/null
        # An old record gone by now was removed by another run that found all its days kept.
        [ -e "$SWAP_DAYS_OLD" ] && SWAP_DAYS_CARRY_FAILED=1
      fi
    fi
  fi
  if [ -n "$SWAP_DAYS" ] && { [ -r "$SWAP_DAYS" ] || [ ! -e "$SWAP_DAYS" ]; }; then
    _days=""; _today_max="$swap_bytes"
    if [ -f "$SWAP_DAYS" ]; then
      while IFS=' ' read -r _d _s _rest; do
        [ -n "${_d:-}" ] || continue
        if [ "$_d" = "$swap_day" ]; then
          is_number "${_s:-}" && [ "$_s" -gt "$_today_max" ] && _today_max="$_s"
          continue
        fi
        _days="$_days$_d ${_s:-} ${_rest:-}
"
      done < "$SWAP_DAYS"
    fi
    # Written to a temp file and moved into place, so two sessions writing at once each leave a
    # whole file and a run cut short leaves the one before (L5).
    _tmp="$SWAP_DAYS.$$"
    if ! { { printf '%s' "$_days"; printf '%s %s %s\n' "$swap_day" "$_today_max" "${disk_bytes:--}"; } | tail -n 120 > "$_tmp" \
           && mv -f "$_tmp" "$SWAP_DAYS"; } 2>/dev/null; then
      rm -f "$_tmp" 2>/dev/null
      SWAP_DAYS_WHY="${SWAP_DAYS_WHY:+$SWAP_DAYS_WHY; }writing it failed"
    fi
  fi
fi
swap_days_note(){
  [ "$SWAP_DAYS_CARRY_FAILED" -eq 1 ] && echo "claude-sync: could not carry the daily swap readings kept in $SWAP_DAYS_OLD into $SWAP_DAYS, so those days are gone at the next restart, and the month of readings the swap share is to be re-set from (claude-config#1781) is missing them."
  [ -n "$SWAP_DAYS_WHY" ] && echo "claude-sync: could not keep today's swap reading in ${SWAP_DAYS:-${SWAP_DAYS_DIR:-<no folder>}} ($SWAP_DAYS_WHY), so the month of daily readings the swap share is to be re-set from (claude-config#1781) is missing it."
  return 0
}

# How full swap is of its own total, in words, for the swap verdict's first line and the sentence beside the
# holders, so the two say it one way (L118).
swap_full_words(){
  printf '%s used of %s (%s%%), by sysctl vm.swapusage' "$(fs_words "$swap_bytes")" "$(fs_words "$swap_total")" $(( swap_bytes * 100 / swap_total ))
}

swap_note(){
  local swap_words=""
  is_number "${swap_bytes:-}" && swap_words="$(fs_words "$swap_bytes")"
  if [ -n "$swap_why" ] && [ -n "$swap_bytes" ]; then
    # Swap WAS read; only the disk's size was not, so its share cannot be judged. Said as exactly
    # that, never as swap being unread (L11).
    echo ""
    echo "Swap holds $swap_words by sysctl vm.swapusage, but the disk's size could not be read, so whether that is a large share of this disk is not known and the processes holding it are not named here. Swap is kept on /System/Volumes/VM, which shares this disk and which no folder size reaches. To name them:"
    echo '```'
    echo "top -l 1 -o mem -n 10 -stats pid,command,mem,time"
    echo '```'
    return 0
  fi
  if [ -n "$swap_why" ]; then
    echo ""
    echo "Could not read swap here ($swap_why), so whether memory is filling this disk is not known. Swap is kept on /System/Volumes/VM, which shares this disk and which no folder size reaches. To read it:"
    echo '```'
    echo "sysctl vm.swapusage"
    echo '```'
    return 0
  fi
  [ "$swap_over" -eq 1 ] || return 0
  local pct=$(( (swap_bytes * 1000 / disk_bytes + 5) / 10 )) holders=""
  echo ""
  # Under verdict 5 the first line has already said how much swap there is and of what total, so it
  # is not said twice (L605); on a low or falling disk it is said here, and its fullness beside it.
  if [ "${1:-}" != full ]; then
    echo "Swap holds $swap_words, about $pct% of this disk, by sysctl vm.swapusage. More than $SWAP_SHARE_PCT% is memory that processes are holding rather than ordinary paging, and it is kept on /System/Volumes/VM, which shares this disk and which no folder size reaches."
    [ "$swap_full" -eq 1 ] && echo "That is $(( swap_bytes * 100 / swap_total ))% of swap's own total of $(fs_words "$swap_total"), so swap is nearly full as well."
  fi
  if [ "$TOP_SECONDS" -eq 0 ]; then
    echo "Naming the processes holding it is turned off here (FREE_SPACE_TOP_SECONDS=0)."
  else
    # The bound is lib/bounded-run.sh's, the one copy the nudge's Xcode step uses too. Read only
    # here, on the rare path that needs it, so an ordinary prompt pays nothing for it.
    local here="."
    case "${BASH_SOURCE[0]}" in */*) here="${BASH_SOURCE[0]%/*}" ;; esac
    . "$here/lib/bounded-run.sh" 2>/dev/null || bounded_run() { BOUNDED_OUT="lib/bounded-run.sh is missing, so top was not run"; BOUNDED_RC=127; }
    if [ -n "${FREE_SPACE_TOP_CMD:-}" ]; then
      bounded_run "$TOP_SECONDS" "$FREE_SPACE_TOP_CMD"
    else
      bounded_run "$TOP_SECONDS" top -l 1 -o mem -n 5 -stats pid,command,mem
    fi
    if [ "$BOUNDED_RC" -eq 124 ]; then
      echo "top did not answer within ${TOP_SECONDS}s, so the processes holding it are not named here."
    else
      # After the PID COMMAND MEM header: the pid first, MEM last, and the command between them,
      # which can hold spaces ("Google Chrome He"). top marks a value that moved with + or -.
      holders="$(awk '
        found && $1 ~ /^[0-9]+$/ && NF >= 3 {
          mem = $NF; sub(/[+-]$/, "", mem); cmd = $2
          for (i = 3; i < NF; i++) cmd = cmd " " $i
          printf "  %s (pid %s): %s\n", cmd, $1, mem
          if (++n >= 5) exit
        }
        $1 == "PID" && $2 == "COMMAND" { found = 1 }' <<< "$BOUNDED_OUT" 2>/dev/null || true)"
      if [ -n "$holders" ]; then
        echo "Nothing here measured whose swap it is; these hold the most memory now by top's MEM, which counts pages swapped out to disk (ps's resident size cannot see them):"
        printf '%s\n' "$holders"
      else
        echo "top named no process (it exited $BOUNDED_RC), so the processes holding it are not named here."
      fi
    fi
  fi
  echo "Swap is given back only when the memory is: restarting the process holding it (quitting its app, or restarting its service), or restarting the Mac, frees the space. Deleting files does not."
  # Both holders on 2026-10-26 and 2026-11-09 (fseventsd, Backblaze's bzserv) were services running
  # as root (#1770, #2559). Named in no sentence here, which names only what top measured.
  echo "Restarting a service that runs as root needs Dan's password (sudo), so it is his to run, never a session's. To list the holders again:"
  echo '```'
  echo "top -l 1 -o mem -n 10 -stats pid,command,mem,time"
  echo '```'
}

# ---------- the one known cause, named only when the verdict is low or falling ----------
# The commands below always name the REAL folder, whatever the seam points at, because they are
# for Dan to paste; the seam only decides whether the folder exists and what its change time is.
SYMBOL_CACHE="${FREE_SPACE_SYMBOL_CACHE:-/System/Library/Caches/com.apple.coresymbolicationd}"
REAL_SYMBOL_CACHE=/System/Library/Caches/com.apple.coresymbolicationd
symbol_cache_note(){
  [ -d "$SYMBOL_CACHE" ] || return 0
  local changed="" age age_words=""
  # GNU first, then BSD: on macOS `stat -c` refuses and the BSD form answers. Anything that is not a
  # number, or lies in the future, is treated as unread, and then no time is stated at all (L11).
  changed="$(stat -c %Y "$SYMBOL_CACHE" 2>/dev/null || stat -f %m "$SYMBOL_CACHE" 2>/dev/null || true)"
  if is_number "$changed" && [ "$changed" -le "$now" ]; then
    age=$((now - changed))
    if [ "$age" -ge 172800 ]; then age_words="$((age / 86400)) day(s) ago"
    elif [ "$age" -ge 3600 ]; then age_words="$((age / 3600)) hour(s) ago"
    else age_words="$((age / 60)) minute(s) ago"; fi
  fi
  echo ""
  echo "Nothing measured it, but one suspect is worth checking because it has filled a disk before: $REAL_SYMBOL_CACHE, macOS's symbol cache, which reached 194 GB on Daniels-MacBook-Pro-2 on 2026-10-04. macOS adds to it whenever a crash report is written or a process is sampled, and each new build of an app that crashes or is sampled can add another copy. It is a cache macOS rebuilds when it needs it (coresymbolicationd(8)), so clearing it should cost only the time to rebuild it. Only an administrator can read its size, so this check cannot say how big it is now, or whether it is the cause."
  if [ -n "$age_words" ]; then
    echo "A file was last added to it or removed from it $age_words. That says it has been in use, not how much it holds."
  fi
  echo "First see its size (asks for your Mac password):"
  echo '```'
  echo "sudo du -sh $REAL_SYMBOL_CACHE"
  echo '```'
  echo "Only if that shows it is large, and you decide to clear it, this empties the folder (hidden files included) and keeps the folder itself:"
  echo '```'
  echo "sudo find $REAL_SYMBOL_CACHE -mindepth 1 -delete"
  echo '```'
}

# ---------- a process left running with no parent, named only when the verdict is low or falling ----------
# On 2026-11-24 a builder agent's harness started generated command texts with `bash -c` and no time
# limit. 19 never ended, and after the agent ended they ran on with no parent for about 90 minutes,
# churning here document temp files: free space fell from 68.7 GB to 26.3 GB at up to 24 GB an hour,
# through the file event log and swap. Nothing under the home folder grew, so no folder size pointed
# at them (claude-config#3561). This names a process of that shape; it never stops one, and says
# that whether to is Dan's decision (the issue's second open question).
#
# THE RULE, each term measured on this Mac's process table on 2026-11-26 (the personal MacBook, 967
# processes, load average 34 to 385; the numbers are in the pull request for #3561):
#   - NO PARENT is parent 1 AND a process group whose leader is gone. Parent 1 alone is nothing on
#     macOS: launchd is the parent of 905 of the 967, every app and daemon. A launchd job leads its
#     own group (pgid = pid: 889 of the 905), and 12 more had a living leader (9 of them Backblaze's
#     bztransmit, beside the bzserv that leads it). A process a Bash tool shell started keeps that
#     shell's group after the shell ends (5 of 5, measured for agent-leftovers.py on 2026-11-25, and
#     again here on two stand in shells), so its leader is the one thing gone. 4 of the 905 matched,
#     every one a crashpad handler.
#   - A LONG TIME is the check's own FREE_SPACE_MIN_SPAN_MIN (10 minutes), the shortest span a fall
#     is stated over: a process younger than that cannot have been running across the fall the
#     warning measured. The 11-24 shells were 90 minutes old.
#   - STEADY PROCESSOR USE is processor time (ps -S, which adds the time of children it has reaped)
#     of at least ORPHAN_SHARE_PERMILLE thousandths of the time it has been alive. The 4 crashpad
#     handlers had used 0 seconds in about 30 hours. Two stand in shells started the 11-24 way used
#     28% (writing their here string files themselves) and 0.43% (running cat for each, where most
#     of the cost is in the children). 1 in 1,000 sits between them, and it is a setting chosen from
#     those, not a measurement of a boundary (L172). Of the 881 parent 1 processes 10 minutes old,
#     the 90th percentile was 0.08%, so the group rule, not this one, is what keeps daemons out.
#   The processor term is also what keeps out crashpad handlers, which match the group rule.
#
# NOT SEEN: a process that left its shell's group (setsid, a time limit runner that makes a group of
# its own) leads its group and looks like a launchd job, the limit agent-leftovers.py records too;
# and a group id taken again by an unrelated process makes the leader look alive.
#
# COST: nothing on a disk with room, where this is never called. On a warning, one ps of the whole
# table, 40 to 70 ms in 7 runs at a load average of 306 on 2026-11-26, bounded by
# FREE_SPACE_PS_SECONDS (default 1) with its process group killed, so the prompt hook stays inside its
# 10 second timeout beside top's 2 and the Xcode step's 6.
#
# Environment (seams, so the suite never reads this machine's table, L2):
#   FREE_SPACE_PS_CMD      an executable printing `ps -axS -o pid=,ppid=,pgid=,etime=,time=,ucomm=`
#   FREE_SPACE_PS_SECONDS  the bound on it (default 1; 0 turns the reading off)
# The ages are read by lib/suite-pile.sh's etime_secs and said by its etime_units, the one copy of
# ps's time formats (claude-config#3033); the bound is lib/bounded-run.sh's.
ORPHAN_SHARE_PERMILLE=1
orphan_note(){
  local seconds="${FREE_SPACE_PS_SECONDS:-1}" why="" found="" said="" pids="" shown
  # Zero written any way (0, 00) is off; anything else not a whole number is bounded_run's to refuse.
  case "$seconds" in
    ''|*[!0]*) ;;
    *) echo ""
       echo "Looking for a process left running with no parent is turned off here (FREE_SPACE_PS_SECONDS=0)."
       return 0 ;;
  esac
  # The folder the check found its own library in at the top (_fs_here), never derived again.
  . "$_fs_here/lib/bounded-run.sh" 2>/dev/null || bounded_run() { BOUNDED_OUT="lib/bounded-run.sh is missing, so ps was not run"; BOUNDED_RC=127; }
  . "$_fs_here/lib/suite-pile.sh" 2>/dev/null
  if [ -z "${SUITE_PILE_AWK_ETIME:-}" ]; then
    why="lib/suite-pile.sh, which reads ps's times, is missing"
  else
    if [ -n "${FREE_SPACE_PS_CMD:-}" ]; then
      bounded_run "$seconds" "$FREE_SPACE_PS_CMD"
    else
      bounded_run "$seconds" env LC_ALL=C ps -axS -o pid=,ppid=,pgid=,etime=,time=,ucomm=
    fi
    case "$BOUNDED_RC" in
      0) ;;
      124) why="ps did not answer within ${seconds}s" ;;
      125) why="FREE_SPACE_PS_SECONDS is '$seconds', not a whole number of seconds, so ps was not run" ;;
      *) said="${BOUNDED_OUT:-<nothing>}"; said="${said//$'\n'/ }"; why="ps exited $BOUNDED_RC and said '${said:0:120}'" ;;
    esac
  fi
  if [ -z "$why" ]; then
    # pid ppid pgid etime time ucomm. ps writes processor time as minutes:seconds.hundredths, so the
    # hundredths go before etime_secs reads it.
    # The name is printed into the session, so no argument may reach it. ucomm is the kernel's short
    # name (at most 16 characters, never arguments); comm would be argv[0], which a process that sets
    # its own title (node under npm exec) fills with its whole command line. In case a ps answers
    # with more than ucomm, only the first word is kept (an argument starts after a space), then its
    # last path piece, only the characters a program name needs, and at most 16 of them.
    found="$(LC_ALL=C awk -v minage=$((MIN_SPAN_MIN * 60)) -v permille="$ORPHAN_SHARE_PERMILLE" "$SUITE_PILE_AWK_ETIME"'
      NF >= 6 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ {
        n++; alive[$1] = 1; pid[n] = $1; ppid[n] = $2; pgid[n] = $3; et[n] = $4
        t = $5; sub(/\.[0-9]+$/, "", t); cpu[n] = etime_secs(t)
        k = split($6, part, "/"); nm = part[k]
        gsub(/[^A-Za-z0-9._+-]/, "", nm); nm = substr(nm, 1, 16)
        name[n] = (nm == "" ? "unprintable name" : nm)
      }
      END {
        if (!n) { print "NOROWS"; exit }
        for (i = 1; i <= n; i++) {
          if (ppid[i] != 1 || pgid[i] == pid[i] || (pgid[i] in alive)) continue
          age = etime_secs(et[i])
          if (age <= 0 || age < minage || cpu[i] < 0 || cpu[i] * 1000 < age * permille) continue
          printf "%s\t%s\t%s\t%.1f\n", pid[i], name[i], etime_units(et[i]), cpu[i] * 100 / age
        }
      }' <<< "$BOUNDED_OUT" 2>/dev/null)" || why="its table could not be read"
    [ "$found" = NOROWS ] && why="ps printed no row that could be read"
  fi
  if [ -n "$why" ]; then
    echo ""
    echo "Could not read the process table ($why), so whether a process left running with no parent is behind this is not known. No folder size shows one."
    return 0
  fi
  [ -n "$found" ] || return 0
  echo ""
  echo "Nothing measured what these write, so each is a suspect, not a measured cause. Each has no parent (its parent and the shell that led its group are gone), has run at least $MIN_SPAN_MIN minute(s), and has used the processor over that time (each share below is an average since it started, not a reading of now): the shape that filled the disk on Daniels-MacBook-Pro-2 on 2026-11-24, when shells a builder agent's commands had started ran on for 90 minutes and no folder size showed them."
  shown=0
  while IFS=$'\t' read -r _pid _name _age _share; do
    [ -n "$_pid" ] || continue
    pids="${pids:+$pids,}$_pid"
    shown=$((shown + 1))
    [ "$shown" -le 10 ] && echo "  $_name (pid $_pid): running $_age, $_share% of one processor on average"
  done <<< "$found"
  [ "$shown" -gt 10 ] && echo "  and $((shown - 10)) more, listed by the command below."
  echo "Whether to stop any of them is Dan's decision, and nothing here stops anything. To list them again (this only reads):"
  # By short name, never the command line: what a session runs here lands in its transcript, and an
  # argument can hold a secret.
  echo '```'
  echo "ps -o pid,ppid,etime,time,ucomm -p $pids"
  echo '```'
}

# ---------- what the last disk-clean scan found that is still there to remove (claude-config#1809) ----------
# A warning that the disk is nearly full, while a scan from two days ago already found 14 GB that
# could go, leaves Dan to find that out again. So a low or falling verdict adds ONE line: the total
# disk-clean's last scan offered that disk-remove has not marked removed, how old that scan is, and
# /disk-clean. It is said only on a warning, never on a disk with room.
#
# THE LINE IS AN EXTRA, NEVER A CONDITION. A record that is missing, unreadable, cut off before its
# closing line, holding an item line it cannot read, missing scanned_at, dated in the future, or 7
# days old or more adds nothing, and nothing here can change the verdict or the exit code: this
# function only prints, and every way out of it is a return. A record with an item it cannot read
# is refused whole rather than totalled without that item, because the layout's own rule is that an
# unreadable part is never read as a smaller scan (lib/disk-clean-record.sh, L211).
#
# UNREAD IS NEVER 0 (L90). An offerable item with no bytes, or whose size is partial, denied or
# unread rather than measured or reported, makes the total "at least" that much; offerable items
# with no size read at all are counted as items, never as 0 GB. That rule has one copy,
# lib/disk-clean-units.sh's DCU_AWK_TALLY and dcu_total_kind, which disk-clean's scan totals by
# too (#1866).
#
# PART IN iCLOUD IS SAID, NEVER SIZED. The scan never reads a folder iCloud keeps only in the cloud
# (reading it makes iCloud download it), so an item with one beneath it is sized from what is stored
# on this Mac alone and flagged icloud-only-part (lib/disk-clean-record.sh). The total is right about
# this Mac; the line adds how many offered items have such a part, in the review page's words ("kept
# only in iCloud", L118), and that the part was not measured, with no figure for it (L11). Only
# sized items are counted, because the note qualifies the total: an item with no size is not in it
# at all, and the total already says "at least" for it.
#
# ONLY ON THE WARNING, AND READ ONCE PER RECORD. Every prompt runs this hook, so nothing here runs
# on a disk with room. Reading the record goes through lib/disk-clean-record.sh, which owns the
# layout (L370), and costs about 0.14 ms an item: 0.76 s for a 5,264 item record, measured
# 2026-10-28, on every prompt for as long as the disk stays low. So the tally (scanned_at and the
# counts below) is kept in <state dir>/disk-clean-tally, keyed on the record's inode, modification
# time, size and path, and the record is read again only when one of those moves (L431: one stat is far
# cheaper than the read). Every writer of the record renames a new file into place (dcr_write,
# dcr_mark), so even a mark that keeps the size inside the same second is a new inode. A kept tally
# that is not nine numbers (one kept in the eight number form from before the iCloud count, too) is
# read past, never shown. Sizes are worded by lib/disk-clean-units.sh,
# the one copy disk-clean's scan and disk-remove use.
#
# Environment: FREE_SPACE_SCAN_RECORD, the record to read (default ~/.claude/state/disk-clean/
# last-scan.json, where disk-clean's scan writes it), so the suite never reads this Mac's (L2).
scan_note(){
  local record="${FREE_SPACE_SCAN_RECORD:-${HOME:-}/.claude/state/disk-clean/last-scan.json}"
  [ -f "$record" ] && [ -r "$record" ] || return 0
  local at age age_words items tally n unsized kib bad partial taken unjudged icloud total kind cloud_note=""
  local stamp="" key="" kept_key="" kept="" _extra="" cache="$STATE_DIR/disk-clean-tally"
  # The libraries beside this hook, by the folder worked out once at the top (_fs_here), so the
  # Slack drafts gate can follow the path past the commands between (claude-config#2538).
  . "$_fs_here/lib/disk-clean-units.sh" 2>/dev/null || return 0
  scan_tally_ok(){ is_number "${at:-}" && is_number "${n:-}" && is_number "${unsized:-}" && is_number "${kib:-}" \
    && is_number "${bad:-}" && is_number "${partial:-}" && is_number "${taken:-}" && is_number "${unjudged:-}" \
    && is_number "${icloud:-}"; }
  # GNU first, then BSD, the order the symbol cache's age is read in above.
  stamp="$(stat -c '%i %Y %s' "$record" 2>/dev/null || stat -f '%i %m %z' "$record" 2>/dev/null || true)"
  [ -n "$stamp" ] && key="$stamp $record"
  if [ -n "$key" ] && [ -f "$cache" ]; then
    { IFS= read -r kept_key; IFS= read -r kept; } < "$cache" 2>/dev/null || true
  fi
  read -r at n unsized kib bad partial taken unjudged icloud _extra <<< "$kept"
  if [ -z "$key" ] || [ "$kept_key" != "$key" ] || [ -n "${_extra:-}" ] || ! scan_tally_ok; then
    . "$_fs_here/lib/disk-clean-record.sh" 2>/dev/null || return 0
    dcr_complete "$record" 2>/dev/null || return 0
    at="$(dcr_header "$record" scanned_at 2>/dev/null)" || return 0
    # Fields of dcr_review_items: id, category, method, target, state, bytes, identity, size, flags,
    # detail. flags is a comma list, so icloud-only-part is matched as a whole entry, never inside icloud.
    # The total is DCU_AWK_TALLY's, the one copy disk-clean's scan totals by (#1866). The items are
    # read first and handed over as a here-string, so a failed read adds nothing rather than a total
    # of whatever came before the failure.
    items="$(dcr_review_items "$record" 2>/dev/null)" || return 0
    tally="$(awk -F "$DCR_SEP" "$DCU_AWK_TALLY"'
      $5 == "unreadable" { bad = 1 }
      $5 == "removed" || $5 == "trashed" || $5 == "truncated" || $5 == "gone" { taken++ }
      index($5, "unmeasured: ") == 1 { unjudged++ }
      $5 == "offerable" {
        dcu_tally("", $6, $8)
        if ($6 != "") { nf = split($9, f, ","); for (i = 1; i <= nf; i++) if (f[i] == "icloud-only-part") { cloud++; break } }
      }
      END { printf "%s %d %d %d %d\n", dcu_tally_line(""), bad, taken, unjudged, cloud }' <<< "$items")" || return 0
    read -r n unsized kib partial bad taken unjudged icloud <<< "$tally"
    scan_tally_ok || return 0
    if [ -n "$key" ]; then
      { printf '%s\n' "$key"; printf '%s %s %s %s %s %s %s %s %s\n' "$at" "$n" "$unsized" "$kib" "$bad" "$partial" "$taken" "$unjudged" "$icloud"; } > "$cache.$$" 2>/dev/null \
        && mv -f "$cache.$$" "$cache" 2>/dev/null || rm -f "$cache.$$" 2>/dev/null || true
    fi
  fi
  [ "$bad" = 0 ] || return 0
  [ "$at" -le "$now" ] || return 0
  age=$((now - at))
  [ "$age" -lt $((7 * 86400)) ] || return 0
  if [ "$age" -ge 86400 ]; then age_words="$((age / 86400)) day(s) ago"
  elif [ "$age" -ge 3600 ]; then age_words="$((age / 3600)) hour(s) ago"
  else age_words="$((age / 60)) minute(s) ago"; fi
  kind="$(dcu_total_kind "$n" "$unsized" "$partial")"
  # Nothing left to offer has two causes, said apart (L11): its offers were taken, or it made none.
  if [ "$n" -eq 0 ] && [ "$taken" -gt 0 ]; then
    echo "A disk-clean scan taken $age_words has nothing left to offer: everything it found to remove has been removed. To scan again, run /disk-clean."
  elif [ "$n" -eq 0 ] && [ "$unjudged" -gt 0 ]; then
    echo "A disk-clean scan taken $age_words found nothing it could remove, and could not judge $unjudged item(s). To scan again, run /disk-clean."
  elif [ "$n" -eq 0 ]; then
    echo "A disk-clean scan taken $age_words found nothing it could remove. To scan again, run /disk-clean."
  elif [ "$kind" = unknown ]; then
    echo "A disk-clean scan taken $age_words found $n item(s) that it could remove and has not removed yet, but could not read their size. To review them, run /disk-clean."
  else
    total="$(dcu_human "$kib")"
    [ "$icloud" -gt 0 ] && cloud_note=" Part of $icloud item(s) it found is kept only in iCloud: that part was not measured and is not in the total."
    if [ "$kind" = lower ]; then
      echo "A disk-clean scan taken $age_words found at least $total that it could remove and has not removed yet (it could not read every size in full).$cloud_note To review it and choose what goes, run /disk-clean."
    else
      echo "A disk-clean scan taken $age_words found $total that it could remove and has not removed yet.$cloud_note To review it and choose what goes, run /disk-clean."
    fi
  fi
}

# The reason there is no rate is said only under --report. The prompt warning keeps the sentence it
# always had, so a notice on every prompt does not grow a clause nobody asked for.
[ "$REPORT" -eq 1 ] || no_rate_clause=""

# The disk has room (whatever swap says), so the next warning is a new verdict (claude-config#3157).
if [ "$free_gb" -ge "$FLOOR_GB" ] && [ "$falling_fast" -ne 1 ]; then end_episode; fi

if [ "$free_gb" -lt "$FLOOR_GB" ]; then
  verdict_line="claude-sync: only $free_words free on $VOLUME, under the $floor_words floor.$rate_clause$no_rate_clause$cause_clause"
  echo "$verdict_line"
  keep_copy 3 "$verdict_line"
  scan_note
  swap_note
  swap_days_note
  symbol_cache_note
  orphan_note
  exit 3
fi

if [ "$falling_fast" -eq 1 ]; then
  verdict_line="claude-sync: $free_words free on $VOLUME, which is above the $floor_words floor but not for long.$rate_clause$cause_clause"
  echo "$verdict_line"
  keep_copy 4 "$verdict_line"
  scan_note
  swap_note
  swap_days_note
  symbol_cache_note
  orphan_note
  exit 4
fi

# The disk has room, but swap is nearly full of its own total (claude-config#2559, see swap_full):
# memory, not files, so nothing here offers the disk's remedies, and the nudge offers none either.
if [ "$swap_full" -eq 1 ]; then
  # Worded so the nudge finds no " GB free on " figure in it and keys this on the verdict alone: a
  # disk that moves while swap stays full is not a new answer about memory.
  echo "claude-sync: swap is nearly full: $(swap_full_words), while $VOLUME has $free_words to spare, so this is memory that processes are holding, not files."
  swap_note full
  swap_days_note
  [ "$REPORT" -eq 1 ] && echo "claude-sync: $free_words free on $VOLUME, above the $floor_words floor.$rate_clause$no_rate_clause"
  say_room
  exit 5
fi

if [ "$REPORT" -eq 1 ]; then
  echo "claude-sync: $free_words free on $VOLUME, above the $floor_words floor.$rate_clause$no_rate_clause"
  swap_days_note
fi
say_room
exit 0
