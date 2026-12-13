#!/usr/bin/env bash
# Global Stop hook: tells a session, before it ends, which pull requests it opened itself are still
# open and Dan's, so it merges each through the sorter's check or asks Dan, rather than leaving it
# for nobody (claude-config#4691). The reading and the wording are lib/session-open-prs.py's; this
# file only decides whether to run it.
#
# Stands down, as session-reflection.sh does, for a detached run (nobody reads its stop), while Dan
# is asleep (the overnight driver settles its own pull requests), on its own continuation, and for a
# conversation with a <transcript>.skip-stop-hooks file. It blocks once per turn end at most, since
# it stands down on its own continuation, so it cannot loop.

set -uo pipefail

input=$(cat)
case "${BASH_SOURCE[0]}" in */*) SELF_DIR="${BASH_SOURCE[0]%/*}" ;; *) SELF_DIR=. ;; esac
SELF_DIR="$(cd "${SELF_DIR:-/}" && pwd)"
. "$SELF_DIR/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

[ -n "${CLAUDE_DETACHED_RUN:-}" ] && exit 0
if . "$SELF_DIR/lib/sleep.sh" 2>/dev/null && sleep_active --payload "$input"; then
  exit 0
fi

stop_active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)
[ "$stop_active" = "true" ] && exit 0

transcript=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
session=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
[ -n "$transcript" ] && [ -f "$transcript" ] && [ -n "$session" ] || exit 0
[ -f "${transcript}.skip-stop-hooks" ] && exit 0

_SPN="$SELF_DIR/lib/stop-hook-python-notice.sh"
if [ -f "$_SPN" ]; then
  . "$_SPN"
  stop_hook_python3_notice "session-open-prs.sh"
fi

# The helper is the skill's, beside this hooks folder both in the checkout and once installed.
python3 "$SELF_DIR/lib/session-open-prs.py" --transcript "$transcript" --session "$session" \
  --state-dir "${CLAUDE_HOME:-$HOME/.claude}/state/session-open-prs" \
  --helper "$SELF_DIR/../skills/next-issue/old-pull-requests.py"
exit 0
