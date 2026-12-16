#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans settings.hooks.json
# Tests for temp-worktree-gate.sh, which refuses a git worktree placed under a temp folder a restart
# empties (/tmp, /private/tmp, /var/folders, $TMPDIR), and EnterWorktree pointed at one, naming the
# repository's .claude/worktrees/<name> instead (claude-config#2528).
#
# On 2026-11-09 a restart emptied /private/tmp and took an agent's worktree with an uncommitted fix.
# #2490 told agents in prose to put worktrees in .claude/worktrees/, and a rule only in a prompt is a
# hope (L27), so this gate makes it hold.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$DIR/temp-worktree-gate.sh"
LIB="$DIR/lib/temp-worktree.py"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

missing=""
for f in "$GATE" "$LIB"; do
  [ -f "$f" ] || missing="$missing $(basename "$f")"
done
if [ -n "$missing" ]; then
  echo "FAIL: test-temp-worktree-gate: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" 1
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/temp-worktree.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The session's folder: a repository path that is not under any temp folder. Nothing is made there;
# the gate only reads the path.
REPO="/opt/work/apps/proj"

# A stand in for git, so the repository the gate finds is the one each case names. With STUB_COMMON
# set, `git rev-parse ... --git-common-dir` prints it; unset, it fails as git does outside a
# repository, and the gate falls back to the folder the command runs in.
mkdir -p "$WORK/bin"
REALGIT="$(command -v git)"
cat > "$WORK/bin/git" <<EOF
#!/bin/bash
case "\$*" in
  *rev-parse*git-common-dir*)
    if [ -n "\${STUB_COMMON:-}" ]; then printf '%s\n' "\$STUB_COMMON"; exit 0; fi
    echo "fatal: not a git repository" >&2; exit 128 ;;
esac
exec "$REALGIT" "\$@"
EOF
chmod +x "$WORK/bin/git"

payload() { # payload <tool> <input json> [agent_id] [cwd]
  python3 -c '
import json, sys
d = {"session_id": "s-2528", "transcript_path": "/tmp/s-2528.jsonl", "cwd": sys.argv[4],
     "hook_event_name": "PreToolUse", "tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2]),
     "tool_use_id": "toolu_01"}
if sys.argv[3]:
    d["agent_id"] = sys.argv[3]
    d["agent_type"] = "general-purpose"
print(json.dumps(d))
' "$1" "$2" "${3:-}" "${4:-$REPO}"
}
bash_payload() { # bash_payload <command> [agent_id] [cwd]
  payload Bash "$(python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1]}))' "$1")" "${2:-}" "${3:-}"
}
RC=0; OUT=""; ERR=""
run_hook() { # run_hook <payload>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | PATH="$WORK/bin:$PATH" bash "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
refused() { # refused <label> <command> <suggested path> [cwd]
  run_hook "$(bash_payload "$2" "" "${4:-}")"
  case "$RC:$ERR" in
    "2:REFUSED (temp-worktree-gate.sh):"*"$3"*) check "$1" ok ;;
    *) check "$1" "exit $RC, stderr: ${ERR:0:400}" ;;
  esac
}
unread_refused() { # unread_refused <label> <command>
  run_hook "$(bash_payload "$2")"
  case "$RC:$ERR" in
    "2:REFUSED (temp-worktree-gate.sh):"*) check "$1" ok ;;
    *) check "$1" "exit $RC, stderr: ${ERR:0:400}" ;;
  esac
}
allowed() { # allowed <label> <command> [cwd]
  run_hook "$(bash_payload "$2" "" "${3:-}")"
  if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then check "$1" ok; else check "$1" "exit $RC, stderr: ${ERR:0:400}"; fi
}
says() { case "$ERR$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2': ${ERR:0:400}" ;; esac; }

SUGGEST="$REPO/.claude/worktrees/wt-2528"

