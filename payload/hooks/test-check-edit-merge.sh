#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$HOOK_DIR/require-verification-run.sh"
SCRIPTS="$HOOK_DIR/../skills/verification-guides/scripts"
MERGE="gh pr me""rge"
NEW="The list shows every sent invoice, newest first."
unset ALLOW_UNVERIFIED_MERGE MT_GATE_READ_BUDGET_SECONDS CLAUDE_DETACHED_RUN
export HOOK_TESTS_RUNNING=1 CLAUDE_SLEEP_RECORD="/nonexistent/sleep-record.json"

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-check-edit.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export MT_SIGNIN_LEDGER_DIR="$WORK/gh-signin"
. "$HOOK_DIR/lib/verification-run-fixture.sh" || {
  echo "FAIL: $(basename "$0"): lib/verification-run-fixture.sh is missing, so there is no pull request to run the gate against. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

fresh() {  # $1 = fixture spec
  setup "$1"
  RECORD="$WORK/case$N/record"; TRANSCRIPT="$WORK/case$N/transcript.jsonl"
  : > "$TRANSCRIPT"
}
session() { printf '{"session_id":"sess-1","transcript_path":"%s"}' "$TRANSCRIPT"; }
merge() {  # $1 = extra payload JSON ; sets out and reason
  out="$(payload "$MERGE 7 --squash --match-head-commit $HEAD" "$REPO" "${1:-}" | ( cd "$REPO" && PATH="$WORK/bin:$PATH" \
    FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" VR_SLEEP=true LM_MERGE_RECORD_DIR="$RECORD" bash "$HOOK" 2>&1 ))"
  reason="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
}
refused() {  # $1 = what, $2.. = needles
  local what="$1" n; shift
  [ -n "$reason" ] || { fail "$what: not refused: ${out:0:500}"; return; }
  for n in "$@"; do
    [[ "$reason" == *"$n"* ]] || { fail "$what: the refusal does not say [$n]: ${reason:0:1500}"; return; }
  done
  pass
}
allowed() {
  if [ -z "$reason" ] && ! [[ "$out" == *[Rr]efus* ]]; then pass; else fail "$1: refused: ${out:0:900}"; fi
}
answer() {  # $1 = the option he picks ; answers the picker the last refusal gave, built from its words
  python3 - "$TRANSCRIPT" "$reason" "$1" <<'PY'
import json, re, sys, time
path, reason, chosen = sys.argv[1:4]
meta = json.loads(re.search(r'metadata (\{.*?\})\.', reason).group(1))
question = reason.split("of its own:\n\n", 1)[1].split("\n\n", 1)[0]
ask = {"questions": [{"question": question, "header": "Check edit", "multiSelect": False,
                      "options": [{"label": "Approve the new wording", "description": "The pull request may merge."},
                                  {"label": "Do not merge", "description": "The pull request stays open."}]}], "metadata": meta}
uid = "toolu_%d" % time.time_ns()
with open(path, "a", encoding="utf-8", errors="strict") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": "sess-1", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": uid, "name": "AskUserQuestion", "input": ask}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": "sess-1", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": uid, "content": "answered"}]},
        "toolUseResult": {"questions": ask["questions"], "answers": {question: chosen}}}) + "\n")
PY
}
spec() { printf '{"mode":"%s","fail":["C1"],"rewrites":{"C1":"%s"}%s}' "$1" "${3:-$NEW}" "${2:-}"; }

for mode in block warn; do
  echo "check-edit-merge: in $mode mode the merge waits for his answer, and his answer lets it through"
  fresh "$(spec "$mode")"
  merge "$(session)"
  refused "$mode: asked for" "AskUserQuestion" '"source": "check-edit-merge", "repo": "acme/widget", "pr": 7' \
    "invoices C1 before (the app does not meet this): The list shows every sent invoice." "invoices C1 after: $NEW" "Approve the new wording"
  answer "Do not merge"
  merge "$(session)"
  refused "$mode: he said no" "AskUserQuestion"
  answer "Approve the new wording"
  merge "$(session)"
  allowed "$mode: he approved it"
  if [ "$mode" = warn ]; then
    [[ "$out" == *"Dan approved the new wording of invoices C1"* ]] && pass || fail "an approved merge says he approved it: ${out:0:600}"
    lines="$(cat "$HOME_V"/merge-tally/acme/widget.jsonl 2>/dev/null)"
    [ "$(printf '%s\n' "$lines" | tail -n 1 | jq -r .passed)" = true ] && [ "$(printf '%s\n' "$lines" | grep -c .)" = 3 ] \
      && pass || fail "each merge tried is one line of the tally, the approved one passed: $lines"
  fi
  merge
  allowed "$mode: the merge helper, which has no transcript, finds his answer on the record"
done

echo "check-edit-merge: his answer is for that wording alone"
kept="$RECORD"; asked="$TRANSCRIPT"
fresh "$(spec warn "" "The list shows every sent invoice, oldest first.")"
RECORD="$kept"; TRANSCRIPT="$asked"
merge "$(session)"
refused "another wording is asked about" "invoices C1 after: The list shows every sent invoice, oldest first."

