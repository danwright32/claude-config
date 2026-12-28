#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# scanners-before-push.sh
# Claude Code PreToolUse(Bash) hook.
#
# Goal: before a `git push`, run this repository's WHOLE TREE scanners, and block the push if one
# of them fails (claude-config#518).
#
# The pre push test gate asks a model one question, whether each change in the push carries a
# test, and runs no suite at all. Everything else waits for CI. That is fine for a guard that
# reads the code under change, and useless for the family of guards here that read every tracked
# file in the repository, because those fail over what a change ADDS ANYWHERE: a comment quoting a
# measured number with no date, a pipeline ending in a consumer that leaves early, a hook with no
# coverage. On 2026-09-20 two such defects went to main in one evening and the build went red
# twice, both caught in seconds by a scanner nobody had run.
#
# WHICH suites it runs is derived, never listed. A scanner is a suite that enumerates the
# repository's own tracked files, and it identifies itself by doing so: it asks git what is
# tracked. A hand written list of scanners would exempt the next one somebody writes, which is the
# failure this repo keeps removing (L96, L41).
#
# The rule is deliberately different at the two levels, and the reason is the cost of being wrong.
# A whole suite that names git ls-files on any line of its code is run, a string or a heredoc
# included, because a false positive there costs a few seconds; a comment naming it does not count
# (claude-config#3409, at the mark below). Inside a suite that supports SECTION_ONLY, only the
# sections that enumerate by GLOBBED PATHSPEC are run, because a bare listing inside such a suite is
# nearly always a fixture repository it built itself, and each false positive there costs a section
# run plus the prelude.
# `--list` prints the selection without running any of it, so what this gate covers can be read
# without paying for it (L102).
#
# THAT PREMISE IS A NUMBER, and it held for every whole suite but one (claude-config#1997). The
# durations this gate itself recorded for each run, read on 2026-10-31 at a load average of about
# 80 on 12 cores: every whole suite it selected finished in 1 to 55 seconds, except
# test-run-all-tests.sh at 510 (457 and 673 in two more runs that evening), against the budget of
# 150 below, so every push here was refused once and waited for it. That suite starts the runner on
# dozens of fixture trees; its only checks that read this repository were moved to
# test-run-all-tests-real-tree.sh, 1.6 seconds at a load average of 239, so they still run here and
# the fixture runs do not. Re-measure it rather than trusting these figures: each run's duration in
# seconds is written to "$_sc_state_dir/runs/<checkout key>/<slot>-last", where the slot is the
# first 20 hex digits of the sha256 of the suite's path and its section, each followed by a newline
# (see _sc_slot), and a refusal for time names every scanner still running with its last duration.
# A whole suite that takes a large share of the budget is the premise expiring: give its checks
# over this repository a suite of their own, as #1997 did.
#
# A SCANNER MUST NOT WAIT ON ANOTHER RUN'S LOCK EITHER (claude-config#2033). After #1997 this gate
# still refused seven pushes for time on 2026-11-01, at load averages of 21 to 95, and every refusal
# named one run still going: a section of tests/test-claude-sync.sh, running for 1 or 2 seconds.
# That suite takes a machine wide lock, a full run holds it for minutes, and builders run one just
# before they push, so the section refused on the lock and was started again every few seconds
# (the wait further down) until the budget ran out. The other 23 scanners finished every time; the
# budget was never what they lacked. Measured the same day with nothing else holding the lock: the
# whole gate took 38 to 43 seconds at load averages of 15 to 35, and 41 seconds for its slowest
# scanner with another builder's full run going at 44 to 51. That section was moved to
# tests/test-undated-measurements.sh, which takes no lock, and test-scanners-before-push.sh fails if
# any scanner selected here belongs to a suite that takes it. The wait below stays for any that does.
# After the move, with that lock held throughout, the gate passed in 60 seconds at a load average
# of 160 on 2026-11-01, its slowest scanner 51, so the budget below was left where it was.
#
# A SUITE THAT LISTS THE TREE BY ANOTHER ROUTE IS NOT SEEN (claude-config#3859). A suite is selected
# by what its code lines name (SCANS, below), and one reading the tree through a helper of its own,
# such as lib/synced-trees.sh, is not, so a suite that carries neither that mark nor the walker's
# (claude-config#3183, below) is run by CI only. Every suite this gate selects runs on every push
# inside the gate's budget, so measure a suite against that budget before giving it the mark;
# README.md holds the measurement for test-settings-file.sh, in the paragraph that names it.
#
# It is repo-agnostic by construction: a repository with no payload/hooks/run-all-tests.sh is not
# this one, and the hook does nothing at all there rather than running suites it knows nothing
# about the cost of.
#
# Fails OPEN in every direction it cannot see: not a repository, no scanners found, a suite that
# could not be executed. It blocks on a scanner that ran and failed, and, in its own words, on a
# scanner that could not run because another suite run held its lock past the wait (#642), and on
# a scanner that ran and said, in a SUITE-UNMEASURED line, that it could not read what it judges,
# or, in a SUITE-DEADLINE-UNMEASURED line, that it was stopped at its deadline on a machine busier
# than its cores (#1333), which it calls a fault in its own run rather than a finding (#1146), and on
# scanners that did not finish inside the gate's own time budget, which it names rather than being
# killed by Claude Code and letting the push through unscanned (#1881), and leaves running in the
# background so the next push of the same tree counts their verdict (#1881 follow up). Finding NO
# scanners is reported rather than passed silently, because reading nothing and reading everything
# green look identical otherwise (L98).
#
# MEASURED on this Mac 2026-09-21: the selection was five standalone suites plus one section of the
# sync suite. Run one after another the gate took 27 seconds; run at once, which is how it runs,
# 13. Running that sync suite whole instead would be 268 seconds, which is why a suite with
# sections is run section wise.
#
# Re-measured the same day, after claude-config#522 added the uncommitted files and a sixth
# scanner: 15.3 seconds on a push touching no test section and 18.3 on one that does. Every other
# gate a push waits on costs 0.3 seconds, so this gate is three quarters of the whole wait, which
# is 20 to 26 seconds (claude-config#523, and the table in README.md).
#
# Before any suite it also judges the MESSAGES of the commits the push adds for a work organisation
# name (claude-config#1995) or a work repository name (claude-config#2111), and that one fails
# CLOSED: messages it could not judge, a commit the command has not written yet, the work repository
# list unreadable, or its library missing each refuse the push. See where it is asked.
#
# Then, still before any suite, it judges each test suite the push adds or changes for its own wall
# clock (claude-config#2330), with the answer test-suite-deadline.sh gives in the full suite, and that
# fails CLOSED the same way: a suite it could not read, or either library missing, refuses the push.
#
# Override: SKIP_SCANNERS_CHECK=1 git push ...   Explain why to the user first, never silently.

# The clock starts here, before anything else, because Claude Code's timeout for this hook starts
# when it spawns the hook, and every second of setup below is spent out of that same allowance
# (claude-config#1881, the budget is explained where it is enforced).
_sc_t0="$(date +%s)"

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_parse_payload >/dev/null; } || {
  # A library this gate cannot load is not a push with nothing to check (claude-config#1900, L10):
  # with it missing nothing here can tell a push from any other command, so a command naming one
  # is refused, naming the file, and any other passes as it would have.
  payload="$(cat)"
  case "$payload" in *SKIP_SCANNERS_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: scanners-before-push.sh could not load $HOOK_DIR/lib/push-scope.sh, which reads whether this command pushes and what it carries, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Reinstall the hooks with claude-sync pull. For this one command: SKIP_SCANNERS_CHECK=1 <the same command>" >&2
  exit 2
}
# The one test of a whole number above zero, 00 included as zero (claude-config#1948), which reads
# the budget, the lock poll and the age of a run left going. Missing, the same as above: a push is
# refused, naming the file, and any other command passes.
# shellcheck source=lib/whole-number.sh
{ . "$HOOK_DIR/lib/whole-number.sh" 2>/dev/null && declare -F whole_above_zero >/dev/null; } || {
  payload="$(ps_read_payload)"
  case "$payload" in *SKIP_SCANNERS_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: scanners-before-push.sh could not load $HOOK_DIR/lib/whole-number.sh, which reads its budget and other settings, so this push was not scanned. Reinstall the hooks with claude-sync pull. For this one command: SKIP_SCANNERS_CHECK=1 <the same command>" >&2
  exit 2
}
# The reader of the messages of the commits a push adds (claude-config#1995), asked further down.
# Missing, the same as above: a push is refused, naming the file, and any other command passes.
# shellcheck source=lib/work-names-messages.sh
{ . "$HOOK_DIR/lib/work-names-messages.sh" 2>/dev/null && declare -F wnm_push_messages >/dev/null; } || {
  payload="$(ps_read_payload)"
  case "$payload" in *SKIP_SCANNERS_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: scanners-before-push.sh could not load $HOOK_DIR/lib/work-names-messages.sh, which reads the messages of the commits this push adds for a work organisation or repository name, so they were not checked. A library this gate cannot load is not a push with clean messages. Reinstall the hooks with claude-sync pull." >&2
  exit 2
}
# Which files a push adds or changes, and the tree it delivers (claude-config#2330), from the one
# reader the push gates share; and the one answer to whether a suite arms its own wall clock, the
# same one test-suite-deadline.sh asks. Missing, the same as above: a push is refused, naming the
# file, and any other command passes.
# shellcheck source=lib/push-changes.sh
{ . "$HOOK_DIR/lib/push-changes.sh" 2>/dev/null && declare -F pc_resolve >/dev/null && declare -F pc_push_tree >/dev/null; } || {
  payload="$(ps_read_payload)"
  case "$payload" in *SKIP_SCANNERS_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: scanners-before-push.sh could not load $HOOK_DIR/lib/push-changes.sh, which reads which files this push adds or changes, so the test suites among them were not checked for their own deadline. Reinstall the hooks with claude-sync pull. For this one command: SKIP_SCANNERS_CHECK=1 <the same command>" >&2
  exit 2
}
# shellcheck source=lib/suite-arms-check.sh
{ . "$HOOK_DIR/lib/suite-arms-check.sh" 2>/dev/null && declare -F suite_arms_deadline >/dev/null \
    && declare -F suite_git_before_arm >/dev/null; } || {
  payload="$(ps_read_payload)"
  case "$payload" in *SKIP_SCANNERS_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: scanners-before-push.sh could not load $HOOK_DIR/lib/suite-arms-check.sh, which judges whether each test suite this push adds or changes arms its own deadline, so they were not checked. A suite nobody judged is not one that arms. Reinstall the hooks with claude-sync pull. For this one command: SKIP_SCANNERS_CHECK=1 <the same command>" >&2
  exit 2
}

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 640
parsed="$(ps_parse_payload "$payload" segmented)" \
  || ps_unparsed_refuse "$payload" scanners-before-push.sh SKIP_SCANNERS_CHECK "a push" '*push*'
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

ps_is_git_push "$cmd" || exit 0
ps_has_override "$cmd" SKIP_SCANNERS_CHECK && exit 0

# THE GATE'S OWN BUDGET for the wait on its scanners (claude-config#1881); why there is one is
# written where the wait is, further down.
#
# TEN MINUTES (claude-config#4359). A push refused only because its scanners were still running
# is sent again through every gate, with nothing found either time, so the push waits for them
# and goes through once they finish clean. The wait is a signal and never a poll, so a push whose
# scanners finish in two seconds waits two. The suite holds this budget and the registration's
# timeout apart.
#
# WHAT A LONG WAIT COSTS. A scanner that fails beside one still running is said only when the
# slow one finishes or the budget ends, so up to ten minutes after it failed.
_sc_budget_default=600
_sc_budget="${SCANNERS_BUDGET_SECONDS:-$_sc_budget_default}"
if _wn_got="$(whole_above_zero "$_sc_budget")"; then _sc_budget="$_wn_got"; else
  # Unreadable is the default, never zero (which would refuse every push) and never no budget
  # (which is the defect), and it is said rather than swallowed (L50, L90).
  echo "scanners-before-push: SCANNERS_BUDGET_SECONDS is '$_sc_budget', not a whole number of seconds, so the default of $_sc_budget_default is used." >&2
  _sc_budget="$_sc_budget_default"
fi

