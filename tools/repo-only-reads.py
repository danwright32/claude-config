#!/usr/bin/env python3
"""repo-only-reads.py: find code under payload/ that reads a file only a checkout has
(claude-config#4827).

Usage:
  repo-only-reads.py --root <repo> --trees "<synced trees>" --top-files <file> < <paths>

<paths> is one path per line, relative to <repo>, of the files to read (the suite lists them with
payload/hooks/lib/repo-files.sh). <synced trees> is SYNCED_TREES from lib/synced-trees.sh and
<file> holds `claude-sync top-files` output, one name per line: together they are everything a pull
installs into ~/.claude. A file is read once, in one pass.

A finding is a path a file reaches from its own folder (`$DIR/../x`, `$(dirname "$0")/../x`,
`os.path.join(HERE, "..", "x")`, `join(__dirname, "..", "x")`) or from the installed config
(`~/.claude/x`, `$HOME/.claude/x`, `$CLAUDE_HOME/x`) that resolves, in the repository, to a file or
folder that exists there and that a pull does not install: a top level payload entry the sync does
not carry under that name, or anything outside payload/. Installed, such a read finds nothing.
A read of the repository through lib/checkout-root.sh (`$REPO/...`, `$PAYLOAD/...`) is not a
finding: that is how a suite reads the checkout and says so when it is not in one. Nor is a target
the same file tests for existence anywhere (`[ -f "$DIR/../../claude-sync" ]`, `os.path.exists`,
or a `for` list whose variable is tested in the next lines): such a file already handles its absence.
Lines that are only a comment (`#` in shell and Python; `//`, `/*` or `* ` in JavaScript) are
skipped; text inside a string is read as code.

Prints `<path>:<line>: <what it reaches> <why>` for each finding, sorted. Exit 0 with none, 1 with
any, 2 when it cannot run (a missing argument, an unreadable list, an empty tree list).
"""
import argparse
import os
import posixpath
import re
import sys

CODE_SUFFIXES = (".sh", ".bash", ".py", ".js", ".mjs", ".cjs", ".ts")
PATH_CHARS = r"[A-Za-z0-9_.@/-]"
# A folder named from where the file itself lives, in each language's usual spellings.
SELF_SH = re.compile(
    r"dirname\s+\"?\$\{?(?:BASH_SOURCE(?:\[0\])?|0)\}?\"?\s*\)\"?"
    r"|\$\{(?:BASH_SOURCE(?:\[0\])?|0)%/\*\}\"?"
)
SELF_PY = re.compile(
    r"(?:os\.path\.)?dirname\(\s*(?:os\.path\.(?:abspath|realpath)\(\s*)?__file__\s*\)?\s*\)"
    r"|Path\(\s*__file__\s*\)(?:\.resolve\(\))?\.parent((?:\.parent)*)"
)
SELF_JS = re.compile(r"\b__dirname\b|import\.meta\.dirname")
HOME_READ = re.compile(
    r"(?:~|\$\{?HOME\}?)/\.claude/(" + PATH_CHARS + r"+)"
    r"|\$\{?CLAUDE_HOME(?::-[^}\s]*)?\}?/(" + PATH_CHARS + r"+)"
)
ASSIGN = re.compile(r"(?:^|[\s;(])(?:(?:local|export|readonly)\s+)?([A-Za-z_]\w*)\s*=\s*(.+)$")
JOIN_ARGS = re.compile(r"""\s*,\s*['"]([^'"$`{}]+)['"]""")
SLASH_ARGS = re.compile(r"""\s*/\s*['"]([^'"$`{}]+)['"]""")
# What stands right before a path that is only being tested for existence.
PROBE_BEFORE = re.compile(
    r"(?:\s-[fdeLrs]\s+\"?|\b(?:exists|isfile|isdir|existsSync|is_file|is_dir)\(\s*['\"]?)$")
# `"$X/rel"` or `"$(cd "$X/rel" && pwd)"`: a folder named from another named folder.
NAMED_DIR_RHS = re.compile(r"^\"?(?:\$\(cd\s+\"?)?\$\{?([A-Za-z_]\w*)\}?(/" + PATH_CHARS + r"*)?\"?"
                           r"(?:\s*&&\s*pwd(?:\s+-P)?\)\"?)?$")
