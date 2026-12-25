#!/usr/bin/env python3
"""Whether Dan approved the new wording of the verification checks one pull request rewrites
(claude-config#5686). require-verification-run.sh asks, once merge_check.py says the app fails the
base branch's wording and meets the pull request's.

    check-edit-merge.py judge --repo <owner/name> --pr <number> --edits <file> --record-dir <folder>
                              [--transcript <file> --session <id>] [--agent] [--asleep]
        <file> holds [{area, id, old, new}]. Prints {"verdict": "covered"}, or
        {"verdict": "refuse", "reason": <what the session is told>}.
    check-edit-merge.py harvest --record-dir <folder> --transcript <file> --session <id>
        Exit 3, saying why on stderr, when an answer could not be kept.
Exit 0 when judged, 2 when it could not judge, which a caller must refuse on.
"""
import argparse
import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
import picker_answers  # noqa: E402

SOURCE = "check-edit-merge"
YES = "Approve the new wording"
NO = "Do not merge"
RECORD_NAME = "check-edits.jsonl"
CLOSING = "May this pull request merge with the new wording?"
ANSWERS = picker_answers.Answers(SOURCE, YES, NO, RECORD_NAME)


def digest(repo, pr, edits):
    said = [repo.lower(), pr, sorted([e["area"], e["id"], e["old"], e["new"]] for e in edits)]
    return hashlib.sha256(json.dumps(said, ensure_ascii=True).encode("ascii")).hexdigest()


def lines(repo, pr, edits):
    out = ["Pull request #%d in %s rewrites %d verification check%s that the app no longer meets. The app meets the"
           " new wording." % (pr, repo, len(edits), "" if len(edits) == 1 else "s")]
    for e in edits:
        out += ["%s %s before: %s" % (e["area"], e["id"], e["old"]), "%s %s after: %s" % (e["area"], e["id"], e["new"])]
    return out


def ask(shown):
    return {"questions": [{"question": "\n".join(shown), "header": "Check edit", "multiSelect": False,
                           "options": [{"label": YES, "description": "The pull request may merge."},
                                       {"label": NO, "description": "The pull request stays open."}]}]}


def judge(repo, pr, edits, record, transcript=None, session=None, agent=False, asleep=False):
    sha, shown = digest(repo, pr, edits), lines(repo, pr, edits)
    said, unread = ANSWERS.from_transcript(transcript, session)
    notes = ""
    if said and not agent:
        try:
            ANSWERS.keep(record, said, transcript, session)
        except OSError as e:
            notes += " (His answer could not be kept in %s, %s, so the merge helper will not find it.)" % (
                os.path.join(record, RECORD_NAME), e.strerror or type(e).__name__)

    def mine(x):
        return x[:3] == (repo.lower(), pr, sha)

    kept, unbacked = ANSWERS.backed([x for x in ANSWERS.on_record(record) if mine(x)])
    lacks = []
    for answer in [x for x in said if mine(x)] + kept:
        held = [l.strip() for l in answer[3].split("\n")]
        lacks = [l for l in shown if l not in held]
        if not lacks:
            return {"verdict": "covered"}
    if unbacked:
        notes += " (The record holds a line for this wording that is not his answer: %s.)" % "; ".join(unbacked)
    if unread:
        notes += " (An answer was not taken: %s.)" % unread
    if lacks:
        notes += " (He answered, but the question he read did not hold: %s.)" % " / ".join(lacks)
    if asleep:
        return {"verdict": "refuse", "reason": "Dan is asleep, so he is not asked tonight: leave the pull request open and"
                " do not merge it another way." + notes}
    fault, closed = picker_answers.approval().picker_faults([ask(shown), ask(shown + [CLOSING])])
    if fault is not None:
        return {"verdict": "refuse", "reason": "He cannot be asked yet: the wording would not reach him as written (%s)."
                " Shorten the checks, or split the pull request, and run the area again." % fault + notes}
    return {"verdict": "refuse", "reason": "Ask him with AskUserQuestion: one question, the two options \"%s\" and \"%s\","
            " no answers filled in, and metadata %s. The question must hold each of these lines, word for word, on a line"
            " of its own:\n\n%s\n\nThen send this merge again, or start the merge helper again. His answer covers this"
            " wording in this pull request and nothing else. A subagent cannot ask: hand this back to the main session." % (
                YES, NO, json.dumps({"source": SOURCE, "repo": repo, "pr": pr, "sha256": sha}),
                "\n".join(shown + ([CLOSING] if closed is None else []))) + notes}


def main(argv):
    p = argparse.ArgumentParser(prog="check-edit-merge.py")
    p.add_argument("command", choices=("judge", "harvest"))
    for name in ("--repo", "--edits", "--transcript", "--session"):
        p.add_argument(name)
    p.add_argument("--pr", type=int)
    p.add_argument("--record-dir", required=True)
    p.add_argument("--agent", action="store_true")
    p.add_argument("--asleep", action="store_true")
    a = p.parse_args(argv)
    if a.command == "harvest":
        try:
            ANSWERS.keep(a.record_dir, ANSWERS.from_transcript(a.transcript, a.session)[0], a.transcript, a.session)
        except OSError as e:
            sys.stderr.write("%s: %s\n" % (os.path.join(a.record_dir, RECORD_NAME), e.strerror or type(e).__name__))
            return 3
        return 0
    if not (a.repo and a.pr and a.edits):
        p.error("judge needs --repo, --pr and --edits")
    with open(a.edits, encoding="utf-8", errors="strict") as f:
        edits = json.load(f)
    if not edits:
        raise ValueError("no edits to judge")
    print(json.dumps(judge(a.repo, a.pr, edits, a.record_dir, a.transcript, a.session, a.agent, a.asleep)))
    return 0


if __name__ == "__main__":
    try:
        sys.stdout.reconfigure(errors="strict")
        sys.exit(main(sys.argv[1:]))
    except Exception as e:
        sys.stderr.write("check-edit-merge.py could not judge: %s: %s\n" % (type(e).__name__, e))
        sys.exit(2)
