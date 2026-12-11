#!/usr/bin/env python3
"""gh-call-check.py: holds the gh calls the suites really made against what gh-bulk-scan.py sees
(claude-config#4946). run-all-tests.sh runs it after the suites, over the files
payload/hooks/lib/gh-call-record.sh wrote:

    gh-call-check.py <repository root> <record file>...

Each recorded call is put down to the file that started it: the nearest of the stand-in's parent and
up whose command line names a tracked file, under the root or as a copy of one elsewhere (a suite's
own HOME/.claude), matched by its last two or more path parts. A parent running inline code
(bash -c, python3 -c, node -e, perl -e) is passed over, and the files that code loads are held with
the starter's: a library function the code sources that runs gh is that library's call, and a gh
the inline code runs itself is the starter's. It is then one of:

  listed         gh-bulk-scan.py --callers lists that file, or a file it loads (shell `.` or
                 `source`, a Python import, a JavaScript require or import, followed onward), running
                 gh with the call's first word, or with words built apart from gh (*)
  test code      the file is a test (a suite running gh itself, or a library function it sourced
                 running gh in the suite's own shell), which the scan does not judge
  miss           a file started the call and neither it nor anything it loads is listed for it
  no file found  no parent's command line names a tracked file: the parent had exited before the
                 call was recorded, or the code ran inline (`python3 -c`, `perl -e`) with no file

Each miss is printed as `MISS: <path> ran gh <word> (<n> calls)`, and the check exits 1 when there is
any, 0 when none, 2 when called wrongly, and 3 when the check itself crashed (a root git cannot
list, a scan that raised), so a crash is never read as a miss found. A call with no file found is
printed with the parent chain it had and does not fail the check: no file can be held against the
scan for it. A file of records
that is missing or empty counts no call, and a run with none says nothing was checked rather than
passing quietly (L98).

    gh-call-check.py <repository root> --unrecorded

lists each gh stand-in a suite writes for an interpreter other than bash, which reads no BASH_ENV and
so is never recorded, and exits 1 when there is any, 3 when it crashed.
"""

import importlib.util
import os
import re
import sys
import traceback

sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("gh_bulk_scan", os.path.join(_here, "gh-bulk-scan.py"))
scan = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(scan)


def read_records(paths):
    calls = []
    for p in paths:
        try:
            # Split on newlines alone: splitlines() also splits on \036, the record's own separator.
            with open(p, encoding="utf-8", errors="replace") as f:
                lines = f.read().split("\n")
        except OSError:
            continue
        for line in lines:
            parts = line.split("\t")
            if len(parts) != 4:
                continue
            debug, standin, args, chain = parts
            calls.append({
                "args": [a for a in args.split("\037")[1:]],
                "chain": [c for c in chain.split("\036")[1:] if c],
                "debug": debug,
            })
    return calls


class Files:
    """The tracked files, found in a command line under the root or as a copy elsewhere."""

    def __init__(self, root, tracked):
        self.root = root.rstrip("/") + "/"
        self.tracked = set(tracked)
        self.by_name = {}
        for p in tracked:
            self.by_name.setdefault(os.path.basename(p), []).append(p)

    def _copy_of(self, token):
        """The tracked file a path outside the root copies: the one sharing the most trailing path
        parts, two or more, or by name alone where no other tracked file has that name."""
        parts = token.split("/")
        same_name = self.by_name.get(parts[-1], [])
        if len(same_name) == 1 and len(parts) > 1 and "." in parts[-1]:
            return same_name[0]
        best, most = None, 1
        for p in same_name:
            same = 0
            for a, b in zip(reversed(parts), reversed(p.split("/"))):
                if a != b:
                    break
                same += 1
            if same > most:
                best, most = p, same
        return best

    def first_in(self, command):
        """The first tracked file a command line names, or None."""
        words = command.split(" ")
        for i, w in enumerate(words):
            w = w.strip("'\"")
            if "/" not in w:
                continue
            if "/../" in w or "/./" in w:
                w = os.path.normpath(w)
            if w.startswith(self.root):
                # A path under the root may hold spaces: grow it word by word until it is a file.
                rel = w[len(self.root):]
                for j in range(i + 1, min(i + 8, len(words)) + 1):
                    if rel in self.tracked:
                        return rel
                    if j < len(words):
                        rel = rel + " " + words[j].strip("'\"")
                continue
            found = self._copy_of(w)
            if found:
                return found
        return None


