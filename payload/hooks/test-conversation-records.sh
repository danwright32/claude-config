#!/usr/bin/env bash
# Tests for lib/conversation_records.py, the shared filter the skills that count from session
# transcripts tell their agents to count through (claude-config#4835). Claude Code writes api-request-blob records that repeat earlier
# turns, tool calls, tool results and images included, with no timestamp, so a count that does
# not filter on record type counts each repeat again. The filter keeps the user and assistant
# records and nothing else, from the shell (stdin to stdout) and from Python (one function).
#
# The fixture is synthetic and shaped like the records measured in a real transcript on
# 2026-12-11: which types carry message blocks, which carry a timestamp, which repeat.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib"
FILTER="$LIB/conversation_records.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/conversation-records.XXXXXX")" || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$WORK"' EXIT
export PYTHONDONTWRITEBYTECODE=1
pass=0; fail=0
ok(){ if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

# One session: a prompt, a tool call and its result, a pasted image, a second call, each repeated
# by an api-request-blob record the way Claude Code keeps the request it sent. Beside them, the
# other record types a transcript holds, one unreadable line and one line that is JSON but no
# record. Also writes the lines that are conversation records, in order, as the expected output.
python3 -B - "$WORK" <<'PY'
import json, os, sys
work = sys.argv[1]
def at(n):
    return "2026-12-01T10:00:%02d.000Z" % n
prompt = {"role": "user", "content": "count the files"}
call_a = {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_fixture_a", "name": "Bash", "input": {"command": "ls"}}]}
result_a = {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_fixture_a", "content": "a\nb"}]}
image = {"role": "user", "content": [{"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": "iVBORw0KGgo="}}]}
call_b = {"role": "assistant", "content": [{"type": "thinking", "thinking": "next"}, {"type": "tool_use", "id": "toolu_fixture_b", "name": "Read", "input": {"file_path": "/fixture/a"}}]}
result_b = {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_fixture_b", "content": [{"type": "text", "text": "x"}]}]}
def turn(kind, n, message):
    return {"type": kind, "timestamp": at(n), "sessionId": "fixture", "uuid": "u%d" % n, "message": message}
def blob(message):
    return {"type": "api-request-blob", "hash": "h-fixture", "sessionId": "fixture", "message": message}
records = [
    {"type": "permission-mode", "permissionMode": "default", "sessionId": "fixture"},
    turn("user", 1, prompt),
    {"type": "attachment", "timestamp": at(1), "sessionId": "fixture", "attachment": {"type": "fixture"}},
    {"type": "api-request", "timestamp": at(2), "sessionId": "fixture", "id": "req-fixture-1"},
    blob(prompt),
    turn("assistant", 3, call_a),
    turn("user", 4, result_a),
    {"type": "queue-operation", "timestamp": at(4), "sessionId": "fixture", "content": "queued"},
    turn("user", 5, image),
    blob(call_a), blob(result_a), blob(image),
    {"type": "api-request-blob", "hash": "h-system", "sessionId": "fixture", "message": {"role": "system", "content": [{"type": "text", "text": "fixture system"}]}},
    turn("assistant", 6, call_b),
    {"type": "system", "timestamp": at(6), "sessionId": "fixture", "content": "fixture notice"},
    turn("user", 7, result_b),
    blob(call_a), blob(call_b), blob(result_b),
]
lines = [json.dumps(r) for r in records]
lines.insert(9, '{"type": "assistant", "timestamp": "2026-12-01T10:00:0')  # cut short mid write
lines.insert(12, '["no", "record"]')
with open(os.path.join(work, "t.jsonl"), "w") as f:
    f.write("\n".join(lines) + "\n")
with open(os.path.join(work, "want.jsonl"), "w") as f:
    for r in records:
        if r["type"] in ("user", "assistant"):
            f.write(json.dumps(r) + "\n")
PY

# Counts blocks of one type over JSONL on stdin, every record or only the timestamped ones.
count_blocks(){
  python3 -B -c '
import json, sys
kind, only_timed = sys.argv[1], sys.argv[2] == "timed"
n = 0
for line in sys.stdin:
    try:
        r = json.loads(line)
    except ValueError:
        continue
    if not isinstance(r, dict) or (only_timed and not r.get("timestamp")):
        continue
    m = r.get("message")
    c = m.get("content") if isinstance(m, dict) else None
    n += sum(1 for b in c if isinstance(b, dict) and b.get("type") == kind) if isinstance(c, list) else 0
print(n)
' "$1" "$2"
}

ok "the filter exists" '[ -f "$FILTER" ]'

python3 -B "$FILTER" < "$WORK/t.jsonl" > "$WORK/got.jsonl" 2> "$WORK/err.txt"; rc=$?
ok "a transcript with unreadable lines still filters: exit 0" '[ $rc -eq 0 ]'
ok "keeps the user and assistant records, byte for byte and in order, and nothing else" 'cmp -s "$WORK/want.jsonl" "$WORK/got.jsonl"'
ok "the two unreadable lines are counted on stderr" 'grep -q "2 lines" "$WORK/err.txt"'
ok "nothing the filter keeps is an api-request-blob" '! grep -q "api-request-blob" "$WORK/got.jsonl"'

# The fixture repeats calls, results and images, so a count without the filter is higher than the
# timestamped one; through the filter it is the same.
for kind in tool_use tool_result image; do
  raw="$(count_blocks "$kind" all < "$WORK/t.jsonl")"
  timed="$(count_blocks "$kind" timed < "$WORK/t.jsonl")"
  through="$(count_blocks "$kind" all < "$WORK/got.jsonl")"
  ok "control: the fixture repeats $kind blocks ($raw in all, $timed timestamped)" '[ "$raw" -gt "$timed" ]'
  ok "a count of $kind through the filter matches the timestamped records ($through, $timed)" '[ "$through" = "$timed" ]'
done

printf '{"type": "user", "timestamp": "2026-12-01T10:00:00.000Z", "message": {"role": "user", "content": "last"}}' > "$WORK/no-newline.jsonl"
python3 -B "$FILTER" < "$WORK/no-newline.jsonl" > "$WORK/no-newline.out" 2>/dev/null
ok "a last line with no newline is kept and ended with one" '[ "$(wc -l < "$WORK/no-newline.out" | tr -d " ")" = 1 ] && grep -q "\"last\"" "$WORK/no-newline.out"'

# A line nested past the recursion limit makes json.loads raise RecursionError, not ValueError, on
# some Pythons (3.9 does, 3.14 parses it), and it must be counted as unreadable like any other bad
# line. The case runs under the first Python found that raises it; with none, it is unmeasured.
python3 -B -c 'import sys; d = 100000; sys.stdout.write("{\"a\":" * d + "1" + "}" * d + "\n")' > "$WORK/deep.jsonl"
cat "$WORK/no-newline.jsonl" >> "$WORK/deep.jsonl"
DEEP_PY=""
for py in /usr/bin/python3 python3.9 python3.10 python3.11 python3; do
  command -v "$py" >/dev/null 2>&1 || continue
  if "$py" -B -c 'import json, sys
try:
    json.loads(open(sys.argv[1]).readline())
except RecursionError:
    sys.exit(0)
sys.exit(1)' "$WORK/deep.jsonl" 2>/dev/null; then DEEP_PY="$py"; break; fi
done
if [ -z "$DEEP_PY" ]; then
  echo "UNMEASURED: no Python on this Mac raises RecursionError on a deeply nested line, so the deep line cases did not run"
else
"$DEEP_PY" -B "$FILTER" < "$WORK/deep.jsonl" > "$WORK/deep.out" 2> "$WORK/deep.err"; rc=$?
ok "a line nested too deep to parse ($DEEP_PY) is counted as unreadable, and the stream goes on: exit 0" '[ $rc -eq 0 ] && grep -q "1 lines" "$WORK/deep.err" && grep -q "\"last\"" "$WORK/deep.out"'
py_deep="$("$DEEP_PY" -B - "$LIB" "$WORK/deep.jsonl" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from conversation_records import conversation_records
bad = []
with open(sys.argv[2]) as f:
    kept = list(conversation_records(f, bad))
print("kept", len(kept), "bad", len(bad))
PY
)"
ok "Python: a line nested too deep is put in bad and the count goes on" '[[ "$py_deep" == *"kept 1 bad 1"* ]]'
fi

: > "$WORK/empty.jsonl"
python3 -B "$FILTER" < "$WORK/empty.jsonl" > "$WORK/empty.out" 2> "$WORK/empty.err"; rc=$?
ok "an empty transcript gives no output, no warning and exit 0" '[ $rc -eq 0 ] && [ ! -s "$WORK/empty.out" ] && [ ! -s "$WORK/empty.err" ]'

python3 -B "$FILTER" --no-such-option < "$WORK/empty.jsonl" > /dev/null 2> "$WORK/usage.err"; rc=$?
ok "an argument it does not take is refused with exit 2" '[ $rc -eq 2 ] && [ -s "$WORK/usage.err" ]'

# From Python: the same records, parsed, from text or bytes lines, with unreadable lines counted.
py_out="$(python3 -B - "$LIB" "$WORK/t.jsonl" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from conversation_records import conversation_records, is_conversation_record
with open(sys.argv[2]) as f:
    bad = []
    kept = list(conversation_records(f, bad))
with open(sys.argv[2], "rb") as f:
    kept_bytes = list(conversation_records(f))
print("kept", len(kept), "bad", len(bad), "bytes", len(kept_bytes))
print("types", sorted({r["type"] for r in kept}))
print("dicts", all(isinstance(r, dict) for r in kept))
print("blob", is_conversation_record({"type": "api-request-blob", "message": {"role": "user"}}))
print("user", is_conversation_record({"type": "user"}), "assistant", is_conversation_record({"type": "assistant"}))
print("other", is_conversation_record({"type": "attachment"}), is_conversation_record(["user"]), is_conversation_record(None))
PY
)"
ok "Python: keeps the six conversation records from text lines and from bytes lines" '[[ "$py_out" == *"kept 6 bad 2 bytes 6"* ]]'
ok "Python: keeps only user and assistant records, parsed" '[[ "$py_out" == *"types ['"'"'assistant'"'"', '"'"'user'"'"']"* ]] && [[ "$py_out" == *"dicts True"* ]]'
ok "Python: an api-request-blob is no conversation record" '[[ "$py_out" == *"blob False"* ]]'
ok "Python: user and assistant are, anything else is not" '[[ "$py_out" == *"user True assistant True"* ]] && [[ "$py_out" == *"other False False False"* ]]'

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
