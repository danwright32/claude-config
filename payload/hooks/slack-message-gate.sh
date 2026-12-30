#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
set -uo pipefail
payload="$(cat 2>/dev/null || true)"
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac

LOG_DIR="${SLACK_MESSAGE_GATE_LOG_DIR:-}"
[ -n "$LOG_DIR" ] || [ -z "${HOME:-}" ] || LOG_DIR="$HOME/.claude/state/slack-message-gate"

A_COMMAND='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
AN_EDIT='"tool_name"[[:space:]]*:[[:space:]]*"(Edit|Write|MultiEdit|NotebookEdit)"'
GIT_AS_A_WORD='git[^A-Za-z0-9_]'
COMMIT_AS_A_WORD='commit([^A-Za-z]|$)'
EDITED_PATH='"(file_path|notebook_path)"[[:space:]]*:[[:space:]]*"(/[^"\\]*)"'
SENDER_WORDS='[sS][lL][aA][cC][kK]|[cC][hH][aA][tT][._]'

payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

names() {
  payload_match "$payload" "$1"
}

tell_session() {
  . "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {
    printf '%s\n' "$1" >&2
    printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
  hook_allow_notice "slack-message-gate.sh: $1 (claude-config#5091)."
}

log_ready() {
  [ -n "$LOG_DIR" ] || return 1
  [ -d "$LOG_DIR" ] || mkdir -p -m 700 "$LOG_DIR" 2> /dev/null
}

uncounted=""

guard_failed() {
  local at mac=""
  log_ready || tell_session "the guard $1 and its log folder could not be made, so this call left no record"
  at="$(date -u +%Y-%m-%dT%H:%M:%SZ 2> /dev/null)" || at=""
  . "$HOOK_DIR/lib/this-mac.sh" 2> /dev/null && mac="$(this_mac_name 2> /dev/null)"
  { printf '{"at":"%s","mac":"%s","event":"guard","outcome":"%s","hold":false}\n' "$at" "${mac//[^A-Za-z0-9._-]/}" "$1" >> "$LOG_DIR/log.jsonl"; } 2> /dev/null \
    || tell_session "the guard $1 and its log could not be written, so this call left no record"
  [ -z "$uncounted" ] || tell_session "$uncounted"
  exit 0
}

edit_needs_reading() {
  local LC_ALL=C path dir written
  payload_match "$payload" "$EDITED_PATH" || return 0
  path="${BASH_REMATCH[2]}"
  written=${payload#*\"tool_input\"}
  [[ ${written%%"$path"*}${written#*"$path"} =~ $SENDER_WORDS ]] && return 0
  dir="${path%/*}"
  while [ -n "$dir" ]; do
    if [ -e "$dir/.git" ]; then
      [ -e "$dir/.claude/slack-messages.json" ] && return 0
      break
    fi
    dir="${dir%/*}"
  done
  [ -n "$dir" ] && [ -f "$path" ] || return 1
  LC_ALL=C grep -q -i -E 'slack|chat[._]' -- "$path" 2> /dev/null
}

if names "$A_COMMAND"; then
  case "$payload" in *commit*) ;; *) exit 0 ;; esac
  names "$GIT_AS_A_WORD" && names "$COMMIT_AS_A_WORD" || exit 0
elif names "$AN_EDIT"; then
  if ! log_ready; then
    uncounted="this edit could not be counted, because the log folder could not be made, so the count of edits seen is short"
  elif ! { printf x >> "$LOG_DIR/edits-seen"; } 2> /dev/null; then
    uncounted="this edit could not be counted in $LOG_DIR/edits-seen, so the count of edits seen is short"
  fi
  if ! edit_needs_reading; then
    [ -z "$uncounted" ] || tell_session "$uncounted"
    exit 0
  fi
else
  exit 0
fi

command -v python3 > /dev/null 2>&1 || guard_failed no-python
. "$HOOK_DIR/lib/push-scope.sh" 2> /dev/null && payload="$(ps_clean_payload "$payload")"
said="$(printf '%s' "$payload" | SLACK_MESSAGE_GATE_LOG_DIR="$LOG_DIR" python3 -I -B "$HOOK_DIR/lib/slack-messages.py" judge 2> /dev/null)" || guard_failed crashed
if [ -n "$said" ]; then
  printf '%s\n' "$said"
  exit 0
fi
[ -z "$uncounted" ] || tell_session "$uncounted"
exit 0
