#!/usr/bin/env bash
#
# rule-files-changed.sh: say when this session's rule files have changed on disk
# since it started (claude-config#84).
#
# A pull that changes the rule files prints one line telling the person to start a
# new session, and that line is the only defence. A session already running keeps
# the copy it loaded at startup, and nothing after that moment repeats it. On
# 2026-08-18 this happened inside the very session that ran the pull: two new
# lessons were on disk and in the shared repo, and the session went on working
# against the older index for the rest of its turn. This is the shape of L175, a
# value read once at startup describing something that lives outside the program,
# with no action inside the program to hang a re-read on.
#
# So this runs on UserPromptSubmit, which IS an action inside the program, and
# compares a hash of each rule file against the hash this session first saw. It
# cannot reload anything (only a new session picks these up), but it can stop the
# staleness being silent.
#
# It runs on SessionStart too, where it records "what this session first saw"
# (claude-config#1544). That is the moment the session loads its rule files and
# names its mods; taken at the first prompt instead, the baseline already held
# whatever changed in between, so that change was never reported.
#
# THE PROJECT'S RULES, AT A START ONLY (claude-config#1939). The one thing a start
# says: that the project's primary checkout is on its default branch, behind origin,
# and origin has changed one of its rule files since, so this session loaded the
# older copy (lib/project-rules-behind.sh holds the question and why it is asked).
# It lives here rather than in a hook of its own because this is the hook that says
# a session's rule files are not the current ones, and it already runs at the start
# with a per session record; check-project-list.sh answers a different question,
# whether the listed project folders exist. It is a different staleness from the
# rest of this file (older than origin when loaded, rather than changed on disk
# since), so it is asked only at a start and costs two git processes when the
# checkout is current. Said once per session for each answer.
#
# ONE notice per divergence, not one per prompt: after speaking it records the new
# state, so the next prompt is quiet until something changes again. A notice on
# every prompt would be the noise it exists to prevent.
#
# WHICH files: CLAUDE.md and the files it imports with a leading @name line,
# derived from the file itself rather than listed here, so a new import is covered
# with no edit (the same rule claude-sync's own top_files_in follows, L41). Only
# the global rule files under the config directory: a project's own CLAUDE.md is
# not what a config sync changes underneath a session.
#
# MODS TOO: THE SET OF THEM (claude-config#1535), AND ONE A PULL REPLACED (#2514, below). A session names its mods once, at its
# start, from CLAUDE_CODE_PLUGIN_DIRS, so a mod that arrives on disk later is not loaded in it until
# a new session, and a mod removed from disk is still whatever the session made of it. That is the
# same shape as a rule file, so it is the same check over a second snapshot: the names of the mod
# folders that hold a manifest (a folder without one is not named by the sync either). The names come
# from one glob, so this half starts no process at all however many mods there are.
#
# AND A MOD A PULL REPLACED UNDER IT (claude-config#2514). This hook once left every change to a
# loaded mod to Claude Code, on the belief that it always reloads one and says so. It does not:
# measured on Claude Code 2.1.322 on 2026-11-10 with a probe mod in a headless session and the
# scripted stand-in model, a `claude -p` session watches no mod folder (CLAUDE_CODE_PLUGIN_DIR_WATCH
# unset), so neither a rename install nor an in place write reloaded it and nothing was said; with
# the watch on, both reloaded. Read from its binary, not measured: a reload also waits for a running
# turn to end, and it holds one that would change the tool list under the prompt cache, pauses one for a mod
# changing very often, and lets a hook veto one. On 2026-11-09 a session went on running a guard from before the pull that
# replaced it. So a pull records each mod it replaced (lib/mods-replaced.sh), with a stamp, and the
# record joins the snapshot: a stamp that moved on a mod this session's process loaded is a
# replacement, said once, with /reload-plugins. Whether Claude Code also reloaded it cannot be read
# from here, so the notice says what to do either way. An edit made by hand, with no pull, is not
# recorded and not reported: whoever made it knows.
#
# WHAT THE PROCESS LOADED IS A RECORD OF ITS OWN (claude-config#4517). The snapshot above moves to
# what is on disk after each notice, which is what keeps a notice to once, so it cannot also say
# what the process loaded: a mod that arrived after the start sits in it from the notice on, and a
# later pull then read as "replaced a mod this session loaded, run /reload-plugins", a step that
# loads nothing for a mod the process never named. So the names of the mods on disk when the
# process started are kept apart (MODS_LOADED below), written only where a process names its mods,
# at a start that takes the baseline and at a resume in a new process, and never by a notice. Each
# state a notice reports is told from that record and names the step that works in it:
#   a loaded mod a pull replaced, or one removed and on disk again   /reload-plugins, or a new session
#   a mod that arrived after the start, replaced since or not        a new session or a resume in a
#                                                                    new process; /reload-plugins is
#                                                                    ruled out in words
#   a loaded mod removed                                             a new session
#   a mod that arrived after the start and was removed again         nothing to do
# A session with no such record (started before it was kept, or its temp folder cleared) is not
# guessed at: a mod that appears there may have arrived late or be a loaded one put back, and a
# replaced one may or may not be running, so each is said with what is not known, how the session
# can tell, and the step that works either way. That a reload never loads a mod
# folder that appeared after the process started is inferred from sessions that ran it and stayed
# without the mod, not read from Claude Code. A compaction cuts an earlier notice out of the
# session's context while the mod is still not loaded, so the first prompt after one says it again.
#
# Env:
#   CLAUDE_RULES_DIR        the config directory to read (default ~/.claude)
#   CLAUDE_RULES_STATE_DIR  where the per session hashes are kept (default TMPDIR).
#                           A DIRECTORY rather than a file, so a caller giving it a
#                           throwaway location still gets one record per session:
#                           pointed at a single file, two sessions would overwrite
#                           each other's baseline and each would be told about the
#                           other's changes.
set -uo pipefail

