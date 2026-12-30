#!/usr/bin/env python3
import sys

sys.dont_write_bytecode = True

import ast
import importlib.util
import itertools
import json
import os
import re

FOLDER = re.compile(r"(?:^|[/~\0])\.claude/+projects(?:/|$)")
NAMED = re.compile(r"\.claude\W{1,12}projects\b")
READER = "transcript_records"
UNKNOWN = "\0"
SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-")
UNKNOWN_BEFORE_ANY_STAR = re.compile(r"[^*?\[]*" + UNKNOWN)
PROJECT_AND_SESSION = 2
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
WRITTEN_BY_TEE = re.compile(r"(?:^|[\s;&|(])tee((?:\s+[^\s<>|;&]+)+)")
NEXT_COMMAND = re.compile(r"&&|\|\||;")

SCRIPT_TEXT = r"""(?P<text>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)"""
SCRIPT_COMMENT = re.compile(SCRIPT_TEXT + r"|/\*.*?\*/|(?m:(?:^|(?<=\s))//[^\n]*)", re.S)
SCRIPT_JOINS = re.compile(r"\b(?:join|resolve)\((?:[^()]|\(\))*$")
SCRIPT_NEXT_PART = re.compile(r"""\s*([,+])\s*(?:(['"`])([^'"`\n]*)\2|([\w.$\[\]]+))""")
SCRIPT_FOLDER = re.compile(r"""\.claude(?:/|['"`]\s*,\s*['"`])projects(?=['"`/])""")
SCRIPT_HOLE = re.compile(r"\$\{\s*([A-Za-z_$][\w$]*)\s*\}|\$\{[^}]*\}")
SCRIPT_QUOTED = r"""(?:'[^'\n]*'|"[^"\n]*"|`[^`$]*`)"""
SCRIPT_ARRAY = r"\[(?:%s|[^\]'\"`])*\]" % SCRIPT_QUOTED
SCRIPT_NAMED = re.compile(r"\b([A-Za-z_$][\w$]*)\s*(?::\s*[\w\[\]<>]+\s*)?=\s*(%s|%s)" % (SCRIPT_QUOTED, SCRIPT_ARRAY))
SCRIPT_LOOPED = re.compile(r"\bfor\s*\(\s*(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s+of\s+(%s|[A-Za-z_$][\w$]*)" % SCRIPT_ARRAY)
SCRIPT_MAPPED = re.compile(r"(%s|\b[A-Za-z_$][\w$]*)\.(?:map|flatMap|forEach)\(\s*(?:async\s*)?\(?\s*([A-Za-z_$][\w$]*)" % SCRIPT_ARRAY)
SCRIPT_LISTS = re.compile(r"\b(?:readdir|readdirSync|opendir|opendirSync|glob|globSync|scandir)\s*\(|\bnew\s+(?:Bun\.)?Glob\b")
SHELL_COMMENT = re.compile(r"(?m)(?:^|(?<=\s))#[^\n]*")
SHELL_VARIABLE = re.compile(r"(?m)^\s*(?:export\s+|local\s+|readonly\s+)?([A-Za-z_]\w*)=[^\n]*\.claude/projects[\"'}]*\s*(?:$|[;&])")
SHELL_LISTS = re.compile(r"\b(find|ls|rg|grep)(?=\s)")
SHELL_REST = re.compile(r"""(?:'[^'\n]*'|"(?:\\.|[^"\\\n])*"|\\\n|[^\n|;])*""")
SHELL_RECURSIVE = re.compile(r"\s(?:-[a-zA-Z0-9]*[rR][a-zA-Z0-9]*|--(?:dereference-)?recursive|--directories=recurse)(?=\s)")
SHELL_HOLE = re.compile(r"\$(?:\{(\w+)\}|\{[^}]*\}|(\w+))")
SHELL_NAMED = re.compile(r"""(?:^|(?<=[\s;&|(]))([A-Za-z_]\w*)=('[^'\n]*'|"[^"\n]*"|[^\s;&|'"()]+)""")
SHELL_LOOPED = re.compile(r"\bfor\s+([A-Za-z_]\w*)\s+in\s+([^\n;]*)")
SHELL_WORD = re.compile(r"""'[^'\n]*'|"[^"\n]*"|[^\s'"]+""")
FORMAT_HOLE = re.compile(r"\{[^{}]*\}")
PERCENT_HOLE = re.compile(r"%(?:\(\w*\))?[-#0-9.]*[sdr]")
HOLDERS = (ast.Tuple, ast.List, ast.Set, ast.Dict)
SAME_ITEMS = {"list", "tuple", "set", "frozenset", "sorted", "reversed", "iter"}


