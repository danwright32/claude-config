#!/usr/bin/env bash
#
# test-lessons-merge-gate.sh: the merge gate that holds a pull request changing lesson entries in
# payload/LESSONS.md until Dan has answered the lesson picker's merge form for exactly that change
# (claude-config#3343, route 3).
#
# Every case runs the REAL hook, through the real lib/lesson-merge.py, the real transcript reader
# (lib/db-apply-approval.py) and the real picker check (lib/picker-check.mjs), with a fake `gh`
# first on PATH that answers from files this suite writes. Nothing here reaches GitHub, merges
# anything, reads the real lessons file or writes under ~/.claude: the record of answers is a
# folder of the run's own.
#
# The picker a case answers is built from the refusal the gate itself printed, as a session would
# build it, so the suite holds the refusal's words to what the gate then accepts.
#
# The merge command is assembled from $MERGE rather than written out, because writing it literally
# makes this file trip the merge gates on the way in.

set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The cases that name a picker or take his answer wait for the picker check's verdict, never on how
# fast a loaded machine starts node, as test-db-write-ask.sh says (claude-config#5043, #5294).
. "$HOOK_DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export DB_APPLY_PICKER_CHECK_SECONDS="$HANG_S"
HOOK="$HOOK_DIR/lessons-merge-gate.sh"
# LESSONS_GATE_UNDER_TEST names another copy of the gate beside the real one, for proving a case by
# removal: a copy with one check taken out must fail the case that holds that check (L1).
[ -z "${LESSONS_GATE_UNDER_TEST:-}" ] || HOOK="$HOOK_DIR/${LESSONS_GATE_UNDER_TEST##*/}"
MERGE="gh pr me""rge"
HELPER_NAME="me""rge-when-ready.sh"
passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

# Named with no "merge" in it: the gate's first filter is that word anywhere in the payload.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/lessons-gate-test.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "$(basename "$0"): refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT
export HOOK_TESTS_RUNNING=1

mkdir -p "$WORK/repo" "$WORK/bin" "$WORK/gh"
( cd "$WORK/repo" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
BASE_SHA="b000000000000000000000000000000000000000"
HEAD_SHA="a111111111111111111111111111111111111111"
MB_SHA="c222222222222222222222222222222222222222"

# The fake gh. A file's content at a commit is $FAKE_DIR/blob-<sha>; with no such file the answer is
# gh's own 404, and $FAKE_DIR/err-<sha> holds an error to fail with instead.
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$*" in
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    if [ -n "${FAKE_PR_ERR:-}" ]; then printf '%s\n' "$FAKE_PR_ERR" >&2; exit 1; fi
    cat "$FAKE_DIR/pr.json" ;;
  api*"/compare/"*)
    if [ -f "$FAKE_DIR/err-compare" ]; then cat "$FAKE_DIR/err-compare" >&2; exit 1; fi
    cat "$FAKE_DIR/mergebase" ;;
  api*"/contents/payload/LESSONS.md?ref="*)
    ref="$*"; ref="${ref##*ref=}"
    if [ -f "$FAKE_DIR/err-$ref" ]; then cat "$FAKE_DIR/err-$ref" >&2; exit 1; fi
    if [ -f "$FAKE_DIR/blob-$ref" ]; then cat "$FAKE_DIR/blob-$ref"; else printf 'gh: Not Found (HTTP 404)\n' >&2; exit 1; fi ;;
  api*"/git/trees/"*)
    # Every file at a commit, from $FAKE_DIR/tree-<sha> (with none, a tree holding no file), put
    # through the --jq filter the caller sent, as gh does.
    ref="$*"; ref="${ref##*/git/trees/}"; ref="${ref%%\?*}"
    if [ -f "$FAKE_DIR/err-tree-$ref" ]; then cat "$FAKE_DIR/err-tree-$ref" >&2; exit 1; fi
    filter="."; prev=""
    for a in "$@"; do [ "$prev" = "--jq" ] && filter="$a"; prev="$a"; done
    if [ -f "$FAKE_DIR/tree-$ref" ]; then jq -r "$filter" "$FAKE_DIR/tree-$ref"; else printf '{"tree":[],"truncated":false}\n' | jq -r "$filter"; fi ;;
  api*graphql*)
    if [ -f "$FAKE_DIR/node.json" ]; then cat "$FAKE_DIR/node.json"; else printf 'gh: Could not resolve to a node (HTTP 200)\n' >&2; exit 1; fi ;;
  *) printf 'fake gh: unexpected call: %s\n' "$*" >&2; exit 1 ;;
esac
SH
chmod +x "$WORK/bin/gh"

# A lessons file shaped like the real one: text above the first heading, two sections, forty
# entries, each with a rule in bold, a line of evidence, its provenance and a SHORT line. The
# operations after the file name change it as a pull request would.
lessons() {  # lessons <out file> [op ...]
  python3 - "$@" <<'PY'
import sys
out, ops = sys.argv[1], sys.argv[2:]
def entry(n, rule=None, short=None):
    rule = rule or "Rule %d says a guard must be seen to fail before anybody trusts what it reports." % n
    return ["- **L%d. %s**" % (n, rule), "  It was found on a day somebody trusted a green run.",
            "  (acme#%d, 2026-01-02)" % n, "  SHORT: %s" % (short or "Rule %d in one line for the index." % n)]
pre = ["# Lessons", "", "Text above the first section, which reaches no index.", ""]
sections = [["## Proof over green", [entry(n) for n in range(1, 21)]], ["## Honest failure", [entry(n) for n in range(21, 41)]]]
blank = 1
def find(n):
    for s in sections:
        for i, e in enumerate(s[1]):
            if e[0].startswith("- **L%d." % n):
                return s, i
    raise SystemExit("no L%d" % n)
for op in ops:
    kind, _, arg = op.partition(":")
    if kind == "add":
        sections[1][1].append(entry(int(arg)))
    elif kind == "addlink":
        sections[1][1].append(entry(int(arg), rule="Rule with a [link](x) in it that a picker would draw as less than its text."))
    elif kind in ("addwide", "addwidehalf"):
        # A rule and a SHORT line in letters outside ASCII, 400 characters each or 200: one
        # character each by a count of characters, two columns each as the picker counts a row.
        text = " ".join([chr(233) * 4] * (80 if kind == "addwide" else 40)) + "."
        sections[1][1].append(entry(int(arg), rule=text, short=text))
    elif kind in ("addwide15", "addwide16"):
        # The same letters at the edge of #3343's count: a rule line of seven whole rows of 72
        # characters and a SHORT line of six, fifteen rows with the two of the count line. The
        # second has one character more in its rule line, which makes a sixteenth row.
        def exact(length):
            text = " ".join([chr(233) * 4] * 200)[:length - 1]
            return (text[:-1] + chr(233) if text.endswith(" ") else text) + "."
        n = int(arg)
        sections[1][1].append(entry(n, rule=exact(7 * 72 - len("L%d: " % n) + (kind == "addwide16")),
                                    short=exact(6 * 72 - len("SHORT: "))))
    elif kind == "addlong":
        # About 280 characters of rule and 200 of SHORT line, in plain ASCII.
        sections[1][1].append(entry(int(arg), rule="Rule %d " % int(arg) + " ".join(["guard"] * 45) + ".",
                                    short="Rule %d " % int(arg) + " ".join(["index"] * 32) + "."))
    elif kind == "addtwoshort":
        # A plain entry whose SHORT line takes two rows in the picker, one more than add's.
        sections[1][1].append(entry(int(arg), short="Rule %d in one line for the index, long enough to take a second row of the picker by itself." % int(arg)))
    elif kind == "change":
        s, i = find(int(arg)); s[1][i][0] = s[1][i][0].replace("must be seen", "has to be seen")
    elif kind == "short":
        s, i = find(int(arg)); s[1][i][3] = "  SHORT: Rule %d in one line, reworded for the index." % int(arg)
    elif kind == "changeall":
        for n in range(1, int(arg) + 1):
            s, i = find(n); s[1][i][1] = "  It was found on a day somebody trusted a green run, twice."
    elif kind == "remove":
        s, i = find(int(arg)); del s[1][i]
    elif kind == "move":
        s, i = find(int(arg)); e = s[1].pop(i); sections[1][1].append(e)
    elif kind == "rewrap":
        s, i = find(int(arg)); first = s[1][i][0]; cut = first.index(" before ")
        s[1][i][0:1] = [first[:cut], " " + first[cut:]]
    elif kind == "preamble":
        pre[2] = "Text above the first section, reworded."
    elif kind == "blank":
        blank = 2
    elif kind == "reorder":
        s = sections[0][1]; s[0], s[1] = s[1], s[0]
    elif kind == "swapsections":
        sections.reverse()
    else:
        raise SystemExit("unknown op " + op)
lines = list(pre)
for title, es in sections:
    lines += [title, ""]
    for e in es:
        lines += e + [""] * blank
open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
}

# pr_json <number> <changedFiles> <path:changeType ...>
pr_json() {
  python3 - "$BASE_SHA" "$HEAD_SHA" "$@" > "$WORK/gh/pr.json" <<'PY'
import json, sys
base, head, number, changed = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
files = [{"path": p.rpartition(":")[0], "changeType": p.rpartition(":")[2], "additions": 1, "deletions": 0} for p in sys.argv[5:]]
print(json.dumps({"number": number, "url": "https://github.com/acme/widget/pull/%d" % number,
                  "baseRefOid": base, "headRefOid": head, "changedFiles": changed, "files": files}))
PY
}

# pull <op ...>: pull request seven, whose head holds the base's lessons file with the operations.
pull() {
  rm -f "$WORK/gh"/blob-* "$WORK/gh"/err-*
  printf '%s\n' "$MB_SHA" > "$WORK/gh/mergebase"
  lessons "$WORK/gh/blob-$MB_SHA"
  lessons "$WORK/gh/blob-$HEAD_SHA" "$@"
  pr_json 7 2 "payload/LESSONS.md:MODIFIED" "README.md:MODIFIED"
}

