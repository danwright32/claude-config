#!/usr/bin/env bash
# tools/ci-queue-wait.sh reads one workflow run's jobs, as GitHub's jobs API answers for them, and says
# how long each waited for a runner, on the run's summary page (claude-config#4355). The number of
# part jobs a run starts is worked out on each run now, so a run can ask for more runners than the
# account's plan runs at once, and the wait is where that would show.
#
# Driven against fixtures of that answer: every job started at once, one part that waited past the
# minute, a wait of exactly the minute, parts that ran one after another, a job with no start time,
# an answer that is not a list of jobs and one with no jobs in it. It reports; it never fails a run.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/ci-queue-wait.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.queuewait.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-queue-wait: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# job <name> <created second> <started second, or null> <completed second, or null>: one job of the
# API's answer, its times as seconds after 12:00:00 on 2026-12-03, which is how GitHub writes them.
job(){
  local t='def at(s): if s == null then null else (1796299200 + s | todate) end;'
  jq -nc --arg n "$1" --argjson c "$2" --argjson s "$3" --argjson e "$4" "$t"' {name: $n, created_at: at($c), started_at: at($s), completed_at: at($e)}'
}
jobs(){ # jobs <file> <job>... -> the answer, written to the file
  local f="$1"; shift
  printf '%s\n' "$@" | jq -s '{total_count: length, jobs: .}' > "$f"
}
run_tool(){ # run_tool <file> -> output in out, exit in rc
  out="$(bash "$TOOL" "$1" 2>&1)"; rc=$?
}

# Every job started within three seconds of being created: said, with no warning.
jobs "$TMPROOT/fast.json" "$(job deal 0 2 20)" "$(job 'suites part 1' 21 23 400)" "$(job 'suites part 2' 21 22 380)" \
  "$(job 'suites part 3' 21 24 420)" "$(job suite 421 423 null)"
run_tool "$TMPROOT/fast.json"
{ [ "$rc" -eq 0 ] && grep -q '5 jobs of this run waited a median 2s and at most 3s' <<< "$out" \
    && grep -q '3 part jobs, at most 3 running at once' <<< "$out" && ! grep -q '^::warning' <<< "$out"; } \
  && check "#4355 a run whose jobs all started at once says how long they waited, and warns of nothing" ok \
  || check "#4355 a run whose jobs all started at once says how long they waited, and warns of nothing" "rc=$rc: $out"

# One part set by the fixture to wait 95 seconds, not measured: a warning naming it, and the plain
# line too.
jobs "$TMPROOT/slow.json" "$(job deal 0 2 20)" "$(job 'suites part 1' 21 23 400)" "$(job 'suites part 2' 21 116 480)" "$(job suite 481 482 null)"
run_tool "$TMPROOT/slow.json"
{ [ "$rc" -eq 0 ] && grep -q '^::warning title=Jobs waited for a runner::' <<< "$out" && grep -q 'suites part 2 waited 95s' <<< "$out" \
    && grep -q 'at most 95s' <<< "$out" && ! grep -q 'suites part 1 waited' <<< "$out"; } \
  && check "#4355 a job that waited more than a minute for a runner is warned of by name, and only it" ok \
  || check "#4355 a job that waited more than a minute for a runner is warned of by name, and only it" "rc=$rc: $out"

# Exactly sixty seconds is not more than a minute; sixty one is.
jobs "$TMPROOT/sixty.json" "$(job 'suites part 1' 0 60 100)" "$(job 'suites part 2' 0 61 100)"
run_tool "$TMPROOT/sixty.json"
{ grep -q 'suites part 2 waited 61s' <<< "$out" && ! grep -q 'suites part 1 waited' <<< "$out"; } \
  && check "#4355 the warning starts past sixty seconds, not at it" ok \
  || check "#4355 the warning starts past sixty seconds, not at it" "$out"

# Parts that ran one after another were never two at once.
jobs "$TMPROOT/serial.json" "$(job 'suites part 1' 0 1 100)" "$(job 'suites part 2' 0 100 200)" "$(job 'suites part 3' 0 200 300)"
run_tool "$TMPROOT/serial.json"
grep -q '3 part jobs, at most 1 running at once' <<< "$out" \
  && check "#4355 parts that ran one after another are counted as one at once" ok \
  || check "#4355 parts that ran one after another are counted as one at once" "$out"

# A job with no start time has no wait anybody measured: named, never counted as no wait.
jobs "$TMPROOT/nostart.json" "$(job deal 0 2 20)" "$(job 'suites part 1' 21 null null)" "$(job 'suites part 2' 21 23 300)"
run_tool "$TMPROOT/nostart.json"
{ [ "$rc" -eq 0 ] && grep -q 'NOT MEASURED for suites part 1' <<< "$out" && grep -q '2 jobs of this run waited' <<< "$out"; } \
  && check "#4355 a job with no start time is named as not measured, and the rest are still said" ok \
  || check "#4355 a job with no start time is named as not measured, and the rest are still said" "rc=$rc: $out"

# An answer that is not a list of jobs, and one with none in it: not measured, and why.
printf 'gh: Server Error (HTTP 502)\n' > "$TMPROOT/broken.json"
run_tool "$TMPROOT/broken.json"
{ [ "$rc" -eq 0 ] && grep -q 'NOT MEASURED' <<< "$out" && grep -q 'HTTP 502' <<< "$out" && ! grep -q 'median' <<< "$out"; } \
  && check "#4355 an answer that is not a list of jobs is said as not measured, quoting it" ok \
  || check "#4355 an answer that is not a list of jobs is said as not measured, quoting it" "rc=$rc: $out"
printf '{"total_count":0,"jobs":[]}\n' > "$TMPROOT/none.json"
run_tool "$TMPROOT/none.json"
{ [ "$rc" -eq 0 ] && grep -q 'NOT MEASURED' <<< "$out" && grep -q 'no jobs' <<< "$out" && ! grep -q 'median' <<< "$out"; } \
  && check "#4355 an answer with no jobs in it is said as not measured, never as no wait" ok \
  || check "#4355 an answer with no jobs in it is said as not measured, never as no wait" "rc=$rc: $out"
run_tool "$TMPROOT/absent.json"
{ [ "$rc" -eq 0 ] && grep -q 'NOT MEASURED' <<< "$out"; } \
  && check "#4355 a file that is not there is said as not measured" ok \
  || check "#4355 a file that is not there is said as not measured" "rc=$rc: $out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
