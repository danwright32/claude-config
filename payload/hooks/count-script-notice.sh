#!/usr/bin/env bash
# Claude Code PostToolUse(Bash|Edit|Write|MultiEdit) hook

set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"

payload="$(cat 2>/dev/null || true)"
after_the_transcripts_own_path="${payload#*\"tool_input\"}"
case "$after_the_transcripts_own_path" in *'"file_path"'*|*'<<'*) ;; *) exit 0 ;; esac

names_both() { [[ "$1" == *.claude* && "$1" == *projects* ]]; }
edited_file_may_name_both() {
  [[ "$1" == *'"file_path"'* ]] || return 1
  local path="${1#*\"file_path\"}"
  path="${path#*\"}"; path="${path%%\"*}"
  [[ "$path" != *\\* ]] || return 0
  grep -qF -e .claude -- "$path" 2>/dev/null && grep -qF -e projects -- "$path" 2>/dev/null
}
names_both "$after_the_transcripts_own_path" || edited_file_may_name_both "$after_the_transcripts_own_path" || exit 0

. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_context_json() {
  printf '{"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": "%s"}}\n' "${2//[^A-Za-z0-9 .,:;()\/_=+#~-]/}"; }

did_not_run() {
  hook_context_json PostToolUse "COUNT SCRIPT CHECK DID NOT RUN: $1. If this call wrote a count of session records, take its files from ~/.claude/hooks/lib/transcript_records.py rather than by listing ~/.claude/projects."
  exit 0
}

for library in count_scripts.py script_paths.py script_tree.py shell-words.py; do
  [ -f "$HOOK_DIR/lib/$library" ] || did_not_run "lib/$library is missing beside this hook"
done
command -v python3 >/dev/null 2>&1 || did_not_run "python3 is not on PATH"
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"

said="$(printf '%s' "$payload" | python3 -I "$HOOK_DIR/lib/count_scripts.py" 2>/dev/null)" \
  || did_not_run "lib/count_scripts.py stopped with an error"
[ -n "$said" ] || exit 0
hook_context_json PostToolUse "$said"
exit 0
