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
# The two pipes here (a ledger whose write never returns) are made by lib/fifo-gate.sh, whose keeper
# ends a wait at them by the same ceiling.
. "$DIR/lib/fifo-gate.sh" || { echo "FAIL: lib/fifo-gate.sh could not be read, so this suite's pipes would have no keeper"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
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
printf 'engine/sync.py:3: delete_event still swallows the error create_event now reports (L215). Should be: report it the same way. [severity: major]\n'
EOS
chmod +x "$FAKEBIN/claude"
cat > "$FAKEBIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG/gh-calls"
case "$*" in
  "auth status"*) exit 0 ;;
  "pr view"*) echo "no pull requests found for branch" >&2; exit 1 ;;
  "pr list"*)
    # The open pull requests the nudge asks for: FAKE_GH_LIST is the answer, FAKE_GH_LIST_FAIL
    # makes gh fail as a lapsed login does, FAKE_GH_LIST_HOLD makes it hang while that file is
    # there, up to the hang ceiling.
    if [ -n "${FAKE_GH_LIST_HOLD:-}" ]; then
      t0=$SECONDS
      while [ -e "$FAKE_GH_LIST_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
    fi
    [ -n "${FAKE_GH_LIST_FAIL:-}" ] && { echo "HTTP 401: Bad credentials (https://api.github.com/graphql)" >&2; exit 1; }
    printf '%s\n' "${FAKE_GH_LIST:-[]}"; exit 0 ;;
  "api repos/"*"/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw")
    [ -n "${FAKE_GH_SWITCH_HANG:-}" ] && exec /bin/sleep "$FAKE_GH_SWITCH_HANG"
    [ -n "${FAKE_GH_SWITCH_FAIL:-}" ] && { printf '%s\n' "$FAKE_GH_SWITCH_FAIL" >&2; exit 1; }
    if [ -z "${FAKE_GH_REPO_HIDDEN:-}" ] && [ -n "${FAKE_GH_SWITCH+set}" ]; then printf '%s\n' "$FAKE_GH_SWITCH"; exit 0; fi
    printf '%s\n' '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  "api repos/"*" --silent")
    [ -n "${FAKE_GH_REPO_HIDDEN:-}" ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    exit 0 ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
EOS
chmod +x "$FAKEBIN/gh"
unset FAKE_GH_SWITCH FAKE_GH_SWITCH_FAIL FAKE_GH_SWITCH_HANG FAKE_GH_REPO_HIDDEN GH_TOKEN GITHUB_TOKEN DRAFTS_UNTIL_TURN_GH 2>/dev/null || true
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
mkdir -p "$REPO/engine"
git init -q "$REPO"
G(){ git -C "$REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G symbolic-ref HEAD refs/heads/main
printf 'def create_event():\n    pass\ndef delete_event():\n    pass\n' > "$REPO/engine/sync.py"
G add engine/sync.py
G commit -q -m seed
G remote add origin https://github.com/acme/widget.git
G config url."$ORIGIN".insteadOf https://github.com/acme/widget.git
G push -q -u origin main 2>/dev/null
git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
G remote set-head origin main 2>/dev/null || true
G checkout -q -b feat/sync
printf 'def create_event():\n    raise OSError\ndef delete_event():\n    pass\n' > "$REPO/engine/sync.py"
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
import json, os, sys
kind, path, rid = sys.argv[1], sys.argv[2], sys.argv[3]
rest = sys.argv[4:]
SID = os.environ["TX_SID"]
def put(line):
    line.setdefault("sessionId", SID)
    open(path, "a").write(json.dumps(line, separators=(",", ":")) + "\n")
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
elif kind == "oddid":     # a launch in a shape the reader does not know, which names its agent
    line = result({"status": "launched_some_new_way", "agentId": "ag-" + rid})
elif kind == "queued":
    line = {"type": "queue-operation", "operation": "enqueue", "timestamp": "2026-12-03T19:12:00.000Z",
            "sessionId": SID, "content": notice(*rest)}
elif kind == "shown":
    line = {"type": "attachment", "timestamp": "2026-12-03T19:12:05.000Z",
            "attachment": {"type": "queued_command", "prompt": notice(*rest)}}
elif kind in ("stop", "stopped"):  # a TaskStop call naming rest[0], or the call's agent
    line = {"type": "assistant", "timestamp": "2026-12-03T19:05:00.000Z",
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_stop" + rid,
                        "name": "TaskStop", "input": {"task_id": rest[0] if rest else "ag-" + rid}}]}}
    if kind == "stopped":  # and TaskStop's answer that it stopped the agent
        put(line)
        kind, rest = "stopsaid", ["ok", "Successfully stopped task: ag-%s (Review of the sync fix)" % rid]
if kind == "stopsaid":    # TaskStop's answer to that call: rest = ok or error, then its text
    block = {"type": "tool_result", "tool_use_id": "toolu_stop" + rid, "content": rest[1]}
    if rest[0] == "error":
        block["is_error"] = True
    line = {"type": "user", "timestamp": "2026-12-03T19:05:01.000Z",
            "toolUseResult": "Error: " + rest[1] if rest[0] == "error" else {"message": rest[1], "task_id": "ag-" + rid},
            "message": {"role": "user", "content": [block]}}
elif kind == "send":      # a SendMessage call, the rest[0]th of this record: to rest[1], or the call's agent
    line = {"type": "assistant", "timestamp": "2026-12-03T19:30:00.000Z",
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_send%s%s" % (rest[0], rid),
                        "name": "SendMessage", "input": {"to": rest[1] if len(rest) > 1 else "ag-" + rid,
                                                         "message": "Check the new head again and report."}}]}}
elif kind == "sent":      # its answer: rest[1] is resumed, queued, plain or error; rest[2] the agent it names
    block = {"type": "tool_result", "tool_use_id": "toolu_send%s%s" % (rest[0], rid), "content": "x"}
    line = {"type": "user", "timestamp": "2026-12-03T19:30:01.000Z", "message": {"role": "user", "content": [block]}}
    woke = rest[2] if len(rest) > 2 else "ag-" + rid
    if rest[1] == "resumed":
        line["toolUseResult"] = {"success": True, "message": "x", "pin": None, "resumedAgentId": woke, "revivedAgentId": woke}
    elif rest[1] == "queued":
        line["toolUseResult"] = {"success": True, "message": "x", "pin": None}
    elif rest[1] == "error":
        block["is_error"] = True
        line["toolUseResult"] = "Error: x"
elif kind in ("requeued", "reshown"):  # a notice naming the agent and not the call: rest[0] is the send it carries, or -; rest[1] its status
    use = "" if rest[0] == "-" else "<tool-use-id>toolu_send%s%s</tool-use-id>\n" % (rest[0], rid)
    text = ("<task-notification>\n<task-id>ag-%s</task-id>\n%s<output-file>/tmp/out</output-file>\n"
            "<status>%s</status>\n<summary>Agent done</summary>\n</task-notification>"
            % (rid, use, rest[1] if len(rest) > 1 else "completed"))
    if kind == "requeued":
        line = {"type": "queue-operation", "operation": "enqueue", "timestamp": "2026-12-03T19:40:00.000Z",
                "sessionId": SID, "content": text}
    else:
        line = {"type": "attachment", "timestamp": "2026-12-03T19:40:05.000Z",
                "attachment": {"type": "queued_command", "prompt": text}}
elif kind == "line":      # a notice line put together from pieces, in the call's own name or not: rest[0] is queued,
                          # shown (an attachment line) or said (a user line of plain text), and each piece after it is
                          # either loose text or block=<task id>,<tool use id or ->,<status>,<its summary>
    def piece(p):
        if not p.startswith("block="):
            return p
        task, use, status, summary = p[6:].split(",", 3)
        return ("<task-notification>\n<task-id>%s</task-id>\n%s<output-file>/srv/out</output-file>\n"
                "<status>%s</status>\n<summary>%s</summary>\n</task-notification>"
                % (task, "" if use == "-" else "<tool-use-id>%s</tool-use-id>\n" % use, status, summary))
    text = "".join(piece(p) for p in rest[1:])
    if rest[0] == "queued":
        line = {"type": "queue-operation", "operation": "enqueue", "timestamp": "2026-12-03T19:50:00.000Z",
                "sessionId": SID, "content": text}
    elif rest[0] == "shown":
        line = {"type": "attachment", "timestamp": "2026-12-03T19:50:05.000Z",
                "attachment": {"type": "queued_command", "prompt": text}}
    else:
        line = {"type": "user", "timestamp": "2026-12-03T19:50:05.000Z", "message": {"role": "user", "content": text}}
elif kind == "bash":      # a Bash call: rest[0] is its command
    line = {"type": "assistant", "timestamp": "2026-12-03T19:20:00.000Z",
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": rid, "name": "Bash",
                        "input": {"command": rest[0]}}]}}
elif kind == "tail":      # what Claude Code writes that is no line of the conversation, two of them stamped rest[0]
    for line in ({"type": "last-prompt", "lastPrompt": "open it"}, {"type": "custom-title", "customTitle": "Sync fix"},
                 {"type": "attachment", "timestamp": rest[0], "attachment": {"type": "hook_success"}},
                 {"type": "api-request", "timestamp": rest[0]}, {"type": "cost-state"}):
        put(line)
    sys.exit(0)
elif kind == "raw":       # rest[0] is written as it is
    open(path, "a").write(rest[0] + "\n"); sys.exit(0)
put(line)
PY
tx(){ python3 "$WORKDIR/tx.py" "$@"; }
# The record sits where a real one does, under a home folder and then .claude/projects, and the
# login is an invented one that holds the letters gh, as a real login can: those letters and the
# word projects are then in every payload, whatever the command (claude-config#4358).
HOME_PARENT="Users"   # joined below, so this file holds no home folder's path as text
HOME_SHAPE="$WORKDIR/$HOME_PARENT/robin-knightley"
# A record is named for its session and each of its lines carries that id, which is what ties it
# to the session a hook's payload names.
SID="0f9d2c1e-5a4b-4c3d-9e8f-7a6b5c4d3e2f"
export TX_SID="$SID"
TX="$HOME_SHAPE/.claude/projects/-Users-robin-knightley-Apps-widget/$SID.jsonl"
mkdir -p "${TX%/*}"
new_tx(){ : > "$TX"; printf '{"type":"user","timestamp":"2026-12-03T18:59:00.000Z","sessionId":"%s","message":{"role":"user","content":"go"}}\n' "$SID" >> "$TX"; }
review_line(){ tx agent "$TX" "$1" "Review of the sync fix" "Read the rules first." "$2" "Read the diff and report."; }
review_of(){ review_line "$1" "REVIEWS BRANCH: ${2:-feat/sync}"; }

# The payload carries the session's id and the id of the call being judged, as a real one does.
# PAYLOAD_DESC and PAYLOAD_AGENT add the call's description and a subagent's id, PAYLOAD_NO_CWD
# takes its folder out, and PAYLOAD_SESSION names another session, or none with a dash.
CALL="toolu_call0"; calln=0
payload_of(){ # <cwd> <command> [transcript, or - for none] [tool use id, or - for none]
  python3 -c 'import json,os,sys
d={"session_id":os.environ.get("PAYLOAD_SESSION") or os.environ["TX_SID"],"cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]}}
if d["session_id"] == "-": del d["session_id"]
if sys.argv[3] != "-": d["transcript_path"]=sys.argv[3]
if sys.argv[4] != "-": d["tool_use_id"]=sys.argv[4]
if os.environ.get("PAYLOAD_DESC"): d["tool_input"]["description"]=os.environ["PAYLOAD_DESC"]
if os.environ.get("PAYLOAD_AGENT"): d["agent_id"]=os.environ["PAYLOAD_AGENT"]
if os.environ.get("PAYLOAD_NO_CWD"): del d["cwd"]
print(json.dumps(d))' "$1" "$2" "${3:-$TX}" "${4:-$CALL}"
}
OUT="$WORKDIR/out"; ERR="$WORKDIR/err"
# The wait for a call not yet written to the record is a program here, never a real sleep.
printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKEBIN/no-sleep"; chmod +x "$FAKEBIN/no-sleep"
export REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/no-sleep"
# The reader's clock is the moment the records here are stamped for, never the Mac's, so no
# record of a session at work reads as one Claude Code stopped writing days ago.
epoch_of(){ python3 -c 'import calendar, sys, time; print(calendar.timegm(time.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ")))' "$1"; }
export REVIEW_BEFORE_PR_NOW="$(epoch_of 2026-12-03T19:00:00Z)"
# How long a refusal's ledger write may take before the gate stops it: the hang ceiling here, so a
# loaded Mac never loses a line a case reads. The one case of a write that never returns sets its own.
export REVIEW_BEFORE_PR_LEDGER_SECONDS="$HANG_S"
WHY_LINE="A fix pushed after a pull request opens starts every check again, so every review of a branch finishes before its pull request opens (claude-config#4358)."
# Each call fired here is written to the record it names first, so the gate reads up to it with no
# wait. A real session's record rarely holds the call when its hook starts (0 of 23 calls measured
# 2026-12-07, #4585), and the cases that set NO_CALL_LINE stand in for that.
fire(){ # <cwd> <command> [transcript] -> sets rc, out (stdout), err (stderr)
  calln=$((calln + 1)); CALL="toolu_call$calln"
  local t="${3:-$TX}"
  if [ -f "$t" ] && [ -z "${NO_CALL_LINE:-}" ]; then tx bash "$t" "$CALL" "$2"; fi
  payload_of "$@" | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
  out="$(cat "$OUT")"; err="$(cat "$ERR")"
}
LEDGER="$AI_REVIEW_STATE_DIR/pr-opening-refusals.tsv"
ledger_lines(){ if [ -f "$LEDGER" ]; then grep -c . "$LEDGER"; else echo 0; fi; }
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
# The word gh made by a pair of braces: both shells run env -u Xh gh pr create.
fire "$REPO" 'env -u {X,g}h pr create --title "Sync fix" --body-file body.md'
check_eq "#5178 an opening whose gh a pair of braces makes is refused as the plain one is" "2" "$rc"
check "#5178 and for the reason the plain one is" "is still running (" "$err"
fire "$REPO" 'ls src/{a,b}'
check_eq "#5178 control: a pair of braces that opens nothing passes" "0|" "$rc|$out$err"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_GATE="$GATE"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  GATE="$WORKDIR/bp-$bp_how/review-before-pr-gate.sh"
  fire "$REPO" 'env -u {X,g}h pr create --title "Sync fix" --body-file body.md'
  check_eq "#5178 an opening whose gh a pair of braces makes is refused, with lib/brace-pair.sh $bp_how" "2" "$rc"
  check "#5178 and for the reason the plain one is, with lib/brace-pair.sh $bp_how" "is still running (" "$err"
  fire "$REPO" 'ls src/{a,b}'
  check_eq "#5178 control: a pair of braces that opens nothing passes, with lib/brace-pair.sh $bp_how" "0|" "$rc|$out$err"
done
GATE="$KEPT_GATE"
out_running="$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
check_eq "the outcome verb reads a review in flight as running" "running" "${out_running%%$'\t'*}"
# A start it cannot read is a dash, never a count of seconds from now.
pend="$(final_of "$HEAD_SHA").pending"
cp "$pend" "$WORKDIR/pending.kept"
grep -v '^started=' "$WORKDIR/pending.kept" > "$pend"
check_eq "the outcome verb says a running review's unreadable start as a dash" "running	-	-" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA" | cut -f1-3)"
cp "$WORKDIR/pending.kept" "$pend"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review never finished"

fire "$REPO" "$CREATE"
check_eq "R2 an opening whose review has findings nobody read is refused" "2" "$rc"
check "R2 it names the case" "FINDINGS UNREAD: the lessons review" "$err"
check "R2 it names the finding itself" "delete_event still swallows" "$err"
check "R2 it says where findings are read" "push the branch" "$err"
check_not "R2 and it is not called still running" "STILL RUNNING" "$err"
check_eq "the outcome verb reads a finished review's status" "finished	ok" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA" | cut -f1,2)"
check_eq "and the outcome verb started nothing" "1" "$(calls)"
# Either end of a finished review it cannot read is a dash, never a duration counted from zero.
fin="$(final_of "$HEAD_SHA")"
cp "$fin" "$WORKDIR/final.kept"
grep -v '^started=' "$WORKDIR/final.kept" > "$fin"
check_eq "the outcome verb says a finished review's unreadable start as a dash" "finished	ok	-	-" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
grep -v '^finished=' "$WORKDIR/final.kept" > "$fin"
check_eq "and its unreadable end as a dash" "finished	ok	-	-" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
cp "$WORKDIR/final.kept" "$fin"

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

# #5410: a head with no review. The gate never does the start of one inside its own time limit:
# the check writes the pending marker and hands the start to a process of its own, and waits for it
# only as long as the gate allows. A head whose push skipped the review is refused by name at once.
# A stand in for git holds the start at the first data file it may leave out, for as long as a hold
# file is there: one of the per file diffs a branch of many data files makes one of per file, so a
# held start is a branch whose start outlasts the gate's own stop, with no clock involved.
REAL_GIT="$(command -v git)"; export REAL_GIT
HOLDBIN="$WORKDIR/holdbin"; mkdir -p "$HOLDBIN"
cat > "$HOLDBIN/git" <<'EOS'
#!/usr/bin/env bash
case " $* " in
  *" -U20 "*" :(literal)scripts/fixtures/"*)
    if [ -n "${PRR_TEST_HOLD:-}" ] && [ -e "$PRR_TEST_HOLD" ]; then
      printf 'held %s\n' "$$" >> "$PRR_TEST_HOLD_LOG"
      t0=$SECONDS
      while [ -e "$PRR_TEST_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
      printf 'ended %s\n' "$$" >> "$PRR_TEST_HOLD_LOG"
    fi ;;
esac
exec "$REAL_GIT" "$@"
EOS
chmod +x "$HOLDBIN/git"
export PRR_TEST_HOLD="$WORKDIR/git-hold" PRR_TEST_HOLD_LOG="$WORKDIR/git-hold.log"
DATA_WT="$WORKDIR/data-wt"
G worktree add -q -b feat/data "$DATA_WT" feat/sync
D(){ git -C "$DATA_WT" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
mkdir -p "$DATA_WT/scripts/fixtures"
for n in 01 02 03 04 05 06 07 08 09 10 11 12; do seq 1 300 | sed "s/^/md$n /" > "$DATA_WT/scripts/fixtures/f$n.json"; done
printf 'def more():\n    pass\n' >> "$DATA_WT/engine/sync.py"
D add scripts/fixtures engine/sync.py
D commit -q -m "data"
DATA_HEAD="$(D rev-parse HEAD)"
DATA_PENDING="$(final_of "$DATA_HEAD").pending"
export FAKE_CLAUDE_OUT='No issues found.'

reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 an opening whose head has no review, with a start that outlasts the gate, is refused" "2" "$rc"
check "#5410 as still running" "STILL RUNNING: the lessons review of" "$err"
check_not "#5410 never as a record the gate ran out of time to read" "RECORD NOT READ" "$err"
check "#5410 the start's pending marker is there for the next try to find" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start the gate handed off went on to a review, which finished"

reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
bash "$LIB" skipped --dir "$DATA_WT" --sha "$DATA_HEAD" >/dev/null 2>&1
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 an opening whose push skipped the review is refused" "2" "$rc"
check "#5410 by name" "REVIEW SKIPPED AT PUSH" "$err"
check "#5410 saying the review was started now in the background" "started now in the background" "$err"
check "#5410 and to open it again once that review finishes" "run this gh pr create again" "$err"
check_not "#5410 never as a record the gate ran out of time to read" "RECORD NOT READ" "$err"
check "#5410 its start's pending marker is there" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review the skipped head's opening started finished"
fire "$DATA_WT" "$CREATE"
check_eq "#5410 once that review finished with nothing found, the opening goes through" "0|" "$rc|$err"

# A start killed outright (a restart of the Mac) leaves its marker and no process. The next opening
# holds the pull request and starts the setup again, as it would a start that died and left
# nothing; it never opens on an abandoned record, which the gate does not hold.
dead_pid(){ local p; true & p=$!; wait "$p"; printf '%s' "$p"; }
dead_start(){ # <started> [pid] [its start time]: a marker of a start of DATA_HEAD, by default one whose process is gone
  mkdir -p "$AI_REVIEW_STATE_DIR"
  printf 'repo=data-wt\nbranch=feat/data\nsha=%s\nstarted=%s\ndeadline=%s\nkind=pr\nphase=starting\nstarter=%s\nstarter_start=%s\n' \
    "$DATA_HEAD" "$1" "$PR_REVIEW_DEADLINE_SECONDS" "${2:-$(dead_pid)}" "${3-Thu Jan  1 00:00:00 1970}" > "$DATA_PENDING"
}
DATA_FINAL="$(final_of "$DATA_HEAD")"
held_count(){ if [ -f "$PRR_TEST_HOLD_LOG" ]; then grep -c '^held ' "$PRR_TEST_HOLD_LOG"; else echo 0; fi; }
startc_of(){ LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" | sed -e 's/^ *//' -e 's/ *$//'; }   # the fixed form, read here on its own
alive(){ kill -0 "$1" 2>/dev/null && echo yes || echo no; }
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
printf 'pr-review.sh: line 1: boom: unbound variable\n' > "$DATA_FINAL.startlog"
printf 'It is still preparing.\n' > "$DATA_FINAL.startsaid.part"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start killed outright, past its deadline, never opens the pull request" "2" "$rc"
check "#5410 it is held as still running" "STILL RUNNING: " "$err"
check "#5410 saying the start before failed, not as a first start" "START FAILED" "$err"
check "#5410 and why: its process was gone" "its process was gone" "$err"
check "#5410 naming the file that keeps what it wrote" "$DATA_FINAL.startfail" "$err"
check "#5410 that file keeps the dead start's error output" "boom: unbound variable" "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
check "#5410 and what it last said" "It is still preparing." "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
check_not "#5410 and is never recorded as abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
if [ "$rc" -eq 2 ]; then
  hang_wait '[ "$(calls)" -ge 1 ]'
  check_eq "#5410 the setup was started again, as far as a reviewer" "1" "$(calls)"
fi
wait_final "$DATA_HEAD" || bad "#5410 the start begun again finished its review"
check_eq "#5410 a start that ends as a start should takes the failed start's file down" "no" "$([ -e "$DATA_FINAL.startfail" ] && echo yes || echo no)"

# A start begun under one time zone and checked from another is the same live start (#2828): its
# start time is recorded and read in one fixed form, so it is never taken for dead and begun twice.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
export TZ=UTC0
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING" 2>/dev/null)"
export TZ=Asia/Tokyo
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
unset TZ
check_eq "#5410 a start checked from another time zone holds the pull request" "2" "$rc"
check_not "#5410 and is never read as a start that failed" "START FAILED" "$err"
check "#5410 its marker still names the first start" "starter=$first"$'\n' "$(cat "$DATA_PENDING" 2>/dev/null)"$'\n'
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start checked from another zone finished its review"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 one start ran, so one reviewer" "1" "$(calls)"
check "#5410 and the review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A start still running past its deadline (a Mac that slept in the middle of it) is stopped before
# its marker is taken down, so the start begun again is the only one writing.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING" 2>/dev/null)"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start past its deadline, still running, holds the pull request" "2" "$rc"
check "#5410 saying it ran past its deadline and was stopped" "deadline, so it was stopped and taken down" "$err"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 the start past its deadline was stopped" "no" "$(alive "$first")"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after the stopped one finished its review"
check_eq "#5410 only the start begun again reached a reviewer" "1" "$(calls)"
check "#5410 and its review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# Orders forced with stand ins that only wait, then run the real program, each on the PATH of
# the one process whose order is forced. ORDER_ARMED names which one acts, once.
ORDERBIN="$WORKDIR/orderbin"; TOUCHBIN="$WORKDIR/touchbin"; mkdir -p "$ORDERBIN" "$TOUCHBIN"
export ORDER_ARMED="$WORKDIR/order-armed" ORDER_START="$WORKDIR/order-start" ORDER_TOUCH_HOLD="$WORKDIR/order-touch-hold" ORDER_TOUCH_LOG="$WORKDIR/order-touch.log"
export FAKE_CLAUDE_HOLD="$WORKDIR/claude-hold"
cat > "$TOUCHBIN/touch" <<'EOS'
#!/usr/bin/env bash
case "$*" in *.updated*)
  if [ -e "$ORDER_TOUCH_HOLD" ]; then
    printf 'held %s\n' "$$" >> "$ORDER_TOUCH_LOG"
    t0=$SECONDS
    while [ -e "$ORDER_TOUCH_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done
  fi ;;
esac
exec /usr/bin/touch "$@"
EOS
# The check's listing of the processes under a start it is about to stop: the start is let go first,
# and the listing waits until the start has written its next note or ended.
cat > "$ORDERBIN/ps" <<'EOS'
#!/usr/bin/env bash
if [ -e "$ORDER_ARMED" ] && [ "$(cat "$ORDER_ARMED")" = ps ]; then
  case " $* " in *" -A "*)
    rm -f "$ORDER_ARMED"; : > "$ORDER_TOUCH_HOLD"; rm -f "$PRR_TEST_HOLD"
    p="$(cat "$ORDER_START")"; t0=$SECONDS
    while [ ! -s "$ORDER_TOUCH_LOG" ] && kill -0 "$p" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done ;;
  esac
fi
# The check's read of a start's start time, after its look at the pid found it running: the start is
# let go first, and the read waits until the start has ended.
if [ -e "$ORDER_ARMED" ] && [ "$(cat "$ORDER_ARMED")" = lstart ]; then
  p="$(cat "$ORDER_START")"
  case " $* " in *lstart*" -p $p "*)
    rm -f "$ORDER_ARMED" "$PRR_TEST_HOLD"; t0=$SECONDS
    while kill -0 "$p" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done ;;
  esac
fi
exec /bin/ps "$@"
EOS
# The check's read of a start's start time, between its read of the pid and its look at the pid: the
# start is let go first, and the read waits until the start has ended.
cat > "$ORDERBIN/awk" <<'EOS'
#!/usr/bin/env bash
if [ -e "$ORDER_ARMED" ] && [ "$(cat "$ORDER_ARMED")" = awk ]; then
  case " $* " in *"k=starter_start="*)
    rm -f "$ORDER_ARMED" "$PRR_TEST_HOLD"
    p="$(cat "$ORDER_START")"; t0=$SECONDS
    while kill -0 "$p" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done ;;
  esac
