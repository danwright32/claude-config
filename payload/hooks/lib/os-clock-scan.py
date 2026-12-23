#!/usr/bin/env python3
"""Fails when code outside the shared helper sets a time the system keeps against the wall clock.

    os-clock-scan.py <repository root>   with the files to read on its input, one to a line,
                                         each relative to the root (lib/repo-files.sh prints them)

Prints one line per finding, `<path>:<line>: <rule>: <the line>`, then a count of the files read.
Exit 0 with no finding, 1 with any, 2 when a listed file could not be read or no code was listed.
A listed path that is not there is passed over: the list names a file deleted and not yet committed.

The helper is hooks/lib/os_clock.py and hooks/lib/os-clock.sh (claude-config#5625). The rules:

  wake-time     the kernel's wake time key (kern.waketime) is handed to its settings command on one
                line. Only the helper reads when this Mac last woke.
  lstart-parse  Python parses a process's start as ps prints it (strptime with the lstart layout).
                A start that stays text can only be compared for being the same; one parsed to a
                number is on the system's clock and goes through os_clock.lstart and os_clock.on_wall.
  start-order   Python orders (<, <=, >, >=) a value read by a start time reader in the same
                function, or subtracts it from or against a reading of the wall clock or a name the
                function gave one to. A start time is set against another start time for being
                equal, and nothing else; one brought across by os_clock.on_wall() is on the wall
                clock and is not judged.
  one-line      one line holds both a boot time, wake time or start time read as a number and a
                reading of the wall clock.

What it cannot see: a value carried between functions or files, any flow in a shell or in
TypeScript past one line, Python inside a shell script's quotes (but for the two line rules), a
start a shell parses with date, a boot time read as a number and set against the clock on a later
line, and an age (ps etime) set against wall clock durations.
"""
import ast
import os
import re
import sys

HELPERS = ("payload/hooks/lib/os_clock.py", "payload/hooks/lib/os-clock.sh")
CODE = (".py", ".sh", ".bash", ".zsh", ".ts", ".tsx", ".js", ".mjs", ".cjs", ".swift", ".yml", ".yaml")

WAKE = re.compile(r"sysctl[^\n]*kern\.waketime")
LSTART_PARSE = re.compile(r"strptime\([^\n]*%a %b %[de] %(?:H:%M:%S|T) %Y")
SYSTEM_NUMBER = re.compile(r"kern\.boottime|kern\.waketime|\bbtime\b|/proc/uptime|p_starttime|pbi_start_tv|"
                           r"process_started\(|os_clock_lstart|ri_proc_start_abstime")
WALL_READ = re.compile(r"date (?:-u )?\+%s|time\.time(?:_ns)?\(\)|datetime\.(?:utc)?now\(|Date\.now\(\)|"
                       r"EPOCHSECONDS|EPOCHREALTIME")
COMMENT = re.compile(r"^\s*(?:#|//|\*|/\*)")
START_READERS = {"process_started", "linux_process_started", "started", "parse_started", "proc_start", "lstart",
                 "pinned_start", "stream_started"}
WALL_CALLS = {("time", "time"), ("time", "time_ns"), ("datetime", "now"), ("datetime", "utcnow")}
ORDERING = (ast.Lt, ast.LtE, ast.Gt, ast.GtE)
ON_WALL = {"on_wall"}


def called(node):
    if not isinstance(node, ast.Call):
        return None
    f = node.func
    return f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else None


def below(node):
    todo = [node]
    while todo:
        n = todo.pop()
        if called(n) in ON_WALL:
            continue
        yield n
        todo.extend(ast.iter_child_nodes(n))


def reads_wall(node, held=()):
    for n in below(node):
        if isinstance(n, ast.Name) and n.id in held:
            return True
        if not isinstance(n, ast.Call):
            continue
        if isinstance(n.func, ast.Name) and n.func.id == "now":
            return True
        if isinstance(n.func, ast.Attribute):
            owner = n.func.value
            name = owner.attr if isinstance(owner, ast.Attribute) else owner.id if isinstance(owner, ast.Name) else None
            if (name, n.func.attr) in WALL_CALLS:
                return True
    return False


