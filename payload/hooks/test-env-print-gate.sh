#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans settings.hooks.json
# Tests for env-print-gate.sh, which refuses a SUBAGENT's command that prints the whole environment,
# values included, into its transcript: a `declare -p`, `typeset`, `export -p`, `env`, `printenv` or
# `set` that names no variable and runs no command, whose listing reaches the transcript whole
# (claude-config#4762).
#
# A transcript is kept on disk and read back by later sessions, so a secret printed there spreads.
# One variable asked for by name, a listing another command counts or searches, and a listing kept
# in a file or a variable are not the whole environment in the transcript, and go through.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$DIR/env-print-gate.sh"
LIB="$DIR/lib/agent-overrides.py"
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
  echo "FAIL: test-env-print-gate: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" 1
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/env-print.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

bash_payload() { # bash_payload <command> [agent_id]
  python3 -c '
import json, sys
d = {"session_id": "s-4762", "transcript_path": "/tmp/s-4762.jsonl", "cwd": "/tmp",
     "hook_event_name": "PreToolUse", "tool_name": "Bash",
     "tool_input": {"command": sys.argv[1], "description": "Run a command"}, "tool_use_id": "toolu_01"}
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
    "2:REFUSED (env-print-gate.sh): agent a1b2c3d4 ran a command that prints the whole environment, values included, into its transcript:"*) check "$1" ok ;;
    *) check "$1" "exit $RC, stderr: ${ERR:0:300}" ;;
  esac
}
agent_allowed() { # agent_allowed <label> <command>
  run_hook "$(bash_payload "$2" a1b2c3d4)"
  if [ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ]; then check "$1" ok; else check "$1" "exit $RC, stderr: ${ERR:0:300}"; fi
}
main_allowed() { # main_allowed <label> <command>
  run_hook "$(bash_payload "$2")"
  if [ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$OUT" ]; then check "$1" ok; else check "$1" "exit $RC, stderr: ${ERR:0:300}"; fi
}
says() { case "$ERR$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2': ${ERR:0:500}" ;; esac; }
exits() { # exits <label> <code>: the last run's exit code
  if [ "$RC" -eq "$2" ]; then check "$1" ok; else check "$1" "exit $RC, not $2: ${ERR:0:300}"; fi
}

# ---------------------------------------------------------------------------------------------
echo "a subagent's listing of the whole environment is refused"
agent_refused "declare -p" 'declare -p'
says "the refusal names the agent" "a1b2c3d4"
says "the refusal names the issue" "claude-config#4762"
says "the refusal says to print the names only" "Print the names only"
says "the refusal gives a form that prints names in bash" "compgen -v"
says "the refusal gives a form that prints names in zsh" "typeset +"
says "the refusal gives a form that prints the exported names in any shell" "awk 'BEGIN { for (n in ENVIRON) print n }'"
says "the refusal says how to read one variable" "declare -p NAME"
says "the refusal shows the command it read" "declare -p: declare -p"
agent_refused "env" 'env'
agent_refused "printenv" 'printenv'
agent_refused "set" 'set'
agent_refused "typeset -p, the same builtin as declare" 'typeset -p'
agent_refused "declare with no option" 'declare'
agent_refused "typeset with no option" 'typeset'
agent_refused "declare -x, the exported ones" 'declare -x'
agent_refused "declare -px" 'declare -px'
agent_refused "export -p" 'export -p'
agent_refused "export with nothing after it" 'export'
agent_refused "env by its path" '/usr/bin/env'
agent_refused "printenv by its path" '/usr/bin/printenv'
agent_refused "env that only takes a variable out" 'env -u HOME'
agent_refused "env that only adds a variable" 'env FOO=1'
agent_refused "printenv -0" 'printenv -0'

echo "and so is one that ends a command line or a pipeline"
agent_refused "declare -p after a cd" 'cd /tmp/repo && declare -p'
agent_refused "declare -p after a ;" 'source ./lib.sh; declare -p'
agent_refused "env after a line break" $'cd /tmp/repo\nenv'
agent_refused "printenv after ||" 'test -f x || printenv'
agent_refused "env with more after it" 'env && echo done'
agent_refused "set, then another command" 'set; echo done'
agent_refused "env at the end of a pipeline" 'cat notes.txt | env'
agent_refused "declare -p with its errors joined" 'declare -p 2>&1'
agent_refused "env sent to the error stream" 'env >&2'
agent_refused "env to /dev/stderr" 'env > /dev/stderr'
agent_refused "env in the background" 'env &'
agent_refused "printenv inside an if" 'if true; then printenv; fi'
agent_refused "env inside a loop" 'for i in 1 2; do env; done'
agent_refused "declare -p in a function's body" 'f() { declare -p; }; f'
agent_refused "set in a subshell" '( set )'

echo "and one a command passes on whole"
agent_refused "env through sort" 'env | sort'
agent_refused "declare -p through head" 'declare -p | head -50'
agent_refused "printenv through cat" 'printenv | cat'
agent_refused "set through less" 'set | less'
agent_refused "env through sort and head" 'env | sort | head -20'
agent_refused "env through tee, which prints it too" 'env | tee out/env.txt'
agent_refused "env with its errors, through tail" 'env 2>&1 | tail -30'

echo "and one behind a runner, a wrapper or a text a shell is handed"
agent_refused "env behind command" 'command env'
agent_refused "env behind rtk" 'rtk env'
agent_refused "declare -p behind builtin" 'builtin declare -p'
agent_refused "printenv behind a redirection" '2>/dev/null printenv'
agent_refused "declare -p inside bash -c" "bash -c 'declare -p'"
agent_refused "declare -p inside bash -c by its path" "/bin/bash -c 'declare -p'"
agent_refused "env inside zsh -c" 'zsh -c env'
agent_refused "env inside eval" 'eval env'
agent_refused "declare -p inside bash -c, passed on whole" "bash -c 'declare -p' | sort"
agent_refused "declare -p in a heredoc bash reads" "bash <<'EOF'"$'\ndeclare -p\nEOF'
agent_refused "env echoed into sh" 'echo env | sh'
agent_refused "env handed to echo by a substitution" 'echo "$(env)"'
agent_refused "declare -p handed to printf by a substitution" 'printf "%s\n" "$(declare -p)"'

# ---------------------------------------------------------------------------------------------
echo "one variable asked for by name, and a command run by env, go through"
agent_allowed "declare -p of one variable" 'declare -p HOME'
agent_allowed "declare -p of two variables" 'declare -p PATH HOME'
agent_allowed "typeset -p of one variable" 'typeset -p PATH'
agent_allowed "printenv of one variable" 'printenv HOME'
agent_allowed "env running a command" 'env FOO=1 ls'
agent_allowed "env running a command with a variable taken out" 'env -u FOO ls -la'
agent_allowed "env -i running a shell" "env -i bash -c 'echo hi'"
agent_allowed "env -i alone, which has nothing to print" 'env -i'
# The value of -S is a command line env splits and runs, so env lists nothing itself.
agent_allowed "env -S running a command" "env -S 'FOO=1 python3 x.py'"
agent_allowed "env --split-string running a command" "env --split-string 'FOO=1 python3 x.py'"
agent_allowed "env --split-string= running a command" "env --split-string='FOO=1 python3 x.py'"
agent_allowed "env -S glued to its command" "env -S'FOO=1 python3 x.py'"
agent_allowed "env -S after another option, running a command" "env -u HOME -S 'python3 x.py'"
agent_allowed "env -S running a command, a variable set in front" "BAR=2 env -S 'FOO=1 python3 x.py'"
agent_refused "env -S whose command is a listing" "env -S 'printenv'"
agent_refused "env -S whose string only sets a variable, so env prints" "env -S 'FOO=1'"
agent_refused "env --split-string= whose string only takes a variable out" "env --split-string='-u HOME'"
agent_allowed "env -S whose string empties the environment first" "env -S '-i FOO=1'"

echo "and one whose word a pair of braces makes (claude-config#5178)"
# Both shells run the first of these as env env, and the third as env -u HOME.
agent_refused "#5178 env made by a pair of braces" 'en{v,v}'
agent_refused "#5178 control: the command that pair makes, typed plain" 'env env'
agent_refused "#5178 env's option made by a pair" 'env {-u,HOME}'
agent_refused "#5178 declare's options made by a pair" 'declare {-p,-x}'
agent_refused "#5178 control: those options typed plain" 'declare -p -x'
agent_refused "#5178 a made listing after a cd, through sort" 'cd /tmp && en{v,v} | sort'
agent_refused "#5178 a listing piped into a search whose option a pair makes" 'env | grep {-v,x}'
agent_refused "#5178 control: that search typed plain" 'env | grep -v x'
agent_allowed "#5178 a made listing sent to a file" 'en{v,v} > /tmp/env.txt'
agent_allowed "#5178 a made listing that is counted" 'en{v,v} | wc -l'
agent_allowed "#5178 a pair that makes a variable's name" 'print{env,env}'
agent_allowed "#5178 a pair that makes two exports" 'export FOO={a,b}'
agent_allowed "#5178 a pair among another command's words" 'ls src/{a,b}'
agent_allowed "#5178 a pair beside one of the words" 'ls env/{a,b}'
main_allowed "#5178 the main session's made listing" 'en{v,v}'
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_GATE="$GATE"
for bp_how in gone cut; do
  hooks_without "$WORK/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORK/bp-$bp_how"
  GATE="$WORK/bp-$bp_how/env-print-gate.sh"
  agent_refused "#5178 env made by a pair of braces, with lib/brace-pair.sh $bp_how" 'en{v,v}'
  agent_allowed "#5178 a pair among another command's words, with lib/brace-pair.sh $bp_how" 'ls src/{a,b}'
done
GATE="$KEPT_GATE"
# The same reading asked of the library alone, which the gate must not owe to the wrapper reading
# that runs in front of it.
listing_of() { # listing_of <command>: the listing the library reads the command as, empty for none
  python3 -B - "$LIB" "$1" <<'PY'
import importlib.util
import os
import sys
sys.path.insert(0, os.path.dirname(sys.argv[1]))
spec = importlib.util.spec_from_file_location("agent_overrides", sys.argv[1])
ao = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ao)
text = ao.sw.commands(sys.argv[2], "")[0][1]
print(ao._listing(text, ao.sw.command_rest(text)[0]))
PY
}
reads_none() { # reads_none <label> <command>
  local got; got="$(listing_of "$2" 2>&1)" || got="could not ask: $got"
  if [ -z "$got" ]; then check "$1" ok; else check "$1" "read as: ${got:0:300}"; fi
}
reads_listing() { # reads_listing <label> <command> <the listing>
  local got; got="$(listing_of "$2" 2>&1)" || got="could not ask: $got"
  if [ "$got" = "$3" ]; then check "$1" ok; else check "$1" "read as: ${got:0:300}"; fi
}
reads_none "the library reads env -S with a command as no listing" "env -S 'FOO=1 python3 x.py'"
reads_none "the library reads env --split-string with a command as no listing" "env --split-string 'FOO=1 python3 x.py'"
reads_none "the library reads env --split-string= with a command as no listing" "env --split-string='FOO=1 python3 x.py'"
reads_none "the library reads env -S glued to its command as no listing" "env -S'FOO=1 python3 x.py'"
reads_none "the library reads env -S after another option as no listing" "env -u HOME -S 'python3 x.py'"
reads_none "the library reads env -vS with a command as no listing" "env -vS 'python3 x.py'"
reads_none "the library reads env -S with a command and more words as no listing" "env -S 'python3' x.py"
reads_none "the library reads env -vi, which empties the environment, as no listing" "env -vi"
reads_listing "control: the library reads env -u HOME as a listing" "env -u HOME" "env -u"
reads_listing "control: the library reads env -uS, which takes S out, as a listing" "env -uS" "env -uS"
reads_listing "the library reads env -vS with only a variable as a listing" "env -vS 'FOO=1'" "env -vS"
reads_listing "the library reads env -vu HOME, whose last letter takes the next word, as a listing" "env -vu HOME" "env -vu"
reads_none "the library reads env -vu HOME with a command as no listing" "env -vu HOME ls"
reads_listing "the library reads env -S with no string as a listing" "env -S" "env -S"
agent_allowed "env -vS running a command" "env -vS 'FOO=1 python3 x.py'"
agent_refused "env -vS whose string only sets a variable" "env -vS 'FOO=1'"
agent_refused "env -vS glued to a string that only sets a variable" "env -vSFOO=1"
# A split string the reading cannot follow is not shown to run a command, so it counts as a listing.
agent_refused "env -S whose string has a quote that never closes" "env -S '\"FOO=1'"
says "the refusal says the string could not be split" "a split string that cannot be split"
agent_refused "env -S whose command has a quote that never closes" "env -S '\"python3 x.py'"
agent_refused "env --split-string= whose string ends on a lone backslash" 'env --split-string="FOO=1 \\"'
reads_listing "the library counts a split string it cannot split as a listing" "env -S '\"FOO=1'" "env, a split string that cannot be split (a quote that never closes, or a backslash at its end)"
split_nested() { # split_nested <env's words> <how many -S strings around them>
  python3 -c '
import sys
c = sys.argv[1]
for _ in range(int(sys.argv[2])):
    c = "-S \"" + c.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
print("env " + c)
' "$1" "$2"
}
agent_refused "control: a variable alone, five split strings deep, is read and refused" "$(split_nested 'FOO=1' 5)"
says "control: the refusal names the listing as env read it" "env -S"
agent_allowed "control: a command five split strings deep goes through" "$(split_nested 'FOO=1 python3 x.py' 5)"
agent_refused "a variable alone, six split strings deep, is refused" "$(split_nested 'FOO=1' 6)"
says "the refusal says the strings are deeper than the reader follows" "split strings nested deeper than the reader follows"
agent_refused "a variable alone, nine split strings deep, is refused" "$(split_nested 'FOO=1' 9)"
reads_listing "the library counts split strings deeper than it follows as a listing" "$(split_nested 'FOO=1' 6)" "env, split strings nested deeper than the reader follows"
agent_allowed "a variable set in front of a command" 'FOO=1 ls'

