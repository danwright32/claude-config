#!/usr/bin/env python3
"""The record of the session a hook's call belongs to: which file it is, and reading it.

Claude Code hands every hook the id of the session (session_id) and the path of the session's
transcript (transcript_path). This is the one place that says whether the file named is that
session's record, and the one place that waits for Claude Code to write something to it. A hook
imports it from the lib folder, or loads it by its path, and asks; none keeps a copy of either
rule (the repository's tests/test-own-call-wait.sh fails a hook that waits for its own call
anywhere else).

WHICH FILE IS THE SESSION'S. named() takes the payload's word for the path and the session and
checks the one against the other: the file is named <session id>.jsonl, which is how Claude Code
names a session's record. Record.tied then says whether a line of the file carries that id as its
sessionId, as the lines Claude Code writes do. A payload that names no transcript or no session, a
file named for another session, and a file none of whose lines carries the session's id are each
NotTied, with the reason in words a refusal can say.

THE CALL BEING JUDGED IS NOT LOOKED FOR to tell whose record it is. Claude Code writes a call to
the record on its own time, and that can be after the call's PreToolUse hooks have ended, so no
wait inside a hook is sure to see its own call (claude-config#4585; the readings are in the
README, "When Claude Code writes a call to the transcript"). A hook that refuses because the
record does not hold its call yet refuses every such call, and running the call again changes
nothing, since the new call waits behind the same write.

WHAT A HOOK MAY STILL WAIT FOR. A hook that reads the record better once it is written up to its
own call (a call made in the same message is written just before it) asks read_to_call(), which
reads the record, waits a bounded time for the call's line, reads what was added, and answers
whether the line came. Where it did not, the hook goes on with the record as it stands and says
so. WAITS covers the times a call was seen to arrive while its hooks still ran; one that arrives
once they have ended is past any wait. waited() is the wait itself, for a hook whose own line is
not a call's (a StopFailure's message), with the waits that hook names.

A subagent's call is written to the agent's own record, beside the session's
(<record minus .jsonl>/subagents/[<group>/]agent-<agent_id>.jsonl), and is looked for there. The
payload of a subagent's call names the session's transcript and the session's id, as the main
session's does.

call_block() is for a hook that needs the call's own words as the record holds them: it answers
with them, or with None while the record does not hold the call, and never waits.

A RECORD CAN STOP. Claude Code can stop writing a session's calls to its record while the session
goes on working (claude-config#4653), and from inside one hook that looks like a call not written
yet. What tells them apart is the age of the newest line of the conversation the record holds: a
record that is only behind is behind by minutes at most, its newest line the message or the result
that came just before the call. stopped_since() answers for a hook whose call's line did not come, and
newest_message() is the line it judges by. Lines that are no part of the conversation (titles,
costs, attachments, requests) are left out, since a stopped record still gets those. The margin,
STALLED_AFTER, and what it was measured from are in the README, "When a record has stopped".
"""
import datetime
import glob
import json
import math
import os
import time

# How long a call's line is waited for, in seconds, a wait at a time.
WAITS = (0.1, 0.2, 0.4, 0.8)
# How old, in seconds, the newest line of the conversation may be in a record that does not hold
# the call being judged before the record is taken as one Claude Code has stopped writing calls to.
STALLED_AFTER = 1800
# The types of the lines that are the conversation itself.
MESSAGES = ("user", "assistant")
# The kinds are fixed ASCII names, so refusing a byte they cannot hold is the decision.
_QUOTED_MESSAGES = tuple(b'"' + kind.encode("ascii", "strict") + b'"' for kind in MESSAGES)


class NotTied(Exception):
    """The file a payload names cannot be told to be the record of the session it names."""


def _text(value):
    return value if isinstance(value, str) and value else None


def named(payload):
    """(path, session id) of the record the payload names, or NotTied saying why the file it
    names is not known to be that session's."""
    path, session = _text(payload.get("transcript_path")), _text(payload.get("session_id"))
    if path is None:
        raise NotTied("the hook payload names no transcript")
    if session is None:
        raise NotTied("the hook payload carries no session_id, so the transcript %s could not be tied to the session making this call"
                      % path)
    if os.path.basename(path) != session + ".jsonl":
        raise NotTied("the hook payload names the transcript %s, which is not named for the session it gives (%s), so it is not known to be the record of the session making this call"
                      % (path, session))
    return path, session


def agent_records(path, agent):
    """Where a subagent's own calls are written, beside the record of the session that sent it."""
    folder = os.path.join(path[:-len(".jsonl")] if path.endswith(".jsonl") else path, "subagents")
    name = "agent-%s.jsonl" % agent
    return [os.path.join(folder, name)] + sorted(glob.glob(os.path.join(glob.escape(folder), "*", name)))


def _holds(paths, needle):
    """Does one of these records hold the needle? A record that is not there holds nothing. One
    that is there and cannot be opened raises OSError, since it may hold it."""
    for path in paths:
        try:
            with open(path, "rb") as handle:
                for raw in handle:
                    if needle in raw:
                        return True
        except FileNotFoundError:
            continue
    return False


