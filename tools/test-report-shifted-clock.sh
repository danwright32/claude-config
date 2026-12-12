#!/usr/bin/env bash
# Tests for tools/report-shifted-clock.sh, against a stand in gh: a failing night opens one issue or
# comments on the open one, a clean night asks GitHub nothing, and a night that did not run is said
# when the daily run of the mods asks. And tools/lib/nightly-issue.sh, which the mods' own report
# shares, through it.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
REPORT="$DIR/report-shifted-clock.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/report-shifted-clock.XXXXXXXX")" || WORK=""
case "${WORK%/}" in ''|/) echo "FAIL: no throwaway folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1 ;; esac
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; [ -z "${2:-}" ] || echo "  ${2:0:3000}"; }
has(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1" "expected to contain [$2], got: $3"; fi; }
lacks(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1" "expected NOT to contain [$2], got: $3"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then ok; else bad "$1" "exit $3, expected $2: $4"; fi; }

GHD="$WORK/gh-bin"; mkdir -p "$GHD"; GH_LOG="$WORK/gh.log"
cat > "$GHD/gh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$GH_LOG"
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
jqx=""; for a in "$@"; do [ "${prev:-}" = --jq ] && jqx="$a"; prev="$a"; done
case "$1 $2" in
  "issue list")
    [ "${STUB_GH_FAIL:-}" = list ] && exit 1
    printf '%s' "${STUB_LIST_JSON:-[]}" | jq -r "$jqx" ;;
  "issue comment")
    [ "${STUB_GH_FAIL:-}" = comment ] && exit 1
    while [ $# -gt 0 ]; do [ "$1" = --body-file ] && cp "$2" "$GH_LOG.comment"; shift; done ;;
  "issue create")
    [ "${STUB_GH_FAIL:-}" = create ] && exit 1
    while [ $# -gt 0 ]; do [ "$1" = --body-file ] && cp "$2" "$GH_LOG.body"; shift; done
    echo "https://github.com/o/r/issues/88" ;;
  api\ *commits*)
    [ "${STUB_GH_FAIL:-}" = commits ] && exit 1
    printf '%s' "${STUB_COMMITS_JSON:-[]}" | jq -r "$jqx" ;;
  api\ *runs*)
    [ "${STUB_GH_FAIL:-}" = runs ] && exit 1
    runs="${STUB_RUNS_JSON:-}"; [ -n "$runs" ] || runs='{"workflow_runs":[]}'
    printf '%s' "$runs" | jq -r "$jqx" ;;
  *) exit 4 ;;
esac
STUB
chmod +x "$GHD/gh"
export GHA_FAKE_LOG_LIB="$ROOT/payload/hooks/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$WORK/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true

report(){   # env words, then the command and its arguments -> out, code; what gh was asked in GH_LOG
  : > "$GH_LOG"; rm -f "$GH_LOG.body" "$GH_LOG.comment"
  out="$(env PATH="$GHD:$PATH" GH_LOG="$GH_LOG" GH_REPO=o/r RUN_URL=https://example.invalid/run/7 "$@" 2>&1)"; code=$?
}
iso(){ python3 -c 'import sys, time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(int(sys.argv[1]))))' "$1"; }

# ---- a night's result ----
R="$WORK/reports"; mkdir -p "$R"
printf '### Suites with the clock a year ahead (FAKETIME=+365d)\n\nEach suite that failed or was stopped with the clock a year ahead, and each that failed run again at the real clock:\n\n- test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock, so it is tied to the date\n' > "$R/part-3.md"
OPEN='[{"number":4,"body":"other"},{"number":61,"body":"intro\n<!-- shifted-clock-night -->\nmore"}]'
report CONCLUSION=success bash "$REPORT" failed "$R"
exits "a clean night succeeds" 0 "$code" "$out"
[ ! -s "$GH_LOG" ] && ok || bad "... asking GitHub nothing and posting nothing" "$(cat "$GH_LOG")"
report CONCLUSION=success STUB_LIST_JSON="$OPEN" bash "$REPORT" failed "$R"
[ ! -s "$GH_LOG" ] && ok || bad "... even with the issue still open" "$(cat "$GH_LOG")"

