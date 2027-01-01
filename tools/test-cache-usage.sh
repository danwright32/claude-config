#!/usr/bin/env bash
# Tests for tools/cache-usage.py: prompt cache hit rate per main session and per subagent, and each
# subagent's first request cache write (the startup cost of the always loaded rules) against the size
# of those rules (claude-config#1503), and cost by kind of session (claude-config#4408). Every
# fixture line is invented: usage fields, and for #4408 request, shape, blob and prompt records.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../payload/hooks/lib/test_locks_out.sh" || { echo "FAIL: lib/test_locks_out.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
TOOL="$DIR/cache-usage.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
absent(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected NOT to contain: $2"; fi; }

P="$WORK/projects"
mkdir -p "$P/-proj-a/sess1/subagents" "$P/-proj-b/33333333-3333-4333-8333-333333333333/subagents"

# Main session sess1. Request A arrives as TWO lines with one message id (the client writes one line
# per content block, each repeating the usage), so it must count once. Then a malformed line, a
# synthetic message (not a real request), an assistant line with no usage, and request B.
cat > "$P/-proj-a/sess1.jsonl" <<'EOF'
{"type":"user","isSidechain":false,"sessionId":"sess1","timestamp":"2026-10-20T10:00:00Z"}
{"type":"assistant","isSidechain":false,"sessionId":"sess1","entrypoint":"cli","timestamp":"2026-10-20T10:00:01Z","message":{"id":"msg_A","model":"m","usage":{"input_tokens":10,"cache_read_input_tokens":0,"cache_creation_input_tokens":1000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":1000},"output_tokens":1}}}
{"type":"assistant","isSidechain":false,"sessionId":"sess1","entrypoint":"cli","timestamp":"2026-10-20T10:00:02Z","message":{"id":"msg_A","model":"m","usage":{"input_tokens":10,"cache_read_input_tokens":0,"cache_creation_input_tokens":1000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":1000},"output_tokens":7}}}
{"type":"assistant", this line is not json
{"type":"assistant","isSidechain":false,"sessionId":"sess1","timestamp":"2026-10-20T10:00:03Z","message":{"id":"msg_S","model":"<synthetic>","usage":{"input_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","isSidechain":false,"sessionId":"sess1","timestamp":"2026-10-20T10:00:04Z","message":{"id":"msg_N","model":"m"}}
{"type":"system","subtype":"compact_boundary","isSidechain":false,"sessionId":"sess1","timestamp":"2026-10-20T10:00:30Z","compactMetadata":{"trigger":"auto","preTokens":1010,"postTokens":10}}
{"type":"assistant","isSidechain":false,"sessionId":"sess1","entrypoint":"cli","timestamp":"2026-10-20T10:01:00Z","message":{"id":"msg_B","model":"m","usage":{"input_tokens":5,"cache_read_input_tokens":1000,"cache_creation_input_tokens":200,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":200},"output_tokens":3}}}
EOF

# Subagent x1 of sess1: two requests, a five minute cache, first write 2000.
cat > "$P/-proj-a/sess1/subagents/agent-x1.jsonl" <<'EOF'
{"type":"user","isSidechain":true,"agentId":"x1","sessionId":"sess1","timestamp":"2026-10-20T10:02:00Z"}
{"type":"assistant","isSidechain":true,"agentId":"x1","sessionId":"sess1","timestamp":"2026-10-20T10:02:01Z","message":{"id":"msg_X1a","model":"m","usage":{"input_tokens":3,"cache_read_input_tokens":500,"cache_creation_input_tokens":2000,"cache_creation":{"ephemeral_5m_input_tokens":2000,"ephemeral_1h_input_tokens":0},"output_tokens":4}}}
{"type":"assistant","isSidechain":true,"agentId":"x1","sessionId":"sess1","timestamp":"2026-10-20T10:02:30Z","message":{"id":"msg_X1b","model":"m","usage":{"input_tokens":2,"cache_read_input_tokens":2500,"cache_creation_input_tokens":100,"cache_creation":{"ephemeral_5m_input_tokens":100,"ephemeral_1h_input_tokens":0},"output_tokens":4}}}
EOF
printf '{"agentType":"general-purpose","description":"invented"}\n' > "$P/-proj-a/sess1/subagents/agent-x1.meta.json"

# Main session sess2: assistant lines but not one usage field. Unmeasured, never zero.
cat > "$P/-proj-a/sess2.jsonl" <<'EOF'
{"type":"assistant","isSidechain":false,"sessionId":"sess2","timestamp":"2026-10-21T09:00:00Z","message":{"id":"msg_Q","model":"m"}}
EOF

# Main session old: every request before the window.
cat > "$P/-proj-a/old.jsonl" <<'EOF'
{"type":"assistant","isSidechain":false,"sessionId":"old","timestamp":"2026-10-01T09:00:00Z","message":{"id":"msg_O","model":"m","usage":{"input_tokens":99999,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":1}}}
EOF

# Subagent x2 in another project: one request, first write 4000 on the one hour cache. No meta file.
cat > "$P/-proj-b/33333333-3333-4333-8333-333333333333/subagents/agent-x2.jsonl" <<'EOF'
{"type":"assistant","isSidechain":true,"agentId":"x2","sessionId":"33333333-3333-4333-8333-333333333333","timestamp":"2026-10-22T08:00:00Z","message":{"id":"msg_X2","model":"m","usage":{"input_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":4000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":4000},"output_tokens":2}}}
EOF

# The always loaded rules: a CLAUDE.md importing one file that exists and one that does not.
R="$WORK/rules"; mkdir -p "$R"
printf '# r\n@A.md\n@missing.md\n' > "$R/CLAUDE.md"
python3 -c 'import sys; open(sys.argv[1],"w").write("x"*400)' "$R/A.md"

run(){ python3 "$TOOL" --root "$P" --rules "$R/CLAUDE.md" --now 2026-10-23T00:00:00Z --days 7 "$@" 2>&1; }
out="$(run)"; rc=$?
[ "$rc" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: exit $rc"; echo "${out:0:2000}"; }

check "the window is stated" $'WINDOW\tsince=2026-10-16T00:00:00Z\tuntil=2026-10-23T00:00:00Z' "$out"
check "#5949 how far back each kind of record reaches is stated with the result" "; the oldest record was last written " "$(grep 'agent records: ' <<< "$out")"
absent "#5949 with no workflow agents, none are said to be left out" "workflow_agents_left_out" "$out"
mkdir -p "$P/-proj-a/sess1/subagents/workflows/run1"
printf '{}\n' > "$P/-proj-a/sess1/subagents/workflows/run1/agent-w1.jsonl"
check "#5949 a workflow's agents, which this does not measure, are said to be left out" $'\tworkflow_agents_left_out=1' "$(run | grep '^WINDOW')"
rm -rf "$P/-proj-a/sess1/subagents/workflows"
check "a main session row counts a split message once and skips the synthetic one" \
  $'SESSION\tmain\tsess1\t-proj-a\tentrypoint=cli\trequests=2\tinput=15\tcache_read=1000\tcache_write=1200\thit_rate=45.1%\tfirst_write=1000\tfirst_read=0' "$out"
check "an assistant line with no usage is counted on its row" $'lines_without_usage=1' "$out"
check "a subagent row carries its parent and type, and its first write" \
  $'SESSION\tsubagent\tx1\tparent=sess1\ttype=general-purpose\trequests=2\tinput=5\tcache_read=3000\tcache_write=2100\thit_rate=58.8%\tfirst_write=2000\tfirst_read=500' "$out"
check "a subagent with no meta file says its type is unknown" $'SESSION\tsubagent\tx2\tparent=33333333-3333-4333-8333-333333333333\ttype=unknown\trequests=1' "$out"
check "a transcript with no usage is unmeasured" $'UNMEASURED\tmain\tsess2\t-proj-a' "$out"
absent "an unmeasured transcript has no zero row" $'SESSION\tmain\tsess2' "$out"
absent "requests before the window are left out" "99999" "$out"
check "main sessions are summarised apart from the unmeasured one" \
  $'SUMMARY\tmain\ttranscripts=1\tunmeasured=1\trequests=2\tinput=15\tcache_read=1000\tcache_write=1200\twrite_5m=0\twrite_1h=1200\thit_rate=45.1%' "$out"
check "main sessions are also split by entrypoint, interactive apart from headless" \
  $'SUMMARY\tmain\tentrypoint=cli\ttranscripts=1\trequests=2\tinput=15\tcache_read=1000\tcache_write=1200\twrite_5m=0\twrite_1h=1200\thit_rate=45.1%' "$out"
check "subagents are summarised separately" \
  $'SUMMARY\tsubagent\ttranscripts=2\tunmeasured=0\trequests=3\tinput=6\tcache_read=3000\tcache_write=6100\twrite_5m=2100\twrite_1h=4000\thit_rate=32.9%' "$out"
check "the subagent startup cost is a median and a total over the starts" \
  $'STARTUP\tsubagent\tstarts=2\tmedian_first_write=3000\ttotal_first_write=6000' "$out"
check "the rules are measured now, file by file" $'RULES\tfile\t'"$R/A.md"$'\tchars=400' "$out"
check "a missing import is named, not counted as empty" $'RULES\tmissing\t'"$R/missing.md" "$out"
check "the rules total is stated with its estimate method" $'RULES\ttotal\tfiles=2\tchars=422\tapprox_tokens=105' "$out"
check "the startup median is set against the rules" $'median_vs_rules=28.6x' "$out"
check "malformed lines are counted" $'MALFORMED\tlines=1' "$out"
check "the report ends" "END" "$out"

# The context line and the long session nudge (claude-config#1960, #1940) are re-measured here, at
# the defaults the hook uses, read from hooks/lib/context_size.py rather than written twice (L83).
check "the context line defaults to the hook's" $'CONTEXT\tmain\tline=330000\ttranscripts_over=0\trequests_over=0' "$out"
check "the compaction nudge defaults to the hook's" $'COMPACTIONS\tmain\tnudge_at=5\ttranscripts=1\tat_or_over=0' "$out"
out="$(run --context-line 50 --compactions 1)"
# The line is judged on the work above each stretch's floor, the hook's own predicate (#2283).
# Requests: main A 1,010 (its session's floor) and B 1,205 (the floor after its compaction), so no
# work at all; subagents 2,503 then 2,602 (99 above its floor of 2,503), and 4,001 (its floor).
check "requests whose work passes the line and their share of requests and tokens, main" \
  $'CONTEXT\tmain\tline=50\ttranscripts_over=0\trequests_over=0\tshare_of_requests=0.0%\tshare_of_tokens=0.0%\twhole_context_requests_over=2' "$out"
check "and subagents" \
  $'CONTEXT\tsubagent\tline=50\ttranscripts_over=1\trequests_over=1\tshare_of_requests=33.3%\tshare_of_tokens=28.6%\twhole_context_requests_over=3' "$out"
check "main sessions compacted at least the nudge count, and the tokens they read" \
  $'COMPACTIONS\tmain\tnudge_at=1\ttranscripts=1\tat_or_over=1\tshare_of_tokens=100.0%\tmax=1' "$out"

out="$(run --summary)"
absent "summary mode prints no per transcript rows" $'SESSION\t' "$out"
check "summary mode still prints the summaries" $'SUMMARY\tsubagent' "$out"

out="$(python3 "$TOOL" --root "$WORK/none" --rules "$R/CLAUDE.md" --now 2026-10-23T00:00:00Z --days 7 2>&1)"; rc=$?
check "a missing transcripts root is refused" "NO TRANSCRIPTS ROOT" "$out"
[ "$rc" -ne 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: a missing root must not exit 0"; }

out="$(python3 "$TOOL" --root "$P" --rules "$R/CLAUDE.md" --now 2026-10-01T00:00:00Z --days 1 2>&1)"; rc=$?
check "a window holding no requests is refused, not reported as zero" "NO REQUESTS IN WINDOW" "$out"
[ "$rc" -ne 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: an empty window must not exit 0"; }

# A timestamp written without an offset is read as UTC rather than crashing the comparison, and a
# request with no usable timestamp is counted as untimed rather than silently dropped.
Q="$WORK/projects-q"; mkdir -p "$Q/-proj-c"
cat > "$Q/-proj-c/sess4.jsonl" <<'EOF'
{"type":"assistant","isSidechain":false,"sessionId":"sess4","timestamp":"2026-10-20T10:00:00","message":{"id":"msg_T1","model":"m","usage":{"input_tokens":4,"cache_read_input_tokens":6,"cache_creation_input_tokens":0,"output_tokens":1}}}
{"type":"assistant","isSidechain":false,"sessionId":"sess4","message":{"id":"msg_T2","model":"m","usage":{"input_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":1}}}
EOF
out="$(python3 "$TOOL" --root "$Q" --rules "$R/CLAUDE.md" --now 2026-10-23T00:00:00Z --days 7 2>&1)"; rc=$?
check "a timestamp without an offset is read as UTC" $'SESSION\tmain\tsess4\t-proj-c\tentrypoint=unknown\trequests=1\tinput=4\tcache_read=6' "$out"
check "a request with no timestamp is counted as untimed" $'untimed_requests=1' "$out"
[ "$rc" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: naive timestamp run exit $rc"; }

# The floor each stretch is measured from (claude-config#2283): a session's first request, and its
# first after each compaction, judged at the default line of 330,000 of work (Dan, 2026-11-05).
# Main fl1 starts at 100,000 and reaches 450,000 (350,000 of work), is compacted, starts again at
# 150,000, passes 400,000 (250,000 of work, under the line) and reaches 500,000 (350,000 of work)
# at its third request. Subagent fa1 starts at 130,000 and reaches 400,000, only 270,000 of work,
# so it never crosses, though its whole context does.
F="$WORK/projects-f"; mkdir -p "$F/-proj-f/fl1/subagents"
req(){ # req <kind> <id> <minute> <context>: one invented request whose input totals <context>
  local side=false; [ "$1" = sub ] && side=true
  printf '{"type":"assistant","isSidechain":%s,"sessionId":"fl1","timestamp":"2026-10-20T10:%02d:00Z","message":{"id":"%s","model":"m","usage":{"input_tokens":0,"cache_read_input_tokens":%d,"cache_creation_input_tokens":0,"output_tokens":1}}}\n' "$side" "$3" "$2" "$4"
}
{
  req main m1 1 100000; req main m2 2 300000; req main m3 3 450000
  printf '{"type":"system","subtype":"compact_boundary","isSidechain":false,"sessionId":"fl1","timestamp":"2026-10-20T10:04:00Z","compactMetadata":{"preTokens":450000,"postTokens":45000}}\n'
  req main m4 5 150000; req main m5 6 400000; req main m6 7 500000
} > "$F/-proj-f/fl1.jsonl"
{ req sub s1 1 130000; req sub s2 2 400000; } > "$F/-proj-f/fl1/subagents/agent-fa1.jsonl"
out="$(python3 "$TOOL" --root "$F" --rules "$R/CLAUDE.md" --now 2026-10-23T00:00:00Z --days 7 --summary 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: floor run exit $rc"; echo "${out:0:2000}"; }
check "the line counts only work above the floor, beside what the whole context would have counted" \
  $'CONTEXT\tmain\tline=330000\ttranscripts_over=1\trequests_over=2\tshare_of_requests=33.3%\tshare_of_tokens=50.0%\twhole_context_requests_over=3' "$out"
check "a subagent whose work stays under the line has no request over it" \
  $'CONTEXT\tsubagent\tline=330000\ttranscripts_over=0\trequests_over=0\tshare_of_requests=0.0%\tshare_of_tokens=0.0%\twhole_context_requests_over=1' "$out"
check "the floors are reported, session starts apart from after a compaction" \
  $'FLOOR\tmain\tsession_starts=1\tmedian=100000\tmin=100000\tmax=100000\tafter_compaction=1\tmedian=150000\tmin=150000\tmax=150000' "$out"
check "and for subagents, which here never compacted" \
  $'FLOOR\tsubagent\tsession_starts=1\tmedian=130000\tmin=130000\tmax=130000\tafter_compaction=0\tmedian=n/a\tmin=n/a\tmax=n/a' "$out"
check "each stretch, and how many requests into it the line was crossed" \
  $'STRETCHES\tmain\tline=330000\tstretches=2\tcrossed=2\tmedian_requests_to_cross=3' "$out"
check "a stretch that never crossed is counted, not dropped" \
  $'STRETCHES\tsubagent\tline=330000\tstretches=1\tcrossed=0\tmedian_requests_to_cross=n/a' "$out"
absent "counts only: no session id or project in the floor and stretch lines" $'FLOOR\tmain\tfl1' "$out"

# Cost by kind of session, 1 hour writes, cache losses and start size (claude-config#4408). The
# fixtures are written in the real record shape (api-request, api-request-shape, api-request-blob
# beside the assistant lines) with invented content and invented numbers, not measured. Three
# planted names must never reach --post:
# a project folder (zebra-orchard), a connector (otterconnect) and a message marker.
K="$WORK/projects-k"; AG="$WORK/agents"; mkdir -p "$AG"
printf -- '---\nname: builder\n---\n' > "$AG/builder.md"
python3 - "$K" <<'PY'
import json, os, sys
root = sys.argv[1]
proj = os.path.join(root, "-Users-someone-code-zebra-orchard")
os.makedirs(os.path.join(proj, "k1", "subagents"), exist_ok=True)
def u(inp=0, read=0, w5=0, w1=0, out=0):
    return {"input_tokens": inp, "cache_read_input_tokens": read, "cache_creation_input_tokens": w5 + w1,
            "cache_creation": {"ephemeral_5m_input_tokens": w5, "ephemeral_1h_input_tokens": w1},
            "output_tokens": out}
def asst(sess, mid, ts, usage, side=False, entry=None, agent=None):
    d = {"type": "assistant", "isSidechain": side, "sessionId": sess, "timestamp": ts,
         "message": {"id": mid, "model": "m", "usage": usage}}
    if entry: d["entrypoint"] = entry
    if agent: d["agentId"] = agent
    return d
def req(sess, rid, ts, shape, tail, model="m1", ttl=None, qs="repl_main_thread", agent=None):
    v = {"type": "ephemeral"}
    if ttl: v["ttl"] = ttl
    d = {"type": "api-request", "id": rid, "sessionId": sess, "timestamp": ts, "shapeHash": shape,
         "tail": tail, "keep": 0, "querySource": qs, "thread": {"type": "create"},
         "cacheControl": [{"path": ["system", 0], "value": v}],
         "params": {"model": model, "max_tokens": 1}}
    if agent: d["agentId"] = agent
    return d
def shape(sess, h, ts, system, tools, agent=None):
    d = {"type": "api-request-shape", "sessionId": sess, "shapeHash": h, "timestamp": ts,
         "shape": {"system": [{"type": "text", "text": t} for t in system],
                   "tools": [{"name": n, "description": "d" * c, "input_schema": {}} for n, c in tools]}}
    if agent: d["agentId"] = agent
    return d
def blob(sess, h, role, content, agent=None):
    d = {"type": "api-request-blob", "sessionId": sess, "hash": h, "message": {"role": role, "content": content}}
    if agent: d["agentId"] = agent
    return d
def user(sess, ts, pid, text, side=False):
    return {"type": "user", "isSidechain": side, "sessionId": sess, "timestamp": ts, "promptId": pid,
            "message": {"role": "user", "content": text}}
def write(path, rows):
    with open(path, "w") as fh:
        for r in rows:
            fh.write(json.dumps(r) + "\n")
reminder = "<system-reminder>" + "r" * 64 + "</system-reminder>"   # 99 characters
marker = "QUOKKA-MARKER-7731 " + "q" * 21                          # 40 characters
tools = [("Read", 10), ("mcp__otterconnect__search", 20)]
# Interactive k1: request a is written as TWO lines with one message id (counted once, the last
# line's usage wins); b reads all of a; c asks the five minute cache 19 minutes later and loses
# everything; d changes model 70 minutes later and loses all but 100. Invented, not measured.
write(os.path.join(proj, "k1.jsonl"), [
    user("k1", "2026-10-20T13:59:59Z", "p1", marker),
    shape("k1", "S1", "2026-10-20T14:00:00Z", ["a" * 100, "b" * 300], tools),
    blob("k1", "B1", "user", [{"type": "text", "text": reminder}, {"type": "text", "text": marker}]),
    req("k1", "r1", "2026-10-20T14:00:00Z", "S1", ["B1"], ttl="1h"),
    asst("k1", "msg_k1a", "2026-10-20T14:00:02Z", u(10, 0, 0, 1000, 1), entry="cli"),
    asst("k1", "msg_k1a", "2026-10-20T14:00:03Z", u(10, 0, 0, 1000, 23), entry="cli"),
    req("k1", "r2", "2026-10-20T14:01:00Z", "S1", [], ttl="1h"),
    asst("k1", "msg_k1b", "2026-10-20T14:01:02Z", u(5, 1000, 0, 200, 10), entry="cli"),
    user("k1", "2026-10-20T14:20:00Z", "p2", marker),
    req("k1", "r3", "2026-10-20T14:20:01Z", "S1", []),
    asst("k1", "msg_k1c", "2026-10-20T14:20:03Z", u(8, 0, 1300, 0, 10), entry="cli"),
    req("k1", "r4", "2026-10-20T15:30:00Z", "S1", [], model="m2"),
    asst("k1", "msg_k1d", "2026-10-20T15:30:02Z", u(5, 100, 1200, 0, 10), entry="cli"),
])
# Headless k2, late on the 20th in Eastern time (already the 21st in UTC), writing the 1 hour
# cache. Invented, not measured.
write(os.path.join(proj, "k2.jsonl"), [
    user("k2", "2026-10-21T02:59:59Z", "p9", "invented"),
    shape("k2", "S2", "2026-10-21T03:00:00Z", ["c" * 50], [("Read", 10)]),
    blob("k2", "B2", "user", [{"type": "text", "text": "x" * 30}]),
    req("k2", "r9", "2026-10-21T03:00:00Z", "S2", ["B2"], ttl="1h", qs="sdk"),
    asst("k2", "msg_k2", "2026-10-21T03:00:02Z", u(1, 0, 0, 500, 2), entry="sdk-cli"),
])
sub = os.path.join(proj, "k1", "subagents")
def meta(name, t):
    with open(os.path.join(sub, name + ".meta.json"), "w") as fh:
        json.dump({"agentType": t, "description": "invented"}, fh)
# Subagent s1, a type defined in the agents folder: its second request changes the tool list,
# loses 50 of 1,000 (under the cutoff), and writes the 1 hour cache. Invented, not measured.
write(os.path.join(sub, "agent-s1.jsonl"), [
    user("k1", "2026-10-20T14:04:59Z", "p1", marker, side=True),
    shape("k1", "T1", "2026-10-20T14:05:00Z", ["s" * 200], [("Read", 10)], agent="s1"),
    blob("k1", "C1", "user", [{"type": "text", "text": "y" * 70}], agent="s1"),
    req("k1", "rs1", "2026-10-20T14:05:00Z", "T1", ["C1"], qs="agent:custom:builder", agent="s1"),
    asst("k1", "msg_s1a", "2026-10-20T14:05:02Z", u(2, 0, 1000, 0, 4), side=True, agent="s1"),
    shape("k1", "T2", "2026-10-20T14:05:30Z", ["s" * 200], [("Read", 10), ("Write", 10)], agent="s1"),
    req("k1", "rs2", "2026-10-20T14:05:30Z", "T2", [], qs="agent:custom:builder", agent="s1"),
    asst("k1", "msg_s1b", "2026-10-20T14:05:32Z", u(2, 950, 0, 300, 4), side=True, agent="s1"),
])
meta("agent-s1", "builder")
# Subagent s2, a type named like a project and defined nowhere public, with NO request records:
# its LOSS and START are unmeasured, never zero.
write(os.path.join(sub, "agent-s2.jsonl"), [
    asst("k1", "msg_s2", "2026-10-20T14:06:02Z", u(7, 0, 0, 0, 1), side=True, agent="s2"),
])
meta("agent-s2", "zebra-orchard-auditor")
# Subagent s3, a built in type, known as built in from its querySource. Its second request keeps
# the tool names but changes a tool's description, which is still a change to the tool list.
write(os.path.join(sub, "agent-s3.jsonl"), [
    shape("k1", "E1", "2026-10-20T14:07:00Z", ["e" * 40], [("Read", 10)], agent="s3"),
    req("k1", "re1", "2026-10-20T14:07:00Z", "E1", [], qs="agent:builtin:Explore", agent="s3"),
    asst("k1", "msg_s3", "2026-10-20T14:07:02Z", u(1, 0, 400, 0, 1), side=True, agent="s3"),
    shape("k1", "E2", "2026-10-20T14:07:10Z", ["e" * 40], [("Read", 12)], agent="s3"),
    req("k1", "re2", "2026-10-20T14:07:10Z", "E2", [], qs="agent:builtin:Explore", agent="s3"),
    asst("k1", "msg_s3b", "2026-10-20T14:07:12Z", u(1, 400, 0, 0, 1), side=True, agent="s3"),
])
meta("agent-s3", "Explore")
PY
runk(){ python3 "$TOOL" --root "$K" --rules "$R/CLAUDE.md" --agents "$AG" --now 2026-10-23T00:00:00Z --days 7 "$@" 2>&1; }
out="$(runk)"; rc=$?
[ "$rc" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: kinds run exit $rc"; echo "${out:0:2000}"; }
# Weights the tool sets, not measured: input 1, 5 minute write 1.25, 1 hour write 2, read 0.1,
# output 5.
check "weighted units per kind count a split message once (R4)" \
  $'WEIGHTED\tkind=cli\ttranscripts=1\trequests=4\tprompts=2\tunits=5928\tunits_per_request=1482\tunits_per_prompt=2964\tunits_per_session=5928' "$out"
check "the split by token type, in tokens and in units" \
  $'input=28\twrite_5m=2500\twrite_1h=1200\tread=1100\toutput=53\tunits_input=28\tunits_write_5m=3125\tunits_write_1h=2400\tunits_read=110\tunits_output=265' "$out"
check "a headless session is its own kind" $'WEIGHTED\tkind=sdk-cli\ttranscripts=1\trequests=1\tprompts=1\tunits=1011' "$out"
check "each subagent type is its own kind" $'WEIGHTED\tkind=subagent:builder\ttranscripts=1\trequests=2\tprompts=1\tunits=1989' "$out"
check "a subagent type is read from its meta file" $'WEIGHTED\tkind=subagent:Explore\ttranscripts=1\trequests=2' "$out"
check "every kind together counts a prompt its subagents share once" $'WEIGHTED\tkind=all\ttranscripts=5\trequests=10\tprompts=3' "$out"
check "a tool description change with the same names is a tool list change" \
  $'LOSS\tkind=subagent:Explore\tchange=tools\tpairs=1' "$out"
check "one row per day, in Eastern time" $'DAY\tday=2026-10-20\tkind=sdk-cli\trequests=1\tunits=1011' "$out"
absent "a day is never the UTC date" $'DAY\tday=2026-10-21' "$out"
check "1 hour writes by kind, and those never read again within the hour" \
  $'WRITE\tkind=cli\twrite_1h_requests=2\twrite_1h_tokens=1200\tunread_within_hour=1\tunread_tokens=200\tnot_yet_known=0' "$out"
check "a headless 1 hour write is a finding (R2)" $'FINDING\t1h write\tkind=sdk-cli\tk2\trequests=1\ttokens=500' "$out"
check "a subagent 1 hour write is a finding (R3)" $'FINDING\t1h write\tkind=subagent:builder\ts1\trequests=1\ttokens=300' "$out"
absent "an interactive 1 hour write is not a finding" $'FINDING\t1h write\tkind=cli' "$out"
check "the cutoff for lost is chosen from the spread and printed with it" \
  $'LOSS\tcutoff=0.50\tspread=0-10%:1/10-20%:0/20-30%:0/30-40%:0/40-50%:0/50-60%:0/60-70%:0/70-80%:0/80-90%:0/90-100%:2' "$out"
check "a loss by pause under five minutes" $'LOSS\tkind=cli\tpause=under_5m\tpairs=1\tlost=0\tlost_tokens=0' "$out"
check "a loss by pause of five to sixty minutes" $'LOSS\tkind=cli\tpause=5_to_60m\tpairs=1\tlost=1\tlost_tokens=1200' "$out"
check "a loss by pause over an hour" $'LOSS\tkind=cli\tpause=over_60m\tpairs=1\tlost=1\tlost_tokens=1200' "$out"
check "a loss after the cache length asked changed" $'LOSS\tkind=cli\tchange=cache_length\tpairs=1\tlost=1\tlost_tokens=1200' "$out"
check "a loss after the model changed" $'LOSS\tkind=cli\tchange=model\tpairs=1\tlost=1\tlost_tokens=1200' "$out"
check "a pair where nothing changed" $'LOSS\tkind=cli\tchange=nothing\tpairs=1\tlost=0\tlost_tokens=0' "$out"
check "a tool list change under the cutoff is not lost" $'LOSS\tkind=subagent:builder\tchange=tools\tpairs=1\tlost=0\tlost_tokens=0\tpartial_tokens=50' "$out"
check "the start's system parts" $'START\tkind=cli\tpart=system:1\ttranscripts=1\tmedian_chars=300\ttotal_chars=300' "$out"
check "the start's reminder block" $'START\tkind=cli\tpart=messages:user:reminder\ttranscripts=1\tmedian_chars=99\ttotal_chars=99' "$out"
check "the start's text block" $'START\tkind=cli\tpart=messages:user:text\ttranscripts=1\tmedian_chars=40' "$out"
check "locally a connector's tools are named" $'START\tkind=cli\tpart=tools:mcp:otterconnect\ttranscripts=1' "$out"
check "the start's real size from its usage" $'START\tkind=cli\tfirst_request\ttranscripts=1\tmedian_tokens=1010' "$out"
check "no request records: LOSS and START unmeasured, never zero (R5)" \
  $'UNMEASURED\tLOSS,START\tsubagent\ts2\tparent=k1' "$out"
check "and the reason is given" $'no api-request records' "$out"
check "a kind whose every transcript is unmeasured says so" $'LOSS\tkind=subagent:zebra-orchard-auditor\tUNMEASURED\ttranscripts=1' "$out"
absent "an unmeasured kind has no zero loss row" $'LOSS\tkind=subagent:zebra-orchard-auditor\tpause=' "$out"
absent "no message content is printed even locally" "QUOKKA" "$out"

out="$(runk --post)"; rc=$?
[ "$rc" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: post run exit $rc"; echo "${out:0:2000}"; }
absent "post: no project name (R6)" "zebra" "$out"
absent "post: no connector name (R6)" "otterconnect" "$out"
absent "post: no message marker (R6)" "QUOKKA" "$out"
absent "post: no path" "$WORK" "$out"
absent "post: no per transcript rows" $'\tk1' "$out"
check "#5949 post: a line of the removal log that cannot be read has a number of its own" $'\tremoval_log_bad_lines=0' "$(grep '^WINDOW' <<< "$out")"
REACH="$WORK/reach/projects"; mkdir -p "$REACH/-proj-r/22222222-2222-4222-8222-222222222222/subagents"
printf '{}\n' > "$REACH/-proj-r/11111111-1111-4111-8111-111111111111.jsonl"
printf '{}\n' > "$REACH/-proj-r/22222222-2222-4222-8222-222222222222/subagents/agent-a1.jsonl"
TZ=UTC touch -t 202610200000 "$REACH/-proj-r/11111111-1111-4111-8111-111111111111.jsonl"
TZ=UTC touch -t 202610010000 "$REACH/-proj-r/22222222-2222-4222-8222-222222222222/subagents/agent-a1.jsonl"
past="$(python3 "$TOOL" --root "$REACH" --rules "$R/CLAUDE.md" --now 2026-10-23T00:00:00Z --days 7 2>&1 | grep '^WINDOW')"
check "#5949 a window that ended before today: the days of it each kind has, never the days back from today, nor more than were asked for" \
  $'\town_window_days=3.0\tagent_window_days=7.0\trun_window_days=n/a\t' "$past"
past="$(python3 "$TOOL" --root "$REACH" --rules "$R/CLAUDE.md" --now 2026-10-10T00:00:00Z --days 7 --post 2>&1)"
check "#5949 post: with no request in the window, the days of it each kind has are said the same way" \
  "own_window_days=0.0 agent_window_days=7.0 run_window_days=n/a" "$past"
check "#5949 post: every folder of records was listed" $'\tfolders_unread=0' "$(grep '^WINDOW' <<< "$out")"
mkdir -p "$K/-proj-shut/s9"
if locks_out "a folder of records that cannot be listed" "$K/-proj-shut"; then
  check "#5949 post: a folder of records that cannot be listed is on the window line" $'\tfolders_unread=1' "$(runk --post | grep '^WINDOW')"
fi
chmod 755 "$K/-proj-shut"; rm -rf "$K/-proj-shut"
check "#5949 the window stated is the one asked for, to --now" "Window asked for: 7 days, from " "$(runk)"
check "post: totals by kind" $'WEIGHTED\tkind=cli\ttranscripts=1\trequests=4\tprompts=2\tunits=5928' "$out"
check "post: a subagent type defined nowhere public is other" $'WEIGHTED\tkind=subagent:other\ttranscripts=1' "$out"
check "post: a built in type keeps its name" $'WEIGHTED\tkind=subagent:Explore' "$out"
check "post: a type in the agents folder keeps its name" $'WEIGHTED\tkind=subagent:builder' "$out"
check "post: connectors are one part" $'START\tkind=cli\tpart=tools:connectors\ttranscripts=1' "$out"
check "post: findings are totals by kind" $'FINDING\tkind=sdk-cli\ttranscripts=1\trequests=1\ttokens=500' "$out"
check "post: unmeasured is a count" $'UNMEASURED\tkind=subagent:other\tno_usage=0\tno_request_records=1' "$out"
nokind=0
while IFS= read -r line; do
  case "$line" in WEIGHTED*|DAY*|WRITE*|START*|UNMEASURED*|FINDING*|UNCLASSIFIED*) [[ "$line" == *$'\tkind='* ]] || nokind=$((nokind + 1)) ;; LOSS*) [[ "$line" == *$'\tkind='* || "$line" == LOSS$'\tcutoff='* ]] || nokind=$((nokind + 1)) ;; esac
done <<< "$out"
[ "$nokind" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: every post figure names its kind (R4): $nokind rows did not"; }

# The post form is checked field by field before it prints: a field that is not a total by kind or
# by part is refused, whatever put it there (R6).
verdict="$(python3 - "$TOOL" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("cu", sys.argv[1]); cu = importlib.util.module_from_spec(spec)
sys.dont_write_bytecode = True; spec.loader.exec_module(cu)
print("good=%d" % len(cu.post_faults(["WEIGHTED\tkind=cli\tunits=5", "LOSS\tcutoff=0.50\tspread=0-10%:1"], {"cli"})))
print("name=%d" % len(cu.post_faults(["WEIGHTED\tkind=zebra-orchard\tunits=5"], {"cli"})))
print("text=%d" % len(cu.post_faults(["START\tkind=cli\tpart=tools:mcp:otterconnect"], {"cli"})))
print("bare=%d" % len(cu.post_faults(["WEIGHTED\tkind=cli\tQUOKKA"], {"cli"})))
PY
)"
check "post check passes plain totals" "good=0" "$verdict"
check "post check refuses an unknown kind name" "name=1" "$verdict"
check "post check refuses a connector part" "text=1" "$verdict"
check "post check refuses a bare field" "bare=1" "$verdict"

# A session whose entrypoint is missing or one the tool does not list may be interactive, so its
# 1 hour write is printed apart from the headless findings; and two requests whose shapes differ
# with the same tools and system are a shape change. Invented, not measured.
U="$WORK/projects-u"
python3 - "$U" <<'PY'
import json, os, sys
proj = os.path.join(sys.argv[1], "-Users-someone-code-u")
os.makedirs(proj, exist_ok=True)
def u(read=0, w5=0, w1=0):
    return {"input_tokens": 1, "cache_read_input_tokens": read, "cache_creation_input_tokens": w5 + w1,
            "cache_creation": {"ephemeral_5m_input_tokens": w5, "ephemeral_1h_input_tokens": w1}, "output_tokens": 1}
def asst(sess, mid, ts, usage, entry=None):
    d = {"type": "assistant", "isSidechain": False, "sessionId": sess, "timestamp": ts,
         "message": {"id": mid, "model": "m", "usage": usage}}
    if entry: d["entrypoint"] = entry
    return d
def req(sess, rid, ts, shape, ttl=None):
    v = {"type": "ephemeral"}
    if ttl: v["ttl"] = ttl
    return {"type": "api-request", "id": rid, "sessionId": sess, "timestamp": ts, "shapeHash": shape, "tail": [],
            "keep": 0, "querySource": "repl_main_thread", "thread": {"type": "create"},
            "cacheControl": [{"path": ["system", 0], "value": v}], "params": {"model": "m1", "max_tokens": 1}}
def shape(sess, h, ts):
    return {"type": "api-request-shape", "sessionId": sess, "shapeHash": h, "timestamp": ts,
            "shape": {"system": [{"type": "text", "text": "s" * 20}],
                      "tools": [{"name": "Read", "description": "d", "input_schema": {}}]}}
def user(sess, ts):
    return {"type": "user", "isSidechain": False, "sessionId": sess, "timestamp": ts, "promptId": "p" + sess,
            "message": {"role": "user", "content": "invented"}}
def write(name, rows):
    with open(os.path.join(proj, name + ".jsonl"), "w") as fh:
        fh.write("".join(json.dumps(r) + "\n" for r in rows))
write("u1", [user("u1", "2026-10-20T14:00:00Z"), shape("u1", "V1", "2026-10-20T14:00:01Z"),
             req("u1", "q1", "2026-10-20T14:00:01Z", "V1", ttl="1h"),
             asst("u1", "msg_u1", "2026-10-20T14:00:02Z", u(w1=400))])
write("u3", [user("u3", "2026-10-20T14:10:00Z"), shape("u3", "V3", "2026-10-20T14:10:01Z"),
             req("u3", "q3", "2026-10-20T14:10:01Z", "V3", ttl="1h"),
             asst("u3", "msg_u3", "2026-10-20T14:10:02Z", u(w1=600), entry="claude-newapp")])
write("u2", [user("u2", "2026-10-20T15:00:00Z"), shape("u2", "W1", "2026-10-20T15:00:01Z"),
             req("u2", "q21", "2026-10-20T15:00:01Z", "W1"),
             asst("u2", "msg_u2a", "2026-10-20T15:00:02Z", u(w5=1000), entry="cli"),
             shape("u2", "W2", "2026-10-20T15:01:00Z"), req("u2", "q22", "2026-10-20T15:01:00Z", "W2"),
             asst("u2", "msg_u2b", "2026-10-20T15:01:02Z", u(w5=1000), entry="cli")])
PY
runu(){ python3 "$TOOL" --root "$U" --rules "$R/CLAUDE.md" --agents "$AG" --now 2026-10-23T00:00:00Z --days 7 "$@" 2>&1; }
out="$(runu)"
check "a 1 hour write by a session with no entrypoint is printed apart" \
  $'UNCLASSIFIED\t1h write\tkind=unknown\tu1\trequests=1\ttokens=400' "$out"
absent "and is not a headless finding" $'FINDING\t1h write\tkind=unknown' "$out"
check "a 1 hour write by an entrypoint the tool does not list is printed apart" \
  $'UNCLASSIFIED\t1h write\tkind=claude-newapp\tu3\trequests=1\ttokens=600' "$out"
check "with no headless or subagent write, no finding" $'FINDING\tnone' "$out"
check "shapes that differ with the same tools and system are a shape change" \
  $'LOSS\tkind=cli\tchange=shape\tpairs=1' "$out"
out="$(runu --post)"; rc=$?
[ "$rc" -eq 0 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: unclassified post run exit $rc"; echo "${out:0:2000}"; }
check "post: unclassified writes are totals by kind" $'UNCLASSIFIED\tkind=unknown\ttranscripts=1\trequests=1\ttokens=400' "$out"
check "post: an unlisted entrypoint is main:other" $'UNCLASSIFIED\tkind=main:other\ttranscripts=1\trequests=1\ttokens=600' "$out"

# The tool writes no file, in any form (R6): nothing appears under the fixtures, the folder it runs
# from, or the tool's own folders.
CWD="$WORK/cwd"; mkdir -p "$CWD"
snap(){ python3 -c 'import os, sys
for top in sys.argv[1:]:
    for d, dirs, files in os.walk(top):
        for n in dirs + files:
            st = os.lstat(os.path.join(d, n))
            print(os.path.join(d, n), st.st_size, st.st_mtime_ns)' "$WORK" "$DIR" "$DIR/../payload/hooks/lib" | LC_ALL=C sort; }
before="$(snap)"
(cd "$CWD" && runk >/dev/null; cd "$CWD" && runk --post >/dev/null; cd "$CWD" && runk --summary >/dev/null)
written="$(diff <(printf '%s\n' "$before") <(snap))"
[ -z "$written" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: the tool wrote a file (R6):"; echo "$written"; }

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
