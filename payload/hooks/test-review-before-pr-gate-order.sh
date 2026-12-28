#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/review-before-pr-gate-harness.sh is missing, so there are no fixtures to run the gate in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
judged="$(python3 "$AGENTS" judge --transcript "$TX" --branch feat/sync)"; jrc=$?
check_eq "the reader exits 3 while a declared review holds" "3" "$jrc"
check "and prints the state first" "running	" "$judged"
judged="$(python3 "$AGENTS" judge --transcript "$TX" --branch fix/other)"; jrc=$?
check_eq "the reader exits 0 with nothing held" "0" "$jrc"
python3 "$AGENTS" judge --transcript "$WORKDIR/nope.jsonl" --branch feat/sync >/dev/null 2>&1; jrc=$?
check_eq "the reader exits 4 on a transcript it cannot open" "4" "$jrc"
new_tx; : > "$WORKDIR/waits-counted"
judged="$(payload_of "$REPO" "$CREATE" "$TX" toolu_never | REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" python3 "$AGENTS" judge --branch feat/sync --within 0)"; jrc=$?
check_eq "the reader exits 4 where its waits were cut and the record does not hold the call" "4" "$jrc"
check "saying the wait was cut and at what" "the wait for it was ended after 0.0s of the 1.5s" "$judged"
check_eq "and takes no wait" "" "$(cat "$WORKDIR/waits-counted")"
: > "$WORKDIR/waits-counted"
judged="$(payload_of "$REPO" "$CREATE" "$TX" toolu_never | REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" python3 "$AGENTS" judge --branch feat/sync --within 600)"; jrc=$?
check_eq "the reader with time left waits for the call and answers as one behind its record" "0" "$jrc"
check "in the word for it" "behind	" "$judged"
check_eq "after every wait" "wwww" "$(cat "$WORKDIR/waits-counted")"
tx bash "$TX" toolu_held "$CREATE"
judged="$(payload_of "$REPO" "$CREATE" "$TX" toolu_held | python3 "$AGENTS" judge --branch feat/sync --within 0)"; jrc=$?
check_eq "the reader with no time left still answers where the record holds the call" "0:" "$jrc:$judged"

SKILL="$DIR/../skills/orchestrate/SKILL.md"
RULES="$DIR/../skills/orchestrate/agent-rules.md"
GLOBAL="$DIR/../CLAUDE.md"
if [ -f "$SKILL" ] && [ -f "$RULES" ] && [ -f "$GLOBAL" ]; then
  line_of(){ grep -n -m1 -F -- "$2" "$1" | cut -d: -f1; }
  review_at="$(line_of "$SKILL" 'Review the full diff of the local branch')"
  push_at="$(line_of "$SKILL" 'Push the branch yourself')"
  open_at="$(line_of "$SKILL" 'Open the pull request yourself')"
  [ -n "$review_at" ] && [ -n "$push_at" ] && [ -n "$open_at" ] && ok \
    || bad "R7 the orchestrate skill names its review, its push and its opening as steps (review '$review_at', push '$push_at', opening '$open_at')"
  [ -n "$review_at" ] && [ -n "$push_at" ] && [ "$review_at" -lt "$push_at" ] && ok \
    || bad "R7 the orchestrate skill reviews before it pushes"
  [ -n "$push_at" ] && [ -n "$open_at" ] && [ "$push_at" -lt "$open_at" ] && ok \
    || bad "R7 the orchestrate skill pushes before it opens the pull request"
  check_at="$(line_of "$SKILL" 'Run the opening check of the branch')"
  [ -n "$check_at" ] && [ -n "$review_at" ] && [ -n "$push_at" ] && [ "$review_at" -lt "$check_at" ] && [ "$check_at" -lt "$push_at" ] && ok \
    || bad "R7 the orchestrate skill runs the opening check after its review and before its push (review '$review_at', check '$check_at', push '$push_at')"
  grep -qF -- 'bash ~/.claude/hooks/lib/pr-opening-check.sh --dir <worktree path>' "$SKILL" && ok \
    || bad "R7 the orchestrate skill names the command that runs the opening check"
  grep -qF -- 'REVIEWS BRANCH: <branch>' "$SKILL" && ok || bad "R7 a reviewer's brief carries the line the gate reads"
  grep -qF -- 'Push your branch.' "$RULES" && bad "R7 the agent rules no longer tell a builder to push its branch" || ok
  grep -qF -- 'Do not push' "$RULES" && ok || bad "R7 the agent rules tell a builder to hand back without pushing"
  grep -qF -- 'Review before the first push' "$GLOBAL" && ok || bad "R7 the global rules put every review before the first push"
