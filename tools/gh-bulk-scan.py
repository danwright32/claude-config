#!/usr/bin/env python3
"""gh-bulk-scan.py: find scripts that read GitHub in bulk without the allowance floor
(claude-config#4841). Run by tests/test-gh-allowance-scan.sh over the whole repository.

A bulk reader reads page after page through a listing that grows with the repository, or once per
item in a loop, and every one must call GitHub through payload/hooks/lib/gh-allowance.sh (gha_gh) or
its Python twin (gh_allowance.run), which stop it at the floor kept for merges. This prints one line
for each raw gh read that reads in bulk:

    <path>:<line>: <kind>: <the line>

  paginate   a raw `gh api --paginate` over a repository wide listing (shell, JavaScript), or a
             "--paginate" handed to gh by a Python file that does not use gh_allowance
  page-loop  a raw gh read in a file that steps a page= number through a GitHub listing
  loop       a raw gh read inside a loop that reads on through every item, a JavaScript method
             that calls back once per item (map, forEach) included: a loop that leaves at its first
             answer (break or return), as one trying each signed in account in turn does, reads
             once, not in bulk. In JavaScript a break with no label inside a switch ends only the
             switch, so is not a leaving; a return or a labeled break there is

and exits 1 when there is any, 0 when none, 2 when called wrongly.

A read is `gh api`, or a gh noun with list, view, checks, diff, download or status, or gh search; a
write (create, comment, edit, merge) is not judged. Paging one item's own listing (one pull
request's files, one issue's comments, the runs of one commit) is bounded by that item, so is not a
repository wide listing.

gh is gh by name, or through a variable whose name says gh as a word of its own: `"$gh"`,
`"${GH_BIN}"`, `"$(sync_gh)"` in shell, `[gh, "api"]` and `[self.gh, "pr", "list"]` in Python. In
JavaScript and TypeScript a read is a list holding gh anywhere, followed by the read's words, so
behind a program that runs it too (`['timeout', '20', 'gh', 'api']`, `[`GH_TOKEN=${t[0]}`, GH,
'api']`), or the words alone handed to gh: `gh(['pr', 'view'])`, `spawnSync(ghBin(), ['api', path])`,
`spawnSync(GH, ['api', path])`. gh there is 'gh' or a path ending in /gh, a name or property saying
gh (ghPath, GH_BIN, this.gh, o.ghPath), called or not, or a name the file binds to gh whatever it
is called (`const bin = process.env.X || 'gh'`, `function bin() { return 'gh' }`). The library's call
mode (`['bash', lib, 'call', 'api', ...]`) names no gh, so is not judged. Array.from's callback is a
loop, as map's is, a type argument (`Array.from<string, R>(...)`) or not.

WHAT IT CANNOT SEE, said here so its silence is not read as more than it is (L564, L400):
  - a loop that calls a function which runs gh: only the place gh itself is written is judged, so a
    wrapper called from a loop is caught only when its file steps a page number (page-loop);
  - gh run through a wrapper name or a variable that does not say gh and is not bound to it in the
    file (`_sq_gh`, `"$bin"`, `spawnSync(cmd, ['api'])`), or with its words built apart from it
    (`[self.gh] + args`, `run(['gh', ...args])`, `gh(words)`, `[...prefix, 'api']`), except that a
    Python file handing gh "--paginate" is caught wherever gh is run;
  - a loop that returns early on a failure: it reads as one that leaves at its first answer;
  - a JavaScript command written as one string, and a return inside a function nested in a loop,
    which reads as the loop's own, as does any labeled break, even one naming a label inside the
    loop.
What really ran is held against it in run-all-tests: tools/gh-call-check.py fails on a gh call a
suite made from a file --callers does not list with that call's word.

--unseen lists the TypeScript and JavaScript that page a GitHub listing with no read written out and
no use of the helper (mod-kit's ghallowance.ts or gh-allowance.sh's call mode).

--callers lists every file where gh is seen run at all, a write and a call through the helper's call
mode included, with the first word gh is given there, or * where the words are built apart from it.
In shell, gh handed to a program that runs its arguments (timeout, env, xargs and the like) or to a
function anywhere in the tree whose body hands on "$@" (a time limit wrapper) counts as run:

    <path><TAB><word> <word> ...

The files judged are the tracked *.sh, *.py, *.ts, *.tsx, *.js, *.mjs, *.cjs and extensionless bash
scripts outside tests: a file named test-*, test_*, *_test.py, *.test.* or *.spec.*, or under a
tests/ or *-fixtures/ folder, is a test.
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
# A name that says gh as a word of its own: gh, GH, GH_BIN, sync_gh. Any other variable followed by
# a word like api is some other program.
GH_NAME = r"(?:\w+_)?(?:gh|GH)(?:_\w+)?"
# gh run through a variable or a function that names it: "$gh", $GH, "${GH_BIN:-gh}", "$(sync_gh)".
GH_VAR = re.compile(r'(?<![\w./$-])"?\$(?:' + GH_NAME + r"|\{" + GH_NAME + r"(?::-[^}\s]*)?\}|\(" + GH_NAME + r'\))"?\s+' + READ + r"\b")
JS_FILES = (".ts", ".tsx", ".js", ".mjs", ".cjs")
# What may stand before a command: the start, an operator, a keyword, or VAR=value assignments. A
# value is read as quoted and bare pieces run together, so GH_TOKEN="$(gh auth token -u "$login")",
# whose quotes hold spaces, is one assignment.
CMD_LEAD = re.compile(r"(?:^|[;&|(`{!]|\$\(|\b(?:then|do|else|if|while|until|exec|time|command)\b)\s*"
                      r"(?:[A-Za-z_][A-Za-z_0-9]*=(?:\"[^\"]*\"|'[^']*'|[^\s\"'])*\s+)*$")
PAGE_STEP = re.compile(r"[?&]page=(?:\$|%|\{|[\"'`]\s*\+)|[\"']page[\"']\s*:")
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
    if name.startswith(("test-", "test_")) or name.endswith("_test.py") or ".test." in name or ".spec." in name:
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
    if path.endswith(JS_FILES):
        return "js"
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
    """Each gh read in command position on the line, gh by name or through a variable."""
    found = [m for p in (GH_WORD, GH_VAR) for m in p.finditer(code) if CMD_LEAD.search(code[:m.start()])]
    return sorted(found, key=lambda m: m.start())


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
    """A list literal running gh with a read: ["gh", "api", ...], ["gh", "pr", "list", ...], gh
    by name or through a variable that names it ([gh, "api", ...], [self.gh, "pr", "list"])."""
    if not isinstance(node, ast.List) or len(node.elts) < 2:
        return False
    words = [e.value if isinstance(e, ast.Constant) and isinstance(e.value, str) else None for e in node.elts[:3]]
    first = node.elts[0]
    named = first.id if isinstance(first, ast.Name) else first.attr if isinstance(first, ast.Attribute) else ""
    if words[0] != "gh" and not re.fullmatch(GH_NAME, named):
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


# gh as JavaScript writes it: the name itself, or one saying gh as a word (ghBin, runGh, sync_gh).
JS_GH = r"(?:gh|gh[A-Z_]\w*|\w+Gh|\w+_gh)"
_Q = r"""['"`]"""
# gh as a word: the name, or a path ending in it ('/opt/homebrew/bin/gh').
JS_GH_WORD = re.compile(_Q + r"(?:[^'\"`\s,\[\]]*/)?gh" + _Q)
# gh as a value handed on: a name saying gh (ghPath, runGh) or written in capitals (GH, GH_BIN), on
# its own or as a property (this.gh, o.ghPath), called or not (ghBin()).
_JS_GH_VALUE = r"(?:" + JS_GH + r"|GH|GH_\w+|\w+_GH)"
_JS_OWNER = r"(?:(?:this|[A-Za-z_$][\w$]*)\s*\??\.\s*)*"
# A const or let whose value is gh, or a function returning it, whatever the name says: the value
# is gh itself or the last fallback of a chain (process.env.READER_BIN || 'gh').
_JS_FALLBACK = r"(?:[\w$.\[\]'\"`]+\s*(?:\|\||\?\?)\s*)*" + _Q + r"(?:[^'\"`\s,\[\]]*/)?gh" + _Q
JS_GH_BOUND = re.compile(
    r"\b(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*(?::[^=\n]+)?=\s*(?:\(\s*\)\s*=>\s*)?" + _JS_FALLBACK + r"\s*(?:;|$)"
    r"|\bfunction\s+([A-Za-z_$][\w$]*)\s*\(\s*\)\s*\{\s*return\s+" + _JS_FALLBACK + r"\s*;?\s*\}", re.M)
# The helper reached from JavaScript or TypeScript: mod-kit's ghallowance.ts, or gh-allowance.sh run
# in its call mode.
JS_HELPER = re.compile(r"ghallowance|gh-allowance\.sh")
# A function named for gh, just before the bracket of its call: gh(, runGh(.
JS_GH_CALLED = re.compile(r"(?<![\w$])" + JS_GH + r"\s*$")
# A loop statement, or a call that runs its callback once per item. Array.from may carry a type
# argument (Array.from<string, R>(...)).
JS_LOOP = re.compile(r"\b(?:for|while)\b\s*(?:await\s*)?\(|\bdo\s*\{|\.(?:map|forEach|flatMap|filter|some|every|find|reduce)\s*\(|\bArray\.from\s*(?:<[^<>()]*(?:<[^<>()]*>[^<>()]*)*>\s*)?\(")
JS_LEAVES = re.compile(r"\b(?:break|return)\b")
JS_SWITCH = re.compile(r"\bswitch\s*\(")
# A break with no label: one ends at its line, since a label must stand on the break's own line.
JS_BARE_BREAK = re.compile(r"\bbreak\b(?![ \t]*[A-Za-z_$])")
_REGEX_LEAD = "(,=:[!&|?{};+-*%<>~^"


def js_views(text):
    """Two views of a JavaScript or TypeScript file, each as long as the file: `code` with its
    comments blanked, and `bare` with its strings blanked as well, so a bracket, a brace or a
    keyword in `bare` is the program's own. A ${...} in a template is code in both."""
    code, bare = list(text), list(text)
    n, i, depth, prev, tmpl, opened = len(text), 0, 0, "", False, []

    def blank(view, a, b):
        for k in range(a, min(b, n)):
            if view[k] != "\n":
                view[k] = " "

    while i < n:
        c = text[i]
        if tmpl:
            if c == "\\":
                blank(bare, i, i + 2)
                i += 2
            elif c == "`":
                tmpl, prev, i = False, "`", i + 1
            elif text.startswith("${", i):
                opened.append(depth)
                tmpl, prev, i = False, "{", i + 2
            else:
                blank(bare, i, i + 1)
                i += 1
            continue
        two = text[i:i + 2]
        if two == "//" or two == "/*":
            j = text.find("\n", i) if two == "//" else text.find("*/", i + 2)
            j = n if j < 0 else j + (0 if two == "//" else 2)
            blank(code, i, j)
            blank(bare, i, j)
            i = j
            continue
        if c in "'\"" or (c == "/" and (prev == "" or prev in _REGEX_LEAD)):
            j, in_class = i + 1, False
            while j < n and text[j] != "\n":
                if text[j] == "\\":
                    j += 2
                    continue
                if c == "/" and text[j] in "[]":
                    in_class = text[j] == "["
                elif text[j] == c and not in_class:
                    break
                j += 1
            blank(bare, i + 1, j)
            prev, i = c, j + 1
            continue
        if c == "`":
            tmpl, i = True, i + 1
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            if opened and opened[-1] == depth:
                opened.pop()
                tmpl, i = True, i + 1
                continue
            depth -= 1
        if not c.isspace():
            prev = c
        i += 1
    return "".join(code), "".join(bare)


def _js_close(bare, at):
    """The index of the bracket closing the one at `at`, or the end of the file."""
    pairs = {"(": ")", "[": "]", "{": "}"}
    opener, closer, depth = bare[at], pairs[bare[at]], 0
    for k in range(at, len(bare)):
        if bare[k] == opener:
            depth += 1
        elif bare[k] == closer:
            depth -= 1
            if depth == 0:
                return k
    return len(bare) - 1


def _js_loops(bare):
    """Each loop as [start, end, leaves]: a for, while or do with its body, and the call of a
    method that runs its callback once per item. Only a loop statement can leave at its first
    answer; a callback's return ends one turn, and a break with no label inside a switch ends only
    the switch."""
    switches = []
    for m in JS_SWITCH.finditer(bare):
        k = _js_close(bare, m.end() - 1) + 1
        while k < len(bare) and bare[k].isspace():
            k += 1
        if k < len(bare) and bare[k] == "{":
            switches.append((k, _js_close(bare, k)))
    loops = []
    for m in JS_LOOP.finditer(bare):
        last = m.end() - 1
        if m.group(0).startswith((".", "Array")):
            loops.append([m.start(), _js_close(bare, last), None])
            continue
        end = _js_close(bare, last)
        if bare[last] == "(":
            k = end + 1
            while k < len(bare) and bare[k].isspace():
                k += 1
            if k < len(bare) and bare[k] == "{":
                end = _js_close(bare, k)
            else:
                # A body of one statement: to its semicolon, or the end of its line.
                nest = 0
                while k < len(bare):
                    ch = bare[k]
                    nest += ch in "([{"
                    nest -= ch in ")]}"
                    if nest < 0 or (nest == 0 and ch in ";\n" and bare[end + 1:k].strip()):
                        break
                    k += 1
                end = k
        loops.append([m.start(), end, False])
    for loop in loops:
        if loop[2] is None:
            loop[2] = False
            continue
        own = list(bare[loop[0]:loop[1] + 1])
        for other in loops:
            if loop[0] < other[0] and other[1] <= loop[1]:
                for k in range(other[0] - loop[0], other[1] - loop[0] + 1):
                    own[k] = " "
        for a, b in switches:
            if loop[0] < a and b <= loop[1]:
                body = "".join(own[a - loop[0]:b - loop[0] + 1])
                for m in JS_BARE_BREAK.finditer(body):
                    for k in range(a - loop[0] + m.start(), a - loop[0] + m.end()):
                        own[k] = " "
        loop[2] = bool(JS_LEAVES.search("".join(own)))
    return loops


def _js_gh_value(code):
    """gh as a value in this file: a name or property saying gh, or a name the file binds to gh,
    called or not."""
    bound = sorted({a or b for a, b in JS_GH_BOUND.findall(code)})
    names = "|".join([_JS_GH_VALUE] + [re.escape(n) for n in bound])
    return re.compile(_JS_OWNER + r"(?:" + names + r")(?:\s*\(\s*\))?")


def _js_is_gh(item, value):
    """Whether an expression is gh: the word, a value naming it, or a fallback chain ending in one."""
    parts = [p.strip() for p in re.split(r"\|\||\?\?", item.strip())]
    return any(JS_GH_WORD.fullmatch(p) or value.fullmatch(p) for p in parts if p)


def _js_items(code, bare, a, b):
    """The top level items of the list or arguments between indexes a and b, stripped."""
    items, depth, start = [], 0, a
    for k in range(a, b):
        ch = bare[k]
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == "," and depth == 0:
            items.append(code[start:k].strip())
            start = k + 1
    items.append(code[start:b].strip())
    return [i for i in items if i]


def _js_word(item):
    m = re.fullmatch(_Q + r"([A-Za-z][\w-]*)" + _Q, item)
    return m.group(1) if m else None


def _js_program(code, bare, at, value):
    """What a list at `at` is handed to: "gh" when it is the words of a call whose program is gh
    (spawnSync(GH, [...]), execFile('gh', [...]), gh([...])), else None."""
    k = at - 1
    while k >= 0 and bare[k].isspace():
        k -= 1
    if k >= 0 and bare[k] == "(":
        return "gh" if JS_GH_CALLED.search(code[max(0, k - 80):k]) else None
    if k < 0 or bare[k] != ",":
        return None
    j, depth = k - 1, 0
    while j >= 0:
        ch = bare[j]
        if ch in ")]}":
            depth += 1
        elif ch in "([{":
            if depth == 0:
                break
            depth -= 1
        elif ch == "," and depth == 0:
            return None
        j -= 1
    return "gh" if j >= 0 and bare[j] == "(" and _js_is_gh(code[j + 1:k], value) else None


def _js_read_words(words):
    if not words or words[0] is None:
        return False
    return words[0] in ("api", "search") or (words[0] in PY_READ_NOUNS and len(words) > 1 and words[1] in PY_READ_VERBS)


def js_sites(code, bare):
    """Each place gh is run with its words in a list: (index of the list's opening bracket, index of
    its closing one, the words after gh, each None where it is not written out). gh stands anywhere
    in the list, behind a program that runs it too (['timeout', '20', 'gh', 'api']), or the list is
    the words a call hands gh (spawnSync(GH, ['api']), gh(['pr', 'view'])). The helper's call mode
    (['bash', lib, 'call', 'api']) names no gh."""
    if not re.search(r"gh|GH", code):
        return []
    value = _js_gh_value(code)
    sites = []
    for m in re.finditer(r"\[", bare):
        at = m.start()
        end = _js_close(bare, at)
        items = _js_items(code, bare, at + 1, end)
        starts = [k + 1 for k, item in enumerate(items) if _js_is_gh(item, value)]
        if _js_program(code, bare, at, value):
            starts.insert(0, 0)
        for k in starts:
            if k < len(items):
                sites.append((at, end, [_js_word(i) for i in items[k:k + 2]]))
                break
    return sites


def js_reads(code, bare):
    """Each gh read written out: (index of its list's opening bracket, index of the closing one)."""
    return sorted({(at, end) for at, end, words in js_sites(code, bare) if _js_read_words(words)})


def js_runs(code, bare):
    """The gh words of every place gh is run, a read or not: the first word after gh, or "*" where
    the words are built apart from it (spawnSync(ghBin(), words), [GH, ...args])."""
    runs = {(words[0] or "*") for _, _, words in js_sites(code, bare)}
    if re.search(r"gh|GH", code):
        value = _js_gh_value(code)
        for m in re.finditer(r"\(", bare):
            end = _js_close(bare, m.start())
            items = _js_items(code, bare, m.start() + 1, end)
            if len(items) > 1 and _js_is_gh(items[0], value) and not items[1].startswith("["):
                runs.add("*")
    return runs


def scan_js(text):
    code, bare = js_views(text)
    lines = text.splitlines()
    steps_pages = bool(PAGE_STEP.search(code))
    loops = _js_loops(bare)
    hits, seen = [], set()
    for at, end in js_reads(code, bare):
        words = code[at:end + 1]
        within = [l for l in loops if l[0] <= at <= l[1]]
        inner = max(within, key=lambda l: l[0]) if within else None
        if "--paginate" in words:
            kind = None if ONE_ITEM.search(words) else "paginate"
        elif steps_pages:
            kind = "page-loop"
        else:
            kind = "loop" if inner is not None and not inner[2] else None
        n = text.count("\n", 0, at) + 1
        if kind and n not in seen:
            seen.add(n)
            hits.append((n, kind, lines[n - 1].strip()))
    return hits


SCANNERS = {"sh": scan_shell, "py": scan_python, "js": scan_js}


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
        found += [(path, n, k, l) for n, k, l in SCANNERS[kind](text) if not (exempting and exempt(path, l))]
    return found


def unseen(root):
    """Tracked TypeScript and JavaScript outside tests that page a GitHub listing with no gh read
    written out in the file and no use of the helper: the read is made where the scan does not
    follow. A file through the helper reads at the floor, so is not unseen."""
    out = []
    for path in tracked(root):
        if is_test(path) or not path.endswith(JS_FILES):
            continue
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        if "per_page" not in text and "--paginate" not in text:
            continue
        code, bare = js_views(text)
        if not js_reads(code, bare) and not JS_HELPER.search(code):
            out.append(path)
    return out


# gh run in command position by name or through a variable naming it, with or without words after
# it, or gha_gh, or the helper run in its call mode.
SH_RUN = re.compile(r'(?<![\w./$-])(?:gh|gha_gh|"?\$(?:' + GH_NAME + r"|\{" + GH_NAME + r"(?::-[^}\s]*)?\}|\(" + GH_NAME + r'\))"?)(?=\s|$|[;&|)])(\s+\S+)?')
SH_HELPER_CALL = re.compile(r"gh-allowance\.sh[\"']?\s+call(\s+\S+)?")


def _first_word(token):
    """The gh word a token is: a plain word, or "*" where it is a variable, a quote or a flag."""
    token = (token or "").strip()
    return token if re.fullmatch(r"[a-z][\w-]*", token) else "*"


# Programs that run the command they are handed as their arguments.
SH_RUNNERS = ("timeout", "gtimeout", "env", "nice", "nohup", "xargs", "sudo", "caffeinate", "stdbuf")
SH_FUNC_OPEN = re.compile(r"^\s*(?:function\s+)?([A-Za-z_][\w-]*)\s*\(\)\s*\{?\s*(?:#.*)?$")


def sh_arg_runners(text):
    """The shell functions a file defines whose body hands on its arguments ("$@"), so may run gh
    passed to them, as a timeout wrapper does. A body is read from its opening line to the next
    line holding only a closing brace, which is how this repository writes them."""
    names, name = set(), None
    for line in text.splitlines():
        m = SH_FUNC_OPEN.match(line)
        if m:
            name = m.group(1)
        elif name and line.strip() == "}":
            name = None
        elif name and ('"$@"' in line or '"${@' in line):
            names.add(name)
    return names


def _runner_lead(runners):
    names = "|".join(re.escape(r) for r in sorted(set(SH_RUNNERS) | set(runners)))
    return re.compile(r"(?:^|[;&|(`{!]|\$\(|\b(?:then|do|else|if|while|until|exec|time|command)\b)\s*"
                      r"(?:[A-Za-z_][A-Za-z_0-9]*=(?:\"[^\"]*\"|'[^']*'|[^\s\"'])*\s+)*"
                      r"(?:" + names + r")\s(?:\"[^\"]*\"|[^\";&|()`<>])*$")


def sh_runs(text, runners=()):
    """The gh words a shell file runs: gh in command position, or handed to a program or a
    function (runners, from sh_arg_runners over the tree) that runs its arguments."""
    bodies = heredoc_body_lines(text)
    lead = _runner_lead(runners)
    runs = set()
    for n, line in enumerate(text.splitlines(), 1):
        code = "" if n in bodies else code_of(line)
        for m in SH_RUN.finditer(code):
            if CMD_LEAD.search(code[:m.start()]) or lead.search(code[:m.start()]):
                runs.add(_first_word(m.group(1)))
        for m in SH_HELPER_CALL.finditer(code):
            runs.add(_first_word(m.group(1)))
    return runs


def _py_is_gh(value):
    return isinstance(value, ast.Constant) and isinstance(value.value, str) and (value.value == "gh" or value.value.endswith("/gh"))


def _py_gh_names(tree):
    """Names that hold gh in a file: one assigned an expression with gh in it (a setting that falls
    back to gh), or a parameter whose default is gh."""
    names = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Assign) and any(_py_is_gh(v) for v in ast.walk(node.value)):
            names |= {t.id for t in node.targets if isinstance(t, ast.Name)}
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            a = node.args
            pos = a.posonlyargs + a.args
            for arg, default in zip(pos[len(pos) - len(a.defaults):], a.defaults):
                if _py_is_gh(default):
                    names.add(arg.arg)
            for arg, default in zip(a.kwonlyargs, a.kw_defaults):
                if default is not None and _py_is_gh(default):
                    names.add(arg.arg)
    return names


