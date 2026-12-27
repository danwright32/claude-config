#!/usr/bin/env bash
set -uo pipefail

cat > /dev/null 2>&1 || true

unlabeled() {
  echo "Session label: $1, so a Claude session started from a command of this one can show this session's name in the Claude app until it has its own (claude-config#5752)."
  exit 0
}

[ -n "${CLAUDE_ENV_FILE:-}" ] || unlabeled "this session was given no CLAUDE_ENV_FILE"

line='unset CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX'
grep -qxF -- "$line" "$CLAUDE_ENV_FILE" 2> /dev/null && exit 0
{ printf '%s\n' "$line" >> "$CLAUDE_ENV_FILE"; } 2> /dev/null || unlabeled "this session's env file could not be written"
exit 0
