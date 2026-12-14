# run-clock.sh: the clock run-all-tests.sh reads every duration on, each suite's time, its progress
# lines and a recheck's wait (claude-config#4987). Sourced; defines run_clock and run_clock_check.
#
# Linux's /proc/uptime where it can be read, by the shell's own read, so a reading costs no process.
# It never steps with the date, and a time preload cannot move it, since it is a file. Under
# libfaketime bash's own SECONDS read the real clock for a process's first ten seconds and the
# shifted one after: bash answers the preload's getenv from its variable table, which does not hold
# FAKETIME yet when bash first reads the time, and libfaketime keeps that answer for ten seconds. So
# the suites a shifted run launched at once were recorded at a year. Where there is no /proc/uptime
# (the Mac, whose system shell no preload reaches) the clock is SECONDS.
#
# HOOK_TESTS_RUN_CLOCK names a file read in place of /proc/uptime, a seam for tests, which
# run_clock_check refuses unless it holds a reading.

RUN_CLOCK_FILE="${HOOK_TESTS_RUN_CLOCK:-/proc/uptime}"

run_clock_file_read(){   # sets _rc_now from RUN_CLOCK_FILE, or returns 1 when it holds no reading
  local _rc_u=""
  { [ -r "$RUN_CLOCK_FILE" ] && read -r _rc_u _ < "$RUN_CLOCK_FILE"; } 2>/dev/null || return 1
  _rc_u="${_rc_u%%.*}"
  case "$_rc_u" in ''|*[!0-9]*) return 1 ;; esac
  _rc_now="$_rc_u"
}

# Which clock is decided ONCE, here: a reading that later fails says so and gives no reading, never
# one from SECONDS, since a time taken between two clocks is the fault this file exists to end.
if run_clock_file_read; then RUN_CLOCK_KIND=file; else RUN_CLOCK_KIND=seconds; fi

run_clock(){   # run_clock -> sets _rc_now to whole seconds on the run's clock; empty, and 1, when unread
  if [ "$RUN_CLOCK_KIND" = seconds ]; then _rc_now="$SECONDS"; return 0; fi
  run_clock_file_read && return 0
  _rc_now=""
  echo "run-all-tests: the run clock, $RUN_CLOCK_FILE, could not be read, so a time that needed this reading is not measured; it is never read from another clock." >&2
  return 1
}

# run_clock_since <start reading> -> sets _rc_since to the seconds since it on the run's clock, or
# empty, and 1, when either reading is missing.
run_clock_since(){
  _rc_since=""
  run_clock || return 1
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  _rc_since=$(( _rc_now - $1 ))
}

# run_clock_words <seconds, or empty> -> a duration read on the run clock, as a sentence says it:
# `12s`, or, for no reading, words saying so, never a number nobody read. Every message that says
# how long something took on the run clock takes its words from here.
run_clock_words(){
  case "${1:-}" in
    ''|*[!0-9]*) printf '%s' "a time the run clock could not read" ;;
    *) printf '%ss' "$1" ;;
  esac
}

# run_clock_check: 0 when HOOK_TESTS_RUN_CLOCK is unset or names a file holding a reading; otherwise
# says why on stderr and returns 1, so a seam nobody can read is refused rather than replaced by
# another clock unseen (L50).
run_clock_check(){
  local _rc_u=""
  [ -n "${HOOK_TESTS_RUN_CLOCK:-}" ] || return 0
  if [ ! -r "$HOOK_TESTS_RUN_CLOCK" ] || ! read -r _rc_u _ < "$HOOK_TESTS_RUN_CLOCK" 2>/dev/null; then
    echo "run-all-tests: HOOK_TESTS_RUN_CLOCK='$HOOK_TESTS_RUN_CLOCK' cannot be read. Refusing rather than timing every suite by another clock instead." >&2
    return 1
  fi
  case "${_rc_u%%.*}" in
    ''|*[!0-9]*)
      echo "run-all-tests: HOOK_TESTS_RUN_CLOCK='$HOOK_TESTS_RUN_CLOCK' holds '$_rc_u', not a reading in seconds as /proc/uptime gives one. Refusing rather than timing every suite by another clock instead." >&2
      return 1 ;;
  esac
}
