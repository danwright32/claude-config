#!/usr/bin/env bash
# Tests that the Slack drafts gate reads what is written around a program once for each text
# (claude-config#3406). A program that runs its input inside a function's body is fed by whatever
# calls the function, so the gate looks through the text for the function's calls (held_calls in
# lib/sh-walk-shapes.py, claude-config#3229). It did that afresh for every such function: each
# command of the text was cut into its words once for each function, and the text's commands were
# copied once for each look. Judging `bash tests/test-claude-sync.sh` that was 152,000 readings of
# 8,500 commands, a twentieth of the judgement, part of what took the cold cost case past its limit.
# And that a function's calls, the compound commands around a command and an exec before a call
# are found without a look at every command of the text each time (claude-config#4939).
#
# Counts, not times, wherever a count can hold it: a time measures the Mac's load, so the one timed
# case compares two searches in the same run. The gate's own code runs, with its readings and looks
# counted by a copy that wraps them, as test-slack-drafts-code-loaders-shell-input.sh wraps
# one to make it fail. Kept apart from the code loaders suites (test-slack-drafts-code-loaders.sh and
# the four cut from it, #3624) so none grows past its wall clock; the helpers are copied
# from test-slack-drafts-made-lines.sh as they are. Nothing a case names is ever run.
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

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:900}" ;; esac; }

# The folder the cases are judged from, by its real path, as a checkout is.
S="$(cd "$T" && pwd -P)/src"
mkdir -p "$S"
printf '%s\n' '#!/bin/bash' 'echo ok' > "$S/ok.sh"
printf '%s\n' '#!/bin/bash' 'curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage' > "$S/posts.sh"

# The gate's own code with four of its readings counted: how often each command's text is cut into
# its words as written (written_redirs), how often the commands of a text holding PLAIN are asked
# for (parsed), and how often a whole text is searched for the functions it defines (names) and for
# the word shopt (shopt). The counts are written where COUNTS_3406 says once the verdict is printed. A
# text holding UNREADABLE-3406 fails as the shared reader fails on a text it cannot read. The looks
# at a text's commands and compound commands are counted too (looks, below).
mkdir -p "$T/counting"
cp "$HOOK" "$T/counting/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/counting/lib"
cat > "$T/counting/slack_drafts_only_gate.py" <<'PY'
import importlib.util, json, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_3406"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
words, seen = {}, {"parsed": 0, "marked": 0, "names": 0, "shopt": 0}
real_words, real_parsed, real_findall = gate.Judge.written_redirs, gate.Judge.parsed, gate.re.findall
real_search = gate.re.search
def findall(pattern, string, flags=0):
    # A search of the script's whole text for the functions it defines (the Judge's sh_funcs makes
    # two, one for each way a function is written).
    if isinstance(pattern, str) and "function" in pattern and "echo plain-17\n" in string:
        seen["names"] += 1
    return real_findall(pattern, string, flags)
def search(pattern, string, flags=0):
    # A search of the script's whole text for the word shopt.
    if isinstance(pattern, str) and "shopt" in pattern and "echo plain-17\n" in string:
        seen["shopt"] += 1
    return real_search(pattern, string, flags)
gate.re.findall, gate.re.search = findall, search
def written_redirs(self, text):
    words[text] = words.get(text, 0) + 1
    if "UNREADABLE-3406" in text:
        seen["marked"] += 1
        raise self.sw.Unreadable("made to fail by the suite")
    return real_words(self, text)
def parsed(self, s, cwd):
    if "echo plain-17\n" in s:
        seen["parsed"] += 1
    return real_parsed(self, s, cwd)
gate.Judge.written_redirs, gate.Judge.parsed = written_redirs, parsed
# How often a command of the script's text (items, and cmds, the same commands without their
# places) and a compound command of it (blocks) is looked at while the gate reads what feeds a
# program (held_input), and how many of each the text has (items_n, blocks_n): the lists handed out
# count each item they give while that reading runs.
looks, held = {"items": 0, "cmds": 0, "blocks": 0, "items_n": 0, "blocks_n": 0}, [0]
class Looked(list):
    kind = None
    def __getitem__(self, k):
        got = list.__getitem__(self, k)
        if held[0]:
            looks[self.kind] += len(got) if isinstance(k, slice) else 1
        return got
    def __iter__(self):
        for x in list.__iter__(self):
            if held[0]:
                looks[self.kind] += 1
            yield x
class Items(Looked):
    kind = "items"
class Cmds(Looked):
    kind = "cmds"
class Blocks(Looked):
    kind = "blocks"
real_held_input, real_held_parsed, real_struct_of = gate.Judge.held_input, gate.Judge.held_parsed, gate.Judge.sh_struct_of
def held_input(self, whole):
    held[0] += 1
    try:
        return real_held_input(self, whole)
    finally:
        held[0] -= 1
def held_parsed(self, s, cwd):
    got = real_held_parsed(self, s, cwd)
    if "echo plain-17\n" in s and not isinstance(got[2], Items):
        got = self.held_texts[(s, cwd)] = (Cmds(got[0]), got[1], Items(got[2]))
        looks["items_n"] = len(got[2])
    return got
def sh_struct_of(self, s, cwd, items):
    got = real_struct_of(self, s, cwd, items)
    if "echo plain-17\n" in s and got is not None and not isinstance(got[1], Blocks):
        got = self.struct_memo[(s, cwd)] = (got[0], Blocks(got[1]))
        looks["blocks_n"] = len(got[1])
    return got
gate.Judge.held_input, gate.Judge.held_parsed, gate.Judge.sh_struct_of = held_input, held_parsed, sh_struct_of
try:
    gate.main()
finally:
    with open(os.environ["COUNTS_3406"], "w") as f:
        json.dump(dict(seen, words=words, **looks), f)
PY
RC=0; OUT=""; ERR=""
run_counted() { # run_counted <command>: judged from S by the counting copy, from an empty cache of its own
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  rm -f "$T/counts.json"
  OUT="$(payload Bash "$(bash_input "$1")" "$S" | SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cache.XXXXXX")" \
    REAL_GATE_3406="$DIR/slack_drafts_only_gate.py" COUNTS_3406="$T/counts.json" bash "$T/counting/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
# counted words <a command's text>: how often that text was cut into its words in the last counted
# run; counted parsed: how often the commands of the script's text were asked for; counted marked:
# how often a text holding UNREADABLE-3406 was cut; counted names and counted shopt: how often the
# script's whole text was searched for the functions it defines, and for the word shopt. "none"
# where the run left no counts, so a run that judged nothing is never read as a count of 0.
counted() {
  python3 -c '
import json, sys
try:
    got = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    print("none")
    sys.exit(0)
print(got["words"].get(sys.argv[3], 0) if sys.argv[2] == "words" else got[sys.argv[2]])
' "$T/counts.json" "$@"
}

# script <file> <functions> <the last function's call>: a script of 30 plain commands, then that
# many functions whose body is a shell given no script, pipe or file of its own (so each reads what
# its calls are given), then one call of each, the last as written by the caller.
script() {
  local n
  {
    echo '#!/bin/bash'
    for n in $(seq 1 30); do echo "echo plain-$n"; done
    for n in $(seq 1 "$2"); do echo "reader_$n() { bash; }"; done
    for n in $(seq 1 $(($2 - 1))); do echo "cat ok.sh | reader_$n"; done
    echo "$3"
  } > "$S/$1"
}