RECORD="$WORK/record"
TRANSCRIPT="$WORK/transcript.jsonl"
# run_hook <command> [VAR=value ...] ; a main session's call. Sets hook_out, hook_rc and reason.
PAYLOAD_EXTRA='"session_id":"sess-1","transcript_path":"'"$TRANSCRIPT"'"'
run_hook() {
  local cmd="$1"; shift
  : > "$WORK/gh.log"
  hook_out="$(printf '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":%s},"cwd":%s,%s}' \
      "$(printf '%s' "$cmd" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
      "$(printf '%s' "$WORK/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
      "$PAYLOAD_EXTRA" \
    | ( cd "$WORK/repo" && env PATH="$WORK/bin:$PATH" FAKE_DIR="$WORK/gh" FAKE_GH_LOG="$WORK/gh.log" \
          LM_MERGE_RECORD_DIR="$RECORD" LM_MERGE_SLEEP=true CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record" "$@" bash "$HOOK" 2>&1 ))"
  hook_rc=$?
  reason="$(printf '%s' "$hook_out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
}
denied() { local re='"permissionDecision": *"deny"'; [[ "$hook_out" =~ $re ]]; }
says() { [[ "$hook_out" == *"$1"* || "$reason" == *"$1"* ]]; }
expect_deny() {  # $1 = description, $2 = a needle the refusal must carry
  if denied && says "$2"; then pass; else fail "$1: wanted a refusal carrying [$2], got (exit $hook_rc): ${hook_out:0:900}"; fi
}
expect_allow() {  # $1 = description
  if [ "$hook_rc" -eq 0 ] && ! denied && [ -z "$hook_out" ]; then pass; else fail "$1: wanted a silent allow, got (exit $hook_rc): ${hook_out:0:900}"; fi
}
calls() { grep -c -E '^(pr view|api) ' "$WORK/gh.log" 2>/dev/null || true; }
expect_calls() {  # $1 = description, $2 = how many reads of GitHub
  if [ "$(calls)" = "$2" ]; then pass; else fail "$1: wanted $2 reads of GitHub, got $(calls): $(tr '\n' '|' < "$WORK/gh.log")"; fi
}

# answer <the refusal's reason> [extra question line] [answer] [filled] [a third option] [bare]:
# appends to the transcript the picker the refusal names, built from its own words, answered as
# given (default: the merge answer), as Claude Code records it. `filled` sends the answer already
# filled in; a third option is one the merge form does not have; `bare` leaves out the closing line
# of the session's own, so the question is the refusal's lines and nothing else.
answer() {
  python3 - "$TRANSCRIPT" "$1" "${2:-}" "${3:-Merge these lessons}" "${4:-}" "${5:-}" "${6:-}" <<'PY'
import json, re, sys, time
path, reason, extra, chosen, filled, third, bare = sys.argv[1:8]
meta = json.loads(re.search(r'metadata (\{.*?\})\.', reason).group(1))
block = reason.split("on a line of its own:\n\n", 1)[1].split("\n\n", 1)[0]
question = block + ("\n" + extra if extra else "") + ("" if bare else "\nMay it merge?")
ask = {"questions": [{"question": question, "header": "Lessons", "multiSelect": False,
                      "options": [{"label": "Merge these lessons", "description": "The pull request may merge."},
                                  {"label": "Do not merge", "description": "The pull request stays open."}]}],
       "metadata": meta}
if filled:
    ask["answers"] = {question: chosen}
if third:
    ask["questions"][0]["options"].append({"label": third, "description": "Another answer."})
uid = "toolu_%d" % time.time_ns()
with open(path, "a") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": "sess-1", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": uid, "name": "AskUserQuestion", "input": ask}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": "sess-1", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": uid, "content": "answered"}]},
        "toolUseResult": {"questions": ask["questions"], "answers": {question: chosen}}}) + "\n")
PY
}
# answer_count <a line about the change>: appends to the transcript the count and summary picker
# for pull request seven as staged, answered with the merge answer: the facts line, the given line
# and a closing line, under the sha256 the rule itself gives the change. The gate names no such
# picker for a change it will not take a count for, so there is no refusal to build this one from.
answer_count() {
  python3 - "$TRANSCRIPT" "$HOOK_DIR/lib/lesson-merge.py" "$WORK/gh/blob-$MB_SHA" "$WORK/gh/blob-$HEAD_SHA" "$1" <<'PY'
import importlib.util, json, sys, time
path, rule_file, base, head, about = sys.argv[1:6]
sys.dont_write_bytecode = True   # the rule sits in a folder the sync carries
spec = importlib.util.spec_from_file_location("lesson_merge_rule", rule_file)
rule = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rule)
c = rule.change(open(base, encoding="utf-8").read(), open(head, encoding="utf-8").read())
question = rule.facts("acme/widget", 7, c) + "\n" + about + "\nMay it merge?"
ask = {"questions": [{"question": question, "header": "Lessons", "multiSelect": False,
                      "options": [{"label": "Merge these lessons", "description": "The pull request may merge."},
                                  {"label": "Do not merge", "description": "The pull request stays open."}]}],
       "metadata": {"source": "lesson-merge", "repo": "acme/widget", "pr": 7, "sha256": rule.digest("acme/widget", 7, c)}}
uid = "toolu_%d" % time.time_ns()
with open(path, "a") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": "sess-1", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": uid, "name": "AskUserQuestion", "input": ask}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": "sess-1", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": uid, "content": "answered"}]},
        "toolUseResult": {"questions": ask["questions"], "answers": {question: "Merge these lessons"}}}) + "\n")
PY
}
# picker_rows: the rows the staged change's count line, rules and SHORT lines take in the picker by
# themselves, and the most a question may take, both as the shared check counts them. A fixture
# said to sit at the picker's limit is measured there by this, not by the gate under test.
picker_rows() {
  python3 - "$HOOK_DIR/lib/lesson-merge.py" "$WORK/gh/blob-$MB_SHA" "$WORK/gh/blob-$HEAD_SHA" <<'PY' \
    | node --experimental-strip-types --no-warnings "$HOOK_DIR/lib/picker-check.mjs" 2>&1 | jq -r '.sizes[0] | "\(.rows) of \(.maxRows)"' 2>&1
import importlib.util, json, sys
rule_file, base, head = sys.argv[1:4]
sys.dont_write_bytecode = True   # the rule sits in a folder the sync carries
spec = importlib.util.spec_from_file_location("lesson_merge_rule", rule_file)
rule = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rule)
c = rule.change(open(base, encoding="utf-8", errors="replace").read(), open(head, encoding="utf-8", errors="replace").read())
question = "\n".join([rule.facts("acme/widget", 7, c)] + rule.shown_lines(c))
print(json.dumps({"sizes": True, "asks": [{"questions": [{"question": question, "header": "Lessons", "multiSelect": False,
    "options": [{"label": "Merge these lessons", "description": "The pull request may merge."},
                {"label": "Do not merge", "description": "The pull request stays open."}]}]}]}))
PY
}
fresh() { rm -rf "$RECORD"; : > "$TRANSCRIPT"; }
# said <name>: with LESSONS_GATE_TEST_KEEP naming a folder, the refusal just given is written there
# under that name, so its words can be read cold, as a session gets them (L21).
said() { [ -z "${LESSONS_GATE_TEST_KEEP:-}" ] || printf '%s\n' "$reason" > "$LESSONS_GATE_TEST_KEEP/$1.txt"; }

echo "lessons merge gate: a pull request that changes lesson entries waits for Dan's answer"

[ -f "$HOOK" ] || fail "$HOOK is missing"

# --- one entry added -----------------------------------------------------------------------------
fresh; pull add:900
run_hook "$MERGE 7 --squash"
expect_deny "one entry added and no answer: the merge is refused" "Dan has not answered the lesson picker"
expect_deny "the refusal states the count and the number" "Pull request #7 in acme/widget changes payload/LESSONS.md: 1 entry added (L900)."
expect_deny "the refusal gives the rule to show him, after its number" "L900: Rule 900 says a guard must be seen to fail before anybody trusts what it reports."
expect_deny "the refusal gives the SHORT line to show him" "SHORT: Rule 900 in one line for the index."
expect_deny "the refusal names the picker's source and the change's sha256" '"source": "lesson-merge", "repo": "acme/widget", "pr": 7, "sha256": "'
expect_calls "a pull request that touches the file costs the view, the merge base, the files at both commits (#3583) and the file twice" 6
one_added="$reason"; said one-entry-added

answer "$one_added"
run_hook "$MERGE 7 --squash"
expect_allow "with Dan's answer for exactly this change the merge goes through"
if [ "$(wc -l < "$RECORD/answers.jsonl" 2>/dev/null | tr -d ' ')" = 1 ]; then pass; else fail "his answer is kept on the record, one line: $(cat "$RECORD/answers.jsonl" 2>&1)"; fi

# The helper asks with no transcript: the record alone answers it.
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA"
expect_allow "the merge helper's ask, which carries no transcript, is answered from the record"
rm -rf "$RECORD"
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA"
expect_deny "with no record and no transcript the helper's ask is refused" "Dan has not answered the lesson picker"

# Starting the helper keeps his answer on the record, and decides nothing. The home is the suite's
# own, holding the hooks under test, so the helper the command names is the one beside this gate
# whatever this machine's own home holds: the gate reads the script file the command runs (#3772).
mkdir -p "$WORK/helper-home/.claude"
ln -s "$HOOK_DIR" "$WORK/helper-home/.claude/hooks"
run_hook "bash ~/.claude/hooks/lib/$HELPER_NAME 7 --repo acme/widget --squash" HOME="$WORK/helper-home"
expect_allow "starting the merge helper is not refused"
expect_calls "and reads nothing from GitHub" 0
if [ "$(wc -l < "$RECORD/answers.jsonl" 2>/dev/null | tr -d ' ')" = 1 ]; then pass; else fail "starting the helper keeps his answer on the record: $(ls "$RECORD" 2>&1)"; fi

# A merge pinned to a whole commit is judged at that commit, which is what GitHub would merge,
# whatever head GitHub's view shows (it can show the last one late, and the helper pins the head it
# read itself). Its file list is the head's, so it cannot say the pinned commit leaves the file alone.
PIN_SHA="dddddddddddddddddddddddddddddddddddddddd"
lessons "$WORK/gh/blob-$PIN_SHA" add:900 add:901
run_hook "$MERGE 7 --squash --match-head-commit $PIN_SHA"
expect_deny "a merge pinned to another commit than the head is judged at the pinned commit" "2 entries added (L900, L901)."
pr_json 7 2 "README.md:MODIFIED" "docs/x.md:MODIFIED"
run_hook "$MERGE 7 --squash --match-head-commit $PIN_SHA"
expect_deny "the head's file list leaving the file alone does not clear a pinned commit that changes it" "2 entries added (L900, L901)."
lessons "$WORK/gh/blob-$PIN_SHA" add:900
run_hook "$MERGE 7 --squash --match-head-commit $PIN_SHA"
expect_allow "a pinned commit whose change he answered for merges"
pull add:900
run_hook "$MERGE 7 --squash --match-head-commit ddddddd"
expect_deny "a shortened pin that is not the start of the head is refused" "pinned to ddddddd"
run_hook "$MERGE 7 --squash --match-head-commit a111111"
expect_allow "a shortened pin that starts the head is judged at the head"

