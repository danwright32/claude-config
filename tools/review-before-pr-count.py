#!/usr/bin/env python3
"""How often the guard on opening a pull request would have held, counted over this Mac's own
session records (claude-config#4358).

    python3 -I tools/review-before-pr-count.py [--days 14] [--records DIR] [--hooks DIR] [--ledger FILE]
    python3 -I tools/review-before-pr-count.py --planted-only
    python3 -I tools/review-before-pr-count.py --pr-figures --from YYYY-MM-DD --to YYYY-MM-DD [--records DIR]

--pr-figures prints three figures for the pull requests gh pr create opened in this Mac's records
(a subagent's included) whose opening falls in the window, read in US Eastern time with the second
day not included: the share of the merged ones with a push after they opened, with its n; the same
share leaving out merges that bring the base branch in; and the median minutes from opened to
merged, with its n. The first and the last are the two the issue is judged by. Each pull request's
state, times and commit dates come from GitHub through gh pr view, read only, one call a pull
request. A push after opening is a commit whose commit date is after the opening: a commit made or
rebased after it has one, a commit made before it and pushed after it does not, so that case is
not seen. A pull request gh cannot read (a lapsed login, an account without access) is counted
apart and left out of every figure. Run it over the week before the change as well as the week
after, so the two are measured the same way.

READ ONLY. It prints counts under fixed labels and nothing else. No command, branch, description,
path or other text from a record is printed, written to a file or copied anywhere: a command is
handed to the guard's own parser through a pipe, and what comes back is one of four words, a
number and a branch name that is compared and dropped.

WHOSE READING. The counts come from the guard's own code, not from a query written beside it:
  an opening        a Bash call that lib/push-scope.sh's ps_is_gh_pr_create reads as gh pr create,
                    in the segmented form ps_parse_payload gives, as review-before-pr-gate.sh asks.
                    Only a command holding gh, pr and create or new, each as a word, is handed to
                    that test (MAY_OPEN below): it costs a process a call, and a command without
                    those words is no opening by it either
  its branch        lib/pr-opening.sh's po_opening_words, the function the guard calls
  a review's state  lib/review-agents.py's Reader and state_of, the guard's reader, fed the record
                    up to the opening
The second run the guard gives what the segmented form hides (ps_both_readings) is not replayed.

PLANTED ROWS FIRST. Before any record is read, records this script writes itself, whose answers
are known, go through the same counting. One wrong count stops the run with exit 3, naming the
label, and no record is read.

WHAT IT COUNTS, at each opening in a main session's record:
  declared reviews   Agent calls whose brief carries `REVIEWS BRANCH: <branch>` for the opening's
                     branch, in any spelling the guard reads as that line: what the guard reads. A
                     brief with a line that begins with the label and names no one branch is
                     counted apart, since the guard refuses every opening while that agent has not
                     reported. Briefs that hold the words anywhere are counted too, with how many
                     of them the guard reads no review from, since there the words are prose. A
                     record written before that line existed holds none, so over older history
                     these are zero by construction.
  described reviews  Agent calls with the word review in their description, whatever branch they
                     were for. The guard does not read these. They are an upper bound on what a
                     session that had written the line would have met.
For each, whether one was still running, or finished with its report not yet shown, and for one
still running whether it reported later in the record, was stopped later, or did neither by the
end of the record (an agent lost with a restarted session reads this way, and so does a record
that simply ends). An agent that had finished and was set running again by a message sent to it is
still running by the guard's reading, and the openings met by one are counted on a line of their
own under the still running ones. An agent whose first run ended with no report of its own (the
session stopped it, or a notice showed it as stopped) and whose later run had reported has
reported by the guard's reading: it holds nothing, and the openings met by one are counted on a
line of their own. A later run is one a message of the record started, or one the record did not
see start, whose report was queued with no message behind it: the line counts both.

WHAT IT CANNOT COUNT. The state of the lessons review at a past opening is recorded nowhere: the
review's files are keyed by commit, and no record says which commit a past opening stood on. So
the lessons review half of the guard is not counted here, and the output says so.

WHAT THE GUARD RECORDED. Once the guard is installed it writes one line a refusal to a ledger
(pr-opening-refusals.tsv in the lessons review's state folder, and one older file beside it). The
lines in the window are counted by case, both halves of the guard included, and a Mac with no
ledger is said to have none, which is not the same answer as a ledger with nothing in the window.

--ledger   the guard's ledger of refusals (default: pr-opening-refusals.tsv in AI_REVIEW_STATE_DIR,
           or in ~/.claude/state/ai-review).
--records the folder holding one folder a project, each with one .jsonl a main session
           (default ~/.claude/projects). In the guard's count, records of subagents sit a level
           deeper and are not read, as the guard reads only the session's own transcript;
           --pr-figures reads them too, since a subagent can open a pull request.
--hooks    the hooks folder whose lib/ the reading comes from (default: payload/hooks beside this
           script's checkout).
Exit 0 counted; 2 wrong arguments, a library missing or the records folder not read; 3 the planted rows came out wrong.
"""
import argparse
import collections
import concurrent.futures
import datetime
import importlib.util
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
import time

