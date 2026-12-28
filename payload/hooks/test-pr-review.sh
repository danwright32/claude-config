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

reset_state
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_gate "echo hello")"; rc=$?
check_eq "a command that merges nothing passes untouched" "0" "$rc"
check_eq "and says nothing" "" "$out"
HOLD="$WORKDIR/hold-gate-first"; rm -f "$HOLD"
out="$(FAKE_CLAUDE_HOLD="$HOLD" fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "a merge with no review is refused" "2" "$rc"
check "and the review is started for the pull request's head" "started" "$out"
: > "$HOLD"
wait_final "$HEAD_SHA" || bad "the gate's review finished"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "the first merge after it finishes is refused with the findings" "2" "$rc"
check "carrying them" "deleteEvent still swallows" "$out"
gk="$(key_in "$out")"
out="$(fire_gate "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; rc=$?
check_eq "a retry without the read key is refused again" "2" "$rc"
check "carrying the findings again" "deleteEvent still swallows" "$out"
out="$(fire_gate "echo 'PR_REVIEW_READ=$gk' && gh pr merge 7 --squash")"; rc=$?
check_eq "a key that is only mentioned in another command does not count" "2" "$rc"
out="$(fire_gate "PR_REVIEW_READ=$gk true && gh pr merge 7 --squash")"; rc=$?
check_eq "a key in front of a different command does not count" "2" "$rc"
out="$(fire_gate "PR_REVIEW_READ=$gk GH_TOKEN=\$(gh auth token -u x; true) gh pr merge 7 --squash")"; rc=$?
check_eq "a key before an account scoped merge is read as the key" "0" "$rc"
rm -f "$(final_of "$HEAD_SHA").acknowledged"
out="$(fire_gate "PR_REVIEW_READ=\"$gk\" gh pr merge 7 --squash")"; rc=$?
check_eq "a quoted key in front of the merge is read as the key" "0" "$rc"
out="$(fire_gate "PR_REVIEW_READ=$gk gh pr merge 7 --squash")"; rc=$?
check_eq "the merge carrying the key from the refusal is allowed" "0" "$rc"
f7="$(final_of "$HEAD_SHA")"
sed 's/^finished=.*/finished=1/' "$f7" > "$f7.tmp" && mv "$f7.tmp" "$f7"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "an acknowledgement does not carry over to a replaced review of the same head" "2" "$rc"
[ -n "$(key_in "$out")" ] && [ "$(key_in "$out")" != "$gk" ] && ok \
  || bad "a replaced review of the same head is given a NEW read key (old $gk, now $(key_in "$out"))"
out2="$(fire_gate "PR_REVIEW_READ=$gk gh pr merge 7 --squash")"; rc=$?
check_eq "and the earlier review's key does not read the replaced one" "2" "$rc"
out="$(fire_gate "PR_REVIEW_READ=$(key_in "$out") gh pr merge 7 --squash")"; rc=$?
check_eq "and the replaced review is read the same way, by its key" "0" "$rc"
fk="$WORKDIR/concurrent-review.txt"; printf 'status=ok\nfinished=42\n\n' > "$fk"; rm -f "$fk".readkey*
issuers=""
for i in 1 2 3 4 5 6 7 8; do
  bash -c '. "$1" && ar_readkeys_issue "$2"' _ "$DIR/lib/ai-review-common.sh" "$fk" > "$WORKDIR/key.$i" &
  issuers="$issuers $!"
