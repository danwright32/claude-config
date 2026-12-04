#!/usr/bin/env python3
"""How often the guard on opening a pull request would have held, counted over this Mac's own
session records (claude-config#4358).

    python3 -I tools/review-before-pr-count.py [--days 14] [--records DIR] [--hooks DIR]
    python3 -I tools/review-before-pr-count.py --planted-only

READ ONLY. It prints counts under fixed labels and nothing else. No command, branch, description,
path or other text from a record is printed, written to a file or copied anywhere: a command is
handed to the guard's own parser through a pipe, and what comes back is one of three words, a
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
                     branch: what the guard reads. A record written before that line existed holds
                     none, so over older history these are zero by construction.
  described reviews  Agent calls with the word review in their description, whatever branch they
                     were for. The guard does not read these. They are an upper bound on what a
                     session that had written the line would have met.
For each, whether one was still running, or finished with its report not yet shown, and for one
still running whether it reported later in the record, was stopped later, or did neither by the
end of the record (an agent lost with a restarted session reads this way, and so does a record
that simply ends).

WHAT IT CANNOT COUNT. The state of the lessons review at a past opening is recorded nowhere: the
review's files are keyed by commit, and no record says which commit a past opening stood on. So
the lessons review half of the guard is not counted here, and the output says so.

--records  the folder holding one folder a project, each with one .jsonl a main session
           (default ~/.claude/projects). Records of subagents sit a level deeper and are not read,
           as the guard reads only the session's own transcript.
--hooks    the hooks folder whose lib/ the reading comes from (default: payload/hooks beside this
           script's checkout).
Exit 0 counted; 2 wrong arguments or a library missing; 3 the planted rows came out wrong.
"""
import argparse
import collections
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import time

HELPER = r'''
. "$1/lib/merge-target.sh" || exit 9
. "$1/lib/pr-opening.sh" || exit 9
for f in ps_is_gh_pr_create ps_parse_payload ps_clean_payload po_opening_words; do
  declare -F "$f" >/dev/null || exit 9
done
printf 'ready\n'
while IFS= read -r line; do
  payload="$(ps_clean_payload "$line")"
  if ! parsed="$(ps_parse_payload "$payload" segmented 2>/dev/null)"; then printf 'unparsed\t0\t-\n'; continue; fi
  command="${parsed%%$'\x1f'*}"
  if ps_is_gh_pr_create "$command" </dev/null 2>/dev/null; then
    po_opening_words "$command" 2>/dev/null
    printf 'opening\t%s\t%s\n' "$PO_CREATES" "${PO_HEAD:--}"
  else
    printf 'other\t0\t-\n'
  fi
done
'''

# Asked of a command before the guard's own test, which costs a process a call: the three words an
# opening is written with, each standing as a word. Most commands hold the letters gh and pr inside
# a path or another word, and one that lacks any of these as a word is no opening by the guard's
# test either.
MAY_OPEN = tuple(re.compile(r"(?<![A-Za-z0-9_])(?:%s)(?![A-Za-z0-9_])" % words) for words in ("gh", "pr", "create|new"))