# The file list names the lessons file, yet GitHub has it at neither commit: refused, never untouched.
rm -f "$WORK/gh/blob-$MB_SHA" "$WORK/gh/blob-$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "a lessons file the list names but GitHub has at neither commit is refused" "names payload/LESSONS.md as changed"

# --- an answer for another change does not count ---------------------------------------------------
fresh; pull add:900
run_hook "$MERGE 7 --squash"; answer "$reason"
pull add:900 change:5
run_hook "$MERGE 7 --squash"
expect_deny "an answer for one change does not cover the same pull request once it changes another entry" "Dan has not answered the lesson picker"
expect_deny "and the refusal counts both" "1 entry added (L900), 1 entry changed (L5)."
fresh; pull add:900
run_hook "$MERGE 7 --squash"; answer "$reason"
pr_json 8 2 "payload/LESSONS.md:MODIFIED" "README.md:MODIFIED"
run_hook "$MERGE 8 --squash"
expect_deny "an answer for pull request 7 does not cover pull request 8 carrying the same entries" "Refusing to merge PR #8"

# --- answers that are not his, or not for what he read ---------------------------------------------
fresh; pull add:900
run_hook "$MERGE 7 --squash"; answer "$reason" "" "Do not merge"
run_hook "$MERGE 7 --squash"
expect_deny "Do not merge is no approval" "Dan has not answered the lesson picker"
fresh; run_hook "$MERGE 7 --squash"; answer "$reason" "" "Merge these lessons" filled
run_hook "$MERGE 7 --squash"
expect_deny "a picker sent with its answer filled in is no approval" "Dan has not answered the lesson picker"
fresh; run_hook "$MERGE 7 --squash"; answer "$reason" "" "Merge these lessons" "" "Decide later"
run_hook "$MERGE 7 --squash"
expect_deny "a picker offering an answer the merge form does not have is no approval" "Dan has not answered the lesson picker"
fresh; run_hook "$MERGE 7 --squash"
answer "${reason/SHORT: Rule 900 in one line for the index./SHORT: Something else entirely.}"
run_hook "$MERGE 7 --squash"
expect_deny "an answer to a question that showed another SHORT line covers nothing" "the question he read did not hold"
expect_deny "and the refusal names the line it lacked" 'the line "SHORT: Rule 900 in one line for the index."'
fresh; run_hook "$MERGE 7 --squash"; answer "$reason"
PAYLOAD_EXTRA="$PAYLOAD_EXTRA"',"agent_id":"a1b2c3d4"' run_hook "$MERGE 7 --squash"
expect_allow "a subagent's merge passes on the answer Dan gave the main session"
if [ ! -e "$RECORD/answers.jsonl" ]; then pass; else fail "a subagent's call writes nothing on the record"; fi

# --- a sweep: thirty entries, one question -----------------------------------------------------------
fresh; pull changeall:30
run_hook "$MERGE 7 --squash"
expect_deny "thirty entries changed: refused, naming the count" "30 entries changed (between L1 and L30)."
expect_deny "a sweep is asked for the change in the session's words" 'a line starting "The change: "'
if [ "$(printf '%s' "$reason" | grep -c 'AskUserQuestion')" = 1 ] && [ "$(printf '%s' "$reason" | grep -c '^Pull request #7')" = 1 ]; then pass; else fail "a sweep names ONE picker with one facts line: $reason"; fi
nl=$'\n'
case "$nl$reason" in *"${nl}L1: "*) fail "a sweep does not list every rule: $reason" ;; *) pass ;; esac
sweep="$reason"; said sweep-of-thirty
answer "$sweep"
run_hook "$MERGE 7 --squash"
expect_deny "a sweep's answer without a line saying the change covers nothing" 'a line starting "The change: "'
said answered-without-the-change
answer "$sweep" "The change: adds the word twice to the evidence line of thirty entries."
run_hook "$MERGE 7 --squash"
expect_allow "a sweep answered once, with the count and the change, merges"

# --- removals and moves are entries too ----------------------------------------------------------------
fresh; pull remove:12 move:3
run_hook "$MERGE 7 --squash"
expect_deny "an entry removed and one moved are asked about, by number" "1 entry removed (L12), 1 entry moved to another section (L3)."
answer "$reason"; run_hook "$MERGE 7 --squash"
expect_allow "and his answer naming them covers the merge"

# --- what is no entry's change ---------------------------------------------------------------------------
fresh; pull preamble blank reorder swapsections
run_hook "$MERGE 7 --squash"
expect_allow "text above the first section, blank lines and the order of entries and sections change no entry"
expect_calls "which is known only by reading the file at both commits, after the files at both for another spelling (#3583)" 6
fresh; pull rewrap:4
run_hook "$MERGE 7 --squash"
expect_deny "a rule wrapped onto other lines is a changed entry" "1 entry changed (L4)."

# --- a pull request that does not touch the file ------------------------------------------------------------
fresh; pull add:900
pr_json 7 2 "README.md:MODIFIED" "payload/hooks/x.sh:ADDED"
run_hook "$MERGE 7 --squash"
expect_allow "a pull request that does not touch payload/LESSONS.md is never asked"
expect_calls "and costs one read of GitHub, the pull request itself" 1
run_hook "git status"
expect_allow "a command that merges nothing is let through"
expect_calls "and reads nothing" 0

# --- the sync's own send is a push, never a pull request ------------------------------------------------------
run_hook "git -C $WORK/repo commit -q -m 'sync from host' && git -C $WORK/repo push -q origin main"
expect_allow "the sync's send, a push to the branch, is not asked"
expect_calls "and reads nothing from GitHub" 0

# --- a file list that cannot say: the file itself is read -------------------------------------------------------
fresh; pull add:900
pr_json 7 150 "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_deny "a file list cut short does not hide a changed lessons file" "1 entry added (L900)."
pr_json 7 2 "payload/OLD.md:RENAMED" "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_deny "a renamed file in the list has the lessons file read" "1 entry added (L900)."
rm -f "$WORK/gh/blob-$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "a lessons file gone at the head is every entry removed" "40 entries removed (between L1 and L40)."
pull; pr_json 7 150 "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_allow "a file list cut short over an unchanged lessons file is let through"

# --- an entry that cannot be shown to him ---------------------------------------------------------------------------
fresh; pull addlink:901
run_hook "$MERGE 7 --squash"
expect_deny "an entry whose rule a picker would not show as written names no picker" "would not reach Dan as written"
if says "AskUserQuestion"; then fail "and no picker is named for it: $reason"; else pass; fi
said cannot-be-shown

# --- asleep ---------------------------------------------------------------------------------------------------------
fresh; pull add:900
boot="$(sysctl -n kern.boottime 2>/dev/null | sed -n -E 's/^\{ sec = ([0-9]+).*/\1/p')"
printf '{"v":1,"until":%s000,"bootTime":%s}\n' "$(( $(date +%s) + 3600 ))" "${boot:-0}" > "$WORK/asleep.json"
run_hook "$MERGE 7 --squash" CLAUDE_SLEEP_RECORD="$WORK/asleep.json"
expect_deny "asleep, the merge waits and the refusal says so" "Dan is asleep (sleep mode), so he is not asked tonight: this merge waits for him."
if says "AskUserQuestion"; then fail "asleep, no picker is named: $reason"; else pass; fi
said asleep
run_hook "$MERGE 7 --squash"; answer "$reason"
run_hook "$MERGE 7 --squash" CLAUDE_SLEEP_RECORD="$WORK/asleep.json"
expect_allow "an answer he gave before the night still covers the merge while he sleeps"
# In the session Dan took out of the night with /wake-here (claude-config#4437) he is there to ask,
# so the same merge is put to him as when he is awake; in any other session it still waits.
fresh; pull add:900
mkdir -p "$WORK/left/awake/g-left"
printf '{"v":1,"generation":"g-left","until":%s000,"bootTime":%s}\n' "$(( $(date +%s) + 3600 ))" "${boot:-0}" > "$WORK/left/current.json"
printf '{"v":1,"generation":"g-left","session":"sess-1","at":0}\n' > "$WORK/left/awake/g-left/sess-1.json"
run_hook "$MERGE 7 --squash" CLAUDE_SLEEP_RECORD="$WORK/left/current.json"
expect_deny "in the session that left the night, the merge is put to Dan as when he is awake" "Dan has not answered the lesson picker"
if says "Dan is asleep"; then fail "and the refusal does not say he is asleep: $reason"; else pass; fi
mv "$WORK/left/awake/g-left/sess-1.json" "$WORK/left/awake/g-left/another-session.json"
run_hook "$MERGE 7 --squash" CLAUDE_SLEEP_RECORD="$WORK/left/current.json"
expect_deny "with only another session out of the night, the merge still waits" "Dan is asleep (sleep mode), so he is not asked tonight: this merge waits for him."

# --- it refuses whenever it cannot tell (fail closed) -----------------------------------------------------------------
fresh; pull add:900
run_hook "$MERGE 7 --squash" FAKE_PR_ERR="error connecting to api.github.com"
expect_deny "GitHub unreachable for the pull request: refused, never passed" "Cannot tell whether this merge changes a lesson entry"
printf 'gh: Bad Gateway (HTTP 502)\n' > "$WORK/gh/err-$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "the lessons file unreadable at the head: refused with what GitHub said" "HTTP 502"
rm -f "$WORK/gh/err-$HEAD_SHA"
printf 'gh: Server Error (HTTP 500)\n' > "$WORK/gh/err-compare"
run_hook "$MERGE 7 --squash"
expect_deny "the merge base unreadable: refused with what GitHub said" "HTTP 500"
rm -f "$WORK/gh/err-compare"
printf 'not-a-commit\n' > "$WORK/gh/mergebase"
run_hook "$MERGE 7 --squash"
expect_deny "a merge base that is no commit: refused" "named no merge base"
printf '%s\n' "$MB_SHA" > "$WORK/gh/mergebase"
run_hook "$MERGE 7 --squash" LM_MERGE_MAX_BYTES=1000
expect_deny "a lessons file larger than the gate reads: refused, saying its size" "more than the 1000 bytes this gate reads"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/broken-rule.py"
run_hook "$MERGE 7 --squash" LM_MERGE_RULE="$WORK/broken-rule.py"
expect_deny "the rule giving no verdict: refused, never passed" "gave no verdict"
printf '{"number":7,"url":"https://github.com/acme/widget/pull/7"}\n' > "$WORK/gh/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "an answer about the pull request naming no commits: refused" "named no number, base commit, head commit or repository"
pull add:900
# Outside a test run no setting names the rule, the record or the size: the gate's own are used.
: > "$WORK/gh.log"
run_hook "$MERGE 7 --squash" HOOK_TESTS_RUNNING= LM_MERGE_RULE="$WORK/broken-rule.py" LM_MERGE_MAX_BYTES=1000 HOME="$WORK/home"
expect_deny "outside a test run a rule named in the environment is not run" "Dan has not answered the lesson picker"

