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

reset_state
G checkout -q main
seq 1 60 | sed 's/^/shared line /' > "$REPO/App/Shared.swift"
G add App/Shared.swift
G commit -q -m "main adds a shared file"
G checkout -q -b feat/carry main
awk 'NR == 2 { print "shared line 2 changed by the branch"; next } { print }' "$REPO/App/Shared.swift" > "$WORKDIR/sh.tmp" && mv "$WORKDIR/sh.tmp" "$REPO/App/Shared.swift"
printf 'carry line\n' > "$REPO/App/Carry.swift"
G add App/Carry.swift App/Shared.swift
G commit -q -m "the branch's change"
C_A="$(G rev-parse HEAD)"
CF_A='App/Carry.swift:1: the carry line is vague (L11). Should be: precise. [severity: major]'
FAKE_CLAUDE_OUT="$CF_A" prr start --dir "$REPO" --sha "$C_A" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_A" || bad "#1280 the first review finished"
out="$(prr check --dir "$REPO" --sha "$C_A" --base-ref main --branch feat/carry)"
read_key="$(printf '%s\n' "$out" | sed -n 's/^ *PR_REVIEW_READ=\([0-9a-f]*\) .*/\1/p')"
[ -n "$read_key" ] || bad "#1280 the first review's refusal carried a read key"
PR_REVIEW_READ="$read_key" prr check --dir "$REPO" --sha "$C_A" --base-ref main --branch feat/carry >/dev/null; rc=$?
check_eq "#1280 the first review's findings were read" "0" "$rc"
G checkout -q main
printf '# fixture moved on for carry\n' > "$REPO/README.md"
G commit -q -am "main moves README again"
G checkout -q feat/carry
G merge -q --no-edit main
C_B="$(G rev-parse HEAD)"
before="$(calls)"
FAKE_CLAUDE_OUT='App/Carry.swift:1: A NEW WORDING POINT (L21). Should be: other words. [severity: major]' prr start --dir "$REPO" --sha "$C_B" --base-ref main --branch feat/carry >/dev/null
[ -e "$(final_of "$C_B")" ] && [ ! -e "$(final_of "$C_B").pending" ] && ok || bad "#1280 its head has a review at once, with nothing left running"
wait_final "$C_B" || bad "#1280 the carried review is there"
check_eq "#1280 an update that changed nothing the review reads runs no reviewer" "$before" "$(calls)"
check "#1280 the head's review is the earlier one, carried, saying so" "carried=$C_A" "$(cat "$(final_of "$C_B")" 2>/dev/null)"
check "#1280 with the findings it raised" "$CF_A" "$(cat "$(final_of "$C_B")" 2>/dev/null)"
check_not "#1280 and none a new run would have raised" "A NEW WORDING POINT" "$(cat "$(final_of "$C_B")" 2>/dev/null)"
out="$(prr check --dir "$REPO" --sha "$C_B" --base-ref main --branch feat/carry)"; rc=$?
check_eq "#1280 findings read on the earlier head stay read: the merge is not stopped again" "0" "$rc"
check "#1280 and the verdict names the head whose review it carries" "carried from the review of ${C_A:0:7}" "$out"
before="$(calls)"
FAKE_CLAUDE_OUT='No issues found.' prr restart --dir "$REPO" --sha "$C_B" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_B" || bad "#1280 the restarted review finished"
check_eq "#1280 a restart of a carried head runs the reviewer" "$((before + 1))" "$(calls)"
check_not "#1280 and carries nothing" "carried=" "$(cat "$(final_of "$C_B")" 2>/dev/null)"
reset_state
FAKE_CLAUDE_OUT="$CF_A" prr start --dir "$REPO" --sha "$C_A" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_A" || bad "#1280 the first review finished again"
prr start --dir "$REPO" --sha "$C_B" --base-ref main --branch feat/carry >/dev/null
out="$(prr check --dir "$REPO" --sha "$C_B" --base-ref main --branch feat/carry)"; rc=$?
check_eq "#1280 unread findings carried are still unread: refused" "1" "$rc"
check "#1280 showing them" "$CF_A" "$out"
read_key="$(printf '%s\n' "$out" | sed -n 's/^ *PR_REVIEW_READ=\([0-9a-f]*\) .*/\1/p')"
PR_REVIEW_READ="$read_key" prr check --dir "$REPO" --sha "$C_B" --base-ref main --branch feat/carry >/dev/null; rc=$?
check_eq "#1280 and their key reads them" "0" "$rc"
G checkout -q main
awk 'NR == 50 { print "shared line 50 changed on main"; next } { print }' "$REPO/App/Shared.swift" > "$WORKDIR/sh.tmp" && mv "$WORKDIR/sh.tmp" "$REPO/App/Shared.swift"
G commit -q -am "main changes the shared file"
G checkout -q feat/carry
G merge -q --no-edit main
C_C="$(G rev-parse HEAD)"
before="$(calls)"
FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$C_C" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_C" || bad "#1280 the review of the head main changed finished"
check_eq "#1280 an update that changed a file the review reads runs the reviewer" "$((before + 1))" "$(calls)"
check_not "#1280 and carries nothing" "carried=" "$(cat "$(final_of "$C_C")" 2>/dev/null)"
printf 'carry line two\n' >> "$REPO/App/Carry.swift"
G commit -q -am "more of the branch"
C_D="$(G rev-parse HEAD)"
before="$(calls)"
FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$C_D" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_D" || bad "#1280 the review of the branch's new commit finished"
check_eq "#1280 a new commit of the branch's own is reviewed" "$((before + 1))" "$(calls)"
G commit -q --allow-empty -m "Decline App/Carry.swift:1: the wording is intended"
C_E="$(G rev-parse HEAD)"
before="$(calls)"
FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$C_E" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_E" || bad "#1280 the review of the branch's empty commit finished"
check_eq "#1280 an empty commit of the branch's own is reviewed, not carried" "$((before + 1))" "$(calls)"
G commit -q --allow-empty -m "Decline it again, in words"
G checkout -q main
printf '# fixture moved on once more\n' > "$REPO/README.md"
G commit -q -am "main moves README once more"
G checkout -q feat/carry
G merge -q --no-edit main
C_F="$(G rev-parse HEAD)"
before="$(calls)"
FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$C_F" --base-ref main --branch feat/carry >/dev/null
wait_final "$C_F" || bad "#1280 the review of an update carrying the branch's own empty commit finished"
check_eq "#1280 an update that also brings a commit of the branch's own is reviewed, not carried" "$((before + 1))" "$(calls)"
G checkout -q feat/sync

