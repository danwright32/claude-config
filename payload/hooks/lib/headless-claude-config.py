#!/usr/bin/env python3
"""Every headless `claude -p` launch must decide what config it loads (claude-config#538) and how
long its prompt is cached (claude-config#1601).

CONFIG. A headless run inherits the whole global CLAUDE.md and every lessons index file unless
something says otherwise, and nothing in the call shows it: measured 2026-09-23, the findings
harvester took 64,868 input tokens with them and 29,663 without, on every harvest. So each launch
this finds must either switch the config off on the launch itself (CLAUDE_CODE_DISABLE_CLAUDE_MDS=1
on the launch, as defined below) or carry a `# claude-mds-ok: <reason>` comment in the comment block
directly above the statement, saying why it keeps the config or how it already excludes it.

PROMPT CACHE LIFETIME. A headless run writes its prompt to the ONE HOUR cache by default, at twice
the input price, inside the plan's included usage, and always where settings.json sets
promptCacheTtl to 1h, which the shared settings do on both Macs (#4409); nothing in the call shows
it either: in the week to 2026-10-23 headless runs wrote 113.4M tokens there and almost never read
them back (#1573). A choice on the launch ranks above that setting. So each
launch must also either choose on the launch itself, with DISABLE_PROMPT_CACHING=1 (no cache) or
CLAUDE_CODE_PROMPT_CACHE_TTL=<lifetime> (5m costs 1.25 times the input price to write), or carry a
`# prompt-cache-ok: <reason>` comment directly above the statement saying why the default is right.

The two are separate decisions with separate messages: a marker for one never answers the other.
"On the launch" means anywhere in the statement BEFORE the launch words, on their line or an
earlier one: in shell, the backslash continued lines before it (so an export in the subshell that
line opens counts); in Python, the statement the argv list belongs to, found by parsing the file.
Anything after the launch words, on any line, is an argument to claude and not its environment.

TOOLS (claude-config#4114). A headless run that names no tools has Claude Code's default set, a
shell included, and where it also inherits the session's permission mode it can run the scripts of
whatever project it is started in: the lessons review did, while reviewing. So each launch must
name its tools among its own arguments, AFTER the launch words, with --tools, and name none beyond
READ_ONLY_TOOLS: `--tools ""` for a run that answers from its input alone, or any of Read, Grep and
Glob for one that reads files. Every --tools on the launch is read, with every word after it up to
the next option, since the option takes a list. A value the scan cannot read in full is not a
decision: a variable, an expression or a substitution in place of its words or anywhere among them
(the one word it cannot read may be the one that names the shell), or nothing at all. In shell the
arguments are the rest of the command over its continued lines, with each redirection taken out and
the words after it kept, and with each array the command expands written out where it is expanded.
An array the file fills in more than one place cannot be read where a --tools value is still open
at the end of one of its parts, because which part follows at run time is not in the file. In a
Python file that will not parse, a list still open at the end of the launch's line cannot be read
either. What is read is the value of --tools and nothing else: a variable or a starred item
elsewhere among the arguments is taken for what its place says it is, another option's value or the
prompt, so a launch that builds an option out of one is not caught here. No comment excuses a
launch from this one: a launch that must run a command is a change to this file, made on purpose.

SETTINGS (claude-config#4114). A headless run that does not say which settings it loads reads the
.claude/settings.json and settings.local.json of whatever folder it starts in, and those can name a
program Claude Code runs itself and set its environment: measured on Claude Code 2.1.336
(2026-12-04), a project's apiKeyHelper ran and its env block reached the process in a launch shaped
like the lessons review's, and --setting-sources user stopped both. So each launch must also give
--setting-sources, among its own arguments, with a value naming no source beyond SAFE_SOURCES: `user`
for one that keeps the user's own settings, or "" for one that loads none. Every --setting-sources
on the launch is read, one word each, and it is read the way --tools is: a value the scan cannot
read, another option or nothing after it is not a decision. No comment excuses a launch from this
one either.

Launches are FOUND by scanning, never listed by hand (L96), and by what runs rather than one
spelling (L247, claude-config#1681). In shell, on a line that is not a comment: a program that is
claude, named bare or by its path, or a variable the file sets from something naming claude
(`bin="$(command -v claude)"`, `bin="$(sync_claude_bin)"`), followed in the same command, over
continued lines, by -p or --print or by an array the file fills with either (`"$bin" "${args[@]}"`
after `args=(-p ...)`). In Python, read by its parser: a list or tuple whose item is the string
claude (or a path ending /claude), or a name holding claude, with "-p" or "--print" anywhere after
it, which is how an argv is built there; a string, a docstring included, is never a launch however
it quotes the words. A Python file that will not parse falls back to the two words as adjacent
quoted items on a line. Test suites (`test-*`) are skipped: their stubs and fixtures are not
launches, and a suite must never reach the real model (L2).

Usage: headless-claude-config.py <file-or-dir>...
Exit 0 every launch decides both, names no tool beyond the reading ones and loads no project's
settings; 1 at least one does not
(each named as path:line, once per missing decision); 3 no launch found at all, which is refused rather than passed, because a scan that
stopped matching would otherwise report every tree clean (L98); 2 bad usage.
"""
import ast
import os
import re
import sys
import warnings

