#!/usr/bin/env bash
# Tests for dated-corrections-retest.py and its registry lib/dated-corrections.tsv
# (claude-config#5334): every dated line of the global rules is sorted as a correction, a fact or a
# decision, and the re-test counts each correction's mistake in what sessions really ran and lists
# the ones that no longer show up.
#
# Nothing here reads a real transcript or the real state folder: the re-test is pointed at a folder
# of transcripts this suite writes, a copy of the rules, a registry and a state folder of its own.
# The one read of real files is the first check, the shipped registry against the shipped rules.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/dated-corrections-retest.py"
WORKDIR="$(mktemp -d)"
trap 'chmod -R u+rwx "$WORKDIR" 2>/dev/null; rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:600}')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  expected not to contain: $2"; echo "  actual: ${3:0:2500}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-dated-corrections-retest: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

# --- 1. The shipped registry sorts every dated line of the shipped rules ---------------------------
out="$(python3 "$TOOL" --check 2>&1)"; rc=$?
check_eq "#5334 the shipped registry sorts every dated line of the shipped rules, and every row answers to a line or names its check" "0" "$rc"
[ "$rc" = 0 ] || echo "  it said: ${out:0:2500}"
check "#5334 and the check says how many lines it sorted" "dated lines sorted" "$out"

# --- 2. The check on a registry and rules of this suite's own --------------------------------------
TAB=$'\t'
PAYLOAD="$WORKDIR/payload"; mkdir -p "$PAYLOAD/hooks"
: > "$PAYLOAD/hooks/check-splitting.sh"
rules(){ printf '%s\n' "$@" > "$PAYLOAD/CLAUDE.md"; }
registry(){ { printf '# kind\tkey\tsignature\tcheck\tper100k\tnote\n'; printf '%s\n' "$@"; } > "$WORKDIR/registry.tsv"; }
checked(){ out="$(python3 "$TOOL" --check --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/registry.tsv" 2>&1)"; rc=$?; }
SPLIT_LINE='- **A list in a variable is one word.** On 2026-09-23 that returned a clean zero.'
RG_LINE='- **Never cluster the replace flag.** On 2026-09-21 a symbol came back rewritten.'
FACT_LINE='- The editor is not on PATH (2026-09-11).'
DAN_LINE='- Times are given in Eastern (Dan, 2026-10-03).'
SPLIT_ROW="correction${TAB}A list in a variable is one word.${TAB}zsh-words${TAB}-${TAB}30000${TAB}the word splitting line"
RG_ROW="correction${TAB}Never cluster the replace flag.${TAB}rg-replace-cluster${TAB}-${TAB}30000${TAB}the rg line"
FACT_ROW="fact${TAB}The editor is not on PATH${TAB}-${TAB}-${TAB}-${TAB}a fact about this Mac"

rules "# Rules" "$SPLIT_LINE" "$RG_LINE" "$FACT_LINE" "$DAN_LINE" "- A line with no date."
registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW"
checked
check_eq "#5334 a registry that sorts every dated line passes, and a line that names Dan with its date needs no row" "0" "$rc"

registry "$SPLIT_ROW" "$FACT_ROW"
checked
check_eq "#5334 a dated line no row sorts fails the check" "1" "$rc"
check "#5334 and the check names the line by its number" "line 3" "$out"
check "#5334 and quotes it" "Never cluster the replace flag" "$out"

registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW" "correction${TAB}A line that was deleted long ago${TAB}zsh-words${TAB}-${TAB}-${TAB}stale"
checked
check_eq "#5334 a row that answers to no line and names no check fails" "1" "$rc"
check "#5334 and the check names the row" "A line that was deleted long ago" "$out"

registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW" "correction${TAB}A line that became a check${TAB}zsh-words${TAB}hooks/check-splitting.sh${TAB}-${TAB}moved"
checked
check_eq "#5334 a row whose line is gone passes when it names the check that replaced the line" "0" "$rc"

registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW" "correction${TAB}A line that became a check${TAB}zsh-words${TAB}hooks/no-such-check.sh${TAB}-${TAB}moved"
checked
check_eq "#5334 a row naming a check that is not in the payload fails" "1" "$rc"
check "#5334 and the check names the missing file" "hooks/no-such-check.sh" "$out"

