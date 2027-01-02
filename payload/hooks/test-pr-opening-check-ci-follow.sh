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

opening_ci_stand_ins

echo "a failed ahead run is named with each job that failed, read again without a second start, and passes once its failed jobs are run again"
mk_ci ci-red; G push -q origin HEAD:feat/x 2>/dev/null
printf 'opening: failed run=777 url=u runs=ci.yml=777=failure calls=3 job=web tests (2)\n' > "$GH_DIR/ahead"
printf '{"jobs":[{"name":"lint","status":"completed","conclusion":"success"},{"name":"web tests (2)","status":"completed","conclusion":"failure"},{"name":"replay","status":"completed","conclusion":"cancelled"}]}\n' > "$GH_DIR/jobs.json"
ci_run
check_eq "a head whose ahead run failed exits 1" "1" "$RC"
check "naming the workflow, the run and each job that failed" "FAILED: ci.yml: run 777 of origin/main plus $SHORT_NOW ended as failure: web tests (2) (failure), replay (cancelled)." "$OUT"
check "with where the run is" "https://github.com/acme/widget/actions/runs/777" "$OUT"
check "and how to run it again where the failure is not the branch's" "gh run rerun 777 --repo acme/widget --failed" "$OUT"
verdict
check_eq "the verdict is a failure" "1" "$VRC"
check "naming the job" "web tests (2) (failure)" "$VOUT"
answer "running run=777 since=1 url=u prev=none runs=ci.yml=777=in_progress" > "$GH_DIR/ahead.2"
answer "passed run=777 url=u runs=ci.yml=777=success" > "$GH_DIR/ahead"
ci_run
check_eq "run again after its failed jobs were, the same run is read and passes" "0" "$RC"
check "by its number" "ci.yml run 777" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"

echo "each of several workflows is judged by its own run"
mk_ci ci-two
ci_workflow > "$REPO/.github/workflows/sql.yml"; G add -A; G commit -q -m "a second workflow"
on_base
G push -q origin HEAD:feat/x 2>/dev/null
printf 'opening: failed run=778 url=u runs=ci.yml=777=success,sql.yml=778=failure calls=5 job=replay\n' > "$GH_DIR/ahead"
printf '{"jobs":[{"name":"replay","status":"completed","conclusion":"failure"}]}\n' > "$GH_DIR/jobs.json"
answer "running run=778 since=1 url=u prev=none runs=ci.yml=777=success,sql.yml=778=in_progress" > "$GH_DIR/ahead.1"
ci_run
check "one workflow done and one still going is still running" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml run 777 (passed), sql.yml run 778 (in_progress)." "$OUT"
check_eq "one workflow failed, so the check exits 1" "1" "$RC"
check "both workflows were named to the merge line" "--workflows ci.yml,sql.yml " "$(cat "$GH_DIR/ahead-calls")"
check "the failed one is named with its job" "FAILED: sql.yml: run 778 of origin/main plus $SHORT_NOW ended as failure: replay (failure)." "$OUT"
check "the other is said to have passed" "ci.yml passed on origin/main plus $SHORT_NOW as run 777" "$OUT"
check_not "and is not held" "FAILED: ci.yml" "$OUT"

echo "an answer that says failed or canceled while a run it names is still going is not the end (#5640)"
mk_ci ci-going
ci_workflow > "$REPO/.github/workflows/sql.yml"; G add -A; G commit -q -m "a second workflow"
on_base
G push -q origin HEAD:feat/x 2>/dev/null
printf '{"jobs":[{"name":"replay","status":"completed","conclusion":"failure"}]}\n' > "$GH_DIR/jobs.json"
n=0
for going in in_progress queued requested waiting pending; do
  n=$((n + 1))
  printf 'opening: failed run=778 url=u runs=ci.yml=777=failure,sql.yml=778=%s calls=5 job=replay\n' "$going" > "$GH_DIR/ahead.$n"
done
printf 'opening: failed run=778 url=u runs=ci.yml=777=failure,sql.yml=778=success calls=5 job=replay\n' > "$GH_DIR/ahead"
ci_run
for going in in_progress queued requested waiting pending; do
  check "R2 one run failed and one $going is waited on" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml run 777 (failure), sql.yml run 778 ($going)." "$OUT"