reset_state
G checkout -q -b feat/answered main
seq 1 30 | sed 's/^/ans line /' > "$REPO/App/Ans.swift"
G add App/Ans.swift
G commit -q -m "add ans"
AN_A="$(G rev-parse HEAD)"
AF='App/Ans.swift:14: syncNow swallows the network error and returns an empty list, so a failed fetch reads as no events (L10). Should be: throw the error to the caller. [severity: major]'
AF2='App/Ans.swift:16: syncNow still swallows the network error and returns an empty list, so a failed fetch looks like no events at all (L10). Should be: rethrow it. [severity: major]'
AB='App/Ans.swift:24: the timeout constant is in milliseconds but the comment says seconds (L118). Should be: say milliseconds. [severity: major]'
AB2='App/Ans.swift:26: the timeout constant is in milliseconds but the comment says seconds (L118). Should be: say milliseconds. [severity: major]'
AC='App/Ans.swift:16: the local name shadows a property of the type, so the closure captures the wrong value (L263). Should be: rename it. [severity: major]'
ANSWER_A=$'Lessons review (head '"${AN_A:0:7}"$'):\n\n1. Ans.swift:14: not a defect. The caller reports the error, see Sync.swift.'
ans_json(){
  python3 - "$@" > "$FAKE_LOG/pr-view.json" <<'PY'
import json, sys
def comment(c):
    assoc, when, body = c.split("|", 2)
    who = "danwright32" if assoc != "NONE" else "stranger"
    return {"author": {"login": who}, "authorAssociation": assoc, "createdAt": when, "body": body}
print(json.dumps({"number": 88, "state": "OPEN", "headRefName": "feat/answered", "baseRefName": "main",
  "headRefOid": "", "isCrossRepository": False, "body": "Adds the ans file.",
  "comments": [comment(c) for c in sys.argv[1:]]}))
PY
}
ans_start(){
  FAKE_CLAUDE_OUT="$2" prr start --dir "$REPO" --sha "$1" --base-ref main --branch feat/answered --pr 88 >/dev/null
  wait_final "$1" || bad "#1338 the review of ${1:0:7} finished"
}
ans_check(){ prr check --dir "$REPO" --sha "$1" --base-ref main --branch feat/answered --pr 88; }
ans_json
ans_start "$AN_A" "$AF"$'\n'"$AB"
before="$(pr_reads)"
out="$(ans_check "$AN_A")"; rc=$?
check_eq "#1338 the first review's findings refuse as before" "1" "$rc"
none_answered "#1338 with nothing called answered" "$out"
check_eq "#1340 a review with findings reads the pull request once at the check, for an answer quoting one" "$((before + 1))" "$(pr_reads)"
{ printf 'import Foundation\n\n'; cat "$REPO/App/Ans.swift"; } > "$WORKDIR/ans.tmp" && mv "$WORKDIR/ans.tmp" "$REPO/App/Ans.swift"
G commit -q -am "import Foundation"
AN_B="$(G rev-parse HEAD)"
ans_json "OWNER|2099-01-01T10:00:00Z|$ANSWER_A" \
  "OWNER|2099-01-01T11:00:00Z|A plain note on App/Ans.swift:24, not written as an answer to the review." \
  "NONE|2099-01-01T12:00:00Z|Lessons review: Ans.swift:24 is fine, says a stranger."
