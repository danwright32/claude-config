"""Shared command scanner for the `gh issue create` completeness gates.

Two PreToolUse gates need the same hard part: given the raw Bash command about to
run, find the real `gh issue create` invocations in it and read their flags. That
parsing is fiddly (quotes, heredocs, line continuations, shell operators, env
assignment prefixes) and was written once for the milestone gate. The priority
gate needs it identically, so it lives here rather than as a second copy that
drifts: a fix to the splitting logic must reach both gates at once.

Every gate keeps its own rule and its own message. This module only answers "which
creates are in this command, what flags do they carry, and was each one waived", the same for
the other gh commands that post a body from a file (scan_gh_in_context, claude-config#1435), and
"which files does the command write, from text it shows, and where" (file_writes, claude-config#1246,
file_writes_in_context, claude-config#1436).

A command it cannot tokenize raises Unreadable, saying which quote never closes and where, and
gated_in_text reads that command's text crudely for the gated commands it names. The issue field
gate refuses such a command when it names one and passes it otherwise (claude-config#1485); the
filed issue session hook, which runs after the command, reads it as no create.
"""

import glob
import importlib.util
import itertools
import os
import re
import sys

# Which gh subcommand a command runs is read by lib/shell-words.py (gh_command), the one reading of gh
# every gate asks (claude-config#1188): past assignments, rtk, env and sudo, and past gh's flags
# written in front of the subcommand (`gh -R o/x issue create`, `gh issue -R o/x create`), which a
# read of the first three words missed. Loaded by its path, beside this file, never by name.
sys.dont_write_bytecode = True

# The gh commands that post a description or a comment read from --body-file, each as (sub, act),
# whose body file the gate reads (claude-config#1435). gh refuses a missing file itself, but posts an
# empty one, which on an edit blanks the description already there. Left out on purpose: gh pr merge
# (its body file is a commit message, which may be empty), gh pr review (gh refuses a blank comment
# itself, and an approval may have none) and gh release (its notes file, which may be empty).
CREATE = ("issue", "create")
BODY_FILE_COMMANDS = {CREATE, ("issue", "edit"), ("issue", "comment"),
                      ("pr", "create"), ("pr", "edit"), ("pr", "comment")}

# The crude reading of gh, used over the text of a command nobody could read, a command read with no
# reader at all included (gated_in_text, claude-config#1485 and #2059). Any command naming gh
# runs it, and a gated subcommand and action anywhere after gh are the ones it runs: the reading that
# sees more commands, never fewer, so a gate asks rather than misses. It stands down only on a word gh
# would take as a different subcommand or action, one outside the gated pairs that no flag in front of
# it can be taking as a value. The flags written in front of the action are the action's own, as gh
# reads them (claude-config#1449: dropping them let `gh issue --body-file empty.md edit 5` past the body
# file rule, and refused `gh issue -m M create`). The gated pairs are the caller's (kinds), so the work
# names gate's release, gist and repo commands are read too (claude-config#2398).
def crude_gh_command(words, kinds=BODY_FILE_COMMANDS):
    names = [w.split("/")[-1] for w in words]
    if "gh" not in names:  # gh-reader: the crude text reading gated_in_text uses
        return None
    subs = {s for s, _ in kinds}
    front, sub, prev = [], None, ""
    for k in range(names.index("gh") + 1, len(words)):  # gh-reader: the crude text reading gated_in_text uses
        w = words[k]
        act = gh_long_form(sub, w)[1] if sub else w  # gh issue new is gh issue create (claude-config#2398)
        if (sub, act) in kinds:
            return (sub, act, front, list(words[k + 1:]))
        if sub is None and w in subs:
            sub = w
        elif w.startswith("-") and len(w) > 1:
            front.append(w)
        elif prev.startswith("-") and len(prev) > 1 and "=" not in prev and (prev.startswith("--") or len(prev) == 2):
            front.append(w)  # the value of the flag before it
        else:
            return None  # a subcommand or action of gh's that no gate here reads
        prev = w
    return None


class Unreadable(Exception):
    """The command could not be read, so no gate may judge it.

    Its message says why, and where when a quote never closes (claude-config#1485): which quote, its
    line and column in the command, and that line's text.
    """


class ReaderMissing(Unreadable):
    """The command reader lib/shell-words.py could not be loaded, so no command can be read.

    The scanner keeps no reading of its own to fall back on (claude-config#2059): one could misread
    what the shared reader reads, so a command the gates refuse would pass whenever the reader was
    gone. Every command is unreadable instead, and each gate does what it does with a command it
    cannot read, which for the issue field gate is to refuse any whose text names what it judges.
    """