echo "the names alone go through"
agent_allowed "compgen -v" 'compgen -v'
agent_allowed "compgen -e inside bash -c" "bash -c 'compgen -e'"
agent_allowed "typeset +" 'typeset +'
agent_allowed "awk over ENVIRON" "awk 'BEGIN { for (n in ENVIRON) print n }'"
agent_refused "the form the issue names, which cut leaves the later lines of a value in" 'declare -p | cut -d= -f1'
agent_refused "env piped into cut" 'env | cut -f1 -d='
agent_allowed "env cut to names, then searched, as agents type it" 'env | cut -d= -f1 | grep -i -E "claude|session" | sort'

echo "a listing another command counts or searches goes through"
agent_allowed "env counted by grep" 'env | grep -c TOKEN'
agent_allowed "env searched by grep" 'env | grep PATH'
agent_allowed "env counted by wc" 'env | wc -l'
agent_allowed "printenv sorted, then counted" 'printenv | sort | grep -c X'
agent_refused "set read by a loop, whose body is not read" 'set | while read -r line; do :; done'
agent_allowed "declare -p inside bash -c, searched" "bash -c 'declare -p' | grep -c x"
agent_allowed "env searched inside bash -c" "bash -c 'env | grep -c PATH'"
agent_allowed "env searched in a heredoc bash reads" "bash <<'EOF'"$'\nenv | grep -c PATH\nEOF'
agent_allowed "env handed to echo by a substitution, then counted" 'echo "$(env)" | wc -l'