registry "correction${TAB}A list in a variable is one word.${TAB}-${TAB}-${TAB}-${TAB}no signature" "$RG_ROW" "$FACT_ROW"
checked
check_eq "#5334 a correction with no signature fails, since nothing could re-test it" "1" "$rc"
check "#5334 and the check says a signature is missing" "signature" "$out"

registry "correction${TAB}A list in a variable is one word.${TAB}no-such-signature${TAB}-${TAB}-${TAB}x" "$RG_ROW" "$FACT_ROW"
checked
check_eq "#5334 a signature the tool does not have fails" "1" "$rc"
check "#5334 and the check names it" "no-such-signature" "$out"

registry "preference${TAB}A list in a variable is one word.${TAB}-${TAB}-${TAB}-${TAB}x" "$RG_ROW" "$FACT_ROW"
checked
check_eq "#5334 a kind outside correction, fact and decision fails" "1" "$rc"
check "#5334 and the check names it" "preference" "$out"

registry "$SPLIT_ROW" "$RG_ROW" "fact${TAB}On 20${TAB}-${TAB}-${TAB}-${TAB}matches two lines" "$FACT_ROW"
checked
check_eq "#5334 a key that answers to more than one line fails" "1" "$rc"
check "#5334 and the check says how many lines" "2 lines" "$out"

registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW" "fact${TAB}only two columns"
checked
check_eq "#5334 a row with columns missing fails" "1" "$rc"

out="$(python3 "$TOOL" --check --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/no-such-registry.tsv" 2>&1)"; rc=$?
check_eq "#5334 a registry that cannot be read fails, and is not read as one with nothing to sort" "1" "$rc"
check "#5334 and the check names the file" "no-such-registry.tsv" "$out"

# --- 3. The re-test over transcripts this suite writes ---------------------------------------------
# Two models. model-busy runs 40 Bash calls, one of them a command kept in one string and none
# clustering rg's replace flag; model-quiet runs 3 calls. One more call sits in a record older than
# the window, one in a file last changed before it and one in a harness run's folder, each holding
# both mistakes: none of the three may be counted.
PROJECTS="$WORKDIR/projects"
python3 - "$PROJECTS" <<'PY'
import json, os, sys, time
root = sys.argv[1]
now = time.time()
def stamp(days_ago):
    return time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(now - days_ago * 86400))
def call(n, model, command, days_ago=1.0):
    return [
        {"type": "assistant", "timestamp": stamp(days_ago), "message": {"model": model, "content": [
            {"type": "tool_use", "id": "t%d" % n, "name": "Bash", "input": {"command": command}}]}},
        {"type": "user", "timestamp": stamp(days_ago), "message": {"content": [
            {"type": "tool_result", "tool_use_id": "t%d" % n, "content": "ok"}]}},
    ]
def write(path, records, days_ago=0):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        for r in records:
            f.write(json.dumps(r) + "\n")
        # A record Claude Code repeats under the same id, which is no turn of the conversation.
        f.write(json.dumps({"type": "api-request-blob", "message": records[0]["message"]}) + "\n")
    t = now - days_ago * 86400
    os.utime(path, (t, t))
BOTH = 'G="git -C /x/y"; $G status; rg -rn needle src'
busy = []
for n in range(39):
    busy += call(n, "model-busy", "git status" if n % 2 else "ls $HOME")
busy += call(39, "model-busy", 'G="git -C /x/y"; $G status | head')
busy += call(40, "model-busy", BOTH, days_ago=45)
write(os.path.join(root, "-Users-dev-shop", "s1.jsonl"), busy)
quiet = []
for n in range(3):
    quiet += call(n, "model-quiet", "git log -1")
write(os.path.join(root, "-Users-dev-shop", "subagents", "a1.jsonl"), quiet)
write(os.path.join(root, "-Users-dev-old", "s2.jsonl"), call(0, "model-busy", BOTH), days_ago=45)
write(os.path.join(root, "-private-tmp-harness", "s3.jsonl"), call(0, "model-busy", BOTH))
PY
STATE="$WORKDIR/state"
retest(){ out="$(python3 "$TOOL" --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/registry.tsv" --projects "$PROJECTS" --state "$STATE" "$@" 2>&1)"; rc=$?; }
part(){ printf '%s\n' "$out" | sed -n "/^$1/,/^\$/p"; }

registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW"
retest
check_eq "#5334 the re-test finishes" "0" "$rc"
[ "$rc" = 0 ] || echo "  it said: ${out:0:2500}"
check "#5334 it counts the Bash calls of the window, and no repeated record, old record, old file or harness run" "43 Bash calls" "$out"
check "#5334 it names each model with its calls" "model-busy 40" "$out"
check "#5334 and the quiet one" "model-quiet 3" "$out"
still="$(part 'Still happening')"; gone="$(part 'No longer showing up')"
check "#5334 a correction whose mistake was made is listed as still happening" "A list in a variable is one word." "$still"
check "#5334 with how many times" "1 in 43" "$still"
check "#5334 and the command it was seen in" 'G="git -C /x/y"; $G status | head' "$still"
check "#5334 a correction whose mistake was not made, on a model with enough calls to tell, is listed as no longer showing up" "Never cluster the replace flag." "$gone"
check_not "#5334 and the one still happening is not" "A list in a variable" "$gone"
check "#5334 the list says its line was loaded in every call counted, so it is a candidate and not a proof" "not a proof" "$gone"
check "#5334 a model under the floor is named as having too few calls" "model-quiet" "$gone"
check "#5334 the facts and decisions are counted and not re-tested" "1 fact" "$out"
check_eq "#5334 a finished run is recorded for each model, for the session start notice" "2" "$(ls "$STATE/runs" 2>/dev/null | wc -l | tr -d ' ')"
check_eq "#5334 as a time in whole seconds" "" "$(cat "$STATE/runs/model-busy" 2>/dev/null | tr -d '0-9\n')"

# The floor comes from the rate the row was sorted at: at 300 in 100,000 a zero needs 1,000 calls.
registry "$SPLIT_ROW" "correction${TAB}Never cluster the replace flag.${TAB}rg-replace-cluster${TAB}-${TAB}300${TAB}the rg line" "$FACT_ROW"
retest
few="$(part 'Cannot tell')"; gone="$(part 'No longer showing up')"
check "#5334 a zero on too few calls is listed as too few to tell" "Never cluster the replace flag." "$few"
check "#5334 with the calls it would need" "1,000" "$few"
check_not "#5334 and is not offered as a candidate to delete" "Never cluster the replace flag." "$gone"

# A correction with a check is never a candidate, whether its line is still in the rules or gone.
registry "$SPLIT_ROW" "correction${TAB}Never cluster the replace flag.${TAB}rg-replace-cluster${TAB}hooks/check-splitting.sh${TAB}30000${TAB}the rg line" "$FACT_ROW" \
  "correction${TAB}A line that became a check${TAB}zsh-words${TAB}hooks/check-splitting.sh${TAB}-${TAB}moved"
retest
held="$(part 'Held by a check')"; gone="$(part 'No longer showing up')"
check "#5334 a correction with a check is listed under its check" "hooks/check-splitting.sh" "$held"
check "#5334 a row whose line is gone is listed there too, saying so" "its line is gone from the rules" "$held"
check "#5334 a row whose line is still there says so" "still in the rules" "$held"
check_not "#5334 and neither is a candidate to delete" "Never cluster the replace flag." "$gone"

# The mistake made: clustering rg's replace flag.
python3 - "$PROJECTS/-Users-dev-shop/s4.jsonl" <<'PY'
import json, sys, time
stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - 3600))
commands = ["rg -rn needle src", "cd /x && rg -ril needle .", "rg -n -r '$1' needle src", "rg -tr needle", "git grep -rn needle", "echo rg -rn"]
with open(sys.argv[1], "w") as f:
    for n, c in enumerate(commands):
        f.write(json.dumps({"type": "assistant", "timestamp": stamp, "message": {"model": "model-busy", "content": [
            {"type": "tool_use", "id": "r%d" % n, "name": "Bash", "input": {"command": c}}]}}) + "\n")
PY
registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW"
retest
check "#5334 rg's replace flag clustered with other letters is counted where rg is the command, and not where the flag stands alone, belongs to another flag or another command" "2 in 49" "$(part 'Still happening')"

