#!/usr/bin/env python3
"""The one place a test judges how long its subject took on the wall clock (claude-config#5677).

A row that fails when its subject takes more than N seconds fails on a busy Mac with nothing wrong.
So a row states N as the seconds the subject may take on a quiet Mac, and the ceiling it is judged
by is N times how much slower than a quiet Mac this run is, read from a yardstick timed in the same
run, before and after the subject: SPAWNS starts of /bin/sh, the work a busy Mac slows most. A run
no slower than REF_UNIT judges by N itself, so a quiet Mac, or a runner faster than it, judges as
the row always did, and the slowdown a row guards still fails it.

A row whose fault is a fixed wait (the subject waiting out a stand in that sleeps FAULT seconds)
names that wait. It is judged by its scaled ceiling like any other row, so a subject that ignores a
shorter deadline of its own still fails. Only one that took FAULT or more, on a run whose scaled
ceiling reaches FAULT too, is UNMEASURED, never passed or failed: that run cannot tell the fault
from the load.

    wall_yardstick.py begin [<name>]
        prints "<clock> <unit>": the yardstick, then the clock. WALL_YARDSTICK_PLANT=<name>=<seconds>
        (or *=<seconds>, comma separated) sleeps that long once the clock is read: a planted
        slowdown, for a red run.
    wall_yardstick.py within <clock> <unit> <ceiling> [<fault>]
        reads the clock, then the yardstick, and prints "<verdict> <took> <bound> <factor>",
        exiting 0 within, 1 over, 3 unmeasured.
    wall_yardstick.py within-reference <clock> <unit> <reference> <slack> [<fault>]
        the same, judged against a run of the same subject timed in this run (<reference> seconds)
        plus <slack> seconds, a bound that already carries this run's speed and is not scaled again.
    wall_yardstick.py atleast <clock> <seconds>
        prints the seconds since <clock>, exiting 0 when at least <seconds>, else 1.
    wall_yardstick.py deadline <seconds> [<fault>]
        prints <seconds> times how much slower than a quiet Mac a reading taken now is, rounded up
        to a whole number: the deadline to hand timeout or bounded_run, so a kill comes at that
        many seconds of a quiet Mac's work. 0 stays 0. With the seconds the fault the kill guards
        takes, it exits 3 where the scaled deadline reaches them: a kill that late cannot catch it.
    wall_yardstick.py scaled <unit>|now <seconds> [<most>]
        prints <seconds> times the factor of that one reading (the one wall_begin took, or one taken
        now), rounded up to a whole number, never above <most> and never under <seconds> itself. A
        row's kills, deadlines and slack all come from the reading its span began with, so none of
        them can fall inside the ceiling it is judged by. 0 stays 0.
    wall_yardstick.py unit
        prints one reading of the yardstick, in seconds.
    wall_yardstick.py factor <unit> [<unit> ...]
        prints how many times slower than a quiet Mac the slowest of those readings is, at least 1.

WALL_YARDSTICK_UNIT=<seconds> sets the yardstick's reading rather than measuring it (quiet for a
quiet Mac's own, so a nested run applies the figures its parent already scaled as they are), and
WALL_YARDSTICK_TOOK=<seconds> the seconds every judged span took rather than reading the clock, for
a test of this helper's own verdicts that the load of the run cannot move.

WALL_YARDSTICK_LOG=<file> appends one line for each judgement: the row's name (WALL_YARDSTICK_NAME
from a shell row), its verdict, the seconds it took, its quiet Mac ceiling, the factor, the quicker
of its two yardstick readings and the fault's wait or -. That is how a row's quiet Mac cost is read,
from a run at a known load, to set its ceiling.

Exits 2 on arguments it cannot read.
"""
import functools
import math
import os
import subprocess
import sys
import time

REF_UNIT = 0.040
SPAWNS = 10
SAMPLES = 3
_CLOCK = functools.partial(time.clock_gettime, time.CLOCK_MONOTONIC)
_POPEN = subprocess.Popen
_SLEEP = time.sleep


def sample():
    t = _CLOCK()
    for _ in range(SPAWNS):
        _POPEN(["/bin/sh", "-c", "exit 0"]).wait()
    return _CLOCK() - t


