#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so the row that waits for the full pipe cannot run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if ! command -v node >/dev/null 2>&1; then
  echo "SUITE-UNMEASURED node is not installed, so the count could not be run"
  exit 0
fi
pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has(){ case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "wanted: $3 / got: $2" ;; esac; }
lacks(){ case "$2" in *"$3"*) check "$1" "must not hold: $3 / got: $2" ;; *) check "$1" ok ;; esac; }
TOOL="$DIR/suite-run-count.ts"
made="$(mktemp -d "${TMPDIR:-/tmp}/suite-run-count.XXXXXX")" || exit 1
[ -n "$made" ] && [ -d "$made" ] || exit 1
W="$(cd "$made" && pwd -P)" || exit 1
[ -n "$W" ] || exit 1
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/repo/.git" "$W/repo/tools" "$W/other/.git" "$W/other/tools" "$W/projects/one/s1/subagents" "$W/empty"
printf 'true\n' > "$W/repo/tools/test-a.sh"
printf 'true\n' > "$W/repo/tools/test-b.sh"
printf 'true\n' > "$W/repo/tools/build.sh"
printf 'true\n' > "$W/other/tools/test-c.sh"
printf 'true\n' > "$W/repo/tools/test-locked.sh"
chmod 000 "$W/repo/tools/test-locked.sh"

python3 - "$W" <<'PY'
import json, sys
w = sys.argv[1]
repo = w + "/repo"
IN, OLD = "2026-12-20T12:00:00.000Z", "2026-12-01T12:00:00.000Z"
HELD = "Blocked: app/page.tsx changes how the screen looks, and issue #1 in repo has no design round Dan has settled, nor his word to skip one."
def call(i, command, at=IN, error=None, cwd=repo):
    use = {"type": "assistant", "timestamp": at, "cwd": cwd, "message": {"content": [{"type": "tool_use", "name": "Bash", "id": i, "input": {"command": command}}]}}
    result = {"type": "tool_result", "tool_use_id": i, "content": [{"type": "text", "text": error or "ok"}]}
    if error:
        result["is_error"] = True
    return [json.dumps(use), json.dumps({"type": "user", "timestamp": at, "cwd": cwd, "message": {"content": [result]}})]
lines = []
lines += call("c1", "bash tools/test-a.sh")
def copy(i, command):
    return json.dumps({"type": "api-request-blob", "hash": "h" + i, "message": {"role": "assistant", "content": [{"type": "tool_use", "name": "Bash", "id": i, "input": {"command": command}}]}})
