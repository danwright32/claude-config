#!/bin/bash
# PreToolUse gate: refuse a Bash command that names git, gh or rtk and hands a wrapper a command
# nobody can read before it runs (claude-config#1478).
#
# WHY. Every gate reads a command through the shared reader (lib/push-scope.sh over
# lib/shell-words.py), and that reader now reads through the programs that run a command for you:
# a shell's -c string (`bash -c 'git push --force'`), eval, env -S, find's -exec and -ok, watch,
# script, GNU parallel, and the launchers (xargs, nohup, time, nice, timeout, caffeinate, stdbuf,
# doas, rtk proxy). So the push gates, the add scope gate, the merge gates, the issue gates and the
# rtk gates each judge a wrapped command exactly as the bare one. Some wrapped commands cannot be
# read at all: `bash -c "$CMD"`, where the command is a variable or a substitution known only as it
# runs; a string holding a quote that never closes; a shell fed its commands on its input (a pipe, a
# here string, a heredoc, a file) or running a script file (`bash ./x.sh`), whose commands are in the
# file; parallel reading its commands from its input; find -execdir, which runs in each found file's
# directory; a find -exec that never ends; wrapping past the reader's depth; an eval that changes
# directory, which leaves every directory read after it wrong.
# Passed, those would walk past every gate unjudged, which is indistinguishable from judged and
# allowed (L42, L98). Each gate refusing them itself would print the same refusal once per gate, so
# they are refused here, once, for all of them.
#
# WHAT IT DOES. Refuses (exit 2) a command whose reading holds a wrapper that cannot be read, when the
# command names git, gh or rtk anywhere, since those are what the gates guard. A wrapper that can be
# read passes here and is judged by the gates themselves, and so does an unreadable one in a command
# naming none of them (`eval "$(ssh-agent -s)"` on its own). A mention (echo, a grep pattern, a
# commit message, a heredoc body) is no wrapper. A command naming none of the three, or naming no
# wrapper and running no script by its path, passes before anything is loaded, unless it holds a
# brace a shell may expand into a program's name or another of its words (below).
#
# A PROGRAM'S NAME WRITTEN WITH BRACES (claude-config#5128). bash expands braces before it looks
# for a command's name, and zsh does behind a runner or a modifier, so `{gh,pr} merge 7` runs gh pr
# merge 7. Where the reader can say what the braces make, the command bash runs is a record of its
# own that every gate judges, and this guard stays out of it. Where it cannot (a sequence such as
# {a..c}, braces inside braces, a second pair, an empty word, a quote, a variable or an = among
# them, or braces that make a cd), the reader marks the command with the wrapper `brace`, and it
# is refused here WHATEVER ELSE IT NAMES: `{g..g}{h..h} pr merge 7` runs gh in a command that
# holds none of git, gh or rtk, so asking for one of the three would pass it. Braces in quotes,
# behind a $, or opening a group are no name in braces. The text filter for it is BRACE_PAYLOAD,
# below; a command it flags that cannot then be read (no python3, a missing lib) is refused as
# not judged, beside git, gh or rtk or not.
#
# ANY OTHER WORD WRITTEN WITH BRACES (claude-config#5178). The shells expand braces in every word
# of a command, so `git push {--force,origin} main` is a force push. Where the reader can write
# the braces out (one pair of plain words), the command the shell runs is again a record every
# gate judges. Where it cannot (`git push --forc{e..e} origin main`), the reader marks the command
# with the same wrapper and a reason of its own, and it is refused here: the word can be an
# option or a subcommand no gate saw. The reader marks such a word only where that can change
# what a gate judges: the command is gh, git or rtk's own, or one that runs what its own words
# make (a shell, eval, a sourced file, env -S, find, watch, script, parallel), where the braces
# can make the option that hands a command on or the program handed; the braces stand in front
# of the program's name, where they can become the program (`nice -n {1..5} ls`); or the
# command is a cd. Behind any other program the word is that program's argument and nothing
# else, so `echo {1..3}`, `mkdir -p src/{a,b}/{1..3}` and `ls "$dir"/{a,b}` are left alone. So
# is a word that begins with plain text behind a git subcommand that only reads (`git show
# HEAD~{0..2}`), since no word its braces make is an option. This guard holds no list of
# programs of its own: the reader decides. Braces the shells expand nothing of are no such
# word: in quotes, in a setting typed in front of the command, in a test, in the head of a loop
# or a case, or in the target of a redirection.
#
# A SCRIPT RUN BY ITS PATH (claude-config#1623). `./build.sh && git push` runs a script file exactly
# as `bash ./build.sh && git push` does, and passed here unread, since it names no shell. The reader
# (lib/shell-words.py _script_run) now reports a command word holding a slash as a script file run
# directly (wrapper `direct`), and `source` or `.` with a file (wrapper `source`), with the reason a
# shell running a script file gives, so each is refused beside git, gh or rtk the same, and the
# declared scripts below keep their declarations run either way. It judges the word alone and opens no
# file. Not a script file: a path named git, gh or rtk, which every gate reads by that name, and a
# program in the directories the system and Homebrew install into (shell-words.py PROGRAM_DIRS). Still
# unread and passed: a script on PATH run by its bare name, an interpreter running a file (`python3
# x.py`), a command word that is a variable with no slash, one whose name before its first slash
# holds = or : (an assignment or a URL to both readings), and a function or alias. The fast path
# below answers a command running no script by its path before the reader loads (RUNS_FILE_* in
# lib/script-run-words.sh, claude-config#2301).
#
# A SCRIPT WHOSE ARGUMENTS ARE DATA (claude-config#1574). A script file cannot be read, so `bash x.sh`
# beside git, gh or rtk is refused, and that included those words inside a quoted argument: the
# documented `bash ~/.claude/hooks/lib/issue-spool.sh note . "<finding>" "<who>"` was refused for any
# finding about the three tools (4 of the first 14 refusals recorded, 2026-10-22 to 23). A script
# could run an argument, so a quoted argument is never data in general. It is data only for a script
# subcommand declared below, whose argument handling has been read and runs none of them, and only
# when that call is a pipeline of the command on its own, read by lib/shell-words.py data_blanked
# (since #1492 it may stand beside the command's other pipelines, after ;, && or ||, which are then
# judged as if it were not there, data_set_aside): `bash` (or nothing,
# the script run by its path, claude-config#1623), the declared path (~/ or the home directory
# written out), the subcommand, then words, and nothing a shell would do
# beyond splitting words and removing quotes. Each argument quoted whole is set aside, and the call
# counts only if what is left of it names none of the three; the command is then judged without it,
# so it passes when the rest names none of them or holds no unread wrapper, and a call in any other
# shape is refused as before, and so is a note the reader cannot judge. The milestone duplicate check is declared the same way, every
# argument of it (claude-config#1610), and in front of either call one thing may stand, the account
# rule's GH_TOKEN=$(gh auth token -u <login>) with a plain login, to read another account's repository;
# behind it only 2>&1 and pipes into grep, head, tail or cut (lib/shell-words.py DATA_FILTERS). A
# declared script refused for its shape is told the shapes its declared call passes in.
#
# The declared scripts are DATA_ARGUMENT_SCRIPTS, below.
#
# A CALL DECLARED READ ONLY (claude-config#1669). `claude-sync lesson <id>` only reads, so, unlike the
# scripts above, it may stand BESIDE git, gh or rtk: as a command of its own of exactly the declared
# shape (read_only_record) it is no unread wrapper, and the refusal is judged on the command's other
# unread records only (first_unexcused). The declared calls are READ_ONLY_CALLS, below.
#
# When it cannot read the command at all (no python3, a missing lib, a payload nothing can read) and
# the text names both a wrapper and one of the three, or holds a brace a shell may expand into a
# program's name, it refuses, saying it could not judge.
#
# Override, explained to Dan first and never silently: SKIP_WRAPPED_CHECK=1 as an inline prefix on
# the command, good for that one command.
#
# EVERY REFUSAL IS RECORDED (claude-config#1492), overrides included, so how often it fires and on
# what shapes is read from real use rather than guessed: one tab separated line of time (epoch), Mac,
# wrapper (`bash -c`, `eval`, `find -execdir`, ...), reason category and outcome (refused or
# overridden), appended to ${WRAPPED_REFUSAL_LEDGER_DIR:-~/.claude/state/wrapped-commands}/refusals.tsv.
# Under ~/.claude/state, per Mac and never synced (claude-sync mirrors hooks, agents, commands,
# audits, mods and skills only), beside the push gate ledger. Never the command and never a path: a
# script file's name or a variable's value is somebody's content, so the reason is recorded as a
# category, not the sentence the refusal prints. Read with lib/wrapped-refusal-report.py. Capped at
# WRAPPED_REFUSAL_LEDGER_MAX lines (5000, about 250 KB): past that and a tenth more it keeps the
# newest, so it is rewritten once in hundreds of refusals rather than on every one.
#
# The record never changes the decision (L95). The verdict is fixed before anything is written, and a
# record that cannot be written, or trimmed, is said once in what the gate prints: in the refusal
# itself, or for an override, which runs, as a systemMessage shown to Dan.