ans_start "$AN_B" "$AF2"$'\n'"$AB2"$'\n'"$AC"
out="$(ans_check "$AN_B")"; rc=$?
check_eq "#1338 with new findings beside an answered one the merge is still refused" "1" "$rc"
check "#1338 counting only the new ones" "s) with 2 findings. Here they are" "$out"
check "#1338 a finding not answered by a lessons review comment is new" "$AB2" "$out"
check "#1338 a different claim at the answered lines is new" "$AC" "$out"
answered_part="$(answered_of "$out")"
new_part="$(new_of "$out")"
check "#1338 the repeat of an answered finding is shown as answered" "$AF2" "$answered_part"
check_not "#1338 and not among the new" "$AF2" "$new_part"
check "#1338 naming the review that raised it first" "the review of ${AN_A:0:7}" "$answered_part"
check "#1338 and the comment that answered it" "comment by danwright32 at 2099-01-01T10:00:00Z" "$answered_part"
check_not "#1338 a stranger's comment answers nothing" "$AB2" "$answered_part"
G commit -q --allow-empty -m "next head"
AN_C="$(G rev-parse HEAD)"
ans_start "$AN_C" "$AF2"
out="$(ans_check "$AN_C")"; rc=$?
check_eq "#1338 a review whose every finding was answered allows the merge" "0" "$rc"
check "#1338 saying so" "so none is new and the merge is not stopped" "$out"
check "#1338 and still showing the finding" "$AF2" "$out"
out="$(prr check --dir "$REPO" --sha "$AN_C" --base-ref main --branch feat/answered --gate push)"; rc=$?
check_eq "#1338 the push gate, naming only the branch, finds the same answer" "0" "$rc"
ans_json "NONE|2099-01-01T10:00:00Z|$ANSWER_A"
out="$(ans_check "$AN_C")"; rc=$?
check_eq "#1338 an answer by somebody without write access answers nothing" "1" "$rc"
ans_json "OWNER|2001-01-01T10:00:00Z|$ANSWER_A"
out="$(ans_check "$AN_C")"; rc=$?
check_eq "#1338 a comment written before the finding was raised answers nothing" "1" "$rc"
ans_json "OWNER|2099-01-01T10:00:00Z|About the review: Ans.swift:14 is not a defect."
out="$(ans_check "$AN_C")"; rc=$?
check_eq "#1338 a comment whose first line does not name the lessons review answers nothing" "1" "$rc"
ans_json "OWNER|2099-01-01T10:00:00Z|Lessons review: Ans.swift:15 is not a defect."
out="$(ans_check "$AN_C")"; rc=$?
check_eq "#1338 a comment naming another line answers nothing" "1" "$rc"
ans_json "OWNER|2099-01-01T10:00:00Z|$ANSWER_A"
out="$(FAKE_GH_PR_ERR='HTTP 401: Bad credentials (https://api.github.com/graphql)' ans_check "$AN_C")"; rc=$?
check_eq "#1338 when the pull request cannot be read nothing is taken as answered" "1" "$rc"
check "#1338 saying why" "could not be checked against the pull request's comments" "$out"
awk 'NR == 16 { print "ans line 14 rewritten"; next } { print }' "$REPO/App/Ans.swift" > "$WORKDIR/ans.tmp" && mv "$WORKDIR/ans.tmp" "$REPO/App/Ans.swift"
G commit -q -am "rewrite the line"
AN_D="$(G rev-parse HEAD)"
ans_start "$AN_D" "$AF2"
out="$(ans_check "$AN_D")"; rc=$?
check_eq "#1338 a repeat at lines changed since the answer is new" "1" "$rc"
none_answered "#1338 and is not called answered" "$out"
runners_done || bad "#1338 a runner was still going at the end"
G checkout -q feat/sync