# ---------------------------------------------------------------------------------------------
echo "a git worktree added under a temp folder is refused, naming .claude/worktrees/<name>"
refused "under /tmp" 'git worktree add /tmp/wt-2528 -b fix/2528 origin/main' "$SUGGEST"
says "the refusal names the restart" "restart"
says "the refusal names the issue" "#2528"
says "the refusal names its one command override" "ALLOW_TEMP_WORKTREE=1"
refused "under /private/tmp, a scratchpad" 'git worktree add /private/tmp/claude-501/proj/sess/scratchpad/wt-2528 -b fix/2528' "$SUGGEST"
refused "under /var/folders" 'git worktree add /var/folders/ab/cd1234/T/wt-2528' "$SUGGEST"
refused "under /private/var/folders" 'git worktree add /private/var/folders/ab/cd1234/T/wt-2528' "$SUGGEST"
refused "under \$TMPDIR" 'git worktree add "$TMPDIR/wt-2528" -b fix/2528' "$SUGGEST"
refused "under \${TMPDIR}" 'git worktree add ${TMPDIR}/wt-2528' "$SUGGEST"
refused "under \${TMPDIR:-/tmp}" 'git worktree add "${TMPDIR:-/tmp}/wt-2528"' "$SUGGEST"
refused "under \$TMP" 'git worktree add $TMP/wt-2528' "$SUGGEST"
refused "with git -C and an absolute temp path" "git -C $REPO worktree add /tmp/wt-2528 -b fix/2528" "$SUGGEST"
refused "relative to git -C, climbing into /tmp" "git -C $REPO worktree add ../../../../tmp/wt-2528" "$SUGGEST"
refused "relative after a cd, climbing into /private/tmp" "cd $REPO && git worktree add ../../../../private/tmp/wt-2528" "$SUGGEST"
refused "relative to the session folder, climbing into /tmp" 'git worktree add ../../../../tmp/wt-2528' "$SUGGEST"
refused "behind rtk" 'rtk git worktree add /tmp/wt-2528' "$SUGGEST"
refused "behind env" 'env GIT_TRACE=0 git worktree add /tmp/wt-2528' "$SUGGEST"
# A pair of braces both shells expand makes the word worktree in a command that holds it nowhere
# (claude-config#5178): they run the first of these as git -cx.y=worktree worktree add
# /tmp/wt-2528, and the third as git worktree add /tmp/wt-2528 /x.
refused "#5178 worktree made by a pair of braces" 'git {-cx.y=wor,wor}ktree add /tmp/wt-2528' "$SUGGEST"
refused "#5178 control: the command that pair makes, typed plain" 'git -cx.y=worktree worktree add /tmp/wt-2528' "$SUGGEST"
refused "#5178 the temp folder made by a pair of braces" 'git worktree add /{tmp/wt-2528,x}' "$SUGGEST"
allowed "#5178 control: a pair that makes no worktree" 'ls src/{a,b}'
allowed "#5178 control: a pair beside a worktree outside any temp folder" 'git {-cx.y=wor,wor}ktree add .claude/worktrees/wt-2528'
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_GATE="$GATE"
for bp_how in gone cut; do
  hooks_without "$WORK/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORK/bp-$bp_how"
  GATE="$WORK/bp-$bp_how/temp-worktree-gate.sh"
  refused "#5178 worktree made by a pair of braces, with lib/brace-pair.sh $bp_how" 'git {-cx.y=wor,wor}ktree add /tmp/wt-2528' "$SUGGEST"
  allowed "#5178 control: a pair that makes no worktree, with lib/brace-pair.sh $bp_how" 'ls src/{a,b}'
done
GATE="$KEPT_GATE"
refused "inside bash -c" "bash -c 'git worktree add /tmp/wt-2528 -b fix/2528'" "$SUGGEST"
# zsh runs the command behind coproc, behind repeat and its count, and behind the head of a short
# loop or test, so none of those is the command's name (claude-config#4597). The count is not read.
for front in "coproc" "repeat 1" "repeat 0" "for x (1)" "if [[ -n x ]]"; do
  refused "#4597 behind $front" "$front git worktree add /tmp/wt-2528 -b fix/2528" "$SUGGEST"
