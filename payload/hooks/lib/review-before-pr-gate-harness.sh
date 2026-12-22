#!/usr/bin/env bash
#
# review-before-pr-gate-harness.sh: the one world the suites of review-before-pr-gate.sh run the
# gate in (claude-config#5605).
#
# test-review-before-pr-gate.sh held every check of the gate, and ran past run-all-tests.sh's cost
# ceiling of 600 s, half its 1,200 second wall limit (claude-config#3575, L315), in opening checks
# that run every suite at once: 648 s at a load near 30 and 868 s near 100 on the work MacBook on
# 2026-12-22 (#5630), and 673 s with the rows #5605 added, the same day. Its sections are now six
# suites, each a run of them in their order: test-review-before-pr-gate.sh itself (1 and 2, the
# lessons review), -agents and -agents-resumed (3, the declared review agents, cut in two at its
# cases of a reviewer sent a message after its report), -records (4 to 4d, the records it cannot
# read, the session's record, the ledger and its own time), -opening (5 to 8 and the opening
# check) and -drafts (#5605, an opening that would open ready). Each section keeps its number, so
# "section N" names the section of that number in whichever suite holds it. Every one of them runs
# the gate in the same world, so that world is here, once, and no suite holds a copy of it (L613):
# two copies of the fake gh could drift until a case passed in one suite against a GitHub the
# others no longer described.
#
# Sourced, never run, after the suite has armed its own deadline (lib/suite-deadline.sh) and set
# DIR to the hooks folder. It is the opening of test-review-before-pr-gate.sh moved here unchanged,
# but that the four libraries it reads are named from its own folder (below):
# LIB, GATE, AGENTS and PUSH_GATE; WORKDIR, a temporary folder removed when the suite exits; the
# pass and fail counters with ok, bad, check, check_not and check_eq; the fake claude, gh, clock and
# sleep; the repository acme/widget with its bare origin, its branch feat/sync and a second folder
# of it; the transcripts and the payload; fire, the ledger, clean_review and reset_state; and the
# refusal to run when the gate or lib/review-agents.py is not there. Then, last, what one section
# sets and a section in another suite reads, each as it was where it was first set. It is not
# indented, which keeps each heredoc's end marker at the left margin, where bash looks for it.
#
# USE, in a suite:
#
#   DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   . "$DIR/lib/review-before-pr-gate-harness.sh" || { ...refuse to run... }
#   reset_state; new_tx; clean_review
#   fire "$REPO" "$CREATE"
#   check_eq "<what it proves>" "2" "$rc"
#   printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; [ "$fail" -eq 0 ]   # last

# Its own folder by parameter expansion, never dirname (test-lib-self-locate.sh), and never the
# caller's DIR: the Slack drafts gate follows a sourced file only through a path the file itself
# sets, and refused a plain run of a suite whose libraries this file sourced by DIR.
_RBP_LIB="${BASH_SOURCE[0]%/*}"; [ "$_RBP_LIB" != "${BASH_SOURCE[0]}" ] || _RBP_LIB=.
_RBP_LIB="$(cd "${_RBP_LIB:-/}" && pwd)"
LIB="$DIR/lib/pr-review.sh"
. "$_RBP_LIB/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export FAKE_HANG_S="$HANG_S"
# The two pipes here (a ledger whose write never returns) are made by lib/fifo-gate.sh, whose keeper
# ends a wait at them by the same ceiling.
. "$_RBP_LIB/fifo-gate.sh" || { echo "FAIL: lib/fifo-gate.sh could not be read, so this suite's pipes would have no keeper"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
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

KEY="$(bash -c ". '$_RBP_LIB/ai-review-common.sh'; ar_repo_key '$REPO'")"
final_of(){ printf '%s/%s-pr-%s.txt' "$AI_REVIEW_STATE_DIR" "$KEY" "$1"; }
wait_final(){
  local f; f="$(final_of "$1")"
  hang_wait '[ -e "$f" ] || [ ! -e "$f.pending" ]'
  [ -e "$f" ]
}
. "$_RBP_LIB/review-runners-done.sh"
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
    open(path, "a", errors="strict").write(json.dumps(line, separators=(",", ":")) + "\n")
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
    open(path, "a", errors="strict").write(rest[0] + "\n"); sys.exit(0)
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

# --- set in one suite's section and read in another's ---
# Section 3 writes a declared review three ways, and section 4a writes each again.
vague_brief(){ new_tx; tx agent "$TX" toolu_U1 "Look over the sync fix" "Read the rules first." "$@"; tx launched "$TX" toolu_U1; }
running_review(){ new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; }
unread_review(){ running_review; tx queued "$TX" toolu_R1; }
# Section 3 is cut in two at its cases of a reviewer sent a message after its report, and the
# second half reads these of the first: the reader alone, a review reported and shown, and the two
# answers a TaskStop gives that say the agent was not running or was stopped.
# What the reader alone answers for a branch, from the record as it stands: its exit is the answer
# (0 nothing holds, 3 a review holds, 4 the record could not be read).
reads(){ judged="$(python3 "$AGENTS" judge --transcript "$TX" --branch "$1")"; jrc=$?; }
reported_review(){ running_review; tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1; }
NOT_RUNNING='<tool_use_error>Task ag-toolu_R1 is not running (status: completed)</tool_use_error>'
STOPPED_OK="Successfully stopped task: ag-toolu_R1 (Review of the sync fix)"
# The wait for the call is a program that counts its runs and writes nothing, so the record gets
# the call only after every wait, as it does when Claude Code writes it once the hooks have ended.
# Sections 4a and 4d wait through it, and section 5's reader too.
printf '#!/usr/bin/env bash\nprintf w >> "%s"\n' "$WORKDIR/waits-counted" > "$FAKEBIN/count-waits"; chmod +x "$FAKEBIN/count-waits"