done
check_not "R2 a run still going is never said to have ended" "sql.yml: run 778 of origin/main plus $SHORT_NOW ended as" "$OUT"
check "R2 it is read once it has ended, as it ended" "sql.yml passed on origin/main plus $SHORT_NOW as run 778" "$OUT"
check "R2 the run that failed is named" "FAILED: ci.yml: run 777 of origin/main plus $SHORT_NOW ended as failure" "$OUT"
check_eq "R2 the check exits 1, at the sixth look" "1 6" "$RC $(cat "$GH_DIR/looks")"
rm -f "$GH_DIR"/ahead.* "$GH_DIR/looks"
printf '{"jobs":[{"name":"replay","status":"completed","conclusion":"cancelled"}]}\n' > "$GH_DIR/jobs.json"
answer "canceled run=778 url=u runs=ci.yml=777=cancelled,sql.yml=778=in_progress" > "$GH_DIR/ahead.1"
answer "canceled run=778 url=u runs=ci.yml=777=cancelled,sql.yml=778=success" > "$GH_DIR/ahead"
ci_run
check "R2 one run canceled and one still going is waited on" "STILL RUNNING: this repository's CI on origin/main plus $SHORT_NOW: ci.yml run 777 (cancelled), sql.yml run 778 (in_progress)." "$OUT"
check_not "R2 and the run still going is not said to have ended" "sql.yml: run 778 of origin/main plus $SHORT_NOW ended as" "$OUT"
check "R2 the run that was canceled is named once both have ended" "FAILED: ci.yml: run 777 of origin/main plus $SHORT_NOW ended as cancelled" "$OUT"
check_eq "R2 the check exits 1, at the second look" "1 2" "$RC $(cat "$GH_DIR/looks")"
rm -f "$GH_DIR"/ahead.* "$GH_DIR/looks"
printf 'opening: failed run=778 url=u runs=ci.yml=777=failure,sql.yml=778=in_progress calls=5 job=replay\n' > "$GH_DIR/ahead"
PR_OPENING_CHECK_DEADLINE_SECONDS=900 ci_run
check_eq "R2 a run still going at the deadline beside one that failed stops the check" "1" "$RC"
check "R2 saying what it was waiting on" "STOPPED after 15m 00s" "$OUT"
check_not "R2 and the run still going is not said to have ended" "sql.yml: run 778 of origin/main plus $SHORT_NOW ended as" "$OUT"

echo "a commit's workflows are read from its tree, whatever its attributes say of an archive (#5640)"
mk_ci ci-attr
for marked in '.github export-ignore' '.github/workflows export-ignore' '*.yml export-ignore' '.github/** export-ignore'; do
  printf '%s\n' "$marked" > "$REPO/.gitattributes"; G add .gitattributes; G commit -q -m "what an archive leaves out"
  on_base
  verdict
  check_eq "R1 with $marked in .gitattributes the head still needs its pass, never no check" "4" "$VRC"
done
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check "R1 and its workflow is started the merge line's way" "opening --repo acme/widget --base main --head $HEAD_NOW --workflows ci.yml --pid " "$(cat "$GH_DIR/ahead-calls")"
check "R1 and named in the pass" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 601)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
G rm -q .gitattributes
ln -s ci.yml "$REPO/.github/workflows/link.yml"; G add -A; G commit -q -m "a link among the workflows"
on_base
verdict
check_eq "R2 a workflow that is a link in the commit is not read through, so nothing is known to need no check" "2" "$VRC"
check "R2 and it is named" ".github/workflows/link.yml is not a plain file" "$VOUT"
G push -q origin HEAD:feat/x 2>/dev/null
: > "$GH_DIR/ahead-calls"
ci_run
check_eq "R2 the run says the same and checks nothing" "2 0" "$RC $(starts)"
G rm -q .github/workflows/link.yml
mkdir -p "$REPO/.github/workflows/deep.yml"; ci_workflow > "$REPO/.github/workflows/deep.yml/inner.yml"
ci_workflow > "$REPO/.github/workflows/notes.txt"; G add -A; G commit -q -m "a folder named as a workflow"
on_base
verdict
check_eq "R2 a folder named as a workflow is not passed over either" "2" "$VRC"
check "R2 and it is named" ".github/workflows/deep.yml is not a plain file" "$VOUT"