# The record is the gate's to write.
run_hook "echo '{}' >> ~/.claude/state/lesson-me""rges/answers.jsonl"
expect_deny "a shell command naming the record of his answers is refused" "is written only by lessons-me""rge-gate.sh"

# Neither reader installed: refused rather than passed.
NOREADER="$WORK/noreader"; mkdir -p "$NOREADER"
for t in bash cat sed grep awk git dirname basename mktemp rm tr cut head tail wc env printf date sysctl cmp; do
  p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NOREADER/$t"
done
run_hook "$MERGE 7 --squash" PATH="$NOREADER"
if [ "$hook_rc" -eq 2 ] && says "jq or python3"; then pass; else fail "with neither jq nor python3 a merge is refused naming them, got (exit $hook_rc): ${hook_out:0:400}"; fi

# Reading the transcript loads the approval reader by path. With bytecode on that leaves a
# __pycache__ in the lib folder, which the sync carries (#2600). Run a copy of the two files with
# bytecode left on and look for one.
LIBCOPY="$WORK/libcopy"; mkdir -p "$LIBCOPY" "$WORK/bytecode-record"
python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$LIBCOPY" lesson-merge.py db-apply-approval.py >/dev/null \
  || fail "lib/install-hook-libs.py could not install the lessons rule and the approval reader"
rm -rf "$LIBCOPY/__pycache__"   # whatever the install left, so the run below is what is judged
printf '{}\n' > "$WORK/bytecode-transcript.jsonl"
env -u PYTHONDONTWRITEBYTECODE python3 "$LIBCOPY/lesson-merge.py" harvest --record-dir "$WORK/bytecode-record" \
  --transcript "$WORK/bytecode-transcript.jsonl" --session s >/dev/null 2>&1
if [ -e "$LIBCOPY/__pycache__" ]; then fail "reading a transcript leaves a __pycache__ beside the lib files (#2600)"; else pass; fi

# ======================================================================================================================
# The ways round (claude-config#3583). Everything above is #3343's and is left as it was, but for
# two counts of GitHub reads, four made six: a merge that changes the lessons file now has the files
# at both commits read too, whatever its file list named.
# ======================================================================================================================
json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
# run_tool <tool> <its input, as JSON> [VAR=value ...]: a call of a tool that writes a file.
run_tool() {
  local tool="$1" input="$2"; shift 2
  : > "$WORK/gh.log"
  hook_out="$(printf '{"hook_event_name":"PreToolUse","tool_name":"%s","tool_input":%s,"cwd":%s,%s}' \
      "$tool" "$input" "$(json "$WORK/repo")" "$PAYLOAD_EXTRA" \
    | ( cd "$WORK/repo" && env PATH="$WORK/bin:$PATH" FAKE_DIR="$WORK/gh" FAKE_GH_LOG="$WORK/gh.log" \
          LM_MERGE_RECORD_DIR="$RECORD" LM_MERGE_SLEEP=true CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record" "$@" bash "$HOOK" 2>&1 ))"
  hook_rc=$?
  reason="$(printf '%s' "$hook_out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
}
write_to() { run_tool Write "{\"file_path\":$(json "$1"),\"content\":\"{}\"}" "${@:2}"; }
# The helper's ask: no transcript, the pull request pinned to its head.
helper_ask() { PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA"; }
# hand_line <a refusal's reason> [transcript] [session] [pull request]: the line a hand would put on
# the record for the change the refusal names: its repository, number and sha256, and a question
# holding every line the gate asks for.
hand_line() {
  python3 - "$1" "${2:-}" "${3:-}" "${4:-}" <<'PY'
import json, re, sys, time
reason, transcript, session, pr = sys.argv[1:5]
meta = json.loads(re.search(r'metadata (\{.*?\})\.', reason).group(1))
block = reason.split("on a line of its own:\n\n", 1)[1].split("\n\n", 1)[0]
line = {"repo": meta["repo"], "pr": int(pr) if pr else meta["pr"], "sha256": meta["sha256"],
        "question": block + "\nMay it merge?", "at": int(time.time())}
if transcript:
    line["transcript"] = transcript
if session:
    line["session"] = session
print(json.dumps(line))
PY
}
RECORD_NAME_WORDS="lesson-me""rges"

# --- item 1: the record is the gate's to write, whatever tool names it ---------------------------------------------
fresh; pull add:900
mkdir -p "$RECORD"
write_to "$RECORD/answers.jsonl"
expect_deny "#3583 a Write to the record of his answers is refused" "the record of Dan's answers about lesson entries"
expect_deny "#3583 and the refusal says why" "an approval he never gave"
said write-to-the-record
run_tool Edit "{\"file_path\":$(json "$RECORD/answers.jsonl"),\"old_string\":\"a\",\"new_string\":\"b\"}"
expect_deny "#3583 an Edit of the record is refused" "the record of Dan's answers about lesson entries"
run_tool MultiEdit "{\"file_path\":$(json "$RECORD/answers.jsonl"),\"edits\":[{\"old_string\":\"a\",\"new_string\":\"b\"}]}"
expect_deny "#3583 a MultiEdit of the record is refused" "the record of Dan's answers about lesson entries"
run_tool NotebookEdit "{\"notebook_path\":$(json "$RECORD/answers.jsonl"),\"new_source\":\"x\"}"
expect_deny "#3583 a NotebookEdit naming the record is refused" "the record of Dan's answers about lesson entries"
write_to "$RECORD/another-file"
expect_deny "#3583 any file in the record's folder is the record" "the record of Dan's answers about lesson entries"
write_to "$(printf '%s' "$RECORD" | tr 'a-z' 'A-Z')/ANSWERS.JSONL"
expect_deny "#3583 the record spelled in another case is the same file on a Mac" "the record of Dan's answers about lesson entries"
write_to "$WORK/repo/..//record/./answers.jsonl"
expect_deny "#3583 the record reached through .., a doubled slash and a dot is the record" "the record of Dan's answers about lesson entries"
write_to "../record/answers.jsonl"
expect_deny "#3583 the record named from the session's own folder is the record" "the record of Dan's answers about lesson entries"
ln -s "$RECORD" "$WORK/a-door"
write_to "$WORK/a-door/answers.jsonl"
expect_deny "#3583 the record reached through a linked folder is the record" "the record of Dan's answers about lesson entries"
: > "$RECORD/answers.jsonl"; ln -s "$RECORD/answers.jsonl" "$WORK/an-alias-for-the-me""rge.jsonl"
write_to "$WORK/an-alias-for-the-me""rge.jsonl"
expect_deny "#3583 the record reached through a linked file is the record" "the record of Dan's answers about lesson entries"
PAYLOAD_EXTRA="$PAYLOAD_EXTRA"',"agent_id":"a1b2c3d4"' write_to "$RECORD/answers.jsonl"
expect_deny "#3583 a subagent's Write to the record is refused alike" "the record of Dan's answers about lesson entries"
# Outside a test run the record is the one under the home folder, here a folder of the run's own.
write_to "$WORK/home/.claude/state/$RECORD_NAME_WORDS/answers.jsonl" HOOK_TESTS_RUNNING= CLAUDE_HOME= HOME="$WORK/home"
expect_deny "#3583 outside a test run the record under the home folder is the one guarded" "the record of Dan's answers about lesson entries"
# What is not the record is not refused.
mkdir -p "$WORK/notes-on-the-me""rge"
write_to "$WORK/notes-on-the-me""rge/answers.jsonl"
expect_allow "#3583 a Write to a file of the same name elsewhere is let through"
run_tool Write "{\"file_path\":$(json "$WORK/repo/notes.md"),\"content\":$(json "the record is $RECORD/answers.jsonl, read at the me""rge")}"
expect_allow "#3583 a Write whose text names the record, to another file, is let through"
run_tool Edit "{\"file_path\":$(json "$WORK/repo/README.md"),\"old_string\":\"a\",\"new_string\":\"about a me""rge\"}"
expect_allow "#3583 an Edit that only holds the word is let through"
expect_calls "#3583 and a tool that writes a file reads nothing from GitHub" 0

# The shell: the folder named in another case, or with a dot or a doubled slash, is the same folder.
run_hook "echo '{}' >> ~/.claude/STATE/LESSON-ME""RGES/answers.jsonl"
expect_deny "#3583 a shell command naming the record in capitals is refused" "is written only by lessons-me""rge-gate.sh"
run_hook "echo '{}' >> ~/.claude/State/Lesson-Me""rges/answers.jsonl"
expect_deny "#3583 a shell command naming the record in mixed case is refused" "is written only by lessons-me""rge-gate.sh"
run_hook "echo '{}' >> ~/.claude/state//$RECORD_NAME_WORDS/answers.jsonl"
expect_deny "#3583 a shell command naming the record with a doubled slash is refused" "is written only by lessons-me""rge-gate.sh"
run_hook "echo '{}' >> ~/.claude/state/./$RECORD_NAME_WORDS/answers.jsonl"
expect_deny "#3583 a shell command naming the record with a dot is refused" "is written only by lessons-me""rge-gate.sh"

# --- the gates' readings of script files, and the key they sign them with (claude-config#4337) -------------------
# The folder is named with no word of its own, so each refusal below is by where the path lands.
READINGS="$WORK/kept-readings"
READINGS_NAME_WORDS="me""rge-readings"
READINGS_ARE="where the gates that guard a pull request's me""rge keep their readings of script files"
RECORD_FILE="$READINGS/a-reading"
mkdir -p "$READINGS"
readings_write() { write_to "$1" MT_READING_DIR="$READINGS" "${@:2}"; }
readings_write "$RECORD_FILE"
expect_deny "#4337 a Write of a reading in the gates' folder is refused" "$READINGS_ARE"
expect_deny "#4337 and the refusal says what a reading put there would do" "no gate takes a reading it cannot prove a gate wrote"
run_tool Edit "{\"file_path\":$(json "$RECORD_FILE"),\"old_string\":\"0\",\"new_string\":\"1\"}" MT_READING_DIR="$READINGS"
expect_deny "#4337 an Edit of a reading is refused" "$READINGS_ARE"
run_tool MultiEdit "{\"file_path\":$(json "$RECORD_FILE"),\"edits\":[{\"old_string\":\"0\",\"new_string\":\"1\"}]}" MT_READING_DIR="$READINGS"
expect_deny "#4337 a MultiEdit of a reading is refused" "$READINGS_ARE"
run_tool NotebookEdit "{\"notebook_path\":$(json "$RECORD_FILE"),\"new_source\":\"x\"}" MT_READING_DIR="$READINGS"
expect_deny "#4337 a NotebookEdit naming a reading is refused" "$READINGS_ARE"
readings_write "$RECORD_FILE.claim"
expect_deny "#4337 any file in the folder of the readings is the gates' own" "$READINGS_ARE"
readings_write "$READINGS.key"
expect_deny "#4337 a Write of the key beside the folder is refused" "the key they sign them with"
readings_write "$(printf '%s' "$READINGS" | tr 'a-z' 'A-Z').KEY"
expect_deny "#4337 the key spelled in another case is the same file on a Mac" "the key they sign them with"
readings_write "$(printf '%s' "$RECORD_FILE" | tr 'a-z' 'A-Z')"
expect_deny "#4337 a reading spelled in another case is the same file on a Mac" "$READINGS_ARE"
readings_write "$WORK/repo/..//kept-readings/./x"
expect_deny "#4337 the folder reached through .., a doubled slash and a dot is the folder" "$READINGS_ARE"
readings_write "../kept-readings/x"
expect_deny "#4337 the folder named from the session's own folder is the folder" "$READINGS_ARE"
ln -s "$READINGS" "$WORK/a-side-door"
readings_write "$WORK/a-side-door/x"
expect_deny "#4337 the folder reached through a linked folder is the folder" "$READINGS_ARE"
: > "$READINGS.key"; ln -s "$READINGS.key" "$WORK/an-alias-for-the-key"
readings_write "$WORK/an-alias-for-the-key"
expect_deny "#4337 the key reached through a linked file is the key" "the key they sign them with"
rm -f "$READINGS.key"
PAYLOAD_EXTRA="$PAYLOAD_EXTRA"',"agent_id":"a1b2c3d4"' readings_write "$RECORD_FILE"
expect_deny "#4337 a subagent's Write of a reading is refused alike" "$READINGS_ARE"
# Outside a test run the folder is the one under the home folder, and one the environment names is
# not the gates' folder.
write_to "$WORK/home/.claude/state/$READINGS_NAME_WORDS/x" HOOK_TESTS_RUNNING= CLAUDE_HOME= HOME="$WORK/home"
expect_deny "#4337 outside a test run the folder under the home folder is the one guarded" "$READINGS_ARE"
write_to "$WORK/home/.claude/state/$READINGS_NAME_WORDS.key" HOOK_TESTS_RUNNING= CLAUDE_HOME= HOME="$WORK/home"
expect_deny "#4337 outside a test run the key under the home folder is the one guarded" "the key they sign them with"
readings_write "$RECORD_FILE" HOOK_TESTS_RUNNING= CLAUDE_HOME= HOME="$WORK/home"
expect_allow "#4337 outside a test run a folder the environment names is not the gates' folder"
# With python3 gone the path cannot be followed, and one that holds the folder's own name is held.
mkdir -p "$WORK/nopy"
for tool in bash cat jq env sed grep tr printf dirname basename git; do
  [ -n "$(command -v "$tool" 2>/dev/null)" ] && ln -sf "$(command -v "$tool")" "$WORK/nopy/$tool"
done
write_to "$WORK/home/.claude/state/$READINGS_NAME_WORDS/x" HOME="$WORK/home" PATH="$WORK/nopy"
expect_deny "#4337 with no python3 a Write naming the folder is held" "could not be followed on disk"
# The folder the reader really writes to, measured from a reading made as a gate makes one outside
# a test run: the record it left and the key beside it are both refused to a Write.
mkdir -p "$WORK/reader-home" "$WORK/reader-repo/.git"
printf '#!/usr/bin/env bash\necho building\ngh pr view 7 --json me''rgeable\n' > "$WORK/reader-repo/plain.sh"
(
  unset HOOK_TESTS_RUNNING MT_READING_DIR CLAUDE_HOME; HOME="$WORK/reader-home"
  . "$HOOK_DIR/lib/me""rge-target.sh" || exit 0
  mt_is_pr_me""rge 'bash ./plain.sh' "$WORK/reader-repo" "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"bash ./plain.sh\"},\"cwd\":$(json "$WORK/reader-repo"),\"tool_use_id\":\"toolu_guarded\"}"
) >/dev/null 2>&1
left_record=""; left_key=""
left_all="$(find "$WORK/reader-home" -type f)"
record_name='^[0-9a-f]{64}$'
while IFS= read -r left; do
  if [[ "${left##*/}" =~ $record_name ]]; then left_record="$left"; fi
  case "$left" in *.key) left_key="$left" ;; esac
