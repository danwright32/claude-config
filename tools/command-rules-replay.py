#!/usr/bin/env python3
"""Replay the Bash commands recorded in session transcripts through the rules of
check-command-rules.sh (claude-config#5333), and print what the check would have refused.

    python3 tools/command-rules-replay.py [--root DIR] [--days N] [--hook PATH] [--sample N]
                                          [--examples N]

It prints tallies only, never a command's text or a path, so the output of a run on either Mac can
be posted. --examples N adds up to N recorded commands for each rule, for reading on that Mac and
not for posting: a recorded command can name a repository, a person or a file.

What it reads: every *.jsonl under --root (default ~/.claude/projects) changed in the last --days
days (default 30), and in those every Bash tool call of an assistant record no older than that.
Records are read through payload/hooks/lib/conversation_records.py, which leaves out the records
Claude Code writes that repeat earlier calls. A call is counted once by its id, whichever
transcripts hold it, and is the main session's or an agent's as the first of them says.

How it judges: by payload/hooks/command_rules_gate.py's verdict(), in the folder the record says
the command ran in. Only a command whose text holds one of the words a rule is about is handed to
the judge, so a command that spells such a word with a quote or a backslash inside it is not
replayed, though the hook reads it. A value rg's -r was given is refused when it is there in that
folder today, so a folder removed since the command ran is not found.

Every command the judge refuses is then put to the hook itself, as Claude Code would put it, and
so is every command the judge could not read, since the hook's crude reading decides those, and
one in --sample (default 500) of the commands the judge passed, chosen by the call's id. The hook
and the judge must agree: where the hook refuses fewer of the judge's refusals, refuses a sampled
command the judge passed, or fails, the replay says DISAGREE and exits 1. A command the judge could
not read has no answer of the judge's to agree with, so those are only counted. It also exits 1 when it found no transcript or no
Bash call, since nothing replayed is not a clean result. A flag it does not know is exit 2.
"""
import argparse
import concurrent.futures
import datetime
import hashlib
import importlib.util
import json
import multiprocessing
import os
import re
import subprocess
import sys
import time

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
HOOKS = os.path.join(HERE, "..", "payload", "hooks")
sys.path.insert(0, os.path.join(HOOKS, "lib"))
import transcript_records  # noqa: E402
from conversation_records import conversation_records  # noqa: E402

# A command is handed to the judge only when its text can hold a word a rule is about. Wider than
# the hook's own first test (a word inside a longer one counts here), so it leaves out nothing the
# hook reads but a word cut by quoting.
SCREEN = re.compile(r"auth|rg|stash|open|bbedit|web-guidance")
# One in this many of the commands the judge passed is put to the hook, unless --sample says.
SAMPLE = 500
HOOK_SECONDS = 30

_state = {}


def _judge():
    if "gate" not in _state:
        spec = importlib.util.spec_from_file_location("command_rules_gate", os.path.join(HOOKS, "command_rules_gate.py"))
        gate = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(gate)
        _state["gate"] = gate
    return _state["gate"]


def _start(cutoff, sample):
    _state["cutoff"] = cutoff
    _state["sample"] = sample


