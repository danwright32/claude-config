#!/usr/bin/env python3
import sys

sys.dont_write_bytecode = True

import ast
import importlib.util
import itertools
import os
import re
from collections import namedtuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import script_tree  # noqa: E402

FOLDER = re.compile(r"(?:^|[/~\0])\.claude/+projects(?:/|$)")
UNKNOWN = "\0"
QUOTED_STAR = "\1"
MOST_TEXTS = 12
MOST_ROUNDS = 6

Listing = namedtuple("Listing", "line path shallow names every_name")

WALKS = {"walk", "fwalk"}
LISTS = {"listdir", "scandir", "readdir", "readdirSync", "opendir", "opendirSync", "readDir", "readDirSync"}
GLOBS = {"glob", "iglob", "rglob", "iterdir", "globSync", "globby", "fg"}
SCANS = {"scan", "scanSync"}
RUNS = {"run", "Popen", "call", "check_call", "check_output", "popen", "system", "getoutput", "getstatusoutput",
        "exec", "execSync", "execFile", "execFileSync", "spawn", "spawnSync", "$"}
MOVES = {"chdir"}
BASES = {"root_dir", "cwd"}
FIRST_WORDS = {"top", "path", "pathname", "pattern"}
SAME_PATH = {"expanduser", "str", "Path", "PurePath", "realpath", "abspath", "escape", "expandvars", "fspath", "normpath",
             "resolve", "sorted", "list", "String", "toString", "normalize", "realpathSync", "trim", "Glob", "fileURLToPath"}
SAME_ITEMS = {"list", "tuple", "set", "frozenset", "sorted", "reversed", "iter"}
SOME_ITEMS = {"filter", "sort", "slice", "reverse", "toSorted", "toReversed"}
ITSELF = {"self", "cls", "this"}
HOLDERS = (ast.Tuple, ast.List, ast.Set, ast.Dict)
FORMAT_HOLE = re.compile(r"\{[^{}]*\}")
PERCENT_HOLE = re.compile(r"%(?:\(\w*\))?[-#0-9.]*[sdr]")
NUMBERED_HOLE = re.compile(UNKNOWN + r"<(\d+)>")


class Unread(Exception):
    pass


def shell_words():
    if "shell_words" not in sys.modules:
        spec = importlib.util.spec_from_file_location(
            "shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py"))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        sys.modules["shell_words"] = module
    return sys.modules["shell_words"]


def fewest(texts):
    if len(texts) <= MOST_TEXTS:
        return set(texts)
    return set(sorted(texts, key=lambda t: (not FOLDER.search(t), ".claude" not in t, t != "~", t.count("/"), t))[:MOST_TEXTS])


def joined(parts, between=""):
    out = {""}
    for i, texts in enumerate(parts):
        out = fewest({before + (between if i else "") + text for before in out for text in texts})
    return out


def added(held, ends):
    return fewest({text if text.endswith(end) else text + end for text in held - {UNKNOWN} or {""} for end in ends})


def relative(path):
    return path[:1] not in ("/", "~", UNKNOWN) and ".claude" not in path


def under(bases, path):
    return {base.rstrip("/") + "/" + ("" if path == "." else path[2:] if path.startswith("./") else path) for base in bases}