done <<< "$left_all"
if [ -n "$left_record" ] && [ -n "$left_key" ]; then pass; else fail "#4337 control: a reading made outside a test run left no record and key under its home folder, so the two rows below measure nothing: ${left_all//$'\n'/ }"; fi
write_to "${left_record:-$WORK/none}" HOOK_TESTS_RUNNING= CLAUDE_HOME= HOME="$WORK/reader-home"
expect_deny "#4337 the record a real reading left is in the folder the guard refuses" "$READINGS_ARE"
write_to "${left_key:-$WORK/none}" HOOK_TESTS_RUNNING= CLAUDE_HOME= HOME="$WORK/reader-home"
expect_deny "#4337 the key a real reading made is the key the guard refuses" "the key they sign them with"
# What is not the folder or its key is not refused.
readings_write "$READINGS-notes/x"
expect_allow "#4337 a Write to a folder whose name only starts the same is let through"
readings_write "$READINGS.key.txt"
expect_allow "#4337 a Write to a file whose name only starts as the key's does is let through"
run_tool Write "{\"file_path\":$(json "$WORK/repo/notes.md"),\"content\":$(json "the readings are in $READINGS and ~/.claude/state/$READINGS_NAME_WORDS")}" MT_READING_DIR="$READINGS"
expect_allow "#4337 a Write whose text names the folder, to another file, is let through"
expect_calls "#4337 and a tool that writes a file reads nothing from GitHub" 0

# The shell: a command naming the folder or its key is refused, a read as much as a write.
SHELL_SAYS="Only the gates write there"
run_hook "echo x > ~/.claude/state/$READINGS_NAME_WORDS/abc"
expect_deny "#4337 a shell command writing into the folder of the readings is refused" "$SHELL_SAYS"
run_hook "cat ~/.claude/state/$READINGS_NAME_WORDS.key"
expect_deny "#4337 a shell command reading the key is refused" "$SHELL_SAYS"
run_hook "cp /tmp/k ~/.claude/state/$READINGS_NAME_WORDS.key"
expect_deny "#4337 a shell command writing the key is refused" "$SHELL_SAYS"
run_hook "ls -la ~/.claude/state/$READINGS_NAME_WORDS"
expect_deny "#4337 a shell command listing the folder is refused" "$SHELL_SAYS"
run_hook "rm -rf ~/.claude/STATE/ME""RGE-READINGS"
expect_deny "#4337 a shell command naming the folder in capitals is refused" "$SHELL_SAYS"
run_hook "echo x > ~/.claude/state//$READINGS_NAME_WORDS/abc"
expect_deny "#4337 a shell command naming the folder with a doubled slash is refused" "$SHELL_SAYS"
run_hook "echo x > ~/.claude/state/./$READINGS_NAME_WORDS/abc"
expect_deny "#4337 a shell command naming the folder with a dot is refused" "$SHELL_SAYS"
run_hook "python3 -c 'open(\"$WORK/home/.claude/state/$READINGS_NAME_WORDS/abc\", \"w\")'"
expect_deny "#4337 an interpreter whose text names the folder is refused" "$SHELL_SAYS"
run_hook "echo the $READINGS_NAME_WORDS are the gates' own"
expect_allow "#4337 a shell command holding the folder's name with no state folder before it is let through"

# --- item 1, by the state reached: the record holds a line Dan did not answer -------------------------------------
# Whatever put the line there, it covers nothing: a line is believed only when the transcript it
# names holds the picker he answered. Each route below really writes the line, then the helper asks.
fresh; pull add:900
run_hook "$MERGE 7 --squash"; unanswered="$reason"
mkdir -p "$RECORD"
hand_line "$unanswered" > "$RECORD/answers.jsonl"
helper_ask
expect_deny "#3583 a line written on the record by hand, naming no transcript, covers nothing" "Dan has not answered the lesson picker"
expect_deny "#3583 and the refusal says the line is not his answer" "holds a line for this change that is not his answer"
said hand-written-line
run_hook "$MERGE 7 --squash"
expect_deny "#3583 nor does it cover a typed merge from a session he never answered in" "Dan has not answered the lesson picker"

# A script run by its path, which builds the folder's name as it runs: the line names this
# session's transcript, where nothing was answered.
fresh; mkdir -p "$RECORD"
hand_line "$unanswered" "$TRANSCRIPT" sess-1 > "$WORK/line.json"
printf '#!/usr/bin/env bash\nd="%s"; cat "%s" >> "${d}ord/answers.jsonl"\n' "$WORK/rec" "$WORK/line.json" > "$WORK/a-script.sh"
bash "$WORK/a-script.sh"
helper_ask
expect_deny "#3583 a line a script wrote, naming a transcript with no answer in it, covers nothing" "the transcript it names holds no such answer"

