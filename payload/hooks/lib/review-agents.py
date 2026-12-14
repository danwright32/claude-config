#!/usr/bin/env python3
"""The review agents a session declared for a branch, and whether each has reported.

    review-agents.py judge --branch <branch> [--transcript <path>] [--within <seconds>]
    review-agents.py nudge --repo <owner/name>     (review-after-pr-nudge.sh; see nudge())

review-before-pr-gate.sh asks this before a pull request opens. With no --transcript the hook
payload is read from stdin: its transcript_path is the record read, and lib/session_record.py says
whether that file is the record of the session the payload names (its name is the session's id,
and a line of it carries that id). The call being judged is NOT required to be in the record:
Claude Code can write it there after this hook has ended (claude-config#4585). It is waited for,
a bounded time, only so that a review agent started in the same message is read too, and where it
does not come the reviews are judged from the record as it stands and a line says so (the word
behind, below, or stalled where the record has stopped). REVIEW_BEFORE_PR_RECORD_SLEEP names a
program run in place of each wait, and REVIEW_BEFORE_PR_NOW a moment, in seconds since 1970, taken
in place of the clock's when a record's age is judged.

--within is what the gate has left of the time it gives its waits (lib/gate-budget.sh), counted
from the moment the reading of the record begins: the waits for the call are cut to it. The gate
works its number out before this program starts, so the time python takes to start is in neither
count, and the gate's own stop is what bounds that. A record that did not hold the call when a
wait was cut is not judged as one that is behind, which passes: it is said as not read (exit 4),
with how long was waited, because the call was not given the time it is given to arrive.

A review agent is an Agent call in the session's own transcript whose brief carries, on a line of
its own, `REVIEWS BRANCH: <branch>`. Nothing else in an Agent call says which branch it reviews,
so the orchestrate skill puts that line in every reviewer's brief. An agent whose brief has no
such line is not seen here.

How a brief's lines are read:
  A line that BEGINS with the label is an attempt at the line where a colon follows the label or
    the label is written in capitals. It is written by a model, so it is read past the marks one
    puts around it: letter case (with a colon), backticks, quotes, bold marks, a list, quote or
    heading mark in front, a full stop after the branch, `origin/` or `refs/heads/` in front of
    it, and a near form of the label's first word (REVIEW BRANCH, REVIEWING BRANCH,
    REVIEWS_BRANCH). A name that carries a mark (an opening bracket before it, round or square;
    a comma, semicolon, colon, exclamation mark or closing bracket after it) is read as written
    and also with the mark taken off, and with only the marks after it that are not brackets
    taken off (fix/x(y); is also fix/x(y)), since one name too many only holds. The reading with the
    marks off says whether the line names one branch. Behind a bracket in front, a bracket or a
    comma still inside it is a link or a list, and the word branch (or branch-name) inside
    brackets is the line left unfilled, a model having changed the brackets of <branch> and kept
    the word. With no bracket in front, a comma or a bracket inside may be part of a branch's own
    name (git takes feat/a,b, fix/x(y) and rel]1 as names) or stand between names, and the line
    cannot say which. So it is read as a review of every name that stands whole in it, from its
    start or just after such a mark to its end or just before one: the whole value, and each
    name of feat/x,feat/y. Each of those names is read as a single name is, as written and with
    the marks after it taken off, so feat/x!,feat/y; is a review of feat/x and of feat/y. A colon
    is the one such mark that stays inside the value when it comes before a comma or a bracket
    (feat/x:,feat/y, see:(above)), and git refuses a colon in a name, so that line names no one
    branch and is unclear for every branch. Otherwise it is unclear for no other
    branch. A value with more than 8 such marks
    is not read that way, and names no one branch.
  An attempt that names one branch declares a review of it. One that names none or more than one
    (words after the branch, a placeholder in angle brackets or the word branch in round or
    square ones, a link or two names joined by a comma behind a bracket, capitals and no colon)
    cannot be read as a review of any branch or of none, so while that agent has not reported the
    record is unreadable, whatever branch is asked about.
  The words anywhere else in a line are prose about the line, or ordinary English, and are not
    read, and neither are they at a line's start with no colon after them and not in capitals
    ("Review branch feat/x against main and report." is a sentence). One exception, which holds no branch but the ones it names: REVIEWS BRANCH in capitals, a colon
    and a name, inside a sentence, is read as a review of that name, and of every name that
    stands whole in it where it holds a comma or a bracket, each read the same way. It never
    makes a brief unreadable.

What each followed call is read as, from the shapes Claude Code writes:
  a result marked is_error                         never launched, ignored
  a result with status completed, not async        ran in the foreground, its result returned
  async, its task notification shown to the session   reported, unless the notice says the run was stopped
  the notification queued and not shown            finished, report unread, whatever a TaskStop answered
  a notification whose status is killed or stopped   the notice of a run that was stopped: no report
  a TaskStop naming its agent id, answered as done   stopped before it reported
  the same, answered that no task by that id is there or running   gone: over, or lost to this session
  a result in any other shape                      unreadable, until its report is queued or shown,
                                                   or a stop's notice carrying the call's id is shown
  no result for the call yet, or async and none of those   running

A report queued and not shown is asked before a stop. Claude Code answers a TaskStop of a finished
agent with "is not running (status: completed)", so a stop that outranked the queue would open the
pull request with the report unread. The stop is the way out for an agent still running, and the
refusal for an unread report names none.

The notice a stop itself leaves is told from a report by its status, never by its place. A stop
answered as stopped has a notice of its own queued when the answer is written, its status killed,
carrying the call's id or naming the agent of a run a send had started, and possibly written
before the TaskStop call itself. A notice whose status is stopped is the same for a run ended by
something other than TaskStop. Neither is a report: queued it is nothing to read, so a stop
answered as stopped ends the run with its own notice still queued, and shown it ends the run it is
for, as stopped. A report (any other status) is still asked before the stop.
Which run a shown notice is for: one that carries the call's id is the first run's. One that names
the agent only is for the run going when it was QUEUED, since a message answered between its
queue line and its showing starts another run, which that notice says nothing of. So each is
counted at its queue line, against the first run where no counted run was open (one a send
started, or one whose report was queued with no message behind it) and against the counted runs
otherwise, and paid where it is shown: the first run's ends that run only where it is
still read as running, and takes nothing off the counted runs. Where both are owed the
first run's is paid first, since the two cannot be told apart and that reading ends no run that
may be going. One shown that the record never held queued, with a counted run open, could
be either's, so it ends nothing: the agent holds, as resumed or as unread, until that run's
report is shown or a TaskStop is answered.
  a SendMessage answered as having resumed it, or sent to its agent id after it had finished
                                                   resumed: running again, until that run reports

A reviewer that has finished is set running again by a message sent to it (SendMessage, whose
`to` takes the agent's id or the name its Agent call gave, and sessions name it by its id). Which
agent a send set running is read from its answer, whatever its `to` held. A send starts a new run
where it was answered without an error and either the answer names the agent as resumed
(resumedAgentId or revivedAgentId) or its `to` is the agent's id and the record says the agent's
last run had ended (its report shown or queued, it ran in the foreground, or a TaskStop ended it).
A send to an agent still running starts nothing (its answer carries neither field), and neither
does one not yet answered or answered with an error. The report of such a run is a task
notification that names the agent's id as its task id and does not carry the Agent call's id,
each shown after a queue line of its own, so runs are counted: each one shown ends one run, and a reviewer resumed
twice before the first of those reports was shown is held until the second. A stop is read as of
when it was answered: it ends the run going then, and a send answered after it starts another.
Once the report of such a run is shown and none is left open, the call is settled, whatever its
first run came to: a reviewer stopped and then asked again has reported. Its first report queued
and not shown still holds.

A notice shown for the agent (its id as the task id) that does not carry the call's id, while its
first run is read as running and no send has started a run, says that run is over: it is read as
stopped before it reported, though no TaskStop in the record ended it.

A report queued that names the agent and not the call, with no counted run open and the
call's first run over (settled, stopped, its own report still queued, or a stop's notice for it
queued and not yet shown, which says the run is over before the notice is shown), is the report
of a run this record did not see start. It is counted as a run of its own with its report
waiting, so the call holds as unread until that report is shown. So is one queued while every
counted run already has a report waiting, where its notice's text is not that of a report still
waiting: it is another run's, so the showing of one report leaves the other unread. One whose text
is that of a report still waiting is that report queued again, and its one showing ends it. The
text is each block's own, as this reader reads it. The notice of a stop never ends a run whose
report is queued and not shown.

A stop is read from TaskStop's ANSWER, never from the call alone: a TaskStop not yet answered, or
answered with any other error (a hook refused it), stopped nothing and ends nothing. TaskStop takes
a task's id (its own schema; naming a running task's tool use id is answered "No task found with
ID"), so a call the record holds no agent id for, one with no
result line or a launch in an unknown shape that names none, is ended by no TaskStop. It ends
when its result or its report is written, and each refusal for one says so. It ends too when the
notice of a stop that carries the call's id is shown, which says that call's run was stopped.

A notification counts as shown on a line of type attachment or user, and as queued on a
queue-operation line whose operation is enqueue. Whom it is for is read from the block's OWN ids,
on both kinds of line: the task id that follows the block's opening tag, at once or after tags of
the block's own (any tag but a summary or a result), and the tool use id before its summary or
result. One notice can be for several tasks, and names each as a task id of its own, one after
another: it is each one's notice. A call's id or an agent's task id tag anywhere else in the line
(in the summary or result of another task's notice, in a block quoted whole inside one where the
tags pair, or outside every block) is a mention: it
is a notice for nobody, and its line's status says nothing of that agent. A line that holds two
blocks is read block by block, each for its own agents with its own status. Two shapes are not
read right, and neither was met in the records: a block quoted in a report after a lone opening
or closing tag, where the tags do not pair, is read as a notice of its own; and a block with no
summary or result reads a call's id written after its status as its own.

stdout, one line per declared review that is not settled, tab separated:
  running   <description> <agent id> <started, ET> <the Agent call's id> <what ends the wait>
  resumed   <description> <agent id> <sent the message, ET> <the Agent call's id> <what ends the wait>
  unread    <description> <agent id> <finished, ET> <the Agent call's id> <what ends the wait>
  stopped   <description> <agent id> <started, ET> <the Agent call's id> -     (said, never held)
  gone      <description> <agent id> <started, ET> <the Agent call's id> -     (said, never held)
Where the record did not hold the call being judged when the waits for it ran out, one more line
says so, and holds nothing. It is one of two. As the last line:
  behind    - - - <the id of the call being judged> -                          (said, never held)
Or, as the first line, where the shared reader takes the record for one Claude Code has stopped
writing calls to (the session's own call only, never a subagent's; claude-config#4653):
  stalled   - - <its newest line of the conversation, ET> <the id of the call being judged> <how long ago that was>
While a record reads that way no report, stop or later call is read from it, so each running,
resumed or unread line after a stalled line says that nothing this session calls ends the wait.
A field with nothing to say (an agent with no id yet, a time that was not recorded) holds a dash.
The last field of a stopped or gone line is the word again where the run that ended was one a send
had started.
Exit 0: nothing holds. Exit 3: at least one running, resumed or unread line. Exit 4: the record could not
be read, with the reason alone on stdout. Exit 2: wrong arguments.
"""
import argparse
import datetime
import json
import math
import os
import re
import subprocess
import sys
import time

