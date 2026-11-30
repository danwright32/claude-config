#!/usr/bin/env bash
# Tests for tools/builder-load.py: the starting load and growth of subagent runs by agent type, read
# from their own transcripts (claude-config#3389). Every fixture line is invented and carries usage
# fields, ids, times and tool names only.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/builder-load.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
absent(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected NOT to contain: $2"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }

# The context line the tool judges work against, read from the same constant it reads.
LINE="$(python3 -I -B -c'import sys; sys.path.insert(0, sys.argv[1]); import context_size; print(context_size.DEFAULT_LINE)' "$DIR/../payload/hooks/lib" 2>&1)"
if ! [[ "$LINE" =~ ^[0-9]+$ ]]; then
  echo "FAIL: could not read context_size.DEFAULT_LINE: ${LINE:0:500}"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

P="$WORK/projects"
CC="$P/-Users-someone-Apps-claude-config"
WT="$P/-Users-someone-Apps-claude-config--claude-worktrees-fix-1"
PRIV="$P/-Users-someone-Apps-zanzibar-secret-plans"
mkdir -p "$CC/sessaaaa1111/subagents" "$WT/sessbbbb2222/subagents" "$PRIV/sesscccc3333/subagents"

# a <id> <timestamp> <input> <cache read> <cache write> [content]: one invented assistant line.
a(){ printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","role":"assistant","model":"m-one","usage":{"input_tokens":%d,"cache_read_input_tokens":%d,"cache_creation_input_tokens":%d,"output_tokens":1},"content":%s}}\n' "$2" "$1" "$3" "$4" "$5" "${6:-[]}"; }
# tool <name> <input json>: a content list holding one tool call.
tool(){ printf '[{"type":"tool_use","id":"t","name":"%s","input":%s}]' "$1" "$2"; }
instructions(){ printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"instructions"}}\n' "$1"; }
meta(){ printf '%s\n' "$2" > "${1%.jsonl}.meta.json"; }

# Builder b1, the earliest builder. Its first call reads payload/CLAUDE.md, which touches payload/
# but is not a project CLAUDE.md; its second reads the project CLAUDE.md. It reloads the
# instructions after its first request and hands back saying it stopped at the context line.
B1="$CC/sessaaaa1111/subagents/agent-b1.jsonl"
{
  printf '{"type":"user","timestamp":"2026-10-20T09:00:00Z","message":{"role":"user","content":"brief one"}}\n'
  a msg_b1a 2026-10-20T09:00:01Z 0 50000 10000 "$(tool Read '{"file_path":"/Users/someone/Apps/claude-config/payload/CLAUDE.md"}')"
  instructions 2026-10-20T09:00:02Z
  a msg_b1b 2026-10-20T09:00:03Z 0 53000 10000 "$(tool Read '{"file_path":"/Users/someone/Apps/claude-config/CLAUDE.md"}')"
  a msg_b1c 2026-10-20T09:00:04Z 0 78000 10000 '[{"type":"text","text":"Stopping here."},{"type":"tool_use","id":"t","name":"SubagentHandback","input":{"message":"Stopped at the context line."}}]'
} > "$B1"
meta "$B1" '{"agentType":"builder","finished":true}'

# Builder b2, in a worktree folder of the same project. A synthetic line comes first and must not be
# a request. Its first request is written as two lines with one id, and the second line's usage
# wins. A malformed line is skipped. A git object path naming payload/ is not a touch; the shell
# command after it is, and the next request jumps 20,000. Its work then passes the line.
B2="$WT/sessbbbb2222/subagents/agent-b2.jsonl"
{
  printf '{"type":"assistant","timestamp":"2026-10-20T10:00:00Z","message":{"id":"msg_syn","role":"assistant","model":"<synthetic>","usage":{"input_tokens":0,"cache_read_input_tokens":777000,"cache_creation_input_tokens":777,"output_tokens":0},"content":[]}}\n'
  a msg_b2a 2026-10-20T10:00:01Z 0 1000 1000
  a msg_b2a 2026-10-20T10:00:02Z 0 50000 12000
  printf '{"type":"assistant", this line is not json\n'
  a msg_b2b 2026-10-20T10:00:03Z 0 50500 12000 "$(tool Bash '{"command":"git -C /r show origin/main:payload/CLAUDE.md"}')"
  a msg_b2c 2026-10-20T10:00:04Z 0 51000 12000 "$(tool Bash '{"command":"sed -n 1,20p payload/hooks/x.sh"}')"
  a msg_b2d 2026-10-20T10:00:05Z 0 71000 12000
  a msg_b2e 2026-10-20T10:00:06Z 0 $((LINE + 51000)) 12000 '[{"type":"text","text":"All done."}]'
} > "$B2"
meta "$B2" '{"agentType":"builder","finished":true}'

# Builder b3, in a project whose name looks private, still running. Its input counts in its load.
B3="$PRIV/sesscccc3333/subagents/agent-b3.jsonl"
a msg_b3a 2026-10-20T11:00:00Z 100 55000 14900 "$(tool Edit '{"file_path":"/Users/someone/Apps/zanzibar-secret-plans/a.ts"}')" > "$B3"
meta "$B3" '{"agentType":"builder"}'

# General purpose g1: a Grep whose pattern names payload/ is not a touch; the Edit after it is.
G1="$CC/sessaaaa1111/subagents/agent-g1.jsonl"
{
  a msg_g1a 2026-10-20T09:30:00Z 0 30000 60000 "$(tool Grep '{"pattern":"payload/","path":"/Users/someone/Apps/claude-config/src"}')"
  a msg_g1b 2026-10-20T09:30:01Z 0 31000 60000 "$(tool Edit '{"file_path":"/Users/someone/Apps/claude-config/payload/hooks/y.sh"}')"
  a msg_g1c 2026-10-20T09:30:02Z 0 39000 60000
} > "$G1"
meta "$G1" '{"agentType":"general-purpose","finished":true}'

# General purpose g2: an instructions attachment before its first request is not a reload. A Glob
# whose pattern names payload/ is a touch.
G2="$CC/sessaaaa1111/subagents/agent-g2.jsonl"
{
  instructions 2026-10-20T09:40:00Z
  a msg_g2a 2026-10-20T09:40:01Z 0 20000 60000 "$(tool Glob '{"pattern":"payload/**/*.sh"}')"
  a msg_g2b 2026-10-20T09:40:02Z 0 24000 60000
} > "$G2"
meta "$G2" '{"agentType":"general-purpose","finished":true}'

# Run u1 has no meta file, so its type is unknown. It starts exactly at --since, which is inside.
U1="$CC/sessaaaa1111/subagents/agent-u1.jsonl"
a msg_u1a 2026-10-20T00:00:00Z 0 0 1000 > "$U1"

# Outside the window: o1 one second before --since, o2 exactly at --until.
O1="$CC/sessaaaa1111/subagents/agent-o1.jsonl"
a msg_o1a 2026-10-19T23:59:59Z 0 111111 0 > "$O1"
meta "$O1" '{"agentType":"builder","finished":true}'
O2="$CC/sessaaaa1111/subagents/agent-o2.jsonl"
a msg_o2a 2026-10-21T00:00:00Z 0 222222 0 > "$O2"
meta "$O2" '{"agentType":"builder","finished":true}'

run(){ python3 -I "$TOOL" --root "$P" "$@" 2>&1; }
out="$(run --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs)"; rc=$?
exits "a measured window exits 0" 0 "$rc" "$out"

check "the window is stated" $'WINDOW\tsince=2026-10-20T00:00:00\tuntil=2026-10-21T00:00:00' "$out"
check "every transcript is accounted for, the untyped run among them" \
  $'FILES\ttranscripts=8\toutside_window=2\tunreadable=0\tin_window_no_requests=0\tin_window_measured=6\tuntyped=1' "$out"
absent "a run starting before --since is outside" "111111" "$out"
absent "a run starting at --until is outside" "222222" "$out"

check "the type is read from the meta file" $'TYPE\tbuilder\truns=3\tfinished=2\tsessions=3\tprojects=2' "$out"
check "general purpose runs are their own type" $'TYPE\tgeneral-purpose\truns=2\tfinished=2\tsessions=1\tprojects=1' "$out"
check "a run with no meta file is reported as untyped, not dropped" $'TYPE\t(untyped)\truns=1\tfinished=0' "$out"

check "the builder starting load: median, least and most of input plus cache read plus cache write, and the cache medians" \
  $'START\tmedian=62000\tleast=60000\tmost=70000\tmedian_cache_write=12000\tmedian_cache_read=50000\tmedian_uncached=0' "$out"
check "the general purpose starting load" \
  $'START\tmedian=85000\tleast=80000\tmost=90000\tmedian_cache_write=60000\tmedian_cache_read=25000\tmedian_uncached=0' "$out"
absent "a synthetic line is not a request" "777" "$out"
check "two lines with one id are one request, the last line's usage winning, and a malformed line is skipped" \
  $'\tclaude-config\tm-one\tfirst=62000\twrite=12000\tread=50000\treqs=5\tpeak='"$((LINE + 63000))" "$out"

check "builder growth: payload touches by Read and by shell, not by a git object path, and the project CLAUDE.md read" \
  $'GROWTH\tpayload_touch_runs=2\tpayload_jump_median=11500\tpayload_jump_most=20000\tpayload_jump_ge_20000=1\tclaude_md_read_runs=1\tclaude_md_jump_median=25000\tclaude_md_jump_most=25000\tclaude_md_jump_ge_20000=1' "$out"
check "builder reload: an instructions attachment after the first request" \
  $'instructions_reloaded_runs=1\tedit_runs=1\tedit_runs_without_claude_md_read=1\ttotal_requests_finished=8' "$out"
check "general purpose growth: an Edit and a Glob pattern touch payload/, a Grep pattern does not" \
  $'GROWTH\tpayload_touch_runs=2\tpayload_jump_median=6000\tpayload_jump_most=8000\tpayload_jump_ge_20000=0\tclaude_md_read_runs=0' "$out"
check "general purpose: an instructions attachment before the first request is not a reload" \
  $'instructions_reloaded_runs=0\tedit_runs=1\tedit_runs_without_claude_md_read=1\ttotal_requests_finished=5' "$out"

check "builder outcome: a hand back, the context line in its report, and the work over the line" \
  $'OUTCOME\thanded_back=1\tcontext_line_in_report=1\tstopped_at_line_in_report=1\tcontext_notice_seen=0\twork_over_'"$LINE"$'=1\tnot_finished=1' "$out"
check "a run read by hand agrees with the script" $'HAND_CHECK\tbuilder\tfirst run 2026-10-20T09:00\traw_first_line=60000\tscript=60000\tsame' "$out"
check "the report ends" $'\nEND' "$out"

check "the private looking project is printed as an alias" $'START_BY_PROJECT\tother-1\truns=1\tmedian=70000' "$out"
check "worktree folders of claude-config count as claude-config" $'START_BY_PROJECT\tclaude-config\truns=2\tmedian=61000' "$out"
absent "no project name other than claude-config" "zanzibar" "$out"
absent "no part of a private project name" "secret" "$out"
absent "no session id" "sessaaaa1111" "$out"
absent "no session id of a worktree run" "sessbbbb2222" "$out"
absent "no path" "$WORK" "$out"
absent "no transcript file name" "agent-" "$out"
absent "no home path" "/Users/" "$out"

# --since type reads the builder type file's time; --before-days measures the days before it.
TYPEFILE="$WORK/builder.md"; printf 'invented\n' > "$TYPEFILE"
python3 -c 'import os,sys; os.utime(sys.argv[1], (1792454400, 1792454400))' "$TYPEFILE"
out="$(run --since type --type-file "$TYPEFILE" --until 2026-10-21T00:00:00)"; rc=$?
exits "a window from the type file exits 0" 0 "$rc" "$out"
check "the type file's time is printed in UTC" $'BUILDER_TYPE_WRITTEN\t2026-10-20T00:00:00 UTC' "$out"
check "the window starts at the type file's time" $'WINDOW\tsince=2026-10-20T00:00:00\tuntil=2026-10-21T00:00:00' "$out"
check "and measures the same runs" $'in_window_measured=6\tuntyped=1' "$out"

out="$(run --since type --type-file "$TYPEFILE" --before-days 1)"; rc=$?
exits "the window before the type file exits 0" 0 "$rc" "$out"
check "--before-days moves the window to the days before the type was written" \
  $'WINDOW\tsince=2026-10-19T00:00:00\tuntil=2026-10-20T00:00:00' "$out"
check "and measures only the run that started then" $'START\tmedian=111111\tleast=111111\tmost=111111' "$out"

out="$(run --since type --type-file "$WORK/no-such-builder.md")"; rc=$?
exits "no builder type file exits 1" 1 "$rc" "$out"
check "no builder type file is said" "NO BUILDER TYPE" "$out"
absent "and no window is measured" "WINDOW" "$out"

# A transcripts folder named anything at all is read, and its project folders still found.
E="$WORK/elsewhere/-Users-someone-Apps-claude-config/sessdddd4444/subagents"; mkdir -p "$E"
a msg_e1a 2026-10-20T12:00:00Z 0 0 4321 > "$E/agent-e1.jsonl"
meta "$E/agent-e1.jsonl" '{"agentType":"builder","finished":true}'
out="$(python3 -I "$TOOL" --root "$WORK/elsewhere" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 2>&1)"; rc=$?
exits "a root not named projects is measured" 0 "$rc" "$out"
check "and its project is named" $'START_BY_PROJECT\tclaude-config\truns=1\tmedian=4321' "$out"
absent "with no traceback" "Traceback" "$out"

# A transcript that is not valid UTF-8 is counted as unreadable and the report goes on.
X="$WORK/badbytes/-Users-someone-Apps-claude-config/sesseeee5555/subagents"; mkdir -p "$X"
a msg_x1a 2026-10-20T12:00:00Z 0 0 5432 > "$X/agent-x1.jsonl"
meta "$X/agent-x1.jsonl" '{"agentType":"builder","finished":true}'
printf '{"type":"user","timestamp":"2026-10-20T12:00:00Z","message":{"role":"user","content":"\377"}}\n' > "$X/agent-x2.jsonl"
out="$(python3 -I "$TOOL" --root "$WORK/badbytes" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 2>&1)"; rc=$?
exits "a transcript that is not UTF-8 does not end the report" 0 "$rc" "$out"
check "it is counted as unreadable and the other run is measured" \
  $'FILES\ttranscripts=2\toutside_window=0\tunreadable=1\tin_window_no_requests=0\tin_window_measured=1\tuntyped=0' "$out"
absent "with no traceback for it" "Traceback" "$out"
absent "and no path" "$WORK" "$out"
absent "nor the tool's own path" "/Users/" "$out"

# The FILES untyped count covers the measured runs only, so it agrees with the (untyped) TYPE row:
# a run with no type and no requests is counted once, as having no requests.
N="$WORK/noreq/-Users-someone-Apps-claude-config/sessffff6666/subagents"; mkdir -p "$N"
a msg_n1a 2026-10-20T12:00:00Z 0 0 6543 > "$N/agent-n1.jsonl"
meta "$N/agent-n1.jsonl" '{"agentType":"builder","finished":true}'
printf '{"type":"user","timestamp":"2026-10-20T12:00:00Z","message":{"role":"user","content":"invented"}}\n' > "$N/agent-n2.jsonl"
out="$(python3 -I "$TOOL" --root "$WORK/noreq" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 2>&1)"; rc=$?
exits "a run with no requests leaves the other measured" 0 "$rc" "$out"
check "an untyped run with no requests is counted as having none, not as untyped" \
  $'FILES\ttranscripts=2\toutside_window=0\tunreadable=0\tin_window_no_requests=1\tin_window_measured=1\tuntyped=0' "$out"
absent "and no untyped TYPE row is printed" $'TYPE\t(untyped)' "$out"

# An empty transcripts folder is never a clean measurement of zero.
mkdir -p "$WORK/empty"
out="$(python3 -I "$TOOL" --root "$WORK/empty" --since 2026-10-20T00:00:00 2>&1)"; rc=$?
exits "an empty projects folder exits 1" 1 "$rc" "$out"
check "and prints the FILES row with zeros" \
  $'FILES\ttranscripts=0\toutside_window=0\tunreadable=0\tin_window_no_requests=0\tin_window_measured=0\tuntyped=0' "$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
