#!/usr/bin/env bash
#
# ar-review-start.sh: the start of a pull request review and its hand over to the reviewer.
#
# Sourced, never executed, and only by the files that start a review or settle one whose start has
# gone (lib/pr-review.sh, ai-review-nudge.sh), each after lib/ai-review-common.sh, whose
# AR_STATE_DIR it writes under. It is kept apart from that library because many hooks source the
# library, and the Slack drafts gate walks every function the library holds again in each of them
# (claude-config#5536). test-ai-review-on-push.sh fails when a file calls a function of this one
# without sourcing it, or sources it without calling one.
#
# Environment:
#   AR_HANDOVER_HOLD_SECONDS  how long a hand over may be held before it is taken back (default 120)

# Its own folder by parameter expansion, never dirname (claude-config#1104), as ai-review-common.sh
# finds it: the two are one folder, so this sets the value that library set.
AR_COMMON_DIR="${BASH_SOURCE[0]%/*}"; [ "$AR_COMMON_DIR" != "${BASH_SOURCE[0]}" ] || AR_COMMON_DIR=.
AR_COMMON_DIR="$(cd "${AR_COMMON_DIR:-/}" 2>/dev/null && pwd)"

# THE START OF A PULL REQUEST REVIEW (lib/pr-review.sh, claude-config#5410) runs in a process of its
# own, named in its pending marker (phase=starting) by pid and by that process's start time in the
# fixed form, the C locale and UTC0. ps prints a start time in the reader's own zone and language, so
# any other form makes a live start read as gone to a check run under another zone (#2828).
ar_proc_startc() {   # $1 = pid -> its start time in the fixed form, or nothing
  ( . "$AR_COMMON_DIR/merge-turn.sh" 2>/dev/null && turn_proc_start "$1" c )
}
ar__marker_field() {   # $1 = file, $2 = field
  awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' "$1" 2>/dev/null
}

# 0 when the process is no longer running: no process has its pid, or one that started at another
# time does. A pid or a start time that cannot be read says nothing either way, so it never makes a
# live process read as gone.
ar__proc_gone() {   # $1 = pid, $2 = its start time as recorded, in the fixed form
  local cur
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$1" 2>/dev/null || return 0
  [ -n "$2" ] || return 1
  cur="$(ar_proc_startc "$1")"
  [ -n "$cur" ] && [ "$cur" != "$2" ]
}
ar_start_gone() {   # $1 = pending marker: 0 when the start it names is no longer running
  ar__proc_gone "$(ar__marker_field "$1" starter)" "$(ar__marker_field "$1" starter_start)"
}

