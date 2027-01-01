#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# no-verify-gate.sh
# Claude Code PreToolUse(Bash|Edit|Write|MultiEdit|NotebookEdit) hook: refuse an AGENT's command that skips the repository's own
# git hooks (claude-config#1587), a git command or, since claude-config#2160, any other. Nothing lets one through (claude-config#1666). Also refuses an
# agent's git command reading a file from /dev/stdin, which hangs on a prompt (claude-config#1765).
#
# On 2026-10-23 a Bidspoke builder agent made two commits with `git commit --no-verify` because the
# pre-commit typecheck and lint were slow under load, then handed back "no `--no-verify`, no
# overrides". CI ran every check and they passed, so nothing broken shipped; but nothing refused the
# skip, and the gates this config adds run on a push or a merge, never on a commit, so the
# repository's own hooks are the only check that runs before the commit exists.
#
# WHAT A SKIP IS is lib/agent-overrides.py's one reading (`skips`): --no-verify on any git
# subcommand, commit's -n, a core.hooksPath set with -c, and HUSKY=0 and the other hook managers'
# switches, behind rtk, env, an if or a `bash -c` string alike, and inside a rebase's --exec. Words
# that only mention one (a commit message, an echo, a grep) are not one. Since claude-config#2135 it
# is also a git config that CHANGES core.hooksPath, in any scope and either spelling (set, unset,
# --add, --replace-all, the core section removed or renamed, or --edit): -c moves the hooks for one
# command, a config write moves them for every later one. Reading the key is not a change. An agent
# never writes the setting itself, even to a folder of tracked hooks; it runs the repository's own
# hook install script, which this gate does not read into, so the install keeps working.
#
# Since claude-config#2140 the other routes to the same setting count too: config given to git through
# the environment (GIT_CONFIG_COUNT with its numbered keys, GIT_CONFIG_PARAMETERS, and GIT_CONFIG_GLOBAL,
# GIT_CONFIG_SYSTEM or GIT_CONFIG naming a whole file), git's --config-env, a config include added or
# changed with -c or git config, and a key the shell spells so the gate cannot read it. And because no
# Bash gate sees the file tools, this gate is also registered for Edit, Write, MultiEdit and
# NotebookEdit (NotebookEdit is let through, since it only edits notebook files), and refuses an agent's edit of a git config file (the repository's or a worktree's, the global one, or
# any file an include names) that changes the hooks location or an include, as git reads them.
#
# Since claude-config#2160 the routes #2140 left out count as well, on a command that is not git too:
# a hook switch or a git environment setting (GIT_DIR, GIT_COMMON_DIR, or one that carries git config) set
# in front of any command, git's --git-dir, and a shell command that names a git config file.
#
# WHO IS ASKED is read from agent_id, which only a subagent's payload carries (measured on Claude
# Code 2.1.274, see playwright-subagent-gate.sh). The main session is not judged: Dan sees what it
# runs.
#
# NO APPROVAL. #1587 shipped one, the main session approving one agent for two hours by a file in a
# folder of approvals. Dan removed it on 2026-10-24 ("Remove it", claude-config#1666): an agent could
# write that file itself with the Write tool, which no Bash gate sees. So an agent's skip is always
# refused. The main session, which this gate does not judge, runs where Dan sees it.
#
# An agent's payload this cannot judge (no python3, or the reader missing or failing) is refused when
# it names a skip's words, or standard input's device path (the second rule below), at all: an agent
# can rerun without them, while one let through unread is the defect this exists for (L42, L490).
#
# A SECOND RULE, THE SAME AGENTS' GIT COMMANDS: STANDARD INPUT BY ITS DEVICE PATH (claude-config#1765).
# A worktree subagent's `git commit -F /dev/stdin <<EOF` hung 2 of 2 times (10,469 s on 2026-10-05
# and 1,241 s on 2026-10-26): Claude Code's own worktree check turned the device path into a
# permission prompt, which a background agent can never show, so the call waited until the agent was
# stopped. The same heredoc through `-F -` ran 418 times and never hung, and no hook here asks. So an
# agent's git command reading a file from /dev/stdin or /dev/fd/0 (-F, --file, --file=, a glued -F
# value, or the path as an argument) is refused at once, naming `-F <file>` or `-F -` instead. The
# reading is lib/agent-overrides.py's `stdin-device`, over the same lib/shell-words.py reading, so a
# message or a heredoc body naming the path is not one. A python3 that cannot run refuses a command
# naming the path, as it does a skip's words. Live, Claude Code raises that prompt BEFORE this hook
# runs (checked 2026-10-26), so the hang itself is answered by the job-watcher mod at the permission
# prompt, in the same words (lib/agent-overrides.py stdin-device-refusal); this rule stays for the
# day the hooks run first.
#
# No override.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat 2>/dev/null || true)"

