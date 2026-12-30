#!/usr/bin/env bash
#
# count-script-notice.sh
# Claude Code PostToolUse(Bash|Edit|Write|MultiEdit) hook: tells the session when the script it
# just wrote lists ~/.claude/projects itself, and gives the line that takes the files from the
# shared reader, lib/transcript_records.py, which states with every count how far back each kind of
# session record really reaches (claude-config#5949).
#
# THE RULE, what it was measured on, why it tells and never refuses, and what it cannot see are in
# lib/count_scripts.py, which decides everything. This file only starts it on a call that names the
# folder in what it was given. Every other call costs a test in bash: the payload names the session's
# own transcript, which is under the folder too, so only what follows "tool_input" is tested.
#
# It never refuses and always exits 0. When it cannot run it says so, since silence would read as a
# script with nothing wrong in it. It speaks to the session alone.

set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"

payload="$(cat 2>/dev/null || true)"
after_the_transcripts_own_path="${payload#*\"tool_input\"}"
case "$after_the_transcripts_own_path" in *.claude*projects*) ;; *) exit 0 ;; esac
case "$after_the_transcripts_own_path" in *'"file_path"'*|*'<<'*) ;; *) exit 0 ;; esac

. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_context_json() {
  printf '{"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": "%s"}}\n' "${2//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; }

did_not_run() {
  hook_context_json PostToolUse "COUNT SCRIPT CHECK DID NOT RUN: $1. If this call wrote a count of session records, take its files from ~/.claude/hooks/lib/transcript_records.py rather than by listing ~/.claude/projects."
  exit 0
}

[ -f "$HOOK_DIR/lib/count_scripts.py" ] || did_not_run "lib/count_scripts.py is missing beside this hook"
command -v python3 >/dev/null 2>&1 || did_not_run "python3 is not on PATH"
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"

said="$(printf '%s' "$payload" | python3 -I "$HOOK_DIR/lib/count_scripts.py" 2>/dev/null)" \
  || did_not_run "lib/count_scripts.py stopped with an error"
[ -n "$said" ] || exit 0
hook_context_json PostToolUse "$said"
exit 0