done
refused "#4597 in braces behind repeat" 'repeat 2 { git worktree add /tmp/wt-2528 -b fix/2528 }' "$SUGGEST"
refused "#4597 in braces behind the head of a short for" 'for x (1) { git worktree add /tmp/wt-2528 -b fix/2528 }' "$SUGGEST"
allowed "#4597 control: the words echoed behind repeat add nothing" 'repeat 2 echo git worktree add /tmp/wt-2528'
allowed "#4597 control: the words echoed behind the head of a short for add nothing" 'for x (1) echo git worktree add /tmp/wt-2528'
# A heredoc a shell reads its commands from runs each line of its body (claude-config#4497).
HD_ADD='git worktree add /tmp/wt-2528 -b fix/2528'
refused "inside a quoted heredoc to bash" "bash <<'EOF'"$'\n'"$HD_ADD"$'\nEOF' "$SUGGEST"
refused "inside an unquoted heredoc to bash" 'bash <<EOF'$'\n'"$HD_ADD"$'\nEOF' "$SUGGEST"
refused "inside a quoted heredoc to sh" "sh <<'EOF'"$'\n'"$HD_ADD"$'\nEOF' "$SUGGEST"
refused "inside an unquoted heredoc to zsh" 'zsh <<EOF'$'\n'"$HD_ADD"$'\nEOF' "$SUGGEST"
refused "inside a quoted heredoc to cat piped to bash" "cat <<'EOF' | bash"$'\n'"$HD_ADD"$'\nEOF' "$SUGGEST"
refused "inside a heredoc to bash, after another line of its body" "bash <<'EOF'"$'\necho start\n'"$HD_ADD"$'\nEOF' "$SUGGEST"
refused "inside a tab stripped heredoc to bash -s" "bash -s <<-'EOF'"$'\n\t'"$HD_ADD"$'\n\tEOF' "$SUGGEST"
unread_refused "inside a heredoc to bash, a path holding a variable" 'bash <<EOF'$'\ngit worktree add $DEST/wt-2528\nEOF'
unread_refused "inside a heredoc to bash whose body holds a quote that never closes" "bash <<'EOF'"$'\necho "never closes\n'"$HD_ADD"$'\nEOF'
HD_DEEP="$HD_ADD"
for k in 0 1 2 3 4 5 6; do HD_DEEP="bash <<'E$k'"$'\n'"$HD_DEEP"$'\n'"E$k"; done
unread_refused "inside heredocs to bash nested deeper than the reader follows" "$HD_DEEP"
allowed "inside a heredoc to bash, placed in the repository's own folder" "bash <<'EOF'"$'\ngit worktree add .claude/worktrees/wt-2528 -b fix/2528\nEOF'
allowed "inside a heredoc to cat, which runs nothing" "cat <<'EOF'"$'\n'"$HD_ADD"$'\nEOF'
allowed "inside a heredoc to a script file bash runs, which is its input" "bash ./build.sh <<'EOF'"$'\n'"$HD_ADD"$'\nEOF'
refused "after a chain" 'git fetch origin && git worktree add /tmp/wt-2528 -b fix/2528 origin/main' "$SUGGEST"
refused "-b before the path" 'git worktree add -b fix/2528 /tmp/wt-2528 origin/main' "$SUGGEST"
refused "-fb clustered before the path" 'git worktree add -fb fix/2528 /tmp/wt-2528' "$SUGGEST"
refused "--lock --reason with a value before the path" 'git worktree add --lock --reason keep /tmp/wt-2528 main' "$SUGGEST"
refused "--reason=value before the path" 'git worktree add --reason=keep --lock /tmp/wt-2528' "$SUGGEST"
refused "after --" 'git worktree add -- /tmp/wt-2528' "$SUGGEST"
refused "a move into /tmp" 'git worktree move .claude/worktrees/wt-2528 /tmp/wt-2528' "$SUGGEST"
# The shell takes a redirection out before git gets its words, so one standing before the path is
# not the path: read as a word it made the path `>/dev/null`, and the worktree under /tmp went
# through (claude-config#3322).
refused "#3322: a redirection before the path" 'git worktree add >/dev/null /tmp/wt-2528 -b fix/2528' "$SUGGEST"
refused "#3322: a numbered redirection before the path" 'git worktree add 2>/dev/null /tmp/wt-2528' "$SUGGEST"
refused "#3322: a redirection with its target apart, before the path" 'git worktree add > /dev/null /tmp/wt-2528' "$SUGGEST"
refused "#3322: 2>&1 before the path" 'git worktree add 2>&1 /tmp/wt-2528' "$SUGGEST"
refused "#3322: &> before the path" 'git worktree add &>/dev/null /tmp/wt-2528 -b fix/2528' "$SUGGEST"
refused "#3322: a redirection between an option's value and the path" 'git worktree add -b fix/2528 >/dev/null /tmp/wt-2528 origin/main' "$SUGGEST"
refused "#3322: a redirection before the action" 'git worktree >/dev/null add /tmp/wt-2528' "$SUGGEST"
refused "#3322: a move with a redirection before the worktree it moves" 'git worktree move >/dev/null .claude/worktrees/wt-2528 /tmp/wt-2528' "$SUGGEST"
refused "#3322: a move with a redirection before where it goes" 'git worktree move .claude/worktrees/wt-2528 2>/dev/null /tmp/wt-2528' "$SUGGEST"
refused "#3322 control: a redirection after the path" 'git worktree add /tmp/wt-2528 >/dev/null 2>&1' "$SUGGEST"
# The repository is found by git where it can be: from a worktree, the main checkout's folder.
STUB_COMMON="/opt/work/apps/main/.git" refused "the suggestion is the main checkout's .claude/worktrees" \
  'git worktree add /tmp/wt-2528' "/opt/work/apps/main/.claude/worktrees/wt-2528"
