#!/usr/bin/env bash
#
# scan.sh: disk-clean's read only scan (claude-config#1806, phase 3 of the Disk cleanup skill).
#
#   bash ~/.claude/skills/disk-clean/scan.sh [--only <category>[,<category>...]]
#   bash ~/.claude/skills/disk-clean/scan.sh --sizes
#
# --sizes (#3235) measures instead how much each kind counted in Claude's share of the disk holds in
# all, offered or not: the kinds whose module carries the line "# claude-share: counted", each
# asked its size call under the same time bound, after the same walk. It prints one line per kind
# on stdout, fields separated by \037:
#   <kind> \037 <KiB, empty when unmeasured> \037 measured|partial: <why>|unmeasured: <why> \037 <what it covers>
# and everything else it says on stderr. It writes no record and is not refused while a removal
# runs, since it changes nothing a removal reads. hooks/claude-share.sh runs it for the low free space
# warning and keeps what it found.
#
# Measures what could be removed, category by category, and writes it to
# ~/.claude/state/disk-clean/last-scan.json (per Mac, never synced) through hooks/lib/
# disk-clean-record.sh, which owns the layout. It NEVER removes anything: removal is
# hooks/lib/disk-remove.sh, run on a plan naming this scan's id and the items Dan ticked, which runs
# each item's category judge again first.
#
# IN ORDER:
#   1. Refuses (exit 75) while a disk-remove run holds its lock, since a new record would orphan the
#      plan that run is working through.
#   2. The Full Disk Access probe: lists ~/Library/Mail, which macOS lets only a process with Full
#      Disk Access read. Reported first, because without it every protected folder reads as
#      permission denied, never as small.
#   3. The one pruned walk of the home folder (scan-lib.sh, dcs_walk), when a category that reads it
#      is asked for.
#   4. Each category module in turn (categories/<name>.sh scan), the Trash first, since its entries
#      must be settled before anything else is moved into it.
#   5. The record, written whole and renamed into place, then a summary.
#
# THE TIME BOUND. macOS has no timeout command, so each category (and the walk) runs as a background
# job under job control, which puts it in a process group of its own, and a watchdog kills that
# whole group when the bound passes (L321): du, find and lsof started by the module die with it. A
# category that ran out is recorded as "unmeasured: timed out after Ns", and the rest go on.
#   DISK_CLEAN_CATEGORY_SECONDS  each category's bound, default 600. Measured on the personal
#                                MacBook on 2026-10-27: build folders, the slowest, took 141 s for 399
#                                folders, 106 s of it du; the bound is about four times that
#   DISK_CLEAN_WALK_SECONDS      the walk's bound, default 900 (measured 24 to 34 s on the personal
#                                MacBook, 2026-10-27)
#
# THE RECORD'S HEADER carries, beyond scan_id and scanned_at: fda (granted, "denied: ..." or
# "unmeasured: ..."), walk (complete, "partial: ..." or "unmeasured: ..."), walk_unreadable (only when
# the walk could not read a folder: each one as "<folder> (<find's reason>)", joined by "; "),
# categories (the ones this
# scan ran, in order), status.<category> (measured or "unmeasured: <why>") and, where a category has
# one, note.<category>. Each item carries id, category, method, target, bytes, state, identity, size
# (measured, partial, reported, denied, unread), flags (credential, icloud, icloud-only-part) and
# detail.
#
# Exit: 0 the record was written (unmeasured categories included); 2 refused or the record could not
# be written; 75 a disk-remove run is removing things now.
#
# bash 3.2 safe. Commands: those scan-lib.sh lists, kill, sleep, and the category modules.
set -uo pipefail

HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
. "$HERE/scan-lib.sh" || { echo "disk-clean scan: scan-lib.sh is missing beside it, so it scanned nothing."; exit 2; }
CATS="$DCS_LIB/categories"
W="$DCS_WORK"

ALL="trash caches xcode build-folders docker playwright claude-temp worktrees forgotten-worktrees transcripts transcript-extras claude-records claude-versions claude-user-temp temp-leftovers gh-cache package-caches runaway-logs forgotten-tools large-files"
WALKERS=" build-folders worktrees forgotten-worktrees runaway-logs forgotten-tools large-files "