# The one reading of a command, lib/shell-words.py, loaded by its path beside this file. READER_ERROR
# is None once it loads, else what went wrong, and then every reading here raises ReaderMissing.
READER_ERROR = None
try:
    _spec = importlib.util.spec_from_file_location(
        "shell_words", os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib", "shell-words.py"))
    _sw = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(_sw)
    gh_command = _sw.gh_command
    # gh's long name for an alias (claude-config#2398), asked by the crude reading too, so both
    # readings know one list of gh's aliases, the reader's.
    gh_long_form = _sw.gh_long_form
    GH_GROUP_ALIASES = dict(_sw.GH_GROUP_ALIASES)
    # A command run from a string by a shell, eval or env -S (claude-config#1478): (wrapper, string,
    # why), or None. Its string is scanned as a command line of its own.
    wrapped_words, MAX_DEPTH = _sw.wrapped_words, _sw.MAX_DEPTH
except Exception as e:  # noqa: BLE001  missing, or failing to load: either way there is no reader
    READER_ERROR = "%s: %s" % (type(e).__name__, e)


def _no_reader():
    """Raise ReaderMissing when there is no reader to read a command with."""
    if READER_ERROR is not None:
        raise ReaderMissing("the command reader lib/shell-words.py could not be loaded (%s)" % READER_ERROR)


if READER_ERROR is not None:
    def gh_command(words):
        _no_reader()  # a caller asking which gh command some words run is told there is no reader

    def gh_long_form(sub, act):
        # With no reader there is no list of gh's aliases, so the crude reading sees the long names
        # only, as it did before claude-config#2398: an alias such as gh issue new goes unseen until
        # the reader is back, which the refusal naming the missing reader asks for.
        return sub, act

    # No group's other names either: a gate building on these reads only gh's long names, and the work
    # names guard then asks about `gh cs` as an alias and refuses it as an extension, never passes it.
    GH_GROUP_ALIASES = {}



OPERATORS = {"&&", "||", ";", "|", "&", "(", ")", "{", "}", "\n"}
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")

# Flags that make `gh issue create` file nothing, so it is not a create to gate.
#
# `--help` prints the help text. `--web` hands off to the browser form, where the
# milestone and label pickers are on screen and a person completes the issue, so
# nothing can land incomplete without someone looking at it.
#
# The rest of the flags all end in a filed issue: `--editor` and `--recover` open an
# editor or resume a failed run, then file. Swept 2026-07-30 against `gh issue create
# --help` rather than guessed, because a gate that refuses harmless commands is how
# the habit of reaching for an override gets learned.
NON_FILING_FLAGS = {"--help", "-h", "--web", "-w"}
# Where a command gives one of those words another meaning, only the words that post nothing there
# (claude-config#2398), each read from that command's help on gh 2.89.0: -h is --homepage to gh repo
# create and edit, and gh gist create --web makes the gist and then opens it.
NON_FILING_BY_KIND = {
    ("repo", "create"): frozenset({"--help"}),
    ("repo", "edit"): frozenset({"--help"}),
    ("gist", "create"): frozenset({"--help", "-h"}),
    # gh gist edit's help lists no -h and no --web (claude-config#2412), so only --help posts nothing.
    ("gist", "edit"): frozenset({"--help"}),
}


def non_filing_flags(kind):
    """The flags that make the gh command of kind (sub, act) post nothing."""
    return NON_FILING_BY_KIND.get(tuple(kind), NON_FILING_FLAGS)


def _is_operator(tok):
    return tok in OPERATORS or set(tok) <= set("&|;()")


def _unreadable(command, at):
    """The Unreadable for a command the reader could not read to its end.

    at is where the quote that never closes was opened, saying which quote and where (claude-config#1485),
    or None when what is left open is something else.
    """
    if at is None:
        return Unreadable("something in it opens and never closes (a substitution, or a quote inside one)")
    line = command.count("\n", 0, at) + 1
    start = command.rfind("\n", 0, at) + 1
    end = command.find("\n", at)
    whole = command[start:(end if end != -1 else len(command))]
    col = at - start
    text = whole.strip() if len(whole.strip()) <= 60 else "..." + whole[max(0, col - 30):col + 30].strip() + "..."
    return Unreadable("the %s at line %d, column %d never closes (that line reads: %s)"
                      % (command[at], line, col + 1, text))


def _raw(piece):
    """Text of a command between the parts given to the lexer as words: a line continuation is a space."""
    out, i, n = [], 0, len(piece)
    while i < n:
        if piece[i] == "\\" and i + 1 < n:
            out.append(" " if piece[i + 1] == "\n" else piece[i:i + 2])
            i += 2
            continue
        out.append(piece[i])
        i += 1
    return "".join(out)


def _word(text, in_double_quotes):
    """A substitution's text, written so the lexer reads it back as the text written, as one word."""
    if in_double_quotes:
        return text.replace("\\", "\\\\").replace('"', '\\"')
    return "'" + text.replace("'", "'\"'\"'") + "'"


def _lexed(command):
    """The command as the shared reader reads it, written for the lexer (claude-config#2059).

    Each simple command lib/shell-words.py finds, the commands inside a substitution included, ends
    in " ; ", and each subshell or substitution is wrapped in " ( " and " ) ", so the walk keeps what
    a cd or an assignment in it does inside it. In a command's text each substitution is one word,
    since its commands are given on their own, and each heredoc opener is a space, since its body is
    nobody's text. Raises Unreadable when the reader cannot read the command to its end.
    """
    _no_reader()
    if (len(command) - len(command.rstrip("\\"))) % 2:
        raise Unreadable("it ends in a backslash with nothing after it")
    # Only a newline ends a line: with none, the reader would take "; " for one (commands()).
    s = command if "\n" in command else command + "\n"
    parts = []
    try:
        _sw.commands(s, "", parts=parts)
    except _sw.Unreadable as e:
        raise _unreadable(command, getattr(e, "at", None))
    out, scope = [], (0,)
    for p in parts:
        common = 0
        while common < min(len(scope), len(p["scope"])) and scope[common] == p["scope"][common]:
            common += 1
        out.append(" ) " * (len(scope) - common) + " ( " * (len(p["scope"]) - common))
        scope = p["scope"]
        at, end = p["start"], min(p["end"], len(command))  # never the newline added above
        cuts = sorted([(a, b, ("word", dq)) for a, b, dq in p["inner"]]
                      + [(a, b, ("opener", None)) for a, b in p["openers"]])
        for a, b, (how, dq) in cuts:
            if a < at:
                continue  # inside a cut already made
            out.append(_raw(s[at:a]))
            out.append(_word(s[a:b], dq) if how == "word" else " ")
            at = b
        out.append(_raw(s[at:end]))
        out.append(" ; ")
    out.append(" ) " * (len(scope) - 1))
    return "".join(out)


# ---- where each create runs: what the command sets before it (claude-config#1416) ----
#
# A --body-file is read the way the shell will read it, so a path through a variable or a relative
# path needs what the command did before the create: the variables it set and the directory it cd'd
# to. Shell variables do not carry from one Bash call to the next, so a variable the command does not
# set itself, and the environment it starts with does not hold, is empty when the create runs.
SET_WORDS = {"export", "declare", "typeset", "local", "readonly"}
CD_WORDS = {"cd", "pushd"}
VARIABLE = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*|[0-9]+|[@*])\}|([A-Za-z_][A-Za-z0-9_]*|[0-9@*]))")
POSITIONAL = re.compile(r"^(?:[0-9]+|[@*])$")
# Options of `read` that take a value, so the word after one is not a variable it sets.
READ_VALUE_OPTIONS = {"-a", "-d", "-i", "-n", "-N", "-p", "-t", "-u"}
# What a variable expands to when the command gives it a value only as it runs: a for or read loop's
# variable, a function's positional parameter. A path holding it is a pattern (RUNTIME stands for
# any run of characters within one path segment), never a path, and never a character in a real one.
RUNTIME = "\x00"


def runtime_pattern(path):
    """The glob a path holding RUNTIME stands for, everything else in it matched literally."""
    return "*".join(glob.escape(piece) for piece in path.split(RUNTIME))


# How many directories down a value filled in as the command runs may reach (claude-config#1436): a
# loop over `a/x b/y` fills one path segment with two. Bounded, because each level is another listing
# and a value at the start of a path under home would otherwise walk the whole tree.
RUNTIME_DEPTH = 3


