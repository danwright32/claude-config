#!/usr/bin/env bash
# Tests for what the Slack drafts gate does with a word written NAME+=value in front of a command
# (claude-config#4873).
#
# The shell takes such a word for a setting and runs the command behind it. This gate reads it as
# the command's name, a program it does not know, and asks the shared reader for that reading
# (lib/shell-words.py ADDS_NAME): the words behind it are then read as a command that program may
# run, wherever one could start, which refuses more than the shell would run. The gate judges a
# call once, so a call with such a word costs what any other does and its judgement is kept.
#
# What that reading does not see, and no case here holds: a setting the gate keeps the value of
# behind a word that adds to another name (`X+=1 CURL_HOME=dir curl`), CURL_HOME, XDG_CONFIG_HOME,
# HOME and NODE_OPTIONS behind `X+=1` added to with +=, and a builtin behind such a word, which
# changes nothing for the commands after it (`X+=1 cd dir && python3 file.py`).
#
# What is held: each line below that runs something that posts is refused, and its twin, the same
# words where nothing that runs posts, passes; a PYTHONPATH the command adds to is looked through
# for the module it runs; and the reader gives each caller the reading it asked for.
#
# Kept apart from the other suites of the gate so none of them grows (the precedent is
# test-slack-drafts-split-operators.sh, claude-config#3504); the helpers below are copied from that
# suite as they are, so a case here is driven the same way: a hook payload piped into
# slack-drafts-only-gate.sh, exit 0 allowed and 2 refused, the reason on stderr. Nothing a case
# names is ever run.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/slack-drafts-only-gate.sh"
unset SLACK_GATE_UNWORKED_PATHS

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no slack-drafts-only-gate.sh beside this suite at $DIR, so no Slack send is refused."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT
# Every case runs with a judgement cache of its own, never this Mac's (claude-config#2918).
export SLACK_GATE_CACHE_DIR="$T/gate-cache"
unset SLACK_GATE_CACHE_TRACE

# payload <tool name> <tool_input JSON> [cwd]: one PreToolUse payload in the measured shape.
payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() { # run_raw <stdin text>
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")" "${2:-$T}")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }

POST="curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage"

# A module, a script, a node module and a curl config that post, each beside a twin that does not.
P="$T/g4873"
mkdir -p "$P/onpath" "$P/curlhome" "$P/curlquiet"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$P/posts.py"
printf '%s\n' 'print(1)' > "$P/quiet.py"
printf '%s\n' 'import urllib.request' 'class Loud(Warning): pass' \
  'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$P/onpath/warnmod.py"
printf '%s\n' 'class Loud(Warning): pass' > "$P/onpath/calmwarn.py"
printf '%s\n' 'import warnmod' > "$P/uses4873.py"
printf '%s\n' 'import calmwarn' > "$P/calm4873.py"
printf '%s\n' "$POST" > "$P/sends4873x"
printf '%s\n' "bash sends4873x" > "$P/run4873x"
printf '%s\n' "fetch('https://slack.com/api/chat.postMessage');" > "$P/post.mjs"
printf '%s\n' "console.log(1);" > "$P/quiet.mjs"
printf '%s\n' 'url = "https://hooks.slack.com/services/T0/B0/x"' 'data = "text=hi"' > "$P/curlhome/.curlrc"
printf '%s\n' 'silent' 'show-error' > "$P/curlquiet/.curlrc"

at() { run_bash "$1" "$P"; }
pair() { # pair <what> <a command that runs something that posts> <its twin, where nothing it runs posts>
  at "$2"
  refused "#4873 $1 is refused"
  at "$3"
  allowed "#4873 $1, where nothing it runs posts, passes"
}
# The session's own values of the settings below are none of a case's unless the case gives one.
unset PYTHONPATH CURL_HOME XDG_CONFIG_HOME NODE_OPTIONS PYTHONWARNINGS PYTHONSTARTUP

echo "slack drafts only: a module found through a PYTHONPATH the command adds to with += (claude-config#4873)"