sys.dont_write_bytecode = True  # no cache folder is left beside the hooks
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import session_record as lib  # noqa: E402  (which file is the session's record, beside this file)

HELD, UNREADABLE = 3, 4
# The label's two words in any form a line may begin with, asked of a transcript line as it is on
# disk, lowered, where a tab is written \t: only spaces, tabs or emphasis marks between them.
WORDS_RAW = re.compile(rb"review(?:s|ing)?(?:[ *_`]|\\t)*branch")
MARKS = re.compile("[`*\"'‘’“”]")
FRONT = re.compile(r"^(?:[>\-+•#][ \t]*|\d+[.)][ \t]+)+")
# A line that begins with the label, read after MARKS and FRONT are taken off, is an attempt at
# the line where a colon follows the label, in any letter case, or the label is in capitals.
# Without either it is a sentence that begins with those words ("Review branch names for typos").
# LABEL is the attempt that reads, with what it names.
ATTEMPT = re.compile(r"(?i:^(?:reviews?|reviewing)[ \t_]+branch[ \t_]*:)|^(?:REVIEWS?|REVIEWING)[ \t_]+BRANCH(?=[ \t_:]|$)")
LABEL = re.compile(r"(?i)^(?:reviews?|reviewing)[ \t_]+branch[ \t_]*:(?:[ \t]|__(?=[ \t]))*(\S+)$")
# The label in capitals, a colon and a word, anywhere in a line that does not begin with the label.
INSIDE = re.compile(r"(?<![A-Za-z0-9])REVIEWS[ \t_]+BRANCH[ \t_]*:[ \t_]*(\S+)")
# What a branch's name cannot hold, with < and >, which a brief quoting the line's pattern does.
NOT_A_BRANCH = re.compile(r"[\s<>~^:?*\[\\]")
# A bracket or a comma left inside a name read with its marks taken off. Behind a bracket in
# front it says the value was a link or a list, which names no one branch. With none in front the
# value is read as every name that stands whole in it, while it holds no more of them than
# MOST_MARKS, which bounds how many names one line can make.
LEFT_INSIDE = re.compile(r"[\]\(\),]")
MOST_MARKS = 8
# The line's own placeholder word, which inside brackets is the line left unfilled.
PLACEHOLDER = re.compile(r"(?i)^branch(?:[-_]?name)?$")
REMOTE_FRONTS = ("refs/heads/", "refs/remotes/origin/", "remotes/origin/", "origin/")
# The status a task notification gives the run it is for, and the two that say the run was stopped
# and so carry no report: killed, the notice of a run the session's own TaskStop ended, and stopped,
# the notice of a run ended by anything else.
STATUS = re.compile(r"<status>([A-Za-z_]+)</status>")
NO_REPORT = ("killed", "stopped")
# A notification block's opening tag and the task ids that follow it one after another, as a
# transcript line holds them on disk, where a line break inside the text is written \n. One
# notice can name several tasks that way. Tags of the block's own with no tag inside them (a task
# type, a status, a tool use id) may stand before the task ids; a summary or a result may not, so
# a task id written in one is never the block's own. And a task id, and a block's tool use id.
NOTICE = re.compile(r"<task-notification>(?:\\[nrt]|\s|<(?!summary>|result>|task-id>)(?P<tag>[A-Za-z][\w-]*)>[^<]*</(?P=tag)>)*"
                    r"(?P<ids>(?:<task-id>[^<]*</task-id>(?:\\[nrt]|\s)*)+)")