LABELS = (
    ("records", "main session records read"),
    ("records_unreadable", "main session records that could not be opened"),
    ("asked", "Bash calls holding gh, pr and create or new as words, handed to the guard's own test"),
    ("openings", "Bash calls the guard reads as opening a pull request"),
    ("openings_head", "  naming the branch with --head"),
    ("openings_no_head", "  naming no branch (the guard reads the folder's, which a record does not hold)"),
    ("openings_many", "  opening more than one pull request in a command (the guard refuses: RECORD NOT READ)"),
    ("unparsed", "Bash calls naming gh and pr that the guard's parser could not read"),
    ("declared_calls", "DECLARED: Agent calls carrying the line REVIEWS BRANCH"),
    ("declared_lost", "DECLARED:   launched in the background, never reported or stopped by the end of the record"),
    ("declared_running", "DECLARED: openings the guard would have refused as STILL RUNNING"),
    ("declared_running_reported", "DECLARED:   the agent reported later in the record"),
    ("declared_running_stopped", "DECLARED:   the agent was stopped later in the record"),
    ("declared_running_lost", "DECLARED:   the agent never reported and was never stopped by the end of the record"),
    ("declared_unread", "DECLARED: openings the guard would have refused as FINDINGS UNREAD"),
    ("declared_not_read", "DECLARED: openings the guard would have refused as RECORD NOT READ (a launch or a line it cannot read)"),
    ("declared_no_head_held", "DECLARED: openings naming no branch with a declared review of any branch running or unread (not judged)"),
    ("described_calls", "UPPER BOUND: Agent calls with the word review in their description"),
    ("described_lost", "UPPER BOUND:   launched in the background, never reported or stopped by the end of the record"),
    ("described_running", "UPPER BOUND: openings with such an agent still running"),
    ("described_running_reported", "UPPER BOUND:   it reported later in the record"),
    ("described_running_stopped", "UPPER BOUND:   it was stopped later in the record"),
    ("described_running_lost", "UPPER BOUND:   it never reported and was never stopped by the end of the record"),
    ("described_unread", "UPPER BOUND: openings with such an agent finished and its report not yet shown"),
)


def fail(code, why):
    sys.stderr.write("review-before-pr-count: %s\n" % why)
    sys.exit(code)


def load_reader(hooks):
    path = os.path.join(hooks, "lib", "review-agents.py")
    spec = importlib.util.spec_from_file_location("review_agents", path)
    if spec is None or not os.path.isfile(path):
        fail(2, "%s is missing, so the guard's own reading is not there to count with" % path)
    module = importlib.util.module_from_spec(spec)
    # Loading it would otherwise leave a compiled copy beside it, in a folder this script only reads.
    sys.dont_write_bytecode = True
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
        if len(answer) != 3 or answer[0] not in ("opening", "other", "unparsed") or not answer[1].isdigit():
            fail(2, "the guard's parser stopped answering, so the count was not finished and nothing it printed can be used")
        return answer[0], int(answer[1]), answer[2]

    def close(self):
        self.proc.stdin.close()
        self.proc.wait()


def worst(states):
    for state in ("odd", "running", "unread"):
        if state in states:
            return state
    return "none"


def count_record(path, ra, parser, counts):
    declared = ra.Reader(lambda prompt, description: frozenset(ra.MARK.findall(prompt)), ra.MARK_BYTES, "a record")
    described = ra.Reader(lambda prompt, description: "review" in description.lower(), b'"Agent"', "a record")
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
            if b'"Bash"' not in raw or b"gh" not in raw or b"pr" not in raw:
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
                if kind != "opening":
                    continue
                counts["openings"] += 1
                if creates > 1:
                    counts["openings_many"] += 1
                    continue
                counts["openings_head" if head != "-" else "openings_no_head"] += 1
                for name, reader in (("declared", declared), ("described", described)):
                    followed = reader.reviews
                    if name == "declared" and head != "-":
                        followed = {i: r for i, r in followed.items() if head in r["chosen"]}
                    states = {i: ra.state_of(r) for i, r in followed.items()}
                    what = worst(states.values())
                    if name == "declared" and declared_broken:
                        what = "odd"
                    if name == "declared" and head == "-":
                        if what != "none":
                            counts["declared_no_head_held"] += 1
                        continue
                    if what == "odd":
                        if name == "declared":
                            counts["declared_not_read"] += 1
                    elif what == "running":
                        counts[name + "_running"] += 1
                        waited.append((name, reader, [i for i, s in states.items() if s == "running"]))
                    elif what == "unread":
                        counts[name + "_unread"] += 1
    for name, reader, ids in waited:
        ends = {ra.state_of(reader.reviews[i]) for i in ids}
        if ends & {"running", "unread", "odd"}:
            counts[name + "_running_lost"] += 1
        elif "stopped" in ends:
            counts[name + "_running_stopped"] += 1
        else:
            counts[name + "_running_reported"] += 1
    for name, reader in (("declared", declared), ("described", described)):
        counts[name + "_calls"] += len(reader.reviews)
        counts[name + "_lost"] += sum(1 for r in reader.reviews.values()
                                      if r["launch"] == "background" and ra.state_of(r) in ("running", "unread"))


