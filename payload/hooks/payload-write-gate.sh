#!/usr/bin/env bash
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
# Four routes more are read, each only ever adding a refusal (claude-config#3872). A find that
# deletes, or that runs a command, names its files only by the folders it searches, so it is judged
# as that remove or that command on each folder, also when xargs runs the find. A cd the shell may
# never make (one a list or an if makes conditional, one to a folder that is not there, or one
# written in a form the shell itself refuses) leaves the next command where the shell already was,
# so a command after one is judged in every folder it may run in; where there are more such ways
# than are followed, the command is refused in a checkout at risk. A patch typed into the command
# writes the files it names, in its +++ and --- lines and in its headers, so those names are read,
# and a typed patch whose names cannot be read is refused. And pushd, popd and chdir move the shell
# as cd does, so one more reading follows them. The readings that were there go on following cd
# alone: what they refuse rests on it, and following the others in them would let some of that
# through.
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

# WORDS THIS GATE COULD NOT WRITE. Each message below is a here document, which bash writes to a
# temporary file before the cat that prints it starts. With no room for that file the cat never
# runs, and all that is said is bash's own line about the file. printf is part of the shell and
# writes to the stream itself, so the first line of the message is still said, with why the rest
# is not.
unwritten(){ # unwritten <the first line of the message that could not be written>
  printf '%s\n' "$1" "" "The rest of what payload-write-gate.sh had to say could not be written: bash writes it through a temporary file and could not make one, for the reason in its own line above (a disk with no room left does this). What this gate decided stands all the same. Make room on the disk, then run the command again to read the whole of it." >&2
}