report CONCLUSION=failure STUB_LIST_JSON='[{"number":4,"body":"other"}]' bash "$REPORT" failed "$R"
exits "a failing night with no issue open succeeds" 0 "$code" "$out"
create="$(grep '^issue create' "$GH_LOG")"; body="$(cat "$GH_LOG.body" 2>/dev/null)"
[ -n "$create" ] && ! grep -q '^issue comment' "$GH_LOG" && ok || bad "... opening one issue" "$(cat "$GH_LOG")"
has "... listing the open issues by the label it opens them with" "issue list --state open --label ci" "$(cat "$GH_LOG")"
for want in '--label priority-p1' '--label bug' '--label ci' '--milestone Ungrouped' 'Suites fail with the clock moved'; do
  has "... opened as [$want]" "$want" "$create"
done
has "... its body carrying the marker the next night finds it by" "<!-- shifted-clock-night -->" "$body"
has "... naming the shift, as the parts named it" "Clock: a year ahead" "$body"
has "... how the run ended" "The run ended: failure" "$body"
has "... the run" "https://example.invalid/run/7" "$body"
has "... and each suite the part named, in its words" "test-dated.sh (b/test-dated.sh): fails with the clock a year ahead and passes at the real clock" "$body"
has "... under the part that named it" "part-3:" "$body"

report CONCLUSION=failure STUB_LIST_JSON="$OPEN" bash "$REPORT" failed "$R"
exits "a failing night with the issue open succeeds" 0 "$code" "$out"
grep -q '^issue comment 61 ' "$GH_LOG" && ! grep -q '^issue create' "$GH_LOG" && ok || bad "... commenting on it and opening no second" "$(cat "$GH_LOG")"
has "... with what the parts said" "test-dated.sh (b/test-dated.sh)" "$(cat "$GH_LOG.comment" 2>/dev/null)"

E="$WORK/empty"; mkdir -p "$E"
report CONCLUSION=cancelled bash "$REPORT" failed "$E"
exits "a night that ended before any part said anything is reported too" 0 "$code" "$out"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "... saying no part left a summary, so nothing ran" "No part left a summary" "$body"
has "... that the shift is not known" "Clock: not known, because no part said" "$body"
has "... and how the run ended" "The run ended: cancelled" "$body"

M="$WORK/many"; mkdir -p "$M"
for i in $(seq 1 120); do echo "test-$i.sh (t/test-$i.sh): fails at the real clock too"; done > "$M/part-1.md"
report CONCLUSION=failure bash "$REPORT" failed "$M"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "a flood of lines is capped, saying how many more" "more lines, on the run's own page" "$body"
lacks "... leaving the last out" "test-120.sh" "$body"

report CONCLUSION=failure STUB_GH_FAIL=list bash "$REPORT" failed "$R"
[ "$code" -eq 1 ] && ! grep -qE '^issue (create|comment)' "$GH_LOG" && ok || bad "open issues that cannot be listed fail the run, posting nothing rather than a second issue" "exit=$code gh: $(cat "$GH_LOG")"
report CONCLUSION=failure STUB_GH_FAIL=create bash "$REPORT" failed "$R"
exits "an issue that cannot be opened fails the run" 1 "$code" "$out"
has "... saying so" "could not open the issue" "$out"
report CONCLUSION=failure STUB_LIST_JSON="$OPEN" STUB_GH_FAIL=comment bash "$REPORT" failed "$R"
exits "a comment that cannot be made fails the run" 1 "$code" "$out"
report bash "$REPORT" failed "$R"
exits "a report with no conclusion is refused" 2 "$code" "$out"
report bash "$REPORT"
exits "no command is refused" 2 "$code" "$out"