echo "a listing piped into a command that prints what it is given is refused"
agent_refused "env piped into sed p" 'env | sed p'
agent_refused "env piped into awk 1" 'env | awk 1'
agent_refused "env piped into tr" "env | tr '\\n' ' '"
agent_refused "env piped into xargs echo" 'env | xargs -n1 echo'
agent_refused "env piped into base64" 'env | base64'
agent_refused "env piped into od -c" 'env | od -c'
agent_refused "env piped into a command no list names" 'env | some-new-tool'
agent_refused "env piped into an inverted grep" 'env | grep -v ZZZ'
agent_refused "env piped into grep with v in an option cluster" 'env | grep -iv zzz'
agent_refused "env piped into grep --invert-match" 'env | grep --invert-match ZZZ'
agent_refused "env piped into grep --invert, a shortening grep accepts" 'env | grep --invert ZZZ'
agent_refused "env piped into rg --inv" 'env | rg --inv ZZZ'
agent_allowed "control: grep --include is not an inverted search" 'env | grep -c --include=x PATH'
agent_refused "printenv sorted, then into sed" 'printenv | sort | sed p'
agent_allowed "control: env searched by rg" 'env | rg -c PATH'
agent_allowed "control: a grep whose pattern after -- starts with -v" 'env | grep -c -- -v'