c2 = call("c2", "bash tools/test-a.sh && bash tools/test-b.sh 2>&1 | tail -3", error=HELD)
lines += [c2[0], copy("c2", "bash tools/test-a.sh && bash tools/test-b.sh 2>&1 | tail -3"), c2[1], copy("c1", "bash tools/test-a.sh")]
lines += call("c3", "bash tools/build.sh")
lines += call("c4", "timeout 60 bash tools/test-a.sh")
lines += call("c5", "bash ../other/tools/test-c.sh")
lines += call("c6", "bash tools/test-gone.sh")
lines += call("c7", "bash tools/test-a.sh", at=OLD)
lines += call("c8", "ls", error="Blocked by the push gate: nothing to do with a design round")
lines += call("c9", "printf x > app/page.tsx", error=HELD)
lines += call("c10", "bash tools/test-gone.sh 2>&1 | tail -2", error=HELD)
PLUGINS = "Permission to use Bash denied by plugins area-check, collision-guard, design-round-guard, cc-plugin-privacy: "
lines += call("c11", "bash tools/test-a.sh", error=PLUGINS + "The area check held this Bash command, which writes a file whose name cannot be read before it runs.")
lines += call("c12", "bash tools/test-b.sh", error=PLUGINS + HELD)
lines += call("c13", 'for t in tools/test-a.sh tools/test-b.sh; do bash "$t"; done')
lines += call("c14", "cp tools/build.sh tools/test-b.sh && bash tools/test-b.sh", error=HELD)
lines += call("c15", "bash tools/test-a.sh", error="Exit code 1\nFAIL: the design round guard held a call it should have passed\nSUITE-RESULT passed=3 failed=1")
lines += call("c16", "bash tools/test-b.sh", error=PLUGINS + "app/page.tsx was changed while the test suite ran. The design round guard compares the checkout before and after the run. Blocked: app/page.tsx changes how the screen looks, and issue #1 in repo has no design round Dan has settled, nor his word to skip one.")
lines += call("c17", "ls", error="<tool_use_error>" + HELD + "</tool_use_error>")
lines += call("c18", "ls", error="<tool_use_error>app/page.tsx was changed while the test suite ran. The design round guard compares the checkout before and after the run. " + HELD + "</tool_use_error>")
lines.append("not json at all, with \"Bash\" in it")
open(w + "/projects/one/s1.jsonl", "w").write("\n".join(lines) + "\n")
open(w + "/projects/one/s1/subagents/agent-1.jsonl", "w").write("\n".join(call("a1", "cd tools && ./test-b.sh")) + "\n")
import os
os.makedirs(w + "/twice/one", exist_ok=True)
first = call("d1", "bash tools/test-a.sh") + call("d2", "bash tools/test-b.sh", error=HELD) + call("d3", "bash tools/test-gone.sh", error=HELD)
cut = call("d4", "bash tools/test-a.sh 2>&1 | tail -3", error=HELD)
open(w + "/twice/one/a.jsonl", "w").write("\n".join(first + [cut[0]]) + "\n")
open(w + "/twice/one/b.jsonl", "w").write("\n".join(first + cut + call("d5", "ls")) + "\n")
os.makedirs(w + "/locked/one", exist_ok=True)
locked = call("n1", "bash tools/test-locked.sh") + call("n2", "bash tools/test-locked.sh 2>&1 | tail -3", error=HELD) + call("n3", "bash tools/test-a.sh")
open(w + "/locked/one/s1.jsonl", "w").write("\n".join(locked) + "\n")
open(w + "/locked/one/s2.jsonl", "w").write("\n".join(call("n4", "bash tools/test-a.sh")) + "\n")
os.chmod(w + "/locked/one/s2.jsonl", 0)
os.makedirs(w + "/singular/one", exist_ok=True)
ONE_PLUGIN = "Permission to use Bash denied by plugin design-round-guard: "
open(w + "/singular/one/s1.jsonl", "w").write("\n".join(call("p1", "bash tools/test-a.sh", error=ONE_PLUGIN + HELD) + call("p2", "bash tools/test-b.sh", error=PLUGINS + HELD) + call("p3", "bash tools/test-a.sh", error=ONE_PLUGIN + "The area check held this Bash command.")) + "\n")
os.makedirs(w + "/dangling/one/s1", exist_ok=True)
open(w + "/dangling/one/s1.jsonl", "w").write("\n".join(call("g1", "ls")) + "\n")
os.symlink(w + "/dangling/nowhere.jsonl", w + "/dangling/one/s2.jsonl")
os.symlink(w + "/dangling/nowhere", w + "/dangling/two")
os.symlink(w + "/dangling/one/s1/subagents", w + "/dangling/one/s1/subagents")
os.makedirs(w + "/loops/one", exist_ok=True)
loops = call("l1", 'for t in tools/test-a.sh; do bash "$t"; echo "exit $?"; done')
loops += call("l2", 'for t in tools/test-a.sh tools/test-b.sh; do echo "== $t"; bash "$t"; echo "exit $?"; done', error=HELD)
loops += call("l3", 'for t in tools/test-a.sh; do echo "== $t"; bash "$t"; done')
loops += call("l4", 'for t in tools/test-gone.sh; do bash "$t"; echo "exit $?"; done', error=HELD)
loops += call("l5", 'for t in tools/test-a.sh; do cp tools/build.sh "$t"; bash "$t"; echo "exit $?"; done', error=HELD)
open(w + "/loops/one/s1.jsonl", "w").write("\n".join(loops) + "\n")
flow = w + "/flow/one/s1/subagents"
os.makedirs(flow + "/workflows/r1", exist_ok=True)
open(flow + "/agent-1.jsonl", "w").write("\n".join(call("f1", "ls")) + "\n")
open(flow + "/workflows/r1/agent-2.jsonl", "w").write("\n".join(call("f2", "bash tools/test-a.sh", error=HELD)) + "\n")
open(flow + "/workflows/r1/journal.jsonl", "w").write("\n".join(call("f3", "bash tools/test-b.sh")) + "\n")
PY
[ $? -eq 0 ] && check "the made up session records were written" ok || check "the made up session records were written" "python3 failed"

