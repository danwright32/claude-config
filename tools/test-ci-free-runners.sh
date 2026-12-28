#!/usr/bin/env bash
# tools/ci-free-runners.sh says how many part jobs a run of the tests workflow may start, from the
# jobs other runs of the repository hold or wait for when its deal is made (claude-config#4523): the
# number of parts, from a floor worked out from what the run dealt up to the deal's cap, whose run
# should end soonest, a part past the free runners ending after it waits for one; and the cap
# whenever the jobs could not be read, saying so.
#
# Driven against a fake gh that serves made up answers of the runs and jobs APIs, at a set time.
# Every figure is made up, not measured. With the 12800 dealt seconds most cases deal, the floor is 9
# parts, another run's part is taken to last about 296 s when runners come back soon and about 608 s
# when they come back late, and k parts end about 12800 / (k x 1.57) s after
# they start: 510 s for 16, 582 for 14, 679 for 12, 815 for 10 and 906 for 9.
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

# The settings, read from the tool: the two that are not measurements say so in their comments, and
# the measured ones point at where they were measured.
setting(){ sed -n "s/^$1=\\([0-9.][0-9.]*\\)$/\\1/p" "$TOOL"; }
got_settings="$(setting RUNNERS_TOTAL)/$(setting RUNNERS_PART_LIMIT)/$(setting RUNNERS_STEP_SECONDS)/$(setting RUNNERS_RATE_LEAST)/$(setting RUNNERS_RATE_MIDDLE)/$(setting RUNNERS_RATE_QUICKEST)"
[ "$got_settings" = "20/1080/28/1.38/1.57/2.99" ] \
  && check "#4523 the tool holds its settings: 20 runners, a part limit of 1080 s, 28 s of steps, and the rates 1.38, 1.57 and 2.99" ok \
  || check "#4523 the tool holds its settings: 20 runners, a part limit of 1080 s, 28 s of steps, and the rates 1.38, 1.57 and 2.99" "read $got_settings from $TOOL"
comment_above(){ awk -v k="$1" '/^#/ { c = c $0 "\n"; next } index($0, k "=") == 1 { print c; exit } !/^[A-Z_]+=/ { c = "" }' "$TOOL"; }
miss=""
for k in RUNNERS_TOTAL RUNNERS_PART_LIMIT; do c="$(comment_above "$k")"; case "$c" in *'not a measurement'*) ;; *) miss="$miss $k;" ;; esac; done
for k in RUNNERS_STEP_SECONDS RUNNERS_RATE_LEAST RUNNERS_RATE_MIDDLE RUNNERS_RATE_QUICKEST; do
  c="$(comment_above "$k")"
  case "$c" in *'README "CI runs the suites as several jobs"'*) ;; *) miss="$miss $k names no README section;" ;; esac
done
[ -z "$miss" ] && check "#4523 the settings say they are not measurements, and the measured figures say where they were measured" ok \
  || check "#4523 the settings say they are not measurements, and the measured figures say where they were measured" "${miss# }"

# The fake gh. Every answer is a file in the case's folder, and a missing file is the API failing.
mkdir -p "$TMPROOT/bin"
cat > "$TMPROOT/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
# The allowance headers gh logs under GH_DEBUG=api, only when a case sets GHA_FAKE_ALLOWANCE.
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
serve(){ if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi; }
case "$1 $2" in
  "api repos/owner/repo/actions/runs?status=in_progress&per_page=100") serve runs-in_progress.json ;;
  "api repos/owner/repo/actions/runs?status=queued&per_page=100") serve runs-queued.json ;;
  "api repos/owner/repo/actions/runs/"*"/jobs?per_page=100&filter=latest") r="${2#repos/owner/repo/actions/runs/}"; serve "jobs-${r%%/*}.json" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$TMPROOT/bin/gh"
export GHA_FAKE_LOG_LIB="$DIR/../payload/hooks/gh-allowance-fixtures/fake-log.sh"
# The allowance floor's stops (payload/hooks/lib/gh-allowance.sh) are kept here, never in TMPDIR.
export GH_ALLOWANCE_STATE_DIR="$TMPROOT/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GHA_FAKE_REMAINING_FILE GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT GH_ALLOWANCE_NOTICE_FD 2>/dev/null || true