# THE HARD STOP OVER THE WHOLE RUN (claude-config#3357). On 2026-11-20, at load averages of 110 to
# 160 on 12 cores, four pushes were refused with only Claude Code's "[command hook 23]: timed out;
# blocking because onFailure is "block"" (hook 23 is this gate, counted the way Claude Code 2.1.330
# counts: the distinct command lines of the event, in order), and none of this gate's own words. The
# budget above bounds only the WAIT on the scanners. Every step before it ran with no bound at all:
# the commit message check (which reads the work repository list live through gh), three listings
# of the repository, a grep over each of some 340 suites, the key, and the decision about each
# scanner's run, which waits up to 5 seconds on a lock that every worktree of this repository
# shares; and so did everything after it: the read back, and the record and each finished run's
# folder, each under the same 5 second lock. Which of them ran long that night is not known,
# because the gate recorded no timings and Claude Code discards a killed hook's output.
#
# So the run is split in two. This process, the one Claude Code started, only supervises: it runs
# the rest of this script as a second process, in a process group of its own with its output going
# to files, and waits for it against a timer. When the run finishes, its output and exit code are
# passed on unchanged. When the timer fires first, the run's whole group is stopped (a scanner left
# running in the background is in a session of its own and goes on, as at the budget), and this
# process refuses in its own words, saying what the run was doing, and exits 2. The stop itself is
# builtins only, so a machine too busy to start a process still gets the refusal out.
#
# WHERE IT STOPS. Claude Code's limit is 640 seconds (the registration), and its clock starts
# before it has even started this hook's shell (2.1.330: the timeout signal is made before the hook
# input is prepared and the shell spawned), while this gate's clock starts at its first line. So
# the stop is at the budget plus 20 seconds for the run to write its own refusal, and never past
# 620: the 20 seconds left of Claude Code's 640 are for whatever happened before the clock started,
# which the stop measures and says (its clock started N seconds after its process did), and for the
# stop itself: on 2026-11-20, at a load average of about 70, the suite's case for this returned in 4
# seconds against a stop at 4, and in 7 with its start held 3, so the stop costs under a second. The
# suite fails if the cap ever reaches the declared timeout.
#
# A push it could not finish scanning stays refused: the stop exits 2, and passes nothing on.
_sc_stop_cap=620
_sc_stop_grace=20
# A test may shorten the grace, never lengthen it, and only under the hooks' test marker
# (claude-config#2231): ending sooner can only refuse a push that would have been scanned.
if [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${SCANNERS_STOP_GRACE_SECONDS:-}" ] \
   && _wn_got="$(whole_above_zero "$SCANNERS_STOP_GRACE_SECONDS")" && [ "$_wn_got" -lt "$_sc_stop_grace" ]; then
  _sc_stop_grace="$_wn_got"
fi
_sc_stop_at=$(( _sc_budget + _sc_stop_grace ))
[ "$_sc_stop_at" -gt "$_sc_stop_cap" ] && _sc_stop_at=$_sc_stop_cap

# What the run is doing, written as it goes, for the stop to say. A builtin write, never a process.
_sc_phase(){
  [ -n "${_sc_phase_file:-}" ] && printf '%s\n' "$1" > "$_sc_phase_file" 2>/dev/null
  return 0
}

# "[[dd-]hh:]mm:ss", as ps prints a process's age, in seconds; nothing when it cannot be read.
_sc_etime_seconds(){
  local e="${1// /}" d=0 a b c
  case "$e" in *-*) d="${e%%-*}"; e="${e#*-}" ;; esac
  IFS=: read -r a b c <<< "$e"
  case "$d$a$b$c" in ''|*[!0-9]*) return 0 ;; esac
  if [ -n "$c" ]; then printf '%s' $(( 10#$d * 86400 + 10#$a * 3600 + 10#$b * 60 + 10#$c ))
  else printf '%s' $(( 10#$d * 86400 + 10#$a * 60 + 10#$b )); fi
}

# What the run had said about the runs without a key it stopped or could not record (claude-config
# #4809), from the file it keeps in the supervisor's folder, with builtins.
_sc_stop_keyless_said(){   # $1 = the supervisor's folder
  local l
  [ -s "$1/keyless-said" ] || return 0
  while IFS= read -r l; do echo "$l"; done < "$1/keyless-said"
  echo ""
}

# The refusal at the stop, from builtins only.
_sc_stop_refuse(){   # $1 = the supervisor's folder
  local phase="" before="" etime="" age lag
  read -r phase < "$1/phase" 2>/dev/null
  {
    echo "PUSH BLOCKED: out of time, and not a finding. The whole tree scanners gate stopped itself after ${_sc_stop_at}"
    echo "seconds, before Claude Code's own limit for it, so this push was not scanned and has not gone out."
    echo ""
    echo "When it stopped it was ${phase:-starting its run}."
    if [ -f "$1/age" ] && { read -r before; read -r etime; } < "$1/age" 2>/dev/null \
       && age="$(_sc_etime_seconds "$etime")" && [ -n "$age" ] && [ -n "$before" ]; then
      lag=$(( age - (before - _sc_t0) )); [ "$lag" -lt 0 ] && lag=0
      echo "Its clock started ${lag} seconds after its process did (time spent before this gate could count it,"
      echo "which Claude Code's limit counts too)."
    else
      echo "How long its process took to start, before its clock, could not be read."
    fi
    echo ""
    echo "Nothing here is a finding about your change: the gate did not finish in time, whether because this"
    echo "Mac was busy or because the step named above hung."
    if [ -n "$_sc_keyless_stopped" ]; then
      echo "Send the same push again. The scanners it had started were stopped too, because without a key"
      echo "for what they read no later push could count their result, so the next push starts them again."
    else
      echo "Send the same push again. A scanner it had started goes on in the background, and the next"
      echo "push of the same tree counts its result rather than starting it again."
    fi
    echo ""
    _sc_stop_keyless_said "$1"
    echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    echo "Explain to the user first why skipping is legitimate. Never override silently."
  } >&2
}

# The refusal when the stop came just as the run ended and bash has no exit code of the run's to
# give (claude-config#3333; the measurement is at the stop, in _sc_supervise). It claims only that:
# the run may have passed or refused, so what the run had printed is shown under the gate's own
# words, and a refusal there stands. Builtins only, but for the cat of what the run printed.
_sc_stop_refuse_no_code(){   # $1 = what bash gave for the run  $2 = the supervisor's folder
  {
    echo "PUSH BLOCKED: the whole tree scanners gate reached its stop at ${_sc_stop_at} seconds just as its run ended,"
    echo "and the run's exit code did not reach it (bash gave $1 for the run). It cannot say this push passed,"
    echo "so the push has not gone out."
    echo ""
    if [ -s "$2/err" ]; then
      echo "What the run had printed is at the end of this message. If that is a refusal of its own, it stands."
      echo "If it is not, nothing here is a finding about your change: send the same push again."
    else
      echo "The run had printed nothing on its standard error, where a refusal goes, so nothing here is a"
      echo "finding about your change: send the same push again."
    fi
    if [ -n "$_sc_keyless_stopped" ]; then
      echo "The scanners the run had started were stopped too, because without a key for what they read no"
      echo "later push could count their result, so the next push starts them again."
    fi
    echo ""
    _sc_stop_keyless_said "$2"
    echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    echo "Explain to the user first why skipping is legitimate. Never override silently."
    if [ -s "$2/err" ]; then
      echo ""
      echo "What the run had printed:"
      cat "$2/err" 2>/dev/null
    fi
  } >&2
}

# Runs WITHOUT a key are the run's to stop at the budget (#1910: no later push could count them),
# and each leads a session of its own, so stopping the run's group does not reach them. They are the
# only runs kept inside the run's work folder, so they are found there by the pid each recorded
# (a run this push started, so younger than the stop's cap) and their groups stopped. A run that has
# written its exit code has finished, and its pid may already be another process's, so it is left.
# A run left going on purpose, with a key, is kept in the state folder and is never found here.
_sc_stop_keyless_runs(){
  local f p
  for f in "$_sc_sup_dir"/scanners-before-push.*/runs/*/pid; do
    [ -f "$f" ] || continue
    [ -f "${f%/pid}/rc" ] && continue
    # The launcher writes the pid with no newline after it, so read reports end of file while still
    # filling p: its status is not the test, the value is.
    p=""; read -r p < "$f" 2>/dev/null
    case "$p" in ''|*[!0-9]*) continue ;; esac
    kill -KILL -- "-$p" 2>/dev/null
    _sc_keyless_stopped=1
  done
  return 0
}
_sc_keyless_stopped=""

# Ends the run: its whole process group, or, when it has not made that group yet (it is started by a
# perl that makes the group and then becomes the run, and a stop can come first), its own pid. The
# pid is that of this process's own child, read from the shell when it started it, and a pid freed
# in the moment of the stop cannot have gone round to another process, so the kill reaches the run
# or nothing (claude-config#3333). A builtin, like the rest of the stop.
_sc_kill_run(){   # $1 = the run's pid
  case "$1" in ''|*[!0-9]*) return 0 ;; esac
  kill -KILL -- "-$1" 2>/dev/null || kill -KILL "$1" 2>/dev/null
  return 0
}

# What this supervising process is doing, written as it goes beside the run's own phase. Nothing
# in the gate reads it: it is there for whoever finds the folder of a gate that was killed from
# outside, which leaves the folder behind, and it is what the gate's suite prints when a call ends
# at its deadline (claude-config#3333, L177). A builtin write, never a process.
_sc_sup_says(){
  [ -n "${_sc_sup_dir:-}" ] && printf '%s\n' "$1" > "$_sc_sup_dir/supervisor" 2>/dev/null
  return 0
}

_sc_supervise(){
  local body timer rc self no_code=""
  _sc_sup_dir="$(mktemp -d "${TMPDIR:-/tmp}/scanners-gate.XXXXXXXX" 2>/dev/null)" || _sc_sup_dir=""
  if [ -z "$_sc_sup_dir" ] || ! command -v perl >/dev/null 2>&1; then
    # Said, never swallowed (L11): the run below is then bounded by its wait budget only, as
    # before #3357, and the registration's onFailure "block" is what stands behind it. A folder
    # made before perl was found missing is removed here, since no trap has been set for it.
    [ -n "$_sc_sup_dir" ] && rm -rf "$_sc_sup_dir"
    _sc_sup_dir=""
    echo "scanners-before-push: its hard stop could not be set up (no temporary folder, or no perl), so this run is bounded only by its ${_sc_budget} second wait (claude-config#3357)." >&2
    return 0
  fi
  trap 'rm -rf "$_sc_sup_dir"' EXIT
  printf '%s' "$payload" > "$_sc_sup_dir/payload"
  printf '%s\n' "starting its run" > "$_sc_sup_dir/phase"
  # How old this process was when its clock started, read in the background so the stop never waits
  # on ps: the time before the clock is time Claude Code's limit counts (claude-config#3357).
  # Started from a subshell that ends at once, so the reader is no child of this process. Its only
  # children are then its run and its timer, and no wait below can be held by anything else: a ps
  # that never returned used to be a third child that outlived the stop (claude-config#3333, THE
  # STOP CANNOT BE MISSED, below).
  ( ( _b="$(date +%s)"; _e="$(ps -o etime= -p "$$" 2>/dev/null)"
      printf '%s\n%s\n' "$_b" "$_e" > "$_sc_sup_dir/age.tmp" && mv -f "$_sc_sup_dir/age.tmp" "$_sc_sup_dir/age" ) \
      </dev/null >/dev/null 2>&1 & )
  self="$HOOK_DIR/${BASH_SOURCE[0]##*/}"
  _sc_stopped=""
  trap '_sc_stopped=1' USR1
  # A polite stop of this process stops the run with it, and the timer, so nothing it started
  # outlives the hook (a timer left going would later signal a pid that may be another process).
  trap '_sc_kill_run "$body"; kill -9 "$timer" 2>/dev/null; _sc_stop_keyless_runs; exit 2' TERM HUP INT
  # The marker against a nested push is cleared for the run alone: this supervisor set it, and the
  # run must pass that check as the first and only gate, then set it again for what it starts.
  SCANNERS_GATE_RUNNING= _SC_SUPERVISED=1 _SC_T0="$_sc_t0" _SC_PHASE_FILE="$_sc_sup_dir/phase" _SC_WORK_PARENT="$_sc_sup_dir" \
    perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' bash "$self" \
    < "$_sc_sup_dir/payload" > "$_sc_sup_dir/out" 2> "$_sc_sup_dir/err" &
  body=$!
  # The timer is given the moment to stop at, not a length, so however late perl starts on a busy
  # machine it does not stop late.
  #
  # THE STOP CANNOT BE MISSED (claude-config#3333). The timer used to send one signal and exit, and
  # the stop then rested on that one signal finding this process inside the wait below. Three ways
  # it did not hold, the first two measured on 2026-11-21 under bash 3.2 with the supervisor's
  # shape cut down:
  #   A signal bash handles BEFORE the wait begins does not end the wait. With the signal one
  #   second ahead of it, the wait ran for the whole life of what it waited on. So a gate that
  #   reached its wait after its stop time had no stop at all.
  #   A stop that comes before the run has made its own process group finds no group to kill. The
  #   kill failed, the wait ran the run's whole life, and its exit code was passed on.
  #   And a reading, not reproduced: bash's waitchld leaves for a trapped signal after waitpid has
  #   returned and before it records the child it was handed (bash 5.2.37 jobs.c, CHECK_WAIT_INTR),
  #   and the timer signalled and exited in the same breath. A gate woken late could be handed
  #   both at once, never learn its timer had gone, and then wait on that timer for as long as it
  #   had any other child. That Linux hands a waiter a finished child ahead of a pending signal,
  #   and macOS does not, is recalled and was not read or measured; what was measured is that 300
  #   such exits on this Mac lost none. The reading fits the one failure there is: on 2026-11-21,
  #   on GitHub's Linux runner, the suite's case with a ps that never returns sat silent until its
  #   50 second deadline, and that case alone gave this process a third child that outlived the
  #   stop. The suite prints what each machine's bash does, as a note, on every run.
  # So: the timer goes on signalling, once a second, for as long as this process is still its
  # parent (a pid that has become another process is never signalled), and it does not exit until
  # it is killed, so its exit never arrives with its signal. Once stopped, this process ignores the
  # signal, so nothing cuts short what it does next, kills the timer first (a timer still going
  # would otherwise be a child this process could wait on for ever), kills the run's group or, when
  # there is none yet, the run's own pid (_sc_kill_run), and waits on the run and then on the
  # timer, each already killed. The signal is never put back to its default, under which one
  # already on its way would end this process before it had refused.
  #
  # A GATE KILLED OUTRIGHT stops nothing itself, and its run would go on to the end of its budget
  # holding this Mac's turn at the scan, which is taken in the run's name, with nothing left to
  # hear its answer (claude-config#4359). So the timer looks for this process four times a second
  # while it waits, and once this process is no longer its parent it kills the run as
  # _sc_kill_run does and ends itself. It signals the run's group only while the run's pid still
  # leads one, and the pid alone only while that is still in this process's own group, where the
  # run is until it has made its own, so a number that has gone to another process is neither. A
  # scanner left running is in a session of its own and goes on, as at the stop.
  perl -e 'my ($end, $pid, $run) = @ARGV;
    sub gate_gone { return 0 if getppid() == $pid;
      my $g = getpgrp($run);
      if ($g == $run) { kill("-KILL", $run) } elsif ($g == getpgrp(0)) { kill("KILL", $run) }
      exit 0 }
    while (time < $end) { gate_gone(); select(undef, undef, undef, 0.25) }
    while (1) { gate_gone(); last unless kill("USR1", $pid); sleep 1 }' \
    "$(( _sc_t0 + _sc_stop_at ))" "$$" "$body" </dev/null >/dev/null 2>&1 &
  timer=$!
  _sc_sup_says "waiting for its run to finish"
  # Standard error closed on each wait, because bash reports a job it reaps after a kill ("Killed:
  # 9", with this line's source) on its own standard error, which is this hook's refusal (#1881).
  wait "$body" 2>/dev/null; rc=$?
  if [ -n "$_sc_stopped" ]; then
    trap '' USR1
    _sc_sup_says "stopping its run at the hard stop"
    # KILL, never a plain kill, for the reason the scanners' own watchdog gives (claude-config#1889).
    kill -9 "$timer" 2>/dev/null
    _sc_kill_run "$body"
    wait "$body" 2>/dev/null; rc=$?
    # WHAT THAT SECOND WAIT GIVES IS NOT ALWAYS A VERDICT (claude-config#3333). A run can end by
    # itself just as the stop comes. Measured on 2026-11-21 on a Mac, bash 3.2, in 5 staged calls of
    # 5 (the gate held with SIGSTOP in the first wait, its run then ended with 2, the signal sent,
    # the gate let go on): bash left the first wait for the signal after it had been handed the
    # run's end and before it recorded it, the kill found nothing, this wait found no child and
    # gave -1, and the gate exited 255 over a run that had refused. The -1 is what that bash puts
    # in $? itself, not a 255: the refusal of the same staged call, once this was fixed, read
    # "bash gave -1 for the run", and it is the exit with it that comes out as 255. So the test
    # below needs both of its arms, the one below 0 for that bash and the one above 126 for a bash
    # that hands over 255 or 127 instead. An answer here is read as the run's own only from 0 to
    # 126. 137 is the kill above, refused below as the stop. Anything else (below 0, 127 for a
    # child bash no longer knows, an end by another signal) is no verdict, and a gate with no
    # verdict refuses: it says what bash gave and shows what the run had printed.
    if [ "$rc" -ne 137 ] && { [ "$rc" -lt 0 ] || [ "$rc" -gt 126 ]; }; then no_code="$rc"; fi
    # And on the timer it killed, standard error closed like the wait above, so that bash's report
    # of the timer's end is never in the refusal. Left unwaited, a timer slow to die was reported
    # at the next command this process waited for: seen on 2026-11-21 at a load average above 100,
    # once in 6 runs of the suite. The timer has been killed and the signal is ignored, so nothing
    # can hold or cut short this wait, and the run it could have been held by has gone.
    wait "$timer" 2>/dev/null
  else
    _sc_sup_says "passing on what its run said"
    kill -9 "$timer" 2>/dev/null; wait "$timer" 2>/dev/null
    trap '' USR1
  fi
  trap - TERM HUP INT
  # Stopped by the timer, and not merely finished at the same moment: refused in this gate's words.
  if [ -n "$_sc_stopped" ] && [ "$rc" -eq 137 ]; then
    _sc_stop_keyless_runs
    _sc_stop_refuse "$_sc_sup_dir"
    exit 2
  fi
  # Stopped as its run ended, with no exit code of the run's to go by: refused, never passed on.
  # The gate cannot know the run stopped its own runs without a key, so it stops any still going,
  # as the stop above does; one that has written its exit code has finished and is left.
  if [ -n "$no_code" ]; then
    _sc_stop_keyless_runs
    _sc_stop_refuse_no_code "$no_code" "$_sc_sup_dir"
    exit 2
  fi
  cat "$_sc_sup_dir/out" 2>/dev/null
  cat "$_sc_sup_dir/err" >&2 2>/dev/null
  exit "$rc"
}

# A push it lets through unscanned says so in a systemMessage, since Claude Code discards a
# PreToolUse hook's stderr on exit 0 (#1906).
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# A gate that runs suites cannot run the suite that drives the gate, or it re-enters itself for
# ever: a script that finds its subjects by a marker matches itself, because it has to name the
# marker (L245). Measured 2026-09-21: this fanned out to dozens of processes and took the machine
# to a load average of 135 before it was killed.
#
# Bounded by an exported marker rather than by excluding a filename, because the next suite to
# name the marker will not be that file. Anything started underneath this gate finds it set and
# refuses, whatever it is.
if [ -n "${SCANNERS_GATE_RUNNING:-}" ]; then
  hook_allow_notice "scanners-before-push: already running inside this gate, so this nested push is not gated again."
fi
export SCANNERS_GATE_RUNNING=1

repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0
# The folder the command runs in, kept for the one reader below that resolves what a git add names.
run_dir="$PWD"
# Everything else below is read from the top of the repository, the marker first: looked for in a
# subfolder the push was typed in, it is not there, and the whole gate stood down with nothing said
# (claude-config#4050).
repo_dir="$(git rev-parse --show-toplevel 2>/dev/null)" || repo_dir=""
[ -n "$repo_dir" ] || hook_allow_notice "scanners-before-push: skipped. git could not name the top of the repository holding $run_dir, so whether this is the repository whose scanners run before a push could not be told, and nothing was scanned."
cd "$repo_dir" 2>/dev/null || hook_allow_notice "scanners-before-push: skipped. $repo_dir, the top of the repository holding $run_dir, could not be entered, so whether this is the repository whose scanners run before a push could not be told, and nothing was scanned."

# Not this repository, so there is nothing here this hook knows how to run.
[ -f payload/hooks/run-all-tests.sh ] || exit 0

# The split into supervisor and run (claude-config#3357, the hard stop above), made only here, once
# this is known to be a push of this repository, so a push anywhere else pays nothing for it. The run
# starts again from the top, reads the same payload, and comes back to this point as the run.
_sc_phase_file=""
if [ -z "${_SC_SUPERVISED:-}" ]; then
  _sc_supervise
else
  # The run under the supervisor: its clock is the supervisor's, so the time spent starting this
  # second process is counted against the budget too. Only a time no later than this one's own is
  # taken. None of these is passed on to anything this run starts.
  case "${_SC_T0:-}" in ''|*[!0-9]*) ;; *) [ "$_SC_T0" -le "$_sc_t0" ] && _sc_t0="$_SC_T0" ;; esac
  _sc_phase_file="${_SC_PHASE_FILE:-}"
  _sc_work_parent="${_SC_WORK_PARENT:-}"
  unset _SC_SUPERVISED _SC_T0 _SC_PHASE_FILE _SC_WORK_PARENT
fi

