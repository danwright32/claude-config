#!/usr/bin/env bash
# tools/ci-free-runners.sh says how many part jobs a run of the tests workflow may start, from the
# jobs other runs of the repository hold or wait for when its deal is made (claude-config#4523): no
# more than the runners those jobs leave, never fewer than its floor, never more than the deal's cap,
# and the cap whenever the jobs could not be read, saying so.
#
# Driven against a fake gh that serves made up answers of the runs and jobs APIs.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/ci-free-runners.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

command -v jq > /dev/null 2>&1 || {
  echo "SUITE-NOT-RUN jq is not installed, so the tool's API reading cannot be exercised"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.freerunners.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-free-runners: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# The settings, read from the tool, each marked in its comment as a setting rather than a reading.
TOTAL="$(sed -n 's/^RUNNERS_TOTAL=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
FLOOR="$(sed -n 's/^RUNNERS_FLOOR=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
[ "$TOTAL/$FLOOR" = "20/9" ] \
  && check "#4523 the tool holds its two settings, 20 runners and a floor of 9 parts" ok \
  || check "#4523 the tool holds its two settings, 20 runners and a floor of 9 parts" "read '$TOTAL' and '$FLOOR' from $TOOL"
miss=""
for k in RUNNERS_TOTAL RUNNERS_FLOOR; do
  awk -v k="$k" '/^#/ { c = c $0 "\n"; next } index($0, k "=") == 1 { print c; exit } { c = "" }' "$TOOL" | grep -q 'not a measurement' \
    || miss="$miss $k;"
done
[ -z "$miss" ] && check "#4523 each setting's comment says it is a setting, not a measurement" ok \
  || check "#4523 each setting's comment says it is a setting, not a measurement" "no such words above:$miss"

# The fake gh. Every answer is a file in the case's folder, and a missing file is the API failing.
mkdir -p "$TMPROOT/bin"
cat > "$TMPROOT/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
serve(){ if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi; }
case "$1 $2" in
  "api repos/owner/repo/actions/runs?status=in_progress&per_page=100") serve runs-in_progress.json ;;
  "api repos/owner/repo/actions/runs?status=queued&per_page=100") serve runs-queued.json ;;
  "api repos/owner/repo/actions/runs/"*"/jobs?per_page=100&filter=latest") r="${2#repos/owner/repo/actions/runs/}"; serve "jobs-${r%%/*}.json" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$TMPROOT/bin/gh"

# runs <case> <status> <id:event:branch>...: the runs API's answer for that status.
runs(){
  local c="$TMPROOT/$1" st="$2" r
  shift 2
  mkdir -p "$c"
  for r in "$@"; do
    IFS=: read -r id ev br <<< "$r"
    jq -nc --argjson id "$id" --arg ev "$ev" --arg br "$br" '{id: $id, event: $ev, head_branch: $br, path: ".github/workflows/tests.yml"}'
  done | jq -s '{total_count: length, workflow_runs: .}' > "$c/runs-$st.json"
}
# jobs <case> <run> <in progress parts> <queued parts> <completed parts> [<other job>:<status>]...
jobs_of(){
  local c="$TMPROOT/$1" run="$2" ip="$3" q="$4" done_n="$5" n=0 extra st want
  shift 5
  mkdir -p "$c"
  # A counted loop, never seq, which on BSD counts down from 1 to 0 when asked for none.
  {
    for st in in_progress queued completed; do
      case "$st" in in_progress) want="$ip" ;; queued) want=$((ip + q)) ;; *) want=$((ip + q + done_n)) ;; esac
      while [ "$n" -lt "$want" ]; do n=$((n + 1)); jq -nc --arg n "suites part $n" --arg s "$st" '{name: $n, status: $s}'; done
    done
    for extra in "$@"; do jq -nc --arg n "${extra%%:*}" --arg s "${extra#*:}" '{name: $n, status: $s}'; done
  } | jq -s '{total_count: length, jobs: .}' > "$c/jobs-$run.json"
}
# free <case> [branch] [event]: the tool's stdout, then "exit <code>", for run 500 with a cap of 16.
free(){
  local out rc
  out="$(FAKE="$TMPROOT/$1" RUNNERS_GH="$TMPROOT/bin/gh" RUNNERS_REPO=owner/repo RUNNERS_RUN_ID=500 RUNNERS_CAP="${4-16}" \
    RUNNERS_BRANCH="${2-feat/mine}" RUNNERS_EVENT="${3-pull_request}" bash "$TOOL" 2> "$TMPROOT/$1.err")"; rc=$?
  printf '%s\nexit %s\n' "$out" "$rc"
}
answers(){ # answers <check name> <max parts> <a pattern the said line must match> <case> [branch] [event] [cap]
  local got
  got="$(free "$4" "${5-feat/mine}" "${6-pull_request}" "${7-16}")"
  # shellcheck disable=SC2254
  case "$got" in
    "max-parts=$2"$'\n'"runners-said="$3$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700) stderr: $(tr '\n' '|' < "$TMPROOT/$4.err" | cut -c1-300)" ;;
  esac
}

