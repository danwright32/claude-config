#!/usr/bin/env python3
"""sleep-report.py: the night's sleep report and the notes it is built from (claude-config#835).

Sleep mode keeps one record for the whole Mac (~/.claude/state/sleep/current.json, phase 1, #840)
and one notes file per sleep beside it, notes/<generation>.jsonl: one JSON object per line, only
ever appended to. The report, written in reports/<generation>/ under the name the record gives in
`report` (or each session's .path names), is DERIVED from the record and the notes, never edited
in place, so any session can render it at any moment: the append is lockless, and renders take
turns under a short lock with a deadline, so the
last to render read every note before it (#909). It is rendered after every note, best
effort, and once more at wake, when it also reads GitHub for what was really done.

Since #1287 (Dan, 2026-10-17: "One file per session. Even if multiple sessions are working on the
same project.") a record carrying `reportsPerSession` gets one report per session with news instead:
each session names its own file in reports/<generation>/<session>.path beside the notes, and every
render writes each, the session's own notes with the whole Mac's kinds (MAC_WIDE: the start and end,
the overnight check, limits and usage) and the sessions gone quiet, read from every note. A record
without it keeps the one report its `report` names.

Every report is written in the night's own folder, reports/<generation>/ beside the notes, under the
name recorded for it, wherever the recorded path points (#4613: Dan, 2026-12-07, "I literally never
need to read this", so nothing is written to ~/Downloads, where a night begun before then named its
reports). Every render also writes the whole night's report, every session's notes in one, to
notes/<generation>.report.md: the session that ends the night reads it at wake and puts to Dan only
what in it needs him (hooks/wake.ts, morningPrompt's judge).

Whether the Mac is asleep is never judged here. That is the one predicate in lib/sleep.sh and
mods/scope-modes/hooks/sleep.ts; this script is handed a record and writes for it. Its callers:

  start   --record PATH --by SESSION     at /sleep: a start note naming the power state, then the
                                         report, so it exists from the first minute (L10). A report
                                         that cannot be written fails, said.
  note    --record PATH --line JSON      one note, appended in one write in append mode, then the
                                         report again best effort. The note is the record of what
                                         happened, so a render failure after it is said on stderr
                                         and still exits 0, so nobody writes the note twice.
  render  --record PATH [--final]        the report again. --final is the wake render: done read
                                         from GitHub between sleep's start and its end (the woke or
                                         limit note; with neither, the render's own moment, never
                                         past the record's until, #1167), sessions and claims that
                                         went quiet flagged.

Every render also writes notes/<generation>.needs.json beside the notes (#1665): the rows of the
whole night's Needs a look and Parked and failed, from the same build that wrote the report, and
`final` true only from the wake render.

Every other phase writes through sleep_note in lib/sleep.sh, never this file's notes directly.

A note is an object with a `kind` (a plain lowercase word); the writer adds `v`, `generation` and,
when the caller gave none, `at` (ms since the epoch, stamped at write time, L37). The kinds the
report knows, and the fields each holds (every other field is kept, and shown nowhere). A few are
kept for whoever reads the notes file and never read here: attempts, state, limit, steps, the tool
and text of redone, and the text of stopped and filed.

  start      power                          written here at /sleep
  claim      repo, issue, attempts          a worker took an issue (phase 5; written by sleep-queue.sh)
  released   repo, issue, state, text?      a claim given back, free or unstarted (sleep-queue.sh)
  done       repo, issue?, pr?, text,       finished; checked against GitHub at wake, so the
             replaces?                      writer refuses one without an owner/name repo and
                                            a pr or issue (#2011); replaces is the kind, parked or
                                            failed, of its session's earlier end for the issue,
                                            which is then not listed (#1119)
  parked     repo, issue, branch?, text,    set aside with why (phase 8: 2 hours or 2 attempts);
             driver?, cwd?                  one the driver wrote (driver true) is not listed once
                                            the same session notes the issue done (#3276)
  failed     repo?, issue?, text, driver?,  could not be done (a refusal, an error), driver as for
             cwd?                           parked; a refusal by auto mode's check, as scope modes notes it, also has tool,
                                            reason (as given), noVerdict (true when the check gave
                                            none), toolUseId, what (the command or file) and read
                                            (true when the call only reads) (#3158); its session's
                                            claims and their ends say which issues it fell on (#3223)
  redone     tool, redoes, text             a call refused with no verdict was sent again unchanged
                                            and ran: redoes lists the toolUseIds it made good (#3158)
  question   repo, issue, text, options,    something only Dan can answer, asked before bed in a
             recommended, reason,           dialog, so a question mark ends text or one of its
             preference?, why?, cwd?,       sentences, options are at least two answers that
             questions?                     each say what picking it does (#1771), and
                                            recommended names the best of them
                                            with reason as one line of why, or preference is true
                                            when the choice is only his (#4734); all required
                                            unless the note says why the before bed round left
                                            it; or cwd, questions (a list), as scope modes notes a
                                            refused question (#841)
  save       files, rule, text?             a save ask before saving held for Dan (#841); text is
                                            shown where there is no rule
  issue      repo, title, priority?, labels?, milestone?, text
                                            a proposed issue (nothing is filed overnight): priority
                                            p0 to p4, labels a list (#837)
  lesson     text                           a proposed lesson, the rule word for word: offered
                                            at wake in the durable lesson picker (#837)
  finding    repo?, text                    anything else noticed
  progress   text                           a step done toward a goal that names no issue, which
                                            has no claim whose commits could show it (#1242)
  heartbeat  repo?, issue?, usage?          each pass of the overnight driver (phase 8)
  wait       minutes, error?, text?         each rate limit or overload wait (#844)
  usage      usage                          a reading taken at report time
  stopped    text                           a worker that stopped on purpose (queue empty, cap)
  woke, limit  reason?                      how the night ended (written by the scope modes mod)
  outward    text, about?                   the overnight check (#834): something done overnight
                                            that the ban list exists to stop, read from GitHub;
                                            about is the owner/name repository the row is about
  filed      repo, issue, text              the overnight check (#3273): an issue filed overnight
                                            with every required field, in a repository worked
                                            tonight, with no open twin; said in one line under
                                            Done, never put to Dan (text is its title)
  unmeasured text, limit?, about?           the overnight check: a read it could not make, with
                                            about as for outward; a stop
                                            at its time limit is one such note, said once, whose
                                            limit keeps where it stopped as data: part, parts,
                                            partName, last {part, step, ms}, next, elapsedMs,
                                            limitMs, slowest (its three slowest reads, each
                                            {part, step, ms}), pages of events read for a stop
                                            in part 2, and done and total repositories in a part
                                            read one repository at a time (#3240); its text says
                                            the same values
  checked    text, steps?                   the overnight check: one line of what it read and left
                                            out as healthy, written every time it runs (#2766), so
                                            a final report with no note of the check at all says
                                            the check did not run; steps is each GitHub read it
                                            made, {part, step, ms}, so its limit can be set from
                                            real nights (#3240)

`by` is the session id that wrote it, stamped by the writer when the caller gave none from the
local session id (CLAUDE_CODE_SESSION_ID), the id the record names its workers by (#1167). `link`, stamped by the writer when the caller gave none, is
the claude.ai session link of the session writing it (CLAUDE_CODE_BRIDGE_SESSION_ID), so what that
session's subagents merge is credited to it at wake (#1159). `usage` is {costUsd?, rateLimits?:
[{kind, percentUsed, resetsAt?}]}, as $.session.usage() reads it. `by`, `at`, `link`, `usage`, `repo`, `issue`, `pr` and `cwd` are read on a
note of any kind: `repo` with `issue` or `pr` says that a session accounts for that close or merge.
A note of a kind not listed is shown under Other notes.

Seams for tests: SLEEP_REPORT_NOW_MS stands in for the clock, SLEEP_REPORT_GH_TOTAL_S for the
time GitHub's reads may take together, SLEEP_REPORT_LOCK_S for how long a render waits its turn;
SLEEP_REPORT_PAUSE holds a render between reading the notes and replacing the report until a `go`
file is in that folder, and SLEEP_REPORT_MARKS names a folder each render drops a marker in as it
pauses or waits (#909); pmset and gh are found on PATH.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import repo_slug  # noqa: E402

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover: python older than 3.9
    ZoneInfo = None

ET = ZoneInfo("America/New_York") if ZoneInfo else None
SILENT_MS = 30 * 60 * 1000
GH_LIMIT = 200
GH_TIMEOUT_S = 15
# All of GitHub's reads at wake together, inside the 90 seconds the scope modes mod gives the run: wake waits on it.
_total = os.environ.get("SLEEP_REPORT_GH_TOTAL_S", "")
GH_TOTAL_S = int(_total) if _total.isdigit() else 60
KIND = re.compile(r"^[a-z][a-z-]{0,31}$")
REPO = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
# A session as a pull request names it (#1159): the claude.ai link the harness ends every body
# with, or the local line lib/claude-session-line.sh writes when there is no link; and a claim's
# own branch, as sleep-queue.sh names it.
SESSION_ID = re.compile(r"^session_[A-Za-z0-9]+$")
SESSION_LINK = re.compile(r"claude\.ai/code/(session_[A-Za-z0-9]+)")
UUID = r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
LOCAL_ID = re.compile(r"^%s$" % UUID)
SESSION_LOCAL = re.compile(r"Claude-Session: local (%s)" % UUID)


def claim_branch(issue):
    """The branch sleep-queue.sh makes for the worktree of a claim on an issue (sleep_worktree).
    A merged PR is matched to a claim by this name, never by reading a number out of its branch,
    which is mod-kit's one reader's work (#1475)."""
    return "sleep/%d" % issue


ENDED = ("woke", "limit")
TERMINAL = ("done", "parked", "failed")
KNOWN = ("start", "claim", "released", "done", "parked", "failed", "question", "issue", "lesson", "finding",
         "heartbeat", "wait", "usage", "stopped", "save", "outward", "unmeasured", "checked", "progress", "redone",
         "filed", "confirmation") + ENDED
# How long an issue may be worked in a night before the overnight driver parks it: driver.ts
# LIMITS.stuckMs, which test-sleep-report.sh reads beside this so the two cannot drift apart (#3276).
STUCK_HOURS = 2
STUCK_MS = STUCK_HOURS * 3600 * 1000
# The notes the overnight check writes (#834, #2766): with none of them, a final report says it did not run.
CHECK_KINDS = ("outward", "unmeasured", "checked", "filed")
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]


class Refused(Exception):
    """A request this script will not carry out, said to the caller as itself."""


def now_ms():
    v = os.environ.get("SLEEP_REPORT_NOW_MS", "")
    return int(v) if v.isdigit() else int(time.time() * 1000)


def num(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool)


def et(ms):
    if ET is None:
        raise Refused("this python has no zoneinfo, so no time can be given in ET")
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).astimezone(ET)


def et_time(ms):
    """2:14 AM ET"""
    d = et(ms)
    h = d.hour % 12 or 12
    return "%d:%02d %s ET" % (h, d.minute, "AM" if d.hour < 12 else "PM")


def et_when(ms):
    """11:42 PM ET on Wed Oct 7, as the scope modes mod's etWhen says it."""
    d = et(ms)
    return "%s on %s %s %d" % (et_time(ms), DAYS[d.weekday()], MONTHS[d.month - 1], d.day)


def night_title(night):
    try:
        d = datetime.strptime(night, "%Y-%m-%d")
    except (TypeError, ValueError):
        return str(night)
    return "%s %s %d" % (DAYS[d.weekday()], MONTHS[d.month - 1], d.day)


def short(sid):
    return str(sid)[:8] if sid else "a session that did not say"


