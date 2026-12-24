#!/usr/bin/env bash
#
# pr-opening-check.sh: before a pull request opens, bring its branch up to date with its base and
# run on that head what would otherwise be found after it opened (claude-config#5136).
#
#   bash ~/.claude/hooks/lib/pr-opening-check.sh [--dir <folder standing on the branch>] [--base <branch>] [--ci-trial]
#   bash ~/.claude/hooks/lib/pr-opening-check.sh verdict --dir <checkout> --sha <commit> [--from <folder>] [--base <branch>] [--branch <branch>]
#   bash ~/.claude/hooks/lib/pr-opening-check.sh count [--repo <owner>/<name>]... [--switch-on <owner>/<name>]
#
# Run it from the folder standing on the branch, or name that folder with --dir, in the background:
# a round takes minutes, longer than one Bash call may run. review-before-pr-gate.sh refuses a
# gh pr create whose head has no pass recorded here.
#
# WHY. A fix pushed after a pull request opened starts every check again. What sent a branch back
# after opening was mostly known the moment it opened: a whole repository check that CI runs and the
# push gate did not, a base that had moved, and the lessons review of the head the merge helper
# makes when it brings the base in. A PreToolUse hook has a minute, and these take several, so the
# work is this command's and the gate reads only its record.
#
# WHAT IT DOES, in order:
#   1. Fetches the base (--base, else the branch's gh-merge-base setting, else origin's default
#      branch, else main) and, where the branch does not hold its tip, merges it in. A merge that
#      conflicts is undone and named: the branch is left as it was.
#   2. Makes a throwaway clone of that head, borrowing this checkout's objects, told what is
#      published the way the merge helper tells its own, so every check reads the commit and
#      nothing a folder happens to hold beside it.
#   3. Where the repository has whole repository checks (its checkout holds the push gate's own
#      marker, payload/hooks/run-all-tests.sh, beside payload/hooks/scanners-before-push.sh), runs
#      them there, all DERIVED, none listed here:
#        every suite the head's own push gate selects (payload/hooks/scanners-before-push.sh asked
#          for its listing), the ones it runs only when a push changes a suite included, since
#          nothing here has that gate's minute to fit in, and the ones it lists AT-OPENING, too
#          slow for every push and run here alone (claude-config#5161), and the suites the branch
#          changes or that name a file it changes (WHAT READS THE BRANCH'S CHANGES), and the suites
#          marked to run when a folder the branch changes does (A SUITE THAT READS A WHOLE FOLDER).
#          The head's own runner
#          (payload/hooks/run-all-tests.sh) is dealt those suites and judges each as CI does, unless
#          their cost is past what a run takes on (THE CEILING);
#        the floor (.claude/scanners-floor.txt) against that listing, by the head's gate's own
#          comparison, asked for in the same call: a floor that differs, or that the gate could
#          not judge, fails with each line named, unless the base's own gate says the same of
#          the base, which is main being red;
#        every script a pull request workflow step runs on the pull request's base, or its base
#          and head (lib/ci-direct-checks.py reads .github/workflows for them).
#      Where it has none, starts the repository's own pull request CI in their place
#      (claude-config#5640): each workflow of the head that runs on pull requests and whose
#      workflow_dispatch declares the merge line's ahead input is started by
#      lib/merge-ahead.sh opening on a commit of the base's tip and the exact head, on a branch
#      under merge-line/, and waited for. A pull request workflow that cannot be started that way
#      is named and not held, unless the repository's hold is on (README "The hold",
#      claude-config#5694), and a repository with neither suites nor such a workflow is asked
#      for nothing: `verdict` answers that no check is needed.
#   4. Asks the lessons review of the head, the question the push gate asks, and waits for it.
#   5. Records the result of step 3 for the exact head, and says what failed, each by name.
#
# The lessons review is asked and waited for here, and its answer is this command's exit, but it is
# not in the record: the gate asks the review itself, in the one place that rule lives.
#
# MAIN ITSELF RED. A suite that fails on the head for a reason the base's own tip fails for is not
# this branch's to fix, and holding the branch for it would hold every branch until main is
# mended. So such a suite is run again on the base's tip, and its failure is set aside, named as
# main being red in the record and by the gate as the pull request opens, only when all of this
# holds: both runs printed a result line with a count of what failed; the runner named every check
# that failed in each; and every check failing on the head fails on the base too, compared by the
# checks' own FAIL lines (the clone each ran in read as one folder), never by how many failed. A
# head run that crashed, printed no result line, was stopped at its wall clock, or could not be
# measured is held against the branch whatever the base does: nothing says what it would have
# found. The runner names a result by the suite's file name, so a failure is matched to a suite
# only where one suite the push gate lists has that name; where two share it, it is held.
# A failure set aside leaves the pass resting on the suites the report does not name as failed,
# so every suite listed must have a result line of its own in the report (one left out is held),
# and with nothing else held the runner must have exited as a run with failed suites does and
# given a total of those failures out of every suite listed.
#
# THE RECORD is written and read through lib/ai-review-common.sh, signed under the secret the
# lessons review keeps, so a file written by hand is never read as a pass; `verdict` says so when
# it finds one. A run takes a lock on its head's record from reading it to writing that it is
# running, so two runs started together cannot both find nothing running. The lock is
# lib/pid-lock.sh's, a file naming its holder: it is taken over only once that holder has gone,
# whatever its age, and by one waiter at a time. While a run goes, the record names the folder its
# clones are in and the process group of everything it started.
#
# HOW LONG A PASS STANDS. `verdict` answers passed while the pass is under 24 hours old and the
# head still merges cleanly with origin's base as this Mac last fetched it (git merge-tree, which
# writes nothing into the repository here). It does not ask that the head hold the base's newest
# commit: the base moves too often for a pass to outlive that. A run on a head that already holds
# a pass, and still holds the base it has just fetched, runs no suite again and renews the pass.
# A pass is for the base it was made against: `verdict --base <branch>` is asked for the base the
# pull request names, so a pass made against another base is not one, and a run against another
# base runs the checks again. With no base named, the run and `verdict` take the one gh opens a
# pull request on (default_base): the gh-merge-base setting of the branch it opens from, which
# `verdict --branch` names and which is otherwise the branch the run recorded, else origin's
# default branch, else main. A pass stamped later than the clock reads now has no age to go by
# and is not one.
#
# WHAT IT SAYS WHILE IT RUNS, each line beginning with how long it has run:
#   STARTED         once, naming the branch, the head and what will run
#   STILL RUNNING   every PR_OPENING_CHECK_BEAT_SECONDS, with how many suites have finished
#   PASSED          the record holds a pass for the head
#   FAILED          one line a check that failed, then one saying nothing was recorded as passed
#   NOT READ        one line a check whose exit could not be read: held against the branch as a
#                   failure is, and never said as one
#   STOPPED         it ended its own run at PR_OPENING_CHECK_DEADLINE_SECONDS, naming what it was
#                   waiting on; everything it started is stopped, and nothing counts as passed
#                   or it was ended by a signal it could answer: the same, as its last line
# A run killed outright can stop nothing. Its record still says running, under a process that is
# gone: `verdict` reads that as stopped without finishing, never as running, and it and the next
# run in the repository stop the process groups that record names, remove its clones, and write
# the record again as stopped with no process or group in it, under the head's lock, so nobody
# tests those numbers again after the system has handed them to something else. A group is stopped
# only while its first process is the one recorded, by when it began. One whose first process is
# gone with others left is known by its number alone, so it is stopped only while the run that
# named it began no longer ago than a run's own deadline and ten minutes; past that it is left.
# Group 0, group 1 and the group the reader itself is in are never signaled. A first process the
# reader could not look at (another account's) is there, so its group is left. Each group is
# judged again, the same way, just before it is killed: a number can come to name another group
# after the first look. One thing more says a group is still the one that was asked to end: a
# process that was in it before it was asked is in it still. So a group whose first process went
# when asked, leaving one that did not, is killed however old its record is, and one that holds
# only processes never seen in it is left to the age above. A run killed in the moment between
# starting a group and recording it leaves that one group.
#
# A run signals a job of its own only while the shell's table of jobs says it is running. The
# shell collects a job the moment it ends, before the wait on it here, and from then its number
# is free for any process. A job that ended when asked may leave a member of its group that did
# not: the group alone is then killed, while the number names no process. A job that had ended
# before the run stopped is signaled by nothing from this shell. What it left running in its
# group is stopped by the watcher every job is started with, a process in the job's own group
# that waits for the job to end, asks whatever else the group holds to end, and kills the group,
# itself included, if something is still there five seconds later. It is not the job's child,
# so the runner's own cleanup of its children on its way out (lib/kill-tree.sh) does not end it.
# So a workflow script or a runner that exits and leaves a process behind has it stopped then,
# whatever the script's exit was, and that exit is still the one the run reads. That exit is read
# from a file the first process of the job's group writes, never from the shell's copy alone,
# which the shell drops once it hands the job's number to a later child of its own. Where ps cannot
# be read the watcher cannot tell whether anything was left, and it stops its group all the
# same: that group holds only what the job started. Each thing it finds and does it says in the
# job's output. A process that left the group (a session or
# a group of its own) is out of the watcher's reach, as it is out of every stop's here, and a
# watcher that was itself killed stops nothing: what its job leaves is then left, as before.
#
# EXIT: 0 passed, with the lessons review passed or ended as no review (too large, failed, timed
# out), which the PASSED line then says. 1 a check failed or the review has findings.
# 2 it could not run (no branch, uncommitted changes, no fetch, a conflict, the lock held).
# 3 another run of the same head is going. `verdict` exits 0 passed, 1 failed, 3 running, 4 never
# run, 5 stopped without finishing, 6 passed but the pass no longer stands or is for another base,
# 7 a record is there that this command did not write, 8 held on a workflow nothing can run
# before the opening, 10 not needed here, 2 the record could not be read. `count` exits 0 when
# every repository was read and none has a workflow that is not ready, 1 when one has, 2 when a
# repository or a list could not be read.
#
# The deadline, the beat, the poll, the 24 hours, the wait for a lock, the ten minutes and the
# watcher's five seconds are settings, not measurements. A record is kept RECORD_KEEP_DAYS and removed by a later run. That is the age
# lib/ai-review-common.sh removes the lessons review's own files at: the gate reads the two
# together for one head, so a pass that left first would send a head back for a check while its
# review still stood.