runs none in_progress; runs none queued
answers "#4523 with no other run going, a run deals up to its cap" 16 "Free runners: no job of another run was running or queued, so this run deals into at most its cap of 16 parts." none

# Another run holds 16 part jobs: 4 runners are left, under the floor, so the floor holds.
runs busy in_progress 400:pull_request:feat/other; runs busy queued
jobs_of busy 400 16 0 0 deal:completed
answers "#4523 another run's 16 part jobs leave 4 runners, under the floor, so the run deals into the floor's 9" 9 "Free runners: 16 job(s) of 1 other run(s) were running or queued (16 of them part jobs), leaving 4 of the 20 runners, fewer than the floor of 9 parts, so this run deals into at most 9 parts and those past 4 wait for a runner*" busy

runs some in_progress 400:pull_request:feat/other; runs some queued
jobs_of some 400 6 0 10 deal:completed
answers "#4523 another run's 6 part jobs leave 14 runners, and the run deals into at most 14" 14 "Free runners: 6 job(s) of 1 other run(s) were running or queued (6 of them part jobs), leaving 14 of the 20 runners, so this run deals into at most 14 parts, fewer than its cap of 16, so none of them waits for another run's*" some

runs few in_progress 400:pull_request:feat/other; runs few queued
jobs_of few 400 0 0 14 suite:in_progress
answers "#4523 a run leaving more runners than the cap deals up to the cap, and the fan in of another run is counted" 16 "Free runners: 1 job(s) of 1 other run(s) were running or queued (0 of them part jobs), leaving 19 of the 20 runners, so this run deals into at most its cap of 16 parts." few

# Queued jobs are waiting for runners as well: they are counted with the running ones.
runs queued-too in_progress 400:pull_request:feat/other; runs queued-too queued 401:pull_request:feat/third
jobs_of queued-too 400 3 5 0
jobs_of queued-too 401 0 0 0 deal:queued
answers "#4523 queued jobs, and jobs of a queued run, are counted with the running ones" 11 "Free runners: 9 job(s) of 2 other run(s) were running or queued (8 of them part jobs), leaving 11 of the 20 runners*" queued-too

# Jobs that are done, or waiting on an approval, hold no runner.
runs idle in_progress 400:pull_request:feat/other; runs idle queued
jobs_of idle 400 0 0 16 deal:completed gate:waiting
answers "#4523 jobs that completed or wait on an approval hold no runner and are not counted" 16 "Free runners: no job of another run was running or queued, so this run deals into at most its cap of 16 parts." idle

# This run's own deal is in progress while it reads: never counted against itself.
runs self in_progress 500:pull_request:feat/mine; runs self queued
jobs_of self 500 0 0 0 deal:in_progress
answers "#4523 the run reading is never counted against itself" 16 "Free runners: no job of another run was running or queued*" self