# THE HAND OVER. A start hands its head to the reviewer (writes the reviewer's marker over its own,
# then launches the reviewer) only while it holds <marker>.handover, and whoever takes a start's
# marker down holds the same file while it looks at the marker again and stops the start. So a start
# is never stopped between writing the reviewer's marker and launching the reviewer, and a marker a
# start has handed over is never taken down as the start's. The file names its holder by pid, start
# time and when it was taken. Every holder keeps it for seconds, so one whose holder is gone, or that
# is older than AR_HANDOVER_HOLD_SECONDS, is taken back: a holder that can never be proved gone (its
# start time unread, its pid reused) cannot keep a head waiting.
# Taking it back, giving it back, and the holder's writes to the marker (ar_handover_put,
# ar_handover_drop) each run under a kernel lock on <marker>.handover.guard and act only when the
# hand over file is still exactly the one judged or held. The kernel lets go of that lock when its
# holder dies, so no file left by a killed taker can let two takers in, and a holder whose file was
# taken back writes nothing to the marker. Never called inside $( ), whose $$ is the caller's.
AR_HANDOVER_HOLD="${AR_HANDOVER_HOLD_SECONDS:-120}"
case "$AR_HANDOVER_HOLD" in ''|*[!0-9]*) AR_HANDOVER_HOLD=120 ;; esac
AR_HANDOVER_HELD=""   # the hand over file this process holds, as written, or nothing
ar__text_field() {   # $1 = a file's text, $2 = field
  awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' <<< "$1"
}
ar__handover_stale() {   # $1 = a hand over file's text, $2 = now, $3 = seconds it may be held
  [ -n "$1" ] || return 1
  local tk
  tk="$(ar__text_field "$1" taken)"
  case "$tk" in ''|*[!0-9]*) ;; *) [ $(($2 - tk)) -gt "$3" ] && return 0 ;; esac
  ar__proc_gone "$(ar__text_field "$1" pid)" "$(ar__text_field "$1" start)"
}
# perl, because a shell has no lock the kernel takes back from a dead holder (lib/detached-start.sh
# takes one the same way). The hand over file is compared without its trailing newlines, as $( )
# reads it. Exit 0 when it acted, 1 when the file was not the one named, 2 when the guard could not
# be taken within the alarm set below (a setting, not a measurement), and 127 when there is no perl.
ar__handover_guarded() {   # $1 = take|give|put|drop|signal, $2 = marker, then: take mine judged; give held; put held from to; drop held file; signal held pid...
  perl -e '
    use Fcntl qw(:flock O_RDWR O_CREAT);
    my ($op, $m, @a) = @ARGV;
    my $lock = "$m.handover"; my $g = "$m.handover.guard";
    sysopen(my $gh, $g, O_RDWR | O_CREAT, 0600) or exit 2;
    utime(undef, undef, $g);
    $SIG{ALRM} = sub { exit 2 }; alarm 10;
    flock($gh, LOCK_EX) or exit 2;
    alarm 0;
    my $cur;
    if (open(my $fh, "<", $lock)) { local $/; $cur = <$fh>; close $fh; $cur = "" unless defined $cur; $cur =~ s/\n+\z//; }
    if ($op eq "take") {
      my ($mine, $judged) = @a;
      exit(link($mine, $lock) ? 0 : 1) unless defined $cur;
      exit 1 unless $cur eq $judged;
      exit(rename($mine, $lock) ? 0 : 1);
    }
    exit 1 unless defined $cur && $cur eq $a[0];
    exit(unlink($lock) ? 0 : 1) if $op eq "give";
    exit(rename($a[1], $a[2]) ? 0 : 1) if $op eq "put";
    exit((unlink($a[1]) || !-e $a[1]) ? 0 : 1) if $op eq "drop";
    if ($op eq "signal") { shift @a; kill("TERM", grep { /^[0-9]+$/ } @a); exit 0; }
    exit 2;
  ' "$@" 2>/dev/null
}
ar_handover_take() {   # $1 = pending marker -> 0 when this process now holds its hand over
  local lock="$1.handover" mine="$1.handover.$$" now text cur
  now="$(date +%s)"
  text="$(printf 'pid=%s\nstart=%s\ntaken=%s' "$$" "$(ar_proc_startc "$$")" "$now")"
  printf '%s\n' "$text" > "$mine" 2>/dev/null || { rm -f "$mine" 2>/dev/null; return 1; }
  if ln "$mine" "$lock" 2>/dev/null; then rm -f "$mine"; AR_HANDOVER_HELD="$text"; return 0; fi
  cur="$(cat "$lock" 2>/dev/null)"
  if ar__handover_stale "$cur" "$now" "$AR_HANDOVER_HOLD" && ar__handover_guarded take "$1" "$mine" "$cur"; then
    rm -f "$mine" 2>/dev/null; AR_HANDOVER_HELD="$text"; return 0
  fi
  rm -f "$mine" 2>/dev/null; return 1
}
# With no perl at all no process can take a hand over back (a take back needs it too), so a holder
# then gives back, or takes its marker down, by a look and a removal (the 127 arms below).
ar_handover_give() {   # $1 = pending marker; gives back only the hand over this process holds
  if [ -n "$AR_HANDOVER_HELD" ]; then
    ar__handover_guarded give "$1" "$AR_HANDOVER_HELD"
    [ $? = 127 ] && ar_handover_held "$1" && rm -f "$1.handover" 2>/dev/null
  fi
  AR_HANDOVER_HELD=""
  return 0
}
ar_handover_put() {   # $1 = pending marker, $2 = a file renamed onto it only while the hand over is held
  [ -n "$AR_HANDOVER_HELD" ] && ar__handover_guarded put "$1" "$AR_HANDOVER_HELD" "$2" "$1"
}
ar_handover_drop() {   # $1 = pending marker, removed only while the hand over is held
  [ -n "$AR_HANDOVER_HELD" ] || return 1
  ar__handover_guarded drop "$1" "$AR_HANDOVER_HELD" "$1"
  case $? in
    0) return 0 ;;
    127) ar_handover_held "$1" && rm -f "$1" 2>/dev/null ;;
    *) return 1 ;;
  esac
}
# Signals the processes named, in the same step as the look that this process still holds the hand
# over, so no take back can come between the look and the signal. 1 when it no longer holds it.
ar_handover_signal() {   # $1 = pending marker, then the process ids
  [ -n "$AR_HANDOVER_HELD" ] && ar__handover_guarded signal "$1" "$AR_HANDOVER_HELD" "${@:2}"
}
ar_handover_held() {   # $1 = pending marker: 0 while this process still holds its hand over
  [ -n "$AR_HANDOVER_HELD" ] && [ "$(cat "$1.handover" 2>/dev/null)" = "$AR_HANDOVER_HELD" ]
}