def dotted(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        inner = dotted(node.value)
        return inner + "." + node.attr if inner else None
    return None


def on_itself(call):
    if isinstance(call.func, ast.Attribute):
        return isinstance(call.func.value, ast.Name) and call.func.value.id in ITSELF
    return isinstance(call.func, ast.Name)


class TreeReader:
    def __init__(self, nodes, other_names):
        self.nodes, self.other_names = nodes, other_names
        self.texts_of, self.holders_of, self.moved = {"process.env.HOME": {"~"}}, {}, set()
        self.functions = {n.name: n for n in nodes if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)) and n.name}
        self.returned = {name: [n.value for n in ast.walk(function) if isinstance(n, ast.Return) and n.value is not None]
                         for name, function in self.functions.items()}
        for _ in range(MOST_ROUNDS):
            before, self.this_round = self.known(), set()
            for node in nodes:
                self.learn(node)
            for name, values in self.returned.items():
                for value in values:
                    self.put(name + "()", value)
            if self.known() == before:
                break

    def known(self):
        return {name: set(texts) for name, texts in self.texts_of.items()}, set(self.moved)

    def called(self, call):
        name = call.func.attr if isinstance(call.func, ast.Attribute) else call.func.id if isinstance(call.func, ast.Name) else ""
        return self.other_names.get(name, name)

    def put_texts(self, name, texts):
        held = self.texts_of.get(name, set())
        if texts - {""} - held:
            self.texts_of[name] = fewest(held | texts - {""})

    def put(self, name, node):
        self.put_texts(name, self.text(node))
        self.put_texts(name + "[]", self.item_texts(node))
        for holder in self.holders(node):
            self.holders_of.setdefault(name, {})[id(holder)] = holder
            if (name, id(holder)) in self.this_round:
                continue
            self.this_round.add((name, id(holder)))
            if isinstance(holder, ast.Dict):
                pairs = [(key.value, value) for key, value in zip(holder.keys, holder.values) if isinstance(key, ast.Constant)]
                values = holder.values
            else:
                pairs, values = list(enumerate(holder.elts)), holder.elts
            for key, value in pairs:
                self.put_texts("%s[%r]" % (name, key), self.text(value))
            for value in values:
                self.put_texts(name + "[]", self.text(value))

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
        if isinstance(node, ast.Call) and self.called(node) in SAME_ITEMS and node.args:
            return self.holders(node.args[0])
        return []

    def items(self, node):
        name = self.called(node) if isinstance(node, ast.Call) else ""
        if name == "enumerate" and node.args:
            return [ast.Tuple(elts=[ast.Constant(value=None), item]) for item in self.items(node.args[0])]
        if name in ("items", "values") and isinstance(node.func, ast.Attribute):
            dicts = [h for h in self.holders(node.func.value) if isinstance(h, ast.Dict)]
            pairs = [(key, value) for held in dicts for key, value in zip(held.keys, held.values) if key is not None]
            return [ast.Tuple(elts=[key, value]) if name == "items" else value for key, value in pairs]
        return [item for held in self.holders(node)
                for item in (held.keys if isinstance(held, ast.Dict) else held.elts) if item is not None]

    def item_texts(self, node):
        if isinstance(node, (ast.Name, ast.Attribute)):
            return set(self.texts_of.get("%s[]" % dotted(node), set()))
        if isinstance(node, (ast.ListComp, ast.GeneratorExp, ast.SetComp)):
            return self.text(node.elt)
        if isinstance(node, (ast.Await, ast.Starred)):
            return self.item_texts(node.value)
        if isinstance(node, ast.BoolOp):
            return set().union(*(self.item_texts(value) for value in node.values))
        if isinstance(node, ast.IfExp):
            return self.item_texts(node.body) | self.item_texts(node.orelse)
        if isinstance(node, ast.Subscript) and isinstance(node.slice, ast.Slice):
            return self.item_texts(node.value)
        if not isinstance(node, ast.Call):
            return set()
        name, attribute = self.called(node), isinstance(node.func, ast.Attribute)
        if name in SAME_ITEMS and node.args:
            return self.item_texts(node.args[0])
        if name in SOME_ITEMS and attribute:
            return self.item_texts(node.func.value)
        if name in ("map", "flatMap") and attribute and node.args and isinstance(node.args[0], ast.FunctionDef):
            return set().union(set(), *(self.text(n.value) for n in node.args[0].body))
        if name in self.functions and on_itself(node):
            return set(self.texts_of.get(name + "()[]", set()))
        if name in LISTS:
            whole = name == "scandir"
            return {path.rstrip("/") + "/*" for path, _ in self.listed(node)} if whole else {"*"}
        if name in GLOBS:
            return {path for path, _ in self.listed(node)}
        return set()

    def learn(self, node):
        if isinstance(node, ast.Assign):
            for target in node.targets:
                self.put_all(target, node.value)
        elif isinstance(node, ast.AugAssign):
            name = dotted(node.target)
            if name and isinstance(node.op, (ast.Add, ast.Div)):
                ends = joined([{"/" if isinstance(node.op, ast.Div) else ""}, self.text(node.value)])
                self.put_texts(name, added(self.texts_of.get(name, set()), ends))
        elif isinstance(node, (ast.For, ast.AsyncFor, ast.comprehension)):
            if dotted(node.target):
                self.put_texts(dotted(node.target), self.item_texts(node.iter))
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
        name = self.called(call)
        if name in MOVES and call.args:
            self.moved |= {text for text in self.text(call.args[0]) if FOLDER.search(text)}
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

    def together(self, nodes, between):
        return joined((self.text(node) for node in nodes), between)

    def filled(self, pattern, hole, values):
        place = itertools.count()
        numbered, fields = hole.subn(lambda found: UNKNOWN + "<%d>" % next(place), pattern)
        texts = [self.text(value) for value in values] if fields == len(values) else [{UNKNOWN}] * fields
        parts = NUMBERED_HOLE.split(numbered)
        return joined({part} if i % 2 == 0 else texts[int(part)] for i, part in enumerate(parts))

    def text(self, node):
        if isinstance(node, ast.Constant):
            return {node.value} if isinstance(node.value, str) else {UNKNOWN}
        if isinstance(node, ast.JoinedStr):
            return self.together(node.values, "")
        if isinstance(node, (ast.FormattedValue, ast.Await, ast.Starred)):
            return self.text(node.value)
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Div)):
            return self.together([node.left, node.right], "/" if isinstance(node.op, ast.Div) else "")
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Mod):
            left = node.left
            if isinstance(left, ast.Constant) and isinstance(left.value, str):
                return self.filled(left.value, PERCENT_HOLE, node.right.elts if isinstance(node.right, ast.Tuple) else [node.right])
        if isinstance(node, ast.BoolOp):
            return set().union(*(self.text(value) for value in node.values))
        if isinstance(node, ast.IfExp):
            return self.text(node.body) | self.text(node.orelse)
        if isinstance(node, ast.Subscript):
            name = dotted(node.value)
            key = "%s[%r]" % (name, node.slice.value) if isinstance(node.slice, ast.Constant) else None
            return set(self.texts_of.get(key) or self.texts_of.get("%s[]" % name) or {UNKNOWN})
        if isinstance(node, (ast.Name, ast.Attribute)):
            return self.text_of_name(node)
        if isinstance(node, ast.Call):
            return self.text_of_call(node)
        return {UNKNOWN}

    def text_of_name(self, node):
        got = self.texts_of.get(dotted(node))
        if got is None and isinstance(node, ast.Attribute):
            owner = dotted(node.value)
            got = self.texts_of.get("%s[%r]" % (owner, node.attr)) or self.texts_of.get("*." + node.attr)
            if got is None and owner in ITSELF:
                got = self.texts_of.get(node.attr)
            if got is None and node.attr == "name":
                got = {text.rstrip("/").rsplit("/", 1)[-1] for text in self.text(node.value)}
            if got is None and node.attr == "path":
                got = {text for text in self.text(node.value) if "/" in text}
        return set(got) if got else {UNKNOWN}

    def text_of_call(self, call):
        name, attribute = self.called(call), isinstance(call.func, ast.Attribute)
        if name in self.functions and on_itself(call):
            return set(self.texts_of.get(name + "()", {UNKNOWN}))
        if name == "joinpath":
            return self.together([call.func.value] + call.args, "/") if attribute else {UNKNOWN}
        if name == "join" and attribute and len(call.args) == 1:
            if isinstance(call.func.value, ast.Constant):
                return self.of_parts(call.args[0], call.func.value.value)
            if isinstance(call.args[0], ast.Constant) and self.holders(call.func.value):
                return self.of_parts(call.func.value, call.args[0].value)
        if name in ("join", "Path", "PurePath") and call.args or name == "resolve" and len(call.args) > 1:
            return self.together(call.args, "/")
        if name == "format" and attribute and isinstance(call.func.value, ast.Constant) and isinstance(call.func.value.value, str):
            return self.filled(call.func.value.value, FORMAT_HOLE, [] if call.keywords else call.args)
        if name in ("get", "getenv", "pop") and len(call.args) > 1:
            return self.text(call.args[1]) | {UNKNOWN}
        if name in ("home", "homedir"):
            return {"~"}
        if name in SAME_PATH:
            if call.args:
                return self.text(call.args[0])
            if attribute:
                return self.text(call.func.value)
        return {UNKNOWN}

    def of_parts(self, node, between):
        held = [h for h in self.holders(node) if not isinstance(h, ast.Dict)]
        if not held or not isinstance(between, str):
            return {UNKNOWN}
        return fewest(set().union(*(self.together(h.elts, between) for h in held)))

    def option(self, call, names):
        for keyword in call.keywords:
            if keyword.arg in names:
                return self.text(keyword.value)
        for given in call.args:
            for held in self.holders(given) if isinstance(given, (ast.Dict, ast.Name)) else []:
                for key, value in zip(held.keys, held.values) if isinstance(held, ast.Dict) else []:
                    if isinstance(key, ast.Constant) and key.value in names:
                        return self.text(value)
        return set()

    def first(self, call):
        if call.args:
            items = self.item_texts_of_holder(call.args[0])
            return items or self.text(call.args[0])
        return self.option(call, FIRST_WORDS)

    def item_texts_of_holder(self, node):
        return set().union(set(), *(self.text(v) for v in node.elts)) if isinstance(node, (ast.List, ast.Tuple)) else set()

    def listed(self, call):
        name, attribute = self.called(call), isinstance(call.func, ast.Attribute)
        if name == "sync" and attribute:
            name = self.other_names.get(dotted(call.func.value), dotted(call.func.value))
        if name in self.functions and on_itself(call):
            return []
        shallow, first = False, self.first(call)
        if name in WALKS or name in LISTS:
            shallow = name in LISTS and not self.option(call, {"recursive"})
            if not first:
                first = self.text(call.func.value) if name == "walk" and attribute else {"."}
        elif name in SCANS and attribute:
            patterns = self.text(call.func.value)
            bases = self.option(call, BASES) or first
            first = {path for pattern in patterns for path in under(bases, pattern)}
        elif name in GLOBS:
            receiver = self.text(call.func.value) if attribute else set()
            under_receiver = {text.rstrip("/") + "/" + pattern for text in receiver for pattern in first or {"*"}
                              if FOLDER.search(text) or relative(pattern)}
            first = {path for path in under_receiver if FOLDER.search(path)} or first
            bases = self.option(call, BASES)
            if bases:
                first = {path for pattern in first for path in (under(bases, pattern) if relative(pattern) else {pattern})}
        else:
            return []
        moved = {path for text in first if relative(text) for path in under(self.moved, text)}
        return [(path, shallow or name in GLOBS and path.endswith("projects/*")) for path in first | moved]

    def listings(self):
        for node in self.nodes:
            if not isinstance(node, ast.Call):
                continue
            for path, shallow in self.listed(node):
                yield Listing(node.lineno, path, shallow, [], False)
            if self.called(node) in RUNS and node.args:
                yield from self.run(node)

    def run(self, call):
        held = [[h.elts for h in self.holders(a) if isinstance(h, (ast.List, ast.Tuple))] for a in call.args]
        commands = held[0] or [[call.args[0]] + words for words in next(filter(None, held[1:]), [])]
        if not commands:
            for text in self.text(call.args[0]):
                if ".claude" in text:
                    try:
                        found = ShellReader(text).listings()
                    except Unread:
                        continue
                    yield from (listing._replace(line=call.lineno) for listing in found)
        for words in filter(None, commands):
            yield from command_listings(
                call.lineno, [Word({text.replace("*", QUOTED_STAR) for text in self.text(w)}) for w in words], set())

    def spelled(self):
        for node in self.nodes:
            if isinstance(node, (ast.Call, ast.BinOp, ast.JoinedStr)):
                yield from self.text(node)


