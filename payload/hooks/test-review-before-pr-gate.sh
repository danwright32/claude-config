#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh (PreToolUse on `gh pr create`), lib/review-agents.py (the
# session's declared review agents, read from its own transcript), the read only `outcome` verb of
# lib/pr-review.sh, and the order the orchestrate skill and the rule files set (claude-config#4358).
#
# Every answer the gate has is PRODUCED here: a lessons review still running, one with findings
# nobody has read, one read by a push, one with nothing found, one that did not finish as a review;
# a declared review agent still running, one whose report is queued and not yet shown, one shown,
# one stopped, one that ran in the foreground, one that never launched, one for another branch;
# and each record the gate cannot read, which refuses in its own words.
#
# A fake claude and a fake gh stand in for the real ones, the review state is the scratch folder's,
# the repository is a throwaway with a bare origin, and every transcript is one this suite writes
# in the shapes measured from real session records (the measurement is in the gate's header), so
# nothing here reaches the network, Dan's reviews or a real session's record.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/pr-review.sh"
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export FAKE_HANG_S="$HANG_S"
GATE="$DIR/review-before-pr-gate.sh"
AGENTS="$DIR/lib/review-agents.py"
PUSH_GATE="$DIR/pr-review-push-gate.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

export AI_REVIEW_STATE_DIR="$WORKDIR/state"
export PR_REVIEW_DEADLINE_SECONDS=30
export AI_REVIEW_HOST="Daniels-MacBook-Pro-2"
unset AI_REVIEW_HOSTS SKIP_PR_REVIEW PR_REVIEW_READ 2>/dev/null || true

# --- the fake claude and gh, as test-pr-review-push.sh has them ---
FAKEBIN="$WORKDIR/bin"; mkdir -p "$FAKEBIN"
export FAKE_LOG="$WORKDIR/fakelog"; mkdir -p "$FAKE_LOG"
export FAKE_STREAM="$DIR/lib/fake-claude-stream.py"
cat > "$FAKEBIN/claude" <<'EOS'
#!/usr/bin/env bash
for a in "$@"; do
  if [ "$a" = stream-json ] && [ -z "${FAKE_STREAM_INNER:-}" ]; then
    FAKE_STREAM_INNER=1 "$0" "$@" | python3 "$FAKE_STREAM"; exit "${PIPESTATUS[0]}"
  fi
done
printf 'called\n' >> "$FAKE_LOG/calls"
cat > "$FAKE_LOG/stdin"
if [ -n "${FAKE_CLAUDE_HOLD:-}" ]; then
  t0=$SECONDS
  while [ -e "$FAKE_CLAUDE_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
fi
if [ -n "${FAKE_CLAUDE_OUT:-}" ]; then printf '%s\n' "$FAKE_CLAUDE_OUT"; exit 0; fi
printf 'App/Sync.swift:3: deleteEvent still swallows the error createEvent now reports (L215). Should be: report it the same way. [severity: major]\n'
EOS
chmod +x "$FAKEBIN/claude"
cat > "$FAKEBIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG/gh-calls"
case "$*" in
  "auth status"*) exit 0 ;;
  "pr view"*) echo "no pull requests found for branch" >&2; exit 1 ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
