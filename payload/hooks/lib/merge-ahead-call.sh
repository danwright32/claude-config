#!/usr/bin/env bash
#
# merge-ahead-call.sh: how merge-when-ready.sh runs the merge line's script, lib/merge-ahead.sh, and
# what it keeps about those runs on this Mac (claude-config#4770). Sourced, never run. Every function
# takes the time as an argument, so the caller's injected clock decides, and none of them says
# anything: each sets the MAH_ variables its caller reads and words for a person.
#
# THE RULE IT KEEPS. The line's script is a child process run under a bound, and it can only ever
# add to a merge: whatever goes wrong with it (the file missing, a non zero exit, no answer inside
# the bound, anything on standard output but its one answer line) is a FAULT, and after a fault the
# caller merges exactly as it would with no line at all. Three faults running of one subcommand in
# one repository write a BREAKER there, good for 24 hours (a setting, not measured), and while it stands the script is not run
# for that repository at all. Each subcommand's faults are counted by themselves, and an answer the
# caller could read ends only that subcommand's run of them: a run asks the switch before anything
# else, so a count that every answer ended would never get past one for what is asked after it.
#
# SEVERAL RUNS AT ONCE in one repository are the ordinary case, so nothing here is shared between
# two of them unprotected: each run's script speaks to a file named for that run, the switch's
# record is read and written back under a lock (lib/pid-lock.sh), and the breaker and the mark that
# a lost switch was noted are each made by whichever run gets there first.
#
# WHAT IT KEEPS, under <the line's folder>/<owner>/<repo>/ (MWR_LINE_DIR, by default
# ~/.claude/state/merge-line, never synced; the same folder is handed to the script, so the two
# never disagree about where it is):
#   faults.<subcommand>
#             one line per fault of that subcommand since its last answer, "<epoch second> <why>"
#   breaker   "until <epoch second>", "since <epoch second>" and "why <the last fault>", made only by
#             the run whose fault was the third, so of several runs faulting together one writes it
#   switch    "last-clean <on|off>", "failed <failed reads running>" and "last-read <how> <epoch
#             second>": the outcome of each read of the repository's switch
#   stderr.<pid>
#             what the script printed for a person in the call that run is making now, read into a
#             fault's reason and removed after the call. One a killed run left is removed by the
#             next call, once its pid is gone
#   reuse-off "since <epoch second>": a run read that the repository's reuse is switched off, and
#             said so. Made by the first run to read it, removed by a run that stood on its ahead test
#
#   mah_init <owner/repo> <script> <bound in seconds>
#                             1, with MAH_DIR empty, for a name that is not exactly an owner and a
#                             name, so nothing is ever kept outside the line's folder
#   mah_breaker_look <breaker file> <now>
#                             what that file says at that time, changing nothing, so a reader that
#                             must write nothing (claude-sync status) reads a breaker by the rule
#                             the helper acts on. MAH_BREAKER_LOOK is none (no such file), standing
#                             or ended (MAH_UNTIL is its end) or unread (it is there and holds no
#                             end that can be believed, so MAH_UNTIL is empty); MAH_WHY is the reason
#                             it holds, or nothing
#   mah_why_said              prints MAH_WHY as the one sentence every place that says a standing
#                             breaker gives for it: the reason as the file's, or that it records none
#   mah_breaker <now>       0 while a breaker stands, with MAH_UNTIL and MAH_WHY; 1 when none does.
#                             MAH_BREAKER says what was found: none, standing, ended (it was removed,
#                             MAH_UNTIL is when it ended) or rewritten (it could not be believed, so
#                             it was written again to end 24 hours from now)
#   mah_run <now> <a gh token, or nothing> <subcommand> [arguments]
#                             0 with the answer line, less its "<subcommand>: ", in MAH_ANS. 1 on a
#                             fault, already counted as mah_fault counts one
#   mah_fault <now> <subcommand> <why>
#                             counts a fault: MAH_FAULT is why, MAH_COUNT how many of that
#                             subcommand's are now running (empty when it could not be recorded), and
#                             MAH_TRIPPED is 1 when this one wrote the breaker, with MAH_UNTIL and
#                             MAH_WHY
#   mah_ok <subcommand>       its answer was read: that subcommand's run of faults is over
#   mah_switch_read <now> <on|off> <clean|absent|failed|none>
#                             records one read of the switch. MAH_LAST_CLEAN is the last clean answer
#                             (empty when there has been none), MAH_SWITCH_LOST is how many failed
#                             reads are running when that reached MAH_SWITCH_FAILS in a repository
#                             whose last clean answer was on, set once for each such run of them, and
#                             MAH_SWITCH_UNKEPT is 1 when the record could not be written, or its
#                             lock not taken inside MAH_LOCK_SECONDS
#   mah_trip <now> <why>      writes the breaker at once (claude-config#4772), for a predicted hit
#                             that still ran in full: MAH_TRIPPED is 1 when this call wrote it, with
#                             MAH_UNTIL and MAH_WHY, and empty when one already stood
#   mah_reuse <now> <off|on>  what a head's checks showed of the repository's reuse switch
#                             (claude-config#5126). off: MAH_REUSE_FIRST is 1 for the call that made
#                             the reuse-off mark, so of every run that reads it one says it, and
#                             empty when the mark stood or could not be made. on: the mark is
#                             removed, so reuse switched off again later is said again
#   mah_missed <timings file> <K>
#                             THE MISSED RUN DETECTOR (claude-config#4772): over this Mac's own merges
#                             in the repository (its merged ledger, so the other Mac's merges are never
#                             counted), each joined to that merge's timing record by pull request and
#                             head. A merge the line should have handled and did not is one whose run
#                             was next behind the holder with no answer from the line (unhandled), or
#                             one with no timing record at all, since a writer that stopped is a miss,
#                             not silence. MAH_MISSED is how many of the latest merges running are
#                             misses; MAH_TALLY counts every merge by what the line did, correct
#                             declines and outside moves by their own names; MAH_MISS_NOTE is 1 once
#                             MAH_MISSED reaches K, set once for each run of them. A record from
#                             before the line kept its outcome (no line field) ends a run of misses
#                             and counts as before-line

