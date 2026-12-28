#!/usr/bin/env bash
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