FOR_LIST = re.compile(r"\s*for\s+([A-Za-z_]\w*)\s+in\s")
JOIN_CALL = re.compile(r"\b(?:os\.path\.)?(?:path\.)?(?:join|resolve)\(\s*([A-Za-z_]\w*|__dirname)")
URL_READ = re.compile(r"""new\s+URL\(\s*['"](\.\.?/[^'"]*)['"]\s*,\s*import\.meta\.url""")


def norm(path):
    return posixpath.normpath(path) if path else "."


def literal_tail(text):
    """The path written right after a folder expression, up to the first character that is not
    part of a literal path (a variable, a quote, a space)."""
    m = re.match(r"\"?(/" + PATH_CHARS + r"*)", text)
    return m.group(1) if m else ""


def self_dirs(line, selfdir):
    """Every folder expression on a line that names the file's own folder, with what follows it:
    (start, end, resolved folder) for each."""
    out = []
    if not any(k in line for k in ("BASH_SOURCE", "dirname", "${0", "__file__", "__dirname", "import.meta")):
        return out
    for m in SELF_SH.finditer(line):
        out.append((m.start(), m.end(), selfdir))
    for m in SELF_PY.finditer(line):
        extra = (m.group(1) or "").count(".parent")
        out.append((m.start(), m.end(), norm(posixpath.join(selfdir, *([".."] * extra)))))
    for m in SELF_JS.finditer(line):
        out.append((m.start(), m.end(), selfdir))
    return out


def resolve_rhs(rhs, selfdir, known):
    """The folder an assignment's right hand side names, when it is only a folder expression."""
    rhs = rhs.strip().rstrip(";").strip()
    for start, end, d in self_dirs(rhs, selfdir):
        if start <= 12:
            return norm(posixpath.join(d, literal_tail(rhs[end:]).lstrip("/")))
    m = NAMED_DIR_RHS.match(rhs)
    if m and m.group(1) in known:
        return norm(posixpath.join(known[m.group(1)], (m.group(2) or "").lstrip("/")))
    return None


def is_comment(line, js):
    """A line that is only a comment: `#` in shell and Python, and in JavaScript `//`, `/*` or the
    `* ` that continues a block comment. A shell case arm such as `*/*)` is code."""
    s = line.lstrip()
    if not js:
        return s.startswith("#")
    return s.startswith("//") or s.startswith("/*") or s == "*" or s.startswith("* ") or s.startswith("*/")


def reads_in(text, path):
    """(line number, repository path reached, how) for every read from the file's own folder or
    from the installed config."""
    selfdir = posixpath.dirname(path)
    lines = text.split("\n")
    js = path.endswith((".js", ".mjs", ".cjs", ".ts"))
    assigns = [line for line in lines if "=" in line and not is_comment(line, js)]
    known, seen_values = {}, {}
    for _ in range(3):  # a folder named from another named folder, a few levels deep
        for line in assigns:
            for m in ASSIGN.finditer(line):
                d = resolve_rhs(m.group(2), selfdir, known)
                if d is not None:
                    seen_values.setdefault(m.group(1), set()).add(d)
        now = {v: next(iter(ds)) for v, ds in seen_values.items() if len(ds) == 1}
        if now == known:
            break
        known = now
    var_use = re.compile(r"\$\{?(" + "|".join(map(re.escape, known)) + r")\}?(?![A-Za-z0-9_])") if known else None
    var_slash = re.compile(r"(?<![\w.$])(" + "|".join(map(re.escape, known)) + r")((?:" + SLASH_ARGS.pattern + r")+)") \
        if known and path.endswith(".py") else None
    found = []  # (line number, target, how, whether this mention only tests that it exists)
    for n, line in enumerate(lines, 1):
        if is_comment(line, js):
            continue
        # A path in a `for` list whose loop variable is tested for existence in the next lines is
        # read only where it is there.
        loop = FOR_LIST.match(line)
        loop_probe = bool(loop) and any(
            re.search(r"(?:-[fdeLrs]\s+|exists\(|isfile\()\"?\$\{?" + re.escape(loop.group(1)) + r"\b", nxt)
            for nxt in lines[n:n + 3])
        def add(pos, target, how):
            found.append((n, target, how, loop_probe or bool(PROBE_BEFORE.search(line[:pos]))))
        for start, end, d in self_dirs(line, selfdir):
            add(start, norm(posixpath.join(d, literal_tail(line[end:]).lstrip("/"))), "own folder")
        # join(<self>, "..", "x") and <self> / ".." / "x"
        for m in (JOIN_CALL.finditer(line) if ("join(" in line or "resolve(" in line) else ()):
            base = m.group(1)
            d = selfdir if base == "__dirname" else known.get(base)
            if d is None:
                continue
            parts, rest = [], line[m.end():]
            while True:
                am = JOIN_ARGS.match(rest)
                if not am:
                    break
                parts.append(am.group(1)); rest = rest[am.end():]
            if parts:
                add(m.start(), norm(posixpath.join(d, *parts)), "own folder")
        if var_use and "$" in line:
            for m in var_use.finditer(line):
                add(m.start(), norm(posixpath.join(known[m.group(1)], literal_tail(line[m.end():]).lstrip("/"))), "own folder")
        if var_slash:
            for m in var_slash.finditer(line):
                add(m.start(), norm(posixpath.join(known[m.group(1)], *SLASH_ARGS.findall(m.group(2)))), "own folder")
        for m in (URL_READ.finditer(line) if "import.meta" in line else ()):
            add(m.start(), norm(posixpath.join(selfdir, m.group(1))), "own folder")
        for m in (HOME_READ.finditer(line) if (".claude/" in line or "CLAUDE_HOME" in line) else ()):
            rel = (m.group(1) or m.group(2) or "").rstrip("/")
            add(m.start(), norm(posixpath.join("payload", rel)), "installed config")
    # A file that tests whether a target exists anywhere has shown it knows the target can be
    # absent, so its reads of that target are not findings; only a read nothing guards is.
    guarded = {t for _, t, _, probe in found if probe}
    return [(n, t, how) for n, t, how, probe in found if not probe and t not in guarded]


