#!/usr/bin/env python3
"""Tests that judge their subject by how long it took on the wall clock (claude-config#5677).

A row that fails when its subject takes more than a few seconds fails on a busy Mac with nothing
wrong, and costs a rerun of a pull request's checks. Every such row goes through the shared
yardstick, lib/wall_yardstick.py (lib/wall-yardstick.sh from a shell suite), which scales the
ceiling by how slow this run is, or judges a count of the work, or the ratio of two spans timed
turn about in the same run. This finds the next one written by hand.

WHAT IT LOOKS FOR, in a test file (test-*.sh, test_*.py, *.test.ts, *.test.tsx, *.test.js, *.test.mjs), the stand ins and scripts it
writes included, on any line that is not a comment:
  - shell: an elapsed time, `$((SECONDS - t0))`, `$(( $(date +%s) - t0 ))` or `$((t1 - t0))` of two
    clock readings, compared with -lt, -le, -gt or -ge, or held in a name that is compared so, or
    handed to awk and compared there. A clock reading is $SECONDS, $EPOCHSECONDS, $EPOCHREALTIME,
    date or gdate printing %s (backticks too), a perl or python one-liner reading the time, or a
    call of a shell function whose body reads one of those. A span worked out by awk, bc or python
    from two clock readings is a span, and so is a name copied from a span or set from a command
    substitution that prints one. After `SECONDS=0`,
    $SECONDS is itself a span, compared with a bound as above;
  - shell: a deadline kill, `timeout N`, `gtimeout N` or `bounded_run N`, run as a command (after
    if, while, a separator or variable settings too, with a signal or kill-after option, N with a
    unit or not), whose N the yardstick did not scale (`$(wall_deadline N)` or `$(wall_scaled N)`
    from lib/wall-yardstick.sh scales it);
  - shell: a fixed number of seconds added to a figure the yardstick scales elsewhere in the file
    (`wall_deadline "$X"` or `wall_scaled "$X"`), or to a name copied from or into one,
    `$(( X + 60 ))`: a kill, deadline or slack around a scaled ceiling that is not scaled with it
    fires inside the ceiling on a slow run. A figure scaled with it,
    `$(( $(wall_scaled "$X") + 60 ))`, or a name set from wall_scaled, is not reported;
  - shell: a timed row whose failure drops the ceiling it was judged by: the row that reads the
    verdict of wall_within or wall_within_reference (the judgement itself after if or before && or
    ||, or a line reading the name its $? was kept in, before the next wall_begin or judgement),
    with the lines that continue it, carrying neither $WALL_SAID nor a name copied from it;
  - shell: a nested run pinned to a quiet Mac's yardstick (`WALL_YARDSTICK_UNIT=quiet`), which
    scales nothing itself, handed a deadline, timeout, stall, ceiling, limit, grace or wait in its
    environment that is not 0, not `$(wall_scaled N)` and not a name set from wall_scaled or
    wall_deadline (or a copy of one): its parent is the only place left to scale it;
  - python: a fixed `timeout=N` between a `begin(` of the yardstick and the `within(` or
    `at_least(` that ends that span (`timeout=wy.scaled(started, N)` scales it from the span's own
    reading), and a `within(` whose words are thrown away: `[0]` of it, `ok, _ =`, or a second
    name never read;
  - python: `time.monotonic()`, `time.time()`, `time.perf_counter()` (or their _ns twins, with time
    imported under another name too), one of them imported from time by name, aliased or not, or
    `datetime.now()` or `utcnow()`, less a reading, compared with < <= > >= or handed to
    assertLess, assertGreater and their kin, or held in a name compared so;
  - typescript, in a *.test.ts, *.test.tsx, *.test.js or *.test.mjs: `performance.now()` or `Date.now()` less a reading, compared with
    < <= > >= or handed to toBeLessThan or toBeGreaterThan, or held in a name expected so. A ratio
    of two spans is a same run yardstick and is not reported. A mod test a shell suite writes as a
    fixture is not read as typescript: it is a checker's input, run by nothing but that checker.
It does not see a span returned from a function and compared where it is called, a span carried
through arithmetic into another name, a start time handed to a separate program and compared there,
a span compared in a file named other than above, python's subprocess timeout= outside a judged
span, a typescript kill or failure message, a nested run of a suite handed a deadline in its
environment that it scales again by a reading of its own, a sleep counted in
a poll loop, or the output of `time` or TIMEFORMAT compared afterwards.
A comparison against the one shared hang ceiling, lib/hang-wait.sh's HANG_S (300 s, a number only
a hang reaches, claude-config#1620), or a stand in's copy of it, FAKE_HANG_S defaulting to the same
300, times a whole number or not, is a wait's way out of a hang, not a judgement of speed, and is not
reported; in a file that sets either to a number of its own it is, however it is set (export,
readonly, declare, local, :=, for, in front of a command for FAKE_HANG_S, or python's environment).
HANG_S handed to one command of the lib under test is that command's, not the suite's. A bound
merely named HANG is not that ceiling. A deadline kill of 0, or of a name only ever set to 0, sets no deadline.
A span compared with a name set from `$(wall_deadline N)` or `$(wall_scaled N)` is held to a bound the yardstick scaled,
as a deadline kill of one is, and is not reported.
A reading compared with a moment rather than a span (`$SECONDS -ge $deadline`, the deadline set
from $SECONDS) is not reported.
A heredoc in a shell test is a program of its own (a stand in, or a fixture another checker reads):
its rows are judged by the names its own body sets, never by a name the script around it set from
the clock, and a deadline kill inside one is text or a stand in's own, not the suite's. A command
inside quotes is text, not a deadline kill. A shell reading retried while it was slow, in a loop
that says SUITE-PART-UNMEASURED once every try was slow, judges nothing by the clock: the
comparison only picks which reading is precise enough to compare, and no slowness fails it.

Reads the paths to judge, relative to --root, one per line on stdin, and judges only the test files
among them. Prints `<path>:<line>: <text>` for each, and exits 1 when there is any.
"""
import argparse
import importlib.util
import os
import re
import sys