case "$payload" in *'"agent_id"'*) ;; *) exit 0 ;; esac
# A file edit is read whatever it names: a file a config include names need not mention git
# (claude-config#2140). So, since claude-config#2160, is a shell command, which can write that file
# with no git in it, and can set HUSKY=0 or GIT_DIR in front of a script with no git in lower case.
# What is left out is a payload that is neither a file edit nor a shell command.
case "$payload" in *git*|*'"file_path"'*|*'"command"'*) ;; *) exit 0 ;; esac

refuse() { printf '%s\n' "$1" >&2; exit 2; }

# core.hooksPath as git reads it, in any case (claude-config#2135): a glob, used unquoted in a case
# pattern so its brackets match.
HOOKS_KEY_ANY_CASE='[hH][oO][oO][kK][sS][pP][aA][tT][hH]'
# A config include (include.path, includeIf), in any case, the same way (claude-config#2140).
INCLUDE_ANY_CASE='[iI][nN][cC][lL][uU][dD][eE]'

# EVERY path that cannot read the command judges the same words the reading path acts on: a skip's
# words and standard input's device path (#1765). Three lessons review rounds on #1587 each found a degraded path judging fewer things than the
# normal one, so they share this one list (L370).
refuse_unread() {   # $1 = the text to look in, $2 = why it could not be read
  # git reads the key in any case, so it is matched in any case (claude-config#2135), as are the
  # other ways a git config can change it unread: a section's removal or rename, and an edit.
  # Since claude-config#2140 also config given through the environment or --config-env, a config
  # include in any case, and a git config file's own path, for the file edit route.
  case "$1" in
    *no-verify*|*$HOOKS_KEY_ANY_CASE*|*HUSKY*|*LEFTHOOK*|*SIMPLE_GIT_HOOKS*|*-section*|*config*edit*|*config*-e*|\
    *GIT_CONFIG*|*config-env*|*$INCLUDE_ANY_CASE*|*.git/config*|*config.worktree*|*gitconfig*|\
    *GIT_DIR*|*GIT_COMMON_DIR*|*git-dir*|*git/config*)
      refuse "REFUSED (no-verify-gate.sh): this agent's command names a way to skip the repository's git hooks, and $2, so the gate cannot tell what it does. Run the command without it." ;;
    */dev/stdin*|*/dev/fd/0*)
      refuse "REFUSED (no-verify-gate.sh): this agent's command names standard input's device path, and $2, so the gate cannot tell whether git reads it. Write the message to a file and pass -F <file>, or use -F - (claude-config#1765)." ;;
  esac
  exit 0
}

# The payload and the skip are both read with python3. Without it nothing here can tell a skip from
# a mention, so an agent's command naming those words is refused, saying what is missing (L490).
if ! . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null || ps_reader_missing python3; then
  refuse_unread "$payload" "python3 (or lib/push-scope.sh) is missing; install python3"
fi
# Cleaned before it is parsed: a lone surrogate escape survives python3's parse and raises when the
# command is written back out (claude-config#1944).
payload="$(ps_clean_payload "$payload")"

heard="$(printf '%s' "$payload" | python3 -c '
import json, sys, time
began = time.monotonic()
sys.dont_write_bytecode = True
sys.stdout.reconfigure(errors="replace")
payload = sys.stdin.buffer.read()
try:
    d = json.loads(payload.decode("utf-8", "replace"))
except Exception:
    sys.exit(3)
if not isinstance(d, dict) or "agent_id" not in d:
    sys.exit(4)
ti = d.get("tool_input") or {}
cmd = ti.get("command") if isinstance(ti, dict) else ""
tool = d.get("tool_name")
head = (str(d.get("agent_id") or "") + "\x1f" + (tool if isinstance(tool, str) else "") + "\x1f"
        + (cmd if isinstance(cmd, str) else "")).encode(sys.stdout.encoding, "replace").replace(b"\0", b"").rstrip(b"\n")
