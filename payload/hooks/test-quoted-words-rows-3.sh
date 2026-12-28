#!/usr/bin/env bash
# send-gate: scans hooks/lib/brace-pair.sh hooks/simplify-before-push.sh hooks/check-public-assets.sh hooks/lessons-advisory.sh hooks/check-work-names-publish.sh hooks/no-verify-gate.sh hooks/pr-review-gate.sh hooks/check-work-names-merge.sh hooks/design-score-gate.sh hooks/lessons-merge-gate.sh hooks/require-issue-fields.sh hooks/check-gh-view-comments.sh hooks/temp-worktree-gate.sh hooks/check-wrapped-commands.sh hooks/check-zsh-words.sh hooks/check-command-rules.sh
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

qw_ask_rows 3

qw_result