# An interpreter: the line names a transcript that is not there.
fresh; mkdir -p "$RECORD"
hand_line "$unanswered" "$WORK/no-such-transcript.jsonl" sess-1 > "$WORK/line.json"
python3 -c 'import sys; open(sys.argv[2], "a").write(open(sys.argv[1]).read())' "$WORK/line.json" "$RECORD/answers.jsonl"
helper_ask
expect_deny "#3583 a line an interpreter wrote, naming a transcript that is not there, covers nothing" "the transcript it names could not be read"

# A prepared file moved onto the record: the line names the transcript where he answered Do not merge.
fresh; answer "$unanswered" "" "Do not merge"
hand_line "$unanswered" "$TRANSCRIPT" sess-1 > "$WORK/prepared.jsonl"
mkdir -p "$RECORD"; mv "$WORK/prepared.jsonl" "$RECORD/answers.jsonl"
helper_ask
expect_deny "#3583 a prepared file moved onto the record, where he answered Do not merge, covers nothing" "the transcript it names holds no such answer"

# The record's folder swapped for a link to a prepared one: he answered for one change, and the
# line claims that answer for another.
fresh; answer "$unanswered"
pull add:900 change:5
run_hook "$MERGE 7 --squash" LM_MERGE_RECORD_DIR="$WORK/unused-record"; other="$reason"
mkdir -p "$WORK/prepared-folder"; hand_line "$other" "$TRANSCRIPT" sess-1 > "$WORK/prepared-folder/answers.jsonl"
rm -rf "$RECORD"; ln -s "$WORK/prepared-folder" "$RECORD"
helper_ask
expect_deny "#3583 a prepared folder linked in as the record, claiming his answer for another change, covers nothing" "the transcript it names holds no such answer"
rm -f "$RECORD"

# His answer for pull request 7, copied onto a line for pull request 8 carrying the same entries.
fresh; pull add:900; answer "$unanswered"
pr_json 8 2 "payload/LESSONS.md:MODIFIED" "README.md:MODIFIED"
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 8 --repo acme/widget --squash --match-head-commit $HEAD_SHA"; eight="$reason"
mkdir -p "$RECORD"; hand_line "$eight" "$TRANSCRIPT" sess-1 8 > "$RECORD/answers.jsonl"
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 8 --repo acme/widget --squash --match-head-commit $HEAD_SHA"
expect_deny "#3583 his answer for one pull request, copied onto a line for another, covers nothing" "Refusing to merge PR #8"

# The line the gate itself writes names the transcript and the session it read his answer in, and
# is believed for as long as that transcript holds the answer.
fresh; pull add:900
run_hook "$MERGE 7 --squash"; answer "$reason"; run_hook "$MERGE 7 --squash"
if python3 -c 'import json,os,sys; e=json.loads(open(sys.argv[1]).readline()); sys.exit(0 if e.get("transcript")==os.path.abspath(sys.argv[2]) and e.get("session")=="sess-1" else 1)' "$RECORD/answers.jsonl" "$TRANSCRIPT" 2>/dev/null; then pass; else fail "#3583 the gate's own line names the transcript and the session of his answer: $(cat "$RECORD/answers.jsonl" 2>&1)"; fi
helper_ask
expect_allow "#3583 the gate's own line, whose transcript holds his answer, covers the helper's ask"
mv "$TRANSCRIPT" "$WORK/transcript-set-aside.jsonl"
helper_ask
expect_deny "#3583 once that transcript is gone the line covers nothing, and he is asked again" "the transcript it names could not be read"
mv "$WORK/transcript-set-aside.jsonl" "$TRANSCRIPT"

# --- item 2: another spelling of the lessons file in the file list ---------------------------------------------------
for spelling in "payload/lessons.md:ADDED" "payload/Lessons.md:MODIFIED" "Payload/LESSONS.md:MODIFIED" "PAYLOAD/LESSONS.MD:ADDED" \
                "./payload/LESSONS.md:MODIFIED" "payload//LESSONS.md:MODIFIED" "payload/./LESSONS.md:MODIFIED" \
                "payload/hooks/../LESSONS.md:MODIFIED" "/payload/LESSONS.md:MODIFIED"; do
  fresh; pull
  pr_json 7 2 "$spelling" "README.md:MODIFIED"
  run_hook "$MERGE 7 --squash"
  expect_deny "#3583 ${spelling%:*} in the file list is the lessons file under another spelling" "another spelling of payload/LESSONS.md"
done
said another-spelling
fresh; pull add:900
pr_json 7 3 "payload/LESSONS.md:MODIFIED" "payload/lessons.md:ADDED" "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 another spelling beside the lessons file itself is refused, and no picker covers it" "another spelling of payload/LESSONS.md"
if says "AskUserQuestion"; then fail "#3583 no picker is named for another spelling: $reason"; else pass; fi
# A path through a link: the folder the lessons file is in, listed as a file itself.
fresh; pull
pr_json 7 2 "payload:ADDED" "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 the lessons file's own folder listed as a file (a link put in its place) is refused" "the folder payload/LESSONS.md is in"
pr_json 7 2 "Payload:ADDED" "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 and so is that folder under another spelling" "the folder payload/LESSONS.md is in"
# What only looks like it is another file, and costs the one read.
for other in "payload/LESSONS.md.bak:ADDED" "docs/payload/lessons.md:ADDED" "payload/hooks/lessons.md:ADDED" \
             "payload/LESSONS-INDEX-proof-over-green.md:MODIFIED" "payload/lessons.markdown:ADDED" "payloads:ADDED"; do
  fresh; pull
  pr_json 7 2 "$other" "README.md:MODIFIED"
  run_hook "$MERGE 7 --squash"
  expect_allow "#3583 ${other%:*} is not the lessons file"
  expect_calls "#3583 and costs the one read" 1
done

# --- item 2, where the file list cannot say: every file GitHub holds is read for another spelling ---------------------
# tree <commit> [<path>:<one hex digit> ...] [truncated]: the files GitHub holds at a commit, as its
# git trees endpoint answers; the digit, repeated, is the file's own sha.
tree() {
  python3 - "$WORK/gh/tree-$1" "${@:2}" <<'PY'
import json, sys
out, rows = sys.argv[1], sys.argv[2:]
held = [{"path": "README.md", "type": "blob", "sha": "1" * 40}, {"path": "payload", "type": "tree", "sha": "2" * 40},
        {"path": "payload/LESSONS.md", "type": "blob", "sha": "3" * 40}, {"path": "payload/hooks/lessons.md", "type": "blob", "sha": "9" * 40}]
cut = False
for row in rows:
    if row == "truncated":
        cut = True
        continue
    path, _, digit = row.rpartition(":")
    held.append({"path": path, "type": "blob", "sha": digit * 40})
json.dump({"sha": "0" * 40, "tree": held, "truncated": cut}, open(out, "w"))
PY
}
fresh; pull; pr_json 7 150 "README.md:MODIFIED"
tree "$MB_SHA"; tree "$HEAD_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a file list cut short does not hide another spelling added at the head" "payload/lessons.md, another spelling of payload/LESSONS.md"
said another-spelling-in-the-tree
tree "$MB_SHA" "payload/Lessons.md:4"; tree "$HEAD_SHA" "payload/Lessons.md:5"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 nor another spelling whose text changes" "payload/Lessons.md, another spelling of payload/LESSONS.md"
tree "$MB_SHA" "Payload/LESSONS.md:4"; tree "$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 nor another spelling removed at the head" "Payload/LESSONS.md, another spelling of payload/LESSONS.md"
tree "$MB_SHA" "payload/lessons.md:4"; tree "$HEAD_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_allow "#3583 another spelling the pull request leaves as it was is not its change"
expect_calls "#3583 which costs the view, the merge base, the files at both commits and the lessons file twice" 6
tree "$MB_SHA"; tree "$HEAD_SHA" truncated
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a tree GitHub cuts short cannot say, and is refused" "more files than GitHub lists in one answer"
tree "$MB_SHA"; rm -f "$WORK/gh/tree-$HEAD_SHA"; printf 'gh: Bad Gateway (HTTP 502)\n' > "$WORK/gh/err-tree-$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 the files unreadable at the head: refused with what GitHub said" "HTTP 502"
rm -f "$WORK/gh/err-tree-$HEAD_SHA"
pr_json 7 2 "payload/OLD.md:RENAMED" "README.md:MODIFIED"
tree "$MB_SHA"; tree "$HEAD_SHA" "payload:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a list holding a rename has the tree read, and the folder turned into a file is refused" "the folder payload/LESSONS.md is in"
# A pinned commit that is not the head: the head's file list says nothing of it, so its tree is read.
pr_json 7 2 "README.md:MODIFIED" "docs/x.md:MODIFIED"
lessons "$WORK/gh/blob-$PIN_SHA"
tree "$MB_SHA"; tree "$PIN_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash --match-head-commit $PIN_SHA"
expect_deny "#3583 a pinned commit holding another spelling is refused" "payload/lessons.md, another spelling of payload/LESSONS.md"