def runtime_patterns(path):
    """The globs a path holding RUNTIME stands for, shallowest first: each RUNTIME as any run of
    characters, then as runs spanning up to RUNTIME_DEPTH more directories between them all."""
    pieces = [glob.escape(piece) for piece in path.split(RUNTIME)]
    holes = len(pieces) - 1
    for total in range(RUNTIME_DEPTH + 1):
        for extra in itertools.product(range(total + 1), repeat=holes):
            if sum(extra) == total:
                out = pieces[0]
                for k, piece in enumerate(pieces[1:]):
                    out += "*" + "/*" * extra[k] + piece
                yield out


class Place:
    """Where a create runs: the variables the command set before it, and its working directory.

    vars maps a name to its value, or to None when it was set from something only running the
    command can tell (a substitution). cwd is None once a cd the gate cannot follow has run, or
    when the directory the command starts in was never given. environ is what the command starts with.
    start is the directory the command starts in, so a reader can walk the command again from there
    (file_writes_in_context). previous is where `cd -` goes back to and stack is pushd's, each None or
    holding None where the command does not show it (claude-config#1436).
    """

    def __init__(self, cwd, environ, variables=None, start=None, previous=None, stack=None):
        self.cwd = cwd
        self.environ = environ
        self.vars = dict(variables or {})
        self.start = cwd if start is None else start
        self.previous = previous
        self.stack = list(stack or [])

    def copy(self):
        return Place(self.cwd, self.environ, self.vars, self.start, self.previous, self.stack)

    def move(self, to):
        """A cd: where it leaves the command, remembering where `cd -` goes back to."""
        self.previous, self.cwd = self.cwd, to


# Why a variable the command does not set is empty where it runs. The environment the hook is given is
# the one every Bash call starts from: Claude Code's shell snapshot, sourced before each call, sets
# PATH and no other variable (measured 2026-10-20), and a profile's exports reach Claude Code itself,
# so the hook and the call both hold them. What neither holds is a variable a profile sets without
# export, or one set in an earlier call, so the gate cannot learn it and refuses (claude-config#1436).
UNSET = ("$%s is not set in this command, nor in the environment every Bash call starts from (a "
         "variable set in an earlier Bash call, or in a shell profile without export, is gone by this "
         "one); if it is set where the command runs, re-run with SKIP_BODY_FILE_CHECK=1")


def _lookup(name, place):
    if POSITIONAL.match(name):
        return RUNTIME, None  # a function's or script's arguments, given as it is called
    if name in place.vars:
        if place.vars[name] is None:
            return None, "$%s is set in this command from something the gate cannot read" % name
        return place.vars[name], None
    if name in place.environ:
        return place.environ[name], None
    return None, UNSET % name


def expand(word, place):
    """A word as the shell would expand it: (value, None), or (None, why it cannot be told).

    Only what needs nothing run: a leading ~, and $NAME or ${NAME} from what the command set before
    this point or the environment it starts with. Anything else the shell expands (a substitution,
    ${NAME:-x}, $1, a backtick) is something the gate cannot work out, and says so.
    """
    text = word
    if text.startswith("~"):
        head, sep, rest = text.partition("/")
        if head == "~":
            home, why = _lookup("HOME", place)
            if why:
                return None, why
        else:
            home = os.path.expanduser(head)
            if home == head:
                return None, "%s names a home directory the gate cannot find" % head
        text = home + sep + rest
    leftover = VARIABLE.sub("", text)
    if "$" in leftover or "`" in leftover:
        return None, "it holds an expansion the gate cannot work out without running the command"
    out, last = [], 0
    for m in VARIABLE.finditer(text):
        value, why = _lookup(m.group(1) or m.group(2), place)
        if why:
            return None, why
        out += [text[last:m.start()], value]
        last = m.end()
    out.append(text[last:])
    return "".join(out), None


def resolve_path(word, place):
    """The absolute path a word names where the create runs: (path, None), or (None, why not)."""
    value, why = expand(word, place)
    if why:
        return None, why
    if not os.path.isabs(value):
        if place.cwd is None:
            return None, "it is relative, and the gate cannot tell which directory the command is in"
        value = os.path.join(place.cwd, value)
    return os.path.normpath(value), None


def _assign(place, word):
    """Record NAME=value as the shell would leave it for later commands."""
    name, value = word.split("=", 1)
    place.vars[name], _ = expand(value, place)


def _follow(place, words):
    """Record what a command that is not a create leaves behind: an assignment, or a cd."""
    k = 0
    while k < len(words) and (words[k] in HEAD_WORDS or ASSIGNMENT.match(words[k])):
        k += 1
    if k >= len(words):
        return
    name, rest = words[k], words[k + 1:]
    if name in ("for", "select") and rest and re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", rest[0]):
        place.vars[rest[0]] = RUNTIME
    elif name == "read":
        skip = False
        for w in rest:
            if skip:
                skip = False
            elif w in READ_VALUE_OPTIONS:
                skip = True
            elif not w.startswith("-"):
                place.vars[w] = RUNTIME
    elif name in SET_WORDS:
        for w in rest:
            if ASSIGNMENT.match(w):
                _assign(place, w)
    elif name in CD_WORDS:
        # cd - goes back to where the last cd in this command left; popd to where the last pushd did.
        # Where the command shows neither (a first cd -, a popd with no pushd before it), cwd becomes
        # None, so a later relative path is refused as unresolvable (claude-config#1436).
        targets = [w for w in rest if w == "-" or not w.startswith("-")]
        if name == "pushd" and (not targets or targets[0].startswith(("+", "-"))):
            # Bare pushd swaps the top two, +N and -N rotate: none is worth following.
            place.stack.append(place.cwd)
            place.move(None)
        elif name == "pushd":
            place.stack.append(place.cwd)
            place.move(resolve_path(targets[0], place)[0])
        elif not targets:
            place.move(expand("~", place)[0])
        elif targets[0] == "-":
            place.move(place.previous)
        else:
            place.move(resolve_path(targets[0], place)[0])
    elif name == "popd":
        place.move(place.stack.pop() if place.stack and not rest else None)


def scan_creates(command):
    """Find every real `gh issue create` in a command string.

    Returns a list of (args, env_assignments) pairs, one per create, where args are
    the tokens belonging to that create and env_assignments are the `NAME=value`
    tokens prefixing that specific command. Returning all of them, rather than
    testing one override here, is what lets a single gate carry several independent
    rules with an override each.

    A create only counts when `gh issue create` sits at the head of a segment
    (start of the command, or just after a shell operator, with leading env
    assignments skipped). That keeps quoted mentions and heredoc bodies from
    tripping a gate.

    Raises Unreadable when the command cannot be tokenized.
    """
    return [(args, envs) for args, envs, _ in scan_creates_in_context(command)]