else
  bad "R7 the orchestrate skill, its agent rules or the global rules are not beside this suite, so the order was not read"
fi

NUDGE="$DIR/review-after-pr-nudge.sh"
agent_payload(){
  python3 -c 'import json,sys
print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":sys.argv[3],
  "transcript_path":sys.argv[4],"tool_use_id":"toolu_nudge",
  "tool_input":{"description":"Review of the sync fix","prompt":sys.argv[2],"run_in_background":True}}))' "$1" "$2" "${3:-Agent}" "$TX"
}
nudge(){
  : > "$FAKE_LOG/gh-calls"
  agent_payload "$@" | bash "$NUDGE" > "$OUT" 2> "$ERR"; rc=$?
  out="$(cat "$OUT")"; err="$(cat "$ERR")"
  gh_asked="$(grep '^pr list' "$FAKE_LOG/gh-calls" 2>/dev/null)"
}
pr_json(){
  printf '{"number":%s,"headRefName":"%s","state":"%s","isCrossRepository":%s,"url":"https://github.com/acme/widget/pull/%s"}' "$1" "$2" "$3" "${4:-false}" "$1"
}
BRIEF=$'Read the rules first.\nREVIEWS BRANCH: feat/sync\nRead the diff and report.'
OPEN_PR="[$(pr_json 7 feat/sync OPEN)]"
if [ -f "$NUDGE" ]; then
  FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" "$BRIEF"
  check_eq "R24 the nudge never refuses the Agent call (open pull request)" "0" "$rc"
  check "R24 a review of a branch whose pull request is open is told so, as context" '"additionalContext"' "$out"
  check "R24 the nudge names the open pull request" "#7" "$out"
  check "R24 the nudge names the branch" "feat/sync" "$out"
  check "R24 the nudge says the review should have come before the pull request opened" "before the pull request opened" "$out"
  check "R24 the nudge says why: a fix pushed now starts every check again" "starts every check" "$out"
  check_not "R24 the nudge is no refusal" "permissionDecision" "$out"
  check_not "R24 the nudge is said to the session only, not to Dan" "systemMessage" "$out"
  check "R24 the nudge asks GitHub about the repository the session's folder is a checkout of" "--repo acme/widget" "$gh_asked"
  check "R24 the nudge asks only for open pull requests" "--state open" "$gh_asked"

  FAKE_GH_LIST="$OPEN_PR" nudge "$ELSEWHERE" "$BRIEF"
  check "R24 the branch is the brief's, not the folder's (a folder on another branch is still nudged)" "#7" "$out"
  FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" $'Read the rules first.\n- **REVIEWS BRANCH:** `feat/sync`\nReport.'
  check "R24 the brief is read as the gate reads it, past bold marks, backticks and a list mark" "#7" "$out"

  FAKE_GH_LIST='[]' nudge "$REPO" "$BRIEF"
  check_eq "R24 no pull request: exit 0" "0" "$rc"
  check_eq "R24 no pull request: says nothing" "" "$out$err"
  FAKE_GH_LIST="[$(pr_json 7 feat/sync MERGED),$(pr_json 6 feat/sync CLOSED)]" nudge "$REPO" "$BRIEF"
  check_eq "R24 a merged or closed pull request on the branch: says nothing" "" "$out$err"
  FAKE_GH_LIST="[$(pr_json 8 feat/other OPEN)]" nudge "$REPO" "$BRIEF"
  check_eq "R24 an open pull request on another branch: says nothing" "" "$out$err"
  FAKE_GH_LIST="[$(pr_json 9 feat/sync OPEN true)]" nudge "$REPO" "$BRIEF"
  check_eq "R24 an open pull request from a fork's branch of the same name: says nothing" "" "$out$err"

  FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" $'Review the sync fix and report what you find.'
  check_eq "R24 a brief with no marker: says nothing" "" "$out$err"
  check_eq "R24 a brief with no marker: GitHub is not asked" "" "$gh_asked"
  FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" $'The line reviews branch feat/sync is prose here, with no label.'
  check_eq "R24 the words as prose: says nothing" "" "$out$err"
  FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" "$BRIEF" Bash
  check_eq "R24 a call that is not an Agent call: says nothing" "" "$out$err"

  FAKE_GH_LIST="$OPEN_PR" FAKE_GH_LIST_FAIL=1 nudge "$REPO" "$BRIEF"
  check_eq "R24 gh failing: exit 0, the Agent call goes ahead" "0" "$rc"
  check_eq "R24 gh failing: says nothing, so nothing false" "" "$out$err"
  FAKE_GH_LIST='not json' nudge "$REPO" "$BRIEF"
  check_eq "R24 gh answering what is not JSON: says nothing" "" "$out$err"
  : > "$WORKDIR/gh-hold"
  t0=$SECONDS
  FAKE_GH_LIST="$OPEN_PR" FAKE_GH_LIST_HOLD="$WORKDIR/gh-hold" REVIEW_AFTER_PR_GH_SECONDS=1 nudge "$REPO" "$BRIEF"
  took=$((SECONDS - t0))
  rm -f "$WORKDIR/gh-hold"
  check_eq "R24 gh hanging: exit 0" "0" "$rc"
  check_eq "R24 gh hanging: says nothing" "" "$out$err"
  [ "$took" -lt "$HANG_S" ] && ok || bad "R24 gh hanging: the nudge waited ${took}s, to the hang ceiling, past its own bound of 1s"
  FAKE_GH_LIST="$OPEN_PR" nudge "$WORKDIR" "$BRIEF"
  check_eq "R24 a folder that is no checkout: says nothing" "" "$out$err"
  check_eq "R24 a folder that is no checkout: GitHub is not asked" "" "$gh_asked"