def one_file(path):
    """One transcript's Bash calls: every call as (id, agent), and for each call the judge did
    not pass, or that falls in the sample, (id, agent, day, kind, rule, command, folder)."""
    out = {"calls": [], "found": [], "bad": 0, "judged": 0, "unopened": 0}
    cutoff, sample = _state["cutoff"], _state["sample"]
    verdict = _judge().verdict
    try:
        handle = open(path, "rb")
    except OSError:
        out["unopened"] = 1
        return out
    with handle:
        lines = (line for line in handle if b"tool_use" in line and b"Bash" in line)
        bad = []
        for record in conversation_records(lines, bad):
            when = record.get("timestamp") or ""
            if record.get("type") != "assistant" or not isinstance(when, str) or when < cutoff:
                continue
            content = (record.get("message") or {}).get("content")
            if not isinstance(content, list):
                continue
            agent = bool(record.get("isSidechain")) or "/subagents/" in path
            folder = record.get("cwd") if isinstance(record.get("cwd"), str) else ""
            for item in content:
                if not (isinstance(item, dict) and item.get("type") == "tool_use" and item.get("name") == "Bash"):
                    continue
                command = (item.get("input") or {}).get("command") if isinstance(item.get("input"), dict) else None
                if not isinstance(command, str) or not command:
                    continue
                tid = item.get("id") if isinstance(item.get("id"), str) else ""
                out["calls"].append((tid, agent))
                if not SCREEN.search(command):
                    continue
                out["judged"] += 1
                kind, rule, _said = verdict(command, folder)
                if kind == "pass":
                    if int(hashlib.sha1(tid.encode("utf-8", "replace")).hexdigest(), 16) % sample:
                        continue
                    kind = "sampled"
                out["found"].append((tid, agent, when[:10], kind, rule, command, folder))
        out["bad"] = len(bad)
    return out


def hook_refuses(hook, command, folder):
    """True when the hook refuses the command (exit 2), False when it passes it (exit 0), None
    when it did neither."""
    payload = json.dumps({"session_id": "replay", "hook_event_name": "PreToolUse", "tool_name": "Bash",
                          "cwd": folder, "tool_input": {"command": command}})
    try:
        done = subprocess.run(["bash", hook], input=payload.encode("utf-8", "surrogatepass"),
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=HOOK_SECONDS)
    except (OSError, subprocess.SubprocessError):
        return None
    return {0: False, 2: True}.get(done.returncode)


def _one_or_more(text):
    n = int(text)
    if n < 1:
        raise argparse.ArgumentTypeError("must be 1 or more")
    return n


def split(n, of_main):
    return "main session %d, agents %d" % (of_main, n - of_main)