set -uo pipefail
case "${BASH_SOURCE[0]}" in */*) LIB_DIR="${BASH_SOURCE[0]%/*}" ;; *) LIB_DIR=. ;; esac
LIB_DIR="$(cd "${LIB_DIR:-/}" && pwd)"
SELF="pr-opening-check.sh"

num_or(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
DEADLINE="$(num_or "${PR_OPENING_CHECK_DEADLINE_SECONDS:-}" 1800)"
BEAT="$(num_or "${PR_OPENING_CHECK_BEAT_SECONDS:-}" 30)"
POLL="$(num_or "${PR_OPENING_CHECK_POLL_SECONDS:-}" 2)"
# The seconds of suites, as the runner records each one's time, that one second of a run gets
# through here, taken below what was measured so a busy Mac still fits. A run takes on suites
# costing SUITES_AT_ONCE times its deadline. Measure it again when the runner's budget changes.
SUITES_AT_ONCE=3
SUITE_CEILING="$(num_or "${PR_OPENING_CHECK_SUITE_SECONDS:-}" $(( DEADLINE * SUITES_AT_ONCE )))"
RECORD_KEEP_DAYS=14
PASS_STANDS_SECONDS=86400
# How long a run waits for a held lock. A lock is held for one read and one write of the record,
# and for stopping what a killed run left.
LOCK_SECONDS=150
# A process group with no first process left is known only by its number, which the system hands
# out again. So one is stopped only while the run that named it began no longer ago than a run
# lasts, and ten minutes.
LEADERLESS_SECONDS=$(( DEADLINE + 600 ))
# The watcher beside each job: the seconds between its looks, and how many looks it gives what
# the job left running to end when asked before it kills its group. About five seconds in all.
LEFT_LOOK=0.2
LEFT_LOOKS=25
CI_POLL="$(num_or "${PR_OPENING_CHECK_CI_POLL_SECONDS:-}" 60)"
CI_POLL_MAX="$(num_or "${PR_OPENING_CHECK_CI_POLL_MAX_SECONDS:-}" 180)"
CI_SLICE=10
CI_UNANSWERED=3
CI_CALL="$(num_or "${PR_OPENING_CHECK_CALL_SECONDS:-}" 60)"
CI_VERDICT_GITHUB="$(num_or "${PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS:-}" 10)"
HOLD_LIST="$LIB_DIR/pr-opening-hold.tsv"
DIGEST_REPO="dwright-pennie/repo-digest"
DIGEST_LISTS="repos.json repos-weekly.json"
SUITE_MARKERS="payload/hooks/run-all-tests.sh payload/hooks/scanners-before-push.sh"
# For a suite only, under the hooks' test marker: a sleep that returns at once, the lessons review
# asked of a stand in, fewer looks at a held lock, the time a record is stamped and aged by, a
# shorter time between a watcher's looks, and a stand in every signal and every look at a process
# this shell makes goes to, the shared lock's looks included, so a suite can read what would be
# signaled without it being sent. A watcher's signals go to its own group and are always sent.
SLEEP=sleep
REVIEW="$LIB_DIR/pr-review.sh"
now(){ date +%s; }
clock(){ date +%s; }
AHEAD="$LIB_DIR/merge-ahead.sh"
DIRECT="$LIB_DIR/ci-direct-checks.py"
if [ "${HOOK_TESTS_RUNNING:-}" = 1 ]; then
  AHEAD="${PR_OPENING_CHECK_AHEAD:-$AHEAD}"
  DIRECT="${PR_OPENING_CHECK_DIRECT:-$DIRECT}"
  HOLD_LIST="${PR_OPENING_CHECK_HOLD_LIST:-$HOLD_LIST}"
  [ -z "${PR_OPENING_CHECK_CLOCK:-}" ] || clock(){ "$PR_OPENING_CHECK_CLOCK"; }
  SLEEP="${PR_OPENING_CHECK_SLEEP:-sleep}"
  [ -z "${PR_OPENING_CHECK_KILL:-}" ] || kill(){ "$PR_OPENING_CHECK_KILL" "$@"; }
  REVIEW="${PR_OPENING_CHECK_REVIEW:-$REVIEW}"
  LOCK_SECONDS="$(num_or "${PR_OPENING_CHECK_LOCK_SECONDS:-}" "$LOCK_SECONDS")"
  # Above zero only: a watcher that waited no time between looks would never rest.
  case "${PR_OPENING_CHECK_LEFT_LOOK_SECONDS:-}" in ''|*[!0-9.]*|*.*.*) ;; *[1-9]*) LEFT_LOOK="$PR_OPENING_CHECK_LEFT_LOOK_SECONDS" ;; esac
  case "${PR_OPENING_CHECK_NOW:-}" in ''|*[!0-9]*) ;; *) now(){ printf '%s' "$PR_OPENING_CHECK_NOW"; } ;; esac
fi

verb=run; dir=""; base=""; sha=""; from=""; opens_from=""; ci_trial=""; count_repos=""; switch_on=""
case "${1:-}" in verdict|run|count) verb="$1"; shift ;; esac
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir) dir="${2:-}"; shift 2 || shift ;;
    --dir=*) dir="${1#--dir=}"; shift ;;
    --base) base="${2:-}"; shift 2 || shift ;;
    --base=*) base="${1#--base=}"; shift ;;
    --sha) sha="${2:-}"; shift 2 || shift ;;
    --sha=*) sha="${1#--sha=}"; shift ;;
    --from) from="${2:-}"; shift 2 || shift ;;
    --from=*) from="${1#--from=}"; shift ;;
    --branch) opens_from="${2:-}"; shift 2 || shift ;;
    --branch=*) opens_from="${1#--branch=}"; shift ;;
    --ci-trial) ci_trial=1; shift ;;
    --repo) count_repos+="${2:-}"$'\n'; shift 2 || shift ;;
    --repo=*) count_repos+="${1#--repo=}"$'\n'; shift ;;
    --switch-on) switch_on="${2:-}"; shift 2 || shift ;;
    --switch-on=*) switch_on="${1#--switch-on=}"; shift ;;
    -h|--help) sed -n '3,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf '%s: unknown argument %s\n' "$SELF" "$1" >&2; exit 2 ;;
  esac
done
[ -n "$dir" ] || dir="$(pwd -P)"
# The lessons review is told a base only when the caller named one, as the gate at gh pr create
# tells it, so both ask one question of one record.
base_named="$base"

# The state folder's one home, the key the lessons review files a repository under, and the
# signed record.
# shellcheck source=ai-review-common.sh
. "$LIB_DIR/ai-review-common.sh" 2>/dev/null || true
if [ -z "${AR_STATE_DIR:-}" ] || ! declare -F ar_repo_key ar_opening_pass_record ar_opening_pass_read ar__opening_pass_file >/dev/null; then
  printf '%s: lib/ai-review-common.sh is missing beside it, or is not the version it reads with, so where its record is kept is not known. Reinstall the hooks with claude-sync pull.\n' "$SELF" >&2
  exit 2
fi
# shellcheck source=whole-number.sh
. "$LIB_DIR/whole-number.sh" 2>/dev/null || true
if ! declare -F whole_above_zero >/dev/null; then
  printf '%s: lib/whole-number.sh is missing beside it, so a process group a record names could not be read as a number. Reinstall the hooks with claude-sync pull.\n' "$SELF" >&2
  exit 2
fi
# shellcheck source=pid-lock.sh
. "$LIB_DIR/pid-lock.sh" 2>/dev/null || true
if ! declare -F take_pid_lock pid_lock_unread_sentence pid_lock_remove_words >/dev/null; then
  printf '%s: lib/pid-lock.sh is missing beside it, so the lock on a record could not be taken. Reinstall the hooks with claude-sync pull.\n' "$SELF" >&2
  exit 2
fi
# shellcheck source=touched-suites.sh
. "$LIB_DIR/touched-suites.sh" 2>/dev/null || true
if ! declare -F touched_suites_pick >/dev/null; then
  printf '%s: lib/touched-suites.sh is missing beside it, so the suites that read what a branch changes could not be picked. Reinstall the hooks with claude-sync pull.\n' "$SELF" >&2
  exit 2
fi
# The process group this reader is in, which it never signals.
own_group="$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')"

needed(){   # $1 = a checkout -> 0 when it has whole repository checks
  local marker
  for marker in $SUITE_MARKERS; do [ -f "$1/$marker" ] || return 1; done
}
dur(){ if [ "$1" -ge 60 ]; then printf '%dm %02ds' "$(($1 / 60))" "$(($1 % 60))"; else printf '%ds' "$1"; fi; }
# The record of one head, as read: rbody holds its lines and rhow is the reader's exit, zero for
# a record this command wrote (ar_opening_pass_read in lib/ai-review-common.sh has the others).
key=""; rbody=""; rhow=1
load(){   # $1 = a head, whole
  rbody="$(ar_opening_pass_read "$key" "$1")"; rhow=$?
  [ "$rhow" -eq 0 ] || rbody=""
}
field(){   # $1 = a label -> the rest of the loaded record's first line under that label
  awk -F'\t' -v want="$1" '$1 == want && !seen { seen = 1; sub(/^[^\t]*\t/, ""); print }' <<< "$rbody"
}
# A run is alive when the process it recorded is running and began when the record says: a process
# id alone is handed to another process once its own has gone.
alive(){   # of the loaded record
  local pid began now_began
  pid="$(field pid | cut -f1)"; began="$(field pid | cut -f2)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  now_began="$(ps -o lstart= -p "$pid" 2>/dev/null | tr -s ' ')"
  [ -n "$began" ] && [ "${now_began# }" = "$began" ]
}
group_ours(){   # $1 = a process group, $2 = when its first process began, as recorded, $3 = seconds since its run started
  local began g there
  # Signaling group 1 reaches every process this user may signal, and no run records it. A group
  # written any way but as the number itself is not one this command recorded.
  g="$(whole_above_zero "$1")" || return 1
  [ "$g" = "$1" ] && [ "$g" -gt 1 ] || return 1
  # Never the group this reader is in, and no group at all where that could not be read.
  [ -n "$own_group" ] && [ "$g" != "$own_group" ] || return 1
  # Whether the group's first process is there, in the three answers lib/pid-lock.sh gives: a
  # process this user may not signal is there, and is not this run's.
  there=0; pid_running "$1" || there=$?
  if [ "$there" -eq 0 ]; then
    began="$(ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ')"
    [ -n "$2" ] && [ "${began# }" = "$2" ]
    return
  fi
  [ "$there" -eq 1 ] || return 1
  # No first process to check the start of. A start later than now gives no age to go by.
  case "$3" in ''|*[!0-9]*) return 1 ;; esac
  [ "$3" -le "$LEADERLESS_SECONDS" ] || return 1
  kill -0 -- "-$1" 2>/dev/null
}
# Every process ps lists, a line each: its group, its number and when it began.
group_members(){
  ps -A -o pgid=,pid=,lstart= 2>/dev/null | awk '{ g = $1; p = $2; $1 = ""; $2 = ""; sub(/^ +/, ""); print g "\t" p "\t" $0 }'
}
# What the loaded record's run left when it was killed: every group it names is stopped and the
# folder its clones were in is removed. Only for a record whose owner is gone. Returns 0 when
# something was there.
reap_left(){
  local label a b g i round groups="" folders="" still seen did=1
  # Whether a group the record names is still this run's to signal, asked afresh before each
  # signal: a number that named this run's group at one look can name another's at the next.
  left_ours(){   # $1 = a group the loaded record names
    local began age
    began="$(awk -F'\t' -v g="$1" '$1 == "group" && $2 == g { print $3; exit }' <<< "$rbody")"
    age=$(( $(now) - $(num_or "$(field started)" 0) ))
    group_ours "$1" "$began" "$age"
  }
  # Whether a process that was in the group before it was asked to end is in it still. While one
  # is, the number has named this one group throughout, whatever became of its first process: the
  # system hands a group's number to nothing else while the group holds a process.
  seen_still(){   # $1 = a group that was asked to end
    local line now_there
    [ -n "$seen" ] || return 1
    now_there="$(group_members)"
    # A line is a group, a process and when it began, so the same line in both readings is the
    # same process in the same group.
    while IFS= read -r line; do
      case "$line" in "$1"$'\t'*) grep -qxF -- "$line" <<< "$now_there" && return 0 ;; esac
    done <<< "$seen"
    return 1
  }
  while IFS=$'\t' read -r label a b; do
    case "$label" in
      # Digits alone go on, each once; group_ours judges the number.
      group) case "$a" in ''|*[!0-9]*) continue ;; esac
             case " $groups " in *" $a "*) ;; *) groups="$groups $a" ;; esac ;;
      work) folders+="$a"$'\n' ;;
    esac
  done <<< "$rbody"
  # Read before any group is judged, so what it shows of a group then judged this run's, by its
  # first process, was in that same group.
  seen=""; [ -z "$groups" ] || seen="$(group_members)"
  still=""
  for g in $groups; do
    if left_ours "$g"; then kill -TERM -- "-$g" 2>/dev/null; still="$still $g"; did=0; fi
  done
  groups="$still"
  # Each group is given five looks to end when asked, then killed and given five more to be gone.
  for round in asked killed; do
    i=0
    while [ "$i" -lt 5 ]; do
      still=""
      for g in $groups; do kill -0 -- "-$g" 2>/dev/null && still="$still $g"; done
      groups="$still"
      [ -n "$groups" ] || break
      "$SLEEP" 1; i=$((i + 1))
    done
    # A group that lost its first process as it was asked to end is no longer judged this run's
    # by that process, and past the age above not by its number either: it is killed all the same
    # while a process seen in it before it was asked is in it still.
    [ "$round" = killed ] || for g in $groups; do { left_ours "$g" || seen_still "$g"; } && kill -KILL -- "-$g" 2>/dev/null; done
  done
  while IFS= read -r a; do
    # Only a folder this command names its own way, never a link to one.
    case "$a" in
      */pr-opening-check.????????) if [ -d "$a" ] && [ ! -L "$a" ]; then rm -rf "$a"; did=0; fi ;;
    esac
  done <<< "$folders"
  return "$did"
}
# The loaded record of a run that is gone, written again as stopped with no process, group or
# folder in it, so no later reader tests those numbers again once the system has reused them.
settle_stopped(){   # $1 = the head it is the record of
  {
    printf 'state\tstopped\n'
    awk -F'\t' '$1 == "branch" || $1 == "base" || $1 == "started"' <<< "$rbody"
    printf 'ended\t%s\n' "$(now)"
  } | ar_opening_pass_record "$key" "$1"
}
# A lock of lib/pid-lock.sh's is let go by removing it, and only by the process it names.
unlock(){   # $1 = a lock file this process took
  [ "$(cat "$1" 2>/dev/null)" = "$$" ] && rm -f "$1"
  return 0
}
# The base a pull request opens on when its command names none, read as gh reads it: the
# gh-merge-base setting of the branch it opens from, else origin's default branch, else main.
default_base(){   # $1 = a checkout, $2 = the branch the pull request opens from
  local b=""
  [ -z "${2:-}" ] || b="$(git -C "$1" config --get "branch.$2.gh-merge-base" 2>/dev/null)" || b=""
  if [ -z "$b" ]; then
    b="$(git -C "$1" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" || b=""
    b="${b#origin/}"
  fi
  printf '%s' "${b:-main}"
}
# Whether two commits merge without a conflict. The trees a merge writes go to a folder of their
# own, removed here, so asking leaves nothing in the repository.
merges_cleanly(){   # $1 = a checkout, $2 and $3 = the commits -> 0 cleanly, 1 not, 2 not told
  local common objs rc
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 2
  [ -n "$common" ] && [ -d "$common/objects" ] || return 2
  objs="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-merge.XXXXXXXX" 2>/dev/null)" || return 2
  GIT_OBJECT_DIRECTORY="$objs" GIT_ALTERNATE_OBJECT_DIRECTORIES="$common/objects" \
    git -C "$1" merge-tree --write-tree "$2" "$3" >/dev/null 2>&1; rc=$?
  rm -rf "$objs"
  case "$rc" in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}
