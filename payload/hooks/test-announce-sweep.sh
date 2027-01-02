#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not on PATH, so the read of merged announcements cannot be tested."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

out="$(node "$DIR/lib/announce-sweep.test.js" 2>&1)"
rc=$?
printf '%s\n' "$out" | grep -v '^SUITE-RESULT '
tally="$(printf '%s\n' "$out" | grep '^SUITE-RESULT ' | tail -n 1)"
if [ -z "$tally" ]; then
  echo "FAIL: lib/announce-sweep.test.js exited $rc without printing its tally."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
printf '%s\n' "$tally"
[ "$rc" -eq 0 ]
