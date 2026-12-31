import importlib.util
import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from python_c_programs import ENDS, _on_comment_line, word

_spec = importlib.util.spec_from_file_location("shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py"))
_shell_words = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_shell_words)

DEPTH = 40
SHELL_NAMES = rb"bash|sh|zsh|dash|ksh"
GAP = rb"(?:[ \t]|\\\n)+"
OPTION = rb"(?:" + GAP + rb"(?:-(?:[A-Za-z]*o|[WX])" + GAP + rb"[\w:]+|-[A-Za-z0-9][\w:=.,/-]*|--[a-z][\w-]*(?:=[^ \t\n]*)?))*?"
GLUED = rb"(?=['\"][^'\")\]};,|&.:*])"
BLANKS = (b" ", b"\t", b"\n")
SPACE = rb"(?:[ \t]+(?:\\\n[ \t]*)?|" + GLUED + rb")"
EVAL = GAP + rb"-[A-Za-z0-9]*[eE]" + SPACE
FILTERS = (b"awk", b"jq", b"sed")
HANDED = [(name, before, re.compile(name + rest)) for name, before, rest in (
    (b"python", (b"",), rb"3?(?:\.\d+)?\"?" + OPTION + GAP + rb"-[A-Za-z]*c" + SPACE),
    (b"sh", (b"ba", b"da", b"z", b"k", b""), rb"\"?" + OPTION + GAP + rb"-[A-Za-z]*c[A-Za-z]*" + SPACE),
    (b"perl", (b"",), rb"\"?" + OPTION + EVAL),
    (b"ruby", (b"",), rb"\"?" + OPTION + EVAL),
    (b"osascript", (b"",), rb"\"?" + OPTION + EVAL),
    (b"node", (b"",), rb"\"?" + OPTION + GAP + rb"(?:-e|-p|-pe|--eval|--print)" + SPACE),
    (b"bun", (b"",), rb"\"?" + OPTION + GAP + rb"(?:-e|-p|-pe|--eval|--print)" + SPACE),
    (b"deno", (b"",), GAP + rb"eval" + SPACE),
    (b"awk", (b"g", b""), rb"(?=[ \t])"),
    (b"jq", (b"",), rb"(?=[ \t])"),
    (b"sed", (b"",), rb"(?=[ \t])"),
)]
BETWEEN = re.compile(rb"(?:[ \t]|\\\n)*")
LATER = re.compile(rb"(?:" + GAP + rb"-[A-Za-z0-9]+(?:[ \t]+(?:''|\"\"))?)*?" + GAP + rb"-[A-Za-z0-9]*[eE](?:" + GAP + rb"|" + GLUED + rb")")
MANY = (b"perl", b"ruby", b"osascript", b"sed")
SUFFIX = re.compile(rb"(?:\.[\w.-]*)?\Z")
HANDED_BY_VARIABLE = re.compile(rb"\$(?:[A-Za-z_]\w*|\{[A-Za-z_]\w*[^}\n]{0,200}\})\"?" + OPTION + GAP + rb"-(?:(?!exec\b)[abefhiklmnprstuvxBCEHPTdIOqS]*c|e)" + SPACE)
FILTER_TAKES = {b"-F": 1, b"-v": 1, b"--arg": 2, b"--argjson": 2, b"--slurpfile": 2, b"--rawfile": 2, b"--indent": 1, b"-L": 1}
FILTER_FROM_FILE = (b"-f", b"--from-file")
PROGRAM_BEHIND_E = {b"awk": re.compile(rb"-[bcCghMnNOPrsStV]*e" + GLUED), b"sed": re.compile(rb"-[Eanrsuz]*e" + GLUED)}
STEP_WINDOW = 8192
UNTOLD = -1
BEFORE_A_NAME = re.compile(rb"[\w.-]")
SHELL_GIVEN = re.compile(rb"(?<![A-Za-z0-9_])([A-Za-z_]\w*)(\+?)=(?!=)")
SHELL_READ = re.compile(rb"\b(?:read|for)[ \t][^\n;|&]*")
READ_INTO = re.compile(rb"(?<![A-Za-z0-9_])([A-Za-z_]\w*)[ \t]*(?=<<)")
CODE_GIVEN = re.compile(rb"^[ \t]*(?:export[ \t]+)?(?:(?:const|let|var)[ \t]+)?([A-Za-z_$][\w$]*)(?:[ \t]*:[^=\n]{1,80})?[ \t]*=(?![=>])[ \t]*", re.M)
CLOSING_SINGLE = re.compile(rb"[^']*'")
CLOSING_ESCAPED = re.compile(rb"(?:[^'\\]|\\.)*'", re.S)
CLOSING_DOUBLE = re.compile(rb'(?:[^"\\]|\\.)*"', re.S)
UNQUOTED = re.compile(rb"\\[^\"]|.(?:[^'\"\\ \t\n;|&()<>$]|\$(?![('])|\\[^\"])*", re.S)
SHORT_EXPANSION = re.compile(rb"\$[?#!$0-]")
NAMED = re.compile(rb"\$(?:([A-Za-z_]\w*)|\{([A-Za-z_]\w*)\})")
GIVEN_BY_CAT = re.compile(rb"\"?\$\([ \t]*cat[ \t]*(?=<<)")