UNTIL="2026-12-29T00:00:00Z"
out="$(node "$TOOL" --projects "$W/projects" --until "$UNTIL" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a folder of session records is counted, exit 0" ok || check "a folder of session records is counted, exit 0" "exit=$code out=${out:0:400}"
has "the main session's record and the subagent's are both read" "$out" "2 session records changed in the 14 days"
has "every Bash call in the window is counted once, the one before it left out, with the guard's refusals" "$out" "Bash calls in the window: 18 (1 by subagents); the design round guard refused 6 of them."
has "a plain run by bash, two on one line, one by its own path after a cd and a loop over test files the call names are the calls that get the check" "$out" "get the check afterward: 8 (1 by subagents), running 10 test files in all."
has "a refused call that ran a test file plainly is a hold that can go away, and another guard's hold that only lists the design round guard among the plugins asked is not one" "$out" "the holds that can go away: 2."
has "a loop over test files is said to be counted" "$out" "A loop over test files the call names is counted"
has "a test file gone from the disk is said with how many of those calls were refused, never counted as no test file" "$out" "2 calls in the shape of a plain run whose test file is gone from the disk now, of which the design round guard refused 1"
has "a copy of a call kept in a request record is no call: it is not counted, and it does not hide the call it copies" "$out" "0 with no time recorded"
lacks "no command and no line reference is printed without --where" "$out" "s1.jsonl"
lacks "and no file name of a suite" "$out" "test-a.sh"

out="$(node "$TOOL" --projects "$W/projects" --until "$UNTIL" --where 2>&1)"
has "--where names the refused call by its record and line" "$out" "  one/s1.jsonl line 3"
has "and a refused call whose test file is gone, marked so" "$out" "  one/s1.jsonl line 21 (test file gone now)"
has "and the guard's own refusal behind the list of plugins asked" "$out" "  one/s1.jsonl line 25"
lacks "and never the area check's hold" "$out" "  one/s1.jsonl line 23"
lacks "a refused line that writes the test file it runs is no plain run, so its hold stays" "$out" "  one/s1.jsonl line 29"
has "and the count of holds that go away is the same without it" "$out" "the holds that can go away: 2."
lacks "and never the command" "$out" "test-a.sh"

has "with no call copied into a second record, none is said as skipped" "$out" "Repeats skipped: 0 calls"