NOW=1796299200
# runs <case> <status> <id:event:branch[:workflow file]>...: the runs API's answer for that status.
runs(){
  local c="$TMPROOT/$1" st="$2" r id ev br wf
  shift 2
  mkdir -p "$c"
  for r in "$@"; do
    IFS=: read -r id ev br wf <<< "$r"
    jq -nc --argjson id "$id" --arg ev "$ev" --arg br "$br" --arg p ".github/workflows/${wf:-tests.yml}" '{id: $id, event: $ev, head_branch: $br, path: $p}'
  done | jq -s '{total_count: length, workflow_runs: .}' > "$c/runs-$st.json"
}
# jobs_of <case> <run> <in progress parts> <queued parts> <completed parts> <seconds the running parts have run> [<other job>:<status>]...
jobs_of(){
  local c="$TMPROOT/$1" run="$2" ip="$3" q="$4" done_n="$5" ran="$6" n=0 extra st want
  shift 6
  mkdir -p "$c"
  # A counted loop, never seq, which on BSD counts down from 1 to 0 when asked for none.
  {
    for st in in_progress queued completed; do
      case "$st" in in_progress) want="$ip" ;; queued) want=$((ip + q)) ;; *) want=$((ip + q + done_n)) ;; esac
      while [ "$n" -lt "$want" ]; do
        n=$((n + 1))
        jq -nc --arg n "suites part $n" --arg s "$st" --argjson at "$((NOW - ran))" \
          '{name: $n, status: $s, started_at: (if $s == "queued" then null else ($at | todate) end)}'
      done
    done
    for extra in "$@"; do jq -nc --arg n "${extra%%:*}" --arg s "${extra#*:}" --argjson at "$NOW" '{name: $n, status: $s, started_at: ($at | todate)}'; done
  } | jq -s '{total_count: length, jobs: .}' > "$c/jobs-$run.json"
}
# free <case> [branch] [event] [cap] [dealt seconds]: the tool's stdout, then "exit <code>", for run 500.
free(){
  local out rc
  out="$(FAKE="$TMPROOT/$1" RUNNERS_GH="$TMPROOT/bin/gh" RUNNERS_REPO=owner/repo RUNNERS_RUN_ID=500 RUNNERS_CAP="${4-16}" \
    RUNNERS_DEALT_SECONDS="${5-12800}" RUNNERS_NOW="$NOW" RUNNERS_BRANCH="${2-feat/mine}" RUNNERS_EVENT="${3-pull_request}" bash "$TOOL" 2> "$TMPROOT/$1.err")"; rc=$?
  printf '%s\nexit %s\n' "$out" "$rc"
}
answers(){ # answers <check name> <max parts> <a pattern the said line must match> <case> [branch] [event] [cap] [dealt]
  local got
  got="$(free "$4" "${5-feat/mine}" "${6-pull_request}" "${7-16}" "${8-12800}")"
  # shellcheck disable=SC2254
  case "$got" in
    "max-parts=$2"$'\n'"runners-said="$3$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-800) stderr: $(tr '\n' '|' < "$TMPROOT/$4.err" | cut -c1-300)" ;;
  esac
}
SHARED="*The 20 runners are shared by every repository of the account, and this read sees only this one."

runs none in_progress; runs none queued
answers "#4523 with no other run going, a run deals up to its cap, and says the runners are shared with repositories it cannot see" 16 "Free runners: no job of another run was running or queued, so this run deals into at most its cap of 16 parts.$SHARED" none

# BELOW THE FLOOR. Another run's 16 parts have just started, leaving 4 runners. Nine parts would
# still queue five of them and each would carry far more; sixteen wait for the same runners and end
# sooner (about 805 s, against about 1,514 for nine when runners come back late), so the cap is dealt. Made up, not measured.
runs busy in_progress 400:pull_request:feat/other; runs busy queued
jobs_of busy 400 16 0 0 0 deal:completed
answers "#4523 with fewer runners free than the floor, a run deals its cap: fewer parts would still wait, and end later" 16 "Free runners: 16 job(s) of 1 other run(s) were running or queued (16 of them part jobs), leaving 4 of the 20 runners. Its cap of 16 parts should wait about 296s for runners and end about 805s from now, and no fewer parts, down to the floor, should end sooner if other runs' jobs give their runners back late (the floor at this run's 12800 measured seconds is 9 part(s), the fewest that keep a part within 1080s), so this run deals into at most its cap of 16 parts.$SHARED" busy