# The gate's own state folder: the record of passes, the runs left going, and the turn below.
_sc_state_dir="${SCANNERS_STATE_DIR:-$HOME/.claude/state/scanners-passed}"
# A poll delay that can be injected (L524), for the wait on the turn below and on the suite lock
# further down. It names a command this gate runs, so it is honoured only under the hooks' test
# marker, HOOK_TESTS_RUNNING=1, which run-all-tests.sh exports to every suite and no real push carries
# (claude-config#2399, the class #2317 closed for the merge gates' settings). Anywhere else the sleep
# on the PATH runs.
_sc_sleep=sleep
[ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${SCANNERS_SLEEP:-}" ] && _sc_sleep="$SCANNERS_SLEEP"

# PUSHES ON THIS MAC TAKE TURNS AT THE SCAN (claude-config#3536). Every push starts every scanner at
# once, and nothing spaced two pushes apart, so on the night of 2026-11-23 to 24, at load averages
# past 190 with five agents working, seven pushes from five agents were each stopped at the hard stop
# of 160 seconds, and two more agents' first pushes were on 2026-11-25 at about 1:05 PM ET. Read from
# the refusals in this Mac's session transcripts on 2026-11-25 (82 stops at 160 seconds over three
# days, counting a refusal once per transcript that holds it), the run was stopped in every phase:
# listing the suites, deciding about the runs, waiting on the scanners and reading back their
# verdicts. That is a starved run, not one slow step, and each push starving the others is the part
# of the load this gate makes itself.
#
# So the run takes this Mac's one turn at the scan before any of that work, and gives it back when it
# ends. Not a new kind of lock (L655): the queue is lib/merge-turn.sh, the one the full suite runs
# (lib/full-run-slot.sh), the merge helper and the load window already take turns in, kept in a
# folder of the gate's own state, so a push never waits behind a full run or a merge, and they never
# wait behind it (L519). Each ticket names the run's pid and its start time.
#
# WHEN ITS HOLDER DIES (L409, L617). The hard stop kills the run with SIGKILL, so no trap gives the
# turn back; the ticket names a pid that is no longer running, and the next push to look passes over
# it at once and says so. A live holder that has held the turn for the hard stop's cap or more is
# passed over too (L523): every run is stopped by then, counted from a start before it took the turn,
# so such a holder is no gate run scanning a push.
#
# THE WAIT IS SPENT OUT OF THE GATE'S BUDGET, never added to it: the budget and the hard stop are
# counted from the same start as before, so a push that waits has less of its budget left to scan
# in, and one whose budget runs out while it waits refuses, starting no scanner, in words that say it
# waited behind another push's scan and can be sent again. It never goes out unscanned. A queue that
# cannot be joined (its folder cannot be written, or its library is missing) is said, and the push
# is scanned without a turn, as every push was before: that costs contention, never a scan.
#
# WHY A TURN AND NOT THE LOAD AVERAGE. Two pushes reading the load at the same moment both read it
# low and both start, which is exactly the overlap at fault, while a turn excludes by construction;
# and most of the load on those nights was other agents' work, so a threshold would hold every push
# while doing nothing about any of it, with a number nobody has measured to set it by.
#
# WHAT IT DOES NOT COVER. A scanner left running in the background past the budget goes on after its
# push gives the turn back, so the next push's scanners can still run beside it. And only this gate
# takes the turn: a full run, another agent's build or the other MacBook's work are not spaced by it.
#
# A TEST CAN END THE BUDGET SOONER, NEVER LATER (claude-config#2206, L290). The suite's cases about
# a scanner still running at the budget used a budget of 2 seconds counted from this gate's start,
# and on 2026-11-04, under load, it ran out before the scanner had even started, so a case checking
# what happens to a RUNNING scanner failed over one that never ran. Here a case gives the gate a
# long budget and names a file (SCANNERS_BUDGET_ENDS_WHEN) its scanner writes once it is holding;
# the budget then ends as soon as that file exists, but not before SCANNERS_BUDGET_ENDS_NOT_BEFORE
# seconds. Ending sooner can only refuse a push the budget would have let through, never pass one it
# would have refused, so this cannot loosen the gate. And it is honoured only under the hooks' test
# marker, HOOK_TESTS_RUNNING=1, which run-all-tests.sh exports to every suite and no real push
# carries: the one marker every hook's test only settings read (claude-config#2231), where this once
# read a record of passes kept somewhere other than the real one (#2217). The wait for the turn ends
# on it too, which is how the suite stages a push whose time runs out while it waits.
_sc_budget_ends_when=""
_sc_budget_not_before=0
if [ -n "${SCANNERS_BUDGET_ENDS_WHEN:-}" ] && [ "${HOOK_TESTS_RUNNING:-}" = 1 ]; then
  _sc_budget_ends_when="$SCANNERS_BUDGET_ENDS_WHEN"
  _sc_budget_not_before="$(whole_above_zero "${SCANNERS_BUDGET_ENDS_NOT_BEFORE:-0}")" || _sc_budget_not_before=0
fi
_sc_budget_spent(){   # -> 0 once the budget has run out
  local now
  now="$(date +%s)"
  [ "$now" -ge $(( _sc_t0 + _sc_budget )) ] && return 0
  [ -n "$_sc_budget_ends_when" ] && [ "$now" -ge $(( _sc_t0 + _sc_budget_not_before )) ] && [ -e "$_sc_budget_ends_when" ]
}

_sc_turn_held=""
_sc_turn_note=""
_sc_turn_leave(){
  [ -n "$_sc_turn_held" ] || return 0
  turn_leave
  _sc_turn_held=""
  return 0
}
# What merge-turn.sh says about a ticket it passed over, in this gate's words.
_sc_turn_said(){
  [ -n "$TURN_SAID" ] || return 0
  printf '%s\n' "$TURN_SAID" | sed \
    -e "s/^#\(.*\)'s place in line was passed over: its run/the push from \1 was passed over in this Mac's turn at the scan: its run/" \
    -e "s/^#\(.*\)'s turn ran out after \(.*\), past the \(.*\) any one pull request may hold it, so it passed to the next in line\./the push from \1 had held this Mac's turn at the scan for \2, past the \3 no run of this gate lives beyond, so it was passed over./" \
    -e 's/^/scanners-before-push: /'
}
_sc_take_turn(){
  local t0 t label hpid hlabel ahead said
  label="$(pwd -P)"
  case "$label" in "$HOME"/*) label="~${label#"$HOME"}" ;; esac
  label="$(printf '%s' "$label" | tr '\n\t' '  ')"
  if ! . "$HOOK_DIR/lib/merge-turn.sh" 2>/dev/null || ! command -v turn_look >/dev/null 2>&1; then
    _sc_turn_note="scanners-before-push: $HOOK_DIR/lib/merge-turn.sh could not be loaded, so this push was scanned without taking this Mac's turn at the scan, and other pushes' scans may have run beside it (claude-config#3536)."
    return 0
  fi
  TURN_PID="$$"; TURN_PID_START=""; TURN_TICKET=""
  MWR_TURN_DIR="$_sc_state_dir/turn" turn_open "push-scans"
  t0="$(date +%s)"
  if ! turn_join "$label" "$t0"; then
    _sc_turn_note="scanners-before-push: could not take a place in this Mac's turn at the scan ($TURN_ERR), so this push was scanned without one, and other pushes' scans may have run beside it (claude-config#3536)."
    return 0
  fi
  _sc_turn_held=1
  trap '_sc_turn_leave' EXIT
  said=""
  while :; do
    t="$(date +%s)"
    turn_look "$t" "$_sc_stop_cap"
    [ -n "$TURN_SAID" ] && said="$said$(_sc_turn_said)"$'\n'
    if [ -n "$TURN_GONE" ]; then
      # Another push removed this one's ticket while it waited (it judged it gone), so it takes the
      # same place back, or joins again at the back when it cannot.
      turn_retake "$label" "$t0" || { TURN_TICKET=""; turn_join "$label" "$t" || {
        _sc_turn_held=""
        said="${said}scanners-before-push: lost this push's place in this Mac's turn at the scan and could not join again ($TURN_ERR), so it was scanned without one (claude-config#3536)."$'\n'
        break; }; }
      continue
    fi
    if [ "$TURN_MINE" = 1 ]; then
      [ "$t" -gt "$t0" ] && said="${said}scanners-before-push: waited $(turn_dur $(( t - t0 ))) for its turn behind another push's scan on this Mac (claude-config#3536)."$'\n'
      break
    fi
    hpid="$(turn_field "$TURN_REPO_DIR/$TURN_HEAD_TICKET" pid)"
    hlabel="${TURN_HEAD_PR:-?}"
    ahead=$(( TURN_AHEAD - 1 ))
    _sc_phase "waiting its turn behind another push's scan: pid ${hpid:-?}, a push from $hlabel, scanning for $(turn_dur $(( t - ${TURN_HEAD_SINCE:-$t} )))"
    if _sc_budget_spent; then
      {
        echo "PUSH BLOCKED: out of time, and not a finding. This push waited $(turn_dur $(( t - t0 ))) for its turn behind another push's scan"
        echo "on this Mac, and the gate's time ran out before that turn came, so this push was not scanned and has"
        echo "not gone out."
        echo ""
        printf 'The scan it waited behind: pid %s, a push from %s, scanning for %s' "${hpid:-?}" "$hlabel" "$(turn_dur $(( t - ${TURN_HEAD_SINCE:-$t} )))"
        if [ "$ahead" -eq 1 ]; then printf ', and 1 other push is waiting ahead of this one'
        elif [ "$ahead" -gt 1 ]; then printf ', and %s other pushes are waiting ahead of this one' "$ahead"; fi
        echo "."
        [ -n "$said" ] && printf '%s' "$said"
        echo ""
        echo "Nothing here is a finding about your change, and no scanner was started for this push. Pushes on"
        echo "this Mac take turns at the whole tree scan, so that several at once do not each start every"
        echo "scanner beside the others and all run out of time (claude-config#3536). Send the same push again"
        echo "once that push's scan has ended."
        echo ""
        echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
        echo "Explain to the user first why skipping is legitimate. Never override silently."
      } >&2
      exit 2
    fi
    "$_sc_sleep" 1
  done
  _sc_turn_note="${said%$'\n'}"
  return 0
}

# THE MESSAGES of the commits this push adds name no work organisation (claude-config#1995) and no
# work repository (claude-config#2111). This repository is public and squash merges with the commit
# messages as the body, so a message naming one lands in main without ever being a file the scanners
# below read; on 2026-10-31 one reached a commit and was caught only by reading it by hand. Asked
# first, because it needs no suite, and a refusal here should not wait behind them. The rule is
# lib/work-names.py's, the one the whole tree suite runs over the files, with --work-repos added for
# messages: it also matches the repository names the publish gate reads live (claude-config#2105),
# which the file scan leaves out on purpose. lib/work-names-messages.sh decides only which commits a
# push adds (never one already on the upstream or the remote's default branch) and hands it their
# messages. Messages it could not judge, a commit this command has not written yet, or a repository
# list it could not read, are said and refused, never passed as clean (L98). The refusal carries no override line: it is a privacy rule,
# and its remedy, rewording a commit nobody has pushed, is always open. SKIP_SCANNERS_CHECK above
# still skips this with the rest of the gate, and check-work-names-merge.sh, which has no override,
# reads the same messages again before the pull request merges.
_sc_phase "checking the messages of the commits this push adds, which reads the work repository list through gh"
wnm_push_messages "$cmd"; _wn_rc=$?
case "$_wn_rc" in
  0) ;;
  1)
    {
      echo "PUSH BLOCKED: a commit this push adds names a work organisation or repository in its message. This"
      echo "repository is public, and a squash merge copies every commit message into main."
      echo ""
      printf '%s\n' "$WNM_OUT"
      echo ""
      echo "Judged: $WNM_JUDGED. None of them has been pushed, so reword them before the push and"
      echo "nothing published changes. For the last commit alone, git commit --amend in the main"
      if [ -n "$WNM_BASE" ]; then
        echo "session; for any of them, git reset --soft $WNM_BASE and commit again with a clean message."
      else
        echo "session; for an earlier one, reset to the commit before it with git reset --soft and commit again."
      fi
    } >&2
    exit 2 ;;
  3)
    echo "PUSH BLOCKED: $WNM_OUT for a work organisation or repository name. Make the commit first, then push on its own, so its message is judged with the others this push adds." >&2
    exit 2 ;;
  *)
    echo "PUSH BLOCKED: this gate could not judge the messages of the commits this push adds for a work organisation or repository name: $WNM_OUT. Messages nobody could read are not clean ones." >&2
    exit 2 ;;
esac

# EVERY TEST SUITE THIS PUSH ADDS OR CHANGES ARMS ITS OWN WALL CLOCK (claude-config#2330). Until
# then only test-suite-deadline.sh asked, and it runs in the full suite, which a builder on a loaded
# Mac leaves to the pull request's checks: on 2026-11-05 a suite went up without it and the miss
# surfaced in CI about 40 minutes later. Asked here, before any scanner, of each file named
# test-*.sh the push adds or changes (the same set the runner calls suites, any tracked test-*.sh),
# read from the tree the push DELIVERS rather than the working copy, through lib/suite-arms-check.sh,
# the answer the full suite gives, so the two cannot disagree about a file. A suite already on the
# remote is not judged again on every push. The push's files come from lib/push-changes.sh, the
# reader the other push gates share. It carrying none (pc_resolve 1 or 2) leaves nothing to judge;
# the full suite still reads every suite. A suite it could not read, or a tree it could not work
# out, refuses: a suite nobody read is not one that arms (L10, L98). So does a listing of the push
# git failed (pc_resolve 3, #2349), which once read as a push carrying nothing and let an unarmed
# suite through.
_sc_phase "reading which files this push changes, and whether each test suite among them arms its own deadline"
# pc_resolve reads the paths a git add names where the shell stands, and they are written from the
# folder the command runs in. It moves to the top itself before it returns.
cd "$run_dir" 2>/dev/null || {
  echo "PUSH BLOCKED: this gate could not go back to $run_dir, the folder this push was typed in, so the files the push carries were not listed and whether its test suites arm their own deadline was not judged. Nothing here is a finding about your change. Push again from a folder that still exists." >&2
  exit 2
}
pc_resolve "$cmd"; _sc_pc_rc=$?
if [ "$_sc_pc_rc" -eq 3 ]; then
  {
    echo "PUSH BLOCKED: this gate could not list the files this push carries, because git failed reading"
    echo "${PC_LIST_FAILED:-a listing}, so whether the test suites it adds or changes arm their own"
    echo "deadline was not judged (claude-config#2349). Run git status in the repository, fix what it"
    echo "reports, then push again."
    echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
  } >&2
  exit 2
fi
_sc_new_suites=""
if [ "$_sc_pc_rc" -eq 0 ]; then
  while IFS= read -r _f; do
    case "${_f##*/}" in test-*.sh) _sc_new_suites="$_sc_new_suites$_f"$'\n' ;; esac
  done <<EOF
$PC_FILES
EOF
fi
if [ -n "$_sc_new_suites" ]; then
  _sc_unarmed=""; _sc_unread=""; _sc_git_early=""
  _sc_tree="$(pc_push_tree)"
  _sc_blob="$(mktemp "${TMPDIR:-/tmp}/scanners-suite.XXXXXXXX" 2>/dev/null)" || _sc_blob=""
  while IFS= read -r _f; do
    [ -n "$_f" ] || continue
    if [ -z "$_sc_tree" ] || [ -z "$_sc_blob" ] \
       || ! git cat-file blob "$_sc_tree:$_f" > "$_sc_blob" 2>/dev/null; then
      _sc_unread="$_sc_unread  $_f"$'\n'; continue
    fi
    suite_arms_deadline "$_sc_blob"; _sc_arm_rc=$?
    case "$_sc_arm_rc" in
      0) ;;
      1) _sc_unarmed="$_sc_unarmed  $_f"$'\n' ;;
      *) _sc_unread="$_sc_unread  $_f"$'\n' ;;
    esac
    # And whether it runs git before it arms, the same library's answer the full suite asks
    # (claude-config#5058). A suite already refused as unarmed is named once, there.
    [ "$_sc_arm_rc" -eq 0 ] || continue
    _sc_git_line="$(suite_git_before_arm "$_sc_blob")"
    case $? in
      0) _sc_git_early="$_sc_git_early  $_f line $_sc_git_line"$'\n' ;;
      1) ;;
      *) _sc_unread="$_sc_unread  $_f"$'\n' ;;
    esac
  done <<EOF
$_sc_new_suites
EOF
  [ -n "$_sc_blob" ] && rm -f "$_sc_blob"
  if [ -n "$_sc_unarmed" ] || [ -n "$_sc_git_early" ] || [ -n "$_sc_unread" ]; then
    {
      if [ -n "$_sc_unarmed" ]; then
        echo "PUSH BLOCKED: test suites this push adds or changes $SUITE_ARMS_WHY (claude-config#465, #2330):"
        printf '%s' "$_sc_unarmed"
        echo ""
        echo "Arm each near its top, the way every suite here does: source lib/suite-deadline.sh, refusing"
        echo "to run when it is missing, then call suite_deadline_arm || exit \$?. test-suite-deadline.sh"
        echo "refuses the same suites in the full suite."
      fi
      if [ -n "$_sc_git_early" ]; then
        [ -n "$_sc_unarmed" ] && echo ""
        echo "PUSH BLOCKED: test suites this push adds or changes $SUITE_GIT_BEFORE_ARM_WHY (claude-config#5058):"
        printf '%s' "$_sc_git_early"
        echo ""
        echo "Move the arm above that line. test-suite-deadline.sh refuses the same suites in the full suite."
      fi
      if [ -n "$_sc_unread" ]; then
        [ -n "$_sc_unarmed$_sc_git_early" ] && echo ""
        echo "PUSH BLOCKED: these test suites this push adds or changes could not be read from the tree it"
        echo "delivers, so whether they arm their own deadline was not judged (claude-config#2330):"
        printf '%s' "$_sc_unread"
      fi
      echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    } >&2
    exit 2
  fi
fi

# Every suite that reads the repository's own files, committed or NOT (claude-config#522). Picked
# from what git tracks, a scanner just written was not run until the push after the one that added
# it, and it is the one most likely to be wrong (L456). Read into a variable rather than piped into
# a consumer that leaves early, which under pipefail reports a failure that never happened (L183).
#
# A scanner is recognised by how it lists the repository: through lib/repo-files.sh, the one way
# the scanners here do it, or by asking git directly, which a scanner elsewhere may still do.
#
# THE MARK IS READ FROM A SUITE'S CODE LINES, never from a comment (claude-config#3409). It was read
# from the whole text, so one comment quoting another suite's command put a suite that lists nothing
# on every push, where it took 91 seconds of the budget on the one push measured (2026-11-19,
# claude-config#3270), while the walker rule and the exclusion below already read code lines only.
# Counted before the change, on 2026-11-22: of the 38 suites the mark selected, all 38 carry it on a
# code line and none only in a comment, so the selection did not move.
#
# A CODE LINE is one that does not begin, after any blanks, with a hash, and _sc_code_lines is the
# one reading of that for every recogniser here. So whatever is not plainly a comment line counts,
# and for the mark that leans toward running the suite: a comment after code on the same line, the
# body of a heredoc and a quoted string all select it. A scanner that is missed says nothing, and a
# suite run needlessly costs seconds. The one reading that leans the other way is a line beginning
# with a hash inside a heredoc or a string that runs over several lines, read as a comment, as it
# is in the shell, Python and awk the heredocs here hold.
#
# Read as text in the C locale. Without that a suite holding a NUL comes back as one line saying
# the file matched, in place of its lines (L329, measured 2026-11-22 with this Mac's grep), and a
# scanner with a real call would be missed. GNU grep's manual says it treats a byte that is not
# valid in the locale the same way; that was not measured here, and the C locale has no such byte.
#
# THE TURN AT THE SCAN is taken here (claude-config#3536, written where _sc_take_turn is): after the
# two checks above, which run no suite and whose refusals should not wait behind another push's
# scan, and before this listing, the first of the steps a starved run was stopped in. A listing
# (SCANNERS_LIST=1) runs no scanner, so it takes no turn and never waits.
if [ "${SCANNERS_LIST:-}" != "1" ]; then
  _sc_phase "waiting its turn at the scan, behind any other push on this Mac"
  _sc_take_turn
fi
_sc_phase "listing the repository's test suites and choosing the scanners among them"
REPO_FILES="$HOOK_DIR/lib/repo-files.sh"
SCANS='ls-files|repo-files[.]sh'
_sc_code_lines(){   # $1 = a file -> its code lines
  LC_ALL=C grep -a -v '^[[:space:]]*#' "$1" 2>/dev/null
}
# The whole text first, which costs one grep for the suites that name no listing at all, and is all
# most of them need. Then the code lines, from a here string, never a pipe into grep -q, which
# leaves on its first hit and under pipefail reports the match as a failure (L183).
_sc_lists_repo(){   # $1 = a suite -> 0 when a code line of it lists the repository's files
  grep -qE "$SCANS" "$1" 2>/dev/null || return 1
  grep -qE "$SCANS" <<< "$(_sc_code_lines "$1")"
}
suites="$(bash "$REPO_FILES" . '*test-*.sh' 2>/dev/null)"
# The uncommitted files, counted for the line saying what the scanners read; the key is built from
# the wider listing just below (#1910). A listing that fails leaves their number UNKNOWN, said in
# those words, never a zero that reads as a clean tree of drafts (#1146, L90).
if _sc_uncommitted_list="$(bash "$REPO_FILES" --uncommitted . 2>/dev/null)"; then
  uncommitted_n="$(printf '%s' "$_sc_uncommitted_list" | grep -c . || true)"
else
  uncommitted_n="an unknown number of"