HELPER = r'''
. "$1/lib/merge-target.sh" || exit 9
. "$1/lib/pr-opening.sh" || exit 9
declare -F ps_is_gh_pr_create ps_parse_payload ps_clean_payload po_opening_words po_gh_lowered po_missing >/dev/null || exit 9
[ -z "$(po_missing)" ] || exit 9
printf 'ready\n'
while IFS= read -r line; do
  payload="$(ps_clean_payload "$line")"
  if ! parsed="$(ps_parse_payload "$payload" segmented 2>/dev/null)"; then printf 'unparsed\t0\t-\n'; continue; fi
  command="${parsed%%$'\x1f'*}"
  # As the guard does: gh in another letter case is written gh before the shared reading is asked.
  case "$command" in
    *G[Hh]*|*gH*) command="$(po_gh_lowered "$command")" || { printf 'unparsed\t0\t-\n'; continue; } ;;
  esac
  if ps_is_gh_pr_create "$command" </dev/null 2>/dev/null; then
    # A reading that fails is a call the parser could not read, never one carrying what it set.
    PO_CREATES=""; PO_HEAD=""
    if ! po_opening_words "$command" 2>/dev/null; then printf 'unparsed\t0\t-\n'; continue; fi
    case "$PO_CREATES" in ''|*[!0-9]*) printf 'unparsed\t0\t-\n'; continue ;; esac
    if [ "$PO_CREATES" -ge 1 ]; then printf 'opening\t%s\t%s\n' "$PO_CREATES" "${PO_HEAD:--}"; else printf 'prints\t0\t-\n'; fi
  else
    printf 'other\t0\t-\n'
  fi
done
'''

# Asked of a command before the guard's own test, which costs a process a call: the three words an
# opening is written with, each standing as a word. Most commands hold the letters gh and pr inside
# a path or another word, and one that lacks any of these as a word is no opening by the guard's
# test either.
MAY_OPEN = tuple(re.compile(r"(?<![A-Za-z0-9_])(?:%s)(?![A-Za-z0-9_])" % words) for words in ("[Gg][Hh]", "pr", "create|new"))
# The label's two words anywhere in a brief, and the same with the near forms of the first word
# that the guard takes at a line's start. Counted beside what the guard reads from them.
WORDS = re.compile(r"(?i)reviews[ \t*_`]*branch")
NEAR_WORDS = re.compile(r"(?i)review(?:s|ing)?[ \t*_`]*branch")

LABELS = (
    ("records", "main session records read"),
    ("records_unreadable", "main session records that could not be opened"),
    ("asked", "Bash calls holding gh, pr and create or new as words, handed to the guard's own test"),
    ("openings", "Bash calls the guard reads as opening a pull request"),
    ("openings_head", "  naming the branch with --head"),
    ("openings_no_head", "  naming no branch (the guard reads the folder's, which a record does not hold)"),
    ("openings_many", "  opening more than one pull request in a command (the guard refuses: RECORD NOT READ)"),
    ("prints", "Bash calls that are gh pr create and only print (--help, -h, --dry-run), which the guard lets go"),
    ("unparsed", "Bash calls naming gh and pr that the guard's parser could not read"),
    ("agent_calls", "Agent calls in those records"),
    ("words_calls", "Agent calls whose brief holds the words REVIEWS BRANCH anywhere, in any letter case"),
    ("near_calls", "Agent calls whose brief holds only a near form of them (REVIEW BRANCH, REVIEWING BRANCH)"),
    ("prose_calls", "  of the two, briefs the guard reads no review from (the words are prose there, not a line that begins with them)"),
    ("declared_calls", "DECLARED: Agent calls whose brief the guard reads a review from (a line that begins with the label, or the label, a colon and a name inside a sentence)"),
    ("declared_unclear_calls", "DECLARED:   with a line that begins with the label and names no one branch"),
    ("declared_lost", "DECLARED:   launched in the background, never reported or stopped by the end of the record"),
    ("declared_running", "DECLARED: openings the guard would have refused as STILL RUNNING"),
    ("declared_running_reported", "DECLARED:   the agent reported later in the record"),
    ("declared_running_stopped", "DECLARED:   the agent was stopped later in the record"),
    ("declared_running_lost", "DECLARED:   the agent neither reported after that nor was stopped by the end of the record"),
    ("declared_running_resumed", "DECLARED:   the agent had finished and was running again after a message sent to it"),
    ("declared_again", "DECLARED: openings not held, met by an agent whose first run ended with no report of its own and whose later run had reported"),
    ("declared_unread", "DECLARED: openings the guard would have refused as FINDINGS UNREAD"),
    ("declared_not_read", "DECLARED: openings the guard would have refused as RECORD NOT READ (a launch or a line it cannot read)"),
    ("declared_vague", "DECLARED:   for an agent not yet reported whose brief has a line that begins with the label and names no one branch"),
    ("declared_no_head_held", "DECLARED: openings naming no branch with a declared review of any branch running or unread (not judged)"),
    ("described_calls", "UPPER BOUND: Agent calls with the word review in their description"),
    ("described_lost", "UPPER BOUND:   launched in the background, never reported or stopped by the end of the record"),
    ("described_running", "UPPER BOUND: openings with such an agent still running"),
    ("described_running_reported", "UPPER BOUND:   it reported later in the record"),
    ("described_running_stopped", "UPPER BOUND:   it was stopped later in the record"),
    ("described_running_lost", "UPPER BOUND:   it neither reported after that nor was stopped by the end of the record"),
    ("described_running_resumed", "UPPER BOUND:   it had finished and was running again after a message sent to it"),
    ("described_again", "UPPER BOUND: openings met by such an agent whose first run ended with no report of its own and whose later run had reported (not held)"),
    ("described_unread", "UPPER BOUND: openings with such an agent finished and its report not yet shown"),
    ("ledger_refusals", "RECORDED: refusals the guard wrote to its ledger in those days"),
    ("ledger_running", "RECORDED:   as STILL RUNNING"),
    ("ledger_unread", "RECORDED:   as FINDINGS UNREAD"),
    ("ledger_not_read", "RECORDED:   as RECORD NOT READ"),
    ("ledger_check", "RECORDED:   as CHECK NOT PASSED"),
    ("ledger_opens_ready", "RECORDED:   as OPENS READY"),
    ("ledger_switch", "RECORDED:   as SWITCH NOT READ"),
    ("ledger_marked_ready", "RECORDED:   as MARKED READY BY HAND"),
    ("ledger_unreadable", "RECORDED: ledger lines that could not be read"),
)
# The ledger's cases as the guard writes them, each to its count. One refusal can name two.
LEDGER_CASES = {"STILL RUNNING": "ledger_running", "FINDINGS UNREAD": "ledger_unread", "RECORD NOT READ": "ledger_not_read",
                "CHECK NOT PASSED": "ledger_check", "OPENS READY": "ledger_opens_ready", "SWITCH NOT READ": "ledger_switch",
                "MARKED READY BY HAND": "ledger_marked_ready"}