# The main session is judged the same as an agent: a restart takes either one's worktree.
run_hook "$(bash_payload 'git worktree add /tmp/wt-2528' a1b2c3d4)"
if [ "$RC" -eq 2 ]; then check "an agent's temp worktree is refused" ok; else check "an agent's temp worktree is refused" "exit $RC: ${ERR:0:300}"; fi

# ---------------------------------------------------------------------------------------------
echo "a path the gate cannot know is refused, never guessed at"
unread_refused "a variable for the path" 'git worktree add "$WT" -b fix/2528'
says "saying to write the path literally" "literal"
unread_refused "a substitution for the path" 'git worktree add "$(mktemp -d)"'
unread_refused "a quote that never closes" 'git worktree add "/tmp/wt-2528'
unread_refused "a relative path after cd -" 'cd - && git worktree add wt-2528'
unread_refused "an eval naming worktree" 'eval "$CMD worktree add /tmp/x"'
allowed "an unclosed quote in a worktree list" 'git worktree list "x'
allowed "an eval naming only a worktree list" 'eval "$CMD worktree list"'

# ---------------------------------------------------------------------------------------------
echo "a worktree anywhere else, and every other worktree command, goes through"
allowed "under the repository's .claude/worktrees" 'git worktree add .claude/worktrees/fix-2528 -b fix/2528 origin/main'
allowed "the same, absolute" "git worktree add $REPO/.claude/worktrees/fix-2528 -b fix/2528"
allowed "with git -C" "git -C $REPO worktree add $REPO/.claude/worktrees/fix-2528 -b fix/2528"
allowed "under home by tilde" 'git worktree add ~/wt-2528'
allowed "under \$HOME" 'git worktree add "$HOME/wt-2528"'
allowed "under /var/tmp, which a restart keeps" 'git worktree add /var/tmp/wt-2528'
allowed "a folder whose name only starts like tmp" 'git worktree add /tmpfoo/wt-2528'
allowed "git worktree list" 'git worktree list'
allowed "git worktree remove of a temp worktree" 'git worktree remove /tmp/wt-2528'
allowed "git worktree prune" 'git worktree prune'
allowed "a move within the repository" 'git worktree move .claude/worktrees/a .claude/worktrees/b'
# A file the output goes to is not where the worktree goes, and a quoted `>` is a word git gets.
allowed "#3322: a redirection before a path in the repository" 'git worktree add >/dev/null .claude/worktrees/fix-2528 -b fix/2528'
allowed "#3322: output sent to a temp file, before a path in the repository" 'git worktree add >/var/folders/ab/cd1234/T/wt-2528.log .claude/worktrees/fix-2528'
allowed "#3322: output sent to a temp file, after a path in the repository" 'git worktree add .claude/worktrees/fix-2528 > /var/folders/ab/cd1234/T/wt-2528.log 2>&1'
allowed "#3322: a list sent to a temp file" 'git worktree list >/var/folders/ab/cd1234/T/wt-2528.txt'
allowed "#3322: a quoted > is the path git gets, in the repository" "git worktree add '>' /tmp/wt-2528"
allowed "an echo naming one" 'echo "git worktree add /tmp/wt-2528"'
allowed "a commit message naming one" 'git commit -m "refuse git worktree add /tmp/wt-2528"'
allowed "a command that is not git" 'ls -la /tmp'
allowed "the override, for one command" 'ALLOW_TEMP_WORKTREE=1 git worktree add /tmp/wt-2528'
# A repository that is itself in a temp folder loses nothing more by its worktree being there.
STUB_COMMON="/private/tmp/fixture/.git" allowed "a repository itself under a temp folder" 'git worktree add /tmp/wt-2528'
# git's answer holding a byte that is not UTF-8 is still read, so that repository is still found.
STUB_COMMON=$'/private/tmp/fix\xffture/.git' allowed "a repository under a temp folder whose path is not UTF-8" 'git worktree add /tmp/wt-2528'
allowed "a repository git cannot find, run in a temp folder" 'git worktree add ../wt-2528' /private/tmp/fixture/repo