fi
exec /usr/bin/awk "$@"
EOS
chmod +x "$TOUCHBIN/touch" "$ORDERBIN/ps" "$ORDERBIN/awk"

# A stop decided while the start was about to hand over to its reviewer: the start is never stopped
# between writing the reviewer's marker and launching the reviewer, which would leave a marker no
# reviewer owns, to be recorded abandoned, a record this gate does not hold.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG" "$ORDER_TOUCH_LOG" "$ORDER_TOUCH_HOLD"; : > "$PRR_TEST_HOLD"
PATH="$TOUCHBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
printf 'ps' > "$ORDER_ARMED"
PATH="$ORDERBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
rm -f "$ORDER_TOUCH_HOLD"
check_eq "#5410 a stop decided as the start hands over holds the pull request" "2" "$rc"
check_eq "#5410 the order was forced: the check listed the start's processes" "no" "$([ -e "$ORDER_ARMED" ] && echo yes || echo no)"
hang_wait '[ "$(calls)" -ge 1 ]'
wait_final "$DATA_HEAD" || bad "#5410 the review after a stop at the hand over finished"
check_eq "#5410 a reviewer ran, once" "1" "$(calls)"
check "#5410 and the head's review finished as a review, never abandoned" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A start that hands over to its reviewer and ends between the nudge's read of its marker and its
# look at the pid reads as gone. Looked at again with the hand over held, the marker is the
# reviewer's: it is left, and no second start or reviewer begins. (A check decides from one read of
# the marker and looks at the pid with no program run in between, so this order is forced here on
# the nudge, which reads the start time with a program.)
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"; : > "$FAKE_CLAUDE_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
printf 'awk' > "$ORDER_ARMED"
printf '{"session_id":"n5410race","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | PATH="$ORDERBIN:$PATH" bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 the order was forced: the nudge read the start time" "no" "$([ -e "$ORDER_ARMED" ] && echo yes || echo no)"
check_eq "#5410 a marker handed over as the nudge judged its start is left standing" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_not "#5410 as the reviewer's, never the start's" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 and the start that handed over is never said to have failed" "no" "$([ -e "$DATA_FINAL.startfail" ] && echo yes || echo no)"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the next opening is held while that reviewer runs" "2" "$rc"
rm -f "$FAKE_CLAUDE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review handed over as it was judged finished"
runners_done || bad "#5410 a runner was still going after the review handed over as it was judged"
check_eq "#5410 one reviewer, never a second start's" "1" "$(calls)"

# A start that hands over to its reviewer and ends while a check judges it past its deadline (between
# the check's look at its pid and its read of its start time) is looked at again with the hand over
# held: the marker is the reviewer's, so it is left, never taken down as the start's.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"; : > "$FAKE_CLAUDE_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
printf 'lstart' > "$ORDER_ARMED"
PATH="$ORDERBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the order was forced: the check read the start's start time" "no" "$([ -e "$ORDER_ARMED" ] && echo yes || echo no)"
check_eq "#5410 a check judging a start past its deadline as it hands over holds the pull request" "2" "$rc"
check_eq "#5410 the marker handed over as the check judged its start is left standing" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_not "#5410 as the reviewer's, never taken down as the start's" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 and the start that handed over is never said to have failed, by the check" "no" "$([ -e "$DATA_FINAL.startfail" ] && echo yes || echo no)"
rm -f "$FAKE_CLAUDE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review handed over as a check judged it finished"
runners_done || bad "#5410 a runner was still going after the review handed over as a check judged it"
check_eq "#5410 one reviewer, never a second start's, after the check's look" "1" "$(calls)"

# A start past its deadline whose process cannot be proved to be that start (its start time was not
# recorded) is taken down but never signaled, and the words say it was not stopped.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
/bin/sleep 300 & other=$!
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))" "$other" ""
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start that cannot be proved holds the pull request" "2" "$rc"
check "#5410 saying it was not signaled" "so it was not signaled" "$err"
check_not "#5410 and never that it was stopped" "so it was stopped" "$err"
check_eq "#5410 the process it names is never signaled" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after the unprovable one finished its review"

# The hand over held by another process (a second check in its takedown, the nudge, or the start
# handing over) when a check meets a start past its deadline: the check answers still starting and
# leaves it for the next try, never records it abandoned, a record this gate does not hold.
hand_over_by(){ # <pid> <taken>: a hand over file of DATA_HEAD's marker naming that process
  printf 'pid=%s\nstart=%s\ntaken=%s\n' "$1" "$(startc_of "$1")" "$2" > "$DATA_PENDING.handover"
}
reset_state; new_tx
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
/bin/sleep 300 & other=$!
hand_over_by "$other" "$(date +%s)"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a dead start past its deadline, its hand over held by a live process, holds the pull request" "2" "$rc"
check_not "#5410 and is never recorded abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
check "#5410 its marker is left for the next try" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
# Once that holder is gone, its file is taken back and the start begun again.
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 with the holder gone, the next try holds and starts it again" "2" "$rc"
check "#5410 saying the start before failed" "START FAILED" "$err"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after a dead holder's hand over finished its review"
check_eq "#5410 one reviewer" "1" "$(calls)"
check "#5410 and a review, never abandoned" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
check_eq "#5410 the dead holder's file is gone" "no" "$([ -e "$DATA_PENDING.handover" ] && echo yes || echo no)"

# A hand over held past its bound by a process that is alive (its start time unread, its pid reused)
# is taken back: no holder keeps a head waiting.
reset_state; new_tx
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
/bin/sleep 300 & other=$!
hand_over_by "$other" "$(( $(date +%s) - 1000 ))"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a hand over held past its bound holds the pull request" "2" "$rc"
check "#5410 and is taken back, the start begun again" "START FAILED" "$err"
check_eq "#5410 its holder is never signaled" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
wait_final "$DATA_HEAD" || bad "#5410 the start begun after a hand over past its bound finished its review"
check "#5410 and its review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A live start past its deadline that is handing over to its reviewer when a check comes: held as
# still starting for that moment, then its reviewer's review, never abandoned while it runs.
DATEBIN="$WORKDIR/datebin"; mkdir -p "$DATEBIN"
export ORDER_DATE_HOLD="$WORKDIR/order-date-hold" ORDER_DATE_LOG="$WORKDIR/order-date.log"
cat > "$DATEBIN/date" <<'EOS'
#!/usr/bin/env bash
# Holds the start's first clock read made while it holds the hand over.
if [ -e "$ORDER_DATE_HOLD" ] && [ "$*" = "+%s" ]; then
  for h in "$AI_REVIEW_STATE_DIR"/*.pending.handover; do
    if [ -f "$h" ] && [ "$(sed -n 's/^pid=//p' "$h")" = "$(cat "$ORDER_START" 2>/dev/null)" ]; then
      printf 'held\n' >> "$ORDER_DATE_LOG"
      t0=$SECONDS
      while [ -e "$ORDER_DATE_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done
    fi
  done
fi
exec /bin/date "$@"
EOS
chmod +x "$DATEBIN/date"
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG" "$ORDER_DATE_LOG"; : > "$PRR_TEST_HOLD"; : > "$ORDER_DATE_HOLD"
PATH="$DATEBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
rm -f "$PRR_TEST_HOLD"
hang_wait '[ -s "$ORDER_DATE_LOG" ]'
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start handing over past its deadline holds the pull request" "2" "$rc"
check_eq "#5410 the order was forced: the start held the hand over" "1" "$(grep -c held "$ORDER_DATE_LOG" 2>/dev/null)"
check_not "#5410 and is never recorded abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
rm -f "$ORDER_DATE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start that was handing over finished its review"
check_eq "#5410 its one reviewer ran" "1" "$(calls)"
check "#5410 and the head's review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A start held up inside its hand over past the bound, which cannot be proved and so is not signaled,
# has its hand over taken back by a check, which starts it again. Let go, its rename of the
# reviewer's marker is refused: it launches no second reviewer, leaves the new start's marker as it
# is, and leaves the review's input that the new start's reviewer reads.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG" "$ORDER_DATE_LOG"; : > "$PRR_TEST_HOLD"; : > "$ORDER_DATE_HOLD"; : > "$FAKE_CLAUDE_HOLD"
PATH="$DATEBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING")"; printf '%s' "$first" > "$ORDER_START"
rm -f "$PRR_TEST_HOLD"
hang_wait '[ -s "$ORDER_DATE_LOG" ]'
sed -e "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" -e 's/^starter_start=.*/starter_start=/' "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
/bin/sleep 1.2
AR_HANDOVER_HOLD_SECONDS=0 PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a hand over taken back from a start held up inside it holds the pull request" "2" "$rc"
check "#5410 and the start is begun again" "START FAILED" "$err"
hang_wait '[ "$(calls)" -ge 1 ] && [ -e "$DATA_PENDING" ] && ! grep -q "^phase=starting" "$DATA_PENDING" 2>/dev/null'
second_marker="$(cat "$DATA_PENDING" 2>/dev/null)"
rm -f "$ORDER_DATE_HOLD"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 the order was forced: the first start was let go and ended" "no" "$(alive "$first")"
check_eq "#5410 the start whose hand over was taken back launches no second reviewer" "1" "$(calls)"
check_eq "#5410 and leaves the new start's reviewer's marker as it was" "$second_marker" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 and the review's input that reviewer reads" "yes" "$([ -e "${DATA_FINAL%.txt}.diff" ] && echo yes || echo no)"
rm -f "$FAKE_CLAUDE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review begun again after a hand over was taken back finished"
runners_done || bad "#5410 a runner was still going after the hand over was taken back"
check_eq "#5410 one reviewer in all" "1" "$(calls)"
check "#5410 and the head's review finished as a review, after the take back" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# The guard's perl failing at the start's write of the reviewer's marker never ends in a record the
# pull request gate lets through: a gate must never loosen on its own, so a failure of the guard
# holds the pull request. The stand in answers only
# the guard's own perl and runs the real one for every other.
PERLBIN="$WORKDIR/perlbin"; mkdir -p "$PERLBIN"
export ORDER_PERL_FAIL="$WORKDIR/order-perl-fail"
cat > "$PERLBIN/perl" <<'EOS'
#!/usr/bin/env bash
case "$*" in *handover.guard*)
  if [ -e "$ORDER_PERL_FAIL" ]; then
    case "$(cat "$ORDER_PERL_FAIL")" in
      all) exit 127 ;;
      put) [ "${3:-}" = put ] && exit 2 ;;
    esac
  fi ;;
esac
exec /usr/bin/perl "$@"
EOS
chmod +x "$PERLBIN/perl"
# The lock not taken within the guard's own wait (ar__handover_guarded): the start leaves its head
# starting, and the next check begins it again.
reset_state; new_tx; printf 'put' > "$ORDER_PERL_FAIL"
PATH="$PERLBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start whose guard is not taken holds the pull request" "2" "$rc"
hang_wait 'grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING" 2>/dev/null)"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 and writes no record" "no" "$([ -e "$DATA_FINAL" ] && echo yes || echo no)"
check "#5410 leaving its head starting" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 with no reviewer" "0" "$(calls)"
rm -f "$ORDER_PERL_FAIL"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the next opening still holds it" "2" "$rc"
check "#5410 and begins it again" "START FAILED" "$err"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after a guard not taken finished its review"
check_eq "#5410 one reviewer, after the guard not taken" "1" "$(calls)"
check "#5410 and a review, after the guard not taken" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
# No perl: a start failure the gate holds, naming perl, and the same on every try until perl is found.
reset_state; new_tx; printf 'all' > "$ORDER_PERL_FAIL"
PATH="$PERLBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start with no perl holds the pull request" "2" "$rc"
hang_wait '[ -s "$DATA_FINAL.startfail" ] && [ ! -e "$DATA_PENDING" ] && [ ! -e "$DATA_PENDING.handover" ]'
check "#5410 and fails naming perl" "perl, which guards that hand over, was not found" "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
check_eq "#5410 writing no record" "no" "$([ -e "$DATA_FINAL" ] && echo yes || echo no)"
check_eq "#5410 and leaving no hand over file" "no" "$([ -e "$DATA_PENDING.handover" ] && echo yes || echo no)"
PATH="$PERLBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the next opening with no perl still holds it" "2" "$rc"
check "#5410 saying START FAILED with perl as the reason" "START FAILED: the lessons review of" "$err"
check "#5410 naming perl" "perl, which guards that hand over" "$err"
hang_wait '[ ! -e "$DATA_PENDING" ]'
check_eq "#5410 with no reviewer, with no perl" "0" "$(calls)"
rm -f "$ORDER_PERL_FAIL"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
wait_final "$DATA_HEAD" || bad "#5410 the start begun once perl was there again finished its review"
check "#5410 once perl is found, a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A dead start's marker left beside the head's record (the start wrote the record, then could not
# take its marker down) is removed, by a check and by the nudge, never left for ever.
reset_state; new_tx
dead_start "$(( $(date +%s) - 5 ))"
printf 'repo=data-wt\nbranch=feat/data\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nbase=\nfindings=\n\nNo issues found.\n' "$DATA_HEAD" > "$DATA_FINAL"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a check removes a dead start's marker left beside a record" "no" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check "#5410 and the record stands" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
printf '{"session_id":"n5410beside","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 so does the nudge" "no" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check "#5410 leaving the record" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
# The nudge leaves a dead start's marker whose hand over is held by a live process.
rm -f "$DATA_FINAL"
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
/bin/sleep 300 & other=$!
hand_over_by "$other" "$(date +%s)"
printf '{"session_id":"n5410busy","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 the nudge leaves a marker whose hand over another process holds" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_not "#5410 never recording it abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$DATA_PENDING" "$DATA_PENDING.handover"
unset FAKE_CLAUDE_HOLD

# A marker naming a pid that now belongs to another process (the pid was reused) is a dead start:
# taken down and begun again, and that other process is never signaled.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
/bin/sleep 300 & other=$!
dead_start "$(date +%s)" "$other"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a marker naming a reused pid holds the pull request" "2" "$rc"
check_not "#5410 and is taken down and begun again" "starter=$other"$'\n' "$(cat "$DATA_PENDING" 2>/dev/null)"$'\n'
check_eq "#5410 the process that has the pid now is never signaled" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after the reused pid finished its review"

# Two checks at once begin one start between them: the marker is claimed whole, by one of them.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
for w in a b; do
  ( PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 bash "$LIB" check --gate push --within 0 --dir "$DATA_WT" --sha "$DATA_HEAD" </dev/null >/dev/null 2>&1
    echo "$?" > "$WORKDIR/two-$w" ) &
done
wait
check_eq "#5410 two checks at once both hold" "3 3" "$(cat "$WORKDIR/two-a" 2>/dev/null) $(cat "$WORKDIR/two-b" 2>/dev/null)"
hang_wait '[ "$(held_count)" -ge 1 ]'
check_eq "#5410 and the marker names one start" "1" "$(grep -c '^starter=' "$DATA_PENDING" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start two checks began finished its review"
check_eq "#5410 one start, so one reviewer" "1" "$(calls)"
reset_state; new_tx
dead_start "$(date +%s)"
dead="$(sed -n 's/^starter=//p' "$DATA_PENDING")"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start killed outright inside its deadline holds the pull request" "2" "$rc"
check_not "#5410 and its marker is taken down and the setup started again" "starter=$dead"$'\n' "$(cat "$DATA_PENDING" 2>/dev/null)"$'\n'
wait_final "$DATA_HEAD" || bad "#5410 the start begun again inside the deadline finished its review"
# The nudge, which sweeps markers past their deadline on every prompt, takes such a marker down too.
reset_state
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
printf '{"session_id":"n5410","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_not "#5410 the nudge never records a dead start as abandoned" "status=abandoned" "$(cat "$(final_of "$DATA_HEAD")" 2>/dev/null)"
check_eq "#5410 it takes the dead start's marker down" "no" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check "#5410 keeping why, for the next check to say" "its process was gone" "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
# A start still running, however old, is the next check's to stop: the nudge leaves it be.
reset_state
/bin/sleep 300 & other=$!
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))" "$other" "$(startc_of "$other")"
printf '{"session_id":"n5410","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 the nudge leaves a live start's marker standing" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_eq "#5410 and never signals it" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$DATA_PENDING"
# The files a start and a skipped push leave are swept with the rest, at the nudge's sweep age.
reset_state; mkdir -p "$AI_REVIEW_STATE_DIR"
for s in startsaid startsaid.part startlog startfail startfail.tmp skipped skipped.tmp pending.claim.1 pending.handover pending.handover.1 pending.handover.break pending.handover.guard pending.w.1; do : > "$DATA_FINAL.$s"; touch -t 202001010000 "$DATA_FINAL.$s"; done
# A record of another repository, so the nudge takes its full path, where the sweep is.
printf 'repo=other\nsha=0\nstatus=ok\n\nNo issues found.\n' > "$AI_REVIEW_STATE_DIR/1-pr-0.txt"; touch "$AI_REVIEW_STATE_DIR/.updated"
printf '{"session_id":"n5410sweep","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 a start's and a skip mark's files past 14 days are swept" "" "$(ls "$AI_REVIEW_STATE_DIR" | grep -E '\.txt\.(startsaid|startsaid\.part|startlog|startfail|startfail\.tmp|skipped|skipped\.tmp|pending\.claim\..*|pending\.handover.*|pending\.w\..*)$')"
unset FAKE_CLAUDE_OUT
G worktree remove --force "$DATA_WT" 2>/dev/null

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
# The command and its folder are cut apart byte by byte, so a command holding characters outside
# ASCII (written here as their bytes) still gives its folder, whose branch is the one judged.
fire "$REPO" $'gh pr create --title "caf\xc3\xa9 \xe2\x9c\x93 fix" --body-file body.md'
check_eq "the cut: an opening whose title holds characters outside ASCII is still refused for its folder's branch" "2" "$rc"
check "the cut: as still running, which needs the folder read right" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"

