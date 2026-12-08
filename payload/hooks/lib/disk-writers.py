#!/usr/bin/env python3
"""Which programs are writing to the disk, by each program's own count of bytes written (claude-config#3589).

    python3 ~/.claude/hooks/lib/disk-writers.py [--seconds N] [--top N]

The disk-full skill ranks folders, but a folder ranking cannot name a WRITER. On 2026-11-24 free
space fell 21 GB in 34 minutes, in bursts with flat stretches between, every folder step came back
clean, and the writer of about half of it was never named. On 2026-11-25 free space fell 88 GB in 23
minutes and no folder step explained it either: the writer was a photo editor's export, holding its
temp files open in a per user temp folder that no `du` of the home folder reaches.

macOS keeps, for every running program, a count of the bytes it has written to disk since it started
(proc_pid_rusage, the field ri_diskio_byteswritten). This reads that count twice, N seconds apart
(10 by default), and prints:
  - free space on the data volume at both readings, so the window's writes can be set against what
    the disk actually lost;
  - how many programs it read, of those it saw at either reading, and how many it could
    NOT read, by who they run as. The count is readable only for programs running as the same user,
    so system services (root) and other system users are never read without a password. Those are
    reported as unread, never as zero (L90);
  - the programs that wrote the most in the window, which answers while something is writing. A
    program that started during the window is listed with its whole count, all of it written in the
    window, or counted on its own line when it cannot be read;
  - one line more when free space fell by much more than the programs read wrote, since the writer
    may then be one it cannot read;
  - the programs that have written the most since they started, with when they started, which still
    answers when the window lands in a flat stretch between bursts.

It is read only: it writes, moves and deletes nothing, and reads nothing but the process table and
the volume's free space.

Bytes written is not space held. A program that writes a temp file and deletes it, or rewrites the
same file, counts every write; a clone or a sparse file can hold less than was written. So a large
figure names a CANDIDATE, and only free space falling by about as much over the same window makes it
the cause.

Exit: 0 read; 2 for a refused --seconds or --top, free space or the process table that could not be
      read, readings in DISK_WRITERS_SAMPLES that could not be read or are not in the shape this
      reads, or no program read at all (never a report of nothing).
Env: DISK_WRITERS_SAMPLES  a JSON file of readings to report on instead of this Mac's, for the tests
     DISK_WRITERS_PATH     the volume whose free space is read (default /System/Volumes/Data)
"""

import argparse
import ctypes
import json
import math
import os
import re
import sys
import time

RUSAGE_INFO_V2 = 2
PROC_PIDTBSDINFO = 3
BSDINFO_SIZE = 136
PROC_PIDT_SHORTBSDINFO = 13
SHORTINFO_SIZE = 64
# rusage_info_v2: a 16 byte uuid, then uint64 fields; ri_proc_start_abstime is the 9th of them and
# ri_diskio_byteswritten the 18th (sys/resource.h).
RU_START = 2 + 8
RU_WRITTEN = 2 + 17


def volume_free(path):
    st = os.statvfs(path)
    return st.f_bavail * st.f_frsize


class Proc:
    """This Mac's process table, read through libproc."""

    def __init__(self):
        self.lib = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)

    def pids(self):
        n = self.lib.proc_listallpids(None, 0)
        if n <= 0:
            raise OSError("proc_listallpids returned %d" % n)
        buf = (ctypes.c_int * (n + 256))()
        n = self.lib.proc_listallpids(buf, ctypes.sizeof(buf))
        if n <= 0:
            raise OSError("proc_listallpids returned %d" % n)
        return [p for p in buf[:n] if p > 0]

    def written(self, pid):
        """(bytes written, start) or None when this user may not read it."""
        ri = (ctypes.c_uint64 * 64)()
        if self.lib.proc_pid_rusage(pid, RUSAGE_INFO_V2, ctypes.byref(ri)) != 0:
            return None
        return ri[RU_WRITTEN], ri[RU_START]

    def owner(self, pid):
        """The uid a program runs as, or None once it has ended. The short record is readable for
        every program, root's included, where the full one is not (measured 2026-11-25: 885 of 886)."""
        b = ctypes.create_string_buffer(SHORTINFO_SIZE)
        if self.lib.proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, b, SHORTINFO_SIZE) != SHORTINFO_SIZE:
            return None
        return int.from_bytes(b.raw[36:40], "little")

    def info(self, pid):
        """(name, start epoch seconds) of a program this user may read, None for what could not be."""
        name = ctypes.create_string_buffer(256)
        got = self.lib.proc_name(pid, name, ctypes.sizeof(name))
        name = name.value.decode("utf-8", "replace") if got > 0 else ""
        b = ctypes.create_string_buffer(BSDINFO_SIZE)
        if self.lib.proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, b, BSDINFO_SIZE) != BSDINFO_SIZE:
            return name or None, None
        if not name:
            name = b.raw[48:80].split(b"\0", 1)[0].decode("utf-8", "replace")
        return name or None, int.from_bytes(b.raw[120:128], "little")


