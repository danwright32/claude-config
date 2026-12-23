#!/usr/bin/env python3
"""The one place a test judges how long its subject took on the wall clock (claude-config#5677).

A row that fails when its subject takes more than N seconds fails on a busy Mac with nothing wrong.
So a row states N as the seconds the subject may take on a quiet Mac, and the ceiling it is judged
by is N times how much slower than a quiet Mac this run is, read from a yardstick timed in the same
run, before and after the subject: SPAWNS starts of /bin/sh, the work a busy Mac slows most. A run
no slower than REF_UNIT judges by N itself, so a quiet Mac, or a runner faster than it, judges as
the row always did, and the slowdown a row guards still fails it.

A row whose fault is a fixed wait (the subject waiting out a stand in that sleeps FAULT seconds)
names that wait. Where the scaled ceiling reaches it, the run cannot tell the fault from the load,
and the row is UNMEASURED, never passed or failed.

    wall_yardstick.py begin [<name>]
        prints "<clock> <unit>": the yardstick, then the clock. WALL_YARDSTICK_PLANT=<name>=<seconds>
        (or *=<seconds>, comma separated) sleeps that long once the clock is read: a planted
        slowdown, for a red run.
    wall_yardstick.py within <clock> <unit> <ceiling> [<fault>]
        reads the clock, then the yardstick, and prints "<verdict> <took> <bound> <factor>",
        exiting 0 within, 1 over, 3 unmeasured.
    wall_yardstick.py atleast <clock> <seconds>
        prints the seconds since <clock>, exiting 0 when at least <seconds>, else 1.
    wall_yardstick.py unit
        prints one reading of the yardstick, in seconds.
    wall_yardstick.py factor <unit> [<unit> ...]
        prints how many times slower than a quiet Mac the slowest of those readings is, at least 1.

WALL_YARDSTICK_UNIT=<seconds> sets the yardstick's reading rather than measuring it, for a test of
this helper's own verdicts.

Exits 2 on arguments it cannot read.
"""
import os
import subprocess
import sys
import time

REF_UNIT = 0.040
SPAWNS = 10
SAMPLES = 3


def sample():
    t = time.monotonic()
    for _ in range(SPAWNS):
        subprocess.run(["/bin/sh", "-c", "exit 0"], check=False)
    return time.monotonic() - t


def unit(samples=SAMPLES):
    seam = os.environ.get("WALL_YARDSTICK_UNIT", "")
    if seam:
        return float(seam)
    readings = sorted(sample() for _ in range(samples))
    return readings[len(readings) // 2]


def factor(*units):
    return max([1.0] + [u / REF_UNIT for u in units if u > 0])


def plant(name, env=None):
    spec = (os.environ if env is None else env).get("WALL_YARDSTICK_PLANT", "")
    for item in spec.split(","):
        key, _, seconds = item.partition("=")
        if key and (key == name or key == "*"):
            try:
                time.sleep(float(seconds))
            except ValueError:
                pass


def begin(name=""):
    u = unit()
    t0 = time.monotonic()
    plant(name)
    return t0, u


def judge(t0, unit_before, ceiling, fault=None, took=None):
    took = time.monotonic() - t0 if took is None else took
    f = factor(unit_before, unit())
    bound = ceiling * f
    if fault is not None and bound >= fault:
        verdict = "unmeasured"
    elif took <= bound:
        verdict = "within"
    else:
        verdict = "over"
    return {"verdict": verdict, "took": took, "bound": bound, "factor": f, "ceiling": ceiling, "fault": fault}


def said(v):
    text = "took %.1f s against a ceiling of %.1f s (%g s on a quiet Mac, times %.2f for this run's yardstick)" % (
        v["took"], v["bound"], v["ceiling"], v["factor"])
    if v["verdict"] == "unmeasured":
        text += ", which reaches the %g s the fault it guards takes, so this run cannot tell the two apart" % v["fault"]
    return text


def within(started, ceiling, fault=None, what="a timed row", err=None, took=None):
    """For a python row: started is begin()'s pair. True within, False over; unmeasured says so on err and is True.
    took, when given, is the span judged in place of the time since begin: the fastest of several readings
    taken after it, say, each of which called plant() inside its own timing."""
    v = judge(started[0], started[1], ceiling, fault, took)
    if v["verdict"] == "unmeasured":
        print("SUITE-PART-UNMEASURED %s: %s (claude-config#5677)" % (what, said(v)), file=err or sys.stderr)
    return v["verdict"] != "over", said(v)


def _num(s):
    v = float(s)
    if v != v or v < 0:
        raise ValueError(s)
    return v


def main(argv):
    try:
        cmd = argv[1] if len(argv) > 1 else ""
        if cmd == "begin" and len(argv) in (2, 3):
            t0, u = begin(argv[2] if len(argv) == 3 else "")
            print("%.6f %.6f" % (t0, u))
            return 0
        if cmd == "within" and len(argv) in (5, 6):
            v = judge(_num(argv[2]), _num(argv[3]), _num(argv[4]), _num(argv[5]) if len(argv) == 6 else None)
            print("%s %.2f %.2f %.2f" % (v["verdict"], v["took"], v["bound"], v["factor"]))
            return {"within": 0, "over": 1, "unmeasured": 3}[v["verdict"]]
        if cmd == "atleast" and len(argv) == 4:
            took = time.monotonic() - _num(argv[2])
            print("%.2f" % took)
            return 0 if took >= _num(argv[3]) else 1
        if cmd == "unit" and len(argv) == 2:
            print("%.4f" % unit())
            return 0
        if cmd == "factor" and len(argv) >= 3:
            print("%.2f" % factor(*[_num(a) for a in argv[2:]]))
            return 0
    except ValueError:
        pass
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