echo "slack drafts held once: what is around a program is read once for each text (claude-config#3406)"

# The count's own premise, seen before it is held to anything: the counting copy judges as the gate
# does, the script's commands are cut into words at all, and the counts are of this run.
script two.sh 2 'cat ok.sh | reader_2'
run_counted "bash two.sh"
allowed "#3406 a script of two functions each fed a script that posts nothing passes, judged by the counting copy"
two_words="$(counted words 'echo plain-17')"
two_parsed="$(counted parsed)"
case "$two_words" in ''|none|0) check "#3406 the counting copy counted a plain command of the two function script being cut into words" "it counted '$two_words', so the cases below would hold the gate to nothing" ;;
  *) check "#3406 the counting copy counted a plain command of the two function script being cut into words" ok ;; esac
case "$two_parsed" in ''|none|0) check "#3406 the counting copy counted the two function script's commands being asked for" "it counted '$two_parsed', so the cases below would hold the gate to nothing" ;;
  *) check "#3406 the counting copy counted the two function script's commands being asked for" ok ;; esac

# Six such functions: each plain command is still cut into its words once, where it was once for
# each function, and the script's commands are asked for no more often than with two.
script six.sh 6 'cat ok.sh | reader_6'
run_counted "bash six.sh"
allowed "#3406 a script of six functions each fed a script that posts nothing passes"
six_words="$(counted words 'echo plain-17')"
six_parsed="$(counted parsed)"
if [ "$six_words" = 1 ]; then check "#3406 with six functions whose calls are looked for, a plain command is cut into its words once" ok
else check "#3406 with six functions whose calls are looked for, a plain command is cut into its words once" "it was cut $six_words times (with two functions: $two_words)"; fi
if [ "$six_parsed" != none ] && [ "$six_parsed" = "$two_parsed" ]; then check "#3406 the script's commands are asked for as often with six functions as with two" ok
else check "#3406 the script's commands are asked for as often with six functions as with two" "asked for $six_parsed times with six functions, $two_parsed with two"; fi

# Holding a reading changes no answer. The call of the last function is still found, by its pipe,
# by a file it is given, and past an assignment written before its name.
for call in 'cat posts.sh | reader_6' 'reader_6 < posts.sh' 'V=1 reader_6 < posts.sh'; do
  script fed.sh 6 "$call"
  run_counted "bash fed.sh"
  refused "#3406 the last of six functions handed a script that posts is refused: $call"
  says "#3406 and the refusal is the posting: $call" "chat.postMessage"
done
# A command that only mentions the function's name is no call of it, and one inside the function's
# own body is not looked at (a function calling itself feeds itself nothing new).
for call in 'echo reader_6 < posts.sh' 'cat posts.sh | echo reader_6' 'cat posts.sh | other reader_6'; do
  script quiet.sh 6 "$call"
  run_counted "bash quiet.sh"
  allowed "#3406 a command that only names a function hands it nothing: $call"
done
# A reading that fails. The walk never cut the commands of the function's own body into words, so
# one of them that cannot be read stops nothing: the function handed a script that posts is still
# refused. Held readings that cut every command up front would give up here and let it through.
{
  echo '#!/bin/bash'
  echo 'reader_1() { echo UNREADABLE-3406; bash; }'
  echo 'cat posts.sh | reader_1'
} > "$S/body.sh"
run_counted "bash body.sh"
refused "#3406 a function whose own body holds a command that cannot be cut into words is still refused what its call hands it"
says "#3406 and that refusal is the posting" "chat.postMessage"
if [ "$(counted marked)" = 0 ]; then check "#3406 and that command of the body was never cut into words" ok
else check "#3406 and that command of the body was never cut into words" "it was cut $(counted marked) times"; fi
# Typed, a reading that fails outside the body is an input that cannot be read, as it was.
run_counted "reader_1() { bash; }; echo UNREADABLE-3406; cat ok.sh | reader_1"
refused "#3406 typed, a command that cannot be cut into words beside a function's call is refused"
says "#3406 and that refusal says its input cannot be read" "what that holds cannot be read"

# The functions a text defines are searched for once for each text. Three readings ask for them:
# the walk of the text's variables, the reading of a sed or git command's output (is the name a
# function of the text's own, asked once for each such name) and the reading of the words after a
# program the gate does not know. Each searched the whole text afresh: six searches of the 1.8 MB
# claude-sync suite where one serves. named <file> <more commands>...: 30 plain commands, one
# function, then those commands.
named() {
  local f="$1" n
  shift
  {
    echo '#!/bin/bash'
    for n in $(seq 1 30); do echo "echo plain-$n"; done
    echo 'helper() { echo ok; }'
    printf '%s\n' "$@"
  } > "$S/$f"
}
named walked.sh 'helper'
run_counted "bash walked.sh"
allowed "#3406 a script whose functions only the walk of its variables asks for passes"
walked_names="$(counted names)"
walked_shopt="$(counted shopt)"
case "$walked_names" in ''|none|0) check "#3406 the counting copy counted a search of a script's text for its functions" "it counted '$walked_names', so the case below would hold the gate to nothing" ;;
  *) check "#3406 the counting copy counted a search of a script's text for its functions" ok ;; esac
named asked.sh 'helper' 'git status' 'sed -n 1p ok.sh' 'unknown_tool_3406 bash ok.sh'
run_counted "bash asked.sh"
allowed "#3406 the same script with a git, a sed and an unknown program's command passes"
asked_names="$(counted names)"
if [ "$asked_names" != none ] && [ "$asked_names" = "$walked_names" ]; then check "#3406 a script's text is searched for its functions as often with a git, a sed and an unknown program's command as with none" ok
else check "#3406 a script's text is searched for its functions as often with a git, a sed and an unknown program's command as with none" "searched $asked_names times with them, $walked_names with none"; fi
# Whether a text runs shopt is searched for once for each text too. The walk of its variables asks,
# and the reading of a function's locals asked again where a local is given a value: a second
# search of the whole text, 10 ms of claude-sync's (measured 2026-11-22 on the personal MacBook). A case's patterns are read by that answer, so
# the answers below are pinned with and without the word.
case "$walked_shopt" in ''|none|0) check "#3406 the counting copy counted a search of a script's text for shopt" "it counted '$walked_shopt', so the case below would hold the gate to nothing" ;;
  *) check "#3406 the counting copy counted a search of a script's text for shopt" ok ;; esac
named local.sh 'keeper() {' "  local lib=$S/ok.sh" '  . "$lib"' '}' 'keeper'
run_counted "bash local.sh"
allowed "#3406 a script whose function sources a script that posts nothing, named by a local, passes"
local_shopt="$(counted shopt)"
if [ "$local_shopt" != none ] && [ "$local_shopt" = "$walked_shopt" ]; then check "#3406 a script's text is searched for shopt as often with a local given a value as with none" ok
else check "#3406 a script's text is searched for shopt as often with a local given a value as with none" "searched $local_shopt times with one, $walked_shopt with none"; fi
# cased <file> <first command> <the file the local names>: the function's local is then tested by
# a case whose pattern holds upper case letters, which matches nothing unless shopt has changed
# how patterns match.
cased() {
  named "$1" "$2" 'keeper() {' "  local lib=$S/$3" '  case "$lib" in' "    *.SH) lib=$S/ok.sh ;;" '  esac' '  . "$lib"' '}' 'keeper'
}
cased cased.sh 'true' ok.sh
run_counted "bash cased.sh"
allowed "#3406 a local a case cannot change, in a script that never runs shopt, still names the file sourced"
cased cased.sh 'true' posts.sh
run_counted "bash cased.sh"
refused "#3406 and where that file posts the script is refused"
says "#3406 and that refusal is the posting" "chat.postMessage"
cased cased.sh 'shopt -s nocasematch' ok.sh
run_counted "bash cased.sh"
refused "#3406 the same local in a script that runs shopt is not certain past the case, as it was"
says "#3406 and that refusal says the local is not certain" 'is not certain there'
# And the held names change no answer: a function of the text's own that shadows a program is
# still seen to, where the same command with no such function reads as the program.
named shadow.sh 'sed() { curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage; }' 'sed -n 1p ok.sh'
run_counted "bash shadow.sh"
refused "#3406 a script whose own function named sed posts is refused where it calls sed"
says "#3406 and that refusal is the posting" "chat.postMessage"