EOS
chmod +x "$FAKEBIN/gh"
cat > "$FAKEBIN/fake-clock" <<'EOS'
#!/usr/bin/env bash
cat "$FAKE_CLOCK_FILE" 2>/dev/null || echo 1000
EOS
cat > "$FAKEBIN/fake-sleep" <<'EOS'
#!/usr/bin/env bash
now="$(cat "$FAKE_CLOCK_FILE" 2>/dev/null || echo 1000)"
echo $((now + ${1%.*})) > "$FAKE_CLOCK_FILE"
t0=$SECONDS
while ls "$AI_REVIEW_STATE_DIR"/*.pending >/dev/null 2>&1 && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
exit 0
EOS
chmod +x "$FAKEBIN/fake-clock" "$FAKEBIN/fake-sleep"
export FAKE_CLOCK_FILE="$WORKDIR/clock"
export PR_REVIEW_PUSH_CLOCK="$FAKEBIN/fake-clock" PR_REVIEW_PUSH_SLEEP="$FAKEBIN/fake-sleep"
export PR_REVIEW_PUSH_POLL_SECONDS=3 PR_REVIEW_PUSH_WAIT_SECONDS=9
export PATH="$FAKEBIN:$PATH"
calls(){ if [ -f "$FAKE_LOG/calls" ]; then grep -c . "$FAKE_LOG/calls"; else echo 0; fi; }

# --- fixture: a bare origin named as a GitHub repository, main, and a feature branch ---
ORIGIN="$WORKDIR/origin.git"
git init -q --bare "$ORIGIN"
REPO="$WORKDIR/repo"
mkdir -p "$REPO/App"
git init -q "$REPO"
G(){ git -C "$REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G symbolic-ref HEAD refs/heads/main
printf 'func createEvent() {}\nfunc deleteEvent() {}\n' > "$REPO/App/Sync.swift"
G add App/Sync.swift
G commit -q -m seed
G remote add origin https://github.com/acme/widget.git
G config url."$ORIGIN".insteadOf https://github.com/acme/widget.git
G push -q -u origin main 2>/dev/null
git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
G remote set-head origin main 2>/dev/null || true
G checkout -q -b feat/sync
printf 'func createEvent() throws {}\nfunc deleteEvent() {}\n' > "$REPO/App/Sync.swift"
G commit -q -am "one"
HEAD_SHA="$(G rev-parse HEAD)"
# A second folder of the same repository standing on another branch, as an orchestrating session's
# own checkout is when it opens a pull request for a builder's branch by name.
ELSEWHERE="$WORKDIR/elsewhere"
G worktree add -q -b parked "$ELSEWHERE" main

KEY="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$REPO'")"
final_of(){ printf '%s/%s-pr-%s.txt' "$AI_REVIEW_STATE_DIR" "$KEY" "$1"; }
wait_final(){
  local f; f="$(final_of "$1")"
  hang_wait '[ -e "$f" ] || [ ! -e "$f.pending" ]'
  [ -e "$f" ]
}
. "$DIR/lib/review-runners-done.sh"
reset_state(){
  rm -f "$WORKDIR/hold"
  runners_done || bad "a reviewer runner from the case before was still running ${HANG_S}s later, the hang ceiling, so this case could read its answer"
  rm -rf "$AI_REVIEW_STATE_DIR" "$FAKE_LOG"; mkdir -p "$FAKE_LOG"; echo 1000 > "$FAKE_CLOCK_FILE"
}
key_in(){ [[ "$1" =~ PR_REVIEW_READ=([a-f0-9]+) ]] && printf '%s' "${BASH_REMATCH[1]}"; }

# --- transcripts, in the shapes Claude Code writes (measured 2026-12-03; see the gate's header) ---
cat > "$WORKDIR/tx.py" <<'PY'
import json, sys
kind, path, rid = sys.argv[1], sys.argv[2], sys.argv[3]
rest = sys.argv[4:]
def notice(status="completed"):
    return ("<task-notification>\n<task-id>ag-%s</task-id>\n<tool-use-id>%s</tool-use-id>\n"
            "<output-file>/tmp/out</output-file>\n<status>%s</status>\n<summary>Agent done</summary>\n"
            "</task-notification>" % (rid, rid, status))
def result(tur, err=False):
    return {"type": "user", "timestamp": "2026-12-03T19:01:00.000Z", "toolUseResult": tur,
            "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": rid,
                                                    "is_error": err, "content": "x"}]}}
if kind == "agent":       # an Agent call: rest = description, then the brief's lines
    line = {"type": "assistant", "timestamp": "2026-12-03T19:00:00.000Z",
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": rid, "name": "Agent",
                        "input": {"description": rest[0], "subagent_type": "general-purpose",
                                  "prompt": "\n".join(rest[1:])}}]}}
elif kind == "launched":
    line = result({"isAsync": True, "status": "async_launched", "agentId": "ag-" + rid,
                   "description": "d", "prompt": "p", "outputFile": "/tmp/out",
                   "canReadOutputFile": True, "canContinueAgent": True, "resolvedModel": "m"})
elif kind == "foreground":
    line = result({"status": "completed", "agentId": "ag-" + rid, "prompt": "p", "content": []})
elif kind == "error":
    line = result("Error: refused", err=True)
elif kind == "odd":
    line = result(None)
elif kind == "queued":
    line = {"type": "queue-operation", "operation": "enqueue", "timestamp": "2026-12-03T19:12:00.000Z",
            "sessionId": "s1", "content": notice(*rest)}
elif kind == "shown":
    line = {"type": "attachment", "timestamp": "2026-12-03T19:12:05.000Z",
            "attachment": {"type": "queued_command", "prompt": notice(*rest)}}
elif kind == "stopped":
    line = {"type": "assistant", "timestamp": "2026-12-03T19:05:00.000Z",
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_stop" + rid,
                        "name": "TaskStop", "input": {"task_id": "ag-" + rid}}]}}
elif kind == "raw":       # rest[0] is written as it is
    open(path, "a").write(rest[0] + "\n"); sys.exit(0)
open(path, "a").write(json.dumps(line) + "\n")
PY
tx(){ python3 "$WORKDIR/tx.py" "$@"; }
TX="$WORKDIR/session.jsonl"
new_tx(){ : > "$TX"; printf '{"type":"user","timestamp":"2026-12-03T18:59:00.000Z","message":{"role":"user","content":"go"}}\n' >> "$TX"; }
review_of(){ tx agent "$TX" "$1" "Review of the sync fix" "Read the rules first." "REVIEWS BRANCH: ${2:-feat/sync}" "Read the diff and report."; }

payload_of(){ # <cwd> <command> [transcript, or - for none]
  python3 -c 'import json,sys
d={"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]}}
if sys.argv[3] != "-": d["transcript_path"]=sys.argv[3]
print(json.dumps(d))' "$1" "$2" "${3:-$TX}"
}
OUT="$WORKDIR/out"; ERR="$WORKDIR/err"
fire(){ # <cwd> <command> [transcript] -> sets rc, out (stdout), err (stderr)
  payload_of "$@" | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
  out="$(cat "$OUT")"; err="$(cat "$ERR")"
}
CREATE='gh pr create --title "Sync fix" --body-file body.md'
clean_review(){ # a finished lessons review of the head with nothing found
  FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
  wait_final "$HEAD_SHA" || bad "the fixture's clean review never finished"
}

[ -f "$GATE" ] || { bad "review-before-pr-gate.sh is missing, so nothing holds a pull request for its review"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1; }
[ -f "$AGENTS" ] || { bad "lib/review-agents.py is missing, so no declared review agent can be read"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1; }

# ===========================================================================================
# 1. What is not an opening of a pull request passes, whatever state the records are in.
# ===========================================================================================
reset_state; new_tx
for c in 'echo hello' 'gh pr view 7' 'gh pr list' 'echo "gh pr create --fill"' 'git push origin feat/sync' \
         $'cat <<EOF > notes.md\ngh pr create --fill\nEOF'; do
  fire "$REPO" "$c" "$WORKDIR/no-such-transcript.jsonl"
  check_eq "not an opening passes, with no transcript to read: $c" "0" "$rc"
  check_eq "and says nothing: $c" "" "$out$err"
done
check_eq "and none of them starts a review" "0" "$(calls)"

# ===========================================================================================
# 2. The lessons review of the branch: still running, findings unread, read, nothing found.
# ===========================================================================================
reset_state; new_tx
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
fire "$REPO" "$CREATE"
check_eq "R1 an opening with no review of its head yet is refused" "2" "$rc"
check "R1 it says the opening is what was refused" "Refusing to open the pull request for feat/sync" "$err"
check "R1 it names the case" "STILL RUNNING: the lessons review" "$err"
check "R1 it names the head" "${HEAD_SHA:0:7}" "$err"
check "R1 it says what to do next, in the command's own words" "run this gh pr create again" "$err"
check_not "R1 and it is not called unread findings" "FINDINGS UNREAD" "$err"
hang_wait '[ "$(calls)" -ge 1 ]'   # the reviewer is started detached, so its first call is waited for
check_eq "R1 the review it found missing was started, once" "1" "$(calls)"
fire "$REPO" "$CREATE"
check_eq "R1 an opening while that review runs is refused again" "2" "$rc"
check "R1 as still running, with how long it has run" "is still running (" "$err"
check_eq "R1 and no second review was started" "1" "$(calls)"
out_running="$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
check_eq "the outcome verb reads a review in flight as running" "running" "${out_running%%$'\t'*}"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review never finished"

fire "$REPO" "$CREATE"
check_eq "R2 an opening whose review has findings nobody read is refused" "2" "$rc"
check "R2 it names the case" "FINDINGS UNREAD: the lessons review" "$err"
check "R2 it names the finding itself" "deleteEvent still swallows" "$err"
check "R2 it says where findings are read" "push the branch" "$err"
check_not "R2 and it is not called still running" "STILL RUNNING" "$err"
check_eq "the outcome verb reads a finished review's status" "finished	ok" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA" | cut -f1,2)"
check_eq "and the outcome verb started nothing" "1" "$(calls)"

# R6. Nothing put in front of the command, or in the hook's environment, passes a held opening:
# not the push gate's override, and not the findings' own read key, which a push reads and an
# opening does not.
held_key="$(key_in "$err")"
[ -n "$held_key" ] && ok || bad "R6 the refusal showed no read key to try in front of the opening"
fire "$REPO" "SKIP_PR_REVIEW=1 $CREATE"
check_eq "R6 the push gate's override in front of an opening does not pass it" "2" "$rc"
fire "$REPO" "PR_REVIEW_READ=$held_key $CREATE"
check_eq "R6 the findings' read key in front of an opening does not pass it" "2" "$rc"
SKIP_PR_REVIEW=1 PR_REVIEW_READ="$held_key" SKIP_REVIEW_BEFORE_PR=1 fire "$REPO" "$CREATE"
check_eq "R6 nor do they from the hook's own environment" "2" "$rc"
check "R6 and the opening is still named as held for unread findings" "FINDINGS UNREAD: the lessons review" "$err"

# Read at the push, with the key the push gate showed: the opening then goes through.
pushed="$(python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git push -u origin feat/sync"}}))' "$REPO" | bash "$PUSH_GATE" 2>&1)"
pk="$(key_in "$pushed")"
[ -n "$pk" ] && ok || bad "the fixture's push was not shown a read key: ${pushed:0:300}"
python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"PR_REVIEW_READ=%s git push -u origin feat/sync" % sys.argv[2]}}))' "$REPO" "$pk" | bash "$PUSH_GATE" >/dev/null 2>&1 \
  && ok || bad "the fixture's push with the read key was refused"
fire "$REPO" "$CREATE"
check_eq "R2 an opening after a push read the findings goes through" "0" "$rc"
check_eq "R2 with nothing refused" "" "$err"

reset_state; new_tx; clean_review
fire "$REPO" "$CREATE"
check_eq "R1 an opening whose review finished with nothing found goes through" "0" "$rc"
check_eq "R1 in silence" "" "$out$err"

# From another folder of the same repository, naming the branch, as an orchestrating session does.
fire "$ELSEWHERE" "gh pr create --repo acme/widget --head feat/sync --base main --title T --body B"
check_eq "an opening by --head from a folder on another branch reads that branch's review" "0" "$rc"
check_eq "and starts no review of the folder's own head" "1" "$(calls)"

# A review that did not finish as a review is neither still running nor unread: not held, and said.
reset_state; new_tx
PR_REVIEW_MAX_BYTES=10 bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the too large review was never recorded"
fire "$REPO" "$CREATE"
check_eq "a review that could not run does not hold the opening" "0" "$rc"
check "and the gate says the pull request was not held for it, and why" "did not finish as a review" "$out"

# ===========================================================================================
# 3. A review agent the session declared for the branch, read from the session's transcript.
# ===========================================================================================
reset_state; clean_review

new_tx; review_of toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 an opening in the same breath as the review's dispatch is refused" "2" "$rc"
check "R3 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "R3 saying when it started" "\"Review of the sync fix\", started at " "$err"
check_not "R3 and naming no agent id where the agent has none yet" "(agent id" "$err"

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 an opening while a declared review agent runs is refused" "2" "$rc"
check "R3 it names the case and the agent" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "R3 it says what to do next" "wait for its report" "$err"
check "R3 and how to end the wait for an agent that is gone" "TaskStop" "$err"
check "R3 naming the agent's id" "ag-toolu_R1" "$err"
check_not "R3 and it is not called unread" "FINDINGS UNREAD" "$err"
fire "$ELSEWHERE" "gh pr create --repo acme/widget --head feat/sync --base main --title T --body B"
check_eq "R3 the same from another folder, by --head" "2" "$rc"

tx queued "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R4 an opening before the finished review's report was shown is refused" "2" "$rc"
check "R4 it names the case and the agent" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check "R4 it says what to do next" "read its report" "$err"
check_not "R4 and it is not called still running" "STILL RUNNING" "$err"

tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 R4 an opening after the report was shown goes through" "0" "$rc"
check_eq "in silence" "" "$out$err"

for status in failed killed; do
  new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx queued "$TX" toolu_R1 "$status"; tx shown "$TX" toolu_R1 "$status"
  fire "$REPO" "$CREATE"
  check_eq "a review agent that ended as $status, and was shown, does not hold the opening" "0" "$rc"
done

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "a review agent stopped by its id does not hold the opening" "0" "$rc"
check "and the gate says it never reported" "was stopped before it reported" "$out"

new_tx; review_of toolu_R1; tx foreground "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "a review that ran in the foreground, its result already returned, does not hold" "0" "$rc"

new_tx; review_of toolu_R1; tx error "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "a review dispatch that was refused never launched, and does not hold" "0" "$rc"

new_tx; review_of toolu_R1 fix/other; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 a review of another branch does not hold this branch's opening" "0" "$rc"

new_tx; tx agent "$TX" toolu_B1 "Build the sync fix" "Build on branch feat/sync." "The line REVIEWS BRANCH: feat/sync is what a reviewer's brief carries."; tx launched "$TX" toolu_B1
fire "$REPO" "$CREATE"
check_eq "a brief that only mentions the line inside a sentence declares no review" "0" "$rc"

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
review_of toolu_R2; tx launched "$TX" toolu_R2
fire "$REPO" "$CREATE"
check_eq "R3 a second review still running holds the opening after the first was shown" "2" "$rc"
check "naming the one still running" "ag-toolu_R2" "$err"
check_not "and not the one already shown" "ag-toolu_R1" "$err"

# Both kinds at once: each is named with its own case.
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the review never finished"
fire "$REPO" "$CREATE"
check_eq "a running agent and unread lessons findings together are refused" "2" "$rc"
check "the agent as still running" "STILL RUNNING: the review agent" "$err"
check "and the lessons review as unread" "FINDINGS UNREAD: the lessons review" "$err"

# ===========================================================================================
# 4. A record the gate cannot read refuses in its own words, never as one of the two cases.
# ===========================================================================================
reset_state; clean_review; new_tx
fire "$REPO" "$CREATE" "$WORKDIR/no-such-transcript.jsonl"
check_eq "R5 a transcript that is not there refuses the opening" "2" "$rc"
check "R5 in its own words" "RECORD NOT READ: the session's transcript" "$err"
check_not "R5 not as a review still running" "STILL RUNNING" "$err"
check_not "R5 and not as unread findings" "FINDINGS UNREAD" "$err"

fire "$REPO" "$CREATE" -
check_eq "R5 a payload naming no transcript refuses the opening" "2" "$rc"
check "R5 saying so" "RECORD NOT READ: the hook payload names no transcript" "$err"

new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R5 a declared review whose launch is in a shape the gate does not know refuses" "2" "$rc"
check "R5 saying which" "RECORD NOT READ: the launch of the review agent \"Review of the sync fix\"" "$err"

new_tx; tx raw "$TX" - '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"prompt":"REVIEWS BRANCH: feat/sync'
fire "$REPO" "$CREATE"
check_eq "R5 a transcript line naming a review that cannot be parsed refuses" "2" "$rc"
check "R5 saying a line could not be read" "RECORD NOT READ: the session's transcript" "$err"

new_tx
fire "$ELSEWHERE" "gh pr create --repo acme/other --head feat/sync --title T --body B"
check_eq "R5 an opening in a repository with no checkout on this Mac is refused" "2" "$rc"
check "R5 saying which branch could not be read" "RECORD NOT READ: no checkout of acme/other" "$err"

fire "$REPO" "gh pr create --head feat/never-made --title T --body B"
check_eq "R5 an opening for a branch this checkout does not hold is refused" "2" "$rc"
check "R5 saying so" "RECORD NOT READ: the branch feat/never-made" "$err"

fire "$REPO" "gh pr create --head feat/sync --fill && gh pr create --head parked --fill"
check_eq "R5 two openings in one command are refused" "2" "$rc"
check "R5 asking for one per command" "one pull request per command" "$err"

# The lessons review's own files gone: the checker cannot answer, and the gate says that.
MISSING="$WORKDIR/hooks-missing"; mkdir -p "$MISSING/lib"
cp "$GATE" "$MISSING/"; cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null
rm -f "$MISSING/lib/pr-review.sh"
new_tx
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/pr-review.sh missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/pr-review.sh is missing" "$(cat "$ERR")"
cp "$DIR/lib/pr-review.sh" "$MISSING/lib/"; rm -f "$MISSING/lib/review-agents.py"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/review-agents.py missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/review-agents.py is missing" "$(cat "$ERR")"
cp "$DIR/lib/review-agents.py" "$MISSING/lib/"; rm -f "$MISSING/lib/pr-opening.sh"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/pr-opening.sh missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/pr-opening.sh is missing" "$(cat "$ERR")"
payload_of "$REPO" "echo hello" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 and a command that opens nothing still passes there" "0" "$rc"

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
  # Asked of the file, never by comparing its whole text: a failure then says one line, not the file.
  grep -qF -- 'REVIEWS BRANCH: <branch>' "$SKILL" && ok || bad "R7 a reviewer's brief carries the line the gate reads"
  grep -qF -- 'Push your branch.' "$RULES" && bad "R7 the agent rules no longer tell a builder to push its branch" || ok
  grep -qF -- 'Do not push' "$RULES" && ok || bad "R7 the agent rules tell a builder to hand back without pushing"
  grep -qF -- 'Review before the first push' "$GLOBAL" && ok || bad "R7 the global rules put every review before the first push"
else
  bad "R7 the orchestrate skill, its agent rules or the global rules are not beside this suite, so the order was not read"
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
