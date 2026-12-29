#!/usr/bin/env bash
# send-gate: scans hooks/lib/brace-pair.sh hooks/check-style-guide.sh hooks/check-deferrals.sh hooks/linux-sections-before-push.sh hooks/amend-force-push-gate.sh hooks/env-print-gate.sh hooks/require-changelog-tag.sh hooks/lessons-merge-gate.sh hooks/pr-review-gate.sh hooks/design-score-gate.sh hooks/monitor-action-gate.sh hooks/no-session-link-in-comments.sh hooks/check-rtk-init.sh hooks/temp-worktree-gate.sh hooks/check-zsh-builtins.sh hooks/check-zsh-words.sh hooks/check-command-rules.sh
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/quoted-words-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/quoted-words-harness.sh is missing, so there is no table of hooks and nothing to ask them by. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

qw_ask_rows 4

qw_result