fi
# Every path whose contents may differ from the commit, a tracked file edited and not committed
# included, listed once for the key below (#1910). The count above is of new files only, which is
# what the coverage line reports; the key needs every file the scanners read that the tree does not
# already account for.
_sc_changed_unread=""
_sc_changed_list="$(bash "$REPO_FILES" --changed . 2>/dev/null)" || { _sc_changed_list=""; _sc_changed_unread=1; }

# A SUITE THAT WALKS THE CHECKOUT IT SITS IN (claude-config#3183). Some whole tree scans list no file
# through git: they find the checkout above them with lib/checkout-root.sh, the one shared test for
# a suite whose subject is the repository, and walk it with os.walk, in their own code or in a
# program beside them (or in their lib/) that their code names. The marker above never saw them,
# so on 2026-11-17 PR #3177 added two absence checks to a suite, this gate let the push through,
# and CI failed on test-scan-absence-needles.sh, which reads every suite that way. They are run
# when a push adds or changes a test suite, the input they were missed on; a push touching no suite
# runs them only in CI, as before. Recognised by both facts, never one: of the suites the marker
# misses, 24 find the checkout (the whole repository suite, test-run-all-tests.sh, among them) and
# 16 walk something, often a scratch home of their own, against 5 that do both (measured
# 2026-11-17). Only code lines count, and since claude-config#3662 finding the checkout means the
# suite's code RUNS that helper, never that it names it (at _sc_runs_root_helper below).
#
# A walk is a walk however it is spelled (L247): os.walk or pathlib's rglob, or a find that prunes
# .git, which only a find over a checkout needs to. test-bad-byte-locale.sh reads every suite with
# such a find and was missed while os.walk was the one spelling read; a find over a suite's own
# scratch folder prunes no .git and is not a walk of the checkout (measured 2026-11-18: of the
# suites that find their checkout and are not scanners, two find in a scratch folder, and neither
# prunes .git). Read from a here string, never a pipe into grep -q, which leaves on its first hit
# and under pipefail reports the match as a failure (L183).
_sc_walks_tree(){   # $1 = code lines -> 0 when they walk a tree
  case "$1" in *'os.walk('*|*'.rglob('*) return 0 ;; esac
  grep -qE '(^|[^[:alnum:]_-])find[[:space:]].*-name[[:space:]]+["'\'']?[.]git([^[:alnum:]_]|$)' <<< "$1"
}
# FINDING THE CHECKOUT IS RUNNING THE HELPER, NEVER NAMING IT (claude-config#3662). Any code line
# naming lib/checkout-root.sh used to count, and on 2026-11-25 that had put
# test-slack-drafts-only-gate-runners.sh among the walkers on two mentions that are both text: a
# command it hands the Slack gate as a fixture names the helper, and a heredoc names a lib program
# holding that gate's own walk of a folder a command names. It walks nothing of the checkout, and it
# was the slowest suite this gate ran (85 to 89 seconds of processor time alone, 3 runs on
# 2026-11-25). So the first fact is that the suite's own code RUNS the helper, in one of these shapes:
#   inside a command substitution, the dollar and parenthesis form or backticks, which is how every
#     real walker here takes the root the helper prints;
#   as a command of its own: first on its line or straight after ; & | or !, behind if, then, do,
#     else, elif, while or until, with or without bash, sh, source or a dot in front of it;
#   as the whole value of a variable, for a suite that calls it through one.
# The helper's name anywhere else on a code line is text: a word inside a longer string, one of
# several file names handed to another command, a pattern, a message.
# Measured 2026-11-25 on main: 68 suites name the helper on a code line, 66 of them run it inside a
# command substitution, and the 2 that never run it are that suite and the sync suite, which copies
# the helper into a scratch lib by name and was not selected before either.
# It still leans toward running a suite. A substitution opened ANYWHERE earlier on the line counts,
# and so does text inside a string that begins a command with the helper after ; or &&. A walker
# that is missed says nothing, which is why the floor below names every one selected: one that
# stops being recognised blocks the push by name.
# What this rule does NOT read: a helper run by a file the suite sources. The runners suite gets its
# checkout that way, through lib/slack-drafts-gate-harness.sh, and reads two named files of it
# (claude-sync and the sync suite) as lines to compare two readings over. That is reading named
# files, which many suites outside this gate do, and not a walk of the tree.
_SC_ROOT_IN_SUBST='([$][(]|`).*checkout-root[.]sh'
_SC_ROOT_AS_COMMAND='(^|[;&|!])[[:space:]]*((if|then|do|else|elif|while|until)[[:space:]]+)?((bash|sh|source|[.])[[:space:]]+(-[^[:space:]]+[[:space:]]+)*)?["'\'']?[^[:space:]"'\'';&|]*checkout-root[.]sh'
_SC_ROOT_HELD='(^|[[:space:];])[A-Za-z_][A-Za-z0-9_]*=["'\'']?[^[:space:]"'\'']*checkout-root[.]sh["'\'']?([[:space:];]|$)'
_sc_runs_root_helper(){   # $1 = code lines -> 0 when a line of them runs lib/checkout-root.sh
  LC_ALL=C grep -a -qE -e "$_SC_ROOT_IN_SUBST" -e "$_SC_ROOT_AS_COMMAND" -e "$_SC_ROOT_HELD" <<< "$1"
}
_sc_walks_checkout(){   # $1 = a suite -> 0 when its code runs the helper that finds its checkout and walks a tree
  local code d p b c progs
  grep -q 'checkout-root[.]sh' "$1" 2>/dev/null || return 1
  code="$(_sc_code_lines "$1")"
  _sc_runs_root_helper "$code" || return 1
  _sc_walks_tree "$code" && return 0
  case "$1" in */*) d="${1%/*}" ;; *) d=. ;; esac
  progs="$(printf '%s\n' "$code" | grep -oE '[A-Za-z0-9_.-]+[.]py' | sort -u)"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    b="${p##*/}"
    for c in "$d/$b" "$d/lib/$b"; do
      [ -f "$c" ] || continue
      _sc_walks_tree "$(_sc_code_lines "$c")" && return 0
    done
  done <<PROGS
$progs
PROGS
  return 1
}

# A SUITE TOO SLOW FOR EVERY PUSH runs at the opening check only (claude-config#5161). It says so on
# a line that begins with the mark, `OPENING_CHECK_ONLY="<its reason>"`, and is then never run here,
# whatever else it reads: it is listed as `AT-OPENING <path>`, which lib/pr-opening-check.sh runs
# before a pull request opens. A guard that adds under 10 seconds at the median, timed alone, runs
# at every push; a slower one carries the mark (the 10 is a setting, not a measurement).
# The mark is found by its own line, never a list kept by hand (L96), and a mark with no
# reason is no mark. It is read from each suite's WHOLE TEXT, by one grep over every suite: a line
# that begins with it cannot be a comment, and a line of a heredoc that begins with it counts like
# any other, since this gate reads lines and not shell. That leans toward the opening check, which
# costs nothing unseen: a suite so marked is still run before the pull request opens, and the floor
# has to name it `AT-OPENING`, so where it runs is written in the change that put it there.
_SC_OPENING_MARK='^[[:space:]]*OPENING_CHECK_ONLY=["'\'']?[^"'\''[:space:]]'
_sc_opening_marked="$(printf '%s\n' "$suites" | tr '\n' '\0' | LC_ALL=C xargs -0 grep -a -l -E "$_SC_OPENING_MARK" 2>/dev/null)" || true

scanners=""
walkers=""
openers=""
while IFS= read -r s; do
  [ -n "$s" ] || continue
  [ -f "$s" ] || continue
  case $'\n'"$_sc_opening_marked"$'\n' in
    *$'\n'"$s"$'\n'*) _sc_kind=opening ;;
    *)
      if _sc_lists_repo "$s"; then _sc_kind=scan
      elif _sc_walks_checkout "$s"; then _sc_kind=walk
      else continue
      fi ;;
  esac
  # A suite that DRIVES this gate is not a subject of it. It matches the marker because its
  # fixtures have to contain one, and running it re-enters this gate once per fixture. Recognised
  # by the fact that it names this file, so a second suite written to test this gate later is
  # excluded on the same ground rather than needing to be remembered (L96). The exported marker
  # above still bounds anything that re-enters by another route.
  #
  # Only a line of CODE naming it counts. A comment that merely mentions this gate used to drop
  # its suite from the gate's selection, silently, which is how the pipefail ratchet fell out of it
  # the day a comment about this file was added there (claude-config#522).
  _code="$(_sc_code_lines "$s")"
  case "$_code" in *"$(basename "${BASH_SOURCE[0]}")"*) continue ;; esac
  case "$_sc_kind" in
    scan) scanners="$scanners$s"$'\n' ;;
    walk) walkers="$walkers$s"$'\n' ;;
    *) openers="$openers$s"$'\n' ;;
  esac
done <<EOF
$suites
EOF

scanners="${scanners%$'\n'}"
walkers="${walkers%$'\n'}"
openers="${openers%$'\n'}"
if [ -z "$scanners" ]; then
  hook_allow_notice "scanners-before-push: found no scanner in this repository, which has the marker, so nothing was scanned before this push. That is not a clean run, it is an unmeasured one."
fi

# The sections of a suite that scan: those holding a listing asked for by GLOBBED pathspec. The
# heading a scan sits under is read from the file, so a section added later is covered the day it
# lands. Written once, for the run and for the list of what would run. From the suite's code lines,
# like the mark above (claude-config#3409): a comment quoting a listing picks no section.
scanning_sections(){   # $1 = a suite that supports SECTION_ONLY -> its scanning section titles
  _sc_code_lines "$1" \
    | awk -v pat="(ls-files|repo-files[.]sh[^']*) '[*]" '/^section "/ { sec = $0 } $0 ~ pat { if (sec != "") print sec }' 2>/dev/null \
    | sed 's|^section "||; s|"$||' | sort -u
}
# Whether a suite runs by section at all, from its code lines too (claude-config#3409), and asked
# here once for the list and for the run. Read from the whole text, a scanner whose COMMENT named
# the variable was taken for one that runs by section, and with no section making a globbed listing
# it was neither listed nor run, while the floor below went on counting it as selected: a fixture
# of exactly that passed the gate with "0 whole tree scan(s) passed" (seen 2026-11-22). A comment
# now leaves it a whole suite, which is run. Of the suites the mark selects in this repository,
# the two that name the variable name it in code (measured 2026-11-22), so nothing moved.
_sc_by_section(){   # $1 = a suite -> 0 when its code reads SECTION_ONLY
  grep -q 'SECTION_ONLY' "$1" 2>/dev/null || return 1
  grep -q 'SECTION_ONLY' <<< "$(_sc_code_lines "$1")"
}

# What it WOULD run, without running any of it. This used to be answered after every scanner had
# already run, so asking what the gate covers cost what the gate costs (L102).
_sc_floor_file="$repo_dir/.claude/scanners-floor.txt"
# WHAT THE FLOOR COMES TO AGAINST THE LISTING (claude-config#5161), said and never enforced here.
# The floor names a suite as the listing prints it: a bare path for one every push runs, whole or
# by section, and the listing's own line for a walker or a suite run at the opening check. So the
# two are compared as the listing's lines, never as the suites chosen: a scanner run by section
# with no scanning section is chosen, has no line and runs nothing, and the floor leaves it out.
# This is the one comparison of the two there is. lib/pr-opening-check.sh asks for it on a clone of
# the head before a pull request opens, and test-scanners-before-push.sh asks for it over the real
# repository in CI, each with its listing in one call, so both read the same lines. What each does
# with them is its own: both fail on a difference and on FLOOR-NOT-JUDGED, the row also holds the
# count to a minimum it sets itself, and only the row judges a head whose opening check never
# asked. A walker or an opening check suite the floor names bare comes out on both sides, which is
# how the form is held (#3183).
_sc_floor_against(){   # $1 = the listing, $2 = the floor file -> one FLOOR-EQUAL or FLOOR-NOT-JUDGED line, or a line for each difference
  local listed named l
  [ -f "$2" ] || { printf 'FLOOR-NOT-JUDGED this repository has no .claude/scanners-floor.txt\n'; return 0; }
  named="$(awk '/^[[:space:]]*#/ { next } $1 ~ /[.]sh$/ { print $1 } $1 == "WHEN-A-SUITE-CHANGES" || $1 == "AT-OPENING" { print $1 " " $2 }' "$2" 2>/dev/null | LC_ALL=C sort -u)"
  [ -n "$named" ] || { printf 'FLOOR-NOT-JUDGED .claude/scanners-floor.txt names no suite\n'; return 0; }
  listed="$(awk '$1 == "SUITE" || $1 == "SECTION" { print $2 } $1 == "WHEN-A-SUITE-CHANGES" || $1 == "AT-OPENING" { print $1 " " $2 }' <<< "$1" | LC_ALL=C sort -u)"
  if [ "$listed" = "$named" ]; then
    printf 'FLOOR-EQUAL %s\n' "$(grep -c . <<< "$listed")"
    return 0
  fi
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    case $'\n'"$named"$'\n' in *$'\n'"$l"$'\n'*) ;; *) printf 'FLOOR-UNNAMED %s\n' "$l" ;; esac
  done <<< "$listed"
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    case $'\n'"$listed"$'\n' in *$'\n'"$l"$'\n'*) ;; *) printf 'FLOOR-UNSELECTED %s\n' "$l" ;; esac
  done <<< "$named"
}
if [ "${SCANNERS_LIST:-}" = "1" ]; then
  _sc_listing="$(
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      if _sc_by_section "$s"; then
        scanning_sections "$s" | sed "s|^|SECTION $s |"
      else
        printf 'SUITE %s\n' "$s"
      fi
    done <<LIST
$scanners
LIST
    # The walkers, whether or not this push changes a suite, so the listing shows the whole of what
    # the gate can run; on a line of their own, since only a push changing a suite runs them.
    [ -n "$walkers" ] && printf '%s\n' "$walkers" | sed 's|^|WHEN-A-SUITE-CHANGES |'
    # The suites a push never runs and the opening check does (claude-config#5161).
    [ -n "$openers" ] && printf '%s\n' "$openers" | sed 's|^|AT-OPENING |'
  )"
  [ -z "$_sc_listing" ] || printf '%s\n' "$_sc_listing"
  # Only when asked, after the listing: a gate older than this answers the same call with its
  # listing alone, and a reader that finds no FLOOR- line knows the floor was not judged.
  [ "${SCANNERS_FLOOR:-}" != "1" ] || _sc_floor_against "$_sc_listing" "$_sc_floor_file"
  exit 0
fi

# THE FLOOR on how many scanners this repository expects to select (claude-config#530). The set is
# derived rather than listed, which is right, and it can shrink to nothing without a word: on
# 2026-09-21 a conversion moved the scanners off the text the installed gate keyed on, this gate
# silently stopped selecting two of them, and two defects that both of them catch went to main. A
# smaller number reads exactly like a healthy one (L98, L182), so the number is compared with one
# the repository RECORDS, in .claude/scanners-floor.txt.
#
# It is a floor, not an equality: adding a scanner must never fail a push. Removing one deliberately
# means lowering the recorded number in the same change, which is what keeps it a measurement rather
# than a formality. A repository that records nothing is told what to record and not blocked, since
# refusing a repo for lacking a file it never had stops work for no reason (L42).
#
# THE FLOOR BY NAME (claude-config#1744). A count can say only that fewer were selected, never which,
# and it drifted: on 2026-10-25 it recorded 6 while 21 were selected, so 15 could leave unseen. The file may
# list the suites themselves, one path per line as the selection prints them (a line ending in .sh),
# and then every one listed must be selected, and one that is not is named. A suite selected and not
# listed never blocks (adding a scanner never fails a push); the repository's own suite holds the
# list equal to the selection, so it cannot drift low again, and since claude-config#5161 the
# opening check holds it equal before a pull request opens, both by _sc_floor_against above. A file
# holding only a number is read as the count it always was.
#
# The walkers are held to it too (claude-config#3183): one that stops being recognised drops out of
# what a push changing a suite runs as silently as a scanner drops out of every push. Each is named
# on a line of its own as the listing prints it, `WHEN-A-SUITE-CHANGES <path>`, and must be selected
# as a walker. That form, never a bare path, because the gate a Mac has installed reads this file
# from the checkout being pushed: a gate older than #3183 takes a bare path for a scanner it does
# not select and blocks every push until the sync installs this one (seen 2026-11-18 on the push of
# this change), while its awk reads `WHEN-A-SUITE-CHANGES` as the first field and passes the line by.
_sc_selected="$(printf '%s\n' "$scanners" | grep -c . || true)"
_sc_floor=""
_sc_floor_note=""
_sc_named=""
_sc_named_walkers=""
[ -f "$_sc_floor_file" ] && _sc_named="$(awk '/^[[:space:]]*#/ { next } $1 ~ /[.]sh$/ { print $1 }' "$_sc_floor_file" 2>/dev/null)"
[ -f "$_sc_floor_file" ] && _sc_named_walkers="$(awk '/^[[:space:]]*#/ { next } $1 == "WHEN-A-SUITE-CHANGES" && $2 ~ /[.]sh$/ { print $2 }' "$_sc_floor_file" 2>/dev/null)"
# The suites run at the opening check only (claude-config#5161), named in the listing's form too.
_sc_named_openers=""
[ -f "$_sc_floor_file" ] && _sc_named_openers="$(awk '/^[[:space:]]*#/ { next } $1 == "AT-OPENING" && $2 ~ /[.]sh$/ { print $2 }' "$_sc_floor_file" 2>/dev/null)"
if [ -n "$_sc_named" ] || [ -n "$_sc_named_walkers" ] || [ -n "$_sc_named_openers" ]; then
  _sc_dropped=""
  while IFS= read -r _n; do
    [ -n "$_n" ] || continue
    # A whole line of the selection, matched by `case` so no pipeline can stop early (L183).
    case $'\n'"$scanners"$'\n' in *$'\n'"$_n"$'\n'*) ;; *) _sc_dropped="$_sc_dropped$_n"$'\n' ;; esac
  done <<NAMED
$_sc_named
NAMED
  while IFS= read -r _n; do
    [ -n "$_n" ] || continue
    case $'\n'"$walkers"$'\n' in *$'\n'"$_n"$'\n'*) ;; *) _sc_dropped="$_sc_dropped$_n (run when a push changes a suite)"$'\n' ;; esac
  done <<NAMED
$_sc_named_walkers
NAMED
  while IFS= read -r _n; do
    [ -n "$_n" ] || continue
    case $'\n'"$openers"$'\n' in *$'\n'"$_n"$'\n'*) ;; *) _sc_dropped="$_sc_dropped$_n (run at the opening check)"$'\n' ;; esac
  done <<NAMED
