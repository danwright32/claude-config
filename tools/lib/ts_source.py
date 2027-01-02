#!/usr/bin/env python3
"""TypeScript and TSX source read the way the mod scans need it: which characters are code, which
are a string, a regex literal, JSX text or a comment. One reader for every scan that has to tell a
comment from code (tools/check-mod-shared-parts.sh, tools/check-mod-dependencies.sh,
tools/check-mod-noun-waits.sh, tools/check-mod-tiers.sh and the contract check in tests/test-mods-fixtures.sh), rather than a stripper
per script that each misreads something of its own (L613). The one it replaces took a regex literal holding // or /* for a comment, and JSX
text's // or apostrophe for a comment or a quote (#735); the shared parts scan dropped any line
that merely started like a comment (#732).

Not a parser: it follows strings, template literals (with their ${} code), regex literals, JSX
elements, their text and attributes, and comments, which is all a comment stripper and a bracket
matcher need. Where a slash or a < could start either, it decides by what came before it, as the
language does: after an expression (a name, a number, a closing bracket) it is division or less
than, anywhere else a regex literal or a JSX element. A TSX generic arrow (<T,>, <T extends U>) is
not an element. Known to misread: a type position generic call signature in a .tsx file written as
<T>(...), which no mod writes; and, in a named hook's arrow body, a statement that goes on past a
line break only because the next line starts with ( [ or a template literal, or because the line
ends in a comparison's > (taken for a generic's close), is read as ending at the break.

As a command:
  ts_source.py strip-hooks <mods dir> <out dir>
      Copies every mod's hooks/ source into <out dir>/<mod>/hooks/ with its comments blanked, line
      for line, so a grep over the copy names the same file and line. Exit 1 when a file cannot be
      read, naming it.
  ts_source.py unscreened <hooks dir>
      Prints, one per line, each tool.call hook in that folder that answers the call with a result
      and never asks $.modkit.screen itself, as <file>:<line>; a hook whose body is a named function
      that cannot be found is printed as ?<file>:<line>.
  ts_source.py kit-test-takers <mod dir>
      Prints, one per line as <file>:<line>, each import under the mod that takes `test` from
      'claude-code/testing' itself rather than from mod-kit's tests/hang-ceiling.ts (#1577). Exit 1
      when a file cannot be read, naming it.
  ts_source.py real-waits <mod dir>
      Prints, one per line as <file>:<line><TAB><what>, each wait on real time in the mod's tests: a
      setTimeout or setInterval whose delay is not a number at or under REAL_WAIT_FLOOR_MS, Bun.sleep,
      Atomics.wait, or timers taken from timers/promises (#1789). Exit 1 when a file cannot be read.
  ts_source.py unanswered-readers <mod dir>
      Prints, one per line as <file>:<line><TAB><what>, each pattern or search text in the mod's
      hooks that picks out the words Claude Code fails a call to another mod's noun in when no
      answer came (#3673). Exit 1 when a file cannot be read.
  ts_source.py guard-catches <mod dir> [mod-kit's hooks/hold.ts]
      Prints, one per line as <file>:<line><TAB><why>, each tool.call or tool.check hook of the mod
      that does not end in a catch built by mod-kit's hooks/hold.ts (#3655), and each tool.run hook
      not in the one form that only watches the call and ends in watchesOnly (#6015), then always a last line
      `read<TAB>cutCall=N cutCheck=N cutOwn=N watchesOnly=N none-of-them=N`, the tool hooks it read by
      the catch each ends in. Given mod-kit's hold.ts, the copy a catch imports from must match it
      byte for byte. Exit 1 when any hook is named. tools/check-mod-guard-catch.sh is its caller.
      A hook before a tool call (classic.PreToolUse), at a submitted message, a turn's end, a
      subagent's end, a permission prompt or a refused permission whose own lines can refuse is
      named the same way when it ends in neither a catch through
      neverThrows nor the declared pass of mod-kit's hooks/cutpass.ts. One the owed list
      (CATCH_OWED, which holds no entry) would excuse is printed as
      `owed<TAB><event><TAB><issue>`, a fault of that list as `list<TAB><why>`, and before the
      last line always `other<TAB>own=N pass=N owed=N none=N`, those hooks by what each ends in.
  ts_source.py owed-list
      Prints CATCH_OWED whole, one entry per line as <mod><TAB><event><TAB><issue>, whichever mods
      exist, then always a last line `entries<TAB>N`, how many it printed.
  ts_source.py uncounted-patterns <mod dir>
      Prints, one per line as <file>:<line><TAB><what>, each pattern run without counted() in a
      file of the mod that imports it (#3924), then always a last line `counted<TAB><files>`, the
      files under the rule. Exit 1 when a file cannot be read.
"""
import os
import re
import sys

CODE, STRING, COMMENT, REGEX, TEXT = 0, 1, 2, 3, 4

# After these words an expression starts, so a slash there opens a regex literal and a < an element.
EXPRESSION_KEYWORDS = {"return", "typeof", "instanceof", "in", "of", "new", "delete", "void", "throw", "case", "do", "else", "yield", "await"}
IDENT = re.compile(r"[A-Za-z_$][\w$]*")
NUMBER = re.compile(r"\d[\w.]*")
TAG = re.compile(r"[A-Za-z_$][\w$.:-]*")
SOURCE = (".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts")


def is_jsx(path):
    return path.endswith((".tsx", ".jsx"))


class Scan:
    def __init__(self, text, jsx):
        self.t = text
        self.n = len(text)
        self.jsx = jsx
        self.kind = bytearray(self.n)

    def mark(self, a, b, k):
        b = min(b, self.n)
        if b > a:
            self.kind[a:b] = bytes([k]) * (b - a)

    def comment_at(self, i):
        """The end of a comment starting at i, or None when none starts there."""
        if self.t.startswith("//", i):
            j = self.t.find("\n", i)
            j = self.n if j < 0 else j
        elif self.t.startswith("/*", i):
            j = self.t.find("*/", i + 2)
            j = self.n if j < 0 else j + 2
        else:
            return None
        self.mark(i, j, COMMENT)
        return j

    def code(self, i, close=False):
        """Code from i: to the end, or with close, past the } that closes the ${ or { it began in."""
        t, n = self.t, self.n
        expr = True
        depth = 0
        while i < n:
            c = t[i]
            if c.isspace():
                i += 1
                continue
            j = self.comment_at(i)
            if j is not None:
                i = j
                continue
            if c in "'\"":
                i = self.string(i)
                expr = False
            elif c == "`":
                i = self.template(i)
                expr = False
            elif c == "/" and expr:
                i = self.regex(i)
                expr = False
            elif c == "<" and self.jsx and expr and self.opens_element(i):
                i = self.element(i)
                expr = False
            elif c in "{([":
                depth += c == "{"
                i += 1
                expr = True
            elif c == "}":
                if depth == 0 and close:
                    return i + 1
                depth = max(0, depth - 1)
                i += 1
                expr = True
            elif c in ")]":
                i += 1
                expr = False
            elif IDENT.match(t, i):
                m = IDENT.match(t, i)
                i = m.end()
                expr = m.group() in EXPRESSION_KEYWORDS
            elif NUMBER.match(t, i):
                i = NUMBER.match(t, i).end()
                expr = False
            elif t.startswith("++", i) or t.startswith("--", i):
                i += 2
                expr = False
            else:
                i += 1
                expr = True
        return i

    def string(self, i):
        t, n, q = self.t, self.n, self.t[i]
        j = i + 1
        while j < n and t[j] != q and t[j] != "\n":
            j += 2 if t[j] == "\\" else 1
        j = min(j + 1, n) if j < n and t[j] == q else j
        self.mark(i, j, STRING)
        return j

    def template(self, i):
        t, n = self.t, self.n
        start, j = i, i + 1
        while j < n:
            if t[j] == "\\":
                j += 2
            elif t[j] == "`":
                self.mark(start, j + 1, STRING)
                return j + 1
            elif t.startswith("${", j):
                self.mark(start, j + 2, STRING)
                j = self.code(j + 2, close=True)
                # The } that closes the ${ is the template's, as its ${ is, so brackets stay paired.
                start = j - 1
            else:
                j += 1
        self.mark(start, n, STRING)
        return n

    def regex(self, i):
        t, n = self.t, self.n
        j, in_class = i + 1, False
        while j < n and t[j] != "\n":
            c = t[j]
            if c == "\\":
                j += 2
                continue
            if in_class:
                in_class = c != "]"
            elif c == "[":
                in_class = True
            elif c == "/":
                j += 1
                while j < n and t[j].isalpha():
                    j += 1
                self.mark(i, j, REGEX)
                return j
            j += 1
        # No closing slash on its line: the division the heuristic misread, so it is code.
        return i + 1

    def opens_element(self, i):
        t = self.t
        if t.startswith("<>", i):
            return True
        m = TAG.match(t, i + 1)
        if not m:
            return False
        rest = t[m.end():].lstrip(" \t")
        # <T,> and <T extends U> open a generic arrow function in a .tsx file, never an element.
        return not (rest.startswith(",") or re.match(r"extends\b", rest))

    def element(self, i):
        """A JSX element from its <, to past its closing tag or its />."""
        t, n = self.t, self.n
        i += 1
        if i < n and t[i] == ">":
            i += 1
        else:
            i = TAG.match(t, i).end()
            while i < n:
                c = t[i]
                if c.isspace():
                    i += 1
                    continue
                if t.startswith("/>", i):
                    return i + 2
                if c == ">":
                    i += 1
                    break
                j = self.comment_at(i)
                if j is not None:
                    i = j
                elif c == "{":
                    i = self.code(i + 1, close=True)
                elif c in "'\"":
                    # An attribute's string may run over lines and has no escapes.
                    k = t.find(c, i + 1)
                    k = n if k < 0 else k + 1
                    self.mark(i, k, STRING)
                    i = k
                else:
                    i += 1
            else:
                return i
        while i < n:
            if t.startswith("</", i):
                k = t.find(">", i)
                return n if k < 0 else k + 1
            c = t[i]
            if c == "<":
                i = self.element(i)
            elif c == "{":
                i = self.code(i + 1, close=True)
            else:
                self.kind[i] = TEXT
                i += 1
        return i


