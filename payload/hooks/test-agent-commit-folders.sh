#!/usr/bin/env bash
# Tests for lib/agent-commit-folders.py: the folders an agent's own commit commands ran in, read
# from its own transcript (claude-config#5338).
#
# builder-handback-check.sh judges a tree only when this reading names exactly one, so every case
# here is one way the reading could name a tree the agent did not commit in, or read as complete
# when it was not. Each transcript is built here, in the shape Claude Code writes: one JSON record
# to a line, an assistant record holding the tool call with the agent's id and working directory
# on it, a user record holding the result.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
READER="$DIR/lib/agent-commit-folders.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

# mk <file>: a transcript from the rows on standard input, one JSON object each:
#   {"use": id, "cmd": text, "cwd": folder or null, "agent": id}   a Bash call
#   {"result": id, "error": bool, "text": text, "agent": id}       its result
#   {"blob": text}                                                 a request record repeating a call
#   {"raw": text}                                                  a line written as it is
cat > "$WORK/mk.py" <<'PY'
import json, sys
with open(sys.argv[1], "w") as f:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        r = json.loads(line)
        if "raw" in r:
            f.write(r["raw"] + "\n")
        elif "blob" in r:
            f.write(json.dumps({"type": "api-request-blob", "agentId": r.get("agent", "a1"), "params": {"messages": [
                {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_blob", "name": "Bash",
                                                   "input": {"command": r["blob"]}}]}]}}, separators=(",", ":")) + "\n")
        elif "use" in r:
            rec = {"type": "assistant", "agentId": r.get("agent", "a1"), "message": {"role": "assistant", "content": [
                {"type": "tool_use", "id": r["use"], "name": r.get("tool", "Bash"), "input": {"command": r["cmd"]}}]}}
            if r.get("cwd") is not None:
                rec["cwd"] = r["cwd"]
            f.write(json.dumps(rec, separators=(",", ":")) + "\n")
        else:
            f.write(json.dumps({"type": "user", "agentId": r.get("agent", "a1"), "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": r["result"], "is_error": bool(r.get("error")),
                 "content": r.get("text", "done")}]}}, separators=(",", ":")) + "\n")
PY
mk() { python3 "$WORK/mk.py" "$1"; }

# reads <description> <transcript> <agent> <the whole answer wanted>
reads() {
  local got rc
  got="$(python3 -I -B "$READER" "$2" "$3" 2>"$WORK/err")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$got" = "$4" ]; then check "$1" ok
  else check "$1" "exit $rc, wanted: $(printf '%s' "$4" | tr '\n\t' '|~') got: $(printf '%s' "$got" | tr '\n\t' '|~') $(head -c 300 "$WORK/err")"; fi
}
# starts <description> <transcript> <agent> <the first word of the answer wanted> [<ERE in its reason>]
starts() {
  local got rc first flat
  got="$(python3 -I -B "$READER" "$2" "$3" 2>"$WORK/err")"; rc=$?
  first="${got%%$'\t'*}"; first="${first%%$'\n'*}"
  flat="$(printf '%s' "$got" | tr '\n\t' '|~')"
  if [ "$rc" -ne 0 ] || [ "$first" != "$4" ]; then
    check "$1" "exit $rc, wanted an answer starting $4, got: ${flat:0:300} $(head -c 300 "$WORK/err")"
  elif [ -n "${5:-}" ] && ! grep -Eq -- "$5" <<< "$got"; then
    check "$1" "wanted /$5/ in the reason: ${flat:0:300}"
  else check "$1" ok; fi
}

echo "where a commit ran"
mk "$WORK/c.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/.claude/worktrees/one commit -F /n/msg.txt", "cwd": "/r"}
{"result": "t1"}
ROWS
reads "a commit with -C names that folder" "$WORK/c.jsonl" a1 $'folders\n/r/.claude/worktrees/one'

mk "$WORK/plain.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git add f && git commit -m x", "cwd": "/r/.claude/worktrees/two"}
{"result": "t1"}
ROWS
reads "a plain commit names the working directory on its record" "$WORK/plain.jsonl" a1 $'folders\n/r/.claude/worktrees/two'

mk "$WORK/cd.jsonl" <<'ROWS'
{"use": "t1", "cmd": "cd /r/.claude/worktrees/three && git commit -m x", "cwd": "/r"}
{"result": "t1"}
ROWS
reads "a commit after cd names the folder it moved to" "$WORK/cd.jsonl" a1 $'folders\n/r/.claude/worktrees/three'

mk "$WORK/rel.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C .claude/worktrees/four commit -m x", "cwd": "/r"}
{"result": "t1"}
ROWS
reads "a relative -C is taken from the working directory" "$WORK/rel.jsonl" a1 $'folders\n/r/.claude/worktrees/four'