LIMIT="${DISK_CLEAN_CATEGORY_SECONDS:-600}"
WALK_LIMIT="${DISK_CLEAN_WALK_SECONDS:-900}"
# The one test of a whole number above zero, 00 included as zero (claude-config#1948), from the hooks
# installed beside the skills. Missing, the shell names the missing function and both are refused.
# shellcheck source=../../hooks/lib/whole-number.sh
. "$HERE/../../hooks/lib/whole-number.sh" 2>/dev/null
. "$HERE/../../hooks/lib/own-group.sh" 2>/dev/null && declare -F og_start og_said >/dev/null \
  || { echo "disk-clean scan: hooks/lib/own-group.sh is missing beside the skills, so it scanned nothing: it starts each category in a process group of its own, which its time bound ends."; exit 2; }
_whole="$(whole_above_zero "$LIMIT")" && LIMIT="$_whole" || { echo "disk-clean scan: DISK_CLEAN_CATEGORY_SECONDS is '$LIMIT', which is not a whole number of seconds, so it scanned nothing."; exit 2; }
_whole="$(whole_above_zero "$WALK_LIMIT")" && WALK_LIMIT="$_whole" || { echo "disk-clean scan: DISK_CLEAN_WALK_SECONDS is '$WALK_LIMIT', which is not a whole number of seconds, so it scanned nothing."; exit 2; }

ONLY=""
CALL=scan
while [ "$#" -gt 0 ]; do
  case "$1" in
    --only) [ "$#" -ge 2 ] || { echo "disk-clean scan: --only takes a comma separated list of categories."; exit 2; }; ONLY="$2"; shift 2 ;;
    --sizes) CALL=size; shift ;;
    -h|--help) awk 'NR > 1 && /^set -uo/ { exit } NR > 1 { print }' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "disk-clean scan: it does not know '$1' (the options are --only and --sizes), so it scanned nothing."; exit 2 ;;
  esac
done
[ "$CALL" = scan ] || [ -z "$ONLY" ] || { echo "disk-clean scan: --sizes measures every Claude kind and takes no --only, so it scanned nothing."; exit 2; }
RUN="$ALL"
if [ -n "$ONLY" ]; then
  RUN=""
  for c in $ALL; do case ",$ONLY," in *",$c,"*) RUN="$RUN${RUN:+ }$c" ;; esac; done
  for c in $(printf '%s' "$ONLY" | tr ',' ' '); do
    case " $ALL " in *" $c "*) ;; *) echo "disk-clean scan: '$c' is not a category (they are: $ALL), so it scanned nothing."; exit 2 ;; esac
  done
fi
# --sizes: the kinds that say they are Claude's, in the scan's order. Their size lines go to fd 3,
# the old stdout, and every other line this prints goes to stderr.
if [ "$CALL" = size ]; then
  RUN=""
  for c in $ALL; do grep -qx '# claude-share: counted' "$CATS/$c.sh" 2>/dev/null && RUN="$RUN${RUN:+ }$c"; done
  [ -n "$RUN" ] || { echo "disk-clean scan: no kind in $CATS says it is counted in Claude's share, so it measured nothing."; exit 2; }
  exec 3>&1 1>&2
fi

# ---------- 1. never while a removal is running ----------
holder="$(readlink "$DCS_STATE/remove.lock" 2>/dev/null)"
case "$CALL:$holder" in
  size:*|*:|*:*[!0-9]*) ;;
  *) kill -0 "$holder" 2>/dev/null && { echo "disk-clean scan: a disk-remove run (pid $holder) is removing things now, and a new scan would replace the record it is working from, so it scanned nothing. Scan again once it has finished."; exit 75; } ;;
esac
mkdir -p "$DCS_STATE" 2>/dev/null || { echo "disk-clean scan: could not make $DCS_STATE, so it scanned nothing."; exit 2; }
T0="$(date +%s)" || { echo "disk-clean scan: could not read the clock, so it scanned nothing."; exit 2; }
SID="scan-$T0-$$"
: > "$W/notes"