# ---------------------------------------------------------------------------------------------
echo "EnterWorktree pointed at a temp folder is refused"
run_hook "$(payload EnterWorktree '{"path": "/private/tmp/claude-501/scratchpad/wt-2528"}')"
case "$RC:$ERR" in "2:REFUSED (temp-worktree-gate.sh):"*"$SUGGEST"*) check "EnterWorktree path under /private/tmp" ok ;; *) check "EnterWorktree path under /private/tmp" "exit $RC: ${ERR:0:300}" ;; esac
run_hook "$(payload EnterWorktree '{"path": "/tmp/wt-2528"}' a1b2c3d4)"
if [ "$RC" -eq 2 ]; then check "an agent's EnterWorktree path under /tmp" ok; else check "an agent's EnterWorktree path under /tmp" "exit $RC: ${ERR:0:300}"; fi
run_hook "$(payload EnterWorktree '{"name": "fix-2528"}')"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then check "EnterWorktree by name" ok; else check "EnterWorktree by name" "exit $RC: ${ERR:0:300}"; fi
run_hook "$(payload EnterWorktree "{\"path\": \"$REPO/.claude/worktrees/fix-2528\"}")"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then check "EnterWorktree path under .claude/worktrees" ok; else check "EnterWorktree path under .claude/worktrees" "exit $RC: ${ERR:0:300}"; fi
run_hook "$(payload EnterWorktree '{}')"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then check "EnterWorktree with neither" ok; else check "EnterWorktree with neither" "exit $RC: ${ERR:0:300}"; fi