# A background job that never ended, against the ones that did.
python3 - "$PROJECTS/-Users-dev-shop/s5.jsonl" <<'PY'
import json, sys, time
stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - 3600))
jobs = [("b1", "pnpm run dev", False), ("b2", "tail -f app.log", True), ("b3", "sleep 30; echo done", True), ("b4", "sleep 60; echo done", False)]
with open(sys.argv[1], "w") as f:
    for tid, command, ended in jobs:
        f.write(json.dumps({"type": "assistant", "timestamp": stamp, "message": {"model": "model-busy", "content": [
            {"type": "tool_use", "id": "u" + tid, "name": "Bash", "input": {"command": command, "run_in_background": True}}]}}) + "\n")
        f.write(json.dumps({"type": "user", "timestamp": stamp, "message": {"content": [
            {"type": "tool_result", "tool_use_id": "u" + tid, "content": "Command running in background with ID: %s. Output is being written to: /tmp/x" % tid}]}}) + "\n")
        if ended:
            f.write(json.dumps({"type": "assistant", "timestamp": stamp, "message": {"model": "model-busy", "content": [
                {"type": "tool_use", "id": "k" + tid, "name": "TaskStop", "input": {"task_id": tid}}]}}) + "\n")
PY
registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW" "correction${TAB}A line that became a check${TAB}background-left${TAB}hooks/check-splitting.sh${TAB}-${TAB}moved"
retest
held="$(part 'Held by a check')"
check "#5334 a background job that runs until stopped and never ended in its transcript is counted" "1 of 2 background jobs that run until stopped never ended" "$held"
check "#5334 beside the jobs that end by themselves, the rate a session closing early gives" "1 of 2 that end by themselves" "$held"

# A command the gate's judge or the shared reader fails on was not read, so it counts neither as
# the mistake nor as free of it. The tool runs here from a folder of its own, beside a judge and a
# reader that are the real ones except that each raises on a command holding one word.
BROKEN="$WORKDIR/broken"; mkdir -p "$BROKEN/lib"
cp "$TOOL" "$BROKEN/"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$BROKEN/lib" conversation_records.py \
  || bad "#5334 the reader of transcripts could not be installed beside the copy of the tool"
cat > "$BROKEN/zsh_words_gate.py" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("real_gate", os.path.join(os.environ["REAL_HOOKS"], "zsh_words_gate.py"))
_real = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_real)
sw = _real.sw
def refusal(command, shell=None):
    if "UNREADABLE" in command:
        raise ValueError("a command this judge cannot read")
    return _real.refusal(command, shell)
PY
cat > "$BROKEN/lib/shell-words.py" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("real_reader", os.path.join(os.environ["REAL_HOOKS"], "lib", "shell-words.py"))
_real = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_real)
def every_command(command):
    if "UNREADABLE" in command:
        raise ValueError("a command this reader cannot cut")
    return _real.every_command(command)
PY
UNREAD="$WORKDIR/unread-projects"
python3 - "$UNREAD/-opt-dev-shop/s1.jsonl" <<'PY'
import json, os, sys, time
stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - 3600))
commands = ["git status"] * 40 + ['G="UNREADABLE x"; $G', 'G="UNREADABLE y"; $G', "rg -rn UNREADABLE src"]
os.makedirs(os.path.dirname(sys.argv[1]), exist_ok=True)
with open(sys.argv[1], "w") as f:
    for n, c in enumerate(commands):
        f.write(json.dumps({"type": "assistant", "timestamp": stamp, "message": {"model": "model-busy", "content": [
            {"type": "tool_use", "id": "q%d" % n, "name": "Bash", "input": {"command": c}}]}}) + "\n")
PY
broken_retest(){ out="$(REAL_HOOKS="$DIR" python3 "$BROKEN/dated-corrections-retest.py" --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/registry.tsv" --projects "$UNREAD" --state "$WORKDIR/unread-state" 2>&1)"; rc=$?; }
registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW"
broken_retest
check_eq "#5334 a re-test that met commands it could not read still finishes" "0" "$rc"
[ "$rc" = 0 ] || echo "  it said: ${out:0:2500}"
gone="$(part 'No longer showing up')"; cannot="$(part 'Cannot tell')"
check_not "#5334 a zero beside commands the judge failed on is not offered as a candidate to delete" "A list in a variable is one word." "$gone"
check "#5334 and is listed as one that cannot be told" "A list in a variable is one word." "$cannot"
check "#5334 with how many commands the judge could not read, by model" "2 more could not be read (model-busy 2)" "$cannot"
check_not "#5334 a zero beside a command the shared reader failed on is not offered as a candidate to delete either" "Never cluster the replace flag." "$gone"
check "#5334 and is listed as one that cannot be told, with its count" "1 more could not be read (model-busy 1)" "$cannot"