tx queued "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R4 an opening before the finished review's report was shown is refused" "2" "$rc"
check "R4 it names the case and the agent" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check "R4 it says what to do next" "Read it when it is shown, fix what it found with new commits, then run this gh pr create again" "$err"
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

# F2. The line is written by a model, so a near spelling of it is read as the line it is.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  new_tx; review_line toolu_R1 "$spelled"; tx launched "$TX" toolu_R1
  fire "$REPO" "$CREATE"
  check_eq "F2 a running reviewer whose brief spells the line as [$spelled] holds the opening" "2" "$rc"
  check "F2 as still running: [$spelled]" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
done <<'SPELLED'
REVIEWS BRANCH: feat/sync.
`REVIEWS BRANCH: feat/sync`
REVIEWS BRANCH:feat/sync
**REVIEWS BRANCH:** feat/sync
**REVIEWS BRANCH**: `feat/sync`
__REVIEWS BRANCH:__ feat/sync
- REVIEWS BRANCH: feat/sync
* REVIEWS BRANCH: feat/sync
> REVIEWS BRANCH: feat/sync
  3. REVIEWS BRANCH: feat/sync
REVIEWS BRANCH: origin/feat/sync
REVIEWS BRANCH: refs/heads/feat/sync
REVIEWS BRANCH: "feat/sync"
REVIEWS BRANCH: 'feat/sync'
reviews branch: feat/sync
Reviews Branch: Feat/Sync
REVIEWS  BRANCH : feat/sync
## REVIEWS BRANCH: feat/sync
### **Reviews branch:** `feat/sync`
- **REVIEWS BRANCH:** `feat/sync`.
REVIEW BRANCH: feat/sync
REVIEWING BRANCH: feat/sync
REVIEWS_BRANCH: feat/sync
- **Review branch:** feat/sync
REVIEWS BRANCH: feat/sync,
REVIEWS BRANCH: feat/sync;
REVIEWS BRANCH: feat/sync:
REVIEWS BRANCH: feat/sync!
REVIEWS BRANCH: feat/sync)
REVIEWS BRANCH: feat/sync]
REVIEWS BRANCH: (feat/sync)
REVIEWS BRANCH: 'feat/sync',
REVIEWS BRANCH: "feat/sync";
REVIEWS BRANCH: (`feat/sync`).
REVIEWS BRANCH: [feat/sync]
REVIEWS BRANCH: [`feat/sync`].
SPELLED
new_tx; review_line toolu_R1 '**REVIEWS BRANCH:** `origin/fix/other`.'; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "F2 a near spelling that names another branch does not hold this one" "0" "$rc"

# What the reader alone answers for a branch, from the record as it stands: its exit is the answer
# (0 nothing holds, 3 a review holds, 4 the record could not be read).
reads(){ judged="$(python3 "$AGENTS" judge --transcript "$TX" --branch "$1")"; jrc=$?; }
vague_brief(){ new_tx; tx agent "$TX" toolu_U1 "Look over the sync fix" "Read the rules first." "$@"; tx launched "$TX" toolu_U1; }

# A name on the label's line that carries a mark is read as written and with the mark taken off,
# since one name too many only holds: neither reading holds any other branch.
vague_brief "REVIEWS BRANCH: feat/sync)"
reads "feat/sync)"
check_eq "a name with a mark after it is still read as written" "3" "$jrc"
reads feat/sync
check_eq "and with the mark taken off" "3" "$jrc"
reads other/x
check_eq "and holds no other branch" "0" "$jrc"
# A name inside square brackets is read as one inside round ones is.
vague_brief "REVIEWS BRANCH: [feat/sync]"
reads feat/sync
check_eq "a name inside square brackets on the label's line is read with the brackets taken off" "3" "$jrc"
reads other/x
check_eq "and makes the brief unclear for no other branch" "0" "$jrc"
vague_brief "This agent REVIEWS BRANCH: [feat/sync]."
reads feat/sync
check_eq "the same inside a sentence" "3" "$jrc"
for spelled in "REVIEWS BRANCH: [[feat/sync]]" "REVIEWS BRANCH: [origin/feat/sync]"; do
  vague_brief "$spelled"
  reads feat/sync
  check_eq "a bracketed name that is one branch is still read: [$spelled]" "3" "$jrc"
  reads other/x
  check_eq "and holds no other branch: [$spelled]" "0" "$jrc"
done
# A name with a bracket in front that, with the marks around it taken off, still holds a bracket
# or a comma is a link or a list, and the line's own placeholder word inside brackets is the line
# left unfilled. Neither names one branch, so the line is an attempt that cannot be read, whatever
# branch is asked about.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  reads feat/sync
  check_eq "a line whose name, marks off, is no one branch is unreadable for the branch it may mean: [$spelled]" "4" "$jrc"
  reads other/x
  check_eq "and for any other branch: [$spelled]" "4" "$jrc"
done <<'NO_ONE_BRANCH'
REVIEWS BRANCH: [feat/sync](../tree/feat/sync)
REVIEWS BRANCH: [feat/sync]()
REVIEWS BRANCH: [feat/sync,feat/other]
REVIEWS BRANCH: (feat/sync,feat/other)
REVIEWS BRANCH: [branch]
REVIEWS BRANCH: [BRANCH]
REVIEWS BRANCH: [branch-name]
REVIEWS BRANCH: (branch)
REVIEWS BRANCH: [`branch_name`].
NO_ONE_BRANCH
# A bare name, with no bracket in front, that holds a comma or a bracket inside may be one branch
# (git takes feat/a,b, fix/x(y) and rel]1 as names) or names run together. It is read as a review
# of every name that stands whole in it, and it makes the brief unclear for no other branch.
while IFS='|' read -r spelled held; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  for name in $held; do
    reads "$name"
    check_eq "a bare name with a comma or a bracket inside holds the opening of a name that stands whole in it: [$spelled] for $name" "3" "$jrc"
    check "as a review still running, not a record not read: [$spelled] for $name" "running" "$judged"
  done
  reads other/x
  check_eq "and holds no other branch: [$spelled]" "0" "$jrc"
done <<'BARE_NAMES'
REVIEWS BRANCH: feat/a,b|feat/a,b feat/a b
REVIEWS BRANCH: fix/x(y)|fix/x(y) fix/x
REVIEWS BRANCH: rel]1|rel]1 rel
REVIEWS BRANCH: feat/sync,feat/other|feat/sync feat/other feat/sync,feat/other
REVIEWS BRANCH: feat/a,b,feat/sync.|feat/a,b feat/sync
REVIEWS BRANCH: feat/sync(0123abc)|feat/sync
This agent REVIEWS BRANCH: feat/sync,feat/other.|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other;|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other!|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other:|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other;.|feat/sync feat/other
REVIEWS BRANCH: `feat/sync`,`feat/other`;|feat/sync feat/other
REVIEWS BRANCH: feat/sync!,feat/other|feat/sync feat/other
This agent REVIEWS BRANCH: feat/sync!,feat/other;.|feat/sync feat/other
REVIEWS BRANCH: fix/x(y);|fix/x(y) fix/x
REVIEWS BRANCH: fix/x(y);,z|fix/x(y) fix/x z
This agent REVIEWS BRANCH: fix/x(y);.|fix/x(y) fix/x
BARE_NAMES
# A colon is a mark git refuses inside a branch's name, so a bare value with a colon before an
# inside comma or bracket names no one branch: the line is unclear and holds every branch, the
# ones its pieces spell included, rather than naming its pieces and passing every other branch.
while IFS='|' read -r spelled asked; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  reads "$asked"
  check_eq "a colon before an inside comma or bracket leaves the line unclear for every branch: [$spelled] for $asked" "4" "$jrc"
  reads other/x
  check_eq "and for a branch it does not spell: [$spelled]" "4" "$jrc"
done <<'COLON_INSIDE'
REVIEWS BRANCH: see:(above)|feat/sync
REVIEWS BRANCH: PR:(#4358)|feat/sync
REVIEWS BRANCH: branch:(tbd)|feat/sync
REVIEWS BRANCH: TBD:,later|feat/sync
REVIEWS BRANCH: ref:(n/a)|feat/sync
REVIEWS BRANCH: x::,y|feat/sync
REVIEWS BRANCH: feat/sync:,feat/other|feat/third
REVIEWS BRANCH: feat/sync:,feat/other|feat/sync
REVIEWS BRANCH: feat/a(b):,c|feat/a(b)
COLON_INSIDE
# Every name of a bare list is read as a single name is, with the marks a sentence puts after a
# name taken off, wherever in the list the mark stands. The sweep makes every list of two and of
# three names with every mark of one or two characters the single name rule takes off, after the
# first, a middle, the last or every name, bare or in quotes, on the label's line and inside a
# sentence, and asks it of each name and of a branch it does not name. A colon after a name that
# is not the last is the one mark that stays inside, and on the label's line that list is unclear
# for every branch.
python3 -B - "$AGENTS" > "$WORKDIR/sweep.txt" 2>&1 <<'PY'
import importlib.util, itertools, sys
spec = importlib.util.spec_from_file_location("review_agents", sys.argv[1])
ra = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ra)
marks = list(".,;:!)]")
tails = marks + ["".join(p) for p in itertools.product(marks, repeat=2)]
asked = wrong = unclear = 0
shown = []
for names in (["feat/a", "fix/b"], ["feat/a", "fix/b", "rel/c"]):
    spots = [{i} for i in range(len(names))] + [set(range(len(names)))]
    for tail, quote, front, spot in itertools.product(tails, ("", "`", '"'), ("REVIEWS BRANCH: ", "This agent REVIEWS BRANCH: "), spots):
        brief = front + ",".join(quote + n + quote + (tail if i in spot else "") for i, n in enumerate(names))
        # On the label's line, a colon after any name but the last stands inside the value, where
        # git refuses it, so that list names no one branch and is unclear for every branch. Inside
        # a sentence the label never makes a brief unclear, and each name is held as it is.
        inside = front == "REVIEWS BRANCH: " and ":" in tail and bool(spot - {len(names) - 1})
        unclear += inside
        for branch in names + ["other/x"]:
            asked += 1
            want = "unclear" if inside else "declared" if branch in names else None
            got = ra.follows(brief, branch)
            if got != want:
                wrong += 1
                if len(shown) < 5:
                    shown.append("%s for %s: %s" % (brief, branch, got))
print("asked %d unclear lists %d wrong %d" % (asked, unclear, wrong))
for line in shown:
    print(line)
PY
sweep="$(cat "$WORKDIR/sweep.txt")"
check "every name of a bare list with a mark after any of its names holds as running, no other branch is held, and a colon inside leaves the list unclear" "asked 8400 unclear lists 210 wrong 0" "$sweep"
vague_brief "REVIEWS BRANCH: a,b,c,d,e,f,g,h,i,j"
reads other/x
check_eq "a bare value with more commas than the reader makes names from names no one branch, and is unreadable for any" "4" "$jrc"
vague_brief "REVIEWS BRANCH: feat/sync,feat/other"
fire "$REPO" "$CREATE"
check_eq "two names joined by a comma with no bracket in front hold the opening of the first" "2" "$rc"
check "as a review still running" "STILL RUNNING: the review agent" "$err"
vague_brief "Your brief carries REVIEWS BRANCH: [branch] on a line of its own."
reads feat/sync
check_eq "the placeholder in brackets inside a sentence makes no brief unreadable" "0" "$jrc"

# N1. A line that BEGINS with the label and names no one branch is an attempt at the line that
# cannot be read: the brief may be a review of this branch, so it is never read as no review. It
# refuses in its own words while that agent has not reported, whatever branch is opened.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  fire "$REPO" "$CREATE"
  check_eq "N1 a running agent whose brief has the line [$spelled] refuses the opening" "2" "$rc"
  check "N1 as a record not read, naming the agent: [$spelled]" "RECORD NOT READ: the brief of the agent \"Look over the sync fix\"" "$err"
  check_not "N1 and not as a review still running: [$spelled]" "STILL RUNNING" "$err"
  check "N1 saying how the line is written: [$spelled]" "REVIEWS BRANCH: <branch>" "$err"
  check "N1 and the way out for an agent that will never report: [$spelled]" "TaskStop naming ag-toolu_U1" "$err"
  reads other/x
  check_eq "N1 and it refuses the opening of any other branch too: [$spelled]" "4" "$jrc"
done <<'UNCLEAR'
REVIEWS BRANCH: feat/sync (the sync fix)
REVIEWS BRANCH: feat/sync and feat/y
REVIEWS BRANCH: <branch>
REVIEWS BRANCH feat/sync
REVIEWS BRANCH:
## REVIEWS BRANCH
- **REVIEW BRANCH:** <branch>
REVIEW BRANCH feat/sync
REVIEWING BRANCH feat/sync against main.
reviews branch:
Review branch: feat/sync and feat/y
- **Reviewing branch:**
UNCLEAR
vague_brief "REVIEWS BRANCH: <branch>"
tx queued "$TX" toolu_U1; tx shown "$TX" toolu_U1
fire "$REPO" "$CREATE"
check_eq "N1 an agent with such a line that has reported holds nothing" "0" "$rc"
vague_brief "REVIEWS BRANCH: <branch>"
tx stopped "$TX" toolu_U1
fire "$REPO" "$CREATE"
check_eq "N1 nor does one that was stopped" "0" "$rc"

# N1. The words anywhere else in a line are prose about the line, or ordinary English, and are not
# read: a brief that only talks about the line holds no opening, of this branch or another. Nor
# are they read at a line's start where no colon follows the label and it is not in capitals:
# that is a sentence that happens to begin with them.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  fire "$REPO" "$CREATE"
  check_eq "N1 a running agent whose brief holds the words in a sentence [$spelled] holds no opening" "0" "$rc"
  check_eq "N1 in silence: [$spelled]" "" "$out$err"
  reads other/x
  check_eq "N1 nor the opening of another branch: [$spelled]" "0" "$jrc"
done <<'PROSE'
Never quote the words REVIEWS BRANCH in a brief that is not a reviewer's.
Its line was REVIEWS BRANCH: <branch> before.
She reviews branch protection rules before every merge.
The reviewer reviews branches one at a time.
Then it reviews branch: feat/sync
A finding said the REVIEW BRANCH: feat/sync spelling passed in silence.
Reviews branches one at a time.
Reviewing branch feat/sync against main.
Review branch feat/sync against main and report.
Reviewing branch protection rules is out of scope.
Review branch names for typos before you finish.
- Review branch coverage in the report.
Reviews Branch feat/sync
Review branch feat/sync against main: report what you find.
PROSE

# N1. The one exception: the label in capitals, a colon and a name inside a sentence is read as a
# review of THAT name, so the spelling never passes in silence, and it holds no other branch.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  fire "$REPO" "$CREATE"
  check_eq "N1 the label, a colon and this branch inside a sentence [$spelled] holds its opening" "2" "$rc"
  check "N1 as a review still running: [$spelled]" "STILL RUNNING: the review agent \"Look over the sync fix\"" "$err"
  check_not "N1 never as a record not read: [$spelled]" "RECORD NOT READ" "$err"
  reads other/x
  check_eq "N1 and holds the opening of no other branch: [$spelled]" "0" "$jrc"
done <<'INSIDE'
This agent REVIEWS BRANCH: feat/sync
The line REVIEWS BRANCH: feat/sync is what a reviewer's brief carries.
The reviewer's brief carried "REVIEWS BRANCH: `feat/sync`" on a line of its own.
Its brief said **REVIEWS BRANCH:** origin/feat/sync, and nothing more.
INSIDE

# N1. A good line of its own beside prose about the line: a review of the one branch it names.
vague_brief "REVIEWS BRANCH: feat/sync" "Its line was REVIEWS BRANCH: <branch> before." "Never write the words REVIEWS BRANCH in a builder's brief."
reads feat/sync
check_eq "N1 a good line beside prose about the line holds its own branch" "3" "$jrc"
reads other/x
check_eq "N1 and no other" "0" "$jrc"
# A line that begins with the label and cannot be read is not excused by a good line beside it.
vague_brief "REVIEWS BRANCH: feat/sync" "REVIEWS BRANCH: <the second branch>"
reads other/x
check_eq "N1 an unreadable line of its own beside a good one still refuses every opening" "4" "$jrc"
new_tx; tx agent "$TX" toolu_B1 "Build the sync fix" "Build on branch feat/sync." "Report when the build is done."; tx launched "$TX" toolu_B1
fire "$REPO" "$CREATE"
check_eq "a running agent whose brief does not hold the words declares no review" "0" "$rc"

# N2. A stop is read from TaskStop's ANSWER, never from the call alone. TaskStop takes a task's id
# and answers a call's own id with an error (measured 2026-12-04), so naming one ends nothing.
NO_TASK='<tool_use_error>No task found with ID: %s. Background agents running or waiting: ag-toolu_Z9 (Another agent)</tool_use_error>'
running_review(){ new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; }
running_review; tx stop "$TX" toolu_R1 toolu_R1
# shellcheck disable=SC2059  # the answer's text is the format, as Claude Code writes it
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming the Agent call's own id does not end a review whose agent has its own id" "2" "$rc"
check "N2 it is still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
running_review; tx stop "$TX" toolu_R1
tx stopsaid "$TX" toolu_R1 error 'PreToolUse:TaskStop hook error: [command hook]: failed; blocking because onFailure is "block"'
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop of its agent id that was refused, and stopped nothing, ends nothing" "2" "$rc"
running_review; tx stop "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop of its agent id not yet answered ends nothing" "2" "$rc"
tx stopsaid "$TX" toolu_R1 ok "Successfully stopped task: ag-toolu_R1 (Review of the sync fix)"
fire "$REPO" "$CREATE"
check_eq "N2 and ends the wait once TaskStop has answered that it stopped the agent" "0" "$rc"
check "N2 said as stopped" "was stopped before it reported" "$out"
running_review; tx stop "$TX" toolu_R1
# shellcheck disable=SC2059
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" ag-toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 TaskStop answering that no task has the agent's id ends the wait: it is lost to this session" "0" "$rc"
check "N2 said as what TaskStop answered, never as stopped" "TaskStop answered that no task by its id is running in this session" "$out"
check_not "N2 never as stopped" "was stopped before it reported" "$out"
running_review; tx stop "$TX" toolu_R1
tx stopsaid "$TX" toolu_R1 error '<tool_use_error>Task ag-toolu_R1 is not running (status: completed)</tool_use_error>'
fire "$REPO" "$CREATE"
check_eq "N2 TaskStop answering that the agent is not running ends the wait" "0" "$rc"
check "N2 said as what TaskStop answered" "TaskStop answered that no task by its id is running in this session" "$out"
running_review; tx stop "$TX" toolu_R1 ag-toolu_Z9
tx stopsaid "$TX" toolu_R1 ok "Successfully stopped task: ag-toolu_Z9 (Another agent)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming another agent ends nothing" "2" "$rc"
new_tx; tx stopped "$TX" toolu_R1; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop written before the Agent call ends nothing" "2" "$rc"

# N2. The two records that hold no agent id for the call: no TaskStop can name them, so each
# refusal says what does end the wait, and names no TaskStop.
new_tx; review_of toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a declared Agent call with no result line holds the opening" "2" "$rc"
check_not "N2 and the refusal names no TaskStop of the call's own id" "TaskStop naming toolu_R1" "$err"
check "N2 it says why no TaskStop ends it" "TaskStop takes a task's id, never a call's" "$err"
check "N2 what ends it" "the call's result or the agent's report is written to this session's record" "$err"
check "N2 and the way out when neither ever will be" "from a new session" "$err"
tx stop "$TX" toolu_R1 toolu_R1
# shellcheck disable=SC2059
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming the call's own id does not end a call with no result line" "2" "$rc"
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a launch in a shape the gate does not know refuses" "2" "$rc"
check "N2 as a record not read" "RECORD NOT READ: the launch of the review agent" "$err"
check_not "N2 naming no TaskStop of the call's own id" "TaskStop naming toolu_R1" "$err"
check "N2 and the way out that exists" "from a new session" "$err"
tx stop "$TX" toolu_R1 toolu_R1
# shellcheck disable=SC2059
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming the call's own id does not end a launch in an unknown shape" "2" "$rc"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 its report shown to the session does" "0" "$rc"
# So does the notice of a stop that carries the call's id: it says that launch's run is over, as
# it does for a launch read as running, and it is the one way on where the launch names no agent.
for status in killed stopped; do
  new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1; tx queued "$TX" toolu_R1 "$status"
  fire "$REPO" "$CREATE"
  check_eq "odd launch: a $status notice carrying the call's id, queued and not shown, ends nothing" "2" "$rc"
  check "odd launch: it is still a record not read ($status)" "RECORD NOT READ: the launch of the review agent" "$err"
  tx shown "$TX" toolu_R1 "$status"
  fire "$REPO" "$CREATE"
  check_eq "odd launch: a $status notice carrying the call's id, shown, ends a launch in an unknown shape that names no agent" "0" "$rc"
  check "odd launch: said as stopped before it reported, never held ($status)" "was stopped before it reported" "$out"