out="$(node "$TOOL" --projects "$W/twice" --until "$UNTIL" --where 2>&1)"
has "a call a resumed session copied into a second record is counted once" "$out" "Bash calls in the window: 5 (0 by subagents); the design round guard refused 3 of them."
has "and once among the plain runs" "$out" "get the check afterward: 3 (0 by subagents), running 3 test files in all."
has "and once among the holds that can go away, a call cut off in the first record and refused in the second included" "$out" "the holds that can go away: 2."
has "and once among the calls whose test file is gone" "$out" "1 calls in the shape of a plain run whose test file is gone from the disk now, of which the design round guard refused 1"
has "and the output says how many repeats were skipped" "$out" "Repeats skipped: 4 calls"
has "--where lists the refused call where it was first read" "$out" "  one/a.jsonl line 3"
lacks "and never its copy" "$out" "  one/b.jsonl line 3"
has "and the refused call whose test file is gone, once" "$out" "  one/a.jsonl line 5 (test file gone now)"
lacks "and never its copy either" "$out" "  one/b.jsonl line 5"
has "and the call cut off in the first record, where its refusal was read" "$out" "  one/b.jsonl line 7"

out="$(node "$TOOL" --projects "$W/flow" --until "$UNTIL" --where 2>&1)"
has "a record a workflow's agent wrote, below a folder of its own, is read, and the workflow's journal beside it is not" "$out" "suite-run-count: 2 session records changed in the 14 days to"
has "and its call is counted as a subagent's, with the guard's refusal" "$out" "Bash calls in the window: 2 (2 by subagents); the design round guard refused 1 of them."
has "and --where names it by its whole place" "$out" "  one/s1/subagents/workflows/r1/agent-2.jsonl line 1"

out="$(node "$TOOL" --projects "$W/singular" --until "$UNTIL" --where 2>&1)"
has "a refusal Claude Code words for one plugin is read as the guard's, as one worded for several is, and another guard's is not" "$out" "Bash calls in the window: 3 (0 by subagents); the design round guard refused 2 of them."
has "and both are holds that can go away" "$out" "the holds that can go away: 2."
has "and --where names the one worded for one plugin" "$out" "  one/s1.jsonl line 1"

out="$(node "$TOOL" --projects "$W/loops" --until "$UNTIL" --where 2>&1)"
has "the five loop calls are read, three of them refused" "$out" "Bash calls in the window: 5 (0 by subagents); the design round guard refused 3 of them."
has "a loop whose body prints how the run ended, which the guard fills in itself and leaves unread, is a plain run, and a loop that prints its word is counted once though both readings find it" "$out" "get the check afterward: 3 (0 by subagents), running 4 test files in all."
has "and a refused one of them is a hold that can go away" "$out" "the holds that can go away: 1."
has "and --where names it" "$out" "  one/s1.jsonl line 3"
has "and such a loop over a test file gone from the disk is said as gone, with its refusal" "$out" "1 calls in the shape of a plain run whose test file is gone from the disk now, of which the design round guard refused 1"
lacks "and a loop whose body copies onto its word is no plain run and no hold that can go away" "$out" "  one/s1.jsonl line 9"

out="$(node "$TOOL" --projects "$W/dangling" --until "$UNTIL" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a link to nothing among the projects, the records and a session's agents stops no count, exit 0" ok || check "a link to nothing among the projects, the records and a session's agents stops no count, exit 0" "exit=$code out=${out:0:400}"
has "the record beside the links is read" "$out" "suite-run-count: 1 session records changed in the 14 days to"
has "and each link, which could be a record or a folder of them, is said as one more that could not be read" "$out" "read in $W/dangling, 3 more could not be read."
has "and the call of the record beside them is counted" "$out" "Bash calls in the window: 1 (0 by subagents)"

out="$(node "$TOOL" --projects "$W/locked" --until "$UNTIL" --where 2>&1)"
if [ -r "$W/repo/tools/test-locked.sh" ]; then
  echo "SUITE-PART-UNMEASURED this user reads a file with no read permission, so the case of a test file that cannot be read, which the guard reads in full, was not measured"
