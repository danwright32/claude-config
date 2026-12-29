#!/usr/bin/env bash
# send-gate: scans hooks/lib/pr-opening-check.sh hooks/lib/ci-direct-checks.py hooks/lib/ai-review-common.sh hooks/lib/merge-ahead.sh
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/pr-opening-check-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/pr-opening-check-harness.sh is missing, so there is no fixture repository to check. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "a repository with no whole repository checks asks for none, and still brings the base in"
mk plain bare
verdict
check_eq "the verdict is that none is needed" "10" "$VRC"
main_moves other.txt "from main"
run
check_eq "the check exits 0" "0" "$RC"
check "it brought the base in" "was brought into feat/x with a merge commit" "$OUT"
check "and says no whole repository check was run" "This repository has no whole repository checks, so none was run" "$OUT"
check "its PASSED line says the lessons review is done" "and its lessons review is done. This repository has no whole repository checks, so none was run." "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
printf '1\n' > "$W/review-rc"; printf 'failed\n' > "$W/review-status"
run
check_eq "there too, a review that did not finish as a review is not held" "0" "$RC"
check "and its PASSED line says the review did not finish and that the merge gate asks for it again" "). Its lessons review did not finish, so the merge gate asks for it again. This repository has no whole repository checks, so none was run." "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_not "and no line of that run calls the review done" "its lessons review is done" "$OUT"
rm -f "$W/review-rc" "$W/review-status"

echo "lib/ci-direct-checks.py reads the scripts a pull request workflow runs on the base and head"
D="$W/direct-fixture"; mkdir -p "$D/.github/workflows" "$D/tools" "$D/tests"
: > "$D/tools/ci-one.sh"; : > "$D/tests/audit.sh"; : > "$D/tools/ci-infra.sh"; : > "$D/tools/ci-push-only.sh"
cat > "$D/.github/workflows/a.yml" <<'YML'
on:
  push:
  pull_request:
jobs:
  one:
    steps:
      - name: Reads the pull request in its condition
        if: github.event_name == 'pull_request'
        run: |
          # bash tools/ci-commented.sh "$1"
          bash tools/ci-one.sh "$1" "$2"
      - name: Reads the pull request in its environment
        env:
          PR_BASE: ${{ github.event.pull_request.base.sha }}
        run: |
          base="$PR_BASE"
          bash tests/audit.sh "$base"
      - name: Reads the pull request and runs a script on files
        env:
          REUSE_BASE: ${{ github.event.pull_request.base.sha }}
        run: |
          REUSE_TREE="$tree" bash tools/ci-infra.sh > "$RUNNER_TEMP/out"
          bash tools/ci-infra.sh "$RUNNER_TEMP/a" "$COUNT"
          bash tools/ci-missing.sh "$1"
      - name: Does not read the pull request
        run: bash tools/ci-push-only.sh "$1"
YML
cat > "$D/.github/workflows/b.yml" <<'YML'
on:
  schedule:
    - cron: '0 5 * * *'
jobs:
  nightly:
    steps:
      - name: Not a pull request workflow
        if: github.event_name == 'pull_request'
        run: bash tools/ci-one.sh "$1"
YML
got="$(python3 "$DIRECT" "$D" 2>&1)"; drc=$?
check_eq "it exits 0" "0" "$drc"
check_eq "it lists each script a step that reads the pull request runs on simple arguments, with how many" $'tests/audit.sh\t1\ntools/ci-one.sh\t2' "$got"
got="$(python3 "$DIRECT" "$W/no-such-folder" 2>&1)"; drc=$?
check_eq "a folder with no workflows lists nothing and exits 0" "0:" "$drc:$got"
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -n "$ROOT" ] && [ -d "$ROOT/.github/workflows" ]; then
  real="$(python3 "$DIRECT" "$ROOT" 2>&1)"; drc=$?
  check_eq "on this repository's own workflows it exits 0" "0" "$drc"
  [ -n "$real" ] && ok || bad "this repository's workflows run scripts on the pull request's base, and none was read"
  while IFS=$'\t' read -r p n; do
    [ -n "$p" ] || continue
    [ -f "$ROOT/$p" ] && ok || bad "it read $p from the workflows, which this tree does not hold"
  done <<REAL