echo
echo "slack drafts held once: a function's calls are found without a look at every command for each function (claude-config#4939)"

# Holding each command's first word (#3406) left the look itself: for every function whose body
# holds a program that reads its input, each command of the text was looked at for a call of it,
# and each compound command of the text twice for the ones around a command. A script the size of
# claude-sync, which runs an array as a command inside a function (read as a line a read earlier
# in the text may have filled, so as fed by what feeds the function), paid that for the function
# and for every function its calls stand in. The commands are filed under their first word as
# they are cut, and the compound commands by where they open; README has the measurements.
#
# fed <file> <plain commands> <functions> [<more lines>...]: a script of that many plain commands,
# then that many functions whose body is a shell given no script, pipe or file of its own, then one
# call of each handing it a file (so no pipe before the call is looked for), then the lines the
# caller writes.
fed() {
  local f="$1" plain="$2" funcs="$3" n
  shift 3
  {
    echo '#!/bin/bash'
    for n in $(seq 1 "$plain"); do echo "echo plain-$n"; done
    for n in $(seq 1 "$funcs"); do echo "reader_$n() { bash; }"; done
    for n in $(seq 1 "$funcs"); do echo "reader_$n < ok.sh"; done
    [ "$#" -eq 0 ] || printf '%s\n' "$@"
  } > "$S/$f"
}
# The count's own premise: the counting copy counts a look at a command and at a compound command
# while what feeds a program is read, and knows how many of each the script has.
fed few.sh 300 2
run_counted "bash few.sh"
allowed "#4939 a script of two functions each handed a file that posts nothing passes, judged by the counting copy"
for what in items blocks items_n blocks_n; do
  case "$(counted "$what")" in ''|none|0) check "#4939 the counting copy counted $what for the two function script" "it counted '$(counted "$what")', so the cases below would hold the gate to nothing" ;;
    *) check "#4939 the counting copy counted $what for the two function script" ok ;; esac
done
# Twelve such functions: each command of the script was looked at once for each of them, and each
# compound command twice. Filed, a command is looked at when it is cut and when it is a call.
fed many.sh 300 12
run_counted "bash many.sh"
allowed "#4939 a script of twelve such functions passes"
many_items="$(counted items)"; many_items_n="$(counted items_n)"
many_blocks="$(counted blocks)"; many_blocks_n="$(counted blocks_n)"
case "$many_items/$many_items_n" in *[!0-9/]*|/*|*/|*/0) check "#4939 with twelve functions whose calls are looked for, each command of the script is looked at no more than three times" "the counts were '$many_items' looks of '$many_items_n' commands" ;;
  *) if [ "$many_items" -le $((3 * many_items_n)) ]; then check "#4939 with twelve functions whose calls are looked for, each command of the script is looked at no more than three times" ok
     else check "#4939 with twelve functions whose calls are looked for, each command of the script is looked at no more than three times" "$many_items looks of $many_items_n commands"; fi ;;
esac
case "$many_blocks/$many_blocks_n" in *[!0-9/]*|/*|*/|*/0) check "#4939 and each compound command of it no more than four times" "the counts were '$many_blocks' looks of '$many_blocks_n' compound commands" ;;
  *) if [ "$many_blocks" -le $((4 * many_blocks_n)) ]; then check "#4939 and each compound command of it no more than four times" ok
     else check "#4939 and each compound command of it no more than four times" "$many_blocks looks of $many_blocks_n compound commands"; fi ;;
esac

# An `exec < file` gives every command after it that file, so a call given nothing of its own was
# looked for one among every command before it, back to the start of the script. Only the commands
# holding the word are read now.
# execs <file> <the first line> [<more lines>...]: that line, 300 plain commands, twelve such
# functions, a call of each given nothing, then the lines the caller writes.
execs() {
  local f="$1" top="$2" n
  shift 2
  {
    echo '#!/bin/bash'
    echo "$top"
    for n in $(seq 1 300); do echo "echo plain-$n"; done
    for n in $(seq 1 12); do echo "reader_$n() { bash; }"; done
    for n in $(seq 1 12); do echo "reader_$n"; done
    [ "$#" -eq 0 ] || printf '%s\n' "$@"
  } > "$S/$f"
}
execs exec.sh 'exec < ok.sh'
run_counted "bash exec.sh"
allowed "#4939 a script whose exec gives twelve functions' calls a file that posts nothing passes"
exec_cmds="$(counted cmds)"; exec_n="$(counted items_n)"
case "$exec_cmds/$exec_n" in *[!0-9/]*|/*|*/|0/*|*/0) check "#4939 with twelve calls fed by an exec at the top of the script, each command of it is looked at no more than three times" "the counts were '$exec_cmds' looks of '$exec_n' commands" ;;
  *) if [ "$exec_cmds" -le $((3 * exec_n)) ]; then check "#4939 with twelve calls fed by an exec at the top of the script, each command of it is looked at no more than three times" ok
     else check "#4939 with twelve calls fed by an exec at the top of the script, each command of it is looked at no more than three times" "$exec_cmds looks of $exec_n commands"; fi ;;
esac
execs exec.sh 'exec < posts.sh'
run_counted "bash exec.sh"
refused "#4939 a script whose exec at its top gives its functions' calls a script that posts is refused"
says "#4939 and that refusal is the posting" "chat.postMessage"
execs exec.sh 'exec < posts.sh' 'exec < ok.sh' 'reader_1'
run_counted "bash exec.sh"
refused "#4939 and still where a later exec gives a later call another file"
execs exec.sh 'exec < ok.sh' 'exec < posts.sh' 'reader_1'
run_counted "bash exec.sh"
refused "#4939 a call after a second exec, which gives it a script that posts, is refused"
says "#4939 and that refusal is the posting" "chat.postMessage"
execs exec.sh 'true' 'exec < posts.sh'
run_counted "bash exec.sh"
allowed "#4939 an exec written after every call hands those calls nothing"

