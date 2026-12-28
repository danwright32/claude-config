#!/usr/bin/env python3
"""Read and check lib/skill-python-tests-pieces.tsv, the list that deals every skill's Python test
files into pieces, each run by a suite of its own (claude-config#5435).

    skill-python-tests-pieces.py files <list> <piece>
        Prints the piece's test files, one a line, as the list names them (relative to
        payload/skills). Exit 1 when the list names no file for that piece or cannot be read.

    skill-python-tests-pieces.py limit <hooks folder>
        Prints the most seconds one piece may be recorded as costing: a third of the cost ceiling,
        which is SUITE_COST_PERCENT (run-all-tests.sh) of SUITE_WALL_DEFAULT (lib/suite-deadline.sh),
        each read from its one home. Exit 2 when either cannot be read.

    skill-python-tests-pieces.py check --limit <seconds> <list> <hooks folder> <skills folder>  < listing
        Reads every test file on disk, one a line relative to payload/skills, on its input, and
        fails (exit 1, one FAIL line each) on: a line it cannot read; a file on disk in no piece; a
        file listed twice, in one piece or two; a listed file not on disk; a piece with no suite
        test-skill-python-tests-<piece>.sh in the hooks folder, or whose suite does not run that
        piece or does not send for every skill the piece runs, or for every other skill whose
        folder one of its test files names; such a suite for a piece the list
        does not name; and a piece whose recorded seconds add up past the limit, naming a file to
        move and where. Prints one PIECE line a piece and PIECES-OK last when all hold.

The list is tab separated: <piece> <seconds> <file>, where <seconds> is the file's measured cost.
Lines that start with # and blank lines are skipped.
"""

import os
import re
import sys

PIECE_NAME = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
SHARE = 3  # a piece may cost a third of the ceiling, so a runner three times as slow still fits
SUITE = "test-skill-python-tests-{}.sh"
RUN_LINE = "skill_py_run_piece {}"
SCANS = re.compile(r"^# send-gate: scans (.*)$", re.M)


def is_test_file(name):
    return name.endswith(".py") and (name.startswith("test_") or name.endswith("_test.py"))


def read_list(path):
    """[(line number, piece, seconds, file)] and [problems]."""
    rows, problems = [], []
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            lines = fh.read().splitlines()
    except OSError as exc:
        return None, [f"the pieces list {path} could not be read: {exc}"]
    for n, line in enumerate(lines, 1):
        if not line.strip() or line.startswith("#"):
            continue
        fields = line.split("\t")
        if len(fields) != 3:
            problems.append(f"line {n} of {path} has {len(fields)} tab separated fields, not 3 "
                            f"(<piece> <seconds> <file>): {line!r}")
            continue
        piece, secs, rel = fields
        if not PIECE_NAME.match(piece):
            problems.append(f"line {n} of {path} names the piece {piece!r}, which is not lower case "
                            f"letters and digits joined by hyphens")
            continue
        try:
            cost = float(secs)
            if not cost > 0:
                raise ValueError
        except ValueError:
            problems.append(f"line {n} of {path} gives {rel} the cost {secs!r}, which is not a number "
                            f"of seconds above 0")
            continue
        if rel.startswith("/") or ".." in rel.split("/") or not is_test_file(os.path.basename(rel)):
            problems.append(f"line {n} of {path} names {rel!r}, which is not a test file "
                            f"(test_*.py or *_test.py) under payload/skills")
            continue
        rows.append((n, piece, cost, rel))
    return rows, problems


def read_number(path, pattern, name):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            found = re.findall(pattern, fh.read(), re.M)
    except OSError:
        found = []
    if len(found) != 1:
        raise ValueError(f"{name} is not set once, as a whole number, in {path} "
                         f"(found {len(found)}), so the limit for one piece is unknown")
    return int(found[0])


def limit_for(hooks):
    wall = read_number(os.path.join(hooks, "lib", "suite-deadline.sh"),
                       r"^SUITE_WALL_DEFAULT=([0-9]+)$", "SUITE_WALL_DEFAULT")
    percent = read_number(os.path.join(hooks, "run-all-tests.sh"),
                          r"^\s*SUITE_COST_PERCENT=([0-9]+)\s*$", "SUITE_COST_PERCENT")
    return wall * percent // 100 // SHARE


