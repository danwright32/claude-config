#!/usr/bin/env python3
"""Fails when code outside the shared helper sets a time the system keeps against the wall clock.

    os-clock-scan.py <repository root>   with the files to read on its input, one to a line,
                                         each relative to the root (lib/repo-files.sh prints them)

Prints one line per finding, `<path>:<line>: <rule>: <the line>`, then a count of the files read.
Exit 0 with no finding, 1 with any finding or any Python it could not parse, 2 when a listed file
could not be read or no code was listed. A listed path that is not there is passed over: the list
names a file deleted and not yet committed.

The helper is hooks/lib/os_clock.py and hooks/lib/os-clock.sh (claude-config#5625). A file that is
either of them byte for byte is the helper wherever it sits (a verification run keeps its own copy
of its skill, so the skill carries one) and is not read; a copy that differs by a byte is read like
any other file. The scan has no list of sites it lets through.

A time the system keeps is a process's start, the boot time, the last wake and the time since
boot. The rules:

  wake-time     the kernel's wake time key (waketime, under kern) is named on a line of code. Only
                the helper reads when this Mac last woke.
  lstart-parse  Python parses a process's start as ps prints it (strptime with the lstart layout).
                A start that stays text can only be compared for being the same; one parsed to a
                number is on the system's clock and goes through os_clock.lstart and os_clock.on_wall.
  start-order   Python orders (<, <=, >, >=) a system time against anything that is not one, or
                subtracts one from or against a reading of the wall clock (time.time(), a time()
                imported from time, datetime.now(), a file's stamp) or a name the function gave one
                to, or takes the min or max of one and such a reading. A system time is what a reader
                returns: one known by name (START_READERS), the helper's own os_clock.now(), or a
                function of the same file whose own code calls one or names ps's lstart or etime, the
                boot or wake key, or /proc's uptime or boot time. It is followed through the names,
                attributes and keys a function assigns it to and through a loop over it; of several
                names unpacked at once, and of the named parts of a record, only those named for a
                time (TIME_NAMED) are followed. A value brought across by os_clock.on_wall(),
                on_wall_by() or ahead() is on the wall clock and is not judged.
  one-line      one line holds both a system time read as a number and a reading of the wall clock.
                In a shell, also: one arithmetic expression or one test holds a system time, or a
                variable the file assigned one to, beside a reading of the wall clock or a variable
                assigned one. In YAML, what a `run:` key holds is read as a shell of its own, one
                to a step. What the shell helper parsed or read (os_clock_lstart, os_clock_now) is
                a system time like any other. Only what the helper brought across is left out: a
                call of os_clock_on_wall, os_clock_awake_since, on_wall( or on_wall_by( is cut from
                the line with everything handed to it, and the rest of the line is judged.
  wrapped-clock in Python that calls on_wall_by, a lambda or a function that only returns a reading of
                the wall clock. on_wall_by brings a moment across only for time.time itself and
                takes any other clock for a test's stand in, so a wrapper handed to it brings
                nothing across and says nothing.

What it cannot see:

  - a wrapper of the wall clock that is made in another file, or does more than return the reading,
    and is then handed to on_wall_by;
  - on a line that brings one value across, a mix among what was handed to the helper, and in a
    shell a helper call that is not the first word of its `$( )`, where the rest of the line after
    its name goes unjudged;

  - a system time that arrives as a parameter, or in a record or a row another function or file
    made, or from a reader in another file whose name is not in START_READERS. A rule that went by
    the name alone (start, started, began beside a clock reading) fired on five lines of this
    repository when it was measured, none of them a system time, so it was not written;
  - a wall clock reading that arrives the same way;
  - a comparison for being equal;
  - in TypeScript, JavaScript and Swift, anything past one line;
  - in a shell, a value carried through a function's output, a file or `read`, a variable whose
    name the file also assigns a clock reading to, and two values set against each other outside
    an arithmetic expression or a test (handed to awk, say);
  - in YAML, a shell under any key but `run:`, past one line, and a value one step hands to a
    later one (an output, the environment file);
  - Python inside a shell script's quotes, but for the line rules;
  - an age (ps etime) set against a length of time in a shell, which mixes nothing: the age is a
    length of time on neither clock. Python that reads one is held to the stricter rule above.
"""
import ast
import os
import re
import sys

