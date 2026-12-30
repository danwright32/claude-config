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

echo "H1 where a repository's hold is switched on, a pull request workflow that cannot be run before the opening holds it (#5694)"
HOLD_NONE="$PR_OPENING_CHECK_HOLD_LIST"
HOLD_ON="$W/hold-on.tsv"; printf 'acme/widget\t2026-12-23\t%s\t1\n' "0123456789abcdef0123456789abcdef01234567" > "$HOLD_ON"
mk_hold(){
  mk_ci "$1"
  printf 'on:\n  pull_request:\n    types: [labeled]\njobs: {}\n' > "$REPO/.github/workflows/labels.yml"
  ci_workflow_plain > "$REPO/.github/workflows/plain.yml"
  G add -A; G commit -q -m "two workflows nothing can run ahead"; on_base
  G push -q origin HEAD:feat/x 2>/dev/null
  answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
}
mk_hold hold-on
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
verdict
check_eq "H1 the verdict is held, its own answer" "8" "$VRC"
check "H1 naming the workflow with no hand start" "HELD BEFORE OPENING: labels.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check "H1 and the one whose hand start declares no ahead input" "HELD BEFORE OPENING: plain.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"
check "H1 saying which file to add the trigger to" "to .github/workflows/labels.yml" "$VOUT"
check "H1 and what to add" "inputs: ahead: type: boolean" "$VOUT"
check "H1 and since when this repository holds" "acme/widget has held an opening on each since 2026-12-23" "$VOUT"
check_not "H1 a held workflow is never also said as let through" "NOT RUN BEFORE OPENING: labels.yml" "$VOUT"
check_eq "H1 the verdict of a held head asks GitHub nothing" "" "$(cat "$GH_DIR/calls")"
ci_run
check_eq "H1 the run of a held head exits 1" "1" "$RC"
check "H1 naming each workflow held" "HELD BEFORE OPENING: labels.yml runs on pull requests and has no workflow_dispatch trigger" "$OUT"
check "H1 the second too" "HELD BEFORE OPENING: plain.yml runs on pull requests" "$OUT"
check "H1 and that the branch is not ready to open" "FAILED: feat/x at $SHORT_NOW is not ready to open: 2 of its pull request workflows cannot be run before the opening" "$OUT"
check_eq "H1 no CI is started for a head that is held anyway" "0" "$(starts)"
verdict
check_eq "H1 and the verdict after the run is still held" "8" "$VRC"
ci_run --ci-trial
check_eq "H1 a trial by hand still tries the workflow that can run" "0" "$RC"

echo "H2 the hold never refuses in a repository that is not switched on"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"
verdict
check_eq "H2 the same head, in a repository the list does not hold, needs its pass as before" "4" "$VRC"
check_not "H2 and nothing is said as held" "HELD BEFORE OPENING" "$VOUT"
ci_run
check_eq "H2 its run passes on the workflow that can run" "0" "$RC"
check "H2 naming the others as not run, as before" "Not run before the opening: labels.yml: it runs on pull requests and has no workflow_dispatch trigger" "$OUT"
printf 'acme/other\t2026-12-23\t%s\t1\n' "0123456789abcdef0123456789abcdef01234567" > "$W/hold-other.tsv"
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-other.tsv"
verdict
check_eq "H2 a list that holds another repository alone holds nothing here" "0" "$VRC"
check "H2 and the pass still names what was not run" "NOT RUN BEFORE OPENING: plain.yml" "$VOUT"

echo "H3 a repository switched on, none of whose workflows can run ahead, is held and never asked for nothing"
mk plain-held bare
mkdir -p "$REPO/.github/workflows"; printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/tests.yml"
G add -A; G commit -q -m "its workflow"
G remote set-url origin git@github.com:Acme/Widget.git
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
verdict
check_eq "H3 the verdict is held, where it was that none is needed" "8" "$VRC"
check "H3 naming the workflow" "HELD BEFORE OPENING: tests.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check_not "H3 and never that no check is asked for" "no opening check is asked for" "$VOUT"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"
verdict
check_eq "H3 the same repository not switched on is asked for nothing, as before" "10" "$VRC"

