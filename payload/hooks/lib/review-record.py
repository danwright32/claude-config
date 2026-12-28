#!/usr/bin/env python3
"""The end of turn review's record that it was handed to the session, and that Dan answered it.

Usage:
  review-record.py handed   --transcript <path> [--label <text>]
  review-record.py answered [--transcript <path>]
  review-record.py state    --transcript <path>

Why this exists (claude-config#3843). The Goal accomplished box could show before the end of turn
review's picker, where more work gets chosen. Dan, 2026-11-27, on the issue: hold the box "until
the review is answered", and, of how the box is to know, "The review says so itself". So the review
records that it was handed over, its last step records that he answered it (or that it asked him
nothing), and the goal box mod asks `state`. This file is the one owner of that record: the hooks
and the mod run it and never read or write its files themselves, so the writer and the reader
cannot come to keep it differently (L70).

WHO CALLS WHAT.
  handed    lib/review-reason.py, the one place both review hooks build their payload, when the
            instruction it points at is an end of turn review's.
  answered  the session, as the last step of the review (review/session-reflection.md EITHER WAY,
            the one instruction that carries the command: the reflection is handed over in every
            turn the issue review is). With no --transcript it finds the session's transcript by
            CLAUDE_CODE_SESSION_ID, which a Bash call carries, under CLAUDE_TRANSCRIPT_ROOT
            (default ~/.claude/projects).
  state     the goal box mod, before it shows a box. One JSON line on stdout:
            {"state": "none" | "handed" | "answered", "turn": ..., "handed_at": ..., "label": ...}.

WHERE. Two files beside the session's transcript, as the kill switch (`.skip-stop-hooks`) is:
  <transcript>.review-handed.json     {"v": 1, "turn": <key or null>, "id": <fresh>, "at": <epoch s>, "label": ...}
  <transcript>.review-answered.json   {"v": 1, "turn": <key>, "handed": <the id it answers>, "at": <epoch s>}
Beside the transcript so that a suite running the real hooks on a throwaway transcript writes into
its own throwaway folder, by construction (L719), and so the key is the transcript both sides were
already handed. Two files so that no command ever reads a record, changes it and writes it back:
a hand over writes a fresh id, an answer names the id it answers, and a later hand over has a new
id that no earlier answer names. Every write is a whole file written under another name and moved
into place, so two writers at once leave one whole record and a reader never sees half of one.

THE TURN. A record belongs to one turn. The turn's key is the `promptId` of the transcript's
last user line. Measured on a real session's transcript on 2026-11-27: 2481 of 2484 user lines
carried one, it changed at each of 177 prompts (Dan's own, a mod's, a subagent's hand back), and a
Stop hook's feedback line and every tool result carried the id of the turn they belong to.

FAILING. `state` exits 3 with one line on stderr when the record or the transcript cannot be read,
when a hand over is on file and the transcript names no prompt to tell its turn by, or when the
hand over on file names no turn itself: never "none" and never "answered" (L10, L50). `handed` and
`answered` exit 2 with one line on stderr when they could not write or could not find what to
write for.

TIDYING UP. Each hand over removes, from the transcript's folder and without asking, the records
this file wrote for transcripts that are no longer there, and its own temp files more than an hour
old. What it leaves alone, and why, is on `sweep` below.

Seam: CLAUDE_REVIEW_RECORD_MIDWRITE names a command run between the write and the move, for the
suite (test-review-record.sh).
"""
import sys

# First, before anything is loaded by path below: this file loads turn-worked.py from the hooks
# folder, and Python would otherwise leave a compiled copy beside it (test-lib-bytecode-importers.sh).
sys.dont_write_bytecode = True

import argparse
import datetime
import glob
import importlib.util
import json
import os
import re
import stat
import subprocess
import time
import uuid

HANDED_SUFFIX = ".review-handed.json"
ANSWERED_SUFFIX = ".review-answered.json"
# What a session id looks like; anything else never goes into a path. It ends in \Z as the names
# below do: `$` would also pass an id with a line end after it.
SESSION_ID = re.compile(r"^[A-Za-z0-9-]+\Z")
# A temp file a killed writer left is removed once it is this old.
TEMP_MAX_AGE = 3600
# What the tidy up may remove, by name: a record of a transcript (`<name>.jsonl` and one of the two
# suffixes, nothing after), and a temp file exactly as write_record names one (the record's name,
# `.tmp.`, the writer's process id, eight hex digits, nothing after). Each ends in \Z, the end of
# the name: `$` would also match before a line end closing it.
RECORD_NAME = re.compile(r"\.jsonl(?P<suffix>%s|%s)\Z" % (re.escape(HANDED_SUFFIX), re.escape(ANSWERED_SUFFIX)))
TEMP_NAME = re.compile(r"\.jsonl(?:%s|%s)\.tmp\.[0-9]+\.[0-9a-f]{8}\Z" % (re.escape(HANDED_SUFFIX), re.escape(ANSWERED_SUFFIX)))
# No record this file writes comes near this size; a larger file under a record's name is not one.
RECORD_MAX_BYTES = 65536
DANS_KINDS = ("human", "composer", "bridge")
DANS_MARKS = tuple(json.dumps(kind).encode("ascii", errors="strict") for kind in DANS_KINDS)
PLAIN_TURN = re.compile(r"^[A-Za-z0-9_-]+\Z")