# Its own folder by parameter expansion, never dirname (claude-config#1104, test-lib-self-locate.sh).
_MAH_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MAH_LIB" != "${BASH_SOURCE[0]}" ] || _MAH_LIB=.
# shellcheck source=bounded-run.sh
. "$_MAH_LIB/bounded-run.sh" 2>/dev/null
# shellcheck source=pid-lock.sh
. "$_MAH_LIB/pid-lock.sh" 2>/dev/null

# Settings, not measurements: how many faults running write a breaker, how long it stands, and how
# many failed reads running of a switch that was on are worth a note, and how long a run waits for
# the lock on the switch's record, which another run holds only for the moment it takes to write it.
MAH_FAULTS=3
MAH_BREAKER_SECONDS=86400
MAH_SWITCH_FAILS=3
MAH_LOCK_SECONDS=10

MAH_ROOT=""; MAH_DIR=""; MAH_SCRIPT=""; MAH_BOUND=""
MAH_ANS=""; MAH_FAULT=""; MAH_COUNT=""; MAH_TRIPPED=""; MAH_UNTIL=""; MAH_WHY=""; MAH_BREAKER=""
MAH_BREAKER_LOOK=""
MAH_LAST_CLEAN=""; MAH_SWITCH_LOST=""; MAH_SWITCH_UNKEPT=""

mah_init(){
  MAH_ROOT="${MWR_LINE_DIR:-$HOME/.claude/state/merge-line}"
  MAH_DIR=""; MAH_SCRIPT="$2"; MAH_BOUND="$3"
  # The same test lib/merge-ahead.sh puts to its --repo, so the two keep one folder or none.
  [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 1
  case "/$1/" in */./*|*/../*) return 1 ;; esac
  MAH_DIR="$MAH_ROOT/${1%%/*}/${1#*/}"
}

_mah_one_line(){ printf '%s' "${1//$'\n'/ }"; }

