#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# Block a GitHub comment, review or reply, or a Slack message, that carries the Claude session link.
# The link stays on commits, pull request descriptions and issue bodies (Dan, 2026-10-27).
#
# The rule and its message live in session_link_comment_gate.py. This is only the wrapper: read the
# payload, run the gate, and make a crash visible.
#
# Override for one command: ALLOW_SESSION_LINK_IN_COMMENT=1 <the command>.

set -uo pipefail

payload="$(cat)"

# Every Bash call reaches this hook; only one running gh, or a Slack send, can post a comment, so the
# rest skip the Python start (56 to 72 ms a call from a home folder, measured 2026-10-28).
#
# The test is the one the gate itself starts with, gh as a word in the command (\bgh\b), read here
# over the payload's JSON text from the "command" key on, so the cwd, transcript path and session id
# in front of it are never read: a bare *gh* matched "wright" in every home folder on Dan's Macs and
# never skipped anything (claude-config#1880). In the JSON text a character in front of gh may be
# written as an escape, a newline as \n and a control character as \u001f, so the letter or digit
# in front of gh there is part of an escape and counts as a boundary. Every imprecision here runs
# the gate rather than skipping it: the description after the command is read too, and a payload
# with no "command" key at all is read whole. The C locale makes every byte a character, so a byte
# that is not UTF-8 cannot make the match fail and skip the gate.
GH_WORD='(^|[^A-Za-z0-9_]|\\[A-Za-z]|\\u[0-9A-Fa-f]{4})gh([^A-Za-z0-9_]|$)'
may_post() {
  local LC_ALL=C
  case "$1" in *slack*) return 0 ;; esac
  local text="$1"
  case "$1" in *'"command"'*) text="${1#*\"command\"}" ;; esac
  [[ "$text" =~ $GH_WORD ]]
}
# A pair of braces the shells expand makes the word gh in a payload that holds it nowhere (`env -u
# {X,g}h issue comment 5`, claude-config#5178), so a payload holding one is read. Which payload
# holds one is lib/brace-pair.sh's to say, loaded from this file's own folder.
case "${BASH_SOURCE[0]}" in */*) BP_DIR="${BASH_SOURCE[0]%/*}" ;; *) BP_DIR=. ;; esac
# shellcheck source=lib/brace-pair.sh
{ . "$BP_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
may_post "$payload" || bp_holds_pair "$payload" || exit 0

# The folder is cut from the path in bash itself, never by dirname: with dirname missing from PATH,
# `cd ""` stayed in the working directory, so the gate loaded whatever lib/ sat there, or none
# (claude-config#2081). A bare name (run from its own folder) is ".", and a file at / is "/".
case "${BASH_SOURCE[0]}" in */*) HERE="${BASH_SOURCE[0]%/*}" ;; *) HERE=. ;; esac
HERE="$(cd "${HERE:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HERE/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# The shared reader, which cleans the payload before the gate's python3 parses it: a lone surrogate
# escape there raised when the text was written back out (claude-config#1944). A payload nothing can
# parse used to pass with a notice, so one whose raw text carries the link, in either spelling the
# python3 half matches, is refused (#1922). Without the library this gate runs as it did before, its
# own python3 reading the payload as it came, and a broken gate still says so below (#1906): the
# library is an addition to this gate, never a new way for it to stop.
if . "$HERE/lib/push-scope.sh" 2>/dev/null; then
  payload="$(ps_clean_payload "$payload")"
  # One naming no link goes on to the python3 half, which says the gate did not run.
  if ! ps_parse_payload "$payload" raw >/dev/null; then
    case "$payload" in
      *claude.ai/code/session_*|*Claude-Session:*)
        ps_unparsed_refuse "$payload" no-session-link-in-comments.sh ALLOW_SESSION_LINK_IN_COMMENT \
          "a comment or message carrying the Claude session link" '*claude.ai/code/session_*' '*Claude-Session:*' ;;
    esac
  fi
fi

# A crash must not block work, but it must not be invisible either, so the notice goes out as a
# systemMessage: Claude Code discards a PreToolUse hook's stderr on exit 0 (#1906).
err="$(mktemp)"
trap 'rm -f "$err"' EXIT
out="$(printf '%s' "$payload" | GATE_DIR="$HERE" python3 "$HERE/session_link_comment_gate.py" 2>"$err")"
rc=$?

if [ "$rc" -ne 0 ]; then
  hook_allow_notice "SESSION LINK GATE DID NOT RUN: no-session-link-in-comments.sh failed (rc=$rc). A comment may post with the Claude session link in it. $(tr '\n' ' ' <"$err" 2>/dev/null)"
fi

printf '%s' "$out"
exit 0