echo "an ahead run still going at the deadline is not a pass, and the wait for it is on the injected clock"
mk_ci ci-slow; G push -q origin HEAD:feat/x 2>/dev/null
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=queued" > "$GH_DIR/ahead"
wall_begin opening-deadline-injected
PR_OPENING_CHECK_DEADLINE_SECONDS=900 ci_run
wall_within 30 900; deadline_rc=$?
check_eq "it exits 1" "1" "$RC"
check "it says it stopped, and on what" "STOPPED after 15m 00s" "$OUT"
check "naming the run it was waiting on" "ci.yml run 601 (queued)" "$OUT"
check "and that the run goes on at GitHub for the next check to read" "The run goes on at GitHub" "$OUT"
[ "$(slept)" -ge 900 ] && ok || bad "the deadline was reached on the injected clock (slept $(slept)s)"
[ "$deadline_rc" = 0 ] && ok || bad "and not by waiting for real (the run $WALL_SAID)"
looks="$(cat "$GH_DIR/looks")"
[ "$looks" -ge 5 ] && [ "$looks" -le 8 ] && ok || bad "the wait between looks grew from a minute to three while nothing changed, as lib/gh-poll.sh has it ($looks looks in 15 minutes, where a look a minute is 15)"

echo "a repository the active account cannot see is asked as an account that can"
mk_ci ci-account; G push -q origin HEAD:feat/x 2>/dev/null
printf 'work\n' > "$GH_DIR/only-account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes" "0" "$RC"
check "the merge line's script was run as the account that can see the repository" $'token-of-work\topening' "$(cat "$GH_DIR/asked-as" 2>/dev/null)"
check_not "and gh's active account was never changed" "auth switch" "$(cat "$GH_DIR/calls")"
mk_ci ci-reach; G push -q origin HEAD:feat/x 2>/dev/null
printf 'gh: could not resolve host: api.github.com\n' > "$GH_DIR/probe-fails-once"
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check "a first look at GitHub that fails is said, and no workflow is counted as new for it" "Which workflows the default branch holds could not be read from GitHub (GitHub did not answer for acme/widget: gh: could not resolve host" "$OUT"
check_eq "and GitHub is asked again before the opening is held: the run that then passes is the pass" "0" "$RC"
check "named by its workflow and run" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 601)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
on_base; G push -q origin HEAD:feat/x 2>/dev/null
printf 'gh: could not resolve host: api.github.com\n' > "$GH_DIR/probe-fails"
: > "$GH_DIR/ahead-calls"; : > "$GH_DIR/calls"
ci_run
check_eq "R2 where GitHub answers neither look, nothing passes" "1" "$RC"
check "R2 and it says so, by the workflow's name" "NOT READ: ci.yml: GitHub did not answer for acme/widget" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"
check_eq "R2 after two looks at the repository, never more" "2" "$(grep -c -x 'api repos/acme/widget' "$GH_DIR/calls")"
rm -f "$GH_DIR/probe-fails"
mk_ci ci-noaccount; G push -q origin HEAD:feat/x 2>/dev/null
printf 'nobody\n' > "$GH_DIR/only-account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
ci_run
check_eq "R2 where no account gh has can see the repository, nothing passes" "1" "$RC"
check "R2 and it says so, by the workflow's name" "NOT READ: ci.yml: no account gh is logged in as here could read acme/widget" "$OUT"
check_eq "R2 and the merge line is asked for nothing" "0" "$(starts)"

