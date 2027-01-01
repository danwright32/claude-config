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
    def __init__(self, said, root):
        super().__init__(said % root)
        self.unnamed = said % "the path given"


def when(t):
    return time.strftime("%Y-%m-%d %H:%M %Z", time.localtime(t))


def days_text(d):
    return "%s %s" % (days_figure(d), "day" if d == 1 else "days")


def days_figure(d):
    return "%d" % d if d == int(d) else "%.1f" % d


def reach_text(r):
    return "%.1f days" % r


def files_text(n, one, many):
    return "%d %s" % (n, one if n == 1 else many)


UNREAD_FOLDERS = "folders of records that could not be listed or are links"


def why_unread(folder):
    if os.path.islink(folder):
        return "folder is a link, which is never followed"
    try:
        os.listdir(folder)
    except OSError as e:
        return "folder cannot be listed: %s" % (e.strerror or e)
    return "folder could not be listed"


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
        return "%s removed by the daily cleanup, which last removed a record on %s, so records last written before %s are not all here" % (
            files_text(self.removed, "transcript", "transcripts"), when(self.last_removed), when(self.last_removed - keep_rules.TRANSCRIPT_DAYS * DAY))

    def empty(self):
        return not (self.files or self.older or self.no_plain_files)

    def no_reach_text(self):
        return "none at all" if self.empty() else "none under a name that tells how far back they go"

    def what_ends_the_reach(self):
        if self.whole_from() == self.oldest:
            return "the oldest was last written %s" % when(self.oldest)
        return self.removals_text()