# A LIST THIS GATE WALKS IS TAKEN APART IN THE SHELL, NEVER FED THROUGH A HERE DOCUMENT
# (claude-config#3872). With no room for a here document's temporary file bash skips the loop it
# feeds, whole, and goes on: nothing in the list is judged, and the hook ends by allowing the call
# with bash's own line the only word of it. So each loop below over a list held in a variable
# starts a walk with list_from, asks list_next for its lines and ends when none is left. That
# needs no file and no other process, and it runs in this shell, so what a loop sets is still set
# after it. An empty line is walked as it was; only the empty line a here document added after a
# list's last one is not, and every loop passed over that one.
#
# The list is split into its lines once, on its newlines and on nothing else: globbing is off
# while it is split, so a pattern in a line is not matched against files, and a space is a
# character of the line it stands in. That costs about what a loop that reads the list costs.
# Splitting drops an empty line, so a list that holds one is cut line by line instead (list_cut),
# each line off a small block: to cut the first line off a string bash reads the whole string, so
# blocks of 2,048 characters are cut off a part of 65,536 and parts off the list. The cut reads a
# block again for every line, which is why no other list is walked by it.
#
# ONE WALK AT A TIME: the walk's variables are its own, so a loop inside a loop that walks by
# list_next must not walk by it too.
list_from(){ # list_from <list>: start a walk of its lines
  LIST_LINES=(); LIST_COUNT=0; LIST_AT=0
  case "$1" in
    "") return 0 ;;
    $'\n'*|*$'\n\n'*) list_cut "$1"; return 0 ;;
  esac
  local IFS=$'\n'
  case "$-" in
    *f*) LIST_LINES=($1) ;;
    *) set -f; LIST_LINES=($1); set +f ;;
  esac
  LIST_COUNT=${#LIST_LINES[@]}
}
list_cut(){ # list_cut <list>: its lines into LIST_LINES, an empty one where one stands
  local rest="$1" part="" block="" line
  while :; do
    case "$block" in
      *$'\n'*)
        line="${block%%$'\n'*}"; block="${block:$((${#line} + 1))}"
        LIST_LINES[LIST_COUNT]="$line"; LIST_COUNT=$((LIST_COUNT + 1)); continue ;;
    esac
    if [ -z "$part" ]; then
      if [ -z "$rest" ]; then
        [ -n "$block" ] || return 0
        LIST_LINES[LIST_COUNT]="$block"; LIST_COUNT=$((LIST_COUNT + 1)); return 0
      fi
      part="${rest:0:65536}"; rest="${rest:65536}"
    fi
    block="$block${part:0:2048}"; part="${part:2048}"
  done
}
# A line is dropped once it is handed back: the bash macOS ships finds a line by its number by
# counting from the first one it still holds, so a list kept whole costs more the further down it
# a walk is.
list_next(){ # the list's next line into LIST_LINE; fails when none is left
  [ "$LIST_AT" -lt "$LIST_COUNT" ] || return 1
  LIST_LINE="${LIST_LINES[LIST_AT]}"; unset "LIST_LINES[LIST_AT]"; LIST_AT=$((LIST_AT + 1))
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
unloaded(){   # $1 = the library file that could not be loaded
  case "$payload" in *SKIP_PAYLOAD_WRITE_CHECK=1*) exit 0 ;; esac
  after_call && exit 0
  case "$payload" in *payload/*) ;; *) exit 0 ;; esac
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED a write that may be under a development checkout's payload/."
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
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED $1: this gate could not read whether a watch daemon is live on this Mac."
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
  unreadable_root="$(sc_clone_root_of "$PWD" 2>/dev/null || true)"
  sc_watcher_possible || exit 0
  if [ -n "$unreadable_root" ]; then
    sc_is_this_clone "$unreadable_root" "$SC_WATCHER_CMD" && exit 0
    sc_is_own_worktree "$unreadable_root" && exit 0
  fi
  sc_hold_covers "$sid" && exit 0
  watcher_seen || refuse_watcher_unread "a write that may be under a development checkout's payload/" "${1//@WATCHER@/$WATCHER_UNREAD_CLAUSE}"
  others_note "the second way below"
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED a write that may be under a development checkout's payload/."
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
#
# Each python3 this file starts is started with -I (claude-config#3872). Without it python3 looks
# for a module first in the folder it is started in, which is the session's, and then in the
# folders PYTHONPATH names, so a file there named for a module loaded here (json.py, shlex.py) is
# loaded in its stead: the reading fails, and what a failed reading is taken for is then decided
# by a file the session wrote. That holds for this file only: lib/push-scope.sh, which this gate
# sources, starts python3 without -I, and on a machine with no jq it reads the command of every
# Bash call that way.
fields="$(printf '%s' "$payload" | python3 -I -c '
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
    cat >&2 <<MSG || unwritten "claude-sync: $ln file(s) under payload/ had uncommitted changes when this command started, in a worktree whose folder is no longer there ($where)."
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
  list_from "$changed"
  while list_next; do
    f="$LIST_LINE"
    rel=""
    # Cut off the whole of its list, which holds one line a checkout this call was noted for and
    # is walked inside the walk above.
    roots_left="$roots_list"
    while [ -n "$roots_left" ]; do
      root="${roots_left%%$'\n'*}"; roots_left="${roots_left:$((${#root} + 1))}"
      case "$f" in "$root/payload/"*) rel="${f#"$root/payload/"}"; break ;; esac
    done
    inst="$installed/$rel"
    if [ -n "$rel" ] && {
      { [ ! -e "$f" ] && [ ! -e "$inst" ]; } ||
      { [ -f "$f" ] && [ -f "$inst" ] && { cmp -s "$f" "$inst" ||
        { [ -n "${HOME_TOKEN:-}" ] && grep -Iq -F -- "$HOME_TOKEN" "$f" 2>/dev/null &&
          home_detok "$installed" < "$f" | cmp -s - "$inst"; }; }; }
    }; then matched=$((matched + 1)); else differ="$differ$f
"; fi
  done
  changed="$(printf '%s' "$differ" | sed '/^$/d')"
  [ -n "$changed" ] || say_lost 0
  n="$(printf '%s\n' "$changed" | grep -c .)"
  shown="$(printf '%s\n' "$changed" | awk 'NR <= 20 { print "  " $0 }')"
  [ "$n" -gt 20 ] && shown="$shown
  ... and $((n - 20)) more"
  [ "$matched" -gt 0 ] && shown="$shown

  $matched more already matched the installed config at $installed, so the daemon has nothing to revert there, and are left out."
  others_note "the command below"
  cat >&2 <<MSG || unwritten "claude-sync: $n file(s) changed under a development checkout's payload/ while that command ran, $post_state."
claude-sync: $n file(s) changed under a development checkout's payload/ while that command ran, $post_state. What was measured is what changed while it ran, so another session or a parallel command writing there at the same moment would show here too:

$shown

${OTHERS_NOTE}Nothing in the command's words showed those writes, so they could not be refused before it ran. $post_daemon Protect them now, before anything else:

     claude-sync hold 120 "why you are editing the checkout"

Then make ~/.claude match the checkout before the hold expires, or the next send reverts them.$post_probe
MSG
  say_lost 2
fi

# THE READING OF A SHELL COMMAND THAT ENDED BEFORE ITS LAST LINE (claude-config#3872).
#
# The program below that reads where a shell command writes loads lib/shell-words.py into itself,
# so anything that file does happens inside the program: an exit it raises where no guard is
# asked, or an end of the process that raises nothing, ends the program with whatever it had
# found unwritten. Ended with code 0 that was an empty answer, which is what a command that
# writes nothing gives, and every command was allowed with nothing said. Ended with any other
# code it was refused as a call that could not be read, which is refused only where the raw text
# holds payload/ and the session is not in a worktree of its own: enough for a payload that could
# not be parsed, and too little here, where rm -rf payload typed in the checkout and git -C of a
# checkout typed outside it hold no such text.
#
# So the program writes a last line when it has run to its end, and an answer without that line,
# or from a program that ended with a code other than 0, is no answer: the command is refused
# wherever it is typed and whatever it names, on the terms a path that cannot be placed is, while
# a watcher could revert a write and no hold covers this session. Nothing narrower is known: the
# folders the command reaches were in the answer that never came. What is not covered is a reader
# that writes that last line itself before it ends the process: it runs inside the program and
# can write whatever the program can.
#
# A program the shell could not start, or one killed from outside, gives no last line either,
# beside a healthy gate and a healthy reader. So the words name every way the program may have
# stopped and put the fault in no one place.
refuse_no_verdict(){
  sc_hold_covers "$sid" && { targets=""; return 0; }
  local what="a command payload-write-gate.sh could not finish reading" about="The program this gate reads a shell command with did not finish: it never started, it ended in an error, or something ended it, before its last line or with an exit code other than 0. What it had found about this command is not taken, and a reading that did not finish is not one that found nothing, so the command is refused wherever it is typed and whatever it names, never allowed (claude-config#3872). This is not a finding about what the command does. The fault may be in the gate, in its reader, or in whatever stopped the program on this Mac."
  watcher_seen || refuse_watcher_unread "$what" "$about"
  others_note "the way below"
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED $what."
claude-sync: REFUSED $what.

$about A watch daemon is live on this Mac running from another clone. It mirrors ~/.claude up over payload/ and pushes, so an edit made to a development checkout's payload/ is overwritten by it, silently.

${OTHERS_NOTE}One way on:

  Take a hold first, then run this again:

     claude-sync hold 120 "why you are editing the checkout"

  Where the hold is refused in these same words, the reading is ending early on every command, and only a hold typed by hand in a terminal is a way on.
MSG
  exit 2
}

# WHICH FILES this call would write. Two shapes, because two kinds of tool call write a file and
# only covering the first would leave the gate silent on the way most of this session's own edits
# were actually made (L247).
targets=""
case "$tool" in
  Edit|Write|MultiEdit|NotebookEdit)
    # A reader that fails here is refused rather than taken for a call that writes nothing
    # (claude-config#1900, L1033).
    targets="$(printf '%s' "$payload" | python3 -I -c '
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
    cmd="${cmd%%$'\x1f'*}"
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
    # The program is held in a variable and python3 reads it from file descriptor 3, below. It is
    # never handed over as one argument: Linux refuses to start a program with an argument over
    # 131,071 bytes, a Mac has no such limit, and this program is larger than that. The variable
    # is never exported, since Linux holds a setting of the environment to the same limit and
    # every program this hook starts would then be refused.
    READ_COMMAND_PY='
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
except Exception:
    GIT_VALUED = {"-C"}
    def git_command(words):
        names = [w.lstrip("({").split("/")[-1] for w in words]
        for k, w in enumerate(words):
            if "git" in names and w in GIT_WRITERS:  # gh-reader: the crude reading, when there is no other
                return (w, [], words[k + 1:])
        return None
# Every reading below follows cd alone unless it asks that file for pushd, popd and chdir too,
# and each that asks sets it back: a command after one of those words is judged where the
# shell was, and where the word goes is judged beside that, never in its place (every_way,
# below). Said here as well as being what that file gives unasked, so that no reading below
# rests on what another reading left set.
#
# Said outside the try above, so that no answer to it can reach the except that swaps the
# reading of git for the crude one: a reader with no such setting follows cd alone whatever it
# is asked, and its reading of git is still the one that keeps the folder git -C names. An
# answer that is an error is not judged here. The same question is asked again at the end,
# where what it left unsettled is.
def follow(on):
    """Tell the reader whether to follow pushd, popd and chdir as it follows cd, and give back
    what it was set to. Whatever the reader raises at that, an exit or an interrupt too, the
    caller gets an Exception, so what this program has found is still written out and judged.
    A reader that ends the process and raises nothing ends this program here, past this and
    every other guard: the last line below is then never written, and the hook refuses the
    command for that."""
    try:
        return _sw.follow_stack(on)
    except Exception:
        raise
    except BaseException as e:
        raise RuntimeError("the reader ended the program when told what to follow: %r" % (e,))
try:
    follow(False)
except Exception:
    pass
cwd = os.environ.get("GATE_CWD") or os.getcwd()
targets = []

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

def add(tok, base):
    p = resolve(tok, base)
    if p:
        targets.append(p)
        raw = unfolded(tok, base)
        if raw and raw != p:
            targets.append(raw)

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
def add_maybe(tok, base, written=True):
    p, known = place(tok, base)
    if p and known:
        raw = unfolded(tok, base)
        targets.append(MAYBE + ("" if written else TEXT) + (raw or p))

# Every line is read as shell, a heredoc body line included (Dan, 2026-11-02, "Also read heredoc
# text", claude-config#2080). A body is data the shell never runs, so the text a > b in one can be refused
# as a redirect; that was chosen over a reading of where a body ends that could ever hide a command
# after it, as the pattern this gate kept did with <<E"OF", <<END-OF and a << inside a quoted string.
# Where a body really ends is read by lib/shell-words.py, below, for the commands the shell runs.
#
# Two narrowings. The single quoted arguments of a plain printf or echo (claude-config#3152,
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

def copy_targets(text):
    """The files a cat or tee command copies its input into, from its own words, or [] when text is
    not such a command: cat with its output sent to a file, or tee naming one, and nothing else."""
    try:
        toks = _sw.shell_tokens(text)
    except Exception:
        return []
    if not toks or toks[0] not in ("cat", "tee"):
        return []
    head, files, to_file, i = toks[0], [], False, 1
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

try:
    cmd = printed_as_text(cmd)
except Exception:
    pass

try:
    shell_text = copied_as_text(cmd)
except Exception:
    shell_text = cmd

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

def git_writes(found, base):
    """Each path a git command rewrites, with the directory it resolves in. found is what
    git_command read: the subcommand, the options before it and the words after it."""
    gbase, (sub, front, rest) = base, found
    # Past the options git itself takes to the subcommand: -C names the directory the paths
    # resolve against, and the others that take a value are not the subcommand.
    i = 0
    while i < len(front):
        if front[i] == "-C" and i + 1 < len(front):
            gbase = move(front[i + 1], gbase)
        i += 2 if front[i] in GIT_VALUED else 1
    if sub not in GIT_WRITERS:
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
    return [(w, gbase) for w in rest if not w.startswith("-")]

def plain_writes(head, args):
    """The words a command that is not git writes to. A flag is never a path, so none is given."""
    if head == "sed" and any(w == "-i" or w.startswith("-i") for w in args):
        return [w for w in args if not w.startswith("-")]
    if head in ("perl", "ruby") and any(re.match(r"^-[A-Za-z]*i", w) for w in args):
        return [w for w in args if not w.startswith("-")]
    if head == "dd":
        return [w[3:] for w in args if w.startswith("of=")]
    if head in WRITERS:
        return [w for w in args if not w.startswith("-")]
    return []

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

SEP = r"&&|\|\||;|\||\n"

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

XARGS_FED = "\x05"

def xargs_command(seg):
    """(name, words) of the command seg runs through xargs, or None when seg runs no xargs."""
    words = seg.split()
    k = 0
    while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[k]):
        k += 1
    names = [w.lstrip("({").rsplit("/", 1)[-1] for w in words[k:]]
    if "xargs" not in names:
        return None
    at = k + names.index("xargs")
    # xargs is the command here, past sudo and the like, never a word given to another command:
    # a word put in its place is read as the command.
    if past_launchers(words[k:at] + [XARGS_FED])[0] != XARGS_FED:
        return None
    head, args = past_launchers(words[k:])
    if head == "xargs":
        head, args = past_launchers(words[at + 1:]) if words[at + 1:] else ("", [])
    return head, args

def xargs_writes(seg):
    """Whether seg is xargs running a command that writes to the words it is given."""
    run = xargs_command(seg)
    if run is None:
        return False
    head, args = run
    found = git_command([head] + args) if head else None
    if found:
        return bool(git_writes((found[0], found[1], list(found[2]) + [XARGS_FED]), cwd))
    return bool(head) and bool(plain_writes(head, args + [XARGS_FED]))

XARGS_UNREAD = []

def xargs_finds(seg):
    """The words after find for each find seg runs through xargs, itself or in a string it hands a
    shell. xargs puts the words it is fed where the find names its folders (find {} -delete), so
    a caller judges the find with those words as the folders it searches."""
    run = xargs_command(seg)
    if run is None:
        return []
    if run[0] == "find":
        return [" ".join(run[1])]
    try:
        string = _sw.wrapped(_sw.command_rest(seg)[0])
    except Exception:
        # The reader failed on what xargs runs, so whether it is a find cannot be told. Nothing
        # else is sure to refuse the command for that, so it is noted here and refused once
        # every folder the command may run in is known.
        XARGS_UNREAD.append(seg)
        string = None
    out = []
    for piece in (re.split(SEP, string[1]) if string and string[1] is not None else ()):
        words = piece.split()
        if words and past_launchers(words)[0] == "find":
            out.append(" ".join(past_launchers(words)[1]))
    return out

HERE_STRING = re.compile(r"<<<\s*(\"[^\"]*\"|\x27[^\x27]*\x27|[^\s;&|<>()]+)")
HANDED_BY_COMMAND = re.compile(r"<\(([^()]*)")

def handed_words(text):
    """The words a here string holds and the words the command of a process substitution names,
    anywhere in text: an xargs reads either as it reads a pipe. Which command of text is handed
    them is not followed, so a caller gives them to every find an xargs of text runs."""
    out = []
    for m in HERE_STRING.finditer(text):
        out += m.group(1).strip("\"\x27").split()
    for m in HANDED_BY_COMMAND.finditer(text):
        for piece in re.split(SEP, m.group(1)):
            out += fed_words(piece)
    return out

# A SEMICOLON THAT BELONGS TO A FIND (claude-config#3872). The cut at each separator takes every
# semicolon for the end of a command. The one that ends what a find runs is a word the shell hands
# the find, written escaped or alone in quotes, so a find was read only up to its first: an action
# after it (-delete, a second -exec that removes) was a piece by itself that nothing took for part
# of the find. So where the cut fell on such a word, the pieces either side of it are read once
# more as the one command the shell runs, when that command is a find. It is read beside the
# pieces, each of which is still read alone as it was, so a command after a semicolon that does
# end the find is judged as before.
OWN_SEMICOLON = re.compile(r"(?:^|\s)(\\|[\"\x27])$")

def own_semicolon(before, after):
    """Whether the semicolon cut out between two pieces is a word of the command before it and no
    end of it: one escaped (\\;) or alone in quotes, with a blank or nothing after it."""
    m = OWN_SEMICOLON.search(before)
    if m is None:
        return False
    if m.group(1) == "\\":
        return after[:1].strip() == ""
    return after[:1] == m.group(1) and after[1:2].strip() == ""

def whole_again(bits):
    """{place in bits of a first piece: the command whole}, for each command the cut at each
    separator split at a semicolon of its own. bits is the text cut with its separators kept."""
    out, i = {}, 0
    try:
        while i < len(bits):
            j, text = i, bits[i]
            while j + 2 < len(bits) and bits[j + 1] == ";" and own_semicolon(bits[j], bits[j + 2]):
                text += ";" + bits[j + 2]
                j += 2
            if j > i:
                out[i] = text
            i = j + 2
    except Exception:
        return {}
    return out

def find_typed(text):
    """Whether the command text holds is a find, past what is set before it and what launches it."""
    try:
        words = text.split()
        k = 0
        while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[k]):
            k += 1
        return k < len(words) and past_launchers(words[k:])[0] == "find"
    except Exception:
        return False

def segments_of(text):
    """text cut into segments at each separator, as it always was, with one more after each xargs
    that runs a command that writes: that command given the words the pipeline before it names.
    And one more after the first piece of a find cut at a semicolon of its own (whole_again), to
    be read in the folder that piece is read in."""
    bits = re.split("(" + SEP + ")", text)
    whole = whole_again(bits)
    out, fed = [], []
    for i in range(0, len(bits), 2):
        seg = bits[i]
        out.append(seg)
        if i in whole and find_typed(whole[i]):
            out.append(Fed(whole[i]))
        try:
            if fed and xargs_writes(seg):
                out.append(Fed(seg + " " + " ".join(fed)))
            # A find that xargs runs is judged as that find over the words xargs is fed
            # (claude-config#3872): they stand where the find names the folders it searches. The
            # words come from the pipeline before it, from a here string and from a process
            # substitution; a remove fed the last two is judged by those words where they stand
            # in the command, and a find reads only the words before its first test.
            finds = xargs_finds(seg) if "xargs" in seg else ()
            # A find xargs runs itself, cut at a semicolon of its own, is read whole as well.
            run = xargs_command(whole[i]) if finds and i in whole else None
            if run is not None and run[0] == "find":
                finds = merged(finds, [" ".join(run[1])])
            given = merged(fed, handed_words(text)) if finds else []
            out += [Fed("find " + " ".join(given) + " " + rest) for rest in (finds if given else ())]
            fed = fed + fed_words(seg) if bits[i + 1:i + 2] == ["|"] else []
        except Exception:
            fed = []
    return out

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
# and says how each command ended. It gives one folder for a command, and a command here may run
# in several, so the folders are kept here, over the same shells: each cd, pushd and popd is read
# by that file (cd_target, stack_change) and stepped through every way the shell may be (stepped).
#
# What comes back is every folder the shell MAY run a command in, since two things cannot be read
# from the command. A shell set to keep every cd on its list of folders (zsh autopushd) goes back
# on a popd that a plain shell refuses. And the last command of a pipeline runs in the session
# shell in zsh and in a shell of its own in bash. Each is followed both ways.
#
# This reading is ADDED to the reading the loop makes, never put in its place: the loop still judges
# every segment in the folder it always believed, so nothing it refused is let through by this.
#
# A FOLDER CHANGE THE SHELL MAY NEVER MAKE (claude-config#3872). That reading takes every cd it
# meets in the session shell for one the shell makes. A cd to a folder that is not there fails, a
# cd behind && or || or inside an if or a loop may never run, and chdir is a command only in zsh;
# after each the shell runs what follows where it was. So the commands are read once more
# (may_fail), keeping for each shell the folders it may be in when the last command ended well and
# when it did not: a command after && runs only in the first, after || only in the second, and
# after anything else in both. A cd leaves the folder it left among the second unless nothing makes
# the cd conditional, it is written in the plain form (plain_move), the folder it names is there
# now and can be entered, and every folder its path steps back out of with a .. is there too
# (way_there). This reading too is only added.
WORLDS_MAX = 16
TOO_MANY_WAYS = "more ways than are followed"
CONDITIONAL_OPENERS = ("if", "while", "until", "{")
CONDITIONAL_HEADS = ("for", "case", "select", "function")
CONDITIONAL_CLOSERS = ("fi", "done", "esac", "}")

def leading(text):
    """(the reserved words a command starts with, its own first word) as the shared reader reads
    them before a cd."""
    try:
        words = _sw.shell_split(_sw.spaced(_sw.join_continuations(text)))
    except ValueError:
        words = text.split()
    lead, i = [], 0
    while i < len(words) and (words[i] in _sw.RESERVED or _sw.ASSIGNMENT.match(words[i])):
        if words[i] in _sw.RESERVED:
            lead.append(words[i])
        i += 1
    return lead, (words[i] if i < len(words) else "")

def merged(*lists):
    out = []
    for l in lists:
        for w in l:
            if w not in out:
                out.append(w)
    return out

def plain_move(text):
    """Whether a cd, pushd or popd is written in the one form a shell is sure to make when the
    folder is there: the word, at most one folder after it for cd and pushd, and nothing more but
    redirects. zsh refuses a second word, an option it does not know and a folder name that
    begins or ends in a blank, and stays where it was; pushd -n moves nothing in any shell. Which
    options a shell takes differs between shells, so a move given any is not one of these."""
    try:
        joined = _sw.join_continuations(text)
        words = _sw.shell_split(_sw.spaced(joined))
        # The same words with the redirects the shell itself reads taken out first. A word that
        # only looks like one once its quotes are gone (a quoted or escaped >x) is left in here,
        # as the shell leaves it: a second word of the move.
        unquoted = _sw.shell_split(_sw.unredirected(joined)[0])
    except ValueError:
        return False
    i = 0
    while i < len(words) and (words[i] in _sw.RESERVED or _sw.ASSIGNMENT.match(words[i])):
        i += 1
    if i >= len(words) or words[i] not in ("cd", "pushd", "popd"):
        return False
    what, given = words[i], []
    i += 1
    while i < len(words):
        w = words[i]
        i += 1
        if re.match(r"(?:\d*|&)[<>]", w):
            # A redirect is no word of the move, and neither is the word it sends its output to.
            i += 1 if re.fullmatch(r"(?:\d*|&)[<>]+&?", w) else 0
            continue
        given.append(w)
    # Both readings must find the plain form: where they differ, the move is one that may fail.
    if what not in unquoted or len(unquoted) - unquoted.index(what) - 1 > (0 if what == "popd" else 1):
        return False
    if what == "popd":
        return not given
    return len(given) < 2 and not any(
        w[:1] in ("-", "+") or w.strip("\"\x27") != w.strip("\"\x27").strip() or re.search(r"[\x00-\x1f]", w)
        for w in given)

def way_there(dest, base):
    """Whether every folder a move to dest passes through is there, when dest holds a .. step. A
    shell asks about the folder before each .. as it reads the path and refuses the move when one
    is missing or is no folder; the words alone (move) take the step out first and come to a
    folder the shell never reaches. Asked both ways a shell may read the path, by its words and
    through any link on it, and in doubt the answer is no."""
    raw = unfolded(dest, base)
    if raw is None:
        return True
    parts = raw.split("/")
    for i, part in enumerate(parts):
        if part == "..":
            before = "/".join(parts[:i]) or "/"
            if not (os.path.isdir(before) and os.path.isdir(os.path.normpath(before))):
                return False
    return True

def stepped(world, change):
    """One way the shell may be after a folder change: (the folder it is in, the folders pushd
    left, whether this shell keeps every cd on that list too)."""
    d, stack, keeps = world
    what, dest = change
    if dest is not None and _sw.STACK_ENTRY.match(dest):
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

def shell_runs(text, start, shown=None, depth=0, may_fail=False, typed=None):
    """(folders, text) for each pipeline text runs, each string one of its commands hands a shell
    and each heredoc body it holds, with every folder the shell may run it in. shown is text with
    the bodies that are only copied blanked, and is where a body is read from. may_fail reads a
    folder change as one the shell may not make (above). typed, a list, is given [folders, the
    commands of the pipeline, the heredoc bodies they are fed] for each pipeline. Raises when the
    shared reader cannot vouch for its reading, so the caller judges every folder there is."""
    parts, spans, heredocs, unsure = [], [], [], []
    found = _sw.commands(text, "", heredocs=heredocs, parts=parts, spans=spans, unsure=unsure)
    if unsure or len(found) != len(parts) or len(heredocs) != len(spans):
        raise ValueError("a reading lib/shell-words.py does not vouch for")
    def shell(worlds):
        # ok and fail: the ways the shell may be when its last command ended well, and when not.
        return {"ok": list(worlds), "fail": [], "kept": ([], []), "prev": ";", "nested": 0,
                "pipe": [], "at": [], "runs": None, "piped": False}
    shells = {0: shell([(start, (), False), (start, (), True)])}
    def folders(worlds):
        out = []
        for w in worlds:
            if w[0] not in out:
                out.append(w[0])
        return out
    out, ran_in, fed = [], [], {}
    def ended(f):
        out.append((folders(f["runs"]), " | ".join(f["pipe"])))
        if typed is not None:
            typed.append([folders(f["runs"]), f["pipe"], []])
            fed.update((k, typed[-1]) for k in f["at"])
    for k, ((_, t), p) in enumerate(zip(found, parts)):
        scope = p["scope"]
        f = shells.get(scope[-1])
        if f is None:
            # A shell of its own starts where the shell that opened it is, and what it changes ends
            # with it: nothing is ever copied back.
            opened_by = next(shells[i] for i in reversed(scope[:-1]) if i in shells)
            f = shells[scope[-1]] = shell(merged(opened_by["ok"], opened_by["fail"]))
            if not any(a <= p["start"] < b for q in parts for a, b, _ in q["inner"]):
                # A group in brackets is a command of the list it stands in, and how it ends is
                # not read here: the command after it is judged every way that list may be.
                opened_by["prev"] = ";"
        if f["runs"] is None:
            # The first command of a pipeline: after && it runs only where the one before ended
            # well, after || only where it did not, and the other ways wait for the next command.
            prev = f["prev"] if may_fail else ";"
            f["runs"] = f["ok"] if prev == "&&" else f["fail"] if prev == "||" else merged(f["ok"], f["fail"])
            f["kept"] = (f["ok"] if prev == "||" else [], f["fail"] if prev == "&&" else [])
        worlds = f["runs"]
        ran_in.append(folders(worlds))
        f["pipe"].append(t)
        f["at"].append(k)
        lead, head = leading(t) if may_fail else ([], "")
        # Whether a folder change written here may never run: it starts with a reserved word, or
        # stands inside an if, a loop, a case or a group in braces of this shell.
        conditional = bool(lead) or f["nested"] > 0
        opens = sum(1 for w in lead if w in CONDITIONAL_OPENERS) + (head in CONDITIONAL_HEADS or p["how"] == "case")
        f["nested"] = max(0, f["nested"] + opens - (head in CONDITIONAL_CLOSERS))
        if p["how"] == "|":
            f["piped"] = True
            continue
        dirs, members, piped, kept = folders(worlds), f["pipe"], f["piped"], f["kept"]
        ended(f)
        f["pipe"], f["at"], f["runs"], f["piped"], f["prev"] = [], [], None, False, p["how"]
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
                        out += shell_runs(string[1], d, None, depth + 1, may_fail, typed)
        target = _sw.cd_target(t)
        change = ("cd", target) if target is not None else _sw.stack_change(t)
        if change is None or p["how"] == "&":
            if may_fail:
                f["ok"], f["fail"] = merged(worlds, kept[0]), merged(worlds, kept[1])
            continue
        moved = [stepped(w, change) for w in worlds]
        if not may_fail:
            f["ok"] = merged(worlds, moved) if piped else merged(moved)
        elif piped or "!" in lead:
            f["ok"] = f["fail"] = merged(worlds, moved, kept[0], kept[1])
        else:
            # Made for certain only where nothing makes it conditional, it is written in the form
            # every shell makes (plain_move), the folder it goes to is there to enter at this
            # moment, and every folder its path steps back out of with a .. is there too
            # (way_there). In any doubt it is one that may not be made, and both folders are judged. A
            # chdir is never one of the plain forms (plain_move takes cd, pushd and popd alone):
            # bash has no such command and runs nothing for the word, so the folder the shell was
            # in is always kept beside the one the chdir names.
            sure = not conditional and plain_move(t) and all(
                not w[0].startswith(UNKNOWN) and os.path.isdir(w[0]) and os.access(w[0], os.X_OK) for w in moved) and (
                change[1] is None or all(way_there(change[1], w[0]) for w in worlds))
            f["ok"], f["fail"] = merged(moved, kept[0]), merged([] if sure else worlds, kept[1])
        if len(merged(f["ok"], f["fail"])) > WORLDS_MAX:
            raise ValueError(TOO_MANY_WAYS)
    for f in shells.values():
        if f["pipe"]:
            ended(f)
    for opener, body_start, body_end in spans:
        at = next((k for k, p in enumerate(parts) if any(o[0] == opener for o in p["openers"])), None)
        if at is None:
            raise ValueError("a heredoc body no command was found for")
        out.append((ran_in[at], (shown if shown is not None else text)[body_start:body_end]))
        if at in fed:
            fed[at][2].append(text[body_start:body_end])
    return out

# A PATCH TYPED INTO THE COMMAND (claude-config#3872). git apply and patch fed a heredoc, a here
# string or the output of an echo or printf write the files the patch names, and no word of the
# command is a destination. Only the names a patch gives are read, never the patch: one naming a
# payload path is judged as a write to that path, and as a write this gate cannot place in the
# folder the patch is applied in; so is one applied inside a payload folder, and one whose names
# cannot be read at all. A patch read from a file is in no word of the command and is left to the
# check after the call. So is one read from the output of any other command, unless << or an echo
# or printf with a single bar after it stands in the same command: that cannot be told from a
# typed patch by the names alone, and is refused in words that say so.
#
# The names. A patch writes a file it names after +++ or ---, and git writes one named only in a
# header: a rename, a copy, a mode change, an empty file made or removed and a binary patch carry
# no +++ or --- line. Each is read wherever it stands in a line, since echo and printf hold a
# whole patch in one. A name holding a value only the shell knows, or an escape (git reads a
# quoted name with its escapes undone, printf writes them out), is one this gate cannot read, and
# a patch holding one is refused. patch also takes a name after Index: or ***; those two stand in
# ordinary text far more often than in a patch, so a word after one counts only when it is a
# payload path, and is never what makes a patch one that cannot be read.
PATCH_NAME_AFTER = re.compile(r"(?:\+\+\+|---)[ \t]+(\S+)")
# Looked for at every place in the text, so a header standing later on the same line is read too:
# printf handed each line of a patch as a word writes the whole patch on one line of the command.
PATCH_NAMES_AFTER = re.compile(r"(?=(?:diff --git|rename from|rename to|copy from|copy to|Binary files)[ \t]+([^\n]*))")
PRINTF_WORD = re.compile(r"(?<![\w.-])printf(?![\w.-])")
PATCH_NAME_MAYBE = re.compile(r"(?:\*\*\*|Index:)[ \t]+(\S+)")
PATCH_WHAT = "a patch typed into the command, applied by git apply or patch"
# A patch command with no patch found for it, in a command that holds << or an echo or printf
# with a bar after it: (what the refusal calls it, what could not be told, what to leave out).
# The << may stand in quotes or in arithmetic and the bar in quotes, and the patch may be the
# output of another command, none of which the names tell from a typed patch. So the refusal
# claims only the characters that were seen, and says what passes.
BESIDE_HEREDOC = ("git apply or patch beside << in one command",
                  "that << hands the patch command a here document or a here string", "the part that holds <<")
BESIDE_ECHO = ("git apply or patch beside an echo or printf with a | after it, in one command",
               "that echo or printf is piped to the patch command", "that echo or printf")
BESIDE_WHY = ("payload-write-gate.sh cannot tell whether %s, which would be a patch typed into the command, "
              "and %s. Apply the patch from a file, or leave %s out of that command.")
PAYLOAD_NAME = re.compile(r"(?i)(?:^|/)payload/")
# The options of git apply that take a value as a word of its own, which is then no patch file.
APPLY_VALUED = ("--directory", "--exclude", "--include", "--whitespace", "--build-fake-ancestor", "-p", "-C")
APPLY_LONG = tuple(o for o in APPLY_VALUED if o.startswith("--"))
LONG_START = re.compile(r"--[A-Za-z][A-Za-z-]*\Z")

def long_option(word, names):
    """The first of names that word spells, in full or cut short, with or without =value, or
    None. git and patch take a long option cut short at any letter, and refuse a spelling that
    more than one option starts with: such a spelling is read here as the one in names."""
    opt = word.split("=", 1)[0]
    if LONG_START.match(opt):
        for name in names:
            if name.startswith(opt):
                return name
    return None

def patch_names(text):
    """Every file name a patch in text gives, as written but for the quotes around it."""
    # printf and echo -e write \n and \t out, so a name ends there as it does at a line end.
    text = re.sub(r"\\[nt]", "\n", text)
    names = PATCH_NAME_AFTER.findall(text)
    for rest in PATCH_NAMES_AFTER.findall(text):
        for w in rest.split():
            names.append(w)
            if w[-1:] in ("\"", "\x27"):
                # The quote that closes the word echo or printf is handed: the line ends here.
                break
    names += [n for n in PATCH_NAME_MAYBE.findall(text) if PAYLOAD_NAME.search(n.strip("\"\x27"))]
    return [n.strip("\"\x27") for n in names]

OWN_INPUT = re.compile(r"(?:/dev/(?:stdin|fd/\d+)|/proc/(?:self|\d+)/fd/\d+|-)\Z")
# echo or printf as the word a command opens on: bare, by a path, or after command or builtin.
# ECHO_WORD ends the word where PRINTF_WORD does: echo-server and printf.sh are other commands.
ECHO_WORD = r"(?:echo|printf)(?![\w.-])"
ECHO_HEAD = r"\s*(?:(?:command|builtin)\s+)*(?:[^\s()]*/)?" + ECHO_WORD