echo "H4 a workflow new on the branch, and one a pull request of the branch would not start, are never held"
mk_ci hold-new
ci_workflow > "$REPO/.github/workflows/fresh.yml"; ci_workflow_paths > "$REPO/.github/workflows/db.yml"
G add -A; G commit -q -m "a new workflow, and one for the database"
HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
G push -q origin HEAD:feat/x 2>/dev/null
answer "passed run=601 url=u runs=ci.yml=601=success" > "$GH_DIR/ahead"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
ci_run
check_eq "H4 the check passes with the hold on" "0" "$RC"
check "H4 the new workflow is named as not run" "Not run before the opening: fresh.yml: it is new on this branch" "$OUT"
check "H4 and so is the one this branch would not start" "Not run before the opening: db.yml: its pull_request trigger names paths" "$OUT"
check_not "H4 neither is held" "HELD BEFORE OPENING" "$OUT"
verdict
check_eq "H4 and the verdict is a pass" "0" "$VRC"
ci_workflow_plain > "$REPO/.github/workflows/fresh-plain.yml"
printf 'on:\n  pull_request:\n    paths: [db/**]\njobs: {}\n' > "$REPO/.github/workflows/fresh-db.yml"
G add -A; G commit -q -m "two more new workflows, neither of which takes the ahead start"
verdict
check_eq "H4 a workflow new on the branch that lacks the trigger or the input is held: only one that has both is let through" "8" "$VRC"
check "H4 naming the new one with no ahead input" "HELD BEFORE OPENING: fresh-plain.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$VOUT"
check "H4 and the new one with no trigger, though this branch would not start it" "HELD BEFORE OPENING: fresh-db.yml runs on pull requests and has no workflow_dispatch trigger" "$VOUT"
check_not "H4 the new one that has both is still not held" "HELD BEFORE OPENING: fresh.yml" "$VOUT"

echo "H5 a branch that adds the trigger to each workflow is no longer held"
mk_hold hold-fixed
ci_workflow > "$REPO/.github/workflows/labels.yml"; ci_workflow > "$REPO/.github/workflows/plain.yml"
G add -A; G commit -q -m "each takes the ahead start now"
verdict
check_eq "H5 the head needs its pass, and is not held" "4" "$VRC"
check_not "H5 nothing is said as held" "HELD BEFORE OPENING" "$VOUT"

echo "H6 a list that cannot be read is never read as a repository switched off"
mk_hold hold-unread
export PR_OPENING_CHECK_HOLD_LIST="$W/no-such-list.tsv"
verdict
check_eq "H6 with no list, the verdict is that it could not be read" "2" "$VRC"
check "H6 naming the list" "$W/no-such-list.tsv" "$VOUT"
ci_run
check_eq "H6 and the run checks nothing" "2" "$RC"
check_eq "H6 starting no CI" "0" "$(starts)"
printf 'acme/widget\n' > "$W/hold-bare.tsv"
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-bare.tsv"
verdict
check_eq "H6 a line naming a repository with no count behind it is not read as switched on, or off" "2" "$VRC"
check "H6 and the line is named" "line 1" "$VOUT"
mk_ci hold-unneeded
verdict
check_eq "H6 a head with no workflow to hold never reads the list, so a bad list does not stop it" "4" "$VRC"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"

echo "H7 a repository on the list is held however origin spells its address, and an address that names no repository is never read as off"
mk plain-forms bare
mkdir -p "$REPO/.github/workflows"; printf 'on:\n  pull_request:\njobs: {}\n' > "$REPO/.github/workflows/tests.yml"
G add -A; G commit -q -m "its workflow"
LOCAL_ORIGIN="$(G config --get remote.origin.url)"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
for form in "https://github.com/acme/widget.git" "https://github.com/acme/widget" "https://github.com/acme/widget/" "https://github.com/acme/widget.git/" \
  "https://dan@github.com/acme/widget.git" "ssh://git@github.com/Acme/Widget" "ssh://git@github.com/acme/widget.git" "ssh://git@github.com:22/acme/widget.git" \
  "git@github.com:acme/widget.git" "git@github.com:acme/widget" "git@github-work:acme/widget.git" "github-work:acme/widget.git" "git@github.com:/acme/widget.git" "git://github.com/acme/widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_eq "H7 held with origin written as $form" "8" "$VRC"
done
G remote set-url origin "ssh://git@github.com/acme/other.git"
verdict
check_eq "H7 another repository, written the same way, is not held" "10" "$VRC"
check "H7 and it is said that it is not, and why, so a repository renamed since it was switched on is not let through in silence" "NOT HELD: acme/other has no line in the list of repositories whose hold is on" "$VOUT"
check "H7 with what to do where it was renamed, run from a worktree of claude-config and never as the installed copy, which refuses to write" "bash payload/hooks/lib/pr-opening-check.sh count --switch-on acme/other" "$VOUT"
check_not "H7 so the installed command is not the one given" "bash ~/.claude/hooks/lib/pr-opening-check.sh count --switch-on" "$VOUT"
check "H7 and which list was read here" "The list read here is $HOLD_ON" "$VOUT"
for pair in "gitlab.com https://gitlab.com/acme/widget.git" "bitbucket.org git@bitbucket.org:acme/widget.git" "git.example.org ssh://git@git.example.org:2222/acme/widget.git"; do
  form="${pair#* }"
  G remote set-url origin "$form"
  verdict
  check_eq "H7 the same owner and name on another host ($form) is not held" "10" "$VRC"
  check "H7 and it is said that origin is not on GitHub, naming the host ($form)" "NOT HELD: origin is on ${pair%% *}, which is not GitHub" "$VOUT"