# What a file loads into its own process: a shell file's `.` and `source`, Python's imports and
# JavaScript's relative require and import. A gh run by a loaded file runs in the loader's process,
# so the recorder can only name the loader.
# The path after `.` or `source`, read as one shell word (quotes and $(...) nested inside it held
# together) by sh_word.
SH_LOAD = re.compile(r"(?:^|[;&|{(!]|\bthen|\bdo|\belse)[ \t]*(?:\.|source)[ \t]+", re.M)
PY_IMPORT = re.compile(r"^\s*(?:from\s+\.*([\w.]+)\s+import\b|import\s+([\w., ]+))", re.M)
PY_FILE = re.compile(r"""["']([\w./-]+\.py)["']""")
JS_LOAD = re.compile(r"""(?:\brequire\s*\(\s*|\bfrom\s+|\bimport\s*\(\s*|^\s*import\s+)['"](\.{1,2}/[^'"]+)['"]""", re.M)
# require(path.join(__dirname, '..', 'x.js')) and import() of the same: the folders written out.
JS_JOIN = re.compile(r"""path\.(?:join|resolve)\(\s*__dirname((?:\s*,\s*['"][^'"]+['"])+)\s*\)""")


def sh_word(text, i):
    """The shell word starting at text[i], to the first blank, ;, & or | outside quotes and $()."""
    start, depth, quote = i, 0, ""
    while i < len(text):
        c = text[i]
        if text.startswith("$(", i) and quote != "'":
            depth += 1
            i += 2
            continue
        if depth:
            if c == ")":
                depth -= 1
        elif quote:
            if c == quote:
                quote = ""
        elif c in "'\"":
            quote = c
        elif c in " \t\n;&|)":
            break
        i += 1
    return text[start:i]


def sh_load_tails(text):
    """The literal end of each path a shell text sources: "$HOOK_DIR/lib/x.sh" -> lib/x.sh, and
    "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/x.sh" -> ../lib/x.sh."""
    tails = []
    for m in SH_LOAD.finditer(text):
        word = sh_word(text, m.end())
        tail = re.sub(r"^.*(?:\$\{[^}]*\}|\)|\$\w+)", "", word).strip("\"'").lstrip("/").rstrip("/")
        if tail and (tail.endswith((".sh", ".bash")) or "." not in os.path.basename(tail)):
            tails.append(tail)
    return tails