# ---------------------------------------------------------------------------------------------
echo "an issue spool note's quoted words are data, and whatever runs beside or inside it is judged"
# The note hands each argument to a script that runs none of them, so a finding that quotes a
# worktree command places no worktree (claude-config#3952).
NOTE='bash ~/.claude/hooks/lib/issue-spool.sh note .'
SUGGEST_X="$REPO/.claude/worktrees/x"
allowed "#3952: a note whose finding quotes a worktree add" "$NOTE \"the gate refused git worktree add /tmp/x -b y\" \"a reviewer\""
allowed "#3952: the same finding in single quotes" "$NOTE 'the gate refused git worktree add /tmp/x -b y' 'a reviewer'"
allowed "#3952: a finding quoting a worktree move" "$NOTE \"the gate refused git worktree move a /tmp/x\" \"a reviewer\""
allowed "#3952: a finding of several lines" "$NOTE \"the gate refused this:
git worktree add /tmp/x -b y
twice\" \"a reviewer\""
allowed "#3952: a finding naming an issue by its number" "$NOTE \"git worktree add /tmp/x -b y was refused (claude-config#2528)\" \"a reviewer\""
allowed "#3952: a note after a cd" "cd $REPO && $NOTE \"the gate refused git worktree add /tmp/x -b y\" \"a reviewer\""
allowed "#3952: the helper run by its path" '~/.claude/hooks/lib/issue-spool.sh note . "the gate refused git worktree add /tmp/x -b y" "a reviewer"'
allowed "#3952: the helper's path written from the home folder" "bash $HOME/.claude/hooks/lib/issue-spool.sh note . \"the gate refused git worktree add /tmp/x -b y\" \"a reviewer\""
allowed "#3952: a note with its output cut short" "$NOTE \"the gate refused git worktree add /tmp/x -b y\" \"a reviewer\" 2>&1 | tail -1"
# Single quotes hand a substitution over as text; no shell runs it.
allowed "#3952: a substitution inside single quotes is text" "$NOTE 'it ran \$(git worktree add /tmp/x)' 'a reviewer'"
allowed "#3952: backticks inside single quotes are text" "$NOTE 'it ran \`git worktree add /tmp/x\`' 'a reviewer'"
# A worktree command that runs is judged as it always was: beside the note, and inside its double
# quotes, where the shell runs a substitution before the helper ever starts.
refused "#3952: a real worktree add after a note and ;" "$NOTE \"x\" \"y\"; git worktree add /tmp/x -b y" "$SUGGEST_X"
refused "#3952: a real worktree add after a note and &&" "$NOTE \"x\" \"y\" && git worktree add /tmp/x -b y" "$SUGGEST_X"
refused "#3952: a real worktree add before a note" "git worktree add /tmp/x -b y && $NOTE \"x\" \"y\"" "$SUGGEST_X"
refused "#3952: a real worktree add after a note that quotes one" "$NOTE \"the gate refused git worktree add /tmp/quoted\" \"y\"; git worktree add /tmp/x -b y" "$SUGGEST_X"
refused "#3952: a substitution inside double quotes runs" "$NOTE \"it ran \$(git worktree add /tmp/x)\" \"a reviewer\"" "$SUGGEST_X"
refused "#3952: backticks inside double quotes run" "$NOTE \"it ran \`git worktree add /tmp/x\`\" \"a reviewer\"" "$SUGGEST_X"
refused "#3952: a substitution in the reporter's double quotes runs" "$NOTE 'a finding' \"\$(git worktree add /tmp/x)\"" "$SUGGEST_X"
# Only the declared call, in the shape the shared reader reads in full, has its quoted words set
# aside; every other unread script file naming a worktree add is refused as before.
unread_refused "#3952: a variable inside the note's double quotes" "$NOTE \"the gate refused git worktree add \$WT\" \"a reviewer\""
unread_refused "#3952: the worktree words outside quotes" "$NOTE the gate refused git worktree add /tmp/x"
unread_refused "#3952: a script of the same name elsewhere" 'bash /opt/elsewhere/issue-spool.sh note . "git worktree add /tmp/x -b y" "a reviewer"'
unread_refused "#3952: another subcommand of the helper" 'bash ~/.claude/hooks/lib/issue-spool.sh clear "git worktree add /tmp/x -b y"'
unread_refused "#3952: another script file handed the same words" 'bash ./notes.sh note . "git worktree add /tmp/x -b y" "a reviewer"'
unread_refused "#3952: a note inside a string handed to a shell" "bash -c '$NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\"'"
unread_refused "#3952: a note with a variable set in front" "WHO=me $NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\""
unread_refused "#3952: a note with its output sent to a file" "$NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\" >/dev/null"
# The call is the whole pipeline it stands in: what the helper prints may go to grep, head, tail or
# cut, which only read it, and never to a program that could run it.
allowed "#3952: a note with its output searched" "$NOTE \"the gate refused git worktree add /tmp/x -b y\" \"a reviewer\" 2>&1 | grep -c 'worktree add'"
unread_refused "#3952: a note piped into bash" "$NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\" | bash"
unread_refused "#3952: a note piped into sh" "$NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\" | sh"
unread_refused "#3952: the same note twice, once piped into a shell" "$NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\" | tail -1; $NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\" | bash"
unread_refused "#3952: a note inside a subshell" "( $NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\" )"
unread_refused "#3952: a note on a line that sets BASH_ENV" "export BASH_ENV=./env.sh; $NOTE \"git worktree add /tmp/x -b y\" \"a reviewer\""
# The reading of the helper that makes its arguments data is recorded where the wrapped commands
# guard declares it. Dropped there, the call must stop being set aside here too.
DECLARED_HERE="$(python3 -c '
import re, sys
m = re.search(r"^DATA_CALLS = \(([^)]*)\)", open(sys.argv[1], encoding="utf-8", errors="replace").read(), re.M)
print("\n".join(re.findall(r"\"([^\"]+)\"", m.group(1))) if m else "")
' "$LIB" 2>/dev/null)"
if [ "$DECLARED_HERE" = "~/.claude/hooks/lib/issue-spool.sh note" ]; then
  check "#3952: the reader sets aside the issue spool note and no other call" ok