# A header value often carries a tool's own words (the first line of its stderr, a path find could
# not read), and dcr_write refuses the WHOLE record over one control character in a header value,
# which is its guard and stays. So each value is cleaned here, the one place every header line is
# noted, before it reaches dcr_write: a tab or newline becomes a space, anything else is dropped
# (#1851). Without it one tab in a tool's error line lost the entire scan.
note() {
  local v="$2"
  v="${v//$'\t'/ }"; v="${v//$'\n'/ }"; v="${v//[[:cntrl:]]/}"
  printf '%s%s%s\n' "$1" "$S" "$v" >> "$W/notes"
}
note host "$(hostname -s 2>/dev/null || hostname 2>/dev/null)"

# ---------- 2. the Full Disk Access probe, first ----------
MAIL="$HOME/Library/Mail"
if [ -d "$MAIL" ]; then
  if ls "$MAIL" >/dev/null 2>"$W/fda.err"; then
    FDA=granted
    echo "Full Disk Access: granted (~/Library/Mail could be listed)."
  else
    why="$(awk 'NR == 1' "$W/fda.err")"
    FDA="denied: ~/Library/Mail could not be listed (${why:-no reason given}), so folders macOS protects are measured as permission denied"
    echo "Full Disk Access: not granted. ~/Library/Mail could not be listed (${why:-no reason given}), so every folder macOS protects reads as permission denied rather than as its size."
  fi
else
  FDA="unmeasured: there is no ~/Library/Mail on this Mac to try, so whether Full Disk Access is granted is not known"
  echo "Full Disk Access: unmeasured. There is no ~/Library/Mail on this Mac to try listing, so whether it is granted is not known."
fi
note fda "$FDA"

# ---------- the time bound ----------
watchdog() { # <marker> <seconds> <process group>
  sleep "$2"
  : > "$1"
  kill -TERM -- "-$3" 2>/dev/null
  sleep 2
  kill -KILL -- "-$3" 2>/dev/null
}
run_module() { # <name>
  export DISK_CLEAN_WORK="$W" DISK_CLEAN_WALK="$W/walk" DISK_CLEAN_WALK_STATE="${WALK_STATE:-}"
  case "$1" in
    walk) dcs_walk ;;
    trash) bash "$CATS/trash.sh" "$CALL" ;;
    caches) bash "$CATS/caches.sh" "$CALL" ;;
    xcode) bash "$CATS/xcode.sh" "$CALL" ;;
    build-folders) bash "$CATS/build-folders.sh" "$CALL" ;;
    docker) bash "$CATS/docker.sh" "$CALL" ;;
    playwright) bash "$CATS/playwright.sh" "$CALL" ;;
    claude-temp) bash "$CATS/claude-temp.sh" "$CALL" ;;
    worktrees) bash "$CATS/worktrees.sh" "$CALL" ;;
    forgotten-worktrees) bash "$CATS/forgotten-worktrees.sh" "$CALL" ;;
    transcripts) bash "$CATS/transcripts.sh" "$CALL" ;;
    transcript-extras) bash "$CATS/transcript-extras.sh" "$CALL" ;;
    claude-records) bash "$CATS/claude-records.sh" "$CALL" ;;
    claude-versions) bash "$CATS/claude-versions.sh" "$CALL" ;;
    claude-user-temp) bash "$CATS/claude-user-temp.sh" "$CALL" ;;
    temp-leftovers) bash "$CATS/temp-leftovers.sh" "$CALL" ;;
    gh-cache) bash "$CATS/gh-cache.sh" "$CALL" ;;
    package-caches) bash "$CATS/package-caches.sh" "$CALL" ;;
    runaway-logs) bash "$CATS/runaway-logs.sh" "$CALL" ;;
    forgotten-tools) bash "$CATS/forgotten-tools.sh" "$CALL" ;;
    large-files) bash "$CATS/large-files.sh" "$CALL" ;;
    *) echo "no such module: $1" >&2; return 2 ;;
  esac
}
# Runs <name> under job control, so it has a process group of its own, with a watchdog that kills
# that group after <seconds>. Sets BOUND_RC and BOUND_TIMED_OUT (1 or empty). Output in $W/<name>.out
# and .err.
run_bounded() { # <name> <seconds>
  local name="$1" secs="$2" pid wpid
  rm -f "$W/$name.timedout"
  BOUND_TIMED_OUT=""
  if ! og_start "$W/$name.said" /dev/null "$W/$name.out" "$W/$name.err" run_module "$name"; then
    BOUND_RC=125
    return 0
  fi
  pid="$OG_PID"
  if ! og_start "$W/$name.watch-said" /dev/null /dev/null /dev/null watchdog "$W/$name.timedout" "$secs" "$pid"; then
    kill -KILL -- "-$pid" 2>/dev/null
    { wait "$pid"; } 2>/dev/null
    og_said "$W/$name.said" "$pid"
    BOUND_RC=125
    return 0
  fi
  wpid="$OG_PID"
  { wait "$pid"; } 2>/dev/null; BOUND_RC=$?
  kill -TERM -- "-$wpid" 2>/dev/null
  { wait "$wpid"; } 2>/dev/null
  og_said "$W/$name.said" "$pid"
  og_said "$W/$name.watch-said" "$wpid"
  [ -e "$W/$name.timedout" ] && BOUND_TIMED_OUT=1
  return 0
}

