#!/usr/bin/env python3
"""What a pull request does to the lesson entries of payload/LESSONS.md, and whether Dan's answer
in the lesson picker's merge form covers it (claude-config#3343, route 3).

Dan, 2026-11-20, by picker ("Guard the merge (Recommended)"): a pull request that adds or changes
an entry in payload/LESSONS.md, other than by the sync's send, cannot merge until he has answered
the lesson picker for it, and a sweep over many entries gets one question naming the count and the
change. lessons-merge-gate.sh is the gate; this file is its rule, so the rule is written once.

THE ENTRIES. A lessons file is walked as its own reader walks it (claude-sync lesson_entries_render,
the ask before saving mod's lessonLayout): an entry starts at a line matching ENTRY_START and owns
every line down to the next such line or the next "## " heading, the blank lines at its end
dropped; its section is the heading above it. Between the file at the pull request's merge base
and the file at its head, four things are found, and each needs his answer:
  added     a number the head holds and the base does not
  changed   a number in both whose lines differ (spaces and tabs at a line's end are ignored, and
            nothing else: the reader takes an entry's first line and its SHORT line by where a line
            starts, so a rule wrapped another way is another entry to it)
  removed   a number the base holds and the head does not
  moved     the same lines under another section heading (a renamed heading moves every entry
            under it), which changes the index file every session loads it from
Text above the first heading, text under a heading that is no entry's, blank lines between entries
and the order of entries or sections are no entry's change, and are never asked about.

WHAT TIES AN ANSWER TO A CHANGE. One sha256 (digest) over the repository, the pull request's
number and every added, changed, removed and moved entry, lines and sections included. The picker
names it in its metadata, {"source": "lesson-merge", "repo": "<owner/name>", "pr": <number>,
"sha256": "<the digest>"}, and an answer counts only for a merge whose change, read again from
GitHub, gives that same digest. One entry reworded after he answered is another digest.

WHAT HE MUST HAVE READ. The question he answered must hold, each on a line of its own:
  - the facts line (facts): the pull request, and how many entries it adds, changes, removes and
    moves, with their numbers;
  - whenever every added or changed entry's rule and SHORT line fit a picker beside it
    (claude-config#3583): each one's rule after its number, white space folded, and its SHORT line
    word for word, since the SHORT line is what every session loads. Whether they fit is the shared
    picker check's own measure of the question those lines make by themselves, the facts line
    first (lib/picker-check.mjs, which counts rows as mod-kit does, against mod-kit's limits;
    claude-config#3959). No row or column of the dialog is counted here. The same check says
    whether CLOSING fits as a last line beside them: where it does not, the session is told to add
    no line of its own, and the lines and the two answers are the whole question;
  - only when that question is past the dialog's size AND the change is a sweep, the sweep form: a
    line starting CHANGE_LINE, the session's own account of the change. The count and the numbers
    are in the facts line. A sweep is what #3343 counted as one (many): the facts line, rules and
    SHORT lines coming to more than SWEEP_ROWS rows of SWEEP_COLUMNS characters.
Its two answers are MERGE and REFUSE and nothing else. A question missing any of it covers nothing,
and the refusal says which lines it lacked. Where the shared check cannot be run, which form the
question takes is unknown, so no picker is named and no answer covers the change.

AN ENTRY TOO TALL TO SHOW WHOLE GETS NO PICKER (Dan, 2026-11-29, by picker: "Refuse, as main does
(Recommended)"). A question past the dialog's size for a change under a sweep, one entry in letters
two columns wide, say, is not asked as a count: he would be approving text he did not read. No
picker is named, an answer to a count and a summary for it covers nothing, and the refusal says to
reword the entry so it can be shown. So the sweep form is asked only where #3343's gate asked it
too, and never where that gate named no picker.
STILL ASKED AS A COUNT, as #3343 built it: a sweep past the dialog's size, whether it is many
entries or one entry long enough to be a sweep by itself. Its text is not shown to him.

WHERE HIS ANSWER IS READ. As the database apply's is (lib/db-apply-approval.py, answered_asks):
from the session's transcript, a picker of one question that carried no answers of its own, did
not close by itself, was answered exactly MERGE, and that he could read as written (the shared
picker check). merge-when-ready.sh asks the gate with no transcript, so each such answer is also
kept on a record on this Mac, <record>/answers.jsonl, one JSON line holding the repository, the
number, the digest, the question he read, and the transcript and session it was read in; the gate
writes it whenever it runs with a main session's transcript (a subagent's call reads his picker
and writes nothing).

A LINE ON THE RECORD IS A POINTER, NEVER THE ANSWER (claude-config#3583). The record is a file, and
a line can reach a file by an Edit, a Write, a script, an interpreter, a move of a prepared file or
a link put in the folder's place, most of which no tool watcher sees. So no line is believed on its
own word: one counts only when the transcript it names, read again by the same reader, holds the
picker he answered MERGE with that repository, number, digest and question. A line naming no
transcript, one that cannot be read, or one that holds no such answer covers nothing, and the
refusal says a line was found and why it did not count. His answer therefore lasts as long as that
transcript does.
WHAT THIS DOES NOT CLOSE: a transcript is itself a file. A session that writes a picker and an
answer into a transcript file in Claude Code's own shape is believed, here as by a typed merge and
by the database apply. The gate refuses a shell command naming the record's folder and an Edit,
Write, MultiEdit or NotebookEdit of a file in it, as a tripwire and in words that say why.

    lesson-merge.py judge --repo <owner/name> --pr <number> --base <file> --head <file>
                          --record-dir <folder> [--transcript <file> --session <id>] [--agent]
                          [--asleep]
        A file that is not there reads as a lessons file with no entries. Prints one JSON object:
        {"verdict": "untouched"} when no entry is added, changed, removed or moved,
        {"verdict": "covered"} when an answer of his covers the change, else
        {"verdict": "refuse", "reason": <what the session is told>}.
    lesson-merge.py harvest --record-dir <folder> --transcript <file> --session <id>
        Keeps on the record every answer the transcript holds, each with that transcript and
        session. Exit 3, saying why on stderr, when one could not be written.
Exit 0 when judged; 2 when it could not judge, said on stderr, which a caller must refuse on.
"""
import hashlib
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
import picker_answers  # noqa: E402