echo "the check's call reaches the merge line's own script, which builds the base plus the head and starts the run with the ahead input"
mkdir -p "$W/ghapi"
cat > "$W/ghapi/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_DIR/calls"
case "$*" in
  "api repos/acme/widget") printf '{"full_name":"acme/widget","default_branch":"main"}\n' ;;
  "api repos/acme/widget/contents/.github/workflows?ref=main") printf '[{"name":"ci.yml","type":"file"}]\n' ;;
  "api repos/acme/widget/git/ref/heads/main") printf '{"object":{"sha":"%s"}}\n' "$TIP" ;;
  "api repos/acme/widget/compare/$TIP...$HEAD_NOW") cat "$GH_DIR/compare" ;;
  "api repos/acme/widget/git/commits/$HEAD_NOW") printf '{"sha":"%s","tree":{"sha":"%s"}}\n' "$HEAD_NOW" "$TREE_NOW" ;;
  "api -X POST repos/acme/widget/git/commits "*) printf '{"sha":"%s","tree":{"sha":"%s"},"parents":[{"sha":"%s"},{"sha":"%s"}]}\n' "$MSHA" "$TREE_NOW" "$TIP" "$HEAD_NOW" ;;
  "api -X POST repos/acme/widget/git/refs "*) printf '{}\n' ;;
  "api -X POST repos/acme/widget/merges "*)
    if [ -f "$GH_DIR/fast-forwards" ]; then printf '{"sha":"%s","parents":[{"sha":"%s"}]}\n' "$HEAD_NOW" "$TIP"
    else printf '{"sha":"%s","parents":[{"sha":"%s"},{"sha":"%s"}]}\n' "$MSHA" "$TIP" "$HEAD_NOW"; fi ;;
  "api -X POST repos/acme/widget/actions/workflows/ci.yml/dispatches "*) : > "$GH_DIR/dispatched" ;;
  "api repos/acme/widget/actions/workflows/ci.yml/runs?"*)
    if [ -f "$GH_DIR/dispatched" ]; then printf '{"workflow_runs":[{"id":701,"head_sha":"%s"}]}\n' "$MSHA"; else printf '{"workflow_runs":[]}\n'; fi ;;
  "api repos/acme/widget/actions/runs/701") printf '{"id":701,"status":"completed","conclusion":"success","html_url":"https://github.com/acme/widget/actions/runs/701","created_at":"2033-05-18T03:30:00Z","head_sha":"%s"}\n' "$MSHA" ;;
  "api -X DELETE repos/acme/widget/git/refs/heads/merge-line/"*) : ;;
  *) echo "gh stand in: no answer for: $*" >&2; exit 9 ;;
esac
EOS
chmod +x "$W/ghapi/gh"
wired(){
  mk_ci "$1"; G push -q origin HEAD:feat/x 2>/dev/null
  TIP="$(git --git-dir="$ORIGIN" rev-parse refs/heads/main)"; MSHA="$(printf '%040d' 0 | tr 0 4)"; TREE_NOW="$(G rev-parse 'HEAD^{tree}')"
  OH="$(printf 'opening %s %s %s %s' main "$TIP" "$HEAD_NOW" "ci.yml" | shasum -a 256 | cut -d ' ' -f 1)"; OB="merge-line/${OH:0:16}"
  export TIP MSHA HEAD_NOW TREE_NOW
  if [ "$2" = holds ]; then
    printf '{"status":"ahead","ahead_by":2,"behind_by":0,"merge_base_commit":{"sha":"%s"}}\n' "$TIP" > "$GH_DIR/compare"
    : > "$GH_DIR/fast-forwards"
  else
    printf '{"status":"diverged","ahead_by":1,"behind_by":1,"merge_base_commit":{"sha":"%s"}}\n' "$(printf '%040d' 0 | tr 0 9)" > "$GH_DIR/compare"
  fi
  OUT="$(PATH="$W/ghapi:$PATH" CLAUDE_CODE_SESSION_ID=t5640 MWR_LINE_DIR="$W/$1-line" MERGE_AHEAD_FIND_WAIT=0 \
    PR_OPENING_CHECK_SLEEP="$W/bin/vsleep" PR_OPENING_CHECK_CLOCK="$W/bin/vclock" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
}
wired ci-wired holds
check_eq "a head that holds the base's tip, where GitHub's merge would only move the branch to the head: the check passes on a green run" "0" "$RC"
check "the commit is made of the head's own tree, with the base's tip then the head as its parents" "api -X POST repos/acme/widget/git/commits -f message=merge-line: $SHORT_NOW on main, before its pull request opens -f tree=$TREE_NOW -f parents[]=$TIP -f parents[]=$HEAD_NOW" "$(cat "$GH_DIR/calls")"
check "the branch is made at that commit, under merge-line/" "api -X POST repos/acme/widget/git/refs -f ref=refs/heads/$OB -f sha=$MSHA" "$(cat "$GH_DIR/calls")"
check_eq "GitHub's merge is not asked for" "0" "$(grep -c -e '-X POST repos/acme/widget/merges' "$GH_DIR/calls" || true)"
check "the workflow is started on that branch with the ahead input" "actions/workflows/ci.yml/dispatches -f ref=$OB -f inputs[ahead]=true" "$(cat "$GH_DIR/calls")"
check_eq "nothing is written to the pull request's own branch" "" "$(grep -e '-X POST' -e '-X DELETE' "$GH_DIR/calls" | grep -e 'feat/x' || true)"
check "the pass names the run of the merged tree" "its repository's CI passed on origin/main plus $SHORT_NOW (ci.yml run 701)" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check "and its branch is deleted once it passed" "api -X DELETE repos/acme/widget/git/refs/heads/$OB" "$(cat "$GH_DIR/calls")"
wired ci-wired-apart apart
check_eq "a head that does not hold the base's tip as GitHub has it: the check passes on a green run of GitHub's merge" "0" "$RC"
check "the branch is made at the base's tip, under merge-line/" "api -X POST repos/acme/widget/git/refs -f ref=refs/heads/$OB -f sha=$TIP" "$(cat "$GH_DIR/calls")"
check "the exact head is merged into it" "api -X POST repos/acme/widget/merges -f base=$OB -f head=$HEAD_NOW" "$(cat "$GH_DIR/calls")"
check_eq "and no commit is made by the check" "0" "$(grep -c -e '-X POST repos/acme/widget/git/commits' "$GH_DIR/calls" || true)"

