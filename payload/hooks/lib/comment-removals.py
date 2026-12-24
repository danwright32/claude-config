#!/usr/bin/env python3
import ast
import io
import re
import sys
import tokenize

USAGE = """usage: comment-removals.py candidates < a diff of several files
       comment-removals.py check <path> < that file's diff with the whole file as context

candidates prints, one a line, each path whose diff removes lines and adds none.
check exits 0 only when every removed line is a whole comment line or a blank line that the file's
own language reads as one, and 1 for anything else, anything it is unsure of included."""

REFUSED_HEADERS = (
    "rename from ", "rename to ", "copy from ", "copy to ", "old mode ", "new mode ",
    "new file mode ", "deleted file mode ", "similarity index ", "dissimilarity index ",
    "Binary files ", "GIT binary patch",
)
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
DIRECTIVE = re.compile(
    r"#!|-\*-|\bcoding[:=]|/\*!"
    r"|\b(?:noqa|nosec|nosemgrep|nosonar|nolint|noinspection|skipcq)\b"
    r"|\b(?:type|pylint|pyright|mypy|ruff|flake8|fmt|yapf|isort|pytype|pyre|cython|distutils|autopep8"
    r"|bandit|semgrep|pragma|coverage|codespell|cspell|spell-checker|gitleaks|trufflehog|checkov|tfsec"
    r"|snyk|codeql|lgtm|sonar|swiftlint|swiftformat|sourcery|periphery|shellcheck|jscpd|oxlint|tslint"
    r"|jshint|jslint|stylelint|eslint|prettier|biome|rome|deno|dprint|istanbul|webpack\w*|turbopack\w*"
    r"|sourceMappingURL|sourceURL|swift-tools-version|clang-format|clang-tidy)\s*[:=\[-]"
    r"|\b(?:eslint|shellcheck|istanbul|c8|v8|swiftlint|swiftformat|sourcery|periphery|coverage)\s+\S"
    r"|\b(?:ignore|disable|enable|expect-error)(?:-next-line|-line|-file|-start|-end|-all|=)"
    r"|[\w.]-ignore\b"
    r"|@(?:ts-|flow\b|noflow\b|jsx|license\b|preserve\b|cc_on\b|vite-)"
    r"|[#@]__[A-Z_]+__|<reference\b|<amd-"
    r"|^\s*(?://+|/\*+|\*)\s*(?:globals?|exported)\s",
    re.I,
)
DOC_TAG = re.compile(r"@[A-Za-z]")
SCRIPT_BLOCK_OPEN = re.compile(r"^# /// [A-Za-z0-9-]+\s*$")
JS = {"js", "jsx", "mjs", "cjs", "ts", "tsx"}
JS_WITH_TAGS = {"js", "jsx", "mjs", "cjs", "tsx"}
JS_CHECKED_DOCS = {"js", "jsx", "mjs", "cjs"}
REGEX_AFTER_WORD = {
    "return", "typeof", "case", "in", "of", "delete", "void", "throw", "new", "do", "else", "yield", "await",
}
CODE, BLOCK, TRIPLE, TEMPLATE, INTERPOLATION = "code", "block", "triple", "template", "interpolation"


def sections(text):
    current = None
    for line in text.split("\n"):
        if line.startswith("diff --git "):
            if current is not None:
                yield current
            current = [line]
        elif current is not None:
            current.append(line)
    if current is not None:
        yield current


def split_section(section):
    for at, line in enumerate(section):
        if line.startswith("@@"):
            return section[:at], section[at:]
    return section, []


def same_path(header):
    old = new = None
    for line in header:
        if any(line.startswith(word) for word in REFUSED_HEADERS):
            return None
        if line.startswith("--- a/"):
            old = line[6:]
        elif line.startswith("+++ b/"):
            new = line[6:]
    return old if old is not None and old == new else None


