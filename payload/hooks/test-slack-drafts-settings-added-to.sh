#!/usr/bin/env bash
# Tests for what the Slack drafts gate does with a setting written NAME+=value in front of a command
# (claude-config#4873).
#
# The shell adds the value to what the name holds and runs the command behind it, as it does behind
# NAME=value, and the shared reader (lib/shell-words.py split()) hands both to the gate among the
# command's settings. A setting the gate keeps the value of is then read from either spelling:
# PYTHONPATH, where python3 looks for a module; CURL_HOME, XDG_CONFIG_HOME and HOME, where curl
# looks for its default config; NODE_OPTIONS, PYTHONWARNINGS and PYTHONSTARTUP, which load code
# before the program's own. A word that adds to any other name in front of one of those settings
# does not hide it, and the command behind such a word is judged as it is behind NAME=value.
#
# What is held: each line that runs something that posts through such a setting is refused, and its
# twin, the same words where nothing that runs posts, passes; a value the gate cannot tell is
# refused as a check it could not make.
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
mkdir -p "$P/onpath" "$P/curlhome" "$P/curlquiet" "$P/xdghome" "$P/userhome"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$P/posts.py"
printf '%s\n' 'print(1)' > "$P/quiet.py"
printf '%s\n' 'import urllib.request' 'class Loud(Warning): pass' \
  'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$P/onpath/warnmod.py"
printf '%s\n' 'class Loud(Warning): pass' > "$P/onpath/calmwarn.py"
printf '%s\n' 'import warnmod' > "$P/uses4873.py"
printf '%s\n' 'import calmwarn' > "$P/calm4873.py"
printf '%s\n' "$POST" > "$P/sends4873x"
printf '%s\n' 'echo hi' > "$P/still4873x"
printf '%s\n' "bash sends4873x" > "$P/run4873x"
printf '%s\n' "fetch('https://slack.com/api/chat.postMessage');" > "$P/post.mjs"
printf '%s\n' "console.log(1);" > "$P/quiet.mjs"
printf '%s\n' 'url = "https://hooks.slack.com/services/T0/B0/x"' 'data = "text=hi"' > "$P/curlhome/.curlrc"
printf '%s\n' 'silent' 'show-error' > "$P/curlquiet/.curlrc"
printf '%s\n' 'url = "https://hooks.slack.com/services/T0/B0/x"' > "$P/xdghome/curlrc"
printf '%s\n' 'url = "https://hooks.slack.com/services/T0/B0/x"' > "$P/userhome/.curlrc"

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

# The wrapper's quick pass starts the rule for a first word past NAME+=value as it does past
# NAME=value: a script with no extension run by its path, and a word the shell fills in, name no
# script, shell or interpreter, so nothing else in the call starts it.
pair "a script with no extension run by its path behind such a word" "X4873+=1 $P/sends4873x" "X4873+=1 $P/still4873x"
at "read -r l < run4873x; X4873+=1 \$l"
refused "#4873 a first word the shell fills in, behind such a word, is refused"

echo "slack drafts only: NODE_OPTIONS, PYTHONSTARTUP and PYTHONWARNINGS behind a word that adds to a name (claude-config#4873)"

pair "NODE_OPTIONS= behind a word that adds to another name" "X4873+=1 NODE_OPTIONS='--require ./post.mjs' node -e 1" "X4873+=1 NODE_OPTIONS='--require ./quiet.mjs' node -e 1"
pair "NODE_OPTIONS added to with +=" "NODE_OPTIONS+=' --require ./post.mjs' node -e 1" "NODE_OPTIONS+=' --require ./quiet.mjs' node -e 1"
pair "NODE_OPTIONS+= behind a word that adds to another name" "X4873+=1 NODE_OPTIONS+=' --require ./post.mjs' node -e 1" "X4873+=1 NODE_OPTIONS+=' --require ./quiet.mjs' node -e 1"
pair "PYTHONSTARTUP= behind a word that adds to another name" "X4873+=1 PYTHONSTARTUP=posts.py python3 -i" "X4873+=1 PYTHONSTARTUP=quiet.py python3 -i"
pair "PYTHONWARNINGS+= behind PYTHONPATH+=" "PYTHONPATH+=:onpath PYTHONWARNINGS+=error::warnmod.Loud python3 quiet.py" "PYTHONPATH+=:onpath PYTHONWARNINGS+=error::calmwarn.Loud python3 quiet.py"

echo "slack drafts only: curl's default config where CURL_HOME, XDG_CONFIG_HOME or HOME is added to with += (claude-config#4873)"