echo "a listing kept in a file or a variable goes through"
agent_allowed "env to a file" 'env > out/env.txt'
agent_allowed "declare -p to a file, errors too" 'declare -p > out/vars.txt 2>&1'
agent_allowed "env appended to a file" 'env >> out/env.txt'
agent_allowed "env to /dev/null" 'env >/dev/null'
agent_allowed "env sorted to a file" 'env | sort > out/sorted.txt'
agent_allowed "declare -p inside bash -c, to a file" "bash -c 'declare -p' > out/vars.txt"
agent_allowed "env kept in a variable" 'before=$(env)'
agent_allowed "declare -p kept in a quoted variable" 'before="$(declare -p)"'
agent_allowed "declare -p kept in an exported variable" 'export SAVED="$(declare -p)"'
agent_allowed "a count of env kept in a variable" 'count=$(env | wc -l)'
agent_allowed "printenv only tested for being empty" '[ -n "$(printenv)" ] && echo yes'
agent_allowed "env only tested by test" 'test -z "$(env)" || echo some'
agent_allowed "set only tested inside [[ ]]" '[[ "$(set)" == *FOO* ]] && echo found'
agent_allowed "a listing a file is written from and never run" "cat > ./x.sh <<'EOF'"$'\nset -e\ndeclare -p\nEOF'
agent_refused "a listing in a file the line writes and then runs" "cat > ./x.sh <<'EOF'"$'\ndeclare -p\nEOF\nbash ./x.sh'