echo "a workflow a pull request of this branch would not start is not started, and is named"
mk_ci ci-paths
ci_workflow_paths > "$REPO/.github/workflows/db.yml"
printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/labels.yml"
ci_workflow_plain > "$REPO/.github/workflows/plain.yml"
G add -A; G commit -q -m "more workflows"; on_base
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes on the workflow that would run" "0" "$RC"
check "only that workflow is named to the merge line" "--workflows ci.yml --pid" "$(cat "$GH_DIR/ahead-calls")"
check "it names the workflow whose paths the branch does not touch" "Not run before the opening: db.yml: its pull_request trigger names paths" "$OUT"
check "the one that cannot be started by hand" "Not run before the opening: labels.yml: it runs on pull requests and has no workflow_dispatch trigger" "$OUT"
check "and the one whose hand start declares no ahead input" "Not run before the opening: plain.yml: it runs on pull requests and its workflow_dispatch declares no ahead input" "$OUT"
verdict
check "the verdict of the pass names each one not run" "NOT RUN BEFORE OPENING: plain.yml: it runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"

echo "a workflow new on the branch is not started and not held: GitHub starts by hand only what the default branch holds"
mk_ci ci-new
ci_workflow > "$REPO/.github/workflows/fresh.yml"; G add -A; G commit -q -m "a new workflow"
HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes on the workflow the default branch holds" "0" "$RC"
check "only that workflow is named to the merge line" "--workflows ci.yml --pid" "$(cat "$GH_DIR/ahead-calls")"
check "the new one is named, with why" "Not run before the opening: fresh.yml: it is new on this branch, and GitHub starts a workflow by hand only once it is on the default branch" "$OUT"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that names the workflow not run" "NOT RUN BEFORE OPENING: fresh.yml: it is new on this branch" "$VOUT"
mk_ci ci-newonly
G mv .github/workflows/ci.yml .github/workflows/fresh.yml; G commit -q -m "its CI under a new name"
HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
verdict
check_eq "a repository whose only ahead workflow is new on the branch asks for no check" "10" "$VRC"
check "and the verdict names it, with why" "NOT RUN BEFORE OPENING: fresh.yml runs on pull requests and is new on this branch, and GitHub starts a workflow by hand only once it is on the default branch" "$VOUT"
check "GitHub was asked which workflows its default branch holds" "api repos/acme/widget/contents/.github/workflows?ref=main" "$(cat "$GH_DIR/calls")"

