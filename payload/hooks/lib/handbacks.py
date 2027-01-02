import itertools
import json
import os
import re
import sys
import time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import session_record  # noqa: E402

ANSWER_WAITS = session_record.WAITS + (1.0,)
TOOL = 'SubagentHandback'


def text_of(content):
    if isinstance(content, str):
        return content
    return '\n'.join(b['text'] for b in content if isinstance(b, dict) and isinstance(b.get('text'), str)) if isinstance(content, list) else ''


def records(transcript, wanted):
    with open(transcript, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            if not wanted(line):
                continue
            try:
                o = json.loads(line)
            except ValueError:
                continue
            m, queued = (o.get('message'), o.get('attachment')) if isinstance(o, dict) else (None, None)
            if isinstance(m, dict):
                yield o, m.get('content')
            elif isinstance(queued, dict) and queued.get('type') == 'queued_command':
                yield o, queued.get('prompt')


def blocks(content, kind):
    return [b for b in content if isinstance(b, dict) and b.get('type') == kind] if isinstance(content, list) else []


class HandBacks:
    def __init__(self):
        self.reports, self.sent = [], {}

    @property
    def unanswered(self):
        return bool(self.sent)

    def take(self, content):
        for b in blocks(content, 'tool_use'):
            if b.get('name') == TOOL:
                given = b.get('input') if isinstance(b.get('input'), dict) else {}
                self.sent[str(b.get('id'))] = str(given.get('message') or '')
        for b in blocks(content, 'tool_result'):
            report = self.sent.pop(str(b.get('tool_use_id')), None)
            if report is not None and b.get('is_error') is not True and re.search(r'"success"\s*:\s*true', text_of(b.get('content'))):
                self.reports.append(report)


def read(transcript, deadline):
    hands = HandBacks()

    def wanted(line):
        if time.monotonic() > deadline:
            raise TimeoutError
        return '"%s"' % TOOL in line or ('"tool_result"' in line and any(i in line for i in hands.sent))

    try:
        for _, content in records(transcript, wanted):
            hands.take(content)
    except OSError:
        return None
    return hands


def until_answered(found, read_again, bound):
    deadline = time.monotonic() + bound
    turns = [wait for wait, spent in zip(ANSWER_WAITS, itertools.accumulate(ANSWER_WAITS)) if spent <= bound]

    def answered(last):
        nonlocal found
        found = read_again(deadline) or found
        return not found.unanswered or time.monotonic() >= deadline

    if found.unanswered:
        session_record.waited(answered, turns, time.sleep)
    return found
