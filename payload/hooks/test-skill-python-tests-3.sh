#!/usr/bin/env bash
# send-gate: scans skills/verification-guides/ skills/architecture-pass/ skills/regal-journey-edits/ skills/slack-alerts/ skills/coffee-profile/ skills/next-issue/ skills/orchestrate/ hooks/lib/skill-python-tests.py hooks/lib/skill-python-tests-harness.sh hooks/lib/skill-python-tests-pieces.py hooks/lib/skill-python-tests-pieces.tsv
# runs: hooks/lib/skill-python-tests.py over payload/skills
# Piece 3 of every skill's Python tests: the test files lib/skill-python-tests-pieces.tsv deals to
# piece 3 by their measured cost, run through lib/skill-python-tests-harness.sh (claude-config#5435).
# test-skill-python-tests.sh proves the runner and the harness can fail, and fails when a test file
# on disk is in no piece or in two, or when a piece's recorded cost is over a third of the ceiling.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_PY_RUNNER="$DIR/lib/skill-python-tests.py"
SKILL_PY_PIECES_FILE="$DIR/lib/skill-python-tests-pieces.tsv"
unset SKILL_PY_SKILLS
. "$DIR/lib/skill-python-tests-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/skill-python-tests-harness.sh is missing, so this piece cannot run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
skill_py_run_piece 3