READER_ERROR = None
try:
    _dont_write = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    try:
        _spec = importlib.util.spec_from_file_location(
            "shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py"))
        _sw = importlib.util.module_from_spec(_spec)
        _spec.loader.exec_module(_sw)
        heredoc_openers = _sw.heredoc_openers
    finally:
        sys.dont_write_bytecode = _dont_write
except Exception as e:  # noqa: BLE001
    READER_ERROR = "%s: %s" % (type(e).__name__, e)

SH_BASE_CLOCK = (r"\\?\$\{?SECONDS\}?|\bSECONDS\b|\$\{?EPOCH(?:SECONDS|REALTIME)\}?|\bEPOCH(?:SECONDS|REALTIME)\b"
                 r"|\$\(\s*g?date\b[^)]*%s[^)]*\)|`\s*g?date\b[^`]*%s[^`]*`")
PY_NAMES = ("monotonic", "time", "perf_counter", "monotonic_ns", "time_ns", "perf_counter_ns")
SH_CMP = r"(?:-lt|-le|-gt|-ge)"
PY_CMP = r"(?:<=|>=|<|>)"
PY_ASSERT = r"assert(?:Less|Greater|LessEqual|GreaterEqual)\s*\("
INLINE_CLOCK = re.compile(r"\bperl\b.*(?:Time::HiRes|\btime\b)|\bpython3?\b.*\btime\.(?:time|monotonic|perf_counter)(?:_ns)?\(|\bg?date\b[^;|]*%s")
FUNC = re.compile(r"^\s*(?:function\s+)?([A-Za-z_][\w-]*)\s*\(\)\s*\{?(.*)$")
DEADLINE = re.compile(r"(?:^\s*|[;&|(]\s*|\$\(\s*|\b(?:then|do|else|if|elif|while|until)\s+)"
                      r"(?:!\s+)?"
                      r"(?:(?:env|command|exec|nice|sudo)\s+(?:-[A-Za-z-]+(?:\s+\d+)?\s+)*"
                      r"|[A-Za-z_]\w*=(?:\"[^\"]*\"|'[^']*'|\S*)\s+)*"
                      r"(g?timeout|bounded_run)\s+"
                      r"(?:(?:-s|-k|--signal|--kill-after)\s+\S+\s+|-{1,2}[A-Za-z][\w-]*(?:=\S+)?\s+)*"
                      r"(\"[^\"]*\"|'[^']*'|\S+)")
