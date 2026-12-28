#!/usr/bin/env bash
#
# project-list-nudge.sh: say, unprompted, when a project the list claims this Mac holds is not
# there (claude-config#157).
#
# check-project-list.sh already answered this question correctly and nothing ever asked it. It was
# named in no settings file and driven by nothing, so it fired only when a person typed the
# command, which is the one occasion it adds nothing: somebody typing it already suspects the list
# is wrong. The failure it exists to catch is silent by nature. The stale path loads at the start of
# every session, everything reading the list is sent somewhere that does not exist, and nothing
# anywhere complains. Built is not wired, and wired is not proven (L3).
#
# So the check runs on UserPromptSubmit, which is an action inside the program to hang it on, the
# same shape rule-files-changed.sh uses for the same reason (L175).
#
# ONE notice per distinct answer per session, not one per prompt. After speaking it records what it
# said, so the next prompt is quiet until the answer CHANGES. A notice on every prompt is the noise
# this exists to prevent, and a notice that never repeats would hide a second project going missing
# later (L152). A new session is told again on purpose: that session loaded the stale list at its
# own startup and has been told nothing.
#
# It NEVER blocks the prompt. A UserPromptSubmit hook exiting non-zero stops the turn, and a moved
# project is something to mention, not a reason to refuse to work (L54). Every path here exits 0.
#
# The verdicts come from check-project-list.sh (a listed project missing) and check-trusted-paths.sh
# (an auto mode trusted path missing) rather than being worked out again here, so each question has
# one implementation and no second one to drift (L107). This file decides only WHEN to speak, and
# joins the two answers into one notice.
#
# It also STARTS the daily read of GitHub that check-trusted-paths.sh judges this Mac's auto mode
# repository lines by (lib/automode_environment.py --read, claude-config#5337), detached and at
# most once a day. The read is not waited for and its findings are not said here: the check reads
# the record it keeps, so a line GitHub no longer agrees with is said on a prompt after the read.
#
# Environment:
#   PROJECT_LIST_FILE       passed through: read this file instead of the synced CLAUDE.md
#   PROJECT_LIST_HOST       passed through: judge as this machine instead of the real hostname
#   TRUSTED_PATHS_SETTINGS_FILE  passed through to check-trusted-paths.sh: read this settings file
#                           instead of this Mac's settings.json. No daily read is started then.
#   AUTOMODE_ENV_STATE_DIR  where the daily read keeps its records (default
#                           CLAUDE_HOME/state/automode-environment), read by the check as well
#   PROJECT_LIST_STATE_DIR  where the per session record is kept (default TMPDIR). A DIRECTORY, so
#                           two sessions at once each get their own and neither is told about the
#                           other's answer.
set -uo pipefail