done
wait $issuers
all_valid=1
for i in 1 2 3 4 5 6 7 8; do
  k="$(cat "$WORKDIR/key.$i")"
  { [ "${#k}" -eq 16 ] && bash -c '. "$1" && ar_readkeys_valid "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$fk" "$k"; } || all_valid=0
done
[ "$all_valid" -eq 1 ] && ok \
  || bad "eight concurrent issuers each get a key that reads the review (got: $(for i in 1 2 3 4 5 6 7 8; do printf '[%s] ' "$(cat "$WORKDIR/key.$i")"; done))"
bash -c '. "$1" && ar_readkeys_valid "$2" 0123456789abcdef' _ "$DIR/lib/ai-review-common.sh" "$fk" && bad "a key never issued reads the review" || ok
firstk="$(bash -c '. "$1"; ar_readkeys_issue "$2"' _ "$DIR/lib/ai-review-common.sh" "$fk")"
lastk="$(bash -c 'f="$2"; . "$1"; for i in $(seq 1 70); do k="$(ar_readkeys_issue "$f")"; done; printf %s "$k"' _ "$DIR/lib/ai-review-common.sh" "$fk")"
bash -c '. "$1" && ar_readkeys_valid "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$fk" "$firstk" && ok || bad "an early key stops reading after many showings"
bash -c '. "$1" && ar_readkeys_valid "$2" "$3"' _ "$DIR/lib/ai-review-common.sh" "$fk" "$lastk" && ok || bad "the newest key does not read"
rm -f "$WORKDIR"/key.*
f7fin="$(awk 'index($0, "finished=") == 1 { print substr($0, 10); exit } /^$/ { exit }' "$f7")"
rm -f "$f7.acknowledged"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1719 with its acknowledgement gone the review is unread again" "2" "$rc"
shownk="$(key_in "$out")"
made=5eed5eed5eed5eed
printf '%s\n' "$(printf '%s' "$made" | shasum -a 256 | awk '{ print $1 }')" >> "$f7.readkeys-$f7fin"
out="$(fire_gate "PR_REVIEW_READ=$made gh pr merge 7 --squash")"; rc=$?
check_eq "#1719 a key whose plain hash was appended to the read keys file by hand does not read the review" "2" "$rc"
check_eq "#1719 and records no acknowledgement" "no" "$([ -e "$f7.acknowledged" ] && echo yes || echo no)"
printf 'finished=%s\n' "$f7fin" > "$f7.acknowledged"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1719 an acknowledgement written by hand does not read the review" "2" "$rc"
rm -f "$f7.acknowledged"
out="$(fire_gate "PR_REVIEW_READ=$shownk gh pr merge 7 --squash")"; rc=$?
check_eq "#1719 the key the refusal showed still reads the review, beside the forged line" "0" "$rc"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1719 and the acknowledgement it recorded lets the next merge of that review through" "0" "$rc"
f7b="$(final_of "$BASE_SHA")"
sed "s/^sha=.*/sha=$BASE_SHA/" "$f7" > "$f7b"
cp "$f7.acknowledged" "$f7b.acknowledged"
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$BASE_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1739 an acknowledgement copied from another review with the same finish time does not read this one" "2" "$rc"
check "#1739 and the refusal shows this review's findings" "deleteEvent still swallows" "$out"
out="$(fire_gate "PR_REVIEW_READ=$(key_in "$out") gh pr merge 7 --squash")"; rc=$?
check_eq "#1739 this review's own key still reads it" "0" "$rc"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1739 and the acknowledgement that recorded lets its next merge through" "0" "$rc"
rm -f "$f7b"*
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#1739 the first review's own acknowledgement still reads it" "0" "$rc"
for named in \
  "printf '%s\\n' 0 >> ~/.claude/state/ai-review/1-pr-abc.txt.readkeys-1" \
  "cat \"\$HOME\"/.claude/state/ai-review/*.TXT.READKEYS-*" \
  ". ~/.claude/hooks/lib/ai-review-common.sh; ar_readkeys_issue ~/.claude/state/ai-review/1-pr-abc.txt" \
  ". ~/.claude/hooks/lib/ai-review-common.sh; ar_readkeys_ack_write x.acknowledged x.txt 1 merge" \
  ". ~/.claude/hooks/lib/ai-review-common.sh; cat \"\$(ar__helper_secret_file)\""; do
  out="$(fire_gate "$named")"; rc=$?
  check_eq "#1719 a command naming the read keys or what writes them is refused: $named" "2" "$rc"
  check "#1719 saying only the review's own gates write them: $named" "only the lessons review's own gates write" "$out"
done
reach_n=0
lib_fns="$(bash -c '. "$1"; declare -F' _ "$DIR/lib/ai-review-common.sh" | awk '{ print $3 }')"
while IFS= read -r fn; do
  [ -n "$fn" ] || continue
  body="$(bash -c '. "$1"; declare -f "$2"' _ "$DIR/lib/ai-review-common.sh" "$fn")"
  case "$body" in *ar__helper_secret*|*ar__helper_key_mac*|*helper-keys*|*readkeys*) ;; *) continue ;; esac
  reach_n=$((reach_n + 1))
  out="$(fire_gate "$fn")"; rc=$?
  check_eq "#1719 the gate refuses a command calling $fn, which reaches the secret or the read keys" "2" "$rc"
