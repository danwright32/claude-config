#!/usr/bin/env bash
# Tests for tools/review-before-pr-count.py: how often the guard on opening a pull request would
# have held, counted over a Mac's session records with the guard's own reading (claude-config#4358).
# What is held here: the planted rows gate every read of a record, the count prints counts and
# fixed labels and never a word from a record, it changes nothing it reads, and it reads only what
# the guard would (a main session's record, inside the days asked for).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../payload/hooks/lib/test_locks_out.sh" || { echo "FAIL: lib/test_locks_out.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
TOOL="$DIR/review-before-pr-count.py"
HOOKS="$DIR/../payload/hooks"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/review-before-pr-count-test.XXXXXXXX")" || exit 1
case "${WORK%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" == *"$2"* ]]; then bad "$1"; echo "  expected not to contain: $2"; else ok; fi; }
check_eq(){ if [[ "$2" == "$3" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:400}"; fi; }
# The number printed in front of one label, or nothing.
count_of(){ awk -v want="$2" '{ label = $0; sub(/^ *[0-9]+  /, "", label); if (label == want) print $1 }' <<< "$1"; }

# --- a records folder in the shapes Claude Code writes ---
REC="$WORK/records"; mkdir -p "$REC/proj/11111111-1111-4111-8111-111111111111/subagents" "$REC/other"
cat > "$WORK/mk.py" <<'PY'
import json, sys
out = sys.argv[1]
def line(kind, **more):
    d = {"type": kind, "timestamp": "2026-12-03T19:00:00.000Z"}; d.update(more); return json.dumps(d)
def agent(rid, description, *brief):
    return line("assistant", message={"role": "assistant", "content": [{"type": "tool_use", "id": rid, "name": "Agent",
        "input": {"description": description, "prompt": "\n".join(brief)}}]})
def launched(rid):
    return line("user", toolUseResult={"isAsync": True, "status": "async_launched", "agentId": "ag-" + rid},
        message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": rid, "is_error": False, "content": "x"}]})
def bash(command):
    return line("assistant", cwd="/", message={"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_b", "name": "Bash",
        "input": {"command": command}}]})
def notice(rid, use):
    return "<task-notification>\n<task-id>ag-%s</task-id>\n<tool-use-id>%s</tool-use-id>\n</task-notification>" % (rid, use)
def shown(rid, use):
    return line("attachment", attachment={"type": "queued_command", "prompt": notice(rid, use)})
def sent(rid):   # a message sent to the call's agent, and the answer that it was resumed: two lines
    return "\n".join((
        line("assistant", message={"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_send" + rid, "name": "SendMessage",
            "input": {"to": "ag-" + rid, "message": "MARMOTMESSAGE"}}]}),
        line("user", toolUseResult={"success": True, "message": "x", "pin": None, "resumedAgentId": "ag-" + rid, "revivedAgentId": "ag-" + rid},
            message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_send" + rid, "content": "x"}]})))
def ended(rid):  # a notice shown for the call's agent that says it was stopped, and carries no call's id
    return line("attachment", attachment={"type": "queued_command",
        "prompt": "<task-notification>\n<task-id>ag-%s</task-id>\n<status>stopped</status>\n</task-notification>" % rid})
def late(rid):   # a report naming the call's agent and no call, as one with no message behind it does
    return "<task-notification>\n<task-id>ag-%s</task-id>\n<status>completed</status>\n</task-notification>" % rid
rows = {
  "unsent":  [agent("toolu_T5", "ELANDDESC review", "REVIEWS BRANCH: feat/KUDUBRANCH"), launched("toolu_T5"),
              ended("toolu_T5"), line("queue-operation", operation="enqueue", content=late("toolu_T5")),
              line("attachment", attachment={"type": "queued_command", "prompt": late("toolu_T5")}),
              bash("gh pr create --head feat/KUDUBRANCH --title T --body B")],
  "ended":   [agent("toolu_T4", "GNUDESC review", "REVIEWS BRANCH: feat/TAPIRBRANCH"), launched("toolu_T4"),
              ended("toolu_T4"), sent("toolu_T4"), shown("toolu_T4", "toolu_sendtoolu_T4"),
              bash("gh pr create --head feat/TAPIRBRANCH --title T --body B")],
  "resumed": [agent("toolu_T3", "IBEXDESC review", "REVIEWS BRANCH: feat/NUMBATBRANCH"), launched("toolu_T3"),
              shown("toolu_T3", "toolu_T3"), sent("toolu_T3"),
              bash("gh pr create --head feat/NUMBATBRANCH --title T --body B"),
              shown("toolu_T3", "toolu_sendtoolu_T3"),
              bash("gh pr create --head feat/NUMBATBRANCH --title T --body B")],
  "running": [agent("toolu_T1", "ZEBRADESC check", "REVIEWS BRANCH: feat/QUAGGABRANCH"), launched("toolu_T1"),
              agent("toolu_T2", "YAKDESC build", "Never write the words REVIEWS BRANCH in a builder's brief."), launched("toolu_T2"),
              bash("gh pr create --head feat/QUAGGABRANCH --title OKAPITITLE --body B")],
  "plain":   [bash("gh pr create --head feat/plain --title T --body B")],
}[sys.argv[2]]
open(out, "w").write("\n".join(rows) + "\n")
PY
python3 "$WORK/mk.py" "$REC/proj/11111111-1111-4111-8111-111111111111.jsonl" running
python3 "$WORK/mk.py" "$REC/proj/11111111-1111-4111-8111-111111111111/subagents/agent-1.jsonl" plain   # a subagent's record, a level deeper
python3 "$WORK/mk.py" "$REC/other/old.jsonl" plain
touch -t 202601010000 "$REC/other/old.jsonl"                             # older than the default window
printf 'not a record\n' > "$REC/proj/notes.txt"
sums(){ find "$REC" -type f -exec shasum {} + | sort -k2; find "$REC" | sort; }
before="$(sums)"
# The hooks folder it reads its libraries from is the installed one on a Mac, which is mirrored to
# the other: loading a library must leave nothing there, a compiled copy included.
LIBS="$WORK/hooks-own"; mkdir -p "$LIBS"; cp -R "$HOOKS/lib" "$LIBS/lib"; rm -rf "$LIBS/lib/__pycache__"
libs_before="$(find "$LIBS" | sort)"
# No run here reads this Mac's own ledger of refusals: each names one in the throwaway folder.
NO_LEDGER="$WORK/no-such-ledger.tsv"

echo "the count: planted rows first"
out="$(python3 -I "$TOOL" --planted-only 2>&1)"; rc=$?
check_eq "the planted rows alone exit 0" "0" "$rc"
check "and say every count came out as planted" "planted rows: all " "$out"
check_not "and read no record" "records changed in the last" "$out"

# A reader that reads a queued notice as nothing: the planted rows must catch it, and stop the run.
BROKEN="$WORK/hooks-broken"; mkdir -p "$BROKEN"; cp -R "$HOOKS/lib" "$BROKEN/lib"
python3 - "$BROKEN/lib/review-agents.py" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = 'queued = kind == "queue-operation" and entry.get("operation") == "enqueue"'
assert s.count(old) == 1
open(p, "w").write(s.replace(old, 'queued = False'))
PY
out="$(python3 -I "$TOOL" --hooks "$BROKEN" --records "$REC" --days 30 2>&1)"; rc=$?
check_eq "planted rows that come out wrong exit 3" "3" "$rc"
check "saying so" "PLANTED ROWS WRONG, so no record was read" "$out"
check "naming the count that was wrong" "FINDINGS UNREAD: planted 3, counted 0" "$out"
check_not "and no record was read" "records changed in the last" "$out"
check_not "nor any count of one printed" "main session records read" "$out"

# A reading of an opening's words that fails is a call the parser could not read, never an opening
# carrying whatever the reading had set before it failed.
FAILING="$WORK/hooks-failing"; mkdir -p "$FAILING"; cp -R "$HOOKS/lib" "$FAILING/lib"
printf '\npo_opening_words() { PO_CREATES=1; PO_HEAD=STALEBRANCH; return 2; }\n' >> "$FAILING/lib/pr-opening.sh"
out="$(python3 -I "$TOOL" --hooks "$FAILING" --planted-only 2>&1)"; rc=$?
check_eq "a failing reading of the words makes the planted rows come out wrong" "3" "$rc"
check "with each planted opening counted as a call the parser could not read" "Bash calls naming gh and pr that the guard's parser could not read: planted" "$out"
check "and none as an opening" "Bash calls the guard reads as opening a pull request: planted" "$out"
# And a reading whose libraries lack a function it reads through is refused at the start.
SHORT="$WORK/hooks-short"; mkdir -p "$SHORT"; cp -R "$HOOKS/lib" "$SHORT/lib"
printf '\nunset -f ps_runs_gh\n' >> "$SHORT/lib/pr-opening.sh"
out="$(python3 -I "$TOOL" --hooks "$SHORT" --planted-only 2>&1)"; rc=$?
check_eq "libraries missing a function the reading needs exit 2" "2" "$rc"
check "saying the parser could not be loaded" "the guard's parser could not be loaded" "$out"

echo "the count: what it reads, and what it prints"
out="$(python3 -I "$TOOL" --records "$REC" --days 30 --ledger "$NO_LEDGER" 2>&1)"; rc=$?
check_eq "a count over the records exits 0" "0" "$rc"
check_eq "it reads the main session's record, and neither the subagent's nor the old one" "1" "$(count_of "$out" "main session records read")"
check "#5949 it says how far back each kind of record reaches, in whole days under a fixed label" "  whole days back that the sessions run at the prompt reach" "$out"
check "#5949 and that they begin partway through the days asked for" "the sessions run at the prompt do not reach back to the start of the window asked for: the window it really has is 0.0 days (30 asked)" "$out"
check_not "#5949 nothing is said of agent records, which this count never reads" "agent records" "$out"
KEEP="$(dirname "$REC")/state/keep-rules"
mkdir -p "$KEEP" "$REC/shut"; printf 'x\n' > "$KEEP/removed.log"
cut_line="$(python3 -I "$TOOL" --records "$REC" --days 30 --ledger "$NO_LEDGER" 2>&1)"
check_eq "#5949 a line of the removal log that cannot be read is counted" "1" "$(count_of "$cut_line" "lines of the removal log that could not be read, so the days above may be too many")"
check_eq "#5949 and the log itself is not said to be unread" "" "$(count_of "$cut_line" "removal logs that could not be read, so the days above may be too many")"
if locks_out "a folder of records and a removal log that cannot be read" "$KEEP/removed.log" "$REC/shut"; then
  shut="$(python3 -I "$TOOL" --records "$REC" --days 30 --ledger "$NO_LEDGER" 2>&1)"
  check_eq "#5949 a folder of records that cannot be listed is counted" "1" "$(count_of "$shut" "folders of records that could not be listed or are links, so not counted below")"
  check_eq "#5949 a removal log that cannot be read is counted" "1" "$(count_of "$shut" "removal logs that could not be read, so the days above may be too many")"
fi
chmod 755 "$REC/shut"; rmdir "$REC/shut"; rm -rf "$KEEP"
ODD="$WORK/records-odd-names"; mkdir -p "$ODD/proj"; printf '%s\n' '{"type":"user","message":{"role":"user","content":"go"}}' > "$ODD/proj/an-invented-name.jsonl"
odd="$(python3 -I "$TOOL" --records "$ODD" --days 30 --ledger "$NO_LEDGER" 2>&1)"
check_eq "#5949 a kind whose only record is under a name that sets no reach is not said to have none" "" "$(count_of "$odd" "records at all of the sessions run at the prompt")"
check_eq "#5949 and how far back it goes is said not to be known" "1" "$(count_of "$odd" "records of the sessions run at the prompt, none under a name that tells how far back they go")"
check_eq "#5949 a kind with no record at all is still said to have none" "0" "$(count_of "$odd" "records at all of the worktree and temporary folder runs")"
check_eq "it counts the opening by the guard's own test" "1" "$(count_of "$out" "Bash calls the guard reads as opening a pull request")"
check_eq "it counts the declared review still running at the opening" "1" "$(count_of "$out" "DECLARED: openings the guard would have refused as STILL RUNNING")"
check_eq "and that it neither reported nor was stopped by the end of the record" "1" "$(count_of "$out" "DECLARED:   the agent neither reported after that nor was stopped by the end of the record")"
check_eq "an agent not described as a review is not in the upper bound" "0" "$(count_of "$out" "UPPER BOUND: openings with such an agent still running")"
check_eq "it counts every Agent call" "2" "$(count_of "$out" "Agent calls in those records")"
check_eq "and the briefs that hold the words anywhere" "2" "$(count_of "$out" "Agent calls whose brief holds the words REVIEWS BRANCH anywhere, in any letter case")"
check_eq "a brief that holds the words as prose is one the guard reads no review from" "1" "$(count_of "$out" "  of the two, briefs the guard reads no review from (the words are prose there, not a line that begins with them)")"
check_eq "so it is not counted as a declared review" "1" "$(count_of "$out" "DECLARED: Agent calls whose brief the guard reads a review from (a line that begins with the label, or the label, a colon and a name inside a sentence)")"
check_eq "and makes no opening one the guard cannot read" "0" "$(count_of "$out" "DECLARED: openings the guard would have refused as RECORD NOT READ (a launch or a line it cannot read)")"
check "it says what it did not count" "NOT COUNTED: the lessons review's state at a past opening" "$out"
check_not "no word of a recorded command is printed" "OKAPITITLE" "$out"
check_not "nor of a branch" "QUAGGABRANCH" "$out"
check_not "nor of a description" "ZEBRADESC" "$out"
check_not "nor a path of a record" "11111111-1111-4111-8111-111111111111" "$out"
# A reviewer that reported and was then sent a message is running again: the first opening is one
# the guard refuses, and the second, after that run's report was shown, is not.
REC2="$WORK/records-resumed"; mkdir -p "$REC2/proj"
python3 "$WORK/mk.py" "$REC2/proj/sess2.jsonl" resumed
resumed="$(python3 -I "$TOOL" --records "$REC2" --days 30 --ledger "$NO_LEDGER" 2>&1)"; rc=$?
check_eq "a count over a record with a resumed reviewer exits 0" "0" "$rc"
check_eq "it reads both openings" "2" "$(count_of "$resumed" "Bash calls the guard reads as opening a pull request")"
check_eq "the opening made while the resumed reviewer had not reported again is one the guard refuses" "1" "$(count_of "$resumed" "DECLARED: openings the guard would have refused as STILL RUNNING")"
check_eq "counted as a resumed reviewer" "1" "$(count_of "$resumed" "DECLARED:   the agent had finished and was running again after a message sent to it")"
check_eq "that reported later in the record" "1" "$(count_of "$resumed" "DECLARED:   the agent reported later in the record")"
check_eq "and the same in the upper bound, its description holding the word review" "1" "$(count_of "$resumed" "UPPER BOUND:   it had finished and was running again after a message sent to it")"
check_not "no word of a message sent to an agent is printed" "MARMOTMESSAGE" "$resumed"
# A reviewer whose first run a notice showed as stopped, then sent a message, whose later run
# reported: the guard does not hold the opening, and the count says what the agent was.
REC3="$WORK/records-ended"; mkdir -p "$REC3/proj"
python3 "$WORK/mk.py" "$REC3/proj/sess3.jsonl" ended
ended="$(python3 -I "$TOOL" --records "$REC3" --days 30 --ledger "$NO_LEDGER" 2>&1)"; rc=$?
check_eq "a count over a record with a reviewer stopped, resumed and reported exits 0" "0" "$rc"
check_eq "it reads the opening" "1" "$(count_of "$ended" "Bash calls the guard reads as opening a pull request")"
check_eq "which the guard does not refuse as still running" "0" "$(count_of "$ended" "DECLARED: openings the guard would have refused as STILL RUNNING")"
check_eq "so no agent is counted as neither reported nor stopped" "0" "$(count_of "$ended" "DECLARED:   the agent neither reported after that nor was stopped by the end of the record")"
check_eq "it is counted as an opening met by an agent whose later run reported" "1" "$(count_of "$ended" "DECLARED: openings not held, met by an agent whose first run ended with no report of its own and whose later run had reported")"
check_eq "and the same in the upper bound" "1" "$(count_of "$ended" "UPPER BOUND: openings met by such an agent whose first run ended with no report of its own and whose later run had reported (not held)")"
check_eq "where it is not an opening with an agent still running" "0" "$(count_of "$ended" "UPPER BOUND: openings with such an agent still running")"
check_not "no word of that record's branch is printed" "TAPIRBRANCH" "$ended"
# The same line counts a later run no message of the record started: its report was queued with
# none behind it and then shown. The label names a later run, whatever started it.
REC4="$WORK/records-unsent"; mkdir -p "$REC4/proj"
python3 "$WORK/mk.py" "$REC4/proj/sess4.jsonl" unsent
unsent="$(python3 -I "$TOOL" --records "$REC4" --days 30 --ledger "$NO_LEDGER" 2>&1)"; rc=$?
check_eq "a count over a record with a reviewer stopped, then reporting with no message behind the report, exits 0" "0" "$rc"
check_eq "its opening is counted as met by an agent whose later run reported, under a label that names no message" "1" "$(count_of "$unsent" "DECLARED: openings not held, met by an agent whose first run ended with no report of its own and whose later run had reported")"
check_eq "and the same in the upper bound, under a label that names no message" "1" "$(count_of "$unsent" "UPPER BOUND: openings met by such an agent whose first run ended with no report of its own and whose later run had reported (not held)")"
check_not "no label of the count says such a run was started by a message" "started by a message" "$unsent"
check_not "no word of that record's branch is printed either" "KUDUBRANCH" "$unsent"
check_not "nor of its branch" "NUMBATBRANCH" "$resumed"
# Every line is the planted line, the window line, a number and a fixed label, or the closing line.
fixed="^(planted rows: all [0-9]+ counts came out as planted|records changed in the last [0-9]+ days| *[0-9]+  [A-Za-z :,()'-]+|the (sessions run at the prompt|worktree and temporary folder runs) do not reach back to the start of the window asked for: (there are none at all|the window it really has is [0-9.]+ days \([0-9]+ asked\))|NOT COUNTED: the lessons review's state at a past opening, which no record holds \(see this file's header\)|RECORDED: no ledger of refusals is on this Mac, so the guard has refused nothing here or is not installed here)$"
odd="$(grep -v -E "$fixed" <<< "$out")"
check_eq "every line printed is a count under a fixed label" "" "$odd"
check_eq "nothing it read was changed, and nothing was added beside it" "$before" "$(sums)"
check "with no ledger of refusals it says there is none" "RECORDED: no ledger of refusals is on this Mac" "$out"
check_eq "and prints no count of refusals, which would read as none refused" "" "$(count_of "$out" "RECORDED: refusals the guard wrote to its ledger in those days")"

out="$(python3 -I "$TOOL" --hooks "$LIBS" --records "$REC" --days 100000 --ledger "$NO_LEDGER" 2>&1)"
check_eq "a wider window reads the older record too" "2" "$(count_of "$out" "main session records read")"
check_eq "and loading the guard's libraries left nothing in their folder" "$libs_before" "$(find "$LIBS" | sort)"

echo "the count: the guard's own ledger of refusals"
now="$(date +%s)"
LED="$WORK/state/pr-opening-refusals.tsv"; mkdir -p "$WORK/state"
printf '%s\tSTILL RUNNING\tacme/widget\tfeat/QUAGGABRANCH\t0123abc\n' "$((now - 3600))" > "$LED"
printf '%s\tFINDINGS UNREAD,STILL RUNNING\tacme/widget\tfeat/QUAGGABRANCH\t0123abc\n' "$((now - 1800))" >> "$LED"
printf '%s\tRECORD NOT READ\t-\t-\t-\n' "$((now - 100 * 86400))" >> "$LED"
printf '%s\tRECORD NOT READ\t-\t-\t-\n' "$((now - 7200))" > "$LED.1"
printf '%s\tCHECK NOT PASSED\tacme/widget\tfeat/QUAGGABRANCH\t0123abc\n' "$((now - 900))" >> "$LED"
printf '%s\tOPENS READY\tacme/widget\tfeat/QUAGGABRANCH\t0123abc\n' "$((now - 800))" >> "$LED"
printf '%s\tSWITCH NOT READ\tacme/widget\tfeat/QUAGGABRANCH\t0123abc\n' "$((now - 700))" >> "$LED"
printf '%s\tMARKED READY BY HAND\tacme/widget\t-\t-\n' "$((now - 600))" >> "$LED"
led_before="$(shasum "$LED" "$LED.1")"
out="$(python3 -I "$TOOL" --records "$REC" --days 30 --ledger "$LED" 2>&1)"; rc=$?
check_eq "a count with a ledger exits 0" "0" "$rc"
check_eq "it counts the refusals in the window, the older file's among them" "7" "$(count_of "$out" "RECORDED: refusals the guard wrote to its ledger in those days")"
check_eq "#5014 by case: a draft marked ready by hand where the repository's drafts wait for their turn" "1" "$(count_of "$out" "RECORDED:   as MARKED READY BY HAND")"
check_eq "by case: a head that had not passed its opening check" "1" "$(count_of "$out" "RECORDED:   as CHECK NOT PASSED")"
check_eq "#5605 by case: an opening with no --draft where the repository's drafts wait for their turn" "1" "$(count_of "$out" "RECORDED:   as OPENS READY")"
check_eq "#5605 by case: a drafts switch that could not be read" "1" "$(count_of "$out" "RECORDED:   as SWITCH NOT READ")"
check_eq "and none of those cases is a line the count could not read" "0" "$(count_of "$out" "RECORDED: ledger lines that could not be read")"
check_eq "by case: still running, where one refusal named two" "2" "$(count_of "$out" "RECORDED:   as STILL RUNNING")"
check_eq "by case: findings unread" "1" "$(count_of "$out" "RECORDED:   as FINDINGS UNREAD")"
check_eq "by case: record not read, and not the one before the window" "1" "$(count_of "$out" "RECORDED:   as RECORD NOT READ")"
check_not "no branch from the ledger is printed" "QUAGGABRANCH" "$out"
check_not "and it does not say there is no ledger" "no ledger of refusals" "$out"
check_eq "every line printed is still a count under a fixed label" "" "$(grep -v -E "$fixed" <<< "$out")"
check_eq "and the ledger was not changed" "$led_before" "$(shasum "$LED" "$LED.1")"
out="$(AI_REVIEW_STATE_DIR="$WORK/state" python3 -I "$TOOL" --records "$REC" --days 30 2>&1)"
check_eq "with no --ledger it reads the one in the lessons review's state folder" "7" "$(count_of "$out" "RECORDED: refusals the guard wrote to its ledger in those days")"

echo "the success figures: pushes after opening, and opened to merged (claude-config#4358)"
# Openings in a main session's record and in a subagent's, each with the answer gh pr create
# printed, and a stand in gh that answers for each pull request as GitHub does.
PRREC="$WORK/records-prs"; mkdir -p "$PRREC/proj/22222222-2222-4222-8222-222222222222/subagents"
cat > "$WORK/mkpr.py" <<'PY'
import json, sys
def line(kind, **more):
    d = {"type": kind, "timestamp": "2026-12-08T15:00:00.000Z"}; d.update(more); return json.dumps(d)
def opened(n, rid, answer, error=False, head="feat/WOMBATBRANCH"):
    call = line("assistant", cwd="/", message={"role": "assistant", "content": [{"type": "tool_use", "id": rid, "name": "Bash",
        "input": {"command": "gh pr create --head %s --title OKAPITITLE --body B" % head}}]})
    block = {"type": "tool_result", "tool_use_id": rid, "content": answer}
    if error:
        block["is_error"] = True
    return call + "\n" + line("user", message={"role": "user", "content": [block]})
url = "https://github.com/acme/widget/pull/%s"
main = [opened(11, "toolu_p11", "Creating pull request\n" + url % 11 + "\n"),
        opened(12, "toolu_p12", [{"type": "text", "text": url % 12}]),
        opened(13, "toolu_p13", url % 13),
        opened(14, "toolu_p14", url % 14),
        opened(15, "toolu_p15", url % 15),
        # gh pr create failing on a pull request that exists prints that one's address: no opening.
        opened(16, "toolu_p16", "a pull request for branch already exists:\n" + url % 16, error=True),
        # The same opening again, as a retry that printed the same address: counted once.
        opened(11, "toolu_p11b", url % 11)]
open(sys.argv[1] + "/proj/22222222-2222-4222-8222-222222222222.jsonl", "w").write("\n".join(main) + "\n")
open(sys.argv[1] + "/proj/22222222-2222-4222-8222-222222222222/subagents/agent-p.jsonl", "w").write(opened(17, "toolu_p17", url % 17) + "\n")
PY
python3 "$WORK/mkpr.py" "$PRREC"
# A record holding an opening in the window was last written in it.
TZ=America/New_York touch -t 202612081200 "$PRREC/proj/22222222-2222-4222-8222-222222222222.jsonl" "$PRREC/proj/22222222-2222-4222-8222-222222222222/subagents/agent-p.jsonl"
PRBIN="$WORK/prbin"; mkdir -p "$PRBIN"
cat > "$PRBIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$PR_GH_LOG"
case "$*" in
  "pr view 11 --repo acme/widget"*) echo '{"state":"MERGED","createdAt":"2026-12-08T15:00:00Z","mergedAt":"2026-12-08T16:00:00Z","commits":[{"committedDate":"2026-12-08T14:50:00Z"},{"committedDate":"2026-12-08T15:30:00Z"}]}' ;;
  "pr view 12 --repo acme/widget"*) echo '{"state":"MERGED","createdAt":"2026-12-08T15:00:00Z","mergedAt":"2026-12-08T15:20:00Z","baseRefName":"main","commits":[{"committedDate":"2026-12-08T14:59:00Z"},{"committedDate":"2026-12-08T15:10:00Z","messageHeadline":"Merge main after phase 1 landed (#6078)"}]}' ;;
  "pr view 13 --repo acme/widget"*) echo '{"state":"OPEN","createdAt":"2026-12-08T15:00:00Z","mergedAt":null,"commits":[]}' ;;
  "pr view 15 --repo acme/widget"*) echo '{"state":"MERGED","createdAt":"2026-12-01T15:00:00Z","mergedAt":"2026-12-01T15:10:00Z","commits":[]}' ;;
  "pr view 17 --repo acme/widget"*) echo '{"state":"MERGED","createdAt":"2026-12-08T15:00:00Z","mergedAt":"2026-12-08T15:30:00Z","baseRefName":"main","commits":[{"committedDate":"2026-12-08T14:00:00Z"},{"committedDate":"2026-12-08T15:05:00Z","messageHeadline":"Merge main: carry the opt out check onto the branch"}]}' ;;
  *) echo "HTTP 404: Could not resolve to a PullRequest" >&2; exit 1 ;;
