#!/usr/bin/env python3
import ast
import io
import re
import sys
import tokenize
import traceback

USAGE = """usage: comment-removals.py candidates < a diff of several files
       comment-removals.py check <path> < that file's diff with the whole file as context
       comment-removals.py changed-candidates < a diff of several files
       comment-removals.py check-changes <path> < that file's diff with the whole file as context

candidates prints, one a line, each Python path whose diff removes lines and adds none.
check exits 0 only when the path is a Python file, the diff adds no line, and every removed line is
a whole comment line or a blank line to Python's own tokenizer and parser, reading the file's bytes
as Python does, its encoding line included. It exits 1 for anything else, anything it is unsure of
and every other language included, and 3 when this reader itself failed.
changed-candidates and check-changes are the same two questions for a diff that may also add or
reword whole comment lines and blank lines."""

REFUSED_HEADERS = (
    "rename from ", "rename to ", "copy from ", "copy to ", "old mode ", "new mode ",
    "new file mode ", "deleted file mode ", "similarity index ", "dissimilarity index ",
    "Binary files ", "GIT binary patch",
)
HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
DIRECTIVE = re.compile(
    r"#!|-\*-|coding[:=]|PYTHON_ARGCOMPLETE_OK|\[\[\[|\]\]\]"
    r"|\b(?:noqa|nosec|nosemgrep|nosonar|nolint|noinspection|skipcq|nopep8|pragma|nocov|sourcery)\b"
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
GENERATED_BLOCK = "[[[cog"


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


def header_path(line):
    path = line[6:]
    return path[:-1] if " " in path and path.endswith("\t") else path


def same_path(header):
    old = new = None
    for line in header:
        if any(line.startswith(word) for word in REFUSED_HEADERS):
            return None
        if line.startswith("--- a/"):
            old = header_path(line)
        elif line.startswith("+++ b/"):
            new = header_path(line)
    return old if old is not None and old == new else None


def is_python(path):
    return path.lower().endswith(".py")


def candidates(text, adds_allowed):
    wanted = {}
    for section in sections(text):
        header, body = split_section(section)
        path = same_path(header)
        if path is None or not is_python(path):
            continue
        marks = [line[0] for line in body if line and not line.startswith("@@")]
        changes = "-" in marks or "+" in marks if adds_allowed else "-" in marks and "+" not in marks
        wanted[path] = path not in wanted and changes
    return [path for path, yes in wanted.items() if yes]


def names_a_tool(text):
    if DIRECTIVE.search(text) or TAG.search(text):
        return True
    return any(name.lower() not in PROSE_NAMES for name in NAMED.findall(text))


def images(text, path):
    found = list(sections(text))
    if len(found) != 1:
        return None
    header, body = split_section(found[0])
    if same_path(header) != path or not body:
        return None
    hunk = HUNK.match(body[0])
    if not hunk or int(hunk.group(1)) != 1 or int(hunk.group(3)) != 1:
        return None
    old_wanted = int(hunk.group(2)) if hunk.group(2) is not None else 1
    new_wanted = int(hunk.group(4)) if hunk.group(4) is not None else 1
    old, new, removed, added = [], [], [], []
    rest = body[1:]
    if rest and rest[-1] == "":
        rest = rest[:-1]
    for line in rest:
        if line.startswith("\\"):
            continue
        if line.startswith(" "):
            old.append(line[1:])
            new.append(line[1:])
        elif line.startswith("-"):
            removed.append(len(old))
            old.append(line[1:])
        elif line.startswith("+"):
            added.append(len(new))
            new.append(line[1:])
        else:
            return None
    if len(old) != old_wanted or len(new) != new_wanted or not (removed or added):
        return None
    return old, removed, new, added


def python_meaning(lines):
    source = "".join(line + "\n" for line in lines).encode("utf-8", "surrogateescape")
    try:
        tree = ast.dump(ast.parse(source))
        tokens = []
        for token in tokenize.tokenize(io.BytesIO(source).readline):
            if token.type in (tokenize.COMMENT, tokenize.NL):
                continue
            bare = token.type in (tokenize.NEWLINE, tokenize.DEDENT, tokenize.ENDMARKER)
            tokens.append((token.type, "" if bare else token.string))
    except (SyntaxError, ValueError, LookupError, tokenize.TokenError, RecursionError, MemoryError):
        return None
    return tree, tokens


def whole_comments(lines, changed):
    for at in changed:
        text = lines[at].strip()
        if text and not text.startswith("#"):
            return False
        if names_a_tool(lines[at]):
            return False
    return not any(GENERATED_BLOCK in line for line in lines)


def script_blocks(lines):
    blocks, at = [], 0
    while at < len(lines):
        if not SCRIPT_BLOCK_OPEN.match(lines[at]):
            at += 1
            continue
        end = at + 1
        while end < len(lines) and lines[end].startswith("#"):
            end += 1
        blocks.append(lines[at:end])
        at = end
    return blocks


def changes_comments_only(text, path, adds_allowed):
    if not is_python(path):
        return False
    image = images(text, path)
    if image is None:
        return False
    old, removed, new, added = image
    if added and not adds_allowed:
        return False
    if not whole_comments(old, removed) or not whole_comments(new, added):
        return False
    if script_blocks(old) != script_blocks(new):
        return False
    before = python_meaning(old)
    return before is not None and before == python_meaning(new)


def main(argv):
    text = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    if len(argv) == 2 and argv[1] in ("candidates", "changed-candidates"):
        for path in candidates(text, argv[1] == "changed-candidates"):
            sys.stdout.buffer.write(path.encode("utf-8", "surrogateescape") + b"\n")
        return 0
    if len(argv) == 3 and argv[1] in ("check", "check-changes"):
        return 0 if changes_comments_only(text, argv[2], argv[1] == "check-changes") else 1
    sys.stderr.write(USAGE + "\n")
    return 2


if __name__ == "__main__":
    try:
        status = main(sys.argv)
    except Exception:
        traceback.print_exc()
        status = 3
    sys.exit(status)