OVERRIDE=SKIP_WRAPPED_CHECK
ASK="Write out the command it runs in full, as a command of its own or as a literal string, so every gate can read it. If this refusal is wrong, say so and add $OVERRIDE=1 to that one command."

# The scripts whose arguments are data, each "<path under ~/> <subcommand>" when only that
# subcommand's are, or "<path under ~/>" when every argument the script takes is.
#   issue-spool.sh note (claude-config#1574): issue_spool_note hands the text and the reporter to
#     python as argv strings, and the directory to cd and git -C as a path; none is run as a command.
#   milestone-candidates.sh, the duplicate check (claude-config#1610): the repository goes to gh as
#     --repo and into the path of a GET, --like to python as an argv string, --limit and --show to
#     python's int() and gh's --limit, --snapshot to cat, --closed-since only once it matches a date;
#     it only reads from GitHub, runs none of them as a command, and writes only its own temp files.
# A new entry needs the same reading of its script, and test-check-wrapped-commands.sh fails until it
# is changed with it. The ~/ is literal: the reader matches it as written, and against the home
# directory. In front of a declared call only the account rule's GH_TOKEN=$(gh auth token -u <login>)
# may stand (lib/shell-words.py DATA_TOKEN_PREFIX), and nothing else.
# shellcheck disable=SC2088
DATA_ARGUMENT_SCRIPTS=(
  "~/.claude/hooks/lib/issue-spool.sh note"
  "~/.claude/skills/milestone/milestone-candidates.sh"
)