input="$(cat 2>/dev/null || true)"
# Cleaned by the shared reader when it loads: a lone surrogate escape anywhere in the payload
# (an emoji cut in half is enough) makes jq read none of it (claude-config#1944). Without the
# library the payload is read as it came, as before.
case "${BASH_SOURCE[0]}" in */*) _ps_dir="${BASH_SOURCE[0]%/*}" ;; *) _ps_dir=. ;; esac
. "$_ps_dir/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

RULES_DIR="${CLAUDE_RULES_DIR:-$HOME/.claude}"
[ -d "$RULES_DIR" ] || exit 0
[ -f "$RULES_DIR/CLAUDE.md" ] || [ -d "$RULES_DIR/mods" ] || exit 0

# The notice library. The folder is cut in bash, since this runs on every prompt; a bare name (run
# from its own folder) is ".".
case "${BASH_SOURCE[0]}" in */*) RFC_DIR="${BASH_SOURCE[0]%/*}" ;; *) RFC_DIR=. ;; esac
# shellcheck source=lib/hook-notice.sh
. "$RFC_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Whether the project's primary checkout is behind origin on its own rule files, asked at a start
# only (claude-config#1939). Without the library the start goes on as before, saying nothing.
# shellcheck source=lib/project-rules-behind.sh
. "$RFC_DIR/lib/project-rules-behind.sh" 2>/dev/null && _prb_loaded=1

# The record of which mods a pull replaced (claude-config#2514). Without the library the mods half
# compares the set of mods only, as it did before.
# shellcheck source=lib/mods-replaced.sh
. "$RFC_DIR/lib/mods-replaced.sh" 2>/dev/null && _mr_loaded=1

# Keyed on the session, so two sessions open at once each get their own baseline.
# With neither field there is no way to tell a first prompt from a later one, and
# guessing would either report every prompt as stale or never report at all, so
# the check says that it could not run rather than reporting silence as a clean
# answer (L98). Said as a systemMessage (#1906): the hooks documentation says
# Claude Code discards a hook's stderr on exit 0, and that on UserPromptSubmit and
# SessionStart plain stdout goes to Claude as context, so the systemMessage, which
# neither event is documented to discard, is the channel shown to the person.
#
# The same one python3 reads which event this is, so the start path costs no extra process. The
# fields are joined with the unit separator, never a tab: `read` folds a run of tabs into one, so an
# empty field in the middle would hand its neighbour's value to the wrong name.
fields="$(printf '%s' "$input" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    d = {}
def one(v):
    return str(v or "").replace("\x1f", " ").replace("\n", " ")
