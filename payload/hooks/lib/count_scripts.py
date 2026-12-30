#!/usr/bin/env python3
"""Which script just written lists ~/.claude/projects itself (claude-config#5949).

    count_scripts.py < <a PostToolUse payload>

Prints what count-script-notice.sh tells the session, or nothing, and exits 0. The script is the
file an Edit, Write or MultiEdit just changed, or one a Bash command wrote or ran from a heredoc.

WHAT IS MET. A Python script that calls glob, rglob, iterdir, os.walk, os.listdir or os.scandir on
the folder or anything under it, the path followed through variables, joins, option defaults and
the script's own functions; a JavaScript or TypeScript one that names the folder and .jsonl and
reads a folder; a shell one with find, ls, rg or grep -r on it. A script that takes its files from
transcript_records is not, nor one that lists a single session's own folder, nor an edit that
writes neither a listing line nor the folder's name.

WHY IT ONLY TELLS. Of 293 past scripts naming the folder, this rule met 235, and 11 of those were
no count: copies of an installed library, a test fixture, a search for one refusal. A refusal would
have stopped them for nothing.

WHAT IT CANNOT SEE. A script handed the folder on its command line and never naming it, one that
gets its list from another script, a path no line of the script spells out, `python3 -c`, and any
other language. A script that does not parse goes ahead and is said to be unread.
"""

import sys

sys.dont_write_bytecode = True

import ast
import importlib.util
import json
import os
import re

FOLDER = re.compile(r"(?:^|[/~\0])\.claude/+projects(?:/|$)")
NAMED = re.compile(r"\.claude\W{1,12}projects\b")
READER = "transcript_records"
UNKNOWN = "\0"
SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-")
WALKS = {"walk", "listdir", "scandir", "fwalk"}
GLOBS = {"glob", "iglob", "rglob", "iterdir"}
SAME_PATH = {"expanduser", "str", "Path", "realpath", "abspath", "escape", "expandvars", "fspath", "normpath",
             "resolve", "sorted", "list"}
MOST_TEXTS = 12
MOST_ROUNDS = 6

PYTHON, SCRIPT, SHELL = "Python", "JavaScript", "shell"
BY_ENDING = {".py": PYTHON, ".js": SCRIPT, ".mjs": SCRIPT, ".cjs": SCRIPT, ".ts": SCRIPT, ".tsx": SCRIPT,
             ".sh": SHELL, ".bash": SHELL, ".zsh": SHELL}
RUNNERS = [(re.compile(r"(?:^|[\s/;&|(])python3?(?:\.\d+)?(?=\s|$)"), PYTHON),
           (re.compile(r"(?:^|[\s/;&|(])(?:node|tsx|bun|deno)(?=\s|$)"), SCRIPT),
           (re.compile(r"(?:^|[\s/;&|(])(?:bash|sh|zsh)(?=\s|$)"), SHELL)]
WRITTEN_TO = re.compile(r">>?\s*['\"]?([^\s'\"<>|;&]+)")

SCRIPT_COMMENT = re.compile(r"/\*.*?\*/|(?m:(?:^|(?<=\s))//[^\n]*)", re.S)
SCRIPT_FOLDER = re.compile(r"""\.claude(?:/|['"`]\s*,\s*['"`])projects(?=['"`/])""")
SCRIPT_LISTS = re.compile(r"\b(?:readdir|readdirSync|opendir|opendirSync|glob|globSync|scandir)\s*\(|\bnew\s+(?:Bun\.)?Glob\b")
SHELL_COMMENT = re.compile(r"(?m)(?:^|(?<=\s))#[^\n]*")
SHELL_VARIABLE = re.compile(r"(?m)^\s*(?:export\s+|local\s+|readonly\s+)?([A-Za-z_]\w*)=[^\n]*\.claude/projects[\"'}]*\s*(?:$|[;&])")
SHELL_LISTS = re.compile(r"\b(?:find|ls|rg|grep\s+-[a-zA-Z]*[rR][a-zA-Z]*)\s[^\n|;]*")


class Unread(Exception):
    """The script could not be read as its language, and the message says why."""


