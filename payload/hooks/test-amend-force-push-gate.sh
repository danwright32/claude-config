#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans settings.hooks.json
# Tests for amend-force-push-gate.sh, which refuses a SUBAGENT's git command that rewrites a commit
# already made: `git commit --amend`, and `git push` with --force, -f, --force-with-lease or a +refspec
# (claude-config#1856).
#
# On 2026-10-28 the #1806 builder tried to amend its own commit after a push review finding, the auto
# mode classifier refused it as "Git Destructive", and the push that followed sent the commit without
# the fix; the #1840 builder and a merge brief hit the same refusal for a force push the same night.
# Builders found the rule by trial. The rule is said in the global CLAUDE.md, and this gate makes it
# hold without the prompt, saying the same sentence.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$DIR/amend-force-push-gate.sh"
LIB="$DIR/lib/agent-overrides.py"
RULES="$DIR/../CLAUDE.md"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
# The one sentence the brief, the rule file and the refusal all say (claude-config#1856).
RULE="Never amend a commit or force push: add a new commit and push normally."

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

missing=""
for f in "$GATE" "$LIB" "$RULES"; do
  [ -f "$f" ] || missing="$missing $(basename "$f")"
done
if [ -n "$missing" ]; then
  echo "FAIL: test-amend-force-push-gate: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" 1
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/amend-force-push.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

bash_payload() { # bash_payload <command> [agent_id]
  python3 -c '
import json, sys
d = {"session_id": "s-1856", "transcript_path": "/tmp/s-1856.jsonl", "cwd": "/tmp",
     "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": sys.argv[1]},
     "tool_use_id": "toolu_01"}
if sys.argv[2]:
    d["agent_id"] = sys.argv[2]
    d["agent_type"] = "general-purpose"
print(json.dumps(d))
' "$1" "${2:-}"
}
RC=0; OUT=""; ERR=""
run_hook() { # run_hook <payload>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
agent_refused() { # agent_refused <label> <command>
  # Refused by the library's reading of the command, not by the degraded path that refuses on words.
  run_hook "$(bash_payload "$2" a1b2c3d4)"
  case "$RC:$ERR" in
    "2:REFUSED (amend-force-push-gate.sh): agent a1b2c3d4 ran a git command that rewrites a commit already made:"*) check "$1" ok ;;
    *) check "$1" "exit $RC, stderr: ${ERR:0:300}" ;;
  esac
}
agent_allowed() { # agent_allowed <label> <command>
  run_hook "$(bash_payload "$2" a1b2c3d4)"
  if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then check "$1" ok; else check "$1" "exit $RC, stderr: ${ERR:0:300}"; fi
}
main_allowed() { # main_allowed <label> <command>
  run_hook "$(bash_payload "$2")"
  if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then check "$1" ok; else check "$1" "exit $RC, stderr: ${ERR:0:300}"; fi
}
says() { case "$ERR$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2': ${ERR:0:400}" ;; esac; }

