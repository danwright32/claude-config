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
Declared = namedtuple("Declared", "word at after scope")

NAME = r"[A-Za-z_$][\w$]*"
DECLARES = re.compile(rf"(?<![\w$.])(?<![\w$]as )(?:(const|let|var)(?=\s*[\[{{]|\s+[A-Za-z_$])|(enum|function|class)\s+({NAME}))")
OPENS_OR_COMMA = re.compile(r"[,(\[{]")
KEYED = re.compile(rf"\s*(?:{NAME})?\s*:")
MODIFIER = re.compile(r"(?:public|private|protected|readonly|override)\s+(?=[A-Za-z_$])")
LONE_PARAMETER = re.compile(rf"(?<![\w$.])({NAME})\s*=>")
STARTS_PARAMETERS = re.compile(rf"\(\s*(?:\)|\.\.\.|[{{\[]|{NAME}\s*[?:,)])")
ANGLE = re.compile(r"=>|[<>;]")
LAST_WORD = re.compile(r"[\w$]+$")
TAKES_A_BLOCK = {"if", "while", "for", "await", "switch", "with"}
NO_NAME = ts.EXPRESSION_KEYWORDS | {"async", "default"}
TYPE_WORDS = {"keyof", "typeof", "readonly", "unique", "infer", "asserts", "is", "extends", "new"}
ASSIGNED = re.compile(r"\s*(?::[^=;]*)?=(?![=>])")
IMPORTS = re.compile(r"""(?<![\w$.])import\s+(?!type\b)([^;'"]*?)\s*from\s*(['"])([^'"\n]+)\2""")
EXPORTS_NAMES = re.compile(r"""(?<![\w$.])export\s*\{([^}]*)\}(?:\s*from\s*(['"])([^'"\n]+)\2)?""")
EXPORTS_ALL = re.compile(r"""(?<![\w$.])export\s*\*\s*from\s*(['"])([^'"\n]+)\1""")
MEMBER = re.compile(rf"(?:\?\.|\.)({NAME})")
MEMBER_NAME = re.compile(rf"\??\.\s*#?{NAME}")
TIMES = re.compile(r"(?:\*\*?|/|%)(?!=)")
PREFIX_WORDS = {"await", "typeof", "void", "delete", "new"}
TYPED_AFTER = re.compile(r"\s*(?:(?:as|satisfies)\b[^?:+(,]*)?$")
JSX_BREAK = re.compile(r"\s*\n\s*")


def value_of(pieces):
    return "".join(p.text for p in pieces)


def _names_in(clause):
    for part in clause.split(","):
        part = part.strip()
        if part and not re.match(r"type\s", part):
            named = re.split(r"\s+as\s+", part)
            yield named[0], named[-1]