ci_tree_files(){
  local row meta name mode kind oid
  mkdir -p "$3/.github/workflows" 2>/dev/null && git -C "$1" ls-tree -z "$2:.github/workflows" > "$3/listed" 2>/dev/null \
    || { printf 'git could not list .github/workflows as %s holds it\n' "${2:0:7}"; return 1; }
  while IFS= read -r -d '' row; do
    meta="${row%%$'\t'*}"; name="${row#*$'\t'}"
    case "$name" in *.yml|*.yaml) ;; *) continue ;; esac
    read -r mode kind oid <<< "$meta"
    if [ "$kind" != blob ] || [[ "$mode" != 100??? ]]; then
      printf '.github/workflows/%s is not a plain file as %s holds it (a link, a folder or another repository), so it could not be read as a workflow\n' "$name" "${2:0:7}"; return 1
    fi
    git -C "$1" cat-file blob "$oid" > "$3/.github/workflows/$name" 2>/dev/null \
      || { printf 'git could not hand over .github/workflows/%s as %s holds it\n' "$name" "${2:0:7}"; return 1; }
  done < "$3/listed"
  rm -f "$3/listed"
}
ci_plan_in(){
  local at="$1" rc=0 plan kind file why said no asked=0
  local -a files=()
  shift
  if ! plan="$(python3 "$DIRECT" --dispatch "$at" "$@")"; then
    printf '%s\n' "$plan"; return 1
  fi
  while IFS=$'\t' read -r kind file why; do
    case "$kind" in run|skip) files+=(--file "$at/.github/workflows/$file"); asked=$(( asked + 1 )) ;; esac
  done <<< "$plan"
  no=""
  if [ "$asked" -gt 0 ]; then
    said="$(bash "$AHEAD" declares-ahead "${files[@]}" 2>&1 </dev/null)" || said="it exited $?: $said"
    no="$(sed -n 's/^declares-ahead: //p' <<< "$said" | sed 's/ calls=[0-9]*$//' | tr ' ' '\n' | grep -E '=(yes|no)$')"
    if [ "$(grep -c . <<< "$no")" -ne "$asked" ]; then
      printf 'lib/merge-ahead.sh could not say which of them declare the ahead input (%s)\n' "$(printf '%s' "$said" | tr '\n' ' ' | cut -c1-200)"; rc=1
    fi
    no="$(sed -n 's/=no$//p' <<< "$no")"
  fi
  [ "$rc" -ne 0 ] || NO="$no" awk -F'\t' '
    BEGIN { n = split(ENVIRON["NO"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") no[a[i]] = 1 }
    ($1 == "run" || $1 == "skip") && ($2 in no) { printf "noahead\t%s\t\n", $2; next }
    NF { print }' <<< "$plan"
  return "$rc"
}
ci_workflows(){
  local at rc=0
  [ "$(git -C "$1" cat-file -t "$2:.github/workflows" 2>/dev/null)" = tree ] || return 0
  at="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-ci.XXXXXXXX" 2>/dev/null)" || { printf 'no folder could be made to read them in\n'; return 1; }
  if ! ci_tree_files "$1" "$2" "$at"; then rc=1
  else ci_plan_in "$at" "${@:3}" || rc=1; fi
  rm -rf "$at"
  return "$rc"
}
ci_unready(){ grep -E $'^(unstartable|noahead)\t' <<< "$1"; }
ci_hold=""; ci_hold_since=""; ci_hold_why=""; ci_hold_slug=""
hold_lines(){
  local n=0 line
  ci_hold_why=""
  if ! [ -f "$HOLD_LIST" ] || ! [ -r "$HOLD_LIST" ]; then
    ci_hold_why="the list of the repositories whose hold is on, $HOLD_LIST, is missing or cannot be read. Reinstall the hooks with claude-sync pull"
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$(( n + 1 ))
    [ -n "$line" ] || continue
    if ! [[ "$line" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'\t'[0-9]{4}-[0-9]{2}-[0-9]{2}$'\t'[0-9a-f]{40}$'\t'[0-9]+$ ]]; then
      ci_hold_why="line $n of the list of the repositories whose hold is on, $HOLD_LIST, is not a repository, the day it was switched on, the commit counted and how many workflows it had, separated by tabs. A line is written by this command's count --switch-on alone"
      return 1
    fi
  done < "$HOLD_LIST"
}
hold_of(){
  ci_hold=""; ci_hold_since=""
  hold_lines || return 1
  ci_hold_since="$(SLUG="$1" awk -F'\t' 'BEGIN { want = tolower(ENVIRON["SLUG"]) } tolower($1) == want { print $2; exit }' "$HOLD_LIST")"
  [ -z "$ci_hold_since" ] || ci_hold=on
}
ci_hold_read(){
  ci_hold=""; ci_hold_since=""; ci_hold_why=""; ci_hold_slug=""
  [ -n "$(ci_unready "$ci_plan")" ] || return 0
  if ! ci_libs; then
    ci_hold_why="lib/gh-poll.sh, lib/gh-allowance.sh, lib/merge-read.sh or lib/bounded-run.sh is missing beside this command, and origin's repository is read through them. Reinstall the hooks with claude-sync pull"
    return 1
  fi
  ci_hold_slug="$(cd "$1" && mt_remote_slug)"
  [[ "$ci_hold_slug" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 0
  hold_of "$ci_hold_slug"
}
ci_held_words(){
  ci_unready "$ci_plan" | awk -F'\t' '
    $1 == "unstartable" { printf "HELD BEFORE OPENING: %s runs on pull requests and has no workflow_dispatch trigger, so nothing can run it before this pull request opens. Add one that declares the ahead input to .github/workflows/%s (under on:, workflow_dispatch: with inputs: ahead: type: boolean, default: false).\n", $2, $2 }
    $1 == "noahead" { printf "HELD BEFORE OPENING: %s runs on pull requests and its workflow_dispatch declares no ahead input, so it is never started before a pull request opens. Add the input to .github/workflows/%s (under its workflow_dispatch:, inputs: ahead: type: boolean, default: false).\n", $2, $2 }'
}
ci_startable(){ grep -q -E $'^(run|skip)\t' <<< "$1"; }
ci_unrun_words(){ sed -n 's/^Not run before the opening: /NOT RUN BEFORE OPENING: /p'; }
ci_token=""; ci_slug=""; ci_said=""; ci_passed=""; ci_default=""; ci_reach_rc=""; ci_io=""; ci_bound="$CI_CALL"
ci_until=""; ci_wait=""; ci_others=""; ci_tok=""
ci_left(){
  ci_wait="$ci_bound"
  [ -n "$ci_until" ] || return 0
  ci_wait=$(( ci_until - SECONDS ))
  [ "$ci_wait" -gt 0 ]
}
ci_spent(){ printf 'the %s seconds this reading gives all its looks at GitHub were spent before %s' "$ci_bound" "$1"; }
ci_libs(){
  # shellcheck source=gh-poll.sh
  . "$LIB_DIR/gh-poll.sh" 2>/dev/null || true
  # shellcheck source=gh-allowance.sh
  . "$LIB_DIR/gh-allowance.sh" 2>/dev/null || true
  # shellcheck source=merge-read.sh
  . "$LIB_DIR/merge-read.sh" 2>/dev/null || true
  # shellcheck source=bounded-run.sh
  . "$LIB_DIR/bounded-run.sh" 2>/dev/null || true
  declare -F ghp_take ghp_next_interval ghp_answered gha_gh mt_remote_slug bounded_run >/dev/null
}
ci_ask(){
  local run='. "$1/gh-allowance.sh" 2>/dev/null || exit 125; o="$2"; e="$3"; shift 3; gha_gh "$@" > "$o" 2> "$e" </dev/null'
  : > "$ci_io/ci.out" 2>/dev/null; : > "$ci_io/ci.err" 2>/dev/null
  if ! ci_left; then
    printf '%s\n' "$(ci_spent "gh $* was asked")" > "$ci_io/ci.err"
    return 124
  fi
  if [ -n "$ci_token" ]; then GH_TOKEN="$ci_token" bounded_run "$ci_wait" bash -c "$run" _ "$LIB_DIR" "$ci_io/ci.out" "$ci_io/ci.err" "$@"
  else bounded_run "$ci_wait" bash -c "$run" _ "$LIB_DIR" "$ci_io/ci.out" "$ci_io/ci.err" "$@"; fi
  case "$BOUNDED_RC" in
    124) printf 'gh %s did not answer within %ss and was stopped\n' "$*" "$ci_wait" > "$ci_io/ci.err" ;;
    125) printf 'gh %s was not run: the bound on a call of it (%s seconds) is not a whole number above zero, or lib/gh-allowance.sh could not be loaded\n' "$*" "$ci_wait" > "$ci_io/ci.err" ;;
  esac
  return "$BOUNDED_RC"
}
ci_err(){
  local line
  line="$(awk 'NF && $1 != "gh-allowance:" && !got { print; got = 1 }' "$ci_io/ci.err" 2>/dev/null)"
  [ -n "$line" ] || line="$(awk 'NF && !got { print; got = 1 }' "$ci_io/ci.err" 2>/dev/null)"
  printf '%s' "${line:-gh said nothing}" | cut -c1-300
}
ci_other_accounts(){
  local run='exec python3 -B -c "$1" "$2" 2>/dev/null </dev/null'
  ci_others=""
  if ! ci_left; then ci_said="$(ci_spent "the accounts gh is logged in as were listed")"; return 124; fi
  bounded_run "$ci_wait" bash -c "$run" _ 'import sys; sys.path.insert(0, sys.argv[1]); import drafts_until_turn as d; print("\n".join(d.other_accounts(d.gh_program(), None)))' "$LIB_DIR"
  case "$BOUNDED_RC" in
    0) ci_others="$BOUNDED_OUT" ;;
    124) ci_said="the list of the accounts gh is logged in as did not answer within ${ci_wait}s and was stopped" ;;
  esac
  return "$BOUNDED_RC"
}
ci_token_of(){
  local run='. "$1/gh-allowance.sh" 2>/dev/null || exit 125; gha_gh auth token -u "$2" 2>/dev/null </dev/null'
  ci_tok=""
  if ! ci_left; then ci_said="$(ci_spent "another account's token was read")"; return 124; fi
  bounded_run "$ci_wait" bash -c "$run" _ "$LIB_DIR" "$1"
  case "$BOUNDED_RC" in
    0) ci_tok="$BOUNDED_OUT" ;;
    124) ci_said="the read of another account's token did not answer within ${ci_wait}s and was stopped" ;;
  esac
  BOUNDED_OUT=""
  return "$BOUNDED_RC"
}
ci_reach_once(){
  local rc name
  ci_ask api "repos/$ci_slug"; rc=$?
  if [ "$rc" -ne 0 ]; then
    ci_said="$(ci_err)"
    [ "$rc" -ne "${GHA_STOP_EXIT:-75}" ] || return 75
    grep -q -E '\(HTTP (401|403|404)\)' "$ci_io/ci.err" 2>/dev/null || return 2
    ci_other_accounts
    [ "$?" -ne 124 ] || return 2
    rc=1
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      ci_token_of "$name"
      [ "$?" -ne 124 ] || return 2
      [ -n "$ci_tok" ] || continue
      ci_token="$ci_tok"; ci_tok=""
      if ci_ask api "repos/$ci_slug"; then rc=0; break; fi
      ci_token=""
    done <<< "$ci_others"
    [ "$rc" -eq 0 ] || return 1
  fi
  ci_default="$(jq -r '.default_branch // empty' "$ci_io/ci.out" 2>/dev/null)"
  return 0
}
ci_reach(){
  local rc
  [ -z "$ci_reach_rc" ] || return "$ci_reach_rc"
  ci_reach_once; rc=$?
  [ "$rc" -eq 2 ] || ci_reach_rc="$rc"
  return "$rc"
}
ci_mark_new(){
  local why="" names="" at=""
  grep -q $'^run\t' <<< "$ci_plan" || return 0
  if ! ci_libs; then why="lib/gh-poll.sh, lib/gh-allowance.sh, lib/merge-read.sh or lib/bounded-run.sh is missing beside this command"
  elif ! command -v jq >/dev/null 2>&1; then why="jq is not on PATH"
  else
    ci_slug="$(cd "$1" && mt_remote_slug)"
    if ! [[ "$ci_slug" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then why="origin's address names no GitHub repository as <owner>/<name>"
    elif ! at="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-default.XXXXXXXX" 2>/dev/null)"; then why="no folder could be made to keep GitHub's answer in"
    else
      ci_io="$at"
      ci_reach
      case "$?" in
        0)
          if ! [[ "$ci_default" =~ ^[A-Za-z0-9_./-]+$ ]]; then why="GitHub named no default branch for $ci_slug"
          elif ci_ask api "repos/$ci_slug/contents/.github/workflows?ref=$ci_default"; then
            if jq -e 'type == "array"' "$ci_io/ci.out" >/dev/null 2>&1; then
              names="$(jq -r '.[] | select(.type == "file") | .name' "$ci_io/ci.out" 2>/dev/null)" \
                || why="GitHub's list of the workflows on $ci_default in $ci_slug could not be read"
            else
              why="GitHub's list of the workflows on $ci_default in $ci_slug could not be read"
            fi
          elif ! grep -q -F '(HTTP 404)' "$ci_io/ci.err" 2>/dev/null; then why="$(ci_err)"
          fi ;;
        75) why="the look at GitHub was stopped for the allowance kept for merges" ;;
        1) why="no account gh is logged in as here could read $ci_slug: $ci_said" ;;
        *) why="GitHub did not answer for $ci_slug: $ci_said" ;;
      esac
      rm -rf "$at"; ci_io=""
    fi
  fi
  if [ -n "$why" ]; then
    ci_plan+=$'\n'"unread"$'\t'"-"$'\t'"$why"
    return 0
  fi
  ci_plan="$(NAMES="$names" awk -F'\t' '
    BEGIN { n = split(ENVIRON["NAMES"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") held[a[i]] = 1 }
    $1 == "run" && !($2 in held) { printf "new\t%s\t\n", $2; next }
    { print }' <<< "$ci_plan")"
}

if [ "$verb" = count ]; then
  count_cannot(){ printf '%s count: %s Nothing was counted.\n' "$SELF" "$1"; exit 2; }
  ci_libs || count_cannot "lib/gh-poll.sh, lib/gh-allowance.sh, lib/merge-read.sh or lib/bounded-run.sh is missing beside this command, and every look at GitHub goes through them. Reinstall the hooks with claude-sync pull."
  command -v jq >/dev/null 2>&1 || count_cannot "jq is not on PATH, and GitHub's answers are read with it."
  hold_lines || count_cannot "$ci_hold_why."
  cdir="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-count.XXXXXXXX" 2>/dev/null)" || count_cannot "no folder could be made to keep GitHub's answers in."
  trap 'rm -rf "$cdir"' EXIT
  ci_io="$cdir"; ci_bound="$CI_CALL"; count_why=""; count_tip=""
  count_reach(){
    ci_token=""; ci_reach_rc=""; ci_default=""; ci_said=""; ci_slug="$1"
    ci_reach
    case "$?" in
      0) return 0 ;;
      75) count_why="the look at GitHub was stopped for the allowance kept for merges ($ci_said)" ;;
      1) count_why="no account gh is logged in as here could read it ($ci_said)" ;;
      *) count_why="GitHub did not answer for it ($ci_said)" ;;
    esac
    return 1
  }
  count_has(){
    ci_ask api "repos/$ci_slug/contents/$1?ref=$count_tip" && return 0
    grep -q -F '(HTTP 404)' "$ci_io/ci.err" 2>/dev/null && return 1
    return 2
  }
  count_files(){
    local names name kind
    [[ "$ci_default" =~ ^[A-Za-z0-9_./-]+$ ]] || { count_why="GitHub named no default branch for it"; return 1; }
    ci_ask api "repos/$ci_slug/git/ref/heads/$ci_default" || { count_why="the tip of $ci_default could not be read ($(ci_err))"; return 1; }
    count_tip="$(jq -r '.object.sha // empty' "$ci_io/ci.out" 2>/dev/null)"
    [[ "$count_tip" =~ ^[0-9a-f]{40}$ ]] || { count_why="GitHub named no commit as the tip of $ci_default"; return 1; }
    rm -rf "$1"; mkdir -p "$1/.github/workflows" 2>/dev/null || { count_why="no folder could be made to read its workflows in"; return 1; }
    count_has .github/workflows
    case "$?" in
      1) return 0 ;;
      2) count_why="the list of its workflows at ${count_tip:0:7} could not be read ($(ci_err))"; return 1 ;;
    esac
    names="$(jq -r 'if type != "array" then error("no list") else .[] | select((.name // "") | test("\\.ya?ml$")) | "\(.type // "")\t\(.name)" end' "$ci_io/ci.out" 2>/dev/null)" \
      || { count_why="GitHub's list of its workflows at ${count_tip:0:7} could not be read"; return 1; }
    while IFS=$'\t' read -r kind name; do
      [ -n "$name" ] || continue
      if [ "$kind" != file ] || ! [[ "$name" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        count_why=".github/workflows/$name is not a plain file at ${count_tip:0:7} (a link, a folder or another repository), or its name is not one this command reads, so it could not be read as a workflow"; return 1
      fi
      ci_ask api -H "Accept: application/vnd.github.raw" "repos/$ci_slug/contents/.github/workflows/$name?ref=$count_tip" \
        || { count_why=".github/workflows/$name could not be read at ${count_tip:0:7} ($(ci_err))"; return 1; }
      cp "$ci_io/ci.out" "$1/.github/workflows/$name" 2>/dev/null || { count_why=".github/workflows/$name could not be kept to read"; return 1; }
    done <<< "$names"
  }
  plural(){ [ "$1" -eq 1 ] || printf 's'; }
  if [ -n "$switch_on" ]; then
    [[ "$switch_on" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || count_cannot "--switch-on takes a repository as <owner>/<name>, and '$switch_on' is not one."
    hold_of "$switch_on" || count_cannot "$ci_hold_why."
    if [ -n "$ci_hold" ]; then
      printf 'The hold of %s is already on, since %s (%s). Nothing was written.\n' "$switch_on" "$ci_hold_since" "$HOLD_LIST"
      exit 0
    fi
    count_repos="$switch_on"
  fi
  if [ -z "$count_repos" ]; then
    count_reach "$DIGEST_REPO" || count_cannot "the list of repositories is kept in $DIGEST_REPO, and $count_why."
    for list in $DIGEST_LISTS; do
      ci_ask api -H "Accept: application/vnd.github.raw" "repos/$DIGEST_REPO/contents/$list" \
        || count_cannot "$list could not be read from $DIGEST_REPO ($(ci_err)), and a count over some of the repositories would read as a count over all of them."
      listed="$(jq -r 'if (.repos | type) != "array" then error("no list") else .repos[] | "\(.owner)/\(.name)" end' "$ci_io/ci.out" 2>/dev/null)" \
        || count_cannot "$list could not be read from $DIGEST_REPO (it holds no list of repos), and a count over some of the repositories would read as a count over all of them."
      count_repos+="$listed"$'\n'
    done
  fi
  count_repos="$(printf '%s\n' "$count_repos" | sed '/^$/d' | sort -u -f)"
  [ -n "$count_repos" ] || count_cannot "no repository was named, and $DIGEST_REPO lists none."
  read_n=0; unread_n=0; total=0; unready_n=0; one_total=0; one_unready=0; one_suites=""
  while IFS= read -r slug; do
    count_why=""; plan=""
    if ! [[ "$slug" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then count_why="it is not a repository as <owner>/<name>"
    elif ! count_reach "$slug"; then :
    elif ! count_files "$cdir/tree"; then :
    elif ! plan="$(ci_plan_in "$cdir/tree" 2>&1)"; then
      count_why="its workflows at ${count_tip:0:7} could not be read ($(printf '%s' "$plan" | tr '\n' ' ' | cut -c1-300))"
    fi
    n="$(grep -c . <<< "$plan")"; u="$(ci_unready "$plan" | grep -c .)"
    suites=""
    if [ -z "$count_why" ]; then
      suites=1
      for marker in $SUITE_MARKERS; do
        count_has "$marker"
        case "$?" in
          0) ;;
          1) suites=""; break ;;
          *) suites=""; count_why="whether it has whole repository checks ($marker at ${count_tip:0:7}) could not be read ($(ci_err))"; break ;;
        esac
      done
    fi
    if [ -n "$count_why" ]; then
      unread_n=$(( unread_n + 1 )); printf 'NOT READ: %s: %s.\n' "$slug" "$count_why"
      continue
    fi
    read_n=$(( read_n + 1 ))
    hold_of "$slug" || count_cannot "$ci_hold_why."
    hold_said="Hold: off."; [ -z "$ci_hold" ] || hold_said="Hold: on since $ci_hold_since."
    if [ -n "$suites" ]; then
      printf '%s (%s at %s): %s pull request workflow%s, not counted: its opening check runs its whole repository checks and never its workflows, so the hold never reads them.\n' "$slug" "$ci_default" "${count_tip:0:7}" "$n" "$(plural "$n")"
    else
      total=$(( total + n )); unready_n=$(( unready_n + u ))
      printf '%s (%s at %s): %s pull request workflow%s, %s not ready. %s\n' "$slug" "$ci_default" "${count_tip:0:7}" "$n" "$(plural "$n")" "$u" "$hold_said"
    fi
    awk -F'\t' '
      $1 == "unstartable" { printf "  NOT READY: %s: it has no workflow_dispatch trigger\n", $2; next }
      $1 == "noahead" { printf "  NOT READY: %s: its workflow_dispatch declares no ahead input\n", $2; next }
      NF { printf "  ready: %s\n", $2 }' <<< "$plan"
    one_total="$n"; one_unready="$u"; one_suites="$suites"
  done <<< "$count_repos"
  if [ -n "$switch_on" ]; then
    if [ "$unread_n" -gt 0 ]; then
      printf 'NOT SWITCHED ON: %s could not be read, so its count is not known. The list was not changed.\n' "$switch_on"
      exit 2
    fi
    if [ -n "$one_suites" ]; then
      printf 'NOT SWITCHED ON: the opening check of %s runs its whole repository checks and never its workflows, so a hold has nothing to read there. The list was not changed.\n' "$switch_on"
      exit 1
    fi
    if [ "$one_unready" -gt 0 ]; then
      printf 'NOT SWITCHED ON: %s has %s pull request workflow%s the opening check cannot run ahead, named above, and a hold switched on now would refuse every opening there. Add the trigger to each through a pull request of that repository, then run this again. The list was not changed.\n' "$switch_on" "$one_unready" "$(plural "$one_unready")"
      exit 1
    fi
    list_dir="$(cd "$(dirname "$HOLD_LIST")" 2>/dev/null && pwd -P)" || list_dir=""
    if [ -z "$list_dir" ] || ! git -C "$list_dir" ls-files --error-unmatch -- "$(basename "$HOLD_LIST")" >/dev/null 2>&1; then
      printf 'NOT SWITCHED ON: the count of %s reads zero, and the list %s is not a tracked file of a checkout of claude-config, so a line written into it would be undone by the sync. Run this from a worktree of claude-config (bash payload/hooks/lib/%s count --switch-on %s), then commit the list there and open its pull request.\n' "$switch_on" "$HOLD_LIST" "$SELF" "$switch_on"
      exit 2
    fi
    on_day="$(python3 -c 'import sys, time; print(time.strftime("%Y-%m-%d", time.localtime(int(sys.argv[1]))))' "$(now)" 2>/dev/null)"
    [[ "$on_day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { printf 'NOT SWITCHED ON: today could not be read as a day (python3 said %s). The list was not changed.\n' "${on_day:-nothing}"; exit 2; }
    if [ -s "$HOLD_LIST" ] && [ -n "$(tail -c 1 "$HOLD_LIST")" ]; then printf '\n' >> "$HOLD_LIST"; fi
    printf '%s\t%s\t%s\t%s\n' "$switch_on" "$on_day" "$count_tip" "$one_total" >> "$HOLD_LIST" \
      || { printf 'NOT SWITCHED ON: the list %s could not be written.\n' "$HOLD_LIST"; exit 2; }
    printf 'SWITCHED ON: %s, whose count read zero at %s (%s pull request workflow%s). Its line is in %s. Commit it and open its pull request: the hold is on for this repository on each Mac once that change is installed there.\n' "$switch_on" "${count_tip:0:7}" "$one_total" "$(plural "$one_total")" "$HOLD_LIST"
    exit 0
  fi
  printf 'COUNT: %s repositories read, %s not read, %s pull request workflow%s, %s not ready.\n' "$read_n" "$unread_n" "$total" "$(plural "$total")" "$unready_n"
  [ "$unread_n" -eq 0 ] || exit 2
  [ "$unready_n" -eq 0 ] || exit 1
  exit 0
fi

# ---------------------------------------------------------------------------------------------
# verdict: what the record holds for a head, in a sentence the gate can say as it is.
# ---------------------------------------------------------------------------------------------
if [ "$verb" = verdict ]; then
  ci_unread_said=""
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { printf 'the folder %s is not inside a git repository, so its opening check could not be read.\n' "$dir"; exit 2; }
  case "$sha" in ''|*[!0-9a-f]*) printf 'no commit was named with --sha, so no record could be read.\n'; exit 2 ;; esac
  if ! needed "$top"; then
    ci_sha="$(git -C "$top" rev-parse --verify -q "$sha^{commit}" 2>/dev/null)" \
      || { printf '%s names no commit of the repository at %s, so whether its CI must pass before the pull request opens could not be read.\n' "$sha" "$top"; exit 2; }
    ci_plan="$(ci_workflows "$top" "$ci_sha" 2>&1)" \
      || { printf 'The workflows of %s (.github/workflows) could not be read (%s), so whether its CI must pass before the pull request opens is not known.\n' "${ci_sha:0:7}" "$(printf '%s' "$ci_plan" | tr '\n' ' ' | cut -c1-300)"; exit 2; }
    if ! ci_hold_read "$top"; then
      printf 'Whether %s is held on a pull request workflow nothing can run before the opening could not be read: %s.\n' "${ci_sha:0:7}" "$ci_hold_why"
      exit 2
    fi
    if [ -n "$ci_hold" ]; then
      printf 'The opening of %s is held: %s of its pull request workflows cannot be run before the pull request opens, and %s has held an opening on each since %s (lib/pr-opening-hold.tsv, claude-config#5694).\n' "${ci_sha:0:7}" "$(ci_unready "$ci_plan" | grep -c .)" "$ci_hold_slug" "$ci_hold_since"
      ci_held_words
      printf 'Add the trigger to each with a new commit and push it, then run the opening check, in the background: bash ~/.claude/hooks/lib/%s --dir %s%s\n' "$SELF" "${from:-<the folder standing on the branch>}" "${base:+ --base $base}"
      exit 8
    fi
    ci_bound="$CI_VERDICT_GITHUB"; ci_until=$(( SECONDS + CI_VERDICT_GITHUB )); ci_mark_new "$top"
    ci_unread_said="$(awk -F'\t' '$1 == "unread" { printf " Which workflows the default branch holds could not be read from GitHub (%s), so no workflow of this head is counted as new on its branch.", $3 }' <<< "$ci_plan")"
    if ! ci_startable "$ci_plan"; then
      printf 'This repository has no whole repository checks (no payload/hooks/run-all-tests.sh beside payload/hooks/scanners-before-push.sh) and no pull request workflow the ahead start of the merge line can run before this opening (pull_request beside a workflow_dispatch that declares the ahead input, in .github/workflows at %s and on the default branch already), so no opening check is asked for.\n' "${ci_sha:0:7}"
      awk -F'\t' '
        $1 == "unstartable" { printf "NOT RUN BEFORE OPENING: %s runs on pull requests and has no workflow_dispatch trigger, so it could not be run before this pull request opens.\n", $2 }
        $1 == "noahead" { printf "NOT RUN BEFORE OPENING: %s runs on pull requests and its workflow_dispatch declares no ahead input, so it is never started before a pull request opens.\n", $2 }
        $1 == "new" { printf "NOT RUN BEFORE OPENING: %s runs on pull requests and is new on this branch, and GitHub starts a workflow by hand only once it is on the default branch, so it could not be run before this pull request opens.\n", $2 }' <<< "$ci_plan"
      exit 10
    fi
  fi
  # A record is filed under the whole id, so a shortened one is resolved first, and an id that
  # names no commit here is said as that: answered as never run, it would send a check to a commit
  # that may already hold a pass, or to none at all.
  named="$sha"
  sha="$(git -C "$top" rev-parse --verify -q "$named^{commit}" 2>/dev/null)" \
    || { printf '%s names no commit of the repository at %s, so no opening check record could be read for it.\n' "$named" "$top"; exit 2; }
  key="$(ar_repo_key "$top")" || key=""
  [ -n "$key" ] || { printf 'the repository at %s could not be keyed, so its opening check record could not be read.\n' "$top"; exit 2; }
  load "$sha"
  short="${sha:0:7}"
  # The run reads the branch its folder stands on, so the caller that knows that folder names it
  # with --from, and the command said here is then one to run as it is.
  how="bash ~/.claude/hooks/lib/$SELF --dir ${from:-<the folder standing on the branch>}${base:+ --base $base}"
  case "$rhow" in
    0) ;;
    1) printf 'No opening check has run on %s.%s Run it, in the background: %s\n' "$short" "$ci_unread_said" "$how"
       exit 4 ;;
    3) printf 'A record of an opening check is there for %s, and this Mac has no secret to check it against (the one the lessons review signs its own records under), so it is not read as a pass. Run the check, which makes one, in the background: %s\n' "$short" "$how"
       exit 7 ;;
    *) printf 'The record there for %s was not written by the opening check: it does not carry the signature the check gives each record it writes, for this head, under this Mac'"'"'s secret. It is not read. Run the check, in the background: %s\n' "$short" "$how"
       exit 7 ;;
  esac
  state="$(field state)"
  started="$(num_or "$(field started)" 0)"
  case "$state" in
    passed)
      base_name="$(field base | cut -f1)"; base_then="$(field base | cut -f2)"
      stamp="$(num_or "$(field confirmed)" "$(num_or "$(field ended)" 0)")"
      if [ -z "$base_name" ] || [ -z "$base_then" ] || [ "$stamp" -le 0 ]; then
        printf 'The opening check record of %s says passed and holds no base or no time, so how long the pass stands could not be read. Run it again: %s\n' "$short" "$how"
        exit 2
      fi
      # A pass is for the base it was made against: the one the caller names for the pull request,
      # or with none named the one gh opens on for the branch the caller says it opens from. With
      # no branch said, that is the branch the run recorded.
      want_base="${base:-$(default_base "$top" "${opens_from:-$(field branch)}")}"
      if [ "$base_name" != "$want_base" ]; then
        printf 'The opening check passed on %s against origin/%s, and the pull request opens on %s: a pass made against one base is not a pass for another. Run the check against %s, in the background: %s\n' "$short" "$base_name" "$want_base" "$want_base" "$how"
        exit 6
      fi
      age=$(( $(now) - stamp ))
      if [ "$age" -lt 0 ]; then
        printf 'The opening check record of %s is stamped later than this Mac'"'"'s clock reads now (by %s), so how long ago it passed is not known, and it is not read as a pass. Run it again, in the background: %s\n' "$short" "$(dur $(( -age )))" "$how"
        exit 6
      fi
      if [ "$age" -ge "$PASS_STANDS_SECONDS" ]; then
        printf 'The opening check passed on %s more than 24 hours ago (%s hours), and a pass stands for 24: origin/%s has had that long to move under it. Run it again, in the background: %s\n' "$short" "$(( age / 3600 ))" "$base_name" "$how"
        exit 6
      fi
      base_now="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$base_name^{commit}" 2>/dev/null)" \
        || { printf 'origin/%s is not in the checkout at %s as this Mac last fetched it, so whether %s still merges cleanly with it could not be told. Run the check again, which fetches it: %s\n' "$base_name" "$top" "$short" "$how"; exit 2; }
      if [ "$base_now" != "$base_then" ] && ! git -C "$top" merge-base --is-ancestor "$base_now" "$sha" 2>/dev/null; then
        merges_cleanly "$top" "$sha" "$base_now"
        case "$?" in
          0) ;;
          1) printf 'The opening check passed on %s, and origin/%s has moved since (to %s, as this Mac last fetched it) so that %s no longer merges cleanly with origin/%s. The pass does not stand. Run the check again, in the background, which brings origin/%s in: %s\n' "$short" "$base_name" "${base_now:0:7}" "$short" "$base_name" "$base_name" "$how"
             exit 6 ;;
          *) printf 'The opening check passed on %s, and origin/%s has moved since (to %s). Whether %s still merges cleanly with it could not be told (git merge-tree gave no answer here). Run the check again: %s\n' "$short" "$base_name" "${base_now:0:7}" "$short" "$how"
             exit 2 ;;
        esac
      fi
      printf 'The opening check passed on %s.\n' "$short"
      awk -F'\t' '$1 == "main-red" { printf "MAIN IS RED: %s fails on %s itself too (%s), so it was not held against this branch.\n", $2, $3, $4 }' <<< "$rbody"
      awk -F'\t' '$1 == "note" { print $2 }' <<< "$rbody" | ci_unrun_words
      exit 0 ;;
    failed)
      printf 'The opening check failed on %s:\n' "$short"
      awk -F'\t' '$1 == "failed" { printf "  %s: %s\n", $2, $3 }' <<< "$rbody"
      out="$(field output)"
      [ -z "$out" ] || printf 'What each said is in %s.\n' "$out"
      exit 1 ;;
    running)
      if alive; then
        printf 'The opening check of %s is still running, %s so far.\n' "$short" "$(dur $(( $(now) - started )))"
        exit 3
      fi
      # The run is gone. What it left is stopped and its record written again as stopped, under
      # the head's lock, so a run of the head starting now and this reader never both act on it.
      # A lock that cannot be had in the hook's time is left to whoever holds it.
      vlock="$(ar__opening_pass_file "$key" "$sha").lock"
      if take_pid_lock "$vlock" 3; then
        load "$sha"
        if [ "$rhow" -eq 0 ] && [ "$(field state)" = running ]; then
          if alive; then
            unlock "$vlock"
            printf 'The opening check of %s is still running, %s so far.\n' "$short" "$(dur $(( $(now) - $(num_or "$(field started)" 0) )))"
            exit 3
          fi
          reap_left || true
          settle_stopped "$sha" || true
          unlock "$vlock"
        else
          unlock "$vlock"
          printf 'The opening check record of %s was written again while it was being read, so it was not judged. Ask again.\n' "$short"
          exit 2
        fi
      fi
      printf 'The opening check of %s stopped without finishing: its record says running and the process that wrote it is gone. Run it again: %s\n' "$short" "$how"
      exit 5 ;;
    stopped)
      printf 'The opening check of %s stopped without finishing: the process that ran it was killed, and what it left running has been stopped. Run it again: %s\n' "$short" "$how"
      exit 5 ;;
    *)
      printf 'The opening check record of %s holds the state "%s", which is none of its states, so it could not be read. Run it again: %s\n' "$short" "$state" "$how"
      exit 2 ;;
  esac
