#!/usr/bin/env bash
#
# run-all-tests.sh: run every test suite in this repo and report one verdict.
#
# The suites are discovered from disk (`test-*.sh`), never from a list kept here.
# A hand written list would only ever run the suites someone remembered to add,
# so a new suite could sit unrun while this reported everything green
# (LESSONS.md L96).
#
# That was true of the FILES and false of the DIRECTORIES until #120. It read one
# directory, the one it lives in, so `tests/`, `tools/` and
# `payload/skills/milestone/` were outside it. The first three were run only
# because four hand written steps in .github/workflows/tests.yml named them, and
# the fourth was named by nothing at all: 233 checks, written down 2026-08-21,
# that had never run anywhere.
# The boundary was the same hand maintained list, drawn one level up.
#
# So with no arguments it asks the REPO which directories hold a suite, and reads
# all of them. A suite added anywhere is found by that on the day it lands.
#
# Run:  bash ~/.claude/hooks/run-all-tests.sh              # every suite in the repo
#       bash ~/.claude/hooks/run-all-tests.sh <dir>...     # only these directories
#
# Exit 0 = every suite passed. Exit 1 = at least one failed, or a directory it was
# told to read held no suites, or nothing was found to run. Finding NO suites is a
# failure, not a pass: an empty run is indistinguishable from a clean one
# otherwise (LESSONS.md L98). Exit 75 = a whole run waiting for this Mac's full suite
# slot refused, running nothing, because the line stood still for HOOK_TESTS_SLOT_STILL
# or the whole wait reached HOOK_TESTS_SLOT_WAIT (claude-config#2012, #2835).
#
# Environment:
#   HOOK_TESTS_ROOT           read this repo instead of the one above this script; never handed on
#                             to the suites it runs (claude-config#5509)
#   HOOK_TESTS_LIST_ONLY=1    print the directories it would read, run nothing
#   HOOK_TESTS_FAIL_DETAIL_MAX  lines of a failing suite's output to print (default 40); each place
#                             it cuts a message adds one line saying how many were not shown
#   HOOK_TESTS_FLAKE_RECHECK  0 turns off the second run of a suite that failed (default 1). With it
#                             on, the failed suite's FAIL line says FLAKY, recheck timed out,
#                             recheck could not run because another run holds the suite lock,
#                             naming who (#1312), not rechecked because the run's deadline leaves
#                             no time, recheck stopped after Ns to report before it (#1901), not
#                             rechecked because the run clock could not be read, or recheck
#                             stopped because the run clock could not be read while it ran (#4987).
#                             The recheck starts the suite as its first run did (suite_start), and
#                             a FAIL line ends "run with its gh calls recorded" where its runs were (#5102)
#   HOOK_TESTS_FLAKE_RECHECK_MAX  seconds on the clock a recheck may take before it is called hung
#                             (default 60, raised to three times the suite's first run)
#   HOOK_TESTS_FLAKE_RECHECK_POLL  how often the recheck is looked at, in seconds (default 1)
#   HOOK_TESTS_DEADLINE       the epoch second by which this run must have printed its report, which
#                             no recheck may run past (#1901). Unset under GitHub Actions, it is the
#                             running job's timeout-minutes, read from its workflow file, counted
#                             from HOOK_TESTS_JOB_STARTED, and exported so a nested run keeps it
#   HOOK_TESTS_DEADLINE_RESERVE    seconds before that deadline every recheck must end (default 120)
#   HOOK_TESTS_BACKSTOP_RESERVE    seconds before that deadline the backstop (lib/run-backstop.sh)
#                             names and stops every suite still running, after which no suite or
#                             recheck starts (default 150, #5699). It arms where the deadline came
#                             from the CI job, or where this is set; a deadline handed down by the
#                             run around this one arms none
#   HOOK_TESTS_BACKSTOP_POLL  how often the backstop looks, in seconds (default 5)
#   HOOK_TESTS_BACKSTOP_PIDFILE    where the backstop writes its pid, set for tests
#   HOOK_TESTS_NOW            the epoch second that deadline is read against, set for tests (#1937);
#                             unset, the real clock
#   HOOK_TESTS_SUITE_SECONDS  a directory, set for tests (#4116): a suite with a file there, named as its
#                             record is, has that file's whole number of seconds read as its time in
#                             place of the clock; every other suite is timed by the clock
#   HOOK_TESTS_RUN_CLOCK      a file, set for tests (#4987): read in place of /proc/uptime as the
#                             clock every duration is measured on (lib/run-clock.sh)
#   HOOK_TESTS_JOB_STARTED    the epoch second the CI job started, recorded by the workflow's first step
#   HOOK_TESTS_JOBS           how many suites run at once
#   HOOK_TESTS_BUDGET         processes this whole run may have in flight (default: the cores up
#                             to 8, then two thirds of them, #2548)
#   HOOK_TESTS_CORES          the core count that default is derived from (default: this machine's)
#   HOOK_TESTS_SLOTS          set BY this script FOR each suite: its share of that budget
#   HOOK_TESTS_TIMINGS        where each suite's ranked time, check count and share are kept between runs.
#                             Empty turns the record off entirely: nothing is read, nothing written.
#   HOOK_TESTS_FLAKY_OUTPUT   where the first, failing run of a suite marked FLAKY is kept, its
#                             path named on the FAIL line (default
#                             ~/.cache/claude-config/flaky-suite-output, kept 30 days or as one of
#                             its suite's newest 3, under 20 MB in all; empty: none, #1788, #2895)
#   HOOK_TESTS_LOCK_WAIT      seconds a suite may wait for a lock another run holds, handed to
#                             each suite as SUITE_LOCK_WAIT (default 1200; always 0 under CI, #1297)
#   HOOK_TESTS_SLOT           1 queues this run for the Mac's one full suite slot, 0 never; unset,
#                             only a whole run (no directories, no HOOK_TESTS_ROOT, not inside
#                             another run, not CI) queues (claude-config#2012, lib/full-run-slot.sh),
#                             and a folder run holding half the tree's suites or more, never fewer
#                             than 3, on the same terms (claude-config#2034). Never handed on to the
#                             suites it runs (claude-config#5509)
#   HOOK_TESTS_SLOT_DIR       where that queue lives (default ${CLAUDE_HOME:-~/.claude}/state/full-run-slot)
#   HOOK_TESTS_SLOT_STILL     seconds the line for the slot may stand still (no run ahead finishing
#                             or leaving) before a waiting run refuses (default 3600, #2835)
#   HOOK_TESTS_SLOT_WAIT      seconds the whole wait may last before refusing (unset: no bound;
#                             claude-sync's pull sets it inside its own deadline, #2758)
#   HOOK_TESTS_SLOT_HOLD      seconds a live holder keeps it before a waiter passes it over (2700)
#   HOOK_TESTS_RESULTS        a folder where each suite's output, seconds and exit status are kept
#                             the moment it ends, which outlives a stop (claude-sync's receive, #4432).
#                             However the run ends, its own records (each suite's lane, stop and
#                             watchdog record, and the backstop's) go to run-work/ there, emptied as
#                             a run starts, and a suite still running then keeps its output so far
#   HOOK_TESTS_BEGUN_FILE     a file written once the run holds the full suite slot, which the
#                             receive starts its deadline from (#4432), holding results=kept or
#                             results=none for whether that folder holds this run's results.
#                             Neither reaches a suite.
#   HOOK_TESTS_SLOT_SAY_EVERY, HOOK_TESTS_SLOT_POLL   how often a wait says it is still waiting (60)
#                             and looks (2); HOOK_TESTS_SLOT_NOW, HOOK_TESTS_SLOT_SLEEP, seams for tests
#   CI                        "true" makes a suite refused its lock a FAIL rather than NOT RUN (#1083)
#   LOAD_AVERAGE_CMD, LOAD_AVERAGE_CORES   the load average printed beside a failure, set for tests
#                             (lib/load-average.sh)
#
# Agreed lines a suite may print, each read exactly: `SUITE-RESULT passed=<n> failed=<n>` (its
# score), `SUITE-NOT-RUN <reason>` (it cannot run in a copy with no repository),
# `SUITE-LOCK-REFUSED <who holds it>` (another run of it holds its lock, reported as NOT RUN),
# `SUITE-LOCK-WAITED <seconds>` (how long it waited for that lock, taken off its recorded time),
# and `SUITE-UNMEASURED <why>` (it ran but could not read what it judges, reported as NOT RUN, #1146);
# under CI=true either of the last two fails the suite. And `SUITE-DEADLINE-UNMEASURED <why>`, which
# lib/suite-deadline.sh prints when it stops a suite on a machine busier than its cores (#1330):
# reported as UNMEASURED and counted on its own, never a pass, and the run then exits 1; under
# CI=true it fails the suite. Any
# line where the shell said a line of the suite could not run (`command not found`, or bash's own
# `<file>: line N: <word>: No such file or directory` and its kin where `<file>` is a test-*.sh
# suite) fails the suite whatever else it printed (#1044, #5120).
# `SUITE-PART-UNMEASURED <what was not measured, and why>`, one line per part, is how a suite that
# ran says some of it could not be driven here (no Chrome, no zsh, running as root): counted on the
# suite's own line, printed under it, and named in the summary, never a failure of the run (#1444).
# It is the ONE shape for that. A line saying so any other way (a first word of UNMEASURED, or a
# SUITE-NOTE or note: line carrying the word) fails the suite, naming the line, because every such
# spelling was once dropped here and its suite read as a plain pass.

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) _HD="${BASH_SOURCE[0]%/*}" ;; *) _HD=. ;; esac
_HD="$(cd "${_HD:-/}" && pwd)"
SELF="$_HD/${BASH_SOURCE[0]##*/}"
SELF_DIR="${SELF%/*}"

# How busy the machine was when a suite finished, printed beside a failure (claude-config#1083,
# L356). Read through the one shared reader. A copy without it still runs every suite, and every
# failure then SAYS the figure is missing rather than printing nothing, which would read as a quiet
# machine (L90).
if [ -f "$SELF_DIR/lib/load-average.sh" ]; then
  . "$SELF_DIR/lib/load-average.sh"
else
  load_average_one_minute(){ :; }
  load_average_note(){ printf 'load average could not be read: %s/lib/load-average.sh is missing' "$SELF_DIR"; }
fi
# Where a FLAKY suite's first, failing run is kept (claude-config#1788, L297), through the one shared
# keeper that tools/check-mods.sh uses too. Missing, a flake says so on its FAIL line.
if [ -f "$SELF_DIR/lib/kept-output.sh" ]; then
  . "$SELF_DIR/lib/kept-output.sh"
else
  kept_output_save(){ cat > /dev/null; KEPT_OUTPUT_PATH=""; KEPT_OUTPUT_WHY="$SELF_DIR/lib/kept-output.sh is missing"; return 1; }
fi
# The one reader of a workflow job's timeout-minutes, which tests/test-claude-sync.sh uses too
# (claude-config#1901). Missing, the CI job's limit is said to be unreadable rather than guessed.
if [ -f "$SELF_DIR/lib/workflow-job-timeout.sh" ]; then
  . "$SELF_DIR/lib/workflow-job-timeout.sh"
fi
# The one test of a whole number above zero, 00 included as zero (claude-config#1948). Missing, every
# count below is refused as unreadable, and the shell names the missing function.
# shellcheck source=lib/whole-number.sh
. "$SELF_DIR/lib/whole-number.sh" 2>/dev/null

# This script's own directory holds `test-*.sh` files, and one of them tests this
# script, so a bare run discovers that suite and runs it, and it runs this script
# again. Measured the first time the suite existed: it recursed until the run was
# killed by hand. A depth marker rather than a lock, because the legitimate case
# (a suite invoking the runner against a FIXTURE directory) has to keep working,
# and only the bare re-entry is refused.
# HOOK_TESTS_LIST_ONLY and HOOK_TESTS_DEAL are exempt, because they run nothing at all: they print and
# exit, so neither can be the step that recurses, and refusing them makes the questions a suite
# legitimately asks about the real repo unanswerable from inside a run.
if [ "${HOOK_TESTS_RUNNING:-0}" = "1" ] && [ "$#" -eq 0 ] \
   && [ -z "${HOOK_TESTS_ROOT:-}" ] && [ "${HOOK_TESTS_LIST_ONLY:-0}" != "1" ] \
   && [ -z "${HOOK_TESTS_DEAL:-}" ]; then
  echo "run-all-tests: refusing to run the whole repo from inside a run of the whole repo, which recurses without end. Name the directories to read, or set HOOK_TESTS_ROOT." >&2
  exit 1
fi
# Read before it is set below: a run started inside another run never takes the Mac's full suite
# slot (claude-config#2012), which its enclosing run already holds.
_started_inside_a_run="${HOOK_TESTS_RUNNING:-0}"
export HOOK_TESTS_RUNNING=1
# No suite started from here may reach a real Claude Code through claude-sync (L2). `status` asks
# the claude command which model settings.json runs (#828) and finds it on PATH when this seam is
# unset, so a suite that forgot the seam started the real binary. Pointed at nothing for every
# suite, unconditionally, so an inherited value cannot point it at a real one either; a suite
# that is ABOUT the check sets its own stub per command. The value is the one lib/suite-isolation.sh
# names, which a suite started on its own is handed by arming its deadline (claude-config#2156), and
# that list sets it again with the other seams once the run's throwaway folder exists.
. "$SELF_DIR/lib/suite-isolation.sh" || { echo "run-all-tests: refusing to run: lib/suite-isolation.sh is missing, so every suite would write into the real records." >&2; exit 1; }
suite_isolation_no_claude
# The one reading of whether a process is still there (pid-lock.sh's pid_running), with three answers:
# running, gone, and could not tell, which is what kill -0 gives for a process this shell may not
# signal, under a sandbox that refuses signals. Every look below takes could not tell as still
# running: a lane is not freed, a recheck is held to its allowance, and a watcher marker is not
# blamed on a suite. Refused rather than guessed without it, since a two answer reading is the fault.
# shellcheck source=lib/pid-lock.sh
if ! { . "$SELF_DIR/lib/pid-lock.sh" 2>/dev/null && command -v pid_running >/dev/null 2>&1; }; then
  echo "run-all-tests: refusing to run: lib/pid-lock.sh is missing, so whether a suite is still running could not be read." >&2
  exit 1
fi
pid_not_gone(){ pid_running "$1"; [ "$?" -ne 1 ]; }
# No suite started from here writes bytecode beside what it imports, whatever was inherited: one
# importing from lib/ beside test-work-names.sh failed that suite on an unrelated pull request
# (claude-config#2751). Same list, same file, as a suite started on its own gets when it arms.
suite_isolation_no_bytecode
# None of git's own repository settings either, before this run's first git call: a git hook hands
# them down, a GIT_DIR outranks every git -C, and with one inherited the folders this run lists were
# another repository's and every suite's fixture checkouts landed in it (claude-config#5058). The same
# list a suite started on its own clears when it arms.
suite_isolation_no_git_repo

# How long a suite may wait for a lock another run holds (claude-config#1297). The sync suite
# refuses at once when started by hand, and reporting that refusal as NOT RUN is honest, but on
# 2026-10-17 it was all four overlapping builders got: no full run on the merged head reported
# every suite, so each was then run alone and nothing ran them together. Twenty minutes is about
# three of that suite's runs as measured on this Mac (390s), so a run queued behind two or three
# others still gets its turn. Under CI one job owns the runner and a refusal fails the suite
# (#1083), so there is nothing to wait for. Set whatever was inherited, as SYNC_CLAUDE_BIN is: an
# inherited value would decide a wait nobody chose.
if [ "${CI:-}" = "true" ]; then
  LOCK_WAIT=0
else
  LOCK_WAIT="${HOOK_TESTS_LOCK_WAIT:-1200}"
fi
case "$LOCK_WAIT" in
  ''|*[!0-9]*)
    echo "run-all-tests: HOOK_TESTS_LOCK_WAIT='$LOCK_WAIT' is not a whole number of seconds a suite may wait for a lock another run holds. Refusing rather than guessing, because a guess is either no wait, which reports the suite as not run, or one with no end." >&2
    exit 1 ;;
esac
export SUITE_LOCK_WAIT="$LOCK_WAIT"

# How many lines of a failing suite's own output to print. Enough to act on, bounded so one
# broken suite cannot bury the other verdicts.
# How many lines a suite may mark with SUITE-NOTE before the report truncates them
# (claude-config#505). Small on purpose: this is for a measurement worth watching, not a second
# output channel, and a suite that wants more than a few is telling the reader nothing.
SUITE_NOTE_MAX="${SUITE_NOTE_MAX:-3}"
# How many of a suite's SUITE-PART-UNMEASURED lines are printed under it (claude-config#1444). Larger
# than the note cap, because each one is a part of the suite that did not count, and the reader is
# owed the list; capped all the same, saying how many it hid, while the count on the suite's line
# stays exact.
SUITE_PART_UNMEASURED_MAX="${SUITE_PART_UNMEASURED_MAX:-8}"
# Where every one of those parts is also written, uncapped, one `<suite><TAB><why>` line each, for the
# pull request checks to put on the run's summary (claude-config#3312, tools/ci-unmeasured-summary.sh).
# Unset, nothing is written. This run's alone: unset here, before any suite starts, so a suite that
# runs this runner on a fixture tree cannot write its fixtures' parts into the real record.
UNMEASURED_RECORD="${HOOK_TESTS_UNMEASURED_FILE:-}"
unset HOOK_TESTS_UNMEASURED_FILE
FAIL_DETAIL_MAX="${HOOK_TESTS_FAIL_DETAIL_MAX:-40}"
# Run a suite that FAILED once more, purely to find out whether it is a flake (claude-config#245).
# On by default because the cost is paid only by a run that is already red, and off inside the
# recheck itself so a suite that fails every time cannot recurse.
FLAKE_RECHECK="${HOOK_TESTS_FLAKE_RECHECK:-1}"
# The floor on how long a recheck may take, in seconds on the run clock. Raised to three times what the
# suite measured on its first run, so a slow suite is not called hung for being slow, and a suite
# with no measurement at all still has this bound. It was a count of polls until #1901, printed as
# seconds: an allowance of 200 with a poll of 0.05 gave up after ten seconds and said 200, and on a
# loaded machine every poll outlasts its sleep, so the real allowance drifted past what it said. One
# unit now, read off the same clock as the run's deadline below and as the FAIL line.
FLAKE_RECHECK_MAX="${HOOK_TESTS_FLAKE_RECHECK_MAX:-60}"
case "$FLAKE_RECHECK_MAX" in
  ''|*[!0-9]*)
    echo "run-all-tests: HOOK_TESTS_FLAKE_RECHECK_MAX='$FLAKE_RECHECK_MAX' is not a whole number of seconds. Refusing rather than guessing how long a recheck may run." >&2
    exit 1 ;;
esac
# How often the recheck is looked at, and nothing more: it no longer sets how long the wait is.
# Injectable from the day it is written (L524), so a test that shortens the allowance is not then
# held up to a second past it by the poll.
FLAKE_RECHECK_POLL="${HOOK_TESTS_FLAKE_RECHECK_POLL:-1}"
# The moment this run must have printed its report by (claude-config#1901). The recheck's allowance
# above is three times what the suite took, and a suite stopped at its own 1200s wall clock was
# given about 3600s more, far past the forty minute CI job. On 2026-10-29 both cancelled runs of
# #1889 (40810536330, 40820063314) ended inside that recheck, so the log stopped with no FAIL line
# and the hanging suite was never named. So no recheck runs past this, less a reserve for printing
# the rest of the report. Empty means no deadline; under GitHub Actions one is derived below, in the
# run itself, from the job's own limit. Refused rather than guessed at when it is not a number (L50).
RUN_DEADLINE="${HOOK_TESTS_DEADLINE:-}"
DEADLINE_WHAT="the deadline in HOOK_TESTS_DEADLINE"
case "$RUN_DEADLINE" in
  ''|*[!0-9]*)
    if [ -n "$RUN_DEADLINE" ]; then
      echo "run-all-tests: HOOK_TESTS_DEADLINE='$RUN_DEADLINE' is not an epoch second. Refusing rather than guessing, because it decides whether a failed suite is run again at all." >&2
      exit 1
    fi ;;
esac
# The reserve covers what the deadline does not count and what must still be printed after the
# last recheck. The first is the gap between the job starting and its first step recording
# HOOK_TESTS_JOB_STARTED, which follows only "Set up job": 2 seconds on each of runs 40925941243,
# 40925874396 and 40921855057, read from their job and step times on 2026-10-29. The second is the
# rest of the report, and every step after it took 2 seconds in all on 40925941243. So 120 is about
# thirty times what it covers, on purpose: too large only shortens a recheck, while too small loses
# the FAIL line with the job, so it is biased hard toward large (L648). That run's suite step took
# 28 of the job's 40 minutes, which is why three times a 1200 second stop could never fit.
DEADLINE_RESERVE="${HOOK_TESTS_DEADLINE_RESERVE:-120}"
case "$DEADLINE_RESERVE" in
  ''|*[!0-9]*)
    echo "run-all-tests: HOOK_TESTS_DEADLINE_RESERVE='$DEADLINE_RESERVE' is not a whole number of seconds. Refusing rather than guessing how close to the deadline a recheck may run." >&2
    exit 1 ;;
esac
BACKSTOP_TOLD="${HOOK_TESTS_BACKSTOP_RESERVE+set}"
BACKSTOP_RESERVE="${HOOK_TESTS_BACKSTOP_RESERVE:-150}"
BACKSTOP_POLL="${HOOK_TESTS_BACKSTOP_POLL:-5}"
BACKSTOP_PIDFILE="${HOOK_TESTS_BACKSTOP_PIDFILE:-}"
case "$BACKSTOP_RESERVE" in
  ''|*[!0-9]*)
    echo "run-all-tests: HOOK_TESTS_BACKSTOP_RESERVE='$BACKSTOP_RESERVE' is not a whole number of seconds. Refusing rather than guessing how long before the deadline to stop the suites still running." >&2
    exit 1 ;;
esac
case "$BACKSTOP_POLL" in
  ''|*[!0-9.]*|*.*.*|.)
    echo "run-all-tests: HOOK_TESTS_BACKSTOP_POLL='$BACKSTOP_POLL' is not a number of seconds. Refusing rather than guessing how often the backstop looks." >&2
    exit 1 ;;
esac
# The clock that deadline is read against (claude-config#1937): the epoch second now, or the one
# HOOK_TESTS_NOW names, which then reads the same every time it is asked. A seam for tests (L524),
# so the time a case leaves before its deadline is SET rather than whatever the machine has left of
# it once this run has started and the suite has run once: counted on the real clock, a busy Mac
# spent all of a two second deadline before the recheck it was testing began (L290). The wait
# itself stays on the run clock, so a recheck held to a deadline still really waits for the time left.
# Refused when it is not an epoch second, for the same reason as the deadline (L50).
case "${HOOK_TESTS_NOW:-}" in
  *[!0-9]*)
    echo "run-all-tests: HOOK_TESTS_NOW='$HOOK_TESTS_NOW' is not an epoch second. Refusing rather than guessing, because the deadline is read against it." >&2
    exit 1 ;;
esac
run_now() { if [ -n "${HOOK_TESTS_NOW:-}" ]; then printf '%s\n' "$HOOK_TESTS_NOW"; else date +%s; fi; }
# Every duration is read on run_clock, never SECONDS (claude-config#4987, lib/run-clock.sh says why).
. "$SELF_DIR/lib/run-clock.sh" || { echo "run-all-tests: refusing to run: lib/run-clock.sh is missing, so no suite could be timed." >&2; exit 1; }
run_clock_check || exit 1
run_clock; RUN_CLOCK_BEGAN="$_rc_now"

