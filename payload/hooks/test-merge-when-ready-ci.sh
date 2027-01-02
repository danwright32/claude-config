#!/usr/bin/env bash
# Tests for lib/merge-when-ready.sh, sections 9c to 10 of what was one suite, test-merge-when-ready.sh:
# a head whose run GitHub has not created yet, or whose checks it has not listed yet, a finished
# check that is not the head's own CI, and the changelog record gate, with the check that the helper
# asks every gate a typed merge meets.
#
# test-merge-when-ready.sh ran past run-all-tests.sh's 1,200 second wall limit on GitHub's runners
# on 2026-11-24 (exit 124), which stopped the config sync between the two Macs: one piece held
# against a fixed deadline had grown to most of it (L315). Its sections are now seven suites, each
# dealt to a part by its own measured cost (claude-config#3572, #4519): test-merge-when-ready.sh (its
# documentation checks and sections 1 to 9b), -ci (9c to 10), -heads (11 to 21), -turn (22 to 26b),
# -line (27 to 30), -untested (31 to 33) and -bypass (the bypass merge and sleep mode). Every check is
# as it was, and each section keeps its number, so "section N" in a comment names the section of that
# number in whichever of the seven holds it.
#
# The world they run in (the fake gh, the injected clock and sleep, the stub gates and review
# checker, the checkout, the counters and the result line) is lib/merge-when-ready-harness.sh, the
# one place every one of them takes it from. Nothing reaches the network or a real pull request (L2).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build

# =================================================================================================
# 9c. A head whose run GitHub has not created yet, or whose checks it has not listed yet, is waited
#     on for a bounded time (claude-config#3254). On 2026-11-18 this helper updated #3242 at 14:36:13
#     ET and stopped at 14:40:28 on block-red-merge.sh's "PR has NO checks at all": GitHub created
#     the head's tests run (44382714174) at 14:40:29, 256 seconds after the update, one second after
#     the stop, and the run went green. Over the 455 updates of 2026-11-08 to 11-18 GitHub created the
#     run within 8 seconds for 95 in 100, and in up to 388 seconds for the rest (evidence in the
#     issue's working notes). These sections run on the helper's own default waits, never the suite's
#     zero, and every wait is crossed on the injected clock.
# =================================================================================================
# A run's cost grows with how often it looks, so these long waits look less often
# (claude-config#5170).
mwr_poll_was="$MWR_POLL_SECONDS"
export MWR_POLL_SECONDS=60
# tick: run on every sleep, it moves GitHub along by the time since the update, as 2026-11-18 went:
# nothing for created-at seconds, then the run in progress, then green after finished-at.
lag_tick(){ # lag_tick <created-at> <finished-at>: writes the step every sleep runs
  cat > "$ST/tick" <<EOT
u="\$(head -1 "\$ST/update-times" 2>/dev/null)"; c=""; read -r c < "\$ST/clock"
if [ -n "\$u" ] && [ \$(( c - u )) -ge $2 ]; then
  printf '%s' '$GREEN' > "\$ST/rollup"; printf '%s' '$(fs_runs 44382714174 completed success 1)' > "\$ST/runs"; : > "\$ST/red-gate-deny"
elif [ -n "\$u" ] && [ \$(( c - u )) -ge $1 ]; then
  printf '%s' '$PENDING' > "\$ST/rollup"; printf '%s' '$(fs_runs 44382714174 in_progress '' 1)' > "\$ST/runs"
fi
EOT
  local i; for i in $(seq 1 120); do printf '%s\n' '. "$ST/tick"'; done > "$ST/on-sleep"
}
elapsed_since_update(){ local c u; read -r c < "$ST/clock"; u="$(head -1 "$ST/update-times")"; printf '%s' "$(( c - u ))"; }

# The 2026-11-18 stop, reproduced: the run is created 256 seconds after the update and finishes green.
fresh "$OLD" 1 "$GREEN"
printf '%s\n' "$NEW" > "$ST/next-heads"; printf '[]' > "$ST/rollup-after-update"
printf '%s' "$NO_CHECKS" > "$ST/red-gate-deny"
lag_tick 256 1156
out="$(MWR_NO_CHECKS_GRACE_SECONDS= run 7 --squash)"; rc=$?
check_eq "#3254 a run GitHub creates 256s after the update is waited for, and the head merges" "0" "$rc"
check_not "#3254 it never stops on an empty check list GitHub has not filled yet" "PR has NO checks at all" "$out"
check "#3254 the wait says no run has been created for the head yet" "no workflow run created for this head yet" "$out"
check_eq "#3254 the checks gate was asked once, after the checks were green" "1" "$(grep -c 'gh pr merge' "$ST/red-gate-payloads" 2>/dev/null || echo 0)"
check "#3254 pinned to the updated head" "--match-head-commit $NEW" "$(grep 'pr merge' "$ST/gh-calls")"

# A head whose run never starts (Actions disabled, a workflow that will not parse): it still stops on
# the checks gate's own refusal, once the bounded wait is spent and not long after.
fresh "$OLD" 1 "$GREEN"
printf '%s\n' "$NEW" > "$ST/next-heads"; printf '[]' > "$ST/rollup-after-update"
printf '%s' "$NO_CHECKS" > "$ST/red-gate-deny"
out="$(MWR_NO_CHECKS_GRACE_SECONDS= run 7 --squash)"; rc=$?
check_eq "#3254 a head whose run never starts stops" "1" "$rc"
check "#3254 on block-red-merge.sh's own refusal, naming why" "PR has NO checks at all" "$out"
check_eq "#3254 nothing was merged" "0" "$(count gh-calls 'pr merge')"
el="$(elapsed_since_update)"
[ "$el" -ge 600 ] && ok || bad "#3254 it waited out the 10 minute wait for a run first (stopped ${el}s after the update)"
[ "$el" -le 700 ] && ok || bad "#3254 and stopped soon after it (stopped ${el}s after the update)"

# Checks reported late: the head's run has finished green, and GitHub has not listed its checks on
# the pull request yet. Waited on, with no grace for a run to be created (the suite's zero).
fresh "$OLD" 0 '[]'
fs_runs 44382714174 completed success 1 > "$ST/runs"
printf '%s' "$NO_CHECKS" > "$ST/red-gate-deny"
printf '%s\n' : : : "printf '%s' '$GREEN' > \"\$ST/rollup\"; : > \"\$ST/red-gate-deny\"" > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#3254 a finished run whose checks GitHub lists late is waited for, then merges" "0" "$rc"
check "#3254 saying GitHub has not listed the finished run's checks yet" "GitHub has not listed its checks" "$out"
check_eq "#3254 the checks gate was asked once, after they were listed" "1" "$(grep -c 'gh pr merge' "$ST/red-gate-payloads" 2>/dev/null || echo 0)"

# Checks never listed for a run that finished green: after a bounded wait it says so, naming the run,
# and the checks gate decides on the empty list exactly as it did before this wait existed.
fresh "$OLD" 0 '[]'
fs_runs 44382714174 completed success 1 > "$ST/runs"
printf '%s' "$NO_CHECKS" > "$ST/red-gate-deny"
read -r t0 < "$ST/clock"
out="$(run 7 --squash)"; rc=$?
read -r t1 < "$ST/clock"
check_eq "#3254 a finished run whose checks are never listed stops" "1" "$rc"
check "#3254 naming the run and that GitHub listed no checks for it" "Head ${OLD:0:7}: workflow run tests finished, but GitHub has listed no checks on #7 after 5m" "$out"
check "#3254 on the checks gate's own refusal" "PR has NO checks at all" "$out"
check_eq "#3254 nothing was merged" "0" "$(count gh-calls 'pr merge')"
check_eq "#3254 the gates were asked once, after the wait" "1" "$(grep -c 'gh pr merge' "$ST/red-gate-payloads" 2>/dev/null || echo 0)"
[ $(( t1 - t0 )) -ge 300 ] && [ $(( t1 - t0 )) -le 400 ] && ok || bad "#3254 after the 5 minute wait for a listing and not long after ($(( t1 - t0 ))s)"

# And where the checks gate allows an empty list (a repository with no pull request workflows, whose
# head carries some other finished run), the wait changes nothing it decides: it still merges.
fresh "$OLD" 0 '[]'
fs_runs 44382714174 completed success 1 > "$ST/runs"
out="$(run 7 --squash)"; rc=$?
check_eq "#3254 control: an empty list the gate allows still merges after the wait" "0" "$rc"
check_eq "#3254 control: exactly one merge" "1" "$(count gh-calls 'pr merge')"

# Control: a run that FAILED, with an empty check list, is no listing delay: the gate decides at once.
fresh "$OLD" 0 '[]'
fs_runs 4209 completed failure 1 > "$ST/runs"; printf '3' > "$ST/jobs-4209"
printf '%s' "$NO_CHECKS" > "$ST/red-gate-deny"
out="$(run 7 --squash)"; rc=$?
check_eq "#3254 control: a failed run with no checks listed stops as before" "1" "$rc"
check_not "#3254 control: with no wait for a listing" "has not listed its checks" "$out"
check "#3254 control: on the gate's own refusal" "PR has NO checks at all" "$out"
export MWR_POLL_SECONDS="$mwr_poll_was"