else
  bad "R24 review-after-pr-nudge.sh is not beside this suite"
fi
SETTINGS_FILE=""
. "$DIR/lib/settings-file.sh" 2>/dev/null && SETTINGS_FILE="$(hook_settings_file "$DIR/..")"
[ -n "$SETTINGS_FILE" ] || bad "R24 no settings file was found beside this suite through lib/settings-file.sh, so the nudge's registration was not read"
nudge_reg="$(python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
for g in d["hooks"].get("PreToolUse",[]):
    for h in g.get("hooks",[]):
        if h.get("command","").endswith("/review-after-pr-nudge.sh"):
            print("%s\t%s" % (g.get("matcher",""), h.get("onFailure","-")))' "$SETTINGS_FILE" 2>/dev/null)"
check_eq "R24 the nudge is registered on Agent calls, without onFailure block, so it can never refuse one" $'Agent\t-' "$nudge_reg"

lib_calls_unchecked(){
  python3 - "$1" "${2:-}" <<'PY'
import re, sys
path, needs_var = sys.argv[1], sys.argv[2]
code = []
for line in open(path).read().replace("\\\n", " ").splitlines():
    if not line.lstrip().startswith("#"):
        code.append(line)
text = "\n".join(code)
name = r"(?<![A-Za-z0-9_${])((?:ps|mt|po|hook|gb)_[a-z_]+)"
defined = set(re.findall(r"([a-z_]+)\(\)", text))
called = set(re.findall(name, text))
if needs_var:
    listed = re.search(r'^%s="([^"]*)"' % needs_var, text, re.M)
    checked = set(listed.group(1).split()) if listed else set()
else:
    checked = set()
    for line in code:
        if "declare -F" in line:
            checked.update(re.findall(name, line))
for missing in sorted(called - defined - checked):
    print(missing)
PY
}
for f in review-before-pr-gate.sh review-after-pr-nudge.sh; do
  check_eq "$f checks that every library function it calls has loaded" "" "$(lib_calls_unchecked "$DIR/$f")"
  grep -q 'po_missing' "$DIR/$f" && ok || bad "$f does not ask lib/pr-opening.sh which function it reads through is missing (po_missing)"
done
check_eq "lib/pr-opening.sh names every function of another library it calls in PO_NEEDS" "" "$(lib_calls_unchecked "$DIR/lib/pr-opening.sh" PO_NEEDS)"
printf '%s\n' 'declare -F po_checkout_slug >/dev/null || exit 0' 'po_checkout_slug "$cwd" ""' 'hook_context_json PreToolUse "$said"' > "$WORKDIR/unchecked.sh"
check_eq "the scan names a call that nothing checks" "hook_context_json" "$(lib_calls_unchecked "$WORKDIR/unchecked.sh")"

NOTICELESS="$WORKDIR/hooks-noticeless"; mkdir -p "$NOTICELESS"
cp "$NUDGE" "$NOTICELESS/"; cp -RL "$DIR/lib" "$NOTICELESS/lib"; rm -f "$NOTICELESS/lib/hook-notice.sh"
NUDGE_WHOLE="$NUDGE"; NUDGE="$NOTICELESS/review-after-pr-nudge.sh"
FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" "$BRIEF"
NUDGE="$NUDGE_WHOLE"
check_eq "the nudge with lib/hook-notice.sh gone never refuses" "0" "$rc"
check "and says it did not run" "review-after-pr-nudge did not run" "$out"
check "naming the library" "hook-notice.sh" "$out"
check_not "and no unknown command is run past" "command not found" "$err"

