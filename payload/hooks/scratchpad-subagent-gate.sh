#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# scratchpad-subagent-gate.sh
# Claude Code PreToolUse(Write|Bash) hook: refuse a SUBAGENT writing a file straight into the
# session's scratchpad directory, rather than into a subdirectory of its own (claude-config#527).
#
# Every agent a session dispatches is handed the SAME scratchpad. On 2026-09-21 in Slate, the agent
# for slate#2572 wrote pr-body.md there and its sibling for slate#2571 overwrote it with its own PR
# body between the Write and the `gh pr create` that read it. It was caught only because the
# harness said the file had changed on disk; otherwise PR #2586 would have carried PR #2585's
# description, and a wrong body on a PR reads as deliberate. A generic name in a shared folder is a
# collision waiting for the first two agents that pick the same obvious name, and a rule telling
# them not to lives only in a prompt (L27).
#
# So a subagent's write directly into the scratchpad ROOT is refused, and the refusal names the
# exact path to use instead: the same file under <scratchpad>/<its agent id>/. ANY subdirectory is
# allowed, because a brief that says "write to scratchpad/2572/" is already doing the right thing.
# The main thread is left alone: it has no sibling to collide with, and it is where a file meant
# for every agent to READ is written.
#
# The same holds for the session's NOTES FOLDER (claude-config#2490), ~/.claude/state/session-notes/
# <project>/<session>/, where agents' working folders live now that a restart of the Mac has been
# seen to empty the scratchpad: its root is the main session's (handoff.md), and a subagent's write
# there is refused the same way.
#
# WHO IS CALLING is read from `agent_id`, present only inside a subagent (measured 2026-09-17, see
# playwright-subagent-gate.sh). A SCRATCHPAD is a directory named `scratchpad` under the harness's
# per user temp folder, /tmp/claude-<uid>/ or its /private spelling, so a project folder that
# happens to be called scratchpad is not touched.
#
# Bash is covered for the shapes that CREATE a file, a redirect (> or >>) and tee, because agents
# write through the shell as often as through Write. It is a scan of the command text, so a write
# spelled another way (a script that opens the file itself, cp, a variable holding the path) is not
# seen; it narrows the collision, it does not prove one impossible.
#
# Fails OPEN on a payload it cannot read, loudly: refusing would stop every write in the session
# with no remedy inside it, and silence would leave the gate off with everything looking normal.

set -uo pipefail

payload="$(cat 2>/dev/null || true)"

# It runs on every Bash call in every session, so the common case leaves before python starts: a
# payload that names no agent id or no scratchpad cannot be a subagent writing into one. A payload
# too broken to contain either is still one this gate cannot judge, and says so below. The agent id
# and a folder, in either order, are asked as one regular expression anchored by ^.* and read byte
# by byte, never a case pattern with a star before each: bash tries the second star again from
# every scratchpad, so a payload naming scratchpad many times and no agent id takes time in the
# square of its size (claude-config#4570).
Q='[\"'\''$]*'
FOLDER_NAMED="s${Q}c${Q}r${Q}a${Q}t${Q}c${Q}h${Q}p${Q}a${Q}d|s${Q}e${Q}s${Q}s${Q}i${Q}o${Q}n${Q}-${Q}n${Q}o${Q}t${Q}e${Q}s"
NAMES_AGENT_AND_FOLDER='^.*("agent_id".*('"$FOLDER_NAMED"')|('"$FOLDER_NAMED"').*"agent_id")'
names_agent_and_folder() {   # $1 = the payload as it came
  local LC_ALL=C
  [[ "$1" =~ $NAMES_AGENT_AND_FOLDER ]]
}
if ! names_agent_and_folder "$payload"; then
  case "$payload" in *'"tool_name"'*) exit 0 ;; esac
fi

# A call it lets through without judging says so in a systemMessage, since Claude Code discards a
# PreToolUse hook's stderr on exit 0 (#1906). Sourced here, after the common case has left.
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Cleaned by the shared reader before python3 parses it: a lone surrogate escape survives the parse
# and raises when the path is written back out (claude-config#1944). Without the library the payload
# is read as it came, exactly as before, so its absence takes nothing away from this gate.
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"

