#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's pipe has no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/fifo-gate.sh could not be read, so this suite's pipe would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
HOOK="$DIR/check-command-rules.sh"
JUDGE="$DIR/command_rules_gate.py"
WORKDIR="$(mktemp -d)"
case "${WORKDIR%/}" in
  ''|/|"${HOME%/}")
    echo "FAIL: $(basename "$0"): the throwaway folder came back as '$WORKDIR', so nothing was run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1 ;;
esac
trap 'rm -rf "$WORKDIR"' EXIT
WORKDIR="$(cd "${WORKDIR:?}" && pwd -P)" || exit 1

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:400}')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

REAL_PY="$(command -v python3 || true)"
[ -n "$REAL_PY" ] || { echo "test-hidden-session-gate: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

DISK="$WORKDIR/disk"; mkdir -p "$DISK"
printf '{"disableAllHooks": true}\n' > "$DISK/hooks-off.json"
printf '{"disableAllHooks": false}\n' > "$DISK/hooks-on.json"
printf 'not json\n' > "$DISK/hooks-unread.json"
HS_HOME="$WORKDIR/hs-home"; mkdir -p "$HS_HOME/.claude" "$HS_HOME/scratch" "$WORKDIR/hs-other"
ln -s "$HS_HOME" "$WORKDIR/hs-home-link"
ln -s "$HS_HOME/.claude" "$WORKDIR/hs-other/.claude"
export HOME="$HS_HOME"
unset CLAUDE_DETACHED_RUN

echo "the judge's own answer for each command: hidden-session, or a pass"
cat > "$WORKDIR/cases" <<'CASES'
hidden-session|claude
hidden-session|claude -p hi
hidden-session|claude "fix the bug"
hidden-session|claude -c
hidden-session|claude --resume abc -p hi
hidden-session|claude respawn --all
hidden-session|cd /x && claude -p hi
hidden-session|env FOO=1 claude -p hi
hidden-session|FOO=1 claude -p hi
hidden-session|bash -c 'claude -p hi'
hidden-session|bash -c 'cd /x && claude -p "$1"' _ hi
hidden-session|nohup claude -p hi &
hidden-session|script -q /dev/null claude -p hi
hidden-session|timeout 30 claude -p hi
hidden-session|command claude -p hi
hidden-session|/opt/homebrew/bin/claude -p hi
hidden-session|~/.claude/local/claude -p hi
hidden-session|X=$(claude -p hi)
hidden-session|echo hi | claude -p
hidden-session|for n in 1 2; do claude -p hi; done
hidden-session|bash <<'EOF'\nclaude -p hi\nEOF
hidden-session|claude -p "Reply with the single word OK." --model sonnet --output-format json < /dev/null | python3 -c "import sys"
hidden-session|tmux new-session -d -s t 'claude --plugin-dir x'
hidden-session|tmux new-session -d -s t claude --plugin-dir x
hidden-session|tmux new -d claude
hidden-session|tmux -L sock new-session -d -s t -x 200 -y 50 'cd /x && claude'
hidden-session|tmux new-window -t t 'claude -p hi'
hidden-session|tmux split-window -h 'claude'
hidden-session|tmux respawn-pane -k -t t 'claude'
hidden-session|tmux new-session -d -s t \; new-window 'claude'
hidden-session|HOME=/tmp/h tmux new-session -d -s t 'claude'
hidden-session|CLAUDE_DETACHED_RUN=1 tmux new-session -d -s t 'claude'
hidden-session|HOME=$HOME claude -p hi
hidden-session|HOME="$HOME" claude -p hi
hidden-session|HOME=${HOME} claude -p hi
hidden-session|HOME=$HOME/ claude -p hi
hidden-session|HOME=$HOME/. claude -p hi
hidden-session|HOME=$HOME/scratch/.. claude -p hi
hidden-session|HOME=~ claude -p hi
hidden-session|HOME=~/ claude -p hi
hidden-session|HOME= claude -p hi
hidden-session|env HOME="$HOME" claude -p hi
hidden-session|export HOME="$HOME"; claude -p hi
hidden-session|claude --setting-sources user -p hi
hidden-session|claude --setting-sources user,local -p hi
hidden-session|claude --setting-sources=user,project,local -p hi
hidden-session|claude --setting-sources "project, user" -p hi
hidden-session|claude --setting-sources "$SOURCES" -p hi
hidden-session|claude -p hi --setting-sources
hidden-session|claude --setting-sources -p hi
hidden-session|claude -p hi --setting-sources local --setting-sources user
hidden-session|claude -p hi --setting-sources user --setting-sources local
hidden-session|claude --settings '{"disableAllHooks":false}' -p hi
hidden-session|claude --settings '{"disableAllHooks":"true"}' -p hi
hidden-session|claude --settings '{"hooks":{}}' -p hi
hidden-session|claude --settings '{"disableAllHooks":true' -p hi
hidden-session|claude --settings hooks-on.json -p hi
hidden-session|claude --settings hooks-unread.json -p hi
hidden-session|claude --settings no-such-file.json -p hi
hidden-session|claude --settings "$SETTINGS" -p hi
hidden-session|claude --settings '{"disableAllHooks":true}' --settings hooks-on.json -p hi
hidden-session|claude --settings hooks-on.json --settings hooks-off.json -p hi
hidden-session|CLAUDE_DETACHED_RUN= claude -p hi
hidden-session|CLAUDE_DETACHED_RUN="" claude -p hi
hidden-session|CLAUDE_DETACHED_RUN=$MARK claude -p hi
hidden-session|export FOO=1; claude -p hi
hidden-session|bash -c 'export CLAUDE_DETACHED_RUN=1'; claude -p hi
hidden-session|export CLAUDE_DETACHED_RUN=1; unset CLAUDE_DETACHED_RUN; claude -p hi
hidden-session|(export CLAUDE_DETACHED_RUN=1; claude -p a); claude -p b
hidden-session|(export CLAUDE_DETACHED_RUN=1); claude -p b
hidden-session|(export HOME=/tmp/h); claude -p b
hidden-session|(export HOME=/tmp/h; claude -p a)\nclaude -p b
hidden-session|X=$(export CLAUDE_DETACHED_RUN=1; echo hi); claude -p b
hidden-session|echo "$(export HOME=/tmp/h)"; claude -p b
hidden-session|`export CLAUDE_DETACHED_RUN=1`; claude -p b
hidden-session|cat <(export CLAUDE_DETACHED_RUN=1); claude -p b
hidden-session|true && (export CLAUDE_DETACHED_RUN=1) && claude -p b
hidden-session|bash -c '(export CLAUDE_DETACHED_RUN=1); claude -p hi'
hidden-session|export CLAUDE_DETACHED_RUN=1 | cat; claude -p b
hidden-session|true | export CLAUDE_DETACHED_RUN=1; claude -p b
hidden-session|export CLAUDE_DETACHED_RUN=1 & claude -p b
hidden-session|export CLAUDE_DETACHED_RUN=1; (unset CLAUDE_DETACHED_RUN; claude -p a)
hidden-session|export HOME=/tmp/h; (export HOME=~; claude -p a)
hidden-session|bash <<'EOF'\n(export CLAUDE_DETACHED_RUN=1)\nclaude -p hi\nEOF
hidden-session|bash <<'EOF'\nexport CLAUDE_DETACHED_RUN=1\nclaude -p hi\nEOF
hidden-session|tmux new-session -d -s t '(export CLAUDE_DETACHED_RUN=1); claude'
hidden-session|(HOME=/tmp/h); claude -p hi
hidden-session|export HOME=/tmp/h; HOME=~; claude
hidden-session|export HOME=/tmp/h\nHOME=$HOME\nclaude -p hi
hidden-session|export CLAUDE_DETACHED_RUN=1; CLAUDE_DETACHED_RUN=; claude -p hi
hidden-session|export CLAUDE_DETACHED_RUN=1; true | CLAUDE_DETACHED_RUN=; claude -p hi
hidden-session|CLAUDE_DETACHED_RUN=1; claude -p hi
hidden-session|CLAUDE_DETACHED_RUN=1\nclaude -p hi
hidden-session|FOO=1 HOME=$HOME; claude -p hi
hidden-session|claude --settings /dev/stdin -p hi
hidden-session|claude --debug -p hi
hidden-session|claude --bg "do the work"
hidden-session|git status; claude -p hi; ls
pass|HOME=/tmp/h claude -p hi
pass|HOME="$T/home" claude -p hi
pass|HOME="$(mktemp -d)" claude -p hi
pass|HOME=$HOME/scratch claude -p hi
pass|env HOME=/tmp/h claude -p hi
pass|export HOME=/tmp/h; claude -p hi
pass|HOME=/tmp/h bash -c 'claude -p hi'
pass|cd /x && HOME=/tmp/h /opt/homebrew/bin/claude -p hi
pass|HOME=/tmp/h script -q /dev/null claude -p hi
pass|claude --setting-sources local -p hi
pass|claude --setting-sources project,local -p hi
pass|claude --setting-sources "" -p hi
pass|claude --setting-sources=local -p hi
pass|cd /x && claude --setting-sources local -p hi
pass|bash -c 'claude --setting-sources local -p hi'
pass|env CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 claude -p --model sonnet --tools "" --strict-mcp-config --setting-sources "" --system-prompt "Output only"
pass|claude --bare -p hi
pass|claude --safe-mode
pass|claude -p hi --safe-mode --setting-sources ''
pass|bash -c 'cd /x && claude --bare -p hi'
pass|claude --settings '{"disableAllHooks":true}' -p hi
pass|claude --settings='{"disableAllHooks": true, "model": "sonnet"}' -p hi
pass|claude --settings hooks-off.json -p hi
pass|claude --settings hooks-off.json --settings '{"disableAllHooks":true}' -p hi
pass|CLAUDE_DETACHED_RUN=1 claude -p hi
pass|CLAUDE_DETACHED_RUN=yes claude
pass|env CLAUDE_DETACHED_RUN=1 claude -p hi
pass|export CLAUDE_DETACHED_RUN=1 && claude -p hi
pass|(export CLAUDE_DETACHED_RUN=1; claude -p a)
pass|(export HOME=/tmp/h; claude -p a)
pass|echo "$(export CLAUDE_DETACHED_RUN=1; claude -p a)"
pass|export CLAUDE_DETACHED_RUN=1; (claude -p a); claude -p b
pass|export CLAUDE_DETACHED_RUN=1; (unset CLAUDE_DETACHED_RUN); claude -p b
pass|export HOME=/tmp/h; (export HOME=~; true); claude -p b
pass|export CLAUDE_DETACHED_RUN=1; claude -p "$(cat p.txt)" | tee out.txt
pass|export CLAUDE_DETACHED_RUN=1\nclaude -p hi
pass|export CLAUDE_DETACHED_RUN=1; true | cat; claude -p hi &
pass|bash -c 'export CLAUDE_DETACHED_RUN=1; claude -p hi'
pass|bash -c '(export CLAUDE_DETACHED_RUN=1; claude -p hi)'
pass|export CLAUDE_DETACHED_RUN=1; bash -c '(claude -p hi)'
pass|(export CLAUDE_DETACHED_RUN=1; bash -c 'claude -p hi')
pass|bash <<'EOF'\nCLAUDE_DETACHED_RUN=1 claude -p hi\nEOF
pass|tmux new-session -d -s t 'export CLAUDE_DETACHED_RUN=1; claude'
pass|export CLAUDE_DETACHED_RUN=1 && claude -p {a,b}
pass|export CLAUDE_DETACHED_RUN=1; for f in a b; do claude -p $f; done
pass|HOME=/tmp/h; claude -p hi
pass|HOME=/tmp/h\nclaude -p hi
pass|FOO=1 HOME=/tmp/h; claude -p hi
pass|(HOME=/tmp/h; claude -p hi)
pass|export HOME=~; HOME=/tmp/h; claude -p hi
pass|export CLAUDE_DETACHED_RUN=; CLAUDE_DETACHED_RUN=1; claude -p hi
pass|export CLAUDE_DETACHED_RUN=1; CLAUDE_DETACHED_RUN=2; claude -p hi
pass|CLAUDE_DETACHED_RUN=1 nohup claude -p hi &
pass|CLAUDE_DETACHED_RUN=1 script -q /dev/null claude -p hi
pass|CLAUDE_DETACHED_RUN=1 bash -c 'cd /x && claude -p hi'
pass|cd /x && CLAUDE_DETACHED_RUN=1 claude -p hi
pass|CLAUDE_DETACHED_RUN=1 claude -p "Reply with the single word OK." --model sonnet --output-format json < /dev/null
pass|tmux new-session -d -s t 'CLAUDE_DETACHED_RUN=1 claude --plugin-dir x'
pass|tmux new-session -d -s t -e CLAUDE_DETACHED_RUN=1 claude
pass|tmux new-session -d -s t -e HOME=/tmp/h 'claude'
pass|tmux new-session -d -s t 'claude --setting-sources local --plugin-dir x'
pass|tmux new-session -d -s t 'cd /x && HOME=/tmp/h claude'
pass|tmux new-session -d -s t
pass|tmux new-session -d -s claude
pass|tmux new-session -d -n claude -s t
pass|tmux attach -t claude
pass|tmux kill-session -t claude
pass|tmux send-keys -t t 'claude is the word I typed' Enter
pass|tmux new-session -d -s t 'claude --version'
pass|claude --version
pass|claude -v
pass|claude --help
pass|claude -h
pass|claude mcp list
pass|claude mcp add x -- npx y
pass|claude plugin install x
pass|claude plugins list
pass|claude update
pass|claude doctor
pass|claude agents
pass|claude auth status
pass|command -v claude
pass|command -V claude
pass|if command -v claude >/dev/null; then echo yes; fi
pass|readlink -f "$(command -v claude)"
pass|which claude
pass|type claude
pass|echo claude -p hi
pass|grep -rn 'claude -p' .
pass|git commit -m 'claude -p is refused'
pass|cat > run.sh <<'EOF'\nclaude -p hi\nEOF
pass|ls ~/.claude
pass|cat claude.md
pass|pgrep -fl claude
pass|ps aux | grep claude
pass|brew upgrade claude
pass|npm i -g @anthropic-ai/claude-code
pass|python3 -c 'print("claude -p hi")'
CASES
n_cases="$(grep -c . "$WORKDIR/cases")"
"$REAL_PY" - "$JUDGE" "$DISK" "$WORKDIR/cases" > "$WORKDIR/table.out" 2>"$WORKDIR/table.err" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
judge_path, disk, cases = sys.argv[1:4]
try:
    spec = importlib.util.spec_from_file_location("command_rules_gate", judge_path)
    gate = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(gate)
    verdict = gate.verdict
except BaseException as exc:
    why = "the judge could not be loaded: %r" % (exc,)
    verdict = lambda command, cwd: ("missing", "", why)
for line in open(cases, encoding="utf-8"):
    line = line.rstrip("\n")
    if not line:
        continue
    want, command = line.split("|", 1)
    command = command.replace("\\n", "\n")
    try:
        kind, rule, said = verdict(command, disk)
    except BaseException as exc:
        kind, rule, said = "raised", "", repr(exc)
    got = rule if kind == "refuse" else kind
    shown = command.replace("\n", "<line break>")
    if got == want and (kind == "pass" or said):
        print("ok\t%s" % shown)
    else:
        print("FAIL\t[%s] should be %s and is %s %s" % (shown, want, got, said[:160].replace("\n", " ")))
PY
[ -s "$WORKDIR/table.err" ] && bad "#6159 the table of commands could not be asked of the judge: $(head -c 600 "$WORKDIR/table.err")"
asked=0
while IFS=$'\t' read -r verdict_word what; do
  [ -n "$verdict_word" ] || continue
  asked=$((asked + 1))
  if [ "$verdict_word" = ok ]; then ok; else bad "#6159 the judge: $what"; fi
done < "$WORKDIR/table.out"
check_eq "#6159 every command of the table was asked of the judge" "$n_cases" "$asked"
[ "$n_cases" -ge 140 ] && ok || bad "#6159 the table holds $n_cases commands, fewer than the 140 it was written with"

echo "the hook as Claude Code runs it"
write_payload(){
  local text="$1"
  text="${text//\\/\\\\}"; text="${text//\"/\\\"}"; text="${text//$'\n'/\\n}"; text="${text//$'\t'/\\t}"
  printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "%s", "cwd": "%s", "tool_input": {"command": "%s"}}' \
    "${2:-Bash}" "${3:-$DISK}" "$text" > "$WORKDIR/p.json"
}
judge(){
  write_payload "$1"
  out="$(bash "${2:-$HOOK}" < "$WORKDIR/p.json" 2>&1)"; rc=$?
}
hs_refused(){
  judge "$2"
  check_eq "#6159 refused: $1" "2" "$rc"
  check "#6159 and the refusal says what to write: $1" "$3" "$out"
  check "#6159 and it opens with BLOCKED: $1" "BLOCKED:" "$out"
  check_eq "#6159 and the rule that refuses it is hidden-session: $1" "hidden-session" "$("$REAL_PY" "$JUDGE" --name < "$WORKDIR/p.json" 2>/dev/null)"
}
hs_allowed(){
  judge "$2"
  check_eq "#6159 allowed: $1" "0|" "$rc|$out"
}

