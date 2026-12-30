#!/bin/bash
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
check(){
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v node >/dev/null 2>&1; then
  echo "SUITE-UNMEASURED node is not installed, so sleep mode's reading of a command could not be run"
  exit 0
fi
if ! command -v git >/dev/null 2>&1; then
  echo "SUITE-UNMEASURED git is not installed, so no form could be run against it"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
printf 'const one: number = 1\nconsole.log(one)\n' > "$TMP/can-run.ts"
if [ "$(node --experimental-strip-types --no-warnings "$TMP/can-run.ts" 2>/dev/null)" != 1 ]; then
  echo "SUITE-UNMEASURED this Node ($(node --version 2>&1)) cannot run a .ts file, so sleep mode's reading of a command could not be run"
  exit 0
fi

AT_LEAST=140
out="$(node --experimental-strip-types --no-warnings "$DIR/sleep-night-forms.mjs" "$ROOT" 2>"$TMP/run.err")"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "sleep mode's reading ran under node against real git" "exit=$rc err=$(head -c 2000 "$TMP/run.err") out=$(printf '%s' "$out" | tail -n 5)"
else
  n=0; counted=
  while IFS=$'\t' read -r name verdict; do
    [ -n "$name" ] || continue
    if [ "$name" = NOTE ]; then echo "note: $verdict"; continue; fi
    if [ "$name" = COUNT ]; then counted="$verdict"; continue; fi
    n=$((n + 1))
    check "$name" "$verdict"
  done <<EOF
$out
EOF
  if [ "$counted" = "$n" ] && [ "$n" -ge "$AT_LEAST" ]; then
    check "every reading the run made was read here, and at least $AT_LEAST were made" ok
  else
    check "every reading the run made was read here, and at least $AT_LEAST were made" "the run counted ${counted:-nothing} and $n were read"
  fi
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