else
  check "#3952: the reader sets aside the issue spool note and no other call" "it declares: ${DECLARED_HERE:-nothing}"
fi
if grep -qxF "  \"$DECLARED_HERE\"" "$DIR/check-wrapped-commands.sh" 2>/dev/null; then
  check "#3952: the call set aside is one the wrapped commands guard declares as data" ok
else
  check "#3952: the call set aside is one the wrapped commands guard declares as data" "'$DECLARED_HERE' is not among DATA_ARGUMENT_SCRIPTS in check-wrapped-commands.sh"
fi
# A sync can leave the gate's reader newer than the shared reader beside it. Beside one that cannot
# say which calls are data, the gate judges every command on all its words: nothing more is let
# through, and no other worktree command is refused for it.
OLDER="$WORK/older-reader"; mkdir -p "$OLDER"
cp "$GATE" "$OLDER/temp-worktree-gate.sh"
cp -RL "$DIR/lib" "$OLDER/lib"
printf '\ndel data_call_spans\n' >> "$OLDER/lib/shell-words.py"
run_older() { # run_older <command>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(bash_payload "$1" | PATH="$WORK/bin:$PATH" bash "$OLDER/temp-worktree-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
if python3 -B -c '
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
sys.exit(0 if not hasattr(sw, "data_call_spans") and hasattr(sw, "data_blanked") else 1)
' "$OLDER/lib/shell-words.py" 2>/dev/null; then
  check "#3952: the stand in for an older reader lacks only the new function" ok
else
  check "#3952: the stand in for an older reader lacks only the new function" "it still has data_call_spans, or does not load"
fi
run_older "$NOTE \"the gate refused git worktree add /tmp/x -b y\" \"a reviewer\""
case "$RC:$ERR" in
  "2:REFUSED (temp-worktree-gate.sh):"*"cannot be read: it runs the script file"*) check "#3952: beside an older reader a note quoting a worktree add is refused as before" ok ;;
  *) check "#3952: beside an older reader a note quoting a worktree add is refused as before" "exit $RC, stderr: ${ERR:0:400}" ;;
esac
run_older "$NOTE \"x\" \"y\"; git worktree add /tmp/x -b y"
case "$RC:$ERR" in
  "2:REFUSED (temp-worktree-gate.sh):"*"$SUGGEST_X"*) check "#3952: beside an older reader a real worktree add is refused by its path" ok ;;
  *) check "#3952: beside an older reader a real worktree add is refused by its path" "exit $RC, stderr: ${ERR:0:400}" ;;
esac
run_older 'git worktree add .claude/worktrees/fix-2528 -b fix/2528 origin/main'
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then
  check "#3952: beside an older reader a worktree in the repository goes through" ok
else
  check "#3952: beside an older reader a worktree in the repository goes through" "exit $RC, stderr: ${ERR:0:400}"
fi
run_older "bash ./notes.sh \"x\"; git worktree add .claude/worktrees/fix-2528 -b fix/2528"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then
  check "#3952: beside an older reader a script file beside a worktree in the repository goes through" ok
else
  check "#3952: beside an older reader a script file beside a worktree in the repository goes through" "exit $RC, stderr: ${ERR:0:400}"
fi

# ---------------------------------------------------------------------------------------------
echo "a payload the gate cannot read"
run_hook '{"tool_name": "Bash", "tool_input": {"command": "git worktree add /tmp/wt"'
if [ "$RC" -eq 2 ]; then check "a broken payload naming a worktree add is refused" ok; else check "a broken payload naming a worktree add is refused" "exit $RC: ${ERR:0:300}"; fi
run_hook '{"tool_name": "Bash", "tool_input": {"command": "git status"'
if [ "$RC" -eq 0 ]; then check "a broken payload naming none goes through" ok; else check "a broken payload naming none goes through" "exit $RC: ${ERR:0:300}"; fi
run_hook '{"tool_name": "Bash", "tool_input": {"command": ["git", "worktree", "add", "/tmp/wt"]}}'
if [ "$RC" -eq 2 ]; then check "a command sent as a list of words is refused" ok; else check "a command sent as a list of words is refused" "exit $RC: ${ERR:0:300}"; fi

