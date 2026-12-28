"""Names, on a CI run, any suite whose time grew by more than half against its own recent median.

    python3 tools/ci-suite-growth.py collect --results DIR --root ROOT --part N > suite-seconds.tsv
    python3 tools/ci-suite-growth.py judge --parts DIR --store DIR [--summary FILE]

collect reads the runner's results folder (HOOK_TESTS_RESULTS, payload/hooks/run-all-tests.sh),
where each suite that ended has <name>.sec and <name>.rc, the name being the suite's path inside
payload/ or its whole path outside it, '%' written %25 and '/' written %2F. It prints one line per
suite that passed, `<part>\t<path in the repository>\t<seconds>`. A suite that failed, one with no
exit status (killed), seconds that are not a whole number and a path outside ROOT are not readings.

judge reads every suite-seconds.tsv under --parts, compares each suite's seconds with the earlier
readings kept in <store>/suite-history/<key> (the key encoded as the runner's suite_key encodes:
newest first, one line, at most WINDOW of them), then puts this run's reading first. A suite is
named when all of these hold:

  - it has at least MIN_SAMPLES earlier readings; with fewer it is unmeasured, and only counted;
  - its seconds are more than GROWTH times the median of its last WINDOW readings, that median
    first scaled by its part's pace (below);
  - they are at least FLOOR_SECONDS more than that scaled median, since a reading is whole seconds
    and a 2 second suite reading 4 is not news;
  - they are more than every one of those readings, so a time it has already reached lately is not
    named again, and a lasting slow down is named on the first run that shows it.

A part's pace is the median, over its suites with at least MIN_SAMPLES readings and a median of at
least 5 seconds, of seconds over median, when there are at least MIN_SAMPLES such suites, and never
under 1. Suites in one part share a runner, so a slow runner slows them all; a part whose pace is
GROWTH or more is named once as a part, and its suites are judged at that pace, so only a suite
slow even for its part is named as well. Calibrated on 7,323 readings of 563
suites from 14 runs of main on 2026-12-11 (9 of them with enough history to judge): this rule named
3 readings of 2 suites, both lasting steps (test-merge-override-scope.sh 25s to 40s and more, once;
test-old-pull-requests.sh 21s to 35s and more, on its first two runs); without the pace and the
"more than every reading" rule it named 12, most of them in one slow part.

Where a named suite's time went is said where the store records it: the sync suite's sections
(<store>/section-timings, newest reading first), for the sections this run wrote, read from the
measured.tar each part handed back. For any other suite it says the split is not recorded.

It reports and never gates: it exits 0 whatever it judged, 2 when it has nothing to judge or cannot
read its input, and the workflow runs it with continue-on-error. Named suites go to stdout as
::warning:: lines, which GitHub shows on the run, and to --summary; a run where nothing grew writes
no warning and no summary. One plain line for the step's log always says how many suites were
judged and how many were unmeasured, so a store that stopped keeping history reads as unmeasured,
never as nothing grew.
"""
import argparse
import os
import re
import statistics
import sys
import tarfile

MIN_SAMPLES = 5
WINDOW = 10
GROWTH = 1.5
FLOOR_SECONDS = 10
PACE_MIN_MEDIAN = 5
SECTION_FLOOR_SECONDS = 2
SECTIONS_NAMED = 3
SECTION_SUITE = re.compile(r"^tests/test-claude-sync(-part[0-9]+)?\.sh$")


def key(path):
    return path.replace("%", "%25").replace("/", "%2F")


def unkey(name):
    return re.sub(r"%(25|2F)", lambda m: "%" if m.group(1) == "25" else "/", name)


def whole(word):
    return int(word) if re.fullmatch(r"[0-9]+", word or "") else None


def collect(a):
    if not os.path.isdir(a.results):
        print(f"ci-suite-growth: no results folder at {a.results}, so no suite's seconds were read.", file=sys.stderr)
        return 2
    root = a.root.rstrip("/")
    for name in sorted(os.listdir(a.results)):
        if not name.endswith(".sec"):
            continue
        base = name[: -len(".sec")]
        try:
            with open(os.path.join(a.results, base + ".rc")) as f:
                rc = f.read().strip()
            with open(os.path.join(a.results, name)) as f:
                sec = whole(f.read().strip())
        except OSError:
            continue
        if rc != "0" or sec is None:
            continue
        path = unkey(base)
        if path.startswith("/"):
            if not path.startswith(root + "/"):
                continue
            path = path[len(root) + 1 :]
        else:
            path = "payload/" + path
        print(f"{a.part}\t{path}\t{sec}")
    return 0


def read_numbers(path):
    try:
        with open(path) as f:
            words = f.readline().split()
    except OSError:
        return []
    return [n for n in (whole(w) for w in words) if n is not None]


def readings(parts_dir):
    """Every part's readings, as {suite: (part, seconds)}, and the count of lines not read."""
    got, bad, files = {}, 0, 0
    for d, _, names in os.walk(parts_dir):
        if "suite-seconds.tsv" not in names:
            continue
        files += 1
        with open(os.path.join(d, "suite-seconds.tsv"), errors="replace") as f:
            for line in f:
                cols = line.rstrip("\n").split("\t")
                if len(cols) != 3 or not cols[1] or whole(cols[2]) is None:
                    bad += 1
                    continue
                got[cols[1]] = (cols[0], whole(cols[2]))
    return got, bad, files


