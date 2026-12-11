#!/usr/bin/env python3
"""gh-bulk-scan.py: find scripts that read GitHub in bulk without the allowance floor
(claude-config#4841). Run by tests/test-gh-allowance-scan.sh over the whole repository.

A bulk reader reads page after page through a listing that grows with the repository, or once per
item in a loop, and every one must call GitHub through payload/hooks/lib/gh-allowance.sh (gha_gh) or
its Python twin (gh_allowance.run), which stop it at the floor kept for merges. This prints one line
for each raw gh read that reads in bulk:

    <path>:<line>: <kind>: <the line>

  paginate   a raw `gh api --paginate` over a repository wide listing (shell), or a "--paginate"
             handed to gh by a Python file that does not use gh_allowance
  page-loop  a raw gh read in a file that steps a page= number through a GitHub listing
  loop       a raw gh read inside a loop that reads on through every item: a loop that leaves at
             its first answer (break or return), as one trying each signed in account in turn does,
             reads once, not in bulk

and exits 1 when there is any, 0 when none, 2 when called wrongly.

A read is `gh api`, or a gh noun with list, view, checks, diff, download or status, or gh search; a
write (create, comment, edit, merge) is not judged. Paging one item's own listing (one pull
request's files, one issue's comments, the runs of one commit) is bounded by that item, so is not a
repository wide listing.

WHAT IT CANNOT SEE, said here so its silence is not read as more than it is (L564, L400):
  - a loop that calls a function which runs gh: only the place gh itself is written is judged, so a
    wrapper called from a loop is caught only when its file steps a page number (page-loop);
  - gh run through a variable or a wrapper name (`"$GH"`, `_sq_gh`, Python's `[self.gh] + args`),
    except that a Python file handing gh "--paginate" is caught wherever gh is run;
  - TypeScript and JavaScript (the mods, skills/pennie-dev-update/gather.js), which have no twin of
    the helper: --unseen lists those that page a GitHub listing.

The files judged are the tracked *.sh, *.py and extensionless bash scripts outside tests: a file
named test-*, test_* or *_test.py, or under a tests/ or *-fixtures/ folder, is a test.
"""

import ast
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True   # no cache left in the hooks lib (#2600)
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "payload", "hooks", "lib"))
from shell_code_lines import heredoc_body_lines  # noqa: E402

READ =r"(?:api|search|(?:pr|issue|run|release|repo|workflow|cache|label|project|ruleset)\s+(?:list|view|checks|diff|download|status))"
GH_WORD = re.compile(r"(?<![\w./$-])gh\s+" + READ + r"\b")
# What may stand before a command: the start, an operator, a keyword, or VAR=value assignments. A
# value is read as quoted and bare pieces run together, so GH_TOKEN="$(gh auth token -u "$login")",
# whose quotes hold spaces, is one assignment.
CMD_LEAD = re.compile(r"(?:^|[;&|(`{!]|\$\(|\b(?:then|do|else|if|while|until|exec|time|command)\b)\s*"
                      r"(?:[A-Za-z_][A-Za-z_0-9]*=(?:\"[^\"]*\"|'[^']*'|[^\s\"'])*\s+)*$")
PAGE_STEP = re.compile(r"[?&]page=(?:\$|%|\{)|[\"']page[\"']\s*:")
LOOP_OPEN = re.compile(r"(?:^|[;&|(]\s*|\s)(?:for|while|until)\s")
DO_WORD = re.compile(r"(?:^|[;\s])do(?:\s|$)")
DONE_WORD = re.compile(r"(?:^|[;\s&|])done(?:\s|$|[;)|>&<])")
LEAVES = re.compile(r"(?:^|[;\s&|{])(?:break|return(?:\s+0)?)(?:\s*$|\s*[;}]|\s+#)")
# One item's own listing: a path naming one item before its last segment, or a filter to one commit.
ONE_ITEM = re.compile(r"/(?:issues|pulls|commits|runs|check-suites|check-runs|milestones|releases|gists|jobs)/[^/?\"' ]+/|[?&](?:head_sha|sha|commit_sha)=")
PY_READ_NOUNS = {"pr", "issue", "run", "release", "repo", "workflow", "cache", "label", "project", "ruleset"}
PY_READ_VERBS = {"list", "view", "checks", "diff", "download", "status"}