HELPERS = ("payload/hooks/lib/os_clock.py", "payload/hooks/lib/os-clock.sh")
CODE = (".py", ".sh", ".bash", ".zsh", ".ts", ".tsx", ".js", ".mjs", ".cjs", ".swift", ".yml", ".yaml")
SHELL = (".sh", ".bash", ".zsh")

WAKE = re.compile(r"kern\.waketime")
LSTART_PARSE = re.compile(r"strptime\([^\n]*%a %b %[de] %(?:H:%M:%S|T) %Y")
SYSTEM_TEXT = (r"kern\.boottime|kern\.waketime|\bbtime\b|/proc/uptime|p_starttime|pbi_start_tv|"
               r"ri_proc_start_abstime|process_started\(|os_clock_lstart|os_clock_now\b")
SYSTEM_NUMBER = re.compile(SYSTEM_TEXT)
SYSTEM_ELSEWHERE = re.compile(SYSTEM_TEXT + r"|\bos\.uptime\(|process\.uptime\(|systemUptime|[Bb]oot_?[Tt]ime|"
                              r"create_time\(|boot_time\(")
SYSTEM_IN_SHELL = re.compile(SYSTEM_TEXT + r"|\blstart\b")
WALL_READ = re.compile(r"\bdate\b[^|;&)]*\+['\"]?%s|time\.time(?:_ns)?\(\)|(?<![.\w])time\(\)|"
                       r"datetime\.(?:utc)?now\(|Date\.now\(\)|new Date\(\)|EPOCHSECONDS|EPOCHREALTIME|"
                       r"printf[^|;&)]*%\(%s\)T|timeIntervalSince1970|gettimeofday")
SLASHED = (".ts", ".tsx", ".js", ".mjs", ".cjs", ".swift")
SLASHED_RUNNER = re.compile(rb"\b(?:node|deno|bun|swift)\b")
YAML = (".yml", ".yaml")
RUN = re.compile(r"^(\s*(?:-\s+)?)run:\s*(.*)$")
RUN_BLOCK = re.compile(r"[|>][-+0-9]*\s*(?:#.*)?$")
ACROSS = re.compile(r"\bos_clock_(?:on_wall|awake_since)\b|\bon_wall(?:_by)?\(")
ASSIGNED = re.compile(r"(?:^|[\s;(])(?:local\s+|declare\s+(?:-\w+\s+)*|readonly\s+|export\s+)?([A-Za-z_][A-Za-z0-9_]*)=")
START_READERS = {"process_started", "linux_process_started", "started", "parse_started", "proc_start", "lstart",
                 "pinned_start", "stream_started", "create_time", "boot_time", "linux_now"}
SYSTEM_SAID = re.compile(SYSTEM_TEXT + r"|\blstart\b|\betime\b")
TEST_SPAN = re.compile(r"\[\[?\s[^\]]*\s-(?:lt|gt|le|ge)\s[^\]]*\]")
WALL_CALLS = {("time", "time"), ("time", "time_ns"), ("datetime", "now"), ("datetime", "utcnow")}
WALL_STAMPS = {"st_mtime", "st_ctime", "st_atime", "st_birthtime", "st_mtime_ns", "st_ctime_ns"}
WALL_STAMP_CALLS = {"getmtime", "getctime", "getatime"}
ORDERING = (ast.Lt, ast.LtE, ast.Gt, ast.GtE)
ON_WALL = {"on_wall", "on_wall_by", "ahead"}
OPAQUE = {"len", "isinstance", "type", "str", "repr", "bool", "callable", "id", "hasattr"}
TIME_NAMED = re.compile(r"start|began|begun|boot|wake|woke|uptime|etime|btime", re.I)
FUNCTIONS = (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)


def called(node):
    if not isinstance(node, ast.Call):
        return None
    f = node.func
    return f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else None


def below(node):
    todo = [node]
    while todo:
        n = todo.pop()
        if called(n) in OPAQUE:
            continue
        yield n
        todo.extend(ast.iter_child_nodes(n))