$_sc_named_openers
NAMED
  if [ -n "$_sc_dropped" ]; then
    {
      echo "PUSH BLOCKED: whole tree scanners this repository records are no longer selected."
      echo ""
      echo "$_sc_floor_file names these, and this gate no longer selects them:"
      printf '%s' "$_sc_dropped" | sed 's/^/    /'
      echo ""
      echo "A scanner that stops being selected is silent: the gate goes on reporting a clean run"
      echo "over a smaller set, which is how two defects reached main on 2026-09-21 after a change"
      echo "moved two scanners off the text this gate recognised them by. A suite is selected when"
      echo "it lists the repository's files (git ls-files or lib/repo-files.sh) in its code, or when"
      echo "its own code runs lib/checkout-root.sh to find its checkout and walks it (os.walk, rglob, or"
      echo "a find that prunes .git), itself or through a program beside it that its code names. The"
      echo "helper's name inside text the suite hands to something else is not a run (#3662)."
      echo "One run at the opening check has a line that begins with OPENING_CHECK_ONLY= and its"
      echo "reason, and loses that place without it (#5161)."
      echo ""
      echo "If one was removed on purpose, take its line out of $_sc_floor_file in the same change."
      echo "If main has stopped selecting it since this branch was cut, bring main into this branch,"
      echo "which takes the line out. If neither, find why it stopped being recognised."
      echo ""
      echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    } >&2
    exit 2
  fi
  _sc_floor_note=", meeting the floor of $(printf '%s\n' "$_sc_named" "$_sc_named_walkers" "$_sc_named_openers" | grep -c .) named suites this repository records"
elif [ -f "$_sc_floor_file" ]; then
  # The first line that is neither blank nor a comment, so the file can say what the number is for.
  _sc_floor="$(awk '/^[[:space:]]*#/ { next } NF { print $1; exit }' "$_sc_floor_file" 2>/dev/null)"
  case "$_sc_floor" in
    ''|*[!0-9]*)
      # Not a number is a refusal to JUDGE, never a silent zero, which would exempt the repository
      # from the very check it recorded (L257).
      echo "scanners-before-push: the floor in $_sc_floor_file is '$_sc_floor', which is not a number, so how many scanners this repository expects could not be read. It selected $_sc_selected. Write there the path of each scanner suite it should select, one per line, or the expected count on its own line." >&2
      _sc_floor="" ;;
    *)
      if [ "$_sc_selected" -lt "$_sc_floor" ]; then
        {
          echo "PUSH BLOCKED: this repository selects fewer whole tree scanners than it records."
          echo ""
          echo "It selected $_sc_selected and $_sc_floor_file records $_sc_floor. A scanner that stops"
          echo "being selected is silent: the gate goes on reporting a clean run over a smaller set,"
          echo "which is how two defects reached main on 2026-09-21 after a change moved two scanners"
          echo "off the text this gate recognised them by."
          echo ""
          echo "What it selected:"
          printf '%s\n' "$scanners" | sed 's/^/    /'
          echo ""
          echo "If a scanner was deliberately removed, lower the number in $_sc_floor_file in the"
          echo "same change. If not, find which suite stopped being recognised."
          echo ""
          echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
        } >&2
        exit 2
      fi
      _sc_floor_note=", meeting the floor of $_sc_floor this repository records" ;;
  esac
else
  _sc_floor_note=", and no floor is recorded, so a scanner dropping out of this selection would be silent (write the expected count to $_sc_floor_file)"
fi

# Run one suite, or one suite's scanning sections where it supports being run that way. Each run
# writes its own output and its own exit code to its own file, because they all run AT ONCE: five
# suites that share nothing are five lots of wall clock a push waits through for no reason (L302).
#
# Prints nothing on success: a gate that is happy should be quiet, and what it covered is printed
# once at the end instead.
# Inside the supervisor's folder when there is one, so a run stopped at the hard stop, which never
# reaches the line below that removes it, leaves nothing behind (claude-config#3357).
_sc_work="$(mktemp -d "${_sc_work_parent:-${TMPDIR:-/tmp}}/scanners-before-push.XXXXXXXX")" || exit 0
# The turn at the scan is given back on the same way out (claude-config#3536).
trap '_sc_turn_leave; rm -rf "$_sc_work"; [ -z "${_sc_unkeyed_rec:-}" ] || rm -f "$_sc_unkeyed_rec"' EXIT
_sc_n=0

# SKIPPING A SCANNER WHOSE INPUTS HAVE NOT CHANGED (claude-config#531). Measured 2026-09-21: the
# scanners are 15.3 of the 20.1 seconds a push waits, every other gate costs 0.3, and they re-read
# the whole repository on every push even when nothing they read has changed, which is most pushes.
#
# THE KEY is what the scanners actually read: the commit tree (which holds every tracked file, the
# scanners' own source included, so an edited scanner keys differently) plus a digest of every path
# whose contents on disk may differ from it: a tracked file edited, staged or deleted, a staged
# addition, and an untracked file, which #522 taught the scanners to read. Until #1910 the digest
# covered only the staged additions and untracked files, while the scanners read tracked files from
# disk, so a pass reached before an edit to a tracked file let the next push skip scanning the
# edited file. Computing it is a few git calls and a hash of a handful of files, far cheaper than
# the scan it saves, which is the test that decides whether a cache like this is worth having at
# all (L431).
#
# MEASURED on this Mac 2026-09-21: 14.0 seconds cold against 0.6 with every scanner skipped. The
# saving lands on a REPEAT attempt, a push blocked by another gate and tried again, because a push
# that follows a fresh commit changes the tree and pays in full.
#
# ONLY A PASS IS REMEMBERED. A scanner that failed runs again on the next push, or a failure would
# be skipped past by the very gate that found it (L98).
#
# WHAT IT CANNOT SEE, said plainly: a scanner that reads something OUTSIDE this repository (the
# installed config, a machine setting, the clock) can change its verdict with the key unchanged, and
# would be skipped. None of the scanners here does that today. The skip is announced with the number
# skipped, so a run that scanned nothing never reads as a clean scan of everything.
_sc_phase "working out what the scanners will read: the commit tree and a digest of every file that differs from it"
_sc_key=""
_sc_tree="$(git rev-parse HEAD^{tree} 2>/dev/null || true)"
# Read from the one listing made above. When that listing failed the files that differ are unknown,
# and a key without them would remember a pass that a later push with different drafts could skip
# on, so there is no key at all: nothing is skipped and nothing remembered (#1146). A deleted path
# is hashed as absent, so a deletion changes the key as an edit does.
if [ -n "$_sc_tree" ] && [ -z "$_sc_changed_unread" ]; then
  _sc_changed_digest="$( { while IFS= read -r _u; do
        [ -n "$_u" ] || continue
        printf '%s ' "$_u"
        if [ -f "$_u" ]; then shasum -a 256 "$_u" 2>/dev/null | awk '{print $1}'; else echo absent; fi
      done <<CHANGED
$_sc_changed_list
CHANGED
      } | shasum -a 256 2>/dev/null | awk '{print $1}')"
  _sc_key="$_sc_tree-${_sc_changed_digest:-none}"
fi
_sc_repo_key="$(printf '%s' "$(git remote get-url origin 2>/dev/null || pwd -P)" | shasum -a 256 2>/dev/null | awk '{print $1}')"
# THE RECORD IS ONE FILE PER TREE, MERGED INTO, NEVER WRITTEN OVER (claude-config#1910). It was one
# file per repository origin, rewritten whole by every push, and worktrees of one repository share
# their origin: two of them pushing in turn erased each other's passes, so each ran again scans that
# had already passed on its own tree. Now a repository's record is a folder holding a file for each
# tree, and a push adds its passes to its tree's file, keeping the lines already there, which are
# other checkouts' passes on the same tree with other uncommitted files. The merge is written to a
# file beside it and renamed over it, under the record's lock, so a reader never sees half of one
# and a writer at the same moment never loses a pass (L5); see _sc_record_merge, where it is written.
_sc_record_dir="$_sc_state_dir/$_sc_repo_key"
_sc_passed_file="$_sc_record_dir/$_sc_tree.txt"
# A tree's file nobody has added to for a day is removed by the next write, so the folder does not
# grow with every tree ever pushed. A day is far past a retry after another gate's refusal, which is
# where the saving lands, and keeps the window short in which a scanner reading something outside
# the repository could be skipped on an old pass. A setting, not a measurement.
_sc_record_keep=86400
_sc_skipped=0
_sc_passed_now=""

_sc_already_passed(){   # $1 = the scanner, $2 = its section or empty -> 0 when this key passed before
  [ -n "$_sc_key" ] || return 1
  [ -f "$_sc_passed_file" ] || return 1
  case "
$(cat "$_sc_passed_file" 2>/dev/null)
" in *"
$_sc_key $1 $2
"*) return 0 ;; esac
  return 1
}

start_one(){         # $1 = the suite path   $2 = a section, or empty
  if _sc_already_passed "$1" "${2:-}"; then
    _sc_skipped=$(( _sc_skipped + 1 ))
    _sc_passed_now="$_sc_passed_now$_sc_key $1 ${2:-}
"
    return 0
  fi
  # Only queued here. It is started below, once the whole selection is known, because each run is
  # told how many runs are in flight with it (#1333).
  _sc_n=$(( _sc_n + 1 ))
  printf '%s\n%s\n' "$1" "${2:-}" > "$_sc_work/$_sc_n.what"
  return 0
}

# THE SHARE OF THE MACHINE EACH RUN IS TOLD IS ITS OWN (claude-config#1333). A suite stopped at its
# deadline judges the load average it reads against its own share of it, HOOK_TESTS_SLOTS, and only
# load BEYOND that share can make the stop UNMEASURED rather than a FAIL (lib/suite-deadline.sh,
# #1330). run-all-tests.sh hands every suite that share. This gate handed none, so each scanner
# judged its share as 1 and counted the scanners running beside it, which this same push started,
# as load from elsewhere: work of the push's own making could excuse a stop as the machine being
# busy. Unlike the runner, nothing here bounds the runs in flight by a budget, so the load this gate
# itself puts on the machine is every run it has in flight at once, and that whole count is each
# run's share. The push is held whether the stop is judged UNMEASURED or FAIL; this decides only
# which it is called. The sync suite also takes the share as its shard count, which a single
# section run does not use: it runs filtered, in one process.
#
# A SCANNER STILL RUNNING AT THE BUDGET IS LEFT RUNNING, NEVER KILLED (follows claude-config#1881
# and #1889). #1889 stopped it, and the whole repository suite, test-run-all-tests.sh, took about
# 410 seconds in CI and 444 on this Mac under load on 2026-10-29, so it could never finish inside
# the budget: every push that needed it was refused, and each retry started it again from nothing.
# The same day one builder's push was refused three times that way. Before #1889 the same scanner was
# killed at Claude Code's 180 seconds and the push went out unscanned, so it had never really run.
#
# So every scanner runs DETACHED from the start: in a session, and so a process group, of its own,
# its input from /dev/null and its output to a file in the state folder, never this hook's pipe,
# which a run still holding would keep the push waiting on (L235). The hook waits for it up to the
# budget. If it is still going then, the hook refuses and leaves it running; the next push of the
# SAME input counts its verdict, waiting for it up to the budget again if it is still going, and
# never starts a second copy. The gate is no weaker for it: a push goes through only once every
# scanner has passed on exactly the input being pushed.
#
# THE INPUT is the key above, the commit tree plus the digest of every file that differs from it on
# disk (#1910), the same key the record of passes uses, so a run's verdict counts exactly where a remembered pass would (L370).
# A run is kept at <state>/runs/<repo>/<scanner>.<key>, where <scanner> is a digest of the suite and
# its section. The checkout that started it is recorded beside it, because two checkouts of one
# repository, worktrees, push different trees at once: a run is SUPERSEDED, stopped and removed,
# only by a push from its OWN checkout with a different input, never by another checkout's, or two
# sessions would stop each other's runs for ever. Runs do not pile up: one per scanner per checkout,
# a finished one removed once its verdict is read, and anything older than the stale age below
# stopped and removed whoever finds it.
#
# WHAT IT CANNOT SEE, said plainly: a file changed while a run reads it and changed BACK before the
# next push leaves the key equal and the verdict about a tree that existed only in between. A run
# inside the budget has always had that window; a run in the background widens it.
#
# Without a key (the files that differ from the commit could not be listed) nothing can be matched
# later, so runs go in this hook's own work folder and are stopped at the budget, as #1889 did.
#
# WHY THAT CASE IS STOPPED RATHER THAN LEFT TO FINISH (claude-config#1910). A run left going is
# worth something only because a later push can count its verdict, and it can count it only where
# it knows the run read exactly what that push carries. Without that listing nothing says what the
# run read, so its verdict could never be counted by any push: left running it would be
# minutes of load with no reader (L46). It is stopped, and the refusal says why, and that a retry
# cannot help a scanner slower than the budget until the cause is fixed, naming the command that
# shows it, so the slow scanner is not refused on every retry with nobody told why (L11, L111). The
# same is said, in its own words, when the lock or the folder for runs is missing.
_sc_checkout="$(pwd -P)"
_sc_detach=""
_sc_detach_why=""
_sc_detach_fix=""
_sc_runs="$_sc_work/runs"
# The lock that lets one push at a time decide about a scanner's runs, shared with claude-sync (L370),
# and the shared rule for a run recorded moments ago (lib/recorded-pid.sh, claude-config#1909).
# Without either, nothing could stop two pushes each starting a copy, so runs are stopped at the
# budget.
# Each is loaded and judged on its own, so a refusal names the one that is missing (#1910, L11). The
# record of passes needs only the lock itself, so it asks _sc_have_pidlock.
_sc_have_lock=""
_sc_have_pidlock=""
_sc_lock_lib_missing=""
# shellcheck source=lib/pid-lock.sh
if . "$HOOK_DIR/lib/pid-lock.sh" 2>/dev/null && command -v take_pid_lock >/dev/null 2>&1; then
  _sc_have_pidlock=1
else
  _sc_lock_lib_missing="$HOOK_DIR/lib/pid-lock.sh"
fi
# shellcheck source=lib/recorded-pid.sh
if ! { . "$HOOK_DIR/lib/recorded-pid.sh" 2>/dev/null && command -v recorded_pid_young >/dev/null 2>&1; }; then
  _sc_lock_lib_missing="${_sc_lock_lib_missing:+$_sc_lock_lib_missing and }$HOOK_DIR/lib/recorded-pid.sh"
fi
[ -z "$_sc_lock_lib_missing" ] && _sc_have_lock=1
# `mkdir -p` is asked, then the folder is looked at, so a push that loses the race to make it with
# another push at the same moment still finds it there and is not left without one.
[ -n "$_sc_key" ] && mkdir -p "$_sc_state_dir/runs/$_sc_repo_key" 2>/dev/null
if [ -n "$_sc_key" ] && [ -n "$_sc_have_lock" ] && [ -d "$_sc_state_dir/runs/$_sc_repo_key" ]; then
  _sc_detach=1
  _sc_runs="$_sc_state_dir/runs/$_sc_repo_key"
elif [ -z "$_sc_tree" ]; then
  _sc_detach_why="this checkout has no commit, so there is no tree a result could be counted against"
elif [ -z "$_sc_key" ]; then
  _sc_detach_why="the files that differ from the commit could not be listed, so nothing says what a run read and no later push could count its result"
  _sc_detach_fix="To see why the listing fails, run:
    bash $REPO_FILES --changed $_sc_checkout"
elif [ -z "$_sc_have_lock" ]; then
  _sc_detach_why="$_sc_lock_lib_missing could not be loaded, and without it two pushes could each start a copy"
  _sc_detach_fix="Reinstall the hooks with claude-sync pull."
else
  _sc_detach_why="the folder for runs left going, $_sc_state_dir/runs/$_sc_repo_key, could not be made"
fi
mkdir -p "$_sc_runs" 2>/dev/null
# Six hours: far past any scanner here (the slowest whole suite it ran, test-run-all-tests.sh at
# about 7 minutes under load, has been out of its selection since #1997; see the premise at the
# top), so a run older than this is one nobody is coming back for. A setting, not a measurement.
_sc_run_stale="${SCANNERS_RUN_STALE_SECONDS:-21600}"
# Zero however written is the default, never "stale at once" (lib/whole-number.sh, claude-config#1948).
_sc_run_stale="$(whole_above_zero "$_sc_run_stale")" || _sc_run_stale=21600
# The poll delay for the wait on the suite lock further down, _sc_sleep, is set beside the turn near
# the top (claude-config#3536), which polls with it too.

# The run's own script: it runs the suite with its output in the run's folder, then records how long
# it took and, last, its exit code, written whole by a rename so a reader never sees half of one.
# A run that only refused on the suite lock (exit 5 with the suite's refusal line, the test
# _sc_lock_refused makes below) scanned nothing, so its seconds are not recorded as the scanner's
# time (claude-config#2033): written over the last real duration, they made a refusal for time
# quote "its last run took 2s" on 2026-11-01 for a scan that takes 12 to 18.
# The run's folder is its first argument, so the folder shows in the process listing, which is how a
# recorded process id is told from a recycled one before anything is sent to it (L1011).
_SC_RUN='rd=$1; s=$2; sec=$3; slots=$4; last=$5; t0=$(date +%s); if [ -n "$sec" ]; then HOOK_TESTS_SLOTS="$slots" SECTION_ONLY="$sec" bash "$s" > "$rd/out" 2>&1 < /dev/null; else HOOK_TESTS_SLOTS="$slots" bash "$s" > "$rd/out" 2>&1 < /dev/null; fi; rc=$?; if [ "$rc" = 5 ] && grep -q "^test suite: another run is already going" "$rd/out" 2>/dev/null; then :; else printf "%s" $(( $(date +%s) - t0 )) > "$last.$$" && mv -f "$last.$$" "$last"; fi; printf "%s" "$rc" > "$rd/rc.$$" && mv -f "$rd/rc.$$" "$rd/rc"'
# Starts it in a session of its own and records its process id BEFORE returning, so a push that
# looks at this run a moment later always finds the id. The fork's child is never a process group
# leader, so setsid cannot refuse it. perl's setsid rather than the setsid command, which macOS does
# not have: one route, run by the suite on both systems, rather than two each tested on only one.
_SC_LAUNCHER='use POSIX (); my ($run, $rd, @rest) = @ARGV; my $pid = fork(); exit 127 unless defined $pid;
if ($pid == 0) { POSIX::setsid(); open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null"); open(STDERR, ">", "/dev/null");
  exec("bash", "-c", $run, "scanners-before-push-run", $rd, @rest); exit 127; }
open(my $fh, ">", "$rd/pid.tmp") or exit 1; print $fh $pid; close $fh; rename("$rd/pid.tmp", "$rd/pid") or exit 1; exit 0;'