hs_refused "a bare start of a session" "claude -p hi" "CLAUDE_DETACHED_RUN=1"
hs_refused "a start after cd, by its full path" "cd /x && /opt/homebrew/bin/claude -p hi" "--setting-sources"
hs_refused "a start inside bash -c" "bash -c 'claude -p hi'" "HOME="
hs_refused "a start behind env" "env FOO=1 claude -p hi" "--bare"
hs_refused "a start behind a variable set on the line" "FOO=1 claude -p hi" "--safe-mode"
hs_refused "a start behind nohup" "nohup claude -p hi &" "disableAllHooks"
hs_refused "a start behind script" "script -q /dev/null claude -p hi" "CLAUDE_DETACHED_RUN=1"
hs_refused "a start under tmux" "tmux new-session -d -s t 'claude --plugin-dir x'" "the command tmux runs"
hs_refused "a start under tmux with the mark on tmux's own line" "CLAUDE_DETACHED_RUN=1 tmux new-session -d -s t 'claude'" "the command tmux runs"
hs_refused "a start whose HOME is the real home, written out" "HOME=$HS_HOME claude -p hi" "is the real home"
hs_refused "a start whose HOME is a link to the real home" "HOME=$WORKDIR/hs-home-link claude -p hi" "is the real home"
hs_refused "a start whose HOME holds a link to the real settings folder" "HOME=$WORKDIR/hs-other claude -p hi" "is the real home"
hs_refused "a start whose HOME is \$HOME" 'HOME=$HOME claude -p hi' "is the real home"
hs_refused "a start whose setting sources keep user" "claude --setting-sources user,local -p hi" "does not leave the user settings out"
hs_refused "a start whose settings leave hooks on" "claude --settings '{\"disableAllHooks\":false}' -p hi" "does not turn every hook off"
hs_refused "a start whose mark is empty" "CLAUDE_DETACHED_RUN= claude -p hi" "is empty"
hs_refused "a start, the issue named" "claude -p hi" "claude-config#6159"
hs_refused "a start, the notes it would settle named" "claude -p hi" "other sessions"
hs_allowed "a start with a home of its own" "HOME=$WORKDIR/hs-scratch claude -p hi"
hs_allowed "a start with a home of its own under the real one" "HOME=$HS_HOME/scratch claude -p hi"
hs_allowed "a start with no user settings" "claude --setting-sources local -p hi"
hs_allowed "a start with hooks off by --bare" "claude --bare -p hi"
hs_allowed "a start with hooks off by --safe-mode" "claude --safe-mode"
hs_allowed "a start with hooks off by its settings" "claude --settings '{\"disableAllHooks\":true}' -p hi"
hs_allowed "a start with hooks off by a settings file" "claude --settings hooks-off.json -p hi"
hs_allowed "a start that says it is a test" "CLAUDE_DETACHED_RUN=1 claude -p hi"
hs_allowed "a start that says it is a test, inside bash -c" "bash -c 'CLAUDE_DETACHED_RUN=1 claude -p hi'"
hs_allowed "a start that says it is a test, after cd" "cd /x && CLAUDE_DETACHED_RUN=1 claude -p hi"
hs_allowed "a start under tmux that says it is a test" "tmux new-session -d -s t 'CLAUDE_DETACHED_RUN=1 claude --plugin-dir x'"
hs_allowed "claude --version" "claude --version"
hs_allowed "a claude subcommand that starts no session" "claude plugin install x"
hs_allowed "command -v claude" "command -v claude"
hs_allowed "a mention of a start in an echo" "echo claude -p hi"
hs_allowed "a mention of a start in a grep" "grep -rn 'claude -p' ."
hs_allowed "a mention of a start in a commit message" "git commit -m 'claude -p is refused'"