print("\x1f".join(one(x) for x in (d.get("session_id") or d.get("transcript_path"),
                                   d.get("hook_event_name"), d.get("source"), d.get("cwd"))))
' 2>/dev/null || true)"
session="" event="" source="" cwd=""
IFS=$'\x1f' read -r session event source cwd <<< "$fields" || true
if [ -z "$session" ]; then
  hook_allow_notice "rule-files-changed: the hook payload carried neither a session id nor a transcript path, so a first prompt cannot be told from a later one and no comparison was made."
fi

key="$(printf '%s' "$session" | shasum | cut -c1-12)"
STATE_DIR="${CLAUDE_RULES_STATE_DIR:-${TMPDIR:-/tmp}}"
mkdir -p "$STATE_DIR" 2>/dev/null || true
STATE="$STATE_DIR/claude-rule-files-${key}.state"
MODS_STATE="$STATE_DIR/claude-mods-${key}.state"
# The Claude Code process the mods baseline was taken in (claude-config#1684). A process names its
# mods once, at its start, so a resume by the SAME process (the interactive /resume picker) keeps
# the baseline, while `claude --resume` in a NEW process names them afresh: measured on the real
# engine by tests/test-rule-files-reload.sh on 2026-10-25, where the resumed process loaded a mod
# that arrived after the session started and listed it in its own init line. The hook's parent is
# that process (the same measurement: Claude Code itself, one pid through a start, a compaction and
# a /clear, another at a resume by a new process). CLAUDE_RULES_PROCESS sets it for a test.
MODS_PROC="$STATE_DIR/claude-mods-${key}.process"
PROC_NOW="${CLAUDE_RULES_PROCESS:-$PPID}"
# The mods that process loaded: a header line, then one name a line, so a process that loaded none
# still has a record. Written beside MODS_PROC and nowhere else; a missing file means not known.
MODS_LOADED="$STATE_DIR/claude-mods-${key}.loaded"
# Left by a compaction for the next prompt, which says once more which mods are still not loaded.
MODS_RESTATE="$STATE_DIR/claude-mods-${key}.restate"

# ONE baseline rule for both snapshots, so the rule files and the mods cannot come to disagree about
# what a first prompt, an unreadable record or a repeated notice means (L370).
#
# since_baseline <state file> <snapshot function>: prints each line on one side only, as
# "gone<TAB><line>" or "new<TAB><line>", and nothing when the two agree. The snapshot is taken
# here, by name, so a start that keeps its record never pays for one.
#
# At SessionStart it only records, and only when there is no record yet (claude-config#1544). A
# session loads its rule files and names its mods when it starts, so that is the state to compare
# against; taken at the first prompt instead, a change in between was never reported. A start that
# finds a record keeps it: Claude Code runs SessionStart again on a resume or a compaction of the
# SAME session, and moving the baseline to what is on disk then would silence a change made before
# it that the session did not reload. That holds for the mods at every start; the rule files are
# re-read at a compaction and a resume, so there they are re-seeded instead (reseed, below,
# claude-config#1580). It never compares or speaks there either, so a change is said at the next
# prompt.
#
# No baseline yet at a prompt (a session started before this hook was wired, or whose start could
# not write), or one that cannot be read, re-seeds and stays quiet: reporting everything as changed
# because the record of what it used to be is missing would be a false alarm about the one subject
# this hook has to stay credible on (L36).
#
# The new state is recorded BEFORE anything is said, so a notice cannot repeat itself if anything
# after fails: the safe direction here is saying it once too few, not once per prompt for the rest
# of the session. ONE notice per divergence.
since_baseline() {
  local state="$1" current previous
  [ "$event" = "SessionStart" ] && [ -s "$state" ] && return 0
  current="$("$2")"
  [ -n "$current" ] || return 0
  [ "$event" = "SessionStart" ] && { printf '%s\n' "$current" > "$state" 2>/dev/null || true; return 0; }
  if [ ! -s "$state" ]; then
    printf '%s\n' "$current" > "$state" 2>/dev/null || true
    return 0
  fi
  previous="$(cat "$state" 2>/dev/null || true)"
  [ -n "$previous" ] || { printf '%s\n' "$current" > "$state" 2>/dev/null || true; return 0; }
  [ "$current" = "$previous" ] && return 0
  printf '%s\n' "$current" > "$state" 2>/dev/null || true
  # comm puts one tab before a line only the second side has. The whole rest of the line is kept, never
  # one field, since a snapshot line may itself hold tabs (the mods' @replaced lines, #2514).
  comm -3 <(printf '%s\n' "$previous" | sort) <(printf '%s\n' "$current" | sort) 2>/dev/null \
    | awk '{ if (substr($0, 1, 1) == "\t") print "new\t" substr($0, 2); else print "gone\t" $0 }'
}