done
for form in "git@github.com-work:acme/widget.git" "https://www.github.com/acme/widget" "ssh://git@ssh.github.com:443/acme/widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_eq "H7 a host that is GitHub under another name ($form) is held" "8" "$VRC"
done
HIDDEN="word-$$-kept-out"; with_user="https://x-access-token"
for form in "$with_user:$HIDDEN@github.com/acme" "$with_user:$HIDDEN@gitlab.com/acme/widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_not "H7 a password in origin's address is never printed (${form##*@})" "$HIDDEN" "$VOUT"
  check_not "H7 nor the user beside it (${form##*@})" "x-access-token" "$VOUT"
  check "H7 and the address is still named without them (${form##*@})" "https://${form##*@}" "$VOUT"
done
for form in "$LOCAL_ORIGIN" "file://$LOCAL_ORIGIN" "https://github.com/acme" "https://github.com/acme/widget/tree/main" "git@github.com:widget.git"; do
  G remote set-url origin "$form"
  verdict
  check_eq "H7 an origin that names no repository ($form) is not read as off" "2" "$VRC"
  check "H7 and the address is named ($form)" "$form" "$VOUT"
  check_not "H7 nor is it said that no check is asked for ($form)" "no opening check is asked for" "$VOUT"
done
G remote remove origin
verdict
check_eq "H7 no origin at all is not read as off" "2" "$VRC"
check "H7 saying there is none" "has no origin" "$VOUT"
G remote add origin "$LOCAL_ORIGIN"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"
verdict
check_eq "H7 while the list holds no repository, nothing can be held, so no address is asked for" "10" "$VRC"
check_not "H7 and nothing is said about a hold" "NOT HELD" "$VOUT"
mk_hold hold-form
G remote set-url origin "https://github.com/acme"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
ci_run
check_eq "H7 the run stops too on an origin that names no repository" "2" "$RC"
check_eq "H7 starting no CI" "0" "$(starts)"
mk_hold hold-said
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-other.tsv"
ci_run
check_eq "H7 the run of a repository the list does not hold passes as before" "0" "$RC"
check "H7 and says that it is not held, and why" "NOT HELD: acme/widget has no line in the list of repositories whose hold is on" "$OUT"
G remote set-url origin "https://gitlab.com/acme/widget.git"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
verdict
check_not "H7 a listed name on another host is not held after its run either" "HELD BEFORE OPENING" "$VOUT"
check "H7 and the verdict says which host origin is on" "NOT HELD: origin is on gitlab.com, which is not GitHub" "$VOUT"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"

echo "H9 a held run that brought the base in says the head is new and not pushed"
mk_hold hold-merged
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_ON"
ci_run
check_eq "H9 control: a held run with nothing to bring in exits 1" "1" "$RC"
check_not "H9 and says nothing of a merge commit" "merge commit" "$OUT"
main_moves other.txt "from main"
WAS="$(G rev-parse HEAD)"
ci_run
NOW="$(G rev-parse HEAD)"
check_eq "H9 a held run that had to bring the base in exits 1" "1" "$RC"
check_eq "H9 the base was brought in with a merge commit" "2" "$(G rev-list --parents -n 1 HEAD | awk '{ print NF - 1 }')"
check "H9 and the run says so, with the head it made and the one it was" "origin/main was brought into feat/x with a merge commit just now, so ${NOW:0:7} is a new head (it was ${WAS:0:7}) that origin does not hold" "$OUT"
check "H9 and to push it with the commit that adds the trigger" "Push it with the commit that adds the trigger" "$OUT"
check_eq "H9 still starting no CI" "0" "$(starts)"
export PR_OPENING_CHECK_HOLD_LIST="$HOLD_NONE"

echo "H8 --help says how each form is run and what each exit means"
HELP="$(bash "$CHECK" --help 2>&1)"; HELP_RC=$?
check_eq "H8 it exits 0" "0" "$HELP_RC"
for form in "pr-opening-check.sh [--dir <folder standing on the branch>] [--base <branch>] [--ci-trial]" \
  "pr-opening-check.sh verdict --dir <checkout> --sha <commit>" "pr-opening-check.sh count [--repo <owner>/<name>]... [--switch-on <owner>/<name>]"; do
  check "H8 it names the form: ${form#pr-opening-check.sh }" "$form" "$HELP"
done
check "H8 it gives the verdict's exits" "verdict exits 0 passed, 1 failed, 2 the record could not be read, 3 running, 4 never run," "$HELP"
check "H8 the held one among them" "8 held on a workflow nothing can run before the opening" "$HELP"
check "H8 and the count's" "count exits 0 when every repository was read and none has a workflow that is not ready" "$HELP"
check_eq "H8 the same from count --help" "$HELP" "$(bash "$CHECK" count --help 2>&1)"
check_not "H8 it prints no line of the script itself" "set -uo pipefail" "$HELP"

opening_result
