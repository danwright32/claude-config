#!/usr/bin/env python3
"""The one reader a count over the session transcripts takes its files from (claude-config#5949).

    sys.dont_write_bytecode = True  # no __pycache__ left in the installed lib folder
    sys.path.insert(0, os.path.expanduser("~/.claude/hooks/lib"))
    import transcript_records
    reading = transcript_records.read(days=30)   # says on stderr how far back each kind reaches
    for path in reading.paths(): ...             # or paths("sessions"), paths("agents")

    python3 ~/.claude/hooks/lib/transcript_records.py window --days 30
    python3 ~/.claude/hooks/lib/transcript_records.py paths --days 30 [--only sessions|agents]

A script that lists ~/.claude/projects itself gives the age of the oldest file it finds as its
window. Three December counts said 261 days that way: the files that old were a plugin's logs, and
the transcripts reached 30 days at the prompt and 14 for everything else. So this gives the
transcripts alone, by kind, and says for each kind how far back it really reaches.

The kinds are the keep rules' own (keep_rules.transcript_files), so a record is sorted by the rule
that removes it:
  own    sessions run at the prompt
  agent  agent records, in an own session's folder, each agent-*.jsonl and its agent-*.meta.json
  run    every record of a session run in a worktree or a temporary folder, its agents' included
A record is in a window of N days when it was last written at most N days before now.

HOW FAR A KIND REACHES is the nearer of two readings: the oldest record of it that is here, and what
the daily cleanup says it removed (state/keep-rules/removed.log beside the records folder, and the
.1 it rotates to). A record left behind when others of its age went proves nothing about them, so
records older than the last removal less the age the cleanup removes at are not all here.

A .jsonl file in the place of a transcript whose name Claude Code gives none is read and said, so a
change of names never empties a count in silence. Any other .jsonl file under the folder is a
plugin's log: it is counted, said and left out.

read() writes the statement to stderr by itself, so a count cannot forget it. A caller that prints
it with its own results passes say=None and prints reading.statement(). A folder that cannot be
listed is in reading.unread and in the statement; the command line stops there, exit 1, with no path
printed. CLAUDE_HOME names the config folder (default ~/.claude), --root or root= another records
folder, and --now or now= the time in seconds since the epoch, so a test sets the clock.
Exit codes: 0 done, 1 failed (said why), 2 not a valid call.
"""

import sys

sys.dont_write_bytecode = True

import math
import os
import stat
import time
from collections import namedtuple
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import keep_rules  # noqa: E402

DAY = keep_rules.DAY
KINDS = [
    ("own", "Dan's own sessions", (keep_rules.OWN_SESSION,)),
    ("agent", "agent records", (keep_rules.SUBAGENT_KIND,)),
    ("run", "worktree and temporary folder runs", (keep_rules.WORKTREE_KIND, keep_rules.TMP_KIND)),
]
KEYS = [key for key, _, _ in KINDS]
KEY_OF = {rule_kind: key for key, _, rule_kinds in KINDS for rule_kind in rule_kinds}
PARTS = ("all", "sessions", "agents")
YEAR_3000 = 32503680000

Record = namedtuple("Record", "path st part")
Record.__doc__ = 'part is "sessions" or "agents" for a transcript, and None for any other file of a record.'


class NoRecords(Exception):
    """There is no records folder to read, and the message says why."""


def when(t):
    return time.strftime("%Y-%m-%d %H:%M %Z", time.localtime(t))


def days_text(d):
    """A window asked for, as it was asked: 14 days, or 2.5 days."""
    return "%d days" % d if d == int(d) else "%.1f days" % d


def reach_text(r):
    """How far back records really reach, always to a tenth of a day, so 8.0 never reads as a round ask."""
    return "%.1f days" % r


def files_text(n, one, many):
    return "%d %s" % (n, one if n == 1 else many)