SOURCE = "lesson-merge"
MERGE = "Merge these lessons"
REFUSE = "Do not merge"
PATH = "payload/LESSONS.md"
ENTRY_START = re.compile(r"^- \*\*(L[0-9]+)\.")
SECTION_START = re.compile(r"^## ")
RULE = re.compile(r"^- \*\*L[0-9]+\.\s*(.*?)\*\*")
# The numbers of one kind are written out up to this many; past it the facts line gives the count
# and the first and last. Chosen, not measured: twelve numbers are about seventy characters.
IDS_SHOWN = 12
# The line of its own a session closes the question with, measured beside the rules and SHORT lines
# to say how much the session may add. Not a line the question must hold, and not counted in
# whether the lines fit.
CLOSING = "May this pull request merge with these lesson entries?"
CHANGE_LINE = "The change: "
CHANGE_MIN = 20
# What #3343 built "a sweep over many entries" as: the facts line, the rules and the SHORT lines
# coming to more than SWEEP_ROWS rows of SWEEP_COLUMNS characters, by a count of characters. Kept as
# the floor under the sweep form, never as the measure of what fits a picker (WHAT HE MUST HAVE READ).
SWEEP_ROWS = 15
SWEEP_COLUMNS = 72
RECORD_NAME = "answers.jsonl"
ANSWERS = picker_answers.Answers(SOURCE, MERGE, REFUSE, RECORD_NAME)


def entries(text):
    """{key: (section, lines)} for a lessons file, in file order. The key is the entry's number,
    and for a number the file holds more than once, the number with which copy it is."""
    found, section, current = [], "", None
    for raw in text.split("\n"):
        line = raw.rstrip(" \t\r")
        start = ENTRY_START.match(line)
        if start or SECTION_START.match(line):
            if current is not None:
                found.append(current)
            current = None
            if start:
                current = [start.group(1), section, [line]]
            else:
                section = line[3:].strip()
        elif current is not None:
            current[2].append(line)
    if current is not None:
        found.append(current)
    out, seen = {}, {}
    for number, sect, lines in found:
        while lines and not lines[-1]:
            lines.pop()
        seen[number] = seen.get(number, 0) + 1
        key = number if seen[number] == 1 else "%s (copy %d)" % (number, seen[number])
        out[key] = (sect, "\n".join(lines))
    return out


def _order(key):
    m = re.match(r"L([0-9]+)", key)
    return (int(m.group(1)) if m else 0, key)