echo "which workflows are new on a branch is read from GitHub's default branch, never from this folder's refs (#5640)"
printf 'gh: could not resolve host: api.github.com\n' > "$GH_DIR/probe-fails"
verdict
check_eq "where GitHub cannot be read, no workflow is taken for new and the head needs its pass" "4" "$VRC"
check "and the verdict says what could not be read" "Which workflows the default branch holds could not be read from GitHub (GitHub did not answer for acme/widget: gh: could not resolve host" "$VOUT"
rm -f "$GH_DIR/probe-fails"
printf 'gh: the list was cut short\n' > "$GH_DIR/contents-fails"
verdict
check_eq "where the list of the default branch's workflows cannot be read, the same" "4" "$VRC"
check "said with what GitHub answered" "could not be read from GitHub (gh: the list was cut short)" "$VOUT"
G push -q origin HEAD:feat/x 2>/dev/null
ci_run
check_eq "the run holds it too" "1" "$RC"
check "saying what could not be read" "Which workflows the default branch holds could not be read from GitHub (gh: the list was cut short)" "$OUT"
check_not "and the workflow is never passed over as new" "it is new on this branch" "$OUT"
rm -f "$GH_DIR/contents-fails"
mk_ci ci-emptylist
G mv .github/workflows/ci.yml .github/workflows/fresh.yml; G commit -q -m "its CI under a new name"
: > "$GH_DIR/contents-empty"
verdict
check_eq "where GitHub answers the list of the default branch's workflows with nothing at all, no workflow is taken for new and the head needs its pass" "4" "$VRC"
check "and the verdict says the list could not be read" "could not be read from GitHub (GitHub's list of the workflows on main in acme/widget could not be read)" "$VOUT"
rm -f "$GH_DIR/contents-empty"
mk_ci ci-stale
ROOT="$(G rev-list --max-parents=0 HEAD)"
G update-ref refs/remotes/origin/master "$ROOT"; G symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
verdict
check_eq "a stale origin/HEAD here, naming a branch from before the workflow, does not make the workflow new: the head needs its pass" "4" "$VRC"
mk_ci ci-nohead
ROOT="$(G rev-list --max-parents=0 HEAD)"
G symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null; G update-ref refs/remotes/origin/old "$ROOT"
verdict --base old
check_eq "with no origin/HEAD here, the base named for the pull request does not decide it either" "4" "$VRC"
mk_ci ci-trunk
ROOT="$(G rev-list --max-parents=0 HEAD)"
git --git-dir="$ORIGIN" update-ref refs/heads/trunk "$ROOT"; printf 'trunk\n' > "$GH_DIR/default-branch"
verdict
check_eq "a workflow this folder's origin/main holds, and GitHub's default branch does not, is new: GitHub could not start it" "10" "$VRC"
check "and it is named, with why" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests and is new on this branch" "$VOUT"

echo "a file moved out of a workflow's paths still starts that workflow"
mk_ci ci-rename
mkdir -p "$REPO/db" "$REPO/src"; printf 'select 1;\nselect 2;\nselect 3;\n' > "$REPO/db/a.sql"
ci_workflow_paths > "$REPO/.github/workflows/db.yml"
G add -A; G commit -q -m "a table"; G push -q origin HEAD:main 2>/dev/null
G mv db/a.sql src/a.sql; G commit -q -m "the table moves"; HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success,db.yml=602=success" > "$GH_DIR/ahead"
ci_run
check_eq "the check passes" "0" "$RC"
check "the workflow that watches the folder the file left is started too" "--workflows ci.yml,db.yml --pid" "$(cat "$GH_DIR/ahead-calls")"

echo "where a pull request of this branch would start no workflow, the pass says so and claims no CI passed"
mk_ci ci-none
ci_workflow_paths > "$REPO/.github/workflows/ci.yml"
G add -A; G commit -q -m "CI for the database alone"; on_base
ci_run
check_eq "the check exits 0" "0" "$RC"
check "its PASSED line says no workflow would start" "no workflow of its repository's CI is one a pull request of this branch would start" "$(printf '%s\n' "$OUT" | grep 'PASSED: ')"
check_not "and does not say CI passed" "its repository's CI passed" "$OUT"
check_eq "GitHub and the merge line were asked nothing" "" "$(cat "$GH_DIR/calls" "$GH_DIR/ahead-calls")"
verdict
check_eq "the verdict is a pass" "0" "$VRC"
check "that names the workflow not run" "NOT RUN BEFORE OPENING: ci.yml: its pull_request trigger names paths" "$VOUT"