class Unread(Exception):
    pass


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


def on_itself(call):
    if isinstance(call.func, ast.Attribute):
        return isinstance(call.func.value, ast.Name) and call.func.value.id in ("self", "cls")
    return isinstance(call.func, ast.Name)


def fewest(texts):
    return set(sorted(texts, key=lambda t: (not FOLDER.search(t), ".claude" not in t, t != "~", "*" not in t, t))[:MOST_TEXTS])


def spelled(text, hole, texts_of):
    out, end = {""}, 0
    for found in hole.finditer(text):
        name = next((g for g in found.groups() if g), None)
        here = texts_of.get(name) or {UNKNOWN}
        out = fewest({before + text[end:found.start()] + t for before in out for t in here})
        end = found.end()
    return {before + text[end:] for before in out}


class PathReader:
    def __init__(self, tree):
        self.nodes = list(ast.walk(tree))
        self.texts_of, self.holders_of, self.being_read = {}, {}, set()
        self.functions = {n.name: n for n in self.nodes if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}
        for _ in range(MOST_ROUNDS):
            before = self.known()
            for node in self.nodes:
                self.learn(node)
            if self.known() == before:
                break

    def known(self):
        return ({name: set(texts) for name, texts in self.texts_of.items()},
                {name: len(holders) for name, holders in self.holders_of.items()})

    def put(self, name, node):
        got = self.text(node) - {""}
        if got:
            self.texts_of[name] = fewest(self.texts_of.get(name, set()) | got)
        for holder in self.holders(node):
            self.holders_of.setdefault(name, {})[id(holder)] = holder

    def put_all(self, target, value):
        if dotted(target):
            self.put(dotted(target), value)
        elif isinstance(target, (ast.Tuple, ast.List)) and isinstance(value, (ast.Tuple, ast.List)):
            for part, part_value in zip(target.elts, value.elts):
                self.put_all(part, part_value)

    def holders(self, node):
        if isinstance(node, HOLDERS):
            return [node]
        if isinstance(node, (ast.Name, ast.Attribute)):
            return list(self.holders_of.get(dotted(node), {}).values())
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
            return self.holders(node.left) + self.holders(node.right)
        if isinstance(node, ast.Call) and called(node) in SAME_ITEMS and node.args:
            return self.holders(node.args[0])
        return []

    def items(self, node):
        if isinstance(node, ast.Call) and called(node) == "enumerate" and node.args:
            return [ast.Tuple(elts=[ast.Constant(value=None), item]) for item in self.items(node.args[0])]
        if isinstance(node, ast.Call) and called(node) in ("items", "values") and isinstance(node.func, ast.Attribute):
            dicts = [h for h in self.holders(node.func.value) if isinstance(h, ast.Dict)]
            pairs = [(key, value) for held in dicts for key, value in zip(held.keys, held.values) if key is not None]
            return [ast.Tuple(elts=[key, value]) if called(node) == "items" else value for key, value in pairs]
        return [item for held in self.holders(node)
                for item in (held.keys if isinstance(held, ast.Dict) else held.elts) if item is not None]

    def learn(self, node):
        if isinstance(node, ast.Assign):
            for target in node.targets:
                self.put_all(target, node.value)
        elif isinstance(node, (ast.For, ast.AsyncFor, ast.comprehension)):
            for item in self.items(node.iter):
                self.put_all(node.target, item)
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
            out = fewest({before + (between if i else "") + text for before in out for text in self.text(part)})
        return out

    def filled(self, template, hole, values):
        place = itertools.count()
        numbered, fields = hole.subn(lambda found: UNKNOWN + "<%d>" % next(place), template)
        texts_of = {str(i): self.text(value) for i, value in enumerate(values)} if fields == len(values) else {}
        return spelled(numbered, re.compile(UNKNOWN + r"<(\d+)>"), texts_of)

    def text(self, node):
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
                return self.filled(left.value, PERCENT_HOLE, node.right.elts if isinstance(node.right, ast.Tuple) else [node.right])
        if isinstance(node, ast.Subscript):
            values = [value for held in self.holders(node.value)
                      for value in (held.values if isinstance(held, ast.Dict) else held.elts)]
            return fewest(set().union(*(self.text(value) for value in values))) or {UNKNOWN}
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
        if name == "format" and attribute and isinstance(call.func.value, ast.Constant) and isinstance(call.func.value.value, str):
            return self.filled(call.func.value.value, FORMAT_HOLE, [] if call.keywords else call.args)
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
            return fewest(out) or {UNKNOWN}
        return {UNKNOWN}

    def listed(self, call):
        name = called(call)
        if name in self.functions and on_itself(call):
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
    if SESSION_ID.search(below):
        return True
    parts = [part for part in below.split("/") if part]
    could_be_one = parts if "**" in parts else parts[:PROJECT_AND_SESSION] + parts[-1:]
    return any(UNKNOWN_BEFORE_ANY_STAR.match(part) for part in could_be_one)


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
    def kept(found):
        return found.groupdict().get("text") or "\n" * found.group(0).count("\n")

    return comment.sub(kept, text)