verdict="$(printf '%s' "$payload" | python3 -c '
import json, os, re, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception as e:
    print("unreadable\t" + type(e).__name__); sys.exit()
if not isinstance(d, dict):
    print("unreadable\tthe payload is not a JSON object"); sys.exit()
tool = d.get("tool_name")
if tool not in ("Write", "Bash") or "agent_id" not in d:
    print("allow\t"); sys.exit()
agent = str(d.get("agent_id") or "agent")
inp = d.get("tool_input") or {}
# A scratchpad ROOT file: <temp>/claude-<uid>/<project>/<session>/scratchpad/<name>, nothing deeper.
# Or a notes folder ROOT file (#2490): .claude/state/session-notes/<project>/<session>/<name>, the
# folder a restart cannot clear, where agents are now given their working folders (lib/session_notes.py).
SEG = r"[^/\s\"\x27]+"
ROOT_FILE = (r"(?:(?:/private)?/tmp/claude-[0-9]+/" + SEG + "/" + SEG + "/scratchpad/" + SEG
             + r"|~?(?:/" + SEG + r")*?/\.claude/state/session-notes/" + SEG + "/" + SEG + "/" + SEG + ")")
def suggest(path):
    head, name = os.path.split(path)
    return os.path.join(head, agent, name)
targets = []
unread = ""
if tool == "Write":
    p = inp.get("file_path") or ""
    if re.fullmatch(ROOT_FILE, p):
        targets.append(p)
else:
    cmd = inp.get("command") or ""
    readings = [cmd]
    if re.search(r"[\\\"\x27]", cmd):
        try:
            import importlib.util
            sys.dont_write_bytecode = True
            spec = importlib.util.spec_from_file_location("shell_words", os.path.join(sys.argv[1], "lib", "shell-words.py"))
            sw = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(sw)
            readings.append(sw.quoting_off(cmd))
        except Exception as e:
            unread = type(e).__name__
    # The target of a redirect or of tee, quoted or not.
    # The path has to END where the shell word ends, or a file deeper down matches as its own
    # first directory.
    for text in readings:
        for m in re.finditer(r"(?:>>?|\btee(?:\s+-a)?)\s*[\"\x27]?(" + ROOT_FILE + r")(?=$|[\s\"\x27;|&)<>])", text):
            targets.append(m.group(1))
if not targets and unread:
    print("plain-only\t" + unread); sys.exit()
if not targets:
    print("allow\t"); sys.exit()
print("refuse\t" + "; ".join("%s -> %s" % (t, suggest(t)) for t in dict.fromkeys(targets)))
' "$HOOK_DIR" 2>&1)"

case "$verdict" in
  plain-only$'\t'*)
    hook_allow_notice "SCRATCHPAD SUBAGENT GATE READ THIS COMMAND ONLY AS TYPED: scratchpad-subagent-gate.sh could not read its words through lib/shell-words.py (${verdict#*$'\t'}), so a path written with a backslash, quotes or a dollar quote inside it was not checked for a subagent writing into the shared scratchpad."
    ;;
  refuse$'\t'*)
    echo "REFUSED: a subagent is writing straight into the scratchpad or notes folder every agent in this session shares, where a sibling picking the same name overwrites it between your write and your read (claude-config#527). Write it in a subdirectory of your own instead: ${verdict#*$'\t'}. Create the directory first (mkdir -p), and read the file back from that same path." >&2
    exit 2
    ;;
  allow$'\t'*)
    exit 0
    ;;
  unreadable$'\t'*)
    hook_allow_notice "SCRATCHPAD SUBAGENT GATE DID NOT RUN: scratchpad-subagent-gate.sh could not read the hook payload (${verdict#*$'\t'}), so this write was let through without checking whether a subagent was writing into the shared scratchpad."
    ;;
  *)
    hook_allow_notice "SCRATCHPAD SUBAGENT GATE DID NOT RUN: scratchpad-subagent-gate.sh failed (${verdict//$'\n'/ }), so this write was let through without checking whether a subagent was writing into the shared scratchpad."
    ;;
esac