# BETWEEN THE FLOOR AND THE CAP. Six parts just started leave 14 runners: 14 parts end in about 582 s,
# where 16 wait about 296 s for two runners and end about 805 s. Made up, not measured.
runs some in_progress 400:pull_request:feat/other; runs some queued
jobs_of some 400 6 0 10 0 deal:completed
answers "#4523 another run's 6 part jobs that just started leave 14 runners, and 14 parts end sooner than 16 that wait" 14 "Free runners: 6 job(s) of 1 other run(s) were running or queued (6 of them part jobs), leaving 14 of the 20 runners. 14 parts should end about 582s from now even if other runs' jobs give their runners back late (waiting about 0s), and its cap of 16 parts about 805s if they give them back soon (waiting about 296s for runners), so this run deals into at most 14 parts (the floor at this run's 12800 measured seconds is 9 part(s)*" some
# The same six parts nearly done: two runners come back in about 16 s, so 16 parts end sooner (made
# up, not measured).
runs some-late in_progress 400:pull_request:feat/other; runs some-late queued
jobs_of some-late 400 6 0 10 280
answers "#4523 the same six parts nearly done give their runners back soon, so the cap ends sooner and is dealt" 16 "*Its cap of 16 parts should wait about 16s for runners and end about 525s from now*" some-late

# THE FLOOR comes from what the run dealt: 12 runners free, 12 parts beat 16 at 12800 seconds, but at
# 20000 seconds the floor is 14 parts and 16 end sooner than 14. Made up, not measured.
runs twelve in_progress 400:pull_request:feat/other; runs twelve queued
jobs_of twelve 400 8 0 0 0
answers "#4523 at 12800 measured seconds, 8 busy runners and a floor of 9, a run deals 12 parts" 12 "*12 parts should end about 679s from now*" twelve
answers "#4523 at 20000 measured seconds the floor is 14 parts, worked out from what the run dealt, so it deals the cap" 16 "*the floor at this run's 20000 measured seconds is 14 part(s)*" twelve feat/mine pull_request 16 20000
answers "#4523 where even the cap may not keep a part within the limit, it says so and deals the cap" 16 "*at this run's 40000 measured seconds even the cap of 16 parts may not keep a part within 1080s*" twelve feat/mine pull_request 16 40000

runs few in_progress 400:pull_request:feat/other; runs few queued
jobs_of few 400 0 0 14 0 suite:in_progress
answers "#4523 a run leaving more runners than the cap deals up to the cap, and the fan in of another run is counted" 16 "Free runners: 1 job(s) of 1 other run(s) were running or queued (0 of them part jobs), leaving 19 of the 20 runners, so this run deals into at most its cap of 16 parts.$SHARED" few

# Queued jobs wait for runners as well, and are counted. A queued part gives its runner back no
# sooner than a part that just started, and the queued deal job, not a part, may never give its
# runner back in time, so 11 parts, all on free runners, are dealt rather than 12 that wait.
runs queued-too in_progress 400:pull_request:feat/other; runs queued-too queued 401:pull_request:feat/third
jobs_of queued-too 400 3 5 0 0
jobs_of queued-too 401 0 0 0 0 deal:queued
answers "#4523 queued jobs, and jobs of a queued run, are counted with the running ones" 11 "Free runners: 9 job(s) of 2 other run(s) were running or queued (8 of them part jobs), leaving 11 of the 20 runners. 11 parts should end about 741s from now even if other runs' jobs give their runners back late (waiting about 0s)*" queued-too

# JOBS THAT ARE NOT PARTS may hold their runner for as long as their own work takes: a macOS app
# build, a daily job. Fewer parts are dealt only where they end sooner even if those never give
# their runner back and other runs' parts run at the least rate, against the cap with every job
# giving its runner back as soon as it can. Another tests run's 8 fresh parts and 2 app builds leave
# 10 runners; 12 parts would need both builds' runners, so the cap is dealt.
runs app-builds in_progress 400:pull_request:feat/other 401:pull_request:feat/app:account-limits-app.yml; runs app-builds queued
jobs_of app-builds 400 8 0 0 0
jobs_of app-builds 401 0 0 0 0 app:in_progress app-2:in_progress
answers "#4523 another run's 8 parts and 2 long jobs that are not parts leave 10 runners, and fewer parts that would need those jobs' runners are not dealt" 16 "Free runners: 10 job(s) of 2 other run(s) were running or queued (8 of them part jobs), leaving 10 of the 20 runners. Its cap of 16 parts should*" app-builds
# 7 parts and 8 jobs that are not parts leave 5 runners, fewer than the floor of 9: the cap is dealt.
runs app-many in_progress 400:pull_request:feat/other 401:pull_request:feat/app:account-limits-app.yml; runs app-many queued
jobs_of app-many 400 7 0 0 0
jobs_of app-many 401 0 0 0 0 a1:in_progress a2:in_progress a3:in_progress a4:in_progress a5:in_progress a6:in_progress a7:in_progress a8:in_progress
answers "#4523 7 parts and 8 long jobs that are not parts leave 5 runners, under the floor, and the cap is dealt" 16 "Free runners: 15 job(s) of 2 other run(s) were running or queued (7 of them part jobs), leaving 5 of the 20 runners. Its cap of 16 parts should*" app-many

