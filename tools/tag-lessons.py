#!/usr/bin/env python3
"""When each lesson can act, which decides whether the PR lessons review can stand in for it
(claude-config#563).

    python3 tools/tag-lessons.py [--index-dir payload] [--batch 120] [--model sonnet]
                                 [--skip-tagged lesson-tags.tsv] [--host H --bands-dir lesson-bands]

Reads every `- Lnnn. ...` line of the LESSONS-INDEX files and asks a reader to tag each one:
  diff     the mistake shows in a branch's diff, so the PR lessons review can catch it;
  design   it acts while planning, before there is code for a review to read;
  operate  it acts while diagnosing, measuring, running commands or making claims in conversation.
The plan's rule: anything no PR review can see (design, operate) stays in the core whatever its rank.

The reader is `claude -p` with hooks off (--settings disableAllHooks; a headless claude otherwise runs
Dan's global hooks, and on 2026-09-24 the end of turn review replaced a reviewer's answer) and with
no tool (--tools ""), since it answers from the lessons in its prompt, and with only the user's own
settings (--setting-sources user). A lesson
missing from an answer is asked again once in a batch of its own; still missing, two different
tags, or a tag outside the three is a REFUSAL naming the lesson, never a default, because a default
here decides whether a lesson loads (L517, L113, L340).

Output: one `Lnnn<TAB>tag` line per lesson, then END; exit 1 with UNTAGGED, BADTAG or CONFLICT lines.
"""
import argparse
import glob
import os
import re
import subprocess
import sys

# No cache left in tools/lib (#2854).
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from lessons_core import band_owner, read_bands  # noqa: E402

LINE = re.compile(r"^- L([0-9]+)\. (.+)$")
ANSWER = re.compile(r"^L([0-9]+)\t(\S+)\s*$")
TAGS = ("diff", "design", "operate")

PROMPT = """You are sorting recorded lessons from past software mistakes by WHEN each one can act.

For each lesson line below, answer with exactly one tag:
- diff: the mistake it describes would be VISIBLE in a code diff, so a reviewer reading a branch's changes could catch it (for example a guard that fails open, a swallowed error, a missing test for a failure path, an unpinned value).
- design: it acts while PLANNING or deciding, before code exists, and a reader of the eventual diff could not tell it was ignored (for example choosing a threshold without measuring, stating data volume first, deciding who a feature is for).
- operate: it acts while diagnosing, measuring, running commands, reading output or making claims in conversation, where there is no diff at all (for example judging a command by its exit code, reproducing a bug before fixing it).
When a lesson plainly fits two, pick the one where it most often decides something.

OUTPUT FORMAT, follow it exactly: one line per lesson, the lesson number, a TAB, the tag, and nothing else at all. For example:
L41\tdiff
Answer every lesson below, once each.

LESSONS:
"""


def lesson_lines(index_dir):
    out = {}
    for path in sorted(glob.glob(os.path.join(index_dir, "LESSONS-INDEX-*.md"))):
        with open(path, encoding="utf-8") as f:
            for line in f:
                m = LINE.match(line.rstrip("\n"))
                if m:
                    out[int(m.group(1))] = m.group(2)
    return out


NOTES = []