else
  has "a plain run of a test file whose text cannot be read is not counted as left unread" "$out" "get the check afterward: 1 (0 by subagents), running 1 test files in all."
  has "and is counted as read in full as before" "$out" "Read in full as before: 2 calls"
  has "and the count says why and how many were refused" "$out" "whose text names the plugin store or the design round guard's record, or could not be read, of which the design round guard refused 1"
  has "and its refusal is no hold that can go away" "$out" "the holds that can go away: 0."
  has "--where names it by its record and line, marked as read in full" "$out" "  one/s1.jsonl line 3 (test file read in full)"
  has "a session record that cannot be read is not counted among those read" "$out" "suite-run-count: 1 session records changed in the 14 days to"
  has "and is said as one more that could not be read" "$out" ", 1 more could not be read."
  has "and none of its calls is counted" "$out" "Bash calls in the window: 3 (0 by subagents)"
fi
mkdir -p "$W/shut/projects/one" "$W/shut/repo/.git" "$W/shut/repo/tools"
printf 'true\n' > "$W/shut/repo/tools/test-a.sh"
printf '{"type": "assistant", "timestamp": "2026-12-20T12:00:00.000Z", "cwd": "%s", "message": {"content": [{"type": "tool_use", "name": "Bash", "id": "u1", "input": {"command": "bash tools/test-a.sh"}}]}}\n' "$W/shut/repo" > "$W/shut/projects/one/s1.jsonl"
chmod 000 "$W/shut/repo/tools"
if [ -e "$W/shut/repo/tools/test-a.sh" ]; then
  echo "SUITE-PART-UNMEASURED this user looks into a folder with no permission, so the case of a test file that cannot be looked at was not measured"
else
  out="$(node "$TOOL" --projects "$W/shut/projects" --until "$UNTIL" 2>&1)"
  has "a test file that is there and cannot be looked at is not said as gone" "$out" "Not judged: 0 calls in the shape of a plain run whose test file is gone"
  has "and is said as one the count could not judge" "$out" "1 the reader failed on or whose test file could not be looked at"
fi
chmod 755 "$W/shut/repo/tools"
out="$(node "$TOOL" --projects "$W/projects" --until "$UNTIL" 2>&1)"
has "where no test file names either, none is said as read in full" "$out" "Read in full as before: 0 calls"

out="$(node "$TOOL" --projects "$W/projects" --until "$UNTIL" --days 40 2>&1)"
has "a longer window takes in the older call" "$out" "Bash calls in the window: 19 (1 by subagents)"
has "which is a plain run too" "$out" "get the check afterward: 9 (1 by subagents), running 11 test files in all."

out="$(node "$TOOL" --projects "$W/projects" --until "2026-12-10T00:00:00Z" 2>&1)"
has "a window that ends before the calls counts only the one inside it" "$out" "Bash calls in the window: 1 (0 by subagents)"

out="$(node "$TOOL" --projects "$W/none" 2>&1)"; code=$?
[ "$code" -eq 3 ] && check "a folder that cannot be read exits 3" ok || check "a folder that cannot be read exits 3" "exit=$code"
has "and says nothing was counted" "$out" "so nothing was counted."
out="$(node "$TOOL" --sideways 2>&1)"; code=$?
[ "$code" -eq 2 ] && check "an argument it does not know exits 2" ok || check "an argument it does not know exits 2" "exit=$code"
has "and says which" "$out" '"--sideways" is not understood'
has "and the usage says --where lists refused plain runs and refused calls in that shape whose test file is gone or is read in full" "$out" "adds one line for each refused call that ran a test file plainly, and each refused call in that shape whose test file is gone or is read in full: the record's file and line, never the command."
ln -s "$TOOL" "$W/linked-count.ts"
out="$(node "$W/linked-count.ts" --projects "$W/projects" --until "$UNTIL" 2>&1)"
has "run through a link of another name, the tool still counts" "$out" "Bash calls in the window: 18"
python3 - "$W" <<'PY'
import json, sys
w = sys.argv[1]
HELD = "Blocked: app/page.tsx changes how the screen looks, and issue #1 in repo has no design round Dan has settled, nor his word to skip one."
lines = []
for n in range(4000):
    i = "m%d" % n
    lines.append(json.dumps({"type": "assistant", "timestamp": "2026-12-20T12:00:00.000Z", "cwd": w + "/repo", "message": {"content": [{"type": "tool_use", "name": "Bash", "id": i, "input": {"command": "bash tools/test-a.sh"}}]}}))
    lines.append(json.dumps({"type": "user", "timestamp": "2026-12-20T12:00:00.000Z", "cwd": w + "/repo", "message": {"content": [{"type": "tool_result", "tool_use_id": i, "is_error": True, "content": [{"type": "text", "text": HELD}]}]}}))