# ---------------------------------------------------------------------------------------------
echo "a subagent's amend or force push is refused"
agent_refused "commit --amend" 'git commit --amend --no-edit'
says "the refusal is the rule's own sentence" "$RULE"
says "the refusal names the agent" "a1b2c3d4"
says "the refusal names the issue" "#1856"
agent_refused "commit --amend with a message file" 'git commit --amend -F /tmp/msg.txt'
agent_refused "commit -a --amend" 'git commit -a --amend -m "fix"'
agent_refused "commit --amend behind rtk" 'rtk git commit --amend --no-edit'
agent_refused "commit --amend after a cd" 'cd /tmp/repo && git commit --amend --no-edit'
agent_refused "commit --amend inside bash -c" "bash -c 'git commit --amend --no-edit'"
# A heredoc a shell reads its commands from runs each line of its body (claude-config#4497).
agent_refused "commit --amend inside a quoted heredoc to bash" "bash <<'EOF'"$'\ngit commit --amend --no-edit\nEOF'
agent_refused "commit --amend inside an unquoted heredoc to bash" 'bash <<EOF'$'\ngit commit --amend --no-edit\nEOF'
agent_refused "commit --amend inside a quoted heredoc to sh" "sh <<'EOF'"$'\ngit commit --amend --no-edit\nEOF'
agent_refused "commit --amend inside an unquoted heredoc to zsh" 'zsh <<EOF'$'\ngit commit --amend --no-edit\nEOF'
agent_refused "commit --amend inside a quoted heredoc to cat piped to bash" "cat <<'EOF' | bash"$'\ngit commit --amend --no-edit\nEOF'
agent_refused "commit --amend with git -C" 'git -C /tmp/repo commit --amend --no-edit'
agent_refused "commit --amen, a prefix git reads as --amend" 'git commit --amen --no-edit'
agent_refused "commit --am, the shortest prefix git reads as --amend" 'git commit --am --no-edit'
agent_refused "a rebase whose --exec amends" 'git rebase origin/main --exec "git commit --amend --no-edit"'
agent_refused "push --force" 'git push --force origin feature'
says "a force push's refusal is the same sentence" "$RULE"
agent_refused "push -f" 'git push -f origin feature'
agent_refused "push -uf, a clustered -f" 'git push -uf origin feature'
agent_refused "push --force-with-lease" 'git push --force-with-lease origin feature'
agent_refused "push --force-with-lease=ref:sha" 'git push --force-with-lease=feature:abc123 origin feature'
agent_refused "push --force-if-includes with a lease" 'git push --force-with-lease --force-if-includes origin feature'
agent_refused "push of a +refspec" 'git push origin +feature'
agent_refused "push of a +src:dst refspec" 'git push origin +HEAD:refs/heads/feature'
agent_refused "push --force behind rtk after a cd" 'cd /tmp/repo && rtk git push --force'
agent_refused "push --force behind env" 'env GIT_TRACE=0 git push --force origin feature'
# git takes an unambiguous prefix of a long option, and --mirror force updates every ref; the same
# reading as the scope-modes overnight refusal, so the two agree on what a force push is.
agent_refused "push --forc, a prefix git reads as --force" 'git push --forc origin feature'
agent_refused "push --mirror" 'git push --mirror backup'
agent_refused "push with a + on the far side of a refspec" 'git push origin HEAD:+feature'
agent_refused "push --force after a --no-force" 'git push --no-force --force origin feature'
# The shell runs the substitutions in the body of a heredoc whose end marker is unquoted, so one
# there is read and judged; a quoted marker keeps the body text (claude-config#2053).
agent_refused "#2053 push --force in a substitution in an unquoted heredoc body" $'cat <<EOF\n$(git push --force origin feature)\nEOF'
agent_allowed "#2053 control: the same in a quoted heredoc body is text" $'cat <<\'EOF\'\n$(git push --force origin feature)\nEOF'
# bash runs the push behind `builtin command`, and zsh behind each of its precommand modifiers,
# so the word in front is not the command's name (claude-config#4526).
agent_refused "#4526 push --force behind builtin command" 'builtin command git push --force origin main'
agent_refused "#4526 push --force behind noglob" 'noglob git push --force origin main'
agent_refused "#4526 push --force behind nocorrect" 'nocorrect git push --force origin main'
agent_refused "#4526 push --force behind zsh's -" '- git push --force origin main'
agent_refused "#4526 push --force behind command -p" 'command -p git push --force origin main'
agent_refused "#4526 push --force behind two modifiers" 'nocorrect noglob git push --force origin main'
agent_refused "#4526 push --force behind a quoted modifier, which zsh reads with its quotes off" '"noglob" git push --force origin main'
agent_refused "#4526 push --force behind a modifier and a runner" 'noglob env GIT_TRACE=0 git push --force origin main'
agent_refused "#4526 commit --amend behind noglob after a cd" 'cd /tmp/repo && noglob git commit --amend --no-edit'
agent_refused "#4526 commit --amend in a string a shell behind nocorrect runs" "nocorrect bash -c 'git commit --amend --no-edit'"
agent_refused "#4526 commit --amend in a string eval behind noglob runs" "noglob eval 'git commit --amend --no-edit'"
# zsh runs the push behind coproc, behind repeat and its count, and behind the head of a short
# loop or test, so none of those is the command's name (claude-config#4597). The count is not
# read: a push behind `repeat 0` is judged as one that runs.
agent_refused "#4597 push --force behind coproc" 'coproc git push --force origin main'
agent_refused "#4597 push --force in a group behind coproc" 'coproc { git push --force origin main }'
agent_refused "#4597 push --force in a named coprocess" 'coproc P { git push --force origin main; }'
agent_refused "#4597 push --force behind repeat and its count" 'repeat 1 git push --force origin main'
agent_refused "#4597 push --force behind repeat 0, whose count is not read" 'repeat 0 git push --force origin main'
agent_refused "#4597 push --force behind a count the shell works out" 'repeat $n git push --force origin main'
agent_refused "#4597 push --force in braces behind repeat" 'repeat 2 { git push --force origin main }'
agent_refused "#4597 push --force behind repeat and a modifier" 'repeat 1 noglob git push --force origin main'
agent_refused "#4597 push --force behind the head of a short for" 'for x (1) git push --force origin main'
agent_refused "#4597 push --force in braces behind the head of a short for" 'for x (1) { git push --force origin main }'
agent_refused "#4597 push --force behind a short test" 'if [[ -n x ]] git push --force origin main'
agent_refused "#4597 commit --amend behind repeat after a cd" 'cd /tmp/repo && repeat 1 git commit --amend --no-edit'
agent_refused "#4597 commit --amend in a string a shell behind coproc runs" "coproc bash -c 'git commit --amend --no-edit'"
agent_refused "#4597 commit --amend in a string eval behind repeat runs" "repeat 1 eval 'git commit --amend --no-edit'"
agent_refused "#4597 push --force behind repeat and a count that starts with a minus" 'repeat -1+2 git push --force origin main'
# A brace standing as a word behind a command's name opens and closes no group: bash and zsh hand
# a { there to the command, and bash hands it a } too, so the flag after it is that command's.
agent_refused "#4597 push --force behind a { that is an option's value, in a group" '{ git push -o { --force origin main; }'
agent_refused "#4597 push --force behind a } that is an option's value, in a group" '{ git push -o } --force origin main; }'
agent_refused "#4597 push --force behind a } that is an option's value, in a string bash runs" "bash -c '{ git push -o } --force origin main; }'"
agent_refused "#4597 commit --amend behind a { that is the message, in a group" '{ git commit -m { --amend; }'
agent_refused "#4597 push --force in the part of a group zsh always runs" '{ true } always { git push --force origin main }'
# bash expands braces in a command's own name before it runs anything, and zsh does behind a runner
# or a modifier, so {git,push} --force is the force push (claude-config#5128).
agent_refused "#5128 push --force behind a name in braces, in a string bash runs" "bash -c '{git,push} --force origin main'"
agent_refused "#5128 push --force behind a name in braces, behind a runner" 'command {git,push} --force origin main'
agent_refused "#5128 push --force behind a name in braces, behind a modifier zsh reads past" 'noglob {git,push} --force origin main'
agent_refused "#5128 push --force behind a name in braces, typed on the line" '{git,push} --force origin main'
agent_refused "#5128 push --force with the flag in the braces too" "bash -c '{git,push,--force} origin main'"
agent_refused "#5128 push --force behind a name in braces and a setting" 'GIT_DIR=/tmp/elsewhere/.git command {git,push} --force origin main'
agent_refused "#5128 push --force behind a name in braces after a cd" "cd /tmp/repo && bash -c '{git,push} -f origin main'"
agent_refused "#5128 commit --amend behind a name in braces" "bash -c '{git,commit} --amend --no-edit'"
agent_refused "#5128 a forced refspec behind a name in braces" "bash -c '{git,push} origin +main'"
agent_refused "#5128 push --force behind a runner the braces make and a name in braces" '{command,-p} {git,push} --force origin main'
agent_refused "#5128 push --force where the braces make a runner's options and the program" 'nice {-n,5,git} push --force origin main'
agent_refused "#5128 push --force where the braces make an option of command and the program" 'command {-p,git} push --force origin main'
agent_refused "#5128 push --force behind a name in braces that find -exec runs" 'find . -maxdepth 0 -exec {git,push} --force origin main \;'
agent_refused "#5128 push --force behind a name in braces that script runs" 'script -q /dev/null {git,push} --force origin main'
agent_refused "#5128 push --force behind two words in braces that find -exec runs" 'find . -maxdepth 0 -exec {env,-i} {git,push} --force origin main \;'
agent_refused "#5128 push --force typed plain behind two runners in braces that find -exec runs" 'find . -maxdepth 0 -exec {nohup,nice} {nohup,nice} git push --force origin main \;'
agent_refused "#5128 push --force behind a runner with its options in braces that find -exec runs" 'find . -maxdepth 0 -exec {nice,-n,5} {git,push} --force origin main \;'
agent_refused "#5128 push --force behind two words in braces that script runs" 'script -q /dev/null {nice,-n,5} {git,push} --force origin main'
# The shells expand braces in every word of a command, so a flag, a subcommand or a refspec
# written in braces is that word when git runs (claude-config#5178).
agent_refused "#5178 push with --force made by braces among its words" 'git push {--force,origin} main'
agent_refused "#5178 push with --force spelled across braces" 'git push --for{ce,ce} origin main'
agent_refused "#5178 push with -f made by braces" 'git push {-f,origin} main'
agent_refused "#5178 push with -f spelled across braces" 'git push -{f,u} origin main'
agent_refused "#5178 push made by braces behind the program's name, with --force" 'git {push,--force} origin main'
agent_refused "#5178 push with a forced refspec made by braces" 'git push origin {+main,feature}'
agent_refused "#5178 push with --force-with-lease made by braces" 'git push {origin,--force-with-lease} main'
agent_refused "#5178 commit with --amend made by braces" 'git commit {--amend,--no-edit}'
agent_refused "#5178 commit with --amend spelled across braces" 'git commit --am{end,end} --no-edit'
agent_refused "#5178 push --force made by braces in a string bash runs" "bash -c 'git push {--force,origin} main'"
agent_refused "#5178 push --force made by braces behind a cd" 'cd /tmp/repo && git push {--force,origin} main'
agent_refused "#5178 push --force made by braces behind a setting" 'GIT_DIR=/tmp/elsewhere/.git git push {--force,origin} main'
agent_refused "#5178 push --force made by braces among the words find -exec runs" 'find . -maxdepth 0 -exec git push {--force,origin} main \;'
agent_refused "#5178 push --force where braces make a runner's option value and the program" 'nice -n {5,git} push --force origin main'
agent_refused "#5178 push --force where braces make the runner and a second pair its value and the program" '{nice,-n} {5,git} push --force origin main'
agent_refused "#5178 push --force where braces make the name env unsets and the program" 'env -u {X,git} push --force origin main'
agent_refused "#5178 push --force where braces make find's own -exec" 'find . -maxdepth 0 {-exec,git} push --force origin main \;'
agent_refused "#5178 push --force with braces in two of its words" 'git {push,-q} {--force,origin} main'
agent_refused "#5178 commit with --amend made by braces behind a heredoc message holding an apostrophe" $'git commit -m "$(cat <<\'EOF\'\nfix: it\'s done\nEOF\n)" {--amend,--no-edit}'
agent_allowed "#5178 control: a commit with such a message and braces in it" $'git commit -m "$(cat <<\'EOF\'\nfix: it\'s {--amend,--no-edit} (so far\nEOF\n)"'
# A pair can split each word the gate looks for before it reads the command (git, push, --am),
# so a command holding a pair is read whatever its text names.
agent_refused "#5178 commit with --amend where a pair splits the dashes from the word" 'git commit -{-amend,-no-edit}'
agent_refused "#5178 commit with --amend where a pair stands inside the word" 'git commit --a{mend,mend} --no-edit'
agent_refused "#5178 push --force where a pair makes a setting of git's and the word push" 'git {-cx.y=pu,pu}sh --force origin main'
agent_refused "#5178 push --force where a pair ends the word push" 'git pu{sh,sh} --force origin main'
agent_refused "#5178 push --force where a pair makes the name env unsets and the program's name" 'env -u {X,gi}t push --force origin main'
# A setting or a redirection whose end the reading cannot tell, typed in front of the command.
agent_refused "#5178 push --force made by braces behind a setting whose end cannot be told" 'A=$[$(echo 1)] git push {--force,origin} main'
agent_refused "#5178 commit --amend made by braces behind two settings, one of them such" 'B=2 A=$[$(echo 1)] git commit {--amend,--no-edit}'
agent_refused "#5178 push --force made by braces behind a redirection typed first" '>$[$(echo 1)].log git push {--force,origin} main'
agent_allowed "#5178 control: a plain push of two branches behind such a setting" 'A=$[$(echo 1)] git push origin feature/{a,b}'
agent_allowed "#5178 control: a pair that makes no amend and no push" 'git commit -F /tmp/m{1,2}.txt'
agent_allowed "#5178 control: a pair in a command that runs no git" 'ls src/{a,b} docs/{x,y}'