fi

# ---------------------------------------------------------------------------------------------
# run
# ---------------------------------------------------------------------------------------------
t0="$(date +%s)"
ci_t0="$(clock)"
started="$(now)"
elapsed(){ dur $(( $(date +%s) - t0 )); }
say(){ printf 'pr-opening-check: [%s] %s\n' "$(elapsed)" "$*"; }
work=""; runner_pid=""; direct_pids=""; rec_mine=""; lock=""; lock_held=""
live=""         # the record's lines for what is running now: the clones' folder, each group started
# Whether a job this shell started is still running, by the shell's own table of its jobs. The
# shell collects a job the moment it ends, before any wait here, and from then the job's number
# is free for another process: so a signal or a look by that number is asked of the table first.
job_running(){   # $1 = the pid of a job this shell started
  local p
  [ -n "$1" ] || return 1
  for p in $(jobs -pr; jobs -ps); do [ "$p" = "$1" ] && return 0; done
  return 1
}
# The watcher that runs beside a job, in the job's own process group. It is what stops a process
# the job leaves running when it ends. By then the job's number is free for any process, so
# nothing outside the group can tell that group from another by the number; the watcher is in the
# group, and the one it signals is its own. It ignores the request to end that a stop sends the
# group, so it is still there to end what did not, and it holds no path in its arguments, so a
# search for a clone's processes by the clone's folder does not find it. It is not the job's
# child: the real runner ends every child it has on its way out, a finish included, and would
# end a watcher among them before it had ended itself. So the job's end is read by a look at the
# job's number, which is the group's own and is handed to no other process while the watcher is
# in the group. What it finds and does it says in the job's output, each line after the fact.
WATCH_PL='
my ($lead, $look, $looks) = @ARGV;
$SIG{TERM} = "IGNORE";
chdir "/";
open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null");
my $job = "pr-opening-check: the job that ran as process $lead";
if (getpgrp() != $lead) {
  print STDERR "pr-opening-check: the watcher beside the job that ran as process $lead is not in the process group of that job, so it stops nothing: a process the job leaves running when it ends is not stopped.\n";
  exit 0;
}
sub others {   # how many other processes the group holds, or -1 where ps did not say
  my $ps = open(my $fh, "-|", "ps", "-A", "-o", "pid=,pgid=") or return -1;
  my ($n, $me) = (0, 0);
  while (my $line = <$fh>) {
    my ($p, $g) = split " ", $line;
    next unless defined $g;
    $me = 1 if $p == $$;
    # Not the job itself, which has ended by the time this is asked and is listed until the
    # shell that started it has collected it.
    $n++ if $g == $lead && $p != $$ && $p != $ps && $p != $lead;
  }
  close $fh;
  return $me ? $n : -1;
}
# A process this user may not signal is there, so the job is too.
select(undef, undef, undef, $look) while kill(0, $lead) || $!{EPERM};
my $left = others();
exit 0 if $left == 0;
print STDERR $left == 1 ? "$job ended and left 1 other process of its group running.\n"
  : $left > 1 ? "$job ended and left $left other processes of its group running.\n"
  : "$job ended, and ps could not be read, so whether it left a process of its group running is not known.\n";
# Its own group, whatever ps said: that can reach only what the job started.
kill "TERM", 0;
for (1 .. $looks) { select(undef, undef, undef, $look); $left = others(); last if $left == 0 }
if ($left == 0) {
  print STDERR "pr-opening-check: that group was asked to end, and nothing else of it is running now.\n";
  exit 0;
}
print STDERR $left > 0
  ? "pr-opening-check: that group was asked to end, and something of it was still running after that, so it is being killed.\n"
  : "pr-opening-check: that group was asked to end, and ps could not be read to see what is left of it, so it is being killed.\n";