# ---------- 3. the walk, once ----------
WALK_STATE=""
need_walk=""
for c in $RUN; do case "$WALKERS" in *" $c "*) need_walk=1 ;; esac; done
if [ -n "$need_walk" ]; then
  run_bounded walk "$WALK_LIMIT"
  mv -f "$W/walk.out" "$W/walk" 2>/dev/null || : > "$W/walk"
  if [ -n "$BOUND_TIMED_OUT" ]; then WALK_STATE="unmeasured: timed out after ${WALK_LIMIT}s"
  else WALK_STATE="$(dcs_walk_state "$BOUND_RC" "$W/walk.err")"; fi
  note walk "$WALK_STATE"
  echo "Walk of the home folder: $WALK_STATE."
  # Which folders it could not read, every one in the header and the first ten printed (#1903).
  if [ -s "$W/walk.err" ]; then
    dcs_walk_unreadable "$W/walk.err" > "$W/walk.unread"
    if [ -s "$W/walk.unread" ]; then
      note walk_unreadable "$(awk '{ printf "%s%s", (NR > 1 ? "; " : ""), $0 }' "$W/walk.unread")"
      echo "Folders the walk could not read: $(awk '
        NR <= 10 { printf "%s%s", (NR > 1 ? ", " : ""), $0 }
        END { if (NR > 10) printf ", and %d more", NR - 10; printf "." }' "$W/walk.unread")"
    fi
  fi
fi

# ---------- 4 for --sizes: each Claude kind's size call, one line each, and nothing written ----------
if [ "$CALL" = size ]; then
  for c in $RUN; do
    run_bounded "$c" "$LIMIT"
    line="$(awk -F "$S" -v sep="$S" '
      $1 == "size" && NF == 4 && $2 ~ /^[0-9]+$/ { got = $2 sep $3 sep $4 }
      $1 == "status" && index($2, "unmeasured: ") == 1 { st = $2 }
      END { if (st != "") print sep st sep; else if (got != "") print got }' "$W/$c.out")"
    if [ -n "$BOUND_TIMED_OUT" ]; then line="${S}unmeasured: timed out after ${LIMIT}s$S"
    elif [ "$BOUND_RC" -ne 0 ]; then line="${S}unmeasured: the $c module failed (exit $BOUND_RC$([ -s "$W/$c.err" ] && printf ': %s' "$(awk 'NR == 1' "$W/$c.err")"))$S"
    elif [ -z "$line" ]; then line="${S}unmeasured: the $c module printed no size$S"; fi
    printf '%s%s%s\n' "$c" "$S" "$line" >&3
  done
  exit 0
fi