def dotted(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        inner = dotted(node.value)
        return inner + "." + node.attr if inner else None
    return None


def called(call):
    if isinstance(call.func, ast.Attribute):
        return call.func.attr
    return call.func.id if isinstance(call.func, ast.Name) else ""


class PathReader:
    """The paths a Python script can spell for each name, and the calls that list one of them."""

    def __init__(self, tree):
        self.nodes = list(ast.walk(tree))
        self.texts_of, self.being_read = {}, set()
        self.functions = {n.name: n for n in self.nodes if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}
        for _ in range(MOST_ROUNDS):
            before = self.known()
            for node in self.nodes:
                self.learn(node)
            if self.known() == before:
                break

    def known(self):
        return sum(len(texts) for texts in self.texts_of.values())

    def put(self, name, node):
        got = [t for t in sorted(self.text(node)) if ".claude" in t or t in ("~", UNKNOWN)]
        have = self.texts_of.setdefault(name, set()) if got else set()
        for text in got:
            if len(have) < MOST_TEXTS:
                have.add(text)

    def learn(self, node):
        if isinstance(node, ast.Assign):
            for target in node.targets:
                pairs = [(target, node.value)]
                if isinstance(target, (ast.Tuple, ast.List)) and isinstance(node.value, (ast.Tuple, ast.List)):
                    pairs = zip(target.elts, node.value.elts)
                for name, value in pairs:
                    if dotted(name):
                        self.put(dotted(name), value)
        elif isinstance(node, (ast.AnnAssign, ast.NamedExpr)):
            if node.value is not None and dotted(node.target):
                self.put(dotted(node.target), node.value)
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            places = node.args.posonlyargs + node.args.args
            defaults = list(zip(places[len(places) - len(node.args.defaults):], node.args.defaults))
            defaults += [(a, d) for a, d in zip(node.args.kwonlyargs, node.args.kw_defaults) if d is not None]
            for argument, default in defaults:
                self.put(argument.arg, default)
        elif isinstance(node, ast.Call):
            self.learn_call(node)

    def learn_call(self, call):
        name = called(call)
        if name == "add_argument" and call.args and isinstance(call.args[-1], ast.Constant):
            option = str(call.args[-1].value).lstrip("-").replace("-", "_")
            for keyword in call.keywords:
                if keyword.arg == "default":
                    self.put("*." + option, keyword.value)
        function = self.functions.get(name)
        if function is None:
            return
        places = function.args.posonlyargs + function.args.args
        if places and places[0].arg in ("self", "cls"):
            places = places[1:]
        for argument, value in zip(places, call.args):
            self.put(argument.arg, value)
        for keyword in call.keywords:
            if keyword.arg:
                self.put(keyword.arg, keyword.value)

    def joined(self, parts, between):
        out = {""}
        for i, part in enumerate(parts):
            out = {before + (between if i else "") + text for before in out for text in self.text(part)}
            out = set(sorted(out, key=lambda t: (not FOLDER.search(t), t))[:MOST_TEXTS])
        return out

    def text(self, node):
        """Every text the expression can be, with UNKNOWN for a part this cannot spell."""
        if isinstance(node, ast.Constant):
            return {node.value} if isinstance(node.value, str) else {UNKNOWN}
        if isinstance(node, ast.JoinedStr):
            return self.joined(node.values, "")
        if isinstance(node, ast.FormattedValue):
            return self.text(node.value)
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Div)):
            return self.joined([node.left, node.right], "/" if isinstance(node.op, ast.Div) else "")
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Mod):
            left = node.left
            if isinstance(left, ast.Constant) and isinstance(left.value, str):
                return {re.sub(r"%[-#0-9.]*[sdr]", UNKNOWN, left.value)}
        if isinstance(node, ast.BoolOp):
            return set().union(*(self.text(value) for value in node.values))
        if isinstance(node, ast.IfExp):
            return self.text(node.body) | self.text(node.orelse)
        if isinstance(node, (ast.Name, ast.Attribute)):
            got = self.texts_of.get(dotted(node))
            if got is None and isinstance(node, ast.Attribute):
                got = self.texts_of.get("*." + node.attr)
            return set(got) if got else {UNKNOWN}
        if isinstance(node, ast.Call):
            return self.text_of_call(node)
        return {UNKNOWN}

    def text_of_call(self, call):
        name, attribute = called(call), isinstance(call.func, ast.Attribute)
        if name == "joinpath":
            return self.joined([call.func.value] + call.args, "/") if attribute else {UNKNOWN}
        text_join = name == "join" and attribute and isinstance(call.func.value, ast.Constant)
        if name in ("join", "Path") and call.args and not text_join:
            return self.joined(call.args, "/")
        if name in ("get", "getenv", "pop") and len(call.args) > 1:
            return self.text(call.args[1]) | {UNKNOWN}
        if name == "home":
            return {"~"}
        if name in SAME_PATH:
            if call.args:
                return self.text(call.args[0])
            if attribute:
                return self.text(call.func.value)
        if name in self.functions and name not in self.being_read:
            self.being_read.add(name)
            out = set()
            for node in ast.walk(self.functions[name]):
                if isinstance(node, ast.Return) and node.value is not None:
                    out |= self.text(node.value)
            self.being_read.discard(name)
            return set(sorted(out)[:MOST_TEXTS]) or {UNKNOWN}
        return {UNKNOWN}

    def listed(self, call):
        """Every path the call can list, or none for a call that lists nothing."""
        name = called(call)
        if name in self.functions:
            return set()
        if name in WALKS:
            return self.text(call.args[0]) if call.args else set()
        if name not in GLOBS:
            return set()
        under = self.text(call.func.value) if isinstance(call.func, ast.Attribute) else set()
        if any(FOLDER.search(text) for text in under):
            patterns = self.text(call.args[0]) if call.args else {"*"}
            return {text + "/" + pattern for text in under for pattern in patterns}
        return self.text(call.args[0]) if call.args else set()

    def lines(self):
        for node in self.nodes:
            if not isinstance(node, ast.Call):
                continue
            for path in self.listed(node):
                folder = FOLDER.search(path)
                if folder and not one_session(path[folder.end():]):
                    yield node.lineno
                    break