# ---------------------------------------------------------------------------------------------
echo "a subagent's plain commit and push go through, and so does a mention of the flags"
agent_allowed "plain commit with a message file" 'git commit -F /tmp/msg.txt'
agent_allowed "plain commit -am" 'git commit -am "x"'
agent_allowed "plain push" 'git push origin feature'
agent_allowed "#5128 control: a plain push behind a name in braces" "bash -c '{git,push} origin feature'"
agent_allowed "#5128 control: a plain commit behind a name in braces" 'command {git,commit} -F /tmp/msg.txt'
agent_allowed "#5128 control: quoted braces name no git" "bash -c \"'{git,push}' --force origin main\""
agent_allowed "#5128 control: a plain push behind a runner the braces make" '{command,-p} {git,push} origin feature'
agent_allowed "#5128 control: a plain push where the braces make a runner's options and the program" 'nice {-n,5,git} push origin feature'
agent_allowed "#5128 control: a plain push behind a name in braces that find -exec runs" 'find . -maxdepth 0 -exec {git,push} origin feature \;'
agent_allowed "#5128 control: a plain push behind two words in braces that find -exec runs" 'find . -maxdepth 0 -exec {env,-i} {git,push} origin feature \;'
agent_allowed "#5178 control: a plain push of two branches written in braces" 'git push origin feature/{a,b}'
agent_allowed "#5178 control: quoted braces among the words are data" "git commit -m '{--amend,x}'"
agent_allowed "#5178 control: so are braces in double quotes" 'git push origin "{--force,main}"'
agent_allowed "#5178 control: and escaped ones" 'git push origin \{--force,main\}'
agent_allowed "#5178 control: a plain push where braces make a runner's option value and the program" 'nice -n {5,git} push origin feature'
agent_allowed "push -u" 'git push -u origin feature'
agent_allowed "push of a branch whose name holds f" 'git push origin fix-force-flag'
agent_allowed "a message naming --amend is not an amend" 'git commit -m "refuse --amend from agents"'
agent_allowed "a message value of -f is not a force" 'git commit -m -f'
agent_allowed "a quoted grep for --amend" 'grep "--amend" notes.txt'
agent_allowed "a grep for --force" 'grep -n -- "--force" payload/hooks/x.sh'
agent_allowed "an echo of a force push" 'echo "never git push --force"'
agent_allowed "a heredoc message naming both" "$(printf 'git commit -F - <<EOF\nno --amend, no push --force\nEOF')"
agent_allowed "push --no-force" 'git push --no-force origin feature'
agent_allowed "push --force then --no-force, the last wins" 'git push --force --no-force origin feature'
agent_allowed "push --follow-tags" 'git push --follow-tags origin feature'
agent_allowed "push -o with a value of f" 'git push -o f origin feature'
agent_allowed "commit --fixup makes a new commit" 'git commit --fixup HEAD'
agent_allowed "a command that is not git" 'ls -la'
agent_allowed "#4526 a plain push behind builtin command" 'builtin command git push origin feature'
agent_allowed "#4526 a plain push behind noglob" 'noglob git push origin feature'
agent_allowed "#4526 an echo of a force push behind noglob" 'noglob echo "never git push --force"'
agent_allowed "#4526 a lookup of git behind builtin command" 'builtin command -v git'
agent_allowed "#4597 a plain push behind coproc" 'coproc git push origin feature'
agent_allowed "#4597 a plain push behind repeat" 'repeat 2 git push origin feature'
agent_allowed "#4597 a plain push behind the head of a short for" 'for x (1) git push origin feature'
agent_allowed "#4597 an echo of a force push behind repeat" 'repeat 3 echo "never git push --force"'
agent_allowed "#4597 an echo of a force push behind coproc" 'coproc echo "never git push --force"'
agent_allowed "#4597 a plain push whose option's value is a {, in a group" '{ git push -o { origin feature; }'

