#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh, sections 5 to 8 and the opening check: the reader by itself,
# the order the orchestrate skill and the rule files set (review, then the first push, then the
# opening), the nudge of review-after-pr-nudge.sh, a library function never run past unloaded, and
# the opening check's record, read first where the repository has whole repository checks
# (claude-config#4358, #5136).
#
# A fake claude and a fake gh stand in for the real ones, and every transcript is one this suite
# writes in the shapes measured from real session records (the measurement is in the gate's
# header), so nothing here reaches the network, Dan's reviews or a real session's record.
#
# The gate's checks are spread over six suites, each a run of its sections in their order, so that
# none is a long pole held against run-all-tests.sh's cost ceiling (L315, claude-config#3575,
# #5630). Each section keeps its number, so "section N" in a comment names the section of that
# number in whichever suite holds it. The world they run the gate in (the fake claude and gh, the
# clock and sleep, the repository, the transcripts, the counters, fire and reset_state) is
# lib/review-before-pr-gate-harness.sh, the one place every one of them takes it from.
#
# A receive runs a suite when it names a file the receive changed, so each of the six names the
# gate and what it and that world read: hooks/review-before-pr-gate.sh,
# hooks/lib/ai-review-common.sh, hooks/lib/brace-pair.sh, hooks/lib/drafts_until_turn.py,
# hooks/lib/gate-budget.sh, hooks/lib/hook-notice.sh, hooks/lib/merge-target.sh,
# hooks/lib/merge-when-ready.sh, hooks/lib/pr-opening-check.sh, hooks/lib/pr-opening.sh,
# hooks/lib/pr-review.sh, hooks/lib/review-agents.py, hooks/lib/session_record.py,
# hooks/lib/shell-words.py, hooks/lib/hang-wait.sh, hooks/lib/fifo-gate.sh,
# hooks/lib/fake-claude-stream.py, hooks/lib/review-runners-done.sh, hooks/pr-review-push-gate.sh
# and .claude/drafts-until-turn.json. These names are what the suite picker reads, so they stay
# here as written.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || { echo "FAIL: lib/review-before-pr-gate-harness.sh could not be read, so this suite has no world to run the gate in"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

# ===========================================================================================
# 5. The reader by itself: its exit code is the answer.
# ===========================================================================================
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
judged="$(python3 "$AGENTS" judge --transcript "$TX" --branch feat/sync)"; jrc=$?
check_eq "the reader exits 3 while a declared review holds" "3" "$jrc"
check "and prints the state first" "running	" "$judged"
judged="$(python3 "$AGENTS" judge --transcript "$TX" --branch fix/other)"; jrc=$?
check_eq "the reader exits 0 with nothing held" "0" "$jrc"
python3 "$AGENTS" judge --transcript "$WORKDIR/nope.jsonl" --branch feat/sync >/dev/null 2>&1; jrc=$?
check_eq "the reader exits 4 on a transcript it cannot open" "4" "$jrc"
# --within is what the gate has left for waits (claude-config#4715). With none, a call the record
# does not hold is not waited for and is said as not read; with plenty, every wait is taken.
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

# ===========================================================================================
# 6. R7. The order the skill and the rule files set: review, then the first push, then the opening.
# ===========================================================================================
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
  # The opening check passes one commit, and the gate opens only on the commit origin holds, so
  # the check runs on the reviewed branch and its pass is what gets pushed.
  check_at="$(line_of "$SKILL" 'Run the opening check of the branch')"
  [ -n "$check_at" ] && [ -n "$review_at" ] && [ -n "$push_at" ] && [ "$review_at" -lt "$check_at" ] && [ "$check_at" -lt "$push_at" ] && ok \
    || bad "R7 the orchestrate skill runs the opening check after its review and before its push (review '$review_at', check '$check_at', push '$push_at')"
  grep -qF -- 'bash ~/.claude/hooks/lib/pr-opening-check.sh --dir <worktree path>' "$SKILL" && ok \
    || bad "R7 the orchestrate skill names the command that runs the opening check"
  # Asked of the file, never by comparing its whole text: a failure then says one line, not the file.
  grep -qF -- 'REVIEWS BRANCH: <branch>' "$SKILL" && ok || bad "R7 a reviewer's brief carries the line the gate reads"
  grep -qF -- 'Push your branch.' "$RULES" && bad "R7 the agent rules no longer tell a builder to push its branch" || ok
  grep -qF -- 'Do not push' "$RULES" && ok || bad "R7 the agent rules tell a builder to hand back without pushing"
  grep -qF -- 'Review before the first push' "$GLOBAL" && ok || bad "R7 the global rules put every review before the first push"
else
  bad "R7 the orchestrate skill, its agent rules or the global rules are not beside this suite, so the order was not read"
fi

