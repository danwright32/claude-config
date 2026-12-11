#!/usr/bin/env python3
"""Keep only the conversation records of a session transcript, for any count made from transcripts.

    python3 ~/.claude/hooks/lib/conversation_records.py < transcript.jsonl > conversation.jsonl

    sys.dont_write_bytecode = True  # no __pycache__ left in the installed lib folder
    sys.path.insert(0, os.path.expanduser("~/.claude/hooks/lib"))
    from conversation_records import conversation_records, is_conversation_record
    for record in conversation_records(open(path), bad):  # bad: an optional list
        ...

A conversation record is one of type "user" or "assistant": the prompts, the model's turns with
its tool calls, and the tool results. Each carries a timestamp. Claude Code also writes
api-request-blob records that repeat earlier messages, tool calls, tool results and images
included, under the same ids and with no timestamp, so a count over every record counts those
again (claude-config#4835). Every other record type (attachment, system, api-request,
queue-operation and the session settings records) is left out too, since none is a turn of the
conversation.

From the shell, each kept line is written exactly as read, in order, one stream through and
nothing held. A line that is not a JSON object (a last line cut short while the session was
writing it, say) is left out and counted on stderr, and the exit is still 0. From Python, each
kept record comes back parsed, and a line that is not a JSON object is appended to `bad` when
a list is given.
"""
import json
import sys

CONVERSATION_TYPES = frozenset(("user", "assistant"))


def is_conversation_record(record):
    """True when a parsed transcript record is a turn of the conversation."""
    return isinstance(record, dict) and record.get("type") in CONVERSATION_TYPES


def _parse(line):
    if isinstance(line, bytes):
        line = line.decode("utf-8", "replace")
    try:
        record = json.loads(line)
    except (ValueError, RecursionError):
        # Older Pythons raise RecursionError on a line nested past the recursion limit.
        return None
    return record if isinstance(record, dict) else None


def conversation_records(lines, bad=None):
    """Yields each conversation record among transcript lines (text or bytes), parsed."""
    for line in lines:
        if not line.strip():
            continue
        record = _parse(line)
        if record is None:
            if bad is not None:
                bad.append(line)
            continue
        if is_conversation_record(record):
            yield record


def main(argv):
    if argv:
        sys.stderr.write("usage: conversation_records.py < transcript.jsonl (it takes no arguments)\n")
        return 2
    unreadable = 0
    out = sys.stdout.buffer
    for line in sys.stdin.buffer:
        if not line.strip():
            continue
        record = _parse(line)
        if record is None:
            unreadable += 1
            continue
        if is_conversation_record(record):
            out.write(line if line.endswith(b"\n") else line + b"\n")
    out.flush()
    if unreadable:
        sys.stderr.write("conversation_records: left out %d lines that are not a JSON object\n" % unreadable)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