def part_named(node):
    if isinstance(node, ast.Attribute):
        return node.attr
    if isinstance(node, ast.Subscript) and isinstance(node.slice, ast.Constant) and isinstance(node.slice.value, str):
        return node.slice.value
    return None


def brought_across(node):
    return any(called(n) in ON_WALL for n in ast.walk(node))


def systems_now(node):
    if not isinstance(node, ast.Call) or not isinstance(node.func, ast.Attribute) or node.func.attr != "now":
        return False
    owner = node.func.value
    return (owner.attr if isinstance(owner, ast.Attribute) else owner.id if isinstance(owner, ast.Name) else None) \
        == "os_clock"


def closes_at(line, opened):
    depth, end = 0, opened
    while end < len(line):
        depth += (line[end] == "(") - (line[end] == ")")
        end += 1
        if depth == 0:
            break
    return end


def left_to_judge(line):
    while True:
        m = ACROSS.search(line)
        if m is None:
            return line
        if m.group(0).endswith("("):
            line = line[:m.start()] + line[closes_at(line, m.end() - 1):]
            continue
        opened = line.rfind("$(", 0, m.start())
        if opened != -1 and not line[opened + 2:m.start()].strip():
            line = line[:opened] + line[closes_at(line, opened + 1):]
        else:
            line = line[:m.start()]


def key_of(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, (ast.Attribute, ast.Subscript)):
        try:
            return ast.unparse(node)
        except (ValueError, RecursionError):
            return None
    return None


class File:
    def __init__(self, tree):
        self.tree = tree
        self.wall_names = set()
        for n in ast.walk(tree):
            if isinstance(n, ast.ImportFrom) and n.module == "time":
                self.wall_names.update(a.asname or a.name for a in n.names if a.name in ("time", "time_ns"))
        self.readers = set(START_READERS)
        defs = [n for n in ast.walk(tree) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]
        grew = True
        while grew:
            grew = False
            for d in defs:
                if d.name not in self.readers and not brought_across(d) and self.reads_system(d):
                    self.readers.add(d.name)
                    grew = True

    def reads_system(self, definition):
        for n in ast.walk(definition):
            if n is not definition and (called(n) in self.readers or systems_now(n)):
                return True
            if isinstance(n, ast.Constant) and isinstance(n.value, str) and SYSTEM_SAID.search(n.value):
                return True
        return False

    def reads_wall(self, node, held=()):
        if brought_across(node):
            return False
        for n in below(node):
            if key_of(n) in held:
                return True
            if isinstance(n, ast.Attribute) and n.attr in WALL_STAMPS:
                return True
            if not isinstance(n, ast.Call):
                continue
            if called(n) in WALL_STAMP_CALLS:
                return True
            if isinstance(n.func, ast.Name) and (n.func.id == "now" or n.func.id in self.wall_names):
                return True
            if isinstance(n.func, ast.Attribute):
                owner = n.func.value
                name = owner.attr if isinstance(owner, ast.Attribute) else owner.id if isinstance(owner, ast.Name) else None
                if (name, n.func.attr) in WALL_CALLS:
                    return True
        return False

    def holds_system(self, node, held=()):
        if brought_across(node):
            return False
        todo = [node]
        while todo:
            n = todo.pop()
            if called(n) in OPAQUE:
                continue
            if called(n) in self.readers or systems_now(n) or key_of(n) in held:
                return True
            part = part_named(n)
            if part is not None and not TIME_NAMED.search(part) and key_of(n.value) in held:
                continue
            todo.extend(ast.iter_child_nodes(n))
        return False


def scopes(tree):
    yield tree
    for n in ast.walk(tree):
        if isinstance(n, FUNCTIONS):
            yield n


def own_nodes(scope):
    todo = list(ast.iter_child_nodes(scope))
    while todo:
        n = todo.pop()
        yield n
        if not isinstance(n, FUNCTIONS):
            todo.extend(ast.iter_child_nodes(n))