# The reads that do not go through the helper on purpose, each Dan's decision: (path, text of the
# exempt line, why). A hit is exempt only on a line of that file holding that text, so another read in
# the file is still judged, and --exemptions fails once the text is gone or is on no line the scan
# reports a read for, so an entry is never left exempting nothing. Adding one is Dan's call alone.
EXEMPT = [
    ("payload/hooks/ai-review-on-pr.sh", "gh pr view --json state,baseRefName",
     "one pr view per repository a push names, on the lessons review path the floor protects"
     " (Dan, 2026-12-10, #4841)"),
    ("payload/hooks/lib/merge-ahead.sh", 'gh api "repos/$repo/contents/.claude/merge-ahead.json"',
     "the merge line's switch, one read a merge, on the merge path the floor keeps room for"
     " (Dan, 2026-12-10, #4841)"),
    ("payload/hooks/lib/merge-ahead.sh", 'gh api "repos/$repo/git/matching-refs/heads/merge-line/?per_page=100"',
     "the merge line's sweep, run by a merge, on the merge path the floor keeps room for"
     " (Dan, 2026-12-10, #4841)"),
]


def exempt(path, line):
    return any(path == p and text in line for p, text, _ in EXEMPT)


def exemptions(root):
    """Prints each exemption; 1 when an entry exempts nothing: its text is no longer in its file, or
    is on no line the scan reports a read for."""
    rc = 0
    for path, text, why in EXEMPT:
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                there = text in f.read()
        except OSError:
            there = False
        stale = ""
        if not there:
            stale = "\tSTALE: that text is not in the file"
        elif not any(text in l for _, _, _, l in scan(root, [path], exempting=False)):
            stale = "\tSTALE: the scan reports no read on a line holding that text"
        print("%s\t%s\t%s%s" % (path, text, why, stale))
        rc = 1 if stale else rc
    return rc


def is_test(path):
    parts = path.split("/")
    name = parts[-1]
    if name.startswith(("test-", "test_")) or name.endswith("_test.py"):
        return True
    return any(p == "tests" or p.endswith("-fixtures") for p in parts[:-1])


def tracked(root):
    out = subprocess.run(["git", "-C", root, "ls-files"], capture_output=True, text=True, check=True)
    return [p for p in out.stdout.splitlines() if p]


def kind_of(root, path):
    if path.endswith(".py"):
        return "py"
    if path.endswith((".sh", ".bash")):
        return "sh"
    if "." in os.path.basename(path):
        return None
    try:
        with open(os.path.join(root, path), "rb") as f:
            first = f.readline(200)
    except OSError:
        return None
    return "sh" if first.startswith(b"#!") and (b"bash" in first or first.rstrip().endswith(b"/sh")) else None


def code_of(line):
    """The line without its comment or single quoted text, crudely: enough to find loop words and gh."""
    s = line.strip()
    if s.startswith("#"):
        return ""
    s = re.sub(r"'[^']*'", "''", s)
    return re.sub(r"\s#.*$", "", s)


def raw_reads(code):
    """Each gh read in command position on the line."""
    return [m for m in GH_WORD.finditer(code) if CMD_LEAD.search(code[:m.start()])]


def scan_shell(text):
    lines = text.splitlines()
    # A heredoc's body is text the file writes, a stand in's commands and not its own.
    bodies = heredoc_body_lines(text)
    codes = ["" if n in bodies else code_of(line) for n, line in enumerate(lines, 1)]
    steps_pages = any(PAGE_STEP.search(c) for c in codes)
    # Loops: each line's innermost loop, and whether that loop leaves at its first answer.
    stack, inner, loops = [], [], []
    for i, code in enumerate(codes):
        bare = re.sub(r'"[^"]*"', '""', code)
        if (LOOP_OPEN.search(" " + bare) and DO_WORD.search(bare)) or re.match(r"^do(\s|$)", bare):
            loops.append([i, None, False])
            stack.append(len(loops) - 1)
        inner.append(stack[-1] if stack else None)
        if stack and LEAVES.search(bare):
            loops[stack[-1]][2] = True
        for _ in DONE_WORD.findall(" " + bare):
            if stack:
                loops[stack.pop()][1] = i
    hits = []
    for i, code in enumerate(codes):
        for m in raw_reads(code):
            rest = code[m.start():]
            if "--paginate" in rest and not ONE_ITEM.search(rest):
                hits.append((i + 1, "paginate", lines[i].strip()))
            elif "--paginate" in rest:
                continue
            elif steps_pages:
                hits.append((i + 1, "page-loop", lines[i].strip()))
            elif inner[i] is not None and not loops[inner[i]][2]:
                hits.append((i + 1, "loop", lines[i].strip()))
            break
    return hits