$real
REAL
  bash "$CHECK" verdict --dir "$ROOT" --sha "$(git -C "$ROOT" rev-parse HEAD)" >/dev/null 2>&1; vrc=$?
  check_eq "this repository is one that has whole repository checks: a head never checked is not passed" "4" "$vrc"
fi

echo "lib/ci-direct-checks.py --dispatch reads which pull request workflows can be started by hand (#5640)"
P="$W/plan-fixture"; mkdir -p "$P/.github/workflows"
cat > "$P/.github/workflows/ci.yml" <<'YML'
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main, 'release/**']
  workflow_dispatch:
    inputs:
      ahead:
        type: boolean
        default: false
jobs: {}
YML
cat > "$P/.github/workflows/db.yml" <<'YML'
"on":
  pull_request:
    paths:
      - "db/**"
      - '!db/notes/**'
      - "**/migrate-*.sql"
  schedule:
    - cron: "40 7 * * *"   # nightly
  workflow_dispatch:
jobs: {}
YML
cat > "$P/.github/workflows/docs.yml" <<'YML'
on:
  pull_request:
    paths-ignore: ['docs/**', '*.md']
  workflow_dispatch:
jobs: {}
YML
printf 'on: [push, pull_request]\njobs: {}\n' > "$P/.github/workflows/lint.yml"
printf 'on:\n  workflow_dispatch:\n  schedule:\n    - cron: "0 8 * * *"\njobs:\n  a:\n    steps:\n      - run: echo pull_request\n' > "$P/.github/workflows/nightly.yml"
printf 'on:\n  pull_request_target:\n  workflow_dispatch:\njobs: {}\n' > "$P/.github/workflows/target.yml"
printf 'on:\n  - pull_request\n  - workflow_dispatch\njobs: {}\n' > "$P/.github/workflows/list.yaml"
got="$(python3 "$DIRECT" --dispatch "$P" 2>&1)"; drc=$?
check_eq "asked with no base and no changes, every workflow a pull request and a hand start both run is one to run, and one with no hand start is named" \
  $'0:run\tci.yml\t\nrun\tdb.yml\t\nrun\tdocs.yml\t\nunstartable\tlint.yml\t\nrun\tlist.yaml\t' "$drc:$got"
got="$(printf 'src/app.ts\nREADME.md\n' | python3 "$DIRECT" --dispatch "$P" --base main --changed - 2>&1)"
check "a workflow whose paths none of the changes match is skipped, with why" $'skip\tdb.yml\tits pull_request trigger names paths, and none of this branch'"'"'s changes match them' "$got"
check "one whose ignored paths leave a changed file over is run" $'run\tdocs.yml\t' "$got"
check "and one whose branches hold the base is run" $'run\tci.yml\t' "$got"
got="$(printf 'db/notes/a.md\n' | python3 "$DIRECT" --dispatch "$P" --base release/2 --changed - 2>&1)"
check "a path a later ! pattern takes back out does not match" $'skip\tdb.yml\t' "$got"
check "a base a ** pattern holds is run" $'run\tci.yml\t' "$got"
got="$(printf 'docs/x.md\nREADME.md\n' | python3 "$DIRECT" --dispatch "$P" --base main --changed - 2>&1)"
check "a branch every changed file of which is ignored is skipped" $'skip\tdocs.yml\tits pull_request trigger ignores paths, and every one of this branch'"'"'s changes is among them' "$got"
got="$(printf 'tools/db/migrate-12.sql\n' | python3 "$DIRECT" --dispatch "$P" --base develop --changed - 2>&1)"
check "a base its branches do not hold is skipped, naming the base" $'skip\tci.yml\tits pull_request trigger names branches, and develop is not among them' "$got"
check "a path **/ matches at any depth" $'run\tdb.yml\t' "$got"
got="$(python3 "$DIRECT" --dispatch "$W/no-such-folder" 2>&1)"; drc=$?
check_eq "a folder with no workflows lists nothing to start and exits 0" "0:" "$drc:$got"
got="$(python3 "$DIRECT" --dispatch 2>&1)"; drc=$?
check_eq "asked wrongly it exits 2" "2" "$drc"

