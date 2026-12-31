#!/usr/bin/env bash
# send-gate: scans hooks/lib/brace-pair.sh hooks/require-tests-before-push.sh hooks/check-duplication.sh hooks/check-bundle-budget.sh hooks/pr-review-push-gate.sh hooks/no-verify-gate.sh hooks/design-score-gate.sh hooks/require-verification-run.sh hooks/block-red-merge.sh hooks/check-closing-merge.sh hooks/check-work-names-merge.sh hooks/review-before-pr-gate.sh hooks/check-gh-watch-interval.sh hooks/stacked-branch-delete-gate.sh hooks/db-write-ask.sh hooks/check-zsh-words.sh hooks/superseded-rerun-gate.sh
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

qw_ask_rows 2

qw_result
