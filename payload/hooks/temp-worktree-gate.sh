#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# temp-worktree-gate.sh
# Claude Code PreToolUse(Bash|EnterWorktree) hook: refuse a git worktree placed under a temp folder a
# restart empties (/tmp, /private/tmp, /var/folders, $TMPDIR), by `git worktree add`, `git worktree
# move` or EnterWorktree's path, naming the repository's .claude/worktrees/<name> instead
# (claude-config#2528).
#
# On 2026-11-09 a restart emptied /private/tmp and took an agent's worktree holding an uncommitted
# fix. #2490 told agents in the global rules and the briefs to put worktrees in the repository's
# .claude/worktrees/, and a rule that lives only in a prompt is a hope (L27), so this makes it hold.
#
# WHAT A TEMP WORKTREE IS is lib/temp-worktree.py's, over lib/shell-words.py, the one reading every
# gate uses: behind rtk, env, a cd or a `bash -c` string, with git's -C folders composed, absolute or
# relative. Words that only mention one (an echo, a commit message, the quoted finding of an issue
# spool note, claude-config#3952) are not one, and list, remove and prune pass. A repository that is
# itself in a temp folder loses nothing more by its worktree being there, so a worktree of one
# passes.
#
# WHO IS ASKED: everyone. A restart takes the main session's worktree as surely as an agent's.
#
# A call this cannot read (no python3, a library missing, a payload that is not a call, a path held
# in a variable, the reader crashing) is refused when it names a worktree add or move, or holds a
# word cut by quoting or made by braces, which can spell either, and passes otherwise (L42, L490):
# a path nobody can know may be a temp one, and writing it literally costs one retry. The cut word
# is asked of lib/brace-pair.sh alone, so with that library missing as well such a call passes.
#
# Override, for one command and visible in it: ALLOW_TEMP_WORKTREE=1 <the same command>.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"

refuse() { printf 'REFUSED (temp-worktree-gate.sh): %s\n' "$1" >&2; exit 2; }

# The one degraded judgement, for every path that cannot read the call (L370).
refuse_unread() {   # $1 = the text to look in, $2 = why it could not be read
  case "$1" in *ALLOW_TEMP_WORKTREE=1*) exit 0 ;; esac
  case "$1" in
    *"worktree add"*|*"worktree move"*|*EnterWorktree*path*)
      refuse "this call places a git worktree, and $2, so whether it goes under a temp folder a restart empties cannot be told. Put worktrees in the repository's .claude/worktrees/ folder, with the path written literally (claude-config#2528). If this worktree really is throwaway, for this one command: ALLOW_TEMP_WORKTREE=1 <the same command>." ;;
  esac
  # A word cut by a quote or a backslash, or made by a pair of braces, can be the worktree or
  # the add in a text that holds neither as typed, and nothing here can write it plain. Asked
  # only of the library itself: its stand in says yes to most commands, which is a reading
  # where one can be made and would be a refusal of nearly everything here.
  if declare -F bp_holds_split >/dev/null && bp_holds_pair "$1"; then
    refuse "this call holds a word written with a quote, a backslash or braces inside it, which can spell git worktree add, and $2, so whether it places a git worktree under a temp folder a restart empties cannot be told. Write the command's words plain, or put that right first (claude-config#5179). If it places no worktree under a temp folder, for this one command: ALLOW_TEMP_WORKTREE=1 <the same command>."
  fi
  exit 0
}

# A pair of braces the shells expand makes the word in a text that holds it nowhere (`git
# {-cx.y=wor,wor}ktree add /tmp/x`, claude-config#5178), so a text holding one is read like a text
# holding the word. Which text holds one is lib/brace-pair.sh's to say.
# shellcheck source=lib/brace-pair.sh
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }

{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_read_payload >/dev/null; } || {
  payload="$(cat)"
  case "$payload" in *orktree*) ;; *) bp_holds_pair "$payload" || exit 0 ;; esac
  refuse_unread "$payload" "lib/push-scope.sh could not be loaded from $HOOK_DIR/lib; reinstall the hooks with claude-sync pull"
}

payload="$(ps_read_payload)"
# Nearly every call leaves here, before anything starts.
case "$payload" in
  *orktree*) ;;
  *) bp_holds_pair "$payload" || exit 0 ;;
esac

unparsed() {
  ps_unparsed_refuse "$payload" temp-worktree-gate.sh ALLOW_TEMP_WORKTREE \
    "a git worktree placed under a temp folder a restart empties" '*worktree add*' '*worktree move*' '*EnterWorktree*path*'
}

if ps_reader_missing python3 || [ ! -f "$HOOK_DIR/lib/temp-worktree.py" ]; then
  refuse_unread "$(ps_payload_text "$payload")" "python3 (or lib/temp-worktree.py) is missing; install python3 or reinstall the hooks"
fi

case "$payload" in
  *'"EnterWorktree"'*)
    kind=enter
    ps_payload_unread "$payload" path && unparsed
    parsed="$(printf '%s' "$payload" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
ti = d.get("tool_input") or {}
cwd = d.get("cwd")
sys.stdout.write((ti.get("path") or "") + "\x1f" + (cwd if isinstance(cwd, str) else ""))
' 2>/dev/null)" || unparsed ;;
  *)
    kind=bash
    # jq where it is, python3 otherwise, as every gate reads a command (lib/push-scope.sh).
    parsed="$(ps_parse_payload "$payload" raw 2>/dev/null)" || unparsed
    case "${parsed%%$'\x1f'*}" in
      *worktree*) ;;
      *) bp_holds_pair "${parsed%%$'\x1f'*}" command || exit 0 ;;
    esac
    ps_payload_unread "$payload" command && unparsed ;;
esac
value="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cwd" ] || cwd="$PWD"
[ -n "$value" ] || exit 0
look="$value"
if [ "$kind" = bash ]; then
  ps_has_override "$value" ALLOW_TEMP_WORKTREE && exit 0
else
  look="EnterWorktree path $value"
fi

said="$(printf '%s' "$value" | python3 "$HOOK_DIR/lib/temp-worktree.py" "$kind" "$cwd" 2>&1)"; rc=$?
# 10 is the reader's "nothing to refuse"; 3 is a call naming a worktree that it cannot read, and
# anything else a crash, judged by the words the call holds.
case "$rc" in
  10) exit 0 ;;
  0) refuse "$said" ;;
  3) refuse "this call places a git worktree, and $said. Put worktrees in the repository's .claude/worktrees/ folder (claude-config#2528). If this worktree really is throwaway, for this one command: ALLOW_TEMP_WORKTREE=1 <the same command>." ;;
  *) refuse_unread "$look" "lib/temp-worktree.py could not read it (exit $rc: ${said##*$'\n'})" ;;
esac
