#!/usr/bin/env bash
#
# merge-when-ready.sh: update a pull request that is behind its base, wait for the new head's checks
# and lessons review, and merge exactly that head the moment both are green (claude-config#851).
#
#   bash ~/.claude/hooks/lib/merge-when-ready.sh <pr> [--repo owner/name] [--squash|--merge|--rebase] [--delete-branch] [--first] [--log=<file>]
#
# --first puts the pull request at the front of the repository's merge line, for one the others in
# line need merged first, such as a fix to the CI they are failing on (claude-config#2474, see
# first_judge). It goes ahead of every run still waiting, never ahead of the one holding the turn,
# and each run it passes says so. It changes only the order: every gate still judges its merge.
#
# For a log of the run, pass --log=<file>, never a pipe into tee (claude-config#2304): a background
# command's exit is its pipeline's last command, so `... 2>&1 | tee <log>` reports tee's exit 0
# however the helper ended, and on 2026-11-05 ten helpers that had stopped on a network outage were
# each reported "completed (exit code 0)", the same as a merge. With --log the helper appends what it
# says to the file itself, beside its own output, and ends the file with its exit and what it means,
# so the exit the session is told and the log's last line are both the helper's own.
#
# With no merge method, the repository's settings choose one when they allow only one, and it stops
# at once, naming them, when they allow more (claude-config#1476, see choose_method).
#
# Run it from a checkout of the repository (the lessons review reads the branch from there), in the
# background: a round of checks and review takes minutes, longer than one Bash call may run.
#
# WHY. block-red-merge.sh refuses a green pull request whose head does not contain its base's tip
# (#766, L85), and that rule is right. But with several sessions merging into one repository it
# turned into a loop: on 2026-10-06 Slate #3368 was sent back three times in about forty minutes, each
# round a twelve minute CI run plus a fresh lessons review, with a session babysitting every one.
# This does the babysitting. It does NOT relax the rule.
#
# NOTHING HERE DECIDES A MERGE. The gates a typed merge meets cannot see a merge made inside a
# script, so before it merges this hands the EXACT merge command it is about to run to the same
# gates, block-red-merge.sh, pr-review-gate.sh, require-changelog-tag.sh, check-closing-merge.sh
# (#1550), check-work-names-merge.sh (#1995), lessons-merge-gate.sh (#3343), design-score-gate.sh
# and require-verification-run.sh (#1529), as a hook payload, and merges
# only when every one allows it. Green, up to date, pinned, reviewed, carrying its changelog record,
# closing no issue its body says stays open and, when it closes a Match the settled design issue, at 100% of its
# design match score (#1364) are therefore judged by the one implementation of each rule, never by a
# second copy here (L263, L370).
#
# EVERY merge gate, not a chosen few (claude-config#1178). This asked only the first two, so the
# changelog record gate never saw a merge made here. Slate #3645 merged through it with no
# changelog/* label (its run is quoted in #1087), one of nine unlabelled Slate merges between
# 2026-10-07 and 2026-10-12, all after this helper shipped, lost from the manager update until
# somebody read them by hand. test-merge-when-ready-ci.sh checks the gates named here against every
# PreToolUse Bash hook in the hooks block that recognises a merge, so a gate added there and not
# here fails the suite. The changelog gate is also asked once BEFORE the wait: a record does not
# depend on the head or its checks, so a missing one is known at once, and finding it after a CI
# run and a lessons review costs both (L667). It is asked again at the merge, because a label can
# be taken off while this waits. The closing keyword gate and the work names gate are asked at the
# same two moments, for the same reasons: a body does not depend on the head, and it can be edited
# while this waits. What this file decides is only WHEN to ask: it waits
# while the head's checks are unfinished, while a workflow run GitHub has created for the head has not
# finished (its checks may not have registered yet, claude-config#1087), or while its review is still
# running (pr-review.sh check exit 3),
# and it updates the branch while the head is behind. A wrong "wait" costs time and ends at the
# deadline; a wrong "ready" is refused by the gates. Neither can merge anything they would refuse.
#
# THE MERGE IS PINNED to the head the gates judged (--match-head-commit), so a push landing between
# the judgement and the merge is refused by GitHub, and this goes round again for the new head.
#
# AND THAT HEAD IS THE BRANCH'S TIP (claude-config#1458). The pull request's head is GitHub's record,
# and it can lag the branch: on 2026-10-21 Bidspoke #2577 showed 30ff7b1 for over ten minutes after
# its branch was pushed to d854a1a (git ls-remote and the branches API both showed d854a1a), so this
# merged pinned to the old head and GitHub refused it twice with "Head branch is out of date". So the
# branch's tip is read (from the fork, for a fork's pull request) the first time a head is seen,
# before any update or lessons review is spent on it, and again just before the gates are asked.
# When they differ, this waits MWR_HEAD_LAG_SECONDS for GitHub to catch up, then sets the pull
# request's base again to the base it already has, the no op write that made GitHub read the branch
# at once that day, and waits as long again for the real head, whose checks and review are then
# waited on as any new head's are. Still lagging after that, it stops in its own words; the base is
# set again once per lag, never in a loop. A branch GitHub says is not there, or will not show, stops
# it too: with no tip to confirm, nothing is merged. The same lag can follow an update this makes,
# and then GitHub shows the head it updated as if nothing happened (claude-config#1500), so after an
# update the next look confirms the head against the branch again, and an update GitHub has not shown
# is said and waited on, never answered with another update.
#
# WHEN THE BASE KEEPS MOVING it waits for it to be still, and keeps going (claude-config#1271). This
# used to update at most three times and then stop with nothing merged. On 2026-10-16, with several
# pull requests merging at once and each head's checks taking 15 to 30 minutes, main moved faster
# than that: #1267 stopped twice and #1257 once, and each time a person waited for main to go quiet
# and started it again by hand. Now a pull request behind its base is updated at once the first
# time, and after that only once the base's tip (read from the same compare that measures how far
# behind it is, so it costs no call) has been unchanged for MWR_SETTLE_SECONDS, so a burst of merges
# costs one fresh check run, not one per merge. There is no count of updates: the deadline, three
# hours by default from taking the repository's turn (claude-config#1604, see out_of_time), and the
# poll count bound the run, and is-it-live's window for a background merge (WAIT_MS, 24 hours) is held
# at least twice its line budget plus that deadline, by test-merge-when-ready-turn.sh (L227); since
# claude-config#2351 a line that keeps moving never ends a run, so one behind a very long moving line
# can outlast that window, and past it is-it-live goes on asking only while the run still holds a
# place in line (lib/merge-in-line.sh, claude-config#2403). Waiting changes only
# WHEN an update is made; what merges is still exactly the head every gate judged, as above.
#
# ONE HELPER PER REPOSITORY AT A TIME, IN TURN (claude-config#1515). Settling answers a base that
# moves; it did not stop the helpers themselves moving it. On 2026-10-22 PET #1885 sat here about 112
# minutes: its checks take about 23, and four other pull requests from parallel agents merged under
# it, each putting it behind main and restarting them, until the main session told the other agents
# to hold. So a run now takes the repository's turn (lib/merge-turn.sh, a queue under this Mac's own
# state) at its first look, once the checks that need no wait have passed, and holds it through the
# update, the checks, the review and the merge, giving it up once the merge lands or at any stop.
# Another run waits for it, and says so as its own state, naming the holder and how long it has held
# it, never as a wait on checks. A holder whose run has gone is passed over at once; one that has held
# the turn for MWR_TURN_HOLD_SECONDS is passed over by a run waiting for it, and joins the line again,
# so a stuck pull request cannot starve the rest either. The turn is asked again just before the
# gates, so a run that lost it never merges under the one that has it. It orders only this Mac's
# helpers: the other MacBook's, a typed merge and GitHub's merge queue never see it, and settling
# still answers those. It decides the order of merges, never whether one is right, so a run that
# cannot take a turn says so and goes on as before, and every gate judges every merge. A turn is
# never taken that the run cannot finish (claude-config#1604): its deadline counts from the turn, the
# wait in line has a budget of its own, and the turn is not taken when the time it would leave is
# shorter than the repository's recent check runs took (see turn_weigh). A run passed over is
# decided by that line budget alone while it waits again, and its deadline counts only while it
# holds the turn (claude-config#1975, see budget_left).
#
# WHAT IT REFUSES TO CARRY. Only the merge method is passed to gh, and --delete-branch is carried
# out here once the merge has landed: the open pull requests based on the branch are moved onto the
# merged one's base first, so deleting it closes none of them (claude-config#1337). Anything
# else is refused before any call: --admin and --auto would bypass or defer the very checks this
# waits for, a pin of your own could disagree with the head judged, and free text (a subject or a
# body) could carry an override token the gates read from the command (ALLOW_RED_MERGE=1 and the
# like), which would widen this into a bypass (L448). There is no override here: a merge that needs
# one is typed, visibly.
#
# WHY IT MAY SEND --admin WHEN A CALLER MAY NOT PASS IT (claude-config#3534). A caller's --admin would
# reach gh before anything here had judged the pull request, and would skip whatever the account may
# bypass, which is why it stays refused as an argument, as --auto does. The helper sends it itself in
# one case only: every gate has passed on this head, gh has refused the plain merge for the base
# branch policy, and GitHub's own answers, read at that moment, say an approving review is the one
# thing missing and that the account merging may bypass the ruleset asking for it, for a pull request
# that account opened itself (claude-config#3571, see bypass_author): anyone else's waits for the
# approval the ruleset is there to ask for. It is sent pinned
# to the head the gates judged, so it merges that commit or nothing. --admin is one flag that skips
# every rule the account may bypass, not only the review (L448), so everything it would skip is read
# first, and anything else it would skip, or any answer that cannot be read, stops the run with
# nothing sent (see bypass_judge). Sleep mode outranks all of it (Dan, 2026-11-24: "Respect sleep
# mode first"): while this Mac is asleep the bypass merge is sent only in a repository where sleep
# mode would allow an admin merge tonight, judged by the scope modes mod's own function at the
# moment of the bypass, since a run started before bedtime can still be running after it (see
# bypass_sleep).
#
# STOPS, each in its own words and none of them a merge:
#   0  merged (or found already merged), confirmed by reading the pull request back
#   1  needs a person: a gate refused, the review has findings to read (they are printed, with how to
#      come back carrying their key), a head behind its base whose run already has a failed job, or
#      whose checks GitHub's answer does not list, which is not updated (claude-config#4604, see
#      failed_jobs_now), unless that red is one the pull request did not cause, which it is updated
#      past, as an up to date head's has its failed jobs rerun once (claude-config#4777, see
#      untouched_red), GitHub refused the update (a conflict, except one confined to
#      rows of README.md's mods table, which is merged here, see readme_rows_merge), the pull request is
#      closed, its head is still not its branch's tip after the base was set again (or the branch
#      is gone), an update GitHub has still not shown four minutes after it, a read GitHub
#      refused or still did not answer after being asked again, or that gh still could not connect
#      to GitHub for (claude-config#1675), or a whole deadline shorter than
#      the repository's recent check runs took (claude-config#1604). A head whose CI run finished
#      as a failure with no jobs (GitHub failing to start it) is not a stop the first time: that run
#      is re-run once and waited on, and only a second such start stops (claude-config#2537, see
#      rerun_failed_start), or no signed in gh account that can merge in the repository, or none
#      confirmed (claude-config#2629, see resolve_merger), or a pull request based on a branch other
#      than the default one that nothing will move onto it: no pull request for that branch, one
#      closed without merging, or one merged while this stayed on its branch (claude-config#3118,
#      see wait_for_base), or a default branch GitHub did not name, or an approving review the base
#      branch's rules require that the account merging may not bypass, or whose bypass could not be
#      read, or that is not all a bypass would skip (claude-config#3534, see bypass_judge), or that
#      sleep mode does not allow a merge past in this repository tonight (see bypass_sleep), or that
#      is missing from a pull request someone other than the account merging opened, or whose opener
#      or merging account could not be read (claude-config#3571, see bypass_author)
#   3  still waiting (on checks, the review, a base still moving, the repository's turn, or the
#      pull request of the branch it is based on, claude-config#3118) when the
#      deadline, the time in line (the line standing still for MWR_LINE_SECONDS, claude-config#1697;
#      a line that keeps moving never ends it, #2351) or the poll count ran out, or
#      given the turn back with less of its
#      deadline left than a check run takes (claude-config#1604); running it again resumes, at the
#      back of the line
#   4  merged, but with --delete-branch the branch was left in place, saying why: a pull request
#      based on it could not be moved, GitHub could not be read, the branch holds commits the
#      merge did not, or no signed in account can delete it (claude-config#2629); running it again
#      finishes the branch
#   64 refused its arguments, was run outside a checkout, was given a read key nobody typed in front
#      of it (claude-config#1673), or was passed no merge method for a repository that allows more
#      than one (or does not say which)
#
# Findings to read: the review's own refusal carries a read key. Read them, fix what is real, then
#   PR_REVIEW_READ=<key> bash ~/.claude/hooks/lib/merge-when-ready.sh <pr> ...
# and the key reaches both the review checker and the merge command the review gate judges. It is
# taken only when typed like that, as a literal pr-review-gate.sh recorded before the command ran
# (claude-config#1673): a key a script read out of this helper's output is refused, exit 64.
#
# HOW OFTEN IT LOOKS. Each look reads the pull request through GitHub's GraphQL allowance, 5,000
# points an hour that every session on the Mac shares, so it looks once a minute: about 60 points an
# hour while it waits, where every 30 seconds was 120 (claude-config#1014, measured 2026-10-09: one
# waiter was a third of this Mac's GraphQL spend at that moment).
#
# AND BY THE ONE POLLING POLICY, lib/gh-poll.sh (claude-config#1482). On 2026-10-22 GitHub's burst
# limit refused every session on the account for about 40 minutes while a PET session's agents ran
# this helper and gh pr view loops at once. So: while a head's checks and review are waited on, each
# look that sees what the last one saw doubles the wait, up to MWR_POLL_MAX_SECONDS, and any change
# (a check finishing, the review finishing, a workflow run appearing) starts it at a minute again, so
# the checks still running are watched at the base pace and the look that finds them done merges with
# no further wait. A merge lands at most the ceiling, three minutes, after it could have, and only
# when the checks ran a long while with nothing at all changing. The shorter bounded waits (a head
# lagging its branch, an update GitHub has not shown, main settling) keep the base pace, since each
# ends at a time of its own. Every look first takes a place in the session's looks a minute, which
# every loop in the session shares (two agents' helpers among them), and a rate limit answer to any
# read or update pauses every look in the session until GitHub's Retry-After or reset time has
# passed. Each of those waits is said as what it is, and its heartbeat says paused for the rate
# limit, never waiting on checks.
#
# A RUN WAITING FOR ITS TURN LEAVES GITHUB TO THE RUN HOLDING IT (claude-config#2715). On 2026-11-10
# one session's 102 merge logs held 2,845 waits on the session's looks a minute: 2,594 by helpers
# waiting in line, and 251 by the helper holding the turn, with a median of 8 in line behind it. A run
# in line learns its turn, and the line moving, from the queue on this Mac, read at the base pace, so
# it reads GitHub only every MWR_LINE_LOOK_SECONDS, to see that its own pull request is still open,
# and never because the line moved. Each of those looks leaves one of the session's looks a minute
# free (lib/gh-poll.sh's ghp_take), so the run holding the turn is not held back by the line behind it.
#
# Environment (each also a test seam): MWR_POLL_SECONDS (60), MWR_POLL_MAX_SECONDS (180: the ceiling
# the wait on checks and review grows to), lib/gh-poll.sh's own settings (GH_POLL_PER_MINUTE,
# GH_POLL_STATE_DIR and the rest), MWR_DEADLINE_SECONDS (10800, counted from when the run first
# takes the repository's turn, claude-config#1604, and only while it holds it, #1975),
# MWR_LINE_SECONDS (10800: how long it may wait in line with the line standing still, counting only
# time in which nothing ahead of it advanced, claude-config#1697; a setting, not a measurement),
# MWR_LINE_LOOK_SECONDS (600: how often a run waiting for its turn reads GitHub, claude-config#2715;
# a setting, not a measurement, never under MWR_POLL_SECONDS),
# MWR_MAX_POLLS (derived from those and the pace, bounding the loop by count as well as by clock, L704;
# looks in a line that moved are not counted, claude-config#2351),
# MWR_SETTLE_SECONDS (300: how long the base must have been still before a pull request it moved
# past is updated again; a setting, not a measurement), MWR_NOW (a command printing the time in
# epoch seconds, the clock's seam, honoured only with HOOK_TESTS_RUNNING=1, claude-config#2399),
# MWR_NO_CHECKS_GRACE_SECONDS (600: how long a fresh head with no checks reported and no workflow
# run created yet is waited on, from the first look at it, before the checks gate is asked whether
# the repository runs any; sized from GitHub's measured delay creating a run, claude-config#3254, see
# no_checks_wait), MWR_CHECKS_LIST_SECONDS (300: how long a head whose run has finished, with no
# checks listed on the pull request, is waited on before the gates are asked; a setting, not a
# measurement),
# MWR_HEARTBEAT_SECONDS (120: how often a wait that has not changed is said again, with how long it
# has lasted, see wait_a_look), MWR_HEAD_LAG_SECONDS (120: how long GitHub's head for the pull request
# may lag its branch's tip before the base is set again to resync it, and how long after that before
# it stops; a setting, see head_is_tip), MWR_READ_TRIES (4: how many times a GitHub read that did not answer
# or whose sign in GitHub refused is asked in all) and MWR_READ_RETRY_SECONDS (20: the wait between,
# so about a minute, see with_retries), MWR_NET_WAIT_SECONDS (3600: how long a read the network failed
# on every try keeps being asked before it stops, claude-config#2303), MWR_MERGE_TRIES (3: how many
# times in all a merge GitHub answers "Something went wrong" is tried, claude-config#2289) and
# MWR_MERGE_RETRY_SECONDS (120: the wait between; settings, not measurements), MWR_GATE_READ_BUDGET_SECONDS (90: the read budget handed to
# the gates it asks, see ask_gate), MWR_GATE_TIMEOUT_TRIES (4: how many times in all a gate that ran out of its own time
# is asked, claude-config#2558) and MWR_GATE_TIMEOUT_RETRY_SECONDS (30: the wait between; settings, not measurements), MWR_TURN_DIR (~/.claude/state/merge-turns: where the repositories' turns are kept)
# and MWR_TURN_HOLD_SECONDS (3600: how long one pull request may hold the turn while another waits
# for it, room for a check run of 15 to 30 minutes, a review and one update; a setting, not a
# measurement), MWR_POOL_LIMIT (20: the concurrent jobs the account's plan allows on GitHub hosted
# runners, the Free plan's figure, claude-config#2714, see pool_note), MWR_POOL_WAIT_SECONDS (60: how
# long a job must have waited for a runner before it is said) and MWR_POOL_LOOKBACK_SECONDS (7200: how
# far before a waiting job the runs counted as holding runners may have been created; settings, not
# measurements), MWR_UNTESTED_MAX_SECONDS (2700: how long the suites the checks left untested may run
# here before they are stopped and the merge refused, a setting, not a measurement, claude-config#3312,
# see untested_step), MWR_UNTESTED_DIR (~/.claude/state/merge-untested: where their passes are kept by
# repository and head), MWR_UNTESTED_SKIP (<why>: skip running them for this one run, which says so
# and why), and the commands and scripts it runs, each honoured only with
# HOOK_TESTS_RUNNING=1 (claude-config#2231, #2317, #2399, see mwr_script): MWR_SLEEP (sleep), MWR_RED_GATE, MWR_REVIEW_GATE,
# MWR_CHANGELOG_GATE, MWR_DESIGN_GATE, MWR_VERIFY_GATE, MWR_CLOSING_GATE, MWR_WORK_NAMES_GATE,
# MWR_LESSONS_GATE, MWR_REVIEW_LIB, MWR_WORKTREE_CHECK (the check that judges the merged branch's agent worktree),
# MWR_UNTESTED_RUNNER (the runner the untested suites are run by, the head's own run-all-tests.sh),
# MWR_LINE_SCRIPT (the merge line's script, lib/merge-ahead.sh),
# MWR_TIMINGS_DIR (~/.claude/state/merge-timings: where the timing record of each run is appended),
# MWR_UNTOUCHED_DIR (~/.claude/state/merge-untouched: where each pull request's passes past a red it
# did not cause are recorded, see uc_spent).
# For the merge line, honoured always: MWR_LINE_DIR (~/.claude/state/merge-line: its state on this
# Mac) and MWR_LINE_TIMEOUT_SECONDS (60: how long one run of its script may take before it is stopped
# and counted as a fault; a setting, not a measurement).
#
# THE MERGE LINE, SWITCHED ON PER REPOSITORY (claude-config#4770). The line will test a pull request
# ahead of its turn; this is its switch, and the line changes no merge yet (the refusal of a branch
# under merge-line/, below, holds in every repository, line on or off). Once a run, at the
# first look that finds the pull request open on the default branch, it runs lib/merge-ahead.sh
# enabled as a child process under a bound, which reads .claude/merge-ahead.json on the repository's
# default branch in one call. Only a switch read as on turns the line on for that run: no file, a
# file that says off and a file or a read that cannot be made out are all off, and none of them is a
# fault. The file OFF in MWR_LINE_DIR turns it off on this Mac for every repository, with no call,
# and every run it turns off says where that file is.
# With the line on, the run says so, lists the branches under merge-line/ once (sweep, which deletes
# nothing) and records its own merge in this Mac's merged ledger (record-merge, from the merge commit
# the read back after the merge already names), which keeps 90 days: record-merge drops older lines
# as it writes a new one (claude-config#4839). With the line off, GitHub is asked exactly what it
# was asked before the line existed, apart from that one read of the switch and the read back after
# the merge, which now names mergeCommit and mergedAt in every repository. test-merge-when-ready-line.sh
# holds that against a recorded call log (section 34).
#   A FAULT of the script (the file missing, a non zero exit, no answer inside its bound, or anything
# but its one answer line) never changes what merges: it is said, counted, and the run goes on as it
# would without the line. Three faults running of one subcommand in one repository write a breaker
# there (lib/merge-ahead-call.sh), good for 24 hours, said at the start of every run in that
# repository and noted once in the issue spool; while it stands the script is not run there at all,
# and claude-sync status says it too, with when it ends (claude-config#4839).
# Each subcommand's faults are counted by themselves, so one that faults in every run reaches the
# breaker though the switch read before it answers each time. Each read
# of the switch is recorded too, and three failed reads running (neither a clean answer nor a 404)
# of a switch that was on when last read cleanly are noted in the issue spool, once.
#   A pull request whose branch is under merge-line/ is refused at the first look, in every
# repository, and block-red-merge.sh refuses the same.
#
# A TIMING RECORD OF EVERY RUN (claude-config#4769). At its end, however it ends, it appends one JSON
# line to $MWR_TIMINGS_DIR/<owner>/<repo>.jsonl (by default ~/.claude/state/merge-timings, never
# synced): when it joined the line and took the turn, each update from its base, each wait for the
# base to settle (ended by an update, a look finding the head current, or the run's end), when the checks of each head were seen green and its lessons review done, each
# merge sent, the head it ended on, its exit and the outcome (merged, already-merged, stopped,
# out-of-time, refused, signal or other). Times are epoch seconds from this run's clock. The writer
# is best effort and never changes the exit (L95): a record it cannot write is said on stderr and in
# the log. tools/merge-gap-report.sh reads it, and counts the merges it finds no record for (L90).
#
# AFTER A MERGE THAT LANDED it removes the merged branch's agent worktree when
# check-stale-worktrees.sh --just-merged allows it, and never the folder it was run from
# (claude-config#1521, see tidy_worktree). What it removed, or why it kept it, is said after the
# merge's own line, and nothing about it changes the exit.

set -uo pipefail

# Its own folder by parameter expansion, never dirname, which under a PATH without it gave the
# caller's folder (claude-config#1104, test-lib-self-locate.sh).
MWR_LIB="${BASH_SOURCE[0]%/*}"; [ "$MWR_LIB" != "${BASH_SOURCE[0]}" ] || MWR_LIB=.
MWR_LIB="$(cd "${MWR_LIB:-/}" && pwd)"
MWR_HOOKS="$(cd "$MWR_LIB/.." && pwd)"
# Every script this helper runs is named from the environment only under the hooks' test marker,
# HOOK_TESTS_RUNNING=1, which run-all-tests.sh exports to every suite (claude-config#2231 for the
# privacy gate, #2317 for the rest). This helper reads Claude Code's own environment, so a script named
# there that answers nothing would stand in for a merge gate, the lessons review or the worktree check
# on every merge it makes. Anywhere else the installed script beside it runs, whatever the setting says.
mwr_script(){ # mwr_script <the setting's value> <the installed script or command> -> what to run
  if [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "$1" ]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}
RED_GATE="$(mwr_script "${MWR_RED_GATE:-}" "$MWR_HOOKS/block-red-merge.sh")"
REVIEW_GATE="$(mwr_script "${MWR_REVIEW_GATE:-}" "$MWR_HOOKS/pr-review-gate.sh")"
CHANGELOG_GATE="$(mwr_script "${MWR_CHANGELOG_GATE:-}" "$MWR_HOOKS/require-changelog-tag.sh")"
DESIGN_GATE="$(mwr_script "${MWR_DESIGN_GATE:-}" "$MWR_HOOKS/design-score-gate.sh")"
VERIFY_GATE="$(mwr_script "${MWR_VERIFY_GATE:-}" "$MWR_HOOKS/require-verification-run.sh")"
CLOSING_GATE="$(mwr_script "${MWR_CLOSING_GATE:-}" "$MWR_HOOKS/check-closing-merge.sh")"
WORK_NAMES_GATE="$(mwr_script "${MWR_WORK_NAMES_GATE:-}" "$MWR_HOOKS/check-work-names-merge.sh")"
LESSONS_GATE="$(mwr_script "${MWR_LESSONS_GATE:-}" "$MWR_HOOKS/lessons-merge-gate.sh")"
REVIEW_LIB="$(mwr_script "${MWR_REVIEW_LIB:-}" "$MWR_LIB/pr-review.sh")"
# The wait and the clock name commands this runs as well, so they take the same rule
# (claude-config#2399): outside a test run the sleep on the PATH waits and date is the clock.
SLEEP="$(mwr_script "${MWR_SLEEP:-}" sleep)"
num_or(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
POLL="$(num_or "${MWR_POLL_SECONDS:-}" 60)"; [ "$POLL" -ge 1 ] || POLL=1
DEADLINE="$(num_or "${MWR_DEADLINE_SECONDS:-}" 10800)"
# The wait in line for the repository's turn has its own budget (claude-config#1604, see out_of_time):
# LINE of the line standing still (claude-config#1697, see budget_left), and no ceiling while it moves
# (claude-config#2351). The looks in line up to each move are not counted against MAX_POLLS, so the
# looks it counts are at most one still stretch of LINE plus the deadline (see line_note).
LINE="$(num_or "${MWR_LINE_SECONDS:-}" 10800)"
MAX_POLLS="$(num_or "${MWR_MAX_POLLS:-}" $(( (LINE + DEADLINE) / POLL + 10 )))"
SETTLE="$(num_or "${MWR_SETTLE_SECONDS:-}" 300)"
NOW_CMD="$(mwr_script "${MWR_NOW:-}" "")"
# This Mac's sleep record (claude-config#3534, see bypass_sleep). CLAUDE_SLEEP_RECORD is what the test
# runner hands every suite so that none reads the real one (lib/sleep.sh); here it moves the record
# only under the test marker, as every other setting naming something this runs or reads does, since
# a record named somewhere empty would read as sleep mode being off. With no HOME there is no place
# to look, which is said and refuses, never read as no record.
SLEEP_RECORD="$(mwr_script "${CLAUDE_SLEEP_RECORD:-}" "${HOME:+$HOME/.claude/state/sleep/current.json}")"
GRACE="$(num_or "${MWR_NO_CHECKS_GRACE_SECONDS:-}" 600)"
LIST_WAIT="$(num_or "${MWR_CHECKS_LIST_SECONDS:-}" 300)"
HEARTBEAT="$(num_or "${MWR_HEARTBEAT_SECONDS:-}" 120)"; [ "$HEARTBEAT" -ge 1 ] || HEARTBEAT=1
LAG_WAIT="$(num_or "${MWR_HEAD_LAG_SECONDS:-}" 120)"
TURN_HOLD="$(num_or "${MWR_TURN_HOLD_SECONDS:-}" 3600)"
# How often a run waiting for its turn reads GitHub (claude-config#2715, see the turn's wait below).
LINE_LOOK="$(num_or "${MWR_LINE_LOOK_SECONDS:-}" 600)"; [ "$LINE_LOOK" -ge "$POLL" ] || LINE_LOOK="$POLL"
# A merge GitHub answers "Something went wrong" is tried again (claude-config#2289, see the merge).
MERGE_TRIES="$(num_or "${MWR_MERGE_TRIES:-}" 3)"; [ "$MERGE_TRIES" -ge 1 ] || MERGE_TRIES=1
MERGE_WAIT="$(num_or "${MWR_MERGE_RETRY_SECONDS:-}" 120)"
# A job that waited for a runner is said (claude-config#2714, see pool_note).
POOL_LIMIT="$(num_or "${MWR_POOL_LIMIT:-}" 20)"
POOL_WAIT="$(num_or "${MWR_POOL_WAIT_SECONDS:-}" 60)"
POOL_LOOKBACK="$(num_or "${MWR_POOL_LOOKBACK_SECONDS:-}" 7200)"
wrong_head=""; wrong_tries=0
SELF="bash ~/.claude/hooks/lib/merge-when-ready.sh"

# The log a run was asked to keep (claude-config#2304, see the header): everything it says is
# appended there too, by say and early, and log_result ends it with the exit and what it means.
log=""
to_log(){ [ -z "$log" ] || printf '%s\n' "$1" >> "$log" 2>/dev/null || true; }
early(){ printf 'merge-when-ready: %s\n' "$1" >&2; to_log "merge-when-ready: $1"; exit 1; }
log_result(){   # $1 = the exit
  [ -n "$log" ] || return 0
  local m
  case "$1" in
    0) m="merged" ;;
    1) m="stopped, needing a person; nothing was merged by this stop" ;;
    3) m="out of time while still waiting; nothing was merged, and running the same command again resumes" ;;
    4) m="merged, but the branch was left in place; running the same command again finishes it" ;;
    64) m="refused its arguments; nothing was merged" ;;
    129|130|143) m="stopped by a signal; nothing was merged by this run unless a line above says it merged" ;;
    *) m="ended unexpectedly; read the lines above before assuming anything merged" ;;
  esac
  to_log "merge-when-ready: exit $1: $m."
}

usage(){
  [ -n "${1:-}" ] && { printf 'merge-when-ready: %s\n' "$1" >&2; to_log "merge-when-ready: $1"; }
  echo "usage: $SELF <pr> [--repo owner/name] [--squash|--merge|--rebase] [--delete-branch] [--first] [--log=<file>]" >&2
  exit 64
}

pr=""; repo=""; flags=(); want_first=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|-R)
      [ $# -ge 2 ] || usage "--repo needs owner/name."
      repo="$2"; shift 2 ;;
    --repo=*) repo="${1#--repo=}"; shift ;;
    --log)
      [ $# -ge 2 ] && [ -n "$2" ] || usage "--log needs a file."
      log="$2"; shift 2 ;;
    --log=*)
      log="${1#--log=}"; [ -n "$log" ] || usage "--log needs a file."
      shift ;;
    --squash|-s|--merge|-m|--rebase|-r|--delete-branch|-d) flags+=("$1"); shift ;;
    # The front of the line (claude-config#2474): only the order this Mac's helpers merge in, so it
    # is never passed to gh or to a gate, and every gate still judges the merge (see first_judge).
    --first) want_first=1; shift ;;
    [0-9]*)
      case "$1" in *[!0-9]*) usage "$1 is not a pull request number." ;; esac
      [ -z "$pr" ] || usage "more than one pull request number was given."
      pr="$1"; shift ;;
    *) usage "$1 is not carried: only the merge method is passed to gh pr merge, and --delete-branch is done here after the merge, so nothing here can bypass, defer or override the gates it waits for." ;;
  esac
done
[ -n "$pr" ] || usage "name the pull request by number."
if [ -n "$log" ]; then
  # A relative path names a file relative to where the caller ran this, so it is made absolute here,
  # before the move to the checkout's top below: kept as given, every line after that move would go
  # to a second file the caller never named (lessons review of #2386).
  l="$log"; d="$(dirname -- "$log")"
  if ! d="$(cd -- "$d" 2>/dev/null && pwd -P)"; then
    log=""; usage "--log $l cannot be written: its folder $(dirname -- "$l") does not exist. Nothing was merged."
  fi
  log="$d/$(basename -- "$l")"
  if ! { : >> "$log"; } 2>/dev/null; then log=""; usage "--log $l cannot be written. Nothing was merged."; fi
  to_log "merge-when-ready: started for #$pr${repo:+ in $repo} at $(date '+%Y-%m-%d %H:%M:%S %Z') (pid $$)."
  trap 'log_result $?' EXIT
fi
if [ -n "$repo" ] && ! [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  usage "--repo $repo is not owner/name."
fi
read_key="${PR_REVIEW_READ:-}"
case "$read_key" in *[!a-f0-9]*) usage "PR_REVIEW_READ is not a read key (a key is lowercase hex, copied from the review's refusal)." ;; esac
# The key proves the findings were READ, so it has to come from whoever read them, typed in front of
# this command, which pr-review-gate.sh records before the command runs (claude-config#1673). A key in
# a variable, an export or a substitution was not typed: a Bash loop that greps it from this helper's
# own refusal and runs it again would otherwise merge with nobody having read anything. The record is
# keyed by a secret only the gate creates, so a file a session makes by hand is not one, and this
# never creates that secret: with none, no key is taken (claude-config#1700).
if [ -n "$read_key" ]; then
  # shellcheck source=ai-review-common.sh
  if ! . "$MWR_LIB/ai-review-common.sh" 2>/dev/null || [ "$(type -t ar_helper_key_typed)" != function ]; then
    early "$MWR_LIB/ai-review-common.sh is missing, so whether PR_REVIEW_READ was typed in front of this command cannot be read. Nothing was merged."
  fi
  ar_helper_key_typed "$read_key" || usage "PR_REVIEW_READ was not typed in front of this command, so it does not show the findings were read: a key read out of this helper's output by a script, or carried in a variable or an export, is refused (claude-config#1673). Read the findings, then type the key from the review's refusal: PR_REVIEW_READ=<key> $SELF <pr> ... Nothing was merged."
fi

top="$(git rev-parse --show-toplevel 2>/dev/null)" || usage "run it from a checkout of the repository: the lessons review reads the branch from one."
# Where the caller stands, read before this moves, so the merged branch's worktree is never removed
# from under the session that ran it (claude-config#1521, see tidy_worktree).
caller_dir="$(pwd -P)"
cd "$top" || usage "could not enter $top."

