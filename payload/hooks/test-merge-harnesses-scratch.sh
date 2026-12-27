#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/harness-scratch.XXXXXX")" && [ -d "$SCRATCH" ] || {
  echo "FAIL: $(basename "$0"): no scratch folder could be made, so there is nowhere to stand the harnesses. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
trap 'rm -rf "$SCRATCH"' EXIT
passed=0; failed=0
pass() { passed=$((passed + 1)); }
fail() { failed=$((failed + 1)); echo "  FAIL: $1"; }

echo "merge harnesses: a scratch folder that cannot be made is refused, never taken to be the folder the suite stands in (#5662)"

stand() { here="$SCRATCH/$1"; mkdir -p "$here"; : > "$here/keep"; }
judge() {
  if [ -e "$here/keep" ]; then pass; else fail "$1, with no scratch folder to make, removed the folder the suite stood in: $out"; fi
  if [ "$rc" -ne 0 ] && [[ "$out" == *"Refusing to run"* ]] && [[ "$out" != *sourced* ]]; then pass; else fail "$1, with no scratch folder to make, did not refuse to run (exit $rc): $out"; fi
  if [[ "$out" == *"SUITE-RESULT passed=0 failed=1"* ]]; then pass; else fail "$1, with no scratch folder to make, gave no result line the runner reads: $out"; fi
}
stand script-route
out="$(cd "$here" && export TMPDIR="$here/no-such-folder" && . "$HOOK_DIR/lib/merge-script-route-harness.sh" && echo sourced 2>&1)"; rc=$?
judge merge-script-route-harness.sh
stand push-route
out="$(cd "$here" && export TMPDIR="$here/no-such-folder" && . "$HOOK_DIR/lib/merge-push-route-harness.sh" && echo sourced 2>&1)"; rc=$?
judge merge-push-route-harness.sh
stand ahead-line
out="$(cd "$here" && export TMPDIR="$here/no-such-folder" MA="$HOOK_DIR/lib/merge-ahead.sh" && . "$HOOK_DIR/lib/merge-ahead-line-harness.sh" && echo sourced 2>&1)"; rc=$?
judge merge-ahead-line-harness.sh

echo "merge harnesses: a merge line helper that cannot be read is named as that, never as the harness gone (#5662)"

out="$(MERGE_AHEAD_UNDER_TEST="$SCRATCH/no-such-helper.sh" bash "$HOOK_DIR/test-merge-ahead-line-kills-record.sh" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && [[ "$out" == *"no-such-helper.sh"* ]]; then pass; else fail "a suite handed a helper that cannot be read did not refuse naming it (exit $rc): $out"; fi
if [[ "$out" != *"merge-ahead-line-harness.sh is missing"* ]]; then pass; else fail "a suite handed a helper that cannot be read says its harness is missing: $out"; fi
if [ "$(printf '%s\n' "$out" | grep -c '^SUITE-RESULT ')" = 1 ]; then pass; else fail "a suite handed a helper that cannot be read did not give one result line: $out"; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