def targets_of(target, one_of_several=False):
    if isinstance(target, (ast.Tuple, ast.List)):
        for e in target.elts:
            yield from targets_of(e, True)
    elif isinstance(target, ast.Starred):
        yield from targets_of(target.value, one_of_several)
    else:
        key = key_of(target)
        if key is not None and (not one_of_several or TIME_NAMED.search(key)):
            yield key


def names_given(nodes, holds):
    held, grew = set(), True
    while grew:
        grew = False
        for n in nodes:
            if isinstance(n, ast.Assign):
                value, targets = n.value, n.targets
            elif isinstance(n, (ast.AnnAssign, ast.NamedExpr)) and n.value is not None:
                value, targets = n.value, [n.target]
            elif isinstance(n, (ast.For, ast.AsyncFor, ast.comprehension)):
                value, targets = n.iter, [n.target]
            else:
                continue
            if not holds(value, held):
                continue
            for target in targets:
                for key in targets_of(target):
                    if key not in held:
                        held.add(key)
                        grew = True
    return held


def start_order(source):
    try:
        tree = ast.parse(source)
    except (SyntaxError, ValueError, RecursionError):
        return None
    f, found = File(tree), set()
    for scope in scopes(tree):
        nodes = list(own_nodes(scope))
        systems, walls = names_given(nodes, f.holds_system), names_given(nodes, f.reads_wall)
        walls -= systems
        for n in nodes:
            if isinstance(n, ast.Compare):
                sides = [n.left] + list(n.comparators)
                for i, op in enumerate(n.ops):
                    if isinstance(op, ORDERING) and \
                            f.holds_system(sides[i], systems) != f.holds_system(sides[i + 1], systems):
                        found.add(n.lineno)
            elif isinstance(n, ast.BinOp) and isinstance(n.op, ast.Sub):
                if (f.holds_system(n.left, systems) and f.reads_wall(n.right, walls)) \
                        or (f.holds_system(n.right, systems) and f.reads_wall(n.left, walls)):
                    found.add(n.lineno)
            elif called(n) in ("min", "max"):
                if any(f.holds_system(a, systems) for a in n.args) and \
                        any(f.reads_wall(a, walls) and not f.holds_system(a, systems) for a in n.args):
                    found.add(n.lineno)
    wrapped = set()
    if any(called(n) == "on_wall_by" for n in ast.walk(tree)):
        for n in ast.walk(tree):
            body = n.body if isinstance(n, ast.Lambda) else \
                n.body[0].value if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)) and len(n.body) == 1 \
                and isinstance(n.body[0], ast.Return) else None
            if isinstance(body, ast.Call) and not body.args and f.reads_wall(body):
                wrapped.add(n.lineno)
    return found, wrapped


def spans(line):
    at = line.find("((")
    while at != -1:
        depth, end = 0, at
        while end < len(line):
            depth += (line[end] == "(") - (line[end] == ")")
            end += 1
            if depth == 0:
                break
        yield line[at:end]
        at = line.find("((", end)
    for m in TEST_SPAN.finditer(line):
        yield m.group(0)


def used(names):
    if not names:
        return None
    said = "|".join(sorted(names))
    return re.compile(r"\$\{?(?:%s)\b|(?<![\w$.\-/])(?:%s)(?![\w=.\-/(])" % (said, said))


def is_slashed(path, first):
    return path.endswith(SLASHED) or (first.startswith(b"#!") and SLASHED_RUNNER.search(first) is not None)


def comments(lines, slashed):
    if not slashed:
        return {number for number, line in enumerate(lines, 1) if line.lstrip().startswith("#")}
    said, inside = set(), False
    for number, line in enumerate(lines, 1):
        text = line.strip()
        if inside:
            end = text.find("*/")
            inside = end < 0
            if inside or not text[end + 2:].strip():
                said.add(number)
        elif text.startswith("//"):
            said.add(number)
        elif text.startswith("/*"):
            end = text.find("*/", 2)
            inside = end < 0
            if inside or not text[end + 2:].strip():
                said.add(number)
    return said