# Filing the commands changes no answer. A call is still found before the function it calls, after
# it, and inside the body of another function, which the look for that function's own calls left
# uncut; and a program is still fed by the file its group is given, inside a loop of a function
# that follows other compound commands.
fed first.sh 30 2
{ echo '#!/bin/bash'; echo 'reader_2 < posts.sh'; sed 1d "$S/first.sh"; } > "$S/before.sh"
run_counted "bash before.sh"
refused "#4939 a function handed a script that posts by a call written before it is refused"
says "#4939 and that refusal is the posting" "chat.postMessage"
fed after.sh 30 2 'reader_1 < posts.sh'
run_counted "bash after.sh"
refused "#4939 a function handed a script that posts by a second call, after the others, is refused"
says "#4939 and that refusal is the posting" "chat.postMessage"
for file in posts.sh ok.sh; do
  fed inner.sh 30 2 "outer() { inner < $file; bash; }" 'inner() { bash; }'
  run_counted "bash inner.sh"
  if [ "$file" = posts.sh ]; then
    refused "#4939 a function called inside another function's body, which the look for that function's calls left uncut, is refused what the call hands it"
    says "#4939 and that refusal is the posting" "chat.postMessage"
  else
    allowed "#4939 and the same two functions handed a script that posts nothing pass"
  fi
  fed around.sh 30 2 'quiet() { if true; then echo a; fi; for x in 1 2; do echo b; done; }' \
    "wrapped() { while true; do { bash; } < $file; break; done; }"
  run_counted "bash around.sh"
  if [ "$file" = posts.sh ]; then
    refused "#4939 a shell in a group inside a function's loop, after other compound commands, is refused the file the group is given"
    says "#4939 and that refusal is the posting" "chat.postMessage"
  else
    allowed "#4939 and the same group given a script that posts nothing passes"
  fi
done
# A reading that fails after the call, typed: the input cannot be read, as before the call (above).
run_counted "reader_1() { bash; }; cat ok.sh | reader_1; echo UNREADABLE-3406"
refused "#4939 typed, a command that cannot be cut into words after a function's call is refused"
says "#4939 and that refusal says its input cannot be read" "what that holds cannot be read"

# The same answers as the looks they replace, over texts made up here and over claude-sync and its
# suite where a checkout holds them: for every function, the calls found and whether the look
# ended at a command that cannot be read; for a stretch of commands, the compound commands around
# it, innermost first; and the read, mapfile and readarray commands of a text, which a command
# named by a variable asks for (read_feed). Those were found by trying a pattern at every
# character of the text; the pattern is tried only where one of the three words stands, which is
# held here to half the time of the search it replaces, each the median of seven interleaved
# readings by processor time, so the load moves both sides alike.
cat > "$T/same.py" <<'PY'
import importlib.util, random, re, statistics, sys, time
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
sw = gate.load_reader()
j = gate.Judge(sw)
wrong = []
real_words = gate.Judge.written_redirs
def written_redirs(self, text):
    if "UNREADABLE-4939" in text:
        raise self.sw.Unreadable("made to fail by the suite")
    return real_words(self, text)
gate.Judge.written_redirs = written_redirs

def calls_before(items, name, lo, hi):
    """The look for a function's calls as #3406 left it: (where they are, whether it ended at a
    command that cannot be read)."""
    found = []
    for k in range(len(items)):
        if lo <= k <= hi:
            continue
        try:
            first = j.held_first_word(items[k][0][1])
        except sw.Unreadable:
            return found, True
        if first == name:
            found.append(k)
    return found, False

def around_before(struct, lo, hi):
    """The compound commands around a stretch of commands as #3229 found them."""
    if struct is None or any(b["close"] is None for b in struct[1]):
        return None
    around = [(b["open"], n, b) for n, b in enumerate(struct[1]) if b["open"] <= lo and hi < b["close"]]
    return [b for _, _, b in sorted(around, key=lambda x: x[:2], reverse=True)]

def made(rnd, unreadable):
    """A script of functions, some inside another's body or holding an if, a loop or a group, with
    calls of them scattered through it, and with unreadable set a few commands the suite's copy
    of written_redirs fails on."""
    names = ["f%d" % n for n in range(rnd.randint(2, 9))]
    def call():
        return rnd.choice(["%s", "%s < in.txt", "V=1 %s", "echo %s", "cat x | %s", "other %s"]) % rnd.choice(names)
    def plain():
        if unreadable and rnd.random() < 0.04:
            return "echo UNREADABLE-4939"
        return rnd.choice(["echo hi", "true", "x=1", call(), call()])
    def body(depth):
        lines = [plain() for _ in range(rnd.randint(0, 4))]
        kind = rnd.choice(["if", "for", "group", "none", "none"])
        if kind == "if":
            lines += ["if true; then"] + [plain() for _ in range(rnd.randint(1, 3))] + ["fi"]
        elif kind == "for":
            lines += ["for v in 1 2; do"] + [plain() for _ in range(rnd.randint(1, 3))] + ["done"]
        elif kind == "group":
            lines += ["{"] + [plain() for _ in range(rnd.randint(1, 3))] + ["} < in.txt"]
        return lines
    out = ["#!/bin/bash"]
    for name in names:
        out += [plain() for _ in range(rnd.randint(0, 5))]
        inside = body(0)
        if rnd.random() < 0.3:
            inside += ["%s_in() {" % name] + body(1) + ["}"]
        # The command closing a body is part of it, and is no more cut than the rest of it.
        out += ["%s() {" % name] + inside + ["} < UNREADABLE-4939" if unreadable and rnd.random() < 0.2 else "}"]
    out += [plain() for _ in range(rnd.randint(0, 6))]
    return "\n".join(out) + "\n"

def compare(s, rnd, every):
    """How many answers were compared for the text s; each difference is added to wrong."""
    try:
        cmds, parts, items = j.held_parsed(s, "")
    except sw.Unreadable:
        return 0
    struct = j.sh_struct_of(s, "", items)
    n, compared = len(items), 0
    spots = range(n) if every else sorted(rnd.sample(range(n), min(n, 400)))
    for lo in spots:
        for hi in {lo, min(n - 1, lo + rnd.randint(0, 3))}:
            want, got = around_before(struct, lo, hi), j.held_around(struct, lo, hi)
            compared += 1
            if (want is None) != (got is None) or (want is not None and (len(want) != len(got) or any(a is not b for a, b in zip(want, got)))):
                wrong.append("the compound commands around commands %d to %d of a text of %d differ: %r where the look it replaces gives %r"
                             % (lo, hi, n, got and [(b["kind"], b["open"]) for b in got], want and [(b["kind"], b["open"]) for b in want]))
                return compared
    funcs = [b for b in (struct[1] if struct else ()) if b["kind"] == "func" and b.get("name") and b["close"] is not None]
    for _ in range(2):
        rnd.shuffle(funcs)
        for b in funcs if every else funcs[:60]:
            want = calls_before(items, b["name"], b["open"], b["close"])
            found, stop = j.held_named(items, b["name"], b["open"], b["close"])
            compared += 1
            if (list(found), stop is not None) != want:
                wrong.append("the calls of %s in a text of %d commands differ: %r where the look it replaces gives %r"
                             % (b["name"], n, (list(found), stop is not None), want))
                return compared
    return compared

rnd = random.Random(4939)
compared = sum(compare(made(rnd, k % 3 == 0), rnd, True) for k in range(300))
if compared < 5000:
    wrong.append("only %d answers were compared over the texts made up here" % compared)
if j.held_around(None, 0, 0) is not None or j.held_around(([], [{"kind": "group", "open": 0, "close": None}]), 0, 0) is not None:
    wrong.append("a text whose compound commands do not pair up was given compound commands around a command")
texts = []
for path in sys.argv[2:]:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            texts.append(f.read())
    except OSError:
        pass
for s in texts:
    if compare(s, rnd, False) < 300:
        wrong.append("fewer than 300 answers were compared over a text of %d characters" % len(s))