# claude as a program: bare, or the last part of a path, never a dot directory or a longer name.
SHELL_CLAUDE = re.compile(r"(?:(?<=/)|(?<![\w./-]))claude(?![\w.-])")
# A value that finds or names claude as a program: looked up (command -v, which, type -P), a path
# ending /claude, claude alone or as a default (${X:-claude}), or a function whose name says it finds
# one. Never prose that merely mentions claude ("the claude command failed").
CLAUDE_FIND = re.compile(
    r"(?:command\s+-v|which|type\s+-[pP])\s+claude(?![\w.-])|/claude(?![\w.-])"
    r"|=[\"']?claude[\"']?(?:\s|;|$)|:-claude\}|claude_bin")
FUNCTION = re.compile(r"^\s*(?:function\s+)?([A-Za-z_][\w-]*)\s*\(\)\s*\{?")
ASSIGNMENT = re.compile(r"(?<![\w$.-])([A-Za-z_]\w*)\+?=")
ARRAY = re.compile(r"(?<![\w$.-])([A-Za-z_]\w*)\+?=\(([^)]*)\)")
PRINT_WORD = re.compile(r"(?<![\w-])(-p|--print)(?![\w-])")
# Where one command ends: a pipe, a list operator, a closing substitution or subshell, a backquote.
# An & that is part of a redirection (2>&1, <&3, &>file) ends nothing: words after it are arguments.
COMMAND_END = re.compile(r"\|\||&&|[|;)`]|(?<![<>])&(?!>)")
PY_LAUNCH = re.compile(r"""['"]claude['"]\s*,\s*['"](-p|--print)['"]""")
PY_PRINT = ("-p", "--print")
SWITCH = "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1"
# Off, or a lifetime that is actually given: `=0` leaves caching on and an empty value chooses
# nothing, so neither is a decision. A value may open with a quote or be a variable.
CACHE_SWITCH = re.compile(
    r"(?<![\w])(?:DISABLE_PROMPT_CACHING=1(?![\w])|CLAUDE_CODE_PROMPT_CACHE_TTL=['\"]?[\w$])")


def marker(name):
    # The reason must begin with a WORD, or a bare dash or colon would read as reasoned (L675). A
    # flag name counts as one, since the commonest reason is the flag that already does the work.
    return re.compile(r"#\s*" + re.escape(name) + r":\s*(--?)?[A-Za-z]")


MARKER = marker("claude-mds-ok")
CACHE_MARKER = marker("prompt-cache-ok")

DECISIONS = (
    ("config", lambda text: SWITCH in text, MARKER,
     "this headless claude launch loads the whole global CLAUDE.md and every lessons index file "
     f"without saying so. Put {SWITCH} on the launch, or a '# claude-mds-ok: <reason>' comment "
     "directly above the statement saying why it keeps the config or how it already excludes it "
     "(claude-config#538)."),
    ("the prompt cache lifetime", lambda text: CACHE_SWITCH.search(text) is not None, CACHE_MARKER,
     "this headless claude launch takes the default prompt cache lifetime without saying so, which "
     "writes its prompt to the one hour cache at twice the input price (the shared promptCacheTtl "
     "setting is 1h, and a choice on the launch is the only thing that ranks above it). Put "
     "DISABLE_PROMPT_CACHING=1 (no cache) or CLAUDE_CODE_PROMPT_CACHE_TTL=5m on the launch, or a "
     "'# prompt-cache-ok: <reason>' comment directly above the statement saying why the default "
     "is right (claude-config#1601)."),
)
SKIP_DIRS = {".git", "node_modules", "__pycache__"}