def scan_creates_in_context(command, cwd=None, environ=None):
    """scan_creates, with the Place each create runs in as a third field (claude-config#1416)."""
    return [(args, envs, place) for _, args, envs, place in scan_gh_in_context(command, cwd, environ, {CREATE})]


def scan_gh_in_context(command, cwd=None, environ=None, kinds=frozenset({CREATE}), start=None, depth=0):
    """Every gh command of the given kinds, as (kind, args, envs, place), kind its (sub, act).

    The walk scan_creates_in_context makes, for any gh command that names a body file
    (BODY_FILE_COMMANDS, claude-config#1435), not only `gh issue create`.

    cwd is the directory the command starts in, None when unknown; environ the environment it starts
    with, empty when not given. Variables set by a segment of bare assignments or by export and its
    kin carry to later segments; an assignment in front of a command applies to that command only,
    after the shell has expanded its arguments, so it does not reach them. A cd, pushd or popd moves
    the directory. Each lasts to the end of the subshell it was made in.

    A command a shell runs from its -c string, eval runs from its words or env -S splits from its
    string is scanned as a command line of its own (claude-config#1478), from start, the Place where
    the wrapper runs, depth being how many wrappers deep it is. One whose string cannot be read is
    passed over here, never a reason to pass the rest: check-wrapped-commands.sh refuses it.
    """
    if not command or not command.strip():
        return []

    command = _lexed(command)

    try:
        # The shared reader's tokens: shell operators are separate tokens so a segment head can be
        # recognised, a '#' inside an issue title is no comment, and a descriptor number stays glued
        # to its redirection, so `2>/dev/null gh issue create` is a create and not a command named 2
        # (claude-config#2235).
        tokens = _sw.shell_tokens(command)
    except ValueError as e:
        # The reader read it to its end, so what the lexer refuses is a backslash ending it, or a
        # quote the two read differently.
        if "escaped" in str(e):
            raise Unreadable("it ends in a backslash with nothing after it")
        raise Unreadable("it holds a quote the gate could not match to the one closing it")

    creates = []
    i = 0
    at_head = True
    place = start.copy() if start is not None else Place(cwd, environ if environ is not None else {})
    subshells = []
    # An override belongs to the ONE command it prefixes. Reading it across the whole
    # call is how an unmilestoned create slipped through on 2026-07-29: an override on
    # line 1 silently exempted a second create three lines later.
    seg_env = []
    while i < len(tokens):
        tok = tokens[i]
        if _is_operator(tok):
            # Assignments with no command after them set variables for the rest of the command.
            for w in seg_env:
                _assign(place, w)
            for ch in tok:
                if ch == "(":
                    subshells.append(place.copy())
                elif ch == ")" and subshells:
                    place = subshells.pop()
            at_head = True
            seg_env = []
            i += 1
            continue

        if at_head and ASSIGNMENT.match(tok):
            seg_env.append(tok)
            i += 1  # env assignment prefix: still at the head
            continue

        if at_head:
            j = i
            while j < len(tokens) and not _is_operator(tokens[j]):
                j += 1
            found = gh_command(tokens[i:j])
            if not found or tuple(found[:2]) not in kinds:
                inner = wrapped_words(tokens[i:j]) if depth < MAX_DEPTH else None
                if inner is not None and inner[1] is None and inner[0].startswith("find") and j < len(tokens) \
                        and tokens[j] == ";":
                    # The lexer cuts the `\;` ending find's -exec off as an operator, so it is put back.
                    inner = wrapped_words(tokens[i:j] + [";"])
                if inner is not None and inner[1] is not None and not inner[2]:
                    # A shell's string runs in a shell of its own, which sees only what was exported,
                    # so the variables this command set are not its to read; eval runs in this one.
                    child = place.copy()
                    if inner[0] != "eval":
                        child.vars = {}
                    creates.extend(scan_gh_in_context(inner[1], kinds=kinds, start=child, depth=depth + 1))
                _follow(place, tokens[i:j])
                seg_env = []  # they applied to that command alone
                i = j
                at_head = False
                continue
            args = list(found[2]) + list(found[3])
            # A command that files nothing is not a create. A live false positive on
            # 2026-07-30: `gh issue create --help` was blocked for having no category,
            # which is absurd and teaches exactly the override habit this exists to
            # avoid. A gate that cries wolf gets ignored. --web hands any of them to a
            # browser form a person completes.
            if not any(a in non_filing_flags(found[:2]) for a in args):
                creates.append((tuple(found[:2]), args, list(seg_env), place.copy()))
            i = j
            at_head = True
            seg_env = []
            continue

        at_head = False
        i += 1

    return creates


# ---- file_writes: which files the command itself writes, and whether it shows what goes in them ----
#
# Written for claude-config#1246. A gate runs BEFORE the command, so a body file the same command
# writes (`cat > body.md <<'EOF' ... EOF` then `gh issue create --body-file body.md`) is not on disk
# yet, or holds an older body the command is about to replace. Reading the disk judged nothing (the
# file was missing, so the gate failed open) or judged the wrong text. What the command writes is
# readable from the command whenever it comes from text the command shows: a heredoc whose body
# expands nothing, a here-string, or echo and printf of plain words.
HEREDOC_MARK = "\x1fheredoc%d\x1f"
HEREDOC_TOKEN = re.compile(r"^\x1fheredoc(\d+)\x1f$")
# Commands whose output is only what the command text shows them: echo and printf print their own
# words, `:` and true print nothing, and cat and tee pass through what they are fed.
SHOWS_ITS_WORDS = {"echo", "printf", ":", "true"}
PASSES_ITS_INPUT = {"cat", "tee"}
HEAD_WORDS = {"!", "{", "if", "then", "else", "elif", "do", "while", "until", "time"}
EXPANDS = re.compile(r"[$`]")