echo "a program's name made as the line runs is judged by the command's other words (claude-config#5269)"
agent_refused "#5269 push --force behind a variable set on the line" 'X=git; $X push --force origin main'
says "#5269 the refusal says to write git out" "write git out"
says "#5269 the refusal names the word nobody can read" 'reading $X as git'
says "#5269 the refusal keeps the rule's own sentence" "$RULE"
agent_refused "#5269 push --force behind a variable set nowhere on the line" '$X push --force origin main'
agent_refused "#5269 push with --force in braces nobody can work out, behind a variable" '$X push --forc{e..e} origin main'
says "#5269 the refusal says the braces cannot be worked out" "braces that cannot be worked out"
agent_refused "#5269 push --force behind a variable in braces" '${X} push --force origin main'
agent_refused "#5269 push --force behind a quoted variable" '"$X" push --force origin main'
agent_refused "#5269 push -f behind a quoted variable in braces" '"${X}" push -f origin main'
agent_refused "#5269 push --force behind a substitution" '$(which git) push --force origin main'
agent_refused "#5269 push --force behind a substitution in backquotes" '`which git` push --force origin main'
agent_refused "#5269 push --force behind a quoted substitution" '"$(command -v git)" push --force origin main'
agent_refused "#5269 push --force behind env and a variable" 'env $X push --force origin main'
agent_refused "#5269 push --force behind command and a variable" 'command $X push --force origin main'
agent_refused "#5269 push --force behind rtk and a variable" 'rtk $X push --force origin main'
agent_refused "#5269 push --force behind sudo, its option and a variable" 'sudo -u me $X push -f'
agent_refused "#5269 push --force behind a quoted array" '"${G[@]}" push --force origin main'
agent_refused "#5269 push --force behind a bare array" '${G[@]} push --force origin main'
agent_refused "#5269 push --force behind an array as zsh writes one" '$G[@] push --force origin main'
agent_refused "#5269 push --force behind a variable zsh is told to split" '$=G push --force origin main'
agent_refused "#5269 push of a +refspec behind a variable" '$X push origin +main'
agent_refused "#5269 push --force-with-lease behind a variable" '$X push --force-with-lease origin main'
agent_refused "#5269 push --force behind a variable and an option of git's own" '$X -C /tmp/repo push --force origin main'
agent_refused "#5269 push --force behind a path whose last part is a variable" '$DIR/$X push --force origin main'
agent_refused "#5269 push --force behind a name half written out" 'gi$X push --force origin main'
agent_refused "#5269 push --force behind a quoted variable with letters glued on" '"$X"it push --force'
agent_refused "#5269 push --force behind a variable with a default" '${X:-git} push --force'
agent_refused "#5269 push --force behind the arguments of the script it stands in" '"$@" push --force origin main'
agent_refused "#5269 push --force behind a name written as a pattern" '/usr/bin/gi? push --force origin main'
agent_refused "#5269 push --force where a variable stands in front of git" '$SUDO git push --force origin main'
agent_refused "#5269 push --force where a variable stands in front of env and git" '$X env git push --force origin main'
agent_refused "#5269 push --force behind a variable in a string bash runs" "bash -c '\$X push --force origin main'"
agent_refused "#5269 push --force behind a variable in a string eval runs" 'eval "$X push --force"'
agent_refused "#5269 push --force behind a variable inside an if" 'if true; then $X push --force origin main; fi'
agent_refused "#5269 push --force behind a variable in a subshell after a cd" '(cd /tmp/repo && $X push --force origin main)'
agent_refused "#5269 push --force behind a variable, piped on" '$X push --force origin main 2>&1 | tail -3'
agent_refused "#5269 push --force behind a variable and a redirection typed first" '>/dev/null $X push --force'
agent_refused "#5269 push --force behind a variable, on a continued line" '$X push \'$'\n''  --force origin main'
agent_refused "#5269 push --force made by braces behind a variable" '$X push {--force,origin} main'
agent_refused "#5269 push --force behind a variable among the words find -exec runs" 'find . -maxdepth 0 -exec $X push --force origin main \;'
agent_refused "#5269 push --force behind a variable xargs runs" 'echo x | xargs $X push --force'
agent_refused "#5269 commit --amend behind a variable" '$X commit --amend --no-edit'
agent_refused "#5269 commit --amend behind a quoted array" '"${G[@]}" commit --amend'
agent_refused "#5269 commit --amend behind a substitution" '$(which git) commit --amend -m x'
agent_refused "#5269 a rebase behind a variable whose --exec amends" '$X rebase --exec "git commit --amend --no-edit" main'
agent_allowed "#5269 control: an array that holds git, showing a commit" '"${G[@]}" show'
agent_allowed "#5269 control: an array set on the line, pushing plainly" 'G=(git -C /tmp/repo); "${G[@]}" push origin feature'
agent_allowed "#5269 control: a plain push behind a variable" '$X push origin main'
agent_allowed "#5269 control: a plain commit behind a variable" '$X commit -m "fix"'
agent_allowed "#5269 control: a commit behind a variable whose message names the flag" '$X commit -m "--amend"'
agent_allowed "#5269 control: a plain push of two branches written in braces, behind a variable" '$X push origin feature/{a,b}'
agent_allowed "#5269 control: a log behind a variable" '$X log --oneline -n 5'
agent_allowed "#5269 control: a program behind a variable with --force and no push" '$CMD --force'
agent_allowed "#5269 control: a script behind a variable with -f and the word push" '"$PY" script.py -f push'
agent_allowed "#5269 control: a script named push behind a variable, with --force" '"$PY" push.py --force'
agent_allowed "#5269 control: an option git has none of, in front of push" '"$PY" -m build push --force'
agent_allowed "#5269 control: rm behind a variable, with -f" '"$RM" -f push'
agent_allowed "#5269 control: two words nobody can read, with --force" '"$TOOL" "$SUB" --force origin main'
agent_allowed "#5269 control: an echo of a variable and a force push" 'echo $X push --force'
agent_allowed "#5269 control: a path under a variable to a program that is not git" '$HOME/bin/deploy push --force'
agent_allowed "#5269 control: a test of a file" '[ -f push ] && echo push --force'
main_allowed "#5269 control: the main session's push --force behind a variable" '$X push --force origin main'