def kinds(text, jsx=False):
    """For each character of text, what it is: CODE, STRING, COMMENT, REGEX or TEXT (JSX text)."""
    s = Scan(text, jsx)
    s.code(0)
    return s.kind


def strip_comments(text, jsx=False):
    """text with every comment blanked to spaces, its line breaks kept, so a line keeps its number."""
    k = kinds(text, jsx)
    return "".join(" " if k[i] == COMMENT and c != "\n" else c for i, c in enumerate(text))


def code_only(text, jsx=False):
    """text with everything but code blanked: strings, regex literals, JSX text and comments."""
    k = kinds(text, jsx)
    return "".join(c if k[i] == CODE or c == "\n" else " " for i, c in enumerate(text))


def closing(code, i):
    """In code (as code_only gives it), the index past the bracket that closes the one at i, or None."""
    pairs = {"(": ")", "[": "]", "{": "}"}
    stack = []
    for j in range(i, len(code)):
        c = code[j]
        if c in pairs:
            stack.append(pairs[c])
        elif c in ")]}":
            if not stack or stack.pop() != c:
                return None
            if not stack:
                return j + 1
    return None


def block_after(text, pattern):
    """The body of the brace block that the first match of pattern opens (the match ending at its {),
    to its own closing brace, comments blanked; None when there is no match or the block never closes."""
    clean = strip_comments(text)
    code = code_only(text)
    # Matched against the text with comments blanked and strings kept, since a key is a string; its
    # { must be code, and the block is closed by brackets in code alone.
    m = re.search(pattern, clean)
    if not m or not code[: m.end()].endswith("{"):
        return None
    end = closing(code, m.end() - 1)
    return None if end is None else clean[m.end() : end - 1]


def top_members(body):
    """The members standing at the top level of a type's body (comments already blanked), name to its
    type text with spacing collapsed; a member of a nested object type is never among them."""
    code = code_only(body)
    parts, depth, start = [], 0, 0
    for j, c in enumerate(code):
        # A generic's < > count as brackets, so its comma (Record<string, unknown>) never splits a
        # member; the > of an arrow (=>) is no bracket.
        if c in "{[(<":
            depth += 1
        elif c in "}])" or (c == ">" and code[j - 1 : j] != "="):
            depth -= 1
        elif depth == 0 and c in ";,\n":
            # Members may be separated by ; , or a line break, as TypeScript allows (lessons review of #737).
            parts.append(body[start:j])
            start = j + 1
    parts.append(body[start:])
    members, last = {}, None
    for p in parts:
        s = " ".join(p.split())
        if not s:
            continue
        if last is not None and s[0] in "|&":
            members[last] = f"{members[last]} {s}"
            continue
        m = re.match(r"(?:readonly\s+)?([A-Za-z_$][\w$]*|'[^']*'|\"[^\"]*\")\??\s*:\s*(.*)$", s)
        if m:
            last = m.group(1).strip("'\"")
            members[last] = m.group(2)
    return members


def _sources(folder):
    for base, dirs, files in os.walk(folder):
        dirs.sort()
        for name in sorted(files):
            if name.endswith(SOURCE):
                yield os.path.join(base, name)


# Not a mod's own code: its tests (which stand in for other mods), its own contract, and what Claude
# Code generates into its folder.
NOT_MOD_CODE = {"tests", "types", ".claude-plugin", "node_modules"}


def mod_code(folder, onerror=None):
    """Each source file that is a mod's own code, wherever its hooks module imports it from: every
    source file under the mod's folder less NOT_MOD_CODE's folders, its test files and any .d.ts.
    A folder that cannot be listed is handed to onerror as the OSError, as os.walk does; a caller for
    whom an unread file is not an absent one passes it (the tier check, #3298)."""
    for base, dirs, files in os.walk(folder, onerror=onerror):
        dirs[:] = sorted(d for d in dirs if d not in NOT_MOD_CODE)
        for name in sorted(files):
            if name.endswith(SOURCE) and ".test." not in name and not name.endswith(".d.ts"):
                yield os.path.join(base, name)


# A hook registration, however its on( is reached: on('tool.call', ...) and reg.on('tool.call', ...)
# alike. One matcher for every reader of hooks, so no two of them disagree about what a hook is
# (the lessons review of #3298: the tier check read a member call as no hook, and the screen scan
# read it as one).
ON_CALL = re.compile(r"\bon\s*\(")
EVENT_NAME = re.compile(r"\s*(['\"`])([A-Za-z][\w.*]*)\1")


def on_calls(text, code, raw_kinds):
    """Each on( call that is code, never part of a comment, a string or a longer name: (its match in
    the code view, the event it names), the event None where it is not a plain string."""
    for m in ON_CALL.finditer(code):
        if raw_kinds[m.start()] != CODE:
            continue
        # The event name is a string, so it is read from the text, not the code view that blanks it.
        name = EVENT_NAME.match(text, m.end())
        yield m, name.group(2) if name else None


def hook_events(text, jsx=False):
    """Every hook a module registers, in the order written: (line, event), the event None where the
    on( call names it some other way than a plain string, which no reader here can follow."""
    code = code_only(text, jsx)
    return [(code.count("\n", 0, m.start()) + 1, event) for m, event in on_calls(text, code, kinds(text, jsx))]


def tool_call_hooks(text, jsx=False):
    """Each tool.call hook a module registers: (line, the hook's code as code_only gives it), its body
    read where a named function is defined; None for the code where that definition is not found."""
    code = code_only(text, jsx)
    raw_kinds = kinds(text, jsx)
    hooks = []
    for m, event in on_calls(text, code, raw_kinds):
        if event != "tool.call":
            continue
        open_at = m.end() - 1
        end = closing(code, open_at)
        line = code.count("\n", 0, m.start()) + 1
        if end is None:
            hooks.append((line, None))
            continue
        span = code[open_at:end]
        handler = re.search(r",\s*([A-Za-z_$][\w$]*)\s*\)$", span)
        if "=>" in span or re.search(r"\bfunction\b", span) or not handler:
            hooks.append((line, span))
            continue
        hooks.append((line, function_code(code, handler.group(1), raw_kinds)))
    return hooks


# What a string, a regex literal or JSX text is, blanked in the code view: an operand.
OPERANDS = (STRING, REGEX, TEXT)


def function_code(code, name, kind):
    """The code of the function named name, from its definition to the end of its body, or None.

    Public: every mod scan that needs "the code of the function named X" calls this (or
    function_span), so the signature is a stated interface (#756). code is code_only() of a source
    text and kind is kinds() of the same text, which tells a blanked string from a space. A
    function is a declaration (`function name(...) { ... }`) or a `const`, `let` or `var` given an
    arrow or a function expression; the first definition in code wins."""
    span = function_span(code, name, kind)
    return None if span is None else code[span[0] : span[1]]


def function_span(code, name, kind):
    """Where the function named name lies in code: (start, end), start at its `const`, `let`, `var`
    or `function` keyword and end just past its body, or None when it is not defined there or its
    brackets never close. Arguments as function_code's."""
    m = re.search(r"\b(?:const|let|var)\s+" + re.escape(name) + r"\b[^=]*=(?!=)|\bfunction\s+" + re.escape(name) + r"\b", code)
    if not m:
        return None
    i, n = m.end(), len(code)
    arrow = False
    # A function declaration, or (found below) a function expression assigned to the name.
    declared = code[m.start() :].startswith("function")
    # Within a return type: the angle brackets open (Promise<{ ... }>), and whether the last thing
    # read was the : or | & that a type literal follows. A brace there is the signature, never the
    # body (lessons review of #737).
    angles, after_type_mark = 0, False
    while i < n:
        c = code[i]
        if code.startswith("=>", i):
            arrow = True
            angles, after_type_mark = 0, False
            i += 2
            continue
        if arrow and c != "{" and (not c.isspace() or kind[i] in OPERANDS):
            # An expression body, read whole to the end of its statement, a bracketed one included
            # however it ends, the file's end among them (#739); a string is one too.
            end = statement_end(code, i, kind)
            return None if end is None else (m.start(), end)
        if c == "<":
            angles += 1
        elif c == ">":
            angles = max(0, angles - 1)
        if c in "([":
            end = closing(code, i)
            if end is None:
                return None
            i = end
            after_type_mark = False
            continue
        if c == "{":
            end = closing(code, i)
            if end is None:
                return None
            is_type = angles > 0 or after_type_mark
            # The body: after the arrow, or a function declaration's once its signature is read.
            if not is_type and (arrow or declared):
                return (m.start(), end)
            i = end
            after_type_mark = False
            continue
        if not c.isspace():
            after_type_mark = c in ":|&"
        if not declared and re.match(r"function\b", code[i : i + 9]) and not re.match(r"[\w$]", code[i - 1 : i]):
            declared = True
        i += 1
    return None