# A compaction and a resume RE-READ the rule files (claude-config#1580, measured on the real engine
# with Claude Code 2.1.309 on 2026-10-24 by tests/test-rule-files-reload.sh): Claude Code runs
# SessionStart with that source, loads CLAUDE.md and its imports from disk again (an
# InstructionsLoaded load with reason compact, or session_start on a resume), and the model is sent
# that copy; after a resume, with Claude Code's own note that it replaces the earlier one. So at
# those two starts the rule file baseline moves to what is on disk, record or no record: keeping the
# older one would make the next prompt say "the older copy is in this session's context" about a
# copy the session no longer holds (L11). Only the rule files: the mods baseline is kept, since a
# process names its mods once and a compaction does not rename them. A startup that finds a record
# keeps it, as before; a /clear starts a new session id, so it has no record to keep. The mods are
# re-seeded too at a resume by a NEW process, which names them afresh (claude-config#1684, MODS_PROC
# above); a resume whose first process was not recorded keeps them, since it cannot be told.
reseed() {
  local current
  current="$("$2")"
  [ -n "$current" ] || return 0
  printf '%s\n' "$current" > "$1" 2>/dev/null || true
}

# The imports, as bare names only. An absolute path, a tilde path or anything with
# a slash points outside the set a config sync carries, so it is not this hook's
# business (again, claude-sync's own rule for the same list).
rule_files() {
  local line target
  printf 'CLAUDE.md\n'
  while IFS= read -r line; do
    case "$line" in '@'?*) ;; *) continue ;; esac
    target="${line#@}"
    target="${target%%[[:space:]]*}"
    case "$target" in ''|/*|'~'*|*/*) continue ;; esac
    printf '%s\n' "$target"
  done < "$RULES_DIR/CLAUDE.md"
}

# "<hash>  <name>" per file, sorted by name so two readings can be compared line
# by line. A file named as an import but missing is recorded as missing rather
# than skipped: it appearing or disappearing is exactly the kind of change worth
# reporting, and skipping it would make the two states read the same.
#
# ONE shasum over every file present, never one per file (claude-config#603): this runs on every
# prompt, and the import list grows with every section the lessons index is split into.
snapshot() {
  local f h names present=() hashes
  names="$(rule_files | sort -u)"
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$RULES_DIR/$f" ] && present+=("$f")
  done <<< "$names"
  hashes=""
  [ "${#present[@]}" -gt 0 ] && hashes="$(cd "$RULES_DIR" && shasum -- "${present[@]}" 2>/dev/null)"
  # One awk joins the hashes back onto the names, in the names' order. shasum prints
  # "<hash>  <name>", so the name is everything after the first two spaces.
  {
    printf '%s\n' "$hashes" | sed 's/^/H /'
    [ "${#present[@]}" -gt 0 ] && printf 'P %s\n' "${present[@]}"
    printf '%s\n' "$names" | sed 's/^/N /'
  } | awk '
    /^H / { l = substr($0, 3); i = index(l, "  "); if (i) h[substr(l, i + 2)] = substr(l, 1, i - 1); next }
    /^P / { p[substr($0, 3)] = 1; next }
    /^N / { n = substr($0, 3); if (n == "") next
            v = (n in p) ? ((n in h) ? h[n] : "unreadable") : "absent"
            printf "%s  %s\n", v, n }'
}