reset_state
G checkout -q -b feat/amended main
seq 1 30 | sed 's/^/rw line /' > "$REPO/App/Rw.swift"
G add App/Rw.swift
G commit -q -m "add rw"
printf 'note\n' > "$REPO/App/Note.txt"
G add App/Note.txt
G commit -q -m "note"
RW_A="$(G rev-parse HEAD)"
rw_start "$RW_A" feat/amended 91 "$(claim_of App/Rw.swift first)"
printf 'note, amended\n' > "$REPO/App/Note.txt"
G commit -q --amend -am "note"
RW_B="$(G rev-parse HEAD)"
G merge-base --is-ancestor "$RW_A" "$RW_B" && bad "#1340 fixture: the amended head must not descend from the earlier one"
pr_json 91 OPEN feat/amended "Adds rw." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review (head ${RW_A:0:7}):"$'\n\n'"1. Rw.swift:14: not a defect. The caller logs the error, see Log.swift."
rw_start "$RW_B" feat/amended 91 "$(claim_of App/Rw.swift again)"$'\n'"$(claim_of App/Rw.swift other)"
out="$(rw_check "$RW_B" feat/amended 91)"; rc=$?
check_eq "#1340 an amended branch with a new finding beside the answered one still refuses" "1" "$rc"
check "#1340 the repeat of a finding answered before the amend is shown as answered" "$(claim_of App/Rw.swift again)" "$(answered_of "$out")"
check_not "#1340 and not among the new" "$(claim_of App/Rw.swift again)" "$(new_of "$out")"
check "#1340 naming the review of the head before the amend" "the review of ${RW_A:0:7}" "$(answered_of "$out")"
check "#1340 a different claim at the same lines is new" "$(claim_of App/Rw.swift other)" "$(new_of "$out")"
reset_state
G checkout -q -b feat/reused main
seq 1 30 | sed 's/^/rw line /' > "$REPO/App/Rw.swift"
G add App/Rw.swift
G commit -q -m "add rw, the first use of the name"
RW_C="$(G rev-parse HEAD)"
rw_start "$RW_C" feat/amended 91 "$(claim_of App/Rw.swift first)"
pr_json 91 OPEN feat/amended "Adds rw." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review (head ${RW_C:0:7}):"$'\n\n'"1. Rw.swift:14: not a defect. The caller logs the error, see Log.swift."
rw_start "$RW_B" feat/amended 91 "$(claim_of App/Rw.swift again)"
out="$(rw_check "$RW_B" feat/amended 91)"; rc=$?
check_eq "#1340 a review of a reused branch name sharing only the base answers nothing" "1" "$rc"
none_answered "#1340 so nothing is called answered" "$out"

reset_state
G checkout -q -b feat/rebased main
seq 1 30 | sed 's/^/rb line /' > "$REPO/App/Rb.swift"
G add App/Rb.swift
G commit -q -m "add rb"
RB_A="$(G rev-parse HEAD)"
rw_start "$RB_A" feat/rebased 92 "$(claim_of App/Rb.swift first)"
G checkout -q main
printf '# fixture\n\nMoved on.\n' > "$REPO/README.md"
G commit -q -am "main moves on"
G checkout -q feat/rebased
G rebase -q main
RB_B="$(G rev-parse HEAD)"
pr_json 92 OPEN feat/rebased "Adds rb." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review at ${RB_A:0:7}:"$'\n\n'"> $(claim_of App/Rb.swift first)"$'\n\n'"Not a defect: the caller logs the error, see Log.swift."
rw_start "$RB_B" feat/rebased 92 "$(claim_of App/Rb.swift again)"$'\n'"$(claim_of App/Rb.swift other)"
out="$(rw_check "$RB_B" feat/rebased 92)"; rc=$?
check_eq "#1340 a rebased branch with a new finding beside the answered one still refuses" "1" "$rc"
check "#1340 the repeat of a finding quoted in an answer before the rebase is shown as answered" "$(claim_of App/Rb.swift again)" "$(answered_of "$out")"
check "#1340 naming the head the answer quoted it at" "${RB_A:0:7}" "$(answered_of "$out")"
check "#1340 a different claim at the quoted lines is new" "$(claim_of App/Rb.swift other)" "$(new_of "$out")"
pr_json 92 OPEN feat/rebased "Adds rb." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review at ${RB_A:0:7}:"$'\n\n'"$(claim_of App/Rb.swift first)"$'\n\n'"Not a defect."
out="$(rw_check "$RB_B" feat/rebased 92)"
check_not "#1340 a finding written out but not quoted answers nothing after a rebase" "$(claim_of App/Rb.swift again)" "$(answered_of "$out")"