Q="$W/plan-odd"; mkdir -p "$Q/.github/workflows"
printf 'on:  # what starts it\n  pull_request:\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/comment.yml"
printf 'on: [\n  pull_request,\n  workflow_dispatch ]\njobs: {}\n' > "$Q/.github/workflows/twoline.yml"
printf 'on:\n  pull_request:\n    types: [closed]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/closed.yml"
printf 'on:\n  pull_request:\n    types:\n      - labeled\n      - unlabeled\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/labeled.yml"
printf 'on:\n  pull_request:\n    types: [opened, synchronize, reopened]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/opened.yml"
printf 'on:\n  pull_request:\n    paths-ignore: ["[z-a]x"]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/badignore.yml"
printf 'on:\n  pull_request:\n    paths: ["[z-a]x"]\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/badpaths.yml"
got="$(python3 "$DIRECT" --dispatch "$Q" 2>&1)"
check "a trigger line that ends in a comment is still read" $'run\tcomment.yml\t' "$got"
check "a list of triggers written over two lines is still read" $'run\ttwoline.yml\t' "$got"
check "a workflow whose types leave opening out is not one opening a pull request starts" $'skip\tclosed.yml\tits pull_request trigger names types, and opened is not among them' "$got"
check "the same for types written one a line" $'skip\tlabeled.yml\tits pull_request trigger names types, and opened is not among them' "$got"
check "one whose types name opening is run" $'run\topened.yml\t' "$got"
printf "on:\n  pull_request:\n    paths: ['db/**',\n            'src/**']\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/flowlines.yml"
printf "on:\n  pull_request:\n    paths: [ 'src/[ab]/**',   # the two halves\n      'lib/**' ]\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/flowclass.yml"
printf 'on:\n  pull_request:\n    types: [labeled,\n      opened]\n    branches:\n      - main\n  workflow_dispatch:\njobs: {}\n' > "$Q/.github/workflows/flowtypes.yml"
got="$(printf 'src/app.ts\n' | python3 "$DIRECT" --dispatch "$Q" --base main --changed - 2>&1)"
check "a list of paths written over two lines keeps the second line's entries, so a change they match starts the workflow" $'run\tflowlines.yml\t' "$got"
check "a list of types written over two lines keeps them too" $'run\tflowtypes.yml\t' "$got"
check "a list over two lines none of whose entries match the change skips the workflow" $'skip\tflowclass.yml\tits pull_request trigger names paths' "$got"
got="$(printf 'lib/x.py\n' | python3 "$DIRECT" --dispatch "$Q" --base develop --changed - 2>&1)"
check "a pattern holding a ] does not end a list that goes on to the next line" $'run\tflowclass.yml\t' "$got"
check "a path no line of the list matches still skips the workflow" $'skip\tflowlines.yml\tits pull_request trigger names paths' "$got"
check "and the key after a list over two lines still decides" $'skip\tflowtypes.yml\tits pull_request trigger names branches, and develop is not among them' "$got"
printf "on:\n  pull_request:\n    paths-ignore: ['docs/**',\n      '*.md']\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/ignlines.yml"
printf "on:\n  pull_request:\n    branches: [main,\n      'release/**']\n  workflow_dispatch:\njobs: {}\n" > "$Q/.github/workflows/brlines.yml"
got="$(printf 'docs/x.md\nREADME.md\n' | python3 "$DIRECT" --dispatch "$Q" --base release/2 --changed - 2>&1)"
check "ignored paths written over two lines are all read: a branch every change of which is among them is skipped, as GitHub would not start it" $'skip\tignlines.yml\tits pull_request trigger ignores paths, and every one of this branch'"'"'s changes is among them' "$got"
check "branches written over two lines are all read: a base the second line holds is run" $'run\tbrlines.yml\t' "$got"
got="$(printf 'docs/x.md\nsrc/a.ts\n' | python3 "$DIRECT" --dispatch "$Q" --base develop --changed - 2>&1)"
check "a change no line of the ignored paths holds still runs the workflow" $'run\tignlines.yml\t' "$got"
check "and a base no line of the branches holds still skips it" $'skip\tbrlines.yml\tits pull_request trigger names branches, and develop is not among them' "$got"
got="$(printf 'a.txt\n' | python3 "$DIRECT" --dispatch "$Q" --base main --changed - 2>&1)"
check "an ignored path pattern that cannot be read ignores nothing, so the workflow is run" $'run\tbadignore.yml\t' "$got"
check "and a path pattern that cannot be read is taken as matching, so the workflow is run" $'run\tbadpaths.yml\t' "$got"

