#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
IFS= read -r -d '' payload

case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac

payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

# shellcheck source=lib/brace-pair.sh
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
case "$payload" in *rerun*|*rerequest*) ;; *) bp_holds_pair "$payload" || exit 0 ;; esac

ISSUE="(claude-config#5210)"
WORD='(^|[^A-Za-z0-9_.~-]|\\[nt])'
WORD_END='([^A-Za-z0-9_./~-]|$)'
NAMES_GH="${WORD}gh${WORD_END}"
NAMES_RERUN='rerun|rerequest'

not_judged() {
  local text="$payload"
  local tool='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
  payload_match "$payload" "$tool" || exit 0
  [ "$have_ps" = 1 ] && text="$(ps_payload_text "$payload")"
  payload_match "$text" "$NAMES_GH" && payload_match "$text" "$NAMES_RERUN" || exit 0
  echo "BLOCKED: this command seems to rerun a GitHub Actions run (it names gh and a rerun), and it could not be read word by word: $1. So whether it reruns a deploy run that a newer deploy has superseded was not judged, and it is refused, never let through unchecked: a rerun deploys the old run's own commit, not the branch's newest, and puts older code back live. Write the rerun as a plain command of its own, gh run rerun <run id>, and send it again. $ISSUE" >&2
  exit 2
}

HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
JUDGE="$HOOK_DIR/superseded_rerun_gate.py"

have_ps=0
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && have_ps=1

if [ "$have_ps" = 1 ]; then ps_reader_missing python3; else ! command -v python3 >/dev/null 2>&1; fi \
  && not_judged "python3 is not on PATH, and the command's words are read with it"
[ -f "$JUDGE" ] || not_judged "$JUDGE, the judge, is missing (reinstall the hooks with claude-sync pull)"

said="$(printf '%s' "$payload" | python3 "$JUDGE")"
case $? in
  0) exit 0 ;;
  3)
    [ -n "$said" ] || not_judged "$JUDGE refused it without saying why"
    echo "BLOCKED: $said" >&2
    exit 2 ;;
  4) not_judged "$said" ;;
  *) not_judged "$JUDGE failed while reading it" ;;
esac
