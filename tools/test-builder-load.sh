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
. "$DIR/../payload/hooks/lib/test_locks_out.sh" || { echo "FAIL: lib/test_locks_out.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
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
mkdir -p "$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents" "$WT/bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb/subagents" "$PRIV/sesscccc3333/subagents"

# a <id> <timestamp> <input> <cache read> <cache write> [content]: one invented assistant line.
a(){ printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","role":"assistant","model":"m-one","usage":{"input_tokens":%d,"cache_read_input_tokens":%d,"cache_creation_input_tokens":%d,"output_tokens":1},"content":%s}}\n' "$2" "$1" "$3" "$4" "$5" "${6:-[]}"; }
# tool <name> <input json>: a content list holding one tool call.
tool(){ printf '[{"type":"tool_use","id":"t","name":"%s","input":%s}]' "$1" "$2"; }
instructions(){ printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"instructions"}}\n' "$1"; }
meta(){ printf '%s\n' "$2" > "${1%.jsonl}.meta.json"; }

# Builder b1, the earliest builder. Its first call reads payload/CLAUDE.md, which touches payload/
# but is not a project CLAUDE.md; its second reads the project CLAUDE.md. It reloads the
# instructions after its first request and hands back saying it stopped at the context line.
B1="$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents/agent-b1.jsonl"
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
# command after it is, and the next request jumps 20,000. Its work then passes the line, and the
# context line notice reaches it.
notice(){ printf '{"type":"attachment","timestamp":"%s","attachment":{"type":"hook_additional_context","content":"%s"}}\n' "$1" "$2"; }
B2="$WT/bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb/subagents/agent-b2.jsonl"
{
  printf '{"type":"assistant","timestamp":"2026-10-20T10:00:00Z","message":{"id":"msg_syn","role":"assistant","model":"<synthetic>","usage":{"input_tokens":0,"cache_read_input_tokens":777000,"cache_creation_input_tokens":777,"output_tokens":0},"content":[]}}\n'
  a msg_b2a 2026-10-20T10:00:01Z 0 1000 1000
  a msg_b2a 2026-10-20T10:00:02Z 0 50000 12000
  printf '{"type":"assistant", this line is not json\n'
  a msg_b2b 2026-10-20T10:00:03Z 0 50500 12000 "$(tool Bash '{"command":"git -C /r show origin/main:payload/CLAUDE.md"}')"
  a msg_b2c 2026-10-20T10:00:04Z 0 51000 12000 "$(tool Bash '{"command":"sed -n 1,20p payload/hooks/x.sh"}')"
  a msg_b2d 2026-10-20T10:00:05Z 0 71000 12000
  notice 2026-10-20T10:00:05Z "Context line (claude-config#1960): invented notice text."
  a msg_b2e 2026-10-20T10:00:06Z 0 $((LINE + 51000)) 12000 '[{"type":"text","text":"All done."}]'
} > "$B2"
meta "$B2" '{"agentType":"builder","finished":true}'

# Builder b3, in a project whose name looks private, still running. Its input counts in its load. A
# request with no tokens at all comes first and is not its starting load.
B3="$PRIV/sesscccc3333/subagents/agent-b3.jsonl"
{
  a msg_b3z 2026-10-20T10:59:59Z 0 0 0
  a msg_b3a 2026-10-20T11:00:00Z 100 55000 14900 "$(tool Edit '{"file_path":"/Users/someone/Apps/zanzibar-secret-plans/a.ts"}')"
} > "$B3"
meta "$B3" '{"agentType":"builder"}'

# General purpose g1: its brief is a list of text blocks. A Grep whose pattern names payload/ is not
# a touch; the NotebookEdit of a notebook under payload/ after it is. Its last text, not a hand
# back, names the context line without saying it stopped there.
G1="$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents/agent-g1.jsonl"
{
  printf '{"type":"user","timestamp":"2026-10-20T09:29:59Z","message":{"role":"user","content":[{"type":"text","text":"abc"},{"type":"text","text":"de"},{"type":"image"}]}}\n'
  a msg_g1a 2026-10-20T09:30:00Z 0 30000 60000 "$(tool Grep '{"pattern":"payload/","path":"/Users/someone/Apps/claude-config/src"}')"
  a msg_g1b 2026-10-20T09:30:01Z 0 31000 60000 "$(tool NotebookEdit '{"notebook_path":"/Users/someone/Apps/claude-config/payload/hooks/y.ipynb"}')"
  a msg_g1c 2026-10-20T09:30:02Z 0 39000 60000 '[{"type":"text","text":"Working near the context line now."}]'
} > "$G1"
meta "$G1" '{"agentType":"general-purpose","finished":true}'

# General purpose g2: an instructions attachment before its first request is not a reload. A Glob
# whose pattern names payload/ is a touch. The other form of the context line notice reaches it, and
# its last text says it is handing back at the line.
G2="$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents/agent-g2.jsonl"
{
  instructions 2026-10-20T09:40:00Z
  a msg_g2a 2026-10-20T09:40:01Z 0 20000 60000 "$(tool Glob '{"pattern":"payload/**/*.sh"}')"
  notice 2026-10-20T09:40:01Z "Invented: this run is past the context line."
  a msg_g2b 2026-10-20T09:40:02Z 0 24000 60000 '[{"type":"text","text":"Handing back near the context line."}]'
} > "$G2"
meta "$G2" '{"agentType":"general-purpose","finished":true}'

# Run u1 has no meta file, so its type is unknown. It starts exactly at --since, which is inside.
U1="$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents/agent-u1.jsonl"
a msg_u1a 2026-10-20T00:00:00Z 0 0 1000 > "$U1"

# Outside the window: o1 one second before --since, o2 exactly at --until.
O1="$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents/agent-o1.jsonl"
a msg_o1a 2026-10-19T23:59:59Z 0 111111 0 > "$O1"
meta "$O1" '{"agentType":"builder","finished":true}'
O2="$CC/aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa/subagents/agent-o2.jsonl"
a msg_o2a 2026-10-21T00:00:00Z 0 222222 0 > "$O2"
meta "$O2" '{"agentType":"builder","finished":true}'

run(){ python3 -I "$TOOL" --root "$P" "$@" 2>&1; }
out="$(run --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs)"; rc=$?
exits "a measured window exits 0" 0 "$rc" "$out"

check "the window is stated" $'WINDOW\tsince=2026-10-20T00:00:00\tuntil=2026-10-21T00:00:00' "$out"
check "#5949 how far back the agent records reach is stated with the result" "; the oldest record was last written " "$(grep 'agent records: ' <<< "$out")"
absent "#5949 nothing is said of Dan's own sessions, which this count never reads" "own sessions" "$out"
check "#5949 the window stated is the one asked for, to its own end" "Window asked for: 1 day, from " "$out"
mkdir -p "$P/-proj-shut/s9"
if locks_out "a folder of records that cannot be listed" "$P/-proj-shut"; then
  check "#5949 a folder of records that cannot be listed is said with the result" "1 folder of records could not be read" \
    "$(run --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00)"
fi
chmod 755 "$P/-proj-shut"; rm -rf "$P/-proj-shut"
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
check "a request with no tokens is not the starting load" $'START\tmedian=62000\tleast=60000\tmost=70000' "$out"
check "the builder brief lengths: one written as text, two with no brief" \
  $'brief_chars_median=0\tbrief_chars_least=0\tbrief_chars_most=9' "$out"
check "the general purpose brief lengths: text blocks summed, an image block not counted" \
  $'brief_chars_median=2\tbrief_chars_least=0\tbrief_chars_most=5' "$out"
# Starting loads 60000, 62000 and 70000 against brief lengths 9, 0 and 0.
check "the starting load fitted against the brief length" \
  $'START_FIT\tstart = 66000 + -666.667 x brief_chars\t(least squares over 3 runs;' "$out"
check "the starting load by model" $'START_BY_MODEL\tm-one\truns=3\tmedian=62000\tleast=60000\tmost=70000' "$out"
# b1 makes 3 requests from 60000 and b2 5 from 62000, so the starting load is read again 490000
# times out of the 874500 their requests carry.
check "the finished builder runs: requests, peaks, input total and the share that is the starting load read again" \
  $'FINISHED_RUNS\trequests_median=4\tpeak_median='"$(( (88000 + LINE + 63000) / 2 ))"$'\tpeak_most='"$((LINE + 63000))"$'\tinput_total='"$((211000 + 270500 + LINE + 63000))"$'\tstart_reread=490000\tstart_share='"$(awk -v t="$((211000 + 270500 + LINE + 63000))" 'BEGIN { printf "%.0f%%", 100 * 490000 / t }')" "$out"
# Steps between requests: b1 3000 and 25000, median 14000; b2 500, 500, 20000 and the rest,
# median 10250; b3 has one request, so 0.
check "the median of each builder run's median step from one request to the next" \
  $'runs_median_step=10250\tinstructions_reloaded_runs=1' "$out"
check "general purpose outcome: the context line named in the last text, the hand back form of stopping at it, and the notice" \
  $'OUTCOME\thanded_back=0\tcontext_line_in_report=2\tstopped_at_line_in_report=1\tcontext_notice_seen=1\twork_over_'"$LINE"$'=0\tnot_finished=0' "$out"
absent "a synthetic line is not a request" "777" "$out"
check "two lines with one id are one request, the last line's usage winning, and a malformed line is skipped" \
  $'\tclaude-config\tm-one\tfirst=62000\twrite=12000\tread=50000\treqs=5\tpeak='"$((LINE + 63000))" "$out"

check "builder growth: payload touches by Read and by shell, not by a git object path, and the project CLAUDE.md read" \
  $'GROWTH\tpayload_touch_runs=2\tpayload_jump_median=11500\tpayload_jump_most=20000\tpayload_jump_ge_20000=1\tclaude_md_read_runs=1\tclaude_md_jump_median=25000\tclaude_md_jump_most=25000\tclaude_md_jump_ge_20000=1' "$out"
check "builder reload: an instructions attachment after the first request" \
  $'instructions_reloaded_runs=1\tedit_runs=1\tedit_runs_without_claude_md_read=1\ttotal_requests_finished=8' "$out"
check "general purpose growth: a NotebookEdit and a Glob pattern touch payload/, a Grep pattern does not" \
  $'GROWTH\tpayload_touch_runs=2\tpayload_jump_median=6000\tpayload_jump_most=8000\tpayload_jump_ge_20000=0\tclaude_md_read_runs=0' "$out"
check "general purpose: an instructions attachment before the first request is not a reload" \
  $'instructions_reloaded_runs=0\tedit_runs=1\tedit_runs_without_claude_md_read=1\ttotal_requests_finished=5' "$out"

check "builder outcome: a hand back, the context line in its report, and the work over the line" \
  $'OUTCOME\thanded_back=1\tcontext_line_in_report=1\tstopped_at_line_in_report=1\tcontext_notice_seen=1\twork_over_'"$LINE"$'=1\tnot_finished=1' "$out"
check "a run read by hand agrees with the script" $'HAND_CHECK\tbuilder\tfirst run 2026-10-20T09:00\traw_first_line=60000\tscript=60000\tsame' "$out"
check "the report ends" $'\nEND' "$out"

check "the private looking project is printed as an alias" $'START_BY_PROJECT\tother-1\truns=1\tmedian=70000' "$out"
check "worktree folders of claude-config count as claude-config" $'START_BY_PROJECT\tclaude-config\truns=2\tmedian=61000' "$out"
absent "no project name other than claude-config" "zanzibar" "$out"
absent "no part of a private project name" "secret" "$out"
absent "no session id" "aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa" "$out"
absent "no session id of a worktree run" "bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb" "$out"
absent "no path" "$WORK" "$out"
absent "no transcript file name" "agent-" "$out"
absent "no home path" "/Users/" "$out"

# --since type starts at the first builder run on record, which no rewrite of the builder type file
# can move. Each case has its own transcripts folder, and HOME is a folder holding a builder type file
# whose time is set, so the file the tool would once have read is one the test controls.
# trun <root> <home> <args>: the tool against that folder with that HOME.
trun(){ local root="$1" home="$2"; shift 2; HOME="$home" python3 -I "$TOOL" --root "$root" "$@" 2>&1; }
# typefile <home> <epoch>: a builder type file in that HOME, last written at that time.
typefile(){ mkdir -p "$1/.claude/agents"; printf 'invented\n' > "$1/.claude/agents/builder.md"
  python3 -c 'import os,sys; os.utime(sys.argv[1], (int(sys.argv[2]), int(sys.argv[2])))' "$1/.claude/agents/builder.md" "$2"; }
# trans <root> <name> <timestamp> <cache write> [meta]: one run of one request; no meta, no meta file.
trans(){ local d="$1/-Users-someone-Apps-claude-config/sesstype0000/subagents"; mkdir -p "$d"
  a "msg_$2" "$3" 0 0 "$4" > "$d/agent-$2.jsonl"; [ -z "${5:-}" ] || meta "$d/agent-$2.jsonl" "$5"; }
GP='{"agentType":"general-purpose","finished":true}'; BU='{"agentType":"builder","finished":true}'

# A general purpose run, then two builder runs a day apart, then another general purpose run. The type
# file was rewritten between the two builder runs, after the first.
T="$WORK/type-told"; H="$WORK/home-late"
trans "$T" g0 2026-10-18T12:00:00Z 30000 "$GP"
trans "$T" b0 2026-10-19T12:00:00Z 40000 "$BU"
trans "$T" b1 2026-10-20T12:00:00Z 50000 "$BU"
trans "$T" g9 2026-10-20T13:00:00Z 60000 "$GP"
typefile "$H" 1792454400   # 2026-10-20T00:00:00Z
out="$(trun "$T" "$H" --since type)"; rc=$?
exits "a window from the first builder run exits 0" 0 "$rc" "$out"
check "a type file rewritten after the first builder run does not start the window: the first builder run does" \
  $'WINDOW\tsince=2026-10-19T12:00:00.000Z\tuntil=9999' "$out"
check "the first builder run on record is printed in UTC" $'BUILDER_FIRST_RUN\t2026-10-19T12:00:00.000Z UTC' "$out"
check "both builder runs are measured, the one from before the rewrite included" \
  $'TYPE\tbuilder\truns=2\tfinished=2' "$out"
check "and the runs of other types since then" $'in_window_measured=3\tuntyped=0' "$out"
absent "the type file's time is not printed as a date" "BUILDER_TYPE_WRITTEN" "$out"
absent "and no path" "$WORK" "$out"
told="$out"
rows(){ grep $'\t' <<< "$1"; }

# The same transcripts with the type file rewritten later still, and with no type file at all.
H2="$WORK/home-later"; typefile "$H2" 1793059200   # 2026-10-27T00:00:00Z
out="$(trun "$T" "$H2" --since type)"
check "a run with a type file rewritten later still printed a whole report" $'\nEND' "$out"
check "a run with a type file rewritten later printed a whole report" $'\nEND' "$told"
if [ -n "$(rows "$told")" ] && [ "$(rows "$out")" = "$(rows "$told")" ]; then pass=$((pass + 1)); else fail=$((fail + 1))
  echo "FAIL: a later rewrite of the type file changes what --since type measures"; fi
out="$(trun "$T" "$WORK/home-none" --since type)"
check "a run with no type file printed a whole report" $'\nEND' "$out"
if [ -n "$(rows "$told")" ] && [ "$(rows "$out")" = "$(rows "$told")" ]; then pass=$((pass + 1)); else fail=$((fail + 1))
  echo "FAIL: with no type file --since type measures something else"; fi

out="$(trun "$T" "$H" --since type --before-days 1)"; rc=$?
exits "the window before the first builder run exits 0" 0 "$rc" "$out"
check "--before-days measures the days before the first builder run" \
  $'WINDOW\tsince=2026-10-18T12:00:00.000Z\tuntil=2026-10-19T12:00:00.000Z' "$out"
check "and measures only the run that started then" $'START\tmedian=30000\tleast=30000\tmost=30000' "$out"
absent "and no builder run" $'TYPE\tbuilder' "$out"

# No run of another type before the first builder run: builder runs from before it may have been
# removed with older transcripts, so where they begin cannot be told.
T="$WORK/type-first"
trans "$T" b0 2026-10-19T12:00:00Z 40000 "$BU"
trans "$T" g9 2026-10-20T13:00:00Z 60000 "$GP"
out="$(trun "$T" "$H" --since type)"; rc=$?
exits "a start that cannot be told exits 1" 1 "$rc" "$out"
check "and says why, with the time to pass to measure the runs on record anyway" \
  "START NOT KNOWN: no run of another type is on record before the first builder run (2026-10-19T12:00:00.000Z UTC)" "$out"
check "and how" "pass --since 2026-10-19T12:00:00.000Z" "$out"
absent "and measures no window" "WINDOW" "$out"
absent "and prints no figure" $'TYPE\t' "$out"
out="$(trun "$T" "$H" --since type --before-days 1)"; rc=$?
exits "nor does --before-days measure from it" 1 "$rc" "$out"
absent "and it measures no window" "WINDOW" "$out"

# A run of another type comes first, but a run before the first builder run has no readable type,
# and could be an earlier builder run.
T="$WORK/type-untyped"
trans "$T" g0 2026-10-18T12:00:00Z 30000 "$GP"
trans "$T" u0 2026-10-18T18:00:00Z 35000
trans "$T" b0 2026-10-19T12:00:00Z 40000 "$BU"
out="$(trun "$T" "$H" --since type)"; rc=$?
exits "an untyped run before the first builder run exits 1" 1 "$rc" "$out"
check "and says one run could be an earlier builder run" \
  "START NOT KNOWN: 1 run whose type or start cannot be read could be a builder run from before the first one on record (2026-10-19T12:00:00.000Z UTC)" "$out"
absent "and prints no figure" $'TYPE\t' "$out"

# A transcript that cannot be read at all has no start, so it could be an earlier builder run too.
T="$WORK/type-unreadable"
trans "$T" g0 2026-10-18T12:00:00Z 30000 "$GP"
trans "$T" b0 2026-10-19T12:00:00Z 40000 "$BU"
printf '\xff\xfe not text\n' > "$T/-Users-someone-Apps-claude-config/sesstype0000/subagents/agent-x0.jsonl"
out="$(trun "$T" "$H" --since type)"; rc=$?
exits "an unreadable transcript exits 1" 1 "$rc" "$out"
check "and is counted among the runs that could be earlier builder runs" "START NOT KNOWN: 1 run whose type or start" "$out"
absent "and no path" "$WORK" "$out"

# No builder run on record at all.
T="$WORK/type-none"
trans "$T" g0 2026-10-18T12:00:00Z 30000 "$GP"
out="$(trun "$T" "$H" --since type)"; rc=$?
exits "no builder run exits 1" 1 "$rc" "$out"
check "and says so" "NO BUILDER RUN: no run of type builder is on record" "$out"
absent "and measures no window" "WINDOW" "$out"

: > "$WORK/a-file"
ln -s "$WORK/type-none" "$WORK/a-link"
while IFS='|' read -r root why; do
  out="$(python3 -I "$TOOL" --root "$WORK/$root" --since 2026-10-20T00:00:00 2>&1)"; rc=$?
  exits "a root that cannot be read exits 1 ($root)" 1 "$rc" "$out"
  check "and says which reason it was ($root)" "NO TRANSCRIPTS ROOT: $why" "$out"
  absent "and names no path ($root)" "$WORK" "$out"
done <<'ROWS'
not-there|there is no records folder at the path given
a-file|the path given is not a folder
a-link|the records folder at the path given is a link
ROWS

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

# The window edges are compared as instants, so a Z, an offset or fractional seconds on either side
# never moves a run across an edge: a run exactly at --since is inside and one exactly at --until is
# outside. Each run's starting load names it.
ED="$WORK/edges/-Users-someone-Apps-claude-config/sesshhhh8888/subagents"; mkdir -p "$ED"
edge(){ a "msg_$2" "$1" 0 0 "$2" > "$ED/agent-$2.jsonl"; meta "$ED/agent-$2.jsonl" '{"agentType":"builder","finished":true}'; }
edge 2026-10-20T00:00:00Z 1101
edge 2026-10-19T23:59:59Z 1102
edge 2026-10-20T00:00:01Z 1103
edge 2026-10-21T00:00:00Z 1104
edge 2026-10-20T23:59:59Z 1105
edge 2026-10-21T00:00:01Z 1106
edge 2026-10-19T20:00:00-04:00 1107
edge 2026-10-20T20:00:00-04:00 1108
edge 2026-10-20T23:59:59.500Z 1109
edge 2026-10-21T00:00:00.000Z 1110
edge 2026-10-19T23:59:59.999Z 1111
edge 2026-10-19T20:00:02-04:00 1112
edge_rows(){
  exits "$1: exits 0" 0 "$rc" "$out"
  check "$1: six runs inside, six outside" $'outside_window=6\tunreadable=0\tin_window_no_requests=0\tin_window_measured=6' "$out"
  check "$1: a run two seconds after --since written with an offset is inside" $'first=1112\t' "$out"
  # 1112's time sorts before 1103's as text and after it as an instant.
  check "$1: runs that do not tie are listed in the order they started (the earlier one)" \
    $'RUN\tbuilder\t2\t2026-10-20T00:00\tclaude-config\tm-one\tfirst=1103\t' "$out"
  check "$1: runs that do not tie are listed in the order they started, an offset read as its instant" \
    $'RUN\tbuilder\t3\t2026-10-19T20:00\tclaude-config\tm-one\tfirst=1112\t' "$out"
  # 1101 and 1107 start at the same instant; a tie is ordered by the row printed for each run, whose
  # time text sorts 1107's first, so the order is the same on every machine.
  check "$1: of two runs starting at the same instant, the one whose printed row sorts first is listed first" \
    $'RUN\tbuilder\t0\t2026-10-19T20:00\tclaude-config\tm-one\tfirst=1107\t' "$out"
  check "$1: and the other second" $'RUN\tbuilder\t1\t2026-10-20T00:00\tclaude-config\tm-one\tfirst=1101\t' "$out"
  check "$1: the hand check takes the first run in that same order" \
    $'HAND_CHECK\tbuilder\tfirst run 2026-10-19T20:00\traw_first_line=1107\tscript=1107\tsame' "$out"
  check "$1: a run exactly at --since is inside" $'first=1101\t' "$out"
  absent "$1: a run a second before --since is outside" $'first=1102\t' "$out"
  check "$1: a run a second after --since is inside" $'first=1103\t' "$out"
  absent "$1: a run exactly at --until is outside" $'first=1104\t' "$out"
  check "$1: a run a second before --until is inside" $'first=1105\t' "$out"
  absent "$1: a run a second after --until is outside" $'first=1106\t' "$out"
  check "$1: a run at --since written with an offset is inside" $'first=1107\t' "$out"
  absent "$1: a run at --until written with an offset is outside" $'first=1108\t' "$out"
  check "$1: a run half a second before --until is inside" $'first=1109\t' "$out"
  absent "$1: a run at --until written with fractional seconds is outside" $'first=1110\t' "$out"
  absent "$1: a run a thousandth of a second before --since is outside" $'first=1111\t' "$out"
}
out="$(python3 -I "$TOOL" --root "$WORK/edges" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs 2>&1)"; rc=$?
edge_rows "edges given bare, read as UTC"
out="$(python3 -I "$TOOL" --root "$WORK/edges" --since 2026-10-19T20:00:00-04:00 --until 2026-10-21T00:00:00.000Z --runs 2>&1)"; rc=$?
edge_rows "edges given with an offset and with Z"

# Two types with the same number of runs are printed by name, and a type's models by name, so
# neither order depends on how the folder happens to be listed. The m-two run starts first.
TI="$WORK/ties/-Users-someone-Apps-claude-config/sessiiii9999/subagents"; mkdir -p "$TI"
tie_run(){  # <name> <type> <model> <timestamp>
  a "msg_$1" "$4" 0 0 1000 | sed "s/\"m-one\"/\"$3\"/" > "$TI/agent-$1.jsonl"
  meta "$TI/agent-$1.jsonl" "{\"agentType\":\"$2\",\"finished\":true}"
}
tie_run t1 zeta-type m-one 2026-10-20T01:00:00Z
tie_run t2 alpha-type m-two 2026-10-20T02:00:00Z
tie_run t3 alpha-type m-one 2026-10-20T03:00:00Z
tie_run t4 zeta-type m-one 2026-10-20T04:00:00Z
out="$(python3 -I "$TOOL" --root "$WORK/ties" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 2>&1)"; rc=$?
exits "two types with as many runs each exit 0" 0 "$rc" "$out"
check "of two types with as many runs, the first by name is printed first" \
  $'TYPE\talpha-type' "${out%%$'TYPE\tzeta-type'*}"
check "and the other after it" $'TYPE\tzeta-type' "$out"
check "a type's models are printed by name, not in the order their runs were read" \
  $'TYPE\talpha-type\truns=2\tfinished=2\tsessions=1\tprojects=1\tmodels={\'m-one\': 1, \'m-two\': 1}' "$out"

# Two builder runs start at the same instant and print the same row, but their first assistant lines
# differ: ht2's first request is two lines with one id, the first carrying part of the usage, and
# ht1's is one line. The hand check prints that first line, so which run it takes must not depend on
# the listing: the run whose first line reads lower comes first. ht1's path sorts first.
HT="$WORK/handtie/-Users-someone-Apps-claude-config"; mkdir -p "$HT/sessllll1313/subagents" "$HT/sessmmmm1414/subagents"
a msg_ht1 2026-10-20T10:00:00Z 0 1000 9000 > "$HT/sessllll1313/subagents/agent-ht1.jsonl"
meta "$HT/sessllll1313/subagents/agent-ht1.jsonl" '{"agentType":"builder","finished":true}'
{ a msg_ht2 2026-10-20T10:00:00Z 0 100 900; a msg_ht2 2026-10-20T10:00:01Z 0 1000 9000; } > "$HT/sessmmmm1414/subagents/agent-ht2.jsonl"
meta "$HT/sessmmmm1414/subagents/agent-ht2.jsonl" '{"agentType":"builder","finished":true}'
out="$(python3 -I "$TOOL" --root "$WORK/handtie" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs 2>&1)"; rc=$?
exits "two runs printing the same row exit 0" 0 "$rc" "$out"
r0="$(printf '%s\n' "$out" | grep $'^RUN\tbuilder\t0\t' | cut -f4-)"
r1="$(printf '%s\n' "$out" | grep $'^RUN\tbuilder\t1\t' | cut -f4-)"
check "the first of two runs at one instant prints its row" $'2026-10-20T10:00\tclaude-config\tm-one\tfirst=10000\twrite=9000\tread=1000\treqs=1\t' "$r0"
check "and the second prints the very same row" "$r0" "$r1"
check "the hand check takes the run whose first line reads lower, whatever the listing" \
  $'HAND_CHECK\tbuilder\tfirst run 2026-10-20T10:00\traw_first_line=1000\tscript=10000\tDIFFERENT' "$out"

# Three runs at one instant whose rows sort 1000, 2000, 3000, the first and the last in one session
# folder and the middle one in another. A listing keeps one folder's files together, so no listing
# gives that order: only ordering by the row does, on every machine.
TT="$WORK/threetie/-Users-someone-Apps-claude-config"; mkdir -p "$TT/sessnnnn1515/subagents" "$TT/sessoooo1616/subagents"
for n in 1000 3000; do
  a "msg_tt$n" 2026-10-20T11:00:00Z 0 0 "$n" > "$TT/sessnnnn1515/subagents/agent-tt$n.jsonl"
  meta "$TT/sessnnnn1515/subagents/agent-tt$n.jsonl" '{"agentType":"builder","finished":true}'
done
a msg_tt2000 2026-10-20T11:00:00Z 0 0 2000 > "$TT/sessoooo1616/subagents/agent-tt2000.jsonl"
meta "$TT/sessoooo1616/subagents/agent-tt2000.jsonl" '{"agentType":"builder","finished":true}'
out="$(python3 -I "$TOOL" --root "$WORK/threetie" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs 2>&1)"; rc=$?
exits "three runs at one instant exit 0" 0 "$rc" "$out"
check "of three runs at one instant, the one whose row sorts first is listed first" \
  $'RUN\tbuilder\t0\t2026-10-20T11:00\tclaude-config\tm-one\tfirst=1000\t' "$out"
check "the one in the other session folder, whose row sorts second, is listed second" \
  $'RUN\tbuilder\t1\t2026-10-20T11:00\tclaude-config\tm-one\tfirst=2000\t' "$out"
check "and the one whose row sorts last is listed last" \
  $'RUN\tbuilder\t2\t2026-10-20T11:00\tclaude-config\tm-one\tfirst=3000\t' "$out"

# A run belongs to the window by its FIRST timestamped line, whatever its later lines say: sp1 starts
# inside and runs past --until, sp2 starts before --since and runs into the window. sp1's first line
# carries input tokens, which the hand check must count as the script does.
SP="$WORK/span/-Users-someone-Apps-claude-config/sessjjjj0000/subagents"; mkdir -p "$SP"
{ a msg_sp1a 2026-10-20T23:59:58Z 300 0 2200; a msg_sp1b 2026-10-21T00:00:05Z 0 0 2600; } > "$SP/agent-sp1.jsonl"
meta "$SP/agent-sp1.jsonl" '{"agentType":"builder","finished":true}'
{ a msg_sp2a 2026-10-19T23:59:50Z 0 0 2700; a msg_sp2b 2026-10-20T00:00:10Z 0 0 2800; } > "$SP/agent-sp2.jsonl"
meta "$SP/agent-sp2.jsonl" '{"agentType":"builder","finished":true}'
out="$(python3 -I "$TOOL" --root "$WORK/span" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs 2>&1)"; rc=$?
exits "runs spanning an edge exit 0" 0 "$rc" "$out"
check "a run starting inside and ending after --until is inside, and one starting before --since is outside" \
  $'outside_window=1\tunreadable=0\tin_window_no_requests=0\tin_window_measured=1' "$out"
check "the run inside is the one whose first line is inside, dated by that line" \
  $'RUN\tbuilder\t0\t2026-10-20T23:59\tclaude-config\tm-one\tfirst=2500\t' "$out"
absent "the run whose later lines fall inside stays outside" $'first=2700\t' "$out"
check "the hand check counts the first line's input tokens" \
  $'HAND_CHECK\tbuilder\tfirst run 2026-10-20T23:59\traw_first_line=2500\tscript=2500\tsame' "$out"

out="$(python3 -I "$TOOL" --root "$WORK/edges" --since garbage 2>&1)"; rc=$?
exits "a --since that is not a time exits 2" 2 "$rc" "$out"
check "and says what it takes" "take a date and time" "$out"
absent "and measures nothing" "WINDOW" "$out"

# Lines and files of a shape the tool does not expect are skipped or counted, the report goes on,
# and nothing printed, on either stream, names a path, a project folder or a session id.
SH_PROJ="-Users-someone-Apps-zanzibar-secret-plans"
SH_SESS="sessgggg7777"
# shape_run <name> <meta json, or none>: $WORK/next.jsonl becomes one transcript in a project whose
# name looks private; the tool's output is left in $out and its exit in $rc, so it is never called
# at the end of a pipe, whose subshell would keep them.
shape_run(){
  local d="$WORK/shape-$1/$SH_PROJ/$SH_SESS/subagents"
  mkdir -p "$d"; mv "$WORK/next.jsonl" "$d/agent-s1.jsonl"
  [ "$2" = none ] || printf '%s\n' "$2" > "$d/agent-s1.meta.json"
  out="$(python3 -I "$TOOL" --root "$WORK/shape-$1" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs 2>&1)"; rc=$?
}
no_leak(){
  exits "$1: the report goes on and exits as a clean run does" 0 "$rc" "$out"
  absent "$1: no home path" "/Users" "$out"
  absent "$1: no fixture root" "$WORK" "$out"
  absent "$1: no project folder name" "zanzibar" "$out"
  absent "$1: no session id" "$SH_SESS" "$out"
  absent "$1: no traceback" "Traceback" "$out"
}
good_a(){ a msg_s1 2026-10-20T08:00:00Z 0 0 1000; }
good_b(){ a msg_s2 2026-10-20T08:00:02Z 0 0 3000; }
TWO=$'\tfirst=1000\twrite=1000\tread=0\treqs=2\tpeak=3000'
BUILDER='{"agentType":"builder","finished":true}'
bad_req(){ printf '{"type":"assistant","timestamp":%s,"message":{"id":%s,"role":"assistant","model":%s,"usage":%s,"content":[]}}\n' "$1" "$2" "$3" "$4"; }
OKU='{"input_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":5000}'

{ good_a; printf '[1, 2]\n'; good_b; } > "$WORK/next.jsonl"; shape_run list "$BUILDER"
check "a line that is a JSON list is skipped" "$TWO" "$out"; no_leak "a JSON list line"
{ good_a; printf '7\n'; good_b; } > "$WORK/next.jsonl"; shape_run number "$BUILDER"
check "a line that is a JSON number is skipped" "$TWO" "$out"; no_leak "a JSON number line"
{ good_a; printf '"just text"\n'; good_b; } > "$WORK/next.jsonl"; shape_run string "$BUILDER"
check "a line that is a JSON string is skipped" "$TWO" "$out"; no_leak "a JSON string line"
{ good_a; printf '{"type":"attachment","timestamp":"2026-10-20T08:00:01Z","attachment":["instructions"]}\n'; good_b; } > "$WORK/next.jsonl"; shape_run attachment "$BUILDER"
check "an attachment that is a list is skipped, not read as a reload" $'instructions_reloaded_runs=0' "$out"
check "and the requests around it are measured" "$TWO" "$out"; no_leak "an attachment list"
{ good_a; bad_req '"2026-10-20T08:00:01Z"' '"msg_bad"' '"m-one"' '[1, 2]'; good_b; } > "$WORK/next.jsonl"; shape_run usage "$BUILDER"
check "a request whose usage is a list is skipped" "$TWO" "$out"; no_leak "a usage list"
{ good_a; bad_req '"2026-10-20T08:00:01Z"' '["msg_bad"]' '"m-one"' "$OKU"; good_b; } > "$WORK/next.jsonl"; shape_run id "$BUILDER"
check "a request whose message id is a list is skipped" "$TWO" "$out"; no_leak "a message id list"
{ bad_req 1792483200 '"msg_bad"' '"m-one"' "$OKU"; good_a; good_b; } > "$WORK/next.jsonl"; shape_run timestamp "$BUILDER"
check "a line whose timestamp is a number is skipped, and the run starts at the next" \
  $'\t2026-10-20T08:00\tother-1\tm-one\tfirst=1000\twrite=1000\tread=0\treqs=2\tpeak=3000' "$out"; no_leak "a numeric timestamp"
{ good_a; bad_req '"2026-10-20T08:00:01Z"' '"msg_bad"' '["m-one"]' "$OKU"; good_b; } > "$WORK/next.jsonl"; shape_run model "$BUILDER"
check "a request whose model is a list is skipped" "$TWO" "$out"; no_leak "a model list"
{ good_a; bad_req '"2026-10-20T08:00:01Z"' '"msg_bad"' '"m-one"' '{"input_tokens":[5]}'; good_b; } > "$WORK/next.jsonl"; shape_run tokens "$BUILDER"
check "a request whose token count is a list is skipped" "$TWO" "$out"; no_leak "a token count list"
{ good_a; a msg_s3 2026-10-20T08:00:01Z 0 0 2000 '[{"type":"text","text":5}]'; good_b; } > "$WORK/next.jsonl"; shape_run text "$BUILDER"
check "text that is a number is read as no text, and its request still counts" \
  $'\tfirst=1000\twrite=1000\tread=0\treqs=3\tpeak=3000' "$out"; no_leak "a numeric text"
{ printf '{"type":"user","timestamp":"2026-10-20T07:59:59Z","message":{"role":"user","content":[{"type":"text","text":5},{"type":"text","text":"abcd"}]}}\n'; good_a; good_b; } > "$WORK/next.jsonl"; shape_run brief "$BUILDER"
check "brief text that is a number counts no characters" \
  $'brief_chars_median=4\tbrief_chars_least=4\tbrief_chars_most=4' "$out"; no_leak "a numeric brief text"
{ good_a; good_b; } > "$WORK/next.jsonl"; shape_run metalist '["builder"]'
check "a meta file holding a list leaves the run untyped" $'TYPE\t(untyped)\truns=1' "$out"
check "and counted as untyped" $'in_window_measured=1\tuntyped=1' "$out"; no_leak "a meta list"
{ good_a; good_b; } > "$WORK/next.jsonl"; shape_run metastring '"builder"'
check "a meta file holding a string leaves the run untyped" $'TYPE\t(untyped)\truns=1' "$out"
check "and counted as untyped" $'in_window_measured=1\tuntyped=1' "$out"; no_leak "a meta string"
# JSON nested deeper than the parser's recursion limit, first in the file so both reads meet it.
DEEP="$(python3 -I -c 'print("[" * 200000 + "]" * 200000)')"
{ printf '%s\n' "$DEEP"; good_a; good_b; } > "$WORK/next.jsonl"; shape_run deepline "$BUILDER"
check "a line nested too deep to parse is skipped" "$TWO" "$out"
check "and the hand check reads past it" $'raw_first_line=1000\tscript=1000\tsame' "$out"; no_leak "a line nested too deep"
{ good_a; good_b; } > "$WORK/next.jsonl"; shape_run deepmeta "$DEEP"
check "a meta file nested too deep to parse leaves the run untyped" $'TYPE\t(untyped)\truns=1' "$out"
check "and counted as untyped" $'in_window_measured=1\tuntyped=1' "$out"; no_leak "a meta nested too deep"

# A request with no model beside runs that have one is printed under a fixed label.
NM="$WORK/nomodel/-Users-someone-Apps-claude-config/sesskkkk1212/subagents"; mkdir -p "$NM"
a msg_nm1 2026-10-20T09:00:00Z 0 0 4000 > "$NM/agent-nm1.jsonl"; meta "$NM/agent-nm1.jsonl" "$BUILDER"
bad_req '"2026-10-20T10:00:00Z"' '"msg_nm2"' 'null' "$OKU" > "$NM/agent-nm2.jsonl"; meta "$NM/agent-nm2.jsonl" "$BUILDER"
out="$(python3 -I "$TOOL" --root "$WORK/nomodel" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 --runs 2>&1)"; rc=$?
exits "a run with no model beside one with a model exits 0" 0 "$rc" "$out"
check "its model is counted under a fixed label" $'models={\'(no model)\': 1, \'m-one\': 1}' "$out"
check "and its starting load is reported under that label" $'START_BY_MODEL\t(no model)\truns=1\tmedian=5000' "$out"
check "and its row names it so" $'RUN\tbuilder\t1\t2026-10-20T10:00\tclaude-config\t(no model)\tfirst=5000\t' "$out"
check "and the report ends" $'\nEND' "$out"

# A transcript removed after its first read and before the hand check reads it again is counted as
# unreadable, and the other run is still measured.
{ good_a; good_b; } > "$WORK/next.jsonl"; shape_run vanish "$BUILDER"
V="$WORK/shape-vanish/$SH_PROJ/$SH_SESS/subagents"
a msg_v1 2026-10-20T09:00:00Z 0 0 7000 > "$V/agent-s2.jsonl"; meta "$V/agent-s2.jsonl" "$BUILDER"
# patched <exception to raise, or empty> <tool arguments>: runs the tool's entry point with its
# reader wrapped, so agent-s1 is removed right after its first read, or the given exception raised.
patched(){ python3 -I -B -c '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("builder_load", sys.argv[1])
bl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bl)
real, boom = bl.read_run, sys.argv[2]
def wrapped(p):
    if boom:
        raise LookupError(boom)
    r = real(p)
    if os.path.basename(p) == "agent-s1.jsonl":
        os.remove(p)
    return r
bl.read_run = wrapped
sys.exit(bl.run_cli(sys.argv[3:]))
' "$TOOL" "$@"; }
out="$(patched "" --root "$WORK/shape-vanish" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 2>&1)"; rc=$?
check "a transcript gone before the hand check is counted as unreadable, the other measured" \
  $'FILES\ttranscripts=2\toutside_window=0\tunreadable=1\tin_window_no_requests=0\tin_window_measured=1\tuntyped=0' "$out"
check "and the hand check reads the run still there" $'raw_first_line=7000\tscript=7000\tsame' "$out"
no_leak "a transcript removed mid run"

# An error of a kind nobody foresaw ends the run with one fixed line, never a traceback or a path.
out="$(patched "/Users/someone/zanzibar/$SH_SESS" --root "$WORK/shape-vanish" --since 2026-10-20T00:00:00 2>&1)"; rc=$?
exits "an unforeseen error exits 2" 2 "$rc" "$out"
check "and says only the kind of error" "builder-load: stopped on an error of kind LookupError" "$out"
absent "with no home path" "/Users" "$out"
absent "and no session id" "$SH_SESS" "$out"
absent "and no traceback" "Traceback" "$out"
# Standard output saved to a file must not read as a whole report missing only its END.
so="$(patched "/Users/someone/zanzibar/$SH_SESS" --root "$WORK/shape-vanish" --since 2026-10-20T00:00:00 2>/dev/null)"
check "a stopped report says so on the last line of standard output too" \
  $'STOPPED\tnot a whole report: stopped on an error of kind LookupError before END' "${so##*$'\n'}"

# Below Python 3.11 a time ending in Z does not parse, which would put every run outside the window
# and read as an honest empty one, so the tool refuses to start. pretend <version> <args> runs it as
# its own main program with the version it reads replaced, so this needs no old Python installed.
pretend(){ python3 -I -B -c '
import runpy, sys
sys.version_info = tuple(int(x) for x in sys.argv[1].split(".")) + ("final", 0)
tool = sys.argv[2]
sys.argv = [tool] + sys.argv[3:]
runpy.run_path(tool, run_name="__main__")
' "$@"; }
so="$(pretend 3.10.14 "$TOOL" --root "$P" --since 2026-10-20T00:00:00 --runs 2>/dev/null)"; rc=$?
exits "Python 3.10 is refused with its own exit code" 3 "$rc" "$so"
exits "and nothing is printed on standard output" 0 "${#so}" "$so"
se="$(pretend 3.10.14 "$TOOL" --root "$P" --since 2026-10-20T00:00:00 --runs 2>&1 >/dev/null)"
check "and one line on standard error names the version needed and the version found" \
  "builder-load: needs Python 3.11 or newer, and this is Python 3.10.14" "$se"
out="$(pretend 3.10.14 "$TOOL" --root "$P" --since garbage 2>&1)"; rc=$?
exits "the refusal comes before even the arguments are read" 3 "$rc" "$out"
out="$(pretend 3.11.0 "$TOOL" --root "$P" --since 2026-10-20T00:00:00 --until 2026-10-21T00:00:00 2>&1)"; rc=$?
exits "Python 3.11.0 runs" 0 "$rc" "$out"
check "and measures the window" $'in_window_measured=6\tuntyped=1' "$out"
out="$(python3 -I "$TOOL" --help 2>&1)"
check "the help names the exit code for an old Python" "3 Python older than 3.11" "$out"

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