mk "$WORK/wrapped.jsonl" <<'ROWS'
{"use": "t1", "cmd": "bash -c 'git -C /r/wt commit -m x'", "cwd": "/r"}
{"result": "t1"}
ROWS
reads "a commit inside bash -c is read" "$WORK/wrapped.jsonl" a1 $'folders\n/r/wt'

mk "$WORK/two.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/wt-a commit -m x", "cwd": "/r"}
{"result": "t1"}
{"use": "t2", "cmd": "git -C /r/wt-b commit -m y", "cwd": "/r"}
{"result": "t2"}
{"use": "t3", "cmd": "git -C /r/wt-a/ commit -m z", "cwd": "/r"}
{"result": "t3"}
ROWS
reads "two folders are both named, each once, in the order first used" "$WORK/two.jsonl" a1 $'folders\n/r/wt-a\n/r/wt-b'

echo "what is not a commit the agent ran"
mk "$WORK/none.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/wt log --grep commit", "cwd": "/r"}
{"result": "t1"}
{"use": "t2", "cmd": "echo git -C /r/other commit", "cwd": "/r"}
{"result": "t2"}
{"use": "t3", "cmd": "git -C /r/wt status", "cwd": "/r"}
{"result": "t3"}
ROWS
reads "a log, an echo and a status name no folder" "$WORK/none.jsonl" a1 'folders'

mk "$WORK/refused.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/refused commit --no-verify -m x", "cwd": "/r"}
{"result": "t1", "error": true, "text": "PreToolUse:Bash hook error: REFUSED (no-verify-gate.sh)"}
{"use": "t2", "cmd": "git -C /r/ran commit -m x", "cwd": "/r"}
{"result": "t2", "error": true, "text": "Exit code 1\nnothing to commit"}
ROWS
reads "a commit a hook refused never ran, and one that ran and failed did" "$WORK/refused.jsonl" a1 $'folders\n/r/ran'

mk "$WORK/blob.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/wt commit -m x", "cwd": "/r"}
{"result": "t1"}
{"blob": "git -C /r/only-in-a-request-record commit -m x"}
ROWS
reads "a request record repeating a call is not a call" "$WORK/blob.jsonl" a1 $'folders\n/r/wt'

mk "$WORK/twice.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/ran commit -m x", "cwd": "/r"}
{"result": "t1"}
{"use": "t1", "cmd": "git -C /r/ran commit -m x", "cwd": "/r"}
{"use": "t2", "cmd": "git -C /r/refused commit --no-verify -m x", "cwd": "/r"}
{"result": "t2", "error": true, "text": "PreToolUse:Bash hook error: REFUSED (no-verify-gate.sh)"}
{"use": "t2", "cmd": "git -C /r/refused commit --no-verify -m x", "cwd": "/r"}
ROWS
reads "a call written again after its result names its folder once, and a refused one still names none" "$WORK/twice.jsonl" a1 $'folders\n/r/ran'

mk "$WORK/monitor.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/wt commit -m x", "cwd": "/r", "tool": "Read"}
{"result": "t1"}
ROWS
reads "a call of another tool whose input holds a commit is not a commit" "$WORK/monitor.jsonl" a1 'folders'

echo "whose transcript it is"
mk "$WORK/mixed.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/mine commit -m x", "cwd": "/r", "agent": "a1"}
{"result": "t1", "agent": "a1"}
{"use": "t2", "cmd": "git -C /r/theirs commit -m x", "cwd": "/r", "agent": "b2"}
{"result": "t2", "agent": "b2"}
ROWS
reads "a record carrying another agent's id is not read" "$WORK/mixed.jsonl" a1 $'folders\n/r/mine'

mk "$WORK/other.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/theirs commit -m x", "cwd": "/r", "agent": "b2"}
{"result": "t1", "agent": "b2"}
ROWS
starts "a transcript with no record of this agent's is not read as an agent that committed nothing" "$WORK/other.jsonl" a1 unread "carries this agent"

printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"git -C /r/parent commit -m x"}}]},"cwd":"/r"}' > "$WORK/parent.jsonl"
starts "a transcript whose records carry no agent id, as the session's own does, is not read" "$WORK/parent.jsonl" a1 unread "carries this agent"

starts "an agent id that is no plain word is not read" "$WORK/c.jsonl" 'a1/../x' unread "agent id"
starts "a transcript that is not there is not read" "$WORK/missing.jsonl" a1 unread "could not be opened"

echo "a folder that cannot be told"
mk "$WORK/var.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C \"$W\" commit -m x", "cwd": "/r"}
{"result": "t1"}
ROWS
starts "a commit whose folder is a variable is not told" "$WORK/var.jsonl" a1 untold 'variable'