Word = namedtuple("Word", "texts")

PIECE = re.compile(r"""(?P<blank>(?:\s|\\\n)+)
|(?P<single>\$?'[^']*')
|(?P<double>\$?"(?:\\.|[^"\\])*")
|(?P<hole>\$\{(?:[^{}]|\{[^{}]*\})*\}|\$\w+|\$[@*\#?$!-]|\$\(\)|\$\([^()]*\)|`[^`]*`)
|(?P<escaped>\\.)
|(?P<sent>\d*[<>]+&?\d*)
|(?P<paren>[()])
|(?P<plain>.)""", re.X | re.S)
HOLE = re.compile(r"\$\{(?:[^{}]|\{[^{}]*\})*\}|\$\w+|\$[@*#?$!-]|\$\([^()]*\)|`[^`]*`")
HOLDS = re.compile(r"\$?\{?(\w+)(?:\[[^\]]*\])?(?:(:?[-=])(.*)|(%%?)(.*))?\}?$", re.S)
NAMES_IT = re.compile(r"([A-Za-z_]\w*)\+?=")
HEADER = re.compile(r"\s*(?:function\s+([\w:-]+)\s*(?:\(\s*\))?|([\w:-]+)\s*\(\s*\))\s*\{?")
LEADS = {"do", "then", "else", "elif", "if", "while", "until", "!", "{", "time", "command", "sudo", "nohup", "exec"}
LOCALS = {"local", "declare", "typeset"}
DECLARES = LOCALS | {"export", "readonly"}
GREPS = {"grep", "egrep", "fgrep", "zgrep"}
PATTERN_OPTIONS = {"--regexp", "--file"}
BOTH_VALUES = {"--after-context", "--before-context", "--context", "--max-count"}
GREP_VALUES = "ABCDdm", BOTH_VALUES | {"--include", "--exclude", "--exclude-dir", "--exclude-from", "--label"}
RG_VALUES = "ABCEMTdgjmrt", BOTH_VALUES | {"--glob", "--iglob", "--type", "--type-not", "--max-depth", "--replace", "--sort",
                                          "--sortr", "--threads", "--encoding", "--max-columns", "--ignore-file", "--color"}