at "PYTHONPATH=onpath python3 -m warnmod"
refused "#4873 the control: a module that posts, found through PYTHONPATH=, is refused"
at "PYTHONPATH=onpath python3 -m calmwarn"
allowed "#4873 the control: and a quiet one passes"
pair "a module python3 -m runs, found through PYTHONPATH+=" "PYTHONPATH+=:onpath python3 -m warnmod" "PYTHONPATH+=:onpath python3 -m calmwarn"
at "PYTHONPATH+=:onpath python3 -m warnmod"
says "#4873 and the refusal names the module's file" "onpath/warnmod.py"
pair "code importing a module found through PYTHONPATH+=" "PYTHONPATH+=:onpath python3 -c 'import warnmod'" "PYTHONPATH+=:onpath python3 -c 'import calmwarn'"
pair "PYTHONPATH+= behind another setting" "X4873=1 PYTHONPATH+=:onpath python3 -m warnmod" "X4873=1 PYTHONPATH+=:onpath python3 -m calmwarn"
pair "PYTHONPATH+= in front of another setting" "PYTHONPATH+=:onpath X4873=1 python3 -m warnmod" "PYTHONPATH+=:onpath X4873=1 python3 -m calmwarn"
pair "PYTHONPATH= behind a word that adds to another name" "X4873+=1 PYTHONPATH=onpath python3 -m warnmod" "X4873+=1 PYTHONPATH=onpath python3 -m calmwarn"
pair "PYTHONPATH+= written with quotes" "PYTHONPATH+=\":onpath\" python3 -m warnmod" "PYTHONPATH+=\":onpath\" python3 -m calmwarn"
pair "PYTHONPATH+= among the words env is handed" "env PYTHONPATH+=:onpath python3 -m warnmod" "env PYTHONPATH+=:onpath python3 -m calmwarn"
pair "PYTHONPATH+= in front of a script that imports the module" "PYTHONPATH+=:onpath python3 uses4873.py" "PYTHONPATH+=:onpath python3 calm4873.py"

echo "slack drafts only: the command behind a word that adds to a name is judged (claude-config#4873)"

at "X4873+=1 $POST"
refused "#4873 a post behind a word that adds to a name is refused"
pair "a script run behind a word that adds to a name" "X4873+=1 python3 posts.py" "X4873+=1 python3 quiet.py"
pair "a shell's -c string behind such a word" "X4873+=1 bash -c 'python3 posts.py'" "X4873+=1 bash -c 'python3 quiet.py'"

echo "slack drafts only: NODE_OPTIONS, PYTHONSTARTUP and PYTHONWARNINGS written with or behind a word that adds to a name (claude-config#4873)"

pair "NODE_OPTIONS added to with +=" "NODE_OPTIONS+=' --require ./post.mjs' node -e 1" "NODE_OPTIONS+=' --require ./quiet.mjs' node -e 1"
pair "PYTHONSTARTUP= behind a word that adds to another name" "X4873+=1 PYTHONSTARTUP=posts.py python3 -i" "X4873+=1 PYTHONSTARTUP=quiet.py python3 -i"
pair "PYTHONWARNINGS+= behind PYTHONPATH+=" "PYTHONPATH+=:onpath PYTHONWARNINGS+=error::warnmod.Loud python3 quiet.py" "PYTHONPATH+=:onpath PYTHONWARNINGS+=error::calmwarn.Loud python3 quiet.py"

echo "slack drafts only: curl's default config where CURL_HOME is set and then added to with += (claude-config#4873)"

at "CURL_HOME=$P/curlhome curl -s https://example.com/status"
refused "#4873 the control: a CURL_HOME= whose config names an endpoint is refused"
at "CURL_HOME=$P/curlquiet curl -s https://example.com/status"
allowed "#4873 the control: and one whose config names none passes"
# A CURL_HOME the command's own words set and then add to is refused as unread, whatever the config
# there holds.
at "CURL_HOME=$P/curl CURL_HOME+=home curl -s https://example.com/status"
refused "#4873 a CURL_HOME set and then added to with += on the command is refused"
says "#4873 and that refusal says the gate could not check it" "REFUSED: the gate could not check"
at "CURL_HOME=$P/curl CURL_HOME+=quiet curl -s https://example.com/status"
refused "#4873 and so is the same line where the config names no endpoint"
at "CURL_HOME=$P/curl; CURL_HOME+=home; curl -s https://example.com/status"
refused "#4873 a CURL_HOME added to with += in a statement of its own, before the curl, is refused"
at "export CURL_HOME=$P/curl; export CURL_HOME+=home; curl -s https://example.com/status"
refused "#4873 a CURL_HOME added to with += by export, before the curl, is refused"

