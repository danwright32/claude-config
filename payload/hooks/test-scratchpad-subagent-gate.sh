#!/usr/bin/env bash
# Tests for scratchpad-subagent-gate.sh, which keeps a subagent from writing straight into the
# scratchpad every agent in a session shares (claude-config#527).
#
# On 2026-09-21 in Slate, the agent for slate#2572 wrote pr-body.md into the scratchpad and the
# sibling for slate#2571 overwrote it between the Write and the `gh pr create` that read it. It was
# caught only because the harness said the file had changed on disk.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
G="$DIR/scratchpad-subagent-gate.sh"
pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

SP="/private/tmp/claude-501/-Users-x-proj/0a1b2c3d-sess/scratchpad"
# Built with python so every path and command is JSON escaped exactly as the harness sends it.
payload(){   # $1 = tool  $2 = file_path or command  $3 = agent id, or "-" for the main thread
  python3 -c '
import json, sys
tool, arg, agent = sys.argv[1:4]
d = {"tool_name": tool, "tool_input": {"file_path": arg} if tool == "Write" else {"command": arg}}
if agent != "-": d["agent_id"] = agent
print(json.dumps(d))' "$1" "$2" "$3"
}
run(){ payload "$@" | bash "$G" 2>&1; }
refused(){ out="$(run "$@")"; [ $? -eq 2 ]; }

# --- the incident: a subagent writes a generic name straight into the shared root.
out="$(run Write "$SP/pr-body.md" a1b2)"; rc=$?
[ "$rc" -eq 2 ] && check "a subagent writing straight into the scratchpad is refused" ok \
  || check "a subagent writing straight into the scratchpad is refused" "rc=$rc out=$out"
case "$out" in
  *"$SP/a1b2/pr-body.md"*) check "and is told the exact path of its own subdirectory" ok ;;
  *) check "and is told the exact path of its own subdirectory" "out=$out" ;;
esac

# --- what must stay allowed. A gate that refuses these stops work for no reason.
refused Write "$SP/a1b2/pr-body.md" a1b2 && check "a subagent writing in a subdirectory is allowed" "refused: $out" \
  || check "a subagent writing in a subdirectory is allowed" ok
refused Write "$SP/2572/deep/pr-body.md" a1b2 && check "any subdirectory will do, not only the agent id" "refused: $out" \
  || check "any subdirectory will do, not only the agent id" ok
refused Write "$SP/pr-body.md" - && check "the main thread may write in the root, having no siblings" "refused: $out" \
  || check "the main thread may write in the root, having no siblings" ok
refused Write "$HOME/proj/scratchpad/notes.md" a1b2 && check "a project folder that happens to be called scratchpad is left alone" "refused: $out" \
  || check "a project folder that happens to be called scratchpad is left alone" ok
refused Write "/tmp/claude-501/-Users-x-proj/sess/scratchpad/x.md" a1b2 \
  && check "the /tmp spelling of the same root is refused too" ok \
  || check "the /tmp spelling of the same root is refused too" "allowed: $out"

# --- Bash, because agents write files through the shell as often as through Write. The shapes
#     covered are the ones that create a file: a redirect, an append, and tee.
#
#     Each command is COMPOSED rather than written out, because a suite whose text holds a write
#     into a fixed shared path is what test-suite-scratch-isolation.sh exists to catch, and it
#     cannot tell a payload this gate will parse from a file this suite will write (L245).
heredoc(){   # heredoc <target> -> a command that writes a file there
  printf 'cat %s %s <<X\nbody\nX' ">" "$1"
}
refused Bash "$(heredoc "$SP/pr-body.md")" a1b2 && check "a redirect into the root from a subagent is refused" ok \
  || check "a redirect into the root from a subagent is refused" "allowed: $out"
refused Bash "echo hi >> \"$SP/log.txt\"" a1b2 && check "an append into the root, quoted, is refused" ok \
  || check "an append into the root, quoted, is refused" "allowed: $out"
refused Bash "printf x | tee $SP/out.txt" a1b2 && check "tee into the root is refused" ok \
  || check "tee into the root is refused" "allowed: $out"
refused Bash "mkdir -p $SP/a1b2 && $(heredoc "$SP/a1b2/pr-body.md")" a1b2 && check "a redirect into a subdirectory is allowed" "refused: $out" \
  || check "a redirect into a subdirectory is allowed" ok
refused Bash "gh pr create --body-file $SP/pr-body.md" a1b2 && check "READING a file in the root is allowed" "refused: $out" \
  || check "READING a file in the root is allowed" ok
refused Bash "$(heredoc "$SP/pr-body.md")" - && check "the main thread's redirect into the root is allowed" "refused: $out" \
  || check "the main thread's redirect into the root is allowed" ok

