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

echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