def holds_start(node, held=()):
    for n in below(node):
        if called(n) in START_READERS:
            return True
        if isinstance(n, ast.Name) and n.id in held:
            return True
    return False


def scopes(tree):
    yield tree
    for n in ast.walk(tree):
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
            yield n


def own_nodes(scope):
    todo = list(ast.iter_child_nodes(scope))
    while todo:
        n = todo.pop()
        yield n
        if not isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
            todo.extend(ast.iter_child_nodes(n))


def names_given(nodes, holds):
    held, grew = set(), True
    while grew:
        grew = False
        for n in nodes:
            if isinstance(n, ast.Assign) and holds(n.value, held):
                for target in n.targets:
                    for name in ([target] if isinstance(target, ast.Name) else
                                 [e for e in getattr(target, "elts", ()) if isinstance(e, ast.Name)]):
                        if name.id not in held:
                            held.add(name.id)
                            grew = True
    return held


def start_order(source):
    try:
        tree = ast.parse(source)
    except (SyntaxError, ValueError):
        return None
    found = set()
    for scope in scopes(tree):
        nodes = list(own_nodes(scope))
        starts, walls = names_given(nodes, holds_start), names_given(nodes, reads_wall)
        for n in nodes:
            if isinstance(n, ast.Compare):
                sides = [n.left] + list(n.comparators)
                for i, op in enumerate(n.ops):
                    if isinstance(op, ORDERING) and (holds_start(sides[i], starts) or holds_start(sides[i + 1], starts)):
                        found.add(n.lineno)
            elif isinstance(n, ast.BinOp) and isinstance(n.op, ast.Sub):
                if (holds_start(n.left, starts) and reads_wall(n.right, walls)) \
                        or (holds_start(n.right, starts) and reads_wall(n.left, walls)):
                    found.add(n.lineno)
    return found


def is_code(path, head):
    return path.endswith(CODE) or head.startswith(b"#!")


class Unscanned(Exception):
    pass


def scan(root, listed):
    findings, read, unparsed = [], 0, []
    for rel in sorted(set(listed)):
        path = os.path.join(root, rel)
        if rel in HELPERS or os.path.islink(path) or not os.path.isfile(path):
            continue
        try:
            with open(path, "rb") as f:
                raw = f.read()
        except OSError as e:
            raise Unscanned("%s could not be read (%s), so the tree was not scanned" % (rel, e))
        if not is_code(rel, raw[:2]) or b"\0" in raw[:4096]:
            continue
        read += 1
        text = raw.decode("utf-8", "replace")
        lines = text.splitlines()
        for number, line in enumerate(lines, 1):
            if WAKE.search(line):
                findings.append((rel, number, "wake-time", line))
            if LSTART_PARSE.search(line):
                findings.append((rel, number, "lstart-parse", line))
            if not COMMENT.match(line) and SYSTEM_NUMBER.search(line) and WALL_READ.search(line):
                findings.append((rel, number, "one-line", line))
        if rel.endswith(".py"):
            ordered = start_order(text)
            if ordered is None:
                unparsed.append(rel)
            else:
                findings.extend((rel, number, "start-order", lines[number - 1] if number <= len(lines) else "")
                                for number in sorted(ordered))
    return findings, read, unparsed


def main(argv):
    if len(argv) != 2 or not os.path.isdir(argv[1]):
        sys.stderr.write(__doc__)
        return 2
    listed = [line.strip() for line in sys.stdin.buffer.read().decode("utf-8", "replace").splitlines() if line.strip()]
    try:
        findings, read, unparsed = scan(argv[1], listed)
    except Unscanned as e:
        sys.stderr.write("os-clock-scan: %s\n" % e)
        return 2
    for rel, number, rule, line in sorted(findings):
        print("%s:%d: %s: %s" % (rel, number, rule, line.strip()[:200]))
    for rel in unparsed:
        print("UNPARSED %s: Python that could not be parsed, so start-order did not read it" % rel)
    print("FILES %d" % read)
    if read == 0:
        sys.stderr.write("os-clock-scan: no code was listed for %s, so nothing was scanned\n" % argv[1])
        return 2
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