def sample_this_mac(seconds, path):
    proc = Proc()
    me = os.getuid()
    pids = proc.pids()
    free0 = volume_free(path)
    t0 = time.monotonic()
    first = {}
    # Who a program unread now runs as is read now too, before its pid can pass to a program started
    # in the window, which would then lend it its own owner.
    owners = {}
    for pid in pids:
        w = proc.written(pid)
        if w is not None:
            first[pid] = w
        else:
            owners[pid] = proc.owner(pid)
    time.sleep(seconds)
    second = {}
    # A program that started during the window: everything it has written since it started falls in
    # the window, so its whole count is its window figure.
    new = {}
    for pid in first:
        w = proc.written(pid)
        if w is None:
            continue
        if w[1] != first[pid][1]:  # the pid now names another program, started since the first read
            new[pid] = w
        elif w[0] >= first[pid][0]:  # a count that went backwards is not a reading of one program
            second[pid] = w
    seen = set(pids)
    new_unread = 0
    for pid in proc.pids():
        if pid in seen:
            continue
        w = proc.written(pid)
        if w is None:
            new_unread += 1
        else:
            new[pid] = w
    elapsed = time.monotonic() - t0
    free1 = volume_free(path)
    rows = []
    for pid, (w1, _) in second.items():
        name, start = proc.info(pid)
        rows.append({"pid": pid, "name": name or "", "start": start,
                     "lifetime": w1, "window": w1 - first[pid][0]})
    for pid, (w1, _) in new.items():
        name, start = proc.info(pid)
        rows.append({"pid": pid, "name": name or "", "start": start,
                     "lifetime": w1, "window": w1, "new": True})
    # A program seen at either reading and not reported is counted under the reason it is missing
    # (L540). A pid read at the first reading and not as the same program at the second is in "gone",
    # and a new program it now names is a row of its own when it can be read. A new program is in no
    # count when it cannot be read on a pid read at the first reading, or when it took the pid of a
    # program that could not be read then: nothing it can read shows that such a pid changed hands.
    unread = {"root": 0, "other": 0, "gone": len(first) - len(second), "new": new_unread}
    for pid in pids:
        if pid in first:
            continue
        uid = owners[pid]
        if uid is None:
            unread["gone"] += 1
        elif uid == 0:
            unread["root"] += 1
        elif uid != me:
            unread["other"] += 1
        else:
            unread["refused"] = unread.get("refused", 0) + 1
    return {"seconds": elapsed, "free": [free0, free1], "total": len(pids) + len(new) + new_unread,
            "read": len(rows), "unread": unread, "rows": rows}


# The last second of 9999-12-31 UTC, past which localtime() cannot name a date on any platform.
LAST_DATE = 253402300799


def _number(v):
    """A finite number: json.load reads NaN and Infinity as floats, which no figure here can be, and
    reads a whole number of any length as an int, which math.isfinite cannot convert past about 309
    digits; such an int is not a number here either, so it is refused like NaN."""
    if not isinstance(v, (int, float)) or isinstance(v, bool):
        return False
    try:
        return math.isfinite(v)
    except OverflowError:
        return False


# No disk holds an exabyte. Each byte figure is held under it, so the sums and differences the report
# takes of them stay finite, where two figures that each fit a float could add up to infinity.
MAX_BYTES = 10 ** 18


def _bytes(v):
    return _number(v) and abs(v) <= MAX_BYTES


# A process id is a pid_t, and no count of programs can exceed how many pids there are.
MAX_COUNT = 2 ** 31 - 1


def _count(v):
    return isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= MAX_COUNT