# An older run of the same branch and event is the one this run's concurrency group cancels: its
# jobs are going, not holding runners against this run.
runs superseded in_progress 450:pull_request:feat/mine; runs superseded queued
jobs_of superseded 450 16 0 0
answers "#4523 an older run of the same branch and event, which this run cancels, is not counted" 16 "Free runners: no job of another run was running or queued (1 run of feat/mine, which this run cancels, left out)*" superseded
answers "#4523 but on main, where nothing is canceled, the same run is counted" 9 "Free runners: 16 job(s) of 1 other run(s)*" superseded "" push
answers "#4523 and a run of the same branch from another event, in another concurrency group, is counted" 9 "Free runners: 16 job(s) of 1 other run(s)*" superseded feat/mine workflow_dispatch

# Several runs add up.
runs two in_progress 400:pull_request:feat/a 401:push:main; runs two queued
jobs_of two 400 4 0 0
jobs_of two 401 5 1 0
answers "#4523 the jobs of several other runs add up" 10 "Free runners: 10 job(s) of 2 other run(s) were running or queued (10 of them part jobs), leaving 10 of the 20 runners*" two

# EVERY READING IT CANNOT MAKE deals up to the cap as before, and says so.
runs no-list in_progress
answers "#4523 a list of runs that cannot be read deals up to the cap and says it was not measured" 16 "Free runners: NOT MEASURED, the list of queued runs could not be read*so this run deals into at most its cap of 16 parts, as it would without this read." no-list
runs no-jobs in_progress 400:pull_request:feat/other; runs no-jobs queued
answers "#4523 jobs of another run that cannot be read deal up to the cap and say so" 16 "Free runners: NOT MEASURED, the jobs of run 400 could not be read*as it would without this read." no-jobs
mkdir -p "$TMPROOT/garbled"; printf 'gh: Server Error (HTTP 502)\n' > "$TMPROOT/garbled/runs-in_progress.json"; runs garbled queued
answers "#4523 an answer that is not a list of runs deals up to the cap and says so" 16 "Free runners: NOT MEASURED, the list of in_progress runs is not a list of runs*" garbled
runs many in_progress 400:pull_request:feat/other; runs many queued
jobs_of many 400 1 0 0
jq '.total_count = 140' "$TMPROOT/many/runs-in_progress.json" > "$TMPROOT/many/x" && mv "$TMPROOT/many/x" "$TMPROOT/many/runs-in_progress.json"
answers "#4523 more runs than one page holds deals up to the cap and says so, never a count of some of them" 16 "Free runners: NOT MEASURED, 140 in_progress runs are more than the 100 one page holds*" many
jobs_of jobs-many 400 1 0 0
runs jobs-many in_progress 400:pull_request:feat/other; runs jobs-many queued
jq '.total_count = 130' "$TMPROOT/jobs-many/jobs-400.json" > "$TMPROOT/jobs-many/x" && mv "$TMPROOT/jobs-many/x" "$TMPROOT/jobs-many/jobs-400.json"
answers "#4523 a run with more jobs than one page holds deals up to the cap and says so" 16 "Free runners: NOT MEASURED, run 400 has 130 jobs, more than the 100 one page holds*" jobs-many
got="$(free none feat/mine pull_request "")"
case "$got" in
  "max-parts="$'\n'"runners-said=Free runners: NOT MEASURED, no cap was given"*$'\n'"exit 0") check "#4523 with no cap given it names no number of parts and says why" ok ;;
  *) check "#4523 with no cap given it names no number of parts and says why" "answered: $(tr '\n' '|' <<< "$got")" ;;
esac
# A cap under the floor is the cap: the floor never raises a run above what the deal allows.
answers "#4523 a cap under the floor is never raised to the floor" 4 "*leaving 4 of the 20 runners*4 parts*" busy feat/mine pull_request 4

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