NOPY="$WORK/nopy"; mkdir -p "$NOPY"
for t in bash cat dirname sed head tail tr date mkdir rm mv grep cut wc printf env; do
  p="$(command -v "$t" 2>/dev/null)"; case "$p" in /*) ln -sf "$p" "$NOPY/$t" ;; esac
done
run_nopy() { # run_nopy <payload>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | PATH="$NOPY" "$NOPY/bash" "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_nopy "$(bash_payload 'git worktree add /tmp/wt-2528')"
if [ "$RC" -eq 2 ]; then check "with no python3 a worktree add is refused" ok; else check "with no python3 a worktree add is refused" "exit $RC: ${ERR:0:300}"; fi
says "naming python3" "python3"
run_nopy "$(bash_payload 'git worktree list')"
if [ "$RC" -eq 0 ]; then check "with no python3 a worktree list goes through" ok; else check "with no python3 a worktree list goes through" "exit $RC: ${ERR:0:300}"; fi

# A reader that crashes exits 1, as Python does on an uncaught exception, and that must never read
# as "nothing to refuse".
CRASHPY="$WORK/crashpy"; mkdir -p "$CRASHPY"
REALPY="$(command -v python3)"
printf '#!/bin/bash\ncase "$*" in *temp-worktree.py*) echo "Traceback: boom" >&2; exit 1 ;; esac\nexec "%s" "$@"\n' "$REALPY" > "$CRASHPY/python3"
chmod +x "$CRASHPY/python3"
run_crashpy() { # run_crashpy <command>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(bash_payload "$1" | PATH="$CRASHPY:$WORK/bin:$PATH" bash "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
# Only a command that adds or moves a worktree can place one under a temp folder, so a crash refuses
# those and lets the rest through (claude-config#2560).
for c in 'git worktree add /tmp/wt-2528' 'git worktree move /opt/work/wt /tmp/wt-2528' 'cd /opt/work/apps/proj && git -C . worktree add ../wt-2528'; do
  run_crashpy "$c"
  if [ "$RC" -eq 2 ]; then check "a reader that crashes still refuses: $c" ok; else check "a reader that crashes still refuses: $c" "exit $RC: ${ERR:0:300}"; fi
done
says "a crash refusal names the reader's exit" "exit 1"
for c in 'git worktree list' 'git worktree list --porcelain' 'git worktree remove /tmp/wt-2528' 'git worktree prune' 'git -C /opt/work/apps/proj worktree list' 'cd /opt/work/apps/proj && git worktree prune -v'; do
  run_crashpy "$c"
  if [ "$RC" -eq 0 ]; then check "a reader that crashes lets through: $c" ok; else check "a reader that crashes lets through: $c" "exit $RC: ${ERR:0:300}"; fi
done

# A library the gate cannot load is not a command with nothing to check (claude-config#1900).
T="$WORK/nolib"; mkdir -p "$T/lib"
cp "$GATE" "$T/temp-worktree-gate.sh"
errf="$(mktemp "$WORK/err.XXXXXXXX")"
OUT="$(bash_payload 'git worktree add /tmp/wt-2528' | bash "$T/temp-worktree-gate.sh" 2>"$errf")"; RC=$?
ERR="$(cat "$errf")"; rm -f "$errf"
if [ "$RC" -eq 2 ]; then check "with its libraries missing a worktree add is refused" ok; else check "with its libraries missing a worktree add is refused" "exit $RC: ${ERR:0:300}"; fi

# ---------------------------------------------------------------------------------------------
echo "settings.hooks.json: the gate runs before every Bash and EnterWorktree call"
if jq -e '[.hooks.PreToolUse[] | select((.matcher | split("|") | index("Bash")) and (.matcher | split("|") | index("EnterWorktree"))) | .hooks[] | select(.command | endswith("/hooks/temp-worktree-gate.sh")) | select(.onFailure == "block")] | length == 1' "$SETTINGS" >/dev/null 2>&1; then
  check "temp-worktree-gate.sh is registered once under Bash and EnterWorktree, blocking" ok
else
  check "temp-worktree-gate.sh is registered once under Bash and EnterWorktree, blocking" "not registered in $SETTINGS"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
