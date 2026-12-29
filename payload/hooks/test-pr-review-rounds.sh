#!/usr/bin/env bash
# send-gate: scans hooks/lib/ai-review-run.py hooks/lib/ar-review-diff.sh hooks/lib/review-answered.py
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/pr-review-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/pr-review-harness.sh is missing, so there is no reviewer to stand in for claude and no repository to review. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

prv_later_state

AV_MINOR1='App/Sync.swift:1: the comment says seconds but the value is milliseconds (L118). Should be: say milliseconds. [severity: minor]'
AV_MINOR2='README.md:3: the heading still names the old behaviour (L11). Should be: name the new one. [severity: minor]'
AV_MAJOR='App/Sync.swift:2: deleteEvent swallows the error createEvent reports (L215). Should be: report it the same way. [severity: major]'
AV_CRIT='App/Sync.swift:2: the token is written to the log (L222). Should be: never log it. [severity: critical]'
AV_NONE='App/Sync.swift:3: the retry never ends (L524). Should be: bound it.'
AV_ODD='App/Sync.swift:3: the retry never ends (L524). Should be: bound it. [severity: low]'
AV_MID='App/Sync.swift:3: says [severity: minor] in passing (L1). Should be: x. [severity: major]'
av_review(){
  local n="$1"; shift
  mkdir -p "$AI_REVIEW_STATE_DIR"
  { printf 'repo=repo\nbranch=feat/sync\nsha=%s\nstarted=1\nfinished=%s\nstatus=ok\nkind=pr\nfindings=%s\n\n' "$HEAD_SHA" "$RANDOM$RANDOM" "$n"
    [ "$#" -gt 0 ] && printf '%s\n' "$@"; } > "$(final_of "$HEAD_SHA")"
}
av_check(){ prr check --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync "$@"; }
av_after(){ awk '/Advisory, minor findings/ { on = 1 } on' <<<"$1"; }
av_before(){ awk '/Advisory, minor findings/ { exit } { print }' <<<"$1"; }
json_field(){ python3 -c 'import json,sys
try:
    v = json.loads(sys.stdin.read())
except ValueError:
    v = {}
for k in sys.argv[1].split("."):
    v = v.get(k, "") if isinstance(v, dict) else ""
print(v)' "$1"; }
av_pr(){ printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"; }

reset_state; av_pr
av_review 2 "$AV_MINOR1" "$AV_MINOR2"
out="$(av_check)"; rc=$?
check_eq "#1356 a review with only minor findings allows the merge" "0" "$rc"
check "#1356 and prints them as advisory" "Advisory, minor findings" "$out"
check "#1356 saying they need no fix round" "need no fix round" "$out"
check "#1356 the first minor finding is shown" "$AV_MINOR1" "$(av_after "$out")"
check "#1356 and the second" "$AV_MINOR2" "$(av_after "$out")"
check_not "#1356 with no read key" "PR_REVIEW_READ=" "$out"
check_not "#1356 and no refusal" "Refusing" "$out"
[ -e "$(final_of "$HEAD_SHA").acknowledged" ] && bad "#1356 an advisory allow records nothing as read" || ok
out="$(av_check --gate push)"; rc=$?
check_eq "#1356 and allows a push the same way" "0" "$rc"
check "#1356 in the push's words" "do not stop the push" "$out"
gout="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1356 the merge gate allows a merge with only minor findings" "0" "$rc"
check "#1356 handing the advisory to the session" "$AV_MINOR1" "$(json_field hookSpecificOutput.additionalContext <<<"$gout")"
check_eq "#1356 as a PreToolUse output" "PreToolUse" "$(json_field hookSpecificOutput.hookEventName <<<"$gout")"
check "#1356 and showing it to Dan" "$AV_MINOR2" "$(json_field systemMessage <<<"$gout")"
check_eq "#1356 deciding nothing for the merge itself" "" "$(json_field hookSpecificOutput.permissionDecision <<<"$gout")"
printf '%s' "$gout" | python3 "$DIR/lib/hook-output.py" --payload >/dev/null 2>&1 \
  && ok || bad "#1356 the advisory allow is an output shape Claude Code accepts: $gout"
av_review 0
gout="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1356 control: a clean review allows" "0" "$rc"
check "#1356 control: and says so in plain words" "pr-review-gate: The lessons review" "$gout"
check_not "#1356 control: with no advisory" "Advisory" "$gout"

reset_state; av_pr
av_review 3 "$AV_MINOR1" "$AV_MAJOR" "$AV_MINOR2"
out="$(av_check)"; rc=$?
check_eq "#1356 a major finding beside minor ones still refuses" "1" "$rc"
check "#1356 counting only the one to fix" "with 1 finding." "$out"
check "#1356 the major one is shown to fix" "$AV_MAJOR" "$(av_before "$out")"
check_not "#1356 above the advisory, no minor one" "$AV_MINOR1" "$(av_before "$out")"
check "#1356 the minor ones are listed apart as advisory" "$AV_MINOR1" "$(av_after "$out")"
check "#1356 both of them" "$AV_MINOR2" "$(av_after "$out")"
check_not "#1356 and the major one is not among them" "$AV_MAJOR" "$(av_after "$out")"
gout="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1356 the merge gate refuses it too" "2" "$rc"
gk="$(key_in "$gout")"
[ -n "$gk" ] && ok || bad "#1356 the refusal carries a read key: $gout"
out="$(fire_gate "PR_REVIEW_READ=$gk gh pr merge 7 --squash")"; rc=$?
check_eq "#1356 and the key covers the review as a whole" "0" "$rc"

for c in "critical|$AV_CRIT" "no severity|$AV_NONE" "an unknown severity|$AV_ODD" "minor only mid line|$AV_MID"; do
  reset_state
  av_review 2 "$AV_MINOR1" "${c#*|}"
  out="$(av_check)"; rc=$?
  check_eq "#1356 a finding with ${c%%|*} still refuses" "1" "$rc"
  check "#1356 and is shown to fix, with ${c%%|*}" "${c#*|}" "$(av_before "$out")"
  check "#1356 the minor one beside it stays advisory, with ${c%%|*}" "$AV_MINOR1" "$(av_after "$out")"
done
reset_state
av_review 2 "$AV_MINOR1"
out="$(av_check)"; rc=$?
check_eq "#1356 a recorded finding no line accounts for blocks" "1" "$rc"
reset_state
av_review 1 "$AV_MINOR1 [review harness: not placed, it quoted no line, so line 1 is the reviewer's own number, unchecked]"
out="$(av_check)"; rc=$?
check_eq "#1356 a minor finding carrying the runner's placement mark stays advisory" "0" "$rc"
check "#1356 and is shown with its mark" "review harness: not placed" "$(av_after "$out")"
reset_state
av_review 1 "$AV_MAJOR [review harness: not placed, it quoted no line, so line 2 is the reviewer's own number, unchecked]"
out="$(av_check)"; rc=$?
check_eq "#1356 control: a major finding carrying the same mark still blocks" "1" "$rc"

pushes_json(){
  python3 - "$@" > "$FAKE_LOG/pushes-$1.json" <<'PY'
import json, sys
s = sys.argv[2:]
nodes = [{"beforeCommit": {"oid": s[i]}, "afterCommit": {"oid": s[i + 1]}} for i in range(0, len(s) - 1, 2)]
print(json.dumps({"data": {"repository": {"pullRequest": {"timelineItems": {"nodes": nodes}}}}}))
PY
}
pushes_reads(){ local n; n="$(grep -c HeadRefForcePushedEvent "$FAKE_LOG/gh-calls" 2>/dev/null)"; printf '%s' "${n:-0}"; }
G remote set-url origin https://github.com/fixture/app.git
G config url."$ORIGIN".insteadOf https://github.com/fixture/app.git

reset_state
G checkout -q -b feat/rebased-old main
seq 1 30 | sed 's/^/ro line /' > "$REPO/App/Ro.swift"
G add App/Ro.swift
G commit -q -m "add ro"
RO_A="$(G rev-parse HEAD)"
rw_start "$RO_A" feat/rebased-old 101 "$(claim_of App/Ro.swift first)"
G checkout -q main
printf 'main again\n' > "$REPO/Main2.txt"
G add Main2.txt
G commit -q -m "main moves on again"
G checkout -q feat/rebased-old
G rebase -q main
RO_B="$(G rev-parse HEAD)"
G merge-base --is-ancestor "$RO_A" "$RO_B" && bad "#1360 fixture: the rebased head must not descend from the earlier one"
RO_ANSWER="OWNER|2099-01-01T10:00:00Z|Lessons review (head ${RO_A:0:7}):"$'\n\n'"1. Ro.swift:14: not a defect. The caller logs the error, see Log.swift."
pr_json 101 OPEN feat/rebased-old "Adds ro." "$RO_ANSWER"
rw_start "$RO_B" feat/rebased-old 101 "$(claim_of App/Ro.swift again)"$'\n'"$(claim_of App/Ro.swift other)"
pushes_json 102 "$RO_A" "$RO_B"
out="$(rw_check "$RO_B" feat/rebased-old 101)"; rc=$?
check_eq "#1360 a force push recorded for another pull request ties nothing to this one" "1" "$rc"
check_not "#1360 so the older form answer to the head before the rebase answers nothing" "not counted" "$out"
rm -f "$FAKE_LOG/pushes-102.json"
pushes_json 101 "$RO_A" "$RO_B"
out="$(FAKE_PUSHES_FAIL='HTTP 502: Bad Gateway (https://api.github.com/graphql)' rw_check "$RO_B" feat/rebased-old 101)"; rc=$?
check_eq "#1360 when GitHub's record of the force pushes cannot be read nothing is taken as answered" "1" "$rc"
check_not "#1360 so nothing is called answered" "not counted" "$out"
check "#1360 saying why" "HTTP 502: Bad Gateway" "$out"
check "#1360 and what it means" "force pushed from could not be read" "$out"
before="$(pushes_reads)"
out="$(rw_check "$RO_B" feat/rebased-old 101)"; rc=$?
check_eq "#1360 a rebased branch with a new finding beside the answered one still refuses" "1" "$rc"
check "#1360 the repeat of a finding answered in the older form before the rebase is shown as answered" "$(claim_of App/Ro.swift again)" "$(answered_of "$out")"
check_not "#1360 and not among the new" "$(claim_of App/Ro.swift again)" "$(new_of "$out")"
check "#1360 naming the review of the head before the rebase" "the review of ${RO_A:0:7}" "$(answered_of "$out")"
check "#1360 a different claim at the same lines is new" "$(claim_of App/Ro.swift other)" "$(new_of "$out")"
check_eq "#1360 GitHub's record of the force pushes is read once" "$((before + 1))" "$(pushes_reads)"
pr_json 101 OPEN feat/rebased-old "Adds ro." "NONE|2099-01-01T10:00:00Z|Lessons review (head ${RO_A:0:7}):"$'\n\n'"1. Ro.swift:14: not a defect."
out="$(rw_check "$RO_B" feat/rebased-old 101)"
check_not "#1360 an older form answer by somebody without write access answers nothing after a rebase" "not counted" "$out"
pr_json 101 OPEN feat/rebased-old "Adds ro." "$RO_ANSWER"
awk 'NR == 14 { print "ro line 14 rewritten"; next } { print }' "$REPO/App/Ro.swift" > "$WORKDIR/ro.tmp" && mv "$WORKDIR/ro.tmp" "$REPO/App/Ro.swift"
G commit -q -am "rewrite the answered line"
RO_C="$(G rev-parse HEAD)"
rw_start "$RO_C" feat/rebased-old 101 "$(claim_of App/Ro.swift again)"
out="$(rw_check "$RO_C" feat/rebased-old 101)"; rc=$?
check_eq "#1360 a repeat at lines changed since the head before the rebase is new" "1" "$rc"
check_not "#1360 and is not called answered" "not counted" "$out"
before="$(pushes_reads)"
G commit -q --allow-empty -m "another head"
RO_D="$(G rev-parse HEAD)"
rw_start "$RO_D" feat/rebased-old 101 "$(claim_of App/Ro.swift other)"
out="$(rw_check "$RO_D" feat/rebased-old 101)"
check_eq "#1360 a finding no earlier head raised reads nothing from GitHub" "$before" "$(pushes_reads)"

reset_state
OTHER="$WORKDIR/other"
git clone -q --no-local "$ORIGIN" "$OTHER" 2>/dev/null
O(){ git -C "$OTHER" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
O checkout -q -b feat/far origin/main
seq 1 30 | sed 's/^/fa line /' > "$OTHER/App/Fa.swift"
O add App/Fa.swift
O commit -q -m "add fa"
FA_A="$(O rev-parse HEAD)"
O push -q origin feat/far 2>/dev/null
O commit -q --amend -m "add fa, reworded"
FA_B="$(O rev-parse HEAD)"
O push -q -f origin feat/far 2>/dev/null
G fetch -q origin feat/far:refs/remotes/origin/feat/far
G checkout -q -b feat/far origin/feat/far
G cat-file -e "$FA_A^{commit}" 2>/dev/null && bad "#1360 fixture: this checkout must not hold the head the other Mac answered at"
FA_ANSWER="OWNER|2099-01-01T10:00:00Z|Lessons review at ${FA_A:0:7}, from the review on the work MacBook:"$'\n\n'"> $(claim_of App/Fa.swift first)"$'\n\n'"Not a defect: the caller logs it."
pr_json 103 OPEN feat/far "Adds fa." "$FA_ANSWER"
rw_start "$FA_B" feat/far 103 "$(claim_of App/Fa.swift again)"$'\n'"$(claim_of App/Fa.swift other)"
pushes_json 104 "$FA_A" "$FA_B"
out="$(rw_check "$FA_B" feat/far 103)"; rc=$?
check_eq "#1360 a quoted head GitHub records only for another pull request answers nothing" "1" "$rc"
check_not "#1360 so nothing is called answered" "not counted" "$out"
check "#1360 saying the quoted head could not be read" "${FA_A:0:7}" "$out"
check "#1360 and why" "does not record as a head this pull request was force pushed from" "$out"
rm -f "$FAKE_LOG/pushes-104.json"
pushes_json 103 "$FA_A" "$FA_B"
out="$(FAKE_PUSHES_FAIL='HTTP 401: Bad credentials (https://api.github.com/graphql)' rw_check "$FA_B" feat/far 103)"; rc=$?
check_eq "#1360 when the force pushes cannot be read a quote of an unfetched head answers nothing" "1" "$rc"
check "#1360 saying why" "HTTP 401: Bad credentials" "$out"
out="$(GIT_ALLOW_PROTOCOL=ext rw_check "$FA_B" feat/far 103)"; rc=$?
check_eq "#1360 when the quoted head cannot be fetched the finding is new" "1" "$rc"
check_not "#1360 so nothing is called answered" "not counted" "$out"
check "#1360 saying it could not be fetched" "could not be fetched" "$out"
pr_json 103 OPEN feat/far "Adds fa." "NONE|2099-01-01T10:00:00Z|Lessons review at ${FA_A:0:7}:"$'\n\n'"> $(claim_of App/Fa.swift first)"$'\n\n'"Not a defect."
out="$(rw_check "$FA_B" feat/far 103)"
check_not "#1360 a stranger's quote of an unfetched head answers nothing" "not counted" "$out"
G cat-file -e "$FA_A^{commit}" 2>/dev/null && bad "#1360 a stranger's quote fetched nothing"
pr_json 103 OPEN feat/far "Adds fa." "$FA_ANSWER"
out="$(rw_check "$FA_B" feat/far 103)"; rc=$?
check_eq "#1360 with a new finding beside the one quoted at an unfetched head the merge still refuses" "1" "$rc"
check "#1360 a finding quoted at a head this checkout never fetched is shown as answered" "$(claim_of App/Fa.swift again)" "$(answered_of "$out")"
check_not "#1360 and not among the new" "$(claim_of App/Fa.swift again)" "$(new_of "$out")"
check "#1360 naming the head the answer quoted it at" "${FA_A:0:7}" "$(answered_of "$out")"
check "#1360 a different claim at the quoted lines is new" "$(claim_of App/Fa.swift other)" "$(new_of "$out")"
G cat-file -e "$FA_A^{commit}" 2>/dev/null || bad "#1360 the quoted head was fetched by its full name"

reset_state
G checkout -q -b feat/renamed-old main
seq 1 30 | sed 's/^/rn line /' > "$REPO/App/Rn.swift"
G add App/Rn.swift
G commit -q -m "add rn"
RN_A="$(G rev-parse HEAD)"
rw_start "$RN_A" feat/renamed-old 97 "$(claim_of App/Rn.swift first)"
G checkout -q -b feat/renamed-new
printf 'renamed\n' > "$REPO/App/Renamed.txt"
G add App/Renamed.txt
G commit -q -m "renamed"
RN_B="$(G rev-parse HEAD)"
RN_ANSWER="OWNER|2099-01-01T10:00:00Z|Lessons review (head ${RN_A:0:7}):"$'\n\n'"1. Rn.swift:14: not a defect. The caller logs the error, see Log.swift."
pr_json 96 OPEN feat/renamed-new "Replaces #97, closed when its branch was renamed. Closes #5."
PRJ_FILES=App/Rn.swift pr_json 97 CLOSED feat/renamed-old "The first try." "$RN_ANSWER"
rw_start "$RN_B" feat/renamed-new 96 "$(claim_of App/Rn.swift again)"$'\n'"$(claim_of App/Rn.swift other)"
out="$(rw_check "$RN_B" feat/renamed-new 96)"; rc=$?
check_eq "#1360 with a new finding beside one answered on a replaced pull request of another branch, still refused" "1" "$rc"
check "#1360 a finding answered on the earlier pull request of another branch this one names is shown as answered" "$(claim_of App/Rn.swift again)" "$(answered_of "$out")"
check_not "#1360 and not among the new" "$(claim_of App/Rn.swift again)" "$(new_of "$out")"
check "#1360 saying on which pull request" "on #97" "$(answered_of "$out")"
check "#1360 a different claim at the same lines is new" "$(claim_of App/Rn.swift other)" "$(new_of "$out")"
PRJ_FILES=App/Rn.swift pr_json 97 MERGED feat/renamed-old "The first try." "$RN_ANSWER"
out="$(rw_check "$RN_B" feat/renamed-new 96)"
check_not "#1360 a named pull request of another branch that merged answers nothing" "not counted" "$out"
PRJ_FILES=App/Else.swift pr_json 97 CLOSED feat/renamed-old "The first try." "$RN_ANSWER"
out="$(rw_check "$RN_B" feat/renamed-new 96)"
check_not "#1360 a named pull request of another branch whose files do not overlap answers nothing" "not counted" "$out"
PRJ_FILES=App/Rn.swift pr_json 97 OPEN feat/renamed-old "The first try." "$RN_ANSWER"
out="$(rw_check "$RN_B" feat/renamed-new 96)"
check_not "#1360 a named pull request of another branch still open answers nothing" "not counted" "$out"
PRJ_FILES=App/Rn.swift pr_json 97 CLOSED feat/renamed-old "The first try." "$RN_ANSWER"
pr_json 96 OPEN feat/renamed-new "Adds rn again. Closes #97."
out="$(rw_check "$RN_B" feat/renamed-new 96)"
check_not "#1360 a pull request of another branch named only as what this one closes answers nothing" "not counted" "$out"
runners_done || bad "#1360 a runner was still going at the end"
G config --unset url."$ORIGIN".insteadOf
G remote set-url origin "$ORIGIN"
G checkout -q feat/sync

reset_state
G checkout -q -b feat/rounds main
ROUNDS_MAIN="$(G rev-parse main)"
seq 1 30 | sed 's/^/rounds line /' > "$REPO/App/Rounds.swift"
mkdir -p "$REPO/Docs"
printf 'early note one\nearly note two\n' > "$REPO/Docs/Early.md"
G add App/Rounds.swift Docs/Early.md
G commit -q -m "add rounds"
RF1='App/Rounds.swift:5: the fifth line swallows the decoding error (L10). Should be: throw it. [severity: major]'
RF2='App/Rounds.swift:12: the twelfth line hides a failed save (L11). Should be: say it failed. [severity: major]'
RF3='App/Rounds.swift:25: the retry loop has no bound (L524). Should be: bound it. [severity: major]'
RF4='App/Rounds.swift:18: the eighteenth line copies the twelfth (L30). Should be: share one helper. [severity: major]'
RMIN='App/Rounds.swift:8: the comment says seconds (L118). Should be: say milliseconds. [severity: minor]'
rq(){ printf '%s\nQuote: rounds line %s' "$1" "$2"; }
rd_pr(){ local n="$1"; shift; pr_json "$n" OPEN feat/rounds "Rounds." "$@"; cp "$FAKE_LOG/pr-view-$n.json" "$FAKE_LOG/pr-view.json"; }
rd_next(){ printf 'appended in round %s\n' "$1" >> "$REPO/App/Rounds.swift"; G commit -q -am "round $1"; }
rd_start(){
  local h="$1" f="$2"; shift 2
  FAKE_CLAUDE_OUT="$f" prr start --dir "$REPO" --sha "$h" --base-ref main --branch feat/rounds "$@" > "$WORKDIR/rd-start.out"
  wait_final "$h" || bad "#1358 the review of ${h:0:7} finished"
}
rd_check(){ prr check --dir "$REPO" --sha "$1" --base-ref main --branch feat/rounds --gate push; }
step_of(){ grep -F 'Step back' <<<"$1"; }
list_of(){ awk '/FILES THIS PUSH CHANGED/ { on = 1 } on { print } /END OF FILE LIST/ { exit }' <<<"$1"; }
ANS_R1="OWNER|2099-01-01T10:00:00Z|Lessons review (head HEADR1):"$'\n\n'"1. Rounds.swift:5: not a defect, the caller reports it."

rd_pr 91
R1="$(G rev-parse HEAD)"
rd_start "$R1" "$(rq "$RF1" 5)"
out="$(rd_check "$R1")"; rc=$?
check_eq "#1358 round 1 refuses on its finding as before" "1" "$rc"
check_not "#1358 and does not ask to step back" "Step back" "$out"
rd_next 2; R2="$(G rev-parse HEAD)"
rd_start "$R2" "No issues found."
out="$(rd_check "$R2")"; rc=$?
check_eq "#1358 a clean review allows" "0" "$rc"
rd_next 3; R3="$(G rev-parse HEAD)"
rd_start "$R3" "$(rq "$RMIN" 8)"
out="$(rd_check "$R3")"; rc=$?
check_eq "#1358 a review with only minor findings allows" "0" "$rc"
check "#1358 (produced: as advisory)" "Advisory, minor findings" "$out"
rd_pr 91 "${ANS_R1/HEADR1/${R1:0:7}}"
rd_next 4; R4="$(G rev-parse HEAD)"
rd_start "$R4" "$(rq "$RF1" 5)"
out="$(rd_check "$R4")"; rc=$?
check_eq "#1358 a review whose only finding was answered allows" "0" "$rc"
check "#1358 (produced: as answered)" "so none is new" "$out"
rd_next 5; R5="$(G rev-parse HEAD)"
rd_start "$R5" "$(rq "$RF2" 12)"
out="$(rd_check "$R5")"; rc=$?
check_eq "#1358 round 2 refuses" "1" "$rc"
check_not "#1358 a clean, a minor only and an answered only review are not rounds, so round 2 does not ask to step back" "Step back" "$out"
rd_next 6; R6="$(G rev-parse HEAD)"
rd_start "$R6" "$(rq "$RF3" 25)"
s6in="$(cat "$FAKE_LOG/stdin")"
check "#1358 the third round's review still reads the whole branch" "+++ b/Docs/Early.md" "$s6in"
check_not "#1358 not only the change since the last reviewed head" "ONLY WHAT CHANGED SINCE" "$s6in"
out="$(rd_check "$R6")"; rc=$?
check_eq "#1358 round 3 refuses exactly as a round always has" "1" "$rc"
check "#1358 and asks to step back" "Step back" "$out"
check "#1358 naming the round" "round 3 of" "$(step_of "$out")"
check "#1358 and reconsider the approach" "reconsider the approach" "$(step_of "$out")"
check "#1358 naming the first round" "${R1:0:7}" "$(step_of "$out")"
check "#1358 and the second" "${R5:0:7}" "$(step_of "$out")"
for h in "$R2" "$R3" "$R4"; do
  check_not "#1358 a review that stopped nothing is not named as a round: ${h:0:7}" "${h:0:7}" "$(step_of "$out")"
done
check "#1358 the findings to fix are still shown" "the retry loop has no bound" "$out"
rk="$(key_in "$out")"
[ -n "$rk" ] && ok || bad "#1358 the refusal still carries its read key: $out"
out="$(rd_check "$R6")"
check "#1358 checking the same review again is the same round, not a fourth" "round 3 of" "$(step_of "$out")"
out="$(PR_REVIEW_READ="$(key_in "$out")" rd_check "$R6")"; rc=$?
check_eq "#1358 the read key still lets it through: stepping back is guidance, never a new block" "0" "$rc"

rd_next 7; R7="$(G rev-parse HEAD)"
rd_start "$R7" "$(rq "$RF4" 18)"
sout="$(cat "$WORKDIR/rd-start.out")"
s7in="$(cat "$FAKE_LOG/stdin")"
check "#1358 the fourth round's review reads only the changes since the last reviewed head" "the changes since ${R6:0:7}" "$sout"
check "#1358 its input says so" "ONLY WHAT CHANGED SINCE ${R6:0:7}" "$s7in"
check "#1358 and is given that change" "+appended in round 7" "$s7in"
check_not "#1358 and not a change an earlier round read" "+appended in round 6" "$s7in"
check_not "#1358 nor a file only an earlier round changed" "+++ b/Docs/Early.md" "$s7in"
check "#1358 which the file list still names, as read by the earlier reviews" "Docs/Early.md"$'\t'"(changed by this branch before ${R6:0:7}" "$(list_of "$s7in")"
check "#1358 the earlier findings are still given as history" "EARLIER REVIEWS OF THIS PULL REQUEST" "$s7in"
check "#1358 with what the third round raised" "the retry loop has no bound" "$s7in"
check "#1358 and what the first raised" "the fifth line swallows the decoding error" "$s7in"
check_eq "#1358 the review records the head it read from" "$R6" "$(meta "$(final_of "$R7")" since)"
check_eq "#1358 and the branch's base, which it and the earlier rounds cover together" "$(G merge-base main "$R7")" "$(meta "$(final_of "$R7")" base)"
out="$(rd_check "$R7")"; rc=$?
check_eq "#1358 round 4 refuses on its finding" "1" "$rc"
check "#1358 and asks to step back again" "round 4 of" "$(step_of "$out")"
check "#1358 saying what this review read" "the changes since ${R6:0:7}" "$out"
check_not "#1358 never claiming the whole branch" "review of the whole branch" "$out"
check "#1358 the finding it raised is shown" "the eighteenth line copies the twelfth" "$out"

rd_pr 91 "${ANS_R1/HEADR1/${R1:0:7}}" "OWNER|2099-01-01T11:00:00Z|Lessons review (head ${R6:0:7}):"$'\n\n'"1. Rounds.swift:25: bounded by the caller's own timeout."
rd_next 8; R8="$(G rev-parse HEAD)"
rd_start "$R8" "$(rq "$RF3" 25)"
check "#1358 (produced: the fifth review is narrowed too)" "ONLY WHAT CHANGED SINCE ${R7:0:7}" "$(cat "$FAKE_LOG/stdin")"
out="$(rd_check "$R8")"; rc=$?
check_eq "#1358 a narrowed review whose only finding was answered allows" "0" "$rc"
check "#1358 showing it as answered" "so none is new" "$out"

G commit -q --allow-empty -m "only words"
R9="$(G rev-parse HEAD)"
rd_start "$R9" "No issues found."
check "#1358 nothing changed since the last reviewed head: the whole branch is read, saying why" "nothing in the files this branch changes is different from ${R8:0:7}" "$(cat "$WORKDIR/rd-start.out")"
check "#1358 (whole: a file only an earlier round changed is shown)" "+++ b/Docs/Early.md" "$(cat "$FAKE_LOG/stdin")"
check_eq "#1358 and no narrowing is recorded" "" "$(meta "$(final_of "$R9")" since)"

G checkout -q main
printf '# fixture moved for the rebase\n' > "$REPO/README.md"
G commit -q -am "main moves before the rebase"
G checkout -q feat/rounds
G rebase -q main
RB="$(G rev-parse HEAD)"
rd_start "$RB" "$(rq "$RF4" 18)" --pr 91
sout="$(cat "$WORKDIR/rd-start.out")"
sbin="$(cat "$FAKE_LOG/stdin")"
check "#1358 a rebased branch's review says it reads the whole branch" "is not an ancestor of ${RB:0:7}" "$sout"
check "#1358 and why" "rebased or amended" "$sout"
check "#1358 (whole: a file only an earlier round changed is shown again)" "+++ b/Docs/Early.md" "$sbin"
check_not "#1358 not only the change since" "ONLY WHAT CHANGED SINCE" "$sbin"
check_eq "#1358 and no narrowing is recorded" "" "$(meta "$(final_of "$RB")" since)"
out="$(rd_check "$RB")"; rc=$?
check_eq "#1358 the rebased head's finding refuses" "1" "$rc"
check "#1358 the rounds before the rebase still count" "round 5 of" "$(step_of "$out")"

G checkout -q main
G branch -q -D feat/rounds
G checkout -q -b feat/rounds main
seq 1 30 | sed 's/^/rounds line /' > "$REPO/App/Rounds.swift"
G add App/Rounds.swift
G commit -q -m "rounds again"
RN="$(G rev-parse HEAD)"
rd_pr 95
rd_start "$RN" "$(rq "$RF1" 5)"
out="$(rd_check "$RN")"; rc=$?
check_eq "#1358 control: the reused name's finding refuses" "1" "$rc"
check_not "#1358 a branch name used again does not inherit another pull request's rounds" "Step back" "$out"
check_not "#1358 nor is its review narrowed" "ONLY WHAT CHANGED SINCE" "$(cat "$FAKE_LOG/stdin")"
runners_done || bad "#1358 a runner was still going at the end"
G checkout -q feat/sync
G branch -f main "$ROUNDS_MAIN"

prv_result