kill "KILL", 0;
'
# What every job is started through: it becomes the first process of a group of its own, starts
# the watcher in that group, then becomes the command it was handed. The watcher is started by a
# process in between that ends at once and is collected here, so the job is never its parent.
LEAD_PL='
setpgrp(0, 0);
my ($watch, $look, $looks) = (shift, shift, shift);
my $lead = $$;
my $none = "pr-opening-check: no watcher could be started beside this job (%s), so a process it leaves running when it ends is not stopped.\n";
my $between = fork();
if (!defined $between) { printf STDERR $none, "fork: $!" }
elsif ($between == 0) {
  $SIG{TERM} = "IGNORE";
  my $w = fork();
  if (!defined $w) { printf STDERR $none, "fork: $!"; exit 0 }
  exit 0 if $w;
  exec $^X, "-e", $watch, $lead, $look, $looks or do { printf STDERR $none, "exec of $^X: $!"; exit 127 };
}
else { waitpid($between, 0) }
exec @ARGV or exit 127;
'
in_own_group(){   # the command to become -> never returns
  exec perl -e "$LEAD_PL" "$WATCH_PL" "$LEFT_LOOK" "$LEFT_LOOKS" "$@"
}
# A job whose exit is read is started through this: the first process of its group runs the
# command as its child, writes what that exited with to the file named, and exits with it. The
# shell's own copy of a finished job's exit cannot be relied on: the shell drops it once it starts
# another process under the job's number, which a busy Mac hands it again within one run, and its
# wait then finds no such child and returns 127 (claude-config#5345).
EXIT_SH='f=$1; shift; "$@"; rc=$?; printf "%s\n" "$rc" > "$f"; exit "$rc"'
in_own_group_exit(){   # $1 = the file its exit is written to, then the command -> never returns
  in_own_group bash -c "$EXIT_SH" pr-opening-check-job "$@"
}
# What a job started through in_own_group_exit exited with: what its first process wrote down, or
# where that wrote nothing (it was killed, or never ran), what the shell's wait gives, so long as
# that is a failure. A 0 from the wait alone is not read: once the shell has handed the job's
# number to another of its background jobs, the wait answers for that one, so it may never pass a
# job. Where neither holds it, job_rc is empty, job_unread says why, and it returns 1. The caller
# waits on the job itself, by its own name for the pid, with what wait says going to <the file>.wait:
#   wait "$pid" 2> "$file.wait"; job_exit $? "$file"
job_rc=""; job_unread=""
job_exit(){   # $1 = the exit the caller's wait gave, $2 = the file the job's exit was written to
  local w="$1" said
  job_rc=""; job_unread=""
  { read -r job_rc < "$2"; } 2>/dev/null || true
  case "$job_rc" in ''|*[!0-9]*) job_rc="" ;; *) return 0 ;; esac
  said="$(tr '\n' ' ' < "$2.wait" 2>/dev/null | cut -c1-300)"
  if [ -z "$said" ] && [ "$w" = 0 ]; then
    job_unread="nothing wrote down what it exited with, and the 0 the shell's wait gave is not taken as its exit (once the shell hands the number to another of its jobs, the wait answers for that one)"
    return 1
  fi
  if [ -z "$said" ]; then job_rc="$w"; return 0; fi
  job_unread="nothing wrote down what it exited with, and the shell's wait could not read it either (it returned $w and said: ${said% })"
  return 1
}
# A workflow script's job is forgotten once it has been waited on or stopped.
direct_drop(){   # $1 = its pid
  local p kept=""
  for p in $direct_pids; do [ "$p" = "$1" ] || kept="$kept $p"; done
  direct_pids="$kept"
}
stop_group(){   # $1 = a job this shell started in a process group of its own
  local i=0 there
  [ -n "$1" ] || return 0
  # A job that has already ended is signaled by nothing: its number may be any process's by now.
  # What it left running in its group was its watcher's to stop.
  if job_running "$1"; then
    # The group exists only once perl has run setpgrp, so the job's own pid is signalled too.
    kill -TERM -- "-$1" 2>/dev/null; kill -TERM "$1" 2>/dev/null
    while job_running "$1" && [ "$i" -lt 5 ]; do "$SLEEP" 1; i=$((i + 1)); done
    if job_running "$1"; then
      kill -KILL -- "-$1" 2>/dev/null; kill -KILL "$1" 2>/dev/null
    else
      # It ended when asked. A member of its group that did not is killed by the group alone,
      # and only while the number names no process: one there now is not this job.
      there=0; pid_running "$1" || there=$?
      [ "$there" -ne 1 ] || kill -KILL -- "-$1" 2>/dev/null
    fi
  fi
  wait "$1" 2>/dev/null
  return 0
}
stop_started(){   # everything this run started and has not waited on
  local p
  stop_group "$runner_pid"; runner_pid=""
  for p in $direct_pids; do stop_group "$p"; direct_drop "$p"; done
}
write_record(){   # $1 = the state; the lines after it come on stdin
  {
    printf 'state\t%s\n' "$1"
    printf 'branch\t%s\nbase\t%s\t%s\nstarted\t%s\nended\t%s\n' "$branch" "$base" "$base_sha" "$started" "$(now)"
    printf 'pid\t%s\t%s\n' "$$" "$my_began"
    cat
  } | ar_opening_pass_record "$key" "$head"
}
# A group this run started, kept in the record while it runs so that a later run can stop it if
# this one is killed where it can stop nothing itself.
note_group(){   # $1 = the job's pid, which is its group's id
  local began
  began="$(ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ')"; began="${began# }"
  live+="group"$'\t'"$1"$'\t'"$began"$'\n'
}
cleanup(){
  stop_started
  # A run that ends any other way than by writing its result says so in the record it began.
  if [ -n "$rec_mine" ]; then
    rec_mine=""
    printf 'failed\t%s\t%s\n' "the opening check" "it ended before it had finished" | write_record failed || true
    # Its last line, so a reader of the output is not left on a line saying it is still running.
    say "STOPPED: this run was ended before it finished (a signal, or a fault of its own). Everything it started was stopped, and nothing is recorded as passed. Run it again."
  fi
  [ -z "$ci_io" ] || rm -rf "$ci_io"
  ci_io=""
  [ -z "$work" ] || rm -rf "$work"
  work=""
  [ -z "$lock_held" ] || unlock "$lock"
  lock_held=""
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
cannot(){ say "FAILED: $1 Nothing was checked, and nothing is recorded as passed."; exit 2; }

command -v git >/dev/null 2>&1 || cannot "git is not on PATH."
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || cannot "the folder $dir is not inside a git repository."
branch="$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null)" \
  || cannot "the folder $top stands on no branch. Run this from the folder standing on the branch the pull request opens on, or name it with --dir."
[ -n "$base" ] || base="$(default_base "$top" "$branch")"
[ "$branch" != "$base" ] || cannot "the folder $top stands on $base, the base itself, and a pull request opens on a branch of its own."
# The checks read a commit, so what the folder holds beside its commit would be judged by nothing.
dirty="$(git -C "$top" status --porcelain --untracked-files=no 2>/dev/null)" || cannot "git could not say whether $top has changes not committed."
if [ -n "$dirty" ]; then
  cannot "the folder $top has changes that are not committed ($(printf '%s\n' "$dirty" | awk 'NR <= 3 { sub(/^.. /, ""); printf "%s%s", (NR > 1 ? ", " : ""), $0 }')), and the pull request opens on commits. Commit them, then run this again."
fi
fail_add(){ failures+="$1"$'\t'"$2"$'\n'; say "FAILED: $1: $2"; }
unread_add(){ failures+="$1"$'\t'"$2"$'\n'; unread+="$1"$'\n'; say "NOT READ: $1: $2"; }
names_of(){ tr '\n' ',' | sed 's/,$//; s/,/, /g'; }

ci_planned(){
  ci_changed="$(git -C "$top" -c core.quotePath=false diff --name-only --no-renames "$base_sha...$head" 2>&1)" \
    || cannot "git could not say which files $branch at $short changes from origin/$base ($(printf '%s' "$ci_changed" | tr '\n' ' ' | cut -c1-300)), so which of its workflows a pull request would start is not known."
  ci_plan="$(ci_workflows "$top" "$head" --base "$base" --changed - 2>&1 <<< "$ci_changed")" \
    || cannot "the workflows of $branch at $short (.github/workflows) could not be read ($(printf '%s' "$ci_plan" | tr '\n' ' ' | cut -c1-300)), so whether its CI must pass before the pull request opens is not known."
  ci_bound="$CI_CALL"; ci_mark_new "$top"
  ci_startable "$ci_plan" || return 0
  has_ci=1
  ci_files="$(awk -F'\t' '$1 == "run" { print $2 }' <<< "$ci_plan")"
  ci_names="$(printf '%s' "$ci_files" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
}
ci_ready(){
  ci_remote="$(git -C "$top" ls-remote origin "refs/heads/$branch" 2>&1)" \
    || cannot "origin could not be asked which commit its $branch is at ($(printf '%s' "$ci_remote" | tr '\n' ' ' | cut -c1-300)), and this repository's CI ($ci_names) runs only on a commit origin holds."
  ci_origin="$(awk -v ref="refs/heads/$branch" '$2 == ref { print $1; exit }' <<< "$ci_remote")"
  ci_libs \
    || cannot "lib/gh-poll.sh, lib/gh-allowance.sh, lib/merge-read.sh or lib/bounded-run.sh is missing beside this command, or is not the version it reads with, and every look at this repository's CI on GitHub goes through them, each stopped at a bound. Reinstall the hooks with claude-sync pull."
  [ -f "$AHEAD" ] || cannot "lib/merge-ahead.sh is missing beside this command, and this repository's CI ($ci_names) is started through it, the way the merge line starts an ahead run. Reinstall the hooks with claude-sync pull."
  command -v jq >/dev/null 2>&1 || cannot "jq is not on PATH, and GitHub's answers about this repository's CI ($ci_names) are read with it."
}
ci_origin_holds(){
  local at new=""
  [ "$ci_origin" != "$head" ] || return 0
  at="has no branch $branch"; [ -z "$ci_origin" ] || at="has $branch at ${ci_origin:0:7}"
  [ -z "${merged:-}" ] || new=" origin/$base was brought into $branch with a merge commit just now, so $short is a new head (it was ${before:0:7})."
  cannot "origin $at, so it does not hold $short, and this repository's checks are its own CI ($ci_names), which GitHub can merge onto $base and run only once origin holds the commit.$new Push $short from this folder (git -C $top push origin HEAD:$branch), then run this again."
}

ci_out_of_time(){ [ $(( $(clock) - ci_t0 )) -ge "$DEADLINE" ]; }
ci_sleep(){
  local left="$1" step
  while [ "$left" -gt 0 ]; do
    ci_out_of_time && return 1
    step="$left"; [ "$step" -le "$CI_SLICE" ] || step="$CI_SLICE"
    "$SLEEP" "$step"
    left=$(( left - step ))
  done
  ! ci_out_of_time
}
ci_ahead(){
  local run='e="$1"; shift; exec bash "$@" 2>"$e" </dev/null'
  if [ -n "$ci_token" ]; then GH_TOKEN="$ci_token" bounded_run "$CI_CALL" bash -c "$run" _ "$ci_io/ahead.err" "$AHEAD" "$@"
  else bounded_run "$CI_CALL" bash -c "$run" _ "$ci_io/ahead.err" "$AHEAD" "$@"; fi
  case "$BOUNDED_RC" in
    124) printf 'lib/merge-ahead.sh %s did not answer within %ss and was stopped\n' "$1" "$CI_CALL" > "$ci_io/ahead.err" ;;
    125) printf 'lib/merge-ahead.sh %s was not run: the bound on a call of it (%s seconds) is not a whole number above zero\n' "$1" "$CI_CALL" > "$ci_io/ahead.err" ;;
  esac
  [ -z "$BOUNDED_OUT" ] || printf '%s\n' "$BOUNDED_OUT"
  return "$BOUNDED_RC"
}
ci_account(){
  ci_reach
  case "$?" in
    0) return 0 ;;
    75) unread_add "$ci_names" "the look at GitHub was stopped for the allowance kept for merges ($ci_said), so whether it passed on origin/$base plus $short is not known. Run this again once GitHub's allowance has reset" ;;
    1) unread_add "$ci_names" "no account gh is logged in as here could read $ci_slug ($ci_said), so its CI could not be started or read" ;;
    *) unread_add "$ci_names" "GitHub did not answer for $ci_slug ($ci_said), so its CI could not be started or read" ;;
  esac
  return 1
}
ci_failed_jobs(){
  ci_ask api "repos/$ci_slug/actions/runs/$1/jobs?per_page=100&filter=latest" || { printf 'its jobs could not be read (%s)' "$(ci_err)"; return 0; }
  jq -r '[.jobs[]? | select((.conclusion // "") as $c | ["success", "skipped", "neutral"] | index($c) | not) | "\(.name // "a job") (\(.conclusion // .status // "no result"))"] | join(", ")' "$ci_io/ci.out" 2>/dev/null
}
ci_run_of(){ sed -n 's/^.* runs=\([^ ]*\).*$/\1/p' <<< "$1" | tr ',' '\n' | awk -F= -v f="$2" '$1 == f && !got { print $2 "=" $3; got = 1 }'; }
ci_swept(){
  local said n c
  said="$(ci_ahead sweep --repo "$ci_slug" --now "$(clock)" --orphan-age 86400 --retention 86400 --only opening)" \
    || said="$(tr '\n' ' ' < "$ci_io/ahead.err" 2>/dev/null | cut -c1-200)"
  case "$said" in
    "sweep: clean"*|"sweep: off off-file"*) ;;
    "sweep: done "*)
      n="$(sed -n 's/.* deleted=\([0-9]*\).*/\1/p' <<< "$said")"; c="$(sed -n 's/.* canceled=\([0-9]*\).*/\1/p' <<< "$said")"
      [ "${n:-0}" -eq 0 ] && [ "${c:-0}" -eq 0 ] \
        || say "Swept what earlier opening checks left in $ci_slug under merge-line/, as the merge line sweeps its own: branches deleted ${n:-0}, runs canceled ${c:-0}." ;;
    *) say "What earlier opening checks left in $ci_slug under merge-line/ could not be swept this time (${said:-lib/merge-ahead.sh sweep gave no answer}). The next opening check there, or the merge line's own sweep, takes it." ;;
  esac
}
ci_check(){
  local kind file why line wait="$CI_POLL" last="" pending row id how unanswered=0 jobs changed said_wait="" swept="" out rc word what wfarg tree gave detail answer
  while IFS=$'\t' read -r kind file why; do
    case "$kind" in
      skip) line="Not run before the opening: $file: $why, so opening a pull request of this branch would not start it." ;;
      unstartable) line="Not run before the opening: $file: it runs on pull requests and has no workflow_dispatch trigger, so nothing could start it before the opening." ;;
      noahead) line="Not run before the opening: $file: it runs on pull requests and its workflow_dispatch declares no ahead input, so it is never started before a pull request opens." ;;
      new) line="Not run before the opening: $file: it is new on this branch, and GitHub starts a workflow by hand only once it is on the default branch, so nothing could start it before the opening." ;;
      unread) say "Which workflows the default branch holds could not be read from GitHub ($why), so no workflow of this head is counted as new on its branch."; continue ;;
      *) continue ;;
    esac
    notes+="$line"$'\n'; say "$line"
  done <<< "$ci_plan"
  [ -n "$ci_files" ] || return 0
  tree="origin/$base plus $short"
  ci_slug="$(cd "$top" && mt_remote_slug)"
  if ! [[ "$ci_slug" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    unread_add "$ci_names" "origin's address in $top names no GitHub repository as <owner>/<name> (the shapes read are git@github.com:<owner>/<name> and https://github.com/<owner>/<name>), so its CI could not be started or read there"
    return 0
  fi
  work="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-check.XXXXXXXX" 2>/dev/null)" \
    || { work=""; unread_add "$ci_names" "no folder could be made to keep GitHub's answers in, so whether it passed on $tree is not known"; return 0; }
  ci_io="$work"
  ci_account || return 0
  wfarg="$(printf '%s' "$ci_files" | paste -sd , -)"
  while :; do
    while ! ghp_take "$(clock)"; do
      if [ "$said_wait" != "$GHP_WHY" ]; then
        said_wait="$GHP_WHY"
        if [ "$GHP_WHY" = pause ]; then
          say "Waiting $(dur "$GHP_WAIT") before the next look at GitHub: a rate limit pause is in force for every look of this session ($GHP_SAID)."
        else
          say "Waiting $(dur "$GHP_WAIT") before the next look at GitHub: this session's looks a minute are spent (lib/gh-poll.sh)."
        fi
      fi
      ci_sleep "$GHP_WAIT" || { stopped="this repository's CI: ${last:-a look at GitHub}"; return 0; }
    done
    said_wait=""
    out="$(ci_ahead opening --repo "$ci_slug" --base "$base" --head "$head" --workflows "$wfarg" --pid "$$" --now "$(clock)")"; rc=$?
    if [ "$rc" -eq 124 ]; then
      unread_add "$ci_names" "lib/merge-ahead.sh opening did not answer within ${CI_CALL}s and was stopped, so whether it passed on $tree is not known. Run this again: it reads the run that call started, where it started one"
      return 0
    fi
    if [ -z "$swept" ]; then
      swept=1
      case "$out" in "opening: off off-file"*) ;; *) ci_swept ;; esac
    fi
    answer="$(grep -m1 '^opening: ' <<< "$out")"
    word="${answer#opening: }"; word="${word% calls=*}"
    kind="${word%% *}"; what="${word#* }"; [ "$what" != "$word" ] || what=""
    [ "$rc" -eq 0 ] && [ -n "$answer" ] || kind=""
    case "$kind" in failed|canceled)
      while IFS= read -r file; do
        row="$(ci_run_of "$answer" "$file")"; id="${row%%=*}"
        case "${row#*=}" in queued|in_progress|requested|waiting|pending) [[ ! "$id" =~ ^[0-9]+$ ]] || kind=running ;; esac
      done <<< "$ci_files" ;;
    esac
    case "$kind" in
      started|running)
        unanswered=0; ghp_answered
        pending=""
        while IFS= read -r file; do
          row="$(ci_run_of "$answer" "$file")"; id="${row%%=*}"; how="${row#*=}"
          if ! [[ "$id" =~ ^[0-9]+$ ]]; then pending+="${pending:+, }$file (started, no run listed yet)"
          elif [ "$how" = success ]; then pending+="${pending:+, }$file run $id (passed)"
          else pending+="${pending:+, }$file run $id (${how:-no status})"; fi
        done <<< "$ci_files"
        changed=0; [ "$pending" = "$last" ] || changed=1
        last="$pending"
        say "STILL RUNNING: this repository's CI on $tree: $pending."
        wait="$(ghp_next_interval "$wait" "$CI_POLL" "$CI_POLL_MAX" "$changed")"
        ci_sleep "$wait" || { stopped="this repository's CI: $pending"; return 0; }
        continue ;;
      passed|failed|canceled)
        ghp_answered
        while IFS= read -r file; do
          row="$(ci_run_of "$answer" "$file")"; id="${row%%=*}"; how="${row#*=}"
          if ! [[ "$id" =~ ^[0-9]+$ ]]; then
            unread_add "$file" "the merge line's answer names no run of it on $tree ($word), so whether it passed is not known"
          elif [ "$how" = success ]; then
            ci_passed+="${ci_passed:+, }$file run $id"
            line="$file passed on $tree as run $id (https://github.com/$ci_slug/actions/runs/$id)."
            notes+="$line"$'\n'; say "$line"
          else
            jobs="$(ci_failed_jobs "$id")"
            [ "$how" != cancelled ] || jobs="${jobs:-no job of it is listed as failed}. GitHub ends a run as cancelled when a job outgrows its own time limit, as well as when somebody or a newer run cancels it, and no sweep on this Mac canceled this one, so it is read as this branch's until a run of that tree passes"
            fail_add "$file" "run $id of $tree ended as ${how:-no result}: ${jobs:-no job of it is listed as failed}. https://github.com/$ci_slug/actions/runs/$id Where the failure is not this branch's (a flaky job, a runner that died), run its failed jobs again with gh run rerun $id --repo $ci_slug --failed, then run this check again, which reads that run while its branch under merge-line/ stands and starts the workflow again once a sweep has taken the branch"
          fi
        done <<< "$ci_files"
        [ "$kind" = passed ] || [ -n "$failures" ] || unread_add "$ci_names" "the merge line answered $kind and named no run that did not pass ($word), so nothing is counted as passed"
        return 0 ;;
      conflict)
        unread_add "$ci_names" "origin/$base as GitHub holds it now and $short do not merge ($what), so there is no merged tree to test. Run this again: it fetches origin/$base and brings it in first"
        return 0 ;;
      off)
        case "$what" in
          off-file*) unread_add "$ci_names" "the merge line is switched off on this Mac (the file OFF in ${MWR_LINE_DIR:-$HOME/.claude/state/merge-line}), and its ahead start is the only way this repository's CI runs before a pull request opens, so nothing was started and nothing passed" ;;
          nothing-to-merge*) unread_add "$ci_names" "origin/$base as GitHub holds it already holds $short, so a pull request of it has nothing to test and no run could pass" ;;
          *) unread_add "$ci_names" "the merge line would not build $tree ($what), so no run of it could pass" ;;
        esac
        return 0 ;;
      unreadable)
        case "$what" in
          allowance-floor*)
            unread_add "$ci_names" "the look at GitHub was stopped for the allowance kept for merges, so whether it passed on $tree is not known. Run this again once GitHub's allowance has reset"
            return 0 ;;
        esac
        gave="GitHub did not answer the merge line's calls"; detail="$what" ;;
      *)
        gave="the merge line's script gave no answer this check could read"
        if [ "$rc" -ne 0 ]; then detail="it exited $rc: $(head -c 200 "$ci_io/ahead.err" 2>/dev/null | tr '\n' ' ')"; detail="${detail%: }"
        else detail="it said: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"; fi ;;
    esac
    unanswered=$(( unanswered + 1 ))
    if [ "$unanswered" -ge "$CI_UNANSWERED" ]; then
      unread_add "$ci_names" "$gave on $unanswered looks in a row ($detail), so whether it passed on $tree is not known"
      return 0
    fi
    ci_sleep "$wait" || { stopped="this repository's CI: ${last:-a look at GitHub}"; return 0; }
  done
}
ci_trial_run(){
  head="$before"; short="${head:0:7}"
  failures=""; unread=""; notes=""; stopped=""; merged=""
  has_ci=""; ci_plan=""; ci_files=""; ci_names=""; ci_origin=""
  ci_planned
  [ -n "$ci_files" ] || cannot "no workflow of $branch at $short is one a pull request of it would start that takes the merge line's ahead start, so there is nothing to try."
  ci_ready
  ci_origin_holds
  say "TRIAL: this repository's own CI ($ci_names), on origin/$base plus $short as the merge line starts it. Nothing is recorded: a trial is never read by the gate as a pass."
  ci_check
  [ -z "$stopped" ] || fail_add "the trial" "STOPPED after $(dur "$DEADLINE"), the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on $stopped. The run goes on at GitHub"
  [ -z "$work" ] || rm -rf "$work"
  if [ -n "$failures" ]; then
    say "TRIAL FAILED: $(printf '%s' "$failures" | cut -f1 | names_of) did not pass on origin/$base plus $short. What each said is in the lines above. Nothing is recorded."
    exit 1
  fi
  say "TRIAL PASSED: this repository's CI passed on origin/$base plus $short ($ci_passed). Nothing is recorded, so the opening check is still to be run before the pull request opens."
  exit 0
}

my_began="$(ps -o lstart= -p "$$" 2>/dev/null | tr -s ' ')"; my_began="${my_began# }"

# --- 1. the base, brought in ---
if ! fetched="$(git -C "$top" fetch --quiet --no-tags origin "+refs/heads/$base:refs/remotes/origin/$base" 2>&1)"; then
  cannot "origin's $base could not be fetched ($(printf '%s' "$fetched" | tr '\n' ' ' | cut -c1-300)), so the branch could not be brought up to date with it."
fi
base_sha="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$base^{commit}" 2>/dev/null)" || cannot "origin's $base could not be read after fetching it."
before="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" || cannot "the folder $top has no commit."
[ -z "$ci_trial" ] || ci_trial_run
merged=""
if ! git -C "$top" merge-base --is-ancestor "$base_sha" "$before" 2>/dev/null; then
  if ! mergesaid="$(GIT_MERGE_AUTOEDIT=no git -C "$top" merge --quiet --no-edit "origin/$base" 2>&1)"; then
    clash="$(git -C "$top" diff --name-only --diff-filter=U 2>/dev/null | tr '\n' ' ')"
    git -C "$top" merge --abort >/dev/null 2>&1 || true
    if [ -n "$clash" ]; then
      cannot "origin's $base (${base_sha:0:7}) does not merge into $branch cleanly: both changed ${clash% }. The merge was undone and the branch is as it was. Merge origin/$base by hand, settle each file, commit, then run this again."
    fi
    cannot "origin's $base (${base_sha:0:7}) could not be merged into $branch ($(printf '%s' "$mergesaid" | tr '\n' ' ' | cut -c1-300)). The branch is as it was."
  fi
  merged=1
