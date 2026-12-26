#!/usr/bin/env bash
#
# suite-deadline.sh: a suite started DIRECTLY bounds its own wall clock, and takes its children with
# it when it is stopped (claude-config#444).
#
# Two gaps, one place. The runner waits on every suite with no deadline of its own, and a suite
# typed straight into a shell (which is how agents run them) has no runner at all, so a suite that
# waits without end holds whatever it started for as long as the Mac stays up. And a suite stopped
# by a signal to its own pid, which is what any caller with a deadline sends, died alone: bash with
# no handler for the signal simply exits, and everything it had started was orphaned. Reproduced on
# 2026-09-18 with test-run-all-tests.sh: stopped that way at its #165 section, it left its runner and
# three fixture suites looping `sleep 3600` at 0 percent CPU for as long as anybody let them, the
# shape of the 559 process pile found that afternoon.
#
# Sourced, then armed once, near the top of the suite. Every suite the runner runs does this, and
# test-suite-deadline.sh fails on one that does not (claude-config#465):
#
#   . "$DIR/lib/suite-deadline.sh" || { ...refuse to run unbounded... }
#   suite_deadline_arm || exit $?
#
# With no argument the suite takes SUITE_WALL_DEFAULT, ONE number for every suite, derived in
# DESIGN.md's measured numbers table from the slowest suite that takes it. A suite passes a number
# of its own only when it is measured to need a different one, and that number gets its own row.
#
# Arming starts a watchdog, OUTSIDE the suite's process tree, that does two things and exits by
# itself once the suite has gone however it went, removing the throwaway folder arming made for the
# suite's records as it does (claude-config#3253). A suite with no deadline gets a waiter instead,
# which kills nothing and only removes that folder once the suite has gone.
#
# It stops the suite once its wall clock passes the limit. It cannot simply signal it, and that is
# the whole difficulty: bash defers a trapped signal until the foreground command returns, and the
# suite this exists for is blocked in a foreground command that never returns. So it stops the suite,
# kills the tree UNDER it (which is what ends the blocked command), flags it with USR1, and lets it
# go again; the flag then runs, says why, and exits 124. The flag comes after the kill so the kill
# can never take what the flag's handler starts (claude-config#1454). A suite still alive after that is sent TERM
# and finally KILL, because a deadline that can be ignored is not one (L110).
#
# And it takes the suite's children with it when the suite is stopped from outside. A handler for
# TERM in the suite cannot do that, for the same reason: it waits for the blocked command. Measured
# while building this, 2026-09-18: a suite with a TERM trap, or with only an EXIT trap, which is
# every suite here because that is where scratch is removed, went on running with its child after
# TERM for as long as the child lived. So the watchdog remembers what the suite had started,
# refreshed every poll, and kills whatever of it is still running once the suite has gone, however
# it went (TERM between two commands, KILL, a crash). A process is killed only when it is alive
# under the same pid with the same command line it had in the suite's tree, or under the same pid
# with a changed one when the look that saw it was under a minute ago, which catches a child seen
# while still starting (lib/recorded-pid.sh, claude-config#1909). What can still slip
# through is anything started within the last poll before the suite died, which is the price of not
# rereading the process table continuously. A TERM that arrives while the suite is blocked is held
# by bash until the deadline breaks the block, so the deadline is also what bounds that case.
#
# Outside the tree on purpose, by a double fork. As a child it would be waited for by a bare `wait`,
# killed by the suite's own cleanup, and counted by every check that inspects what a suite started.
# Its output goes to /dev/null, because a watchdog holding the suite's stdout would keep any caller
# capturing it waiting until the watchdog left (L235).
#
# Environment, each read once and then removed, because it describes THIS run and a suite started
# by this one would otherwise read an injected start as its own (L169):
#   SUITE_WALL_TIMEOUT   seconds before the suite is stopped. 0 turns the watchdog off entirely,
#                        leaving only the waiter that removes the throwaway folder, if one was made.
#                        Defaults to the number the suite passes, or SUITE_WALL_DEFAULT when it
#                        passes none; DESIGN.md records and derives both.
#   SUITE_WALL_SCALE     a whole number above zero that multiplies the limit above, whichever it is,
#                        for one run (the nightly run at a shifted clock, whose preload slows every
#                        suite). Unset is 1. A suite with deadlines of its own reads it through
#                        suite_deadline_scale before arming, and multiplies those too.
#   SUITE_WALL_POLL      how often the watchdog looks (default 2, the same granularity as the sync
#                        suite's SUITE_POLL_INTERVAL).
#   SUITE_WALL_STARTED   the epoch second the clock is counted from. A seam, so a test can put a
#                        suite past its deadline without waiting it out (L524).
#   SUITE_WALL_PIDFILE   where the watchdog writes its own pid. A seam, so a test can prove it left.
#   SUITE_WALL_RECORD    where the watchdog writes its last clock reading each time it looks, and
#                        that it fired. run-all-tests.sh hands one to each suite, and its backstop
#                        quotes it when it stops a suite (#5699).
#   SUITE_WALL_RECORD_OF the suite that record is for. Only that suite, or a copy of it with the same
#                        text that it runs itself from, writes the record.