opening_ci_stand_ins

echo "R1 where a repository has no suites and its CI takes the merge line's ahead start, a head needs a pass (#5640)"
mk_ci ci
verdict
check_eq "R1 before any run, the verdict is that no check has run, never that none is needed" "4" "$VRC"
check "R1 naming the command to run" "lib/pr-opening-check.sh --dir" "$VOUT"
ci_run
check_eq "a head origin does not hold is not checked" "2" "$RC"
check "it says origin does not hold the head" "origin has no branch feat/x" "$OUT"
check "and the push that puts it there" "push origin HEAD:feat/x" "$OUT"
check_eq "and asks the merge line for nothing" "0" "$(starts)"
check_eq "the check itself pushed nothing" "" "$(git --git-dir="$ORIGIN" rev-parse --verify -q refs/heads/feat/x 2>/dev/null)"
verdict
check_eq "R1 and nothing is recorded as passed" "4" "$VRC"

G push -q origin HEAD:feat/x 2>/dev/null
answer "started branch=merge-line/abc run=pending prev=none runs=" > "$GH_DIR/ahead.1"
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=queued" > "$GH_DIR/ahead.2"
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=in_progress" > "$GH_DIR/ahead.3"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
wall_begin opening-waits-injected
ci_run
wall_within 30 60; waits_rc=$?
check_eq "once origin holds the head and its ahead run passes, the check exits 0" "0" "$RC"
check "it says what runs" "this repository's own CI (ci.yml), on origin/main plus $SHORT_NOW as the merge line starts it, and the lessons review" "$OUT"
check "it asks the merge line's own script for the run of the base plus the exact head" "opening --repo acme/widget --base main --head $HEAD_NOW --workflows ci.yml --pid " "$(cat "$GH_DIR/ahead-calls")"
check "a run not listed yet is waited on" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml (started, no run listed yet)" "$OUT"
check "a run still queued is waited on, never passed" "ci.yml run 601 (queued)" "$OUT"
check "it says the run is still going while it is" "ci.yml run 601 (in_progress)" "$OUT"
check "its PASSED line names the workflow and the run that passed" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 601)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_eq "it asked four times, and never after the pass" "4" "$(starts)"
check "the opening trees earlier checks left are swept the merge line's way, once this one is held" "sweep --repo acme/widget --now " "$(sed -n 2p "$GH_DIR/ahead-calls")"
check "and only those, never the line's own" " --only opening" "$(grep '^sweep ' "$GH_DIR/ahead-calls")"
check_eq "one sweep in the whole run" "1" "$(grep -c '^sweep ' "$GH_DIR/ahead-calls")"
check_not "no workflow is started on the pull request's own branch" "workflow run" "$(cat "$GH_DIR/calls")"
[ "$(slept)" -ge 60 ] && ok || bad "the waits between looks went through the sleep it was handed (asked for $(slept)s in all)"
[ "$waits_rc" = 0 ] && ok || bad "no wait on GitHub was a real one (the run $WALL_SAID)"
[ -f "$GH_POLL_STATE_DIR/t5640/polls" ] && ok || bad "each look was counted against the session's looks a minute (lib/gh-poll.sh)"
verdict
check_eq "R1 the verdict is then a pass" "0" "$VRC"
calls_before="$(wc -l < "$GH_DIR/ahead-calls")"; gh_before="$(wc -l < "$GH_DIR/calls")"
ci_run
check_eq "a second run of a head that passed exits 0" "0" "$RC"
check "saying its CI is not run again" "CI already passed on $SHORT_NOW" "$OUT"
check_eq "and asks the merge line nothing" "$calls_before" "$(wc -l < "$GH_DIR/ahead-calls")"
check_eq "and GitHub only which workflows its default branch holds" $'api repos/acme/widget\napi repos/acme/widget/contents/.github/workflows?ref=main' "$(tail -n +$(( gh_before + 1 )) "$GH_DIR/calls")"