mk "$WORK/cdvar.jsonl" <<'ROWS'
{"use": "t1", "cmd": "cd \"$W\" && git commit -m x", "cwd": "/r"}
{"result": "t1"}
ROWS
starts "a commit after cd to a variable is not told" "$WORK/cdvar.jsonl" a1 untold 'variable'

mk "$WORK/nocwd.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git commit -m x", "cwd": null}
{"result": "t1"}
ROWS
starts "a plain commit on a record with no working directory is not told" "$WORK/nocwd.jsonl" a1 untold 'working directory'

mk "$WORK/gitdir.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git --git-dir=/elsewhere/.git --work-tree=/elsewhere commit -m x", "cwd": "/r/wt"}
{"result": "t1"}
ROWS
starts "a commit that names its git directory itself is not told" "$WORK/gitdir.jsonl" a1 untold 'git-dir|work-tree'

mk "$WORK/refusedvar.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C \"$W\" commit -m x", "cwd": "/r"}
{"result": "t1", "error": true, "text": "PreToolUse:Bash hook error: BLOCKED"}
{"use": "t2", "cmd": "git -C /r/wt commit -m x", "cwd": "/r"}
{"result": "t2"}
ROWS
reads "a refused commit whose folder could not be told takes nothing away" "$WORK/refusedvar.jsonl" a1 $'folders\n/r/wt'

echo "a read that is bounded"
{
  printf '%s\n' '{"raw": "this line is not JSON at all, and holds tool_use and commit"}'
  printf '%s\n' '{"use": "t1", "cmd": "git -C /r/wt commit -m x", "cwd": "/r"}'
  printf '%s\n' '{"result": "t1"}'
  printf '%s\n' '{"raw": "{\"type\":\"assistant\",\"agentId\":\"a1\",\"message\":{\"content\":[{\"type\":\"tool_use\""}'
} | mk "$WORK/torn.jsonl"
reads "a line that is not JSON, and a last line cut short, are passed over" "$WORK/torn.jsonl" a1 $'folders\n/r/wt'

mk "$WORK/big.jsonl" <<'ROWS'
{"use": "t1", "cmd": "git -C /r/first commit -m x", "cwd": "/r"}
{"result": "t1"}
{"use": "t2", "cmd": "git -C /r/second commit -m x", "cwd": "/r"}
{"result": "t2"}
ROWS
size="$(wc -c < "$WORK/big.jsonl" | tr -d ' ')"
got="$(AGENT_COMMIT_FOLDERS_MAX_BYTES=$((size - 10)) python3 -I -B "$READER" "$WORK/big.jsonl" a1 2>&1)"
case "$got" in
  unread*larger*) check "a transcript larger than the cap is not read in part" ok ;;
  *) check "a transcript larger than the cap is not read in part" "got: $(printf '%s' "$got" | tr '\n\t' '|~')" ;;
esac
got="$(AGENT_COMMIT_FOLDERS_MAX_BYTES=$size python3 -I -B "$READER" "$WORK/big.jsonl" a1 2>&1)"
[ "$got" = $'folders\n/r/first\n/r/second' ] && check "a transcript exactly at the cap is read whole" ok \
  || check "a transcript exactly at the cap is read whole" "got: $(printf '%s' "$got" | tr '\n\t' '|~')"
got="$(AGENT_COMMIT_FOLDERS_MAX_BYTES=nonsense python3 -I -B "$READER" "$WORK/big.jsonl" a1 2>&1)"
[ "$got" = $'folders\n/r/first\n/r/second' ] && check "a cap that is no number falls back to the default" ok \
  || check "a cap that is no number falls back to the default" "got: $(printf '%s' "$got" | tr '\n\t' '|~')"

# One line far longer than the cap must not be taken into memory whole: the reader asks for no
# more than the cap, so it stops on it as it stops on any transcript past the cap.
python3 - "$WORK/longline.jsonl" <<'PY'
import sys
with open(sys.argv[1], "w") as f:
    f.write('{"type":"api-request-blob","agentId":"a1","pad":"' + "x" * 300000 + '"}\n')
PY
got="$(AGENT_COMMIT_FOLDERS_MAX_BYTES=4096 python3 -I -B "$READER" "$WORK/longline.jsonl" a1 2>&1)"
case "$got" in
  unread*larger*) check "one line longer than the cap stops the read at the cap" ok ;;
  *) check "one line longer than the cap stops the read at the cap" "got: $(printf '%s' "${got:0:200}" | tr '\n\t' '|~')" ;;
esac

python3 -I -B "$READER" > "$WORK/usage.out" 2>&1; rc=$?
[ "$rc" -eq 64 ] && check "called with no transcript it says how it is called and exits 64" ok \
  || check "called with no transcript it says how it is called and exits 64" "exit $rc: $(head -c 200 "$WORK/usage.out")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