def statement_end(code, i, kind):
    """In code, where the expression starting at i ends: at a ; outside its brackets, at a line break
    there unless the statement goes on past it, at a bracket closing one it stands inside, or at the
    end of the file. Each bracket in it is read whole, so a call spread over lines is one expression;
    None when one never closes."""
    n = len(code)
    while i < n:
        c = code[i]
        if c in "([{":
            i = closing(code, i)
            if i is None:
                return None
            continue
        if c in ";)]}" or (c == "\n" and not _goes_on(code, i, kind)):
            return i
        i += 1
    return n


# A line ending in one of these goes on into the next (=> included, never a generic's closing >, the
# ++ or -- that ends what it follows, or TypeScript's non-null !) ...
GOES_ON_AFTER = set("=+-*/%&|^<?:,.")
# ... and so does one followed by a line starting with one of these (a ternary, ?? or ||, a .then).
GOES_ON_BEFORE = set("=+-*/%&|^<>?:,.")


def _goes_on(code, j, kind):
    """Whether the statement holding the line break at j goes on past it, as the language reads it:
    by the last code before the break and the first after it, a comment between them passed over and
    a string or regex literal at either end taken as the operand it is."""
    skip = lambda k: code[k].isspace() and kind[k] not in OPERANDS
    a = j - 1
    while a >= 0 and skip(a):
        a -= 1
    if a >= 0 and kind[a] == CODE:
        last = code[a]
        if last == ">" and code[a - 1 : a] == "=":
            return True
        if last in GOES_ON_AFTER and not (last in "+-" and code[a - 1 : a] == last):
            return True
    b = j + 1
    while b < len(code) and skip(b):
        b += 1
    return b < len(code) and kind[b] == CODE and code[b] in GOES_ON_BEFORE


ANSWERS = re.compile(r"\{\s*result\s*:|^\s*result\s*:", re.M)


def unscreened(folder):
    out = []
    for path in _sources(folder):
        if path.endswith(".d.ts") or ".test." in os.path.basename(path):
            continue
        with open(path, errors="replace") as f:
            text = f.read()
        rel = os.path.relpath(path, folder)
        for line, body in tool_call_hooks(text, is_jsx(path)):
            if body is None:
                out.append(f"?{rel}:{line}")
            elif ANSWERS.search(body) and "$.modkit.screen(" not in body:
                out.append(f"{rel}:{line}")
    return out


def strip_hooks(mods, dest):
    failed = 0
    for entry in sorted(os.listdir(mods)):
        hooks = os.path.join(mods, entry, "hooks")
        if not os.path.isfile(os.path.join(mods, entry, ".claude-plugin", "plugin.json")) or not os.path.isdir(hooks):
            continue
        for path in _sources(hooks):
            target = os.path.join(dest, entry, "hooks", os.path.relpath(path, hooks))
            try:
                with open(path) as f:
                    text = f.read()
            except (OSError, UnicodeDecodeError) as e:
                print(f"{entry}/hooks/{os.path.relpath(path, hooks)} cannot be read ({e})")
                failed = 1
                continue
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "w") as f:
                f.write(strip_comments(text, is_jsx(path)))
    return failed


# An import from the runner's own test kit, in any spelling: one line or across lines, renamed names,
# or the whole module. `import type` brings in no test, and nor does a `type` name inside the braces.
KIT_IMPORT = re.compile(r"""\bimport\s+(?!type\b)([^;'"]*?)\s*from\s*['"]claude-code/testing['"]""", re.S)
# The one file that may take the runner's test: mod-kit's own tests/hang-ceiling.ts (#1577).
HANG_CEILING = os.path.join("tests", "hang-ceiling.ts")


def kit_test_takers(mod):
    """Each place under a mod's folder that takes `test` from 'claude-code/testing' itself, as
    <path>:<line> (claude-config#1577), and a file that cannot be read as <path> (cannot be read: why).
    Copies of mod-kit's files (any folder named mod-kit) are mod-kit's own, held byte for byte by the
    shared parts scan, and mod-kit's tests/hang-ceiling.ts is the one place that wraps the runner's."""
    found, failed = [], 0
    is_kit = os.path.basename(os.path.normpath(mod)) == "mod-kit"
    for top, dirs, files in os.walk(mod):
        dirs[:] = sorted(x for x in dirs if x not in ("node_modules", ".claude-plugin", "mod-kit"))
        for f in sorted(files):
            if not f.endswith((".ts", ".tsx")):
                continue
            path = os.path.join(top, f)
            rel = os.path.relpath(path, mod)
            if is_kit and rel == HANG_CEILING:
                continue
            try:
                with open(path) as fh:
                    text = fh.read()
            except (OSError, UnicodeDecodeError) as e:
                found.append(f"{rel} (cannot be read: {e})")
                failed = 1
                continue
            code = strip_comments(text, is_jsx(path))
            for m in KIT_IMPORT.finditer(code):
                what = m.group(1).strip()
                takes = what.startswith("*")
                braces = re.search(r"\{([^}]*)\}", what)
                if braces:
                    takes = takes or any(p.split()[:1] == ["test"] for p in braces.group(1).split(","))
                if takes:
                    found.append(f"{rel}:{code.count(chr(10), 0, m.start()) + 1}")
    return found, failed


# A wait on REAL time in a mod's tests (claude-config#1789). Claude Code's test runner gives every hook
# 10,000 ms of real time, which the test clock (mock.clock) never moves, and cuts a held stand-in off
# there; so a test that waits on real time is judged by how busy the Mac is (L290). A timer whose delay
# is a number at or under this floor only yields to the event loop; anything longer, or a delay that
# is not a number written in place, is a wait on real time.
REAL_WAIT_FLOOR_MS = 100
REAL_TIMER = re.compile(
    r"(?<![\w$.])(?:(?:window|globalThis|self)\s*\.\s*)?(setTimeout|setInterval)\s*\("
    r"|(?<![\w$.])Bun\s*\.\s*(sleep|sleepSync)\s*\("
    r"|(?<![\w$.])Atomics\s*\.\s*(wait|waitAsync)\s*\("
)
TIMERS_MODULE = re.compile(r"""(?:\bfrom\s*|\brequire\s*\(\s*|\bimport\s*\(\s*)['"](?:node:)?timers/promises['"]""")
NUMBER_LITERAL = re.compile(r"\d[\d_]*")


def _arguments(code, open_at):
    """The top level arguments of the call whose ( is at open_at in code (as code_only gives it), each
    stripped, or None when the call never closes."""
    end = closing(code, open_at)
    if end is None:
        return None
    args, depth, start = [], 0, open_at + 1
    for j in range(open_at + 1, end - 1):
        c = code[j]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            args.append(code[start:j].strip())
            start = j + 1
    last = code[start : end - 1].strip()
    if last or args:
        args.append(last)
    return args


def _test_sources(mod):
    for top, dirs, files in os.walk(os.path.join(mod, "tests")):
        dirs[:] = sorted(x for x in dirs if x not in ("node_modules", ".claude-plugin", "mod-kit"))
        for f in sorted(files):
            if not f.endswith(SOURCE) or f.endswith(".d.ts"):
                continue
            path = os.path.join(top, f)
            rel = os.path.relpath(path, mod)
            try:
                with open(path) as fh:
                    text = fh.read()
            except (OSError, UnicodeDecodeError) as e:
                yield rel, None, e
                continue
            yield rel, text, None


SHARED_MEASURE = os.path.join("tests", "fastest-times.ts")
STOPWATCH = re.compile(
    r"(?<![\w$.])(?:(?:window|globalThis|self)\s*\.\s*)?"
    r"(?:(performance)(?![\w$])(?!\s*\??\s*:)|(process)\s*\.\s*hrtime(?![\w$])|(Bun)\s*\.\s*nanoseconds(?![\w$]))"
)
STOPWATCH_NAMES = ("performance", "process.hrtime", "Bun.nanoseconds")
DATE_READ = r"(?:Date\s*\.\s*now\s*\(\s*\)|\+?\s*new\s+Date\s*(?:\(\s*\))?(?:\s*\.\s*(?:getTime|valueOf)\s*\(\s*\))?)"
DATE_KEPT = re.compile(r"(?<![\w$.])([A-Za-z_$][\w$]*)\s*(?::[^=;,)\n]*)?=\s*" + DATE_READ + r"(?=\s*(?:[;,)\n]|$))")