def framed(fields):
    n = 0
    while any(b"@nv%d;" % n in text for _name, _code, text in fields):
        n += 1
    mark = b"@nv%d;" % n
    return mark + b"\n" + b"".join(
        name.encode() + b"\x1f%d\x1f%d\x1f%d\x1f" % (code, len(text.decode("utf-8", "surrogateescape")), len(text)) + text + mark
        for name, code, text in fields)
sys.stdout.buffer.write(framed([("head", 0, head)]))
sys.stdout.buffer.flush()
try:
    import importlib.util, os
    spec = importlib.util.spec_from_file_location("agent_overrides", os.path.join(sys.argv[1], "lib", "agent-overrides.py"))
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    told = lib.no_verify_answers(payload, head, sys.argv[1], sys.argv[2], int(sys.argv[3]), began)
except Exception:
    import traceback
    crash = traceback.format_exc().encode("utf-8", "backslashreplace").replace(b"\0", b"").rstrip(b"\n")
    told = [(name, 1, crash) for name in ("edit", "device", "named", "skips", "advice")]
sys.stdout.buffer.write(framed(told))
' "$HOOK_DIR" "${BASH_SOURCE[0]##*/}" "$SECONDS" 2>/dev/null)"; prc=$?
pyrc=$prc; parsed=""
NV_REST="$heard"; NV_MARK=""; NV_NAME=""; NV_CODE=""; NV_TEXT=""
nv_mark() {
  local lead="${NV_REST:0:32}"
  case "$lead" in '@nv'*';'$'\n'*) ;; *) return 1 ;; esac
  NV_MARK="${lead%%$'\n'*}"
  NV_REST="${NV_REST:${#NV_MARK}+1}"
}
nv_field() {
  local lead="${NV_REST:0:96}" chars bytes n
  case "$lead" in *$'\x1f'*$'\x1f'*$'\x1f'*$'\x1f'*) ;; *) return 1 ;; esac
  NV_NAME="${lead%%$'\x1f'*}"; lead="${lead#*$'\x1f'}"
  NV_CODE="${lead%%$'\x1f'*}"; lead="${lead#*$'\x1f'}"
  chars="${lead%%$'\x1f'*}"; lead="${lead#*$'\x1f'}"
  bytes="${lead%%$'\x1f'*}"
  for n in "$NV_CODE" "$chars" "$bytes"; do
    case "$n" in ''|*[!0-9]*) return 1 ;; esac
  done
  NV_REST="${NV_REST:${#NV_NAME}+${#NV_CODE}+${#chars}+${#bytes}+4}"
  for n in "$chars" "$bytes"; do
    n=$((10#$n))
    [ "${NV_REST:n:${#NV_MARK}}" = "$NV_MARK" ] || continue
    NV_TEXT="${NV_REST:0:n}"
    case "$NV_TEXT" in *"$NV_MARK"*) continue ;; esac
    NV_REST="${NV_REST:n+${#NV_MARK}}"
    return 0
  done
  case "$NV_REST" in *"$NV_MARK"*) ;; *) return 1 ;; esac
  NV_TEXT="${NV_REST%%"$NV_MARK"*}"
  NV_REST="${NV_REST:${#NV_TEXT}+${#NV_MARK}}"
}
NV_edit_code=""; NV_device_code=""; NV_named_code=""; NV_skips_code=""; NV_advice_code=""
NV_edit_said=""; NV_device_said=""; NV_named_said=""; NV_skips_said=""; NV_advice_said=""
nv_answers() {
  nv_mark || return 0
  while nv_field; do
    case "$NV_NAME" in
      edit) NV_edit_code="$NV_CODE"; NV_edit_said="$NV_TEXT" ;;
      device) NV_device_code="$NV_CODE"; NV_device_said="$NV_TEXT" ;;
      named) NV_named_code="$NV_CODE"; NV_named_said="$NV_TEXT" ;;
      skips) NV_skips_code="$NV_CODE"; NV_skips_said="$NV_TEXT" ;;
      advice) NV_advice_code="$NV_CODE"; NV_advice_said="$NV_TEXT" ;;
    esac
  done
}
if nv_mark && nv_field && [ "$NV_NAME" = head ]; then
  parsed="$NV_TEXT"; prc=0
  nv_answers
else
  [ "$prc" -ne 0 ] || prc=1