write_payload "claude -p hi"
out="$(CLAUDE_DETACHED_RUN=1 bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 a start typed in a session that is itself marked passes, since it hands the mark on" "0|" "$rc|$out"
out="$(CLAUDE_DETACHED_RUN= bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 control: an empty mark in the session is no mark" "2" "$rc"
write_payload "tmux new-session -d -s t 'claude'"
out="$(CLAUDE_DETACHED_RUN=1 bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 a start under tmux is refused in a marked session too, since tmux hands on its server's settings" "2" "$rc"
write_payload "unset CLAUDE_DETACHED_RUN; claude -p hi"
out="$(CLAUDE_DETACHED_RUN=1 bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 a start after the mark is unset is refused in a marked session" "2" "$rc"
write_payload "CLAUDE_DETACHED_RUN=; claude -p hi"
out="$(CLAUDE_DETACHED_RUN=1 bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 a start after the mark is emptied on a line of its own is refused in a marked session, which exported it" "2" "$rc"
write_payload "CLAUDE_DETACHED_RUN=2; claude -p hi"
out="$(CLAUDE_DETACHED_RUN=1 bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 control: the mark set again on a line of its own still marks the start in a marked session" "0|" "$rc|$out"
write_payload "(unset CLAUDE_DETACHED_RUN); claude -p hi"
out="$(CLAUDE_DETACHED_RUN=1 bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 the mark unset inside a subshell is still on the start after it in a marked session" "0|" "$rc|$out"
write_payload "CLAUDE_DETACHED_RUN=1; claude -p hi"
out="$(CLAUDE_DETACHED_RUN= bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 the mark set on a line of its own reaches the start in a session that exported it empty" "0|" "$rc|$out"
hs_refused "the second start, after a subshell that marked only the first" "(export CLAUDE_DETACHED_RUN=1; claude -p a); claude -p b" "claude -p b"
hs_refused "the start inside a subshell that unset the mark" "export CLAUDE_DETACHED_RUN=1; (unset CLAUDE_DETACHED_RUN; claude -p a); claude -p b" "claude -p a"
if fifo_gate_make "$DISK/hooks-pipe.json"; then
  judge "claude --settings hooks-pipe.json -p hi"
  piped=gone; [ -p "$DISK/hooks-pipe.json" ] && piped=there
  check_eq "#6159 a settings file that is a pipe is not waited on, and the start is refused while the pipe still stands" "2|there" "$rc|$piped"