# =================================================================================================
# 9d. Some finished check is not the head's own CI (claude-config#4317). On 2026-12-02 the helper
#     merged a pull request 29 seconds after it was opened: the only check on its head was
#     Dependabot's, and GitHub had created no workflow run for it yet. Once nothing is open, the
#     head waits for a run of each workflow that runs on its pull request, filters judged, and for
#     each check the base's rules require while GitHub reads the pull request as blocked.
# =================================================================================================
DEPENDABOT='[{"__typename":"CheckRun","name":"Dependabot","workflowName":"","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-02T10:00:00Z","detailsUrl":"https://github.com/acme/widget/network/updates/1"}]'
DEP_CI_GREEN='[{"__typename":"CheckRun","name":"Dependabot","workflowName":"","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-02T10:00:00Z"},{"__typename":"CheckRun","name":"tests","workflowName":"ci","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-02T10:01:00Z"}]'
WF_CI=$'name: ci\n"on":\n  push:\n    branches: [main]\n  pull_request:   # every pull request\njobs:\n  tests:\n    runs-on: ubuntu-latest\n    steps:\n      - run: |\n          echo on: pull_request\n'
WF_APP=$'name: account limits app\non:\n  pull_request:\n    paths:\n      - \'apps/account-limits/**\'\n      - \'.github/workflows/account-limits-app.yml\'\njobs:\n  app:\n    runs-on: macos-26\n'
RUNS_CI_DONE='{"total_count":1,"workflow_runs":[{"id":51,"name":"ci","path":".github/workflows/ci.yml","status":"completed","conclusion":"success"}]}'
ex_wf(){ mkdir -p "$ST/wf"; printf '%s' "$2" > "$ST/wf/$1"; }
# The cases that run out of time wait past the helper's longest fixed waits, MWR_NO_CHECKS_GRACE_SECONDS
# and MWR_CHECKS_LIST_SECONDS at their defaults (settings the helper sets, not measurements), so a
# wait that gave up at either and merged would fail them. A run's cost is mostly its looks, so they
# look at a slower pace on the injected clock than the harness's (claude-config#5170).
OUT_OF_TIME=900
OUT_OF_TIME_PACE=300

# The incident: a head whose only check is Dependabot's, in a repository whose ci workflow runs on
# every pull request, with no run of it. It waits for that run and never merges; out of time, the
# stop names the workflow it waited for.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf ci.yml "$WF_CI"
out="$(MWR_DEADLINE_SECONDS=$OUT_OF_TIME MWR_POLL_SECONDS=$OUT_OF_TIME_PACE run 7 --squash)"; rc=$?
check_eq "#4317 a head with only Dependabot's check and no run of its ci workflow is not merged" "0" "$(count gh-calls 'pr merge')"
check_eq "#4317 it stops out of time" "3" "$rc"
check "#4317 the wait names the workflow it waits for" "Head ${OLD:0:7}: waiting, no run yet of ci (.github/workflows/ci.yml)" "$out"
check "#4317 and so does the stop" "Out of time: #7 at ${OLD:0:7} still has no run yet of ci (.github/workflows/ci.yml)" "$out"
check_not "#4317 it never calls the head green" "is green, up to date" "$out"

# The run arrives during the wait: it merges once that run has finished, never before.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf ci.yml "$WF_CI"
printf '%s\n' "printf '%s' '$RUNS_CI_DONE' > \"\$ST/runs\"; printf '%s' '$DEP_CI_GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#4317 once the ci run has come and finished, it merges" "0" "$rc"
check_eq "#4317 exactly one merge" "1" "$(count gh-calls 'pr merge')"
check "#4317 after waiting for that run" "waiting, no run yet of ci (.github/workflows/ci.yml)" "$out"
check_eq "#4317 the workflows are read once for the head, not at every look" "1" "$(count gh-calls 'contents/.github/workflows?')"

# A workflow larger than a system lets a command's arguments carry (1 MB on macOS) is read whole:
# with no run of it yet, it is waited for by name, which only a judged workflow can be.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf ci.yml "$WF_CI$(printf '# %01000d\n' $(seq 1 1300))"
out="$(MWR_DEADLINE_SECONDS=$OUT_OF_TIME MWR_POLL_SECONDS=$OUT_OF_TIME_PACE run 7 --squash)"; rc=$?
check_eq "#4317 a 1.3 MB workflow is judged: no run of it, so nothing merged" "3 0" "$rc $(count gh-calls 'pr merge')"
check "#4317 and it is waited for by name" "no run yet of ci (.github/workflows/ci.yml)" "$out"
check_not "#4317 with no argument list too long" "too long" "$out"

# The only pull request workflow has a paths filter none of the changed files match: GitHub makes
# no run of it, so nothing is waited for, and it says why.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf account-limits-app.yml "$WF_APP"
printf 'payload/hooks/lib/merge-when-ready.sh\n' > "$ST/changed-files"
out="$(run 7 --squash)"; rc=$?
check_eq "#4317 a workflow whose paths filter the change misses is not waited for: merged" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#4317 it says which workflow it does not wait for, and why" "Not waiting for account limits app (.github/workflows/account-limits-app.yml) on ${OLD:0:7}: none of the 1 file(s) this pull request changes match its paths filter." "$out"
check "#4317 and that nothing more is expected" "Head ${OLD:0:7}: no check is expected beyond the 1 listed" "$out"

# Control: the same workflow, with a changed file inside its paths, is waited for.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf account-limits-app.yml "$WF_APP"
printf 'README.md\napps/account-limits/Sources/App.swift\n' > "$ST/changed-files"
out="$(MWR_DEADLINE_SECONDS=$OUT_OF_TIME MWR_POLL_SECONDS=$OUT_OF_TIME_PACE run 7 --squash)"; rc=$?
check_eq "#4317 control: a change inside the paths filter waits for the run and does not merge" "3 0" "$rc $(count gh-calls 'pr merge')"
check "#4317 control: naming that workflow" "no run yet of account limits app (.github/workflows/account-limits-app.yml)" "$out"

# A workflow GitHub lists as disabled gets no run, so it is not waited for.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf ci.yml "$WF_CI"
printf '%s' '{"total_count":1,"workflows":[{"name":"ci","path":".github/workflows/ci.yml","state":"disabled_manually"}]}' > "$ST/wf-states"
out="$(run 7 --squash)"; rc=$?
check_eq "#4317 a disabled workflow is not waited for: merged" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#4317 saying it is disabled" "Not waiting for ci (.github/workflows/ci.yml) on ${OLD:0:7}: GitHub lists it as disabled_manually." "$out"

# No workflows at all: nothing is expected, and it merges once the gates allow it, saying so.
fresh "$OLD" 0 "$DEPENDABOT"
out="$(run 7 --squash)"; rc=$?
check_eq "#4317 a repository with no workflows merges once the gates allow it" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#4317 saying why nothing was waited for" "Head ${OLD:0:7}: no check is expected beyond the 1 listed: acme/widget has no workflows at this head" "$out"
check_eq "#4317 and with GitHub reading it as clean, the base's rules are not read" "0" "$(count gh-calls 'rules/branches')"

# A check the base's rules require that has not reported, while GitHub reads the pull request as
# blocked, is waited for by name.
fresh "$OLD" 0 "$DEPENDABOT"
printf 'BLOCKED' > "$ST/merge-state"
printf '%s' '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"Dependabot"},{"context":"deploy preview","integration_id":15368}]},"ruleset_id":501}]' > "$ST/rules"
out="$(MWR_DEADLINE_SECONDS=$OUT_OF_TIME MWR_POLL_SECONDS=$OUT_OF_TIME_PACE run 7 --squash)"; rc=$?
check_eq "#4317 a required check not reported is waited for and nothing merged" "3 0" "$rc $(count gh-calls 'pr merge')"
check "#4317 naming that check and only that one" "waiting, required check not reported yet: deploy preview (main's rules require it)." "$out"

# A read of the workflows that fails stops: what the head should get is not known.
fresh "$OLD" 0 "$DEPENDABOT"
printf 'gh: Server Error (HTTP 500)\n' > "$ST/wf-list-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#4317 a workflows read that keeps failing stops without merging" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#4317 naming the read" "could not read the workflows at #7's head ${OLD:0:7}" "$out"

# Only the workflows folder may be missing. A 404 for the changed files is not "no files", which
# would skip every paths filtered workflow: it stops.
fresh "$OLD" 0 "$DEPENDABOT"
ex_wf account-limits-app.yml "$WF_APP"
printf 'gh: Not Found (HTTP 404)\n' > "$ST/pr-files-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#4317 a 404 for the changed files stops without merging" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#4317 naming that read" "could not read the files #7 changes" "$out"

# The filter reader on its own, for the patterns GitHub's filters use.
# exr <base> <workflow text> <changed files, one per line>: the reader's lines for one workflow.
exr(){
  local d; d="$(mktemp -d "$WORKDIR/exr.XXXXXX")"
  printf '%s' "$2" > "$d/wf1"; printf '1\t.github/workflows/w.yml\n' > "$d/workflows.tsv"
  printf '%s\n' "$3" > "$d/files.txt"; printf '{}' > "$d/disabled.json"
  python3 "$DIR/lib/mwr-expected-workflows.py" "$1" "$d" 2>&1
}
check_eq "#4317 reader: ** crosses folders, a later ! pattern takes a file back out" \
  "skip	.github/workflows/w.yml	w	none of the 1 file(s) this pull request changes match its paths filter" \
  "$(exr main $'name: w\non:\n  pull_request:\n    paths: [\'docs/**\', \'!docs/internal/**\']\n' 'docs/internal/a/b.md')"