def line_at(text, place):
    return text.count("\n", 0, place) + 1


def script_below(code, folder):
    rest = re.compile(r"[^'\"`\n]*").match(code, folder.end())
    below = rest.group(0)
    joins = SCRIPT_JOINS.search(code, max(0, folder.start() - 200), folder.start()) is not None
    place = rest.end() + 1
    while True:
        part = SCRIPT_NEXT_PART.match(code, place)
        if part is None or (part.group(1) == "," and not joins):
            return below
        below += ("/" if part.group(1) == "," else "") + ("${%s}" % part.group(4) if part.group(2) is None else part.group(3))
        place = part.end()


def script_texts(code):
    arrays, texts_of = {}, {}

    def put(name, value):
        got = {quoted[1:-1] for quoted in re.findall(SCRIPT_QUOTED, value) or arrays.get(value, [])} - {""}
        if got:
            texts_of[name] = fewest(texts_of.get(name, set()) | got)

    for name, value in SCRIPT_NAMED.findall(code):
        if value.startswith("["):
            arrays.setdefault(name, []).extend(re.findall(SCRIPT_QUOTED, value))
        else:
            put(name, value)
    for name, value in SCRIPT_LOOPED.findall(code):
        put(name, value)
    for value, name in SCRIPT_MAPPED.findall(code):
        put(name, value)
    return texts_of


def script_lines(text):
    code = without(SCRIPT_COMMENT, text)
    if READER in code or ".jsonl" not in code:
        return []
    texts_of = script_texts(code)
    if all(one_session(below) for folder in SCRIPT_FOLDER.finditer(code)
           for below in spelled(script_below(code, folder), SCRIPT_HOLE, texts_of)):
        return []
    return [line_at(code, found.start()) for found in SCRIPT_LISTS.finditer(code)][:1]


def shell_lines(text):
    code = without(SHELL_COMMENT, text)
    if READER in code:
        return []
    names = "".join(r"|\$\{?%s\b" % name for name in SHELL_VARIABLE.findall(code))
    folder = re.compile(r"(?:\.claude/projects(?=[\s\"'/}]|$)%s)([^\s|;&)]*)" % names)
    texts_of = {}
    for name, value in SHELL_NAMED.findall(code) + SHELL_LOOPED.findall(code):
        got = {word.strip("'\"") for word in SHELL_WORD.findall(value) if "$" not in word and "`" not in word} - {""}
        if got:
            texts_of[name] = fewest(texts_of.get(name, set()) | got)

    def lists_folder(found):
        rest = SHELL_REST.match(code, found.end()).group(0)
        if found.group(1) == "grep" and not SHELL_RECURSIVE.search(rest):
            return False
        return any(not one_session(below) for named in folder.finditer(rest)
                   for below in spelled(re.sub(r"^\}|[\"']", "", named.group(1)), SHELL_HOLE, texts_of))

    return sorted({line_at(code, found.start()) for found in SHELL_LISTS.finditer(code) if lists_folder(found)})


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


def shell_words():
    spec = importlib.util.spec_from_file_location(
        "shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def script_written_by(line):
    written = [found.group(1) for found in WRITTEN_TO.finditer(line)]
    for found in WRITTEN_BY_TEE.finditer(line):
        written += [word.strip("'\"") for word in found.group(1).split()]
    for path in written:
        language = BY_ENDING.get(os.path.splitext(path)[1].lower())
        if language is not None:
            return path, language
    return None


def fed_scripts(command):
    words = shell_words()
    bodies, spans = [], []
    try:
        words.commands(command, "", heredocs=bodies, spans=spans)
    except words.Unreadable as e:
        raise Unread(str(e) or "the shell reader could not follow it")
    for (_quoted, before, body), (opener, _start, _end) in zip(bodies, spans):
        line = NEXT_COMMAND.split(before)[-1] + NEXT_COMMAND.split(command[opener:].split("\n", 1)[0])[0]
        written = script_written_by(line)
        if written is not None:
            yield written + (body, [body])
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
