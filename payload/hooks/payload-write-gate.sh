#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# payload-write-gate.sh
# Claude Code PreToolUse(Bash|Edit|Write|MultiEdit|NotebookEdit) hook: refuse a payload/ write
# Claude Code PostToolUse(Bash|Monitor) hook: name what a Bash call changed there, by destination
# Claude Code PostToolUseFailure(Bash|Monitor) hook: the same for a call that failed partway
# Claude Code PermissionDenied(Bash|Monitor) hook: drop the note of a call refused before it ran
#
# The first refuses a write under a development checkout's payload/ while the watch daemon could
# revert it, rather than warning about it on the next prompt (claude-config#367). Before a Bash call
# it also notes what an at risk payload/ holds, and after the call the second and third name anything
# written, added or removed there, so a write the command's words could not show (a script file, a
# path built at run time) is still caught, by its destination (claude-config#647). Each end of a
# call this gate hears of removes its note: succeeding, failing, and being refused by auto mode. On
# that last one it only removes the note, saying and deciding nothing (claude-config#3253).
#
# payload-revert-warning.sh already says the right thing: edits to payload/ in a development
# checkout are mirrored over by the watch daemon running from another clone. But it is a
# UserPromptSubmit hook, so it speaks only when Dan sends a message. On 2026-09-10 a session made
# roughly forty tool calls editing payload/LESSONS.md, adding 476 short form lines, before the
# warning was ever printed, and only then took a hold. Had the daemon fired in that window the work
# would have been reverted silently, which is what happened on 2026-09-03 to 84 files.
#
# So the refusal happens at the WRITE, which is the first step that can answer it (L667), and the
# prompt time warning stays for the case this cannot see: a hold that lapses mid session.
#
# It refuses ONLY in the state that loses work: a live watcher, running from a DIFFERENT clone, and
# no hold in force that covers the writing session, in a checkout the daemon can overwrite. A
# session editing the clone the watcher itself runs from is editing the source of the mirror and is
# not at risk, and neither is one holding the watcher off.
#
# A watcher it could NOT READ counts as one that may be live (claude-config#3547): the pid file
# names a process that is running, or that the shell may not even test, and ps could not say what
# it is. That is refused in its own words, which
# name the command that failed, and the clone the watcher runs from cannot be told apart then, so
# only a hold, an own worktree and a plain copy are let through. No watcher is a settled answer: no
# pid file, or one naming a process that is not running or is something else.
#
# The hold has to be the WRITING session's own, or one taken from a terminal, which records no
# session and covers anyone (claude-config#1886). Any session's hold used to do: session B wrote on
# session A's hold, and B's half written files were sent the moment A released. The refusal then
# names whose hold it is and that this session needs its own.
#
# Nor is an agent's linked worktree on a branch other than the default (claude-config#800): the
# daemon never writes into it, and its work reaches main only by a reviewed merge. Both halves
# below, the refusal before a call and the report after it, let it through.
#
# Nor is a plain copy of the tree with no repository around it (claude-config#2705), such as one
# kept in a session notes folder to measure a change in: what the daemon overwrites it reaches
# through the repository, and a copy with none has no route there. Both halves let it through, and
# only on git's own word that there is no repository plus no .git found by looking, so a copy that
# is its own checkout, one inside another work tree, and one git cannot answer for are refused as
# before (lib/sync-clone.sh, sc_is_plain_copy). A call this gate cannot READ is refused there too:
# where it writes is unknown, so the copy it was made from decides nothing.
#
# A destination is judged by its text AND by where it really is (claude-config#3537): the kernel is
# asked for the real path of each one, which sees through a path by disk and file number, a link
# that lives outside payload/ and another letter case of the folder name. A real path that cannot
# be read, and a file with more than one name, are refused in their own words, never let through.
# Making a link is a write, by ln, by the link command or by an inline script.
#
# Three routes more are read, each only ever adding a refusal (claude-config#3689): the command
# string an inline script hands to a shell, read the way that command typed directly is; a
# destination written as a pattern, judged as each file it matches; and the links a script FILE
# the command runs makes. What cannot be told (a string whose program is a value, a string longer
# than is read, a script file that cannot be read, a pattern with more files than are read) is
# refused in words that say so and that say to run the command directly, where this gate can
# read it.
#
# A command is judged in the folder the shell really runs it in (claude-config#3855). The gate
# followed every cd and pushd it met, and a shell undoes some: one in brackets, in a pipeline or
# sent to the background, and a pushd at its popd. Every command is judged again in each folder the
# shell may run it in, beside the reading that was there, so this too only ever adds a refusal.
# With it: xargs running a command that writes is given the words the pipeline before it names,
# and a symbolic link's relative target is read from the folder the link is made in.
#
# A git command is judged in the work tree it names (claude-config#3947): with -C, --work-tree,
# --git-dir, or GIT_WORK_TREE and GIT_DIR written before git on the command. A named folder that
# cannot be read is refused in words of its own, on the terms anything this gate cannot tell is.
#
# A write the words of the command that makes it do not show is read too (claude-config#5331),
# each judged as the same write typed out is: the folders a find deletes or runs a writing command
# in, a write through a name the call sets once to a plain value, the files named by a diff the
# call itself hands to patch or git apply, and, in a script file the command runs, a redirection
# through a name the script sets from its own path and a file a Python script opens to write.
# lib/call-reading.py reads the call for the first three. It is read only by a call that may hold
# one, and where it is missing or holds another reading than this gate asks for, the gate answers
# as it did before it read these writes and says so once to each session (library_said).
#
# A folder change in front of a command does not move what the text of a script file names
# (claude-config#5388). A quoted path in a script file that makes a link is placed in the folder
# the file is run in, as a guess at what the script joins it to. Where the call changes folder
# first and the name it runs is the same file from the folder the call starts in, the guess is
# placed in the starting folder too, so this only ever adds a refusal (same_from, start_guesses).
# That goes down to a script file the file runs in turn. A folder only the shell can work out may
# be the starting folder, so a script file run in one is read as run from the starting folder too.
#
# A cd that may fail leaves the shell where it was (claude-config#5434). A script file the call
# runs after a cd is read as run from every folder the shell may stand in as it reaches it: the
# folder the cd names and, unless && alone joins the cd to the command, the folder the shell was
# in before it. A cd to ~+, ~- or another word only the shell can place is read both ways as well
# (stays). What is read again for this is counted apart from what is read again for a folder only
# the shell can work out, and read after it, so it takes no reading from any other and only ever
# adds a refusal. A call with more to read again than that count, or more folders than are
# followed, is refused whatever it names (stay_call, STAY_UNREAD).
#
# A shell script file that writes to a path it is handed as an argument names the place in the
# command that runs it, never in its own text (claude-config#5400). Where a script file this gate
# reads writes to an argument, that argument as the command hands it is judged as a write, so
# this too only ever adds a refusal (script_arguments, arguments_judged).
#
# A search told to run a program on each file it opens writes where that program does
# (claude-config#5556): rg --pre, also where the option comes from the file RIPGREP_CONFIG_PATH
# names, and git grep -O. The places it searches are judged as the folders of a find that
# deletes are, and the payload folder directly inside each of them as well, unless the program
# ripgrep is handed is one the shared table proves only reads. This too only ever adds a
# refusal (rg_writes, git_grep_hands).
#
# The questions come from lib/sync-clone.sh, shared with the warning hook, so the two cannot come
# to two different answers about whether a hold is in force (L370).
#
# Env:
#   SYNC_WATCH_PID_FILE  the watcher's pid file (default ~/.claude-sync-watch.pid)
#   SYNC_HOLD_FILE       the hold marker (default ~/.claude-sync-hold)
#   PAYLOAD_WRITE_INSTALLED_DIR  the installed config a changed file is compared with (default ~/.claude)
# Override, per this repo's convention, explained to the person first and never silently:
#   SKIP_PAYLOAD_WRITE_CHECK=1 as an inline prefix on a Bash command, for that one command.

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat 2>/dev/null || true)"

# cut_at <text> <character>: CUT_HEAD, the text before the first such character, and CUT_TAIL, the
# text after it, or the whole text when it holds none. ${text%%C*} and ${text#*C} read the same, but
# in bash 3.2 they take time growing with the square of the text's length, and a command holding
# one long word went past this hook's time limit (claude-config#5301). These take linear time.
cut_at(){
  CUT_HEAD="${1/"$2"*/}"
  if [ "${#CUT_HEAD}" -lt "${#1}" ]; then CUT_TAIL="${1:$(( ${#CUT_HEAD} + 1 ))}"; else CUT_TAIL="$1"; fi
}

# nearest_dir <folder>: NEAREST, the folder that walking up from <folder> with dirname stops at: the
# first one that exists, or / or . at the top. The walk runs dirname once per folder of the path,
# each time on the whole path, which a path of thousands of folders makes take minutes where
# dirname takes a path of any length (GNU's does). This walks down from the top instead, with no
# process, and reaches the same folder: a folder exists only where every folder above it does. A
# path longer than 4096 characters is longer than Linux or macOS takes, so nothing past that is
# looked at. An empty <folder>, what macOS's dirname gives for a path too long for it, is ., as
# dirname gives for it.
nearest_dir(){
  local s="$1" n pos=0 end
  if [ -d "$s" ] || [ "$s" = / ] || [ "$s" = . ]; then NEAREST="$s"; return 0; fi
  case "$s" in /*) NEAREST=/ ;; *) NEAREST=. ;; esac
  [ "${#s}" -gt 4096 ] && s="${s:0:4097}"
  n="${#s}"
  while :; do
    while [ "$pos" -lt "$n" ] && [ "${s:$pos:1}" = / ]; do pos=$((pos + 1)); done
    [ "$pos" -lt "$n" ] || return 0
    cut_at "${s:$pos}" /
    end=$((pos + ${#CUT_HEAD}))
    [ -d "${s:0:$end}" ] || return 0
    NEAREST="${s:0:$end}"; pos="$end"
  done
}

# A LIBRARY THIS GATE CANNOT LOAD IS NOT NOTHING TO CHECK (claude-config#1900, L10, L1033).
#
# Both libraries below answer every question this gate asks: whether a watcher could revert the
# write, whether it runs from here, whether a hold covers it, and what the command writes. They were
# sourced with || exit 0 after it, so a hook dir missing either let every payload write through with
# nothing said, which looks exactly like a write nothing could revert. Now the call is refused when
# its raw payload names payload/ at all, since nothing here can read more than that, and the
# refusal names the file. A library that sources but lacks the function asked for (an empty or cut
# short file) is the same failure. After a call there is nothing left to refuse.
# Is this payload one sent after a call has ended, or once it was refused, read from its raw text
# because the readers below may be what failed? Every such event, never only PostToolUse: a failed
# call (PostToolUseFailure) has already run and a refused one (PermissionDenied) never will, so
# neither has anything left to refuse (claude-config#3253).
after_call(){
  case "$payload" in
    *'"hook_event_name":"PostToolUse'*|*'"hook_event_name": "PostToolUse'*) return 0 ;;
    *'"hook_event_name":"PermissionDenied"'*|*'"hook_event_name": "PermissionDenied"'*) return 0 ;;
  esac
  return 1
}

# EACH REFUSAL NAMES THE READINGS THAT MADE IT, AND THE INSTALLED GATE LOGS IT. On the way out of a
# refusal made before a call, lib/payload-write-refusal-log.py says in one last sentence every
# reading that named the refused destination, and writes the refusal to a log that
# tools/payload-gate-replay.sh reads back through two versions of this gate.
#
# THE LOG NEVER DECIDES ANYTHING. It runs after the refusal has been said, in the exit trap, and
# the gate leaves with the code it was leaving with whatever the writer does: a writer missing,
# failing, slow (it bounds its own time) or facing a log it cannot write loses the record and
# nothing else. A call let through, and every exit after a call, runs nothing here.
#
# WHERE: only the installed gate (~/.claude/hooks) logs by itself, to ~/.claude-payload-write-gate-
# refusals, outside ~/.claude so the sync never carries it. A copy run from anywhere else (a
# checkout, a replay) logs nothing unless PAYLOAD_WRITE_REFUSAL_LOG names a folder by its full
# path; any other value counts as none named, and off turns it off. The suites are installed
# beside this gate, so lib/suite-isolation.sh points that variable at a throwaway folder for every
# suite, and planted refusals never push real ones out of a log bounded in size. What a record
# keeps, and how the log is bounded, is said in the writer.
REFUSAL_READING=""
refusing_line=""
GATE_ORIGINS=""
refusal_named(){
  local writer="$HOOK_DIR/lib/payload-write-refusal-log.py" log="${PAYLOAD_WRITE_REFUSAL_LOG:-}" said here installed
  [ -f "$writer" ] || return 0
  # Runs after the gate has answered: with no python3 the refusal stands, unnamed and unlogged.
  command -v python3 >/dev/null 2>&1 || return 0
  case "$log" in
    /*|off) ;;
    *) log="" ;;
  esac
  if [ -z "$log" ]; then
    here="$(cd "$HOOK_DIR" 2>/dev/null && pwd -P)"
    installed="$(cd "${HOME:-/nonexistent}/.claude/hooks" 2>/dev/null && pwd -P)"
    [ -n "$here" ] && [ "$here" = "$installed" ] && log="$HOME/.claude-payload-write-gate-refusals"
  fi
  [ "$log" = off ] && log=""
  said="$(PWG_LOG="$log" PWG_READING="${REFUSAL_READING:-}" PWG_LINE="${refusing_line:-}" PWG_TOOL="${tool:-}" \
    PWG_GATE="$HOOK_DIR/payload-write-gate.sh" PWG_REDACT="$HOOK_DIR/lib/ai-review-common.sh" \
    python3 -B -I "$writer" 3<<<"${GATE_ORIGINS:-}" <<<"${payload:-}" 2>/dev/null)"
  [ -n "$said" ] && printf '\n%s\n' "$said" >&2
  return 0
}
gate_exit(){
  local rc=$?
  if [ "$rc" -eq 2 ] && ! after_call; then
    refusal_named
  fi
  exit "$rc"
}
trap gate_exit EXIT

unloaded(){   # $1 = the library file that could not be loaded
  case "$payload" in *SKIP_PAYLOAD_WRITE_CHECK=1*) exit 0 ;; esac
  after_call && exit 0
  case "$payload" in *payload/*) ;; *) exit 0 ;; esac
  REFUSAL_READING=library
  cat >&2 <<MSG
claude-sync: REFUSED a write that may be under a development checkout's payload/.

payload-write-gate.sh could not load lib/$1 from $HOOK_DIR/lib, and that library is how it tells whether a watch daemon could revert this write and whether a hold covers it. A library this gate cannot load is not a sign there is nothing to check, so a call naming payload/ is refused until it is back. Reinstall the hooks with: claude-sync pull

For one Bash command, and only after reading this: SKIP_PAYLOAD_WRITE_CHECK=1 <the same command>
MSG
  exit 2
}
# shellcheck source=lib/sync-clone.sh
{ . "$HOOK_DIR/lib/sync-clone.sh" 2>/dev/null && declare -F sc_hold_covers >/dev/null && declare -F sc_watcher_possible >/dev/null; } || unloaded sync-clone.sh
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_parse_payload >/dev/null; } || unloaded push-scope.sh
# Taken raw above, for the refusal a missing library gives, and cleaned now, before anything parses
# it: a lone surrogate escape reads as nothing to jq and raises in python3's print (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# Missing, a file differing only by the home placeholder is reported rather than left out, which is
# the safe side of that question.
# shellcheck source=lib/home-token.sh
. "$HOOK_DIR/lib/home-token.sh" 2>/dev/null || true

# WHICH SESSION is writing, because only its own hold protects its writes (claude-config#1886).
# Another session's hold lets this one write today and is released whenever that session is done,
# which sends this session's half written files with it. Read from the payload without python3, so
# the branch below that has none still knows; lib/sync-clone.sh adds CLAUDE_CODE_SESSION_ID.
sid="$(sc_payload_session "$payload")"
# The paragraph that names who does hold the watcher, when it is somebody else, and where this
# message gives the command that takes this session's own hold, in OTHERS_NOTE with the blank line
# that follows it. Empty otherwise, so a message reads exactly as before when nobody else holds.
OTHERS_NOTE=""
others_note(){   # $1 = where the command is in this message
  local s
  OTHERS_NOTE=""
  s="$(sc_hold_others_sentence "$sid")"
  [ -n "$s" ] || return 0
  # Pointed at the command only when another session holds; the same call also says when no hold
  # can count at all because the hold reader is missing, and then no hold would help.
  [ -z "$(sc_hold_others "$sid")" ] || s="$s Take it with $1."
  OTHERS_NOTE="$s

"
}

# A WATCHER THIS GATE COULD NOT READ IS NOT ONE THAT IS ABSENT (claude-config#3547, L10).
#
# Whether a watch daemon is live, and which clone it runs from, is read from the process itself with
# ps, in lib/sync-clone.sh. That reading's failure was discarded, so a ps that could not run (refused
# by a wrapper, missing from PATH) gave an empty answer, every question below read it as no watcher,
# and the write was allowed with nothing said. Found on 2026-11-24, when five cases of
# test-gates-fail-closed.sh about this gate passed a call through under a wrapper that forbade ps.
#
# So every place below asks sc_watcher_possible, which says no only when it is SETTLED that none is
# running. For a watcher that could not be read, the pass for the clone it runs from is not given,
# since that is read from the same command line (sc_is_this_clone is handed an empty one, which
# matches no clone). The passes that do not depend on the watcher stand: a linked worktree on its
# own branch, a plain copy, and a hold of this session's, which is read from its own record and is
# the way on that the refusal names (L111).
#
# The refusal is its own message, never the live watcher's with a word changed, because a message
# may claim only what its check measured (L11) and nothing here saw a watcher. It reads the state
# sc_watcher_possible left, so it is called straight after the reading that refused, with no other
# reading between them.
watcher_seen(){ [ "${SC_WATCHER_STATE:-}" = live ]; }
# The words a refusal of a call it could not read carries about the watcher, in place of @WATCHER@.
WATCHER_SEEN_CLAUSE="a watch daemon is live on this Mac running from another clone"
WATCHER_UNREAD_CLAUSE="whether a watch daemon is live on this Mac could not be read either"
refuse_watcher_unread(){   # $1 = what is refused, as the first line names it; $2 = a paragraph about the call itself, or nothing
  local about=""
  [ -z "${2:-}" ] || about="$2

"
  others_note "the second way below"
  cat >&2 <<MSG
claude-sync: REFUSED $1: this gate could not read whether a watch daemon is live on this Mac.

${about}$(sc_watcher_unread_sentence) A watcher this gate cannot read is not one it can rule out, so the write is refused rather than allowed (claude-config#3547). A live one mirrors ~/.claude up over payload/ and pushes, so an edit made to payload/ in a development checkout is not merged with the config, it is overwritten by it, silently and with no conflict to notice. On 2026-09-03 that reverted 84 files of a day's work in one commit. Which clone a watcher runs from is read the same way, so the clone it runs from is refused with every other until this can be read.

${OTHERS_NOTE}Three ways on, and the first needs nothing:

  1. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  2. Take a hold first, then edit here. A hold is read from its own record, so it counts while the watcher cannot be read:

     claude-sync hold 120 "why you are editing the checkout"

  3. See why it could not be read. Run this in a terminal and fix what it reports:

     $SC_WATCHER_PROBE

A hold expires. When it does, make ~/.claude match what is in the checkout, or a live watcher's next send reverts it.
MSG
  exit 2
}

# THE READER THIS GATE SEES THE TOOL CALL THROUGH, asked before its answer is believed
# (claude-config#480, L490).
#
# Which tool is being called and which files it would write are both read with python3 below. With
# none installed the tool name came back as a dash, the case over it matched nothing, and every
# write under payload/ was allowed with nothing said: an absent reader is the one failure that
# looks exactly like a clean run (L42, L98), and what it was allowing is the loss of a day's work.
#
# What is refused is narrowed to what could be a payload write at all, by the raw payload text,
# because nothing here can read the path out of it: a gate that refused every Edit and every Bash
# call on such a machine is one nobody keeps (L36, L54). The questions that decide whether
# anything is at risk (is there a watcher, does it run from HERE, is it an own worktree, is a hold in
# force) are pure
# shell in lib/sync-clone.sh, so they are asked here exactly as they are below, and a machine where
# nothing could revert the write is not refused.
#
# The same refusal serves a payload python3 is present for and still cannot read (claude-config
# #1900): before it read its stdin in text mode, a byte that is not UTF-8 anywhere in the payload
# raised, the tool name came back as a dash, and the write was allowed. The readers now decode as jq
# does, so that byte is read, and whatever is left that they cannot read is refused here, never
# allowed (L1033). $1 is the paragraph saying why the call could not be read, with @WATCHER@ where
# it speaks of the watcher: which words go there is known only once the watcher has been read, a
# live one seen or one that could not be read either (claude-config#3547).
refuse_unread(){
  case "$payload" in *SKIP_PAYLOAD_WRITE_CHECK=1*) exit 0 ;; esac
  # After a call there is nothing left to refuse, and the check made then needs the note this
  # branch never took.
  after_call && exit 0
  case "$payload" in *payload/*) ;; *) exit 0 ;; esac
  REFUSAL_READING="${REFUSAL_READING:-unread call}"
  unreadable_root="$(sc_clone_root_of "$PWD" 2>/dev/null || true)"
  sc_watcher_possible || exit 0
  if [ -n "$unreadable_root" ]; then
    sc_is_this_clone "$unreadable_root" "$SC_WATCHER_CMD" && exit 0
    sc_is_own_worktree "$unreadable_root" && exit 0
  fi
  sc_hold_covers "$sid" && exit 0
  watcher_seen || refuse_watcher_unread "a write that may be under a development checkout's payload/" "${1//@WATCHER@/$WATCHER_UNREAD_CLAUSE}"
  others_note "the second way below"
  cat >&2 <<MSG
claude-sync: REFUSED a write that may be under a development checkout's payload/.

${1//@WATCHER@/$WATCHER_SEEN_CLAUSE}

${OTHERS_NOTE}A watch daemon mirrors ~/.claude up over payload/ and pushes, so an edit made to payload/ in a development checkout is not merged with the config, it is overwritten by it, silently and with no conflict to notice. On 2026-09-03 it reverted 84 files of a day's work in one commit.

Two ways on, and the first needs nothing:

  1. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  2. Take a hold first, then edit here:

     claude-sync hold 120 "why you are editing the checkout"
MSG
  exit 2
}
if ps_reader_missing python3; then
  refuse_unread "$(ps_reader_absent_why "python3 is not on PATH" "payload-write-gate.sh reads which tool is being called and which files it would write with it, so with python3 absent it cannot tell a write under payload/ from any other write, and @WATCHER@." "python3")"
fi
UNREAD="payload-write-gate.sh could not read this tool call: the hook payload could not be read as JSON, so which tool is being called and which files it would write are unknown, and @WATCHER@. A payload this gate cannot read is not one with nothing in it, so the call is refused rather than allowed (claude-config#1900)."

# Read as jq reads it: a byte that is not UTF-8 becomes U+FFFD rather than raising, on the way in
# and on the way out (claude-config#1900).
fields="$(printf '%s' "$payload" | python3 -c '
import json, re, sys
sys.stdout.reconfigure(errors="replace")
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
if not isinstance(d, dict):
    sys.exit(3)
def f(k):
    v = d.get(k) or "-"
    return re.sub(r"[\t\n]", " ", str(v))
print("\t".join([f("tool_name"), f("cwd"), f("hook_event_name"), f("tool_use_id")]))
' 2>/dev/null)" || refuse_unread "$UNREAD"
IFS=$'\t' read -r tool cwd event use_id <<EOF
$fields
EOF
[ "$cwd" = "-" ] && cwd="$PWD"

# WHERE this gate keeps the note of what payload/ held before a Bash call, read back after it
# (claude-config#647). One set of files per call, removed by the read, so what it keeps cannot grow
# with the number of calls (claude-config#603).
STATE_DIR="${PAYLOAD_WRITE_STATE_DIR:-$HOME/.claude-payload-write-gate}"

# SAID ONCE: the reading of a find, a typed diff, a name set in the call and a script file needs
# lib/call-reading.py (claude-config#5331). Where that file is missing or holds another reading
# than this gate asks for, the gate answers as it did before it read those writes. That is said
# to each session the first time it asks, and again only after the state changes: the record of
# what a session was told is one line in a file named for it, dropped when the library answers
# that session again. A session that starts later has not heard it, so it is told as well.
# The name is made in the shell itself and left in LIBRARY_STAMP: every call that asks the
# library comes through here, and a program started for the name would be paid on each.
library_stamp(){ local s="${sid:-none}"; LIBRARY_STAMP="$STATE_DIR/library.said.${s//[^A-Za-z0-9_.-]/_}"; }
library_said(){
  local why="$1" stamp was="" text
  library_stamp; stamp="$LIBRARY_STAMP"
  [ -r "$stamp" ] && IFS= read -r was < "$stamp"
  [ "$was" = "$why" ] && return 0
  mkdir -p "$STATE_DIR" 2>/dev/null
  printf '%s\n' "$why" > "$stamp" 2>/dev/null || true
  text="claude-sync: the library of the payload write gate, hooks/lib/call-reading.py, is $why, so the gate is answering as it did before it read these writes (claude-config#5331): a find that deletes or runs a command, a diff typed beside patch or git apply, a write through a name set in the same call and a shell script file that writes under its own checkout are not refused before they run. The check after each call still reports what changed under payload. The installed hooks folder is only partly up to date: bring it up to date with ~/claude-config-sync/claude-sync pull. This is said once to each session, until the library changes."
  printf '%s\n' "$text" >&2
  printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": "%s"}}\n' "$text"
}
state_key="$(printf '%s' "$use_id" | tr -c 'A-Za-z0-9_.-' '_')"

# A call can end three ways besides succeeding, and each left its note behind until the day old sweep
# below took it (claude-config#3253): on 2026-11-18 the folder held 261 calls' notes, about 145 KB
# each, every one a call whose end never reached the read. A Bash call that exits non zero is reported
# as PostToolUseFailure, never PostToolUse, so it is read back the same way, since it can write before
# it fails (L480). A Monitor call runs the Bash hooks, so its note is taken, but returns as Monitor
# while its command runs on, so a read when it returns would judge a command that has barely started:
# its note is dropped. A call auto mode refuses before it runs is reported as PermissionDenied and
# has nothing to read back, so its note is dropped too. A refusal by another gate and an interrupt
# nothing reports reach no event, and Claude Code promises none for a refusal by a mod, so the day
# old sweep below is what removes those.
#
# THE PermissionDenied ARM SAYS NOTHING AND DECIDES NOTHING, and that is what lets it be here at all.
# tests/test-sleep-silence.sh holds every hook on that event to the sleep predicate or to an exempt
# entry, and this hook has the entry, which Dan signed off on 2026-11-19 for exactly this: it removes
# this gate's own note for the refused call and prints nothing. So the arm writes to neither stream
# (rm's own complaint included, since a note it cannot remove is the sweep's to take), never prints
# the JSON that would let the call be tried again, and touches only the note of a tool this gate
# takes one for. Anything more it came to say would need the predicate, and both suites run it to
# hold it to this.
case "$event" in
  PostToolUse|PostToolUseFailure)
    [ "$tool" = "Bash" ] || { [ "$use_id" = "-" ] || rm -f "$STATE_DIR/$state_key".*; exit 0; } ;;
  PermissionDenied)
    case "$tool" in
      Bash|Monitor) [ "$use_id" = "-" ] || rm -f "$STATE_DIR/$state_key".* 2>/dev/null ;;
    esac
    exit 0 ;;
esac

# AFTER a Bash call: what changed under a payload/ that was at risk while it ran (claude-config#647).
#
# The command text cannot show every write. A script FILE, a path a program builds at run time, a
# tool nobody listed: each writes where its words do not say, and on 2026-10-04 an agent's python
# edits to payload/mods went past this gate while its one shell redirect was refused. So whatever
# the words could not show is judged by the destination itself, after the fact. It cannot undo the
# write, so it says so plainly and names the one step that protects it now, rather than staying
# quiet about a write the daemon may revert (L11, L98).
if [ "$event" = "PostToolUse" ] || [ "$event" = "PostToolUseFailure" ]; then
  [ "$tool" = "Bash" ] || exit 0
  [ "$use_id" != "-" ] || exit 0
  roots_f="$STATE_DIR/$state_key.roots"
  list_f="$STATE_DIR/$state_key.list"
  [ -f "$roots_f" ] || exit 0
  changed=""
  while IFS= read -r root; do
    [ -n "$root" ] && [ -d "$root/payload" ] || continue
    # Written or replaced since the note: mtime for an edit, ctime for a move, which keeps the moved
    # file's old modification time and would read as untouched by mtime alone.
    changed="$changed$(find "$root/payload" -type f \( -newer "$roots_f" -o -cnewer "$roots_f" \) 2>/dev/null)
"
  done < "$roots_f"
  # Added or removed: the listing now against the listing then.
  now_list="$(while IFS= read -r root; do
    [ -n "$root" ] && [ -d "$root/payload" ] && find "$root/payload" -type f 2>/dev/null
  done < "$roots_f" | LC_ALL=C sort)"
  if [ -f "$list_f" ]; then
    changed="$changed$(printf '%s\n' "$now_list" | LC_ALL=C comm -3 - "$list_f" | sed 's/^[[:space:]]*//')"
  fi
  roots_list="$(cat "$roots_f")"
  # A linked worktree noted before the call whose folder is gone now was removed whole
  # (claude-config#3165, note_worktrees_before). Its files are not edits the daemon could revert,
  # since nothing is left there to revert, so they leave the report below; the ones that had
  # uncommitted changes when the call started are a loss, said apart in say_lost, with no hold
  # advised, since a hold cannot bring back a file that no longer exists. Everything else, the
  # primary checkout and a worktree still there included, is judged exactly as before.
  wt_f="$STATE_DIR/$state_key.wt"; dirty_f="$STATE_DIR/$state_key.dirty"
  gone=""
  if [ -f "$wt_f" ]; then
    while IFS= read -r wroot; do
      [ -n "$wroot" ] || continue
      [ -e "$wroot" ] || [ -L "$wroot" ] || gone="$gone$wroot
"
    done < "$wt_f"
  fi
  dirty_list="$(LC_ALL=C sort -u "$dirty_f" 2>/dev/null)"
  rm -f "$roots_f" "$list_f" "$wt_f" "$dirty_f"
  changed="$(printf '%s\n' "$changed" | sed '/^$/d' | LC_ALL=C sort -u)"
  lost=""
  if [ -n "$gone" ] && [ -n "$changed" ]; then
    # One pass over the list, never a process per file: a removed worktree is the whole payload/.
    in_gone="$(printf '%s\n' "$changed" | GONE="$gone" awk '
      BEGIN { n = split(ENVIRON["GONE"], g, "\n"); for (i = 1; i <= n; i++) if (g[i] != "") p[++m] = g[i] "/payload/" }
      { for (i = 1; i <= m; i++) if (index($0, p[i]) == 1) { print; next } }')"
    if [ -n "$in_gone" ]; then
      lost="$(LC_ALL=C comm -12 <(printf '%s\n' "$in_gone") <(printf '%s\n' "$dirty_list") | sed '/^$/d')"
      changed="$(LC_ALL=C comm -23 <(printf '%s\n' "$changed") <(printf '%s\n' "$in_gone") | sed '/^$/d')"
    fi
  fi
  say_lost(){   # $1 = the exit code when there is no loss to report
    if [ -z "$lost" ]; then exit "$1"; fi
    local ln shown_lost where
    ln="$(printf '%s\n' "$lost" | grep -c .)"
    shown_lost="$(printf '%s\n' "$lost" | awk 'NR <= 20 { print "  " $0 }')"
    [ "$ln" -gt 20 ] && shown_lost="$shown_lost
  ... and $((ln - 20)) more"
    # Only the worktrees a lost file was in: a clean one removed by the same command lost nothing.
    where="$(printf '%s\n' "$lost" | GONE="$gone" awk '
      BEGIN { n = split(ENVIRON["GONE"], g, "\n") }
      { for (i = 1; i <= n; i++) if (g[i] != "" && index($0, g[i] "/payload/") == 1 && !(g[i] in seen)) { seen[g[i]] = 1; o = o (o == "" ? "" : ", ") g[i] } }
      END { print o }')"
    [ "$1" -eq 0 ] || printf '\n' >&2
    cat >&2 <<MSG
claude-sync: $ln file(s) under payload/ had uncommitted changes when this command started, in a worktree whose folder is no longer there ($where):

$shown_lost

If the worktree was removed, those changes went with it, and a sync hold cannot bring them back. A change that was staged stays in the repository's objects until git next prunes them, and git fsck --lost-found lists it; one never staged is not in git at all.
MSG
    exit 2
  }
  [ -n "$changed" ] || say_lost 0
  # Protected since it ran: a hold of this session's own taken meanwhile, or the watcher gone, is
  # what makes it safe now. Another session's hold is not (claude-config#1886), and nor is a
  # watcher that could not be read just now, which is not one that has gone (claude-config#3547).
  # What the report says of the watcher is settled here, straight after the reading, so it claims a
  # live one only when one was seen (L11).
  sc_watcher_possible || say_lost 0
  sc_hold_covers "$sid" && say_lost 0
  if watcher_seen; then
    post_state="with a watch daemon live from another clone and no hold of this session's in force"
    post_daemon="The daemon mirrors ~/.claude up over payload/ and pushes, so these edits can be reverted silently, as 84 files were on 2026-09-03."
    post_probe=""
  else
    post_state="with no hold of this session's in force, and this gate could not read whether a watch daemon is live on this Mac"
    post_daemon="$(sc_watcher_unread_sentence) A live one mirrors ~/.claude up over payload/ and pushes, so these edits can be reverted silently, as 84 files were on 2026-09-03."
    post_probe="

To see why the watcher could not be read, run this in a terminal and fix what it reports:

     $SC_WATCHER_PROBE"
  fi
  # Left out: a file that already matches the installed config, which the daemon mirrors FROM, so
  # it has nothing to revert there (claude-config#1211). On 2026-10-15 a fast forward pull of the
  # checkout right after the same commit was installed listed 27 files, every one identical to its
  # installed copy, and a report wrong whenever a checkout catches up teaches skimming (L36). A
  # file matches when its bytes do, or when the only difference is the home placeholder the install
  # expands, and a removed one when the installed config lacks it too. Anything else is reported,
  # an installed copy merged with local settings included, since a match cannot be shown there.
  installed="${PAYLOAD_WRITE_INSTALLED_DIR:-$HOME/.claude}"
  differ=""; matched=0
  while IFS= read -r f; do
    rel=""
    while IFS= read -r root; do
      case "$f" in "$root/payload/"*) rel="${f#"$root/payload/"}"; break ;; esac
    done <<LOOP_INPUT
$roots_list
LOOP_INPUT
    inst="$installed/$rel"
    if [ -n "$rel" ] && {
      { [ ! -e "$f" ] && [ ! -e "$inst" ]; } ||
      { [ -f "$f" ] && [ -f "$inst" ] && { cmp -s "$f" "$inst" ||
        { [ -n "${HOME_TOKEN:-}" ] && grep -Iq -F -- "$HOME_TOKEN" "$f" 2>/dev/null &&
          home_detok "$installed" < "$f" | cmp -s - "$inst"; }; }; }
    }; then matched=$((matched + 1)); else differ="$differ$f
"; fi
  done <<LOOP_INPUT
$changed
LOOP_INPUT
  changed="$(printf '%s' "$differ" | sed '/^$/d')"
  [ -n "$changed" ] || say_lost 0
  n="$(printf '%s\n' "$changed" | grep -c .)"
  shown="$(printf '%s\n' "$changed" | awk 'NR <= 20 { print "  " $0 }')"
  [ "$n" -gt 20 ] && shown="$shown
  ... and $((n - 20)) more"
  [ "$matched" -gt 0 ] && shown="$shown

  $matched more already matched the installed config at $installed, so the daemon has nothing to revert there, and are left out."
  others_note "the command below"
  cat >&2 <<MSG
claude-sync: $n file(s) changed under a development checkout's payload/ while that command ran, $post_state. What was measured is what changed while it ran, so another session or a parallel command writing there at the same moment would show here too:

$shown

${OTHERS_NOTE}Nothing in the command's words showed those writes, so they could not be refused before it ran. $post_daemon Protect them now, before anything else:

     claude-sync hold 120 "why you are editing the checkout"

Then make ~/.claude match the checkout before the hold expires, or the next send reverts them.$post_probe
MSG
  say_lost 2
fi

# WHICH FILES this call would write. Two shapes, because two kinds of tool call write a file and
# only covering the first would leave the gate silent on the way most of this session's own edits
# were actually made (L247).
targets=""
case "$tool" in
  Edit|Write|MultiEdit|NotebookEdit)
    # A reader that fails here is refused rather than taken for a call that writes nothing
    # (claude-config#1900, L1033).
    targets="$(printf '%s' "$payload" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
ti = d.get("tool_input") or {}
seen = []
for key in ("file_path", "notebook_path"):
    v = ti.get(key)
    if v:
        seen.append(v)
for e in (ti.get("edits") or []):
    v = (e or {}).get("file_path")
    if v:
        seen.append(v)
for v in seen:
    print(v)
' 2>/dev/null)" || refuse_unread "$UNREAD"
    ;;
  Bash)
    cmd="$(ps_parse_payload "$payload" raw 2>/dev/null)" || refuse_unread "$UNREAD"
    cut_at "$cmd" $'\x1f'; cmd="$CUT_HEAD"
    [ -n "$cmd" ] || exit 0
    # The documented override, honoured before anything else, so the person who has read the
    # message can get past it for one command.
    case "$cmd" in *SKIP_PAYLOAD_WRITE_CHECK=1*) exit 0 ;; esac
    # Nothing can revert anything with no watcher, so none of the reading below is paid for then.
    # Only when that is settled: a watcher that could not be read is read on (claude-config#3547).
    sc_watcher_possible || exit 0
    # Only the paths in a WRITE POSITION, never every payload path in a command that happens to
    # contain a redirect somewhere. The command cat payload/x 2>/dev/null holds both and writes nothing, and
    # reading is the overwhelming majority of what a session does in a checkout: a gate that refused
    # those would be turned off within the hour (L36, L104).
    #
    # Judged by the DESTINATION (claude-config#647): a relative path is resolved against where the
    # command actually runs, the session's directory or a cd earlier in the same command, so a
    # write made from inside payload/ counts whether or not its words say payload.
    #
    # The reading is held in a variable and handed to python3 on descriptor 3, never as the word
    # after -c. Linux starts no program given one argument of 131072 bytes or more, and the reading
    # is longer than that: as one word it never started there, and every call that reached it was
    # refused unread, or let through where its words did not say payload/. The variable is never
    # exported, since a setting of the environment is held to the same length. Its name ends in _PY
    # so that the scans of inline programs still read it as one.
    WRITE_READING_PY='
import importlib.util, os, re, sys

sys.stdout.reconfigure(errors="replace")
cmd = sys.stdin.buffer.read().decode("utf-8", "replace")
GIT_WRITERS = ("checkout", "restore", "rm", "mv")
# Which git subcommand a command runs is read by lib/shell-words.py (git_command), the one reading
# of git every gate asks (claude-config#1188): past assignments, rtk, env and sudo, and the options
# git takes itself. With that file missing, any command naming git and a subcommand that writes is
# taken for it, the reading that sees more writes, never fewer (L42).
try:
    _spec = importlib.util.spec_from_file_location("shell_words", os.environ["PS_SHELL_WORDS"])
    _sw = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(_sw)
    git_command, GIT_VALUED = _sw.git_command, _sw.GIT_VALUED
    read_settings = _sw.command_settings
    shlex_split = getattr(_sw, "shlex_split", None)
except Exception:
    GIT_VALUED = {"-C"}
    read_settings = None
    shlex_split = None
    def git_command(words):
        names = [w.lstrip("({").split("/")[-1] for w in words]
        for k, w in enumerate(words):
            if "git" in names and w in GIT_WRITERS:  # gh-reader: the crude reading, when there is no other
                return (w, [], words[k + 1:])
        return None
# The writes a call does not show in the words of the command that makes them are read by
# lib/call-reading.py (claude-config#5331): what a find deletes or hands a command, the files a
# diff names, a write through a name the call sets.
#
# It is read the first time a reading asks it for something, never before: python reads its
# source afresh for every call that asks, and most calls hold no find, no name set and no typed
# diff. A file that is missing, or that holds another reading of these writes than
# the one this gate was written against (a sync can leave a newer gate beside an older lib
# folder), is not asked: the gate then answers as it did before it read these writes, and says so
# (LIBRARY, said once by the shell below). Refusing instead would refuse every read that sets a
# name before it, which is no answer about the write.
WRITES_READING = 1
LIBRARY = [""]
class LibraryUnfit(Exception):
    pass
class _Library(object):
    loaded = None
    def __getattr__(self, name):
        kind = type(self)
        if kind.loaded is None:
            try:
                spec = importlib.util.spec_from_file_location("call_reading", os.environ["PW_CALL_READING"])
                module = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(module)
            except Exception:
                kind.loaded = False
                LIBRARY[0] = "unreadable" if os.path.exists(os.environ.get("PW_CALL_READING", "")) else "missing"
            else:
                if getattr(module, "WRITES_READING", None) == WRITES_READING:
                    kind.loaded, LIBRARY[0] = module, "ok"
                    # The library reads a git command by the reading loaded above, never by one
                    # of its own, and is spared loading that file a second time.
                    module.GIT_COMMAND = [git_command]
                    # And splits a word by the reading that takes a long word in linear time.
                    if shlex_split is not None:
                        module.SHLEX_SPLIT = [shlex_split]
                    # And is told what ripgrep reads from its options file (rg_config, below),
                    # for a search it reads typed out or through a name the call sets.
                    module.RG_CONFIG = [rg_config()]
                elif getattr(module, "WRITES_READING", 0) > WRITES_READING:
                    kind.loaded, LIBRARY[0] = False, "newer than the gate"
                else:
                    kind.loaded, LIBRARY[0] = False, "older than the gate"
        if kind.loaded is False:
            raise LibraryUnfit(LIBRARY[0])
        return getattr(kind.loaded, name)
_cr = _Library()

def command_settings(words):
    """The settings a command gives git, for the folders they name, asked of the reading that finds
    git (lib/shell-words.py command_settings), so a setting is never taken for the program. With
    that reading missing or failing, every word before the first subcommand that writes is given
    for the settings among them: more words than the settings there are, never fewer. A reading
    left to fail here would be refused only for a command holding payload/ (refuse_unread), so a
    checkout of the bare word payload in a folder a setting names would go through."""
    if read_settings:
        try:
            return read_settings(words)
        except Exception:
            pass
    cut = next((k for k, w in enumerate(words) if w in GIT_WRITERS), len(words))
    return list(words[:cut])

cwd = os.environ.get("GATE_CWD") or os.getcwd()

# WHICH READINGS NAMED EACH DESTINATION. The list holds what it always held, in the same order;
# beside it, each destination is noted with every reading that named it, in the order they named
# it, which the refusal names and its log keeps. A reading that names a destination already listed
# asks whether it is in the list before adding it, so that question notes it too. READING_NOW is
# set where each reading starts. Nothing is judged from the note.
READING_NOW = ["commands"]
FILES_OPENED = []
class Destinations(list):
    def __init__(self):
        super().__init__()
        self.by = {}
    def note(self, t):
        named = self.by.setdefault(t, [])
        if READING_NOW[0] not in named:
            named.append(READING_NOW[0])
    def append(self, t):
        self.note(t)
        super().append(t)
    def __contains__(self, t):
        found = super().__contains__(t)
        if found:
            self.note(t)
        return found
targets = Destinations()

# A directory only the shell can work out (a cd to a variable, or to an OLDPWD this cannot know) is
# kept as its words behind this mark, never taken for the directory it was moved from: that let a
# write after cd $P be judged where the session was and let through (claude-config#2128).
UNKNOWN = "\x00"
SHELL_VALUE = re.compile(r"\$[A-Za-z_{(0-9@*#?$!-]|`")
HOME = os.environ.get("HOME", "")

def place(tok, base):
    """Where tok names, read from base as the shell reads it: (path, True), or (its words, False)
    when only the shell can work it out. HOME is the same for this hook and the command, and PWD is
    the directory the command runs in, so both are expanded; any other value is not guessed at."""
    tok = tok.strip().strip("\"\x27")
    if not tok:
        return None, True
    if tok.startswith("~"):
        tok = os.path.expanduser(tok)
    if HOME:
        tok = re.sub(r"\$(?:HOME|\{HOME\})(?![A-Za-z0-9_])", lambda m: HOME, tok)
    known = not base.startswith(UNKNOWN)
    if known:
        tok = re.sub(r"\$(?:PWD|\{PWD\})(?![A-Za-z0-9_])", lambda m: base, tok)
    elif not tok.startswith("/"):
        return base[len(UNKNOWN):].rstrip("/") + "/" + tok, False
    if SHELL_VALUE.search(tok):
        return tok, False
    if not tok.startswith("/"):
        tok = os.path.join(base, tok)
    return os.path.normpath(tok), True

def resolve(tok, base):
    p, known = place(tok, base)
    if not p:
        return None
    if known:
        return p
    # A value only the shell knows. Counted only when its words name payload, as before, and then
    # judged as the payload write it may be, marked with a leading ? (claude-config#2128).
    # In any letter case: on a volume that does not tell case apart, PAYLOAD is the same folder
    # (claude-config#3537).
    return "?" + p if re.search(r"(^|/)payload(/|$)", p, re.I) else None

def move(dest, base):
    """Where a cd to dest leaves the commands after it: a path, or the words behind UNKNOWN."""
    if dest == "-":
        return UNKNOWN + "-"
    p, known = place(dest, base)
    if not p:
        return base
    return p if known else UNKNOWN + p.lstrip(UNKNOWN)

def unfolded(tok, base):
    """tok from base with its .. steps kept, when it has any and its place is known, or None. The
    reading above folds a/b/.. into a by its words; where b is a link to a folder elsewhere the
    system climbs out of THAT folder, so the path is also judged as written (claude-config#3537)."""
    if ".." not in re.split(r"/+", tok.strip().strip("\"\x27")):
        return None
    p, known = place(tok, base)
    if not p or not known:
        return None
    raw = tok.strip().strip("\"\x27")
    if raw.startswith("~"):
        raw = os.path.expanduser(raw)
    if HOME:
        raw = re.sub(r"\$(?:HOME|\{HOME\})(?![A-Za-z0-9_])", lambda m: HOME, raw)
    raw = re.sub(r"\$(?:PWD|\{PWD\})(?![A-Za-z0-9_])", lambda m: base, raw)
    return raw if raw.startswith("/") else os.path.join(base, raw)

def add(tok, base, written=True):
    if isinstance(tok, Held):
        HELD.append((str(tok), base))
        return
    if isinstance(tok, Below):
        there, known = place(tok, base)
        if not (there and known and os.path.isdir(there)):
            return
    p = resolve(tok, base)
    if p:
        targets.append(marked(p, written))
        raw = unfolded(tok, base)
        if raw and raw != p:
            targets.append(marked(raw, written))

# A quoted word in a script that writes, which may be a path and does not name payload: judged
# only by where it REALLY is, never by its words, so a link into payload or a file named by disk
# and file number is still seen (claude-config#3537). Behind this mark the step after this reading
# asks where it really is and drops it unless that is under a payload folder, cannot be read, or is
# a file with more than one name: the script may be writing there, as a quoted payload path is
# taken for a write. Text that only looks like a path ("text/plain", a web address) names nothing,
# which is an answer, so it refuses nothing.
MAYBE = "\x03"
# THE TEXT A SYMBOLIC LINK HOLDS (claude-config#3775). ln -s A B writes B, and A is only the text B
# holds. Behind this mark a path is still judged by where it is, by its words and by its real
# path, since a link into a payload folder is a second name for it; it is never judged for how
# many names the file there has, because making the link writes nothing through any of them.
TEXT = "\x05"
# THE PATH A SYMBOLIC LINK IS MADE AT (claude-config#5433). ln -sf A B writes B itself: where a
# link stands at B already, that link is what is replaced, and nothing is written through it.
# Behind this mark a path is judged as any written path is, by its words and by where it really
# is. The one difference is the count of names: of a file a link standing there points at it is
# let off where every name of that file is read, as it is of the text of the link (TYPED, below).
# Placed so only by a link command typed directly, and let off only where the call holds nothing
# else (NOT_ALONE, below).
OWN = "\x07"
# THE TEXT OF A LINK A COMMAND TYPED DIRECTLY MAKES (claude-config#5433). Judged as the text a
# symbolic link holds is, but for the count of names: a link to a file is one more way to write
# it. So behind this mark the count is let off only where every name of the file is read
# (names_all_here, in the step that asks where a path really is). A system tool has all of its
# names beside it. A second name of a payload file does not, and is refused as a file with more
# than one name is.
TYPED = "\x08"
# A CALL THAT HOLDS MORE THAN LINK COMMANDS (claude-config#5433). The count of names refuses a
# call holding a link to a file with several names whole, whatever else the call does, and what
# else it does may write a payload file in a way this gate does not read: a program it does not
# know, a script, a path put together when the call runs. No reading of the call can rule that
# out. So this mark, alone on a line, says no link of the call is let off the count: it is given
# for every call that is not symbolic link commands alone (links_alone).
NOT_ALONE = "\x0b"
# THE LINK COMMANDS OF A CALL THAT IS LINK COMMANDS ALONE (claude-config#5433). A link one command
# makes can turn the folder another command makes its link in into another folder. So behind
# this mark each command of such a call is given whole, on a line of its own: its number in the
# call, whether it may replace a folder or a link to one standing at its last name, the name its
# links are made at or in, and the texts they hold, with a tab between. The step that asks where
# a path really is lets no link of the call off the count unless every one of them is made
# where it reads (placed_apart, there).
LINKS = "\x0c"
def marked(p, written):
    """p behind the mark of its kind of write: none for a file written (True), TEXT for the text
    a symbolic link holds (False), and the mark itself for any other kind (OWN, TYPED)."""
    return p if written is True else (TEXT if written is False else written) + p
def as_typed(kind):
    """The kind of a name of a link a command typed directly makes: TYPED where it is the text
    the link holds, and the kind it was given anywhere else."""
    return TYPED if kind is False else kind
def add_maybe(tok, base, written=True):
    p, known = place(tok, base)
    if p and known:
        raw = unfolded(tok, base)
        targets.append(MAYBE + marked(raw or p, written))

# Every line is read as shell, a heredoc body line included (Dan, 2026-11-02, "Also read heredoc
# text", claude-config#2080). A body is data the shell never runs, so the text a > b in one can be refused
# as a redirect; that was chosen over a reading of where a body ends that could ever hide a command
# after it, as the pattern this gate kept did with <<E"OF", <<END-OF and a << inside a quoted string.
# Where a body really ends is read by lib/shell-words.py, below, for the commands the shell runs.
#
# Some kinds of text are not read so, each a row of the one table every reading takes its text
# from (TEXT_KINDS, below), among them these. The inside of a longer string of an inline Python script, whose code
# is still read as before (claude-config#5081, script_strings_as_text, below). The single quoted
# arguments of a plain printf or echo (claude-config#3152,
# printed_as_text, below). And (Dan, 2026-11-11, the middle path, claude-config#2722): a body only cat or tee copies
# into files named on the command line is text, so the paths it names are not write targets. Where
# that command writes is still judged, from its own words, and the substitutions the shell runs in
# an unquoted body are still read as commands below. Every other consumer (a shell, sh -s, python,
# xargs, eval, a function, any command not known here) has its body read as before: a consumer that
# cannot be told is read. On 2026-11-10 a cat append to a session notes file was refused for the
# payload paths its text named in backticks.
# A command that could make cat or tee something else, or send what it writes on to a shell, is
# never narrowed: a function or alias of either, a change to PATH or the command hash, or a
# process substitution anywhere in it. Anywhere but the bodies being copied, when their end marker
# is quoted: the shell expands nothing in one, so its words define nothing. On 2026-11-11 a cat
# append to a session notes file was refused because its text said "function" (claude-config#2789).
# An unquoted body is expanded, so its words are still read.
NOT_A_PLAIN_COPY = re.compile(r"[<>]\(|\bfunction\b|\balias\b|\bhash\b|\b(?:PATH|path)\+?=|(?:^|[\s;&|(){}])(?:cat|tee)\s*\(\s*\)")

def copy_targets(text, by_path=False):
    """The files a cat or tee command copies its input into, from its own words, or [] when text is
    not such a command: cat with its output sent to a file, or tee naming one, and nothing else.
    by_path takes cat named by its full path (CAT_PATHS) for cat as well."""
    try:
        toks = _sw.shell_tokens(text)
    except Exception:
        return []
    if not toks or (toks[0] not in ("cat", "tee") and not (by_path and toks[0] in CAT_PATHS)):
        return []
    head, files, to_file, i = "tee" if toks[0] == "tee" else "cat", [], False, 1
    while i < len(toks):
        t = toks[i]
        if re.fullmatch(r"[0-9]*<<-?", t):          # the heredoc itself, and its end marker
            i += 2
            continue
        if t in (">", ">>", "1>", "1>>"):
            if i + 1 >= len(toks):
                return []
            files.append(toks[i + 1])
            to_file = True
            i += 2
            continue
        if re.fullmatch(r"(?:2>>?|[0-9]*<)", t):    # stderr, or an input, read as a redirect as ever
            i += 2
            continue
        if any(c in t for c in "<>&|;()`$"):
            return []                                # any other operator or value: cannot be told
        if head == "tee" and not t.startswith("-"):
            files.append(t)
        i += 1
    if head == "cat" and not to_file:
        return []
    return files

def copied_as_text(cmd):
    """cmd with the body of each heredoc only cat or tee copies into a named file blanked, its line
    breaks kept, or cmd unchanged wherever that cannot be read (claude-config#2722)."""
    if "<<" not in cmd or "\n" not in cmd:
        return cmd
    try:
        parts, spans, heredocs = [], [], []
        _sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans)
    except Exception:
        return cmd
    if len(heredocs) != len(spans):
        return cmd
    out, rest_of_it = list(cmd), list(cmd)
    for (opener, start, end), (quoted, _, _) in zip(spans, heredocs):
        part = next((p for p in parts if any(o[0] == opener for o in p["openers"])), None)
        # Only a command the session shell runs itself, its output not piped on to another.
        if part is None or part["scope"] != (0,) or part["how"] == "|":
            continue
        files = copy_targets(cmd[part["start"]:part["end"]])
        if not files:
            continue
        # A file it writes that the command names again anywhere else may be run (a script written
        # and then run), so that body is read.
        rest = cmd[:part["start"]] + cmd[part["end"]:start] + cmd[end:]
        if any(os.path.basename(f.rstrip("/")) in rest for f in files):
            continue
        for k in range(start, end):
            if out[k] != "\n":
                out[k] = " "
                if quoted:
                    rest_of_it[k] = " "
    if NOT_A_PLAIN_COPY.search("".join(rest_of_it)):
        return cmd
    return "".join(out)

# The single quoted arguments of printf and echo are text the command prints, as the body of a
# heredoc cat or tee copies is (claude-config#3152). The lines below read every line of a command as
# shell, so a quoted argument holding a line that began "> payload/..." was taken for a redirect: on
# 2026-11-17 a printf appending to a notes file was refused for one. Such text is blanked, its line
# breaks kept, only where nothing can run it: a printf or echo the session shell runs itself, at the
# top of the command, with nothing in the command piping, saving (printf -v, eval), redefining
# (a function, alias, hash or PATH change) or wrapping (a compound command, exec, coproc, a process
# substitution) anything, and every file it writes named plainly (no value or pattern only the shell
# can work out) and not named again in the command. Where it writes, and a
# redirect target written in quotes, are read as ever. Anything else keeps every line read. A
# backquote inside the single quotes is text too, so only one outside them keeps the lines read
# (claude-config#3184): Markdown text nearly always holds one.
PRINTER = re.compile(r"\s*(?:printf|echo)(?=\s|$)")
COMPOUND = re.compile(r"\s*(?:[{}]|then|do|done|fi|else|elif|if|while|until|for|case|esac|select|[A-Za-z_][A-Za-z0-9_-]*\s*\(\s*\))(?=\s|$|;|\()")
RUNS_TEXT = re.compile(r"\b(?:eval|exec|coproc)\b|(?:^|[\s;&|(){}])(?:printf|echo)\s*\(\s*\)")
UNREAD_FORMS = ("$(", "`", "${", "$\x27", "<(", ">(")

def single_quoted(text):
    """(start, end) of the inside of each single quoted string in text as bash reads it, leaving out
    the word after a redirection, or None when a quote never closes."""
    spans, i, n = [], 0, len(text)
    in_dq, target, seen = False, False, False
    while i < n:
        c = text[i]
        if in_dq:
            if c == "\\":
                i += 2
                continue
            if c == "\"":
                in_dq = False
            i += 1
            continue
        if c == "\\":
            seen = True
            i += 2
            continue
        if c in "<>":
            target, seen = True, False
            i += 1
            continue
        if c in " \t\n":
            if target and seen:
                target = False
            i += 1
            continue
        seen = True
        if c == "\"":
            in_dq = True
        elif c == "\x27":
            j = text.find("\x27", i + 1)
            if j < 0:
                return None
            if not target:
                spans.append((i + 1, j))
            i = j
        i += 1
    return spans

def written_files(text):
    """The files text redirects its output into, from its own words, or None when it cannot be read."""
    try:
        toks = _sw.shell_tokens(text)
    except Exception:
        return None
    return [toks[k + 1] for k in range(len(toks) - 1) if re.fullmatch(r"[0-9&]*>[>|&]?", toks[k])]

def printed_as_text(cmd):
    """cmd with the single quoted arguments of each plain printf or echo blanked, line breaks kept,
    or cmd unchanged wherever that cannot be read (claude-config#3152)."""
    if "\x27" not in cmd:
        return cmd
    try:
        parts = []
        _sw.commands(cmd, parts=parts)
    except Exception:
        return cmd
    if any(p["how"] == "|" or COMPOUND.match(cmd[p["start"]:p["end"]]) for p in parts):
        return cmd
    out = list(cmd)
    for p in parts:
        text = cmd[p["start"]:p["end"]]
        if p["scope"] != (0,) or p["inner"] or p["openers"] or not PRINTER.match(text):
            continue
        spans, files = single_quoted(text), written_files(text)
        if not spans or files is None:
            continue
        # A backquote inside single quotes is a character printed, not a substitution, so only one
        # outside them stops the text being read as text (claude-config#3184). The other forms are
        # looked for across the whole command, quotes included, as before.
        unquoted = list(text)
        for a, b in spans:
            unquoted[a:b] = " " * (b - a)
        if "`" in "".join(unquoted) or any(f in text for f in UNREAD_FORMS if f != "`") \
                or re.match(r"\s*printf(?:\s.*)?\s-v", text, re.S):
            continue
        # A file named by a value or a pattern only the shell can work out may be the one run after.
        if any(re.search(r"[$`*?\[]", f) for f in files):
            continue
        rest = cmd[:p["start"]] + cmd[p["end"]:]
        if any(os.path.basename(f.rstrip("/")) in rest for f in files):
            continue
        for a, b in spans:
            for k in range(p["start"] + a, p["start"] + b):
                if out[k] != "\n":
                    out[k] = " "
    narrowed = "".join(out)
    if NOT_A_PLAIN_COPY.search(narrowed) or RUNS_TEXT.search(narrowed):
        return cmd
    return narrowed

# Commands whose arguments ARE what they write. Scanned per segment, in order, so a read in one
# segment is not blamed on a write in the next, and a cd moves where the rest resolve.
WRITERS = ("tee", "cp", "mv", "rm", "touch", "mkdir", "patch", "install", "rsync", "truncate",
           "ln", "link", "ditto", "unlink", "rmdir")

# WHAT A COMMAND WRITES, ASKED IN ONE PLACE (claude-config#3775). The three functions below were
# the body of the loop that judges a typed command. They are functions so that a command an inline
# script runs from a list of words is asked the same questions by the same code, never by patterns
# kept beside it: two reviews in a row each found a typed form such patterns did not mirror.
def past_launchers(words):
    """The command name and the arguments of a command, past the launchers that run the command
    after them: sudo, env, nohup, timeout, xargs and the rest (lib/shell-words.py RUNNERS,
    claude-config#1478), so sudo cp x payload/y is the copy it runs."""
    try:
        past = _sw.command_rest(" ".join(words))[0].split() or words
    except Exception:
        past = words
    return past[0].lstrip("(").rsplit("/", 1)[-1], past[1:]

# THE FOLDER A GIT COMMAND NAMES (claude-config#3947).
#
# Git writes in its work tree, and a command can name one four ways besides -C: --work-tree,
# GIT_WORK_TREE written before git, and --git-dir or GIT_DIR, whose git folder may be set to a
# work tree of its own (core.worktree). A path was read from -C alone, so the same checkout of
# payload/ named any other way was judged where the session is and let through.
#
# Git reads a path from the folder the command runs in when that folder is inside the work tree,
# and from the top of the work tree otherwise. A path is judged in the work tree only in the second
# case, and beside the reading that was there, so this only ever adds a refusal. A git folder named
# with no work tree writes in the folder the command runs in unless its own settings name another,
# which only git reads in full, so git is asked. A folder that cannot be read (a value only the
# shell knows, a git folder git cannot answer for) is given as one entry behind UNREAD_FOLDER,
# holding what is refused, why and what to do instead, for the caller to note as untold.
UNREAD_FOLDER = "\x06"
ASKED_TREES = {}

def asked_tree(gitdir, base):
    """The work tree git gives a git folder named with no work tree, asked from the folder the
    command runs in, or None when git cannot say."""
    if (gitdir, base) not in ASKED_TREES:
        top = None
        try:
            import subprocess
            r = subprocess.run(["git", "--git-dir=" + gitdir, "rev-parse", "--show-toplevel"],
                               cwd=base, capture_output=True, timeout=5)
            line = r.stdout.decode("utf-8", "replace").strip()
            if r.returncode == 0 and line.startswith("/") and "\n" not in line:
                top = line
        except Exception:
            top = None
        ASKED_TREES[(gitdir, base)] = top
    return ASKED_TREES[(gitdir, base)]

def named_tree(front, before, base):
    """The work tree a git command names, read from base, the folder git runs in: (tree, None),
    (None, None) when it names none, or (None, (how it was named, why it could not be read, what
    to do instead)). front is the options git itself takes before the subcommand, before the
    settings the command gives git (command_settings), or words holding them. An option on the
    command is the one git takes over a setting written before it."""
    tree = gitdir = None
    for w in before:
        name, eq, value = w.lstrip("({").partition("=")
        value = value.strip("\"\x27")
        # NAME+=value gives git what the name held with value after it (claude-config#4873): written
        # here with ${NAME} in front, which only the shell can work out, so the folder is refused
        # as unread and never taken for the one the command runs in.
        adds = name.endswith("+")
        if adds:
            name, held = name[:-1], "${%s}%s" % (name[:-1], value)
        how = "%s%s=%s" % (name, "+" if adds else "", value)
        if eq and value and name == "GIT_WORK_TREE":
            tree = (held if adds else value, how)
        elif eq and value and name == "GIT_DIR":
            gitdir = (held if adds else value, how)
    flagged = {}
    for i, w in enumerate(front):
        for flag in ("--work-tree", "--git-dir"):
            value = None
            if w == flag and i + 1 < len(front):
                value = front[i + 1]
            elif w.startswith(flag + "="):
                value = w[len(flag) + 1:]
            if value and value.strip("\"\x27"):
                flagged[flag] = (value.strip("\"\x27"), flag + "=" + value.strip("\"\x27"))
    tree = flagged.get("--work-tree", tree)
    gitdir = flagged.get("--git-dir", gitdir)
    if tree:
        p, known = place(tree[0], base)
        if known:
            return p, None
        return None, (tree[1], "%s holds a value only the shell can work out (a variable or a command\x27s "
                      "output), or is written from a folder that does." % tree[1],
                      "Write that folder out in full, so the write can be judged where it really lands.")
    if not gitdir:
        return None, None
    way = ("Name the work tree too, with --work-tree and its folder written out in full, so the "
           "write can be judged where it really lands.")
    p, known = place(gitdir[0], base)
    if not known or base.startswith(UNKNOWN):
        return None, (gitdir[1], "%s names no work tree, and holds a value only the shell can work out (a "
                      "variable or a command\x27s output) or is written from a folder that does, so which "
                      "work tree that git folder is set to cannot be asked." % gitdir[1], way)
    top = asked_tree(p, base)
    if top:
        return top, None
    return None, (gitdir[1], "%s names no work tree, and git could not say which work tree that git folder "
                  "is set to." % gitdir[1], way)

def within(folder, tree):
    """Whether folder is tree or below it, by their real paths, which is how git compares them."""
    a, b = os.path.realpath(folder), os.path.realpath(tree).rstrip("/")
    return a == b or a.startswith(b + "/")

def tree_top(folder):
    """The top of the checkout a folder is in, by the .git it holds, or None."""
    d = folder
    while d and d != "/":
        if os.path.lexists(os.path.join(d, ".git")):
            return d
        d = os.path.dirname(d)
    return None

def git_writes(found, base, before=()):
    """Each path a git command rewrites, with the directory it resolves in. found is what
    git_command read: the subcommand, the options before it and the words after it. before is
    the settings the command gives git (command_settings), for the folders they name. A command
    whose folder cannot be read adds one entry behind UNREAD_FOLDER (above)."""
    gbase, (sub, front, rest) = base, found
    # Past the options git itself takes to the subcommand: -C names the directory the paths
    # resolve against, and the others that take a value are not the subcommand.
    i = 0
    while i < len(front):
        if front[i] == "-C" and i + 1 < len(front):
            gbase = move(front[i + 1], gbase)
        i += 2 if front[i] in GIT_VALUED else 1
    from_top = False
    if sub == "grep":
        # A search that opens the files that match in a program writes where it searches
        # (git_grep_hands, claude-config#5556).
        rest, from_top = git_grep_hands(rest)
    elif sub not in GIT_WRITERS:
        return []
    # checkout and restore name a branch or commit before the -- separator, and only the paths
    # after it are rewritten; a bare git checkout main switches branches and names no path.
    if sub == "restore":
        # --staged alone rewrites the index, never the file; -s/--source names a commit.
        if ("--staged" in rest or "-S" in rest) and not ("--worktree" in rest or "-W" in rest):
            rest = []
        kept, skip = [], False
        for w in rest:
            if skip:
                skip = False
            elif w in ("-s", "--source"):
                skip = True
            elif w != "--":
                kept.append(w)
        rest = kept
    elif sub == "checkout" and "--" in rest:
        rest = rest[rest.index("--") + 1:]
    elif sub == "checkout":
        rest = []
    out = [(w, gbase) for w in rest if not w.startswith("-")]
    if not out:
        return out
    tree, unread = named_tree(front, before, gbase)
    if unread:
        out.append((UNREAD_FOLDER + "\t".join(("a git %s in the folder %s names" % (sub, unread[0]),
                                                "payload-write-gate.sh could not read the folder that command "
                                                "writes in: " + unread[1], unread[2])), gbase))
    elif tree and (gbase.startswith(UNKNOWN) or not within(gbase, tree)):
        out += [(w, tree) for w, _ in list(out)]
    if from_top and not unread:
        # A place of a search that starts with a colon may be read from the top of the work
        # tree (:/, :(top)), wherever in the tree the search runs, so the top is judged too.
        top = tree or (None if gbase.startswith(UNKNOWN) else tree_top(gbase))
        if top:
            out += [(w, top) for w in with_below(["."])]
    return out

# THE SWITCH WORDS OF PERL AND RUBY, READ AS THOSE PROGRAMS READ THEM (claude-config#5458).
# IN_PLACE_WORD takes any word of a dash, letters and an i for the in place switch, so it also
# takes the value of a switch that has one (-MFile::Find, -Ilib, ruby -rfileutils), and a script
# file that only reads what it is handed is refused. no_in_place_switch says yes only where no
# word of a command can be that switch, read as perlrun and ruby(1) have it: the switches come
# first, a switch with a value takes the rest of its word or the next word, the code follows -e,
# and a word behind the code is still read as a switch until -- or a word that is none. Every
# doubt is a no, and a no leaves the command to IN_PLACE_WORD, so this lets through only what
# that test refuses and adds no refusal.
#
# It is asked only of a command a script file on disk holds outside any string (hands_argument),
# where each quote is one the shell reads. A text of the call may stand inside a string of it,
# and what a value in a string puts between two quotes cannot be told from the text.
#
# For each program: the switches with no value, which may stand together in one word; those whose
# value is the rest of their word; those of them that take the next word where theirs ends; and
# the switch the code follows.
SWITCHES = {"perl": ("anpw", "MmI", "I", "eE"), "ruby": ("anpw", "Ir", "Ir", "e")}
IN_PLACE_WORD = re.compile(r"-[A-Za-z]*i")
# A switch word, a file name, and a word in double quotes that starts with one value, each of
# plain letters: no quote inside, no backslash, no pattern and nothing else the shell works out.
SWITCH_WORD = re.compile(r"-[A-Za-z0-9_:=,./+-]+\Z")
FILE_WORD = re.compile(r"[A-Za-z0-9_./:=,+@%][A-Za-z0-9_./:=,+@%-]*\Z")
ONE_VALUE = re.compile(r"\"\$(?:[0-9]|\{[A-Za-z0-9_]+\}|[A-Za-z_])[A-Za-z0-9_./:=,+@%-]*\"\Z")
# Code that turns the edit on with no switch word: the variable each program keeps the switch
# in, and a first line perl reads switches from.
IN_PLACE_CODE = re.compile(r"\^I|INPLACE_EDIT|\$-i|inplace_mode|#!")
# The shell cuts the words of a command on a space, a tab and a line break alone. Any other white
# space (a form feed, a vertical tab, a carriage return, a no break space) is a letter of the word
# it stands in, so a word cut on it would end where the word the shell cuts goes on.
BLANKS = " \t\n"
NOT_BLANKS = re.compile("[^" + BLANKS + "]+")

def no_in_place_switch(text):
    """Whether text, one command of a script file as the shared reader gives it (a word cut by
    quoting written plain), is perl or ruby run on code that follows -e, in single quotes, with
    no word that can be the in place switch."""
    words = [(m.group(), m.end()) for m in NOT_BLANKS.finditer(text)]
    if not words or words[0][0] not in SWITCHES:
        return False
    alone, valued, onward, coded = SWITCHES[words[0][0]]
    k, code_at = 1, None
    while code_at is None:
        if k >= len(words) or not SWITCH_WORD.match(words[k][0]):
            return False
        w = words[k][0]
        if w[1] in valued:
            if len(w) == 2:
                if w[1] not in onward or k + 2 > len(words) or not FILE_WORD.match(words[k + 1][0]):
                    return False
                k += 1
        else:
            j = 1
            while j < len(w):
                if w[j] in "0l":
                    # A number in octal may follow, and no digit is a switch.
                    j += 1
                    while j < len(w) and w[j] in "01234567":
                        j += 1
                elif w[j] in alone:
                    j += 1
                elif w[j] in coded and j == len(w) - 1:
                    code_at = words[k][1]
                    j += 1
                else:
                    return False
        k += 1
    rest = text[code_at:].lstrip(BLANKS)
    end = rest.find("\x27", 1)
    if rest[:1] != "\x27" or end < 0 or not (end + 1 == len(rest) or rest[end + 1] in BLANKS):
        return False
    code, behind = rest[1:end], NOT_BLANKS.findall(rest[end + 1:])
    # The code is no word of the shell. It is cut on any white space, which starts a word wherever
    # a cut on blanks does, so it can only say no more often.
    if IN_PLACE_CODE.search(code) or any(IN_PLACE_WORD.match(w) for w in code.split() + behind):
        return False
    if not behind or behind[0] == "--" or FILE_WORD.match(behind[0]):
        return True
    # One word in quotes is a switch or a file, never both, and a switch alone edits no file.
    return len(behind) == 1 and bool(ONE_VALUE.match(behind[0]))

# A switch reaches perl or ruby from outside the words of its command too: PERL5OPT and RUBYOPT
# hold switches, and a function or an alias with the name of the program runs what it likes. An
# alias is found by the name with = behind it, wherever it stands on its line.
SWITCHES_ELSEWHERE = re.compile(r"PERL5OPT|RUBYOPT|(?:perl|ruby)\s*\(\s*\)|\bfunction\s+(?:perl|ruby)\b"
                                r"|(?<![A-Za-z0-9_])(?:perl|ruby)=")
AS_WRITTEN = {}
def read_as_written(call, files, folder):
    """Whether a command of a script file that call runs reaches no_in_place_switch as its
    program will be given it. files is what the shared reader read for call, (path, text) each.
    No where the call as typed, call or a file names a switch from outside the command
    (SWITCHES_ELSEWHERE), or the gate runs with one set. No where any of them could only be cut
    crudely, or is not the text its shell is handed (read_crudely): a piece of such a cut may be
    the inside of a string. A reading that fails is a no."""
    texts = tuple(x[1] for x in files if isinstance(x, tuple) and len(x) == 2 and isinstance(x[1], str))
    key = (call, texts)
    if key not in AS_WRITTEN:
        try:
            told = not (os.environ.get("PERL5OPT") or os.environ.get("RUBYOPT")
                        or len(texts) != len(files)
                        or any(SWITCHES_ELSEWHERE.search(t) for t in (AS_TYPED, call) + texts)
                        or any(_sw.read_crudely(t, folder) for t in (call,) + texts))
        except Exception:
            told = False
        AS_WRITTEN[key] = told
    return AS_WRITTEN[key]

def plain_writes(head, args, reads=False):
    """The words a command that is not git writes to. A flag is never a path, so none is given.
    reads: the command is perl or ruby with no in place switch among its words
    (no_in_place_switch), so the test of each word for that switch is not asked."""
    if head == "sed" and any(w == "-i" or w.startswith("-i") for w in args):
        return [w for w in args if not w.startswith("-")]
    if head in ("perl", "ruby") and not reads and any(IN_PLACE_WORD.match(w) for w in args):
        return [w for w in args if not w.startswith("-")]
    if head == "dd":
        return [w[3:] for w in args if w.startswith("of=")]
    if head in WRITERS:
        return [w for w in args if not w.startswith("-")]
    if head == "find":
        return find_writes(args)
    if head == "rg":
        return rg_writes(args)
    return []

# WHAT A FIND WRITES (claude-config#5331). A find that deletes, or runs a command that writes what
# it finds, writes under the folders it searches, and none of its words is a redirection or a
# program this gate takes for a writer. So those folders are given as the words it writes, each
# judged as the same folder handed to rm is: refused in a payload folder at risk, let through
# anywhere else. The command a find runs is asked of the table every reading shares
# (lib/call-reading.py): one proven only to read or print (grep, wc, bash -n) writes nothing, and
# one that writes a word of its own (cp {} there) writes that word. One the table does not know
# is judged as this gate judges it typed out (find_hands): it writes what it is handed where a
# word it writes, or a redirection, holds the file. A find that searches a folder ABOVE a payload
# folder is judged by the folder it names, as rm of that folder is, so it is let through.
#
# A folder written under a value ($S/work) is held back (Held) for the reading of the whole call
# further down, which judges it where a value the call sets puts it. Where that reading does not
# tell of it, it is judged as typed, as the same word handed to rm is.
FIND_ACTS = ("-delete", "-exec", "-execdir", "-ok", "-okdir")
class Held(str):
    """A folder a find searches, written under a value."""
HELD = []
# Python code that may write a file it is given: an open to write, a call that writes, removes,
# moves or copies a file, or a command it starts.
PYTHON_MAY_WRITE = (
    r"open\s*\([^)]*,\s*[\"\x27][^\"\x27]*[wax+]|\.write_(?:text|bytes)\(|O_(?:WRONLY|RDWR|APPEND|CREAT|TRUNC)"
    r"|\b(?:os|shutil)\.(?:remove|unlink|rmdir|removedirs|rename|renames|replace|rmtree|move|copy\w*|truncate|makedirs|mkdir|symlink|link|system|popen|exec\w*|spawn\w*)\b"
    r"|\.(?:unlink|rename|replace|touch|mkdir|rmdir|symlink_to|hardlink_to|link_to)\("
    r"|\bsubprocess\b|\bfileinput\b|\bcompileall\b|\bpy_compile\b")
def python_typed_writes(code):
    """Whether Python code writes a file by the readings this gate gives an inline script typed
    out (WRITE_CALLS, opens_to_write), which stand further down. Asked before they are defined
    (a find that xargs runs, in the first reading), the code is taken to write."""
    try:
        return any(re.search(p, code) for p in WRITE_CALLS) or opens_to_write(code)
    except NameError:
        return True
def find_hands(text, one, handed=None, reads=False):
    """Whether a command a find runs writes the file it is handed, read as this gate reads a
    command typed out. The file is FOUND in its text, or a value where a shell string names it.
    one: the text is one command, so a separator in it stands inside a quoted word.
    handed: asked of a command of a script file instead, with its redirections taken out, this
    is asked of each word the command writes in place of the test for the file (hands_argument).
    reads: that command is perl or ruby with no in place switch among its words."""
    # A word may be the file handed over where it holds FOUND, or starts with a value: one that
    # starts with a folder written out (/tmp/out/$(basename "$1").txt) lands under that folder,
    # and is judged there by the reading of the string it stands in.
    given = handed or (lambda w: _cr.FOUND in w or w.lstrip("\"\x27")[:1] in ("$", "`"))
    for seg in ([text] if one else re.split(SEP, text)):
        if not handed and re.search(r"(?<![<0-9&])[0-9]?>>?\s*(?:[\"\x27]?[$`]|\S*" + _cr.FOUND + ")", seg):
            return True
        words = seg.split()
        while words and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0]):
            words = words[1:]
        if not words:
            continue
        head, args = past_launchers(words)
        head = head.rsplit("/", 1)[-1]
        if head in ("bash", "sh", "zsh", "dash", "eval", "source", "."):
            return True
        if head in ("python", "python3", "perl", "ruby", "node"):
            # Code typed into the command is judged as it is typed outside a find: python by the
            # calls that write (the pattern above and every reading of an inline script typed
            # out), perl and ruby by -i below, and a module or node code by nothing. A script file is taken to write what it is handed, since
            # what it does with a word it is given cannot be read from the command.
            flags = [w for w in args if w.startswith("-")]
            if head.startswith("python"):
                if "-c" in args:
                    if re.search(PYTHON_MAY_WRITE, seg) or python_typed_writes(seg):
                        return True
                elif "-m" not in args:
                    return True
            elif not any(re.match(r"^-[A-Za-z0-9]*[enpE]", w) or w in ("--eval", "--print") for w in flags):
                return True
        ran_git = git_command([head] + args)
        if ran_git and ran_git[0] in GIT_WRITERS and any(given(w) for w in args):
            return True
        named = plain_writes(head, args, reads)
        if head in ("cp", "install", "rsync") and named:
            # Only the last word is written, as the table of the shared reading has it for the
            # same copy with its words written out.
            at = [i for i, w in enumerate(args) if w in ("-t", "--target-directory")]
            named = args[at[0] + 1:at[0] + 2] if at else named[-1:]
        if any(given(w) for w in named):
            return True
    return False
def find_writes(args):
    try:
        return [Held(w) if ("$" in w or "`" in w) else w for w in _cr.find_words("find " + " ".join(args), find_hands)]
    except LibraryUnfit:
        # Answered as before this gate read a find: it names no write.
        return []
    except Exception:
        # With no reading of what the find runs, any word that deletes or runs writes where it searches.
        words = [w.strip("\"\x27").rstrip(")") for w in args]
        if not any(w in FIND_ACTS for w in words):
            return []
        while words and words[0] in ("-L", "-H", "-P", "-E", "-X", "-s", "-x", "-d"):
            words = words[1:]
        roots = []
        for w in words:
            if w[:1] in ("-", "(", "!", "\\", ""):
                break
            roots.append(w)
        return roots or ["."]

# WHAT A SEARCH TOLD TO RUN A PROGRAM WRITES (claude-config#5556). ripgrep runs the program --pre
# names on every file it searches, and git grep opens every file that matches in the program -O
# names, so such a search writes wherever that program does and no word of it is a program this
# gate takes for a writer. The places it searches are given as the words it writes, as the
# folders of a find are, and so is the payload folder directly inside each of them (Below): a
# search most often names no place at all and is run at the top of a checkout, so judging it by
# the folder it names alone, as a find is judged, would let through the commonest form of it.
#
# Which words of a ripgrep search are the option, and whether the program is one the shared table
# proves only reads (cat), is read by lib/call-reading.py (rg_words). It is asked only by a search
# that may hold the option (RG_MAY_RUN), or one whose options file may (rg_config). Where it is
# missing, older or fails, such a search is taken to run a program on every word it holds that is
# no option and on the folder it runs in: answering as before would let the program run.
#
# A git search is read here, by its own words alone, as git reads them: the word after -e, -f or
# an option that takes a number is its value, and after two dashes every word is a place. Any
# other word that is the option counts, whatever program it names. The places are the words after
# two dashes, or every word that is no option and the folder it runs in where there are none. A
# place that starts with a colon may be read from the top of the work tree (:/, :(top)), so the
# top is judged as well (git_writes).
#
# Two things ripgrep is told are read from the whole call and not from the words of the search:
# the name of its options file, where the call sets it, and the option itself, where a word of
# the search is one only the shell can work out and another command of the call holds the text
# of the option (a value the shell cuts into words, the words the call sets for itself, a list).
# Both are asked of the call with the words of its searches left out (outside_searches): those
# words are patterns and places, so a search for either text is no reason to refuse.
RG_MAY_RUN = re.compile(r"--pre|\A-.*[$`{*?\[]|\A\{")
RG_SETS_CONFIG = re.compile(r"RIPGREP_CONFIG_PATH[\"\x27\]\s]*(?:\+?=|[:,])")
RG_CONFIG_MAX = 65536
RG_CONFIG = []
RG_HIDDEN = []
SEARCHES = ("rg", "grep", "egrep", "fgrep")
GIT_GREP_VALUED = "efABCm"
def outside_searches(text):
    """The commands of a call, each with the words after the name of an rg, a grep or a git grep
    left out. A search whose words hold a substitution is kept whole, since that runs a command
    of its own, and so is a call that cannot be cut."""
    try:
        kept = []
        for seg in re.split(SEP, text):
            words = seg.split()
            k = 0
            while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*\+?=", words[k]):
                k += 1
            rest = None
            if k < len(words):
                found = git_command(words[k:])
                if found:
                    rest = found[2] if found[0] == "grep" else None
                else:
                    head, args = past_launchers(words[k:])
                    rest = args if head in SEARCHES else None
            if rest and words[-len(rest):] == list(rest) and not any(re.search(r"`|\$\(|[<>]\(", w) for w in rest):
                seg = " ".join(words[:-len(rest)])
            kept.append(seg)
        return kept
    except Exception:
        return [text]
def rg_hidden():
    """The words of each command of the call, searches aside, that holds the text of the option:
    it may reach a search through a word only the shell can work out, and a place may come with
    it. [] where no command holds it."""
    if not RG_HIDDEN:
        words = []
        if "--pre" in re.sub(r"[\"\x27\\]", "", cmd):
            for seg in outside_searches(cmd):
                if "--pre" in re.sub(r"[\"\x27\\]", "", seg):
                    words += [w for w in (x.strip("\"\x27()") for x in seg.split()) if w and not w.startswith("-")]
        RG_HIDDEN.append(words)
    return RG_HIDDEN[0]
class Below(str):
    """The payload folder directly inside a place a search hands to a program. It is judged only
    where it is a folder that is there when the call is read."""
def below(tok):
    quote = tok[-1:] if len(tok) > 1 and tok[-1:] in ("\"", "\x27") else ""
    return Below((tok[:-1] if quote else tok).rstrip("/") + "/payload" + quote)
def with_below(places):
    out = []
    for w in places:
        out += [Held(w)] if ("$" in w or "`" in w) else [w, below(w)]
    return out
def rg_config():
    """What ripgrep reads options from besides the command, as lib/call-reading.py takes it
    (RG_CONFIG there): None for nothing that may name a program, the lines of the file
    RIPGREP_CONFIG_PATH names where this hook is run with that name set, or True for a file not
    read here. That is one the call names itself, one whose path is not written in full, since
    ripgrep reads it from the folder the search runs in, and one longer than is read. A file
    that cannot be opened holds no option for ripgrep either."""
    if not RG_CONFIG:
        found, path = None, os.environ.get("RIPGREP_CONFIG_PATH", "")
        sets = RG_SETS_CONFIG.search(cmd) and any(RG_SETS_CONFIG.search(seg) for seg in outside_searches(cmd))
        if sets or (path and not path.startswith("/")):
            found = True
        elif path:
            try:
                with open(path, "rb") as f:
                    text = f.read(RG_CONFIG_MAX + 1)
            except OSError:
                text = b""
            lines = [l.strip() for l in text.decode("utf-8", "replace").split("\n")]
            lines = [l for l in lines if l and not l.startswith("#")]
            if len(text) > RG_CONFIG_MAX:
                found = True
            elif any("--pre" in l for l in lines):
                found = lines
        RG_CONFIG.append(found)
    return RG_CONFIG[0]
def rg_writes(args):
    bare = [re.sub(r"[\"\x27\\]", "", w) for w in args]
    hidden = rg_hidden() if any("$" in w or "`" in w for w in args) else []
    if hidden:
        # Which words of the search the hidden option leaves as places cannot be told, so every
        # word that is no option is one, with the words beside the hidden option and the
        # folder the search runs in.
        return with_below([w for w, b in zip(args, bare) if not b.startswith("-")] + hidden + ["."])
    if rg_config() is None and not any(RG_MAY_RUN.search(b) for b in bare):
        return []
    try:
        places = _cr.rg_words("rg " + " ".join(args))
    except Exception:
        places = [w for w, b in zip(args, bare) if not b.startswith("-")] + ["."]
    return with_below(places)
def git_grep_hands(rest):
    """(the places a git grep hands to a program, whether one of them may be read from the top
    of the work tree), or ([], False) where no word of it is the option that opens the files
    that match in a program. git takes the long option cut short as well."""
    bare = [re.sub(r"[\"\x27\\]", "", w) for w in rest]
    opens, after, i = False, 0, 0
    while i < len(bare):
        w = bare[i]
        i += 1
        if w == "--":
            after = i
            break
        if w.startswith("--"):
            name = w.split("=", 1)[0]
            opens = opens or (len(name) > 3 and "--open-files-in-pager".startswith(name))
        elif w.startswith("-"):
            for j in range(1, len(w)):
                if w[j] == "O":
                    opens = True
                    break
                if w[j] in GIT_GREP_VALUED:
                    # The rest of the word is its value, or the next word where it ends here.
                    i += j + 1 == len(w)
                    break
    if not opens:
        return [], False
    places = [w for w, b in list(zip(rest, bare))[after:] if not b.startswith("-")]
    top = any(b.startswith(":") for b in bare[after:])
    if not after or not places or top:
        places.append(".")
    return with_below(places), top

# A SYMBOLIC LINK READS ITS TARGET FROM ITS OWN FOLDER (claude-config#3855). The system resolves a
# relative target from the folder the link is in, never from where the command ran, and every word
# of ln was read from where the command ran. So ln -s payload/hooks ../l5, run in the tests folder
# of a checkout, made a second name for the payload folder beside the checkout and was let through
# (found in the review of 2026-11-27, on stand in files). The target is now ALSO read from the
# folder the link is made in: the folder of the last word, and that word itself, since ln makes
# the link inside it when it is a folder. A target written in full, or from the home folder, reads
# the same from anywhere. A hard link names a file from where the command runs, as it was read.
def from_link(target, folders, base):
    """(target, folder) for each folder a symbolic link is made in, when its target is relative."""
    t = target.strip().strip("\"\x27")
    if not t or t[0] in "/~$`":
        return []
    out = []
    for f in folders:
        b = move(f, base) if f.strip().strip("\"\x27") else base
        if b != base and (target, b) not in out:
            out.append((target, b))
    return out

def link_reads(head, args, base):
    """What ln -s writes besides its words read where it runs: each relative target, read from the
    folder its link is made in."""
    if head != "ln" or not any(a == "--symbolic" or re.match(r"-[A-Za-z]*s", a) for a in args):
        return []
    names, into, k = [], None, 0
    while k < len(args):
        a = args[k]
        if a in ("-t", "--target-directory") and k + 1 < len(args):
            into, k = args[k + 1], k + 1
        elif a.startswith("--target-directory="):
            into = a.split("=", 1)[1]
        elif not a.startswith("-"):
            names.append(a)
        k += 1
    if into is not None:
        folders, targets = [into], names
    elif len(names) > 1:
        last = names[-1].strip().strip("\"\x27")
        folders, targets = [os.path.dirname(last.rstrip("/")), last], names[:-1]
    else:
        return []
    out = []
    for t in targets:
        out += from_link(t, folders, base)
    return out

# The same for a link an inline script or a script file makes by a call given two quoted words:
# os.symlink and node symlinkSync (the target, then the link), ruby File.symlink and FileUtils
# ln_s, perl and php symlink, and a path object linking to a target (the link, then the target).
# A call given a value for either word names nothing to read here, and is judged by its words.
QUOTED_WORD = r"[rbuRBU]{0,2}\\?[\"\x27]([^\"\x27\n]+?)\\?[\"\x27]"
LINK_PAIR = re.compile(r"(?:symlink(?:Sync)?|ln_sf?)\s*\(?\s*" + QUOTED_WORD + r"\s*,\s*" + QUOTED_WORD)
LINK_TO = re.compile(QUOTED_WORD + r"\s*\)\s*\.symlink_to\(\s*" + QUOTED_WORD)
def script_link_reads(text, base):
    """(target, folder) for each symbolic link a script text makes from two quoted words."""
    pairs = [(m.group(1), m.group(2)) for m in LINK_PAIR.finditer(text)]
    pairs += [(m.group(2), m.group(1)) for m in LINK_TO.finditer(text)]
    out = []
    for target, link in pairs:
        out += from_link(target, [os.path.dirname(link.rstrip("/")), link], base)
    return out

# A LINK IS SYMBOLIC ONLY WHERE THAT IS SEEN (claude-config#3775). The text a link holds is let off
# the count of names only where the words say the link is symbolic and leave no doubt: the program
# is ln, and -s or --symbolic is an option word of its own. In a list of words that is the word
# after "ln", written as one plain quoted word with a comma after it, never one picked by a
# condition. Anywhere else the link is judged as the hard link it may be.
# The letters of an option word of ln that take no word after them, in either ln (BSD and GNU):
# -t and -S take the rest of their word, so an s behind one of them is part of a name.
SYMBOLIC_OPTION = r"-[FLPTbdfhinrvw]*s[A-Za-z]*"
PLAIN_OPTION = re.compile(r"(?:-[FLPTbdfhinrvw]+|--(?:backup|directory|force|interactive|logical|no-dereference|"
                          r"no-target-directory|physical|relative|verbose)|--[a-z-]+=\S*)\Z")
SYMBOLIC_WORD = re.compile(r"(?:--symbolic|" + SYMBOLIC_OPTION + r")\Z")
SYMBOLIC_CALL = re.compile(r"symlink|(?<=FileUtils\.)ln_sf?\b|(?<=[\"\x27])ln(?=[\"\x27]\s*,\s*[\"\x27]" + SYMBOLIC_OPTION + r"[\"\x27]\s*,)")

def held_as_text(words, named):
    """How many of the names of one whole link command are text the link holds: every name but
    the last, and the one name where there is only one, where the link is seen to be symbolic
    (SYMBOLIC_OPTION): the program is ln, and -s or --symbolic stands among its options with
    nothing before it but options that take no word after them. 0 for the link program, which
    makes hard links only, and wherever a name, a value, a -- or an option that takes a word
    comes first: words cut at blanks may be a comment or part of a quoted name, and this ln
    reads no option after its first name. The last name is never placed as text, which is
    the stricter reading where an option names the folder first (-t)."""
    if not words or words[0].rsplit("/", 1)[-1] != "ln":
        return 0
    for w in words[1:]:
        if SYMBOLIC_WORD.match(w):
            return max(len(named) - 1, 1)
        if not PLAIN_OPTION.match(w):
            break
    return 0

def name_kind(k, texts, count):
    """How name k of the count names of one link command is placed, where the first texts of
    them are the text a symbolic link holds: as that text (False), as the path the link is made
    at (OWN) where it is the last name of such a command, and as a file written (True) anywhere
    else."""
    if k < texts:
        return False
    return OWN if texts and k == count - 1 else True

def link_alone(name):
    """The link a link command makes in the folder it runs in when it is given one name: it is
    called by the last part of that name. Where that part is a value the folder is still known,
    and the folder is what is given."""
    last = name.strip("\"\x27").rstrip("/").rsplit("/", 1)[-1]
    return "./" + last if last and not SHELL_VALUE.search(last) else "."

def joined_folders(args):
    """The folders written against --target-directory= among the words of a link command."""
    return [w.split("=", 1)[1] for w in args if w.startswith("--target-directory=")]

JOINED_T = re.compile(r"-[FLPTbdfhinrsvw]*t(.+)\Z")
def joined_to_t(args):
    """The folders joined to -t among the words of a link command, alone or behind other option
    letters. The ln of a Mac takes no -t and makes nothing; another ln makes its links there."""
    return [m.group(1) for m in map(JOINED_T.match, args) if m]

# WHICH WORDS OF A TYPED LINK COMMAND ARE TEXT (claude-config#5433). Making a symbolic link writes
# the link and nothing else, so the names before the last are text the link holds, told by the
# test a link in a script file is told by (held_as_text). A system tool has several names, and a
# link to one in a scratch folder writes nothing of it. A link also lands where no word of the command
# names it: in the folder the command runs in when it is given one name, and in a folder joined
# to --target-directory= or to -t, whose leading dash keeps it out of the words. A redirection
# among the words is still placed with them by the loop that judges a typed command, and is
# never counted among the names.
NOT_A_NAME = re.compile(r"[0-9&]*[<>]|#")
def typed_link(head, args):
    """What the loop that judges a typed command asks of one that may make links: (texts, count,
    more). The first texts of its names are text a symbolic link holds, of the count names it is
    given before any redirection or comment. more is what it writes besides the words it is
    given, each with its kind (name_kind): the folder joined to --target-directory= or to -t,
    and the link it makes in the folder it runs in when it is given one name (placed there too
    where the folder is joined to -t, which only some ln programs take). (0, 0, []) for any
    other command, cp -s and install -l s among them: each word those are given is judged as a
    file written, since what they do with a link standing at their last name differs from ln
    (install replaces a link to a folder where ln makes its link inside) and is not read here."""
    names = []
    for w in args:
        if NOT_A_NAME.match(w):
            break
        if not w.startswith("-"):
            names.append(w)
    if head == "ln":
        texts = held_as_text([head] + args, names)
        into = joined_folders(args)
        more = [(f, True) for f in into + joined_to_t(args)]
        if len(names) == 1 and not into:
            more.append((link_alone(names[0]), OWN if texts else True))
        return texts, len(names), more
    return 0, 0, []

SEP = r"&&|\|\||;|\||\n"

# A SEPARATOR INSIDE A QUOTED WORD CUTS NOTHING FOR THE SHELL (claude-config#4417). The cut into
# segments is made at every separator, quoted or not, and a segment is judged by its first word
# and the words after it. So a command whose quoted word holds a separator was judged as pieces
# that each write nothing: sed -i with a pattern written s|a|b|g and a payload file after it was a
# sed with no file. lib/shell-words.py reads such a command as the one command it is, so each
# command it reads that the cut splits is judged whole as well. The cut is still made and every
# piece of it still judged: this reading is only added. Each such command is read after every
# other segment (whole_back, below), so it places and moves nothing for a segment read before it.
class Whole(str):
    """One command as lib/shell-words.py reads it, which the cut into segments splits. folder is
    where that reading leaves the command from the folder its text starts in, "" for that folder."""
    folder = ""

WHOLE_READ = {}
# Each text the shared reader could not read that holds a separator and a mark a word can hold
# one behind (WORD_HOLDS). Which of its separators cut and which are part of a word cannot be
# told from it, so the pieces of the cut are no reading of it: every payload path it holds is
# taken for a write (where the targets are printed), never left to the pieces alone, the reading
# that let such a write through. A text with no such mark has no separator inside a word, so its
# pieces are its commands and it is judged by them as it was.
WHOLE_UNREAD = []
# What lets a word hold a separator: a quote, a backslash, a substitution or an arithmetic or
# parameter expansion (each opens with a dollar sign or a backquote), and a process substitution.
WORD_HOLDS = r"[\"\x27\\$`]|[<>]\("
# A word of a command that names a payload path, as far as it can be read with no reading of the
# command: taken for a write wherever the commands of a text cannot be read.
PAYLOAD_WORD = r"[^\s\"\x27;&|<>()]*(?i:payload)/[^\s\"\x27;&|<>()]*"
class Unrun(str):
    """A heredoc body whose command runs no commands from it (cat, the input of a program): text the
    shell never runs, so a body the shared reader cannot read is no unread command. A commit
    message is the common one, prose holding a separator and a lone apostrophe."""

def body_runs(command):
    """Whether a command may run a string or its input as commands: a shell, eval, env -S or a
    runner. A command the reader cannot read is taken to run one."""
    try:
        return _sw.wrapped(_sw.command_rest(command)[0]) is not None
    except Exception:
        return True

def whole_commands(text):
    """Each command of text the cut into segments splits, whole, or [] where the shared reader
    cannot read text. Such a text is noted in WHOLE_UNREAD when a separator of it may be part of
    a word, unless it is a heredoc body no command runs (Unrun)."""
    if text not in WHOLE_READ:
        found, unread = [], False
        try:
            for d, t in (_sw.commands(text) if re.search(SEP, text) else ()):
                if re.search(SEP, t):
                    found.append(Whole(t))
                    found[-1].folder = d
        except Exception:
            found = []
            unread = bool(re.search(WORD_HOLDS, text))
        WHOLE_READ[text] = (found, unread)
    found, unread = WHOLE_READ[text]
    if unread and not isinstance(text, Unrun) and text not in WHOLE_UNREAD:
        WHOLE_UNREAD.append(text)
    return list(found)

# A COMMAND XARGS RUNS IS GIVEN ITS WORDS BY THE PIPELINE BEFORE IT (claude-config#3855). xargs is
# read as a launcher, so xargs rm payload/x is the remove it runs, but in echo payload/x | xargs rm
# the remove was read with no words and nothing was judged (found in the review of 2026-11-27).
# So after an xargs that runs a command that writes to its words, one more segment is read: that
# command with every word the commands before it in the pipeline name, which the loop below judges
# as it judges the typed form. Whether the command writes is asked of the same functions the loop
# asks. Words the pipeline reads from a file (xargs rm < list) are in no word of the command, and
# are left to the check after the call.
class Fed(str):
    """A segment put together here, never one the command holds: it fills nothing in placed_own."""

def fed_words(seg):
    """The words a command of a pipeline names, which an xargs after it may be given."""
    words = seg.split()
    k = 0
    while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[k]):
        k += 1
    if k >= len(words):
        return []
    return [w for w in past_launchers(words[k:])[1] if not w.startswith("-") and not re.match(r"[0-9&]*[<>]", w)]

def xargs_writes(seg):
    """Whether seg is xargs running a command that writes to the words it is given."""
    words = seg.split()
    k = 0
    while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[k]):
        k += 1
    names = [w.lstrip("({").rsplit("/", 1)[-1] for w in words[k:]]
    if "xargs" not in names:
        return False
    at = k + names.index("xargs")
    # xargs is the command here, past sudo and the like, never a word given to another command:
    # a word put in its place is read as the command.
    fed = "\x05"
    if past_launchers(words[k:at] + [fed])[0] != fed:
        return False
    head, args = past_launchers(words[k:])
    if head == "xargs":
        head, args = past_launchers(words[at + 1:]) if words[at + 1:] else ("", [])
    found = git_command([head] + args) if head else None
    if found:
        return bool(git_writes((found[0], found[1], list(found[2]) + [fed]), cwd))
    return bool(head) and bool(plain_writes(head, args + [fed]))

def segments_of(text):
    """text cut into segments at each separator, as it always was, with one more after each xargs
    that runs a command that writes: that command given the words the pipeline before it names.
    Ahead of them comes each command whose quoted word holds a separator, read whole (Whole), so
    the cut never stands alone in judging it."""
    bits = re.split("(" + SEP + ")", text)
    out, fed = [], []
    for i in range(0, len(bits), 2):
        seg = bits[i]
        out.append(seg)
        try:
            if fed and xargs_writes(seg):
                out.append(Fed(seg + " " + " ".join(fed)))
            fed = fed + fed_words(seg) if bits[i + 1:i + 2] == ["|"] else []
        except Exception:
            fed = []
    # First, so each is met in the folder text starts in, before a piece of the cut moves it.
    return whole_commands(text) + out

# WHERE THE SHELL REALLY RUNS EACH COMMAND (claude-config#3855).
#
# The loop below follows every cd and pushd it meets, in the order they are written. The shell does
# not keep every one: a cd in brackets, in a substitution, in a member of a pipeline or in a
# command sent to the background moves a shell of its own and ends with it, and a popd goes back
# to where its pushd was made. So after (cd /elsewhere); or pushd /elsewhere; popd; the loop judged
# the commands after it in the other folder while the shell ran them where the session was, and a
# write under payload/ from the primary checkout was let through with no words (found in the
# review of 2026-11-27, on stand in files).
#
# Which folder changes a shell undoes is asked of lib/shell-words.py, the reader every gate shares
# (commands): it keeps a folder for each shell a command opens and drops it when that shell ends,
# and says how each command ended. It reads cd alone. A pushd and a popd it does not know, so that
# one rule is kept here, read the way it reads a cd (stack_change), over the same shells.
#
# What comes back is every folder the shell MAY run a command in, since two things cannot be read
# from the command. A shell set to keep every cd on its list of folders (zsh autopushd) goes back
# on a popd that a plain shell refuses. And the last command of a pipeline runs in the session
# shell in zsh and in a shell of its own in bash. Each is followed both ways.
#
# This reading is ADDED to the reading the loop makes, never put in its place: the loop still judges
# every segment in the folder it always believed, so nothing it refused is let through by this.
WORLDS_MAX = 16
STACK_ENTRY = re.compile(r"[+-][0-9]+\Z")

def stack_change(text):
    """(pushd or popd, the word it is given or None) for a command that is one, read the way
    lib/shell-words.py reads a cd (cd_target), or None."""
    text = _sw.spaced(_sw.join_continuations(text))
    try:
        words = _sw.shell_split(text)
    except ValueError:
        words = text.split()
    i, n = 0, len(words)
    while i < n and (words[i] in _sw.RESERVED or _sw.ASSIGNMENT.match(words[i])):
        i += 1
    if i >= n or words[i] not in ("pushd", "popd"):
        return None
    what, dest = words[i], None
    i += 1
    while i < n and dest is None:
        w = words[i]
        if re.match(r"\d*[<>]", w):
            # A redirect is not the folder, and neither is the word it sends its output to.
            i += 2 if re.fullmatch(r"\d*[<>]+&?", w) else 1
            continue
        if STACK_ENTRY.match(w) or (what == "pushd" and not w.startswith("-")):
            dest = w
        i += 1
    return what, dest

def stepped(world, change):
    """One way the shell may be after a folder change: (the folder it is in, the folders pushd
    left, whether this shell keeps every cd on that list too)."""
    d, stack, keeps = world
    what, dest = change
    if dest is not None and STACK_ENTRY.match(dest):
        # An entry of the list by its number, written as the shell writes one: only it knows it.
        return (UNKNOWN + "~" + dest, stack, keeps)
    if what == "cd":
        return (move(dest, d), stack + (d,) if keeps else stack, keeps)
    if what == "pushd" and dest is not None:
        return (move(dest, d), stack + (d,), keeps)
    if what == "pushd":
        # With no word it swaps the folder with the last one left.
        return (stack[-1], stack[:-1] + (d,), keeps) if stack else world
    return (stack[-1], stack[:-1], keeps) if stack else world

PYTHON_PROGRAM = re.compile(r"python[0-9.]*\Z")

def python_given(command):
    """What one command hands python to run: the word after -c as the shell hands it over, "" where
    the script is read by python from its input, or None where the command is no python, or runs
    a file or a module."""
    try:
        words = _sw.shell_split(_sw.command_rest(command)[0])
    except Exception:
        return None
    if not words or not PYTHON_PROGRAM.match(words[0].rsplit("/", 1)[-1]):
        return None
    k = 1
    while k < len(words):
        w = words[k]
        if w == "-" or _sw.REDIRECT_WORD.match(w):
            return ""
        if w.startswith("--"):
            k += 2 if w == "--check-hash-based-pycs" else 1
        elif w.startswith("-"):
            step = 1
            for j, c in enumerate(w[1:], 1):
                if c == "c":
                    return w[j + 1:] or (words[k + 1] if k + 1 < len(words) else None)
                if c == "m":
                    return None
                if c in "WX":
                    step = 1 if w[j + 1:] else 2
                    break
            k += step
        else:
            return None
    return ""

def shell_runs(text, start, shown=None, depth=0, scripts=None):
    """(folders, text) for each pipeline text runs, each string one of its commands hands a shell
    and each heredoc body it holds, with every folder the shell may run it in. shown is text with
    the bodies that are only copied blanked, and is where a body is read from. Raises when the
    shared reader cannot vouch for its reading, so the caller judges every folder there is.
    scripts, a list, is given (folders, script) for each script a command hands python inline: the
    word after -c, or the heredoc body python reads from its input (claude-config#5169)."""
    parts, spans, heredocs, unsure = [], [], [], []
    found = _sw.commands(text, "", heredocs=heredocs, parts=parts, spans=spans, unsure=unsure)
    if unsure or len(found) != len(parts) or len(heredocs) != len(spans):
        raise ValueError("a reading lib/shell-words.py does not vouch for")
    shells = {0: {"worlds": [(start, (), False), (start, (), True)], "pipe": [], "in": None, "piped": False}}
    def folders(worlds):
        out = []
        for w in worlds:
            if w[0] not in out:
                out.append(w[0])
        return out
    out, ran_in = [], []
    for (_, t), p in zip(found, parts):
        scope = p["scope"]
        f = shells.get(scope[-1])
        if f is None:
            # A shell of its own starts where the shell that opened it is, and what it changes ends
            # with it: nothing is ever copied back.
            opened_by = next(shells[i] for i in reversed(scope[:-1]) if i in shells)
            f = shells[scope[-1]] = {"worlds": list(opened_by["worlds"]), "pipe": [], "in": None, "piped": False}
        worlds = f["worlds"]
        ran_in.append(folders(worlds))
        if scripts is not None:
            given = python_given(t)
            if given:
                scripts.append((ran_in[-1], given))
        if f["in"] is None:
            f["in"] = folders(worlds)
        f["pipe"].append(t)
        if p["how"] == "|":
            f["piped"] = True
            continue
        dirs, members, piped = f["in"], f["pipe"], f["piped"]
        f["pipe"], f["in"], f["piped"] = [], None, False
        out.append((dirs, " | ".join(members)))
        if depth < 4:
            for member in members:
                try:
                    string = _sw.wrapped(_sw.command_rest(member)[0])
                except Exception:
                    string = None
                # Outside the try: a string the reader cannot vouch for raises here, to the caller,
                # so the whole command is judged in every folder as one it cannot read is. Caught
                # here, the string was read by nothing new and said nothing (L42).
                if string and string[1] is not None:
                    for d in dirs:
                        out += shell_runs(string[1], d, None, depth + 1, scripts)
        target = _sw.cd_target(t)
        change = ("cd", target) if target is not None else stack_change(t)
        if change is None or p["how"] == "&":
            continue
        moved = [stepped(w, change) for w in worlds]
        f["worlds"] = []
        for w in (worlds + moved if piped else moved):
            if w not in f["worlds"]:
                f["worlds"].append(w)
        if len(f["worlds"]) > WORLDS_MAX:
            raise ValueError("more ways than are followed")
    for f in shells.values():
        if f["pipe"]:
            out.append((f["in"], " | ".join(f["pipe"])))
    # What cat prints can still be run: piped into a shell, or handed to bash -c through a
    # substitution. So a body is text only in a command run by no shell and holding no runner.
    no_runner = bool(spans) and depth == 0 and not any(body_runs(t) for _, t in found)
    for opener, body_start, body_end in spans:
        at = next((k for k, p in enumerate(parts) if any(o[0] == opener for o in p["openers"])), None)
        if at is None:
            raise ValueError("a heredoc body no command was found for")
        body = (shown if shown is not None else text)[body_start:body_end]
        out.append((ran_in[at], Unrun(body) if no_runner else body))
        if scripts is not None and python_given(found[at][1]) == "":
            scripts.append((ran_in[at], body))
        # A Python file cat writes here and python3 runs as the next command, in the same folder,
        # is read as the script it is (claude-config#5149, file_script_strings_as_text).
        elif scripts is not None and depth == 0 and (opener, body_start, body_end) in FILE_SCRIPTS:
            scripts.append((ran_in[at], body))
    return out

base = cwd
# A literal opened for writing in place, the original single line form: read from every segment
# and from the whole command below, and a string it takes is never text (script_text).
OPENED_PATH = r"open\(\s*([\"\x27][^\"\x27]+[\"\x27])\s*,\s*[\"\x27][wa]"

# THE INSIDE OF A LONGER STRING OF AN INLINE PYTHON SCRIPT (claude-config#5081).
#
# An inline script that edits a file by string replacement holds the lines it writes in its
# strings: a helper of a test suite that makes a fixture under "$RA/payload/...", a redirect, an
# exec. Python runs none of it, and the readings in READINGS, below, each refused it. The inside of such a
# string is blanked on every one of these terms, and the command is read as it always was
# wherever one of them does not hold or cannot be read:
#
#  1. The call is that script and nothing else: any number of cd commands, each to one folder
#     written out, then python3 (or python, or python3.N, by that bare name) as the last command,
#     at the top of the command, its output piped nowhere, not sent to the background. The
#     folder it runs in is no payload folder, where any bare name it opens would be a file. Nothing
#     runs after the script, so nothing in the call can run what it wrote. Whether a command that
#     only reads the file may follow is a question still open (claude-config#5081), so until it
#     is answered nothing may.
#  2. The shell expands nothing in the script: it is the body of a heredoc whose end marker is
#     quoted, given to python3 or to python3 -, or the one word after -c, in single quotes from
#     end to end. No other word, option, setting or redirection.
#  3. Python itself says where the strings are. The script is split by the tokenize module, it
#     parses (ast), and each string blanked lies inside a string the parser found as well. A
#     script that names a character coding of its own is not read here.
#  4. The code of the script, its strings set aside, holds none of the names by which a script
#     ordinarily runs a command, runs code from a string, makes a shell value real or reaches a
#     name made as it runs (SCRIPT_RUNS, and SCRIPT_RUNS_PART anywhere in a name), and no name
#     with a letter outside ASCII, which Python may fold into one of them. It imports only
#     modules of SCRIPT_MODULES, each under its own name, and only before its first other line,
#     so no module it wrote itself is imported. A string the script fills in as it runs (an f
#     string) is code, never text. These are lists of names. They are no proof that a script
#     cannot run a command: one written to get round them can, as one written to get round the
#     reading of paths still can (a path built letter by letter).
#  5. Where the script writes is written out (script_places_known). Each place handed to open(,
#     to a path object or to a function of os, shutil, io or tempfile is a whole word in quotes,
#     a name set only to such words, or made from those by a path object or by a function of
#     those modules (which can also give the current folder or a new temporary one). A path
#     object that writes, moves, links or removes is one made that way, its method called on
#     the spot or handed on under another name. A place cut out of a
#     string, read from JSON or from the environment, or taken from a loop or a search of the
#     folders keeps the old reading, so a path that sits in a longer string cannot become a file
#     the script opens without being read. Each of those modules is reached by its own name,
#     never through another module (glob.os). A place put together from separate words is
#     judged by a reading of its own (script_places, below), which this row leaves as it is.
#  6. The string is a longer string: with the space around it and one pair of quotes around it
#     set aside, it still holds a space, a line break or a quote. A string that is, whole, one
#     word is never blanked, so a path the script names is judged exactly as before, with or
#     without a shell value in it. Nor is a string a reading takes whole whatever it holds: the
#     first word of open( and the two words of a link (OPENED_PATH, LINK_PAIR, LINK_TO), the
#     command that follows a shell and its -c in a list (SHELL_LIST), and a longer string that
#     itself holds such a call to open( or such a link.
#
# Whether the script writes at all is still asked of its whole text, strings included (the
# reading named writes, below): a word such as .write_text( inside a string makes it a script
# that writes, as it always did.
import ast, io, tokenize
PYTHON_NAME = re.compile(r"python(?:3(?:\.[0-9]+)?)?\Z")
INLINE_PYTHON = re.compile(r"python[0-9.]*[\"\x27]?\s+(?:-c\s+\x27|(?:[\"\x27]?-[\"\x27]?\s*)?<<)")
# A name anywhere in the code, called or not, a name taken from a module and an attribute
# included. compile is one too, unless it is an attribute (re.compile).
SCRIPT_RUNS = re.compile(
    r"(?:run|runpy|run_path|run_module|runsource|runcode|call|check_call|check_output|getoutput|getstatusoutput"
    r"|create_subprocess_[a-z]+|expandvars|import_module|importlib|getattr|globals|locals|vars|builtins"
    r"|modules|timeit|attrgetter|methodcaller|startfile|get_type_hints|ForwardRef|singledispatch"
    r"|singledispatchmethod|excepthook|displayhook|unraisablehook|addaudithook|settrace|setprofile"
    r"|meta_path|path_hooks|__[A-Za-z0-9_]+__)\Z")
# These letters anywhere in a name, whatever stands before or after them (os._execvpe,
# os.posix_spawnp, sys.breakpointhook, os.forkpty, sys._getframe, f_builtins).
SCRIPT_RUNS_PART = re.compile(r"(?i)system|popen|subprocess|exec|eval|spawn|fork|breakpoint|frame|builtin|globals|locals")
# Standard modules that hold no way to run a command but under a name the two lists above refuse.
# A script that imports any other module is read as it always was: what that module runs cannot
# be told from the script.
SCRIPT_MODULES = ("re", "os", "sys", "json", "pathlib", "io", "textwrap", "difflib", "glob", "shutil", "tempfile",
                  "collections", "itertools", "functools", "datetime", "time", "hashlib", "math", "fnmatch", "stat")
# The modules whose functions take the place of a file, and the path objects of pathlib.
SCRIPT_FILE_MODULES = ("os", "shutil", "pathlib", "io", "tempfile")
SCRIPT_PATH_TYPES = ("Path", "PurePath", "PosixPath", "PurePosixPath")
# What a path object makes another place from, or moves a file to. Two names of the second list
# are also methods of a string, a list or a dictionary (path_method tells them apart).
SCRIPT_PATH_MAKERS = ("joinpath", "with_name", "with_suffix", "with_stem", "with_segments", "symlink_to",
                      "hardlink_to", "link_to", "copy_into", "move_into")
SCRIPT_PATH_MOVERS = ("rename", "replace", "copy", "move")
SCRIPT_PATH_STEPS = ("resolve", "absolute", "expanduser")
# What a path object writes, makes or removes by itself, with no place handed to it.
SCRIPT_PATH_WRITERS = ("write_text", "write_bytes", "touch", "unlink", "rmdir", "mkdir", "chmod", "lchmod")
# What hands a script a place written nowhere in it: the environment, and where a link points.
SCRIPT_OUTSIDE = ("environ", "environb", "getenv", "getenvb", "readlink")
# What a module of files holds that is no function: read without being called.
SCRIPT_FILE_VALUES = ("environ", "sep", "linesep", "curdir", "pardir", "devnull", "name", "altsep", "extsep", "pathsep")
# A shell named as the first word of a list, with its -c: the word after is its command string.
SHELL_LIST = r"[\"\x27](?:[^\"\x27\s]*/)?(?:ba|z|da|k)?sh[\"\x27]\s*,\s*\[?\s*[\"\x27]-[a-z]*c[\"\x27]\s*,\s*"

def script_name_runs(word):
    """Whether one name of a script is among those by which a script runs a command or code."""
    return (SCRIPT_RUNS.match(word) is not None or SCRIPT_RUNS_PART.search(word) is not None
            or not word.isascii())

def script_places_known(tree, from_names, told=None):
    """Whether every place the script hands to a call that takes a file is written out in it: a
    whole word in quotes, a name set only to such words, or made from those alone. from_names
    are the names the script took out of a module of files. told, a list, is given the test
    this makes of one expression, for a caller that asks it of others."""
    roots = SCRIPT_FILE_MODULES + SCRIPT_PATH_TYPES + tuple(from_names)
    def root_of(n):
        while isinstance(n, ast.Attribute):
            n = n.value
        return n.id if isinstance(n, ast.Name) else None
    def file_call(c):
        return isinstance(c.func, (ast.Name, ast.Attribute)) and root_of(c.func) in roots \
            and not (isinstance(c.func, ast.Name) and c.func.id in SCRIPT_FILE_MODULES)
    def outside(n):
        while isinstance(n, ast.Attribute):
            if n.attr in SCRIPT_OUTSIDE:
                return True
            n = n.value
        return False
    stores, assigns, bad, good = {}, {}, set(), set()
    def known(n):
        if isinstance(n, ast.Constant):
            if isinstance(n.value, str):
                return n.lineno == n.end_lineno and re.search(r"[\s\"\x27]", n.value) is None
            return not isinstance(n.value, bytes)
        if isinstance(n, ast.Name):
            return n.id in good
        if isinstance(n, ast.BinOp):
            return isinstance(n.op, (ast.Div, ast.Add)) and known(n.left) and known(n.right)
        if isinstance(n, ast.Attribute):
            return (known(n.value) or root_of(n) in roots) and not outside(n)
        if isinstance(n, ast.Call):
            made = isinstance(n.func, ast.Attribute) and n.func.attr in SCRIPT_PATH_MAKERS + SCRIPT_PATH_STEPS and known(n.func.value)
            return (file_call(n) or made) and not outside(n.func) \
                and all(known(a) for a in n.args) and all(known(k.value) for k in n.keywords)
        return False
    nodes = list(ast.walk(tree))
    called = dict((id(c.func), c) for c in nodes if isinstance(c, ast.Call))
    def path_method(a):
        if a.attr == "open" or a.attr in SCRIPT_PATH_MAKERS + SCRIPT_PATH_WRITERS:
            return True
        # replace with two words, or with none and no target named, and copy with none are what
        # a string, a date, a list or a dictionary calls by the same name.
        c = called.get(id(a))
        aimed = c is not None and any(k.arg in ("target", None) for k in c.keywords)
        return a.attr in SCRIPT_PATH_MOVERS and not (c is not None and not aimed and (
            (a.attr == "replace" and len(c.args) != 1) or (a.attr == "copy" and not c.args and not c.keywords)))
    for n in nodes:
        if isinstance(n, ast.Name) and not isinstance(n.ctx, ast.Load):
            stores[n.id] = stores.get(n.id, 0) + 1
        if isinstance(n, ast.Assign) and len(n.targets) == 1 and isinstance(n.targets[0], ast.Name):
            assigns.setdefault(n.targets[0].id, []).append(n.value)
        # Every other way a name comes to stand for something: a function, a class, an
        # argument, an import, what an except or a match clause catches, a global.
        for field in ("name", "rest", "arg", "asname"):
            if isinstance(getattr(n, field, None), str):
                bad.add(getattr(n, field).split(".")[0])
        if isinstance(n, (ast.Global, ast.Nonlocal)):
            bad.update(n.names)
    for _ in range(8):
        good = set(k for k, values in assigns.items()
                   if k not in bad and len(values) == stores.get(k, 0) and all(known(v) for v in values))
    if told is not None:
        told.append(known)
    for n in nodes:
        for child in ast.iter_child_nodes(n):
            # open, a path type or a module of files stands only where it is called or read
            # from, never as a value handed on under another name.
            used = (isinstance(n, ast.Call) and n.func is child) or (isinstance(n, ast.Attribute) and n.value is child)
            if isinstance(child, ast.Name) and isinstance(child.ctx, ast.Load) \
                    and (child.id == "open" or child.id in roots) and not used:
                return False
            if isinstance(child, ast.Attribute) and root_of(child) in roots and not used \
                    and child.attr not in SCRIPT_FILE_VALUES and not child.attr.isupper():
                return False
        # A module of files is reached by its own name, never through another module (glob.os),
        # where what its functions are handed would go unasked.
        if isinstance(n, ast.Attribute) and n.attr.lstrip("_") in SCRIPT_FILE_MODULES:
            return False
        # A method by which a path object opens, makes, moves, writes or removes belongs to a
        # path the script made from words written out, never to one a search of the folders
        # handed it, whether it is called on the spot or handed on under another name.
        if isinstance(n, ast.Attribute) and path_method(n) and not (known(n.value) or root_of(n.value) in roots):
            return False
        if not isinstance(n, ast.Call):
            continue
        f = n.func
        if isinstance(f, ast.Name) and f.id == "open":
            if not n.args or not known(n.args[0]) or any(k.arg in ("file", None) for k in n.keywords):
                return False
        elif isinstance(f, ast.Attribute) and f.attr == "open":
            if not (all(known(a) for a in n.args) and all(known(k.value) for k in n.keywords)):
                return False
        elif file_call(n) or (isinstance(f, ast.Attribute) and f.attr in SCRIPT_PATH_MAKERS + SCRIPT_PATH_MOVERS and path_method(f)):
            if not (all(known(a) for a in n.args) and all(known(k.value) for k in n.keywords)):
                return False
    return True

def longer_string(inside):
    """Whether the inside of a string is more than one word: with the space around it and one
    pair of quotes around it set aside, it still holds a space, a line break or a quote."""
    c = inside.strip()
    m = re.fullmatch(r"(\\?[\"\x27])(.*)\1", c, re.S)
    if m:
        c = m.group(2).strip()
    return re.search(r"[\s\"\x27]", c) is not None

def script_text(script):
    """(start, end) in script of the inside of each longer string of a Python script, or [] where
    a term of the row does not hold. A script Python cannot split or parse raises."""
    if re.search(r"[\r\f\x00]", script) or re.search(r"(?m)^[ \t]*#.*coding[:=]", script):
        return []
    lines = script.split("\n")
    line_at = [0]
    for line in lines:
        line_at.append(line_at[-1] + len(line) + 1)
    def at(row, column, in_bytes=False):
        if in_bytes:
            column = len(lines[row - 1].encode("utf-8")[:column].decode("utf-8", "replace"))
        return line_at[row - 1] + column
    parsed, from_names = [], []
    tree = ast.parse(script)
    # Imports come first: one after any other line could bring in a file that line wrote.
    lead = 0
    while lead < len(tree.body) and isinstance(tree.body[lead], (ast.Import, ast.ImportFrom)):
        lead += 1
    leading = tree.body[:lead]
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            modules = [a.name for a in node.names]
        elif isinstance(node, ast.ImportFrom):
            modules = [node.module if node.module and not node.level else ""]
            if modules[0].split(".")[0] in SCRIPT_FILE_MODULES:
                from_names += [a.name for a in node.names]
        else:
            if isinstance(node, ast.Constant) and isinstance(node.value, (str, bytes)):
                parsed.append((at(node.lineno, node.col_offset, True), at(node.end_lineno, node.end_col_offset, True)))
            continue
        if any(m.split(".")[0] not in SCRIPT_MODULES for m in modules) or any(a.asname or a.name == "*" for a in node.names) \
                or not any(node is first for first in leading):
            return []
    if not script_places_known(tree, from_names):
        return []
    # A string one of the readings below takes whole, whatever it holds: by where it stands
    # (whole, listed), or because a longer string itself holds such a call (inner).
    whole, inner = set(), []
    for m in re.finditer(OPENED_PATH, script):
        whole.add((m.start(1) + 1, m.end(1) - 1))
        inner.append(m.span())
    for pattern in (LINK_PAIR, LINK_TO):
        for m in pattern.finditer(script):
            whole.update((m.span(1), m.span(2)))
            inner.append(m.span())
    listed = set(m.end() for m in re.finditer(SHELL_LIST, script))
    # A string the script fills in is one token before Python 3.12, the code it holds included,
    # and several from 3.12 on. Either way every word of it is searched for the names above, its
    # own text too, so that one script is read the same by every Python this gate may run under.
    opens = [getattr(tokenize, n) for n in ("FSTRING_START", "TSTRING_START") if hasattr(tokenize, n)]
    closes = [getattr(tokenize, n) for n in ("FSTRING_END", "TSTRING_END") if hasattr(tokenize, n)]
    def names_one(text):
        return not text.isascii() or any(script_name_runs(w) or w == "compile" for w in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", text))
    spans, filled, before = [], 0, ""
    for t in tokenize.generate_tokens(io.StringIO(script).readline):
        if t.type == tokenize.ERRORTOKEN:
            return []
        if t.type in opens:
            filled += 1
        elif t.type in closes:
            filled -= 1
        elif filled:
            if names_one(t.string):
                return []
        elif t.type == tokenize.NAME:
            if script_name_runs(t.string) or (t.string == "compile" and before != "."):
                return []
        elif t.type == tokenize.STRING:
            m = re.match(r"([A-Za-z]*)(\"\"\"|\x27\x27\x27|\"|\x27)", t.string)
            # Where the tokenizer says the string is must be where its text is in the script.
            if m is None or script[at(*t.start):at(*t.end)] != t.string:
                return []
            if re.search(r"[fFtT]", m.group(1)):
                if names_one(t.string):
                    return []
            else:
                a = at(*t.start) + len(m.group(0))
                b = at(*t.end) - len(m.group(2))
                if a < b and longer_string(script[a:b]) and (a, b) not in whole and at(*t.start) not in listed \
                        and not any(a <= s and e <= b for s, e in inner) and any(s <= a and b <= e for s, e in parsed):
                    spans.append((a, b))
        if t.type not in (tokenize.NL, tokenize.NEWLINE, tokenize.COMMENT, tokenize.INDENT, tokenize.DEDENT):
            before = t.string
    return spans

def outside_payload_after(cmd, moves):
    """Whether each command of moves is a cd to one folder written out, and the folder they leave
    the shell in is no payload folder."""
    folder = cwd
    for p in moves:
        words = _sw.shell_tokens(cmd[p["start"]:p["end"]])
        if len(words) != 2 or words[0] != "cd" or p["how"] not in ("&&", ";", "\n") or p["openers"] \
                or re.search(r"[<>&|;()`$]", words[1]):
            return False
        if words[-1] == "-":
            return False
        folder = os.path.join(folder, os.path.expanduser(words[-1]))
    # Run inside a payload folder, a script writes there under any bare name it opens. Any letter
    # case, as elsewhere in this gate: a volume that ignores case opens the same folder.
    return "payload" not in os.path.realpath(folder).lower().split(os.sep)

def script_strings_as_text(cmd):
    """cmd with the inside of each longer string of an inline Python script blanked, its line
    breaks kept, or cmd unchanged wherever a term of the row does not hold or cannot be read
    (claude-config#5081)."""
    # Asked first, so a command that could not be such a call costs no reading of it.
    if not INLINE_PYTHON.search(cmd):
        return cmd
    try:
        parts, spans, heredocs, unsure = [], [], [], []
        _sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans, unsure=unsure)
        if unsure or not parts or len(heredocs) != len(spans) or _sw.read_crudely(cmd):
            return cmd
        # Nothing in brackets, in a substitution or in a compound command, and no substitution in any word.
        if any(p["scope"] != (0,) or p["inner"] for p in parts):
            return cmd
        parts.sort(key=lambda p: p["start"])
        last = parts[-1]
        if not outside_payload_after(cmd, parts[:-1]):
            return cmd
        text = cmd[last["start"]:last["end"]]
        words = _sw.shell_tokens(text)
        if not words or not PYTHON_NAME.match(words[0]) or last["how"] not in ("\n", "end"):
            return cmd
        if last["openers"]:
            if len(last["openers"]) != 1 or len(spans) != 1 or spans[0][0] != last["openers"][0][0] \
                    or words[1:] not in (["<<", words[-1]], ["-", "<<", words[-1]]):
                return cmd
            # Its end marker quoted, and no leading tabs taken off the lines Python is given.
            if not heredocs[0][0] or cmd.startswith("<<-", spans[0][0]):
                return cmd
            start, end = spans[0][1], spans[0][2]
        else:
            m = re.match(r"\s*\S+\s+-c\s+\x27([^\x27]*)\x27\s*\Z", text)
            if m is None or spans or words != [words[0], "-c", m.group(1)]:
                return cmd
            start, end = last["start"] + m.start(1), last["start"] + m.end(1)
        out = list(cmd)
        for a, b in script_text(cmd[start:end]):
            for k in range(start + a, start + b):
                if out[k] != "\n":
                    out[k] = " "
        return "".join(out)
    except Exception:
        return cmd

# THREE MORE KINDS OF TEXT (claude-config#5149). Each is a row of TEXT_KINDS, below, and each
# hands the command back unchanged wherever one of its terms does not hold or cannot be read.
#
# 1. THE LONGER STRINGS OF A PYTHON FILE THAT CAT WRITES AND PYTHON3 THEN RUNS
#    (file_script_strings_as_text). The same script as the script string row reads, handed over
#    as a file: cat > FILE << a quoted marker, then python3 FILE as the next and last command.
#    Every term of that row is asked of it (script_text), and these besides:
#      a. The call is those two commands after any number of cd commands, each to one folder
#         written out. cat is named bare or by its full path and given no option, FILE is one
#         plain word ending in .py written the same both times, and python3 is given that word
#         and nothing else. One > writes the file, so it holds the body and nothing more.
#         Every word of the two commands is written out (written_out): the file itself is
#         found by the word payload in its name, which a name spelled in pieces hides.
#      b. The places the file makes in one expression are judged as an inline script has them
#         judged (FILE_SCRIPTS, read where the inline scripts are): the strings blanked here
#         were, by accident, all that refused a file writing to a place joined from words.
#      c. The file holds no chdir and no chroot: one that moves to another folder, or makes
#         one its root, opens its names there, and the strings blanked here were all that
#         refused it.
#
# 2. A BODY CAT COPIES BY ITS FULL PATH, OR INTO A FILE THAT IS AFTERWARDS ONLY READ
#    (copied_and_read_as_text, parsed_only_as_nothing). The copied row takes a body for text
#    where cat or tee is named bare and the file is named nowhere else in the command. Here:
#      a. cat may be named /bin/cat, where a Mac keeps it. No other path is cat for certain.
#         Every word of the copy is written out (written_out): plain characters, bare or
#         inside one pair of quotes, a tilde only as the home folder in front. No reading
#         judges the file with a value put in, and the file is found by the word payload in
#         it, so a file under a value, or one whose folder is spelled in pieces or worked out
#         by the shell, would carry the copy into payload unread.
#      b. Every command written after the copy only reads: tail, head, cut, grep, cat or wc by
#         its bare name, or bash -n FILE and nothing more, with no redirection and no
#         substitution, and every member of its pipeline such a command. Where it names the
#         file, the file is spelled as the copy spells it, quotes included, and no other word
#         of that pipeline holds a dollar sign (spelled_as_copied). A reader hands what it
#         reads to nothing that runs it. A command that is no reader may run the file without
#         holding its name: the shell keeps the last word of the reader before it, which is
#         the file, and a pattern or a split quote names the file too. No word of a reader
#         holds both a dollar sign and a square bracket: zsh works a subscript on a value out
#         as arithmetic, where a substitution kept in another value runs.
#      c. No command is written before the copy. One may give cat, a reader or bash another
#         meaning, and the spellings of that are more than a list holds. A program that
#         writes the file first is such a command too: what it starts or writes by its own
#         options is not read. A value given to a name is one as well: the copy and its
#         readers are written out, so it has no use there, and zsh works a value out again
#         where arithmetic meets its name. The list is still asked of the whole command
#         (NOT_READ_BACK, DEFINES).
#      d. Any other word of the command that holds the name of the file keeps the body read,
#         as it was: a value, the body of another heredoc.
#      e. Every heredoc of the command has a quoted end marker. The shell works out a body
#         under a marker with no quotes as cat copies it, and a flag of zsh runs a
#         substitution written there with an escaped dollar sign, which no reading takes for
#         a command. Main refuses such a call only for the bash -n that the parsed only row
#         blanks.
#    bash -n reads a file and runs none of it, and the shared reader takes any file bash is
#    given for one it runs. So a bash -n of such a file is blanked for the reading of commands
#    alone (the parsed only row), and the body stays in that reading, where a script file the
#    gate cannot read is still refused for the payload words the command holds.
#
# 3. THE EXPRESSION OF SED -I (sed_expressions_as_text). sed -i with the empty word after it,
#    its expressions and then its files: sed -i QQ EXPRESSION FILE... or sed -i QQ -e EXPRESSION
#    ... FILE..., QQ two quotes with nothing between, with -E, -n or -r as words of their own
#    before the expressions. An expression is text where:
#      a. It is one word in single quotes from end to end, so the shell changes nothing in it,
#         on one line, and it is s commands and nothing else (only_substitutes): a w command or
#         flag writes a file, the e command or flag of GNU sed runs one, and neither is text.
#         The delimiter of each s command is one plain ASCII character.
#      b. sed is named bare, runs at the top of the command, piped nowhere and with nothing
#         piped into it. Before the first such sed stands nothing but a cd to one folder
#         written out, so nothing in the command can make sed something else. After it stands
#         nothing but another such sed, a pipeline of the readers of row 2 and the plain copy
#         of c: a write this gate does not read when it stands alone (sort -o, a sed w
#         command) was refused beside the expression, and is not let through because of this
#         row. A word of such a reader may hold a bar, which inside a word is in quotes: no
#         body is copied to a file here, as one is in row 2, that a reader could hand on.
#      c. After the first such sed, and so before a later one, a pipeline of those readers may
#         stand, and so may a plain copy (copies_aside, claude-config#5390): cp by its bare
#         name and two places, each a full path written out, with no option, no redirection
#         and nothing piped to or from it. A reader defines nothing. A copy with no option
#         makes a regular file and never a link, and both its places are judged as they are
#         when it stands alone. Its second place is neither a folder nor spelled as one: a
#         copy into a folder lands under the name of its source, which the place does not
#         spell. The last name of neither place, as spelled or once every link in it is
#         followed, is a program this row takes at its word (TAKEN_AT_THEIR_WORD), which is
#         how a copy could give a later sed another meaning. A second name (a hard link) of
#         such a program is not looked for. Before the first such sed stands nothing but a
#         cd, as before.
#    Every file word is judged as it was, and each is written out (written_out), as is the
#    folder of a cd: a file is found by the word payload in it, which a folder spelled in
#    pieces hides. And the expression is STILL JUDGED AS A FILE, by where
#    a file of exactly that name would be (SED_WORDS, add_literal): a sed that takes no word
#    after -i reads the empty word as its script and the expression as a file to edit, so an
#    expression that is also the name of a payload file is refused as that file always was.
#    What is no longer taken for a place is only what the shell never fills in: a dollar sign
#    or a pattern inside single quotes.
CAT_PATHS = ("/bin/cat",)
READERS = ("tail", "head", "cut", "grep", "cat", "wc")
# What in a command may give cat, tee, a reader or sed another meaning, or hand a body on to a
# shell. Asked of the command with the text being judged blanked, so a word of that text is no
# such thing. DEFINES is asked of the first word of every command the shared reader finds, and
# of every word of one that starts with a word such as command or with a value given to a name.
OTHER_MEANING = (r"[<>]\(|\(\s*\)|\bfunction\b|\balias\b|\bhash\b|\bautoload\b"
                 r"|(?<![A-Za-z0-9_])(?:PATH|path|FPATH|fpath|CDPATH|cdpath|functions|aliases|galiases|saliases|commands"
                 r"|dis_functions|dis_aliases|dis_galiases|dis_saliases|builtins|options|module_path|MODULE_PATH)(?:\+|=|\[)"
                 r"|(?:^|[\s;&|(){}])(?:[^\s;&|(){}]*/)?(?:%s)\s*\(\s*\)")
NOT_READ_BACK = re.compile(OTHER_MEANING % "|".join(READERS + ("tee", "bash")))
NOT_PLAIN_SED = re.compile(OTHER_MEANING % "sed")
# A first word that gives a later word another meaning, runs text as commands, or sends what
# every later command prints somewhere else.
DEFINES = (".", "source", "eval", "exec", "coproc", "trap", "builtin", "enable", "disable", "autoload", "unhash", "unalias",
           "unfunction", "functions", "alias", "hash", "rehash", "typeset", "declare", "local", "export", "readonly",
           "integer", "float", "set", "setopt", "unsetopt", "emulate", "shopt", "zmodload")
# Words in front of a command that leave it the command it is, and a word that only gives a value.
IN_FRONT = ("command", "noglob", "nocorrect", "time", "-", "!")
GIVES_A_VALUE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=")
SCRIPT_FILE_NAME = re.compile(r"(?!-)[A-Za-z0-9_./@%+,:=-]+\.py\Z")
FILE_RUN = re.compile(r"\n[ \t]*python[0-9.]*[ \t]+\S")
# The heredoc bodies the file script string row read as scripts: (where the << is, body start, body end).
FILE_SCRIPTS = []

def defines_nothing(cmd, parts):
    """Whether no command of cmd starts with a word that defines or sources (DEFINES)."""
    for p in parts:
        try:
            words = _sw.shell_tokens(cmd[p["start"]:p["end"]])
        except Exception:
            return False
        k = 0
        while k < len(words) and (words[k] in IN_FRONT or GIVES_A_VALUE.match(words[k])):
            k += 1
        # Behind a word such as command, an option may still stand before the word asked about.
        if any(w in DEFINES for w in (words[k:] if k else words[:1])):
            return False
    return True

# A place written out: plain characters and nothing the shell works out. No dollar sign, no
# backquote, no tilde, no pattern, and no equals sign, which zsh reads in front of a word as
# the path of a program.
WRITTEN_OUT = re.compile(r"[A-Za-z0-9_./@%+,:-]+\Z")

def raw_words(text):
    """(word, the < and > written just before it) for each word of one command as it is spelled,
    split at blanks and at < and >, or None where a quote is not closed or a backslash stands
    outside single quotes."""
    out, i, n, op = [], 0, len(text), ""
    while i < n:
        if text[i] in " \t\n":
            i += 1
        elif text[i] in "<>":
            j = i
            while j < n and text[j] in "<>":
                j += 1
            op, i = text[i:j], j
        else:
            j = i
            while j < n and text[j] not in " \t\n<>":
                if text[j] == "\\":
                    return None
                if text[j] in "\x27\"":
                    e = text.find(text[j], j + 1)
                    if e < 0 or (text[j] == "\"" and "\\" in text[j:e]):
                        return None
                    j = e
                j += 1
            out.append((text[i:j], op))
            op, i = "", j
    return out

def written_out(word, home=False):
    """Whether word, one word as a command spells it, is a place written out: plain characters,
    bare or inside one pair of quotes from end to end. The gate finds a payload path by the
    word payload, so a folder spelled in pieces, or one the shell works out, is a place it does
    not find. With home, a bare word may start with the tilde and slash of the home folder."""
    if len(word) >= 2 and word[0] in "\x27\"" and word[-1] == word[0]:
        word = word[1:-1]
    elif home and word.startswith("~/"):
        word = word[2:]
    return WRITTEN_OUT.match(word) is not None

def all_written_out(text, home=False):
    """Whether every word of one command, but the end marker of a heredoc, is written out."""
    words = raw_words(text)
    return bool(words) and all(op == "<<" or written_out(w, home) for w, op in words)

def sets_nothing_up(cmd, p):
    """Whether the command p is a cd to one folder written out, joined to what follows by && or
    ; or a line break. Such a command gives no later word another meaning."""
    if p["scope"] != (0,) or p["inner"] or p["openers"] or p["how"] not in ("&&", ";", "\n"):
        return False
    text = cmd[p["start"]:p["end"]]
    words = plain_words(text)
    return bool(words) and len(words) == 2 and text[words[0][0]:words[0][1]] == "cd" \
        and not words[1][2].startswith("-") and written_out(text[words[1][0]:words[1][1]])

def file_script_strings_as_text(cmd):
    """cmd with the inside of each longer string of a Python file blanked, line breaks kept, where
    cat writes that file from a heredoc and python3 runs it as the next and last command, or cmd
    unchanged wherever a term of the row does not hold or cannot be read (claude-config#5149)."""
    # Asked first, so a command that could not be such a call costs no reading of it.
    if "<<" not in cmd or not FILE_RUN.search(cmd):
        return cmd
    try:
        parts, spans, heredocs, unsure = [], [], [], []
        _sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans, unsure=unsure)
        if unsure or len(parts) < 2 or len(heredocs) != 1 or len(spans) != 1 or _sw.read_crudely(cmd):
            return cmd
        if any(p["scope"] != (0,) or p["inner"] for p in parts):
            return cmd
        parts.sort(key=lambda p: p["start"])
        writer, runner = parts[-2], parts[-1]
        if not outside_payload_after(cmd, parts[:-2]):
            return cmd
        wrote = _sw.shell_tokens(cmd[writer["start"]:writer["end"]])
        ran = _sw.shell_tokens(cmd[runner["start"]:runner["end"]])
        if len(wrote) != 5 or len(ran) != 2 or wrote[0] not in ("cat",) + CAT_PATHS:
            return cmd
        if wrote[1] == ">" and wrote[3] == "<<":
            name = wrote[2]
        elif wrote[1] == "<<" and wrote[3] == ">":
            name = wrote[4]
        else:
            return cmd
        # The two operators are the ones the shell reads, never a quoted word that looks like one.
        if not (isinstance(wrote[1], _sw.Redirection) and isinstance(wrote[3], _sw.Redirection)):
            return cmd
        if not SCRIPT_FILE_NAME.match(name) or ran[1] != name or not PYTHON_NAME.match(ran[0]):
            return cmd
        # The file itself is judged by the word payload in its name, in the folder the cd
        # commands leave the shell in, so every word of the call is written out.
        if not all(all_written_out(cmd[p["start"]:p["end"]]) for p in parts):
            return cmd
        if writer["how"] != "\n" or len(writer["openers"]) != 1 or spans[0][0] != writer["openers"][0][0] \
                or runner["openers"] or cmd[runner["end"]:].strip() or runner["how"] not in (";", "\n", "end"):
            return cmd
        # Its end marker quoted, and no leading tabs taken off the lines the file is given.
        if not heredocs[0][0] or cmd.startswith("<<-", spans[0][0]):
            return cmd
        start, end = spans[0][1], spans[0][2]
        # A file that moves to another folder, or makes one its root, opens its names there,
        # which nothing here works out, so its strings stay read.
        if "chdir" in cmd[start:end] or "chroot" in cmd[start:end]:
            return cmd
        found = script_text(cmd[start:end])
        if not found:
            return cmd
        out = list(cmd)
        for a, b in found:
            for k in range(start + a, start + b):
                if out[k] != "\n":
                    out[k] = " "
        if spans[0] not in FILE_SCRIPTS:
            FILE_SCRIPTS.append(spans[0])
        return "".join(out)
    except Exception:
        return cmd

# A word of a reader that hands the shell something to run or to work out: a substitution, a
# redirection, a separator, a pattern in brackets, or a dollar sign that opens no plain variable.
READER_WORD_RUNS = re.compile(r"[`();&|<>]|(?<!\$)\{|\$(?![A-Za-z_][A-Za-z0-9_]*|\{[A-Za-z_][A-Za-z0-9_]*\})")

def reader_words(text, bar=False):
    """The words of one command, where none of them is a redirection or can run anything, or None.
    A word that holds a dollar sign holds no square bracket: zsh works a subscript on a value
    out as arithmetic, and a substitution kept in a value met there runs. With bar, a word may
    hold a bar: one inside a word is in quotes, as in a pattern grep is given."""
    try:
        words = _sw.shell_tokens(text)
    except Exception:
        return None
    if not words or any(isinstance(w, _sw.Redirection) or ("$" in w and "[" in w)
                        or READER_WORD_RUNS.search(w.replace("|", "") if bar else w) for w in words):
        return None
    return words

def names_reader(words):
    """Whether the words of a command are those of one that only reads the files it names: "reads"
    for tail, head, cut, grep, cat or wc, "parses" for bash -n and one file, or None."""
    if words[0] in READERS:
        return "reads"
    if len(words) == 3 and words[0] == "bash" and words[1] == "-n" and not words[2].startswith("-"):
        return "parses"
    return None

def spellings(text, files):
    """How the command text spells each of files as one word of it: bare, or whole inside one pair
    of quotes. A file it spells no such way is left out."""
    found = []
    for f in files:
        for c in ("\"" + f + "\"", "\x27" + f + "\x27", f):
            if re.search(r"(?<![^\s>])" + re.escape(c) + r"(?!\S)", text):
                found.append(c)
                break
    return found

def spelled_as_copied(text, spelled, names):
    """Whether the only words of one command that hold a dollar sign or one of names are, whole,
    one of spelled: the file as the copy spells it. A value anywhere else is one more thing the
    shell fills in, and another spelling of the file is not known to be the file."""
    for c in spelled:
        text = re.sub(r"(?<!\S)" + re.escape(c) + r"(?!\S)", " ", text)
    return "$" not in text and not any(n in text for n in names)

def only_reads(cmd, parts, at, spelled, names, bar=False):
    """What names_reader says of the command parts[at], where every command of its pipeline is
    such a reader that the session shell runs itself and names the file as spelled, or None.
    parts is in the order written. bar is handed to reader_words."""
    lo = hi = at
    while lo > 0 and parts[lo - 1]["how"] == "|":
        lo -= 1
    while parts[hi]["how"] == "|" and hi + 1 < len(parts):
        hi += 1
    if parts[hi]["how"] == "|":
        return None
    # A pipeline that does not name the file reads something else, under whatever words it has.
    held = any(n in cmd[p["start"]:p["end"]] for p in parts[lo:hi + 1] for n in names)
    kinds = []
    for p in parts[lo:hi + 1]:
        if p["scope"] != (0,) or p["inner"] or p["openers"]:
            return None
        words = reader_words(cmd[p["start"]:p["end"]], bar)
        if not words:
            return None
        kind = names_reader(words)
        if kind is None or (held and not spelled_as_copied(cmd[p["start"]:p["end"]], spelled, names)):
            return None
        kinds.append(kind)
    return kinds[at - lo]

READ_BACK = {}

def read_back(cmd):
    """(bodies, parsed) for cmd: (start, end) of each heredoc body cat or tee only copies into a
    file that every command after the copy only reads, and (start, end) of each bash -n that
    parses such a file. ([], []) wherever that cannot be read (claude-config#5149)."""
    if cmd in READ_BACK:
        return READ_BACK[cmd]
    READ_BACK[cmd] = nothing = ([], [])
    if "<<" not in cmd or "\n" not in cmd:
        return nothing
    try:
        parts, spans, heredocs = [], [], []
        _sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans)
        # The shell works out a body whose end marker is not quoted as cat copies it, and a
        # flag of zsh runs a substitution there that no reading takes for a command. One
        # such body anywhere in the call is enough, so every heredoc of the call is quoted.
        if len(heredocs) != len(spans) or not all(quoted for quoted, _, _ in heredocs):
            return nothing
        parts.sort(key=lambda p: p["start"])
        # Inside a group, a loop or a test, what a reader prints goes where the whole of that
        # goes, which may be a shell, so no command of such a line is taken for a reader.
        if any(p["how"] == "case" or COMPOUND.match(cmd[p["start"]:p["end"]]) for p in parts):
            return nothing
        bodies, parsed, rest_of_it = [], [], list(cmd)
        for opener, start, end in spans:
            at = next((k for k, p in enumerate(parts) if any(o[0] == opener for o in p["openers"])), None)
            # Only a command the session shell runs itself, its output not piped on to another.
            if at is None or parts[at]["scope"] != (0,) or parts[at]["how"] == "|":
                continue
            files = copy_targets(cmd[parts[at]["start"]:parts[at]["end"]], True)
            names = [os.path.basename(f.rstrip("/")) for f in files]
            if not files or not all(names):
                continue
            # No reading judges a file with a value put in, and a value may be the payload
            # folder or a piece of its name. So every word of the copy is written out: no
            # dollar sign, no backquote, nothing spelled in pieces.
            if not all_written_out(cmd[parts[at]["start"]:parts[at]["end"]], True):
                continue
            spelled = spellings(cmd[parts[at]["start"]:parts[at]["end"]], files)
            # A body the copied row takes on its own terms is left to that row, so that this row
            # out of the table leaves it text and that row out leaves it read.
            rest = cmd[:parts[at]["start"]] + cmd[parts[at]["end"]:start] + cmd[end:]
            if copy_targets(cmd[parts[at]["start"]:parts[at]["end"]]) and not any(n in rest for n in names):
                continue
            # What is left of the command once the copy, its body and every command that only
            # reads the file are set aside must not hold the name of the file.
            left, parsing = list(cmd), []
            left[parts[at]["start"]:parts[at]["end"]] = " " * (parts[at]["end"] - parts[at]["start"])
            left[start:end] = " " * (end - start)
            # After the copy, every command only reads: the shell keeps the last word of a
            # reader, which is the file, and a pattern names the file without holding its name,
            # so a command that is no reader may run the file whatever its words are. Before the
            # copy stands no command at all: one may give cat, a reader or bash another
            # meaning, in a spelling no list of them would hold, or start a program whose
            # doings are not read.
            plain = True
            for k, p in enumerate(parts):
                text = cmd[p["start"]:p["end"]]
                if k == at or not text.strip():
                    continue
                kind = only_reads(cmd, parts, k, spelled, names) if k > at else None
                if kind is None:
                    plain = False
                    break
                if not any(n in text for n in names):
                    continue
                left[p["start"]:p["end"]] = " " * (p["end"] - p["start"])
                if kind == "parses":
                    parsing.append((p["start"], p["end"]))
            if not plain or any(n in "".join(left) for n in names):
                continue
            bodies.append((start, end))
            parsed += parsing
            rest_of_it[start:end] = " " * (end - start)
        if not bodies or NOT_READ_BACK.search("".join(rest_of_it)) or not defines_nothing(cmd, parts):
            return nothing
        READ_BACK[cmd] = (bodies, parsed)
    except Exception:
        READ_BACK[cmd] = nothing
    return READ_BACK[cmd]

def blanked(cmd, spans):
    """cmd with each (start, end) of spans blanked, its line breaks kept."""
    out = list(cmd)
    for a, b in spans:
        for k in range(a, b):
            if out[k] != "\n":
                out[k] = " "
    return "".join(out)

def copied_and_read_as_text(cmd):
    """cmd with each body read_back finds blanked, or cmd unchanged."""
    return blanked(cmd, read_back(cmd)[0])

def parsed_only_as_nothing(cmd):
    """cmd with each bash -n read_back finds blanked, or cmd unchanged."""
    return blanked(cmd, read_back(cmd)[1])

PLAIN_CHARS = re.compile(r"[A-Za-z0-9_./,:=+@%^-]+")
# What the shell changes inside double quotes: a backquote, a backslash, an exclamation mark, and
# a dollar sign, but for one no shell takes for the start of a value (before a bar, a quote, a
# space, a line break, a slash, a closing bracket, a full stop or a comma, or at the very end).
NOT_AS_WRITTEN = re.compile(r"[`\\!]|\$(?![|\x27 \t\n/).,]|\Z)")

def plain_words(text):
    """(start, end, value, single) for each word of one command: where it is in text, what the
    shell hands over for it, and whether it is one single quoted string from end to end. None
    where text holds anything but plain characters, single quoted strings and double quoted
    strings the shell changes nothing in, so that every word is known as the shell reads it."""
    words, i, n = [], 0, len(text)
    while i < n:
        if text[i] in " \t\n":
            i += 1
            continue
        start, value, pieces, single = i, "", 0, False
        while i < n and text[i] not in " \t\n":
            c = text[i]
            if c == "\x27":
                j = text.find("\x27", i + 1)
                if j < 0:
                    return None
                value, single, i = value + text[i + 1:j], pieces == 0, j + 1
            elif c == "\"":
                j = text.find("\"", i + 1)
                if j < 0 or NOT_AS_WRITTEN.search(text[i + 1:j]):
                    return None
                value, single, i = value + text[i + 1:j], False, j + 1
            else:
                m = PLAIN_CHARS.match(text, i)
                if m is None:
                    return None
                value, single, i = value + m.group(0), False, m.end()
            pieces += 1
        words.append((start, i, value, single and pieces == 1))
    return words

def only_substitutes(script):
    """Whether a sed script is s commands and nothing else, each with no flag but g, p, i, I or
    a count, joined by semicolons: a script that writes no file and runs nothing. A pattern
    holding a bracket is not read, since where it ends is then no longer its first delimiter."""
    i, n, seen = 0, len(script), False
    while True:
        while i < n and script[i] in " \t":
            i += 1
        if i >= n:
            return seen
        if script[i] != "s" or i + 1 >= n:
            return False
        d = script[i + 1]
        # A delimiter outside plain ASCII is several bytes, and a sed that reads bytes ends the
        # pattern at the first of them.
        if d.isalnum() or d.isspace() or d in "\\;" or not " " < d < "\x7f":
            return False
        i += 2
        for pattern in (True, False):
            while i < n and script[i] != d:
                if script[i] == "\\":
                    i += 1
                    if i >= n:
                        return False
                elif script[i] == "\n" or (pattern and script[i] == "["):
                    return False
                i += 1
            if i >= n:
                return False
            i += 1
        while i < n and script[i] in "gpiI0123456789":
            i += 1
        while i < n and script[i] in " \t":
            i += 1
        seen = True
        if i >= n:
            return True
        if script[i] != ";":
            return False
        i += 1

SED_FLAGS = ("-E", "-n", "-r")
SED_NAMED = re.compile(r"(?<![A-Za-z0-9_./-])sed[ \t]")
CONTROL = re.compile(r"[\x00-\x1f\x7f]")
# The expressions blanked, as the shell hands them to sed, to be judged as files (add_literal).
SED_WORDS = set()

def sed_scripts(text):
    """(start, end, value) for each expression of one sed -i command that is text, start and end
    the inside of its quotes in text, or [] where text is no such command."""
    words = plain_words(text)
    if not words or text[words[0][0]:words[0][1]] != "sed":
        return []
    raw = [text[a:b] for a, b, _, _ in words]
    k = 1
    while k < len(raw) and raw[k] in SED_FLAGS:
        k += 1
    if k + 1 >= len(raw) or raw[k] != "-i" or raw[k + 1] not in ("\x27\x27", "\"\""):
        return []
    k += 2
    while k < len(raw) and raw[k] in SED_FLAGS:
        k += 1
    scripts = []
    if k < len(raw) and raw[k] == "-e":
        while k < len(raw) and raw[k] == "-e":
            if k + 1 >= len(raw):
                return []
            scripts.append(words[k + 1])
            k += 2
    elif k < len(raw):
        scripts.append(words[k])
        k += 1
    # Then its files and nothing else: an option after them is one some sed still reads.
    if not scripts or k >= len(raw) or any(w[2].startswith("-") or not w[2] for w in words[k:]):
        return []
    # A file is judged by the word payload in it, so each is written out, never in pieces.
    if not all(written_out(r) for r in raw[k:]):
        return []
    found = []
    for start, end, value, single in scripts:
        if not single or CONTROL.search(value):
            continue
        if not only_substitutes(value):
            continue
        found.append((start + 1, end - 1, value))
    return found

# The programs the sed expression row takes at their word. A file by one of these names, put
# where the shell looks for programs, would give a later command of the call another meaning.
TAKEN_AT_THEIR_WORD = ("sed", "cd", "cp") + READERS

def copies_aside(cmd, p):
    """Whether the command p is cp and two places, each a full path written out, joined to what
    follows it by && or ; or a line break, where the second place is neither a folder nor
    spelled as one, and the last name of neither place, as spelled or once every link in it is
    followed, is a program this row takes at its word (claude-config#5390). A full path lands
    in the same place whatever folder the shell is in. A copy into a folder lands under the
    name of its source, which the second place does not spell, so no name asked about here
    would be the file written. A copy with no option makes a regular file and never a link,
    and both its places are still judged, as those of a copy that stands alone are. What is
    piped into it is asked of the command before it, which is then neither a reader in a
    pipeline of readers nor a sed -i of this kind. A second name (a hard link) of a program
    is not looked for here."""
    if p["scope"] != (0,) or p["inner"] or p["openers"] or p["how"] not in ("&&", ";", "\n", "end"):
        return False
    words = raw_words(cmd[p["start"]:p["end"]])
    if not words or len(words) != 3 or any(op for _, op in words) or words[0][0] != "cp":
        return False
    for w, _ in words[1:]:
        if not written_out(w):
            return False
        if w[0] in "\x27\"":
            w = w[1:-1]
        if not w.startswith("/"):
            return False
        names = (os.path.basename(w.rstrip("/")), os.path.basename(os.path.realpath(w)))
        if any(not n or not n.isascii() or n.casefold() in TAKEN_AT_THEIR_WORD for n in names):
            return False
    # w is the second place here.
    return not (w.endswith("/") or os.path.isdir(w))

def sed_expressions_as_text(cmd):
    """cmd with each expression of a sed -i that is text blanked, or cmd unchanged wherever a
    term of the row does not hold or cannot be read (claude-config#5149). Each expression
    blanked is kept in SED_WORDS, and is judged as the file of that name."""
    if "-i" not in cmd or not SED_NAMED.search(cmd):
        return cmd
    try:
        parts, unsure = [], []
        _sw.commands(cmd, parts=parts, unsure=unsure)
        if unsure or _sw.read_crudely(cmd):
            return cmd
        found, of_this_kind = [], []
        top = sorted((p for p in parts if p["scope"] == (0,)), key=lambda p: p["start"])
        order = sorted(parts, key=lambda p: p["start"])
        place, asked = dict((id(q), k) for k, q in enumerate(order)), {}
        def set_aside(q):
            """Whether the command q is a reader in a pipeline of readers, or a plain copy."""
            at = place[id(q)]
            if at not in asked:
                asked[at] = only_reads(cmd, order, at, [], [], True) == "reads" or copies_aside(cmd, q)
            return asked[at]
        for k, p in enumerate(top):
            if p["inner"] or p["openers"] or p["how"] in ("|", "&"):
                continue
            # Before it, only a cd, another sed -i of this kind and, after the first such sed, a
            # reader or a plain copy: any other command may give sed another meaning, in a
            # spelling no list of them would hold.
            if not all(q["start"] >= p["start"] or q in of_this_kind or sets_nothing_up(cmd, q)
                       or (of_this_kind and q["start"] > of_this_kind[0]["start"] and set_aside(q)) for q in parts):
                continue
            # Nor a sed that anything is piped into: only one that stands alone in its pipeline.
            before = cmd[:p["start"]].rstrip()
            if (k and top[k - 1]["how"] == "|") or before.endswith("|&") \
                    or (before.endswith("|") and not before.endswith("||")):
                continue
            scripts = sed_scripts(cmd[p["start"]:p["end"]])
            for a, b, value in scripts:
                found.append((p["start"] + a, p["start"] + b, value))
            if scripts:
                of_this_kind.append(p)
        if not found:
            return cmd
        # Every other command is a cd or, after the first such sed, a pipeline of readers or a
        # plain copy: a write this gate does not read when it stands alone was refused beside
        # the expression.
        first = min(p["start"] for p in of_this_kind)
        for q in order:
            if q in of_this_kind or not cmd[q["start"]:q["end"]].strip() or sets_nothing_up(cmd, q):
                continue
            if q["start"] < first or not set_aside(q):
                return cmd
        narrowed = blanked(cmd, [(a, b) for a, b, _ in found])
        if NOT_PLAIN_SED.search(narrowed) or not defines_nothing(cmd, parts):
            return cmd
        for _, _, value in found:
            SED_WORDS.add(value)
        return narrowed
    except Exception:
        return cmd

# THE PLACES AN INLINE PYTHON SCRIPT MAKES OR HOLDS IN A LONGER STRING (claude-config#5169, #5150).
#
# Where a script writes was read from its quoted words alone: a word in quotes that names
# payload/. So a place the script puts together was read by nothing, and neither was one that
# sits inside a longer string. Each wrote into a checkout unseen, measured on stand in files:
#
#   open(os.path.join("payload", "hooks", "x.sh"), "w")       words joined by a call
#   open("pay" + "load/hooks/x.sh", "w")                      or by a +, or two strings side by side
#   open(os.path.join(os.environ["RA"], "payload", "x"), "w") a value from the environment
#   Path("payload/hooks/a b.sh").write_text("x")              a name with a space
#   for p in "payload/a payload/b".split(): open(p, "w")      a list of paths in one string
#
# So Python is asked what the script says (ast), in the text the "paths" reading has, where the
# rows of TEXT_KINDS have already blanked what is only text. Three readings, each only added:
#
#  1. What one expression makes. Words joined by +, by / on a path object, by a join( or a
#     joinpath(, by a path type given several words, in an f string, by .format or by % are
#     judged as the one place they make. A name set once, to such words, stands for them, and
#     the folder the script runs in stands for itself (os.getcwd(), Path.cwd(), os.curdir, in
#     a script that holds no chdir and gives os, the path type and getcwd no meaning of its
#     own). Any other piece (the environment, a call, a name set twice, a name from a loop)
#     is a value only the run knows, written ${the piece as the script has it}, or $_ where
#     that would read as a value of the shell. What such a place is judged by:
#       a. Where the piece comes after every payload word and a folder stands before it, the
#          words up to that folder are the known part of the place, and they are judged where
#          they land, as a typed path is: refused in a payload folder at risk, let through
#          in a folder that is none.
#       b. Where a payload word follows the piece, or no folder stands before it, where the
#          place lands cannot be told: the piece may be a full path, which a join starts
#          over from, or a folder of any name. It is judged as a typed path holding a shell
#          variable is: refused where its words name payload, whatever folder is written
#          before the piece.
#       c. Where the script writes out every place it opens (script_places_known), such a
#          place is handed to no call that takes a file, so it is no place the script opens
#          (a web address, a message), unless that test takes the piece itself for written
#          out (a call of os or tempfile this reading follows no further, so a place under
#          tempfile.mkdtemp() is refused by b).
#  2. A string that is one word naming payload once Python has read it, where the script spells
#     it some other way (an escape, a line joined by a backslash, two strings side by side).
#  3. A longer string, and a place made in 1 that holds a space: its payload words, and the
#     whole of it where it is one line, since a name may hold a space. Only where the script
#     does not write out every place it opens (script_places_known, the test the script string
#     row of TEXT_KINDS makes) or takes a module or a name of one under another name. Where
#     every place is written out, no longer string can be a file the script opens, and a script
#     that only mentions a payload path in what it writes is read as it was.
#
# A place that names no payload folder and holds a slash is judged by where it really is (MAYBE),
# and never by how many names the file there has (TEXT): that is asked of a path the script has
# whole in quotes. A script Python cannot parse has every payload word it holds outside a comment
# taken for a write. Held to PLACES_MAX places that name payload and as many that name none for
# one script: with more, the rest cannot be told, and that is refused in its own words (UNTOLD).
# Each step is taken once for each piece of the script, so the reading grows with its size.
PLACE = object()  # marks a place read here: (PLACE, its words, whether they name payload)
PLACES_MAX = 256
# No path is longer than this, so a name that stands for more is a value, never a place.
PLACE_CHARS = 1024
PLACE_NAMES = re.compile(r"(?i)payload/|(?:^|/)payload\Z")
QUOTED_PLACE = re.compile(r"(?=([\"\x27])([^\"\x27\s]*)\1)")
PLACE_STEPS = ("expandvars", "expanduser", "abspath", "realpath", "normpath", "normcase", "fspath", "fsdecode",
               "fsencode", "str", "strip", "rstrip", "lstrip", "resolve", "absolute", "as_posix", "decode", "encode")
FORMAT_FIELD = r"%(?:\([^)\n]*\))?[-#0 +]*[0-9*]*(?:\.[0-9*]+)?[sdrifaxXeEgGco]"

def script_places(script):
    """(the places, whether there were more than are read). A place is (its words, whether they
    name payload), one for each place an inline Python script makes in one expression or holds
    in a string, by the readings above. Raises where Python cannot parse the script."""
    tree = ast.parse(script)
    nodes = list(ast.walk(tree))
    stores, assigns, bad, from_names, renamed = {}, {}, set(), [], False
    # A script that moves to another folder, by whatever name it calls that, has no folder its
    # places can be judged from.
    moves = "chdir" in script
    # own: the names the script gives a meaning of its own, so os, a path type or getcwd under
    # one of them no longer comes from Python. patched: the names it sets on something else
    # (os.getcwd). from_os: the names taken from os as they are.
    own, patched, from_os = set(), set(), set()
    for n in nodes:
        if isinstance(n, ast.Name) and not isinstance(n.ctx, ast.Load):
            stores[n.id] = stores.get(n.id, 0) + 1
            own.add(n.id)
        if isinstance(n, ast.Attribute) and not isinstance(n.ctx, ast.Load):
            patched.add(n.attr)
        if isinstance(n, (ast.Import, ast.ImportFrom)):
            home = None if isinstance(n, ast.Import) or n.level else n.module
            for a in n.names:
                if a.asname or a.name == "*" or home not in (None, "os", "pathlib"):
                    own.add(a.asname or a.name)
                elif home == "os":
                    from_os.add(a.name)
        elif not isinstance(n, (ast.alias, ast.keyword)):
            for field in ("name", "rest", "arg"):
                if isinstance(getattr(n, field, None), str):
                    own.add(getattr(n, field))
        if isinstance(n, (ast.Global, ast.Nonlocal)):
            own.update(n.names)
        if isinstance(n, ast.Assign) and len(n.targets) == 1 and isinstance(n.targets[0], ast.Name):
            assigns.setdefault(n.targets[0].id, []).append(n.value)
        for field in ("name", "rest", "arg", "asname"):
            if isinstance(getattr(n, field, None), str):
                bad.add(getattr(n, field).split(".")[0])
        if isinstance(n, (ast.Global, ast.Nonlocal)):
            bad.update(n.names)
        if isinstance(n, (ast.Import, ast.ImportFrom)):
            renamed = renamed or any(a.asname or a.name == "*" for a in n.names)
            if isinstance(n, ast.ImportFrom) and n.module and not n.level and n.module.split(".")[0] in SCRIPT_FILE_MODULES:
                from_names += [a.name for a in n.names]
    taken = set()
    rows = []
    def hole(n):
        # The piece as the script has it, cut from its own line by the offsets Python gives, the
        # lines split once. With no space in it, so a place is one word whatever the piece holds.
        if not rows:
            rows.extend(r.encode("utf-8", "replace") for r in re.split(r"\r\n|\r|\n", script))
        src = ""
        if getattr(n, "end_lineno", None) == getattr(n, "lineno", 0) and n.lineno <= len(rows):
            src = re.sub(r"\s+", "", rows[n.lineno - 1][n.col_offset:n.end_col_offset].decode("utf-8", "replace"))
        plain = src and len(src) <= 60 and re.search(r"[{}`\x00-\x1f\x7f]|(?i:payload)", src) is None
        # A name of the script spelled HOME or PWD is no value of the shell, so it is never
        # written as one the place of a path would fill in.
        return "${" + src + "}" if plain and src not in ("HOME", "PWD") else HOLE
    def here(name):
        # Whether a call or a value reached by this name still stands for the folder the script
        # runs in: the script stays in that folder and gives no such name a meaning of its own.
        return not moves and name not in own and "*" not in own and not patched & set(("getcwd", "cwd", "curdir"))
    def joined(pieces):
        out = ""
        for p in pieces:
            out = p if not out or p.startswith("/") else out.rstrip("/") + "/" + p
        return out
    def spread(args):
        # f(*[a, b]) hands f the words a and b.
        out = []
        for a in args:
            out += a.value.elts if isinstance(a, ast.Starred) and isinstance(a.value, (ast.List, ast.Tuple)) else [a]
        return out
    def root_of(n):
        while isinstance(n, ast.Attribute):
            n = n.value
        return n.id if isinstance(n, ast.Name) else None
    named, chain = {}, [0]
    def piece(n, depth=0, own=True):
        # own: n is written inside the expression being judged, so it is judged with that
        # expression and never by itself. What a name stands for is written elsewhere, and is
        # judged there as well.
        if own:
            taken.add(id(n))
        if depth > 24:
            return hole(n)
        if isinstance(n, ast.Constant):
            if isinstance(n.value, str):
                return n.value
            return n.value.decode("utf-8", "replace") if isinstance(n.value, bytes) else hole(n)
        if isinstance(n, ast.JoinedStr):
            return "".join(piece(v, depth + 1, own) for v in n.values)
        if isinstance(n, ast.FormattedValue):
            return piece(n.value, depth + 1, own)
        if isinstance(n, ast.Name):
            # What a name set once stands for is worked out once, however often it is used.
            if n.id not in named:
                values = assigns.get(n.id, [])
                if n.id in bad or len(values) != 1 or stores.get(n.id, 0) != 1 or chain[0] >= 24:
                    return hole(n)
                named[n.id] = None
                chain[0] += 1
                v = piece(values[0], 0, False)
                chain[0] -= 1
                named[n.id] = v if len(v) <= PLACE_CHARS else None
            return hole(n) if named[n.id] is None else named[n.id]
        if isinstance(n, ast.Attribute) and n.attr == "curdir" and root_of(n) == "os" and here("os"):
            return "."
        if isinstance(n, ast.BinOp):
            if isinstance(n.op, ast.Add):
                return piece(n.left, depth + 1, own) + piece(n.right, depth + 1, own)
            if isinstance(n.op, ast.Div):
                return joined([piece(n.left, depth + 1, own), piece(n.right, depth + 1, own)])
            if isinstance(n.op, ast.Mod):
                right = n.right.elts if isinstance(n.right, ast.Tuple) else [n.right]
                given = [] if isinstance(n.right, ast.Dict) else [piece(e, depth + 1, own) for e in right]
                return re.sub(FORMAT_FIELD, lambda m: given.pop(0) if given and "(" not in m.group(0) else HOLE,
                              piece(n.left, depth + 1, own))
            return hole(n)
        if isinstance(n, ast.Call):
            f = n.func
            name = f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else ""
            # The folder the script runs in is the one its places are judged from, unless the
            # script moves to another or the call does not come from Python.
            if name in ("getcwd", "cwd") and not n.args and not n.keywords \
                    and (here(f.id) and f.id == "getcwd" and f.id in from_os if isinstance(f, ast.Name)
                         else root_of(f) in ("os", "pathlib") + SCRIPT_PATH_TYPES and here(root_of(f))):
                return "."
            if name == "join" and isinstance(f, ast.Attribute):
                sep = f.value.value if isinstance(f.value, ast.Constant) else None
                if isinstance(f.value, ast.Attribute) and f.value.attr == "sep" and root_of(f.value) == "os":
                    sep = "/"
                if sep is not None or isinstance(f.value, ast.Constant):
                    if isinstance(sep, str) and len(n.args) == 1 and isinstance(n.args[0], (ast.List, ast.Tuple)):
                        return sep.join(piece(e, depth + 1, own) for e in n.args[0].elts)
                    return hole(n)
                return joined([piece(a, depth + 1, own) for a in spread(n.args)]) if n.args else hole(n)
            if name == "joinpath" and isinstance(f, ast.Attribute):
                return joined([piece(f.value, depth + 1, own)] + [piece(a, depth + 1, own) for a in spread(n.args)])
            if name in SCRIPT_PATH_TYPES:
                return joined([piece(a, depth + 1, own) for a in spread(n.args)]) if n.args else "."
            if name == "format" and isinstance(f, ast.Attribute):
                given = [piece(a, depth + 1, own) for a in n.args]
                by_name = dict((k.arg, piece(k.value, depth + 1, own)) for k in n.keywords if k.arg)
                met = [0]
                def field(m):
                    key = re.split(r"[.\[!:]", m.group(1), 1)[0]
                    if key == "":
                        key = str(met[0])
                        met[0] += 1
                    if key.isdigit():
                        return given[int(key)] if int(key) < len(given) else HOLE
                    return by_name.get(key, HOLE)
                return re.sub(r"\{([^{}\n]*)\}", field, piece(f.value, depth + 1, own))
            if name in PLACE_STEPS:
                of_module = isinstance(f, ast.Name) or root_of(f) in ("os", "posixpath", "ntpath", "pathlib")
                if of_module and n.args:
                    return piece(n.args[0], depth + 1, own)
                if isinstance(f, ast.Attribute) and not of_module:
                    return piece(f.value, depth + 1, own)
        return hole(n)
    told = []
    try:
        written_out = not renamed and script_places_known(tree, from_names, told)
    except Exception:
        written_out = False
    out, seen, count, more = [], set(), {True: 0, False: 0}, [False]
    def note(words):
        at = SHELL_VALUE.search(words)
        if at is not None and PLACE_NAMES.search(words) and PLACE_NAMES.search(words, at.start()) is None:
            # A piece only the run knows, after every payload word. The words before it, to the
            # folder they end in, are the known part of the place, judged where it lands. Where
            # a payload word follows the piece, or no folder stands before it, where the place
            # lands cannot be told (the piece may be a full path, or a folder of any name), and
            # its words are kept whole.
            known_part = words[:words.rfind("/", 0, at.start()) + 1]
            if [s for s in known_part.split("/") if s not in ("", ".")]:
                words = known_part
        if words in seen or "\n" in words or "\x00" in words:
            return
        sure = PLACE_NAMES.search(words) is not None
        if count[sure] >= PLACES_MAX:
            more[0] = True
            return
        count[sure] += 1
        seen.add(words)
        out.append((words, sure))
    def longer(value):
        if written_out:
            return
        whole = value.strip()
        if PLACE_NAMES.search(whole):
            note(whole)
        for m in re.finditer(PAYLOAD_WORD, value):
            note(m.group(0))
    # The words the script has whole in quotes: the reading of quoted words judges those.
    quoted = set(m.group(2) for m in QUOTED_PLACE.finditer(script) if PLACE_NAMES.search(m.group(2)))
    for n in nodes:
        # A piece of a place already made above is judged with that place, never by itself.
        if id(n) in taken:
            continue
        if isinstance(n, ast.Constant) and isinstance(n.value, str):
            v = n.value
            if re.search(r"[\s\"\x27]", v):
                longer(v)
            elif PLACE_NAMES.search(v) and v not in quoted:
                note(v)
            continue
        made = isinstance(n, ast.JoinedStr) or (isinstance(n, ast.BinOp) and isinstance(n.op, (ast.Add, ast.Div, ast.Mod)))
        if isinstance(n, ast.Call):
            f = n.func
            name = f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else ""
            made = name in ("join", "joinpath", "format") + SCRIPT_PATH_TYPES
        if not made:
            continue
        v = piece(n)
        # Where the script writes out every place it opens, a place with a piece only the run
        # knows is handed to no call that takes a file, unless that test takes the piece for
        # written out (a call of os it can follow no further).
        if written_out and SHELL_VALUE.search(v) and not (told and told[0](n)):
            continue
        if re.search(r"\s", v):
            longer(v)
        elif PLACE_NAMES.search(v) or ("/" in v and "$" not in v):
            note(v)
    return out, more[0]

def unread_places(script):
    """(every payload word of a script Python could not parse, each taken for a write, whether
    there were more than are read). A comment is set aside where the script can still be cut
    into its words: a version of Python newer than the one this gate runs under may parse what
    this one cannot, and a comment is no place in any version."""
    text = script
    try:
        lines = script.split("\n")
        for tok in tokenize.generate_tokens(io.StringIO(script).readline):
            if tok.type == tokenize.COMMENT:
                row, start = tok.start
                lines[row - 1] = lines[row - 1][:start] + " " * (tok.end[1] - start) + lines[row - 1][tok.end[1]:]
        text = "\n".join(lines)
    except Exception:
        text = script
    words = list(dict.fromkeys(m.group(0) for m in re.finditer(PAYLOAD_WORD, text)))
    return [(w, True) for w in words[:PLACES_MAX]], len(words) > PLACES_MAX

# THE TEXT A COMMAND ONLY WRITES, DECIDED IN ONE TABLE (claude-config#5081).
#
# A command holds text it only writes: words the shell runs nothing from, handed to no program as
# a command. The readings in READINGS, below, take such text for a write when it looks like one: the reading
# of every line as shell ("lines": a line that starts with mkdir, or holds a redirect), the
# reading of a quoted payload path in a script that writes ("paths"), and the reading of a
# command string a script hands to a shell ("strings"). The commands the shell itself runs are
# read by lib/shell-words.py ("commands"). A kind of text narrowed for one reading alone is still
# refused by the others, so the same harmless string is refused by each reading in turn.
#
# So what is text is decided once, here. Each row is one kind of text: the function that blanks
# it, line breaks kept, and hands the command back unchanged wherever its terms do not hold or
# cannot be read, and the readings it is text for. Every reading takes its text from as_read(),
# and nothing else narrows what a reading sees. A new kind is a new row, and each row loosens
# this gate, so each is a decision of Dan made on its own terms:
#
#   printed        the single quoted arguments of a plain printf or echo (#3152, #3184).
#   copied         a heredoc body only cat or tee copies into a named file (#2722, #2789). Not
#                  text for "commands": the shared reader takes a body for no command already,
#                  and whether cat or tee is still itself is asked of the words of the body.
#   script string  the inside of a longer string of an inline Python script (#5081).
#   file script string  the same, of a Python file cat writes and python3 then runs (#5149).
#   copied and read     a body cat or tee copies, cat named by its full path too, into a file
#                       that the rest of the command only reads (#5149).
#   parsed only    a bash -n of such a file, which runs none of it (#5149). Text for
#                  "commands" alone: the shared reader takes any file bash is given for one it
#                  runs, and the other readings find nothing to judge in those three words.
#   sed expression the expression of sed -i, still judged as the file of that name (#5149).
#
# "lines", "paths" and "strings" are read from the same segments in the loop below, so a row is
# text for all three or for none of them. A table that says otherwise, or names a reading there
# is none of, stops this reading before it judges anything, and a call this gate could not read
# is refused as any such call is (refuse_unread).
#
# One more reading asks only whether a script writes at all ("writes"). The printed and copied
# rows are text for it, as they were. The script string row is not: a writing call named
# inside a string still makes the script one that writes, so a path it names whole is judged.
READINGS = ("commands", "lines", "paths", "strings", "writes")
TEXT_KINDS = (
    {"kind": "printed", "blank": printed_as_text, "text_for": ("commands", "lines", "paths", "strings", "writes")},
    {"kind": "copied", "blank": copied_as_text, "text_for": ("lines", "paths", "strings", "writes")},
    {"kind": "script string", "blank": script_strings_as_text, "text_for": ("commands", "lines", "paths", "strings")},
    {"kind": "file script string", "blank": file_script_strings_as_text, "text_for": ("commands", "lines", "paths", "strings")},
    {"kind": "copied and read", "blank": copied_and_read_as_text, "text_for": ("lines", "paths", "strings", "writes")},
    {"kind": "parsed only", "blank": parsed_only_as_nothing, "text_for": ("commands",)},
    {"kind": "sed expression", "blank": sed_expressions_as_text, "text_for": ("commands", "lines", "paths", "strings", "writes")},
)
for _row in TEXT_KINDS:
    if any(r not in READINGS for r in _row["text_for"]) \
            or len([r for r in ("lines", "paths", "strings") if r in _row["text_for"]]) not in (0, 3):
        raise SystemExit("payload-write-gate.sh: the row " + _row["kind"] + " of TEXT_KINDS names readings this gate cannot give it")
AS_TYPED = cmd
_blanked = {}

def as_read(reading):
    """The command as one reading sees it: each kind of text that is text for that reading
    blanked, in the order of the table. A row that fails blanks nothing."""
    if reading not in READINGS:
        raise KeyError(reading)
    text = AS_TYPED
    for row in TEXT_KINDS:
        if reading in row["text_for"]:
            if (row["kind"], text) not in _blanked:
                try:
                    _blanked[(row["kind"], text)] = row["blank"](text)
                except Exception:
                    _blanked[(row["kind"], text)] = text
            text = _blanked[(row["kind"], text)]
    return text

cmd = as_read("commands")

CD_TO = object()  # marks a segment that is a directory the commands after it run in
AGAIN = object()  # marks segments added by claude-config#3855, read after every segment read before it
crude = segments_of(as_read("lines"))
segments = list(crude)
# The commands a shell runs from its -c string, eval from its words and env -S from its string
# (claude-config#1478), read by lib/shell-words.py as commands of their own, each after a cd to the
# directory it runs in, so a cd inside one moves only what follows it there. Only added to the
# segments of the whole command above, which still read every line of it, heredoc bodies included,
# except a body only cat or tee copies into a named file, which is blank there (claude-config#2722),
# and the single quoted arguments of a plain printf or echo, blank the same way (claude-config#3152),
# and every other kind of text TEXT_KINDS names for the "lines" reading. So are the commands inside a substitution, which those segments never read as commands of their
# own, those in the body of a heredoc whose end marker is unquoted among them, since the shell runs
# them too (claude-config#2053). And with a heredoc, every command it runs, each in the directory it
# runs in: the segments above read a cd in a body as moving the commands after it, which the shell
# never does (claude-config#2080).
try:
    for d, text, _, _, depth in _sw.every_command(cmd):
        if depth > 0 or "$(" in cmd or "`" in cmd or "<<" in cmd:
            # The directory itself, never a cd segment: those are cut into words at each space,
            # so a checkout whose path holds one resolved against its first word (#2080). One the
            # reading could not work out is kept as its words, never as where the session is (#2128).
            segments += [(CD_TO, move(d, cwd) if d else cwd)] + whole_commands(text) + re.split(r"&&|\|\||;|\||\n", text)
    # A reading that may leave out a command the line hands a shell, one made as the line runs or
    # one behind a quote that never closes, is no reading of that command (claude-config#4507).
    unread = _sw.read_crudely(cmd)
except Exception:
    unread = True
READING_NOW[0] = "crude"
if unread:
    # With no reading of the wrapped commands, a command naming a wrapper has every payload path it
    # holds taken for a write: the reading that sees more writes, never fewer (L42). So does one
    # with a heredoc, whose body lines the cut above reads as shell: a cd in a body moves the writes
    # after it there, and only this reading put them back where the shell runs them (#2080).
    # Each path is judged where the session is AND wherever any cd in the command could have left
    # it, since which of those it runs in cannot be read here (claude-config#2128).
    if "<<" in cmd or re.search(r"(^|[^A-Za-z0-9_.-])(bash|sh|zsh|dash|ksh|eval|env|find|watch|script|parallel)([^A-Za-z0-9_.-]|$)", cmd):
        bases, last = [cwd], cwd
        for m in re.finditer(r"(?:^|[\s;&|(])(?:cd|pushd)\s+([^\s;&|<>()]+)", cmd):
            last = move(m.group(1), last)
            bases += [move(m.group(1), cwd), last]
        for m in re.finditer(PAYLOAD_WORD, cmd):
            for b in bases:
                add(m.group(0), b)
# An inline script that can write, and names a payload path. Most of this repo own payload edits
# are made this way, and the path is routinely held in a variable before it is opened, so the test
# is the script holding a payload path AND any writing call at all, not the two on one line.
WRITE_CALLS = (r"open\([^)]*,\s*[\"\x27][^\"\x27]*[wax+]", r"\.write_(text|bytes)\(",
               r"shutil\.(copy|copy2|copyfile|copytree|move|rmtree)\(",
               r"os\.(replace|rename|remove|unlink|makedirs|mkdir|rmdir)\(", r"\.unlink\(",
               r"\.rename\(", r"\.touch\(", r"writeFileSync|appendFileSync|File\.write")
# MAKING A LINK IS A WRITE (claude-config#3537). A hard link or a symbolic link is a second name
# for a payload file, and a write through that name names no payload folder. So the call that makes
# one is refused where its script names a payload path, as ln is among the commands below: os.link,
# os.symlink, a path object linking to or from another, the Sync forms node has, File and FileUtils
# in ruby, link and symlink called bare as perl and php call them, with or without brackets, and a
# script that runs ln itself. Never readlink or unlink, which hold the same letters: the first
# reads, and the second is in the list above.
LINK_CALLS = (r"\.(?:sym|hard)?link(?:Sync|_to)?\(",
              r"(?<![A-Za-z0-9_.])(?:sym)?link(?:Sync)?\(",
              r"File\.(?:sym)?link\b|FileUtils\.(?:ln|link|symlink)",
              r"(?:^|[\s;&|(])(?:perl|ruby|php)\b[^\n]*?(?<![A-Za-z0-9_.])(?:sym)?link\s+[\"\x27$@]",
              r"[\[(,]\s*[\"\x27]ln[\"\x27]\s*[,\])]")
WRITE_CALLS += LINK_CALLS
# EVERY WAY PYTHON OPENS A FILE TO WRITE (claude-config#5169). The first pattern of WRITE_CALLS
# wants a comma and then a quote before the mode, and stops at the first closing bracket. So
# Path(p).open("w"), open(p, mode="w") and open(f(p), "w") were scripts that write nothing, and a
# payload path such a script names whole was judged by nobody. The words of each open( call are
# read here instead, brackets and quotes followed to the bracket that closes the call, and the
# call writes where:
#   1. a word of it is, whole, a mode that writes: the second word of open(, any word of .open(,
#      where a path object takes the mode first and a module (io, gzip) takes it second;
#   2. its mode= is such a mode, or is no quoted word at all, so it cannot be read;
#   3. the second word of open( is no quoted word: one that holds a mode that writes
#      ("w" if new else "r"), or a value, which cannot be read (never one with a dollar sign, a
#      variable of perl, php or the shell, nor the flag O_RDONLY);
#   4. open( is handed its words as a list (*words, **named).
# A call whose closing bracket is not found within OPEN_WORDS_MAX characters writes where any
# quoted word after it is such a mode. And any call to open( writes where the text also holds a
# flag os.open takes to write, in the call or held in a name. Such a flag with no call to open(
# anywhere is a word and nothing more, as in a search of a file for it.
# This reading is only added: the patterns above still say what they said.
OPEN_FLAG = re.compile(r"(?<![A-Za-z0-9_])O_(?:WRONLY|RDWR|APPEND|CREAT|TRUNC|EXCL)(?![A-Za-z0-9_])")
OPEN_CALL = re.compile(r"(?<![A-Za-z0-9_])open\s*\(")
OPEN_WORDS_MAX = 2000
QUOTED_ALONE = re.compile(r"[rbuRBU]{0,2}\\?([\"\x27])([^\"\x27\\\n]*)\\?\1\Z")
MODE_WORD = re.compile(r"\\?[\"\x27]([rwaxbt+]{1,4})\\?[\"\x27]")

def write_mode(word):
    """Whether word is a mode open() takes that writes: one of r, w, a and x, at most one of b
    and t, at most one +, no letter twice, and w, a, x or + among them."""
    return (len(set(word)) == len(word) and len([c for c in word if c in "rwax"]) == 1
            and not ("b" in word and "t" in word) and re.search(r"[wax+]", word) is not None)

def call_words(text, at):
    """(the words of the call whose opening bracket ends at text[at], cut at each comma of the
    call itself, whether its closing bracket was found)."""
    words, depth, start, k, end = [], 0, at, at, min(len(text), at + OPEN_WORDS_MAX)
    while k < end:
        c = text[k]
        if c == "\\":
            k += 1
        elif c in "\"\x27":
            k += 1
            while k < end and text[k] != c:
                k += 2 if text[k] == "\\" else 1
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                return words + [text[start:k]], True
            depth -= 1
        elif c == "," and depth == 0:
            words.append(text[start:k])
            start = k + 1
        k += 1
    return words + [text[start:end]], False

def opens_to_write(text):
    """Whether text holds a call to open( that may write, by the terms above."""
    if OPEN_FLAG.search(text) and OPEN_CALL.search(text):
        return True
    for m in OPEN_CALL.finditer(text):
        method = text[max(m.start() - 1, 0):m.start()] == "."
        words, closed = call_words(text, m.end())
        if not closed:
            if any(write_mode(w) for w in MODE_WORD.findall(text[m.end():m.end() + OPEN_WORDS_MAX])):
                return True
            continue
        for i, word in enumerate(words):
            word = word.strip()
            named = re.match(r"([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)\s*", word)
            value = word[named.end():] if named else word
            alone = QUOTED_ALONE.match(value)
            if named:
                if named.group(1) == "mode" and (alone is None or write_mode(alone.group(2))):
                    return True
            elif word.startswith("*"):
                if not method:
                    return True
            elif alone is not None:
                if write_mode(alone.group(2)) and (method or i == 1):
                    return True
            elif i == (0 if method else 1) and value:
                if any(write_mode(w) for w in MODE_WORD.findall(value)):
                    return True
                # A value is no mode this can read. Left as it was read before where it is a
                # variable of perl, php or the shell, whose open( takes its mode another way, and
                # where it is the flag that only reads.
                if not method and "$" not in value and re.fullmatch(r"(?:[A-Za-z_]+\.)*O_RDONLY", value) is None:
                    return True
    return False
# A script that runs a command from a list of words, as subprocess is given one, is read further
# down (word_lists, claude-config#3689 and #3775): no pattern for it is kept in this list.
# A script that runs ln as one string (os.system, subprocess, perl and ruby system, with or
# without brackets): the words of that string are what ln is given, so each is judged as a
# destination below, as the arguments of ln itself are. Only after a call that runs a command,
# never any quoted text starting with ln: a search of a payload file for those letters reads.
LN_STRING = r"(?:system|popen|Popen|exec[a-z]*|spawn[A-Za-z]*|run|call|check_call|check_output|getoutput)\s*\(?\s*[\"\x27](ln\s[^\"\x27]*)[\"\x27]"
WRITE_SCRIPT = any(re.search(p, as_read("writes")) for p in WRITE_CALLS)
try:
    OPENS_TO_WRITE = opens_to_write(as_read("writes"))
except Exception:
    # A call to open( this could not read is taken for one that writes.
    OPENS_TO_WRITE = True
# The first pattern takes any quoted word after a comma that holds w, a, x or + for a mode, the
# word "payload" in open(os.path.join(d, "payload", f)) among them, so by it alone a script that
# only reads such a place writes. What it says stands for every reading that was here. The
# reading of the places a script makes (script_places) is new, and asks for more than that
# pattern alone, so a read of a joined payload path is refused by nothing that let it through.
FIRST_PATTERN_ALONE = WRITE_SCRIPT and not OPENS_TO_WRITE and not any(re.search(p, as_read("writes")) for p in WRITE_CALLS[1:])
WRITE_SCRIPT = WRITE_SCRIPT or OPENS_TO_WRITE
# payload in any letter case: a volume that does not tell case apart opens the same folder.
SCRIPT_PATH = r"[\"\x27]([^\"\x27\s]*(?i:payload)/[^\"\x27\s]*)[\"\x27]"
# Any other quoted word holding a slash, or starting at the home folder: it may be a path.
MAYBE_PATH = r"[\"\x27]((?:~|[^\"\x27\s]*/)[^\"\x27\s]*)[\"\x27]"

# A COMMAND STRING AN INLINE SCRIPT HANDS TO A SHELL IS A COMMAND (claude-config#3689).
#
# os.system, subprocess given one string, perl, ruby, php and awk system, node execSync: each runs
# the words of a quoted string as a shell command, and nothing above read them, because a quoted
# word with a space in it is no payload path to SCRIPT_PATH. LN_STRING read such a string for ln
# alone. On stand in files, a copy, a move, a remove and a redirect through a link were each let
# through from inside one.
#
# So the string is read the way a command typed directly is, by the same two readers and no third:
# it is cut into commands by lib/shell-words.py, the reader every gate shares, and each is judged by
# the loop below, the one that judges a typed command, in the directory the script runs in. The
# string is ADDED to what is read: every segment read before is still read. That alone did not
# keep every refusal. The segments of a string also filled the set of paths the read of the whole
# command leaves out, and a write the gate on main refused was let through that way until the
# string was given no say in that set (placed_own, below). With that, the 99 made up commands of
# the review of 2026-11-27 hold none that main refuses and this gate lets through; that is a
# measurement over those commands, and no proof for every command (L42).
#
# A string put together as the script runs is read as far as its words go, each value marked as
# one only the shell knows, so a path with one in it is judged as a typed path holding a variable
# is. Where the PROGRAM is a value (os.system(cmd), f"{tool} a b"), what will run cannot be told,
# and that is refused in its own words (UNTOLD) when the call names a payload/ path or runs inside
# one: the same narrowing an unreadable call gets above, so a script in another project that runs
# a value is not refused for a config it never touches.
#
# Held to a count: at most STRINGS_MAX strings are read from one command, a string inside a string
# included, and one more is refused as a command this gate could not finish reading.
UNTOLD = "\x04"
STRINGS_MAX = 256
HOLE = "$_"
NAMES_PAYLOAD = r"(?i)(?:^|[^A-Za-z0-9_.-])payload/|/payload(?:$|[^A-Za-z0-9_.-])"
IN_PAYLOAD = r"(?i)(?:^|/)payload(?:/|$)"
QUOTE = r"(\\?(?:\"\"\"|\x27\x27\x27|[\"\x27]))"
RUN_NAME = (r"(?<![A-Za-z0-9_])(?:system|popen|Popen|exec[A-Za-z]*|spawn[A-Za-z]*|run|call|check_call"
            r"|check_output|getoutput|getstatusoutput|shell_exec|passthru|proc_open|do\s+shell\s+script)")
# A string of up to STRING_CHARS characters, so that a quote that never closes costs each call that
# opens one a bounded search, never the rest of a long command. In the string, a backslash is only
# ever read together with the character after it, and anything else alone: were a backslash also
# readable alone, a run of them before a quote that never closes could be read in a number of ways
# that doubles every two characters, and the search would never end.
STRING_CHARS = 4000
RUN_STRING = re.compile(r"(?:" + RUN_NAME + r"\s*(\(?)\s*|" + SHELL_LIST + r")([rbuRBUfF]{0,2})" + QUOTE
                        + r"((?:\\.|(?!\3)[^\\]){0,%d}?)\3\s*(\.format\b|[+%%.])?" % STRING_CHARS, re.S)
# Where such a string OPENS. One that opens with more than STRING_CHARS characters after it and
# does not close within them is one the bound cut off: refused as untold, never let through unread
# (L42). Only then: in a shorter command a quote that never closes is no string a script runs, as
# the script would not parse, and is most often a quote of the shell read as one opening, the
# closing quote of grep -n "system" or "os.system(".
RUN_OPEN = re.compile(r"(?:" + RUN_NAME + r"\s*(\(?)\s*|" + SHELL_LIST + r")([rbuRBUfF]{0,2})" + QUOTE, re.S)
UNTOLD_LONG = ("payload-write-gate.sh could not tell what that string will run: it reads a command string an "
               "inline script hands to a shell only up to %d characters, and this one goes on past that "
               "without its quote closing." % STRING_CHARS)
# perl, ruby and php run a command written in backquotes, or after qx or %x. Read only in a command
# that runs one of them on an inline script, never wherever the word appears: a template string in
# node is written in backquotes too, and so is Markdown.
TICK_LANGUAGE = re.compile(r"(?:^|[^A-Za-z0-9_.-])(?:(?:perl|ruby)\s+(?:-\S+\s+)*-[A-Za-z0-9]*e"
                           r"|php\s+(?:-\S+\s+)*-r|(?:perl|ruby|php)\s+(?:-\S+\s+)*(?:-(?:\s|$)|<<))")
TICKED = re.compile(r"`([^`\n]+)`|(?:qx|%x)\s*[({\[<|/!]([^)}\]>|/!\n]+)[)}\]>|/!]")
# A call that hands a shell a value, where no string can be read at all. Never one whose value
# starts with a dot: os.system(...) is how prose writes the call.
RUN_VALUE = re.compile(
    r"(?<![A-Za-z0-9_])((?:os\.system|os\.popen|subprocess\.(?:run|call|check_call|check_output|Popen"
    r"|getoutput|getstatusoutput)|commands\.getoutput|child_process\.exec|execSync|execFileSync|spawnSync"
    r"|shell_exec|passthru|proc_open|system|popen)\s*\(\s*(?![rbuRBUfF]{0,2}\\?[\"\x27])(?!\[)"
    r"[^\s,).\"\x27][^,)\n]{0,60}\)?|system\s+[$@][A-Za-z_{][^\s;]{0,60})")
ALL_BASES = [cwd]
_last = cwd
for m in re.finditer(r"(?:^|[\s;&|(])(?:cd|pushd)\s+([^\s;&|<>()]+)", cmd):
    _last = move(m.group(1), _last)
    for b in (move(m.group(1), cwd), _last):
        if b not in ALL_BASES:
            ALL_BASES.append(b)

def add_literal(word, base):
    """A word the shell hands a command exactly as it is written, judged as the file of that name
    read from base. Nothing in it is a value or a pattern, so it is placed by its letters alone."""
    if word.startswith("/"):
        p = word
    elif base.startswith(UNKNOWN):
        p = base[len(UNKNOWN):].rstrip("/") + "/" + word
        if re.search(r"(^|/)payload(/|$)", p, re.I):
            targets.append("?" + p)
        return
    else:
        p = os.path.join(base, word)
    for q in (os.path.normpath(p), p):
        if q not in targets:
            targets.append(q)

# Each expression of sed -i taken for text is still the file a sed that reads it as one would
# edit (sed_expressions_as_text), in every folder a cd of the command could leave the shell.
# Every reading is asked for first, so each expression any of them blanked is here.
for _reading in READINGS:
    as_read(_reading)
READING_NOW[0] = "row: sed expression"
for _word in sorted(SED_WORDS):
    for _b in ALL_BASES:
        add_literal(_word, _b)

def untold(what, about, base, way="", also=""):
    """Note a part of the command this gate could not tell the writes of, when the call names a
    payload path or runs inside a payload folder. way is what to do instead, where that is not to
    run the command directly; it stands before the last field, which is a folder or empty. also
    is words the part is given that the call does not hold, asked for a payload path as the call
    is: those a script file hands the script file it runs."""
    if (re.search(NAMES_PAYLOAD, cmd) or re.search(NAMES_PAYLOAD, also)
            or re.search(IN_PAYLOAD, base.lstrip(UNKNOWN))):
        t = UNTOLD + re.sub(r"\s+", " ", what) + "\t" + re.sub(r"\s+", " ", about) + "\t"
        t += re.sub(r"\s+", " ", way) + "\t" if way else ""
        if t not in targets:
            targets.append(t)

UNTOLD_STRING = ("payload-write-gate.sh could not tell what that string will run: it is put together as the "
                 "script runs (a value, or a program word that is filled in), so a copy, move, redirect or "
                 "remove in it cannot be read from the command.")

def told(prefix, body, tail):
    """The readings of a string a script hands a shell: its words, with each value the script fills
    in marked as one only the shell knows, as written and with its escaped quotes undone."""
    outs = []
    b = re.sub(r"#\{[^{}\n]*\}", HOLE, body)
    if "f" in prefix.lower() or tail == ".format":
        b = re.sub(r"\{[^{}\n]*\}", HOLE, b)
    if tail == "%":
        b = re.sub(r"%(?:\([^)\n]*\))?[-0-9.]*[sdrif]", HOLE, b)
    for v in (b, re.sub(r"\\([\"\x27\\])", r"\1", b)):
        for w in ((v, v + HOLE) if tail in ("+", ".") else (v,)):
            if w not in outs:
                outs.append(w)
    return outs

def string_segments(text, b):
    """The segments of one command string, run in directory b: its own, cut as a typed command is,
    and those of each command a shell inside it runs, as the whole command has them above."""
    own = segments_of(text)
    out = [(CD_TO, b)] + own
    try:
        for d, inner, _, _, depth in _sw.every_command(text):
            if depth > 0 or "$(" in text or "`" in text or "<<" in text:
                out += [(CD_TO, move(d, b) if d else b)] + whole_commands(inner) + re.split(SEP, inner)
    except Exception:
        for m in re.finditer(PAYLOAD_WORD, text):
            add(m.group(0), b)
    # And each command of the string in the folder the shell really runs it in (claude-config#3855,
    # shell_runs). A string that reading cannot vouch for has each segment judged where the string
    # starts as well, whatever cd it holds.
    # Held back behind the AGAIN mark, as the same reading of the whole command is (below).
    again = []
    try:
        for dirs, inner in shell_runs(text, b):
            for d in dirs:
                again += [(CD_TO, d)] + segments_of(inner)
    except Exception:
        again = []
        for seg in own:
            again += [(CD_TO, b), seg]
    out.append((AGAIN, again))
    return out

def program_is_value(text):
    """Whether a command in text names its program by a value, so what runs cannot be told. A
    reading of it that fails is not one that found a program, so that cannot be told either (L11)."""
    try:
        for _, inner, _, why, _ in _sw.every_command(text):
            w = _sw.first_word(_sw.command_rest(inner)[0])[0]
            if (w and w[0] in "$`") or why == _sw.WHY_VARIABLE:
                return True
    except Exception:
        return True
    return False

# A COMMAND AN INLINE SCRIPT RUNS FROM A LIST OF WORDS IS A COMMAND TOO (claude-config#3775).
#
# subprocess given a list, node spawnSync given a program and a list, perl and ruby system given
# several words: each runs its first word with the rest as arguments. 3747 judged a list by a
# pattern of its own, a list that STARTS with one of a set of commands, and on 2026-11-26, on stand
# in files, 19 forms the typed reading refuses went through with exit 0 from a list beside a payload
# path: patch, an in place sed, perl and ruby, a dd writing to of=, git checkout, restore, rm and mv,
# and a remove or a move after sudo, env, nohup and timeout.
#
# So a list is no longer judged by a pattern. Its words are put together as the command they are
# and handed to the reading a command string gets (string_segments, above), which is the loop that
# judges a typed command. And whether the list writes at all, which decides whether a payload path
# quoted elsewhere in the script is taken for where it writes (WRITE_SCRIPT), is asked of the same
# three functions that loop asks. One judge, so nothing here can fall behind it.
#
# Two things are this route alone, because a list has no typed form to share them with. Finding the
# list: an opening bracket, a quoted first word and a comma, the test 3747 had, so every list it
# counted is still counted. And a word that is a value the script fills in: it is read as one only
# the shell knows (HOLE), as a value in a command string is. Only a list that writes is handed on
# and counted toward STRINGS_MAX, so a script full of calls that take quoted words costs nothing.
#
# A quote mark may stand behind a backslash, and the word then closes at the same two characters:
# in a script typed as a body in double quotes that is the only way to write a double quote, and
# the shell hands the script the mark alone (claude-config#3923).
import shlex
LIST_OPEN = re.compile(r"[\[(]\s*(?=[rbuRBUfF]{0,2}\\?[\"\x27])")
LIST_STRING = re.compile(r"([rbuRBUfF]{0,2})(\\?[\"\x27])((?:\\.|(?!\2)[^\\\n]){0,400}?)\2")
LIST_VALUE = re.compile(r"[^,\"\x27\[\](){}\s]+")
LIST_GAP = re.compile(r"\s*")
LIST_WORDS_MAX = 64

def word_lists(text):
    """(the text of the list, the command its words make) for each list of words in text."""
    out = []
    for m in LIST_OPEN.finditer(text):
        i, words, promised = m.end(), [], False
        while len(words) < LIST_WORDS_MAX:
            s = LIST_STRING.match(text, i)
            v = None if s else LIST_VALUE.match(text, i)
            if s:
                word = re.sub(r"\\([\"\x27\\])", r"\1", s.group(3))
                holed = re.sub(r"\{[^{}\n]*\}", HOLE, word) if "f" in s.group(1).lower() else word
                word, i = (shlex.quote(word) if holed == word else holed), s.end()
            elif v:
                word, i = HOLE, v.end()
            else:
                break
            promised = False
            j = LIST_GAP.match(text, i).end()
            if text[j:j + 1] != ",":
                # The end of the list, or a word with more joined to it (a value, a call): what is
                # joined is one only the script knows, and the reading of the list stops there.
                words.append(word if text[j:j + 1] in ("]", ")", "") else word + HOLE)
                i = j
                break
            # A comma promises a word. A list opened straight after one, as node is given a program
            # and then its arguments, goes on with the same command.
            words.append(word)
            promised = True
            i = LIST_GAP.match(text, j + 1).end()
            if text[i:i + 1] == "[":
                i = LIST_GAP.match(text, i + 1).end()
        if promised:
            words.append(HOLE)
        if len(words) > 1:
            out.append((text[m.start():i], " ".join(words)))
    return out

def list_writes(command):
    """Whether the command a list of words makes writes to any of its words: asked of the functions
    the loop that judges a typed command asks, on the words that loop would see."""
    words = command.split()
    found = git_command(words)
    if found:
        return bool(git_writes(found, cwd))
    return bool(plain_writes(*past_launchers(words)))

# A script holding a list that writes, and naming a payload path, is one that may write there, as
# a script holding any other writing call is. A reading of the lists that fails is taken for one
# that found a write, the reading that sees more writes, never fewer (L42).
LIST_WRITES = False
if not WRITE_SCRIPT or FIRST_PATTERN_ALONE:
    try:
        LIST_WRITES = any(list_writes(c) for _, c in word_lists(as_read("strings")))
    except Exception:
        LIST_WRITES = True
WRITE_SCRIPT = WRITE_SCRIPT or LIST_WRITES
FIRST_PATTERN_ALONE = FIRST_PATTERN_ALONE and not LIST_WRITES

strings_read = [0]
strings_ran = set()
def read_strings(text, bases, cut):
    """The segments to read for every command string in text that a script hands a shell. cut asks
    for the strings holding a command separator, which the cut into segments splits, and not cut
    for the rest, which a segment holds whole."""
    out = []
    # Whether a string whose program is a value is refused as untold: only one a call hands over in
    # brackets, a list naming a shell, or perl system and exec, which take none. A word such as run
    # or call straight before a quote is as often a shell function given a value, or prose, and a
    # string in backquotes as often a template: their words are read, and nothing more is claimed.
    found = [(m.group(2), m.group(4), m.group(5) or "", m.group(0),
              m.group(1) != "" or re.match(r"(?:system|exec)\b", m.group(0)) is not None)
             for m in RUN_STRING.finditer(text)]
    if TICK_LANGUAGE.search(cmd):
        found += [("", m.group(1) or m.group(2), "", m.group(0), False) for m in TICKED.finditer(text)]
    # A string the bound cut off (RUN_OPEN). Asked of the whole command only: a segment is cut at
    # every separator, those inside a string included, so in a segment a string that closes can look open.
    # And only of a string a call hands over, by the same test as a value above: a word such as run
    # before a quote is as often prose.
    if cut:
        for m in RUN_OPEN.finditer(text):
            if (len(text) - m.end() > STRING_CHARS and (m.group(1) != "" or re.match(r"(?:system|exec)\b", m.group(0)))
                    and RUN_STRING.match(text, m.start()) is None):
                for b in bases:
                    untold("a command string an inline script hands to a shell: " + m.group(0)[:80], UNTOLD_LONG, b)
    # What to read: each string as its readings, and each list of words that writes as the command
    # its words make. Where a separator falls is asked of the text as it stands in the command, so
    # a list written over several lines is read whole, from the whole command.
    todo = [(body, told(prefix, body, tail), whole, called) for prefix, body, tail, whole, called in found]
    todo += [(raw, [command], raw, False) for raw, command in word_lists(text) if list_writes(command)]
    for stands, readings, whole, called in todo:
        if bool(re.search(SEP, stands)) != cut:
            continue
        for s in readings:
            for b in bases:
                if (s, b) in strings_ran:
                    continue
                strings_ran.add((s, b))
                strings_read[0] += 1
                if strings_read[0] > STRINGS_MAX:
                    untold("a command holding more than %d command strings for a shell" % STRINGS_MAX,
                           "payload-write-gate.sh could not tell what all of them run: it reads at most "
                           "%d command strings an inline script hands to a shell from one command." % STRINGS_MAX, b)
                    return out
                out += string_segments(s, b)
                if called and program_is_value(s):
                    untold("a command string an inline script hands to a shell: " + whole[:80], UNTOLD_STRING, b)
    return out

# How many segments the command itself holds: every one after them is added from a command string
# or a list of words, here or as the loop below reads on.
OWN_SEGMENTS = len(segments)
READING_NOW[0] = "strings"
try:
    for extra in read_strings(as_read("strings"), ALL_BASES, True):
        segments.append(extra)
except Exception:
    untold("a command string an inline script hands to a shell", UNTOLD_STRING, cwd)

# EVERY COMMAND AGAIN, IN THE FOLDER THE SHELL REALLY RUNS IT IN (claude-config#3855, shell_runs
# above). Added after the segments of the command itself, which are read first and exactly as they
# were. This reading also cuts where the shell cuts: a command after a single &, which the cut
# into segments above never splits, is a command of its own here and is judged.
#
# A command the shared reader cannot vouch for (a quote left open, a line it is not sure the shell
# runs) has every segment judged in every folder a cd in it could have left the shell, the session
# folder first, with no cd followed, and cut at a single & as well: which of those folders it runs
# in cannot be read, so it is judged in each (L42).
#
# READ LAST, SO THE READING THAT WAS THERE IS NOT TOUCHED BY IT. These segments, those the same
# reading adds for a command string (string_segments) and each one put together for an xargs (Fed)
# are held back behind the AGAIN mark until every segment the gate read before this change has
# been read, strings found on the way included. So those are read in the order and with the notes
# (placed, the strings already read) they always had, and every destination they named is still
# named. What is read after them can only name more. The step that refuses asks each destination
# by itself and refuses on the first that is at risk, so a command is refused when ANY reading
# of it names one.
SINGLE_AMP = r"(?<![&>|<])&(?![&>])"
again = []
inline_scripts = []
READING_NOW[0] = "again"
try:
    for dirs, text in shell_runs(cmd, cwd, as_read("lines"), 0, inline_scripts):
        for d in dirs:
            again += [(CD_TO, d)] + segments_of(text)
except Exception:
    again = []
    for b in ALL_BASES:
        for seg in crude:
            for piece in dict.fromkeys([seg] + re.split(SINGLE_AMP, seg)):
                again += [(CD_TO, b), piece]
    # With no reading of which command is handed which script, no script is read here, and the
    # command keeps the reading it had. A file whose strings were blanked has not kept it, so
    # the places it makes are judged in every folder there is.
    inline_scripts = [(list(ALL_BASES), as_read("lines")[a:b]) for _, a, b in FILE_SCRIPTS]
# The places each inline Python script makes or holds in a longer string (script_places), judged
# in each folder the shell may run that script in. Only for a script that writes at all, as a
# quoted payload path is, and by more than the first pattern of WRITE_CALLS alone.
for dirs, script in (inline_scripts if WRITE_SCRIPT and not FIRST_PATTERN_ALONE else ()):
    try:
        places, more = script_places(script)
    except Exception:
        places, more = unread_places(script)
    for d in dirs:
        again += [(CD_TO, d)] + [(PLACE, words, sure) for words, sure in places]
        # More places than are read: the rest cannot be told, where the script holds the word
        # payload at all or runs inside a payload folder. Told last, so a place that was read
        # and lands in a payload folder is refused by its own name first.
        if more and (re.search(r"(?i)payload", script) or re.search(IN_PAYLOAD, d.lstrip(UNKNOWN))):
            again.append((PLACE, None, UNTOLD + "an inline Python script that makes more places than this gate reads\t"
                          + "payload-write-gate.sh could not tell where all of them are: it reads at most %d places that "
                            "name payload, and %d that name none, of those one script makes or holds in a longer "
                            "string.\t" % (PLACES_MAX, PLACES_MAX)
                          + "Write the script with fewer places, or write the paths it opens out in full, each a "
                            "whole word in quotes.\t"))
segments.append((AGAIN, again))

placed = set()
# WHAT THE SEGMENTS OF THE COMMAND ITSELF PLACED, AND NOTHING A STRING ADDED (claude-config#3775). The read
# of the whole command, below the loop, leaves out a path a segment placed. A segment added from a
# command string or a list of words filled the one set too, at the directory this gate believes the
# script runs in. So an open( call written over two lines, which only the read of the whole command
# sees, was let through when a string in the same script named the same path in an open( call
# after a cd this gate follows and the shell does not, one in brackets or a pushd and a popd: a
# write to the checkout the command runs in, which the gate on main refused (found in review,
# 2026-11-27). Such a segment still fills placed, for the segments read after it, and never this
# set, so that read leaves out exactly what it left out before any string was read.
placed_own = set()
# The list grows as it is read: a command string found in a segment is added to its end, with the
# directory it runs in before it, and read in its turn (claude-config#3689, STRINGS_MAX).
read_at = set()
# Any segment holding the letters of cd or pushd, however it is written: one too many is read
# twice, and one too few would leave the segments after it in the wrong folder.
FOLDER_CHANGE = re.compile(r"cd|pushd")
# What claude-config#3855 added is held here until the list as it was has been read to its end,
# and is then read in its turn (READ LAST, above).
held_back = []
reading_held = [False]
# Each command read whole (Whole) waits here, with the folder it runs in, until every other
# segment has been read, those held back included, and is then read as a segment put together
# here is. One found while these are read waits for the next round the same way.
whole_back = []
def in_turn():
    at = 0
    while True:
        if at == len(segments):
            if not reading_held[0] and held_back:
                reading_held[0] = True
                segments.extend(held_back)
                continue
            if not whole_back:
                return
            reading_held[0] = True
            segments.extend(whole_back)
            del whole_back[:]
            continue
        yield at, segments[at]
        at += 1
def segment_reading(at, seg):
    """Which reading a segment of the loop below belongs to, for the note beside the destinations."""
    if isinstance(seg, Fed):
        return "fed"
    if isinstance(seg, tuple) and seg and seg[0] is PLACE:
        return "places"
    if reading_held[0]:
        return "again"
    if at < len(crude):
        return "lines"
    return "commands" if at < OWN_SEGMENTS else "strings"
for at, seg in in_turn():
    READING_NOW[0] = segment_reading(at, seg)
    if isinstance(seg, Whole):
        whole_back.extend([(CD_TO, move(seg.folder, base) if seg.folder else base), Fed(seg)])
        continue
    # A segment put together here from the words a pipeline feeds xargs (Fed) is no segment of the
    # command itself, wherever it stands in the list.
    typed = at < OWN_SEGMENTS and not isinstance(seg, Fed)
    if isinstance(seg, tuple) and seg[0] is AGAIN:
        (segments if reading_held[0] else held_back).extend(seg[1])
        continue
    if isinstance(seg, Fed) and not reading_held[0]:
        # With the folder it stood in, since the segments held back are read after a cd of their own.
        held_back.extend([(CD_TO, base), seg])
        continue
    if isinstance(seg, tuple) and seg[0] is CD_TO:
        base = seg[1]
        continue
    if isinstance(seg, tuple) and seg[0] is PLACE:
        if seg[1] is None:
            if seg[2] not in targets:
                targets.append(seg[2])
        elif seg[2]:
            add(seg[1], base)
        else:
            # A made place that names no payload folder is judged by where it really is alone,
            # never by how many names the file there has: that is asked of a path the script
            # has whole in quotes, as it was before this reading.
            add_maybe(seg[1], base, False)
        continue
    # A segment held back that was already read in this folder says nothing new, so it is not read
    # twice (claude-config#3855: every command is added again in the folder the shell runs it in,
    # which for most commands is the folder it was read in). Never one that changes folder, which
    # moves the segments after it, and never a segment of the list as it was.
    if reading_held[0] and (base, seg.strip()) in read_at and not FOLDER_CHANGE.search(seg):
        continue
    read_at.add((base, seg.strip()))
    # A redirect TARGET: the word after > or >> (or 2>, &>, a fd form), attached or separated.
    for m in re.finditer(r"(?:^|[^0-9<>&|])(?:[0-9]*|&)>>?\s*([^\s;&|<>]+)", seg):
        add(m.group(1), base)
    # A script opens a relative path from where it runs, which is where a cd earlier in the command
    # left it, not the session directory (claude-config#2128).
    # A quoted path a script in this segment writes is the path reading, applied to the segment.
    segment_is = READING_NOW[0]
    READING_NOW[0] = "paths"
    for m in (re.finditer(SCRIPT_PATH, seg) if WRITE_SCRIPT else ()):
        add(m.group(1), base)
        placed.add(m.group(1))
        if typed:
            placed_own.add(m.group(1))
    for m in (re.finditer(MAYBE_PATH, seg) if WRITE_SCRIPT else ()):
        if m.group(1) not in placed:
            add_maybe(m.group(1), base)
    READING_NOW[0] = segment_is
    # A redirection among these words is placed with them, unlike in place_link below: this loop
    # and plain_writes judge a command as it is typed, and a typed link command with 2>/dev/null
    # run inside a payload folder is refused for that word. Taking it out here lets through
    # commands this gate has always refused, so it waits for an answer of its own (claude-config#3775).
    for m in re.finditer(LN_STRING, seg):
        for w in m.group(1).split()[1:]:
            if not w.startswith("-"):
                add(w, base)
        for w, folder in link_reads("ln", m.group(1).split()[1:], base):
            add(w, folder)
    # A link a script makes from two quoted words, its target read from the folder the link is in
    # (claude-config#3855, script_link_reads).
    for w, folder in script_link_reads(seg, base):
        add(w, folder)
    try:
        segments += read_strings(seg, [base], False)
        for m in RUN_VALUE.finditer(seg):
            untold("a command an inline script hands to a shell as a value: " + m.group(1)[:80], UNTOLD_STRING, base)
    except Exception:
        untold("a command string an inline script hands to a shell", UNTOLD_STRING, base)
    READING_NOW[0] = "paths"
    for m in re.finditer(OPENED_PATH, seg):
        add(m.group(1), base)
        placed.add(m.group(1))
        if typed:
            placed_own.add(m.group(1))
    READING_NOW[0] = segment_is
    words = seg.split()
    if not words:
        continue
    k = 0
    while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[k]):
        k += 1
    if k >= len(words):
        continue
    # What the command writes is asked of past_launchers, git_writes and plain_writes, above, which
    # a command an inline script runs from a list of words is asked too (claude-config#3775).
    head, args = past_launchers(words[k:])
    found = git_command(words[k:])
    if found:
        # Which words are settings the command gives git is asked of the reading that found git
        # (command_settings): a setting whose folder is itself called git (GIT_WORK_TREE=/x/git)
        # ends in the name of the program, so the program is never looked for among the words here.
        for w, gbase in git_writes(found, base, command_settings(words)):
            if w.startswith(UNREAD_FOLDER):
                what, about, way = w[1:].split("\t")
                for b in (base, gbase):
                    untold(what, about, b, way)
            else:
                add(w, gbase)
        continue
    if head in ("cd", "pushd"):
        dest = next((w for w in args if w == "-" or not w.startswith("-")), "~")
        base = move(dest, base)
        continue
    # A name that is the text a symbolic link holds is placed as that text, and the path the link
    # is made at as that path (typed_link, claude-config#5433).
    texts, count, more = typed_link(head, args)
    for n, w in enumerate(plain_writes(head, args)):
        add(w, base, as_typed(name_kind(n, texts, count)))
    for w, kind in more:
        add(w, base, kind)
    # A symbolic link reads its target from its own folder (claude-config#3855, link_reads).
    for w, folder in link_reads(head, args, base):
        add(w, folder, TYPED if texts else True)

# Read over the whole command too, for a script path the cut into segments split (a quoted path
# holding a ; or |): one no segment of the command itself placed is judged where the session is,
# as it always was, rather than not at all (L42). Asked of placed_own, never placed: a path a
# command string placed is still judged here.
READING_NOW[0] = "paths"
for m in (re.finditer(SCRIPT_PATH, as_read("paths")) if WRITE_SCRIPT else ()):
    if m.group(1) not in placed_own:
        add(m.group(1), cwd)
for m in re.finditer(OPENED_PATH, as_read("paths")):
    if m.group(1) not in placed_own:
        add(m.group(1), cwd)

# A LINK MADE BY A SCRIPT FILE THE COMMAND RUNS (claude-config#3689).
#
# Making a link is a write (#3537), read above from a command and from an inline script. A script
# FILE was read by nothing, so bash mk.sh, ./mk.sh and python3 mk.py made the second name unseen.
# Each script file the command runs is now read as it is on disk at this moment. A shell script is
# read by lib/shell-words.py, which already reads the script files a command runs for the other
# gates (its scripts list, claude-config#2301), a script it runs included; one larger than that
# reader takes is searched for its link commands as text. A python, perl, ruby, node, php, deno or bun script
# is searched for the calls that make a link, the ones LINK_CALLS and LN_STRING name for an inline
# script.
#
# ONLY a link is read from a file, and only where it can be PLACED, with the file an output
# redirection names: one of that link command (place_link), and one of any command of a shell
# script file the shared reader takes (shell_redirections). Every other write a script file
# makes is still caught after the call, by its destination, as before. A link whose path holds a
# value only the script knows is not judged here: the suites of this repository make such links in
# temporary folders by the hundred, and judging each as the payload write it may be would refuse
# running them. That is a choice left to Dan in the pull request of #3689.
#
# A script file that CANNOT BE READ (no file there now, a name holding a value, larger than
# FILE_MAX, not openable) is refused in its own words when the command names a payload/ path besides
# the script itself, or runs inside a payload folder. Only for a script the command itself runs,
# never one a script file runs. A file the command writes from a heredoc of its own is read from
# that text, which is in the command. A compiled program is no script and is left as it was.
#
# Held to a count: at most FILES_MAX script files are OPENED BY THIS GATE from one command. Those
# are a python, perl, ruby, node, php, deno or bun script, a file run by its path whose first line
# names no shell, and a shell script larger than the shared reader takes. A shell script the shared
# reader takes is read by that reader and is not counted here, however many the command runs: on
# 2026-11-27 a command running eleven of them was read through, and the link in the last refused.
#
# WHAT COUNTS IS A FILE THIS GATE GOES ON TO OPEN (claude-config#3775). The count went up for every
# occurrence of a script being run, before anything was known about the file: a name holding a
# value, which is never opened, a file that is not there, and the same file again. So a plain run
# of a test suite was refused at its ninth `bash "$HOOK"`, with no file opened for any of them. On
# 2026-11-26 on the personal MacBook that was 84 of the 410 suites of this repository and the
# whole run: 1,937 occurrences counted in them, 1,935 a name holding a value, and no file this
# loop would have opened had it gone on. Now a file is found first (file_found), and only one that
# is there to open is counted, once for each directory it is run in: a relative path in it lands
# somewhere else when it is run from somewhere else, so it is read again there, and that reading
# counts. What is not counted is treated as it was inside the first FILES_MAX: nothing is read
# from it, and a script the command itself runs that cannot be read keeps its refusal below.
# Carrying the loop on past those occurrences also reads the link commands after them, which the
# stop left unread.
FILE_MAX = 4 * 1024 * 1024
FILES_MAX = 8
MAYBE_MAX = 256
INTERPRETER = re.compile(r"(?:python[0-9.]*|perl|ruby|node|nodejs|php|deno|bun)\Z")
# The options each interpreter takes before its script file, since they differ: -I takes a folder
# in perl and ruby and nothing in python, and -c is an inline script in python, a check in node and
# a settings file in php. For each: the letters that end the options with an inline script or with
# no script file at all, the letters whose value is the rest of the word or else the next word, the
# letters whose value is the rest of the word alone, the long options that take the next word, and
# the long options that mean no script file is run.
INTERPRETER_OPTIONS = {
    "python": ("cm", "WX", "", ("--check-hash-based-pycs",), ()),
    "perl": ("eE", "I", "MmiFCDxV", (), ()),
    "ruby": ("e", "IrCE", "FixKTW", ("--encoding", "--external-encoding", "--internal-encoding"), ()),
    "node": ("epic", "r", "", ("--require", "--import", "--loader", "--experimental-loader", "--env-file", "--conditions"),
             ("--eval", "--print", "--check", "--interactive", "--test")),
    "php": ("rRBEaS", "dcz", "", ("--define", "--php-ini"), ("--run", "--interactive", "--server")),
}
BARE_LINK = r"(?<![A-Za-z0-9_.])(?:sym)?link\s+[\"\x27$@]"

def add_placed(tok, base, written=True):
    p, known = place(tok, base)
    if p and known:
        targets.append(marked(p, written))
        raw = unfolded(tok, base)
        if raw and raw != p:
            targets.append(marked(raw, written))

def interpreter_file(text):
    """(the interpreter, the script file it is given) for one command, or None: an inline script,
    a module, a script read from its input, or no interpreter at all."""
    try:
        words = _sw.shell_split(_sw.command_rest(text)[0])
    except Exception:
        return None
    if not words:
        return None
    head = words[0].rsplit("/", 1)[-1]
    if not INTERPRETER.match(head):
        return None
    kind = "python" if head.startswith("python") else "node" if head == "nodejs" else head
    ends, valued, glued, longs_valued, longs_end = INTERPRETER_OPTIONS.get(kind, ("", "", "", (), ()))
    k = 1
    if kind in ("deno", "bun"):
        # Their script follows the word run; any other first word is a command of the tool itself.
        if len(words) > 1 and not words[1].startswith("-") and "/" not in words[1] and "." not in words[1]:
            if words[1] != "run":
                return None
            k = 2
    while k < len(words):
        w = words[k]
        if _sw.REDIRECT_WORD.match(w):
            return None
        if w == "-" or w in ("--version", "--help") or w in longs_end:
            return None
        if w.startswith("--"):
            k += 2 if w in longs_valued else 1
            continue
        if w.startswith("-"):
            # A word of one letter options, read a letter at a time as the interpreter reads it: a
            # letter that ends them with an inline script or no script at all, one whose value is the
            # rest of the word or the next word, one whose value is the rest of the word alone.
            step = 1
            for j, c in enumerate(w[1:], 1):
                if c == "f" and kind == "php":
                    rest = w[j + 1:]
                    return (head, rest) if rest else ((head, words[k + 1]) if k + 1 < len(words) else None)
                if c in ends:
                    return None
                if c in valued:
                    step = 1 if w[j + 1:] else 2
                    break
                if c in glued:
                    break
            k += step
            continue
        return head, w
    return None

def file_found(tok, base):
    """(its full path, "") for a script file that is there to open now, or (its path as far as it
    can be told, why it cannot be read). Nothing is opened here."""
    p, known = place(tok, base)
    if not p or not known:
        return tok, "its name holds a value only the shell can work out"
    try:
        if not os.path.isfile(p):
            return p, "no file is there now"
        if os.path.getsize(p) > FILE_MAX:
            return p, "it is larger than %d MB" % (FILE_MAX // (1024 * 1024))
    except OSError as e:
        return p, e.strerror or "it could not be opened"
    return p, ""

def file_text(p):
    """(its text, "") for the script file at a full path file_found gave, as it is on disk now, or
    (None, why it could not be read)."""
    try:
        with open(p, "rb") as f:
            FILES_OPENED.append(p)
            return f.read(FILE_MAX).decode("utf-8", "replace"), ""
    except OSError as e:
        return None, e.strerror or "it could not be opened"

def script_links(text, base, bare):
    """The links a python, perl, ruby, node, php, deno or bun script makes, from its text: each quoted payload
    path it names, and each other quoted path by where it really is, when it calls anything that
    makes a link; and the words of an ln command it runs as a string."""
    script_guesses(text, base, bare)
    for m in re.finditer(LN_STRING, text):
        # LN_STRING stops at the first quote mark of either kind. Stopped at one unlike the mark
        # the string opened with, it is not read to its end, and its words are placed as written.
        whole = text[m.start(1) - 1] == text[m.end() - 1]
        place_link(m.group(1), base, True, whole and not CUT_BY_THE_SCRIPT.match(text, m.end()), whole)
    # A symbolic link reads its target from its own folder (claude-config#3855). Only where that
    # folder can be placed, as with every link read from a file: add_placed drops the rest. The
    # target is text the link holds, so it is judged by where it is and never as a file written.
    for w, folder in script_link_reads(text, base):
        add_placed(w, folder, False)

def script_guesses(text, base, bare):
    """The quoted paths of a script that calls anything that makes a link, each placed in base. A
    guess: the text does not say what the script joins such a word to, so base stands for it."""
    calls = LINK_CALLS + ((BARE_LINK,) if bare else ())
    if any(re.search(p, text) for p in calls):
        # A quoted path beside the call is one the script may write through only where some call
        # makes a hard link. A call that makes a symbolic link writes through no name that is
        # there already: it holds its first path as text, and its second is a new name or takes
        # the place of one, which changes no file.
        soft = SYMBOLIC_CALL.sub("S", text)
        written = any(re.search(p, soft) for p in calls)
        named, n = set(), 0
        for m in re.finditer(SCRIPT_PATH, text):
            add_placed(m.group(1), base)
            named.add(m.group(1))
        for m in re.finditer(MAYBE_PATH, text):
            if m.group(1) in named:
                continue
            n += 1
            if n > MAYBE_MAX:
                untold("a script file naming more than %d paths beside a call that makes a link" % MAYBE_MAX,
                       "payload-write-gate.sh could not tell where all of them really are: it asks for at most %d." % MAYBE_MAX, base)
                break
            add_maybe(m.group(1), base, written)

# A REDIRECTION IS NO WORD OF A LINK COMMAND (claude-config#3775). The shell takes every
# redirection out of a command before the program is given its words, so one left among them is
# placed as a file the command writes: 2>/dev/null is relative, and lands in the folder the
# command runs in. The shared reader takes them out (unredirected, which tells a quoted > from
# the operator), after a space is written before one glued to the word before it (spaced): read
# without it, the second of </dev/null>out.txt was part of the target of the first, and a read.
#
# What a redirection WRITES is a write: the file an output redirection names is placed. One that
# only reads, or copies or closes a descriptor, writes no file. A descriptor written as a name in
# braces is read as one written as a number. Where the words cannot say what is written (the
# target holds a value, the redirection runs a command, or its form is not read here) every word
# of a redirection of a link command is placed, the reading that sees more writes, never fewer.
#
# WHAT A REFUSAL FOR THE WORD ALSO COVERED. A script refused for a redirection word is refused
# whatever else it does, so a reading that no longer places the word has to read for itself each
# write that refusal covered, where a rule true of every script can:
#   a link command given ONE name makes the link in the folder it runs in (place_link);
#   a string the script cuts into words itself is run with no shell, so nothing in it is a
#   redirection and each word is a word of the link command (CUT_BY_THE_SCRIPT);
#   what an output redirection of ANY command of a shell script file writes is a write
#   (shell_redirections).
# What a program writes by its own arguments (touch, tee, cp, an inline script) is not read from a
# script file, and a link whose name is a value is not judged: no rule says where either lands, so
# both are named after the call, and the suite pins them as let through until Dan decides.
#
# WHAT THOSE THREE READINGS DO NOT REACH. Each is let through, and pinned in the suite the same way:
#   one name in a string with a second command written against the redirection (2>/dev/null;true b),
#   whose word is counted as a second name; one name beside a value (ln $FLAGS a), which is counted
#   as a name; a name that starts with a dash after --, which is dropped as an option;
#   an output redirection whose target holds a value (out.$$), one written >|, one of a line that
#   opens with a test or an arithmetic, and a relative one after a move the shell does not make.
CUT_BY_THE_SCRIPT = re.compile(r"\s*\.\s*split\b")
NAMED_DESCRIPTOR = re.compile(r"\{[A-Za-z_][A-Za-z0-9_]*\}(?=[<>])")

def redirection_told(r, values=None):
    """The files one redirection writes, as it is written: none for one that only reads, or copies
    or closes a descriptor. None where its words cannot say. values: what each name a script file
    sets stands for, where that needs no run to work out (script_values); a target holding only
    such names is told with each written out."""
    named_one = NAMED_DESCRIPTOR.match(r)
    m = _sw.REDIRECT_WORD.match(r[named_one.end():] if named_one else r)
    if not m or "(" in r or "`" in r:
        return None
    op = m.string[:m.start(1)].lstrip("0123456789")
    target = m.group(1).strip()
    if op in ("<", "<<", "<<-", "<<<", "<&"):
        return []
    if op == ">&" and re.match(r"(?:[0-9]+-?|-)\Z", target):
        return []
    if target and not SHELL_VALUE.search(target):
        try:
            named = _sw.shell_split(target)
        except Exception:
            named = []
        if len(named) == 1:
            return named
    elif target and values:
        try:
            out = _cr.expand(target, values)
        except Exception:
            out = None
        if out:
            return [out]
    return None

# A NAME A SHELL SCRIPT FILE SETS FROM ITS OWN PATH (claude-config#5331). An output redirection of
# a script file was placed only where its target held no value, so a script that takes its own
# folder first and writes under it (here="$(cd "$(dirname "$0")/.." && pwd)", then a redirection
# to "$here/payload/x") wrote into the checkout it stands in unseen. The file is on disk before
# it runs, so it is read: a name the script sets ONCE, as a command of its own, to a value that
# needs no run to work out, is written out in the targets of its output redirections, and the
# target is then judged where it lands. Such a value is made of plain text, of names already
# worked out, of the path of the script file ($0, BASH_SOURCE), of the folder it runs in ($PWD) and of
# these substitutions over them: dirname, pwd, cd there and pwd, realpath, and git rev-parse
# --show-toplevel, the top of the checkout it runs in.
#
# ANY OTHER VALUE IS LEFT AS IT WAS: a temporary folder (mktemp), an argument ($1), a name set
# twice or by read or a loop, anything a command prints. The suites of this repository write
# under such names by the hundred ("$FIX/dev/payload/x" in a folder mktemp made), so a target
# holding one is not judged here, as #3689 chose for a link, and is still named after the call.
SCRIPT_NAME = r"[A-Za-z_][A-Za-z0-9_]*"
SETS_A_NAME = re.compile(r"(?:^|[\s;&|({])(?:for|select)\s+(" + SCRIPT_NAME + r")\b|(?:^|[\s;&|({\"\x27])(" + SCRIPT_NAME + r")\+?=")
NAMES_ITS_WORDS = re.compile(r"(?:^|[\s;&|({])(?:read|getopts|mapfile|readarray|unset|printf\s+-v|local|declare|typeset|export|readonly)\s([^;&|]*)")

def script_value(raw, known, own, base, depth=0):
    """What one word of a script file stands for, with no run: its text, or None. known: the names
    worked out so far. own: the full path of the script, None where $0 is not the file (a file
    read by source). base: the folder the script runs in."""
    out, i, n = [], 0, len(raw)
    if depth > 8:
        return None
    while i < n:
        c = raw[i]
        if c == "\x27":
            j = raw.find("\x27", i + 1)
            if j < 0:
                return None
            out.append(raw[i + 1:j])
            i = j + 1
        elif c == "\"":
            i += 1
        elif c == "\\":
            if i + 1 >= n:
                return None
            out.append(raw[i + 1])
            i += 2
        elif c == "$" and raw[i + 1:i + 2] == "(" and raw[i + 2:i + 3] != "(":
            j, deep = i + 2, 1
            while j < n and deep:
                deep += {"(": 1, ")": -1}.get(raw[j], 0)
                j += 1
            if deep:
                return None
            v = script_ran(raw[i + 2:j - 1], known, own, base, depth + 1)
            if v is None:
                return None
            out.append(v)
            i = j
        elif c == "$":
            m = re.match(r"\$(?:\{(BASH_SOURCE(?:\[0\])?(?::-\$0)?|0|" + SCRIPT_NAME + r")(%/\*)?\}|(0|" + SCRIPT_NAME + r"))(?![\[:])", raw[i:])
            if not m:
                return None
            name = (m.group(1) or m.group(3)).split("[")[0].split(":")[0]
            v = known.get(name)
            if name == "BASH_SOURCE" or (name == "0" and own):
                v = own if name == "0" else known.get("\x00file")
            elif name == "PWD":
                v = None if base.startswith(UNKNOWN) else base
            elif name == "HOME":
                v = HOME or None
            if v is None:
                return None
            out.append(os.path.dirname(v) if m.group(2) else v)
            i += m.end()
        elif c in "`*?[{~<>|&;()":
            return None
        else:
            out.append(c)
            i += 1
    return "".join(out)

def script_ran(text, known, own, base, depth):
    """What a substitution of a script file prints, for the few whose answer needs no run."""
    # Each command of the substitution as its words, read by the reading every gate shares. One
    # that sets a name, sends its output anywhere but the null device, or is no plain command
    # has no answer here.
    try:
        ran = []
        for andor, _ in _cr.read_call(text).items:
            if any(op != "&&" for op in andor.ops):
                return None
            for p in andor.items:
                node = p.items[0]
                if len(p.items) != 1 or node.kind != "simple" or node.assigns:
                    return None
                for r in node.redirs:
                    if r.target is None or not (r.target.literal == "/dev/null" or (r.op == ">&" and r.target.raw.isdigit())):
                        return None
                ran.append([w.raw for w in node.words if w.raw not in ("--", "-P", "-L")])
    except Exception:
        return None
    def value(w):
        return script_value(w, known, own, base, depth)
    def there(w):
        v = value(w)
        if v is None or base.startswith(UNKNOWN) and not v.startswith("/"):
            return None
        return os.path.normpath(os.path.join(base, v))
    if len(ran) == 2 and len(ran[0]) == 2 and ran[0][0] == "cd" and ran[1] == ["pwd"]:
        return there(ran[0][1])
    if len(ran) != 1:
        return None
    words = ran[0]
    if len(words) == 2 and words[0] == "dirname":
        v = value(words[1])
        return None if v is None else (os.path.dirname(v.rstrip("/")) or ("/" if v.startswith("/") else "."))
    if len(words) == 2 and words[0] == "realpath":
        return there(words[1])
    if words == ["pwd"]:
        return None if base.startswith(UNKNOWN) else base
    if words == ["git", "rev-parse", "--show-toplevel"]:
        return None if base.startswith(UNKNOWN) else tree_top(base)
    return None

def script_values(commands, path, wrapper, base):
    """{name: what it stands for} for the names a shell script file sets once, as a command of its
    own, to a value script_value can work out. commands: the text of each command of the file."""
    full, known = place(path, base)
    own = full if known and full else None
    values = {"\x00file": own} if own else {}
    count, sets = {}, []
    for text in commands:
        for m in SETS_A_NAME.finditer(text):
            name = m.group(1) or m.group(2)
            count[name] = count.get(name, 0) + 1
        for m in NAMES_ITS_WORDS.finditer(text):
            for name in re.findall(SCRIPT_NAME, m.group(1)):
                count[name] = count.get(name, 0) + 1
        m = re.match(r"\s*(" + SCRIPT_NAME + r")=(\S.*)?\Z", text, re.S)
        if m:
            sets.append((m.group(1), (m.group(2) or "").strip()))
    zero = None if (wrapper or "").rsplit("/", 1)[-1] in ("source", ".") else own
    if zero:
        # Kept for a cd of the file, which is worked out as a value is (the script files reading).
        values["\x00zero"] = zero
    for name, raw in sets:
        if count.get(name) != 1 or name in ("PWD", "HOME", "BASH_SOURCE"):
            continue
        try:
            v = script_value(raw, values, zero, base)
        except Exception:
            v = None
        if v is not None and not re.search(r"[\s*?\[]", v):
            values[name] = v
    return values

# A WRITE TO A PATH THE SCRIPT FILE IS HANDED AS AN ARGUMENT (claude-config#5400). A script whose
# text sends its output to "$1" names no place: the place is a word of the command that runs it,
# so the file and the command are read together. Where a shell script file the shared reader
# takes writes to an argument, that argument as the command hands it is judged as a write, placed
# in the folder the command runs in: the one a number names ($2, or a name set from it), and
# EVERY argument where the write names them all ($@, a loop over them, the OPTARG of getopts) or
# the script moves them (shift, set --), since which one a number then names is not worked out.
#
# A script writes to an argument where a command of it sends its output to a target that starts
# with one, or hands a word that starts with one to a program this gate takes for a writer of
# that word (tee, cp, rm, sed -i, a git command that writes), by the words find_hands asks about
# for a command a find runs. An argument is $1 to $9, $@, $* and their forms in braces, outside
# the body of a function (whose $1 is its own), and any name a command of the file sets to a
# word that starts with one, wherever that name is then used. A script file that hands an
# argument on to a script file the reader takes is judged by what that file does with it.
#
# WHICH WORD A NUMBER NAMES is told by its place only in front of the first word that may be no
# word or several when the command runs: a value or the output of a command outside quotes, a
# pattern, a list in braces, every argument ("$@"). Such a word moves each word behind it, so a
# write to an argument at or behind it judges every word from it on.
#
# A READING THAT FAILS here is not one that found no write: the call is refused as untold is, in
# the words of what could not be read. A script file run from a script file is handed words the
# call does not hold, so those are asked for a payload path as the call is, with each name the
# script files set written out (asked_beside). A failure anywhere else in the reading of script
# files reaches the handler of that reading, which asks the commands of those files the same way.
#
# NOT READ, and let through, since the same word handed to the same thing in the call itself is
# let through: an argument handed to eval, to a shell string, to a program file (python3
# tool.py "$@") or run as a command ("$@"), which is how a wrapper script runs what it is given,
# so refusing those refuses every wrapper handed a payload path. Nor: an argument under a folder
# only the run can work out ("$root/$1"), a script that changes folder to its argument and
# writes there by a relative name, a program this gate takes for no writer, and an argument of
# a Python script file.
ARGUMENT = re.compile(r"\$(?:[1-9@*]|\{(?:[1-9][0-9]*|[@*])[}:#%/^,\[]|\{!#\})")
# A loop with no list goes over every argument, and getopts leaves one in OPTARG.
EVERY_ONE = r"\s*for\s+(" + SCRIPT_NAME + r")\s*\Z"
EVERY = "*"
MOVES_THEM = re.compile(r"(?:^|[\s;&|({])(?:shift(?:\s|\Z)|set\s+--)")
GETS_OPTIONS = r"(?:^|[\s;&|({])getopts\s"
# A file sourced with no words has the words of the script that sources it, so a script whose
# one command sources such a file names its arguments as well.
SOURCES = (".", "source")
# The words of a function as a file it sources with no words has them.
FUNCTION_WORDS = ["\"$%d\"" % k for k in range(1, 10)]
SOURCES_BARE = r"(?:^|[\s;&|({])(?:\.|source)\s+\S+(?:\s+[0-9]*[<>][<>&]?\s*\S+)*\s*\Z"
NAMES_ONE = re.compile(ARGUMENT.pattern + "|" + EVERY_ONE + "|" + GETS_OPTIONS + "|" + SOURCES_BARE)
# A redirection that only reads: a file, a here document or string, a copied descriptor.
TAKES_INPUT = re.compile(r"(?:\{" + SCRIPT_NAME + r"\}|[0-9]*)<(?!>)")

def unquoted_text(raw):
    """raw without what single quotes hold and without each letter behind a backslash: the text
    in which a $ still names a value. Inside double quotes a single quote is a letter, and inside
    a substitution it quotes again. A single quote nothing closes is a letter too, so that what
    stands behind it is still read."""
    out, stack, i, n, value_at = [], [], 0, len(raw), -2
    while i < n:
        c = raw[i]
        if c == "\\":
            i += 2
            continue
        if c == "\x27" and (not stack or stack[-1] == "("):
            if value_at == i - 1:
                # Behind a $ a backslash keeps the quote after it from closing the string.
                j = i + 1
                while j < n and raw[j] != "\x27":
                    j += 2 if raw[j] == "\\" else 1
            else:
                j = raw.find("\x27", i + 1)
            if 0 <= j < n:
                i = j + 1
                continue
            # A quote nothing closes hides nothing behind it: it is read on as a letter.
        if c == "$":
            value_at = i
        if c == "\"":
            if stack and stack[-1] == "\"":
                stack.pop()
            else:
                stack.append("\"")
        elif c == "(" and (raw[i - 1:i] == "$" or (stack and stack[-1] == "(")):
            stack.append("(")
        elif c == ")" and stack and stack[-1] == "(":
            stack.pop()
        out.append(c)
        i += 1
    return "".join(out)

def all_of(own):
    """Every argument of its script file a command may name by $@: all of them where it stands in
    no function, those a function is called with where it stands in one the script calls
    (called_as), none in a function nothing is known to call."""
    if own is True:
        return {EVERY}
    if not own:
        return set()
    return set().union(own["rest"], *own["by"].values()) | ({EVERY} if own["same"] else set())

def named_in(live, st, own):
    """Which arguments of its script file a text holds, with what single quotes hold already
    taken out: their numbers, or EVERY for $@ and the like and for a script that moves them.
    own is True for a text that stands in no function, False in a function nothing is known to
    call, and in a function the script calls what its words stand for (called_as)."""
    out = set()
    if own is True:
        for m in ARGUMENT.finditer(live):
            number = re.search(r"[0-9]+", m.group(0))
            out.add(int(number.group(0)) if number else EVERY)
    elif own:
        # In the body of a function the script calls: the words it is called with (called_as).
        for m in ARGUMENT.finditer(live):
            number = re.search(r"[0-9]+", m.group(0))
            if own["moved"] or not number:
                out |= all_of(own)
            else:
                n = int(number.group(0))
                out |= own["by"].get(n, set()) | (own["rest"] if n > own["loose"] else set()) | ({n} if own["same"] else set())
    if st["named"]:
        for m in st["named"].finditer(live):
            out |= st["names"][m.group(1)]
    return {EVERY} if out and st["moved"] else out

def arguments_named(text, st, own=True):
    """Which arguments of its script file text holds: one written as $1, $@ and the like, where
    own says the text stands in no function, or a name the file set from one."""
    return named_in(unquoted_text(text), st, own)

# WHERE A WORD LANDS is told by what it starts with. A word that starts with a folder written
# out, or with a value no argument is in, lands under that, and a target of a script file that
# starts with such a value is left by the reading of its redirections too. So an argument is the
# place a word names only at the head of the word: in the first value it holds, with nothing in
# front of that but a quote, ./ or the folder the script stands in.
HEAD_SKIPPED = re.compile(r"(?:[\s\"]|\./|(?:\$PWD|\$\{PWD\}|\$\(\s*pwd(?:\s+-[LP])?\s*\)|`pwd`)\"?/)*")
PLAIN_VALUE = re.compile(r"\$(?:[A-Za-z_][A-Za-z0-9_]*|[0-9@*#!])")
CLOSED_BY = {"{": "}", "(": ")"}
# The name of an option written against its value (--out=$1, of=$1), and the sign of an output
# redirection in front of its target.
OPTION_FRONT = re.compile(r"\s*\"?(?:-{1,2}[A-Za-z][A-Za-z0-9_-]*|of)=")
OUTPUT_FRONT = re.compile(r"\s*(?:\{" + SCRIPT_NAME + r"\}|[0-9]*)(?:&>>?|>&|<>|>>|>\||>)\s*")

def head_of(live):
    """The start of a word that says where it lands, the word with what single quotes hold
    already taken out: the first value it holds, where it starts with one. Nothing where it
    starts with anything else. All of it where the end of that value cannot be told, and for a
    process its output is sent to."""
    i = HEAD_SKIPPED.match(live).end()
    c, nx = live[i:i + 1], live[i + 1:i + 2]
    if c in ("<", ">") and nx == "(":
        return live[i:]
    if c == "`":
        j = live.find("`", i + 1)
        return live[i:] if j < 0 else live[i:j + 1]
    if c != "$":
        return ""
    if nx not in CLOSED_BY:
        plain = PLAIN_VALUE.match(live, i)
        return plain.group(0) if plain else ""
    depth = 0
    for j in range(i + 1, len(live)):
        if live[j] == nx:
            depth += 1
        elif live[j] == CLOSED_BY[nx]:
            depth -= 1
            if not depth:
                return live[i:j + 1]
    return live[i:]

def argument_placed(word, st, own=True):
    """Which arguments of its script file a word a command writes lands at: those at its head."""
    live = unquoted_text(word)
    front = OPTION_FRONT.match(live)
    return named_in(head_of(live[front.end():] if front else live), st, own)

def target_placed(r, st, own):
    """The same for the target of one output redirection, as the redirection is written."""
    front = OUTPUT_FRONT.match(r)
    return argument_placed(r[front.end():], st, own) if front else arguments_named(r, st, own)

# One word whatever the command runs with: letters, a string in single quotes, and a string in
# double quotes whose values are each a plain name, a name in braces or the output of a command,
# which leaves out every argument ("$@") and every item of a list in either spelling.
ONE_WORD = re.compile(r"(?:[^\s\"\x27\\$`*?\[\]{}<>|&;()!]|\\.|\x27[^\x27]*\x27"
                      r"|\"(?:[^\"\\`$\[]|\\.|\$(?=[A-Za-z0-9_*#?!$(-])|\$\{[A-Za-z0-9_]+\})*\")+\Z", re.S)

def words_handed(text, path):
    """(the words a command hands the script file it runs, as typed: each word after the file;
    how many of them, from the first, are the argument their place says). The count stops at the
    first word that may be no word or several when the command runs, and is none where the end
    of a word, or the file among the words, cannot be told."""
    rest = _sw.join_continuations(_sw.unredirected(_sw.spaced(text))[0])
    words, told = [], True
    while rest.strip():
        rest = rest.lstrip()
        after = _sw.past_word(rest)
        if after is None or len(after) >= len(rest):
            words.extend(rest.split())
            told = False
            break
        words.append(rest[:len(rest) - len(after)])
        rest = after
    named = path.strip("\"\x27")
    at = [k for k, w in enumerate(words) if w.strip("\"\x27") == named][:1]
    words = words[at[0] + 1:] if at else words[1:]
    counted = 0
    while told and at and counted < len(words) and ONE_WORD.match(words[counted]):
        counted += 1
    return words, counted

def set_from(text, m):
    """The text that says whether one name is set from an argument, in a command with what
    single quotes hold taken out: the head of the word after its =, so that a name set beside
    an argument, or to a place under a folder of the script, is not taken for one set from it.
    The whole command for the name of a loop, for a list in parentheses, and where the end of
    the word cannot be told."""
    rest = text[m.end():]
    if m.group(2) is None or rest[:1] == "(":
        return text
    if not rest[:1].strip():
        return ""
    after = _sw.past_word(rest)
    return text if after is None else head_of(rest[:len(rest) - len(after)])

# A NAME SET FROM AN ARGUMENT SOME OTHER WAY THAN NAME=word, AND A FUNCTION CALLED WITH ONE
# (claude-config#5400). A script that reads its argument into a name (read, mapfile, printf -v,
# an item of a list, ${NAME:=word}) and writes the name writes the argument, and so does one
# whose function writes its own first word and is called with the argument. Each was let through:
# the names were read from NAME=word alone, and the words of a function were taken for its own.
#
# What the words of a function stand for is worked out in rounds, one for each function a call
# is followed into. ROUNDS_MAX rounds settle most files. Past that nothing is dropped and no
# call is refused for it: each function not settled yet is taken for one whose every word may
# be any argument of the script, so a write it makes to one of its words judges them all, and
# what the file does outside its functions is judged as it is in any file.
ITEM_SET = re.compile(r"(?:^|[\s;&|({])(" + SCRIPT_NAME + r")\[[^\]\s]*\]\+?=")
DEFAULT_SET = re.compile(r"\$\{(" + SCRIPT_NAME + r"):?=")
PRINTF_SET = re.compile(r"(?:^|[\s;&|({])printf\s+-v\s+(" + SCRIPT_NAME + r")\s")
READ_SET = re.compile(r"(?:^|[\s;&|({])(?:read|mapfile|readarray)\s([^<>;&|]*)<<<\s*")
READ_NAME = re.compile(r"(?:^|\s)(" + SCRIPT_NAME + r")(?=\s|\Z)")
FUNCTION_NAMED = re.compile(r"\s*(?:function\s+)?([^\s(){}]+)")
ROUNDS_MAX = 8

def first_word_head(rest):
    """The head of the first word of rest (head_of), or all of rest where its end cannot be told."""
    tail = _sw.past_word(rest)
    return rest if tail is None else head_of(rest[:len(rest) - len(tail)])

def body_start(t):
    """A command with the head of a function and the brace that opens its body taken off the
    front, so that the first command of a body written on the line of its head is read as one."""
    bare = t.lstrip()
    head = FUNCTION_HEAD.match(bare)
    return bare[head.end():].lstrip().lstrip("{").lstrip() if head else t

def printf_sets(raw):
    """(a name, the text that says whether it is set from an argument) for each name a command
    sets with printf -v, read from the command as typed, since the format is most often in
    single quotes. The name holds a place an argument names only where the value starts with
    one: the head of the format where that starts with letters or a value, the head of the first
    word behind it where it starts with %s, and every word where neither can be told."""
    out = []
    for m in PRINTF_SET.finditer(raw):
        rest = raw[m.end():].lstrip()
        tail = _sw.past_word(rest)
        form = rest if tail is None else rest[:len(rest) - len(tail)]
        bare = form.strip("\"\x27")
        if tail is None or not bare or (bare.startswith("%") and not re.match(r"%[sbqdiouxXeEfgG]", bare)):
            value = unquoted_text(rest)
        elif re.match(r"%[sbq]", bare):
            value = first_word_head(unquoted_text(tail.lstrip()))
        elif bare.startswith("%"):
            # A number at the head of the value is no place an argument names.
            value = ""
        else:
            value = head_of(unquoted_text(form))
        out.append((m.group(1), value))
    return out

PLAIN_WORD = re.compile(r"[A-Za-z0-9_./@%+,:=-]+\Z")
DEFAULTED = re.compile(r"\$\{(" + SCRIPT_NAME + r"):?[-=][^{}]*\}")

def one_plain(w, st):
    """Whether a word a function is called with is a numbered argument outside quotes that the
    script file was handed as one plain word, in a file that never names IFS: the shell makes
    one word of it, so the words behind it are still the ones their place says."""
    m = re.match(r"\$(?:([1-9])|\{([1-9][0-9]*)\})\Z", w)
    if not m or st["moved"] or st["splits"]:
        return False
    n = int(m.group(1) or m.group(2))
    return n <= st["counted"] and bool(PLAIN_WORD.match(st["args"][n - 1]))

def set_otherwise(t, raw):
    """(a name, the text that says whether it is set from an argument) for each name a command
    sets some other way than NAME=word, t with what single quotes hold taken out and raw as
    typed: an item of a list, a name given a value where it has none, the name printf -v sets
    (printf_sets), and each name read, mapfile or readarray fills from a here string. The head of
    the word for each, as set_from takes it. A name filled from a file (read f < "$1") holds
    what the file says, which is no argument."""
    out = printf_sets(raw)
    for m in ITEM_SET.finditer(t):
        out.append((m.group(1), first_word_head(t[m.end():])))
    for m in DEFAULT_SET.finditer(t):
        end, depth = len(t), 1
        for j in range(m.end(), len(t)):
            depth += (t[j] == "{") - (t[j] == "}")
            if not depth:
                end = j
                break
        out.append((m.group(1), head_of(t[m.end():end])))
    for m in READ_SET.finditer(t):
        value = first_word_head(t[m.end():])
        out.extend((name, value) for name in READ_NAME.findall(m.group(1)))
    return out

def called_from(commands, within):
    """{the name of a function of the file: [(which command calls it, the words it is called
    with, how many of them are the word their place says)]}, for each command whose first word
    is the name of a function the file holds the body of, outside that body. within: the name
    of the function each command stands in, or None."""
    known = set(inside for inside in within if inside)
    out = {}
    for i, text in enumerate(commands if known else ()):
        bare = text.lstrip()
        head = FUNCTION_HEAD.match(bare)
        if head:
            bare = bare[head.end():].lstrip().lstrip("{")
        bare = _sw.command_rest(_sw.spaced(bare))[0]
        first = bare.split(None, 1)[0] if bare.strip() else ""
        if first in known and within[i] != first:
            out.setdefault(first, []).append((i,) + tuple(words_handed(bare, first)))
    return out

def called_as(sites, st, own, moved):
    """What the words of a function stand for, from the commands that call it (called_from):
    {"by": the arguments of the script file its word of each number lands at, "rest": those any
    word of it past the first "loose" may be, behind a word that may be none or several, "same":
    whether it is called with "$@" where that is every argument of the script, so that each
    number is the same argument, "moved": whether its body moves its words}. False where no
    call of it stands where the arguments of the script are told."""
    by, rest, same, known, loose = {}, set(), False, False, None
    for i, words, counted in sites:
        if own[i] is False:
            continue
        known = True
        while own[i] is True and counted < len(words) and (
                one_plain(words[counted], st) or (counted and ONE_WORD.match(words[counted]))):
            counted += 1
        if len(words) == 1 and words[0] == "\"$@\"" and (own[i] is True or own[i]["same"]):
            same = True
            continue
        for k, w in enumerate(words):
            placed = argument_placed(w, st, own[i])
            if k < counted:
                by.setdefault(k + 1, set()).update(placed)
            else:
                rest |= placed
                loose = counted if loose is None else min(loose, counted)
    return {"by": by, "rest": rest, "loose": loose or 0, "same": same, "moved": moved} if known else False

def script_arguments(commands, args, counted, base, values, lost, up):
    """What judging a write to an argument needs of one shell script file. commands: the text of
    each command of the file. args: the words it is handed, read in base, with values what the
    names of the file that runs it stand for, and counted how many of them are the argument
    their place says (words_handed). lost: the text of the file that runs it where what its names
    stand for could not be worked out, or None. up: (the same for the script file the command that
    runs it stands in, whether that command stands in no function), or None for a command of
    the call. Works out which commands stand in the body of a function, and the names the file
    sets from an argument. None for a file handed nothing, or with no word that names an
    argument: a suite run plainly is most of what this gate reads, and costs nothing here."""
    if not args or not any(NAMES_ONE.search(t) for t in commands):
        return None
    depth, bodies, waits, own = 0, [], False, []
    # The name of the function each command stands in the body of, or None, and the names of
    # the functions whose bodies are open.
    within, heads, opened = [], [], None
    for text in commands:
        spread = _sw.spaced(text)
        rest = _sw.command_rest(spread)[0]
        front = spread[:len(spread) - len(rest)] if rest and spread.endswith(rest) else ("" if rest else spread)
        if _sw.FUNC_BODY_OPENS.match(text):
            waits = True
            opened = FUNCTION_NAMED.match(text)
        # A brace that opens a group or a body: a word of its own, or written against the ().
        for _ in re.findall(r"(?:^|[\s)])\{(?=\s|\Z)", front):
            depth += 1
            if waits:
                bodies.append(depth)
                heads.append(opened.group(1) if opened else "")
                waits = False
        # The command that opens a body and the one that closes it are both inside it.
        inside_one = bool(bodies)
        within.append(heads[-1] if inside_one and heads and heads[-1] else None)
        if rest.lstrip().startswith("}"):
            if bodies and bodies[-1] == depth:
                bodies.pop()
                del heads[-1:]
            depth = max(depth - 1, 0)
        own.append(not inside_one)
    texts = [unquoted_text(t) for t in commands]
    names = {}
    st = {"args": args, "counted": counted, "base": base, "values": values, "lost": lost, "up": up, "own": own,
          "at": 0, "judged": set(), "named": None, "names": names,
          "moved": any(alone and MOVES_THEM.search(t) for t, alone in zip(texts, own)),
          "splits": any("IFS" in t for t in texts)}
    sets = [(m.group(1) or m.group(2), set_from(t, m), i)
            for i, t in enumerate(texts) for m in SETS_A_NAME.finditer(t)]
    sets += [(name, value, i) for i, t in enumerate(texts) for name, value in set_otherwise(t, commands[i])]
    calls = called_from(commands, within)
    moves = set(inside for inside, t in zip(within, texts) if inside and MOVES_THEM.search(t))
    # The names are worked out, then what the words of each function the script calls stand for
    # (called_as), which a name may change in turn: over and over, until neither changes. A
    # function ROUNDS_MAX rounds have not settled is settled by hand (below), so this ends.
    rounds, limits, ended = 0, 0, set()
    while True:
        for t, alone in zip(texts, own):
            every_one = re.match(EVERY_ONE, body_start(t))
            if alone and every_one:
                names.setdefault(every_one.group(1), set()).update(all_of(alone))
            if alone and re.search(GETS_OPTIONS, t):
                names.setdefault("OPTARG", set()).update(all_of(alone))
        st["named"] = re.compile(r"\$\{?[#!]?(" + "|".join(sorted(names)) + r")(?![A-Za-z0-9_])") if names else None
        grew = False
        for name, value, i in sets:
            hit = named_in(value, st, own[i])
            if hit and not hit <= names.get(name, set()):
                names.setdefault(name, set()).update(hit)
                grew = True
        if grew:
            continue
        again = set()
        for called, sites in calls.items():
            if called in ended:
                continue
            stand = called_as(sites, st, own, called in moves)
            for i, inside in enumerate(within):
                if inside == called and own[i] != stand:
                    own[i] = stand
                    again.add(called)
        if not again:
            return st
        rounds += 1
        if rounds > ROUNDS_MAX:
            # Nothing read so far is dropped at the limit, and nothing is refused for it: each
            # function not settled yet is taken for one whose every word may be any argument of
            # the script, which no later round changes. After as many limits as rounds, every
            # function the script calls is taken so, and the rounds end.
            limits += 1
            late = again if limits <= ROUNDS_MAX else set(calls) - ended
            for i, inside in enumerate(within):
                if inside in late:
                    own[i] = {"by": {}, "rest": {EVERY}, "loose": 0, "same": False, "moved": inside in moves}
            ended |= late
            rounds = 0

def hands_argument(text, st, own, sure=None):
    """Which arguments of its script file a command of the file hands to a program that writes
    the word it is given: the words find_hands asks about for a command a find runs. Its answer
    for a command it cannot read (a shell, eval, a program file) is not taken: the same word
    handed to the same thing in the call is let through, and so it is from a script file.
    sure is given for a command of a file on disk, and says whether text is what its program
    will be given (read_as_written): only then are the switch words of perl and ruby read as
    those programs read them (no_in_place_switch)."""
    bare = _sw.unredirected(_sw.command_rest(_sw.spaced(text))[0])[0]
    written = set()
    if not arguments_named(bare, st, own):
        return written
    def given(w):
        # Never yes, so that every word the command writes is asked about.
        written.update(argument_placed(w, st, own))
        return False
    calm = sure is not None and no_in_place_switch(text) and sure()
    find_hands(bare, True, given, calm)
    return written

def arguments_judged(st, which):
    """Judge as a write each argument the script file was handed that which names, once, and
    where the argument is one the script file above was handed in turn, that one too. A number
    past the words that are counted may name any word from the first that is not."""
    if st is None or not which:
        return
    loose = st["counted"] if any(n != EVERY and n > st["counted"] for n in which) else len(st["args"])
    for k, w in enumerate(st["args"]):
        if k in st["judged"] or not (EVERY in which or k + 1 in which or k >= loose):
            continue
        st["judged"].add(k)
        add_placed(w, st["base"])
        if st["values"]:
            # A name with a value takes none of the word its braces keep for when it has none.
            w = DEFAULTED.sub(lambda m: "${" + m.group(1) + "}" if st["values"].get(m.group(1)) else m.group(0), w)
        if st["lost"] is not None and SHELL_VALUE.search(w):
            # A name whose value was not worked out is not a word that names no place.
            arguments_unread(st["base"], st)
        elif st["values"] and SHELL_VALUE.search(w):
            out = _cr.expand(w, st["values"])
            if out:
                add_placed(out, st["base"])
        if st["up"] is not None:
            arguments_judged(st["up"][0], argument_placed(w, st["up"][0], st["up"][1]))

SETS_PLAINLY = re.compile(r"(?:^|[\s;&|(])([A-Za-z_][A-Za-z0-9_]*)=([^\s;&|)]*)")
NAMED_PLAINLY = re.compile(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?")

def asked_beside(texts):
    """What untold asks for a payload path beside the call, of texts the call does not hold:
    the texts, and the same with each name a text of them sets by NAME=word written out and the
    quotes taken away, so that a path two names make between them is one word here. Read with
    no reader, since it is asked where a reading failed, and only ever to refuse."""
    whole = " ".join(texts)
    stand_for = dict(SETS_PLAINLY.findall(whole))
    out = whole
    # A name set from a name is written out in turn, a few times at most.
    for _ in range(3):
        out = NAMED_PLAINLY.sub(lambda m: stand_for.get(m.group(1), m.group(0)), out)
    return whole + " " + re.sub(r"[\"\x27\\]", "", out)

def names_said(values):
    """What the names of a script file stand for, each as the NAME=word asked_beside reads."""
    return ["%s=%s" % (k, v) for k, v in (values or {}).items() if isinstance(v, str)]

def handed_above(st, text=""):
    """The words a script file and each script file above it were handed, and what the names of
    the files that handed them stand for, or the text of such a file where that could not be
    worked out, behind text: what untold asks beside the call."""
    said = [text]
    while st is not None:
        said.extend(st["args"])
        said.extend(names_said(st["values"]))
        said.append(st["lost"] or "")
        st = st["up"][0] if st["up"] is not None else None
    return asked_beside(said)

def arguments_unread(base, st, text=""):
    """Refuse, as untold does, a call with a script file whose use of its arguments could not be
    read. st: what the file, or the file the command stands in, is handed. text: the command
    that runs the file and what the names beside it stand for, where no more of it was read."""
    untold("a command that runs a script file whose use of its arguments this gate could not read",
           "payload-write-gate.sh could not read what a script file does with the words it is handed: "
           "the reading of them failed.", base, also=handed_above(st, text))

def judged(st, placed):
    """arguments_judged for the arguments placed() answers. Either failing is refused."""
    try:
        arguments_judged(st, placed())
    except Exception:
        arguments_unread(st["base"], st)

def redirection_writes(r, crude):
    """The words to place for one redirection of a link command, as it is written."""
    told = redirection_told(r)
    if told is not None:
        return told
    if not crude:
        try:
            return _sw.shell_split(r)
        except Exception:
            pass
    return r.split()

def place_link(text, base, crude, shell=True, whole=True):
    """Place what one link command writes: each word it is given that is no option, the link it
    makes in the folder it runs in when it is given one name, and what its redirections write.
    text starts at the command name. crude cuts its words at blanks alone, as the text of a string
    or of a large script was always cut, and reads its link from the folder the link is in as ln
    whatever the program. With no shell to read it nothing is a redirection. A text that is not
    the whole command cannot say how many names the command is given. A name that is the text a
    symbolic link holds is placed as text: judged by where it is, never as a file written (TEXT).
    The path the link is made at is placed as a file written: the rest of a script file is not
    read for what else it writes, so nothing here is let off on the strength of it."""
    bare, taken = text, []
    if shell:
        try:
            bare, taken = _sw.unredirected(_sw.spaced(text))
        except Exception:
            bare, taken = text, []
    words = None
    if not crude:
        try:
            words = _sw.shell_split(bare)
        except Exception:
            words = None
    if words is None:
        words = bare.split()
    named = [w for w in words[1:] if not w.startswith("-")]
    texts = held_as_text(words, named) if whole else 0
    for k, w in enumerate(named):
        add_placed(w, base, k >= texts)
    # A folder written against --target-directory= is where the links are made: a write there,
    # which the leading dash of the option kept out of the names, and no link is made here.
    into = joined_folders(words[1:])
    if whole and len(named) == 1 and not into:
        add_placed(link_alone(named[0]), base)
    # A symbolic link reads its target from its own folder (claude-config#3855, link_reads): the
    # text it holds, read there as well, with the redirections already taken out of the words.
    for w, folder in link_reads("ln" if crude else words[0].rsplit("/", 1)[-1] if words else "", words[1:], base):
        add_placed(w, folder, False)
    for f in into:
        add_placed(f, base)
    for r in taken:
        for w in redirection_writes(r, crude):
            add_placed(w, base)

def shell_links(text, base):
    """The words of one command of a shell script file when it is a link command, each placed."""
    try:
        rest = _sw.command_rest(text)[0]
        words = _sw.shell_split(rest)
    except Exception:
        rest, words = text, text.split()
    if words and words[0].rsplit("/", 1)[-1] in ("ln", "link"):
        place_link(rest, base, False)

# The shared reader cuts a [[ ]] test at an && or || inside it, so the pieces after the first
# reach this gate as commands of their own, and a > in one compares two strings. From the piece
# that opens a test to the one that closes it nothing is read as a redirection. It holds one more
# than the depth of the script file whose test is open, and 0 where none is: a test one file
# never closes is no test of the file run after it, nor of the file that ran it.
inside_test = [0]

# Two forms of bash and zsh in which a > is no redirection, read so only for a command of a script
# file one of those two is named to run (bash_reads): a shell with neither form runs the same
# line as a command with a redirection, which writes. Each is read only where the reading above
# would go on to place a redirection, and only where nothing else in the line can write.
#   The old arithmetic, $[ 1 > 0 ]. A line is taken to hold no redirection only when every < and
#   > in it stands inside one, and the line holds no quote, backslash, parenthesis or brace, so
#   that nothing in it makes the $[ text or runs a command. A $[ after a $ opens none.
#   A test whose first piece holds ]] only inside quotes is still open there. The command right
#   after it is the rest of that test when it ends at the one ]] it holds, so that no redirection
#   follows the closing brackets inside it. Quotes are read flat, which is how the shell reads
#   them only where nothing nests: a piece holding a substitution, a ${ } or a parenthesis, or a
#   quote left open, is read as it was.
OLD_ARITHMETIC = re.compile(r"(?<![$\\])\$\[[^\[\]]*\]")
NOT_PLAIN = re.compile(r"[\\\x27\"`(){}]")
QUOTED_PIECE = re.compile(r"\\[\s\S]|\x27[^\x27]*\x27|\"(?:[^\"\\]|\\[\s\S])*\"")
ENDS_THE_TEST = re.compile(r"(?:^|\s)\]\]\s*\Z")
open_past_quotes = [0]

def outside_quotes(piece):
    """piece with each quoted or escaped run written as one letter, or None where its quotes
    cannot be read flat."""
    if re.search(r"[`(]|\$[{\x27]", piece):
        return None
    bare = QUOTED_PIECE.sub("Q", piece)
    return None if re.search(r"[\\\x27\"]", bare) else bare

def closes_later(at, depth):
    """Whether a command after every[at], among those of the same script file, holds a ]]."""
    for _, later, _, _, d in every[at + 1:]:
        if d < depth:
            return False
        if d == depth and "]]" in later:
            return True
    return False

def shell_redirections(text, base, bash_reads=False, depth=0, at=None, values=None, handed=None):
    """What the output redirections of one command of a shell script file write, each placed where
    its words say it. One whose words cannot say is left, as the name of a link that is a value is.
    depth is how many wrappers the command is inside: a test one file leaves open is no test of
    the file that ran it. at is where the command stands in every. values is what the names its
    script file sets stand for (script_values), written out in a target that holds only those.
    handed is (what its script file is handed, whether the command stands in no function), for
    a target that holds an argument of the file (script_arguments)."""
    still_open, open_past_quotes[0] = open_past_quotes[0] == depth + 1, 0
    if inside_test[0] != depth + 1:
        inside_test[0] = 0
    try:
        whole = _sw.spaced(text)
        rest = _sw.command_rest(whole)[0]
        opens = rest.lstrip().startswith("[[")
        if opens or inside_test[0]:
            opened_here = not inside_test[0]
            inside_test[0] = 0 if "]]" in whole else depth + 1
            if bash_reads and opened_here and not inside_test[0] and re.match(r"\[\[\s", rest.lstrip()):
                bare = outside_quotes(whole)
                open_past_quotes[0] = depth + 1 if bare is not None and "]]" not in bare else 0
            # A test is open only while a ]] can still follow in its script file. One nothing
            # closes hides no redirection, of this command or of those after it.
            if not opened_here or not inside_test[0] or at is None or closes_later(at, depth):
                return
            inside_test[0] = 0
        if bash_reads and still_open:
            bare = outside_quotes(whole)
            if bare is not None and bare.count("]]") == 1 and ENDS_THE_TEST.search(bare):
                return
        if (bash_reads and "$[" in text and not NOT_PLAIN.search(text)
                and not re.search(r"[<>]", OLD_ARITHMETIC.sub("", text))):
            return
        # A redirection written before the command name is no part of the rest.
        before = whole[:len(whole) - len(rest)] if rest and whole.endswith(rest) else ("" if rest else whole)
        taken = _sw.unredirected(before)[1] + _sw.unredirected(rest)[1]
    except Exception:
        # A reading that failed is not one that found no redirection.
        untold("a command of a script file whose redirections this gate could not read",
               "payload-write-gate.sh could not read which files a command of a script file sends its output to: "
               "the reading of its redirections failed.", base, also=handed_above(handed[0]) if handed else "")
        return
    for r in taken:
        told = redirection_told(r, values)
        for w in told or ():
            add_placed(w, base)
        # A target only the run can work out, which holds an argument of the script file. A
        # redirection that only reads writes none of its words, whatever they hold.
        if told is None and handed and not TAKES_INPUT.match(r.lstrip()):
            judged(handed[0], lambda: target_placed(r, handed[0], handed[1]))

def heredoc_written():
    """The files this command writes from a heredoc of its own, whose text is in the command."""
    out = set()
    try:
        parts = []
        _sw.commands(cmd, heredocs=[], parts=parts, spans=[])
        for p in parts:
            if p["openers"]:
                for f in copy_targets(cmd[p["start"]:p["end"]]):
                    q, known = place(f, cwd)
                    if q and known:
                        out.add(q)
    except Exception:
        pass
    return out

# A PYTHON SCRIPT FILE THAT WRITES UNDER ITS OWN FOLDER (claude-config#5331). Only a link was read
# from a Python script file, so one that takes the top of its checkout from __file__ and writes
# below it wrote into that checkout unseen. The file is on disk before it runs, so Python is
# asked what it says (ast), and ONLY a call that writes is read: open( in a mode that writes, a
# path object written, made or removed, and the calls of os and shutil that write, remove, move
# or copy to a place. The place is judged only where the file itself says all of it with no run:
# plain words, __file__, the folder it runs in, a name set once to those, joined by join(, by /
# on a path object, by + or in an f string, through dirname, parent and the calls that only tidy
# a path (abspath, resolve).
#
# ANY OTHER PLACE IS LEFT AS IT WAS: one under a temporary folder, an argument, the environment
# or anything a call returns, and every word the file only reads or prints. A tool that reads
# payload files and writes its answer somewhere else names payload paths all through its text,
# and a quoted payload path is no write here as it is in an inline script, whose text the
# person sending the command wrote for that one call. What is not read is named after the call.
PY_TIDIES = ("abspath", "realpath", "normpath", "expanduser", "fspath", "fsdecode", "str", "Path", "PurePath", "PosixPath")
PY_TIDIES_ITSELF = ("resolve", "absolute", "as_posix", "expanduser")
PY_WRITES_ITSELF = ("write_text", "write_bytes", "touch", "mkdir", "unlink", "rmdir")
PY_WRITES_FIRST = {"os": ("remove", "unlink", "rmdir", "mkdir", "makedirs", "truncate"), "shutil": ("rmtree",)}
PY_WRITES_SECOND = {"os": ("rename", "replace", "link", "symlink"),
                    "shutil": ("copy", "copy2", "copyfile", "copytree", "move")}
PY_OPENERS = ("io", "os", "codecs", "gzip", "bz2", "lzma", "tokenize", "builtins")

def python_file_writes(body, path, base):
    """The places a Python script file at the full path PATH writes, run in BASE, where its own
    text says the whole place with no run. None of them where Python cannot parse it."""
    try:
        nodes = list(ast.walk(ast.parse(body)))
    except Exception:
        return []
    stores, assigns = {}, {}
    for n in nodes:
        if isinstance(n, ast.Name) and not isinstance(n.ctx, ast.Load):
            stores[n.id] = stores.get(n.id, 0) + 1
        if isinstance(n, ast.Assign) and len(n.targets) == 1 and isinstance(n.targets[0], ast.Name):
            assigns.setdefault(n.targets[0].id, []).append(n.value)
        # A name that is also an argument, a function, a class or an import stands for no one value.
        for field in ("name", "arg", "asname"):
            if isinstance(getattr(n, field, None), str):
                stores[getattr(n, field)] = stores.get(getattr(n, field), 0) + 2
    moves = "chdir" in body
    def joined(parts):
        out = ""
        for p in parts:
            if p is None:
                return None
            out = p if not out or p.startswith("/") else out.rstrip("/") + "/" + p
        return out or None
    def above(v):
        return None if v is None else (os.path.dirname(v.rstrip("/")) or ("/" if v.startswith("/") else "."))
    def val(n, depth=0):
        if depth > 24:
            return None
        if isinstance(n, ast.Constant):
            return n.value if isinstance(n.value, str) else None
        if isinstance(n, ast.Name):
            if n.id == "__file__":
                return path if stores.get("__file__", 0) == 0 else None
            values = assigns.get(n.id, [])
            return val(values[0], depth + 1) if len(values) == 1 and stores.get(n.id, 0) == 1 else None
        if isinstance(n, ast.JoinedStr):
            parts = [val(v.value if isinstance(v, ast.FormattedValue) else v, depth + 1) for v in n.values]
            return None if None in parts else "".join(parts)
        if isinstance(n, ast.BinOp) and isinstance(n.op, (ast.Add, ast.Div)):
            left, right = val(n.left, depth + 1), val(n.right, depth + 1)
            if left is None or right is None:
                return None
            return left + right if isinstance(n.op, ast.Add) else joined([left, right])
        if isinstance(n, ast.Attribute) and n.attr == "parent":
            return above(val(n.value, depth + 1))
        if isinstance(n, ast.Subscript) and isinstance(n.value, ast.Attribute) and n.value.attr == "parents":
            v, k = val(n.value.value, depth + 1), getattr(n.slice, "value", None)
            if not isinstance(k, int) or isinstance(k, bool) or not 0 <= k <= 24:
                return None
            for _ in range(k + 1):
                v = above(v)
            return v
        if isinstance(n, ast.Call) and not n.keywords and not any(isinstance(a, ast.Starred) for a in n.args):
            f = n.func
            name = f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else ""
            given = [val(a, depth + 1) for a in n.args]
            if name == "join" and isinstance(f, ast.Attribute) and not isinstance(f.value, ast.Constant):
                return joined(given)
            if name == "joinpath" and isinstance(f, ast.Attribute):
                return joined([val(f.value, depth + 1)] + given)
            if name == "dirname" and len(given) == 1:
                return above(given[0])
            if name in ("getcwd", "cwd") and not given:
                return None if moves or base.startswith(UNKNOWN) else base
            if name in PY_TIDIES_ITSELF and isinstance(f, ast.Attribute) and not given:
                return val(f.value, depth + 1)
            if name in PY_TIDIES and given:
                return joined(given)
        return None
    out = []
    def note(n):
        v = val(n)
        if v is None or re.search(r"[\x00-\x1f]", v) or (not v.startswith("/") and (moves or base.startswith(UNKNOWN))):
            return
        if v not in out:
            out.append(v)
    for n in nodes:
        if not isinstance(n, ast.Call):
            continue
        f, args = n.func, n.args
        name = f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else ""
        root = f.value.id if isinstance(f, ast.Attribute) and isinstance(f.value, ast.Name) else ""
        if name == "open" and root != "os":
            # A path object takes the mode first, the function and a module second.
            method = isinstance(f, ast.Attribute) and root not in PY_OPENERS
            mode = next((k.value for k in n.keywords if k.arg == "mode"), None)
            if mode is None and len(args) > (0 if method else 1):
                mode = args[0 if method else 1]
            writes = isinstance(mode, ast.Constant) and isinstance(mode.value, str) and re.search(r"[wax+]", mode.value)
            if writes and (method or args):
                note(f.value if method else args[0])
        elif isinstance(f, ast.Attribute) and name in PY_WRITES_ITSELF and root not in ("os", "shutil"):
            note(f.value)
        elif name in PY_WRITES_FIRST.get(root, ()) and args:
            note(args[0])
        elif name in PY_WRITES_SECOND.get(root, ()) and len(args) > 1:
            note(args[1])
            if name in ("rename", "replace", "move"):
                note(args[0])
    return out

# Its last branch is a slash anywhere: written as the run of characters around a slash, which may be
# empty on both sides, it matched the same texts, and a search of it took time growing with the
# square of the length of a long word (claude-config#5301).
RUNS_A_FILE = re.compile(r"(?:^|[\s;&|(){}\"\x27`])(?:(?:ba|z|da|k)?sh|source|\.|python[0-9.]*|perl|ruby|node|nodejs|php|deno|bun)(?:\s|$)|/")
# The writes the words of a call do not show (claude-config#5331) are asked of lib/call-reading.py here,
# once, and only for a call that may hold one: a name set, or a diff typed beside a patch or a
# git apply. The reading of script files below uses the names it worked out, and the reading
# after that judges the writes it gives.
MAY_SET_A_NAME = re.compile(r"(?:^|[\s;&|(){}])[A-Za-z_][A-Za-z0-9_]*\+?=")
MORE, MORE_FAILED = None, False
if MAY_SET_A_NAME.search(cmd) or ("<<" in cmd and ("patch" in cmd or "apply" in cmd)):
    try:
        MORE = _cr.added_writes(cmd, find_hands)
    except LibraryUnfit:
        MORE = None
    except Exception:
        MORE_FAILED = True
# A cd or a pushd to a name the call sets once is written out for the reading of script files, which works
# out the folder a script file is run in from the words of the cd. The call is read as typed
# first and with the cd written out after, so what the first reading names (a script file it
# cannot place, refused beside a payload path) is still named: the second only adds.
SCRIPT_CMD = cmd
# What each name the call sets once stands for, for a word a command of the call hands a script
# file that writes it (claude-config#5400): T=<payload file>; bash w.sh "$T".
CALL_VALUES = dict((k, v) for k, v in ((MORE or {}).get("values") or {}).items() if isinstance(v, str)) or None
if MORE and MORE.get("values") and "$" in cmd:
    def cd_written_out(m):
        v = MORE["values"].get(m.group(3) or m.group(4))
        if v is None or not re.match(r"[A-Za-z0-9_./@%+,:-]+\Z", v):
            return m.group(0)
        return m.group(1) + m.group(2) + v
    SCRIPT_CMD = re.sub(r"((?:^|[\s;&|(])(?:cd|pushd)\s+(?:--\s+)?)(\"?)\$(?:\{(" + SCRIPT_NAME + r")\}|(" + SCRIPT_NAME + r"))(?![A-Za-z0-9_\[:])",
                        cd_written_out, cmd)
def checks_only(text):
    """Whether a command that names a shell and a script file only checks the file (bash -n):
    none of its commands run."""
    try:
        head, args = past_launchers(text.split())
    except Exception:
        return False
    if head.rsplit("/", 1)[-1] not in ("bash", "sh", "zsh", "dash", "ksh"):
        return False
    for k, w in enumerate(args):
        if k > 0 and args[k - 1] in ("-o", "+o", "-O", "+O"):
            # The name of an option set by word, which is no file and no flag.
            if args[k - 1] == "-o" and w == "noexec":
                return True
            continue
        if not w.startswith(("-", "+")):
            return False
        if re.match(r"-[A-Za-z]*n[A-Za-z]*\Z", w):
            return True
    return False

# A FOLDER CHANGE IN FRONT DOES NOT MOVE WHAT THE TEXT OF A SCRIPT FILE NAMES (claude-config#5388).
#
# A quoted path beside a call that makes a link is a guess (script_guesses): the text does not say
# what the script joins the word to, and the folder the file is run in stands for it. A cd in
# front of the command moves that folder and nothing else: the file and its text are the same,
# and what the script joins the word to is no better known. So where the call moves before it
# runs a script file, and the name it runs is the same file from the folder the call starts in,
# the guesses of that file are placed in the starting folder too. The same goes down: for a
# string the file hands a shell, and for a script file it runs in turn by a name that is the
# same file from the folder that command would stand in (start_folder). This only adds: every
# place read before is still read, and a call that moves nowhere is read as it was. The texts are
# kept here and placed after every other reading (FROM_START, below), so a call refused before
# is refused for the destination it was refused for.
#
# WHAT STAYS JUDGED WHERE THE SHELL RUNS IT, each pinned in the suite as let through: a write
# typed in the call after the cd, and a write whose whole place the text of the script says,
# which land in the folder moved to; a script file that moved itself to a folder written out in
# full, which is in that folder either way; and a script file named by a relative path, where
# the cd decides which file is run, so the call without the cd runs another file or none. That
# last one is the same file and text as a run by its full path from the starting folder, and
# nothing here tells the two calls are one: a gate that reads one call cannot.
#
# A FOLDER ONLY THE SHELL CAN WORK OUT MAY BE THE FOLDER THE CALL STARTED IN. No write of a script
# file can be placed in it, and a relative name in it finds no file to read. So a command that
# runs a script file there, by a name that is a file from the starting folder, is read again as
# a call of its own from the starting folder (start_call, below): the whole reading of script
# files, as the call with no cd in front of it gets.
def same_from(path, b, start):
    """Whether the script file named path, run in b, is the same file by that name from start."""
    there, why_there = file_found(path, b)
    here, why_here = file_found(path, start)
    return not why_there and not why_here and there == here

def start_folder(began, at, own_cds):
    """The folder a command of a script file would stand in had the call not moved first, or
    None where that is the folder it stands in or cannot be told. began is (the folder the
    commands of the file begin in, the folder they would have begun in), at the folder this
    command is in, and own_cds the folders the file moved itself to by a path written out in
    full: in one of those, or beneath it, the command stands in the same place either way."""
    if not began:
        return None
    moved_to, start = began
    if any(at == x or at.startswith(x.rstrip("/") + "/") for x in own_cds):
        return None
    if at == moved_to:
        return start
    if at.startswith(moved_to.rstrip("/") + "/"):
        return os.path.normpath(start + "/" + at[len(moved_to.rstrip("/")):])
    return None

FROM_START, FROM_START_SEEN = [], set()
def start_guesses(text, bare, start):
    if (text, bare, start) not in FROM_START_SEEN:
        FROM_START_SEEN.add((text, bare, start))
        FROM_START.append((text, bare, start))

# What the reading of script files reads, each (a call, the folder it is read from): the call
# itself, then each command start_call adds, read as a call from the starting folder, then each
# one stay_call adds, read as a call from a folder a cd that may fail leaves the shell in. Each
# of the two is held to as many as the script files of one call, counted apart, so neither takes
# a reading from the other, and the first kind is read first. What they name is taken back out
# below and named after every other reading (HELD_FOR_LAST), as the guesses are.
SCRIPT_READS = [(c, cwd) for c in ([cmd] if SCRIPT_CMD == cmd else [cmd, SCRIPT_CMD])]
OWN_READS = len(SCRIPT_READS)
AGAIN_FROM, MORE_AGAIN = [None], [False]
# Where the commands stay_call added begin in SCRIPT_READS, whether one more than it reads
# was asked for, and whether a folder a cd may leave the shell in went unread.
STAYS_AT, MORE_STAYS, STAY_UNREAD = [OWN_READS], [False], [False]
def start_call(text, start):
    if (text, start) in SCRIPT_READS:
        return
    if STAYS_AT[0] - OWN_READS >= FILES_MAX:
        MORE_AGAIN[0] = True
        return
    SCRIPT_READS.insert(STAYS_AT[0], (text, start))
    STAYS_AT[0] += 1
def stay_call(text, start):
    if (text, start) in SCRIPT_READS:
        return
    if len(SCRIPT_READS) - STAYS_AT[0] >= FILES_MAX:
        MORE_STAYS[0] = True
        return
    SCRIPT_READS.append((text, start))

# A CD THAT MAY FAIL LEAVES THE SHELL WHERE IT WAS (claude-config#5434).
#
# The shared reader gives each command the folder it stands in when every cd before it worked. A
# cd that fails moves nothing, and whether the shell goes on to the next command is set by how
# the two are joined: after && it does not, after a ; a line break or a || it does. So a script
# file run by a relative name after a cd to a folder that is not there is the file of that name
# in the folder the shell was in. A cd to ~+ is the same from the other side: the shell stays
# where it is, and the shared reader names a folder beneath it. A cd behind `command` moves the
# shell, and the shared reader does not follow it.
#
# stays() follows the shell each way it may go. A cd both worked and failed; a command after &&
# runs only where the one before did not fail, and one after || only where it did not work. What
# comes back for a command is every folder the shell may stand in as it reaches it OTHER than the
# one the shared reader gives, and a command of the call that runs a script file is read again
# as a call from each of them (stay_call), as one in a folder only the shell can work out is.
# The folder the reader gives is read as it is without this.
#
# A group in braces, an if, a loop and a case are followed as the shell runs them. The ways that
# do not reach one wait outside it and come back as they were where it closes, so a command
# inside one that a cd is joined to by && runs only where the cd worked. The then branch of an
# if runs where its test did not fail and the branches after it where the test did not work; a
# loop may run no times; an arm of a case and the body of a function may not run at all. A loop
# is followed once through: a cd late in its body is not carried back to the commands before it.
#
# `exit` ends the shell in each way that runs it, so nothing after `cd <folder> || exit`, or
# after a group in braces or an if that runs one where the cd failed, runs in the folder the
# shell was in. One in a pipeline, in the background, in an arm of a case or in the body of a
# function ends nothing here, and neither does a return. `set -e` is not read: a cd that fails
# under it is still taken to leave the shell running.
#
# Only a cd written as one is taken to end as it went (PLAIN_CD), and behind a ! the other way
# round. One that ends a pipeline is taken either way, since bash runs it in a shell of its own
# and zsh does not, and so is one behind time or command, which zsh runs apart from the session
# shell. The command after a group in brackets runs either way unless && or || alone joins the
# two.
#
# Where the ways cannot be followed (more of them than are kept, words of a group or a loop that
# do not pair up, a reading the shared reader does not vouch for), stays() raises and the reading
# below takes every folder the cds of the call could leave the shell in, whatever joins them
# (spots). It does the same for a command stays() gave no folders for.
EITHER = "?"
SPOTS_MAX = 64
BLOCKS_MAX = 32
LOOKS_MAX = 200000
STRINGS_MAX = 8
PLAIN_CD = re.compile(r"(?:(?:builtin|command)\s+)?cd(?:\s|\Z)")
BEHIND_A_WORD = re.compile(r"\A(?:builtin|command)\s+")
BEHIND_COMMAND = re.compile(r"command\s")
LOOSE_CD = re.compile(r"(?:\A|[\s;{(!])(cd(?:\s.*)?)\Z", re.S)
LEAVES_SHELL = re.compile(r"exit(?:\s+[A-Za-z0-9_$?{}\"\x27-]+)?\Z")
JOINED = re.compile(r"\s*\)?\s*(&&|\|\||\|&?)")
LAST_JOIN = re.compile(r"&&|\|\||[;&|\n]")
FUNCTION_HEAD = re.compile(r"(?:function\s+[^\s()]+\s*(?:\(\s*\))?|[^\s()]+\s*\(\s*\))\s*")
A_WORD = re.compile(r"\s*(\S+)")
BEFORE_A_GROUP = re.compile(r"\(|[^\s(]+")
OPENS = {"{": "braces", "if": "if", "while": "loop", "until": "loop", "for": "loop", "select": "loop", "case": "case"}
TURNS = frozenset(("then", "elif", "else", "do"))
CLOSES = {"}": "braces", "fi": "if", "done": "loop", "esac": "case"}

def apart(worlds):
    """worlds with each one kept once, in the order they stand."""
    out = []
    for w in worlds:
        if w not in out:
            out.append(w)
    return out

def goes(at, target):
    """Where a cd to target, as lib/shell-words.py reads the word (cd_target), leaves a shell that
    stands in at: a folder, or the word behind UNKNOWN where only the shell can work it out."""
    if target == "~+" or target.startswith("~+/"):
        # The folder the shell is in.
        return at if at.startswith(UNKNOWN) else os.path.normpath(at + target[2:])
    if target.startswith("~"):
        full = os.path.expanduser(target)
        return full if full.startswith("/") else UNKNOWN + target
    if target.startswith("/"):
        return target
    if target == "-" or at.startswith(UNKNOWN):
        return UNKNOWN + target
    return os.path.join(at, target)

def parted(f):
    """(the ways the shell f may be that run what comes next, those that pass it over), by how
    the last command read was joined to it. A way is (its folder, how the last command it ran
    ended: 0 worked, 1 failed or EITHER, whether it is the one the shared reader follows, whose
    folder is the one that reader gives). A way that ended either way is both. The way the
    reader follows always runs what comes next, since the reader reads it there, and where the
    shell passes it over a way of its own stands for that."""
    how = f["prev"]
    runs, passes = [], []
    for at, status, way in f["worlds"]:
        if how == "&&":
            on, by = status != 1, status != 0
        elif how == "||":
            on, by = status != 0, status != 1
        else:
            on, by = True, False
        if on or way:
            runs.append((at, status, way))
        if by:
            passes.append((at, (1 if how == "&&" else 0) if status == EITHER else status, False))
    return runs, passes

def turn(f, word, how=None, timed=False):
    """Take the shell f past a word that opens, turns or closes a group in braces, an if, a loop
    or a case. how is what ends the command a closing word stands in, and timed says an opening
    word stands behind time."""
    blocks = f["blocks"]
    top = blocks[-1] if blocks else {"kind": None}
    if word in OPENS:
        runs, passes = parted(f)
        # What goes in is kept, for a group that runs in a shell of its own: one in a pipeline
        # or in the background, where a cd or an exit inside it does nothing to this shell.
        blocks.append({"kind": OPENS[word], "out": passes, "wait": [], "done": [],
                       "in": runs + [(w[0], w[1], False) for w in runs if w[2]],
                       "unsure": word == "case" or f["function"], "timed": timed})
        f["worlds"], f["function"] = runs, False
        if len(blocks) > BLOCKS_MAX:
            raise ValueError("more groups, tests and loops inside one another than are followed")
    elif word == "then" and top["kind"] == "if":
        top["wait"] = [(w[0], w[1], False) for w in f["worlds"] if w[1] != 0]
        f["worlds"] = [w for w in f["worlds"] if w[1] != 1 or w[2]]
    elif word in ("elif", "else") and top["kind"] == "if":
        top["done"] += [(w[0], w[1], False) for w in f["worlds"]]
        f["worlds"] = top["wait"] + [(w[0], EITHER, True) for w in f["worlds"] if w[2]]
        top["wait"] = []
    elif word == "do" and top["kind"] == "loop":
        # A loop may run no times.
        top["wait"] += [(w[0], w[1], False) for w in f["worlds"]]
    elif word in CLOSES and CLOSES[word] == top["kind"]:
        blocks.pop()
        inside = f["worlds"] + top["wait"] + top["done"]
        piped = bool(blocks) and blocks[-1]["kind"] == "pipe"
        if how in ("|", "&"):
            inside = top["in"]
        elif piped or top["timed"]:
            # The last of a pipeline, which bash runs in a shell of its own and zsh does not,
            # and what stands behind time, which zsh runs in a shell of its own.
            inside = inside + top["in"]
        if top["kind"] != "braces" or top["unsure"] or top["timed"] or piped or how in ("|", "&"):
            inside = [(w[0], EITHER, w[2]) for w in inside]
        if how == "|" and not piped:
            blocks.append({"kind": "pipe", "out": top["out"]})
            f["worlds"] = apart(inside)
        else:
            f["worlds"] = apart(inside + top["out"])
    else:
        raise ValueError("words of a group, a test or a loop that do not pair up")
    f["prev"] = None

def past_group(f, gap):
    """Take the shell f past a group in brackets it waits on, if it does. gap is the text between
    the last command read and the next, and what comes back is the part of it past what joins
    the group to the next command. The ways that ran the group end either way, the rest stand as
    they were, and only &&, || or a pipe written right after the group joins it to what follows."""
    blocks = f["blocks"]
    if not (blocks and blocks[-1]["kind"] == "group"):
        return gap
    group = blocks.pop()
    ran = [(w[0], EITHER, w[2]) for w in f["worlds"]]
    joined = JOINED.match(gap)
    if joined and joined.group(1).startswith("|") and joined.group(1) != "||":
        if blocks and blocks[-1]["kind"] == "pipe":
            blocks[-1]["out"] = blocks[-1]["out"] + group["out"]
        else:
            blocks.append({"kind": "pipe", "out": group["out"]})
        f["worlds"], f["prev"] = ran, "|"
    else:
        ran = ran + group["out"]
        while blocks and blocks[-1]["kind"] == "pipe":
            # The group ended a pipeline.
            ran = ran + blocks.pop()["out"]
        f["worlds"], f["prev"] = apart(ran), joined.group(1) if joined else None
    return gap[joined.end():] if joined else gap

def led(f, s, at, end, how, flags):
    """Take the shell f past the words in front of the command in s[at:end] that open, turn or
    close a group in braces, an if, a loop or a case, and past !, time, coproc and the head of a
    function, which are noted in flags. What comes back is where the command itself starts: end
    where there is none, as in the head of a for loop or behind a closing word."""
    while True:
        m = A_WORD.match(s, at, end)
        if not m:
            return end
        first = m.group(1)
        if first in ("for", "select", "case"):
            turn(f, first)
            return end
        if first in OPENS or first in TURNS:
            turn(f, first, timed=flags["timed"])
        elif first in CLOSES or first.startswith("}"):
            turn(f, "}" if first.startswith("}") else first, how)
            return end
        elif first == "!":
            flags["not"] = not flags["not"]
        elif first == "coproc":
            flags["apart"] = True
        elif first == "time":
            flags["timed"] = True
            option = A_WORD.match(s, m.end(), end)
            if option and option.group(1) == "-p":
                m = option
        else:
            head = FUNCTION_HEAD.match(s, m.start(1), end)
            if not head:
                return m.start(1)
            f["function"] = True
            m = head
        at = m.end()

# A PUSHD, A POPD AND A CD - MOVE THE SHELL WHERE THE SHARED READER DOES NOT FOLLOW IT
# (claude-config#5429).
#
# The shared reader follows cd alone, and a cd - only to the folder a cd of the same call left.
# So after `pushd <folder>` it still gives the folder the shell was in, and a script file run by
# a relative name was read as the file of that name there, which is another file than the shell
# runs, or none. stays() follows these too, in a call that holds one: each way the shell may be
# keeps the folder it was in before its last move (back), the folders pushd left (left) and the
# folders a shell that keeps every cd on that list would have (kept, zsh autopushd). A pushd to
# a folder goes there, a popd and a pushd with no folder go to the last folder of the list, in a
# plain shell and in one that keeps every cd, a pushd or a popd by number may go to any folder
# of the list, a popd by number may also stay with the list one folder shorter, a pushd -n may
# stay with its folder put on the list as bash does, and a cd - goes back.
#
# It only adds. A way the shell could be before this reading (made False) goes on past a pushd
# or a popd as it did, where it was and ended either way, and past a cd - to the folder only
# the shell knows as well as back: the ways this reading makes stand beside it. A way made by a
# pushd or a popd (made True) is followed as the shell goes, since nothing was read there before.
STACK_WORDS = re.compile(r"pushd|popd|OLDPWD|~-|(?:^|[\s;&|({!])cd(?:\s+-[A-Za-z@]+)*\s+-(?=[\s;&|)}]|\Z)")
# The folder before the last move by its other spellings: a cd or a pushd to one goes where a
# cd - goes, and one to a folder named from it (~-/tests) goes there from that folder.
BACK_SPELLED = re.compile(r"[\"\x27]?(?:\$OLDPWD|\$\{OLDPWD\}|~-)[\"\x27]?(?:/([^\s\"\x27$\x60]*))?[\"\x27]?\Z")

def back_of(word, back):
    """The folder a word BACK_SPELLED matches names, back being the folder before the last
    move."""
    under = BACK_SPELLED.match(word).group(1)
    return os.path.normpath(os.path.join(back, under)) if under else back

def shorter(at):
    """The ways at may be left where it stands with one folder fewer on its list."""
    out = []
    for k in range(max(len(at.left or ()), len(at.kept or ()))):
        left, kept = (None if pile is None else pile[:k] + pile[k + 1:] for pile in (at.left, at.kept))
        out.append(Stood(str(at), at.back, left, kept, True))
    return out
LOOSE_PUSHD = re.compile(r"(?:\A|[\s;{(!])(pushd(?:\s.*)?)\Z", re.S)

# A pushd, a popd or a cd back where a command of a script file starts: at its head, behind a
# word that opens or turns a group, a test or a loop, behind an arm of a case, or behind names
# set for it. A suite of tests holds these words as words it hands on, and is no file that moves.
LIST_MOVE = re.compile(
    r"(?:\A|[;&|({!)]|(?:\A|\s)(?:then|else|elif|do|while|until|if|time|builtin|command)(?=\s))\s*"
    r"(?:" + SCRIPT_NAME + r"=\S*\s+)*"
    r"(?:(?:pushd|popd)(?=[\s;&|)}<>]|\Z)"
    r"|cd(?:\s+-[A-Za-z@]+)*\s+(?:--\s+)?[\"\x27]?(?:-(?=[\s;&|)}\"\x27]|\Z)|\$OLDPWD|\$\{OLDPWD\}|~-))")

def outside_strings(text):
    """text with every letter of a quoted run that holds a space put aside, at its own length:
    what a string a command hands on says is no command of the file that holds it, and the
    reader gives the commands of a string handed to a shell as commands of their own."""
    return QUOTED_PIECE.sub(lambda m: "Q" * len(m.group(0)) if re.search(r"\s", m.group(0)[1:]) else m.group(0), text)

def moves_the_list(text):
    """Whether a command in the text of a script file is a pushd, a popd or a cd back, by the
    command it is and not by a word or a here document it holds."""
    flat = _sw.join_continuations(text)
    if "<<" in flat:
        flat = flat.split("\n", 1)[0]
    return bool(LIST_MOVE.search(outside_strings(flat)))
OPTION_WORD = re.compile(r"(?:^|\s)[-+]\S")
LISTS_ONLY = re.compile(r"\s-[A-Za-z]*n[A-Za-z]*(?:\s|\Z)")

class Stood(str):
    """A folder a shell may stand in, with what a pushd, a popd or a cd - needs of that shell.
    Two are the same only where all of it is the same; beside a plain word it is its folder."""
    def __new__(cls, at, back=None, left=(), kept=(), made=False):
        s = str.__new__(cls, at)
        s.back, s.left, s.kept, s.made = back, left, kept, made
        return s
    def all_of_it(self):
        return (str(self), self.back, self.left, self.kept, self.made)
    def __eq__(self, other):
        return self.all_of_it() == other.all_of_it() if isinstance(other, Stood) else str.__eq__(self, other)
    def __ne__(self, other):
        return not self.__eq__(other)
    __hash__ = str.__hash__

def longer(pile, at):
    """A list of folders with at put on it, or None for the list of a shell this way is not."""
    return None if pile is None else pile + (str(at),)

def stood_in(was, d):
    """The folder the shared reader gives, for the way it follows, with what that way held."""
    return Stood(d, was.back, was.left, was.kept, was.made) if isinstance(was, Stood) else d

def leaving(at):
    """The folder a cd the shared reader follows leaves, for the way that reader follows: the
    reader gives the folder moved to with the next command (stood_in)."""
    return Stood(str(at), str(at), at.left, longer(at.kept, at), at.made) if isinstance(at, Stood) else at

def gone(at, target):
    """goes(), with what a cd leaves a shell holding where that is followed. A cd - goes back
    in a way a pushd or a popd made."""
    if not isinstance(at, Stood):
        return goes(at, target)
    to = at.back if target == "-" and at.made and at.back is not None else goes(at, target)
    return Stood(to, str(at), at.left, longer(at.kept, at), at.made)

def shifted(at, way, change, went, failed, listed=False):
    """The ways a shell that stands in at may be after a pushd or a popd (change, as
    stack_change gives it), each (its folder, how the command ended, whether the shared reader
    follows it). went and failed are how one that moved and one that did not ended, and listed
    is whether the pushd may only put its folder on the list (-n, in bash)."""
    if not isinstance(at, Stood):
        at = Stood(at)
    what, dest = change
    here, out = str(at), []
    if not at.made:
        out.append((at, EITHER, way))
    def to(folder, left, kept, ended):
        out.append((Stood(folder, here, left, kept, True), ended, False))
    if dest is not None and STACK_ENTRY.match(dest):
        for folder in apart(list(at.left or ()) + list(at.kept or ())):
            to(folder, longer(at.left, at), longer(at.kept, at), EITHER)
        if at.made:
            out.append((at, EITHER, False))
        # A popd by number may drop its entry and stay: the list is then one shorter.
        for short in shorter(at) if what == "popd" else ():
            out.append((short, EITHER, False))
        return out
    if what == "pushd" and dest is not None:
        if BACK_SPELLED.match(dest) and at.back is not None:
            to(back_of(dest, at.back), longer(at.left, at), longer(at.kept, at), went)
        to(goes(at, dest), longer(at.left, at), longer(at.kept, at), went)
        if listed:
            out.append((Stood(here, at.back, longer(at.left, goes(at, dest)), longer(at.kept, goes(at, dest)), True), EITHER, False))
        if at.made:
            out.append((at, failed, False))
        return out
    if at.left is None or at.kept is None or at.left == at.kept:
        piles = [(at.left, at.kept)]
    else:
        piles = [(at.left, None), (None, at.kept)]
    for left, kept in piles:
        pile = left if left is not None else kept
        if what == "pushd" and HOME:
            # zsh goes home where the list is empty, or where it is set to (pushdtohome).
            to(HOME, longer(left, at), longer(kept, at), EITHER)
        if not pile:
            if at.made:
                out.append((Stood(here, at.back, left, kept, True), failed, False))
            continue
        rest = pile[:-1] + ((here,) if what == "pushd" else ())
        to(pile[-1], None if left is None else rest, None if kept is None else rest, went)
    return out

def stays(text, start, depth=0, out=None, also=()):
    """{(depth, folder, command): [the other folders the shell may stand in as it reaches it]},
    one list for each time lib/shell-words.py gives that command in that folder at that depth,
    in the order it gives them (every_command). also is the other folders the shell that runs
    text may itself stand in. Raises where the ways cannot be followed."""
    out = {} if out is None else out
    if depth > STRINGS_MAX:
        raise ValueError("strings handed to a shell inside one another deeper than are followed")
    parts = []
    found = _sw.commands(text, start, parts=parts)
    if len(found) != len(parts):
        raise ValueError("a reading lib/shell-words.py does not vouch for")
    spans = [(s, e, j) for j, q in enumerate(parts) for s, e, _ in q["inner"]]
    frames, looked = {}, 0
    shell = lambda worlds: {"worlds": worlds, "prev": None, "blocks": [], "function": False, "led": None}
    first = [(start, EITHER, True)] + [(o, EITHER, False) for o in also]
    tracked = bool(STACK_WORDS.search(text))
    if tracked:
        first = [(Stood(w[0]), w[1], w[2]) for w in first]
    for k, ((d, t), p) in enumerate(zip(found, parts)):
        scope = p["scope"]
        gap = text[parts[k - 1]["end"]:p["start"]] if k else text[:p["start"]]
        f = frames.get(scope[-1])
        if f is not None:
            past_group(f, gap)
        elif len(scope) == 1:
            f = frames[scope[0]] = shell(list(first))
        else:
            # The shells between the one read last and this one, each a group in brackets or a
            # substitution that has had no command read yet.
            if scope[0] not in frames:
                frames[scope[0]] = shell(list(first))
            need = [i for i in scope if i not in frames]
            above = frames[scope[len(scope) - len(need) - 1]]
            gap = past_group(above, gap)
            looked += len(spans)
            if looked > LOOKS_MAX:
                raise ValueError("more substitutions than are looked through")
            opener = max((x for x in spans if x[0] <= p["start"] < x[1]), default=None)
            if len(need) == 1 and opener is not None and text[opener[0]:p["start"]].strip() in ("$(", "`", "<(", ">(", "=("):
                # A substitution runs as part of the command that holds it, which is read
                # after it: the words in front of that command are passed first.
                holder, closing = parts[opener[2]], None
                if opener[2] > k and holder["scope"] == scope[:-1]:
                    flags = {"not": False, "apart": False, "timed": False}
                    at = holder["start"]
                    if above["led"] and above["led"][0] == opener[2]:
                        at, flags = above["led"][1], above["led"][2]
                    closing = A_WORD.match(text, at, opener[0])
                    closing = closing and (closing.group(1) in CLOSES or closing.group(1).startswith("}"))
                    if not closing:
                        above["led"] = (opener[2], led(above, text, at, opener[0], holder["how"], flags), flags)
                if closing and above["blocks"] and "in" in above["blocks"][-1]:
                    # Behind a closing word, as in `done < <(...)`: run by the ways that went in.
                    f = frames[scope[-1]] = shell(list(above["blocks"][-1]["in"]))
                else:
                    f = frames[scope[-1]] = shell(parted(above)[0])
            else:
                # A group in brackets is a command of its own, and the words in front of it
                # are in no record. Where they are not all words that open or turn a group, a
                # test or a loop, each shell is taken for a group of the one above it with no
                # word passed: the command after a group runs either way.
                words = BEFORE_A_GROUP.findall(LAST_JOIN.split(gap)[-1])
                if words.count("(") != len(need) or not all(w == "(" or w in OPENS or w in TURNS or w in ("!", "time", "-p")
                                                             for w in words):
                    words = ["("] * len(need)
                f, timed = above, False
                for w in words:
                    if w == "(":
                        runs, passes = parted(f)
                        f["blocks"].append({"kind": "group", "out": passes})
                        f["worlds"] = runs
                        f = frames[need.pop(0)] = shell(list(runs))
                        timed = False
                    elif w == "time":
                        timed = True
                    elif w in OPENS or w in TURNS:
                        turn(f, w, timed=timed)
        f["worlds"] = apart([(stood_in(w[0], d) if w[2] else w[0], w[1], w[2]) for w in f["worlds"]])
        flags = {"not": False, "apart": False, "timed": False}
        at, was_led = 0, f["led"]
        f["led"] = None
        if was_led and was_led[0] == k:
            if text[p["start"]:p["end"]] != t:
                raise ValueError("a command that is not where lib/shell-words.py says it is")
            at, flags = min(max(was_led[1] - p["start"], 0), len(t)), was_led[2]
        body = t[led(f, t, at, len(t), p["how"], flags):].strip()
        blocks = f["blocks"]
        others = []
        if body:
            unsure = flags["apart"] or any(b.get("unsure") for b in blocks)
            f["function"] = False
            if p["how"] == "|" and not (blocks and blocks[-1]["kind"] == "pipe"):
                # The ways that do not reach a pipeline wait outside it until its last command.
                runs, passes = parted(f)
                blocks.append({"kind": "pipe", "out": passes})
                f["worlds"], f["prev"] = runs, None
            last = p["how"] != "|" and bool(blocks) and blocks[-1]["kind"] == "pipe"
            runs, passes = parted(f)
            for at, _, _ in runs:
                if at != d and str(at) not in others:
                    others.append(str(at))
            # A cd before the last of a pipeline, or sent to the background, moves nothing in
            # any shell. The shared reader follows one that ends a pipeline, as zsh runs it.
            still = p["how"] in ("|", "&") or flags["apart"]
            followed = None if still else _sw.cd_target(t)
            plain = bool(PLAIN_CD.match(body))
            target = followed
            if target is None and plain and not still:
                target = _sw.cd_target(BEHIND_A_WORD.sub("", body, 1))
            spelled = tracked and target is not None and bool(BACK_SPELLED.match(target))
            # zsh runs what stands behind time in a shell of its own, and a cd behind command
            # as a program, which moves nothing and still works.
            aside = flags["timed"] or bool(BEHIND_COMMAND.match(body))
            sure = plain and not last and not unsure and not aside
            went, failed = ((1, 0) if flags["not"] else (0, 1)) if sure else (EITHER, EITHER)
            leaves = not last and not unsure and not still and not aside and not flags["not"] and bool(LEAVES_SHELL.match(body))
            # A pushd or a popd, in a call whose folder lists are followed (claude-config#5429).
            shift = stack_change(BEHIND_A_WORD.sub("", body, 1)) if tracked and target is None and not still else None
            told = shift is not None and not last and not unsure and not aside and not OPTION_WORD.search(body)
            moved, stopped = ((1, 0) if flags["not"] else (0, 1)) if told else (EITHER, EITHER)
            new = []
            for at, status, way in runs:
                if shift is not None:
                    new.extend(shifted(at, way, shift, moved, stopped, bool(LISTS_ONLY.search(body))))
                elif target is None:
                    if not (leaves and not way):
                        new.append((at, EITHER, way))
                elif way and followed is not None:
                    new.append((leaving(at), went, True))
                    new.append((at, failed, False))
                    if target.startswith("~") and not os.path.expanduser(target).startswith("/"):
                        new.append((gone(at, target), went, False))
                elif way:
                    # A cd the shared reader does not follow: its way stays where the shell may go.
                    new.append((at, failed, True))
                    new.append((gone(at, target), went, False))
                else:
                    new.append((gone(at, target), went, False))
                    new.append((at, failed, False))
                if isinstance(at, Stood) and at.back is not None and (spelled or target == "-" and not at.made):
                    # Back to the folder before the last move, beside what was read before.
                    back = back_of(target, at.back) if spelled else at.back
                    new.append((Stood(back, str(at), at.left, longer(at.kept, at)), went, False))
            if unsure:
                # An arm of a case, the body of a function: the command may not have run.
                new = [(w[0], EITHER, w[2]) for w in new] + [(at, EITHER, False) for at, _, _ in runs]
            f["worlds"] = apart(new + passes)
            if len(f["worlds"]) > WORLDS_MAX:
                raise ValueError("more ways than are followed")
            string = _sw.wrapped(_sw.command_rest(t)[0])
            if string and string[1] is not None:
                stays(string[1], d, depth + 1, out, others)
        if p["how"] != "|":
            while blocks and blocks[-1]["kind"] == "pipe":
                f["worlds"] = apart([(w[0], EITHER, w[2]) for w in f["worlds"]] + blocks.pop()["out"])
        f["prev"] = p["how"]
        out.setdefault((depth, d, t), []).append(others)
    return out

READING_NOW[0] = "script files"
# The commands of the reading under way and which reading it is, for its handler: none before
# the first is read.
every, read_at = [], 0
try:
    for read_at, (script_cmd, from_dir) in enumerate(SCRIPT_READS):
        if read_at == OWN_READS:
            AGAIN_FROM[0] = len(targets)
            READING_NOW[0] = "script files at start"
        own = every = []
        read_by_reader = []
        if RUNS_A_FILE.search(script_cmd):
            cwd_abs = from_dir if os.path.isabs(from_dir) else ""
            own = _sw.every_command(script_cmd, cwd_abs)
            every = own
            if any(w and _sw.script_file(why) for _, _, w, why, _ in own):
                every = _sw.every_command(script_cmd, cwd_abs, read_by_reader)
                FILES_OPENED.extend(x[0] for x in read_by_reader
                                    if isinstance(x, tuple) and x and x[0] not in FILES_OPENED)
        left = {}
        for d, text, _, _, depth in own:
            left[(d, text, depth)] = left.get((d, text, depth), 0) + 1
        files_read, unread, own_scripts = 0, [], []
        readings = set()
        # The shell named to run the script file whose commands stand one wrapper deeper, "" for any
        # other wrapper: the commands of a file follow its record, so the last record at the depth
        # above is the one that runs them.
        runner = {}
        # What the names of the script file whose commands stand one wrapper deeper are worth
        # (script_values), kept as runner is.
        set_by = {}
        # Where a script file whose commands stand at a depth moved itself by a cd this reading can
        # work out from the place of the file: [the folder as the reader has it before the cd, the
        # folder worked out, the folder as the reader has it after]. The reader keeps the words of
        # such a cd as typed, so a plain name written after it is placed here as well as where
        # the reader has it: the place the reader gives is still judged, so this only adds.
        cd_by = {}
        # For the commands at a depth that are those of a script file a folder change in front
        # did not move (same_from): (the folder they begin in, the folder they would have begun in
        # had the call not moved first), as start_folder takes them.
        start_of = {}
        # The folders the script file whose commands stand at a depth moved itself to by a path
        # written out in full.
        own_cds = {}
        # What the script file whose commands stand at a depth is handed (script_arguments), and
        # the text of that file where what its names stand for could not be worked out.
        handed = {}
        lost = {}
        # The other folders the shell may stand in as it reaches each command of the call, where
        # a cd before it may have failed (stays), asked only of the reading that adds a read.
        # spots is every folder the cds of the commands at a depth could leave their shell in,
        # whatever joins them: what a command stays() gave no folders for is read from, held to
        # SPOTS_MAX, and a script file run past that many is refused (STAY_UNREAD).
        stay, spots, spots_cut = None, {}, set()
        # The depths whose script file has held a pushd, a popd or a cd back so far.
        stacked = set()
        if every and cwd_abs and read_at == OWN_READS - 1:
            spots[0] = [cwd_abs]
            try:
                stay = stays(script_cmd, cwd_abs)
            except Exception:
                stay = {}
        for at, (d, text, wrapper, why, depth) in enumerate(every):
            b = move(d, from_dir) if d else from_dir
            as_read = b
            is_own = left.get((d, text, depth), 0) > 0
            if is_own:
                left[(d, text, depth)] -= 1
            others, short = [], False
            # A pushd, a popd or a cd back in the text of a script file: the reader follows none
            # of them there, so from the first one on each command of that file is read from
            # every folder the file may have left its shell in, as spots has them for the call.
            in_file = bool(not is_own and stay is not None and depth in spots
                           and (depth in stacked or moves_the_list(text)))
            if in_file:
                stacked.add(depth)
            elif not is_own and depth in spots and d not in spots[depth] and len(spots[depth]) < SPOTS_MAX:
                spots[depth].append(d)
            if (is_own or in_file) and stay is not None and depth in spots:
                here = spots[depth]
                told = stay.get((depth, d, text)) if is_own else None
                if told:
                    others = told.pop(0)
                else:
                    others = [x for x in here if x != d]
                    short = depth in spots_cut
                here.extend(x for x in apart([d] + others) if x not in here)
                raw = text.strip()
                seen = raw if is_own else outside_strings(raw)
                moves = LOOSE_CD.search(seen)
                to = _sw.cd_target(raw[moves.start(1):moves.end(1)]) if moves else None
                if to is not None:
                    here.extend(x for x in apart([goes(x, to) for x in here]) if x not in here)
                pushes = LOOSE_PUSHD.search(seen)
                pushes = stack_change(raw[pushes.start(1):pushes.end(1)]) if pushes else None
                if pushes and pushes[1] is not None and not STACK_ENTRY.match(pushes[1]):
                    # A pushd leads where a cd to its folder does. A popd and a cd - go back to
                    # a folder the shell stood in, and every one of those is here already.
                    here.extend(x for x in apart([goes(x, pushes[1]) for x in here]) if x not in here)
                elif pushes and HOME and HOME not in here:
                    here.append(HOME)
                for word in (to, pushes[1] if pushes else None):
                    if word and BACK_SPELLED.match(word):
                        # A folder named from the one before the last move: any folder the
                        # file has stood in may be that one.
                        here.extend(x for x in apart([back_of(word, x) for x in here if not x.startswith(UNKNOWN)])
                                    if x not in here)
                if len(here) > SPOTS_MAX:
                    del here[SPOTS_MAX:]
                    spots_cut.add(depth)
                if wrapper:
                    spots[depth + 1] = [d] + others
                    spots_cut.discard(depth + 1)
                    if short:
                        spots_cut.add(depth + 1)
                # A folder only the shell can work out may be the folder the call started in.
                others = [from_dir if o.startswith(UNKNOWN) else move(o, from_dir) for o in others]
                others = [from_dir if o.startswith(UNKNOWN) else o for o in others]
            # The same for the file this command stands in, and whether it stands in no function.
            st, alone = handed.get(depth), True
            if st is not None:
                alone = st["at"] >= len(st["own"]) or st["own"][st["at"]]
                st["at"] += 1
            takes = (st, alone) if st is not None else None
            # The folder this command would stand in had the call not moved first, or None.
            sf = from_dir if is_own and os.path.isabs(from_dir) and b != from_dir else None
            if not is_own:
                moved = cd_by.get(depth)
                went = re.match(r"\s*cd\s+(?:--\s+)?(\S.*?)\s*\Z", text, re.S)
                if went and set_by.get(depth):
                    try:
                        to = script_value(went.group(1), set_by[depth], set_by[depth].get("\x00zero"), moved[1] if moved else b)
                    except Exception:
                        to = None
                    if to and not re.search(r"[\s*?\[]", to):
                        cd_by[depth] = [d, os.path.normpath(os.path.join(moved[1] if moved else b, to)), None]
                        if to.startswith("/"):
                            own_cds.setdefault(depth, []).append(cd_by[depth][1])
                    else:
                        cd_by.pop(depth, None)
                elif moved and d != moved[0]:
                    if moved[2] is None:
                        moved[2] = d
                    if d == moved[2] or d.startswith(moved[2].rstrip("/") + "/"):
                        b = os.path.normpath(moved[1] + "/" + d[len(moved[2]):])
                if went and went.group(1).strip("\"\x27").startswith(("/", "~")):
                    own_cds.setdefault(depth, []).append(move(went.group(1), as_read))
                sf = start_folder(start_of.get(depth), b, own_cds.get(depth, ()))
                # A command of a script file: a link it makes, and what its output redirections write.
                if as_read != b:
                    # Both readings of one command start from the same open test.
                    kept = (open_past_quotes[0], inside_test[0])
                    shell_links(text, as_read)
                    shell_redirections(text, as_read, runner.get(depth) in ("bash", "zsh"), depth, at, set_by.get(depth), takes)
                    script_links(text, as_read, bool(TICK_LANGUAGE.search(text)))
                    open_past_quotes[0], inside_test[0] = kept
                shell_links(text, b)
                shell_redirections(text, b, runner.get(depth) in ("bash", "zsh"), depth, at, set_by.get(depth), takes)
                script_links(text, b, bool(TICK_LANGUAGE.search(text)))
                if sf:
                    start_guesses(text, bool(TICK_LANGUAGE.search(text)), sf)
            elif takes:
                # A command of a script file the call writes from a heredoc of its own, which the
                # reader gives as a command of the call: what it does with an argument is read
                # here as it is from a file on disk.
                shell_redirections(text, b, runner.get(depth) in ("bash", "zsh"), depth, at, set_by.get(depth), takes)
            # A script file the reader takes is judged by what it does with the argument.
            read_in_turn = bool(wrapper and _sw.script_file(why)
                                and (_sw.script_text(_sw.script_file(why), d, wrapper) is not None
                                     or every[at + 1:at + 2] and every[at + 1][4] > depth))
            if takes and not read_in_turn:
                judged(st, lambda: hands_argument(
                    text, st, alone, None if is_own else lambda: read_as_written(script_cmd, read_by_reader, cwd_abs)))
            if wrapper or is_own:
                # A test left open by one file covers no command of another.
                open_past_quotes[0] = inside_test[0] = 0
            if wrapper:
                runner[depth + 1] = wrapper.rsplit("/", 1)[-1] if _sw.script_file(why) else ""
                set_by[depth + 1] = None
                handed[depth + 1] = None
                lost.pop(depth + 1, None)
                cd_by.pop(depth + 1, None)
                own_cds.pop(depth + 1, None)
                stacked.discard(depth + 1)
                if not (is_own or in_file):
                    # A script file run by a script file begins where that command stands.
                    spots[depth + 1] = [d]
                    spots_cut.discard(depth + 1)
                if _sw.script_file(why):
                    start_of[depth + 1] = (as_read, sf) if sf and same_from(_sw.script_file(why), b, sf) else None
                else:
                    start_of[depth + 1] = (as_read, sf) if sf and not is_own else None
                # A file a shell only checks (bash -n) runs none of its commands, so the names it
                # sets place no write: it is read as it was before this gate worked those out.
                if _sw.script_file(why) and not checks_only(text):
                    inside = []
                    for _, later, _, _, deeper in every[at + 1:]:
                        if deeper <= depth:
                            break
                        if deeper == depth + 1:
                            inside.append(later)
                    try:
                        set_by[depth + 1] = script_values(inside, _sw.script_file(why), wrapper, b)
                    except Exception:
                        set_by[depth + 1] = None
                        lost[depth + 1] = " ".join(inside)
                    try:
                        given = words_handed(text, _sw.script_file(why))
                        if st is not None and alone is True and not given[0] and wrapper.rsplit("/", 1)[-1] in SOURCES:
                            # A file sourced with no words has the words of the file that sources it.
                            handed[depth + 1] = script_arguments(inside, st["args"], 0 if st["moved"] else st["counted"],
                                                                 st["base"], st["values"], st["lost"], st["up"])
                        elif (st is not None and alone and alone is not True and all_of(alone)
                              and not given[0] and wrapper.rsplit("/", 1)[-1] in SOURCES):
                            # Sourced with no words in a function the script calls: its words are
                            # those of the function, each the word of its number, and what those
                            # stand for is asked of the function as a word handed on is.
                            handed[depth + 1] = script_arguments(inside, FUNCTION_WORDS, len(FUNCTION_WORDS),
                                                                 b, None, None, takes)
                        else:
                            # A word a command of the call hands on may hold a name the call set.
                            handed[depth + 1] = script_arguments(inside, given[0], given[1], b,
                                                                 set_by.get(depth) if depth else CALL_VALUES,
                                                                 lost.get(depth), takes)
                    except Exception:
                        arguments_unread(b, st, " ".join([text, lost.get(depth) or ""]
                                                         + names_said(set_by.get(depth))))
            path = _sw.script_file(why) if wrapper else None
            head = ""
            by_shell = path is not None
            if not by_shell:
                found = interpreter_file(text)
                if not found:
                    continue
                head, path = found
            # Only a command of the call itself adds a read: the read of a script file the call runs
            # covers the commands of that file, so those would only use up the most read again. And
            # only the last reading of the call itself adds, the one with every folder a name of the
            # call places written out, since the call as typed has such a folder as unknown.
            if is_own and sf and b.startswith(UNKNOWN) and not file_found(path, sf)[1]:
                if read_at == OWN_READS - 1:
                    start_call(text, sf)
            # The same from each folder a cd that may fail leaves the shell in.
            if read_at == OWN_READS - 1:
                if short:
                    STAY_UNREAD[0] = True
                for other in others:
                    if other != b and not file_found(path, other)[1]:
                        stay_call(text, other)
            if by_shell and _sw.compiled_program(path, d, wrapper):
                continue
            if by_shell and _sw.script_text(path, d, wrapper) is not None:
                if is_own:
                    own_scripts.append(path)
                continue
            if is_own:
                own_scripts.append(path)
            body_sf = sf if sf and same_from(path, b, sf) else None
            # A file a script file runs after a cd of its own is looked for where the reader has
            # the folder, as before, and where the cd worked out puts it.
            too_many = False
            for b in ([as_read, b] if as_read != b else [b]):
                full, why_not = file_found(path, b)
                body = None
                if not why_not:
                    # Read once for each directory it is run in, and counted only now that it is there to
                    # open (claude-config#3775).
                    if (full, b) in readings:
                        continue
                    files_read += 1
                    if files_read > FILES_MAX:
                        untold("a command that runs more than %d script files" % FILES_MAX,
                               "payload-write-gate.sh could not tell what all of them do: it reads at most %d script files "
                               "of a command for the links they make." % FILES_MAX, b)
                        too_many = True
                        break
                    readings.add((full, b))
                    body, why_not = file_text(full)
                if body is None:
                    if is_own:
                        unread.append((path, full, why_not, b))
                    continue
                first = body.split("\n", 1)[0]
                if head or (first.startswith("#!") and not re.search(r"(?:^|[/\s])(?:ba|z|da|k)?sh(?:\s|$)", first[2:])):
                    script_links(body, b, bool(re.search(r"perl|ruby|php", head or first)))
                    if re.search(r"python", head or first):
                        for w in python_file_writes(body, full, b):
                            add_placed(w, b)
                    if body_sf:
                        start_guesses(body, bool(re.search(r"perl|ruby|php", head or first)), body_sf)
                else:
                    # A shell script larger than the shared reader takes: its link commands, as text. A
                    # redirection that holds an & (2>&1, >&, &>) is read to its end, never cut at the &,
                    # so it is taken out whole with the others (place_link, claude-config#3775).
                    for m in re.finditer(r"(?:^|[\n;&|({])[ \t]*(ln|link)[ \t]+((?:[<>]&|&>|[^\n;&|])+)", body):
                        place_link(m.group(1) + " " + m.group(2), b, True)
                    script_links(body, b, False)
                    if body_sf:
                        start_guesses(body, False, body_sf)
            if too_many:
                break
        if unread:
            # ONLY THE WORD WHERE A SCRIPT IS RUN IS TAKEN OUT (claude-config#3775, found in review
            # 2026-11-27). Every occurrence of every script path the command runs was taken out as plain
            # text before a payload path was looked for, so a script named a took each letter a out of
            # payload/, and a script run by its payload path took out the same path given as a word to
            # the script that could not be read: both let through, against the answer recorded in the
            # pull request of #3689 ("3.103.1 Keep refusing it"). Now a path is taken out only where it
            # stands as a whole word, and once for each time the command runs it. Which of several
            # equal words goes makes no difference to what is left to search.
            rest_of_it = cmd
            for p in own_scripts:
                if p:
                    rest_of_it = re.sub(r"(?:^|(?<=[\s\"\x27`;&|()<>]))" + re.escape(p) + r"(?=[\s\"\x27`;&|()<>]|$)",
                                        " ", rest_of_it, count=1)
            # THE SEARCH AS IT WAS IS GONE (claude-config#3855). Taking every occurrence out could also
            # MAKE the word payload/ appear, where a script name sat against it inside a longer word:
            # a script named x beside xpayload/hooks, or one named s beside /payloads. Those two
            # refusals were for a path that is no payload path, and the gate on main lets both
            # through. The pull request of #3775 asked the old search as well until Dan chose, and on
            # 2026-11-27 he chose "Keep now, drop in #3855". Only the search above is asked now.
            written = heredoc_written()
            for path, full, why_not, b in unread:
                if full in written:
                    continue
                if re.search(NAMES_PAYLOAD, rest_of_it) or re.search(IN_PAYLOAD, b.lstrip(UNKNOWN)):
                    t = UNTOLD + re.sub(r"\s+", " ", "a command that runs the script file %s, which this gate could not read" % full) \
                        + "\t" + re.sub(r"\s+", " ", "payload-write-gate.sh could not read the script file %s (%s), so a link or "
                        "a write it makes cannot be read from it, and the command names a payload/ path besides it or "
                        "runs inside a payload folder." % (full, why_not)) + "\t"
                    if t not in targets:
                        targets.append(t)
except Exception:
    # The commands of the script files read are words the call does not hold, and a script file
    # may be all that names the payload path, as a word it hands on or a folder it moves to.
    untold("a command whose script files this gate could not read",
           "payload-write-gate.sh could not tell which script files this command runs: the reading of them failed partway.", cwd,
           also=asked_beside([text for _, text, _, _, depth in every if depth]))
    # The commands stay_call added are read last, so one of them was not read.
    if OWN_READS <= read_at and STAYS_AT[0] < len(SCRIPT_READS):
        STAY_UNREAD[0] = True
# What the commands read again named, taken back out with the note of this reading.
HELD_FOR_LAST = []
if AGAIN_FROM[0] is not None:
    HELD_FOR_LAST = list(targets[AGAIN_FROM[0]:])
    del targets[AGAIN_FROM[0]:]
    for _t in list(targets.by):
        if "script files at start" in targets.by[_t]:
            targets.by[_t].remove("script files at start")
        if not targets.by[_t]:
            del targets.by[_t]

# THE WRITES A CALL DOES NOT SHOW IN THE WORDS OF THE COMMAND THAT MAKES THEM (claude-config#5331).
#
# Read by lib/call-reading.py (added_writes), which reads the whole call once: its commands, the
# heredoc each is handed, and the names the call sets. Each write it gives is judged here as the
# same word typed out is, in the folder the shell moved to before it, so this reading only adds:
#   a write through a name the call sets once, at the top, to a plain value, judged with the
#   value written out. Only a word this gate reads as written when it is typed (a redirection,
#   a word of a program in WRITERS, of an in place sed, of dd, the folders of a find that
#   writes, the places of a search told to run a program), so a chmod or a read through such a
#   name is judged as it is typed out;
#   a file named by the diff a patch or a git apply is handed in the call (a heredoc, a here
#   string, a file the same call copies from a heredoc). git applies a diff from the top of its
#   work tree when it runs below it, so those are judged from both.
# A diff whose text is not in the call (a file already on disk, a pipe) is not judged here: the
# check after the call names what it changed (claude-config#3855). A call that reading cannot
# read (a case, a function) adds nothing here and keeps the verdict it had. With the library
# missing, or holding another reading than this gate asks for, nothing is added and the gate
# says so (LIBRARY). Where the library is in place and its reading fails on a call, a call that
# may hold one of these writes is refused as untold, on the terms a script file that cannot be
# read is: only where the command names a payload/ path or runs inside a payload folder.
READING_NOW[0] = "more writes"
MORE_PROGRAMS = WRITERS + ("sed", "dd", "find", "rg")
def moved_through(cds):
    b = cwd
    for c in cds:
        b = move(c, b)
    return b
def held_as_typed(told=()):
    for tok, b in HELD:
        if tok.strip("\"\x27") not in told:
            add(tok, b)
try:
    if MORE_FAILED:
        raise ValueError("the reading of the whole call failed")
    more = MORE or {"writes": []}
    held_as_typed(set((w.get("typed") or "").strip("\"\x27") for w in more["writes"]) - set([""]))
    for w in more["writes"]:
        b = moved_through(w["cds"])
        bases = [b]
        if w.get("tree") and not b.startswith(UNKNOWN):
            top = tree_top(b)
            if top and top != b:
                bases.append(top)
        if w["form"] == "set":
            # loose: a word the library names by the plain rule for a command its table could
            # not read (a pattern or braces beside the name, an edit in place, a git mv).
            if w.get("redirect") or w.get("program") in MORE_PROGRAMS or w.get("loose"):
                add(w["word"], b)
                if w.get("program") == "rg" and not ("$" in w["word"] or "`" in w["word"]):
                    # A place a search hands to a program is judged with the payload folder
                    # directly inside it, as it is where the search is typed out (Below).
                    add(below(w["word"]), b)
        elif w["form"] == "patch":
            for x in bases:
                add(w["word"], x)
except Exception:
    held_as_typed()
    if re.search(r"(?:^|[\s;&|(])(?:patch\s|git\s[^;&|\n]*\bapply\b|[A-Za-z_][A-Za-z0-9_]*=)", cmd):
        untold("a command whose patch, git apply and variable writes this gate could not read",
               "payload-write-gate.sh could not read the writes this command makes outside the words of the "
               "command that makes them: lib/call-reading.py is missing, or its reading failed.", cwd)

# Last, once every reading above has asked for its whole commands: each text none could be read
# from (WHOLE_UNREAD) has every payload path it holds taken for a write, in every folder a cd of
# the command could leave it in. That is the reading a command string that cannot be read is given
# (string_segments): it sees more writes, never fewer, and still judges each path by where it is.
# A write that names no payload path lands in one only where the command runs inside a payload
# folder, and there the text is refused as one this gate could not read, on the terms a pattern
# with more files than are read is: only where that folder is in a checkout at risk.
READING_NOW[0] = "unread text"
for unread_text in WHOLE_UNREAD:
    for b in ALL_BASES:
        for m in re.finditer(PAYLOAD_WORD, unread_text):
            add(m.group(0), b)
        inside = b.lstrip(UNKNOWN)
        if not re.search(IN_PAYLOAD, inside):
            continue
        while inside.startswith("/") and inside != "/" and not os.path.isdir(inside):
            inside = os.path.dirname(inside) or "/"
        t = (UNTOLD + re.sub(r"\s+", " ", "a command this gate could not read: " + unread_text[:80]) + "\t"
             + "payload-write-gate.sh could not read this command: the reader every gate shares (lib/shell-words.py) "
               "could not read it, most often because a quote or a bracket in it never closes. It holds a separator "
               "and also a quote, a backslash or an expansion (a dollar sign, a backquote, a process substitution), so "
               "which separators end a command and which are part of a word cannot be told, and it runs inside a "
               "payload folder, where a write need not name one." + "\t"
             + "Close every quote and bracket the command opens and run it again, or run its commands one at a time."
             + "\t" + (inside if inside.startswith("/") else ""))
        if t not in targets:
            targets.append(t)

# The guesses of each script file a folder change in front did not move, placed in the folder its
# commands would have begun in, and what each command run in a folder only the shell can work
# out named when it was read as a call from the starting folder (claude-config#5388), or after a
# cd that may fail from each folder that leaves the shell in (claude-config#5434). Named last,
# so every reading above has named each destination it named before this one adds its own.
READING_NOW[0] = "script files at start"
try:
    for _text, _bare, _start in FROM_START:
        script_guesses(_text, _start, _bare)
except Exception:
    untold("a command whose script files this gate could not read",
           "payload-write-gate.sh could not tell which script files this command runs: the reading of them failed partway.", cwd)
# Outside the guesses, so a guess that fails drops nothing that was read again.
for _t in HELD_FOR_LAST:
    if _t not in targets:
        targets.append(_t)
if MORE_AGAIN[0]:
    untold("a command that runs more than %d script files in a folder only the shell can work out" % FILES_MAX,
           "payload-write-gate.sh could not tell what all of them do: it reads at most %d of them again "
           "from the folder the call started in." % FILES_MAX, cwd)
# A folder a cd that may fail leaves the shell in is one the script file may run in, and what the
# file does there was not read. That is refused whatever the call names: the script file itself
# may be all that names the payload path.
STAY_WAY = ("Join each cd to the command after it by &&, so a script file runs only in the folder the cd names, "
            "or run the script files in calls of their own. A pushd, a popd and a cd - are followed the same way, "
            "and each folder one may leave the shell in counts.")
if MORE_STAYS[0]:
    targets.append(UNTOLD + "a command that runs more than %d script files after a cd that may fail" % FILES_MAX + "\t"
                   + "payload-write-gate.sh could not tell what all of them do: a cd that is not joined to the "
                     "next command by && leaves the shell where it was when it fails, and it reads at most %d "
                     "script files again from a folder such a cd leaves the shell in." % FILES_MAX + "\t" + STAY_WAY + "\t")
if STAY_UNREAD[0]:
    targets.append(UNTOLD + "a command that runs a script file after more folder changes than this gate follows" + "\t"
                   + "payload-write-gate.sh could not tell what the script file does in each folder the call may "
                     "stand in: a cd that is not joined to the next command by && leaves the shell where it was "
                     "when it fails, and it could not read the script file again from every folder that leaves." + "\t"
                   + STAY_WAY + "\t")

# A CALL THAT IS NOTHING BUT SYMBOLIC LINK COMMANDS (NOT_ALONE, above). Each command of it, cut at &&
# and at ;, is ln by its bare name or from /bin or /usr/bin, and is seen to make symbolic links
# (typed_link). cp -s and install -l s make symbolic links too and say the call holds more:
# install replaces a link standing to a folder where ln makes its link inside, and neither is
# needed to put a tool in a scratch folder. Each word of the call is written out: no value, no
# substitution, no pattern, no redirection, no home folder sign, no backslash, no caret, no equals
# sign in front of a word (zsh may read one as the path of a program), and no quote mark but a
# pair round a whole word. Each option of ln is a word of the letters the ln of a Mac takes with
# -s and still makes a symbolic link: F, f, h, i, n, v, w, and L and P, which change only a hard
# link. Any other option says the call holds more: one written in full or a letter that ln does
# not take (it makes nothing there, and another ln may read it another way), one that names a
# folder (-t) and one that keeps what stood at the last name under a second name (-b). Any other
# command, launcher or setting, and a reading that fails, say so too.
NOT_WRITTEN_OUT = re.compile(r"[$\x60(){}<>*?\[\]\\#|!~&^\n\r]")
LINK_PROGRAM = re.compile(r"(?:/usr/bin/|/bin/)?ln\Z")
LN_ALONE = re.compile(r"-[FLPfhinsvw]+\Z")
# The options of ln that make it replace what stands at its last name, where that is a folder
# or a link to one, in place of making its link inside.
LN_REPLACES = re.compile(r"-[A-Za-z]*[Fhn]")
def links_alone(text):
    """The link commands of a command as typed that is nothing but commands seen to make
    symbolic links, every word of them written out: for each, whether it may replace a folder
    standing at its last name, the name its links are made at or in ("." where it is given one
    name), and the texts they hold. None for any other command."""
    flat = text.strip(" \t\n").replace("&&", ";")
    if NOT_WRITTEN_OUT.search(flat):
        return None
    # The words are cut here at every blank, and the shell cuts at a space or a tab alone: any
    # other blank or control character would be part of a name there and a cut here.
    if any((c.isspace() or ord(c) < 32 or ord(c) == 127) and c not in " \t" for c in flat):
        return None
    found = []
    for part in flat.split(";"):
        words = []
        for w in part.split():
            if len(w) > 1 and w[0] in "\"\x27" and w[-1] == w[0]:
                w = w[1:-1]
            if not w or w.startswith("=") or "\"" in w or "\x27" in w:
                return None
            words.append(w)
        if not words:
            continue
        args = words[1:]
        if not LINK_PROGRAM.match(words[0]) or not typed_link("ln", args)[0]:
            return None
        names = [w for w in args if not w.startswith("-")]
        # A word with a dash in front after the first name is a name to one ln and an option to
        # another, and a text that ends in a slash has no name to be linked by.
        first = min([k for k, w in enumerate(args) if not w.startswith("-")] or [len(args)])
        if any(w.startswith("-") for w in args[first:]) or any(w.endswith("/") for w in names[:-1]):
            return None
        if not all(LN_ALONE.match(w) for w in args if w.startswith("-")):
            return None
        if len(names) == 1:
            if names[0].endswith("/"):
                return None
            names = names + ["."]
        if len(names) < 2:
            return None
        found.append((any(LN_REPLACES.match(w) for w in args), names[-1], names[:-1]))
    return found or None
if any(t.lstrip(MAYBE)[:1] in (TYPED, OWN) for t in targets):
    try:
        alone = links_alone(AS_TYPED)
    except Exception:
        alone = None
    READING_NOW[0] = "commands"
    if not alone:
        targets.append(NOT_ALONE)
    else:
        for k, (replaces, last, texts) in enumerate(alone):
            targets.append(LINKS + "\t".join([str(k), "1" if replaces else "0", last] + texts))
seen = []
for t in targets:
    if t not in seen:
        seen.append(t)
# First, one line of where each destination came from, for the last sentence
# of a refusal and its log alone, cut off by the shell before anything is judged. Then the
# destinations, exactly as they were printed before it.
def rows_for(reading):
    out, text = [], AS_TYPED
    for row in TEXT_KINDS:
        if reading in row["text_for"]:
            after = _blanked.get((row["kind"], text), text)
            if after != text:
                out.append(row["kind"])
            text = after
    return out
try:
    import json as _json
    sys.stdout.write(_json.dumps({"by": targets.by, "files": FILES_OPENED,
                                  "rows": {r: rows_for(r) for r in READINGS}, "library": LIBRARY[0]}) + "\n")
except Exception:
    sys.stdout.write("{}\n")
print("\n".join(seen))
'
    read_out="$(printf '%s' "$cmd" | GATE_CWD="$cwd" PS_SHELL_WORDS="$PS_SHELL_WORDS" PW_CALL_READING="$HOOK_DIR/lib/call-reading.py" python3 -B -c 'exec(compile(open(3, "rb").read(), "the reading of where a shell command writes", "exec"))' 3<<<"$WRITE_READING_PY" 2>/dev/null)" || { REFUSAL_READING="failed reading"; refuse_unread "payload-write-gate.sh read this command and then could not work out which files it writes: the reading of where a shell command writes failed partway, and @WATCHER@. A reading that failed is not one that found nothing, so the call is refused rather than allowed (claude-config#1900)."; }
    # Its first line is where each destination came from, for the refusal log alone; the
    # destinations are every line after it.
    cut_at "$read_out" $'\n'; GATE_ORIGINS="$CUT_HEAD"
    case "$read_out" in *$'\n'*) targets="$CUT_TAIL" ;; *) targets="" ;; esac
    # The last thing that line says is how the reading found lib/call-reading.py when it asked
    # for it: nothing where it never asked, ok, or why it could not be asked. An answer given
    # without it is said once to each session, and that record is dropped when the library answers again.
    case "$GATE_ORIGINS" in
      *'"library": "ok"}') library_stamp; [ -e "$LIBRARY_STAMP" ] && rm -f "$LIBRARY_STAMP" ;;
      *'"library": ""}') ;;
      *'"library": "'*) library_why="${GATE_ORIGINS##*\"library\": \"}"; library_said "${library_why%%\"*}" ;;
    esac
    ;;
  *) exit 0 ;;
esac

# WHERE EACH DESTINATION REALLY IS (claude-config#3537).
#
# Everything below judged a destination by its text, and three kinds of text reach a payload file
# with no part of them under payload/: the volume folder with a disk number and a file number
# (/.vol/<disk>/<file>, which macOS resolves to the file itself), a symbolic link that lives
# elsewhere, and a hard link, a second name for the same file. So does the folder name in another
# letter case on a volume that does not tell case apart. Resolving the text the usual way leaves
# the first and the last exactly as written.
#
# So the system is asked: the destination is opened for nothing but its path (O_EVTONLY, which
# reads and writes nothing) and the kernel names the file it holds (fcntl F_GETPATH). That sees
# through the numbers, every link on the way, and the letter case. A destination not made yet is
# its nearest folder that exists, asked the same way, plus the rest; a link to a file not made yet
# is followed by hand. On a system without that call the links are followed by the usual resolving.
#
# Each destination is STILL judged by its text below, exactly as before, and its real path is
# judged as well, so this step can only add a refusal (L42). A real path is passed on only when it
# holds a folder named payload, the one thing the judging below can refuse, so a write anywhere
# else costs it nothing.
#
# Two answers are refused in their own words, while a watcher could revert the write and no hold
# covers this session: a real path that COULD NOT BE READ (links that never end, a folder this
# account may not look into, a numbered path it may not open), and a file with MORE THAN ONE NAME,
# since the kernel names only one of them and where the others are cannot be read. Neither is let
# through for want of an answer. A device, a pipe or a socket is none of these and is left to its
# text.
#
# Run only when there is something to resolve: never for a command that writes nothing, nor for
# one whose only destinations are the devices every command writes to, and never once it is
# settled that no watcher is live.
real_path_wanted(){
  local line
  while IFS= read -r line; do
    case "$line" in
      ""|"?"*|$'\x04'*|/dev/null|/dev/stdout|/dev/stderr|/dev/tty|/dev/fd/[0-9]*) ;;
      *) return 0 ;;
    esac
  done <<WANTED
$targets
WANTED
  return 1
}
refuse_real_step(){
  sc_hold_covers "$sid" && return 0
  REFUSAL_READING="real path"
  local what="a write whose destination this gate could not read" about="payload-write-gate.sh could not read where this call's destinations really are: the step that asks the system for the real path of each one failed before it answered, so whether one of them is a file under a development checkout's payload/ by another name is unknown. A reading that failed is not one that found nothing, so the call is refused rather than allowed (claude-config#3537)."
  watcher_seen || refuse_watcher_unread "$what" "$about"
  others_note "the second way below"
  cat >&2 <<MSG
claude-sync: REFUSED $what.

$about A watch daemon is live on this Mac running from another clone. It mirrors ~/.claude up over payload/ and pushes, so an edit made to a development checkout's payload/ is overwritten by it, silently.

${OTHERS_NOTE}Two ways on:

  1. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  2. Take a hold first, then run this again:

     claude-sync hold 120 "why you are editing the checkout"
MSG
  exit 2
}
if real_path_wanted && sc_watcher_possible; then
  targets="$(printf '%s\n' "$targets" | GATE_CWD="$cwd" python3 -B -S -c '
import errno, fcntl, glob, os, re, stat, sys, unicodedata

sys.stdout.reconfigure(errors="replace")
cwd = os.environ.get("GATE_CWD") or os.getcwd()
ASK =sys.platform == "darwin"
F_GETPATH = getattr(fcntl, "F_GETPATH", 50)
O_EVTONLY = getattr(os, "O_EVTONLY", 0x8000)
UNREAD, NAMES, MAYBE, UNTOLD, TEXT, OWN, TYPED, NOT_ALONE, LINKS = "\x01", "\x02", "\x03", "\x04", "\x05", "\x07", "\x08", "\x0b", "\x0c"
# A DESTINATION WRITTEN AS A PATTERN (claude-config#3689). rm pay*/hooks/x.sh names no payload
# folder and removes a payload file: the shell writes the pattern out as the files it matches, and
# the text judged here was the pattern. So a destination holding a pattern is written out the same
# way, as the files it matches at this moment and each word of a list in braces, and every one is
# judged as that file typed directly is. Held to a count: at most GLOB_MAX files are read from one
# pattern, and a pattern that expands to more, or holds ** and may reach any folder below, is one
# this gate could not tell, refused in its own words where its fixed part is in a checkout at risk.
GLOB_MAX = 512

def spelled(a):
    """a with each list in braces written out, or None past GLOB_MAX of them."""
    done, todo = [], [a]
    while todo:
        s = todo.pop()
        m = re.search(r"\{([^{}]*,[^{}]*)\}", s)
        if m is None:
            done.append(s)
        else:
            todo += [s[:m.start()] + alt + s[m.end():] for alt in m.group(1).split(",")]
        if len(done) + len(todo) > GLOB_MAX + 1:
            return None
    return done

def expanded(a):
    """(the files the pattern a matches at this moment, whether there are more than can be read)."""
    names = spelled(a)
    if names is None:
        return [], True
    found = []
    for n in names:
        if any(c in n for c in "*?["):
            try:
                for g in glob.iglob(n):
                    found.append(g)
                    if len(found) > GLOB_MAX:
                        return found, True
            except Exception:
                return found, True
        elif n != a:
            found.append(n)
            if len(found) > GLOB_MAX:
                return found, True
    return found, False

class Unread(Exception):
    pass

def asked(p):
    """The path the kernel gives for what p names, which exists."""
    if not ASK:
        return os.path.realpath(p)
    fd = os.open(p, O_EVTONLY | os.O_NONBLOCK)
    try:
        return os.fsdecode(fcntl.fcntl(fd, F_GETPATH, b"\0" * 1024).split(b"\0", 1)[0])
    finally:
        os.close(fd)

def real(p, depth=0):
    """(the real path of p, its stat or None when nothing is there yet), or (None, None) for a
    device, pipe or socket. Raises Unread with the reason when it cannot be read."""
    if depth > 40:
        raise Unread("its links never end")
    try:
        st = os.stat(p)
    except (FileNotFoundError, NotADirectoryError):
        st = None
    except OSError as e:
        # A name longer than any file can have names nothing, as text read for a redirect often
        # does: that is a settled answer, and its folder is asked instead.
        if e.errno != errno.ENAMETOOLONG:
            raise Unread(e.strerror or "it could not be looked at")
        st = None
    why = None
    if st is not None:
        if not (stat.S_ISREG(st.st_mode) or stat.S_ISDIR(st.st_mode)):
            return None, None
        try:
            return asked(p), st
        except OSError as e:
            why = e.strerror or "it could not be opened"
    # Nothing there yet, or something this account may not open: its folder, plus its name.
    p = p.rstrip("/") or "/"
    if p == "/":
        return "/", st
    head, leaf = os.path.split(p)
    try:
        lst = os.lstat(p)
    except (FileNotFoundError, NotADirectoryError):
        lst = None
    except OSError as e:
        if e.errno != errno.ENAMETOOLONG:
            raise Unread(e.strerror or "it could not be looked at")
        lst = None
    if lst is not None and stat.S_ISLNK(lst.st_mode):
        try:
            to = os.readlink(p)
        except OSError as e:
            raise Unread(e.strerror or "its link could not be read")
        parent, _ = real(head, depth + 1)
        if parent is None:
            return None, None
        return real(os.path.join(parent, to), depth + 1)
    parent, _ = real(head, depth + 1)
    if parent is None:
        return None, None
    out = os.path.normpath(os.path.join(parent, leaf))
    # A numbered path that exists and could not be opened has no folder to go by.
    if st is not None and (out == "/.vol" or out.startswith("/.vol/")):
        raise Unread(why or "it could not be opened")
    return out, st

out = []

def replaced_link(a):
    """Whether a link stands at a itself: what a forced symbolic link made at a replaces."""
    try:
        return stat.S_ISLNK(os.lstat(a).st_mode)
    except OSError:
        return False

# THE NAMES OF A FILE A SYMBOLIC LINK POINTS AT (claude-config#5433). A link to a file is one more
# way to write it. So the text of a link a command typed directly makes (TYPED) is let off the
# count of names only where every name of the file is read: the
# folder the file is in holds as many entries that are that file as the file has names. Then none
# of its names is anywhere else, and that folder is judged by where it is. A system tool has all
# of its names beside it. A second name of a payload file does not, and neither does any file one
# of whose names this step did not find, which is refused as a file with more than one name is.
# At most FOLDER_MAX entries are read.
FOLDER_MAX = 4096

def names_all_here(r, st):
    """Whether every name of the file at the real path r is an entry of the folder r is in."""
    found = 0
    try:
        with os.scandir(os.path.dirname(r) or "/") as entries:
            for n, e in enumerate(entries):
                if n >= FOLDER_MAX:
                    return False
                try:
                    s = e.stat(follow_symlinks=False)
                except OSError:
                    continue
                if s.st_ino == st.st_ino and s.st_dev == st.st_dev and stat.S_ISREG(s.st_mode):
                    found += 1
    except OSError:
        return False
    return found == st.st_nlink

# Whether a link of this call may be let off the count at all: never where the call holds more
# than link commands (NOT_ALONE), or where its links and their texts are not placed apart.
SPARED = [True]

def judge(a, line, written=True):
    """Add what the destination a really is to out: its real path when that is under a payload
    folder, or that it could not be read, or that it is a file with more than one name. The last
    is asked of a file that is written. It is not asked of the text a symbolic link of a script
    file holds (False). Of the text of a link a command typed directly makes (TYPED), and of the
    file a link points at when that link stands where such a link is made (OWN), it is asked
    unless every name of the file is read (names_all_here). Neither is let off where the call
    holds more than link commands."""
    try:
        r, st = real(a)
    except Unread as e:
        # For a word that only may be a path too: a script that writes may be writing there, and
        # a word that names nothing never ends here, since nothing being there is an answer.
        out.append(UNREAD + a + "\t" + str(e))
        return
    except Exception as e:
        # Anything else that stops one destination being read is that destination unread, never
        # the whole step and never an answer.
        out.append(UNREAD + a + "\t" + (type(e).__name__ if not isinstance(e, RecursionError) else "its links never end"))
        return
    if r is None:
        return
    if "/payload/" in r + "/" and r != line:
        out.append(r)
    if st is not None and stat.S_ISREG(st.st_mode) and st.st_nlink > 1:
        if written is False:
            unasked = True
        elif written == OWN:
            unasked = SPARED[0] and replaced_link(a) and names_all_here(r, st)
        elif written == TYPED:
            unasked = SPARED[0] and names_all_here(r, st)
        else:
            unasked = False
        if not unasked:
            out.append(NAMES + a + "\t" + str(st.st_nlink))

def spread(a, line, written):
    """Judge a destination written as a pattern: each file it matches at this moment is judged as
    that file typed directly is."""
    if not any(c in a for c in "*?[{"):
        return
    found, more = expanded(a)
    if more or "**" in a:
        d = re.split(r"[*?\[{]", a, 1)[0].rsplit("/", 1)[0] or "/"
        while d != "/" and not os.path.isdir(d):
            d = os.path.dirname(d) or "/"
        why = "expands to more than %d files" % GLOB_MAX if more else "holds ** and may reach any folder below"
        out.append(UNTOLD + "a write to the pattern %s, which %s" % (a, why) + "\t"
                   + "payload-write-gate.sh could not tell where everything that pattern stands for really is: it reads "
                     "at most %d of the files a pattern expands to, and none below a **." % GLOB_MAX + "\t" + d)
    if not more:
        for g in found:
            judge(g, line, written)

# WHERE THE LINKS OF A CALL OF LINK COMMANDS ALONE ARE MADE (LINKS). A link one command makes can
# turn the folder another command makes its link in into another folder: ln -s <checkout> aa,
# then a link at aa/payload/hooks/x. Comparing how the two paths are spelled misses two dots,
# another letter case and a folder reached by a link standing already. So each link is placed
# by what is on disk when the call is read. The folder it is made in is there (a link made in
# a folder that is not there yet is never let off), and its place is the real path of that
# folder plus its name: the last name of its command, or the name of each file linked to where
# the last name is a folder. That last name is itself a place of the command where a link stands
# there, whatever the options (which options make a program replace such a link is not left to
# this reading), and where ln is given an option that replaces a folder. No place of one command
# is a place of another, or a place looked at on the way to the folder another makes its link
# in, and no link made inside a folder is at a place on the way to that folder. Then no link of
# the call changes where another is made, and each is judged where it is read to be.
# The text of a link is read the same way. A text that leads through a link the call itself
# makes is not on disk when it is read here, so asking where it really is says nothing: aa made
# as a link to a folder, then a link whose text is aa/<a second name of a payload file>. So
# every place looked at on the way a text leads, read from the folder its link is in, is kept
# as a place is, and none of them is a place a link of the call is made at. Then each text
# leads after the call where it leads when it is read. A call that fails any of this has no
# link let off. Letter case is folded before places are compared, which on a volume that tells
# case apart only refuses more.
def folded(p):
    return unicodedata.normalize("NFD", unicodedata.normalize("NFD", p).casefold())

# The most links one walk follows, counted over the whole path and every link inside a link.
# Links can each hold the one before twice (a1 a link to a0/../a0, a2 to a1/../a1), and the
# links to follow then double with each one, so a bound on how deep links nest does not end
# the walk. The count is a limit set here, not measured: past it the path is one the walk
# does not place.
LINKS_MAX = 40

def trail(p, looked, left=None):
    """The real path of the folder p. Every place looked at on the way is added to looked, as
    the real path of the folder it is in plus its name, folded. Each folder on the way is given
    by the path the kernel gives for it, so a folder named by its numbers (/.vol) or by another
    path to the same volume is the place it is under any other spelling. Raises Unread once
    one walk has followed more than LINKS_MAX links in all."""
    left = [LINKS_MAX] if left is None else left
    cur = "/"
    for part in p.split("/"):
        if part in ("", "."):
            continue
        if part == "..":
            cur = os.path.dirname(cur)
            continue
        here = os.path.join(cur, part)
        looked.add(folded(here))
        try:
            to = os.readlink(here)
        except OSError:
            try:
                cur = asked(here) if os.path.isdir(here) else here
            except OSError:
                cur = here
            if not cur.startswith("/"):
                cur = here
            continue
        left[0] -= 1
        if left[0] < 0:
            raise Unread("its links never end")
        cur = trail(os.path.join(cur, to), looked, left)
    return cur

def link_row(row):
    """One LINKS line as: the texts, the path of the last name, whether a folder stands there,
    the folder the links are made in, and whether the last name may itself be replaced by a
    link (a link stands there, or ln is given an option that replaces a folder)."""
    f = row.split("\t")
    last = f[2]
    d = (last if last.startswith("/") else os.path.join(cwd, last)).rstrip("/") or "/"
    inside = os.path.isdir(d)
    replaced = inside and last != "." and (f[1] == "1" or os.path.islink(d))
    return f[3:], d, inside, d if inside else os.path.dirname(d), replaced

def placed_apart(rows):
    """Whether every link of a call of link commands alone is made where this step reads it to
    be, and every text leads where it is read to lead, whatever the links of the call do. Also
    False where a link lands on a file with several names that is not let off as a link
    standing there is. Each place under a payload folder, and the real path of what stands at
    a place when that is under one, is added to out as it is read."""
    made, looked, led = [], [], []
    for row in rows:
        texts, d, inside, folder, replaced = link_row(row)
        if not texts or not os.path.isdir(folder):
            return False
        seen = set()
        at = trail(folder, seen)
        if not inside:
            # A link standing at the last name that points at nothing is no folder now, and is
            # one once another link of the call makes what it points at: the way it leads is
            # looked at too.
            trail(d, seen)
        names = [os.path.basename(t.rstrip("/")) for t in texts] if inside else [os.path.basename(d)]
        if any(n in ("", ".", "..") for n in names):
            return False
        spots = [os.path.join(at, n) for n in names]
        # One command given several texts makes its links one after another, so a link of it
        # made on the way to its own folder moves where the next is made.
        if inside and set(folded(p) for p in spots) & seen:
            return False
        # A text that is not a whole path is read from the folder its link is in.
        folders = [at]
        if replaced:
            if os.path.basename(d) in ("", ".", ".."):
                return False
            up = trail(os.path.dirname(d), set())
            spots.append(os.path.join(up, os.path.basename(d)))
            folders.append(up)
        # A link replaces what stands at its place, a link standing there included, and that is
        # written in the folder the place is in wherever the link standing there points. So a
        # place under a payload folder is given on as a file written.
        for p in spots:
            if "/payload/" in folded(p) + "/":
                out.append(p)
        # What stands at each place is judged as the first step judges the path a link is made
        # at, which that step reads only where the link is named whole and may place by how
        # its folder is written: a real path under a payload folder is given on, and a file
        # with several names is let off only where a link to it stands there.
        for p in spots:
            r, st = real(p)
            if r is not None and "/payload/" in r + "/":
                out.append(r)
            if (st is not None and stat.S_ISREG(st.st_mode) and st.st_nlink > 1
                    and not (replaced_link(p) and names_all_here(r, st))):
                return False
        way = set()
        for t in texts:
            for start in folders:
                trail(os.path.join(start, t), way)
        made.append(set(folded(p) for p in spots))
        looked.append(seen)
        led.append(way)
    for i, places in enumerate(made):
        for j in range(len(made)):
            if i != j and places & (made[j] | looked[j]):
                return False
        if any(places & way for way in led):
            return False
    return bool(made)

# WHERE THE TEXT OF A LINK IS READ FROM. A text that is not a whole path is read from the folder
# its link is in. The first step places it by how that folder is written, which is another
# folder where two dots follow a standing link: ln -s hard.md tosub/../q makes q in the folder
# above the one tosub leads to, and hard.md is read there. So each text of a call of link
# commands alone is judged once more, from the folder its link is made in as the system gives
# it, and from the folder of a last name the command may replace. Where the system gives no
# path for the folder the text is joined to it as written, two dots kept, and the system
# resolves those the same way when the joined path is asked about.
def texts_where_read(rows):
    """Each text of the link commands of rows as the path it is read at."""
    found = []
    for row in rows:
        texts, d, inside, folder, replaced = link_row(row)
        for start in [folder] + ([os.path.dirname(d)] if replaced else []):
            try:
                start = real(start)[0] or start
            except Exception:
                pass
            found += [os.path.join(start, t) for t in texts]
    return found

lines = [x for x in sys.stdin.buffer.read().decode("utf-8", "replace").split("\n") if x]
link_rows = [x[1:] for x in lines if x.startswith(LINKS)]
try:
    SPARED[0] = NOT_ALONE not in lines and placed_apart(link_rows)
except Exception:
    SPARED[0] = False
for line in lines:
    if line == NOT_ALONE or line.startswith(LINKS):
        continue
    maybe = line.startswith(MAYBE)
    t = line[1:] if maybe else line
    # Text a symbolic link holds is passed on as the path it names, to be judged by its words as
    # any path is, and its real path is asked for all but the count of its names. So is the path
    # a symbolic link is made at, whose count of names is asked of what stands at the path itself.
    written = True
    if t[:1] in (TEXT, OWN, TYPED):
        written = False if t[:1] == TEXT else t[:1]
        t = t[1:]
        line = MAYBE + t if maybe else t
    if not maybe:
        out.append(line)
    if line.startswith("?") or line.startswith("/dev/") or line.startswith(UNTOLD):
        continue
    a = t if t.startswith("/") else os.path.join(cwd, t)
    judge(a, line, written)
    if not maybe:
        spread(a, line, written)
for a in texts_where_read(link_rows):
    judge(a, MAYBE + a, TYPED)
seen = []
for t in out:
    if t not in seen:
        seen.append(t)
print("\n".join(seen))
' 2>/dev/null)" || refuse_real_step
fi

# Which clone each target is in, and whether that clone is at risk. Asked per target, because one
# command can name paths in two checkouts.
refuse_root=""
refuse_path=""
refuse_unplaced=""
refuse_real=""
refuse_untold=""
while IFS= read -r t; do
  [ -n "$t" ] || continue
  # The line as the reading printed it: the loop leaves on the first refusal, so after it this is
  # the destination that refused, for the refusal log.
  refusing_line="$t"
  case "$t" in
    # A part of the command this gate could not tell the writes of (claude-config#3689): a command
    # string an inline script puts together as it runs, a script file it could not read, a pattern
    # with more files than it reads. Its three fields are what is refused, why it could not be
    # told, and for a pattern the folder its fixed part is in. Refused on the terms a path that
    # cannot be placed is, and for a pattern only where that folder is in a checkout at risk.
    $'\x04'*)
      sc_watcher_possible || continue
      sc_hold_covers "$sid" && continue
      untold_dir="${t##*$'\t'}"
      if [ -n "$untold_dir" ]; then
        root="$(sc_clone_root_of "$untold_dir")" || continue
        [ -n "$root" ] || continue
        sc_is_this_clone "$root" "$SC_WATCHER_CMD" && continue
        sc_is_own_worktree "$root" && continue
        sc_is_plain_copy "$root" && continue
      fi
      refuse_untold="${t#?}"; break ;;
    # A path only the shell can work out, whose words name payload/ (claude-config#2128). Which
    # checkout it lands in cannot be read, so it is judged as the payload write it may be: refused
    # while a watcher could revert it, unless this session holds the watcher off. Never let through
    # for want of a place to judge it, which is what every such path was before.
    "?"*)
      sc_watcher_possible || continue
      sc_hold_covers "$sid" && continue
      refuse_unplaced="${t#?}"; break ;;
    # A destination whose real path could not be read, or a file with more than one name
    # (claude-config#3537): where it lands is unknown, so it is refused on the same terms.
    $'\x01'*|$'\x02'*)
      sc_watcher_possible || continue
      sc_hold_covers "$sid" && continue
      refuse_real="$t"; break ;;
    # A word that only may be a path, left unresolved because the watcher went between two
    # readings of it: with no watcher nothing below would refuse it either.
    # So is a word kept from the rest of a call that makes a link, which is only ever asked where
    # it really is.
    $'\x03'*|$'\x0b'*|$'\x0c'*) continue ;;
    # The text a symbolic link holds, and the path one is made at, left marked for the same
    # reason: judged by their words.
    $'\x05'*|$'\x07'*|$'\x08'*) t="${t#?}" ;;
    /*) ;;
    *)  t="$cwd/$t" ;;
  esac
  # Judged from the nearest directory that exists: one a command is about to make (mkdir -p, a copy
  # into a new folder) cannot be entered, and was skipped unjudged when this read only the target's
  # own directory (claude-config#2128).
  nearest_dir "$(dirname "$t")"; d="$NEAREST"
  root="$(sc_clone_root_of "$d")" || continue
  [ -n "$root" ] || continue
  # Only payload/ is mirrored. An edit to claude-sync itself, or to tests/, is this checkout's own
  # work and the daemon never touches it. The part of the path below that directory is kept, so a
  # target that IS payload/, or a folder in it not made yet, is still read as under payload/.
  # ${t#"$d"} reads the same, but where d does not start t it takes time growing with the square of
  # the length of t (cut_at), and dirname gives up on a path longer than the system takes, leaving d
  # as the folder the gate runs in.
  below="$t"; [ "${t:0:${#d}}" = "$d" ] && below="${t:${#d}}"
  case "$(cd "$d" 2>/dev/null && pwd -P)$below/" in "$root/payload/"*) ;; *) continue ;; esac
  # The reading that refuses is the LAST one made: the loop leaves on the first refusal, so what
  # the refusal below says of the watcher is this target's (claude-config#3547).
  sc_watcher_possible || continue                  # settled that no watcher is live: nothing can revert anything
  sc_is_this_clone "$root" "$SC_WATCHER_CMD" && continue   # a watcher seen running from HERE: this is its source
  sc_is_own_worktree "$root" && continue          # a linked worktree on its own branch (#800)
  sc_is_plain_copy "$root" && continue            # a copy with no repository around it (#2705)
  sc_hold_covers "$sid" && continue                # held off by THIS session, or a terminal (#1886)
  refuse_root="$root"; refuse_path="$t"; break
done <<TARGETS
$targets
TARGETS

# BEFORE a Bash call it let through: a note of what each at risk payload/ holds, for the check after
# it to compare against (claude-config#647). Taken only in the state that loses work, a live watcher
# from another clone, or one that could not be read and so has no clone passed as its source
# (claude-config#3547), and no hold covering this session (the same question the refusal asks, so a
# call let through on another session's hold still has its note, claude-config#1886), and only for
# the checkouts this command could reach: the one it runs in, and any its words name. Two finds
# over a few hundred files, never one process per file.
note_payload_before(){
  local roots="" dir root
  [ "$tool" = "Bash" ] && [ "$use_id" != "-" ] || return 0
  # Taken for a watcher that could not be read as for a live one, with no clone passed as its
  # source, so the check after the call still has its note (claude-config#3547).
  sc_watcher_possible || return 0
  sc_hold_covers "$sid" && return 0
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    root="$(sc_clone_root_of "$dir" 2>/dev/null)" || continue
    [ -n "$root" ] || continue
    sc_is_this_clone "$root" "$SC_WATCHER_CMD" && continue
    sc_is_own_worktree "$root" && continue    # nothing mirrors into it, so nothing to report (#800)
    sc_is_plain_copy "$root" && continue      # nor into a copy with no repository (#2705)
    case "
$roots
" in *"
$root
"*) continue ;; esac
    roots="${roots:+$roots
}$root"
  done <<DIRS
$cwd
$(printf '%s\n' "$targets" | sed -n 's#/[^/]*$##p')
$(printf '%s' "$cmd" | grep -oE "/[^[:space:]\"']*/payload/" | sed 's#/payload/$##' | LC_ALL=C sort -u)
DIRS
  [ -n "$roots" ] || return 0
  mkdir -p "$STATE_DIR" 2>/dev/null || return 0
  # A call another gate refused never reaches the check after it, so its note is left behind. One
  # find clears every such note older than a day, so the directory cannot grow with refusals. Not
  # sooner: a note is needed until its own call ends, and the longest call in a week of this Mac's
  # transcripts (2026-11-19) returned 258 minutes after it was issued, waiting on a prompt
  # (claude-config#3253). A shorter window would drop that note and its check with it (L174).
  find "$STATE_DIR" -type f -mmin +1440 -delete 2>/dev/null
  # The roots file is written FIRST: its time is what "changed since" is measured from.
  printf '%s\n' "$roots" > "$STATE_DIR/$state_key.roots" || return 0
  printf '%s\n' "$roots" | while IFS= read -r root; do
    find "$root/payload" -type f 2>/dev/null
  done | LC_ALL=C sort > "$STATE_DIR/$state_key.list"
  note_worktrees_before
  return 0
}

# A LINKED worktree's uncommitted payload files, noted before the call, so that the check after it
# can tell a worktree the command removed whole from edits at risk (claude-config#3165). On
# 2026-11-17 a git worktree remove of a detached worktree of main was reported as 1398 files changed
# under payload/, with a 120 minute hold advised before anything else, when every one was a
# committed file ceasing to exist with its worktree. A folder that is gone holds nothing for the
# daemon to revert, but a file in it that was never committed is lost, and only a note taken BEFORE
# the call can say which those were. So for each linked worktree among the roots, one line in .wt
# naming it, and every file git status lists under its payload/ in .dirty: modified, staged or
# untracked. Ignored files are left out, by the repository's own rules of what is not its work
# (bytecode caches, .DS_Store, a Mac's own *.local.json the sync never carries). A worktree git
# cannot answer for gets no .wt line, so its files are judged after the call exactly as before (L42).
# The primary checkout is never noted here: only a linked worktree is ever read as removed whole.
note_worktrees_before(){
  local root top line skip=""
  : > "$STATE_DIR/$state_key.wt" || return 0
  : > "$STATE_DIR/$state_key.dirty" || return 0
  printf '%s\n' "$roots" | while IFS= read -r root; do
    [ -n "$root" ] || continue
    sc_is_linked_worktree "$root" || continue
    top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" || continue
    [ "$(cd "$top" 2>/dev/null && pwd -P)" = "$root" ] || continue
    # -z, so no path comes back quoted; a rename or copy carries its old path as one more field,
    # skipped. Into a file first, so a git that fails is seen by its exit code.
    git -C "$root" status --porcelain=v1 -z --untracked-files=all --ignored=no -- payload \
      > "$STATE_DIR/$state_key.st" 2>/dev/null || continue
    tr '\0' '\n' < "$STATE_DIR/$state_key.st" | while IFS= read -r line; do
      if [ -n "$skip" ]; then skip=""; continue; fi
      case "$line" in [RC]?\ *|?[RC]\ *) skip=1 ;; esac
      [ "${#line}" -gt 3 ] && printf '%s/%s\n' "$root" "${line:3}"
    done >> "$STATE_DIR/$state_key.dirty"
    printf '%s\n' "$root" >> "$STATE_DIR/$state_key.wt"
  done
  rm -f "$STATE_DIR/$state_key.st"
  return 0
}

if [ -n "$refuse_real" ]; then
  real_body="${refuse_real#?}"
  cut_at "$real_body" $'\t'; real_dest="$CUT_HEAD"; real_detail="$CUT_TAIL"
  case "$refuse_real" in
    $'\x01'*)
      real_what="a write to $real_dest: this gate could not read where it really is"
      real_about="The system was asked for the real path of that destination and gave none ($real_detail), so whether it is a file under a development checkout's payload/ by another name (a link, or a path by disk and file number) is unknown. A destination that cannot be read is judged as the payload write it may be, never let through (claude-config#3537)." ;;
    *)
      real_what="a write to $real_dest, a file with more than one name"
      real_about="That file has $real_detail names (hard links) and the system gives only the one written here, so whether another of them is under a development checkout's payload/ cannot be read. A write through one name changes the file under all of them, so it is judged as the payload write it may be, never let through (claude-config#3537)." ;;
  esac
  watcher_seen || refuse_watcher_unread "$real_what" "$real_about"
  others_note "the second way below"
  cat >&2 <<MSG
claude-sync: REFUSED $real_what.

$real_about A watch daemon is live on this Mac running from another clone. It mirrors ~/.claude up over payload/ and pushes, so an edit made to a development checkout's payload/ is overwritten by it, silently.

${OTHERS_NOTE}Two ways on:

  1. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  2. Take a hold first, then run this again:

     claude-sync hold 120 "why you are editing the checkout"
MSG
  exit 2
fi

if [ -n "$refuse_untold" ]; then
  cut_at "$refuse_untold" $'\t'; untold_what="$CUT_HEAD"
  cut_at "$CUT_TAIL" $'\t'; untold_about="$CUT_HEAD"; untold_way="$CUT_TAIL"
  # A fourth field is what to do instead, written by the reading that could not tell
  # (claude-config#3947); with three, the last is a folder or empty and the way is the usual one.
  case "$untold_way" in
    *$'\t'*) cut_at "$untold_way" $'\t'; untold_way="$CUT_HEAD" ;;
    *) untold_way="Run the command directly, where this gate can read it: the copy, move, redirect, remove or link itself as a shell command, with its paths written out in full." ;;
  esac
  watcher_seen || refuse_watcher_unread "$untold_what" "$untold_about What this gate cannot tell is judged as the payload write it may be, never let through (claude-config#3689). $untold_way"
  others_note "the third way below"
  cat >&2 <<MSG
claude-sync: REFUSED $untold_what.

$untold_about A watch daemon is live on this Mac running from another clone. It mirrors ~/.claude up over payload/ and pushes, so an edit made to a development checkout's payload/ is overwritten by it, silently. What this gate cannot tell is judged as the payload write it may be, never let through (claude-config#3689).

${OTHERS_NOTE}Three ways on:

  1. $untold_way
  2. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  3. Take a hold first, then run this again:

     claude-sync hold 120 "why you are editing the checkout"
MSG
  exit 2
fi

if [ -n "$refuse_unplaced" ]; then
  watcher_seen || refuse_watcher_unread "a write to $refuse_unplaced, a path only the shell can work out" "Its words name payload/, but they hold a value this gate cannot read (a variable, a command's output, or a cd to one of those), so which checkout it lands in is unknown. A path that cannot be placed is judged as the payload write it may be, never let through (claude-config#2128). Writing the path out in full lets it be judged where it really lands."
  others_note "the third way below"
  cat >&2 <<MSG
claude-sync: REFUSED a write to $refuse_unplaced, a path only the shell can work out.

Its words name payload/, but they hold a value this gate cannot read (a variable, a command's output, or a cd to one of those), so which checkout it lands in is unknown, and a watch daemon is live on this Mac running from another clone. That daemon mirrors ~/.claude up over payload/ and pushes, so an edit made to a development checkout's payload/ is overwritten by it, silently. A path that cannot be placed is judged as the payload write it may be, never let through (claude-config#2128).

${OTHERS_NOTE}Three ways on:

  1. Write the path out in full, so it can be judged where it really lands.
  2. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  3. Take a hold first, then edit here:

     claude-sync hold 120 "why you are editing the checkout"
MSG
  exit 2
fi

if [ -z "$refuse_root" ]; then
  note_payload_before
  exit 0
fi

watcher_seen || refuse_watcher_unread "a write to $refuse_path" "This is a development checkout at $refuse_root."
others_note "the second way below"
cat >&2 <<MSG
claude-sync: REFUSED a write to $refuse_path.

This is a development checkout at $refuse_root, and a watch daemon is live on this Mac running from another clone. That daemon mirrors ~/.claude up over payload/ and pushes, so an edit made to payload/ here is not merged with the config, it is overwritten by it, silently and with no conflict to notice. On 2026-09-03 it reverted 84 files of a day's work in one commit and deleted a file that existed only in the repo.

${OTHERS_NOTE}Two ways on, and the first needs nothing:

  1. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  2. Take a hold first, then edit here:

     claude-sync hold 120 "why you are editing the checkout"

A hold expires. When it does, make ~/.claude match what is in the checkout, or the next send reverts it again.
MSG
exit 2