class Reading:
    def __init__(self, root, now, start, until, wanted):
        self.root, self.now, self.start, self.until = root, now, start, until
        self.end = now if until is None else until
        self.days = None if start is None else round((self.end - start) / DAY, 6)
        self.kinds = [Kind(key, name) for key, name, _ in KINDS if key in wanted]
        self.unread = []
        self.other_names = 0
        self.left_out, self.oldest_left_out = 0, None
        self.log = os.path.join(os.path.dirname(root), "state", "keep-rules", "removed.log")
        self.log_said = None
        self.log_unread = []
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
        return self.days_fields("days", lambda k: k.reach(self.now))

    def window_fields(self):
        return self.days_fields("window_days", self.days_of_window)

    def days_fields(self, name, days_of):
        days = [(k.key, days_of(k)) for k in self.kinds]
        return ["%s_%s=%s" % (key, name, "n/a" if d is None else "%.1f" % d) for key, d in days] + [
            "folders_unread=%d" % len(self.unread), "removal_log_unread=%d" % len(self.log_unread),
            "removal_log_bad_lines=%d" % self.log_bad_lines]

    def days_of_window(self, k):
        whole_from = k.whole_from()
        return None if whole_from is None else max(0.0, (self.end - max(whole_from, self.start)) / DAY)

    def short(self):
        if self.start is None:
            return []
        return [k for k in self.kinds if k.whole_from() is None or k.whole_from() > self.start]

    def removals_all_known(self):
        return not (self.log_unread or self.log_bad_lines)

    def start_text(self):
        return "the %s asked for" % days_text(self.days) if self.until is None else "to the start of that window"

    def real_window(self, k):
        whole_from = k.whole_from()
        if whole_from is None:
            return "there are " + k.no_reach_text()
        if whole_from <= self.start:
            if not self.removals_all_known():
                return "the oldest record goes back %s, and what was removed since is not all known" % self.start_text()
            return "the window it really has is %s" % days_text(self.days)
        if self.until is not None and whole_from >= self.end:
            return "it has none of that window"
        return "the window it really has is %s%s (%s asked)%s" % (
            reach_text(self.days_of_window(k)), "" if self.removals_all_known() else " at most",
            days_figure(self.days), "" if self.removals_all_known() else ", since what was removed is not all known")

    def real_reach(self, k):
        if k.whole_from() == k.oldest:
            return ""
        return ", but it really reaches back %s%s" % (
            reach_text(k.reach(self.now)),
            "" if self.removals_all_known() else " at most, since what was removed is not all known")

    def window_text(self):
        if self.start is None:
            return "No window was asked for."
        return "Window asked for: %s, from %s%s." % (
            days_text(self.days), when(self.start), "" if self.until is None else " to " + when(self.until))

    def short_text(self, short):
        if self.until is None:
            return "THE WINDOW ASKED FOR (%s) IS LONGER THAN THE RECORDS REACH: %s. A count over it reads only those days of them." % (
                days_text(self.days), ", ".join(
                    "%s %s" % (k.name, k.no_reach_text() if k.oldest is None else reach_text(k.reach(self.now))) for k in short))
        return "THE WINDOW ASKED FOR BEGINS BEFORE THE RECORDS DO: %s. A count over it reads only what was written since then." % (
            ", ".join("%s %s" % (k.name, k.no_reach_text() if k.oldest is None else "from " + when(k.whole_from())) for k in short))

    def log_lines(self, name_folders=True):
        out = []
        if self.log_said:
            before, path, after = self.log_said
            out.append("%s%s%s, so what was removed is known only by the oldest record left." % (
                before, " at " + path if name_folders else "", after))
        if self.log_bad_lines:
            out.append("%s of the removal log could not be read." % files_text(self.log_bad_lines, "line", "lines"))
        return out

    def statement(self, name_folders=True):
        asked = self.start is not None
        in_hand = "" if not asked else " in the window" if self.until is None else " last written since it began"
        out = ["Session records%s, as of %s. %s" % (
            " under " + self.root if name_folders else "", when(self.now), self.window_text())]
        for k in self.kinds:
            counted = files_text(sum(1 for r in k.files if r.part), "transcript", "transcripts") + in_hand
            if k.empty():
                line = "  %s: none at all" % k.name
            elif k.oldest is None:
                line = "  %s: %s, %s" % (k.name, counted, k.no_reach_text())
            else:
                line = "  %s: %s; the oldest record was last written %s (%s back)%s" % (
                    k.name, counted, when(k.oldest),
                    reach_text((self.now - k.oldest) / DAY), "; " + self.real_window(k) if asked else self.real_reach(k))
            if k.last_removed is not None:
                line += "; " + k.removals_text()
            out.append(line + ".")
        short = self.short()
        if short:
            out.append("  " + self.short_text(short))
        elif asked:
            out.append(("  Every kind reaches back %s." if self.removals_all_known() else
                        "  The oldest record of every kind goes back %s, and what was removed since is not all known.") % self.start_text())
        if self.other_names:
            out.append("  Read too: %s in the place of a transcript under a name Claude Code gives none."
                       % files_text(self.other_names, "file", "files"))
        no_plain_files = sum(len(k.no_plain_files) for k in self.kinds)
        if no_plain_files:
            out.append("  Handed over but not counted above: %s in the place of a transcript."
                       % files_text(no_plain_files, "link or folder", "links or folders"))
        if self.left_out:
            out.append("  Left out of every count: %s, the oldest %s back." % (
                files_text(self.left_out, ".jsonl file that is no transcript", ".jsonl files that are no transcripts"),
                reach_text((self.now - self.oldest_left_out) / DAY)))
        out += ["  " + line for line in self.log_lines(name_folders)]
        if self.unread:
            named = "; ".join(self.unread[:5]) + ("; and %d more" % (len(self.unread) - 5) if len(self.unread) > 5 else "")
            linked = sum(1 for path in self.unread if os.path.islink(path))
            out.append("  %s could not be read%s, so what they hold is missing%s." % (
                files_text(len(self.unread), "folder of records", "folders of records"),
                " (%s of them %s never followed)" % (linked, "a link, which is" if linked == 1 else "links, which are") if linked else "",
                ": " + named if name_folders else ""))
        return "\n".join(out)


