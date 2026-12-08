#!/usr/bin/env bash
# Global Stop hook: the sound that says a turn has ended, unless the Mac is asleep (claude-config#841).
#
# It was a bare `afplay` in the hooks block, which nothing could stop playing at 3 AM. While sleep
# mode holds it stays quiet; a sleep record that cannot be read counts as awake, so the sound plays
# (lib/sleep.sh: a mute that cannot say when it ends must never hold). The payload is kept only to
# hand the predicate its session: one Dan took out of the night with /wake-here has him at it, so
# its turns sound again while the rest of the Mac stays quiet (claude-config#4437).
set -uo pipefail
payload="$(cat 2>/dev/null || true)"

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) _HD="${BASH_SOURCE[0]%/*}" ;; *) _HD=. ;; esac
_HD="$(cd "${_HD:-/}" && pwd)"
if . "$_HD/lib/sleep.sh" 2>/dev/null && sleep_active; then
  # Only while the Mac sleeps does the session matter, so only then is the payload read for it,
  # cleaned first: a lone surrogate escape would otherwise hide the session from jq.
  # shellcheck source=lib/push-scope.sh
  . "$_HD/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"
  sleep_active --payload "$payload" && exit 0
fi
afplay /System/Library/Sounds/Blow.aiff >/dev/null 2>&1 || true
exit 0