def own_input(word):
    """Whether a word written where a patch file is named is the input the command is handed
    (-, /dev/stdin, a descriptor by its number). The patch is then whatever the command is fed,
    exactly as when no file is named."""
    # normpath keeps two slashes at the start of a path, which the system reads as one.
    return bool(OWN_INPUT.match(os.path.normpath(re.sub(r"/{2,}", "/", word.strip("\"\x27")) or "-")))

def patch_command(member):
    """(the folders it moves to before it applies, in order; the folders it puts before every
    name; whether it names a file to read the patch from) for a command that is git apply or
    patch, or None for any other command. git apply --directory puts its folder before every
    name, counted from the top of the checkout wherever the command runs, so it is no folder to
    move to. In doubt the command names no file, so it reads what it is handed."""
    words = member.split()
    k = 0
    while k < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[k]):
        k += 1
    if k >= len(words):
        return None
    found = git_command(words[k:])
    if found:
        if found[0] != "apply":
            return None
        front, rest = found[1], list(found[2])
        folders = [front[i + 1] for i in range(len(front) - 1) if front[i] == "-C"]
        before, files, i = [], [], 0
        while i < len(rest):
            a = rest[i]
            i += 1
            if re.match(r"(?:\d*|&)[<>]", a):
                # A redirect is no patch file, and neither is the word it names.
                i += 1 if re.fullmatch(r"(?:\d*|&)[<>]+&?", a) else 0
            elif a == "--directory" and i < len(rest):
                before.append(rest[i])
                i += 1
            elif a.startswith("--directory="):
                before.append(a.split("=", 1)[1])
            elif a in APPLY_VALUED:
                i += 1
            elif long_option(a, APPLY_LONG):
                # Cut short. With no = its value is the next word, which is then no patch file;
                # a next word that opens on a dash is still read as an option as well, so a
                # folder option written there is never lost.
                folder = long_option(a, APPLY_LONG) == "--directory"
                if "=" in a:
                    before += [a.split("=", 1)[1]] if folder else []
                elif i < len(rest):
                    before += [rest[i]] if folder else []
                    i += 0 if rest[i].startswith("-") else 1
            elif not a.startswith("-") and not own_input(a):
                files.append(a)
        return folders, before, bool(files)
    head, args = past_launchers(words[k:])
    if head != "patch":
        return None
    folders, named = [], False
    for i, a in enumerate(args):
        if a in ("-d", "--directory") and i + 1 < len(args):
            folders.append(args[i + 1])
        elif a.startswith("--directory=") or re.match(r"-d.", a):
            folders.append(a.split("=", 1)[1] if a.startswith("--") else a[2:])
        elif a in ("-i", "--input"):
            named = named or (i + 1 < len(args) and not own_input(args[i + 1]))
        elif a.startswith("--input=") or re.match(r"-i.", a):
            named = named or not own_input(a.split("=", 1)[1] if a.startswith("--") else a[2:])
        elif long_option(a, ("--directory",)):
            # Cut short. The option that names the patch file is not read cut short: in doubt
            # the command names no file.
            if "=" in a:
                folders.append(a.split("=", 1)[1])
            elif i + 1 < len(args):
                folders.append(args[i + 1])
    return folders, [], named