fi
head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" || cannot "the folder $top has no commit."
short="${head:0:7}"
key="$(ar_repo_key "$top")" || key=""
[ -n "$key" ] || cannot "the repository at $top could not be keyed, so nowhere to record the result is known."
rec="$(ar__opening_pass_file "$key" "$head")"
out_dir="$AR_STATE_DIR/opening-check-output/$key"
has_checks=""; needed "$top" && has_checks=1
has_ci=""; ci_plan=""; ci_files=""; ci_names=""; ci_origin=""
if [ -z "$has_checks" ]; then
  ci_planned
  ci_hold_read "$top" || cannot "whether $branch at $short is held on a pull request workflow nothing can run before the opening could not be read: $ci_hold_why."
  if [ -n "$ci_hold" ]; then
    while IFS= read -r held_line; do say "$held_line"; done <<< "$(ci_held_words)"
    say "FAILED: $branch at $short is not ready to open: $(ci_unready "$ci_plan" | grep -c .) of its pull request workflows cannot be run before the opening, and $ci_hold_slug has held an opening on each since $ci_hold_since (lib/pr-opening-hold.tsv, claude-config#5694). No CI was started and nothing is recorded as passed. Add the trigger to each with a new commit, then run this again."
    exit 1
  fi
  [ -z "$ci_files" ] || ci_ready
fi
records=""; { [ -n "$has_checks" ] || [ -n "$has_ci" ]; } && records=1

# --- the head's record, read and written under a lock ---
# Two runs started together would each read that nothing is running before either wrote that it
# is, so the read and the write are one step: only one run can make the lock's folder.
# The lock is lib/pid-lock.sh's: a file naming its holder, taken over only once that holder has
# gone, and then by one waiter at a time, so a lock another run has just taken is never removed.
lock="$rec.lock"
mkdir -p "${lock%/*}" 2>/dev/null || cannot "the folder the record of $branch at $short is kept in, ${lock%/*}, could not be made."
take_pid_lock "$lock" "$LOCK_SECONDS"
case "$?" in
  0) lock_held=1 ;;
  1) unread="$(pid_lock_unread_sentence)"
     cannot "another opening check of $branch at $short holds the lock on its record, and still held it after $(dur "$LOCK_SECONDS"). A lock is held only while a run reads the record and writes that it is running, and one whose holder has gone is taken over.${unread:+ $unread} If no opening check of $short is running, $(pid_lock_remove_words "$lock"), then run this again." ;;
  *) cannot "the lock on the record of $branch at $short could not be written beside it ($lock), so the record could not be read and written as one step." ;;
esac
load "$head"
if [ "$(field state)" = running ] && alive; then
  say "Another opening check of $branch at $short is already running (process $(field pid | cut -f1)), so this one starts nothing. Wait for that one."
  exit 3
fi
# What runs killed outright left in this repository, on this head or an earlier one.
reaped=""
mine_body="$rbody"; mine_how="$rhow"
for f in "${rec%/*}"/*; do
  [ -f "$f" ] || continue
  name="${f##*/}"
  case "$name" in *[!0-9a-f]*) continue ;; esac
  case "${#name}" in 40|64) ;; *) continue ;; esac
  IFS= read -r first < "$f" 2>/dev/null || continue
  [ "$first" = "state"$'\t'"running" ] || continue
  load "$name"
  [ "$rhow" -eq 0 ] || continue
  alive && continue
  if [ "$name" = "$head" ]; then
    reap_left && reaped=1
    settle_stopped "$name" || true
    continue
  fi
  # Another head's record, under that head's own lock, asked for once: a holder is a run or a
  # verdict of that head, which settles it itself.
  take_pid_lock "$f.lock" 0 || continue
  load "$name"
  if [ "$rhow" -eq 0 ] && [ "$(field state)" = running ] && ! alive; then
    reap_left && reaped=1
    settle_stopped "$name" || true
  fi
  unlock "$f.lock"
done
rbody="$mine_body"; rhow="$mine_how"
# A pass made against another base is not renewed: the checks run again, against this one.
already=""
[ "$rhow" -eq 0 ] && [ "$(field state)" = passed ] && [ "$(field base | cut -f1)" = "$base" ] && already=1
if [ -n "$records" ] && [ -n "$already" ]; then
  { awk -F'\t' '$1 != "confirmed"' <<< "$rbody"; printf 'confirmed\t%s\n' "$(now)"; } | ar_opening_pass_record "$key" "$head" \
    || say "The pass recorded for $short could not be renewed in its record, so it stands only for 24 hours from when it was made."
elif [ -n "$records" ]; then
  [ -z "$ci_files" ] || ci_origin_holds
  : | write_record running || cannot "the record of $branch at $short could not be written under the lessons review's state folder, or no secret could be made to sign it under, so a pass could not be recorded."
  rec_mine=1
fi
unlock "$lock"; lock_held=""
# Records, kept output and locks nobody has written for RECORD_KEEP_DAYS, removed here so the
# folders do not grow for ever. A takeover killed midway leaves an empty folder beside its lock.
find "${rec%/*}" -type f -mtime "+$RECORD_KEEP_DAYS" -delete 2>/dev/null || true
find "$out_dir" -type f -mtime "+$RECORD_KEEP_DAYS" -delete 2>/dev/null || true
find "${rec%/*}" -mindepth 1 -maxdepth 1 -type d -name '*.lock.break' -mtime "+$RECORD_KEEP_DAYS" -exec rmdir {} + 2>/dev/null || true

what="the lessons review"
[ -n "$has_checks" ] && [ -z "$already" ] && what="the whole repository checks and the lessons review"
[ -n "$has_ci" ] && [ -z "$already" ] && what="this repository's own CI (${ci_names:-no workflow of which a pull request of this branch would start})${ci_names:+, on origin/$base plus $short as the merge line starts it,} and the lessons review"
say "STARTED: checking $branch at $short against origin/$base (${base_sha:0:7}): $what. It ends its own run after $(dur "$DEADLINE")."
[ -z "$merged" ] || say "origin/$base was brought into $branch with a merge commit, so the head is now $short (it was ${before:0:7}). Push it before the pull request opens."
[ -z "$reaped" ] || say "It stopped what an earlier run of this repository left running when it was killed, and removed the clones that run made."

out_of_time(){ [ $(( $(date +%s) - t0 )) -ge "$DEADLINE" ]; }
failures=""     # one line a failed check: <name><TAB><why>
unread=""       # the names of those among them whose exit could not be read, one a line
main_red=""     # one line a suite failing on the base too: <path><TAB><base><TAB><its commit>
notes=""
stopped=""

# --- the lessons review, asked now so it runs beside the suites ---
review_rc=""; review_said=""
review_args=(check --gate push --dir "$top" --sha "$head" --branch "$branch")
[ -z "$base_named" ] || review_args+=(--base-ref "origin/$base")
review_ask(){
  if [ ! -f "$REVIEW" ]; then review_rc=127; review_said="$REVIEW is missing"; return 0; fi
  review_said="$(PR_REVIEW_READ="" bash "$REVIEW" "${review_args[@]}" 2>&1 </dev/null)"; review_rc=$?
}
review_ask