check_eq "#4317 reader: ** crosses folders for a file the ! pattern does not take" "run	.github/workflows/w.yml	w	" \
  "$(exr main $'name: w\non:\n  pull_request:\n    paths: [\'docs/**\', \'!docs/internal/**\']\n' 'docs/a/b.md')"
check_eq "#4317 reader: a single * stops at a folder" \
  "skip	.github/workflows/w.yml	w	none of the 1 file(s) this pull request changes match its paths filter" \
  "$(exr main $'name: w\non:\n  pull_request:\n    paths:\n    - \'src/*\'\n' 'src/a/b.ts')"
check_eq "#4317 reader: paths-ignore covering every changed file skips it" \
  "skip	.github/workflows/w.yml	w	every file this pull request changes matches its paths-ignore filter" \
  "$(exr main $'name: w\non:\n  pull_request:\n    paths-ignore: [\'**.md\']\n' $'README.md\ndocs/x.md')"
check_eq "#4317 reader: a branches filter the base misses skips it" \
  "skip	.github/workflows/w.yml	w	its branches filter does not include main" \
  "$(exr main $'name: w\non:\n  pull_request:\n    branches:\n      - \'release/**\'\n' 'a')"
check_eq "#4317 reader: types without opened, synchronize or reopened skips it" \
  "skip	.github/workflows/w.yml	w	its types (labeled) never include a push to the pull request" \
  "$(exr main $'on:\n  pull_request:\n    types: [labeled]\nname: w\n' 'a')"
check_eq "#4317 reader: on as a list, and no name, is named by its path" "run	.github/workflows/w.yml	.github/workflows/w.yml	" \
  "$(exr main $'on: [push, pull_request]\n' 'a')"
check_eq "#4317 reader: a schedule listed as mappings beside pull_request is read" "run	.github/workflows/w.yml	w	" \
  "$(exr main $'name: w\non:\n  pull_request:\n    branches: [main]\n  # pull_request is the one that counts\n  schedule:\n    - cron: "0 7 * * *"\n      timezone: x\n  workflow_dispatch:\n' 'a')"
check_eq "#4317 reader: a workflow not on pull requests says nothing" "" \
  "$(exr main $'name: w\non:\n  push:\n  pull_request_target:\n' 'a')"
check_eq "#4317 reader: triggers it cannot read, naming pull_request, are waited for and said so" \
  "run	.github/workflows/w.yml	w	its triggers could not be read here, so it is waited for as if it runs" \
  "$(exr main $'name: w\non: {pull_request: {paths: [a]}}\n' 'a')"
# A changed file name that is not UTF-8 could miss a paths filter once its bytes were replaced, and
# skip a workflow that runs, so the reader refuses it and the helper stops on that refusal.
exr_bad="$(mktemp -d "$WORKDIR/exr.XXXXXX")"
printf 'name: w\non:\n  pull_request:\n    paths: [src/**]\n' > "$exr_bad/wf1"
printf '1\t.github/workflows/w.yml\n' > "$exr_bad/workflows.tsv"
printf 'src/caf\351.ts\n' > "$exr_bad/files.txt"; printf '{}' > "$exr_bad/disabled.json"
exr_out="$(python3 "$DIR/lib/mwr-expected-workflows.py" main "$exr_bad" 2>&1)"; exr_rc=$?
check_eq "#4317 reader: a changed file name that is not UTF-8 is refused, never judged" "1" "$exr_rc"
check "#4317 reader: and the refusal is the decode of that name" "UnicodeDecodeError" "$exr_out"
printf 'src/cafe.ts\n' > "$exr_bad/files.txt"
check_eq "#4317 reader: control: the same fixture with a UTF-8 name is judged" "run	.github/workflows/w.yml	w	" \
  "$(python3 "$DIR/lib/mwr-expected-workflows.py" main "$exr_bad" 2>&1)"

# =================================================================================================
# 9e. A workflow that skipped every job on the head tested nothing (claude-config#5018). GitHub lists
#     a job its own condition skipped as SKIPPED, with nothing open and its run finished. The head
#     is waited on for a run of that workflow that runs its jobs, for the time a head with no checks
#     is given and no longer, and a draft stops at once. The checks are in the shape GitHub answers:
#     COMPLETED and SKIPPED with a start time, a matrix job under its unexpanded name.
# =================================================================================================
sk_check(){ # sk_check <name> <conclusion> <startedAt> <run id>: one job of the tests workflow
  jq -nc --arg n "$1" --arg c "$2" --arg t "$3" --arg r "$4" \
    '{__typename:"CheckRun",name:$n,workflowName:"tests",status:"COMPLETED",conclusion:$c,startedAt:$t,detailsUrl:("https://github.com/acme/widget/actions/runs/" + $r + "/job/1")}'
}
SK_PART='suites part ${{ matrix.part }}'
SK_ROWS="$(sk_check deal SKIPPED 2026-12-13T02:32:32Z 61),$(sk_check "$SK_PART" SKIPPED 2026-12-13T02:32:32Z 61),$(sk_check suite SKIPPED 2026-12-13T02:32:32Z 61)"
SKIPPED_ALL="[$SK_ROWS]"
SKIPPED_THEN_GREEN="[$SK_ROWS,$(sk_check deal SUCCESS 2026-12-13T02:40:00Z 62),$(sk_check 'suites part 1' SUCCESS 2026-12-13T02:40:30Z 62),$(sk_check suite SUCCESS 2026-12-13T02:55:00Z 62)]"
SOME_SKIPPED="[$(sk_check deal SUCCESS 2026-12-13T02:32:32Z 61),$(sk_check 'deploy' SKIPPED 2026-12-13T02:32:32Z 61)]"
WF_TESTS=$'name: tests\non:\n  pull_request:\n    types: [opened, synchronize, reopened, ready_for_review]\njobs:\n  deal:\n    if: github.event.pull_request.draft != true\n    runs-on: ubuntu-latest\n'
RUNS_SKIPPED='{"total_count":1,"workflow_runs":[{"id":61,"name":"tests","path":".github/workflows/tests.yml","status":"completed","conclusion":"skipped"}]}'
RUNS_SKIPPED_THEN_DONE='{"total_count":2,"workflow_runs":[{"id":61,"name":"tests","path":".github/workflows/tests.yml","status":"completed","conclusion":"skipped"},{"id":62,"name":"tests","path":".github/workflows/tests.yml","status":"completed","conclusion":"success"}]}'
SK_SAID="tests skipped every job (deal, suite, $SK_PART)"

# Every job of the head's workflow was skipped, its run has finished, and the stub gates would let
# the merge through: it is not merged. No run of the workflow is unfinished and nothing shows one
# coming, so the wait is the one a head with no checks gets, far short of the deadline, and the
# stop names the workflow that ran nothing.
fresh "$OLD" 0 "$SKIPPED_ALL"
ex_wf tests.yml "$WF_TESTS"; printf '%s' "$RUNS_SKIPPED" > "$ST/runs"
out="$(MWR_NO_CHECKS_GRACE_SECONDS=600 MWR_DEADLINE_SECONDS=10800 MWR_POLL_SECONDS=300 run 7 --squash)"; rc=$?
check_eq "#5018 a head whose workflow skipped every job is not merged" "0" "$(count gh-calls 'pr merge')"
check_eq "#5018 it stops, and not for being out of time" "1" "$rc"
check "#5018 the wait names the workflow that ran nothing and its jobs, and how long it lasts" "Head ${OLD:0:7}: waiting, a workflow that ran nothing: $SK_SAID (waiting up to 10m for a run of it that runs its jobs)" "$out"
check "#5018 and the stop names it, and the wait that ran out" "Stopped: $SK_SAID on #7's head ${OLD:0:7}, and no run of that workflow that runs its jobs came in 10m" "$out"
sk_slept="$(awk '{ s += $1 } END { print s + 0 }' "$ST/sleeps")"
check_eq "#5018 it slept through that wait and at most one look more (slept ${sk_slept}s)" "yes" "$([ "$sk_slept" -ge 600 ] && [ "$sk_slept" -le 900 ] && echo yes || echo no)"
check_not "#5018 it does not hold its turn to the deadline" "Out of time" "$out"
check_not "#5018 it never calls the head green" "is green, up to date" "$out"

# A run that runs the jobs arrives during the wait, as when the pull request is marked ready: it
# merges once that run has passed, never before.
fresh "$OLD" 0 "$SKIPPED_ALL"
ex_wf tests.yml "$WF_TESTS"; printf '%s' "$RUNS_SKIPPED" > "$ST/runs"
printf '%s' "$SKIPPED_THEN_GREEN" > "$ST/rollup-later"; printf '%s' "$RUNS_SKIPPED_THEN_DONE" > "$ST/runs-later"
printf '%s\n' 'cp "$ST/rollup-later" "$ST/rollup"; cp "$ST/runs-later" "$ST/runs"' > "$ST/on-sleep"
out="$(MWR_NO_CHECKS_GRACE_SECONDS=600 run 7 --squash)"; rc=$?
check_eq "#5018 once a run of the workflow has run its jobs and passed, it merges" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#5018 after waiting on the workflow that ran nothing" "waiting, a workflow that ran nothing: $SK_SAID" "$out"