# shellcheck source=merge-read.sh
. "$MWR_LIB/merge-read.sh" 2>/dev/null || early "$MWR_LIB/merge-read.sh is missing, so the pull request cannot be read. Nothing was merged."
# Every merge-read.sh function this helper calls. One older than the helper loads without the newer
# ones, and an undefined function fails only where it is reached (claude-config#4604).
# test-merge-helper-sources.sh fails when the helper calls one this list does not name.
for mr_fn in mt_check_verdicts mt_connect_said mt_gate_read_budget mt_gh_read_class mt_gh_transient mt_gh_went_wrong \
  mt_pr_view mt_remote_slug mt_retry_read mt_signin_said mt_unfinished_runs mt_view_class; do
  declare -F "$mr_fn" >/dev/null || early "$MWR_LIB/merge-read.sh has no $mr_fn, which this helper calls, so it is older than the helper. Reinstall the hooks with claude-sync pull. Nothing was merged."
done
# shellcheck source=gh-poll.sh
. "$MWR_LIB/gh-poll.sh" 2>/dev/null || early "$MWR_LIB/gh-poll.sh, the polling policy every look follows, is missing. Nothing was merged."
POLL_MAX="$(num_or "${MWR_POLL_MAX_SECONDS:-}" "$GHP_MAX_DEFAULT")"; [ "$POLL_MAX" -ge "$POLL" ] || POLL_MAX="$POLL"
interval="$POLL"
# shellcheck source=merge-turn.sh
. "$MWR_LIB/merge-turn.sh" 2>/dev/null || early "$MWR_LIB/merge-turn.sh is missing, so the repository's turn to merge cannot be taken. Nothing was merged."
# shellcheck source=stacked-prs.sh
. "$MWR_LIB/stacked-prs.sh" 2>/dev/null || early "$MWR_LIB/stacked-prs.sh is missing, so the pull requests stacked on a branch cannot be listed. Nothing was merged."
# shellcheck source=touched-suites.sh
. "$MWR_LIB/touched-suites.sh" 2>/dev/null || early "$MWR_LIB/touched-suites.sh is missing, so which suites a pull request touches cannot be read. Nothing was merged."
# shellcheck source=suites-failed-note.sh
. "$MWR_LIB/suites-failed-note.sh" 2>/dev/null || early "$MWR_LIB/suites-failed-note.sh is missing, so which suites a failed job names cannot be read. Nothing was merged."
# A DELIBERATE LOAD WINDOW is named beside every failure (claude-config#1618). On 2026-10-23 this
# helper stopped five times on GitHub reads at a load average of 342 while a builder's load
# reproduction ran, and nothing it said named that load. tools/load-window.sh records each window in
# lib/load-window.sh's record, and load_note says the running or just ended one, or nothing. Missing,
# it says so on a failure rather than staying quiet, since quiet reads as no window (L90).
# shellcheck source=load-window.sh
if ! . "$MWR_LIB/load-window.sh" 2>/dev/null; then
  load_window_note(){ printf '%s is missing, so whether a deliberate load window overlapped this run is unknown.' "$MWR_LIB/load-window.sh"; }
fi
# WHICH PHASE IT IS IN, for tools/load-window.sh (claude-config#1676). A load window used to wait for
# any helper, and on 2026-10-24 got a turn once in 42 tries because another session's helper, mostly
# waiting on a CI run that loads nothing here, was nearly always running. So this run publishes its
# phase through lib/merge-phase.sh: waiting just before each sleep on GitHub (rest), good only until
# that sleep is over plus MP_SLACK_SECONDS, and local before every gate it asks, the lessons review it
# starts and checks, and while that review runs. A record the window cannot believe (none, expired,
# a run that has gone) counts as busy, so a crash can only make a window wait. Missing, the library's
# writers do nothing, and every run of this counts as busy, as before.
# shellcheck source=merge-phase.sh
if ! . "$MWR_LIB/merge-phase.sh" 2>/dev/null; then
  mp_set(){ return 1; }; mp_clear(){ return 0; }; mp_suites_clear(){ return 0; }
fi
# How the merge line's script is run, its faults counted and its breaker kept (claude-config#4770,
# see ahead_switch). Missing, the line is off and the run says so: it merges as it would without it.
# shellcheck source=merge-ahead-call.sh
. "$MWR_LIB/merge-ahead-call.sh" 2>/dev/null || true
# A place in the line is given up however this run ends: a stop, a signal, or the end of the
# script. Only a kill that cannot be caught leaves it, and the next run passes it over (see
# merge-turn.sh). The signals exit, so the EXIT trap runs for them too. The phase record goes the
# same way; one a kill leaves names a pid no longer running, which no reader believes.
# The throwaway clone a conflicted update is merged in (claude-config#1867, see readme_rows_merge)
# goes the same way, however this run ends.
rr_dir=""
rr_cleanup(){ [ -z "$rr_dir" ] || rm -rf "$rr_dir"; rr_dir=""; return 0; }
# And the suites the checks left untested, run before the merge (claude-config#3312, see
# untested_step): its runner's whole process group is stopped, and its throwaway clone removed.
ut_dir=""; ut_pid=""
# The group exists only once perl has run setpgrp, so the runner's own pid is signalled too: a stop
# in its first moments, or a setpgrp that did not happen, still stops it rather than waiting it out.
ut_stop_runner(){
  local i=0
  [ -n "$ut_pid" ] || return 0
  kill -TERM -- "-$ut_pid" 2>/dev/null; kill -TERM "$ut_pid" 2>/dev/null
  while kill -0 "$ut_pid" 2>/dev/null && [ "$i" -lt 5 ]; do "$SLEEP" 1; i=$((i + 1)); done
  kill -KILL -- "-$ut_pid" 2>/dev/null; kill -KILL "$ut_pid" 2>/dev/null
  wait "$ut_pid" 2>/dev/null
  ut_pid=""; ut_hold_clear; return 0
}
ut_cleanup(){ ut_stop_runner; ut_hold_clear; [ -z "$ut_dir" ] || rm -rf "$ut_dir"; ut_dir=""; return 0; }
# While the suites run, a "suites" record tells lib/mac-hold.sh, which an agent reads before a long
# run, that this Mac is held (claude-config#3927, see lib/merge-phase.sh). It names the runner's own
# process rather than this run, so a kill this run cannot catch leaves a record that holds only while
# those suites still run, and its until, their bound plus slack, ends it even then.
ut_hold=""
ut_hold_set(){   # $1 = now
  local until=$(( $1 + UT_MAX + ${MP_SLACK_SECONDS:-60} ))
  ut_hold="$ut_pid"
  ( TURN_PID="$ut_pid"; TURN_PID_START=""; mp_set suites "the suites the checks left untested at ${head:0:7} of $slug#$pr" "$1" "$until" ) \
    || say "Could not record in $(mp_dir 2>/dev/null || echo 'the merge phase folder') that these suites are running, so lib/mac-hold.sh reads this Mac as free while they run."
  return 0
}
ut_hold_clear(){ [ -z "$ut_hold" ] || mp_suites_clear "$ut_hold"; ut_hold=""; return 0; }
# The folder expected_runs hands its reader (claude-config#4317), removed however the run ends.
ex_dir=""
ex_cleanup(){ [ -z "$ex_dir" ] || rm -rf "$ex_dir"; ex_dir=""; return 0; }
# The clone untouched_red reads which suites a pull request touches in, removed however the run ends.
uc_dir=""
uc_cleanup(){ [ -z "$uc_dir" ] || rm -rf "$uc_dir"; uc_dir=""; return 0; }
# The timing record (claude-config#4769, see the header). Each tm_ list holds what was seen, one
# entry a line: an epoch second, or "<head> <epoch second>" for a head's checks and review. Only the
# first sighting of each head's green checks and finished review is kept, so a look repeated while
# the gates are asked does not move it.
tm_joined=""; tm_taken=""; tm_updates=""; tm_settles=""; tm_settle_from=""; tm_green=""; tm_review=""
tm_sent=""; tm_merged=""; tm_untouched=""
# Every list is assigned by its literal name: the Slack drafts gate stops following this script's
# variables at the first call of a function that binds a name through a variable, and then cannot
# work out the path this script sources.
tm_add(){   # tm_add <list> <entry>
  case "$1" in
    tm_joined) tm_joined="$tm_joined$2"$'\n' ;;
    tm_taken) tm_taken="$tm_taken$2"$'\n' ;;
    tm_updates) tm_updates="$tm_updates$2"$'\n' ;;
    tm_settles) tm_settles="$tm_settles$2"$'\n' ;;
    tm_green) tm_green="$tm_green$2"$'\n' ;;
    tm_review) tm_review="$tm_review$2"$'\n' ;;
    tm_sent) tm_sent="$tm_sent$2"$'\n' ;;
    tm_untouched) tm_untouched="$tm_untouched$2"$'\n' ;;
    *) echo "merge-when-ready: no timing list named $1" >&2 ;;
  esac
}
tm_mark(){   # tm_mark <tm_green|tm_review> <head>: the first time that head is seen so
  local seen
  case "$1" in
    tm_green) seen="$tm_green" ;;
    tm_review) seen="$tm_review" ;;
    *) echo "merge-when-ready: no timing list named $1" >&2; return 0 ;;
  esac
  case $'\n'"$seen" in *$'\n'"$2 "*) return 0 ;; esac
  tm_add "$1" "$2 $(now)"
}
tm_settle_end(){   # tm_settle_end <what ended it> [<when>]: closes the open settle wait, if one is
  [ -n "$tm_settle_from" ] || return 0
  tm_add tm_settles "$tm_settle_from ${2:-$(now)} $1"; tm_settle_from=""
}
# An update is recorded only once it worked, at the time it was sent: one refused for the rate limit,
# or refused outright, updated nothing.
tm_updated(){ tm_settle_end update "$1"; tm_add tm_updates "$1"; }   # tm_updated <when it was sent>
tm_write(){   # tm_write <exit>: one line appended, never a change to the exit
  local rc="$1" dir file outcome line ended
  [ -n "${slug:-}" ] && [ -n "${t0:-}" ] || return 0
  ended="$(now 2>/dev/null)" || ended=""
  case "$ended" in ''|*[!0-9]*) ended="$(date +%s)" ;; esac
  [ -z "$tm_settle_from" ] || { tm_settles="$tm_settles$tm_settle_from $ended end"$'\n'; tm_settle_from=""; }
  case "$rc" in
    0|4) if [ -n "$tm_merged" ]; then outcome=merged; else outcome=already-merged; fi ;;
    1) outcome=stopped ;;
    3) outcome=out-of-time ;;
    64) outcome=refused ;;
    129|130|143) outcome=signal ;;
    *) outcome=other ;;
  esac
  dir="${MWR_TIMINGS_DIR:-$HOME/.claude/state/merge-timings}/${slug%%/*}"
  file="$dir/${slug#*/}.jsonl"
  line="$(jq -nc --arg repo "$slug" --arg pr "$pr" --arg started "$t0" --arg ended "$ended" --arg rc "$rc" \
    --arg outcome "$outcome" --arg head "${head:-}" --arg joined "$tm_joined" --arg taken "$tm_taken" \
    --arg updates "$tm_updates" --arg settles "$tm_settles" --arg green "$tm_green" --arg review "$tm_review" \
    --arg sent "$tm_sent" --arg untouched "$tm_untouched" '
    def nums: split("\n") | map(select(length > 0) | tonumber);
    def marks: split("\n") | map(select(length > 0) | split(" ") | {head: .[0], at: (.[1] | tonumber)});
    {v: 1, repo: $repo, pr: ($pr | tonumber), started: ($started | tonumber), ended: ($ended | tonumber),
     exit: ($rc | tonumber), outcome: $outcome, head: $head,
     turn_joined: ($joined | nums), turn_taken: ($taken | nums), updates: ($updates | nums),
     settle_waits: ($settles | split("\n") | map(select(length > 0) | split(" ")
       | {from: (.[0] | tonumber), to: (.[1] | tonumber), until: .[2]})),
     checks_green: ($green | marks), review_done: ($review | marks), merge_sent: ($sent | nums),
     untouched_red: ($untouched | split("\n") | map(select(length > 0) | fromjson))}' 2>/dev/null)" \
    && [ -n "$line" ] && mkdir -p "$dir" 2>/dev/null && printf '%s\n' "$line" 2>/dev/null >> "$file" && return 0
  printf 'merge-when-ready: could not append this run'"'"'s timing record to %s, so tools/merge-gap-report.sh counts this run as one with no record. The exit is unchanged.\n' "$file" >&2
  to_log "merge-when-ready: could not append this run's timing record to $file. The exit is unchanged."
  return 0
}
trap 'mwr_rc=$?; turn_leave; mp_clear; rr_cleanup; ut_cleanup; uc_cleanup; ex_cleanup; ( tm_write "$mwr_rc" ); log_result "$mwr_rc"' EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
for t in gh jq git; do
  command -v "$t" >/dev/null 2>&1 || early "$t is not on PATH. Nothing was merged."
done
slug="${repo:-$(mt_remote_slug)}"
[ -n "$slug" ] || usage "this checkout has no GitHub origin; name the repository with --repo owner/name."

# The clock is a seam like the sleep (L524): MWR_NOW names a command printing epoch seconds, under the
# test marker only (see NOW_CMD). A read that gives no time is asked again, up to three reads in all
# (claude-config#2327): the command can fail to run at all under load, and one read of the real clock
# in the middle of a run on the injected one crosses every deadline at once. Only a clock that gives
# no time three times running is read past, to the real clock, and that is said on stderr, since
# stdout is the time the caller reads.
now(){
  local t="" reads=0
  if [ -n "$NOW_CMD" ]; then
    while [ "$reads" -lt 3 ]; do
      t="$("$NOW_CMD" 2>/dev/null)"; reads=$((reads + 1))
      case "$t" in ''|*[!0-9]*) ;; *) printf '%s' "$t"; return 0 ;; esac
    done
    printf 'merge-when-ready: the clock named in MWR_NOW (%s) gave no time in %s reads, so the real clock is read instead.\n' "$NOW_CMD" "$reads" >&2
  fi
  date +%s
}
t0="$(now)"
# This run, as lib/merge-target.sh's record of refused sign ins names it (claude-config#1626), handed
# to every gate it asks, so the run and its gates count as one run there, not several.
export MT_SIGNIN_RUN="mwr-$$-$t0"
dur(){ if [ "$1" -ge 60 ]; then printf '%dm %02ds' "$(($1 / 60))" "$(($1 % 60))"; else printf '%ds' "$1"; fi; }
elapsed(){ dur $(( $(now) - t0 )); }
say(){ local l; l="$(printf 'merge-when-ready: [%s] %s' "$(elapsed)" "$*")"; printf '%s\n' "$l"; to_log "$l"; }
# Text this run prints that is not one of its own lines (the lessons review's verdict), logged the same.
emit(){ printf '%s\n' "$1"; to_log "$1"; }
# Every stop after a merge that landed (finish_branch, and a pull request found already merged)
# tidies the merged branch's agent worktree once its own line is said. The tidy is never able to
# change the exit: a merge that landed is reported as landed whatever the tidy found.
merged_now=""
load_note(){ local n; n="$(load_window_note "$(now)")"; [ -z "$n" ] || say "$n"; }
stop(){ say "$2"; [ "$1" = 0 ] || load_note; [ -z "$merged_now" ] || { merged_now=""; tidy_worktree || true; }; exit "$1"; }

# The phase this run publishes (claude-config#1676, see the trap above). phase_local before local
# work; rest, the one way this run sleeps, publishes waiting for exactly that sleep, or local while
# its lessons review runs in the background (review_busy), since that review is local work too.
review_busy=""; last_status=""; head=""
phase_local(){ mp_set local "$1" "$(now)" "" || true; }
rest(){   # $1 = seconds
  local t; t="$(now)"
  if [ -n "$review_busy" ]; then
    mp_set local "the lessons review of ${head:0:7} is running" "$t" "" || true
  else
    mp_set waiting "${last_status:-waiting on GitHub}" "$t" $(( t + $1 + ${MP_SLACK_SECONDS:-60} )) || true
  fi
  "$SLEEP" "$1"
}

account=""
gh_as(){
  if [ -n "$account" ]; then
    local tok; tok="$(gh auth token -u "$account" 2>/dev/null)" || tok=""
    [ -n "$tok" ] && { GH_TOKEN="$tok" gh "$@"; return; }
  fi
  gh "$@"
}

# THE MERGE LINE'S SWITCH (claude-config#4770, see the header). ahead_on is set only by a switch read
# cleanly as on, in this run, with no breaker standing, and every fault clears it, so each use of the
# line below is one test of it and a run with it empty asks GitHub what it always asked. The script
# and its bound are named from the environment only under the test marker (see mwr_script).
AHEAD_SCRIPT="$(mwr_script "${MWR_LINE_SCRIPT:-}" "$MWR_LIB/merge-ahead.sh")"
AHEAD_BOUND="$(num_or "${MWR_LINE_TIMEOUT_SECONDS:-}" 60)"; [ "$AHEAD_BOUND" -ge 1 ] || AHEAD_BOUND=1
ahead_on=""; ahead_asked=""; ahead_breaker=""
ahead_et(){ TZ=America/New_York date -r "$1" '+%Y-%m-%d %-I:%M %p ET' 2>/dev/null || TZ=America/New_York date -d "@$1" '+%Y-%m-%d %-I:%M %p ET' 2>/dev/null || printf 'epoch second %s' "$1"; }
ahead_spool(){
  bash "$MWR_LIB/issue-spool.sh" note "$top" "$1" "merge-when-ready.sh" >/dev/null 2>&1 \
    || say "That could not be noted in the issue spool (lib/issue-spool.sh), so it is said only here."
}
ahead_off_until(){ printf 'Until then every run here merges as it would without the line. To end that sooner, remove %s.' "$MAH_DIR/breaker"; }
ahead_breaker_said(){ say "The merge line (lib/merge-ahead.sh) is off for $slug on this Mac until $(ahead_et "$MAH_UNTIL"). $(mah_why_said) $(ahead_off_until)"; }
# Before the first look: a breaker standing in this repository is said at the start of every run.
ahead_start(){
  if ! declare -F mah_run >/dev/null; then
    ahead_breaker=1
    say "$MWR_LIB/merge-ahead-call.sh is missing, so the merge line (lib/merge-ahead.sh) cannot be run and this run merges as it would without it. Reinstall the hooks with claude-sync pull."
    return 0
  fi
  if ! mah_init "$slug" "$AHEAD_SCRIPT" "$AHEAD_BOUND"; then
    ahead_breaker=1
    say "The merge line (lib/merge-ahead.sh) keeps what it knows by owner and name, and $slug is not one, so this run merges as it would without the line."
    return 0
  fi
  if mah_breaker "$(now)"; then ahead_breaker=1; fi
  case "$MAH_BREAKER" in
    standing) ahead_breaker_said ;;
    rewritten) say "The merge line's breaker for $slug ($MAH_DIR/breaker) could not be read as a breaker ending within $(( MAH_BREAKER_SECONDS / 3600 )) hours, so it was written again and ends at $(ahead_et "$MAH_UNTIL"). $(ahead_off_until)" ;;
    ended) say "The merge line's breaker for $slug ended at $(ahead_et "$MAH_UNTIL"), so its switch is asked again." ;;
  esac
}
# After a fault, which mah_run or mah_fault has counted: said, and the line is off for this run.
ahead_faulted(){
  ahead_on=""
  say "The merge line's script faulted ($MAH_FAULT), so this run merges as it would without the line ($(if [ -n "$MAH_COUNT" ]; then printf 'fault %s of %s running in %s' "$MAH_COUNT" "$MAH_FAULTS" "$slug"; else printf 'the fault could not be counted in %s' "$MAH_DIR"; fi))."
  [ -n "$MAH_TRIPPED" ] || return 0
  ahead_breaker=1
  ahead_breaker_said
  ahead_spool "merge-when-ready.sh turned the merge line off for $slug on this Mac until $(ahead_et "$MAH_UNTIL"): lib/merge-ahead.sh faulted $MAH_FAULTS times running, the last time because ${MAH_WHY:0:160}. Merges there go on as they did without the line. Once the cause is fixed, remove $MAH_DIR/breaker to end it sooner."
}
ahead_call(){   # ahead_call <subcommand> [arguments]: 0 with its answer in MAH_ANS; 1 on a fault, said
  local tok=""
  [ -z "$account" ] || tok="$(gh auth token -u "$account" 2>/dev/null)" || tok=""
  mah_run "$(now)" "$tok" "$@" && return 0
  ahead_faulted
  return 1
}
ahead_unread(){ mah_fault "$(now)" "$1" "$1 answered '${MAH_ANS:0:120}', which is not an answer it gives"; ahead_faulted; }
# Once a run, at the first look that finds the pull request open on the default branch.
ahead_switch(){
  local verdict reason how n names
  ahead_on=""
  [ -z "$ahead_breaker" ] || return 0
  ahead_call enabled --repo "$slug" || return 0
  read -r verdict reason how _ <<<"$MAH_ANS"
  case "$verdict $how" in
    "on read=clean"|"off read=clean"|"off read=absent"|"off read=failed"|"off read=none") ;;
    *) ahead_unread enabled; return 0 ;;
  esac
  # Each subcommand's run of faults ends at its own answer and no other's (see merge-ahead-call.sh):
  # this one is asked first in every run, so its answer must not end the count of what follows it.
  mah_ok enabled
  mah_switch_read "$(now)" "$verdict" "${how#read=}"
  [ -z "$MAH_SWITCH_UNKEPT" ] || say "The read of the merge line's switch in $slug could not be recorded in $MAH_DIR/switch, so a switch that stops being readable there will not be noticed."
  if [ "$how" = "read=failed" ] && [ "$MAH_LAST_CLEAN" = on ]; then
    say "The merge line's switch in $slug (.claude/merge-ahead.json) could not be read ($reason), and it was on when last read, so the line is off for this run."
  fi
  # A switch-off made by hand has no end of its own, so every run it turns off says where it is.
  [ "$reason" != off-file ] || say "The merge line (lib/merge-ahead.sh) is off on this Mac for every repository, because the file $MAH_ROOT/OFF is there. Remove that file to have each repository's own switch asked again."
  [ -z "$MAH_SWITCH_LOST" ] || ahead_spool "merge-when-ready.sh could not read the merge line's switch (.claude/merge-ahead.json) in $slug $MAH_SWITCH_LOST times running ($reason), and it was on when last read cleanly, so pull requests there are merging without the line."
  [ "$verdict" = on ] || return 0
  ahead_on=1
  say "The merge line (lib/merge-ahead.sh) is switched on for $slug."
  ahead_call sweep --repo "$slug" || return 0
  case "$MAH_ANS" in
    "clean calls="*) mah_ok sweep ;;
    "leftover "*)
      mah_ok sweep
      read -r _ n names _ <<<"$MAH_ANS"
      say "$slug holds $n branch(es) under merge-line/ ($names). The merge line makes none yet, so none is its own and nothing was deleted." ;;
    "unreadable "*)
      mah_ok sweep
      say "The merge line could not list the branches under merge-line/ in $slug, so whether one was left behind is not known." ;;
    *) ahead_unread sweep ;;
  esac
}
# A merge this run made, recorded in this Mac's merged ledger. $1 is the view it was read back in,
# whose merge commit is absent when the merge was found by a later look.
ahead_record_merge(){
  local sha at
  [ -n "$ahead_on" ] || return 0
  sha="$(printf '%s' "$1" | jq -r '.mergeCommit.oid // ""' 2>/dev/null)" || sha=""
  at="$(printf '%s' "$1" | jq -r '.mergedAt // ""' 2>/dev/null)" || at=""
  # Each is passed as one word or not at all: anything but a commit or a time is left out.
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || sha=""
  [[ "$at" =~ ^[0-9TZ:-]+$ ]] || at=""
  ahead_call record-merge --repo "$slug" --pr "$pr" --head "$head" --now "$(now)" ${sha:+--sha "$sha"} ${at:+--merged-at "$at"} || return 0
  case "$MAH_ANS" in
    "recorded sha="*|"already sha="*) mah_ok record-merge ;;
    *) ahead_unread record-merge ;;
  esac
}

# The exact command the gates judge and gh runs, as one line of text and as an argument list.
# --delete-branch is taken out of it and done here, after the merge (claude-config#1337, see
# finish_branch), so the gates judge the command that actually runs.
want_delete=""; method=""
merge_argv=(pr merge "$pr" --repo "$slug")
for f in ${flags[@]+"${flags[@]}"}; do
  case "$f" in --delete-branch|-d) want_delete=1 ;; *) merge_argv+=("$f"); method="$f" ;; esac
done
# $2 is --admin for the one bypass merge this sends itself (claude-config#3534, see bypass_judge),
# and nothing for every other merge.
merge_text(){ printf 'gh'; printf ' %s' "${merge_argv[@]}" ${2:+"$2"} --match-head-commit "$1"; }

# Hand one gate a PreToolUse payload for the merge command; prints its reason when it refuses.
# MWR_DELETE_BRANCH tells block-red-merge.sh this run was asked for --delete-branch, which the merge
# command no longer carries, so the rerun command it suggests keeps it (claude-config#1351).
# MT_GATE_READ_BUDGET_SECONDS hands each gate a longer read budget than it keeps under the harness
# (lib/merge-target.sh's mt_gate_read_budget, claude-config#1615): asked from here a gate runs under no
# hook timeout, and at a load average of 342 require-verification-run.sh spent its 15 seconds before it
# could read areas.json, twice. MWR_GATE_READ_BUDGET_SECONDS (90) is a setting, not a measurement; a
# budget only bounds how long a read is asked again, and a read that never answers still refuses.
GATE_BUDGET="$(num_or "${MWR_GATE_READ_BUDGET_SECONDS:-}" 90)"

# A GATE THAT RAN OUT OF ITS OWN TIME DECIDED NOTHING, so it is asked again (claude-config#2558). On
# 2026-11-09, with this Mac out of memory, this stopped three times on check-work-names-merge.sh
# saying "this hook's read budget of 15 seconds was spent" (that gate caps its budget at 15 whatever
# it is handed) when the same read by hand took 3.6 seconds, and each stopped pull request lost its
# place in the line. A refusal carrying that sentence, which check-work-names-merge.sh,
# check-closing-merge.sh and require-verification-run.sh each build as BUDGET_SPENT, is asked again
# up to MWR_GATE_TIMEOUT_TRIES (4) times in all, MWR_GATE_TIMEOUT_RETRY_SECONDS (30) apart through the
# injected sleep (L524), each retry said in this run's log; both are settings, not measurements. A
# gate that still has no time after that stops the run as before, saying how many asks it had. Any
# other refusal is a decision and stops it at once, unasked again. test-merge-when-ready-turn.sh reads
# the sentence from each gate's own source, so a gate that rewords it fails the suite.
GATE_TRIES="$(num_or "${MWR_GATE_TIMEOUT_TRIES:-}" 4)"; [ "$GATE_TRIES" -ge 1 ] || GATE_TRIES=1
GATE_WAIT="$(num_or "${MWR_GATE_TIMEOUT_RETRY_SECONDS:-}" 30)"
gate_out_of_time(){ case "$1" in *"read budget of "*" seconds was spent"*) return 0 ;; esac; return 1; }
ask_gate(){   # $1 = gate script, $2 = command text; prints the refusal's reason, as ask_gate_once does
  local ask=1 why
  while :; do
    why="$(ask_gate_once "$1" "$2")" && return 0
    gate_out_of_time "$why" || { printf '%s' "$why"; return 1; }
    if [ "$ask" -ge "$GATE_TRIES" ]; then
      [ "$ask" -gt 1 ] && why="$why (it ran out of its own time on each of $ask asks, $(dur "$GATE_WAIT") apart)"
      printf '%s' "$why"; return 1
    fi
    # On stderr: the caller keeps stdout for a refusal's reason.
    say "${1##*/} ran out of its own time and decided nothing (ask $ask of $GATE_TRIES); asking it again in $(dur "$GATE_WAIT")." >&2
    rest "$GATE_WAIT"
    ask=$((ask + 1))
  done
}
ask_gate_once(){   # $1 = gate script, $2 = command text
  local payload out rc reason context
  # A gate is local work (claude-config#1676): it runs here, and a load window must not overlap it.
  phase_local "asking ${1##*/} about the merge of #$pr"
  payload="$(jq -nc --arg c "$2" --arg d "$top" '{session_id:"merge-when-ready",cwd:$d,hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c}}')"
  out="$(printf '%s' "$payload" | MWR_DELETE_BRANCH="$want_delete" MT_GATE_READ_BUDGET_SECONDS="$GATE_BUDGET" bash "$1" 2>&1)"; rc=$?
  reason="$(printf '%s' "$out" | jq -r 'select(.hookSpecificOutput.permissionDecision == "deny") | .hookSpecificOutput.permissionDecisionReason' 2>/dev/null)"
  if [ "$rc" -ne 0 ] || [ -n "$reason" ]; then
    printf '%s' "${reason:-$out}"
    return 1
  fi
  # An allow can carry what the gate wanted the session to read, as the verification run gate's warn
  # mode verdict does (claude-config#1529). A typed merge hands that to the session; here it goes to
  # this run's log, on stderr because the caller keeps stdout for a refusal's reason.
  context="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
  [ -n "$context" ] && say "${1##*/} allows the merge and says: $context" >&2
  return 0
}