else
  bad "#6159 a pipe could not be made, so a settings file that is a pipe was not tried"
fi
write_payload "claude -p hi" Read
out="$(bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#6159 control: the same words in another tool's call pass" "0|" "$rc|$out"

SHIM="$WORKDIR/shim"; mkdir -p "$SHIM"
printf '%s\n' '#!/bin/bash' "echo x >> \"$WORKDIR/py-started\"" "exec \"$REAL_PY\" \"\$@\"" > "$SHIM/python3"
chmod +x "$SHIM/python3"
started(){
  write_payload "$1"
  rm -f "$WORKDIR/py-started"
  PATH="$SHIM:$PATH" bash "$HOOK" < "$WORKDIR/p.json" >/dev/null 2>&1
  [ -e "$WORKDIR/py-started" ] && echo py || echo --
}
check_eq "#6159 a command that runs claude is read" "py" "$(started "claude --version")"
check_eq "#6159 claude by its full path is read" "py" "$(started "/opt/homebrew/bin/claude -p hi")"
check_eq "#6159 claude on a second line is read" "py" "$(started $'echo start\nclaude -p hi')"
check_eq "#6159 a path under ~/.claude, claude-config and claude-sync start no python3" "--" "$(started "ls ~/.claude/hooks && cat /x/claude-config/README.md && claude-sync pull")"

