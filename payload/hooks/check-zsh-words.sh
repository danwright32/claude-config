#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# PreToolUse gate: refuse a Bash command that keeps several words in one variable and uses it
# unquoted, before it runs, and name the form to write (claude-config#5334).
#
# WHY. zsh, which runs the Bash tool on both Macs, does not split an unquoted variable into words.
# Measured with zsh 5.9:
#   G="git -C dir"; $G show          "command not found: git -C dir"
#   R="--repo a/b --reason x"; gh issue close 5 $R     "unknown flag", or the rest read as a value
#   F="a.ts b.ts"; wc -l $F          "a.ts b.ts: No such file or directory"
#   A=$(find . -name x); for d in $A     one pass through the loop, with every line as its one item
# With the error hidden or piped on, each reads as an empty result and not as a failure.
#
# WHAT IT DOES. The command is read word by word by zsh_words_gate.py over lib/shell-words.py, the
# one reading every gate shares. The judge's table of rules names each reading it refuses, and its
# header says what passes: a variable holding one word, an array run as "${G[@]}", a value split on
# purpose (${=L}, ${(f)A}, eval, setopt shwordsplit, emulate sh), a sentence or a path with a space
# handed over as one argument, one short flag with its value, a variable standing where the command
# reads one value (the value of an option that takes one, a here string, a redirection's target),
# and everything in bash -c, sh -c or a session whose shell is not zsh. After -- no word is read as
# flags; file names there are still refused. A refusal says what zsh does, names the variable and
# writes out the form to use, so there is no override: the fix is to write that form.
#
# A loop over what a substitution printed is refused even when the substitution happens to print
# one line, since the gate reads the command and not the value.
#
# When it cannot read the command word by word (no python3, the judge or lib/shell-words.py
# missing, a payload nothing can parse or read as a call), it refuses only a command whose text
# runs a variable beside a quoted string of several words, saying it could not be read; everything
# else passes. A command the shared reader could only cut crudely, or that hands a shell commands
# made as it runs, passes too: the judge asks the reader before it refuses, since a refusal made on
# such a cut could name a command no shell would run. These readings fail loudly more often than
# not, so an unread line costs a retry.

# Bash builtins only up to the python call: with python3 missing, PATH may hold nothing else.
IFS= read -r -d '' payload

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130), and before
# the first exit, so that every run shows where it took its folder from.
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac

# The raw payload is matched in the session locale and then in C, since under a UTF-8 locale =~
# stops at a byte that is not UTF-8 and every word after it reads as absent (claude-config#1885).
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

# Every Bash call passes through here, and few both set a variable to a quoted string or a
# substitution and read a variable. The rest are answered at once. The payload is JSON, so a double
# quote is the two characters \", and has more backslashes where the tool's input is itself a JSON
# string (claude-config#2057).
SET_FAST='[A-Za-z0-9_]=(\\*"|'\''|\$\(|`)'
READ_FAST='\$[{A-Za-z_]'
{ payload_match "$payload" "$SET_FAST" && payload_match "$payload" "$READ_FAST"; } || exit 0

shell_name="${SHELL##*/}"
if [ -n "$shell_name" ] && [ "$shell_name" != zsh ]; then
  case "$payload" in *zsh*) ;; *) exit 0 ;; esac
fi

# The crude reading: a variable standing first in a command, beside a variable set to a quoted
# string of several words. It reads the raw payload and the text of its words alike, so a quote may
# have backslashes in front and a line break may be the two characters \n.
CRUDE_RUNS='(^|"command"[[:space:]]*:[[:space:]]*"|[;&|({]|\\n|'$'\n'')[[:space:]]*\$\{?[A-Za-z_][A-Za-z0-9_]*\}?([[:space:]]|\\n|"|$)'
CRUDE_HOLDS='[A-Za-z0-9_]=(\\*"|'\'')[^"'\''[:space:]\\]+[[:space:]]+[^"'\''[:space:]]'

# Refuse a command whose text holds the crude shape, saying it could not be read word by word; pass
# anything else. The text is every word the payload holds (lib/push-scope.sh ps_payload_text,
# claude-config#2057); without that library, the raw payload.
not_judged() {   # $1 = why it could not be read
  local text="$payload"
  local tool='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
  payload_match "$payload" "$tool" || exit 0
  [ "$have_ps" = 1 ] && text="$(ps_payload_text "$payload")"
  if payload_match "$text" "$CRUDE_RUNS" && payload_match "$text" "$CRUDE_HOLDS"; then
    echo "BLOCKED: this command seems to run a variable that holds several words in one string, and it could not be read word by word: $1. zsh, which runs the Bash tool here, does not split an unquoted variable into words, so it looks for one program of that whole name (claude-config#5334). Keep the words in an array, name=(first second third), and run it quoted, \"\${name[@]}\"; or write the command out." >&2
    exit 2
  fi
  exit 0
}

HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
JUDGE="$HOOK_DIR/zsh_words_gate.py"

# The shared readers: ps_reader_missing asks whether python3 is installed (claude-config#480), and
# ps_payload_text gives the crude reading every word of the payload. Without the library the gate
# still judges, asking for python3 itself, so a missing library never refuses fewer commands.
have_ps=0
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && have_ps=1

if [ "$have_ps" = 1 ]; then ps_reader_missing python3; else ! command -v python3 >/dev/null 2>&1; fi \
  && not_judged "python3 is not on PATH, and the command's words are read with it"
[ -f "$JUDGE" ] || not_judged "$JUDGE, the judge, is missing (reinstall the hooks with claude-sync pull)"

# The judge exits 0 to pass, 3 to refuse (printing the whole sentence: what zsh does, and the form
# to write), and 4 when it could not read the command (printing why). Anything else is the judge
# failing, and the crude reading decides.
said="$(printf '%s' "$payload" | python3 "$JUDGE")"
case $? in
  0) exit 0 ;;
  3) echo "BLOCKED: $said." >&2; exit 2 ;;
  4) not_judged "$said" ;;
  *) not_judged "$JUDGE failed while reading it" ;;
esac