SHORT_LIB="$WORKDIR/hooks-short"; mkdir -p "$SHORT_LIB"
cp "$GATE" "$SHORT_LIB/"; cp -RL "$DIR/lib" "$SHORT_LIB/lib"
printf '\nunset -f ps_runs_gh\n' >> "$SHORT_LIB/lib/pr-opening.sh"
reset_state; new_tx
GATE_WHOLE="$GATE"; GATE="$SHORT_LIB/review-before-pr-gate.sh"
fire "$REPO" "$CREATE"
GATE="$GATE_WHOLE"
check_eq "the gate with ps_runs_gh unloaded refuses an opening rather than reading it as none" "2" "$rc"
check "naming the function that did not load" "ps_runs_gh" "$err"
check_eq "and starts no review it could not judge" "0" "$(calls)"

po_rc="$( { . "$DIR/lib/merge-target.sh" && . "$DIR/lib/pr-opening.sh"; } 2>/dev/null || exit 9
  unset -f mt_command_segments; po_opening_words "gh pr create --fill" 2>/dev/null; printf '%s %s' "$?" "${PO_CREATES:-}")"
check_eq "po_opening_words answers 2 and no opening while mt_command_segments is missing" "2 0" "$po_rc"

echo "the opening check's record is read first where the repository has whole repository checks"
OCR="$WORKDIR/ocrepo"; mkdir -p "$OCR/payload/hooks" "$OCR/engine"
git init -q "$OCR"
O(){ git -C "$OCR" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
O symbolic-ref HEAD refs/heads/main
: > "$OCR/payload/hooks/run-all-tests.sh"; : > "$OCR/payload/hooks/scanners-before-push.sh"
printf 'def create_event():\n    pass\n' > "$OCR/engine/sync.py"
O add -A; O commit -q -m seed
O remote add origin https://github.com/acme/gadget.git
O update-ref refs/remotes/origin/main "$(O rev-parse HEAD)"
O symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
O checkout -q -b feat/gadget
printf 'def create_event():\n    raise OSError\n' > "$OCR/engine/sync.py"; O commit -q -am one
OC_SHA="$(O rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
OC_KEY="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$OCR'")"
OC_BASE="$(O rev-parse refs/remotes/origin/main)"
oc_record(){ printf '%b' "$1" | bash -c '. "$1"; ar_opening_pass_record "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$OC_KEY" "$OC_SHA" || bad "the fixture's record could not be written through the library's recorder"; }
oc_by_hand(){ local f; f="$(bash -c '. "$1"; ar__opening_pass_file "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$OC_KEY" "$OC_SHA")"; mkdir -p "${f%/*}"; printf '%b' "$1" > "$f"; }
oc_pass(){ printf 'state\\tpassed\\nbranch\\tfeat/gadget\\nbase\\tmain\\t%s\\nstarted\\t%s\\nended\\t%s\\nmain-red\\ttests/test-alpha.sh\\torigin/main\\tabc1234\\n' "$OC_BASE" "$(date +%s)" "$(date +%s)"; }
OC_CREATE='gh pr create --title "Gadget fix" --body-file body.md'

reset_state; new_tx
fire "$OCR" "$OC_CREATE"
check_eq "a head no opening check has run on is refused" "2" "$rc"
check "as a check not passed, in the check's own words" "CHECK NOT PASSED: No opening check has run on $OC_SHORT" "$err"
check "naming the command that runs it" "lib/pr-opening-check.sh --dir " "$err"
check "with the folder standing on the branch" "/ocrepo" "$err"
check "and why a check comes before the opening" "(claude-config#5136)" "$err"
check_eq "no lessons review was started for a head the check may still change" "0" "$(calls)"
check "the ledger files the refusal under its own case" "CHECK NOT PASSED" "$(cat "$LEDGER" 2>/dev/null)"

reset_state; new_tx
oc_record "state\trunning\nstarted\t$(( $(date +%s) - 75 ))\npid\t$$\t$(ps -o lstart= -p $$ | tr -s ' ' | sed 's/^ //')\n"
fire "$OCR" "$OC_CREATE"
check_eq "a head whose opening check is still running is refused" "2" "$rc"
check "as still running, with how long so far" "STILL RUNNING: The opening check of $OC_SHORT is still running, 1m" "$err"
check_not "and never as a check that failed" "CHECK NOT PASSED" "$err"
check_eq "and no lessons review was started" "0" "$(calls)"
check "the ledger files it as still running" "STILL RUNNING" "$(cat "$LEDGER" 2>/dev/null)"

reset_state; new_tx
oc_record "state\trunning\nstarted\t1000\npid\t99999999\tMon Jan  1 00:00:00 2001\n"
fire "$OCR" "$OC_CREATE"
check_eq "a record left running by a process that is gone is refused" "2" "$rc"
check "as stopped without finishing, never as still running" "CHECK NOT PASSED: The opening check of $OC_SHORT stopped without finishing" "$err"
check_not "it is not called still running" "STILL RUNNING:" "$err"

reset_state; new_tx
oc_record "state\tfailed\nstarted\t1000\nfailed\ttest-readme-line-length.sh\tFAIL test-readme-line-length.sh 2 passed, 1 failed\nfailed\ttools/ci-commit-credit.sh\texit 1: a commit credits an author\n"
fire "$OCR" "$OC_CREATE"
check_eq "a head whose opening check failed is refused" "2" "$rc"
check "as a check not passed" "CHECK NOT PASSED: The opening check failed on $OC_SHORT" "$err"
check "naming each check that failed: the suite" "test-readme-line-length.sh: FAIL test-readme-line-length.sh 2 passed, 1 failed" "$err"
check "and the workflow's script" "tools/ci-commit-credit.sh: exit 1" "$err"
check "and what to do: fix, then run the check again" "Fix each check named above with a new commit" "$err"
check_eq "and no lessons review was started" "0" "$(calls)"

reset_state; new_tx
oc_record "state\tmuddled\nstarted\t1000\n"
fire "$OCR" "$OC_CREATE"
check_eq "a record in a state the check does not write is refused" "2" "$rc"
check "as a record not read, never as a pass" "RECORD NOT READ" "$err"

reset_state; new_tx
oc_record "state\tpassed\nstarted\t1000\n"
oc_by_hand "$(oc_pass)"
fire "$OCR" "$OC_CREATE"
check_eq "a pass written by hand where the check keeps its record is refused" "2" "$rc"
check "as a check not passed, saying the check did not write it" "CHECK NOT PASSED: The record there for $OC_SHORT was not written by the opening check" "$err"
check "naming the command that runs the check" "lib/pr-opening-check.sh --dir " "$err"
check_eq "and no lessons review was started" "0" "$(calls)"

reset_state; new_tx
oc_record "$(oc_pass)"
O update-ref refs/remotes/origin/feat/gadget "$OC_SHA"
O checkout -q main
printf 'def create_event():\n    return None\n' > "$OCR/engine/sync.py"; O commit -q -am "main changes the same lines"
O update-ref refs/remotes/origin/main "$(O rev-parse HEAD)"
O checkout -q feat/gadget
fire "$OCR" "$OC_CREATE"
check_eq "a pass whose head no longer merges cleanly with the base is refused" "2" "$rc"
check "as a check not passed, saying the base moved" "CHECK NOT PASSED: The opening check passed on $OC_SHORT, and origin/main has moved since" "$err"
check "and that it no longer merges cleanly" "no longer merges cleanly with origin/main" "$err"
check_eq "and no lessons review was started" "0" "$(calls)"
O update-ref refs/remotes/origin/main "$OC_BASE"
O update-ref -d refs/remotes/origin/feat/gadget

oc_review(){
  KEY_WAS="$KEY"; KEY="$OC_KEY"
  FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" start --gate push --dir "$OCR" --sha "$OC_SHA" --branch feat/gadget >/dev/null 2>&1
  wait_final "$OC_SHA" || bad "the fixture's clean review of the checked head never finished"
  KEY="$KEY_WAS"
}
reset_state; new_tx
oc_record "$(oc_pass)"
oc_review
fire "$OCR" "$OC_CREATE"
check_eq "a head that passed, on a branch origin does not have, is refused" "2" "$rc"
check "as a check not passed on what origin holds" "CHECK NOT PASSED: the opening check passed on $OC_SHORT, and origin has no branch feat/gadget" "$err"
check "saying to push the commit that passed" "push origin HEAD:feat/gadget" "$err"
check "the ledger files the refusal under the check's case" "CHECK NOT PASSED" "$(cat "$LEDGER" 2>/dev/null)"

reset_state; new_tx
oc_record "$(oc_pass)"
oc_review
O update-ref refs/remotes/origin/feat/gadget "$OC_BASE"
fire "$OCR" "$OC_CREATE"
check_eq "a head that passed, while origin's branch is at another commit, is refused" "2" "$rc"
check "naming the commit that passed and the one origin holds" "CHECK NOT PASSED: the opening check passed on $OC_SHORT, and origin's feat/gadget is at ${OC_BASE:0:7}" "$err"
check "saying to push the commit that passed" "push origin HEAD:feat/gadget" "$err"

reset_state; new_tx
oc_record "$(oc_pass)"
oc_review
O update-ref refs/remotes/origin/feat/gadget "$OC_SHA"
fire "$OCR" "$OC_CREATE"
check_eq "a head that passed its opening check, origin holding it and its lessons review clean, opens" "0" "$rc"
check "and main being red is said as it opens, by name" "MAIN IS RED: tests/test-alpha.sh fails on origin/main itself too" "$out"

reset_state; new_tx
oc_record "$(oc_pass)"
fire "$OCR" 'gh pr create --base release --title "Gadget fix" --body-file body.md'
check_eq "a pass made against main, for a pull request that names another base, is refused" "2" "$rc"
check "as a check not passed, naming the base the pass was made against" "CHECK NOT PASSED: The opening check passed on $OC_SHORT against origin/main" "$err"
check "and the command that runs the check against the base named" "--base release" "$err"
check_eq "and no lessons review was started for it" "0" "$(calls)"

reset_state; new_tx
oc_record "$(oc_pass | sed 's/branch\\tfeat\/gadget/branch\\tfeat\/elsewhere/')"
O config "branch.feat/gadget.gh-merge-base" release
fire "$OCR" "$OC_CREATE"
check_eq "a pass made against main, on a branch whose gh-merge-base setting names another base, is refused" "2" "$rc"
check "as a check not passed, naming the base gh would open the pull request on" "against origin/main, and the pull request opens on release" "$err"
check_eq "and no lessons review was started for it" "0" "$(calls)"
O config --unset "branch.feat/gadget.gh-merge-base"

NOCHECK="$WORKDIR/hooks-nocheck"; mkdir -p "$NOCHECK"
cp "$GATE" "$NOCHECK/"; cp -RL "$DIR/lib" "$NOCHECK/lib"; rm -f "$NOCHECK/lib/pr-opening-check.sh"
reset_state; new_tx
GATE_WHOLE="$GATE"; GATE="$NOCHECK/review-before-pr-gate.sh"
fire "$OCR" "$OC_CREATE"
GATE="$GATE_WHOLE"
check_eq "with lib/pr-opening-check.sh missing an opening is refused, not passed unread" "2" "$rc"
check "naming the file" "lib/pr-opening-check.sh is missing" "$err"
check_eq "and no lessons review was started" "0" "$(calls)"

echo "where a repository has no suites and its CI takes the merge line's ahead start, the opening check's record is read too (#5640)"
CIR="$WORKDIR/cirepo"; mkdir -p "$CIR/.github/workflows" "$CIR/engine"
git init -q "$CIR"
C(){ git -C "$CIR" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
C symbolic-ref HEAD refs/heads/main
printf 'on:\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\njobs: {}\n' > "$CIR/.github/workflows/ci.yml"
printf 'def create_event():\n    pass\n' > "$CIR/engine/sync.py"
C add -A; C commit -q -m seed
C remote add origin https://github.com/acme/sprocket.git
C update-ref refs/remotes/origin/main "$(C rev-parse HEAD)"
C symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
C checkout -q -b feat/sprocket
printf 'def create_event():\n    raise OSError\n' > "$CIR/engine/sync.py"; C commit -q -am one
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
OC_KEY="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$CIR'")"
OC_BASE="$(C rev-parse refs/remotes/origin/main)"
ci_review(){
  KEY_WAS="$KEY"; KEY="$OC_KEY"
  FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" start --gate push --dir "$CIR" --sha "$OC_SHA" --branch feat/sprocket >/dev/null 2>&1
  wait_final "$OC_SHA" || bad "the fixture's clean review of the head never finished"
  KEY="$KEY_WAS"
}
CI_CREATE='gh pr create --title "Sprocket fix" --body-file body.md'
CIBIN="$WORKDIR/cibin"; mkdir -p "$CIBIN"
cat > "$CIBIN/gh" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  "api repos/acme/sprocket"|"api repos/acme/sprocket/contents/.github/workflows?ref=main")
    printf '%s\n' "$*" >> "$CI_GH_LOG"
    [ ! -e "$CI_GH_DOWN" ] || { echo "gh: could not resolve host: api.github.com" >&2; exit 1; } ;;