def minutes(ms):
    m = int(round(ms / 60000))
    if m < 120:
        return "%d minute%s" % (m, "" if m == 1 else "s")
    return "%dh %02dm" % (m // 60, m % 60)


def iso(ms):
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_iso(s):
    """Any ISO 8601 time with a zone (Z, an offset, fractional seconds); None for anything else."""
    if not isinstance(s, str):
        return None
    try:
        d = datetime.fromisoformat(s[:-1] + "+00:00" if s.endswith("Z") else s)
    except ValueError:
        return None
    return int(d.timestamp() * 1000) if d.tzinfo is not None else None


# ---- the record and the notes ----

def load_record(path):
    try:
        with open(path, errors="replace") as fh:
            r = json.load(fh)
    except OSError as e:
        raise Refused("the sleep record could not be read (%s)" % e)
    except ValueError:
        raise Refused("the sleep record is not JSON")
    if not isinstance(r, dict):
        raise Refused("the sleep record is not a record")
    missing = [k for k, ok in (("generation", isinstance(r.get("generation"), str) and r.get("generation")),
                               ("since", num(r.get("since"))),
                               ("report", isinstance(r.get("report"), str) and r.get("report")))
               if not ok]
    if missing:
        raise Refused("the sleep record has no %s, so no report can be written for it" % ", no ".join(missing))
    return r


def notes_path(record_path, record):
    d = os.path.dirname(os.path.abspath(record_path))
    if os.path.basename(d) == "ended":
        d = os.path.dirname(d)
    return os.path.join(d, "notes", re.sub(r"[^\w.-]", "_", record["generation"]) + ".jsonl")


def read_notes(path):
    """The notes in the order written, and how many lines could not be read (counted, never dropped silently)."""
    notes, bad = [], 0
    try:
        with open(path, errors="replace") as fh:
            lines = fh.read().splitlines()
    except FileNotFoundError:
        return notes, bad
    for line in lines:
        if not line.strip():
            continue
        try:
            j = json.loads(line)
        except ValueError:
            bad += 1
            continue
        if isinstance(j, dict) and isinstance(j.get("kind"), str):
            # A number field holding a list or object (written before the writer refused one) is
            # kept as its text, so it is flagged as not a number rather than breaking the report.
            for k in ("pr", "issue", "repo"):
                if isinstance(j.get(k), (list, dict)):
                    j[k] = json.dumps(j[k])
            notes.append(j)
        else:
            bad += 1
    return notes, bad


# ---- what a bedtime question needs (#4734) ----
# A question asked before bed must be one Dan can answer there: a question mark ends it or one of
# its sentences, at least two answers each say what picking it does, and the answer the session
# thinks best is named as recommended with one line of why; or, where the choice is only his
# preference, preference is true in its place. The before bed picker refuses to ask a noted one
# that is not (questionFaults in mods/scope-modes/hooks/bedtime.ts); the two are held to one set of
# cases, BEDTIME_QUESTION_FIXTURES in mods/scope-modes/tests/night-question-fixtures.ts, run by
# test-sleep-report.sh and the mod's own suite, so change both or neither.

# A question mark ending a sentence: past any quote, bracket, bold, italic or code mark closing
# around it and one mark of punctuation after those ("Keep it?: two reports read it"), then a space
# or the end. One inside a web address ends nothing.
QUESTION_END = re.compile("\\?[\"'\u201d\u2019)\\]*_~`]*[:,.;!]?(?:\\s|$)")


def plain_answer(o):
    """An answer's own words: spacing collapsed and any (Recommended) label taken off."""
    return re.sub(r"\s*\(recommended\)$", "", " ".join(o.split()), flags=re.I)


def _answers(note):
    options = note.get("options")
    out = []
    for o in options if isinstance(options, list) else []:
        a = plain_answer(o) if isinstance(o, str) else ""
        if a and a not in out:
            out.append(a)
    return out


def bedtime_question_faults(note):
    """Every fault a question about an issue has, in the order the shared cases list them."""
    faults = []
    text = note.get("text")
    if not QUESTION_END.search(" ".join(text.split()) if isinstance(text, str) else ""):
        faults.append("not-a-question")
    answers = _answers(note)
    if len(answers) < 2:
        faults.append("too-few-answers")
    # One word cannot say what picking it does: "Yes", "5".
    if any(len(a.split(" ")) < 2 for a in answers):
        faults.append("answer-says-nothing")
    rec = note.get("recommended")
    rec = plain_answer(rec) if isinstance(rec, str) else ""
    preference = note.get("preference") is True
    if rec and preference:
        faults.append("recommendation-and-preference")
    elif not rec and not preference:
        faults.append("no-recommendation")
    if rec:
        if rec not in answers:
            faults.append("recommended-not-an-answer")
        reason = note.get("reason")
        reason = reason.strip() if isinstance(reason, str) else ""
        if not reason:
            faults.append("no-reason")
        elif "\n" in reason or "\r" in reason:
            faults.append("reason-not-one-line")
    return faults


def fault_said(fault, note):
    """A fault as the writing session reads it, naming the field to fix."""
    if fault == "not-a-question":
        return "its text must ask Dan to choose, with a question mark ending it or one of its sentences (information that asks nothing is kind finding)"
    if fault == "too-few-answers":
        return "options must hold at least two answers Dan can pick, got %s" % json.dumps(note.get("options"))
    if fault == "answer-says-nothing":
        bare = [a for a in _answers(note) if len(a.split(" ")) < 2]
        return "each answer must say what happens if Dan picks it, and %s %s" % (", ".join(json.dumps(a) for a in bare), "does not" if len(bare) == 1 else "do not")
    if fault == "recommendation-and-preference":
        return "it sets both recommended and preference; give one or the other"
    if fault == "no-recommendation":
        return "recommended must name the answer you think best, with reason as one line of why, or set preference as true when the choice is only Dan's preference"
    if fault == "recommended-not-an-answer":
        return "recommended must be one of the options word for word, got %s" % json.dumps(note.get("recommended"))
    if fault == "no-reason":
        return "reason must say in one line why the recommended answer is best"
    return "reason must be one line"


# ---- what an Open questions line is (#5177) ----
# An open item of an issue's Open questions section is read for what it is before /sleep asks any:
# a line saying there are none, a decision already made, a question, or else a statement. /sleep
# passes over the first, checks a decision off and asks only a question (lineKind in
# mods/scope-modes/hooks/bedtime.ts), and the filing gate refuses a new issue's decision or
# statement (issue_field_gate.py, which asks here). The two are held to one set of cases,
# OPEN_LINE_FIXTURES in mods/scope-modes/tests/night-question-fixtures.ts, run by
# test-sleep-report.sh and the mod's own suite, so change both or neither.

# A decision has a sentence that opens "Decided by" or "Decided:", past any bold or code mark or
# opening bracket: the line's first, or one after the question it settled. The words inside a
# sentence ("It was decided by the review") open none.
DECIDED_LINE = re.compile("(?:^|[?.!][\"'\u201d\u2019)\\]*_~`]*\\s)[*_~`(\\[]*decided[*_~`]*(?:\\s+by\\b|\\s*:)", re.I | re.A)
# A line saying there are no open questions opens None, N/A or No open questions, past the same
# marks, and asks nothing. "None of the three caps is measured." states something, and so does any
# other line that only opens No or Nothing.
NONE_OPENS = re.compile(r"^[*_~`(\[]*(?:none(?!\s+of\b)|n/a|no\s+(?:open\s+)?questions)(?![\w-])", re.I | re.A)


def open_line_kind(words, item=None):
    """What an open item is: "none", "decision", "question" or "statement". `words` is the item
    without the choices and the recommendation it names; `item` is the whole line, which a decision
    is looked for in, since one may be written after the recommendation."""
    w = " ".join(words.split()) if isinstance(words, str) else ""
    whole = " ".join(item.split()) if isinstance(item, str) else w
    if NONE_OPENS.match(w) and not QUESTION_END.search(w):
        return "none"
    if DECIDED_LINE.search(whole):
        return "decision"
    return "question" if QUESTION_END.search(w) else "statement"


def append_note(record_path, record, line):
    try:
        note = json.loads(line)
    except ValueError:
        raise Refused("the note is not JSON")
    if not isinstance(note, dict):
        raise Refused("the note is not an object")
    kind = note.get("kind")
    if not isinstance(kind, str) or not KIND.match(kind):
        raise Refused("the note's kind must be a plain lowercase word, got %s" % json.dumps(kind))
    for k in ("pr", "issue"):
        v = note.get(k)
        if v is not None and (isinstance(v, bool) or not isinstance(v, int) or v <= 0):
            raise Refused("the note's %s must be a number, got %s" % (k, json.dumps(v)))
    if note.get("repo") is not None and not isinstance(note["repo"], str):
        raise Refused("the note's repo must be owner/name text, got %s" % json.dumps(note["repo"]))
    # A done note is what credits a merge or a close at wake, checked against GitHub by its repo and
    # number (#2011: a night's 8 merges and 9 closes, noted as progress, were all called unaccounted).
    # So one GitHub cannot be asked about is refused here, while the session can still write it whole;
    # a line already on disk without them is still shown at wake, as unchecked.
    if kind == "done" and not (isinstance(note.get("repo"), str) and REPO.match(note["repo"])
                               and (note.get("pr") is not None or note.get("issue") is not None)):
        raise Refused("a done note must name repo as owner/name and the pr or issue it finished, so it can be checked against GitHub; a step that finished neither is kind progress")
    # A question about an issue is asked before bed in a dialog (#1771, #4734), so it must be one Dan
    # can answer there: see bedtime_question_faults. The one exempt is the before bed round's own
    # record of a question it left, which carries `why` and whatever the question had, since an older
    # note had less; the round, in scope-modes' register.ts, is its reviewer.
    why = note.get("why")
    if kind == "question" and note.get("issue") is not None and not (isinstance(why, str) and why.strip()):
        faults = bedtime_question_faults(note)
        if faults:
            raise Refused("a question about an issue is asked before bed, so it was not written: %s" % "; ".join(fault_said(f, note) for f in faults))
    note["v"] = 1
    note["generation"] = record["generation"]
    # The claude.ai link of the session writing the note, from the environment Claude Code gives its
    # tool calls (as lib/claude-session-line.sh reads it): its subagents' pull requests carry the
    # same link in their bodies, so at wake what they merged is credited to this session (#1159).
    bridge = os.environ.get("CLAUDE_CODE_BRIDGE_SESSION_ID", "")
    if note.get("link") is None and SESSION_ID.match(bridge):
        note["link"] = bridge
    # And its local id as `by`, the id the record names its workers by, when the caller gave none,
    # so a worker whose notes named nobody is still heard from (#1167). A `by` the caller gave is
    # never replaced, and a value not of a local id's shape is never stamped.
    local = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if note.get("by") is None and LOCAL_ID.match(local):
        note["by"] = local
    if note.get("at") is None:
        note["at"] = now_ms()
    elif not (num(note["at"]) and 0 <= note["at"] < 1e14):
        # A time no clock gives would break every later render of the night, so it is refused here.
        raise Refused("the note's at must be ms since the epoch, got %s" % json.dumps(note["at"]))
    data = (json.dumps(note, separators=(",", ":"), ensure_ascii=False) + "\n").encode("utf-8", "replace")
    path = notes_path(record_path, record)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    # One write in append mode: every writer's line lands whole after the others, with no lock.
    fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    try:
        if os.write(fd, data) != len(data):
            raise Refused("the note was cut short while being written to %s" % path)
    finally:
        os.close(fd)
    return note


# ---- what the night did, read outside the notes ----

def read_power():
    try:
        p = subprocess.run(["pmset", "-g", "batt"], capture_output=True, text=True, timeout=10, errors="replace")
    except (OSError, subprocess.SubprocessError) as e:
        return "power unknown (%s)" % e
    if p.returncode != 0:
        return "power unknown (%s)" % ((p.stderr or p.stdout).strip() or "pmset exited %d" % p.returncode)
    if "'AC Power'" in p.stdout:
        return "on AC power"
    if "'Battery Power'" in p.stdout:
        m = re.search(r"(\d+)%", p.stdout)
        return "on battery (%s%%)" % m.group(1) if m else "on battery"
    first = p.stdout.strip().splitlines()[0] if p.stdout.strip() else "pmset said nothing"
    return "power unknown (%s)" % first


def night_end(record, notes, now):
    """When the night ended, as (ms, the note that says so or None), the one bound every reading of
    the night ends at (#1167): the woke or limit note; with neither, this moment, but never past the
    record's until, when the night ends by itself. Without it a render after wake took the day's
    merges for the night's (PR #1127, merged 8:32 AM ET after wake, listed under the night of
    2026-10-12)."""
    ended = [n for n in notes if n["kind"] in ENDED and num(n.get("at"))]
    if ended:
        return ended[-1]["at"], ended[-1]
    until = record.get("until")
    return (min(now, until) if num(until) else now), None


def gh_list(repo, what, since, until, deadline):
    """Merged PRs or closed issues in a repo between sleep's start and the night's end:
    (items, None) or (None, why)."""
    left = int(deadline - time.monotonic())
    if left <= 0:
        return None, "the report ran out of its %d seconds for GitHub before reaching it" % GH_TOTAL_S
    field = "mergedAt" if what == "pr" else "closedAt"
    words = ["gh", what, "list", "-R", repo, "--state", "merged" if what == "pr" else "closed",
             # Whole seconds, the end rounded up so the search never cuts inside the bound's own
             # second; the bound itself is applied to the millisecond below.
             "--search", "%s:%s..%s" % ("merged" if what == "pr" else "closed", iso(since), iso(until + 999)),
             # What ties each to a session (#1159): a PR's branch, body and the issues it closes; the
             # PRs that closed an issue.
             "--json", "number,title,url,%s,%s" % (field, "headRefName,body,closingIssuesReferences" if what == "pr"
                                                  else "stateReason,closedByPullRequestsReferences"),
             "--limit", str(GH_LIMIT)]
    try:
        p = subprocess.run(words, capture_output=True, text=True, timeout=min(GH_TIMEOUT_S, left), errors="replace")
    except subprocess.TimeoutExpired:
        return None, "gh did not answer within %d seconds" % min(GH_TIMEOUT_S, left)
    except OSError as e:
        return None, "gh could not be run (%s)" % e
    if p.returncode != 0:
        return None, (p.stderr.strip() or p.stdout.strip() or "gh exited %d" % p.returncode).splitlines()[0][:300]
    try:
        items = json.loads(p.stdout)
    except ValueError:
        return None, "gh answered with something that is not JSON"
    if not isinstance(items, list):
        return None, "gh answered with something that is not a list"
    out, undated = [], []
    for it in items:
        if not isinstance(it, dict) or not isinstance(it.get("number"), int):
            return None, "gh answered with an item that has no number"
        at = parse_iso(it.get(field))
        # The search narrows; the predicate is applied here too (L1014). One whose time cannot be
        # read is kept and said, never dropped (L215).
        if at is None:
            undated.append(it)
        elif since <= at <= until:
            out.append(dict(it, at=at))
    return {"items": out, "undated": undated, "full": len(items) >= GH_LIMIT}, None


# ---- the markdown ----

def where(n):
    repo = n.get("repo") or "a repo not named"
    return "%s#%s" % (repo, n["issue"]) if n.get("issue") is not None else repo


def text_of(n):
    t = n.get("text")
    return " ".join(str(t).split()) if t else ""


# ---- which notes are questions (#3056) ----
# The morning pickers decide the same thing in the scope modes mod (notAQuestion and
# distinctQuestions in mods/scope-modes/hooks/settled.ts), and the two are held to one set of cases,
# mods/scope-modes/tests/night-question-fixtures.ts, which test-sleep-report.sh runs against these.
# Change one and the other with it, or a suite fails.
#
# A note is no question only when its words as a whole say so: no choices to pick from, nothing
# asked, and a part of it saying, whole, that it asks nothing. A doubt keeps it a question: one
# listed that asked nothing costs Dan a glance, one hidden that asked something is never answered.

def _parts(text):
    return [p for p in (" ".join(x.split()) for x in re.split(r"[.,;:!?\n]+", text)) if p]


_ASKS_MARK = re.compile(r"\?(?=\s|$)")
_ASKS_OPENING = re.compile(r"^(?:should|shall|can|could|would|will|do|does|did|is|are|was|were|may|might|which|what|when|where|who|whom|whose|why|how)\b", re.I)
_SAYS_NOTHING_ASKED = re.compile(
    r"^(?:(?:this|it) is )?(?:just )?(?:not (?:really )?a question|no (?:answer|reply|decision|action) (?:is )?(?:needed|required|wanted)"
    r"|nothing to (?:answer|decide)|nothing (?:is )?needed from (?:you|dan)|for (?:your )?information(?: only)?|fyi)$", re.I)


def not_a_question(text, options=()):
    """A note that carries no choices, asks nothing, and says itself, whole, that it is not a question."""
    if len(options or ()) >= 2 or _ASKS_MARK.search(text):
        return False
    ps = _parts(text)
    return not any(_ASKS_OPENING.match(p) for p in ps) and any(_SAYS_NOTHING_ASKED.match(p) for p in ps)


def _repo_key(repo):
    return repo.strip().lower() if repo else None


def _same(a, b, key):
    return a is None or b is None or key(a) == key(b)


def distinct_questions(qs):
    """Each question once, in the order first noted: the same words (spacing aside), about no other
    repository or issue, noted again (by repository once and by folder once, say) are one question,
    carrying what the first lacked. Two folders, neither naming its repository, are two places."""
    out = []
    for q in qs:
        words = " ".join(q["text"].split())
        k = next((i for i, o in enumerate(out) if o["text"] == words
                  and _same(o.get("repo"), q.get("repo"), _repo_key)
                  and ((o.get("repo") is not None and q.get("repo") is not None) or _same(o.get("cwd"), q.get("cwd"), lambda c: c))
                  and _same(o.get("issue"), q.get("issue"), lambda i: i)), None)
        if k is None:
            out.append(dict(q, text=words))
            continue
        o = dict(out[k])
        for f in ("repo", "issue", "cwd", "why"):
            if o.get(f) is None and q.get(f) is not None:
                o[f] = q[f]
        if not o.get("options") and q.get("options"):
            o["options"] = q["options"]
        out[k] = o
    return out


def questions_of(notes):
    """The questions the night's notes put to Dan, each once. A note that says it asks nothing is
    left out, as Dan chose on 2026-11-16 (#3056), the same rule the morning pickers apply."""
    def s(x):
        return " ".join(x.split()) if isinstance(x, str) and x.strip() else None

    asked = []
    for n in notes:
        if n.get("kind") != "question":
            continue
        issue = n.get("issue") if isinstance(n.get("issue"), int) and not isinstance(n.get("issue"), bool) else None
        options = [o for o in (s(x) for x in n["options"]) if o] if isinstance(n.get("options"), list) else []
        where_ = {"repo": s(n.get("repo")), "issue": issue, "cwd": s(n.get("cwd"))}
        # A before bed question left unasked or unanswered says why (#1279).
        why = s(n.get("why"))
        if why:
            where_["why"] = why
        if options:
            where_["options"] = options
        texts = [" ".join(str(q).split()) for q in n["questions"]] if isinstance(n.get("questions"), list) else []
        # A list with no words falls back to the note's text, and a question noted with no words at
        # all is still listed, never dropped as though absent (L215).
        texts = [t for t in texts if t] or [text_of(n) or "(noted with no words)"]
        asked.extend(dict(where_, text=t) for t in texts)
    return distinct_questions([q for q in asked if not not_a_question(q["text"], q.get("options"))])


# ---- refusals with no verdict, folded (#3158) ----
# On the night of 16 Nov 2026 auto mode's check was unavailable for hours and the report listed 340
# rows of one reason, every one later done, burying any that needed Dan. A refusal the check gave no
# verdict on (the scope modes mod writes noVerdict, from the reason's words, driver.ts startFailKind)
# is folded with the others of the same reason once there are FOLD_AT of them. Only noVerdict is
# folded: a real refusal by the check, or a note with nothing to say which it was (written before
# #3158), is always listed on its own. Inside a fold, a refusal is listed on its own unless it only
# read (`read`, judged by the mod and only ever when sure) or a redone note names its toolUseId,
# written when the same tool with the same input later ran without an error, or the work it belonged
# to carried on after it (#3223, carried_on below). The line names the issues being worked while the
# refusals fell. Anything the notes cannot show was done, or went on, stays listed.
FOLD_AT = 3
# What a fold says when no refusal in it is left undone, which is also the fact the morning gives
# for not asking about it (#4561).
FOLD_SETTLED = "every one only read, was sent again unchanged and ran, or was followed by its work being finished"
KIND_NOUNS = {"Bash": ("command", "commands"), "Write": ("file write", "file writes"),
              "Edit": ("edit", "edits"), "MultiEdit": ("edit", "edits"), "NotebookEdit": ("edit", "edits"),
              "Agent": ("agent launch", "agent launches"), "Task": ("agent launch", "agent launches"),
              "SendMessage": ("message to another session", "messages to another session")}


def kind_of_call(tool, count):
    one, many = KIND_NOUNS.get(tool, ("%s call" % tool, "%s calls" % tool))
    return "%d %s" % (count, one if count == 1 else many)


def and_list(parts):
    return parts[0] if len(parts) == 1 else "%s and %s" % (", ".join(parts[:-1]), parts[-1])


# Whether the work a refusal belonged to carried on (#3223). On the night of 17 Nov 2026 one session's
# report listed 157 refusals of "Classifier unavailable" and every stretch of work carried on once the
# check answered again, so none of them needed Dan. A refusal belongs to the issues its session held
# when it fell: claimed by that session, at or before it, and not yet ended by that session's done,
# parked, failed or released note. Its work carried on when that session wrote a done note for EVERY
# one of them after it: with several held at once (an orchestrator and its agents share one session
# id) the notes cannot say which one the call was for, so one left unfinished keeps it listed. A
# session holding none has no named work, so a done or progress note of its own after the refusal is
# the only sign its work went on. A park, a failure or nothing at all after it leaves it listed.
CLAIM_ENDS = ("done", "parked", "failed", "released")


def _issue_key(n):
    repo, issue = n.get("repo"), n.get("issue")
    if isinstance(repo, str) and repo.strip() and isinstance(issue, int) and not isinstance(issue, bool):
        return (repo.strip(), issue)
    return None


# How an issue ended is one record (#3276): the session's own done note for it. On the night of 18
# Nov 2026 a session holding five claims at once noted each finished issue done without ending its
# claim, so the driver's watchdog went on timing finished work and parked seven merged issues for
# passing their 2 hours, and the morning put each to Dan. An end the driver wrote (`driver`: its
# watchdog's park on the clock, its attempts limit, its circuit breaker) is a reading of the clock or
# a counter, never of the work, so a done note by the session that held the issue stands over it,
# written before it or after it. Another session's done is no record of this claim's end (lessons
# review of 162acef), and an end the session wrote itself stands unless a done replaces it, below.
def finished_by(notes):
    """(repo, issue, session) -> that session's first done note for the issue tonight."""
    out = {}
    for n in sorted((n for n in notes if n["kind"] == "done" and num(n.get("at"))), key=lambda n: n["at"]):
        key = _issue_key(n)
        if key is not None and isinstance(n.get("by"), str) and n["by"]:
            out.setdefault(key + (n["by"],), n)
    return out


def driver_end_finished(n, finished):
    """Whether `n` is an end the driver wrote for an issue its session noted done."""
    key = _issue_key(n)
    return (n["kind"] in ("parked", "failed") and n.get("driver") is True and key is not None
            and key + (n.get("by"),) in finished)


def overran(notes, finished):
    """The issues finished more than STUCK_MS after their session's last claim of them before the
    done note, in the order they were finished: measured claim to done, never claim to a park, since
    the clock runs on past a done note while the claim stays held."""
    late = []
    for (repo, issue, by), d in sorted(finished.items(), key=lambda kv: kv[1]["at"]):
        claims = [c["at"] for c in notes if c["kind"] == "claim" and c.get("by") == by and _issue_key(c) == (repo, issue)
                  and num(c.get("at")) and c["at"] <= d["at"]]
        if claims and d["at"] - max(claims) > STUCK_MS and (repo, issue) not in late:
            late.append((repo, issue))
    return late


def overran_line(late):
    if not late:
        return None
    one = len(late) == 1
    return "%d issue%s took longer than the %d hours an issue gets, from claim to done, and %s still finished: %s." % (
        len(late), "" if one else "s", STUCK_HOURS, "was" if one else "were", issues_named(late))


def filed_line(notes):
    """The issues filed overnight that needed nothing from Dan, as the wake check noted them (#3273):
    one sentence under Done, so the record is kept and no picker is put to him for any of them."""
    keys = list(dict.fromkeys(k for k in (_issue_key(n) for n in notes if n["kind"] == "filed") if k is not None))
    if not keys:
        return None
    return "%d issue%s filed overnight: %s." % (len(keys), " was" if len(keys) == 1 else "s were", issues_named(keys))


def held_at(notes, by, at):
    """The issues session `by` held at moment `at`, in the order it claimed them. An empty list for
    a note naming no session: matched by its absence, it took every claim another unnamed note had
    made (claude-config#3280)."""
    if not isinstance(by, str) or not by:
        return []
    held = {}
    for n in sorted((n for n in notes if n.get("by") == by and num(n.get("at")) and n["at"] <= at), key=lambda n: n["at"]):
        key = _issue_key(n)
        if key is None:
            continue
        if n["kind"] == "claim":
            held.setdefault(key, True)
        elif n["kind"] in CLAIM_ENDS:
            held.pop(key, None)
    return list(held)


def carried_on(notes, n, held):
    """Whether the work refusal `n` belonged to carried on after it (see above)."""
    by, at = n.get("by"), n.get("at")
    if not isinstance(by, str) or not by or not num(at):
        return False
    later = [m for m in notes if m.get("by") == by and num(m.get("at")) and m["at"] > at]
    if held:
        done = {_issue_key(m) for m in later if m["kind"] == "done"}
        return all(k in done for k in held)
    return any(m["kind"] in ("done", "progress") for m in later)


def issues_named(keys):
    """o/r#11, #13 and p/q#2: a repository named once for the issues of it that follow one another."""
    names, last = [], None
    for repo, issue in keys:
        names.append("#%d" % issue if repo == last else "%s#%d" % (repo, issue))
        last = repo
    return and_list(names)


# A refusal listed on its own names the call and the work it fell on (#3210). On 2026-11-18 a wake
# message listed 45 rows of "Failed a repo not named: the auto mode classifier refused Bash:
# Classifier unavailable", with nothing to act on. The refusal note never records a repository or
# an issue (scope modes refusalNote writes tool, reason, what, by and cwd), so the row names the
# issues its session held then, and says "not recorded" for each of these the record lacks rather
# than calling an absent field a repository not named.
REFUSED_PREFIX = "the auto mode classifier refused "


def is_refusal(n):
    """A failed note for a refusal by auto mode's check, as scope modes writes it, or as it did
    before #3158 recorded the reason (its text, and its tool)."""
    tool = n.get("tool")
    return (n["kind"] == "failed" and isinstance(tool, str) and tool.strip() != ""
            and (isinstance(n.get("reason"), str) and n["reason"].strip() != "" or text_of(n).startswith(REFUSED_PREFIX)))


def _call(n):
    what = " ".join(str(n.get("what") or "").split())
    return "%s: %s" % (str(n.get("tool") or "a call not named"), what or "what it was not recorded")


def _at(n):
    return et_time(n["at"]) if num(n.get("at")) else "a time not recorded"


def _session_unrecorded(n):
    return not isinstance(n.get("by"), str) or not n["by"]


def refusal_row(n, held):
    reason = " ".join(str(n.get("reason") or "").split())
    if not reason:
        text, prefix = text_of(n), "%s%s: " % (REFUSED_PREFIX, n.get("tool"))
        reason = text[len(prefix):].strip() if text.startswith(prefix) else ""
    if _session_unrecorded(n):
        during = "by a session not recorded, so the issue it was for is not known"
    elif not held:
        during = "the issue it was for not recorded (its session held no claim then)"
    else:
        during = "while %s %s being worked" % (issues_named(held), "was" if len(held) == 1 else "were")
    return "Refused by auto mode's safety check at %s (%s), %s: %s" % (
        _at(n), reason or "reason not recorded", during, _call(n))


def undone_row(n, held):
    if _session_unrecorded(n):
        why = "by a session not recorded, so whether its work went on is not known"
    elif not held:
        why = "and its session finished no work after it"
    elif len(held) == 1:
        why = "while %s was being worked and not finished after it" % issues_named(held)
    else:
        why = "while %s were being worked, not all finished after it" % issues_named(held)
    return "Refused with no verdict at %s and not sent again unchanged, %s: %s" % (_at(n), why, _call(n))


def no_verdict_folds(notes):
    """Each failed note in a fold, by id(), mapped to its group: the first note of the group, the
    folded line, the session and folder when one for all, and the refusals listed on their own, each
    as (note, the issues its session held when it fell)."""
    redone = set()
    for n in notes:
        if n["kind"] == "redone" and isinstance(n.get("redoes"), list):
            redone.update(x for x in n["redoes"] if isinstance(x, str) and x)
    groups = {}
    for n in notes:
        reason = n.get("reason")
        if n["kind"] == "failed" and n.get("noVerdict") is True and isinstance(reason, str) and reason.strip():
            groups.setdefault(" ".join(reason.split()), []).append(n)
    folds = {}
    for reason, members in groups.items():
        if len(members) < FOLD_AT:
            continue
        holds = [held_at(notes, n.get("by"), n["at"]) if num(n.get("at")) else [] for n in members]
        worked = list(dict.fromkeys(k for h in holds for k in h))
        reads = again = carried = 0
        undone = []
        for n, h in zip(members, holds):
            if n.get("read") is True:
                reads += 1
            elif isinstance(n.get("toolUseId"), str) and n["toolUseId"] in redone:
                again += 1
            elif carried_on(notes, n, h):
                carried += 1
            else:
                undone.append((n, h))
        counts = {}
        for n in members:
            t = str(n.get("tool") or "unnamed")
            counts[t] = counts.get(t, 0) + 1
        kinds = and_list([kind_of_call(t, c) for t, c in sorted(counts.items(), key=lambda x: (-x[1], x[0]))])
        times = [n["at"] for n in members if num(n.get("at"))]
        window = ", from %s to %s" % (et_time(min(times)), et_time(max(times))) if times else ""
        done = []
        if reads:
            done.append("%d only read" % reads)
        if again:
            done.append("%d %s sent again unchanged and ran" % (again, "was" if again == 1 else "were"))
        if carried:
            done.append("%d %s followed by the work %s part of being finished" % (
                carried, "was" if carried == 1 else "were", "it was" if carried == 1 else "they were"))
        if undone:
            rest = "the other %d %s listed next" % (len(undone), "is" if len(undone) == 1 else "are")
            tail = "%s; %s." % (and_list(done), rest) if done else "None was sent again unchanged or followed by its work being finished, so each is listed next."
        else:
            tail = FOLD_SETTLED[0].upper() + FOLD_SETTLED[1:] + "."
        if not worked:
            during = ", while no claimed issue was being worked"
        else:
            during = ", while %s %s being worked" % (issues_named(worked), "was" if len(worked) == 1 else "were")
        line = "%d calls were refused because auto mode's safety check gave no verdict (%s)%s%s: %s. %s" % (
            len(members), reason, window, during, kinds, tail[0].upper() + tail[1:])
        where_ = {}
        for k in ("by", "cwd"):
            vals = {n.get(k) for n in members}
            only = next(iter(vals))
            if len(vals) == 1 and isinstance(only, str) and only:
                where_[k] = only
        fold = {"first": members[0], "line": line, "where": where_, "undone": undone}
        for n in members:
            folds[id(n)] = fold
    return folds


MORNING_PICKERS_MAX = 8


def last_morning(path, record):
    """How many pickers the morning before this night asked (#4561), from what the scope modes mod
    kept when each session's morning turn ended: None when no earlier night is on record or its
    morning kept no count, {"unread": why} when the count cannot be read, else {"total", "most",
    "by", "sessions"}. The night before is the ended record that began latest before this one, so a
    morning is reported by one night's report and no other. A record that cannot be read may be
    that night, so it makes the count unread unless it was last written before the night found
    began: an older night's morning is never said as the morning before."""
    since = record.get("since")
    sleep_dir = os.path.dirname(os.path.dirname(os.path.abspath(path)))
    ended = os.path.join(sleep_dir, "ended")
    try:
        names = sorted(os.listdir(ended))
    except FileNotFoundError:
        return None
    except OSError as e:
        return {"unread": "the nights before it could not be listed: %s" % (e.strerror or e)}
    before = None
    unplaced = []
    for name in names:
        at = os.path.join(ended, name)
        if not name.endswith(".json") or os.path.abspath(at) == os.path.abspath(path):
            continue
        try:
            # Strict: the generation read here names the folder of counts, so it must be exact.
            with open(at, encoding="utf-8", errors="strict") as f:
                r = json.load(f)
        except (OSError, ValueError):
            r = None
        if not isinstance(r, dict) or not num(r.get("since")) or not isinstance(r.get("generation"), str):
            # When its night began cannot be read, so the file's last write stands for when it ended.
            try:
                unplaced.append((name, os.stat(at).st_mtime * 1000))
            except OSError:
                unplaced.append((name, None))
            continue
        if num(since) and r["since"] < since and r["generation"] != record.get("generation") and (before is None or r["since"] > before["since"]):
            before = r
    for name, written in unplaced:
        if written is None or before is None or written > before["since"]:
            return {"unread": "the record of a night that may be the one before it, %s, could not be read" % name}
    if before is None:
        return None
    # One count file a session, since each session's mod writes only its own.
    folder = os.path.join(sleep_dir, "morning-pickers", re.sub(r"[^A-Za-z0-9._-]", "_", before["generation"]))
    try:
        names = sorted(n for n in os.listdir(folder) if n.endswith(".jsonl"))
    except FileNotFoundError:
        return None
    except OSError as e:
        return {"unread": e.strerror or str(e)}
    by = {}
    for name in names:
        kept = short(name[: -len(".jsonl")])
        try:
            with open(os.path.join(folder, name), encoding="utf-8", errors="strict") as f:
                lines = [l for l in f.read().split("\n") if l.strip()]
        except OSError as e:
            return {"unread": "the count %s kept: %s" % (kept, e.strerror or e)}
        except ValueError:
            # Bytes that are not UTF-8 raise a ValueError, never an OSError.
            return {"unread": "the count %s kept is not text" % kept}
        for k, line in enumerate(lines, 1):
            try:
                c = json.loads(line)
            except ValueError:
                c = None
            if not isinstance(c, dict) or not isinstance(c.get("by"), str) or isinstance(c.get("asked"), bool) or not isinstance(c.get("asked"), int) or c["asked"] < 0:
                return {"unread": "line %d of the count %s kept is not a count" % (k, kept)}
            by[c["by"]] = by.get(c["by"], 0) + c["asked"]
    if not by:
        return None
    top = max(sorted(by), key=lambda s: by[s])
    return {"total": sum(by.values()), "most": by[top], "by": top, "sessions": len(by)}


def morning_said(morning):
    """What the report says of the morning before: (a Needs a look row or None, a sentence or None).
    A session that asked more than MORNING_PICKERS_MAX pickers is a row; fewer is a sentence."""
    if morning is None:
        return None, None
    if "unread" in morning:
        return "How many pickers the morning before this night asked could not be read (%s)." % morning["unread"], None
    across = "%d across %d session%s" % (morning["total"], morning["sessions"], "" if morning["sessions"] == 1 else "s")
    if morning["most"] > MORNING_PICKERS_MAX:
        return "The morning before this night asked %d pickers in one session (%s), over the %d a morning should take, and %s." % (
            morning["most"], short(morning["by"]), MORNING_PICKERS_MAX, across), None
    return None, "The morning before this night asked %d picker%s across %d session%s, %d at most in one session." % (
        morning["total"], "" if morning["total"] == 1 else "s", morning["sessions"], "" if morning["sessions"] == 1 else "s", morning["most"])


LIMIT_NAMES = {"five_hour": "5 hour limit", "seven_day": "Weekly limit", "spend_limit": "Spend limit"}


def limit_peaks(notes):
    """Each limit's highest reading in the notes, {kind: (percent, by, at)}: the first of the highest."""
    peak = {}
    for n in notes:
        u = n.get("usage")
        if not isinstance(u, dict) or not num(n.get("at")):
            continue
        for rl in u.get("rateLimits") or []:
            if isinstance(rl, dict) and isinstance(rl.get("kind"), str) and num(rl.get("percentUsed")):
                k = rl["kind"]
                if k not in peak or rl["percentUsed"] > peak[k][0]:
                    peak[k] = (rl["percentUsed"], n.get("by"), n["at"])
    return peak


def limit_order(peak):
    return sorted(peak, key=lambda k: list(LIMIT_NAMES).index(k) if k in LIMIT_NAMES else 99)


def need(section, text, repo=None, by=None, cwd=None, **more):
    said = {k: v for k, v in (("by", by), ("cwd", cwd)) if isinstance(v, str) and v}
    return {"section": section, "text": text, "repo": repo if isinstance(repo, str) and repo else None, **said, **more}


def session_repo(notes, by):
    named = {n["repo"].lower(): n["repo"] for n in notes
             if n.get("by") == by and n["kind"] not in MAC_WIDE and isinstance(n.get("repo"), str) and n["repo"]}
    return next(iter(named.values())) if len(named) == 1 else None


def save_said(n):
    """A lasting save held overnight for Dan: its rule and the files it would go to."""
    rule = " ".join(str(n.get("rule") or text_of(n) or "(no rule given)").split())
    files = ", ".join(str(f) for f in n["files"]) if isinstance(n.get("files"), list) and n["files"] else "a file not named"
    return "%s, to %s" % (rule, files)


CONFIRMATION_NAME_MAX = 80


def confirmation_said(n, held):
    def name(v):
        return " ".join(v.split())[:CONFIRMATION_NAME_MAX] if isinstance(v, str) else ""

    service = name(n.get("service"))
    tools = [t for t in (name(t) for t in (n["tools"] if isinstance(n.get("tools"), list) else [])) if t]
    at = et_time(n["at"]) if num(n.get("at")) else "an unknown time"
    during = ", while %s %s being worked" % (issues_named(held), "was" if len(held) == 1 else "were") if held else ""
    who = "(session %s%s)" % (short(n.get("by")), during)
    asked = "%s asked for its own confirmation" % (service or "A connected service")
    if len(tools) == 1:
        return "%s of %s at %s, and sleep mode declined it. Nothing ran %s." % (asked, tools[0], at, who)
    if tools:
        return "%s at %s while %d calls to it were open (%s), and sleep mode declined it. Which call it was for is not known, and that one did not run %s." % (
            asked, at, len(tools), and_list(tools), who)
    return "%s at %s, and sleep mode declined it. No open call to it was found, so the call it was for is not known, and nothing ran %s." % (asked, at, who)


def build(record, notes, bad, final, now, github, session=None, all_notes=None, needs=None, morning=None, deploys=None):
    every = notes if all_notes is None else all_notes
    since = record["since"]
    end_at, end_note = night_end(record, notes, now)
    if final and not end_note and num(github.get("until")):
        end_at = github["until"]  # the bound GitHub was read to, so the header names the same one
    out = ["# Sleep report, night of %s" % night_title(record.get("night")), ""]
    if session:
        out[1:1] = ["", "This report covers session %s; every other session with news overnight has a report of its own." % short(session)]

    start = next((n for n in notes if n["kind"] == "start"), None)
    power = start.get("power") if start else None
    cwd = (record.get("startedBy") or {}).get("cwd")
    head = "Started %s%s%s." % (et_when(since), " in %s" % cwd if cwd else "", ", %s" % power if power else "")
    if end_note and end_note["kind"] == "woke":
        head += " Woke at %s." % et_when(end_at)
    elif end_note:
        head += " Ended by itself at %s%s." % (et_when(end_at), ": %s" % end_note["reason"] if end_note.get("reason") else "")
    elif not final and end_at == now:
        head += " Still asleep as of %s; this report is checked against GitHub at wake." % et_when(now)
    else:
        # Rendered at wake when the woke note could not be written, or past the record's until.
        head += " No woke or limit note was written, so the night is read up to %s." % et_when(end_at)
    out.append(head)
    workers = [w for w in record.get("workers") or [] if isinstance(w, str)]
    # Each worker's goal (#1242): sleep mode works only a goal Dan set, and a worker without one does
    # no work. A record from before goals were kept has no goals at all and says nothing about them.
    kept = record.get("goals") if isinstance(record.get("goals"), dict) else None
    goals = {w: " ".join(str(g).split()) for w, g in (kept or {}).items() if isinstance(g, str) and g.strip()}
    idle = [w for w in workers if kept is not None and w not in goals]
    if workers:
        out.append("Overnight workers: %d session%s (%s)." % (len(workers), "" if len(workers) == 1 else "s", ", ".join(short(w) for w in workers)))
        if idle:
            out.append("No goal was set for %d session%s (%s), so %s no work tonight." % (
                len(idle), "" if len(idle) == 1 else "s", ", ".join(short(w) for w in idle), "it did" if len(idle) == 1 else "they did"))
    else:
        out.append("No session was enrolled to work overnight.")
    out.append("")

    def section(title, rows, empty=None, tail=()):
        # `tail`: sentences said after the rows, never rows themselves, so never put to Dan.
        if not rows and empty is None and not tail:
            return
        out.append("## %s" % title)
        out.append("")
        if rows or empty is not None:
            out.extend(["- %s" % r for r in rows] if rows else [empty])
            if tail:
                out.append("")
        out.extend(tail)
        out.append("")

    deploy_look = [d["text"] for d in deploys or [] if d["look"]]
    if deploys:
        section("Overnight deploys", [d["text"] for d in deploys])
    if needs is not None:
        needs.extend(need("look", d["text"], d["repo"]) for d in deploys or [] if d["look"])

    look = []

    def looks(text, repo=None, by=None):
        look.append(need("look", text, repo, by))

    def session_looks(text, by):
        looks(text, session_repo(every, by), by)

    if final:
        for w in workers:
            mine = [n for n in every if n.get("by") == w and num(n.get("at"))]
            # A worker with no goal had nothing to do, so its silence is expected, said in the header.
            if w in idle and not mine:
                continue
            if not mine:
                session_looks("Session %s ended unexpectedly: it never wrote a note." % short(w), w)
                continue
            if any(n["kind"] == "stopped" for n in mine):
                continue
            last = max(n["at"] for n in mine)
            if end_at - last > SILENT_MS:
                session_looks("Session %s ended unexpectedly: last heard %s, %s before the end, and it never said it stopped." % (short(w), et_time(last), minutes(end_at - last)), w)
        for c in [n for n in notes if n["kind"] == "claim"]:
            key = (c.get("repo"), c.get("issue"))
            if any(n["kind"] in TERMINAL and (n.get("repo"), n.get("issue")) == key for n in notes):
                continue
            # A claim given back (released free, or unstarted) and not ended by a later claim is
            # said as given back, never as ended unexpectedly: the queue wrote that it let go (#844).
            # Ordered by when each was written (at), file order breaking a tie, never file order
            # alone: concurrent writers land out of order (L751).
            events = sorted(((n["at"], i, n) for i, n in enumerate(notes)
                             if n["kind"] in ("claim", "released") and (n.get("repo"), n.get("issue")) == key and num(n.get("at"))),
                            key=lambda x: (x[0], x[1]))
            mine = next((k for k, (_, _, n) in enumerate(events) if n is c), None)
            later = [n for _, _, n in events[mine + 1:]] if mine is not None else []
            back = [n for n in later if n["kind"] == "released"]
            if any(n["kind"] == "claim" for n in later):
                continue  # a later claim of the same issue is judged on its own
            if back:
                b = back[-1]
                looks("%s was given back by %s at %s%s and was not finished tonight." % (
                    where(c), short(b.get("by")), et_time(b["at"]), ": %s" % text_of(b) if text_of(b) else ""), c.get("repo"), b.get("by"))
                continue
            looks("%s, claimed by %s at %s, ended unexpectedly: no done, parked or failed note." % (where(c), short(c.get("by")), et_time(c["at"]) if num(c.get("at")) else "an unknown time"),
                  c.get("repo"), c.get("by"))
        for text, repo in github["flags"] + lapsed_claim_rows(now):
            looks(text, repo)
    look[:0] = [need("look", "Done overnight, check it: %s" % text_of(n), n.get("about")) for n in notes if n["kind"] == "outward"] + \
               [need("look", "Not checked overnight: %s" % text_of(n), n.get("about")) for n in notes if n["kind"] == "unmeasured"]
    if final and not any(n["kind"] in CHECK_KINDS for n in notes):
        look.insert(0, need("look", "The overnight check left no record that it ran, so what was done on GitHub overnight was not read."))
    peak = limit_peaks(notes)
    for k in limit_order(peak):
        pct, by, at = peak[k]
        if pct >= 100:
            looks("Limit reached overnight: %s at %s%% (%s at %s)." % (LIMIT_NAMES.get(k, k), "%g" % pct, short(by), et_time(at)))
    for n in notes:
        if n["kind"] == "save":
            session_looks("Save waiting for you: %s (%s at %s)." % (save_said(n), short(n.get("by")), et_time(n["at"]) if num(n.get("at")) else "an unknown time"), n.get("by"))
        if n["kind"] == "confirmation":
            session_looks(confirmation_said(n, held_at(every, n.get("by"), n["at"]) if num(n.get("at")) else []), n.get("by"))
    if bad:
        looks("%d line%s of the notes could not be read." % (bad, "" if bad == 1 else "s"))
    morning_row, morning_line = morning_said(morning)
    if morning_row:
        looks(morning_row)
    checked = [text_of(n) for n in notes if n["kind"] == "checked"]
    if final or look or checked or morning_line:
        section("Needs a look", [r["text"] for r in look], "Nothing else needs a look." if deploy_look else "Nothing needs a look.")
        if checked:
            out.extend([checked[-1], ""])
        if morning_line:
            out.extend([morning_line, ""])
    if needs is not None:
        needs.extend(look)

    def asked_at(q):
        # Where it was asked: the repo and issue a worker named, else the folder the mod noted (#841).
        at = where(q) if q.get("repo") else (q.get("cwd") or "a session that did not say where")
        why = " (left before bed: %s)" % q["why"] if q.get("why") else ""
        return "%s: %s%s" % (at, q["text"], why)

    section("Questions for you", [asked_at(q) for q in questions_of(notes)])

    finished = finished_by(notes)
    done_tail = [t for t in (overran_line(overran(notes, finished)), filed_line(notes)) if t]
    if final:
        section("Done", github["done"], "Nothing was merged or closed in a repo worked tonight.", done_tail)
    else:
        done = ["%s%s: %s" % (where(n), ", PR #%s" % n["pr"] if n.get("pr") is not None else "", text_of(n)) for n in notes if n["kind"] == "done"]
        if done:
            done.insert(0, "As the sessions noted it; checked against GitHub at wake.")
        section("Done", done, None, done_tail)

    # A park or a failure the queue replaced is not one (#1119): it lets the holder's done land over
    # the driver's own end once a merged pull request closed the issue, and that done note says so
    # (`replaces`, by the same session, written after it). An end the driver itself wrote is also
    # dropped by any done note of the same session for the issue, before or after it
    # (driver_end_finished, #3276). Nothing else: a plain done after another session's failure, or
    # after the session's own deliberate end, leaves it listed (lessons review of 162acef). Ordered
    # by when each was written, file order breaking a tie, as the claims above are.
    def replaced(i, n):
        key = (n.get("repo"), n.get("issue"), n.get("by"))
        if n.get("issue") is None or not num(n.get("at")):
            return False
        return any(d["kind"] == "done" and d.get("replaces") == n["kind"] and (d.get("repo"), d.get("issue"), d.get("by")) == key
                   and num(d.get("at")) and (d["at"], j) > (n["at"], i) for j, d in enumerate(notes))
    folds = no_verdict_folds(notes)
    pf = []
    for i, n in enumerate(notes):
        if n["kind"] in ("parked", "failed") and (replaced(i, n) or driver_end_finished(n, finished)):
            continue
        fold = folds.get(id(n))
        if fold is not None:
            # A refusal with no verdict in a group of FOLD_AT or more (#3158): the group is one line
            # where its first refusal falls, then each one that is neither a read, nor later sent
            # again unchanged and run, nor followed by its work being finished (#3223), on its own;
            # every other member is counted in the line, never listed.
            if fold["first"] is n:
                pf.append(fold["line"])
                if needs is not None:
                    # With nothing left undone the line itself is the fact that settles it, so the
                    # morning tells Dan the row and does not ask it (#4561).
                    done = {} if fold["undone"] else {"settled": FOLD_SETTLED}
                    needs.append(need("parked", fold["line"], **dict(fold["where"], **done)))
                for u, held in fold["undone"]:
                    row = undone_row(u, held)
                    pf.append(row)
                    if needs is not None:
                        needs.append(need("parked", row, u.get("repo"), u.get("by"), u.get("cwd")))
            continue
        if n["kind"] == "parked":
            row = "Parked %s%s: %s" % (where(n), " (branch %s)" % n["branch"] if n.get("branch") else "", text_of(n))
        elif is_refusal(n):
            # Listed one per line, whether the check judged it or a group too small to fold (#3210).
            row = refusal_row(n, held_at(notes, n.get("by"), n["at"]) if num(n.get("at")) else [])
        elif n["kind"] == "failed":
            row = "Failed %s: %s" % (where(n), text_of(n))
        else:
            continue
        pf.append(row)
        if needs is not None:
            needs.append(need("parked", row, n.get("repo"), n.get("by"), n.get("cwd")))
    section("Parked and failed", pf)

    issues = []
    for n in [n for n in notes if n["kind"] == "issue"]:
        extra = [str(n["priority"])] if n.get("priority") else []
        if isinstance(n.get("labels"), list):
            extra += [str(x) for x in n["labels"]]
        if n.get("milestone"):
            extra.append("milestone %s" % n["milestone"])
        issues.append("%s: %s%s%s" % (n.get("repo") or "a repo not named", n.get("title") or "(no title)",
                                       " (%s)" % ", ".join(extra) if extra else "", ". %s" % text_of(n) if text_of(n) else ""))
    section("Proposed issues", issues)
    section("Proposed lessons", [text_of(n) for n in notes if n["kind"] == "lesson"])
    section("Saves waiting for you", [save_said(n) for n in notes if n["kind"] == "save"])
    section("Progress toward goals", ["%s: %s" % (short(n.get("by")), text_of(n)) for n in notes if n["kind"] == "progress"])
    section("Findings", ["%s%s" % ("%s: " % n["repo"] if n.get("repo") else "", text_of(n)) for n in notes if n["kind"] == "finding"])

    limits = []
    for n in notes:
        if n["kind"] == "wait":
            m = n.get("minutes")
            limits.append("Waited %s from %s%s, %s%s" % (
                "%g minute%s" % (m, "" if m == 1 else "s") if num(m) else "an unrecorded time",
                et_time(n["at"]) if num(n.get("at")) else "an unknown time",
                " (%s)" % n["error"] if n.get("error") else "", short(n.get("by")),
                ": %s" % text_of(n) if text_of(n) else ""))
    latest = {}
    for n in notes:
        u = n.get("usage")
        if not isinstance(u, dict) or not num(n.get("at")):
            continue
        # The latest by when it was read, never by file order: concurrent writers land out of order (L751).
        if num(u.get("costUsd")) and (n.get("by") not in latest or n["at"] >= latest[n.get("by")][0]):
            latest[n.get("by")] = (n["at"], u["costUsd"])
    if latest:
        total = sum(c for _, c in latest.values())
        last = max(a for a, _ in latest.values())
        limits.append("Paid usage: $%.2f, as /cost totals it, summed over each session's latest reading (%d session%s, last read %s)." % (
            total, len(latest), "" if len(latest) == 1 else "s", et_time(last)))
    else:
        limits.append("Paid usage: not measurable, since no session reported a cost reading.")
    for k in limit_order(peak):
        pct, by, at = peak[k]
        limits.append("%s: %s %s%% (%s at %s)." % (LIMIT_NAMES.get(k, k), "reached" if pct >= 100 else "highest", ("%g" % pct), short(by), et_time(at)))
    section("Limits and usage", limits)

    other = ["%s from %s: %s" % (n["kind"], short(n.get("by")), text_of(n) or json.dumps({k: v for k, v in n.items() if k not in ("v", "generation", "kind", "by", "at")}, ensure_ascii=False))
             for n in notes if n["kind"] not in KNOWN]
    section("Other notes", other)

    if workers:
        rows = []
        for w in workers:
            ats = [n["at"] for n in notes if n.get("by") == w and num(n.get("at"))]
            goal = 'goal "%s", ' % goals[w] if w in goals else ""
            rows.append("%s: %s%s" % (short(w), goal, "last heard %s" % et_time(max(ats)) if ats else "not heard from"))
        section("Workers", rows)
    return "\n".join(out).rstrip() + "\n"


# ---- whose merges and closes they were (#1159) ----
# On 2026-10-12 the one overnight session's subagents merged 11 PRs and closed 21 issues, and every
# one was listed as merged or closed "with no session noting it": 32 lines of noise that hid what
# really needed a look. A subagent writes no note, but what it merges carries its session: the
# session link the harness ends every PR body with (the parent's, the same one append_note stamps on
# the parent's notes), a claim's own branch sleep/N (its reserved worktree's branch), or an issue the
# session claimed that the PR closes. An issue is accounted for when a PR some session accounts for
# closed it. Only what none of these ties to a session that worked tonight is listed.

def refs(items, repo):
    """Each reference GitHub gave (an issue a PR closes, a PR that closed an issue) as (owner/name
    lowercased, number); one naming no repository is in `repo`. Anything else is left out, a
    repository that is present but cannot give a whole slug included: guessing it to be `repo` ties
    the reference to whatever has that number here (claude-config#2096). Left out, it ties nothing,
    so what it would have accounted for is listed for a look instead of being wrongly accounted."""
    out = []
    for r in items if isinstance(items, list) else []:
        if not isinstance(r, dict) or isinstance(r.get("number"), bool) or not isinstance(r.get("number"), int):
            continue
        if r.get("repository") is None:
            name = repo
        else:
            try:
                name = repo_slug.slug(r["repository"])
            except repo_slug.RepoSlugError:
                continue
        out.append((name.lower(), r["number"]))
    return out


def tonight(record, notes):
    """Who worked tonight: the id of every session that wrote a note or that the record names as a
    worker, each claude.ai link a note carried mapped to the session that wrote it (None when no
    note with it said who), and the session of each claim by (repo lowercased, issue)."""
    ids = {n["by"] for n in notes if isinstance(n.get("by"), str) and n["by"]}
    ids |= {w for w in record.get("workers") or [] if isinstance(w, str) and w}
    links, claims = {}, {}
    for n in notes:
        by = n["by"] if isinstance(n.get("by"), str) and n["by"] else None
        link = n.get("link")
        if isinstance(link, str) and SESSION_ID.match(link) and links.get(link) is None:
            links[link] = by
        if n["kind"] == "claim" and isinstance(n.get("repo"), str) and isinstance(n.get("issue"), int):
            claims.setdefault((n["repo"].lower(), n["issue"]), by)
    return ids, links, claims


def session_name(s):
    """A session as the report names it: a local id by its first 8 characters, a link's id whole."""
    if not s:
        return "a session that did not say"
    return s if SESSION_ID.match(s) else "session %s" % short(s)


def credit(repo, p, who):
    """The session a merged PR no note names belongs to and why, as (session, why); or (None, why
    not) where why not names any session its body names that wrote nothing tonight, else None."""
    ids, links, claims = who
    branch = p.get("headRefName") if isinstance(p.get("headRefName"), str) else ""
    claimed = next((k for k in claims if k[0] == repo.lower() and branch == claim_branch(k[1])), None)
    if claimed is not None:
        return session_name(claims[claimed]), "its branch %s, that session's claim" % branch
    body = p.get("body") if isinstance(p.get("body"), str) else ""
    named = list(dict.fromkeys(SESSION_LINK.findall(body)))
    for link in named:
        if link in links:
            return session_name(links[link] or link), "the session link in its body"
    for local in SESSION_LOCAL.findall(body):
        if local in ids:
            return session_name(local), "the session line in its body"
    for key in refs(p.get("closingIssuesReferences"), repo):
        if key in claims:
            return session_name(claims[key]), "it closes %s#%d, which that session claimed" % key
    return None, ("its body names %s, which wrote no note tonight" % " and ".join(named)) if named else None


def lapsed_claim_rows(now):
    """The issues held only by a claim another session let lapse (claude-config#4598), as rows of
    Needs a look, each its text and the repository it is about or None. Read from the list `claude-sync lapsed-claims` writes each night, so the morning
    asks GitHub nothing: one row per issue, then one when the night's read failed. Nothing when the
    list is empty or missing; a job that has not run is said by `claude-sync stuck`. A file that is
    there and cannot be read is said as a row, never read as an empty list or an absent marker."""
    folder = os.path.join(os.path.expanduser("~"), ".claude", "state", "lapsed-claims")
    rows = []
    try:
        with open(os.path.join(folder, "list.tsv"), errors="replace") as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        lines = []
    except OSError as e:
        lines = []
        rows.append(("Lapsed claims not listed: the nightly list is there but could not be read (%s), so an issue held only by a lapsed claim may be missing."
                     % (e.strerror or type(e).__name__), None))
    for line in lines:
        parts = line.split("\t")
        if len(parts) < 4 or not parts[1].isdigit() or not parts[3].isdigit() or not parts[2]:
            continue
        hours = max(0, (int(now) // 1000 - int(parts[3])) // 3600)
        ago = "%d hour%s" % (hours, "" if hours == 1 else "s") if hours < 48 else "%d days" % (hours // 24)
        rows.append(("Held only by a lapsed claim: %s#%s, branch %s, lapsed %s ago." % (parts[0], parts[1], parts[2], ago), parts[0]))
    try:
        with open(os.path.join(folder, "failed"), errors="replace") as f:
            why = "; ".join(l.strip() for l in f.read().splitlines() if l.strip())
    except FileNotFoundError:
        why = None
    except OSError as e:
        why = "its failure marker is there but could not be read: %s" % (e.strerror or type(e).__name__)
    if why is not None:
        rows.append(("Lapsed claims not fully listed: the nightly list could not be read (%s), so an issue held only by a lapsed claim may be missing."
                     % (why or "it gave no reason"), None))
    return rows


def github_done(record, notes, now, total_s=GH_TOTAL_S):
    since = record["since"]
    until, end_note = night_end(record, notes, now)
    # How a merge after the bound is said: the night's end when a note says it, else only the bound.
    past = ("after the night ended at %s" if end_note else "after %s, as far as this report reads the night") % et_time(until)
    repos = sorted({n["repo"] for n in notes if isinstance(n.get("repo"), str) and REPO.match(n["repo"])})
    done, flags = [], []
    noted_prs = {(n.get("repo"), n.get("pr")) for n in notes if n.get("pr") is not None}
    noted_issues = {(n.get("repo"), n.get("issue")) for n in notes if n.get("issue") is not None}
    deadline = time.monotonic() + total_s
    # A done note GitHub cannot check (no repo it can be asked about, or neither a PR nor an issue)
    # is shown as noted and said as unchecked, never dropped.
    for n in notes:
        if n["kind"] != "done":
            continue
        bad_repo = not (isinstance(n.get("repo"), str) and REPO.match(n["repo"]))
        if bad_repo or (n.get("pr") is None and n.get("issue") is None):
            done.append("%s: %s (as noted, unchecked: %s)" % (where(n), text_of(n), "it names no repo GitHub can be asked about" if bad_repo else "it names no PR or issue"))
    # Every repository is read before any is judged: an issue in one can be closed by a PR in another,
    # and whether that PR is accounted for decides the issue (#1159).
    reads = {repo: (gh_list(repo, "pr", since, until, deadline), gh_list(repo, "issue", since, until, deadline)) for repo in repos}
    who = tonight(record, notes)
    credits = {}
    for repo, ((prs, _), _) in reads.items():
        for p in (prs or {}).get("items", []):
            if (repo, p["number"]) not in noted_prs:
                credits[(repo, p["number"])] = credit(repo, p, who)
    # The PRs some session accounts for, by a note or by credit, across every repository read.
    accounted = {(r.lower(), n) for r, n in noted_prs if isinstance(r, str)} | \
                {(r.lower(), n) for (r, n), (s, _) in credits.items() if s}
    for repo in repos:
        (prs, why_p), (issues, why_i) = reads[repo]
        noted = [n for n in notes if n["kind"] == "done" and n.get("repo") == repo]
        unread = unread_line(repo, [(name, why) for name, why in (("PRs", why_p), ("issues", why_i)) if why])
        if unread:
            flags.append((unread + (" What its sessions noted as done is under Done, unchecked." if noted else ""), repo))
        # A note is unchecked only when the list that would check it failed: a PR note by the PR
        # list, an issue only note by the issue list, so the list that answered never repeats it.
        done.extend("%s%s: %s (as noted, unchecked)" % (where(n), ", PR #%s" % n["pr"] if n.get("pr") is not None else "", text_of(n))
                    for n in noted if (n.get("pr") is not None and why_p) or (n.get("pr") is None and n.get("issue") is not None and why_i))
        asked = set()
        if prs:
            if prs["full"]:
                flags.append(("GitHub returned %d merged PRs for %s, the most asked for, so some may be missing." % (GH_LIMIT, repo), repo))
            for p in prs["undated"]:
                flags.append(("%s PR #%d came back from GitHub with no merge time that could be read (%s), so whether it was merged tonight is unchecked." % (repo, p["number"], json.dumps(p.get("mergedAt"))), repo))
            merged = {p["number"] for p in prs["items"] + prs["undated"]}
            for p in sorted(prs["items"], key=lambda p: p["at"]):
                line = "%s PR #%d %s, merged %s" % (repo, p["number"], p.get("title") or "", et_time(p["at"]))
                if (repo, p["number"]) in credits:
                    s, why = credits[(repo, p["number"])]
                    if s:
                        line += ", under %s (%s)" % (s, why)
                    else:
                        flags.append(("%s PR #%d merged with no session accounting for it%s." % (repo, p["number"], " (%s)" % why if why else ""), repo))
                done.append(line)
            for n in notes:
                if n["kind"] == "done" and n.get("repo") == repo and n.get("pr") is not None and n["pr"] not in merged and ("pr", n["pr"]) not in asked:
                    asked.add(("pr", n["pr"]))
                    confirm(repo, "pr", n["pr"], (since, until, past), deadline, done, flags)
        if issues:
            if issues["full"]:
                flags.append(("GitHub returned %d closed issues for %s, the most asked for, so some may be missing." % (GH_LIMIT, repo), repo))
            for i in issues["undated"]:
                flags.append(("%s issue #%d came back from GitHub with no close time that could be read (%s), so whether it was closed tonight is unchecked." % (repo, i["number"], json.dumps(i.get("closedAt"))), repo))
            closed = {i["number"] for i in issues["items"] + issues["undated"]}
            for i in sorted(issues["items"], key=lambda i: i["at"]):
                reason = i.get("stateReason")
                by = refs(i.get("closedByPullRequestsReferences"), repo)
                closers = " and ".join("PR #%d" % n if r == repo.lower() else "%s PR #%d" % (r, n) for r, n in by)
                done.append("%s issue #%d %s, closed %s%s%s" % (repo, i["number"], i.get("title") or "", et_time(i["at"]),
                                                               " by %s" % closers if closers else "",
                                                               " as not planned" if reason == "NOT_PLANNED" else ""))
                # Closed by a PR some session accounts for is accounted for too (#1159).
                if (repo, i["number"]) not in noted_issues and not any(k in accounted for k in by):
                    flags.append(("%s issue #%d closed with no session accounting for it%s." % (repo, i["number"], " (by %s)" % closers if closers else ""), repo))
            for n in notes:
                if n["kind"] == "done" and n.get("repo") == repo and n.get("pr") is None and n.get("issue") is not None and n["issue"] not in closed and ("issue", n["issue"]) not in asked:
                    asked.add(("issue", n["issue"]))
                    confirm(repo, "issue", n["issue"], (since, until, past), deadline, done, flags)
    return {"done": done, "flags": flags, "until": until}


def unread_line(repo, failed):
    """One line for a repository whose reads failed, naming each (#926): a reason shared by both is
    said once, and different reasons are each said beside their read. None when nothing failed."""
    if not failed:
        return None
    names = " and ".join(name for name, _ in failed)
    names = names[0].upper() + names[1:]
    whys = {why for _, why in failed}
    if len(whys) == 1:
        return "%s could not be read from GitHub for %s: %s." % (names, repo, failed[0][1])
    return "%s could not be read from GitHub for %s (%s)." % (names, repo, "; ".join("%s: %s" % f for f in failed))


def confirm(repo, what, number, night, deadline, done, flags):
    """A noted done the search did not return is read by its number before it is called wrong: a
    search answers from an index that can lag (L1014, L119). `night` is (since, until, how a time
    past until is said), the same bound the search used (#1167)."""
    since, until, past = night
    field = "mergedAt" if what == "pr" else "closedAt"
    verb = "merged" if what == "pr" else "closed"
    label = "PR" if what == "pr" else "issue"
    left = int(deadline - time.monotonic())
    why = None
    # Any session can write a note, so only a plain number ever reaches gh's command line.
    if isinstance(number, bool) or not isinstance(number, int) or number <= 0:
        flags.append(("%s %s %s was noted done, but that is not a %s number, so GitHub was not asked." % (repo, label, json.dumps(number), label), repo))
        return
    if left <= 0:
        why = "the report ran out of its %d seconds for GitHub" % GH_TOTAL_S
    else:
        try:
            p = subprocess.run(["gh", what, "view", str(number), "-R", repo, "--json", "number,title,%s" % field],
                               capture_output=True, text=True, timeout=min(GH_TIMEOUT_S, left), errors="replace")
            if p.returncode != 0:
                why = (p.stderr.strip() or "gh exited %d" % p.returncode).splitlines()[0][:300]
            else:
                j = json.loads(p.stdout)
                at = parse_iso(j.get(field)) if isinstance(j, dict) else None
                if at is not None and since <= at <= until:
                    done.append("%s %s #%s %s, %s %s (found by its number; GitHub's search had not listed it)" % (repo, label, number, j.get("title") or "", verb, et_time(at)))
                    return
                # Merged at any time is merged (#2766): before sleep began (a merge under way at
                # bedtime) or in the day, it is said under Done with when, never put to Dan as not
                # done (L11), and never as the night's own work (#1167).
                if at is not None and at > until:
                    done.append("%s %s #%s was noted done and %s %s, %s." % (repo, label, number, verb, et_time(at), past))
                    return
                if at is not None and at < since:
                    done.append("%s %s #%s was noted done and %s %s, before sleep began." % (repo, label, number, verb, et_time(at)))
                    return
        except subprocess.TimeoutExpired:
            why = "gh did not answer within %d seconds" % min(GH_TIMEOUT_S, left)
        except (OSError, ValueError) as e:
            why = "gh could not be read (%s)" % e
    if why:
        flags.append(("%s %s #%s was noted done, and GitHub could not confirm it: %s." % (repo, label, number, why), repo))
    else:
        flags.append(("%s %s #%s was noted done, but GitHub does not show it %s." % (repo, label, number, verb), repo))


def _mark(name):
    """Test seam (#909): with SLEEP_REPORT_MARKS naming a folder, a render drops a marker there at
    each step a test waits on, so the test waits on the step itself, never a fixed time."""
    d = os.environ.get("SLEEP_REPORT_MARKS", "")
    if d:
        try:
            with open(os.path.join(d, "%s.%d" % (name, os.getpid())), "w", errors="replace"):
                pass
        except OSError:
            pass


def _pause():
    """Test seam (#909): with SLEEP_REPORT_PAUSE naming a folder, a render waits after reading the
    notes and before replacing the report until a `go` file is there (at most 30 seconds), so a test
    can hold one render while another runs, the order that loses a note."""
    d = os.environ.get("SLEEP_REPORT_PAUSE", "")
    if not d:
        return
    _mark("paused")
    deadline = time.monotonic() + 30
    while not os.path.exists(os.path.join(d, "go")) and time.monotonic() < deadline:
        time.sleep(0.02)


# How long a render waits for another to finish; SLEEP_REPORT_LOCK_S stands in for it in tests.
_lock_s = os.environ.get("SLEEP_REPORT_LOCK_S", "")
RENDER_LOCK_S = int(_lock_s) if _lock_s.isdigit() else 15


class RenderLock:
    """One render of a night's report at a time, from reading the notes to replacing the report (#909).

    Appending a note stays lockless; only the render is serialised. A render reads the notes after it
    holds the lock, so the one that takes it last reads every note appended before it, and its report
    is the one left in place: two renders can no longer land out of order and put back a report missing
    the newer note. One that cannot take the lock within RENDER_LOCK_S gives up and says so (its note
    is written, and the render holding the lock, the next note's or wake's carries it, L110). flock is
    let go by the kernel when its holder dies, so a killed render never leaves it held (L409)."""

    def __init__(self, path):
        self.path = path
        self.fd = None

    def __enter__(self):
        import fcntl
        try:
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            self.fd = os.open(self.path, os.O_WRONLY | os.O_CREAT | getattr(os, "O_CLOEXEC", 0), 0o600)
        except OSError as e:
            raise Refused("the report's render lock could not be opened at %s (%s)" % (self.path, e.strerror or e))
        deadline = time.monotonic() + RENDER_LOCK_S
        waited = False
        while True:
            try:
                fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return self
            except BlockingIOError:
                if not waited:
                    waited = True
                    _mark("waiting")
                if time.monotonic() >= deadline:
                    os.close(self.fd)
                    self.fd = None
                    raise Refused("another render of this report held it for %d seconds, so this one gave up" % RENDER_LOCK_S)
                time.sleep(0.02)

    def __exit__(self, *exc):
        if self.fd is not None:
            os.close(self.fd)  # closing it lets the flock go
        return False


# The night's merges that deploy (#4920). The scope modes mod keeps one folder a night of each merge
# it let through where a merge deploys, and lib/sleep-deploys.mjs reads it with the mod's own
# nightReport, so no rule of it is written here. At wake it may read GitHub for this long, out of
# the one budget every read of GitHub at wake shares, and node gets a little longer to start.
DEPLOYS_ENTRY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "sleep-deploys.mjs")
DEPLOYS_GH_S = 20
DEPLOYS_START_S = 8
DEPLOYS_UNREAD = "The record of tonight's deploys could not be read (%s), so which merges deployed overnight and how each ended is not known."


def deploy_rows(notes_file, record, final):
    """The rows the report leads with: each merge sleep mode let through where a merge deploys, and
    how its deploy ended, read from GitHub only at wake. Each is {"text", "look", "repo"}, `look`
    true for one Dan is asked about, `repo` the repository it is about or None. A night with no such merge has no folder and no rows; a folder that
    cannot be read is one row saying so and asking for a look, never an empty night (L10)."""
    def unread(why):
        return [{"text": DEPLOYS_UNREAD % why, "look": True, "repo": None}]

    folder = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(notes_file))), "deploys",
                          re.sub(r"[^\w.-]", "_", record["generation"], flags=re.A))
    if not os.path.lexists(folder):
        return []
    budget = min(DEPLOYS_GH_S, GH_TOTAL_S) if final else 0
    words = ["node", "--experimental-strip-types", "--no-warnings", DEPLOYS_ENTRY, "report", folder]
    words += ["final", str(budget * 1000)] if final else ["stored"]
    try:
        p = subprocess.run(words, capture_output=True, text=True, timeout=budget + DEPLOYS_START_S, errors="replace", stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return unread("node did not answer within %d seconds" % (budget + DEPLOYS_START_S))
    except OSError as e:
        return unread("node could not be run: %s" % (e.strerror or e))
    if p.returncode != 0:
        said = " ".join((p.stderr or p.stdout or "").split())[:300]
        return unread("node exited %d%s" % (p.returncode, ": %s" % said if said else ""))
    try:
        rows = json.loads(p.stdout)
    except ValueError:
        rows = None
    if not isinstance(rows, list) or not all(isinstance(r, dict) and isinstance(r.get("text"), str) and isinstance(r.get("look"), bool) for r in rows):
        return unread("node answered something that is not a list of rows")
    return [{"text": r["text"], "look": r["look"], "repo": r.get("repo")} for r in rows]


def render(record_path, record, final):
    path = notes_path(record_path, record)
    github = {"done": [], "flags": []}
    # GitHub's reads take up to GH_TOTAL_S in all, the deploys' first, so they run before the lock,
    # never holding every other render behind them.
    began = time.monotonic()
    deploys = deploy_rows(path, record, final)
    if final:
        # done is read from GitHub, the notes again under the lock.
        github = github_done(record, read_notes(path)[0], now_ms(), max(0, GH_TOTAL_S - int(time.monotonic() - began)))
    with RenderLock(path[:-len(".jsonl")] + ".render.lock"):
        return _render_locked(path, record, final, github, deploys)


def _notes_size(path):
    try:
        return os.path.getsize(path)
    except OSError:
        return -1


RERENDERS = 5


def _render_locked(path, record, final, github, deploys):
    # Rendered again while the notes have grown since they were read, so a note whose own render
    # gave up waiting for this one is in the report all the same (#909); a few times at most.
    for _ in range(RERENDERS):
        size = _notes_size(path)
        dest = _render_once(path, record, final, github, deploys)
        if _notes_size(path) == size:
            break
    return dest


# The kinds every session's report carries whoever wrote them (#1287): how the night began and
# ended, the overnight check, and the limits and usage, which are the whole Mac's, not one session's.
MAC_WIDE = ("start", "woke", "limit", "outward", "unmeasured", "checked", "filed", "usage", "wait")


def session_reports(notes_file, record):
    """Each session's report on a record written since #1287 (reportsPerSession), {session: where},
    from reports/<generation>/<session>.path beside the notes; None on an older record, which keeps
    the one report its `report` names. A path file that cannot be read is refused, naming the
    session, never read as a session with no news (L215)."""
    if record.get("reportsPerSession") is not True:
        return None
    folder = reports_folder(notes_file, record)
    try:
        names = sorted(os.listdir(folder))
    except FileNotFoundError:
        return {}
    except OSError as e:
        raise Refused("the folder of the night's reports could not be read (%s)" % e)
    out = {}
    for name in names:
        if not name.endswith(".path"):
            continue
        try:
            with open(os.path.join(folder, name), errors="replace") as fh:
                dest = fh.read().strip()
        except OSError as e:
            raise Refused("where session %s's report goes could not be read (%s)" % (name[:-len(".path")], e))
        if dest:
            out[name[:-len(".path")]] = placed(folder, dest)
    return out


def reports_folder(notes_file, record):
    """The night's own folder of reports, reports/<generation>/ beside the notes (#1287, #4613)."""
    return os.path.join(os.path.dirname(os.path.dirname(notes_file)), "reports", re.sub(r"[^\w.-]", "_", record["generation"]))


def placed(folder, dest):
    """Where a report recorded as `dest` is written: the night's folder, under the name recorded
    (#4613). A night begun before #4613 recorded its names in ~/Downloads, and a session running a
    scope modes copy loaded before it may still do so, so the folder is never taken from the path."""
    return os.path.join(folder, os.path.basename(dest))


def night_report_path(notes_file):
    """The whole night's report, every session's notes in one (#4613), beside the notes."""
    return notes_file[:-len(".jsonl")] + ".report.md"


UNSAFE_NAME = re.compile(r"[/\\:\x00-\x1f\x7f]")


# How long a session has to name its own report, by its title, before this script names it by id:
# its minute runs every 60 seconds, so two leave it room (a chosen limit, not a measurement).
NAMING_GRACE_MS = 2 * 60 * 1000


def fallback_reports(notes_file, record, notes, named, final, now):
    """A report for every session with news (every worker, and any session that wrote a note of its
    own) that has not named its own (#1287): one that died before it could, or never ran its minute.
    Before the night ends only a session whose first note of its own is past NAMING_GRACE_MS, so a
    session's own name, by its title, is never beaten by this one (lessons review); at the end, every
    session with news. Named as the mod names one, by night, the folder its notes give and the first
    8 characters of its id; a name on the disk already (an earlier sleep the same night) takes (2)
    and on. Recorded by linking the name into place, so whichever is first keeps it."""
    folder = reports_folder(notes_file, record)
    own = [n for n in notes if isinstance(n.get("by"), str) and n["by"] and n["kind"] not in MAC_WIDE]
    if final:
        news = [w for w in record.get("workers") or [] if isinstance(w, str) and w] + [n["by"] for n in own]
    else:
        first = {}
        for n in own:
            if num(n.get("at")):
                first[n["by"]] = min(first.get(n["by"], n["at"]), n["at"])
        news = [sid for sid, at in first.items() if now - at >= NAMING_GRACE_MS]
    out = dict(named)
    for sid in dict.fromkeys(news):
        if sid in out:
            continue
        mine = [n for n in notes if n.get("by") == sid]
        # The folder the session works in first, as the mod names a project; a note's repository can
        # be one it only wrote about (a repository closed for the night, say).
        project = next((os.path.basename(n["cwd"].rstrip("/")) for n in mine if isinstance(n.get("cwd"), str) and n["cwd"].strip("/")), None) \
            or next((n["repo"].split("/")[-1] for n in mine if isinstance(n.get("repo"), str) and "/" in n["repo"]), None)
        stem = " ".join(UNSAFE_NAME.sub(" ", "%s %s%s sleep report" % (record.get("night"), "%s " % project if project else "", sid[:8])).split())
        held = set(out.values())
        for k in range(1, 51):
            dest = os.path.join(folder, "%s%s.md" % (stem, " (%d)" % k if k > 1 else ""))
            if dest not in held and not os.path.exists(dest):
                break
        else:
            raise Refused("no free name was found for session %s's report" % short(sid))
        os.makedirs(folder, exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix=".%s." % sid, suffix=".tmp", dir=folder)
        try:
            with os.fdopen(fd, "w", errors="replace") as fh:
                fh.write(dest)
            os.link(tmp, os.path.join(folder, sid + ".path"))
        except FileExistsError:
            # The session named its own meanwhile: its name stands.
            with open(os.path.join(folder, sid + ".path"), errors="replace") as fh:
                dest = placed(folder, fh.read().strip())
        except OSError as e:
            raise Refused("session %s's report could not be named (%s)" % (short(sid), e))
        finally:
            try:
                os.unlink(tmp)
            except OSError:
                pass
        out[sid] = dest
    return out


def scoped(github, repos):
    """GitHub's reading for one session's report: what was done in the repos it worked, and every
    flag, since what could not be checked belongs to the whole night."""
    low = [r.lower() for r in repos]
    # A repo's own lines only: "o/r PR #3" or "o/r#3: ...", never "o/ra" (lessons review).
    done = [d for d in github.get("done", []) if any(d.lower().startswith(r) and d[len(r):len(r) + 1] in (" ", "#", ":") for r in low)]
    return {**github, "done": done}


def _write(dest, text, what="the report"):
    try:
        os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
        # Written whole beside it and moved into place, so a reader never sees half a report.
        fd, tmp = tempfile.mkstemp(prefix=".sleep-report-", suffix=".tmp", dir=os.path.dirname(dest) or ".")
        try:
            with os.fdopen(fd, "w", errors="replace") as fh:
                fh.write(text)
            os.replace(tmp, dest)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as e:
        raise Refused("%s could not be written to %s (%s)" % (what, dest, e))


def needs_path(notes_file):
    """Where the rows the report says need Dan are kept for the morning (#1665), beside the notes."""
    return notes_file[:-len(".jsonl")] + ".needs.json"


def _write_needs(path, record, rows, final, now):
    body = {"v": 1, "generation": record.get("generation"), "final": bool(final), "at": now, "rows": rows}
    _write(needs_path(path), json.dumps(body, ensure_ascii=False) + "\n", "what the report says needs Dan")


def _render_once(path, record, final, github, deploys):
    notes, bad = read_notes(path)
    now = now_ms()
    dests = session_reports(path, record)
    needs = []
    morning = last_morning(path, record)
    if dests is not None:
        dests = fallback_reports(path, record, notes, dests, final, now)
        # One report per session with news (#1287): its own notes, with the whole Mac's sections.
        texts = {}
        for sid, dest in dests.items():
            mine = [n for n in notes if n.get("by") == sid or n["kind"] in MAC_WIDE]
            repos = {n["repo"] for n in notes if n.get("by") == sid and isinstance(n.get("repo"), str)}
            texts[dest] = build(record, mine, bad, final, now, scoped(github, repos), session=sid, all_notes=notes, morning=morning, deploys=deploys)
        # What needs Dan is the whole night's, once, never once per report (#1665), from the whole
        # night's report, which the morning reads (#4613).
        night = build(record, notes, bad, final, now, github, needs=needs, morning=morning, deploys=deploys)
        _pause()
        for dest, text in texts.items():
            _write(dest, text)
        _write(night_report_path(path), night, "the whole night's report")
        _write_needs(path, record, needs, final, now)
        return "\n".join(texts) if texts else "no session has a report for this night yet"
    text = build(record, notes, bad, final, now, github, needs=needs, morning=morning, deploys=deploys)
    _pause()
    dest = placed(reports_folder(path, record), record["report"])
    _write(dest, text)
    _write(night_report_path(path), text, "the whole night's report")
    _write_needs(path, record, needs, final, now)
    return dest


def main(argv):
    ap = argparse.ArgumentParser(prog="sleep-report.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("start")
    s.add_argument("--record", required=True)
    s.add_argument("--by", required=True)
    n = sub.add_parser("note")
    n.add_argument("--record", required=True)
    n.add_argument("--line", required=True)
    r = sub.add_parser("render")
    r.add_argument("--record", required=True)
    r.add_argument("--final", action="store_true")
    a = ap.parse_args(argv)
    try:
        record = load_record(a.record)
    except Refused as e:
        print(str(e), file=sys.stderr)
        return 2
    try:
        if a.cmd == "start":
            append_note(a.record, record, json.dumps({"kind": "start", "by": a.by, "power": read_power()}))
            print(render(a.record, record, False))
            return 0
        if a.cmd == "note":
            append_note(a.record, record, a.line)
            try:
                render(a.record, record, False)
            except Exception as e:  # any failure at all: the note is written and must not be written twice
                print("the note was written, but the report could not be rendered: %s: %s" % (type(e).__name__, e), file=sys.stderr)
            return 0
        print(render(a.record, record, a.final))
        return 0
    except Refused as e:
        print(str(e), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv[1:]))