done
new_tx; review_of toolu_R1; tx oddid "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a launch in an unknown shape that names its agent refuses" "2" "$rc"
check "N2 and names the TaskStop of that agent as the way out" "TaskStop naming ag-toolu_R1" "$err"
tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 which ends it once answered" "0" "$rc"
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check "F3 the refusal for an agent still running names the stop that ends the wait" "TaskStop naming ag-toolu_R1" "$err"

# A finished agent whose report is queued and not shown is FINDINGS UNREAD whatever a TaskStop
# answered: the stop is the way out for an agent still running, never past a report nobody read.
NOT_RUNNING='<tool_use_error>Task ag-toolu_R1 is not running (status: completed)</tool_use_error>'
unread_review(){ running_review; tx queued "$TX" toolu_R1; }
reported_review(){ running_review; tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1; }
unread_review
fire "$REPO" "$CREATE"
check_eq "unread: a report queued and not shown holds the opening" "2" "$rc"
check_not "unread: the refusal names no TaskStop, which would pass the opening with the report unread" "TaskStop" "$err"
check "unread: it says when the report is shown" "is shown when this turn ends" "$err"
check "unread: and to send the command again after that" "end the turn, read the report when it is shown, then run this gh pr create again" "$err"
check "unread: and the way on where the report was lost with a restart" "from a new session" "$err"
unread_review; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
fire "$REPO" "$CREATE"
check_eq "unread: a TaskStop answered not running does not pass an opening with the report unread" "2" "$rc"
check "unread: it is still findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "unread: and nothing says the agent had not reported" "had not reported" "$out$err"
unread_review; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: nor does a TaskStop answered as having stopped it" "2" "$rc"
check "unread: still findings unread after that answer" "FINDINGS UNREAD: the review agent" "$err"
check_not "unread: and nothing says it was stopped before it reported" "was stopped before it reported" "$out$err"
# A queue line with no time on it is still a report queued: the time is only what the refusal says.
running_review
tx raw "$TX" toolu_R1 '{"type":"queue-operation","operation":"enqueue","sessionId":"s1","content":"<task-notification>\n<task-id>ag-toolu_R1</task-id>\n<tool-use-id>toolu_R1</tool-use-id>\n<output-file>/tmp/out</output-file>\n<status>completed</status>\n<summary>Agent done</summary>\n</task-notification>"}'
tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: a report queued on a line with no time is still unread, past a TaskStop" "2" "$rc"
check "unread: and named as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: the report being shown ends it" "0" "$rc"
check_eq "unread: in silence" "" "$out$err"
# A stop the session made leaves a notice of its own beside it: queued, carrying the call's id,
# its status killed (measured on 2026-12-04 over 14 days of one Mac's session records: 9 of 9
# stops of an agent on its first run answered as stopped, 6 with the notice queued between the
# call and its answer and 3 before the call). That notice is no report, so the stop the STILL
# RUNNING refusal names passes the opening, as that refusal says.
STOPPED_OK="Successfully stopped task: ag-toolu_R1 (Review of the sync fix)"
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: a stop not yet answered, its own notice queued, still holds" "2" "$rc"
check "stop: as still running" "STILL RUNNING: the review agent" "$err"
check_not "stop: the stop's own notice is never findings unread" "FINDINGS UNREAD" "$err"
tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: a stop answered as stopped, its own notice queued and not shown, passes the opening" "0" "$rc"
check "stop: said as stopped before it reported" "was stopped before it reported" "$out"
check_not "stop: and nothing says findings are unread" "FINDINGS UNREAD" "$out$err"
tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: and still passes once that notice is shown" "0" "$rc"
check "stop: still said as stopped, since the notice of a stop is no report" "was stopped before it reported" "$out"
running_review; tx queued "$TX" toolu_R1 killed; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: the same where the stop's notice is written before the call" "0" "$rc"
check "stop: said as stopped there too" "was stopped before it reported" "$out"
running_review; tx queued "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: a killed notice queued with no stop answered holds, as an agent not reported" "2" "$rc"
check "stop: as still running, never as a report unread" "STILL RUNNING: the review agent" "$err"
tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: and that notice shown ends the run as stopped" "0" "$rc"
check "stop: said, never held" "was stopped before it reported" "$out"
# A real report is still never passed by a stop, whatever the stop answered: the notice's status
# says which it is.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 completed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: a report queued between a stop and its answer is not passed by that stop" "2" "$rc"
check "stop: it is findings unread" "FINDINGS UNREAD: the review agent" "$err"
running_review; tx queued "$TX" toolu_R1 failed; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "stop: nor is the notice of a run that failed" "2" "$rc"
# A resumed reviewer stopped the same way: the stop's notice names the agent and not the call.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx stop "$TX" toolu_R1; tx requeued "$TX" toolu_R1 - killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: a resumed reviewer stopped, the stop's own notice queued, passes the opening" "0" "$rc"
check "stop: said as stopped before it reported again" "was stopped before it reported again" "$out"
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 - killed
fire "$REPO" "$CREATE"
check_eq "stop: set running again after that stop, it holds though the stop's notice is then shown" "2" "$rc"
check "stop: as sent another message" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "stop: until that run's own report is shown" "0" "$rc"
check_eq "stop: in silence" "" "$out$err"
# Stopped on its first run, asked again, stopped again: it never reported, and each notice shown
# was a stop's, so the gate still says so.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"; tx shown "$TX" toolu_R1 killed
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx stop "$TX" toolu_R1; tx requeued "$TX" toolu_R1 - killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"; tx reshown "$TX" toolu_R1 - killed
fire "$REPO" "$CREATE"
check_eq "stop: a reviewer stopped, asked again and stopped again holds nothing" "0" "$rc"
check "stop: and is said as stopped before it reported, never passed in silence as reported" "was stopped before it reported" "$out"
# The same for the report of a run a send started.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: a resumed run's report queued and not shown is not passed by a stop either" "2" "$rc"
check "unread: as findings unread" "FINDINGS UNREAD: the review agent" "$err"
# Nor where the reviewer was set running a second time before that report was shown, and the
# second run was stopped: any report of a later run still queued is asked before the stop.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed
tx stop "$TX" toolu_R1; tx requeued "$TX" toolu_R1 - killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "unread: a later run's report still queued is not passed by a stop of the run after it" "2" "$rc"
check "unread: as findings unread for that report" "FINDINGS UNREAD: the review agent" "$err"
check_not "unread: and never said as stopped before it reported again" "was stopped before it reported again" "$out$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unread: once that report is shown, the stop of the run after it passes the opening" "0" "$rc"
check "unread: said as stopped before it reported again" "was stopped before it reported again" "$out"
# And for a first report still unread under a resumed run that was stopped.
unread_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: a first report still queued holds after the run a send started was stopped" "2" "$rc"
check "unread: as findings unread, not as stopped" "FINDINGS UNREAD: the review agent" "$err"
# A launch in a shape the reader does not know, whose report is queued: it finished, so it is unread.
new_tx; review_of toolu_R1; tx oddid "$TX" toolu_R1; tx queued "$TX" toolu_R1; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
fire "$REPO" "$CREATE"
check_eq "unread: a launch in an unknown shape whose report is queued holds whatever the stop answered" "2" "$rc"
check "unread: as findings unread, since a queued report says it finished" "FINDINGS UNREAD: the review agent" "$err"
# A brief with an unreadable line, its report queued: the refusal says the report is not shown yet.
vague_brief "REVIEWS BRANCH: <branch>"; tx queued "$TX" toolu_U1
fire "$REPO" "$CREATE"
check_eq "unread: an agent with an unreadable line whose report is queued refuses" "2" "$rc"
check "unread: saying its report has not been shown" "its report is queued and has not been shown to this session yet" "$err"
check_not "unread: never that it has not reported" "it has not reported" "$err"
check_not "unread: and naming no TaskStop" "TaskStop" "$err"

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
review_of toolu_R2; tx launched "$TX" toolu_R2
fire "$REPO" "$CREATE"
check_eq "R3 a second review still running holds the opening after the first was shown" "2" "$rc"
check "naming the one still running" "ag-toolu_R2" "$err"
check_not "and not the one already shown" "ag-toolu_R1" "$err"

# A reviewer that reported and is then sent a message is running again, until the report of that
# run is shown. The shapes are the ones measured on 2026-12-04 over 14 days of one Mac's session
# records: 280 answers to a send named the agent as resumed (resumedAgentId), and the report of a
# resumed run named the agent's id as its task id and never the first call's id (271 of 271).
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer sent a message after it reported holds the opening" "2" "$rc"
check "resumed: as still running, saying it was sent a message" "STILL RUNNING: the review agent \"Review of the sync fix\" was sent another message" "$err"
check "resumed: and that it has not reported since" "has not reported since (agent id ag-toolu_R1)" "$err"
check "resumed: and the stop that ends the wait" "TaskStop naming ag-toolu_R1" "$err"
tx requeued "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: its new report queued and not shown holds the opening" "2" "$rc"
check "resumed: as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "resumed: and no longer as still running" "STILL RUNNING" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: an opening after the resumed run's report was shown goes through" "0" "$rc"
check_eq "resumed: in silence" "" "$out$err"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 plain
fire "$REPO" "$CREATE"
check_eq "resumed: an answer in a shape that names no resumed agent still holds, the report having been shown before the send" "2" "$rc"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "resumed: and a report that carries no call's id ends the wait by the agent's id alone" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 error
fire "$REPO" "$CREATE"
check_eq "resumed: a send that was answered with an error resumed nothing, and holds nothing" "0" "$rc"
check_eq "resumed: in silence after the error" "" "$out$err"
reported_review; tx send "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a send not yet answered changes nothing" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 ag-toolu_Z9; tx sent "$TX" toolu_R1 1 resumed ag-toolu_Z9
fire "$REPO" "$CREATE"
check_eq "resumed: a send to another agent changes nothing" "0" "$rc"
# A message that names the reviewer by the name its Agent call gave, not by its id: the answer
# names the agent it resumed, and that is what is read, whatever the message's `to` held.
reported_review; tx send "$TX" toolu_R1 1 sync-reviewer; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a message naming the reviewer by a name, answered as having resumed its agent, holds the opening" "2" "$rc"
check "resumed: as sent another message, by the answer's own word" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until that run's report is shown" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 sync-reviewer; tx sent "$TX" toolu_R1 1 resumed ag-toolu_Z9
fire "$REPO" "$CREATE"
check_eq "resumed: a message by name answered as having resumed another agent changes nothing" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 sync-reviewer; tx sent "$TX" toolu_R1 1 error
fire "$REPO" "$CREATE"
check_eq "resumed: a message by name answered with an error changes nothing" "0" "$rc"
# The first report shown a second time is the first run's, and ends no run a message started.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: the first report shown again does not end the run a message started" "2" "$rc"
check "resumed: it is still running after the first report is shown again" "was sent another message" "$err"
tx queued "$TX" toolu_R1
fire "$REPO" "$CREATE"
check "resumed: nor is the first report queued again read as that run's report" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: only that run's own report ends it" "0" "$rc"
running_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 queued
fire "$REPO" "$CREATE"
check "resumed: a send to a reviewer still on its first run leaves it as it was" "\"Review of the sync fix\", started at " "$err"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: and its one report ends the wait" "0" "$rc"
# Two resumes in a row, each after the report before it.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a second resume after the first run reported holds again" "2" "$rc"
check "resumed: as still running the second time" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "resumed: and passes once the second run reported" "0" "$rc"
# Resumed a second time while the first resumed run's report was queued and not shown: that report
# being shown ends one run, and the other is still going.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: one report shown for two resumed runs still holds" "2" "$rc"
check "resumed: as still running" "STILL RUNNING: the review agent" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "resumed: and the second report ends it" "0" "$rc"
# Sent while the first report was queued and not shown: the first report being shown does not end
# the run the send started.
running_review; tx queued "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer resumed before its first report was shown holds after that report is shown" "2" "$rc"
check "resumed: as still running after the first report" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until the resumed run's own report is shown" "0" "$rc"
# A stop is read as now: one answered after the resume ends that run, one before it ends nothing.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: a resumed reviewer stopped by its id does not hold the opening" "0" "$rc"
check "resumed: and the gate says it was stopped before it reported again" "was stopped before it reported again" "$out"
running_review; tx stopped "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer stopped and then resumed by a send holds the opening" "2" "$rc"
check "resumed: as still running after the stop" "was sent another message" "$err"
new_tx; review_of toolu_R1; tx foreground "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer that ran in the foreground and is then resumed holds the opening" "2" "$rc"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until its report is shown" "0" "$rc"
# A reviewer whose first run ended with no report of its own, then set running again by a message:
# the report of that run settles the call, since it is the agent's report and it was shown.
running_review; tx stopped "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer stopped, then resumed, with that run's report queued holds as unread" "2" "$rc"
check "resumed: as findings unread after the stop and the resume" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer stopped, then resumed, passes once the resumed run's report is shown" "0" "$rc"
check_eq "resumed: in silence after the stop, the resume and the report" "" "$out$err"
running_review; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: the same where the stop was answered not running" "0" "$rc"
check_eq "resumed: in silence there too" "" "$out$err"
# The same where nothing in the record ended the first run: it is read as running when the send is
# answered as resumed, and the resumed run's report is the agent's report.
running_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer read as on its first run and answered as resumed holds the opening" "2" "$rc"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a first run read as running, resumed, passes once the resumed run's report is shown" "0" "$rc"
check_eq "resumed: in silence after the report" "" "$out$err"
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 plain
fire "$REPO" "$CREATE"
check_eq "resumed: and a message after that report, answered in a shape naming no resume, holds again" "2" "$rc"
# A first report queued and never shown is still unread after a later run's report was shown.
unread_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a first report queued and never shown still holds after a later report was shown" "2" "$rc"
check "resumed: as findings unread for the first report" "FINDINGS UNREAD: the review agent" "$err"
# A notice shown for the agent that is not the call's own report, while its first run is read as
# running and no message has set it running again, says that run is over: the session did not
# stop it with TaskStop, so no stop is in the record.
running_review; tx requeued "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "ended: a notice naming the agent, queued and not shown, ends nothing" "2" "$rc"
check "ended: it is still running" "STILL RUNNING: the review agent" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "ended: a shown notice naming the agent while its first run is read as running ends that run" "0" "$rc"
check "ended: said as stopped, never held" "was stopped before it reported" "$out"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "ended: a message after that notice sets it running again" "2" "$rc"
check "ended: as sent another message" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "ended: and that run's report being shown settles it" "0" "$rc"
check_eq "ended: in silence" "" "$out$err"
# A stop's notice that names the agent and not the call is for the run going when it was QUEUED.
# Shown after a message has set the agent running again, it ends nothing of the run the message
# started: that run is still going, and its report is still to be read.
running_review; tx requeued "$TX" toolu_R1 - stopped; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a first run's stop notice, queued before a message resumed the agent and shown after, does not end the resumed run" "2" "$rc"
check "late notice: the resumed run holds as sent another message" "was sent another message" "$err"
check_not "late notice: and nothing says the agent was stopped" "was stopped before it reported" "$out$err"
tx requeued "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "late notice: the resumed run's report queued and not shown holds the opening" "2" "$rc"
check "late notice: as findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "late notice: that report shown settles the call" "0" "$rc"
check_eq "late notice: in silence" "" "$out$err"
# The same for the notice of a stop the session made, which carries the call's id.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "late notice: the notice of the session's own stop, shown after a message resumed the agent, does not end the resumed run" "2" "$rc"
check "late notice: which holds as sent another message" "was sent another message" "$err"
# Two notices queued for the first run before the message: neither is the resumed run's.
running_review; tx requeued "$TX" toolu_R1 - stopped; tx requeued "$TX" toolu_R1 - stopped
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx reshown "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: two stop notices queued before the message, both shown after it, do not end the resumed run" "2" "$rc"
check "late notice: it holds as sent another message after both" "was sent another message" "$err"
# One queued before the message and one while the resumed run was going: the first shown ends
# nothing of the resumed run, whichever of the two it is, and the second ends it.
running_review; tx requeued "$TX" toolu_R1 - stopped; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: with one stop notice queued before the message and one after, the first shown does not end the resumed run" "2" "$rc"
check "late notice: it holds as sent another message until the second is shown" "was sent another message" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: the second shown ends the resumed run" "0" "$rc"
check "late notice: said as stopped, never held" "was stopped before it reported" "$out"
# A notice queued while a resumed run was going is that run's: shown after a further message set
# the agent running once more, it ends that run and not the one going now.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 - stopped
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a stop notice queued during one resumed run and shown after a further resume leaves the last run held" "2" "$rc"
check "late notice: as sent another message" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check "late notice: the last run's report queued is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "late notice: and that report shown settles the call" "0" "$rc"
check_eq "late notice: in silence after the last report" "" "$out$err"
# A stop notice shown that the record never held queued, with a resumed run open, could be the
# first run's or that run's, so it ends neither: the hold stays, and the stop it names ends it.
running_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a stop notice shown that was never queued in the record does not end a resumed run" "2" "$rc"
check "late notice: it holds as sent another message" "was sent another message" "$err"
check "late notice: and the refusal names the stop that ends the wait" "TaskStop naming ag-toolu_R1" "$err"
tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
fire "$REPO" "$CREATE"
check_eq "late notice: that stop answered not running ends the hold" "0" "$rc"
running_review; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a stop notice never queued in the record, shown with no message sent, ends the first run" "0" "$rc"
check "late notice: said as stopped before it reported" "was stopped before it reported" "$out"
# A report queued for a reviewer whose call no longer holds, with no message of this session
# behind it: something the record does not hold set the agent running again, and its report is
# unread. It holds until it is shown, whatever was shown or answered before it.
unsent_report(){ # <what the case is, in words>, the record already written
  tx requeued "$TX" toolu_R1 -
  fire "$REPO" "$CREATE"
  check_eq "unsent report: a report queued with no message behind it holds the opening, $1" "2" "$rc"
  check "unsent report: as findings unread, $1" "FINDINGS UNREAD: the review agent" "$err"
  check_not "unsent report: naming no TaskStop, $1" "TaskStop" "$err"
  tx reshown "$TX" toolu_R1 -
  fire "$REPO" "$CREATE"
  check_eq "unsent report: that report shown ends the hold, $1" "0" "$rc"
  check_eq "unsent report: in silence, $1" "" "$out$err"
}
running_review; tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
unsent_report "after a notice showed the agent as stopped"
reported_review
unsent_report "after the agent's first report was shown"
running_review; tx stopped "$TX" toolu_R1
unsent_report "after a TaskStop was answered as having stopped it"
running_review; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
unsent_report "after a TaskStop was answered not running"
new_tx; review_of toolu_R1; tx foreground "$TX" toolu_R1
unsent_report "after the agent ran in the foreground"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
unsent_report "after the report of a run a message started was shown"
# Under a first report still queued, it holds after that first report is shown.
unread_review; tx requeued "$TX" toolu_R1 -; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued under a first report still unread holds after the first is shown" "2" "$rc"
check "unsent report: as findings unread for the one not shown" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and passes once it is shown too" "0" "$rc"
# A second report queued with no message behind it, while every counted run already has a report
# waiting, is another run's: the showing of one leaves the other unread.
reported_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 - failed; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: with two queued and no message behind either, one shown leaves the opening held" "2" "$rc"
check "unsent report: the one not shown is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 - failed
fire "$REPO" "$CREATE"
check_eq "unsent report: the second of the two shown ends the hold" "0" "$rc"
check_eq "unsent report: in silence after both were shown" "" "$out$err"
# One report queued on two queue lines, its notice the same text on both, is one report: one
# showing ends it. Two queued whose texts differ are two, and both must be shown.
reported_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 -; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: one report queued twice with the same text is ended by one showing" "0" "$rc"
check_eq "unsent report: in silence after the one report queued twice was shown" "" "$out$err"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 1; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unsent report: a resumed run's report queued twice with the same text is ended by one showing" "0" "$rc"
unread_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 -; tx shown "$TX" toolu_R1; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: under a first report, one report queued twice with the same text is ended by one showing" "0" "$rc"
reported_review
tx line "$TX" toolu_R1 queued "block=ag-toolu_R1,-,completed,The first findings"
tx line "$TX" toolu_R1 queued "block=ag-toolu_R1,-,completed,The second findings"
tx line "$TX" toolu_R1 queued "block=ag-toolu_R1,-,completed,The first findings"
tx line "$TX" toolu_R1 shown "block=ag-toolu_R1,-,completed,The first findings"
fire "$REPO" "$CREATE"
check_eq "unsent report: two queued whose texts differ, the first queued again and shown, leave the second unread" "2" "$rc"
check "unsent report: the second is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx line "$TX" toolu_R1 shown "block=ag-toolu_R1,-,completed,The second findings"
fire "$REPO" "$CREATE"
check_eq "unsent report: and the second shown ends the hold" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 1; tx requeued "$TX" toolu_R1 -; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued beside the report of a run a message started is not passed when that run's report is shown" "2" "$rc"
check "unsent report: it is findings unread, not sent another message" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and it shown ends the hold" "0" "$rc"
# A stop's notice queued for the call's first run says that run is over, so a report queued after
# it with no message behind it is another run's: the showing of the stop's notice does not pass it.
running_review; tx requeued "$TX" toolu_R1 - stopped; tx requeued "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued after a stop notice was queued for the first run holds the opening" "2" "$rc"
check "unsent report: as findings unread, with the stop notice and the report both queued" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "unsent report: the stop notice shown does not pass a report queued after it and not shown" "2" "$rc"
check "unsent report: which is findings unread after the stop notice is shown" "FINDINGS UNREAD: the review agent" "$err"
check_not "unsent report: and nothing says the agent was stopped while that report is unread" "was stopped before it reported" "$out$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: that report shown ends the hold the stop notice left" "0" "$rc"
# The same where the notice queued is the one the session's own stop leaves, which carries the
# call's id: the stop's answer does not pass a report queued after that notice.
running_review; tx queued "$TX" toolu_R1 killed; tx requeued "$TX" toolu_R1 -; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued after the notice of the session's own stop was queued is not passed by that stop's answer" "2" "$rc"
check "unsent report: it is findings unread after the stop was answered" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and that report shown ends the hold after the stop" "0" "$rc"
# With no stop's notice queued, a report queued while the first run is read as running is left
# as it was: the run holds as still running.
running_review; tx requeued "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check "unsent report: one queued while the first run is read as running, no stop notice queued, holds as still running" "STILL RUNNING: the review agent" "$err"
# The notice of a stop never ends a run whose report is queued and not shown.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "unread: a stop notice shown while a resumed run's report is queued and not shown does not pass that report" "2" "$rc"
check "unread: it is still findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unread: and that report shown ends the hold" "0" "$rc"
# A notice is for an agent only where the agent's id is the notification block's OWN task id, the
# one that follows the block's opening tag. A line that only holds a reviewer's task id tag, in
# another task's notice or beside it, says nothing of that reviewer.
two_running(){ new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; review_of toolu_R2; tx launched "$TX" toolu_R2; }
state_in(){ printf '%s\n' "$judged" | awk -F'\t' -v a="$1" '$3 == a {print $1}'; }
R1_TAG='<task-id>ag-toolu_R1</task-id>'
two_running; tx line "$TX" - said "block=ag-toolu_R2,-,stopped,made up, see $R1_TAG"
fire "$REPO" "$CREATE"
check_eq "own notice: another reviewer's stop notice whose summary holds a running reviewer's task id does not pass the opening" "2" "$rc"
check "own notice: the reviewer it only mentions is still running" "STILL RUNNING: the review agent" "$err"
reads feat/sync
check_eq "own notice: the mentioned reviewer reads as running" "running" "$(state_in ag-toolu_R1)"
check_eq "own notice: the reviewer the notice is for reads as stopped" "stopped" "$(state_in ag-toolu_R2)"
two_running; tx line "$TX" - said "block=ag-toolu_R2,-,stopped,made up" " and $R1_TAG"
reads feat/sync
check_eq "own notice: a running reviewer's task id after another's stop notice, outside the block, holds" "3" "$jrc"
check_eq "own notice: the reviewer named outside the block reads as running" "running" "$(state_in ag-toolu_R1)"
two_running; tx line "$TX" - queued "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: another reviewer's own report whose summary holds a running reviewer's task id holds" "3" "$jrc"
check_eq "own notice: the reviewer that report mentions reads as running" "running" "$(state_in ag-toolu_R1)"
check_eq "own notice: the reviewer whose report it is has reported" "" "$(state_in ag-toolu_R2)"
running_review; tx line "$TX" - said "The <task-notification> for $R1_TAG is not written yet."
fire "$REPO" "$CREATE"
check_eq "own notice: a line of words that holds a running reviewer's task id in no notification block does not pass the opening" "2" "$rc"
check "own notice: that reviewer is still running" "STILL RUNNING: the review agent" "$err"
two_running
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,it quoted <task-notification>"$'\n'"$R1_TAG"$'\n'"<status>stopped</status>"$'\n'"</task-notification> whole"
reads feat/sync
check_eq "own notice: a stop notice of a running reviewer quoted whole inside another's report holds" "3" "$jrc"
check_eq "own notice: the reviewer whose notice was only quoted reads as running" "running" "$(state_in ag-toolu_R1)"
QUOTED_STOP(){ printf '<task-notification>\n<task-id>%s</task-id>\n<status>stopped</status>\n</task-notification>' "$1"; }
two_running
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,it quoted $(QUOTED_STOP ag-toolu_Z9) and then $(QUOTED_STOP ag-toolu_R1) whole"
reads feat/sync
check_eq "own notice: the second of two notices quoted whole inside another's report is content too, and its reviewer reads as running" "running" "$(state_in ag-toolu_R1)"
check_eq "own notice: and the report they are quoted in is still its own reviewer's" "" "$(state_in ag-toolu_R2)"
two_running; tx line "$TX" - said "block=ag-toolu_R2,-,stopped,the words <task-notification> alone" "block=ag-toolu_R1,toolu_R1,completed,done"
reads feat/sync
check_eq "own notice: a block whose summary holds an opening tag alone ends at its own closing tag, so the report after it in the line is read" "" "$(state_in ag-toolu_R1)"
check_eq "own notice: and the block itself is still its own reviewer's stop notice" "stopped" "$(state_in ag-toolu_R2)"
# On a queue line too: a report queued for another reviewer that mentions a settled one is not a
# report waiting for the settled one.
reported_review; review_of toolu_R2; tx launched "$TX" toolu_R2
tx line "$TX" - queued "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: another reviewer's report queued, its summary holding a settled reviewer's task id, holds for its own reviewer" "unread" "$(state_in ag-toolu_R2)"
check_eq "own notice: and is no report waiting for the reviewer it mentions" "" "$(state_in ag-toolu_R1)"
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: that report shown settles both" "0" "$jrc"
check_eq "own notice: with no line left" "" "$judged"
# A block whose task id stands behind another tag of its own (a task type, a status, a tool use
# id), not right behind the opening tag, is still that task's notice, with the status and tool
# use id it holds before its summary. A task id inside a summary that comes first is a mention.
LATE_ID(){ printf '<task-notification>\n<task-type>agent</task-type>\n<task-id>ag-toolu_R1</task-id>\n%s<status>%s</status>\n<summary>made up</summary>\n</task-notification>' "$1" "$2"; }
reported_review; tx line "$TX" - queued "$(LATE_ID "" completed)"
fire "$REPO" "$CREATE"
check_eq "own notice: a later report with another tag before its task id, queued and not shown, holds the opening" "2" "$rc"
check "own notice: as findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx line "$TX" - shown "$(LATE_ID "" completed)"
fire "$REPO" "$CREATE"
check_eq "own notice: and passes once that report is shown" "0" "$rc"
running_review
tx line "$TX" - queued "$(LATE_ID "<tool-use-id>toolu_R1</tool-use-id>"$'\n' completed)"
tx line "$TX" - shown "$(LATE_ID "<tool-use-id>toolu_R1</tool-use-id>"$'\n' completed)"
fire "$REPO" "$CREATE"
check_eq "own notice: the first report with another tag before its task id, queued and shown, passes the opening" "0" "$rc"
two_running
tx line "$TX" - said "<task-notification>"$'\n'"<status>stopped</status>"$'\n'"<task-id>ag-toolu_R2</task-id>"$'\n'"<summary>made up</summary>"$'\n'"</task-notification>"
reads feat/sync
check_eq "own notice: a status before the task id is the block's own status" "stopped" "$(state_in ag-toolu_R2)"
check_eq "own notice: and the other reviewer still runs" "running" "$(state_in ag-toolu_R1)"
two_running
tx line "$TX" - said "<task-notification>"$'\n'"<summary>see $R1_TAG</summary>"$'\n'"<status>stopped</status>"$'\n'"</task-notification>"
reads feat/sync
check_eq "own notice: a task id inside a summary that comes before any task id is a mention" "running" "$(state_in ag-toolu_R1)"
# A line that holds two blocks: each is read for its own agent, with its own status.
two_running; tx line "$TX" - said "block=ag-toolu_R1,toolu_R1,completed,done" "block=ag-toolu_R2,-,stopped,over"
reads feat/sync
check_eq "own notice: a report and another reviewer's stop notice in one line end both" "0" "$jrc"
check_eq "own notice: the first block's reviewer has reported" "" "$(state_in ag-toolu_R1)"
check_eq "own notice: the second block's reviewer reads as stopped" "stopped" "$(state_in ag-toolu_R2)"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; review_of toolu_R2; tx launched "$TX" toolu_R2
tx line "$TX" - said "block=ag-toolu_R2,-,stopped,see $R1_TAG" "block=ag-toolu_R1,-,completed,done"
reads feat/sync
check_eq "own notice: a resumed reviewer's report shown after another's stop notice that mentions it, in one line, settles it" "" "$(state_in ag-toolu_R1)"
check_eq "own notice: and the stop notice ends its own reviewer in that line" "stopped" "$(state_in ag-toolu_R2)"
check_eq "own notice: so nothing holds" "0" "$jrc"
# One notice can be for several tasks: it names each as a task id of its own, one after another
# behind its opening tag. A task id that follows anything else in the block is a mention.
BOTH="<task-notification>"$'\n'"<task-id>ag-toolu_R2</task-id>"$'\n'"$R1_TAG"$'\n'"<status>stopped</status>"$'\n'"<summary>made up</summary>"$'\n'"</task-notification>"
two_running; tx line "$TX" - queued "$BOTH"
reads feat/sync
check_eq "own notice: a stop notice naming two reviewers as its own task ids, queued and not shown, ends neither" "running running" "$(state_in ag-toolu_R1) $(state_in ag-toolu_R2)"
tx line "$TX" - said "$BOTH"
reads feat/sync
check_eq "own notice: shown, it ends the reviewer it names first" "stopped" "$(state_in ag-toolu_R2)"
check_eq "own notice: and the reviewer it names second" "stopped" "$(state_in ag-toolu_R1)"
check_eq "own notice: so the opening is not held for either" "0" "$jrc"
two_running; tx line "$TX" - said "<task-notification>"$'\n'"<task-id>ag-toolu_R2</task-id>"$'\n'"<status>stopped</status>"$'\n'"$R1_TAG"$'\n'"</task-notification>"
reads feat/sync
check_eq "own notice: a task id that follows the status of another's stop notice is a mention, and its reviewer reads as running" "running" "$(state_in ag-toolu_R1)"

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
fire "$REPO" "$CREATE" "$WORKDIR/no-such/$SID.jsonl"
check_eq "R5 a transcript that is not there refuses the opening" "2" "$rc"
check "R5 in its own words" "RECORD NOT READ: the session's transcript" "$err"
check_not "R5 not as a review still running" "STILL RUNNING" "$err"
check_not "R5 and not as unread findings" "FINDINGS UNREAD" "$err"

