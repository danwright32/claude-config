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

# THE SLOWEST WAIT, KEPT FOR THE CHECK OVER MAIN'S LAST RUNS (#4523). Given QUEUE_WAIT_RECORD, the
# slowest job's wait (its start less its creation, as the jobs API gives them) is written there for
# tools/ci-cold-cost-streak.sh to read back, and the summary says it was kept.
record_tool(){ # record_tool <answer file> <record file> -> output in out, exit in rc
  rm -f "$2"
  out="$(QUEUE_WAIT_RECORD="$2" bash "$TOOL" "$1" 2>&1)"; rc=$?
}
record_tool "$TMPROOT/slow.json" "$TMPROOT/rec-slow.txt"
{ [ "$rc" -eq 0 ] && [ "$(cat "$TMPROOT/rec-slow.txt" 2>/dev/null)" = "slowest-wait=95"$'\n'"slowest-job=suites part 2" ] \
    && grep -q 'kept for the check over main' <<< "$out"; } \
  && check "#4523 the slowest job's wait is kept in the record named, with the job's name, and the summary says so" ok \
  || check "#4523 the slowest job's wait is kept in the record named, with the job's name, and the summary says so" "rc=$rc, record: $(tr '\n' '|' < "$TMPROOT/rec-slow.txt" 2>&1), out: $out"
record_tool "$TMPROOT/serial.json" "$TMPROOT/rec-serial.txt"
grep -qx 'slowest-wait=200' "$TMPROOT/rec-serial.txt" 2>/dev/null \
  && check "#4523 the record holds the slowest wait of the run, not the first job's" ok \
  || check "#4523 the record holds the slowest wait of the run, not the first job's" "record: $(tr '\n' '|' < "$TMPROOT/rec-serial.txt" 2>&1)"
# A wait of no seconds is a reading too, never an absence.
jobs "$TMPROOT/nowait.json" "$(job deal 0 0 20)" "$(job 'suites part 1' 21 21 400)"
record_tool "$TMPROOT/nowait.json" "$TMPROOT/rec-nowait.txt"
grep -qx 'slowest-wait=0' "$TMPROOT/rec-nowait.txt" 2>/dev/null \
  && check "#4523 a run whose jobs waited no time keeps a reading of 0" ok \
  || check "#4523 a run whose jobs waited no time keeps a reading of 0" "record: $(tr '\n' '|' < "$TMPROOT/rec-nowait.txt" 2>&1)"
# A job with no start time may be the slowest, so the run keeps no reading, and says why.
record_tool "$TMPROOT/nostart.json" "$TMPROOT/rec-nostart.txt"
{ [ "$rc" -eq 0 ] && [ ! -e "$TMPROOT/rec-nostart.txt" ] && grep -q 'No wait is kept' <<< "$out"; } \
  && check "#4523 a run with a job that has no start time keeps no reading, and says so" ok \
  || check "#4523 a run with a job that has no start time keeps no reading, and says so" "rc=$rc, record there: $([ -e "$TMPROOT/rec-nostart.txt" ] && echo yes || echo no), out: $out"
record_tool "$TMPROOT/broken.json" "$TMPROOT/rec-broken.txt"
{ [ "$rc" -eq 0 ] && [ ! -e "$TMPROOT/rec-broken.txt" ] && grep -q 'No wait is kept' <<< "$out"; } \
  && check "#4523 an answer that is not a list of jobs keeps no reading, and says so" ok \
  || check "#4523 an answer that is not a list of jobs keeps no reading, and says so" "rc=$rc, record there: $([ -e "$TMPROOT/rec-broken.txt" ] && echo yes || echo no), out: $out"
# Without a record named, nothing is written and nothing is said of keeping.
run_tool "$TMPROOT/slow.json"
! grep -q 'kept' <<< "$out" \
  && check "#4523 with no record named the tool says nothing of keeping a reading" ok \
  || check "#4523 with no record named the tool says nothing of keeping a reading" "$out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