# The first line of a file that starts with a word, less that word. Read by the shell itself, with
# no pipeline whose reader could close early (test-pipefail-shortcircuit.sh).
_mah_field(){
  local line
  [ -f "$1" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$2 "*) printf '%s' "${line#"$2 "}"; return 0 ;; esac
  done < "$1" 2>/dev/null
  return 0
}
# A whole number of at most $2 digits with no leading zero, or nothing.
_mah_whole(){
  case "$1" in ''|*[!0-9]*|0?*) return 0 ;; esac
  [ "${#1}" -le "$2" ] || return 0
  printf '%s' "$1"
}

mah_breaker_look(){
  local f="$1" t="$2" u
  MAH_BREAKER_LOOK=none; MAH_UNTIL=""; MAH_WHY=""
  [ -e "$f" ] || return 0
  u="$(_mah_whole "$(_mah_field "$f" until)" 12)"
  MAH_WHY="$(_mah_field "$f" why)"
  # A stored end is believed only as a whole number no later than one full breaker from now.
  if [ -z "$u" ] || [ "$u" -gt $(( t + MAH_BREAKER_SECONDS )) ]; then
    MAH_BREAKER_LOOK=unread
    return 0
  fi
  MAH_UNTIL="$u"
  if [ "$t" -ge "$u" ]; then MAH_BREAKER_LOOK=ended; else MAH_BREAKER_LOOK=standing; fi
  return 0
}

# A breaker file holds its end and a reason, and nothing of how many faults wrote it: one written
# again from a file that could not be read was written by none. So the sentence gives the reason as
# the file's own and claims no more.
mah_why_said(){
  if [ -n "$MAH_WHY" ]; then printf 'Its breaker file records this reason: %s.' "${MAH_WHY%.}"
  else printf 'Its breaker file records no reason.'; fi
}

mah_breaker(){
  local t="$1" f="$MAH_DIR/breaker" u
  MAH_BREAKER=none
  mah_breaker_look "$f" "$t"
  case "$MAH_BREAKER_LOOK" in
    none) return 1 ;;
    unread)
      # Neither read as no breaker nor left to stand for ever: it is written again from now.
      u=$(( t + MAH_BREAKER_SECONDS ))
      [ -n "$MAH_WHY" ] || MAH_WHY="the breaker found there could not be read"
      { printf 'until %s\nsince %s\nwhy %s\n' "$u" "$t" "$MAH_WHY" > "$f.$$" && mv -f "$f.$$" "$f"; } 2>/dev/null
      MAH_BREAKER=rewritten; MAH_UNTIL="$u"
      return 0 ;;
    ended)
      rm -f "$f" 2>/dev/null
      MAH_BREAKER=ended
      return 1 ;;
  esac
  MAH_BREAKER=standing
  return 0
}

# The file a subcommand's faults are counted in. Anything but a plain name is counted as one other.
_mah_faults_file(){ case "$1" in ''|*[!a-z-]*) printf '%s' "$MAH_DIR/faults.other" ;; *) printf '%s' "$MAH_DIR/faults.$1" ;; esac; }

mah_fault(){
  local t="$1" why n f
  f="$(_mah_faults_file "$2")"
  why="$(_mah_one_line "$3")"
  MAH_FAULT="$why"; MAH_COUNT=""; MAH_TRIPPED=""
  mkdir -p "$MAH_DIR" 2>/dev/null
  { printf '%s %s\n' "$t" "$why" >> "$f"; } 2>/dev/null || return 0
  n="$(grep -c . "$f" 2>/dev/null)"
  case "$n" in ''|*[!0-9]*) return 0 ;; esac
  MAH_COUNT="$n"
  [ "$n" -ge "$MAH_FAULTS" ] || return 0
  # Made with noclobber: of several runs whose faults reach the count together, one writes it.
  if ( set -C; printf 'until %s\nsince %s\nwhy %s\n' "$(( t + MAH_BREAKER_SECONDS ))" "$t" "$why" > "$MAH_DIR/breaker" ) 2>/dev/null; then
    # The breaker stops every subcommand, so every count ends with it, or one left at two would trip
    # the next breaker on the first fault after this one ends, rather than the third.
    rm -f "$MAH_DIR"/faults.* 2>/dev/null
    MAH_TRIPPED=1; MAH_UNTIL=$(( t + MAH_BREAKER_SECONDS )); MAH_WHY="$why"
  elif [ -e "$MAH_DIR/breaker" ]; then
    # A breaker already stands for these faults: every count ends with it, as above.
    rm -f "$MAH_DIR"/faults.* 2>/dev/null
  fi
  return 0
}

mah_ok(){ rm -f "$(_mah_faults_file "$1")" 2>/dev/null; return 0; }