def py_runs(text):
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return set()
    held = _py_gh_names(tree)
    runs = set()
    for node in ast.walk(tree):
        # The helper's run is handed gh's words apart from gh.
        if (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "run"
                and isinstance(node.func.value, ast.Name) and node.func.value.id == "gh_allowance"):
            runs.add("*")
            continue
        if not isinstance(node, ast.List) or not node.elts:
            continue
        first = node.elts[0]
        named = first.id if isinstance(first, ast.Name) else first.attr if isinstance(first, ast.Attribute) else ""
        word = first.value if isinstance(first, ast.Constant) and isinstance(first.value, str) else None
        if word == "gh" or (word or "").endswith("/gh") or (named and (re.fullmatch(GH_NAME, named) or named in held)):
            nxt = node.elts[1] if len(node.elts) > 1 else None
            said = nxt.value if isinstance(nxt, ast.Constant) and isinstance(nxt.value, str) else None
            runs.add(_first_word(said))
    return runs


def callers(root):
    """{path: the gh words it is seen to run} for every tracked file outside tests where the scan
    sees gh run at all, a write or a call through the helper's call mode included."""
    texts = {}
    for path in tracked(root):
        if is_test(path):
            continue
        kind = kind_of(root, path)
        if kind is None:
            continue
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                texts[path] = (kind, f.read())
        except OSError:
            continue
    runners = set()
    for kind, text in texts.values():
        if kind == "sh":
            runners |= sh_arg_runners(text)
    found = {}
    for path, (kind, text) in texts.items():
        runs = sh_runs(text, runners) if kind == "sh" else py_runs(text) if kind == "py" else js_runs(*js_views(text))
        if runs:
            found[path] = runs
    return found


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print("usage: gh-bulk-scan.py <repository root> [--unseen | --exemptions | --callers | <path> ...]", file=sys.stderr)
        return 2
    root = argv[1]
    if argv[2:3] == ["--exemptions"]:
        return exemptions(root)
    if argv[2:3] == ["--callers"]:
        for path, words in sorted(callers(root).items()):
            print("%s\t%s" % (path, " ".join(sorted(words))))
        return 0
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
