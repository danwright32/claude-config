#!/usr/bin/env bash
#
# gate-budget.sh: a gate's own time, kept inside the limit Claude Code gives its hook
# (claude-config#4715). Sourced, never executed.
#
# Claude Code ends a hook at the timeout its registration declares. A gate registered with
# onFailure "block" then refuses the call with "timed out; blocking because onFailure is block" and
# none of the gate's own words, so nothing says what the gate was reading or what to do next. A
# gate that sources this file ends its own run first, and says both. It refuses there as it always
# did: running out of time is never a pass.
#
# THREE NUMBERS the gate sets before it calls anything here, each a whole count of seconds from the
# moment its shell started. The clock is bash's own SECONDS, so reading it starts no process.
#   GB_LIMIT    the timeout the gate's registration declares. Only said, never counted to.
#   GB_STOP     the stop over the whole run, for a step that does not come back. It is earlier than
#               the limit by the time Claude Code's clock runs before the gate's own does (it starts
#               before the hook's shell exists) and by what the gate still does after it has
#               answered.
#   GB_BUDGET   what the gate's waits may use, earlier than the stop by the time a step needs to
#               write its own refusal. gb_left gives what is left of it, for a wait to be cut to,
#               so a wait that runs out is refused by its own step, in that step's words.
# And GB_NAME, the gate's file name, for what is said.
#
# HOW THE STOP WORKS. gb_supervise runs the rest of the gate, handed over as a function, in a
# shell of its own with its output going to files, and waits for it against a timer. When the run
# ends first, what it printed and its exit code are passed on unchanged. When the timer comes
# first, the run is ended and the gate's own function for the stop refuses, from GB_SAID, which
# names what the run was doing (gb_phase, written as the run goes) and how long the gate had run.
# A run that had already refused by then (gb_refused) is passed on as that refusal alone.
#
# WHAT IS ENDED AT THE STOP. The run's shell is killed, and everything it started is sent a
# hangup: the run is a process group of its own, so a step that never comes back does not stay
# behind, one more for each attempt. What was started under nohup ignores a hangup and goes on,
# which is how the lessons review's checker starts a review the next attempt is meant to find
# finished. A hangup, never a kill of the group, is what keeps that review. A process that takes
# a hangup over, or sits in another group or session, is not reached.
#
# The wait and the stop are builtins, so a Mac too busy to start a process still gets the refusal
# out. Setting the stop up takes mktemp, date and perl, once. Without one of them the run is not
# supervised, which is said on standard error, and Claude Code's limit is then all that bounds it.
#
# gb_supervise sets traps on EXIT, USR1, TERM, HUP and INT in the shell that calls it, and never
# returns. A gate with a trap of its own on one of those sets it inside the function it hands over.
#
# FOR A SUITE (L524), read only under the hooks' test marker, HOOK_TESTS_RUNNING=1, which no
# session's call carries. The first two can only end the gate's time sooner, which can only
# refuse, and the third changes nothing the gate decides:
#   <PREFIX>_BUDGET_SECONDS   a shorter GB_BUDGET, 0 included, so a case about a wait cut short
#                             does not wait a real budget out
#   <PREFIX>_STOP_WHEN        a file: the stop comes as soon as it exists, so a case about a step
#                             that does not come back stops on that step holding, not on this
#                             Mac's speed (L290)
#
#   <PREFIX>_BEAT_SECONDS     the interval of the line below, any whole number, 0 for no line
#
# A GATE THAT WAITS SAYS IT IS ALIVE (claude-config#4359). A gate that may wait minutes sets
# GB_BEAT_EVERY, a whole count of seconds, before it calls gb_supervise, and from then on a line
# goes to the gate's own standard error every that many seconds for as long as its run goes on:
# the time gone since the gate started, what the run is doing (the words of gb_phase) and the
# latest the gate answers. It is written as the run goes, never kept for the end, by one process
# beside the timer that holds nothing but the gate's standard error and ends by itself within a
# second of the gate going, so it cannot hold that open after the gate (L235). It decides nothing:
# a gate that sets no interval, or a Mac with no perl, gets no line and judges exactly the same.
# gb_beat_start and gb_beat_stop are the same line for a gate that keeps its own stop.
#
#   gb_test_settings <PREFIX>            reads the three settings above
#   gb_beat_setting <PREFIX>             reads the last of them alone, for a gate with a stop of its own
#   gb_beat_start <name> <started> <every> <by> <phase file>
#                                        starts the line: <started> in epoch seconds, <by> the
#                                        latest the gate answers, in seconds from its start
#   gb_beat_stop                         ends it
#   gb_left                              sets GB_LEFT: seconds of GB_BUDGET not yet gone, 0 at least
#   gb_phase <what the run is doing>     words that complete "while it was"; a builtin write
#   gb_supervise <run> <at the stop>     see above. <at the stop> reads GB_SAID, GB_PHASE,
#                                        GB_WAITED and GB_NO_CODE, and refuses
#   gb_run_printed                       at the stop: what the run had printed, to standard error
#   gb_refused                           in the run, once it has printed a refusal of its own and
#                                        before anything it still does (a ledger line): a stop
#                                        from then on passes that refusal on and adds no second

