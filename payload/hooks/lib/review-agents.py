#!/usr/bin/env python3
"""The review agents a session declared for a branch, and whether each has reported.

    review-agents.py judge --branch <branch> [--transcript <path>]

review-before-pr-gate.sh asks this before a pull request opens. With no --transcript the hook
payload is read from stdin: its transcript_path is the record read, and the record must hold the
call being judged (the payload's tool_use_id), or it is not the record of the session making the
call. A subagent's call is in the agent's own record, beside the session's
(<record minus .jsonl>/subagents/[<group>/]agent-<agent_id>.jsonl), and is looked for there. A call
not found is waited for a moment, since nothing here says the record is written before a hook
runs: REVIEW_BEFORE_PR_RECORD_SLEEP names a program run in place of each wait.

A review agent is an Agent call in the session's own transcript whose brief carries, on a line of
its own, `REVIEWS BRANCH: <branch>`. Nothing else in an Agent call says which branch it reviews,
so the orchestrate skill puts that line in every reviewer's brief. An agent whose brief has no
such line is not seen here.

How a brief's lines are read:
  A line that BEGINS with the label is an attempt at the line. It is written by a model, so it is
    read past the marks one puts around it: letter case, backticks, quotes, bold marks, a list,
    quote or heading mark in front, a full stop after the branch, `origin/` or `refs/heads/` in
    front of it, and a near form of the label's first word (REVIEW BRANCH, REVIEWING BRANCH,
    REVIEWS_BRANCH), which at a line's start is plainly the label.
  An attempt that names one branch declares a review of it. One that names none or more than one
    (words after the branch, a placeholder in angle brackets, no colon) cannot be read as a review
    of any branch or of none, so while that agent has not reported the record is unreadable,
    whatever branch is asked about.
  The words anywhere else in a line are prose about the line, or ordinary English, and are not
    read. One exception, which can only ever hold one branch: REVIEWS BRANCH in capitals, a colon
    and a name, inside a sentence, is read as a review of that name. It never makes a brief
    unreadable.

What each followed call is read as, from the shapes Claude Code writes:
  a result marked is_error                         never launched, ignored
  a result with status completed, not async        ran in the foreground, its result returned
  async, its task notification shown to the session   reported, whatever status it ended with
  a TaskStop naming its agent id, answered as done   stopped before it reported
  the same, answered that no task by that id is there or running   gone: over, or lost to this session
  a result in any other shape                      unreadable, until its report is shown
  async, the notification queued and not shown     finished, report unread
  no result for the call yet, or async and none of those   running

A stop is read from TaskStop's ANSWER, never from the call alone: a TaskStop not yet answered, or
answered with any other error (a hook refused it), stopped nothing and ends nothing. TaskStop takes
a task's id (its own schema, and measured on 2026-12-04: naming a running task's own tool use id
was answered "No task found with ID"), so a call the record holds no agent id for, one with no
result line or a launch in an unknown shape that names none, is ended by no TaskStop. It ends
when its result or its report is written, and each refusal for one says so.

A notification counts as shown on a line of type attachment or user, and as queued on a
queue-operation line whose operation is enqueue.

stdout, one line per declared review that is not settled, tab separated:
  running   <description> <agent id> <started, ET> <the Agent call's id> <what ends the wait>
  unread    <description> <agent id> <finished, ET> <the Agent call's id> <what ends the wait>
  stopped   <description> <agent id> <started, ET> <the Agent call's id> -     (said, never held)
  gone      <description> <agent id> <started, ET> <the Agent call's id> -     (said, never held)
A field with nothing to say (an agent with no id yet, a time that was not recorded) holds a dash.
Exit 0: nothing holds. Exit 3: at least one running or unread line. Exit 4: the record could not
be read, with the reason alone on stdout. Exit 2: wrong arguments.
"""
import argparse
import datetime
import glob
import json
import os
import re
import subprocess
import sys
import time