EMPTY_DATE = re.compile(r"new\s+Date\s*\(\s*\)")


def without_given_dates(code, text):
    return EMPTY_DATE.sub(lambda m: m[0] if m[0] == text[m.start():m.end()] else m[0].replace("Date", "    "), code)


def own_timings(mod):
    found, failed = [], 0
    is_kit = os.path.basename(os.path.normpath(mod)) == "mod-kit"
    for rel, text, why in _test_sources(mod):
        if is_kit and rel == SHARED_MEASURE:
            continue
        if text is None:
            found.append(f"{rel}\tcannot be read: {why}")
            failed = 1
            continue
        code = without_given_dates(code_only(text, is_jsx(rel)), text)
        hits = [(m.start(), STOPWATCH_NAMES[m.lastindex - 1]) for m in STOPWATCH.finditer(code)]
        kept = sorted({m.group(1) for m in DATE_KEPT.finditer(code)})
        names = "".join(rf"|{re.escape(name)}(?:\s*\.\s*(?:getTime|valueOf)\s*\(\s*\))?" for name in kept)
        reading = rf"(?:{DATE_READ}{names})"
        taken = re.compile(rf"(?<![\w$.]){reading}\s*-\s*{reading}(?![\w$.(])")
        hits += [(m.start(), "one reading of Date taken from another") for m in taken.finditer(code)]
        found += [f"{rel}:{code.count(chr(10), 0, at) + 1}\t{what}" for at, what in sorted(hits)]
    return found, failed


def real_waits(mod):
    """Each wait on real time in a mod's tests, as <file>:<line><TAB><what> (claude-config#1789), and a
    file that cannot be read as <file><TAB>cannot be read: why. Copies of mod-kit's files (any folder
    named mod-kit) are mod-kit's own, read in mod-kit."""
    found, failed = [], 0
    for rel, text, why in _test_sources(mod):
        if text is None:
            found.append(f"{rel}\tcannot be read: {why}")
            failed = 1
            continue
        jsx = is_jsx(rel)
        code = code_only(text, jsx)
        line_of = lambda i: code.count("\n", 0, i) + 1
        for m in REAL_TIMER.finditer(code):
            if m.group(1) and re.search(r"\bfunction\s*$", code[: m.start()]):
                continue
            name = m.group(1) or ("Bun." + m.group(2) if m.group(2) else "Atomics." + m.group(3))
            if m.group(3):
                found.append(f"{rel}:{line_of(m.start())}\t{name}, which blocks on real time")
                continue
            args = _arguments(code, m.end() - 1)
            if args is None:
                found.append(f"{rel}:{line_of(m.start())}\t{name}, a call that never closes, so its delay cannot be read")
                continue
            delay = (args[1] if len(args) > 1 else "") if m.group(1) else (args[0] if args else "")
            if delay == "" and m.group(1):
                continue
            if NUMBER_LITERAL.fullmatch(delay) and int(delay.replace("_", "")) <= REAL_WAIT_FLOOR_MS:
                continue
            said = f"{delay} ms" if NUMBER_LITERAL.fullmatch(delay) else f"a delay of {' '.join(delay.split()) or 'nothing'}, not a number"
            found.append(f"{rel}:{line_of(m.start())}\t{name}, {said}")
        clean = strip_comments(text, jsx)
        for m in TIMERS_MODULE.finditer(clean):
            found.append(f"{rel}:{clean.count(chr(10), 0, m.start()) + 1}\ttimers taken from timers/promises")
    return found, failed


HANDLER = re.compile(r"=>|\bfunction\b")
NAMED_CALL = re.compile(r"(?<![\w$.])([A-Za-z_$][\w$]*)\s*\(")
CONTEXT_KEY = re.compile(r"(?<![\w$.])context\s*(?=[:,}])")
QUOTED_CONTEXT_KEY = re.compile(r"(['\"])context\1\s*:")


def _parameters(code):
    arrow = code.find("=>")
    declared = re.search(r"\bfunction\b[^(]*\(", code)
    bare = re.search(r"(?:^|[,(=])\s*(?:async\s+)?([A-Za-z_$][\w$]*)\s*$", code[: max(arrow, 0)])
    if bare and not (declared and declared.start() < arrow):
        return [bare.group(1)]
    if declared and (arrow < 0 or declared.start() < arrow):
        found = _arguments(code, declared.end() - 1)
    else:
        found = next((_arguments(code, m.start()) for m in re.finditer(r"\(", code[: max(arrow, 0)]) if (closing(code, m.start()) or 0) <= arrow and not re.match(r"\s*[\w$.]*\s*\(", code[closing(code, m.start()) or 0 : arrow])), None)
    if found is None:
        return None
    return [m.group(0) if (m := re.match(r"[\w$]+", p)) else "" for p in found]


def _context_literals(code, text, kind, start, end):
    spots = [m.start() for m in CONTEXT_KEY.finditer(code, start, end)]
    spots += [m.start() for m in QUOTED_CONTEXT_KEY.finditer(text, start, end) if kind[m.start()] == STRING]
    opens = []
    brackets = [i for i in range(start, end) if code[i] in "([{"]
    for at in sorted(spots):
        inner = max((i for i in brackets if i < at and (closing(code, i) or 0) > at), default=None)
        if inner is None or code[inner] != "{":
            continue
        if re.match(r"\s*=(?![=>])", code[closing(code, inner) :]):
            continue
        opens.append((at, inner, _arguments(code, inner) or []))
    return opens


def _is_returned(code, at):
    before = code[:at].rstrip()
    while before.endswith("("):
        before = before[:-1].rstrip()
        if re.search(r"[\w$]$", before) and not re.search(r"\b(?:return|await)$", before):
            return False
    return not before.endswith(("=", ",", "["))


def _context_changes(code, names, start, end):
    return [m.start() for name in names for m in re.compile(r"(?<![\w$.])" + re.escape(name) + r"\.context\s*(?:(?:\?\?|\|\|)?=(?![=>])|!?\s*(?:\?\.|\.)\s*(?:push|unshift|splice)\b)").finditer(code, start, end)]


def returned_notes(mod):
    found, failed, hooks, stand_ins = [], 0, 0, 0
    sources = []
    tests = os.path.join(mod, "tests")
    copied = os.path.join(mod, "tests", "mod-kit")
    for path in [*mod_code(mod), *(p for p in _sources(tests) if not p.startswith(copied + os.sep))]:
        rel = os.path.relpath(path, mod)
        try:
            with open(path) as fh:
                text = fh.read()
        except (OSError, UnicodeDecodeError) as e:
            found.append(f"{rel}\tcannot be read: {e}")
            failed = 1
            continue
        kind = kinds(text, is_jsx(path))
        code = "".join(c if kind[i] == CODE or c == "\n" else " " for i, c in enumerate(text))
        sources.append((rel, text, code, kind, path.startswith(tests + os.sep)))

    def adds_a_note(name):
        for _, text, code, kind, in_tests in sources:
            span = None if in_tests else function_span(code, name, kind)
            if span is None:
                continue
            params = [p for p in _parameters(code[span[0] : span[1]]) or [] if p]
            given = {f"...{p}" for p in params}
            return bool(_context_changes(code, params, *span)) or any(given & set(entries) or _is_returned(code, at) for _, at, entries in _context_literals(code, text, kind, *span))
        return False

    for rel, text, code, kind, in_tests in sources:
        line_of = lambda i: code.count("\n", 0, i) + 1
        for m, event in on_calls(text, code, kind):
            if event != "prompt.submit":
                continue
            span = (m.end() - 1, closing(code, m.end() - 1) or m.end())
            args = _arguments(code, span[0]) or [""]
            if not HANDLER.search(args[-1]):
                span = function_span(code, args[-1], kind) if IDENT.fullmatch(args[-1]) else None
            names = _parameters(code[span[0] + (code[span[0]] == "(") : span[1]]) if span else None
            if names is None:
                found.append(f"{rel}:{line_of(m.start())}\tcannot be read: its handler is not a function written in this file")
                failed = 1
                continue
            event_name, down = (names + ["", "", ""])[1:3]
            literals = _context_literals(code, text, kind, *span)
            if in_tests and not down:
                stand_ins += 1
                back = {at for at, opened, _ in literals if _is_returned(code, opened)}
                if event_name:
                    back |= {w.start(1) for w in re.compile(r"(?:=>\s*|\breturn\s+)(" + re.escape(event_name) + r")(?![\w$])(?!\s*(?:\?\.|[.(\[?=]))").finditer(code, *span)}
                    for s in re.compile(r"\{\s*\.\.\." + re.escape(event_name) + r"(?![\w$.(\[])").finditer(code, *span):
                        if _is_returned(code, s.start()) and not any(opened == s.start() for _, opened, _ in literals):
                            back.add(s.start())
                found += [f"{rel}:{n}\tstand-in" for n in sorted({line_of(at) for at in back})]
                continue
            hooks += 1
            passed = [(c.end() - 1, closing(code, c.end() - 1) or c.end()) for c in NAMED_CALL.finditer(code, *span) if c.group(1) == down]
            handed = lambda i: any(a < i < b for a, b in passed)
            lines = {line_of(at) for at, opened, entries in literals if not handed(opened) and (f"...{event_name}" not in entries or _is_returned(code, opened))}
            results = set(re.findall(r"([\w$]+)(?:\s*:[^=;\n]*)?\s*=(?![=>])[^;\n]*?(?<![\w$.])" + re.escape(down) + r"\s*\(", code[span[0] : span[1]])) if down else set()
            for _, after in passed:
                then = re.compile(r"\s*\.\s*then\s*\(").match(code, after)
                callback = (_arguments(code, then.end() - 1) or [""])[0] if then else ""
                if HANDLER.search(callback):
                    results |= {p for p in (_parameters(callback) or [])[:1] if p}
                elif callback and adds_a_note(callback):
                    lines.add(line_of(then.end()))
            lines |= {line_of(at) for at in _context_changes(code, results, *span)}
            for c in NAMED_CALL.finditer(code, *span):
                if c.group(1) == down or handed(c.start()):
                    continue
                given = _arguments(code, c.end() - 1) or []
                if any(g in results or re.search(r"(?<![\w$.])" + re.escape(down) + r"\s*\(", g) for g in given if down) and adds_a_note(c.group(1)):
                    lines.add(line_of(c.start()))
            found += [f"{rel}:{n}\tresult" for n in sorted(lines)]
    found.append(f"read\thooks={hooks} stand-ins={stand_ins}")
    return found, failed