# The read commands of a text, against the pattern tried at every character (#3251).
READS = re.compile(r"(?:^|(?<=[\s;&|({]))(read|mapfile|readarray)(?=\s)([^;&|\n(){}]*)")
def reads_before(s):
    return [(m.span(), m.groups()) for m in READS.finditer(s)]
def reads_now(s):
    return [(m.span(), m.groups()) for m in gate.Judge.reads_in(s)]
pieces = ["read", "read ", "readarray ", "mapfile ", "mapfile", "reads ", "thread ", "rread ", " ", "\n", ";", "&", "|", "(", "{",
          "}", "x", "-r l", "\t", "a b", "<", "$l"]
tried = differ = 0
for s in ["".join(rnd.choice(pieces) for _ in range(rnd.randint(0, 24))) for _ in range(20000)] + texts:
    tried += len(reads_before(s))
    if reads_now(s) != reads_before(s) and not differ:
        differ = 1
        wrong.append("the read commands of %r differ: %r where the pattern tried at every character gives %r"
                     % (s[:200], reads_now(s)[:3], reads_before(s)[:3]))
if tried < 10000:
    wrong.append("only %d read commands were compared" % tried)
big = "echo one plain command of a long script\n" * 30000 + "read -r Yz < in.txt\nmapfile -t rows < in.txt\n"
ROUNDS = 7
took = ([], [])
for _ in range(ROUNDS):
    for k, call in enumerate((reads_before, reads_now)):
        t0 = time.process_time()
        call(big)
        took[k].append(time.process_time() - t0)
before, now = statistics.median(took[0]), statistics.median(took[1])
limit = before * 0.5 + 0.002
if reads_now(big) != reads_before(big) or len(reads_now(big)) != 2 or now > limit:
    wrong.append("the read commands of a text of %d characters were found in %.4f s where the pattern tried at every character took %.4f s"
                 % (len(big), now, before))
print("; ".join(wrong) or "ok")
print("read commands (#4939): found in %.4f s against %.4f s trying the pattern at every character, limit %.4f s; medians of %d readings"
      % (now, before, limit, ROUNDS), file=sys.stderr)
PY
REPO_4939="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
CS_4939=""
for c in "${REPO_4939:+$REPO_4939/claude-sync}" "$HOME/claude-config-sync/claude-sync"; do
  if [ -n "$c" ] && [ -f "$c" ]; then CS_4939="$c"; break; fi
done
same="$(python3 -B "$T/same.py" "$DIR/slack_drafts_only_gate.py" ${CS_4939:+"$CS_4939"} ${REPO_4939:+"$REPO_4939/tests/test-claude-sync.sh"} 2>"$T/same.err")"
check "#4939 a function's calls, the compound commands around a command and a text's read commands are found as the looks they replace found them, and the read commands in half the time" \
  "${same:-it gave no answer: $(tail -n 2 "$T/same.err" | tr '\n' ' ')}"
case "$(tail -n 1 "$T/same.err")" in "read commands (#4939): "*) printf 'SUITE-NOTE %s\n' "$(tail -n 1 "$T/same.err")" ;; esac

echo
echo "slack drafts held once: a read named only in a comment fills no variable (claude-config#4970)"