def shell_lines(lines, said):
    systems, walls = set(), set()
    for number, line in enumerate(lines, 1):
        if number in said:
            continue
        names = ASSIGNED.findall(line)
        if not names:
            continue
        across = "os_clock_awake_since" in line or "os_clock_on_wall" in line
        if SYSTEM_IN_SHELL.search(line) and not WALL_READ.search(line) and not across:
            systems.update(names)
        elif WALL_READ.search(line) and not SYSTEM_IN_SHELL.search(line) or across:
            walls.update(names)
    walls -= systems
    system_used, wall_used = used(systems), used(walls)
    for number, line in enumerate(lines, 1):
        if number in said:
            continue
        for span in spans(left_to_judge(line)):
            system = SYSTEM_IN_SHELL.search(span) or (system_used is not None and system_used.search(span))
            wall = WALL_READ.search(span) or (wall_used is not None and wall_used.search(span))
            if system and wall:
                yield number
                break


def run_blocks(lines):
    at = 0
    while at < len(lines):
        m = RUN.match(lines[at])
        at += 1
        if not m:
            continue
        if not RUN_BLOCK.match(m.group(2)):
            yield at, [m.group(2)]
            continue
        depth, first, block = len(m.group(1)), at + 1, []
        while at < len(lines) and (not lines[at].strip() or len(lines[at]) - len(lines[at].lstrip()) > depth):
            block.append(lines[at])
            at += 1
        yield first, block


def is_code(path, head):
    return path.endswith(CODE) or head.startswith(b"#!")


def is_python(path, first):
    return path.endswith(".py") or (first.startswith(b"#!") and b"python" in first)


def is_shell(path, first):
    return path.endswith(SHELL) or (first.startswith(b"#!") and re.search(rb"\b(?:ba|z|da)?sh\b", first) is not None)


class Unscanned(Exception):
    pass


def helper_bytes(root):
    said = []
    for rel in HELPERS:
        try:
            with open(os.path.join(root, rel), "rb") as f:
                said.append(f.read())
        except OSError:
            continue
    return said


def scan(root, listed):
    findings, read, unparsed = [], 0, []
    helpers = helper_bytes(root)
    for rel in sorted(set(listed)):
        path = os.path.join(root, rel)
        if rel in HELPERS or os.path.islink(path) or not os.path.isfile(path):
            continue
        try:
            with open(path, "rb") as f:
                raw = f.read()
        except OSError as e:
            raise Unscanned("%s could not be read (%s), so the tree was not scanned" % (rel, e))
        if not is_code(rel, raw[:2]) or b"\0" in raw[:4096] or raw in helpers:
            continue
        read += 1
        text = raw.decode("utf-8", "replace")
        lines = text.splitlines()
        first = raw.split(b"\n", 1)[0]
        shell = is_shell(rel, first)
        said = comments(lines, is_slashed(rel, first))
        for number, line in enumerate(lines, 1):
            if number in said:
                continue
            if WAKE.search(line):
                findings.append((rel, number, "wake-time", line))
            if LSTART_PARSE.search(line):
                findings.append((rel, number, "lstart-parse", line))
            judged = left_to_judge(line)
            if (SYSTEM_NUMBER if shell else SYSTEM_ELSEWHERE).search(judged) and WALL_READ.search(judged):
                findings.append((rel, number, "one-line", line))
        if shell:
            named = {number for r, number, rule, _ in findings if r == rel and rule == "one-line"}
            findings.extend((rel, number, "one-line", lines[number - 1]) for number in shell_lines(lines, said)
                            if number not in named)
        if rel.endswith(YAML):
            named = {number for r, number, rule, _ in findings if r == rel and rule == "one-line"}
            for top, block in run_blocks(lines):
                findings.extend((rel, top + number - 1, "one-line", lines[top + number - 2])
                                for number in shell_lines(block, comments(block, False))
                                if top + number - 1 not in named)
        if is_python(rel, first):
            ordered = start_order(text)
            if ordered is None:
                unparsed.append(rel)
            else:
                for rule, numbers in zip(("start-order", "wrapped-clock"), ordered):
                    findings.extend((rel, number, rule, lines[number - 1] if number <= len(lines) else "")
                                    for number in sorted(numbers))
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
    return 1 if findings or unparsed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