esac
case "$*" in
  "api repos/acme/sprocket") printf '{"default_branch":"main"}\n'; exit 0 ;;
  "api repos/acme/sprocket/contents/.github/workflows?ref=main") printf '[{"name":"ci.yml","type":"file"}]\n'; exit 0 ;;
esac
exec "$CI_GH_REST" "$@"
EOS
chmod +x "$CIBIN/gh"
export CI_GH_LOG="$WORKDIR/ci-gh-calls" CI_GH_DOWN="$WORKDIR/github-down" CI_GH_REST="$FAKEBIN/gh"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/gha"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
export PATH="$CIBIN:$PATH"
: > "$CI_GH_LOG"

reset_state; new_tx
fire "$CIR" "$CI_CREATE"
check_eq "R1 a head whose repository's CI has not passed on it is refused" "2" "$rc"
check "R1 as a check not passed, in the check's own words" "CHECK NOT PASSED: No opening check has run on $OC_SHORT" "$err"
check "R1 naming the command that runs it" "lib/pr-opening-check.sh --dir " "$err"
check_eq "R1 and no lessons review was started" "0" "$(calls)"

reset_state; new_tx
oc_record "state\tfailed\nstarted\t1000\nfailed\tci.yml\trun 777 of $OC_SHORT ended as failure: web tests (failure).\n"
fire "$CIR" "$CI_CREATE"
check_eq "R1 a head whose CI run failed is refused" "2" "$rc"
check "R1 naming the workflow and the job that failed" "ci.yml: run 777 of $OC_SHORT ended as failure: web tests (failure)." "$err"