_sc_rd(){   # $1 = run index -> the folder its run writes to
  cat "$_sc_work/$1.dir" 2>/dev/null
}
_sc_slot(){   # $1 = run index -> the digest naming its suite and section
  shasum -a 256 < "$_sc_work/$1.what" 2>/dev/null | awk '{print substr($1, 1, 20)}'
}
# WHETHER A RECORDED PROCESS IS STILL THIS RUN. The process id alone is not enough, because an id
# is reused once its process has gone, so the process's command line must name the run's folder.
#
# Except in the first moments of a run (PR #1897). The id is published the instant the run's
# process is forked, and for an instant after that, while the process is inside execve becoming the
# run, Linux shows its command line as EMPTY. A push looking in that instant judged a live run gone
# and started a second copy of it: two pushes of one tree at once did so on Linux CI on 2026-10-29,
# never on this Mac. So a run started within the last minute counts as itself whenever its process
# is running, by the one rule every such check shares, recorded_pid_young in lib/recorded-pid.sh
# (claude-config#1909), read against the start time the run recorded.
_sc_run_alive(){   # $1 = a run's folder -> 0 when the process it recorded is running and is that run
  local p
  p="$(cat "$1/pid" 2>/dev/null)"
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$p" 2>/dev/null || return 1
  case "$(ps -ww -o command= -p "$p" 2>/dev/null)" in *" $1 "*|*" $1") return 0 ;; esac
  recorded_pid_young "$p" "$(cat "$1/started" 2>/dev/null)"
}
# How long ago a run started, from the time it RECORDED in its `started` file, never the file's
# modification time, which anything touching the folder moves. Nothing when it cannot be read.
_sc_run_age(){   # $1 = a run's folder
  local s
  s="$(cat "$1/started" 2>/dev/null)"
  case "$s" in ''|*[!0-9]*) return 0 ;; esac
  printf '%s' "$(( $(date +%s) - s ))"
}
# Stops a run's whole process group, once it is shown to be that run. Only the GROUP is signalled,
# never the bare id: the run leads a group of its own, and a process that merely inherited the id
# without leading a group is then never touched (L1011).
_sc_run_stop(){   # $1 = a run's folder
  local p
  _sc_run_alive "$1" || return 0
  p="$(cat "$1/pid" 2>/dev/null)"
  kill -KILL -- "-$p" 2>/dev/null
  return 0
}
# EVERY SCANNER THIS GATE STARTS HAS A RUN KEY (claude-config#4809). A run with a key for what it
# reads is kept in the state folder under that key, where the next push finds it. A run without one
# is this gate run's own to stop, at the budget or at the hard stop, and a gate killed outright stops
# neither: its timer ends its run, but each scanner leads a session of its own and went on, beside
# every later push's scanners, adding to the load that had the gate killed. So each one is recorded
# in the state folder too, under a run key naming this gate run: its pid and start time, then each
# run's folder, written before that run starts so a kill between the two leaves none unrecorded. The
# record goes on the way out with the work folder (the EXIT trap), and the next push stops the runs
# under the record of a gate run that has gone (_sc_reap_unkeyed) before it starts any of its own.
_sc_unkeyed_dir="$_sc_state_dir/unkeyed"
_sc_unkeyed_rec=""
_sc_reaped_note=""
_sc_unrecorded=0
# A run that could not be recorded is still started, since a missing record must not refuse the
# push, and every way out that speaks says so (_sc_keyless_said).
_sc_unkeyed_note(){   # $1 = the folder of a run without a key, before the run is started
  local startc=""
  if [ -z "$_sc_unkeyed_rec" ]; then
    mkdir -p "$_sc_unkeyed_dir" 2>/dev/null
    # The start in merge-turn.sh's fixed form, which turn_alive reads back. Without that library a
    # record names the pid alone, and turn_alive then judges it by the pid.
    command -v turn_proc_start >/dev/null 2>&1 && startc="$(turn_proc_start "$$" c)"
    if printf 'owner %s\nstartc %s\n' "$$" "$startc" > "$_sc_unkeyed_dir/$$.${_sc_work##*/}" 2>/dev/null; then
      _sc_unkeyed_rec="$_sc_unkeyed_dir/$$.${_sc_work##*/}"
    fi
  fi
  if [ -z "$_sc_unkeyed_rec" ] || ! printf 'run %s\n' "$1" >> "$_sc_unkeyed_rec" 2>/dev/null; then
    _sc_unrecorded=$(( _sc_unrecorded + 1 ))
    _sc_keyless_tell
  fi
  return 0
}
# What this run says about the runs without a key it stopped or could not record, on every way out
# that speaks. Kept in the supervisor's folder too, where its refusal at the hard stop reads it.
_sc_keyless_said(){
  [ -z "$_sc_reaped_note" ] || printf '%s\n' "$_sc_reaped_note"
  [ "$_sc_unrecorded" -eq 0 ] || printf 'scanners-before-push: %s scanner run(s) without a key could not be recorded in %s, so a gate killed before it stopped them would leave them running, and no later push would stop them (claude-config#4809).\n' "$_sc_unrecorded" "$_sc_unkeyed_dir"
  return 0
}
_sc_keyless_tell(){
  [ -n "${_sc_work_parent:-}" ] || return 0
  _sc_keyless_said > "$_sc_work_parent/keyless-said" 2>/dev/null
  return 0
}
_sc_keyless_block(){   # the same as a paragraph of a refusal, or nothing
  local s
  s="$(_sc_keyless_said)"
  [ -n "$s" ] || return 0
  printf '%s\n\n' "$s"
}
# A gate run is judged gone only on evidence (turn_alive: no such process, or its pid now running
# with another start time), so the runs of a gate still going are never touched. Each run is stopped
# by its recorded pid's group, and only while that pid is still the run (_sc_run_stop); one that has
# written its exit code has finished, and its pid may be another process's, so it is left. Without
# merge-turn.sh nothing can judge a gate run gone, so nothing is stopped and every record is kept.
_sc_reap_unkeyed(){
  local rec key val owner startc runs rd n=0
  command -v turn_alive >/dev/null 2>&1 || return 0
  for rec in "$_sc_unkeyed_dir"/*; do
    [ -f "$rec" ] || continue
    [ "$rec" = "$_sc_unkeyed_rec" ] && continue
    owner=""; startc=""; runs=""
    while read -r key val; do
      case "$key" in
        owner) owner="$val" ;;
        startc) startc="$val" ;;
        run) runs="$runs$val"$'\n' ;;
      esac
    done < "$rec"
    case "$owner" in ''|*[!0-9]*) continue ;; esac
    turn_alive "$owner" "" "$startc" && continue
    while IFS= read -r rd; do
      [ -n "$rd" ] || continue
      [ -f "$rd/rc" ] && continue
      _sc_run_alive "$rd" || continue
      _sc_run_stop "$rd"
      n=$(( n + 1 ))
    done <<RUNS
$runs
RUNS
    rm -f "$rec"
  done
  if [ "$n" -gt 0 ]; then
    _sc_reaped_note="scanners-before-push: stopped $n scanner(s) an earlier push had started without a key and left running when it was killed, before starting this push's own (claude-config#4809)."
    _sc_keyless_tell
  fi
  return 0
}
_sc_age(){   # $1 = a file -> its age in whole seconds, or nothing when it cannot be read
  perl -e 'my @s = stat(shift) or exit 1; print time - $s[9]' "$1" 2>/dev/null
}

# ONE PUSH AT A TIME DECIDES ABOUT A SCANNER'S RUNS (assume it runs twice). Two pushes of one input
# at once would each find no run and each start one. The lock is take_pid_lock (lib/pid-lock.sh, the
# one claude-sync takes): taken in one atomic step that never leaves it without its holder's id, and
# a dead holder's lock is taken over under a lock of its own, so two waiters cannot both take it
# over. It is held only while the runs are looked at and one is started, which is milliseconds, so
# five seconds is a deadline nobody waits out unless something is wrong, and then this push refuses
# rather than starting a second copy.
#
# The deadline can be set by a test (L524), so a suite whose cases each wait it out does not spend
# five seconds on every one. Like the poll delay above it is honored only under the hooks' test
# marker, which no real push carries, so a real push always waits five seconds. And it is honored
# only as one, two, three or four seconds: a shorter wait can only refuse a push sooner, while a
# longer one could carry a push past a lock that five seconds stops it at. The refusals say the
# seconds that were waited.
_sc_pidlock_wait=5
if [ "${HOOK_TESTS_RUNNING:-}" = 1 ]; then
  case "${SCANNERS_PIDLOCK_WAIT_SECONDS:-}" in
    [1-4]) _sc_pidlock_wait="$SCANNERS_PIDLOCK_WAIT_SECONDS" ;;
  esac
fi
_sc_pidlock_waited(){ if [ "$_sc_pidlock_wait" = 1 ]; then printf '1 second'; else printf '%s seconds' "$_sc_pidlock_wait"; fi; }
_sc_lock(){   # $1 = the lock file -> 0 once this push holds it
  take_pid_lock "$1" "$_sc_pidlock_wait"
}
# What a refusal adds when the take failed and no push was seen holding the lock, so that such a
# lock is never said to be another push's (claude-config#3601): what was found, and the step that
# frees it. Nothing when the holder was seen running. Only this gate takes these locks, so the step
# for a holder that could not be read asks whether the process is one. The lock is only read here,
# never removed: which pushes are refused does not depend on these words.
_sc_lock_unread_words(){   # $1 = the lock file, straight after _sc_lock failed on it
  local holder alive=0
  if [ -n "${PID_LOCK_UNREAD:-}" ]; then
    printf '%s To free it, %s' \
      "$(pid_lock_unread_sentence)" "$(pid_lock_look_step "$PID_LOCK_UNREAD" scanners-before-push.sh "$(pid_lock_remove_words "$1")")"
    return 0
  fi
  # ONE look, the library's: asked as two, a lock its holder let go of between them reads as empty,
  # and the words below would be said of a lock the next push then holds. A missing lock and
  # anything else are not an empty file.
  if pid_lock_is_empty_file "$1"; then
    # lib/pid-lock.sh links the lock from a file that already holds the taker's number, so a push
    # is never between making its lock and writing into it.
    printf 'It is an empty file, which no push leaves there: a push'"'"'s lock holds its process number from the moment it exists. So no push holds it, and nothing takes it over. Remove it with  rm %q' "$1"
    return 0
  fi
  # Anything that is no file is not read for a holder.
  holder=""
  [ ! -f "$1" ] || holder="$(cat "$1" 2>/dev/null || true)"
  case "$holder" in
    ''|*[!0-9]*)
      # The look above does not follow a symbolic link and the read does, so a link with no number
      # behind it is neither an empty file nor a lock anybody was seen holding. No push makes one:
      # lib/pid-lock.sh makes its lock as a file. rm removes a link and never what it points to.
      [ ! -L "$1" ] || printf 'It is a symbolic link with no process number behind it, which no push makes: a push'"'"'s lock is a file that holds its process number. So no push holds it. Removing a link removes the link alone, never what it points to. Remove it with  rm %q' "$1"
      return 0 ;;
  esac
  pid_running "$holder" || alive=$?
  if [ "$alive" -eq 1 ] && [ -d "$1.break" ]; then
    printf 'Process %s, which it names, has gone, and its lock could not be taken over while %s.break is there. A takeover holds that folder for a moment only, and a push stopped in the middle of one leaves it behind. If the next push says this again, remove that folder with  rmdir %q.break' \
      "$holder" "$1" "$1"
  fi
  return 0
}

# Starts the run for an index, in its folder, and waits on it. Called with the slot's lock held.
_sc_launch(){        # $1 = run index   $2 = the runs in flight at once
  local s sec rd
  s="$(sed -n 1p "$_sc_work/$1.what")"; sec="$(sed -n 2p "$_sc_work/$1.what")"
  rd="$(cat "$_sc_work/$1.dir")"
  rm -rf "$rd"; mkdir -p "$rd" 2>/dev/null
  cp "$_sc_work/$1.what" "$rd/what" 2>/dev/null
  printf '%s' "$_sc_key" > "$rd/input"
  printf '%s' "$_sc_checkout" > "$rd/checkout"
  date +%s > "$rd/started"
  [ -n "$_sc_detach" ] || _sc_unkeyed_note "$rd"
  perl -e "$_SC_LAUNCHER" "$_SC_RUN" "$rd" "$s" "$sec" "$2" "$(cat "$_sc_work/$1.last")" </dev/null >/dev/null 2>&1
  _sc_watch "$1"
}
# Waits on a run, whether this push started it or an earlier one did: a small watcher, a child of
# this hook, that ends when the run has written its exit code or is gone. The run itself is never a
# child of this hook, so the watcher is what is waited on and, at the budget, what is stopped. Its
# output is closed, so it holds nothing open either (L235). It looks five times a second.
#
# Safe as it is although a watcher can end at any moment (#1989, L1035): from the first launch to the
# wait in _sc_wait_bounded this hook writes only into files, never its own stdout or stderr, and that
# wait reaps every watcher, a stopped one included, before the verdict is written.
_sc_watch(){   # $1 = run index
  local rd
  rd="$(cat "$_sc_work/$1.dir")"
  perl -e 'my ($p, $f) = @ARGV; while (! -e $f && $p =~ /^\d+$/ && kill(0, $p)) { select(undef, undef, undef, 0.2) } exit 0' \
    "$(cat "$rd/pid" 2>/dev/null)" "$rd/rc" </dev/null >/dev/null 2>&1 &
  # Kept so the runs of this round, and only they, can be waited on and stopped (#1881).
  _sc_inflight="$_sc_inflight $!"
  _sc_inflight_idx="$_sc_inflight_idx $1"
}

# A run that refused because another suite run held the machine wide lock never ran (#642), so its
# exit code is no verdict and it is started again rather than counted.
_sc_lock_refused(){   # $1 = run index -> 0 when that run refused because another run held the lock
  local rd
  rd="$(cat "$_sc_work/$1.dir" 2>/dev/null)"
  [ "$(cat "$rd/rc" 2>/dev/null)" = "5" ] || return 1
  grep -q '^test suite: another run is already going' "$rd/out" 2>/dev/null
}

# Decides, for one index, whether its scanner is started, waited on where an earlier push left it,
# or already has a verdict for this input, and clears away its runs nobody will come back for.
_sc_claim(){   # $1 = run index   $2 = the runs in flight at once
  local slot rd other lock
  slot="$(_sc_slot "$1")"
  printf '%s' "$_sc_runs/$slot-last" > "$_sc_work/$1.last"
  if [ -z "$_sc_detach" ]; then
    printf '%s' "$_sc_runs/$1" > "$_sc_work/$1.dir"
    _sc_launch "$1" "$2"
    return 0
  fi
  rd="$_sc_runs/$slot.$_sc_key"
  printf '%s' "$rd" > "$_sc_work/$1.dir"
  lock="$_sc_runs/$slot-pidlock"
  if ! _sc_lock "$lock"; then
    # Another push is deciding about this very scanner right now, or the lock could not be taken
    # for another reason. Nothing is started, so there is never a second copy, and the scanner is
    # reported as not finished, which refuses this push. The mark holds what to say when no push
    # was seen holding the lock.
    _sc_lock_unread_words "$lock" > "$_sc_work/$1.busy"
    return 0
  fi
  for other in "$_sc_runs/$slot".*; do
    [ -d "$other" ] || continue
    [ "$other" = "$rd" ] && continue
    if [ "$(cat "$other/checkout" 2>/dev/null)" = "$_sc_checkout" ] \
       || [ "$(_sc_run_age "$other")" -gt "$_sc_run_stale" ] 2>/dev/null \
       || { [ -f "$other/rc" ] && [ "$(_sc_age "$other/rc")" -gt "$_sc_run_stale" ] 2>/dev/null; }; then
      _sc_run_stop "$other"
      rm -rf "$other"
    fi
  done
  if [ -f "$rd/rc" ] && ! _sc_lock_refused "$1"; then
    # Finished, after the push that started it had gone: its verdict is read back below like any
    # other run's, and it is not run again to find that out.
    : > "$_sc_work/$1.bg"
  elif [ ! -f "$rd/rc" ] && _sc_run_alive "$rd"; then
    : > "$_sc_work/$1.bg"
    _sc_watch "$1"
  else
    _sc_launch "$1" "$2"
  fi
  rm -f "$lock"
  return 0
}
# Starts an index again after it refused on the suite lock, under its slot's lock like any start.
# The refusal's line naming who holds the lock is kept first, because the start clears the run's
# folder, and a retry still in flight when the budget runs out is reported with it as waiting on
# the lock, never as a scanner too slow for the budget (claude-config#2033).
_sc_relaunch(){   # $1 = run index   $2 = the runs in flight at once
  local lock
  grep -m1 '^test suite: another run is already going' "$(_sc_rd "$1")/out" > "$_sc_work/$1.lockline" 2>/dev/null \
    || : > "$_sc_work/$1.lockline"
  if [ -z "$_sc_detach" ]; then _sc_launch "$1" "$2"; return 0; fi
  lock="$_sc_runs/$(_sc_slot "$1")-pidlock"
  _sc_lock "$lock" || { _sc_lock_unread_words "$lock" > "$_sc_work/$1.busy"; return 0; }
  _sc_launch "$1" "$2"
  rm -f "$lock"
}

# THE GATE'S OWN BUDGET (claude-config#1881). On 2026-10-28 this gate was killed at its declared 180
# second timeout on three of three cold readings at a load average of about 145 on 12 cores, against
# 25 seconds at normal load on 2026-10-13. Claude Code's hooks documentation says a PreToolUse hook
# killed at its timeout "doesn't block the tool call", and a headless probe the same day measured
# it on Claude Code 2.1.312: a hook that slept past a 3 second timeout, and would then have refused,
# let the guarded command run. So a push under load went out with nothing scanned, and nothing said
# so. This is a security gate, so it must never pass a push it did not scan.
#
# So the gate stops ITSELF first, at a budget below the declared timeout, stops waiting, and refuses
# the push saying its scanners have not finished. Those still running are left running in the
# background (above, where runs are started) and counted by the next push of the same input. 600
# seconds by default (see _sc_budget_default); the suite fails if this default ever reaches
# the declared timeout. The registration also carries onFailure "block", so a gate that overruns
# even its own budget is a blocked push, never a passed one; but Claude Code then says only "timed
# out", which on 2026-11-20 is all four refused pushes said. So this budget bounds the WAIT, and the
# hard stop near the top bounds everything else (claude-config#3357).
#
# A scanner that FINISHED and passed inside the budget is remembered as usual, so a retry runs only
# the ones that did not finish rather than starting again from nothing.
#
# The wait on the budget is a signal from a watchdog rather than a poll, so a push whose scanners
# finish in two seconds waits about two seconds, not until the budget (L290); each run's own watcher
# looks five times a second. The watchdog is one perl process with its output closed, so nothing it
# leaves can hold this hook's output open after it exits (L235).
#
# The budget itself, _sc_budget, is read near the top, beside the hard stop over the whole run that
# it sits inside (claude-config#3357), because the stop has to be set before any of the steps above.
# _sc_budget_spent, and the way a test ends the budget sooner, are written beside the turn near the
# top (claude-config#3536), because the wait for the turn is spent out of the same budget.
_sc_budget_ended(){   # at the budget: says so, and stops waiting on this round's runs
  local given
  _sc_out_of_time=1
  # A budget ended sooner is reported as the time it really gave, so no message claims more (L11).
  if [ -n "$_sc_budget_ends_when" ]; then
    given=$(( $(date +%s) - _sc_t0 ))
    [ "$given" -lt "$_sc_budget" ] && _sc_budget="$given"
  fi
  _sc_stop_inflight
}
_sc_inflight=""
_sc_inflight_idx=""
_sc_out_of_time=""
_sc_stop_inflight(){   # at the budget: stops waiting on this round's runs
  local p i
  # Only the WATCHERS are stopped, with a kill that cannot be caught (#1889), and never with a walk
  # of their children: the runs are not their children, and a run left going is the point.
  for p in $_sc_inflight; do kill -9 "$p" 2>/dev/null; done
  # Without a key a run's verdict could never be matched later, so it is stopped, its whole process
  # group, as #1889 did.
  if [ -z "$_sc_detach" ]; then
    for i in $_sc_inflight_idx; do _sc_run_stop "$(cat "$_sc_work/$i.dir" 2>/dev/null)"; done
  fi
}
_sc_wait_bounded(){    # waits for this round's runs until the budget runs out, then stops waiting (the runs go on, unless there is no key)
  local left watchdog
  # Nothing launched this round (every scanner skipped): a bare `wait` with no process ids would
  # wait for every child, the watchdog included, so there is nothing to wait for and it returns.
  case "$_sc_inflight" in *[![:space:]]*) ;; *) return 0 ;; esac
  # Which scanners it is waiting on, for the hard stop to name (claude-config#3357), read with
  # builtins from each run's own description.
  local i s sec names=""
  for i in $_sc_inflight_idx; do
    { IFS= read -r s; IFS= read -r sec; } < "$_sc_work/$i.what" 2>/dev/null || continue
    names="${names:+$names, }${s##*/}${sec:+ (section $sec)}"
  done
  _sc_phase "waiting on these scanners: ${names:-none it could name}"
  left=$(( _sc_t0 + _sc_budget - $(date +%s) ))
  if [ "$left" -le 0 ] || _sc_budget_spent; then
    _sc_budget_ended
  else
    trap '_sc_budget_ended' USR1
    # Safe as it is (#1989): nothing is written until it has been killed and waited for below.
    if [ -z "$_sc_budget_ends_when" ]; then
      perl -e 'sleep shift; kill "USR1", shift' "$left" "$$" </dev/null >/dev/null 2>&1 &
    else
      # Ends at the budget, or sooner once the named file exists and the floor has passed (#2206).
      perl -e 'my ($left, $pid, $file, $floor) = @ARGV; my $end = time + $left; $floor = $left if $floor > $left; sleep $floor if $floor > 0;
        while (time < $end && ! -e $file) { select(undef, undef, undef, 0.1) } kill "USR1", $pid' \
        "$left" "$$" "$_sc_budget_ends_when" "$(( _sc_t0 + _sc_budget_not_before - $(date +%s) ))" </dev/null >/dev/null 2>&1 &
    fi
    watchdog=$!
    # A wait interrupted by the watchdog's signal returns at once, after the trap has stopped the
    # runs, so it is waited again to reap them.
    wait $_sc_inflight 2>/dev/null
    [ -n "$_sc_out_of_time" ] && wait $_sc_inflight 2>/dev/null
    # KILL, never a plain kill (claude-config#1889). When the scanners finish quickly this runs a
    # moment after the watchdog was started, and a plain kill arriving before the watchdog has
    # finished becoming perl is caught by the handler this script's EXIT trap installs and is lost
    # at the exec (L240). Measured 2026-10-29 with a bare loop of this shape: 1 in 40 starts under
    # bash 3.2 and 2 in 80 under bash 5.3 outlived it, and on Linux CI it left a gate waiting here
    # for the watchdog to sleep out the whole budget, a push that took 150 seconds and passed. A
    # KILL cannot be caught or ignored, so the wait below always returns.
    kill -9 "$watchdog" 2>/dev/null
    wait "$watchdog" 2>/dev/null
    trap - USR1
  fi
  wait $_sc_inflight 2>/dev/null
  _sc_inflight=""
  _sc_inflight_idx=""
}