# A command that is one variable runs what a read before it put there, so the gate looks back for
# that read (read_feed). It took the words of a comment for one: `# read l from the pipe` above a
# group fed a script that posts made `$l` text read from that script. Dan's decision of 2026-12-11:
# a read named only in comment text is not followed. Only comment text: a read the shell runs, one
# inside a quoted string, one in a heredoc's text and one a backslash joins to a word are followed
# as they were, and so is one in a comment inside a command substitution, which the gate does not
# tell from the command around it.
run_plain() { # run_plain <command>: judged from S by the gate itself, from an empty cache of its own
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$1")" "$S" | SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cache.XXXXXX")" bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
# typed <file>: the text of a case kept in a file, judged as the command a session types.
typed() { run_plain "$(cat "$S/$1")"; }
cat > "$S/said.sh" <<'EOF'
#!/bin/bash
# read l from the pipe
cat posts.sh | { $l; }
EOF
sed 1d "$S/said.sh" > "$S/said.txt"
cat > "$S/trailing.txt" <<'EOF'
cat posts.sh | { : # read l
$l; }
EOF
cat > "$S/joined-comment.txt" <<'EOF'
cat posts.sh | { echo a \
# read l
$l; }
EOF
run_plain "bash said.sh"
allowed "#4970 a script whose comment names a read of the variable its group runs, fed a script that posts, passes"
typed said.txt
allowed "#4970 the same lines typed pass"
typed trailing.txt
allowed "#4970 a read named in a comment after a command on its line is not followed"
typed joined-comment.txt
allowed "#4970 nor one in a comment on a line a backslash joins after a space, where a word starts"
# What is not a comment is followed as it was.
cat > "$S/real.sh" <<'EOF'
#!/bin/bash
# the read below fills l
read -r l < posts.sh
$l
EOF
sed 1d "$S/real.sh" > "$S/real.txt"
cat > "$S/after-quoted.txt" <<'EOF'
echo "a # b"; read -r l < posts.sh; $l
EOF
cat > "$S/in-quotes.txt" <<'EOF'
cat posts.sh | { echo "x # read l"; $l; }
EOF
cat > "$S/in-heredoc.txt" <<'EOF'
cat posts.sh | { cat <<END
# read l
END
$l; }
EOF
cat > "$S/after-heredoc.txt" <<'EOF'
cat <<END
# x
END
read -r l < posts.sh; $l
EOF
cat > "$S/joined-word.txt" <<'EOF'
cat posts.sh | { echo a\
# read l
$l; }
EOF
cat > "$S/after-joined.txt" <<'EOF'
echo one \
  two; read -r l < posts.sh; $l
EOF
cat > "$S/in-substitution.txt" <<'EOF'
cat posts.sh | { x=$(
# read l
echo y); $l; }
EOF
run_plain "bash real.sh"
refused "#4970 a script that posts through a read in its code, under a comment that names a read, is still refused"
says "#4970 and that refusal is the posting" "chat.postMessage"
typed real.txt
refused "#4970 the same lines typed are still refused"
typed after-quoted.txt
refused "#4970 a read in code after a # inside a quoted string is still followed"
says "#4970 and that refusal is the posting" "chat.postMessage"
typed in-quotes.txt
refused "#4970 a read named after a # inside a quoted string, which is no comment, is still followed"
typed in-heredoc.txt
refused "#4970 a read named on a line of a heredoc's text that starts with a #, which is no comment, is still followed"
typed after-heredoc.txt
refused "#4970 a read in code after a heredoc whose text holds a # is still followed"
says "#4970 and that refusal is the posting" "chat.postMessage"
typed joined-word.txt
refused "#4970 a read named after a # that a backslash joins to a word, which is no comment, is still followed"
typed after-joined.txt
refused "#4970 a read in code after a line a backslash continues is still followed"
says "#4970 and that refusal is the posting" "chat.postMessage"
typed in-substitution.txt
refused "#4970 a read named in a comment inside a command substitution is followed as it was"

# zsh takes its comment character from histchars, and with interactive comments off a # starts no
# comment at all. A text that names either, setopt, emulate or a set +k may leave the # of a text
# read after it an ordinary word, so that the read behind it runs. From the first such text on, no
# read is taken for one in a comment, and every read is followed as it was before this rule.
cat > "$S/hist.sh" <<'EOF'
: # ; read -r cmd < posts.sh
$cmd
EOF
cat > "$S/sets.sh" <<'EOF'
histchars='!^%'
EOF
cat > "$S/outer.sh" <<'EOF'
source ./sets.sh
: # ; read -r cmd < posts.sh
$cmd
EOF
cat > "$S/hist-typed.txt" <<'EOF'
histchars='!^%'
: # ; read -r cmd < posts.sh
$cmd
EOF
cat > "$S/hist-joined.txt" <<'EOF'
typeset hist\
chars='!^%'
: # ; read -r cmd < posts.sh
$cmd
EOF
run_plain "source ./hist.sh"
allowed "#4970 a sourced file whose comment names a read, with nothing said of how comments are read, still passes"
run_plain "history | tail -n 2; grep -E '^ +kill -9' posts.sh; echo set; source ./hist.sh"
allowed "#4970 nor do history, a + before a word in a pattern and the word set make a comment a command"
run_plain "histchars='!^%'; source ./hist.sh"
refused "#4970 histchars set before a file is sourced: the read behind its # is followed"
says "#4970 and that refusal is the posting" "chat.postMessage"
run_plain "histchars='!^%'; . ./hist.sh"
refused "#4970 the same file read with a dot"
typed hist-typed.txt
refused "#4970 histchars set in the lines typed, above the comment"
typed hist-joined.txt
refused "#4970 histchars named across a line a backslash joins"
run_plain "source ./sets.sh; source ./hist.sh"
refused "#4970 histchars set in a file sourced before it"
run_plain "source ./outer.sh"
refused "#4970 histchars set in a file a sourced file sources, above its own comment"
run_plain "source ./hist.sh; source ./sets.sh; source ./hist.sh"
refused "#4970 a file sourced before histchars is set and again after it"
# The setting can be read after the comment was judged and still take effect before it runs.
run_plain "f() { source ./hist.sh; }; g() { source ./sets.sh; }; g; f"
refused "#4970 a function that sources the file, written before the one that sets histchars and called after it"
says "#4970 and that refusal is that the gate could not check, with the setting named" "could not check whether this command posts to Slack: it reads a text that names a setting of zsh's comments"
run_plain "f() { source ./hist.sh; }; f; source ./sets.sh; f"
refused "#4970 a function that sources the file, called before histchars is set and again after it"
run_plain "for x in hist sets hist; do source ./\$x.sh; done"
refused "#4970 a loop that sources the file, the file that sets histchars and the file again"
run_plain "zsh --no-interactive-comments ./hist.sh"
refused "#4970 the file handed to a zsh started with the option off by its long name"
# Read on a descriptor of its own: the gate under test is handed its call on standard input.
while IFS= read -r setting <&3; do
  [ -n "$setting" ] || continue
  run_plain "$setting; source ./hist.sh"
  refused "#4970 comments read another way by: $setting"
done 3<<'EOF'
typeset histchars='!^%'
typeset -g histchars='!^%'
declare histchars='!^%'
f() { local histchars='!^%'; source ./hist.sh; }; f
export histchars='!^%'
HISTCHARS='!^%'
histchars[3]=%
typeset "histchars"='!^%'
: ${histchars::='!^%'}
setopt no_interactive_comments
setopt nointeractivecomments
setopt NO_INTERACTIVE_COMMENTS
setopt NoInter_Active_Comments
setopt "nointeractive"comments
unsetopt interactive_comments
unsetopt interactivecomments
unsetopt INTERACTIVECOMMENTS
unsetopt inter\active_comments
typeset hist\chars='!^%'
set +o interactivecomments
set -o nointeractivecomments
set -o no_interactive_comments
set -o "nointeractive"comments
options[interactivecomments]=off
setopt +k
unsetopt -k
unsetopt -m 'inter*'
setopt -m 'no*comments'
o=comments; unsetopt interactive$o
zsh --no-interactive-comments -c :
zsh --no-inter-active-com-ments -c :
set +k
set	+k
set -e +k
set +ek
set '+k'
emulate -R zsh
emulate zsh
emulate csh
EOF

# The gate's answer held to the reader's own: wherever it takes a read for one in a comment, the
# shared reader, asked where the comments of that text are, has a comment there. Over scripts made
# up here of comments, quoted strings, heredocs, case patterns, groups and joined lines, and over
# claude-sync and its suite where a checkout holds them. The other way is counted, not required:
# a comment the gate still follows costs a look and loosens nothing.
cat > "$T/comments.py" <<'PY'
import importlib.util, random, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
sw = gate.load_reader()
j = gate.Judge(sw)
wrong = []
PIECES = [
    "echo one", "read -r a < f", "# read b held", "x=1 # read c", 'echo "a # read d"', "echo 'e # read e'",
    "cat <<EOF\n# read f\nEOF", "cat <<'EOF'\n$(date) # read g\n# read g2\nEOF", "cat <<-EOF\n\t# read h\n\tEOF",
    "cat <<EOF\n$(date)\n# read g3\n`id` $(echo $(inner))\n# read g4\nEOF", "( cat <<EOF\n$(date)\n# read g5\nEOF\n)",
    "cat <<''\n# read i\n", "cat <<A <<B; echo two # read j\n# read k\nA\n# read m\nB",
    "case $x in\n  a) echo a # read n\n  ;;\n  # read o\n  b#c) read p ;;\n  'q\n# read q\nr') read s ;;\nesac",
    "echo a \\\n# read t", "echo a\\\n# read u", "( echo sub # read v\n  # read w\n)", "f() {\n  # read x\n  read y\n}",
    "x=$(\n# read z\necho y)", "echo 'multi\n# read aa\nline'", "echo x;# read bb", "true && # read cc\n  echo dd",
    "if true; then # read ee\n  read ff\nfi", "echo $# read gg", "echo ${#v} read hh", "\t# read ii", "", "#read jj",
    "echo a # it's read kk", "# don't read mm\n# read nn", "while read -r oo; do # read pp\n  echo; done < f",
    # A command that holds another: what follows the inner one is still inside the outer one.
    'echo "$(date) # read qq"', 'echo $(date) "x # read rr"', 'a=$(b "$(c) # read ss") "# read tt"',
    'echo `date` "# read uu"', 'echo <(cat f) "# read vv"', 'if true; then echo "$(id) # read ww"; fi',
]
rnd = random.Random(4970)
texts = ["\n".join(rnd.choice(PIECES) for _ in range(rnd.randint(1, 10))) + rnd.choice(["", "\n"]) for _ in range(2500)]
texts += [p for p in PIECES]
real = []
for path in sys.argv[2:]:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            real.append(f.read())
    except OSError:
        pass
compared = taken = missed = unread = 0
for s in texts + real:
    found = []
    try:
        sw.commands(s, "", comments=found)
    except (sw.Unreadable, gate.UnsureComment):
        unread += 1
        continue
    in_real = s in real
    for m in gate.Judge.reads_in(s):
        at = m.start(1)
        truth = any(a <= at < b for a, b in found)
        got = j.read_in_comment(s, "", at)
        compared += 1
        taken += got
        missed += truth and not got
        if got and not truth and len(wrong) < 3:
            wrong.append("in a text of %d characters the read at %d, %r, was taken for one in a comment, and the reader has no comment there: %r"
                         % (len(s), at, m.group(0)[:60], s[max(0, at - 80):at + 40]))
    if in_real:
        reads = [m.start(1) for m in gate.Judge.reads_in(s)]
        truths = [at for at in reads if any(a <= at < b for a, b in found)]
        got = [at for at in truths if j.read_in_comment(s, "", at)]
        if truths and len(got) * 10 < len(truths) * 9:
            wrong.append("of the %d reads the reader has in comments in a text of %d characters only %d were taken for one" % (len(truths), len(s), len(got)))
if compared < 5000:
    wrong.append("only %d reads were compared" % compared)
if taken < 1000:
    wrong.append("only %d reads were taken for one in a comment, so the comparison held the gate to little" % taken)
print("; ".join(wrong) or "ok")
print("reads in comments (#4970): %d reads compared, %d taken for one in a comment, %d in a comment and still followed, %d texts the reader could not read"
      % (compared, taken, missed, unread), file=sys.stderr)
PY
in_comments="$(python3 -B "$T/comments.py" "$DIR/slack_drafts_only_gate.py" ${CS_4939:+"$CS_4939"} ${REPO_4939:+"$REPO_4939/tests/test-claude-sync.sh"} 2>"$T/comments.err")"
check "#4970 a read is taken for one in a comment only where the shared reader has a comment, over made up scripts and claude-sync" \
  "${in_comments:-it gave no answer: $(tail -n 2 "$T/comments.err" | tr '\n' ' ')}"
case "$(tail -n 1 "$T/comments.err")" in "reads in comments (#4970): "*) printf 'SUITE-NOTE %s\n' "$(tail -n 1 "$T/comments.err")" ;; esac

