#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# env-print-gate.sh
# Claude Code PreToolUse(Bash) hook: refuse a SUBAGENT's command that prints the whole environment,
# values included, into its transcript (claude-config#4762), and say how to print the names only.
#
# A transcript is kept on disk and read back by the issue harvest, the reflection and later
# sessions, so a secret printed there spreads, and nothing checks a listing for one.
#
# WHAT A LISTING IS is lib/agent-overrides.py's `environment_prints`, over lib/shell-words.py, the
# one reading every gate uses: a `declare`, `typeset`, `export`, `env`, `printenv` or `set` that
# names no variable and runs no command, alone, after `;` or `&&`, at the end of a pipeline, behind
# rtk or command, or in a `bash -c` string or a heredoc a shell reads, whose output reaches the
# transcript whole. Not one: a variable asked for by name (`declare -p NAME`, `printenv NAME`), a
# command env runs (`env VAR=x cmd`), a listing sent to a file or kept in a variable, and a listing
# piped into a command that searches or counts it (`env | grep -c NAME`); piped into any
# other command, a loop or an inverted search, it counts as shown. Words that only
# mention one (an echo, a grep pattern, a commit message) are not one.
#
# WHO IS ASKED is read from agent_id, which only a subagent's payload carries (see
# playwright-subagent-gate.sh). The main session is not judged: Dan sees what it runs.
#
# An agent's payload this cannot judge (no python3, the reader failing, or a command only a crude
# cut can read) is refused when its text holds one of those words where a command starts, with
# nothing after it but options: the agent can run the names only form instead, while a listing let
# through unread is the defect this exists for.
#
# No override.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat 2>/dev/null || true)"

# Only a subagent's command is judged, and only one holding one of the words, so nearly every call
# leaves before any program starts.
case "$payload" in *'"agent_id"'*) ;; *) exit 0 ;; esac
# A pair of braces the shells expand makes one of the words in a text that holds none of them
# (`en{v,v}`, claude-config#5178), so a text holding one is read like a text holding the word.
# Which text holds one is lib/brace-pair.sh's to say.
# shellcheck source=lib/brace-pair.sh
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
case "$payload" in *env*|*set*|*declare*|*typeset*|*export*) ;; *) bp_holds_pair "$payload" || exit 0 ;; esac

# One of the words standing as a word of its own. In the payload a line break is written as a
# backslash and a letter, which would otherwise read as part of the word after it.
NAMED='(^|[^A-Za-z0-9_]|\\[nrt])(env|printenv|set|declare|typeset|export)($|[^A-Za-z0-9_])'
# The same word where a command starts, with nothing after it but options, and its output neither
# piped nor sent to a file. The degraded judgement, for a text that cannot be read as commands.
STARTS='((^|[;&|(){`"'"'"']|\\[nrt])[[:space:]]*|(^|[[:space:];&|(){`"'"'"'])(then|do|else|command|builtin|exec|eval|sudo|rtk|time|-c)[[:space:]]+)'
ENDS='[[:space:]]*($|[;&)}`"'"'"']|\|\||\\[nrt"]|[0-9]*>&[0-9])'
LISTS="$STARTS"'(/usr/bin/)?(env|printenv|set|(declare|typeset)([[:space:]]+-[pxg]+)*|export([[:space:]]+-p)?)'"$ENDS"

# held <pattern> <text>: 0 when the text holds the pattern, 1 when it does not, and any other
# code when grep could not say, which every caller reads as held. Counted, never -q: a reader
# that leaves at its first match cuts the writer off, and the pipeline then answers for the writer.
held() { printf '%s' "$2" | LC_ALL=C grep -E -c -e "$1" >/dev/null; }

held "$NAMED" "$payload"
case "$?" in 1) bp_holds_pair "$payload" || exit 0 ;; esac

refuse() { printf '%s\n' "$1" >&2; exit 2; }

# The one degraded judgement, for every path that cannot read the command (L370).
refuse_unread() {   # $1 = the text to look in, $2 = why it could not be read
  held "$LISTS" "$1"
  case "$?" in
    1) exit 0 ;;
    *) refuse "REFUSED (env-print-gate.sh): this agent's command names declare, typeset, export, env, printenv or set where a command starts, with no variable named after it, and $2, so the gate cannot tell whether it prints the whole environment into the transcript. Print the names only (\`compgen -v\` in bash, \`typeset +\` in zsh), or name the one variable to read (\`declare -p NAME\`) (claude-config#4762)." ;;
  esac
}

if ! . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null || ps_reader_missing python3; then
  refuse_unread "$payload" "python3 (or lib/push-scope.sh) is missing; install python3"
fi
# Cleaned before it is parsed: a lone surrogate escape survives python3's parse and raises when the
# command is written back out (claude-config#1944).
payload="$(ps_clean_payload "$payload")"

parsed="$(printf '%s' "$payload" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    sys.exit(3)
if not isinstance(d, dict) or "agent_id" not in d:
    sys.exit(4)
ti = d.get("tool_input") or {}
cmd = ti.get("command") if isinstance(ti, dict) else ""
sys.stdout.write(str(d.get("agent_id") or "") + "\x1f" + (cmd if isinstance(cmd, str) else ""))
' 2>/dev/null)"; prc=$?
# JSON that parses but is not shaped like a call (the command as a list of its words, the input as
# one string, the payload inside a list) is judged by every word it holds, by the shared rule (#2057).
case "$prc" in 0|4) ps_payload_unread "$payload" command && prc=3 ;; esac
[ "$prc" -eq 4 ] && exit 0
[ "$prc" -eq 0 ] || refuse_unread "$(ps_payload_text "$payload")" "the gate could not read the hook payload as a call"
agent="${parsed%%$'\x1f'*}"
cmd="${parsed#*$'\x1f'}"
[ -n "$agent" ] || agent="(no id given)"

# The words were found somewhere in the payload, which holds more than the command.
held "$NAMED" "$cmd"
case "$?" in 1) bp_holds_pair "$cmd" command || exit 0 ;; esac

said="$(printf '%s' "$cmd" | python3 "$HOOK_DIR/lib/agent-overrides.py" environment-refusal "$agent" 2>&1)"; rc=$?
# 10 is the reader's "nothing to refuse"; 1 is what Python exits on a crash, so it is unread.
case "$rc" in
  10) exit 0 ;;
  0) refuse "REFUSED (env-print-gate.sh): $said" ;;
  *) refuse_unread "$cmd" "lib/agent-overrides.py could not read it (exit $rc: ${said##*$'\n'})" ;;
esac