# The same seam for a suite's own time (claude-config#4116): a test of how readings become records
# and launch order sets each reading, because a fixture suite that does nothing reads 0 or 1 by where
# a second boundary falls, and more on a loaded machine (L290). Checked whole before anything runs,
# so a reading nobody can read is refused here rather than replaced by the clock unseen (L50).
if [ -n "${HOOK_TESTS_SUITE_SECONDS:-}" ]; then
  if [ ! -d "$HOOK_TESTS_SUITE_SECONDS" ]; then
    echo "run-all-tests: HOOK_TESTS_SUITE_SECONDS='$HOOK_TESTS_SUITE_SECONDS' is not a directory. Refusing rather than timing every suite by the clock instead." >&2
    exit 1
  fi
  for _ss_f in "$HOOK_TESTS_SUITE_SECONDS"/*; do
    [ -f "$_ss_f" ] || continue
    _ss_v=""; IFS= read -r _ss_v < "$_ss_f" || true
    case "$_ss_v" in
      ''|*[!0-9]*)
        echo "run-all-tests: $_ss_f in HOOK_TESTS_SUITE_SECONDS holds '$_ss_v', not a whole number of seconds. Refusing rather than timing that suite by the clock instead." >&2
        exit 1 ;;
    esac
  done
fi

# How many suites run at once (claude-config#125). Since #120 this reads every directory in the
# repo, which was 37 suites and about five minutes run one after another when #125 was written,
# and is 38 suites in 84 seconds measured on 2026-08-21, over half of that spent on the single
# longest suite after every other one has finished. Five minutes is how a full run stops being run
# at all, which is the exact failure #120 exists to close, so the answer is to make the full run
# fast rather than to make a partial run the default.
#
# The suites are independent: each builds its own throwaway state and writes a self contained
# verdict. What is NOT independent is the report, so results are collected to files and printed in
# the order the suites were FOUND, never the order they finished, or two runs cannot be compared.
#
# 1 runs them one at a time, which is what to reach for when a suite only fails alongside others.
# A value that is not a positive whole number is REFUSED rather than guessed at: this decides how
# much runs at once, and guessing could mean no parallelism at all or a great many processes (L50).
#
# How much of the machine the whole run may take is ONE number, and both halves are derived from
# it (claude-config#136). This starts several suites at once, and one of those suites splits
# ITSELF into shards, so the processes actually in flight were the product of two numbers set
# independently and compared nowhere: a four core runner could be running a dozen heavy ones, each
# spawning git and python of its own. That never failed outright, which is the difficulty with it.
# Oversubscription does not go red, it makes timing sensitive checks intermittently wrong, and the
# sync suite's own deadline guard was measured firing at 1192s against a normal 200 on a loaded
# Mac. So the budget below is granted to the suites running at once, each is TOLD its share in
# HOOK_TESTS_SLOTS, and the total is printed rather than left to be worked out. The shares are not
# equal: see the lanes further down (#139).
#
# THE DEFAULT, when HOOK_TESTS_BUDGET is unset (claude-config#2548): every core up to 8, then two
# thirds of the cores once that is more. It was the cores capped at 8, a figure chosen with #130 on
# 2026-08-21 and never measured, which gave an 18 core Mac the 12 core Mac's 8. Two thirds is the
# share the 12 core Mac has run at since then, kept rather than replaced: every machine of up to 12
# cores gets exactly what it got before (the CI runner's 2, the 12 core Mac's 8), 16 cores get 10,
# 18 get 12 and 24 get 16, so a third of a bigger Mac stays free for the sessions working on it.
# MEASURED 2026-11-21 on the 18 core Mac (#2589): three full runs each at HOOK_TESTS_BUDGET 8, 12
# and 16, the budgets alternated (L395). A whole run averaged 37m03s at 8, 32m20s at 12 and 33m08s
# at 16. Every run at 12 beat every run at 8. 16 finished its suites soonest and was no faster in
# all: test-claude-sync.sh and test-mods.sh each failed first time in 2 of its 3 runs, at a load
# average of 24 to 26, and passed when run again, which neither did at 8 or 12. So 12 stays. Two
# things keep 12 against 16 from being settled, and are the premise to re-measure (L316): 14
# commits landed in the checkout during the series, and the launch order alternated run by run,
# which gave all three runs at 16 the quicker order and two of the three at 12 the slower one,
# worth about 5 minutes of a run at 12. Time 12 against 16 again once the launch order holds still
# from one run to the next.
# Since #2012 only one full run holds a Mac at a time, so this is the whole of what full runs take.
# HOOK_TESTS_CORES sets the core count for one run (test-run-all-tests-budget.sh), and a value that
# is not a positive whole number is refused rather than guessed at, like the budget itself (L50).
if [ -n "${HOOK_TESTS_CORES+set}" ]; then
  if _wn_got="$(whole_above_zero "$HOOK_TESTS_CORES")"; then _ncpu="$_wn_got"; else
    echo "run-all-tests: HOOK_TESTS_CORES='$HOOK_TESTS_CORES' is not a positive whole number of cores. Refusing rather than guessing, because the default budget is derived from it." >&2
    exit 1
  fi
else
  _ncpu="$( (sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4) | awk 'NR <= 1' )"
  case "$_ncpu" in ''|*[!0-9]*) _ncpu=4 ;; esac
  [ "$_ncpu" -gt 0 ] || _ncpu=4
fi
_default_budget=$(( _ncpu * 2 / 3 ))
[ "$_default_budget" -ge 8 ] || _default_budget=$(( _ncpu > 8 ? 8 : _ncpu ))
[ "$_default_budget" -gt 0 ] || _default_budget=1
BUDGET="${HOOK_TESTS_BUDGET-$_default_budget}"
if _wn_got="$(whole_above_zero "$BUDGET")"; then BUDGET="$_wn_got"; else
  echo "run-all-tests: HOOK_TESTS_BUDGET='$BUDGET' is not a positive whole number of processes this run may have in flight. Refusing rather than guessing, because it decides how much of the machine the tests take." >&2
  exit 1
fi
# Half the budget runs at once by default, so the suites that shard still shard and the machine is
# not oversubscribed four times over. Setting HOOK_TESTS_JOBS overrides how many run at once and
# the shares follow from it, which keeps the total one number either way.
#
# The floor of two is for the small machine, which is where this arithmetic goes wrong quietly: the
# CI runner has two cores, half of two is one, and the 38 suites counted on 2026-08-21 would have
# run strictly one after another while two slots sat reserved for whichever of them could use
# them. Capped by the budget,
# so a single core is one suite and not two.
_jobs_default=$(( BUDGET / 2 ))
[ "$_jobs_default" -ge 2 ] || _jobs_default=2
[ "$_jobs_default" -le "$BUDGET" ] || _jobs_default="$BUDGET"
JOBS="${HOOK_TESTS_JOBS-$_jobs_default}"
if _wn_got="$(whole_above_zero "$JOBS")"; then JOBS="$_wn_got"; else
  echo "run-all-tests: HOOK_TESTS_JOBS='$JOBS' is not a positive whole number of suites to run at once. Refusing rather than guessing, because this decides how many processes start. Use 1 to run them one at a time." >&2
  exit 1
fi

# The repo this run is about, worked out BEFORE the directories are chosen, because two things
# need it now: discovery (further down) and the timing record (#144), which keys a suite on its
# path INSIDE this repo.
root="${HOOK_TESTS_ROOT:-}"
# Kept apart from root, which falls back below, for the slot decision, and the slot setting with it:
# both leave the environment before any suite starts (suite_isolation_unset_run_own,
# claude-config#5509).
root_named="$root"
slot_named="${HOOK_TESTS_SLOT:-}"
[ -n "$root" ] || root="$(git -C "$SELF_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
# The gh calls the suites make, held against the bulk read scan (lib/gh-call-record-run.sh, #4946).
GHR_CHECK=""
if [ -f "$SELF_DIR/lib/gh-call-record-run.sh" ]; then . "$SELF_DIR/lib/gh-call-record-run.sh"; ghr_setup "$root" "$SELF_DIR"; fi

suite_start(){
  [ -z "$GHR_CHECK" ] || ghr_arm "$1" "$4"
  if [ "${5:-}" = recheck ]; then
    HOOK_TESTS_FLAKE_RECHECK=0 SUITE_LOCK_WAIT=0 HOOK_TESTS_SLOTS="$2" SUITE_WALL_RECORD="$3.watch" SUITE_WALL_RECORD_OF="$1" bash "$1" > "$3" 2>&1
  else
    HOOK_TESTS_SLOTS="$2" SUITE_WALL_RECORD="${3%.out}.watch" SUITE_WALL_RECORD_OF="$1" bash "$1" > "$3" 2>&1
  fi
}

# Did a store only GAIN lines while the run went on? (claude-config#277)
#
# The stores on the list have writers that are not these tests and cannot be told from them by a
# checksum: the sync applying a pull, and another Claude session recording a lesson, which is what
# actually failed two green runs on 2026-09-02. Both of those only ever ADD to these files, in the
# section an entry belongs in, and what a suite bound to the real path does is rewrite the file
# wholesale or truncate it. So the SHAPE of the change is the evidence, and it is read from a copy
# taken before the run rather than guessed at from a size (L63).
#
# This stands down on additions and nothing else. A line removed or changed is still counted, which
# is the destructive shape and the one worth a full re-run. The route a suite would actually take
# into these files is refused at its source now: claude-sync will not apply into the real config
# while CLAUDE_SUITE_RUN_ID is set.
live_store_only_gained(){ # <path> -> 0 when the change only added lines
  local path="$1" copy
  [ -n "${_live_copies:-}" ] || return 1
  [ -f "$_live_copies/index" ] || return 1
  copy="$(awk -F"$(printf '\t')" -v f="$path" '$1 == f { print $2; exit }' "$_live_copies/index")"
  [ -n "$copy" ] && [ -f "$copy" ] || return 1     # absent before, so this is a creation
  [ -f "$path" ] || return 1                        # gone now, which is not a gain
  # Lines present in the copy and missing now are what disqualifies it. `diff` prints those with a
  # leading `<`, so an empty result means every difference was an addition.
  [ -z "$(diff "$copy" "$path" 2>/dev/null | grep '^<' || true)" ]
}

# Was a GENERATED lessons file rewritten because a lesson was recorded? (claude-config#1694)
#
# The lessons index and core files (LESSONS-INDEX-*.md, LESSONS-CORE-*.md, the table of contents
# LESSONS-CORE-_TOC.md among them) are generated from LESSONS.md, and recording a lesson regenerates
# them whole: a section's count in the table of contents goes up by one IN PLACE, the same number
# of lines with one changed, which is the destructive shape to live_store_only_gained. On 2026-10-24
# a full run failed on exactly that, while LESSONS.md and the section's index file beside it were
# correctly excused. So a generated lessons file stands down only when its source, LESSONS.md beside
# it, changed in the same window by gaining lines alone, and only when the file kept at least as
# many lines as it had: a suite truncating one while a lesson happens to be recorded is still caught.
# Narrow on purpose, since this widens what the guard excuses: no other store, and not a deletion.
live_store_regenerated_with_lessons(){ # <path> -> 0 when that is the change it saw
  local path="$1" lessons copy before now
  case "${path##*/}" in LESSONS-CORE-*.md|LESSONS-INDEX-*.md) ;; *) return 1 ;; esac
  lessons="${path%/*}/LESSONS.md"
  [ -f "$path" ] && [ -f "$lessons" ] || return 1
  [ -n "${_live_copies:-}" ] && [ -f "$_live_copies/index" ] || return 1
  copy="$(awk -F"$(printf '\t')" -v f="$lessons" '$1 == f { print $2; exit }' "$_live_copies/index")"
  [ -n "$copy" ] && [ -f "$copy" ] || return 1
  cmp -s "$copy" "$lessons" && return 1             # LESSONS.md did not change, so nothing was recorded
  live_store_only_gained "$lessons" || return 1    # and it changed by gaining lines alone
  copy="$(awk -F"$(printf '\t')" -v f="$path" '$1 == f { print $2; exit }' "$_live_copies/index")"
  [ -n "$copy" ] && [ -f "$copy" ] || return 1     # absent before, so this is a creation
  before="$(wc -l < "$copy" 2>/dev/null | tr -d ' ')"
  now="$(wc -l < "$path" 2>/dev/null | tr -d ' ')"
  case "$before$now" in ''|*[!0-9]*) return 1 ;; esac
  [ "$now" -ge "$before" ]
}

# Was settings.json changed by a PERSON picking a setting? (claude-config#1969)
#
# settings.json has a writer that is neither the sync nor a suite: whoever is at the keyboard.
# Claude Code saves it on /model, on a plugin toggle and on a permission granted for good, and Dan
# edits it by hand (a change under permissions is not one this guard excuses, see 3 below). On
# 2026-10-30 one hand edit at 6:41 PM ET was enough to fail a full run as
# live-store-pollution (#1964 traced it). live_store_only_gained cannot excuse that: a key added at
# the end puts a comma on the line before it, and Claude Code rewrites the whole file in its own
# layout, so every save reads as lines changed.
#
# WHO wrote it cannot be asked. macOS keeps no record of which process wrote a file (fs_usage and
# dtrace see it live, and both need root), a process holding it open is gone by the time the run
# ends, and a write is instantaneous, so neither looking for an open handle nor asking whether the
# writer sat in the run's process group has anything to look at. WHAT changed can be read, from the
# copy taken before the run, and three facts together separate the two writers:
#
#   1. Both copies are JSON objects. A suite that empties, truncates or half writes the file fails
#      this; a person's save through Claude Code never does.
#   2. At least one setting is carried over with its value untouched. A person changes a setting
#      in a file they keep; a suite's fixture replaces the file, and on a real Mac carries nothing
#      over, because nothing a suite writes reproduces this Mac's own hooks block value for value.
#   3. Every setting that changed is one NO code in this config writes. The only code here that
#      writes settings.json is claude-sync (measured 2026-10-31, every payload hook, mod and tool),
#      so a suite bound to the real path, writing it through the code it tests, changes one of the
#      settings below. Those stay counted whoever changed them, a person's /effort pick on a shared
#      model included, because the two are indistinguishable there and a suite is the costlier
#      mistake to excuse. Since the sync adds the shared deny rules under permissions (#3563), that
#      covers any change under permissions too: a permission granted for good during a run, or a
#      rule added by hand, is counted and no longer excused. A real apply is excused already, by
#      the sync's own record.
#
# The name of a setting alone would excuse a suite that writes that name; it is the three together
# that do the work. What still gets through, and is said in the verdict rather than hidden: a suite
# that edits the real file in place, keeping every other setting, and changes only a setting this
# config never writes. No suite in this repository writes settings.json that way (they write whole
# fixture files, or edit the hooks block), and test-live-settings-edit.sh holds every other shape.
#
# The list cannot be read from claude-sync at run time, because this file is installed without it,
# so it is typed here and test-live-settings-edit.sh fails when claude-sync writes a setting it does
# not name: hooks (the hooks block), env (CLAUDE_CODE_PLUGIN_DIRS, the mods), statusLine (#772), and
# every setting SHARED_SETTINGS_ALLOWED lets payload/settings.shared.json carry (#695).
LIVE_SETTINGS_CONFIG_KEYS="hooks env statusLine ultracode modelSettings skillListingMaxDescChars outputStyle claudeMdExcludes permissions promptCacheTtl"
live_settings_changed_by_hand(){ # <path> -> 0, printing the settings that changed, when that is the change
  local path="$1" copy changed
  [ "$path" = "${CLAUDE_HOME:-$HOME/.claude}/settings.json" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1        # nothing to read it with, so it stays counted
  [ -n "${_live_copies:-}" ] && [ -f "$_live_copies/index" ] || return 1
  copy="$(awk -F"$(printf '\t')" -v f="$path" '$1 == f { print $2; exit }' "$_live_copies/index")"
  [ -n "$copy" ] && [ -f "$copy" ] || return 1     # absent before, so this is a creation
  [ -f "$path" ] || return 1                        # gone now, which is a deletion
  # One jq call reads both copies and prints the changed settings, one per line, or fails when
  # either copy is not a JSON object or nothing at all was carried over untouched.
  changed="$(jq -n -r --slurpfile was "$copy" --slurpfile now "$path" '
    if ($was | length) != 1 or ($now | length) != 1 then error("not one document") else . end
    | $was[0] as $a | $now[0] as $b
    | if ($a | type) != "object" or ($b | type) != "object" then error("not an object") else . end
    | ([$a, $b] | map(keys) | add | unique) as $all
    | [ $all[] as $k | select((($a | has($k)) != ($b | has($k))) or ($a[$k] != $b[$k])) | $k ] as $diff
    | if ($all | length) == ($diff | length) then error("nothing carried over") else . end
    | $diff[]' 2>/dev/null)" || return 1
  [ -n "$changed" ] || return 1                     # rewritten with every value the same
  local k
  while IFS= read -r k; do
    case " $LIVE_SETTINGS_CONFIG_KEYS " in *" $k "*) return 1 ;; esac
  done <<CHANGEDSETTINGS
$changed
CHANGEDSETTINGS
  printf '%s' "$changed" | tr '\n' ' ' | sed 's/ $//; s/ /, /g'
}

# Did the SYNC apply config into this Mac while the run was going? (claude-config#277)
#
# The stores on the list above are the config the sync installs, and the watch daemon installs it
# the moment the other Mac pushes: a run of 44 suites was failed on 2026-09-02 by LESSONS.md growing
# by 1,177 bytes, which was a lesson the other Mac had recorded arriving here. The guard's own
# comment said nothing else legitimately writes these during a run, and that was false for three
# separate stores in one day (L375).
#
# Read from what the sync writes about ITSELF rather than guessed at: every clone rewrites
# .last-applied on each apply, so its mtime is when the last one happened, and the clone registry
# names the clones. An apply inside this run's own window explains a change to any of these stores,
# because these stores are exactly what an apply writes. Outside that window it explains nothing and
# the change is this run's doing as before.
_file_mtime(){ # <path> -> a unix timestamp, or nothing
  local m
  m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || true)"
  case "$m" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$m"
}
# Where this run finds a store that belongs to the Mac rather than to the config under test
# (claude-config#1470), by the rule claude-sync's own store_for_this_home follows: the seam when
# named, the real location only when the config under test is this user's own ~/.claude (an unset
# CLAUDE_HOME means it), and none for any other home. A run against a fixture home that read the
# real register was excused by a real apply landing in its window, and one that listed the real
# register, shell rc or watcher markers among its live stores was failed by somebody else
# rewriting them (L2, L463). Empty means none: neither evidence about a fixture's stores nor one
# of them.
store_for_this_home(){ # <the seam's value> <the real location>
  if [ -n "$1" ]; then printf '%s' "$1"; return 0; fi
  local home="${CLAUDE_HOME:-$HOME/.claude}"
  [ "${home%/}" = "${HOME%/}/.claude" ] || return 0
  printf '%s' "$2"
}
clone_registry_for_this_home(){ store_for_this_home "${SYNC_CLONE_REGISTRY:-}" "$HOME/.claude-sync-clones"; }
watch_pid_file_for_this_home(){ store_for_this_home "${SYNC_WATCH_PID_FILE:-}" "$HOME/.claude-sync-watch.pid"; }
sync_applied_since(){ # <unix timestamp> -> prints the clone and when, empty when none did
  local since="$1" reg clone m
  case "$since" in ''|*[!0-9]*) return 1 ;; esac
  reg="$(clone_registry_for_this_home)"
  [ -n "$reg" ] && [ -f "$reg" ] || return 1
  while IFS= read -r clone; do
    [ -n "$clone" ] || continue
    [ -d "$clone" ] || continue
    m="$(_file_mtime "$clone/.last-applied")" || continue
    [ "$m" -ge "$since" ] || continue
    printf '%s at %s' "$clone" "$(date -r "$m" '+%H:%M:%S' 2>/dev/null || printf '%s' "$m")"
    return 0
  done < "$reg"
  return 1
}

# Did something OUTSIDE this run rewrite the watcher marker? (claude-config#272)
#
# The marker is on the live-store list like the rest, and unlike the rest it has a legitimate
# writer that is not a suite: launchd keeps the watch daemon alive and it restarts on its own, 562
# times by 2026-09-02 on this Mac, and one of those restarts landed inside the very run that added
# the store to the list. A plain comparison there is a false red on a green run, priced at a full
# re-run and arriving when the machine is busiest (L36, L293).
#
# Judged rather than compared, and judged positively: the marker names a pid. A watcher a SUITE
# started is a descendant of this run. One a suite started and stopped leaves a pid that is dead,
# and the live daemon's marker never does, because it removes the file on the way out and launchd
# starts a new one. So anything alive that this run is not an ancestor of belongs to somebody else.
watch_marker_is_not_ours(){ # <marker path> -> 0 when something outside this run owns it
  local pid p hops=0
  [ -f "$1" ] || return 1
  # `read` reports failure at end of file even when it filled the variable, and a marker written
  # without a trailing newline is exactly that, so the value is judged rather than the exit code.
  read -r pid < "$1" 2>/dev/null || true
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  pid_not_gone "$pid" || return 1
  p="$pid"
  while [ -n "$p" ] && [ "$p" -gt 1 ] && [ "$hops" -lt 40 ]; do
    [ "$p" = "$$" ] && return 1
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    case "$p" in ''|*[!0-9]*) break ;; esac
    hops=$(( hops + 1 ))
  done
  return 0
}

# WHICH copy a re-run verified (claude-config#274). Every other suite in a pull's run is checking
# what the pull just installed; a suite re-run from the checkout is checking the checkout's copy of
# the same file, and the line read as an ordinary pass either way. The gap is normally nil, because
# the pull installed from that checkout moments earlier, and it is exactly non nil in the two cases
# that matter: an edit nobody has sent, and a checkout behind what is deployed (L11).
#
# The checkout holds .last-applied, which the pull writes with the commit whose payload is on this
# Mac, so this SAYS whether the two agree rather than assuming it. No pipes: a pipeline whose
# consumer leaves early can report a failure that never happened (L183), and there is nothing here
# expensive enough to want one.
checkout_provenance(){ # checkout_provenance <checkout dir> -> the sentence for the line under it
  local co="${1%/}" head applied dirty=""
  head="$(git -C "$co" rev-parse --short=7 HEAD 2>/dev/null || true)"
  [ -n "$(git -C "$co" status --porcelain -- payload 2>/dev/null || true)" ] \
    && dirty=" It has uncommitted changes under payload, so this verdict is about an edit that has not been sent."
  if [ -z "$head" ]; then
    printf 'Verified the copy in %s, whose revision could not be read, not the copy installed here.%s' "$co" "$dirty"
    return 0
  fi
  applied=""
  [ -f "$co/.last-applied" ] && read -r applied < "$co/.last-applied" 2>/dev/null
  if [ -z "$applied" ]; then
    printf 'Verified the copy in %s at %s, and nothing there records what the pull applied, not the copy installed here.%s' "$co" "$head" "$dirty"
  elif [ "${applied#"$head"}" != "$applied" ]; then
    printf 'Verified the copy in %s at %s, which is what the pull applied, not the copy installed here.%s' "$co" "$head" "$dirty"
  else
    printf 'Verified the copy in %s at %s, which is NOT what the pull applied (%s), not the copy installed here.%s' "$co" "$head" "$applied" "$dirty"
  fi
}

# Whether there is a REPOSITORY here at all (claude-config#155). Three suites in this repo audit
# the repository itself: the tracked files, and every suite in it. A deployed copy under the config
# directory has no repository above it, so those three cannot run there, and they reported that as
# a FAILURE: `bash ~/.claude/hooks/run-all-tests.sh`, which is the command CLAUDE.md tells people
# to run, said "3 of 32 SUITES FAILED" on 2026-08-22 while the same tree passed 38 of 38 from the
# checkout. Repeated fake failures are how a real one gets skimmed past (L36).
#
# So a suite may say it could not run here, and this is the runner's OWN answer to the same
# question, worked out from a different place than the suite's claim. Where a repository is
# present the claim is refused, so no suite can excuse itself from running anywhere at all (L70).
repo_present=0
if [ -n "$root" ] && git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  repo_present=1
fi

# Where each suite's measured wall clock is kept between runs (claude-config#144). NOT under the
# config directory, which mirrors itself to another Mac within seconds: a duration measured on this
# machine is not configuration, and shipping it would make the other Mac order its runs by numbers
# from hardware it does not have.
#
# Set HOOK_TESTS_TIMINGS to move it, or to EMPTY to turn the record off, which is what a run that
# must leave no trace needs. `-` and not `:-`, so an empty value means off rather than default.
_timings_default="${XDG_CACHE_HOME:-$HOME/.cache}/claude-config/suite-timings"
TIMINGS="${HOOK_TESTS_TIMINGS-$_timings_default}"

# Where the first, failing run of each suite marked FLAKY is kept (claude-config#1788, L297). That
# output lived in this run's work folder, which is removed at the end, so a flake left nothing to
# diagnose it from but the few lines printed. Beside the timings, for the same reason: what failed on
# this machine is not configuration. Set HOOK_TESTS_FLAKY_OUTPUT to move it, or to EMPTY to keep
# nothing; `-`, not `:-`, as above.
FLAKY_OUTPUT="${HOOK_TESTS_FLAKY_OUTPUT-${XDG_CACHE_HOME:-$HOME/.cache}/claude-config/flaky-suite-output}"
# Kept by age per suite, never the newest 20 overall (claude-config#2895, L202): 20 was about ten
# days of flakes, so the one log #1919 named was deleted before anyone opened it. A copy stays for 30
# days, or while it is among the newest 3 of its own suite however old, so a rare flake keeps its
# evidence until that suite flakes again. 20 MB bounds the folder whatever the ages, oldest first;
# on 2026-11-13 it held 20 files in 552 KB, the largest 240 KB. Read by lib/kept-output.sh.
KEPT_OUTPUT_MAX_DAYS=30
KEPT_OUTPUT_PER_LABEL=3
KEPT_OUTPUT_MAX_KB=20480

# Where each suite's result is kept the moment it ends, for a caller that may stop this run before
# its report (claude-config#4432). claude-sync's receive sets it: it stops the run at its deadline,
# and everything else a suite leaves is in WORK, which runner_cleanup removes on the way out, so a
# stopped receive said nothing about any suite. Each result is the suite's output, seconds, load
# and exit status, as WORK holds them, under results_name, the exit status written last, so a suite
# killed mid write has no exit status there and reads as not finished. `suites` lists every suite
# this run found, so a reader can name the ones that did not finish.
#
# And the moment the run has this Mac's full suite slot, written to HOOK_TESTS_BEGUN_FILE, which
# claude-sync starts its deadline from, so the wait for the slot no longer comes out of the suite's
# own time (#4432).
#
# Read into this run's own variables and taken out of the environment at once: a suite that starts
# a runner over a fixture would otherwise empty and refill the receive's results with its fixture's.
RESULTS="${HOOK_TESTS_RESULTS:-}"
BEGUN_FILE="${HOOK_TESTS_BEGUN_FILE:-}"
unset HOOK_TESTS_RESULTS HOOK_TESTS_BEGUN_FILE