def fail(code, why):
    sys.stderr.write("review-before-pr-count: %s\n" % why)
    sys.exit(code)


def load_reader(hooks):
    path = os.path.join(hooks, "lib", "review-agents.py")
    # Loading it would otherwise leave a compiled copy beside it, in a folder this script only reads.
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("review_agents", path)
    if spec is None or not os.path.isfile(path):
        fail(2, "%s is missing, so the guard's own reading is not there to count with" % path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class Parser:
    """The guard's own shell parser, kept open for the run: one line in, one answer out."""

    def __init__(self, hooks):
        self.proc = subprocess.Popen(["bash", "-c", HELPER, "review-before-pr-count", hooks],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        if self.proc.stdout.readline().strip() != b"ready":
            fail(2, "the guard's parser could not be loaded from %s/lib (merge-target.sh, push-scope.sh and pr-opening.sh)" % hooks)

    def ask(self, command, cwd):
        payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": command}, "cwd": cwd or "/"})
        self.proc.stdin.write(payload.encode("utf-8", "replace") + b"\n")
        self.proc.stdin.flush()
        answer = self.proc.stdout.readline().decode("utf-8", "replace").rstrip("\n").split("\t")
        if len(answer) != 3 or answer[0] not in ("opening", "prints", "other", "unparsed") or not answer[1].isdigit():
            fail(2, "the guard's parser stopped answering, so the count was not finished and nothing it printed can be used")
        return answer[0], int(answer[1]), answer[2]

    def close(self):
        self.proc.stdin.close()
        self.proc.wait()


def worst(states):
    """The case the guard would name for these states. A reviewer set running again by a message
    is refused as still running, like one on its first run."""
    for state, case in (("odd", "odd"), ("running", "running"), ("resumed", "running"), ("unread", "unread")):
        if state in states:
            return case
    return "none"


def count_record(path, ra, parser, counts):
    def brief(prompt, description):
        # The guard's own reading of a brief: the names it declares, and its lines naming none.
        names, unclear = ra.declared(prompt)
        return (names, unclear) if names or unclear else None

    def every(prompt, description):
        # Asked of every Agent call: whether its brief holds the words at all, and whether the
        # guard reads a review from them.
        counts["agent_calls"] += 1
        if NEAR_WORDS.search(prompt):
            counts["words_calls" if WORDS.search(prompt) else "near_calls"] += 1
            if brief(prompt, description) is None:
                counts["prose_calls"] += 1
        return "review" in description.lower()

    declared = ra.Reader(brief, ra.declares, "a record")
    described = ra.Reader(every, lambda raw: b'"Agent"' in raw, "a record")
    declared_broken = False
    waited = []  # (which reading, the ids running at one opening)
    try:
        handle = open(path, "rb")
    except OSError:
        counts["records_unreadable"] += 1
        return
    counts["records"] += 1
    with handle:
        for number, raw in enumerate(handle, 1):
            if not declared_broken:
                try:
                    declared.feed(number, raw)
                except ra.Unreadable:
                    declared_broken = True
            try:
                described.feed(number, raw)
            except ra.Unreadable:
                pass
            if b'"Bash"' not in raw or b"pr" not in raw or not any(gh in raw for gh in (b"gh", b"GH", b"Gh", b"gH")):
                continue
            try:
                entry = json.loads(raw.decode("utf-8", "replace"))
            except ValueError:
                continue
            if not isinstance(entry, dict) or entry.get("type") != "assistant":
                continue
            for block in ra.blocks(entry):
                given = block.get("input") if isinstance(block.get("input"), dict) else {}
                command = given.get("command")
                if block.get("type") != "tool_use" or block.get("name") != "Bash" or not isinstance(command, str):
                    continue
                if not all(word.search(command) for word in MAY_OPEN):
                    continue
                counts["asked"] += 1
                kind, creates, head = parser.ask(command, entry.get("cwd") if isinstance(entry.get("cwd"), str) else "/")
                if kind == "unparsed":
                    counts["unparsed"] += 1
                if kind == "prints":
                    counts["prints"] += 1
                if kind != "opening":
                    continue
                counts["openings"] += 1
                if creates > 1:
                    counts["openings_many"] += 1
                    continue
                counts["openings_head" if head != "-" else "openings_no_head"] += 1
                for name, reader in (("declared", declared), ("described", described)):
                    followed = reader.reviews
                    vague = False
                    if name == "declared" and head != "-":
                        # As the guard follows them: a brief declared for this branch, and one
                        # with a line naming no branch, which it cannot read while that agent
                        # has not reported.
                        mine = {i: r for i, r in followed.items() if head.lower() in r["chosen"][0]}
                        vague = any(r["chosen"][1] and ra.state_of(r) in ("running", "resumed", "unread", "odd")
                                    for i, r in followed.items() if i not in mine)
                        followed = mine
                    states = {i: ra.state_of(r) for i, r in followed.items()}
                    what = worst(states.values())
                    if vague:
                        counts["declared_vague"] += 1
                        what = "odd"
                    if name == "declared" and declared_broken:
                        what = "odd"
                    if name == "declared" and head == "-":
                        if what != "none":
                            counts["declared_no_head_held"] += 1
                        continue
                    # An agent settled only by the report of a later run, one a message started or
                    # one whose report was queued with no message behind it: its own run ended
                    # with no report (it was stopped, or a notice showed it as over).
                    if any(s == "settled" and r["later"] and not r["shown"] and r["launch"] not in ("foreground", "error")
                           for r, s in ((followed[i], s) for i, s in states.items())):
                        counts[name + "_again"] += 1
                    if what == "odd":
                        if name == "declared":
                            counts["declared_not_read"] += 1
                    elif what == "running":
                        counts[name + "_running"] += 1
                        if "resumed" in states.values():
                            counts[name + "_running_resumed"] += 1
                        # Each agent running now, with the reports shown for it so far: one more
                        # by the end of the record is a report of the run going at this opening.
                        waited.append((name, reader, [(i, followed[i]["reports"]) for i, s in states.items()
                                                      if s in ("running", "resumed")]))
                    elif what == "unread":
                        counts[name + "_unread"] += 1
    for name, reader, ids in waited:
        ends = {"settled" if reader.reviews[i]["reports"] > reports else ra.state_of(reader.reviews[i]) for i, reports in ids}
        if ends & {"running", "resumed", "unread", "odd"}:
            counts[name + "_running_lost"] += 1
        elif "stopped" in ends:
            counts[name + "_running_stopped"] += 1
        else:
            counts[name + "_running_reported"] += 1
    for name, reader in (("declared", declared), ("described", described)):
        counts[name + "_calls"] += len(reader.reviews)
        counts[name + "_lost"] += sum(1 for r in reader.reviews.values()
                                      if r["launch"] == "background" and not r["reports"] and ra.state_of(r) in ("running", "unread"))
    counts["declared_unclear_calls"] += sum(1 for r in declared.reviews.values() if r["chosen"][1])


def count_ledger(paths, since, counts):
    """The guard's own ledger of refusals: one line each, counted by case. Returns whether any
    ledger file was there, because no file and a file with no line in the window are not the same
    answer."""
    found = False
    for path in paths:
        try:
            handle = open(path, "rb")
        except OSError:
            continue
        found = True
        with handle:
            for raw in handle:
                fields = raw.decode("utf-8", "replace").rstrip("\n").split("\t")
                cases = fields[1].split(",") if len(fields) == 5 else []
                if not fields[0].isdigit() or not cases or any(case not in LEDGER_CASES for case in cases):
                    counts["ledger_unreadable"] += 1
                    continue
                if int(fields[0]) < since:
                    continue
                counts["ledger_refusals"] += 1
                for case in cases:
                    counts[LEDGER_CASES[case]] += 1
    return found


def count_records(paths, ra, parser):
    counts = collections.Counter()
    for path in paths:
        count_record(path, ra, parser, counts)
    return counts


def read_records(records, since, hooks, until=None, kinds=None):
    sys.dont_write_bytecode = True
    sys.path.insert(0, os.path.join(hooks, "lib"))
    try:
        import transcript_records
    except ImportError as e:
        fail(2, "the shared reader of session records is not in %s/lib (%s)" % (hooks, e))
    try:
        reading = transcript_records.read(root=records, since=since, until=until, kinds=kinds, say=None)
    except transcript_records.NoRecords as e:
        fail(2, e.unnamed)
    if reading.root in reading.unread:
        fail(2, "the records folder could not be listed")
    return reading


REACHES = {"own": "sessions run at the prompt", "agent": "agent records", "run": "worktree and temporary folder runs"}


def print_reach(reading):
    for kind in reading.kinds:
        reach = kind.reach(reading.now)
        if kind.empty():
            sys.stdout.write("%7d  records at all of the %s\n" % (0, REACHES[kind.key]))
        elif reach is None:
            sys.stdout.write("%7d  records of the %s, %s\n" % (
                len(kind.files + kind.older + kind.no_plain_files), REACHES[kind.key], kind.no_reach_text()))
        else:
            sys.stdout.write("%7d  whole days back that the %s reach\n" % (reach, REACHES[kind.key]))
    if reading.unread:
        import transcript_records
        sys.stdout.write("%7d  %s, so not counted below\n" % (len(reading.unread), transcript_records.UNREAD_FOLDERS))
    if reading.log_unread:
        sys.stdout.write("%7d  removal logs that could not be read, so the days above may be too many\n" % len(reading.log_unread))
    if reading.log_bad_lines:
        sys.stdout.write("%7d  lines of the removal log that could not be read, so the days above may be too many\n" % reading.log_bad_lines)


def print_short(reading):
    for kind in reading.short():
        sys.stdout.write("the %s do not reach back to the start of the window asked for: %s\n" % (
            REACHES[kind.key], reading.real_window(kind)))


# --- planted rows: records written here, whose answers are known ---

def _line(kind, stamp, **more):
    line = {"type": kind, "timestamp": "2026-12-03T19:%02d:00.000Z" % stamp}
    line.update(more)
    return json.dumps(line)


def _agent(stamp, rid, description, *brief):
    return _line("assistant", stamp, message={"role": "assistant", "content": [
        {"type": "tool_use", "id": rid, "name": "Agent",
         "input": {"description": description, "subagent_type": "general-purpose", "prompt": "\n".join(brief)}}]})


def _launched(stamp, rid):
    return _line("user", stamp, toolUseResult={"isAsync": True, "status": "async_launched", "agentId": "ag-" + rid},
                 message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": rid, "is_error": False, "content": "x"}]})


def _notice(rid):
    return "<task-notification>\n<task-id>ag-%s</task-id>\n<tool-use-id>%s</tool-use-id>\n<status>completed</status>\n</task-notification>" % (rid, rid)


def _queued(stamp, rid):
    return _line("queue-operation", stamp, operation="enqueue", content=_notice(rid))


def _shown(stamp, rid):
    return _line("attachment", stamp, attachment={"type": "queued_command", "prompt": _notice(rid)})


def _send(stamp, rid):
    """A message sent to the call's agent, and the answer that it was resumed: two lines."""
    return "\n".join((
        _line("assistant", stamp, message={"role": "assistant", "content": [
            {"type": "tool_use", "id": "toolu_send" + rid, "name": "SendMessage", "input": {"to": "ag-" + rid, "message": "x"}}]}),
        _line("user", stamp, toolUseResult={"success": True, "message": "x", "pin": None,
                                            "resumedAgentId": "ag-" + rid, "revivedAgentId": "ag-" + rid},
              message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_send" + rid, "content": "x"}]})))


def _again(rid):
    """The report of a run a send started: the agent as its task id, the send as its call."""
    return "<task-notification>\n<task-id>ag-%s</task-id>\n<tool-use-id>toolu_send%s</tool-use-id>\n</task-notification>" % (rid, rid)


def _requeued(stamp, rid):
    return _line("queue-operation", stamp, operation="enqueue", content=_again(rid))


def _reshown(stamp, rid):
    return _line("attachment", stamp, attachment={"type": "queued_command", "prompt": _again(rid)})


def _ended(stamp, rid):
    """A notice shown for the call's agent that says it was stopped, and carries no call's id."""
    return _line("attachment", stamp, attachment={"type": "queued_command", "prompt":
                 "<task-notification>\n<task-id>ag-%s</task-id>\n<status>stopped</status>\n</task-notification>" % rid})


def _unsent(rid):
    """The report of a run the record did not see start: the agent as its task id, and no call."""
    return "<task-notification>\n<task-id>ag-%s</task-id>\n<status>completed</status>\n</task-notification>" % rid


def _stop(stamp, rid):
    """A TaskStop naming the call's agent, the notice the stop leaves queued (the call's id, the
    status killed), and TaskStop's answer that it stopped it: three lines, as a record has them."""
    return "\n".join((
        _line("assistant", stamp, message={"role": "assistant", "content": [
            {"type": "tool_use", "id": "toolu_stop" + rid, "name": "TaskStop", "input": {"task_id": "ag-" + rid}}]}),
        _line("queue-operation", stamp, operation="enqueue", content=_notice(rid).replace("completed", "killed")),
        _line("user", stamp, toolUseResult={"message": "Successfully stopped task: ag-" + rid, "task_id": "ag-" + rid},
              message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_stop" + rid, "content": "x"}]})))


def _stop_refused(stamp, rid):
    """A TaskStop naming the call's own tool use id, which stops nothing, and its error answer."""
    return "\n".join((
        _line("assistant", stamp, message={"role": "assistant", "content": [
            {"type": "tool_use", "id": "toolu_stopc" + rid, "name": "TaskStop", "input": {"task_id": rid}}]}),
        _line("user", stamp, toolUseResult="Error: No task found with ID: " + rid,
              message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_stopc" + rid, "is_error": True,
                                                    "content": "<tool_use_error>No task found with ID: %s</tool_use_error>" % rid}]})))


def _bash(stamp, command):
    return _line("assistant", stamp, cwd="/", message={"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_b%02d" % stamp, "name": "Bash", "input": {"command": command}}]})


def _open(stamp, head=None):
    return _bash(stamp, "gh pr create%s --title T --body B" % (" --head " + head if head else ""))


PLANTED = {
    # One declared review of feat/a: running at the first opening, unread at the second, shown by
    # the third. An opening of another branch, and a gh pr call that opens nothing.
    "a.jsonl": [
        _agent(1, "toolu_P1", "Check of a", "Read the rules.", "REVIEWS BRANCH: feat/a", "Report."),
        _launched(2, "toolu_P1"),
        _open(3, "feat/a"),
        _queued(4, "toolu_P1"),
        _open(5, "feat/a"),
        _shown(6, "toolu_P1"),
        _open(7, "feat/a"),
        _bash(8, "gh pr view 5 --json state"),
        _bash(8, 'echo "gh pr create --fill"'),
        # A made up login that holds the letters gh, under a folder named projects.
        _bash(8, "ls /" + "Users/robin-knightley/projects && git log --grep create"),
        _bash(8, "gh pr create --help"),
        # gh in capitals runs gh on a Mac's file system, and a word the shell expands may take
        # the switch after it, so both are openings.
        _bash(8, "GH pr create --head feat/a --title T --body B"),
        _bash(8, "gh pr create --fill $EXTRA --dry-run"),
        _open(9, "feat/b"),
    ],
    # A declared review that never reports, its line in a near spelling, one that is stopped, an
    # agent only described as a review that never reports, an opening naming no branch, and two
    # openings in one command.
    "b.jsonl": [
        _agent(1, "toolu_P2", "Check of c", "**REVIEWS BRANCH:** `origin/feat/c`."),
        _launched(2, "toolu_P2"),
        _open(3, "feat/c"),
        _agent(4, "toolu_P3", "Check of d", "REVIEWS BRANCH: feat/d"),
        _launched(5, "toolu_P3"),
        _stop_refused(6, "toolu_P3"),
        _open(6, "feat/d"),
        _stop(7, "toolu_P3"),
        _open(8, "feat/d"),
        _agent(9, "toolu_P4", "Code review of the fix", "Read the diff."),
        _launched(10, "toolu_P4"),
        _open(11),
        _bash(12, "gh pr create --head feat/x --title T --body B && gh pr create --head feat/y --title T --body B"),
    ],
    # A line that names a review and is not JSON: from there the guard cannot read the record.
    "c.jsonl": [
        '{"type":"assistant","message": REVIEWS BRANCH: feat/e',
        _open(2, "feat/e"),
    ],
    # An agent still running whose brief has a line that begins with the label and names no
    # branch: the guard cannot tell which branch it reviews, so an opening of any branch is one it
    # cannot read.
    "d.jsonl": [
        _agent(1, "toolu_P5", "Look at f", "REVIEWS BRANCH: <branch>"),
        _launched(2, "toolu_P5"),
        _open(3, "feat/g"),
    ],
    # Briefs that hold the words as prose, which the guard does not read, and one that holds the
    # label, a colon and a name inside a sentence, which it reads as a review of that name only.
    "e.jsonl": [
        _agent(1, "toolu_P6", "Build of h", "Never write the words REVIEWS BRANCH in a builder's brief.",
               "Its line was REVIEWS BRANCH: <branch> before."),
        _launched(2, "toolu_P6"),
        _open(3, "feat/h"),
        _agent(4, "toolu_P7", "Look at j", "This agent REVIEWS BRANCH: feat/j"),
        _launched(5, "toolu_P7"),
        _open(6, "feat/j"),
        _open(7, "feat/k"),
        _agent(8, "toolu_P8", "Build of i", "She will review branch protection rules."),
        _launched(9, "toolu_P8"),
    ],
    # A declared review of feat/m that reported and was then sent a message: running again at the
    # first opening, its new report unread at the second, shown by the third. And an agent only
    # described as a review, resumed the same way, which never reports again.
    "f.jsonl": [
        _agent(1, "toolu_P9", "Check of m", "REVIEWS BRANCH: feat/m"),
        _launched(2, "toolu_P9"),
        _queued(3, "toolu_P9"),
        _shown(4, "toolu_P9"),
        _send(5, "toolu_P9"),
        _open(6, "feat/m"),
        _requeued(7, "toolu_P9"),
        _open(8, "feat/m"),
        _reshown(9, "toolu_P9"),
        _open(10, "feat/m"),
        _agent(11, "toolu_PA", "Code review of n", "Read the diff."),
        _launched(12, "toolu_PA"),
        _shown(13, "toolu_PA"),
        _send(14, "toolu_PA"),
        _open(15, "feat/n"),
    ],
    # A declared review of feat/q, described as a review too, whose first run a notice showed as
    # stopped, with no TaskStop in the record: not held at the first opening. Sent a message, it is
    # running again at the second, and by the third the report of that run was shown, which is
    # the agent's report.
    "g.jsonl": [
        _agent(1, "toolu_PB", "Code review of q", "REVIEWS BRANCH: feat/q"),
        _launched(2, "toolu_PB"),
        _ended(3, "toolu_PB"),
        _open(4, "feat/q"),
        _send(5, "toolu_PB"),
        _open(6, "feat/q"),
        _requeued(7, "toolu_PB"),
        _reshown(8, "toolu_PB"),
        _open(9, "feat/q"),
    ],
    # A declared review of feat/r whose first run a notice showed as stopped, and whose later run
    # no message of the record started: its report is queued with none behind it, unread at the
    # first opening, and shown by the second, which is the agent's report.
    "h.jsonl": [
        _agent(1, "toolu_PC", "Check of r", "REVIEWS BRANCH: feat/r"),
        _launched(2, "toolu_PC"),
        _ended(3, "toolu_PC"),
        _line("queue-operation", 4, operation="enqueue", content=_unsent("toolu_PC")),
        _open(5, "feat/r"),
        _line("attachment", 6, attachment={"type": "queued_command", "prompt": _unsent("toolu_PC")}),
        _open(7, "feat/r"),
    ],
}

PLANTED_LEDGER_SINCE = 1000
PLANTED_LEDGER = [
    "2000\tSTILL RUNNING\tacme/widget\tfeat/a\t0123abc",
    "2001\tFINDINGS UNREAD,STILL RUNNING\tacme/widget\tfeat/a\t0123abc",
    "2002\tRECORD NOT READ\t-\t-\t-",
    "2004\tCHECK NOT PASSED\tacme/widget\tfeat/a\t0123abc",
    "2005\tOPENS READY\tacme/widget\tfeat/a\t0123abc",
    "2006\tSWITCH NOT READ\tacme/widget\tfeat/a\t0123abc",
    "2007\tMARKED READY BY HAND\tacme/widget\t-\t-",
    "999\tSTILL RUNNING\tacme/widget\tfeat/a\t0123abc",
    "2003\tSOMETHING ELSE\tacme/widget\tfeat/a\t0123abc",
    "not a line of the ledger",
]

PLANTED_COUNTS = {
    "records": 8, "records_unreadable": 0, "asked": 27,
    "openings": 25, "openings_head": 22, "openings_no_head": 2, "openings_many": 1, "prints": 1, "unparsed": 0,
    "agent_calls": 12, "words_calls": 9, "near_calls": 1, "prose_calls": 2,
    "declared_calls": 8, "declared_unclear_calls": 1, "declared_lost": 3,
    "declared_running": 6, "declared_running_reported": 3, "declared_running_stopped": 1, "declared_running_lost": 2,
    "declared_running_resumed": 2, "declared_again": 2,
    "declared_unread": 3, "declared_not_read": 2, "declared_vague": 1, "declared_no_head_held": 1,
    "described_calls": 3, "described_lost": 1,
    "described_running": 3, "described_running_reported": 1, "described_running_stopped": 0, "described_running_lost": 2,
    "described_running_resumed": 2, "described_again": 1,
    "described_unread": 0,
    "ledger_refusals": 7, "ledger_running": 2, "ledger_unread": 1, "ledger_not_read": 1, "ledger_check": 1,
    "ledger_opens_ready": 1, "ledger_switch": 1, "ledger_marked_ready": 1, "ledger_unreadable": 2,
}


def planted_rows(ra, parser):
    """The planted records through the same counting. Returns the labels that came out wrong."""
    with tempfile.TemporaryDirectory(prefix="review-before-pr-count.") as root:
        os.mkdir(os.path.join(root, "planted"))
        for name, lines in PLANTED.items():
            with open(os.path.join(root, "planted", name), "w", encoding="utf-8") as out:
                out.write("\n".join(lines) + "\n")
        counts = count_records([os.path.join(root, "planted", name) for name in sorted(PLANTED)], ra, parser)
        ledger = os.path.join(root, "ledger.tsv")
        with open(ledger, "w", encoding="utf-8") as out:
            out.write("\n".join(PLANTED_LEDGER) + "\n")
        count_ledger([ledger + ".1", ledger], PLANTED_LEDGER_SINCE, counts)
    return ["%s: planted %d, counted %d" % (label, PLANTED_COUNTS[key], counts[key])
            for key, label in LABELS if counts[key] != PLANTED_COUNTS[key]]


# --- the success figures: pushes after opening, and opened to merged ---

PR_URL = re.compile(r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([0-9]+)")
GH_SECONDS = 60
GH_WORKERS = 6
EASTERN = "America/New_York"


def pr_openings(paths, parser, ra):
    found, unopened = set(), 0
    for path in paths:
        try:
            handle = open(path, "rb")
        except OSError:
            unopened += 1
            continue
        calls = set()
        with handle:
            for raw in handle:
                if b"pr" not in raw and b"/pull/" not in raw:
                    continue
                try:
                    entry = json.loads(raw.decode("utf-8", "replace"))
                except ValueError:
                    continue
                if not isinstance(entry, dict):
                    continue
                for block in ra.blocks(entry):
                    if block.get("type") == "tool_use" and block.get("name") == "Bash":
                        given = block.get("input") if isinstance(block.get("input"), dict) else {}
                        command = given.get("command")
                        if not isinstance(command, str) or not all(word.search(command) for word in MAY_OPEN):
                            continue
                        kind, creates, _head = parser.ask(command, entry.get("cwd") if isinstance(entry.get("cwd"), str) else "/")
                        if kind == "opening" and creates == 1:
                            calls.add(block.get("id"))
                    elif block.get("type") == "tool_result" and block.get("tool_use_id") in calls and not block.get("is_error"):
                        addresses = PR_URL.findall(ra.said(block))
                        if addresses:
                            found.add((addresses[-1][0].lower(), int(addresses[-1][1])))
    return found, unopened


def gh_pull(repo, number):
    """What GitHub says of one pull request: its state, when it opened and merged, and when each of
    its commits was made. None when gh fails, is slow or answers in another shape."""
    try:
        done = subprocess.run(["gh", "pr", "view", str(number), "--repo", repo, "--json", "state,createdAt,mergedAt,baseRefName,commits"],
                              stdin=subprocess.DEVNULL, capture_output=True, timeout=GH_SECONDS)
        answer = json.loads(done.stdout.decode("utf-8", "replace")) if done.returncode == 0 else None
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None
    return answer if isinstance(answer, dict) else None


def stamp(text):
    try:
        return datetime.datetime.fromisoformat(str(text).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def pr_figures(pulls, start, end, fetch):
    """The two figures claude-config#4358 is judged by, from GitHub's own answer for each pull
    request: of the merged ones opened in [start, end), how many had a push after they opened, and
    the median minutes from opened to merged. A push after opening is read as a commit whose
    commit date is after the opening, which a commit made then or rebased then has; a commit made
    before the opening and pushed after it is not seen."""
    counts = collections.Counter(found=len(pulls))
    minutes = []
    with concurrent.futures.ThreadPoolExecutor(GH_WORKERS) as pool:
        answers = list(pool.map(lambda pull: fetch(*pull), sorted(pulls)))
    for answer in answers:
        opened = stamp(answer.get("createdAt")) if answer else None
        if answer is None or opened is None:
            counts["unread"] += 1
            continue
        if answer.get("state") != "MERGED" or not start <= opened < end:
            continue
        merged = stamp(answer.get("mergedAt"))
        if merged is None:
            counts["unread"] += 1
            continue
        counts["merged"] += 1
        minutes.append((merged - opened) / 60)
        commits = answer.get("commits") if isinstance(answer.get("commits"), list) else []
        later = [c for c in commits if isinstance(c, dict) and (stamp(c.get("committedDate")) or 0) > opened]
        if later:
            counts["pushed"] += 1
        if any(not base_merge(c.get("messageHeadline"), answer.get("baseRefName")) for c in later):
            counts["pushed_own"] += 1
    counts["median"] = round(statistics.median(minutes)) if minutes else -1
    return counts


def base_merge(headline, base):
    if not isinstance(headline, str) or not isinstance(base, str) or not base:
        return False
    name = re.escape(base)
    return re.match(r"Merge (?:branch '%s'|remote-tracking branch '(?:origin|upstream)/%s'|"
                    r"branch '%s' of \S+|\S+/%s)(?: into |$)|Merge %s(?: into |, with |: | after )"
                    % (name, name, name, name, name), headline) is not None


def print_pr_figures(counts, first, last):
    out = sys.stdout.write
    out("pull requests opened from %s to %s (US Eastern, the second day not included)\n" % (first, last))
    out("%7d  pull requests gh pr create opened, found in the records\n" % counts["found"])
    out("%7d  could not be read from GitHub, so not counted below\n" % counts["unread"])
    out("%7d  MERGED: merged pull requests opened in the window\n" % counts["merged"])
    out("%7d  MERGED:   with a push after they opened (a commit dated after the opening)\n" % counts["pushed"])
    out("%7d  MERGED:   with one other than a merge bringing in the base branch\n" % counts["pushed_own"])
    if counts["merged"]:
        out("share with a push after opening: %d%% (%d of %d)\n" % (round(100 * counts["pushed"] / counts["merged"]), counts["pushed"], counts["merged"]))
        out("share with a push after opening, base merges left out: %d%% (%d of %d)\n"
            % (round(100 * counts["pushed_own"] / counts["merged"]), counts["pushed_own"], counts["merged"]))
        out("median opened to merged: %d minutes (n=%d)\n" % (counts["median"], counts["merged"]))
    else:
        out("share with a push after opening: none merged, so no share\n")
        out("median opened to merged: none merged, so no median\n")


PLANTED_PULLS = {
    ("acme/widget", 1): {"state": "MERGED", "createdAt": "2026-01-05T15:00:00Z", "mergedAt": "2026-01-05T16:00:00Z",
                         "commits": [{"committedDate": "2026-01-05T14:00:00Z"}, {"committedDate": "2026-01-05T15:10:00Z"}]},
    ("acme/widget", 2): {"state": "MERGED", "createdAt": "2026-01-05T15:00:00Z", "mergedAt": "2026-01-05T15:10:00Z",
                         "commits": [{"committedDate": "2026-01-05T14:59:59Z"}]},
    ("acme/widget", 3): {"state": "OPEN", "createdAt": "2026-01-05T15:00:00Z", "mergedAt": None, "commits": []},
    ("acme/widget", 4): {"state": "MERGED", "createdAt": "2025-12-01T15:00:00Z", "mergedAt": "2025-12-01T15:01:00Z", "commits": []},
    ("acme/widget", 5): None,
    ("acme/widget", 6): {"state": "MERGED", "createdAt": "2026-01-05T15:00:00Z", "mergedAt": "2026-01-05T17:00:00Z",
                         "baseRefName": "main", "commits": [{"committedDate": "2026-01-05T14:00:00Z", "messageHeadline": "Fix"},
                                                            {"committedDate": "2026-01-05T16:00:00Z",
                                                             "messageHeadline": "Merge remote-tracking branch 'origin/main' into fix/x"}]},
}
PLANTED_PR_COUNTS = {"found": 6, "unread": 1, "merged": 3, "pushed": 2, "pushed_own": 1, "median": 60}


def planted_pr_rows():
    """The success figures' own planted rows: GitHub's answers written here, through the same
    arithmetic. Returns the figures that came out wrong."""
    start, end = stamp("2026-01-01T05:00:00Z"), stamp("2026-01-08T05:00:00Z")
    counts = pr_figures(set(PLANTED_PULLS), start, end, lambda repo, number: PLANTED_PULLS[(repo, number)])
    return ["%s: planted %d, counted %d" % (key, want, counts[key]) for key, want in PLANTED_PR_COUNTS.items() if counts[key] != want]


def eastern_midnight(day):
    from zoneinfo import ZoneInfo
    try:
        when = datetime.datetime.strptime(day, "%Y-%m-%d")
    except (TypeError, ValueError):
        fail(2, "--from and --to take a day as YYYY-MM-DD")
    return when.replace(tzinfo=ZoneInfo(EASTERN)).timestamp()


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(add_help=True, description="Counts only. See the header of this file.")
    ap.add_argument("--days", type=int, default=14)
    ap.add_argument("--records", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--hooks", default=os.path.join(os.path.dirname(here), "payload", "hooks"))
    ap.add_argument("--planted-only", action="store_true")
    ap.add_argument("--ledger", default=os.path.join(
        os.environ.get("AI_REVIEW_STATE_DIR") or os.path.expanduser("~/.claude/state/ai-review"), "pr-opening-refusals.tsv"))
    ap.add_argument("--pr-figures", action="store_true")
    ap.add_argument("--from", dest="first")
    ap.add_argument("--to", dest="last")
    args = ap.parse_args()
    if args.days < 1:
        fail(2, "--days takes a whole number of days, 1 or more")
    if args.pr_figures:
        if not args.first or not args.last:
            fail(2, "--pr-figures needs the window it counts, as --from YYYY-MM-DD --to YYYY-MM-DD")
        start, end = eastern_midnight(args.first), eastern_midnight(args.last)
        if end <= start:
            fail(2, "--to must be a later day than --from")
    ra = load_reader(args.hooks)
    parser = Parser(args.hooks)
    wrong = planted_rows(ra, parser) + planted_pr_rows()
    if wrong:
        parser.close()
        sys.stdout.write("PLANTED ROWS WRONG, so no record was read:\n")
        for line in wrong:
            sys.stdout.write("  " + line.strip() + "\n")
        sys.exit(3)
    sys.stdout.write("planted rows: all %d counts came out as planted\n" % (len(LABELS) + len(PLANTED_PR_COUNTS)))
    if args.planted_only:
        parser.close()
        return
    if args.pr_figures:
        reading = read_records(args.records, start, args.hooks, until=end)
        pulls, unopened = pr_openings(reading.paths(), parser, ra)
        parser.close()
        print_reach(reading)
        print_short(reading)
        sys.stdout.write("%7d  records that could not be opened, so what was opened in them is not counted below\n" % unopened)
        print_pr_figures(pr_figures(pulls, start, end, gh_pull), args.first, args.last)
        return
    since = time.time() - args.days * 86400
    reading = read_records(args.records, since, args.hooks, kinds=["own", "run"])
    counts = count_records(reading.paths("sessions"), ra, parser)
    parser.close()
    ledger_there = count_ledger([args.ledger + ".1", args.ledger], since, counts)
    sys.stdout.write("records changed in the last %d days\n" % args.days)
    print_reach(reading)
    print_short(reading)
    for key, label in LABELS:
        if key.startswith("ledger_") and not ledger_there:
            continue
        sys.stdout.write("%7d  %s\n" % (counts[key], label))
    if not ledger_there:
        sys.stdout.write("RECORDED: no ledger of refusals is on this Mac, so the guard has refused nothing here or is not installed here\n")
    sys.stdout.write("NOT COUNTED: the lessons review's state at a past opening, which no record holds (see this file's header)\n")


if __name__ == "__main__":
    main()