# THE READS ARE ASKED AGAIN when GitHub did not answer (claude-config#1061). On 2026-10-09 two
# queued merges each waited 7 to 16 minutes for CI, then stopped on one "TLS handshake timeout" or
# "connection reset by peer" reading the compare, and the wait was thrown away. So each read below
# is a reader that sets its globals and returns 0 (answered), 1 (GitHub answered no, or failed in a
# way nobody recognised), 2 (GitHub's server failed or did not answer in time, mt_gh_transient),
# MT_SIGNIN_RC (GitHub refused the sign in, below) or MT_CONNECT_RC (the network to GitHub failed,
# below), and with_retries asks again only on those last three, READ_TRIES times in all with READ_WAIT between, through the
# same injected sleep (L524). A read still failing after that stops exactly as before, naming the
# last error: nothing merges on an unconfirmed read. A write (update-branch, the merge) is never
# asked again here: its failure can be a refusal, and it is judged by reading the state it left.
#
# A SIGN IN GITHUB REFUSED (a 401 "Requires authentication") is asked again by the same rule (claude-config#1615): on 2026-10-23,
# at load averages up to 342, three runs stopped on "HTTP 401: Requires authentication" while waiting
# their turn, and a read seconds later answered. The reading of it is lib/merge-target.sh's
# (mt_gh_read_class, MT_SIGNIN_RC), every retry says it as the sign in refused with what a token read
# straight after came to, and one that outlasts the tries stops as GitHub refusing the sign in N times
# (signin_or_unread), never as a pull request GitHub could not show (L11).
#
# A CONNECTION GH COULD NOT MAKE ("error connecting to api.github.com") is asked again by the same
# rule too (claude-config#1675): on 2026-10-24 it stopped #1640 at 41m 36s with no retry, and another
# builder's run the same way, because it names none of the transport words and was believed. The
# reading is lib/merge-target.sh's (MT_CONNECT_RC), each retry says it as this Mac not connecting, and
# one that outlasts the tries stops as that, N times, never as GitHub not answering or refusing. Since
# claude-config#1735 that is every network failure gh prints (a dial that failed stopped #1732 at once
# on 2026-10-25), and one whose connection was made and then failed (a reset, a read timeout) is said
# as the connection lost rather than never made (MT_CONNECT_PHASE).
READ_TRIES="$(num_or "${MWR_READ_TRIES:-}" 4)"; [ "$READ_TRIES" -ge 1 ] || READ_TRIES=1
READ_WAIT="$(num_or "${MWR_READ_RETRY_SECONDS:-}" 20)"
read_err=""
reading=""
announce_retry(){
  if [ "${2:-}" = "$MT_SIGNIN_RC" ] && [ "${MT_SIGNIN_KIND:-}" = notoken ]; then
    say "gh read no token to sign in with reading $reading (try $1 of $READ_TRIES: ${read_err:0:200}); asking again in ${READ_WAIT}s."
  elif [ "${2:-}" = "$MT_SIGNIN_RC" ]; then
    say "GitHub refused the sign in reading $reading (try $1 of $READ_TRIES: ${read_err:0:200}; a token read straight after came back ${MT_SIGNIN_TOKEN:-unread}); asking again in ${READ_WAIT}s."
  elif [ "${2:-}" = "$MT_CONNECT_RC" ] && [ "${MT_CONNECT_PHASE:-}" = dropped ]; then
    say "Lost the connection to GitHub reading $reading (try $1 of $READ_TRIES: ${read_err:0:200}): it failed before GitHub's answer arrived; asking again in ${READ_WAIT}s."
  elif [ "${2:-}" = "$MT_CONNECT_RC" ]; then
    say "Could not connect to GitHub reading $reading (try $1 of $READ_TRIES: ${read_err:0:200}): gh could not reach it from this Mac, so GitHub never saw the read; asking again in ${READ_WAIT}s."
  else
    say "GitHub did not answer reading $reading (try $1 of $READ_TRIES: ${read_err:0:200}); asking again in ${READ_WAIT}s."
  fi
  signin_across_runs
  load_note
}
# What lib/merge-target.sh's ledger of refused sign ins says across runs (claude-config#1626), each said
# once a run: the count once the day holds enough to mean gh's sign in is failing often, and a refusal
# that could not be recorded. A stop's mt_signin_said leaves out a count this has already said.
MT_SIGNIN_TREND_SAID=""; MT_SIGNIN_RECORD_NOTE_SAID=""
signin_across_runs(){
  if [ -n "${MT_SIGNIN_TREND:-}" ] && [ -z "$MT_SIGNIN_TREND_SAID" ]; then say "$MT_SIGNIN_TREND."; MT_SIGNIN_TREND_SAID=1; fi
  if [ -n "${MT_SIGNIN_RECORD_NOTE:-}" ] && [ -z "$MT_SIGNIN_RECORD_NOTE_SAID" ]; then say "$MT_SIGNIN_RECORD_NOTE."; MT_SIGNIN_RECORD_NOTE_SAID=1; fi
  return 0
}
# The loop itself is mt_retry_read, shared with block-red-merge.sh's own reads (claude-config#1081).
# A reader answering 5 was refused for GitHub's rate limit (claude-config#1482, lib/gh-poll.sh's
# ghp_rate_limited): never asked again here, since asking again in seconds is what a rate limit
# forbids. The session's looks are paused (rate_pause), and the caller goes round, where the next
# look waits out the pause.
# The wait between tries is a wait on GitHub, published as one (claude-config#1676), saying what it
# is asked again for without changing the line a later wait compares itself with.
rest_retry(){ local s="$last_status"; last_status="asking GitHub again for $reading"; rest "$1"; last_status="$s"; }
# A NETWORK OUTAGE IS WAITED THROUGH (claude-config#2303). On 2026-11-05 an outage of about 40 minutes
# stopped all ten helpers one session had queued, each after its four tries a minute apart, and every
# one had to be started again by hand, the queue order rebuilt. A read the network never carried to
# GitHub, or whose connection failed before any answer came (MT_CONNECT_RC, either phase), is safe to
# ask again: GitHub gave no answer, and a read changes nothing. So when EVERY try of a round failed
# that way, the rounds go on, READ_WAIT apart, through the same injected sleep and clock (L524), until
# GitHub answers or NET_WAIT seconds have passed since the read began. A round holding any answer
# GitHub gave (its server failing, a refused sign in, a refusal) ends as it always did, so only the
# network is waited on. The wait is said as waiting on the network, with how long, every HEARTBEAT
# rather than every try, and a stop at the limit says how long it waited (signin_or_unread).
# MWR_NET_WAIT_SECONDS (3600: the 60 minutes a helper may hold the turn, so a dead network still ends
# in a clear stop the same day; a setting, not a measurement). 0 stops after one round, as before.
NET_WAIT="$(num_or "${MWR_NET_WAIT_SECONDS:-}" 3600)"
net_waited=""; net_t0=0; net_said=""
net_heartbeat(){
  local t; t="$(now)"
  [ -z "$net_said" ] || [ $(( t - net_said )) -ge "$HEARTBEAT" ] || return 0
  say "Waiting on the network: GitHub has not been reachable for $(dur $(( t - net_t0 ))) reading $reading (${read_err:0:200}); asking again every ${READ_WAIT}s, and it stops once it has waited $(span "$NET_WAIT") (MWR_NET_WAIT_SECONDS)."
  net_said="$t"
}
# Inside a round of the wait, a try the network failed is only the heartbeat; any other is said as today.
announce_net(){ if [ "${2:-}" = "$MT_CONNECT_RC" ]; then net_heartbeat; else announce_retry "$@"; fi; }
rest_net(){ local s="$last_status"; last_status="waiting on the network to reach GitHub for $reading"; rest "$1"; last_status="$s"; }
# Whether the round mt_retry_read just made failed on the network on every try.
net_round(){ [ "$1" -eq "$MT_CONNECT_RC" ] && [ "${MT_CONNECT_FAILS:-0}" -ge "$READ_TRIES" ]; }
with_retries(){   # $1 = what is being read, for the line it says; $2 = the reader
  local rc fails unreached dropped
  reading="$1"; net_waited=""; net_t0="$(now)"; net_said=""
  mt_retry_read "$READ_TRIES" "$READ_WAIT" rest_retry "" announce_retry "$2"; rc=$?
  if [ "$NET_WAIT" -gt 0 ] && net_round "$rc"; then
    fails="$MT_CONNECT_FAILS"; unreached="$MT_CONNECT_UNREACHED"; dropped="$MT_CONNECT_DROPPED"
    while [ $(( $(now) - net_t0 )) -lt "$NET_WAIT" ]; do
      net_heartbeat
      rest_net "$READ_WAIT"
      mt_retry_read "$READ_TRIES" "$READ_WAIT" rest_net "" announce_net "$2"; rc=$?
      fails=$(( fails + ${MT_CONNECT_FAILS:-0} )); unreached=$(( unreached + ${MT_CONNECT_UNREACHED:-0} )); dropped=$(( dropped + ${MT_CONNECT_DROPPED:-0} ))
      net_round "$rc" || break
    done
    net_waited=$(( $(now) - net_t0 ))
    if net_round "$rc"; then
      # Still the network at the limit: the stop counts every try the wait made.
      MT_CONNECT_FAILS="$fails"; MT_CONNECT_UNREACHED="$unreached"; MT_CONNECT_DROPPED="$dropped"
    else
      [ "$rc" -eq 0 ] && say "GitHub answered again reading $1 after $(dur "$net_waited") of waiting on the network; carrying on."
      net_waited=""
    fi
  fi
  [ "$rc" -eq 5 ] && rate_pause "reading $1" "$read_err"
  return "$rc"
}
# The limits as the account that was refused sees them, headers and all, for the pause's length.
probe_limits(){ gh_as api -i rate_limit 2>&1; }
# A rate limit answer to $1 (what was asked): every loop in the session pauses (lib/gh-poll.sh), and
# this says so as a rate limit, starting the wait the next look's slot is held for.
rate_pause(){   # $1 = what was asked, $2 = GitHub's answer
  local t
  ghp_rate_pause "$2" "$(now)" probe_limits
  t="$(now)"
  say "GitHub refused $1 for its rate limit (${2:0:200}): $GHP_SAID. This session's looks at GitHub wait $(dur "$GHP_WAIT") for it."
  wait_key="pause"; wait_since="$t"; last_said="$t"; last_status=""
}
tried(){ [ "$1" -eq 2 ] && [ "$READ_TRIES" -gt 1 ] && printf ', still failing after %s tries over %ss' "$READ_TRIES" "$(( (READ_TRIES - 1) * READ_WAIT ))"; }
# The clause a stop names a failed read with: "could not read <what> (<GitHub's error>, still failing
# after...)", or, when GitHub refused the sign in on every try, that in its own words (#1615), and
# when gh could not connect to GitHub on every try, that in its own (#1675).
signin_or_unread(){   # $1 = what was being read, $2 = what with_retries returned, $3 = the verb (read)
  if [ "$2" -eq "$MT_SIGNIN_RC" ]; then
    mt_signin_said "$1" "${read_err:0:300}"
  elif [ "$2" -eq "$MT_CONNECT_RC" ]; then
    # After a wait on the network (claude-config#2303), how long it waited comes first.
    [ -z "$net_waited" ] || printf 'waited %s on the network (MWR_NET_WAIT_SECONDS), and ' "$(dur "$net_waited")"
    mt_connect_said "$1" "${read_err:0:300}"
  else
    printf 'could not %s %s (%s%s)' "${3:-read}" "$1" "$read_err" "$(tried "$2")"
  fi
}
read_pr(){   # sets view_env
  local rc
  view_env="$(mt_pr_view "$pr" "number,state,headRefOid,headRefName,baseRefName,isCrossRepository,headRepositoryOwner,headRepository,statusCheckRollup,mergeStateStatus,url" "$slug" "$slug")"
  mt_view_class "$view_env"; rc=$?
  read_err="$MT_VIEW_ERR"
  [ "$rc" -ne 0 ] && ghp_rate_limited "$read_err" && return 5
  [ "$rc" -eq 0 ] || read_err="${read_err:-no answer}"
  return "$rc"
}
# The workflow runs GitHub has created for the head and not finished (claude-config#1087): sets
# runs_pending, runs_failed (the head's runs that finished as a failure), which
# rerun_failed_start reads (claude-config#2537), and runs_done (the names of those that finished any
# other way), which no_checks_wait reads (claude-config#3254), and runs_paths (the workflow file of
# each run), which expected_runs reads (claude-config#4317). Asked as the account this run merges as, once
# resolve_merger has chosen it, and before that as the one that could see the pull request (#2629).
read_runs(){
  local rc
  mt_unfinished_runs "$slug" "$head" "$account"; rc=$?
  runs_pending="$MT_RUNS_PENDING"; runs_failed="$MT_RUNS_FAILED"; runs_done="${MT_RUNS_DONE:-}"; runs_paths="${MT_RUNS_PATHS:-}"; read_err="$MT_RUNS_ERR"
  [ "$rc" -ne 0 ] && ghp_rate_limited "$read_err" && return 5
  return "$rc"
}
# A CI START THAT NEVER BEGAN (claude-config#2537). On 2026-11-09 pull requests #2495, #2496 and
# #2534 stopped on block-red-merge.sh's "PR has NO checks at all": each head's tests run had finished
# as a failure with zero jobs ("This run likely failed because of a workflow file issue") while main's
# workflow was fine, during a burst of six or seven runs starting at once, and a plain `gh run rerun`
# started each properly. So a run of exactly that shape (finished as a failure, for this head, with no
# jobs at all, on its first attempt) is re-run here, once per head, and said. Nothing else is: a run
# whose jobs ran and failed is a real failure, and a run on a later attempt has had its re-run, from
# this helper or anyone, so a second failed start stops exactly as it always did. Nothing is judged
# green here either: whatever the re-run reports still has to satisfy block-red-merge.sh. A jobs read
# or a re-run that fails is said and leaves the run alone, so the gate decides as it did before.
# Returns 0 when it re-ran a run, and moves the head's grace for reporting no checks to now, so a look
# that comes before GitHub shows the new attempt waits for it rather than stopping.
rerun_for=""; fs_said=""; runs_failed=""
say_once(){ case " $fs_said " in *" $1 "*) return 0 ;; esac; fs_said="$fs_said $1"; say "$2"; }
rerun_failed_start(){
  local id attempt name out rc jobs
  [ -n "$runs_failed" ] || return 1
  while IFS=$'\t' read -r id attempt name; do
    [ -n "$id" ] || continue
    # Re-run by this helper and not yet shown by GitHub: not a second failure, so left alone.
    [ "$attempt" = 1 ] && [ "$rerun_for" = "$head" ] && continue
    out="$(gh_as api "repos/$slug/actions/runs/$id/jobs?per_page=1" 2>&1 </dev/null)"; rc=$?
    jobs="$(printf '%s' "$out" | jq -r '.total_count // ""' 2>/dev/null)"
    case "$jobs" in
      ''|*[!0-9]*)
        say_once "jobs:$head:$id" "Could not read the jobs of workflow run $id ($name), which finished as a failure on head ${head:0:7} (${out:0:200}, exit $rc), so whether it ever started is unknown and it is not re-run."
        continue ;;
    esac
    [ "$jobs" -eq 0 ] || continue
    if [ "$attempt" != 1 ]; then
      say_once "again:$head:$id" "Head ${head:0:7}: workflow run $id ($name) failed to start again on attempt $attempt, with no jobs, so it is not re-run a second time."
      continue
    fi
    if ! out="$(gh_as run rerun "$id" --repo "$slug" 2>&1 </dev/null)"; then
      say_once "refused:$head:$id" "Head ${head:0:7}: workflow run $id ($name) failed with no jobs, and GitHub refused to re-run it: ${out:0:300}. It is not re-run."
      continue
    fi
    rerun_for="$head"; head_since="$(now)"; rerun_said="workflow run $id ($name) re-run after it failed to start"
    say "Head ${head:0:7}: workflow run $id ($name) failed with no jobs, which is GitHub failing to start it (\"This run likely failed because of a workflow file issue\"), not a check failing, so this re-ran workflow run $id ($name) once. A second start failing the same way stops."
    return 0
  done <<< "$runs_failed"
  return 1
}
# WHAT THE CHECKS DID NOT TEST (claude-config#3312). claude-config's tests workflow puts a notice on
# its fan in naming every part a suite could not run on the runner, which a green check does not
# cover (tools/ci-unmeasured-summary.sh writes them; tools/test-ci-unmeasured-summary.sh holds this
# title equal to the one it writes). Just before the merge, each Actions check on the head is asked
# for its annotations, the job id read from its details link in the rollup, and those carrying this
# title are printed, so the log of a merge says what its green did not cover. The same reading
# decides what untested_step runs before the merge, which refuses on a read that fails where the
# head's tree holds that tool; in a tree without it, or when MWR_UNTESTED_SKIP skips that step, a
# failed read is just said here and the merge goes on. A head whose checks reused an earlier green
# run of the same tree carries no notice; untested_step follows it to that run's, which is printed
# too, naming the run. When MWR_UNTESTED_SKIP skips that step, the reused run is not followed and
# its notice is neither read nor printed. A head whose checks carry no such notice and reused none
# (another repository's, or a check that is not an Actions job) prints nothing. Once per head; each
# read is asked again as every other read here is (with_retries).
UNTESTED_TITLE_PREFIX="Not tested by the checks"
# Read once per head, for this report and for untested_step below, which acts on it: ut_found holds
# each notice as {name, run, t, m} (the check's name, its workflow run, the title and the message),
# one per line, and ut_failed each check whose annotations could not be read, as <name><TAB><why>.
# ut_paused is set when GitHub paused this session's reads for its rate limit, so nothing was
# decided and the head is read again on the next look.
ut_read_for=""; ut_found=""; ut_failed=""; ut_paused=""
# The head's Actions jobs that have already failed, as "<name> (<link>)" joined with ", ", empty when
# none has (claude-config#4604). Each check is judged by its newest run, as block-red-merge.sh judges
# it (mt_check_verdicts): a failure a later run passed, or one a rerun still running supersedes,
# does not count. An Actions job is a check whose details link names a run and a job, as in ut_rows.
# CANCELLED is not counted, since an update's own cancel reads the same. Returns 1 when GitHub's
# answer holds no list of checks, which is not knowing.
failed_jobs_now(){
  local failed
  failed="$(failed_verdicts)" || return 1
  printf '%s' "$failed" | jq -rs '[.[] | "\(.name) (\(.url))"] | unique | join(", ")' 2>/dev/null
}
# The same failed jobs, one {name, result, url} a line, for failed_jobs_now and untouched_red.
failed_verdicts(){
  local verdicts
  [ "$(printf '%s' "$view" | jq -r '.statusCheckRollup | type' 2>/dev/null)" = array ] || return 1
  verdicts="$(printf '%s' "$view" | mt_check_verdicts 2>/dev/null)" || return 1
  printf '%s' "$verdicts" | jq -c '.[] | select((.url | test("/actions/runs/[0-9]+/job/[0-9]+"))
      and (.result | IN("FAILURE", "TIMED_OUT", "STARTUP_FAILURE")))' 2>/dev/null
}
# A RED THE PULL REQUEST DID NOT CAUSE (claude-config#4777). The stop on a behind head with a failed
# job also catches reds no commit on the branch can fix: a flaky suite, or a base broken since fixed.
# So a red is read as not this pull request's, and the head updated past it (or, up to date, its
# failed jobs rerun once, see untouched_rerun), only when every one of these holds, and stops as
# before otherwise:
#   - every failed job FAILED (never timed out or failed to start), its run's latest attempt has no
#     job timed out, and the job has exactly one failed step;
#   - every canceled job of that attempt carries GitHub's note that a newer run of its concurrency
#     group superseded it, and no note that it reached its time limit (GitHub may report a job that
#     reached its time limit as canceled, so a cancel with any other note is read as not knowing);
#   - every failed job carries the runner's note naming its failed suites, or the fan in's note that
#     it is red only because a part of the same run was, beside a job of that run carrying the first
#     (lib/suites-failed-note.sh); a note naming anything but a suite is not knowing;
#   - main's latest finished run of each workflow concerned passed (a canceled or skipped run is
#     passed over), so main is green for every suite, the named ones included;
#   - none of the suites is one the pull request touches, read by the one rule the untested step
#     uses (lib/touched-suites.sh) against the head's tree, fetched into a clone of its own, and
#     every file it changes or deletes is one a suite could name (a file the rule cannot key leaves
#     what it touches unread);
#   - the pull request has not had that kind of pass already (see uc_spent).
# Nothing here ever merges: block-red-merge.sh judges the newest run of every check, as always.
# Judged once per head. Returns 0 (sets uc_said, uc_runs, uc_suites), 1 (sets uc_why), or 5 when
# GitHub paused this session's reads, which decides nothing.
uc_for=""; uc_rc=1; uc_why=""; uc_said=""; uc_runs=""; uc_suites=""; uc_pass_for=""
uc_no(){ uc_why="$1"; uc_rc=1; uc_for="$head"; uc_cleanup; return 1; }
uc_get(){   # uc_get <what is read> <API path>: 0 with the answer in ut_ans, 5 to look again, or uc_no
  local rrc
  ut_q="$2"
  with_retries "$1" ut_api_read; rrc=$?
  [ "$rrc" -eq 5 ] && return 5
  [ "$rrc" -eq 0 ] && return 0
  uc_no "$(signin_or_unread "$1" "$rrc")"
}
uc_join(){ awk 'NF { a[++n] = $0 } END { for (i = 1; i <= n; i++) printf "%s%s", a[i], (i == n ? "" : (i == n - 1 ? " and " : ", ")) }'; }
untouched_red(){
  local rows id run name result runs="" jobs n_jobs listed bad steps notes msg entries rc wid attempt wf
  local b mains="" main_id main_c elsewhere="" named="" tip paths missing s cid cname superseded=""
  [ "$uc_for" = "$head" ] && return "$uc_rc"
  uc_why=""; uc_said=""; uc_runs=""; uc_suites=""
  rows="$(failed_verdicts | jq -r '"\(.url | capture("/job/(?<i>[0-9]+)").i)\t\(.url | capture("/runs/(?<r>[0-9]+)/").r)\t\(.result)\t\(.name)"' 2>/dev/null)"
  [ -n "$rows" ] || { uc_no "its failed jobs could not be read from GitHub's answer"; return 1; }
  # The notes first: a job with none, as in every repository whose runner writes none, is decided by
  # one read.
  while IFS=$'\t' read -r id run result name; do
    [ -n "$id" ] || continue
    case "$result" in
      TIMED_OUT) uc_no "job $name of run $run timed out"; return 1 ;;
      FAILURE) ;;
      *) uc_no "job $name of run $run failed to start"; return 1 ;;
    esac
    uc_get "what job $name of run $run said failed" "repos/$slug/check-runs/$id/annotations?per_page=100"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    notes="$(printf '%s' "$ut_ans" | jq -c --arg a "$SUITES_FAILED_TITLE" --arg b "$SUITES_FAILED_ELSEWHERE_TITLE" \
      '[.[]? | select(.title == $a or .title == $b) | {t: .title, m: (.message // "")}]' 2>/dev/null)" \
      || { uc_no "what job $name of run $run said could not be read (GitHub's answer would not parse: ${ut_ans:0:200})"; return 1; }
    case "$(printf '%s' "$notes" | jq -r 'length')" in
      1) ;;
      0) uc_no "job $name of run $run carries no note naming which suites failed"; return 1 ;;
      *) uc_no "job $name of run $run carries more than one note naming why it is red"; return 1 ;;
    esac
    if [ "$(printf '%s' "$notes" | jq -r '.[0].t')" = "$SUITES_FAILED_ELSEWHERE_TITLE" ]; then
      elsewhere="$elsewhere $run"
    else
      msg="$(printf '%s' "$notes" | jq -r '.[0].m')"
      entries="$(suites_failed_entries "$msg")"; rc=$?
      case "$rc" in
        0) uc_suites="$uc_suites$entries"$'\n'; named="$named $run" ;;
        2) uc_no "job $name of run $run carries a note naming no suite"; return 1 ;;
        *) uc_no "job $name of run $run is red for $entries, which is not a suite"; return 1 ;;
      esac
    fi
    case " $runs " in *" $run "*) ;; *) runs="$runs $run" ;; esac
  done <<< "$rows"
  for run in $elsewhere; do
    case " $named " in *" $run "*) ;; *) uc_no "a job of run $run says it is red only because another job was, and no job of that run names a suite"; return 1 ;; esac
  done
  b="$(jq -rn --arg b "$base" '$b | @uri')"
  for run in $runs; do
    uc_get "workflow run $run" "repos/$slug/actions/runs/$run"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    read -r wid attempt wf <<< "$(printf '%s' "$ut_ans" | jq -r '"\(.workflow_id // "")\t\(.run_attempt // "")\t\(.name // "its workflow")"' 2>/dev/null | tr '\t' ' ')"
    case "$wid$attempt" in ''|*[!0-9]*) uc_no "GitHub's answer for workflow run $run named no workflow or attempt (${ut_ans:0:200})"; return 1 ;; esac
    uc_get "the jobs of workflow run $run" "repos/$slug/actions/runs/$run/jobs?filter=latest&per_page=100"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    jobs="$ut_ans"
    read -r n_jobs listed <<< "$(printf '%s' "$jobs" | jq -r '"\(.total_count // -1) \(.jobs | length)"' 2>/dev/null)"
    [ -n "$listed" ] && [ "$n_jobs" = "$listed" ] || { uc_no "the jobs of workflow run $run could not all be read (GitHub listed ${listed:-none} of ${n_jobs:-an unknown number})"; return 1; }
    bad="$(printf '%s' "$jobs" | jq -r '[.jobs[] | select(.conclusion == "timed_out") | .name] | first // empty')"
    [ -z "$bad" ] || { uc_no "$bad of run $run timed out"; return 1; }
    # A canceled job is told apart by GitHub's own note on it, never by how long it ran.
    while IFS=$'\t' read -r cid cname; do
      [ -n "$cid" ] || continue
      uc_get "what GitHub said on canceling $cname of run $run" "repos/$slug/check-runs/$cid/annotations?per_page=100"; rc=$?
      [ "$rc" -eq 0 ] || return "$rc"
      case "$(printf '%s' "$ut_ans" | jq -r '[.[]? | .message // ""] as $m
          | if any($m[]; test("exceeded the maximum execution time"; "i")) then "limit"
            elif any($m[]; test("^Canceling since a higher priority waiting request for .+ exists$")) then "superseded"
            else "other" end' 2>/dev/null)" in
        superseded) superseded="$superseded$cname of run $run"$'\n' ;;
        limit) uc_no "$cname of run $run was canceled, and GitHub's notes on it say it reached its time limit"; return 1 ;;
        *) uc_no "$cname of run $run was canceled, and GitHub's notes on it do not say a newer run superseded it"; return 1 ;;
      esac
    done <<< "$(printf '%s' "$jobs" | jq -r '.jobs[] | select(.conclusion == "cancelled") | "\(.id)\t\(.name)"' 2>/dev/null)"
    while IFS=$'\t' read -r id s result name; do
      [ -n "$id" ] && [ "$s" = "$run" ] || continue
      steps="$(printf '%s' "$jobs" | jq -r --argjson i "$id" '[.jobs[] | select(.id == $i)] | if length == 0 then "none" else ([.[0].steps[]? | select(.conclusion == "failure")] | length) end' 2>/dev/null)"
      [ "$steps" = 1 ] && continue
      if [ "$steps" = none ]; then uc_no "job $name is not in the latest attempt of run $run"
      else uc_no "job $name of run $run has ${steps:-an unknown number of} failed steps, so its note does not say why all of it is red"; fi
      return 1
    done <<< "$rows"
    uc_get "$base's runs of workflow $wf" "repos/$slug/actions/workflows/$wid/runs?branch=$b&status=completed&per_page=20"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    read -r main_id main_c <<< "$(printf '%s' "$ut_ans" | jq -r '[.workflow_runs[]? | select(.conclusion | IN("cancelled", "skipped", "neutral", "stale") | not)] | first // {} | "\(.id // "") \(.conclusion // "")"' 2>/dev/null)"
    [ -n "$main_id" ] || { uc_no "$base has no finished run of $wf among its latest 20 to say it is green"; return 1; }
    [ "$main_c" = success ] || { uc_no "$base's latest finished run of $wf (run $main_id) ended $main_c"; return 1; }
    mains="$mains$wf (run $main_id)"$'\n'
    uc_runs="${uc_runs:+$uc_runs }$run"
  done
  uc_suites="$(printf '%s' "$uc_suites" | awk 'NF && !seen[$0]++')"
  # Which of them the pull request touches, read against the head's own tree.
  origin_is_slug || { uc_no "this checkout's origin is not $slug, so which suites #$pr touches cannot be read here"; return 1; }
  uc_cleanup
  uc_dir="$(mktemp -d "${TMPDIR:-/tmp}/mwr-untouched.XXXXXX" 2>/dev/null)" || { uc_dir=""; uc_no "no folder could be made to read which suites #$pr touches"; return 1; }
  borrow_clone "$uc_dir/wt" || { uc_no "no clone could be made to read which suites #$pr touches"; return 1; }
  if ! s="$(git_as "$uc_dir/wt" fetch -q --no-tags "$origin_url" "+refs/pull/$pr/head:refs/mwr/head" "+refs/heads/$base:refs/mwr/base" 2>&1)"; then
    uc_no "fetching #$pr's head and $base to read which suites it touches failed (${s:0:300})"; return 1
  fi
  tip="$(git -C "$uc_dir/wt" rev-parse refs/mwr/head 2>/dev/null)"
  [ "$tip" = "$head" ] || { uc_no "GitHub's head of #$pr is at ${tip:0:7}, not ${head:0:7}, which this run judged"; return 1; }
  pr_change_lists "$uc_dir/wt" "$uc_dir" || { uc_no "$pcl_why"; return 1; }
  printf '%s\n' "$uc_suites" | awk '{ print $1 }' | LC_ALL=C sort -u > "$uc_dir/names"
  paths="$(suite_paths "$uc_dir/names" "$uc_dir/tree")"
  missing="$(printf '%s\n' "$paths" | awk -F'\t' '$2 == "" { print $1 }' | sed -n 1p)"
  [ -z "$missing" ] || { uc_no "the tree at ${head:0:7} does not hold $missing exactly once, so whether #$pr touches it cannot be read"; return 1; }
  printf '%s\n' "$paths" | cut -f2 > "$uc_dir/paths"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    mkdir -p "$uc_dir/s/$(dirname "$s")" && git -C "$uc_dir/wt" show "refs/mwr/head:$s" > "$uc_dir/s/$s" 2>/dev/null \
      || { uc_no "suite $s could not be read at ${head:0:7}"; return 1; }
  done < "$uc_dir/paths"
  touched_suites_pick "$uc_dir" "$uc_dir/s" "this pull request" || { uc_no "the suites at ${head:0:7} could not be read to tell which of them #$pr touches"; return 1; }
  if [ -s "$uc_dir/chosen" ]; then
    uc_no "this pull request touches $(awk -F'\t' '{ n = split($1, p, "/"); print p[n] " (" $2 ")" }' "$uc_dir/chosen" | uc_join)"
    return 1
  fi
  if [ -s "$uc_dir/cannot" ]; then
    uc_no "this pull request changes $(cut -f1 "$uc_dir/cannot" | uc_join), which no suite can name alone (another file in the tree has a path ending the same way), so whether it touches the failed suites cannot be read"
    return 1
  fi
  uc_cleanup
  case "$(printf '%s\n' "$mains" | grep -c .)" in
    1) mains="$base's latest run of $(printf '%s' "$mains" | uc_join) passed" ;;
    *) mains="$base's latest runs of $(printf '%s' "$mains" | uc_join) passed" ;;
  esac
  uc_said="failed only in $(printf '%s\n' "$uc_suites" | sed 's/ FLAKY$/ (FLAKY)/' | uc_join), which this pull request does not touch, and $mains"
  [ -z "$superseded" ] || uc_said="$uc_said ($(printf '%s' "$superseded" | uc_join) was canceled because a newer run superseded it)"
  uc_rc=0; uc_for="$head"
  return 0
}
# One pass through past a red the pull request did not cause, written to the timing record, so a
# flake that cost a run or an update stays counted.
uc_count(){   # uc_count <update|rerun>
  tm_add tm_untouched "$(jq -nc --arg k "$1" --argjson at "$(now)" --arg h "$head" --arg r "$uc_runs" --arg s "$uc_suites" \
    '{kind: $k, at: $at, head: $h, runs: ($r | split(" ") | map(select(length > 0))), suites: ($s | split("\n") | map(select(length > 0)))}')"
}
# PASSES ARE COUNTED PER PULL REQUEST, ACROSS RUNS. A red misread as not this pull request's (a suite
# reaching changed code without naming it) costs a run for each pass, so one update and one rerun
# past such a red are the most a pull request gets, and then it stops as before. Each is recorded
# before it is sent, as <kind> <head> <time> under MWR_UNTOUCHED_DIR/<owner>/<repo>/<pr>, where a
# restart or a later run of this helper reads it. A record that cannot be read or written is no pass.
UC_RECORDS="${MWR_UNTOUCHED_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/merge-untouched}"
uc_own=" "
# uc_spent <update|rerun>: 0, with uc_why set, when the pull request has had that pass or the record
# cannot be read; 1 when it may have it. The one this run recorded for this head is its own.
uc_spent(){
  local f line kind h
  f="$UC_RECORDS/$slug/$pr"
  [ -e "$f" ] || return 1
  [ -f "$f" ] && [ -r "$f" ] || { uc_why="the record of its passes past such a red, $f, could not be read"; return 0; }
  line="$(awk -v k="$1" -v h="$head" -v own="$uc_own" '$1 == k && !($2 == h && index(own, " " $1 ":" $2 " ")) { print $1 " " $2; exit }' "$f" 2>/dev/null)" \
    || { uc_why="the record of its passes past such a red, $f, could not be read"; return 0; }
  [ -n "$line" ] || return 1
  read -r kind h <<< "$line"
  if [ "$kind" = update ]; then uc_why="it has already been updated once past a red it did not cause (from head ${h:0:7}), the most it is"
  else uc_why="its failed jobs have already been rerun once past a red it did not cause (at head ${h:0:7}), the most they are"; fi
  return 0
}
uc_claim(){   # uc_claim <update|rerun>: records the pass before it is sent; 1, with uc_why set, when it cannot
  case "$uc_own" in *" $1:$head "*) return 0 ;; esac
  mkdir -p "$UC_RECORDS/$slug" 2>/dev/null && printf '%s %s %s\n' "$1" "$head" "$(now)" 2>/dev/null >> "$UC_RECORDS/$slug/$pr" \
    || { uc_why="the pass could not be recorded in $UC_RECORDS, so a restart could not read it"; return 1; }
  uc_own="$uc_own$1:$head "
}
# AN UP TO DATE HEAD RED ONLY FROM SUITES IT DOES NOT TOUCH (claude-config#4777): its failed jobs are
# rerun once (gh run rerun --failed) rather than left to the gate's stop, and the newest run is then
# judged as every run is. A run already on a later attempt, rerun by this helper or anyone, is never
# rerun again, so a red that comes back stops at block-red-merge.sh as before. Returns 0 with
# ur_said set while that rerun is to be waited on, and 1 to let the gates decide.
ur_for=""; ur_at=""; ur_runs=""; ur_said=""
untouched_rerun(){
  local failed rc run attempt out st
  failed="$(failed_jobs_now)" || return 1
  [ -n "$failed" ] || return 1
  if [ "$ur_for" = "$head" ]; then
    # Rerun by this run: waited on until GitHub shows the new attempt, for no longer than GRACE.
    for run in $ur_runs; do
      out="$(gh_as api "repos/$slug/actions/runs/$run" 2>/dev/null </dev/null | jq -r '.run_attempt // ""' 2>/dev/null)"
      if [ "$out" = 1 ] && [ $(( $(now) - ur_at )) -lt "$GRACE" ]; then
        ur_said="the rerun of run $run has not shown on GitHub yet"; return 0
      fi
    done
    return 1
  fi
  untouched_red; rc=$?
  if [ "$rc" -eq 5 ]; then ur_said="GitHub paused this session's reads while reading why it is red"; return 0; fi
  if [ "$rc" -ne 0 ]; then
    say_once "uc:$head" "Head ${head:0:7} has a failed job ($failed), and it is not rerun as a red this pull request did not cause: $uc_why."
    return 1
  fi
  if uc_spent rerun; then
    say_once "uc-capped:$head" "Head ${head:0:7}: $uc_why, so they are not rerun again."
    return 1
  fi
  # Read again just before: a rerun another helper sent shows as the run queued or running before
  # every answer gives its new attempt.
  for run in $uc_runs; do
    read -r st attempt <<< "$(gh_as api "repos/$slug/actions/runs/$run" 2>/dev/null </dev/null | jq -r '"\(.status // "") \(.run_attempt // "")"' 2>/dev/null)"
    case "$st:$attempt" in
      completed:1) ;;
      completed:[0-9]*)
        say_once "uc-again:$head" "Head ${head:0:7}: run $run is on attempt $attempt, so it has had its rerun and is not rerun again."
        return 1 ;;
      :*|completed:*) say_once "uc-unread:$head" "Head ${head:0:7}: whether run $run is running again could not be read from GitHub, so it is not rerun."; return 1 ;;
      *) say_once "uc-running:$head" "Head ${head:0:7}: run $run is $st on GitHub, so it is not rerun."; return 1 ;;
    esac
  done
  if ! uc_claim rerun; then
    say_once "uc-unrecorded:$head" "Head ${head:0:7}: $uc_why, so its failed jobs are not rerun."
    return 1
  fi
  for run in $uc_runs; do
    if ! out="$(gh_as run rerun "$run" --failed --repo "$slug" 2>&1 </dev/null)"; then
      say_once "uc-refused:$head" "Head ${head:0:7}: GitHub refused to rerun the failed jobs of run $run (${out:0:300}), so the gates decide on it as it stands."
      return 1
    fi
  done
  ur_for="$head"; ur_at="$(now)"; ur_runs="$uc_runs"; head_since="$ur_at"
  uc_count rerun
  case "$uc_runs" in *" "*) run="runs ${uc_runs// / and }" ;; *) run="run $uc_runs" ;; esac
  say "Head ${head:0:7} is up to date with $base, and its run's failed jobs $uc_said, so the failed jobs of $run were rerun once. The newest run is judged as every run is, and red again it stops."
  ur_said="the failed jobs of $run rerun once, as a red this pull request did not cause"
  return 0
}
# The head's Actions checks, one per line as <job id><TAB><workflow run><TAB><name>.
ut_rows(){
  printf '%s' "$view" | jq -r '[.statusCheckRollup[]? | select((.detailsUrl // "") | test("/actions/runs/[0-9]+/job/[0-9]+"))
    | "\(.detailsUrl | capture("/job/(?<id>[0-9]+)").id)\t\(.detailsUrl | capture("/runs/(?<r>[0-9]+)/").r)\t\(.name // "a check")"] | unique | .[]' 2>/dev/null
}
read_untested(){
  local rows id run name out rc found jrc
  [ "$ut_read_for" = "$head" ] && return 0
  ut_read_for="$head"; ut_found=""; ut_failed=""; ut_paused=""
  rows="$(ut_rows)"
  [ -n "$rows" ] || return 0
  while IFS=$'\t' read -r id run name; do
    [ -n "$id" ] || continue
    ut_q="repos/$slug/check-runs/$id/annotations?per_page=100"
    with_retries "what check $name said it did not test" ut_api_read; rc=$?
    if [ "$rc" -eq 5 ]; then ut_paused=1; ut_read_for=""; return 0; fi
    out="$ut_ans"
    found="$(printf '%s' "$out" | jq -c --arg p "$UNTESTED_TITLE_PREFIX" --arg n "$name" --arg r "$run" '.[] | select((.title // "") | startswith($p)) | {name: $n, run: $r, t: .title, m: (.message // "")}' 2>/dev/null)"; jrc=$?
    if [ "$rc" -ne 0 ]; then
      # Said as every read here is: the network, a refused sign in, or GitHub's own error (L11).
      ut_failed="$ut_failed$name"$'\t'"$(signin_or_unread "what check $name said it did not test" "$rc")"$'\n'
      continue
    fi
    if [ "$jrc" -ne 0 ]; then
      ut_failed="$ut_failed$name"$'\t'"could not read what check $name said it did not test (GitHub's answer would not parse: ${out:0:200})"$'\n'
      continue
    fi
    [ -z "$found" ] || ut_found="$ut_found$found"$'\n'
  done <<< "$rows"
}
untested_said_for=""
say_untested(){
  local name why
  [ "$untested_said_for" = "$head" ] && return 0
  untested_said_for="$head"
  read_untested
  if [ -n "$ut_paused" ]; then
    say "GitHub paused this session's reads for its rate limit while reading what the checks did not test, so any part they left untested is not named here."
    return 0
  fi
  while IFS=$'\t' read -r name why; do
    [ -n "$name" ] || continue
    say "$(printf '%s' "${why:0:1}" | tr '[:lower:]' '[:upper:]')${why:1}, so any part check $name left untested is not named here. Merging all the same: this is a report, not a gate."
  done <<< "$ut_failed"
  ut_say_notices "$ut_found" ""
  # Checks that reused an earlier green run of the same tree carry no notice of their own, and
  # untested_step followed them to that run's (ut_follow_reuse). Named here as well, so the log of a
  # merge standing on a reused run says what its green did not cover, as any other does.
  [ "$ut_reused_for" != "$head" ] || ut_say_notices "$ut_reused_mains" "reused"
}
# ut_say_notices <notices, one per line as read_untested holds them> <"reused" or "">: each notice's
# first line said, under the check it is on, and the rest of it beneath.
ut_say_notices(){
  local n name run t m first rest l
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    name="$(printf '%s' "$n" | jq -r '.name')"; run="$(printf '%s' "$n" | jq -r '.run')"
    t="$(printf '%s' "$n" | jq -r '.t')"; m="$(printf '%s' "$n" | jq -r '.m')"
    first="$(printf '%s\n' "$m" | sed -n 1p)"; rest="$(printf '%s\n' "$m" | sed -n '2,61p')"
    if [ "$2" = reused ]; then say "Check $name of workflow run $run, which the checks at ${head:0:7} reused, $t: $first"
    else say "Check $name, $t: $first"; fi
    [ -z "$rest" ] || while IFS= read -r l; do emit "    $l"; done <<< "$rest"
  done <<< "$1"
}
# WHAT THE CHECKS DID NOT TEST, RUN HERE WHERE THE CHANGE TOUCHES IT (claude-config#3312). Dan, on
# 2026-11-20 at 6:45 PM ET, asked whether a part the runner did not test must pass on the merging Mac,
# picked "Only suites the change touches". So once every gate allows the merge, the suites the checks
# left a part of untested that this pull request changed, or whose code it changed, are run on this
# Mac in the head's own tree, by the head's own run-all-tests.sh, and one that does not pass refuses
# the merge.
#
# THE LIST is each part's own record, never the notice say_untested prints: GitHub cuts an
# annotation at 4096 characters, and on run 44826519963 (#3336) the notice held 25 of its 50 parts.
# Its first line still counts them ("50 parts in 44 suites were not tested"), so the records (the
# artifacts part-unmeasured-<n> the tests workflow keeps for a day) are fetched from the run the
# notice is on and believed only when their lines number what it counts.
#
# WHICH SUITES THE CHANGE TOUCHES: one whose own file the pull request changed, and one that names a
# changed file as a path, a slash and then the shortest end of the file's path no other file in the
# head's tree has (b-code.sh for hooks/lib/b-code.sh, one/register.ts for mods/one/register.ts),
# followed by no further name character. Measured over the 80 pull requests merged 2026-11-17 to
# 11-20 against the 44 suites run 44826519963 left a part of untested: a median of 3 suites a pull
# request, 10 at the 90th percentile, 44 for the one that changed lib/suite-deadline.sh, which every
# suite sources, and none for 20 of the 80. A mention in a fixture counts as well (README.md is named
# by two of the 44 that way), which runs more, never less. What it cannot see is a suite that reaches
# code without naming it (a glob, a scan of every file), and a file whose path ends the same way as
# another's all the way up (DESIGN.md beside payload/DESIGN.md), which no suite can name alone: each
# such file is said, never passed over.
#
# A FILE THE PULL REQUEST DELETES is a changed file too (claude-config#3403): deleting a file a
# suite names changes what that suite tests. It is not in the head's tree, so named against that
# tree it is either said to have no name, or takes the name of another file that ends the same way
# (with mods/two/register.ts deleted, register.ts is held once, by mods/one/register.ts, and the
# suites naming that file would be run for the deleted one). #3312 left deleted files out of what
# changed, and so never chose a suite for one. It is named against the tree the head left the
# base at, where it still is, and a suite naming it is chosen and run, saying the file is deleted.
# Such a suite will often fail until it is brought up to date, and that failure refuses the merge
# as any other does: the red is true, and the suite is mended in the same pull request. A renamed
# file is what git lists with no rename detection, which is a guess at likeness: the old path
# deleted and the new path added. So a suite still naming the old path is chosen, and so is one
# that names the new. The figures above were measured before deleted files counted, so they are a
# floor: of the 106 commits on main from 2026-11-17 to 11-20, 2 deleted any file (2 files in #3193,
# 34 in #3169).
#
# NEVER A PASS BY DEFAULT (L98): a notice that cannot be read, a record that cannot be fetched or does
# not add up to it, a tree that holds the summary tool while no check carries its notice and none
# names an earlier green run of the same tree it reused (ut_follow_reuse follows one that does), a
# runner that cannot start, a suite that fails, cannot
# run or is stopped, and the suites outlasting MWR_UNTESTED_MAX_SECONDS each refuse the merge, saying
# which and why. MWR_UNTESTED_SKIP=<why> skips the step for one run, and the run says so and why.
# A part the suite still could not test on this Mac is said, and is not a failure.
#
# RUN TWICE SAFELY: once per head in a run, and after suites have run the loop goes round, so every
# gate is asked again after what can be a long wait. A pass is recorded under MWR_UNTESTED_DIR by the
# repository, the head and the exact suites, so a restart at the same head does not run them again;
# any other head runs its own.
UT_TOOL="tools/ci-unmeasured-summary.sh"
UT_MAX="$(num_or "${MWR_UNTESTED_MAX_SECONDS:-}" 2700)"; [ "$UT_MAX" -ge 1 ] || UT_MAX=1
UT_RUNNER_SET="$(mwr_script "${MWR_UNTESTED_RUNNER:-}" "")"
UT_RECORDS="${MWR_UNTESTED_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/merge-untested}"
ut_done_for=""; ut_ran=""; ut_tool_there=""; ut_tool_for=""
ut_hint(){ printf " To merge without running them, for this run only, say why: MWR_UNTESTED_SKIP='<why>' %s %s --repo %s%s" "$SELF" "$pr" "$slug" "${flags[*]:+ ${flags[*]}}"; }
ut_refuse(){ stop 1 "Stopped: $1 Nothing was merged.$(ut_hint)"; }
ut_plural(){ if [ "$1" -eq 1 ]; then printf '%s %s' "$1" "$2"; else printf '%s %ss' "$1" "$2"; fi; }
# ut_published <clone>: tells the clone what is published, once its base is fetched (see THE CLONE
# KNOWS WHAT IS PUBLISHED in untested_step). Fails, in git's words, on the first thing it cannot record.
ut_published(){
  git -C "$1" remote add origin "$origin_url" \
    && git -C "$1" update-ref "refs/remotes/origin/$base" refs/mwr/base \
    && git -C "$1" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$base"
}
ut_tool_read(){
  local out rc
  ut_tool_there=""
  out="$(gh_as api "repos/$slug/contents/$UT_TOOL?ref=$head" --jq .path 2>&1 </dev/null)"; rc=$?
  [ "$rc" -eq 0 ] && { ut_tool_there=1; return 0; }
  case "$out" in *"(HTTP 404)"*) return 0 ;; esac
  read_err="${out:0:300}"
  ghp_rate_limited "$read_err" && return 5
  mt_gh_read_class "$out" "$account"
}
# A RUN THAT REUSED AN EARLIER GREEN RUN of exactly the same tree (claude-config#2690) skips the steps
# that write the notice, so its checks carry none. Each of its jobs says in its log, as tests.yml
# writes it, "NOT RUN AGAIN. Tree <tree> already passed in run <url> on commit <sha>". That earlier
# run is followed, and its notice and records are used only when its own artifacts hold
# green-tree-<tree>, which tests.yml uploads only at the end of a full green run of exactly that tree
# (tools/ci-reuse-green-tree.sh), so what it left untested is what these checks left untested. A log,
# a run or a notice that cannot be found or read refuses the merge, saying which run was looked for.
ut_q=""; ut_ans=""; ut_via=""; ut_reused_mains=""; ut_reused_for=""
UT_REUSED_RE='NOT RUN AGAIN\. Tree ([0-9a-f]{40}) already passed in run https://github\.com/([^[:space:]/]+/[^[:space:]/]+)/actions/runs/([0-9]+) on commit ([0-9a-f]{40})'
# Reads GitHub's answer to ut_q into ut_ans; 0 answered, 5 rate limited, and any other failure classed
# by mt_gh_read_class, as ut_tool_read and ut_dl_read are.
ut_api_read(){
  local rc
  ut_ans="$(gh_as api "$ut_q" 2>&1 </dev/null)"; rc=$?
  [ "$rc" -eq 0 ] && return 0
  read_err="${ut_ans:0:300}"
  ghp_rate_limited "$read_err" && return 5
  mt_gh_read_class "$ut_ans" "$account"
}
# ut_read <what is read, for the stop> <API path>: 0 with GitHub's answer in ut_ans, 1 to look again
# (GitHub paused this session's reads); a read that fails refuses the merge.
ut_read(){
  local rrc
  ut_q="$2"
  with_retries "$1" ut_api_read; rrc=$?
  [ "$rrc" -eq 5 ] && return 1
  [ "$rrc" -eq 0 ] || ut_refuse "$(signin_or_unread "$1" "$rrc"), so which suites to run here before merging #$pr at ${head:0:7} is not known."
  return 0
}
# The records, fetched from workflow run ut_q into ut_dir/parts: 0 fetched, 3 GitHub has none to
# give (expired, or never uploaded), 5 rate limited, and any other failure classed as every read here
# is (mt_gh_read_class: the network, which is waited through, a refused sign in, 2 to ask again, or 1
# believed).
ut_dl_read(){
  local rc
  rm -rf "$ut_dir/parts"
  ut_ans="$(gh_as run download "$ut_q" --repo "$slug" --pattern 'part-unmeasured-*' --dir "$ut_dir/parts" 2>&1 </dev/null)"; rc=$?
  [ "$rc" -eq 0 ] && return 0
  read_err="${ut_ans:0:300}"
  case "$read_err" in *"no valid artifacts found"*|*"no artifact matches"*) return 3 ;; esac
  ghp_rate_limited "$read_err" && return 5
  mt_gh_read_class "$ut_ans" "$account"
}
# Sets ut_reused_mains to the notice of the run the checks at the head reused, as read_untested sets
# ut_found, and ut_via to say which run it came from. 0 when found, 1 to look again; any other
# outcome refuses the merge.
ut_follow_reuse(){
  local h7="${head:0:7}" rows id jrun jname tree from_repo from="" sha names jobs out found=""
  ut_via=""; ut_reused_mains=""; ut_reused_for=""
  rows="$(ut_rows)"
  while IFS=$'\t' read -r id jrun jname; do
    [ -n "$id" ] || continue
    ut_read "the log of check $jname at $h7" "repos/$slug/actions/jobs/$id/logs" || return 1
    if [[ "$ut_ans" =~ $UT_REUSED_RE ]]; then
      tree="${BASH_REMATCH[1]}"; from_repo="${BASH_REMATCH[2]}"; from="${BASH_REMATCH[3]}"; sha="${BASH_REMATCH[4]}"
      break
    fi
  done <<< "$rows"
  [ -n "$from" ] || ut_refuse "No check at $h7 says what it did not test, though its tree holds $UT_TOOL, which makes the checks say it, and none says in its log that it reused an earlier green run of the same tree. A check whose step that says it failed says nothing either, so which suites to run here is not known."
  [ "$from_repo" = "$slug" ] || ut_refuse "check $jname at $h7 says it reused workflow run $from of $from_repo, not of $slug, so what it did not test cannot be read here."
  ut_read "the artifacts of workflow run $from, which the checks at $h7 reused" "repos/$slug/actions/runs/$from/artifacts?per_page=100" || return 1
  names="$(printf '%s' "$ut_ans" | jq -r '.artifacts[]?.name' 2>/dev/null)" \
    || ut_refuse "could not read GitHub's list of the artifacts of workflow run $from, which the checks at $h7 reused (${ut_ans:0:200})."
  case $'\n'"$names"$'\n' in
    *$'\n'"green-tree-$tree"$'\n'*) ;;
    *) ut_refuse "workflow run $from, which check $jname at $h7 says it reused for tree ${tree:0:12}, records no green run of that tree (it records: $(printf '%s\n' "$names" | awk '/^green-tree-/ { printf "%s%s", s, $0; s = ", " } END { if (!s) printf "none" }')), so what it left untested is not known to be what these checks left untested." ;;
  esac
  ut_read "the jobs of workflow run $from, which the checks at $h7 reused" "repos/$slug/actions/runs/$from/jobs?per_page=100" || return 1
  jobs="$(printf '%s' "$ut_ans" | jq -r '.jobs[]? | "\(.id)\t\(.name // "a check")"' 2>/dev/null)" \
    || ut_refuse "could not read GitHub's list of the jobs of workflow run $from, which the checks at $h7 reused (${ut_ans:0:200})."
  while IFS=$'\t' read -r id jname; do
    [ -n "$id" ] || continue
    ut_read "what check $jname of workflow run $from said it did not test" "repos/$slug/check-runs/$id/annotations?per_page=100" || return 1
    out="$(printf '%s' "$ut_ans" | jq -c --arg p "$UNTESTED_TITLE_PREFIX" --arg n "$jname" --arg r "$from" '.[] | select((.title // "") == $p) | {name: $n, run: $r, t: .title, m: (.message // "")}' 2>/dev/null)" \
      || ut_refuse "could not read what check $jname of workflow run $from, which the checks at $h7 reused, said it did not test (${ut_ans:0:200})."
    [ -z "$out" ] || found="$found$out"$'\n'
  done <<< "$jobs"
  [ -n "$found" ] || ut_refuse "No check of workflow run $from, which the checks at $h7 reused, says what it did not test, so which suites to run here is not known."
  say "The checks at $h7 reused workflow run $from, which tested the same tree (${tree:0:12}, on commit ${sha:0:7}), so its list of what it did not test is used."
  ut_reused_mains="$found"; ut_reused_for="$head"; ut_via=", the run the checks at $h7 reused"
  return 0
}
# Returns 0 when the merge may go on, 1 to look again (the head moved, or GitHub paused this session's
# reads); every refusal stops here. Sets ut_ran when suites ran, so the caller asks every gate again.
untested_step(){
  local h7="${head:0:7}" mains n_mains name run msg first count rrc out tip mb runner k rc s n_fail
  local paths missing chosen_list said_list cannot gone started said t finished still rec slugdir lines ut_rc
  ut_ran=""
  [ "$ut_done_for" = "$head" ] && return 0
  if [ -n "${MWR_UNTESTED_SKIP:-}" ]; then
    say "Did not run the suites the checks left untested, because MWR_UNTESTED_SKIP is set: $MWR_UNTESTED_SKIP."
    ut_done_for="$head"; return 0
  fi
  # THE TOOL FIRST. A repository whose tree does not hold the tool is none of this step's business,
  # and this helper merges in every project, most of which hold none. So whether the head's tree
  # holds it is asked before anything below can refuse or print: there, a notice read that fails is
  # said by say_untested and stops nothing, as before this step existed. Only this one read can
  # refuse in such a repository, since until it answers nothing says which kind this is. Asked once
  # per head, however many looks the step takes.
  if [ "$ut_tool_for" != "$head" ]; then
    with_retries "whether the tree at $h7 holds $UT_TOOL" ut_tool_read; rrc=$?
    [ "$rrc" -eq 5 ] && return 1
    [ "$rrc" -eq 0 ] || ut_refuse "$(signin_or_unread "whether the tree at $h7 holds $UT_TOOL" "$rrc"), so whether its checks should have said what they did not test is not known."
    ut_tool_for="$head"
  fi
  [ -n "$ut_tool_there" ] || { ut_done_for="$head"; return 0; }
  read_untested
  [ -z "$ut_paused" ] || return 1
  if [ -n "$ut_failed" ]; then
    IFS=$'\t' read -r name first <<< "$(printf '%s' "$ut_failed" | sed -n 1p)"
    ut_refuse "$first, so which suites to run here before merging #$pr at $h7 is not known."
  fi
  mains="$(printf '%s' "$ut_found" | jq -c --arg p "$UNTESTED_TITLE_PREFIX" 'select(.t == $p)' 2>/dev/null)"
  n_mains="$(printf '%s' "$mains" | grep -c . || true)"
  ut_via=""
  if [ "${n_mains:-0}" -eq 0 ]; then
    # No notice in a tree that holds the tool: its checks reused an earlier green run, which is
    # followed, or did not say what they left untested, which refuses.
    ut_follow_reuse || return 1
    mains="$ut_reused_mains"
    n_mains="$(printf '%s' "$mains" | grep -c . || true)"
  fi
  [ "$n_mains" -eq 1 ] || ut_refuse "$n_mains checks at $h7 carry the notice titled $UNTESTED_TITLE_PREFIX, so which one's list to run here is not known."
  name="$(printf '%s' "$mains" | jq -r '.name')"; run="$(printf '%s' "$mains" | jq -r '.run')"
  msg="$(printf '%s' "$mains" | jq -r '.m')"; first="${msg%%$'\n'*}"
  if [ "$first" = "Every suite measured every part on the runner." ]; then
    say "The checks at $h7 left no part of any suite untested, so no suite was run here."
    ut_done_for="$head"; return 0
  fi
  case "$msg" in
    *'handed back no record'*)
      ut_refuse "not every part of the checks handed back its record of what it did not test (check $name says: $(awk '/handed back no record/ { print; exit }' <<< "$msg")), so the list of suites to run here is not whole." ;;
  esac
  if [[ "$first" =~ ^([0-9]+)\ parts?\ in\ [0-9]+\ suites?\ (was|were)\ not\ tested ]]; then count="${BASH_REMATCH[1]}"
  else ut_refuse "could not read how many parts the notice on check $name counts ($first), so the list of suites to run here cannot be checked."
  fi

  # The records, from the run the notice is on.
  ut_cleanup
  ut_dir="$(mktemp -d "${TMPDIR:-/tmp}/mwr-untested.XXXXXX" 2>/dev/null)" || { ut_dir=""; ut_refuse "no folder could be made to run the suites the checks left untested."; }
  ut_q="$run"
  with_retries "the record of what each part did not test from workflow run $run$ut_via" ut_dl_read; rrc=$?
  [ "$rrc" -eq 5 ] && { ut_cleanup; return 1; }
  if [ "$rrc" -eq 3 ]; then
    ut_refuse "could not fetch the record of what each part did not test from workflow run $run$ut_via: GitHub has none to give (${read_err:0:300}). The tests workflow keeps them for a day; to make them again, run the checks again (gh run rerun $run --repo $slug), then this."
  fi
  [ "$rrc" -eq 0 ] || ut_refuse "$(signin_or_unread "the record of what each part did not test from workflow run $run$ut_via" "$rrc"), so the list of suites to run here is not known."
  find "$ut_dir/parts" -type f -name unmeasured.tsv -exec cat {} + 2>/dev/null | awk 'NF' > "$ut_dir/records"
  lines="$(grep -c . "$ut_dir/records" || true)"
  [ "${lines:-0}" -eq "$count" ] || ut_refuse "the records of what each part did not test, from workflow run $run, do not add up to its notice: the records hold ${lines:-0} parts and the notice counts $count, so the list of suites to run here is not whole."
  cut -f1 "$ut_dir/records" | LC_ALL=C sort -u > "$ut_dir/names"
  s="$(grep -v -E '^test-[A-Za-z0-9._-]+\.sh$' "$ut_dir/names" | sed -n 1p)"
  [ -z "$s" ] || ut_refuse "the records from workflow run $run name '$s', which is not a suite's name, so they cannot be read."

  # A fork's head is code nobody with write access to $slug wrote, so it is never run on this Mac.
  if [ "$(printf '%s' "$view" | jq -r '.isCrossRepository // false')" = "true" ]; then
    ut_refuse "#$pr comes from a fork ($(printf '%s' "$view" | jq -r '"\(.headRepositoryOwner.login // "an unknown owner")/\(.headRepository.name // "an unknown repository")"')), so its code is not run on this Mac to test what the checks left untested."
  fi

  # The head's own tree, in a clone of its own that borrows this checkout's objects.
  origin_is_slug || ut_refuse "this checkout's origin is not $slug, so the head cannot be fetched here to run the suites."
  borrow_clone "$ut_dir/wt" || ut_refuse "no clone could be made to run the suites in."
  if ! out="$(git_as "$ut_dir/wt" fetch -q --no-tags "$origin_url" "+refs/pull/$pr/head:refs/mwr/head" "+refs/heads/$base:refs/mwr/base" 2>&1)"; then
    ut_refuse "fetching #$pr's head and $base to run the suites here failed (${out:0:300})."
  fi
  tip="$(git -C "$ut_dir/wt" rev-parse refs/mwr/head 2>/dev/null)"
  if [ "$tip" != "$head" ]; then
    # Waited a look, bounded as every wait is (out_of_time), rather than going round at once: each
    # round asks every gate again and fetches the records again.
    ut_cleanup
    out_of_time "has not been fetched at that head (GitHub's refs/pull/$pr/head is at ${tip:0:7})"
    wait_a_look "ut-pull-ref" "GitHub's head of #$pr is at ${tip:0:7}, not ${h7}, which this run judged; waiting a look before running anything."
    return 1
  fi
  # THE CLONE KNOWS WHAT IS PUBLISHED, as the checkouts suites are written for do: a builder's
  # worktree and a runner's checkout both have origin, and the first knows its default branch. An
  # empty repository fetched into refs of its own knows no remote at all, and to anything that asks
  # git there what a push would add, nothing of it has been published. On 2026-11-21 the step's
  # first real merge, of #3392, stopped on that: test-scanners-before-push.sh asks the push gate
  # about the checkout it sits in, the gate took all 3347 commits of the history for new ones, and
  # refused on the message of one from 2026-10-29, so nine checks failed on a pull request that
  # had touched none of what they read. So the clone is told: where origin is, the base as origin's
  # branch, and that branch as origin's default, which it is by here (the round goes no further
  # than wait_for_base while the base is any other branch). A clone that cannot be told is not run
  # in: its reds would be about the clone.
  out="$(ut_published "$ut_dir/wt" 2>&1)" || ut_refuse "the clone the suites run in could not be told which branch of $slug is published (${out:0:300}), and suites run where nothing is known to be published take the whole history for new work."
  git -C "$ut_dir/wt" checkout -q --detach refs/mwr/head >/dev/null 2>&1 || ut_refuse "the head $h7 could not be checked out to run the suites in."
  pr_change_lists "$ut_dir/wt" "$ut_dir" || ut_refuse "$pcl_why."
  mb="$pcl_mb"

  # Each suite's path in the head's tree: exactly one each.
  paths="$(suite_paths "$ut_dir/names" "$ut_dir/tree")"
  missing="$(printf '%s\n' "$paths" | awk -F'\t' '$2 == "" { print $1 }' | sed -n 1p)"
  [ -z "$missing" ] || ut_refuse "the checks' record names $missing, which the tree at $h7 does not hold once, so it cannot be run here."
  printf '%s\n' "$paths" | cut -f2 > "$ut_dir/paths"

  # Which of them the change touches (see above): <suite path><TAB><why>, and the files no suite can
  # name alone. A file changed at the head is named against the head's tree, and one deleted
  # against the tree it was deleted from.
  ut_rc=0
  touched_suites_pick "$ut_dir" "$ut_dir/wt" "this pull request" || ut_rc=$?
  case "$ut_rc" in
    0) ;;
    2) ut_refuse "the files #$pr changed could not be named against the tree at $h7, so which suites name them is not known." ;;
    3) ut_refuse "the files #$pr deleted could not be named against the tree it left $base at (${mb:0:7}), so which suites name them is not known." ;;
    *) ut_refuse "the suites at $h7 could not be read to tell which of them name a file #$pr changed." ;;
  esac
  cannot="$(cat "$ut_dir/cannot")"
  while IFS=$'\t' read -r s gone; do
    [ -n "$s" ] || continue
    if [ -n "$gone" ]; then say "Could not tell which suites test $s, which this pull request deletes: another file in the tree it was deleted from has a path ending the same way, so no suite can name it alone."
    else say "Could not tell which suites test $s: another file in the tree has a path ending the same way, so no suite can name it alone."; fi
  done <<< "$cannot"
  k="$(grep -c . "$ut_dir/chosen" || true)"; k="${k:-0}"
  if [ "$k" -eq 0 ]; then
    say "None of the $(ut_plural "$(grep -c . "$ut_dir/names")" suite) the checks left a part of untested is changed by this pull request or names a file it changed, so none was run here."
    ut_cleanup; ut_done_for="$head"; return 0
  fi
  chosen_list="$(cut -f1 "$ut_dir/chosen")"
  said_list="$(awk -F'\t' '{ n = split($1, p, "/"); printf "%s%s (%s)", (NR > 1 ? ", " : ""), p[n], $2 }' "$ut_dir/chosen")"

  # Already passed here at this head, with these suites: believed, and nothing runs again.
  slugdir="$UT_RECORDS/$(printf '%s' "$slug" | tr '/' '_')"; rec="$slugdir/$head"
  if [ -f "$rec" ] && [ "$(cat "$rec" 2>/dev/null)" = "$chosen_list" ]; then
    say "The $(ut_plural "$k" suite) the checks left a part of untested that this change touches already passed on this Mac at $h7 (recorded in $rec), so they are not run again: $said_list."
    ut_cleanup; ut_done_for="$head"; return 0
  fi

  # The head's own runner deals every suite of its tree, the chosen ones to part 1 and the rest to
  # part 2, and runs part 1, so each suite is judged exactly as a run of the checks judges it.
  runner="${UT_RUNNER_SET:-$ut_dir/wt/payload/hooks/run-all-tests.sh}"
  [ -f "$runner" ] || ut_refuse "the suites could not be started on this Mac: $runner, the runner that judges them, is not there."
  # Both runs name the clone as the tree they read (HOOK_TESTS_ROOT), so neither is taken for a whole
  # run of some other repository: not queued for this Mac's full run slot, and not refused as one run
  # of the whole repository inside another.
  if ! (cd "$ut_dir/wt" && HOOK_TESTS_ROOT="$ut_dir/wt" HOOK_TESTS_DEAL=1 HOOK_TESTS_SLOT=0 bash "$runner") > "$ut_dir/deal.all" 2> "$ut_dir/deal.err" </dev/null; then
    ut_refuse "the suites could not be started on this Mac: $runner could not deal them ($(tail -n 3 "$ut_dir/deal.err" | tr '\n' ' ' | cut -c1-300))."
  fi
  awk -F'\t' 'FILENAME == ARGV[1] { mine[$1] = 1; next } NF >= 2 && $1 ~ /^[0-9]+$/ { print (($2 in mine) ? 1 : 2) "\t" $2; if ($2 in mine) got++ }
    END { exit (got == length(mine)) ? 0 : 3 }' "$ut_dir/chosen" "$ut_dir/deal.all" > "$ut_dir/deal" \
    || ut_refuse "the suites could not be started on this Mac: $runner's deal does not hold every suite chosen ($(printf '%s' "$chosen_list" | tr '\n' ' '))."
  phase_local "running the suites the checks left untested at $h7"
  say "Running on this Mac the $(ut_plural "$k" suite) the checks left a part of untested that this change touches, at $h7: $said_list. They may take up to $(span "$UT_MAX") (MWR_UNTESTED_MAX_SECONDS); nothing merges until they pass."
  # In a process group of its own (L321), so a stop takes every suite it started with it.
  (cd "$ut_dir/wt" && exec perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' env -u HOOK_TESTS_DEAL \
    HOOK_TESTS_ROOT="$ut_dir/wt" HOOK_TESTS_DEALT="$ut_dir/deal" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=2 HOOK_TESTS_SLOT=0 \
    HOOK_TESTS_UNMEASURED_FILE="$ut_dir/still.tsv" bash "$runner") > "$ut_dir/run.out" 2>&1 </dev/null &
  ut_pid=$!
  started="$(now)"; said="$started"; ut_ran=1
  ut_hold_set "$started"
  while kill -0 "$ut_pid" 2>/dev/null; do
    t="$(now)"
    if [ $(( t - started )) -ge "$UT_MAX" ]; then
      ut_stop_runner
      ut_refuse "the suites the checks left untested ($said_list) were still running after $(dur $(( t - started ))), the bound MWR_UNTESTED_MAX_SECONDS sets, so they were stopped, and not one is counted as passed."
    fi
    if [ $(( t - said )) -ge "$HEARTBEAT" ]; then
      finished="$(grep -c -E '^  (ok|FAIL|NOT RUN|UNMEASURED) ' "$ut_dir/run.out" 2>/dev/null || true)"
      say "Still running the suites the checks left untested at $h7: $(dur $(( t - started ))) so far, ${finished:-0} of $k finished."
      said="$t"
    fi
    "$SLEEP" "$(( HEARTBEAT < 5 ? HEARTBEAT : 5 ))"
  done
  wait "$ut_pid"; rc=$?; ut_pid=""; ut_hold_clear
  if [ "$rc" -eq 0 ] && grep -qxF "ALL $k SUITES PASSED" "$ut_dir/run.out"; then
    lines="$(cat "$ut_dir/still.tsv" 2>/dev/null || true)"
    while IFS=$'\t' read -r s still; do
      [ -n "$s" ] && say "Not tested on this Mac either: $s: $still"
    done <<STILL
$lines
STILL
    mkdir -p "$slugdir" 2>/dev/null && printf '%s' "$chosen_list" > "$rec.$$" 2>/dev/null && mv -f "$rec.$$" "$rec" 2>/dev/null \
      || say "The pass could not be recorded in $rec, so a run started again at $h7 runs these suites again."
    say "All $(ut_plural "$k" suite) passed on this Mac at $h7: $said_list. Asking every gate again before the merge, since they took $(dur $(( $(now) - started )))."
    ut_cleanup; ut_done_for="$head"; return 0
  fi
  # All of it when short; else the status line of each suite that failed, could not run or was
  # unmeasured, the first 100 of them, then the end, where the runner's verdict is, so the lines the
  # refusal points at are always shown.
  lines="$(wc -l < "$ut_dir/run.out" | tr -d ' ')"
  if [ "${lines:-0}" -le 200 ]; then
    while IFS= read -r l; do emit "    $l"; done < "$ut_dir/run.out"
  else
    emit "    (the runner printed $lines lines: the status line of each suite that failed, could not run or was unmeasured, the first 100 of them, then its last 150)"
    grep -E '^  (FAIL|NOT RUN|UNMEASURED) ' "$ut_dir/run.out" | sed -n '1,100p' | while IFS= read -r l; do emit "    $l"; done
    tail -n 150 "$ut_dir/run.out" | while IFS= read -r l; do emit "    $l"; done
  fi
  n_fail="$(grep -c -E '^  FAIL ' "$ut_dir/run.out" || true)"
  if [ "${n_fail:-0}" -gt 0 ]; then
    ut_refuse "${n_fail} of the suites the checks left a part of untested failed on this Mac at $h7, as the runner's lines above say."
  fi
  ut_refuse "the runner did not report all $k passed on this Mac at $h7 (exit $rc; its last line: $(tail -n 1 "$ut_dir/run.out" | cut -c1-200)), and a suite that could not run is not a pass."
}
# A HEAD GITHUB HAS NOT CAUGHT UP WITH (claude-config#3254). On 2026-11-18 this helper updated #3242
# at 14:36:13 ET and stopped at 14:40:28 on block-red-merge.sh's "PR has NO checks at all": GitHub
# created the head's tests run at 14:40:29, 256 seconds after the update, and it went green. Over the
# 455 updates of 2026-11-08 to 11-18 it created the run within 8 seconds 95 times in 100, and in up to
# 388 seconds for the rest, in bursts. So a head with no check listed and no run unfinished is told
# apart by what the runs read found for it, and each case waits for a bounded time:
#   no run at all: GitHub has not created one yet, or never will (Actions disabled, a workflow that
#     will not parse). Waited on for GRACE from the first look at the head, then the checks gate is
#     asked and decides exactly as before: in a repository with pull request workflows it refuses
#     the empty list in its own words, naming why.
#   a run finished other than as a failure: GitHub has not LISTED its checks on the pull request yet.
#     Waited on for LIST_WAIT from the first look that found it so, then said, naming the run, and
#     the gates decide on the empty list exactly as before. They decide rather than this stopping,
#     because a repository whose finished run is not a pull request workflow's is one the checks gate
#     lets merge with no checks, and this wait changes how long, never what is allowed.
#   a run that failed: no wait beyond GRACE; rerun_failed_start has had its say and the gate decides.
# Nothing here is a green reading: a head leaves this wait only by GitHub listing its checks, which
# every gate then judges, or by its wait running out, when the gates decide as they always have.
# Sets waiting, or leaves it empty for the gates; called only with no check listed and no run
# unfinished.
runs_done=""; list_for=""; list_since=0
no_checks_wait(){
  local noun="workflow run" its="its"
  if [ -n "$runs_done" ] && [ -z "$runs_failed" ]; then
    case "$runs_done" in *", "*) noun="workflow runs"; its="their" ;; esac
    [ "$list_for" = "$head" ] || { list_for="$head"; list_since="$(now)"; }
    if [ $(( $(now) - list_since )) -lt "$LIST_WAIT" ]; then
      waiting="$noun $runs_done finished, and GitHub has not listed $its checks on #$pr yet"
      return 0
    fi
    say_once "list:$head" "Head ${head:0:7}: $noun $runs_done finished, but GitHub has listed no checks on #$pr after $(mins "$LIST_WAIT"), so the merge gates decide on the empty list, as they always have."
    return 0
  fi
  [ $(( $(now) - head_since )) -lt "$GRACE" ] || return 0
  if [ -z "$runs_done$runs_failed" ]; then
    waiting="no workflow run created for this head yet (waiting up to $(mins "$GRACE") for GitHub to create one)"
  else
    waiting="checks still running (none reported yet)"
  fi
}
# A FINISHED CHECK THAT IS NOT THE HEAD'S CI (claude-config#4317). A head whose only check is
# another app's (Dependabot's, a commit status) has nothing open and, before GitHub creates its runs,
# no run unfinished, and no_checks_wait waits only on an empty list. So with checks listed, nothing
# open and no run unfinished, the head waits for what it should get: a run of each workflow at the
# head that runs on its pull request, with its branches, paths and types filters judged against this
# pull request (mwr-expected-workflows.py) and the workflows GitHub lists as disabled left out; and,
# while GitHub reads the pull request as blocked or has not worked out whether it is, a report of
# each check the base's rules require (in any other state none is outstanding, and the rules stay
# unread). There is no fixed wait, since a first run can come 43 minutes after the pull request
# opens (the longest of 240 claude-config pull requests, measured 2026-12-05): one still missing is
# waited for by name until the run's deadline, whose stop names it. With nothing expected the gates
# decide, and that is said. Workflows, changed files and rules are read once per head. A read that
# fails, or an answer that is not the list asked for, stops, since not knowing what the head should
# get is not knowing it is green; a 404 is "none" only for the workflows folder, which a repository
# without Actions workflows does not have. Returns 5 to look again; sets waiting, or leaves it empty
# for the gates.
EX_READER="$MWR_LIB/mwr-expected-workflows.py"
ex_for=""; ex_rows=""; ex_nowf=""; ex_rules_for=""; ex_req=""; runs_paths=""
ex_read(){
  local rc
  ex_ans="$(gh_as api "${ex_q[@]}" 2>&1 </dev/null)"; rc=$?
  [ "$rc" -eq 0 ] && return 0
  [ -n "$ex_none_ok" ] && case "$ex_ans" in *"(HTTP 404)"*) ex_ans=""; return 0 ;; esac
  read_err="${ex_ans:0:300}"
  ghp_rate_limited "$read_err" && return 5
  mt_gh_read_class "$ex_ans" "$account"
}
ex_unknown(){ stop 1 "Stopped: $1, so which checks #$pr's head ${head:0:7} should get is not known, and it is not green until they have reported. Nothing was merged."; }
ex_get(){   # ex_get <what is read> <gh api arguments>: 0 with the answer in ex_ans, 5 to look again
  local rrc
  ex_q=("${@:2}")
  with_retries "$1" ex_read; rrc=$?
  [ "$rrc" -eq 5 ] && return 5
  [ "$rrc" -eq 0 ] || ex_unknown "$(signin_or_unread "$1" "$rrc")"
}
ex_none_ok=""
ex_get_none(){ local rc; ex_none_ok=1; ex_get "$@"; rc=$?; ex_none_ok=""; return "$rc"; }   # ex_get, with a 404 read as none
EX_LIST='if type == "array" then .[] else error("not a list") end'
expected_runs(){
  local list p u n=0 err rows names k why req="" missing="" req_missing="" b
  if [ "$ex_for" != "$head" ]; then
    ex_get_none "the workflows at #$pr's head ${head:0:7}" "repos/$slug/contents/.github/workflows?ref=$head" || return 5
    list="$(printf '%s' "$ex_ans" | jq -r "$EX_LIST"' | select(.type == "file" and (.name | test("\\.ya?ml$"))) | [.path, (.path | split("/") | map(@uri) | join("/"))] | @tsv' 2>&1)" \
      || ex_unknown "GitHub's answer for the workflows at #$pr's head ${head:0:7} was not a list of files (${list:0:200})"
    ex_nowf=1; rows=""
    if [ -n "$list" ]; then
      ex_nowf=""
      # What the reader judges goes to it as files in one folder, never as arguments, which a
      # system caps in size and a repository's workflows can outgrow.
      ex_cleanup
      ex_dir="$(mktemp -d "${TMPDIR:-/tmp}/mwr-expected.XXXXXX")" || ex_unknown "could not make a folder to judge its workflows in"
      while IFS=$'\t' read -r p u; do
        ex_get "workflow $p at #$pr's head ${head:0:7}" "repos/$slug/contents/$u?ref=$head" -H "Accept: application/vnd.github.raw" || return 5
        n=$((n + 1)); printf '%s' "$ex_ans" > "$ex_dir/wf$n"; printf '%s\t%s\n' "$n" "$p" >> "$ex_dir/workflows.tsv"
      done <<< "$list"
      ex_get "the files #$pr changes" "repos/$slug/pulls/$pr/files?per_page=100" --paginate || return 5
      err="$({ printf '%s' "$ex_ans" | jq -rs "map($EX_LIST | .filename) | .[]" > "$ex_dir/files.txt"; } 2>&1)" \
        || ex_unknown "GitHub's answer for the files #$pr changes was not a list of them (${err:0:200})"
      ex_get "the workflows GitHub lists for $slug" "repos/$slug/actions/workflows?per_page=100" --paginate || return 5
      err="$({ printf '%s' "$ex_ans" | jq -cs "map(.workflows | $EX_LIST | select(.state != \"active\") | {key: .path, value: .state}) | from_entries" > "$ex_dir/disabled.json"; } 2>&1)" \
        || ex_unknown "GitHub's answer for the workflows it lists for $slug was not a list of them (${err:0:200})"
      rows="$(python3 "$EX_READER" "$base" "$ex_dir" 2>&1)" \
        || ex_unknown "could not judge which workflows run on it ($EX_READER: ${rows:0:300})"
      rows="$(grep -E $'^(run|skip)\t' <<< "$rows")"
      ex_cleanup
    fi
    ex_rows="$rows"; ex_for="$head"
    while IFS=$'\t' read -r k p n why; do
      [ "$k" = skip ] && say "Not waiting for $n ($p) on ${head:0:7}: $why."
    done <<< "$ex_rows"
  fi
  case "$(printf '%s' "$view" | jq -r '.mergeStateStatus // ""')" in
    BLOCKED|UNKNOWN)
      if [ "$ex_rules_for" != "$head" ]; then
        b="$(jq -rn --arg b "$base" '$b | @uri')"
        ex_get "the rules in force on $base in $slug" "repos/$slug/rules/branches/$b?per_page=100" || return 5
        ex_req="$(printf '%s' "$ex_ans" | jq -r "[$EX_LIST"' | select(.type == "required_status_checks") | .parameters.required_status_checks[]?.context] | unique | .[]' 2>&1)" \
          || ex_unknown "GitHub's answer for the rules in force on $base in $slug was not a list of them (${ex_req:0:200})"
        ex_rules_for="$head"
      fi
      req="$ex_req" ;;
  esac
  while IFS=$'\t' read -r k p n why; do
    [ "$k" = run ] || continue
    grep -qxF -- "$p" <<< "$runs_paths" && continue
    missing="${missing:+$missing, }$n ($p)${why:+, as $why}"
  done <<< "$ex_rows"
  if [ -n "$req" ]; then
    names="$(printf '%s' "$view" | jq -r '.statusCheckRollup[]? | (.name // .context // empty)')"
    while IFS= read -r k; do
      [ -n "$k" ] && ! grep -qxF -- "$k" <<< "$names" && req_missing="${req_missing:+$req_missing, }$k"
    done <<< "$req"
  fi
  [ -z "$missing" ] || waiting="no run yet of $missing"
  if [ -n "$req_missing" ]; then
    case "$req_missing" in *", "*) k="required checks" ;; *) k="required check" ;; esac
    waiting="${waiting:+$waiting, and }$k not reported yet: $req_missing ($base's rules require it)"
  fi
  [ -z "$waiting" ] || return 0
  if ! grep -q '^run' <<< "$ex_rows" && [ -z "$req" ]; then
    why="no workflow at this head runs on this pull request"; [ -z "$ex_nowf" ] || why="$slug has no workflows at this head"
    say_once "none:$head" "Head ${head:0:7}: no check is expected beyond the $checks_total listed: $why, and no check $base's rules require is outstanding, so the merge gates decide."
  fi
  return 0
}
# A JOB THAT WAITED FOR A RUNNER (claude-config#2714). GitHub runs at most a fixed number of jobs at
# once on its hosted runners for an account's plan (20 on the Free plan, "Total concurrent jobs" on
# docs.github.com/en/actions/reference/limits), and a job asked for past that waits in a queue. On
# 2026-11-10 that pool was full at about 01:15 and 13:40 ET and 15 jobs waited over a minute, up to
# 6.6 minutes, which read in the merge logs as slow tests. So once a head's checks have all finished,
# each workflow run this helper saw a check of still open, for that head, has its jobs read once, and
# any job that waited more than POOL_WAIT between being created and starting is said: how long, and
# how many of this repository's jobs were running when it was created. Those are counted from the jobs
# of the runs created up to POOL_LOOKBACK before it and not finished by then. Only this repository's
# can be counted, since GitHub has no read of an account's running jobs, so the line says whose they
# are and calls the pool full only when the count reaches POOL_LIMIT. A run that finished before this
# helper first looked was never waited on here and is not read. A run with no wait costs one read and
# says nothing; the count costs one read of the runs and one per run overlapping the wait, only when a
# job waited, and a finished run's jobs are kept for the next count rather than read again. A read
# that fails is said and changes nothing else: this is a note about the wait, never a gate.
pool_head=""; pool_open=""; pool_done=""; pool_cache=""; pool_got=""; pool_err=""
pool_seen(){   # $1 = the ids of the runs with a check still open at this look, space separated
  local id
  [ "$pool_head" = "$head" ] || { pool_head="$head"; pool_open=""; }
  for id in $1; do
    case " $pool_open " in *" $id "*) ;; *) pool_open="$pool_open $id" ;; esac
  done
  return 0
}
# pool_jobs <run id> <1 when the run has finished>: sets pool_got to its jobs, kept to the four fields
# read, from what was kept or from GitHub; sets pool_err and returns 1 when it cannot.
pool_jobs(){
  local rid jobs out rc
  while IFS=$'\t' read -r rid jobs; do
    [ "$rid" = "$1" ] && { pool_got="$jobs"; return 0; }
  done <<< "$pool_cache"
  out="$(gh_as api "repos/$slug/actions/runs/$1/jobs?per_page=100" 2>&1 </dev/null)"; rc=$?
  if [ "$rc" -ne 0 ] || ! jobs="$(printf '%s' "$out" | jq -c 'if (.jobs | type) != "array" then error("no list of jobs") else [.jobs[] | {name, created_at, started_at, completed_at}] end' 2>/dev/null)"; then
    pool_err="${out:0:200}, exit $rc"; return 1
  fi
  [ "${2:-}" = 1 ] && pool_cache="$pool_cache"$'\n'"$1"$'\t'"$jobs"
  pool_got="$jobs"
}
POOL_WAITED_JQ='[.[] | select((.created_at | type) == "string" and (.started_at | type) == "string")
  | {name, at: (.created_at | fromdateiso8601), d: ((.started_at | fromdateiso8601) - (.created_at | fromdateiso8601))}
  | select(.d > $w)]'