# A draft gets no such run until it is marked ready, so it stops at once and says what to do.
fresh "$OLD" 0 "$SKIPPED_ALL"
ex_wf tests.yml "$WF_TESTS"; printf '%s' "$RUNS_SKIPPED" > "$ST/runs"; : > "$ST/draft"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 a draft whose workflow skipped every job stops and merges nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 saying it is a draft and which workflow ran nothing" "Stopped: #7 is a draft, and $SK_SAID on its head ${OLD:0:7}" "$out"
check "#5018 and how to get it tested" "gh pr ready 7 --repo acme/widget" "$out"
check_not "#5018 without waiting for a run that cannot come" "waiting, a workflow that ran nothing" "$out"
check_eq "#5018 a repository with no drafts switch: the draft is never marked ready here" "0" "$(count gh-calls 'pr ready')"
check_eq "#5018 and the switch was asked once" "1" "$(count gh-calls 'contents/.claude/drafts-until-turn.json')"

# =================================================================================================
# 9f. Phase 3 (claude-config#5018): where the repository opens its pull requests as drafts
#     (.claude/drafts-until-turn.json says enabled), the helper marks a draft ready at its turn, once
#     it is up to date with its base, and then waits for the run that starts and merges on it.
# =================================================================================================
DUT_ON='{"enabled": true}'
SK_GREEN="[$(sk_check deal SUCCESS 2026-12-13T02:40:00Z 62),$(sk_check 'suites part 1' SUCCESS 2026-12-13T02:40:30Z 62),$(sk_check suite SUCCESS 2026-12-13T02:55:00Z 62)]"
RUNS_DONE='{"total_count":1,"workflow_runs":[{"id":62,"name":"tests","path":".github/workflows/tests.yml","status":"completed","conclusion":"success"}]}'
draft_world(){ # draft_world <behind>: a draft whose tests workflow skipped every job, switch on
  fresh "$OLD" "$1" "$SKIPPED_ALL"
  ex_wf tests.yml "$WF_TESTS"; printf '%s' "$RUNS_SKIPPED" > "$ST/runs"; : > "$ST/draft"
  printf '%s' "$DUT_ON" > "$ST/dut"
  printf '%s' "$SK_GREEN" > "$ST/rollup-after-ready"; printf '%s' "$RUNS_DONE" > "$ST/runs-after-ready"
}

# Up to date: marked ready at once, then merged on the run that marking it ready started.
draft_world 0
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: an up to date draft where drafts wait for their turn is marked ready once and merged" "0 1 1" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p3: the ready names the pull request and the repository" "pr ready 7 --repo acme/widget" "$(cat "$ST/gh-calls")"
check_eq "#5018 p3: marked ready before the merge" "yes" "$([ "$(line_of 'pr ready')" -lt "$(line_of 'pr merge')" ] && echo yes || echo no)"
check "#5018 p3: it says it marked the draft ready at its turn, and why" "#7 is a draft in acme/widget, which opens its pull requests as drafts that wait for their turn, so it was marked ready for review now" "$out"
check_not "#5018 p3: never the stop a held draft meets" "Stopped: #7 is a draft" "$out"

# Behind: brought up to date first, while still a draft, so the run marking it ready starts is never
# cancelled by an update after it, and the run tests the tree that merges.
draft_world 2
printf '%s\n' "$NEW" > "$ST/next-heads"; printf '%s' "$SKIPPED_ALL" > "$ST/rollup-after-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: a draft behind its base is updated once, marked ready once and merged" "0 1 1 1" "$rc $(count gh-calls 'pr update-branch') $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check_eq "#5018 p3: the update comes before the ready" "yes" "$([ "$(line_of 'pr update-branch')" -lt "$(line_of 'pr ready')" ] && echo yes || echo no)"
check "#5018 p3: the run that starts is said to test the updated head" "the run that tests head ${NEW:0:7} starts now" "$out"

# Not its turn yet: another helper on this Mac holds the turn, so the draft is not marked ready.
draft_world 0
"$BIN/take-turn" acme/widget 9
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5018 p3: a draft waiting in line is not marked ready, and is still waiting when its looks run out" "3 0" "$rc $(count gh-calls 'pr ready')"

draft_world 0
out="$(run 7 --squash)"; rc=$?
took_at="$(awk '/Took the turn both Macs share/ && !n { n = NR } END { print n }' <<< "$out")"
ready_at_line="$(awk '/so it was marked ready for review now/ && !n { n = NR } END { print n }' <<< "$out")"
check_eq "#5018 p4: a draft is marked ready only once it holds the turn both Macs share" "0 yes" "$rc $([ -n "$took_at" ] && [ -n "$ready_at_line" ] && [ "$took_at" -lt "$ready_at_line" ] && echo yes || echo no)"
draft_world 0
( . "$DIR/lib/shared-turn.sh"; st_open acme/widget "$WORKDIR/offline/acme/widget.git" "$WORKDIR/other-mac-ci" && st_take 1000000 "#9 from the other Mac" 600 3600; st_close ) >/dev/null
out="$(MWR_LINE_SECONDS=120 run 7 --squash)"; rc=$?
check_eq "#5018 p4: a draft whose shared turn the other Mac holds is not marked ready, and nothing merges" "3 0 0" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p4: it says who holds the turn both Macs share" "which #9 from the other Mac on test-mac holds" "$out"
rm -rf "$WORKDIR/other-mac-ci"

# No turn could be taken: the run would go on without one, so it is never this draft's turn and it
# is not marked ready; it stops saying why, merging nothing.
draft_world 0; : > "$WORKDIR/turns-not-a-folder"
out="$(MWR_TURN_DIR="$WORKDIR/turns-not-a-folder" run 7 --squash)"; rc=$?
check_eq "#5018 p3: with no turn to take, a draft is not marked ready and nothing merges" "1 0 0" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p3: the stop says no turn could be taken, and why" "Stopped: #7 is a draft in acme/widget, whose drafts are marked ready only at their turn to merge, and this run could not take a turn (could not make $WORKDIR/turns-not-a-folder/acme/widget)" "$out"
rm -f "$WORKDIR/turns-not-a-folder"

# A switch file that is there but says neither on nor off is not off: nothing is marked ready, and
# the stop names what is wrong with the file.
draft_world 0; printf '' > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: an empty switch file marks nothing ready and merges nothing" "1 0 0" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p3: the stop says the switch says neither on nor off, and why" "Stopped: The turn both Macs share decides #7's merge where drafts wait for their turn, and acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) says neither on nor off: the file is empty." "$out"
draft_world 0; printf 'enabled: true' > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check "#5018 p3: and a switch that is not JSON says so" "says neither on nor off: the file is not JSON." "$out"

# gh prints a notice on its error output after a clean read: the switch is judged by the file alone.
draft_world 0; printf 'A new release of gh is available: 2.99.0\n' > "$ST/dut-noise"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: a switch read with a notice on gh's error output is still on: marked ready once and merged" "0 1 1" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check_not "#5018 p3: and the notice is never read as a broken switch" "says neither on nor off" "$out"
rm -f "$ST/dut-noise"

# A switch that says off leaves a draft held, as in a repository with none.
draft_world 0; printf '{"enabled": false}' > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: switched off, the draft stops as a held one and is not marked ready" "1 0 0" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p3: with the stop it always met" "Stopped: #7 is a draft, and $SK_SAID" "$out"

# A switch that could not be read is not read as off: the draft is not marked ready and the stop says why.
draft_world 0; printf 'gh: Bad credentials (HTTP 401)\n' > "$ST/dut-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: an unread switch marks nothing ready and merges nothing" "1 0 0" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p3: the stop names the switch it could not read and gh's words" "whether acme/widget opens its pull requests as drafts that are marked ready at their turn (.claude/drafts-until-turn.json on its default branch) could not be read: gh exited 1: gh: Bad credentials (HTTP 401)" "$out"
check "#5018 p4: only after the same tries the shared turn's own reads get" "could not be read (try 2 of 3)" "$out"

draft_world 0; printf 'gh: Server Error (HTTP 502)\n' > "$ST/dut-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p4: a switch read that fails once is tried again, and the draft is marked ready and merged" "0 1 1" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p4: saying the read is tried again" "could not be read (try 1 of 3)" "$out"

# GitHub refuses the ready: stopped, saying so, nothing merged.
draft_world 0; printf 'GraphQL: Resource not accessible by integration (markPullRequestReadyForReview)\n' > "$ST/ready-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: a refused ready stops and merges nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 p3: naming GitHub's refusal" "Stopped: GitHub refused to mark #7 ready for review at its turn: GraphQL: Resource not accessible by integration" "$out"

# GitHub accepts the ready but goes on showing a draft: one ready only, a bounded wait, then a stop.
draft_world 0; : > "$ST/ready-unseen"
out="$(MWR_HEAD_LAG_SECONDS=300 MWR_POLL_SECONDS=60 run 7 --squash)"; rc=$?
check_eq "#5018 p3: a ready GitHub does not show is sent once, and nothing merges" "1 1 0" "$rc $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "#5018 p3: the stop says GitHub still shows a draft after it was marked ready" "Stopped: #7 was marked ready for review at its turn 5m ago, and GitHub still shows it as a draft" "$out"