# ---- a night that did not run ----
T=1797100000
HOUR=3600
COMMITS="[{\"commit\":{\"committer\":{\"date\":\"$(iso $((T - 20 * 24 * HOUR)))\"}}}]"
runs_at(){ printf '{"workflow_runs":[{"created_at":"%s"}]}' "$(iso "$1")"; }
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((T - 3 * HOUR)))" bash "$REPORT" absent
exits "a night that ran three hours ago succeeds" 0 "$code" "$out"
! grep -q '^issue' "$GH_LOG" && ok || bad "... posting nothing" "$(cat "$GH_LOG")"
has "... reading the scheduled runs alone" "actions/workflows/shifted-clock.yml/runs?event=schedule" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((T - 30 * HOUR + 60)))" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "... as does one just inside thirty hours, a late start allowed for" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((T - 31 * HOUR)))" STUB_LIST_JSON='[]' bash "$REPORT" absent
exits "a night missed is reported" 0 "$code" "$out"
create="$(grep '^issue create' "$GH_LOG")"; body="$(cat "$GH_LOG.body" 2>/dev/null)"
[ -n "$create" ] && ok || bad "... opening the issue" "$(cat "$GH_LOG")"
has "... titled by when it last ran" "has not run since $(TZ=America/New_York python3 -c 'import sys, time; print(time.strftime("%Y-%m-%d", time.localtime(int(sys.argv[1]))))' $((T - 31 * HOUR)))" "$create"
has "... in Eastern time" " ET" "$create"
has "... its body carrying the one marker" "<!-- shifted-clock-night -->" "$body"
has "... saying how long" "has not run for more than 30 hours" "$body"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((T - 31 * HOUR)))" STUB_LIST_JSON="$OPEN" bash "$REPORT" absent
grep -q '^issue comment 61 ' "$GH_LOG" && ! grep -q '^issue create' "$GH_LOG" && ok || bad "... and with the issue open, commented on it" "$(cat "$GH_LOG")"
has "... saying the night is still missing" "Still no night" "$(cat "$GH_LOG.comment" 2>/dev/null)"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" bash "$REPORT" absent
grep -q '^issue create' "$GH_LOG" && ok || bad "a workflow that never ran on its schedule, changed long ago, is reported" "$(cat "$GH_LOG")"
has "... saying it never ran since it changed" "has not run on its schedule since" "$(cat "$GH_LOG.body" 2>/dev/null)"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="[{\"commit\":{\"committer\":{\"date\":\"$(iso $((T - 10 * HOUR)))\"}}}]" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "a workflow merged ten hours ago, before its first night, is not reported" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="[{\"commit\":{\"committer\":{\"date\":\"$(iso $((T - 5 * HOUR)))\"}}}]" STUB_RUNS_JSON="$(runs_at $((T - 50 * HOUR)))" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "... nor one changed since its last night" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON='[]' bash "$REPORT" absent
exits "a workflow not on the default branch has no night to watch" 0 "$code" "$out"
! grep -q '^issue' "$GH_LOG" && ok || bad "... and posts nothing" "$(cat "$GH_LOG")"
has "... saying so" "not on the default branch" "$out"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_GH_FAIL=commits bash "$REPORT" absent
[ "$code" -eq 1 ] && ! grep -q '^issue' "$GH_LOG" && ok || bad "a history that cannot be read fails the run, posting nothing" "exit=$code gh: $(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_GH_FAIL=runs bash "$REPORT" absent
[ "$code" -eq 1 ] && ! grep -q '^issue' "$GH_LOG" && ok || bad "runs that cannot be listed fail the run, posting nothing" "exit=$code gh: $(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=yesterday bash "$REPORT" absent
exits "a clock that is not an epoch second is refused" 2 "$code" "$out"

[ -x "$REPORT" ] && ok || bad "tools/report-shifted-clock.sh is executable"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