RESET = re.compile(r"(?:^|[;&]\s*)\s*(?:local\s+)?SECONDS=0\b")
_HANG_REF = r"\\?\$(?:\{(?:FAKE_)?HANG_S(?::-300)?\}|(?:FAKE_)?HANG_S\b)"
SHARED_HANG = re.compile(r"\s*\\?\"?(?:" + _HANG_REF + r"|\\?\$\(\(\s*(?:" + _HANG_REF + r"|(?:FAKE_)?HANG_S)\s*\*\s*\d+\s*\)\))\\?\"?(?=[\s\]);]|$)"
                         r"|\s*float\(\s*os\.environ\.get\(\s*[\"']FAKE_HANG_S[\"']\s*,\s*[\"']300[\"']\s*\)\s*\)")
OWN_HANG = (re.compile(r"(?<![\w${])(?:FAKE_)?HANG_S=(\"[^\"]*\"|'[^']*'|[^\s;)]*)"),
            re.compile(r"\$\{(?:FAKE_)?HANG_S:?=([^}]*)\}"),
            re.compile(r"\bfor\s+(?:FAKE_)?HANG_S\s+in\s+([^;]*)"),
            re.compile(r"[\"'](?:FAKE_)?HANG_S[\"']\s*(?:\]\s*=|:|,)\s*([^,)}\n]*)"))
SHARED_FROM = re.compile(r"\s*\"?\$\{?(?:HANG_S\b|SUITE_HANG_SECONDS)"
                         r"|\s*(?:int|float|str)?\(?\s*os\.environ(?:\.get\(|\[)\s*[\"'](?:HANG_S|SUITE_HANG_SECONDS)[\"']")


def is_test(path):
    base = os.path.basename(path)
    return (base.startswith("test-") and base.endswith(".sh")) or (base.startswith("test_") and base.endswith(".py")) or base.endswith((".test.ts", ".test.tsx", ".test.js", ".test.mjs"))


def comment(line):
    s = line.lstrip()
    return s.startswith("#") or s.startswith("//")


def alt(names):
    return "|".join(re.escape(n) for n in sorted(names)) or "(?!)"


def quoted_at(line, pos):
    stack = [None]
    i = 0
    while i < pos:
        c = line[i]
        q = stack[-1]
        if q == "'":
            if c == "'":
                stack[-1] = None
        elif c == "\\":
            i += 2
            continue
        elif c == "$" and line[i + 1:i + 2] == "(":
            stack.append(None)
            i += 2
            continue
        elif c == "'" and q is None:
            stack[-1] = "'"
        elif c == '"':
            stack[-1] = None if q == '"' else '"'
        elif c == ")" and q is None and len(stack) > 1:
            stack.pop()
        i += 1
    return stack[-1] is not None


def clock_functions(lines):
    found = set()
    i = 0
    while i < len(lines):
        m = None if comment(lines[i]) else FUNC.match(lines[i])
        if not m:
            i += 1
            continue
        body = [m.group(2)]
        if "}" not in m.group(2):
            j = i + 1
            while j < len(lines) and j < i + 40 and lines[j].strip() != "}":
                body.append(lines[j])
                j += 1
            i = j
        if any(INLINE_CLOCK.search(b) or re.search(SH_BASE_CLOCK.replace(r"|\bSECONDS\b", ""), b) for b in body if not comment(b)):
            found.add(m.group(1))
        i += 1
    return found


def py_clock(lines):
    names = set()
    modules = {"time"}
    dates = {"datetime"}
    for ln in lines:
        m = re.match(r"\s*import\s+(.+)$", ln)
        if m:
            for item in m.group(1).split(","):
                parts = item.split()
                if len(parts) == 3 and parts[0] == "time" and parts[1] == "as":
                    modules.add(parts[2])
        for m in re.finditer(r"\bimport\s+datetime\s+as\s+([A-Za-z_]\w*)", ln):
            dates.add(m.group(1) + ".datetime")
        m = re.match(r"\s*from\s+datetime\s+import\s+(.+)$", ln)
        if m:
            for item in m.group(1).strip("()").split(","):
                parts = item.split()
                if parts and parts[0] == "datetime":
                    dates.add(parts[-1] if len(parts) == 3 and parts[1] == "as" else parts[0])
        m = re.match(r"\s*from\s+time\s+import\s+(.+)$", ln)
        if not m:
            continue
        for item in m.group(1).strip("()").split(","):
            parts = item.split()
            if parts and parts[0] == "*":
                names.update(PY_NAMES)
            elif parts and parts[0] in PY_NAMES:
                names.add(parts[-1] if len(parts) == 3 and parts[1] == "as" else parts[0])
    bare = "|".join(re.escape(n) for n in sorted(names))
    mods = "|".join(re.escape(n) for n in sorted(modules))
    dts = "|".join(re.escape(n) for n in sorted(dates | set("datetime." + d for d in dates)))
    base = (r"(?<![\w.])(?:" + mods + r")\.(?:monotonic|time|perf_counter)(?:_ns)?\(\)"
            r"|(?<![\w.])(?:" + dts + r")\.(?:now|utcnow)\([^()]*\)")
    return r"(?:" + base + (r"|(?<![\w.])(?:" + bare + r")\(\)" if bare else "") + r")"


