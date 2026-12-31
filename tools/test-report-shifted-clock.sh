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
  api\ */jobs*)
    [ "${STUB_GH_FAIL:-}" = jobs ] && exit 1
    jobs="${STUB_JOBS_JSON:-}"; [ -n "$jobs" ] || jobs='{"jobs":[]}'
    printf '%s' "$jobs" | jq -r "$jqx" ;;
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
  out="$(env PATH="$GHD:$PATH" GH_LOG="$GH_LOG" GH_REPO=o/r RUN_ID=7 RUN_URL=https://example.invalid/run/7 "$@" 2>&1)"; code=$?
}
# jobs_json <part>=<conclusion>...: the run's jobs as GitHub lists them, a deal job and one per part.
jobs_json(){
  local p out='{"name":"deal","conclusion":"success"}'
  for p in "$@"; do out="$out,{\"name\":\"suites part ${p%%=*}, a year ahead\",\"conclusion\":\"${p#*=}\"}"; done
  printf '{"jobs":[%s]}' "$out"
}
passed_part(){ printf '### Suites with the clock a year ahead (FAKETIME=+365d)\n\nEvery suite this part ran passed with the clock a year ahead.\n' > "$1"; }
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
has "... how the run ended" "The run ended: failed" "$body"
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
has "... saying no part ran, so no suite did" "No part ran, so no suite did" "$body"
has "... that the shift is not known" "Clock: not known, because no part said" "$body"
has "... and that the run was canceled, in so many words" "The run ended: canceled" "$body"
has "... from its first line" "The nightly run of every suite at a shifted clock was canceled on" "$body"
lacks "... never calling a canceled night failed" "failed on" "$body"
has "... nor in its title" "was canceled" "$(grep '^issue create' "$GH_LOG")"
has "the issue a failing night opens asks its open questions" "## Open questions" "$(report CONCLUSION=failure bash "$REPORT" failed "$R"; cat "$GH_LOG.body" 2>/dev/null)"

# A part that died before its suites wrote nothing, and is named from the run's own jobs.
D="$WORK/died"; mkdir -p "$D"; passed_part "$D/part-1.md"; passed_part "$D/part-3.md"
report CONCLUSION=failure STUB_JOBS_JSON="$(jobs_json 1=success 2=failure 3=success)" bash "$REPORT" failed "$D"
exits "a night with a part that left no summary is reported" 0 "$code" "$out"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "... reading the run's own jobs" "actions/runs/7/jobs" "$(cat "$GH_LOG")"
has "... naming the part that left none, and how its job ended, in words" "part-2 left no summary: its job failed" "$body"
has "... beside the parts whose suites all passed" "Every suite passed in part-1, part-3." "$body"
report CONCLUSION=failure STUB_GH_FAIL=jobs bash "$REPORT" failed "$D"
exits "jobs that cannot be listed still let the night be reported" 0 "$code" "$out"
has "... saying a part that left nothing cannot be named" "Which parts ran could not be read" "$(cat "$GH_LOG.body" 2>/dev/null)"

# A part stopped mid run (the job's time limit, a lost runner) has written its heading and nothing
# under it: that is no summary, and the part is named as stopped.
H="$WORK/heading"; mkdir -p "$H"; passed_part "$H/part-1.md"
printf '### Suites with the clock a year ahead (FAKETIME=+365d)\n\n' > "$H/part-2.md"
report CONCLUSION=failure STUB_JOBS_JSON="$(jobs_json 1=success 2=cancelled)" bash "$REPORT" failed "$H"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "a part that wrote only its heading is named as stopped, with how its job ended" "part-2 left no summary: its job was canceled" "$body"
lacks "... and its bare heading is not shown as if it were its summary" "part-2:" "$body"
report CONCLUSION=failure STUB_GH_FAIL=jobs bash "$REPORT" failed "$H"
has "... and with the jobs unreadable, it is named from the file alone" "part-2 left only its heading" "$(cat "$GH_LOG.body" 2>/dev/null)"