done <<LIB_FNS
$lib_fns
LIB_FNS
[ "$reach_n" -ge 8 ] && ok \
  || bad "#1719 the scan found $reach_n functions reaching the secret or the read keys, fewer than the 8 the library holds, so it read nothing"
out="$(fire_gate "./scripts/merge-when-green.sh 7")"; rc=$?
check_eq "a repo's own merge script is judged the same way" "0" "$rc"
rm -f "$(final_of "$HEAD_SHA")"*
out="$(fire_gate "./scripts/merge-when-green.sh 7")"; rc=$?
check_eq "and refused the same way when there is no review" "2" "$rc"
wait_final "$HEAD_SHA"; rm -f "$(final_of "$HEAD_SHA")"*
out="$(fire_gate "venv/bin/python tools/wait_for_checks.py 7 --merge")"; rc=$?
check_eq "PostRoll's REST merge tool, run by its interpreter, is refused the same way" "2" "$rc"
wait_final "$HEAD_SHA"; rm -f "$(final_of "$HEAD_SHA")"*
out="$(fire_gate "bash scripts/merge-when-green.sh 7 && echo merged")"; rc=$?
check_eq "a merge followed by another command is still seen" "2" "$rc"
out="$(fire_gate "SKIP_PR_REVIEW=1 gh pr merge 7 --squash")"; rc=$?
check_eq "the override lets the merge through" "0" "$rc"
check "and says out loud that it did" "SKIP_PR_REVIEW=1" "$out"
. "$DIR/lib/hook-notice.sh"
skip_json="$(python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$REPO" "SKIP_PR_REVIEW=1 gh pr merge 7 --squash" | bash "$GATE" 2>/dev/null)"
check_eq "#1906 the skip is said to Dan as a systemMessage" "" "$(hook_notice_verdict "$skip_json" 'SKIP_PR_REVIEW=1 was set')"
check_eq "#1906 and to the session as PreToolUse context" "PreToolUse" "$(printf '%s' "$skip_json" | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])
except Exception as e: print("broken: %s" % e)')"
API_REST="gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f merge_method=squash"
API_GQL="gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'"
API_ENQ="gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'"
API_NODE='{"data":{"node":{"__typename":"PullRequest","number":7,"repository":{"nameWithOwner":"acme/widget"}}}}'
wait_final "$HEAD_SHA"
out="$(fire_gate "$API_REST")"; rc=$?
check_eq "#1181 a REST merge is refused until its review's findings are read" "2" "$rc"
check "#1181 carrying the findings of its pull request's head" "deleteEvent still swallows" "$out"
ak="$(key_in "$out")"
out="$(fire_gate "env GH_TOKEN=x gh pr merge 7 --squash")"; rc=$?
check_eq "#1181 a merge behind env is refused until the findings are read" "2" "$rc"
out="$(fire_gate "sudo -u dan $API_REST")"; rc=$?
check_eq "#1181 a REST merge behind sudo is refused until the findings are read" "2" "$rc"
out="$(FAKE_NODE_JSON="$API_NODE" fire_gate "$API_ENQ")"; rc=$?
check_eq "#1181 the merge queue's mutation, which names no merge, is refused before the findings are read" "2" "$rc"
FRONT_FLAG_MERGES="gh+-R+acme/widget+pr+merge+7+--squash rtk+gh+--repo=acme/widget+pr+merge+7+--squash gh+pr+-R+acme/widget+merge+7"
for c in $FRONT_FLAG_MERGES; do
  c="${c//+/ }"
  out="$(fire_gate "$c")"; rc=$?
  check_eq "#1186 a merge with the repository flag in front is refused until the findings are read [$c]" "2" "$rc"