# The mod folders that hold a manifest, one name a line, from one glob and builtins, so no process.
mod_names() {
  local m n
  for m in "$RULES_DIR"/mods/*/.claude-plugin/plugin.json; do
    [ -f "$m" ] || continue
    n="${m%/.claude-plugin/plugin.json}"
    printf '%s\n' "${n##*/}"
  done
}

# Those names under a header line that never changes, so a Mac with no mods at all still takes a
# baseline and a first mod arriving later is reported.
#
# Then one "@replaced<TAB><mod><TAB><stamp>" line per mod a pull replaced on this Mac, from the
# record claude-sync writes (lib/mods-replaced.sh, claude-config#2514), so a stamp that moves after
# the baseline is a mod replaced under this session. Read with builtins, so still no process.
mod_snapshot() {
  [ -d "$RULES_DIR/mods" ] || return 0
  printf '#mods\n'
  mod_names
  [ "${_mr_loaded:-}" = 1 ] && mods_replaced_lines "$RULES_DIR"
  return 0
}

# The record of what this process loaded, taken where the baseline is: the same names, without the
# replaced stamps, which say nothing about what a process named. Written whole to a file beside it
# and moved into place, so a reader never finds half a list and takes a loaded mod for a late one.
# Where it cannot be written the older record goes too: it is another process's, and no record
# reads as not known, which every notice words safely.
record_loaded() {
  [ -d "$RULES_DIR/mods" ] || { rm -f "$MODS_LOADED" 2>/dev/null; return 0; }
  { printf '#loaded\n'; mod_names; } > "$MODS_LOADED.tmp.$$" 2>/dev/null \
    && mv -f "$MODS_LOADED.tmp.$$" "$MODS_LOADED" 2>/dev/null \
    || rm -f "$MODS_LOADED.tmp.$$" "$MODS_LOADED" 2>/dev/null
  return 0
}

# Joined with spaces without stripping them out afterwards: `case` rather than a substitution,
# superlinear in the number of matches under the bash macOS ships (claude-config#117).
words() { tr '\n' ' ' | sed 's/ $//'; }

# At a start there is nothing to say about the global rule files, only the record to take. The one
# thing a start can say, the project's rules being older than origin's, goes out as the hook's one
# JSON notice, which shows it to the person and hands it to the session as context.
if [ "$event" = "SessionStart" ]; then
  if [ -f "$RULES_DIR/CLAUDE.md" ]; then
    case "$source" in
      compact|resume) reseed "$STATE" snapshot ;;
      *) since_baseline "$STATE" snapshot ;;
    esac
  fi
  _had_mods=""; [ -s "$MODS_STATE" ] && _had_mods=1
  if [ "$source" = resume ] && [ -n "$_had_mods" ] && [ -s "$MODS_PROC" ] \
     && [ "$(cat "$MODS_PROC" 2>/dev/null)" != "$PROC_NOW" ]; then
    reseed "$MODS_STATE" mod_snapshot
    printf '%s\n' "$PROC_NOW" > "$MODS_PROC" 2>/dev/null || true
    record_loaded
  else
    since_baseline "$MODS_STATE" mod_snapshot
    # Recorded with the baseline they belong to, and only then, so a kept baseline keeps its process
    # and what that process loaded.
    if [ -z "$_had_mods" ] && [ -s "$MODS_STATE" ]; then
      printf '%s\n' "$PROC_NOW" > "$MODS_PROC" 2>/dev/null || true
      record_loaded
    fi
    # A compaction in the same process loads no mod, and drops the notice that said so from the
    # session's context. Only where what the process loaded is known: without it nothing can be said.
    [ "$source" = compact ] && [ -s "$MODS_LOADED" ] && { : > "$MODS_RESTATE"; } 2>/dev/null
  fi
  # The project's own rule files, against origin (claude-config#1939): the one thing said at a start.
  # Asked after both records are taken, so nothing here can cost the baselines above. Once per
  # session for each answer: a compaction or a resume re-reads the same stale file from disk, and
  # being told again then would be the repetition this hook exists to avoid (L36); a new session,
  # which loaded the stale copy afresh, is told again on purpose. Recorded before it is said, and
  # compared by PRB_KEY, never the text, which carries the ref's age and so differs at every start.
  if [ "${_prb_loaded:-}" = 1 ]; then
    project_rules_behind "${cwd:-${CLAUDE_PROJECT_DIR:-}}"
    if [ -n "$PRB_TEXT" ]; then
      PRB_STATE="$STATE_DIR/claude-project-rules-${key}.state"
      if [ "$(cat "$PRB_STATE" 2>/dev/null)" != "$PRB_KEY" ]; then
        printf '%s' "$PRB_KEY" > "$PRB_STATE" 2>/dev/null || true
        hook_allow_notice "$PRB_TEXT" SessionStart "$PRB_CONTEXT"
      fi
    fi
  fi
  exit 0