fi
ARC=1; ASAID=""
answer() {
  local code="NV_$1_code" said="NV_$1_said"
  ARC="$pyrc"; ASAID=""
  case "$ARC" in ''|0|10|20) ARC=1 ;; esac
  [ -n "${!code:-}" ] || return 0
  ARC="${!code}"; ASAID="${!said:-}"
}
case "$prc" in 0|4) ps_payload_unread "$payload" command && prc=3 ;; esac
[ "$prc" -eq 4 ] && exit 0
[ "$prc" -eq 0 ] || refuse_unread "$(ps_payload_text "$payload")" "the gate could not read the hook payload as a call"
agent="${parsed%%$'\x1f'*}"
rest="${parsed#*$'\x1f'}"
tool="${rest%%$'\x1f'*}"
cmd="${rest#*$'\x1f'}"
[ -n "$agent" ] || agent="(no id given)"

case "$tool" in
  Edit|Write|MultiEdit)
    ps_payload_unread "$payload" file_path && refuse_unread "$(ps_payload_text "$payload")" "the gate could not read the hook payload as a file edit"
    answer edit; edit="$ASAID"; erc="$ARC"
    case "$erc" in
      10) exit 0 ;;
      0) refuse "REFUSED (no-verify-gate.sh): agent $agent: $edit
Hand back to the main session saying which hooks setting the work needs, rather than writing it." ;;
      20) refuse "REFUSED (no-verify-gate.sh): agent $agent: $edit
Send the same call again, unchanged." ;;
      *) refuse_unread "$(ps_payload_text "$payload")" "lib/agent-overrides.py could not read the edit (exit $erc: ${edit##*$'\n'})" ;;
    esac ;;
  NotebookEdit) exit 0 ;;
esac

case "$cmd" in
  */dev/stdin*|*/dev/fd/0*)
    answer device; dev="$ASAID"; drc="$ARC"
    case "$drc" in
      10) ;;
      0) refuse "REFUSED (no-verify-gate.sh): $dev" ;;
      *) refuse_unread "$cmd" "lib/agent-overrides.py could not read it (exit $drc: ${dev##*$'\n'})" ;;
    esac ;;
esac

if [ "$tool" = "Bash" ]; then
  answer named; named="$ASAID"; nrc="$ARC"
  case "$nrc" in
    10) ;;
    0) refuse "REFUSED (no-verify-gate.sh): agent $agent: $named
Hand back to the main session saying which hooks setting the work needs, rather than writing it." ;;
    20) refuse "REFUSED (no-verify-gate.sh): agent $agent: $named
Send the same call again, unchanged." ;;
    *) refuse_unread "$cmd" "lib/agent-overrides.py could not read it (exit $nrc: ${named##*$'\n'})" ;;
  esac
fi

# A git config is read whatever it names, since a section's removal or an edit changes the key
# without naming it (claude-config#2135). So is config through the environment, any -c (whose key the
# shell may spell so no word names it), and a config include (claude-config#2140). So is any of git's
# environment settings, and a git directory named on the command (claude-config#2160). So is a
# command holding a pair of braces, which can make any of those words with none of them in the
# text (`git push --no-verif{y,y}`, claude-config#5178), and one holding a word cut by a quote or
# a backslash, which the shells take out (`git c\ommit -n`, `git push --no-verif\y`,
# claude-config#5179): lib/brace-pair.sh says which commands hold one.
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
case "$cmd" in
  *commit*|*no-verify*|*$HOOKS_KEY_ANY_CASE*|*HUSKY*|*LEFTHOOK*|*SIMPLE_GIT_HOOKS*|*config*|*CONFIG*|*-c*|*$INCLUDE_ANY_CASE*|\
  *GIT_*|*git-dir*|*'{'*,*'}'*) ;;
  *) bp_holds_pair "$cmd" command || exit 0 ;;
esac

answer skips; found="$ASAID"; rc="$ARC"
case "$rc" in
  10) exit 0 ;;
  0) ;;
  *) refuse_unread "$cmd" "lib/agent-overrides.py could not read it (exit $rc: ${found##*$'\n'})" ;;
esac

install=""
answer advice
[ "$ARC" = 0 ] && install="
$ASAID"

refuse "REFUSED (no-verify-gate.sh): agent $agent ran a command that skips the repository's own git hooks:
  ${found//$'\n'/$'\n'  }$install
Those hooks are the only check that runs before the commit exists, and an agent skipping them is what claude-config#1587 records. No agent may skip them (claude-config#1666). Run it without the skip and wait for the hooks in the foreground, however slow they are. If they cannot pass, stop and hand back to the main session saying why. Whatever happens, never report a skip as not having happened."