def typed_patch(dirs, members, bodies):
    for k, member in enumerate(members):
        read = patch_command(member)
        if read is None:
            continue
        folders, before, from_file = read
        beside = None
        # A process substitution that opens on echo or printf types the patch as a pipe from
        # one does, whether it stands where a file is named or is sent to the input. =( is the
        # form zsh writes to a file of its own; after any other character it is an assignment.
        if "<<" in member or re.search(r"(?:<|(?<=\s)=)\(" + ECHO_HEAD, member) or any(
                "<<" in m or re.match(ECHO_HEAD, m) for m in members[:k]):
            typed_in = "\n".join(members[:k + 1] + bodies)
            names = patch_names(typed_in)
        elif from_file:
            continue
        else:
            typed_in = cmd
            # It reads what it is handed, and no heredoc, echo or printf of its own pipeline hands
            # it a patch. It may stand in a group, a subshell, an if or a string a shell runs and
            # take what that is fed, or be fed by another command. Which heredoc or echo feeds it,
            # if any, is not followed: the names are looked for in the whole command, and with
            # none, a << or an echo with a bar after it anywhere in it is taken for the patch.
            names = patch_names(cmd)
            if not names:
                # No patch was found, only something that may hold one: the command may be fed by
                # another command and type no patch at all, so the refusal says what was seen.
                if "<<" in cmd:
                    beside = BESIDE_HEREDOC
                # A || is no pipe. Where no single bar is written after the place the letters echo
                # or printf first stand in the command, and none of <( >( =( stands anywhere in
                # it, no bar written after an echo or printf and no process substitution carries
                # what one writes to the patch command. A file, a named pipe, a descriptor or a
                # string for eval still can, as with no || at all. The three openings are looked
                # for as characters, so an array or one of them in quotes keeps the refusal too.
                elif re.search(r"(?:^|[\n;&|(])\s*" + ECHO_WORD + r"[^\n;&]*\|", cmd) and (
                        re.search(r"(?<!\|)\|(?!\|)", cmd[re.search(r"echo|printf", cmd).start():])
                        or re.search(r"[<>=]\(", cmd)):
                    beside = BESIDE_ECHO
                else:
                    continue
        folders, before = [f.strip("\"\x27") for f in folders], [f.strip("\"\x27") for f in before]
        # A name holding a percent sign, in a patch a printf may have written, is a place printf
        # fills from another word (a/%s), and no name of a file.
        unread = not names or any(re.search(r"[$`\\]", w) for w in names + folders + before) or (
            bool(PRINTF_WORD.search(typed_in)) and any("%" in n for n in names))
        for d in dirs:
            for f in folders:
                d = move(f, d)
            named = [n for n in names if PAYLOAD_NAME.search(n)]
            for n in named:
                add(n[PAYLOAD_NAME.search(n).start():].lstrip("/"), d)
            if named or re.search(NAMES_PAYLOAD, member):
                why = "It names a payload/ path, in the patch or in its own words, so applying it writes there."
                saw = "the patch command names a payload/ path in its own words"
            elif re.search(IN_PAYLOAD, d.lstrip(UNKNOWN)) or any(re.search(IN_PAYLOAD, f) for f in before):
                why = "It is applied inside a payload folder."
                saw = "the patch command is applied inside a payload folder"
            elif unread:
                why = ("payload-write-gate.sh could not read which files it changes: it gives no file name, or "
                       "gives one, or the folder it is applied in, as a value only the shell knows, with an "
                       "escape in it, or as a place printf fills in.")
                saw = "it found no file name of a patch there to judge"
            else:
                continue
            what = PATCH_WHAT
            if beside:
                what, why = beside[0], BESIDE_WHY % (beside[1], saw, beside[2])
            t = UNTOLD + what + "\t" + why + "\t" + ("" if d.startswith(UNKNOWN) else d)
            if t not in targets:
                targets.append(t)