# Stacked on a draft (claude-config#3118, #5106): where drafts wait for their turn, a draft base is
# one that merges at its own turn, so the pull request stacked on it waits for it rather than stop.
# The base's answer is in the shape test-merge-when-ready-untested.sh gives it.
DRAFT_BASE='[{"number":6,"state":"OPEN","author":{"login":"active"},"title":"Base change","isDraft":true,"mergeable":"MERGEABLE","statusCheckRollup":[]}]'
fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"; printf '%s\n' "$DRAFT_BASE" > "$ST/base-prs"
printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' 'printf main > "$ST/base-ref"' > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: a draft base where drafts wait for their turn is waited for, and it merges once moved onto main" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#5018 p3: the wait names the base it waits for" "Waiting for #6 (feat/base) to merge" "$out"
check_not "#5018 p3: never the stop for a held base" ", is a draft, so it will not merge" "$out"
# The switch could not be read: the stacked pull request stops rather than read a draft base either way.
fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"; printf '%s\n' "$DRAFT_BASE" > "$ST/base-prs"
printf 'gh: Bad credentials (HTTP 401)\n' > "$ST/dut-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3: an unread switch with a draft base stops and merges nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 p3: naming the base draft and the switch it could not read" "#6, the pull request for feat/base, is a draft, and whether acme/widget opens its pull requests as drafts that are marked ready at their turn" "$out"
# A draft base that conflicts, or has a check that did not pass, will not merge at its turn either,
# so where drafts wait for their turn it still stops the stacked pull request at once (#5106).
fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' '[{"number":6,"state":"OPEN","author":{"login":"active"},"title":"Base change","isDraft":true,"mergeable":"CONFLICTING","statusCheckRollup":[]}]' > "$ST/base-prs"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5018 p3: a draft base that conflicts stops it at once, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 p3: naming the base's conflict" '#6, the pull request for feat/base ("Base change"), conflicts with its base, so it will not merge while this waits' "$out"
fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' '[{"number":6,"state":"OPEN","author":{"login":"active"},"title":"Base change","isDraft":true,"mergeable":"MERGEABLE","statusCheckRollup":[{"__typename":"CheckRun","name":"deal","status":"COMPLETED","conclusion":"FAILURE"}]}]' > "$ST/base-prs"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5018 p3: a draft base with a check that did not pass stops it at once, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 p3: naming the base's failed check" '#6, the pull request for feat/base ("Base change"), has a check that did not pass (deal), so it will not merge while this waits' "$out"
# With no switch, a draft base is held, as it always was.
fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"; printf '%s\n' "$DRAFT_BASE" > "$ST/base-prs"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3 control: with no switch a draft base stops it, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 p3 control: saying the base is a draft" '#6, the pull request for feat/base ("Base change"), is a draft' "$out"

base_checked(){
  fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"
  jq -nc --argjson r "$1" '[{number:6,state:"OPEN",author:{login:"active"},title:"Base change",isDraft:false,mergeable:"MERGEABLE",statusCheckRollup:$r}]' > "$ST/base-prs"
}
deal(){
  jq -nc --arg c "$1" --arg at "$2" --arg w "${3:-tests}" \
    '{__typename:"CheckRun",name:"deal",workflowName:$w,status:(if $c == "" then "IN_PROGRESS" else "COMPLETED" end),conclusion:$c,startedAt:(if $at == "" then null else $at end)}'
}
BASE_STOP='#6, the pull request for feat/base ("Base change"), has a check that did not pass (deal), so it will not merge while this waits'
ONTO_MAIN='printf main > "$ST/base-ref"'
DEAL_FAILED_10="$(deal FAILURE 2026-12-30T10:00:00Z)"
DEAL_PASSED_1030="$(deal SUCCESS 2026-12-30T10:30:00Z)"
DEAL_FAILED_1030="$(deal FAILURE 2026-12-30T10:30:00Z)"

base_checked "[$DEAL_FAILED_10,$DEAL_PASSED_1030]"
printf '%s\n' "$ONTO_MAIN" > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#5869 a base whose failed check was run again and passed is waited for, and it merges once moved onto main" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#5869 the wait names the base whose check passed on its newest run" "Waiting for #6 (feat/base) to merge" "$out"
check_not "#5869 and no failed check is said of that base" "did not pass" "$out"
base_checked "[$DEAL_PASSED_1030,$DEAL_FAILED_10]"
printf '%s\n' "$ONTO_MAIN" > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#5869 the newest run is the one started last, wherever GitHub lists it" "0 1" "$rc $(count gh-calls 'pr merge')"

base_checked "[$(deal SUCCESS 2026-12-30T10:00:00Z),$DEAL_FAILED_1030]"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5869 a base whose newest run of a check failed stops it at once, merging nothing" "1 0 0" "$rc $(count sleeps .) $(count gh-calls 'pr merge')"
check "#5869 naming the check whose newest run failed" "$BASE_STOP" "$out"
base_checked "[$DEAL_PASSED_1030,$DEAL_FAILED_1030]"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5869 two runs begun in the same second, one failed, stop it at once" "1 0 0" "$rc $(count sleeps .) $(count gh-calls 'pr merge')"
check "#5869 naming the check that failed beside a pass of the same second" "$BASE_STOP" "$out"
base_checked "[$DEAL_FAILED_10,$(deal SUCCESS 2026-12-30T10:30:00.500Z)]"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5869 a later pass whose date is in a form that cannot be read does not answer for a failure" "1 0 0" "$rc $(count sleeps .) $(count gh-calls 'pr merge')"
check "#5869 naming the check whose runs could not be put in order" "$BASE_STOP" "$out"
base_checked "[$(deal FAILURE ""),$DEAL_PASSED_1030]"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5869 a failed run with no date beside a dated pass stops it at once" "1 0 0" "$rc $(count sleeps .) $(count gh-calls 'pr merge')"
base_checked "[$DEAL_FAILED_10,$(deal SUCCESS 2026-12-30T10:30:00Z other)]"
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#5869 a pass in another workflow's job of the same name does not answer for a failure" "1 0 0" "$rc $(count sleeps .) $(count gh-calls 'pr merge')"
check "#5869 naming the check that failed in its own workflow" "$BASE_STOP" "$out"

base_checked "[$DEAL_FAILED_10,$(deal "" "")]"
printf '%s\n' "jq -nc --argjson r '[$DEAL_FAILED_10,$DEAL_FAILED_1030]' '[{number:6,state:\"OPEN\",author:{login:\"active\"},title:\"Base change\",isDraft:false,mergeable:\"MERGEABLE\",statusCheckRollup:\$r}]' > \"\$ST/base-prs\"" > "$ST/on-sleep"
out="$(MWR_MAX_POLLS=4 run 7 --squash)"; rc=$?
check_eq "#5869 a base whose failed check is being run again is waited on for a look, and stops once that run fails too" "1 1 0" "$rc $(count sleeps .) $(count gh-calls 'pr merge')"
check "#5869 the wait on a base whose check is being run again names it" "Waiting for #6 (feat/base) to merge" "$out"
check "#5869 the stop comes when the run again has failed" "$BASE_STOP" "$out"

base_checked '"oops"'
out="$(run 7 --squash)"; rc=$?
check_eq "#5869 a base whose checks are not a list is not a base with no failed check: it stops, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5869 saying the base pull request could not be read" "could not read the pull request for #7's base branch feat/base" "$out"
check_not "#5869 and never waiting on a base it could not read" "Waiting for #6" "$out"
base_checked '["oops"]'
out="$(run 7 --squash)"; rc=$?
check_eq "#5869 a base with a check that is no record stops it, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5869 saying the base pull request with such a check could not be read" "could not read the pull request for #7's base branch feat/base" "$out"

fresh "$OLD" 0 "$GREEN"; printf 'feat/base' > "$ST/base-ref"
printf '%s\n' '[{"number":6,"state":"OPEN","author":{"login":"active"}}]' > "$ST/base-prs"
printf '%s\n' "$ONTO_MAIN" > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#5869 control: a base GitHub lists no checks for is waited for as before, and it merges once moved" "0 1" "$rc $(count gh-calls 'pr merge')"
check "#5869 control: naming the base it waits for" "Waiting for #6 (feat/base) to merge" "$out"

fresh "$OLD" 0 "$GREEN"; printf '%s' "$DUT_ON" > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 p3 control: a pull request that is not a draft merges with the switch read once and no ready" "0 1 0" "$rc $(count gh-calls 'drafts-until-turn') $(count gh-calls 'pr ready')"

# Control: a workflow with a job that ran beside one that was skipped is ready as it was.
fresh "$OLD" 0 "$SOME_SKIPPED"
out="$(run 7 --squash)"; rc=$?
check_eq "#5018 control: a skipped job beside a job of its workflow that ran does not hold the merge" "0 1" "$rc $(count gh-calls 'pr merge')"
check_not "#5018 control: and nothing is said of a workflow that ran nothing" "a workflow that ran nothing" "$out"

# Control: a draft none of whose workflows skipped every job is left to the gates and to GitHub.
fresh "$OLD" 0 "$GREEN"; : > "$ST/draft"
out="$(run 7 --squash)"; rc=$?
check_not "#5018 control: a draft with no skipped workflow is not stopped by this rule" "is a draft, and" "$out"

