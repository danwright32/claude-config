import bisect
import os
import re
import sys
from collections import namedtuple

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ts_source as ts

UNREAD = "\0"
RUNTIME = "\1"

Piece = namedtuple("Piece", "text at source")
Declared = namedtuple("Declared", "word at after block")

NAME = r"[A-Za-z_$][\w$]*"
DECLARES = re.compile(rf"(?<![\w$.])(const|let|var|enum|function|class)\s+({NAME})")
ASSIGNED = re.compile(r"\s*(?::[^=;]*)?=(?![=>])")
IMPORTS = re.compile(r"""(?<![\w$.])import\s+(?!type\b)([^;'"]*?)\s*from\s*(['"])([^'"\n]+)\2""")
EXPORTS_NAMES = re.compile(r"""(?<![\w$.])export\s*\{([^}]*)\}(?:\s*from\s*(['"])([^'"\n]+)\2)?""")
EXPORTS_ALL = re.compile(r"""(?<![\w$.])export\s*\*\s*from\s*(['"])([^'"\n]+)\1""")
MEMBER = re.compile(rf"(?:\?\.|\.)({NAME})")
TYPED_AFTER = re.compile(r"\s*(?:(?:as|satisfies)\b[^?:+(,]*)?$")
JSX_BREAK = re.compile(r"\s*\n\s*")


def value_of(pieces):
    return "".join(p.text for p in pieces)


def _names_in(clause):
    for part in clause.split(","):
        part = part.strip()
        if part and not part.startswith("type "):
            own, _, given = part.partition(" as ")
            yield own.strip(), (given or own).strip()