def _cut_heredocs(command, spaced=True):
    """The command with every heredoc body taken out, and the bodies.

    Each opener is replaced by a token of its own, so a reader can tell which command a body feeds.
    spaced puts a space either side of each opener and here-string, as the word reader needs; without
    it each stays against whatever was written before it, so a descriptor number on one (`3<<<`,
    `3<<EOF`) is still there to be seen (_raw_redirections, the third lessons review of #2442).
    Returns (text, [shown]), one entry per body: True when the body is text the command shows
    verbatim, which a quoted delimiter guarantees and an unquoted one gives only when the body holds
    nothing the shell would expand. A body that never closes ends the text, as the shell reads it.
    """
    out, bodies, pending = [], [], []
    i, n, quote, openers = 0, len(command), None, 0
    while i < n:
        c = command[i]
        if quote:
            if c == "\\" and quote == '"' and i + 1 < n:
                out.append(command[i:i + 2])
                i += 2
                continue
            out.append(c)
            if c == quote:
                quote = None
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            out.append(" " if command[i + 1] == "\n" else command[i:i + 2])
            i += 2
            continue
        if c in ("'", '"'):
            quote = c
            out.append(c)
            i += 1
            continue
        if command.startswith("<<<", i):
            out.append(" <<< " if spaced else "<<<")
            i += 3
            continue
        if command.startswith("<<", i):
            # The end marker as the shared reader reads it, a partly quoted one included: any quote
            # in it stops the body expanding, a bare EOF does not (claude-config#2059).
            opener = _sw.heredoc_opener(command, i)
            if opener:
                word, strip_tabs, quoted, i = opener
                pending.append((word, strip_tabs, quoted))
                out.append((" %s " if spaced else "%s") % (HEREDOC_MARK % openers))
                openers += 1
                continue
        if c == "\n":
            # A line ending in a pipe or && carries the command on to the next line.
            last = next((piece.rstrip()[-1] for piece in reversed(out) if piece.strip()), "")
            out.append(" " if last in ("|", "&") else " ; ")
            i += 1
            for word, strip_tabs, quoted in pending:
                lines = []
                while i < n:
                    e = command.find("\n", i)
                    line = command[i:(e if e != -1 else n)]
                    i = (e + 1) if e != -1 else n
                    if (line.lstrip("\t") if strip_tabs else line) == word:
                        break
                    lines.append(line)
                body = "\n".join(lines)
                bodies.append(quoted or not EXPANDS.search(body))
            pending = []
            continue
        out.append(c)
        i += 1
    bodies += [False] * len(pending)  # opened on the last line, so no body the command shows
    return "".join(out), bodies


REDIRECT_TOKEN = re.compile(r"\d*[<>&|]+\Z")


def _stages(command):
    """Every pipeline in the command, as a list of stages, each a (words, redirects, heredocs) triple.

    redirects are (operator, target) pairs, the operator with any descriptor number written against
    it (`2>`, `3<`); heredocs the indexes of the bodies feeding that stage.
    A subshell's opening and closing parenthesis are entries of their own, the strings "(" and ")",
    in order among the pipelines, so a reader can tell where a cd inside one ends.
    Raises Unreadable when the command cannot be tokenized.
    """
    _no_reader()
    text, bodies = _cut_heredocs(command)
    try:
        tokens = _sw.shell_tokens(text)
    except ValueError:
        raise Unreadable("unbalanced quotes")
    pipelines, stages, stage = [], [], ([], [], [])
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        h = HEREDOC_TOKEN.match(tok)
        if h:
            stage[2].append(int(h.group(1)))
        elif set(tok) <= set("&|;()") and tok not in ("|", "|&"):
            if stage[0] or stage[1] or stage[2]:
                stages.append(stage)
            if stages:
                pipelines.append(stages)
            stages, stage = [], ([], [], [])
            pipelines += [ch for ch in tok if ch in "()"]
        elif tok in ("|", "|&"):
            stages.append(stage)
            stage = ([], [], [])
        elif REDIRECT_TOKEN.match(tok) and ("<" in tok or ">" in tok):
            # Its descriptor number (`2>`, claude-config#2235) is the shell's, never a word of the
            # command, and stays on the operator: `3<` reads on descriptor 3, never standard input
            # (the third lessons review of #2442). A reader asking only which way it goes takes it
            # off with _bare.
            target = tokens[i + 1] if i + 1 < len(tokens) else ""
            stage[1].append((tok, target))
            i += 1
        else:
            stage[0].append(tok)
        i += 1
    if stage[0] or stage[1] or stage[2]:
        stages.append(stage)
    if stages:
        pipelines.append(stages)
    return pipelines, bodies


def _name(words):
    """The command a stage runs, past reserved words and assignments, and the words after it."""
    i = 0
    while i < len(words) and (words[i] in HEAD_WORDS or ASSIGNMENT.match(words[i])):
        i += 1
    return (words[i], words[i + 1:]) if i < len(words) else (None, [])


def _bare(op):
    """A redirection operator without the descriptor number written against it: which way it goes.
    _shown reads operators this way, as it always has, since file_writes reads it and the issue field
    gate stands down on a write that is not shown, so a stricter reading there would loosen that gate."""
    return op.lstrip("0123456789")


def _shown(stage, fed, bodies):
    """Whether everything the stage writes out is text the command shows."""
    words, redirects, heredocs = stage
    name, rest = _name(words)
    if name is None:
        return True  # a bare redirect writes nothing
    if name in SHOWS_ITS_WORDS:
        return not any(EXPANDS.search(w) for w in rest)
    if name in PASSES_ITS_INPUT:
        if name == "cat" and any(w != "-" and not w.startswith("-") for w in rest):
            return False  # it copies a file the command does not show
        if heredocs:
            return all(bodies[h] for h in heredocs)
        strings = [t for op, t in redirects if _bare(op) == "<<<"]
        if strings:
            return not any(EXPANDS.search(t) for t in strings)
        if any(_bare(op).startswith("<") for op, _ in redirects):
            return False  # fed from a file
        return fed
    return False


def file_writes(command):
    """Every file the command writes, as (path, appends, shown) in the order written.

    appends is True for >> and tee -a. shown is True when what is written is text the command
    itself shows, so a reader may judge the file's new content from the command; False when it
    comes from anything else (a script, a file, an expansion), which nothing here can read.
    Raises Unreadable when the command cannot be tokenized.
    """
    return [(path, appends, shown) for path, appends, shown, _ in file_writes_in_context(command)]


def file_writes_in_context(command, cwd=None, environ=None):
    """file_writes, with where each write lands as a fourth field (claude-config#1436).

    The landing is the absolute path the target names in the directory and with the variables the
    command has at that write, read as scan_gh_in_context reads them, or None where the gate cannot
    tell (a substitution, a cd it cannot follow). A file written before a later cd is the file where
    it was written, not the one its spelling names after the cd. A cd in a pipeline of several stages
    runs in a subshell of its own, so only a lone command's is followed.
    """
    return [w[:4] for w in _writes_in_context(command, cwd, environ)]


def _stdin_redirections(stage):
    """How many times a stage redirects standard input: each heredoc, each redirection that reads
    (`<`, `<<<`, `<&`, `<>`, on any descriptor, the count that refuses more) and each one aimed at
    descriptor 0 (`0>&3`)."""
    _words, redirects, heredocs = stage
    fds = [op[:len(op) - len(_bare(op))] for op, _ in redirects]
    return len(heredocs) + sum(1 for (op, _), fd in zip(redirects, fds)
                               if "<" in op or (fd and set(fd) == {"0"}))