# An answer that names no workflow for the skipped jobs cannot say which workflow ran nothing, so
# the rule would see none. It stops and names the checks it could not place.
fresh "$OLD" 0 "$(printf '%s' "$SKIPPED_ALL" | jq -c 'map(del(.workflowName))')"
ex_wf tests.yml "$WF_TESTS"; printf '%s' "$RUNS_SKIPPED" > "$ST/runs"
out="$(MWR_NO_CHECKS_GRACE_SECONDS=600 run 7 --squash)"; rc=$?
check_eq "#5018 skipped jobs GitHub's answer names no workflow for stop the run and merge nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#5018 naming the checks that could not be placed" "on #7's head ${OLD:0:7}, GitHub's answer names no workflow for the skipped deal, suite, $SK_PART" "$out"
check_not "#5018 and never calling the head green" "is green, up to date" "$out"

# A draft's skipped jobs stamped as started after the run that marking it ready began: the run
# that ran is the verdict, so a head it tested green merges and is not waited on.
fresh "$OLD" 0 "[$(sk_check suite SKIPPED 2026-12-13T02:40:03Z 61),$(sk_check suite SUCCESS 2026-12-13T02:40:00Z 62)]"
ex_wf tests.yml "$WF_TESTS"; printf '%s' "$RUNS_SKIPPED_THEN_DONE" > "$ST/runs"
out="$(MWR_NO_CHECKS_GRACE_SECONDS=600 run 7 --squash)"; rc=$?
check_eq "#5018 a run that passed merges beside a skipped run of the same check stamped after it" "0 1" "$rc $(count gh-calls 'pr merge')"
check_not "#5018 and the head is not waited on as a workflow that ran nothing" "a workflow that ran nothing" "$out"

# =================================================================================================
# 10. The changelog record gate is asked too (claude-config#1178). Nine Slate pull requests merged
#     through this helper between 2026-10-07 and 2026-10-12 with no changelog/* label: the helper
#     asked only the checks and review gates, and the typed command that started it is not a merge
#     the changelog gate recognises, so require-changelog-tag.sh saw none of them.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"
printf 'PR #7 carries no usable changelog record. It has no changelog/* label.' > "$ST/changelog-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 a refusal from the changelog record gate stops it" "1" "$rc"
check "#1178 carrying that gate's own reason" "no changelog/* label" "$out"
check "#1178 and naming the gate that refused" "require-changelog-tag.sh refused" "$out"
check_eq "#1178 and nothing is merged past it" "0" "$(count gh-calls 'pr merge')"

# Asked FIRST, before any wait: the record does not depend on the head or its checks, so a missing
# label is known at once, and finding it after a twelve minute CI run and a lessons review costs
# both (L667).
fresh "$OLD" 0 "$PENDING"
printf 'PR #7 carries no usable changelog record.' > "$ST/changelog-gate-deny"
out="$(MWR_MAX_POLLS=3 run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 a missing record stops it before it waits on checks" "1" "$rc"
check_eq "#1178 with no wait at all" "0" "$(count sleeps '^30$')"
check_eq "#1178 and no lessons review started for a merge that cannot happen" "0" "$(count review-calls '^start')"

# A run resumed after the merge landed reports it merged, not refused: the record is asked only of an
# open pull request.
fresh "$OLD" 0 "$GREEN"
: > "$ST/merged"
printf 'PR #7 carries no usable changelog record.' > "$ST/changelog-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 an already merged pull request is reported merged, whatever its record" "0" "$rc"
check "#1178 in those words" "already merged" "$out"

# And asked again at the merge, about the exact pinned command, because a label can be taken off
# while the helper waits.
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --repo acme/widget --squash --delete-branch)"; rc=$?
check_eq "#1178 with a record the merge goes through" "0" "$rc"
check "#1178 the changelog gate judges the exact pinned merge command" "gh pr merge 7 --repo acme/widget --squash --match-head-commit $OLD" "$(cat "$ST/changelog-gate-payloads" 2>/dev/null)"
check "#1178 the merge line names every gate, not two" "every merge gate allows it" "$out"

fresh "$OLD" 0 "$PENDING"
printf '%s\n' "printf '%s' '$GREEN' > \"\$ST/rollup\"; printf 'label removed' > \"\$ST/changelog-gate-deny\"" > "$ST/on-sleep"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 a record removed during the wait stops the merge" "1" "$rc"
check "#1178 in the gate's words" "label removed" "$out"
check_eq "#1178 and nothing is merged" "0" "$(count gh-calls 'pr merge')"

# A gate that cannot be run is a refusal, never a pass (L98).
fresh "$OLD" 0 "$GREEN"
out="$(MWR_CHANGELOG_GATE="$WORKDIR/no-such-gate.sh" run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 a changelog gate that is not there stops it" "1" "$rc"
check_eq "#1178 and nothing is merged" "0" "$(count gh-calls 'pr merge')"

# The REAL gate decides, against a registry that gates acme/widget (L52).
REG="$WORKDIR/repos.json"
printf '%s\n' '{"repos":[{"name":"Widget","repo":"acme/widget","changelogFrom":"2026-01-01"}]}' > "$REG"
fresh "$OLD" 0 "$GREEN"
out="$(CHANGELOG_REGISTRY="$REG" MWR_CHANGELOG_GATE="$DIR/require-changelog-tag.sh" run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 the real require-changelog-tag.sh refuses an unlabelled pull request through the helper" "1" "$rc"
check "#1178 its reason is shown" "carries no usable changelog record" "$out"
check_eq "#1178 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
fresh "$OLD" 0 "$GREEN"
printf '%s' '[{"name":"changelog/technical"}]' > "$ST/labels"
out="$(CHANGELOG_REGISTRY="$REG" MWR_CHANGELOG_GATE="$DIR/require-changelog-tag.sh" run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1178 control: the real gate lets a labelled pull request through the helper" "0" "$rc"

# An announcement merges through the helper on an approval that was only ever in the session
# (claude-config#3742 item 1). The helper hands every gate a payload naming no transcript and a
# session id that is no session's, so the real gate can find his approval only on the record. His
# answer gets there when he gives it: announce-answer-note.sh, the real hook, runs once the picker is
# answered and notes it, and the gate's question reads it back from the session's own transcript.
# No label command and no typed merge ran in between, which is what used to write an approval.
REG_ANN="$WORKDIR/repos-announce.json"
printf '%s\n' '{"repos":[{"name":"Widget","repo":"acme/widget","changelogFrom":"2026-01-01","announceChannel":"C0000TEST02"}]}' > "$REG_ANN"
ANN_WORDING=$'@here\n**Handing a call back**\n\nYou can now hand a call back to the queue.'
ANN_BODY=$'prose\n\n## Changelog\nAgents can now hand a call back to the queue.\n\n## Announcement\n'"$ANN_WORDING"$'\n\n## Testing\nran it'
ANN_RECORD="$WORKDIR/announce-record"
ann_fresh() { fresh "$OLD" 0 "$GREEN"; printf '%s' '[{"name":"changelog/announce"}]' > "$ST/labels"; printf '%s' "$ANN_BODY" > "$ST/body"; }
# The gate gives the readability check (lib/picker-check.mjs, run under node) a short time limit,
# which a loaded runner's node start can use up (#4400). These rows are about the route through the helper,
# not about that check, so a node in front of the real one answers it at once, as ANN_PICKER_CHECK
# says: readable, the one picker read as written; none, an answer with no verdict in it, a check
# that cannot answer. Every other node call goes to the real node. The check itself, a late one
# included, is test-db-approval-picker-check.sh's. A verdict for other than one picker is refused
# by the gate as unreadable, so a change in how many it asks about fails these rows rather than
# passing them.
ANN_NODE="$WORKDIR/node-picker-check"; mkdir -p "$ANN_NODE"
ANN_REAL_NODE="$(command -v node)"
cat > "$ANN_NODE/node" <<'SH'
#!/bin/bash
case " $* " in
  *"/picker-check.mjs "*)
    cat >/dev/null
    case "${ANN_PICKER_CHECK:-}" in
      readable) printf '{"faults": [null]}\n'; exit 0 ;;
      none) exit 0 ;;
      *) echo "the stand in node was given no ANN_PICKER_CHECK" >&2; exit 9 ;;
    esac ;;
esac
exec "$ANN_REAL_NODE" "$@"
SH
chmod +x "$ANN_NODE/node"
ann_run() { CHANGELOG_REGISTRY="$REG_ANN" ANNOUNCE_APPROVALS_DIR="$ANN_RECORD" MWR_CHANGELOG_GATE="$DIR/require-changelog-tag.sh" \
  ANN_PICKER_CHECK="${ANN_PICKER_CHECK:-readable}" ANN_REAL_NODE="$ANN_REAL_NODE" PATH="$ANN_NODE:$PATH" run 7 --repo acme/widget --squash; }
