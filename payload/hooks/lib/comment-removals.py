#!/usr/bin/env python3
import ast
import io
import re
import sys
import tokenize

USAGE = """usage: comment-removals.py candidates < a diff of several files
       comment-removals.py check <path> < that file's diff with the whole file as context

candidates prints, one a line, each Python path whose diff removes lines and adds none.
check exits 0 only when the path is a Python file and every removed line is a whole comment line or
a blank line to Python's own tokenizer and parser, and 1 for anything else, anything it is unsure
of and every other language included."""

REFUSED_HEADERS = (
    "rename from ", "rename to ", "copy from ", "copy to ", "old mode ", "new mode ",
    "new file mode ", "deleted file mode ", "similarity index ", "dissimilarity index ",
    "Binary files ", "GIT binary patch",
)
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
DIRECTIVE = re.compile(
    r"#!|-\*-|\bcoding[:=]"
    r"|\b(?:noqa|nosec|nosemgrep|nosonar|nolint|noinspection|skipcq|nopep8|pragma)\b"
    r"|\b(?:type|pylint|pyright|mypy|ruff|flake8|fmt|yapf|isort|pytype|pyre|cython|distutils|autopep8"
    r"|bandit|semgrep|coverage|codespell|cspell|spell-checker|gitleaks|trufflehog|checkov|snyk|codeql"
    r"|lgtm|sonar|jscpd)\s*[:=\[-]"
    r"|\b(?:ignore|disable|enable|expect-error)(?:-next-line|-line|-file|-start|-end|-all|=)"
    r"|[\w.]-ignore\b"
    r"|[#@]__[A-Z_]+__"
    r"|[\w.-]\s*:\s*(?:ignore|disable|enable|off|on|skip)\b"
    r"|\b(?:disable|enable|ignore|restore)\s+(?:all|next|once|file|line)\b"
    r"|^\s*#\s*(?:%%|In\[)",
    re.I | re.M,
)
TAG = re.compile(r"@[A-Za-z]")
NAMED = re.compile(r"^\s*#+!?\s*([A-Za-z][\w.-]*)\s*:", re.M)
PROSE_NAMES = {"todo", "fixme", "note", "xxx", "hack", "warning", "nb"}
SCRIPT_BLOCK_OPEN = re.compile(r"^# /// [A-Za-z0-9-]+\s*$")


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


def is_python(path):
    return path.lower().endswith(".py")


def candidates(text):
    only_removes = {}
    for section in sections(text):
        header, body = split_section(section)
        path = same_path(header)
        if path is None or not is_python(path):
            continue
        marks = [line[0] for line in body if line and not line.startswith("@@")]
        only_removes[path] = path not in only_removes and "-" in marks and "+" not in marks
    return [path for path, wanted in only_removes.items() if wanted]


def names_a_tool(text):
    if DIRECTIVE.search(text) or TAG.search(text):
        return True
    return any(name.lower() not in PROSE_NAMES for name in NAMED.findall(text))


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


def removes_comments_only(text, path):
    if not is_python(path):
        return False
    image = old_image(text, path)
    if image is None:
        return False
    lines, removed = image
    if any(names_a_tool(lines[at]) for at in removed):
        return False
    return python_removes_comments_only(lines, removed)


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