# WHERE THE READING OF FOLDER CHANGES GIVES UP. shell_runs raises on a text the shared reader does
# not vouch for and on one with more ways than it follows, and the segments are then judged by the
# crude cut in the folders the text names (unread). That cut knows the folder each cd names and
# the folder they all lead to, never one that only some of them lead to, and it reads no patch. So
# what it cannot stand in for is refused here, never passed: a patch command anywhere in the text,
# in every folder there is, whatever names it gives; and, when the reading that takes every cd for
# made could be made and only this one gave up, the whole command, in every folder there is and
# wherever it names a payload path.
PATCH_WORD = re.compile(r"(?<![\w.-])(?:git\b[^\n;&|]*?[ \t]apply|patch)(?![\w.-])")
MANY_WHAT = "a command with more folder changes the shell may not make than payload-write-gate.sh follows"
UNREAD_MOVES_WHAT = "a command whose folder changes payload-write-gate.sh could not read as ones the shell may not make"
MANY_WHY =("It could not tell which folder each command after them runs in, so it could not tell where a "
            "write in it lands.")
MANY_DO = (" Run it as more than one command, with fewer folder changes in each, or write full paths in "
           "place of the folder changes.")
# Said of any text PATCH_WORD meets, a listing of a file named patch among them, so the words
# claim what the text holds and never that a patch is applied.
PATCH_UNREAD_WHAT = ("a command payload-write-gate.sh could not follow, which holds the word patch, or git with "
                     "the word apply after it")
PATCH_UNREAD_WHY = ("It may apply a patch, and the gate could not tell which folder that would be in, so it could "
                    "not tell which files it would change.")

def gave_up(text, start, alone, many):
    bases = ALL_BASES if start == cwd else [start]
    notes, what = [], MANY_WHAT if many else UNREAD_MOVES_WHAT
    # Fewer folder changes is a way on only where their number is what the reading gave up on.
    why_moves = MANY_WHY + (MANY_DO if many else "")
    if PATCH_WORD.search(text):
        for d in bases:
            for n in patch_names(text):
                if PAYLOAD_NAME.search(n):
                    add(n[PAYLOAD_NAME.search(n).start():].lstrip("/"), d)
            notes.append((PATCH_UNREAD_WHAT, PATCH_UNREAD_WHY, d))
    if alone:
        notes += [(what, why_moves, d) for d in bases]
    for about, why, d in notes:
        t = UNTOLD + about + "\t" + why + "\t" + ("" if d.startswith(UNKNOWN) else d)
        if t not in targets:
            targets.append(t)
    if alone:
        untold(what, why_moves, start)