# Its own folder by parameter expansion, never dirname, which under a PATH without it gave the
# caller's folder (claude-config#1104, test-lib-self-locate.sh). The watchdog below, this file run
# rather than sourced, finds kill-tree.sh by it too.
_suite_deadline_dir="${BASH_SOURCE[0]%/*}"; [ "$_suite_deadline_dir" != "${BASH_SOURCE[0]}" ] || _suite_deadline_dir=.
_suite_deadline_dir="$(cd "${_suite_deadline_dir:-/}" && pwd)"
# The one limit every suite takes unless it passes its own (claude-config#465). Its derivation is
# the DESIGN.md row; test-suite-deadline.sh reads it from this line, so keep it on one line. Not
# read from the environment: for one run, SUITE_WALL_TIMEOUT replaces it and SUITE_WALL_SCALE
# multiplies whichever limit a suite arms.
SUITE_WALL_DEFAULT=1200

_suite_deadline_expired(){
  # How busy the machine was when the deadline passed (claude-config#1330). On 2026-10-18 seven
  # suites ran past their deadlines in one full run at a load average of about 30 on 12 cores, and
  # all seven passed when run again: on a machine that busy a suite starved of the processor cannot
  # be told from one that waits without end, so a red there is not a measurement (L411). Read
  # through the one shared reader and judged by its one predicate, the rule #1259 set for the sync
  # suite's cost guards (L370, L655): busy only when the load BEYOND this suite's own share of the
  # run (HOOK_TESTS_SLOTS, handed to it by the runner, 1 when it was started directly) is more than
  # the machine has cores. Everything that cannot be read is NOT busy, so it stays a FAIL: busy
  # excuses a failure, and nothing unreadable may excuse one (L90).
  local _sd_load="" _sd_cores="" _sd_own="${HOOK_TESTS_SLOTS:-1}" _sd_reader="${BASH_SOURCE[0]%suite-deadline.sh}./load-average.sh"
  if [ -f "$_sd_reader" ] && . "$_sd_reader" 2>/dev/null; then
    _sd_load="$(load_average_one_minute)"
    _sd_cores="$(load_average_cores)"
    if load_average_busy "$_sd_load" "$_sd_cores" "$_sd_own"; then
      echo "STOPPED, UNMEASURED: $_suite_deadline_label ran past its own wall clock of ${_suite_deadline_limit}s and was stopped, at a load average of $_sd_load on $_sd_cores cores ($_sd_own of it this suite's own share), more than the machine has cores beyond that share (claude-config#1330)."
      echo "  On a machine that busy a suite that was only starved cannot be told from one that waits without end, so this is NOT judged as a failure. Every process it had started was killed and nothing after that step ran."
      echo "  Run it again on its own on a quieter machine to judge it."
      # The agreed line the runner reads (run-all-tests.sh), one line, carrying what was measured.
      echo "SUITE-DEADLINE-UNMEASURED stopped at its ${_suite_deadline_limit}s wall clock at a load average of $_sd_load on $_sd_cores cores, more than the machine has cores beyond its own share of $_sd_own"
      _suite_deadline_stop
    fi
  fi
  # Printed on stdout, where the runner collects a suite's FAIL lines, so the reason reaches the
  # report rather than only a terminal nobody is watching (L148).
  echo "FAIL: $_suite_deadline_label ran past its own wall clock of ${_suite_deadline_limit}s and was stopped (SUITE_WALL_TIMEOUT)."
  echo "  Something in it waited without end, so every process it had started was killed and nothing after that step ran."
  echo "  Run it again on its own to see where it stops; raise SUITE_WALL_TIMEOUT only if it is genuinely slower now."
  # The load it was judged at, so the reader knows load was looked at and why it excused nothing (L11).
  if [ ! -f "$_sd_reader" ]; then
    echo "  The load average could not be read ($_sd_reader is missing), so this is judged as a failure rather than excused as load."
  elif [ -z "$_sd_load" ]; then
    echo "  The load average could not be read, so this is judged as a failure rather than excused as load."
  elif [ -z "$_sd_cores" ]; then
    echo "  The load average was $_sd_load, but the core count could not be read, so this is judged as a failure rather than excused as load."
  else
    case "$_sd_own" in
      *[!0-9.]*) echo "  The load average was $_sd_load on $_sd_cores cores, but this suite's own share (HOOK_TESTS_SLOTS='$_sd_own') is not a number, so the load beyond it could not be judged and this is a failure rather than excused as load." ;;
      *) echo "  The load average was $_sd_load on $_sd_cores cores ($_sd_own of it this suite's own share), not more than the machine has cores beyond that share, so this is not excused as load." ;;
    esac
  fi
  _suite_deadline_stop
}