reset_state; new_tx
oc_record "state\tfailed\nstarted\t1000\nfailed\tci.yml\tno run of it for exactly $OC_SHORT was found\n"
fire "$CIR" "$CI_CREATE"
check_eq "R2 a head whose CI run could not be found for the exact commit is refused" "2" "$rc"
check "R2 naming the workflow whose run was not found" "ci.yml: no run of it for exactly $OC_SHORT was found" "$err"

reset_state; new_tx
oc_record "state\tpassed\nbranch\tfeat/sprocket\nbase\tmain\t$OC_BASE\nstarted\t$(date +%s)\nended\t$(date +%s)\nnote\tci.yml passed as run 501\n"
ci_review
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
fire "$CIR" "$CI_CREATE"
check_eq "R1 a head its repository's CI passed on, origin holding it and its lessons review clean, opens" "0" "$rc"

printf 'on:\n  pull_request:\njobs: {}\n' > "$CIR/.github/workflows/ci.yml"; C commit -q -am "its CI has no hand start"
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
reset_state; new_tx
ci_review
fire "$CIR" "$CI_CREATE"
check_eq "control: a head whose repository's CI cannot be started by hand opens with no opening check, as before" "0" "$rc"
check "and the workflow that could not be run before the opening is said as it opens" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests and has no workflow_dispatch trigger" "$out"