GB_DIR=""; GB_STOP_WHEN=""; GB_LEFT=0
GB_SAID=""; GB_PHASE=""; GB_WAITED=""; GB_NO_CODE=""
GB_BEAT_EVERY="${GB_BEAT_EVERY:-0}"; GB_BEAT_PID=""

# Only a gate that set an interval of its own is given a suite's: the setting never makes a gate
# speak that did not ask to.
gb_beat_setting() {   # $1 = the gate's prefix for its settings
  local name="${1}_BEAT_SECONDS" value
  case "${GB_BEAT_EVERY:-}" in ''|*[!0-9]*) GB_BEAT_EVERY=0 ;; esac
  GB_BEAT_EVERY="$((10#$GB_BEAT_EVERY))"
  [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ "$GB_BEAT_EVERY" -gt 0 ] || return 0
  value="${!name:-}"
  case "$value" in ''|*[!0-9]*) ;; *) GB_BEAT_EVERY="$((10#$value))" ;; esac
  return 0
}

# The parent it watches is the shell that calls this, which is the one whose standard error it
# writes to. It looks four times a second, so it is gone within that of its gate going, and it
# reads the clock each time, so a line is never late by more than that on a Mac that is busy.
gb_beat_start() {   # $1 = the gate's name  $2 = when the gate started, epoch seconds  $3 = seconds between lines  $4 = the latest it answers, seconds from its start  $5 = the file its run writes what it is doing to
  GB_BEAT_PID=""
  case "${2:-}:${3:-}:${4:-}" in *[!0-9:]*|:*|*::*|*:) return 0 ;; esac
  [ "$((10#$3))" -gt 0 ] || return 0
  command -v perl >/dev/null 2>&1 || return 0
  perl -e 'my ($pid, $t0, $every, $by, $phase, $name) = @ARGV;
    sub dur { my $s = shift; $s = 0 if $s < 0; return $s . "s" if $s < 60;
      my ($m, $r) = (int($s / 60), $s % 60); return $r ? $m . "m " . $r . "s" : $m . "m"; }
    my $next = $t0 + $every;
    while (getppid() == $pid) {
      my $now = time;
      if ($now >= $next) {
        my $what = "";
        if (open(my $f, "<", $phase)) { my $l = <$f>; close $f; if (defined $l) { chomp $l; $what = $l; } }
        $what = "running" if $what eq "";
        print STDERR $name . ": " . dur($now - $t0) . " so far. It is " . $what . ". It answers no later than " . dur($by) . " after it started.\n";
        $next += $every while $next <= $now;
      }
      select(undef, undef, undef, 0.25);
    }' "$$" "$((10#$2))" "$((10#$3))" "$((10#$4))" "${5:-}" "${1:-this gate}" </dev/null >/dev/null &
  GB_BEAT_PID=$!
  return 0
}