# The tools a headless launch may name: the three that read and cannot run, write or send.
READ_ONLY_TOOLS = ("Read", "Grep", "Glob")
# The settings a headless launch may load: the user's own. The project and local sources are the
# settings of whatever folder the launch starts in.
SAFE_SOURCES = ("user",)
# The options every launch is read for, and whether each takes a list (every word up to the next
# option) or a single word.
TAKES_LIST = {"--tools": True, "--setting-sources": False}
OPTION_WORDS = {name: re.compile(r"(?<![\w-])" + re.escape(name) + r"(?![\w-])(=?)") for name in TAKES_LIST}
NEXT_OPTION = re.compile(r"\s--?[A-Za-z]")
# An array expanded whole, with the quotes it is usually written in.
ARRAY_USE = re.compile(r"\"?\$\{([A-Za-z_]\w*)\[[@*]\]\}\"?")
# Stands where the words of an array filled in more than one place meet. Which of its parts are
# there at run time, and in what order, is not in the file, so a --tools value still open where
# two parts meet cannot be read: this is a word no reading of a value accepts.
ARRAY_PART = " $ "
# A redirection operator at the start of a word, with the descriptor number written before it.
REDIRECTION = re.compile(r"\d*(?:&>>?|<<<|<<-?|<>|[<>]&|>>|>\||[<>])")
TOOLS_WHY =("A headless run reads what it is handed and never runs it (claude-config#4114). Put "
             '--tools on the launch: --tools "" for a run that answers from its input alone, or only '
             + ", ".join(READ_ONLY_TOOLS[:-1]) + " and " + READ_ONLY_TOOLS[-1]
             + " for one that reads files.")
SOURCES_WHY = ("A headless run loads no project's settings (claude-config#4114): a project's "
               ".claude/settings.json and settings.local.json can name a program Claude Code runs "
               "itself, such as an apiKeyHelper, and set its environment. Put --setting-sources user "
               'on the launch to load only your own settings, or --setting-sources "" to load none.')


def shell_word(text, i, target):
    """(word, end) for the shell word that starts at text[i], or None when it cannot be read as it
    is written: a quote left open, or an expansion or substitution, whose value is not in the file.
    target says the word is what a redirection reads from or writes to. That one is never an
    argument, so only where it ends matters: an expansion is read past, and what cannot be read
    past is a substitution, which can hold spaces."""
    out, j, n = [], i, len(text)
    while j < n and text[j] not in " \t\n<>&":
        c = text[j]
        if c == "'":
            k = text.find("'", j + 1)
            if k < 0:
                return None
            out.append(text[j + 1:k])
            j = k + 1
        elif c == '"':
            k = j + 1
            while k < n and text[k] != '"':
                k += 2 if text[k] == "\\" else 1
            if k >= n:
                return None
            body = text[j + 1:k]
            if not target and ("$" in body or "`" in body):
                return None
            out.append(re.sub(r"\\(.)", r"\1", body))
            j = k + 1
        elif c == "\\":
            if j + 1 >= n:
                return None
            out.append(text[j + 1])
            j += 2
        elif c in "`()" or (c == "$" and not (target and text[j + 1:j + 2] != "(")):
            return None
        else:
            out.append(c)
            j += 1
    return "".join(out), j


def shell_words(text, limit=None):
    """The words of a stretch of one shell command, or None when any of them cannot be read. A
    redirection is taken out with the word it reads from or writes to and the words go on after
    it: `--tools Read 2>/dev/null Bash` hands claude both. With limit, only that many words are
    read, so a word past them that cannot be read does not count."""
    words, i, n = [], 0, len(text)
    while i < n:
        if text[i] in " \t\n":
            i += 1
            continue
        redirection = REDIRECTION.match(text, i)
        if redirection:
            i = redirection.end()
            while i < n and text[i] in " \t":
                i += 1
        got = shell_word(text, i, target=bool(redirection))
        # No word where one must be: a redirection with nothing after it, or a stray operator.
        if got is None or got[1] == i:
            return None
        if not redirection:
            words.append(got[0])
            if limit is not None and len(words) >= limit:
                break
        i = got[1]
    return words