HELD, UNREADABLE = 3, 4
# The label's two words in any form a line may begin with, asked of a transcript line as it is on
# disk, lowered, where a tab is written \t: only spaces, tabs or emphasis marks between them.
WORDS_RAW = re.compile(rb"review(?:s|ing)?(?:[ *_`]|\\t)*branch")
MARKS = re.compile("[`*\"'‘’“”]")
FRONT = re.compile(r"^(?:[>\-+•#][ \t]*|\d+[.)][ \t]+)+")
# A line that begins with the label, read after MARKS and FRONT are taken off: an attempt at the
# line. LABEL is the attempt that reads, with what it names.
ATTEMPT = re.compile(r"(?i)^(?:reviews?|reviewing)[ \t_]+branch(?=[ \t_:]|$)")
LABEL = re.compile(r"(?i)^(?:reviews?|reviewing)[ \t_]+branch[ \t_]*:(?:[ \t]|__(?=[ \t]))*(\S+)$")
# The label in capitals, a colon and a word, anywhere in a line that does not begin with the label.
INSIDE = re.compile(r"(?<![A-Za-z0-9])REVIEWS[ \t_]+BRANCH[ \t_]*:[ \t_]*(\S+)")
# What a branch's name cannot hold, with < and >, which a brief quoting the line's pattern does.
NOT_A_BRANCH = re.compile(r"[\s<>~^:?*\[\\]")
REMOTE_FRONTS = ("refs/heads/", "refs/remotes/origin/", "remotes/origin/", "origin/")
# How long a call not yet in the record is waited for, in seconds, a wait at a time.
WAITS = (0.1, 0.2, 0.4, 0.8)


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


def said(block):
    """The text of a tool's answer, which is one string or a list of text parts."""
    content = block.get("content")
    if isinstance(content, list):
        return " ".join(str(part.get("text") or "") for part in content if isinstance(part, dict))
    return content if isinstance(content, str) else ""


def not_there(text, task):
    """Does TaskStop's error say no task by this id is there, or that it is not running? The two
    answers Claude Code gives for an id that is over or unknown to the session (measured over 42
    error answers on 2026-12-04; the others were hook refusals, which say neither)."""
    name = re.escape(task)
    return re.search(r"No task found with ID: %s(?![A-Za-z0-9_-])|Task %s is not running" % (name, name), text) is not None


def declared(prompt):
    """What a brief says of the branch it reviews: (names, unclear).

    names is every way each branch it declares may be spelled, lower case: a name is kept as
    written and with each mark it may carry taken off, because reading a brief as a review of one
    name too many only holds, and one too few passes in silence. unclear counts the lines that
    begin with the label and name no one branch. The words elsewhere in a line make nothing
    unclear: there only the label in capitals, a colon and a name is read, as that name.
    """
    names, unclear = set(), 0

    def keep(value):
        for name in {value, value.strip("_")}:
            name = name.lower()
            names.add(name)
            for front in REMOTE_FRONTS:
                if name.startswith(front) and len(name) > len(front):
                    names.add(name[len(front):])

    for line in prompt.splitlines():
        if "branch" not in line.lower():
            continue
        text = FRONT.sub("", MARKS.sub("", line).strip()).strip().strip("_").strip()
        if ATTEMPT.match(text):
            found = LABEL.match(text)
            value = found.group(1).rstrip(".") if found else ""
            if not value.strip("_") or NOT_A_BRANCH.search(value):
                unclear += 1
            else:
                keep(value)
            continue
        for found in INSIDE.finditer(text):
            value = found.group(1).lstrip("(").rstrip(".,;:!)]")
            if value.strip("_") and not NOT_A_BRANCH.search(value):
                keep(value)
    return frozenset(names), unclear


def declares(raw):
    """Could this transcript line hold a brief with the label? Asked of every line, so cheaply."""
    low = raw.lower()
    return b"branch" in low and WORDS_RAW.search(low) is not None


def follows(prompt, branch):
    """How a brief bears on a branch: declared for it, unclear, or nothing (not followed)."""
    names, unclear = declared(prompt)
    if branch.lower() in names:
        return "declared"
    return "unclear" if unclear else None


class Unreadable(Exception):
    """A line that could hide a followed call cannot be read. Its text is the reason."""