# KILL, which cannot be caught, and then waited for with standard error closed, since bash reports
# a job it reaps after a kill on its own standard error, which is where a gate's refusal goes.
gb_beat_stop() {
  [ -n "$GB_BEAT_PID" ] || return 0
  kill -KILL "$GB_BEAT_PID" 2>/dev/null
  wait "$GB_BEAT_PID" 2>/dev/null
  GB_BEAT_PID=""
  return 0
}

gb_test_settings() {   # $1 = the gate's prefix for its settings
  local name value
  GB_STOP_WHEN=""
  gb_beat_setting "$1"
  [ "${HOOK_TESTS_RUNNING:-}" = 1 ] || return 0
  name="${1}_BUDGET_SECONDS"; value="${!name:-}"
  case "$value" in
    ''|*[!0-9]*) ;;
    *) [ "$((10#$value))" -lt "$GB_BUDGET" ] && GB_BUDGET="$((10#$value))" ;;
  esac
  name="${1}_STOP_WHEN"; GB_STOP_WHEN="${!name:-}"
  return 0
}

gb_left() {
  GB_LEFT=$(( GB_BUDGET - SECONDS ))
  [ "$GB_LEFT" -gt 0 ] || GB_LEFT=0
}

gb_phase() {
  [ -n "$GB_DIR" ] && printf '%s\n' "$1" > "$GB_DIR/phase" 2>/dev/null
  return 0
}

gb_run_printed() {
  [ -n "$GB_DIR" ] && [ -s "$GB_DIR/err" ] || return 0
  printf '%s\n' "What the run of $GB_NAME had printed before its stop:" >&2
  cat "$GB_DIR/err" >&2 2>/dev/null
  return 0
}

gb_refused() {
  [ -n "$GB_DIR" ] && : > "$GB_DIR/refused" 2>/dev/null
  return 0
}

# The run's shell first, so the code the wait gives is the kill's. Until that wait the shell's
# process id stays its own, so the group signalled is the run's and no other. A process stopped by
# the terminal takes the hangup only once it is continued.
gb__end_run() {   # $1 = the run's shell, which leads its group
  kill -KILL "$1" 2>/dev/null
  kill -HUP -- "-$1" 2>/dev/null
  kill -CONT -- "-$1" 2>/dev/null
  return 0
}