# A mod reading by itself that a call to another mod's noun went unanswered (claude-config#3673).
# Claude Code fails such a call in the words "<noun>: <mod> did not answer within <n>ms", and which
# failure is asked again, and how often in one call, is decided once, in mod-kit's hooks/reask.ts.
# Told by trying, never by one spelling: every pattern and every search text in a mod's hooks is
# tried against that sentence and against other sentences that share its words. One that finds
# Claude Code's sentence and none of the others picks it out, however it is spelled. What this does
# not follow: text built at run time (a template with ${}, a join, a variable that is not a const of
# the same file holding plain text), and a comparison with === against the whole sentence.
UNANSWERED_SAID = (
    "$.modkit.workingTree: mod-kit did not answer within 10000ms",
    "collision-guard: $.sessions.list: session-registry did not answer within 10000ms",
)
# Sentences a matcher may find without reading that failure: the same failure line with those words
# taken out, a person who did not answer, a time limit that is not a call to a mod, and the words
# Claude Code fails a stopped hooks worker in.
UNANSWERED_NOT = tuple(s.replace("did not answer within", "failed after") for s in UNANSWERED_SAID) + (
    "Dan did not answer: the dialog closed by itself while he was away",
    "it settled within the hour",
    "no answer to a heartbeat within 5000ms: the hooks worker is wedged",
)
# A call that searches text: its first argument is what is searched for. The first group names a
# call whose text argument is read as a pattern, the second one whose text is searched for as written.
SEARCH_CALL = re.compile(
    r"(?<![\w$.])(?:new\s+)?(RegExp)\s*\(|\.\s*(?:(match|matchAll|search)|(includes|indexOf|lastIndexOf|startsWith|endsWith|split|replace|replaceAll))\s*\("
)
CONST_TEXT = re.compile(r"(?<![\w$.])const\s+([A-Za-z_$][\w$]*)\s*(?::\s*string\s*)?=")
JS_ESCAPE = re.compile(r"\\(?:u\{([0-9a-fA-F]+)\}|u([0-9a-fA-F]{4})|x([0-9a-fA-F]{2})|(\r?\n)|(.))", re.S)
JS_ESCAPED = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f", "v": "\v", "0": "\0"}


def js_text(literal):
    """What a string literal with no ${} holds, its quotes off and its escapes undone."""

    def undo(m):
        code = m.group(1) or m.group(2) or m.group(3)
        if code:
            return chr(int(code, 16))
        if m.group(4):
            return ""
        return JS_ESCAPED.get(m.group(5), m.group(5))

    return JS_ESCAPE.sub(undo, literal[1:-1])


def _text_at(text, kind, a, b, consts):
    """The text the expression text[a:b] holds where that can be read from the source: string
    literals with no ${} joined by +, in brackets or not, or a const of this file that holds such
    text. None for anything else."""
    parts, i, code = [], a, []
    while i < b:
        if kind[i] == STRING:
            # One literal, to its own closing quote: two literals never touch, and a template's
            # ${ ends the run of string characters before any closing quote is met.
            q, j = text[i], i + 1
            while j < b and kind[j] == STRING and text[j] != q:
                j += 2 if text[j] == "\\" else 1
            if q not in "'\"`" or j >= b or kind[j] != STRING or text[j] != q:
                return None
            j += 1
            literal = text[i:j]
            parts.append(js_text(literal))
            i = j
        else:
            if kind[i] == CODE and not text[i].isspace():
                code.append(text[i])
            i += 1
    spelled = "".join(code)
    if parts and not spelled.strip("+()"):
        return "".join(parts)
    if not parts and IDENT.fullmatch(spelled):
        return consts.get(spelled)
    return None


def _first_argument(code, open_at):
    """The span of the first top level argument of the call whose ( is at open_at, or None."""
    end = closing(code, open_at)
    if end is None:
        return None
    depth = 0
    for j in range(open_at + 1, end - 1):
        c = code[j]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            return open_at + 1, j
    return open_at + 1, end - 1


def _as_python(source, flags):
    """A JavaScript pattern compiled as near as Python reads it, or None where it cannot."""
    source = re.sub(r"\(\?<(?![=!])", "(?P<", source).replace("\\/", "/")
    opts = (re.I if "i" in flags else 0) | (re.S if "s" in flags else 0) | (re.M if "m" in flags else 0)
    try:
        return re.compile(source, opts)
    except (re.error, OverflowError, RecursionError):
        return None


# For a pattern Python cannot compile: the sentence's own words, in order and close together.
UNANSWERED_SPELLED = re.compile(r"answer.{0,12}within", re.I | re.S)


def _picks_unanswered(found):
    """Whether a matcher finds Claude Code's sentence for a call left unanswered and none of the
    sentences that only share its words. found(sentence) says whether the matcher finds one."""
    return any(found(s) for s in UNANSWERED_SAID) and not any(found(s) for s in UNANSWERED_NOT)


def unanswered_readers(mod):
    """Each place a mod's hooks pick out, by a pattern or a search of their own, Claude Code's words
    for a call to another mod left unanswered, as <file>:<line><TAB><what> (claude-config#3673), and
    a file that cannot be read as <file><TAB>cannot be read: why. Copies of mod-kit's files (any
    folder named mod-kit) are mod-kit's own."""
    hooks = os.path.join(mod, "hooks")
    found, failed = [], 0
    if not os.path.isdir(hooks):
        return found, failed
    for top, dirs, files in os.walk(hooks):
        dirs[:] = sorted(x for x in dirs if x not in ("node_modules", "mod-kit"))
        for f in sorted(files):
            if not f.endswith(SOURCE) or f.endswith(".d.ts"):
                continue
            path = os.path.join(top, f)
            rel = os.path.relpath(path, mod)
            try:
                with open(path) as fh:
                    text = fh.read()
            except (OSError, UnicodeDecodeError) as e:
                found.append(f"{rel}\tcannot be read: {e}")
                failed = 1
                continue
            jsx = is_jsx(path)
            kind = kinds(text, jsx)
            code = "".join(c if kind[i] == CODE or c == "\n" else " " for i, c in enumerate(text))
            line_of = lambda i: text.count("\n", 0, i) + 1
            hits = {}
            # A pattern written in place, wherever it is used.
            i, n = 0, len(text)
            while i < n:
                if kind[i] != REGEX:
                    i += 1
                    continue
                j = i
                while j < n and kind[j] == REGEX:
                    j += 1
                literal = text[i:j]
                close = literal.rfind("/")
                source, flags = literal[1:close], literal[close + 1 :]
                pattern = _as_python(source, flags)
                if pattern is None:
                    if UNANSWERED_SPELLED.search(source):
                        hits.setdefault(line_of(i), "a pattern naming the words Claude Code fails an unanswered call in")
                elif _picks_unanswered(lambda s: pattern.search(s) is not None):
                    hits.setdefault(line_of(i), "a pattern that picks out the words Claude Code fails an unanswered call in")
                i = j
            # Text held by a const of this file, for a search that names the const.
            consts = {}
            for m in CONST_TEXT.finditer(code):
                end = m.end()
                depth = 0
                while end < n and not (depth == 0 and code[end] in ";\n"):
                    depth += (code[end] in "([{") - (code[end] in ")]}")
                    end += 1
                held = _text_at(text, kind, m.end(), end, {})
                if held is not None:
                    consts[m.group(1)] = held
            # Text handed to a search, as a pattern or as written.
            for m in SEARCH_CALL.finditer(code):
                span = _first_argument(code, m.end() - 1)
                if span is None:
                    continue
                said = _text_at(text, kind, span[0], span[1], consts)
                if said is None or not said:
                    continue
                name = m.group(1) or m.group(2) or m.group(3)
                if m.group(3):
                    picks = _picks_unanswered(lambda s: said in s)
                else:
                    pattern = _as_python(said, "")
                    picks = bool(UNANSWERED_SPELLED.search(said)) if pattern is None else _picks_unanswered(lambda s: pattern.search(s) is not None)
                if picks:
                    hits.setdefault(line_of(m.start()), f"text handed to {name} that picks out the words Claude Code fails an unanswered call in")
            for line in sorted(hits):
                found.append(f"{rel}:{line}\t{hits[line]}")
    return found, failed