def mixed_input_writes(command, cwd=None, environ=None):
    """Every file the command writes from a stage that redirects standard input more than once, as
    (path, where it lands or None), read as file_writes_in_context reads them (claude-config#2469).

    The shell gives a stage only its last redirection of standard input, so `cat <<'EOF' < named.md
    > notes.md` writes named.md, not the heredoc _shown judges it by. _shown is left as it is, since
    the issue field gate stands down on a write that is not shown and a stricter reading there would
    loosen it; the work names gate refuses these files instead.
    Raises Unreadable when the command cannot be tokenized."""
    return [(w[0], w[3]) for w in _writes_in_context(command, cwd, environ)
            if _stdin_redirections(w[4]) > 1]


def _writes_in_context(command, cwd, environ):
    """file_writes_in_context's writes, each with the stage that makes it as a fifth field."""
    pipelines, bodies = _stages(command)
    place = Place(cwd, environ if environ is not None else {})
    subshells = []
    writes = []
    for stages in pipelines:
        if stages == "(":
            subshells.append(place.copy())
            continue
        if stages == ")":
            place = subshells.pop() if subshells else place
            continue
        fed = False  # the first stage reads whatever the command was started with
        for stage in stages:
            shown = _shown(stage, fed, bodies)
            name, rest = _name(stage[0])
            targets = []
            if name == "tee":
                appends = any(w in ("-a", "--append") for w in rest)
                targets += [(w, appends) for w in rest if not w.startswith("-")]
            targets += [(t, op.endswith(">>")) for op, t in stage[1] if ">" in op and not op.endswith("&")]
            writes += [(t, appends, shown, resolve_path(t, place)[0], stage) for t, appends in targets]
            fed = shown
        if len(stages) == 1:
            words = stages[0][0]
            if words and all(ASSIGNMENT.match(w) for w in words):
                for w in words:
                    _assign(place, w)  # assignments with no command after them last
            else:
                _follow(place, words)
    return writes


# A descriptor written against a redirection: digits, or a name the shell gives a free descriptor.
DESCRIPTOR = re.compile(r"\d+|\{[A-Za-z_][A-Za-z0-9_]*\}")
RAW_HEREDOC = re.compile("\x1fheredoc\\d+\x1f")


def _raw_redirections(command):
    """Every redirection the command makes, read from its text with the quotes still in it, as
    (written against it, operator) pairs: `3< x` is ("3", "<"), a heredoc opener `3<<EOF` is
    ("3", "<<"), `cat<<EOF` is ("cat", "<<"). None when the text holds what this reading does not
    follow: ANSI quoting (`$'...'`), whose backslashes can escape a quote, or a comment, after which
    the shell reads nothing a word reader sees (the third lessons review of #2442)."""
    text, _ = _cut_heredocs(command, spaced=False)
    out, word, quote, i, n = [], "", None, 0, len(text)
    while i < n:
        c = text[i]
        if quote:
            if c == "\\" and quote == '"' and i + 1 < n:
                word += text[i:i + 2]
                i += 2
                continue
            word += c
            quote = None if c == quote else quote
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            word += text[i:i + 2]
            i += 2
            continue
        if text.startswith("$'", i) or (c == "#" and not word):
            return None
        if c in ("'", '"'):
            quote = c
            word += c
            i += 1
            continue
        mark = RAW_HEREDOC.match(text, i)
        if mark:
            out.append((word, "<<"))
            word, i = "", mark.end()
            continue
        if c in "<>":
            j = i
            while j < n and text[j] in "<>&|":
                j += 1
            out.append((word, text[i:j]))
            word, i = "", j
            continue
        word = "" if c.isspace() or c in ";&|()" else word + c
        i += 1
    return out


def _provable(command, pipelines):
    """Whether this command is one whose standard input redirections can be proved from its words
    (the third lessons review of #2442). It is not when its text read with the quotes in place makes a
    different number of redirections than the word reader found (a quoted `'<'` is a word, which the
    word reader cannot tell from an operator), when any redirection that reads, or that writes onto
    standard input, carries a descriptor (`3<`, `2<&1`, `3<<<`, `{fd}<`, `0>&3`), or when any stage
    hands a string to a shell, eval or env -S, whose commands no stage here shows."""
    raw = _raw_redirections(command)
    if raw is None:
        return False
    stages = [st for p in pipelines if isinstance(p, list) for st in p]
    if len(raw) != sum(len(st[1]) + len(st[2]) for st in stages):
        return False
    for glued, op in raw:
        if DESCRIPTOR.fullmatch(glued) and not (op.startswith(">") and glued in ("1", "2")):
            return False
    return not any(wrapped_words(st[0]) for st in stages)


def _proved_feed(stage, bodies):
    """(state, detail) for the one redirection of standard input on a gh stage: a heredoc or
    here-string that expands nothing is "shown", a plain `<` is "file", and anything else, more than
    one, or none at all is "hidden"."""
    _words, redirects, heredocs = stage
    reads = [(op, t) for op, t in redirects if "<" in op]
    if len(heredocs) + len(reads) != 1:
        return "hidden", None
    if heredocs:
        return ("shown" if bodies[heredocs[0]] else "hidden"), None
    op, target = reads[0]
    if op == "<<<":
        return ("hidden" if EXPANDS.search(target) else "shown"), None
    if op == "<":
        return "file", target
    return "hidden", None


def stdin_feeds(command, kinds):
    """What each gh command of kinds the command runs at the head of a stage reads on its standard
    input (claude-config#2430), as (kind, args, state, detail):
      "shown"   a heredoc or here-string that expands nothing, so it is judged with the command
      "file"    a file fed in with `<`; detail is the word naming it
      "hidden"  everything else
    Hidden is the default. A command is judged shown or file only in the one form that can be proved
    (the third lessons review of #2442): exactly one heredoc, here-string or `<` on the gh stage
    itself, with no descriptor number on it; the first stage of its pipeline, so nothing is piped in;
    no other redirection that reads, on any descriptor; not inside a subshell, a brace group or a
    function body; and nowhere in the command a reading redirection with a descriptor, text the word
    reader may misread, or a string a shell, eval or env -S runs (_provable). A command a shell or
    eval runs from a string is not seen at all, so a caller for whom standard input matters refuses a
    command it does not find here.
    Raises Unreadable when the command cannot be tokenized."""
    pipelines, bodies = _stages(command)
    provable = _provable(command, pipelines)
    out = []
    depth, braces = 0, 0
    for stages in pipelines:
        if stages in ("(", ")"):
            depth = depth + 1 if stages == "(" else max(0, depth - 1)
            continue
        for position, stage in enumerate(stages):
            words = stage[0]
            k = 0
            while k < len(words) and (words[k] in HEAD_WORDS or ASSIGNMENT.match(words[k])):
                k += 1
            opened = words[:k].count("{")
            found = gh_command(words[k:]) if k < len(words) else None
            # One that posts nothing (--help) is passed over, as scan_gh_in_context passes it over.
            if found and tuple(found[:2]) in kinds and \
                    not any(a in non_filing_flags(found[:2]) for a in list(found[2]) + list(found[3])):
                state, detail = "hidden", None
                if provable and position == 0 and not (depth or braces or opened):
                    state, detail = _proved_feed(stage, bodies)
                out.append((tuple(found[:2]), list(found[2]) + list(found[3]), state, detail))
            braces += opened
            if words[:1] == ["}"]:
                braces = max(0, braces - 1)
    return out