# --- #2490: agents' working folders moved to the session's notes folder, which a restart of the Mac
#     cannot clear, and its root is shared by every agent just as the scratchpad's is.
NF="$HOME/.claude/state/session-notes/-Users-x-proj/0a1b2c3d-sess"
out="$(run Write "$NF/pr-body.md" a1b2)"; rc=$?
[ "$rc" -eq 2 ] && check "#2490 a subagent writing straight into the notes folder root is refused" ok \
  || check "#2490 a subagent writing straight into the notes folder root is refused" "rc=$rc out=$out"
case "$out" in
  *"$NF/a1b2/pr-body.md"*) check "#2490 and is told its own subfolder there" ok ;;
  *) check "#2490 and is told its own subfolder there" "out=$out" ;;
esac
refused Write "$NF/2490/pr-body.md" a1b2 && check "#2490 a subfolder of the notes folder is allowed" "refused: $out" \
  || check "#2490 a subfolder of the notes folder is allowed" ok
refused Write "$NF/handoff.md" - && check "#2490 the main session writes its handoff note in the root" "refused: $out" \
  || check "#2490 the main session writes its handoff note in the root" ok
refused Bash "echo hi > $NF/log.txt" a1b2 && check "#2490 a redirect into the notes folder root is refused" ok \
  || check "#2490 a redirect into the notes folder root is refused" "allowed: $out"
refused Write "$HOME/.claude/state/session-notes/-Users-x-proj/x.md" a1b2 && check "#2490 a file above a session's folder is not this gate's" "refused: $out" \
  || check "#2490 a file above a session's folder is not this gate's" ok

must_refuse(){ refused Bash "$2" a1b2 && check "#5319 $1 is refused" ok || check "#5319 $1 is refused" "allowed: $out"; }
must_allow(){ refused Bash "$2" "${3:-a1b2}" && check "#5319 $1 is allowed" "refused: $out" || check "#5319 $1 is allowed" ok; }
UP="${SP%/scratchpad}"
writes_to(){ printf 'echo hi %s %s' "${2:->}" "$1"; }
must_refuse "a redirect into the root with a backslash after the path's first slash" "echo hi > /\\${SP#/}/b.md"
must_refuse "a redirect into the root with a backslash inside the folder's name" "$(writes_to "${SP%pad}\\pad/b.md")"
must_refuse "a redirect into the root with the folder alone in quotes" "echo hi > \"$SP\"/q.md"
must_refuse "a redirect into the root with one folder name in single quotes" "echo hi > $UP/'scratchpad'/s.md"
must_refuse "an append into the root with the file's name alone in quotes" "$(writes_to "$SP/\"r.md\"" ">>")"
must_refuse "a redirect into the root with its path in a dollar quote" "echo hi > \$'$SP/d.md'"
must_refuse "a redirect into the root with a dollar quote's escape in the path" "echo hi > \$'$SP/d\\x2emd'"
must_refuse "tee into the root with its path in a dollar quote" "printf x | tee \$'$SP/t.md'"
must_refuse "tee -a into the root with the file's name in single quotes" "printf x | tee -a $SP/'u.md'"
must_refuse "a redirect into the notes folder root with its path in a dollar quote" "echo hi > \$'$NF/n.md'"
must_refuse "a redirect into the notes folder root with a backslash in the path" "echo hi > ${NF%sess}\\sess/n.md"
must_refuse "a redirect into the notes folder root with the folder's name cut by quotes" "echo hi > ${NF%%session-notes*}session-'notes'${NF##*session-notes}/n.md"
must_allow "the same backslash spelling into a subdirectory" "echo hi > /\\${SP#/}/a1b2/b.md"
must_allow "the same quoted folder with a subdirectory behind it" "echo hi > \"$SP\"/a1b2/q.md"
must_allow "the same dollar quote into a subdirectory" "echo hi > \$'$SP/a1b2/d.md'"
must_allow "tee with a dollar quote into a subdirectory" "printf x | tee \$'$SP/a1b2/t.md'"
must_allow "a dollar quoted path in the notes folder's subfolder" "echo hi > \$'$NF/5319/n.md'"
must_allow "reading a root file named in a dollar quote" "cat \$'$SP/d.md'"
must_allow "a dollar quoted path in a project folder that happens to be called scratchpad" "echo hi > \$'$HOME/proj/scratchpad/n.md'"
must_allow "the main thread's redirect into the root in a dollar quote" "echo hi > \$'$SP/d.md'" -

# --- a payload it cannot read is let through, and SAYS so, because refusing would stop every write
#     in the session with no remedy and silence would leave the gate off unnoticed (L98).
out="$(printf 'not json' | bash "$G" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && case "$out" in *"DID NOT RUN"*) true ;; *) false ;; esac \
  && check "an unreadable payload is let through, loudly" ok \
  || check "an unreadable payload is let through, loudly" "rc=$rc out=$out"