echo "the same words doing something else go through"
agent_allowed "set -e" 'set -e'
agent_allowed "set -uo pipefail" 'set -uo pipefail'
agent_allowed "set -- a b" 'set -- a b'
agent_allowed "set +x" 'set +x'
agent_allowed "set -o, which lists options" 'set -o'
agent_allowed "declare -f, the functions" 'declare -f'
agent_allowed "declare -F, the function names" 'declare -F'
agent_allowed "declare -f of one function" 'declare -f main'
agent_allowed "declare -i, the integers only" 'declare -i'
agent_allowed "declare -r, the read only ones" 'declare -r'
agent_allowed "typeset -a, the arrays only" 'typeset -a'
agent_allowed "export -f, the exported functions" 'export -f'
agent_allowed "declare -x setting a variable" 'declare -x FOO=1'
agent_allowed "declare -a naming a list" 'declare -a items'
agent_allowed "typeset -i setting a number" 'typeset -i n=0'
agent_allowed "export setting a variable" 'export FOO=bar'
agent_allowed "export -f of one function" 'export -f main'
agent_allowed "readonly setting a variable" 'readonly X=1'
agent_allowed "an echo of the words" 'echo "run declare -p to see them"'
agent_allowed "an echo of env" 'echo env'
agent_allowed "a grep for declare -p" 'grep -n "declare -p" payload/hooks/x.sh'
agent_allowed "a commit message naming env" 'git commit -m "refuse env and printenv from agents"'
agent_allowed "a heredoc that is text" "cat <<'EOF'"$'\ndeclare -p\nenv\nEOF'
agent_allowed "which env" 'which env'
agent_allowed "a file named for the environment" 'ls -la .env.example'
agent_allowed "python reading how many there are" "python3 -c 'import os; print(len(os.environ))'"
agent_allowed "a command that names none of them" 'ls -la'

# ---------------------------------------------------------------------------------------------
echo "the main session is not judged"
main_allowed "the main session's declare -p" 'declare -p'
main_allowed "the main session's env" 'env'
main_allowed "the main session's printenv" 'printenv'
main_allowed "the main session's set" 'set'

# ---------------------------------------------------------------------------------------------
echo "an agent payload the gate cannot read"
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "declare -p"'
exits "a broken agent payload naming declare -p is refused" 2
says "saying the payload could not be read" "could not read the hook payload"
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "cd /tmp && env"'
exits "a broken agent payload ending in env is refused" 2
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "cd /tmp\nprintenv"'
exits "a broken agent payload with printenv on its second line is refused" 2
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "git status"'
exits "a broken agent payload naming none of them goes through" 0
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "declare -p HOME"'
exits "a broken agent payload naming one variable goes through" 0
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "env FOO=1 ls"'
exits "a broken agent payload whose env runs a command goes through" 0
run_hook '{"agent_id": "a1b2", "tool_name": "Bash", "tool_input": {"command": "set -e"'
exits "a broken agent payload with set -e goes through" 0