class Kind:
    def __init__(self, key, name):
        self.key, self.name = key, name
        self.oldest = None
        self.files = []
        self.no_plain_files = []
        self.older = []
        self.removed, self.last_removed = 0, None

    def whole_from(self):
        """The time from which every record of this kind is here, or None when there are none."""
        if self.oldest is None or self.last_removed is None:
            return self.oldest
        return max(self.oldest, self.last_removed - keep_rules.TRANSCRIPT_DAYS * DAY)

    def reach(self, now):
        """How many days back this kind's records reach, or None when there are none."""
        t = self.whole_from()
        return None if t is None else max(0.0, (now - t) / DAY)


class Reading:
    def __init__(self, root, now, days, wanted):
        self.root, self.now, self.days = root, now, days
        self.start = None if days is None else now - days * DAY
        self.kinds = [Kind(key, name) for key, name, _ in KINDS if key in wanted]
        self.unread = []
        self.other_names = 0
        self.plugin_logs, self.oldest_plugin_log = 0, None
        self.log = os.path.join(os.path.dirname(root), "state", "keep-rules", "removed.log")
        self.log_said = None
        self.log_bad_lines = 0

    def paths(self, only="all"):
        """The transcripts in the window, main sessions first and then agents, each by path."""
        return self.in_order((r for k in self.kinds for r in k.files + k.no_plain_files), only)

    def older(self, only="all"):
        """The transcripts last written before the window, for a count that says how many it passed over."""
        return self.in_order((r for k in self.kinds for r in k.older), only)

    def in_order(self, records, only):
        if only not in PARTS:
            raise ValueError("%r is not one of %s" % (only, ", ".join(PARTS)))
        got = [r for r in records if r.part and only in ("all", r.part)]
        return [r.path for r in sorted(got, key=lambda r: (r.part == "agents", r.path))]

    def reach_fields(self):
        """How far back each kind reaches as name=number, for a line only numbers may stand on."""
        reaches = [(k.key, k.reach(self.now)) for k in self.kinds]
        return ["%s_days=%s" % (key, "n/a" if r is None else "%.1f" % r) for key, r in reaches]

    def short(self):
        """The kinds that do not reach back the window asked for."""
        if self.days is None:
            return []
        return [k for k in self.kinds if k.reach(self.now) is None or k.reach(self.now) < self.days]

    def real_window(self, k):
        r = k.reach(self.now)
        if r is None:
            return "there are none at all"
        if r < self.days:
            return "the window it really has is %s (%s asked)" % (reach_text(r), days_text(self.days)[:-len(" days")])
        return "the window it really has is %s" % days_text(self.days)

    def statement(self, name_folders=True):
        """How far back each kind reaches, what is missing and what was left out, for a person. With
        name_folders False it holds no path, for a result others read."""
        asked = self.days is not None
        out = ["Session records%s, as of %s. %s" % (
            " under " + self.root if name_folders else "", when(self.now),
            "Window asked for: %s, from %s." % (days_text(self.days), when(self.start)) if asked else "No window was asked for.")]
        for k in self.kinds:
            if k.oldest is None:
                line = "  %s: none at all" % k.name
            else:
                line = "  %s: %s%s; the oldest was last written %s (%s back)%s" % (
                    k.name, files_text(len(k.files), "file", "files"), " in the window" if asked else "", when(k.oldest),
                    reach_text((self.now - k.oldest) / DAY), "; " + self.real_window(k) if asked else "")
            if k.removed:
                line += "; %d removed by the daily cleanup, the last on %s, so records last written before %s are not all here" % (
                    k.removed, when(k.last_removed), when(k.last_removed - keep_rules.TRANSCRIPT_DAYS * DAY))
            out.append(line + ".")
        short = self.short()
        if short:
            out.append("  THE WINDOW ASKED FOR (%s) IS LONGER THAN THE RECORDS REACH: %s. A count over it reads only those days of them."
                       % (days_text(self.days), ", ".join(
                           "%s %s" % (k.name, "none" if k.oldest is None else reach_text(k.reach(self.now))) for k in short)))
        elif asked:
            out.append("  Every kind reaches back the %s asked for." % days_text(self.days))
        if self.other_names:
            out.append("  Read too: %s in the place of a transcript under a name Claude Code gives none."
                       % files_text(self.other_names, "file", "files"))
        if self.plugin_logs:
            out.append("  Left out: %s, the oldest %s back." % (
                files_text(self.plugin_logs, ".jsonl file that is a plugin log and no transcript",
                           ".jsonl files that are plugin logs and no transcripts"),
                reach_text((self.now - self.oldest_plugin_log) / DAY)))
        if self.log_said:
            said = self.log_said if name_folders else self.log_said.replace(" at " + self.log, "")
            out.append("  %s, so what was removed is known only by the oldest record left." % said)
        if self.log_bad_lines:
            out.append("  %s of the removal log could not be read." % files_text(self.log_bad_lines, "line", "lines"))
        if self.unread:
            named = "; ".join(self.unread[:5]) + ("; and %d more" % (len(self.unread) - 5) if len(self.unread) > 5 else "")
            out.append("  %s could not be read, so what they hold is missing%s." % (
                files_text(len(self.unread), "folder of records", "folders of records"),
                ": " + named if name_folders else ""))
        return "\n".join(out)