# Each waited job with how many jobs were running when it was created: started by then, not finished.
POOL_COUNT_JQ='[.[][]] as $all | $waited[] | . as $j
  | [$all[] | select((.started_at | type) == "string" and (.started_at | fromdateiso8601) <= $j.at
      and ((.completed_at | type) != "string" or (.completed_at | fromdateiso8601) > $j.at))] | length
  | [$j.name, $j.d, .] | @tsv'
pool_note(){
  local id waited range runs out rc rid fin all counts name d n items under least
  [ "$pool_head" = "$head" ] || return 0
  for id in $pool_open; do
    case " $pool_done " in *" $id "*) continue ;; esac
    pool_done="$pool_done $id"
    if ! pool_jobs "$id" 1; then
      say "Could not read the jobs of workflow run $id ($pool_err), so whether any of them waited for a runner is not known."
      continue
    fi
    waited="$(printf '%s' "$pool_got" | jq -c --argjson w "$POOL_WAIT" "$POOL_WAITED_JQ" 2>/dev/null)"
    case "$waited" in ''|'[]') continue ;; esac
    # Each run is judged on its own counts: nothing carries over from the run before (#2714).
    all="$pool_got"; counts=""; pool_err=""; under=0; least=""
    range="$(printf '%s' "$waited" | jq -r --argjson b "$POOL_LOOKBACK" '"\((map(.at) | min) - $b | todate)..\(map(.at) | max | todate)"' 2>/dev/null)"
    out="$(gh_as api "repos/$slug/actions/runs?created=$range&per_page=100" 2>&1 </dev/null)"; rc=$?
    if [ "$rc" -ne 0 ] || ! runs="$(printf '%s' "$out" | jq -r --argjson waited "$waited" --arg own "$id" '
        if (.workflow_runs | type) != "array" then error("no list of runs") else
        ($waited | map(.at) | min) as $lo | ($waited | map(.at) | max) as $hi
        | (if (.total_count // 0) > (.workflow_runs | length) then "more\t0" else empty end),
          (.workflow_runs[] | select((.id | tostring) != $own and (.created_at | fromdateiso8601) <= $hi
            and (.status != "completed" or (.updated_at | fromdateiso8601) >= $lo))
          | [(.id | tostring), (if .status == "completed" then "1" else "0" end)] | @tsv) end' 2>/dev/null)"; then
      pool_err="${out:0:200}, exit $rc"
    else
      while IFS=$'\t' read -r rid fin; do
        [ -n "$rid" ] || continue
        [ "$rid" = more ] && { least="at least "; continue; }
        pool_jobs "$rid" "$fin" || break
        all="$all"$'\n'"$pool_got"
      done <<< "$runs"
    fi
    [ -n "$pool_err" ] || counts="$(printf '%s\n' "$all" | jq -s -r --argjson waited "$waited" "$POOL_COUNT_JQ" 2>/dev/null)"
    items=""
    if [ -n "$counts" ]; then
      while IFS=$'\t' read -r name d n; do
        items="${items:+$items; }job $name waited $(dur "$d"), and $least$n of this repository's jobs were running when it was queued"
        [ "$n" -ge "$POOL_LIMIT" ] || under=$((under + 1))
      done <<< "$counts"
      if [ "$under" -eq 0 ]; then
        say "Workflow run $id waited for a runner: $items. GitHub runs at most $POOL_LIMIT jobs at once for the account's plan (MWR_POOL_LIMIT), so the runner pool was full, and that time was GitHub's queue, not the tests."
      else
        say "Workflow run $id waited for a runner: $items. Where that is under the $POOL_LIMIT jobs the account's plan runs at once (MWR_POOL_LIMIT), the other runners were held by the account's other repositories, or GitHub was slow to start the job; either way that time was GitHub's queue, not the tests."
      fi
    else
      [ -n "$pool_err" ] || pool_err="the jobs read could not be counted"
      while IFS=$'\t' read -r name d; do
        [ -n "$name" ] && items="${items:+$items; }job $name waited $(dur "$d")"
      done <<< "$(printf '%s' "$waited" | jq -r '.[] | [.name, .d] | @tsv' 2>/dev/null)"
      say "Workflow run $id waited for a runner: $items. This could not count the jobs running when it was queued ($pool_err), so whether all $POOL_LIMIT runners the account's plan allows were in use is not known."
    fi
  done
  return 0
}
read_compare(){   # sets compare, crc, behind, base_tip
  local rc
  compare="$(gh_as api "repos/$slug/compare/$base...$head?per_page=1" 2>&1)"; crc=$?
  behind="$(printf '%s' "$compare" | jq -r '.behind_by // ""' 2>/dev/null)"
  # base_commit is the base branch's tip (measured against git ls-remote, 2026-10-16), read here so
  # knowing whether main has moved costs no call of its own.
  base_tip="$(printf '%s' "$compare" | jq -r '.base_commit.sha // ""' 2>/dev/null)"
  case "$behind" in ''|*[!0-9]*) ;; *) return 0 ;; esac
  read_err="${compare:0:300}, exit $crc"
  [ "$crc" -ne 0 ] && ghp_rate_limited "$compare" && return 5
  if [ "$crc" -ne 0 ]; then mt_gh_read_class "$compare" "$account"; rc=$?; [ "$rc" -eq 1 ] || return "$rc"; fi
  # 3: GitHub cannot find what it was asked to compare. Just after an update that is GitHub not
  # having caught up with the branch (claude-config#1500), which the caller waits through; at any
  # other time it stops as any refused read does.
  [ "$crc" -ne 0 ] && case "$compare" in *"HTTP 404"*) return 3 ;; esac
  return 1
}
# The merge methods the repository allows, when none was passed (claude-config#1476): sets allowed
# (the names, in gh's flag spelling, space separated) and methods_said (false when GitHub left the
# settings out, as it does for an account that cannot change them, so absent never reads as not
# allowed).
read_methods(){
  local out rc
  allowed=""; methods_said=""
  out="$(gh_as api "repos/$slug" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && methods_said="$(printf '%s' "$out" | jq -r '[has("allow_squash_merge"), has("allow_merge_commit"), has("allow_rebase_merge")] | all' 2>/dev/null)"; then
    allowed="$(printf '%s' "$out" | jq -r '[if .allow_squash_merge == true then "squash" else empty end, if .allow_merge_commit == true then "merge" else empty end, if .allow_rebase_merge == true then "rebase" else empty end] | join(" ")')"
    return 0
  fi
  methods_said=""
  read_err="${out:0:300}, exit $rc"
  [ "$rc" -ne 0 ] && ghp_rate_limited "$out" && return 5
  [ "$rc" -ne 0 ] || return 1
  mt_gh_read_class "$out" "$account"
}
# WHICH ACCOUNT IT MERGES AS (claude-config#2629). The account that could READ the pull request is
# not necessarily one that can merge it: on 2026-11-10 the active account could read a repository
# owned by a second personal account and only read it, so the merge ran as that account and GitHub
# refused it ("does not have the correct permissions to execute MergePullRequest") after a 7m 30s
# wait for checks and review that were already green. So at its first look the run asks GitHub what
# permission the account that read the pull request has on the repository (viewerPermission), and
# when that is not WRITE, MAINTAIN or ADMIN it asks each other account gh is signed in to, scoping a
# token to each call as mt_pr_view does, never `gh auth switch`, which would move every other
# session's account too. The first that can merge is the one every write here is made as (the update,
# a re-run, a base reset, the merge and the branch's deletion), and the run says which and why.
# When none can, it stops before any update or wait, naming each account and its permission. It is
# decided once in a run, at the start rather than after a refused merge, because a refusal arriving
# only at the merge costs the whole wait first (L667).
merge_as=""; merge_as_known=""; perm_account=""; perm_seen=""; active_name=""; repo_default=""
can_merge(){ case "$1" in ADMIN|MAINTAIN|WRITE) return 0 ;; esac; return 1; }
# An account as a sentence names it: $1 is the account, empty for the active one.
who_is(){
  if [ -z "$1" ]; then
    if [ -n "$active_name" ]; then printf '%s (the active account)' "$active_name"; else printf 'the active gh account'; fi
  elif [ "$1" = "$active_name" ]; then printf '%s (the active account)' "$1"
  else printf '%s' "$1"; fi
}
# The permission perm_account (empty for the active one) has on the repository: sets perm_seen.
# A named account with no token is a read that failed, never the active account asked instead.
read_permission(){
  local out rc tok
  perm_seen=""
  if [ -n "$perm_account" ]; then
    tok="$(gh auth token -u "$perm_account" 2>/dev/null)" || tok=""
    [ -n "$tok" ] || { read_err="gh read no token for it"; return 1; }
    out="$(GH_TOKEN="$tok" gh repo view "$slug" --json viewerPermission,defaultBranchRef 2>&1 </dev/null)"; rc=$?
  else
    out="$(gh repo view "$slug" --json viewerPermission,defaultBranchRef 2>&1 </dev/null)"; rc=$?
  fi
  if [ "$rc" -eq 0 ]; then
    perm_seen="$(printf '%s' "$out" | jq -r '.viewerPermission // ""' 2>/dev/null)" || perm_seen=""
    # The same answer names the repository's default branch, a fact of the repository rather than of
    # the account, so the first answer naming it is kept for the run (claude-config#3118, see
    # wait_for_base). Read here, it costs no call of its own.
    [ -n "$repo_default" ] || repo_default="$(printf '%s' "$out" | jq -r '.defaultBranchRef.name // ""' 2>/dev/null)" || repo_default=""
    [ -n "$perm_seen" ] && return 0
    read_err="GitHub named no permission: ${out:0:200}"; return 1
  fi
  read_err="${out:0:300}, exit $rc"
  ghp_rate_limited "$out" && return 5
  mt_gh_read_class "$out" "$perm_account"
}
# Sets account to the account this run merges as, or stops when no signed in account can merge.
# Returns 5 when a read was refused for the rate limit, so the look is made again after the pause.
# $1 and $2 are the stop's exit and what it says was left undone: 1 and nothing merged, unless the
# caller is finishing a pull request already merged, where only the branch is left (stop 4).
resolve_merger(){
  [ -n "$merge_as_known" ] && { account="$merge_as"; return 0; }
  local code="${1:-1}" undone="${2:-Nothing was merged.}"
  local rrc listed names name i out="" sep="" unread=""
  local -a r_acct=() r_said=()
  active_name=""
  perm_account="$view_account"
  with_retries "the permission $(who_is "$perm_account") has on $slug" read_permission; rrc=$?
  [ "$rrc" -eq 5 ] && return 5
  if [ "$rrc" -eq 0 ] && can_merge "$perm_seen"; then
    merge_as="$perm_account"; merge_as_known=1; account="$merge_as"
    say "Merging as $(who_is "$merge_as"): it has $perm_seen on $slug."
    return 0
  fi
  r_acct+=("$perm_account")
  if [ "$rrc" -eq 0 ]; then r_said+=(" has $perm_seen")
  else r_said+=(": $(signin_or_unread "its permission on $slug" "$rrc")"); unread=1; fi
  # The other accounts, listed only now: `gh auth status` checks every account's token with a request
  # of its own, which the run whose first account can merge never needs (claude-config#1014).
  # Read whole, from here strings, so no pipeline is cut short and no child goes unwaited.
  listed="$(gh auth status 2>/dev/null </dev/null)"
  active_name="$(awk '{ for (i = 1; i < NF; i++) if ($i == "account") n = $(i + 1) } /Active account: true/ && a == "" { a = n } END { print a }' <<<"$listed")"
  names="$(awk '{ for (i = 1; i < NF; i++) if ($i == "account" && $(i + 1) ~ /^[A-Za-z0-9_.-]+$/ && !seen[$(i + 1)]++) print $(i + 1) }' <<<"$listed")"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    [ "$name" = "$view_account" ] && continue
    [ -z "$view_account" ] && [ "$name" = "$active_name" ] && continue
    perm_account="$name"
    with_retries "the permission $name has on $slug" read_permission; rrc=$?
    [ "$rrc" -eq 5 ] && return 5
    if [ "$rrc" -eq 0 ] && can_merge "$perm_seen"; then
      merge_as="$name"; merge_as_known=1; account="$merge_as"
      for i in "${!r_acct[@]}"; do out+="$sep$(who_is "${r_acct[$i]}")${r_said[$i]}"; sep="; "; done
      say "Merging as $name: it has $perm_seen on $slug, and $out."
      return 0
    fi
    r_acct+=("$name")
    if [ "$rrc" -eq 0 ]; then r_said+=(" has $perm_seen")
    else r_said+=(": $(signin_or_unread "its permission on $slug" "$rrc")"); unread=1; fi
  done <<NAMES
$names
NAMES
  for i in "${!r_acct[@]}"; do out+="$sep$(who_is "${r_acct[$i]}")${r_said[$i]}"; sep="; "; done
  # A permission that could not be read may be one that can merge, so then it says only what it
  # measured (L11), and that asking again may be the whole remedy.
  [ -z "$unread" ] || stop "$code" "Stopped: could not confirm any signed in gh account can merge in $slug ($out); that needs WRITE, MAINTAIN or ADMIN. $undone Run the same command again once GitHub answers, or sign gh in to an account with write access to $slug (gh auth login)."
  stop "$code" "Stopped: no signed in gh account can merge in $slug ($out); that needs WRITE, MAINTAIN or ADMIN. $undone Sign gh in to an account with write access to $slug (gh auth login), or have write access given to one already signed in, then run the same command again."
}
# HOW LONG THE REPOSITORY'S CHECKS TAKE (claude-config#1604), read each time this run is about to
# take the turn (see turn_weigh): sets checks_took, in seconds, empty when there was nothing to
# measure. It is the longest of the ten most recent heads among the repository's latest successful
# pull request runs, a head's time running from its first run created (so a wait for a runner counts,
# as it does for the helper) to its last finished, so two workflows on one head are one check run. A
# re-run (run_attempt above 1) is left out, since it can finish hours after the run was created, and
# so is a failed run, which can end early. The longest rather than a typical one because the two
# errors cost differently (L648): too long refuses a turn the run might have finished, which costs
# that run a rerun; too short lets it take a turn and run out, which costs everyone behind it.
# Measured on claude-config on 2026-10-24: its last 100 such runs took 15 to 23 minutes.
CHECK_TIMES_JQ='if (.workflow_runs | type) != "array" then error("no list of runs") else
  [.workflow_runs[] | select(.conclusion == "success" and ((.run_attempt // 1) == 1) and ((.created_at | type) == "string") and ((.updated_at | type) == "string"))]
  | group_by(.head_sha)
  | map({at: (map(.created_at) | min), took: ((map(.updated_at | fromdateiso8601) | max) - (map(.created_at | fromdateiso8601) | min))})
  | sort_by(.at) | reverse | .[0:10] | map(.took) | max // "" end'
read_check_times(){
  local out rc
  checks_took=""
  out="$(gh_as api "repos/$slug/actions/runs?status=success&event=pull_request&per_page=50" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && checks_took="$(printf '%s' "$out" | jq -r "$CHECK_TIMES_JQ" 2>/dev/null)"; then
    case "$checks_took" in ''|*[!0-9]*) checks_took="" ;; esac
    return 0
  fi
  checks_took=""
  read_err="${out:0:300}, exit $rc"
  [ "$rc" -ne 0 ] && ghp_rate_limited "$out" && return 5
  if [ "$rc" -eq 0 ]; then read_err="GitHub's answer was not a list of runs: ${out:0:200}"; return 1; fi
  mt_gh_read_class "$out" "$account"
}
# "squash", "squash and rebase", "squash, merge and rebase"
and_list(){
  local n=$# out="" i=0 w
  for w in "$@"; do
    i=$((i + 1))
    if [ "$i" -eq 1 ]; then out="$w"; elif [ "$i" -eq "$n" ]; then out="$out and $w"; else out="$out, $w"; fi
  done
  printf '%s' "$out"
}
# WHICH MERGE METHOD, when none was passed (claude-config#1476). gh pr merge refuses to choose one
# outside a terminal, so on 2026-10-21 about a dozen PET merges waited out their checks and review
# and then stopped at the merge itself. Now the repository's own settings decide, when they allow
# exactly one method. When they allow more, nothing here decides: this stops, before any update or
# wait, naming them. The issue also suggested squash when "the repository's history is squash only",
# and that is deliberately not built. GitHub records no merge method for a merged pull request, and a
# squash merge and a rebase of one commit leave the same single parent commit, so "squash only"
# could only be guessed from history, never read; and a guess picks how commits land on the base,
# which cannot be undone, for a repository whose settings say a person may choose otherwise (L93).
# Both repositories measured on 2026-10-22, PET and claude-config, allow all three, so for them the
# change is that the refusal comes at once, before the wait, instead of after it.
method_name(){ case "$1" in merge) printf 'merge commit' ;; *) printf '%s' "$1" ;; esac; }
choose_method(){
  local rrc am names=() others="" m
  with_retries "which merge methods $slug allows" read_methods; rrc=$?
  # Refused for the rate limit: paused, and asked again at the next look.
  [ "$rrc" -eq 5 ] && return 5
  [ "$rrc" -eq 0 ] || stop 1 "Stopped: no merge method was passed, and $(signin_or_unread "which merge methods $slug allows" "$rrc"). Nothing was merged; pass --squash, --merge or --rebase."
  [ "$methods_said" = "true" ] || stop 64 "Stopped: no merge method was passed, and GitHub did not say which merge methods $slug allows (it leaves them out for an account that cannot change the repository's settings). Nothing was merged; run it again naming one: $SELF $pr --repo $slug --squash${want_delete:+ --delete-branch}${want_first:+ --first} (or --merge, or --rebase)."
  read -r -a am <<<"$allowed"
  for m in ${am[@]+"${am[@]}"}; do names+=("$(method_name "$m")"); done
  case "${#am[@]}" in
    1) method="--${am[0]}"; merge_argv+=("$method")
       say "Merging by $(method_name "${am[0]}"), the only merge method $slug allows, since none was passed." ;;
    0) stop 64 "Stopped: no merge method was passed, and GitHub says $slug allows none. Nothing was merged." ;;
    *) for m in "${am[@]:1}"; do others="$others, or --$m"; done
       stop 64 "Stopped: no merge method was passed, and $slug allows $(and_list "${names[@]}") merges, so which one is a person's choice. Nothing was merged; run it again naming one: $SELF $pr --repo $slug --${am[0]}${want_delete:+ --delete-branch}${want_first:+ --first} (${others#, })." ;;
  esac
}
read_back(){   # sets after
  local env
  # reviewDecision is read for bypass_judge (claude-config#3534), and author for bypass_author
  # (claude-config#3571), in the one read that already says whether the merge landed and whether
  # the head moved, so neither reading is older than those. mergeCommit and mergedAt are read for the
  # merge line's ledger (claude-config#4770, see ahead_record_merge) in that same read, so the ledger
  # costs no call of its own.
  env="$(mt_pr_view "$pr" "state,headRefOid,reviewDecision,author,mergeCommit,mergedAt" "$slug" "$slug")"
  after="$(printf '%s' "$env" | jq -c '.view // {}' 2>/dev/null)"
  [ "$(printf '%s' "$env" | jq -r '.found // false' 2>/dev/null)" = "true" ] && return 0
  read_err="$(printf '%s' "$env" | jq -r '.error // ""' 2>/dev/null)"
  ghp_rate_limited "$read_err" && return 5
  mt_gh_read_class "$read_err" "$(printf '%s' "$env" | jq -r '.errorAccount // ""' 2>/dev/null)"
}