echo "a start the hook cannot read word by word"
unread_refused(){
  judge "$2" "$3"
  check_eq "#6159 $1: refused" "2" "$rc"
  check "#6159 $1: says it could not be read word by word" "could not be read word by word" "$out"
  check "#6159 $1: says why" "$4" "$out"
  check "#6159 $1: still says what to write" "CLAUDE_DETACHED_RUN=1" "$out"
}
unread_allowed(){
  judge "$2" "$3"
  check_eq "#6159 $1: passes in silence" "0|" "$rc|$out"
}
judge 'git commit -m "a `b # c` d" && claude -p hi'
check_eq "#6159 a start after a line the reader cannot vouch for is refused" "2" "$rc"
check "#6159 and the refusal still says what to write" "CLAUDE_DETACHED_RUN=1" "$out"
unread_allowed "control: a line the reader cannot vouch for, a start that says it is a test" 'git commit -m "a `b # c` d" && CLAUDE_DETACHED_RUN=1 claude -p hi' "$HOOK"
unread_allowed "control: a line the reader cannot vouch for, claude --version" 'git commit -m "a `b # c` d" && claude --version' "$HOOK"

LONE="$WORKDIR/lone"; mkdir -p "$LONE"
cp "$HOOK" "$JUDGE" "$LONE/" 2>/dev/null || bad "#6159 $HOOK or $JUDGE does not exist, so there is no hook to copy"
. "$DIR/lib/hooks-without.sh"
hooks_without "$WORKDIR/no-reader" shell-words.py gone || rm -rf "$WORKDIR/no-reader"
for hs_hook in "$LONE/check-command-rules.sh" "$WORKDIR/no-reader/check-command-rules.sh"; do
  hs_how="no library at all"; [ "$hs_hook" = "$LONE/check-command-rules.sh" ] || hs_how="the reader gone"
  unread_refused "$hs_how, a start of a session" "cd /x && claude -p hi" "$hs_hook" "shell-words.py"
  unread_refused "$hs_how, a start by its full path behind nohup" "nohup /opt/homebrew/bin/claude -p hi" "$hs_hook" "shell-words.py"
  unread_refused "$hs_how, a bare start" "claude" "$hs_hook" "shell-words.py"
  unread_refused "$hs_how, a start with its prompt in quotes" 'claude "fix the bug"' "$hs_hook" "shell-words.py"
  unread_allowed "control: $hs_how, a start that says it is a test" "CLAUDE_DETACHED_RUN=1 claude -p hi" "$hs_hook"
  unread_allowed "control: $hs_how, a start with no user settings" "claude --setting-sources local -p hi" "$hs_hook"
  unread_allowed "control: $hs_how, claude --version" "claude --version" "$hs_hook"
  unread_allowed "control: $hs_how, a claude subcommand" "claude plugin install x" "$hs_hook"
  unread_allowed "control: $hs_how, command -v claude" "if command -v claude >/dev/null; then echo yes; fi" "$hs_hook"
  unread_allowed "control: $hs_how, a path under ~/.claude" "ls ~/.claude/hooks" "$hs_hook"
  unread_refused "$hs_how, a start whose mark is empty" "CLAUDE_DETACHED_RUN= claude -p hi" "$hs_hook" "shell-words.py"
done

NOPY="$WORKDIR/nopy"; mkdir -p "$NOPY"
for t in bash cat tr sed grep; do
  p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NOPY/$t"
done
nopy(){ write_payload "$1"; out="$(PATH="$NOPY" "$NOPY/bash" "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?; }
nopy "claude -p hi"
check_eq "#6159 with no python3, a start of a session is refused" "2" "$rc"
check "#6159 with no python3, the refusal says python3 is missing" "python3 is not on PATH" "$out"
check "#6159 with no python3, the refusal still says what to write" "CLAUDE_DETACHED_RUN=1" "$out"
nopy "CLAUDE_DETACHED_RUN=1 claude -p hi"
check_eq "#6159 control: with no python3, a start that says it is a test passes in silence" "0|" "$rc|$out"

echo "the rule is one of the judge's table"
rules="$("$REAL_PY" "$JUDGE" --rules 2>/dev/null | tr '\n' ' ')"
check "#6159 the judge lists hidden-session among its rules" " hidden-session " " $rules"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