# The catch every tool hook ends in (#3655). Claude Code cuts a hook at 10 s of its own time and
# skips one that throws, and a tool.call or tool.check hook with no catch then lets the call run
# unjudged. So each such registration ends in one of the catches mod-kit's hooks/hold.ts builds,
# spelled as that file's header shows, and this reads the registrations to hold them to it.
GUARD_CATCH = {"tool.call": ("cutCall", "cutOwn"), "tool.check": ("cutCheck",), "tool.run": ("a catch hooks/hold.ts does not have for that event yet",)}
# A site whose answer also decides whether a call runs, with no shared catch written for it yet.
GUARD_UNBUILT = ("tool.run", "tool.judge")
CATCH_OPEN = re.compile(r"\s*\.\s*catch\s*\(")
CATCH_KIT = re.compile(r"\s*(?:async\s+)?\(\s*\$\s*,\s*e\s*,\s*next\s*\)\s*=>\s*(cutCall|cutCheck|cutOwn)\s*\(")
CATCH_WATCH = re.compile(r"\s*watchesOnly\s*\)")
_NOT_A_FUNCTION = "arguments|as|async|await|break|case|catch|class|const|continue|debugger|default|delete|do|e|else|enum|eval|export|extends|finally|for|function|Function|if|import|in|instanceof|let|new|next|require|return|satisfies|static|super|switch|this|throw|try|typeof|using|var|void|while|with|yield"
RUN_WATCHES = re.compile(
    r"""\(\s*(['"])tool\.run\1(?:[ ]as[ ](['"])tool\.call\2)?,[ \t\n]*(?:async[ \t]+)?\(\$,[ \t]*e,[ \t]*next\)[ \t]*=>[ \t\n]*"""
    r"(?:next\(e\)|\{[ \t\n]*(?:(?!(?:%s)\()[A-Za-z_][A-Za-z0-9_]*\(e\.tool_use_id\)[ \t]*[;\n][ \t\n]*)*return[ \t]+next\(e\)[ \t]*;?[ \t\n]*\})"
    r"[ \t\n]*,?[ \t\n]*\)[ \t\n]*\.catch\([ \t\n]*watchesOnly[ \t\n]*\)(?=(?:[ \t\n]|//[^\n\u2028\u2029]*(?:\n|\Z)|/\*(?:[^*]|\*(?!/))*\*/)*(?:[;}A-Za-z_]|\Z))" % _NOT_A_FUNCTION
)
# An answer that refuses or asks, as a hook's own lines spell it: a deny or a decision it builds.
REFUSES = re.compile(r"\bdeny\s*:|\bdecision\s*:|\{\s*(?:deny|decision)\s*[,}]")
# The name as the kit file exports it: `x as cutCall` brings something else in under the kit's name.
KIT_NAME_IMPORT = r"import\s*\{(?:[^}]*,)?\s*%s\s*(?:,[^}]*)?\}\s*from\s*['\"]\./mod-kit/%s(?:\.ts)?['\"]"

# A hook on an event that is not a tool call can refuse too (#3655, #4043): the classic check before
# a tool call (a deny or an ask), a submitted message (a block), a turn's end and a subagent's end
# (a block), a permission prompt (a decision), a refused permission (its retry). Cut or thrown with
# no catch it is skipped, and what it would have refused goes on with nothing said. So one whose
# own lines can refuse ends in a catch of the mod's own answered through neverThrows, or in
# cutPasses, the declared pass of mod-kit's hooks/cutpass.ts. One whose lines never refuse needs no
# catch; a catch it keeps all the same must still be one of those two or watchesOnly.
# What OTHER_REFUSES and PRE_TOOL_REFUSES cannot see: a refusal made in a function the hook calls, one under a computed
# key ({ ['block']: ... }), and one assigned to a property (r.block = ...). Each reads as a hook
# that never refuses.
OTHER_EVENTS = ("classic.PreToolUse", "classic.UserPromptSubmit", "classic.Stop", "classic.SubagentStop", "classic.PermissionRequest", "classic.PermissionDenied")
_REFUSING_KEY = r"(?:block|decision|retry|preventContinuation)"
OTHER_REFUSES = re.compile(r"\b%s\s*:|[{,]\s*%s\s*[,}]" % (_REFUSING_KEY, _REFUSING_KEY))
# classic.PreToolUse answers in the tool.call shape, so a deny or an ask refuses there too.
_PRE_TOOL_KEY = r"(?:block|decision|retry|preventContinuation|deny|ask)"
PRE_TOOL_REFUSES = re.compile(r"\b%s\s*:|[{,]\s*%s\s*[,}]" % (_PRE_TOOL_KEY, _PRE_TOOL_KEY))
CATCH_OWN = re.compile(r"\s*(?:async\s+)?\(\s*\$\s*,\s*e\s*,\s*next\s*\)\s*=>\s*(?:next\s*\.\s*called\s*\?\s*next\s*\(\s*e\s*\)\s*:\s*)?neverThrows\s*\(")
CATCH_PASS = re.compile(r"\s*\(\s*\)\s*=>\s*cutPasses\s*(\()")
# The hooks owed such a catch: (mod, event, issue). It holds none, and
# tests/test-mod-guard-catch.sh holds it empty: an entry is an exemption from the rule above, so a
# new one is Dan's to sign off there first. An entry excuses ONE hook of that mod on that event that
# can refuse and has no catch; one whose hook ends in a catch, or that names no such hook, fails the
# mod. That suite holds both on a copy of this file with entries planted in the line below, which
# it finds by its exact text.
CATCH_OWED = ()


def _same_bytes(a, b):
    with open(a, "rb") as f, open(b, "rb") as g:
        return f.read() == g.read()


def _kit_fault(text, jsx, path, event, name, kit_file, kit_hold):
    """Why the kit name a catch answers through is not mod-kit's own, or None: it must be imported
    under that name from ./mod-kit/<kit_file>.ts, and that copy must be mod-kit's byte for byte
    where the caller has mod-kit (kit_hold, its hooks/hold.ts)."""
    # The import is read with comments blanked, so one commented out is no import.
    if not re.search(KIT_NAME_IMPORT % (name, kit_file), strip_comments(text, jsx)):
        return f"the {event} hook's catch names {name}, which this file does not import, under that name, from ./mod-kit/{kit_file}.ts"
    copy = os.path.join(os.path.dirname(path), "mod-kit", f"{kit_file}.ts")
    if not os.path.isfile(copy):
        return f"the {event} hook's catch names {name} from ./mod-kit/{kit_file}.ts, and no such file is beside it: copy mod-kit's hooks/{kit_file}.ts there"
    if kit_hold is not None:
        kit = os.path.join(os.path.dirname(kit_hold), f"{kit_file}.ts")
        if not os.path.isfile(kit) or not _same_bytes(copy, kit):
            return f"the {event} hook's catch names {name} from a {kit_file}.ts that is not mod-kit's hooks/{kit_file}.ts byte for byte, so it is not the shared catch: copy mod-kit's over it"
    return None