echo "a value of git's written as a bare substitution, behind a name made as the line runs (claude-config#5269)"
agent_refused "#5269 push --force behind a variable and a directory written as a bare substitution" 'X=git; $X -C $(pwd) push --force origin main'
agent_refused "#5269 commit --amend behind a variable and a directory written as a bare substitution" '$X -C $(pwd) commit --amend --no-edit'
agent_refused "#5269 push -f behind an array and a directory in backquotes" '"${G[@]}" -C `pwd` push -f'
agent_refused "#5269 push --force behind a variable and a setting whose value is a bare substitution" '$X -c x.y=$(date) push --force'
agent_allowed "#5269 control: a plain push behind a variable and a directory written as a bare substitution" '$X -C $(pwd) push origin main'
agent_allowed "#5269 control: a plain commit behind a variable and a directory written as a bare substitution" '$X -C $(pwd) commit -m x'

echo "words stand between a name made as the line runs and git written out (claude-config#5269)"
agent_refused "#5269 push --force in the string a shell behind a variable runs" "\$SHELL -c 'git push --force origin main'"
says "#5269 its refusal names the word in front" 'behind $SHELL'
agent_refused "#5269 commit --amend in the string a quoted shell behind a variable runs" '"$BASH" -c "git commit --amend --no-edit"'
agent_refused "#5269 push -f in the string a login shell behind a variable runs" "\$SHELL -lc 'git push -f origin main'"
agent_refused "#5269 push --force in the string a shell behind a variable runs, an option first" "\$SHELL -o pipefail -c 'git push --force origin main'"
agent_refused "#5269 push --force behind a variable, its option and that option's value" '$SUDO -u me git push --force'
agent_refused "#5269 push --force behind a variable and a number" '$TIMEOUT 30 git push --force'
agent_refused "#5269 push --force behind a quoted variable and an option" '"$ENV" -i git push --force'
agent_refused "#5269 push --force behind a variable, an option and its number" '$NICE -n 5 git push --force'
agent_refused "#5269 commit --amend in the string of a shell behind a variable and its options" "\$SUDO -u me bash -c 'git commit --amend --no-edit'"
agent_refused "#5269 commit --amend behind a variable, its option and git by a quoted path that opens like a redirection" '$SUDO -u me ">/x/git" commit --amend'
agent_refused "#5269 commit --amend behind a variable, its option and git by a path that opens with a brace" '$SUDO -u me {/x/git commit --amend'
agent_refused "#5269 commit --amend behind three words that are git only behind a brace, which use up no reading" '$SUDO -u me {git a {git b {git c git commit --amend'
agent_refused "#5269 push --force behind four variables" '$A $B $C $D git push --force'
agent_refused "#5269 commit --amend behind six variables" '$A $B $C $D $E $F git commit --amend'
agent_refused "#5269 push --force two rebases deep, each behind a variable" '$X rebase --exec '\''$X rebase --exec "git push --force" HEAD~1'\'' HEAD~1'
agent_allowed "#5269 control: a shell behind a variable running the tests" "\$SHELL -c 'npm test'"
agent_allowed "#5269 control: a shell behind a variable pushing plainly" "\$SHELL -c 'git push origin main'"
agent_allowed "#5269 control: a plain push behind a variable and a number" '$TIMEOUT 30 git push origin main'
agent_allowed "#5269 control: a plain commit behind a variable, its option and that option's value" '$SUDO -u me git commit -m x'
agent_allowed "#5269 control: python behind a variable printing the words" '"$PY" -c "print('\''git push --force'\'')"'
agent_allowed "#5269 control: a search for the words behind a variable" '"$GREP" -n '\''git push --force'\'' notes.txt'
agent_allowed "#5269 control: a commit behind an array whose message holds the words" '"${G[@]}" commit -m '\''git push --force is refused'\'''
agent_allowed "#5269 control: a commit behind a variable whose heredoc message holds the words" '$X commit -F - <<'\''EOF'\''
Say why git push --force is refused
EOF'
agent_allowed "#5269 control: a file written behind a variable whose heredoc holds the words" '"$CAT" > notes.txt <<EOF
git push --force origin main
git commit --amend
EOF'

