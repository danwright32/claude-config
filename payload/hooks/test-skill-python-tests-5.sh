#!/usr/bin/env bash
# send-gate: scans skills/verification-guides/ skills/slack-alerts/ hooks/lib/skill-python-tests.py hooks/lib/skill-python-tests-harness.sh hooks/lib/skill-python-tests-pieces.py hooks/lib/skill-python-tests-pieces.tsv
# runs: hooks/lib/skill-python-tests.py over payload/skills
set -uo pipefail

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
skill_py_run_piece 5