OPENING = "<task-notification>"
EDGE = re.compile(r"<(/?)task-notification>")
TASK = re.compile(r"<task-id>([^<]*)</task-id>")
USE = re.compile(r"<tool-use-id>([^<]*)</tool-use-id>")
# The nudge's bound on gh, inside the hook's own time limit, and how many open pull requests one
# listing reads. Past that many a branch's pull request may be left out, which only keeps it quiet.
GH_SECONDS = 8
OPEN_LIMIT = 500


def unreadable(why):
    sys.stdout.write(why + "\n")
    sys.exit(UNREADABLE)


def eastern(stamp, dated=False):
    """A transcript timestamp as a time of day in US Eastern, with its day when dated, or nothing
    when it cannot be read."""
    try:
        from zoneinfo import ZoneInfo
        when = datetime.datetime.fromisoformat(str(stamp).replace("Z", "+00:00"))
        if when.tzinfo is None:
            when = when.replace(tzinfo=datetime.timezone.utc)
        return when.astimezone(ZoneInfo("America/New_York")).strftime("%-I:%M %p ET on %b %-d" if dated else "%-I:%M %p ET")
    except Exception:
        return ""


def how_long(seconds):
    """A span of time in words: minutes, then hours and minutes, then days."""
    def some(count, unit):
        return "%d %s%s" % (count, unit, "" if count == 1 else "s")
    hours, minutes = divmod(int(seconds // 60), 60)
    if hours >= 48:
        return some(hours // 24, "day")
    if hours:
        return some(hours, "hour") + (" " + some(minutes, "minute") if minutes else "")
    return some(minutes, "minute")


def clock():
    """The moment a record's age is judged against: the one REVIEW_BEFORE_PR_NOW hands in, in
    seconds, or None for the clock's own where it names none or what it names is no moment (no
    number, or one that is not finite, which would make an age no span of time can say)."""
    try:
        moment = float(os.environ.get("REVIEW_BEFORE_PR_NOW") or "")
    except ValueError:
        return None
    return moment if math.isfinite(moment) else None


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
    answers Claude Code gives for an id that is over or unknown to the session; a hook's refusal
    of the call says neither."""
    name = re.escape(task)
    return re.search(r"No task found with ID: %s(?![A-Za-z0-9_-])|Task %s is not running" % (name, name), text) is not None


def notices_in(text):
    """The task notifications a transcript line holds, each as (its task id, its tool use id or
    nothing, its status in lower case or nothing, the block's text from its opening tag to its
    end, as the line holds it). A notification is a block whose opening tag is followed by its
    task id, or by tags of its own and then its task id, never a summary or a result first. One
    block can name several tasks, their task ids one after another: it is given once for each. It runs to the closing tag that pairs with
    its opening tag, and whatever sits inside it is that block's content, the blocks quoted there
    included. Its tool use id and status are the ones before its summary or result, so a tag
    those hold is never read as the block's own."""
    found, at = [], 0
    while True:
        head = NOTICE.search(text, at)
        if head is None:
            return found
        # Its closing tag is the one that pairs with its opening tag, the blocks quoted inside it
        # paired first. Where the tags do not pair (a result that holds an opening tag alone), it
        # is the first closing tag, and with none the line's end.
        depth, end, first = 1, len(text), -1
        for tag in EDGE.finditer(text, head.end()):
            depth += -1 if tag.group(1) else 1
            first = tag.start() if tag.group(1) and first == -1 else first
            if not depth:
                break
        end = tag.start() if not depth else first if first != -1 else end
        own = text[head.start() + len(OPENING):end]
        own = own[:min((own.find(tag) for tag in ("<summary>", "<result>") if tag in own), default=len(own))]
        use, status = USE.search(own), STATUS.search(own)
        for task in TASK.findall(head.group("ids")):
            found.append((task, use.group(1) if use else "", status.group(1).lower() if status else "", text[head.start():end]))
        at = end


def standing(value):
    """Every name that stands whole in a value that holds a comma or a bracket: from the value's
    start or just after one of those marks, to its end or just before one. For feat/x,feat/y that
    is each of the two and the whole, which git takes as one branch's name."""
    marks = list(LEFT_INSIDE.finditer(value))
    starts, ends = [0] + [m.end() for m in marks], [m.start() for m in marks] + [len(value)]
    return {value[a:b] for a in starts for b in ends if a < b}


def spellings(value):
    """A name as written, with the marks a sentence puts around a name taken off, and with only
    the marks after it that are not brackets taken off, so fix/x(y); is also fix/x(y)."""
    return value.rstrip("."), value.lstrip("([").rstrip(".,;:!)]"), value.rstrip(".,;:!")


def every_name(value):
    """Each name that stands whole in a value, each read as a single name is: as written and with
    its marks taken off, wherever in a list the mark stands."""
    return {s for piece in standing(value) for s in spellings(piece)}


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
            value = found.group(1) if found else ""
            # The name as written, and with the marks a sentence puts around a name taken off. The
            # second reading is the one that says whether the line names one branch.
            written, bare, closed = spellings(value)
            # With no bracket in front, a comma or a bracket inside is part of a branch's own
            # name or stands between names, and both readings are kept. A colon left inside is a
            # mark git refuses in a name, so such a line names no one branch.
            run = value[:1] not in ("(", "[") and 0 < len(LEFT_INSIDE.findall(bare)) <= MOST_MARKS
            one = bool(bare.strip("_")) and not NOT_A_BRANCH.search(bare) and (run or not LEFT_INSIDE.search(bare)) \
                and not (value[:1] in ("(", "[") and PLACEHOLDER.match(bare))
            if not one:
                unclear += 1
            for v in ({written, bare, closed} | (every_name(written) | every_name(bare) if run else set())) if one else {written}:
                if v.strip("_") and not NOT_A_BRANCH.search(v):
                    keep(v)
            continue
        for found in INSIDE.finditer(text):
            for value in {found.group(1).lstrip("([").rstrip(".,;:!)]"), found.group(1).lstrip("([").rstrip(".,;:!")}:
                for v in every_name(value) if 0 < len(LEFT_INSIDE.findall(value)) <= MOST_MARKS else {value}:
                    if v.strip("_") and not NOT_A_BRANCH.search(v):
                        keep(v)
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
    feeds past records through the same reading to count what the guard would have read, and
    reads each call's "reports", the reports shown for it so far, to tell a later report from none.
    """

    def __init__(self, chooses, hint, label):
        self.chooses, self.hint, self.label = chooses, hint, label
        self.reviews = {}
        # TaskStop calls not yet answered that name a followed agent: call id -> (agent id, reviews).
        self.stops = {}
        # SendMessage calls not yet answered, which can set a finished agent running again: call
        # id -> what the call's `to` held.
        self.sends = {}
        # Each followed call that has an agent id: agent id -> its reviews.
        self.agents = {}

    def feed(self, number, raw):
        reviews = self.reviews
        declares_one = self.hint(raw)
        # An id holding a lone surrogate encodes to bytes no line holds, so it matches nothing
        # rather than raising or matching another id's text.
        ids =[i for i in reviews if i.encode("utf-8", "surrogatepass") in raw]
        stops = bool(reviews) and b'"TaskStop"' in raw
        # A send may name the agent by a name, so every send is read once an agent is followed.
        sends = bool(self.agents) and b'"SendMessage"' in raw
        answers = any(i.encode("utf-8", "surrogatepass") in raw for i in self.stops) or any(i.encode("utf-8", "surrogatepass") in raw for i in self.sends)
        # A resumed run's report names the agent as its task id.
        named = [a for a in self.agents if a.encode("utf-8", "surrogatepass") in raw]
        if not (declares_one or ids or stops or sends or answers or named):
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
                                                "agent": "", "queued": False, "queued_at": None, "shown": False, "stopped": False,
                                                "runs": 0, "waiting": 0, "resumed": None, "requeued": None, "reports": 0,
                                                "later": 0, "owed_first": 0, "owed_later": 0, "ending": False, "texts": []}
                elif block.get("name") == "TaskStop" and isinstance(block.get("id"), str):
                    task = given.get("task_id") or given.get("shell_id")
                    named_now = [reviews[i] for i in self.agents.get(task, ())] if isinstance(task, str) else []
                    if named_now:
                        self.stops[block["id"]] = (task, named_now)
                elif block.get("name") == "SendMessage" and isinstance(block.get("id"), str) and self.agents:
                    # Whom it set running is read from its answer, so each is kept until answered.
                    to = given.get("to")
                    self.sends[block["id"]] = to if isinstance(to, str) else ""
        elif kind == "user":
            for block in blocks(entry):
                if block.get("type") != "tool_result":
                    continue
                if block.get("tool_use_id") in self.stops:
                    task, named_now = self.stops.pop(block["tool_use_id"])
                    if not block.get("is_error"):
                        end = "stopped"
                    else:
                        end = "gone" if not_there(said(block), task) else None
                    for review in named_now:
                        review["stopped"] = review["stopped"] or end
                    continue
                if block.get("tool_use_id") in self.sends:
                    to = self.sends.pop(block["tool_use_id"])
                    if block.get("is_error"):
                        continue
                    result = entry.get("toolUseResult")
                    # The agents the answer names as resumed, whatever the send's `to` held (the
                    # tool takes an agent's id or its name), then the agent `to` names by id.
                    woken = {}
                    for key in ("resumedAgentId", "revivedAgentId") if isinstance(result, dict) else ():
                        if isinstance(result.get(key), str) and result[key] in self.agents:
                            woken[result[key]] = True
                    if to in self.agents:
                        woken.setdefault(to, False)
                    for agent, says in woken.items():
                        for review in (reviews[i] for i in self.agents[agent]):
                            if says or over(review):
                                # A new run: a stop answered before it stopped the run before it.
                                review["runs"] += 1
                                review["resumed"] = entry.get("timestamp")
                                review["stopped"] = False
                    continue
                review = reviews.get(block.get("tool_use_id"))
                if review is None or review["launch"] != "asked":
                    continue
                result = entry.get("toolUseResult")
                agent = result.get("agentId") if isinstance(result, dict) and isinstance(result.get("agentId"), str) else ""
                if block.get("is_error"):
                    review["launch"] = "error"
                    continue
                if isinstance(result, dict) and (result.get("isAsync") is True or result.get("status") == "async_launched"):
                    review["launch"] = "background"
                elif isinstance(result, dict) and result.get("status") == "completed":
                    review["launch"] = "foreground"
                else:
                    review["launch"] = "odd"
                # Its agent's id is kept wherever the shape names one, so a real stop can end it and
                # a send to it is seen.
                review["agent"] = agent
                if agent:
                    self.agents.setdefault(agent, []).append(block["tool_use_id"])
        if "task-notification" in text:
            shown = kind in ("attachment", "user")
            queued = kind == "queue-operation" and entry.get("operation") == "enqueue"
            # A notice is for a followed call where a block of the line carries the call's id as
            # its own tool use id, or else names the call's agent as its own task id. A tag that
            # sits anywhere else in the line, in another task's block or outside every block, is a
            # mention and says nothing of that call. Each call takes one block of a line, the
            # first that is its own, and that block's status.
            here = notices_in(text) if (shown or queued) and (ids or named) else []
            first = {use for _, use, _, _ in here if use in reviews}
            status_of, text_of = {}, {}
            for _, use, status, block in here:
                if use in first:
                    status_of.setdefault(use, status)
                    text_of.setdefault(use, block)
            for task, _, status, block in here:
                for i in self.agents.get(task, ()):
                    status_of.setdefault(i, status)
                    text_of.setdefault(i, block)
            for i, status in status_of.items():
                review = reviews[i]
                if status in NO_REPORT:
                    # The notice of a run that was stopped. Queued it is nothing to read. Shown it
                    # ends the run it is for. One that carries the call's id is the first run's.
                    # One that names the agent only is for the run going when it was QUEUED, and a
                    # send answered before it is shown starts another, so each is counted where it
                    # is queued, against the first run or against the counted runs, and paid
                    # where it is shown.
                    if i in first:
                        # It ends a launch in an unknown shape too: the notice names the call, so
                        # it is this launch's run that was stopped, whatever its result looked like.
                        if queued:
                            review["ending"] = True
                        elif state_of(review) in ("running", "odd"):
                            review["stopped"] = "stopped"
                    elif queued:
                        review["owed_later" if review["runs"] else "owed_first"] += 1
                    elif review["owed_first"]:
                        # Asked before owed_later: which of the two this notice is cannot be told,
                        # and reading it as the first run's takes nothing off a run still going.
                        review["owed_first"] -= 1
                        if state_of(review) == "running":
                            review["stopped"] = "stopped"
                    elif review["owed_later"]:
                        review["owed_later"] -= 1
                        # It ends a run that has not reported, never one whose report is queued.
                        if review["runs"] > review["waiting"]:
                            review["runs"] -= 1
                            if not review["runs"]:
                                review["stopped"] = review["stopped"] or "stopped"
                    elif state_of(review) == "running":
                        review["stopped"] = "stopped"
                    # Else it was never seen queued and a counted run is open: it may be
                    # the first run's, so nothing is taken off, and a TaskStop's answer ends the wait.
                    continue
                if queued and i not in first and text_of[i] in review["texts"]:
                    # The notice's text is that of a report naming the agent still waiting: it is
                    # that report queued again, and the one showing of it ends it.
                    continue
                if i in first and not review["shown"]:
                    # The report of the call's own run carries the call's id.
                    if shown:
                        review["shown"] = True
                        review["reports"] += 1
                    else:
                        # Queued is a fact of its own: a line with no time on it still queued it.
                        review["queued"] = True
                        review["queued_at"] = entry.get("timestamp")
                elif i not in first and review["runs"]:
                    # The report of a run a send started names the agent as its task, and not the
                    # call, each shown after its own queue line, so a notice carrying the call's id
                    # is the first run's, however often shown.
                    if shown:
                        review["runs"] -= 1
                        review["waiting"] = max(0, review["waiting"] - 1)
                        review["reports"] += 1
                        review["later"] += 1
                        # The showing takes off the waiting text it shows, or else the one queued
                        # first, since a shown line may hold the notice in another form.
                        texts = review["texts"]
                        if text_of[i] in texts:
                            texts.remove(text_of[i])
                        elif texts:
                            texts.pop(0)
                        if not review["waiting"]:
                            texts.clear()
                    else:
                        # One queued while every counted run already has a report waiting, its
                        # text not one of theirs, is another run's, which this record did not see
                        # start: it is counted, so the showing of one leaves the other unread.
                        if review["waiting"] >= review["runs"]:
                            review["runs"] += 1
                        review["waiting"] += 1
                        review["texts"].append(text_of[i])
                        review["requeued"] = entry.get("timestamp")
                elif queued and i not in first and (state_of(review) in ("settled", "stopped", "unread") or (
                        state_of(review) == "running" and (review["owed_first"] or review["ending"]))):
                    # A report naming the agent, queued with no counted run open and the
                    # call's first run over: something this record does not hold set the agent
                    # running again, and that run's report is unread. It is counted as a run of
                    # its own, which its showing ends. A stop's notice queued for the first run
                    # says that run is over before the notice is shown, so the showing of the
                    # notice never passes a report queued behind it.
                    review["runs"] += 1
                    review["waiting"] += 1
                    review["texts"].append(text_of[i])
                    review["requeued"] = entry.get("timestamp")
                elif shown and i not in first and state_of(review) == "running":
                    # A notice for the agent that is not the call's own report, with its first run
                    # read as running and no send behind it: that run is over, whatever status the
                    # notice gives it, and it did not report as this call.
                    review["stopped"] = "stopped"


def over(review):
    """Does the record say this agent's last run had ended when a message was sent to it? Asked
    where the send's answer does not name the agent as resumed, so a later shape of that answer
    cannot pass a resumed reviewer in silence."""
    if review["runs"]:
        return False
    return bool(review["launch"] == "foreground" or review["shown"] or review["queued"] or review["stopped"] or review["later"])


def state_of(review):
    """What a followed call is, as the table above reads it: settled (never launched, ran in the
    foreground, or reported, on its own run or on a run a send started), stopped (which a TaskStop
    answered as stopped or as gone, or a notice showed as over: the call's "stopped" says which),
    odd, unread, running, or resumed (set running again by a send after it had finished, and not
    reported since). Only unread, running and resumed hold."""
    launch = review["launch"]
    if launch == "error":
        return "settled"
    # A report queued and not shown says the agent finished, whatever shape its launch had, and
    # it is asked before a stop: a stop ends a run still going, never a report nobody has read.
    first_unread = bool(review["queued"]) and not review["shown"] and launch != "foreground"
    if review["runs"]:
        if review["waiting"] >= review["runs"]:
            return "unread"
        if review["stopped"]:
            # Any report still queued, the first or a later run's, is asked before the stop.
            return "unread" if first_unread or review["waiting"] else "stopped"
        return "resumed"
    if launch == "foreground" or review["shown"]:
        return "settled"
    if first_unread:
        return "unread"
    if review["later"]:
        # The report of a run a send started was shown and no such run is open: the agent has
        # reported, whatever its first run came to.
        return "settled"
    if review["stopped"]:
        return "stopped"
    if launch == "odd":
        return "odd"
    return "running"


def wait_once(seconds):
    """One wait for the record to be written, or the program standing in for it."""
    program = os.environ.get("REVIEW_BEFORE_PR_RECORD_SLEEP")
    if program:
        subprocess.call([program, str(seconds)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        time.sleep(seconds)


class Waits:
    """The waits for the call, each cut to what is left of within seconds counted from now, or
    taken whole where within is None. cut says whether any was shortened or left out, and taken
    how long was asked of wait_once in all."""

    def __init__(self, within=None):
        self.ends = None if within is None else time.monotonic() + max(within, 0.0)
        self.taken = 0.0
        self.cut = False

    def once(self, seconds):
        if self.ends is not None:
            left = self.ends - time.monotonic()
            if left < seconds:
                self.cut = True
                seconds = max(left, 0.0)
        if seconds > 0:
            wait_once(seconds)
            self.taken += seconds


def read_reviews(path, branch, session=None, call=None, agent=None, within=None):
    """(every Agent call followed for the branch, in the order made: id -> what the transcript
    holds; whether the record was read up to the call being judged; where it was not and the
    record has stopped, the shared reader's answer on since when, else None).

    With session, the record must be that session's, by the shared reader's rule. The call being
    judged (call; for a subagent, agent, in that agent's own record) is waited for and not
    required: lines written while it is waited for are read like the rest, since an Agent call
    made just before it is written just before it. The waits are cut to within seconds where that
    is given, and a call not seen when one was cut is unreadable, never behind.
    """
    reader = Reader(lambda prompt, description: follows(prompt, branch), declares, path)

    def feed(number, raw):
        try:
            reader.feed(number, raw)
        except Unreadable as err:
            unreadable(str(err))

    record = lib.Record(path, session, call, agent)
    try:
        if session is None:
            record.read(feed)
            return reader.reviews, True, None
        waits = Waits(within)
        caught = lib.read_to_call(record, feed, sleep=waits.once)
        if not caught and waits.cut:
            where = "the record of the agent making it" if agent else "the session's record %s" % path
            unreadable("Claude Code had not written this call to %s, and the wait for it was ended after %.1fs of the %.1fs it may take, because the gate had used the time it gives its waits, so a review agent started in the same message as this call was not read. Run this gh pr create again as it is"
                       % (where, waits.taken, sum(lib.WAITS)))
        # A subagent's call is looked for in the agent's own record, and the session's stands
        # still for as long as the agent works, so its age says nothing of a subagent's call.
        stopped = None if caught or agent else lib.stopped_since(path, now=clock())
        return reader.reviews, caught, stopped
    except lib.NotTied as err:
        unreadable(str(err))
    except OSError as err:
        why = err.strerror or type(err).__name__
        if err.filename in (None, path):
            unreadable("the session's transcript %s could not be opened (%s)" % (path, why))
        unreadable("the record of the agent, at %s, could not be opened (%s), so whether it holds this call is not known"
                   % (err.filename, why))


def judge(path, branch, session=None, call=None, agent=None, within=None):
    held = False
    lines = []
    reviews, caught_up, stalled = read_reviews(path, branch, session, call, agent, within)
    if stalled:
        # The record reads as one that has stopped taking the session's calls, so what it holds
        # of each review may be all it will ever hold. Said first, so each line after it is read
        # knowing that. A line twelve hours old or more carries its day, since its time of day
        # alone could be taken for today's.
        ago = how_long(stalled[1])
        lines.append("\t".join(("stalled", "-", "-", eastern(stalled[0], dated=stalled[1] >= 43200) or "-", call, ago)))
    for call_id, review in reviews.items():
        state = state_of(review)
        if state == "settled":
            continue
        retry = "Wait for its report, then run this gh pr create again. "
        if stalled:
            # Whatever would end the wait is read from the record, which may never hold it.
            retry = ""
            way_out = "Nothing this session can call ends this wait while its record reads as stopped: its report and a TaskStop's answer are read from that record"
        elif state == "unread":
            # No stop is named: its report is queued, and a stop would not pass the opening.
            way_out = "Its report is queued for this session and is shown when this turn ends, so end the turn, read the report when it is shown, then run this gh pr create again. If it is never shown (the session was restarted with the report still queued), this session cannot open the pull request: report that to Dan, who can open it from a new session, whose record does not hold the call"
        elif review["agent"]:
            way_out = ("If it will never report, stop it with TaskStop naming %s, then run this gh pr create again: a stop is read from TaskStop's answer, which must say it stopped the agent or that no task by that id is running in this session"
                       % review["agent"])
        else:
            way_out = ("Nothing this session can call ends this wait: TaskStop takes a task's id, never a call's, and the record holds no agent id for this call (%s). It ends when the call's result or the agent's report is written to this session's record. If neither ever will be (the session was restarted under the call), this session cannot open the pull request: report that to Dan, who can open it from a new session, whose record does not hold the call"
                       % call_id)
        # A refusal made of one agent's words alone has no line of the gate's after it, so where
        # the record reads as stopped those words say for how long and what is left to do. The
        # agent's report reaches the session whatever the record holds, so it is read first.
        alone = way_out
        if stalled:
            alone += (" (Claude Code has written no line of the conversation to it for %s, and this gh pr create is not in it either). Its report still reaches this session as a task notification: read one that arrives and fix what it finds with new commits, then run this gh pr create once more. If this refusal comes back, report that to Dan, who can open the pull request from a new session, whose record is written from its start"
                      % ago)
        if state != "stopped" and review["chosen"] == "unclear":
            if state == "unread":
                waits = "its report is queued and has not been shown to this session yet. "
            elif state == "resumed":
                waits = "it was sent another message after it had finished and has not reported since. " + retry
            else:
                waits = "it has not reported. " + retry
            unreadable("the brief of the agent \"%s\" has a line that begins with the label REVIEWS BRANCH or a near spelling of it, in capitals or with a colon after it, and does not read as REVIEWS BRANCH: <branch>, naming one branch with nothing after it, so whether it reviews %s cannot be told, and %s%s"
                       % (review["description"], branch, waits, alone))
        if state == "odd":
            unreadable("the launch of the review agent \"%s\" is recorded in the session's transcript %s in a shape this gate does not know, so whether it is still running cannot be told. %s%s"
                       % (review["description"], path, retry, alone))
        again = bool(review["runs"])
        if state == "unread":
            # The report waiting to be shown: a resumed run's where one is queued, else the first.
            when = review["requeued"] if review["waiting"] else review["queued_at"]
        else:
            when = review["resumed"] if again else review["started"]
        held = held or state != "stopped"
        word = review["stopped"] if state == "stopped" else state
        # A shell reader splitting on tabs loses an empty field, so each one holds a dash instead.
        # A stop's last field says whether the run it ended was one a send had started.
        lines.append("\t".join(field or "-" for field in (word, review["description"], review["agent"], eastern(when), call_id,
                                                          ("again" if again else "") if state == "stopped" else way_out)))
    if not caught_up and not stalled:
        # The record did not hold the call being judged when the waits ran out, so a review agent
        # started in the same message was not read. Said, never held for.
        lines.append("\t".join(("behind", "-", "-", "-", call, "-")))
    if lines:
        sys.stdout.write("\n".join(lines) + "\n")
    sys.exit(HELD if held else 0)


def open_pulls(repo, seconds):
    """The open pull requests of a repository, as gh lists them, or None where gh fails, is slow
    or answers in another shape. gh is started in a session of its own and the whole of it is
    stopped at the bound, so nothing it started keeps its answer's pipe open past it."""
    try:
        proc = subprocess.Popen(["gh", "pr", "list", "--repo", repo, "--state", "open", "--limit", str(OPEN_LIMIT),
                                 "--json", "number,headRefName,state,isCrossRepository,url"],
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                start_new_session=True)
    except OSError:
        return None
    try:
        out, _ = proc.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, 9)
        except OSError:
            pass
        proc.communicate()
        return None
    if proc.returncode != 0:
        return None
    try:
        pulls = json.loads(out.decode("utf-8", "replace"))
    except ValueError:
        return None
    return pulls if isinstance(pulls, list) else None


def nudge(repo):
    """What the session is told when it starts a review agent on a branch whose pull request is
    already open, printed for review-after-pr-nudge.sh to hand over as context, or nothing. The
    branch is read from the brief by declared(), as the gate reads it. Silent wherever it cannot
    tell, so it never says a branch has no pull request."""
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except ValueError:
        return
    if not isinstance(payload, dict) or payload.get("tool_name") != "Agent":
        return
    given = payload.get("tool_input")
    prompt = given.get("prompt") if isinstance(given, dict) else None
    if not isinstance(prompt, str):
        return
    names, _unclear = declared(prompt)
    if not names:
        return
    try:
        seconds = float(os.environ.get("REVIEW_AFTER_PR_GH_SECONDS") or GH_SECONDS)
    except ValueError:
        seconds = GH_SECONDS
    pulls = open_pulls(repo, seconds) or []
    # A fork's branch can share the name, and is not this branch's pull request.
    hits = [p for p in pulls if isinstance(p, dict) and p.get("state") == "OPEN" and p.get("isCrossRepository") is False
            and isinstance(p.get("headRefName"), str) and p["headRefName"].lower() in names
            and isinstance(p.get("number"), int)]
    if not hits:
        return
    pull = hits[0]
    url = pull.get("url") if isinstance(pull.get("url"), str) else ""
    sys.stdout.write(
        "review-after-pr-nudge: the pull request #%d for %s is already open%s. This review should have come "
        "before the pull request opened: a fix pushed for what it finds starts every check on the pull request "
        "again. Let it run and fix what it finds, and for the next change review the branch before its first "
        "push (the orchestrate skill, section 5; claude-config#4358).\n"
        % (pull["number"], one_line(pull["headRefName"]), " (%s)" % one_line(url) if url else ""))


def main():
    parser = argparse.ArgumentParser(prog="review-agents.py")
    sub = parser.add_subparsers(dest="verb", required=True)
    j = sub.add_parser("judge")
    j.add_argument("--branch", required=True)
    j.add_argument("--transcript")
    j.add_argument("--within", type=float)
    n = sub.add_parser("nudge")
    n.add_argument("--repo", required=True)
    args = parser.parse_args()
    if args.verb == "nudge":
        nudge(args.repo)
        return
    if args.transcript:
        judge(args.transcript, args.branch)
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except ValueError:
        payload = None
    payload = payload if isinstance(payload, dict) else {}
    try:
        path, session = lib.named(payload)
    except lib.NotTied as err:
        unreadable("%s, so the review agents this session declared could not be read" % err)
    call = payload.get("tool_use_id")
    if not isinstance(call, str) or not call:
        unreadable("the hook payload carries no tool_use_id, so it is not a call as Claude Code hands one to a hook, and the session's transcript %s was not read for it" % path)
    agent = None
    if "agent_id" in payload:
        agent = payload.get("agent_id")
        # It becomes part of a path, so it must be a plain name.
        if not isinstance(agent, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", agent):
            unreadable("the hook payload's agent_id is not a plain name, so the record of the agent making this call could not be found")
    judge(path, args.branch, session, call, agent, args.within)


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    main()