echo "R2 only a run read as passed for the exact commit passes; every other answer holds the opening by the workflow's name (#5640)"
for kind in neutral skipped timed_out stale action_required startup_failure; do
  mk_ci "ci-$kind"; G push -q origin HEAD:feat/x 2>/dev/null
  printf 'opening: failed run=601 url=u runs=ci.yml=601=%s calls=3 job=unit\n' "$kind" > "$GH_DIR/ahead"
  ci_run
  check_eq "R2 a run that ended as $kind is not a pass" "1" "$RC"
  check "R2 it is named by the workflow, with how it ended" "FAILED: ci.yml: run 601 of origin/main plus $SHORT_NOW ended as $kind" "$OUT"
done
mk_ci ci-canceled; G push -q origin HEAD:feat/x 2>/dev/null
answer "canceled run=601 url=u runs=ci.yml=601=cancelled" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a canceled run is not a pass" "1" "$RC"
check "R2 a canceled run the merge line's script reads is failed, named by the workflow: one a sweep of this Mac canceled is never read" "FAILED: ci.yml: run 601 of origin/main plus $SHORT_NOW ended as cancelled" "$OUT"
check "R2 saying that a job killed by its own time limit ends this way" "GitHub ends a run as cancelled when a job outgrows its own time limit" "$OUT"
check_not "R2 and it does not say the workflow will be started again" "it starts the workflow again on that tree" "$OUT"
check_not "R2 and nothing says it passed" "PASSED" "$OUT"
verdict
check_eq "R2 the verdict is a failure" "1" "$VRC"
check "R2 naming the workflow" "ci.yml: run 601" "$VOUT"

mk_ci ci-mixed; G push -q origin HEAD:feat/x 2>/dev/null
answer "failed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer that says failed while every run it names passed is not a pass" "1" "$RC"
check "R2 and is said as not read" "NOT READ: ci.yml: the merge line answered failed and named no run that did not pass" "$OUT"
mk_ci ci-mixed2; G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=failure" > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer that says passed while a run it names failed is not a pass" "1" "$RC"
check "R2 and the run is named as failed" "FAILED: ci.yml: run 601 of origin/main plus $SHORT_NOW ended as failure" "$OUT"
mk_ci ci-norun; G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=other.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer that says passed and names no run of the workflow is not a pass" "1" "$RC"
check "R2 and the workflow is named" "NOT READ: ci.yml: the merge line's answer names no run of it" "$OUT"
mk_ci ci-odd; G push -q origin HEAD:feat/x 2>/dev/null
printf 'opening: passed-ish run=601\n' > "$GH_DIR/ahead"
ci_run
check_eq "R2 an answer the check does not know is never read as a pass" "1" "$RC"
check "R2 it is said as not read, by the workflow's name" "NOT READ: ci.yml: the merge line's script gave no answer this check could read on 3 looks in a row" "$OUT"
mk_ci ci-crash; G push -q origin HEAD:feat/x 2>/dev/null
for n in 1 2 3; do printf '2\n' > "$GH_DIR/ahead-exit.$n"; done
ci_run
check_eq "R2 a script that failed is not a pass" "1" "$RC"
check "R2 with its exit" "it exited 2" "$OUT"
mk_ci ci-unanswered; G push -q origin HEAD:feat/x 2>/dev/null
answer "unreadable api-error dispatch of ci.yml on merge-line/abc (422)" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a start GitHub refuses is not a pass" "1" "$RC"
check "R2 it is named by the workflow, with what GitHub was asked and its status" "NOT READ: ci.yml: GitHub did not answer the merge line's calls on 3 looks in a row (api-error dispatch of ci.yml on merge-line/abc (422))" "$OUT"
check_eq "R2 after three looks and no more" "3" "$(starts)"
mk_ci ci-address; G push -q origin HEAD:feat/x 2>/dev/null
G remote set-url origin ssh://git@github.com/acme/widget.git; G config "url.$ORIGIN.insteadOf" ssh://git@github.com/acme/widget.git
ci_run
check_eq "R2 an origin address that names no repository this check can read is not a pass" "1" "$RC"
check "R2 and the hold names the workflow and the shapes read" "NOT READ: ci.yml: origin's address in $REPO names no GitHub repository as <owner>/<name> (the shapes read are git@github.com:<owner>/<name> and https://github.com/<owner>/<name>)" "$OUT"
check_eq "R2 with nothing asked of the merge line" "0" "$(starts)"
mk_ci ci-recovers; G push -q origin HEAD:feat/x 2>/dev/null
answer "unreadable api-error main" > "$GH_DIR/ahead.1"; answer "unreadable api-error main" > "$GH_DIR/ahead.2"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "two looks GitHub did not answer, then a pass, is a pass" "0" "$RC"