gb_supervise() {   # $1 = the function that is the rest of the gate  $2 = the function that refuses at the stop
  local run="$1" at_stop="$2" body="" timer="" rc now end
  GB_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gate-budget.XXXXXXXX" 2>/dev/null)" || GB_DIR=""
  now="$(date +%s 2>/dev/null)" || now=""
  case "$now" in ''|*[!0-9]*) now="" ;; esac
  if [ -z "$GB_DIR" ] || [ ! -d "$GB_DIR" ] || [ -z "$now" ] || ! command -v perl >/dev/null 2>&1; then
    [ -n "$GB_DIR" ] && [ -d "$GB_DIR" ] && rm -rf "$GB_DIR"
    GB_DIR=""
    printf '%s: its own stop could not be set up (no temporary folder, no date or no perl), so this run is bounded only by the %ss Claude Code gives it (claude-config#4715).\n' "$GB_NAME" "$GB_LIMIT" >&2
    "$run"
    exit $?
  fi
  trap 'rm -rf "$GB_DIR"' EXIT
  printf '%s\n' "starting its run" > "$GB_DIR/phase"
  GB__STOPPED=""
  trap 'GB__STOPPED=1' USR1
  # Job control for the length of this one start makes the run's shell the leader of a process
  # group of its own. The run switches it off again, so what it starts stays in that group.
  set -m
  ( set +m; "$run" ) </dev/null > "$GB_DIR/out" 2> "$GB_DIR/err" &
  body=$!
  set +m
  # A polite stop of this shell ends the run and the timer with it: a timer left going would
  # later signal a process id that may by then be another process's.
  trap 'gb__end_run "$body"; kill -KILL "$timer" 2>/dev/null; gb_beat_stop; exit 2' TERM HUP INT
  # The timer is given the moment to stop at, never a length, so started late on a busy Mac it
  # does not stop late. It goes on signalling once a second for as long as this shell is its
  # parent, and ends only when it is killed: a signal bash handles before the wait below has
  # begun does not end that wait, and one signal that came then would be the only one
  # (claude-config#3333).
  end=$(( now - SECONDS + GB_STOP ))
  perl -e 'my ($end, $pid, $when) = @ARGV;
    if (length $when) { while (time < $end && ! -e $when) { select(undef, undef, undef, 0.1) } }
    else { my $d = $end - time; sleep $d if $d > 0 }
    while (getppid() == $pid && kill("USR1", $pid)) { sleep 1 }' \
    "$end" "$$" "$GB_STOP_WHEN" </dev/null >/dev/null 2>&1 &
  timer=$!
  gb_beat_start "$GB_NAME" "$(( end - GB_STOP ))" "$GB_BEAT_EVERY" "$GB_STOP" "$GB_DIR/phase"
  # Standard error is closed on each wait: bash reports a job it reaps after a kill on its own
  # standard error, which is where this gate's refusal goes.
  wait "$body" 2>/dev/null; rc=$?
  if [ -n "$GB__STOPPED" ]; then
    # The signal is ignored from here, never put back to its default, under which one already on
    # its way would end this shell before it had refused.
    trap '' USR1
    kill -KILL "$timer" 2>/dev/null
    gb__end_run "$body"
    wait "$body" 2>/dev/null; rc=$?
    wait "$timer" 2>/dev/null
  else
    kill -KILL "$timer" 2>/dev/null; wait "$timer" 2>/dev/null
    trap '' USR1
  fi
  # Ended only here, with the timer's signal ignored on both branches: a wait of its own between
  # the run's end and the test above would be one more moment for that signal to arrive in, after
  # the run's exit code had been read and before the branch was chosen.
  gb_beat_stop
  trap - TERM HUP INT
  # At the stop, the run's own answer stands only where bash hands over an exit code that can be
  # one: 0 to 126, from a run that ended by itself in the same moment. 137 is the kill above.
  # Anything else is bash having no code of the run's to give (it gives -1 or 127 for a child it
  # was handed the end of while it left the wait for the signal), which is no answer, and a gate
  # with no answer refuses.
  if [ -n "$GB__STOPPED" ] && { [ "$rc" -lt 0 ] || [ "$rc" -gt 126 ]; }; then
    # The run had answered, with a refusal, and was stopped in what it does after one. That
    # refusal is the answer: a second one beside it would say the gate judged nothing.
    if [ -e "$GB_DIR/refused" ]; then
      [ -s "$GB_DIR/out" ] && cat "$GB_DIR/out"
      [ -s "$GB_DIR/err" ] && cat "$GB_DIR/err" >&2
      exit 2
    fi
    GB_WAITED="$SECONDS"
    GB_PHASE=""; read -r GB_PHASE < "$GB_DIR/phase" 2>/dev/null
    GB_PHASE="${GB_PHASE:-starting its run}"
    if [ "$rc" -eq 137 ]; then
      GB_NO_CODE=""
      GB_SAID="$GB_NAME stopped itself ${GB_WAITED}s after it started, while it was $GB_PHASE. It stops no later than ${GB_STOP}s into the ${GB_LIMIT}s Claude Code gives it, so that it answers in its own words: ended at that limit, it would say nothing of why."
    else
      GB_NO_CODE="$rc"
      GB_SAID="$GB_NAME reached its stop ${GB_WAITED}s after it started, just as its run ended (it was $GB_PHASE), and the run's exit code did not reach it (bash gave $rc for the run), so it cannot say what the run answered. It stops no later than ${GB_STOP}s into the ${GB_LIMIT}s Claude Code gives it."
    fi
    "$at_stop"
    exit 2
  fi
  [ -s "$GB_DIR/out" ] && cat "$GB_DIR/out"
  [ -s "$GB_DIR/err" ] && cat "$GB_DIR/err" >&2
  exit "$rc"
}
