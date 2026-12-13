#!/usr/bin/env bash
#
# claude-user-temp.sh: disk-clean's Claude named items in the user temp folder (claude-config#3235).
# See scan-lib.sh for the module calls.
# offers: nothing
#
# This config's hooks, the sync and its test suites keep small working files and markers in the user
# temp folder ($TMPDIR, /var/folders/.../T): claude-add-scope-*, claude-stale-worktrees-* (a lock
# among them), claude-sync work folders, .claude-lessons-advisory.*. Each is read by the run or hook
# that made it, some while a run is in progress, and nothing records which run is over, so none is
# offered. Measured on the personal MacBook on 2026-11-18: about 1,050 entries holding 2.2 MB, all
# made since the restart of 2026-11-17, which emptied the folder. So the kind lists no rows (a
# thousand greyed rows for 2 MB would bury the page) and says the count and size in its note.
# Claude Code's own temp folder, claude-<uid>, is the claude-temp kind's and is not counted here, and
# entries under other names are the temp-leftovers kind's, apart from macOS's own (com.apple.* and
# TemporaryItems), which no kind counts. Which folder is the user temp folder
# is dcs_user_temp's answer (scan-lib.sh); when it is not known, the kind is unmeasured. Its size
# call (#3235) sizes the same entries.
# claude-share: counted
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
. "$HERE/../scan-lib.sh" || { echo "unmeasured: scan-lib.sh is missing beside the categories folder"; exit 0; }

# The Claude named entries into ut.paths, one per line, the scan and the size call alike. Sets
# UT, and DCS_UT_WHY when the folder is not known.
ut_paths() {
  local e
  dcs_user_temp
  UT="$DCS_UT"
  : > "$DCS_WORK/ut.paths"
  [ -z "$DCS_UT_WHY" ] || return 0
  for e in "$UT"/claude* "$UT"/.claude*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    [ "${e##*/}" = "claude-$DCS_UID" ] && continue
    printf '%s\n' "$e" >> "$DCS_WORK/ut.paths"
  done
}

do_scan() {
  ut_paths
  if [ -n "$DCS_UT_WHY" ]; then dcs_status "unmeasured: $DCS_UT_WHY"; return 0; fi
  local e n=0 oldest="" m
  while IFS= read -r e; do
    n=$((n + 1))
    m="$(dcs_mtime "$e")"
    [ -n "$m" ] && { [ -z "$oldest" ] || [ "$m" -lt "$oldest" ]; } && oldest="$m"
  done < "$DCS_WORK/ut.paths"
  [ "$n" -gt 0 ] || return 0
  dcs_measure "$DCS_WORK/ut.paths" > "$DCS_WORK/ut.sized"
  local p kib size ident total=0 short=""
  while IFS="$S" read -r p kib size ident; do
    case "$kib" in ''|*[!0-9]*) short=1 ;; *) total=$((total + kib)) ;; esac
    [ "$size" = measured ] || short=1
  done < "$DCS_WORK/ut.sized"
  dcs_note "$n entries in the user temp folder are named for Claude Code or this config, holding $([ -n "$short" ] && printf 'at least ')$(dcu_human "$total"), the oldest from $(dcs_date "${oldest:-0}"). None is offered: each is a hook's or a test run's working file, read by the run that made it."
}

case "${1:-}" in
  scan) do_scan ;;
  judge) echo "not offerable: the user temp folder's Claude named entries are working files of hooks and test runs, read by the run that made them, so none is offered" ;;
  size) ut_paths
        if [ -n "$DCS_UT_WHY" ]; then dcs_status "unmeasured: $DCS_UT_WHY"
        else dcs_size "$DCS_WORK/ut.paths" "the Claude named entries in the user temp folder, $UT"; fi ;;
  *) echo "usage: claude-user-temp.sh scan | claude-user-temp.sh judge <target> | claude-user-temp.sh size" >&2; exit 2 ;;
esac
