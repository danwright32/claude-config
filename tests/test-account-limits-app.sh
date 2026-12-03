#!/usr/bin/env bash
# The account limits Mac app's Swift tests (apps/account-limits/AccountLimitsCoreTests), run by
# xcodebuild, unsigned, and judged by the counts in the result bundle rather than by a line of output.
# Also holds, from the project's own build settings, that a Debug build has its own bundle id and never
# runs lookups. The tests are not hosted by the app, so running them never starts the app.
#
# On Linux, or on a Mac without Xcode, the Swift tests cannot be measured, and the suite says so on a
# SUITE-PART-UNMEASURED line, never counting them as passed (L411).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/apps/account-limits/AccountLimits.xcodeproj"
# The fewest tests a whole run can hold; fewer means tests were lost, not passed (L288).
MIN_TESTS=392
# The snapshot test among them draws the full list's design frames to PNG files, offscreen. They go to
# the temporary directory unless TEST_RUNNER_ACCOUNT_LIMITS_SNAPSHOT_DIR names a folder, which
# xcodebuild hands to the tests as ACCOUNT_LIMITS_SNAPSHOT_DIR.

pass=0; fail=0
same(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: ${2:0:1500}"; echo "  actual:   ${3:0:1500}"; fi; }
differ(){ if [ "$2" != "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (both are '$2')"; fi; }

# --- Read from the project's files, so these hold on any machine.
PBX="$PROJECT/project.pbxproj"
SCHEME="$PROJECT/xcshareddata/xcschemes/AccountLimits.xcscheme"
same "no target is hosted by the app, so running the tests never starts it" "0" "$(grep -c 'TEST_HOST' "$PBX")"
same "the shared scheme tests the core's test target" "1" "$(grep -c 'BuildableName = "AccountLimitsCoreTests.xctest"' "$SCHEME")"
# The real login item service can add the app to Login Items, so only the app target may reach it:
# the core and its tests see it only through LoginItemService, and a test never adds a login item.
APPDIR="$ROOT/apps/account-limits"
same "nothing in the core or its tests imports ServiceManagement" "" "$(grep -rl -E '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+ServiceManagement' "$APPDIR/AccountLimitsCore" "$APPDIR/AccountLimitsCoreTests")"
same "the app target imports ServiceManagement, where the real service lives" "1" "$(grep -l -E '^import ServiceManagement' "$APPDIR/AccountLimits/"*.swift | wc -l | tr -d ' ')"

if [ "$(uname -s)" != Darwin ]; then
  echo "SUITE-PART-UNMEASURED the app's Swift tests and its build settings need macOS and Xcode, and this is $(uname -s)"
  printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]; exit
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if ! version="$(xcodebuild -version 2>/dev/null)" || [ -z "$version" ]; then
  echo "SUITE-PART-UNMEASURED the app's Swift tests and its build settings: there is no working Xcode at $DEVELOPER_DIR"
  printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]; exit
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Kept between runs, one per checkout, so an unchanged project builds incrementally.
DD="${ACCOUNT_LIMITS_DERIVED_DATA:-${TMPDIR:-/tmp}/account-limits-tests-dd-$(printf '%s' "$ROOT" | cksum | cut -d' ' -f1)}"

# --- Debug and Release, from the project's own settings.
setting(){ xcodebuild -project "$PROJECT" -target AccountLimits -configuration "$1" -showBuildSettings 2>/dev/null | sed -n "s/^[[:space:]]*$2 = //p" | sed -n 1p; }
debug_id="$(setting Debug PRODUCT_BUNDLE_IDENTIFIER)"
release_id="$(setting Release PRODUCT_BUNDLE_IDENTIFIER)"
differ "a Debug build has its own bundle id, so its own data folder" "$debug_id" "$release_id"
same "a Debug build's bundle id is the Release one marked debug" "$release_id.debug" "$debug_id"
same "a Debug build never runs lookups" "NO" "$(setting Debug ACCOUNT_LIMITS_RUNS_LOOKUPS)"
same "a Release build runs lookups" "YES" "$(setting Release ACCOUNT_LIMITS_RUNS_LOOKUPS)"

# --- The Swift tests.
log="$WORK/test.log"
xcodebuild test -project "$PROJECT" -scheme AccountLimits -destination platform=macOS \
  -derivedDataPath "$DD" -resultBundlePath "$WORK/tests.xcresult" CODE_SIGNING_ALLOWED=NO > "$log" 2>&1
rc=$?
summary="$(xcrun xcresulttool get test-results summary --path "$WORK/tests.xcresult" --compact 2>/dev/null)"
# The run's own counts, whose keys are followed by "finishTime" and "result"; the per device counts
# earlier in the summary are followed by other keys and are not read.
passed="$(printf '%s' "$summary" | sed -n 's/.*"passedTests":\([0-9][0-9]*\),"result".*/\1/p')"
failed="$(printf '%s' "$summary" | sed -n 's/.*"failedTests":\([0-9][0-9]*\),"finishTime".*/\1/p')"
if [ -z "$passed" ] || [ -z "$failed" ]; then
  fail=$((fail + 1))
  echo "FAIL: the result bundle gave no test counts (xcodebuild exit $rc)"
else
  same "xcodebuild test exits 0" "0" "$rc"
  same "no Swift test failed" "0" "$failed"
  [ $((passed + failed)) -ge "$MIN_TESTS" ] && pass=$((pass + 1)) \
    || { fail=$((fail + 1)); echo "FAIL: only $((passed + failed)) Swift tests ran, fewer than $MIN_TESTS"; }
  echo "Swift tests: $passed passed, $failed failed"
  if [ "$failed" != 0 ]; then grep -E 'Test .* recorded an issue' "$log" | sed -n 1,40p; fi
fi
# A test bundle that never compiled still leaves counts, of zero, so the reason is printed on the exit
# code and not on the counts.
if [ "$rc" -ne 0 ] || [ -z "$passed" ] || [ -z "$failed" ]; then
  echo "xcodebuild test exited $rc. The log's distinct error lines, first 20:"
  grep -E 'error:' "$log" | sort -u | sed -n 1,20p
  echo "The log's last 20 lines:"
  tail -20 "$log"
fi

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