import os
os.makedirs(w + "/many/one", exist_ok=True)
open(w + "/many/one/s1.jsonl", "w").write("\n".join(lines) + "\n")
PY
unread_in_pipe(){ python3 -I -c 'import array, fcntl, sys, termios
held = array.array("i", [0])
fcntl.ioctl(0, termios.FIONREAD, held)
sys.exit(held[0] < int(sys.argv[1]))' "$1"; }
listed="$({ node "$TOOL" --projects "$W/many" --until "$UNTIL" --where 2>/dev/null; : > "$W/many.ended"; } | {
  hang_wait 'unread_in_pipe 16384'
  window_wait 1 '[ -e "$W/many.ended" ]'; ended=$?
  arrived="$(grep -c 's1.jsonl line')"
  if [ "$ended" = 1 ]; then printf '%s' "$arrived"; else printf '%s, and the tool ended with its list unread' "$arrived"; fi
})"
[ "$listed" = 4000 ] && check "a long --where list read slowly through a pipe arrives whole" ok || check "a long --where list read slowly through a pipe arrives whole" "wanted 4000 lines, got $listed"

if [ -z "${SUITE_RUN_COUNT_INNER:-}" ]; then
  mkdir -p "$W/stub" "$W/stand"
  printf '#!/bin/sh\nexit 1\n' > "$W/stub/mktemp"
  chmod +x "$W/stub/mktemp"
  : > "$W/stand/keep"
  (cd "$W/stand" && SUITE_RUN_COUNT_INNER=1 PATH="$W/stub:$PATH" bash "$DIR/test-suite-run-count.sh" >/dev/null 2>&1); inner=$?
  [ "$inner" -ne 0 ] && check "a failed mktemp stops the suite" ok || check "a failed mktemp stops the suite" "exit=$inner"
  [ -f "$W/stand/keep" ] && check "and the folder it was started in is left alone" ok || check "and the folder it was started in is left alone" "the folder was emptied or removed"
  mkdir -p "$W/away/tools" "$W/away/payload/hooks/lib"
  cat "$DIR/test-suite-run-count.sh" > "$W/away/tools/test-suite-run-count.sh"
  printf 'suite_deadline_arm() { :; }\n' > "$W/away/payload/hooks/lib/suite-deadline.sh"
  away="$(SUITE_RUN_COUNT_INNER=1 bash "$W/away/tools/test-suite-run-count.sh" 2>/dev/null)"; inner=$?
  [ "$inner" -eq 1 ] && check "a missing hang-wait.sh stops the suite" ok || check "a missing hang-wait.sh stops the suite" "exit=$inner"
  has "and the suite names the missing file, before any row runs" "${away%%$'\n'*}" "lib/hang-wait.sh is missing"
  has "and reports itself failed" "$away" "SUITE-RESULT passed=0 failed=1"
fi
out="$(node "$TOOL" --days zero 2>&1)"; code=$?
[ "$code" -eq 2 ] && check "a number of days that is no number exits 2" ok || check "a number of days that is no number exits 2" "exit=$code"
out="$(node "$TOOL" --projects "$W/empty" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a folder holding no session record is counted as none, exit 0" ok || check "a folder holding no session record is counted as none, exit 0" "exit=$code"
has "and says it read none" "$out" "0 session records changed"
cat > "$W/growth.mjs" <<'JS'
import { homedir } from 'node:os'

