#!/usr/bin/env python3
"""Tests that judge their subject by how long it took on the wall clock (claude-config#5677).

A row that fails when its subject takes more than a few seconds fails on a busy Mac with nothing
wrong, and costs a rerun of a pull request's checks. Every such row goes through the shared
yardstick, lib/wall_yardstick.py (lib/wall-yardstick.sh from a shell suite), which scales the
ceiling by how slow this run is, or judges a count of the work, or the ratio of two spans timed
turn about in the same run. This finds the next one written by hand.

WHAT IT LOOKS FOR, in a test file (test-*.sh, test_*.py, *.test.ts), the stand ins and scripts it
writes included, on any line that is not a comment:
  - shell: an elapsed time, `$((SECONDS - t0))`, `$(( $(date +%s) - t0 ))` or `$((t1 - t0))` of two
    clock readings, compared with -lt, -le, -gt or -ge, or held in a name that is compared so;
  - python: `time.monotonic()`, `time.time()` or `time.perf_counter()` less a reading, compared with
    < <= > >= or handed to assertLess, assertGreater and their kin, or held in a name compared so;
  - typescript, in a *.test.ts: `performance.now()` or `Date.now()` less a reading, compared with
    < <= > >= or handed to toBeLessThan or toBeGreaterThan, or held in a name expected so. A ratio
    of two spans is a same run yardstick and is not reported. A mod test a shell suite writes as a
    fixture is not read as typescript: it is a checker's input, run by nothing but that checker.
It does not see a span returned from a function and compared where it is called, a span carried
through arithmetic into another name, or a span compared in a file named other than above.
A comparison against the hang ceiling (a bound naming HANG: `$HANG_S`, `$FAKE_HANG_S`) is a
stand in's own way out of a hang that only a hang reaches, not a judgement of speed, and is not
reported. Nor is a reading compared with a moment rather than a span (`$SECONDS -ge $deadline`).
A heredoc in a shell test is a program of its own (a stand in, or a fixture another checker reads):
its rows are judged by the names its own body sets, never by a name the script around it set from
the clock. A shell reading retried while it was slow, in a loop that says SUITE-PART-UNMEASURED
once every try was slow, judges nothing by the clock: the comparison only picks which reading is
precise enough to compare, and no slowness fails it.

Reads the paths to judge, relative to --root, one per line on stdin, and judges only the test files
among them. Prints `<path>:<line>: <text>` for each, and exits 1 when there is any.
"""
import argparse
import os
import re
import sys

SH_CLOCK = r"(?:\\?\$\{?SECONDS\}?|\bSECONDS\b|\$\(date \+%s[^)]*\))"
PY_CLOCK = r"(?:\btime\.(?:monotonic|time|perf_counter)\(\))"
SH_CMP = r"(?:-lt|-le|-gt|-ge)"
PY_CMP = r"(?:<=|>=|<|>)"
PY_ASSERT = r"assert(?:Less|Greater|LessEqual|GreaterEqual)\s*\("
HANG = re.compile(r"HANG")


def is_test(path):
    base = os.path.basename(path)
    return (base.startswith("test-") and base.endswith(".sh")) or (base.startswith("test_") and base.endswith(".py")) or base.endswith(".test.ts")


def comment(line):
    s = line.lstrip()
    return s.startswith("#") or s.startswith("//")


def clock_names(lines):
    names = set()
    for ln in lines:
        if comment(ln):
            continue
        for m in re.finditer(r"\b([A-Za-z_]\w*)=\"?" + SH_CLOCK, ln):
            names.add(m.group(1))
        for m in re.finditer(r"\b([A-Za-z_]\w*)\s*=\s*(?:[\w.]*\.)?" + PY_CLOCK, ln):
            names.add(m.group(1))
        for m in re.finditer(r"\b(?:const|let|var)\s+([A-Za-z_]\w*)\s*=\s*(?:Date|performance)\.now\(\)", ln):
            names.add(m.group(1))
    return names


def alt(names):
    return "|".join(re.escape(n) for n in sorted(names)) or "(?!)"


def elapsed_pattern(names, typescript):
    a = alt(names)
    if typescript:
        return re.compile(r"(?:Date|performance)\.now\(\)\s*-\s*\b(?:" + a + r")\b")
    sh_side = r"(?:" + SH_CLOCK + r"|\$?\{?\b(?:" + a + r")\b\}?)"
    sh = r"\(\(\s*" + sh_side + r"\s*-\s*\$?\{?\b(?:" + a + r")\b\}?\s*\)\)"
    py = r"(?:[\w.]*\.)?" + PY_CLOCK + r"\s*-\s*\b(?:" + a + r")\b"
    return re.compile(r"(?:" + sh + r"|" + py + r")")