if . "$DIR/lib/announce-approval-fixture.sh" 2>/dev/null && declare -F aaf_shown >/dev/null; then ok
else bad "#3742 lib/announce-approval-fixture.sh is missing beside this suite, so no session could be built"; aaf_shown() { :; }; aaf_talk() { :; }; fi
ann_fresh
out="$(ann_run)"; rc=$?
check_eq "#3742 control: an announcement nobody asked Dan about is refused through the helper" "1" "$rc"
check "#3742 in the gate's words" "its announcement is not wording Dan approved" "$out"
check_eq "#3742 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
# The session asks him: the file opened in front of him, the picker put, the hook on his answer, and
# then his answer in the transcript, which Claude Code writes after the hook has run.
ann_file="$(aaf_shown "$WORKDIR/announce-wording" "$WORKDIR/announce-talk.jsonl" "$ANN_WORDING")"
ann_picker="$(aaf_talk "$WORKDIR/announce-talk.jsonl" put acme/widget "$ann_file")"
noted="$(aaf_talk "$WORKDIR/announce-talk.jsonl" payload "$ann_picker" acme/widget "$ann_file" | ANNOUNCE_APPROVALS_DIR="$ANN_RECORD" bash "$DIR/announce-answer-note.sh" 2>&1)"; rc=$?
check_eq "#3742 the hook that notes his answer runs clean and says nothing" "0|" "$rc|$noted"
aaf_talk "$WORKDIR/announce-talk.jsonl" answer "$ann_picker" acme/widget "$ann_file"
# His answer is not taken while whether he could read the picker cannot be checked: the same session
# and the same Approve as the merge below, with only the check's answer gone (#4400 item 4).
ann_fresh
out="$(ANN_PICKER_CHECK=none ann_run)"; rc=$?
check_eq "#4400 a readability check that cannot answer keeps his Approve from being taken through the helper" "1" "$rc"
check "#4400 in the gate's words" "whether Dan could read the picker he answered" "$out"
check_eq "#4400 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
check_eq "#4400 and no approval of his is written to the record" "" "$(grep '"kind": "approved"' "$ANN_RECORD/record.jsonl" 2>/dev/null)"
ann_fresh
out="$(ann_run)"; rc=$?
check_eq "#3742 R2 still possible: an announcement he approved in the session merges through the helper, which names no session ($(printf '%s' "$out" | tr '\n' ' ' | cut -c1-900))" "0" "$rc"
check_eq "#3742 and it is merged" "1" "$(count gh-calls 'pr merge')"
check "#3742 his approval is on the record, with pull request 7 as the one that used it" '"kind": "used"' "$(grep '"pr": 7' "$ANN_RECORD/record.jsonl" 2>/dev/null)"
check "#3742 as an approval of his, read back from the transcript" "\"picker\": \"$ann_picker\"" "$(grep '"kind": "approved"' "$ANN_RECORD/record.jsonl" 2>/dev/null)"
# The same route with his Not yet: the note is taken and approves nothing.
ANN_RECORD="$WORKDIR/announce-record-notyet"
ann_file="$(aaf_shown "$WORKDIR/announce-wording-notyet" "$WORKDIR/announce-talk-notyet.jsonl" "$ANN_WORDING")"
ann_picker="$(aaf_talk "$WORKDIR/announce-talk-notyet.jsonl" put acme/widget "$ann_file")"
aaf_talk "$WORKDIR/announce-talk-notyet.jsonl" payload "$ann_picker" acme/widget "$ann_file" | ANNOUNCE_APPROVALS_DIR="$ANN_RECORD" bash "$DIR/announce-answer-note.sh" >/dev/null 2>&1
aaf_talk "$WORKDIR/announce-talk-notyet.jsonl" answer "$ann_picker" acme/widget "$ann_file" "Not yet"
ann_fresh
out="$(ann_run)"; rc=$?
check_eq "#3742 R2: his Not yet, noted by the same hook, merges nothing through the helper" "1" "$rc"
check_eq "#3742 and nothing is merged" "0" "$(count gh-calls 'pr merge')"

# The design score gate (#1364) is asked at the merge as well: a pull request whose closing keywords
# name a Match the settled design issue below 100% is not merged through the helper any more than
# when typed.
fresh "$OLD" 0 "$GREEN"
printf 'Match the settled design is below 100%% on the code being merged.' > "$ST/design-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1364 a merge the design score gate refuses stops the helper" "1" "$rc"
check "#1364 in the gate's words" "below 100% on the code being merged" "$out"
check_eq "#1364 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1364 with the design score gate allowing it, the merge goes through" "0" "$rc"
check "#1364 the design score gate judges the exact pinned merge command" "gh pr merge 7 --repo acme/widget --squash --match-head-commit $OLD" "$(cat "$ST/design-gate-payloads" 2>/dev/null)"

# The verification run gate (#1529) is asked at the merge, about the exact pinned command: its
# records are about a head, so a verdict read before the wait would be about a head that may move.
fresh "$OLD" 0 "$GREEN"
printf 'Refusing to merge PR #7 at 1111111 until every area it touches has a passing verification run there.' > "$ST/verify-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1529 a merge the verification run gate refuses stops the helper" "1" "$rc"
check "#1529 in the gate's words" "has a passing verification run there" "$out"
check "#1529 and the stop names the gate" "require-verification-run.sh refused" "$out"
check_eq "#1529 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
fresh "$OLD" 0 "$GREEN"
printf 'Verification merge check, warn mode, so this merge is allowed. PR #7 would be refused in block mode.' > "$ST/verify-gate-context"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1529 a warn mode allow lets the merge through" "0" "$rc"
check "#1529 the verification gate judges the exact pinned merge command" "gh pr merge 7 --repo acme/widget --squash --match-head-commit $OLD" "$(cat "$ST/verify-gate-payloads" 2>/dev/null)"
check "#1529 and the warn verdict it hands back is shown in the log, not dropped" "would be refused in block mode" "$out"

# The closing keyword gate (#1550) is asked once before the wait, since a body does not depend on the
# head or its checks (L667), and again at the merge, about the exact pinned command, because the body
# can be edited while this waits.
fresh "$OLD" 0 "$PENDING"
printf 'Refusing to merge PR #7: this body says otherwise about #4358.' > "$ST/closing-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1550 a body the closing keyword gate refuses stops the helper" "1" "$rc"
check "#1550 in the gate's words, naming it" "check-closing-merge.sh refused the merge of #7 before any wait" "$out"
check_eq "#1550 before any wait" "0" "$(count sleeps '.')"
check_eq "#1550 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1550 with the closing keyword gate allowing it, the merge goes through" "0" "$rc"
check "#1550 the closing keyword gate judges the exact pinned merge command" "gh pr merge 7 --repo acme/widget --squash --match-head-commit $OLD" "$(cat "$ST/closing-gate-payloads" 2>/dev/null)"
fresh "$OLD" 0 "$PENDING"
printf '%s\n' "printf '%s' '$GREEN' > \"\$ST/rollup\"; printf 'body now says #4358 stays open' > \"\$ST/closing-gate-deny\"" > "$ST/on-sleep"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1550 a body edited during the wait stops the merge" "1" "$rc"
check "#1550 in the gate's words" "body now says #4358 stays open" "$out"
check_eq "#1550 and nothing is merged" "0" "$(count gh-calls 'pr merge')"

# The work names gate (#1995) is asked at the same two moments, for the same reasons: a title, a
# description and the commit messages do not depend on the head's checks, and can change while this
# waits.
fresh "$OLD" 0 "$PENDING"
printf 'Refusing to merge PR #7: it names a work organisation. title:1: a work organisation name' > "$ST/work-names-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1995 a pull request the work names gate refuses stops the helper" "1" "$rc"
check "#1995 in the gate's words, naming it" "check-work-names-merge.sh refused the merge of #7 before any wait" "$out"
check_eq "#1995 before any wait" "0" "$(count sleeps '.')"
check_eq "#1995 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1995 with the work names gate allowing it, the merge goes through" "0" "$rc"
check "#1995 the work names gate judges the exact pinned merge command" "gh pr merge 7 --repo acme/widget --squash --match-head-commit $OLD" "$(cat "$ST/work-names-gate-payloads" 2>/dev/null)"
fresh "$OLD" 0 "$PENDING"
printf '%s\n' "printf '%s' '$GREEN' > \"\$ST/rollup\"; printf 'title now names a work organisation' > \"\$ST/work-names-gate-deny\"" > "$ST/on-sleep"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1995 a title edited during the wait stops the merge" "1" "$rc"
check "#1995 in the gate's words" "title now names a work organisation" "$out"
check_eq "#1995 and nothing is merged" "0" "$(count gh-calls 'pr merge')"