def _py_read(node):
    """A list literal running gh with a read: ["gh", "api", ...], ["gh", "pr", "list", ...]."""
    if not isinstance(node, ast.List) or len(node.elts) < 2:
        return False
    words = [e.value if isinstance(e, ast.Constant) and isinstance(e.value, str) else None for e in node.elts[:3]]
    if words[0] != "gh":
        return False
    if words[1] in ("api", "search"):
        return True
    return words[1] in PY_READ_NOUNS and len(words) > 2 and words[2] in PY_READ_VERBS


def _leaves(loop):
    """Whether a loop's own body leaves at its first answer (break or return), nested loops and
    functions apart."""
    todo = list(loop.body)
    while todo:
        n = todo.pop()
        if isinstance(n, (ast.Break, ast.Return)):
            return True
        if isinstance(n, (ast.For, ast.AsyncFor, ast.While, ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
            continue
        todo.extend(ast.iter_child_nodes(n))
    return False


def scan_python(text):
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return []
    lines = text.splitlines()
    uses_helper = any(isinstance(n, (ast.Import, ast.ImportFrom)) and "gh_allowance" in ast.dump(n) for n in ast.walk(tree))
    steps_pages = bool(PAGE_STEP.search(text))
    hits, seen = [], set()

    def add(node, kind):
        if node.lineno not in seen:
            seen.add(node.lineno)
            hits.append((node.lineno, kind, lines[node.lineno - 1].strip()))

    # Only a "--paginate" built into a list of arguments is handed to gh; one compared or searched for
    # (a reader of command lines, this scan) is not.
    for n in ast.walk(tree):
        if isinstance(n, (ast.List, ast.Tuple)) and not uses_helper:
            for e in n.elts:
                if isinstance(e, ast.Constant) and e.value == "--paginate":
                    add(e, "paginate")

    def visit(node, loop):
        for field, value in ast.iter_fields(node):
            here = loop
            if isinstance(node, (ast.For, ast.AsyncFor, ast.While)) and field == "body":
                here = node
            elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
                here = None
            for child in value if isinstance(value, list) else [value]:
                if not isinstance(child, ast.AST):
                    continue
                if _py_read(child):
                    if steps_pages:
                        add(child, "page-loop")
                    elif here is not None and not _leaves(here):
                        add(child, "loop")
                visit(child, here)

    visit(tree, None)
    return sorted(hits)


def scan(root, paths=None, exempting=True):
    found = []
    for path in paths if paths is not None else tracked(root):
        if is_test(path):
            continue
        kind = kind_of(root, path)
        if kind is None:
            continue
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        hits = scan_shell(text) if kind == "sh" else scan_python(text)
        found += [(path, n, k, l) for n, k, l in hits if not (exempting and exempt(path, l))]
    return found


def unseen(root):
    """Tracked TypeScript and JavaScript outside tests that page a GitHub listing."""
    out = []
    for path in tracked(root):
        if is_test(path) or not path.endswith((".ts", ".js", ".mjs")):
            continue
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        if "per_page" in text or "--paginate" in text:
            out.append(path)
    return out


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print("usage: gh-bulk-scan.py <repository root> [--unseen | --exemptions | <path> ...]", file=sys.stderr)
        return 2
    root = argv[1]
    if argv[2:3] == ["--exemptions"]:
        return exemptions(root)
    if argv[2:3] == ["--unseen"]:
        for p in unseen(root):
            print(p)
        return 0
    found = scan(root, argv[2:] or None)
    for path, n, k, l in found:
        print("%s:%d: %s: %s" % (path, n, k, l[:200]))
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