# ===========================================================================================
# 7. R24. The nudge: a review agent started on a branch whose pull request is already open is
# told, as context and never as a refusal, that the review should have come first.
# ===========================================================================================
NUDGE="$DIR/review-after-pr-nudge.sh"
agent_payload(){ # <cwd> <brief> [tool name]
  python3 -c 'import json,sys
print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":sys.argv[3],
  "transcript_path":sys.argv[4],"tool_use_id":"toolu_nudge",
  "tool_input":{"description":"Review of the sync fix","prompt":sys.argv[2],"run_in_background":True}}))' "$1" "$2" "${3:-Agent}" "$TX"
}
nudge(){ # <cwd> <brief> [tool name] -> rc, out, err, gh_asked (the pr list calls made)
  : > "$FAKE_LOG/gh-calls"
  agent_payload "$@" | bash "$NUDGE" > "$OUT" 2> "$ERR"; rc=$?
  out="$(cat "$OUT")"; err="$(cat "$ERR")"
  gh_asked="$(grep '^pr list' "$FAKE_LOG/gh-calls" 2>/dev/null)"
}
pr_json(){ # <number> <head> <state> [cross repository: true|false]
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
  # gh hangs until the hold file goes, which nothing here removes before the nudge returns, so
  # only the nudge's own bound can end the wait before the hang ceiling.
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

# ===========================================================================================
# 8. A library function is never run past unloaded. Each function of another library that the
# gate, the nudge or lib/pr-opening.sh calls is checked as loaded, so a library of another version,
# or the fallback standing in for a missing one, is said instead of failing as an unknown command
# whose empty answer reads as nothing to hold.
# ===========================================================================================
lib_calls_unchecked(){ # <file> [the variable naming what the file needs]: each unchecked call, one a line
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
# The scan itself, seen to fail: a call nothing checks is named.
printf '%s\n' 'declare -F po_checkout_slug >/dev/null || exit 0' 'po_checkout_slug "$cwd" ""' 'hook_context_json PreToolUse "$said"' > "$WORKDIR/unchecked.sh"
check_eq "the scan names a call that nothing checks" "hook_context_json" "$(lib_calls_unchecked "$WORKDIR/unchecked.sh")"

# The nudge with lib/hook-notice.sh gone: the fallback says only the notice, so the nudge says it
# did not run, and never drops its advice in silence.
NOTICELESS="$WORKDIR/hooks-noticeless"; mkdir -p "$NOTICELESS"
cp "$NUDGE" "$NOTICELESS/"; cp -RL "$DIR/lib" "$NOTICELESS/lib"; rm -f "$NOTICELESS/lib/hook-notice.sh"
NUDGE_WHOLE="$NUDGE"; NUDGE="$NOTICELESS/review-after-pr-nudge.sh"
FAKE_GH_LIST="$OPEN_PR" nudge "$REPO" "$BRIEF"
NUDGE="$NUDGE_WHOLE"
check_eq "the nudge with lib/hook-notice.sh gone never refuses" "0" "$rc"
check "and says it did not run" "review-after-pr-nudge did not run" "$out"
check "naming the library" "hook-notice.sh" "$out"
check_not "and no unknown command is run past" "command not found" "$err"

# The gate with a push-scope.sh of another version, one without ps_runs_gh: the shared reading of
# an opening runs through it, and without it every command reads as no opening.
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

# po_opening_words itself, read through the same libraries: it answers 2, with no opening, while
# a function it reads through is missing.
po_rc="$( { . "$DIR/lib/merge-target.sh" && . "$DIR/lib/pr-opening.sh"; } 2>/dev/null || exit 9
  unset -f mt_command_segments; po_opening_words "gh pr create --fill" 2>/dev/null; printf '%s %s' "$?" "${PO_CREATES:-}")"
check_eq "po_opening_words answers 2 and no opening while mt_command_segments is missing" "2 0" "$po_rc"

# ===========================================================================================
# The opening check of the head (claude-config#5136). In a repository that has whole repository
# checks, a head with no pass recorded by lib/pr-opening-check.sh is refused, before any review is
# asked. The records are written here through the library's own recorder, signed as that command
# signs them, in the shape it writes; its own suite, test-pr-opening-check.sh, holds what it writes
# and when. Every case above runs in a repository with no such checks, and none of them is asked
# for a record.
# ===========================================================================================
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
# The same lines put where the recorder would put them, by hand.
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

# The base moved, as this checkout last fetched it, to a commit that changes what the branch changes.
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

# The clean review of the checked head, for the three openings below.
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

# The same pass, origin holding the head, for a pull request that names another base.
reset_state; new_tx
oc_record "$(oc_pass)"
fire "$OCR" 'gh pr create --base release --title "Gadget fix" --body-file body.md'
check_eq "a pass made against main, for a pull request that names another base, is refused" "2" "$rc"
check "as a check not passed, naming the base the pass was made against" "CHECK NOT PASSED: The opening check passed on $OC_SHORT against origin/main" "$err"
check "and the command that runs the check against the base named" "--base release" "$err"
check_eq "and no lessons review was started for it" "0" "$(calls)"

# No base named, on a branch whose gh-merge-base setting names one: gh opens the pull request on
# that base, so the pass made against main is not one for it. The record names another branch,
# so the setting read is that of the branch this command opens from, which the gate hands on.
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

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