echo "check-edit-merge: a line on the record that is not his answer counts for nothing"
fresh "$(spec block)"
merge "$(session)"
mkdir -p "$RECORD"
python3 - "$RECORD/check-edits.jsonl" "$TRANSCRIPT" "$reason" <<'PY'
import json, re, sys
path, transcript, reason = sys.argv[1:4]
meta = json.loads(re.search(r'metadata (\{.*?\})\.', reason).group(1))
question = reason.split("of its own:\n\n", 1)[1].split("\n\n", 1)[0]
open(path, "w", encoding="utf-8", errors="strict").write(json.dumps(dict(
    {k: meta[k] for k in ("repo", "pr", "sha256")}, question=question, transcript=transcript, session="sess-1", at=1)) + "\n")
PY
merge
refused "a forged line" "not his answer"

echo "check-edit-merge: starting the merge helper keeps his answer for it"
fresh "$(spec block)"
merge "$(session)"
answer "Approve the new wording"
payload "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --squash" "$REPO" "$(session)" \
  | ( cd "$REPO" && PATH="$WORK/bin:$PATH" FAKE="$FAKE" LM_MERGE_RECORD_DIR="$RECORD" bash "$HOOK_DIR/lessons-merge-gate.sh" ) >/dev/null 2>&1
[ -s "$RECORD/check-edits.jsonl" ] && pass || fail "the helper's start keeps his answer on the record"
merge
allowed "the helper's own ask, after its start"

echo "check-edit-merge: asleep he is not asked, and an answer that cannot be read holds the merge"
fresh "$(spec warn)"
boot="$(sysctl -n kern.boottime 2>/dev/null | sed -n 's/^{ sec = \([0-9]*\).*/\1/p')"
printf '{"v":1,"until":%s000,"bootTime":%s}\n' "$(( $(date +%s) + 3600 ))" "${boot:-0}" > "$WORK/asleep.json"
CLAUDE_SLEEP_RECORD="$WORK/asleep.json" merge "$(session)"
refused "asleep" "Dan is asleep"
[[ "$reason" == *AskUserQuestion* ]] && fail "asleep, no picker is named: $reason" || pass
: > "$WORK/a-file"
RECORD="$WORK/a-file/record"
merge "$(session)"
refused "a record that cannot be read" "could not be read"

echo "check-edit-merge: a run at an older commit is asked about only while the head still holds the wording it tried"
fresh "$(spec warn ',"older":true,"since":["docs/a.md"],"files":["src/invoices/list.ts","docs/a.md"]')"
merge "$(session)"
refused "the same wording at the head" "AskUserQuestion"
fresh "$(spec warn ',"older":true,"since":["docs/a.md"],"files":["src/invoices/list.ts","docs/a.md"],"head_wording":"Something else."')"
merge "$(session)"
refused "another wording at the head" "Run invoices again"
[[ "$reason" == *AskUserQuestion* ]] && fail "he is not asked about wording no run tried: $reason" || pass
rm -f "$FAKE/guide-invoices.head.md"; echo "gh: HTTP 502" > "$FAKE/guide-invoices.head.md.fail"
merge "$(session)"
refused "GitHub did not give the head's guide" "GitHub could not be read"

echo "check-edit-merge.py: the question says how each check did in the base branch's words"
judged() {
  printf '[{"area":"invoices","id":"C1","old":"Old one.","new":"New one.","was":"fail"},{"area":"invoices","id":"C2","old":"Old two.","new":"New two.","was":"%s"}]' "$1" > "$WORK/edits.json"
  out="$(python3 "$HOOK_DIR/lib/check-edit-merge.py" judge --repo acme/widget --pr 7 --edits "$WORK/edits.json" --record-dir "$WORK/none" 2>&1)"
  code=$?
  reason="$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)"
}
judged unreached
refused "one failed and one was never reached" "rewrites 2 verification checks. The app meets the new wording." \
  "invoices C1 before (the app does not meet this): Old one." "invoices C2 before (the run could not reach this): Old two."
judged something-else
[ "$code" = 2 ] && [ -z "$reason" ] && pass || fail "a result it does not know is not judged: exit $code, ${out:0:300}"

echo "picker_answers.py: a record is read line by line, and a damaged line is no answer"
python3 - "$HOOK_DIR/lib/picker_answers.py" "$WORK" <<'PY' && pass || fail "picker_answers.py read the record wrongly"
import importlib.util, json, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("picker_answers", sys.argv[1])
pa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pa)
answers = pa.Answers("a-source", "Yes", "No", "record.jsonl")
folder = os.path.join(sys.argv[2], "answers")
assert answers.on_record(folder) == []
said = ("acme/widget", 7, "a" * 64, "May it merge?")
assert answers.keep(folder, [said, said], "/a/transcript", "sess-1") == 1
assert answers.keep(folder, [said], "/a/transcript", "sess-1") == 0
with open(os.path.join(folder, "record.jsonl"), "a", encoding="utf-8", errors="strict") as f:
    f.write("not json\n" + json.dumps({"repo": "acme/widget", "pr": True, "sha256": "b", "question": "q"}) + "\n")
assert answers.on_record(folder) == [said + ("/a/transcript", "sess-1")]
held, why = answers.backed(answers.on_record(folder))
assert held == [] and why, "a line whose transcript holds no answer was taken as his"
PY

echo
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