while IFS= read -r s; do
  [ -n "$s" ] || continue
  if _sc_by_section "$s"; then
    sections="$(scanning_sections "$s")"
    [ -n "$sections" ] || continue
    while IFS= read -r sec; do
      [ -n "$sec" ] || continue
      start_one "$s" "$sec"
    done <<SECTIONS
$sections
SECTIONS
  else
    start_one "$s" ""
  fi
done <<EOF
$scanners
EOF
# The walkers, whole, when this push adds or changes a test suite (claude-config#3183). None of them
# runs section wise: a section is picked by a globbed listing, which a walker does not have.
_sc_walkers_run=0
if [ -n "$_sc_new_suites" ] && [ -n "$walkers" ]; then
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    # Counted only when queued: one that already passed on this key is skipped, and a line saying
    # the walkers were included must not count a walker that never ran.
    _sc_n_before=$_sc_n
    start_one "$s" ""
    [ "$_sc_n" -gt "$_sc_n_before" ] && _sc_walkers_run=$(( _sc_walkers_run + 1 ))
  done <<EOF
$walkers
EOF
fi

_sc_phase "stopping any scanners an earlier push started without a key and left running when it was killed"
_sc_reap_unkeyed
_sc_phase "deciding about each scanner's run, which waits up to 5 seconds for each scanner another push is deciding about at the same moment"
_sc_i=1
while [ "$_sc_i" -le "$_sc_n" ]; do
  _sc_claim "$_sc_i" "$_sc_n"
  _sc_i=$(( _sc_i + 1 ))
done
# Its standard error is closed because bash reports every run it reaps after a kill ("Killed: 9",
# with the subshell's source line) on the shell's own standard error, which is this hook's refusal
# text. What was stopped is said in the refusal instead, in words (#1881).
_sc_wait_bounded 2>/dev/null

# A SCANNER THAT NEVER RAN BECAUSE ANOTHER SUITE RUN HELD ITS LOCK (claude-config#642). The sync
# suite takes a machine wide lock and refuses, exit 5, with "test suite: another run is already
# going", when another run holds it. Twice on 2026-10-04 that refusal read here as "a scanner that
# reads the WHOLE repository fails" with an empty detail; each time the section passed 71/0 alone a
# minute later. A refusal is not a verdict, so it is neither a failure nor a pass: the gate holds
# its place and tries again on a poll, to a named deadline (L1012), and if the lock is still held
# then it blocks saying THAT, with the remedy, rather than accusing the scanner (L11).
#
# The deadline is counted in ATTEMPTS, so an injected sleep (SCANNERS_SLEEP, for the tests) cannot
# turn it into a spin (L524, L704). 90 seconds by default, a setting: the bound that matters is the
# gate's own budget, 600 seconds (see _sc_budget_default) (#1881), which the wait is spent out of and stops at, and a run
# of every scanner was measured at 15 to 18 seconds on 2026-09-21, so a wait of 90 plus a rerun fits
# inside it on a quiet machine. On a busy one the budget, not this wait, decides, and a rerun it
# cuts short is refused as out of time.
_sc_lock_wait="${SCANNERS_LOCK_WAIT_SECONDS:-90}"
case "$_sc_lock_wait" in ''|*[!0-9]*) _sc_lock_wait=90 ;; esac
_sc_lock_poll="${SCANNERS_LOCK_POLL_SECONDS:-5}"
_sc_lock_poll="$(whole_above_zero "$_sc_lock_poll")" || _sc_lock_poll=5
_sc_locked_list(){   # prints the indexes of runs that refused on the lock
  local i=1
  while [ "$i" -le "$_sc_n" ]; do
    _sc_lock_refused "$i" && printf '%s\n' "$i"
    i=$(( i + 1 ))
  done
}
_sc_tries_left=$(( _sc_lock_wait / _sc_lock_poll ))
_sc_locked="$(_sc_locked_list)"
# The lock wait is spent out of the gate's budget too (#1881): it stops trying once the budget is
# gone, and a run still refused then is reported as held on the lock, below.
while [ -n "$_sc_locked" ] && [ "$_sc_tries_left" -gt 0 ] && [ -z "$_sc_out_of_time" ] \
      && ! _sc_budget_spent; do
  _sc_phase "waiting to start again the scanners another suite run held the lock from"
  "$_sc_sleep" "$_sc_lock_poll"
  _sc_tries_left=$(( _sc_tries_left - 1 ))
  # Only the refused runs go again, so they are the runs in flight at once this time.
  _sc_relaunch_n="$(printf '%s\n' "$_sc_locked" | grep -c . || true)"
  while IFS= read -r _sc_i; do
    [ -n "$_sc_i" ] || continue
    _sc_relaunch "$_sc_i" "$_sc_relaunch_n"
  done <<LOCKED
$_sc_locked
LOCKED
  _sc_wait_bounded 2>/dev/null
  _sc_locked="$(_sc_locked_list)"
done
# A RETRY STILL IN FLIGHT WHEN THE BUDGET RAN OUT is a scanner waiting its turn on the lock, and is
# said as one (claude-config#2033, L11). It was reported with the scanners that did not finish in
# the budget, "running for 1s", so on 2026-11-01 seven refusals at load averages of 21 to 95 read as
# a scanner too slow for the budget, and the fix was first aimed at the budget. Whether that last
# try would have got the lock is not known, and the refusal says so rather than guessing.
#
# A RETRY STILL IN FLIGHT AT THE BUDGET is judged HERE, as the budget ends, and refuses the push
# whatever it reports afterwards: a pass landing a moment later is not counted, so this can never
# let through a push it would have refused at the budget (#3541).
#
# A LOCK REFUSAL LANDING AFTER THAT is said as one, in the read back below (claude-config#3541). The
# lock refusals were once all listed here, in a pass of their own, and every exit code was then read
# again in the read back, so a first try still starting when the budget ran out, whose refusal
# landed between the two, was read by the second as a failing scanner, "it exited 5 with no FAIL
# line", over the refusal line itself (2 of 8 tries of the suite's case in a load window on
# 2026-11-25). The read back now sorts a refusal on the lock (exit 5 and the suite's refusal line,
# the same test as _sc_lock_refused) from its one read of that run's exit code, and every other run
# exactly as before. Both ways refuse the push; only the reason given moves.
#
# The refusal for the lock is said once every run has been read, and it says beside it what FAILED,
# what measured nothing and what did not finish (#3541): said alone, the reader retried for the lock
# only to be refused next time for a failure this push already knew of.
_sc_lock_inflight=""
if [ -n "$_sc_out_of_time" ]; then
  _sc_i=1
  while [ "$_sc_i" -le "$_sc_n" ]; do
    if [ -f "$_sc_work/$_sc_i.lockline" ] && [ ! -f "$(_sc_rd "$_sc_i")/rc" ]; then
      _sc_lock_inflight="$_sc_lock_inflight$_sc_i"$'\n'
      : > "$_sc_work/$_sc_i.inflight"
    fi
    _sc_i=$(( _sc_i + 1 ))
  done
fi
_sc_lock_refusal(){   # at the read back, once every run is sorted: refuses the push when a run never got the lock
  [ -n "$_sc_locked" ] || [ -n "$_sc_lock_inflight" ] || return 0
  {
    echo "PUSH BLOCKED: a whole tree scanner could not run, because another test run is going."
    echo ""
    echo "These never ran, so they neither passed nor failed: each refused to start while another"
    if [ -n "$_sc_out_of_time" ]; then
      # Not "tried again": a first try whose refusal came after the budget never was (#3541, L11).
      echo "suite run held its lock, and had not got it when this gate's own budget of ${_sc_budget}s ran out:"
    else
      echo "suite run held its lock, and the lock was still held after waiting for it (up to ${_sc_lock_wait}s,"
      echo "inside this gate's own budget of ${_sc_budget}s):"
    fi
    while IFS= read -r _sc_i; do
      [ -n "$_sc_i" ] || continue
      printf '    %s\n' "$(head -2 "$_sc_work/$_sc_i.what" 2>/dev/null | tr '\n' ' ')"
      grep -m1 '^test suite: another run is already going' "$(_sc_rd "$_sc_i")/out" 2>/dev/null | sed 's/^/      /'
    done <<LOCKED
$_sc_locked
LOCKED
    while IFS= read -r _sc_i; do
      [ -n "$_sc_i" ] || continue
      printf '    %s\n' "$(head -2 "$_sc_work/$_sc_i.what" 2>/dev/null | tr '\n' ' ')"
      sed 's/^/      /' "$_sc_work/$_sc_i.lockline" 2>/dev/null
      _sc_for="$(_sc_run_age "$(_sc_rd "$_sc_i")")"
      case "$_sc_for" in ''|*[!0-9]*) _sc_for="" ;; *) _sc_for=" ${_sc_for}s ago" ;; esac
      echo "      Its latest try started${_sc_for}, after that refusal, and had not finished when the budget ran out,"
      echo "      so whether it got the lock this time is not known."
    done <<INFLIGHT
$_sc_lock_inflight
INFLIGHT
    # What else this push already knows, so a retry for the lock is not the first anyone hears of it.
    if [ -n "$failed" ]; then
      echo ""
      echo "Beside them, these scanners ran and FAILED, which waiting for the lock will not change:"
      printf '%s' "$failed"
    fi
    if [ -n "$unmeasured" ]; then
      echo ""
      echo "Beside them, these scanners ran and measured nothing, each saying why:"
      printf '%s' "$unmeasured"
    fi
    if [ -n "$unfinished" ]; then
      echo ""
      echo "Beside them, these scanners had not finished when this gate's own budget of ${_sc_budget}s ran out:"
      printf '%s' "$unfinished"
      if [ -n "$unfinished_cmds" ]; then
        echo "  Each can be run directly:"
        printf '%s' "$unfinished_cmds"
      fi
    fi
    echo ""
    echo "Retry the push when that run finishes. The line above names the process holding the lock"
    echo "and, when it is an orphan of a run that was killed, the command that ends it."
    echo ""
    _sc_keyless_block
    echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    echo "Explain to the user first why skipping is legitimate. Never override silently."
  } >&2
  exit 2
}

# Read every result back. A run whose exit code was never written did not finish saying anything,
# and that is not a pass: it is a scanner whose verdict is missing, which must not read as a clean
# one (L98).
#
# A scanner that RAN but could not read what it judges says so in one agreed line, `SUITE-UNMEASURED
# <what, and why>`, and exits non zero with no FAIL line (claude-config#1146). On 2026-10-13 the
# secret scan could not copy the tree it scans, because a file was listed and gone before tar reached
# it, and this gate blocked with "a scanner that reads the WHOLE repository fails" over a count of
# "(0 files)": a secret scan accusing a push of nothing it had looked at. Such a run measured
# nothing, so it is neither a pass, which would publish an unscanned tree, nor a failure of the code
# (L11, L411). It is held apart and said as a fault in this gate's own run, with the scanner's reason.
# A FAIL line outranks it: a scanner that found something is judged by what it found.
#
# The same holds for a scanner STOPPED AT ITS DEADLINE on a machine busier than its cores
# (claude-config#1333). lib/suite-deadline.sh says so in its own agreed line,
# `SUITE-DEADLINE-UNMEASURED <why>`, and exits 124 with no FAIL line (#1330). Matched on the first
# marker alone, such a scanner blocked under "exited 124 with no FAIL line", a failure heading over
# a run that judged nothing (L11, L683). Both markers are read here, each reason given without its
# marker, and a deadline stop adds the remedy for load, since retrying at once on the same busy
# machine is likely to stop it again. The push is held either way: nothing was scanned.
failed=""
unmeasured=""
unmeasured_load=""
# Runs stopped at, or left running past, the gate's own budget (#1881): no verdict, so neither a
# pass nor a failure. A run left running is named with where its output goes; one that was stopped
# (no key, so nothing could be left running) with the command that runs it directly.
unfinished=""
unfinished_cmds=""
ran=0
# Of those that ran, how many finished in the background after an earlier push had gone, said in
# the summary so a verdict this push did not watch being made is never passed off as one it did.
_sc_bg_done=0
# The runs that refused on the suite lock, sorted from the read of each exit code below; the retries
# in flight at the budget were listed above, as the budget ended, and are not read again.
_sc_locked=""
_sc_phase "reading back what the scanners found and writing its verdict, which takes the record's lock and each finished scanner's for up to 5 seconds each"
_sc_i=1
while [ "$_sc_i" -le "$_sc_n" ]; do
  if [ -f "$_sc_work/$_sc_i.inflight" ]; then _sc_i=$(( _sc_i + 1 )); continue; fi
  _sc_what="$(head -2 "$_sc_work/$_sc_i.what" 2>/dev/null | tr '\n' ' ')"
  _sc_rdir="$(_sc_rd "$_sc_i")"
  ran=$(( ran + 1 ))
  _sc_rc_now="$(cat "$_sc_rdir/rc" 2>/dev/null || printf 'missing')"
  # A refusal on the lock, from this same read: never a failing scanner (#3541).
  if [ "$_sc_rc_now" = "5" ] && grep -q '^test suite: another run is already going' "$_sc_rdir/out" 2>/dev/null; then
    _sc_locked="$_sc_locked$_sc_i"$'\n'
    _sc_i=$(( _sc_i + 1 )); continue
  fi
  if [ "$_sc_rc_now" = "0" ] && [ -n "$_sc_key" ]; then
    # Only a PASS is remembered, and it is remembered against the key it passed on.
    _sc_passed_now="$_sc_passed_now$_sc_key $(head -1 "$_sc_work/$_sc_i.what" 2>/dev/null) $(sed -n 2p "$_sc_work/$_sc_i.what" 2>/dev/null)