# --- 2 and 3. the whole repository checks, on a clone of the head ---
clone_at(){   # $1 = a new folder, $2 = the commit to stand on -> 0 once it is a checkout of it
  local common url
  git init -q "$1" >/dev/null 2>&1 || return 1
  common="$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  [ -n "$common" ] && [ -d "$common/objects" ] || return 1
  printf '%s\n' "$common/objects" > "$1/.git/objects/info/alternates" || return 1
  # Told what is published, as the checkouts suites are written for are: where origin is, the base
  # as origin's branch, and that branch as origin's default. A repository that knows no remote
  # reads the whole history as new work.
  url="$(git -C "$top" config --get remote.origin.url 2>/dev/null)"
  [ -z "$url" ] || git -C "$1" remote add origin "$url" >/dev/null 2>&1 || return 1
  git -C "$1" update-ref "refs/remotes/origin/$base" "$base_sha" >/dev/null 2>&1 || return 1
  git -C "$1" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$base" >/dev/null 2>&1 || return 1
  git -C "$1" checkout -q --detach "$2" >/dev/null 2>&1
}
# A clone's own push gate, asked for its listing of that clone and, in the same call, for what its
# floor comes to against that listing (SCANNERS_FLOOR=1, claude-config#5161): a gate that knows the
# question adds FLOOR- lines, an older one lists alone. The command it is handed is joined from its
# words, so nothing reading this file takes the line for one that sends.
gate_listing(){   # $1 = a clone, $2 = a name for its files in $work -> the listing; exits as the gate did
  python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": " ".join(("git", "push", "origin", "HEAD"))}, "cwd": sys.argv[1]}))' "$1" > "$work/push.$2.json" 2>/dev/null
  (cd "$1" && SCANNERS_LIST=1 SCANNERS_FLOOR=1 bash "$1/payload/hooks/scanners-before-push.sh" < "$work/push.$2.json" 2> "$work/list.$2.err")
}
# What a gate said is wrong with its floor, as a person reads it, from its FLOOR- lines on stdin.
floor_words(){
  sed -e 's/^FLOOR-UNNAMED /add /' -e 's/^FLOOR-UNSELECTED /take out /' -e 's/^FLOOR-NOT-JUDGED /not judged: /' | tr '\n' ',' | sed 's/,$//; s/,/, /g'
}
# The head's own runner, dealt the chosen suites as part 1 of 2 and run on that part, so each is
# judged exactly as a run of the checks judges it. Started in a process group of its own, so a
# stop takes every suite it started with it.
runner_deal(){   # $1 = a clone, $2 = a file of suite paths, $3 = where the deal goes -> 0 once dealt
  runner_list "$1" "$3" && runner_deal_from "$2" "$3"
}
# Every suite the runner deals, as it deals them, into <where>.all; what it said into <where>.err.
runner_list(){   # $1 = a clone, $2 = where the deal goes
  local runner="$1/payload/hooks/run-all-tests.sh"
  (cd "$1" && HOOK_TESTS_ROOT="$1" HOOK_TESTS_DEAL=1 HOOK_TESTS_SLOT=0 bash "$runner") > "$2.all" 2> "$2.err" </dev/null
}
runner_deal_from(){   # $1 = a file of suite paths, $2 = where the deal goes, beside its listing
  awk -F'\t' 'FILENAME == ARGV[1] { if ($0 != "") { mine[$0] = 1; want++ } ; next }
    NF >= 2 && $1 ~ /^[0-9]+$/ { print (($2 in mine) ? 1 : 2) "\t" $2; if ($2 in mine) got++ }
    END { if (got != want) exit 3 }' "$1" "$2.all" > "$2"
}
# WHAT READS THE BRANCH'S CHANGES (claude-config#5515). The push gate lists the suites that scan the
# whole tree. CI runs every other suite on the head as well, and nothing else is certain to have
# run one of them on this head first, so the listed suites are joined by every suite the head's
# runner deals that the branch changes, and every one that names a file the branch changes or
# deletes, by lib/touched-suites.sh's rule. Whether main changed the suite makes no difference: a
# suite main changed since the branch was cut is one of them, read as the merged head holds it.
# Two more picks join them for what naming a file cannot see: a suite that reaches a suite the
# branch changes through a pattern of suite names, and a suite marked to run when a folder the
# branch changes does (folder_pick, A SUITE THAT READS A WHOLE FOLDER).
# What the branch changes is read from where it left the base it now holds, so a file the merge
# brought in from main is not the branch's.
# Adds to $work/chosen and sets touched_n to how many it added; returns 1 with touched_why saying
# what could not be read.
touched_n=0; touched_why=""; k_listed=0
# The head's deal: the suites the gate lists and those that read what the branch changes. A pick
# that could not be read fails the check by name and leaves the listed suites to run, so every
# failure comes back in one round. Returns 1 only when the runner could not deal.
head_deal(){
  k_listed="$k"
  runner_list "$wt" "$work/deal" || return 1
  touched_add "$wt" "$work/deal.all" \
    || fail_add "the suites that read what the branch changes" "$touched_why, so none of them was run, only the $k_listed the push gate lists"
  k="$(grep -c . "$work/chosen" || true)"; k="${k:-0}"
  runner_deal_from "$work/chosen" "$work/deal"
}
# THE CEILING. A run stopped at its deadline counts nothing, so suites that cannot fit are refused
# before any starts rather than run until stopped. Their cost is the sum of the seconds the
# runner's own deal records for each, and a cost past SUITE_CEILING is refused naming it and the
# deadline that would fit, never cut down to what fits.
ceiling_said=""
over_ceiling(){
  local cost need top
  cost="$(awk -F'\t' 'FILENAME == ARGV[1] { if ($0 != "") mine[$0] = 1; next } NF >= 3 && ($2 in mine) && $3 ~ /^[0-9]+$/ { s += $3 } END { print s + 0 }' "$work/chosen" "$work/deal.all" 2>/dev/null)"
  case "$cost" in ''|*[!0-9]*) return 1 ;; esac
  [ "$cost" -gt "$SUITE_CEILING" ] || return 1
  # The deadline that would fit: the cost over SUITES_AT_ONCE, a quarter more, in whole minutes.
  need=$(( (cost * 5 / 4 / SUITES_AT_ONCE + 59) / 60 * 60 ))
  [ "$need" -gt "$DEADLINE" ] || need=$(( DEADLINE + 600 ))
  top="$(awk -F'\t' 'FILENAME == ARGV[1] { if ($0 != "") added[$0] = 1; next } ($1 in added) && $2 ~ /^names / { f = substr($2, 7); sub(/, which .*/, "", f); sub(/ by the pattern .*/, "", f); sub(/ by its mark$/, "", f); n[f]++ }
    END { for (f in n) print n[f] "\t" f }' "$work/touched/added" "$work/touched/chosen" 2>/dev/null | LC_ALL=C sort -k1,1nr -k2,2 | head -n 3 | awk -F'\t' '{ printf "%s%s (%s)", (NR > 1 ? ", " : ""), $2, $1 }')"
  ceiling_said="the $k suites chosen ($k_listed the push gate lists, $touched_n more picked for what this branch changes${top:+, most of them for $top}) took $(dur "$cost") one after another when last measured on this Mac, past the $(dur "$SUITE_CEILING") a run of $(dur "$DEADLINE") takes on (PR_OPENING_CHECK_SUITE_SECONDS). So none was run, rather than stopping them at the deadline with nothing counted. To run them all, run this again with PR_OPENING_CHECK_DEADLINE_SECONDS=$need ($(dur "$need"))"
  return 0
}
# touched_suites_pick in one folder, with what it could not name said as a note.
pick_in(){   # $1 = the clone, $2 = the folder
  local rc=0 s gone l
  touched_suites_pick "$2" "$1" "this branch" || rc=$?
  case "$rc" in
    0) ;;
    2) touched_why="the files the branch changed could not be named against the tree at $short"; return 1 ;;
    3) touched_why="the files the branch deleted could not be named against the tree it left origin/$base at"; return 1 ;;
    *) touched_why="the suites at $short could not be read to tell which name a file the branch changed"; return 1 ;;
  esac
  while IFS=$'\t' read -r s gone; do
    [ -n "$s" ] || continue
    case $'\n'"$notes" in *$'\n'"Which suites read $s"[,\ ]*) continue ;; esac
    if [ -n "$gone" ]; then l="Which suites read $s, which this branch deletes, could not be told: another file in the tree it was deleted from has a path ending the same way, so no suite can name it alone."
    else l="Which suites read $s could not be told: another file in the tree has a path ending the same way, so no suite can name it alone."; fi
    notes+="$l"$'\n'; say "$l"
  done < "$2/cannot"
}
# A SUITE THAT READS A WHOLE FOLDER (claude-config#5482), such as every mod under payload/mods, names
# no file a branch changes, so no pick above sees it, and the branch's builder has no file name
# to find it by. Such a suite says so on a line that begins with its mark and a folder, from the
# root of the repository: `OPENING_CHECK_WHEN_CHANGED="payload/mods/"`, one line for each folder.
# It is run here when the branch changes or deletes a file under one of them. The mark is read from
# each suite's whole text, as the push gate reads OPENING_CHECK_ONLY: a line that begins with it
# cannot be a comment. Writes <suite><TAB>names <folder> by its mark, into <folder>/folder.
folder_pick(){   # $1 = the clone, $2 = the folder holding suites, changed and deleted
  local d="$2"
  : > "$d/folder" 2>/dev/null || { touched_why="no file could be made to pick the suites that read a whole folder in"; return 1; }
  cat "$d/changed" "$d/deleted" > "$d/folder.files" 2>/dev/null || { touched_why="what the branch changed could not be read to pick the suites that read a whole folder"; return 1; }
  [ -s "$d/folder.files" ] || return 0
  sed "s|^|$1/|" "$d/suites" | tr '\n' '\0' | LC_ALL=C xargs -0 awk -v root="$1/" '
    FILENAME == ARGV[1] { if ($0 != "") f[++nf] = $0; next }
    FNR == 1 { done = 0 }
    done { next }
    /^[[:space:]]*OPENING_CHECK_WHEN_CHANGED=["\047]?[^"\047[:space:]]/ {
      v = $0; sub(/^[[:space:]]*OPENING_CHECK_WHEN_CHANGED=["\047]?/, "", v); sub(/["\047[:space:]].*$/, "", v)
      if (v !~ /\/$/) v = v "/"
      for (i = 1; i <= nf; i++) if (substr(f[i], 1, length(v)) == v) { print substr(FILENAME, length(root) + 1) "\tnames " v " by its mark"; done = 1; break }
    }' "$d/folder.files" > "$d/folder" \
    || { touched_why="the suites at $short could not be read for a mark naming a folder the branch changes"; return 1; }
}
touched_add(){   # $1 = the clone, $2 = the runner's listing
  local d="$work/touched" mb
  touched_n=0; touched_why=""
  mkdir -p "$d" 2>/dev/null || { touched_why="no folder could be made to pick them in"; return 1; }
  mb="$(git -C "$1" merge-base "$base_sha" "$head" 2>/dev/null)" || { touched_why="the point where $short left origin/$base could not be found"; return 1; }
  git -C "$1" ls-tree -r --name-only "$head" > "$d/tree" 2>/dev/null || { touched_why="the tree at $short could not be listed"; return 1; }
  git -C "$1" diff --name-only --no-renames --diff-filter=d "$mb" "$head" > "$d/changed" 2>/dev/null || { touched_why="what the branch changed could not be listed"; return 1; }
  git -C "$1" diff --name-only --no-renames --diff-filter=D "$mb" "$head" > "$d/deleted" 2>/dev/null || { touched_why="what the branch deleted could not be listed"; return 1; }
  if [ -s "$d/deleted" ]; then
    git -C "$1" ls-tree -r --name-only "$mb" > "$d/tree.base" 2>/dev/null || { touched_why="the tree the branch deleted files from (${mb:0:7}) could not be listed"; return 1; }
  fi
  awk -F'\t' 'NF >= 2 && $1 ~ /^[0-9]+$/ { print $2 }' "$2" > "$d/suites" 2>/dev/null || { touched_why="the runner's list of its suites could not be read"; return 1; }
  # Every suite the branch changes, and every suite that names a file it changes or deletes.
  mkdir -p "$d/reads" 2>/dev/null || { touched_why="no folder could be made to pick them in"; return 1; }
  cp "$d/tree" "$d/changed" "$d/deleted" "$d/reads/" 2>/dev/null && { [ ! -f "$d/tree.base" ] || cp "$d/tree.base" "$d/reads/"; } \
    && cp "$d/suites" "$d/reads/paths" 2>/dev/null || { touched_why="what the branch changed could not be copied to pick from"; return 1; }
  pick_in "$1" "$d/reads" || return 1
  # And those that reach a changed suite through a pattern of suite names, such as test-foo-*.sh,
  # which names no path. A pattern must name something past `test-`: a bare test-*.sh is a suite
  # reading every suite, which the push gate runs whenever a suite changes, and is written in many
  # a fixture besides.
  awk 'FILENAME == ARGV[1] { s[$0] = 1; next } ($0 in s)' "$d/suites" "$d/changed" > "$d/changed.suites" \
    || { touched_why="the suites the branch changes could not be read"; return 1; }
  : > "$d/pattern"
  if [ -s "$d/changed.suites" ]; then
    awk -F/ '{ print $NF }' "$d/changed.suites" > "$d/names" \
      && sed "s|^|$1/|" "$d/suites" | tr '\n' '\0' | xargs -0 awk -v root="$1/" '
        FILENAME == ARGV[1] { if ($0 != "") want[$0] = 1; next }
        FNR == 1 { done = 0; me = FILENAME; sub(/.*\//, "", me) }
        done { next }
        { line = $0
          while (match(line, /test-[A-Za-z0-9_.-]+\*[A-Za-z0-9_.*-]*\.sh/)) {
            g = substr(line, RSTART, RLENGTH); line = substr(line, RSTART + RLENGTH)
            re = g; gsub(/\./, "\\.", re); gsub(/\*/, "[^/]*", re); re = "^" re "$"
            for (n in want) if (n != me && n ~ re) { print substr(FILENAME, length(root) + 1) "\tnames " n " by the pattern " g; done = 1; break }
            if (done) break
          } }' "$d/names" > "$d/pattern" \
      || { touched_why="the suites at $short could not be read for a pattern naming a suite the branch changes"; return 1; }
  fi
  folder_pick "$1" "$d" || return 1
  cat "$d/reads/chosen" "$d/pattern" "$d/folder" | LC_ALL=C sort -u -t "$(printf '\t')" -k1,1 > "$d/chosen" \
    || { touched_why="the suites picked could not be read"; return 1; }
  awk -F'\t' 'FILENAME == ARGV[1] { have[$0] = 1; next } $1 != "" && !($1 in have) { print $1 }' "$work/chosen" "$d/chosen" > "$d/added" || { touched_why="the suites picked could not be added to the ones the gate lists"; return 1; }
  touched_n="$(grep -c . "$d/added" || true)"; touched_n="${touched_n:-0}"
  cat "$work/chosen" "$d/added" | LC_ALL=C sort -u > "$d/all" && mv "$d/all" "$work/chosen" || { touched_why="the suites picked could not be added to the ones the gate lists"; return 1; }
}
runner_start(){   # $1 = a clone, $2 = the deal, $3 = where its output goes, $4 = where its exit goes -> sets runner_pid
  local runner="$1/payload/hooks/run-all-tests.sh"
  (cd "$1" && in_own_group_exit "$4" env -u HOOK_TESTS_DEAL \
    HOOK_TESTS_ROOT="$1" HOOK_TESTS_DEALT="$2" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=2 HOOK_TESTS_SLOT=0 \
    HOOK_TESTS_UNMEASURED_FILE="$2.still" bash "$runner") > "$3" 2>&1 </dev/null &
  runner_pid=$!
}
# How many suites have ended. The runner says so in a progress line as each ends and prints its
# result lines only once all have, so the newest progress line is read, and the result lines only
# where a runner prints no progress.
finished_in(){
  local n
  n="$(sed -n 's/^run-all-tests progress: \([0-9][0-9]*\) of [0-9][0-9]* suite(s) finished.*/\1/p' "$1" 2>/dev/null | tail -n 1)"
  [ -n "$n" ] || n="$(grep -c -E '^  (ok|FAIL|NOT RUN|UNMEASURED) ' "$1" 2>/dev/null || true)"
  printf '%s' "${n:-0}"
}
# Waits for the runner, saying it is alive every BEAT. Returns 1 when the deadline came first.
runner_wait(){   # $1 = its output, $2 = how many suites, $3 = what is running, for the line
  local said now
  said="$(date +%s)"
  while job_running "$runner_pid"; do
    if out_of_time; then return 1; fi
    now="$(date +%s)"
    if [ $(( now - said )) -ge "$BEAT" ]; then
      say "STILL RUNNING: $3, $(finished_in "$1") of $2 finished."
      said="$now"
    fi
    "$SLEEP" "$POLL"
  done
  return 0
}

# What the runner's report says of one suite. It names a suite by its file name, on a result line
# two spaces in; what a failed suite said of its failures follows, ten spaces in, up to the next
# result line: each FAIL line the suite printed, then a line saying how many it left out, if any.
failed_names(){   # $1 = the runner's output -> <status><TAB><suite's file name><TAB><its line>
  awk '/^  (FAIL|UNMEASURED) / { print $1 "\t" $2 "\t" $0 } /^  NOT RUN / { print "NOT RUN\t" $3 "\t" $0 }' "$1" 2>/dev/null
}
status_in(){   # $1 = the runner's output, $2 = a suite's file name -> ok, FAIL, UNMEASURED, NOT RUN, or nothing
  awk -v nm="$2" '/^  (ok|FAIL|UNMEASURED) / && $2 == nm { print $1; exit } /^  NOT RUN / && $3 == nm { print "NOT RUN"; exit }' "$1" 2>/dev/null
}
lines_in(){   # -> how many result lines the report holds for a suite of that file name
  awk -v nm="$2" '(/^  (ok|FAIL|UNMEASURED) / && $2 == nm) || (/^  NOT RUN / && $3 == nm) { c++ } END { print c + 0 }' "$1" 2>/dev/null
}
tally_in(){   # -> how many checks its FAIL line counts as failed, where it carries a count
  awk -v nm="$2" '/^  FAIL / && $2 == nm { if ($3 ~ /^[0-9]+$/ && $4 == "passed," && $5 ~ /^[0-9]+$/ && $6 ~ /^failed,?$/) print $5; exit }' "$1" 2>/dev/null
}
no_result_in(){   # -> 0 when the runner names it among the suites that printed no result line
  awk -v nm="$2" '/^NO RESULT LINE from:/ { sub(/^NO RESULT LINE from:/, ""); n = split($0, a, " "); for (i = 1; i <= n; i++) if (a[i] == nm) found = 1 }
    END { exit found ? 0 : 1 }' "$1" 2>/dev/null
}
checks_in(){   # $3 = the clone it ran in -> each check that failed, one a line, the clone read as <clone>
  awk -v nm="$2" -v root="$3" '
    /^  (ok|FAIL|UNMEASURED|NOT RUN) / { on = ($1 == "FAIL" && $2 == nm); next }
    on && !/^          / { on = 0 }
    on && /^ +(FAIL|not ok)/ {
      sub(/^ +/, "")
      while (root != "" && (i = index($0, root)) > 0) $0 = substr($0, 1, i - 1) "<clone>" substr($0, i + length(root))
      print
    }' "$1" 2>/dev/null
}
checks_cut_in(){   # -> 0 when the runner said it left some of the suite's failed checks out
  awk -v nm="$2" '
    /^  (ok|FAIL|UNMEASURED|NOT RUN) / { on = ($1 == "FAIL" && $2 == nm); next }
    on && !/^          / { on = 0 }
    on && /^ +\.\.\.and [0-9]+ more failure\(s\)/ { found = 1 }
    END { exit found ? 0 : 1 }' "$1" 2>/dev/null
}
# Whether a failed suite's run can be compared with another run of it. Returns 0 when it cannot,
# with not_read saying why; otherwise 1, with checks holding the checks that failed in it. Called
# as it is, never in a substitution, which would keep both to itself.
checks=""; not_read=""
unreadable(){   # $1 = the runner's output, $2 = the suite's file name, $3 = the clone, $4 = where it ran, in words
  local tally n
  checks=""; not_read=""
  tally="$(tally_in "$1" "$2")"
  if [ -z "$tally" ] || no_result_in "$1" "$2"; then
    not_read="its run $4 printed no result line, so what failed in it is not known"; return 0
  fi
  checks="$(checks_in "$1" "$2" "$3")"
  if checks_cut_in "$1" "$2"; then
    not_read="the runner named not every check that failed in its run $4"; return 0
  fi
  n="$(printf '%s' "$checks" | grep -c . || true)"
  if [ "${n:-0}" -lt "$tally" ] || [ "${n:-0}" -eq 0 ]; then
    not_read="its run $4 counts $tally failed and names ${n:-0} of them, so not every failure in it can be compared"; return 0
  fi
  case "$checks" in
    *SUITE_WALL_TIMEOUT*) not_read="it was stopped at its wall clock $4, before it had finished, so what it would have found is not known"; return 0 ;;
  esac
  return 1
}

kept=""
if [ -n "$has_checks" ] && [ -n "$already" ]; then
  say "The whole repository checks already passed on $short, so they are not run again."
elif [ -n "$has_checks" ]; then
  work="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-check.XXXXXXXX" 2>/dev/null)" || { work=""; cannot "no folder could be made to run the checks in."; }
  # Spelled as a checkout is, with every link resolved and no doubled slash. A suite that compares
  # paths fails in a folder spelled any other way, and fails the same way in the clone of the base,
  # which would be read below as main being red.
  work_real="$(cd "$work" 2>/dev/null && pwd -P)" || work_real=""
  [ -n "$work_real" ] || cannot "the folder made to run the checks in, $work, could not be entered."
  work="$work_real"
  live="work"$'\t'"$work"$'\n'
  # A file of this run's own, so a second run of the head never writes into what a session is
  # reading of the first.
  mkdir -p "$out_dir" 2>/dev/null
  kept="$out_dir/$head.$t0.$$.out"; : > "$kept" 2>/dev/null || kept="$work/kept.out"
  wt="$work/head"
  if ! clone_at "$wt" "$head"; then
    fail_add "the clone" "no clone of $short could be made to run the checks in"
  else
    # Which suites: the head's own push gate, asked for its listing of this clone, and for its floor.
    listing="$(gate_listing "$wt" head)"; list_rc=$?
    # AT-OPENING names a suite too slow for every push, which the gate never runs and this check
    # does (claude-config#5161). This check runs from the copy a Mac has installed and the listing
    # is the head's own gate's, so the listing can hold a word this copy was written before. Such
    # a line is never passed by in silence: where it names a suite of the head, that suite is run
    # with the rest, since running one more leans the safe way, and every such line is said.
    : > "$work/chosen.all"
    floor_equal=""; floor_add=""; floor_out=""; floor_why=""; floor_bad=""; floor_unread=""; list_said=""
    while IFS= read -r l_line; do
      [ -n "$l_line" ] || continue
      l_word="${l_line%% *}"; l_rest=""
      [ "$l_word" = "$l_line" ] || l_rest="${l_line#* }"
      l_path="${l_rest%% *}"
      case "$l_word" in
        SUITE|SECTION|WHEN-A-SUITE-CHANGES|AT-OPENING) printf '%s\n' "$l_path" >> "$work/chosen.all" ;;
        FLOOR-EQUAL) floor_equal="$l_rest" ;;
        FLOOR-UNNAMED) floor_add+="${floor_add:+, }$l_rest"; floor_bad+="$l_line"$'\n' ;;
        FLOOR-UNSELECTED) floor_out+="${floor_out:+, }$l_rest"; floor_bad+="$l_line"$'\n' ;;
        FLOOR-NOT-JUDGED) floor_why="$l_rest"; floor_bad+="$l_line"$'\n' ;;
        # A word about the floor from a gate newer than this copy. It names no suite to run, and
        # what it says of the floor is not known here, so the floor is not called equal beside it.
        FLOOR-*) floor_unread+="${floor_unread:+; }$(printf '%s' "$l_line" | cut -c1-200)" ;;
        *)
          if [[ "$l_path" == *.sh ]] && [ -f "$wt/$l_path" ]; then
            printf '%s\n' "$l_path" >> "$work/chosen.all"
            list_said+="The push gate at $short lists $l_path under $l_word, a word this check does not know. It is a suite of the head, so it is run with the rest."$'\n'
          else
            list_said+="The push gate at $short lists a line this check cannot read ($(printf '%s' "$l_line" | cut -c1-200)), so nothing was run for it."$'\n'
          fi ;;
      esac
    done <<LISTING
$listing
LISTING
    LC_ALL=C sort -u "$work/chosen.all" > "$work/chosen"
    k="$(grep -c . "$work/chosen" || true)"; k="${k:-0}"
    if [ "$list_rc" -eq 0 ] && [ "$k" -gt 0 ]; then
      while IFS= read -r l_line; do
        [ -n "$l_line" ] && notes+="$l_line"$'\n' && say "$l_line"
      done <<SAID
$list_said
SAID
      # THE FLOOR, as the head's own gate judges it against its own listing: the comparison CI's row
      # in test-scanners-before-push.sh reads, on the commit CI reads. Until claude-config#5161 only
      # CI ran it, and a floor a line short sent the pull request back after it had opened. A floor
      # the gate could not judge (no file, or one that names no suite) fails here as it fails that
      # row. Only a gate that answers nothing about its floor, or in a word this copy does not
      # know, is passed with a line saying the floor was not judged: this copy cannot judge it.
      if [ -n "$floor_bad" ]; then
        if [ -n "$floor_add" ] || [ -n "$floor_out" ]; then
          floor_said="it does not name exactly the suites the push gate at $short lists, by that gate's own comparison (SCANNERS_FLOOR=1).${floor_add:+ To add $floor_add.}${floor_out:+ To take out $floor_out.}${floor_why:+ The gate also said it could not judge it: $floor_why.} Each line is written as the file takes it. test-scanners-before-push.sh reads the same comparison in CI"
        else
          floor_said="the push gate at $short could not judge it against the suites it lists ($floor_why), by that gate's own answer (SCANNERS_FLOOR=1). test-scanners-before-push.sh reads the same answer in CI and fails on it"
        fi
        # The same question asked of the base's own gate, on a clone of the base. What the base
        # holds too is main being red, and a branch is not sent after a fault that is not its own.
        base_bad=""; base_unread=""; bf="$work/base-floor"
        if out_of_time; then base_unread="this check was out of time"
        elif ! clone_at "$bf" "$base_sha"; then base_unread="no clone of ${base_sha:0:7} could be made"
        elif [ ! -f "$bf/payload/hooks/scanners-before-push.sh" ]; then base_unread="it has no push gate"
        else
          base_listing="$(gate_listing "$bf" base)"; base_rc=$?
          if [ "$base_rc" -ne 0 ]; then base_unread="its push gate did not list its suites (exit $base_rc)"
          elif ! grep -q '^FLOOR-' <<< "$base_listing"; then base_unread="its push gate answers no question about its floor"
          else base_bad="$(grep -E '^FLOOR-(UNNAMED|UNSELECTED|NOT-JUDGED) ' <<< "$base_listing" || true)"
          fi
        fi
        floor_shared=""; floor_own=""
        while IFS= read -r l_line; do
          [ -n "$l_line" ] || continue
          case $'\n'"$base_bad"$'\n' in
            *$'\n'"$l_line"$'\n'*) floor_shared+="$l_line"$'\n' ;;
            *) floor_own+="$l_line"$'\n' ;;
          esac
        done <<BAD