# The script calls that are read only, each "<path under ~/> <subcommand>", taking one plain id
# (claude-config#1669). Unlike the scripts above, such a call may stand BESIDE git, gh or rtk: it runs
# none of them, so it is no unread wrapper, and the rest of the command is judged by the gates as
# usual. Only as a command of its own (read_only_record): nothing in front, one id of letters and
# digits after, and at most 2>&1 or a pipe behind.
#   claude-sync lesson, by the live clone's path (Dan, 2026-10-24: "Allow lesson only"): do_lesson
#     reads LESSONS.md, hands the id to awk as a -v string and prints one entry; it takes no lock,
#     writes nothing and runs no git, gh or rtk, and nothing claude-sync does before its dispatch
#     does either. Every other subcommand (sync, send, pull, next-lesson, ...) commits, pushes, pulls
#     or reserves, and stays refused. The development checkout's ./claude-sync is not declared: it is
#     a copy a branch may be changing.
# A new entry is Dan's decision, and test-check-wrapped-commands.sh fails until it is changed with it.
# shellcheck disable=SC2088
READ_ONLY_CALLS=(
  "~/claude-config-sync/claude-sync lesson"
)

# Whether the command names a wrapper or runs a script by its path or by source, read off the payload
# before the reader loads, is lib/script-run-words.sh's srw_may_run_script, the one copy of those
# patterns, which check-add-scope.sh reads too (claude-config#1623, #2301). It errs wide, and
# test-check-wrapped-commands.sh runs every refused case through a copy of this guard with no reader
# to hold it to that. A copy of it that cannot be loaded is no filter at all, so every command naming
# git, gh or rtk then goes on to the reader, which refuses here when it is missing too.
SRW_LOADED=0
case "${BASH_SOURCE[0]}" in */*) _SRW="${BASH_SOURCE[0]%/*}/lib/script-run-words.sh" ;; *) _SRW=lib/script-run-words.sh ;; esac
# shellcheck source=lib/script-run-words.sh
{ . "$_SRW" 2>/dev/null && declare -F srw_may_run_script >/dev/null && SRW_LOADED=1; } || true
# A quote or a backslash inside a word, which the shells take out, spells a wrapper or one of the
# three programs in a text that holds neither (`ba\sh -c ...`, `g"i"t`, claude-config#5179).
# Which texts hold such a word is lib/brace-pair.sh's to say. Without the file a text is asked
# about quoting only where lib/shell-words.py stands beside this hook to write the word plain: a
# single quote, a backslash, or a double quote in a text that is no payload is then taken for
# one. With neither file it answers for a brace alone.
_BP="${_SRW%/*}"
{ . "$_BP/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
declare -F bp_holds_split >/dev/null || bp_holds_split() { bp_holds_pair "$@"; }
GUARDED_WORD='(^|[^A-Za-z0-9_.-]|\\[nt])(git|gh|rtk)([^A-Za-z0-9_.-]|$)'
# The same test on a command's own text, not its JSON. The one copy: lib/shell-words.py
# data_set_aside is handed it (DATA_GUARDED_RE) rather than keeping one of its own (#1492).
GUARDED_TEXT='(^|[^A-Za-z0-9_.-])(git|gh|rtk)([^A-Za-z0-9_.-]|$)'
# A brace a shell may expand into one of a command's words, its name (claude-config#5128) or any
# other (claude-config#5178), on the payload's text:
# one with no $ in front, since ${ opens no brace expansion (a $$ or an escaped $ in front leaves
# it one), and with something behind it other than a blank, a } or a JSON quote, which is what
# stands behind every brace of the payload's own JSON and every brace that opens a group. A quote
# of the command's own is \" there, and a line break or a tab is \n or \t, which the last
# group passes over. BRACE_TEXT is the same test on the command's own text. It is one match and
# no substitution, which bash 3.2 makes quadratic over a long command (claude-config#3839). Like the
# filter above it errs wide and answers nothing: it says when the reader is worth starting, and
# test-check-wrapped-commands.sh runs every refused case through a copy of this guard with no
# reader to hold it to seeing each one.
BRACE_PAYLOAD='(^|[^$]|[$][$]|\\\\[$])\{([^[:space:]"}\\]|\\[^nt])'
BRACE_TEXT='(^|[^$]|[$][$]|\\[$])\{[^[:space:]}]'

# Does payload text $1 match regex $2? Under a UTF-8 locale bash's =~ stops at a byte that is not
# UTF-8, so a word after one reads as absent and the call passes unread (claude-config#1885). The C
# locale reads every byte as a character, so it is tried as well; the session's locale is tried first,
# since only it counts a Unicode space as [[:space:]], so a match is only ever added, never lost.
# BASH_REMATCH is the matching try's.
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

payload="$(cat)"
# Every Bash call passes through here, and nearly none name a wrapper or run a script by its path
# beside git, gh or rtk, or hold a brace a shell may expand into a name: answer those at once,
# before the shared reader is even loaded. The payload is JSON, so a line break or a tab before a
# word is written \n or \t there.
BRACED=0
payload_match "$payload" "$BRACE_PAYLOAD" && BRACED=1
# A word cut by quoting can be the wrapper's name or the program's, so such a payload is read on
# and judged by the command the shells make of it, written out below.
SPLIT=0
bp_holds_split "$payload" && SPLIT=1
# Whether a command's text names git, gh or rtk. A text holding a word cut by quoting is asked
# with every quote and backslash out as well: a name can be cut inside a longer quoted string
# (`X='g''it push'; sh -c "$X"`), which is no word to write plain. Taking them out only joins
# letters, and a tr that cannot run leaves nothing to judge by, so the answer is then yes.
guarded_text() {   # $1 = a command's text
  local bare
  [[ $1 =~ $GUARDED_TEXT ]] && return 0
  [ "$SPLIT" = 1 ] || return 1
  bare="$(printf '%s' "$1" | LC_ALL=C tr -d "'\"\\\\" 2>/dev/null)" || return 0
  [[ $bare =~ $GUARDED_TEXT ]]
}
if [ "$SRW_LOADED" = 0 ]; then
  # No filter: the reader below decides, and a refusal made before it can only say so.
  NAMED_WRAPPER=unfiltered
  NAMED_WHAT="could not be filtered ($_SRW could not be loaded), so it was taken to name a wrapper or run a script,"
elif srw_may_run_script "$payload"; then
  case "$SRW_NAMED" in
    # The wrapper the text names, which is all a refusal made with no reader to judge it can record.
    wrapper) NAMED_WRAPPER="$SRW_WRAPPER"; NAMED_WHAT="names a shell, eval, env, find, watch, script or parallel" ;;
    source) NAMED_WRAPPER=source; NAMED_WHAT="sources a file" ;;
    *) NAMED_WRAPPER=direct; NAMED_WHAT="runs a script by its path" ;;
  esac
elif [ "$BRACED" = 1 ]; then
  NAMED_WRAPPER=brace; NAMED_WHAT="holds braces a shell may expand into a program's name or another of its words"
elif [ "$SPLIT" = 1 ]; then
  NAMED_WRAPPER=quoted; NAMED_WHAT="holds a word cut by a quote or a backslash, which can spell a wrapper or a program its text does not hold,"
else
  exit 0
fi
# A name in braces is judged whatever else the command names, so only a command with no such brace
# leaves here for naming none of the three.
GUARDED=1
payload_match "$payload" "$GUARDED_WORD" || [ "$SPLIT" = 1 ] || GUARDED=0
[ "$GUARDED" = 1 ] || [ "$BRACED" = 1 ] || exit 0

LEDGER_DIR="${WRAPPED_REFUSAL_LEDGER_DIR:-$HOME/.claude/state/wrapped-commands}"
LEDGER="$LEDGER_DIR/refusals.tsv"
# Read as a whole number above zero once lib/whole-number.sh is loaded, below (claude-config#1948):
# 00 used to pass, and the trim then kept `tail -n 00` lines, emptying the ledger.
LEDGER_MAX="${WRAPPED_REFUSAL_LEDGER_MAX:-5000}"
RECORD_NOTE=""

# Appends one line for this refusal. Sets RECORD_NOTE, the one sentence saying so, when the line
# could not be written or the record could not be trimmed; never exits and never changes the verdict.
# Only ordinary tools, never the shared reader, so a refusal made because the reader is missing is
# recorded as well.
record_refusal() {   # $1 = wrapper  $2 = reason category  $3 = refused|overridden
  local wrapper="$1" reason="$2" now host err n trim re='^[a-z]+( -[A-Za-z]+)?$'
  # Both come from fixed vocabularies (`env -S` among them); anything else is recorded as "other",
  # never as text.
  [[ $wrapper =~ $re ]] || wrapper=other
  [[ $reason =~ ^[a-z0-9-]+$ ]] || reason=other
  now="$(date +%s 2>/dev/null)"
  case "$now" in
    ''|*[!0-9]*) RECORD_NOTE="This refusal could not be recorded in $LEDGER (the time could not be read), so the count of how often this gate fires (claude-config#1492) is missing it."; return 0 ;;
  esac
  host="$(this_mac_name 2>/dev/null)"; host="${host//[!A-Za-z0-9-]/_}"
  err="$( { mkdir -p "$LEDGER_DIR" && printf '%s\t%s\t%s\t%s\t%s\n' "$now" "${host:-unknown}" "$wrapper" "$reason" "$3" >> "$LEDGER"; } 2>&1 )" || {
    err="${err%%$'\n'*}"
    RECORD_NOTE="This refusal could not be recorded in $LEDGER (${err:-the write failed}), so the count of how often this gate fires (claude-config#1492) is missing it."
    return 0
  }
  n="$(wc -l < "$LEDGER" 2>/dev/null)"; n="${n//[!0-9]/}"
  if [ "${n:-0}" -gt $((LEDGER_MAX + LEDGER_MAX / 10)) ]; then
    # A copy beside it, then a rename, so the record is never half written; a refusal that lands
    # between the two is lost, which at worst drops one line in hundreds.
    trim="$(mktemp "$LEDGER.trim.XXXXXX" 2>/dev/null)" \
      && tail -n "$LEDGER_MAX" "$LEDGER" > "$trim" 2>/dev/null \
      && mv -f "$trim" "$LEDGER" 2>/dev/null \
      || { [ -n "$trim" ] && rm -f "$trim" 2>/dev/null
           RECORD_NOTE="This refusal was recorded, but $LEDGER could not be trimmed to its newest $LEDGER_MAX lines, so it is growing past its cap (claude-config#1492)."; }
  fi
  return 0
}

# What an override that runs says about a record it could not make: Claude Code shows a
# systemMessage to Dan, where stderr from a hook that allows the call is shown to nobody.
# Built by lib/hook-notice.sh, never by hand: the note names the record's path, and a newline or tab
# in it made the hand built object invalid, which Claude Code counts as a hook failure (#1906).
say_record_note() {
  [ -n "$RECORD_NOTE" ] || return 0
  if . "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null; then
    hook_notice_json "$RECORD_NOTE"
  else
    printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${RECORD_NOTE//[^A-Za-z0-9 .,:;()\/_=+#-]/}"
  fi
}

# What an overridden refusal leaves with: 0, but for the first of a command's two readings
# below, which has to tell the second that the command is already answered.
OVERRIDDEN_EXIT=0
not_judged() {   # $1 = what went wrong, as a clause  $2 = its reason category
  local wrapper="$NAMED_WRAPPER" what="$NAMED_WHAT beside git, gh or rtk, and whether it runs one of them where no gate can see it could not be read" issue=1478
  # Reached naming none of the three, the command is here for its braces alone.
  if [ "$GUARDED" = 0 ]; then
    wrapper=brace; issue=5178
    what="holds braces a shell may expand into a program's name or another of its words, and what they make could not be read"
  fi
  case "$payload" in
    *"$OVERRIDE=1"*) record_refusal "$wrapper" "$2" overridden; say_record_note; exit "$OVERRIDDEN_EXIT" ;;
  esac
  record_refusal "$wrapper" "$2" refused
  echo "BLOCKED: this command $what: $1. So it is refused rather than passed unjudged (claude-config#$issue). $ASK${RECORD_NOTE:+ $RECORD_NOTE}" >&2
  exit 2
}

# The category of each reason lib/shell-words.py gives (its WHY_ sentences), matched on how each
# begins. test-check-wrapped-commands.sh records one refusal for every reason and fails when the
# reader gains one, so a new reason cannot sit in "other" unnoticed.
why_category() {   # $1 = the reason, as the reader says it; sets REASON
  case "$1" in
    "its command is a variable"*) REASON=variable ;;
    "it holds a quote that never closes"*) REASON=quote ;;
    "it reads its commands from its input"*) REASON=input ;;
    "it is wrapped more than"*) REASON=depth ;;
    "it changes directory"*) REASON=eval-cd ;;
    "it runs the script file"*) REASON=script-file ;;
    "it runs its command in the directory of each file"*) REASON=execdir ;;
    "its "*" command never ends"*) REASON=unended ;;
    "its name is written with braces"*) REASON=brace ;;
    "one of its words is written with braces"*) REASON=brace-word ;;
    "one of its quoted words opens on a redirection"*) REASON=redirection-word ;;
    *) REASON=other ;;
  esac
}

# Is reading record $1 a declared read only call (READ_ONLY_CALLS)? Its words, as the shell reads them,
# must be exactly `[bash] <declared path> <subcommand> <id>`, optionally followed by 2>&1, with no
# assignment in front, the path written ~/ or with the home directory written out, and the id one
# plain word of letters and digits, so nothing in it can expand, substitute or redirect. A command
# naming BASH_ENV anywhere has none, since bash runs the file it names before any script.
read_only_record() {   # $1 = record index
  local -a w=()
  local k=0 n entry path sub id_re='^[A-Za-z0-9]{1,64}$'
  [ -z "${PS__R_ASSIGNS[$1]}" ] || return 1
  case "$cmd" in *BASH_ENV*) return 1 ;; esac
  case "${PS__R_WRAP[$1]%%$'\x1d'*}" in direct|bash) ;; *) return 1 ;; esac
  IFS=$'\x1f' read -r -a w <<< "${PS__R_WORDS[$1]}"
  [ "${w[0]:-}" = bash ] && k=1
  n=$(( ${#w[@]} - k ))
  [ "${w[${#w[@]}-1]:-}" = "2>&1" ] && n=$((n - 1))
  [ "$n" -eq 3 ] || return 1
  [[ ${w[k+2]} =~ $id_re ]] || return 1
  for entry in "${READ_ONLY_CALLS[@]}"; do
    path="${entry%% *}"; sub="${entry#* }"
    [ "${w[k+1]}" = "$sub" ] || continue
    [ "${w[k]}" = "$path" ] || [ "${w[k]}" = "$HOME/${path#\~/}" ] || continue
    return 0
  done
  return 1
}

# Sets PS_UNREAD_WRAPPER and PS_UNREAD_WHY to the first unread record of the command's reading that
# is not a declared read only call, as ps_unreadable does for the first of all; fails when every one
# is such a call. Read off the reading ps_unreadable has just made, so it costs no second reading.
first_unexcused() {   # $1 = command
  local i="${PS__M_FIRST[$PS__HIT]}" end u
  end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    u="${PS__R_WRAP[$i]}"
    case "$u" in
      *$'\x1d'*)
        if ! read_only_record "$i"; then
          PS_UNREAD_WRAPPER="${u%%$'\x1d'*}"; PS_UNREAD_WHY="${u#*$'\x1d'}"
          return 0
        fi ;;
    esac
    i=$((i + 1))
  done
  return 1
}

# Sets BRACE_WHY to the reason of the first record of the command just read that the reader marked
# as a name, or another word, in braces it cannot work out (wrapper `brace`), and fails when there
# is none.
braced_name() {
  local i="${PS__M_FIRST[$PS__HIT]}" end u
  end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    u="${PS__R_WRAP[$i]}"
    case "$u" in
      brace$'\x1d'*) BRACE_WHY="${u#*$'\x1d'}"; return 0 ;;
    esac
    i=$((i + 1))
  done
  return 1
}

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# Which Mac a refusal is recorded from, the one reading every hook makes (claude-config#2561).
# Missing, the refusal is recorded as from an unknown host, and refused all the same.
. "$HOOK_DIR/lib/this-mac.sh" 2>/dev/null || this_mac_name() { return 1; }
# The one test of a whole number above zero, 00 included as zero (claude-config#1948), for the
# ledger's size, read before any refusal can be recorded. Missing, the ledger is kept at its default
# size for this refusal, and the command is refused like any other this gate cannot judge with all
# it needs.
# shellcheck source=lib/whole-number.sh
{ . "$HOOK_DIR/lib/whole-number.sh" 2>/dev/null && declare -F whole_above_zero >/dev/null; } \
  || { LEDGER_MAX=5000; not_judged "$HOOK_DIR/lib/whole-number.sh, which reads the ledger's size setting, could not be loaded (reinstall the hooks with claude-sync pull)" reader-lib-missing; }
LEDGER_MAX="$(whole_above_zero "$LEDGER_MAX")" || LEDGER_MAX=5000
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null \
  || not_judged "$HOOK_DIR/lib/push-scope.sh, the reader of the command, could not be loaded (reinstall the hooks with claude-sync pull)" reader-lib-missing

command -v python3 >/dev/null 2>&1 \
  || not_judged "python3 is not on PATH, and the command's words are read with it" no-python3

# Taken raw above so the commonest call leaves before anything loads, and cleaned before anything
# parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
parsed="$(ps_parse_payload "$payload" raw)" \
  || not_judged "it could not read the hook payload (neither jq nor python3 could parse it as JSON)" payload-unreadable
cmd="${parsed%%$'\x1f'*}"
[ -n "$cmd" ] || exit 0
# A command holding a word cut by quoting is judged twice, since the tests below ask the
# command's text for a name: as the reader writes it, each such word plain (`"g"it` is git), and
# then as typed (`git"x"` is the word gitx written plain, and holds the name as typed). What
# either judgment refuses is refused.
typed_cmd=""
if [ "$SPLIT" = 1 ] && bp_holds_split "$cmd" command; then
  plain="$(printf '%s' "$cmd" | python3 "$PS_SHELL_WORDS" plain 2>/dev/null)" && [ -n "$plain" ] \
    || not_judged "$PS_SHELL_WORDS could not write out a word of the command that a quote or a backslash cuts" reader-failed
  if [ "$plain" != "$cmd" ]; then typed_cmd="$cmd"; cmd="$plain"; fi
fi
# Judges $cmd and leaves the hook with the answer.
judge() {
  guarded_text "$cmd" || GUARDED=0
  payload_match "$cmd" "$BRACE_TEXT" || BRACED=0
  [ "$GUARDED" = 1 ] || [ "$BRACED" = 1 ] || exit 0
  # The override is read here and honoured below, once the command has been judged, so an override of
  # a real refusal is recorded as one (claude-config#1492). Only a command carrying it pays the reading.
  overridden=0
  ps_has_override "$cmd" "$OVERRIDE" && overridden=1

  ps__read "$cmd"
  case $? in
    0|3) ;;
    *)
      if [ -f "$PS_SHELL_WORDS" ]; then not_judged "$PS_SHELL_WORDS could not read the command" reader-failed; fi
      not_judged "$PS_SHELL_WORDS, the reader of the command, is missing (reinstall the hooks with claude-sync pull)" reader-missing ;;
  esac

  # A name in braces the reader could not work out is refused whatever else the command names
  # (claude-config#5128): what the braces make can be any program, one of the three included. So
  # is a command the reader marked for another word in such braces (claude-config#5178): what they
  # make can be an option or a subcommand of gh, git or rtk, the program itself, or where a cd
  # goes.
  if [ "$BRACED" = 1 ] && braced_name; then
    why_category "$BRACE_WHY"
    if [ "$overridden" = 1 ]; then
      record_refusal brace "$REASON" overridden
      say_record_note
      exit "$OVERRIDDEN_EXIT"
    fi
    record_refusal brace "$REASON" refused
    if [ "$REASON" = brace-word ]; then
      echo "BLOCKED: this command was not run, because $BRACE_WHY. Braces can spell an option, a subcommand or a program that a gate would refuse without the command holding it (--forc{e..e} is --force once the shell has read it), so no gate can judge what this command would run (claude-config#5178). That holds where the command is gh, git or rtk, where it runs what its own words make (a shell, eval, env -S, find, watch, script, parallel), where the braces stand in front of the program's name, and for a cd; braces among the words of any other program are left alone, and so is a word that begins with plain text behind a git command that only reads (git show HEAD~{0..2}). Write each word out in full, with no braces in it, so every gate can read it; one pair of plain words such as {a,b} is read and may stay. If this refusal is wrong, say so and add $OVERRIDE=1 to that one command.${RECORD_NOTE:+ $RECORD_NOTE}" >&2
      exit 2
    fi
    echo "BLOCKED: this command names the program it runs with braces: $BRACE_WHY. Braces can spell git, gh, rtk or any other program without the command holding its name, so no gate can judge what would run, and it is refused whatever else it names (claude-config#5128). Write the program's name out in full, with no braces in it, so every gate can read it. If this refusal is wrong, say so and add $OVERRIDE=1 to that one command.${RECORD_NOTE:+ $RECORD_NOTE}" >&2
    exit 2
  fi
  [ "$GUARDED" = 1 ] || exit 0

  ps_unreadable "$cmd" || exit 0
  # A declared read only call is no unread wrapper (claude-config#1669): the refusal is judged on the
  # first script record that is not one, and a command whose only ones are passes.
  first_unexcused "$cmd" || exit 0
  why_category "$PS_UNREAD_WHY"
  # A declared script call (or subcommand call), with nothing in front but the GH_TOKEN prefix and
  # nothing behind but 2>&1 and pipes into plain filters, whose git, gh and rtk all sit inside
  # arguments quoted whole, is set aside (claude-config#1574, #1610), and since #1492 it may stand
  # beside the command's other pipelines: lib/shell-words.py data_set_aside replaces each such call by
  # `:`, and what is left is judged as if the call were not there. Passed when what is left names none
  # of git, gh and rtk or holds no unread wrapper; otherwise refused for the first unread wrapper it
  # holds, which the gates could not see. A reader that fails or prints nothing sets nothing aside,
  # and a reading of what is left that fails refuses for the wrapper first found.
  if [ "$REASON" = script-file ]; then
    rest="$(printf '%s' "$cmd" | DATA_GUARDED_RE="$GUARDED_TEXT" python3 "$PS_SHELL_WORDS" data-set-aside "${DATA_ARGUMENT_SCRIPTS[@]}" 2>/dev/null)" \
      && [ -n "$rest" ] && {
        guarded_text "$rest" || exit 0
        held_wrapper="$PS_UNREAD_WRAPPER"; held_why="$PS_UNREAD_WHY"
        ps__read "$rest"
        case $? in
          0|3)
            ps_unreadable "$rest" || exit 0
            first_unexcused "$rest" || exit 0
            why_category "$PS_UNREAD_WHY" ;;
          *) PS_UNREAD_WRAPPER="$held_wrapper"; PS_UNREAD_WHY="$held_why" ;;
        esac
      }
  fi
  if [ "$REASON" = script-file ]; then
    # A script is unread only beside git, gh or rtk, so its remedy is to stand apart from them.
    ASK="Run the script in a command of its own, and git, gh and rtk in commands of their own, so every gate can read those; or write out what it runs in full. If this refusal is wrong, say so and add $OVERRIDE=1 to that one command."
    # A declared script refused for its shape is told the shapes it passes in, rather than only to
    # write the command out (claude-config#1610): the remedy is to change the call, not to unwrap it.
    for entry in "${DATA_ARGUMENT_SCRIPTS[@]}"; do
      script="${entry%% *}"
      case "$PS_UNREAD_WHY" in
        *"script file $script,"*|*"script file $HOME/${script#\~/},"*)
          ASK="Its declared call, \`bash $entry\`, passes in its declared shape: run by bash or by its path, piped, if at all, only into grep, head, tail or cut, with git, gh and rtk only inside quoted arguments and nothing in front but GH_TOKEN=\$(gh auth token -u <login>); other commands may stand beside it after ;, && or ||. Run it that way, and anything else as a command of its own. If this refusal is wrong, say so and add $OVERRIDE=1 to that one command."
          break ;;
      esac
    done
  fi
  if [ "$overridden" = 1 ]; then
    record_refusal "$PS_UNREAD_WRAPPER" "$REASON" overridden
    say_record_note
    exit "$OVERRIDDEN_EXIT"
  fi
  record_refusal "$PS_UNREAD_WRAPPER" "$REASON" refused
  case "$PS_UNREAD_WRAPPER" in
    direct) runs="runs a script by its path, whose commands cannot be read before it runs" ;;
    *) runs="runs \`$PS_UNREAD_WRAPPER\` on a command that cannot be read before it runs" ;;
  esac
  echo "BLOCKED: this command $runs: $PS_UNREAD_WHY. It also names git, gh or rtk, so the push, commit, add, merge, issue and rtk gates cannot see what it would run, and it is refused rather than passed unjudged (claude-config#1478). $ASK${RECORD_NOTE:+ $RECORD_NOTE}" >&2
  exit 2
}
if [ -n "$typed_cmd" ]; then
  # In a subshell, so that a reading that passes comes back here for the other one.
  ( OVERRIDDEN_EXIT=90; judge )
  rc=$?
  case "$rc" in
    0) cmd="$typed_cmd" ;;
    90) exit 0 ;;
    *) exit "$rc" ;;
  esac
fi
judge