def fmt(secs):
    return f"{secs:g}s"


def skill_of(rel):
    return "skills/" + rel.split("/", 1)[0] + "/"


def reaches(skills, rels, names):
    """(test file, skills/<other>/, line) for each other skill whose folder name a test file's text
    names as a quoted word or a path part, the way a test reaches a helper in another skill.

    Read from the test file's own text only, never the modules it imports, and by spelling: a quoted
    word that happens to equal a skill's name (an error kind such as "disk-full") counts too, which
    costs only that piece being sent for one skill more than it needs.
    """
    found = []
    for rel in rels:
        try:
            with open(os.path.join(skills, rel), encoding="utf-8", errors="replace") as fh:
                lines = fh.read().splitlines()
        except OSError:
            continue  # a listed file not on disk is reported on its own
        own = rel.split("/", 1)[0]
        for name in names:
            if name == own:
                continue
            word = re.compile(r"[\"'/]" + re.escape(name) + r"[\"'/]")
            for n, text in enumerate(lines, 1):
                if word.search(text):
                    found.append((rel, "skills/" + name + "/", n))
                    break
    return found


def check(limit, list_path, hooks, skills, on_disk):
    rows, problems = read_list(list_path)
    if rows is None:
        return problems, []
    try:
        skill_names = sorted(d for d in os.listdir(skills) if os.path.isdir(os.path.join(skills, d)))
    except OSError as exc:
        return [f"the skills folder {skills} could not be listed: {exc}"], []
    pieces = {}
    seen = {}
    for n, piece, cost, rel in rows:
        pieces.setdefault(piece, []).append((rel, cost))
        seen.setdefault(rel, []).append((n, piece))
    totals = {p: sum(c for _, c in files) for p, files in pieces.items()}

    for rel, where in seen.items():
        if len(where) < 2:
            continue
        names = sorted({p for _, p in where})
        lines = ", ".join(str(n) for n, _ in where)
        if len(names) > 1:
            problems.append(f"{rel} is in two pieces ({' and '.join(names)}, lines {lines}), so it "
                            f"would run twice: keep one line")
        else:
            problems.append(f"{rel} is listed {len(where)} times in piece {names[0]} (lines {lines}): "
                            f"keep one line")
    for rel in sorted(on_disk - set(seen)):
        cheapest = min(totals, key=lambda p: (totals[p], p)) if totals else None
        where = (f"piece {cheapest}, the cheapest at {fmt(totals[cheapest])}" if cheapest
                 else "a piece")
        problems.append(f"{rel} is a test file on disk in no piece, so nothing runs it: add a line "
                        f"for it to {list_path}, in {where}, with the seconds "
                        f"`python3 hooks/lib/skill-python-tests.py skills/{rel}` takes")
    for rel in sorted(set(seen) - on_disk):
        problems.append(f"{rel} is in the pieces list but not on disk: take its line out of {list_path}")

    for piece in sorted(pieces):
        suite = os.path.join(hooks, SUITE.format(piece))
        try:
            with open(suite, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
        except OSError:
            problems.append(f"piece {piece} has no suite to run it: write {SUITE.format(piece)} beside "
                            f"the others, running `{RUN_LINE.format(piece)}`")
            continue
        if RUN_LINE.format(piece) not in text.splitlines():
            problems.append(f"{SUITE.format(piece)} does not run its own piece: it needs the line "
                            f"`{RUN_LINE.format(piece)}`")
        scans = SCANS.search(text)
        scopes = scans.group(1).split() if scans else []
        for skill in sorted({skill_of(rel) for rel, _ in pieces[piece]}):
            if not any(skill.startswith(s) for s in scopes if s.endswith("/")):
                problems.append(f"{SUITE.format(piece)} runs tests of {skill} but its "
                                f"`# send-gate: scans` line leaves {skill} out, so a send changing "
                                f"that skill would not run it")
        for rel, other, line in reaches(skills, [rel for rel, _ in pieces[piece]], skill_names):
            if not any(other.startswith(s) for s in scopes if s.endswith("/")):
                problems.append(f"{SUITE.format(piece)} runs {rel}, which names the folder of "
                                f"{other} (line {line}), but its `# send-gate: scans` line leaves "
                                f"{other} out, so a send changing that skill would not run it: add it")
    prefix, suffix = SUITE.split("{}")
    try:
        suites = sorted(os.listdir(hooks))
    except OSError as exc:
        problems.append(f"the hooks folder {hooks} could not be listed: {exc}")
        suites = []
    for name in suites:
        if name.startswith(prefix) and name.endswith(suffix):
            piece = name[len(prefix):-len(suffix)]
            if piece not in pieces:
                problems.append(f"{name} is a piece suite for piece {piece!r}, which {list_path} "
                                f"does not name: deal it files there or delete the suite")

    for piece in sorted(pieces):
        total = totals[piece]
        if total <= limit:
            continue
        files = sorted(pieces[piece], key=lambda fc: (fc[1], fc[0]))
        alone = [rel for rel, cost in files if cost > limit]
        if alone:
            for rel in alone:
                cost = dict(files)[rel]
                problems.append(f"piece {piece} is recorded at {fmt(total)}, over the {fmt(limit)} "
                                f"a piece may cost, and {rel} alone costs {fmt(cost)}: no piece can "
                                f"hold it, so that test file itself has to get cheaper or be split")
            continue
        advice = None
        for rel, cost in files:  # the cheapest file whose move brings this piece under the limit
            if total - cost > limit:
                continue
            others = sorted((t, p) for p, t in totals.items() if p != piece and t + cost <= limit)
            if others:
                advice = f"move {rel} ({fmt(cost)}) to piece {others[0][1]}"
            else:
                advice = f"move {rel} ({fmt(cost)}) to a new piece with a suite of its own"
            break
        if advice is None:
            rel, cost = files[-1]
            advice = f"move {rel} ({fmt(cost)}), its costliest file, out first and check again"
        problems.append(f"piece {piece} is recorded at {fmt(total)}, over the {fmt(limit)} a piece "
                        f"may cost (a third of the cost ceiling): {advice}")

    report = [f"PIECE {p} files={len(pieces[p])} recorded={fmt(totals[p])}" for p in sorted(pieces)]
    if pieces:
        largest = max(sorted(totals), key=lambda p: totals[p])
        report.append(f"PIECES-OK pieces={len(pieces)} files={len(rows)} largest={largest} "
                      f"{fmt(totals[largest])} limit={fmt(limit)}")
    else:
        problems.append(f"{list_path} names no piece, so no skill test would run")
    return problems, report


def main(argv):
    # A folder name from os.listdir can hold an undecodable byte as a lone surrogate.
    sys.stdout.reconfigure(errors="replace")
    if len(argv) == 3 and argv[0] == "files":
        rows, problems = read_list(argv[1])
        for p in problems:
            print(f"FAIL: {p}")
        if rows is None or problems:
            return 1
        files = [rel for _, piece, _, rel in rows if piece == argv[2]]
        if not files:
            print(f"FAIL: {argv[1]} names no test file for piece {argv[2]}, so this piece would run "
                  f"nothing.")
            return 1
        print("\n".join(files))
        return 0
    if len(argv) == 2 and argv[0] == "limit":
        try:
            print(limit_for(argv[1]))
        except ValueError as exc:
            print(f"skill-python-tests-pieces: {exc}", file=sys.stderr)
            return 2
        return 0
    if len(argv) == 6 and argv[0] == "check" and argv[1] == "--limit":
        try:
            limit = float(argv[2])
            if not limit > 0:
                raise ValueError
        except ValueError:
            print(f"skill-python-tests-pieces: --limit must be seconds above 0, not {argv[2]!r}",
                  file=sys.stderr)
            return 2
        # Decoded as the list is, so a file name holding a byte that is not UTF-8 reads the same in
        # both and is reported by name rather than crashed on.
        listing = sys.stdin.buffer.read().decode("utf-8", errors="replace")
        on_disk = {line.strip() for line in listing.splitlines() if line.strip()}
        if not on_disk:
            print("FAIL: no test file on disk was listed on the input, so nothing was checked.")
            return 1
        problems, report = check(limit, argv[3], argv[4], argv[5], on_disk)
        for p in problems:
            print(f"FAIL: {p}")
        if problems:
            return 1
        print("\n".join(report))
        return 0
    print(__doc__.split("\n\n", 1)[1].split("The list is")[0].rstrip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