def top_level_split(text):
    parts, depth, cur = [], 0, ""
    for ch in text:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append(cur)
            cur = ""
        else:
            cur += ch
    return parts + [cur]


def tuple_targets(line, py):
    m = re.match(r"\s*\(?\s*([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)+)\s*,?\s*\)?\s*=(?!=)\s*(.+)$", line)
    if not m:
        return set()
    targets = [n.strip() for n in m.group(1).split(",")]
    values = top_level_split(m.group(2).strip().strip("()") if m.group(2).strip().startswith("(") and m.group(2).strip().endswith(")") and len(top_level_split(m.group(2).strip())) == 1 else m.group(2))
    if len(values) != len(targets):
        return set()
    return {n for n, v in zip(targets, values) if re.fullmatch(r"\s*(?:[\w.]*\.)?" + py + r"\s*", v)}


def clock_names(lines, sh_clock, py):
    names = set()
    for ln in lines:
        if comment(ln):
            continue
        for m in re.finditer(r"\b([A-Za-z_]\w*)=\"?(?:" + sh_clock + r")", ln):
            names.add(m.group(1))
        for m in re.finditer(r"\b([A-Za-z_]\w*)=\"?\$\((.*)", ln):
            if INLINE_CLOCK.search(m.group(2)[:200]) and not re.match(r"\s*awk\b", m.group(2)):
                names.add(m.group(1))
        for m in re.finditer(r"(?<!,)(?<!,\s)\b([A-Za-z_]\w*)\s*=\s*(?:[\w.]*\.)?" + py, ln):
            names.add(m.group(1))
        names.update(tuple_targets(ln, py))
        for m in re.finditer(r"\b(?:const|let|var)\s+([A-Za-z_]\w*)\s*=\s*(?:Date|performance)\.now\(\)", ln):
            names.add(m.group(1))
    return names


def elapsed_pattern(names, typescript, sh_clock, py):
    a = alt(names)
    if typescript:
        return re.compile(r"(?:Date|performance)\.now\(\)\s*-\s*\b(?:" + a + r")\b")
    sh_side = r"(?:" + sh_clock + r"|\$?\{?\b(?:" + a + r")\b\}?)"
    sh = r"\(\(\s*" + sh_side + r"\s*-\s*\$?\{?\b(?:" + a + r")\b\}?\s*\)\)"
    pyx = r"(?:[\w.]*\.)?" + py + r"\s*-\s*\b(?:" + a + r")\b"
    return re.compile(r"(?:" + sh + r"|" + pyx + r")")


def heredocs(lines):
    bodies = []
    i = 0
    while i < len(lines):
        op = None if comment(lines[i]) else next((h for h in heredoc_openers(lines[i]) if not quoted_at(lines[i], h[0])), None)
        if op:
            marker, strip_tabs = op[1], op[2]
            end = next((j for j in range(i + 1, len(lines))
                        if (lines[j].lstrip("\t") if strip_tabs else lines[j]).rstrip("\r") == marker), None)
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
        return judge_lines(path, lines, False)
    bodies = heredocs(lines)
    inside = set(k for b in bodies for k in b)
    parts = [([ln if k not in inside else "" for k, ln in enumerate(lines)], True)]
    parts += [([ln if k in b else "" for k, ln in enumerate(lines)], False) for b in bodies]
    found = {}
    for part, outer in parts:
        for i, s in judge_lines(path, part, outer):
            if not retried(part, i - 1):
                found[i] = s
    return sorted(found.items())