const [tool, repo] = process.argv.slice(2)
const { plainRunsIn } = await import(tool)
const home = homedir()
const judged = line => {
  const from = performance.now()
  const runs = plainRunsIn(line, repo, home)
  return { plain: runs.plain.length, took: performance.now() - from }
}
console.log(`control: ${judged('bash tools/test-a.sh > out.log 2>&1').plain} plain run`)
const SHAPES = [
  ['digits', 0, repeats => `bash tools/test-a.sh ${'>11'.repeat(repeats)} x`],
  ['names', 0, repeats => `bash tools/test-a.sh > ${'$ab'.repeat(repeats)} x`],
  ['one name', 0, repeats => `bash tools/test-a.sh > $${'a'.repeat(repeats)} x`],
  ['export', 1, repeats => `bash tools/test-a.sh; export x${'>&'.repeat(repeats)}`],
  ['print', 1, repeats => `bash tools/test-a.sh; print x${'>&'.repeat(repeats)}`],
  ['printf flags', 1, repeats => `bash tools/test-a.sh; printf${' -a&>x'.repeat(repeats)} z`],
  ['printf bang', 1, repeats => `bash tools/test-a.sh; printf${' >!x'.repeat(repeats)} z`],
  ['printf bang flag', 1, repeats => `bash tools/test-a.sh; printf${' >! -a'.repeat(repeats)} z`],
  ['printf bang digit', 1, repeats => `bash tools/test-a.sh; printf${' >! 2>x'.repeat(repeats)} z`],
]
const STEPS = [
  [12, 20],
  [2000, 16000],
]
for (const [what, each, line] of SHAPES) {
  const said = []
  for (const [few, many] of STEPS) {
    let short = Infinity
    let long = Infinity
    let plain = 0
    for (let round = 0; round < 7; round++) {
      const one = judged(line(few))
      const other = judged(line(many))
      short = Math.min(short, one.took)
      long = Math.min(long, other.took)
      plain += one.plain + other.plain
    }
    const growth = long / short
    const allowed = (3 * many) / few
    if (plain !== 14 * each) said.push(`${few} to ${many} repeats were a plain run ${plain} times of 14, where ${14 * each} is the answer`)
    else if (growth > 0 && growth < allowed) said.push(`${few} to ${many} repeats held`)
    else said.push(`${few} to ${many} repeats took ${growth.toFixed(1)} times as long, where under ${allowed} is held to, so no longer line was tried`)
    if (!said[said.length - 1].endsWith('held')) break
  }
  console.log(`${what}: ${said.join(', ')}`)
}
JS
out="$(node "$W/growth.mjs" "$TOOL" "$W/repo" 2>&1)"
has "where growth is measured, a redirect on the list behind a test file is a plain run" "$out" "control: 1 plain run"
has "digits that could end a name or open the next redirect are judged in time that grows with the line, 48,002 characters against 6,002" "$out" "digits: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "names that could each be cut in two are too" "$out" "names: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "and one name that could be cut anywhere is too" "$out" "one name: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "beside a plain run, an export with >& repeated, whose & could be the redirect's or stand alone, is too, and the run stays plain" "$out" "export: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "and a print with >& repeated is too" "$out" "print: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "and a printf with flags that end in & in front of a redirect is too" "$out" "printf flags: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "and a printf with redirects whose ! could be the operator's or the name's is too" "$out" "printf bang: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "and a printf with >! and a flag behind a blank, where the ! could be the operator's with the flag its name or the name with a flag behind it, is too" "$out" "printf bang flag: 12 to 20 repeats held, 2000 to 16000 repeats held"
has "and a printf with >! and a numbered redirect behind a blank, where the digit could be the name or the next redirect's number, is too" "$out" "printf bang digit: 12 to 20 repeats held, 2000 to 16000 repeats held"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