# A result's file name: the suite's path inside the folder above this script, which is the
# installed config for a receive, or its whole path when it is outside it, encoded as suite_key
# encodes, so two paths never share a name.
results_name(){   # results_name <suite path> -> the name, with no extension
  local _rn="$1"
  case "$_rn" in /*) ;; *) _rn="$PWD/$_rn" ;; esac
  case "$_rn" in "${SELF_DIR%/*}"/*) _rn="${_rn#"${SELF_DIR%/*}"/}" ;; esac
  printf '%s' "$_rn" | sed 's/%/%25/g; s#/#%2F#g'
}

# Starts the results of a run that now holds the slot: what an earlier run left is removed and the
# list of this run's suites written. Said, never silent, when the folder cannot be used, and the run
# then keeps nothing there rather than half of it.
results_begin(){
  [ -n "$RESULTS" ] || return 0
  if ! mkdir -p "$RESULTS" 2>/dev/null; then
    echo "run-all-tests: could not create $RESULTS, so no suite's result is kept as it ends and a stopped run will say nothing about any suite." >&2
    RESULTS=""
    return 0
  fi
  find "$RESULTS" -mindepth 1 -maxdepth 1 \( -name '*.out' -o -name '*.sec' -o -name '*.load' -o -name '*.rc' -o -name '.keeping.*' -o -name suites \) -exec rm -f {} + 2>/dev/null
  rm -rf "$RESULTS/run-work" 2>/dev/null
  # Checked rather than trusted: a result an earlier run left would read as this run's.
  _rb_left="$(find "$RESULTS" -mindepth 1 -maxdepth 1 \( -name '*.rc' -o -name suites -o -name run-work \) 2>/dev/null | sed -n 1p)"
  if [ -n "$_rb_left" ]; then
    echo "run-all-tests: an earlier run's results in $RESULTS could not be removed ($_rb_left), so none of this run's are kept there and a stopped run will say nothing about any suite." >&2
    RESULTS=""
    return 0
  fi
  _rb_tmp="$RESULTS/.keeping.suites.$$"
  : > "$_rb_tmp" 2>/dev/null || { echo "run-all-tests: could not write in $RESULTS, so no suite's result is kept as it ends." >&2; RESULTS=""; return 0; }
  for _rb_s in ${suites[@]+"${suites[@]}"}; do
    printf '%s\t%s\n' "$(results_name "$_rb_s")" "${_rb_s##*/}" >> "$_rb_tmp"
  done
  mv -f "$_rb_tmp" "$RESULTS/suites"
}

# Keeps one finished suite's result, from WORK, each file written beside its place and renamed
# over it, the exit status last.
results_keep(){   # results_keep <index> <suite path> [<part>...]
  [ -n "$RESULTS" ] || return 0
  local _rk_n _rk_e _rk_i="$1" _rk_s="$2"
  _rk_n="$(results_name "$2")"
  shift 2
  [ "$#" -gt 0 ] || set -- out sec load rc
  set -- "$_rk_i" "$_rk_s" "$@"
  for _rk_e in "${@:3}"; do
    if [ -f "$WORK/$1.$_rk_e" ] && cp "$WORK/$1.$_rk_e" "$RESULTS/.keeping.$_rk_n.$_rk_e" 2>/dev/null \
       && mv -f "$RESULTS/.keeping.$_rk_n.$_rk_e" "$RESULTS/$_rk_n.$_rk_e" 2>/dev/null; then
      :
    else
      rm -f "$RESULTS/.keeping.$_rk_n.$_rk_e" 2>/dev/null
      echo "run-all-tests: the $_rk_e of ${2##*/} could not be kept in $RESULTS, so it reads there as not finished." >&2
      return 1
    fi
  done
}

runner_keep_unfinished(){
  local _ku_l _ku_i _ku_pid _ku_began _ku_suite
  for _ku_l in "$WORK"/*.lane; do
    [ -f "$_ku_l" ] || continue
    _ku_i="${_ku_l##*/}"; _ku_i="${_ku_i%.lane}"
    [ ! -e "$WORK/$_ku_i.rc" ] || continue
    IFS="$(printf '\t')" read -r _ku_pid _ku_began _ku_suite < "$_ku_l" || continue
    [ -n "$_ku_suite" ] || continue
    results_keep "$_ku_i" "$_ku_suite" out \
      && echo "run-all-tests: ${_ku_suite##*/} had not finished when the run was stopped; its output so far is kept in $RESULTS." >&2
  done
  return 0
}

# A record is keyed on the suite's path WITHIN the repo, so the same suite is recognised in a
# worktree, in a second clone, and on the other Mac. A suite that is not under the repo has no such
# path, so it gets no key and no record at all: there is nothing stable to key it on, and it is
# also what keeps a run over a throwaway fixture structurally unable to write into the real store.
# Nothing is truncated or trusted to be unique by luck: `/` and `%` are the only characters
# encoded, and both are encoded, so two different paths cannot produce one file name (L15).
suite_key(){   # suite_key <suite path> -> the record's file name, or nothing
  [ -n "$root" ] || return 0
  _sk="$1"
  case "$_sk" in /*) ;; *) _sk="$PWD/$_sk" ;; esac
  case "$_sk" in "$root"/*) ;; *) return 0 ;; esac
  printf '%s' "${_sk#"$root"/}" | sed 's/%/%25/g; s#/#%2F#g'
}

# What that suite's record holds (its ranked figure, check count and share), or NOTHING for each
# part that is missing or unreadable. A record that is not a whole number of seconds
# is treated as no record rather than guessed at as a number: the store is a cache, and a corrupt
# entry there is not a reason to refuse to run the tests. Falling back is safe here in a way it
# usually is not, because the only thing the record decides is the launch ORDER, and being wrong
# about that costs wall clock and nothing else.
# A record is `<seconds>`, `<seconds> <checks>` or `<seconds> <checks> <share>`, the last being
# what every run writes since #3388 (below). It was seconds alone until #219 needed a second
# perishable number about the same suite, and one record with two fields is the answer rather than
# a second store: the two facts are written by the same run, read by the same reader, and switched
# off by the same empty HOOK_TESTS_TIMINGS. A second store would be a second absence to announce
# and a second thing to key correctly (L15).
#
# Every record on disk the day this ships holds seconds alone, so the second field is OPTIONAL on
# the way in and the first is read the same way either way. A reader of one field that refused a
# record carrying two would have turned the next run into a cold start (L255).
#
# The third field is the SHARE the first was measured at, the slots that suite was granted
# (claude-config#3388), and the first is no longer simply the last wall clock: it is the time at the
# smallest share the suite has been measured at, kept within what later runs prove. Lane 1 grants
# the largest share, and a suite that divides its own work by it finishes there in a fraction of its
# time anywhere else: the sync suite took about 7 minutes in lane 1 and 23 to 27 outside it on the
# 18 core Mac. Recording the last wall clock alone gave that suite lane 1 on every other run, because
# each run that gave it the lane recorded it as quick (nine runs in a row on 2026-11-20 and 21, #2589).
# A record without the third field says nothing about its share and is replaced by the next
# measurement, the way every record was before. See rank_figure below for the rule.
suite_record(){   # suite_record <suite path> -> sets _rec_sec, _rec_checks and _rec_share, each a whole number or empty
  _rec_sec=""; _rec_checks=""; _rec_share=""
  [ -n "$TIMINGS" ] || return 0
  _sr_k="$(suite_key "$1")"
  [ -n "$_sr_k" ] && [ -f "$TIMINGS/$_sr_k" ] || return 0
  _sr_1=""; _sr_2=""; _sr_3=""
  IFS=' ' read -r _sr_1 _sr_2 _sr_3 _sr_rest < "$TIMINGS/$_sr_k" 2>/dev/null || [ -n "$_sr_1" ] || return 0
  case "$_sr_1" in ''|*[!0-9]*) ;; *) _rec_sec="$_sr_1" ;; esac
  case "$_sr_2" in ''|*[!0-9]*) ;; *) _rec_checks="$_sr_2" ;; esac
  # A share is at least one slot, so a zero there, however written, is as unreadable as a word (L50).
  if _sr_wn="$(whole_above_zero "$_sr_3")"; then _rec_share="$_sr_wn"; fi
}


# The figure a suite is ranked by after a run, from what its record held and what this run
# measured (claude-config#3388). Prints `<seconds> <share>`.
#
# A measurement is whole seconds read off the clock at each end of the suite's run, so a reading of
# R says only that the suite took more than R - 1 seconds and less than R + 1 (claude-config#4116).
# A suite taking 1.0 to 1.9 seconds reads 1 or 2 by where a second boundary falls, and one at 0.0 to
# 0.9 reads 0 or 1. Every bound below uses the reading as that range and nothing finer.
#
# A measurement at a share no larger than the figure's replaces it, as does any measurement when
# there is no figure or nothing says what share the figure was measured at: it is the closer
# description of what the suite costs in an ordinary lane, which is the question the launch order
# asks (which suite becomes the tail of the run if it does NOT get lane 1). Except that a reading
# within one second of the figure leaves the seconds alone, and only takes the smaller share: such a
# reading is the same time read off a whole second clock, and replacing the figure with it moved a
# suite of one to two seconds across the quick suites on about one run in two (20 and 19 of 39 pairs
# of runs back to back, measured 2026-12-01 and 2026-12-03 for #4116). So a figure moves only on a reading two
# seconds or more away from it.
#
# A measurement at a LARGER share cannot replace it, because it describes a suite given more of the
# machine. It is still evidence, within two bounds that need no model of how a suite divides its
# work. More slots never make a suite slower, so the figure is at least what the suite was just
# measured to take, which is more than one second less than it read; and s slots cannot make it more
# than s/r times quicker than r slots, so the figure is at most the new seconds times new share over
# the figure's share, from one second more than it read. The floor raises a suite that got slower; the
# ceiling brings down a suite that got quicker while lane 1 kept it from being measured anywhere
# else, which would otherwise keep lane 1 for good on a figure from before it changed. Within one
# second of the figure neither bound can move it, the same hold as above.
#
# What this never records: a suite whose time stays within one second either side of its figure,
# so a change of up to just under two seconds (from one second below the figure to one second above
# it) can stand unrecorded for good. That is the clock's own error on every reading, so no reading
# could tell it from no change. A change past that is recorded on the first run that reads two
# seconds away, and once the time is two seconds past the figure every run reads that far. The
# figure decides only the launch order and the deal into CI parts; the run's printed times and the
# cost ceiling read this run's own wall clock (wall_now), so a held figure never hides a slow run.
#
# On the 18 core Mac at a budget of 12, lane 1 is 6 slots: the sync suite's 7 minutes there bound
# its one slot figure between 7 and 42 minutes, and its 23 to 27 minutes at one slot (both measured
# 2026-11-20 and 2026-11-21, #2589) sit well inside, so an unchanged tree never moves it.
rank_figure(){   # rank_figure <old seconds> <old share> <new seconds> <new share> -> "<seconds> <share>"
  local _os="$1" _osh="$2" _ns="$3" _nsh="$4" _hi _lo
  if [ -z "$_os" ] || [ -z "$_osh" ] || [ -z "$_nsh" ]; then
    printf '%s %s' "$_ns" "$_nsh"
    return 0
  fi
  if [ "$_nsh" -le "$_osh" ]; then
    if [ "$_ns" -ge $(( _os - 1 )) ] && [ "$_ns" -le $(( _os + 1 )) ]; then
      printf '%s %s' "$_os" "$_nsh"
    else
      printf '%s %s' "$_ns" "$_nsh"
    fi
    return 0
  fi
  _hi=$(( ((_ns + 1) * _nsh + _osh - 1) / _osh ))
  _lo=$(( _ns - 1 ))
  [ "$_os" -ge "$_lo" ] || _os="$_lo"
  [ "$_os" -le "$_hi" ] || _os="$_hi"
  printf '%s %s' "$_os" "$_osh"
}

suite_seconds(){   # suite_seconds <suite path> -> whole seconds (the ranked figure), or nothing
  suite_record "$1"
  printf '%s' "$_rec_sec"
}

# The figure the launch order compares, at the resolution a figure can be trusted to
# (claude-config#3674). A suite's time is whole seconds read off the clock at each end of its run, so
# one that takes a fraction of a second reads 0 or 1 by where a second boundary falls, and every run
# writes the record the next run sorts by: two such suites would trade places from run to run. 0 and
# 1 are the same reading and compare equal; 2 needs more than a whole second of running and is a real
# difference. Equal figures go by file size, then by path, so suites that each take under a second
# launch the same way every time. A suite taking between one and two seconds reads 1 or 2, and what
# holds it still is rank_figure keeping its figure on a reading within one second (#4116), not this:
# it ties with those suites, or leads them, by whichever reading it was first recorded at, on every
# run. The check naming a wrong lead compares through this too, so it agrees with the order.
rank_key(){   # rank_key <whole seconds> -> sets _rank_key
  _rank_key="$1"
  [ "$1" -gt 1 ] || _rank_key=0
}

# The line printed the moment each suite finishes (claude-config#1979). The report below waits for
# every suite and is sorted, so until it the runner said nothing for the whole run, about 15 minutes
# on a quiet Mac (as #1979 reported it, 2026-10-31): run in the background, the job watcher called
# it "no new output for 11 minutes" while it was healthy, and a person could not tell a working run
# from a hung one (#1583's class).
#
# It says the exit status, never ok or FAIL: the verdict is decided below, from the result line, a
# line the shell could not run or a flake recheck, and a line claiming it here would claim what it did not
# measure (L11). Its prefix, "run-all-tests progress:", is shared with no line any reader matches:
# not "run-all-tests: ", which this repository's suites and CI anchor on, not the report's indented
# verdict lines, and not its summary lines. test-runner-progress.sh holds every reader to that.
#
# progress_say is the ONE place that prefix and the time since the run began are written: the line
# per finished suite and the lines per flake recheck (#1988) both come through it, so they cannot
# drift apart into a shape some reader does match.
progress_say(){   # progress_say <what happened> <seconds since the run began> <the suite, and what it did>
  local _pl_s="$2" _pl_t
  case "$_pl_s" in ''|*[!0-9]*) _pl_s="" ;; esac
  if [ -z "$_pl_s" ]; then _pl_t="an unread time"
  elif [ "$_pl_s" -ge 3600 ]; then _pl_t="$(( _pl_s / 3600 ))h $(( _pl_s % 3600 / 60 ))m"
  elif [ "$_pl_s" -ge 60 ]; then _pl_t="$(( _pl_s / 60 ))m $(( _pl_s % 60 ))s"
  else _pl_t="${_pl_s}s"
  fi
  printf 'run-all-tests progress: %s, %s in, %s\n' "$1" "$_pl_t" "$3"
}
progress_line(){   # progress_line <done> <of> <suite name> <exit status> <seconds since the run began>
  progress_say "$1 of $2 suite(s) finished" "$5" "$3 exited $4"
}

# The ONE place a suite's own score is read (claude-config#126). Exactly, so there is nothing to
# recognise and nothing to guess: thirty six suites once wrote their totals five different ways and
# the reader got it wrong twice in one day. Two things now need this line, the verdict and the
# check count #219 compares between runs, and a second copy of the parse would be a second rule
# about what a score is (L263).
suite_result_line(){   # suite_result_line <a suite's output> -> the exact line, or nothing
  printf '%s\n' "$1" | grep -E '^SUITE-RESULT passed=[0-9]+ failed=[0-9]+$' | tail -1
}

# What a failing suite said about its failures: each FAIL (or `not ok`) line and every line after it
# up to the next result line, at most <max> of the suite's own lines, plus one line saying so at each
# place a message was cut (claude-config#253, #2928).
#
# A message runs until the next FAIL, a passed check (a line starting `ok` or `PASS`), the suite's
# own `passed: <n>` total (273 suites print one, counted on 2026-11-14), an agreed SUITE- line, or
# the end. #253 carried only lines indented further than the FAIL, which is what the suites write by
# hand, but most suites' helpers (about 270, counted for #2928 on 2026-11-14) print the value they
# are handed as is (`echo "FAIL: $1 ($2)"`), and a value of several lines (a scan's findings, a
# hook's output) put every line after its first at the margin, where #253 ended the message: the
# report said a scan found something and never what. The source cannot say which values have
# several lines, so the rule is here, once, for every suite; #2916's scan (test-fail-margin.sh)
# still asks suites to indent what the source spells out, which needs no inference. A line that
# came at the margin is set under its FAIL line, so it reads as part of it. Blank lines inside a
# message are kept, trailing ones are not.
#
# The cap is shared out so that no message can push a FAIL line out of view: every FAIL line is
# printed, then each message gets an equal share of what is left (a short one keeps all of its
# lines), and a message that was cut says how many of its lines were not shown, where it was cut.
suite_fail_detail(){   # suite_fail_detail <a suite's output> <max lines> -> the lines, or nothing
  printf '%s\n' "$1" | awk -v max="$2" '
    function add(s) { nc[n]++; cont[n, nc[n]] = s }
    /^ *(FAIL|not ok)/ {
      n++; head[n] = $0; match($0, /^ */); ind[n] = RLENGTH; nc[n] = 0; blanks = 0; carry = 1; next
    }
    !carry { next }
    /^ *(ok|PASS)([^A-Za-z0-9_]|$)/ || /^ *passed[:=] *[0-9]/ || /^SUITE-/ { carry = 0; next }
    /^[[:space:]]*$/ { blanks++; next }
    {
      while (blanks > 0) { add(""); blanks-- }
      match($0, /^ */)
      if (RLENGTH > ind[n]) add($0); else add(sprintf("%" (ind[n] + 2) "s", "") $0)
    }
    END {
      if (n == 0) exit
      if (max < 1) max = 1
      total = 0; most = 0
      for (i = 1; i <= n; i++) { total += 1 + nc[i]; if (nc[i] > most) most = nc[i] }
      heads = (n < max) ? n : max
      left = max - heads
      # The largest per message share the lines left over can pay for, then one more line each, in
      # order, for whatever that leaves.
      share = most
      if (total > max) {
        share = 0
        while (share < most) {
          used = 0
          for (i = 1; i <= n; i++) used += (nc[i] < share + 1) ? nc[i] : share + 1
          if (used > left) break
          share++
        }
      }
      used = 0
      for (i = 1; i <= heads; i++) { keep[i] = (nc[i] < share) ? nc[i] : share; used += keep[i] }
      for (i = 1; i <= heads && used < left; i++) if (keep[i] < nc[i]) { keep[i]++; used++ }
      for (i = 1; i <= heads; i++) {
        print head[i]
        for (j = 1; j <= keep[i]; j++) print cont[i, j]
        if (keep[i] < nc[i]) printf "%" (ind[i] + 2) "s...and %d more line(s) of this message not shown\n", "", nc[i] - keep[i]
      }
      if (n > heads) {
        rest = 0
        for (i = heads + 1; i <= n; i++) rest += 1 + nc[i]
        printf "...and %d more failure(s), %d line(s) in all, not shown\n", n - heads, rest
      }
    }
  ' || true
}

# Every line where the shell said a line of a suite could not run (claude-config#1044, #5120). A
# case that calls a helper before it is defined prints `command not found` on stderr and carries
# on, adding no pass and no fail, so the suite's own result line is clean and a check that never
# ran reads as one that passed (L98). The words are matched plainly, because bash, sh and zsh all
# say them.
#
# They are not the only way. Bash runs a command word holding a slash as a path and never says
# `command not found`: a row name glued to a path, `lands"$F" x`, prints
# `<suite>: line 3: lands/var/feat: No such file or directory`, exit 127, beside a clean result
# line. So bash's own shape is read too, `<file>: line N: <one word>: <reason>` at the margin, for
# each reason it gives when it cannot run a line: no such file (127), permission denied and is a
# directory (126), and cannot execute (126, the 5.2 wording for a missing interpreter), and the bad
# interpreter line, which has no line number. A redirect bash cannot open says the same words in
# the same shape, and its command does not run either, so it counts as well.
#
# Only where `<file>` is a suite, a file named test-*.sh: the suite itself, the one a part runs, or
# a copy a suite runs under its own name. Bash names the file the line is in, and a suite's output
# also carries the stderr of everything it runs, so the same shape comes from a program under test
# failing on purpose (claude-sync's own redirects) and from a library a suite sources, where bash
# names the library even for a condition string the suite handed it to evaluate. A sourced file
# cannot be told from a sourced program under test, so neither is read; nor is `bash: ...`, which
# is a child shell speaking. A suite's own message is not this either: a program naming a missing
# file (`cat: <path>: ...`), a builtin that ran and refused its argument (`line N: cd: <path>: ...`,
# two words), or the shape quoted on an indented line. A suite that means to provoke one of these
# in its own lines keeps the shell's line out of its output and asserts on it instead.
suite_lines_not_run(){   # suite_lines_not_run <a suite's output> -> those lines, or nothing
  printf '%s\n' "$1" | grep -E \
    -e 'command not found' \
    -e '^([^[:space:]:][^:]*/)?test-[^/:]*\.sh: line [0-9]+: [^:]+: (No such file or directory|Permission denied|[Ii]s a directory|cannot execute.*)$' \
    -e '^([^[:space:]:][^:]*/)?test-[^/:]*\.sh: [^:]+: [^:]+: bad interpreter: ' || true
}

# The parts a suite said it could not measure here, one per SUITE-PART-UNMEASURED line, without the
# marker (claude-config#1444). The one reading, for the suite's line, the list under it and the
# summary, so the three cannot disagree about what a part is (L263).
suite_unmeasured_parts(){   # suite_unmeasured_parts <a suite's output> -> one part per line, or nothing
  printf '%s\n' "$1" | sed -n 's/^SUITE-PART-UNMEASURED //p'
}

# Every line saying part of a suite was not measured in a shape this runner does NOT read
# (claude-config#1444): a first word of UNMEASURED (`UNMEASURED: <what>`, `UNMEASURED-SECTIONS <n>`),
# or a SUITE-NOTE or note: line carrying the word, or the agreed line indented so it is not read
# exactly. Each of those was once dropped here (or would be), so its suite
# read as a plain pass with part of it never run. Judged on what the suite PRINTED, so a marker
# built in a variable or printed from python is caught as surely as a literal one (L247). The word
# inside a check's name (`ok: ... is UNMEASURED`) is not this, and neither are the agreed lines.
suite_unread_unmeasured(){   # suite_unread_unmeasured <a suite's output> -> those lines, or nothing
  printf '%s\n' "$1" | grep -E '^[[:space:]]*((SUITE-NOTE|note:)[[:space:]].*)?UNMEASURED([^A-Za-z]|$)|^[[:space:]]+SUITE-PART-UNMEASURED' || true
}

# Whether a run's output counts as clean by the same rules the verdict below applies to the first
# run: no line the shell could not run, and no failures on its result line where it printed one.
# The flake recheck judged by exit status alone, so a second run that exited 0 while still counting
# failures or still saying a line could not run was called FLAKY, which sends a reader looking for
# randomness that is not there (L11, L30).
suite_output_clean(){   # suite_output_clean <a suite's output> -> 0 when clean
  local r f
  [ -z "$(suite_lines_not_run "$1")" ] || return 1
  [ -z "$(suite_unread_unmeasured "$1")" ] || return 1
  r="$(suite_result_line "$1")"
  [ -n "$r" ] || return 0
  f="${r#*failed=}"
  [ "$f" -eq 0 ]
}

# Who holds the lock a run was refused, or nothing when it was not refused (claude-config#1083,
# #1312). Refused is the `SUITE-LOCK-REFUSED <who holds it>` line with no line the shell could not
# run, which
# outranks it, and no result line, since a run that printed a score ran and is judged by the score
# (L70). One reading for the first run and the flake recheck, which ask the same question (L342).
suite_lock_holder(){   # suite_lock_holder <a suite's output> -> who holds the lock, or nothing
  local l
  l="$(printf '%s\n' "$1" | grep -E '^SUITE-LOCK-REFUSED ' | tail -1)"
  [ -n "$l" ] && [ -z "$(suite_lines_not_run "$1")" ] && [ -z "$(suite_result_line "$1")" ] || return 0
  printf '%s\n' "${l#SUITE-LOCK-REFUSED }"
}

# How many checks that line reports: passed PLUS failed, which is how many checks RAN. Passed alone
# would read a suite whose checks turned red as a suite that lost checks, and those are opposite
# problems needing opposite reactions (L63).
suite_result_checks(){   # suite_result_checks <a suite's output> -> the count, or nothing
  _src_l="$(suite_result_line "$1")"
  [ -n "$_src_l" ] || return 0
  _src_p="${_src_l#*passed=}"; _src_p="${_src_p%% *}"
  _src_f="${_src_l#*failed=}"
  printf '%s' "$(( _src_p + _src_f ))"
}

dirs=""     # newline separated, deduplicated in the order found
add_dir(){  # add_dir <path>
  case "
$dirs" in *"
$1
"*) return 0 ;; esac
  dirs="$dirs$1
"
}

# Every directory of repository $1 holding a tracked test-*.sh, one per line, in the order git lists
# them, possibly repeated. The ONE reading of which directories make up the whole tree, for a bare
# run's discovery and for the share a folder run selects of it (claude-config#2034), so the two
# cannot disagree about what the whole tree is (L263).
repo_suite_dirs(){   # repo_suite_dirs <repository root>
  local f sub
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "${f##*/}" in test-*.sh) ;; *) continue ;; esac
    sub="${f%/*}"
    if [ "$sub" = "$f" ]; then printf '%s\n' "$1"; else printf '%s\n' "$1/$sub"; fi
  done <<EOF
$(git -C "$1" ls-files 2>/dev/null || true)
EOF
}