HEREDOC = re.compile(r"(?<!<)<<-?\s*(['\"]?)([A-Za-z_]\w*)\1")


def heredocs(lines):
    bodies = []
    i = 0
    while i < len(lines):
        m = None if comment(lines[i]) else HEREDOC.search(lines[i])
        if m:
            end = next((j for j in range(i + 1, len(lines)) if lines[j].strip() == m.group(2)), None)
            if end is not None:
                bodies.append(range(i + 1, end))
                i = end
        i += 1
    return bodies


def retried(lines, i):
    for j in range(i + 1, min(i + 5, len(lines))):
        if lines[j].strip() == "done":
            return any("SUITE-PART-UNMEASURED" in lines[k] for k in range(j + 1, min(j + 3, len(lines))))
    return False


def judge_file(path, text):
    lines = text.split("\n")
    if not path.endswith(".sh"):
        return judge_lines(path, lines)
    bodies = heredocs(lines)
    inside = set(k for b in bodies for k in b)
    parts = [[ln if k not in inside else "" for k, ln in enumerate(lines)]]
    parts += [[ln if k in b else "" for k, ln in enumerate(lines)] for b in bodies]
    found = {}
    for part in parts:
        for i, s in judge_lines(path, part):
            if not retried(part, i - 1):
                found[i] = s
    return sorted(found.items())


def judge_lines(path, lines):
    names = clock_names(lines)
    elapsed = elapsed_pattern(names, path.endswith(".ts"))
    spans = set()
    for ln in lines:
        if comment(ln):
            continue
        for m in re.finditer(r"\b([A-Za-z_]\w*)\s*=\s*", ln):
            e = elapsed.search(ln, m.end())
            if e and e.start() - m.end() <= 3:
                spans.add(m.group(1))
    s = alt(spans)
    span_sh = re.compile(r"(?:\$\{?\b(?:" + s + r")\b\}?\"?\s*" + SH_CMP + r"\s*(\S+))|(?:\(\(\s*\b(?:" + s + r")\b\s*" + PY_CMP + r"\s*([^)]+))")
    span_py = re.compile(r"\b(?:" + s + r")\b\s*" + PY_CMP + r"\s*([\w.]+)|" + PY_ASSERT + r"\s*\b(?:" + s + r")\b\s*,\s*([^,)]+)")
    span_ts = re.compile(r"expect\(\s*\b(?:" + s + r")\b\s*\)\s*\.\s*(?:toBeLessThan|toBeGreaterThan)")
    found = []
    for i, ln in enumerate(lines, 1):
        if comment(ln):
            continue
        hit = None
        for m in elapsed.finditer(ln):
            after = ln[m.end():m.end() + 60]
            before = ln[max(0, m.start() - 40):m.start()]
            c = re.match(r"\s*\"?\s*(?:\]\s*)?" + SH_CMP + r"\s*(\S+)", after) or re.match(r"\s*\)?\s*" + PY_CMP + r"\s*([^,)\]]+)", after)
            if c and not HANG.search(c.group(1)):
                hit = ln
            elif re.search(PY_ASSERT + r"\s*$", before) and not HANG.search(after):
                hit = ln
            elif re.search(r"(?:toBeLessThan|toBeGreaterThan)", after):
                hit = ln
        if hit is None and spans:
            for m in list(span_sh.finditer(ln)) + list(span_py.finditer(ln)):
                bound = next((g for g in m.groups() if g), "")
                if not HANG.search(bound):
                    hit = ln
        if hit is None and spans and span_ts.search(ln):
            hit = ln
        if hit is not None:
            found.append((i, ln.strip()))
    return found


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", required=True)
    args = ap.parse_args(argv[1:])
    bad = []
    for rel in sys.stdin.read().split("\n"):
        rel = rel.strip()
        if not rel or not is_test(rel):
            continue
        try:
            with open(os.path.join(args.root, rel), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError as e:
            print("%s: could not be read (%s)" % (rel, e), file=sys.stderr)
            return 2
        for i, s in judge_file(rel, text):
            bad.append("%s:%d: %s" % (rel, i, s[:200]))
    for b in bad:
        print(b)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