def ask(model, batch, timeout):
    """The reader's answer, or "" when it could not give one. A reader past its deadline or one that
    cannot start answers NOTHING, which the caller already turns into an UNTAGGED refusal, rather than
    ending the tool in a traceback (found by the PR lessons review of #575)."""
    body = "\n".join(f"L{n}. {text}" for n, text in batch)
    # The five minute prompt cache (claude-config#1601): the batches run one after another, so each
    # reads back the prefix the last one wrote, and the one hour default would write it at twice the
    # input price where five minutes costs 1.25 times it.
    cmd = ["env", "-u", "CLAUDECODE", "CLAUDE_CODE_PROMPT_CACHE_TTL=5m",
           "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p",
           PROMPT + body, "--model", model, "--settings", '{"disableAllHooks":true}',
           # Only the user's own settings, never those of the folder it is run from, which can
           # name a program Claude Code runs itself (claude-config#4114).
           "--setting-sources", "user",
           # The reader answers from the lessons in its prompt, so it is given no tool at all.
           "--tools", ""]
    try:
        done = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        NOTES.append(f"NOTE the reader timed out after {timeout}s on a batch of {len(batch)} lessons")
        return ""
    except OSError as e:
        NOTES.append(f"NOTE the reader could not start: {e}")
        return ""
    return done.stdout


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--index-dir", default="payload")
    ap.add_argument("--batch", type=int, default=120)
    ap.add_argument("--model", default="sonnet")
    ap.add_argument("--timeout", type=int, default=600)
    # Ask only about the lessons this tags file does not already tag (claude-config#566): what the
    # monthly re-rank names as the remedy when new lessons arrive untagged. A file that is not there is
    # refused, never read as tagging nothing, which would re-ask about every lesson (L320).
    ap.add_argument("--skip-tagged", default="")
    # Ask only about the lessons in this Mac's band (claude-config#566): the daily re-rank job on each
    # Mac tags the lessons that Mac wrote, so two Macs never tag one lesson, never disagree about it,
    # and never write beside each other in the tags files. A host the bands do not name is refused,
    # never read as owning nothing (NOTHING TO TAG for ever) or everything (the other Mac's lessons).
    ap.add_argument("--host", default="")
    ap.add_argument("--bands-dir", default="")
    a = ap.parse_args(argv)
    bands = {}
    if a.host:
        bands = read_bands(a.bands_dir)
        if a.host not in bands:
            print(f"NO BAND: {a.host} holds no lesson band in {a.bands_dir or '(no --bands-dir given)'}, "
                  "so which lessons are its own cannot be told, and nothing was tagged")
            return 1

    lessons = lesson_lines(a.index_dir)
    if not lessons:
        print(f"NO LESSONS: no `- Lnnn.` line in {a.index_dir}/LESSONS-INDEX-*.md")
        return 1
    if a.host:
        lessons = {n: t for n, t in lessons.items() if band_owner(n, bands) == a.host}
        if not lessons:
            # Said before the skip file is read, so a Mac that wrote nothing is never told its
            # lessons are all tagged, which nothing measured (L11).
            print(f"NOTHING TO TAG: {a.host} has written no lesson in {a.index_dir}")
            return 0
    if a.skip_tagged:
        try:
            with open(a.skip_tagged, encoding="utf-8") as f:
                have = {int(m.group(1)) for m in (ANSWER.match(line.strip("\r\n")) for line in f) if m}
        except OSError as e:
            print(f"--skip-tagged {a.skip_tagged} cannot be read ({e}), so nothing was tagged")
            return 1
        lessons = {n: t for n, t in lessons.items() if n not in have}
        if not lessons:
            whose = f"lesson of {a.host}'s " if a.host else "lesson "
            print(f"NOTHING TO TAG: every {whose}is already tagged in {a.skip_tagged}")
            return 0
    tags, problems = {}, []
    items = sorted(lessons.items())

    def absorb(text, asked):
        for line in text.splitlines():
            m = ANSWER.match(line.strip("\r"))
            if not m:
                continue
            n, tag = int(m.group(1)), m.group(2).lower()
            if n not in asked:
                continue
            if tag not in TAGS:
                problems.append(f"BADTAG L{n} {tag}")
                continue
            if n in tags and tags[n] != tag:
                problems.append(f"CONFLICT L{n} {tags[n]} and {tag}")
                continue
            tags[n] = tag

    for i in range(0, len(items), a.batch):
        chunk = items[i:i + a.batch]
        absorb(ask(a.model, chunk, a.timeout), {n for n, _ in chunk})
    missing = [(n, t) for n, t in items if n not in tags]
    if missing:
        absorb(ask(a.model, missing, a.timeout), {n for n, _ in missing})
    for n, _ in items:
        if n not in tags:
            problems.append(f"UNTAGGED L{n}")

    for n, _ in items:
        if n in tags:
            print(f"L{n}\t{tags[n]}")
    for note in NOTES:
        print(note)
    if problems:
        for p in problems:
            print(p)
        return 1
    print(f"END {len(tags)} lessons tagged")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