def hang_is_shared(lines):
    for ln in lines:
        if comment(ln):
            continue
        for pattern in OWN_HANG:
            for m in pattern.finditer(ln):
                if pattern is OWN_HANG[3] and re.search(r"\.get\(\s*$", ln[:m.start()]):
                    continue
                if pattern is OWN_HANG[0] and not m.group(0).startswith("FAKE_") and for_one_command(ln, m):
                    continue
                if not SHARED_FROM.match(m.group(1)):
                    return False
    return True


def for_one_command(ln, m):
    before = re.split(r";|&&|\|\||\bthen\b|\bdo\b|\belse\b|\{|\(", ln[:m.start()])[-1]
    if re.search(r"\b(?:export|readonly|declare|local|typeset)\b", before):
        return False
    rest = [w for w in re.split(r"&&|\|\||[|&]", statement(ln[m.end():]))[0].split() if not re.match(r"[A-Za-z_]\w*=", w)]
    return bool(rest) and not rest[0].startswith("#")


def statement(rest):
    for i, c in enumerate(rest):
        if c == ";" and not quoted_at(rest, i):
            return rest[:i]
    return rest


def literal_values(lines, name):
    values = []
    for ln in lines:
        if comment(ln):
            continue
        for m in re.finditer(r"(?:^|[;&|]\s*|\b(?:then|do|else)\s+)\s*(?:local\s+|export\s+)?" + re.escape(name) + r"=([^\s;&|)]*)", ln):
            values.append(m.group(1).strip("\"'"))
        for m in re.finditer(r"\bfor\s+" + re.escape(name) + r"\s+in\s+([^;]*)", ln):
            values += [v.strip("\"'") for v in m.group(1).split()]
    return values


def positive(text):
    m = re.fullmatch(r"(\d+(?:\.\d*)?|\.\d+)[smhd]?", text)
    return bool(m) and float(m.group(1)) > 0


def scaled_names(lines):
    names = set()
    for ln in lines:
        for m in re.finditer(r"\b([A-Za-z_]\w*)=\"?\$\(\s*wall_(?:deadline|scaled)\b", ln):
            names.add(m.group(1))
    return names


def deadline_kills(lines):
    scaled = scaled_names(lines)
    found = []
    for i, ln in enumerate(lines, 1):
        if comment(ln):
            continue
        for m in DEADLINE.finditer(ln):
            if quoted_at(ln, m.start(1)):
                continue
            arg = m.group(2)
            if "wall_deadline" in arg or "wall_scaled" in arg or any(re.fullmatch(r"\"?\$\{?" + re.escape(n) + r"\}?\"?", arg) for n in scaled):
                continue
            bare = arg.strip("\"'")
            named = re.fullmatch(r"\$\{?([A-Za-z_]\w*)\}?", bare)
            if "$" not in bare and not positive(bare):
                continue
            if named:
                values = literal_values(lines, named.group(1))
                if values and not any(positive(v) or "$" in v for v in values):
                    continue
            found.append(i)
            break
    return found


SH_BEGIN = re.compile(r"(?:^|[;&|({]\s*|\s)wall_begin\b")
SH_JUDGE = re.compile(r"(?:^|[;&|({]\s*|\s)wall_within(?:_reference)?\b")
PLAIN_COPY = re.compile(r"(?:^|[;&]\s*|\b(?:local|export|readonly)\s+)\s*([A-Za-z_]\w*)=\"?\$\{?([A-Za-z_]\w*)\}?\"?\s*(?=$|;|&&|\|\||#)")


SAID_COPY = re.compile(r"\b([A-Za-z_]\w*)=(?:\"[^\"]*)?\$\{?WALL_SAID\b")


def unquoted(pattern, line):
    return next((m for m in pattern.finditer(line) if not quoted_at(line, m.end() - 1)), None)


