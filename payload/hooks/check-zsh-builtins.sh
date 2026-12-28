#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# PreToolUse gate: refuse a Bash command whose `log`, in command position, would run zsh's own
# builtin rather than /usr/bin/log (claude-config#2200), and one that assigns path or another name
# zsh ties to an uppercase twin, which replaces the command search path (claude-config#2347).
#
# WHY. zsh, which runs the Bash tool on both Macs, has a builtin named log (it lists logins), and a
# builtin wins over a program on PATH. Given any argument it prints `(eval):log:1: too many
# arguments` and nothing else. Reproduced on 2026-11-04: `log show --last 1m 2>/dev/null | wc -l`
# printed 0 with exit 0, and `/usr/bin/log show --last 1m 2>/dev/null | wc -l` printed 15793. With the
# error hidden or piped on, the empty answer reads as a finding: no log entries matched.
#
# WHAT IT DOES. The command is read word by word by zsh_builtin_gate.py over lib/shell-words.py, the
# one reading every gate shares, so log is found in command position after a cd, in a chain, a
# subshell, a group, a substitution, behind an assignment or a redirection, and behind the modifiers
# measured to still run the builtin (builtin, noglob, nocorrect, -, exec, time), quoted or
# backslashed, and inside eval or zsh -c. It passes a bare `log` (the builtin with no argument works),
# /usr/bin/log, `command log` and `env log` (both run the program), sudo, nohup and xargs (they run
# the program), bash -c and sh -c (another shell, where log is the program), and every mention: git
# log, a log file, an echo, a grep pattern, a commit message, a heredoc body. Outside zsh nothing is
# refused unless the command itself starts zsh.
#
# When it cannot read the command word by word (no python3, the judge or lib/shell-words.py missing,
# a payload nothing can parse or read as a call), it refuses only a command whose text puts log and
# an argument at the start of a command or a quoted string, or plainly assigns a tied name (the
# TIED_* readings below), saying it could not be read, and erring
# toward refusing since it cannot tell which shell runs it; everything else passes. The fix is always
# one word, so there is no override.
#
# A LINE THE READER CANNOT VOUCH FOR (claude-config#3472). The reader took a # for a comment where
# the shell reads it inside a word, so a log on the rest of that line was never judged. The judge
# now reads the command a second time, as the reader gives it to a caller that asks which lines it
# is unsure of: where every shell reads the # inside a word the rest of the line is judged like any
# other, and a command holding a line the reader names (a # it cannot tell from a comment, a heredoc
# it cannot find the end of, an operator a backslash and a line break split) is refused as one that
# could not be checked, saying which line and how to write it. That refusal is for any command that
# reaches the judge, whatever stands on the line, since nothing can say what the shell runs there.
#
# TIED NAMES (claude-config#2347). zsh ties the lowercase path to PATH, and cdpath, fpath, manpath and
# module_path to CDPATH, FPATH, MANPATH and MODULE_PATH, so a command that assigns path replaces the
# command search path and every later command fails with "command not found". On 2026-11-06 a loop
# reading `while read -r repo path` had all 11 of its git calls fail with an empty error line. The
# same judge, over the same reading, refuses a zsh command assigning one of those names: name=,
# name+=, name[i]=, a prefix assignment, a loop's names (for, foreach, select), a declaring builtin
# (local, export, typeset and the rest, except typeset -p printing a name with no value), read,
# vared, getopts, print -v, printf -v and unset. It passes reading $path, path as an argument
# (git log -- path/to), the uppercase PATH, a longer name (filepath, path_x), env path=x (the child's
# environment), unset -f, and bash -c and sh -c, since bash ties nothing to a lowercase path. The fix
# is a rename (p, repo_path), or the uppercase name when changing the search path is the point.

HOW="In zsh, which runs the Bash tool here, log is the shell's own builtin, not the macOS log tool, so any argument makes it print only \"(eval):log:1: too many arguments\" and the real tool never runs. With the error hidden, or piped into wc, grep or tail, that reads as no matching log entries rather than as a failure (claude-config#2200)."

# Bash builtins only up to the python call: with python3 missing, PATH may hold nothing else.
IFS= read -r -d '' payload

# The raw payload is matched in the session locale and then in C, since under a UTF-8 locale =~
# stops at a byte that is not UTF-8 and every word after it reads as absent (claude-config#1885).
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

# Every Bash call passes through here, and nearly none name log as a word: answer those at once. The
# payload is JSON, so a newline or tab before the word is the two characters \n or \t. Any end of
# the word passes on, since a command sent as a list of its words (claude-config#2057) ends it with
# a quote and a comma.
FAST='(^|[^A-Za-z0-9_./~-]|\\[nt])log([^A-Za-z0-9_./~-]|$)'
# The same for the names zsh ties to an uppercase twin (claude-config#2347). A $ in front is a read.
TIED_NAMES='(path|cdpath|fpath|manpath|module_path)'
TIED_FAST='(^|[^A-Za-z0-9_./~$-]|\\[nt])'"$TIED_NAMES"'([^A-Za-z0-9_./~-]|$)'
# A pair of braces the shells expand makes any of those words in a payload that holds none of them
# (`lo{g,g} show`, claude-config#5178), so a payload holding one is read. Which payload holds one
# is lib/brace-pair.sh's to say, loaded from this file's own folder.
case "${BASH_SOURCE[0]}" in */*) BP_DIR="${BASH_SOURCE[0]%/*}" ;; *) BP_DIR=. ;; esac
# shellcheck source=lib/brace-pair.sh
{ . "$BP_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
payload_match "$payload" "$FAST" || payload_match "$payload" "$TIED_FAST" || bp_holds_pair "$payload" || exit 0

shell_name="${SHELL##*/}"
if [ -n "$shell_name" ] && [ "$shell_name" != zsh ]; then
  case "$payload" in *zsh*) ;; *) exit 0 ;; esac