def _other_hook(text, code, raw_kinds, jsx, path, m, event, kit_hold):
    """One hook on an event that is not a tool call: (what it ends in, why it fails). What it ends
    in is "watch" (its own lines never refuse, so it needs no catch), "bare" (it can refuse and has no
    catch), "own" (a catch of the mod's own through neverThrows) or "pass" (the declared pass); the
    second is None unless the hook cannot be read or its catch is not one of those."""
    open_at = m.end() - 1
    end = closing(code, open_at)
    if end is None:
        return None, f"the {event} registration could not be read to its end"
    span = code[open_at:end]
    handler = re.search(r",\s*([A-Za-z_$][\w$]*)\s*\)$", span)
    if "=>" not in span and not re.search(r"\bfunction\b", span) and handler:
        span = function_code(code, handler.group(1), raw_kinds)
        if span is None:
            return None, f"the {event} hook's function could not be found to read, so whether it can refuse is not known"
    refuses = bool((PRE_TOOL_REFUSES if event == "classic.PreToolUse" else OTHER_REFUSES).search(span))
    caught = CATCH_OPEN.match(code, end)
    if not caught:
        return ("bare" if refuses else "watch"), None
    passed = CATCH_PASS.match(code, caught.end())
    if CATCH_WATCH.match(code, caught.end()):
        if refuses:
            return None, f"the {event} hook is declared watchesOnly and its own lines can refuse ({'a deny or an ask' if event == 'classic.PreToolUse' else 'a block, a decision, a retry'}): end it in a catch of its own answered through neverThrows, or in .catch(() => cutPasses('why'))"
        name, kit_file, kind = "watchesOnly", "hold", "watch"
    elif CATCH_OWN.match(code, caught.end()):
        name, kit_file, kind = "neverThrows", "hold", "own"
    elif passed:
        reason = _first_argument(code, passed.start(1))
        why = _text_at(text, raw_kinds, reason[0], reason[1], {}) if reason else None
        if not why or not why.strip():
            return None, f"the {event} hook is declared to pass when cut and gives no reason: write why as the text handed to cutPasses, .catch(() => cutPasses('why'))"
        name, kit_file, kind = "cutPasses", "cutpass", "pass"
    else:
        return None, f"the {event} hook keeps a catch of its own that does not answer through neverThrows: write it .catch(($, e, next) => neverThrows(...)), or .catch(() => cutPasses('why')) where a cut is to pass"
    fault = _kit_fault(text, jsx, path, event, name, kit_file, kit_hold)
    if fault:
        return None, fault
    return (kind if refuses else "watch"), None


def _watches_the_run(text, code, m, event):
    end = closing(code, m.end() - 1)
    caught = CATCH_OPEN.match(code, end) if event == "tool.run" and end is not None else None
    if not caught or not CATCH_WATCH.match(code, caught.end()):
        return None
    return bool(RUN_WATCHES.match(text, m.end() - 1))


def guard_catches(mod, kit_hold=None):
    """Each tool hook of a mod that does not end in a shared catch: ([rel:line<TAB>why], how many
    tool hooks were read, by the catch each ends in). A hook this cannot read is one of the first,
    never passed over. kit_hold is mod-kit's own hooks/hold.ts where the caller has it: the hold.ts a
    catch's name is imported from must then be that file, byte for byte. With them, each hook on
    another event that can refuse and ends in neither catch allowed there (_other_hook); then those
    hooks counted by what each ends in, and the (event, issue) of each one the owed list excused."""
    found = []
    read = {"cutCall": 0, "cutCheck": 0, "cutOwn": 0, "watchesOnly": 0, "none of them": 0}
    # The hooks on the other events that can refuse, by what each ends in.
    other = {"own": 0, "pass": 0, "owed": 0, "none": 0}
    here = os.path.basename(os.path.normpath(mod))
    owed = {event: issue for name, event, issue in CATCH_OWED if name == here}
    excused, paid = set(), set()
    # Where the bare hook each entry excused is, and where in `found` each caught hook on an owed
    # event is named.
    excused_at, caught_owed = {}, []
    for path in mod_code(mod):
        with open(path, errors="replace") as f:
            text = f.read()
        jsx = is_jsx(path)
        code = code_only(text, jsx)
        raw_kinds = kinds(text, jsx)
        rel = os.path.relpath(path, mod)
        for m, event in on_calls(text, code, raw_kinds):
            at = f"{rel}:{code.count(chr(10), 0, m.start()) + 1}"
            if event is None:
                read["none of them"] += 1
                found.append(f"{at}\tits event is not a plain string, so whether it is a tool hook cannot be read")
                continue
            watches = _watches_the_run(text, code, m, event)
            if watches is False:
                read["none of them"] += 1
                found.append(f"{at}\tthe {event} hook is declared watchesOnly and is not read as one that only watches: write its handler in place as ($, e, next) => next(e), or as a block that calls functions with e.tool_use_id alone, each on a line of its own, and then ends in return next(e) on one line, with no comment in it and nothing chained after the catch")
                continue
            if event in GUARD_UNBUILT and not watches:
                read["none of them"] += 1
                watcher = "; one that only watches ends in .catch(watchesOnly), imported from ./mod-kit/hold.ts" if event == "tool.run" else ""
                found.append(f"{at}\ta {event} hook decides whether a call runs, and hooks/hold.ts has no catch for that event yet: add one there, with its test, before registering this{watcher}")
                continue
            if event in OTHER_EVENTS:
                ends, why = _other_hook(text, code, raw_kinds, jsx, path, m, event, kit_hold)
                if why:
                    other["none"] += 1
                    found.append(f"{at}\t{why}")
                elif ends == "bare" and event in owed and event not in excused:
                    excused.add(event)
                    excused_at[event] = at
                    other["owed"] += 1
                elif ends == "bare":
                    other["none"] += 1
                    found.append(f"{at}\tthe {event} hook can refuse and has no catch, so what it would have refused goes on with nothing said when the hook is cut or throws: end it in a catch of its own answered through neverThrows, or in .catch(() => cutPasses('why')) where a cut is to pass")
                elif ends != "watch" and event in owed:
                    paid.add(event)
                    other["none"] += 1
                    caught_owed.append((len(found), at, event))
                    found.append(f"{at}\tthe {event} hook is on the list of hooks owed a catch ({owed[event]}) and ends in one: take its entry off CATCH_OWED in tools/lib/ts_source.py")
                elif ends != "watch":
                    other[ends] += 1
                continue
            if event not in GUARD_CATCH:
                continue
            read["none of them"] += 1
            open_at = m.end() - 1
            end = closing(code, open_at)
            if end is None:
                found.append(f"{at}\tthe {event} registration could not be read to its end")
                continue
            caught = CATCH_OPEN.match(code, end)
            if not caught:
                found.append(f"{at}\tthe {event} hook has no catch, so a call it was judging runs when the hook is cut or throws")
                continue
            kit = CATCH_KIT.match(code, caught.end())
            watch = CATCH_WATCH.match(code, caught.end())
            if kit:
                name = kit.group(1)
                if name not in GUARD_CATCH[event]:
                    found.append(f"{at}\tthe {event} hook's catch answers through {name}, which answers in another event's shape: use {' or '.join(GUARD_CATCH[event])}")
                    continue
            elif watch:
                name = "watchesOnly"
                span = code[open_at:end]
                handler = re.search(r",\s*([A-Za-z_$][\w$]*)\s*\)$", span)
                if "=>" not in span and not re.search(r"\bfunction\b", span) and handler:
                    span = function_code(code, handler.group(1), raw_kinds)
                if span is None:
                    found.append(f"{at}\tthe {event} hook is declared watchesOnly and its function could not be found to read")
                    continue
                if REFUSES.search(span):
                    found.append(f"{at}\tthe {event} hook is declared watchesOnly and its own lines answer a refusal: a hook that can refuse or ask ends in {' or '.join(GUARD_CATCH[event])}")
                    continue
                if ANSWERS.search(span):
                    found.append(f"{at}\tthe {event} hook is declared watchesOnly and its own lines answer the call themselves (a result), so cut it would let the call beneath run instead: a hook that answers a call ends in {' or '.join(GUARD_CATCH[event])}")
                    continue
            else:
                found.append(f"{at}\tthe {event} hook keeps a catch of its own: end it in .catch(($, e, next) => {GUARD_CATCH[event][0]}(...)) or .catch(watchesOnly)")
                continue
            fault = _kit_fault(text, jsx, path, event, name, "hold", kit_hold)
            if fault:
                found.append(f"{at}\t{fault}")
                continue
            read["none of them"] -= 1
            read[name] += 1
    # An entry is for the mod's bare hook on its event where there is one, and that hook can be
    # registered after a caught one, so a caught hook is told whose the entry is only here. Taking
    # the entry off while it still excuses a hook would turn that hook red.
    for i, at, event in caught_owed:
        if event in excused_at:
            found[i] = f"{at}\tthis {event} hook ends in a catch, and the entry on the list of hooks owed a catch ({owed[event]}) still excuses the mod's {event} hook at {excused_at[event]}, which has none: give that hook a catch too, then take the entry off CATCH_OWED in tools/lib/ts_source.py"
    # An entry of the owed list that excused no hook names nothing left to fix, so it comes off.
    for event in sorted(set(owed) - excused - paid):
        found.append(f"list\tCATCH_OWED in tools/lib/ts_source.py lists its {event} hook as owed a catch ({owed[event]}), and it has no hook on that event that can refuse and has no catch: take the entry off")
    return found, read, other, [(event, owed[event]) for event in sorted(excused)]