def count_folder(records, since, ra, parser):
    counts = collections.Counter()
    try:
        projects = sorted(os.listdir(records))
    except OSError:
        fail(2, "the records folder could not be listed")
    for project in projects:
        folder = os.path.join(records, project)
        try:
            names = sorted(n for n in os.listdir(folder) if n.endswith(".jsonl"))
        except OSError:
            continue
        for name in names:
            path = os.path.join(folder, name)
            try:
                if os.path.getmtime(path) < since:
                    continue
            except OSError:
                continue
            count_record(path, ra, parser, counts)
    return counts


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


def _stop(stamp, rid):
    return _line("assistant", stamp, message={"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_stop" + rid, "name": "TaskStop", "input": {"task_id": "ag-" + rid}}]})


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
        _bash(8, "ls /Users/wright/projects && git log --grep create"),
        _open(9, "feat/b"),
    ],
    # A declared review that never reports, one that is stopped, an agent only described as a
    # review that never reports, an opening naming no branch, and two openings in one command.
    "b.jsonl": [
        _agent(1, "toolu_P2", "Check of c", "REVIEWS BRANCH: feat/c"),
        _launched(2, "toolu_P2"),
        _open(3, "feat/c"),
        _agent(4, "toolu_P3", "Check of d", "REVIEWS BRANCH: feat/d"),
        _launched(5, "toolu_P3"),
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
}

PLANTED_COUNTS = {
    "records": 3, "records_unreadable": 0, "asked": 11,
    "openings": 10, "openings_head": 8, "openings_no_head": 1, "openings_many": 1, "unparsed": 0,
    "declared_calls": 3, "declared_lost": 1,
    "declared_running": 3, "declared_running_reported": 1, "declared_running_stopped": 1, "declared_running_lost": 1,
    "declared_unread": 1, "declared_not_read": 1, "declared_no_head_held": 1,
    "described_calls": 1, "described_lost": 1,
    "described_running": 1, "described_running_reported": 0, "described_running_stopped": 0, "described_running_lost": 1,
    "described_unread": 0,
}


def planted_rows(ra, parser):
    """The planted records through the same counting. Returns the labels that came out wrong."""
    with tempfile.TemporaryDirectory(prefix="review-before-pr-count.") as root:
        os.mkdir(os.path.join(root, "planted"))
        for name, lines in PLANTED.items():
            with open(os.path.join(root, "planted", name), "w", encoding="utf-8") as out:
                out.write("\n".join(lines) + "\n")
        counts = count_folder(root, 0, ra, parser)
    return ["%s: planted %d, counted %d" % (label, PLANTED_COUNTS[key], counts[key])
            for key, label in LABELS if counts[key] != PLANTED_COUNTS[key]]


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(add_help=True, description="Counts only. See the header of this file.")
    ap.add_argument("--days", type=int, default=14)
    ap.add_argument("--records", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--hooks", default=os.path.join(os.path.dirname(here), "payload", "hooks"))
    ap.add_argument("--planted-only", action="store_true")
    args = ap.parse_args()
    if args.days < 1:
        fail(2, "--days takes a whole number of days, 1 or more")
    ra = load_reader(args.hooks)
    parser = Parser(args.hooks)
    wrong = planted_rows(ra, parser)
    if wrong:
        parser.close()
        sys.stdout.write("PLANTED ROWS WRONG, so no record was read:\n")
        for line in wrong:
            sys.stdout.write("  " + line.strip() + "\n")
        sys.exit(3)
    sys.stdout.write("planted rows: all %d counts came out as planted\n" % len(LABELS))
    if args.planted_only:
        parser.close()
        return
    counts = count_folder(args.records, time.time() - args.days * 86400, ra, parser)
    parser.close()
    sys.stdout.write("records changed in the last %d days\n" % args.days)
    for key, label in LABELS:
        sys.stdout.write("%7d  %s\n" % (counts[key], label))
    sys.stdout.write("NOT COUNTED: the lessons review's state at a past opening, which no record holds (see this file's header)\n")


if __name__ == "__main__":
    main()