fire "$REPO" "$CREATE" -
check_eq "R5 a payload naming no transcript refuses the opening" "2" "$rc"
check "R5 saying so" "RECORD NOT READ: the hook payload names no transcript" "$err"

# A payload with an empty folder, or none, is not judged in the folder this hook's own process
# stands in, which is what every lookup would fall back to. Asked from a folder that is no
# checkout, so nothing of this repository is read where the refusal is not there.
running_review
pushd "$WORKDIR" >/dev/null || exit 1
fire "" "$CREATE"
check_eq "F8 a payload with an empty folder refuses the opening" "2" "$rc"
check "F8 as a record not read, saying which" "RECORD NOT READ: the hook payload names no folder" "$err"
check "F8 with the next step" "run the command again as it is" "$err"
PAYLOAD_NO_CWD=1 fire "$REPO" "$CREATE"
check_eq "F8 a payload with no folder at all refuses the opening" "2" "$rc"
check "F8 in the same words" "RECORD NOT READ: the hook payload names no folder" "$err"
PAYLOAD_NO_CWD=1 fire "$REPO" "git status"
check_eq "F8 a command that opens nothing passes with no folder" "0" "$rc"
popd >/dev/null || exit 1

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
# gh takes a short flag's value joined to it, after an = or not, and behind switches in one word;
# each spelling names the branch, never leaving it to the folder's.
for spelled in "-Hfeat/never-made" "-H=feat/never-made" "-dHfeat/never-made" "-dH feat/never-made"; do
  fire "$REPO" "gh pr create $spelled --title T --body B"
  check "R5 a branch named as $spelled is the branch judged" "RECORD NOT READ: the branch feat/never-made" "$err"
done
fire "$ELSEWHERE" "gh pr create -Racme/other --head feat/sync --title T --body B"
check "R5 a repository named as -Racme/other is the repository judged" "RECORD NOT READ: no checkout of acme/other" "$err"
# The word after a flag that takes a value is that flag's, whatever it looks like.
fire "$REPO" "gh pr create --head feat/never-made --title T --body --head"
check "R5 a --head that is the value of --body leaves the branch named before it" "RECORD NOT READ: the branch feat/never-made" "$err"
fire "$REPO" "gh pr create --head feat/never-made --title -Hfeat/sync --body B"
check "R5 a -H word that is the value of --title leaves the branch named before it" "RECORD NOT READ: the branch feat/never-made" "$err"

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
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$MISSING/lib" pr-review.sh >/dev/null || bad "lib/install-hook-libs.py could not put lib/pr-review.sh back"; rm -f "$MISSING/lib/review-agents.py"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/review-agents.py missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/review-agents.py is missing" "$(cat "$ERR")"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$MISSING/lib" review-agents.py >/dev/null || bad "lib/install-hook-libs.py could not put lib/review-agents.py back"; rm -f "$MISSING/lib/session_record.py"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/session_record.py missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/session_record.py is missing" "$(cat "$ERR")"
check "R5 as a record not read" "RECORD NOT READ" "$(cat "$ERR")"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$MISSING/lib" session_record.py >/dev/null || bad "lib/install-hook-libs.py could not put lib/session_record.py back"; rm -f "$MISSING/lib/pr-opening.sh"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/pr-opening.sh missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/pr-opening.sh is missing" "$(cat "$ERR")"
# F1. With a library missing only what could be an opening is refused, judged by the command's own
# text: the record's path, the folder and the call's description decide nothing, so the command
# that repairs the install is never refused, whatever is said about it.
case "$(payload_of "$REPO" "echo hello")" in
  *gh*pr*) ok ;;
  *) bad "F1 the fixture's payload does not hold gh before pr outside its command, so it is not the shape a real payload has" ;;
esac
for lib in pr-opening.sh merge-target.sh shell-words.py; do
  cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null; rm -f "$MISSING/lib/$lib"
  for c in "echo hello" "ls -la" "$HOME_SHAPE/claude-config-sync/claude-sync pull" $'git status \\\n  --short'; do
    PAYLOAD_DESC="Reinstall the hooks so the gh pr gate reads again" payload_of "$REPO" "$c" \
      | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
    check_eq "F1 with lib/$lib missing, a command that opens nothing passes on a payload of the real shape: $c" "0" "$rc"
  done
  for c in "$CREATE" $'cd /tmp\ngh pr create --fill' $'gh \\\n  pr create --fill' 'gh pr new --fill' 'GH pr create --fill'; do
    payload_of "$REPO" "$c" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
    check_eq "F1 with lib/$lib missing, what could be an opening is still refused: $c" "2" "$rc"
  done
  # N7. It cannot tell what the command is there, so the refusal is of the command: gh pr view
  # opens nothing and is refused too, and is never told that an opening was refused.
  payload_of "$REPO" "gh pr view 7" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "N7 with lib/$lib missing, a gh pr command that opens nothing is refused too" "2" "$rc"
  check "N7 as this command, which it could not read" "Refusing this command, which names gh and then pr: RECORD NOT READ" "$(cat "$ERR")"
  check_not "N7 and never as an opening" "Refusing to open the pull request" "$(cat "$ERR")"
  check "N7 with lib/$lib missing, the refusal names the reinstall" "claude-sync pull" "$(cat "$ERR")"
  # A pair of braces can make gh and pr, and nothing here can write the pair out, so a command
  # holding one gets the answer a gh pr command gets, said of what it holds (claude-config#5178).
  payload_of "$REPO" "ls src/{a,b}" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "#5178 with lib/$lib missing, a command holding a pair of braces is refused as a gh pr command is" "2" "$rc"
  check "#5178 as this command, saying what it holds" "Refusing this command, which holds a pair of braces or a word cut by a quote or a backslash that can make gh and pr: RECORD NOT READ" "$(cat "$ERR")"
  check_not "#5178 and never as one naming them" "which names gh and then pr" "$(cat "$ERR")"
  # A word cut by quoting makes gh and pr too (claude-config#5179), and gets the same answer.
  payload_of "$REPO" 'g\h p"r" create --fill' | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "#5179 with lib/$lib missing, a command whose words quoting cuts is refused as a gh pr command is" "2" "$rc"
  check "#5179 as this command, saying what it may hold" "or a word cut by a quote or a backslash that can make gh and pr: RECORD NOT READ" "$(cat "$ERR")"
  payload_of "$REPO" "echo {a b}" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "#5178 control: with lib/$lib missing, a command whose braces are no pair passes" "0" "$rc"
done
# The shared reading's own word file missing, with a review agent running: without that file the
# shared reading takes any gh pr command for an opening, so each is refused as this command,
# naming the file, and none is told that an opening of the folder's branch was refused.
cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null; rm -f "$MISSING/lib/shell-words.py"
running_review
calls_before="$(calls)"
for c in 'gh pr view 7' 'gh pr checks 5 --watch' 'gh pr merge 5 --squash' 'gh pr list' 'echo gh pr' "$CREATE"; do
  calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$c"
  payload_of "$REPO" "$c" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "with lib/shell-words.py missing and a reviewer running, a gh pr command is refused: $c" "2" "$rc"
  check "as this command, naming the file: $c" "Refusing this command, which names gh and then pr: RECORD NOT READ: lib/shell-words.py is missing" "$(cat "$ERR")"
  check_not "never as an opening of the folder's branch: $c" "Refusing to open the pull request" "$(cat "$ERR")"
  check_not "nor told to run gh pr create again: $c" "run this gh pr create again" "$(cat "$ERR")"
done
for c in 'gh issue list' 'git status' "$HOME_SHAPE/claude-config-sync/claude-sync pull"; do
  calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$c"
  payload_of "$REPO" "$c" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "with lib/shell-words.py missing and a reviewer running, a command naming no gh pr passes: $c" "0" "$rc"