def main(argv):
    parser = argparse.ArgumentParser(description="Replay recorded Bash commands through the rules of "
                                                 "check-command-rules.sh and print tallies.")
    parser.add_argument("--root", default=os.path.join(os.path.expanduser("~"), ".claude", "projects"),
                        help="the folder of session transcripts (default ~/.claude/projects)")
    parser.add_argument("--days", type=float, default=30, help="how many days back to read (default 30)")
    parser.add_argument("--hook", default=os.path.join(HOOKS, "check-command-rules.sh"),
                        help="the hook each refusal is confirmed against (default the one beside the judge)")
    parser.add_argument("--sample", type=_one_or_more, default=SAMPLE,
                        help="put one in N of the commands the judge passed to the hook too (default %d)" % SAMPLE)
    parser.add_argument("--examples", type=int, default=0,
                        help="show up to N recorded commands for each rule: for reading on this Mac, never for posting")
    args = parser.parse_args(argv)

    now = time.time()
    cutoff_at = now - args.days * 86400
    try:
        cutoff = datetime.datetime.fromtimestamp(cutoff_at, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")
    except (OverflowError, OSError, ValueError):
        cutoff_at, cutoff = float("-inf"), "0001-01-01T00:00:00"
    try:
        reading = transcript_records.read(root=args.root, days=None if cutoff_at == float("-inf") else args.days,
                                          now=now, say=None)
        paths, reach = sorted(reading.paths()), reading.statement(name_folders=False)
    except transcript_records.NoRecords:
        paths, reach = [], "there is no folder of session records where --root points"
    print("Replay of the rules of check-command-rules.sh over recorded Bash commands (claude-config#5333)")
    print("window: the last %g days, records from %s UTC on" % (args.days, cutoff))
    print(reach)
    if not paths:
        print("no transcript changed in that window was found under the folder given, so nothing was replayed")
        return 1

    names = [name for name, _ in _judge().RULES]
    seen, calls, of_main, judged, bad, unopened = set(), 0, 0, 0, 0, 0
    found = []
    workers = max(1, min(6, os.cpu_count() or 1, len(paths)))
    with multiprocessing.Pool(workers, _start, (cutoff, args.sample)) as pool:
        for out in pool.imap(one_file, paths, chunksize=8):
            bad += out["bad"]
            judged += out["judged"]
            unopened += out["unopened"]
            mine = set()
            for tid, agent in out["calls"]:
                if tid and tid in seen:
                    continue
                seen.add(tid)
                mine.add(tid)
                calls += 1
                of_main += 0 if agent else 1
            # A call an earlier transcript gave is that transcript's, and one this transcript holds
            # twice is taken once; a call with no id is its own.
            for row in out["found"]:
                if not row[0]:
                    found.append(row)
                elif row[0] in mine:
                    mine.discard(row[0])
                    found.append(row)
    print("transcripts read: %d" % (len(paths) - unopened))
    if unopened:
        print("transcripts that could not be opened: %d" % unopened)
    print("lines that were not JSON: %d (of the lines naming a Bash tool call)" % bad)
    print("Bash calls, once by id: %d (%s)" % (calls, split(calls, of_main)))
    if not calls:
        print("no Bash call was found in that window, so nothing was replayed")
        return 1
    print("handed to the judge, their text holding a word a rule is about: %d (counted in each transcript that "
          "holds the call)" % judged)

    refused = [row for row in found if row[3] == "refuse"]
    unread = [row for row in found if row[3] == "unread"]
    sampled = [row for row in found if row[3] == "sampled"]
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(2, min(8, os.cpu_count() or 2))) as pool:
        answers = list(pool.map(lambda row: hook_refuses(args.hook, row[5], row[6]), refused + unread + sampled))
    of_refused = answers[:len(refused)]
    of_unread = answers[len(refused):len(refused) + len(unread)]
    of_sampled = answers[len(refused) + len(unread):]

    print("refused by a rule: %d (%s)" % (len(refused), split(len(refused), sum(1 for row in refused if not row[1]))))
    for name in names:
        rows = [row for row in refused if row[4] == name]
        print("  %s: %d (%s; on %d days)" % (name, len(rows), split(len(rows), sum(1 for row in rows if not row[1])),
                                             len({row[2] for row in rows})))
    hook_refused = sum(1 for answer in of_refused if answer is True)
    print("the hook refused %d of those %d" % (hook_refused, len(refused)))
    crude = [row for row, answer in zip(unread, of_unread) if answer is True]
    print("could not be read word by word by the judge: %d" % len(unread))
    print("  the hook, by its crude reading, refused %d of those (%s)"
          % (len(crude), split(len(crude), sum(1 for row in crude if not row[1]))))
    hook_passed = sum(1 for answer in of_sampled if answer is False)
    print("the hook passed %d of the %d commands sampled from those the judge passed (one in %d, by the call's id)"
          % (hook_passed, len(sampled), args.sample))
    failed = sum(1 for answer in answers if answer is None)
    if failed:
        print("the hook neither passed nor refused %d of the commands put to it" % failed)

    if args.examples > 0:
        print("")
        print("Examples, for reading on this Mac: do not post these. Each is a recorded command, cut to 300 "
              "characters, and can name a repository, a person or a file.")
        for name, rows in [(name, [row for row in refused if row[4] == name]) for name in names] + [
                ("not read word by word, and refused by the hook's crude reading", crude)]:
            for row in rows[:args.examples]:
                print("  %s [%s, %s]: %s" % (name, "agent" if row[1] else "main session", row[2],
                                            " ".join(row[5].split())[:300]))

    if hook_refused != len(refused) or hook_passed != len(sampled) or failed:
        print("DISAGREE: the hook and the judge do not give the same answers, so one of them is passing or "
              "refusing a command unread; the figures above are not what the check would do")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