input="$(cat 2>/dev/null || true)"
# Cleaned by the shared reader when it loads: a lone surrogate escape anywhere in the payload
# (an emoji cut in half is enough) makes jq read none of it (claude-config#1944). Without the
# library the payload is read as it came, as before.
case "${BASH_SOURCE[0]}" in */*) _ps_dir="${BASH_SOURCE[0]%/*}" ;; *) _ps_dir=. ;; esac
. "$_ps_dir/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"
CHECK="$DIR/check-project-list.sh"
# The auto mode trusted paths in this Mac's settings.json, the same kind of stale path in a file
# the project list check never reads (claude-config#2491). Asked here so its notice goes through
# the one once per divergence record below rather than a second mechanism of its own.
TRUSTED="$DIR/check-trusted-paths.sh"

# Each answer, and its exit code, which is what separates the outcomes. Judged by the CODE and
# never by a line of the output: a tool's last line is routinely a different measurement than its
# verdict and is usually the more reassuring of the two (L184).
#
# 0 from the project list is "every listed path is there", or "this machine has no block in the
# list at all", which is also nothing to act on: both Macs read one list and the other one's block
# is not this Mac's business. 0 from the trusted paths is every path there or nothing to check.
# Only a check that found something contributes to what is said.
answer=""
if [ -f "$CHECK" ]; then
  out="$(bash "$CHECK" 2>&1)"; verdict=$?
  [ "$verdict" -ne 0 ] && answer="$out"
fi
if [ -f "$TRUSTED" ]; then
  out="$(bash "$TRUSTED" 2>&1)"; verdict=$?
  if [ "$verdict" -ne 0 ]; then
    if [ -n "$answer" ]; then answer="$answer
$out"; else answer="$out"; fi
  fi
fi

# The daily read of GitHub that check-trusted-paths.sh judges this Mac's repository lines by
# (claude-config#5337). Started here, detached, and never waited for: the prompt has seconds and
# the read is a network call. Once a day while reads work; after a try that failed, or a run that
# died, again once the hour is up. What it finds is said by the check above on a later prompt,
# from the record the read keeps, so this adds a line only when the read could not be started.
start_daily_read() {
  # A settings file the nudge is pointed at is not this Mac's own, so nothing is read for it.
  [ -n "${TRUSTED_PATHS_SETTINGS_FILE:-}" ] && return 0
  # A suite that named no home of its own would read GitHub for the real one.
  if [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -z "${CLAUDE_HOME:-}${AUTOMODE_ENV_STATE_DIR:-}" ]; then return 0; fi
  local state now said code
  state="${AUTOMODE_ENV_STATE_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/automode-environment}"
  [ -n "$(find "$state/reading.local.json" -mmin -1440 2>/dev/null)" ] && return 0
  [ -n "$(find "$state/attempt.local.json" "$state/read.died" -mmin -60 2>/dev/null)" ] && return 0
  if ! mkdir -p "$state" 2>/dev/null; then
    printf 'automode-environment: could not make %s, so GitHub was not read for the auto mode lines on this Mac.\n' "$state"
    return 0
  fi
  now="${AUTOMODE_ENV_NOW:-$(date +%s)}"
  # Since when a read has been due. A read that works drops it, so the check can count the days
  # one has been due with none that worked, a read that never starts included.
  [ -s "$state/asked-since" ] || printf '%s\n' "$now" > "$state/asked-since" 2>/dev/null
  if ! . "$DIR/lib/detached-start.sh" 2>/dev/null; then
    printf 'automode-environment: %s could not be loaded, so GitHub was not read for the auto mode lines on this Mac.\n' "$DIR/lib/detached-start.sh"
    return 0
  fi
  said="$(detached_start automode-environment "$state/read.lock" "$state/read.in-progress" "$state/read.died" \
    "$state/read.log" "$now" AUTOMODE_ENV_READ \
    python3 "$DIR/lib/automode_environment.py" --read --mark "$state/read.in-progress" 2>&1)"; code=$?
  # 75 is a read already running, which is nothing to say.
  [ "$code" -eq 2 ] && printf '%s\n' "$said"
  return 0
}
out="$(start_daily_read)"
if [ -n "$out" ]; then
  if [ -n "$answer" ]; then answer="$answer
$out"; else answer="$out"; fi
fi

# Nothing found by either check is nothing to say.
[ -z "$answer" ] && exit 0

# Keyed on the session, so two open at once each get their own record.
session="$(printf '%s' "$input" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    d = {}
print(d.get("session_id") or d.get("transcript_path") or "")
' 2>/dev/null || true)"

say() { printf '%s\n' "$1"; exit 0; }

# With no session there is nothing to deduplicate against. It SPEAKS rather than staying silent:
# a moved project mentioned twice is a smaller failure than one never mentioned, and silence here
# is exactly what this hook exists to end (L11, L98). Why it could not deduplicate goes to stderr,
# which a UserPromptSubmit hook does not show the person.
if [ -z "$session" ]; then
  echo "project-list-nudge: the hook payload carried neither a session id nor a transcript path, so this notice could not be deduplicated and may repeat." >&2
  say "$answer"
fi

key="$(printf '%s' "$session" | shasum | cut -c1-12)"
STATE_DIR="${PROJECT_LIST_STATE_DIR:-${TMPDIR:-/tmp}}"
mkdir -p "$STATE_DIR" 2>/dev/null || true
STATE="$STATE_DIR/claude-project-list-${key}.state"

# Compared as the whole answer, so a project appearing, going away, or the check changing from a
# refusal to a list of missing paths all count as a change. A record that cannot be read is treated
# as no record, which speaks: erring towards saying it once too often is the right direction for a
# notice that is otherwise silent for ever.
#
# The record holds a hash of the answer, never the answer: on the work MacBook the paths in it name
# work repositories, and telling one answer from another needs none of them (claude-config#2491).
digest="$(printf '%s' "$answer" | shasum | cut -d' ' -f1)"
previous="$(cat "$STATE" 2>/dev/null || true)"
[ -n "$digest" ] && [ "$digest" = "$previous" ] && exit 0

# Recorded BEFORE speaking, so a notice cannot repeat itself if anything below fails.
printf '%s' "$digest" > "$STATE" 2>/dev/null || true
say "$answer"