CODE = (".py", ".ts", ".tsx", ".js", ".mjs", ".cjs")
CODE_HANDED = re.compile(
    rb"(?:(?P<q>['\"`])(?:[^'\"`\s]*/)?(?P<who>python3?|" + SHELL_NAMES + rb"|perl|ruby|osascript|node|bun)(?P=q)|(?P<exe>sys\.executable|process\.execPath))"
    rb"\s*,\s*\[?\s*(?:['\"]-[^'\"\s]*['\"]\s*,\s*)*?['\"](?:-[A-Za-z]*[ce]|-p|--eval|--print)['\"]\s*,\s*")
FILE_WORD = re.compile(rb"[\w.-]+")
IMPORTED = re.compile(rb"^[ \t]*(?:from|import)[ \t]+([\w.]+)|(?:from|require\()\s*['\"]([^'\"\n]+)['\"]", re.M)
SPACE_AND_COMMENTS = re.compile(rb"(?:\s+|(?:#|//)[^\n]*)*")
PROGRAM_NAME = re.compile(rb"\w+(?:\.\d+)?")
CODE_FLAG = re.compile(rb"-(?:[A-Za-z]*[ce]|p|-eval|-print)['\"]\s*,")
CODE_BEFORE_FLAG, CODE_AFTER_FLAG = 400, 200
CODE_COMMENT = re.compile(rb"\s*(?:#|//)")
CODE_END = b",)]};"


class Size:
    def __init__(self, n, why=None):
        self.n, self.why = n, why

    def plus(self, other):
        return Size(self.n + other.n, self.why or other.why)


def largest(sizes):
    return Size(max(s.n for s in sizes), next((s.why for s in sizes if s.why), None))


def opens_a_string(b, at):
    if b[at - 1:at] in BLANKS or b[at + 1:at + 2] not in BLANKS:
        return True
    quote, i = None, b.rfind(b"\n", 0, at) + 1
    while i < at:
        c = b[i:i + 1]
        if c == b"\\" and quote != b"'":
            i += 1
        elif c == quote:
            quote = None
        elif quote is None and c in (b"'", b'"'):
            quote = c
        i += 1
    return quote is None


def stepped_over(b, i):
    end = word(b, i)[1]
    if b[end:end + 1] not in (b"(", b"<", b">") and b"`" not in b[i:end] and b"$(" not in b[i:end]:
        return end
    s = b[i:i + STEP_WINDOW].decode("latin-1", errors="strict")
    past = _shell_words._word_end(s, 0, s + "\n")
    if past is None or past >= len(s) and i + STEP_WINDOW < len(b):
        return None
    return i + past


def heredoc_at(b, i):
    end = b.find(b"\n", i)
    opened = _shell_words.heredoc_openers(b[i:end].decode("latin-1", "replace"))[:1] if end >= 0 else None
    if not opened or opened[0][0] != 0:
        return None
    _, tag, tabs, quoted, _ = opened[0]
    return end + 1, tag.encode("latin-1", "replace"), tabs, quoted


def heredoc_body(b, start, tag, tabs):
    close = re.compile(rb"^" + (rb"\t*" if tabs else rb"") + re.escape(tag) + rb"[ \t]*\)?\"?[ \t]*(?:\)|\"|;|$)", re.M).search(b, start)
    return b[start:close.start()] if close else None


