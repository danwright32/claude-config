#!/usr/bin/env python3
import sys

sys.dont_write_bytecode = True

import ast
import json
import os
import re

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import script_paths  # noqa: E402
from script_paths import FOLDER, UNKNOWN, Unread  # noqa: E402

NAMED = re.compile(r"\.claude\W{1,12}projects\b")
READER = "transcript_records"
SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-")
ID_START = re.compile(r"(?:agent-)?(?=[0-9a-f]*\d)[0-9a-f]{4,}(?=[-*?.]|$)")
UNKNOWN_BEFORE_ANY_STAR = re.compile(r"[^*?\[]*" + UNKNOWN)
UNKNOWN_BEFORE_MORE = re.compile(UNKNOWN + "+[^" + UNKNOWN + "]")
PROJECT_AND_SESSION = 2
NOTES = "memory"

PYTHON, SCRIPT, SHELL = "Python", "JavaScript", "shell"
BY_ENDING = {".py": PYTHON, ".js": SCRIPT, ".mjs": SCRIPT, ".cjs": SCRIPT, ".ts": SCRIPT, ".tsx": SCRIPT,
             ".sh": SHELL, ".bash": SHELL, ".zsh": SHELL}
RUNNERS = [(re.compile(r"python3?(?:\.\d+)?"), PYTHON),
           (re.compile(r"node|tsx|bun|deno"), SCRIPT),
           (re.compile(r"bash|sh|zsh"), SHELL)]
RUN_BY_A_WORD = {"bun", "deno"}
ITS_INPUT = re.compile(r"-|%s|/dev/stdin|(?:/dev|/proc/self)/fd/\d+" % UNKNOWN)
OPTIONS = {
    PYTHON: re.compile(r"(?P<stays_open>-[^-iWXcm]*i.*)|(?P<code>-[^-iWXcm]*[cm].*)"
                       r"|(?P<valued>-[^-iWXcm]*[WX]|--check-hash-based-pycs)", re.S),
    SCRIPT: re.compile(r"(?P<stays_open>-i|--interactive)|(?P<code>-p?e|-p|--(?:eval|print)(?:=.*)?)"
                       r"|(?P<valued>-r|--(?:require|import|loader|experimental-loader|test-reporter|preload))", re.S),
}
OUTPUT_SENT_TO = re.compile(r"(?:1|&)?>[>|&]?\s*(?=[^\s&])")


class UnreadBodies(Exception):
    def __init__(self, lines, bodies):
        super().__init__()
        self.lines, self.bodies = lines, bodies


def may_name_folder(text):
    return ".claude" in text and "projects" in text


def not_a_count(below):
    parts = [part for part in below.split("/") if part]
    if SESSION_ID.search(below) or NOTES in parts or parts and parts[-1].endswith(".md"):
        return True
    could_be_one = parts if "**" in parts else parts[:PROJECT_AND_SESSION] + parts[-1:]
    return any(UNKNOWN_BEFORE_ANY_STAR.match(part) or UNKNOWN_BEFORE_MORE.search(part) for part in could_be_one) \
        or any(ID_START.match(part) for part in parts)


def below_folder(path):
    found = FOLDER.search(path)
    below = path[found.end():] if found else None
    return None if below is None or ".claude" in below else below


def one_id_tried_in_each_project(paths):
    tried = False
    for path in paths:
        parts = [part for part in (below_folder(path) or "").split("/") if part]
        if len(parts) < PROJECT_AND_SESSION or parts[0] != "*" or NOTES in parts:
            continue
        if not not_a_count("/".join(parts[1:])):
            return False
        tried = tried or parts[1].strip(UNKNOWN) != ""
    return tried


def spans_sessions(listing):
    below = below_folder(listing.path)
    if below is None or not_a_count(below):
        return False
    held = [not_a_count(name) for name in listing.names]
    return not (held and (all(held) if listing.every_name else any(held)))


def lines_of(reader):
    met = [listing for listing in reader.listings() if spans_sessions(listing)]
    if all(listing.shallow for listing in met) and one_id_tried_in_each_project(reader.spelled()):
        return []
    return sorted({listing.line for listing in met})