SHELLS = {"bash", "sh", "zsh"}
RECURSIVE = re.compile(r"-[a-zA-Z0-9]*[rR][a-zA-Z0-9]*$|--(?:dereference-)?recursive$|--directories=recurse$")
FIND_NAMES = {"-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename"}
FIND_FIRST = {"-L", "-H", "-P", "-E", "-X"}
ENV_VALUES = {"-u", "-P", "-C"}


def cut(text):
    words, pieces, at = [], None, 0
    while at < len(text):
        found = PIECE.match(text, at)
        kind, value, at = found.lastgroup, found.group(0), found.end()
        if kind in ("blank", "sent", "paren"):
            if pieces is not None:
                words.append(pieces)
            pieces = None
            if kind == "paren":
                words.append([(value, "paren")])
            continue
        pieces = [] if pieces is None else pieces
        if kind == "single":
            pieces.append((value.lstrip("$")[1:-1], "quoted"))
        elif kind == "double":
            inside, start = value.lstrip("$")[1:-1], 0
            pieces.append(("", "quoted"))
            for hole in HOLE.finditer(inside):
                pieces += [(inside[start:hole.start()], "quoted"), (hole.group(0), "quoted hole")]
                start = hole.end()
            pieces.append((inside[start:], "quoted"))
        else:
            pieces.append((value[1:] if kind == "escaped" else value, "quoted" if kind == "escaped" else kind))
    return words + ([pieces] if pieces is not None else [])