def one_session(below):
    """The path below the folder names a session, in full or by something the script was given."""
    return UNKNOWN in below or SESSION_ID.search(below) is not None


def takes_from_reader(tree):
    for node in ast.walk(tree):
        if isinstance(node, ast.Import) and any(READER in alias.name for alias in node.names):
            return True
        if isinstance(node, ast.ImportFrom) and READER in (node.module or ""):
            return True
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and "\n" not in node.value and READER in node.value:
            return True
    return False


def python_lines(text):
    try:
        tree = ast.parse(text)
    except (SyntaxError, ValueError, RecursionError) as e:
        raise Unread(getattr(e, "msg", None) or str(e))
    return [] if takes_from_reader(tree) else sorted(set(PathReader(tree).lines()))


def without(comment, text):
    return comment.sub(lambda found: "\n" * found.group(0).count("\n"), text)


def line_at(text, place):
    return text.count("\n", 0, place) + 1


def script_lines(text):
    code = without(SCRIPT_COMMENT, text)
    if READER in code or ".jsonl" not in code or not SCRIPT_FOLDER.search(code):
        return []
    return [line_at(code, found.start()) for found in SCRIPT_LISTS.finditer(code)][:1]


def shell_lines(text):
    code = without(SHELL_COMMENT, text)
    if READER in code:
        return []
    names = "".join(r"|\$\{?%s\b" % name for name in SHELL_VARIABLE.findall(code))
    folder = re.compile(r"\.claude/projects(?=[\s\"'/}]|$)" + names)
    return [line_at(code, found.start()) for found in SHELL_LISTS.finditer(code) if folder.search(found.group(0))]


LINES_OF = {PYTHON: python_lines, SCRIPT: script_lines, SHELL: shell_lines}


def edited_file(tool, given):
    """(what to call the script, its language, its text, the texts this call wrote), or None."""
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


def shell_words():
    spec = importlib.util.spec_from_file_location(
        "shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def fed_scripts(command):
    """The scripts a command holds in its heredocs, each as edited_file gives one. A heredoc is a
    script when it is written to a script's file or handed to an interpreter."""
    words = shell_words()
    bodies, spans = [], []
    try:
        words.commands(command, "", heredocs=bodies, spans=spans)
    except words.Unreadable as e:
        raise Unread(str(e) or "the shell reader could not follow it")
    for (_quoted, before, body), (opener, _start, _end) in zip(bodies, spans):
        line = before + command[opener:].split("\n", 1)[0]
        to = WRITTEN_TO.search(line)
        language = BY_ENDING.get(os.path.splitext(to.group(1))[1].lower()) if to else None
        if language is not None:
            yield to.group(1), language, body, [body]
            continue
        for runner, runs in RUNNERS:
            if runner.search(line):
                yield "the %s script this command ran" % runs, runs, body, [body]
                break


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
    return ("COUNT SCRIPT COULD NOT BE READ: %s names ~/.claude/projects, and it could not be read (%s), so whether it lists "
            "the folder itself is not known. If it is a count: %s" % (name, why, WHAT_TO_WRITE))


def judged(script):
    name, language, text, wrote = script
    if not NAMED.search(text):
        return None
    try:
        lines = LINES_OF[language](text)
    except Unread as e:
        return unread(name, "not valid %s: %s" % (language, e))
    source = text.split("\n")
    names_folder = any(NAMED.search(t) for t in wrote)
    if not names_folder:
        lines = [n for n in lines if any(source[n - 1].strip() in t for t in wrote)]
    return met(name, lines) if lines else None


def notice(payload):
    tool, given = payload.get("tool_name"), payload.get("tool_input")
    if not isinstance(given, dict):
        return None
    if tool in ("Edit", "Write", "MultiEdit"):
        script = edited_file(tool, given)
        return judged(script) if script else None
    command = given.get("command")
    if tool != "Bash" or not isinstance(command, str) or "<<" not in command or not NAMED.search(command):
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