class Record:
    """One session's record, read a whole line at a time as it grows.

    session is the id its lines must carry, or None for a record named by hand, which is tied to
    no session. call is the id of the call being judged and agent the subagent making it, when one
    is. tied says whether a line read so far carries the session's id, and caught_up whether the
    call's line has been seen: in the record itself, or for a subagent in that agent's own."""

    def __init__(self, path, session=None, call=None, agent=None):
        self.path, self.session = path, session
        self.tied = False
        self.caught_up = call is None
        self._id = session.encode("utf-8", "surrogatepass") if session else None
        self._needle = call.encode("utf-8", "surrogatepass") if call else None
        self.own = agent_records(path, agent) if agent else None
        self._offset, self._number = 0, 0

    def _carries(self, raw):
        if self._id is None or self._id not in raw:
            return False
        try:
            entry = json.loads(raw.decode("utf-8", "replace"))
        except ValueError:
            return False
        return isinstance(entry, dict) and entry.get("sessionId") == self.session

    def read(self, feed=None, last=True):
        """Hands feed(line number, raw line) each whole line added since the last read. A last
        line still being written is left for the next read, and handed as it stands when last.
        Raises OSError where the record, or an agent's own, cannot be opened."""
        with open(self.path, "rb") as handle:
            handle.seek(self._offset)
            for raw in handle:
                if not raw.endswith(b"\n") and not last:
                    break
                self._offset += len(raw)
                self._number += 1
                if not self.tied and self._carries(raw):
                    self.tied = True
                if not self.caught_up and self.own is None and self._needle in raw:
                    self.caught_up = True
                if feed is not None:
                    feed(self._number, raw)
        if not self.caught_up and self.own is not None:
            self.caught_up = _holds(self.own, self._needle)

    def must_be_tied(self):
        """NotTied unless a line read carries the session's id."""
        if not self.tied:
            raise NotTied("the transcript %s holds no line of the session %s, so it is not known to be the record of the session making this call"
                          % (self.path, self.session))


def waited(seen, turns, sleep=time.sleep):
    """Whether seen(last) comes true, asked once a turn: turns is the wait before each asking, in
    seconds, and a turn of 0 is asked at once. last is whether the turn is the final one."""
    turns = tuple(turns)
    for turn, wait in enumerate(turns):
        if wait:
            sleep(wait)
        if seen(turn == len(turns) - 1):
            return True
    return False


def read_to_call(record, feed=None, waits=WAITS, sleep=time.sleep):
    """Reads the record up to its call's line where that can be done: once at once, then once
    more after each wait while the line has not been seen. True when it was seen, False when the
    waits ran out first, which is no fault of the record's. Lines added while it waits are handed
    to feed like the rest. Raises OSError as Record.read does, and NotTied where no line read
    carries the session's id."""
    def look(last):
        record.read(feed, last)
        return record.caught_up
    caught = waited(look, (0,) + (() if record.caught_up else tuple(waits)), sleep)
    record.must_be_tied()
    return caught


def _message_time(raw):
    """(timestamp as written, the same in seconds) of a line of the conversation, or None for any
    other line, one that does not parse, and one whose timestamp does not read as a time."""
    if b'"timestamp"' not in raw or not any(quoted in raw for quoted in _QUOTED_MESSAGES):
        return None
    try:
        entry = json.loads(raw.decode("utf-8", "replace"))
    except ValueError:
        return None
    if not isinstance(entry, dict) or entry.get("type") not in MESSAGES:
        return None
    stamp = entry.get("timestamp")
    if not isinstance(stamp, str):
        return None
    try:
        when = datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    except ValueError:
        return None
    if when.tzinfo is None:
        when = when.replace(tzinfo=datetime.timezone.utc)
    return stamp, when.timestamp()


def newest_message(path, block=1 << 20):
    """(timestamp as written, the same in seconds) of the last line of the record that is a line
    of the conversation, or None where it holds none. Read from the end, block bytes at first, so
    a long record costs what its tail does. Raises OSError where the record cannot be opened."""
    with open(path, "rb") as handle:
        end = handle.seek(0, os.SEEK_END)
        rest = b""   # the end of a line whose start has not been read yet
        while end > 0:
            start = max(0, end - block)
            handle.seek(start)
            lines = (handle.read(end - start) + rest).split(b"\n")
            # Short of the start of the file, the first piece is only the end of a line.
            for raw in reversed(lines if start == 0 else lines[1:]):
                found = _message_time(raw)
                if found is not None:
                    return found
            rest = b"" if start == 0 else lines[0]
            end = start
            # A line longer than the block is joined again on each pass, so the block doubles.
            block *= 2
    return None


def stopped_since(path, now=None, after=STALLED_AFTER):
    """For a record that does not hold the call being judged: (the timestamp, as written, of its
    newest line of the conversation, that line's age in seconds) where the line is more than
    after seconds older than now, which is a record Claude Code has stopped writing calls to.
    None where the line is newer, which is a record that is only behind, and where the record
    holds no such line, which says nothing. now is the moment of the call, the clock's where none
    is given, and one that is not finite is no moment and says nothing either. Raises OSError
    where the record cannot be opened."""
    newest = newest_message(path)
    if newest is None:
        return None
    age = (time.time() if now is None else now) - newest[1]
    return (newest[0], age) if math.isfinite(age) and age > after else None


def call_block(path, session, call):
    """The tool_use block of the call as the session's record holds it, on a line that carries
    the session's id, or None while the record holds no such line. Raises OSError where the record
    cannot be opened."""
    needle = call.encode("utf-8", "surrogatepass")
    with open(path, "rb") as handle:
        for raw in handle:
            if needle not in raw:
                continue
            try:
                entry = json.loads(raw.decode("utf-8", "replace"))
            except ValueError:
                continue
            if not isinstance(entry, dict) or entry.get("sessionId") != session:
                continue
            message = entry.get("message")
            content = message.get("content") if isinstance(message, dict) else None
            for block in content if isinstance(content, list) else []:
                if isinstance(block, dict) and block.get("type") == "tool_use" and block.get("id") == call:
                    return block
    return None