mk_ci ci-floor; G push -q origin HEAD:feat/x 2>/dev/null
answer "unreadable allowance-floor" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a look stopped for the allowance kept for merges is not a pass" "1" "$RC"
check "R2 it is named by the workflow, as the allowance" "NOT READ: ci.yml: the look at GitHub was stopped for the allowance kept for merges" "$OUT"
check_eq "R2 and it is not asked again in that run" "1" "$(starts)"
mk_ci ci-probefloor; G push -q origin HEAD:feat/x 2>/dev/null
mkdir -p "$GH_ALLOWANCE_STATE_DIR"; printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.$GHA_RUN"
ci_run
check_eq "R2 a first look stopped for the allowance kept for merges is not a pass" "1" "$RC"
check "R2 it is named by the workflow, with what the allowance said" "NOT READ: ci.yml: the look at GitHub was stopped for the allowance kept for merges (" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"
check_eq "R2 nor GitHub" "" "$(cat "$GH_DIR/calls")"
mk_ci ci-conflict; G push -q origin HEAD:feat/x 2>/dev/null
answer "conflict branch=merge-line/abc" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a head that does not merge with the base as GitHub holds it is not a pass" "1" "$RC"
check "R2 named by the workflow, with what to do" "NOT READ: ci.yml: origin/main as GitHub holds it now and $SHORT_NOW do not merge" "$OUT"
mk_ci ci-off; G push -q origin HEAD:feat/x 2>/dev/null
answer "off off-file" > "$GH_DIR/ahead"
ci_run
check_eq "R2 with the merge line switched off on this Mac, nothing is started and nothing passes" "1" "$RC"
check "R2 and it says which file switches it off" "NOT READ: ci.yml: the merge line is switched off on this Mac" "$OUT"
check_eq "R2 and no sweep is asked for while the line is off, so nothing is written to GitHub" "0" "$(grep -c '^sweep ' "$GH_DIR/ahead-calls" || true)"