reset_state
G checkout -q -b feat/elsewhere main
seq 1 30 | sed 's/^/el line /' > "$REPO/App/El.swift"
G add App/El.swift
G commit -q -m "add el"
EL_A="$(G rev-parse HEAD)"
printf 'more\n' > "$REPO/App/More.txt"
G add App/More.txt
G commit -q -m "more"
EL_B="$(G rev-parse HEAD)"
EL_LONG="App/El.swift:20: the pager reads the next page token from the response body and loops until the token is empty, but a server that returns the same token twice keeps it looping for ever, and the only stop is the request timeout, which the caller reads as a network failure and retries, so one bad response becomes an endless retry loop that drains the battery (L10). Should be: stop when a token repeats and report it. [severity: major]"
EL_CUT="$(printf '%s' "$EL_LONG" | cut -c 1-300)..."
pr_json 93 OPEN feat/elsewhere "Adds el." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review at ${EL_A:0:7}, from the review on the work MacBook:"$'\n\n'"> $(claim_of App/El.swift first)"$'\n\n'"Not a defect: the caller logs it."$'\n\n'"> $EL_CUT"$'\n\n'"Not a defect: the server never repeats a token."
rw_start "$EL_B" feat/elsewhere 93 "$(claim_of App/El.swift again)"$'\n'"$EL_LONG"$'\n'"$(claim_of App/El.swift other)"
out="$(rw_check "$EL_B" feat/elsewhere 93)"; rc=$?
check_eq "#1340 with a new finding beside the ones answered from the other Mac the merge still refuses" "1" "$rc"
check "#1340 a finding raised only on the other Mac and quoted in its answer is shown as answered" "$(claim_of App/El.swift again)" "$(answered_of "$out")"
check "#1340 so is one quoted as the refusal cut it, ending in ..." "App/El.swift:20: the pager" "$(answered_of "$out")"
check_not "#1340 and neither is among the new" "App/El.swift:20: the pager" "$(new_of "$out")"
check "#1340 a different claim at the quoted lines is new" "$(claim_of App/El.swift other)" "$(new_of "$out")"
check "#1340 counting only the new one" "with 1 finding. Here" "$out"
pr_json 93 OPEN feat/elsewhere "Adds el." \
  "NONE|2099-01-01T10:00:00Z|Lessons review at ${EL_A:0:7}:"$'\n\n'"> $(claim_of App/El.swift first)"$'\n\n'"Not a defect."
out="$(rw_check "$EL_B" feat/elsewhere 93)"
none_answered "#1340 a quote by somebody without write access answers nothing" "$out"
pr_json 93 OPEN feat/elsewhere "Adds el." \
  "OWNER|2099-01-01T10:00:00Z|About the review at ${EL_A:0:7}:"$'\n\n'"> $(claim_of App/El.swift first)"$'\n\n'"Not a defect."
out="$(rw_check "$EL_B" feat/elsewhere 93)"
none_answered "#1340 a quote in a comment whose first line does not name the lessons review answers nothing" "$out"
pr_json 93 OPEN feat/elsewhere "Adds el." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review:"$'\n\n'"> $(claim_of App/El.swift first)"$'\n\n'"Not a defect."
out="$(rw_check "$EL_B" feat/elsewhere 93)"
none_answered "#1340 a quote naming no head it was raised at answers nothing" "$out"
pr_json 93 OPEN feat/elsewhere "Adds el." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review at ${EL_A:0:7}:"$'\n\n'"> $(claim_of App/Other.swift first)"$'\n\n'"Not a defect."
out="$(rw_check "$EL_B" feat/elsewhere 93)"
none_answered "#1340 a quote of another file answers nothing" "$out"
pr_json 93 OPEN feat/elsewhere "Adds el." \
  "OWNER|2099-01-01T10:00:00Z|Lessons review at ${EL_A:0:7}:"$'\n\n'"> $(claim_of App/El.swift first)"$'\n\n'"Not a defect."