esac
EOS
chmod +x "$PRBIN/gh"
export PR_GH_LOG="$WORK/pr-gh-log"; : > "$PR_GH_LOG"
prbefore="$(find "$PRREC" -type f -exec shasum {} + | sort -k2)"
out="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-06 --to 2026-12-13 --records "$PRREC" 2>&1)"; rc=$?
check_eq "the success figures exit 0" "0" "$rc"
check "they run the planted rows first" "planted rows: all " "$out"
check "#5949 they say how far back each kind of record reaches" "  whole days back that the agent records reach" "$out"
check_eq "every pull request gh pr create opened, in a main session's record or a subagent's, once each" "6" "$(count_of "$out" "pull requests gh pr create opened, found in the records")"
check_eq "a pull request GitHub would not answer for is counted apart" "1" "$(count_of "$out" "could not be read from GitHub, so not counted below")"
check_eq "merged pull requests opened in the window, the one opened before it and the open one left out" "3" "$(count_of "$out" "MERGED: merged pull requests opened in the window")"
check_eq "the share's top: those with a commit dated after the opening" "3" "$(count_of "$out" "MERGED:   with a push after they opened (a commit dated after the opening)")"
check "the share of merged pull requests with a push after opening, with its n" "share with a push after opening: 100% (3 of 3)" "$out"
check "the median minutes from opened to merged, with its n" "median opened to merged: 30 minutes (n=3)" "$out"
check "R4 and the share with merges of the base branch left out, a merge worded Merge main: or Merge main after among them" "share with a push after opening, base merges left out: 33% (1 of 3)" "$out"
check_not "no branch is printed" "WOMBATBRANCH" "$out"
check_not "no title is printed" "OKAPITITLE" "$out"
check_not "no pull request address is printed" "acme/widget" "$out"
check_eq "GitHub was asked once a pull request, the failed opening never" "6" "$(grep -c '^pr view' "$PR_GH_LOG")"
check_eq "nothing it read was changed" "$prbefore" "$(find "$PRREC" -type f -exec shasum {} + | sort -k2)"
check_eq "#5949 every record could be opened, and that is said beside the figures" "0" "$(count_of "$out" "records that could not be opened, so what was opened in them is not counted below")"
ln -s "$WORK/nowhere" "$PRREC/proj/dangling.jsonl"
dangling="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-06 --to 2026-12-13 --records "$PRREC" 2>&1)"; rc=$?
rm "$PRREC/proj/dangling.jsonl"
check_eq "#5949 a record that cannot be opened does not stop the figures" "0" "$rc"
check_eq "#5949 it is counted beside them" "1" "$(count_of "$dangling" "records that could not be opened, so what was opened in them is not counted below")"
check_eq "#5949 and the pull requests in the others are still found" "6" "$(count_of "$dangling" "pull requests gh pr create opened, found in the records")"
check "#5949 records that begin partway through the window say how much of it they have" "the agent records do not reach back to the start of the window asked for: the window it really has is 4.5 days (7 asked)" "$out"
check "#5949 and a kind with no record says that too" "the worktree and temporary folder runs do not reach back to the start of the window asked for: there are none at all" "$out"
early="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-11-29 --to 2026-12-06 --records "$PRREC" 2>&1)"
check "#5949 records that begin after the window say they have none of it" "the agent records do not reach back to the start of the window asked for: it has none of that window" "$early"
late="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-09 --to 2026-12-13 --records "$PRREC" 2>&1)"
check_not "#5949 records that begin before the window say nothing of the kind" "the agent records do not reach back" "$late"
# Which headlines are a merge of the base, asked of the tool's own test: the ones git and GitHub
# write, and the four a session writes by hand: `Merge <base> into ` and `Merge <base>, with `
# (claude-config#5136), `Merge <base>: ` and `Merge <base> after ` (claude-config#5640).
cat > "$WORK/merges.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("count", sys.argv[1])
count = importlib.util.module_from_spec(spec)
spec.loader.exec_module(count)
rows = [
    ("Merge remote-tracking branch 'origin/main' into fix/x", "main", True),
    ("Merge branch 'main' into fix/x", "main", True),
    ("Merge main into the #4370 branch", "main", True),
    ("Merge main into fix/4691-orphaned-prs", "main", True),
    ("Merge main, with delete this draft kept", "main", True),
    ("Merge develop into fix/x", "develop", True),
    ("Merge main: carry the opt out check onto the branch", "main", True),
    ("Merge main after phase 1 landed (#6078)", "main", True),
    ("Merge main:no space", "main", False),
    ("Merge main afterwards", "main", False),
    ("Merge main and move the migration to 0347", "main", False),
    ("Merge mainline into fix/x", "main", False),
    ("Merge main", "main", False),
    ("Merge main,with no space", "main", False),
    ("Merge maintenance into fix/x", "main", False),
    ("Merge the review fixes into main", "main", False),
    ("Fix the merge of main into the branch", "main", False),
    ("Merge develop into fix/x", "main", False),
]
for headline, base, want in rows:
    print("%s\t%s\t%s" % ("ok" if count.base_merge(headline, base) is want else "WRONG", want, headline))