def change(base, head):
    """What the head's file does to the base's entries: the four lists of keys, each in number
    order, with both walks."""
    b, h = entries(base), entries(head)
    return {
        "added": sorted((k for k in h if k not in b), key=_order),
        "changed": sorted((k for k in h if k in b and h[k][1] != b[k][1]), key=_order),
        "removed": sorted((k for k in b if k not in h), key=_order),
        "moved": sorted((k for k in h if k in b and h[k][1] == b[k][1] and h[k][0] != b[k][0]), key=_order),
        "base": b,
        "head": h,
    }


def touches(c):
    return bool(c["added"] or c["changed"] or c["removed"] or c["moved"])


def digest(repo, pr, c):
    b, h = c["base"], c["head"]
    body = {
        "repo": repo.lower(), "pr": int(pr), "path": PATH,
        "added": [[k, h[k][0], h[k][1]] for k in c["added"]],
        "changed": [[k, h[k][0], h[k][1]] for k in c["changed"]],
        "removed": list(c["removed"]),
        "moved": [[k, b[k][0], h[k][0]] for k in c["moved"]],
    }
    text = json.dumps(body, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    # ensure_ascii writes every character, a lone surrogate included, as ASCII, so two different
    # changes are two different texts. "strict" because the digest must be over exactly that text:
    # a character replaced on the way would let two changes share one answer, so it raises instead,
    # and the gate refuses on the exit that follows.
    return hashlib.sha256(text.encode("ascii", "strict")).hexdigest()


def _numbers(keys):
    if len(keys) <= IDS_SHOWN:
        return ", ".join(keys)
    return "between %s and %s" % (keys[0], keys[-1])


def facts(repo, pr, c):
    """The one line that says what the pull request does to the entries, counts and numbers."""
    parts = []
    for kind, word in (("added", "added"), ("changed", "changed"), ("removed", "removed"),
                       ("moved", "moved to another section")):
        keys = c[kind]
        if keys:
            parts.append("%d %s %s (%s)" % (len(keys), "entry" if len(keys) == 1 else "entries", word, _numbers(keys)))
    return "Pull request #%d in %s changes %s: %s." % (int(pr), repo, PATH, ", ".join(parts))


def shown_lines(c):
    """For each added or changed entry, its rule after its number and its SHORT lines."""
    out = []
    for key in sorted(c["added"] + c["changed"], key=_order):
        text = c["head"][key][1]
        flat = " ".join(text.split())
        m = RULE.match(flat)
        rule = m.group(1).strip() if m else " ".join(text.split("\n")[0].split()).lstrip("- ").replace("**", "")
        out.append("%s: %s" % (key, rule))
        out.extend(l.strip() for l in text.split("\n") if l.strip().startswith("SHORT:"))
    return out


def many(lines):
    """Whether these lines are a sweep as #3343 counted one: more than SWEEP_ROWS rows of
    SWEEP_COLUMNS characters."""
    return sum(max(1, -(-len(l) // SWEEP_COLUMNS)) for l in lines) > SWEEP_ROWS


def required(repo, pr, c):
    """(the lines the question must hold, whether it is the sweep form, why Dan would not read the
    lines as written or None, the shared check's measure of the question they make by themselves,
    its measure of that question with CLOSING as its last line or None where CLOSING does not fit
    beside them). Every rule and SHORT line is required whenever the question they make by
    themselves reaches him as written (claude-config#3959); the sweep form is kept for a sweep whose
    question is past the dialog's size, and for nothing else (claude-config#3583). A question past
    that size for fewer lines than a sweep comes back with its fault, so no picker is named for it.
    Raises when the shared check cannot be run: the form is then unknown."""
    first = [facts(repo, pr, c)]
    whole = first + shown_lines(c)
    sizes = []
    fault, closed = picker_answers.approval().picker_faults([_ask(whole), _ask(whole + [CLOSING])], sizes=sizes)
    if fault is not None and len(whole) > 1 and sizes[0]["large"] and many(whole):
        return first, True, None, sizes[0], None
    return whole, False, fault, sizes[0], sizes[1] if closed is None else None


def missing(question, lines, sweep):
    """What of the required lines the question Dan read does not hold, in words."""
    held = [l.strip() for l in question.split("\n")]
    out = ['the line "%s"' % l for l in lines if l not in held]
    if sweep and not any(l.startswith(CHANGE_LINE) and len(l) - len(CHANGE_LINE) >= CHANGE_MIN for l in held):
        out.append('a line starting "%s" that says what the pull request does to those entries' % CHANGE_LINE)
    return out


def _ask(lines):
    """The picker's input whose question is these lines, as the dialog would get it."""
    return {"questions": [{"question": "\n".join(lines), "header": "Lessons", "multiSelect": False,
                           "options": [{"label": MERGE, "description": "The pull request may merge."},
                                       {"label": REFUSE, "description": "The pull request stays open."}]}]}


def _read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8", "replace")
    except FileNotFoundError:
        return ""


def judge(a):
    c = change(_read(a["base"]), _read(a["head"]))
    if not touches(c):
        return {"verdict": "untouched"}
    repo, pr = a["repo"], int(a["pr"])
    sha = digest(repo, pr, c)
    said, unread = ANSWERS.from_transcript(a.get("transcript"), a.get("session"))
    unkept = ""
    if said and not a.get("agent"):
        try:
            ANSWERS.keep(a["record"], said, a["transcript"], a["session"])
        except OSError as e:
            unkept = " (His answer could not be kept on this Mac's record, %s: %s, so the merge helper, which reads the record alone, will not find it.)" % (
                os.path.join(a["record"], RECORD_NAME), e.strerror or type(e).__name__)
    mine = lambda x: x[0] == repo.lower() and x[1] == pr and x[2] == sha
    kept, unbacked = ANSWERS.backed([x for x in ANSWERS.on_record(a["record"]) if mine(x)])
    answers = [x for x in said if mine(x)] + kept
    # A line that is not his answer is said, so a refusal with a line on the record is not read as
    # the record being empty (L11).
    not_his = ""
    if unbacked:
        not_his = (" (This Mac's record holds a line for this change that is not his answer: %s. A line counts only when the "
                   "transcript it names holds the picker he answered, so it covers nothing; claude-config#3583.)" % "; ".join(unbacked))
    # The form the question takes is the shared check's answer. It is asked only when there is an
    # answer to hold to it or a picker to name, so a merge that waits for the night needs no check.
    form = None
    try:
        if answers or not a.get("asleep"):
            form = required(repo, pr, c)
    except Exception as e:
        form = e
    lacks = None
    if answers and not isinstance(form, Exception):
        for answer in answers:
            lacks = missing(answer[3], form[0], form[1])
            if not lacks:
                return {"verdict": "covered"}
    head = ("Refusing to merge PR #%d: it changes lesson entries in %s, which every session on both Macs loads once "
            "this merges, and Dan has not answered the lesson picker for them (claude-config#3343). " % (pr, PATH)) + facts(repo, pr, c)
    if lacks:
        head = ("Refusing to merge PR #%d: Dan answered %s for these lesson entries, but the question he read did not hold %s, "
                "and his answer covers only what he was shown (claude-config#3343). " % (pr, MERGE, "; ".join(lacks))) + facts(repo, pr, c)
    head += not_his
    if a.get("asleep"):
        return {"verdict": "refuse", "reason": head + " Dan is asleep (sleep mode), so he is not asked tonight: this merge waits "
                "for him. Ask nothing, leave the pull request open, and do not merge it another way." + unkept}
    if isinstance(form, Exception):
        return {"verdict": "refuse", "reason": head + " The picker for it cannot be put yet: whether Dan could read its lines as "
                "written could not be checked (%s), and his answer counts only for text he can read. Nothing was merged." % form}
    lines, sweep, fault, size, closed = form
    if fault is not None:
        # Past the dialog's size and under a sweep: said, so a count is not put where the text belongs.
        no_count = ""
        if size["large"]:
            no_count = (" No count and summary is asked in its place: that question is kept for a sweep (more than %d rows of "
                        "%d characters of count line, rules and SHORT lines), and an answer to one does not cover these entries."
                        % (SWEEP_ROWS, SWEEP_COLUMNS))
        return {"verdict": "refuse", "reason": head + " The lesson picker cannot be put for it: a rule or SHORT line of these "
                "entries would not reach Dan as written (%s), and he approves only text he can read.%s Reword that entry on the "
                "branch so it can be shown, or leave the merge to Dan." % (fault, no_count)}
    how = ("\n\nAsk him %s, with AskUserQuestion: one question, the two options \"%s\" and \"%s\", no answers filled in, and "
           "metadata {\"source\": \"%s\", \"repo\": \"%s\", \"pr\": %d, \"sha256\": \"%s\"}. The question must hold each of "
           "these lines, word for word, on a line of its own:\n\n%s\n\n"
           % ("again" if lacks else "once", MERGE, REFUSE, SOURCE, repo, pr, sha, "\n".join(lines)))
    if sweep:
        how += ("It must also hold a line starting \"%s\" that says in plain words what the pull request does to those entries "
                "(at least %d characters). " % (CHANGE_LINE, CHANGE_MIN))
    elif closed is None:
        how += ("These lines fill the question by themselves: %d rows of the %d a question may take in a window %d columns "
                "wide, and %d of its %d UTF-16 code units, which leaves no room for a closing line. Add no line of your own: "
                "the lines and the two options are the whole question, and an answer to a longer question is not taken. "
                % (size["rows"], size["maxRows"], size["columns"], size["units"], size["maxUnits"]))
    else:
        # This measure counted CLOSING as the question's last line, one row of the session's own.
        spare = closed["maxRows"] - closed["rows"] + 1
        how += ("With one closing line of your own these lines take %d rows of the %d a question may take in a window %d "
                "columns wide, so add %s of your own: an answer to a taller question is not taken. "
                % (closed["rows"], closed["maxRows"], closed["columns"],
                   "no more than that one line" if spare <= 1 else "at most %d rows" % spare))
    how += ("Then send this merge again, or start the merge helper again: his answer is read from this session and kept for the "
            "helper. It covers exactly these entries as they are now, so a push that changes one of them is asked about again. "
            "A subagent cannot ask: hand this back to the main session.")
    if unread:
        how += " (An answer was not taken: %s.)" % unread
    return {"verdict": "refuse", "reason": head + how + unkept}


def main(argv):
    if len(argv) < 2 or argv[1] not in ("judge", "harvest"):
        sys.stderr.write("usage: lesson-merge.py judge|harvest ... (see the top of the file)\n")
        return 2
    a, rest = {"agent": False, "asleep": False}, argv[2:]
    names = {"--repo": "repo", "--pr": "pr", "--base": "base", "--head": "head", "--record-dir": "record",
             "--transcript": "transcript", "--session": "session"}
    i = 0
    while i < len(rest):
        if rest[i] in ("--agent", "--asleep"):
            a[rest[i][2:]] = True
            i += 1
        elif rest[i] in names and i + 1 < len(rest):
            a[names[rest[i]]] = rest[i + 1]
            i += 2
        else:
            sys.stderr.write("lesson-merge.py: cannot read the argument %r\n" % rest[i])
            return 2
    if argv[1] == "harvest":
        if not a.get("record") or not a.get("transcript") or not a.get("session"):
            sys.stderr.write("lesson-merge.py harvest: needs --record-dir, --transcript and --session\n")
            return 2
        said, _ = ANSWERS.from_transcript(a["transcript"], a["session"])
        try:
            ANSWERS.keep(a["record"], said, a["transcript"], a["session"])
        except OSError as e:
            sys.stderr.write("%s: %s\n" % (os.path.join(a["record"], RECORD_NAME), e.strerror or type(e).__name__))
            return 3
        return 0
    for need in ("repo", "pr", "base", "head", "record"):
        if not a.get(need):
            sys.stderr.write("lesson-merge.py judge: needs --%s\n" % {"record": "record-dir"}.get(need, need))
            return 2
    if not str(a["pr"]).isdigit():
        sys.stderr.write("lesson-merge.py judge: --pr is not a number\n")
        return 2
    sys.stdout.write(json.dumps(judge(a)) + "\n")
    return 0


if __name__ == "__main__":
    try:
        # stdout carries only the verdict, json.dumps with ensure_ascii, so it is ASCII. "strict"
        # because the gate acts on it: a character that could not be written raises into the exit 2
        # below, which the gate refuses on, rather than a verdict printed with a character changed.
        sys.stdout.reconfigure(errors="strict")
        sys.exit(main(sys.argv))
    except Exception as e:  # never a silent pass: the gate refuses on any exit but 0
        sys.stderr.write("lesson-merge.py could not judge: %s: %s\n" % (type(e).__name__, e))
        sys.exit(2)