def shell_option_values(text):
    """What every option in TAKES_LIST is given in a shell launch's arguments: for each, one list
    of words per time it is given, or None for one whose words cannot all be read. --tools takes a
    list, so its words run to the next option, and one that cannot be read makes the whole value
    unreadable wherever it sits among them: it may be the one that names the shell.
    --setting-sources takes one word, and a value that is another option is no value at all."""
    found = {}
    for name, takes_list in TAKES_LIST.items():
        values = found[name] = []
        for m in OPTION_WORDS[name].finditer(text):
            rest = text[m.end():]
            if not m.group(1) and rest[:1] not in (" ", "\t"):
                values.append(None)
            elif takes_list:
                end = NEXT_OPTION.search(rest)
                values.append(shell_words(rest[:end.start()] if end else rest) or None)
            elif m.group(1):
                got = shell_word(rest, 0, target=False) if rest[:1] not in ("", " ", "\t") else ("", 0)
                values.append([got[0]] if got else None)
            else:
                words = shell_words(rest, limit=1)
                values.append(words if words and not words[0].startswith("-") else None)
    return found


def _plain(item):
    return isinstance(item, ast.Constant) and isinstance(item.value, str)


def _spells(item, name):
    """Whether an item that is not a plain string holds the option's name, as an f-string or a
    string joined to a name does: an option whose value nobody can read."""
    return any((_plain(n) and name in n.value) or (isinstance(n, ast.Name) and name in n.id)
               for n in ast.walk(item))


def python_option_values(items):
    """The same for a Python argv, from the items after claude: the string items following each
    "--tools" or "--tools=...", up to the next option, and the one item following each
    "--setting-sources" or the value after "--setting-sources=". An item that is not a plain string
    cannot be read, and one anywhere among a list's items makes the whole value unreadable, as in
    shell."""
    found = {}
    for name, takes_list in TAKES_LIST.items():
        values = found[name] = []
        for k, item in enumerate(items):
            if not _plain(item):
                if _spells(item, name):
                    values.append(None)
                continue
            if item.value == name:
                words = []
            elif item.value.startswith(name + "="):
                words = [item.value[len(name) + 1:]]
            else:
                continue
            if not takes_list:
                if not words:
                    nxt = items[k + 1] if k + 1 < len(items) else None
                    words = [nxt.value] if nxt is not None and _plain(nxt) and not nxt.value.startswith("-") else None
                values.append(words)
                continue
            for e in items[k + 1:]:
                if not _plain(e):
                    words = None
                    break
                if e.value.startswith("-") and words:
                    break
                words.append(e.value)
            values.append(words or None)
    return found


LINE_ITEM = re.compile(r"""(['"])(.*?)\1|[\[\]()]|[^\s,\[\]()]+""")


def line_items(rest):
    """(items, closed) for the rest of one line of a Python file that will not parse. items are in
    the form python_option_values reads: a quoted item as its string, anything else as a name. closed
    says the list the launch sits in ends on this line. Where it does not, its later items are on
    lines this reading never sees, and a comment's brackets close nothing. Nor is a line with a
    backslash on it ever closed: an escaped quote moves where every later string on it ends, so a
    bracket inside one would read as the list's own."""
    items, depth = [], 0
    for m in LINE_ITEM.finditer(rest):
        word = m.group(0)
        if m.group(1):
            items.append(ast.Constant(value=m.group(2)))
        elif word in ("[", "("):
            depth += 1
        elif word in ("]", ")"):
            depth -= 1
            if depth < 0:
                return items, "\\" not in rest
        elif "#" in word:
            break
        else:
            items.append(ast.Name(id=word))
    return items, False


def line_option_values(rest):
    """What a launch in a Python file that will not parse gives each option, from the rest of its
    line. A list still open at the end of the line may give an option again on a later one, so it
    adds a value that cannot be read to each."""
    items, closed = line_items(rest)
    return {name: values + ([] if closed else [None])
            for name, values in python_option_values(items).items()}