# THE ONE BYPASS MERGE IT SENDS ITSELF (claude-config#3534). On 2026-11-24, in a repository whose
# ruleset asks for one code owner approval and lets a team bypass it for pull requests, every gate
# here passed and gh then answered "the base branch policy prohibits the merge": gh refuses a pull
# request GitHub reads as BLOCKED by itself, before it asks GitHub to merge anything, unless --admin
# is passed, and --admin is refused here as an argument. So every merge there needed a second
# command sent by hand. Now, when the plain merge is refused in those words and the pull request reads
# back still open at the head the gates judged, bypass_judge asks GitHub, at that moment and as the
# account the merge is made as, whether the review is the only thing a bypass would skip:
#   1  GitHub reads the pull request's review as REVIEW_REQUIRED, read in the read back above. A
#     reviewer asking for changes is not a review still to come, and is never bypassed.
#   2  Every rule in force on the base branch that asks for a review (a pull_request rule wanting an
#     approval, a code owner's review or a named reviewer's) belongs to a ruleset GitHub says this
#     account may bypass (current_user_can_bypass: pull_requests_only or always), and at least one
#     such rule was found, so the review GitHub asks for is one a ruleset answers for.
#   3  A ruleset the account may bypass is bypassed whole, whether it asks for a review or not. So
#     each of its rules in force on the branch must be the review itself or one no pull request merge
#     can break (deletion, non_fast_forward, creation), its review rule must not also ask for every
#     conversation resolved, and must allow the merge method. A rule of any other kind there
#     (required checks, deployments, signatures, linear history, code scanning) would be skipped
#     unjudged, so it refuses, naming the rule. Rules in a ruleset the account may NOT bypass need
#     no reading here: GitHub goes on enforcing them, whatever gh is passed.
#   4  The base branch has no merge queue, which a bypass merge would jump.
#   5  The base branch has no classic branch protection, which an administrator's merge can skip and
#     no ruleset answers for. GitHub shows anyone who can read the repository whether a branch has
#     it (protection.enabled, false on 2026-11-24 for a branch only rulesets protect and true for
#     three branches with classic protection). Where that reads true, the protection itself is
#     read, which GitHub shows only to an account that administers the repository: "Branch not
#     protected" means none, any protection it shows refuses, and so does an answer that shows nothing.
# Between 1 and 2, before any rule is read, the pull request must be one the merging account opened
# itself (claude-config#3571, see bypass_author).
# Every one of those is read from GitHub, and an answer that could not be read, was cut short or was
# not the shape expected is never taken as permission (L42): it stops, saying an approving review is
# missing and what could not be read. There is deliberately no per repository opt in list (Dan,
# 2026-11-24: "Bypass list is enough"): the ruleset's own bypass list is the permission.
# The reads are ut_api_read's, asked again as every read here is. Not built, and the first thing to
# add when a repository needs it: vouching for required checks held in a ruleset the account may
# bypass, by reading each required one as passed on the head.
BY_UNREAD="an answer that cannot be read is never taken as permission"
# The rules as this reads them, or an error when the answer is not a list of rules, each naming its
# kind and its ruleset, and each pull_request rule saying what review it asks for.
BY_RULES_JQ='if type != "array" then error("not a list") else
  map(if type == "object" and (.type | type) == "string" and (.ruleset_id | type) == "number"
        and (.type != "pull_request" or ((.parameters | type) == "object"
          and (.parameters.required_approving_review_count | type) == "number"
          and (.parameters.require_code_owner_review | type) == "boolean"))
      then {type: (.type | gsub("[^a-z_]"; "?")), ruleset_id, parameters: (.parameters // {})}
      else error("not a rule") end) end'
# One line, tab separated: the verdict, then what its sentence names. $rules is the list above,
# $sets each ruleset by id as {name, can}, $method the merge method.
BY_VERDICT_JQ='
def set: $sets[.ruleset_id | tostring];
def may: set.can == "pull_requests_only" or set.can == "always";
def asks: .type == "pull_request" and (.parameters.required_approving_review_count > 0
  or .parameters.require_code_owner_review or ((.parameters.required_reviewers // []) | length) > 0);
first(
  ($rules[] | select(.type == "merge_queue") | ["queue", "-", "-"]),
  ($sets[] | select(.can as $c | ["never", "pull_requests_only", "always"] | index($c) | not)
    | ["unsaid", .name, (if .can == "" then "nothing" else .can end)]),
  (if any($rules[]; asks) then empty else ["unasked", "-", "-"] end),
  ($rules[] | select(asks and (may | not)) | ["never", set.name, set.can]),
  ($rules[] | select(may)
    | if .type == "pull_request" then
        (if .parameters.required_review_thread_resolution == true then ["threads", set.name, "-"]
         elif (.parameters.allowed_merge_methods | type) == "array" and (.parameters.allowed_merge_methods | index($method) | not)
         then ["method", set.name, "-"] else empty end)
      elif .type == "deletion" or .type == "non_fast_forward" or .type == "creation" then empty
      else ["also", set.name, .type] end),
  ([$rules[] | select(asks) | set] | unique
    | ["ok", (if length == 1 then "the ruleset \"\(.[0].name)\" requires" else "the rulesets \"\(map(.name) | join("\" and \""))\" require" end),
       (map(.can) | unique | join(", "))])
) | @tsv'
# Every refusal to send the bypass says the same first thing: an approving review is missing.
# $2 is what to do, when it is not simply to have the pull request approved.
bypass_refuse(){ stop 1 "Stopped: GitHub refused the merge of #$pr at ${head:0:7} for $base's branch policy: it lacks an approving review GitHub requires, and $1. No bypass merge was sent and nothing was merged.${2:- Have it approved, then run the same command again.}"; }
BY_AGAIN=" Run the same command again once GitHub answers, or have it approved first."
# bypass_read <what is read> <API path>: 0 with GitHub's answer in ut_ans, 5 to look again (GitHub
# paused this session's reads); a read that fails stops, as a refusal to send the bypass.
bypass_read(){
  local rrc
  ut_q="$2"
  with_retries "$1" ut_api_read; rrc=$?
  [ "$rrc" -eq 5 ] && return 5
  [ "$rrc" -eq 0 ] || bypass_refuse "$(signin_or_unread "$1" "$rrc"), so whether $(who_is "$account") may bypass that review is not known, and $BY_UNREAD" "$BY_AGAIN"
  return 0
}
policy_refused(){ case "$1" in *"the base branch policy prohibits the merge"*) return 0 ;; esac; return 1; }
# SLEEP MODE OUTRANKS THE BYPASS (Dan, 2026-11-24: "Respect sleep mode first"). Overnight, sleep
# mode allows a typed `gh pr merge --admin` only in a repository whose entry in its lists, as
# settled at bedtime, is merge only, says a merge there does not deploy, and says adminMerge
# green-pinned (mods/scope-modes/hooks/adminmerge.ts), and refuses it everywhere else. The bypass
# merge here is sent inside this run, where no hook sees it, so it asks the same question itself,
# twice, because a run started before bedtime can still be running after it. First as the last
# thing bypass_judge does, so a night that refuses stops before the checks gate is asked for
# nothing. Then again (`bypass_sleep again`) as the very last thing before the merge is sent, after
# the checks gate: that gate reads GitHub under a budget of its own (MWR_GATE_READ_BUDGET_SECONDS),
# so a sleep that began while it was asked would otherwise go unseen. The second ask is the one the
# merge rests on, and says nothing when it allows, the first having said it.
# Sleep mode is one record for the whole Mac and holds every session on it, so "on" here means
# what it means there: this Mac's record reads as asleep now.
# Nothing of the judgement is written here. lib/sleep-admin-merge.mjs, under node, hands the record
# to the mod's own readSleep and adminMergeNightRefusal, the function the mod's judge of a typed
# admin merge asks first, so the two cannot drift apart (L370). What this adds is only what to do
# with each answer: `awake` (no record, one that has ended, one from another boot) and `allowed`
# send the bypass merge; `refused` stops in sleep mode's words; a record that cannot be read, a
# node that is missing or cannot run the mod's files, and any answer that is none of those stop
# too, since none is permission and none is sleep mode being off (L42). No record at all is the
# mod's first answer and is settled before node is started, so a Mac that is awake runs nothing new.
# What the mod's judge also holds a typed admin merge to, and this does not ask of it: a squash, and
# a base branch that requires at least one check. Here the merge method is the caller's, judged
# against the ruleset above, and the checks are block-red-merge.sh's to judge, as for every merge.
SLEEP_ENTRY="$MWR_LIB/sleep-admin-merge.mjs"
BY_SLEEP_AGAIN=" Run the same command again once that can be read or sleep mode is off, or have it approved first."
bypass_sleep(){   # bypass_sleep [again]: returns 0 when the bypass merge may be sent; every other outcome stops
  local out rc verdict="" why="" flat
  [ -n "$SLEEP_RECORD" ] \
    || bypass_refuse "this run has no HOME folder to look for sleep mode's record under, so whether sleep mode allows a merge past that review in $slug tonight is not known, and $BY_UNREAD" "$BY_SLEEP_AGAIN"
  [ -e "$SLEEP_RECORD" ] || return 0
  out="$(node --experimental-strip-types --no-warnings "$SLEEP_ENTRY" "$SLEEP_RECORD" "$slug" "$(now)000" \
    "$(sysctl -n kern.boottime 2>/dev/null)" "$(sysctl -n kern.bootsessionuuid 2>/dev/null)" 2>&1 </dev/null)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    verdict="$(printf '%s' "$out" | jq -r 'if type == "object" then .verdict // "" | tostring else "" end' 2>/dev/null)" || verdict=""
    why="$(printf '%s' "$out" | jq -r '.why // "" | tostring | gsub("[[:cntrl:]]"; " ") | .[0:400]' 2>/dev/null)" || why=""
  fi
  case "$verdict" in
    awake) return 0 ;;
    allowed)
      [ "${1:-}" = again ] || say "Sleep mode is on, and it allows a merge past an approving review in $slug tonight (adminMerge on its entry in sleep mode's lists, as settled at bedtime)."
      return 0 ;;
    refused) bypass_refuse "sleep mode is on and does not allow a merge past that review in $slug tonight (sleep mode will not ${why:-say why})" " Have it approved, or run the same command again once sleep mode is off." ;;
    unreadable) bypass_refuse "sleep mode's record on this Mac could not be read (${why:-it did not say why}), so whether it allows a merge past that review in $slug tonight is not known, and $BY_UNREAD" "$BY_SLEEP_AGAIN" ;;
  esac
  flat="${out//$'\n'/ }"
  bypass_refuse "what sleep mode allows in $slug tonight could not be asked of the scope modes mod (node exited $rc: ${flat:0:300}), and $BY_UNREAD" "$BY_SLEEP_AGAIN"
}
# ONLY ITS OWN PULL REQUEST (claude-config#3571). A ruleset that asks for an approval and lets its
# owner bypass it exists so that other people's pull requests wait for the owner's approval. Until
# this, nothing here read who opened the pull request, so the bypass was sent for whatever pull
# request the helper was run on, a teammate's or a bot's included, and the only thing keeping those
# waiting was a session not running the helper on them (L27). A pull request from anyone else never
# needs the bypass: the owner can approve it, and the plain merge then goes through.
# WHO OPENED IT is read in the read back (after), with the state, head and review it is judged
# beside. gh prints a person as {id, is_bot: false, login, name} and a bot as {is_bot: true, login:
# "app/<name>"} (measured with gh 2.89 on 2026-11-25, on two pull requests a person opened and one
# a bot opened). A bot is someone else whatever its login, and an author that is not that shape,
# with a login and a true or false is_bot, was not read: it refuses, never matches (L42).
# WHO MERGES is GitHub's own answer, `gh api user`, for the token the merge is sent with. It is a
# call of its own, made only here, because nothing the helper already holds says it: `account` is
# empty when the active account merges, the common case, and is otherwise the name gh holds for the
# account, which is what it was called when it signed in; read_back is asked as the account that
# can READ the pull request (mt_pr_view), which need not be the one that merges; and none of the
# rules, ruleset and branch reads below names the account asking.
# THE TOKEN IS TAKEN ONCE (by_tok): GitHub is asked whose it is, and the bypass merge is sent with
# that same token and no other (see the send). gh_as asks gh for a token on every call, and with no
# account named sends as whichever account is active at that moment, so a `gh auth switch` in
# another session while the checks gate is asked would otherwise merge as an account nobody
# compared with the author. With no token to take there is nobody to ask about, and it refuses
# rather than fall back to the active account as gh_as does.
# The logins are compared exactly as GitHub gave them, both being GitHub's own spelling.
by_tok=""; by_login=""
bypass_token(){ if [ -n "$account" ]; then gh auth token -u "$account"; else gh auth token; fi 2>/dev/null </dev/null; }
# GitHub's record of the account by_tok belongs to, into ut_ans, classed as ut_api_read classes.
bypass_user_read(){
  local rc
  ut_ans="$(GH_TOKEN="$by_tok" gh api user 2>&1 </dev/null)"; rc=$?
  [ "$rc" -eq 0 ] && return 0
  read_err="${ut_ans:0:300}"
  ghp_rate_limited "$read_err" && return 5
  mt_gh_read_class "$ut_ans" "$account"
}
BY_SHOWN_JQ='tostring | gsub("[[:cntrl:]]"; " ") | .[0:60]'
# bypass_author <who, as a sentence names the merging account>: 0 when the pull request was opened
# by the account by_tok belongs to, with by_login its login; 5 to look again; anything else stops.
bypass_author(){
  local who="$1" au kind opened shown rrc what
  by_tok=""; by_login=""
  au="$(printf '%s' "$after" | jq -c '.author' 2>/dev/null)" || au=""
  kind="$(printf '%s' "$after" | jq -r '.author | if type == "object" and (.login | type) == "string" and .login != "" and (.is_bot | type) == "boolean"
    then (if .is_bot then "bot" else "person" end) else "unsaid" end' 2>/dev/null)" || kind=""
  opened="$(printf '%s' "$after" | jq -r '.author.login' 2>/dev/null)" || opened=""
  shown="$(printf '%s' "$after" | jq -r ".author.login | $BY_SHOWN_JQ" 2>/dev/null)" || shown=""
  case "$kind" in
    person) ;;
    bot) bypass_refuse "#$pr was opened by someone else ($shown, a bot), so it waits for that review" ;;
    *) bypass_refuse "GitHub's answer did not say who opened #$pr (author: ${au:0:120}), so whether $who opened it is not known, and $BY_UNREAD" "$BY_AGAIN" ;;
  esac
  by_tok="$(bypass_token)" || by_tok=""
  [ -n "$by_tok" ] \
    || bypass_refuse "gh gave no token for $who, so which account the merge would be made as could not be asked of GitHub, and $BY_UNREAD" " Sign gh in again (gh auth login) and run the same command again, or have it approved first."
  what="GitHub's login for $who"
  with_retries "$what" bypass_user_read; rrc=$?
  [ "$rrc" -eq 5 ] && return 5
  [ "$rrc" -eq 0 ] || bypass_refuse "$(signin_or_unread "$what" "$rrc"), so whether it opened #$pr is not known, and $BY_UNREAD" "$BY_AGAIN"
  by_login="$(printf '%s' "$ut_ans" | jq -r 'if type == "object" and (.login | type) == "string" and .login != "" then .login else error("no login") end' 2>/dev/null)" || by_login=""
  [ -n "$by_login" ] \
    || bypass_refuse "GitHub's answer for $who named no login (${ut_ans:0:200}), so whether it opened #$pr is not known, and $BY_UNREAD" "$BY_AGAIN"
  [ "$by_login" = "$opened" ] \
    || bypass_refuse "#$pr was opened by someone else ($shown, where this merge would be made as $(jq -rn --arg l "$by_login" "\$l | $BY_SHOWN_JQ")), so it waits for that review"
  return 0
}
# Called with the plain merge refused for the base branch policy and read back open at $head (after).
# Returns 0 when the bypass merge may be sent, with by_as saying what it bypasses, by_tok the token
# to send it with and by_login whose that is; 1 when GitHub does not read the review as still to
# come, so nothing about a bypass was read; 5 to look again. Every other outcome stops.
by_as=""
bypass_judge(){
  local who b rules ids id one sets='{}' m verdict kind a1 a2 rrc said
  by_as=""; by_tok=""; by_login=""
  [ "$(printf '%s' "$after" | jq -r '.reviewDecision // ""' 2>/dev/null)" = "REVIEW_REQUIRED" ] || return 1
  who="$(who_is "$account")"
  # Whose pull request it is comes first: the read back already says who opened it, so someone
  # else's stops here, before any rule is read (L667).
  bypass_author "$who" || return 5
  b="$(jq -rn --arg b "$base" '$b | @uri')"
  bypass_read "the rules in force on $base in $slug" "repos/$slug/rules/branches/$b?per_page=100" || return 5
  rules="$(printf '%s' "$ut_ans" | jq -c "$BY_RULES_JQ" 2>/dev/null)" \
    || bypass_refuse "GitHub's answer for the rules in force on $base was not a list of rules this can read (${ut_ans:0:200}), and $BY_UNREAD" "$BY_AGAIN"
  # One page holds 100, so a full page may be a list cut short.
  [ "$(printf '%s' "$rules" | jq 'length')" -lt 100 ] \
    || bypass_refuse "GitHub listed 100 rules or more in force on $base, one page of them and so possibly cut short, and $BY_UNREAD"
  ids="$(printf '%s' "$rules" | jq -r '[.[].ruleset_id] | unique | .[]')"
  for id in $ids; do
    bypass_read "ruleset $id of $slug" "repos/$slug/rulesets/$id" || return 5
    one="$(printf '%s' "$ut_ans" | jq -c --arg id "$id" 'if type == "object" and (.id | tostring) == $id
      then {name: ((.name // "" | tostring | gsub("[[:cntrl:]]"; " ") | .[0:80]) | if . == "" then $id else . end), can: (.current_user_can_bypass // "" | tostring | .[0:40])}
      else error("not that ruleset") end' 2>/dev/null)" \
      || bypass_refuse "GitHub's answer for ruleset $id of $slug was not that ruleset (${ut_ans:0:200}), so whether $who may bypass it is not known, and $BY_UNREAD" "$BY_AGAIN"
    sets="$(printf '%s' "$sets" | jq -c --arg id "$id" --argjson one "$one" '.[$id] = $one')"
  done
  m="${method#--}"; case "$m" in -s) m=squash ;; -m) m=merge ;; -r) m=rebase ;; esac
  verdict="$(jq -rn --argjson rules "$rules" --argjson sets "$sets" --arg method "$m" "$BY_VERDICT_JQ" 2>/dev/null)" || verdict=""
  IFS=$'\t' read -r kind a1 a2 <<<"$verdict"
  case "$kind" in
    ok) ;;
    queue) bypass_refuse "$base has a merge queue, which a bypass merge would jump" ;;
    unsaid) bypass_refuse "GitHub did not say whether $who may bypass the ruleset \"$a1\" (current_user_can_bypass: $a2), and $BY_UNREAD" ;;
    unasked) bypass_refuse "no ruleset in force on $base asks for that review, so nothing GitHub answered says $who may bypass it" ;;
    never) bypass_refuse "$who may not bypass the ruleset \"$a1\" that requires it (GitHub answers current_user_can_bypass: $a2)" ;;
    threads) bypass_refuse "the ruleset \"$a1\" also requires every review conversation resolved, which a bypass merge would skip unjudged" ;;
    method) bypass_refuse "the ruleset \"$a1\" does not allow merging by $(method_name "$m"), which a bypass merge would skip" ;;
    also) bypass_refuse "the ruleset \"$a1\", which $who may bypass, also holds a $a2 rule that a bypass merge would skip unjudged" ;;
    *) bypass_refuse "the rules in force on $base could not be judged (${verdict:0:200}), and $BY_UNREAD" ;;
  esac
  said="whether $base also has classic branch protection could not be read"
  bypass_read "branch $base of $slug" "repos/$slug/branches/$b" || return 5
  case "$(printf '%s' "$ut_ans" | jq -r 'if type == "object" and (.protection | type) == "object" and (.protection.enabled | type) == "boolean" then .protection.enabled else "unsaid" end' 2>/dev/null)" in
    false) ;;
    true)
      ut_q="repos/$slug/branches/$b/protection"
      with_retries "the classic protection of $base in $slug" ut_api_read; rrc=$?
      [ "$rrc" -eq 5 ] && return 5
      [ "$rrc" -ne 0 ] || bypass_refuse "$base also has classic branch protection, which a bypass merge can skip and no ruleset answers for"
      # GitHub's own words for a branch with none, shown only to an account that administers the
      # repository; any other account is answered a bare Not Found, which says nothing either way.
      case "$rrc:$ut_ans" in
        1:*"Branch not protected"*) ;;
        *) bypass_refuse "$said: $(signin_or_unread "its classic protection" "$rrc"), which GitHub shows only to an account that administers $slug, and $BY_UNREAD" ;;
      esac ;;
    *) bypass_refuse "$said (GitHub's answer for the branch did not say: ${ut_ans:0:200}), and $BY_UNREAD" "$BY_AGAIN" ;;
  esac
  # Sleep mode, which stops unless this Mac is awake or tonight's lists allow an admin merge in this
  # repository. Asked here so a night that refuses stops before the checks gate is asked, and asked
  # again just before the merge is sent (see bypass_sleep).
  bypass_sleep
  by_as="as a bypass of the approving review $a1"
  say "GitHub refused the merge of #$pr at ${head:0:7} for $base's branch policy, and the only thing it lacks is the approving review $a1, which $who may bypass (current_user_can_bypass: $a2). #$pr was opened by $(jq -rn --arg l "$by_login" "\$l | $BY_SHOWN_JQ"), the account this merge is made as."
  return 0
}
# WHAT A MERGE COMMAND LEFT, judged once for the plain merge and for the bypass merge
# (claude-config#3534), so neither is handled by a copy of the other's judgement. It reads merge_out
# and merge_rc, what gh printed and exited with, and judges by the state the command left, never by
# those: gh can fail after the merge has landed. Merged finishes the run. It returns 0 when the loop
# should go round again, where the read at its top and every gate judge afresh: the pull request
# could not be read back, the head moved, GitHub refused for its rate limit, or GitHub failed to run
# the merge and a try is left. It returns 1 when the pull request is still open at this head and
# none of those explains it, which is the caller's to name.
merge_settle(){
  local rrc note
  with_retries "#$pr back after the merge" read_back; rrc=$?
  if [ "$rrc" -ne 0 ]; then
    # Unreadable is not "the head moved": say what is known and look again, where the read at the
    # top of the loop either finds it merged or stops naming GitHub's error.
    say "After the merge command (gh exited $merge_rc: ${merge_out:0:200}), $(signin_or_unread "#$pr back" "$rrc"); looking again."
    return 0
  fi
  if [ "$(printf '%s' "$after" | jq -r '.state // ""')" = "MERGED" ]; then
    tm_merged=1
    ahead_record_merge "$after"
    note=""; [ "$merge_rc" -ne 0 ] && note=" (gh exited $merge_rc after merging: ${merge_out:0:200})"
    finish_branch "Merged #$pr in $slug at ${head:0:7}${by_as:+ $by_as}$note"
  fi
  if [ "$(printf '%s' "$after" | jq -r '.headRefOid // ""')" != "$head" ]; then
    say "The head moved while it was being merged (GitHub refused the pin on ${head:0:7}); judging the new head."
    return 0
  fi
  # Refused for the rate limit, which merges nothing: paused, and judged again at a later look
  # (claude-config#1482).
  if ghp_rate_limited "$merge_out"; then rate_pause "the merge of #$pr" "$merge_out"; return 0; fi
  # GitHub failing to run the merge (claude-config#2289): read back above as still open at this head,
  # so nothing merged. It goes round again after MERGE_WAIT, where every gate is asked again and the
  # merge is pinned to whatever head they allow, so only a head the gates allowed is ever merged.
  if mt_gh_went_wrong "$merge_out"; then
    [ "$wrong_head" = "$head" ] || { wrong_head="$head"; wrong_tries=0; }
    wrong_tries=$((wrong_tries + 1))
    wrong_said="GitHub answered the merge of #$pr at ${head:0:7} with Something went wrong"
    if [ "$wrong_tries" -lt "$MERGE_TRIES" ]; then
      say "$wrong_said (try $wrong_tries of $MERGE_TRIES: ${merge_out:0:300}), and reading it back shows it still open at that head, so nothing merged. Asking every gate again and trying the merge, pinned to the head they allow, in $(span "$MERGE_WAIT")."
      last_status="waiting to try the merge of #$pr again"; rest "$MERGE_WAIT"; last_status=""
      return 0
    fi
    stop 1 "Stopped: $wrong_said $MERGE_TRIES times, $(span "$MERGE_WAIT") apart, and reading it back shows it still open at that head, so nothing merged: ${merge_out:0:500}. That is GitHub failing to run the merge, not a gate refusing it: run the same command again in a few minutes."
  fi
  return 1
}