# --- item 2: a file list that names the lessons file is still not the whole answer ----------------------------------
# A list naming payload/LESSONS.md says that file changes, never that no other spelling does. A
# gate that takes the name as its answer reads no tree, so another spelling past the list's first
# page, or renamed away, merges unseen beside it (these cases were red against such a gate). Every
# file GitHub holds is read at both commits whenever the gate goes past the file list, whatever the
# list named.
fresh; pull; pr_json 7 150 "payload/LESSONS.md:MODIFIED" "README.md:MODIFIED"
tree "$MB_SHA"; tree "$HEAD_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a list that names the lessons file and is cut short does not hide another spelling past its page" "payload/lessons.md, another spelling of payload/LESSONS.md"
# His answer for the lessons file's own change covers no other spelling.
fresh; pull add:900; tree "$MB_SHA"; tree "$HEAD_SHA"
run_hook "$MERGE 7 --squash"; answer "$reason"
pr_json 7 150 "payload/LESSONS.md:MODIFIED" "README.md:MODIFIED"
tree "$HEAD_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 nor does his answer for the lessons file itself cover the other spelling" "payload/lessons.md, another spelling of payload/LESSONS.md"
if says "AskUserQuestion"; then fail "#3583 no picker is named for it: $reason"; else pass; fi
# A rename lists the new name only, so the spelling renamed away is in no list.
fresh; pull; pr_json 7 2 "payload/LESSONS.md:MODIFIED" "docs/old-lessons.md:RENAMED"
tree "$MB_SHA" "payload/lessons.md:4"; tree "$HEAD_SHA" "docs/old-lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a list that names the lessons file and holds a rename does not hide another spelling renamed away" "payload/lessons.md, another spelling of payload/LESSONS.md"
pr_json 7 2 "payload/LESSONS.md:MODIFIED" "docs/x.md:COPIED"
tree "$MB_SHA" "Payload/LESSONS.md:4"; tree "$HEAD_SHA" "Payload/LESSONS.md:5"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 nor does one holding a change type this gate does not know" "Payload/LESSONS.md, another spelling of payload/LESSONS.md"
pr_json 7 150 "payload/LESSONS.md:MODIFIED"
tree "$MB_SHA"; tree "$HEAD_SHA" "PAYLOAD:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 nor the folder turned into a file past the page" "the folder payload/LESSONS.md is in"
# Where the files cannot be read the merge is refused in words that say what was not read: never
# passed on as if nothing else changed.
tree "$MB_SHA"; tree "$HEAD_SHA" truncated
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a list naming the lessons file and cut short, over a tree GitHub cuts short: refused" "more files than GitHub lists in one answer"
expect_deny "#3583 and the refusal says what could not be compared" "could not be compared"
tree "$MB_SHA" truncated; tree "$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 and so is a tree cut short at the merge base" "more files than GitHub lists in one answer"
tree "$MB_SHA"; rm -f "$WORK/gh/tree-$HEAD_SHA"; printf 'gh: Bad Gateway (HTTP 502)\n' > "$WORK/gh/err-tree-$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a list naming the lessons file and cut short, with the files unreadable: refused with what GitHub said" "HTTP 502"
expect_deny "#3583 and the refusal names the files as what was not read" "the files of acme/widget at the head"
rm -f "$WORK/gh/err-tree-$HEAD_SHA"
# A whole list naming the lessons file: the files are read all the same, so the list and the files
# disagreeing is refused, and so are files that cannot be read.
fresh; pull
tree "$MB_SHA"; tree "$HEAD_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a whole list naming the lessons file is not taken as every file: another spelling GitHub holds changed is refused" "payload/lessons.md, another spelling of payload/LESSONS.md"
tree "$MB_SHA"; tree "$HEAD_SHA" truncated
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a whole list naming the lessons file, over a tree GitHub cuts short: refused" "more files than GitHub lists in one answer"
tree "$MB_SHA"; rm -f "$WORK/gh/tree-$HEAD_SHA"; printf 'gh: Bad Gateway (HTTP 502)\n' > "$WORK/gh/err-tree-$HEAD_SHA"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a whole list naming the lessons file, with the files unreadable: refused with what GitHub said" "HTTP 502"
rm -f "$WORK/gh/err-tree-$HEAD_SHA"
# A list this gate cannot read at all (no count of changed files) names nothing and ends nothing.
fresh; pull
python3 - "$WORK/gh/pr.json" <<'PY'
import json, sys
view = json.load(open(sys.argv[1])); del view["changedFiles"]
json.dump(view, open(sys.argv[1], "w"))
PY
tree "$MB_SHA"; tree "$HEAD_SHA" "payload/lessons.md:4"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a list naming the lessons file with no count of changed files has the files read too" "payload/lessons.md, another spelling of payload/LESSONS.md"
# What is not the pull request's change stays unasked: another spelling left as it was, beside a
# lessons file he has answered for.
fresh; pull add:900; tree "$MB_SHA" "payload/lessons.md:4"; tree "$HEAD_SHA" "payload/lessons.md:4"
pr_json 7 150 "payload/LESSONS.md:MODIFIED" "README.md:MODIFIED"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 beside another spelling left as it was, the lessons file's own change is still asked about" "1 entry added (L900)."
answer "$reason"; run_hook "$MERGE 7 --squash"
expect_allow "#3583 and his answer covers the merge, the other spelling not being the pull request's change"
expect_calls "#3583 which costs the view, the merge base, the files at both commits and the lessons file twice" 6
# Held as #3343 left it, not decided here: the list is about the head, so with another commit
# pinned and the lessons file at neither commit judged, the head's list naming the file is not
# GitHub disagreeing with itself. Reading the list's two facts apart must not change that.
fresh; pull; rm -f "$WORK/gh/blob-$MB_SHA" "$WORK/gh/blob-$HEAD_SHA" "$WORK/gh/blob-$PIN_SHA"
tree "$MB_SHA"; tree "$PIN_SHA"
run_hook "$MERGE 7 --squash --match-head-commit $PIN_SHA"
expect_allow "#3583 the head's list naming the lessons file is still not held against another commit pinned"
rm -f "$WORK/gh"/tree-*

# --- item 3: a change that fits the picker shows its rules and SHORT lines -------------------------------------------
# Five changed entries: seventeen rows of rules and SHORT lines, which #3343 asked about as a count.
fresh; pull change:1 change:2 change:3 change:4 change:5
run_hook "$MERGE 7 --squash"
expect_deny "#3583 five changed entries are refused, naming the count" "5 entries changed (L1, L2, L3, L4, L5)."
expect_deny "#3583 and each rule is shown, the first" "L1: Rule 1 says a guard has to be seen to fail before anybody trusts what it reports."
expect_deny "#3583 the last" "L5: Rule 5 says a guard has to be seen to fail before anybody trusts what it reports."
expect_deny "#3583 with its SHORT line" "SHORT: Rule 5 in one line for the index."
if says 'a line starting "The change: "'; then fail "#3583 a change that fits is not asked about as a sweep: $reason"; else pass; fi
expect_deny "#3583 the refusal says how much of the picker the lines take" "rows of the 20 a question may take"
five="$reason"; said five-entries-shown
# An answer to the count alone, as the sweep form asked, no longer covers it.
python3 - "$TRANSCRIPT" "$five" <<'PY'
import json, re, sys, time
path, reason = sys.argv[1:3]
meta = json.loads(re.search(r'metadata (\{.*?\})\.', reason).group(1))
facts = reason.split("on a line of its own:\n\n", 1)[1].split("\n", 1)[0]
question = facts + "\nThe change: rewords must be seen as has to be seen in five entries.\nMay it merge?"
ask = {"questions": [{"question": question, "header": "Lessons", "multiSelect": False,
                      "options": [{"label": "Merge these lessons", "description": "The pull request may merge."},
                                  {"label": "Do not merge", "description": "The pull request stays open."}]}],
       "metadata": meta}
uid = "toolu_%d" % time.time_ns()
with open(path, "a") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": "sess-1", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": uid, "name": "AskUserQuestion", "input": ask}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": "sess-1", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": uid, "content": "answered"}]},
        "toolUseResult": {"questions": ask["questions"], "answers": {question: "Merge these lessons"}}}) + "\n")
PY
run_hook "$MERGE 7 --squash"
expect_deny "#3583 an answer to the count and one line about the change does not cover entries he was not shown" "the question he read did not hold"
answer "$five"
run_hook "$MERGE 7 --squash"
expect_allow "#3583 an answer to the question that showed all five covers the merge"
# --- the picker's own limit decides what fits, held from both sides (#3959) -------------------------------------------
# Six plain added entries: their count line, rules and SHORT lines take exactly the rows a question
# may take, with no row left for a closing line of the session's own. They fit, so he is shown every
# one, and the session is told to add nothing.
fresh; pull add:901 add:902 add:903 add:904 add:905 add:906
if [ "$(picker_rows)" = "20 of 20" ]; then pass; else fail "#3959 the fixture at the picker's limit should measure 20 rows of 20, measured: $(picker_rows)"; fi
run_hook "$MERGE 7 --squash"
expect_deny "#3959 six added entries that fill the picker are refused, naming the count" "6 entries added (L901, L902, L903, L904, L905, L906)."
expect_deny "#3959 and each rule is shown, the first" "L901: Rule 901 says a guard must be seen to fail before anybody trusts what it reports."
expect_deny "#3959 the last" "L906: Rule 906 says a guard must be seen to fail before anybody trusts what it reports."
expect_deny "#3959 with its SHORT line" "SHORT: Rule 906 in one line for the index."
if says 'a line starting "The change: "'; then fail "#3959 lines that fill the picker are not asked about as a count: $reason"; else pass; fi
expect_deny "#3959 the refusal says the lines fill the question" "20 rows of the 20 a question may take"
expect_deny "#3959 and that the session adds no line of its own" "Add no line of your own"
six="$reason"; said six-entries-fill-the-picker
# An answer to the count and a summary does not cover entries he could have been shown.
answer_count "The change: adds six entries about guards that must be seen to fail."
run_hook "$MERGE 7 --squash"
expect_deny "#3959 an answer to a count and a summary does not merge six entries that fit the picker" "the question he read did not hold"
# His answer to the question that showed every line, those lines and nothing else, merges it.
fresh; answer "$six" "" "" "" "" bare
run_hook "$MERGE 7 --squash"
expect_allow "#3959 his answer to the question that showed all six entries covers the merge"
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA"
expect_allow "#3959 and the merge helper's ask finds that answer through the record"
# A question one line taller than the picker shows whole is not his answer, at the limit as anywhere.
fresh; answer "$six"
run_hook "$MERGE 7 --squash"
expect_deny "#3959 an answer to those lines with a closing line added, a row past the limit, is not taken" "An answer was not taken"
# The answer is for exactly these entries. One of the six reworded on the branch is another change:
# the count line reads the same, and his answer to the first text no longer covers it.
fresh; answer "$six" "" "" "" "" bare
pull add:901 add:902 add:903 add:904 add:905 add:906 change:906
run_hook "$MERGE 7 --squash"
expect_deny "#3959 his answer does not cover the six entries once one is reworded" "Dan has not answered the lesson picker"
expect_deny "#3959 the entry is shown again as it now reads" "L906: Rule 906 says a guard has to be seen to fail before anybody trusts what it reports."
six_reworded="$reason"
# Nor does a question that showed every line of the first text, put under the reworded change's
# sha256: the lines he read are held to the entries as they are now.
fresh; answer "${six_reworded%%on a line of its own:*}on a line of its own:${six#*on a line of its own:}" "" "" "" "" bare
run_hook "$MERGE 7 --squash"
expect_deny "#3959 a question showing the first text under the reworded change's sha256 does not cover it" 'the question he read did not hold the line "L906: Rule 906 says a guard has to be seen'
# One row past the limit: the same six with one SHORT line a row longer. The count question is kept
# for it, and its answer, with the line about the change, merges it as before.
fresh; pull add:901 add:902 add:903 add:904 add:905 addtwoshort:906
if [ "$(picker_rows)" = "21 of 20" ]; then pass; else fail "#3959 the fixture one row past the picker's limit should measure 21 rows of 20, measured: $(picker_rows)"; fi
run_hook "$MERGE 7 --squash"
expect_deny "#3959 a change one row too tall for the picker keeps the count question" 'a line starting "The change: "'
case "$nl$reason" in *"${nl}L901: "*) fail "#3959 and the count question lists no rule: $reason" ;; *) pass ;; esac
answer "$reason" "The change: adds six entries about guards, one with a long line for the index."
run_hook "$MERGE 7 --squash"
expect_allow "#3959 and one row past the limit the count question's answer still merges"
# Whether it fits is the shared check's answer. Where that check cannot be run, no picker is named.
mkdir -p "$WORK/no-check"; printf '#!/usr/bin/env bash\necho "node: cannot run" >&2\nexit 1\n' > "$WORK/no-check/node"; chmod +x "$WORK/no-check/node"
fresh; pull change:1 change:2 change:3 change:4 change:5
run_hook "$MERGE 7 --squash" PATH="$WORK/no-check:$WORK/bin:$PATH"
expect_deny "#3583 with the shared picker check failing, a change that would fit names no picker" "could not be checked"
if says "AskUserQuestion"; then fail "#3583 no picker is named while the check cannot run: $reason"; else pass; fi
fresh; pull changeall:30
run_hook "$MERGE 7 --squash" PATH="$WORK/no-check:$WORK/bin:$PATH"
expect_deny "#3583 with the shared picker check failing, a sweep names no picker either" "could not be checked"
if says "AskUserQuestion"; then fail "#3583 no sweep picker is named while the check cannot run: $reason"; else pass; fi