# The suites a run of directory $1 starts, one per line: the ONE reading, for the run itself and for
# counting the whole tree's suites against it (claude-config#2034). The runner's own test suite is a
# suite like any other and is run as one; it never invokes this script bare, and the guard at the top
# is what makes that true rather than a convention anybody has to remember.
suites_in_dir(){   # suites_in_dir <directory>
  local suite
  for suite in "$1"/test-*.sh; do
    [ -e "$suite" ] || continue
    [ "$suite" = "$SELF" ] && continue
    printf '%s\n' "$suite"
  done
}

if [ "$#" -gt 0 ]; then
  for d in "$@"; do add_dir "$d"; done
  source_of_dirs="named on the command line"
else
  # Asked of git rather than of `find`, so a suite living in an untracked scratch
  # copy of the repo is not picked up and an ignored build directory costs nothing
  # to walk. The root itself was worked out further up, because the timing record
  # needs it too.
  if [ -n "$root" ] && [ -d "$root" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] && add_dir "$f"
    done <<EOF
$(repo_suite_dirs "$root")
EOF
    # A repo that was READ and held no suite is a failure, and specifically NOT a
    # reason to fall back to this script's own directory. That fallback is for the
    # case below, where there is no repo at all; reaching it from here reads the
    # REAL hooks directory while claiming to have read the one it was pointed at,
    # runs this script's own test suite, and recurses without end. Measured the
    # first time the empty-repo check existed: the run had to be killed by hand.
    # A remedy scoped to the symptom that was observed is absent in the
    # neighbouring, worse failure (L173).
    if [ -z "$dirs" ]; then
      echo "run-all-tests: $root holds no test-*.sh at all, so NOTHING would be verified. Refusing to report that as a clean run." >&2
      exit 1
    fi
    source_of_dirs="discovered in $root"
  else
    # No repo above this script, which is what an installed copy under the config
    # directory looks like. Its own directory is still worth reading, and saying
    # that a narrower run happened keeps it from reading as the full one (L11).
    add_dir "$SELF_DIR"
    source_of_dirs="no repo above $SELF_DIR, so only its own directory was read"
  fi
fi

if [ "${HOOK_TESTS_LIST_ONLY:-0}" = "1" ]; then
  printf '%s' "$dirs"
  exit 0
fi

# What a FOLDER run selects of the whole tree, for the full suite slot below (claude-config#2034).
# The tree is this repository, or with no repository above the runner (an installed copy), the one
# holding the first folder named. Folders are compared by their real path, so one named twice in two
# spellings counts once, and a folder outside the tree (a suite's own fixture) counts for nothing.
FOLDER_RUN_SLOT_SHARE=50   # percent of the tree's suites at which a folder run queues like a whole run
FOLDER_RUN_SLOT_FLOOR=3    # and never below this many suites, so a run of one or two never waits
_folder_run_tree=""
_folder_run_tree_phys=""
_folder_run_in_tree=0
_folder_run_seen="
"
if [ "$#" -gt 0 ]; then
  _folder_run_tree="$root"
  [ -n "$_folder_run_tree" ] || _folder_run_tree="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null || true)"
  [ -z "$_folder_run_tree" ] || _folder_run_tree_phys="$(cd "$_folder_run_tree" 2>/dev/null && pwd -P)"