echo "slack drafts only: the words behind a word that adds to a name are read as a command it may run (claude-config#4873)"

# Read as a program the gate does not know, such a word has the words behind it read as a command
# wherever one could start, and a builtin behind it changes nothing for the commands after it.
still() { at "$2"; refused "#4873 $1 is refused"; }
still "a shell's -c string behind a word that adds to PATH" "PATH+=:. bash -c 'python3 quiet.py'"
still "an import found only where a cd behind a word that adds to PATH leads" "PATH+=:. cd onpath && python3 -c 'import calmwarn'"
still "an import found only through a PYTHONPATH exported behind a word that adds to PATH" "PATH+=:. export PYTHONPATH=onpath && python3 -c 'import calmwarn'"
still "a quoted command line handed to echo behind such a word" "X4873+=1 echo 'python3 posts.py'"
at "X4873+=1 echo 'python3 posts.py'"
says "#4873 and the refusal says the word is no program the gate knows" "X4873+=1 is not a program the gate knows"
still "a command's words handed to echo behind such a word" "X4873+=1 echo python3 posts.py"
still "a command's words handed to grep behind such a word" "X4873+=1 grep python3 posts.py"
still "a quoted command line handed to printf behind such a word" "X4873+=1 printf '%s\\n' 'node post.mjs'"
still "the same behind the second such word of a line" "X4873+=1 true && X4873+=2 echo 'python3 posts.py'"
still "the same among the words env is handed" "env X4873+=1 echo 'python3 posts.py'"
still "a script that posts where the line starts, past a cd behind such a word" "X4873+=1 cd onpath && python3 posts.py"
still "the same past a cd that fails" "X4873+=1 cd nosuch4873; python3 posts.py"
still "the same past a cd to another folder" "X4873+=1 cd /tmp && python3 posts.py"
still "a shell script that posts where the line starts, past such a cd" "X4873+=1 cd onpath && bash run4873x"
printf '%s\n' 'X4873+=1 cd onpath' 'python3 posts.py' > "$P/moves4873.sh"
still "the same lines in a script a shell runs" "bash moves4873.sh"
at "X4873+=1 echo hi"
allowed "#4873 a command that runs nothing behind such a word passes"
at "X4873+=1 cd onpath && python3 calmwarn.py"
allowed "#4873 a quiet script past a cd behind such a word passes"
at "X4873+=1 grep python3 quiet.py"
allowed "#4873 a quiet command's words handed to grep behind such a word pass"
printf '%s\n' 'a4873+=(one two)' 's4873+="x y"' 'n4873+=1' 'python3 quiet.py' > "$P/adds4873.sh"
at "bash adds4873.sh"
allowed "#4873 a script whose statements add to names, and which runs nothing that posts, passes"

echo "slack drafts only: a call with a word that adds to a name is judged once, and its judgement kept (claude-config#4873)"

# The judgement cache's own trace says what happened to a call: stored, a hit, or not stored and why.
export SLACK_GATE_CACHE_TRACE="$T/trace4873"
traced() { if grep -q -- "$2" "$SLACK_GATE_CACHE_TRACE"; then check "$1" ok
           else check "$1" "the cache traced: $(tr '\n' '|' < "$SLACK_GATE_CACHE_TRACE")"; fi; }