# Loudly means where the person sees it: Claude Code discards a PreToolUse hook's stderr on exit 0,
# so the notice is the systemMessage on stdout (claude-config#1906). Both ways the reader can fail.
. "$DIR/lib/hook-notice.sh"
out="$(printf 'not json' | bash "$G" 2>/dev/null)"; rc=$?
why="$(hook_notice_verdict "$out" 'SCRATCHPAD SUBAGENT GATE DID NOT RUN')"
[ "$rc" -eq 0 ] && [ -z "$why" ] && check "#1906 an unreadable payload is said as a systemMessage" ok \
  || check "#1906 an unreadable payload is said as a systemMessage" "rc=$rc $why"
NOPY="$(mktemp -d "${TMPDIR:-/tmp}/sp-gate-nopy.XXXXXXXX")"
ln -s "$(command -v cat)" "$NOPY/cat"
out="$(payload Write "$SP/x.md" a1b2 | PATH="$NOPY" "$BASH" "$G" 2>/dev/null)"; rc=$?
rm -rf "$NOPY"
why="$(hook_notice_verdict "$out" 'SCRATCHPAD SUBAGENT GATE DID NOT RUN')"
[ "$rc" -eq 0 ] && [ -z "$why" ] && check "#1906 a reader that cannot start lets the write through, said as a systemMessage" ok \
  || check "#1906 a reader that cannot start lets the write through, said as a systemMessage" "rc=$rc $why"
BARE="$(mktemp -d "${TMPDIR:-/tmp}/sp-gate-bare.XXXXXXXX")"
mkdir -p "$BARE/lib"
cp "$G" "$BARE/scratchpad-subagent-gate.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$BARE/lib" hook-notice.sh >/dev/null 2>&1 && [ ! -e "$BARE/lib/shell-words.py" ] \
  || check "#5319 the bare gate's folder holds the notice helper and no shared reader" "lib/install-hook-libs.py failed, or lib holds: $(ls "$BARE/lib" | tr '\n' ' ')"
out="$(payload Bash "echo hi > \$'$SP/d.md'" a1b2 | bash "$BARE/scratchpad-subagent-gate.sh" 2>/dev/null)"; rc=$?
why="$(hook_notice_verdict "$out" 'SCRATCHPAD SUBAGENT GATE READ THIS COMMAND ONLY AS TYPED')"
[ "$rc" -eq 0 ] && [ -z "$why" ] && check "#5319 with no shared reader beside it, a path with quoting inside it is let through, said as a systemMessage" ok \
  || check "#5319 with no shared reader beside it, a path with quoting inside it is let through, said as a systemMessage" "rc=$rc $why"
out="$(payload Bash "echo hi >> \"$SP/log.txt\"" a1b2 | bash "$BARE/scratchpad-subagent-gate.sh" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && check "#5319 with no shared reader beside it, a root path read as typed is still refused" ok \
  || check "#5319 with no shared reader beside it, a root path read as typed is still refused" "rc=$rc out=$out"
out="$(payload Bash "$(writes_to "$SP/a1b2/plain.md")" a1b2 | bash "$BARE/scratchpad-subagent-gate.sh" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ -z "$out" ] && check "#5319 with no shared reader beside it, a command with no quoting says nothing" ok \
  || check "#5319 with no shared reader beside it, a command with no quoting says nothing" "rc=$rc out=$out"
rm -rf "$BARE"
READER="$(mktemp -d "${TMPDIR:-/tmp}/sp-gate-reader.XXXXXXXX")"
mkdir -p "$READER/lib"
cp "$G" "$READER/scratchpad-subagent-gate.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$READER/lib" hook-notice.sh shell-words.py >/dev/null 2>&1 && [ ! -e "$READER/lib/__pycache__" ] \
  || check "#5319 the reader's folder is installed with no bytecode in it" "lib/install-hook-libs.py failed, or lib holds: $(ls "$READER/lib" | tr '\n' ' ')"
out="$(payload Bash "echo hi > \$'$SP/d.md'" a1b2 | env -u PYTHONDONTWRITEBYTECODE bash "$READER/scratchpad-subagent-gate.sh" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$READER/lib/__pycache__" ] && check "#5319 the shared reader is loaded and leaves no bytecode beside it" ok \
  || check "#5319 the shared reader is loaded and leaves no bytecode beside it" "rc=$rc lib holds: $(ls "$READER/lib" | tr '\n' ' ')"
rm -rf "$READER"
out="$(payload Read "$SP/x" a1b2 | bash "$G" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ -z "$out" ] && check "another tool is none of its business" ok \
  || check "another tool is none of its business" "rc=$rc out=$out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