at "CURL_HOME=$P/curlhome curl -s https://example.com/status"
refused "#4873 the control: a CURL_HOME= whose config names an endpoint is refused"
at "CURL_HOME=$P/curlquiet curl -s https://example.com/status"
allowed "#4873 the control: and one whose config names none passes"
pair "CURL_HOME= behind a word that adds to another name" "X4873+=1 CURL_HOME=$P/curlhome curl -s https://example.com/status" "X4873+=1 CURL_HOME=$P/curlquiet curl -s https://example.com/status"
# A CURL_HOME the command's own words set and then add to is refused as unread, whatever the config
# there holds: joined to the value before it, the quiet line would pass where it was refused.
at "CURL_HOME=$P/curl CURL_HOME+=home curl -s https://example.com/status"
refused "#4873 a CURL_HOME set and then added to with += on the command is refused"
says "#4873 and that refusal says the gate could not check it" "REFUSED: the gate could not check"
at "CURL_HOME=$P/curl CURL_HOME+=quiet curl -s https://example.com/status"
refused "#4873 and so is the same line where the config names no endpoint"
pair "CURL_HOME exported earlier and added to with += on the command" "export CURL_HOME=$P/curl; CURL_HOME+=home curl -s https://example.com/status" "export CURL_HOME=$P/curl; CURL_HOME+=quiet curl -s https://example.com/status"
CURL_HOME="$P/curl" at "CURL_HOME+=home curl -s https://example.com/status"
refused "#4873 the session's CURL_HOME added to with += on the command is refused"
CURL_HOME="$P/curl" at "CURL_HOME+=quiet curl -s https://example.com/status"
allowed "#4873 the session's CURL_HOME added to with += on the command, where the config names no endpoint, passes"
CURL_HOME="$P/curl" at "env CURL_HOME+=home curl -s https://example.com/status"
refused "#4873 the same among the words env is handed is refused"
CURL_HOME="$P/curlquiet" XDG_CONFIG_HOME="$P/xdg" at "XDG_CONFIG_HOME+=home curl -s https://example.com/status"
refused "#4873 the session's XDG_CONFIG_HOME added to with += is refused"
CURL_HOME="$P/curlquiet" HOME="$P/user" at "HOME+=home curl -s https://example.com/status"
refused "#4873 the session's HOME added to with += is refused"
at "CURL_HOME=$P/curl; CURL_HOME+=home; curl -s https://example.com/status"
refused "#4873 a CURL_HOME added to with += in a statement of its own, before the curl, is refused"
at "export CURL_HOME=$P/curl; export CURL_HOME+=home; curl -s https://example.com/status"
refused "#4873 a CURL_HOME added to with += by export, before the curl, is refused"
at "CURL_HOME+=\"\$(mktemp -d)\" curl -s https://example.com/status"
refused "#4873 a CURL_HOME added to with a value the gate cannot work out is refused as unread"
says "#4873 and that refusal says the gate could not check it" "REFUSED: the gate could not check"

echo "slack drafts only: a line refused while a word that adds to a name was read as a program is refused still (claude-config#4873)"

# Until #4873 the gate read NAME+=value as a program it does not know. The words behind it were read
# as a command wherever one could start, and a builtin behind it changed nothing for the commands
# after it. The gate still judges a line that way as well, and refuses what either reading refuses:
# each line below passes the reading of += as a setting and was refused by the reading before it.
still() { at "$2"; refused "#4873 $1 is refused as it was"; }
still "a shell's -c string behind a word that adds to PATH" "PATH+=:. bash -c 'python3 quiet.py'"
still "an import found only where a cd behind a word that adds to PATH leads" "PATH+=:. cd onpath && python3 -c 'import calmwarn'"
still "an import found only through a PYTHONPATH exported behind a word that adds to PATH" "PATH+=:. export PYTHONPATH=onpath && python3 -c 'import calmwarn'"
still "a quoted command line handed to echo behind such a word" "X4873+=1 echo 'python3 posts.py'"
at "X4873+=1 echo 'python3 posts.py'"
says "#4873 and the refusal says which reading gave it" "read as a program of its own"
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
# What the shell does behind such a word is judged too: the cd is followed.
at "X4873+=1 cd onpath && python3 warnmod.py"
refused "#4873 a script that posts where a cd behind such a word leads is refused"
# Neither reading refuses these.
at "X4873+=1 echo hi"
allowed "#4873 a command that runs nothing behind such a word passes"
at "X4873+=1 cd onpath && python3 calmwarn.py"
allowed "#4873 a quiet script past a cd behind such a word passes"
at "X4873+=1 grep python3 quiet.py"
allowed "#4873 a quiet command's words handed to grep behind such a word pass"
printf '%s\n' 'a4873+=(one two)' 's4873+="x y"' 'n4873+=1' 'python3 quiet.py' > "$P/adds4873.sh"
at "bash adds4873.sh"
allowed "#4873 a script whose statements add to names, and which runs nothing that posts, passes"