def takes_from_reader(nodes):
    for node in nodes:
        if isinstance(node, ast.Import) and any(READER in alias.name for alias in node.names):
            return True
        if isinstance(node, ast.ImportFrom) and READER in (node.module or ""):
            return True
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and "\n" not in node.value and READER in node.value:
            return True
    return False


def python_lines(text):
    reader = script_paths.python_reader(text)
    return [] if takes_from_reader(reader.nodes) else lines_of(reader)


def script_lines(text):
    if ".jsonl" not in text:
        return []
    reader = script_paths.script_reader(text)
    return [] if takes_from_reader(reader.nodes) else lines_of(reader)


def shell_lines(text):
    reader = script_paths.ShellReader(text)
    if any(READER in path for path in reader.spelled()):
        return []
    lines, unread_bodies = lines_of(reader), []
    for _name, language, body, first in fed(text, reader.bodies, reader.spans, reader.parts):
        if not may_name_folder(body):
            continue
        try:
            found = LINES_OF[language](body)
        except UnreadBodies as e:
            found = e.lines
            unread_bodies += e.bodies
        except Unread as e:
            found = []
            unread_bodies.append((language, e))
        lines += [first + line for line in found]
    lines = sorted(set(lines))
    if unread_bodies:
        raise UnreadBodies(lines, unread_bodies)
    return lines


LINES_OF = {PYTHON: python_lines, SCRIPT: script_lines, SHELL: shell_lines}


def edited_file(tool, given):
    path = given.get("file_path")
    language = BY_ENDING.get(os.path.splitext(path)[1].lower()) if isinstance(path, str) else None
    if language is None:
        return None
    edits = given.get("edits") if tool == "MultiEdit" else [given]
    wrote = [e.get("content" if tool == "Write" else "new_string") for e in edits or [] if isinstance(e, dict)]
    wrote = [text for text in wrote if isinstance(text, str)]
    if tool == "Write":
        return (path, language, wrote[0], wrote) if wrote else None
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return path, language, fh.read(), wrote
    except OSError:
        return None


def spelled(text):
    return ["".join(value for value, _ in word) for word in script_paths.cut(text)]


def told(word):
    written = "".join(value for value, kind in word if kind in ("plain", "quoted"))
    whole = "".join(value for value, _ in word)
    return whole if written == whole or "/" in written or os.path.splitext(written)[1] in BY_ENDING else UNKNOWN


def shell_awaits_script(words):
    use = script_paths.shell_words()._shell_use(words)
    if use is None:
        return False
    given_code, _, operands, asks_input = use
    return not given_code and (asks_input or not operands or bool(ITS_INPUT.fullmatch(operands[0])))


def awaits_script(words, language):
    if language == SHELL:
        return shell_awaits_script(words)
    options = OPTIONS[language]
    left = words[2:] if words[0] in RUN_BY_A_WORD and words[1:2] == ["run"] else words[1:]
    while left:
        word, left = left[0], left[1:]
        if ITS_INPUT.fullmatch(word):
            return True
        if word == "--":
            return not left or bool(ITS_INPUT.fullmatch(left[0]))
        if not word.startswith("-"):
            return False
        option = options.fullmatch(word)
        if option and option["stays_open"]:
            return True
        if option and option["code"]:
            return False
        may_be_a_value = language == SCRIPT and "=" not in word and left and not left[0].startswith("-") \
            and os.path.splitext(left[0])[1].lower() not in BY_ENDING
        if option and option["valued"] or may_be_a_value:
            left = left[1:]
    return True


def script_taken_by(text):
    words = script_paths.shell_words()
    kept, sent = words.unredirected(words.bare(text))
    cut = script_paths.cut(words.command_rest(kept)[0])
    command = ["".join(value for value, _ in word) for word in cut]
    program = os.path.basename(command[0]) if command else ""
    for runner, runs in RUNNERS:
        if runner.fullmatch(program) and awaits_script([program] + [told(word) for word in cut[1:]], runs):
            return "the %s script this command ran" % runs, runs
    targets = [spelled(redirect[to.end():]) for redirect in sent for to in [OUTPUT_SENT_TO.match(redirect)] if to]
    for path in [target[0] for target in targets if target] + (command[1:] if program == "tee" else []):
        language = BY_ENDING.get(os.path.splitext(path)[1].lower())
        if language is not None:
            return path, language
    return None