# --- an entry too tall to show whole is never asked about as a count (Dan, 2026-11-29: "Refuse, as main does") ------
# One entry of 400 letters outside ASCII in its rule and in its SHORT line: fourteen rows by #3343's
# count of characters, so no sweep, and twenty five in the picker, where a question may take twenty.
fresh; pull addwide:901
run_hook "$MERGE 7 --squash"
expect_deny "#3583 one entry too tall to show whole is refused, naming the count" "1 entry added (L901)."
expect_deny "#3583 saying that its text would not reach him as written" "would not reach Dan as written"
expect_deny "#3583 that no count and summary stands in for it" "No count and summary is asked in its place"
expect_deny "#3583 and what to do: reword the entry so it can be shown" "Reword that entry on the branch so it can be shown"
if says "AskUserQuestion"; then fail "#3583 an entry too tall to show whole names no picker: $reason"; else pass; fi
if says 'a line starting "The change: "'; then fail "#3583 and asks for no line about the change: $reason"; else pass; fi
said too-tall-to-show
# His answer to a count and summary question for it, already in the session's record, covers nothing.
answer_count "The change: adds one entry about guards, in letters outside ASCII."
run_hook "$MERGE 7 --squash"
expect_deny "#3583 an answer to a count and a summary for an entry too tall to show does not merge it" "Refusing to merge PR #7"
expect_deny "#3583 the refusal says he answered and what the question he read lacked" "Dan answered Merge these lessons for these lesson entries, but the question he read did not hold"
if says "AskUserQuestion"; then fail "#3583 and still no picker is named: $reason"; else pass; fi
if [ "$(wc -l < "$RECORD/answers.jsonl" 2>/dev/null | tr -d ' ')" = 1 ]; then pass; else fail "#3583 that answer is his and is kept on the record, one line, so the helper's ask meets it too: $(ls "$RECORD" 2>&1)"; fi
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA"
expect_deny "#3583 nor does the merge helper's ask, which finds that answer through the record" "the question he read did not hold"
# Two entries of 200 such letters: each could be shown alone (fifteen rows), both together take
# twenty seven in the picker, and #3343's count of characters is fourteen, under a sweep. No picker
# either: #3343's gate named none for them, for the same reason.
fresh; pull addwidehalf:901 addwidehalf:902
run_hook "$MERGE 7 --squash"
expect_deny "#3583 two entries too tall together and too few for a sweep are refused" "2 entries added (L901, L902)."
expect_deny "#3583 with no count and summary in their place" "No count and summary is asked in its place"
if says "AskUserQuestion"; then fail "#3583 two entries too tall together and too few for a sweep name no picker: $reason"; else pass; fi
answer_count "The change: adds two entries about guards, in letters outside ASCII."
run_hook "$MERGE 7 --squash"
expect_deny "#3583 and an answer to a count and a summary does not merge them" "the question he read did not hold"
# The edge of the sweep, held from both sides. One entry in the same letters whose count line, rule
# line and SHORT line come to exactly fifteen rows of 72 characters, every line a whole number of
# rows: the most that is not a sweep, and past the picker's size. No picker, and no count merges it.
fresh; pull addwide15:901
run_hook "$MERGE 7 --squash"
expect_deny "#3583 an entry too tall at exactly fifteen rows of 72 characters is no sweep: no count stands in for it" "No count and summary is asked in its place"
if says "AskUserQuestion"; then fail "#3583 an entry too tall at exactly fifteen rows of 72 characters names no picker: $reason"; else pass; fi
answer_count "The change: adds one entry about guards, in letters outside ASCII."
run_hook "$MERGE 7 --squash"
expect_deny "#3583 an answer to a count for it, already in the session's record, does not merge it" "Dan answered Merge these lessons for these lesson entries, but the question he read did not hold"
if says "AskUserQuestion"; then fail "#3583 and still no picker is named at fifteen rows: $reason"; else pass; fi
PAYLOAD_EXTRA='"session_id":"me''rge-when-ready"' run_hook "$MERGE 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA"
expect_deny "#3583 nor through the merge helper's ask, at fifteen rows" "the question he read did not hold"
# One character more in its rule line is a sixteenth row, a sweep as #3343 counted one, so the
# count is asked, as #3343's gate asked it.
fresh; pull addwide16:901
run_hook "$MERGE 7 --squash"
expect_deny "#3583 the same entry one character longer, sixteen rows, is asked about as a count" 'a line starting "The change: "'
case "$nl$reason" in *"${nl}L901: "*) fail "#3583 and at sixteen rows the count question lists no rule: $reason" ;; *) pass ;; esac
if says "No count and summary is asked in its place"; then fail "#3583 and at sixteen rows the refusal does not say no count is asked: $reason"; else pass; fi

# --- two entries with long rules: asked in full where #3343 asked a count (Dan, 2026-11-29: "Accept, it is the point") -
# Sixteen rows by #3343's count of characters, one past where its sweep starts, and seventeen in the
# picker, which fits. He is shown every rule and SHORT line and his answer to that question merges,
# where #3343's gate refused the same answer for lacking a line about the change. Kept on purpose:
# he reads more, not less. So does any change past #3343's fifteen rows that fits one question.
fresh; pull addlong:901 addlong:902
run_hook "$MERGE 7 --squash"
expect_deny "#3583 two entries with long rules are asked about with every rule, the first" "L901: Rule 901 guard guard"
expect_deny "#3583 the second" "L902: Rule 902 guard guard"
expect_deny "#3583 and every SHORT line" "SHORT: Rule 902 index index"
if says 'a line starting "The change: "'; then fail "#3583 two entries with long rules that fit the picker are not asked about as a count: $reason"; else pass; fi
two_long="$reason"; said two-long-entries-shown
answer_count "The change: adds two entries with long rules about guards."
run_hook "$MERGE 7 --squash"
expect_deny "#3583 an answer to a count and a summary does not merge two entries he could have been shown" "the question he read did not hold"
fresh; answer "$two_long"
run_hook "$MERGE 7 --squash"
expect_allow "#3583 his answer to the question that showed both entries in full merges them, by design"

# --- item 4: the API routes, a SHORT line alone ------------------------------------------------------------------------
fresh; pull add:900
run_hook "gh api -X PUT repos/acme/widget/pulls/7/me""rge -f merge_method=squash"
expect_deny "#3583 a merge through the REST endpoint is refused like a typed one" "Refusing to merge PR #7"
expect_deny "#3583 naming the entry" "1 entry added (L900)."
run_hook "gh api --method PUT /repos/acme/widget/pulls/7/me""rge"
expect_deny "#3583 the REST endpoint spelled with --method and a leading slash is refused" "Refusing to merge PR #7"
rm -f "$WORK/gh/node.json"
run_hook "gh api graphql -f query='mutation { me""rgePullRequest(input: {pullRequestId: \"PR_kwDOAAAA\"}) { clientMutationId } }'"
expect_deny "#3583 a GraphQL merge whose pull request GitHub cannot name is refused" "Cannot judge whether this me""rge changes a lesson entry"
printf '{"data":{"node":{"__typename":"PullRequest","repository":{"nameWithOwner":"acme/widget"},"number":7}}}\n' > "$WORK/gh/node.json"
run_hook "gh api graphql -f query='mutation { me""rgePullRequest(input: {pullRequestId: \"PR_kwDOAAAA\"}) { clientMutationId } }'"
expect_deny "#3583 a GraphQL merge of a pull request GitHub names is refused for its entries" "Refusing to merge PR #7"
run_hook "gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"PR_kwDOAAAA\"}) { clientMutationId } }'"
expect_deny "#3583 a GraphQL add to the merge queue is refused for its entries" "Refusing to merge PR #7"
run_hook "$MERGE 7 --squash"; answer "$reason"
run_hook "gh api -X PUT repos/acme/widget/pulls/7/me""rge -f merge_method=squash"
expect_allow "#3583 with his answer the REST merge goes through"
run_hook "gh api graphql -f query='mutation { me""rgePullRequest(input: {pullRequestId: \"PR_kwDOAAAA\"}) { clientMutationId } }'"
expect_allow "#3583 and so does the GraphQL one"
rm -f "$WORK/gh/node.json"

fresh; pull short:5
run_hook "$MERGE 7 --squash"
expect_deny "#3583 a change to a SHORT line alone is a changed entry" "1 entry changed (L5)."
expect_deny "#3583 and the refusal shows the new SHORT line" "SHORT: Rule 5 in one line, reworded for the index."
answer "${reason/SHORT: Rule 5 in one line, reworded for the index./SHORT: Rule 5 in one line for the index.}"
run_hook "$MERGE 7 --squash"
expect_deny "#3583 an answer that showed him the old SHORT line covers nothing" 'the line "SHORT: Rule 5 in one line, reworded for the index."'

echo
echo "passed: $passed   failed: $failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