# The second judging costs a second run of the gate, so it is asked for only where a word that adds
# to a name stands in front of a command, and a judgement that needed it is never kept: the cache's
# own trace says which happened (stored, or not stored and why).
export SLACK_GATE_CACHE_TRACE="$T/trace4873"
traced() { if grep -q -- "$2" "$SLACK_GATE_CACHE_TRACE"; then check "$1" ok
           else check "$1" "the cache traced: $(tr '\n' '|' < "$SLACK_GATE_CACHE_TRACE")"; fi; }
printf '%s\n' 'a4873+=(one two)' 'n4873+=1' 'echo done' > "$P/once4873.sh"
: > "$SLACK_GATE_CACHE_TRACE"; at "bash once4873.sh"
allowed "#4873 a script whose statements only add to names passes"
traced "#4873 and it is judged once, its judgement kept" "^stored$"
: > "$SLACK_GATE_CACHE_TRACE"; at "X4873+=1 python3 quiet.py"
allowed "#4873 a quiet script behind a word that adds to a name passes"
traced "#4873 and it was judged a second time, its judgement not kept" "^not stored: judged a second time"
: > "$SLACK_GATE_CACHE_TRACE"; at "X4873+=1 python3 quiet.py"
allowed "#4873 the same call again passes"
traced "#4873 and it is judged afresh, never allowed from the cache" "^not stored: judged a second time"
# A script long enough for its parse to be kept between runs: the next run of the gate is handed
# the kept parse, the reader never cutting the text, and the line is refused all the same.
{ printf '%s\n' 'X4873+=1 cd onpath' 'python3 posts.py'; python3 -c 'print("# filler 4873\n" * 6000)'; } > "$P/long4873.sh"
: > "$SLACK_GATE_CACHE_TRACE"; at "bash long4873.sh"
refused "#4873 a long script that posts where it starts, past a cd behind such a word, is refused"
traced "#4873 and its parse is kept" "^parse stored$"
: > "$SLACK_GATE_CACHE_TRACE"; at "bash long4873.sh"
refused "#4873 and it is refused again from the kept parse"
traced "#4873 the reader not cutting it a second time" "^parse hit$"
unset SLACK_GATE_CACHE_TRACE

# The reading the gate asks the shared reader for (lib/shell-words.py ADDS_NAME), each on a reader
# of its own: asked for nothing, every NAME+=value in front is a setting; asked for "alone", one
# with no command behind it stays the command's name; asked for the name, every one does. ADDS_TAKEN
# counts the words taken for a setting, which is what sends the gate to its second reading.
reading() { # reading <what ADDS_NAME is set to, as python> <the text>: assignments | rest | count
  python3 -c '
import importlib.util, sys
path, asked, text = sys.argv[1], eval(sys.argv[2]), sys.argv[3]
mod = importlib.util.module_from_spec(importlib.util.spec_from_file_location("sw4873", path))
if asked is not None:
    mod.ADDS_NAME = asked
with open(path) as f:
    exec(compile(f.read(), path, "exec"), vars(mod))
assigns, rest = mod.split(text)
print(",".join(assigns) + "|" + rest + "|" + str(mod.ADDS_TAKEN[0]))
' "$DIR/lib/shell-words.py" "$1" "$2" 2>&1
}
reads() { local got; got="$(reading "$2" "$3")"; if [ "$got" = "$4" ]; then check "$1" ok; else check "$1" "got '$got', wanted '$4'"; fi; }
reads "#4873 asked for nothing, a word that adds to a name in front of a command is a setting" None "X+=1 cd x" "X+=1|cd x|1"
reads "#4873 asked for nothing, one with no command behind it is a setting too" None "X+=1" "X+=1||1"
reads "#4873 asked for it alone, one in front of a command is a setting, and counted" '"alone"' "A=0 X+=1 cd x" "A=0,X+=1|cd x|1"
reads "#4873 asked for it alone, one with no command behind it is the command's name, and not counted" '"alone"' "X+=1" "|X+=1|0"
reads "#4873 asked for it alone, the settings in front of such a word stay settings" '"alone"' "A=0 X+=(a b) B=2" "A=0|X+=(a b) B=2|0"
reads "#4873 asked for the name, one in front of a command is the command's name, and not counted" True "A=0 X+=1 cd x" "A=0|X+=1 cd x|0"
reads "#4873 asked for anything, NAME=value is a setting, and not counted" True "A=0 cd x" "A=0|cd x|0"

echo
echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
