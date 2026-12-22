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
# A GATE KILLED OUTRIGHT ends nothing itself, so its timer does (claude-config#4359): while it
# waits for the stop it looks, four times a second, for the gate's shell, and once that has gone
# it ends the run exactly as the stop would and then ends itself. A run left going would otherwise
# poll on to the end of its own waits with nothing left to hear its answer.
#
# The wait and the stop are builtins, so a Mac too busy to start a process still gets the refusal
# out. Setting the stop up takes mktemp, date and perl, once, and lib/own-group.sh beside this file,
# which starts the run (claude-config#5163). Without one of them the run is not supervised, which
# is said on standard error, and Claude Code's limit is then all that bounds it.
#
# gb_supervise sets traps on EXIT, USR1, TERM, HUP and INT in the shell that calls it, and never
# returns. A gate with a trap of its own on one of those sets it inside the function it hands over.
#
# A GATE TOLD TO END (a TERM, HUP or INT to the shell that called gb_supervise) ends its run as
# the stop does and exits 2, and its stop function is not called: there is nobody left to hear a
# refusal. A gate whose stop function also clears something away names a function for this case
# in GB_ON_SIGNAL, set after this file is loaded, which empties it, so the name is never the
# environment's. It is called once the run is ended and before this shell exits, and it must not
# wait on anything: whoever sent the signal may send a kill a second later.
#
# FOR A SUITE (L524), read only under the hooks' test marker, HOOK_TESTS_RUNNING=1, which no
# session's call carries. Each can only end the gate's time sooner, which can only refuse:
#   <PREFIX>_BUDGET_SECONDS   a shorter GB_BUDGET, 0 included, so a case about a wait cut short
#                             does not wait a real budget out
#   <PREFIX>_STOP_WHEN        a file: the stop comes as soon as it exists, so a case about a step
#                             that does not come back stops on that step holding, not on this
#                             Mac's speed (L290). One there before the run starts stops it
#                             before its first step, so the outcome never hangs on how soon
#                             the timer starts (claude-config#5441)
#
#   gb_test_settings <PREFIX>            reads the two settings above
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
GB_ON_SIGNAL=""; GB__BODY=""
. "${BASH_SOURCE[0]%/*}/own-group.sh" 2>/dev/null

gb_test_settings() {   # $1 = the gate's prefix for its settings
  local name value
  GB_STOP_WHEN=""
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

gb__said_stopped() {
  GB_NO_CODE=""
  GB_SAID="$GB_NAME stopped itself ${GB_WAITED}s after it started, while it was $GB_PHASE. It stops no later than ${GB_STOP}s into the ${GB_LIMIT}s Claude Code gives it, so that it answers in its own words: ended at that limit, it would say nothing of why."
}

gb_supervise() {   # $1 = the function that is the rest of the gate  $2 = the function that refuses at the stop
  local run="$1" at_stop="$2" body="" timer="" rc now end
  GB_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gate-budget.XXXXXXXX" 2>/dev/null)" || GB_DIR=""
  now="$(date +%s 2>/dev/null)" || now=""
  case "$now" in ''|*[!0-9]*) now="" ;; esac
  if [ -z "$GB_DIR" ] || [ ! -d "$GB_DIR" ] || [ -z "$now" ] || ! command -v perl >/dev/null 2>&1 \
    || ! declare -F og_start og_said >/dev/null 2>&1; then
    [ -n "$GB_DIR" ] && [ -d "$GB_DIR" ] && rm -rf "$GB_DIR"
    GB_DIR=""
    printf '%s: its own stop could not be set up (no temporary folder, no date, no perl or no lib/own-group.sh beside it), so this run is bounded only by the %ss Claude Code gives it (claude-config#4715).\n' "$GB_NAME" "$GB_LIMIT" >&2
    "$run"
    exit $?
  fi
  GB__BODY=""
  trap 'og_said "$GB_DIR/start" "$GB__BODY"; rm -rf "$GB_DIR"' EXIT
  printf '%s\n' "starting its run" > "$GB_DIR/phase"
  # A stop already asked for is answered here, before the run's first step. Left to the timer, a
  # run quicker than the timer's own start would answer first, and the stop would not come.
  if [ -n "$GB_STOP_WHEN" ] && [ -e "$GB_STOP_WHEN" ]; then
    GB_WAITED="$SECONDS"; GB_PHASE="starting its run"
    gb__said_stopped
    "$at_stop"
    exit 2
  fi
  GB__STOPPED=""
  trap 'GB__STOPPED=1' USR1
  if ! og_start "$GB_DIR/start" /dev/null "$GB_DIR/out" "$GB_DIR/err" "$run"; then
    trap - USR1
    printf '%s: its run could not be started in a process group of its own (the file for what bash says as it starts one could not be written), so this run is bounded only by the %ss Claude Code gives it (claude-config#5163).\n' "$GB_NAME" "$GB_LIMIT" >&2
    "$run"
    exit $?
  fi
  body="$OG_PID"; GB__BODY="$body"
  # A polite stop of this shell ends the run and the timer with it: a timer left going would
  # later signal a process id that may by then be another process's.
  trap 'gb__end_run "$body"; kill -KILL "$timer" 2>/dev/null; [ -z "$GB_ON_SIGNAL" ] || "$GB_ON_SIGNAL"; exit 2' TERM HUP INT
  # The timer is given the moment to stop at, never a length, so started late on a busy Mac it
  # does not stop late. It goes on signalling once a second for as long as this shell is its
  # parent, and ends only when it is killed: a signal bash handles before the wait below has
  # begun does not end that wait, and one signal that came then would be the only one
  # (claude-config#3333).
  #
  # Whenever it finds this shell is no longer its parent, it ends the run as gb__end_run does and
  # ends itself. The run is signalled only while its process id still leads a process group, which
  # the run's shell does for as long as it lives, so a number that has since gone to some other
  # process is all but never one this reaches.
  end=$(( now - SECONDS + GB_STOP ))
  perl -e 'my ($end, $pid, $when, $run) = @ARGV;
    sub gate_gone { return 0 if getppid() == $pid;
      if (getpgrp($run) == $run) { kill("KILL", $run); kill("-HUP", $run); kill("-CONT", $run) }
      exit 0 }
    my $tick = length $when ? 0.1 : 0.25;
    while (time < $end && !(length $when && -e $when)) { gate_gone(); select(undef, undef, undef, $tick) }
    while (1) { gate_gone(); last unless kill("USR1", $pid); sleep 1 }' \
    "$end" "$$" "$GB_STOP_WHEN" "$body" </dev/null >/dev/null 2>&1 &
  timer=$!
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
      gb__said_stopped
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