def handed_along(parts, opener):
    part = next((p for p in parts if any(at == opener for at, _ in p["openers"])), None)
    while part is not None:
        yield part
        scope, end = part["scope"], part["end"]
        if part["how"] == ")":
            part = next((p for p in parts if p["scope"] == scope[:-1] and p["start"] == end + 1), None)
        elif part["how"] == "|":
            part = min((p for p in parts if p["scope"] == scope and p["start"] > end), key=lambda p: p["start"], default=None)
        else:
            part = None


def fed(command, bodies, spans, parts):
    for (_quoted, _before, body), (opener, start, _end) in zip(bodies, spans):
        taken = next(filter(None, (script_taken_by(command[p["start"]:p["end"]]) for p in handed_along(parts, opener))), None)
        if taken is not None:
            yield taken + (body, command.count("\n", 0, start) + 1)


def fed_scripts(command):
    words, bodies, spans, parts = script_paths.shell_words(), [], [], []
    try:
        words.commands(command, "", heredocs=bodies, spans=spans, parts=parts)
    except words.Unreadable as e:
        raise Unread(str(e) or "the shell reader could not follow it")
    for name, language, body, _first in fed(command, bodies, spans, parts):
        yield name, language, body, [body]


WHAT_TO_WRITE = """Take the files from the shared reader, which leaves the plugin logs out and says with the result how far back each kind of record really reaches:

    sys.dont_write_bytecode = True
    sys.path.insert(0, os.path.expanduser("~/.claude/hooks/lib"))
    import transcript_records
    reading = transcript_records.read(days=30)
    for path in reading.paths():

In any other language, take the paths this prints, one a line, and keep what it says on standard error with the result:

    python3 ~/.claude/hooks/lib/transcript_records.py paths --days 30"""


def met(name, lines):
    return ("COUNT SCRIPT: %s lists ~/.claude/projects itself (line %s). A count made that way gives the age of the oldest "
            "file it finds as its window: three counts said 261 days, the age of a plugin's log, over transcripts kept 30 "
            "days for sessions at the prompt and 14 for everything else (claude-config#5949). %s\n\n"
            "This refused nothing. Where the script is no count, a search for one record for example, leave it as it is."
            % (name, ", ".join(str(n) for n in lines[:5]), WHAT_TO_WRITE))


def unread(name, why):
    return ("COUNT SCRIPT COULD NOT BE READ: %s holds both .claude and projects, and it could not be read (%s), so whether it lists "
            "the folder itself is not known. If it is a count: %s" % (name, why, WHAT_TO_WRITE))


def lines_holding(text, wrote):
    held = set()
    for written in filter(None, (t.strip("\n") for t in wrote)):
        at = text.find(written)
        while at >= 0:
            first = text.count("\n", 0, at) + 1
            held.update(range(first, first + written.count("\n") + 1))
            at = text.find(written, at + len(written))
    return held


def judged(script):
    name, language, text, wrote = script
    if not may_name_folder(text):
        return None
    said = []
    try:
        lines = LINES_OF[language](text)
    except UnreadBodies as e:
        lines = e.lines
        said = [unread("the %s script inside %s" % (body_language, name), "not valid %s: %s" % (body_language, why))
                for body_language, why in e.bodies]
    except Unread as e:
        return unread(name, "not valid %s: %s" % (language, e))
    names_folder = any(NAMED.search(t) for t in wrote)
    if not names_folder and wrote != [text]:
        written = lines_holding(text, wrote)
        lines = [n for n in lines if n in written]
    return "\n\n".join(([met(name, lines)] if lines else []) + said) or None


def notice(payload):
    tool, given = payload.get("tool_name"), payload.get("tool_input")
    if not isinstance(given, dict):
        return None
    if tool in ("Edit", "Write", "MultiEdit"):
        script = edited_file(tool, given)
        return judged(script) if script else None
    command = given.get("command")
    if tool != "Bash" or not isinstance(command, str) or "<<" not in command or not may_name_folder(command):
        return None
    try:
        said = [judged(script) for script in fed_scripts(command)]
    except Unread as e:
        return unread("a script in this command", e)
    return "\n\n".join(text for text in said if text)


def main():
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except ValueError:
        return 0
    text = notice(payload) if isinstance(payload, dict) else None
    if text:
        sys.stdout.reconfigure(errors="replace")
        print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