def plain(word):
    return "".join(value for value, kind in word) if all(kind == "plain" for _, kind in word) else None


def naming(word):
    return NAMES_IT.match("".join(value for value, kind in word if kind == "plain")) if word[0][1] == "plain" else None


def after_settings(command):
    at, by_env = 0, False
    while at < len(command):
        first = plain(command[at]) or ""
        if os.path.basename(first) == "env":
            by_env = True
        elif by_env and first in ENV_VALUES:
            at += 1
        elif not naming(command[at]) and not (by_env and first.startswith("-")):
            break
        at += 1
    return command[at:] or command


class ShellReader:
    def __init__(self, text, texts_of=None):
        words = shell_words()
        self.text, self.bodies, self.spans, self.parts = text, [], [], []
        try:
            commands = words.commands(text, "", heredocs=self.bodies, spans=self.spans, parts=self.parts)
        except words.Unreadable as e:
            raise Unread(str(e) or "the shell reader could not follow it")
        self.commands, self.functions, last, inside = [], set(), {}, []
        for folder, command in commands:
            at = text.find(command, last.get(command, 0))
            last[command] = at + 1
            line = text.count("\n", 0, max(at, 0) + len(command) - len(command.lstrip())) + 1
            header = HEADER.match(command)
            if header:
                name = header.group(1) or header.group(2)
                self.functions.add(name)
                command = command[header.end():]
                if header.group(0).endswith("{"):
                    inside.append(name)
            cut_up = cut(words.bare(command))
            while cut_up and plain(cut_up[0]) in LEADS:
                if plain(cut_up[0]) == "{":
                    inside.append(None)
                cut_up = cut_up[1:]
            self.commands.append((line, folder, cut_up, next((name for name in reversed(inside) if name), "")))
            if cut_up and plain(cut_up[0]) == "}" and inside:
                inside.pop()
        self.texts_of, self.within = {"HOME": {"~"}} if texts_of is None else texts_of, ""
        for _ in range(MOST_ROUNDS):
            before = {name: set(texts) for name, texts in self.texts_of.items()}
            for _, _, command, self.within in self.commands:
                self.learn(command)
            if self.texts_of == before:
                break

    def put(self, name, texts):
        self.texts_of[name] = fewest(self.texts_of.get(name, set()) | (texts - {""}) or {UNKNOWN})

    def learn(self, command):
        if not command:
            return
        first, run = plain(command[0]), after_settings(command)
        own = "%s " % self.within if self.within and first in LOCALS else ""
        if first == "for" and len(command) > 2:
            for word in command[3:]:
                self.put(plain(command[1]) or "", self.spelled_word(word, assigned=True))
            return
        if first in DECLARES:
            command = command[1:]
        for i, word in enumerate(command):
            named = naming(word)
            if named is None and first in DECLARES:
                continue
            if named is None:
                break
            name = own + named.group(1)
            if not own and "%s %s" % (self.within, name) in self.texts_of:
                name = "%s %s" % (self.within, name)
            if i + 1 < len(command) and command[i + 1] == [("(", "paren")] and named.string == named.group(0):
                for item in command[i + 2:]:
                    self.put(name, self.spelled_word(item, assigned=True))
                break
            texts = self.spelled_word(word[named.end():], assigned=True)
            self.put(name, added(self.texts_of.get(name, set()), texts) if named.group(0).endswith("+=") else texts)
        if plain(run[0]) in self.functions:
            for i, word in enumerate(run[1:], 1):
                self.put("%s %d" % (plain(run[0]), i), {text for text in self.spelled_word(word) if ".claude" in text} | {UNKNOWN})

    def hole(self, value):
        held = HOLDS.match(value)
        if held is None or value.startswith(("`", "$(")):
            return {UNKNOWN}
        name, fallback, other, cut_off, ending = held.groups()
        texts = set(self.texts_of.get("%s %s" % (self.within, name)) or self.texts_of.get(name) or {UNKNOWN})
        if fallback:
            texts |= {text for word in cut(other.rstrip("}")) for text in self.spelled_word(word, assigned=True)}
        ending = (ending or "").rstrip("}")
        if cut_off and ending and not set(ending) & set("*?[$"):
            texts = {text[:-len(ending)] if text.endswith(ending) else text for text in texts}
        return texts

    def spelled_word(self, word, assigned=False):
        def texts(value, kind):
            got = self.hole(value) if kind.endswith("hole") else {value}
            return {text.replace("*", QUOTED_STAR) for text in got} if kind.startswith("quoted") and not assigned else got

        return joined(texts(value, kind) for value, kind in word)

    def listings(self):
        for line, folder, command, self.within in self.commands:
            if not command:
                continue
            command = after_settings(command)
            words = [Word(self.spelled_word(word)) for word in command]
            moved = {text for w in cut(folder) for text in self.spelled_word(w, assigned=True)} if folder else set()
            yield from command_listings(line, words, moved)
            first = plain(command[0]) or ""
            if os.path.basename(first) in SHELLS or first == "eval":
                for i, word in enumerate(command[1:], 1):
                    if first == "eval" or re.match(r"-[a-z]*c$", plain(command[i - 1]) or ""):
                        yield from self.handed(line, self.spelled_word(word, assigned=True))

    def handed(self, line, texts):
        for text in texts:
            if ".claude" in text:
                try:
                    found = ShellReader(text, self.texts_of).listings()
                    yield from [listing._replace(line=line) for listing in found]
                except Unread:
                    continue

    def spelled(self):
        for _, _, command, self.within in self.commands:
            for word in command:
                yield from self.spelled_word(word, assigned=True)