_suite_deadline_stop(){
  trap - USR1
  bash "$_suite_deadline_dir/kill-tree.sh" "$$" 2>/dev/null || true
  # The suite's own EXIT trap runs on the way out, which is where its scratch is removed.
  exit 124
}

# The throwaway folder arming made, removed once the suite that armed it has gone
# (claude-config#3253). Only a folder carrying the name arming gives one, so a path that came back
# empty or wrong can never take anything else with it.
_suite_deadline_remove_isolated(){
  case "${1:-}" in
    */claude-sync-suite-work.isolated.*) [ -d "$1" ] && [ ! -L "$1" ] && rm -rf "$1" ;;
  esac
  return 0
}

# suite_deadline_scale: prints SUITE_WALL_SCALE, the factor this run multiplies every wall limit by,
# or 1 when it is unset; says why and returns 2 when it is not a whole number above zero.
suite_deadline_scale(){
  local scale
  if [ -z "${SUITE_WALL_SCALE+set}" ]; then
    echo 1
    return 0
  fi
  if ! . "${BASH_SOURCE[0]%suite-deadline.sh}./whole-number.sh" 2>/dev/null; then
    echo "$(basename "$0"): SUITE_WALL_SCALE is set, and lib/whole-number.sh, which reads it, could not be loaded from $_suite_deadline_dir. Refusing to run rather than guessing how far to stretch every limit." >&2
    return 2
  fi
  if ! scale="$(whole_above_zero "$SUITE_WALL_SCALE")"; then
    echo "$(basename "$0"): SUITE_WALL_SCALE='$SUITE_WALL_SCALE' is not a whole number above zero. Refusing to run rather than guessing how far to stretch every limit. Leave it unset for none." >&2
    return 2
  fi
  echo "$scale"
}