class Unreadable(Exception):
    """The record, or the transcript it is keyed by, could not be read."""


def _lines_from_end():
    """turn-worked.py's reader of a transcript from its end, loaded from that file: the review hooks
    read a turn with it, and a second copy here would drift from it (L370)."""
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "turn-worked.py")
    spec = importlib.util.spec_from_file_location("turn_worked", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.lines_from_end


def _main_line(raw):
    try:
        obj = json.loads(raw.decode("utf-8", "replace"))
    except Exception:
        return None
    if not isinstance(obj, dict) or obj.get("isSidechain") is True:
        return None
    return obj


def _main_user_line(raw):
    obj = _main_line(raw)
    return obj if obj is not None and obj.get("type") == "user" else None


def turn_of(transcript):
    """The promptId of the transcript's last user line, or None when no user line carries one."""
    try:
        reader = _lines_from_end()
        with open(transcript, "rb") as f:
            for raw in reader(f, [0]):
                obj = _main_user_line(raw)
                if obj is None:
                    continue
                pid = obj.get("promptId")
                if isinstance(pid, str) and pid:
                    return pid
    except Exception as exc:
        raise Unreadable("the transcript at %s could not be read (%s)" % (transcript, exc))
    return None


def typed_by_dan(obj):
    origin = obj.get("origin")
    return isinstance(origin, dict) and origin.get("kind") in DANS_KINDS


def queued_by_dan(obj):
    attachment = obj.get("attachment")
    return obj.get("type") == "attachment" and isinstance(attachment, dict) and attachment.get("type") == "queued_command" and typed_by_dan(attachment)


def line_time(obj):
    stamp = obj.get("timestamp")
    if not isinstance(stamp, str):
        return None
    try:
        return datetime.datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=datetime.timezone.utc).timestamp()
    except ValueError:
        return None


def typed_after(obj, at):
    typed = line_time(obj)
    return typed is None or typed > at


def untyped_since(transcript, recorded, at):
    marks = DANS_MARKS + (recorded.encode("ascii", errors="strict"),) if PLAIN_TURN.match(recorded) else None
    in_turn = False
    try:
        reader = _lines_from_end()
        with open(transcript, "rb") as f:
            for raw in reader(f, [0]):
                if marks is not None and not any(mark in raw for mark in marks) and not (in_turn and b'"promptId"' in raw):
                    continue
                obj = _main_line(raw)
                if obj is None:
                    continue
                if queued_by_dan(obj):
                    if typed_after(obj, at):
                        return False
                    continue
                if obj.get("type") != "user":
                    continue
                pid = obj.get("promptId")
                if pid == recorded:
                    in_turn = True
                elif in_turn and isinstance(pid, str) and pid:
                    return True
                if typed_by_dan(obj) and (not in_turn or typed_after(obj, at)):
                    return False
    except Exception as exc:
        raise Unreadable("the transcript at %s could not be read (%s)" % (transcript, exc))
    return in_turn


def read_record(path):
    """A record file as a dict, None when it is not there; anything else is Unreadable. A byte that
    is not UTF-8 is refused, never read around: every record is written as ASCII, so the byte is
    damage, and a damaged id read around it is one no answer could name."""
    try:
        with open(path, "r", encoding="utf-8", errors="strict") as f:
            text = f.read()
    except FileNotFoundError:
        return None
    except Exception as exc:
        raise Unreadable("%s could not be read (%s)" % (path, exc))
    try:
        obj = json.loads(text)
    except Exception as exc:
        raise Unreadable("%s does not hold a record (%s)" % (path, exc))
    if not isinstance(obj, dict):
        raise Unreadable("%s does not hold a record (it holds %s)" % (path, type(obj).__name__))
    return obj