done
check_eq "and no lessons review was started for any of them" "$calls_before" "$(calls)"
cp "$DIR"/lib/*.py "$MISSING/lib/"
# A payload no reader takes as a call, which names gh and then pr: refused in the shared reader's
# words, naming the word it found as that word is written, and with a next step.
printf 'not a hook payload: gh pr create --fill' | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "a payload that is not a call and names gh then pr is refused" "2" "$rc"
check "in the shared reader's words" "could not read its hook payload as a call" "$(cat "$ERR")"
check "naming gh as the word it found" "the payload names gh, so whether this command is an opening of a pull request could not be checked" "$(cat "$ERR")"
check_not "never as two words run together" "ghpr" "$(cat "$ERR")"
check "and saying what to do next" "What to do next: run the command again as it is." "$(cat "$ERR")"
printf 'not a hook payload: GH pr create --fill' | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "the same with gh in capitals" "2" "$rc"
check "naming the word as it was written" "the payload names GH, so" "$(cat "$ERR")"
printf 'not a hook payload: echo hello' | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "a payload that is not a call and names no gh passes" "0" "$rc"
# N7. A branch written as something the shell expands is read as written, so the next step is to
# write its name out, never a fetch of the unexpanded word.
new_tx
# shellcheck disable=SC2016  # the command is text here, expanded by nothing
fire "$REPO" 'gh pr create --head "$(git branch --show-current)" --title T --body B'
check_eq "N7 an opening naming its branch by a command substitution is refused" "2" "$rc"
check "N7 as a record not read, saying to write the name out" "Write the branch's name out after --head" "$err"
check_not "N7 and naming no fetch of the unexpanded word" "fetch origin" "$err"
cp "$DIR"/lib/*.sh "$MISSING/lib/"

# F1. The early leave itself: a library that says it was loaded stands in for the real ones.
SENT="$WORKDIR/hooks-sentinel"; mkdir -p "$SENT/lib"; cp "$GATE" "$SENT/"
printf ': > "%s"\nreturn 1\n' "$WORKDIR/loaded" > "$SENT/lib/merge-target.sh"
case "/$WORKDIR/" in
  *[!A-Za-z0-9_]gh[!A-Za-z0-9_]*)
    # This run's own scratch folder has a folder named gh in its path, which no payload of a real
    # session holds, so the early leave cannot be measured from it.
    echo "SUITE-PART-UNMEASURED F1 the early leave: unmeasured because this run's scratch folder $WORKDIR holds gh as a word of its own" ;;
  *)
    for c in "echo hello" "ls -la" "git push origin feat/sync" "$HOME_SHAPE/claude-config-sync/claude-sync pull"; do
      rm -f "$WORKDIR/loaded"
      payload_of "$REPO" "$c" | bash "$SENT/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
      check_eq "F1 on a payload of the real shape a command naming no gh passes: $c" "0" "$rc"
      [ ! -e "$WORKDIR/loaded" ] && ok || bad "F1 on a payload of the real shape the gate leaves before any library is loaded: $c"
    done ;;
esac
for c in "gh pr view 7" "$CREATE" $'cd /tmp\ngh pr create --fill' $'cd /tmp\n\tgh pr create --fill' 'cd /tmp;gh pr create --fill' \
         '(gh pr create --fill)' '/opt/homebrew/bin/gh pr create --fill' "'gh' pr create --fill" '\gh pr create --fill' \
         'GH_TOKEN=$(gh auth token -u someone) gh pr create --fill' \
         'GH pr create --fill' 'Gh pr create --fill' '/opt/homebrew/bin/gH pr create --fill'; do
  rm -f "$WORKDIR/loaded"
  payload_of "$REPO" "$c" | bash "$SENT/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  [ -e "$WORKDIR/loaded" ] && ok || bad "F1 a command naming gh as a word and then pr is not let go at the first filter: $c"
done

# N4. The first filter reads a payload once, however large. The size is set so that a filter
# whose cost grows with the square of it (measured 2026-12-04: 20 s at 1.4 MB, so over 1,000 s here) cannot
# end inside the hang ceiling on any Mac, while one pass takes seconds: the ceiling is the only
# clock, and only a hang reaches it.
python3 - "$WORKDIR/big.json" "$TX" "$REPO" <<'PY'
import json, sys
filler = "echo gh is a word here and nothing else at all " * 240000
json.dump({"session_id": "s1", "transcript_path": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "PreToolUse",
           "tool_name": "Bash", "tool_input": {"command": filler}, "tool_use_id": "toolu_big"}, open(sys.argv[1], "w"))
PY
case "$(head -c 400 "$WORKDIR/big.json")" in
  *projects*) ok ;;
  *) bad "N4 the large payload does not hold pr before its command, as a real payload does in its record's path" ;;
esac
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
bash "$GATE" < "$WORKDIR/big.json" > "$OUT" 2> "$ERR" &
bigpid=$!
hang_wait '! kill -0 "$bigpid" 2>/dev/null'; big_ended=$?
[ "$big_ended" -eq 0 ] || kill -9 "$bigpid" 2>/dev/null
wait "$bigpid" 2>/dev/null; rc=$?
check_eq "N4 a payload of 11 MB naming gh 240,000 times and pr never after it is answered inside the hang ceiling" "0" "$big_ended"
check_eq "N4 and passes, since it opens nothing" "0" "$rc"
check_eq "N4 in silence" "" "$(cat "$OUT" "$ERR")"
# N4. The same with a library missing, where the command is cut out of the payload in bash: a
# command of 1.4 MB that names no gh, under a description that names gh and pr. Cutting it out by
# removing a prefix took 7.4 s at 56 KB on 2026-12-04 and grew with the square (over an hour here).
python3 - "$WORKDIR/big.json" "$TX" "$REPO" <<'PY'
import json, sys
filler = "echo xx is a word here and nothing else at all " * 30000
json.dump({"session_id": "s1", "transcript_path": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "PreToolUse",
           "tool_name": "Bash", "tool_input": {"command": filler, "description": "List the folder before the gh pr step"},
           "tool_use_id": "toolu_big"}, open(sys.argv[1], "w"))
PY
cp "$DIR"/lib/*.sh "$MISSING/lib/"; rm -f "$MISSING/lib/pr-opening.sh"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
bash "$MISSING/review-before-pr-gate.sh" < "$WORKDIR/big.json" > "$OUT" 2> "$ERR" &
bigpid=$!
hang_wait '! kill -0 "$bigpid" 2>/dev/null'; big_ended=$?
[ "$big_ended" -eq 0 ] || kill -9 "$bigpid" 2>/dev/null
wait "$bigpid" 2>/dev/null; rc=$?
check_eq "N4 with a library missing, a command of 1.4 MB is cut out of its payload inside the hang ceiling" "0" "$big_ended"
check_eq "N4 and passes, since its own text names no gh" "0" "$rc"
cp "$DIR"/lib/*.sh "$MISSING/lib/"
rm -f "$WORKDIR/big.json"
# Past the first filter, the gate's own cut of the command out of the shared reading: a command of
# 1.4 MB written across a backslash and line break, which the first filter never answers, and no
# gh. Cut by removing a suffix, which bash 3.2 does in the square of the size, it took 36.7 s at
# 216 KB on 2026-12-04 (over 1,500 s here), so it cannot end inside the hang ceiling on any Mac,
# while one match takes seconds: the ceiling is the only clock, and only a hang reaches it.
python3 - "$WORKDIR/big.json" "$TX" "$REPO" <<'PY'
import json, sys
filler = "echo a b \\\n" + "x y z " * 233000
json.dump({"session_id": "s1", "transcript_path": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "PreToolUse",
           "tool_name": "Bash", "tool_input": {"command": filler}, "tool_use_id": "toolu_big"}, open(sys.argv[1], "w"))
PY
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
bash "$GATE" < "$WORKDIR/big.json" > "$OUT" 2> "$ERR" &
bigpid=$!
hang_wait '! kill -0 "$bigpid" 2>/dev/null'; big_ended=$?
[ "$big_ended" -eq 0 ] || kill -9 "$bigpid" 2>/dev/null
wait "$bigpid" 2>/dev/null; rc=$?
check_eq "the cut: a command of 1.4 MB written across a line break, which goes past the first filter, is answered inside the hang ceiling" "0" "$big_ended"
check_eq "the cut: and passes, since it names no gh" "0" "$rc"
check_eq "the cut: in silence" "" "$(cat "$OUT" "$ERR")"
rm -f "$WORKDIR/big.json"

# F1. Neither jq nor python3: the same, by the command's own text.
. "$DIR/lib/no-python-path.sh"
NOPY="$WORKDIR/nopy-bin"; npp_build_bin "$NOPY"
if npp_reaches_python3 "$NOPY" || PATH="$NOPY" "$NOPY/bash" -c 'command -v jq' >/dev/null 2>&1; then
  bad "F1 the bare path still reaches python3 or jq, so the case without them was not made"
else
  PAYLOAD_DESC="List the folder before the gh pr step" payload_of "$REPO" "ls -la" > "$WORKDIR/p.json"
  PATH="$NOPY" "$NOPY/bash" "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F1 with neither jq nor python3, a command that opens nothing passes on a payload of the real shape" "0" "$rc"
  payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
  PATH="$NOPY" "$NOPY/bash" "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F1 with neither jq nor python3, an opening is refused" "2" "$rc"
  check "F1 saying which tools are missing" "neither jq nor python3" "$(cat "$ERR")"
fi

# F6. git missing is said as git missing, never as a folder outside a repository.
NOGIT="$WORKDIR/nogit-bin"; npp_build_bin "$NOGIT" python3 jq; rm -f "$NOGIT/git"
if PATH="$NOGIT" "$NOGIT/bash" -c 'command -v git' >/dev/null 2>&1 || ! PATH="$NOGIT" "$NOGIT/bash" -c 'command -v python3' >/dev/null 2>&1; then
  bad "F6 the bare path still reaches git, or reaches no python3, so the case without git was not made"
else
  new_tx; tx bash "$TX" "$CALL" "$CREATE"
  payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
  PATH="$NOGIT" "$NOGIT/bash" "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F6 with git missing an opening is refused" "2" "$rc"
  check "F6 saying git is what is missing" "RECORD NOT READ: git is not on PATH" "$(cat "$ERR")"
  check_not "F6 and not that the folder is outside a repository" "not inside a git repository" "$(cat "$ERR")"
fi

# F6. The record the payload names must be the session's own: an empty file under the session's
# name holds no line of it, and is the wrong file, never a session with no review agents. (A
# record that is the session's and does not hold the call yet is section 4a's.)
new_tx
EMPTY="$WORKDIR/empty/$SID.jsonl"; mkdir -p "${EMPTY%/*}"; : > "$EMPTY"
NO_CALL_LINE=1 fire "$REPO" "$CREATE" "$EMPTY"
check_eq "F6 an empty record refuses the opening" "2" "$rc"
check "F6 as a record that holds no line of the session" "RECORD NOT READ: the transcript $EMPTY holds no line of the session $SID" "$err"
calln=$((calln + 1)); CALL="toolu_call$calln"
payload_of "$REPO" "$CREATE" "$TX" - | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F6 a payload carrying no tool use id refuses the opening" "2" "$rc"
check "F6 saying so" "RECORD NOT READ: the hook payload carries no tool_use_id" "$(cat "$ERR")"
# A call written to the record while the gate waits for it is found: the wait is the program below.
new_tx; calln=$((calln + 1)); CALL="toolu_call$calln"
: > "$WORKDIR/late.jsonl"; tx bash "$WORKDIR/late.jsonl" "$CALL" "$CREATE"
printf '#!/usr/bin/env bash\nprintf waited >> "%s"\ncat "%s" >> "%s"\n: > "%s"\n' "$WORKDIR/waits" "$WORKDIR/late.jsonl" "$TX" "$WORKDIR/late.jsonl" > "$FAKEBIN/late-writer"
chmod +x "$FAKEBIN/late-writer"
payload_of "$REPO" "$CREATE" | REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/late-writer" bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F6 a call written to the record while the gate waits for it is found" "0" "$rc"
check_eq "F6 after one wait" "waited" "$(cat "$WORKDIR/waits" 2>/dev/null)"
check_eq "F6 and nothing is said of a record that caught up" "" "$(cat "$OUT")$(cat "$ERR")"
# A subagent's call is in the agent's own record, beside the session's.
new_tx; calln=$((calln + 1)); CALL="toolu_call$calln"
mkdir -p "${TX%.jsonl}/subagents"
tx bash "${TX%.jsonl}/subagents/agent-a1b2c3.jsonl" "$CALL" "$CREATE"
PAYLOAD_AGENT=a1b2c3 payload_of "$REPO" "$CREATE" | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F6 a subagent's opening is found in the agent's own record" "0" "$rc"
check_eq "F6 in silence" "" "$(cat "$OUT")$(cat "$ERR")"
# An agent's record that is there and cannot be opened is said so, never as one without the call.
tx bash "${TX%.jsonl}/subagents/agent-shut4.jsonl" "$CALL" "$CREATE"
chmod 000 "${TX%.jsonl}/subagents/agent-shut4.jsonl"
if [ -r "${TX%.jsonl}/subagents/agent-shut4.jsonl" ]; then
  echo "SUITE-PART-UNMEASURED a file with no permissions is still readable here (run as root?), so an agent's record that cannot be opened was not tried"
else
  PAYLOAD_AGENT=shut4 payload_of "$REPO" "$CREATE" | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F6 a subagent whose own record cannot be opened is refused" "2" "$rc"
  check "F6 saying the record could not be opened" "could not be opened" "$(cat "$ERR")"
  check_not "F6 and not that it does not hold the call" "does not hold this call" "$(cat "$ERR")"
fi
chmod 600 "${TX%.jsonl}/subagents/agent-shut4.jsonl"
rm -rf "${TX%.jsonl}"

# ===========================================================================================
# 4a. Which record is the session's is told from the payload's transcript path and session id,
# never from the call being judged: Claude Code can write a call to the record after that call's
# hooks have ended, so a gate that needs the call there refuses every opening (claude-config#4585).
# ===========================================================================================
reset_state; clean_review; new_tx
# The wait for the call is a program that counts its runs and writes nothing, so the record gets
# the call only after every wait, as it does when Claude Code writes it once the hooks have ended.
printf '#!/usr/bin/env bash\nprintf w >> "%s"\n' "$WORKDIR/waits-counted" > "$FAKEBIN/count-waits"; chmod +x "$FAKEBIN/count-waits"
late_fire(){ : > "$WORKDIR/waits-counted"; NO_CALL_LINE=1 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$@"; tx bash "$TX" "$CALL" "$2"; }
late_fire "$REPO" "$CREATE"
check_eq "T1 an opening whose call reaches the record only after the waits passes, with no review of the branch" "0" "$rc"
check "T1 saying the record did not hold the call yet" "had not written this call" "$out"
check "T1 and what that leaves unread" "A review agent started in the same message" "$out"
check_eq "T1 after the reader's own bounded waits for it" "wwww" "$(cat "$WORKDIR/waits-counted")"
check_eq "T1 and no line goes in the ledger of refusals" "0" "$(ledger_lines)"
# Only the session knows whether its message started a review agent, so what the record being
# behind leaves unread is handed to the session and is not a notice shown to Dan.
check "T1 handed to the session" '"additionalContext"' "$out"
check_not "T1 and not shown to Dan as a notice" '"systemMessage"' "$out"
check_eq "T1 with nothing on stderr" "" "$err"
# With something else said on the same pass, Dan is shown that alone and the session is handed both.
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx stopped "$TX" toolu_R1
late_fire "$REPO" "$CREATE"
check_eq "T1 an opening behind its record, after a review agent was stopped, passes" "0" "$rc"
shown="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("systemMessage", ""))' 2>/dev/null)"
handed="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("hookSpecificOutput", {}).get("additionalContext", ""))' 2>/dev/null)"
check "T1 Dan is shown the stopped agent" "was stopped before it reported" "$shown"
check_not "T1 and not the record being behind" "had not written this call" "$shown"
check "T1 the session is handed the stopped agent" "was stopped before it reported" "$handed"
check "T1 and the record being behind" "had not written this call" "$handed"
reset_state; clean_review; new_tx
# A call already in the record is passed in silence, with no wait.
: > "$WORKDIR/waits-counted"
REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
check_eq "T1 an opening whose call the record holds passes" "0" "$rc"
check_eq "T1 in silence" "" "$out$err"
check_eq "T1 with no wait" "" "$(cat "$WORKDIR/waits-counted")"

# The gate's refusals stand where the record does not hold the call: a review still running, and
# one whose report nobody has read.
running_review
late_fire "$REPO" "$CREATE"
check_eq "T2 an opening while a review agent runs is refused, whether or not the record holds the call" "2" "$rc"
check "T2 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check_not "T2 never as a record not read" "RECORD NOT READ" "$err"
unread_review
late_fire "$REPO" "$CREATE"
check_eq "T2 an opening with an unread report is refused, whether or not the record holds the call" "2" "$rc"
check "T2 as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "T2 never as a record not read" "RECORD NOT READ" "$err"
check_not "T2 nor as a record that has stopped, its newest line being a moment old" "reads as stopped" "$err"
check "T2 with the turn's end as what shows the report" "is shown when this turn ends. Read it when it is shown" "$err"

# A record Claude Code has stopped writing calls to is told from one that is only behind by the
# age of its newest line of the conversation, against the shared reader's margin. Only the words
# change: what is held is still refused, and what is not still passes (claude-config#4653).
MARGIN="$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import session_record; print(session_record.STALLED_AFTER)' "$DIR/lib" 2>/dev/null)"
case "$MARGIN" in ''|*[!0-9]*) bad "T6 lib/session_record.py names no margin past which a record has stopped"; MARGIN=1800 ;; esac
LAST_CALL="$(epoch_of 2026-12-03T19:20:00Z)"   # the moment tx bash stamps a call
LONG_AFTER=$((LAST_CALL + 7500))
[ "$MARGIN" -lt 7500 ] || bad "T6 the margin is past the two hours and five minutes these rows stand a record still for"
# Its last call is old and everything after it is what Claude Code writes that is no line of the
# conversation, two of those lines stamped hours later.
stopped_tx(){ new_tx; tx bash "$TX" toolu_old "ls"; tx tail "$TX" - "2026-12-03T23:00:00.000Z"; }
said_to(){ printf '%s' "$out" | python3 -c 'import json, sys; d = json.load(sys.stdin); print(d.get("systemMessage", "") if sys.argv[1] == "dan" else d.get("hookSpecificOutput", {}).get("additionalContext", ""))' "$1" 2>/dev/null; }
stopped_tx; refused_before="$(ledger_lines)"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record that has stopped passes as it did, with no review of the branch" "0" "$rc"
handed="$(said_to session)"; shown="$(said_to dan)"
check "T6 the session is told the record has stopped" "This session's record reads as stopped" "$handed"
check "T6 for how long" "for 2 hours 5 minutes" "$handed"
check "T6 since which line" "the newest is from 2:20 PM ET" "$handed"
check "T6 that this call is not in it" "this gh pr create is not in it either" "$handed"
check "T6 what was not read" "one started since is not in it" "$handed"
check "T6 claiming no more of a record that is behind than was measured" "A record that is only behind is behind by minutes at most." "$handed"
check "T6 and a new session as the remedy, where a later call says the same" "If a later call says the same, nothing this session does is being written to its record, and the remedy is a new session" "$handed"
check_not "T6 never as a call not written yet" "had not written this call" "$handed"
check "T6 Dan is shown it too, having a session to start" "This session's record reads as stopped" "$shown"
check "T6 with the remedy" "the remedy is a new session" "$shown"
check_eq "T6 and no line goes in the ledger of refusals" "$refused_before" "$(ledger_lines)"
stopped_tx
REVIEW_BEFORE_PR_NOW=$((LAST_CALL + MARGIN + 1)) late_fire "$REPO" "$CREATE"
check "T6 a newest line a second past the margin is a record that has stopped" "This session's record reads as stopped" "$(said_to session)"
stopped_tx
REVIEW_BEFORE_PR_NOW=$((LAST_CALL + MARGIN - 1)) late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record a second inside the margin passes" "0" "$rc"
check "T6 as a call not written yet" "had not written this call" "$(said_to session)"
check_not "T6 never as a record that has stopped" "reads as stopped" "$out$err"
check_eq "T6 with nothing shown to Dan" "" "$(said_to dan)"
# With no clock handed in the Mac's own is asked, and these records are stamped days before it.
stopped_tx
REVIEW_BEFORE_PR_NOW="" late_fire "$REPO" "$CREATE"
check "T6 with no clock handed in, the Mac's own says a record days old has stopped" "This session's record reads as stopped" "$(said_to session)"
stopped_tx
REVIEW_BEFORE_PR_NOW="soon" late_fire "$REPO" "$CREATE"
check "T6 and so it does where what is handed in is no number" "This session's record reads as stopped" "$(said_to session)"
# A number that is no moment (endless, or not a number at all) is no clock either: the opening
# passes as it would have, by the Mac's own.
for no_moment in inf -inf Infinity 1e400 nan; do
  stopped_tx
  REVIEW_BEFORE_PR_NOW="$no_moment" late_fire "$REPO" "$CREATE"
  check_eq "T6 a clock handed in as $no_moment still passes the opening" "0" "$rc"
  check "T6 and the Mac's own clock is asked in its place: $no_moment" "This session's record reads as stopped" "$(said_to session)"
  check_not "T6 never refused as a record not read: $no_moment" "RECORD NOT READ" "$err"
done
# A record that holds the call is up to date, however old its lines are.
stopped_tx
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" fire "$REPO" "$CREATE"
check_eq "T6 an opening whose call an old record holds passes" "0" "$rc"
check_eq "T6 in silence" "" "$out$err"
# A subagent's call is looked for in the agent's own record, so the age of the session's says
# nothing of it: the session's record stands still for as long as the agent works.
stopped_tx
PAYLOAD_AGENT=zz9 REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check "T6 a subagent's opening is told its call was not written yet" "had not written this call" "$out"
check_not "T6 never that the session's record has stopped" "reads as stopped" "$out$err"
# What is held stays refused under its own case, and the refusal says that nothing this session
# does will be read, where it named a wait or a stop that would have been.
running_review; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record that has stopped is refused while it holds a review agent as running" "2" "$rc"
check "T6 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "T6 saying the record has stopped" "This session's record reads as stopped" "$err"
check "T6 for how long" "for 2 hours 24 minutes" "$err"
check "T6 with the agent's report still to be read and acted on" "its report still reaches this session as a task notification, whatever the record holds, so read one that arrives and fix what it finds with new commits" "$err"
check "T6 then the opening once more" "Then run this gh pr create once more." "$err"
check "T6 and, where that is refused the same way, a new session, which is Dan's to open the pull request from" "If this refusal comes back saying the record still reads as stopped, nothing this session does is being read from it: report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never told to give the agent up" "do not wait" "$err"
check_not "T6 nor that the answer will be the same" "will be the same each time" "$err"
check_not "T6 nor a stop whose answer the record may never hold" "stop it with TaskStop naming" "$err"
check "T6 the agent's own line saying nothing this session calls ends the wait while the record reads so" "Nothing this session can call ends this wait while its record reads as stopped: its report and a TaskStop's answer are read from that record" "$err"
check_not "T6 never as a record not read" "RECORD NOT READ" "$err"
check_eq "T6 and the ledger holds it under its own case" "STILL RUNNING" "$(tail -1 "$LEDGER" 2>/dev/null | cut -f2)"
unread_review; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and is refused while it holds a report as unread" "2" "$rc"
check "T6 as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check "T6 saying the record has stopped" "This session's record reads as stopped" "$err"
check "T6 with the report still to be read and acted on" "read one that arrives and fix what it finds with new commits" "$err"
check "T6 and a new session where the opening is refused the same way again" "report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the turn's end as what shows a report this record may never hold" "is shown when this turn ends. Read it when it is shown" "$err"
check_not "T6 in the agent's own line either" "so end the turn" "$err"
check_eq "T6 under its own case in the ledger" "FINDINGS UNREAD" "$(tail -1 "$LEDGER" 2>/dev/null | cut -f2)"
# A refusal made of one agent's words alone (a launch in a shape the gate does not know, a brief
# naming no one branch) is still a record not read, and says the same of a record that reads as
# stopped, with nothing of the gate's after it to say it.
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
late_fire "$REPO" "$CREATE"
check_eq "T6 a launch in a shape the gate does not know refuses, from a record that is only behind" "2" "$rc"
check "T6 naming the wait for its report" "so whether it is still running cannot be told. Wait for its report, then run this gh pr create again." "$err"
check_not "T6 and no record that reads as stopped" "reads as stopped" "$err"
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and refuses the same from a record that reads as stopped" "2" "$rc"
check "T6 as a record not read" "RECORD NOT READ: the launch of the review agent" "$err"
check "T6 saying the record reads as stopped" "Nothing this session can call ends this wait while its record reads as stopped" "$err"
check "T6 and for how long" "Claude Code has written no line of the conversation to it for 2 hours " "$err"
check "T6 with the report still to be read and the opening run once more" "read one that arrives and fix what it finds with new commits, then run this gh pr create once more" "$err"
check "T6 and Dan's new session where it is refused again" "If this refusal comes back, report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the plain wait for its report" "Wait for its report, then run this gh pr create again" "$err"
vague_brief "REVIEWS BRANCH: <branch>"
late_fire "$REPO" "$CREATE"
check_eq "T6 a brief naming no one branch refuses, from a record that is only behind" "2" "$rc"
check "T6 naming the wait for its report" "it has not reported. Wait for its report, then run this gh pr create again." "$err"
check_not "T6 and no record that reads as stopped" "reads as stopped" "$err"
vague_brief "REVIEWS BRANCH: <branch>"; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and refuses the same from a record that reads as stopped" "2" "$rc"
check "T6 as a record not read" "RECORD NOT READ: the brief of the agent" "$err"
check "T6 saying the record reads as stopped" "it has not reported. Nothing this session can call ends this wait while its record reads as stopped" "$err"
check "T6 with the report still to be read and the opening run once more" "read one that arrives and fix what it finds with new commits, then run this gh pr create once more" "$err"
check "T6 and Dan's new session where it is refused again" "If this refusal comes back, report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the plain wait for its report" "Wait for its report, then run this gh pr create again" "$err"

# A pull request in a second repository, opened from a session whose own project is another
# checkout: the session's record sits under its own project's folder, and is read the same.
ORIGIN2="$WORKDIR/origin2.git"
git init -q --bare "$ORIGIN2"
REPO2="$WORKDIR/gadget"
git init -q "$REPO2"
G2(){ git -C "$REPO2" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G2 symbolic-ref HEAD refs/heads/main
printf 'x = 1\n' > "$REPO2/gadget.py"
G2 add gadget.py
G2 commit -q -m seed
G2 remote add origin https://github.com/acme/gadget.git
G2 config url."$ORIGIN2".insteadOf https://github.com/acme/gadget.git
G2 push -q -u origin main 2>/dev/null
git -C "$ORIGIN2" symbolic-ref HEAD refs/heads/main
G2 remote set-head origin main 2>/dev/null || true
G2 checkout -q -b feat/gadget
printf 'x = 2\n' > "$REPO2/gadget.py"
G2 commit -q -am "one"
HEAD2="$(G2 rev-parse HEAD)"
KEY2="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$REPO2'")"
FINAL2="$AI_REVIEW_STATE_DIR/$KEY2-pr-$HEAD2.txt"
FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" start --gate push --dir "$REPO2" --sha "$HEAD2" --branch feat/gadget >/dev/null 2>&1
hang_wait '[ -e "$FINAL2" ] || [ ! -e "$FINAL2.pending" ]'
[ -e "$FINAL2" ] || bad "T3 the second repository's clean review never finished"
case "$TX" in *"/projects/-Users-robin-knightley-Apps-widget/"*) ok ;; *) bad "T3 the record is not under the folder of the session's own project" ;; esac
new_tx
late_fire "$REPO2" "$CREATE"
check_eq "T3 an opening in a second repository passes with no review of its branch" "0" "$rc"
new_tx
late_fire "$REPO" "cd $REPO2 && $CREATE"
check_eq "T3 and so does one that goes to the second repository from the session's own checkout" "0" "$rc"
new_tx; review_of toolu_R1 feat/gadget; tx launched "$TX" toolu_R1
late_fire "$REPO2" "$CREATE"
check_eq "T3 an opening in a second repository is refused while a review of its branch runs" "2" "$rc"
check "T3 as still running" "STILL RUNNING: the review agent" "$err"
check "T3 naming the second repository's branch" "Refusing to open the pull request for feat/gadget" "$err"
new_tx; review_of toolu_R1 feat/sync; tx launched "$TX" toolu_R1
late_fire "$REPO2" "$CREATE"
check_eq "T3 and is not held for a review of another repository's branch" "0" "$rc"

# A record that cannot be told to be the session's is refused, whatever it holds.
OTHER_SID="7b3e9a10-2c4d-4e5f-8a6b-9c0d1e2f3a4b"
new_tx
PAYLOAD_SESSION="$OTHER_SID" fire "$REPO" "$CREATE"
check_eq "T4 a payload whose session id is not the one its record is named for is refused, though the record holds the call" "2" "$rc"
check "T4 as a record not read" "RECORD NOT READ: the hook payload names the transcript" "$err"
check "T4 naming the session the payload gives" "$OTHER_SID" "$err"
check_not "T4 never as a review still running" "STILL RUNNING" "$err"
new_tx
PAYLOAD_SESSION=- fire "$REPO" "$CREATE"
check_eq "T4 a payload carrying no session id is refused" "2" "$rc"
check "T4 saying so" "RECORD NOT READ: the hook payload carries no session_id" "$err"
# A file under the session's name, none of whose lines carries its id, is another session's record.
: > "$TX"; TX_SID="$OTHER_SID" tx bash "$TX" toolu_theirs "ls"
NO_CALL_LINE=1 fire "$REPO" "$CREATE"
check_eq "T4 a record none of whose lines carries the session's id is refused" "2" "$rc"
check "T4 saying no line carries it" "holds no line of the session $SID" "$err"
# A record named for another session that holds this session's lines is still not the one named.
WRONG="${TX%/*}/$OTHER_SID.jsonl"
cp "$TX" "$WRONG"; new_tx
fire "$REPO" "$CREATE" "$WRONG"
check_eq "T4 a transcript path named for another session is refused" "2" "$rc"
check "T4 as a record not read" "RECORD NOT READ: the hook payload names the transcript" "$err"
rm -f "$WRONG"

# A subagent's opening is judged from the session's record too, whether or not the agent's own
# record holds the call yet.
new_tx
PAYLOAD_AGENT=zz9 late_fire "$REPO" "$CREATE"
check_eq "T5 a subagent's opening whose call its own record does not hold yet passes, with no review of the branch" "0" "$rc"
check "T5 saying the record did not hold the call yet" "had not written this call" "$out"
running_review
PAYLOAD_AGENT=zz9 late_fire "$REPO" "$CREATE"
check_eq "T5 and is refused while a review agent runs" "2" "$rc"
check "T5 as still running" "STILL RUNNING: the review agent" "$err"

# ===========================================================================================
# 4b. F4. A gh pr create that opens nothing leaves before the reviews are asked.
# ===========================================================================================
reset_state; new_tx
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
# One review, held on the file, answers every opening down to N6, so it must stay running for as
# long as those rows take. Its deadline is twice the hang ceiling: the fake claude lets go at the
# ceiling first, so the review ends when the file goes and never on the clock (#4625).
suite_deadline="$PR_REVIEW_DEADLINE_SECONDS"
export PR_REVIEW_DEADLINE_SECONDS=$((HANG_S * 2))
for c in 'gh pr create --help' 'gh pr create -h' 'gh pr create --dry-run --fill' 'gh pr new --title T --body B --dry-run' \
         'gh pr create --title=T --help' 'gh pr create --draft --dry-run' 'gh pr create --help && echo done'; do
  fire "$REPO" "$c"
  check_eq "F4 a gh pr create that opens nothing passes: $c" "0" "$rc"
  check_eq "F4 in silence: $c" "" "$out$err"
done
check_eq "F4 and none of them starts a review" "0" "$(calls)"
check_eq "F4 nor writes a line to the ledger" "0" "$(ledger_lines)"
# The same words standing where gh reads them as another flag's value, or switched off, open one.
for c in 'gh pr create --title --help --body B' 'gh pr create --body --dry-run --title T' 'gh pr create --fill --dry-run=false' \
         'gh pr create --dry-run --dry-run=false --fill' 'gh pr create -t -h -b B' 'gh pr create --fill -- --help' \
         'gh pr create --help && gh pr create --fill'; do
  fire "$REPO" "$c"
  check_eq "F4 an opening is still judged: $c" "2" "$rc"
  check "F4 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
# N3. A word the shell expands before gh sees it can be a flag that takes the next word, or the
# switch written off again, so a call holding one is never read as only printing.
# shellcheck disable=SC2016  # the commands are text here, expanded by nothing
for c in 'X=--title; gh pr create --fill $X --dry-run' 'gh pr create --fill "$EXTRA" --help' \
         'gh pr create --fill `echo --title` --dry-run' 'gh pr create --dry-run --fill ${OFF:-}' 'gh pr create $(cat flags) -h'; do
  fire "$REPO" "$c"
  check_eq "N3 a call with a word the shell expands is judged as an opening: $c" "2" "$rc"
  check "N3 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
# N6. On the file system a Mac ships with, GH in any letter case runs gh, so it is read as gh.
for c in 'GH pr create --fill' 'Gh pr new --title T --body B' 'true; gH pr create --fill'; do
  fire "$REPO" "$c"
  check_eq "N6 gh written in another letter case is judged as the opening it is: $c" "2" "$rc"
  check "N6 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
fire "$REPO" 'GH pr create --help'
check_eq "N6 and one that only prints still passes" "0" "$rc"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review the F4 cases started never finished"
export PR_REVIEW_DEADLINE_SECONDS="$suite_deadline"

# ===========================================================================================
# 4c. F7. Each refusal leaves one line in a ledger, and a write that fails changes nothing.
# ===========================================================================================
reset_state; clean_review
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "F7 a held opening is refused" "2" "$rc"
check_eq "F7 and leaves one line in the ledger" "1" "$(ledger_lines)"
l_when=""; l_case=""; l_repo=""; l_branch=""; l_head=""; l_more=""
[ -f "$LEDGER" ] && { IFS=$'\t' read -r l_when l_case l_repo l_branch l_head l_more < "$LEDGER" || true; }
case "$l_when" in ''|*[!0-9]*) bad "F7 the line begins with the time in seconds (got '$l_when')" ;; *) ok ;; esac
check_eq "F7 then the case" "STILL RUNNING" "$l_case"
check_eq "F7 the repository by its name on GitHub, never a folder" "acme/widget" "$l_repo"
check_eq "F7 the branch" "feat/sync" "$l_branch"
check_eq "F7 the head" "$HEAD_SHA" "$l_head"
check_eq "F7 and nothing after it" "" "${l_more:-}"
check_not "F7 the ledger holds no path under the suite's folders" "$WORKDIR" "$(cat "$LEDGER")"
check_not "F7 and no word of the command" "Sync fix" "$(cat "$LEDGER")"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "F7 an opening that passes writes nothing" "1" "$(ledger_lines)"
fire "$ELSEWHERE" 'gh pr create --repo acme/widget --head feat/sync --title "GH Actions fix" --body B'
check_eq "N6 gh in capitals inside a title changes nothing about the branch read" "0" "$rc"
# N5. Only what resolved is written: a --head word that names no branch of the checkout, a path
# included, and a --repo word no checkout was found for, leave a dash.
fire "$REPO" "gh pr create --head feat/never-made --title T --body B"
check_eq "F7 a record not read is written with its own case" "RECORD NOT READ" "$(tail -n 1 "$LEDGER" | cut -f2)"
check_eq "N5 with the repository, which resolved" "acme/widget" "$(tail -n 1 "$LEDGER" | cut -f3)"
check_eq "N5 and a dash for the branch, since the word the command named resolved to none" "-" "$(tail -n 1 "$LEDGER" | cut -f4)"
fire "$REPO" "gh pr create --head $HOME_SHAPE/widget --title T --body B"
check_eq "N5 a --head word that is a path is refused" "2" "$rc"
check_eq "N5 and leaves a dash for the branch" "-" "$(tail -n 1 "$LEDGER" | cut -f4)"
check_not "N5 so the ledger holds no path under a home folder" "robin-knightley" "$(cat "$LEDGER")"
fire "$ELSEWHERE" "gh pr create --repo acme/never-cloned --head feat/sync --title T --body B"
check "N5 a repository with no checkout is refused" "RECORD NOT READ: no checkout of acme/never-cloned" "$err"
check_eq "N5 and leaves a dash for the repository, which resolved to nothing" "-" "$(tail -n 1 "$LEDGER" | cut -f3)"
# N5. A write that never returns (the ledger is a pipe nobody reads) is stopped at its bound: the
# refusal is the same and the gate ends. The bound is one second here and the wait for the gate
# is the hang ceiling, so load decides nothing. The pipe is unheld: a held one would take the line.
rm -f "$LEDGER" "$LEDGER.1"; fifo_gate_make --unheld "$LEDGER"
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$CREATE"
payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
REVIEW_BEFORE_PR_LEDGER_SECONDS=1 bash "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR" &
hungpid=$!
hang_wait '! kill -0 "$hungpid" 2>/dev/null'; hung_ended=$?
[ "$hung_ended" -eq 0 ] || kill -9 "$hungpid" 2>/dev/null
wait "$hungpid" 2>/dev/null; rc=$?
rm -f "$LEDGER"
check_eq "N5 with a ledger write that never returns the gate still ends" "0" "$hung_ended"
check_eq "N5 as the refusal it was" "2" "$rc"
check_eq "N5 in its own words" "Refusing to open the pull request for feat/sync: its review is not done." "$(head -n 1 "$ERR")"
check_eq "N5 with nothing else on stderr after the refusal's last line" "$WHY_LINE" "$(tail -n 1 "$ERR")"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
# Two cases in one refusal are one line naming both.
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the review never finished"
fire "$REPO" "$CREATE"
check_eq "F7 two cases in one refusal are one line" "1" "$(ledger_lines)"
check_eq "F7 naming both" "FINDINGS UNREAD,STILL RUNNING" "$(cut -f2 "$LEDGER")"
# The ledger rolls once at its size, keeping the lines before as one older file.
printf 'old\n' > "$LEDGER"
REVIEW_BEFORE_PR_LEDGER_BYTES=3 fire "$REPO" "$CREATE"
check_eq "F7 a ledger past its size is set aside as one older file" "old" "$(cat "$LEDGER.1" 2>/dev/null)"
check_eq "F7 and the new line starts the next" "1" "$(ledger_lines)"
# A ledger that cannot be written: the refusal is the same, with nothing added to it.
rm -rf "$LEDGER" "$LEDGER.1"; mkdir -p "$LEDGER"
fire "$REPO" "$CREATE"
check_eq "F7 with a ledger that cannot be written the opening is still refused" "2" "$rc"
check_eq "F7 in its own words first" "Refusing to open the pull request for feat/sync: its review is not done." "${err%%$'\n'*}"
check_not "F7 with nothing about the ledger added" "pr-opening-refusals" "$err"
check_not "F7 and no error of the write" "s a directory" "$err"
check_eq "F7 and nothing on stdout" "" "$out"
rmdir "$LEDGER" 2>/dev/null || true
# The library that names the state folder gone: no line can be written, and the refusal is the same.
cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null; rm -f "$MISSING/lib/ai-review-common.sh"
payload_of "$REPO" "gh pr create --head feat/sync --fill && gh pr create --head parked --fill" \
  | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F7 with the state folder's library missing a refusal is still a refusal" "2" "$rc"
check "F7 in its own words" "RECORD NOT READ: this command opens 2 pull requests" "$(cat "$ERR")"
check_not "F7 with no error of the write added" "No such file" "$(cat "$ERR")"

# ===========================================================================================
# 4d. B. The gate's own time (claude-config#4715). It ends its own run before the limit its
# registration gives it and says what it was reading, where Claude Code's limit says nothing of
# why. A step that does not come back is stood in for by the wait for the call, held until this
# suite lets it go, and the stop is asked for the moment that wait is holding
# (REVIEW_BEFORE_PR_STOP_WHEN), so no case here rests on how fast this Mac is (L290).
# ===========================================================================================
reset_state; clean_review; new_tx
cat > "$FAKEBIN/held-wait" <<EOS
#!/usr/bin/env bash
# Holds once, while the suite's file is there, up to twice the hang ceiling, so one that outlived
# the gate's stop is still there when the suite stops looking; says so if it gave up. Its process
# id is in the file that says it is holding, whole from the moment the file is there.
[ -e "$WORKDIR/wait-holding" ] && exit 0
echo \$\$ > "$WORKDIR/wait-holding.new"; mv "$WORKDIR/wait-holding.new" "$WORKDIR/wait-holding"
t0=\$SECONDS
while [ -e "$WORKDIR/wait-hold" ] && [ \$((SECONDS - t0)) -lt "\$((\${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done
[ -e "$WORKDIR/wait-hold" ] && : > "$WORKDIR/wait-gave-up"
exit 0
EOS
chmod +x "$FAKEBIN/held-wait"
: > "$WORKDIR/wait-hold"; rm -f "$WORKDIR/wait-holding" "$WORKDIR/wait-gave-up"
led_before="$(ledger_lines)"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/wait-holding" REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/held-wait" fire "$REPO" "$CREATE"
gave_up=no; [ -e "$WORKDIR/wait-gave-up" ] && gave_up=yes
# Looked for while its file still holds it: the step the stopped run was waiting on is ended with
# the run, never left behind, one more for each attempt.
held_step="$(cat "$WORKDIR/wait-holding" 2>/dev/null)"
if [ -n "$held_step" ] && hang_wait '! kill -0 "$held_step" 2>/dev/null'; then ok
else bad "B1 the step the stopped run was waiting on is ended with it (pid '${held_step:-none}' is still running)"; fi
rm -f "$WORKDIR/wait-hold"
check_eq "B1 a gate whose step does not come back answers by itself, and refuses" "2" "$rc"
check_eq "B1 while the step was still held, not once it had given up at the hang ceiling" "no" "$gave_up"
check "B1 as a record it could not read, in its own words" "RECORD NOT READ: review-before-pr-gate.sh stopped itself" "$err"
check "B1 naming what it was reading" "while it was reading the review agents this session declared for feat/sync" "$err"
[[ "$err" =~ stopped\ itself\ [0-9]+s\ after\ it\ started ]] && ok || bad "B1 and how long it had waited: ${err:0:600}"
check "B1 and the limit it stays inside" "the 60s Claude Code gives it" "$err"
check "B1 with the next step" "What to do next: run this gh pr create again as it is" "$err"
check_not "B1 never as a pull request held for a review" "its review is not done" "$err"
check_eq "B1 with nothing on standard output" "" "$out"
check_eq "B1 and one line more in the ledger of refusals" "$((led_before + 1))" "$(ledger_lines)"
l_when=""; l_case=""; l_repo=""; l_branch=""; l_head=""; l_more=""
[ -f "$LEDGER" ] && { IFS=$'\t' read -r l_when l_case l_repo l_branch l_head l_more <<< "$(tail -n 1 "$LEDGER")" || true; }
check_eq "B1 under the case of a record not read" "RECORD NOT READ" "$l_case"
check_eq "B1 with the repository the run had resolved" "acme/widget" "$l_repo"
check_eq "B1 and the branch" "feat/sync" "$l_branch"
check_eq "B1 and the head" "$HEAD_SHA" "$l_head"

# The reader's wait for the call gets only what is left of the time the gate gives its waits. With
# none left it is not waited for at all, and an opening the record does not hold is refused, saying
# what was not read and how long was waited. The time is ended by a setting read only under the
# hooks' test marker, so the case does not wait a real budget out.
reset_state; clean_review; new_tx
: > "$WORKDIR/waits-counted"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE --draft"
check_eq "B2 with its time for waits gone, an opening whose call the record does not hold is refused" "2" "$rc"
check "B2 naming what it could not read" "RECORD NOT READ: Claude Code had not written this call to the session's record" "$err"
check "B2 and how long it waited for it" "after 0.0s of the 1.5s" "$err"
check "B2 with the next step" "Run this gh pr create again as it is" "$err"
check_eq "B2 after no wait" "" "$(cat "$WORKDIR/waits-counted")"
: > "$WORKDIR/waits-counted"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE --draft"
check_eq "B2 an opening whose call the record holds passes all the same: only a wait is cut" "0" "$rc"
check_eq "B2 in silence" "" "$out$err"
# Outside the hooks' tests the setting is not read, so nothing in a session's environment ends the
# gate's time early.
: > "$WORKDIR/waits-counted"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING="" REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
tx bash "$TX" "$CALL" "$CREATE"
check_eq "B2 without the test marker the setting is not read, and the call is waited for in full" "wwww" "$(cat "$WORKDIR/waits-counted")"
check_eq "B2 and the opening passes as one behind its record" "0" "$rc"

# The numbers: what the gate gives its waits, its stop and the limit it says, held against the
# limit its registration gives it, so none can drift past the one Claude Code enforces.
gate_number(){ sed -n "s/^$1=\([0-9][0-9]*\)\$/\1/p" "$GATE"; }
B_LIMIT="$(gate_number GB_LIMIT)"; B_STOP="$(gate_number GB_STOP)"; B_BUDGET="$(gate_number GB_BUDGET)"
B_REG=""
# shellcheck source=/dev/null
. "$DIR/lib/settings-file.sh" 2>/dev/null && B_REG="$(hook_settings_file "$DIR/..")"
if command -v jq >/dev/null 2>&1 && [ -n "$B_REG" ]; then
  b_declared="$(jq -r '[.hooks[][].hooks[]? | select((.command // "") | endswith("/review-before-pr-gate.sh")) | (.timeout // "none") | tostring] | unique | join(" ")' "$B_REG" 2>/dev/null)"
  check_eq "B3 the limit the gate says is the one its registration gives it" "$b_declared" "$B_LIMIT"
else
  echo "SUITE-PART-UNMEASURED the gate's limit against its registration: jq is not on PATH, or no settings.hooks.json or settings.json is in $DIR/.. to read"
fi
case "$B_LIMIT:$B_STOP:$B_BUDGET" in
  *[!0-9:]*|:*|*::*|*:) bad "B3 the gate states its limit, its stop and the time it gives its waits as whole seconds (got '$B_LIMIT', '$B_STOP', '$B_BUDGET')" ;;
  *) [ "$B_BUDGET" -lt "$B_STOP" ] && [ "$B_STOP" -lt "$B_LIMIT" ] && ok \
       || bad "B3 the time for waits ($B_BUDGET) ends before the stop ($B_STOP), and the stop before the registered limit ($B_LIMIT)" ;;
esac

# The library that keeps the time, gone: an opening is refused naming it, never run unbounded.
NO_BUDGET="$WORKDIR/hooks-no-budget"; mkdir -p "$NO_BUDGET"
cp "$GATE" "$NO_BUDGET/"; cp -RL "$DIR/lib" "$NO_BUDGET/lib"; rm -f "$NO_BUDGET/lib/gate-budget.sh"
reset_state; new_tx
GATE_WHOLE="$GATE"; GATE="$NO_BUDGET/review-before-pr-gate.sh"
fire "$REPO" "$CREATE"
GATE="$GATE_WHOLE"
check_eq "B4 the gate with lib/gate-budget.sh gone refuses an opening" "2" "$rc"
check "B4 naming the library" "RECORD NOT READ: lib/gate-budget.sh is missing" "$err"
check_eq "B4 and starts no review it could not judge in time" "0" "$(calls)"

# B5. A run stopped while it writes the ledger line of a refusal it has already made: that refusal
# is the one answer, and the stop adds neither a second refusal nor a second ledger line. The
# ledger is a pipe nobody reads, so the write holds, and the stop is asked for the moment the
# bound on that write starts (the sleep it is timed by, stood in for on this one call's PATH).
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
rm -f "$LEDGER" "$LEDGER.1"; mkdir -p "$AI_REVIEW_STATE_DIR"; fifo_gate_make --unheld "$LEDGER"
calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$CREATE"
payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
B5_BIN="$WORKDIR/b5-bin"; mkdir -p "$B5_BIN"; rm -f "$WORKDIR/b5-napping"
cat > "$B5_BIN/sleep" <<EOS
#!/usr/bin/env bash
: > "$WORKDIR/b5-napping"
exec /bin/sleep "\$@"
EOS
chmod +x "$B5_BIN/sleep"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
PATH="$B5_BIN:$PATH" HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/b5-napping" bash "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR" &
b5pid=$!
hang_wait '! kill -0 "$b5pid" 2>/dev/null'; b5_ended=$?
[ "$b5_ended" -eq 0 ] || kill -9 "$b5pid" 2>/dev/null
wait "$b5pid" 2>/dev/null; rc=$?
# What is still held at the pipe is read out and counted: a reader opens it, and one empty line
# said from here once that reader is there closes it again when every writer left has written. The
# line goes in through an open that never waits (lib/fifo-gate.sh), tried until the reader is at the
# pipe or has already ended on what the writers left, and the reader is waited for with a limit.
cat "$LEDGER" > "$WORKDIR/b5-ledger" 2>/dev/null &
b5cat=$!
hang_wait '! kill -0 "$b5cat" 2>/dev/null || fifo_gate_say "$LEDGER" "B5 closing the ledger pipe" "" 2>/dev/null'
fifo_gate_reap "$b5cat" "B5 reading out what was left at the ledger pipe" || bad "B5 what was left at the ledger pipe was read out, and its reader ended"
rm -f "$LEDGER"
check_eq "B5 a gate stopped in the ledger write of its own refusal ends at the stop" "0" "$b5_ended"
check_eq "B5 as the refusal it was" "2" "$rc"
check_eq "B5 in the run's own words" "Refusing to open the pull request for feat/sync: its review is not done." "$(head -n 1 "$ERR")"
check_eq "B5 which is the only refusal said" "1" "$(grep -c "Refusing" "$ERR")"
check_not "B5 with no word of a record not read" "RECORD NOT READ" "$(cat "$ERR")"
check_not "B5 nor of a stop" "stopped itself" "$(cat "$ERR")"
check_eq "B5 and nothing after the refusal's last line" "$WHY_LINE" "$(tail -n 1 "$ERR")"
b5_lines="$(grep -c . "$WORKDIR/b5-ledger")"
[ "${b5_lines:-0}" -le 1 ] && ok || bad "B5 at most one ledger line for the one opening (the pipe held $b5_lines)"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1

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

echo "a pull request opens as a draft where the repository's drafts wait for their turn (claude-config#5605)"
gh_calls(){ grep '^api ' "$FAKE_LOG/gh-calls" 2>/dev/null; }
SWITCH_READ="api repos/acme/widget/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw"
ON='{"enabled": true}'
DRAFT_CREATE='gh pr create --draft --title "Sync fix" --body-file body.md'
G branch -q sync/mac-1a2b feat/sync 2>/dev/null

reset_state; new_tx; clean_review
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$CREATE"
check_eq "#5605 D1 an opening with no --draft where the switch is on is refused" "2" "$rc"
check "#5605 D1 it says the opening is what was refused" "Refusing to open the pull request for feat/sync" "$err"
check "#5605 D1 it names the case" "OPENS READY: " "$err"
check "#5605 D1 it names the repository and its switch" "acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) is on" "$err"
check "#5605 D1 it says to add --draft" "Run this gh pr create again with --draft added" "$err"
check "#5605 D1 it says the merge helper marks it ready at its turn" "lib/merge-when-ready.sh marks the pull request ready for review at its turn to merge" "$err"
check_not "#5605 D1 and it is not called a record that was not read" "NOT READ" "$err"
check_eq "#5605 D1 the switch was asked for once, through the one reader" "$SWITCH_READ" "$(gh_calls)"
check_eq "#5605 D1 the refusal left its line in the ledger, under its own case" "OPENS READY	acme/widget	feat/sync	$HEAD_SHA" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D2 the same opening with --draft goes through where the switch is on" "0|" "$rc|$out$err"
check_eq "#5605 D2 and a draft asks GitHub nothing" "" "$(gh_calls)"

for c in 'gh pr create --draft=false --title T --body B' 'gh pr create -d=false --title T --body B' \
         'gh pr create --draft --draft=false --title T --body B' 'gh pr create -d --draft=0 --title T --body B' \
         'gh pr create --draft=maybe --title T --body B' 'gh pr create --title --draft --body B' \
         'gh pr create -t -d -b B' 'gh pr create -fd=false' 'gh pr create --fill -- --draft' \
         'gh pr new --title T --body B' 'rtk gh pr create --fill' 'GH pr create --fill' \
         'gh pr create --fill --web' 'cd . && gh pr create --fill' "bash -c 'gh pr create --fill'"; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D3 an opening gh does not read as a draft is refused where the switch is on: $c" "2" "$rc"
  check "#5605 D3 as one that opens ready: $c" "OPENS READY: " "$err"
done

for c in 'gh pr create -d --title T --body B' 'gh pr create --draft=true --title T --body B' 'gh pr create -fd' \
         'gh pr create --draft=false --draft --fill' 'gh pr create -d=false -d --fill' 'gh pr create -dH feat/sync --fill' \
         'gh pr new --draft --fill' 'rtk gh pr create --fill --draft' 'GH pr create --draft --fill' \
         'gh --draft pr create --fill' "bash -c 'gh pr create --draft --fill'"; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D4 an opening gh reads as a draft goes through where the switch is on: $c" "0|" "$rc|$out$err"
done

# shellcheck disable=SC2016
for c in 'gh pr create --draft $EXTRA --title T --body B' 'gh pr create "$@" --draft' 'gh pr create --draft `cat flags`' \
         'gh pr create --draft --$NAME x' 'gh pr create -d$REST'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D5 a --draft beside a word the shell expands where gh reads a flag is refused where the switch is on: $c" "2" "$rc"
  check "#5605 D5 as one whose --draft cannot be read as gh will get it: $c" "OPENS READY: whether this gh pr create opens a draft cannot be read" "$err"
done
# shellcheck disable=SC2016
for c in 'gh pr create --draft --title "Sync $KIND" --body "$(cat body.md)"' 'gh pr create --draft --title=$T --body-file body.md' \
         'gh pr create -d -t "$T" -b"$B"' $'gh pr create --draft --title T --body "$(cat <<\'EOF\'\nThe body, with $HOME and `ticks`.\nEOF\n)"'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D5 a word the shell expands as a flag's own value leaves --draft read: $c" "0|" "$rc|$out$err"
done

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH='{"enabled": false}' fire "$REPO" "$CREATE"
check_eq "#5605 D6 where the switch is off an opening with no --draft goes through as before, in silence" "0|" "$rc|$out$err"
check_eq "#5605 D6 on the one read of the switch" "$SWITCH_READ" "$(gh_calls)"
FAKE_GH_SWITCH='{"enabled": false}' fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D6 and so does one with --draft" "0|" "$rc|$out$err"

rm -f "$FAKE_LOG/gh-calls"
fire "$REPO" "$CREATE"
check_eq "#5605 D7 in a repository with no switch an opening with no --draft goes through as before, in silence" "0|" "$rc|$out$err"
check_eq "#5605 D7 once the repository itself answered, so a missing file is not a repository unseen" \
  "$SWITCH_READ"$'\n'"api repos/acme/widget --silent" "$(gh_calls)"
lines_before="$(ledger_lines)"
fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D7 and one with --draft goes through there too" "0|" "$rc|$out$err"
check_eq "#5605 D7 neither wrote a line to the ledger" "$lines_before" "$(ledger_lines)"

FAKE_GH_SWITCH='{}' fire "$REPO" "$CREATE"
check_eq "#5605 D8 a switch that says neither on nor off refuses an opening with no --draft" "2" "$rc"
check "#5605 D8 it names the case" "SWITCH NOT READ: " "$err"
check "#5605 D8 it says what is wrong with the file" "says neither on nor off: the file has no enabled set to true or false" "$err"
check "#5605 D8 it says what to do next" "Run this gh pr create again with --draft added, and tell Dan" "$err"
check_not "#5605 D8 and it is not called an opening where the switch is on" "OPENS READY" "$err"
check_eq "#5605 D8 the refusal left its line in the ledger, under its own case" "SWITCH NOT READ	acme/widget	feat/sync	$HEAD_SHA" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"
FAKE_GH_SWITCH='' fire "$REPO" "$CREATE"
check_eq "#5605 D8 an empty switch refuses too" "2" "$rc"
check "#5605 D8 saying the file is empty" "SWITCH NOT READ: acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) says neither on nor off: the file is empty" "$err"
FAKE_GH_SWITCH='{}' fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D8 and the opening with --draft goes through" "0|" "$rc|$out$err"

FAKE_GH_SWITCH="$ON" FAKE_GH_SWITCH_FAIL='error connecting to api.github.com' fire "$REPO" "$CREATE"
check_eq "#5605 D9 a switch that could not be read refuses an opening with no --draft" "2" "$rc"
check "#5605 D9 it names the case and says it could not read it" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read" "$err"
check "#5605 D9 with gh's own words" "error connecting to api.github.com" "$err"
check "#5605 D9 it says what to do next" "Run this gh pr create again as it is" "$err"
check_not "#5605 D9 and it is not read as off" "OPENS READY" "$err"

FAKE_GH_SWITCH="$ON" FAKE_GH_REPO_HIDDEN=1 fire "$REPO" "$CREATE"
check_eq "#5605 D10 a repository no account here can see is never read as one with no switch" "2" "$rc"
check "#5605 D10 it is a switch that could not be read" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts" "$err"
check "#5605 D10 saying no account could read the repository" "no account gh is logged in as here could read acme/widget" "$err"

NODUT="$WORKDIR/hooks-nodut"; mkdir -p "$NODUT"
cp "$GATE" "$NODUT/"; cp -RL "$DIR/lib" "$NODUT/lib"; rm -f "$NODUT/lib/drafts_until_turn.py"
GATE_WHOLE="$GATE"; GATE="$NODUT/review-before-pr-gate.sh"
fire "$REPO" "$CREATE"
check_eq "#5605 D11 with lib/drafts_until_turn.py missing an opening with no --draft is refused, not passed unread" "2" "$rc"
check "#5605 D11 naming the case and the file" "SWITCH NOT READ: $NODUT/lib/drafts_until_turn.py is missing" "$err"
check "#5605 D11 and the reinstall" "Reinstall the hooks with claude-sync pull" "$err"
GATE="$GATE_WHOLE"

for c in 'claude-sync push' '~/claude-config-sync/claude-sync push' 'bash ~/claude-config-sync/claude-sync pull'; do
  rm -f "$FAKE_LOG/gh-calls"
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D12 the sync's own command opens nothing this gate reads, so it passes where the switch is on: $c" "0|" "$rc|$out$err"
  check_eq "#5605 D12 with nothing asked of GitHub: $c" "" "$(gh_calls)"
done
FAKE_GH_SWITCH="$ON" fire "$REPO" 'gh pr create --repo acme/widget --base main --head sync/mac-1a2b --title "sync from mac" --body "Sent by claude-sync from mac. It merges itself with a merge commit, keeping each sync commit, once the suite check passes."'
check_eq "#5605 D12 a session's gh pr create written as the sync writes its own is refused where the switch is on" "2" "$rc"
check "#5605 D12 as one that opens ready, on the branch it names" "Refusing to open the pull request for sync/mac-1a2b: it would open ready for review" "$err"

reset_state; new_tx
FAKE_GH_SWITCH="$ON" fire "$REPO" "$CREATE"
check_eq "#5605 D13 an opening with no --draft and no review of its head is refused where the switch is on" "2" "$rc"
check "#5605 D13 for the draft first" "OPENS READY: " "$err"
check_not "#5605 D13 before any review is named" "STILL RUNNING" "$err"
check_eq "#5605 D13 and no review was started for a head whose opening will be run again" "0" "$(calls)"
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D13 the opening with --draft is then judged by its reviews as any opening is" "2" "$rc"
check "#5605 D13 and held for the lessons review" "STILL RUNNING: the lessons review" "$err"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review the D13 case started never finished"

reset_state; new_tx; clean_review
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$ELSEWHERE" "gh pr create --repo acme/widget --head feat/sync --base main --title T --body B"
check_eq "#5605 D14 an opening by --repo and --head from another folder is refused where that repository's switch is on" "2" "$rc"
check "#5605 D14 naming the branch and the repository" "Refusing to open the pull request for feat/sync: it would open ready for review, and acme/widget opens its pull requests as drafts" "$err"
check_eq "#5605 D14 the switch asked for is the named repository's" "$SWITCH_READ" "$(gh_calls)"

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" 'gh pr create --help'
check_eq "#5605 D15 a gh pr create that only prints passes where the switch is on, with nothing asked" "0||" "$rc|$out$err|$(gh_calls)"

NOSLUG="$WORKDIR/noslug"
git init -q "$NOSLUG"
NS(){ git -C "$NOSLUG" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
NS symbolic-ref HEAD refs/heads/main
: > "$NOSLUG/a"
NS add a
NS commit -q -m seed
NS remote add origin "$WORKDIR/noslug-origin.git"
NS checkout -q -b feat/noslug
rm -f "$FAKE_LOG/gh-calls"
fire "$NOSLUG" "$CREATE"
check_eq "#5605 D16 an opening with no --draft in a repository origin's address does not name is refused" "2" "$rc"
check "#5605 D16 as a switch that could not be read, saying what could not" "SWITCH NOT READ: the repository this pull request opens in could not be read as <owner>/<name> from origin's address in " "$err"
check "#5605 D16 and how to name it" "with --repo <owner>/<name>" "$err"
check_eq "#5605 D16 with nothing asked of GitHub" "" "$(gh_calls)"
fire "$NOSLUG" "gh pr create --repo ghe.example.com/acme/widget --title t --body b"
check_eq "#5605 D16 and one whose --repo is no <owner>/<name> is refused there too" "2" "$rc"
check "#5605 D16 naming the --repo it could not read" "SWITCH NOT READ: the repository this pull request opens in could not be read as <owner>/<name> from the command's --repo (ghe.example.com/acme/widget)" "$err"
check_eq "#5605 D16 again with nothing asked of GitHub" "" "$(gh_calls)"

for c in 'gh pr create --web --title T --body B' 'gh pr create -w --fill' 'gh pr create -fw' 'gh pr create --web=true --fill'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D17 an opening in the browser with no --draft is refused where the switch is on: $c" "2" "$rc"
  check "#5605 D17 as one that opens ready: $c" "OPENS READY: " "$err"
  check "#5605 D17 its next step is one gh accepts: $c" "Run this gh pr create again without --web and with --draft added (gh refuses --draft together with --web), then show its page with gh pr view --web." "$err"
  check_not "#5605 D17 and never --draft beside --web, which gh refuses: $c" "Run this gh pr create again with --draft added" "$err"
done
FAKE_GH_SWITCH='{}' fire "$REPO" 'gh pr create --web --fill'
check "#5605 D17 a broken switch gives an opening in the browser the same way on" "SWITCH NOT READ: " "$err"
check "#5605 D17 without --web" "Run this gh pr create again without --web and with --draft added (gh refuses --draft together with --web), then show its page with gh pr view --web" "$err"
for c in 'gh pr create --web=false --fill' 'gh pr create --title --web --body B' 'gh pr create --fill -- --web'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check "#5605 D17 an opening gh does not read as one in the browser keeps the plain step: $c" "Run this gh pr create again with --draft added." "$err"
done

rm -f "$FAKE_LOG/gh-calls"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 FAKE_GH_SWITCH_HANG=50 fire "$REPO" "$CREATE"
check_eq "#5605 D18 with none of the gate's time left the opening is refused" "2" "$rc"
check "#5605 D18 as a switch that could not be read, in the reader's words" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read: no time was left of the 0 seconds it was given to ask gh" "$err"
check_eq "#5605 D18 with GitHub asked nothing" "" "$(gh_calls)"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=4 FAKE_GH_SWITCH_HANG=50 fire "$REPO" "$CREATE"
check_eq "#5605 D18 a gh that hangs on the switch is refused inside the gate's time" "2" "$rc"
check "#5605 D18 as a switch that could not be read" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read: " "$err"
check_not "#5605 D18 and not as the gate's own stop" "RECORD NOT READ" "$err"
check_eq "#5605 D18 under its own case in the ledger" "SWITCH NOT READ	acme/widget	feat/sync	$HEAD_SHA" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"

# shellcheck disable=SC2016
UNREAD_DRAFT='gh pr create --draft $EXTRA --fill'
FAKE_GH_SWITCH='{}' fire "$REPO" "$UNREAD_DRAFT"
check_eq "#5605 D19 a --draft beside a word that can undo it is refused where the switch is broken" "2" "$rc"
check "#5605 D19 as a switch that could not be read" "SWITCH NOT READ: acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) says neither on nor off" "$err"
# shellcheck disable=SC2016
check "#5605 D19 it says why the --draft it holds is not read" 'Whether this gh pr create opens a draft cannot be read as gh will get it: the word $EXTRA is expanded by the shell before gh sees it' "$err"
check "#5605 D19 its next step fits a command that already has --draft" "Run this gh pr create again with --draft and every other flag written out as words of their own, and tell Dan" "$err"
check_not "#5605 D19 it is not told to add the --draft it has" "with --draft added" "$err"
check_not "#5605 D19 nor that it opens no draft" "opens no draft" "$err"
FAKE_GH_SWITCH="$ON" FAKE_GH_SWITCH_FAIL='error connecting to api.github.com' fire "$REPO" "$UNREAD_DRAFT"
check_eq "#5605 D19 and where the switch could not be read" "2" "$rc"
check "#5605 D19 the step for a refusal that comes back fits it too" "If this refusal comes back, run it with --draft and every other flag written out as words of their own, and tell Dan" "$err"
check_not "#5605 D19 again not told to add the --draft it has" "with --draft added" "$err"
# shellcheck disable=SC2016
FAKE_GH_SWITCH='{}' fire "$REPO" 'gh pr create --web --draft $EXTRA --fill'
check "#5605 D19 with --web beside it the step drops --web as well" "Run this gh pr create again without --web and with --draft and every other flag written out as words of their own (gh refuses --draft together with --web), then show its page with gh pr view --web" "$err"
FAKE_GH_SWITCH='{}' fire "$REPO" "$CREATE"
check "#5605 D19 an opening with no --draft keeps its own sentence" "This gh pr create opens no draft as gh reads its words, so it would open the pull request ready for review" "$err"
check "#5605 D19 and its own step" "Run this gh pr create again with --draft added, and tell Dan" "$err"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