mah_run(){
  local t="$1" tok="$2" sub="$3" err said="" why old
  shift 2
  MAH_ANS=""
  [ -f "$MAH_SCRIPT" ] || { mah_fault "$t" "$sub" "$MAH_SCRIPT is missing"; return 1; }
  declare -F bounded_run >/dev/null || { mah_fault "$t" "$sub" "$_MAH_LIB/bounded-run.sh is missing, so the script cannot be run under a bound"; return 1; }
  mkdir -p "$MAH_DIR" 2>/dev/null
  # What a killed run left behind is removed once its pid is gone, and only then: a file whose run
  # may still be there is that run's to read.
  if declare -F pid_running >/dev/null; then
    for old in "$MAH_DIR"/stderr.*; do
      [ -f "$old" ] || continue
      case "${old##*.}" in ''|*[!0-9]*) continue ;; esac
      pid_running "${old##*.}"
      [ $? -ne 1 ] || rm -f "$old" 2>/dev/null
    done
  fi
  err="$MAH_DIR/stderr.$$"; { : > "$err"; } 2>/dev/null || err=/dev/null
  # What the script says for a person goes to a file, so standard output is its answer line alone.
  # The token, when one is passed, goes in the environment and never on a command line.
  if [ -n "$tok" ]; then
    GH_TOKEN="$tok" MWR_LINE_DIR="$MAH_ROOT" bounded_run "$MAH_BOUND" bash -c 'e="$1"; shift; exec bash "$@" 2>"$e"' _ "$err" "$MAH_SCRIPT" "$@"
  else
    MWR_LINE_DIR="$MAH_ROOT" bounded_run "$MAH_BOUND" bash -c 'e="$1"; shift; exec bash "$@" 2>"$e"' _ "$err" "$MAH_SCRIPT" "$@"
  fi
  if [ "$BOUNDED_RC" -ne 0 ]; then
    case "$BOUNDED_RC" in
      124) why="$sub did not answer within ${MAH_BOUND}s and was stopped" ;;
      *) why="$sub exited $BOUNDED_RC" ;;
    esac
    [ "$err" = /dev/null ] || { said="$(head -c 200 "$err" 2>/dev/null)"; rm -f "$err" 2>/dev/null; }
    mah_fault "$t" "$sub" "$why${said:+: $said}"
    return 1
  fi
  [ "$err" = /dev/null ] || rm -f "$err" 2>/dev/null
  case "$BOUNDED_OUT" in
    *$'\n'*) ;;
    "$sub: "?*) MAH_ANS="${BOUNDED_OUT#"$sub: "}"; return 0 ;;
  esac
  mah_fault "$t" "$sub" "$sub printed '${BOUNDED_OUT:0:120}', not its one answer line"
  return 1
}

# The record as it stands, into the caller's last and fails.
_mah_switch_load(){
  last=""; fails=0
  [ -f "$1" ] || return 0
  last="$(_mah_field "$1" last-clean)"; case "$last" in on|off) ;; *) last="" ;; esac
  fails="$(_mah_whole "$(_mah_field "$1" failed)" 6)"
  [ -n "$fails" ] || fails=0
}

mah_switch_read(){
  local t="$1" f="$MAH_DIR/switch" last="" fails=0
  MAH_LAST_CLEAN=""; MAH_SWITCH_LOST=""; MAH_SWITCH_UNKEPT=""
  case "$3" in
    clean|absent|failed) ;;
    *) _mah_switch_load "$f"; MAH_LAST_CLEAN="$last"; return 0 ;;
  esac
  mkdir -p "$MAH_DIR" 2>/dev/null
  # Read, changed and written back under one lock, so of several runs reading the switch at once
  # each one's read is counted. Without the lock nothing is written: the caller is told.
  if ! declare -F take_pid_lock >/dev/null || ! take_pid_lock "$f.lock" "$MAH_LOCK_SECONDS" 2>/dev/null; then
    _mah_switch_load "$f"
    [ "$3" != clean ] || last="$2"
    MAH_LAST_CLEAN="$last"; MAH_SWITCH_UNKEPT=1
    return 0
  fi
  _mah_switch_load "$f"
  case "$3" in
    clean) last="$2"; fails=0 ;;
    absent) fails=0 ;;
    failed) fails=$(( fails + 1 )) ;;
  esac
  MAH_LAST_CLEAN="$last"
  if { printf 'last-clean %s\nfailed %s\nlast-read %s %s\n' "$last" "$fails" "$3" "$t" > "$f.$$" && mv -f "$f.$$" "$f"; } 2>/dev/null; then
    if [ "$fails" -eq 0 ]; then
      rm -f "$f.noted" 2>/dev/null
    elif [ "$fails" -ge "$MAH_SWITCH_FAILS" ] && [ "$last" = on ] && ( set -C; : > "$f.noted" ) 2>/dev/null; then
      # Made with noclobber, and removed when a read answers, so one run of failed reads is noted once.
      MAH_SWITCH_LOST="$fails"
    fi
  else
    rm -f "$f.$$" 2>/dev/null
    MAH_SWITCH_UNKEPT=1
  fi
  rm -f "$f.lock" 2>/dev/null
  return 0
}