# Looked at again with the hand over held: the marker is still the start judged dead (the pid read
# before judging it) and still starting.
ar_start_marker_of() {   # $1 = pending marker, $2 = the starter judged
  [ "$(ar__marker_field "$1" phase)" = starting ] && [ "$(ar__marker_field "$1" starter)" = "$2" ]
}

# With the hand over held, settles the marker of a start judged gone: one left beside the head's
# record (the start wrote it, then could not take its marker down) is removed, and one with no record
# is taken down for the next check to start again. Anything else is left. 0 when it took one down.
ar_settle_gone_start() {   # $1 = pending marker, $2 = the starter judged, $3 = why, as a sentence
  local final="${1%.pending}"
  ar_start_marker_of "$1" "$2" || return 1
  if [ -e "$final" ]; then
    ar_handover_drop "$1" && rm -f "$final.startsaid.part" "$final.startlog" 2>/dev/null
    touch "$AR_STATE_DIR/.updated" 2>/dev/null || true
    return 1
  fi
  ar_take_down_start "$1" "$3"
}

# 0 when the start the marker names is provably still that process: its pid runs, with the start time
# the marker recorded.
ar_start_is_live() {   # $1 = pending marker
  local pid st cur
  pid="$(ar__marker_field "$1" starter)"; st="$(ar__marker_field "$1" starter_start)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  [ -n "$st" ] || return 1
  cur="$(ar_proc_startc "$pid")"
  [ -n "$cur" ] && [ "$cur" = "$st" ]
}

# Takes a start's marker down, never recording it abandoned (an abandoned record is one the pull
# request gate does not hold), so the next check starts it again. What the start last said and its
# error output are kept in <review>.startfail, first line the reason it was taken down, which the next
# check and the pull request gate name, and which stays until a start ends as a start should.
ar_take_down_start() {   # $1 = pending marker, $2 = why, as a sentence
  local final="${1%.pending}"
  # Only while the hand over is still this process's: one taken back from it meanwhile belongs to
  # whoever took it, and so do the marker and the start's files. The dead start's files are gathered
  # and cleared before its marker goes, so a check that finds no marker never has a new start's files
  # cleared under it.
  ar_handover_held "$1" || return 1
  {
    printf '%s\n' "$2"
    if [ -s "$final.startsaid.part" ]; then printf '\nWhat it said:\n'; cat "$final.startsaid.part"; fi
    if [ -s "$final.startlog" ]; then printf '\nIts error output:\n'; tail -n 40 "$final.startlog"; fi
  } > "$final.startfail.tmp" 2>/dev/null
  mv -f "$final.startfail.tmp" "$final.startfail" 2>/dev/null
  rm -f "$final.startsaid.part" "$final.startlog" "$final.startfail.tmp" 2>/dev/null
  ar_handover_drop "$1" || return 1
  touch "$AR_STATE_DIR/.updated" 2>/dev/null || true
}