def flag_values(args, long_flag, short_flag=None, clustered=False, takes_value=None):
    """Every value given to a flag in one create's argument list.

    Understands the four forms gh accepts: `--flag value`, `--flag=value`,
    `-f value` and `-fvalue`. A flag with no value, or one followed by another
    flag, contributes nothing, so an empty value can never satisfy a gate.

    clustered: also the short flag written after other one letter flags, `-dF body.md` and
    `-dFbody.md`, which gh reads as `-d -F body.md` (claude-config#2412). With no takes_value, which
    letters before it take a value of their own (`-tF` is a title of F) is not known, so every such
    cluster counts, the reading that finds more values, never fewer. Only a caller for whom another
    value can only refuse more asks for it (the work names gate reading the files a command posts); a
    gate that a value satisfies never does.

    takes_value: the command's one letter flags that take a value, from gh's help, so a cluster is
    read as gh reads it, stopping at the first of them (claude-config#2423, _cluster_at). A caller
    gives it where a value read from a letter that is really another flag's value would be wrong in
    the direction that lets text through, such as the repository a command posts to.
    """
    values = []
    i = 0
    n = len(args)
    while i < n:
        tok = args[i]

        if tok == long_flag:
            if i + 1 < n and args[i + 1].strip() and not args[i + 1].startswith("-"):
                values.append(args[i + 1])
                i += 2
                continue
            i += 1
            continue

        if tok.startswith(long_flag + "="):
            values.append(tok.split("=", 1)[1])
            i += 1
            continue

        if short_flag and tok == short_flag:
            if i + 1 < n and args[i + 1].strip() and not args[i + 1].startswith("-"):
                values.append(args[i + 1])
                i += 2
                continue
            i += 1
            continue

        # `-lbug`: an attached value. Guarded against swallowing a long flag that
        # happens to share the short flag's first letter (`--label` vs `-l`).
        if short_flag and not tok.startswith("--") and tok.startswith(short_flag) and len(tok) > len(short_flag):
            values.append(tok[len(short_flag) :])
            i += 1
            continue

        # `-dF body.md`, `-dFbody.md`: the short flag after other one letter flags (clustered only).
        at = (_cluster_at(tok, short_flag[1], takes_value)
              if (clustered and short_flag and len(short_flag) == 2 and tok.startswith("-")
                  and not tok.startswith("--") and short_flag[1] in tok[2:]) else None)
        if at is not None:
            rest = tok[at + 1:]
            if rest.startswith("="):
                rest = rest[1:]
            if rest:
                values.append(rest)
                i += 1
                continue
            if i + 1 < n and args[i + 1].strip():
                values.append(args[i + 1])
                i += 2
                continue

        i += 1
    return values


def _cluster_at(tok, letter, takes_value):
    """Where letter stands as a flag of its own in the one letter cluster tok (`-dR`), or None.

    takes_value None: anywhere after the first letter, the reading that finds more. Otherwise the
    letters of that command that take a value, from gh's help: gh reads a cluster a letter at a time
    and the first letter taking a value takes the rest of the word, so `-tRelease` is a title and holds
    no -R, and `-dtR` is a draft titled R (claude-config#2423)."""
    if takes_value is None:
        return tok.index(letter, 2)
    for k in range(1, len(tok)):
        if tok[k] == letter:
            return k
        if tok[k] in takes_value:
            return None
    return None


# The text of a command that cannot be tokenized, cut where a command could end (a shell operator, a
# line break, a backtick), and each piece's words: runs of anything but whitespace, a redirection or a
# quote, so `"$(gh` still yields gh.
TEXT_PIECE = re.compile(r"[;&|()\n`]")
TEXT_WORD = re.compile(r"[^\s<>'\"]+")


def gated_in_text(command, kinds=BODY_FILE_COMMANDS):
    """Each gated gh command the TEXT of an unreadable command names, as (kind, args) (claude-config#1485).

    The crude reading (crude_gh_command) of every piece of the text, so it reads more than the shell
    would, never less: a mention counts, and a gate asks rather than misses.
    """
    out = []
    for piece in TEXT_PIECE.split(command or ""):
        found = crude_gh_command(TEXT_WORD.findall(piece), kinds)
        if found and tuple(found[:2]) in kinds:
            out.append((tuple(found[:2]), list(found[2]) + list(found[3])))
    return out


# Whether a gh api call writes: a write method, or a field or input flag, which makes gh send a POST
# (gh api's own default). Asked by the session link gate and the work names publish gate
# (claude-config#2105), so the two read a write by one rule.
API_WRITE_FLAGS = {"-f", "-F", "--field", "--raw-field", "--input"}
API_WRITE_METHODS = {"POST", "PATCH", "PUT"}


def api_writes(args):
    """Whether one gh api call's arguments make it write."""
    method = {v.upper() for v in flag_values(args, "--method", "-X")}
    return bool(method & API_WRITE_METHODS) or any(
        a in API_WRITE_FLAGS or any(a.startswith(f + "=") for f in API_WRITE_FLAGS if f.startswith("--"))
        for a in args)


# ---- gh_writes: how many commands of one call write to GitHub ----
#
# ONE count, asked by two gates (claude-config#3742). The label hook (announce_label_gate.py) judges
# a description left to GitHub by what GitHub holds now, which holds only when its command is the
# call's one write. The merge gate (require-changelog-tag.sh) judges an announcement's wording
# before the command runs, which holds only when the merge is the call's one write: `gh pr edit 7
# --body-file new.md && gh pr merge 7` was judged on the description as it stood, then replaced it
# and merged. A copy of the count in each gate would let the two read a call differently (L370), so
# the merge gate asks it from bash through the `writes` verb at the foot of this file.
#
# What is counted: gh pr create, gh pr edit and gh issue edit, and every gh api call that writes
# and is no DELETE. A merge through the GitHub API is one of those, which the merge gate allows
# for. Not counted, so not seen by either gate: a write gh makes under any other subcommand (a
# comment, a review, a label made or renamed), none of which changes a description, and a write
# made by anything but gh.
WRITE_KINDS = frozenset({("pr", "create"), ("pr", "edit"), ("issue", "edit")})