echo "braces that make no flag behind a name made as the line runs are no rewrite (claude-config#5269)"
agent_allowed "#5269 control: a push of three tags written as a range, behind an array" '"${G[@]}" push origin v{1..3}'
agent_allowed "#5269 control: a commit whose message file is written with a range, behind an array" '"${G[@]}" commit -F /tmp/m{1..1}.txt'
agent_allowed "#5269 control: the same push with git written out" 'git push origin v{1..3}'
agent_refused "#5269 commit with a flag whose braces nobody can work out, behind a variable" '$X commit --amen{d..d}'
agent_refused "#5269 push with a short flag whose braces nobody can work out, behind a variable" '$X push -{f..f} origin main'
agent_allowed "#5269 control: a script named by a variable in braces, with a range among its words" '"$PY" "${SCRIPT}" out{1..3}.txt'
agent_allowed "#5269 control: a script named by a variable in braces, with a flag named force" '"$PY" "${SCRIPT}" --force'
agent_allowed "#5269 control: files written with a range as the first word behind a variable" '"$PY" out{1..3}.txt'
agent_allowed "#5269 control: files in braces under a folder as the first word behind a variable" '"$RM" build/{a,b}.o --force'
agent_refused "#5269 push --force whose subcommand braces the shell expands make, behind a variable" '$X pu{s,s}h --force origin main'
agent_refused "#5269 push --force whose subcommand is one of two in braces, behind a variable" '$X {push,pull} --force origin main'
agent_refused "#5269 push --force whose subcommand is braces behind a variable in braces, behind a variable" '$X ${P}{push,pull} --force origin main'
agent_refused "#5269 push --force behind a variable with a redirection glued to it" '$X>/dev/null push --force origin main'
agent_refused "#5269 commit --amend behind a quoted variable with a redirection glued to it" '"$X">/dev/null commit --amend'

echo "a reading of such a name that fails refuses (claude-config#5269)"
FAIL5269="$WORK/fail5269"; mkdir -p "$FAIL5269"
REALPY5269="$(command -v python3)"
cat > "$FAIL5269/failing-reading.py" <<'PY'
import importlib.util
import sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("agent_overrides", sys.argv[1])
lib = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lib)


def fails(rest):
    raise RuntimeError("made to fail by the test")


