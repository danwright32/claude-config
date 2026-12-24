#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# amend-force-push-gate.sh
# Claude Code PreToolUse(Bash) hook: refuse a SUBAGENT's git command that rewrites a commit it already
# made, `git commit --amend` and a forced `git push` (--force, -f, --force-with-lease, a +refspec),
# saying the rule the global CLAUDE.md gives every dispatched builder (claude-config#1856):
# never amend a commit or force push; add a new commit and push normally.
#
# On 2026-10-28 the #1806 builder tried to amend its own commit after a push review finding, the auto
# mode classifier refused it as "Git Destructive", and the push that followed sent the commit without
# the fix, which the builder then added as a new commit. The #1840 builder and a merge brief hit the
# same refusal for a force push the same night. Builders found the rule by trial, a round trip each
# time, and a rule that lives only in a prompt is a hope (L27), so this makes it hold.
#
# WHAT A REWRITE IS is lib/agent-overrides.py's `rewrites`, over lib/shell-words.py, the one reading
# every gate uses: behind rtk, env, a cd, an if or a `bash -c` string alike, and inside a rebase's
# --exec. Words that only mention one (a commit message, an echo, a grep) are not one.
#
# WHO IS ASKED is read from agent_id, which only a subagent's payload carries (measured on Claude Code
# 2.1.274, see playwright-subagent-gate.sh). The main session is not judged: Dan sees what it runs,
# and it is where a deliberate rewrite, when one is ever needed, is done.
#
# An agent's payload this cannot judge (no python3, or the reader failing) is refused when it names
# --amend, a force, or a push with -f or a leading +: an agent can say it plainly and run it again,
# while one let through unread is the defect this exists for (L42, L490).
#
# No override.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat 2>/dev/null || true)"

# Only a subagent's git command is judged, and only one naming an amend or a push, so nearly every
# call leaves before python starts, and the main session's before any library loads.
case "$payload" in *'"agent_id"'*) ;; *) exit 0 ;; esac
# A pair of braces can make each of those words with none of
# them in the text (`git pu{sh,sh}`, `git commit -{-amend,-no-edit}`, `env -u {X,gi}t push`,
# claude-config#5178), so a command holding one is read whatever it names. In the payload a {
# of the command is one no " follows: every { of the JSON around it opens a key. So can a quote
# or a backslash inside a word, which the shells take out (`g\it push --force`, `"g"it pu'sh'`,
# claude-config#5179): lib/brace-pair.sh says which texts hold either, and such a text is read.
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
made=0
bp_holds_pair "$payload" && made=1
case "$payload" in *git*|*'{'[!\"]*) ;; *) [ "$made" = 1 ] || exit 0 ;; esac
case "$payload" in *--am*|*push*|*'{'[!\"]*) ;; *) [ "$made" = 1 ] || exit 0 ;; esac

refuse() { printf '%s\n' "$1" >&2; exit 2; }

# The one degraded judgement, for every path that cannot read the command (L370).
refuse_unread() {   # $1 = the text to look in, $2 = why it could not be read
  case "$1" in
    *--am*|*--force*|*push*' -f'*|*push*' +'*|*push*':+'*)
      refuse "REFUSED (amend-force-push-gate.sh): this agent's command names an amend or a force push, and $2, so the gate cannot tell what it does. Never amend a commit or force push: add a new commit and push normally (claude-config#1856)." ;;
  esac
  exit 0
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
# one string, the payload inside a list) read above as an empty command or a call from nobody, and
# passed in silence. It is judged by every word it holds instead, by the shared rule (#2057): a push
# with -f sent as a list reads as one only once its words are joined.
case "$prc" in 0|4) ps_payload_unread "$payload" command && prc=3 ;; esac
[ "$prc" -eq 4 ] && exit 0
[ "$prc" -eq 0 ] || refuse_unread "$(ps_payload_text "$payload")" "the gate could not read the hook payload as a call"
agent="${parsed%%$'\x1f'*}"
cmd="${parsed#*$'\x1f'}"
[ -n "$agent" ] || agent="(no id given)"

case "$cmd" in *--am*|*push*|*'{'*,*'}'*) ;; *) bp_holds_pair "$cmd" command || exit 0 ;; esac

said="$(printf '%s' "$cmd" | python3 "$HOOK_DIR/lib/agent-overrides.py" rewrite-refusal "$agent" 2>&1)"; rc=$?
# 10 is the reader's "nothing to refuse"; 1 is what Python exits on a crash, so it is unread.
case "$rc" in
  10) exit 0 ;;
  0) refuse "REFUSED (amend-force-push-gate.sh): $said" ;;
  *) refuse_unread "$cmd" "lib/agent-overrides.py could not read it (exit $rc: ${said##*$'\n'})" ;;
esac