$floor_bad
BAD
        if [ -n "$base_unread" ]; then
          fail_add ".claude/scanners-floor.txt" "$floor_said. Whether origin/$base holds the same could not be read ($base_unread), so it is held against the branch"
        elif [ -z "$floor_own" ]; then
          main_red+=".claude/scanners-floor.txt"$'\t'"origin/$base"$'\t'"${base_sha:0:7}"$'\n'
          say "MAIN IS RED: .claude/scanners-floor.txt differs from the push gate's listing on origin/$base itself too (${base_sha:0:7}), in every line it differs by here ($(printf '%s' "$floor_shared" | floor_words)), so it is not held against $branch."
        elif [ -n "$floor_shared" ]; then
          fail_add ".claude/scanners-floor.txt" "$floor_said. origin/$base itself (${base_sha:0:7}) holds part of it too ($(printf '%s' "$floor_shared" | floor_words)); the rest is this branch's"
        else
          fail_add ".claude/scanners-floor.txt" "$floor_said. origin/$base itself (${base_sha:0:7}) holds none of this, so it is this branch's"
        fi
      elif [ -n "$floor_unread" ]; then
        floor_note="The push gate at $short says of its floor a line this check cannot read ($floor_unread), so the floor (.claude/scanners-floor.txt) was not judged against the listing here, and test-scanners-before-push.sh in CI is the first to judge it."
        notes+="$floor_note"$'\n'; say "$floor_note"
      elif [ -n "$floor_equal" ]; then
        say "The floor names exactly the $floor_equal suites the push gate lists."
      else
        floor_note="The floor (.claude/scanners-floor.txt) was not judged against the listing: the push gate at $short answers no question about its floor, as one from before claude-config#5161 does not, so test-scanners-before-push.sh in CI is the first to judge it."
        notes+="$floor_note"$'\n'; say "$floor_note"
      fi
    fi
    # The scripts a pull request workflow runs on the base, or the base and the head.
    direct=""
    if [ -d "$wt/.github/workflows" ]; then
      if ! direct="$(python3 "$LIB_DIR/ci-direct-checks.py" "$wt" 2> "$work/direct.err")"; then
        fail_add "the pull request workflows" "lib/ci-direct-checks.py could not read .github/workflows ($(tr '\n' ' ' < "$work/direct.err" | cut -c1-300)), so the scripts they run on a pull request were not run"
        direct=""
      fi
    fi
    if [ "$list_rc" -ne 0 ] || [ "$k" -eq 0 ]; then
      # Reading nothing and reading everything green look alike, so no listing is a failure.
      fail_add "the push gate's listing" "payload/hooks/scanners-before-push.sh at $short did not list its whole repository suites (exit $list_rc: $(tr '\n' ' ' < "$work/list.head.err" | cut -c1-400)), so none was run"
    elif ! head_deal; then
      fail_add "the suite runner" "payload/hooks/run-all-tests.sh at $short could not deal the $k suites chosen ($(tail -n 3 "$work/deal.err" 2>/dev/null | tr '\n' ' ' | cut -c1-300)), so none was run"
    elif over_ceiling; then
      fail_add "the suites chosen" "$ceiling_said"
    else
      n_direct="$(printf '%s' "$direct" | grep -c . || true)"
      say "Running $k whole repository suites ($k_listed the push gate lists, $touched_n more picked for what this branch changes: suites it changes, suites that name a file it changes, suites that run a suite it changes through a pattern of names, and suites marked to run when a folder it changes does)${n_direct:+ and $n_direct script(s) the pull request workflows run} on a clone of $short."
      i=0
      while IFS=$'\t' read -r d_path d_args; do
        [ -n "$d_path" ] || continue
        i=$((i + 1))
        printf '%s\n' "$d_path" > "$work/direct.$i.name"
        if [ "$d_args" = 2 ]; then set -- "$base_sha" "$head"; else set -- "$base_sha"; fi
        # Nothing is printed between this start and the wait below that reaps it by the same name:
        # the script writes to a file of its own.
        (cd "$wt" && in_own_group_exit "$work/direct.$i.exit" bash "$wt/$d_path" "$@") > "$work/direct.$i.out" 2>&1 </dev/null &
        d_pid=$!
        printf '%s\n' "$d_pid" > "$work/direct.$i.pid"
        direct_pids="$direct_pids $d_pid"
        note_group "$d_pid"
      done <<DIRECT
$direct
DIRECT
      runner_start "$wt" "$work/deal" "$kept" "$work/runner.exit"
      note_group "$runner_pid"
      printf '%s' "$live" | write_record running || say "The record could not be told what this run started, so a later run could not stop it if this one were killed."
      if ! runner_wait "$kept" "$k" "the whole repository suites on $short"; then
        stopped="the whole repository suites ($(finished_in "$kept") of $k had finished)"
      else
        wait "$runner_pid" 2> "$work/runner.exit.wait"
        job_exit $? "$work/runner.exit" \
          || unread_add "the suite runner" "$job_unread, so whether it ran every suite it was dealt is not known and none is counted as passed"
        run_rc="$job_rc"; runner_pid=""
        bad_lines="$(failed_names "$kept")"
        # Every suite listed has a result line of its own in the report, or it is not shown to
        # have run: a report that names one suite as failed says nothing of one it leaves out.
        missing=""
        while IFS= read -r p; do
          [ -n "$p" ] || continue
          nm="${p##*/}"
          same="$(awk -v nm="$nm" '{ n = split($0, q, "/"); if (q[n] == nm) c++ } END { print c + 0 }' "$work/chosen")"
          [ "$(lines_in "$kept" "$nm")" -ge "$same" ] || missing+="$p"$'\n'
        done < "$work/chosen"
        if [ "$run_rc" = 0 ] && [ -z "$bad_lines" ] && [ -z "$missing" ] && grep -qxF "ALL $k SUITES PASSED" "$kept"; then
          say "All $k whole repository suites passed on $short."
        elif [ -z "$bad_lines" ] && [ -z "$missing" ]; then
          # An exit not read is said above.
          [ -z "$run_rc" ] || fail_add "the suite runner" "it did not report all $k suites passed (exit $run_rc; its last line: $(tail -n 1 "$kept" | cut -c1-200)), and a suite that could not run is not a pass"
        else
          # Each failure is held against the branch here unless its run can be compared with a run
          # on the base's own tip; those are listed, <path><TAB><file name><TAB><its line>, and run there.
          : > "$work/compare"
          while IFS=$'\t' read -r st nm line; do
            [ -n "$nm" ] || continue
            why="$(printf '%s' "$line" | tr -s ' ' | cut -c1-200)"; why="${why# }"
            paths="$(awk -v nm="$nm" '{ n = split($0, p, "/"); if (p[n] == nm) print }' "$work/chosen")"
            n_paths="$(printf '%s' "$paths" | grep -c . || true)"
            if [ "${n_paths:-0}" -gt 1 ]; then
              fail_add "$nm" "$why ($n_paths suites chosen here share the file name $nm: $(printf '%s' "$paths" | tr '\n' ',' | sed 's/,$//; s/,/, /g'). The runner names a result by the file name alone, so this one could not be matched to one of them, nor compared with a run on origin/$base)"
              continue
            fi
            p="${paths:-$nm}"
            if [ "$st" != FAIL ]; then
              fail_add "$p" "it could not be run or measured here ($why), which is not a pass. If this Mac is busy, run the check again"
              continue
            fi
            if unreadable "$kept" "$nm" "$wt" "on the branch"; then
              fail_add "$p" "$why ($not_read, and it is held against the branch whatever origin/$base does)"
              continue
            fi
            if [ -z "$paths" ]; then fail_add "$p" "$why"; continue; fi
            printf '%s\t%s\t%s\n' "$p" "$nm" "$why" >> "$work/compare"
          done <<BAD
$bad_lines
BAD
          base_out="$work/base.out"; : > "$base_out"
          bt="$work/base"; base_ran=""
          if [ -s "$work/compare" ] && ! out_of_time; then
            if clone_at "$bt" "$base_sha"; then
              # Only the suites the base's tree holds: one the branch adds cannot be red on main.
              : > "$work/base.have"
              while IFS=$'\t' read -r p nm why; do [ -f "$bt/$p" ] && printf '%s\n' "$p" >> "$work/base.have"; done < "$work/compare"
              kb="$(grep -c . "$work/base.have" || true)"; kb="${kb:-0}"
              if [ "$kb" -gt 0 ] && runner_deal "$bt" "$work/base.have" "$work/base.deal"; then
                say "Running the $kb suite(s) that failed again on origin/$base itself (${base_sha:0:7}), to tell a red main from a red branch."
                runner_start "$bt" "$work/base.deal" "$base_out" "$work/base-runner.exit"
                note_group "$runner_pid"
                printf '%s' "$live" | write_record running || true
                if runner_wait "$base_out" "$kb" "the failed suites on origin/$base itself"; then
                  wait "$runner_pid" 2>/dev/null; runner_pid=""; base_ran=1
                else
                  stopped="the failed suites run again on origin/$base itself"
                fi
              fi
            fi
          fi
          while IFS=$'\t' read -r p nm why; do
            [ -n "$p" ] || continue
            base_st=""
            [ -n "$base_ran" ] && grep -qxF "$p" "$work/base.have" 2>/dev/null && base_st="$(status_in "$base_out" "$nm")"
            case "$base_st" in
              FAIL) ;;
              ''|ok) fail_add "$p" "$why"; continue ;;
              *) fail_add "$p" "$why (its run on origin/$base itself could not be run or measured, so it could not be shown to fail there too)"; continue ;;
            esac
            if unreadable "$base_out" "$nm" "$bt" "on origin/$base itself"; then
              fail_add "$p" "$why (it fails on origin/$base too, but $not_read, so the two could not be compared)"
              continue
            fi
            printf '%s\n' "$checks" > "$work/base.checks"
            # Read once already, above, and found readable: read again here for its checks.
            if unreadable "$kept" "$nm" "$wt" "on the branch"; then fail_add "$p" "$why ($not_read)"; continue; fi
            printf '%s\n' "$checks" > "$work/head.checks"
            # Each check failing here must fail there, as many times as it fails here.
            only_here="$(awk 'FILENAME == ARGV[1] { there[$0]++; next } $0 != "" { if (there[$0] > 0) there[$0]--; else print }' "$work/base.checks" "$work/head.checks")"
            if [ -z "$only_here" ]; then
              main_red+="$p"$'\t'"origin/$base"$'\t'"${base_sha:0:7}"$'\n'
              say "MAIN IS RED: $p fails on origin/$base itself too (${base_sha:0:7}), every check failing here failing there, so it is not held against $branch."
            else
              fail_add "$p" "$why (it fails on origin/$base too, but $(printf '%s\n' "$only_here" | grep -c . || true) of the checks failing here do not fail there, so the branch adds to it. The first: $(printf '%s' "${only_here%%$'\n'*}" | cut -c1-300))"
            fi
          done < "$work/compare"
          while IFS= read -r p; do
            [ -n "$p" ] || continue
            fail_add "$p" "the runner's report holds no result line for it, so nothing shows that it ran, and a suite not shown to pass is held against the branch"
          done <<MISSING
$missing
MISSING
          # With every failure set aside, the pass rests on the suites the report does not name
          # as failed, so the report has to add up: the runner's exit that of a run with failed
          # suites, and its total those failures out of every suite listed.
          if [ -z "$failures" ]; then
            n_fail="$(grep -c -E '^  FAIL ' "$kept" || true)"
            total_line="$(grep -E '^[0-9]+ of [0-9]+ SUITES FAILED' "$kept" | tail -n 1)"
            if [ "$run_rc" != 1 ] || [[ "$total_line" != "$n_fail of $k SUITES FAILED"* ]]; then
              fail_add "the suite runner" "its report does not add up, so the suites it does not name as failed are not shown to have passed (exit $run_rc, and its total reads \"${total_line:-no total at all}\"; a run in which $n_fail of the $k suites listed failed exits 1 and says \"$n_fail of $k SUITES FAILED\")"
            fi
          fi
        fi
        still="$(cat "$work/deal.still" 2>/dev/null || true)"
        while IFS=$'\t' read -r s why; do
          [ -n "$s" ] && notes+="not tested on this Mac: $s: $why"$'\n' && say "Not tested on this Mac: $s: $why"
        done <<STILL
$still
STILL
      fi
      # The scripts the workflows run, each by its own exit.
      j=0
      while [ "$j" -lt "$i" ]; do
        j=$((j + 1))
        d_name="$(cat "$work/direct.$j.name")"; d_pid="$(cat "$work/direct.$j.pid")"
        while job_running "$d_pid"; do
          if out_of_time; then stopped="${stopped:+$stopped, and }$d_name"; break; fi
          "$SLEEP" "$POLL"
        done
        job_running "$d_pid" && continue
        wait "$d_pid" 2> "$work/direct.$j.exit.wait"
        if ! job_exit $? "$work/direct.$j.exit"; then
          direct_drop "$d_pid"
          { printf '\n==== %s (exit not read) ====\n' "$d_name"; cat "$work/direct.$j.out"; } >> "$kept" 2>/dev/null
          unread_add "$d_name" "it ended, but $job_unread, so it is not counted as passed. What it printed last: $(tail -n 3 "$work/direct.$j.out" | tr '\n' ' ' | cut -c1-300)"
          continue
        fi
        d_rc="$job_rc"; direct_drop "$d_pid"
        if [ "$d_rc" -ne 0 ]; then
          { printf '\n==== %s (exit %s) ====\n' "$d_name" "$d_rc"; cat "$work/direct.$j.out"; } >> "$kept" 2>/dev/null
          fail_add "$d_name" "exit $d_rc: $(tail -n 3 "$work/direct.$j.out" | tr '\n' ' ' | cut -c1-300)"
        fi
      done
    fi
  fi
  if [ -n "$stopped" ]; then
    stop_started
    fail_add "the opening check" "STOPPED after $(dur "$DEADLINE"), the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on $stopped. Everything it started was stopped, and not one check is counted as passed. If this Mac is busy, run it again"
  fi
  if [ -n "$failures" ]; then
    { printf '%s' "$failures" | sed 's/^/failed	/'; printf 'output\t%s\n' "$kept"; } | write_record failed \
      || say "The result could not be recorded."
  else
    { printf '%s' "$main_red" | sed 's/^/main-red	/'; printf '%s' "$notes" | sed 's/^/note	/'; } | write_record passed \
      || { fail_add "the record" "the pass could not be written, so the gate cannot read it"; }
  fi
  rec_mine=""
fi

if [ -n "$has_ci" ] && [ -n "$already" ]; then
  say "This repository's CI already passed on $short, so it is not run again."
elif [ -n "$has_ci" ]; then
  ci_check
  [ -z "$stopped" ] \
    || fail_add "the opening check" "STOPPED after $(dur "$DEADLINE"), the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on $stopped. The run goes on at GitHub and nothing is counted as passed. Run this again: it reads the ahead run the merge line's script already started for $short, whether or not that run has ended by then, and starts another only where a sweep canceled that one while it was still going, or took its tree a day after it was built"
  if [ -n "$failures" ]; then
    printf '%s' "$failures" | sed 's/^/failed	/' | write_record failed || say "The result could not be recorded."
  else
    printf '%s' "$notes" | sed 's/^/note	/' | write_record passed \
      || fail_add "the record" "the pass could not be written, so the gate cannot read it"
  fi
  rec_mine=""
fi

# --- 4. the lessons review of the head ---
review_state="passed"
while [ "$review_rc" = 3 ]; do
  if out_of_time; then review_state="running"; break; fi
  now_s="$(date +%s)"
  if [ $(( now_s - ${review_beat:-$t0} )) -ge "$BEAT" ]; then
    say "STILL RUNNING: the lessons review of $branch at $short."
    review_beat="$now_s"
  fi
  "$SLEEP" "$POLL"
  review_ask
done
review_outcome=""
case "$review_rc" in
  0) ;;
  3) ;;
  1)
    review_outcome="$(bash "$REVIEW" outcome --dir "$top" --sha "$head" 2>/dev/null </dev/null | cut -f2)"
    if [ "$review_outcome" = ok ]; then review_state="findings"
    elif [ -n "$review_outcome" ] && [ "$review_outcome" != - ]; then review_state="no review"
    else review_state="unread"; fi ;;
  *) review_state="unread" ;;
esac

# --- 5. what it came to ---
rc=0
if [ -n "$failures" ]; then
  rc=1
  failed_only="$(printf '%s' "$failures" | cut -f1 | UNREAD="$unread" awk 'BEGIN { n = split(ENVIRON["UNREAD"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") u[a[i]]++ } u[$0] > 0 { u[$0]--; next } { print }')"
  came=""
  [ -z "$failed_only" ] || came="$(printf '%s\n' "$failed_only" | grep -c .) failed: $(printf '%s\n' "$failed_only" | names_of)"
  [ -z "$unread" ] || came="${came:+$came; and }$(printf '%s' "$unread" | grep -c .) could not be read: $(printf '%s' "$unread" | names_of)"
  next_step="Fix each with a new commit, then run this again: the record is for the exact head."
  [ -n "$failed_only" ] || next_step="Run this again: a check whose exit could not be read needs no change, only another run."
  if [ -n "$has_ci" ]; then
    next_step="Do what each line above says (a job that failed for this branch's own reason is fixed with a new commit, pushed), then run this again: the record is for the exact head."
    [ -n "$failed_only" ] || next_step="Do what each line above says, then run this again: nothing is counted as passed until a run of origin/$base plus exactly $short is read as passed."
  fi
  say "FAILED: $branch at $short is not ready to open. $came. What each said is in ${kept:-the lines above}. $next_step"
fi
case "$review_state" in
  passed) ;;
  findings)
    rc=1
    say "FAILED: the lessons review of $branch at $short has findings nobody has read. What the push gate says of this head, the findings and their read key included:"
    printf '%s\n' "$review_said" ;;
  running)
    rc=1
    say "STOPPED: the lessons review of $branch at $short was still running after $(dur "$DEADLINE"), the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets. It goes on running; the gate at gh pr create asks for it again." ;;
  "no review")
    say "The lessons review of $branch at $short did not finish as a review (it is recorded as $review_outcome), which is neither a pass nor findings, so it is not held against the branch here. The merge gate asks for it again." ;;
  *)
    rc=1
    say "FAILED: the lessons review of $branch at $short could not be asked (lib/pr-review.sh exit $review_rc: $(printf '%s' "$review_said" | tr '\n' ' ' | cut -c1-300))." ;;
esac
if [ "$rc" -eq 0 ]; then
  ahead=""
  pushed="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$branch^{commit}" 2>/dev/null)" || pushed=""
  [ "$pushed" = "$head" ] || ahead=" origin does not have $short as $branch yet, so push it first: the gate opens a pull request only on the commit origin holds."
  holds="$branch at $short holds origin/$base (${base_sha:0:7})"
  checks_passed="its whole repository checks passed${main_red:+ (with main red, named above)}"
  if [ -n "$has_ci" ]; then
    checks_passed="its repository's CI passed${ci_passed:+ on origin/$base plus $short ($ci_passed)}"
    [ -n "$ci_files" ] || checks_passed="no workflow of its repository's CI is one a pull request of this branch would start"
  fi
  # A review that ended as no review is not done, so the line that says the run passed says so.
  if [ "$review_state" = "no review" ]; then
    unfinished="Its lessons review did not finish, so the merge gate asks for it again."
    if [ -n "$records" ]; then holds="$holds and $checks_passed. $unfinished"; else holds="$holds. $unfinished"; fi
  elif [ -n "$records" ]; then
    holds="$holds, $checks_passed and its lessons review is done."
  else
    holds="$holds and its lessons review is done."
  fi
  if [ -n "$records" ]; then
    say "PASSED: $holds The pass is recorded for $short alone, and stands for 24 hours while $short still merges cleanly with origin/$base.$ahead"
  else
    say "PASSED: $holds This repository has no whole repository checks, so none was run.$ahead"
  fi
fi
exit "$rc"