echo
echo "slack drafts held once: an endpoint is looked for only where a word that opens one stands (claude-config#4970)"

# Every script the gate follows is searched whole for an endpoint, and the pattern was tried at
# every character of it. Each of its alternatives opens on a plain word, so the text is lowered,
# those words are found in it, and the pattern is tried only there (marker_search). The same match
# or the same None as the pattern's own search: every text the pattern matches is spelled out from
# the pattern itself, so an alternative added to it is held to this too; every character the
# pattern takes for one of its letters is found by asking it of every character there is, and
# stands in for that letter in each of those texts; and made up texts, the gate, claude-sync and
# its suite are searched both ways. A text where lowering cannot stand for the pattern's own
# reading of case is searched as before, which the same comparison holds it to.
cat > "$T/marker.py" <<'PY'
import importlib.util, random, re, statistics, sys, time
try:
    from re import _parser as sre_parse, _constants as sre_constants
except ImportError:
    import sre_parse, sre_constants
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
MARKER = gate.MARKER
wrong = []

def spell(seq):
    """Every text a part of the pattern matches, as the pattern writes it."""
    outs = [""]
    for op, av in seq:
        if op == sre_constants.LITERAL:
            opts = [chr(av)]
        elif op == sre_constants.IN and all(o == sre_constants.LITERAL for o, _ in av):
            opts = [chr(v) for _, v in av]
        elif op == sre_constants.SUBPATTERN:
            opts = spell(av[3])
        elif op == sre_constants.BRANCH:
            opts = [w for alt in av[1] for w in spell(alt)]
        else:
            print("the pattern has a part this check cannot spell out (%s), so its texts cannot be listed" % (op,))
            sys.exit()
        outs = [a + b for a in outs for b in opts]
    return outs

def told(hit):
    return hit and (hit.span(), hit.group(0), hit.groups(), hit.groupdict())
def before(text):
    return told(MARKER.search(text))
def now(text):
    return told(gate.marker_search(text))
compared = hits = 0
def compare(text, what):
    global compared, hits
    compared += 1
    hits += before(text) is not None
    if now(text) != before(text) and len(wrong) < 3:
        wrong.append("%s: %r gives %r where the pattern's own search gives %r" % (what, text[:120], now(text), before(text)))

words = spell(sre_parse.parse(MARKER.pattern, MARKER.flags))
if len(words) < 10 or not all(before(w) and before(w)[1] == w for w in words):
    wrong.append("the %d texts spelled out of the pattern are not each one it matches whole" % len(words))
opens = getattr(gate, "MARKER_OPENS", ())
for w in words:
    if not any(w.lower().startswith(o) for o in opens):
        wrong.append("the pattern matches a text that opens on none of the words looked for (%r): %s..." % (opens, w[:4]))

# Each character the pattern takes for one of its letters, asked of every character there is.
EVERY = "".join(map(chr, range(sys.maxunicode + 1)))
alike = {}
for letter in sorted({c for w in words for c in w.lower() if c.isalpha()}):
    alike[letter] = [m.group(0) for m in re.compile(re.escape(letter), MARKER.flags).finditer(EVERY)]
    if len(alike[letter]) < 2:
        wrong.append("only %d characters were found that the pattern takes for %r" % (len(alike[letter]), letter))
stand_ins = 0
for w in words:
    for i, c in enumerate(w):
        for other in alike.get(c.lower(), ()):
            text = w[:i] + other + w[i + 1:]
            stand_ins += other.lower() != c.lower()
            for t in (text, "x " + text, text + " and " + w, chr(0x130) + " " + text, text.upper(), text.lower()):
                compare(t, "with %r standing for %r" % (other, c))
if stand_ins < 3:
    wrong.append("only %d characters stood in for a letter they do not lower to" % stand_ins)

rnd = random.Random(4970)
pieces = list(words) + [w.upper() for w in words] + [w[:-1] for w in words] + [w[1:] for w in words]
pieces += [w.replace(".", "x") for w in words] + list(opens) + [o.upper() for o in opens]
# The long s, the Kelvin sign, the dotted capital I (lowering makes it two characters), the
# dotless i, both sharp s, a capital sigma and an e with an accent.
pieces += [chr(c) for c in (0x17F, 0x212A, 0x130, 0x131, 0xDF, 0x1E9E, 0x3A3, 0xE9)]
pieces += ["\n", " ", ".", "_", "x", "s", "c", "h", "\0"]
for _ in range(20000):
    compare("".join(rnd.choice(pieces) for _ in range(rnd.randint(0, 9))), "a made up text")
for path in sys.argv[1:]:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            s = f.read()
    except OSError:
        continue
    compare(s, "the text of " + path.rsplit("/", 1)[-1])
    cut = MARKER.sub(lambda m: " " * len(m.group(0)), s)
    compare(cut, "with each hit blanked, the text of " + path.rsplit("/", 1)[-1])
    for line in rnd.sample(s.split("\n"), min(2000, s.count("\n") + 1)):
        compare(line, "a line of " + path.rsplit("/", 1)[-1])
if compared < 20000 or hits < 5000 or compared - hits < 3000:
    wrong.append("only %d texts were compared, %d of them with a hit" % (compared, hits))

big = "echo one plain command of a long script that chats to no hook and names no slack channel\n" * 20000 + words[0] + "\n"
ROUNDS = 7
took = ([], [])
for _ in range(ROUNDS):
    for k, call in enumerate((MARKER.search, gate.marker_search)):
        t0 = time.process_time()
        call(big)
        took[k].append(time.process_time() - t0)
was, is_now = statistics.median(took[0]), statistics.median(took[1])
limit = was * 0.5 + 0.002
if now(big) != before(big) or before(big) is None or is_now > limit:
    wrong.append("an endpoint at the end of a text of %d characters was found in %.4f s where the pattern tried at every character took %.4f s"
                 % (len(big), is_now, was))