printf 'on:\n  pull_request:\n  workflow_dispatch:\njobs: {}\n' > "$CIR/.github/workflows/ci.yml"; C commit -q -am "its hand start declares no ahead input"
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
reset_state; new_tx
ci_review
fire "$CIR" "$CI_CREATE"
check_eq "a head whose repository's CI has a hand start with no ahead input opens with no opening check: such a workflow is never started" "0" "$rc"
check "and it is said as it opens" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests and its workflow_dispatch declares no ahead input" "$out"

printf 'on:\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\njobs: {}\n' > "$CIR/.github/workflows/fresh.yml"; C add -A; C commit -q -m "a new workflow with the ahead input"
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
reset_state; new_tx
ci_review
fire "$CIR" "$CI_CREATE"
check_eq "a head whose only ahead workflow is new on its branch opens with no opening check: GitHub cannot start it before it is on the default branch" "0" "$rc"
check "and it is said as it opens" "NOT RUN BEFORE OPENING: fresh.yml runs on pull requests and is new on this branch" "$out"
check "which workflows the default branch holds was read from GitHub (#5640)" "api repos/acme/sprocket/contents/.github/workflows?ref=main" "$(cat "$CI_GH_LOG")"

printf 'on:\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\njobs: {}\n' > "$CIR/.github/workflows/ci.yml"
C rm -q .github/workflows/fresh.yml; C add -A; C commit -q -m "its CI takes the ahead start, under the name the default branch holds"
C update-ref refs/remotes/origin/old "$(C commit-tree "$(C hash-object -t tree /dev/null)" -m "from before any workflow")"
C symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/old
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
reset_state; new_tx
ci_review
fire "$CIR" "$CI_CREATE --base main"
check_eq "a stale origin/HEAD in the folder does not make a workflow new: GitHub's default branch holds it, so the head needs its pass (#5640)" "2" "$rc"
check "said as a check not passed" "CHECK NOT PASSED: No opening check has run on $OC_SHORT" "$err"
C symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