def tools_fault(values):
    """None when the launch names its tools and none of them runs or writes, else what is wrong,
    as the words that follow "this headless claude launch"."""
    if not values:
        return ("names no tools, so it has Claude Code's default set, a shell included, and can run "
                "the scripts of whatever project it is started in. " + TOOLS_WHY)
    if any(v is None for v in values):
        return ("names its tools in a value this scan cannot read in full (a variable, an expression "
                "or a substitution in place of the tools or anywhere among them, an array filled in "
                "more than one place, a list that runs past its line in a Python file that will not "
                "parse, or nothing after --tools), so what it can run is not known, and it may be a "
                "shell. Write every tool out as a plain word, and put whatever follows that is not "
                "a tool after another option. " + TOOLS_WHY)
    named = [t for v in values for word in v for t in word.replace(",", " ").split()]
    more = sorted({t for t in named if t not in READ_ONLY_TOOLS})
    if more:
        return (f"names a tool beyond the three that only read ({', '.join(more)}), so it can run "
                "or change what it was only meant to read. " + TOOLS_WHY)
    return None


def sources_fault(values):
    """None when the launch loads no project's settings, else what is wrong, as the words that
    follow "this headless claude launch". Every --setting-sources on the launch is held to it."""
    if not values:
        return ("loads the settings of whatever project it is started in, since it does not say "
                "which settings it loads. " + SOURCES_WHY)
    if any(v is None for v in values):
        return ("names its setting sources in a value this scan cannot read (a variable, an "
                "expression or a substitution, another option or nothing after --setting-sources, or "
                "a list that runs past its line in a Python file that will not parse), so whether "
                "it loads a project's settings is not known. Write the value out as a plain word. "
                + SOURCES_WHY)
    more = sorted({s.strip() for v in values for word in v for s in word.split(",")
                   if s.strip() and s.strip() not in SAFE_SOURCES})
    if more:
        return (f"loads project or local settings ({', '.join(more)}), the settings of whatever "
                "folder it is started in. " + SOURCES_WHY)
    return None


# Each option every launch is read for, with what is wrong with what it was given.
FAULTS = (("--tools", tools_fault), ("--setting-sources", sources_fault))


def kind_of(path):
    name = os.path.basename(path)
    if name.startswith("test-"):
        return None
    if name.endswith((".sh", ".bash")):
        return "shell"
    if name.endswith(".py"):
        return "python"
    if "." in name:
        return None
    try:
        with open(path, "rb") as f:
            first = f.readline(200)
    except OSError:
        # Unknown is not "not a script": it could hold a launch, so the caller refuses it (L11).
        return "unreadable"
    if first.startswith(b"#!") and (b"bash" in first or b"/sh" in first):
        return "shell"
    if first.startswith(b"#!") and b"python" in first:
        return "python"
    return None


def files_under(roots):
    for root in roots:
        if os.path.isfile(root):
            yield root
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
            for name in sorted(filenames):
                yield os.path.join(dirpath, name)


def is_comment(line):
    return line.lstrip().startswith("#")


def code_part(line):
    """The line without a trailing shell comment, so `echo done  # claude -p` is not a launch."""
    return re.sub(r"\s#.*$", "", line)


def python_statements(text):
    """(first, last) zero based line spans of every statement, or None when the file does not
    parse. Unparsed, a launch is judged on its own line alone, which can only report a decision
    on a neighbouring line as missing: a loud false failure, never a silent pass."""
    try:
        with warnings.catch_warnings():
            # A scanned file's own invalid escapes are its business, not noise in this report.
            warnings.simplefilter("ignore")
            tree = ast.parse(text)
    except (SyntaxError, ValueError):
        return None
    return [(n.lineno - 1, (n.end_lineno or n.lineno) - 1)
            for n in ast.walk(tree) if isinstance(n, ast.stmt)]


def statement_start(lines, i, kind, spans):
    """Index of the first line of the statement containing line i."""
    if kind == "python":
        inside = [s for s in (spans or []) if s[0] <= i <= s[1]]
        # The innermost statement, so a launch inside a function is not judged by the whole def.
        return min(inside, key=lambda s: s[1] - s[0])[0] if inside else i
    while i > 0 and lines[i - 1].rstrip().endswith("\\"):
        i -= 1
    return i