fi

# Refuse a command whose text puts log and an argument at the start of a command or of a quoted
# string, saying it could not be read word by word; pass anything else. The text is every word the
# payload holds (lib/push-scope.sh ps_payload_text, claude-config#2057), so a command sent as a list
# of its words or an input sent as one string is read too; without that library, the raw payload.
not_judged() {   # $1 = why it could not be read
  local text="$payload"
  local tool='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
  local crude='(^|"command"[[:space:]]*:[[:space:]]*"|[;&|({`'\''"'$'\n'']|\\n|\$\()[[:space:]]*log[[:space:]]+[^[:space:]"]'
  payload_match "$payload" "$tool" || exit 0
  [ "$have_ps" = 1 ] && text="$(ps_payload_text "$payload")"
  if payload_match "$text" "$crude"; then
    echo "BLOCKED: this command seems to run log with an argument, and it could not be read word by word: $1. $HOW Write the full path, /usr/bin/log, or put command in front (command log), which looks only for programs." >&2
    exit 2
  fi
  local pattern
  for pattern in "$TIED_SET" "$TIED_DECLARED" "$TIED_LOOP" "$TIED_READ"; do
    payload_match "$text" "$pattern" || continue
    echo "BLOCKED: this command seems to assign path, or another name zsh ties to an uppercase twin, and it could not be read word by word: $1. $TIED_HOW" >&2
    exit 2
  done
  exit 0
}

# The crude readings of a tied name being assigned (claude-config#2347), each at the start of a
# command or of a quoted string: name= (or name+=, name[i]=, behind a declaring builtin), a declaring
# builtin or unset naming it, a loop's names, and the names read, vared or getopts store into.
TIED_START='(^|"command"[[:space:]]*:[[:space:]]*"|[;&|({`'\''"'$'\n'']|\\n|\$\()[[:space:]]*'
TIED_DECLARER='(local|export|typeset|declare|readonly|integer|float|private|unset)[[:space:]]+([-+][^[:space:]]*[[:space:]]+)*'
TIED_SET="$TIED_START($TIED_DECLARER)?$TIED_NAMES"'(\[[^]]*\])?\+?='
TIED_DECLARED="$TIED_START$TIED_DECLARER$TIED_NAMES"'([^A-Za-z0-9_./~-]|$)'
TIED_LOOP='(^|[^A-Za-z0-9_])(for|foreach|select)[[:space:]]+([A-Za-z_][A-Za-z0-9_]*[[:space:]]+)*'"$TIED_NAMES"'([[:space:](\\]|$)'
TIED_READ='(^|[^A-Za-z0-9_./-])(read|vared|getopts)[[:space:]]+([^;&|]*[[:space:]])?['\''"]?'"$TIED_NAMES"'([^A-Za-z0-9_./~-]|$)'
TIED_HOW="In zsh, which runs the Bash tool here, path is tied to PATH (and cdpath, fpath, manpath and module_path to CDPATH, FPATH, MANPATH and MODULE_PATH), so assigning it, in a loop (for path in, while read -r repo path), a read, a declaration or a plain path=, replaces the command search path, and every later command fails with \"command not found\" (claude-config#2347). Rename the variable to one zsh does not tie, for example p or repo_path; to change the search path on purpose, assign the uppercase PATH."

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
JUDGE="$HOOK_DIR/zsh_builtin_gate.py"

# The shared readers: ps_reader_missing asks whether python3 is installed (claude-config#480), and
# ps_payload_text gives the crude reading every word of the payload. Without the library the gate
# still judges, asking for python3 itself, so a missing library never refuses fewer commands.
have_ps=0
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && have_ps=1

if [ "$have_ps" = 1 ]; then ps_reader_missing python3; else ! command -v python3 >/dev/null 2>&1; fi \
  && not_judged "python3 is not on PATH, and the command's words are read with it"
[ -f "$JUDGE" ] || not_judged "$JUDGE, the judge, is missing (reinstall the hooks with claude-sync pull)"

# The judge exits 0 to pass, 3 to refuse log (printing the fix), 5 to refuse a tied name being
# assigned (printing the name and its uppercase twin), 6 to refuse a command holding a line the
# shared reader cannot vouch for (printing which line, why, and how to write it), and 4 when it
# could not read the command (printing why). Anything else is the judge failing, and the crude
# reading decides.
said="$(printf '%s' "$payload" | python3 "$JUDGE")"
case $? in
  0) exit 0 ;;
  6)
    # A line the reader names is one no reading can vouch for: what the shell runs on it differs
    # by shell, or cannot be found. So the command was not checked, and is refused saying which
    # line and how to write it so that it can be read (claude-config#3472).
    echo "BLOCKED: whether this command runs zsh's log builtin with an argument, or assigns a name zsh ties to an uppercase twin, could not be checked: $said." >&2
    exit 2 ;;
  3)
    echo "BLOCKED: this command runs log with an argument. $HOW Write the full path instead, $said, or put command in front (command log), which looks only for programs." >&2
    exit 2 ;;
  5)
    name="${said%% *}"; twin="${said##* }"
    echo "BLOCKED: this command assigns $name, which zsh, running the Bash tool here, ties to $twin: assigning it replaces $twin, so every later command in the call fails with \"command not found\" (claude-config#2347). Rename it to a name zsh does not tie, for example p or repo_path; to change $twin on purpose, assign $twin itself." >&2
    exit 2 ;;
  4) not_judged "$said" ;;
  *) not_judged "$JUDGE failed while reading it" ;;
esac