fi
folder_run_count_in_tree(){   # folder_run_count_in_tree <a named directory> <suites it holds>
  local p
  [ -n "$_folder_run_tree_phys" ] || return 0
  p="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
  case "$p/" in "$_folder_run_tree_phys"/*) ;; *) return 0 ;; esac
  case "$_folder_run_seen" in *"
$p
"*) return 0 ;; esac
  _folder_run_seen="$_folder_run_seen$p
"
  _folder_run_in_tree=$(( _folder_run_in_tree + $2 ))
}
folder_run_tree_total(){   # -> how many suites a whole run of the tree would start
  local d s n=0 seen="
"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    case "$seen" in *"
$d
"*) continue ;; esac
    seen="$seen$d
"
    while IFS= read -r s; do
      [ -n "$s" ] && n=$((n + 1))
    done <<SUITES
$(suites_in_dir "$d")
SUITES
  done <<EOF
$(repo_suite_dirs "$_folder_run_tree")
EOF
  printf '%s' "$n"
}

# A deal (below) prints the deal itself on stdout, which a job writes to a file, so this line goes to
# stderr there and the file holds nothing but the deal.
if [ -n "${HOOK_TESTS_DEAL:-}" ]; then
  echo "run-all-tests: $(printf '%s' "$dirs" | grep -c .) directory(ies), $source_of_dirs" >&2
else
  echo "run-all-tests: $(printf '%s' "$dirs" | grep -c .) directory(ies), $source_of_dirs"
fi

ran=0
failed=0
failed_names=""
flaky=0
flaky_names=""
# How many flake rechecks this run has started, which numbers each one's progress lines (#1988).
rechecks=0
empty_dirs=""
guessed_names=""

# Everything is discovered BEFORE anything runs, so the report order is fixed up front and an empty
# directory is known without waiting for the run.
suites=()
while IFS= read -r d; do
  [ -n "$d" ] || continue
  if [ ! -d "$d" ]; then
    empty_dirs="$empty_dirs  $d (no such directory)
"
    continue
  fi
  here=0
  while IFS= read -r suite; do
    [ -n "$suite" ] || continue
    here=$((here + 1))
    suites+=("$suite")
  done <<SUITES
$(suites_in_dir "$d")
SUITES
  if [ "$here" -eq 0 ]; then
    empty_dirs="$empty_dirs  $d
"
  elif [ "$#" -gt 0 ]; then
    folder_run_count_in_tree "$d" "$here"
  fi
done <<EOF
$dirs
EOF

# DEALING THE SUITES INTO PARTS, for CI's parallel jobs (claude-config#2463). One job running every
# suite took 30 to 40 minutes on main on 2026-11-09, so the workflow runs the suites as several
# jobs, and these are the two halves of that: HOOK_TESTS_DEAL=<n> deals what was just discovered into
# n parts and prints the deal, running nothing; HOOK_TESTS_DEALT=<file> with HOOK_TESTS_PART=<i> of
# HOOK_TESTS_PARTS=<n> runs only part i of that deal.
#
# Dealt by MEASURED cost, never by count (L315): each suite costs what the timing record last
# measured it at, the longest is placed first, and each goes into the part with the least so far,
# so the suite that dominates the run sits in a part of its own share rather than beside a third of
# the others. A suite with no record yet costs the median of those measured, so a new suite is
# neither free nor assumed huge. Ties go by path and then by part number, so the same record always
# gives the same deal, and every job of one run reads the ONE deal file a single job made: dealing
# in each job from a cache another run might save in between could put a suite in two parts or none.
#
# The deal is printed one suite per line, `<part>\t<path in the repo>\t<seconds>\t<measured|median>`.
# A part run refuses, running nothing, when the deal does not cover exactly what it discovers: a
# suite in no line would run in no job and read as a pass (L96, L98), and a line naming a suite this
# tree does not hold means the deal came from another commit.
#
# Both loops below run once per suite in the tree (284 on 2026-11-09), so neither starts a process
# per suite: on a Mac at a load average near 20 that day, a command substitution and an awk per
# suite made one deal take 64 seconds with a quarter of a second of processor time.
_part_rel(){ # _part_rel <suite path> -> sets _rel to its path inside the repo, or the path itself
  case "$1" in "$root"/*) _rel="${1#"$root"/}" ;; *) _rel="$1" ;; esac
}
# What suite_seconds reads, without the processes it starts: the same record, keyed as suite_key
# keys it (only a suite inside the repo has one, `%` then `/` encoded), its first field, and nothing
# unless that is a whole number. The dealing check in tests/test-ci-workflow.sh reads a record
# written under that key, so the two cannot drift apart unseen.
_part_seconds(){ # _part_seconds <suite path> -> sets _sec to its measured seconds, or empty
  local _k _v _rest
  _sec=""
  [ -n "$TIMINGS" ] && [ -n "$root" ] || return 0
  case "$1" in "$root"/*) _k="${1#"$root"/}" ;; *) return 0 ;; esac
  _k="${_k//%/%25}"; _k="${_k//\//%2F}"
  [ -f "$TIMINGS/$_k" ] || return 0
  IFS=' ' read -r _v _rest < "$TIMINGS/$_k" 2>/dev/null || [ -n "$_v" ] || return 0
  case "$_v" in ''|*[!0-9]*) return 0 ;; esac
  _sec="$_v"
}
# HOW MANY PARTS, worked out on each run (claude-config#4355). A fixed number of parts lets each part
# grow with the suites, so HOOK_TESTS_DEAL=auto deals into as many parts as keep the largest within
# HOOK_TESTS_DEAL_PART_SECONDS of measured cost, the same unit the deal is made in (L296), and never
# into more than HOOK_TESTS_DEAL_MAX_PARTS. It starts from the total over the target, and takes one
# more part while any part holding more than one suite is still over the target. A part can stay
# over the target in two ways, and the line it prints names each that holds: a suite that alone costs
# more than the target, which no number of parts brings under it (the floor), and the cap, which
# leaves a part of several suites over it. A number still deals into exactly that many parts.
_deal_target=0; _deal_cap=0
if [ "${HOOK_TESTS_DEAL:-}" = auto ]; then
  if ! _deal_target="$(whole_above_zero "${HOOK_TESTS_DEAL_PART_SECONDS:-}")"; then
    echo "run-all-tests: HOOK_TESTS_DEAL=auto needs HOOK_TESTS_DEAL_PART_SECONDS, the measured seconds one part may carry, as a positive whole number (got '${HOOK_TESTS_DEAL_PART_SECONDS:-}'). Refusing rather than guessing how many jobs the suites go to." >&2
    exit 1
  fi
  if ! _deal_cap="$(whole_above_zero "${HOOK_TESTS_DEAL_MAX_PARTS:-}")"; then
    echo "run-all-tests: HOOK_TESTS_DEAL=auto needs HOOK_TESTS_DEAL_MAX_PARTS, the most parts a run may use, as a positive whole number (got '${HOOK_TESTS_DEAL_MAX_PARTS:-}'). Refusing rather than guessing how many jobs the suites go to." >&2
    exit 1
  fi
  HOOK_TESTS_DEAL=1
fi
if [ -n "${HOOK_TESTS_DEAL:-}" ]; then
  if _wn_got="$(whole_above_zero "$HOOK_TESTS_DEAL")"; then HOOK_TESTS_DEAL="$_wn_got"; else
    echo "run-all-tests: HOOK_TESTS_DEAL='$HOOK_TESTS_DEAL' is neither auto nor a positive whole number of parts. Refusing rather than guessing how many jobs the suites go to." >&2
    exit 1
  fi
  if [ "${#suites[@]}" -lt "$HOOK_TESTS_DEAL" ]; then
    echo "run-all-tests: ${#suites[@]} suite(s) cannot fill $HOOK_TESTS_DEAL parts, so some job would run nothing. Refusing rather than reporting an empty part as a pass." >&2
    exit 1
  fi
  for s in "${suites[@]}"; do
    _part_rel "$s"; _part_seconds "$s"
    printf '%s\t%s\n' "$_rel" "$_sec"
  done | awk -F'\t' -v n="$HOOK_TESTS_DEAL" -v target="$_deal_target" -v cap="$_deal_cap" '
    # Longest first into the part with the least so far; ties by part number. Sets load[], where[]
    # and count[]; sets multi to the largest part holding more than one suite (0 for none) and alone
    # to the largest holding one (0 for none); returns the largest part.
    function deal(parts,   i, p, s, best, top) {
      for (p = 1; p <= parts; p++) { load[p] = 0; count[p] = 0 }
      for (i = 1; i <= NR; i++) {
        s = ord[i]; best = 1
        for (p = 2; p <= parts; p++) if (load[p] < load[best]) best = p
        load[best] += cost[s]; count[best]++; where[s] = best
      }
      top = 1; multi = 0; alone = 0
      for (p = 1; p <= parts; p++) {
        if (load[p] > load[top]) top = p
        if (count[p] > 1) { if (!multi || load[p] > load[multi]) multi = p }
        else if (!alone || load[p] > load[alone]) alone = p
      }
      return top
    }
    { path[NR] = $1; sec[NR] = $2; if ($2 != "") { m[++k] = $2 + 0 } }
    END {
      # The median of what was measured, the stand in for a suite with no record (one second when
      # nothing is measured, which this code sets rather than measures).
      if (k == 0) { med = 1 } else {
        for (i = 1; i <= k; i++) for (j = i + 1; j <= k; j++) if (m[j] < m[i]) { t = m[i]; m[i] = m[j]; m[j] = t }
        med = (k % 2) ? m[(k + 1) / 2] : int((m[k / 2] + m[k / 2 + 1]) / 2)
        if (med < 1) med = 1
      }
      for (i = 1; i <= NR; i++) { how[i] = (sec[i] == "") ? "median" : "measured"; cost[i] = (sec[i] == "") ? med : sec[i] + 0; ord[i] = i }
      # Longest first, then by path, so equal costs always deal the same way.
      for (i = 1; i <= NR; i++) for (j = i + 1; j <= NR; j++) {
        a = ord[i]; b = ord[j]
        if (cost[b] > cost[a] || (cost[b] == cost[a] && path[b] < path[a])) { ord[i] = b; ord[j] = a }
      }
      held = ""
      if (target > 0) {
        total = 0
        for (i = 1; i <= NR; i++) total += cost[i]
        n = int((total + target - 1) / target)
        if (n > cap) n = cap
        if (n > NR) n = NR
        if (n < 1) n = 1
        top = deal(n)
        while (multi && load[multi] > target && n < cap && n < NR) top = deal(++n)
        if (load[top] <= target) held = sprintf(" The largest part is %ds, within the %ds target per part.", load[top], target)
        else {
          if (alone && load[alone] > target) {
            for (i = 1; i <= NR; i++) if (where[i] == alone) floorpath = path[i]
            held = sprintf(" The floor: %s alone takes %ds, over the %ds target per part, so no number of parts brings it under.", floorpath, load[alone], target)
          }
          if (multi && load[multi] > target)
            held = held sprintf(" AT THE CAP of %d parts: the largest part holding more than one suite is %ds, over the %ds target per part.", cap, load[multi], target)
        }
      } else deal(n)
      for (i = 1; i <= NR; i++) {
        s = ord[i]
        printf "%d\t%s\t%d\t%s\n", where[s], path[s], cost[s], how[s]
        if (how[s] == "measured") measured++
      }
      line = ""
      for (p = 1; p <= n; p++) line = line sprintf(" part %d %ds;", p, load[p])
      printf "run-all-tests: dealt %d suite(s) into %d part(s) by measured wall clock for %d of them, the median %ds for the rest:%s%s\n", NR, n, measured + 0, med, line, held > "/dev/stderr"
    }'
  exit $?
fi
# Which part of a deal this run is, or empty for a run that is not one. Read again at the end, where
# a dealt part holds each suite's cost to a fraction of the wall limit (claude-config#3575).
dealt_part=""
_part="${HOOK_TESTS_PART:-}"; _parts="${HOOK_TESTS_PARTS:-}"; _deal="${HOOK_TESTS_DEALT:-}"
# This run's alone, never its suites': a suite that starts the runner on a fixture tree would
# otherwise inherit the part and refuse a deal that names none of its fixture's suites
# (test-fixture-runner-home.sh). Every setting lib/suite-isolation.sh names as a run's own goes
# here, each read above, so the list there is the one the runner keeps.
suite_isolation_unset_run_own
if [ -n "$_deal$_part$_parts" ]; then
  if _wn_got="$(whole_above_zero "$_part")" && _wn_got2="$(whole_above_zero "$_parts")" && [ "$_wn_got" -le "$_wn_got2" ]; then
    _part="$_wn_got"; _parts="$_wn_got2"
  else
    echo "run-all-tests: a part run needs HOOK_TESTS_PART and HOOK_TESTS_PARTS as whole numbers, the part no more than the parts (got part '$_part' of '$_parts'). Refusing rather than guessing which suites are this job's." >&2
    exit 1
  fi
  if [ -z "$_deal" ] || [ ! -s "$_deal" ]; then
    echo "run-all-tests: part $_part of $_parts was asked for, but the deal HOOK_TESTS_DEALT names ('$_deal') is missing or empty, so which suites are this part's is unknown. Refusing to run any." >&2
    exit 1
  fi
  _discovered=""
  for s in "${suites[@]}"; do _part_rel "$s"; _discovered="$_discovered$_rel
"; done
  # Every refusal is worked out before any is said, so one run names everything wrong with the deal.
  # The discovered suites reach awk through its environment, so it reads one file and never has to
  # tell two apart.
  _deal_problems="$(_PART_HERE="$_discovered" awk -F'\t' -v parts="$_parts" '
    BEGIN { n = split(ENVIRON["_PART_HERE"], h, "\n"); for (i = 1; i <= n; i++) if (h[i] != "") here[h[i]] = 1 }
    $0 == "" { next }
    NF < 2 || $1 !~ /^[0-9]+$/ { print "line " FNR " of the deal is not <part><tab><suite>: " $0; next }
    $1 < 1 || $1 > parts { print $2 " is dealt to part " $1 ", which no job of " parts " runs"; next }
    ($2 in seen) { print $2 " is dealt twice"; next }
    { seen[$2] = 1; if (!($2 in here)) print $2 " is in the deal but not in this tree, so the deal is from another commit" }
    END { for (s in here) if (!(s in seen)) print s " is in this tree but dealt to no part, so no job would run it" }
  ' "$_deal")"
  if [ -n "$_deal_problems" ]; then
    echo "run-all-tests: refusing to run part $_part of $_parts, because the deal in $_deal does not cover exactly the suites this tree holds:" >&2
    printf '%s\n' "$_deal_problems" | sed 's/^/  /' >&2
    exit 1
  fi
  # The positions, in discovery order, of the suites dealt to this part: one awk, not one per suite.
  _mine_at="$(_PART_HERE="$_discovered" awk -F'\t' -v p="$_part" '
    $1 == p { mine[$2] = 1 }
    END { n = split(ENVIRON["_PART_HERE"], h, "\n"); for (i = 1; i <= n; i++) if (h[i] in mine) print i - 1 }' "$_deal")"
  _kept=()
  for _i in $_mine_at; do _kept+=("${suites[$_i]}"); done
  if [ "${#_kept[@]}" -eq 0 ]; then
    echo "run-all-tests: part $_part of $_parts holds no suite in $_deal. Refusing to report an empty part as a pass." >&2
    exit 1
  fi
  echo "run-all-tests: part $_part of $_parts: ${#_kept[@]} of ${#suites[@]} suite(s), as dealt in $_deal"
  suites=("${_kept[@]}")
  dealt_part="$_part"
fi

ran="${#suites[@]}"
_cl_u0=""
[ -z "$dealt_part" ] || _cl_u0="$(python3 "$SELF_DIR/lib/wall_yardstick.py" unit 2>/dev/null)"

# THIS MAC'S ONE FULL SUITE SLOT (claude-config#2012). The budget above is per run, so five builders'
# full runs at once on 2026-11-01 meant five budgets on one Mac: load averages of 270 to 410 on 12
# cores, and suites stopped at their own wall clocks by load alone. So a WHOLE run (no directories
# named, the real repository, started from a fresh shell, not under CI) waits its turn in one queue,
# saying whom it waits for, and refuses at a bound (lib/full-run-slot.sh, which reuses the merge
# helper's turn rather than adding a lock).
#
# A FOLDER RUN THAT IS MOST OF THE TREE queues the same way (claude-config#2034): one whose
# directories hold at least FOLDER_RUN_SLOT_SHARE percent of the whole tree's suites, and at least
# FOLDER_RUN_SLOT_FLOOR of them. `run-all-tests.sh payload/hooks` skipped the slot for naming a
# folder, so a builder treating it as its full run still competed with every other. Counted on
# 2026-11-01 (every tracked test-*.sh, by folder): 250 suites, payload/hooks 159 (64%), tests 34
# (14%), tools 20 (8%), and no other folder more than 6 (2%). Every folder but payload/hooks together
# is 91 (36%), so half sits in the empty gap between 36% and 64%, not in the dense middle (L172):
# today every run including payload/hooks queues and no run without it does. test-full-run-slot.sh
# re-counts payload/hooks' share on every run and fails if it falls below the line (L316). The floor
# keeps a run of one or two suites free in any tree, so a focused check never waits. Only suites
# inside this repository count, so a suite running the runner on its own fixture folder never
# queues, and the folders are compared by their real path, so payload/hooks and its full path are
# one folder counted once.
#
# A suite run on its own and SECTION_ONLY never wait, so a focused check is never held behind a full
# run. HOOK_TESTS_SLOT=1 takes the slot for any run and 0 for none, for one run; unset decides as
# above.
case "$slot_named" in
  ''|0|1) ;;
  *) echo "run-all-tests: HOOK_TESTS_SLOT='$slot_named' is neither 0 nor 1. Refusing rather than guessing whether this run queues for the Mac's full suite slot." >&2; exit 1 ;;
esac
_take_slot="$slot_named"
if [ -z "$_take_slot" ]; then
  _take_slot=0
  if [ -z "$root_named" ] && [ "$_started_inside_a_run" != "1" ] && [ "${CI:-}" != "true" ]; then
    if [ "$#" -eq 0 ]; then
      _take_slot=1
    elif [ "$_folder_run_in_tree" -ge "$FOLDER_RUN_SLOT_FLOOR" ]; then
      _tree_total="$(folder_run_tree_total)"
      if [ "$_tree_total" -gt 0 ] && [ $(( _folder_run_in_tree * 100 )) -ge $(( _tree_total * FOLDER_RUN_SLOT_SHARE )) ]; then
        _take_slot=1
        echo "run-all-tests: this run selects $_folder_run_in_tree of the $_tree_total suites in $_folder_run_tree ($(( _folder_run_in_tree * 100 / _tree_total ))%), at least the ${FOLDER_RUN_SLOT_SHARE}% that makes a folder run a full run, so it takes this Mac's full suite slot like one (claude-config#2034)."
      fi
    fi
  fi
fi
if [ "$_take_slot" = 1 ]; then
  if ! { . "$SELF_DIR/lib/merge-turn.sh" && . "$SELF_DIR/lib/full-run-slot.sh"; } 2>/dev/null; then
    echo "run-all-tests: $SELF_DIR/lib/merge-turn.sh or lib/full-run-slot.sh is missing, so this whole run goes ahead without queueing for this Mac's full suite slot and may compete with other full runs (claude-config#2012)."
  elif ! full_run_slot_settings; then
    echo "run-all-tests: $FULL_RUN_SLOT_ERR. Refusing rather than guessing how long this run may wait for, or hold, this Mac's full suite slot." >&2
    exit 1
  else
    # Given back on every way out. runner_cleanup, installed once suites are found, replaces these
    # and gives it back too; doing it twice is safe.
    trap 'full_run_slot_release' EXIT
    trap 'full_run_slot_release; exit 130' INT
    trap 'full_run_slot_release; exit 143' TERM
    trap 'full_run_slot_release; exit 129' HUP
    full_run_slot_take "${_folder_run_tree:-${root:-$SELF_DIR}}"
    _slot_rc=$?
    [ "$_slot_rc" -eq 0 ] || exit "$_slot_rc"
  fi
fi
# Only once the slot is held, so a second whole run queued behind this one never empties the
# results of the run ahead of it.
results_begin
# It says whether this run's results are kept, so the caller never reads a folder this run could
# not empty as this run's.
if [ -n "$BEGUN_FILE" ]; then
  if [ -n "$RESULTS" ]; then _bg_said="results=kept"; else _bg_said="results=none"; fi
  printf '%s\n' "$_bg_said" > "$BEGUN_FILE" 2>/dev/null || echo "run-all-tests: could not write $BEGUN_FILE, so the run that started this one cannot tell when the suites began." >&2
fi
if [ "$ran" -gt 0 ]; then
  # The share each suite may take. Worked out HERE, because it depends on how many suites there
  # actually are: naming one directory holding one suite gives that suite the whole machine, which
  # is what keeps a single suite run as fast as it was. The floor of 1 is not decoration, integer
  # division reaches 0 as soon as more suites run at once than the budget, and a suite told it may
  # start nothing would either refuse or ignore the grant.
  at_once=$(( JOBS < ran ? JOBS : ran ))
  [ "$at_once" -gt 0 ] || at_once=1

  # The budget is granted to LANES, not divided equally between suites (claude-config#139). An
  # equal division gave the one suite taking most of the wall clock no more of the machine than a
  # suite finishing in a second, and that suite is launched first and is the only thing still
  # running at the end, so for most of a run there was idle budget nothing could use: measured on
  # 2026-08-21, 124 seconds against 88 the oversubscribed way it replaced.
  #
  # There are `at_once` lanes, each with a share, and a suite is granted the share of the lane it
  # launches into. Lane 1 is the first launch, which is the longest suite, because the launch order
  # is longest first. It takes the largest share the budget allows while still leaving every other
  # lane a slot of its own.
  #
  # Never more than half the budget while anything else has to run. A grant is fixed for the life
  # of the suite, so handing one suite most of the machine would leave a second long suite crawling
  # on the remainder for the whole run, which is the same defect one level down.
  #
  # Nothing here learns WHICH suite shards, or is told that any suite is slow. The shares follow
  # from the budget and from how many suites can run at once, and a hand written list of the slow
  # ones is the thing this script exists to avoid (L96).
  if [ "$at_once" -eq 1 ]; then
    _lane_first="$BUDGET"
  else
    _half=$(( (BUDGET + 1) / 2 ))
    _lane_first=$(( BUDGET - (at_once - 1) ))
    [ "$_lane_first" -le "$_half" ] || _lane_first="$_half"
  fi
  # The floor of 1 is not decoration: subtraction and integer division both reach 0 as soon as more
  # suites run at once than the budget, and a suite told it may start nothing would either refuse
  # or ignore the grant. It is also the one case where the shares add up to more than the budget,
  # and the line below says so rather than printing the budget as if it had been kept to.
  [ "$_lane_first" -ge 1 ] || _lane_first=1
  LANES=("" "$_lane_first")
  _rest=$(( BUDGET - _lane_first ))
  [ "$_rest" -ge 0 ] || _rest=0
  _others=$(( at_once - 1 ))
  if [ "$_others" -gt 0 ]; then
    _base=$(( _rest / _others ))
    _extra=$(( _rest - _base * _others ))
    _l=2
    while [ "$_l" -le "$at_once" ]; do
      _g="$_base"
      [ "$(( _l - 1 ))" -le "$_extra" ] && _g=$(( _g + 1 ))
      [ "$_g" -ge 1 ] || _g=1
      LANES[$_l]="$_g"
      _l=$(( _l + 1 ))
    done
  fi

  # Said out loud, and as a total, because the number that matters is what will be in flight and
  # that number used to be printed nowhere at all: it could only be found by multiplying a default
  # in this file by a default in another one (L182). Equal shares are printed as one number, and
  # unequal ones are listed in lane order, because a single number would be a different fact from
  # what is actually granted.
  _in_flight=0; _shares=""; _shares_equal=1
  _l=1
  while [ "$_l" -le "$at_once" ]; do
    _in_flight=$(( _in_flight + ${LANES[$_l]} ))
    _shares="$_shares, ${LANES[$_l]}"
    [ "${LANES[$_l]}" = "${LANES[1]}" ] || _shares_equal=0
    _l=$(( _l + 1 ))
  done
  if [ "$_shares_equal" -eq 1 ]; then
    _how="${LANES[1]} slot(s) each"
  else
    _how="slots of ${_shares#, }"
  fi
  echo "run-all-tests: up to $at_once suite(s) at once, $_how, so at most $_in_flight process(es) at once, against a budget of $BUDGET"
  # Under GitHub Actions the deadline is the job's OWN limit (claude-config#1901), read from the
  # workflow file and job the platform says this is, never a number copied here, which would go
  # stale the day the workflow's timeout moved (L210). Counted from the start the job's first step
  # recorded, because counted from this run's start the steps before it would be missing, and that
  # is the direction that lets the job be cancelled first. Exported, so a run started from inside
  # this one keeps the same deadline rather than deriving its own. Said out loud either way: a cap
  # nobody can see is indistinguishable from none, and none is what this exists to end (L98).
  if [ -z "$RUN_DEADLINE" ] && [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    _dl_ref="${GITHUB_WORKFLOW_REF:-}"
    _dl_rel="${_dl_ref#*/*/}"; _dl_rel="${_dl_rel%%@*}"
    _dl_job="${GITHUB_JOB:-}"
    _dl_file="${GITHUB_WORKSPACE:-}/$_dl_rel"
    _dl_min=""; _dl_why=""
    if [ -z "$_dl_ref" ] || [ "$_dl_rel" = "$_dl_ref" ] || [ -z "$_dl_rel" ]; then
      _dl_why="GITHUB_WORKFLOW_REF ('$_dl_ref') names no workflow file"
    elif [ -z "${GITHUB_WORKSPACE:-}" ]; then
      _dl_why="GITHUB_WORKSPACE is not set, so $_dl_rel cannot be found"
    elif [ -z "$_dl_job" ]; then
      _dl_why="GITHUB_JOB is not set, so which job's limit applies is unknown"
    elif [ ! -f "$_dl_file" ]; then
      _dl_why="$_dl_file does not exist"
    elif ! type workflow_job_timeout_minutes > /dev/null 2>&1; then
      _dl_why="$SELF_DIR/lib/workflow-job-timeout.sh is missing"
    else
      _dl_min="$(workflow_job_timeout_minutes "$_dl_file" "$_dl_job")"
      _dl_min="$(whole_above_zero "$_dl_min")" || { _dl_min=""; _dl_why="job '$_dl_job' in $_dl_rel carries no timeout-minutes this runner can read"; }
    fi
    if [ -n "$_dl_min" ]; then
      _dl_now="$(run_now)"
      _dl_started="${HOOK_TESTS_JOB_STARTED:-}"
      _dl_from="the job's start, as its first step recorded it"
      case "$_dl_started" in
        ''|*[!0-9]*)
          _dl_started="$_dl_now"
          _dl_from="this run's own start, because the workflow recorded no HOOK_TESTS_JOB_STARTED, so the steps before this one are not counted" ;;
      esac
      RUN_DEADLINE=$(( _dl_started + _dl_min * 60 ))
      BACKSTOP_TOLD=set
      DEADLINE_WHAT="the CI job's ${_dl_min} minute limit"
      export HOOK_TESTS_DEADLINE="$RUN_DEADLINE"
      echo "run-all-tests: the CI job is cancelled $(( RUN_DEADLINE - _dl_now ))s from now, at the ${_dl_min} minute timeout-minutes of job '$_dl_job' in $_dl_rel, counted from $_dl_from. Every flake recheck ends ${DEADLINE_RESERVE}s before that, so this report is printed first."
    else
      echo "run-all-tests: the CI job's time limit could not be read: $_dl_why. So a flake recheck is NOT held to end before the job is cancelled, and a suite that hangs again on its recheck can lose its FAIL line with the job (claude-config#1901)."
    fi
  fi
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.runner.XXXXXXXX")"
  case "${WORK%/}" in
    ''|/|"${HOME%/}") echo "run-all-tests: refusing to run: throwaway directory came back as '$WORK'." >&2; exit 1 ;;
  esac
  # Everything this run started, killed from the leaves up, and only ever DESCENDANTS: this must
  # never reach whatever started the runner (claude-config#165). Through the one shared
  # implementation, which used to be a third copy of the same walk living here (#169).
  # Overridable so a test can point it at a deliberately broken copy and check that the difference
  # is visible. Nothing in normal use sets it, and the default IS the helper beside this file.
  RUNNER_KILL_TREE="${HOOK_KILL_TREE:-$(dirname "$SELF")/lib/kill-tree.sh}"
  runner_kill_tree(){   # $1 = a pid whose descendants are to go
    [ -f "$RUNNER_KILL_TREE" ] || return 0
    bash "$RUNNER_KILL_TREE" "$1" "" 2>/dev/null || true
    return 0
  }
  if [ ! -f "$RUNNER_KILL_TREE" ]; then
    # Said out loud rather than degraded to doing nothing: a cleanup that silently stops killing
    # anything looks exactly like a run that had nothing to clean up (L98), and leaving the suites
    # running is the state #165 exists to end.
    echo "run-all-tests: no kill-tree helper at $RUNNER_KILL_TREE, so an interrupted run will NOT clean up the suites it started. They will keep running and keep competing for this machine." >&2
  fi
  runner_cleanup(){
    # The suites first, then the scratch. This runner launches as many suites at once as the budget
    # worked out above allows, and a run killed from outside left every one of them going, each still
    # holding whatever lock its own suite takes and all of them competing for the machine. Removing WORK while they are alive
    # would take their output files with them and leave the processes behind, which is the worse
    # half of the same problem.
    if [ -n "${WORK:-}" ] && [ -s "$WORK/backstop.pid" ]; then
      _bs_pid="$(cat "$WORK/backstop.pid" 2>/dev/null)"
      case "$_bs_pid" in ''|*[!0-9]*) ;; *) kill "$_bs_pid" 2>/dev/null ;; esac
    fi
    runner_kill_tree "$$"
    if [ -n "${WORK:-}" ] && [ -n "$RESULTS" ] && [ -d "$WORK" ]; then
      runner_keep_unfinished
      if mkdir -p "$RESULTS/run-work" 2>/dev/null; then
        _rw_lost=""
        for _rw_f in "$WORK"/*.lane "$WORK"/*.stopped "$WORK"/*.watch "$WORK"/*.stop-pids "$WORK"/*.ended "$WORK"/backstop.*; do
          [ -f "$_rw_f" ] || continue
          cp "$_rw_f" "$RESULTS/run-work/" 2>/dev/null || _rw_lost="$_rw_lost ${_rw_f##*/}"
        done
        [ -z "$_rw_lost" ] || echo "run-all-tests: these of this run's own records could not be kept in $RESULTS/run-work:$_rw_lost" >&2
      else
        echo "run-all-tests: $RESULTS/run-work could not be made, so none of this run's own records of its suites is kept." >&2
      fi
    fi
    [ -n "${WORK:-}" ] && rm -rf "$WORK"
    # The Mac's full suite slot, once the suites it was held for are gone (claude-config#2012).
    type full_run_slot_release > /dev/null 2>&1 && full_run_slot_release
    return 0
  }
  trap runner_cleanup EXIT
  # And on the signals an interrupt actually arrives as, which is how a run in development stops: a
  # harness timeout, a Ctrl-C, a terminal closing. EXIT alone covers a run that finishes, which is
  # the case that needed no help. Each handler ends in the status its own signal means; the EXIT
  # trap fires again on the way out and everything here is safe to do twice.
  trap 'runner_cleanup; exit 130' INT
  trap 'runner_cleanup; exit 143' TERM
  trap 'runner_cleanup; exit 129' HUP

  # Launched LONGEST FIRST, judged by what each suite was MEASURED to cost (#144). Lane 1
  # carries the largest share of the budget and lane 1 is whatever launches first, so this line
  # decides which suite the machine is actually spent on.
  #
  # It used to be judged by file SIZE, which was right only because the largest file happened to
  # be the slowest suite. Bytes are not seconds, and the day those two came apart the big share
  # would have gone to a suite that cannot use it while the slow one ran on one slot. Nothing
  # would have reported that: the run would simply be slower, which is the symptom #139 existed
  # to remove.
  #
  # Size is still the fallback, and it is the honest one for a suite nobody has measured yet: a
  # first run and a newly added suite have no record, and inventing a duration for them would be
  # a number the code made up sitting beside numbers the machine reported (L192).
  #
  # Measured suites lead, in duration order, and unmeasured ones follow in size order. The other
  # way round would hand the largest share to a brand new suite every time one was added, purely
  # for being unknown. Which of the two a run used is printed below, because a run that fell back
  # to size reads exactly like one that ordered by measurement (L11).
  #
  # Nothing here learns WHICH suite is slow from a list anybody maintains. The record is written
  # by the run itself, at the bottom of this file, from the clock (L96).
  #
  # What it ranks by is each suite's time at the smallest share it has been measured at, never the
  # last wall clock alone (claude-config#3388, rank_figure). Lane 1's grant makes a suite that
  # divides its work by its share look quick, and ranking by that time gave the sync suite lane 1 on
  # every other run, which cost about 5 minutes of every other run at a budget of 12 (measured
  # 2026-11-20 and 2026-11-21, #2589).
  # THE LIVE SPOOL, before anything runs. No suite may write into Dan's real
  # store of subagent findings, and for weeks one did: test-blank-check-cost.sh
  # sourced the spool library and only then set the override, so the location had
  # already been bound to the real one and every run left a fake finding behind.
  # 120 of them accumulated on one machine, and nothing anywhere said so; they
  # were found by looking at what a migration could not place (L2).
  #
  # Fixing that suite does not stop the next one, so this is a ratchet on the
  # class: the whole run is bracketed by a snapshot of the real spool's records,
  # and a record added under this run's id fails it (L30). Records other
  # sessions add are reported but not counted, as below.
  _live_spool="${CLAUDE_ISSUE_SPOOL_DIR:-$HOME/.claude-issue-spool}"
  _spool_before_bytes="$(cat "$_live_spool"/*.jsonl 2>/dev/null | wc -c | tr -d ' ')"
  # Every RECORD already there, so what was ADDED can be read back rather than only counted
  # (claude-config#230). The totals alone cannot say WHO wrote, and the spool is a machine wide
  # store with other legitimate writers: this Mac routinely has several Claude sessions going, and
  # a harvest firing in another project during a run reads here as a suite violating L2. Measured
  # 2026-08-30, a green run of all 44 suites was failed by 1,180 bytes written by a session working
  # in a different repository entirely.
  #
  # Records, not each file's old SIZE (claude-config#880). Judging the bytes past a file's old size
  # assumed every other writer only appends, and they do not: a clear moves records from a pending
  # file into its archive, file-errors rewrites a file in place, compaction rewrites the lot. Any of
  # those mid run put records nobody added, or the middle of one, past the old offset, and the run
  # was failed with every suite passing; measured 2026-10-06, three full runs of 116 green suites,
  # one of them while the spool SHRANK. A record that already existed anywhere in the spool is not
  # new wherever it is moved to, and removing records adds none, so a drain can never fail a run.
  # One `cat` of the whole glob, which costs about 10ms on the real 11MB spool (claude-config#239
  # is why nothing here forks once per file). What it gives up: a suite appending a line
  # byte-identical to one already in the spool is not seen, and a write under this run carries
  # this run's id, so its record can never be identical to an older one.
  _spool_before_records="$WORK/live-spool-before.jsonl"
  cat "$_live_spool"/*.jsonl > "$_spool_before_records" 2>/dev/null || true

  # WHO wrote, answered positively (claude-config#275). Reading the directory off the record tells
  # a suite from another project's session, which is what #230 needed, and it cannot tell a suite
  # from a second Claude session working in THIS repo, which is the normal case here: measured
  # 2026-09-02, a run was failed by two HARVEST FAILED records the real SubagentStop hook wrote for
  # another session, cwd this repo, at a moment when no suite in the tree could have written there.
  #
  # So the run stamps its own writes. Every suite inherits this id, the spool library puts it in
  # every record it appends, and a record carrying one was written under a test run whatever
  # directory it names. A record carrying none was not. That is one fact rather than a heuristic on
  # top of a heuristic (L70).
  #
  # A run started UNDER another run extends that run's id rather than replacing it
  # (claude-config#880), so the outer run can claim a record its nested run's suites wrote by
  # prefix, and a stamp from some unrelated run elsewhere on this machine is not this run's.
  # The id it was started under is kept, because the live store bracket below asks whether an
  # enclosing run already watches the same files (claude-config#1964).
  _runner_parent_run="${CLAUDE_SUITE_RUN_ID:-}"
  CLAUDE_SUITE_RUN_ID="${CLAUDE_SUITE_RUN_ID:+$CLAUDE_SUITE_RUN_ID/}run-all-tests.$$.$(date +%s)"
  export CLAUDE_SUITE_RUN_ID

  # And the stamp is PROVED before an absence is read as evidence. A stamping that quietly stopped
  # would make every write read as somebody else's, which is this guard going blind while passing,
  # and the guard would be the last thing to say so (L345, L98). One record through the real
  # library into a throwaway spool answers it. When it cannot be proved the run says so and counts
  # every line the live spool gains against itself, which fails closed.
  _sp_marker_works=0
  # Always the copy beside this runner, never one the environment names: a sourced path chosen by
  # the environment is one the Slack drafts gate cannot read, so it refused every session that ran
  # the runner (claude-config#2538). The suite stages a runner beside a stub library instead.
  _sp_lib="$SELF_DIR/lib/issue-spool.sh"
  if [ -r "$_sp_lib" ]; then
    _sp_canary="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.spool-proof.XXXXXXXX" 2>/dev/null || true)"
    if [ -n "$_sp_canary" ]; then
      (
        # shellcheck disable=SC1090
        . "$_sp_lib" >/dev/null 2>&1 || exit 1
        CLAUDE_ISSUE_SPOOL_DIR="$_sp_canary" issue_spool_note "$_sp_canary" \
          "proving that a write made under a test run is stamped with the run id" run-all-tests \
          >/dev/null 2>&1
      )
      grep -q -F -- "$CLAUDE_SUITE_RUN_ID" "$_sp_canary"/*.jsonl 2>/dev/null && _sp_marker_works=1
      rm -rf "$_sp_canary" 2>/dev/null || true
    fi
  fi
  if [ "$_sp_marker_works" -eq 0 ]; then
    echo "run-all-tests: a suite's own write to the live spool could not be proved to carry this run's id ($_sp_lib), so every line the live spool gains while this runs is counted against it, another session's included."
  fi

  # THE SEAM, handed to every suite (claude-config#880): a throwaway spool of this run's own, so a
  # suite that sources the library, or runs a hook, without setting the override first writes
  # there and never into the live store. Exported only AFTER the live path was read above. A suite
  # that sets its own still wins, which is what every suite in the tree already does.
  #
  # Every seam below is exported by the one call after them, from the list in lib/suite-isolation.sh,
  # which suite_deadline_arm reads too, so a suite started on its own gets the same throwaway records
  # as one started here (claude-config#2156). Each comment says why its seam exists and why it is or
  # is not bracketed; the list is where a new one is added.

  # The same seam for the push gate ledger (claude-config#1075): a suite that drives a model judged
  # push gate without pointing it elsewhere writes its fake pushes here, never into the record the
  # gates' accuracy is read from. Not bracketed like the stores below, because real pushes from
  # other sessions legitimately append to the live one during a run.

  # And the record of wrapped command refusals (claude-config#1492), whose counts decide how
  # check-wrapped-commands.sh is narrowed: a suite driving that gate without pointing it elsewhere
  # records its fixtures here, never as real use. Not bracketed, for the push ledger's reason.

  # And the record of refused GitHub sign ins (claude-config#1626), whose count across runs is what
  # says this Mac's keyring read is failing often: a suite faking a 401 through any merge gate without
  # pointing it elsewhere records it here, never as a real refusal. Not bracketed, for the push
  # ledger's reason.

  # And the phase records merge helpers and lessons reviews publish for the load window
  # (lib/merge-phase.sh, claude-config#1676, #1730): a suite that starts a review without pointing it
  # elsewhere publishes its fixture's phase here, never where tools/load-window.sh reads this Mac's.
  # Not bracketed, for the push ledger's reason: real helpers write the live one all through a run.

  # And claude-sync's log (claude-config#1486). claude-sync itself logs nowhere for a fixture home,
  # but a suite running it as a home's own config, with HOME left real, would append its lines to the
  # log the real watcher writes. A suite that names its own still wins. Not bracketed like the stores
  # below either: the live watcher appends to the real one all through a run, and an append is what
  # that bracket excuses anyway, so it would only ever report the watcher.

  # And the sleep record (lib/sleep.sh): a record of its own that does not exist, so a suite driving
  # a sleep aware hook is never silenced by the Mac really being asleep. On 2026-10-13 the first run
  # made during a night of sleep mode failed every such suite while CI, with no record, passed. A
  # suite that is ABOUT sleep names its own record and is unaffected.
  #
  # All of them, replacing whatever was inherited, as each one here always did. A list that will not
  # load stops the run before any suite starts, since every suite would then write the real records.
  . "$SELF_DIR/lib/suite-isolation.sh" || { echo "run-all-tests: refusing to run: lib/suite-isolation.sh is missing, so every suite would write into the real records." >&2; exit 1; }
  suite_isolate "$WORK" every || { echo "run-all-tests: refusing to run: the throwaway records could not be pointed at '$WORK'." >&2; exit 1; }
  mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"

  # ---- and the other live stores (claude-config#216) ----
  # The bracket above covers the store the incident happened in. The same class of mistake reaches
  # the rule files every session loads, the settings, the clone registry and the shell rc, and
  # each would be just as silent: a suite that sources a library before setting its override binds
  # to the real path, and nothing anywhere would say so.
  #
  # The generated lessons index is one file per section of LESSONS.md since claude-config#473, so
# those are ENUMERATED from disk rather than written out here: a list typed in would cover whatever
# the sections were the day somebody typed it (L41). The retired single name is still listed, so a
# suite that recreates it is caught as a creation. What the enumeration gives up is a file a suite
# CREATES under a section name that did not exist when the run started, which nothing here sees.
#
# A LIST, so adding a store is one line rather than a new guard. Compared on content, which is
  # what a rule file being damaged actually looks like: a suite that rewrites LESSONS.md with the
  # same number of bytes changes no size at all, and a size-only bracket would report that as
  # clean (L63). Attribution was deliberately NOT attempted here at first, on the belief that
  # nothing else on this machine legitimately writes these during a test run. That was false: the
  # sync applies into them (#277), another session recording a lesson adds to them (#277), and Claude
  # Code itself rewrites settings.json when a setting is picked (#1964). The verdict below names
  # which of those it can recognise.
  _live_stores="${CLAUDE_HOME:-$HOME/.claude}/LESSONS.md
${CLAUDE_HOME:-$HOME/.claude}/LESSONS-INDEX.md
${CLAUDE_HOME:-$HOME/.claude}/CLAUDE.md
${CLAUDE_HOME:-$HOME/.claude}/LESSONS-CORE.txt
$(for _lsx in "${CLAUDE_HOME:-$HOME/.claude}"/LESSONS-INDEX-*.md "${CLAUDE_HOME:-$HOME/.claude}"/LESSONS-CORE-*.md; do [ -f "$_lsx" ] && printf '%s\n' "$_lsx"; done)
${CLAUDE_HOME:-$HOME/.claude}/settings.json
$(clone_registry_for_this_home)
$(store_for_this_home "${SYNC_ZSHRC:-}" "$HOME/.zshrc")
$(watch_pid_file_for_this_home)
$(store_for_this_home "${SYNC_HOLD_FILE:-}" "$HOME/.claude-sync-hold")"
  # The clone register, the shell rc and the watcher's two markers are the Mac's, so each is listed
  # only where this run may read it (claude-config#1470): a run against a fixture home with no seam
  # for one has none, and leaves the real one to a run of this user's own config, so another session
  # rewriting it cannot fail a fixture's run.
  #
  # The last two are the watcher's own markers, added to the list by claude-config#272: they were
  # created in the same commit as this guard and left off it, so a suite that ran `claude-sync
  # watch` or `claude-sync hold` without pointing the seam at its own throwaway path wrote into the
  # real home and nothing said so. The pid marker is the one with teeth, since a stale one makes
  # the live daemon refuse to start, which stops config reaching the other Mac from a green run.
  #
  # A path that is not there is recorded as absent rather than skipped, so a suite that CREATES
  # one is caught by the same comparison. Skipping it would make creating a file the one write
  # this cannot see (L98, L214). That half was a claim until #272: neither it nor the comparison
  # had ever been seen to fire, and both now are (L1).
  #
  # A RUN STARTED UNDER ANOTHER RUN leaves to it every store that run already brackets
  # (claude-config#1964). Suites start the runner against fixture suites all the time (about 120
  # launches in test-run-all-tests.sh alone), and with CLAUDE_HOME left alone each of those bracketed
  # Dan's real ~/.claude. Their suites cannot write there, so the only change such a bracket can ever
  # see is somebody else's: on 2026-10-30 "outputStyle" was appended to settings.json while one ran
  # (a key claude-sync did not write then, shared by it only since #1962), a hand edit no
  # sync record explains, and two checks failed as live-store-pollution.
  # The enclosing run brackets the same file over a window that contains the nested one, so a nested
  # suite that really did write it is still caught, once, there; judging it here as well only adds
  # a second, shorter window that a legitimate writer lands in with nothing to tell it from a suite.
  #
  # Handed over per store, and only to a run this one is really nested in: the list comes with the
  # id of the run that exported it, and counts only when that id begins the id this run was started
  # under. A store no enclosing run brackets (a fixture's own home, a seam pointed elsewhere) is
  # judged here exactly as before, and so is everything in a run started on its own.
  _live_handed_n=0; _live_enclosing=""
  case "$_runner_parent_run" in
    '') ;;
    "${HOOK_TESTS_LIVE_BRACKETED_RUN:-(none)}"|"${HOOK_TESTS_LIVE_BRACKETED_RUN:-(none)}"/*)
      if [ -n "${HOOK_TESTS_LIVE_BRACKETED:-}" ]; then
        _live_enclosing="$HOOK_TESTS_LIVE_BRACKETED
"
        _live_own=""
        while IFS= read -r _lh_f; do
          [ -n "$_lh_f" ] || continue
          case "
$HOOK_TESTS_LIVE_BRACKETED
" in
            *"
$_lh_f
"*) _live_handed_n=$((_live_handed_n + 1)) ;;
            *) _live_own="$_live_own$_lh_f
" ;;
          esac
        done <<LIVEHANDED
$_live_stores
LIVEHANDED
        _live_stores="$_live_own"
      fi ;;
  esac
  if [ "$_live_handed_n" -gt 0 ]; then
    echo "run-all-tests: $_live_handed_n live store(s) are judged by the run this one was started under, which brackets them over a window containing this run's, so they are not judged here as well"
  fi
  # And handed on: a run started under this one sees every store bracketed by this run or by any run
  # enclosing it, each of whose windows contains its own.
  HOOK_TESTS_LIVE_BRACKETED="$_live_enclosing$_live_stores"
  HOOK_TESTS_LIVE_BRACKETED_RUN="$CLAUDE_SUITE_RUN_ID"
  export HOOK_TESTS_LIVE_BRACKETED HOOK_TESTS_LIVE_BRACKETED_RUN
  _live_fingerprint(){
    local f
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if [ -f "$f" ]; then printf '%s\t%s\n' "$f" "$(cksum < "$f" 2>/dev/null || echo unreadable)"
      else printf '%s\tabsent\n' "$f"
      fi
    done <<LIVESTORES
$_live_stores
LIVESTORES
  }
  _live_before="$(_live_fingerprint)"
  _live_started="$(date +%s)"
  # A COPY of each store as well as its fingerprint, because the verdict below needs to know what
  # KIND of change happened and a checksum cannot say (claude-config#277). These files came to about
  # 1.2MB on this Mac on 2026-10-22, which costs nothing measurable beside a run of minutes.
  #
  # Inside WORK, which runner_cleanup removes on every way out (claude-config#1494). It was a
  # directory of its own in TMPDIR, removed only in the branch below that reports a CHANGED store,
  # so nearly every run left it behind: 2,971 of them, about 1.2MB each, in this Mac's TMPDIR on
  # 2026-10-22.
  _live_copies="$(mktemp -d "$WORK/live-copies.XXXXXXXX" 2>/dev/null || true)"
  if [ -n "$_live_copies" ]; then
    _lcp_n=0
    while IFS= read -r _lcp_f; do
      [ -n "$_lcp_f" ] || continue
      _lcp_n=$((_lcp_n + 1))
      printf '%s\t%s\n' "$_lcp_f" "$_live_copies/$_lcp_n" >> "$_live_copies/index"
      [ -f "$_lcp_f" ] && cp "$_lcp_f" "$_live_copies/$_lcp_n" 2>/dev/null
    done <<LIVECOPY
$_live_stores
LIVECOPY
  fi

  _timed=0
  launch_order="$(
    i=0
    for suite in "${suites[@]}"; do
      _sec="$(suite_seconds "$suite")"
      if [ -n "$_sec" ]; then _have=1; rank_key "$_sec"; _sec="$_rank_key"; else _have=0; _sec=0; fi
      printf '%s	%s	%s	%s	%s\n' \
        "$_have" "$_sec" "$(wc -c < "$suite" | tr -d ' ')" "$i" "$suite"
      i=$((i + 1))
    done | sort -t "$(printf '\t')" -k1,1nr -k2,2nr -k3,3nr -k5,5
  )"
  _timed="$(printf '%s\n' "$launch_order" | awk -F"$(printf '\t')" '$1 == 1' | grep -c . || true)"
  echo "run-all-tests: launch order from measured wall clock for ${_timed:-0} of $ran suite(s), file size for the rest"
  # And the order itself, named, before anything starts (claude-config#209). The line above says
  # which RULE was used and this one says what that rule produced, which are different facts: a
  # run can order by measurement and still put the wrong suite first if the records are stale.
  #
  # It is also the only load-proof way to check the rule. The lane a suite is handed is two removes
  # from the order (a lane is reused the moment the suite in it finishes), so a check that reads a
  # lane is really reading how busy the machine was, and one did: it failed once in 233 CI runs and
  # cost a full re-run to learn nothing (L293). This is computed here, before the first launch, so
  # nothing the machine does afterwards can move it.
  echo "run-all-tests: launch order: $(printf '%s\n' "$launch_order" | awk -F"$(printf '\t')" 'NF{printf "%s%s", (NR>1 ? " " : ""), $5}' | sed "s#[^ ]*/##g")"

  [ -z "$GHR_CHECK" ] || ghr_named "${suites[@]}"
  if [ -n "$RUN_DEADLINE" ] && [ -n "$BACKSTOP_TOLD" ]; then
    _bs_after=$(( RUN_DEADLINE - $(run_now) - BACKSTOP_RESERVE ))
    _bs_at=""
    [ "$RUN_CLOCK_KIND" != file ] || { run_clock 2>/dev/null && _bs_at=$(( _rc_now + _bs_after )); }
    ( set -m; env -u LD_PRELOAD -u FAKETIME -u FAKETIME_DONT_FAKE_MONOTONIC -u FAKE_UTIME \
        HOOK_TESTS_RUN_CLOCK="$RUN_CLOCK_FILE" bash "$SELF_DIR/lib/run-backstop.sh" "$$" "$WORK" "$_bs_after" \
        "$BACKSTOP_POLL" "$BACKSTOP_RESERVE" "$DEADLINE_WHAT" "$RUNNER_KILL_TREE" "$BACKSTOP_PIDFILE" "$_bs_at" < /dev/null &
      echo "$!" > "$WORK/backstop.pid" )
    echo "run-all-tests: the backstop stops every suite still running ${BACKSTOP_RESERVE}s before $DEADLINE_WHAT, and starts none after that, so a suite that outlives its own wall clock fails by name before the run is cut off."
  fi
  lane_pid=(); share_of=()
  _l=1
  while [ "$_l" -le "$at_once" ]; do lane_pid[$_l]=""; _l=$(( _l + 1 )); done
  while IFS="$(printf '\t')" read -r _have _sec _size idx suite; do
    [ -n "$suite" ] || continue
    # Wait for a LANE, and remember which one: the share a suite is handed is its lane's, so a
    # suite launching into a share that has just come free takes that share and the total in flight
    # stays put. bash 3.2 has no `wait -n`, so the lanes are polled; the sleep is short enough not
    # to matter beside a suite that takes seconds, and the loop can never spin free because it only
    # continues once a pid has really gone. A suite whose pid could not be tested keeps its lane.
    lane=0
    while [ "$lane" -eq 0 ] && [ ! -e "$WORK/backstop.fired" ]; do
      _l=1
      while [ "$_l" -le "$at_once" ]; do
        p="${lane_pid[$_l]:-}"
        if [ -z "$p" ] || ! pid_not_gone "$p"; then lane="$_l"; break; fi
        _l=$(( _l + 1 ))
      done
      [ "$lane" -eq 0 ] && sleep 0.2
    done
    if [ -e "$WORK/backstop.fired" ]; then
      ( : > "$WORK/$idx.not-started"
        printf "STOPPED BY THE RUN: %s was not started, because the run's backstop had fired %ss before %s.\n" "$(basename "$suite")" "$BACKSTOP_RESERVE" "$DEADLINE_WHAT" > "$WORK/$idx.stopped"
        cp "$WORK/$idx.stopped" "$WORK/$idx.out"
        : > "$WORK/$idx.sec"; : > "$WORK/$idx.load"
        printf '1' > "$WORK/$idx.rc"
        results_keep "$idx" "$suite" ) < /dev/null &
      continue
    fi
    # Timed on run_clock, read by the shell itself, so timing a suite costs no process of its own
    # and cannot perturb what it is measuring. The exit status is written
    # LAST, because that file is what marks a suite finished and a reader of it must not find a
    # suite that has an exit status but no duration.
    #
    # Its stdin is /dev/null, never this loop's. Under the Mac's bash 3.2 a job started here shares
    # the here-document the loop reads its launch list from, so one suite reading stdin to the end
    # took every name still waiting: each then reported no exit status, "killed or never started",
    # and 93 of 101 failed on 2026-10-13. Linux CI's bash never showed it.
    #
    # Safe as it is although its exit lands whenever it likes (#1989, L1035): from the first launch to
    # the bare wait after this loop the runner writes nothing (it only reads the list, looks and
    # sleeps), so no exit can interrupt one of its writes; the suite's own progress line is written by
    # the job itself, whose children are all waited for in the foreground.
    # _run_at is the run clock's reading when the suite launched; its progress line says how long
    # the whole run has been going from RUN_CLOCK_BEGAN, on the same clock.
    ( run_clock; _run_at="$_rc_now"
      printf '%s\t%s\t%s\n' "$(exec sh -c 'echo $PPID')" "$_run_at" "$suite" > "$WORK/$idx.lane"
      suite_start "$suite" "${LANES[$lane]}" "$WORK/$idx.out" "$WORK/$idx.ghrec"; _src=$?
      : > "$WORK/$idx.ended"
      if [ -e "$WORK/$idx.stopped" ]; then
        [ ! -s "$WORK/$idx.out" ] || [ -z "$(tail -c 1 "$WORK/$idx.out")" ] || printf '\n' >> "$WORK/$idx.out"
        cat "$WORK/$idx.stopped" >> "$WORK/$idx.out"
      fi
      # Less any time it said it spent waiting for a lock another run held (#1297): that is the
      # other run's cost, and recorded as this suite's it would set launch order and the slowest
      # list by how busy the machine was rather than by the suite (L323). Never below zero.
      # Empty when the run clock could not be read at either end, which leaves the suite not measured.
      # _elapsed stays the whole time since it started, for the line naming a suite that was stopped.
      run_clock_since "$_run_at"; _spent="$_rc_since"; _elapsed="$_rc_since"
      if [ -n "${HOOK_TESTS_SUITE_SECONDS:-}" ]; then
        _ss_k="$(suite_key "$suite")"
        if [ -n "$_ss_k" ] && [ -f "$HOOK_TESTS_SUITE_SECONDS/$_ss_k" ]; then
          _ss_v=""; IFS= read -r _ss_v < "$HOOK_TESTS_SUITE_SECONDS/$_ss_k" || true
          case "$_ss_v" in ''|*[!0-9]*) ;; *) _spent="$_ss_v" ;; esac
        fi
      fi
      _waited="$(grep -E '^SUITE-LOCK-WAITED [0-9]+$' "$WORK/$idx.out" 2>/dev/null | tail -1)"
      _waited="${_waited#SUITE-LOCK-WAITED }"
      case "$_waited" in
        ''|*[!0-9]*) ;;
        # Nothing to take it from when the suite was not measured.
        *) if [ -z "$_spent" ]; then :
           elif [ "$_waited" -ge "$_spent" ]; then _spent=0; else _spent=$(( _spent - _waited )); fi ;;
      esac
      printf '%s' "$_spent" > "$WORK/$idx.sec"
      # A suite STOPPED AT ITS OWN WALL CLOCK is named now, not only in the report (claude-config#1901).
      # The report waits for every suite to finish and may then run this one again, and on
      # 2026-10-29 the CI job was cancelled in between both times, so the one suite that hung was
      # never named at all. Read from lib/suite-deadline.sh's own line, anchored on this suite's
      # name, so a suite whose output merely quotes the wording is not named for it.
      _stopped="$(grep -E "^(FAIL|STOPPED, UNMEASURED): $(basename "$suite" | sed 's/[.[\*^$]/\\&/g') ran past its own wall clock of [0-9]+s and was stopped" "$WORK/$idx.out" 2>/dev/null | sed -n '1s/.*ran past its own wall clock of \([0-9][0-9]*\)s.*/\1/p')"
      if [ -n "$_stopped" ]; then
        printf 'run-all-tests: STOPPED %s ran past its own wall clock of %ss and was stopped after it ran for %s. Named now, while other suites may still be running; its verdict is printed with the rest.\n' "$(basename "$suite")" "$_stopped" "$(run_clock_words "$_elapsed")"
      fi
      # The load the moment it finished, read for every suite because a failure is only known once
      # its output is judged below, by which time the moment has passed (claude-config#1083).
      load_average_one_minute > "$WORK/$idx.load" 2>/dev/null
      printf '%s' "$_src" > "$WORK/$idx.rc"
      results_keep "$idx" "$suite"
      # Its place in the order suites finished, taken by creating done.<n>: mkdir either makes the
      # folder or fails because another suite just did, so two suites finishing at once never print
      # the same count. It starts from how many are taken already, so it is normally one mkdir, and
      # it is bounded, so a work folder that has gone cannot spin it; the count is then unknown.
      _done_n=1
      set -- "$WORK"/done.*
      [ -e "$1" ] && _done_n=$(( $# + 1 ))
      until mkdir "$WORK/done.$_done_n" 2>/dev/null; do
        _done_n=$(( _done_n + 1 ))
        [ "$_done_n" -le "$ran" ] || { _done_n='?'; break; }
      done
      run_clock_since "$RUN_CLOCK_BEGAN"
      progress_line "$_done_n" "$ran" "${suite##*/}" "$_src" "$_rc_since" ) < /dev/null &
    lane_pid[$lane]=$!
    # The share it was granted, kept beside its time, because its time means nothing without it: a
    # suite that divides its work by its share measures a fraction of its ordinary time in lane 1
    # (claude-config#3388). A variable, not a file, so the runner still writes nothing until the wait.
    share_of[$idx]="${LANES[$lane]}"
  done <<LAUNCH
$launch_order
LAUNCH
  wait

  # What this run MEASURED, written down for the next one (claude-config#144). This is the whole
  # source of the launch order above: no list anywhere names the slow suites, and nobody has to
  # remember to update one when a suite gets slower (L96).
  #
  # Written by the parent, after everything has finished, so there is exactly one writer and the
  # children never touch the store. Each record is its own file, written to a temporary name and
  # renamed over the old one, so two runs at once cannot interleave into a half written record and
  # neither can lose the other's work beyond the last one winning, which is the correct answer for
  # a measurement anyway.
  #
  # A suite that FAILED is recorded like any other. What is being measured is what the suite costs
  # the machine, and a suite that fails after doing all its work costs exactly what it did.
  #
  # Nothing is ever deleted here. A record for a suite that no longer exists is never read, since
  # records are looked up by the paths of the suites this run actually found, and a run over ONE
  # named directory legitimately mentions almost none of them. Deleting whatever a run did not
  # mention would turn every narrow run into a purge of everything else (L211).
  # What this run ran, and what the LAST one ran, both read before a single record is rewritten
  # (claude-config#219). The order matters and is the whole of it: the write below replaces the
  # record this comparison is against, so reading afterwards would compare every suite with itself
  # and no drop could ever be seen (L105).
  #
  # And from the same read, the figure each suite will be ranked by from now on (claude-config#3388):
  # rank_figure of its record and this run's measurement for a suite whose run counts (it measured a
  # whole number of seconds and left a result line, the same test the writer below applies), or the
  # figure its record already holds for one that does not. Worked out whether or not the store is
  # on, because the check further down that names a wrong lead asks the same question the launch
  # order does and must get the same answer (L261).
  # wall_now is the wall clock THIS run read for the suite, and nothing else: the only figure the
  # cost ceiling below may judge (claude-config#3575). Not rank_now, which rank_figure may keep
  # above the reading when the record names a smaller share: right for the launch order, and not
  # what the suite took. Empty where this run read no time.
  now_checks=(); prev_checks=(); rank_now=(); rank_share=(); wall_now=()
  _ci=0
  for suite in ${suites[@]+"${suites[@]}"}; do
    now_checks[$_ci]="$(suite_result_checks "$(cat "$WORK/$_ci.out" 2>/dev/null)")"
    suite_record "$suite"
    # Empty, never zero, for a first run, a new suite and a record from before #219: a suite
    # compared against a stored zero has dropped nothing, so a zero here would hide the one case
    # the comparison exists to catch (L90, L98).
    prev_checks[$_ci]="$_rec_checks"
    rank_now[$_ci]="$_rec_sec"; rank_share[$_ci]="$_rec_share"
    _rn_sec="$(cat "$WORK/$_ci.sec" 2>/dev/null)"
    case "$_rn_sec:${now_checks[$_ci]}" in
      *[!0-9:]*|:*|*:) ;;
      *)
        _rn_fig="$(rank_figure "$_rec_sec" "$_rec_share" "$_rn_sec" "${share_of[$_ci]:-}")"
        rank_now[$_ci]="${_rn_fig%% *}"; rank_share[$_ci]="${_rn_fig#* }"; wall_now[$_ci]="$_rn_sec" ;;
    esac
    _ci=$((_ci + 1))
  done

  if [ -n "$TIMINGS" ]; then
    _rec_bad=0
    _rec_dir=1
    mkdir -p "$TIMINGS" 2>/dev/null || _rec_dir=0
    if [ "$_rec_dir" -eq 1 ]; then
      _ri=0
      for suite in ${suites[@]+"${suites[@]}"}; do
        _rk="$(suite_key "$suite")"
        _rv="$(cat "$WORK/$_ri.sec" 2>/dev/null)"
        # The check count joins the duration in the same record. A suite that left no score line
        # (it was killed, it refused, it comes from outside this repo) records its seconds alone
        # rather than a fabricated zero, so the next run reads no count for it and says it had
        # none, instead of reporting that everything it had is gone (L90).
        _rc="${now_checks[$_ri]:-}"
        _rf="${rank_now[$_ri]:-}"; _rs="${rank_share[$_ri]:-}"
        _ri=$((_ri + 1))
        [ -n "$_rk" ] || continue
        case "$_rv" in ''|*[!0-9]*) continue ;; esac
        # A suite that left NO result line is not recorded at all (claude-config#229). It was
        # recorded, and what it recorded was however long it took to refuse: the sync suite exits
        # in well under a second when it meets its own lock, so one overlapping run wrote a zero
        # over a real measurement, and the launch order then put the slowest suite in this repo
        # second from last while this script reported a measured order for all of them. Observed
        # 2026-08-30, where the record read zero against a suite measured at 231 seconds in the
        # same session. The run is simply slower and nothing reads as wrong (L330).
        #
        # Zero seconds is a true measurement of a suite that did nothing and an honest measurement
        # of a suite that had nothing to do, and the store holds only the number. What separates
        # them is already here: a suite that did its work prints its own SUITE-RESULT line, and one
        # that refused, died, or could not run here does not.
        #
        # The existing record is LEFT ALONE rather than cleared, because the last run that really
        # did the work is a better answer than none, and being wrong about launch order costs wall
        # clock and nothing else.
        case "$_rc" in ''|*[!0-9]*) continue ;; esac
        # The figure worked out above and the share it stands for, never this run's wall clock
        # alone (claude-config#3388). A share nobody recorded leaves the record at two fields,
        # which the next run reads as a figure of unknown share and replaces.
        case "$_rf" in ''|*[!0-9]*) _rf="$_rv"; _rs="" ;; esac
        case "$_rs" in ''|*[!0-9]*) _rline="$_rf $_rc" ;; *) _rline="$_rf $_rc $_rs" ;; esac
        _rt="$TIMINGS/.writing.$$.$_rk"
        if printf '%s\n' "$_rline" > "$_rt" 2>/dev/null && mv -f "$_rt" "$TIMINGS/$_rk" 2>/dev/null; then
          :
        else
          rm -f "$_rt" 2>/dev/null
          _rec_bad=$((_rec_bad + 1))
        fi
      done
    fi
    # Said out loud, never swallowed. A store that cannot be written leaves every future run
    # ordering by file size while reading as though it were ordering by measurement, and the only
    # symptom of that is a run that is slower than it needs to be (L11, L98).
    if [ "$_rec_dir" -eq 0 ]; then
      echo "run-all-tests: could not create $TIMINGS, so nothing was recorded and the next run will order by file size. Set HOOK_TESTS_TIMINGS to somewhere writable, or to empty to turn the record off." >&2
    elif [ "$_rec_bad" -gt 0 ]; then
      echo "run-all-tests: $_rec_bad suite time(s) could not be written to $TIMINGS, so the next run will order those by file size." >&2
    fi
  fi