def every_way(text, start, shown, unread, ran=None):
    """The segments of text once for each folder the shell may run them in, by the reading that
    takes every cd for made and then by the one that does not (may_fail). unread gives the
    segments to judge instead when a reading is one the shared reader does not vouch for. ran, a
    list, is given (folders, text) for each pipeline as the second reading places it, or None in
    place of them all when that reading gave up."""
    again, fell_back = [], False
    for may_fail in (False, True):
        typed, many = [] if may_fail else None, False
        try:
            follow(may_fail)
            runs = shell_runs(text, start, shown, 0, may_fail, typed)
        except Exception as e:
            runs, many = None, str(e) == TOO_MANY_WAYS
        try:
            follow(False)
        except Exception:
            pass
        if may_fail and ran is not None:
            ran += [None] if runs is None else [(dirs, " | ".join(members)) for dirs, members, _ in typed]
        if runs is None:
            if may_fail:
                gave_up(text, start, not fell_back, many)
            if not fell_back:
                again += unread()
            fell_back = True
            continue
        for dirs, inner in runs:
            for d in dirs:
                again += [(CD_TO, d)] + segments_of(inner)
        for dirs, members, bodies in typed or ():
            typed_patch(dirs, members, bodies)
    return again

base = cwd
CD_TO = object()  # marks a segment that is a directory the commands after it run in
AGAIN = object()  # marks segments added by claude-config#3855, read after every segment read before it
crude = segments_of(shell_text)
segments = list(crude)
# The commands a shell runs from its -c string, eval from its words and env -S from its string
# (claude-config#1478), read by lib/shell-words.py as commands of their own, each after a cd to the
# directory it runs in, so a cd inside one moves only what follows it there. Only added to the
# segments of the whole command above, which still read every line of it, heredoc bodies included,
# except a body only cat or tee copies into a named file, which is blank there (claude-config#2722),
# and the single quoted arguments of a plain printf or echo, blank the same way (claude-config#3152).
# So are the commands inside a substitution, which those segments never read as commands of their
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
            segments += [(CD_TO, move(d, cwd) if d else cwd)] + re.split(r"&&|\|\||;|\||\n", text)
except Exception:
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
        for m in re.finditer(r"[^\s\"\x27;&|<>()]*(?i:payload)/[^\s\"\x27;&|<>()]*", cmd):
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
# A script that runs a command from a list of words, as subprocess is given one, is read further
# down (word_lists, claude-config#3689 and #3775): no pattern for it is kept in this list.
# A script that runs ln as one string (os.system, subprocess, perl and ruby system, with or
# without brackets): the words of that string are what ln is given, so each is judged as a
# destination below, as the arguments of ln itself are. Only after a call that runs a command,
# never any quoted text starting with ln: a search of a payload file for those letters reads.
LN_STRING = r"(?:system|popen|Popen|exec[a-z]*|spawn[A-Za-z]*|run|call|check_call|check_output|getoutput)\s*\(?\s*[\"\x27](ln\s[^\"\x27]*)[\"\x27]"
WRITE_SCRIPT = any(re.search(p, shell_text) for p in WRITE_CALLS)
# payload in any letter case: a volume that does not tell case apart opens the same folder.
SCRIPT_PATH = r"[\"\x27]([^\"\x27\s]*(?i:payload)/[^\"\x27\s]*)[\"\x27]"
# Any other quoted word holding a slash, or starting at the home folder: it may be a path.
MAYBE_PATH = r"[\"\x27]((?:~|[^\"\x27\s]*/)[^\"\x27\s]*)[\"\x27]"
# The original single line form, kept: a literal opened for writing in place.
OPENED_PATH = r"open\(\s*([\"\x27][^\"\x27]+[\"\x27])\s*,\s*[\"\x27][wa]"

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
# A shell named as the first word of a list, with its -c: the word after is its command string.
SHELL_LIST = r"[\"\x27](?:[^\"\x27\s]*/)?(?:ba|z|da|k)?sh[\"\x27]\s*,\s*\[?\s*[\"\x27]-[a-z]*c[\"\x27]\s*,\s*"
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

def untold(what, about, base):
    """Note a part of the command this gate could not tell the writes of, when the call names a
    payload path or runs inside a payload folder."""
    if re.search(NAMES_PAYLOAD, cmd) or re.search(IN_PAYLOAD, base.lstrip(UNKNOWN)):
        t = UNTOLD + re.sub(r"\s+", " ", what) + "\t" + re.sub(r"\s+", " ", about) + "\t"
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
                out += [(CD_TO, move(d, b) if d else b)] + re.split(SEP, inner)
    except Exception:
        for m in re.finditer(r"[^\s\"\x27;&|<>()]*(?i:payload)/[^\s\"\x27;&|<>()]*", text):
            add(m.group(0), b)
    # And each command of the string in the folder the shell really runs it in (claude-config#3855,
    # shell_runs). A string that reading cannot vouch for has each segment judged where the string
    # starts as well, whatever cd it holds.
    # Held back behind the AGAIN mark, as the same reading of the whole command is (below).
    out.append((AGAIN, every_way(text, b, None, lambda: [x for seg in own for x in ((CD_TO, b), seg)])))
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
import shlex
LIST_OPEN = re.compile(r"[\[(]\s*(?=[rbuRBUfF]{0,2}[\"\x27])")
LIST_STRING = re.compile(r"([rbuRBUfF]{0,2})([\"\x27])((?:\\.|(?!\2)[^\\\n]){0,400}?)\2")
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
try:
    WRITE_SCRIPT = WRITE_SCRIPT or any(list_writes(c) for _, c in word_lists(shell_text))
except Exception:
    WRITE_SCRIPT = True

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
try:
    for extra in read_strings(shell_text, ALL_BASES, True):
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
# Where the reading of moves that may fail places each pipeline of the command, kept for the pass
# over script files below.
MAY_RUN = []
segments.append((AGAIN, every_way(cmd, cwd, shell_text, lambda: [
    x for b in ALL_BASES for seg in crude
    for piece in dict.fromkeys([seg] + re.split(SINGLE_AMP, seg)) for x in ((CD_TO, b), piece)], MAY_RUN)))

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
def in_turn():
    at = 0
    while True:
        if at == len(segments):
            if reading_held[0] or not held_back:
                return
            reading_held[0] = True
            segments.extend(held_back)
            continue
        yield at, segments[at]
        at += 1
for at, seg in in_turn():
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
    for m in (re.finditer(SCRIPT_PATH, seg) if WRITE_SCRIPT else ()):
        add(m.group(1), base)
        placed.add(m.group(1))
        if typed:
            placed_own.add(m.group(1))
    for m in (re.finditer(MAYBE_PATH, seg) if WRITE_SCRIPT else ()):
        if m.group(1) not in placed:
            add_maybe(m.group(1), base)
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
    for m in re.finditer(OPENED_PATH, seg):
        add(m.group(1), base)
        placed.add(m.group(1))
        if typed:
            placed_own.add(m.group(1))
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
        for w, gbase in git_writes(found, base):
            add(w, gbase)
        continue
    if head in ("cd", "pushd"):
        dest = next((w for w in args if w == "-" or not w.startswith("-")), "~")
        base = move(dest, base)
        continue
    for w in plain_writes(head, args):
        add(w, base)
    if head == "find":
        # A DELETE DONE BY FIND (claude-config#3872). -delete removes what find comes to under the
        # folders it searches, and -exec hands each to a command, with no word of the command
        # naming a file. So -delete is judged as a remove of each folder searched, and a command
        # find runs as that command given the folder (lib/shell-words.py, find_writes), by this
        # loop, as the command an xargs is fed is. A search from above a payload folder is judged
        # as a remove of that folder is, and is left to the check after the call.
        try:
            roots, deletes, runs = _sw.find_writes(args)
        except Exception:
            roots, deletes, runs = [w for w in args if not w.startswith("-")], True, []
        for w in (roots if deletes else ()):
            add(w, base)
        for run in runs:
            (segments if reading_held[0] else held_back).extend([(CD_TO, base), Fed(run)])
    # A symbolic link reads its target from its own folder (claude-config#3855, link_reads).
    for w, folder in link_reads(head, args, base):
        add(w, folder)

# Read over the whole command too, for a script path the cut into segments split (a quoted path
# holding a ; or |): one no segment of the command itself placed is judged where the session is,
# as it always was, rather than not at all (L42). Asked of placed_own, never placed: a path a
# command string placed is still judged here.
for m in (re.finditer(SCRIPT_PATH, shell_text) if WRITE_SCRIPT else ()):
    if m.group(1) not in placed_own:
        add(m.group(1), cwd)
for m in re.finditer(OPENED_PATH, shell_text):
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
        targets.append(p if written else TEXT + p)
        raw = unfolded(tok, base)
        if raw and raw != p:
            targets.append(raw if written else TEXT + raw)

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
            return f.read(FILE_MAX).decode("utf-8", "replace"), ""
    except OSError as e:
        return None, e.strerror or "it could not be opened"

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

def script_links(text, base, bare):
    """The links a python, perl, ruby, node, php, deno or bun script makes, from its text: each quoted payload
    path it names, and each other quoted path by where it really is, when it calls anything that
    makes a link; and the words of an ln command it runs as a string."""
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