echo "a repository whose pull request workflows do not take the ahead start asks for no check, and says which"
mk plain-ci bare
mkdir -p "$REPO/.github/workflows"; printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/tests.yml"
ci_workflow_plain > "$REPO/.github/workflows/build.yml"
G add -A; G commit -q -m "its workflows"
verdict
check_eq "the verdict is that none is needed" "10" "$VRC"
check "naming the workflow with no hand start" "NOT RUN BEFORE OPENING: tests.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check "and the one whose hand start declares no ahead input, which is never started" "NOT RUN BEFORE OPENING: build.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"
GH_DIR="$W/plain-ci-gh"; mkdir -p "$GH_DIR"; : > "$GH_DIR/calls"; : > "$GH_DIR/sleeps"; : > "$GH_DIR/ahead-calls"; export GH_DIR
ci_run
check_eq "its run exits 0, as it did before" "0" "$RC"
check_eq "and asks GitHub and the merge line nothing" "" "$(cat "$GH_DIR/calls" "$GH_DIR/ahead-calls")"

echo "R2 workflows that cannot be read refuse the opening, where the repository has no suites"
mk_ci ci-unread
BROKEN="$W/broken-direct.py"; printf 'import sys\nsys.stderr.write("the reader broke\\n")\nsys.exit(3)\n' > "$BROKEN"
VOUT="$(PR_OPENING_CHECK_DIRECT="$BROKEN" bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "R2 the verdict is that the record could not be read, never that none is needed" "2" "$VRC"
check "R2 saying the workflows could not be read" "(.github/workflows) could not be read (the reader broke" "$VOUT"
OUT="$(PATH="$W/ghbin:$PATH" PR_OPENING_CHECK_DIRECT="$BROKEN" PR_OPENING_CHECK_AHEAD="$W/bin/ahead" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "R2 and the run checks nothing" "2" "$RC"
check "R2 saying why" "could not be read (the reader broke" "$OUT"
printf '#!/usr/bin/env bash\nexit 2\n' > "$W/bin/ahead-broken"; chmod +x "$W/bin/ahead-broken"
VOUT="$(PR_OPENING_CHECK_AHEAD="$W/bin/ahead-broken" bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" 2>&1)"; VRC=$?
check_eq "R2 a workflow whose ahead input could not be read is not read as having none" "2" "$VRC"

echo "a trial run by hand checks the head's CI the same way and records nothing"
mk_ci ci-trial; G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
ci_run --ci-trial
check_eq "a trial whose ahead run passed exits 0" "0" "$RC"
check "it says it is a trial" "TRIAL: " "$OUT"
check "and that the run passed" "ci.yml passed on origin/main plus $SHORT_NOW as run 601" "$OUT"
check "and that nothing is recorded" "Nothing is recorded" "$OUT"
verdict
check_eq "the gate still reads no pass for that head" "4" "$VRC"
answer "canceled run=601 url=u runs=ci.yml=601=cancelled" > "$GH_DIR/ahead"
ci_run --ci-trial
check_eq "a trial whose ahead run did not pass exits 1" "1" "$RC"
verdict
check_eq "and records no failure either" "4" "$VRC"
answer "running run=601 since=1 url=u prev=none runs=ci.yml=601=queued" > "$GH_DIR/ahead"
ci_run --ci-trial
check "a trial still going at the deadline stops" "FAILED: the trial: STOPPED after" "$OUT"
check_not "and blames no setting nobody made" "PR_OPENING_CHECK_DEADLINE_SECONDS" "$OUT"

echo "R3 a repository with whole repository checks runs them as before, and asks GitHub nothing"
mk r3
ci_workflow > "$REPO/.github/workflows/ci.yml"; G add -A; G commit -q -m "a workflow a hand start runs too"
GH_DIR="$W/r3-gh"; mkdir -p "$GH_DIR"; : > "$GH_DIR/calls"; : > "$GH_DIR/sleeps"; : > "$GH_DIR/ahead-calls"; export GH_DIR
OUT="$(PATH="$W/ghbin:$PATH" PR_OPENING_CHECK_AHEAD="$W/bin/ahead" bash "$CHECK" --dir "$REPO" 2>&1)"; RC=$?
check_eq "R3 the check exits 0" "0" "$RC"
check "R3 on its suites" "All 2 whole repository suites passed" "$OUT"
check "R3 with the PASSED line it always had" "its whole repository checks passed and its lessons review is done." "$OUT"
check_eq "R3 and gh was never run" "" "$(cat "$GH_DIR/calls")"
check_eq "R3 nor the merge line's script" "" "$(cat "$GH_DIR/ahead-calls")"

opening_result