lib._made_name_and_tail = fails
sys.exit(lib.main(sys.argv[1:]))
PY
printf '#!/bin/bash\ncase "$*" in *agent-overrides.py*) exec "%s" "%s" "$@" ;; esac\nexec "%s" "$@"\n' "$REALPY5269" "$FAIL5269/failing-reading.py" "$REALPY5269" > "$FAIL5269/python3"
chmod +x "$FAIL5269/python3"
run_failing5269() {
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$(bash_payload "$1" a1b2c3d4)" | PATH="$FAIL5269:$PATH" bash "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_failing5269 '$X push -uf origin main'
if [ "$RC" -eq 2 ]; then check "#5269 a reading that fails refuses a forced push behind a variable that the words alone would pass" ok; else check "#5269 a reading that fails refuses a forced push behind a variable that the words alone would pass" "exit $RC: ${ERR:0:300}"; fi
says "#5269 its refusal says the reading failed" "the reading that judges such a command by its other words failed"
run_failing5269 'git push -uf origin main'
if [ "$RC" -eq 2 ]; then check "#5269 with that reading failing, a forced push with git written out is refused as ever" ok; else check "#5269 with that reading failing, a forced push with git written out is refused as ever" "exit $RC: ${ERR:0:300}"; fi
run_failing5269 'npm run push'
if [ "$RC" -eq 0 ]; then check "#5269 control: with that reading failing, a command whose name is written out goes through" ok; else check "#5269 control: with that reading failing, a command whose name is written out goes through" "exit $RC: ${ERR:0:300}"; fi

# ---------------------------------------------------------------------------------------------
echo "the main session is not judged"
main_allowed "the main session's commit --amend" 'git commit --amend --no-edit'
main_allowed "the main session's push --force" 'git push --force origin feature'
main_allowed "the main session's +refspec push" 'git push origin +feature'

# ---------------------------------------------------------------------------------------------
echo "an agent payload the gate cannot read"
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "git commit --amend"'
if [ "$RC" -eq 2 ]; then check "a broken agent payload naming --amend is refused" ok; else check "a broken agent payload naming --amend is refused" "exit $RC: ${ERR:0:300}"; fi
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "git push --force"'
if [ "$RC" -eq 2 ]; then check "a broken agent payload naming --force is refused" ok; else check "a broken agent payload naming --force is refused" "exit $RC: ${ERR:0:300}"; fi
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "git status"'
if [ "$RC" -eq 0 ]; then check "a broken agent payload naming neither goes through" ok; else check "a broken agent payload naming neither goes through" "exit $RC: ${ERR:0:300}"; fi

NOPY="$WORK/nopy"; mkdir -p "$NOPY"
for t in bash cat dirname sed head tail tr date mkdir rm mv grep cut wc printf env; do
  p="$(command -v "$t" 2>/dev/null)"; case "$p" in /*) ln -sf "$p" "$NOPY/$t" ;; esac
done
run_nopy() { # run_nopy <payload>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | PATH="$NOPY" "$NOPY/bash" "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_nopy "$(bash_payload 'git commit --amend --no-edit' a1b2c3d4)"
if [ "$RC" -eq 2 ]; then check "with no python3 an agent's amend is refused" ok; else check "with no python3 an agent's amend is refused" "exit $RC: ${ERR:0:300}"; fi
says "naming python3" "python3"
run_nopy "$(bash_payload 'git commit -F /tmp/msg.txt' a1b2c3d4)"
if [ "$RC" -eq 0 ]; then check "with no python3 a plain commit goes through" ok; else check "with no python3 a plain commit goes through" "exit $RC: ${ERR:0:300}"; fi

# A reader that crashes exits 1, as Python does on an uncaught exception, and that must never read
# as "nothing to refuse": the payload is read for real, the command reader is made to crash.
CRASHPY="$WORK/crashpy"; mkdir -p "$CRASHPY"
REALPY="$(command -v python3)"
printf '#!/bin/bash\ncase "$*" in *agent-overrides.py*) echo "Traceback: boom" >&2; exit 1 ;; esac\nexec "%s" "$@"\n' "$REALPY" > "$CRASHPY/python3"
chmod +x "$CRASHPY/python3"
run_crashpy() { # run_crashpy <payload>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | PATH="$CRASHPY:$PATH" bash "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_crashpy "$(bash_payload 'git commit --amend --no-edit' a1b2c3d4)"
if [ "$RC" -eq 2 ]; then check "a reader that crashes still refuses an agent's amend" ok; else check "a reader that crashes still refuses an agent's amend" "exit $RC: ${ERR:0:300}"; fi
run_crashpy "$(bash_payload 'git push --force origin x' a1b2c3d4)"
if [ "$RC" -eq 2 ]; then check "a reader that crashes still refuses an agent's force push" ok; else check "a reader that crashes still refuses an agent's force push" "exit $RC: ${ERR:0:300}"; fi

# ---------------------------------------------------------------------------------------------
echo "the rule is said where every dispatched builder reads it, in the same words"
# The rule file cites its issue before the full stop, as its neighbours do, so the refusal's
# sentence is matched without its own full stop.
RULE_WORDS="${RULE%.}"
if grep -F -q "$RULE_WORDS (#1856)." "$RULES"; then check "payload/CLAUDE.md carries the refusal's sentence" ok
else check "payload/CLAUDE.md carries the refusal's sentence" "not found in $RULES"; fi
line="$(grep -F "A commit message goes in a file" "$RULES")"
case "$line" in *"$RULE_WORDS (#1856)."*) check "it sits in the worktree agent rule, citing #1856" ok ;; *) check "it sits in the worktree agent rule, citing #1856" "${line:0:200}" ;; esac

# ---------------------------------------------------------------------------------------------
echo "settings.hooks.json: the gate runs before every Bash call"
if jq -e '[.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command | select(endswith("/hooks/amend-force-push-gate.sh"))] | length == 1' "$SETTINGS" >/dev/null 2>&1; then
  check "amend-force-push-gate.sh is registered under Bash once" ok
else
  check "amend-force-push-gate.sh is registered under Bash once" "not registered in $SETTINGS"
fi

# ---------------------------------------------------------------------------------------------
echo "a redirection in front of git is the shell's, never the command's name (claude-config#2235)"
# `2>/dev/null git commit --amend` amends. The reader took the redirection for the command's name,
# so the gate saw a command named 2>/dev/null and the amend went through. Each case is also run
# through a copy of the hooks whose reader passes no redirection over, which must let it through.
if python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose-redirects" redirects; then check "#2235 the loose copy of the hooks is made" ok; else
  check "#2235 the loose copy of the hooks is made" "loose-reader.py failed"; fi
redirected() { # redirected <label> <command>
  agent_refused "#2235 $1" "$2"
  OUT="$(bash_payload "$2" a1b2c3d4 | bash "$WORK/loose-redirects/amend-force-push-gate.sh" 2>&1)"; RC=$?
  if [ "$RC" -eq 0 ]; then check "#2235 the loose copy lets it through, so the case is one the fix decides: $1" ok; else
    check "#2235 the loose copy lets it through, so the case is one the fix decides: $1" "exit $RC: ${OUT:0:200}"; fi
}
redirected "commit --amend behind an error redirection" '2>/dev/null git commit --amend --no-edit'
redirected "push --force behind an output redirection" '> /dev/null git push --force origin feature'
redirected "push --force behind input and an assignment" '</dev/null A=1 git push --force origin feature'
redirected "commit --amend behind nohup and a redirection" 'nohup 2>&1 git commit --amend --no-edit'
agent_allowed "#2235 control: a plain commit behind a redirection" '2>/dev/null git commit -m x'

# ---------------------------------------------------------------------------------------------
echo "a redirection glued to a word, and a function's body, are read as the shell reads them (claude-config#3252)"
# `git>/dev/null commit --amend` amends. The reader split on spaces only, so the gate saw a program
# named git>/dev/null, or a subcommand named 2>/dev/null or push>/dev/null, and the rewrite went
# through. The first command of a function's body was read as a program named f().
agent_refused "#3252 commit --amend, a redirection glued to git" 'git>/dev/null commit --amend --no-edit'
agent_refused "#3252 push -f, a redirection glued to git" 'git>/dev/null push -f origin feature'
agent_refused "#3252 push --force, a redirection between git and push" 'git 2>/dev/null push --force origin feature'
agent_refused "#3252 push --force, a redirection glued to push" 'git push>/dev/null --force origin feature'
agent_refused "#3252 commit --amend, a redirection glued to commit" 'git commit>/dev/null --amend --no-edit'
agent_refused "#3252 push --force, a redirection glued to a runner in front" 'env>/dev/null git push --force origin feature'
agent_refused "#3252 push --force as the first command of a function's body" 'f() { git push --force origin feature; }; f'
agent_refused "#3252 commit --amend in a function body written as a subshell" 'f() ( git commit --amend --no-edit ); f'
agent_allowed "#3252 control: a plain commit with a redirection glued to git" 'git>/dev/null commit -m x'
agent_allowed "#3252 control: a plain push with a redirection glued to push" 'git push>/dev/null origin feature'

echo "a command only a crude cut can read is judged by the words it holds (#4507)"
# A filter uncomments its heredoc and a shell runs the result: the push is in no record, so the
# library says the reading may leave a command out, and the gate refuses on the words.
made="$(printf "sed -e 's/^#//' <<'EOF' | bash\n#git push --force origin feature\nEOF")"
printf '%s' "$made" | python3 "$LIB" rewrite-refusal a1b2c3d4 >/dev/null 2>"$WORK/untold.err"; lrc=$?
if [ "$lrc" -eq 3 ] && grep -q "only a crude cut can read the command" "$WORK/untold.err"; then check "#4507 the library exits 3, saying why, for a rewrite a filter makes as the line runs" ok
else check "#4507 the library exits 3, saying why, for a rewrite a filter makes as the line runs" "exit $lrc: $(cat "$WORK/untold.err")"; fi
run_hook "$(bash_payload "$made" a1b2c3d4)"
case "$RC:$ERR" in
  "2:REFUSED (amend-force-push-gate.sh): this agent's command names an amend or a force push, and lib/agent-overrides.py could not read it (exit 3: only a crude cut can read the command"*) check "#4507 a force push a filter makes as the line runs is refused on its words" ok ;;
  *) check "#4507 a force push a filter makes as the line runs is refused on its words" "exit $RC, stderr: ${ERR:0:300}" ;;
esac
agent_allowed "#4507 control: a plain push a filter makes as the line runs" "$(printf "sed -e 's/^#//' <<'EOF' | bash\n#git push origin feature\nEOF")"
printf '%s' 'git status "x' | python3 "$LIB" rewrite-refusal a1b2c3d4 >/dev/null 2>&1; lrc=$?
if [ "$lrc" -eq 3 ]; then check "#4507 the library exits 3 for a command holding a quote that never closes" ok
else check "#4507 the library exits 3 for a command holding a quote that never closes" "exit $lrc"; fi
agent_allowed "#4507 control: a quote that never closes in a command that names no rewrite" 'git status "x'
printf '%s' 'git push origin feature' | python3 "$LIB" rewrite-refusal a1b2c3d4 >/dev/null 2>&1; lrc=$?
if [ "$lrc" -eq 10 ]; then check "#4507 control: the library still exits 10 for a plain push it reads whole" ok
else check "#4507 control: the library still exits 10 for a plain push it reads whole" "exit $lrc"; fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