def write_record(path, obj):
    """The whole record under another name, then moved into place."""
    temp = "%s.tmp.%d.%s" % (path, os.getpid(), uuid.uuid4().hex[:8])
    try:
        # json.dumps writes ASCII only, so there is nothing here an encoder could refuse.
        with open(temp, "w", encoding="utf-8", errors="strict") as f:
            f.write(json.dumps(obj) + "\n")
            f.flush()
            os.fsync(f.fileno())
        seam = os.environ.get("CLAUDE_REVIEW_RECORD_MIDWRITE")
        if seam:
            subprocess.run([seam, path], check=False)
        os.replace(temp, path)
    except Exception:
        try:
            os.remove(temp)
        except OSError:
            pass
        raise


def _is_number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _holds_a_record(path, size, suffix):
    """Whether a file holds the record this file writes under that suffix: small, one JSON object,
    of the version written here, with that record's own fields (a hand over's id, an answer's hand
    over, each one's time). A file that has gone raises FileNotFoundError, which the tidy up passes
    over. A byte that is not UTF-8 is refused, so such a file is not known to be a record and stays."""
    if size > RECORD_MAX_BYTES:
        return False
    try:
        with open(path, "r", encoding="utf-8", errors="strict") as f:
            obj = json.loads(f.read())
    except FileNotFoundError:
        raise
    except Exception:
        return False
    if not isinstance(obj, dict) or obj.get("v") != 1 or not _is_number(obj.get("at")):
        return False
    return isinstance(obj.get("id" if suffix == HANDED_SUFFIX else "handed"), str)


def sweep(folder):
    """The tidy up. It deletes without asking, so it removes two things only, each held by a case in
    test-review-record.sh: a record this file wrote (by its name AND by what it holds) for a
    transcript that is no longer there, and a temp file named exactly as write_record names one that
    is more than TEMP_MAX_AGE old, which only a killed writer leaves. Everything else stays, with
    nothing said: a younger temp file (a second writer may be about to move it into place), a file
    named nearly so, a file named as a record that holds something else, a folder or a link under a
    record's name, anything in a folder beneath, and the record of a transcript whose name is still
    there as a link pointing at nothing. Where it is in doubt it leaves the file, since a leftover
    costs a few bytes and a wrong removal cannot be undone (L648).

    A file that has gone since the folder was listed is passed over in silence: with two hand overs
    at once the other's writer has moved its temp file into place, or its tidy up has removed the
    same leftover, and gone is what was wanted. Only a file that is there, is this file's to remove
    and could not be removed is said."""
    try:
        names = os.listdir(folder)
    except OSError:
        return
    now = time.time()
    for name in names:
        path = os.path.join(folder, name)
        try:
            info = os.lstat(path)
            if not stat.S_ISREG(info.st_mode):
                continue
            if TEMP_NAME.search(name):
                if now - info.st_mtime > TEMP_MAX_AGE:
                    os.remove(path)
                continue
            named = RECORD_NAME.search(name)
            if not named:
                continue
            transcript = path[: len(path) - len(named.group("suffix"))]
            if not os.path.lexists(transcript) and _holds_a_record(path, info.st_size, named.group("suffix")):
                os.remove(path)
        except FileNotFoundError:
            continue
        except OSError as exc:
            print("review-record: a leftover record file could not be removed (%s)" % exc, file=sys.stderr)


def handed_since_typed(transcript):
    turn = turn_of(transcript)
    handed = read_record(transcript + HANDED_SUFFIX)
    if handed is None:
        return turn, None, False
    hid, at = handed.get("id"), handed.get("at")
    if not isinstance(hid, str) or not hid or isinstance(at, bool) or not isinstance(at, (int, float)):
        raise Unreadable("%s does not hold a hand over (no id or no time)" % (transcript + HANDED_SUFFIX))
    if turn is None:
        raise Unreadable(
            "a review was handed over, but the transcript at %s names no prompt id on its user lines, "
            "so which turn the hand over belongs to cannot be told" % transcript
        )
    # A hand over with no usable turn (written while the transcript named no prompt, or damaged) is
    # never taken for one of an earlier turn, which would read as none with nothing said. Which turn
    # it belongs to cannot be told, so it stays unread until the next hand over replaces it.
    recorded = handed.get("turn")
    if not isinstance(recorded, str) or not recorded:
        raise Unreadable(
            "%s holds a hand over that names no turn, so whether it was handed over in this turn cannot "
            "be told; the next hand over replaces it" % (transcript + HANDED_SUFFIX)
        )
    if recorded == turn:
        return turn, handed, False
    if untyped_since(transcript, recorded, at):
        return turn, handed, True
    return turn, None, False


