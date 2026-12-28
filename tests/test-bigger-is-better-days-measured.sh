#!/bin/bash
# The bigger is better guard's own tests name the day their clock starts on outright, as T0_DAY in
# payload/mods/bigger-is-better/tests/world.ts, and that day is right only where the machine's time
# zone puts the clock's start on it. A test cannot set the zone, so world.ts's daysMeasured() reads
# it and fails the whole file as UNMEASURED where the day would be one off (L411). A test file that
# names T0_DAY and never calls it fails on such a machine as though the guard were wrong.
#   - The scan: every .ts file directly under the mod's tests/ but world.ts, which defines both,
#     that names T0_DAY calls daysMeasured() on a line of its own, at the top level of the file.
#   - At least one file names T0_DAY, so a scan that matched nothing cannot pass for one that found
#     nothing (L100).
#   - A file naming T0_DAY with no such call, planted in a copy of the folder, is found by the same
#     scan in this same run, and one that calls it is not (L1).
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

TESTS="$ROOT/payload/mods/bigger-is-better/tests"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-days-measured.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# The files in the folder given, world.ts apart, that name T0_DAY: each as "<name> unguarded" where
# no line of it is the call daysMeasured() alone, or "<name> guarded" where one is.
naming(){   # $1 = the tests folder
  find "$1" -maxdepth 1 -name '*.ts' -type f | sort | while IFS= read -r f; do
    [ "${f##*/}" = world.ts ] && continue
    grep -q -w 'T0_DAY' "$f" || continue
    if grep -q -x 'daysMeasured()' "$f"; then echo "${f##*/} guarded"; else echo "${f##*/} unguarded"; fi
  done
}

found="$(naming "$TESTS")"
named_count="$(printf '%s\n' "$found" | grep -c -v '^$')"
unguarded="$(printf '%s\n' "$found" | grep ' unguarded$' | tr '\n' ' ')"
[ "$named_count" -gt 0 ] && check "at least one of the mod's test files names T0_DAY, so the scan below saw something" ok || check "at least one of the mod's test files names T0_DAY, so the scan below saw something" "no file under $TESTS names T0_DAY"
[ -z "$unguarded" ] && check "every test file of the mod that names T0_DAY calls daysMeasured() at its top level" ok || check "every test file of the mod that names T0_DAY calls daysMeasured() at its top level" "these name T0_DAY with no daysMeasured() call, so on a machine whose zone puts the test clock on another day they fail as though the guard were wrong: $unguarded"

# The same scan, seen to fail on a planted file in a copy of the folder.
cp "$TESTS"/*.ts "$TMP"/
printf '%s\n' "import { T0_DAY } from './world.ts'" "const day = T0_DAY" >"$TMP/planted-unguarded.test.ts"
printf '%s\n' "import { T0_DAY, daysMeasured } from './world.ts'" "daysMeasured()" "const day = T0_DAY" >"$TMP/planted-guarded.test.ts"
planted="$(naming "$TMP" | grep 'planted' | tr '\n' ' ')"
[ "$planted" = "planted-guarded.test.ts guarded planted-unguarded.test.ts unguarded " ] && check "a planted test file naming T0_DAY with no daysMeasured() call is found by the same scan, and one that calls it is not" ok || check "a planted test file naming T0_DAY with no daysMeasured() call is found by the same scan, and one that calls it is not" "the scan read the planted files as: $planted"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