def unscaled_margins(lines):
    if "wall_" not in "".join(lines):
        return []
    scaled = scaled_names(lines)
    fam = set()
    for ln in lines:
        if not comment(ln):
            for m in re.finditer(r"\bwall_(?:deadline|scaled)\s+\"?\$\{?([A-Za-z_]\w*)\}?\"?", ln):
                if not quoted_at(ln, m.start()):
                    fam.add(m.group(1))
    fam -= scaled
    pairs = [m.groups() for ln in lines if not comment(ln) for m in PLAIN_COPY.finditer(ln) if not quoted_at(ln, m.start(1))]
    while True:
        more = set()
        for a, b in pairs:
            if a in fam and b not in fam | scaled:
                more.add(b)
            if b in fam and a not in fam | scaled:
                more.add(a)
        if not more:
            break
        fam |= more
    if not fam:
        return []
    f = r"\$?\{?\b(?:" + alt(fam) + r")\b\}?"
    margin = re.compile(r"\$\(\(\s*" + f + r"\s*\+\s*\d|\$\(\(\s*\d+(?:\.\d+)?\s*\+\s*" + f + r"\s*\)\)")
    return [i for i, ln in enumerate(lines, 1)
            if not comment(ln) and "wall_deadline" not in ln and "wall_scaled" not in ln and unquoted(margin, ln)]


QUIET_PIN = re.compile(r"\bWALL_YARDSTICK_UNIT=[\"']?quiet\b")
CHILD_FIGURE = re.compile(r"(?:^|[\s(;&|])((?:[A-Za-z_]\w*)?(?:TIMEOUT|DEADLINE|STALL|CEILING|LIMIT|GRACE|WAIT)\w*)=(\"[^\"]*\"|'[^']*'|[^\s;&|)]*)")


def scaled_with_copies(lines):
    scaled = scaled_names(lines)
    pairs = [m.groups() for ln in lines if not comment(ln) for m in PLAIN_COPY.finditer(ln)]
    while True:
        more = set(a for a, b in pairs if b in scaled and a not in scaled)
        if not more:
            return scaled
        scaled |= more


def quiet_pins(lines):
    if "quiet" not in "".join(lines):
        return []
    scaled = scaled_with_copies(lines)
    found = []
    for i, ln in enumerate(lines):
        if comment(ln) or not unquoted(QUIET_PIN, ln):
            continue
        start = i
        while start > 0 and lines[start - 1].rstrip().endswith("\\"):
            start -= 1
        end = i
        while end + 1 < len(lines) and lines[end].rstrip().endswith("\\"):
            end += 1
        for k in range(start, end + 1):
            for m in CHILD_FIGURE.finditer(lines[k]):
                if quoted_at(lines[k], m.start(1)):
                    continue
                v = m.group(2).strip("\"'")
                named = re.fullmatch(r"\$\{?([A-Za-z_]\w*)\}?", v)
                if v == "0" or "wall_scaled" in v or "wall_deadline" in v or (named and named.group(1) in scaled):
                    continue
                found.append(k + 1)
                break
    return found


def unsaid_failures(lines):
    found = []
    if "wall_within" not in "".join(lines):
        return found
    for i, ln in enumerate(lines):
        if comment(ln):
            continue
        j = unquoted(SH_JUDGE, ln)
        if not j:
            continue
        window = [i]
        k = i + 1
        while k < len(lines) and not unquoted(SH_BEGIN, lines[k]) and not unquoted(SH_JUDGE, lines[k]):
            window.append(k)
            k += 1
        said = set(m.group(1) for k2 in window for m in SAID_COPY.finditer(lines[k2]))
        said_ref = re.compile(r"\$\{?\b(?:WALL_SAID|" + alt(said) + r")\b")
        rows = []
        if re.search(r"\b(?:if|elif|while|until)\s+(?:!\s*)?wall_within", ln) or re.search(r"wall_within(?:_reference)?\b[^;|&]*(?:&&|\|\|)", ln):
            if not any(said_ref.search(lines[k2]) for k2 in window):
                rows.append(i)
        rc = re.search(r";\s*(?:local\s+)?([A-Za-z_]\w*)=\$\?", ln[j.end():])
        if rc:
            ref = re.compile(r"\$\{?" + re.escape(rc.group(1)) + r"\b")
            rows += [k2 for k2 in window if k2 != i and not comment(lines[k2]) and ref.search(lines[k2])]
        for r in rows:
            row = [r]
            while row[0] > 0 and lines[row[0] - 1].rstrip().endswith("\\"):
                row.insert(0, row[0] - 1)
            while (row[-1] + 1 < len(lines) and len(row) < 8
                   and (lines[row[-1]].rstrip().endswith(("\\", "&&", "||", "then", "else", "do"))
                        or re.match(r"\s*(?:&&|\|\||then\b|else\b|elif\b|fi\b)", lines[row[-1] + 1])
                        or (re.search(r"\bif\b", lines[row[0]]) and not any(re.search(r"\bfi\b", lines[x]) for x in row)))):
                row.append(row[-1] + 1)
            if not any(said_ref.search(lines[x]) for x in row):
                found.append(r + 1)
    return found


