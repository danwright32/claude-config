#!/usr/bin/env bash
# claude-share: counted
set -uo pipefail
HERE="${BASH_SOURCE[0]%/*}"; [ "$HERE" != "${BASH_SOURCE[0]}" ] || HERE=.
. "$HERE/../scan-lib.sh" || { echo "unmeasured: scan-lib.sh is missing beside the categories folder"; exit 0; }

ROOT="$DCS_CLAUDE_TMP"
IDS="$DCS_WORK/ct.ids"; CWDS="$DCS_WORK/ct.cwds"
OWNERS="$DCS_WORK/ct.owners"; OWNERS_READ=""; OWN_WHY=""
KEPT="$DCS_STATE/scratchpad-owners"; SCANNING=""

read_map() {
  MAP_WHY=""
  if ! dcs_sessions "$IDS" "$CWDS"; then MAP_WHY="the session map could not be read ($DCS_WHY)"; return; fi
  [ -s "$IDS" ] && return
  dcs_claude_running
  case $? in
    0) MAP_WHY="the session map (~/.claude/sessions) is empty while Claude Code is running, so no folder can be told abandoned" ;;
    2) MAP_WHY="the session map (~/.claude/sessions) is empty, and whether Claude Code is running could not be read" ;;
  esac
}
is_uuid() {
  case "$1" in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) return 0 ;;
  esac
  return 1
}
read_owners() {
  [ -z "$OWNERS_READ" ] || return 0
  OWNERS_READ=1
  local root="$1" w="$DCS_WORK/ct" rc
  local which=( "$HOME/.claude/projects" -mindepth 2 -maxdepth 2 -name '*.jsonl' ! -type d -mtime -"$DCS_TRANSCRIPT_DAYS" )
  : > "$OWNERS"; : > "$w.was"; : > "$w.rows"
  [ -d "${which[0]}" ] || return 0
  if [ -z "$SCANNING" ] && [ -e "$KEPT" ]; then
    sed '$d' "$KEPT" > "$w.was" 2>/dev/null
    if [ "$(awk 'END { print }' "$KEPT" 2>/dev/null)" != "end$S$(kept_sum "$w.was")" ] || [ "$(awk 'NR == 1' "$w.was")" != "owners$S$root" ]; then
      OWN_WHY="what the scan kept of the session transcripts is damaged ($KEPT; a new scan writes it again)"; return
    fi
  fi
  if stat -c '%d:%i' / >/dev/null 2>&1; then
    find "${which[@]}" -exec stat -c "%n$S%s:%i:%.9Z:%.9Y" {} + > "$w.now" 2> "$w.err"; rc=$?
  else
    find "${which[@]}" -exec stat -f "%N$S%z:%i:%Fc:%Fm" {} + > "$w.now" 2> "$w.err"; rc=$?
  fi
  owners_read_whole "$rc" || return
  awk -F "$S" 'FILENAME == ARGV[1] { if ($1 == "t") kept[$2 FS $3]; next } !($0 in kept) { print $1 }' "$w.was" "$w.now" > "$w.todo"
  if [ -s "$w.todo" ]; then
    tr '\n' '\000' < "$w.todo" | xargs -0 sh -c 'LC_ALL=C grep -F -H -- "$0" "$@"; [ $? -le 1 ]' "\"scratchpadDirectory\":\"$root/s/" > "$w.rows" 2> "$w.err"; rc=$?
    owners_read_whole "$rc" || return
  fi
  { awk -F "$S" 'FILENAME == ARGV[1] { now[$0]; next } $1 == "t" && ($2 FS $3) in now { same[$2] }
      $1 == "o" && $2 in same { print $2 FS $3 FS $4 FS $5 }' "$w.now" "$w.was" &&
    LC_ALL=C awk -v S="$S" '
      BEGIN { key = "\"scratchpadDirectory\":\"" }
      { at = index($0, ".jsonl:"); id = substr($0, 1, at - 1); sub(/.*\//, "", id)
        rest = substr($0, index($0, key) + length(key))
        own = index($0, "\"attachment\":{\"type\":\"environment\"") && index($0, "\"sessionId\":\"" id "\"")
        print substr($0, 1, at + 5) S substr(rest, 1, index(rest, "\"") - 1) S id S (own ? "own" : "other") }' "$w.rows"
  } > "$OWNERS" || { OWN_WHY="the session transcripts could not all be read (awk failed)"; return; }
  [ -n "$SCANNING" ] || return 0
  { printf 'owners%s%s\n' "$S" "$root"; sed "s/^/t$S/" "$w.now"; sed "s/^/o$S/" "$OWNERS"; } > "$w.keep" &&
    { cat "$w.keep" && printf 'end%s%s\n' "$S" "$(kept_sum "$w.keep")"; } > "$KEPT.$$" && mv -f "$KEPT.$$" "$KEPT" && return 0
  rm -f "$KEPT.$$"
  dcs_note "What the session transcripts say could not be kept in $KEPT, so each ticked scratchpad folder is slower to remove."
}
kept_sum() { shasum "$1" 2>/dev/null | awk 'NF == 2 { print $1; ok = 1 } END { if (!ok) print "no sum for process '"$$"'" }'; }
owners_read_whole() {
  if [ -s "$DCS_WORK/ct.err" ]; then OWN_WHY="the session transcripts could not all be read ($(awk 'NR == 1' "$DCS_WORK/ct.err"))"; return 1; fi
  [ "$1" -eq 0 ] || { OWN_WHY="the session transcripts could not all be read (exit $1)"; return 1; }
}
shared_rules() {
  local t="$1" root="$2" u="${1##*/}" d sid tie ended=""
  if [ "$(CDPATH= cd -P "$t/scratchpad" 2>/dev/null && pwd -P)" != "$root/s/$u/scratchpad" ] || [ ! -O "$t" ] || [ ! -O "$t/scratchpad" ]; then
    V="not offerable: it is not a scratchpad folder of this user's reached without a link"; return
  fi
  V=offerable
  dcs_floor "$t"
  [ "$V" = offerable ] || return 0
  read_owners "$root"
  read_map
  if [ -n "$MAP_WHY" ]; then V="unmeasured: $MAP_WHY"; return; fi
  if [ -n "$OWN_WHY" ]; then V="unmeasured: $OWN_WHY, so whose it is is not known"; return; fi
  while IFS="$S" read -r _ d sid tie; do
    [ "$d" = "$root/s/$u/scratchpad" ] || continue
    if grep -qxF -- "$sid" "$IDS"; then V="not offerable: a live session ($sid) owns it"; return; fi
    [ "$tie" != own ] || ended=1
  done < "$OWNERS"
  [ -n "$ended" ] || V="not offerable: no session's transcript names it (those written in the last $DCS_TRANSCRIPT_DAYS days were read), so whether its session has ended is not known"
}
temp_rules() {
  local t="${1%/}" root_phys grand parent u kind=""
  u="${t##*/}"; parent="${t%/*}"; parent="${parent##*/}"
  root_phys="$(CDPATH= cd -P "$ROOT" 2>/dev/null && pwd -P)" || root_phys=""
  grand="$(CDPATH= cd -P "${t%/*}/.." 2>/dev/null && pwd -P)" || grand=""
  if is_uuid "$u"; then kind=session; elif [ "$parent" = s ]; then kind=shared; fi
  if [ -z "$root_phys" ] || [ "$grand" != "$root_phys" ] || [ -z "$kind" ]; then V="not offerable: it is not a Claude Code session folder (<slug>/<session id> or s/<number> under $ROOT)"; return; fi
  [ -d "$t" ] && [ ! -L "$t" ] || { V="not offerable: it is no longer there"; return; }
  if [ -n "$MAP_WHY" ]; then V="unmeasured: $MAP_WHY"; return; fi
  if [ "$kind" = shared ]; then shared_rules "$t" "$root_phys"; return; fi
  if grep -qxF -- "$u" "$IDS"; then V="not offerable: a live session ($u) owns it"; return; fi
  V=offerable
  dcs_floor "$t"
}

do_scan() {
  [ -d "$ROOT" ] || return 0
  read_map
  [ -n "$MAP_WHY" ] && dcs_status "unmeasured: $MAP_WHY"
  local s u
  : > "$DCS_WORK/ct.paths"
  for s in "$ROOT"/*/; do
    for u in "$s"*/; do
      [ -d "$u" ] || continue
      u="${u%/}"
      if is_uuid "${u##*/}" || [ "$s" = "$ROOT/s/" ]; then printf '%s\n' "$u" >> "$DCS_WORK/ct.paths"; fi
    done
  done
  dcs_measure "$DCS_WORK/ct.paths" > "$DCS_WORK/ct.sized"
  local p kib size ident
  while IFS="$S" read -r p kib size ident; do
    temp_rules "$p"
    dcs_item "$p" delete "$kib" "$size" "$V" "" "" "$ident"
  done < "$DCS_WORK/ct.sized"
}

case "${1:-}" in
  scan) SCANNING=1; do_scan ;;
  judge) read_map; temp_rules "${2:-}"; echo "$V" ;;
  size) : > "$DCS_WORK/ct.whole"; [ -d "$ROOT" ] && printf '%s\n' "$ROOT" > "$DCS_WORK/ct.whole"
        dcs_size "$DCS_WORK/ct.whole" "Claude Code's temp folder, $ROOT" ;;
  *) echo "usage: claude-temp.sh scan | claude-temp.sh judge <target> | claude-temp.sh size" >&2; exit 2 ;;
esac