def redirection_told(r):
    """The files one redirection writes, as it is written: none for one that only reads, or copies
    or closes a descriptor. None where its words cannot say."""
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
    return None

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

def held_as_text(words, named):
    """How many of the names of one whole link command are text the link holds: every name but
    the last, and the one name where there is only one, where the link is seen to be symbolic
    (SYMBOLIC_OPTION): the program is ln, and -s or --symbolic stands among its options with
    nothing before it but options that take no word after them. 0 for the link program, which
    makes hard links only, and wherever a name, a value, a -- or an option that takes a word
    comes first: words cut at blanks may be a comment or part of a quoted name, and this ln
    reads no option after its first name. The last name is always placed as written, which is
    the stricter reading where an option names the folder first (-t)."""
    if not words or words[0].rsplit("/", 1)[-1] != "ln":
        return 0
    for w in words[1:]:
        if SYMBOLIC_WORD.match(w):
            return max(len(named) - 1, 1)
        if not PLAIN_OPTION.match(w):
            break
    return 0

def place_link(text, base, crude, shell=True, whole=True):
    """Place what one link command writes: each word it is given that is no option, the link it
    makes in the folder it runs in when it is given one name, and what its redirections write.
    text starts at the command name. crude cuts its words at blanks alone, as the text of a string
    or of a large script was always cut, and reads its link from the folder the link is in as ln
    whatever the program. With no shell to read it nothing is a redirection. A text that is not
    the whole command cannot say how many names the command is given. A name that is the text a
    symbolic link holds is placed as text: judged by where it is, never as a file written (TEXT)."""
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
    into = [w.split("=", 1)[1] for w in words[1:] if w.startswith("--target-directory=")]
    if whole and len(named) == 1 and not into:
        # The link is called by the last part of the one name it is given. Where that part is a
        # value the folder is still known, and the folder is placed.
        last = named[0].strip("\"\x27").rstrip("/").rsplit("/", 1)[-1]
        add_placed("./" + last if last and not SHELL_VALUE.search(last) else ".", base)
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

def shell_redirections(text, base, bash_reads=False, depth=0, at=None):
    """What the output redirections of one command of a shell script file write, each placed where
    its words say it. One whose words cannot say is left, as the name of a link that is a value is.
    depth is how many wrappers the command is inside: a test one file leaves open is no test of
    the file that ran it. at is where the command stands in every."""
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
               "the reading of its redirections failed.", base)
        return
    for r in taken:
        for w in redirection_told(r) or ():
            add_placed(w, base)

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

RUNS_A_FILE = re.compile(r"(?:^|[\s;&|(){}\"\x27`])(?:(?:ba|z|da|k)?sh|source|\.|python[0-9.]*|perl|ruby|node|nodejs|php|deno|bun)(?:\s|$)|[^\s\"\x27=]*/[^\s\"\x27]*")
def typed_marks(own_records, every_records):
    """For each of every_records, whether it is a command the text itself holds (one of
    own_records, each found once and in order) and no command of a script file."""
    left, out = {}, []
    for d, text, _, _, depth in own_records:
        left[(d, text, depth)] = left.get((d, text, depth), 0) + 1
    for d, text, _, _, depth in every_records:
        out.append(left.get((d, text, depth), 0) > 0)
        if out[-1]:
            left[(d, text, depth)] -= 1
    return out

try:
    own = every = []
    read_by_reader = []
    first_pass, typed_here = 0, []
    if RUNS_A_FILE.search(cmd):
        cwd_abs = cwd if os.path.isabs(cwd) else ""
        own = _sw.every_command(cmd, cwd_abs)
        every = own
        if any(w and _sw.script_file(why) for _, _, w, why, _ in own):
            every = _sw.every_command(cmd, cwd_abs, read_by_reader)
        # The records of the reading that was always made, marked by themselves and counted. A
        # reading added below is marked by itself too, so it cannot take a mark from a command of
        # a script file read here, and only the records counted here say how many times the
        # command runs a script file (own_scripts): one added below is the same run read from
        # another folder, and counting it would take a second word out of the search for a
        # payload path that follows.
        first_pass, typed_here = len(every), typed_marks(own, every)
        if re.search(r"pushd|popd|chdir", cmd):
            # The same records again with pushd, popd and chdir followed, after the ones above
            # (claude-config#3872): a script file run after one of those words is also read from
            # the folder the word leaves the shell in. Those above are read as they always were.
            follow(True)
            try:
                own_too = _sw.every_command(cmd, cwd_abs)
                every_too = own_too
                if any(w and _sw.script_file(why) for _, _, w, why, _ in own_too):
                    every_too = _sw.every_command(cmd, cwd_abs, read_by_reader)
            finally:
                follow(False)
            if own_too != own:
                own, every, typed_here = own + own_too, every + every_too, typed_here + typed_marks(own_too, every_too)
        # Both readings above take every cd they follow for made. A script file run after a move
        # the shell may not make is run where the shell was, so each pipeline is read once more
        # from every folder the reading of such moves places it in (claude-config#3872), after
        # the records above and as commands of its own. Where that reading gave up, each command
        # is read from every folder a cd in the command names, as its segments are.
        if None in MAY_RUN:
            more = [(ALL_BASES, text) for _, text, _, _, depth in list(own) if depth == 0]
        else:
            more = MAY_RUN
        for dirs, text in more:
            for d in dirs:
                if d.startswith(UNKNOWN) or not os.path.isabs(d) or not RUNS_A_FILE.search(text):
                    continue
                own_more = _sw.every_command(text, d)
                if all(r in own for r in own_more):
                    continue
                every_more = own_more
                if any(w and _sw.script_file(why) for _, _, w, why, _ in own_more):
                    every_more = _sw.every_command(text, d, read_by_reader)
                own, every, typed_here = own + own_more, every + every_more, typed_here + typed_marks(own_more, every_more)
    files_read, unread, own_scripts = 0, [], []
    readings = set()
    # The shell named to run the script file whose commands stand one wrapper deeper, "" for any
    # other wrapper: the commands of a file follow its record, so the last record at the depth
    # above is the one that runs them.
    runner = {}
    for at, (d, text, wrapper, why, depth) in enumerate(every):
        b = move(d, cwd) if d else cwd
        is_own = typed_here[at]
        if not is_own:
            # A command of a script file: a link it makes, and what its output redirections write.
            shell_links(text, b)
            shell_redirections(text, b, runner.get(depth) in ("bash", "zsh"), depth, at)
            script_links(text, b, bool(TICK_LANGUAGE.search(text)))
        if wrapper or is_own:
            # A test left open by one file covers no command of another.
            open_past_quotes[0] = inside_test[0] = 0
        if wrapper:
            runner[depth + 1] = wrapper.rsplit("/", 1)[-1] if _sw.script_file(why) else ""
        path = _sw.script_file(why) if wrapper else None
        head = ""
        if path is None:
            found = interpreter_file(text)
            if not found:
                continue
            head, path = found
        elif _sw.compiled_program(path, d, wrapper):
            continue
        elif _sw.script_text(path, d, wrapper) is not None:
            if is_own and at < first_pass:
                own_scripts.append(path)
            continue
        if is_own and at < first_pass:
            own_scripts.append(path)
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
        else:
            # A shell script larger than the shared reader takes: its link commands, as text. A
            # redirection that holds an & (2>&1, >&, &>) is read to its end, never cut at the &,
            # so it is taken out whole with the others (place_link, claude-config#3775).
            for m in re.finditer(r"(?:^|[\n;&|({])[ \t]*(ln|link)[ \t]+((?:[<>]&|&>|[^\n;&|])+)", body):
                place_link(m.group(1) + " " + m.group(2), b, True)
            script_links(body, b, False)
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
    untold("a command whose script files this gate could not read",
           "payload-write-gate.sh could not tell which script files this command runs: the reading of them failed partway.", cwd)

def untold_everywhere(what, why):
    """Note the whole command as one this gate could not tell the writes of, in every folder a
    command of it may run in, whatever it names. What was found before stays."""
    for d in ALL_BASES:
        t = UNTOLD + what + "\t" + why + "\t" + ("" if d.startswith(UNKNOWN) else d)
        if t not in targets:
            targets.append(t)

if XARGS_UNREAD:
    untold_everywhere("a command xargs runs that payload-write-gate.sh could not read",
                      "The reading of the command xargs is given failed, so it may be a find that deletes, or runs "
                      "a command, in the folders xargs is fed, and which folders those are could not be told.")

# Every reading above that asks the reader to follow pushd, popd and chdir sets it back to cd
# alone when it ends. Found still set here, some reading after the one that left it followed
# them unasked and may have placed a command in a folder the shell never entered. Refused in its
# own words, never by ending in an error: a program that ends before its last line has every
# command refused by the hook, wherever it is typed, in words that name nothing found here.
# With the reader missing, failing as it loaded, or written before it had the setting, there is
# no such setting to find, and asking for it must not be what ends this in an error: the targets
# found above are still to be judged. That is told by the name alone, apart from the asking, so
# that a setting that is there and fails when asked is never taken for one that is not there:
# what it was left as is then unknown, which is refused as left following is, in words of its
# own, and never by ending in an error either. That holds whatever the lookup, the asking or
# the truth of the answer raises, an exit or an interrupt too: each is a setting that could not
# be asked. It does not hold for a reader that ends the process and raises nothing, which no
# guard here sees: the last line below is then never written, and the hook goes by that.
left_following = could_not_ask = False
try:
    ask_following = _sw.follow_stack