def python_spans(lines):
    names = {"wy", "wall_yardstick"}
    for ln in lines:
        for m in re.finditer(r"\bimport\s+wall_yardstick\s+as\s+(\w+)", ln):
            names.add(m.group(1))
    py_begin = re.compile(r"\b(?:" + alt(names) + r")\.begin\(")
    py_end = re.compile(r"\b(?:" + alt(names) + r")\.(?:within|at_least)\(")
    py_judge = re.compile(r"\b(?:" + alt(names) + r")\.within\(")
    found = []
    text = "".join(lines)
    if ".begin(" not in text and ".within(" not in text:
        return found
    inside = False
    for i, ln in enumerate(lines, 1):
        if comment(ln):
            continue
        if unquoted(py_begin, ln):
            inside = True
        if inside and unquoted(re.compile(r"\btimeout\s*=\s*\d"), ln):
            found.append(i)
        if unquoted(py_end, ln):
            inside = False
        j = unquoted(py_judge, ln)
        if not j:
            continue
        head, tail = ln[:j.start()], ln[j.end():]
        pair = re.search(r"\b\w+\s*,\s*(\w+)\s*=\s*$", head)
        if re.match(r"(?:[^()]|\([^()]*\))*\)\s*\[\s*0\s*\]", tail):
            found.append(i)
        elif pair and (pair.group(1) == "_" or not any(re.search(r"\b" + re.escape(pair.group(1)) + r"\b", later) for later in lines[i:])):
            found.append(i)
    return found