awk 'NR == 15 { print "el line 15 rewritten"; next } { print }' "$REPO/App/El.swift" > "$WORKDIR/el.tmp" && mv "$WORKDIR/el.tmp" "$REPO/App/El.swift"
G commit -q -am "rewrite the quoted lines"
EL_C="$(G rev-parse HEAD)"
rw_start "$EL_C" feat/elsewhere 93 "$(claim_of App/El.swift again)"
out="$(rw_check "$EL_C" feat/elsewhere 93)"; rc=$?
check_eq "#1340 a quoted finding whose lines changed since the head it names is new" "1" "$rc"
none_answered "#1340 and is not called answered" "$out"

reset_state
G checkout -q -b feat/replaced main
seq 1 30 | sed 's/^/rp line /' > "$REPO/App/Rp.swift"
G add App/Rp.swift
G commit -q -m "add rp"
RP_A="$(G rev-parse HEAD)"
rw_start "$RP_A" feat/replaced 95 "$(claim_of App/Rp.swift first)"
printf 'later\n' > "$REPO/App/Later.txt"
G add App/Later.txt
G commit -q -m "later"
RP_B="$(G rev-parse HEAD)"
RP_ANSWER="OWNER|2099-01-01T10:00:00Z|Lessons review (head ${RP_A:0:7}):"$'\n\n'"1. Rp.swift:14: not a defect. The caller logs the error, see Log.swift."
pr_json 95 OPEN feat/replaced "Replaces #94, which GitHub closed when its base branch was deleted. Closes #5."
pr_json 94 CLOSED feat/replaced "The first try." "$RP_ANSWER"
rw_start "$RP_B" feat/replaced 95 "$(claim_of App/Rp.swift again)"$'\n'"$(claim_of App/Rp.swift other)"
out="$(rw_check "$RP_B" feat/replaced 95)"; rc=$?
check_eq "#1340 with a new finding beside one answered on the pull request this replaces, still refused" "1" "$rc"
check "#1340 a finding answered on the earlier pull request this one names is shown as answered" "$(claim_of App/Rp.swift again)" "$(answered_of "$out")"
check "#1340 saying on which pull request" "on #94" "$(answered_of "$out")"
check "#1340 a different claim at the same lines is new" "$(claim_of App/Rp.swift other)" "$(new_of "$out")"
pr_json 94 CLOSED feat/somebody-else "The first try." "$RP_ANSWER"
out="$(rw_check "$RP_B" feat/replaced 95)"
none_answered "#1340 a named pull request of another branch answers nothing" "$out"
pr_json 94 OPEN feat/replaced "The first try." "$RP_ANSWER"
out="$(rw_check "$RP_B" feat/replaced 95)"
none_answered "#1340 a named pull request still open answers nothing" "$out"
pr_json 94 CLOSED feat/replaced "The first try." "$RP_ANSWER"
pr_json 95 OPEN feat/replaced "Adds rp. Closes #5."
out="$(rw_check "$RP_B" feat/replaced 95)"
none_answered "#1340 an earlier pull request this one does not name answers nothing" "$out"
runners_done || bad "#1340 a runner was still going at the end"
G checkout -q feat/sync