# A part whose job passed but whose summary did not arrive: the summary is what failed.
report CONCLUSION=failure STUB_JOBS_JSON="$(jobs_json 1=success 2=failure 3=success 4=success)" bash "$REPORT" failed "$D"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "a passed part whose summary is missing says its summary could not be read" "part-4's summary could not be read, though its job passed" "$body"
lacks "... never that its job ended success and its suites were not run" "ended success" "$body"

# Seventeen clean parts and one with many failing suites: the clean ones take one line, and the
# count of what was cut is the count of lines left out.
M="$WORK/many"; mkdir -p "$M"; jobs=()
for i in $(seq 1 17); do passed_part "$M/part-$i.md"; jobs+=("$i=success"); done
printf '### Suites with the clock a year ahead (FAKETIME=+365d)\n\nEach suite that failed or was stopped with the clock a year ahead, and each that failed run again at the real clock:\n\n' > "$M/part-18.md"
for i in $(seq 1 30); do echo "- test-$i.sh (t/test-$i.sh): fails at the real clock too"; done >> "$M/part-18.md"
report CONCLUSION=failure STUB_JOBS_JSON="$(jobs_json "${jobs[@]}" 18=failure)" bash "$REPORT" failed "$M"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "seventeen clean parts leave room for every failing suite of the last" "test-30.sh" "$body"
lacks "... so nothing is cut" "more lines" "$body"
for i in $(seq 31 120); do echo "- test-$i.sh (t/test-$i.sh): fails at the real clock too"; done >> "$M/part-18.md"
report CONCLUSION=failure STUB_JOBS_JSON="$(jobs_json "${jobs[@]}" 18=failure)" bash "$REPORT" failed "$M"
body="$(cat "$GH_LOG.body" 2>/dev/null)"
has "a flood of lines is capped, saying how many more" "more lines, on the run's own page" "$body"
lacks "... leaving the last out" "test-120.sh" "$body"
shown="$(printf '%s\n' "$body" | grep -c '^- test-')"
said="$(printf '%s\n' "$body" | sed -n 's/^\.\.\.and \([0-9]*\) more lines.*/\1/p')"
[ -n "$said" ] && [ $((shown + said)) -eq 120 ] && ok || bad "... and the lines it says it left out are the lines it left out" "shown $shown, said ${said:-nothing}"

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
# Judged at the instant the daily watch is scheduled for, both schedules read from the workflows
# themselves, so a move of either one is judged as it will run.
cron_of(){ sed -n "s/^ *- cron: '\([0-9]*\) \([0-9]*\) \* \* \*'.*/\2 \1/p" "$ROOT/.github/workflows/$1" | sed -n 1p; }
read -r night_h night_m <<< "$(cron_of shifted-clock.yml)"
read -r watch_h watch_m <<< "$(cron_of mods-on-newest-claude-code.yml)"
[ -n "${night_m:-}" ] && [ -n "${watch_m:-}" ] && ok || bad "both schedules are read from their workflows" "night '${night_h:-}:${night_m:-}', watch '${watch_h:-}:${watch_m:-}'"
DAY=1797033600   # a midnight UTC
HOUR=3600
NIGHT=$((DAY + 10#${night_h:-0} * HOUR + 10#${night_m:-0} * 60))
T=$((DAY + 10#${watch_h:-0} * HOUR + 10#${watch_m:-0} * 60))
[ "$T" -le "$NIGHT" ] && T=$((T + 86400))
COMMITS="[{\"commit\":{\"committer\":{\"date\":\"$(iso $((T - 20 * 24 * HOUR)))\"}}}]"
runs_at(){ printf '{"workflow_runs":[{"created_at":"%s"}]}' "$(iso "$1")"; }
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((NIGHT + 120)))" bash "$REPORT" absent
exits "at the watch's own instant, a night that ran succeeds" 0 "$code" "$out"
! grep -q '^issue' "$GH_LOG" && ok || bad "... posting nothing" "$(cat "$GH_LOG")"
has "... reading the scheduled runs alone" "actions/workflows/shifted-clock.yml/runs?event=schedule" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((T - 600)))" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "... as does a night GitHub started late, minutes before the watch" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((NIGHT - 86400 + 120)))" STUB_LIST_JSON='[]' bash "$REPORT" absent
exits "one night missed is said at the watch's next run" 0 "$code" "$out"
create="$(grep '^issue create' "$GH_LOG")"; body="$(cat "$GH_LOG.body" 2>/dev/null)"
[ -n "$create" ] && ok || bad "... opening the issue" "$(cat "$GH_LOG")"
has "... titled by when it last ran" "has not run since $(TZ=America/New_York python3 -c 'import sys, time; print(time.strftime("%Y-%m-%d", time.localtime(int(sys.argv[1]))))' $((NIGHT - 86400 + 120)))" "$create"
has "... in Eastern time" " ET" "$create"
has "... its body carrying the one marker" "<!-- shifted-clock-night -->" "$body"
has "... naming the night it missed" "did not run at its scheduled time, $(TZ=America/New_York python3 -c 'import sys, time; print(time.strftime("%Y-%m-%d", time.localtime(int(sys.argv[1]))))' "$NIGHT")" "$body"
has "... asking its open questions" "## Open questions" "$body"
report SHIFTED_CLOCK_REPORT_NOW=$((T + 3 * HOUR)) STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((NIGHT - 86400 + 120)))" STUB_LIST_JSON='[]' bash "$REPORT" absent
grep -q '^issue create' "$GH_LOG" && ok || bad "... and by a watch GitHub started hours late" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((NIGHT - 86400 + 120)))" STUB_LIST_JSON="$OPEN" bash "$REPORT" absent
grep -q '^issue comment 61 ' "$GH_LOG" && ! grep -q '^issue create' "$GH_LOG" && ok || bad "... and with the issue open, commented on it" "$(cat "$GH_LOG")"
has "... saying the night is still missing" "Still no night" "$(cat "$GH_LOG.comment" 2>/dev/null)"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="$COMMITS" bash "$REPORT" absent
grep -q '^issue create' "$GH_LOG" && ok || bad "a workflow that never ran on its schedule, changed long ago, is reported" "$(cat "$GH_LOG")"
has "... saying it never ran since it changed" "has not run on its schedule since" "$(cat "$GH_LOG.body" 2>/dev/null)"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="[{\"commit\":{\"committer\":{\"date\":\"$(iso $((T - HOUR)))\"}}}]" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "a workflow merged after its night was due, before its first night, is not reported" "$(cat "$GH_LOG")"
report SHIFTED_CLOCK_REPORT_NOW=$T STUB_COMMITS_JSON="[{\"commit\":{\"committer\":{\"date\":\"$(iso $((T - HOUR)))\"}}}]" STUB_RUNS_JSON="$(runs_at $((T - 50 * HOUR)))" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "... nor one changed since its night was due" "$(cat "$GH_LOG")"
# A night scheduled minutes before the watch is given the hour to start, and the night before it is
# the one judged; seen through a schedule of its own.
SOON="$WORK/soon.yml"
printf "on:\n  schedule:\n    - cron: '%s %s * * *'\n" $(((T - 600) % 3600 / 60)) $(((T - 600) % 86400 / 3600)) > "$SOON"
report SHIFTED_CLOCK_REPORT_NOW=$T SHIFTED_CLOCK_WORKFLOW_FILE="$SOON" STUB_COMMITS_JSON="$COMMITS" STUB_RUNS_JSON="$(runs_at $((T - 86400 - 300)))" bash "$REPORT" absent
! grep -q '^issue' "$GH_LOG" && ok || bad "a night due minutes ago is not yet missed" "$(cat "$GH_LOG")"
printf "on:\n  schedule:\n    - cron: '*/30 * * * *'\n" > "$WORK/odd.yml"
report SHIFTED_CLOCK_REPORT_NOW=$T SHIFTED_CLOCK_WORKFLOW_FILE="$WORK/odd.yml" STUB_COMMITS_JSON="$COMMITS" bash "$REPORT" absent
[ "$code" -eq 1 ] && ! grep -q '^issue' "$GH_LOG" && ok || bad "a schedule that is not once a day fails the run, posting nothing" "exit=$code gh: $(cat "$GH_LOG") $out"
has "... saying it cannot judge it" "is not once a day" "$out"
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