def api_write(args):
    """Whether one gh api call's arguments make it a write that is no DELETE."""
    return "DELETE" not in {v.upper() for v in flag_values(args, "--method", "-X")} and api_writes(args)


def api_calls(command):
    """The arguments of each gh api call the command makes, as the session link gate finds them."""
    out = []
    pipelines, _bodies = _stages(command)
    for stages in pipelines:
        if not isinstance(stages, list):
            continue
        for words, _redirects, _heredocs in stages:
            found = gh_command(words)
            if found and found[0] == "api":
                out.append(list(found[2]) + list(found[3]))
    return out


def gh_writes(command, cwd=None, environ=None, kinds=WRITE_KINDS):
    """(found, apis, writes) for one call's command.

    found is every gh command of `kinds`, as scan_gh_in_context gives them; apis the arguments of
    each gh api call that writes; writes how many commands of the call write to GitHub, which is
    the commands of WRITE_KINDS among found plus apis. `kinds` may ask for more than WRITE_KINDS
    (the label hook also reads gh label edit); what is counted never changes with it.
    Raises Unreadable when the command cannot be read, and that is never a count of none.
    """
    found = scan_gh_in_context(command, cwd, environ, frozenset(kinds) | WRITE_KINDS)
    apis = [args for args in api_calls(command) if api_write(args)]
    return found, apis, sum(1 for kind, _, _, _ in found if kind in WRITE_KINDS) + len(apis)


# ---- asked_too: a gate's two readings of one command (claude-config#3472) ----
#
# The shared reader took a # for a comment by a rule the shell does not follow, so a gh command on
# the rest of that line was left out of everything here (claude-config#3464). It now reads on where
# every shell does, and names the lines it cannot vouch for, but only for a caller that asks. The
# asking, the rule and the words for each named line live in lib/unsure-reading.py, the door every
# gate that asks goes through. What is here is the one way the gates reading through this file
# use it, so that the four of them read a command twice by one rule.


class UnsureLine(Exception):
    """The command holds a line the shared reader named: one it cannot vouch for. The words say
    which line, why, and how to write the command so that it can be read."""


class Unasked(Exception):
    """The reading the reader gives a caller that asks could not be made (the door or the library
    its rule lives in is missing, or the reader cannot be asked). The words say which."""


def unsure_door():
    """(lib/unsure-reading.py, None), or (None, why it could not be loaded)."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib", "unsure-reading.py")
    try:
        spec = importlib.util.spec_from_file_location("unsure_reading", path)
        door = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(door)
        if not (callable(getattr(door, "keeping", None)) and callable(getattr(door, "again", None))):
            return None, (path + " is a copy from before it could keep a gate's first reading (reinstall the "
                          "hooks with claude-sync pull)")
        return door, None
    except Exception:  # noqa: BLE001  whatever stops the load, the gate is told and decides
        return None, (path + ", through which the reader is asked which lines it is unsure of, could not be "
                      "loaded (reinstall the hooks with claude-sync pull)")


def asked_too(read, others=()):
    """What read() finds in a command, by the reading every gate here always made and then by the
    reading the shared reader gives a caller that asks which lines it is unsure of.

    read() is a gate's whole judging of one command: it returns what the gate refuses, or nothing.
    It is run first exactly as it always was, and what it finds, or raises, is the gate's to answer
    in the words it always used: the reader is asked nothing more when read() found something. When
    it found nothing, or could not read the command, the readings it made are made again as the
    reader gives them to a caller that asks:

      - a line the reader names raises UnsureLine, whatever read() made of the rest;
      - a reading that comes back different (a # every shell reads inside a word, read on past)
        has read() run again by that reading, and what it finds then is returned;
      - readings that all come back the same return what read() found, with read() run once, so a
        gate that asks GitHub or git as it judges asks once;
      - a second reading that cannot be made raises Unasked.

    A command read() could not read (it raised Unreadable) raises that Unreadable again unless a
    line was named or the asked reading found something. So asking never refuses less than not
    asking did. others are readers besides this file's own that read() reads through (a second
    copy of this file loaded by a library, which holds its own)."""
    if READER_ERROR is not None:
        return read()
    door, why = unsure_door()
    if door is None:
        found = read()
        if found:
            return found
        raise Unasked(why)
    unread = None
    with door.keeping(_sw, *others) as kept:
        try:
            found = read()
        except ReaderMissing:
            raise
        except Unreadable as e:
            found, unread = None, e
    if found:
        return found

    def guarded():
        try:
            return read()
        except Unreadable as e:
            return e

    got, fault = door.again(kept, None, guarded)
    if fault is not None and door.named(fault):
        raise UnsureLine(door.told(fault))
    if unread is not None and not (got and not isinstance(got, Unreadable)):
        raise unread
    if isinstance(got, Unreadable):
        # Read on past a # the shells read inside a word, the command could not be read to its
        # end, and no line was named: it is a command the gate cannot read.
        raise got
    if got:
        return got
    if fault is not None:
        raise Unasked(str(fault))
    return None


def deny_payload(reason):
    """The PreToolUse response that blocks the tool call."""
    return {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }
    }


def plural_issues(count):
    """"1 issue" / "3 issues", for a message that reads correctly either way."""
    return "1 issue" if count == 1 else "{n} issues".format(n=count)


def _main(argv):
    """`gh_issue_scan.py writes [<cwd>]`, the command on standard input: gh_writes for a gate
    written in bash. Prints {"writes": <count>}, or {"unread": "<why>"} for a command that cannot
    be read; exits 64 for anything else asked of it. A caller that gets neither has no count."""
    import json
    if argv[:1] != ["writes"] or len(argv) > 2:
        sys.stderr.write("usage: gh_issue_scan.py writes [<cwd>] < the command\n")
        return 64
    command = sys.stdin.buffer.read().decode("utf-8", "replace")
    try:
        out = {"writes": gh_writes(command, argv[1] if len(argv) > 1 and argv[1] else None, dict(os.environ))[2]}
    except Unreadable as e:
        out = {"unread": str(e) or "the command could not be read"}
    json.dump(out, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(_main(sys.argv[1:]))
