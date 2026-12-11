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