# THE BRANCH IS DELETED HERE, NEVER BY gh (claude-config#1337). On 2026-10-19 this merged
# bidspoke#2478 with --delete-branch passed through to gh pr merge, which deleted the
# branch the moment the merge landed. GitHub closed #2482, which was based on that branch (a branch
# deleted through the API does not move the pull requests based on it, as one deleted in the web
# page does), and a closed pull request's base can never be changed, so it was opened again as a
# new one, losing its review thread and a CI round. So gh merges without deleting anything, and only
# once the merge is read back MERGED does finish_branch move every open pull request based on the
# branch onto the merged one's base and then delete it. Nothing moves BEFORE the merge: a stacked
# pull request moved onto main while its parent is still open shows the parent's commits as its own,
# and the merge can still be refused. Every step is judged by the state it leaves, and any doubt
# leaves the branch where it is, which costs a stray branch, where deleting wrongly costs a closed
# pull request that cannot be reopened onto anything (L5). That is stop 4, and running the same
# command again finishes the job: the read at the top finds the merge done and comes back here,
# where only what is still based on the branch is moved. Only the branch on GitHub is deleted;
# gh's --delete-branch also deleted the local one and switched the checkout, which from a worktree
# failed after the merge had landed, and touched a checkout another session may be standing in.
# The repository it reads is ref_repo, set by the caller: this one for finish_branch, the fork for a
# fork's pull request in head_is_tip (a reader takes no arguments, see with_retries).
ref_repo=""
read_ref(){   # sets ref_tip, or ref_gone when the branch is not there
  local out rc
  ref_tip=""; ref_gone=""
  out="$(gh_as api "repos/${ref_repo:-$slug}/git/ref/heads/$branch" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    ref_tip="$(printf '%s' "$out" | jq -r '.object.sha // ""' 2>/dev/null)"
    [ -n "$ref_tip" ] && return 0
    read_err="${out:0:300}"; return 1
  fi
  # GitHub answers 404 for what the account cannot see as well as for what is not there, so a 404
  # reads as deleted only when the base branch, asked the same way, can be seen.
  case "$out" in *"HTTP 404"*)
    if gh_as api "repos/${ref_repo:-$slug}/git/ref/heads/$base" >/dev/null 2>&1; then ref_gone=1; return 0; fi
    read_err="GitHub answered 404 for $branch and could not show $base either, so a deleted branch cannot be told from one it will not show"
    return 1 ;;
  esac
  read_err="${out:0:300}, exit $rc"
  ghp_rate_limited "$out" && return 5
  mt_gh_read_class "$out" "$account"
}
# The open pull requests based on the branch, one number a line in stacked. An answer that is not a
# list is a failed read, never an empty one: "could not list" must not read as "nothing stacked".
# Read through lib/stacked-prs.sh, the one reading stacked-branch-delete-gate.sh refuses a typed
# delete with too (claude-config#1723), so the two cannot disagree about what is stacked.
read_stacked(){
  local out rc
  stacked=""
  if sp_read_stacked gh_as "$slug" "$branch"; then stacked="$SP_STACKED"; return 0; fi
  out="$SP_OUT"; rc="$SP_RC"
  read_err="${out:0:300}, exit $rc"
  [ "$rc" -ne 0 ] && ghp_rate_limited "$out" && return 5
  [ "$rc" -ne 0 ] || return 1
  mt_gh_read_class "$out" "$account"
}
# Moves one pull request onto the merged one's base. A write, so never asked again here; prints
# GitHub's answer when the base it reports is not the one asked for.
retarget(){   # $1 = pull request number
  local out rc
  out="$(gh_as api -X PATCH "repos/$slug/pulls/$1" -f "base=$base" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] && [ "$(printf '%s' "$out" | jq -r '.base.ref // ""' 2>/dev/null)" = "$base" ] && return 0
  printf '%s, exit %s' "${out:0:300}" "$rc"
  return 1
}
# Moves one pull request stacked on the merged branch. GitHub often moves it onto the base itself
# between the list and this move, and then answers the move "A pull request already exists for
# base branch ..." (claude-config#2431: #2419 and #2405 on 2026-11-07, each leaving the branch for a
# second run). That answer is judged by the state it leaves: the pull request's base is read again,
# and one already on the merged one's base returns 2, moved by GitHub. A base that cannot be read,
# or names anything else, is the refusal GitHub's first answer was.
move_stacked(){   # $1 = pull request number; 0 moved here, 2 already moved, 1 refused
  local why now
  why="$(retarget "$1")" && return 0
  case "$why" in
    *"A pull request already exists"*)
      if now="$(gh_as api "repos/$slug/pulls/$1" 2>/dev/null)" \
        && [ "$(printf '%s' "$now" | jq -r '.base.ref // ""' 2>/dev/null)" = "$base" ]; then
        return 2
      fi ;;
  esac
  printf '%s' "$why"
  return 1
}
# A PULL REQUEST STACKED ON A BRANCH THAT HAS NOT MERGED WAITS FOR IT (claude-config#3118). This
# merged into whatever base a pull request had, so on 2026-11-16 six queued pull requests based on
# other feature branches reached their turn before their bases had merged, and each would have been
# squash merged into its base branch, not main: its change would then reach main only inside the
# base's squash, and its Closes lines never fire, because GitHub closes issues only from the default
# branch. They were stopped by hand. So at each look, a pull request whose base is not the
# repository's default branch (repo_default, as GitHub names it in the permission read, never
# assumed to be main) waits for the pull request of its base branch, and takes no place in line
# meanwhile: it holds nothing another run waits on, and leaves one of the session's looks free
# whenever a run on this Mac holds the turn (take_a_look). When the base merges, the run that merged
# it moves this pull request onto its base (move_stacked), or GitHub does on deleting the branch, and
# the next look finds it on the default branch and joins the line as any run does. Waiting rather
# than refusing, because a stacked pull request queued early then merges in order with nobody
# requeueing it. The wait grows as the wait on checks does, through the injected sleep, and is
# bounded by the time in line (budget_left, MWR_LINE_SECONDS). A base that nothing will merge stops
# it, exit 1, naming the base pull request: no pull request for the base branch, one closed without
# merging, or one merged while this pull request stayed on its branch for longer than GitHub's lag
# (MWR_HEAD_LAG_SECONDS, the same allowance a head lagging its branch gets).
base_pr=""; base_pr_state=""; stacked_since=""; stacked_merged_at=""; stacked_on=""
# The pull request whose head is $base: an open one first, else a merged one, else a closed one,
# wherever GitHub lists them. Sets base_pr and base_pr_state, both empty when there is none.
BASE_PR_JQ='if type == "array" then
  ((map(select(.state == "OPEN")) + map(select(.state == "MERGED")) + map(select(.state == "CLOSED")))[0] // {})
  | "\(.number // "") \(.state // "")" else error("not a list") end'
read_base_pr(){
  local out rc pick
  base_pr=""; base_pr_state=""
  out="$(gh_as pr list --repo "$slug" --head "$base" --state all --limit 20 --json number,state 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && pick="$(printf '%s' "$out" | jq -r "$BASE_PR_JQ" 2>/dev/null)"; then
    base_pr="${pick%% *}"; base_pr_state="${pick#* }"
    return 0
  fi
  read_err="${out:0:300}, exit $rc"
  [ "$rc" -ne 0 ] && ghp_rate_limited "$out" && return 5
  [ "$rc" -ne 0 ] || return 1
  mt_gh_read_class "$out" "$account"
}
# A place in line this run took while it was based on the default branch is given up when its base
# turns out to be another branch, so it holds nobody up while it waits.
leave_line_for_base(){
  [ -n "$TURN_TICKET" ] || return 0
  turn_lost "$(now)"
  turn_leave
  turn_state=""; turn_waited_from=""
  say "#$pr is now based on $base, not $repo_default, so it gives up its place in line to merge in $slug while it waits for $base to merge."
}
# Waits one look for the base, or stops. Always returns, for the caller to look again.
wait_for_base(){
  local t how rrc
  t="$(now)"
  leave_line_for_base
  with_retries "the pull request for #$pr's base branch $base" read_base_pr; rrc=$?
  [ "$rrc" -eq 5 ] && return 0
  [ "$rrc" -eq 0 ] || stop 1 "Stopped: $(signin_or_unread "the pull request for #$pr's base branch $base in $slug" "$rrc"). Nothing was merged."
  how="set its base to $repo_default (gh pr edit $pr --repo $slug --base $repo_default), then run the same command again."
  [ -n "$stacked_since" ] || stacked_since="$t"
  stacked_on="#$base_pr ($base)"
  case "$base_pr_state" in
    OPEN)
      stacked_merged_at=""
      out_of_time "is based on $base, waiting for #$base_pr to merge into $repo_default"
      wait_a_look "stacked:$base:$base_pr" "Head ${head:0:7}: based on $base, not $repo_default, so merging it now would merge it into $base. Waiting for #$base_pr ($base) to merge, after which #$pr is moved onto $repo_default and goes on; it takes no place in line to merge in $slug meanwhile." grows ;;
    MERGED)
      [ -n "$stacked_merged_at" ] || stacked_merged_at="$t"
      if [ $(( t - stacked_merged_at )) -ge "$LAG_WAIT" ]; then
        stop 1 "Stopped: #$pr is still based on $base $(mins "$LAG_WAIT") after #$base_pr, the pull request for $base, merged, so merging it would merge it into a branch that has already merged and its Closes lines would never close anything. Nothing was merged; $how"
      fi
      out_of_time "is based on $base, whose pull request #$base_pr has merged, waiting to be moved onto $repo_default"
      wait_a_look "stacked-merged:$base:$base_pr" "Head ${head:0:7}: #$base_pr ($base) has merged and #$pr is still based on $base; waiting up to $(mins "$LAG_WAIT") for it to be moved onto $repo_default." ;;
    CLOSED)
      stop 1 "Stopped: #$pr is based on $base, not $repo_default, and #$base_pr, the pull request for $base, was closed without merging, so nothing will move #$pr onto $repo_default. Nothing was merged; reopen and merge #$base_pr first, or $how" ;;
    *)
      stop 1 "Stopped: #$pr is based on $base, not $repo_default, and no pull request merges $base, so nothing will move #$pr onto $repo_default. Nothing was merged; $how" ;;
  esac
  return 0
}
# THE MERGED BRANCH'S AGENT WORKTREE GOES AT THE MERGE (claude-config#1521). On 2026-10-22 this
# repository held 66 agent worktrees, about 2.5 GB, 63 of them for merged pull requests: the sweep
# (check-stale-worktrees.sh, started by stale-worktree-nudge.sh) ran only at a session's first
# prompt, and one coordinator session dispatched over 60 builders in three days without another
# session starting. So once the merge has landed, the worktree under <repo>/.claude/worktrees/ whose
# branch is the one just merged is handed to check-stale-worktrees.sh --just-merged, which applies
# every one of its own rules to that one worktree (merged holding every commit, nothing uncommitted
# or untracked, no running process in it, no live agent's lock, the progress marker) except the six
# hour recency, which a worktree merged a moment ago can never pass. The rules are the check's,
# never a copy here (L370), and its branch is never deleted. What this adds is the one fact only the
# caller has: the folder it was run from. An agent merging from inside its own worktree keeps it,
# because removing it would take the floor from under the session still standing in it; the sweep
# takes it later. Nothing here can change the exit: the merge has landed, and a worktree that could
# not be judged or removed is said and left for the sweep.
# Named from the environment only under the test marker, as every script this runs is (see mwr_script).
WT_CHECK="$(mwr_script "${MWR_WORKTREE_CHECK:-}" "$MWR_HOOKS/check-stale-worktrees.sh")"
tidy_worktree(){
  local all line cur="" main="" wt="" real out rc tok="" said_any=""
  [ -n "${branch:-}" ] || return 0
  all="$(git -C "$top" worktree list --porcelain 2>/dev/null)" || return 0
  # The first worktree git lists is the main checkout, whose .claude/worktrees holds the agents'.
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) cur="${line#worktree }"; [ -n "$main" ] || main="$cur" ;;
      "branch refs/heads/$branch") case "$cur" in "$main/.claude/worktrees/"*) wt="$cur" ;; esac ;;
    esac
  done <<<"$all"
  [ -n "$wt" ] || return 0
  real="$(cd "$wt" 2>/dev/null && pwd -P)" || real="$wt"
  case "$caller_dir/" in
    "$real/"*|"$wt/"*)
      say "Kept the agent worktree $wt: it is the folder this merge was run from, so removing it would take the floor from under the session that ran it. The stale worktree sweep removes it once nothing is working in it."
      return 0 ;;
  esac
  if [ ! -f "$WT_CHECK" ]; then
    say "Kept the agent worktree $wt: $WT_CHECK, which judges whether it can go, is missing."
    return 0
  fi
  # The same account the merge used, so the merged list is read as the merge was.
  [ -z "$account" ] || tok="$(gh auth token -u "$account" 2>/dev/null)" || tok=""
  if [ -n "$tok" ]; then
    out="$(cd "$main" && GH_TOKEN="$tok" bash "$WT_CHECK" --remove --just-merged "$wt" "$main" 2>&1)"; rc=$?
  else
    out="$(cd "$main" && bash "$WT_CHECK" --remove --just-merged "$wt" "$main" 2>&1)"; rc=$?
  fi
  case "$rc" in
    0|1)
      while IFS= read -r line; do
        case "$line" in "  "*) say "Agent worktree: ${line#  }"; said_any=1 ;; esac
      done <<<"$out"
      [ -n "$said_any" ] || say "Kept the agent worktree $wt: check-stale-worktrees.sh said nothing about it (exit $rc)." ;;
    2) say "Kept the agent worktree $wt: whether it can go could not be judged ($(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)). The stale worktree sweep looks at it again." ;;
    *) say "Kept the agent worktree $wt: check-stale-worktrees.sh broke (exit $rc, which it never returns on purpose: $(printf '%s' "$out" | tail -n 3 | tr '\n' ' ' | cut -c1-300))." ;;
  esac
  return 0
}

finish_branch(){   # $1 = the sentence saying it merged; always stops
  local said="$1" left n why mrc moved="" already="" failed="" del rrc
  merged_now=1
  # Merged: the turn is passed on now, not after the branch and worktree are tidied (#1515).
  turn_leave
  [ -n "$want_delete" ] || stop 0 "$said."
  if [ "$(printf '%s' "$view" | jq -r '.isCrossRepository // false')" = "true" ]; then
    stop 0 "$said. Its branch $branch is in a fork, not in $slug, so no branch was deleted."
  fi
  left="$said, but branch $branch was left in place"
  [ -n "$branch" ] || stop 4 "$said, but GitHub did not name its branch, so no branch was deleted."
  ref_repo="$slug"
  with_retries "branch $branch" read_ref; rrc=$?
  [ "$rrc" -eq 0 ] || stop 4 "$left: $(signin_or_unread "it from GitHub" "$rrc"). Delete it by hand, or run the same command again to finish."
  [ -z "$ref_gone" ] || stop 0 "$said. Its branch $branch was already deleted."
  [ "$ref_tip" = "$head" ] || stop 4 "$left: it now points at ${ref_tip:0:7}, not the merged head ${head:0:7}, so it holds commits the merge did not."
  with_retries "the pull requests based on $branch" read_stacked; rrc=$?
  [ "$rrc" -eq 0 ] || stop 4 "$left: $(signin_or_unread "the open pull requests based on it" "$rrc" list), and deleting it would close every one. Run the same command again to finish."
  for n in $stacked; do
    case "$n" in ''|*[!0-9]*) stop 4 "$left: GitHub listed '$n' among the pull requests based on it, which is not a number." ;; esac
    why="$(move_stacked "$n")"; mrc=$?
    case "$mrc" in
      0) moved="$moved #$n" ;;
      2) already="$already #$n" ;;
      *) failed="$failed #$n ($why)" ;;
    esac
  done
  [ -z "$moved" ] || say "Moved the pull request(s) based on $branch onto $base:$moved."
  [ -z "$already" ] || say "GitHub had already moved$already onto $base itself."
  [ -z "$failed" ] || stop 4 "$left: GitHub would not move$failed onto $base, and deleting the branch would close them.${moved:+ Already moved:$moved.} Move them by hand, or run the same command again to finish."
  # Judged by the state left, never by the answers: a pull request still based on the branch now
  # (one GitHub said yes about, or one opened meanwhile) would be closed by the delete.
  with_retries "the pull requests based on $branch" read_stacked; rrc=$?
  [ "$rrc" -eq 0 ] || stop 4 "$left: $(signin_or_unread "the open pull requests based on it after moving them" "$rrc" list). Run the same command again to finish."
  if [ -n "$stacked" ]; then
    stop 4 "$left: $(printf '#%s ' $stacked)still based on it after the move, and deleting it would close them. Run the same command again to finish."
  fi
  if ! del="$(gh_as api -X DELETE "repos/$slug/git/refs/heads/$branch" 2>&1)"; then
    with_retries "branch $branch" read_ref
    [ -n "$ref_gone" ] || stop 4 "$left: GitHub refused to delete it (${del:0:300}). Delete it by hand, or run the same command again to finish."
  fi
  stop 0 "$said. Deleted its branch $branch${moved:+, after moving$moved onto $base}."
}

