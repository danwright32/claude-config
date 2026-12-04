#!/usr/bin/env python3
"""The review agents a session declared for a branch, and whether each has reported.

    review-agents.py judge --branch <branch> [--transcript <path>]

review-before-pr-gate.sh asks this before a pull request opens. With no --transcript the hook
payload is read from stdin and its transcript_path is used.

A review agent is an Agent call in the session's own transcript whose brief carries, on a line of
its own, `REVIEWS BRANCH: <branch>`. Nothing else in an Agent call says which branch it reviews,
so the orchestrate skill puts that line in every reviewer's brief. An agent whose brief lacks it is
not seen here.

What each declared review is read as, from the shapes Claude Code writes:
  no result for the call yet                       running
  a result marked is_error                         never launched, ignored
  a result with status completed, not async        ran in the foreground, its result returned
  async, its task notification shown to the session   reported, whatever status it ended with
  async, the notification queued and not shown     finished, report unread
  async, a TaskStop naming its agent id            stopped before it reported
  async, none of those                             running
  a result in any other shape                      unreadable

A notification counts as shown on a line of type attachment or user, and as queued on a
queue-operation line whose operation is enqueue.

stdout, one line per declared review that is not settled, tab separated:
  running   <description> <agent id> <started, ET>
  unread    <description> <agent id> <finished, ET>
  stopped   <description> <agent id> <started, ET>      (said, never held)
A field with nothing to say (an agent with no id yet, a time that was not recorded) holds a dash.
Exit 0: nothing holds. Exit 3: at least one running or unread line. Exit 4: the record could not
be read, with the reason alone on stdout. Exit 2: wrong arguments.
"""
import argparse
import datetime
import json
import re
import sys

MARK = re.compile(r"(?m)^[ \t]*REVIEWS BRANCH:[ \t]*`?([^\s`]+)`?[ \t]*$")
MARK_BYTES = b"REVIEWS BRANCH:"
HELD, UNREADABLE = 3, 4


def unreadable(why):
    sys.stdout.write(why + "\n")
    sys.exit(UNREADABLE)


def eastern(stamp):
    """A transcript timestamp as a time of day in US Eastern, or nothing when it cannot be read."""
    try:
        from zoneinfo import ZoneInfo
        when = datetime.datetime.fromisoformat(str(stamp).replace("Z", "+00:00"))
        if when.tzinfo is None:
            when = when.replace(tzinfo=datetime.timezone.utc)
        return when.astimezone(ZoneInfo("America/New_York")).strftime("%-I:%M %p ET")
    except Exception:
        return ""


def one_line(text):
    return " ".join(str(text or "").split())[:120]


def blocks(entry):
    message = entry.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


class Unreadable(Exception):
    """A line that could hide a followed call cannot be read. Its text is the reason."""