# A file that imports counted() hands every pattern it runs through it, where it runs it, so a test
# can count the steps each one takes (#3924). Read by use, not by spelling of the pattern: every
# test or exec call must be made on counted(...), and every string method that takes a pattern must
# be handed a string or counted(...). A method is read written after a dot or as a string in
# brackets (X['test']), called directly or as an optional call (?.(), and the pattern's own
# Symbol.replace, Symbol.split, Symbol.match, Symbol.matchAll and Symbol.search run on it as test
# does. test or exec run through call, apply or bind must be handed counted(...) as the pattern they
# run on, and test or exec taken off a pattern without being called (handed to some(), or
# RegExp.prototype.exec handed to Reflect.apply) is named, since nothing can tell where it runs.
# What it cannot see (L400): a method taken off by destructuring (const { exec } = X), a method
# named by a value held in a name (X[name](s)), a string method run through call or apply
# (String.prototype.replace.call(s, X, '')), or String.prototype.match handed a string, which builds
# a pattern of its own. It cannot tell a string held in a name from a pattern, so split or
# replace handed a name, or nothing, is named too: in such a file, write the string where it is
# handed over.
COUNTED_IMPORT = re.compile(r"""\bimport\s*\{[^}]*\bcounted\b[^}]*\}\s*from\s*['"][^'"]*\bcounted(?:\.ts)?['"]""")
_CALLED = r"\s*(?:\?\.\s*)?\("
RUNS_ON_RECEIVER = re.compile(r"\.\s*(test|exec)" + _CALLED)
TAKES_A_PATTERN = re.compile(r"\.\s*(match|matchAll|search|replace|replaceAll|split)" + _CALLED)
# In the view strings stand as underscores, so X['test'] reads X[______]; the name is read from the text.
NAMED_IN_BRACKETS = re.compile(r"(?:\?\.\s*)?\[\s*(_+)\s*\]" + _CALLED)
SYMBOL_ON_RECEIVER = re.compile(r"(?:\?\.\s*)?\[\s*Symbol\s*\.\s*(match|matchAll|replace|search|split)\s*\]" + _CALLED)
RUN_ON_ANOTHER = re.compile(r"\.\s*(test|exec)\s*\.\s*(call|apply|bind)" + _CALLED)
TAKEN_OFF = re.compile(r"\.\s*(test|exec)\b(?!\s*(?:\?\.\s*)?\()(?!\s*\.\s*(?:call|apply|bind)\b)")


def _counted_call(view, a, b):
    """Whether view[a:b], stripped, is one whole counted(...) call."""
    text = view[a:b]
    lead = len(text) - len(text.lstrip())
    a, b = a + lead, a + len(text.rstrip())
    m = re.compile(r"counted\s*\(").match(view, a)
    return bool(m) and (a == 0 or not re.match(r"[\w$.]", view[a - 1])) and closing(view, m.end() - 1) == b


def uncounted_patterns(mod):
    """Each pattern run without counted() in a file of the mod that imports it, as <file>:<line><TAB>
    <what>, the files under the rule, and 1 when a file could not be read, else 0."""
    found, under, bad = [], [], 0
    for path in _sources(mod):
        rel = os.path.relpath(path, mod)
        if path.endswith(".d.ts") or "node_modules" in rel.split(os.sep):
            continue
        try:
            with open(path, encoding="utf-8") as f:
                text = f.read()
        except (OSError, UnicodeDecodeError) as e:
            found.append(f"{rel}:1\tcannot be read: {e}")
            bad = 1
            continue
        jsx = is_jsx(path)
        if not COUNTED_IMPORT.search(strip_comments(text, jsx)):
            continue
        under.append(rel)
        k = kinds(text, jsx)
        # Strings and patterns stand as a name, comments as blanks, so brackets and receivers still read.
        view = "".join(c if k[i] == CODE or c == "\n" else (" " if k[i] == COMMENT else "_") for i, c in enumerate(text))
        line = lambda i: text.count("\n", 0, i) + 1
        on_receiver = [(m.start(), m.group(1)) for m in RUNS_ON_RECEIVER.finditer(view)]
        on_receiver += [(m.start(), m.group(1)) for m in SYMBOL_ON_RECEIVER.finditer(view)]
        given = [(m.start(), m.end() - 1, m.group(1)) for m in TAKES_A_PATTERN.finditer(view)]
        for m in NAMED_IN_BRACKETS.finditer(view):
            name = text[m.start(1):m.end(1)].strip("'\"`")
            if name in ("test", "exec"):
                on_receiver.append((m.start(), name))
            elif name in ("match", "matchAll", "search", "replace", "replaceAll", "split"):
                given.append((m.start(), m.end() - 1, name))
        for m in RUN_ON_ANOTHER.finditer(view):
            span = _first_argument(view, m.end() - 1)
            if span is None or not _counted_call(view, *span):
                found.append(f"{rel}:{line(m.start())}\t{m.group(1)} is run by {m.group(2)} on a pattern not passed through counted(...)")
        for m in TAKEN_OFF.finditer(view):
            found.append(f"{rel}:{line(m.start())}\t{m.group(1)} is taken off a pattern to run elsewhere: run it where it is taken, on counted(...)")
        for at, name in on_receiver:
            end = at
            while end > 0 and view[end - 1].isspace():
                end -= 1
            if end > 0 and view[end - 1] == "?":
                end -= 1
            opened = None
            if end > 0 and view[end - 1] == ")":
                depth = 0
                for j in range(end - 1, -1, -1):
                    depth += view[j] == ")"
                    depth -= view[j] == "("
                    if depth == 0:
                        opened = j
                        break
            start = opened
            if start is not None:
                while start > 0 and re.match(r"[\w$]", view[start - 1]):
                    start -= 1
            if start is None or not _counted_call(view, start, end):
                found.append(f"{rel}:{line(at)}\t{name} runs a pattern not made on counted(...)")
        for at, paren, name in given:
            span = _first_argument(view, paren)
            if span is None:
                found.append(f"{rel}:{line(at)}\t{name} cannot be read to its end")
                continue
            a, b = span
            if all(k[i] == STRING or text[i].isspace() for i in range(a, b)) and text[a:b].strip():
                continue
            if not _counted_call(view, a, b):
                found.append(f"{rel}:{line(at)}\t{name} is handed a pattern not passed through counted(...)")
    found.sort(key=lambda s: (s.split(":")[0], int(s.split(":")[1].split("\t")[0])))
    return found, under, bad


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "uncounted-patterns":
        lines, under, bad = uncounted_patterns(sys.argv[2])
        # The last line always lists the files under the rule, so one that drops the import is seen.
        print("\n".join(lines + ["counted\t" + " ".join(under)]))
        sys.exit(bad)
    if len(sys.argv) in (3, 4) and sys.argv[1] == "guard-catches":
        found, read, other, owed = guard_catches(sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else None)
        # After the hooks named: each hook the owed list excused (`owed<TAB>event<TAB>issue`), then
        # the hooks on the other events that can refuse, by what each ends in
        # (`other<TAB>own=1 pass=0 owed=1 none=0`). Neither is a hook named.
        lines = found + [f"owed\t{event}\t{issue}" for event, issue in owed]
        lines.append("other\t" + " ".join(f"{k}={v}" for k, v in other.items()))
        # The last line is always the count of tool hooks read, so a caller can tell a mod with none
        # from a reader that read nothing (L98): `read<TAB>cutCall=2 cutCheck=1 ...`.
        print("\n".join(lines + ["read\t" + " ".join(f"{k.replace(' ', '-')}={v}" for k, v in read.items())]))
        sys.exit(1 if found else 0)
    if len(sys.argv) == 2 and sys.argv[1] == "owed-list":
        # The whole list, whichever mods are in the folder a run reads: `mod<TAB>event<TAB>issue`.
        # tests/test-mod-guard-catch.sh holds that it carries none. An empty list prints nothing,
        # and the last line says how many entries were printed, so nothing printed is never read
        # as an empty list (`entries<TAB>0`).
        for name, event, issue in CATCH_OWED:
            print(f"{name}\t{event}\t{issue}")
        print(f"entries\t{len(CATCH_OWED)}")
        sys.exit(0)
    if len(sys.argv) == 4 and sys.argv[1] == "strip-hooks":
        sys.exit(strip_hooks(sys.argv[2], sys.argv[3]))
    if len(sys.argv) == 3 and sys.argv[1] == "unscreened":
        print("\n".join(unscreened(sys.argv[2])))
        sys.exit(0)
    if len(sys.argv) == 3 and sys.argv[1] == "kit-test-takers":
        lines, bad = kit_test_takers(sys.argv[2])
        if lines:
            print("\n".join(lines))
        sys.exit(bad)
    if len(sys.argv) == 3 and sys.argv[1] in ("real-waits", "own-timings"):
        lines, bad = (real_waits if sys.argv[1] == "real-waits" else own_timings)(sys.argv[2])
        if lines:
            print("\n".join(lines))
        sys.exit(bad)
    if len(sys.argv) == 3 and sys.argv[1] == "returned-notes":
        lines, bad = returned_notes(sys.argv[2])
        print("\n".join(lines))
        sys.exit(bad)
    if len(sys.argv) == 3 and sys.argv[1] == "unanswered-readers":
        lines, bad = unanswered_readers(sys.argv[2])
        if lines:
            print("\n".join(lines))
        sys.exit(bad)
    print("usage: ts_source.py strip-hooks <mods dir> <out dir> | unscreened <hooks dir> | kit-test-takers <mod dir> | real-waits <mod dir> | own-timings <mod dir> | returned-notes <mod dir> | unanswered-readers <mod dir> | guard-catches <mod dir> [mod-kit's hooks/hold.ts] | uncounted-patterns <mod dir>", file=sys.stderr)
    sys.exit(2)