def decides(lines, start, i, col, switched, marker_re):
    """Whether the statement starting at `start` decides, reading only what comes BEFORE the launch
    words at column `col` of line i: anything after them is an argument to claude."""
    if switched("\n".join(lines[start:i] + [lines[i][:col]])):
        return True
    j = start - 1
    while j >= 0 and is_comment(lines[j]):
        if marker_re.search(lines[j]):
            return True
        j -= 1
    return False


def in_backquotes(code, i, col):
    """Whether column col of line i sits inside a backquoted substitution, counted over the
    backslash continued lines before it: after an odd number of backquotes the next one closes."""
    start = i
    while start > 0 and code[start - 1].rstrip().endswith("\\"):
        start -= 1
    return ("".join(code[start:i]) + code[i][:col]).count("`") % 2 == 1


def arrays_written_out(rest, array_words):
    """rest with each array the file fills written out where the command expands it, so a word
    after the array follows the array's last word as it does when the command runs. An array the
    file fills in more than one place has ARRAY_PART around each part. One the file never fills
    stays as written, an expansion nobody can read."""
    def written(use):
        parts = array_words.get(use.group(1))
        if not parts:
            return use.group(0)
        if len(parts) == 1:
            return " " + parts[0] + " "
        return ARRAY_PART + ARRAY_PART.join(parts) + ARRAY_PART
    return ARRAY_USE.sub(written, rest)


def shell_launches(lines):
    """(line, column, options) of every launch in a shell file, one per line at most: where the
    program runs that is claude, by name, by path, or through a variable the file sets from
    something naming claude, with -p or --print (or an array holding either) after it in the same
    command. options is what its arguments give each option the scan reads (shell_option_values),
    read from the rest of the command with every array of the file that it expands written out in
    place."""
    code = ["" if is_comment(line) else code_part(line) for line in lines]
    # The functions that find claude: a body, up to the closing brace at the start of a line, that
    # looks claude up. A variable set from one of them holds claude as surely as one set directly.
    finders, current, body = set(), None, []
    for line in code:
        f = FUNCTION.match(line)
        if f and current is None:
            current, body = f.group(1), [line[f.end():]]
        elif current is not None:
            body.append(line)
        if current is not None and (line.startswith("}") or (f and line.rstrip().endswith("}"))):
            if CLAUDE_FIND.search("\n".join(body)):
                finders.add(current)
            current = None
    value_re = CLAUDE_FIND
    if finders:
        value_re = re.compile(CLAUDE_FIND.pattern + r"|(?<![\w-])(?:"
                              + "|".join(sorted(map(re.escape, finders))) + r")(?![\w-])")
    names, arrays, array_words = set(), set(), {}
    for line in code:
        # Every assignment on the line is read, each with what follows it up to the next one.
        starts = list(ASSIGNMENT.finditer(line))
        for k, n in enumerate(starts):
            value = line[n.end():starts[k + 1].start()] if k + 1 < len(starts) else line[n.end():]
            if value_re.search("=" + value):
                names.add(n.group(1))
        for m in ARRAY.finditer(line):
            array_words.setdefault(m.group(1), []).append(m.group(2))
            if PRINT_WORD.search(m.group(2)):
                arrays.add(m.group(1))
    programs = [SHELL_CLAUDE]
    if names:
        programs.append(re.compile(r"\$\{?(?:" + "|".join(sorted(map(re.escape, names))) + r")\}?(?![\w\[])"))
    expands = re.compile(r"\$\{(?:" + "|".join(sorted(map(re.escape, arrays))) + r")\[[@*]\]\}") if arrays else None
    found = []
    for i, line in enumerate(code):
        hits = sorted((m for p in programs for m in p.finditer(line)), key=lambda m: m.start())
        for m in hits:
            rest, j = line[m.end():], i
            # The command runs on over backslash continued lines.
            while rest.rstrip().endswith("\\") and j + 1 < len(code):
                j += 1
                rest = rest.rstrip()[:-1] + " " + code[j]
            end = COMMAND_END.search(rest)
            if end and end.group() == "`" and not in_backquotes(code, i, m.start()):
                # This backquote opens a substitution among the arguments, so its words are
                # arguments nobody can read: it stays, as a word no reading of a value accepts.
                rest = rest[:end.start()] + " `"
            elif end:
                rest = rest[:end.start()]
            if PRINT_WORD.search(rest) or (expands and expands.search(rest)):
                found.append((i, m.start(), shell_option_values(arrays_written_out(rest, array_words))))
                break
    return found