suite_deadline_arm(){   # [$1] = the suite's own limit in seconds, when it is not SUITE_WALL_DEFAULT
  local limit="${SUITE_WALL_TIMEOUT-${1:-$SUITE_WALL_DEFAULT}}" poll="${SUITE_WALL_POLL:-2}" started="${SUITE_WALL_STARTED:-}"
  local isolated="" scale
  local pidfile="${SUITE_WALL_PIDFILE:-}" record="${SUITE_WALL_RECORD:-}"
  if [ -z "${SUITE_WALL_RECORD_OF:-}" ]; then record=""
  elif [ "$SUITE_WALL_RECORD_OF" != "$0" ] && ! cmp -s "$0" "$SUITE_WALL_RECORD_OF" 2>/dev/null; then record=""
  fi
  scale="$(suite_deadline_scale)" || return 2
  unset SUITE_WALL_TIMEOUT SUITE_WALL_POLL SUITE_WALL_STARTED SUITE_WALL_PIDFILE SUITE_WALL_SCALE SUITE_WALL_RECORD \
    SUITE_WALL_RECORD_OF
  _suite_deadline_label="$(basename "$0")"
  # Refused rather than guessed at. This decides whether a suite is killed, and an unreadable value
  # must not quietly mean either "never" or "at once" (L50).
  case "$limit" in
    ''|*[!0-9]*)
      echo "$_suite_deadline_label: SUITE_WALL_TIMEOUT='$limit' is not a whole number of seconds. Refusing to run rather than guessing when to stop. Set it to 0 to turn the deadline off." >&2
      return 2 ;;
  esac
  [ "$scale" -eq 1 ] || limit=$(( 10#$limit * scale ))
  case "$poll" in
    ''|*[!0-9.]*|*.*.*|.)
      echo "$_suite_deadline_label: SUITE_WALL_POLL='$poll' is not a number of seconds. Refusing to run rather than guessing how often to look." >&2
      return 2 ;;
  esac
  case "$started" in
    '') started="$(date +%s)" ;;
    *[!0-9]*)
      echo "$_suite_deadline_label: SUITE_WALL_STARTED='$started' is not an epoch second. Refusing to run rather than counting from a time nobody can read." >&2
      return 2 ;;
  esac
  # The runner hands every suite throwaway records (lib/suite-isolation.sh lists them), and a suite
  # typed straight into a shell had no runner, so it read and wrote the live ones: on 2026-10-24
  # three suites failed overnight on the live sleep record (claude-config#1729), and
  # test-gates-fail-closed.sh wrote 123 fixture rows into the real record of wrapped command
  # refusals (#2126, #2156). So arming hands a suite the same seams, each one nothing has set yet,
  # in one folder of its own, removed once the suite has gone (below), and named so claude-sync's
  # scratch sweep still reclaims one that outlives that. Under the runner every
  # seam is already set and no folder is made. A suite ABOUT one of them unsets it after arming.
  # Here rather than at source time: only suites arm, and claude-sync sources this file too.
  . "${BASH_SOURCE[0]%suite-deadline.sh}./suite-isolation.sh" || {
    echo "$_suite_deadline_label: lib/suite-isolation.sh is missing, so this suite would write into the real records. Refusing to run." >&2
    return 2
  }
  # Bytecode off for whatever the suite runs, as the runner does (claude-config#2751); a suite whose
  # check is about bytecode unsets it after arming.
  suite_isolation_no_bytecode
  # And none of git's repository settings, so a suite run alone from a git hook makes its fixture
  # checkouts in their own folders, not in the hook's repository (claude-config#5058). A suite about
  # them sets its own after arming.
  suite_isolation_no_git_repo
  if ! suite_isolation_complete; then
    isolated="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-suite-work.isolated.XXXXXXXX" 2>/dev/null)" || isolated=""
    suite_isolate "$isolated" unset || {
      _suite_deadline_remove_isolated "$isolated"
      echo "$_suite_deadline_label: no throwaway folder could be made for its records ('$isolated'), so this suite would write into the real ones. Refusing to run." >&2
      return 2
    }
  fi
  # The folder is removed by a process of its own once the suite has gone, never by a trap in the
  # suite (claude-config#3253): a suite sets its own EXIT trap after arming, which would replace one
  # set here, and no trap runs for a suite killed outright. Until this, nothing but claude-sync's
  # sweep of scratch four hours old removed one, and this Mac held 1,687 on 2026-11-19. With a
  # deadline the watchdog below does it as it ends; with none, a waiter that kills nothing does.
  #
  # Each is started with job control on for that one start (set -m), which makes it the leader of
  # a process group of its own: it outlives the suite by up to one poll, and in the suite's group
  # it read as a process the suite left running, which lib/run-with-limit.sh stops, failing a
  # passing suite with 123 (claude-config#4763). Job control in a non interactive shell changes no
  # terminal: a background start is given none.
  if [ "$limit" -eq 0 ]; then
    [ -z "$record" ] || printf 'clock=%s started=%s limit=0\n' "$started" "$started" > "$record" 2>/dev/null
    [ -n "$isolated" ] && ( set -m; bash "$_suite_deadline_dir/suite-deadline.sh" --reap "$$" "$isolated" "$poll" \
      </dev/null >/dev/null 2>&1 & )
    return 0
  fi
  _suite_deadline_limit="$limit"
  trap '_suite_deadline_expired' USR1
  # Safe as it is (#1989): started by a subshell that ends at once, so the watchdog is never the
  # suite's child and its exit cannot interrupt anything the suite writes (L1035).
  ( set -m; bash "$_suite_deadline_dir/suite-deadline.sh" --watch "$$" "$limit" "$started" "$poll" "$pidfile" "$isolated" "$record" \
      </dev/null >/dev/null 2>&1 & )
  return 0
}

