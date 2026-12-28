#!/usr/bin/env python3
"""The drafts gate suites' yardstick: a fixed workload a machine's speed is read by (#2918, #4991).

    python3 lib/gate-yardstick.py <samples>

prints that many samples of it timed by the wall clock, one a line in seconds to four places, and
exits 2 on a count it cannot take. The scripts suite times its budget row's judgement by the wall
clock, so its yardstick is timed the same way: a runner whose cores are busy slows both alike.

Imported, sample(clock) times one sample by the clock it is handed; the drafts gate's cost
suites hand it time.process_time, as they time the gate.

The workload shares no code and no input with the gate (Dan's decision of 2026-11-15): it cuts a
made up shell-like text into tokens with a pattern, counts them in a dict through a small function,
and walks each line's quotes with str.find, the kinds of work the gate does, so a slower machine or
Python slows both alike. Changing it changes every reading divided by it, the lines fitted to
those readings included, so it is not changed to make a reading pass.
"""
import re
import sys
import time

WORDS = ("alpha", "beta", "gamma", "delta", "eps", "zeta", "theta", "iota", "kappa", "lambda", "mu")
LINES = []
for i in range(2400):
    a, b, c, d = (WORDS[(i * k) % len(WORDS)] for k in (1, 3, 5, 7))
    LINES.append("%s_%d \"%s ${%s}\" | %s=%d; %s '%s' # %s %d" % (a, i % 97, b, c, d, i, a, c, b, i * 7))
TOKEN = re.compile(r"\"[^\"]*\"|'[^']*'|\$\{?\w+\}?|[A-Za-z_]\w*=|\w+|[|;&#]")


def keep(tok, seen):
    k = tok[:3]
    seen[k] = seen.get(k, 0) + 1
    return len(tok)


def sample(clock):
    """Seconds one run of the workload took by clock."""
    t = clock()
    seen, total = {}, 0
    for _ in range(10):
        for text in LINES:
            for m in TOKEN.finditer(text):
                total += keep(m.group(0), seen)
            q = text.find('"')
            while q >= 0:
                q = text.find('"', q + 1)
            total += len(text.split()) + (text.rfind("#") > 0)
    return clock() - t


def main(argv):
    try:
        n = int(argv[1]) if len(argv) == 2 else 0
    except ValueError:
        n = 0
    if n < 1:
        print("usage: gate-yardstick.py <samples>, a number of samples of 1 or more", file=sys.stderr)
        return 2
    for _ in range(n):
        print("%.4f" % sample(time.perf_counter))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