def _is_claude_item(node):
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value == "claude" or node.value.endswith("/claude")
    if isinstance(node, ast.Name):
        return "claude" in node.id.lower()
    if isinstance(node, ast.Attribute):
        return "claude" in node.attr.lower()
    return False


def python_launches(text, lines):
    """(line, column, options) of every launch in a Python file: a list or tuple with claude as an
    item and "-p" or "--print" after it. A string is never one, whatever it quotes. options is
    what the items after claude give each option the scan reads (python_option_values). A file
    that will not parse is read line by line for the two words as adjacent quoted items instead,
    and the rest of that line item by item (line_option_values), so a list that runs on to a later
    line reads as one whose options cannot be read: a loud false failure, never a silent pass."""
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            tree = ast.parse(text)
    except (SyntaxError, ValueError):
        return [(i, m.start(), line_option_values(line[m.end():]))
                for i, line in enumerate(lines) if not is_comment(line)
                for m in [PY_LAUNCH.search(line)] if m]
    found = {}
    for node in ast.walk(tree):
        if not isinstance(node, (ast.List, ast.Tuple)):
            continue
        items = node.elts
        for k, item in enumerate(items):
            if _is_claude_item(item) and any(
                    isinstance(e, ast.Constant) and e.value in PY_PRINT for e in items[k + 1:]):
                i = item.lineno - 1
                # The parser's column counts bytes; the decision reads the line as text.
                col = len(lines[i].encode("utf-8")[:item.col_offset].decode("utf-8", "ignore"))
                found.setdefault((i, col), python_option_values(items[k + 1:]))
                break
    return [(i, col, tools) for (i, col), tools in sorted(found.items())]


def main(argv):
    if not argv:
        print("usage: headless-claude-config.py <file-or-dir>...", file=sys.stderr)
        return 2
    checked = 0
    bad = {name: [] for name, _, _, _ in DECISIONS}
    bad_options = {name: [] for name, _ in FAULTS}
    for path in files_under(argv):
        kind = kind_of(path)
        if kind is None:
            continue
        if kind == "unreadable":
            print(f"headless-claude-config: could not read {path}, so whether it launches claude "
                  "is unknown. Refusing rather than skipping it.", file=sys.stderr)
            return 2
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError as e:
            print(f"headless-claude-config: could not read {path}: {e}", file=sys.stderr)
            return 2
        lines = text.splitlines()
        launches = shell_launches(lines) if kind == "shell" else python_launches(text, lines)
        spans = python_statements(text) or [] if kind == "python" and launches else None
        for i, col, options in launches:
            checked += 1
            start = statement_start(lines, i, kind, spans)
            for name, switched, marker_re, _ in DECISIONS:
                if not decides(lines, start, i, col, switched, marker_re):
                    bad[name].append(f"{path}:{i + 1}")
            for name, fault_of in FAULTS:
                fault = fault_of(options[name])
                if fault:
                    bad_options[name].append(f"{path}:{i + 1}: this headless claude launch {fault}")
    if checked == 0:
        print("headless-claude-config: found no headless claude launch at all in "
              + " ".join(argv) + ", so there was nothing to check. Refusing to call that a pass: "
              "the scan may have stopped recognising them.")
        return 3
    for name, _, _, message in DECISIONS:
        for where in bad[name]:
            print(f"{where}: {message}")
    for name, _ in FAULTS:
        for line in bad_options[name]:
            print(line)
    print(f"headless-claude-config: checked {checked} headless claude launches, "
          + ", ".join(f"{len(bad[name])} without a decision about {name}"
                      for name, _, _, _ in DECISIONS)
          + f", {len(bad_options['--tools'])} that can use a tool beyond "
          + f"{', '.join(READ_ONLY_TOOLS[:-1])} and {READ_ONLY_TOOLS[-1]}, "
          + f"{len(bad_options['--setting-sources'])} that load a project's settings.")
    return 1 if any(bad.values()) or any(bad_options.values()) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
