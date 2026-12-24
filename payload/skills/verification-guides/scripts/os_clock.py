#!/usr/bin/env python3
"""The one place a time the operating system keeps is set against the wall clock (claude-config#5625).

The system stamps a process's start, its own boot and its last wake on its own clock. A program
reads the wall clock through time.time(), and the two can stand apart: the nightly shifted clock
run moves the second and not the first (tools/shifted-clock.sh), and so does anything else that
shifts what a program reads without touching the kernel. Code that set one against the other
judged a process a day older or a year younger than it was, and
payload/hooks/test-os-clock.sh fails a new place that does so outside this file and
lib/os-clock.sh, its counterpart for a shell.

This file is kept in two places, byte for byte: payload/hooks/lib/os_clock.py, and
payload/skills/verification-guides/scripts/os_clock.py, because a verification run keeps its own
copy of that skill and reaches nothing outside it. Change both together: test-os-clock.sh fails
when they differ.

  now()                the present moment on the system's clock, in epoch seconds
  ahead()              how far the wall clock is ahead of the system's clock
  on_wall(moment)      where a moment the system keeps falls on the wall clock, so it can be set
                       against a wall clock stamp (a file's time, a transcript's, time.time())
  on_wall_by(moment, clock)  the same for a caller that reads the wall clock through a function a
                       test may stand in for: with a stand in (anything but time.time) and no word on
                       the system's clock, the moment comes back as the test wrote it. So real
                       code hands in time.time itself, never a function that wraps it: a wrapper
                       is taken for a stand in and brings nothing across, and the scan names one
                       (wrapped-clock) only where it is made in the file that hands it in
  lstart(text)        `Wed Nov 25 10:18:10 2026`, a process's start as ps prints it under LC_ALL=C in
                       this machine's zone, in epoch seconds on the system's clock, or None

Where the two are one clock (macOS, where the kernel stamps a start with the same clock a program
reads and there is no /proc) ahead() is exactly 0.0 and on_wall() returns the moment unchanged,
without reading either. Where there is a /proc (Linux) the system's clock is read from it (the boot time of /proc/stat plus the seconds since boot
of /proc/uptime), which nothing a program preloads can move. That boot time is in whole seconds, so
the system's clock is read to within a second and a gap under two seconds is read as none: on a
real clock ahead() is 0.0 there too.

What this cannot do: a wall clock STEPPED between the system stamping a moment and this reading of
it (a clock correction, a clock set by hand) moves a macOS start time against everything read after
the step, and no reading here can tell. Only a shift that holds for the whole comparison is undone.

The two clocks are read in one breath. A caller's own clock setting for a test (a pinned now) is
a third clock, and is set against the system's only where the test says the system's too:

OS_CLOCK_NOW, for a test: the system's clock, in epoch seconds, in place of any reading of it. With
it set, and only then, the wall clock is the `wall` a caller hands in, where it hands one in (a
number, or a function that gives one, which is called only then).
OS_CLOCK_PROC, for a test: the folder read in place of /proc.

Run as a command it prints one reading: now, linux-now <proc folder>, ahead [wall],
on-wall <moment> [wall], on-wall-by <moment> <a stand in wall clock's reading>, lstart <text>.
Exit 1 when the reading could not be made.
"""
import os
import sys
import time

SEAM = "OS_CLOCK_NOW"
PROC_SEAM = "OS_CLOCK_PROC"
LSTART = "%a %b %d %H:%M:%S %Y"
READ_TO_S = 2.0


class Unread(Exception):
    pass


def linux_now(proc="/proc"):
    try:
        with open(os.path.join(proc, "stat"), "rb") as f:
            boot = next(int(line.split()[1]) for line in f if line.startswith(b"btime "))
        with open(os.path.join(proc, "uptime"), "rb") as f:
            up = float(f.read().split()[0])
    except (OSError, ValueError, IndexError, StopIteration) as e:
        raise Unread("the system's clock could not be read from %s (%s: %s)" % (proc, type(e).__name__, e))
    return boot + up


def kept_in():
    proc = os.environ.get(PROC_SEAM, "/proc")
    return proc if os.path.isfile(os.path.join(proc, "uptime")) and os.path.isfile(os.path.join(proc, "stat")) else None


def now():
    said = os.environ.get(SEAM)
    if said is not None:
        try:
            return float(said)
        except ValueError:
            raise Unread("%s is %r, not a time in epoch seconds" % (SEAM, said))
    proc = kept_in()
    return time.time() if proc is None else linux_now(proc)


def ahead(wall=None, pinned=False):
    if SEAM in os.environ:
        gap = (time.time() if wall is None else wall() if callable(wall) else wall) - now()
    elif pinned or kept_in() is None:
        return 0.0
    else:
        gap = time.time() - now()
    return 0.0 if abs(gap) < READ_TO_S else gap


def on_wall(moment, wall=None):
    return moment + ahead(wall)


def on_wall_by(moment, clock):
    return moment + ahead(clock, pinned=clock is not time.time)


def lstart(text):
    try:
        return time.mktime(time.strptime(" ".join(text.split()), LSTART))
    except (ValueError, OverflowError):
        return None


def main(argv):
    try:
        if argv[1:] == ["now"]:
            print("%.6f" % now())
        elif len(argv) == 3 and argv[1] == "linux-now":
            print("%.6f" % linux_now(argv[2]))
        elif len(argv) in (2, 3) and argv[1] == "ahead":
            print("%.6f" % ahead(*[float(a) for a in argv[2:]]))
        elif len(argv) in (3, 4) and argv[1] == "on-wall":
            print("%.6f" % on_wall(*[float(a) for a in argv[2:]]))
        elif len(argv) == 4 and argv[1] == "on-wall-by":
            print("%.6f" % on_wall_by(float(argv[2]), lambda: float(argv[3])))
        elif len(argv) == 3 and argv[1] == "lstart":
            said = lstart(argv[2])
            if said is None:
                return 1
            print("%.6f" % said)
        else:
            sys.stderr.write(__doc__)
            return 64
    except (Unread, ValueError) as e:
        sys.stderr.write("os_clock: %s\n" % e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