# The lessons gate (#3343) is asked at the same two moments. Whether Dan has answered for the lesson
# entries a pull request changes is known at once, so a merge waiting for him stops before a check
# run and a lessons review are spent on it (L667); and a push while this waits can change an entry,
# so it is asked again at the pinned merge. Its refusal is a decision: one ask, a stop, no retry.
fresh "$OLD" 0 "$PENDING"
printf 'Refusing to merge PR #7: it changes lesson entries in payload/LESSONS.md, and Dan has not answered the lesson picker for them.' > "$ST/lessons-gate-deny"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#3343 a pull request the lessons gate refuses stops the helper" "1" "$rc"
check "#3343 in the gate's words, naming it" "lessons-merge-gate.sh refused the merge of #7 before any wait: Refusing to merge PR #7: it changes lesson entries" "$out"
check_eq "#3343 before any wait" "0" "$(count sleeps '.')"
check_eq "#3343 asked once, not again and again" "1" "$(grep -c 'tool_input' "$ST/lessons-gate-payloads" 2>/dev/null || true)"
check_eq "#3343 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#3343 with the lessons gate allowing it, the merge goes through" "0" "$rc"
check "#3343 the lessons gate judges the exact pinned merge command" "gh pr merge 7 --repo acme/widget --squash --match-head-commit $OLD" "$(cat "$ST/lessons-gate-payloads" 2>/dev/null)"
check_eq "#3343 asked before the wait and again at the merge" "2" "$(grep -c 'tool_input' "$ST/lessons-gate-payloads" 2>/dev/null || true)"
fresh "$OLD" 0 "$PENDING"
printf '%s\n' "printf '%s' '$GREEN' > \"\$ST/rollup\"; printf 'an entry changed after Dan answered' > \"\$ST/lessons-gate-deny\"" > "$ST/on-sleep"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#3343 an entry changed during the wait stops the merge" "1" "$rc"
check "#3343 in the gate's words" "lessons-merge-gate.sh refused the merge of #7 at ${OLD:0:7}: an entry changed after Dan answered" "$out"
check_eq "#3343 and nothing is merged" "0" "$(count gh-calls 'pr merge')"
# Every script this helper runs is named from the environment only under the test marker
# (claude-config#2231 for the work names gate, #2317 for the rest): a script named there would stand
# in for a merge gate, the lessons review or the worktree check on every merge this helper makes.
# Outside a test run the installed one beside the helper is run instead. The real installed scripts
# would reach GitHub and start a real lessons review, so these cases run a copy of the helper from a
# folder of its own, whose installed scripts are stand ins that log their own name and then answer
# as this suite's stubs do. Every setting names a decoy that logs and refuses, and outside a test run
# no decoy may ever run.
# The installed copy, its stand ins, the decoys and fake_in are lib/merge-when-ready-harness.sh's,
# since section 20 (test-merge-when-ready-heads.sh) runs it too.
for marker in "" 0; do
  fresh "$OLD" 0 "$GREEN"
  out="$(fake_in "$REPO" HOOK_TESTS_RUNNING="$marker" bash "$FAKE_HELPER" 7 --repo acme/widget --squash)"; rc=$?
  check_eq "#2317 outside a test run (marker '$marker') no script named in the environment is run" "" "$(cat "$ST/decoys-asked" 2>/dev/null)"
  check_eq "#2317 and the merge goes through the installed gates (marker '$marker')" "0" "$rc"
  for g in block-red-merge.sh pr-review-gate.sh require-changelog-tag.sh design-score-gate.sh \
           require-verification-run.sh check-closing-merge.sh check-work-names-merge.sh lessons-merge-gate.sh \
           lib/pr-review.sh; do
    check "#2317 outside a test run the installed $g is run (marker '$marker')" "$g" "$(cat "$ST/installed-asked" 2>/dev/null)"
  done
done
# Control: under the marker each setting is still the test's own, so the seam the suite uses works.
fresh "$OLD" 0 "$GREEN"
out="$(fake_in "$REPO" HOOK_TESTS_RUNNING=1 bash "$FAKE_HELPER" 7 --repo acme/widget --squash)"; rc=$?
check "#2317 control: under the test marker a script named in the environment is run" "ran" "$(cat "$ST/decoys-asked" 2>/dev/null)"
check_eq "#2317 control: and its refusal stops the merge" "0" "$(count gh-calls 'pr merge')"
# The wait and the clock (claude-config#2399): a head whose checks are pending makes the helper wait
# once, and the queued step turns them green during that wait, so the run both sleeps and reads the
# clock before it merges.
for marker in "" 0; do
  fresh "$OLD" 0 "$PENDING"
  printf '%s\n' "printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
  out="$(fake_in "$REPO" HOOK_TESTS_RUNNING="$marker" bash "$FAKE_HELPER" 7 --repo acme/widget --squash)"; rc=$?
  check_eq "#2399 outside a test run (marker '$marker') the merge goes through after its wait" "0" "$rc"
  check_eq "#2399 outside a test run (marker '$marker') the sleep named in MWR_SLEEP is never run" "" "$(cat "$ST/decoy-sleeps" 2>/dev/null)"
  check_eq "#2399 outside a test run (marker '$marker') the clock named in MWR_NOW is never read" "" "$(cat "$ST/decoy-nows" 2>/dev/null)"
  check "#2399 outside a test run (marker '$marker') the sleep on the PATH does the wait" "30" "$(cat "$ST/path-sleeps" 2>/dev/null)"
  check "#2399 outside a test run (marker '$marker') the date on the PATH is the clock" "read" "$(cat "$ST/path-dates" 2>/dev/null)"
done
# Control: under the marker both settings are the test's own, so the seam every case above uses works.
fresh "$OLD" 0 "$PENDING"
printf '%s\n' "printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
out="$(fake_in "$REPO" HOOK_TESTS_RUNNING=1 MWR_RED_GATE="$STUBS/red-gate.sh" MWR_REVIEW_GATE="$STUBS/review-gate.sh" \
  MWR_CHANGELOG_GATE="$STUBS/changelog-gate.sh" MWR_DESIGN_GATE="$STUBS/design-gate.sh" MWR_VERIFY_GATE="$STUBS/verify-gate.sh" \
  MWR_CLOSING_GATE="$STUBS/closing-gate.sh" MWR_WORK_NAMES_GATE="$STUBS/work-names-gate.sh" MWR_REVIEW_LIB="$STUBS/pr-review.sh" \
  MWR_LESSONS_GATE="$STUBS/lessons-gate.sh" MWR_WORKTREE_CHECK= bash "$FAKE_HELPER" 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2399 control: under the test marker the merge goes through after its wait" "0" "$rc"
check "#2399 control: under the test marker the sleep named in MWR_SLEEP does the wait" "30" "$(cat "$ST/decoy-sleeps" 2>/dev/null)"
check "#2399 control: under the test marker the clock named in MWR_NOW is read" "read" "$(cat "$ST/decoy-nows" 2>/dev/null)"
check_eq "#2399 control: and the sleep on the PATH is not run" "" "$(cat "$ST/path-sleeps" 2>/dev/null)"

# A read of the injected clock that gives no time is asked again (claude-config#2327). The clock is a
# command the helper runs, so a read can come back empty when that command could not run (no process
# to spare under load, a clock file a full disk left empty), and the helper read the real clock in
# its place: one look at an epoch near 1.8 billion, against the suite's clock near a million, crossed
# every deadline and line budget at once. Injected (2327 evidence), one empty read was enough to stop
# a case with three pull requests ahead at its line budget with the line still moving. Here every fourth read
# answers nothing, and the run must come out exactly as a run on a whole clock does.
cat > "$BIN/gappy-now" <<'EOS'
#!/usr/bin/env bash
n=$(( $(cat "$ST/now-reads" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$ST/now-reads"
[ $(( n % 4 )) -eq 0 ] && exit 0
cat "$ST/clock"
EOS
chmod +x "$BIN/gappy-now"
fresh "$OLD" 0 "$PENDING"
printf '%s\n' ':' ':' "printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
out="$(MWR_NOW="$BIN/gappy-now" MWR_DEADLINE_SECONDS=900 run 7 --squash)"; rc=$?
check_eq "#2327 a clock read that answers nothing now and then does not stop the run" "0" "$rc"
check "#2327 and the merge landed" "Merged #7 in acme/widget at ${OLD:0:7}" "$out"
check_not "#2327 never out of time" "Out of time" "$out"
check_eq "#2327 every elapsed figure it said is on the injected clock (none past the 90s it ran)" "" "$(grep -oE '^merge-when-ready: \[[^]]*\]' <<<"$out" | grep -vE '\[(0s|[0-9]{1,2}s|1m [0-9]{2}s)\]')"
check_not "#2327 and it never said it read the real clock" "real clock" "$out"
check "#2327 control: the clock did answer nothing on some reads" "yes" "$( [ "$(cat "$ST/now-reads" 2>/dev/null || echo 0)" -ge 4 ] && echo yes || echo no)"
# A clock that never answers is said, naming the setting, rather than read past in silence (L11).
printf '#!/usr/bin/env bash\nexit 0\n' > "$BIN/mute-now"; chmod +x "$BIN/mute-now"
fresh "$OLD" 0 "$GREEN"
out="$(MWR_NOW="$BIN/mute-now" run 7 --squash)"; rc=$?
check "#2327 a clock that never answers is said, naming MWR_NOW" "the clock named in MWR_NOW ($BIN/mute-now) gave no time in 3 reads, so the real clock is read instead" "$out"

# THE CLASS (L30, L96): the gates this helper asks must be every gate a typed merge meets. The list
# here is written by hand, so it is checked against the hooks block: every PreToolUse Bash hook that
# recognises a merge through the shared reader (mt_runs_merge or mt_is_pr_merge) must be asked, or
# a merge through this helper skips it, which is exactly how the changelog gate was skipped.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
if [ -z "$SETTINGS" ]; then
  bad "#1178 neither settings.hooks.json nor settings.json beside $DIR, so the merge gates cannot be listed"
else
  . "$DIR/lib/merge-gates.sh"
  typed_gates="$(mg_gate_files "$SETTINGS" "$DIR")"
  helper_gates="$(grep -oE '\$MWR_HOOKS/[A-Za-z0-9_.-]+\.sh' "$HELPER" | sed 's#.*/##' | sort -u)"
  # The control: the listing must find the gate this suite already proves the helper asks, or an
  # empty listing would agree with anything (L98).
  check "#1178 control: the hooks block lists block-red-merge.sh as a merge gate" "block-red-merge.sh" "$typed_gates"
  missing="$(comm -23 <(printf '%s\n' "$typed_gates") <(printf '%s\n' "$helper_gates"))"
  check_eq "#1178 every merge gate a typed merge meets is asked by merge-when-ready.sh" "" "$missing"
fi

echo
mwr_harness_result