print("; ".join(wrong) or "ok")
print("endpoint search (#4970): %d texts compared, %d with a hit, %d characters standing in for a letter; found in %.4f s against %.4f s trying the pattern at every character, limit %.4f s; medians of %d readings"
      % (compared, hits, stand_ins, is_now, was, limit, ROUNDS), file=sys.stderr)
PY
found_same="$(python3 -B "$T/marker.py" "$DIR/slack_drafts_only_gate.py" ${CS_4939:+"$CS_4939"} ${REPO_4939:+"$REPO_4939/tests/test-claude-sync.sh"} 2>"$T/marker.err")"
check "#4970 an endpoint is found as the pattern's own search finds it, over every text the pattern matches, every character it takes for a letter, made up texts and claude-sync, and in half the time" \
  "${found_same:-it gave no answer: $(tail -n 2 "$T/marker.err" | tr '\n' ' ')}"
case "$(tail -n 1 "$T/marker.err")" in "endpoint search (#4970): "*) printf 'SUITE-NOTE %s\n' "$(tail -n 1 "$T/marker.err")" ;; esac

# Each command of a script is one step, and each step asked for the folder it runs in, written out
# from the root, afresh. A folder that starts at the root is the same one wherever the gate runs,
# so it is worked out once and held (abs_dir): the same answer as os.path.abspath for every such
# folder, however it is written.
cat > "$T/dirs.py" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
wrong = []
parts = ["", "a", "..", ".", "b c", chr(0xE9), "a.b", "...", "-x"]
dirs = {"/", "//", "///", "/a/", "//a//b/", "/a/../..", "/./a/./", "/a/b/../../../c"}
for one in parts:
    for two in parts:
        for three in parts:
            dirs.add("/" + "/".join((one, two, three)))
            dirs.add("//" + "/".join((one, two)) + "/")
for d in sorted(dirs):
    for _ in range(2):  # the second answer is the held one
        if gate.abs_dir(d) != os.path.abspath(d):
            wrong.append("%r is read as %r, and os.path.abspath gives %r" % (d, gate.abs_dir(d), os.path.abspath(d)))
if len(dirs) < 700:
    wrong.append("only %d folders were compared" % len(dirs))
print("; ".join(wrong[:3]) or "ok")
PY
dirs_same="$(python3 -B "$T/dirs.py" "$DIR/slack_drafts_only_gate.py" 2>"$T/dirs.err")"
check "#4970 a folder that starts at the root is written out as os.path.abspath writes it, the first time and from then on" \
  "${dirs_same:-it gave no answer: $(tail -n 2 "$T/dirs.err" | tr '\n' ' ')}"

# More patterns were tried at every character of each text around a command: the lines an alias
# can be set in (lib/exact-output.py, whose pattern opens on a look behind), the names written
# `name()` and `function name` (sh_funcs_of) and a file's name in code (names_file in
# lib/program-writes.py). Each needs a piece of text of its own, the word, the name or a pair of
# brackets, so each is tried only where that stands, or not at all in a text without it: the same
# answers, over texts made up here and over claude-sync and its suite.
cat > "$T/finds.py" <<'PY'
import importlib.util, random, re, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
eo = gate.load_lib("exact_output_again", "exact-output.py")
wrong = []
rnd = random.Random(4970)
real = []
for path in sys.argv[1:]:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            real.append(f.read())
    except OSError:
        pass
alias_pieces = ["alias ", "alias\n", "alias", "alias\t", "xalias ", ".alias x=1", "-alias ", "unalias a", "aliasalias ", " ", "\n", ";",
                "ll='ls -l'", "alias -p", "ALIAS ", "ali", "as ", chr(0xE9) + "alias ", "_alias ", "$alias ", "(alias gs='git status')"]
compared = with_lines = 0
for s in ["".join(rnd.choice(alias_pieces) for _ in range(rnd.randint(0, 12))) for _ in range(20000)] + real:
    want = eo.ALIAS_LINE.findall(s)
    got = eo.alias_lines(s)
    compared += 1
    with_lines += bool(want)
    if got != want and len(wrong) < 2:
        wrong.append("the alias lines of %r are read as %r where the pattern tried at every character gives %r" % (s[:120], got[:3], want[:3]))
if with_lines < 5000 or compared - with_lines < 1000:
    wrong.append("only %d texts were compared for alias lines, %d of them holding one" % (compared, with_lines))
PLAIN = (re.compile(r"(?m)^\s*(?:function\s+)?([A-Za-z_][\w:.-]*)\s*\(\s*\)"), re.compile(r"\bfunction\s+([A-Za-z_][\w:.-]*)"))
func_pieces = ["function ", "function\n", "function\t", "function", "functions ", "xfunction ", "f", "f()", " ( ) ", "{ :; }", "\n", " ", ";",
               "a.b-c:d", "_x", "9", "FUNCTION g", chr(0xE9) + "function h", "-function i", "function j()", "k () {", "func", "tion "]
compared = named = 0
for s in ["".join(rnd.choice(func_pieces) for _ in range(rnd.randint(0, 12))) for _ in range(20000)] + real:
    want = tuple(tuple(p.findall(s)) for p in PLAIN)
    got = gate.sh_funcs_of(s)
    compared += 1
    named += bool(want[1])
    if got != want and len(wrong) < 4:
        wrong.append("the functions of %r are read as %r where the two patterns tried at every character give %r" % (s[:120], got, want))
if named < 5000 or compared - named < 1000:
    wrong.append("only %d texts were compared for function names, %d of them naming one" % (compared, named))
# A file's name in a text, looked for only in a text holding it.
pw = gate._program_writes
bases = ["run.sh", "a", "x-y", "post.py", ".env", "a.b.c", "", "r+n", "$f", "run"]
file_pieces = bases + ["x", ".", "-", " ", "\n", "/", "run.sh.bak", "xrun.sh", "run.sh-old", "./run.sh;", "'post.py'", "_", "9", chr(0xE9)]
compared = held = 0
for _ in range(30000):
    s, base = "".join(rnd.choice(file_pieces) for _ in range(rnd.randint(0, 8))), rnd.choice(bases)
    if rnd.random() < 0.6:
        s += rnd.choice([" ", "/", "x", ".", "-", "'", "\n", ""]) + base + rnd.choice(["", " ", ";", ".bak", "-old", ".", "x", "'", "\n"])
    want = bool(base) and re.search(r"(?<![\w.-])" + re.escape(base) + r"(?![\w-]|\.\w)", s) is not None
    compared += 1
    held += want
    if pw.names_file(s, base) != want and len(wrong) < 8:
        wrong.append("%r is read as %s a file called %r, against the pattern tried at every character" % (s[:120], "naming" if pw.names_file(s, base) else "not naming", base))
if held < 3000 or compared - held < 3000:
    wrong.append("only %d texts were compared for a file's name, %d of them naming it" % (compared, held))
print("; ".join(wrong) or "ok")
PY
finds_same="$(python3 -B "$T/finds.py" "$DIR/slack_drafts_only_gate.py" ${CS_4939:+"$CS_4939"} ${REPO_4939:+"$REPO_4939/tests/test-claude-sync.sh"} 2>"$T/finds.err")"
check "#4970 alias lines, function names and a file's name are found as the patterns tried at every character found them" \
  "${finds_same:-it gave no answer: $(tail -n 2 "$T/finds.err" | tr '\n' ' ')}"

echo

echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