printf 'on:\n  pull_request:\n  workflow_dispatch:\njobs: {}\n' > "$CIR/.github/workflows/ci.yml"
printf 'on:\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\njobs: {}\n' > "$CIR/.github/workflows/fresh.yml"
C add -A; C commit -q -m "a new workflow with the ahead input, again"
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
: > "$CI_GH_DOWN"
reset_state; new_tx
ci_review
fire "$CIR" "$CI_CREATE"
check_eq "where GitHub cannot be read, a workflow is not taken for new on its branch and the opening is refused (#5640)" "2" "$rc"
check "as a check not passed, saying what could not be read" "Which workflows the default branch holds could not be read from GitHub (GitHub did not answer for acme/sprocket: gh: could not resolve host" "$err"
rm -f "$CI_GH_DOWN"

HELD_LIB="$WORKDIR/hooks-held"; mkdir -p "$HELD_LIB"
cp "$GATE" "$HELD_LIB/"; cp -RL "$DIR/lib" "$HELD_LIB/lib"
printf 'acme/sprocket\t2026-12-23\t%s\t1\n' "0123456789abcdef0123456789abcdef01234567" > "$HELD_LIB/lib/pr-opening-hold.tsv"
printf 'on:\n  pull_request:\njobs: {}\n' > "$CIR/.github/workflows/ci.yml"
C rm -q .github/workflows/fresh.yml; C add -A; C commit -q -m "its CI has no hand start, in a repository whose hold is on"
OC_SHA="$(C rev-parse HEAD)"; OC_SHORT="${OC_SHA:0:7}"
C update-ref refs/remotes/origin/feat/sprocket "$OC_SHA"
reset_state; new_tx
ci_review
GATE_WHOLE="$GATE"; GATE="$HELD_LIB/review-before-pr-gate.sh"
fire "$CIR" "$CI_CREATE"
GATE="$GATE_WHOLE"
check_eq "a head whose CI cannot be run before the opening, in a repository whose hold is on, is refused (#5694)" "2" "$rc"
check "as a check not passed, naming the workflow held" "HELD BEFORE OPENING: ci.yml runs on pull requests and has no workflow_dispatch trigger" "$err"
check "saying what to do next" "What to do next: Add the trigger each line above names" "$err"
check_not "and it is never read as a record that could not be read" "RECORD NOT READ" "$err"
reset_state; new_tx
ci_review
fire "$CIR" "$CI_CREATE"
check_eq "control: the same head, with the list this repository ships, opens as before" "0" "$rc"
check "named as not run" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests and has no workflow_dispatch trigger" "$out"
: > "$HELD_LIB/lib/pr-opening-hold.tsv"
reset_state; new_tx
ci_review
GATE="$HELD_LIB/review-before-pr-gate.sh"
fire "$CIR" "$CI_CREATE"
GATE="$GATE_WHOLE"
check_eq "the same head, with a list that holds no repository, opens" "0" "$rc"
check "named as not run" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests and has no workflow_dispatch trigger" "$out"
check_not "with nothing said about a hold while the list holds no repository" "NOT HELD" "$out"
printf 'acme/renamed\t2026-12-23\t%s\t1\n' "0123456789abcdef0123456789abcdef01234567" > "$HELD_LIB/lib/pr-opening-hold.tsv"
reset_state; new_tx
ci_review
GATE="$HELD_LIB/review-before-pr-gate.sh"
fire "$CIR" "$CI_CREATE"
GATE="$GATE_WHOLE"
check_eq "the same head, where the list holds this repository under another name, opens" "0" "$rc"
check "and the opening says that it was not held, and why, so a renamed repository is not let through in silence" "NOT HELD: acme/sprocket has no line in the list of repositories whose hold is on" "$out"
check "beside what was not run" "NOT RUN BEFORE OPENING: ci.yml runs on pull requests" "$out"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