echo "R2 a call that does not answer is stopped at its bound, and holds the opening by name (#5640)"
mk_ci ci-hang; G push -q origin HEAD:feat/x 2>/dev/null
printf '30\n' > "$GH_DIR/ahead-sleep"
PR_OPENING_CHECK_CALL_SECONDS=5 ci_run
check_eq "R2 an opening call that never answers is not a pass" "1" "$RC"
check "R2 it is stopped at the bound, and named with the bound" "NOT READ: ci.yml: lib/merge-ahead.sh opening did not answer within 5s and was stopped" "$OUT"
check_eq "R2 and it is not asked again in that run" "1" "$(starts)"
mk_ci ci-ghhang; G push -q origin HEAD:feat/x 2>/dev/null
printf '5\n' > "$GH_DIR/gh-sleep"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
PR_OPENING_CHECK_CALL_SECONDS=1 ci_run
check_eq "R2 a look at GitHub that never answers is not a pass" "1" "$RC"
check "R2 the call that was stopped is named, with the bound" "gh api repos/acme/widget did not answer within 1s and was stopped" "$OUT"
check "R2 as a workflow not read" "NOT READ: ci.yml: GitHub did not answer for acme/widget" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"
mk_ci ci-tokenhang; G push -q origin HEAD:feat/x 2>/dev/null
printf 'work\n' > "$GH_DIR/only-account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
printf '30\n' > "$GH_DIR/token-sleep"
printf '1\n' > "$GH_DIR/gh-takes"
wall_begin opening-token-bound
PR_OPENING_CHECK_CLOCK="$W/bin/vclock" PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=5 verdict
wall_within 12 30; token_rc=$?
rm -f "$GH_DIR/gh-takes"
before_token="$(awk '/^auth token/ { print NR - 1; exit }' "$GH_DIR/calls")"
if [ "${before_token:-0}" -ge 2 ] && [ "${before_token:-0}" -le 4 ]; then ok; else bad "the calls before the token's read, a second each on the clock this row sets, leave it none of the bound of 5 or were never made (${before_token:-none}), so the row below measured nothing"; fi
check "R2 a read of another account's token that never answers is stopped once the seconds the calls before it left are spent, and named" "the read of another account's token did not answer within $(( 5 - ${before_token:-0} ))s and was stopped" "$VOUT"
[ "$VRC" = 4 ] && [ "$token_rc" = 0 ] && ok || bad "R2 the verdict is no pass, and its whole look at GitHub stayed inside its bound (exit $VRC, and it $WALL_SAID, for a bound of 5)"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
PR_OPENING_CHECK_CALL_SECONDS=5 ci_run
check_eq "R2 nor in the run, which holds the opening" "1" "$RC"
check "R2 by the workflow's name, naming the call that was stopped" "NOT READ: ci.yml: GitHub did not answer for acme/widget (the read of another account's token did not answer within 5s and was stopped)" "$OUT"
check_eq "R2 with the merge line asked for nothing" "0" "$(starts)"
rm -f "$GH_DIR/token-sleep"
mk_ci ci-vhang
printf '5\n' > "$GH_DIR/gh-sleep"
PR_OPENING_CHECK_CLOCK="$W/bin/vclock" PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=1 verdict
check_eq "R2 the gate's reading of a GitHub that never answers is no pass" "4" "$VRC"
check "R2 and it is stopped at its own bound, which it names" "gh api repos/acme/widget did not answer within 1s and was stopped" "$VOUT"
PR_OPENING_CHECK_CLOCK="$W/bin/vtick" PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=1 verdict
check_eq "R2 a reading whose bound ran out before its first look is no pass either (#5717)" "4" "$VRC"
check "R2 and it says the bound was spent before the look was asked for, never that GitHub did not answer" "the 1 seconds this reading gives all its looks at GitHub were spent before gh api repos/acme/widget was asked" "$VOUT"
check_not "R2 with no look said to have been stopped" "did not answer within" "$VOUT"
mk_ci ci-vshare
printf '2\n' > "$GH_DIR/gh-sleep"
PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS=3 verdict
check_eq "R2 the verdict's looks at GitHub share one bound, so two calls of two seconds each do not fit in three" "4" "$VRC"
check "R2 and the list the second call asked for is said as not read" "Which workflows the default branch holds could not be read from GitHub" "$VOUT"
rm -f "$GH_DIR/gh-sleep"
mk_ci ci-nothing; G push -q origin HEAD:feat/x 2>/dev/null
answer "off nothing-to-merge" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a head the base already holds has no run that could pass" "1" "$RC"
check "R2 and it says so" "NOT READ: ci.yml: origin/main as GitHub holds it already holds $SHORT_NOW" "$OUT"
mk_ci ci-declined; G push -q origin HEAD:feat/x 2>/dev/null
answer "off not-two-parents" > "$GH_DIR/ahead"
ci_run
check_eq "R2 a tree the merge line declined is not a pass" "1" "$RC"
check "R2 with the line's own reason" "NOT READ: ci.yml: the merge line would not build origin/main plus $SHORT_NOW (not-two-parents)" "$OUT"

opening_result
