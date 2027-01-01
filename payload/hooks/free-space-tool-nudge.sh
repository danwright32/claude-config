#!/usr/bin/env bash
# Claude Code PostToolUse(Bash) hook
# Claude Code PostToolUseFailure(Bash) hook
set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"
. "$DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
declare -F hook_context_json >/dev/null || hook_context_json() { hook_allow_notice "$2"; }

input="$(cat 2>/dev/null || true)"
. "$DIR/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"
. "$DIR/lib/free-space-answer.sh" 2>/dev/null \
  || hook_allow_notice "LOW DISK WARNING DID NOT RUN: lib/free-space-answer.sh is missing beside free-space-tool-nudge.sh, so the free space was not checked after this command."

fs_match "$input" '"hook_event_name"[[:space:]]*:[[:space:]]*"(PostToolUse|PostToolUseFailure)"' || exit 0
event="${BASH_REMATCH[1]}"
agent=""
if fs_match "$input" '"agent_id"[[:space:]]*:[[:space:]]*"([^"]+)"'; then
  agent="-agent-${BASH_REMATCH[1]//[^A-Za-z0-9]/_}"
fi
hearer="${agent:--tool}"

fs_setup "$DIR" || exit 0
reuse="${FREE_SPACE_NUDGE_REUSE_SECONDS:-60}"
case "$reuse" in ''|*[!0-9]*) reuse=60 ;; esac
fs_reuse "$reuse" || fs_measure

case "$verdict" in 0|5) fs_recovered "$input" ;; esac
[ "$verdict" -eq 0 ] && exit 0

session="$(fs_session "$input")"
fs_level
fs_told "$session$hearer" && exit 0
[ "$hearer" = "-tool" ] && fs_told "$session" && exit 0
fs_tell "$session$hearer"

advice=""
case "$verdict" in
  3|4)
    if [ -n "$agent" ]; then
      advice="This was said on your tool call because the disk is low or falling (claude-config#4056). Make no new copy of the repository and no new tar export now, and remove the copies, exports and archives in your own scratch folder that nothing needs any more. If your work needs more room than is left, stop and hand back now, saying the disk is low, so the orchestrating session hears it."
    else
      advice="This was said on your tool call because the disk is low or falling (claude-config#4056). Your agents' folders in this session's scratchpad are the likeliest thing this session adds to it: size them with du -sk on each. Of those, remove only the folders that a Scratchpad: line in an agent's report lists as finished and that no running or next agent needs, and ask Dan about any other. The disk-full skill holds the triage sequence for the rest."
    fi ;;
esac
hook_context_json "$event" "$answer${advice:+
$advice}"
exit 0