fi

# Reported in the order they were FOUND. Two runs of the same tree then produce the same page, so a
# difference between them is a difference in the suites rather than in the machine's mood.
#
# Each line also carries what that suite COST (claude-config#150). #144 already measured it and
# wrote it down, and the launch order is decided by it, but nothing said the number to a person, so
# "the full run got slower" named no suite anybody could act on. That is the gap #107 closed one
# level down, inside the sync suite, by giving every section its own duration and ending with the
# slowest ones named.
#
# Read from what THIS run measured, never from the timing store. The two hold the same figure by
# the time this loop runs, and the measurement is the one that survives the store being switched
# off, unwritable, or absent for a suite that lives outside the repo and has no key. The store also
# keeps records for suites that no longer exist, deliberately unpruned, so a summary fed from it
# would name suites this run never found.
# How many suites this run could compare against the last one (claude-config#219). Said out loud
# for the same reason the launch order's rule is: a run that compared NOTHING prints exactly the
# silence of a run in which nothing dropped, and the silence is the entire signal here (L98). A
# first run, a store switched off, a store nobody could write and a suite added today all reach
# this line as a smaller number rather than as no line at all.
if [ "$ran" -gt 0 ]; then
  _cmp=0
  _ci=0
  while [ "$_ci" -lt "$ran" ]; do
    if [ -n "${prev_checks[$_ci]:-}" ] && [ -n "${now_checks[$_ci]:-}" ]; then
      _cmp=$((_cmp + 1))
    fi
    _ci=$((_ci + 1))
  done
  echo "run-all-tests: check counts compared against the last run for $_cmp of $ran suite(s)"
fi

slow_profile=""
unmeasured_names=""
notrun=0
notrun_names=""
# The subset of those refused their lock (#1083), whose remedy is different from having no repository.
lock_names=""
lock_count=0
# And those that ran but could not measure what they judge (#1146), whose remedy is different again.
blind_names=""
blind_count=0
# And those stopped at their deadline on a machine busier than its cores (#1330), counted apart
# from all of these, because they ran, judged nothing, and keep the run from being a pass.
overload_names=""
overload_count=0
# And those that ran with parts they could not measure here (#1444): passes, but not whole ones.
partial=0
partial_names=""
# Started empty, so a run that left nothing unmeasured says so rather than keeping a list from an
# earlier run (#3312). One that cannot be written is said, never a reason to fail the run.
if [ -n "$UNMEASURED_RECORD" ] && ! { : > "$UNMEASURED_RECORD"; } 2>/dev/null; then
  echo "run-all-tests: the record of unmeasured parts, $UNMEASURED_RECORD, cannot be written, so no later step can list them." >&2
  UNMEASURED_RECORD=""
fi
divisions=""
idx=0
for suite in ${suites[@]+"${suites[@]}"}; do
    name="$(basename "$suite")"
    out="$(cat "$WORK/$idx.out" 2>/dev/null)"
    code="$(cat "$WORK/$idx.rc" 2>/dev/null)"
    # What this suite said about dividing its OWN work (claude-config#232). A passing suite's
    # output is printed nowhere, so a suite that went back to counting its sections instead of
    # using what it measured would simply be slower, on every run, with nothing anywhere saying so:
    # the silent regression this whole milestone existed to remove, one level up (L3, L98).
    while IFS= read -r _div_line; do
      [ -n "$_div_line" ] || continue
      divisions="$divisions
  $name: $_div_line"
    done <<DIVISIONS
$(printf '%s\n' "$out" | grep -E '^SUITE-DIVISION ' | sort -u || true)
DIVISIONS
    # A suite that left no duration is SAID to have left none. Printing 0s instead would be the
    # most reassuring figure available: it reads as a suite that cost nothing rather than as one
    # nobody measured, and a run where everything was killed would read as an instant run (L11,
    # L90). The duration is written before the exit status, so a suite with neither was killed or
    # never started and the line below already says that too.
    secs="$(cat "$WORK/$idx.sec" 2>/dev/null)"
    case "$secs" in
      ''|*[!0-9]*)
        dur="(not measured)"
        unmeasured_names="$unmeasured_names $name" ;;
      *)
        dur="(${secs}s)"
        slow_profile="$slow_profile$(printf '%06d\t%s' "$secs" "$name")
" ;;
    esac
    case "$code" in ''|*[!0-9]*) code=1; out="$out