class Source:
    def __init__(self, reader, path, text):
        self.reader = reader
        self.path = path
        self.text = text
        self.scan = ts.Scan(text, ts.is_jsx(path))
        self.scan.code(0)
        self.kind = self.scan.kind
        self.code = "".join(c if self.kind[i] == ts.CODE else " " for i, c in enumerate(text))
        self.uncommented = "".join(" " if self.kind[i] == ts.COMMENT else c for i, c in enumerate(text))
        self._read_blocks()
        self.declared = {}
        self.constant_starts = set()
        self._read_declarations()
        self._read_parameters()
        self._read_imports()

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

    def _parts(self, a, b):
        i = a
        while True:
            m = OPENS_OR_COMMA.search(self.code, i, b)
            if not m:
                yield a, b
                return
            if m.group() == ",":
                yield a, m.start()
                a = i = m.end()
            else:
                i = min(self.closed_by.get(m.start(), b), b)

    def _bound(self, a, b):
        i = self.past_blank(a)
        if self.code.startswith("...", i):
            i = self.past_blank(i + 3)
        m = MODIFIER.match(self.code, i, b)
        while m:
            i = m.end()
            m = MODIFIER.match(self.code, i, b)
        if i >= b:
            return
        if self.code[i] in "[{":
            for p, q in self._parts(i + 1, self.closed_by.get(i, b + 1) - 1):
                if self.code[i] == "{":
                    p = self.past_blank(p)
                    computed = self.closed_by.get(p, q) if self.code[p : p + 1] == "[" else p
                    key = KEYED.match(self.code, computed, q)
                    p = key.end() if key else p
                yield from self._bound(p, q)
            return
        m = ts.IDENT.match(self.code, i, b)
        if m:
            yield i, m.group()

    def _before(self, i):
        i -= 1
        while i >= 0 and (self.kind[i] == ts.COMMENT or (self.kind[i] == ts.CODE and self.text[i].isspace())):
            i -= 1
        return i

    def _word_before(self, i):
        b = self._before(i) + 1
        m = LAST_WORD.search(self.code, max(0, b - 40), b)
        return m.group() if m else ""

    def _statement_end(self, i):
        end = ts.statement_end(self.code, i, self.kind)
        return len(self.code) if end is None else end

    def _body_end(self, i):
        i = self.past_blank(i)
        if self.code[i : i + 1] == "{":
            return self.closed_by.get(i, len(self.code))
        return next(self._parts(i, self._statement_end(i)))[1]

    def _declare(self, word, name, at, after, scope):
        self.declared.setdefault(name, []).append(Declared(word, at, after, scope))

    def _read_declarations(self):
        for m in DECLARES.finditer(self.code):
            opened = self._before(m.start())
            blocks = self.blocks_at(m.start())
            if self.code[opened : opened + 1] == "(" and self._word_before(opened) in ("for", "await"):
                scope = (opened, self._body_end(self.closed_by.get(opened, len(self.code))))
            else:
                scope = (blocks[-1], self.closed_by.get(blocks[-1], len(self.code))) if blocks else None
            if m.group(2):
                self._declare(m.group(2), m.group(3), m.start(), None, scope)
            else:
                self._read_list(m.group(1), m.end(), scope)

    def _read_list(self, word, a, scope):
        end = self._statement_end(self.past_blank(a))
        for n, (p, q) in enumerate(self._parts(a, end)):
            p = self.past_blank(p)
            if self.code[p : p + 1] in ("[", "{"):
                for at, name in self._bound(p, q):
                    self._declare(word, name, at, None, scope)
                continue
            m = ts.IDENT.match(self.code, p, q)
            if not m:
                continue
            assigned = ASSIGNED.match(self.code, m.end(), end) if word == "const" else None
            if n and word == "const" and not assigned:
                continue
            after = assigned.end() if assigned else None
            self._declare(word, m.group(), p, after, scope)
            if after is not None and scope is None:
                self.constant_starts.add(self.past_blank(after))

    def _read_parameters(self):
        for a, end in self.closed_by.items():
            body_end = self._function_end(a, end) if self.code[a] == "(" else None
            if body_end is not None:
                for p, q in self._parts(a + 1, end - 1):
                    for at, name in self._bound(p, q):
                        self._declare("parameter", name, at, None, (a, body_end))
        for m in LONE_PARAMETER.finditer(self.code):
            self._declare("parameter", m.group(1), m.start(), None, (m.start(), self._body_end(m.end())))

    def _function_end(self, a, end):
        after = self.past_blank(end)
        if self.code.startswith("=>", after):
            return self._body_end(after + 2)
        before, word = self._before(a), self._word_before(a)
        if word in TAKES_A_BLOCK or before < 0:
            return None
        mark = self.code[before]
        is_named = bool(word) and word not in NO_NAME or mark in "]>*" or self.kind[before] == ts.STRING
        if self.code[after : after + 1] == "{":
            return self.closed_by.get(after, len(self.code)) if is_named else None
        if self.code[after : after + 1] == ":" and mark != "?":
            return self._typed_body_end(after + 1, is_named, not is_named or mark == ">")
        return None

    def _typed_body_end(self, i, is_method, is_arrow):
        is_due, is_function_type = True, False
        while True:
            i = self.past_blank(i)
            if i >= len(self.code):
                return None
            c = self.code[i]
            if self.kind[i] == ts.STRING and is_due:
                while i < len(self.code) and self.kind[i] == ts.STRING:
                    i += 1
                is_due = False
            elif self.code.startswith("=>", i):
                if not is_function_type:
                    return self._body_end(i + 2) if is_arrow else None
                i += 2
                is_due, is_function_type = True, False
            elif c == "{" and not is_due:
                return self.closed_by.get(i, len(self.code)) if is_method else None
            elif c == "[" or (c in "({" and is_due):
                is_function_type = bool(STARTS_PARAMETERS.match(self.code, i))
                i = self.closed_by.get(i, len(self.code))
                is_due = False
            elif c in "|&.":
                i += 1
                is_due, is_function_type = True, False
            elif c == "<":
                i = self._past_angles(i)
            else:
                m = ts.IDENT.match(self.code, i)
                if not m or not (is_due or m.group() in ("is", "extends")):
                    return None
                i = m.end()
                is_due, is_function_type = m.group() in TYPE_WORDS, False

    def _past_angles(self, i):
        depth = 0
        for m in ANGLE.finditer(self.code, i):
            if m.group() == ";":
                break
            depth += {"<": 1, ">": -1}.get(m.group(), 0)
            if depth == 0:
                return m.end()
        return len(self.code)

    def _in_code(self, pattern):
        at = 0
        while True:
            m = pattern.search(self.uncommented, at)
            if not m:
                return
            is_code = self.kind[m.start()] == ts.CODE
            if is_code:
                yield m
            at = m.end() if is_code else m.start() + 1

    def _read_imports(self):
        self.imported, self.handed_on = {}, {}
        for m in self._in_code(IMPORTS):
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
        for m in self._in_code(EXPORTS_NAMES):
            for own, given in _names_in(m.group(1)):
                self.handed_on[given] = (m.group(3), own)
        self.all_from = [m.group(2) for m in self._in_code(EXPORTS_ALL)]

    def line_of(self, at):
        return self.text.count("\n", 0, at) + 1

    def past_blank(self, i):
        while i < len(self.text) and (self.kind[i] == ts.COMMENT or (self.kind[i] == ts.CODE and self.text[i].isspace())):
            i += 1
        return i

    def declaration(self, name, at):
        near = [d for d in self.declared.get(name, ()) if d.scope is None or (at is not None and d.scope[0] <= at < d.scope[1])]
        return max(near, key=lambda d: -1 if d.scope is None else d.scope[0], default=None)

    def constant(self, name, at, seen):
        d = self.declaration(name, at)
        if d is None:
            return None
        untold = UNREAD if d.scope is None and d.word in ("const", "enum") else RUNTIME
        if d.after is None:
            return untold
        key = (self.path, d.at)
        if key in self.reader.values:
            return self.reader.values[key]
        if key in seen:
            return untold
        value = value_of(self.inside(d.after, self._statement_end(d.after), seen | {key}, is_list=True))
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
            d = self.declaration(name, at)
            return UNREAD if d.scope is None and d.word in ("const", "enum") else RUNTIME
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
            out.append(Piece(ts.js_text(f"'{m.group()}'"), m.start(), None))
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
            if not self._adds(j):
                return pieces, end, starts
            j = self.past_blank(j + 1)
            starts.append(j)
            more = self.operand(j, seen)
            if more and self._adds(self.past_blank(more[1])):
                pieces, end = pieces + more[0], more[1]
                continue
            whole_end = self._operand_end(j)
            if more is None or more[1] < whole_end:
                more = [Piece(RUNTIME, j, self.text[j : max(whole_end, j + 1)])], whole_end
            pieces, end = pieces + more[0], more[1]

    def _adds(self, i):
        return self.code[i : i + 1] == "+" and self.code[i + 1 : i + 2] not in ("+", "=")

    def _operand_end(self, i):
        end, is_due = i, True
        while True:
            start = self.past_blank(end)
            if start >= len(self.code):
                return end
            c, kind = self.code[start], self.kind[start]
            past = None
            if is_due:
                m = ts.IDENT.match(self.code, start) or ts.NUMBER.match(self.code, start)
                if c in "!~+-" or (m and m.group() in PREFIX_WORDS):
                    end = m.end() if m else start + 1
                    continue
                if kind == ts.STRING:
                    past = self.scan.template(start) if self.text[start] == "`" else self.scan.string(start)
                elif kind == ts.REGEX:
                    past = self.scan.regex(start)
                elif c in "([{":
                    past = self.closed_by.get(start)
                elif m and m.group() not in ts.EXPRESSION_KEYWORDS:
                    past = m.end()
                is_due = False
            else:
                is_beside = "\n" not in self.text[end:start]
                m = MEMBER_NAME.match(self.code, start)
                times = TIMES.match(self.code, start)
                if m:
                    past = m.end()
                elif times:
                    past, is_due = times.end(), True
                elif c == "?" and self.code[start + 1 : start + 3] in (".(", ".["):
                    past = self.closed_by.get(start + 2)
                elif not is_beside:
                    return end
                elif c in "([":
                    past = self.closed_by.get(start)
                elif kind == ts.STRING and self.text[start] == "`":
                    past = self.scan.template(start)
                elif self.code.startswith(("++", "--"), start):
                    past = start + 2
                elif c == "!" and self.code[start + 1 : start + 2] != "=":
                    past = start + 1
                elif c == "<":
                    typed = self._past_angles(start)
                    past = typed if self.text[typed : typed + 1] in ("(", "`") else None
            if past is None:
                return end
            end = past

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
