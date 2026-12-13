#!/usr/bin/env bash
#
# shared-skill-behind-notice.sh: say at session start when the team's copy of the bigger-is-better
# skill is behind Dan's (claude-config#4692). Registered at session start.
#
# tools/shared-skill/publish.py, run by claude-sync after each receive on the sync clone, builds
# that copy from the shared parts of skills/bigger-is-better/SKILL.md, publishes it to the shared
# plugin repository, and leaves a record, state/shared-skill/status. This reads the record and,
# for the one case the record cannot show, main itself; it never runs the publisher.
#
#   no record                silence: no publish has run on this Mac yet
#   skipped                  silence: this Mac's GitHub account cannot see or push to the shared repository, or its main is older
#                            than what is published; the record keeps the reason
#   failed                   said, with the publisher's reason and since when the copy is behind
#   ok, main unchanged       silence
#   ok, main changed since   said once the change on main is older than one sync cycle, since then
#                            no publish has run on it here
#   record unreadable        said as a fault
#
# One sync cycle is the change watcher's poll (WATCH_POLL in claude-sync) plus the receive, which
# runs the publisher straight after a change lands. BEHIND_AFTER is set well past one cycle, with
# room for a slow receive, so a change still unpublished then means the publisher is not running.
#
# Env: CLAUDE_SHARED_SKILL_STATE (the record's folder), CLAUDE_SHARED_SKILL_REPO (the sync clone,
# default ~/claude-config-sync), CLAUDE_SHARED_SKILL_NOW (the time, for tests).
set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) SSN_DIR="${BASH_SOURCE[0]%/*}" ;; *) SSN_DIR=. ;; esac
. "$SSN_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

STATE="${CLAUDE_SHARED_SKILL_STATE:-${CLAUDE_HOME:-$HOME/.claude}/state/shared-skill}"
STATUS="$STATE/status"
[ -e "$STATUS" ] || exit 0
REPO="${CLAUDE_SHARED_SKILL_REPO:-$HOME/claude-config-sync}"
BEHIND_AFTER=3600
NAME="[Shared skill]"
now="${CLAUDE_SHARED_SKILL_NOW:-}"
case "$now" in ''|*[!0-9]*) now="$(date +%s)" ;; esac

field(){ awk -F'\t' -v k="$1" '$1 == k { sub(/^[^\t]*\t/, ""); print; exit }' "$STATUS" 2>/dev/null; }
# GNU date (Linux) takes the time as -d @N and reads -r as a file; BSD date (macOS) has no -d.
et(){
  case "${1:-}" in ''|*[!0-9]*) printf 'an unknown time'; return ;; esac
  TZ=America/New_York date -d "@$1" '+%-I:%M %p ET on %b %-d' 2>/dev/null \
    || TZ=America/New_York date -r "$1" '+%-I:%M %p ET on %b %-d' 2>/dev/null \
    || printf 'an unknown time'
}
RETRY="To try now, run: python3 $REPO/tools/shared-skill/publish.py publish"

outcome="$(field outcome)"
case "$outcome" in
  skipped) exit 0 ;;
  failed)
    reason="$(field reason)"
    hook_allow_notice "$NAME The team's copy of the bigger-is-better skill could not be published, so it has been behind Dan's since $(et "$(field behind_since)"). The publish said: ${reason:-no reason was recorded}. The next sync tries again. $RETRY" SessionStart
    ;;
  ok)
    ref="$(field ref)"; inputs="$(field inputs)"; recorded="$(field source_blobs)"
    [ -n "$ref" ] && [ -n "$inputs" ] || hook_allow_notice "$NAME The record of the last publish of the team's bigger-is-better skill, $STATUS, names no ref or inputs, so whether that copy is behind could not be checked." SessionStart
    current=""
    for p in $inputs; do
      current="$current${current:+ }$p=$(git -C "$REPO" rev-parse --verify -q "$ref:$p" 2>/dev/null)"
    done
    [ "$current" = "$recorded" ] && exit 0
    # shellcheck disable=SC2086 # the inputs are paths with no spaces, one word each
    landed="$(git -C "$REPO" log -1 --format=%ct "$ref" -- $inputs 2>/dev/null)"
    case "$landed" in
      ''|*[!0-9]*) hook_allow_notice "$NAME Whether the team's copy of the bigger-is-better skill is behind could not be checked: $REPO's $ref could not be read." SessionStart ;;
    esac
    [ $(( now - landed )) -gt "$BEHIND_AFTER" ] || exit 0
    hook_allow_notice "$NAME The team's copy of the bigger-is-better skill may be behind Dan's: its text changed on main at $(et "$landed"), and no publish has run on this Mac since $(et "$(field attempted_at)"). The sync publishes it after each receive, so a sync that has stopped receiving is the likely cause; claude-sync status says. $RETRY" SessionStart
    ;;
  *)
    hook_allow_notice "$NAME The record of the last publish of the team's bigger-is-better skill, $STATUS, could not be read (no outcome in it), so whether that copy is behind is not known. $RETRY" SessionStart
    ;;
esac
exit 0