def shape_fault(s):
    """What makes a set of readings unusable, or None. Readings handed in through
    DISK_WRITERS_SAMPLES are checked whole before any line is printed, so a file missing a field ends
    in one line naming it, never a traceback and never a report built from the half that was there."""
    if not isinstance(s, dict):
        return "the top level is a %s, not an object" % type(s).__name__
    for key in ("seconds", "free", "total", "read", "unread", "rows"):
        if key not in s:
            return 'no "%s"' % key
    if not _number(s["seconds"]) or s["seconds"] < 0:
        return '"seconds" is not a number of seconds'
    if not (isinstance(s["free"], list) and len(s["free"]) == 2 and all(_bytes(v) for v in s["free"])):
        return '"free" is not two numbers of bytes'
    for key in ("total", "read"):
        if not _count(s[key]):
            return '"%s" is not a count' % key
    u = s["unread"]
    if not isinstance(u, dict):
        return '"unread" is not an object'
    for key in ("root", "other", "gone"):
        if key not in u:
            return 'no "%s" in "unread"' % key
    for key in ("root", "other", "gone", "refused", "new"):
        if key in u and not _count(u[key]):
            return '"%s" in "unread" is not a count' % key
    if not isinstance(s["rows"], list):
        return '"rows" is not a list'
    for i, r in enumerate(s["rows"]):
        if not isinstance(r, dict):
            return "row %d is not an object" % (i + 1)
        for key in ("pid", "name", "lifetime", "window"):
            if key not in r:
                return 'no "%s" in row %d' % (key, i + 1)
        if not _count(r["pid"]):
            return '"pid" in row %d is not a process id' % (i + 1)
        if not isinstance(r["name"], str):
            return '"name" in row %d is not text' % (i + 1)
        for key in ("lifetime", "window"):
            if not _bytes(r[key]):
                return '"%s" in row %d is not a number of bytes' % (key, i + 1)
        if r.get("start") is not None and not (_number(r["start"]) and 0 <= r["start"] <= LAST_DATE):
            return '"start" in row %d is not a time' % (i + 1)
        if not isinstance(r.get("new", False), bool):
            return '"new" in row %d is not true or false' % (i + 1)
    return None


def clean_name(name):
    """The name as it may be printed. A program's name is the last path piece of whatever file was
    run, chosen by whoever named it, and can hold any byte but slash and NUL, so an escape sequence or
    a newline in it would reach the terminal or start a line of its own. Cleaned as check-free-space.sh
    cleans ucomm, so both name a program the same way: the first word (split as awk splits, on spaces,
    tabs and newlines), its last path piece, only letters, digits, dot, underscore, dash and plus, at
    most 16 of them, and "unprintable name" when none is left."""
    if not name:
        return "(no name)"
    words = re.split(r"[ \t\n]+", name.strip(" \t\n"), maxsplit=1)
    piece = words[0].rsplit("/", 1)[-1]
    piece = re.sub(r"[^A-Za-z0-9._+-]", "", piece)[:16]
    return piece or "unprintable name"


def gb(n):
    return "%.1f GB" % (n / 1e9)


def mb(n):
    return "%.0f MB" % (n / 1e6)