except (NameError, AttributeError):
    ask_following = None
except BaseException:
    ask_following, could_not_ask = None, True
if ask_following is not None:
    try:
        # The answer is made a plain value here, inside the guard: one whose truth raises, or
        # ends the program, when it is taken is a setting that could not be asked as well.
        left_following = bool(ask_following(False))
    except BaseException:
        could_not_ask = True
if left_following:
    untold_everywhere("a command payload-write-gate.sh read with its reader left following pushd, popd and chdir",
                      "A reading that did not ask for them may have followed them, and placed a command in a folder "
                      "the shell never entered, so no answer about this command can be trusted. This is a fault in "
                      "the gate, not in the command.")
# A reader that cannot be asked cannot be asked about any command, so this refusal is of every
# command typed in the checkout, a hold among them, and the ways on printed under it are not all
# ways on: the words say which still is.
if could_not_ask:
    untold_everywhere("a command payload-write-gate.sh read with a reader that could not say whether it was left following pushd, popd and chdir",
                      "Asking the reader failed, so a reading that did not ask for them may have followed them, and "
                      "placed a command in a folder the shell never entered, and no answer about this command can be "
                      "trusted. This is a fault in the gate or its reader, not in the command. Every command typed "
                      "in this checkout is refused as this one is while the reader is like that, a hold among them, "
                      "so writing the command another way changes nothing, and a hold is a way on only when it is "
                      "taken outside the checkout or by hand in a terminal.")

seen = []
for t in targets:
    if t not in seen:
        seen.append(t)
# THE LAST LINE (claude-config#3872). Written after everything found, as the one sign that this
# program ran to its end. The reader runs inside this program, and any function of it can end
# the process where no guard above is asked, with code 0 too: what was found is then never
# written, and an empty answer is what a command that writes nothing gives. The hook takes the
# answer only with this line at its end.
print("\n".join(seen + ["\x06"]))
'
    # The program reaches python3 on descriptor 3 through a pipe, and standard input carries the
    # command. A pipe, because an argument is held to a size on Linux that the program is over,
    # and a here string or here document is written by bash to a temporary file before python3
    # starts, so with no room for that file every command would be refused, the rm that frees
    # the room among them. The printf that feeds the pipe is part of the shell, so the program
    # is no argument of anything. The braces take the pipe as their standard input and give it
    # to all they start as descriptor 3, where the second pipe leaves it for python3. A program
    # that arrives cut short or not at all gives no last line, which the check below refuses.
    targets="$(printf '%s' "$READ_COMMAND_PY" | { printf '%s' "$cmd" | GATE_CWD="$cwd" PS_SHELL_WORDS="$PS_SHELL_WORDS" python3 -I -B -c 'exec(compile(open(3, "rb").read(), "payload-write-gate.sh", "exec"))' 2>/dev/null; } 3<&0)" || targets=""
    case "$targets" in
      $'\x06'|*$'\n\x06') targets="${targets%$'\x06'}" ;;
      *) refuse_no_verdict ;;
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
  list_from "$targets"
  while list_next; do
    line="$LIST_LINE"
    case "$line" in
      ""|"?"*|$'\x04'*|/dev/null|/dev/stdout|/dev/stderr|/dev/tty|/dev/fd/[0-9]*) ;;
      *) return 0 ;;
    esac
  done
  return 1
}
refuse_real_step(){
  sc_hold_covers "$sid" && return 0
  local what="a write whose destination this gate could not read" about="payload-write-gate.sh could not read where this call's destinations really are: the step that asks the system for the real path of each one failed before it answered, so whether one of them is a file under a development checkout's payload/ by another name is unknown. A reading that failed is not one that found nothing, so the call is refused rather than allowed (claude-config#3537)."
  watcher_seen || refuse_watcher_unread "$what" "$about"
  others_note "the second way below"
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED $what."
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
  targets="$(printf '%s\n' "$targets" | GATE_CWD="$cwd" python3 -I -B -S -c '
import errno, fcntl, glob, os, re, stat, sys

sys.stdout.reconfigure(errors="replace")
cwd = os.environ.get("GATE_CWD") or os.getcwd()
ASK =sys.platform == "darwin"
F_GETPATH = getattr(fcntl, "F_GETPATH", 50)
O_EVTONLY = getattr(os, "O_EVTONLY", 0x8000)
UNREAD, NAMES, MAYBE, UNTOLD, TEXT = "\x01", "\x02", "\x03", "\x04", "\x05"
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

def judge(a, line, written=True):
    """Add what the destination a really is to out: its real path when that is under a payload
    folder, or that it could not be read, or that it is a file with more than one name. The last
    is asked only of a file that is written: the text a symbolic link holds is not."""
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
    if written and st is not None and stat.S_ISREG(st.st_mode) and st.st_nlink > 1:
        out.append(NAMES + a + "\t" + str(st.st_nlink))

for line in sys.stdin.buffer.read().decode("utf-8", "replace").split("\n"):
    if not line:
        continue
    maybe = line.startswith(MAYBE)
    t = line[1:] if maybe else line
    # Text a symbolic link holds is passed on as the path it names, to be judged by its words as
    # any path is, and its real path is asked for all but the count of its names.
    written = not t.startswith(TEXT)
    if not written:
        t = t[1:]
        line = MAYBE + t if maybe else t
    if not maybe:
        out.append(line)
    if line.startswith("?") or line.startswith("/dev/") or line.startswith(UNTOLD):
        continue
    a = t if t.startswith("/") else os.path.join(cwd, t)
    judge(a, line, written)
    if maybe or not any(c in a for c in "*?[{"):
        continue
    # Written as a pattern: each file it matches at this moment is judged as that file typed directly is.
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
list_from "$targets"
while list_next; do
  t="$LIST_LINE"
  [ -n "$t" ] || continue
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
    $'\x03'*) continue ;;
    # The text a symbolic link holds, left marked for the same reason: judged by its words.
    $'\x05'*) t="${t#?}" ;;
    /*) ;;
    *)  t="$cwd/$t" ;;
  esac
  # Judged from the nearest directory that exists: one a command is about to make (mkdir -p, a copy
  # into a new folder) cannot be entered, and was skipped unjudged when this read only the target's
  # own directory (claude-config#2128).
  d="$(dirname "$t")"
  while [ ! -d "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do d="$(dirname "$d")"; done
  root="$(sc_clone_root_of "$d")" || continue
  [ -n "$root" ] || continue
  # Only payload/ is mirrored. An edit to claude-sync itself, or to tests/, is this checkout's own
  # work and the daemon never touches it. The part of the path below that directory is kept, so a
  # target that IS payload/, or a folder in it not made yet, is still read as under payload/.
  case "$(cd "$d" 2>/dev/null && pwd -P)${t#"$d"}/" in "$root/payload/"*) ;; *) continue ;; esac
  # The reading that refuses is the LAST one made: the loop leaves on the first refusal, so what
  # the refusal below says of the watcher is this target's (claude-config#3547).
  sc_watcher_possible || continue                  # settled that no watcher is live: nothing can revert anything
  sc_is_this_clone "$root" "$SC_WATCHER_CMD" && continue   # a watcher seen running from HERE: this is its source
  sc_is_own_worktree "$root" && continue          # a linked worktree on its own branch (#800)
  sc_is_plain_copy "$root" && continue            # a copy with no repository around it (#2705)
  sc_hold_covers "$sid" && continue                # held off by THIS session, or a terminal (#1886)
  refuse_root="$root"; refuse_path="$t"; break
done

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
  list_from "$cwd
$(printf '%s\n' "$targets" | sed -n 's#/[^/]*$##p')
$(printf '%s' "$cmd" | grep -oE "/[^[:space:]\"']*/payload/" | sed 's#/payload/$##' | LC_ALL=C sort -u)"
  while list_next; do
    dir="$LIST_LINE"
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
  done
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
  real_dest="${real_body%%$'\t'*}"
  real_detail="${real_body#*$'\t'}"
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
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED $real_what."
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
  untold_what="${refuse_untold%%$'\t'*}"
  untold_about="${refuse_untold#*$'\t'}"
  untold_about="${untold_about%%$'\t'*}"
  untold_way="Run the command directly, where this gate can read it: the copy, move, redirect, remove or link itself as a shell command, with its paths written out in full."
  watcher_seen || refuse_watcher_unread "$untold_what" "$untold_about What this gate cannot tell is judged as the payload write it may be, never let through (claude-config#3689). $untold_way"
  others_note "the third way below"
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED $untold_what."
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
  cat >&2 <<MSG || unwritten "claude-sync: REFUSED a write to $refuse_unplaced, a path only the shell can work out."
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
cat >&2 <<MSG || unwritten "claude-sync: REFUSED a write to $refuse_path."
claude-sync: REFUSED a write to $refuse_path.

This is a development checkout at $refuse_root, and a watch daemon is live on this Mac running from another clone. That daemon mirrors ~/.claude up over payload/ and pushes, so an edit made to payload/ here is not merged with the config, it is overwritten by it, silently and with no conflict to notice. On 2026-09-03 it reverted 84 files of a day's work in one commit and deleted a file that existed only in the repo.

${OTHERS_NOTE}Two ways on, and the first needs nothing:

  1. Edit ~/.claude directly. That is the copy the daemon mirrors FROM, so nothing can revert it.
  2. Take a hold first, then edit here:

     claude-sync hold 120 "why you are editing the checkout"

A hold expires. When it does, make ~/.claude match what is in the checkout, or the next send reverts it again.
MSG
exit 2