def candidates(text):
    seen = []
    for section in sections(text):
        header, body = split_section(section)
        path = same_path(header)
        if path is None or path in seen:
            continue
        marks = [line[0] for line in body if line and not line.startswith("@@")]
        if "-" in marks and "+" not in marks:
            seen.append(path)
    return seen


def old_image(text, path):
    found = list(sections(text))
    if len(found) != 1:
        return None
    header, body = split_section(found[0])
    if same_path(header) != path or not body:
        return None
    hunk = HUNK.match(body[0])
    if not hunk or int(hunk.group(1)) != 1:
        return None
    wanted = int(hunk.group(2)) if hunk.group(2) is not None else 1
    lines, removed = [], []
    rest = body[1:]
    if rest and rest[-1] == "":
        rest = rest[:-1]
    for line in rest:
        if line.startswith("\\"):
            continue
        if line.startswith(" "):
            lines.append(line[1:])
        elif line.startswith("-"):
            removed.append(len(lines))
            lines.append(line[1:])
        else:
            return None
    if len(lines) != wanted or not removed:
        return None
    return lines, removed


def python_meaning(lines):
    source = "".join(line + "\n" for line in lines)
    try:
        tree = ast.dump(ast.parse(source))
        tokens = []
        for token in tokenize.generate_tokens(io.StringIO(source).readline):
            if token.type in (tokenize.COMMENT, tokenize.NL):
                continue
            bare = token.type in (tokenize.NEWLINE, tokenize.DEDENT, tokenize.ENDMARKER)
            tokens.append((token.type, "" if bare else token.string))
    except (SyntaxError, ValueError, tokenize.TokenError, RecursionError, MemoryError):
        return None
    return tree, tokens


def python_removes_comments_only(lines, removed):
    for at in removed:
        text = lines[at].strip()
        if text and not text.startswith("#"):
            return False
    opened = None
    for at, line in enumerate(lines):
        if opened is None and SCRIPT_BLOCK_OPEN.match(line):
            opened = at
        elif opened is not None and line.strip() == "# ///":
            if any(opened <= r <= at for r in removed):
                return False
            opened = None
    if opened is not None and any(r >= opened for r in removed):
        return False
    gone = set(removed)
    before = python_meaning(lines)
    after = python_meaning([line for at, line in enumerate(lines) if at not in gone])
    return before is not None and before == after


def closing_quote(line, at, quote):
    at += 1
    while at < len(line):
        if line[at] == "\\":
            at += 2
            continue
        if line[at] == quote:
            return at
        at += 1
    return -1


def regex_end(line, at):
    at += 1
    in_class = False
    while at < len(line):
        char = line[at]
        if char == "\\":
            at += 2
            continue
        if char == "[":
            in_class = True
        elif char == "]":
            in_class = False
        elif char == "/" and not in_class:
            at += 1
            while at < len(line) and line[at].isalpha():
                at += 1
            return at
        at += 1
    return -1


def regex_starts(line, at):
    before = line[:at].rstrip()
    if not before:
        return True
    word = re.search(r"[A-Za-z_$][\w$]*$", before)
    if word:
        return word.group(0) in REGEX_AFTER_WORD
    return before[-1] not in ")]}\"'`0123456789"


class Unsure(Exception):
    pass