class Loads:
    """Each tracked file's loads, resolved to tracked files, and their closure."""

    def __init__(self, root, tracked):
        self.root = root
        self.tracked = set(tracked)
        self.by_name = {}
        for p in tracked:
            self.by_name.setdefault(os.path.basename(p), []).append(p)
        self.direct = {}

    def _nearest(self, here, tail):
        """The tracked file ending in `tail` closest to `here` (most leading folders shared)."""
        best, most = None, -1
        for p in self.by_name.get(os.path.basename(tail), []):
            if not ("/" + p).endswith("/" + tail.lstrip("/")):
                continue
            shared = len(os.path.commonprefix([os.path.dirname(here).split("/"), os.path.dirname(p).split("/")]))
            if shared > most:
                best, most = p, shared
        return best

    def of_text(self, path, text, kind):
        """The tracked files a text of the given kind loads, read as if it were at `path`."""
        found, tails = set(), []
        if kind == "sh":
            tails = sh_load_tails(text)
        elif kind == "py":
            for m in PY_IMPORT.finditer(text):
                names = [m.group(1)] if m.group(1) else re.split(r"\s*,\s*", m.group(2))
                for n in names:
                    n = n.strip().split(" ")[0]
                    if n:
                        tails.append(n.split(".")[0] + ".py")
            tails += [m.group(1) for m in PY_FILE.finditer(text)]
        elif kind == "js":
            here = os.path.dirname(path)
            bases = [os.path.normpath(os.path.join(here, m.group(1))) for m in JS_LOAD.finditer(text)]
            bases += [os.path.normpath(os.path.join(here, *re.findall(r"""['"]([^'"]+)['"]""", m.group(1))))
                      for m in JS_JOIN.finditer(text)]
            for base in bases:
                for cand in (base, base + ".js", base + ".ts", base + ".mjs", base + ".cjs", base + "/index.js", base + "/index.ts"):
                    if cand in self.tracked:
                        found.add(cand)
                        break
        for tail in tails:
            # A path relative to the file's own folder ("$(dirname "$0")/../lib/x.sh") is tried as
            # written from there, then by its literal part alone.
            beside = os.path.normpath(os.path.join(os.path.dirname(path), tail))
            hit = beside if beside in self.tracked else self._nearest(path, re.sub(r"^(?:\.\.?/)+", "", tail))
            if hit and hit != path:
                found.add(hit)
        return found

    def _loads(self, path):
        if path in self.direct:
            return self.direct[path]
        try:
            with open(os.path.join(self.root, path), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            text = ""
        self.direct[path] = self.of_text(path, text, scan.kind_of(self.root, path))
        return self.direct[path]

    def closure(self, path):
        seen, todo = {path}, [path]
        while todo:
            for nxt in self._loads(todo.pop()):
                if nxt not in seen:
                    seen.add(nxt)
                    todo.append(nxt)
        return seen


# A command line running code given inline: bash -c, python3 -c, node -e, perl -e and their kin,
# with any flags before it. ps writes a newline inside the code as \012.
INLINE = [re.compile(r"^(\S*/)?(bash|sh|zsh|python3?|Python)(\s+-[A-Za-z]+)*?\s+-[A-Za-z]*c\s+(.*)$", re.S),
          re.compile(r"^(\S*/)?(node|perl)(\s+-[A-Za-z]+)*?\s+-[A-Za-z]*e\s+(.*)$", re.S)]
INLINE_KIND = {"bash": "sh", "sh": "sh", "zsh": "sh", "python": "py", "python3": "py", "Python": "py", "node": "js"}


def inline_code(command):
    """(kind, code) for a command line running inline code, kind None where it is not read (perl),
    or None for any other command line."""
    # -c gives a shell or Python its code, -e gives node or perl theirs: bash -e is a flag.
    m = INLINE[0].match(command) or INLINE[1].match(command)
    if not m:
        return None
    return INLINE_KIND.get(m.group(2)), m.group(4).replace("\\012", "\n")


def word_of(args):
    first = args[0] if args else ""
    return first if re.fullmatch(r"[a-z][\w-]*", first) else "*"


def check(root, record_paths):
    calls = read_records(record_paths)
    if not calls:
        print("gh-call-check: no gh call was recorded, so nothing was checked.")
        return 0, ""
    tracked = scan.tracked(root)
    files = Files(root, tracked)
    loads = Loads(root, tracked)
    callers = scan.callers(root)
    listed = 0
    misses, tests, lost = {}, {}, {}
    judged = {}
    for c in calls:
        word = word_of(c["args"])
        starter, inline, own = None, [], False
        for cmd in c["chain"]:
            code = inline_code(cmd)
            if code is not None:
                # Inline code runs in its own process: the files it loads are its code, and a gh
                # it runs itself belongs to whatever started it.
                kind, text = code
                if kind == "sh" and (word in scan.sh_runs(text) or "*" in scan.sh_runs(text)):
                    own = True
                inline += [f for f in sorted(loads.of_text("", text, kind)) if f not in inline]
                continue
            f = files.first_in(cmd)
            # A wrapper named gh (the work names guard) hands its words on: what started it did.
            if f and os.path.basename(f) != "gh":
                starter = f
                break
        if not starter and not inline:
            key = (word, c["chain"][0][:300] if c["chain"] else "")
            lost[key] = lost.get(key, 0) + 1
            continue
        key = (starter, tuple(inline), word)
        if key not in judged:
            reach = set()
            for f in ([starter] if starter else []) + inline:
                reach |= loads.closure(f)
            judged[key] = any(word in callers.get(f, ()) or "*" in callers.get(f, ()) for f in reach)
        if judged[key]:
            listed += 1
        elif inline and not own:
            misses[(inline[0], word)] = misses.get((inline[0], word), 0) + 1
        elif starter and scan.is_test(starter):
            tests[starter] = tests.get(starter, 0) + 1
        elif starter:
            misses[(starter, word)] = misses.get((starter, word), 0) + 1
        else:
            key = (word, c["chain"][0][:300])
            lost[key] = lost.get(key, 0) + 1
    plural = lambda n: "" if n == 1 else "s"
    print("gh-call-check: %d gh calls recorded: %d listed by the scan, %d misses, %d made by test code, %d with no file found."
          % (len(calls), listed, sum(misses.values()), sum(tests.values()), sum(lost.values())))
    for (starter, word), n in sorted(misses.items()):
        print("MISS: %s ran gh %s (%d call%s), and gh-bulk-scan.py --callers lists neither it nor a file it loads running gh %s."
              % (starter, word, n, plural(n), word))
    for (word, parent), n in sorted(lost.items()):
        print("no file found: gh %s (%d call%s), whose parent had gone or named no tracked file: %s"
              % (word, n, plural(n), parent or "(gone)"))
    for t, n in sorted(tests.items()):
        print("test code: %s ran gh %d time%s itself, which the scan does not judge." % (t, n, plural(n)))
    return (1 if misses else 0), ""


# The names lib/gh-call-record.sh records a bash stand-in under: gh, or a name with no dot that
# starts with gh- or gh_ or ends with -gh or _gh. Keep the two in step.
STANDIN = r"(?:gh|gh[-_][\w-]*|[\w-]*[-_]gh)"
# A gh stand-in a suite writes: the shebang on the line that writes a file under such a name, the
# line after a heredoc opened into one, or a printf whose target is on its continuation line; in
# JavaScript, a write to path.join(..., 'gh') or a path ending in one.
INTO_GH = re.compile(r""">\s*["']?[^\s"'>]*/""" + STANDIN + r"""["']?(?=[\s;)&|]|$)""")
JS_INTO_GH = re.compile(r"""(?:,\s*|['"][^'"]*/)['"]?""" + STANDIN + r"""['"]\s*\)?\s*,""")
NOT_BASH = re.compile(r"#!\s*(?!/bin/bash\b|/usr/bin/env bash\b)\S")
# A gh seam a suite sets to a path: SOMETHING_GH="$W/name".
SETTING = re.compile(r"""\b[A-Z][A-Z0-9_]*_GH=["']?((?:\$\{?\w+\}?)?/[^"'\s;]*)""")
# A path a suite writes: the target of > or of cp, ln or mv.
WRITES = re.compile(r"""(?:>|\b(?:cp|ln|mv)\b[^;&|\n]*\s)\s*["']?((?:\$\{?\w+\}?)?/[^"'\s;]*)""")
# A fake by its name: fake-gh, fake_gh, stub-gh, gh-fake and the like, with any extension.
FAKE_NAME = re.compile(r"^(?:(?:fake|stub)[-_]?gh|gh[-_]?(?:fake|stub))(?:\.\w+)?$")
JS_SUFFIXES = (".js", ".ts", ".mjs", ".cjs")


def unrecorded(root):
    """Each gh fake the recorder cannot see, as (path, line, what): a stand-in a suite writes for
    an interpreter other than bash, one a suite reaches through a setting under a name the recorder
    does not match, and a fake kept as a file that is not a bash stand-in under such a name and
    does not run the recorder's --record-for."""
    out = []
    for path in scan.tracked(root):
        if not scan.is_test(path):
            continue
        name = os.path.basename(path)
        js = path.endswith(JS_SUFFIXES)
        if not (path.endswith((".sh", ".py")) or js or FAKE_NAME.match(name)):
            continue
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        lines = text.split("\n")
        written = set(WRITES.findall(text))
        if FAKE_NAME.match(name):
            bash_by_name = "." not in name and NOT_BASH.match(lines[0]) is None and lines[0].startswith("#!")
            if not bash_by_name and "--record-for" not in text:
                out.append((path, 1, "a gh fake that does not run lib/gh-call-record.sh --record-for"))
        for i, line in enumerate(lines):
            nxt = lines[i + 1] if i + 1 < len(lines) else ""
            if js:
                if JS_INTO_GH.search(line) and (NOT_BASH.search(line) or ("#!" not in line and NOT_BASH.search(nxt))):
                    out.append((path, i + 1, line.strip()[:160]))
                continue
            same = INTO_GH.search(line) and NOT_BASH.search(line.split(">")[0])
            after = i and INTO_GH.search(lines[i - 1]) and "<<" in lines[i - 1] and NOT_BASH.match(line.strip())
            carried = line.rstrip().endswith("\\") and NOT_BASH.search(line) and INTO_GH.search(nxt)
            if same or after or carried:
                out.append((path, i + 1, line.strip()[:160]))
            if path.endswith(".sh"):
                for m in SETTING.finditer(scan.code_of(line)):
                    base = m.group(1).rstrip("/").rsplit("/", 1)[-1]
                    # A seam pointed at a path the suite never writes runs nothing.
                    if base and "$" not in base and not re.fullmatch(STANDIN, base) and m.group(1) in written:
                        out.append((path, i + 1, "a gh seam set to %s, a name the recorder does not record under" % m.group(1)))
    return out


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print("usage: gh-call-check.py <repository root> <record file>... | --unrecorded", file=sys.stderr)
        return 2
    try:
        if argv[2:] == ["--unrecorded"]:
            found = unrecorded(argv[1])
            for path, n, text in found:
                print("UNRECORDED: %s:%d: its gh calls are never recorded: %s" % (path, n, text))
            return 1 if found else 0
        rc, _ = check(argv[1], argv[2:])
        return rc
    except Exception as e:
        traceback.print_exc()
        print("gh-call-check: the check crashed, so no call was checked: %s: %s" % (type(e).__name__, e))
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