def unit(samples=SAMPLES):
    seam = os.environ.get("WALL_YARDSTICK_UNIT", "")
    if seam == "quiet":
        return REF_UNIT
    if seam:
        return float(seam)
    readings = sorted(sample() for _ in range(samples))
    return readings[len(readings) // 2]


def _took(t0):
    seam = os.environ.get("WALL_YARDSTICK_TOOK", "")
    if seam:
        return float(seam)
    return _CLOCK() - t0


def factor(*units):
    return max([1.0] + [u / REF_UNIT for u in units if u > 0])


def plant(name, env=None):
    spec = (os.environ if env is None else env).get("WALL_YARDSTICK_PLANT", "")
    for item in spec.split(","):
        key, _, seconds = item.partition("=")
        if key and (key == name or key == "*"):
            try:
                wait = float(seconds)
            except ValueError:
                raise ValueError("WALL_YARDSTICK_PLANT holds %r, whose seconds cannot be read, so no slowdown would be planted" % item)
            _SLEEP(wait)


def begin(name=""):
    u = unit()
    t0 = _CLOCK()
    plant(name)
    return t0, u


def judge(t0, unit_before, ceiling, fault=None, took=None, name=None, reference=None):
    took = _took(t0) if took is None else took
    u = unit()
    f = factor(unit_before, u)
    bound = ceiling * f if reference is None else reference + ceiling
    if took <= bound and (fault is None or took < fault):
        verdict = "within"
    elif fault is not None and took >= fault and bound >= fault:
        verdict = "unmeasured"
    else:
        verdict = "over"
    v = {"verdict": verdict, "took": took, "bound": bound, "factor": f, "ceiling": ceiling, "fault": fault, "reference": reference}
    record(name or os.environ.get("WALL_YARDSTICK_NAME", "") or "a timed row", v, min(unit_before, u))
    return v


def record(name, v, quickest):
    path = os.environ.get("WALL_YARDSTICK_LOG", "")
    if not path:
        return
    try:
        with open(path, "a", encoding="utf-8", errors="replace") as f:
            f.write("%s\t%s\t%.3f\t%g\t%.2f\t%.4f\t%s\n" % (
                name, v["verdict"], v["took"], v["ceiling"], v["factor"], quickest, "-" if v["fault"] is None else "%g" % v["fault"]))
    except OSError as e:
        print("wall_yardstick: could not record %s in WALL_YARDSTICK_LOG %s: %s" % (name, path, e), file=sys.stderr)


def said(v):
    if v.get("reference") is None:
        text = "took %.1f s against a ceiling of %.1f s (%g s on a quiet Mac, times %.2f for this run's yardstick)" % (
            v["took"], v["bound"], v["ceiling"], v["factor"])
    else:
        text = "took %.1f s against a ceiling of %.1f s (the same subject timed in this run, %.1f s, plus %g s)" % (
            v["took"], v["bound"], v["reference"], v["ceiling"])
    if v["verdict"] == "unmeasured":
        text += ", which reaches the %g s the fault it guards takes, so this run cannot tell the two apart" % v["fault"]
    return text


def within(started, ceiling, fault=None, what="a timed row", err=None, took=None):
    v = judge(started[0], started[1], ceiling, fault, took, what)
    if v["verdict"] == "unmeasured":
        print("SUITE-PART-UNMEASURED %s: %s (claude-config#5677)" % (what, said(v)), file=err or sys.stderr)
    return v["verdict"] != "over", said(v)


def scaled(started, seconds, most=None):
    if seconds <= 0:
        return 0
    v = int(math.ceil(round(seconds * factor(started[1]), 6)))
    if most is not None:
        v = max(int(math.ceil(seconds)), min(v, int(most)))
    return v


def deadline(seconds):
    return scaled((None, unit()), seconds)


def at_least(started, seconds):
    took = _took(started[0])
    return took >= seconds, "took %.2f s, against at least %g s" % (took, seconds)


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
            print("%s %.2f %.2f %.2f" % (v["verdict"].replace(" ", "-"), v["took"], v["bound"], v["factor"]))
            return {"within": 0, "over": 1, "unmeasured": 3}[v["verdict"]]
        if cmd == "within-reference" and len(argv) in (6, 7):
            v = judge(_num(argv[2]), _num(argv[3]), _num(argv[5]), _num(argv[6]) if len(argv) == 7 else None, reference=_num(argv[4]))
            print("%s %.2f %.2f %.2f" % (v["verdict"].replace(" ", "-"), v["took"], v["bound"], v["factor"]))
            return {"within": 0, "over": 1, "unmeasured": 3}[v["verdict"]]
        if cmd == "atleast" and len(argv) == 4:
            took = _took(_num(argv[2]))
            print("%.2f" % took)
            return 0 if took >= _num(argv[3]) else 1
        if cmd == "deadline" and len(argv) in (3, 4):
            d = deadline(_num(argv[2]))
            print(d)
            return 3 if len(argv) == 4 and d > 0 and d >= _num(argv[3]) else 0
        if cmd == "scaled" and len(argv) in (4, 5):
            u = unit() if argv[2] == "now" else _num(argv[2])
            print(scaled((None, u), _num(argv[3]), _num(argv[4]) if len(argv) == 5 else None))
            return 0
        if cmd == "unit" and len(argv) == 2:
            print("%.4f" % unit())
            return 0
        if cmd == "factor" and len(argv) >= 3:
            print("%.2f" % factor(*[_num(a) for a in argv[2:]]))
            return 0
    except ValueError as e:
        if str(e).startswith("WALL_YARDSTICK_PLANT"):
            print("wall_yardstick: %s" % e, file=sys.stderr)
            return 2
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