def record_handed(transcript, label=""):
    """Records that a review was handed to the session whose transcript this is. Returns the turn's
    key, None when the transcript names no prompt (the hand over is then on file with no turn, and
    `state` says it cannot be read). Raises, naming the file and why, when it could not be written.
    lib/review-reason.py calls this in its own process; the `handed` command is the same call."""
    if not transcript:
        raise ValueError("no transcript was named, so there is no session to record the hand over for")
    path = transcript + HANDED_SUFFIX
    try:
        turn = turn_of(transcript)
        write_record(path, {"v": 1, "turn": turn, "id": uuid.uuid4().hex, "at": time.time(), "label": label or ""})
    except Exception as exc:
        raise RuntimeError("the hand over could not be written to %s (%s)" % (path, exc))
    sweep(os.path.dirname(os.path.abspath(transcript)))
    return turn


def cmd_handed(args):
    try:
        turn = record_handed(args.transcript, args.label)
    except Exception as exc:
        print("review-record: %s" % exc, file=sys.stderr)
        return 2
    if turn is None:
        print("review-record: the transcript names no prompt id, so the hand over is on file with no turn", file=sys.stderr)
    return 0


def transcripts_of_session():
    """The transcripts Claude Code keeps under this session's id, or (None, why)."""
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID") or ""
    if not sid:
        return None, "no --transcript was given and CLAUDE_CODE_SESSION_ID is not set, so which session's review was answered is not known"
    if not SESSION_ID.match(sid):
        return None, "CLAUDE_CODE_SESSION_ID is not a session id (%r)" % sid
    root = os.environ.get("CLAUDE_TRANSCRIPT_ROOT") or os.path.expanduser("~/.claude/projects")
    found = sorted(glob.glob(os.path.join(glob.escape(root), "*", sid + ".jsonl")))
    if not found:
        return None, "no transcript for session %s was found under %s" % (sid, root)
    return found, ""


def cmd_answered(args):
    if args.transcript:
        found = [args.transcript]
    else:
        found, why = transcripts_of_session()
        if found is None:
            print("review-record: the answer could not be recorded: %s." % why, file=sys.stderr)
            return 2
    marked = 0
    marked_earlier = 0
    failed = 0
    for transcript in found:
        try:
            turn, handed, is_earlier = handed_since_typed(transcript)
            if handed is None:
                continue
            write_record(transcript + ANSWERED_SUFFIX, {"v": 1, "turn": turn, "handed": handed["id"], "at": time.time()})
            marked += 1
            marked_earlier += 1 if is_earlier else 0
        except Exception as exc:
            failed += 1
            print("review-record: the answer could not be recorded beside %s (%s)" % (transcript, exc), file=sys.stderr)
    if failed:
        return 2
    if marked_earlier:
        print(
            "Recorded: the end of turn review handed over in an earlier turn, the newest since Dan last typed, is answered. "
            "The Goal accomplished box no longer waits for it. A review handed over for this turn still needs its own answer."
        )
    elif marked:
        print("Recorded: the end of turn review handed over this turn is answered. The Goal accomplished box no longer waits for it.")
    else:
        print("Nothing to mark: no end of turn review is on record as handed over since Dan last typed.")
    return 0


def cmd_state(args):
    if not args.transcript:
        print("review-record: state needs --transcript", file=sys.stderr)
        return 3
    try:
        turn, handed, is_earlier = handed_since_typed(args.transcript)
        if handed is None:
            print(json.dumps({"state": "none", "turn": turn}))
            return 0
        answered = read_record(args.transcript + ANSWERED_SUFFIX)
        if answered is not None and not isinstance(answered.get("handed"), str):
            raise Unreadable("%s does not hold an answer (it names no hand over)" % (args.transcript + ANSWERED_SUFFIX))
        is_answered = answered is not None and answered.get("handed") == handed["id"]
        said = "answered" if is_answered else "handed"
        if is_earlier:
            print(json.dumps({"state": "none", "turn": turn, "earlier": said, "earlier_at": handed["at"]}))
            return 0
        print(json.dumps({"state": said, "turn": turn, "handed_at": handed["at"], "label": handed.get("label") if isinstance(handed.get("label"), str) else ""}))
        return 0
    except Unreadable as exc:
        print("review-record: %s" % exc, file=sys.stderr)
        return 3
    except Exception as exc:
        print("review-record: the review's record could not be read (%s)" % exc, file=sys.stderr)
        return 3


def main():
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("command", choices=["handed", "answered", "state"])
    ap.add_argument("--transcript", default="")
    ap.add_argument("--label", default="")
    args = ap.parse_args()
    return {"handed": cmd_handed, "answered": cmd_answered, "state": cmd_state}[args.command](args)


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main())