runs idle in_progress 400:pull_request:feat/other; runs idle queued
jobs_of idle 400 0 0 16 0 deal:completed gate:waiting held:pending asked:requested
answers "#4523 jobs that completed, wait on an approval, or are pending or requested hold no runner and are not counted" 16 "Free runners: no job of another run was running or queued, so this run deals into at most its cap of 16 parts.$SHARED" idle

runs self in_progress 500:pull_request:feat/mine; runs self queued
jobs_of self 500 0 0 0 0 deal:in_progress
answers "#4523 the run reading is never counted against itself" 16 "Free runners: no job of another run was running or queued*" self

# Only an OLDER run of THIS workflow with the same event and branch is the one this run's concurrency
# group cancels; every other run holds its runners against this one.
runs superseded in_progress 450:pull_request:feat/mine; runs superseded queued
jobs_of superseded 450 6 0 0 0
answers "#4523 an older run of this workflow, same branch and event, which this run cancels, is not counted" 16 "Free runners: no job of another run was running or queued (1 older run(s) of feat/mine, which this run cancels, left out)*" superseded
answers "#4523 but on main, where nothing is canceled, the same run is counted" 14 "Free runners: 6 job(s) of 1 other run(s)*" superseded "" push
answers "#4523 and a run of the same branch from another event, in another concurrency group, is counted" 14 "Free runners: 6 job(s) of 1 other run(s)*" superseded feat/mine workflow_dispatch
runs other-workflow in_progress 450:pull_request:feat/mine:account-limits-app.yml; runs other-workflow queued
jobs_of other-workflow 450 0 0 0 0 build:in_progress build-2:in_progress build-3:in_progress build-4:in_progress build-5:in_progress
answers "#4523 a run of another workflow on the same branch and event, which this run never cancels, is counted" 16 "Free runners: 5 job(s) of 1 other run(s) were running or queued (0 of them part jobs)*" other-workflow
runs newer in_progress 600:pull_request:feat/mine; runs newer queued
jobs_of newer 600 6 0 0 0
answers "#4523 a newer run of the same branch, which this run does not cancel, is counted" 14 "Free runners: 6 job(s) of 1 other run(s)*" newer

# Several runs add up: ten busy runners, and sixteen parts that wait end just sooner than ten.
runs two in_progress 400:pull_request:feat/a 401:push:main; runs two queued
jobs_of two 400 4 0 0 0
jobs_of two 401 5 1 0 0
answers "#4523 the jobs of several other runs add up" 16 "Free runners: 10 job(s) of 2 other run(s) were running or queued (10 of them part jobs), leaving 10 of the 20 runners*" two