def searched(values, given, said):
    letters, long_names = values
    cluster = re.compile("-[^-%sef]*([%sef])(.*)$" % (letters, letters), re.S)
    places, has_pattern, words = [], "--files" in said, zip(given, said)
    for texts, word in words:
        if word == "--":
            places += [rest for rest, _ in words]
        elif word.startswith("--"):
            name, joined_value, _ = word.partition("=")
            has_pattern = has_pattern or name in PATTERN_OPTIONS
            if not joined_value and (name in PATTERN_OPTIONS or name in long_names):
                next(words, None)
        elif word.startswith("-"):
            found = cluster.match(word)
            has_pattern = has_pattern or bool(found) and found.group(1) in "ef"
            if found and not found.group(2):
                next(words, None)
        else:
            places.append(texts)
    return places if has_pattern else places[1:]


def command_listings(line, words, moved):
    program = os.path.basename(min(words[0].texts, default=""))
    if program in ("[[", "case"):
        return
    given = [word.texts for word in words[1:]]
    said = [min(texts, default="").replace(QUOTED_STAR, "*") for texts in given]
    options = {word for word in said if word.startswith("-")}

    def placed(texts, by_itself):
        for text in texts:
            if FOLDER.search(text) and not relative(text):
                yield text
            elif relative(text) and (by_itself or "*" in text or text in (".", "./")):
                yield from (path for path in under(moved, text) if FOLDER.search(path))

    for texts in [words[0].texts] + given:
        for path in placed(texts, False):
            if "*" in path:
                yield Listing(line, path, path.rstrip("/").endswith("projects/*") and program != "ls", [], False)

    names, every_name, places = [], "-o" in options or "-or" in options, given
    if program == "find":
        first = next((i for i, word in enumerate(said) if word.startswith(("-", "(", "!")) and word not in FIND_FIRST), len(said))
        places = [texts for texts, word in zip(given[:first], said) if word not in FIND_FIRST]
        names = [said[i + 1] for i, word in enumerate(said[:-1]) if word in FIND_NAMES and said[i - 1] not in ("!", "-not")]
    elif program == "ls":
        places = [texts for texts, word in zip(given, said) if not word.startswith("-")]
    elif program == "rg" or program in GREPS and any(RECURSIVE.match(option) for option in options):
        names = [word.split("=", 1)[1] for word in said if word.startswith(("--include=", "--glob="))]
        names += [said[i + 1] for i, word in enumerate(said[:-1]) if word in ("-g", "--glob", "--include")]
        names = [name for name in names if not name.startswith("!")]
        places = searched(RG_VALUES if program == "rg" else GREP_VALUES, given, said)
    else:
        return
    if not places:
        places = [{"."}]
    only_the_top = program == "ls" and not any(re.match(r"-[a-zA-Z0-9]*R", option) for option in options) \
        or program == "find" and "-maxdepth" in said[:-1] and said[said.index("-maxdepth") + 1] == "1"
    for texts in places:
        for path in placed(texts, True):
            path = path.replace(QUOTED_STAR, "*")
            yield Listing(line, path, only_the_top and path.rstrip("/").endswith("projects"), names, every_name)


def python_reader(text):
    try:
        tree = ast.parse(text)
    except (SyntaxError, ValueError, RecursionError) as e:
        raise Unread(getattr(e, "msg", None) or str(e))
    nodes = list(ast.walk(tree))
    other_names = {alias.asname: alias.name for node in nodes if isinstance(node, ast.ImportFrom)
                   for alias in node.names if alias.asname}
    return read_tree(nodes, other_names)


def script_reader(text):
    try:
        tree = script_tree.Tree(text)
    except RecursionError:
        raise Unread("it nests too deeply")
    return read_tree(tree.nodes, tree.other_names)


def read_tree(nodes, other_names):
    try:
        return TreeReader(nodes, other_names)
    except RecursionError:
        raise Unread("it nests too deeply")
