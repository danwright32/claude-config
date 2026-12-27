#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
if ! command -v node >/dev/null 2>&1; then
  echo "SUITE-UNMEASURED node is not installed, so the morning's pickers could not be put through picker manners"
  exit 0
fi
if [ "$(node -p 'Boolean(process.features && process.features.typescript)' 2>/dev/null)" != true ]; then
  echo "SUITE-UNMEASURED node $(node --version 2>/dev/null || echo 'of an unknown version') cannot run TypeScript, so the morning's pickers could not be put through picker manners"
  exit 0
fi
out="$(node "$DIR/morning-pickers-real.ts" 2>&1)"; code=$?
printf '%s\n' "$out"
case "$out" in
  *"SUITE-RESULT passed="*) exit "$code" ;;
esac
echo "FAIL: the checks stopped before their result line (exit $code)"
printf 'SUITE-RESULT passed=0 failed=1\n'
exit 1