# How the waiter and the watchdog below look at the suite, when this file is RUN rather than
# sourced: through pid_running (pid-lock.sh), whose third answer, could not tell, is what kill -0
# gives for a suite this shell may not signal, under a sandbox that refuses signals. Could not tell
# is taken as still running: the suite is watched on to its deadline and its folder is kept, and a
# suite that has gone still reads as gone, since kill -0 of a pid nobody holds says so even there.
# A copy with no pid-lock.sh beside it reads a refusal as gone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  # shellcheck source=pid-lock.sh
  . "$_suite_deadline_dir/pid-lock.sh" 2>/dev/null
  command -v pid_running >/dev/null 2>&1 || pid_running(){ kill -0 "$1" 2>/dev/null || return 1; }
  _suite_deadline_not_gone(){ pid_running "$1"; [ "$?" -ne 1 ]; }
fi

# The waiter for a suite with no deadline, when this file is RUN rather than sourced: it waits for
# the suite to go and removes the folder arming made for it, and touches nothing else.
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = "--reap" ]; then
  while _suite_deadline_not_gone "$2"; do sleep "${4:-2}"; done
  _suite_deadline_remove_isolated "${3:-}"
  exit 0
fi

# The watchdog itself, when this file is RUN rather than sourced.
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = "--watch" ]; then
  target="$2"; limit="$3"; started="$4"; poll="$5"; pidfile="${6:-}"; isolated="${7:-}"; record="${8:-}"
  # However the watch ends, its throwaway folder goes too once the suite has (#3253), and not while
  # the suite still runs, as it would if the watchdog itself were signalled.
  trap '_suite_deadline_not_gone "$target" || _suite_deadline_remove_isolated "$isolated"' EXIT
  # Seconds a stopped suite is given at each step of the escalation below, what twenty polls were at
  # the default poll of 2. Not tied to the poll, which tests shorten (claude-config#1454).
  grace=40
  [ -n "$pidfile" ] && printf '%s\n' "$$" > "$pidfile"
  # The shared rule for a process seen moments ago whose command line cannot vouch for it
  # (claude-config#1909). A copy of this file with no recorded-pid.sh beside it, as some fixtures
  # make, matches by command line alone, which kills less and never more.
  # shellcheck source=recorded-pid.sh
  . "$_suite_deadline_dir/recorded-pid.sh" 2>/dev/null
  command -v recorded_pid_young >/dev/null 2>&1 || recorded_pid_young(){ return 1; }
  table(){ ps -axo pid=,ppid=,command= 2>/dev/null; }
  # "pid<TAB>command" for every descendant of $1, read from the process table on stdin.
  descendants(){
    awk -v root="$1" '
      { pid = $1; pp = $2; $1 = ""; $2 = ""; sub(/^ +/, ""); parent[pid] = pp; cmd[pid] = $0 }
      END {
        # Bounded passes rather than recursion, so a table read while things exit cannot loop.
        want[root] = 1
        for (pass = 0; pass < 64; pass++) {
          grew = 0
          for (p in parent) if (!(p in want) && (parent[p] in want)) { want[p] = 1; grew = 1 }
          if (!grew) break
        }
        for (p in want) if (p != root) printf "%s\t%s\n", p, cmd[p]
      }'
  }
  known=""; known_at=""
  while _suite_deadline_not_gone "$target"; do
    now="$(date +%s)"
    [ -z "$record" ] || printf 'clock=%s started=%s limit=%s\n' "$now" "$started" "$limit" > "$record" 2>/dev/null
    if [ $(( now - started )) -ge "$limit" ]; then
      [ -z "$record" ] || printf 'clock=%s started=%s limit=%s fired\n' "$now" "$started" "$limit" > "$record" 2>/dev/null
      # Stopped while its tree is walked, so it cannot start a replacement for what is killed
      # underneath it, which is the race lib/kill-tree.sh records (#174).
      kill -STOP "$target" 2>/dev/null
      bash "$_suite_deadline_dir/kill-tree.sh" "$target" 2>/dev/null
      # Flagged only now, with its tree gone and itself still stopped, so the handler cannot start
      # before the kill is over (claude-config#1454). Flagged first, as it was, a watchdog descheduled
      # before its STOP (a loaded machine does that) let the handler start reading the load, and the
      # kill took that reading: the figure came back unreadable and a stop that had to be UNMEASURED
      # was a FAIL. Seen at a load average of 42, and 1 in 200 runs at 170. The signal waits, pending,
      # and the handler runs as soon as the suite is let go and its killed command has returned.
      kill -USR1 "$target" 2>/dev/null
      kill -CONT "$target" 2>/dev/null
      # How long the flagged suite has to finish its handler before TERM, and then before KILL:
      # SECONDS on the clock, never a count of polls (claude-config#1454). Twenty polls was 40
      # seconds at the default poll and ONE second wherever a test shortened the poll to look
      # quickly, so a handler slowed by load past a second was killed before it said anything (2 of
      # 800 runs under load ended 143 with no line, measured 2026-10-21). A suite that finishes
      # waits none of it.
      grace_until=$(( $(date +%s) + grace ))
      while _suite_deadline_not_gone "$target" && [ "$(date +%s)" -lt "$grace_until" ]; do sleep "$poll"; done
      kill -TERM "$target" 2>/dev/null
      grace_until=$(( $(date +%s) + grace ))
      while _suite_deadline_not_gone "$target" && [ "$(date +%s)" -lt "$grace_until" ]; do sleep "$poll"; done
      kill -KILL "$target" 2>/dev/null
      # Until it has gone, so the EXIT trap above finds it gone and takes its folder (#3253).
      grace_until=$(( $(date +%s) + grace ))
      while _suite_deadline_not_gone "$target" && [ "$(date +%s)" -lt "$grace_until" ]; do sleep "$poll"; done
      exit 0
    fi
    # Kept only when the suite was not gone AFTER the table was read (could not tell counts as not
    # gone, so a suite this shell may not signal still has its children remembered). A table read just after it
    # died shows its children already handed to init, so it has no descendants at all, and taking
    # that as the snapshot left the sweep below nothing to kill: seen as an intermittent failure of
    # the suite's own check before this was added (L203).
    # Its time taken BEFORE the read, so every process in it was running at least that long ago.
    seen_at="$(date +%s)"
    seen="$(table | descendants "$target")"
    _suite_deadline_not_gone "$target" && { known="$seen"; known_at="$seen_at"; }
    # What it has seen, beside the pidfile, so a test can wait until the watchdog knows a child
    # rather than guessing how long that takes (L290).
    [ -n "$pidfile" ] && printf '%s\n' "$known" > "$pidfile.seen"
    sleep "$poll"
  done
  # The suite has gone. Whatever it had started that is still running under the same pid and the
  # same command line is an orphan of it, and so is anything that orphan has started since.
  #
  # So is one whose command line has CHANGED, when the look that saw it was moments ago
  # (claude-config#1909). A child caught in its first instant shows no command line on Linux, inside
  # execve, and its parent's on both systems, between fork and exec; read a moment later it shows
  # what it runs, and was judged somebody else's process and left running for ever: the misreading
  # PR #1897 found in the scanners gate. A pid seen running moments ago cannot have been handed to
  # another process since, by the one rule lib/recorded-pid.sh holds. The look kept is the last one
  # before the suite went, a poll ago, so only a poll longer than that rule's minute falls back to
  # the command line alone.
  [ -n "$known" ] || exit 0
  now_table="$(table)"
  # Through the environment rather than -v, which would expand backslashes in a command line and
  # refuse the newlines between the rows.
  matched="$(printf '%s\n' "$now_table" | SUITE_DEADLINE_KNOWN="$known" awk '
    BEGIN { n = split(ENVIRON["SUITE_DEADLINE_KNOWN"], rows, "\n"); for (i = 1; i <= n; i++) { t = index(rows[i], "\t"); if (t) was[substr(rows[i], 1, t - 1)] = substr(rows[i], t + 1) } }
    { pid = $1; $1 = ""; $2 = ""; sub(/^ +/, ""); if (pid in was) print pid, (was[pid] == $0 ? "same" : "changed") }')"
  doomed=""
  while read -r p how; do
    [ -n "$p" ] || continue
    if [ "$how" = same ] || recorded_pid_young "$p" "$known_at"; then doomed="$doomed $p"; fi
  done <<< "$matched"
  [ -n "$doomed" ] || exit 0
  for p in $doomed; do kill -STOP "$p" 2>/dev/null; done
  for p in $doomed; do
    for c in $(printf '%s\n' "$now_table" | descendants "$p" | cut -f1); do kill -KILL "$c" 2>/dev/null; done
    kill -KILL "$p" 2>/dev/null
  done
  exit 0
fi