class Source:
    def __init__(self, reader, path, text):
        self.reader = reader
        self.path = path
        self.text = text
        self.scan = ts._Scan(text, ts.is_jsx(path))
        self.scan.code(0)
        self.kind = self.scan.kind
        self.code = "".join(c if self.kind[i] == ts.CODE or c == "\n" else " " for i, c in enumerate(text))
        self._read_blocks()
        self._read_names()

    def _read_blocks(self):
        self.brace_at, self.block_after, self.opened_by = [], [], {}
        stack = []
        for m in re.finditer(r"[{}]", self.code):
            if m.group() == "{":
                stack.append(m.start())
            elif stack:
                self.opened_by[m.start()] = stack.pop()
            self.brace_at.append(m.start())
            self.block_after.append(tuple(stack))
        self.closed_by, opened = {}, []
        for m in re.finditer(r"[()\[\]{}]", self.code):
            if m.group() in "([{":
                opened.append(m.start())
            elif opened:
                at = opened.pop()
                if self.code[at] + m.group() in ("()", "[]", "{}"):
                    self.closed_by[at] = m.end()

    def blocks_at(self, at):
        i = bisect.bisect_left(self.brace_at, at)
        return self.block_after[i - 1] if i else ()

    def _read_names(self):
        self.declared, self.imported, self.handed_on, self.all_from = {}, {}, {}, []
        self.constant_starts = set()
        for m in DECLARES.finditer(self.code):
            blocks = self.blocks_at(m.start())
            assigned = ASSIGNED.match(self.code, m.end())
            after = assigned.end() if assigned and m.group(1) == "const" else None
            self.declared.setdefault(m.group(2), []).append(Declared(m.group(1), m.start(), after, blocks[-1] if blocks else None))
            if after is not None and not blocks:
                self.constant_starts.add(self.past_blank(after))
        for m in IMPORTS.finditer(self.text):
            if self.kind[m.start()] != ts.CODE:
                continue
            clause, spec = m.group(1), m.group(3)
            braces = re.search(r"\{([^}]*)\}", clause)
            for own, given in _names_in(braces.group(1)) if braces else ():
                self.imported[given] = (spec, own)
            whole = re.search(rf"\*\s+as\s+({NAME})", clause)
            if whole:
                self.imported[whole.group(1)] = (spec, "*")
            default = re.match(NAME, clause)
            if default:
                self.imported[default.group()] = (spec, "default")
        for m in EXPORTS_NAMES.finditer(self.text):
            if self.kind[m.start()] == ts.CODE:
                for own, given in _names_in(m.group(1)):
                    self.handed_on[given] = (m.group(3), own)
        self.all_from = [m.group(2) for m in EXPORTS_ALL.finditer(self.text) if self.kind[m.start()] == ts.CODE]

    def line_of(self, at):
        return self.text.count("\n", 0, at) + 1

    def past_blank(self, i):
        while i < len(self.text) and (self.kind[i] == ts.COMMENT or (self.kind[i] == ts.CODE and self.text[i].isspace())):
            i += 1
        return i

    def constant(self, name, at, seen):
        blocks = self.blocks_at(at) if at is not None else ()
        near = [d for d in self.declared.get(name, ()) if d.block is None or d.block in blocks]
        if not near:
            return None
        d = max(near, key=lambda d: -1 if d.block is None else d.block)
        untold = UNREAD if d.block is None else RUNTIME
        if d.word == "enum":
            return untold
        if d.after is None:
            return RUNTIME
        key = (self.path, d.at)
        if key in self.reader.values:
            return self.reader.values[key]
        if key in seen:
            return untold
        end = ts._statement_end(self.code, d.after, self.kind)
        value = value_of(self.inside(d.after, len(self.text) if end is None else end, seen | {key}, is_list=True))
        value = value.replace(RUNTIME, untold)
        self.reader.values[key] = value
        return value

    def exported(self, name, seen):
        if (self.path, name) in seen:
            return UNREAD
        seen = seen | {(self.path, name)}
        if name in self.handed_on:
            spec, own = self.handed_on[name]
            return self.handed(spec, own, seen) if spec else self.held(own, [], None, seen)
        value = self.constant(name, None, seen)
        if value is not None:
            return value
        for spec in self.all_from:
            source = self.reader.beside(self.path, spec)
            value = source.exported(name, seen) if source else None
            if value is not None:
                return value
        return None

    def handed(self, spec, name, seen):
        source = self.reader.beside(self.path, spec)
        value = source.exported(name, seen) if source else None
        return UNREAD if value is None else value.replace(RUNTIME, UNREAD)

    def held(self, name, members, at, seen):
        value = self.constant(name, at, seen)
        if value is not None:
            if not members:
                return value
            return UNREAD if any(d.block is None and (d.after is not None or d.word == "enum") for d in self.declared[name]) else RUNTIME
        if name not in self.imported:
            return RUNTIME
        spec, own = self.imported[name]
        if own == "*" and len(members) == 1:
            own, members = members[0], []
        return UNREAD if members or own == "*" else self.handed(spec, own, seen)

    def written(self, a, b):
        out, i = [], a
        for m in ts.JS_ESCAPE.finditer(self.text, a, b):
            if m.start() > i:
                out.append(Piece(self.text[i : m.start()], i, None))
            out.append(Piece(ts._js_text(f"'{m.group()}'"), m.start(), None))
            i = m.end()
        if b > i:
            out.append(Piece(self.text[i:b], i, None))
        return out

    def template(self, i, seen):
        t = self.text
        out, holes, start, j = [], [], i + 1, i + 1
        while j < len(t) and t[j] != "`":
            if t[j] == "\\":
                j += 2
            elif t.startswith("${", j):
                out += self.written(start, j)
                end = self.scan.code(j + 2, close=True)
                holes.append((j + 2, end - 1))
                out += self.inside(j + 2, end - 1, seen)
                start = j = end
            else:
                j += 1
        out += self.written(start, min(j, len(t)))
        return out, min(j + 1, len(t)), holes

    def literal(self, i, seen):
        if self.text[i] == "`":
            return self.template(i, seen)
        end = self.scan.string(i)
        closed = end - 1 > i and self.text[end - 1] == self.text[i]
        return self.written(i + 1, end - 1 if closed else end), end, []

    def path_after(self, i):
        members, is_run = [], False
        while i < len(self.code):
            m = MEMBER.match(self.code, i)
            if m:
                members.append(m.group(1))
                i = m.end()
            elif self.code[i] in "([" or self.code.startswith("?.", i):
                end = self.closed_by.get(i if self.code[i] in "([" else i + 2)
                if end is None:
                    return members, True, i
                is_run, i = True, end
            elif self.code[i] == "!" and self.code[i + 1 : i + 2] != "=":
                i += 1
            else:
                break
        return members, is_run, i

    def operand(self, i, seen):
        if i >= len(self.text):
            return None
        if self.kind[i] == ts.STRING:
            pieces, end, _ = self.literal(i, seen)
        elif self.kind[i] != ts.CODE:
            return None
        elif self.text[i] == "(":
            end = self.closed_by.get(i)
            if end is None:
                return None
            pieces = self.inside(i + 1, end - 1, seen)
        elif ts.NUMBER.match(self.code, i):
            end = ts.NUMBER.match(self.code, i).end()
            return [Piece(self.text[i:end], i, None)], end
        else:
            m = ts.IDENT.match(self.code, i)
            if not m or m.group() in ts.EXPRESSION_KEYWORDS:
                return None
            members, is_run, end = self.path_after(m.end())
            value = RUNTIME if is_run else self.held(m.group(), members, i, seen)
            return [Piece(value, i, self.text[i:end])], end
        members, is_run, past = self.path_after(end)
        if members or is_run:
            return [Piece(RUNTIME, i, self.text[i:past])], past
        return pieces, end

    def joined(self, i, seen=frozenset()):
        first = self.operand(i, seen)
        if first is None:
            return None
        pieces, end = first
        starts = [i]
        while True:
            j = self.past_blank(end)
            if self.code[j : j + 1] != "+" or self.code[j + 1 : j + 2] in ("+", "="):
                return pieces, end, starts
            j = self.past_blank(j + 1)
            more = self.operand(j, seen)
            if more is None:
                return pieces + [Piece(RUNTIME, j, self.text[j : j + 1])], j, starts
            starts.append(j)
            pieces, end = pieces + more[0], more[1]

    def inside(self, a, b, seen, is_list=False):
        a = self.past_blank(a)
        if a >= b:
            return []
        whole = self.joined(a, seen)
        if whole and whole[1] <= b:
            rest = self.code[whole[1] : b]
            if TYPED_AFTER.match(rest) or (is_list and rest.lstrip().startswith(",")):
                return whole[0]
        return [Piece(RUNTIME, a, self.text[a:b].strip())]

    def drawn(self, i):
        while i and self.kind[i - 1] == ts.CODE and i - 1 in self.opened_by:
            i = self.opened_by[i - 1]
        pieces = []
        while i < len(self.text):
            if self.kind[i] == ts.TEXT:
                j = i
                while j < len(self.text) and self.kind[j] == ts.TEXT:
                    j += 1
                at = i
                for part in re.split(r"(\s*\n\s*)", self.text[i:j]):
                    pieces.append(Piece(" " if JSX_BREAK.fullmatch(part) else part, at, None))
                    at += len(part)
                i = j
            elif self.code[i] == "{":
                end = self.scan.code(i + 1, close=True)
                pieces += self.inside(i + 1, end - 1, frozenset())
                i = end
            else:
                break
        return pieces, i

    def texts(self):
        found, taken, drawn_to = [], set(), 0

        def keep(pieces, at):
            if at in self.constant_starts:
                pieces = [p._replace(text=p.text.replace(RUNTIME, UNREAD)) for p in pieces]
            found.append(pieces)

        spans = [(0, len(self.text))]
        while spans:
            i, end = spans.pop()
            while i < end:
                k = self.kind[i]
                if k == ts.STRING and self.text[i] in "'\"`":
                    pieces, past, holes = self.literal(i, frozenset())
                    if i not in taken:
                        whole = self.joined(i)
                        taken.update(whole[2])
                        keep(whole[0], i)
                    if self.path_after(past)[2] != past:
                        found.append(pieces)
                    spans += holes
                    i = past
                    continue
                if k == ts.TEXT and i >= drawn_to:
                    pieces, drawn_to = self.drawn(i)
                    found.append(pieces)
                m = ts.IDENT.match(self.code, i) if k == ts.CODE else None
                if not m:
                    i += 1
                    continue
                after = self.past_blank(self.path_after(m.end())[2])
                if i not in taken and self.code[i - 1 : i] != "." and self.code[after : after + 1] == "+":
                    whole = self.joined(i)
                    if whole and len(whole[2]) > 1:
                        taken.update(whole[2])
                        keep(whole[0], i)
                i = m.end()
        return found


class Reader:
    def __init__(self, read):
        self.read = read
        self.sources = {}
        self.values = {}

    def source(self, path):
        path = os.path.normpath(path)
        if path not in self.sources:
            self.sources[path] = Source(self, path, self.read(path))
        return self.sources[path]

    def beside(self, path, spec):
        if not spec.startswith("."):
            return None
        at = os.path.normpath(os.path.join(os.path.dirname(path), spec))
        stem = re.sub(r"\.jsx?$", "", at)
        for named in (at, stem + ".ts", stem + ".tsx", os.path.join(at, "index.ts"), os.path.join(at, "index.tsx")):
            if named.endswith(ts.SOURCE) and os.path.isfile(named):
                return self.source(named)
        return None