def judge(target, root, trees, top_files):
    """Why reading <target> works only in a checkout, or None when a pull installs it or the
    repository holds nothing there to read."""
    if target == ".." or target.startswith("../") or target in (".", "payload"):
        return None
    if not os.path.lexists(os.path.join(root, target)):
        return None
    if target.startswith("payload/"):
        sub = target[len("payload/"):]
        first = sub.split("/", 1)[0]
        if first in trees:
            return None
        if "/" not in sub and sub in top_files:
            return None
        return "is in payload/ but a pull does not install it, so it is not there in ~/.claude"
    return "is outside payload/, so only a checkout has it"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    ap.add_argument("--root", required=True)
    ap.add_argument("--trees", required=True)
    ap.add_argument("--top-files", required=True)
    a = ap.parse_args()
    trees = set(a.trees.split())
    if not trees:
        print("repo-only-reads: no synced trees were given, so nothing installed could be told apart.", file=sys.stderr)
        return 2
    try:
        with open(a.top_files, encoding="utf-8") as f:
            top_files = {l.strip() for l in f if l.strip()}
    except OSError as e:
        print(f"repo-only-reads: cannot read the top files list: {e}", file=sys.stderr)
        return 2
    if not top_files:
        print("repo-only-reads: the top files list is empty, so every top level file would read as not installed.", file=sys.stderr)
        return 2
    paths = [l.strip() for l in sys.stdin if l.strip()]
    findings, read = [], 0
    for path in paths:
        if not path.startswith("payload/"):
            continue
        full = os.path.join(a.root, path)
        if not os.path.isfile(full):
            continue
        try:
            with open(full, "rb") as f:
                raw = f.read()
        except OSError as e:
            print(f"repo-only-reads: cannot read {path}: {e}", file=sys.stderr)
            return 2
        if not (path.endswith(CODE_SUFFIXES) or raw.startswith(b"#!")):
            continue
        read += 1
        text = raw.decode("utf-8", "replace")
        if "/.." not in text and ".claude/" not in text and "CLAUDE_HOME" not in text \
                and "__dirname" not in text and "__file__" not in text and "import.meta" not in text:
            continue
        for n, target, how in reads_in(text, path):
            why = judge(target, a.root, trees, top_files)
            if why:
                findings.append(f"{path}:{n}: {target}, reached from its {how}, {why}")
    if read == 0:
        print("repo-only-reads: no code file under payload/ was in the list, so nothing was scanned.", file=sys.stderr)
        return 2
    for line in sorted(set(findings)):
        print(line)
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