# EVERY READING IT CANNOT MAKE deals up to the cap as before, and says so.
runs no-list in_progress
answers "#4523 a list of runs that cannot be read deals up to the cap and says it was not measured" 16 "Free runners: NOT MEASURED, the list of queued runs could not be read*so this run deals into at most its cap of 16 parts, as it would without this read." no-list
runs no-jobs in_progress 400:pull_request:feat/other; runs no-jobs queued
answers "#4523 jobs of another run that cannot be read deal up to the cap and say so" 16 "Free runners: NOT MEASURED, the jobs of run 400 could not be read*as it would without this read." no-jobs
mkdir -p "$TMPROOT/garbled"; printf 'gh: Server Error (HTTP 502)\n' > "$TMPROOT/garbled/runs-in_progress.json"; runs garbled queued
answers "#4523 an answer that is not a list of runs deals up to the cap and says so" 16 "Free runners: NOT MEASURED, the list of in_progress runs is not a list of runs*" garbled
runs many in_progress 400:pull_request:feat/other; runs many queued
jobs_of many 400 1 0 0 0
jq '.total_count = 140' "$TMPROOT/many/runs-in_progress.json" > "$TMPROOT/many/x" && mv "$TMPROOT/many/x" "$TMPROOT/many/runs-in_progress.json"
answers "#4523 more runs than one page holds deals up to the cap and says so, never a count of some of them" 16 "Free runners: NOT MEASURED, 140 in_progress runs are more than the 100 one page holds*" many
runs jobs-many in_progress 400:pull_request:feat/other; runs jobs-many queued
jobs_of jobs-many 400 1 0 0 0
jq '.total_count = 130' "$TMPROOT/jobs-many/jobs-400.json" > "$TMPROOT/jobs-many/x" && mv "$TMPROOT/jobs-many/x" "$TMPROOT/jobs-many/jobs-400.json"
answers "#4523 a run with more jobs than one page holds deals up to the cap and says so" 16 "Free runners: NOT MEASURED, run 400 has 130 jobs, more than the 100 one page holds*" jobs-many
answers "#4523 with no measured seconds from the deal it cannot work out the floor, so it deals the cap and says so" 16 "Free runners: NOT MEASURED, the deal's measured seconds were not given*" busy feat/mine pull_request 16 ""
got="$(free none feat/mine pull_request "")"
case "$got" in
  "max-parts="$'\n'"runners-said=Free runners: NOT MEASURED, no cap was given"*$'\n'"exit 0") check "#4523 with no cap given it names no number of parts and says why" ok ;;
  *) check "#4523 with no cap given it names no number of parts and says why" "answered: $(tr '\n' '|' <<< "$got")" ;;
esac
# A cap under the floor is the cap: the floor never raises a run above what the deal allows.
answers "#4523 a cap under the floor is never raised to the floor" 4 "*leaving 4 of the 20 runners*cap of 4 parts*" busy feat/mine pull_request 4

# THE ALLOWANCE FLOOR (payload/hooks/lib/gh-allowance.sh, #4886). Every read goes through it, so a
# run the floor has stopped asks GitHub nothing and deals up to the cap, saying it was the floor.
printf '9999999999\tthe core allowance has 90 of 1000 left this hour, under the floor of 100\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.freerunners-stopped"
rm -f "$TMPROOT/two/calls"
GHA_RUN=freerunners-stopped answers "#4886 a run the allowance floor stopped deals up to the cap, saying the floor held its read" 16 "Free runners: NOT MEASURED, the GitHub allowance floor held the read of the list of in_progress runs, because the core allowance has 90 of 1000 left this hour, under the floor of 100*as it would without this read." two
[ ! -s "$TMPROOT/two/calls" ] && check "#4886 ... and asks GitHub nothing" ok || check "#4886 ... and asks GitHub nothing" "asked: $(tr '\n' '|' < "$TMPROOT/two/calls")"
# The list of queued runs leaves the bucket under the floor (99 of 1,000, the floor 100): that answer
# is good and read, and the run stops there, so the read of each run's jobs after it is held.
printf '100\n' > "$TMPROOT/remaining"; rm -f "$TMPROOT/two/calls"
GHA_FAKE_ALLOWANCE="core 0 1000" GHA_FAKE_REMAINING_FILE="$TMPROOT/remaining" \
  answers "#4886 a run the floor stops partway holds the reads after the stop, and says which it held" 16 "Free runners: NOT MEASURED, the GitHub allowance floor held the read of the jobs of run 400, because the core allowance has 99 of 1000 left this hour, under the floor of 100*" two
[ "$(grep -c . "$TMPROOT/two/calls")" = 2 ] && check "#4886 ... having asked GitHub only the two lists" ok || check "#4886 ... having asked GitHub only the two lists" "asked: $(tr '\n' '|' < "$TMPROOT/two/calls")"
answers "#4886 a run with allowance left still deals as before" 16 "Free runners: 10 job(s) of 2 other run(s) were running or queued (10 of them part jobs), leaving 10 of the 20 runners*" two
# The fake gh writes no GH_DEBUG=api log, so no read carries an allowance header: the floor's warning
# reaches the tool's stderr, which the workflow prints, once for the run.
n_warn="$(grep -c '^gh-allowance: no allowance header was read' "$TMPROOT/two.err")"
[ "$n_warn" = 1 ] && check "#4886 the floor's warning that no allowance header was read reaches stderr once a run" ok \
  || check "#4886 the floor's warning that no allowance header was read reaches stderr once a run" "said $n_warn times: $(tr '\n' '|' < "$TMPROOT/two.err" | cut -c1-600)"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