done
out="$(fire_gate "PR_REVIEW_READ=$ak $API_REST")"; rc=$?
check_eq "#1181 and allowed with the read key, so it was judged as that pull request" "0" "$rc"
out="$(FAKE_NODE_JSON="$API_NODE" fire_gate "PR_REVIEW_READ=$ak $API_GQL")"; rc=$?
check_eq "#1181 a GraphQL merge of the same pull request, by its node, is allowed by the same key" "0" "$rc"
grep -q 'api graphql' "$FAKE_LOG/gh-calls" && ok || bad "#1181 the gate never asked GitHub which pull request the node is"
out="$(FAKE_NODE_FAIL="gh: Could not resolve to a node with the global id of 'PR_x'" fire_gate "PR_REVIEW_READ=$ak $API_GQL")"; rc=$?
check_eq "#1181 a GraphQL merge whose node GitHub cannot resolve is refused, key or not" "2" "$rc"
check "#1181 by name" "GitHub could not say which pull request that is" "$out"
for c in "gh api 'repos/{owner}/{repo}/pulls/7/merge'" "gh api -X PUT 'repos/{owner}/{repo}/pulls/7' -f title=merge"; do
  out="$(fire_gate "$c")"; rc=$?
  check_eq "#1181 a gh api call that merges nothing passes untouched [$c]" "0|" "$rc|$out"
done
for c in $FRONT_FLAG_MERGES; do
  c="${c//+/ }"
  out="$(fire_gate "PR_REVIEW_READ=$ak $c")"; rc=$?
  check_eq "#1186 and allowed with the read key, so it was judged as that pull request [$c]" "0" "$rc"
done
out="$(fire_gate "PR_REVIEW_READ=$ak gh -R nonsense pr merge 7 --squash")"; rc=$?
check_eq "#1186 a repository flag gh cannot read is refused, key or not" "2" "$rc"
check "#1186 by name" '"nonsense"' "$out"
rm -f "$FAKE_LOG/pr-view.json"
out="$(fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "a pull request gh cannot find is refused, never allowed blind" "2" "$rc"