def judge_lines(path, lines, outer=False):
    funcs = clock_functions(lines) if path.endswith(".sh") else set()
    sh_clock = SH_BASE_CLOCK + "".join(r"|\$\(\s*" + re.escape(f) + r"\s*\)|`\s*" + re.escape(f) + r"\s*`" for f in sorted(funcs))
    py = py_clock(lines)
    names = clock_names(lines, sh_clock, py)
    elapsed = elapsed_pattern(names, path.endswith((".ts", ".tsx", ".js", ".mjs")), sh_clock, py)
    ref = re.compile(r"\$\{?\b(?:" + alt(names) + r")\b\}?|" + sh_clock)
    spans = set()
    moments = set()
    for ln in lines:
        if comment(ln):
            continue
        for m in re.finditer(r"\b([A-Za-z_]\w*)\s*=\s*", ln):
            e = elapsed.search(ln, m.end())
            rest = ln[m.end():]
            if e and (e.start() - m.end() <= 3 or e.end() <= m.end() + len(statement(rest))):
                spans.add(m.group(1))
            if re.match(r"\"?\$\((?:\s*(?:awk|bc|python3?|perl)\b)", rest) and len(ref.findall(rest)) >= 2:
                spans.add(m.group(1))
            if re.match(r"\"?\$\(\(\s*\$?\{?SECONDS\}?\s*\+", rest):
                moments.add(m.group(1))
    first_reset = next((i for i, ln in enumerate(lines) if not comment(ln) and RESET.search(ln)), None)
    if first_reset is not None:
        for ln in lines[first_reset + 1:]:
            if comment(ln):
                continue
            for m in re.finditer(r"(?:^|[\s;&(])(?:local\s+)?([A-Za-z_]\w*)=\"?\$\{?SECONDS\}?\"?(?=[\s;&)]|$)", ln):
                spans.add(m.group(1))
    while True:
        more = set()
        for ln in lines:
            if comment(ln):
                continue
            for m in re.finditer(r"\b([A-Za-z_]\w*)=", ln):
                rhs = statement(ln[m.end():])
                if m.group(1) in spans:
                    continue
                if re.search(r"\$\{?\b(?:" + alt(spans) + r")\b", rhs) and "/" not in rhs:
                    more.add(m.group(1))
                elif re.match(r"\"?\$\((?!\()", ln[m.end():]) and re.search(
                        r"\b(?:echo|printf\s+(?:'[^']*'|\"[^\"]*\"))\s+\"?\$\{?\b(?:" + alt(spans) + r")\b\}?\"?\s*\)", ln[m.end():]):
                    more.add(m.group(1))
        if not more:
            break
        spans |= more
    s = alt(spans)
    span_sh = re.compile(r"(?:\$\{?\b(?:" + s + r")\b\}?[\"']?\s*" + SH_CMP + r"\s*(\S+))|(?:\(\(\s*\b(?:" + s + r")\b\s*" + PY_CMP + r"\s*([^)]+))")
    span_py = re.compile(r"\b(?:" + s + r")\b\s*" + PY_CMP + r"\s*([\w.]+)|" + PY_ASSERT + r"\s*\b(?:" + s + r")\b\s*,\s*([^,)]+)")
    span_ts = re.compile(r"expect\(\s*\b(?:" + s + r")\b\s*\)\s*\.\s*(?:toBeLessThan|toBeGreaterThan)")
    span_awk = re.compile(r"-v\s+([A-Za-z_]\w*)=\"?\$\{?\b(?:" + s + r")\b\}?\"?")
    reset = any(RESET.search(ln) for ln in lines if not comment(ln))
    sec_sh = re.compile(r"\$\{?SECONDS\}?(?:\s*\)\))?[\"']?\s*(?:\]\s*)?" + SH_CMP + r"\s*(\S+)|\(\(\s*\$?SECONDS\s*" + PY_CMP + r"\s*([^)]+)")
    is_moment = re.compile(r"\"?\$\{?\b(?:" + alt(moments) + r")\b\}?\"?")
    shared = hang_is_shared(lines)
    scaled = scaled_names(lines)
    scaled_bound = re.compile(r"\s*\\?\"?\$\{?(?:" + alt(scaled) + r")\}?\\?\"?(?=[\s\]);]|$)") if scaled else None

    def ceiling(text):
        if shared and SHARED_HANG.match(text):
            return True
        return bool(scaled_bound and scaled_bound.match(text))

    found = []
    for i, ln in enumerate(lines, 1):
        if comment(ln):
            continue
        hit = None
        for m in elapsed.finditer(ln):
            after = ln[m.end():m.end() + 60]
            before = ln[max(0, m.start() - 40):m.start()]
            tail = ln[m.end():]
            c = re.match(r"\s*[\"']?\s*(?:\]\s*)?" + SH_CMP, tail) or re.match(r"\s*\)?\s*" + PY_CMP, tail)
            if c and not ceiling(tail[c.end():]):
                hit = ln
            elif re.search(PY_ASSERT + r"\s*$", before) or re.search(r"(?:toBeLessThan|toBeGreaterThan)", after):
                hit = ln
        if hit is None and spans:
            for m in list(span_sh.finditer(ln)) + list(span_py.finditer(ln)):
                g = next((k for k in range(1, len(m.groups()) + 1) if m.group(k)), None)
                if g is None or not ceiling(ln[m.start(g):]):
                    hit = ln
            if span_ts.search(ln):
                hit = ln
            for m in span_awk.finditer(ln):
                v = re.escape(m.group(1))
                if re.search(r"\b" + v + r"(?:\s*\+\s*0)?\s*" + PY_CMP + r"|" + PY_CMP + r"=?\s*" + v + r"\b", ln[m.end():]):
                    hit = ln
        if hit is None and reset:
            for m in sec_sh.finditer(ln):
                g = next((k for k in range(1, 3) if m.group(k)), None)
                bound = (m.group(g) if g else "").strip()
                if not is_moment.fullmatch(bound) and not ceiling(ln[m.start(g):] if g else ""):
                    hit = ln
        if hit is not None:
            found.append((i, ln.strip()))
    armed = unscaled_margins(lines) + unsaid_failures(lines) + python_spans(lines) + quiet_pins(lines)
    if outer:
        armed += deadline_kills(lines)
    have = set(i for i, _ in found)
    for i in sorted(set(armed)):
        if i not in have:
            found.append((i, lines[i - 1].strip()))
    found.sort()
    return found


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", required=True)
    args = ap.parse_args(argv[1:])
    if READER_ERROR:
        print("wall-clock-rows: lib/shell-words.py could not be loaded (%s), so no heredoc can be read" % READER_ERROR, file=sys.stderr)
        return 2
    bad = []
    for rel in sys.stdin.buffer.read().decode("utf-8", errors="replace").split("\n"):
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