run-all-tests: this suite left no exit status, so it was killed or never started." ;; esac
    # The load when it finished, kept for the failure line below (claude-config#1083).
    load_now="$(cat "$WORK/$idx.load" 2>/dev/null)"
    stopped_by_backstop=""
    [ ! -e "$WORK/$idx.stopped" ] || stopped_by_backstop=1
    [ ! -e "$WORK/$idx.not-started" ] || stopped_by_backstop=never
    idx=$((idx + 1))
    # Read before every other outcome, because it outranks them: a suite with a line the shell could
    # not run is failed whatever else it said, including that it could not run (#1044, #5120).
    unran_lines="$(suite_lines_not_run "$out")"
    # A suite REFUSED ITS LOCK because another run of it holds it (claude-config#1083). It did not
    # run, so it is not a pass (L98), and nothing about its code was judged, so it is not a FAIL
    # either (L11): counting it as one made a Mac busy with several agents read as broken code. Said
    # in one agreed shape carrying who holds the lock, so the reader knows what to wait for.
    #
    # Two limits, so this cannot become a way out of being judged (L70). A suite that ALSO printed a
    # score ran, and is judged by the score. And under CI, where one job owns the runner and nothing
    # else should be holding the lock, a refusal means the suite never ran on the run that decides
    # the merge, so it fails there.
    lock_holder="$(suite_lock_holder "$out")"
    if [ -n "$lock_holder" ]; then
      if [ "${CI:-}" = "true" ]; then
        failed=$((failed + 1))
        failed_names="$failed_names $name"
        printf '  FAIL  %-38s %-26s %s\n' "$name" "refused the suite lock" "$dur"
        printf '          It is held by %s. Under CI nothing else should hold it, so this suite never ran.\n' "$lock_holder"
        continue
      fi
      notrun=$((notrun + 1))
      notrun_names="$notrun_names $name"
      lock_names="$lock_names $name"
      lock_count=$((lock_count + 1))
      printf '  NOT RUN %-37s %s\n' "$name" "refused the suite lock, held by $lock_holder"
      continue
    fi
    # A suite STOPPED AT ITS DEADLINE ON AN OVERLOADED MACHINE (claude-config#1330). On 2026-10-18
    # seven suites ran past their deadlines in one full run at a load average of about 30 on 12
    # cores and all seven passed on the recheck, so the FAIL each one got was not a measurement.
    # lib/suite-deadline.sh judges the load when it stops a suite, through the shared reader, and
    # says SUITE-DEADLINE-UNMEASURED <why> only when the load beyond the suite's own share was more
    # than the machine has cores. That gets its own verdict and its own count. Not ok, because a
    # suite that was stopped verified nothing (L98), and not NOT RUN, because it did run and the
    # remedy is different. Not FAIL either, or a busy Mac reads as broken code (L11). And not a pass
    # for the RUN: the verdict below keeps it red, since a hang the change introduced looks exactly
    # like this on a busy Mac and must not go green there (L288). Under CI it fails outright.
    #
    # Not a way out of being judged: a line the shell could not run, or any FAIL the suite printed
    # before it was stopped, outranks the line, and the suite is then judged a FAIL as before.
    stop_line="$(printf '%s\n' "$out" | grep -E '^SUITE-DEADLINE-UNMEASURED ' | sed -n 1p)"
    stop_fail="$(printf '%s\n' "$out" | grep -E '^ *(FAIL|not ok)' | sed -n 1p)"
    if [ -n "$stop_line" ] && [ -z "$unran_lines" ] && [ -z "$stop_fail" ]; then
      stop_why="${stop_line#SUITE-DEADLINE-UNMEASURED }"
      if [ "${CI:-}" = "true" ]; then
        failed=$((failed + 1))
        failed_names="$failed_names $name"
        printf '  FAIL  %-38s %-26s %s\n' "$name" "unmeasured, overloaded" "$dur"
        printf '          It %s. Under CI a run must measure what it judges, so this fails.\n' "$stop_why"
        continue
      fi
      overload_count=$((overload_count + 1))
      overload_names="$overload_names $name"
      printf '  UNMEASURED %-34s %s %s\n' "$name" "$stop_why" "$dur"
      continue
    fi
    # A suite that RAN BUT COULD NOT MEASURE what it judges (claude-config#1146): the secret scan
    # when it cannot list or copy the tree it scans. Its passes are over controls, never over the
    # thing it exists to judge, so it is not a pass (L98), and nothing about the code failed, so it
    # is not a FAIL either (L11, L411). Read as the lock refusal is read: NOT RUN with its reason
    # here, a failure under CI. The pre push scanner gate reads the same line the same way.
    #
    # A score with failures in it outranks the line: a suite that found something is judged by it.
    blind_line="$(printf '%s\n' "$out" | grep -E '^SUITE-UNMEASURED ' | sed -n 1p)"
    blind_score="$(suite_result_line "$out")"
    if [ -n "$blind_line" ] && [ -z "$unran_lines" ] && { [ -z "$blind_score" ] || [ "${blind_score#*failed=}" = "0" ]; }; then
      blind_why="${blind_line#SUITE-UNMEASURED }"
      blind_more="$(printf '%s\n' "$out" | grep -cE '^SUITE-UNMEASURED ' || true)"
      [ "${blind_more:-1}" -gt 1 ] && blind_why="$blind_why (and $(( blind_more - 1 )) more)"
      if [ "${CI:-}" = "true" ]; then
        failed=$((failed + 1))
        failed_names="$failed_names $name"
        printf '  FAIL  %-38s %-26s %s\n' "$name" "could not measure" "$dur"
        printf '          %s. Under CI a run must measure what it judges, so this fails.\n' "$blind_why"
        continue
      fi
      notrun=$((notrun + 1))
      notrun_names="$notrun_names $name"
      blind_names="$blind_names $name"
      blind_count=$((blind_count + 1))
      printf '  NOT RUN %-37s %s\n' "$name" "could not measure: $blind_why"
      continue
    fi
    # A suite that could not run HERE, said in one agreed shape exactly as the score is
    # (claude-config#155). Its own outcome, never folded into ok and never into FAIL: a suite that
    # did not run must not read as one that passed (L98), and it must not read as broken code
    # either, or the reader is sent looking for a fault that is not there (L11).
    nr_line="$(printf '%s\n' "$out" | grep -E '^SUITE-NOT-RUN ' | tail -1)"
    if [ -n "$nr_line" ] && [ -z "$unran_lines" ]; then
      nr_reason="${nr_line#SUITE-NOT-RUN }"
      if [ "$repo_present" -eq 1 ]; then
        # It says it cannot run, and the runner found a repository, so the two disagree. That is a
        # broken suite rather than a place it cannot run, and it fails the run.
        failed=$((failed + 1))
        failed_names="$failed_names $name"
        printf '  FAIL  %-38s %-26s %s\n' "$name" "claimed it could not run" "$dur"
        printf '          It printed SUITE-NOT-RUN, but a repository WAS found at %s, so nothing was stopping it.\n' "$root"
        printf '          The reason it gave: %s\n' "$nr_reason"
        continue
      fi
      # Before giving up on it, try the CHECKOUT (claude-config#237). These suites audit the
      # repository and this is a deployed copy with no repository above it, but the checkout the
      # config came FROM is on this same Mac, so the gap the pull announced on every single run
      # was one it could close itself. Announced and never closed is what teaches a reader to skip
      # the line, and it meant a hook change could ship having been checked by 46 of 49 suites
      # with nobody noticing which three were missed (measured 2026-09-02).
      #
      # The checkout is NAMED by whoever runs this, never guessed: claude-sync passes its own
      # SYNC_REPO, which is the one directory that certainly holds the payload these hooks came
      # from. A guess would be the defect this repo keeps removing.
      rerun_from=""
      if [ -n "${RUN_ALL_TESTS_CHECKOUT:-}" ] && [ -f "${RUN_ALL_TESTS_CHECKOUT%/}/payload/hooks/$name" ]; then
        rerun_from="${RUN_ALL_TESTS_CHECKOUT%/}/payload/hooks"
      fi
      if [ -n "$rerun_from" ]; then
        rr_out="$(cd "$rerun_from" && RUN_ALL_TESTS_CHECKOUT="" bash "./$name" 2>&1)"; rr_rc=$?
        rr_nr="$(printf '%s\n' "$rr_out" | grep -E '^SUITE-NOT-RUN ' | tail -1)"
        if [ -n "$rr_nr" ]; then
          # It could not run THERE either. That is a different fact from having no checkout, and
          # it is reported as its own, because a re-run that changed nothing must not read like
          # one that was never attempted (L98, L11).
          notrun=$((notrun + 1))
          notrun_names="$notrun_names $name"
          printf '  NOT RUN %-37s %s\n' "$name" "$nr_reason (and not from $rerun_from either: ${rr_nr#SUITE-NOT-RUN })"
          continue
        fi
        if [ "$rr_rc" -eq 0 ]; then
          printf '  ok    %-38s %-26s %s\n' "$name" "passed from the checkout" "$dur"
          printf '          %s\n' "$(checkout_provenance "${RUN_ALL_TESTS_CHECKOUT%/}")"
          continue
        fi
        failed=$((failed + 1))
        failed_names="$failed_names $name"
        printf '  FAIL  %-38s %-26s %s\n' "$name" "failed from the checkout" "$dur"
        printf '          %s\n' "$(checkout_provenance "${RUN_ALL_TESTS_CHECKOUT%/}")"
        printf '%s\n' "$rr_out" | tail -25 | sed 's/^/          /'
        continue
      fi
      notrun=$((notrun + 1))
      notrun_names="$notrun_names $name"
      printf '  NOT RUN %-37s %s\n' "$name" "$nr_reason"
      continue
    fi
    # The suite's own result line, which is ONE agreed shape every suite in this repo prints:
    # `SUITE-RESULT passed=<n> failed=<n>`. Read exactly, so there is nothing to recognise and
    # nothing to guess (claude-config#126).
    #
    # Before it, thirty six suites wrote their totals five different ways and this had to work out
    # which line was the score. It got that wrong twice in one day: it printed
    # `ok: #105 even though every check inside it passed` in the column where a verdict belongs,
    # and once that was fixed it read `PASS=805 FAIL=0` as 805 failures, because the two count
    # forms read as one alternation match "805 FAIL". A number the producer already knows exactly
    # should never be recovered by pattern matching its prose (L107).
    result="$(suite_result_line "$out")"
    guessed=0
    if [ -n "$result" ]; then
      p_count="${result#*passed=}"; p_count="${p_count%% *}"
      tally="${result#*failed=}"
      summary="$p_count passed, $tally failed"
    else
      # The fallback, kept because a suite can legitimately exit before it prints anything (no
      # python3, no jq, a refusal), and because a suite from outside this repo would not know the
      # convention. It SAYS it was used: a reader that quietly guesses is how the two defects above
      # survived, and drift back to guessing has to be visible rather than comfortable (L93).
      guessed=1
      guessed_names="$guessed_names $name"
      summary="$(printf '%s\n' "$out" | grep -EI '[Pp][Aa][Ss][Ss][A-Za-z]*[^0-9]{0,4}[0-9]+|[0-9]+[^0-9]{0,4}[Pp][Aa][Ss][Ss]' \
                   | grep -EI '[Ff][Aa][Ii][Ll][A-Za-z]*[^0-9]{0,4}[0-9]+|[0-9]+[^0-9]{0,4}[Ff][Aa][Ii][Ll]' | tail -1)"
      # The count AFTER the word is tried first and the count before it only if that finds nothing,
      # because the two forms are not exclusive and read as one alternation `PASS=805 FAIL=0`
      # matches "805 FAIL".
      tally="$(printf '%s' "$summary" | grep -Eio 'fail(ed|ure)?[^0-9A-Za-z]{0,3}[0-9]+' | tail -1 | grep -Eo '[0-9]+' || true)"
      if [ -z "$tally" ]; then
        tally="$(printf '%s' "$summary" | grep -Eio '[0-9]+ +fail(ed|ure)?' | tail -1 | grep -Eo '[0-9]+' || true)"
      fi
      [ -n "$summary" ] || summary="(no result line, and no tally could be read)"
    fi
    # The parts it could not measure here, on its own line beside its passes, so a suite that ran
    # half its checks never reads as the same plain pass as one that ran them all (claude-config#1444).
    parts="$(suite_unmeasured_parts "$out")"
    n_parts="$(printf '%s\n' "$parts" | grep -c . || true)"
    case "$n_parts" in ''|*[!0-9]*) n_parts=0 ;; esac
    if [ "$n_parts" -gt 0 ]; then
      summary="$summary, $n_parts unmeasured"
      partial=$((partial + 1))
      partial_names="$partial_names $name"
      [ -z "$UNMEASURED_RECORD" ] || printf '%s\n' "$parts" | awk -v s="$name" 'NF { print s "\t" $0 }' >> "$UNMEASURED_RECORD"
    fi
    # And any line saying so in a shape this runner does not read, which fails the suite: read past,
    # it is the silence this exists to end (#1444, L613).
    stray_lines="$(suite_unread_unmeasured "$out")"
    if [ "$code" -ne 0 ] || { [ -n "$tally" ] && [ "$tally" -gt 0 ]; } || [ -n "$unran_lines" ] || [ -n "$stray_lines" ]; then
      failed=$((failed + 1))
      failed_names="$failed_names $name"
      # Was it a FLAKE? Run it once more and say so (claude-config#245).
      #
      # Three suites failed three separate full runs on 2026-08-31 on three different assertions and
      # passed cleanly every time they were run on their own. A suite that fails at random teaches
      # everyone to re-run rather than read, so a real regression there arrives looking exactly like
      # the noise, and nothing anywhere counted how often it happened.
      #
      # The re-run does NOT rescue the suite. It stays failed and the run stays red, because a retry
      # that turns a red suite green hides the price the flake is actually costing (L293). What the
      # second run buys is the word FLAKY beside it, which is the thing a reviewer needs and cannot
      # otherwise get without reproducing it by hand.
      #
      # Paid only on a suite that already failed, so a green run costs nothing extra.
      #
      # Run inside a subshell and behind a deadline, because the suite being re-run is by definition
      # one that just misbehaved. `test-vanish.sh` in this runner's own suite kills its PARENT: run
      # directly, that parent is this script, and the first version of this recheck killed the
      # runner mid report. The subshell puts a throwaway process in the way, and the deadline means
      # a suite that hangs on the second run costs a bounded wait rather than the whole run (L110).
      _flake=""
      _fl_kept=""
      # Held to the run's deadline as well (claude-config#1901): the time left before it, less the
      # reserve for printing the rest of the report, on the same clock as the allowance below. None
      # left, it is not started at all, and the FAIL line says so rather than reading as a plain
      # failure (L11).
      _fl_stop_at=""
      _fl_skip=""
      if [ "$stopped_by_backstop" = never ]; then
        _fl_skip=" (not run: the run's backstop had fired before it started)"
      elif [ "$FLAKE_RECHECK" = "1" ] && [ -n "$stopped_by_backstop" ]; then
        _fl_skip=" (not rechecked: the run's backstop stopped it)"
      elif [ "$FLAKE_RECHECK" = "1" ] && [ -e "$WORK/backstop.fired" ]; then
        _fl_skip=" (not rechecked: the run's backstop had fired ${BACKSTOP_RESERVE}s before $DEADLINE_WHAT, so no suite is started)"
      elif [ "$FLAKE_RECHECK" = "1" ] && [ -n "$RUN_DEADLINE" ]; then
        _fl_left=$(( RUN_DEADLINE - DEADLINE_RESERVE - $(run_now) ))
        if [ "$_fl_left" -le 0 ]; then
          _fl_skip=" (not rechecked: $DEADLINE_WHAT leaves no time to run it again)"
        else
          if run_clock; then _fl_stop_at=$(( _rc_now + _fl_left )); else _fl_skip=" (not rechecked: the run clock could not be read, so the recheck's wait could not be timed, nor $DEADLINE_WHAT kept)"; fi
        fi
      fi
      # The recheck's own limit is on the run clock too, so with no reading it is not started: a
      # limit counted from nothing would stop it at once, and read as it running too long.
      if [ -z "$_fl_skip" ] && [ "$FLAKE_RECHECK" = "1" ] && ! run_clock; then
        _fl_skip=" (not rechecked: the run clock could not be read, so the recheck's wait could not be timed)"
      fi
      if [ -n "$_fl_skip" ]; then
        _flake="$_fl_skip"
      elif [ "$FLAKE_RECHECK" = "1" ]; then
        _fl_max="$FLAKE_RECHECK_MAX"
        case "$secs" in
          ''|*[!0-9]*) ;;
          *) [ "$(( secs * 3 ))" -gt "$_fl_max" ] && _fl_max="$(( secs * 3 ))" ;;
        esac
        # The trailing assignment and explicit exit are load bearing. Bash replaces the subshell
        # with the command when that command is the LAST thing in it, so the plain form left the
        # suite's PPID pointing at this script again and `kill -9 "$PPID"` went on killing the
        # runner. Something after it keeps a real process in between.
        # Its output is kept, because a recheck is judged by the same rules as the first run, not
        # by its exit status alone (claude-config#1044).
        # Asked to wait for no lock: the deadline above is set by what the suite measured, so a
        # recheck queued behind another run would be called hung for waiting (#1297, L11).
        #
        # Said as it starts and as it ends (claude-config#1988). The rechecks run after the last
        # suite has finished, one at a time, each allowed up to three times the suite's own time, so
        # without these a run with a failure went quiet for minutes after the last progress line,
        # the hung look #1979 ended. Numbered, so no two lines are the same and the job watcher
        # cannot read them as repeating. The end line gives the exit status, never FLAKY: that is
        # decided below from the recheck's whole output (L11).
        rechecks=$(( rechecks + 1 ))
        run_clock_since "$RUN_CLOCK_BEGAN"
        progress_say "flake recheck $rechecks started" "$_rc_since" "$name allowed up to ${_fl_max}s"
        # Nothing is written while it runs (the loop below only looks and sleeps), and it is reaped on
        # both paths before the next line is, so its exit cannot interrupt a write (L1035, #1989).
        # Started the way its first run was, with the share it ran in, and recorded to a record of
        # its own that the gh call check does not read (suite_start, #5102).
        ( suite_start "$suite" "${share_of[$((idx - 1))]:-}" "$WORK/$((idx - 1)).recheck" "$WORK/$((idx - 1)).recheck-ghrec" recheck
          _fl_rc=$?; exit "$_fl_rc" ) < /dev/null &
        _fl_pid=$!
        # Both limits on one clock, run_clock, in seconds: whichever comes first ends the wait, and
        # the poll only decides how often that is looked at (#1901).
        # A reading that fails ends the wait (run_clock has said why) and is named as the reason it
        # was stopped, since no limit was measured to have passed.
        _fl_unread=0; _fl_began=""; _fl_cut=""
        if run_clock; then _fl_began="$_rc_now"; _fl_cut=$(( _fl_began + _fl_max )); else _fl_unread=1; fi
        _fl_by_deadline=0
        if [ "$_fl_unread" -eq 0 ] && [ -n "$_fl_stop_at" ] && [ "$_fl_stop_at" -lt "$_fl_cut" ]; then
          _fl_cut="$_fl_stop_at"; _fl_by_deadline=1
        fi
        while [ "$_fl_unread" -eq 0 ] && pid_not_gone "$_fl_pid"; do
          run_clock || { _fl_unread=1; break; }
          [ "$_rc_now" -lt "$_fl_cut" ] || break
          sleep "$FLAKE_RECHECK_POLL"
        done
        if pid_not_gone "$_fl_pid"; then
          # It outlasted its deadline, so it is not a flake and it is not a clean failure either.
          # Said out loud rather than folded into the FAIL line, because a suite that hangs on the
          # second run is a different problem from one that fails on it (L11). And which deadline,
          # because a recheck cut short to print the report before the run's own deadline did
          # not run out its allowance and is not known to hang (#1901).
          runner_kill_tree "$_fl_pid" 2>/dev/null || true
          kill -9 "$_fl_pid" 2>/dev/null || true
          # Reaped here, before the line below, or its exit lands while that line is being written and
          # bash 3.2 cuts the write short (L1035, #1989). After a KILL the wait returns at once.
          wait "$_fl_pid" 2>/dev/null || true
          run_clock_since "$_fl_began"; _fl_took="$(run_clock_words "$_rc_since")"
          run_clock_since "$RUN_CLOCK_BEGAN"
          progress_say "flake recheck $rechecks stopped" "$_rc_since" "$name still running after $_fl_took"
          if [ "$_fl_unread" -eq 1 ]; then
            _flake=" (recheck stopped: the run clock could not be read while it ran, so how long it ran is not measured and its limit could not be kept)"
          elif [ "$_fl_by_deadline" -eq 1 ]; then
            _flake=" (recheck stopped after $_fl_took, so this report is printed before $DEADLINE_WHAT)"
          else
            _flake=" (recheck timed out after $_fl_took, its allowance of ${_fl_max}s)"
          fi
        else
          wait "$_fl_pid"; _fl_rc=$?
          run_clock_since "$_fl_began"; _fl_took="$(run_clock_words "$_rc_since")"
          run_clock_since "$RUN_CLOCK_BEGAN"
          progress_say "flake recheck $rechecks ended" "$_rc_since" "$name exited $_fl_rc after $_fl_took"
          _fl_out="$(cat "$WORK/$((idx - 1)).recheck" 2>/dev/null)"
          _fl_holder="$(suite_lock_holder "$_fl_out")"
          if [ "$_fl_rc" -eq 0 ] && suite_output_clean "$_fl_out"; then
            _flake=" FLAKY"
            flaky=$((flaky + 1))
            flaky_names="$flaky_names $name"
            # The first run's whole output, kept past this run's work folder (#1788, L297): the
            # recheck passed, so that output is the only record of what went wrong.
            if [ -z "$FLAKY_OUTPUT" ]; then
              _fl_kept="first run's whole output not kept: HOOK_TESTS_FLAKY_OUTPUT is empty"
            elif kept_output_save "$FLAKY_OUTPUT" "$name" <<< "$out"; then
              _fl_kept="first run's whole output kept in $KEPT_OUTPUT_PATH"
            else
              _fl_kept="first run's whole output could not be kept: $KEPT_OUTPUT_WHY"
            fi
          elif [ -n "$_fl_holder" ]; then
            # Refused its lock, so it never ran and reproduced nothing (#1312). Asked to wait for
            # none, it meets any other run of the suite this way, and a bare FAIL read as a failure
            # seen twice (L11). The first failure still stands, so the suite stays failed.
            _flake=" (recheck could not run: the suite lock is held by $_fl_holder)"
          fi
        fi
      fi
      # A suite whose runs were recorded says so, read from the record its first run left, so a
      # failure the recording itself causes is read with that in view (#5102).
      _rec=""
      [ ! -e "$WORK/$((idx - 1)).ghrec" ] || _rec=" (run with its gh calls recorded)"
      printf '  FAIL  %-38s %-26s %s%s%s\n' "$name" "$summary" "$dur" "$_flake" "$_rec"
      # How busy the machine was when it finished, beside the failure rather than in a log nobody
      # reads with it, so a failure caused by load reads as one (claude-config#1083, L356).
      printf '          %s\n' "$(load_average_note "$load_now")"
      [ -z "$_fl_kept" ] || printf '          %s\n' "$_fl_kept"
      # The line the shell could not run, named first because it is why a suite with a clean score
      # is red.
      if [ -n "$unran_lines" ]; then
        printf '          The shell said a line of it could not run, so whatever that line was to do never happened:\n'
        printf '%s\n' "$unran_lines" | awk -v n="$FAIL_DETAIL_MAX" 'NR <= n' | sed 's/^/            /'
      fi
      if [ -n "$stray_lines" ]; then
        printf '          It said part of it was not measured in a shape this runner does not read, so that part would have vanished from this report:\n'
        printf '%s\n' "$stray_lines" | awk -v n="$FAIL_DETAIL_MAX" 'NR <= n' | sed 's/^/            /'
        printf '          Print each part as one line, SUITE-PART-UNMEASURED <what was not measured, and why>, which is counted on its line and named below.\n'
      fi
      # And WHY. A one line verdict is enough on a machine where you can just run the suite
      # again; it is useless where you cannot, which is the whole point of running these
      # somewhere else (claude-config#101). The failing lines are printed, and the count is
      # said out loud when there are more than fit, so a truncated report cannot read as a
      # complete one.
      # EVERY line of the message, not only the line the word FAIL is on (claude-config#253).
      #
      # This used to be a grep for lines STARTING with FAIL, so a multi line message lost everything
      # after its first line. The suites that give the most useful detail are the ones that lost the
      # most of it: on the red run of b94b29a both messages ended mid sentence, on an open
      # parenthesis, and what was cut off was the files, the counts and the remedy. Diagnosing it
      # meant checking out the failing commit and running the suite by hand to read a message the
      # runner had already been handed (L148).
      #
      # A message runs from its FAIL line to the next result line, and its lines that came at the
      # margin are set under it (claude-config#2928); suite_fail_detail says why and how it is capped.
      detail="$(suite_fail_detail "$out" "$FAIL_DETAIL_MAX")"
      # Where a line the shell could not run is the only reason, its lines above are the detail, and the tail
      # of the output would only print them a second time.
      [ -n "$detail" ] || [ -n "$unran_lines" ] || [ -n "$stray_lines" ] || detail="$(printf '%s\n' "$out" | tail -n "$FAIL_DETAIL_MAX")"
      [ -z "$detail" ] || printf '%s\n' "$detail" | sed 's/^/          /'
    else
      printf '  ok    %-38s %-26s %s\n' "$name" "$summary" "$dur"
    fi
    # Each part it could not measure, under its line whether it passed or failed, with the reason it
    # gave (claude-config#1444). Capped, saying how many were hidden, as the notes below are.
    if [ "$n_parts" -gt 0 ]; then
      printf '%s\n' "$parts" | grep . | awk -v n="$SUITE_PART_UNMEASURED_MAX" 'NR <= n' | sed 's/^/          unmeasured: /'
      if [ "$n_parts" -gt "$SUITE_PART_UNMEASURED_MAX" ]; then
        printf '          unmeasured: ...and %s more, not shown\n' "$(( n_parts - SUITE_PART_UNMEASURED_MAX ))"
      fi
    fi
    # A LINE THE SUITE MARKED AS WORTH SEEING (claude-config#505). Everything a suite says is
    # dropped except its summary and, on a failure, its FAIL lines. That is right for chatter and
    # wrong for a MEASUREMENT: #492 put the sync suite's section time budget figure on that suite's
    # own headline, where nothing in CI ever prints it, so the budget could be totalling nothing on
    # every run and this log would read exactly the same. A guard nobody can watch pass is not
    # measuring anything as far as a reader can tell (L98, L557).
    #
    # Printed whether the suite passed or failed, because a measurement is most worth having on the
    # run that went wrong. Capped, because a suite that marked everything would flood the report
    # and the report is the thing this cap exists to keep readable (L36). The cap SAYS when it
    # bites, so a truncated set cannot read as the whole of it.
    notes="$(printf '%s\n' "$out" | grep -E '^SUITE-NOTE ' | sed 's/^SUITE-NOTE //' || true)"
    if [ -n "$notes" ]; then
      n_notes="$(printf '%s\n' "$notes" | grep -c . || true)"
      case "$n_notes" in ''|*[!0-9]*) n_notes=0 ;; esac
      printf '%s\n' "$notes" | awk -v n="$SUITE_NOTE_MAX" 'NR <= n' | sed 's/^/          note: /'
      if [ "$n_notes" -gt "$SUITE_NOTE_MAX" ]; then
        printf '          note: ...and %s more line(s) this suite marked, not shown\n' "$(( n_notes - SUITE_NOTE_MAX ))"
      fi
    fi
    # Fewer checks than last time, said where the verdict is read (claude-config#219). Under both
    # branches, because a suite can lose checks and go red in the same change and the drop is then
    # the more useful half of the two.
    #
    # Not a failure. Counts legitimately fall when tests are deleted, and a guard that goes red on
    # a deliberate deletion is one somebody learns to work around. What it cannot be is invisible:
    # a suite that finished early and honestly (a fixture glob matching nothing, a loop over an
    # empty list, a case table that lost a row) reports its smaller number as a clean pass, and
    # nothing else in this run is comparing it with anything (L288).
    #
    # BOTH numbers, on the line. "fewer checks" alone sends the reader to run the suite again to
    # find out how many fewer, which is the whole cost this is meant to save (L11, L80).
    _pc="${prev_checks[$((idx - 1))]:-}"
    _nc="${now_checks[$((idx - 1))]:-}"
    if [ -n "$_pc" ] && [ -n "$_nc" ] && [ "$_nc" -lt "$_pc" ]; then
      printf '          %s ran fewer checks than the last run: %s now, %s then. Deliberate, or did it finish early?\n' \
        "$name" "$_nc" "$_pc"
    fi