class Tree:
    def __init__(self, files):
        self.files, self.found = files, {}
        self.shell, self.code, self.named = {}, {}, {}
        for path, b in files.items():
            for m in CODE_GIVEN.finditer(b):
                self.code.setdefault(m.group(1), {}).setdefault(path, []).append(("given", m.end()))
            if path.endswith(CODE):
                continue
            for m in SHELL_GIVEN.finditer(b):
                before = b[m.start() - 1:m.start()]
                if m.start() and before not in b" \t\n;&|({\"'" or _on_comment_line(b, m.start()):
                    continue
                self.shell.setdefault(m.group(1), {}).setdefault(path, []).append(("added" if m.group(2) else "given", m.end()))
            for m in SHELL_READ.finditer(b):
                if _on_comment_line(b, m.start()):
                    continue
                into = READ_INTO.search(b, m.start(), b.find(b"\n", m.end()) + 1) if b.startswith(b"read", m.start()) else None
                held = heredoc_at(b, into.end()) if into else None
                if held:
                    self.shell.setdefault(into.group(1), {}).setdefault(path, []).append(("heredoc", held))
                    continue
                for name in re.findall(rb"[A-Za-z_]\w*", m.group().split(b" in ")[0].split(b"<")[0])[1:]:
                    self.shell.setdefault(name, {}).setdefault(path, []).append(("running", None))

    def value(self, path, name, depth, code):
        key = (path, name, code)
        if key in self.found:
            return self.found[key]
        shown = name.decode("ascii", "replace")
        if depth <= 0:
            return Size(0, "%s is made from too many others in turn to follow" % shown)
        self.found[key] = Size(0, "%s is made from itself" % shown)
        given = (self.code if code else self.shell).get(name, {})
        sizes = [self.given(at, name, how, where, depth, code) for at in self.givers(path, given) for how, where in given[at]]
        if not sizes:
            size = Size(0, "%s is given no value in this file or one it names" % shown)
        else:
            size = largest([s for how, s in sizes if how != "added"] or [Size(0)])
            for how, s in sizes:
                if how == "added":
                    size = size.plus(s).plus(Size(0, "%s is added to as the file runs" % shown))
        self.found[key] = size
        return size

    def givers(self, path, given):
        if path in given:
            return [path]
        if path not in self.named:
            self.named[path] = self.names(path)
        return [at for at in given if self.named[path] & self.called(at)]

    def called(self, at):
        name = os.path.basename(at).encode(errors="surrogateescape")
        stem, ending = os.path.splitext(name)
        return {name, b"import " + stem} if ending.decode(errors="replace") in CODE else {name}

    def names(self, path):
        b = self.files[path]
        words = {w.rstrip(b".") for w in FILE_WORD.findall(b)}
        if path.endswith(CODE):
            words |= {b"import " + re.split(rb"[./]", (m.group(1) or m.group(2)).rstrip(b"."))[-1] for m in IMPORTED.finditer(b)}
        return words

    def given(self, path, name, how, where, depth, code):
        if how == "running":
            return how, Size(0, "%s is read or looped over as the file runs" % name.decode("ascii", "replace"))
        if how == "heredoc":
            return how, self.heredoc(path, where, depth)
        return how, self.code_expression(path, where, depth) if code else self.shell_word(path, where, depth)

    def heredoc(self, path, opened, depth):
        start, tag, tabs, quoted = opened
        body = heredoc_body(self.files[path], start, tag, tabs)
        if body is None:
            return Size(0, "a here document whose end was not found")
        return Size(len(body)) if quoted else self.expanded(path, body, depth)

    def expanded(self, path, text, depth):
        text = re.sub(rb"\\.", b"__", text, flags=re.S)
        text = SHORT_EXPANSION.sub(b"__________", text)
        size = Size(len(text))
        for m in NAMED.finditer(text):
            size = size.plus(self.value(path, m.group(1) or m.group(2), depth - 1, False))
        rest = NAMED.sub(b"", text)
        if b"$(" in rest or b"`" in rest:
            size = size.plus(Size(0, "part of it is what a command prints"))
        elif re.search(rb"\$[\w{@*]", rest):
            size = size.plus(Size(0, "part of it is an argument or a worked out value"))
        return size

    def shell_word(self, path, i, depth):
        b = self.files[path]
        m = GIVEN_BY_CAT.match(b, i)
        opened = heredoc_at(b, m.end()) if m else None
        if opened:
            return self.heredoc(path, opened, depth)
        unclosed = Size(0, "its quote never closes")
        if b.startswith(b'\\"', i):
            end = b.find(b'\\"', i + 2)
            return unclosed if end < 0 else self.expanded(path, b[i + 2:end], depth)
        size, k = Size(0), i
        while k < len(b):
            c = b[k:k + 1]
            if c == b"'" or b.startswith(b"$'", k):
                start = b.index(b"'", k) + 1
                end = CLOSING_ESCAPED.match(b, start) if c == b"$" else CLOSING_SINGLE.match(b, start)
                if not end:
                    return unclosed
                size, k = size.plus(Size(end.end() - start - 1)), end.end()
            elif c == b'"':
                end = CLOSING_DOUBLE.match(b, k + 1)
                if not end:
                    return unclosed
                size, k = size.plus(self.expanded(path, b[k + 1:end.end() - 1], depth)), end.end()
            elif b.startswith(b"$(", k):
                return size.plus(Size(0, "part of it is what a command prints"))
            elif c in ENDS or b.startswith(b'\\"', k):
                break
            else:
                end = UNQUOTED.match(b, k).end()
                size, k = size.plus(self.expanded(path, b[k:end], depth)), end
        return size

    def literal(self, b, i):
        m = re.compile(rb"([rRbBuUfF]{0,2})('''|\"\"\"|['\"`])").match(b, i)
        if not m:
            return None
        quote, k = m.group(2), m.end()
        while k < len(b) and not b.startswith(quote, k):
            k += 2 if b[k:k + 1] == b"\\" else 1
        if k >= len(b):
            return None
        text = b[m.end():k]
        worked = (b"f" in m.group(1).lower() and b"{" in text) or (quote == b"`" and b"${" in text)
        return m.end(), k, k + len(quote), worked

    def bracket_end(self, b, i):
        depth, k = 0, i
        while k < len(b):
            lit = self.literal(b, k) if b[k:k + 1] in (b"'", b'"', b"`") else None
            if lit:
                k = lit[2]
                continue
            if b[k:k + 1] in (b"[", b"("):
                depth += 1
            elif b[k:k + 1] in (b"]", b")"):
                depth -= 1
                if depth == 0:
                    return k + 1
            k += 1
        return None

    def code_expression(self, path, i, depth):
        b, size = self.files[path], Size(0)
        while True:
            i = SPACE_AND_COMMENTS.match(b, i).end()
            lit = self.literal(b, i)
            if lit:
                size = size.plus(Size(lit[1] - lit[0], "part of it is worked out as the file runs" if lit[3] else None))
                i = lit[2]
            elif b[i:i + 1] == b"[":
                end = self.bracket_end(b, i)
                joined = re.compile(rb"\s*\.join\(\s*(['\"]).{0,4}?\1\s*\)").match(b, end) if end else None
                if not joined:
                    return size.plus(Size(0, "it is worked out as the file runs"))
                inner = b[i:end]
                named = re.search(rb"(?:^\[|[,(])\s*(?:\.\.\.)?[A-Za-z_]\w*|\$\{", re.sub(rb"'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\"", b"''", inner))
                size = size.plus(Size(len(inner), "part of it is worked out as the file runs" if named else None))
                i = joined.end()
            else:
                m = re.compile(rb"\(?((?:\w+\.)*)([A-Za-z_$][\w$]*)(?![\w$(\[])").match(b, i)
                if not m:
                    return size.plus(Size(0, "it is worked out as the file runs"))
                size = size.plus(self.value(path, m.group(2), depth - 1, True))
                i = m.end()
            m = SPACE_AND_COMMENTS.match(b, i)
            nxt = b[m.end():m.end() + 1]
            if nxt == b"+":
                i = m.end() + 1
                continue
            if self.literal(b, m.end()):
                i = m.end()
                continue
            if nxt == b"" or nxt in CODE_END or b"\n" in m.group() and nxt != b".":
                return size
            if re.compile(rb"as const\b").match(b, m.end()):
                return size
            return size.plus(Size(0, "it is worked out as the file runs"))

    def filter_program(self, b, i, name):
        while True:
            m = re.compile(GAP).match(b, i)
            if not m:
                return None
            i = m.end()
            text, end = word(b, i)
            if text is None or end == i:
                return None
            if text in FILTER_FROM_FILE:
                return None
            if text == b"-e" and name in PROGRAM_BEHIND_E:
                return BETWEEN.match(b, end).end()
            glued = name in PROGRAM_BEHIND_E and PROGRAM_BEHIND_E[name].match(b, i)
            if glued and opens_a_string(b, glued.end()):
                return glued.end()
            if not text.startswith(b"-"):
                return i
            end = stepped_over(b, i)
            if end is None:
                return UNTOLD
            if re.match(rb"-[A-Za-z]*i\Z", text):
                gap = re.compile(GAP).match(b, end)
                suffix, past = word(b, gap.end()) if gap else (None, end)
                if suffix is not None and past > gap.end() and (name == b"awk" or SUFFIX.match(suffix)):
                    end = past
            for _ in range(FILTER_TAKES.get(text, 0)):
                end = stepped_over(b, BETWEEN.match(b, end).end())
                if end is None:
                    return UNTOLD
            i = end

    def later(self, b, at, start):
        found = [(start, at)]
        while True:
            m = LATER.match(b, word(b, at)[1])
            if not m or not opens_a_string(b, m.end()):
                return found
            at = m.end()
            found.append((m.start() + len(m.group().rstrip(b" \t\\\n")) - 1, at))

    def shell_calls(self, b):
        calls = []
        for name, befores, rx in HANDED:
            for m in rx.finditer(b):
                before = next(p for p in befores if b.endswith(p, 0, m.start()))
                start = m.start() - len(before)
                if start and BEFORE_A_NAME.match(b, start - 1) or _on_comment_line(b, start):
                    continue
                at = self.filter_program(b, m.end(), name) if name in FILTERS else m.end() if opens_a_string(b, m.end()) else None
                if at is not None:
                    who = PROGRAM_NAME.match(b, start).group().decode("ascii", "replace")
                    calls += [(flag, who, begins) for flag, begins in (self.later(b, at, start) if name in MANY and at != UNTOLD else [(start, at)])]
        begun = {begins for _, _, begins in calls}
        for m in HANDED_BY_VARIABLE.finditer(b):
            if m.end() not in begun and opens_a_string(b, m.end()) and not _on_comment_line(b, m.start()):
                calls.append((m.start(), m.group().split()[0].decode("ascii", "replace"), m.end()))
        return sorted(calls)

    def code_calls(self, b, hash_comments):
        calls = {}
        for flag in CODE_FLAG.finditer(b):
            for m in CODE_HANDED.finditer(b, max(0, flag.start() - CODE_BEFORE_FLAG), flag.end() + CODE_AFTER_FLAG):
                line = b.rfind(b"\n", 0, m.start()) + 1
                if b[line:m.start()].lstrip().startswith(b"//") or hash_comments and CODE_COMMENT.match(b, line):
                    continue
                calls[m.start()] = ((m.group("who") or m.group("exe")).decode("ascii", "replace"), m.end())
        return [(start, who, at) for start, (who, at) in sorted(calls.items())]

    def handed(self, path):
        b, is_code = self.files[path], path.endswith(CODE)
        for start, who, at in self.code_calls(b, not is_code or path.endswith(".py")):
            yield b.count(b"\n", 0, start) + 1, who, self.code_expression(path, at, DEPTH)
        if not is_code:
            for start, who, at in self.shell_calls(b):
                yield b.count(b"\n", 0, start) + 1, who, Size(0, "an option before it cannot be read to its end") if at == UNTOLD else self.shell_word(path, at, DEPTH)