fi

if [ -f "$RULES_DIR/CLAUDE.md" ]; then
  # Lines on either side that the other does not have, which covers an edited file, one that
  # appeared, and one that went away. The name is the last field of a "<hash>  <name>" line.
  changed="$(since_baseline "$STATE" snapshot | awk '{print $NF}' | sort -u | words)"
  case "$changed" in *[![:space:]]*)
    echo "claude-sync: these rule files changed on disk after this session loaded them, so what is in this session's context is the older copy: ${changed}. Start a new session to pick them up, or read the changed file directly before relying on anything it says." ;;
  esac
fi

mods_diff="$(since_baseline "$MODS_STATE" mod_snapshot)"
# Taken down before anything is said, as the baseline is moved: once too few, never once a prompt.
restate=""
[ -e "$MODS_RESTATE" ] && { restate=1; rm -f "$MODS_RESTATE" 2>/dev/null || true; }
[ -n "$mods_diff" ] || [ -n "$restate" ] || exit 0
loaded_known=""
[ -s "$MODS_LOADED" ] && loaded_known=1

# Each mod the difference names, by the state it is in. A name new to the snapshot is back when the
# process loaded it and has arrived otherwise; with no record it is one or the other and nothing
# says which, so it is said as not known. A stamp that is new on a mod that is not itself new is a
# pull replacing it: a mod
# the process loaded, one that arrived after it started, or, with no record, not known which. A mod
# that arrived in the same pull is named as arrived only. A replaced mod since removed has no stamp
# line (the reader skips it), so it is said as removed only.
#
# Both lists below are captured whole and then read, never read from a process substitution: that
# is a child the shell does not wait for, and bash 3.2 can drop what is printed after it exits.
arrived="" back="" removed="" removed_unloaded="" replaced="" arrived_replaced="" replaced_unknown="" appeared_unknown=""
if [ -n "$mods_diff" ]; then
  classified="$(printf '%s\n' "$mods_diff" | awk -F '\t' -v known="${loaded_known:-0}" '
    src == "loaded" { L[$0] = 1; next }
    $2 == "#mods" { next }
    $2 == "@replaced" { if ($1 == "new") r[$3] = 1; next }
    $1 == "new" { a[$2] = 1; next }
    $1 == "gone" { g[$2] = 1 }
    END {
      for (n in a) print (known != 1 ? "appeared-unknown" : ((n in L) ? "back" : "arrived")) "\t" n
      for (n in g) print ((known == 1 && !(n in L)) ? "removed-unloaded" : "removed") "\t" n
      for (n in r) if (!(n in a)) print (known != 1 ? "replaced-unknown" : ((n in L) ? "replaced" : "arrived-replaced")) "\t" n
    }' ${loaded_known:+src=loaded "$MODS_LOADED"} src=diff - | sort)"
  while IFS=$'\t' read -r kind name; do
    case "$kind" in
      arrived) arrived="${arrived:+$arrived }$name" ;;
      back) back="${back:+$back }$name" ;;
      removed) removed="${removed:+$removed }$name" ;;
      removed-unloaded) removed_unloaded="${removed_unloaded:+$removed_unloaded }$name" ;;
      replaced) replaced="${replaced:+$replaced }$name" ;;
      arrived-replaced) arrived_replaced="${arrived_replaced:+$arrived_replaced }$name" ;;
      replaced-unknown) replaced_unknown="${replaced_unknown:+$replaced_unknown }$name" ;;
      appeared-unknown) appeared_unknown="${appeared_unknown:+$appeared_unknown }$name" ;;
    esac
  done <<< "$classified"