class Reader:
    """Fed a transcript's lines in order, holds what each followed Agent call has come to so far.

    chooses(prompt, description) says whether an Agent call is one to follow, and what it answers
    is kept as the call's "chosen". hint(raw) says whether a line could make such a call. The
    guard follows the calls declared for one branch (read_reviews); tools/review-before-pr-count.py
    feeds past records through the same reading to count what the guard would have read.
    """

    def __init__(self, chooses, hint, label):
        self.chooses, self.hint, self.label = chooses, hint, label
        self.reviews = {}
        # TaskStop calls not yet answered that name a followed agent: call id -> (agent id, reviews).
        self.stops = {}

    def feed(self, number, raw):
        reviews = self.reviews
        declares_one = self.hint(raw)
        ids = [i for i in reviews if i.encode() in raw]
        stops = bool(reviews) and b'"TaskStop"' in raw
        answers = bool(self.stops) and any(i.encode() in raw for i in self.stops)
        if not (declares_one or ids or stops or answers):
            return
        text = raw.decode("utf-8", "replace")
        try:
            entry = json.loads(text)
        except ValueError:
            entry = None
        if not isinstance(entry, dict):
            # A line that may declare a review and cannot be parsed could hide one.
            if declares_one:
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
                elif block.get("name") == "TaskStop" and isinstance(block.get("id"), str):
                    task = given.get("task_id") or given.get("shell_id")
                    named = [review for review in reviews.values() if review["agent"] and review["agent"] == task]
                    if named:
                        self.stops[block["id"]] = (task, named)
        elif kind == "user":
            for block in blocks(entry):
                if block.get("type") != "tool_result":
                    continue
                if block.get("tool_use_id") in self.stops:
                    task, named = self.stops.pop(block["tool_use_id"])
                    if not block.get("is_error"):
                        end = "stopped"
                    else:
                        end = "gone" if not_there(said(block), task) else None
                    for review in named:
                        review["stopped"] = review["stopped"] or end
                    continue
                review = reviews.get(block.get("tool_use_id"))
                if review is None or review["launch"] != "asked":
                    continue
                result = entry.get("toolUseResult")
                agent = result.get("agentId") if isinstance(result, dict) and isinstance(result.get("agentId"), str) else ""
                if block.get("is_error"):
                    review["launch"] = "error"
                elif isinstance(result, dict) and (result.get("isAsync") is True or result.get("status") == "async_launched"):
                    review["launch"] = "background"
                    review["agent"] = agent
                elif isinstance(result, dict) and result.get("status") == "completed":
                    review["launch"] = "foreground"
                else:
                    # Its agent's id is kept where the shape names one, so a real stop can end it.
                    review["launch"] = "odd"
                    review["agent"] = agent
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
    foreground, or reported), stopped (which a TaskStop answered as stopped or as gone: the
    call's "stopped" says which), odd, unread or running. Only unread and running hold."""
    launch = review["launch"]
    if launch in ("error", "foreground") or review["shown"]:
        return "settled"
    if review["stopped"]:
        return "stopped"
    if launch == "odd":
        return "odd"
    if launch == "background" and review["queued"]:
        return "unread"
    return "running"


def wait_once(seconds):
    """One wait for the record to be written, or the program standing in for it."""
    program = os.environ.get("REVIEW_BEFORE_PR_RECORD_SLEEP")
    if program:
        subprocess.call([program, str(seconds)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        time.sleep(seconds)


def agent_records(path, agent):
    """Where a subagent's own calls are written, beside the record of the session that sent it."""
    folder = os.path.join(path[:-len(".jsonl")] if path.endswith(".jsonl") else path, "subagents")
    name = "agent-%s.jsonl" % agent
    return [os.path.join(folder, name)] + sorted(glob.glob(os.path.join(glob.escape(folder), "*", name)))


def holds(paths, needle):
    for path in paths:
        try:
            with open(path, "rb") as handle:
                for raw in handle:
                    if needle in raw:
                        return True
        except OSError:
            continue
    return False


def read_reviews(path, branch, call=None, agent=None):
    """Every Agent call followed for the branch, in the order made: id -> what the transcript holds.

    With call, the id of the call being judged, the record must hold it: in the transcript itself,
    or for a subagent (agent) in that agent's own record. Lines written while it is waited for are
    read like the rest, since an Agent call made just before it is written just before it.
    """
    reader = Reader(lambda prompt, description: follows(prompt, branch), declares, path)
    needle = call.encode() if call else None
    own = agent_records(path, agent) if agent else None
    seen = needle is None
    offset, number = 0, 0
    turns = (0,) + (WAITS if needle else ())
    for turn, wait in enumerate(turns):
        if wait:
            wait_once(wait)
        try:
            handle = open(path, "rb")
        except OSError as err:
            unreadable("the session's transcript %s could not be opened (%s)" % (path, err.strerror or type(err).__name__))
        with handle:
            handle.seek(offset)
            for raw in handle:
                # A last line still being written is left for the next turn, and read as it stands
                # on the last one.
                if not raw.endswith(b"\n") and turn < len(turns) - 1:
                    break
                offset += len(raw)
                number += 1
                if needle is not None and own is None and needle in raw:
                    seen = True
                try:
                    reader.feed(number, raw)
                except Unreadable as err:
                    unreadable(str(err))
        if own is not None:
            seen = holds(own, needle)
        if seen:
            break
    if not seen and own is not None:
        unreadable("the record of the agent %s, looked for at %s, does not hold this call (%s), so the session's transcript %s could not be tied to the session making it. If the call was only not written there yet, run this gh pr create again"
                   % (agent, own[0], call, path))
    if not seen:
        unreadable("the session's transcript %s does not hold this call (%s), so it is not the record of the session making it, or the call is not written there yet. If it was only not written yet, run this gh pr create again"
                   % (path, call))
    return reader.reviews


def judge(path, branch, call=None, agent=None):
    held = False
    lines = []
    for call_id, review in read_reviews(path, branch, call, agent).items():
        state = state_of(review)
        if state == "settled":
            continue
        if review["agent"]:
            way_out = ("If it will never report, stop it with TaskStop naming %s, then run this gh pr create again: a stop is read from TaskStop's answer, which must say it stopped the agent or that no task by that id is running in this session"
                       % review["agent"])
        else:
            way_out = ("Nothing this session can call ends this wait: TaskStop takes a task's id, never a call's, and the record holds no agent id for this call (%s). It ends when the call's result or the agent's report is written to this session's record. If neither ever will be (the session was restarted under the call), this session cannot open the pull request: report that to Dan, who can open it from a new session, whose record does not hold the call"
                       % call_id)
        if state != "stopped" and review["chosen"] == "unclear":
            unreadable("the brief of the agent \"%s\" has a line that begins with the words REVIEWS BRANCH, or a near spelling of them, and does not read as REVIEWS BRANCH: <branch>, naming one branch with nothing after it, so whether it reviews %s cannot be told, and it has not reported. Wait for its report, then run this gh pr create again. %s"
                       % (review["description"], branch, way_out))
        if state == "odd":
            unreadable("the launch of the review agent \"%s\" is recorded in the session's transcript %s in a shape this gate does not know, so whether it is still running cannot be told. Wait for its report, then run this gh pr create again. %s"
                       % (review["description"], path, way_out))
        when = review["queued"] if state == "unread" else review["started"]
        held = held or state != "stopped"
        word = review["stopped"] if state == "stopped" else state
        # A shell reader splitting on tabs loses an empty field, so each one holds a dash instead.
        lines.append("\t".join(field or "-" for field in (word, review["description"], review["agent"], eastern(when), call_id,
                                                          "" if state == "stopped" else way_out)))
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
    if args.transcript:
        judge(args.transcript, args.branch)
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except ValueError:
        payload = None
    payload = payload if isinstance(payload, dict) else {}
    path = payload.get("transcript_path")
    if not isinstance(path, str) or not path:
        unreadable("the hook payload names no transcript, so the review agents this session declared could not be read")
    call = payload.get("tool_use_id")
    if not isinstance(call, str) or not call:
        unreadable("the hook payload carries no tool_use_id, so the session's transcript %s could not be tied to the call being judged" % path)
    agent = None
    if "agent_id" in payload:
        agent = payload.get("agent_id")
        # It becomes part of a path, so it must be a plain name.
        if not isinstance(agent, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", agent):
            unreadable("the hook payload's agent_id is not a plain name, so the record of the agent making this call could not be found")
    judge(path, args.branch, call, agent)


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    main()