done

echo
# The slowest, named, which is what somebody reads when a run got slower (claude-config#150). Built
# from the suites this run actually FOUND and actually measured, so it can never name a suite that
# is no longer in the repo, and a suite nobody measured is named separately rather than sorted in
# at zero.
# Did the run LEAD with the suite that turned out to be slowest (claude-config#229)? The launch
# order decides which suite gets the largest share of the budget and is the only thing still
# running at the end, so getting it wrong costs the whole run. Nothing said so: a store holding a
# bad record still produces a confident "launch order from measured wall clock" line naming every
# suite it ran, and the only symptom is a run that took longer than it needed to.
#
# Said only when it is WRONG. A run that led correctly is the ordinary case and a line on every run
# is one nobody reads (L36).
#
# Judged by the figure the launch order itself ranks by, never by this run's wall clock
# (claude-config#3388). The lead ran in lane 1 with the largest share, so a suite dividing its work
# by its share finished there sooner than suites it would outlast in any other lane, and comparing
# wall clocks named a correct lead as wrong: in this run that is what made the next one lead with
# something else. The figure is what the next run will order by, so this says the lead was wrong
# exactly when the next run will lead with another suite. Strictly more as rank_key compares, so a
# tie, settled by size and path, is not called wrong; and a lead with no figure at all is not judged.
if [ -n "${launch_order:-}" ] && [ -n "${rank_now[*]+set}" ]; then
  _lead_i="$(printf '%s\n' "$launch_order" | awk -F"$(printf '\t')" 'NR == 1 { print $4 }')"
  _lead_first="$(printf '%s\n' "$launch_order" | awk -F"$(printf '\t')" 'NR == 1 { print $5 }')"
  _lead_first="${_lead_first##*/}"
  _lead_fig="${rank_now[${_lead_i:-0}]:-}"
  _lead_slowest=""; _lead_top="$_lead_fig"
  _li=0
  for suite in ${suites[@]+"${suites[@]}"}; do
    _lf="${rank_now[$_li]:-}"
    case "$_lf:$_lead_top" in
      *[!0-9:]*|:*|*:) ;;
      *) rank_key "$_lead_top"; _lk_top="$_rank_key"; rank_key "$_lf"
        if [ "$_rank_key" -gt "$_lk_top" ]; then _lead_top="$_lf"; _lead_slowest="${suite##*/}"; fi ;;
    esac
    _li=$((_li + 1))
  done
  if [ -n "$_lead_first" ] && [ -n "$_lead_slowest" ] && [ "$_lead_first" != "$_lead_slowest" ]; then
    echo "run-all-tests: the suite launched first is not the one that costs the most: it led with $_lead_first and $_lead_slowest costs more (${_lead_top}s against ${_lead_fig}s, each at the smallest share it has been measured at)."
    echo "  Lane 1 carries the largest share of the budget and is whatever launches first, so this run spent the machine on the wrong suite."
    echo "  The order comes from $TIMINGS. A record there that measured a refusal rather than a run is how this happens (#229)."
  fi
fi

# Echoed where the run's own verdict is read, and only when a suite said something. A line printed
# on every run whether or not anything divides its work is a line nobody reads (L36).
if [ -n "$divisions" ]; then
  echo "how each suite divided its own work:$divisions"
fi

if [ -n "$slow_profile" ]; then
  echo "slowest suites:"
  # `awk NR<=5` rather than `head -5`, which leaves on its fifth line and can kill its own producer
  # under pipefail (claude-config#132, L183).
  printf '%s' "$slow_profile" | sort -r | awk 'NR <= 5' | while IFS="$(printf '\t')" read -r _pd _pn; do
    [ -n "$_pn" ] || continue
    printf '  %ds %s\n' "$((10#$_pd))" "$_pn"
  done
  echo
fi
# Did the run leave anything in the real spool? The record comparison below ALWAYS runs
# (claude-config#884). It used to run only when the file list or the total byte count had moved,
# and a stamped write landing while another session removed exactly as many bytes left both
# unchanged, so the pollution passed. A proxy for "something was added" is not the quantity this
# guard protects (L63, L367); the comparison itself is one awk over the spool, about the cost of
# the `cat` that measured the size.
_spool_after_bytes="$(cat "${_live_spool:-}"/*.jsonl 2>/dev/null | wc -c | tr -d ' ')"
{
  # ONE rule (claude-config#880): the run fails only when the spool gained a line stamped with THIS
  # run's id, or the id of a run nested inside it. Every suite is pointed at a throwaway spool
  # above, so a suite has no reason to be here at all, and a write it makes through the library
  # carries the stamp wherever it lands. Anything else, a record another session added, drained,
  # moved or rewrote, is not this run's doing and never fails it.
  #
  # Earlier forms judged unstamped records by their directory, by a missing directory, by their
  # place in a file, and then by their date and key order, and each of those red healthy runs
  # whenever another session drained or rewrote the spool mid run: three full runs of 116 green
  # suites on 2026-10-06 alone. A suite bypassing the seam AND the library is not chased here.
  #
  # The one exception is a stamp that could not be PROVED above: then an absence of stamps proves
  # nothing, so every added line counts against the run, which fails closed and says why (L345).
  #
  # Added lines are those present NOWHERE in the spool at the start, so a moved record is not one.
  # Matched on FILENAME rather than NR == FNR, which treats the first spool file as the "before" set
  # whenever the snapshot is empty. A snapshot that could not be written compares against nothing.
  _sp_before_file="${_spool_before_records:-}"
  [ -n "$_sp_before_file" ] && [ -r "$_sp_before_file" ] || _sp_before_file=/dev/null
  _sp_added="$(LC_ALL=C awk -v before="$_sp_before_file" \
    'FILENAME == before { seen[$0] = 1; next } !($0 in seen)' \
    "$_sp_before_file" "${_live_spool:-}"/*.jsonl 2>/dev/null)"
  _sp_mine=""; _sp_theirs=""
  while IFS= read -r _sp_line; do
    [ -n "$_sp_line" ] || continue
    # The directory is read for the message only; it decides nothing.
    _sp_cwd="$(printf '%s' "$_sp_line" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    _sp_run="$(printf '%s' "$_sp_line" | sed -n 's/.*"suite_run"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    case "$_sp_run" in
      "${CLAUDE_SUITE_RUN_ID:-(none)}"|"${CLAUDE_SUITE_RUN_ID:-(none)}"/*)
        _sp_mine="$_sp_mine
    ${_sp_cwd:-(no directory recorded)} (written under this test run, id $_sp_run)" ;;
      *)
        if [ "$_sp_marker_works" -eq 0 ]; then
          _sp_mine="$_sp_mine
    ${_sp_cwd:-(no directory recorded)} (counted because the run id could not be proved)"
        else
          _sp_theirs="$_sp_theirs
    ${_sp_cwd:-(no directory recorded)}"
        fi ;;
    esac
  done <<SPOOLADDED
$_sp_added
SPOOLADDED
  if [ -n "$_sp_mine" ]; then
    echo "SUITES WROTE INTO THE LIVE SPOOL at $_live_spool. A test must be structurally unable to"
    echo "  touch live data (L2). Bytes went from ${_spool_before_bytes:-?} to ${_spool_after_bytes:-?}."
    echo "  Records this run wrote:"
    printf '%s\n' "$_sp_mine"
    echo "  Find the suite that writes into the live spool rather than the throwaway one this run"
    echo "  hands it in CLAUDE_ISSUE_SPOOL_DIR."
    # Counted as a failed suite, so the run's own verdict says so rather than
    # leaving the notice to be scrolled past.
    failed=$((failed + 1))
    failed_names="$failed_names live-spool-pollution"
  elif [ -n "$_sp_theirs" ]; then
    # Said, not silent. The spool changed and this run did not do it, which is worth knowing when
    # reading any timing this run reports, but it is not a fault in these tests.
    echo "The live spool at $_live_spool grew while this ran, from work in other directories:"
    printf '%s\n' "$_sp_theirs" | sort -u
    echo "  Another Claude session was working elsewhere on this machine. Not this run's doing, and not counted against it."
  fi
}
# The other live stores, the same bracket (claude-config#216).
_live_after="$(_live_fingerprint 2>/dev/null || true)"
if [ -n "${_live_before:-}" ] && [ "$_live_before" != "$_live_after" ]; then
  # NAMED, not counted: which file changed is the whole of what a person needs, and a count sends
  # them to diff six paths by hand (L11, L80).
  #
  # Built first and printed after, because one of these stores has a legitimate writer that is not
  # a suite and the verdict depends on which changes are left once it is accounted for.
  _lc_blamed=""; _lc_noted=""
  # Asked ONCE, before the loop: it is a fact about the run rather than about any one store, and
  # asking per store would read the registry six times to get the same answer.
  _lc_applied="$(sync_applied_since "${_live_started:-}" || true)"
  while IFS= read -r _lc_line; do
    [ -n "$_lc_line" ] || continue
    _lc_path="${_lc_line%%	*}"
    _lc_was="$(printf '%s\n' "$_live_before" | awk -F"$(printf '\t')" -v f="$_lc_path" '$1 == f && !got { print $2; got = 1 }')"
    _lc_now="${_lc_line#*	}"
    [ "$_lc_was" = "$_lc_now" ] && continue
    if [ -n "$_lc_applied" ]; then
      _lc_noted="$_lc_noted  $_lc_path: was [$_lc_was], now [$_lc_now]
"
      continue
    fi
    if live_store_only_gained "$_lc_path"; then
      _lc_noted="$_lc_noted  $_lc_path: lines were added to it and none were removed or changed, which is what the sync and another session recording a lesson both do, and not what a suite bound to the real path does.
"
      continue
    fi
    if live_store_regenerated_with_lessons "$_lc_path"; then
      _lc_noted="$_lc_noted  $_lc_path: regenerated from LESSONS.md, which gained lines in the same window, keeping at least as many lines as it had, which is what recording a lesson does to a generated lessons file.
"
      continue
    fi
    if _lc_settings="$(live_settings_changed_by_hand "$_lc_path")"; then
      _lc_noted="$_lc_noted  $_lc_path: only $_lc_settings changed, none of them a setting this config writes, with the rest of the file carried over as it was, which is a person's own settings edit (Claude Code's /model, a plugin toggle, or by hand). A suite editing the real file in place that way would read the same, and none here does (claude-config#1969).
"
      continue
    fi
    if [ "$_lc_path" = "$(watch_pid_file_for_this_home)" ] && watch_marker_is_not_ours "$_lc_path"; then
      _lc_noted="$_lc_noted  $_lc_path: rewritten by a watcher this run did not start, so it is the live daemon restarting rather than a suite.
"
      continue
    fi
    _lc_blamed="$_lc_blamed  $_lc_path: was [$_lc_was], now [$_lc_now]
"
  done <<LIVEAFTER
$_live_after
LIVEAFTER
  if [ -n "$_lc_blamed" ]; then
    echo "SUITES CHANGED A LIVE STORE. A test must be structurally unable to touch live data (L2)."
    printf '%s' "$_lc_blamed"
    echo "  Find the suite that sources a library, or runs a hook, without pointing CLAUDE_HOME (or"
    echo "  the relevant override) at its own throwaway directory FIRST."
    failed=$((failed + 1))
    failed_names="$failed_names live-store-pollution"
  fi
  if [ -n "$_lc_noted" ]; then
    # Said, not silent, and not counted. The same shape as the spool line above: a store this run
    # did not write still changed while it ran, which is worth knowing when reading anything else
    # the run reports (L98).
    echo "A live store changed while this ran, and not because of these tests:"
    printf '%s' "$_lc_noted"
    [ -n "$_lc_applied" ] && echo "  The sync applied config into this Mac while these ran ($_lc_applied), and these stores are what an apply writes."
  fi
fi
if [ -n "$GHR_CHECK" ] && [ -n "${WORK:-}" ] && [ "$ran" -gt 0 ] && ! ghr_check "$WORK"; then
  failed=$((failed + 1))
  failed_names="$failed_names gh-call-check"
fi
if [ -n "$dealt_part" ] && [ "$ran" -gt 0 ]; then
  SUITE_COST_PERCENT=50
  _cl_lib="$SELF_DIR/lib/suite-deadline.sh"
  _cl_from=""
  # SUITE_WALL_TIMEOUT, when set, is the limit every suite of this run was armed with in place of the
  # default, so it is the limit judged.
  if [ -n "${SUITE_WALL_TIMEOUT+set}" ]; then
    _cl_limit="$SUITE_WALL_TIMEOUT"; _cl_from=" SUITE_WALL_TIMEOUT sets for this run"
  else
    _cl_limit="$(sed -n 's/^SUITE_WALL_DEFAULT=\([0-9][0-9]*\)$/\1/p' "$_cl_lib" 2>/dev/null)"
  fi
  # SUITE_WALL_SCALE, when set, multiplies every suite's limit in this run, the one above included
  # (the nightly run at a shifted clock, whose preload slows every suite), so the limit judged is
  # the product.
  _cl_scale_bad=""
  if [ -n "${SUITE_WALL_SCALE+set}" ]; then
    if ! _cl_scale="$(whole_above_zero "$SUITE_WALL_SCALE")"; then
      _cl_scale_bad=1
    elif _cl_base="$(whole_above_zero "$_cl_limit")"; then
      if [ -n "$_cl_from" ]; then _cl_from=", SUITE_WALL_TIMEOUT's ${_cl_base}s"; else _cl_from=", the default ${_cl_base}s"; fi
      _cl_from="$_cl_from times the SUITE_WALL_SCALE of $_cl_scale this run sets"
      _cl_limit=$(( _cl_base * _cl_scale ))
    fi
  fi
  if [ -n "$_cl_scale_bad" ]; then
    echo "SUITE COST NOT JUDGED: SUITE_WALL_SCALE='$SUITE_WALL_SCALE' multiplies every suite's wall limit in this run, and it is not a whole number above zero, so no suite of this part was held to $SUITE_COST_PERCENT percent of a limit."
    failed=$((failed + 1))
    failed_names="$failed_names suite-cost-ceiling"
  elif ! _cl_limit="$(whole_above_zero "$_cl_limit")"; then
    if [ -n "$_cl_from" ]; then
      echo "SUITE COST NOT JUDGED: SUITE_WALL_TIMEOUT='$SUITE_WALL_TIMEOUT' arms every suite of this run, and it is not a whole number of seconds above zero, so no suite of this part was held to $SUITE_COST_PERCENT percent of a limit."
    else
      echo "SUITE COST NOT JUDGED: the wall limit could not be read from $_cl_lib (no SUITE_WALL_DEFAULT=<seconds> line), so no suite of this part was held to $SUITE_COST_PERCENT percent of it."
    fi
    failed=$((failed + 1))
    failed_names="$failed_names suite-cost-ceiling"
  else
    _cl_ceil=$(( _cl_limit * SUITE_COST_PERCENT / 100 ))
    # Said in words from the one number, so the sentence cannot drift from what is enforced.
    if [ "$SUITE_COST_PERCENT" -eq 50 ]; then _cl_of="half the"; else _cl_of="$SUITE_COST_PERCENT percent of the"; fi
    _cl_over=""; _cl_none=""; _cl_n=0; _cl_top=-1; _cl_topname=""; _cl_raw=""
    _ci=0
    for suite in ${suites[@]+"${suites[@]}"}; do
      _part_rel "$suite"
      _cl_sec="${wall_now[$_ci]:-}"
      if [ -z "$_cl_sec" ]; then
        _cl_none="$_cl_none $_rel"
      else
        _cl_n=$((_cl_n + 1))
        if [ "$_cl_sec" -gt "$_cl_top" ]; then _cl_top="$_cl_sec"; _cl_topname="$_rel"; fi
        [ "$_cl_sec" -le "$_cl_ceil" ] || _cl_raw="$_cl_raw$_rel	$_cl_sec
"
      fi
      _ci=$((_ci + 1))
    done
    _cl_bound="$_cl_ceil"; _cl_said=""
    if [ -n "$_cl_raw" ]; then
      _cl_u1="$(python3 "$SELF_DIR/lib/wall_yardstick.py" unit 2>/dev/null)"
      if [ -n "$_cl_u0$_cl_u1" ] && _cl_f="$(python3 "$SELF_DIR/lib/wall_yardstick.py" factor "${_cl_u0:-0}" "${_cl_u1:-0}" 2>/dev/null)"; then
        _cl_bound="$(awk -v c="$_cl_ceil" -v f="$_cl_f" 'BEGIN { b = c * f; printf "%d", (b == int(b)) ? b : int(b) + 1 }')"
        [ "$_cl_bound" = "$_cl_ceil" ] || _cl_said=" ($_cl_ceil s on a quiet Mac, times $_cl_f for this run's yardstick)"
      else
        echo "run-all-tests: the yardstick could not be read at this part's start or end, so its suites are judged against the ${_cl_ceil}s ceiling unscaled."
      fi
    fi
    if [ -n "$_cl_raw" ] && [ "$_cl_bound" -ge "$_cl_limit" ]; then
      echo "run-all-tests: cost NOT MEASURED this run for the suites over the ${_cl_ceil}s ceiling: this run was $_cl_f times slower than a quiet Mac by its yardstick, so the ceiling scaled to it reaches the ${_cl_limit}s wall limit, and a slow suite cannot be told from a slow run (claude-config#5677):"
      printf '%s' "$_cl_raw" | awk -F'\t' 'NF { printf "  %s took %ss\n", $1, $2 }'
    elif [ -n "$_cl_raw" ]; then
      _cl_over="$(printf '%s' "$_cl_raw" | awk -F'\t' -v b="$_cl_bound" -v said="$_cl_said" 'NF && $2 > b { printf "  %s took %ss, over the %ss ceiling%s\n", $1, $2, b, said }')"
      [ -z "$_cl_over" ] || _cl_over="$_cl_over
"
      _cl_within="$(printf '%s' "$_cl_raw" | awk -F'\t' -v b="$_cl_bound" 'NF && $2 <= b { printf " %s (%ss)", $1, $2 }')"
      [ -z "$_cl_within" ] || echo "run-all-tests: over the ${_cl_ceil}s ceiling but inside the ${_cl_bound}s it scales to on this run, which was $_cl_f times slower than a quiet Mac by its yardstick, so not failed:$_cl_within"
    fi
    if [ "$_cl_n" -gt 0 ]; then
      echo "run-all-tests: cost ceiling ${_cl_ceil}s ($_cl_of ${_cl_limit}s wall limit$_cl_from): $_cl_n of $ran suite(s) of this part measured, the slowest $_cl_topname at ${_cl_top}s."
    else
      echo "run-all-tests: cost ceiling ${_cl_ceil}s ($_cl_of ${_cl_limit}s wall limit$_cl_from): 0 of $ran suite(s) of this part measured, so none was judged."
    fi
    # Named, never passed as zero and never failed: a suite that left no result line, or no time, has
    # no cost this run can vouch for, and its own verdict above already says why (L90, L411).
    [ -z "$_cl_none" ] || echo "run-all-tests: cost NOT MEASURED this run, so not judged against the ${_cl_ceil}s ceiling:$_cl_none"
    if [ -n "$_cl_over" ]; then
      echo "SUITES TOO SLOW FOR THE WALL LIMIT: each took more than ${_cl_ceil}s, $_cl_of ${_cl_limit}s at which every suite is stopped, so a slower runner would stop it with no check failing first (claude-config#3575):"
      printf '%s' "$_cl_over"
      echo "  Split each into suites that share one harness, as claude-config#3581 and #3588 did, until every piece is well under ${_cl_ceil}s."
      failed=$((failed + 1))
      failed_names="$failed_names suite-cost-ceiling"
    fi
  fi
fi
if [ -n "$unmeasured_names" ]; then
  echo "NO DURATION was measured for:$unmeasured_names"
  echo "  They are missing from the timings above rather than counted as instant."
fi
if [ -n "$flaky_names" ]; then
  # Named and counted, where the verdict is read (claude-config#245, L293). A flake is a speed cost
  # priced at a full re-run, and the only way it stops being rediscovered every few weeks is for the
  # count to sit in front of whoever reads the run.
  echo "$flaky PASSED ON A SECOND RUN, so they are FLAKY rather than broken:$flaky_names"
  echo "  They are still counted as failures above. A suite that fails at random teaches everyone"
  echo "  to re-run rather than read, so a real regression there arrives looking like the noise."
fi
if [ -n "$guessed_names" ]; then
  # Named, not counted. A suite whose score had to be guessed is one whose verdict this run is less
  # sure of, and the two defects that guessing caused were both found by reading the column, so the
  # names are what a person needs (L11).
  echo "NO RESULT LINE from:$guessed_names"
  echo "  Their scores were guessed from their prose. A suite that ran should print"
  echo "  SUITE-RESULT passed=<n> failed=<n> as the last thing it says."
fi
if [ -n "$empty_dirs" ]; then
  echo "NO TEST SUITES FOUND in these directories, so whatever lives in them was NOT verified:"
  printf '%s' "$empty_dirs"
fi
if [ "$ran" -eq 0 ]; then
  echo "NOTHING WAS RUN. Treat this as a failure."
  exit 1
fi
# Suites that ran with parts they could not measure here (claude-config#1444): counted and named
# above the verdict, as the suites that could not run are, and kept out of the verdict line itself,
# whose two exact shapes claude-sync reads as coverage. Not a failure of the run: a Linux runner
# cannot drive a Mac's Chrome, and a red that means "this machine lacks a tool" teaches everyone to
# read past red. Never silent either, or half a suite reads as all of it (L98).
if [ "$partial" -gt 0 ]; then
  echo "$partial SUITE(S) RAN WITH PARTS UNMEASURED, so their passes do not cover them:$partial_names"
  echo "  Each one's unmeasured lines above say what was not measured here and why. Run them where that is available to cover those parts."
  echo
fi
if [ "$notrun" -gt 0 ]; then
  # Named and counted, above the verdict, because the verdict below deliberately no longer says
  # "ALL n SUITES PASSED" when some of them never ran (claude-config#155, L98).
  # The block keeps its one shape and lists every suite that did not run, because claude-sync reads
  # the names from it. The REASON below it is said per cause, since the two need different remedies
  # and the repository one is wrong for a suite that only met a held lock (claude-config#1083, L11).
  echo "$notrun SUITE(S) COULD NOT RUN HERE:$notrun_names"
  if [ "$(( notrun - lock_count - blind_count ))" -gt 0 ]; then
    echo "  They audit the repository, and this is a copy with no repository above it."
    echo "  Run them from the checkout to have them verified."
  fi
  if [ "$lock_count" -gt 0 ]; then
    echo "  Refused the suite lock, because another run of the same suite held it:$lock_names"
    echo "  Nothing about their code was judged. Run them again once that run has finished."
  fi
  if [ "$blind_count" -gt 0 ]; then
    echo "  Ran but could not read what they judge, so they measured nothing:$blind_names"
    echo "  Nothing about their code was judged. The NOT RUN line above gives each one's reason."
  fi
  echo
fi
# Suites stopped at their deadline on an overloaded machine (#1330): counted on their own line, and
# never inside the pass or the could not run counts, which claude-sync reads as coverage.
if [ "$overload_count" -gt 0 ]; then
  echo "$overload_count SUITE(S) UNMEASURED, stopped at their deadline on a machine busier than its cores:$overload_names"
  echo "  Nothing about their code was judged, so this run is not a pass. Run each again on its own on a quieter machine."
  echo
fi
if [ "$failed" -eq 0 ] && [ "$overload_count" -eq 0 ] && [ -z "$empty_dirs" ]; then
  if [ "$notrun" -gt 0 ]; then
    echo "ALL $(( ran - notrun )) SUITES THAT COULD RUN PASSED, and $notrun could not run here"
  else
    echo "ALL $ran SUITES PASSED"
  fi
  exit 0
fi
# The run is red. Under GitHub Actions the job carries a note naming why, which the merge helper
# reads to tell a red the pull request caused from one it did not (lib/suites-failed-note.sh,
# claude-config#4777). A copy without the library says so, and the helper then reads the job as
# unexplained.
if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  if [ -f "$SELF_DIR/lib/suites-failed-note.sh" ] && . "$SELF_DIR/lib/suites-failed-note.sh"; then
    suites_failed_note "$failed_names" "$flaky_names" "$overload_names" "$empty_dirs"
  else
    echo "run-all-tests: $SELF_DIR/lib/suites-failed-note.sh is missing, so this job carries no note naming its failed suites."
  fi
fi
if [ "$failed" -gt 0 ]; then
  echo "$failed of $ran SUITES FAILED:$failed_names"
  [ "$overload_count" -eq 0 ] || echo "and $overload_count SUITE(S) WERE UNMEASURED:$overload_names"
elif [ "$overload_count" -gt 0 ]; then
  echo "NO SUITE FAILED, but $overload_count of $ran SUITES WERE UNMEASURED:$overload_names"
fi
exit 1