# With the mistake made as well, the row is still happening, and says what was not read beside it.
python3 - "$UNREAD/-opt-dev-shop/s2.jsonl" <<'PY'
import json, sys, time
stamp = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - 3600))
with open(sys.argv[1], "w") as f:
    f.write(json.dumps({"type": "assistant", "timestamp": stamp, "message": {"model": "model-busy", "content": [
        {"type": "tool_use", "id": "m1", "name": "Bash", "input": {"command": 'G="git -C /x/y"; $G status'}}]}}) + "\n")
PY
broken_retest
still="$(part 'Still happening')"
check "#5334 a mistake counted beside commands that could not be read is still happening" "1 in 44 Bash calls" "$still"
check "#5334 and its line says how many were not read" "2 more could not be read" "$still"

# --- 4. What stops a run -----------------------------------------------------------------------------
registry "$SPLIT_ROW" "$FACT_ROW"
rm -rf "$STATE"
retest
check_eq "#5334 a registry that leaves a dated line unsorted stops the re-test" "1" "$rc"
check "#5334 saying which line" "Never cluster the replace flag" "$out"
check_eq "#5334 and no run is recorded" "0" "$(ls "$STATE/runs" 2>/dev/null | wc -l | tr -d ' ')"

registry "$SPLIT_ROW" "$RG_ROW" "$FACT_ROW"
out="$(python3 "$TOOL" --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/registry.tsv" --projects "$WORKDIR/no-such-projects" --state "$STATE" 2>&1)"; rc=$?
check_eq "#5334 a transcripts folder that is not there stops the re-test, and is not read as a month with no mistakes" "4" "$rc"
check "#5334 naming the folder" "no-such-projects" "$out"

mkdir -p "$WORKDIR/empty-projects"
out="$(python3 "$TOOL" --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/registry.tsv" --projects "$WORKDIR/empty-projects" --state "$STATE" 2>&1)"; rc=$?
check_eq "#5334 a window with no Bash call in it stops the re-test the same way" "4" "$rc"
check_eq "#5334 and no run is recorded" "0" "$(ls "$STATE/runs" 2>/dev/null | wc -l | tr -d ' ')"

# Two sessions told the re-test is due may both start it: the second finds the first's lock.
mkdir -p "$STATE"
python3 - "$STATE/lock" "$TOOL" "$PAYLOAD/CLAUDE.md" "$WORKDIR/registry.tsv" "$PROJECTS" "$STATE" > "$WORKDIR/locked.txt" 2>&1 <<'PY'
import fcntl, subprocess, sys
lock, tool, rules, registry, projects, state = sys.argv[1:7]
with open(lock, "w") as held:
    fcntl.flock(held, fcntl.LOCK_EX)
    r = subprocess.run([sys.executable, tool, "--rules", rules, "--registry", registry, "--projects", projects, "--state", state],
                       capture_output=True, text=True)
    print(r.returncode)
    print(r.stdout + r.stderr)
PY
check_eq "#5334 a second re-test while one is running stops" "3" "$(head -1 "$WORKDIR/locked.txt")"
check "#5334 saying another one is running" "another re-test is running" "$(cat "$WORKDIR/locked.txt")"
check_eq "#5334 and records no run" "0" "$(ls "$STATE/runs" 2>/dev/null | wc -l | tr -d ' ')"
retest
check_eq "#5334 once the first has ended, whether it finished or died, the next one runs" "0" "$rc"

mkdir -p "$WORKDIR/shut-state"; chmod 500 "$WORKDIR/shut-state"
if [ -w "$WORKDIR/shut-state" ]; then
  echo "SUITE-PART-UNMEASURED #5334 the run that cannot be recorded: this suite runs as a user no folder is shut to (run as root?)"
else
  out="$(python3 "$TOOL" --rules "$PAYLOAD/CLAUDE.md" --registry "$WORKDIR/registry.tsv" --projects "$PROJECTS" --state "$WORKDIR/shut-state" 2>&1)"; rc=$?
  check_eq "#5334 a run that cannot be recorded says so with its own exit code" "5" "$rc"
  check "#5334 and says the notice will go on saying it is due" "go on saying" "$out"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