"
  fi
  [ -f "$_sc_rdir/rc" ] && [ -f "$_sc_work/$_sc_i.bg" ] && _sc_bg_done=$(( _sc_bg_done + 1 ))
  # Not finished: another push held its slot, or the budget ran out while it was still going. A run
  # that is gone without an exit code is not that, it is a missing verdict, below.
  if [ ! -f "$_sc_rdir/rc" ] && { [ -f "$_sc_work/$_sc_i.busy" ] \
       || { [ -n "$_sc_out_of_time" ] && { [ -z "$_sc_detach" ] || _sc_run_alive "$_sc_rdir"; }; }; }; then
    _sc_s="$(sed -n 1p "$_sc_work/$_sc_i.what" 2>/dev/null)"; _sc_sec="$(sed -n 2p "$_sc_work/$_sc_i.what" 2>/dev/null)"
    _sc_label="$_sc_s"
    [ -n "$_sc_sec" ] && _sc_label="$_sc_s, section \"$_sc_sec\""
    if [ -f "$_sc_work/$_sc_i.busy" ]; then
      _sc_lockname="$_sc_runs/$(_sc_slot "$_sc_i")-pidlock"
      if [ -s "$_sc_work/$_sc_i.busy" ]; then
        unfinished="$unfinished    $_sc_label: its lock, $_sc_lockname, was not taken in $(_sc_pidlock_waited) while starting or reading it. $(cat "$_sc_work/$_sc_i.busy")
"
      else
        unfinished="$unfinished    $_sc_label: another push held its lock for $(_sc_pidlock_waited) while starting or reading it; if this repeats, $(pid_lock_remove_words "$_sc_lockname")
"
      fi
    elif [ -n "$_sc_detach" ]; then
      _sc_for="$(_sc_run_age "$_sc_rdir")"
      _sc_last="$(cat "$(cat "$_sc_work/$_sc_i.last" 2>/dev/null)" 2>/dev/null)"
      case "$_sc_last" in
        ''|*[!0-9]*) _sc_last="no earlier run of it is recorded" ;;
        *) _sc_last="its last run took ${_sc_last}s" ;;
      esac
      case "$_sc_for" in ''|*[!0-9]*) _sc_for="for an unknown time" ;; *) _sc_for="for ${_sc_for}s" ;; esac
      unfinished="$unfinished    $_sc_label: running $_sc_for, $_sc_last; output: $_sc_rdir/out
"
    else
      unfinished="$unfinished    $_sc_label
"
      if [ -n "$_sc_sec" ]; then
        unfinished_cmds="${unfinished_cmds}    SECTION_ONLY=\"$_sc_sec\" bash $_sc_s
"
      else
        unfinished_cmds="${unfinished_cmds}    bash $_sc_s
"
      fi
    fi
  elif [ ! -f "$_sc_rdir/rc" ]; then
    failed="$failed=== $_sc_what ===
this scanner never reported an exit code, so its verdict is missing rather than clean
"
  elif [ "$_sc_rc_now" != "0" ]; then
    _sc_fails="$(awk '/^FAIL|^not ok/ { if (n++ < 10) print }' "$_sc_rdir/out" 2>/dev/null)"
    _sc_unm="$(awk '/^SUITE-(DEADLINE-)?UNMEASURED / { if (n++ < 5) { sub(/^SUITE-(DEADLINE-)?UNMEASURED /, ""); print } }' "$_sc_rdir/out" 2>/dev/null)"
    if [ -z "$_sc_fails" ] && [ -n "$_sc_unm" ]; then
      unmeasured="$unmeasured=== $_sc_what ===
$_sc_unm
"
      grep -q '^SUITE-DEADLINE-UNMEASURED ' "$_sc_rdir/out" 2>/dev/null && unmeasured_load=1
    else
      # No FAIL line at all is a failure whose reason is somewhere else in what it printed, so the
      # end of that is shown rather than an empty detail (#642 was found behind one).
      [ -n "$_sc_fails" ] || _sc_fails="it exited $_sc_rc_now with no FAIL line; the end of what it printed:
$(tail -5 "$_sc_rdir/out" 2>/dev/null | sed 's/^/  /')"
      failed="$failed=== $_sc_what ===
$_sc_fails
"
    fi
  fi
  _sc_i=$(( _sc_i + 1 ))
done
# A run that never got the lock refuses the push here, saying so, before anything below writes a
# verdict or a record of passes, as it did when it was judged in a pass of its own.
_sc_lock_refusal

# What passed on this key, written only when nothing failed or went unmeasured, so a run with
# either in it never lets a sibling be skipped on the strength of a push that was blocked.
#
# A run that only RAN OUT OF TIME is the exception, on purpose (#1881): it found nothing and nothing
# in it failed to read, so each scanner that finished passed on exactly this key, and remembering
# those is what lets a retry on a busy machine run only the scanners that did not finish. The ones
# stopped wrote no exit code, so they are never remembered and always run again.
#
# MERGED INTO THE TREE'S FILE, UNDER ITS LOCK (claude-config#1910, see where the record is named).
# Read, joined with this push's passes, written whole to a file beside it and only then renamed over
# it, so the record is never empty or half written at any instant, and a read that fails writes
# nothing rather than a record missing what was there (L5). The lock is take_pid_lock, the one the
# runs above are decided under, held for the milliseconds of the merge. A record that cannot be
# written is said, never passed over: the push is no less scanned, but a retry runs those again.
_sc_record_merge(){   # -> 0 once the tree's file holds every pass it held and this push's
  local old="" tmp="$_sc_passed_file.$$" p age
  if [ -f "$_sc_passed_file" ]; then old="$(cat "$_sc_passed_file" 2>/dev/null)" || return 1; fi
  if ! printf '%s\n%s' "$old" "$_sc_passed_now" | grep . | sort -u > "$tmp" 2>/dev/null \
     || ! mv -f "$tmp" "$_sc_passed_file" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    return 1
  fi
  for p in "$_sc_record_dir"/*.txt; do
    [ -f "$p" ] && [ "$p" != "$_sc_passed_file" ] || continue
    age="$(_sc_age "$p")"
    case "$age" in ''|*[!0-9]*) continue ;; esac
    [ "$age" -gt "$_sc_record_keep" ] && rm -f "$p"
  done
  # The single file per repository kept before #1910, which nothing reads any more.
  rm -f "$_sc_state_dir/$_sc_repo_key.txt" 2>/dev/null
  return 0
}
_sc_record_unwritten=""
if [ -z "$failed" ] && [ -z "$unmeasured" ] && [ -n "$_sc_key" ] && [ -n "$_sc_passed_now" ]; then
  _sc_record_why=""
  # What follows the sentence when the lock was not taken: said after it, so the step that frees
  # the lock is never read as the reason a retry runs the scanners again. It ends the line with no
  # full stop, since it can end on a command to copy, and a full stop there is copied with it.
  _sc_record_step=""
  if [ -z "$_sc_have_pidlock" ]; then
    _sc_record_why="the record is written only under the lock lib/pid-lock.sh gives, and it could not be loaded"
  elif ! mkdir -p "$_sc_record_dir" 2>/dev/null; then
    _sc_record_why="its folder, $_sc_record_dir, could not be made"
  else
    _sc_lock "$_sc_record_dir/pidlock"; _sc_lock_rc=$?
    case "$_sc_lock_rc" in
      0)
        _sc_record_merge || _sc_record_why="$_sc_passed_file could not be read or written"
        rm -f "$_sc_record_dir/pidlock" ;;
      1) _sc_record_step="$(_sc_lock_unread_words "$_sc_record_dir/pidlock")"
         if [ -n "$_sc_record_step" ]; then
           _sc_record_why="its lock, $_sc_record_dir/pidlock, was not taken in $(_sc_pidlock_waited)"
           _sc_record_step=" $_sc_record_step"
         else
           _sc_record_why="another push held its lock for $(_sc_pidlock_waited)"
           _sc_record_step=" If this repeats, $(pid_lock_remove_words "$_sc_record_dir/pidlock")"
         fi ;;
      *) _sc_record_why="its lock could not be taken in $_sc_record_dir" ;;
    esac
  fi
  [ -n "$_sc_record_why" ] \
    && _sc_record_unwritten="The scanners that passed were not remembered, because $_sc_record_why, so a retry runs them again.$_sc_record_step"
  # A push that goes through says it in its systemMessage, before the line saying what it covered
  # (#1931): on stderr alone, which Claude Code discards on exit 0, it reached nobody. A refused one
  # says it in its refusal, below.
fi

# Every run with a verdict has now been read, so its folder goes, and the record above is the one
# place a pass is remembered (L83). A failure is never remembered, so the next push runs it afresh.
# A pass from a push in which another scanner failed or measured nothing is NOT remembered either,
# by the rule above that a blocked push lets no sibling be skipped (#1146), and that holds for a pass
# made in the background too: its folder goes with the rest and the next push runs it again, even
# when that is the slow one. Keeping the folder would be a second record of passes that the rule
# above does not govern. A failure usually means the tree changes before the next push anyway, which
# would stop the run being counted whatever was kept. Only runs still going are left, for the push
# after this one. Taken under the slot's lock, so a push deciding about the same scanner at this
# moment never sees half a folder.
if [ -n "$_sc_detach" ]; then
  _sc_i=1
  while [ "$_sc_i" -le "$_sc_n" ]; do
    _sc_rdir="$(_sc_rd "$_sc_i")"
    if [ -f "$_sc_rdir/rc" ]; then
      _sc_lockdir="$_sc_runs/$(_sc_slot "$_sc_i")-pidlock"
      if _sc_lock "$_sc_lockdir"; then
        rm -rf "$_sc_rdir"
        rm -f "$_sc_lockdir"
      fi
    fi
    _sc_i=$(( _sc_i + 1 ))
  done
fi

# What the unmeasured scanners said, written once, for the block below whichever form it takes.
_sc_unmeasured_note(){
  echo "These scanners ran and measured nothing: each could not read what it judges, or was stopped"
  echo "at its deadline on a machine too busy to judge it, which is a fault in this gate's own run,"
  echo "not a finding about your change. Nothing was found, and nothing was checked either. Each said why:"
  echo ""
  printf '%s' "$unmeasured"
  # Said in both blocks that print this note, so a deadline stop beside a real failure gets it too.
  if [ -n "$unmeasured_load" ]; then
    echo ""
    echo "A scanner was stopped at its deadline while this Mac was busier than its cores, so retry the push when the machine is quieter."
  fi
}

# What the scanners stopped at the budget were, written once, for whichever block is printed (#1881).
# It names the load, because a budget that is ample on a quiet machine is what a busy one runs out
# of, and it claims only what was measured: that these did not finish in the time, not why (L11).
_sc_unfinished_note(){
  local load="load average unknown"
  if . "$HOOK_DIR/lib/load-average.sh" 2>/dev/null && command -v load_average_note >/dev/null 2>&1; then
    load="$(load_average_note)"
  fi
  if [ -n "$_sc_detach" ]; then
    echo "These scanners did not finish in ${_sc_budget} seconds, so they have neither passed nor failed yet."
    echo "They are still running in the background, on their own, reading exactly this tree and these"
    echo "uncommitted files ($load):"
  else
    echo "These scanners did not finish in ${_sc_budget} seconds and were stopped, so they neither passed nor"
    echo "failed ($load):"
  fi
  printf '%s' "$unfinished"
  echo ""
  # Why they could not be left running, from the one place that decided it (#1910).
  if [ -z "$_sc_detach" ]; then
    echo "They were stopped rather than left running, because $_sc_detach_why."
    echo "Until that is fixed a retry stops them at the same point, so a scanner that needs more than"
    echo "${_sc_budget} seconds cannot pass here."
    [ -n "$_sc_detach_fix" ] && printf '%s\n' "$_sc_detach_fix"
    echo ""
  fi
  echo "This gate stops waiting at ${_sc_budget} seconds, inside the timeout its registration declares, so that"
  echo "what it found and what it did not finish is said here rather than lost when Claude Code kills it."
  # Said only as far as the write below the read back did it: passes are kept when there is a key
  # and nothing failed or went unmeasured, and the record could be written (#1910).
  if [ -n "$_sc_record_unwritten" ]; then
    echo "$_sc_record_unwritten"
  elif [ -n "$_sc_detach" ] && [ -z "$failed" ] && [ -z "$unmeasured" ]; then
    echo "Every scanner that did finish and pass is remembered, so a retry does not run those again."
  elif [ -n "$_sc_key" ] && [ -z "$failed" ] && [ -z "$unmeasured" ]; then
    echo "Every scanner that did finish and pass is remembered, so a retry runs only the ones above."
  elif [ -n "$_sc_detach" ]; then
    echo "Nothing that finished in this run is remembered, because another scanner failed or measured"
    echo "nothing, so a retry runs those again."
  elif [ -z "$_sc_key" ]; then
    echo "Nothing that finished could be remembered either, with no key to remember it against, so a"
    echo "retry runs every scanner again."
  else
    echo "Nothing from this run is remembered, because another scanner failed or measured nothing, so a"
    echo "retry runs every scanner again."
  fi
  echo ""
  if [ -n "$_sc_detach" ]; then
    echo "So push again once they finish. A push of this same tree and these uncommitted files counts"
    echo "their result without running them again, and waits up to ${_sc_budget} seconds for any still going;"
    echo "a push of anything else from this checkout stops them and starts again. A push goes through only"
    echo "once every scanner has passed on exactly what it carries."
    return 0
  fi
  echo "A retry passes only if every one finishes inside the budget, so retry when the machine is quieter,"
  echo "or run each one directly to see it through:"
  printf '%s' "$unfinished_cmds"
}

if [ -z "$failed" ] && [ -n "$unmeasured" ]; then
  {
    echo "PUSH BLOCKED: a whole tree scanner measured nothing, so this push was not scanned."
    echo ""
    _sc_unmeasured_note
    echo ""
    if [ -n "$unfinished" ]; then
      _sc_unfinished_note
      echo ""
    fi
    echo "Retry the push. If it says this again, run the scanner directly to see the whole of it:"
    echo "    bash <the suite named above>"
    echo ""
    _sc_keyless_block
    echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    echo "Explain to the user first why skipping is legitimate. Never override silently."
  } >&2
  exit 2
fi

# Out of time with nothing failed and nothing unmeasured: refused, never passed (#1881). Before the
# success branch below, which would otherwise count the stopped runs among those that "passed".
if [ -z "$failed" ] && [ -n "$unfinished" ]; then
  {
    # Time that ran out is said first and apart from a finding (claude-config#4359): a reader who
    # takes this for a failing scanner goes looking for something to fix where nothing failed.
    echo "PUSH BLOCKED: out of time, and not a finding. The whole tree scanners did not finish in ${_sc_budget} seconds,"
    echo "the longest this push waits for them, so this push was not scanned."
    echo ""
    _sc_unfinished_note
    echo ""
    _sc_keyless_block
    echo "OVERRIDE, this one push: SKIP_SCANNERS_CHECK=1 <your original git push command>"
    echo "Explain to the user first why skipping is legitimate. Never override silently."
  } >&2
  exit 2
fi

if [ -z "$failed" ]; then
  # What it covered, once, so the coverage of this gate is visible rather than assumed (L400). As a
  # systemMessage, since on stderr alone Claude Code threw it away on this exit 0 (#1906).
  _sc_bg=""
  if [ "$_sc_bg_done" -gt 0 ]; then
    _sc_bg="$(printf 'scanners-before-push: %s of the scans below finished in the background, on exactly this tree and these uncommitted files, after an earlier push was refused while they ran.' "$_sc_bg_done")"$'\n'
  fi
  if [ "$ran" -eq 0 ] && [ "$_sc_skipped" -gt 0 ]; then
    # Every scanner was skipped, so nothing was scanned at this moment. Said in those words: a line
    # reading "0 scans passed" is what a run that scanned nothing and a clean tree have in common
    # (L98).
    _sc_covered="$(printf 'scanners-before-push: nothing was scanned for this push. All %s whole tree scan(s) had already passed on exactly this tree and these uncommitted files%s.' "$_sc_skipped" "$_sc_floor_note")"
  elif [ "$_sc_skipped" -gt 0 ]; then
    _sc_covered="$(printf 'scanners-before-push: %s whole tree scan(s) passed before this push, run at once, reading %s uncommitted file(s) as well as the committed ones%s. %s more were skipped, having already passed on exactly this tree and these uncommitted files.' "$ran" "${uncommitted_n:-0}" "$_sc_floor_note" "$_sc_skipped")"
  else
    _sc_covered="$(printf 'scanners-before-push: %s whole tree scan(s) passed before this push, run at once, reading %s uncommitted file(s) as well as the committed ones%s.' "$ran" "${uncommitted_n:-0}" "$_sc_floor_note")"
  fi
  # The walkers are counted among them, and said apart, so a push changing a suite shows it ran them.
  [ "$_sc_walkers_run" -gt 0 ] && _sc_covered="$_sc_covered $(printf '%s of those walk the checkout and were included because this push adds or changes a test suite (#3183).' "$_sc_walkers_run")"
  _sc_unremembered=""
  [ -n "$_sc_record_unwritten" ] && _sc_unremembered="scanners-before-push: ${_sc_record_unwritten}"$'\n'
  # The turn at the scan, when there was a wait or a holder passed over, said first (#3536).
  _sc_turn_said_line=""
  [ -n "$_sc_turn_note" ] && _sc_turn_said_line="${_sc_turn_note}"$'\n'
  _sc_turn_said_line="${_sc_turn_said_line}$(_sc_keyless_said)"
  [ -n "$_sc_reaped_note" ] || [ "$_sc_unrecorded" -gt 0 ] && _sc_turn_said_line="${_sc_turn_said_line}"$'\n'
  hook_allow_notice "${_sc_turn_said_line}${_sc_unremembered}${_sc_bg}${_sc_covered}"
fi

{
  echo "PUSH BLOCKED: a scanner that reads the WHOLE repository fails."
  echo ""
  echo "These guards fail over what a change adds anywhere, so the gate that reads"
  echo "the diff cannot see them and CI is otherwise the first place they speak. On"
  echo "2026-09-20 that put two defects on main in one evening and turned the build"
  echo "red twice, both of them caught in seconds by a scanner nobody had run."
  echo ""
  printf '%s' "$failed"
  # Uncommitted files are read too (claude-config#522), and a failure in one is a draft rather than
  # anything this push carries, so the count is said where the verdict is.
  echo "These scans read ${uncommitted_n:-0} uncommitted file(s) as well as the committed ones. A failure"
  echo "in one of those is about a file this push does not carry: commit it fixed, or move it aside."
  echo ""
  if [ -n "$unmeasured" ]; then
    _sc_unmeasured_note
    echo ""
  fi
  if [ -n "$unfinished" ]; then
    _sc_unfinished_note
    echo ""
  fi
  echo "Reproduce any of them directly:"
  echo "    bash <the suite named above>"
  echo ""
  _sc_keyless_block
  echo "OVERRIDE: if this is genuinely a false positive, re-run with:"
  echo "    SKIP_SCANNERS_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical"
  echo "language, why skipping is legitimate here. Never override silently."
} >&2
exit 2