def read_slash_line(line, state, depth, swift, tags):
    code = False
    at = 0
    size = len(line)
    while at < size:
        char = line[at]
        two = line[at:at + 2]
        if state == BLOCK:
            if swift and two == "/*":
                depth += 1
                at += 2
            elif two == "*/":
                depth -= 1
                at += 2
                if depth == 0:
                    state = CODE
            else:
                at += 1
            continue
        if state == TRIPLE:
            code = True
            if char == "\\":
                at += 2
            elif line[at:at + 3] == '"""':
                state = CODE
                at += 3
            else:
                at += 1
            continue
        if state == TEMPLATE:
            code = True
            if char == "\\":
                at += 2
            elif char == "`":
                state = CODE
                at += 1
            elif two == "${":
                state = INTERPOLATION
                depth = 1
                at += 2
            else:
                at += 1
            continue
        if state == INTERPOLATION:
            code = True
            if char in "`\"'/":
                raise Unsure
            if char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 0:
                    state = TEMPLATE
            at += 1
            continue
        if char in " \t\r":
            at += 1
            continue
        if two == "//":
            if line.rstrip().endswith("\\"):
                raise Unsure
            break
        if two == "/*":
            state = BLOCK
            depth = 1
            at += 2
            continue
        code = True
        if char == '"':
            if swift and line[at:at + 3] == '"""':
                state = TRIPLE
                at += 3
                continue
            if at > 0 and line[at - 1] == "#":
                raise Unsure
            end = closing_quote(line, at, '"')
            if end < 0:
                raise Unsure
            at = end + 1
            continue
        if char == "'":
            if swift:
                raise Unsure
            end = closing_quote(line, at, "'")
            if end < 0:
                raise Unsure
            at = end + 1
            continue
        if char == "`":
            if swift:
                end = closing_quote(line, at, "`")
                if end < 0:
                    raise Unsure
                at = end + 1
            else:
                state = TEMPLATE
                at += 1
            continue
        if not swift:
            if two in ("</", "/>"):
                tags.append("close")
                at += 2
                continue
            if char == "<" and (line[at + 1:at + 2].isalpha() or line[at + 1:at + 2] == ">"):
                tags.append("open")
            if char == "/" and regex_starts(line, at):
                end = regex_end(line, at)
                if end < 0:
                    raise Unsure
                at = end
                continue
        at += 1
    return state, depth, code


def slash_removes_comments_only(lines, removed, swift, with_tags):
    state, depth = CODE, 0
    starts, ends, codes = [], [], []
    first_open = last_close = None
    last = max(removed)
    unsure_from = None
    for at, line in enumerate(lines):
        tags = []
        starts.append((state, depth))
        try:
            state, depth, code = read_slash_line(line, state, depth, swift, tags)
        except Unsure:
            unsure_from = at
            break
        ends.append((state, depth))
        codes.append(code)
        if "open" in tags and first_open is None:
            first_open = at
        if "close" in tags:
            last_close = at
    if unsure_from is not None and unsure_from <= last:
        return False
    if with_tags and first_open is not None:
        until = len(lines) if unsure_from is not None else last_close
        if until is not None and any(first_open <= r <= until for r in removed):
            return False
    for at in removed:
        if codes[at] or starts[at][0] not in (CODE, BLOCK):
            return False
    gone = set(removed)
    for at in removed:
        if at - 1 in gone:
            continue
        end = at
        while end + 1 in gone:
            end += 1
        if starts[at] != ends[end]:
            return False
    return True


def removes_comments_only(text, path):
    image = old_image(text, path)
    if image is None:
        return False
    lines, removed = image
    kind = path.rsplit(".", 1)[-1].lower() if "." in path.rsplit("/", 1)[-1] else ""
    for at in removed:
        if DIRECTIVE.search(lines[at]):
            return False
        if kind in JS_CHECKED_DOCS and DOC_TAG.search(lines[at]):
            return False
    if kind == "py":
        return python_removes_comments_only(lines, removed)
    if kind in JS:
        return slash_removes_comments_only(lines, removed, False, kind in JS_WITH_TAGS)
    if kind == "swift":
        return slash_removes_comments_only(lines, removed, True, False)
    return False


def main(argv):
    text = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    if len(argv) == 2 and argv[1] == "candidates":
        for path in candidates(text):
            sys.stdout.buffer.write(path.encode("utf-8", "surrogateescape") + b"\n")
        return 0
    if len(argv) == 3 and argv[1] == "check":
        return 0 if removes_comments_only(text, argv[2]) else 1
    sys.stderr.write(USAGE + "\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