def part_of(parts):
    """Which part a .jsonl file is by its place under the records folder: a session's own transcript,
    an agent's, or None."""
    if len(parts) == 2:
        return "sessions"
    if len(parts) > 3 and "subagents" in parts[2:-1]:
        return "agents"
    return None


def last_written(path, st):
    """A link or a folder where a transcript should be is given its target's time, or None when that
    cannot be read, so the count that opens it is the one to say it could not."""
    if stat.S_ISREG(st.st_mode):
        return st.st_mtime
    try:
        return os.stat(path).st_mtime
    except OSError:
        return None


def jsonl_entries(root, unread):
    """(path, lstat) for everything named *.jsonl under root, whatever it is, following no link. A
    folder that cannot be listed is added to unread; a project's memory folder holds no record."""
    def cannot_list(e):
        if e.filename not in unread:
            unread.append(e.filename)

    for folder, dirs, names in os.walk(root, onerror=cannot_list):
        if os.path.dirname(folder) == root and "memory" in dirs:
            dirs.remove("memory")
        for name in dirs + names:
            if name.endswith(".jsonl"):
                path = os.path.join(folder, name)
                st = keep_rules.lst(path)
                if st is not None:
                    yield path, st


def gather(reading):
    kinds = {k.key: k for k in reading.kinds}
    parts = lambda path: os.path.relpath(path, reading.root).split(os.sep)

    def take(key, path, st, part, written):
        k = kinds.get(key)
        if k is None:
            return
        plain = stat.S_ISREG(st.st_mode)
        if plain and (k.oldest is None or written < k.oldest):
            k.oldest = written
        in_window = reading.start is None or written is None or written >= reading.start
        (k.older if not in_window else k.files if plain else k.no_plain_files).append(Record(path, st, part))

    sorted_already = set()
    for path, st, rule_kind in keep_rules.transcript_files(reading.root, reading.unread):
        sorted_already.add(path)
        take(KEY_OF[rule_kind], path, st, part_of(parts(path)) if path.endswith(".jsonl") else None, st.st_mtime)
    for path, st in jsonl_entries(reading.root, reading.unread):
        if path in sorted_already:
            continue
        where = parts(path)
        part = part_of(where)
        if part is None:
            if stat.S_ISREG(st.st_mode):
                reading.plugin_logs += 1
                if reading.oldest_plugin_log is None or st.st_mtime < reading.oldest_plugin_log:
                    reading.oldest_plugin_log = st.st_mtime
            continue
        reading.other_names += 1
        key = "run" if keep_rules.run_folder(where[0]) else ("own" if part == "sessions" else "agent")
        take(key, path, st, part, last_written(path, st))


def read_removals(reading):
    kinds = {k.key: k for k in reading.kinds}
    found = False
    for path in (reading.log, reading.log + ".1"):
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                lines = fh.read().splitlines()
        except FileNotFoundError:
            continue
        except OSError as e:
            reading.log_said = "The removal log at %s could not be read (%s)" % (path, e.strerror or e)
            found = True
            continue
        found = True
        for line in lines:
            fields = line.split("\t")
            try:
                removed_at = datetime.strptime(fields[0], "%Y-%m-%dT%H:%M:%S%z").timestamp()
            except ValueError:
                reading.log_bad_lines += 1
                continue
            k = kinds.get(KEY_OF.get(fields[2])) if len(fields) > 2 and fields[1] == "removed" else None
            if k is not None:
                k.removed += 1
                k.last_removed = removed_at if k.last_removed is None else max(k.last_removed, removed_at)
    if not found:
        reading.log_said = "No removal log at %s" % reading.log