def part_of(parts):
    if not parts[-1].endswith(".jsonl"):
        return None
    if len(parts) == 2:
        return "sessions"
    if len(parts) > 3 and "subagents" in parts[2:-1] and keep_rules.SUBAGENT_FILE.match(parts[-1]):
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
        if folder == root or os.path.dirname(folder) == root:
            unread += [os.path.join(folder, name) for name in dirs if os.path.islink(os.path.join(folder, name))
                       and (folder == root or keep_rules.SESSION_DIR.match(name))]
        for name in dirs + names:
            if name.endswith(".jsonl"):
                path = os.path.join(folder, name)
                st = keep_rules.lst(path)
                if st is not None:
                    yield path, st


def gather(reading):
    kinds = {k.key: k for k in reading.kinds}
    parts = lambda path: os.path.relpath(path, reading.root).split(os.sep)

    def take(key, path, st, part, written, ordinary_name):
        k = kinds.get(key)
        if k is None:
            return
        plain = stat.S_ISREG(st.st_mode)
        if ordinary_name and (k.oldest is None or written < k.oldest):
            k.oldest = written
        in_window = reading.start is None or written is None or written >= reading.start
        reading.other_names += in_window and plain and not ordinary_name
        (k.older if not in_window else k.files if plain else k.no_plain_files).append(Record(path, st, part))

    def leave_out(st):
        if stat.S_ISREG(st.st_mode):
            reading.left_out += 1
            if reading.oldest_left_out is None or st.st_mtime < reading.oldest_left_out:
                reading.oldest_left_out = st.st_mtime

    sorted_already = set()
    for path, st, rule_kind in keep_rules.transcript_files(reading.root, reading.unread):
        sorted_already.add(path)
        part = part_of(parts(path))
        if part is None and path.endswith(".jsonl"):
            leave_out(st)
            continue
        take(KEY_OF[rule_kind], path, st, part, st.st_mtime, ordinary_name=True)
    for path, st in jsonl_entries(reading.root, reading.unread):
        if path in sorted_already:
            continue
        where = parts(path)
        part = part_of(where)
        if part is None:
            leave_out(st)
            continue
        key = "run" if keep_rules.run_folder(where[0]) else ("own" if part == "sessions" else "agent")
        take(key, path, st, part, last_written(path, st), ordinary_name=False)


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
            reading.log_said = ("The removal log", path, " could not be read (%s)" % (e.strerror or type(e).__name__))
            reading.log_unread.append(path)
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
                below_projects = fields[-1].rpartition(os.sep + "projects" + os.sep)[2]
                k.removed += part_of(below_projects.split(os.sep)) is not None
                k.last_removed = removed_at if k.last_removed is None else max(k.last_removed, removed_at)
    if not found:
        reading.log_said = ("No removal log", reading.log, "")


def read(root=None, days=None, since=None, until=None, kinds=None, now=None, say=sys.stderr):
    root = os.path.join(keep_rules.claude_home(), "projects") if root is None else os.path.abspath(root)
    now = time.time() if now is None else now
    if until is not None and until >= now:
        until = None
    if since is None and days is not None:
        since = (now if until is None else until) - days * DAY
    unknown = [k for k in kinds or () if k not in KEYS]
    if unknown:
        raise ValueError("%s is not a kind of record; the kinds there are: %s" % (", ".join(unknown), ", ".join(KEYS)))
    st = keep_rules.lst(root)
    if st is None:
        raise NoRecords("there is no records folder at %s, so there is nothing to count", root)
    if stat.S_ISLNK(st.st_mode):
        raise NoRecords("the records folder at %s is a link, and a link is never followed, so nothing was counted", root)
    if not keep_rules.is_dir(st):
        raise NoRecords("%s is not a folder, so there is no records folder to count", root)
    reading = Reading(root, now, since, until, kinds or KEYS)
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