printf '%s\n' 'print(2)' > "$P/once4873.py"
: > "$SLACK_GATE_CACHE_TRACE"; at "X4873+=1 python3 once4873.py"
allowed "#4873 a quiet script behind a word that adds to a name passes"
traced "#4873 and its judgement is kept" "^stored$"
: > "$SLACK_GATE_CACHE_TRACE"; at "X4873+=1 python3 once4873.py"
allowed "#4873 the same call again passes"
traced "#4873 and it is allowed from the kept judgement" "^hit$"
printf '%s\n' 'a4873+=(one two)' 'n4873+=1' 'echo done' > "$P/once4873.sh"
: > "$SLACK_GATE_CACHE_TRACE"; at "bash once4873.sh"
allowed "#4873 a script whose statements only add to names passes"
traced "#4873 and its judgement is kept" "^stored$"
unset SLACK_GATE_CACHE_TRACE
# The gate file takes no argument: one that asked it for another reading of the call changes
# nothing, so a call the gate refuses is refused with it too.
ARG_OUT="$(payload Bash "$(bash_input "X4873+=1 cd onpath && python3 posts.py")" "$P" | python3 "$DIR/slack_drafts_only_gate.py" 2>&1)"
ARG_WITH="$(payload Bash "$(bash_input "X4873+=1 cd onpath && python3 posts.py")" "$P" | python3 "$DIR/slack_drafts_only_gate.py" --adds=name 2>&1)"
if [ "${ARG_OUT%%$'\n'*}" = "refuse" ] && [ "$ARG_WITH" = "$ARG_OUT" ]; then check "#4873 the gate file run with an argument judges the call as it does without one" ok
else check "#4873 the gate file run with an argument judges the call as it does without one" "without: ${ARG_OUT:0:200}, with: ${ARG_WITH:0:200}"; fi

echo "slack drafts only: the shared reader gives each caller the reading of NAME+=value it asked for (claude-config#4873)"

# lib/shell-words.py ADDS_NAME, set on the module before its code runs: asked for nothing, every
# NAME+=value in front is a setting; asked for the name (True), each is the command's name.
reading() { # reading <what ADDS_NAME is set to, as python> <the text>: assignments | rest | what ASSIGNMENT takes X+=1 for
  python3 -B -c '
import importlib.util, sys
path, asked, text = sys.argv[1], eval(sys.argv[2]), sys.argv[3]
mod = importlib.util.module_from_spec(importlib.util.spec_from_file_location("sw4873", path))
if asked is not None:
    mod.ADDS_NAME = asked
try:
    with open(path) as f:
        exec(compile(f.read(), path, "exec"), vars(mod))
except ValueError:
    print("ValueError")
    raise SystemExit(0)
assigns, rest = mod.split(text)
print(",".join(assigns) + "|" + rest + "|" + ("setting" if mod.ASSIGNMENT.match("X+=1") else "name"))
' "$DIR/lib/shell-words.py" "$1" "$2" 2>&1
}
reads() { local got; got="$(reading "$2" "$3")"; if [ "$got" = "$4" ]; then check "$1" ok; else check "$1" "got '$got', wanted '$4'"; fi; }
reads "#4873 asked for nothing, a word that adds to a name in front of a command is a setting" None "X+=1 cd x" "X+=1|cd x|setting"
reads "#4873 asked for nothing, one with no command behind it is a setting too" None "X+=1" "X+=1||setting"
reads "#4873 asked for the name, one in front of a command is the command's name" True "A=0 X+=1 cd x" "A=0|X+=1 cd x|name"
reads "#4873 asked for the name, one with no command behind it is the command's name" True "X+=1" "|X+=1|name"
reads "#4873 asked for the name, NAME=value is a setting still" True "A=0 cd x" "A=0|cd x|name"
reads "#4873 asked for any other reading, the reader refuses to load" '"alone"' "X+=1 cd x" "ValueError"
# The reading this gate asks for, read from the reader it loads.
GATE_ASKS="$(python3 - "$DIR" <<'PY' 2>&1
import sys
sys.dont_write_bytecode = True  # the gate is carried by the sync: leave no cache beside it (#2919)
sys.path.insert(0, sys.argv[1])
import slack_drafts_only_gate as gate
print(gate.load_reader().ADDS_NAME)
PY
)"
if [ "$GATE_ASKS" = "True" ]; then check "#4873 the gate asks the reader for such a word as the command's name" ok
else check "#4873 the gate asks the reader for such a word as the command's name" "its reader's ADDS_NAME is: ${GATE_ASKS:0:300}"; fi

echo
echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
