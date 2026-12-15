#!/usr/bin/env bash
#
# reuse-outcome.sh: the one pattern for the line a check prints when it stood on an earlier green run
# of the same tree rather than running its suites again (claude-config#4772). Sourced, never run.
#
# The reuse step of every repository prints that line, and two readers match it: merge-when-ready.sh,
# to find which run the checks at a head reused (ut_follow_reuse), and lib/merge-ahead.sh, to judge
# whether the real head after an update stood on the run the merge line started ahead of its turn
# (after-update). One pattern, so the two readers can never disagree about what a reuse looks like.
#
#   REUSE_OUTCOME_RE   a bash regular expression. Its groups are: 1 the tree, 2 the repository
#                      (owner/name), 3 the run id it reused, 4 the commit that run tested.
REUSE_OUTCOME_RE='NOT RUN AGAIN\. Tree ([0-9a-f]{40}) already passed in run https://github\.com/([^[:space:]/]+/[^[:space:]/]+)/actions/runs/([0-9]+) on commit ([0-9a-f]{40})'
#
# OBSERVE MODE (claude-config#5126). A repository may keep its reuse switched off while it judges
# what reuse would do: every job then runs, and its decide job prints one line saying so, which
# names the run its jobs would have stood on when there is one. lib/merge-ahead.sh reads it
# (after-update), so a run in full there is told from reuse that is on and failed to carry a pass
# over. Both patterns match within one line of a log, never across two.
#
#   REUSE_OFF_RE       matches the line's opening, which every form of it has: reuse is switched
#                      off there, whatever else the line says. What stands between "Reuse is
#                      switched off" and ", so every job runs." is the repository's to word (which
#                      switch, for which kind of runner), so anything on that line is taken. No groups.
#   REUSE_OBSERVED_RE  matches the form that names a run. Its groups are REUSE_OUTCOME_RE's: 1 the
#                      tree, 2 the repository, 3 the run id it would have reused, 4 that run's commit.
_reuse_nl=$'\n'
REUSE_OFF_RE='Reuse is switched off[^'"$_reuse_nl"']*, so every job runs\.'
REUSE_OBSERVED_RE="$REUSE_OFF_RE"' With it on, these jobs would not run: [A-Za-z0-9_, -]+\. Tree ([0-9a-f]{40}) already passed in run https://github\.com/([^[:space:]/]+/[^[:space:]/]+)/actions/runs/([0-9]+) on commit ([0-9a-f]{40})'
unset _reuse_nl