def read(root=None, days=None, since=None, kinds=None, now=None, say=sys.stderr):
    """The records under root, those last written in the last `days` (or since a time) in hand.
    Raises NoRecords when there is no records folder there."""
    root = os.path.join(keep_rules.claude_home(), "projects") if root is None else os.path.abspath(root)
    now = time.time() if now is None else now
    if since is not None:
        days = (now - since) / DAY
    unknown = [k for k in kinds or () if k not in KEYS]
    if unknown:
        raise ValueError("%s is not a kind of record; the kinds there are: %s" % (", ".join(unknown), ", ".join(KEYS)))
    st = keep_rules.lst(root)
    if st is None:
        raise NoRecords("there is no records folder at %s, so there is nothing to count" % root)
    if stat.S_ISLNK(st.st_mode):
        raise NoRecords("the records folder %s is a link, and a link is never followed, so nothing was counted" % root)
    if not keep_rules.is_dir(st):
        raise NoRecords("%s is not a folder, so there is no records folder to count" % root)
    reading = Reading(root, now, days, kinds or KEYS)
    gather(reading)
    read_removals(reading)
    if say is not None:
        print(reading.statement(), file=say)
    return reading


def number(option, value, least, most):
    try:
        n = float(value)
    except ValueError:
        n = math.nan
    if not math.isfinite(n) or not least < n <= most:
        raise ValueError("%s takes a number above %d and at most %d, not %r" % (option, least, most, value))
    return int(n) if n == int(n) else n


def usage(why):
    print("transcript_records.py: %s. Nothing was read.\n"
          "usage: transcript_records.py window [--days N] [--kinds own,agent,run] [--root DIR] [--now EPOCH]\n"
          "           how far back each kind of record reaches, on stdout\n"
          "       transcript_records.py paths [--days N] [--only sessions|agents] [--kinds ...] [--root DIR] [--now EPOCH]\n"
          "           each transcript in the window, one a line on stdout, and the same statement on stderr" % why, file=sys.stderr)
    return 2


def main(argv):
    sys.stdout.reconfigure(errors="surrogateescape")
    sys.stderr.reconfigure(errors="backslashreplace")
    mode = argv[1] if len(argv) > 1 else ""
    if mode not in ("window", "paths"):
        return usage("the first word is window or paths, not %r" % mode)
    asked, only = {}, "all"
    rest = argv[2:]
    if len(rest) % 2:
        return usage("%s needs a value" % rest[-1])
    for option, value in zip(rest[::2], rest[1::2]):
        try:
            if option == "--days":
                asked["days"] = number(option, value, 0, 36500)
            elif option == "--now":
                asked["now"] = number(option, value, 0, YEAR_3000)
            elif option == "--root":
                asked["root"] = value
            elif option == "--kinds":
                asked["kinds"] = [k.strip() for k in value.split(",") if k.strip()]
                if not asked["kinds"] or set(asked["kinds"]) - set(KEYS):
                    raise ValueError("%r is not a kind of record; the kinds there are: %s" % (value, ", ".join(KEYS)))
            elif option == "--only" and mode == "paths" and value in PARTS[1:]:
                only = value
            else:
                raise ValueError("%s %s is not an option of %s" % (option, value, mode))
        except ValueError as e:
            return usage(str(e))
    try:
        reading = read(say=None, **asked)
    except NoRecords as e:
        print("transcript_records.py: %s." % e, file=sys.stderr)
        return 1
    if reading.unread:
        print(reading.statement(), file=sys.stderr)
        print("transcript_records.py: nothing was given to count, since it would leave those records out.", file=sys.stderr)
        return 1
    if mode == "window":
        print(reading.statement())
        return 0
    print(reading.statement(), file=sys.stderr)
    for path in reading.paths(only):
        print(path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