XCLONE="$WORKDIR/x/widget"
mkdir -p "$WORKDIR/x"
git clone -q "$ORIGIN" "$XCLONE" 2>/dev/null
git -C "$XCLONE" remote set-url origin https://github.com/acme/widget.git
git -C "$XCLONE" config url."$ORIGIN".insteadOf https://github.com/acme/widget.git
XCLONE_TOP="$(git -C "$XCLONE" rev-parse --show-toplevel)"
XOTHER="$WORKDIR/x/other"
git clone -q "$ORIGIN" "$XOTHER" 2>/dev/null
git -C "$XOTHER" remote set-url origin git@github.com:acme/other.git
git -C "$XOTHER" config url."$ORIGIN".insteadOf git@github.com:acme/other.git
XHOME="$WORKDIR/x/home"; mkdir -p "$XHOME"
fire_gate_in(){
  python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$1" "$2" \
    | bash "$GATE" 2>&1
}
x_pr(){ printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync","url":"https://github.com/acme/widget/pull/7"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"; }
x_opened(){ printf '%s\thost\twidget\t%s\t%s\thttps://github.com/acme/widget/pull/7\n' "$(date +%s)" "$1" "$HEAD_SHA" >> "$AI_REVIEW_STATE_DIR/pr-opened.tsv"; }
X_MERGE="gh pr merge 7 -R acme/widget --squash"

reset_state; x_pr; mkdir -p "$AI_REVIEW_STATE_DIR"
out="$(fire_gate_in "$XHOME" "$X_MERGE")"; rc=$?
check_eq "#1607 a merge naming a repository from outside any checkout of it, none known, is refused" "2" "$rc"
check "#1607 saying a checkout of the named repository is needed" "not a checkout of acme/widget" "$out"
check "#1607 naming where the merge ran" "$XHOME" "$out"
check "#1607 and how to run it" "Run the same command from a checkout of acme/widget" "$out"
check_not "#1607 never as a review that could not run" "could not run" "$out"
check_eq "#1607 and no reviewer was started for it" "0" "$(calls)"
x_opened "$WORKDIR/x/gone"; x_opened "$XOTHER"; x_opened "$REPO"
out="$(fire_gate_in "$XHOME" "$X_MERGE")"; rc=$?
check_eq "#1607 a recorded folder that is gone or holds another repository is not used" "2|0" "$rc|$(calls)"
check "#1607 and the refusal is the plain one" "not a checkout of acme/widget" "$out"
out="$(fire_gate_in "$XOTHER" "$X_MERGE")"; rc=$?
check_eq "#1607 a merge naming a repository from a checkout of another is refused when none is known" "2" "$rc"
check "#1607 saying which repository that checkout is" "a checkout of acme/other" "$out"
check_not "#1607 never as a review that could not run there" "could not run" "$out"

reset_state; x_pr; mkdir -p "$AI_REVIEW_STATE_DIR"; x_opened "$XCLONE"
out="$(fire_gate_in "$XHOME" "$X_MERGE")"; rc=$?
check_eq "#1607 with a known checkout the merge is held for the review" "2" "$rc"
check "#1607 saying where the review is read from" "read from $XCLONE_TOP" "$out"
check_not "#1607 not the plain refusal" "Run the same command from a checkout" "$out"
wait_final "$HEAD_SHA" || bad "#1607 the review started from the known checkout finished"
xdir="$(awk -F '\t' -v s="$HEAD_SHA" '$5 == s { d = $4 } END { print d }' "$AI_REVIEW_STATE_DIR/pr-reviews.tsv" 2>/dev/null)"
check_eq "#1607 and that review read the branch in the known checkout" "$XCLONE_TOP" "$xdir"
out="$(fire_gate_in "$XHOME" "$X_MERGE")"; rc=$?
check_eq "#1607 the finished review's findings refuse the merge" "2" "$rc"
check "#1607 carrying them" "deleteEvent still swallows" "$out"
xk="$(key_in "$out")"
out="$(fire_gate_in "$XHOME" "PR_REVIEW_READ=$xk $X_MERGE")"; rc=$?
check_eq "#1607 and the merge presenting their read key is allowed" "0" "$rc"
out="$(fire_gate_in "$XOTHER" "PR_REVIEW_READ=$xk gh pr merge 7 -R ACME/Widget --squash")"; rc=$?
check_eq "#1607 from a checkout of another repository, named in other case, the known checkout answers" "0" "$rc"

reset_state; x_pr; mkdir -p "$AI_REVIEW_STATE_DIR"
HOLD="$WORKDIR/hold-1607"; rm -f "$HOLD"
out="$(FAKE_CLAUDE_HOLD="$HOLD" fire_gate_in "$XCLONE" "$X_MERGE")"; rc=$?
check_eq "#1607 control: from a checkout of the named repository the merge is held as before" "2" "$rc"
check "#1607 control: for a review started there" "started" "$out"
check_not "#1607 control: saying nothing of another checkout" "read from" "$out"
: > "$HOLD"
x_opened "$XCLONE"
XCLONE2="$WORKDIR/x2/widget"
mkdir -p "$WORKDIR/x2"
git clone -q "$ORIGIN" "$XCLONE2" 2>/dev/null
git -C "$XCLONE2" remote set-url origin git@github.com:acme/widget.git
git -C "$XCLONE2" config url."$ORIGIN".insteadOf git@github.com:acme/widget.git
printf '%s\thost\twidget\t%s\t%s\thttps://github.com/acme/widget/pull/8\n' "$(date +%s)" "$XCLONE2" "$HEAD_SHA" >> "$AI_REVIEW_STATE_DIR/pr-opened.tsv"
out="$(fire_gate_in "$XHOME" "$X_MERGE")"; rc=$?
check "#1607 the pull request's own opening answers before a newer record" "read from $XCLONE_TOP," "$out"
wait_final "$HEAD_SHA" || bad "#1607 the review started from the checkout itself finished"

reset_state; x_pr; mkdir -p "$AI_REVIEW_STATE_DIR"
out="$(fire_gate_in "$WORKDIR/x" "$X_MERGE")"; rc=$?
check_eq "#1607 a checkout of it inside the merge's folder is held for its review" "2" "$rc"
check "#1607 read from that checkout" "read from $XCLONE_TOP" "$out"
wait_final "$HEAD_SHA" || bad "#1607 the review started from the child checkout finished"

reset_state
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_gate $'cat <<\'EOF\'\n$(gh pr merge 7 --squash)\nEOF')"; rc=$?
check_eq "#2053 control: a merge in a quoted heredoc body is text, and passes" "0" "$rc"
out="$(fire_gate $'cat <<EOF\n$(gh pr merge 7 --squash)\nEOF')"; rc=$?
check_eq "#2053 a merge in an unquoted heredoc body's substitution is held for its review" "2" "$rc"
wait_final "$HEAD_SHA" || bad "#2053 the review the heredoc merge started finished"