# ---------- 4. each category ----------
: > "$W/items"
note categories "$RUN"
for c in $RUN; do
  run_bounded "$c" "$LIMIT"
  status="" catnote=""
  awk -F "$S" -v cat="$c" -v sep="$S" -v items="$W/items" -v meta="$W/$c.meta" '
    $1 == "item" {
      if (NF != 10 || $10 != "end" || $2 == "") { cut++; next }
      bad = 0; for (i = 2; i <= 9; i++) if ($i ~ /[\001-\036]/) bad = 1
      if (bad) { ctl++; next }
      n++
      bytes = ($4 ~ /^[0-9]+$/) ? $4 * 1024 : ""
      printf "%s-%d%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n", cat, n, sep, cat, sep, $3, sep, $2, sep, bytes, sep, $6, sep, $9, sep, $5, sep, $7, sep, $8 >> items
      next
    }
    $1 == "status" { st = $2; next }
    $1 == "note" { nt = nt (nt == "" ? "" : " ") $2; next }
    END {
      if (ctl) nt = nt (nt == "" ? "" : " ") "This scan left out " ctl " path(s) holding a control character, which the record cannot carry."
      if (cut) nt = nt (nt == "" ? "" : " ") "This scan left out " cut " line(s) the module did not finish writing."
      printf "%s\n%s\n", st, nt > meta
    }' "$W/$c.out"
  status="$(awk 'NR == 1' "$W/$c.meta")"; catnote="$(awk 'NR == 2' "$W/$c.meta")"
  if [ -n "$BOUND_TIMED_OUT" ]; then status="unmeasured: timed out after ${LIMIT}s"
  elif [ "$BOUND_RC" -ne 0 ]; then status="unmeasured: the $c module failed (exit $BOUND_RC$([ -s "$W/$c.err" ] && printf ': %s' "$(awk 'NR == 1' "$W/$c.err")"))"
  elif [ -z "$status" ]; then status=measured; fi
  note "status.$c" "$status"
  [ -n "$catnote" ] && note "note.$c" "$catnote"
done

# ---------- 5. the record ----------
if ! dcr_write "$DCS_RECORD" "$SID" "$T0" "$W/items" "$W/notes"; then
  echo "disk-clean scan: could not write the record $DCS_RECORD, so this scan cannot be reviewed or acted on."
  exit 2
fi

echo ""
for c in $RUN; do
  status="$(dcr_header "$DCS_RECORD" "status.$c" 2>/dev/null)"
  # UNREAD IS NEVER 0 (L90, L11): totalled and worded by lib/disk-clean-units.sh's tally, the one
  # the low space warning words the same record by (#1809, #1866). An offerable item with no bytes,
  # or whose size was not read in full, makes the total "at least"; when no offerable item's size
  # was read at all, the total is unknown, never 0 KB (#1851).
  line="$(awk -F "$S" -v c="$c" "$DCU_AWK_TALLY"'
    # The items file: id, category, method, target, bytes, state (then identity, size, flags, detail).
    $2 == c {
      n++
      if ($6 == "offerable") dcu_tally(c, $5, $8)
      else if (index($6, "unmeasured: ") == 1) u++; else x++
    }
    END { printf "%d %d %d %s %s", n, x, u, dcu_tally_line(c), dcu_tally_kind(c) }' "$W/items")"
  # n, not offerable, unmeasured, then the tally: offerable, unsized, KiB, partial, and its kind.
  set -- $line
  case "$8" in
    unknown) total="$(dcu_human "")" ;;
    lower) total="at least $(dcu_human "$6")" ;;
    *) total="$(dcu_human "$6")" ;;
  esac
  words="$4 offerable ($total), $2 not offerable, $3 unmeasured"
  if [ "$status" = measured ]; then echo "$(dcr_title "$c"): $words."
  else echo "$(dcr_title "$c"): $status. Found before that: $words."; fi
  n="$(dcr_header "$DCS_RECORD" "note.$c" 2>/dev/null)" && echo "  $n"
done
echo ""
echo "Scan $SID: $(awk 'END { print NR }' "$W/items") item(s), written to $DCS_RECORD."
echo "Nothing was removed."
exit 0