reset_state
G checkout -q -b feat/placed main
seq 1 40 | sed 's/^/place line /' > "$REPO/App/Place.swift"
G add App/Place.swift
G commit -q -m "add place"
PL_A="$(G rev-parse HEAD)"
pl_json(){
  python3 - "$@" > "$FAKE_LOG/pr-view.json" <<'PY'
import json, sys
comments = []
for c in sys.argv[1:]:
    when, body = c.split("|", 1)
    comments.append({"author": {"login": "danwright32"}, "authorAssociation": "OWNER", "createdAt": when, "body": body})
print(json.dumps({"number": 77, "state": "OPEN", "headRefName": "feat/placed", "baseRefName": "main",
  "headRefOid": "", "isCrossRepository": False, "body": "Adds the place file.", "comments": comments}))
PY
}
pl_start(){
  FAKE_CLAUDE_OUT="$2" prr start --dir "$REPO" --sha "$1" --base-ref main --branch feat/placed --pr 77 >/dev/null
  wait_final "$1" || bad "#1357 the review of ${1:0:7} finished"
}
meta_of_final(){ awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' "$(final_of "$1")"; }
pl_check(){ prr check --dir "$REPO" --sha "$1" --base-ref main --branch feat/placed --pr 77; }
PF='App/Place.swift:5: syncNow swallows the network error and returns an empty list, so a failed fetch reads as no events (L10). Should be: throw the error to the caller. [severity: major]'
PF2='App/Place.swift:31: syncNow still swallows the network error and returns an empty list, so a failed fetch looks like no events at all (L10). Should be: rethrow it. [severity: major]'
pl_json
pl_start "$PL_A" "$PF"$'\n''Quote: place line 20'
out="$(pl_check "$PL_A")"; rc=$?
check_eq "#1357 a placed finding refuses like any other" "1" "$rc"
check "#1357 the finding is shown at the line it quoted" "App/Place.swift:20: syncNow swallows" "$out"
check_not "#1357 not at the line it cited" "App/Place.swift:5:" "$out"
check_not "#1357 and its Quote line is not shown" "Quote:" "$out"
check_eq "#1357 counted once" "1" "$(meta_of_final "$PL_A" findings)"
G commit -q --allow-empty -m "next head"
PL_B="$(G rev-parse HEAD)"
pl_json "2099-01-01T10:00:00Z|Lessons review (head ${PL_A:0:7}):

1. Place.swift:20: not a defect. The caller reports the error."
pl_start "$PL_B" "$PF2"$'\n''Quote: place line 20'
hist="$(awk '/EARLIER REVIEWS OF THIS PULL REQUEST/ { on = 1 } on && !done { print } /END OF EARLIER REVIEWS/ { done = on }' "$FAKE_LOG/stdin")"
check "#1357 the next review's history gives the earlier finding at its placed line" "App/Place.swift:20: syncNow swallows" "$hist"
check "#1357 judged at the placed lines" "lines 17 to 23 of App/Place.swift are unchanged" "$hist"
out="$(pl_check "$PL_B")"; rc=$?
check_eq "#1357 the same point cited at another wrong line but quoting the same code is answered" "0" "$rc"
check "#1357 saying so" "so none is new" "$out"
G commit -q --allow-empty -m "third head"
PL_C="$(G rev-parse HEAD)"
pl_start "$PL_C" "$PF2"
out="$(pl_check "$PL_C")"; rc=$?
check_eq "#1357 without the quote the same answer is not matched, so the placement is what matched it" "1" "$rc"
check "#1357 and it says it was not placed" "quoted no line" "$out"
G commit -q --allow-empty -m "fourth head"
PL_D="$(G rev-parse HEAD)"
pl_start "$PL_D" 'App/Place.swift:~12: the timeout constant is in milliseconds but the comment says seconds (L118). Should be: say milliseconds. [severity: major]'
check_eq "#1357 a review whose only finding has an approximate number is a review" "ok" "$(meta_of_final "$PL_D" status)"
check_eq "#1357 with that finding counted" "1" "$(meta_of_final "$PL_D" findings)"
out="$(pl_check "$PL_D")"; rc=$?
check_eq "#1357 and it refuses like any finding" "1" "$rc"
check "#1357 shown at the plain number" "App/Place.swift:12: the timeout constant" "$out"
IFS= read -r -d '' sim_prog <<'PY' || true
import importlib.util, sys
spec = importlib.util.spec_from_file_location("review_answered", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
mark = " [review harness: not placed, it quoted no line, so line 4 is the reviewer's own number, unchecked]"
print(m.similarity("the cache key ignores the locale" + mark, "retries never back off between attempts" + mark))
PY
sim="$(python3 -B -c "$sim_prog" "$DIR/lib/review-answered.py" </dev/null)"
python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) < 0.35 else 1)" "${sim:-1}" && ok \
  || bad "#1357 two different claims carrying the same harness mark read as one point (similarity $sim)"
runners_done || bad "#1357 a runner was still going at the end"
G checkout -q feat/sync

prv_result
