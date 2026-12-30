#!/usr/bin/env python3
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


class NoRecords(Exception):
    pass


def when(t):
    return time.strftime("%Y-%m-%d %H:%M %Z", time.localtime(t))


def days_text(d):
    return "%d days" % d if d == int(d) else "%.1f days" % d


def reach_text(r):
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
        if self.oldest is None or self.last_removed is None:
            return self.oldest
        return max(self.oldest, self.last_removed - keep_rules.TRANSCRIPT_DAYS * DAY)

    def reach(self, now):
        t = self.whole_from()
        return None if t is None else max(0.0, (now - t) / DAY)

    def removals_text(self):
        return "%d removed by the daily cleanup, the last on %s, so records last written before %s are not all here" % (
            self.removed, when(self.last_removed), when(self.last_removed - keep_rules.TRANSCRIPT_DAYS * DAY))

    def what_ends_the_reach(self):
        if self.whole_from() == self.oldest:
            return "the oldest was last written %s" % when(self.oldest)
        return self.removals_text()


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
        return self.in_order((r for k in self.kinds for r in k.files + k.no_plain_files), only)

    def older(self, only="all"):
        return self.in_order((r for k in self.kinds for r in k.older), only)

    def in_order(self, records, only):
        if only not in PARTS:
            raise ValueError("%r is not one of %s" % (only, ", ".join(PARTS)))
        got = [r for r in records if r.part and only in ("all", r.part)]
        return [r.path for r in sorted(got, key=lambda r: (r.part == "agents", r.path))]

    def reach_fields(self):
        reaches = [(k.key, k.reach(self.now)) for k in self.kinds]
        return ["%s_days=%s" % (key, "n/a" if r is None else "%.1f" % r) for key, r in reaches]

    def short(self):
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
                line += "; " + k.removals_text()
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
    if len(parts) == 2:
        return "sessions"
    if len(parts) > 3 and "subagents" in parts[2:-1]:
        return "agents"
    return None


def last_written(path, st):
    if stat.S_ISREG(st.st_mode):
        return st.st_mtime
    try:
        return os.stat(path).st_mtime
    except OSError:
        return None


def jsonl_entries(root, unread):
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