fi

# After a compaction: the mods on disk the process did not load, less any this prompt names anyway.
still=""
if [ -n "$restate" ] && [ -n "$loaded_known" ]; then
  unloaded="$(mod_names | awk 'src == "loaded" { L[$0] = 1; next } !($0 in L)' src=loaded "$MODS_LOADED" src=disk -)"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    case " $arrived $arrived_replaced " in *" $name "*) continue ;; esac
    still="${still:+$still }$name"
  done <<< "$unloaded"
fi

# What a mod the process never named is missing, and the step that loads it: the same words in every
# notice about one.
NOT_HERE="A session names its mods when its process starts, so their tools, commands and hooks are not here, and /reload-plugins will not load them. Start a new session, or quit and resume this one in a new process (claude --resume), to load them."
[ -z "$arrived" ] || echo "claude-sync: these mods arrived on disk after this session started, and this session has not loaded them: ${arrived}. ${NOT_HERE}"
[ -z "$arrived_replaced" ] || echo "claude-sync: these mods arrived on disk after this session started, this session has still not loaded them, and a pull has replaced them since: ${arrived_replaced}. ${NOT_HERE}"
[ -z "$still" ] || echo "claude-sync: these mods on disk are still not loaded in this session, which started before they arrived: ${still}. ${NOT_HERE}"
[ -z "$back" ] || echo "claude-sync: these mods, which this session loaded when it started, were removed from disk and are on disk again: ${back}. This session may still be running the copy it loaded. Run /reload-plugins to load the copy now on disk, or start a new session."
[ -z "$replaced" ] || echo "claude-sync: a pull replaced these mods after this session loaded them: ${replaced}. Unless Claude Code has said it reloaded them, this session is still running the earlier version: Claude Code does not reload a changed mod in a headless session, and in an interactive one it can hold or pause the reload. Run /reload-plugins to load the new version, or start a new session."
[ -z "$replaced_unknown" ] || echo "claude-sync: a pull replaced these mods, and this session has no record of which mods it loaded when it started, so whether they are running here is not known: ${replaced_unknown}. If their tools are in this session, it loaded them, and /reload-plugins loads the new version. If their tools are not here, they came after it started, and /reload-plugins will not load them. Starting a new session, or quitting and resuming this one in a new process (claude --resume), loads the new version either way."
[ -z "$appeared_unknown" ] || echo "claude-sync: these mods are on disk now and were not when this session last looked, and this session has no record of which mods it loaded when it started, so whether it ever loaded them is not known: ${appeared_unknown}. If their tools are in this session, it loaded them before they were taken off disk, and /reload-plugins loads the copy now on disk. If their tools are not here, it has not loaded them, and /reload-plugins will not load them. Starting a new session, or quitting and resuming this one in a new process (claude --resume), loads them either way."
[ -z "$removed" ] || echo "claude-sync: these mods were removed from disk after this session started: ${removed}. A new session runs without them; this one may still be running what it loaded."
[ -z "$removed_unloaded" ] || echo "claude-sync: these mods, which arrived after this session started and which it never loaded, were removed from disk again: ${removed_unloaded}. Nothing of them was running here, so there is nothing to do."
exit 0