def main(argv):
    root, listing, limit = argv[1], argv[2], int(argv[3])
    files = {}
    with open(listing, encoding="utf-8", errors="surrogateescape") as f:
        paths = [p for p in f.read().split("\n") if p]
    for rel in paths:
        try:
            with open(os.path.join(root, rel), "rb") as f:
                b = f.read()
        except IsADirectoryError:
            continue
        except OSError as e:
            print("UNREAD %s: %s" % (rel, e.strerror or e))
            continue
        first = b[:200].split(b"\n", 1)[0]
        if not (rel.endswith(CODE + (".sh", ".bash", ".zsh", ".yml", ".yaml")) or first.startswith(b"#!") and re.search(SHELL_NAMES, first)):
            continue
        files[rel] = b
    tree = Tree(files)
    programs = most = unmeasured = 0
    where = "none"
    for path in files:
        for line, who, size in tree.handed(path):
            programs += 1
            if size.n > most:
                most, where = size.n, "%s:%d" % (path, line)
            if size.n > limit:
                print("OVER %s:%d: %s is handed a program of %d bytes as one argument, over the %d this allows"
                      " (Linux refuses 131072 or more): hand it over in a file, on standard input or on a descriptor" % (path, line, who, size.n, limit))
            elif size.why:
                unmeasured += 1
                print("UNMEASURED %s:%d: %s: %s" % (path, line, who, size.why))
    print("READ files=%d programs=%d largest=%d at=%s unmeasured=%d" % (len(files), programs, most, where, unmeasured))
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