NOPY="$WORK/nopy"; mkdir -p "$NOPY"
for t in bash cat dirname sed head tail tr date mkdir rm mv grep cut wc printf env; do
  p="$(command -v "$t" 2>/dev/null)"; case "$p" in /*) ln -sf "$p" "$NOPY/$t" ;; esac
done
run_nopy() { # run_nopy <payload>
  local errf; errf="$(mktemp "$WORK/err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | PATH="$NOPY" "$NOPY/bash" "$GATE" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_nopy "$(bash_payload 'cd /tmp && declare -p' a1b2c3d4)"
exits "with no python3 an agent's declare -p is refused" 2
says "naming python3" "python3"
run_nopy "$(bash_payload 'declare -p HOME' a1b2c3d4)"
exits "with no python3 one variable asked for by name goes through" 0
run_nopy "$(bash_payload 'ls -la' a1b2c3d4)"
exits "with no python3 an unrelated command goes through" 0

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
run_crashpy "$(bash_payload 'declare -p' a1b2c3d4)"
exits "a reader that crashes still refuses an agent's declare -p" 2
says "saying the reader could not read it" "lib/agent-overrides.py could not read it"
run_crashpy "$(bash_payload 'cd /tmp; env' a1b2c3d4)"
exits "a reader that crashes still refuses an agent's env" 2
run_crashpy "$(bash_payload 'command env' a1b2c3d4)"
exits "a reader that crashes still refuses an agent's env behind command" 2
run_crashpy "$(bash_payload 'if true; then printenv; fi' a1b2c3d4)"
exits "a reader that crashes still refuses an agent's printenv inside an if" 2
run_crashpy "$(bash_payload "zsh -c env" a1b2c3d4)"
exits "a reader that crashes still refuses an agent's env inside zsh -c" 2
run_crashpy "$(bash_payload 'test -f x || typeset -p || true' a1b2c3d4)"
exits "a reader that crashes still refuses an agent's typeset -p between two ||" 2
run_crashpy "$(bash_payload 'env | grep -c PATH' a1b2c3d4)"
exits "a reader that crashes lets a listing another command counts through" 0
run_crashpy "$(bash_payload 'declare -f; echo "the environment is set"' a1b2c3d4)"
exits "a reader that crashes lets a command that only holds the words through" 0
run_crashpy "$(bash_payload 'set -e; env FOO=1 ls' a1b2c3d4)"
exits "a reader that crashes lets a command that lists nothing through" 0

echo "a command only a crude cut can read is judged by the words it holds"
# A quote that never closes: no reading of it is whole, so the gate refuses on the words whichever
# way the library answers.
printf '%s' 'env; echo "x' | python3 "$LIB" environment-refusal a1b2c3d4 >/dev/null 2>"$WORK/untold.err"; lrc=$?
if [ "$lrc" -eq 0 ] || [ "$lrc" -eq 3 ]; then check "the library answers 0 or 3 for a listing beside a quote that never closes" ok
else check "the library answers 0 or 3 for a listing beside a quote that never closes" "exit $lrc: $(cat "$WORK/untold.err")"; fi
run_hook "$(bash_payload 'env; echo "x' a1b2c3d4)"
exits "a listing beside a quote that never closes is refused" 2
# A filter uncomments its heredoc and a shell runs the result: the listing is in no record.
made="$(printf "sed -e 's/^#//' <<'EOF' | bash\n#declare -p\nEOF")"
printf '%s' "$made" | python3 "$LIB" environment-refusal a1b2c3d4 >/dev/null 2>"$WORK/untold.err"; lrc=$?
if [ "$lrc" -eq 3 ] && grep -q "only a crude cut can read the command" "$WORK/untold.err"; then check "the library exits 3, saying why, for a listing a filter makes as the line runs" ok
else check "the library exits 3, saying why, for a listing a filter makes as the line runs" "exit $lrc: $(cat "$WORK/untold.err")"; fi
agent_allowed "control: a quote that never closes in a command that lists nothing" 'git status "x'
# A shell handed a shell handed a shell, deeper than the reader follows: the listing is in no record.
nested() { # nested <command> <how many bash -c around it>
  python3 -c '
import shlex, sys
c = sys.argv[1]
for _ in range(int(sys.argv[2])):
    c = "bash -c " + shlex.quote(c)
print(c)
' "$1" "$2"
}
agent_refused "control: a listing five shells deep is read and refused" "$(nested 'declare -p' 5)"
nested 'declare -p' 6 | python3 "$LIB" environment-refusal a1b2c3d4 >/dev/null 2>"$WORK/untold.err"; lrc=$?
if [ "$lrc" -eq 3 ] && grep -q "only a crude cut can read the command" "$WORK/untold.err"; then check "the library exits 3, saying why, for a listing deeper than it follows" ok
else check "the library exits 3, saying why, for a listing deeper than it follows" "exit $lrc: $(cat "$WORK/untold.err")"; fi
run_hook "$(bash_payload "$(nested 'declare -p' 6)" a1b2c3d4)"
exits "a listing deeper than the reader follows is refused" 2
says "saying the reader could not read it" "lib/agent-overrides.py could not read it"
run_hook "$(bash_payload "$(nested 'cd out && env' 9)" a1b2c3d4)"
exits "a listing nine shells deep is refused" 2
agent_allowed "control: a command deeper than the reader follows that lists nothing" "$(nested 'ls -la' 6)"
agent_allowed "control: one variable asked for by name, deeper than the reader follows" "$(nested 'declare -p HOME' 6)"
printf '%s' 'declare -p HOME' | python3 "$LIB" environment-refusal a1b2c3d4 >/dev/null 2>&1; lrc=$?
if [ "$lrc" -eq 10 ]; then check "control: the library exits 10 for one variable asked for by name" ok
else check "control: the library exits 10 for one variable asked for by name" "exit $lrc"; fi

# ---------------------------------------------------------------------------------------------
echo "settings.hooks.json: the gate runs before every Bash call, and blocks when it fails"
if jq -e '[.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | endswith("/hooks/env-print-gate.sh"))] | length == 1' "$SETTINGS" >/dev/null 2>&1; then
  check "env-print-gate.sh is registered under Bash once" ok
else
  check "env-print-gate.sh is registered under Bash once" "not registered in $SETTINGS"
fi
if jq -e '[.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command | endswith("/hooks/env-print-gate.sh")) | select(.onFailure == "block")] | length == 1' "$SETTINGS" >/dev/null 2>&1; then
  check "env-print-gate.sh blocks the call when it fails" ok
else
  check "env-print-gate.sh blocks the call when it fails" "no onFailure block in $SETTINGS"
fi

# ---------------------------------------------------------------------------------------------
echo "the gate starts no reader for a command that names none of the words"
# The reader is python3, and every Bash call of every agent meets this gate. A python3 that
# writes a file when it starts shows whether the gate started one.
SPYPY="$WORK/spypy"; mkdir -p "$SPYPY"
printf '#!/bin/bash\n: > "%s/started"\nexec "%s" "$@"\n' "$WORK" "$REALPY" > "$SPYPY/python3"
chmod +x "$SPYPY/python3"
run_spy() { # run_spy <payload>
  rm -f "$WORK/started"
  printf '%s' "$1" | PATH="$SPYPY:$PATH" bash "$GATE" >/dev/null 2>&1; RC=$?
}
started() { [ -e "$WORK/started" ] && echo yes || echo no; }
run_spy "$(bash_payload 'git status && ls -la' a1b2c3d4)"
if [ "$RC" -eq 0 ] && [ ! -e "$WORK/started" ]; then check "no python3 starts for a command naming none of them" ok
else check "no python3 starts for a command naming none of them" "exit $RC, started: $(started)"; fi
run_spy "$(bash_payload 'cat settings.json | grep -c environment' a1b2c3d4)"
if [ "$RC" -eq 0 ] && [ ! -e "$WORK/started" ]; then check "no python3 starts for words that only hold one of them" ok
else check "no python3 starts for words that only hold one of them" "exit $RC, started: $(started)"; fi
run_spy "$(bash_payload 'declare -p' a1b2c3d4)"
if [ "$RC" -eq 2 ] && [ -e "$WORK/started" ]; then check "control: python3 starts for a command naming one" ok
else check "control: python3 starts for a command naming one" "exit $RC, started: $(started)"; fi
run_spy "$(bash_payload $'cd /tmp\nenv' a1b2c3d4)"
if [ "$RC" -eq 2 ] && [ -e "$WORK/started" ]; then check "control: python3 starts for one that opens a later line" ok
else check "control: python3 starts for one that opens a later line" "exit $RC, started: $(started)"; fi
run_spy "$(bash_payload 'declare -p')"
if [ "$RC" -eq 0 ] && [ ! -e "$WORK/started" ]; then check "no python3 starts for the main session" ok
else check "no python3 starts for the main session" "exit $RC, started: $(started)"; fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