PY
merges="$(python3 -I "$WORK/merges.py" "$TOOL" 2>&1)"
check_eq "R4 each headline is read as a merge of the base, or not, as it should be" "" "$(grep -v '^ok	' <<< "$merges")"
check_eq "and every row was asked" "18" "$(grep -c '^ok	' <<< "$merges")"
out="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-13 --to 2026-12-06 --records "$PRREC" 2>&1)"; rc=$?
check_eq "a window that ends before it starts is refused" "2" "$rc"
out="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --records "$PRREC" 2>&1)"; rc=$?
check_eq "the success figures without a window are refused" "2" "$rc"
# The figures' own planted rows catch arithmetic that reads a commit before the opening as a push.
cp "$TOOL" "$WORK/count-broken.py"
python3 - "$WORK/count-broken.py" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = '(stamp(c.get("committedDate")) or 0) > opened'
assert s.count(old) == 1
open(p, "w").write(s.replace(old, '(stamp(c.get("committedDate")) or 0) < opened'))
PY
out="$(python3 -I "$WORK/count-broken.py" --hooks "$HOOKS" --planted-only 2>&1)"; rc=$?
check_eq "figures that come out wrong on the planted rows exit 3" "3" "$rc"
check "naming the figure" "pushed: planted 2, counted" "$out"
out="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-06 --to 2026-12-13 --records "$WORK/no-such-records" 2>&1)"; rc=$?
check_eq "a records folder that is not there is refused, never counted as no pull requests" "2" "$rc"
check "saying the folder is not there" "there is no records folder at the path given" "$out"
mkdir -p "$WORK/records-linked-to"; ln -s "$WORK/records-linked-to" "$WORK/records-linked"
linked="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-06 --to 2026-12-13 --records "$WORK/records-linked" 2>&1)"; rc=$?
check_eq "a records folder that is a link is refused too" "2" "$rc"
check "with its own reason" "is a link, and a link is never followed" "$linked"
check_not "and printing no figure that would read as a real zero" "pull requests gh pr create opened, found in the records" "$out"
NOPR="$WORK/records-none"; mkdir -p "$NOPR/proj"; printf '%s\n' '{"type":"user","message":{"role":"user","content":"go"}}' > "$NOPR/proj/s.jsonl"
out="$(PATH="$PRBIN:$PATH" python3 -I "$TOOL" --pr-figures --from 2026-12-06 --to 2026-12-13 --records "$NOPR" 2>&1)"; rc=$?
check_eq "with no merged pull request it still exits 0" "0" "$rc"
check "and says the share cannot be given, rather than a share of zero" "share with a push after opening: none merged, so no share" "$out"
check "and the same for the median" "median opened to merged: none merged, so no median" "$out"

echo "the count: what stops it"
EMPTY="$WORK/hooks-empty"; mkdir -p "$EMPTY/lib"
out="$(python3 -I "$TOOL" --hooks "$EMPTY" --records "$REC" 2>&1)"; rc=$?
check_eq "without the guard's reader it exits 2" "2" "$rc"
check "naming the file" "lib/review-agents.py is missing" "$out"
python3 "$HOOKS/lib/install-hook-libs.py" "$HOOKS/lib" "$EMPTY/lib" review-agents.py >/dev/null || bad "lib/install-hook-libs.py could not install lib/review-agents.py"
out="$(python3 -I "$TOOL" --hooks "$EMPTY" --records "$REC" 2>&1)"; rc=$?
check_eq "without the guard's parser it exits 2" "2" "$rc"
check "saying the parser could not be loaded" "the guard's parser could not be loaded" "$out"
check_not "and no record was read" "records changed in the last" "$out"
out="$(python3 -I "$TOOL" --days 0 2>&1)"; rc=$?
check_eq "a window of no days is refused" "2" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