record_asked=""; polls=0; updates=0; head_seen=""; head_since=0; started_for=""; last_status=""; last_said=0
tip_seen=""; tip_moved_at=""
# The last update this run made (claude-config#1500): the head it was made to, when, and whether a
# compare has answered since. See head_is_tip and not_caught_up.
updated_from=""; updated_at=0; catching_up=""
# WHICH CLOCK BOUNDS A WAIT (claude-config#1604). The deadline used to run from the helper's start,
# and the turn was taken whatever was left of it. On 2026-10-23 about 20 helpers queued in one
# repository: each spent most of its three hours in line, took the turn, updated its pull request
# onto main (restarting checks of 10 to 20 minutes) and ran out with them still running, exit 3,
# nothing merged. Three turns in a row went that way, and nothing of that session's merged for about
# three hours. So the deadline, MWR_DEADLINE_SECONDS, now counts from the moment this run first took
# the turn (taken_at), and the time before it, in line or before the first look took a place, has a
# budget of its own, MWR_LINE_SECONDS. That budget and the deadline added together are what
# is-it-live's window is held to (test-merge-when-ready-turn.sh); since #1697 the line budget restarts
# whenever the line moves, and since #2351 nothing else ends a moving line (below). A run passed over and back in line
# keeps the deadline it has not yet held, which no longer runs while it waits (#1975, below).
# A run that could take no turn at all goes on as before #1515, on its deadline from its start.
#
# THE LINE BUDGET FOLLOWS THE LINE (claude-config#1697). A fixed three hours in line ran out on
# 2026-10-24 with Slate's line of about 15 pull requests still moving at about 20 minutes a merge:
# #4148, #4164 and #4177 each stopped, exit 3, nothing merged, and were queued again by hand at the
# back, each restart costing polls of its own. So MWR_LINE_SECONDS now counts only time in which
# nothing ahead advanced: the line moves when the turn passes to another ticket or one ahead of this
# run leaves (line_note), and each move starts the budget again, so a run keeps its place while the
# line moves and stops only once it has stood still that long, which is a holder stuck past the
# point a waiter passes it over (MWR_TURN_HOLD_SECONDS, one hour) or the queue itself not working.
# #1697 also put a nine hour ceiling on the whole wait, which #2351 removed (below).
#
# ONE RULE FOR A RUN WAITING IN LINE, HOWEVER OFTEN IT HAS HELD THE TURN (claude-config#1975). On
# 2026-10-30 #1962 took the turn, held it the hour a waiter allows, was passed over and joined the
# line again, and stopped at 181m saying in the same second that it kept its place because the line
# still moved and that it was out of time at the end of its 180m deadline from taking the turn. The
# deadline went on counting through its wait in line, so the line rule, which is what decides for a
# run in line, never got to. Now the deadline counts only time this run holds the turn (dl_used for
# the holds that are over, dl_from for the one under way), and every wait in line, the first or one
# after being passed over, is decided by the line rule alone, its time in line being the run's time
# less the time it held the turn. A run passed over takes the turn back with the deadline it has not
# held, so it is weighed (turn_weigh) on that and not on the time it waited. Time holding the turn is
# still at most the deadline.
#
# A LINE THAT KEEPS MOVING NEVER ENDS A RUN (claude-config#2351). The nine hour ceiling #1697 put on
# the whole wait counted from the run's start, so it ended runs a healthy line was still carrying
# forward: on 2026-11-06 it ended 11 of them 1 to 3 places from the front, the p0 #2319 among them,
# and each ran again at the back behind about 20 others, so the pull requests that had waited longest
# merged last. The reason given for it, a line moving for ever without reaching this run, cannot happen
# within one wait: numbers only grow (lib/merge-turn.sh), so only a run started with --first joins
# ahead of a ticket (claude-config#2474), and the line can move only as many times as there were
# tickets ahead when it joined plus those a person sent to the front since. The waits themselves are
# bounded too, since a run is passed over only after holding the turn MWR_TURN_HOLD_SECONDS, which
# the deadline counts. So the ceiling is gone, and the line standing still for MWR_LINE_SECONDS is
# what ends a wait. The count of looks follows the same rule (L704): the looks taken in line up to
# each move, or up to taking the turn, are spared (polls_spared), so the looks it counts against
# MWR_MAX_POLLS are those of the stretch the line stood still plus those it held the turn for. The
# cost is that a run behind a very long moving line has no fixed longest, which is-it-live's window
# (WAIT_MS, 24 hours) cannot cover past about 24 pull requests each holding the turn its full hour, so
# past it is-it-live asks whether this run still holds a place in line (lib/merge-in-line.sh, #2403).
taken_at=""; dl_used=0; dl_from=""
line_from="$t0"; line_seen_ticket=""; line_seen_ahead=0; line_moved_at=""; line_long_said=""
line_polls_from=0; polls_spared=0
# Looks up to now in line are spared from MWR_MAX_POLLS: the line moved, or reached this run.
line_spare(){ polls_spared=$(( polls_spared + polls - line_polls_from )); line_polls_from="$polls"; }
# The looks it counts against MWR_MAX_POLLS, and how they are said.
polls_counted(){ printf '%s' $(( polls - polls_spared )); }
polls_said(){
  if [ "$polls_spared" -gt 0 ]; then printf '%s look(s), %s of them counted (the rest were in a line that moved)' "$polls" "$(polls_counted)"
  else printf '%s look(s)' "$polls"; fi
}
# The turn this run held has gone (passed over, or no longer its): the deadline stops counting, and
# its new wait in line starts the still budget afresh, from the moment it joined the line again.
turn_lost(){   # $1 = now
  [ -n "$dl_from" ] || return 0
  dl_used=$(( dl_used + $1 - dl_from )); dl_from=""
  line_from="$1"; line_moved_at=""; line_seen_ticket=""; line_seen_ahead=0; line_polls_from="$polls"
}
budget_left(){   # sets BUDGET_LEFT (seconds) and BUDGET_SAID (which budget, in words)
  local t; t="$(now)"
  if [ -n "$dl_from" ]; then
    BUDGET_LEFT=$(( DEADLINE - dl_used - (t - dl_from) )); BUDGET_SAID="its $(span "$DEADLINE") deadline from taking the turn"
    [ "$dl_used" -eq 0 ] || BUDGET_SAID="$BUDGET_SAID, counted only while it held the turn"
  elif [ "$turn_state" = off ]; then
    BUDGET_LEFT=$(( DEADLINE - (t - t0) )); BUDGET_SAID="its $(span "$DEADLINE") deadline"
  else
    # In line only the line standing still counts (claude-config#2351: no ceiling while it moves).
    BUDGET_LEFT=$(( LINE - (t - ${line_moved_at:-$line_from}) ))
    if [ -n "$line_seen_ticket" ]; then
      BUDGET_SAID="its $(span "$LINE") in line with the line standing still: nothing ahead of it in line has moved for $(span "$LINE") (MWR_LINE_SECONDS), so the holder is stuck or the line is not working"
    else
      BUDGET_SAID="its $(span "$LINE") before taking a place in line for a turn (MWR_LINE_SECONDS)"
    fi
  fi
}
# Whether the line moved since the last look (claude-config#1697): the turn passed to another ticket,
# or a ticket ahead of this run left. Returns 0 when it moved, and starts the still budget again, and
# spares the looks it took in line until then from MWR_MAX_POLLS (claude-config#2351). Judged by the
# queue's own turn_line_moved, the one answer the full suite slot's wait uses too
# (claude-config#2835). Not turn_moved below, which is this helper's look between sleeps.
line_note(){   # $1 = now
  local moved=1
  if turn_line_moved "$line_seen_ticket" "$line_seen_ahead"; then
    line_moved_at="$1"; moved=0; line_spare
  fi
  line_seen_ticket="${TURN_HEAD_TICKET:-?}"; line_seen_ahead="$TURN_AHEAD"
  return "$moved"
}
# Said once, when the wait in line passes MWR_LINE_SECONDS with the line still moving, so a run that
# keeps its place says why rather than reading like one that should have stopped. Its time in line is
# the run's time less the time it held the turn (claude-config#1975).
line_long_note(){
  local t; t="$(now)"
  [ -z "$line_long_said" ] && [ $(( t - t0 - dl_used )) -ge "$LINE" ] && [ "${line_moved_at:-$line_from}" -gt "$line_from" ] && [ $(( t - line_moved_at )) -lt "$LINE" ] || return 0
  line_long_said=1
  say "#$pr has waited over $(span "$LINE") in line, but the line is still moving (it last moved $(dur $(( t - line_moved_at ))) ago), so it keeps its place: it stops only once nothing ahead of it has moved for $(span "$LINE") (MWR_LINE_SECONDS)."
}
# Out of time while waiting on something: the same stop wherever the wait is.
out_of_time(){   # $1 = what it was still waiting for
  budget_left
  if [ "$BUDGET_LEFT" -le 0 ]; then
    stop 3 "Out of time: #$pr at ${head:0:7} $1 after $polls look(s), at the end of $BUDGET_SAID. Nothing was merged; run the same command again to resume."
  fi
  if [ "$(polls_counted)" -ge "$MAX_POLLS" ]; then
    stop 3 "Out of time: #$pr at ${head:0:7} $1 after $(polls_said), the most it makes (MWR_MAX_POLLS). Nothing was merged; run the same command again to resume."
  fi
}
# An update GitHub has not shown, other than as a branch ahead of its pull request, which
# head_is_tip handles: the pull request and its branch both still at the head the update was made to
# and still behind, or a compare GitHub answers 404 for just after it (claude-config#1500; PET #1885
# stopped on such a 404). Waited on and never answered with another update, for the same four minutes
# head_is_tip allows a lag in all (two before the base is set again and two after), timed from the
# update; then a plain stop.
not_caught_up(){   # $1 = what GitHub shows
  local bound=$(( 2 * LAG_WAIT ))
  if [ $(( $(now) - updated_at )) -ge "$bound" ]; then
    stop 1 "Stopped: #$pr has not caught up with its branch $(mins "$bound") after it was updated with $base: $1. Nothing was merged; GitHub has not shown the update yet, so wait a while, then run the same command again."
  fi
  out_of_time "has not caught up with its branch since it was updated ($1)"
  wait_a_look "caught-up:$updated_from" "Head ${head:0:7}: #$pr has not caught up with its branch since it was updated: $1; waiting up to $(mins "$bound") from the update for GitHub to catch up, without updating again."
}
# THE HEARTBEAT (claude-config#1476). On PET #1857 this updated the branch and then said nothing for
# long enough that the agent watching it stopped it: the line repeated only every five minutes, and
# said nothing a stuck run would not also say. So a wait's line is said when it changes, and while it
# does not, every HEARTBEAT seconds again with how long this wait has lasted, so a log with nothing new
# for well past that (a look, with a read asked again, takes about a minute at most) means the
# helper is not running. A wait is what $1 names (a head's checks and
# review, a lag, main settling, an update GitHub has not shown), so a count of checks changing within
# it does not restart its clock. Two minutes is two looks at the default pace: a setting, not a
# measurement, on the injected clock (L524), and checked at each look, so it falls on the first look
# at or after it.
#
# THE WAIT GROWS (claude-config#1482): with $3 "grows" (the wait on a head's checks and review, the
# one that runs for many minutes), a look whose line is the last one's doubles the wait, up to
# POLL_MAX, through lib/gh-poll.sh's ghp_next_interval, and a changed line starts it at POLL again.
# With $3 a number of seconds, the wait is that long (the wait for the turn, until its next look at
# GitHub is due, claude-config#2715). The other waits end at times of their own and keep POLL. A wait longer than the heartbeat is said again inside
# it (nap), so the log is never quiet for longer than the heartbeat whatever the wait.
wait_key=""; wait_since=0
#
# $4, when given, is said with the line but is not part of it: a figure that grows at every look
# (how long the turn's holder has held it, claude-config#1515) would otherwise make every look a
# change, and the line would be said every look instead of on the heartbeat.
#
# $5, when given, is a check run between the sleeps of the wait at the base pace, which reads no
# GitHub, and ends the wait early when it returns 0 (claude-config#1697): the wait for the
# repository's turn runs until its next look at GitHub is due, MWR_LINE_LOOK_SECONDS apart
# (claude-config#2715), but the turn itself is read locally every POLL, so a turn passing mid wait
# is taken at once, as before.
wait_a_look(){   # $1 = what is being waited on, $2 = the status line, $3 = grows, or the seconds to wait, $4 = what grows with the line, $5 = a local check that ends the wait
  local t pause="$POLL"; t="$(now)"
  if [ "$1" != "$wait_key" ]; then wait_key="$1"; wait_since="$t"; fi
  if [ "$2" != "$last_status" ]; then
    say "$2${4:-}"; last_status="$2"; last_said="$t"; interval="$POLL"
  else
    [ "${3:-}" = grows ] && interval="$(ghp_next_interval "$interval" "$POLL" "$POLL_MAX" 0)"
    if [ $(( t - last_said )) -ge "$HEARTBEAT" ]; then
      say "$2${4:-} Still waiting, for $(dur $(( t - wait_since ))) so far."; last_said="$t"
    fi
  fi
  case "${3:-}" in
    grows) pause="$interval" ;;
    ''|*[!0-9]*) ;;
    *) pause="$3" ;;
  esac
  nap "$pause" "$2 Still waiting" "${5:-}"
}
# Sleep the wait it is given through the injected sleep, in one call when it is no longer than the heartbeat,
# and otherwise a heartbeat at a time, saying $2 with how long this wait has lasted and when the next
# look is, so a long wait (a grown one, or a rate limit's pause) still says it is alive. With a check
# ($3, see wait_a_look) it sleeps at most POLL at a time, runs the check after each sleep but the
# last, and returns as soon as the check does; the heartbeat is then said on its own clock.
nap(){   # $1 = seconds, $2 = what the heartbeat says is still going on, $3 = a local check, or empty
  local left="$1" t step
  if [ -n "${3:-}" ]; then
    step="$POLL"; [ "$HEARTBEAT" -ge "$step" ] || step="$HEARTBEAT"
    while [ "$left" -gt "$step" ]; do
      rest "$step"; left=$(( left - step ))
      "$3" && return 0
      t="$(now)"
      if [ $(( t - last_said )) -ge "$HEARTBEAT" ]; then
        say "$2, for $(dur $(( t - wait_since ))) so far; next look in $(dur "$left")."; last_said="$t"
      fi
    done
    [ "$left" -le 0 ] || rest "$left"
    return 0
  fi
  while [ "$left" -gt "$HEARTBEAT" ]; do
    rest "$HEARTBEAT"; left=$(( left - HEARTBEAT ))
    t="$(now)"
    say "$2, for $(dur $(( t - wait_since ))) so far; next look in $(dur "$left")."; last_said="$t"
  done
  [ "$left" -le 0 ] || rest "$left"
}
# Every look first takes its place in the session's looks (lib/gh-poll.sh's ghp_take), waiting while
# a rate limit pause is in force or while the session's loops have used their looks for this minute,
# each said as what it is (claude-config#1482). A run waiting for its turn leaves one of the minute's
# looks free, so the run holding the turn never waits on the line behind it (claude-config#2715); the
# look that finds the turn is now its own (turn_moved saw it) leaves none. So does a run not yet in
# line while another run on this Mac holds the turn (claude-config#2749), read from the queue here,
# never GitHub: its first look comes before it learns it is in line, and on 2026-11-11 four such
# first looks due with the holder's took the whole minute and made the holder wait. The minute's
# looks still go to whoever comes first otherwise, so no run looks more, and none takes the turn.
take_a_look(){
  local key line still free holder
  while :; do
    free=""; holder=""
    if [ "$turn_state" = waiting ] && [ "${TURN_MINE:-}" != 1 ]; then
      free=1
    elif [ -z "$turn_state" ] && [ -z "$TURN_TICKET" ]; then
      turn_open "$slug"; turn_look "$(now)" "$TURN_HOLD"; turn_say_passed
      [ -n "$TURN_HEAD_PR" ] && { free=1; holder="$TURN_HEAD_PR"; }
    fi
    ghp_take "$(now)" $free && break
    budget_left
    [ "$BUDGET_LEFT" -gt 0 ] || stop 3 "Out of time: #$pr was still waiting $([ "$GHP_WHY" = pause ] && echo "for GitHub's rate limit to lift" || echo "for this session's next look at GitHub") after $polls look(s), at the end of $BUDGET_SAID. Nothing was merged; run the same command again to resume."
    if [ "$GHP_WHY" = pause ]; then
      key="pause"; still="Still paused for GitHub's rate limit"
      line="Paused for GitHub's rate limit (${GHP_SAID:-it refused a read}): this session's looks at GitHub wait $(dur "$GHP_WAIT") for it."
    else
      key="cap"; still="Still waiting for this session's next look at GitHub"
      if [ -n "$holder" ]; then
        line="Waiting $(dur "$GHP_WAIT") to look at GitHub: this session's loops have looked $GHP_SEEN times in the last minute, and #$holder holds the turn to merge in $slug, so a run not yet in line behind it leaves it the last of the minute's looks (GH_POLL_PER_MINUTE)."
      elif [ -n "$free" ]; then
        line="Waiting $(dur "$GHP_WAIT") to look at GitHub again: this session's loops have looked $GHP_SEEN times in the last minute, and a run waiting for its turn leaves the last of the minute's looks (GH_POLL_PER_MINUTE) to the runs holding one."
      else
        line="Waiting $(dur "$GHP_WAIT") to look at GitHub again: this session's loops have looked $GHP_CAP times in the last minute, the most one session may (GH_POLL_PER_MINUTE), so other sessions on the account are not refused for them."
      fi
    fi
    if [ "$key" != "$wait_key" ]; then
      wait_key="$key"; wait_since="$(now)"; say "$line"; last_said="$(now)"; last_status=""
    fi
    nap "$GHP_WAIT" "$still"
  done
  # A pause or a full minute over is a wait ended: the next one is said afresh.
  case "$wait_key" in pause|cap) wait_key="" ;; esac
}
mins(){ if [ "$1" -ge 60 ] && [ $(( $1 % 60 )) -eq 0 ]; then printf '%dm' "$(( $1 / 60 ))"; else printf '%ds' "$1"; fi; }
# A setting said as a person reads it: in minutes when it is a whole number of them, and in minutes
# and seconds otherwise (claude-config#1604).
span(){ if [ "$1" -ge 60 ] && [ $(( $1 % 60 )) -eq 0 ]; then mins "$1"; else dur "$1"; fi; }

# WHETHER GITHUB'S HEAD IS THE BRANCH'S TIP (claude-config#1458, see the header). Returns 0 when it
# is. Otherwise it waits a look, sets the base again once, or stops, and returns 1 for the caller to
# look again. The wait before the re-set, MWR_HEAD_LAG_SECONDS, is two minutes because GitHub
# normally shows a push on the pull request within seconds, so two looks at the default pace is well
# past an ordinary race between the push and this read, which then writes nothing to the pull
# request, and still far short of the ten minutes Bidspoke #2577 lagged. The same time again after
# the re-set bounds the wait for it to take, since that day it took at once. Both are settings, not
# measurements of how long GitHub can lag. The lag is timed from the look that first saw it, and a
# head that becomes the tip ends it, so a later lag is its own, with its own single re-set.
#
# THE SAME LAG AFTER AN UPDATE (claude-config#1500). During GitHub's 2026-10-22 incident PET #1885's
# branch moved to 9e50f0c when it was updated, but the pull request showed 60a80b8 for over 45
# minutes, and this read the unmoved head as still behind and updated it seven more times. So an
# update makes the next look confirm the head against the branch again, even when GitHub shows the
# same head, and a lag found then is this same lag, said as the pull request not having caught up
# with its branch since the update, and never answered with another update.
lag_since=""; resynced_at=""
head_is_tip(){
  local rrc why where lagged waitkey waitline
  ref_repo="$slug"; where="branch $branch"
  if [ "$(printf '%s' "$view" | jq -r '.isCrossRepository // false')" = "true" ]; then
    ref_repo="$(printf '%s' "$view" | jq -r '(.headRepositoryOwner.login // "") + "/" + (.headRepository.name // "")')"
    case "$ref_repo" in /*|*/) stop 1 "Stopped: #$pr is from a fork GitHub did not name, so its branch's tip cannot be read to confirm head ${head:0:7} is it. Nothing was merged." ;; esac
    where="branch $ref_repo:$branch"
  fi
  [ -n "$branch" ] || stop 1 "Stopped: GitHub did not name the branch of #$pr, so head ${head:0:7} cannot be confirmed as its tip. Nothing was merged."
  with_retries "the tip of $where" read_ref; rrc=$?
  # Refused for the rate limit: paused, and looked at again (claude-config#1482).
  [ "$rrc" -eq 5 ] && return 1
  [ "$rrc" -eq 0 ] || stop 1 "Stopped: $(signin_or_unread "the tip of $where" "$rrc"), so nothing here can confirm head ${head:0:7} is what the branch holds. Nothing was merged."
  [ -z "$ref_gone" ] || stop 1 "Stopped: $where of #$pr is not on GitHub, so there is no tip to merge. Nothing was merged; push the branch again, then run the same command again."
  if [ "$ref_tip" = "$head" ]; then lag_since=""; resynced_at=""; return 0; fi
  waitkey="lag:$head"
  if [ "$head" = "$updated_from" ]; then
    lagged="#$pr has not caught up with its branch since it was updated: GitHub still shows head ${head:0:7}, but $where is at ${ref_tip:0:7}"
    waitline="Head ${head:0:7}: $lagged; waiting up to $(mins "$LAG_WAIT") for GitHub to catch up, without updating again."
  else
    lagged="GitHub still shows head ${head:0:7} for #$pr, but $where is at ${ref_tip:0:7}"
    waitline="Head ${head:0:7}: GitHub still shows it for #$pr, but $where is at ${ref_tip:0:7}; waiting up to $(mins "$LAG_WAIT") for GitHub to catch up."
  fi
  [ -n "$lag_since" ] || lag_since="$(now)"
  if [ -z "$resynced_at" ]; then
    if [ $(( $(now) - lag_since )) -lt "$LAG_WAIT" ]; then
      out_of_time "is not its branch's tip ($where is at ${ref_tip:0:7})"
      wait_a_look "$waitkey" "$waitline"
      return 1
    fi
    if ! why="$(retarget "$pr")"; then
      # Refused for the rate limit, which sets nothing: paused, and set at a later look (#1482).
      if ghp_rate_limited "$why"; then rate_pause "setting the base of #$pr again" "$why"; return 1; fi
      stop 1 "Stopped: after $(mins "$LAG_WAIT") $lagged, and GitHub refused to set its base again, the write that makes it read the branch again: $why. Nothing was merged."
    fi
    resynced_at="$(now)"
    say "After $(mins "$LAG_WAIT"), $lagged, so its base was set again to $base, which makes GitHub read the branch again. Looking again for the real head."
    rest "$POLL"
    return 1
  fi
  if [ $(( $(now) - resynced_at )) -lt "$LAG_WAIT" ]; then
    out_of_time "is not its branch's tip ($where is at ${ref_tip:0:7}) after its base was set again"
    wait_a_look "$waitkey" "Head ${head:0:7}: $lagged, after its base was set again; waiting up to $(mins "$LAG_WAIT") for that to take."
    return 1
  fi
  stop 1 "Stopped: $lagged, $(mins "$LAG_WAIT") after its base was set again to make GitHub read the branch again (and $(mins "$LAG_WAIT") of waiting before that). Nothing was merged: GitHub refuses to merge a head that is not its branch's tip. Push to the branch again, or wait a while, then run the same command again."
}
tip_ok_for=""

# THE REPOSITORY'S TURN (claude-config#1515, the queue itself is lib/merge-turn.sh). Returns 0 when
# this run may go on: it holds the turn, or no turn could be taken. Returns 1 to wait, with the
# wait's line in turn_line and the holder's growing time in turn_extra. The turn is taken at the
# first look that finds the pull request open and past the checks that need no wait (the merge
# method, the changelog record), and held through the update, the checks, the review and the merge,
# because each of those is what a merge under it would throw away. It is given up once the merge
# has landed, or at any stop. A run that cannot take one says so and goes on as the helper did
# before: the turn only orders the helpers on this Mac, and every gate still judges every merge.
turn_state=""; turn_waited_from=""; turn_line=""; turn_extra=""
turn_say_passed(){
  local l
  [ -n "$TURN_SAID" ] || return 0
  while IFS= read -r l; do [ -z "$l" ] || say "$l"; done <<<"$TURN_SAID"
}
# NEVER A TURN IT CANNOT FINISH (claude-config#1604). Asked each time the turn comes to this run and
# before it takes it: the time the turn would leave it (its whole deadline the first time, what is
# left of it after being passed over) is weighed against how long the repository's recent check
# runs took (read_check_times), since the turn is held through an update whose fresh checks take
# that long. When it is shorter, the turn is not taken. A run with its deadline running gives its
# place up and stops, exit 3, so the next pull request in line goes at once: the issue proposed
# staying in line, but the head of the line holds every run behind it, and its time left only
# shrinks while it waits, so staying would only spend the line's time. A whole deadline shorter than
# the check runs could never be finished by running again, so that stops for a person, exit 1.
# Unmeasured (no runs, or an unreadable list) is said with the take and the turn is taken as before
# #1604; what that misses is a run passed over late in its deadline running out, as any could then.
# Sets turn_left (seconds of deadline the take leaves) and turn_weighed (what is said with the take).
turn_left=0; turn_weighed=""
turn_weigh(){   # $1 = now
  local rrc what="how long $slug's recent check runs took"
  turn_weighed=""
  # What it has not held of its deadline: the whole of it the first time, and after being passed
  # over, the deadline less the time it held the turn, never less its wait in line (#1975).
  turn_left=$(( DEADLINE - dl_used ))
  with_retries "$what" read_check_times; rrc=$?
  if [ "$rrc" -ne 0 ]; then
    turn_weighed="; $(signin_or_unread "$what" "$rrc"), so it was weighed against nothing"
    return 0
  fi
  if [ -z "$checks_took" ]; then
    turn_weighed="; there are no recent successful pull request check runs in $slug to weigh its deadline against"
    return 0
  fi
  if [ "$checks_took" -gt "$turn_left" ]; then
    [ -n "$taken_at" ] || stop 1 "Stopped: #$pr's whole deadline, $(span "$DEADLINE") (MWR_DEADLINE_SECONDS), is shorter than the $(dur "$checks_took") $slug's recent check runs took, so it would take the turn and run out before an update's checks finished. Nothing was merged; give it a longer deadline, then run the same command again."
    stop 3 "Did not take the turn to merge in $slug back: $(dur "$turn_left") is left of #$pr's $(span "$DEADLINE") deadline, shorter than the $(dur "$checks_took") its recent check runs took, so it would hold the turn and run out before an update's checks finished. Its place in line is given up so the next pull request goes now. Nothing was merged; run the same command again to resume, on a deadline that starts again when it next takes the turn."
  fi
  turn_weighed="; the longest of $slug's recent check runs took $(dur "$checks_took")"
}
# THE FRONT OF THE LINE (claude-config#2474). On 2026-11-08 #2471 made the sync suite cheaper, which
# the five pull requests ahead of it needed in order to pass CI; each of them would have held the
# line for about 50 minutes of mostly failing CI, so it was moved forward by hand by stopping all
# five helpers and starting them again after it merged. --first joins the line at the front instead:
# ahead of every run still waiting, never ahead of the run holding the turn (it may be merging), and
# after any run that went to the front before it (lib/merge-turn.sh). Every run it passes is told so.
# It changes only the order: the update, the checks, the review and every gate judge its merge as
# any other. It is refused, said, and the run joins at the back when the pull request's own checks
# are failing (it is not the fix the others need, and at the front it would only hold them up), and
# not honoured, said, when its checks cannot be read. Asked once, at the first join: a run passed
# over joins again at the back, so a pull request stuck at the front cannot take the turn again and
# again. Sets first_way: "first" to join at the front, empty to join at the back.
first_way=""; first_said=""; first_asked=""
first_judge(){
  local failing
  first_way=""
  [ -n "$want_first" ] && [ -z "$first_asked" ] || return 0
  first_asked=1
  if [ "$(printf '%s' "$view" | jq -r '.statusCheckRollup | type' 2>/dev/null)" != array ] \
    || ! failing="$(printf '%s' "$view" | jq -r '[.statusCheckRollup[] | select(((.conclusion // .state // "") | ascii_upcase) | IN("FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE")) | (.name // .context // "?")] | unique | join(", ")' 2>/dev/null)"; then
    say "--first was not honoured for #$pr: GitHub's answer did not list its checks, so whether they are failing cannot be read. It joins the line to merge in $slug at the back, like any other."
    return 0
  fi
  if [ -n "$failing" ]; then
    say "--first was refused for #$pr: its own checks are failing ($failing), so it is not the fix the others need, and at the front it would only hold them up. It joins the line to merge in $slug at the back, like any other."
    return 0
  fi
  first_way=first
}
# Said once, at the first look after joining at the front: how many it went ahead of.
first_note(){
  [ -n "$first_way" ] && [ -z "$first_said" ] || return 0
  first_said=1
  if [ "${TURN_OVERTOOK:-0}" -gt 0 ]; then
    say "Joined the line to merge in $slug at the front (--first), ahead of $TURN_OVERTOOK pull request$([ "$TURN_OVERTOOK" -eq 1 ] || printf s) waiting, each of whose helpers says so. It never goes ahead of the run holding the turn, and every gate still judges its merge."
  else
    say "--first changed nothing: nobody was waiting in line to merge in $slug, so it takes its place as any run would."
  fi
}
turn_check(){
  local t clock
  [ "$turn_state" = off ] && return 0
  t="$(now)"
  if [ -z "$TURN_TICKET" ]; then
    turn_open "$slug"
    first_judge
    if ! turn_join "$pr" "$t" ${first_way:+"$first_way"}; then
      turn_state=off
      say "Could not take a turn to merge in $slug ($TURN_ERR), so this goes on without one, as it did before claude-config#1515: another helper on this Mac may merge under it."
      return 0
    fi
    tm_add tm_joined "$t"
    line_polls_from="$polls"
  fi
  turn_look "$t" "$TURN_HOLD"
  turn_say_passed
  first_note
  if [ -n "$TURN_GONE" ]; then
    if [ -n "$dl_from" ]; then
      turn_lost "$t"
      clock=" Its $(span "$DEADLINE") deadline stops counting while it waits, with $(dur $(( DEADLINE - dl_used ))) of it left for when it takes the turn back."
    else
      clock=""
    fi
    say "#$pr's place in the line to merge in $slug is gone: a run waiting for the turn takes it over once one pull request has held it for $(mins "$TURN_HOLD"). Joining the line again.$clock${first_way:+ Its place at the front (--first) is not kept: it joins again at the back, so a pull request stuck at the front cannot take the turn again and again.}"
    TURN_TICKET=""; turn_state=""; line_polls_from="$polls"; first_way=""
    if ! turn_join "$pr" "$t"; then
      # Going on with no turn after holding one: its deadline counts again from here (#1975).
      [ -z "$taken_at" ] || dl_from="$t"
      turn_state=off
      say "Could not join the line to merge in $slug again ($TURN_ERR), so this goes on without a turn: another helper on this Mac may merge under it."
      return 0
    fi
    tm_add tm_joined "$t"
    turn_look "$t" "$TURN_HOLD"
    turn_say_passed
  fi
  # A turn this run held that is no longer its, though its place was not reported gone: the same
  # as being passed over, for its deadline and its wait in line (claude-config#1975).
  [ "$TURN_MINE" = 1 ] || turn_lost "$t"
  # Whether the line moved since the last look, for the budget in line (claude-config#1697).
  [ "$TURN_MINE" = 1 ] || line_note "$t" || true
  if [ "$TURN_MINE" = 1 ]; then
    if [ "$turn_state" != held ]; then
      # Never a turn it cannot finish (claude-config#1604): stops here rather than take it.
      turn_weigh "$t"
      if [ -n "$taken_at" ]; then
        clock="$(dur "$turn_left") of its $(span "$DEADLINE") deadline is left"
      else
        clock="Its $(span "$DEADLINE") to merge counts from now"
      fi
      if [ -n "$turn_waited_from" ]; then
        say "It is #$pr's turn to merge in $slug now, after waiting $(dur $(( t - turn_waited_from ))) for it. Other helpers on this Mac wait until it has merged or stopped, for up to $(mins "$TURN_HOLD"). $clock$turn_weighed."
      else
        say "Took the turn to merge in $slug: other helpers on this Mac wait until #$pr has merged or stopped, for up to $(mins "$TURN_HOLD"). $clock$turn_weighed."
      fi
      # The line reached it: its looks in line are spared from MWR_MAX_POLLS (claude-config#2351).
      line_spare
      turn_state=held; turn_waited_from=""; dl_from="$t"
      tm_add tm_taken "$t"
      [ -n "$taken_at" ] || taken_at="$t"
    fi
    return 0
  fi
  [ -n "$turn_waited_from" ] || turn_waited_from="$t"
  turn_state=waiting
  turn_line="Head ${head:0:7}: waiting for its turn to merge in $slug, which #${TURN_HEAD_PR:-?} holds ($TURN_AHEAD ahead of it in line)."
  turn_extra=" #${TURN_HEAD_PR:-?} has held it for $(dur $(( t - ${TURN_HEAD_SINCE:-$t} ))), of the $(mins "$TURN_HOLD") any one pull request may hold it."
  return 1
}
# The local check the wait for the turn runs between its sleeps (claude-config#1697, see wait_a_look):
# reads the queue on this Mac, never GitHub, and ends the wait when the turn is this run's, its place
# is gone, or the line moved, so the line is said again as it now stands, from the queue
# (claude-config#2715), and when the heartbeat is due, so it is said with how long the holder has held
# the turn by then (claude-config#1515), which the wait's own heartbeat does not know.
turn_moved(){
  local t; t="$(now)"
  turn_look "$t" "$TURN_HOLD"
  turn_say_passed
  [ "$TURN_MINE" = 1 ] && return 0
  [ -n "$TURN_GONE" ] && return 0
  line_note "$t" && return 0
  [ $(( t - last_said )) -ge "$HEARTBEAT" ]
}