def sections_written(parts_dir):
    """The section records this run's parts wrote, read from the measured.tar each handed back."""
    names = set()
    for d, _, files in os.walk(parts_dir):
        if "measured.tar" not in files:
            continue
        try:
            with tarfile.open(os.path.join(d, "measured.tar")) as t:
                for m in t.getmembers():
                    p = m.name[2:] if m.name.startswith("./") else m.name
                    if m.isfile() and p.startswith("section-timings/"):
                        names.add(p[len("section-timings/") :])
        except (OSError, tarfile.TarError):
            continue
    return names


def where_time_went(suite, store, written):
    if not SECTION_SUITE.match(suite):
        return "Where its time went is not recorded for this suite."
    grew = []
    for name in written:
        nums = read_numbers(os.path.join(store, "section-timings", name))
        if len(nums) < 2:
            continue
        med = statistics.median(nums[1 : WINDOW + 1])
        if nums[0] - med >= SECTION_FLOOR_SECONDS:
            grew.append((nums[0] - med, name, nums[0], med))
    if not grew:
        return f"No section this run wrote took {SECTION_FLOOR_SECONDS}s or more over its median, so the time is spread, not in one section."
    grew.sort(key=lambda g: (-g[0], g[1]))
    said = "; ".join(f"{n} took {s}s against {secs(m)}s" for _, n, s, m in grew[:SECTIONS_NAMED])
    return f"Its sections that grew most this run: {said}."


def secs(x):
    return f"{x:.0f}" if float(x).is_integer() else f"{x:.1f}"


def judge(a):
    got, bad, files = readings(a.parts)
    if not files:
        print(f"ci-suite-growth: no suite-seconds.tsv under {a.parts}, so no part handed back its suites' seconds and nothing was judged.", file=sys.stderr)
        return 2
    hist_dir = os.path.join(a.store, "suite-history")
    history = {s: read_numbers(os.path.join(hist_dir, key(s)))[:WINDOW] for s in got}
    judged = {s: h for s, h in history.items() if len(h) >= MIN_SAMPLES}

    ratios = {}
    for s, h in judged.items():
        med = statistics.median(h)
        if med >= PACE_MIN_MEDIAN:
            ratios.setdefault(got[s][0], []).append(got[s][1] / med)
    pace = {p: max(1.0, statistics.median(r)) for p, r in ratios.items() if len(r) >= MIN_SAMPLES}

    named, slow_parts = [], []
    for p in sorted(pace, key=lambda p: (len(p), p)):
        if pace[p] >= GROWTH:
            slow_parts.append(
                f"part {p} ran its suites at {pace[p]:.1f} times their medians, over {len(ratios[p])} suites: "
                f"a slow runner, or a change that slows suites everywhere. Its suites were judged at that pace."
            )
    written = None
    for s in sorted(judged):
        part, now = got[s]
        h = judged[s]
        med = statistics.median(h)
        f = pace.get(part, 1.0)
        want = med * f
        if now > GROWTH * want and now - want >= FLOOR_SECONDS and now > max(h):
            if written is None:
                written = sections_written(a.parts)
            at = f", {secs(want)}s at part {part}'s pace" if f >= 1.1 else ""
            named.append(
                f"{s} took {now}s against a median of {secs(med)}s over its last {len(h)} runs{at} "
                f"(+{(now - want) / want * 100:.0f}%), slower than any of them. "
                + where_time_went(s, a.store, written)
            )

    for line in slow_parts:
        print(f"::warning title=A part ran its suites slow::{line}")
    for line in named:
        print(f"::warning title=A suite slowed by more than half::{line}")
    unmeasured = len(got) - len(judged)
    print(
        f"Suite growth: from {files} part(s), judged {len(judged)} of {len(got)} suite(s) against their own earlier runs; "
        f"{unmeasured} of {len(got)} suite(s) had fewer than {MIN_SAMPLES} earlier readings, so are unmeasured until they have them."
    )
    if bad:
        print(f"{bad} line(s) of the parts' readings could not be read, so those suites were neither judged nor kept.")
    if (named or slow_parts) and a.summary:
        try:
            with open(a.summary, "a") as f:
                f.write("\n### Suites that slowed by more than half\n\n")
                for line in slow_parts + named:
                    f.write(f"- {line}\n")
        except OSError as e:
            print(f"ci-suite-growth: the summary could not be written ({e}).", file=sys.stderr)

    lost = 0
    try:
        os.makedirs(hist_dir, exist_ok=True)
    except OSError as e:
        print(f"ci-suite-growth: could not keep this run's readings, because {hist_dir} could not be made ({e}); the next run judges against older history.")
        return 0
    for s, (_, now) in got.items():
        line = " ".join(str(n) for n in [now] + history[s][: WINDOW - 1])
        tmp = os.path.join(hist_dir, f".writing.{os.getpid()}.{key(s)}")
        try:
            with open(tmp, "w") as f:
                f.write(line + "\n")
            os.replace(tmp, os.path.join(hist_dir, key(s)))
        except OSError:
            lost += 1
    if lost:
        print(f"ci-suite-growth: could not keep {lost} of {len(got)} reading(s) in {hist_dir}; the next run judges those against older history.")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("collect")
    c.add_argument("--results", required=True)
    c.add_argument("--root", required=True)
    c.add_argument("--part", required=True)
    j = sub.add_parser("judge")
    j.add_argument("--parts", required=True)
    j.add_argument("--store", required=True)
    j.add_argument("--summary")
    a = ap.parse_args()
    return collect(a) if a.cmd == "collect" else judge(a)


if __name__ == "__main__":
    sys.exit(main())