class Reader:
    """Fed a transcript's lines in order, holds what each followed Agent call has come to so far.

    chooses(prompt, description) says whether an Agent call is one to follow, and what it answers
    is kept as the call's "chosen". hint is a byte string every line making such a call holds. The
    guard follows the calls declared for one branch (read_reviews); tools/review-before-pr-count.py
    feeds past records through the same reading to count what the guard would have read.
    """

    def __init__(self, chooses, hint, label):
        self.chooses, self.hint, self.label = chooses, hint, label
        self.reviews = {}

    def feed(self, number, raw):
        reviews = self.reviews
        declares = self.hint in raw
        ids = [i for i in reviews if i.encode() in raw]
        stops = bool(reviews) and b'"TaskStop"' in raw
        if not (declares or ids or stops):
            return
        text = raw.decode("utf-8", "replace")
        try:
            entry = json.loads(text)
        except ValueError:
            entry = None
        if not isinstance(entry, dict):
            # A line that may declare a review and cannot be parsed could hide one.
            if declares:
                raise Unreadable("the session's transcript %s has a line naming a review that is not JSON (line %d)" % (self.label, number))
            return
        kind = entry.get("type")
        if kind == "assistant":
            for block in blocks(entry):
                if block.get("type") != "tool_use":
                    continue
                given = block.get("input") if isinstance(block.get("input"), dict) else {}
                if block.get("name") == "Agent" and isinstance(block.get("id"), str):
                    prompt = given.get("prompt")
                    chosen = self.chooses(prompt, one_line(given.get("description"))) if isinstance(prompt, str) else None
                    if chosen:
                        reviews[block["id"]] = {"description": one_line(given.get("description")) or "(no description)",
                                                "started": entry.get("timestamp"), "launch": "asked", "chosen": chosen,
                                                "agent": "", "queued": None, "shown": False, "stopped": False}
                elif block.get("name") == "TaskStop":
                    for review in reviews.values():
                        if review["agent"] and given.get("task_id") == review["agent"]:
                            review["stopped"] = True
        elif kind == "user":
            for block in blocks(entry):
                review = reviews.get(block.get("tool_use_id")) if block.get("type") == "tool_result" else None
                if review is None or review["launch"] != "asked":
                    continue
                result = entry.get("toolUseResult")
                if block.get("is_error"):
                    review["launch"] = "error"
                elif isinstance(result, dict) and (result.get("isAsync") is True or result.get("status") == "async_launched"):
                    review["launch"] = "background"
                    review["agent"] = result.get("agentId") if isinstance(result.get("agentId"), str) else ""
                elif isinstance(result, dict) and result.get("status") == "completed":
                    review["launch"] = "foreground"
                else:
                    review["launch"] = "odd"
        if "task-notification" in text:
            for i in ids:
                if "<tool-use-id>%s</tool-use-id>" % i not in text:
                    continue
                if kind in ("attachment", "user"):
                    reviews[i]["shown"] = True
                elif kind == "queue-operation" and entry.get("operation") == "enqueue":
                    reviews[i]["queued"] = entry.get("timestamp")


def state_of(review):
    """What a followed call is, as the table above reads it: settled (never launched, ran in the
    foreground, or reported), odd, stopped, unread or running. Only unread and running hold."""
    launch = review["launch"]
    if launch in ("error", "foreground") or review["shown"]:
        return "settled"
    if launch == "odd":
        return "odd"
    if launch == "background" and review["stopped"]:
        return "stopped"
    if launch == "background" and review["queued"]:
        return "unread"
    return "running"


def read_reviews(path, branch):
    """Every Agent call declared for the branch, in the order made: id -> what the transcript holds."""
    reader = Reader(lambda prompt, description: branch in MARK.findall(prompt), MARK_BYTES, path)
    try:
        handle = open(path, "rb")
    except OSError as err:
        unreadable("the session's transcript %s could not be opened (%s)" % (path, err.strerror or type(err).__name__))
    with handle:
        for number, raw in enumerate(handle, 1):
            try:
                reader.feed(number, raw)
            except Unreadable as err:
                unreadable(str(err))
    return reader.reviews


def judge(path, branch):
    held = False
    lines = []
    for review in read_reviews(path, branch).values():
        state = state_of(review)
        if state == "settled":
            continue
        if state == "odd":
            unreadable("the launch of the review agent \"%s\" is recorded in the session's transcript %s in a shape this gate does not know, so whether it is still running cannot be told"
                       % (review["description"], path))
        when = review["queued"] if state == "unread" else review["started"]
        held = held or state != "stopped"
        # A shell reader splitting on tabs loses an empty field, so each one holds a dash instead.
        lines.append("\t".join(field or "-" for field in (state, review["description"], review["agent"], eastern(when))))
    if lines:
        sys.stdout.write("\n".join(lines) + "\n")
    sys.exit(HELD if held else 0)


def main():
    parser = argparse.ArgumentParser(prog="review-agents.py")
    sub = parser.add_subparsers(dest="verb", required=True)
    j = sub.add_parser("judge")
    j.add_argument("--branch", required=True)
    j.add_argument("--transcript")
    args = parser.parse_args()
    path = args.transcript
    if not path:
        try:
            payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
        except ValueError:
            payload = None
        path = payload.get("transcript_path") if isinstance(payload, dict) else None
        if not isinstance(path, str) or not path:
            unreadable("the hook payload names no transcript, so the review agents this session declared could not be read")
    judge(path, args.branch)


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    main()