# A CONFLICT CONFINED TO README.md's MODS TABLE ROWS IS MERGED HERE (claude-config#1867). Two pull
# requests touching one mod meet in its row of that table, and its issue number list meets every time
# both add a number: on 2026-10-28 #1819, #1835 (twice), #1850 and #1852 each stopped here on GitHub's
# refusal to update, and each cost about an hour by hand. Wrapping the rows onto short lines (#2108,
# an HTML table of wrapped cells) lets edits to different lines of one description merge cleanly, but
# two pull requests adding an issue number to one mod still meet in its Issue cell. So when GitHub refuses an update, base is merged into the head this run judged, in a
# throwaway clone this run owns (never the session's checkout, whose objects it only borrows, read
# only), and the merge is pushed only when README.md is the ONE file in conflict and
# lib/readme-rows-merge.py resolves every hunk of it as rows of the mods table (exit 0), having
# checked the result's structure before writing it (L631). The push is never forced, so a branch
# that moved since the fetch refuses it. The pushed head then waits for its checks and lessons
# review like any update's, and every gate judges its merge. In every other case nothing is pushed,
# and rr_why holds the sentence the stop adds, naming the conflicted files when there are any.
RR_RESOLVER="$MWR_LIB/readme-rows-merge.py"
rr_why=""; rr_new=""; rr_report=""
# A fetch or push from the clone, as the account this run merges as (resolve_merger,
# claude-config#2629) when it is not the active one, which gh's credential helper honours.
git_as(){   # git_as <folder> <git arguments>: git run there as that account, when one was chosen
  local d="$1"; shift
  if [ -n "$account" ]; then
    local tok; tok="$(gh auth token -u "$account" 2>/dev/null)" || tok=""
    [ -n "$tok" ] && { GH_TOKEN="$tok" git -C "$d" "$@"; return; }
  fi
  git -C "$d" "$@"
}
rr_net(){ git_as "$rr_dir/wt" "$@"; }
# Shared with untested_step (claude-config#3312): whether this checkout's origin is the repository
# this run merges in (setting origin_url), and an empty repository at <folder> that borrows this
# checkout's objects, read only, so a fetch into it brings only what is missing.
origin_url=""
origin_is_slug(){
  origin_url="$(git config --get remote.origin.url 2>/dev/null)"
  [ -n "$origin_url" ] && [ "$(mt_remote_slug | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$slug" | tr '[:upper:]' '[:lower:]')" ]
}
borrow_clone(){   # borrow_clone <folder>
  local common
  git init -q "$1" >/dev/null 2>&1 || return 1
  common="$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  [ -n "$common" ] && [ -d "$common/objects" ] && printf '%s\n' "$common/objects" > "$1/.git/objects/info/alternates"
  return 0
}
# Shared with untested_step and untouched_red: what #$pr's head (refs/mwr/head, in the clone at
# <folder>) changed from where it left the base (refs/mwr/base), as touched_suites_pick reads it, into
# <dir>: tree, changed, deleted and, when anything was deleted, tree.base. Sets pcl_mb to that point;
# returns 1 with pcl_why saying what could not be listed.
pcl_mb=""; pcl_why=""
pr_change_lists(){   # pr_change_lists <folder> <dir>
  local w="$1" d="$2"
  pcl_mb="$(git -C "$w" merge-base refs/mwr/base refs/mwr/head 2>/dev/null)" || { pcl_why="the point where #$pr's head left $base could not be found, so what it changed is not known"; return 1; }
  git -C "$w" ls-tree -r --name-only refs/mwr/head > "$d/tree" 2>/dev/null || { pcl_why="the tree at ${head:0:7} could not be listed"; return 1; }
  git -C "$w" diff --name-only --no-renames --diff-filter=d "$pcl_mb" refs/mwr/head > "$d/changed" 2>/dev/null || { pcl_why="what #$pr changed could not be listed"; return 1; }
  # The files it deleted, and the tree they were deleted from, where each still has a name (see
  # WHICH SUITES THE CHANGE TOUCHES). That tree is listed only when something was deleted.
  git -C "$w" diff --name-only --no-renames --diff-filter=D "$pcl_mb" refs/mwr/head > "$d/deleted" 2>/dev/null || { pcl_why="what #$pr deleted could not be listed"; return 1; }
  if [ -s "$d/deleted" ]; then
    git -C "$w" ls-tree -r --name-only "$pcl_mb" > "$d/tree.base" 2>/dev/null || { pcl_why="the tree #$pr's head left $base at (${pcl_mb:0:7}) could not be listed, so the files it deleted cannot be named"; return 1; }
  fi
  return 0
}
# Each suite named in <names> (one a line) with its path in <tree>, as <name><TAB><path>; the path is
# empty unless the tree holds that name exactly once.
suite_paths(){
  awk -F/ 'FILENAME == ARGV[1] { want[$0] = 1; next } ($NF in want) { n[$NF]++; p[$NF] = $0 }
    END { for (s in want) print s "\t" (n[s] == 1 ? p[s] : "") }' "$1" "$2"
}
rr_refuse(){ rr_why="$1"; rr_cleanup; return 1; }
readme_rows_merge(){
  rr_why=""; rr_new=""; rr_report=""
  local url wt tip files rc out rows line name email ident=()
  if [ "$(printf '%s' "$view" | jq -r '.isCrossRepository // false')" = "true" ]; then
    rr_refuse "Its branch is in a fork, which this never pushes to, so no conflict was resolved here."; return 1
  fi
  if ! origin_is_slug; then
    rr_refuse "This checkout's origin is not $slug, so no conflict was resolved here."; return 1
  fi
  url="$origin_url"
  rr_dir="$(mktemp -d "${TMPDIR:-/tmp}/mwr-readme.XXXXXX" 2>/dev/null)" || { rr_dir=""; rr_refuse "No folder could be made to merge it in, so no conflict was resolved here."; return 1; }
  wt="$rr_dir/wt"
  borrow_clone "$wt" || { rr_refuse "No clone could be made to merge it in, so no conflict was resolved here."; return 1; }
  if ! out="$(rr_net fetch -q --no-tags "$url" "+refs/heads/$base:refs/mwr/base" "+refs/heads/$branch:refs/mwr/head" 2>&1)"; then
    rr_refuse "Fetching $base and $branch to merge them here failed (${out:0:300}), so no conflict was resolved here."; return 1
  fi
  tip="$(git -C "$wt" rev-parse refs/mwr/head 2>/dev/null)"
  if [ "$tip" != "$head" ]; then
    rr_refuse "Branch $branch is at ${tip:0:7}, not the head ${head:0:7} this run judged, so no conflict was resolved here."; return 1
  fi
  name="$(git -C "$top" config user.name 2>/dev/null)"; email="$(git -C "$top" config user.email 2>/dev/null)"
  [ -n "$name" ] && ident+=(-c "user.name=$name")
  [ -n "$email" ] && ident+=(-c "user.email=$email")
  git -C "$wt" checkout -q --detach refs/mwr/head >/dev/null 2>&1 || { rr_refuse "Head ${head:0:7} could not be checked out to merge it here, so no conflict was resolved here."; return 1; }
  git -C "$wt" ${ident[@]+"${ident[@]}"} merge --no-ff --no-commit refs/mwr/base >/dev/null 2>&1; rc=$?
  files="$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null)"
  if [ -z "$files" ]; then
    if [ "$rc" -eq 0 ]; then
      rr_refuse "Merging $base into ${head:0:7} here has no conflict, so GitHub refused for another reason."; return 1
    fi
    rr_refuse "Merging $base into ${head:0:7} here failed without naming a conflicted file."; return 1
  fi
  if [ "$files" != "README.md" ]; then
    rr_refuse "Merging $base into ${head:0:7} here conflicts in $(printf '%s\n' "$files" | paste -sd, - | sed 's/,/, /g'); only a conflict confined to rows of README.md's mods table is resolved here."; return 1
  fi
  rows="$(python3 "$RR_RESOLVER" "$wt" 2>&1)"; rc=$?
  line="$(printf '%s\n' "$rows" | sed '/^$/d' | tail -1)"
  case "$rc" in
    0) ;;
    10) rr_refuse "Its conflict is in README.md alone, and was not resolved here: ${line#not handled: }."; return 1 ;;
    *) rr_refuse "Its conflict is in README.md alone, and lib/readme-rows-merge.py could not read the conflict (exit $rc: ${line:0:300}), so nothing was resolved."; return 1 ;;
  esac
  git -C "$wt" add README.md >/dev/null 2>&1 || { rr_refuse "The resolved README.md could not be staged, so nothing was pushed."; return 1; }
  if [ -n "$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null)" ]; then
    rr_refuse "A conflict was still recorded after README.md was resolved, so nothing was pushed."; return 1
  fi
  {
    printf "Merge %s into %s, resolving rows of README.md's mods table\n\n" "$base" "$branch"
    printf "GitHub would not update #%s with %s, and the only conflict was in rows of README.md's\n" "$pr" "$base"
    printf 'mods table, so merge-when-ready.sh merged it with lib/readme-rows-merge.py (claude-config#1867):\n\n'
    printf '%s\n' "$rows" | sed '/^$/d; s/^/  /'
    line="$(bash "$MWR_LIB/claude-session-line.sh" 2>/dev/null)" && printf '\n%s\n' "$line"
  } > "$rr_dir/msg"
  git -C "$wt" ${ident[@]+"${ident[@]}"} commit -q -F "$rr_dir/msg" >/dev/null 2>&1 || { rr_refuse "The resolved merge could not be committed, so nothing was pushed."; return 1; }
  rr_new="$(git -C "$wt" rev-parse HEAD 2>/dev/null)"
  # Never forced: a branch that moved since the fetch refuses this, and that is a stop.
  if ! out="$(rr_net push -q "$url" "$rr_new:refs/heads/$branch" 2>&1)"; then
    rr_refuse "The resolved merge could not be pushed to $branch (${out:0:300}), so nothing was resolved."; return 1
  fi
  rr_report="$(printf '%s\n' "$rows" | sed '/^$/d' | paste -sd ';' - | sed 's/;/; /g')"
  rr_cleanup
  return 0
}

ahead_start
while :; do
  polls=$((polls + 1))
  [ "$(polls_counted)" -le "$MAX_POLLS" ] || stop 3 "Out of time: $((polls - 1)) look(s) at #$pr without reaching a merge (MWR_MAX_POLLS). Nothing was merged; run the same command again to resume."
  take_a_look
  with_retries "pull request #$pr" read_pr; rrc=$?
  [ "$rrc" -eq 5 ] && continue
  if [ "$rrc" -ne 0 ]; then
    stop 1 "Stopped: $(signin_or_unread "pull request #$pr in $slug from GitHub" "$rrc"). Nothing was merged."
  fi
  # Answered: a later rate limit starts again at its first wait (lib/gh-poll.sh).
  ghp_answered
  # One jq for the answer's six fields, one per line, not six (claude-config#2694). `.view | tojson`
  # prints what `jq -c .view` did, byte for byte; none of the fields can hold a line break (a login, a
  # state, a commit and two branch names), and an answer jq cannot read leaves every one empty, as
  # six failed reads did, saying why on standard error once.
  { IFS= read -r view_account; IFS= read -r view; IFS= read -r state; IFS= read -r head; IFS= read -r base; IFS= read -r branch; } <<EOF_VIEW
$(printf '%s' "$view_env" | jq -r '(.account // ""), (.view | tojson), (.view | .state // ""), (.view | .headRefOid // ""), (.view | .baseRefName // ""), (.view | .headRefName // "")')
EOF_VIEW
  # view_account is the account that could read the pull request; every write is made as the one
  # resolve_merger picked, once it has (claude-config#2629).
  if [ -n "$merge_as_known" ]; then account="$merge_as"; else account="$view_account"; fi
  case "$state" in
    # A run that stopped with the branch left in place (stop 4) is finished here when run again.
    # Deleting the branch is a write, so it is made as an account that can merge (claude-config#2629);
    # a fork's branch is never deleted here (finish_branch), so it needs no such account.
    # A merge this run sent and could not read back is found here, so it is this run's merge.
    MERGED) [ -z "$tm_sent" ] || { tm_merged=1; ahead_record_merge "$view"; }
            if [ -n "$want_delete" ]; then
              if [ "$(printf '%s' "$view" | jq -r '.isCrossRepository // false')" != "true" ]; then
                resolve_merger 4 "Pull request #$pr in $slug is already merged (head ${head:0:7}), and its branch was left in place." || continue
              fi
              finish_branch "Pull request #$pr in $slug is already merged (head ${head:0:7})"
            fi
            merged_now=1
            stop 0 "Pull request #$pr in $slug is already merged (head ${head:0:7}); nothing to do." ;;
    OPEN) ;;
    *) stop 1 "Stopped: pull request #$pr in $slug is ${state:-in an unknown state}, not open. Nothing was merged." ;;
  esac
  [ -n "$head" ] && [ -n "$base" ] || stop 1 "Stopped: GitHub did not report the head commit or base branch of #$pr. Nothing was merged."
  # A branch under merge-line/ holds other pull requests' code combined, to be tested ahead of its
  # turn, so a pull request from one is refused here, before any gate, update or wait, in every
  # repository (claude-config#4770). block-red-merge.sh refuses the same for a merge made any other way.
  case "$branch" in
    merge-line/*) stop 1 "Stopped: #$pr's branch $branch is under merge-line/, where the merge line keeps the code it tests ahead of its turn, and a branch there is never merged. Nothing was merged." ;;
  esac
  if [ "$head" != "$head_seen" ]; then head_seen="$head"; head_since="$(now)"; fi

  # Which account merges, decided at the first look that finds it open, before any update or wait,
  # and stopping here when none of the signed in accounts can (claude-config#2629, L667).
  resolve_merger || continue

  # No method passed: the repository's settings choose one, or it stops here, before the changelog
  # gate judges a merge command and before any update or wait (claude-config#1476, L667).
  [ -n "$method" ] || choose_method || continue

  # The changelog record, once, at the first look that finds the pull request open: before any
  # update, wait or lessons review, since none of them can change it (#1178, L667).
  if [ -z "$record_asked" ]; then
    record_asked=1
    if ! why="$(ask_gate "$CHANGELOG_GATE" "$(merge_text "$head")")"; then
      stop 1 "Stopped: require-changelog-tag.sh refused the merge of #$pr before any wait: $why Nothing was merged; run this again once that is dealt with."
    fi
    # The body's closing keywords, for the same reason: no update, wait or review changes a body
    # (claude-config#1550).
    if ! why="$(ask_gate "$CLOSING_GATE" "$(merge_text "$head")")"; then
      stop 1 "Stopped: check-closing-merge.sh refused the merge of #$pr before any wait: $why Nothing was merged; run this again once that is dealt with."
    fi
    # A work organisation named in the title, description or a commit message, for the same reason:
    # none of them depends on the head's checks (claude-config#1995).
    if ! why="$(ask_gate "$WORK_NAMES_GATE" "$(merge_text "$head")")"; then
      stop 1 "Stopped: check-work-names-merge.sh refused the merge of #$pr before any wait: $why Nothing was merged; run this again once that is dealt with."
    fi
    # A change to lesson entries Dan has not answered for, asked before any wait so a merge waiting
    # on his answer is known at once rather than after a check run (claude-config#3343, L667).
    if ! why="$(ask_gate "$LESSONS_GATE" "$(merge_text "$head")")"; then
      stop 1 "Stopped: lessons-merge-gate.sh refused the merge of #$pr before any wait: $why Nothing was merged; run this again once that is dealt with."
    fi
  fi

  # Based on a branch that is not the default one: wait for that branch to merge, with no place in
  # line, and never update, review or merge meanwhile (claude-config#3118, see wait_for_base).
  # Unnamed, the default branch cannot be compared, so nothing is merged.
  [ -n "$repo_default" ] || stop 1 "Stopped: GitHub did not name the default branch of $slug, so whether #$pr's base $base is it cannot be told, and a pull request based on another branch would be merged into that branch. Nothing was merged."
  if [ "$base" != "$repo_default" ]; then
    wait_for_base
    continue
  fi
  # Its wait for its base is over: the time in line counts from here, and the looks it took while
  # waiting are spared from MWR_MAX_POLLS, as a moving line's are, since that wait had its own bound.
  if [ -n "$stacked_since" ]; then
    say "#$pr is now based on $repo_default, after waiting $(dur $(( $(now) - stacked_since ))) for $stacked_on, so it goes on as any run does."
    stacked_since=""; stacked_merged_at=""; line_from="$(now)"; line_spare
  fi

  # Whether the merge line is switched on for this repository, asked once, as the account that
  # merges (claude-config#4770, see ahead_switch).
  [ -n "$ahead_asked" ] || { ahead_asked=1; ahead_switch; }

  # The repository's turn, before any update, wait or lessons review is spent on a head another
  # helper's merge would put behind (claude-config#1515). Each look while waiting still reads the
  # pull request, so one merged or closed meanwhile stops here as it would have anyway.
  if ! turn_check; then
    # GitHub is read in line only every LINE_LOOK, to see this pull request is still open: at one
    # read a minute a line of 15 waiters spent about 900 of the account's 5,000 GraphQL points an
    # hour (claude-config#1697), and on a wait growing to three minutes the line still took most of
    # the session's looks a minute from the run holding the turn (claude-config#2715). The turn is
    # read from the queue on this Mac at the base pace between those looks (turn_moved), so a turn
    # passing is taken at once, and a line that moves is said again from the queue, never by reading
    # GitHub. The look that finds the turn is this run's reads GitHub first, as every look does.
    line_look_at="$(now)"
    while :; do
      line_long_note
      out_of_time "is waiting for its turn to merge in $slug, which #${TURN_HEAD_PR:-?} holds"
      line_left=$(( line_look_at + LINE_LOOK - $(now) ))
      [ "$line_left" -gt 0 ] || break
      # Never past the end of its budget in line, so it stops on time, from the check above.
      budget_left; [ "$BUDGET_LEFT" -ge "$line_left" ] || line_left="$BUDGET_LEFT"
      wait_a_look "turn:${TURN_HEAD_PR:-?}" "$turn_line" "$line_left" "$turn_extra" turn_moved
      { [ "$TURN_MINE" = 1 ] || [ -n "$TURN_GONE" ]; } && break
      # The line moved, or this wait ended: the line as the queue now has it. Taking the turn here,
      # when it passed between the two reads of the queue, reads GitHub at the next look as above.
      turn_check && break
    done
    continue
  fi

  # The first time a head is seen, confirm it is the branch's tip before an update, a wait or a
  # lessons review is spent on it (claude-config#1458).
  if [ "$tip_ok_for" != "$head" ]; then
    head_is_tip || continue
    tip_ok_for="$head"
  fi

  # Behind its base: update, and go round for the new head.
  with_retries "whether #$pr contains the tip of $base" read_compare; rrc=$?
  [ "$rrc" -eq 5 ] && continue
  if [ "$rrc" -eq 3 ] && [ -n "$catching_up" ]; then
    not_caught_up "GitHub answers 404 comparing head ${head:0:7} with $base"
    continue
  fi
  [ "$rrc" -eq 0 ] || stop 1 "Stopped: $(signin_or_unread "whether #$pr contains the tip of $base" "$rrc"). Nothing was merged."
  # A compare answering for a head other than the one updated, or showing it no longer behind, is
  # GitHub having caught up, so a 404 after this is a refusal again.
  { [ "$head" != "$updated_from" ] || [ "$behind" -eq 0 ]; } && catching_up=""
  # When the base's tip was last SEEN to change (claude-config#1271). The first look has nothing to
  # compare with, so a pull request already behind is updated at once; the time is the look that
  # saw the change, never GitHub's commit date, so a clock between them cannot shorten the wait. A
  # compare that names no tip leaves this unset, and the helper then updates at once each time, as
  # it did before: more check runs spent, never a merge any gate would refuse.
  if [ -n "$base_tip" ]; then
    [ -n "$tip_seen" ] && [ "$base_tip" != "$tip_seen" ] && tip_moved_at="$(now)"
    tip_seen="$base_tip"
  fi
  if [ "$behind" -gt 0 ] || [ "$(printf '%s' "$view" | jq -r '.mergeStateStatus // ""')" = "BEHIND" ]; then
    # STILL THE HEAD THIS RUN UPDATED (claude-config#1500): GitHub has not shown the update, which is
    # not a reason to make another. head_is_tip has already found the branch not ahead of it.
    if [ "$head" = "$updated_from" ]; then
      not_caught_up "GitHub and branch $branch both still show head ${head:0:7}, $behind behind $base"
      continue
    fi
    # A JOB ALREADY FAILED (claude-config#4604): an update makes GitHub cancel the head's run, which
    # then reads as cancelled rather than failed, and the new head's whole run is spent before the
    # same red shows again. So a head whose Actions jobs already include a failure is stopped on
    # here, naming each with its link. Jobs still running or queued do not stop it. Checks GitHub's
    # answer does not list are unknown, never read as no failure. A red the pull request did not
    # cause is updated past instead (claude-config#4777, see untouched_red).
    if ! failed_jobs="$(failed_jobs_now)"; then
      stop 1 "Stopped: head ${head:0:7} of #$pr is $behind behind $base, but GitHub's answer did not list its checks, so whether a job of its run has already failed cannot be read, and it was not updated. Nothing was merged."
    fi
    if [ -n "$failed_jobs" ]; then
      untouched_red; urc=$?
      [ "$urc" -eq 5 ] && continue
      if [ "$urc" -eq 0 ] && uc_spent update; then urc=1; fi
      if [ "$urc" -ne 0 ]; then
        stop 1 "Stopped: head ${head:0:7} of #$pr is $behind behind $base, and its run already has a failed job: $failed_jobs. It is not read as a red this pull request did not cause: $uc_why. It was not updated, since an update cancels that run and spends a new one before the same failure shows again. If the failure is this branch's, fix it, then run this again. If it may come from $base instead (a base broken since fixed, or a flaky job), update the branch by hand with: gh pr update-branch $pr --repo $slug , then run this again: $SELF $pr --repo $slug${flags[*]:+ ${flags[*]}}${want_first:+ --first} . Nothing was merged."
      fi
      say_once "ucup:$head" "Head ${head:0:7} is $behind behind $base, and its run's failed jobs $uc_said, so it is updated past them rather than stopped."
      uc_pass_for="$head"
    fi
    # MAIN STILL MOVING: wait for it to be still before updating. Each update starts a fresh check
    # run of 15 to 30 minutes (as they ran on 2026-10-16), and a base still taking merges would leave the new head behind again
    # before it finished, so a burst of merges is answered with one update after it, not one each.
    if [ -n "$tip_moved_at" ] && [ $(( $(now) - tip_moved_at )) -lt "$SETTLE" ]; then
      [ -n "$tm_settle_from" ] || tm_settle_from="$(now)"
      out_of_time "is behind $base, with $base still moving"
      wait_a_look "settle:$base" "Head ${head:0:7}: behind $base, with $base still moving; updating once it has been still for $(mins "$SETTLE")."
      continue
    fi
    if [ "$uc_pass_for" = "$head" ] && ! uc_claim update; then
      stop 1 "Stopped: head ${head:0:7} of #$pr is $behind behind $base, and its run's failed jobs $uc_said, but $uc_why, so it was not updated past them. Nothing was merged."
    fi
    upd_sent="$(now)"
    if ! upd="$(gh_as pr update-branch "$pr" --repo "$slug" 2>&1)"; then
      # Refused for the rate limit, which updates nothing: paused, and made at a later look
      # (claude-config#1482). Any other refusal is a conflict or a rule, for a person, unless the
      # conflict is confined to rows of README.md's mods table, which is merged here and pushed as
      # the update (claude-config#1867, see readme_rows_merge).
      if ghp_rate_limited "$upd"; then rate_pause "the update of #$pr with $base" "$upd"; continue; fi
      phase_local "merging $base into ${head:0:7} here, after GitHub refused the update"
      if readme_rows_merge; then
        tm_updated "$upd_sent"; [ "$uc_pass_for" != "$head" ] || uc_count update
        updates=$((updates + 1))
        updated_from="$head"; updated_at="$(now)"; catching_up=1; tip_ok_for=""
        say "GitHub would not update #$pr with $base (${upd:0:200}), and the only conflict was in rows of README.md's mods table, so this merged $base into it here and pushed ${rr_new:0:7} to $branch (update $updates): $rr_report. Waiting for the new head's checks and lessons review."
        review_busy=""
        rest "$POLL"; continue
      fi
      stop 1 "Stopped: GitHub refused to update #$pr with $base: ${upd:0:500}. $rr_why Nothing was merged; resolve it by hand."
    fi
    tm_updated "$upd_sent"; [ "$uc_pass_for" != "$head" ] || uc_count update
    updates=$((updates + 1))
    # The next look confirms the head against the branch again even if GitHub shows the same one,
    # since that is how an update GitHub has not shown looks (claude-config#1500).
    updated_from="$head"; updated_at="$(now)"; catching_up=1; tip_ok_for=""
    noun="commits"; [ "$behind" -eq 1 ] && noun="commit"
    say "Head ${head:0:7} was $behind $noun behind $base, so it was updated (update $updates). Waiting for the new head's checks and lessons review."
    review_busy=""
    rest "$POLL"; continue
  fi
  # Not behind: a settle wait still open ended without this run's update (the branch was brought up
  # to date some other way), so it ends at this look rather than at the run's end.
  tm_settle_end current

  # The review of THIS head runs alongside its checks: started the first time the head is seen. A
  # server side update fires no local push hook, so nothing else would start it.
  rev_args=(--dir "$top" --sha "$head" --base-ref "origin/$base")
  [ -n "$branch" ] && rev_args+=(--branch "$branch")
  # The pull request whose description and comments every review reads when it starts, where the
  # answers to earlier findings are written (claude-config#1161).
  rev_args+=(--pr "$pr")
  if [ "$started_for" != "$head" ]; then
    started_for="$head"
    phase_local "starting the lessons review of ${head:0:7}"
    bash "$REVIEW_LIB" start "${rev_args[@]}" >/dev/null 2>&1 || true
    review_busy=1
  fi

  waiting=""
  # One read of the rollup for how many checks there are, how many are still open, and the workflow
  # runs the open ones belong to, from each check's details link (claude-config#2714, see pool_note).
  checks_total=""; checks_open=""; pool_now=""
  read -r checks_total checks_open pool_now <<< "$(printf '%s' "$view" | jq -r '[.statusCheckRollup[]?] as $c
    | [$c[] | select((.conclusion // .state // "") | ascii_upcase | IN("", "PENDING", "EXPECTED"))] as $o
    | "\($c | length) \($o | length) \([$o[] | (.detailsUrl // "") | select(test("/actions/runs/[0-9]+/")) | capture("/actions/runs/(?<id>[0-9]+)/").id] | unique | join(" "))"')"
  checks_total="$(num_or "$checks_total" 0)"; checks_open="$(num_or "$checks_open" 0)"
  pool_seen "$pool_now"
  if [ "$checks_open" -gt 0 ]; then
    waiting="checks still running ($checks_open of $checks_total)"
  else
    # NOTHING OPEN IS NOT EVERYTHING DONE (claude-config#1087). The rollup lists only the checks that
    # have registered, and a workflow run can exist for minutes before its jobs do (a concurrency
    # group, a queue): Slate #3645 was merged on one fast green check from another workflow while
    # its CI run sat pending. So before the checks read as finished, the runs GitHub has created for
    # this head are read too, and any that has not finished is waited on, by whatever name its
    # checks will carry. Read only here, where the head would otherwise read as finished, so it costs
    # one REST call a look at the end of a wait, never during it.
    with_retries "which workflow runs #$pr's head ${head:0:7} has" read_runs; rrc=$?
    [ "$rrc" -eq 5 ] && continue
    [ "$rrc" -eq 0 ] || stop 1 "Stopped: $(signin_or_unread "which workflow runs GitHub has for #$pr's head ${head:0:7}" "$rrc"), so nothing here can tell whether CI is still to report on it. Nothing was merged."
    if [ -n "$runs_pending" ]; then
      waiting="checks still running (workflow runs not finished: $runs_pending)"
    elif rerun_failed_start; then
      waiting="checks still running ($rerun_said)"
    elif untouched_rerun; then
      waiting="checks still running ($ur_said)"
    elif [ "$checks_total" -eq 0 ]; then
      no_checks_wait
    else
      expected_runs || continue
    fi
    # Every run of the head has finished: say any of its jobs that waited for a runner.
    [ -n "$waiting" ] || { pool_note; tm_mark tm_green "$head"; }
  fi
  phase_local "asking the lessons review of ${head:0:7}"
  rev_out="$(PR_REVIEW_READ="$read_key" bash "$REVIEW_LIB" check "${rev_args[@]}" 2>&1)"; rev_rc=$?
  # Still running (3) is local work going on beside the wait (claude-config#1676, see rest).
  if [ "$rev_rc" -eq 3 ]; then review_busy=1; else review_busy=""; fi
  case "$rev_rc" in
    # An allow can carry findings that repeat ones already answered, listed as answered
    # (claude-config#1338), and minor findings, printed as advisory (claude-config#1356), so the
    # verdict is shown, once each time it changes.
    0) tm_mark tm_review "$head"
       [ -n "$rev_out" ] && [ "$rev_out" != "${rev_said:-}" ] && { emit "$rev_out"; rev_said="$rev_out"; } ;;
    3) waiting="${waiting:+$waiting, }lessons review still running" ;;
    *) emit "$rev_out"
       # After three rounds of findings the review asks to step back (claude-config#1358), and this
       # line asks the same rather than for the one finding at a time fix the review is asking to end.
       # The words are AR_STEP_BACK_LEAD, defined once in lib/ai-review-common.sh, and count only at
       # the start of a line, where the review prints them: a finding line begins with its file, so
       # one quoting the words is not a request to step back.
       [ -n "${AR_STEP_BACK_LEAD:-}" ] || . "$MWR_LIB/ai-review-common.sh" 2>/dev/null
       case $'\n'"$rev_out" in
         *$'\n'"${AR_STEP_BACK_LEAD:-Step back:}"*)
           stop 1 "Stopped: the lessons review of #$pr at ${head:0:7} refused (above), and asks to step back and reconsider the approach: read this round's findings with the earlier rounds' as one group before changing anything, rather than fixing one finding at a time. Then run: PR_REVIEW_READ=<key> $SELF $pr --repo $slug${flags[*]:+ ${flags[*]}}${want_first:+ --first} . Nothing was merged." ;;
       esac
       stop 1 "Stopped: the lessons review of #$pr at ${head:0:7} refused (above). If it has findings, read them, fix what is real or say why not, then run: PR_REVIEW_READ=<key> $SELF $pr --repo $slug${flags[*]:+ ${flags[*]}}${want_first:+ --first} . Nothing was merged." ;;
  esac

  if [ -n "$waiting" ]; then
    out_of_time "still has $waiting"
    wait_a_look "head:$head" "Head ${head:0:7}: waiting, $waiting." grows
    continue
  fi

  # Ready by every reading here, so confirm again that the head is the branch's tip, since a push can
  # land while the checks run and GitHub can fail to show it (claude-config#1458). The gates decide.
  head_is_tip || continue
  # Still this run's turn, asked again at the last moment, since the look that took it may have been
  # a minute and a review ago: a run that has lost it never merges under the one that has it.
  turn_check || continue
  cmd="$(merge_text "$head")"
  if ! why="$(ask_gate "$RED_GATE" "$cmd")"; then
    stop 1 "Stopped: block-red-merge.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  review_cmd="$cmd"; [ -n "$read_key" ] && review_cmd="PR_REVIEW_READ=$read_key $cmd"
  if ! why="$(ask_gate "$REVIEW_GATE" "$review_cmd")"; then
    stop 1 "Stopped: pr-review-gate.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  if ! why="$(ask_gate "$CHANGELOG_GATE" "$cmd")"; then
    stop 1 "Stopped: require-changelog-tag.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  # Asked again here because the body can be edited while this waits (claude-config#1550).
  if ! why="$(ask_gate "$CLOSING_GATE" "$cmd")"; then
    stop 1 "Stopped: check-closing-merge.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  # Asked again here because the title, the description and the commits can change while this waits
  # (claude-config#1995).
  if ! why="$(ask_gate "$WORK_NAMES_GATE" "$cmd")"; then
    stop 1 "Stopped: check-work-names-merge.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  # Asked again here because a push while this waits can change a lesson entry, and his answer
  # covers only the change he read (claude-config#3343).
  if ! why="$(ask_gate "$LESSONS_GATE" "$cmd")"; then
    stop 1 "Stopped: lessons-merge-gate.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  # A pull request whose closing keywords name a Match the settled design issue merges only at 100% on
  # both halves of the design match score at this head (claude-config#1364).
  if ! why="$(ask_gate "$DESIGN_GATE" "$cmd")"; then
    stop 1 "Stopped: design-score-gate.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  # Each area the pull request touches needs a passing verification run at this head, where the
  # repository's base branch asks for them (claude-config#1529). Asked here only, never before the
  # wait: a record is about a head, and the head can move while this waits.
  if ! why="$(ask_gate "$VERIFY_GATE" "$cmd")"; then
    stop 1 "Stopped: require-verification-run.sh refused the merge of #$pr at ${head:0:7}: $why"
  fi
  # What the checks left untested, run here where this change touches it, once the gates allow the
  # merge (claude-config#3312, see untested_step). After suites have run, round again, so every gate
  # and the head are judged afresh after what can be a long wait; the step is then done for this head.
  untested_step || continue
  [ -z "$ut_ran" ] || continue
  say_untested
  say "Head ${head:0:7} is green, up to date with $base and reviewed, and every merge gate allows it. Merging, pinned to that head."
  by_as=""
  tm_add tm_sent "$(now)"
  merge_out="$(gh_as "${merge_argv[@]}" --match-head-commit "$head" 2>&1)"; merge_rc=$?
  merge_settle && continue
  # Still open at this head, and refused by gh for the base branch policy: the one merge this sends
  # with --admin, and only when GitHub's own answers, read now, say the review is all a bypass would
  # skip and that this account may bypass it (claude-config#3534, see bypass_judge).
  if policy_refused "$merge_out"; then
    bypass_judge; brc=$?
    [ "$brc" -eq 5 ] && continue
    if [ "$brc" -eq 0 ]; then
      # The checks gate judges the exact command that runs, as it judged the plain one: the same
      # pull request, pinned to the same head, read green again at this moment. The other gates
      # judged this head a moment ago and read nothing that --admin changes.
      cmd="$(merge_text "$head" --admin)"
      if ! why="$(ask_gate "$RED_GATE" "$cmd")"; then
        stop 1 "Stopped: block-red-merge.sh refused the bypass merge of #$pr at ${head:0:7}: $why"
      fi
      # Sleep mode once more, the last thing before the send: the gate just asked read GitHub under
      # its own budget, and this Mac can have gone to sleep meanwhile (see bypass_sleep).
      bypass_sleep again
      # Sent with the token GitHub was asked about (bypass_author), never one fetched again now:
      # the account compared with who opened the pull request is the account this merges as
      # (claude-config#3571). bypass_judge returns 0 only with that token in hand: bypass_author
      # stops when gh gives none.
      say "Sending the same merge $by_as, pinned to that head."
      tm_add tm_sent "$(now)"
      merge_out="$(GH_TOKEN="$by_tok" gh "${merge_argv[@]}" --admin --match-head-commit "$head" 2>&1)"; merge_rc=$?
      merge_settle && continue
      stop 1 "Stopped: GitHub did not merge #$pr at ${head:0:7} $by_as: ${merge_out:0:500} Nothing was merged."
    fi
    rv="$(printf '%s' "$after" | jq -r '.reviewDecision // ""' 2>/dev/null)"
    stop 1 "Stopped: gh pr merge did not merge #$pr at ${head:0:7}: ${merge_out:0:500} GitHub reads its review as ${rv:-not required}, not as an approving review still to come, so no bypass merge was considered. Nothing was merged."
  fi
  stop 1 "Stopped: gh pr merge did not merge #$pr at ${head:0:7}: ${merge_out:0:500}"
done