mah_trip(){
  local t="$1" why
  why="$(_mah_one_line "$2")"
  MAH_TRIPPED=""; MAH_UNTIL=""; MAH_WHY=""
  mkdir -p "$MAH_DIR" 2>/dev/null
  # Made with noclobber, as mah_fault makes it: a breaker already standing is left as it is.
  if ( set -C; printf 'until %s\nsince %s\nwhy %s\n' "$(( t + MAH_BREAKER_SECONDS ))" "$t" "$why" > "$MAH_DIR/breaker" ) 2>/dev/null; then
    rm -f "$MAH_DIR"/faults.* 2>/dev/null
    MAH_TRIPPED=1; MAH_UNTIL=$(( t + MAH_BREAKER_SECONDS )); MAH_WHY="$why"
  fi
  return 0
}

MAH_REUSE_FIRST=""
mah_reuse(){
  MAH_REUSE_FIRST=""
  [ -n "$MAH_DIR" ] || return 0
  if [ "$2" = on ]; then rm -f "$MAH_DIR/reuse-off" 2>/dev/null; return 0; fi
  mkdir -p "$MAH_DIR" 2>/dev/null
  # Made with noclobber, so of several runs reading it at once one says it.
  if ( set -C; printf 'since %s\n' "$1" > "$MAH_DIR/reuse-off" ) 2>/dev/null; then MAH_REUSE_FIRST=1; fi
  return 0
}

MAH_MISSED=""; MAH_TALLY=""; MAH_MISS_NOTE=""
mah_missed(){
  local tf="$1" k="$2" out
  MAH_MISSED=0; MAH_TALLY=""; MAH_MISS_NOTE=""
  [ -f "$MAH_DIR/merged.jsonl" ] || return 0
  # Each of this Mac's merges, oldest first, as what the line did for it.
  out="$(jq -R -r -n --slurpfile t <(if [ -f "$tf" ]; then jq -R -c 'fromjson? | select(type == "object")' "$tf" 2>/dev/null; fi) '
    [inputs | fromjson? | select(type == "object" and (.pr | type) == "number")] as $m
    | [$m[] | . as $x | ([$t[] | select(.pr == $x.pr and .head == $x.head)] | last) as $r
       | if $r == null then "no-record"
         elif ($r | has("line") | not) then "before-line"
         else ($r.line | tostring) end] as $o
    | ($o | reverse | (map(. == "no-record" or . == "unhandled") | index(false)) // length) as $run
    | "\($run) \($o | group_by(.) | map("\(.[0])=\(length)") | join(","))"' "$MAH_DIR/merged.jsonl" 2>/dev/null)" || { MAH_MISSED=""; return 1; }
  MAH_MISSED="${out%% *}"; MAH_TALLY="${out#* }"
  # A count that cannot be read is answered as such (1, no count), never as no misses.
  case "$MAH_MISSED" in ''|*[!0-9]*) MAH_MISSED=""; MAH_TALLY=""; return 1 ;; esac
  if [ "$MAH_MISSED" -lt "$k" ]; then rm -f "$MAH_DIR/missed.noted" 2>/dev/null; return 0; fi
  # Noted once for each run of misses, the mark removed once a merge breaks the run.
  ( set -C; : > "$MAH_DIR/missed.noted" ) 2>/dev/null && MAH_MISS_NOTE=1
  return 0
}