def report(s, top):
    out = []
    secs = round(s["seconds"])
    secs = "%d second%s" % (secs, "" if secs == 1 else "s")
    path = os.environ.get("DISK_WRITERS_PATH", "/System/Volumes/Data")
    free0, free1 = s["free"]
    fell = free0 - free1
    # Megabytes for the window: whole gigabytes cannot tell a fall of 1.5 GB from none.
    change = ("fell %s" % mb(fell)) if fell >= 5e5 else ("rose %s" % mb(-fell)) if fell <= -5e5 else "changed by under 1 MB"
    out.append("Free space on %s: %s, then %s %s later (%s)."
               % (path, gb(free0), gb(free1), secs, change))
    u = s["unread"]
    n_unread = u["root"] + u["other"]
    out.append("Read %d of %d programs. %d could not be read without a password (%d run as root, %d as other system users): their writes are unknown, not zero."
               % (s["read"], s["total"], n_unread, u["root"], u["other"]))
    if u.get("refused"):
        out.append("%d running as this user refused the read too: their writes are unknown, not zero." % u["refused"])
    if u["gone"]:
        # The bucket holds every program read at the first reading and not as the same program at
        # the second, beside those that ended before they could be read, so the line may not say
        # they all ended.
        out.append("%d ended or could not be read again, and are left out: their writes are unknown, not zero." % u["gone"])
    if u.get("new"):
        out.append("%d started during the window, could not be read: their writes are unknown, not zero." % u["new"])
    rows = s["rows"]
    in_window = sum(r["window"] for r in rows)
    out.append("")
    out.append("Written in those %s by the programs read, %s in all:" % (secs, mb(in_window)))
    writing = sorted((r for r in rows if r["window"] > 0), key=lambda r: -r["window"])[:top]
    if not writing:
        out.append("  none of them wrote anything in the window")
    for r in writing:
        out.append("  %10.1f MB  %8.1f MB/s  pid %-6d %s%s"
                   % (r["window"] / 1e6, r["window"] / 1e6 / max(s["seconds"], 0.001), r["pid"], clean_name(r["name"]),
                      " (started during the window)" if r.get("new") else ""))
    # Much larger means at least 500 MB more than was read and more than twice it. Free space also
    # moves for reasons no program's count shows (swap, a snapshot, a delete), so a small gap is left
    # unsaid rather than read as an unread writer.
    if fell - in_window >= 5e8 and in_window * 2 < fell:
        out.append("Free space fell %s, and the programs read wrote %s: the fall is larger than what could be read, and the writer may be one this user cannot read."
                   % (mb(fell), mb(in_window)))
    out.append("")
    out.append("Written since each started, highest first:")
    for r in sorted(rows, key=lambda r: -r["lifetime"])[:top]:
        since = time.strftime("%Y-%m-%d %H:%M", time.localtime(r["start"])) if r.get("start") else "start unknown"
        out.append("  %10s  since %s  pid %-6d %s" % (gb(r["lifetime"]), since, r["pid"], clean_name(r["name"])))
    return "\n".join(out)


def main():
    # Names are cleaned to ASCII before they are printed, but DISK_WRITERS_PATH is printed as given,
    # and a byte in it that is not UTF-8 reaches Python as a lone surrogate, which a UTF-8 stdout
    # cannot write; it is shown replaced instead of ending the report.
    sys.stdout.reconfigure(errors="replace")
    ap = argparse.ArgumentParser(description="Which programs are writing to the disk.")
    ap.add_argument("--seconds", type=float, default=10.0)
    ap.add_argument("--top", type=int, default=10)
    a = ap.parse_args()
    if not 0 < a.seconds <= 120:
        print("disk-writers: --seconds must be above 0 and at most 120", file=sys.stderr)
        return 2
    if a.top < 1:
        print("disk-writers: --top must be 1 or more", file=sys.stderr)
        return 2
    fixture = os.environ.get("DISK_WRITERS_SAMPLES")
    path = os.environ.get("DISK_WRITERS_PATH", "/System/Volumes/Data")
    if fixture:
        # A byte that is not UTF-8, in a program's name, is decoded as a replacement character, which
        # the name cleaning then drops, rather than costing the whole report. json.load recurses once
        # per level of nesting, so a deeply nested file is refused like one that is not JSON.
        try:
            with open(fixture, encoding="utf-8", errors="replace") as f:
                s = json.load(f)
        except (OSError, ValueError, RecursionError) as e:
            print("disk-writers: could not read the readings in DISK_WRITERS_SAMPLES (%s): %s" % (fixture, e), file=sys.stderr)
            return 2
        fault = shape_fault(s)
        if fault:
            print("disk-writers: the readings in DISK_WRITERS_SAMPLES (%s) are not in the shape this reads: %s"
                  % (fixture, fault), file=sys.stderr)
            return 2
    else:
        try:
            volume_free(path)
        except OSError as e:
            print("disk-writers: could not read free space on %s: %s" % (path, e), file=sys.stderr)
            return 2
        try:
            s = sample_this_mac(a.seconds, path)
        except (OSError, AttributeError) as e:
            print("disk-writers: could not read the process table: %s" % e, file=sys.stderr)
            return 2
    if not s.get("read"):
        print("disk-writers: no program could be read, so nothing here says who is writing.", file=sys.stderr)
        return 2
    print(report(s, a.top))
    return 0


if __name__ == "__main__":
    sys.exit(main())