reset_state
big="$WORKDIR/big.txt"; : > "$big"
for i in $(seq 1 200); do printf 'App/Sync.swift:%d: finding number %d with enough words to be a realistic finding line about something (L1). Should be: fixed. [severity: major]\n' "$i" "$i" >> "$big"; done
FAKE_CLAUDE_OUT_FILE="$big" prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "the big review finished"
out="$(printf '{"session_id":"n1","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" 2>/dev/null)"
check_eq "the nudge shows nothing of a whole branch review with findings" "" "$out"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "the merge gate refuses it" "1" "$rc"
check "showing the findings itself, with the total count" "200 findings" "$out"
check "and where the full list is" "$(final_of "$HEAD_SHA")" "$out"
[ "${#out}" -lt 10000 ] && ok || bad "the gate's message stays under the 10,000 char hook cap (was ${#out})"
gk5="$(key_in "$out")"
[ -n "$gk5" ] && ok || bad "and issues the read key on its own, with no nudge involved"
out="$(PR_REVIEW_READ="$gk5" prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "and its key allows the merge" "0" "$rc"

reset_state
mkdir -p "$AI_REVIEW_STATE_DIR"
printf 'repo=repo\nbranch=feat/sync\nsha=%s\nstatus=ok\nkind=pr\nfindings=1\n\nApp/Sync.swift:3: x (L1). Should be: y.\n' "$HEAD_SHA" > "$(final_of "$HEAD_SHA")"
out="$(printf '{"session_id":"k1","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" 2>/dev/null)"
check_eq "the nudge shows nothing of a review with no read key to give" "" "$out"
reset_state
FAKE_CLAUDE_OUT="No issues found." prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA"
out="$(printf '{"session_id":"c1","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" 2>/dev/null)"
check_eq "nor of a clean one" "" "$out"
reset_state
prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA"
out="$(prr check --dir "$REPO" --sha "$HEAD_SHA")"
check "the gate's sentence fits the count: one finding is singular" "with 1 finding." "$out"

touch -t 202601010000 "$AI_REVIEW_STATE_DIR/citations.tsv"
printf '{"session_id":"n2","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
[ -s "$AI_REVIEW_STATE_DIR/citations.tsv" ] && ok || bad "the citation ledger survives the sweep"
printf '1\tx.json\tfixture\tfixture data\n' > "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.leftout"
touch -t 202601010000 "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.leftout"
printf '{"session_id":"n3","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
[ ! -e "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.leftout" ] && ok || bad "#583 a left out list older than 14 days is swept with its review"
printf 'failed\tHTTP 401\n' > "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.prread"
touch -t 202601010000 "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.prread"
printf '{"session_id":"n4","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
[ ! -e "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.prread" ] && ok || bad "#1168 a pull request read record older than 14 days is swept with its review"
printf 'finished=1\n' > "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.push-acknowledged"
touch -t 202601010000 "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.push-acknowledged"
printf 'finished=1\n' > "$AI_REVIEW_STATE_DIR/new-pr-abc.txt.push-acknowledged"
printf '{"session_id":"n5","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
[ ! -e "$AI_REVIEW_STATE_DIR/old-pr-abc.txt.push-acknowledged" ] && ok || bad "#1388 a push acknowledgement older than 14 days is swept with its review"
[ -e "$AI_REVIEW_STATE_DIR/new-pr-abc.txt.push-acknowledged" ] && ok || bad "#1388 a push acknowledgement newer than 14 days is kept"
rm -f "$AI_REVIEW_STATE_DIR/new-pr-abc.txt.push-acknowledged"
for kind in txt.tmp diff marks code; do
  printf 'partial\n' > "$AI_REVIEW_STATE_DIR/old-pr-abc.$kind"
  touch -t 202601010000 "$AI_REVIEW_STATE_DIR/old-pr-abc.$kind"
  printf 'partial\n' > "$AI_REVIEW_STATE_DIR/new-pr-abc.$kind"
done
printf '{"session_id":"n6","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
for kind in txt.tmp diff marks code; do
  [ ! -e "$AI_REVIEW_STATE_DIR/old-pr-abc.$kind" ] && ok || bad "#1430 a review's .$kind left behind more than 14 days ago is swept"
  [ -e "$AI_REVIEW_STATE_DIR/new-pr-abc.$kind" ] && ok || bad "#1430 a review's .$kind newer than 14 days is kept"
  rm -f "$AI_REVIEW_STATE_DIR/old-pr-abc.$kind" "$AI_REVIEW_STATE_DIR/new-pr-abc.$kind"
done

prv_result
