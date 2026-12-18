"""The judge for check-zsh-words.sh (claude-config#5334): does a Bash command, in a shell that is
zsh, hold one of the readings where zsh does something other than what the command's text says?

zsh, which runs the Bash tool on both Macs, does not split an unquoted variable into words.
Measured with zsh 5.9:

  G="git -C dir"; $G show      "command not found: git -C dir": the value is one word
  R="--repo a/b --reason x"; gh issue close 5 $R     gh is handed one flag named "--repo a/b ..."
  F="a.ts b.ts"; wc -l $F      wc is handed one file named "a.ts b.ts"
  L="a b c"; for x in $L       the loop runs once, with all of "a b c"
  A=$(find . -name x); for d in $A     the loop runs once, with every line of the output

Reads the hook payload on stdin. Exits 0 to pass, 3 to refuse (printing the whole sentence, which
says what zsh does and the form to write), and 4 when the command could not be read word by word
(printing why), for the wrapper's crude reading to decide. With --name it prints the name of the
rule that refuses in place of the sentence, and with --rules it prints every rule's name and reads
nothing.

It refuses only what it can read as one of those forms. A command it cannot place (a name set by
read or a loop, a value built from other variables, a path with a space in it run as a program,
the words handed to eval) passes, and so does every command in bash, sh or another shell, and
every command that turns splitting on (setopt shwordsplit, emulate sh, ${=G}). A variable standing
where the command reads one value passes whatever it holds: the value of an option that takes one
(VALUED says which short options do, by command; any long option written without = counts), a
here string, a redirection's target, a search pattern, an element of an array, a word after ssh's
host. After -- no word is read as flags; file names there are still judged as file names. What a
variable was set to is kept as far as zsh keeps it: a function's local ends with the function, a
subshell's and a substitution's assignments end with them, and one written in front of a command
lasts for that command alone, while one followed only by redirections lasts like any other. A name
a function sets without local is not known after the function's body, since the text does not say
where the function runs. In a script handed to zsh by a heredoc or a pipe, whose commands come
without their text, a subshell's cannot be told from the rest, so a name set twice there is not
judged. A command the shared reader could only cut crudely, or that hands a shell commands made as
it runs, is not refused on that reading. It never runs the command: beyond the text of the call it only
asks whether a word names a program on PATH.

RULES is the table: one row per reading, a name and the function that finds it. A row is given
the words of one command of the call, where its name stands among them, and what each variable was
last set to in the shell that runs it, and returns the sentence to refuse with, or None. A new
reading is a new function and a new row, with a command a session really ran in
check-zsh-words-fixtures/refused.jsonl under the row's name.
"""
import importlib.util
import json
import os
import re
import shutil
import sys

# Loading lib/shell-words.py must leave no bytecode beside it in lib/ (claude-config#2080).
sys.dont_write_bytecode = True
HOOKS = os.path.dirname(os.path.abspath(__file__))

NAME = r"[A-Za-z_][A-Za-z0-9_]*"
# A word that is one variable and nothing else, outside quotes: $G or ${G}.
WHOLE = re.compile(r"\$(?:(%s)|\{(%s)\})\Z" % (NAME, NAME))
# A word setting a variable: its name, whether it adds, and the value as written, quotes kept.
SETS = re.compile(r"(%s)(\+?)=(.*)\Z" % NAME, re.S)
# Builtins whose arguments declare or set variables, and those that store what they read in them.
DECLARERS = {"local", "export", "typeset", "declare", "readonly", "integer", "float", "private"}
STORERS = {"read", "vared", "getopts", "unset", "for", "foreach", "select", "mapfile", "readarray"}
# In a function a declarer makes a local, which ends with the function. export does not (zsh reads
# it as typeset -gx), and neither does a declarer given -g.
LASTING = {"export"}
GLOBAL_OPTION = re.compile(r"[-+][A-Za-z]*g")
# A function header as one word: `f()`, or `f(){` with the brace of its body against it.
FUNCTION_HEAD = re.compile(r"[^\s(){}]+\(\)\{?\Z")
# Commands a value handed over as one word instead of several does no harm to: they print it, test
# it or read the words back out of it themselves.
ONE_WORD_IS_FINE = {"echo", "print", "printf", "[", "[[", "test", ":", "true", "false", "return", "exit",
                    "let", "eval", "case", "set", "shift"} | DECLARERS
# The command turns word splitting on somewhere, so an unquoted variable may be split after all.
SPLITS = re.compile(r"(?i)sh_?word_?split|\bemulate\s+(?:-\w+\s+)*(?:sh|bash|ksh)\b|\bset\s+-\w*y")
# A substitution whose output is one value by construction, so a loop over it runs once and is right.
ONE_VALUE = re.compile(r"\bhead\s+-(?:n\s*)?1\b|\btail\s+-(?:n\s*)?1\b|\bwc\s+-|\brev-parse\b|\bmerge-base\b|\bdate\b"
                       r"|\bbasename\b|\bdirname\b|\bpwd\b|\bmktemp\b|--count\b|\bwhoami\b|\bhostname\b"
                       r"|--show-current\b")
# A word that reads as a file's name: it ends in a dot and an extension that starts with a letter.
FILE_NAME = re.compile(r"[^\s\0]*\.[A-Za-z][A-Za-z0-9]{0,5}\Z")
# A word that reads as a flag: one or two dashes and a letter.
FLAG = re.compile(r"-{1,2}[A-Za-z]")
# For each command, the letters of its short options whose next word is their value (a message, a
# pattern, a count), not a flag or a file. A command named here with no letters has no such option,
# so the word after any of its short options is judged like any other. The row is the command's,
# not a subcommand's: git's holds the letters any git subcommand reads a value after.
_GREP = "efmABCdD"
_SHELL = "co"
VALUED = {
    "git": "mCcbBeFnSG", "gh": "tbFRHBfqLlamSswXrp",
    "grep": _GREP, "egrep": _GREP, "fgrep": _GREP, "rg": "efmABCgtTrjMdE", "ag": "GgmABC", "ack": "mABCg",
    "sed": "efi", "awk": "Fvf", "jq": "fL", "psql": "cfdUhpvo", "curl": "dHXouAeFbcmwxTKE",
    "bash": _SHELL, "sh": _SHELL, "zsh": _SHELL, "dash": _SHELL, "ksh": _SHELL,
    "python3": "cmWX", "python": "cmWX", "node": "epr", "perl": "eE", "ruby": "eIr",
    "head": "nc", "tail": "nc", "sort": "ktoT", "cut": "dfcb", "xargs": "InPdLEs", "tar": "fC",
    "make": "Cfj", "date": "dfrv", "kill": "s", "diff": "UIxL", "ssh": "bcDEeFIiJLlmOopQRSWw",
    "mkdir": "m", "touch": "trd", "stat": "ft", "du": "d", "open": "ab", "shasum": "a", "basename": "s",
    "wc": "", "ls": "", "cat": "", "rm": "", "cp": "", "mv": "", "chmod": "", "tr": "", "dirname": "",
}
# For a command with no row above, the short options most often followed by a value.
VALUED_ELSEWHERE = {"-m", "-t", "-e", "-c", "-b", "-F"}
# One short option, or a run of them: -m, -am, -rne.
SHORT = re.compile(r"-([A-Za-z]{1,4})\Z")
# find's words that start with a dash and take no value; every other one (-name, -path, -newer)
# is followed by its value.
FIND_BARE = {"-print", "-print0", "-delete", "-empty", "-ls", "-prune", "-depth", "-follow", "-xdev", "-mount",
             "-nouser", "-nogroup", "-true", "-false", "-quit", "-o", "-or", "-a", "-and", "-not",
             "-L", "-H", "-P", "-E", "-X", "-d", "-s", "-x"}
# Options that take two words, a name and then its value.
TAKES_TWO = {"--arg", "--argjson", "--slurpfile", "--rawfile"}
# Commands whose first word that is no option is a pattern to search for, not a file.
PATTERN_FIRST = {"grep", "egrep", "fgrep", "rg", "ag", "ack"}
# A word in one pair of quotes whole that holds nothing a shell expands.
QUOTED_WHOLE = re.compile(r"""(['"])([^\s'"$`\\]+)\1\Z""")


def say(text, code):
    sys.stdout.buffer.write(text.encode("utf-8", "replace"))
    sys.exit(code)


def _past_parens(text, i):
    """The index just past the `)` that closes the `(` at text[i], quotes and nested substitutions
    read as the shell reads them; the end of text when it never closes."""
    depth, n, dq = 0, len(text), False
    while i < n:
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if c == "'" and not dq:
            j = text.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '"':
            dq = not dq
        elif c == "$" and text[i + 1:i + 2] == "(" and depth:
            i = _past_parens(text, i + 1)
            continue
        elif not dq and c == "(":
            depth += 1
        elif not dq and c == ")":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


def _past_braces(text, i):
    """The index just past the `}` that closes the `{` at text[i]; the end of text when none does."""
    depth, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


def words_of(text):
    """One command's words as written, quotes kept, cut at whitespace outside quotes and outside
    any substitution or ${...} the command holds."""
    words = []
    i, n, dq, start = 0, len(text), False, None
    while i < n:
        c = text[i]
        if not dq and c in " \t\r\n":
            if start is not None:
                words.append(text[start:i])
                start = None
            i += 1
            continue
        if start is None:
            start = i
        if c == "\\":
            i += 2
        elif c == "'" and not dq:
            j = text.find("'", i + 1)
            i = n if j < 0 else j + 1
        elif c == '"':
            dq = not dq
            i += 1
        elif c == "`":
            j = i + 1
            while j < n and text[j] != "`":
                j += 2 if text[j] == "\\" else 1
            i = j + 1
        elif c == "$":
            nxt = text[i + 1:i + 2]
            if nxt == "'" and not dq:
                j = i + 2
                while j < n and text[j] != "'":
                    j += 2 if text[j] == "\\" else 1
                i = j + 1
            elif nxt == "(":
                i = _past_parens(text, i + 1)
            elif nxt == "{":
                i = _past_braces(text, i + 1)
            else:
                i += 1
        else:
            i += 1
    if start is not None:
        words.append(text[start:])
    return words


class Held:
    """What a variable was last set to: several words written out in one quoted string (words), or
    the output of a substitution (inner, its text)."""
    __slots__ = ("words", "inner")

    def __init__(self, words=None, inner=None):
        self.words, self.inner = words, inner


def held(value):
    """The Held for a value as written, quotes kept, or None for a value that is one word, an
    array, or anything this cannot place."""
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        inner = value[1:-1]
        if value[0] == '"':
            whole = inner.startswith("$(") and _past_parens(inner, 1) == len(inner)
            if whole or (inner[:1] == "`" == inner[-1:] and inner.count("`") == 2):
                return Held(inner=inner)
            # A substitution inside the string stands for one unknown word: its own spaces are not
            # the value's.
            flat, i = [], 0
            while i < len(inner):
                if inner.startswith("$(", i):
                    i = _past_parens(inner, i + 1)
                    flat.append("\0")
                elif inner[i] == "`":
                    j = inner.find("`", i + 1)
                    i = len(inner) if j < 0 else j + 1
                    flat.append("\0")
                else:
                    flat.append(inner[i])
                    i += 1
            inner = "".join(flat)
        # A quote of the same kind left inside means the word is more than this one string.
        if value[0] in inner.replace("\\" + value[0], ""):
            return None
        words = inner.split()
        return Held(words=words) if len(words) > 1 else None
    if value.startswith("$(") and _past_parens(value, 1) == len(value):
        return Held(inner=value)
    if len(value) >= 2 and value[0] == "`" == value[-1] and value.count("`") == 2:
        return Held(inner=value)
    return None


def _named(word):
    m = WHOLE.match(word)
    return (m.group(1) or m.group(2)) if m else None


def _program(word):
    """A command's name as the shell runs it. The reader writes a word cut by quoting plain and
    leaves a word quoted whole as typed, and zsh runs "wc" as it runs wc. A reserved word is the
    exception, so a rule that asks for one asks the word as typed."""
    m = QUOTED_WHOLE.match(word)
    return m.group(2) if m else word


def _shown(words):
    return " ".join(words).replace("\0", "$(...)")


def _array(name, words):
    return "%s=(%s)" % (name, _shown(words))


def _short_takes_value(command, option):
    """Whether the word after this short option of the command is the option's value."""
    if command == "find":
        return option[:1] == "-" and option[1:2].isalpha() and option not in FIND_BARE
    letters = VALUED.get(command)
    if letters is None:
        return option in VALUED_ELSEWHERE
    m = SHORT.match(option)
    if not m:
        return False
    run = m.group(1)
    # In a run only the last option can be waiting for a word: after an earlier one that takes a
    # value, the rest of the run is that value.
    return run[-1] in letters and not any(c in letters for c in run[:-1])


def _ssh_remote(words, at, i):
    """Whether words[i] comes after ssh's host: ssh joins those words with spaces and the shell at
    the far end splits them again, so one word there is as good as several."""
    if os.path.basename(_program(words[at])) != "ssh":
        return False
    j = at + 1
    while j < i:
        if words[j][:1] != "-":
            return True
        j += 2 if _short_takes_value("ssh", words[j]) else 1
    return False


def _only_redirections(words):
    """Whether these words are redirections and their targets and nothing else, so that the
    assignments in front of them are the whole command and last."""
    i = 0
    while i < len(words):
        m = sw.REDIRECT_WORD.match(words[i])
        if not m:
            return False
        i += 1 if m.group(1) else 2
    return True


def _one_value(words, at, i):
    """Whether words[i] stands where the command reads one value, whatever that value holds: an
    option's value, a here string, a redirection's target."""
    before = words[i - 1]
    if i - 1 > at and _short_takes_value(os.path.basename(_program(words[at])), before):
        return True
    if before.startswith("--") and len(before) > 2 and "=" not in before:
        return True
    if i - 2 > at and words[i - 2] in TAKES_TWO:
        return True
    m = sw.REDIRECT_WORD.match(before)
    return bool(m and not m.group(1))


def unsplit_command(words, at, table):
    """A command run from a variable holding its name and arguments in one string."""
    name = _named(words[at]) if at < len(words) else None
    got = table.get(name)
    if not got or not got.words or "/" in got.words[0] or "\0" in got.words[0]:
        return None
    # A value whose first word is no program could be a path with a space in it, which zsh runs
    # as the one word it is.
    if not (shutil.which(got.words[0]) or any(w[:1] == "-" for w in got.words[1:])):
        return None
    shown = _shown(got.words)
    return ("this command runs $%s, which it set to \"%s\". zsh, which runs the Bash tool here, does not split an "
            "unquoted variable into words, so it looks for one program named \"%s\" and answers \"command not "
            "found\" or \"no such file or directory\", and with the error hidden or piped on that reads as an "
            "empty result. Keep the words in an array and run it quoted: %s, then \"${%s[@]}\" in place of $%s; "
            "or write the command out each time (claude-config#5334)"
            % (name, shown, shown, _array(name, got.words), name, name))


def unsplit_flags(words, at, table):
    """Several flags kept in one string and handed to a command as one word."""
    if at >= len(words) or _program(words[at]) in ONE_WORD_IS_FINE:
        return None
    for i in range(at + 1, len(words)):
        name = _named(words[i])
        got = table.get(name)
        if not got or not got.words or not FLAG.match(got.words[0]):
            continue
        # One short flag and its value in one word is read by the command as the flag and its
        # value (head "-n 2" prints two lines), so only a long flag or a second flag is refused.
        if not (got.words[0].startswith("--") or sum(1 for w in got.words if FLAG.match(w)) > 1):
            continue
        # After -- no word is a flag, and a value is one word by its place.
        if words[i - 1] == "--" or _one_value(words, at, i) or _ssh_remote(words, at, i):
            continue
        return ("this command hands $%s, which it set to \"%s\", to %s. zsh, which runs the Bash tool here, does "
                "not split an unquoted variable into words, so %s is given all of it as one argument and answers "
                "\"unknown flag\" or reads the rest as the first flag's value. Keep the flags in an array and pass "
                "it quoted: %s, then \"${%s[@]}\" in place of $%s; or write the flags out (claude-config#5334)"
                % (name, _shown(got.words), words[at], words[at], _array(name, got.words), name, name))
    return None


def unsplit_files(words, at, table):
    """Several file names kept in one string and handed to a command as one word."""
    if at >= len(words) or _program(words[at]) in ONE_WORD_IS_FINE:
        return None
    for i in range(at + 1, len(words)):
        name = _named(words[i])
        got = table.get(name)
        if not got or not got.words or not all(FILE_NAME.match(w) and w[:1] != "-" for w in got.words):
            continue
        # A value whose first word starts at the root and whose later words do not is more likely
        # one path with a space in it, which zsh hands over whole, as it should.
        if len({w[:1] in ("/", "~") for w in got.words}) > 1:
            continue
        if _one_value(words, at, i) or _ssh_remote(words, at, i):
            continue
        # The first word a search command reads that is no option is its pattern, and a pattern
        # of dotted words (console.log error.stack) reads like file names.
        if os.path.basename(_program(words[at])) in PATTERN_FIRST and all(w[:1] == "-" for w in words[at + 1:i]):
            continue
        return ("this command hands $%s, which it set to \"%s\", to %s. zsh, which runs the Bash tool here, does "
                "not split an unquoted variable into words, so %s is given all of it as one argument and looks "
                "for one file of that whole name: it answers \"No such file\", or matches nothing and says so in "
                "silence. Keep the names in an array and pass it quoted: %s, then \"${%s[@]}\" in place of $%s; "
                "or write the names out (claude-config#5334)"
                % (name, _shown(got.words), words[at], words[at], _array(name, got.words), name, name))
    return None


def unsplit_loop(words, at, table):
    """A loop over a variable holding a list in one string, or the lines a substitution printed."""
    if at >= len(words) or words[at] not in ("for", "foreach", "select") or "in" not in words[at:]:
        return None
    for word in words[words.index("in", at) + 1:]:
        name = _named(word)
        got = table.get(name)
        if not got or (got.inner and ONE_VALUE.search(got.inner)):
            continue
        what = ("\"%s\"" % _shown(got.words)) if got.words else "the output of a substitution"
        return ("this command loops over $%s, which it set to %s. zsh, which runs the Bash tool here, does not "
                "split an unquoted variable into words, so the loop runs once, with the whole value as its one "
                "item. Split it where it is read: ${=%s} for words, ${(f)%s} for lines; or loop over an array, "
                "%s=(...) then \"${%s[@]}\" (claude-config#5334)" % (name, what, name, name, name, name))
    return None


# One row per reading: its name, and the function that finds it in one command of the call.
RULES = (
    ("a command kept in one string", unsplit_command),
    ("flags kept in one string", unsplit_flags),
    ("file names kept in one string", unsplit_files),
    ("a loop over a list kept in one string", unsplit_loop),
)


try:
    _spec = importlib.util.spec_from_file_location("shell_words", os.path.join(HOOKS, "lib", "shell-words.py"))
    sw = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(sw)
except Exception:
    sw = None


def _array_end(words, i, start):
    """The index just past the last word of the array whose ( stands at words[i][start]; the end
    of words when it never closes."""
    end = _past_parens(" ".join(words[i:]), start)
    reached = 0
    for j in range(i, len(words)):
        reached += len(words[j])
        if reached >= end:
            return j + 1
        reached += 1
    return len(words)


def _setting(words, i):
    """(the name, the Held it is set to or None, the index of the next word) when words[i] sets a
    variable, else None. An array's words are its elements, so they are passed over: none of them
    is a command or an assignment."""
    m = SETS.match(words[i])
    if not m:
        return None
    if m.group(3)[:1] == "(":
        return m.group(1), None, _array_end(words, i, m.start(3))
    return m.group(1), (None if m.group(2) else held(m.group(3))), i + 1


def _front(words, header=False):
    """What stands in front of the command's own name among its words as written: (where the name
    stands, a (name, Held or None) for each variable set there, a True for each function body
    opened there and a False for each other brace, how many braces close there, whether a function
    header ends the words with the brace of its body still to come). header says the command
    before ended that way."""
    i, closed = 0, 0
    while words[i:i + 1] == ["}"]:
        i, closed = i + 1, closed + 1
    opened = []
    if words[i:i + 1] == ["function"] and len(words) > i + 1:
        header = not words[i + 1].endswith("{")
        i += 2
        if header and words[i:i + 1] == ["()"]:
            i += 1
        elif not header:
            opened.append(True)
    elif i < len(words) and FUNCTION_HEAD.match(words[i]):
        header = not words[i].endswith("{")
        if not header:
            opened.append(True)
        i += 1
    elif words[i + 1:i + 2] == ["()"]:
        header = True
        i += 2
    past = sw.RESERVED | set(sw.ZSH_MODIFIERS) | {"("}
    sets = []
    while i < len(words):
        found = _setting(words, i)
        if words[i] == "{":
            opened.append(header)
        elif found:
            sets.append(found[:2])
            header = False
            i = found[2]
            continue
        elif words[i] not in past and _program(words[i]) not in sw.ZSH_MODIFIERS:
            break
        header = False
        i += 1
    return i, sets, opened, closed, header and i >= len(words)


class Shell:
    """One shell of the call as its commands are read in order: what each variable was last set to
    (table), and the braces still open."""

    def __init__(self, table=None, blind=False):
        self.table = dict(table or {})
        # One entry for each brace still open: None for a group, and for a function's body the
        # table as it stood in front of the body with the names the body sets for good.
        self.open = []
        self.header = False
        # blind says the commands may hold a subshell's among them with nothing to tell which, so
        # a name set a second time may have been set in a subshell that has ended since.
        self.blind = blind
        self.names = set()

    def enter(self, words):
        """(where the command's name stands, what its words in front set), with the braces those
        words close and open taken in."""
        at, sets, opened, closed, self.header = _front(words, self.header)
        for _ in range(min(closed, len(self.open))):
            body = self.open.pop()
            if body:
                # The body runs where the function is called, which the text does not place, so
                # a name it sets for good is not known from here on. Its locals end with it.
                self.table = body[0]
                for name in body[1]:
                    self.table.pop(name, None)
        for body in opened:
            self.open.append((dict(self.table), set()) if body else None)
        return at, sets

    def _set(self, name, got, local=False):
        if self.blind and name in self.names:
            got = None
        self.names.add(name)
        if got:
            self.table[name] = got
        else:
            self.table.pop(name, None)
        if not local:
            for body in self.open:
                if body:
                    body[1].add(name)

    def note(self, words, at, sets):
        """Record what this command sets each variable to."""
        head = _program(words[at]) if at < len(words) else ""
        rest = words[at + 1:]
        if head in DECLARERS:
            local = any(self.open) and head not in LASTING and not any(GLOBAL_OPTION.match(w) for w in rest)
            i = 0
            while i < len(rest):
                found = _setting(rest, i)
                if found:
                    self._set(found[0], found[1], local)
                    i = found[2]
                    continue
                # A local declared with no value starts empty.
                if local and re.fullmatch(NAME, rest[i]):
                    self._set(rest[i], None, True)
                i += 1
        elif _only_redirections(words[at:]):
            # With no command word, a redirection included, the assignments are the command.
            for name, got in sets:
                self._set(name, got)
        # Otherwise the words in front set their variables for that one command, and zsh puts
        # back what they held when it ends.
        if head in STORERS:
            for word in rest:
                if word == "in":
                    break
                self._set(word.split("?", 1)[0], None)
        if head == "printf" and "-v" in rest[:-1]:
            self._set(rest[rest.index("-v") + 1], None)


class Shells:
    """The shells that run the commands of one text: its own, and one for each subshell and each
    substitution written in it, which starts from what the shell around it knew and hands nothing
    back. Without the text (a script handed over by a heredoc or a pipe) every command is read as
    the one shell's, and blind says whether a subshell's may be among them."""

    def __init__(self, text=None, blind=False):
        self.cut, self.next = [], 0
        if text is not None:
            blind = False
        # A subshell and a substitution each need a ( in the text.
        if text and "(" in text:
            parts = []
            try:
                cut = sw.commands(text, parts=parts)
            except Exception:
                cut = []
            self.cut = [(t, p["scope"]) for (_, t), p in zip(cut, parts)]
            blind = not self.cut
        self.known = {0: Shell(blind=blind)}
        self.scope = (0,)

    def of(self, text):
        """The Shell that runs the command with this text, the commands asked about in the order
        the reader gives them. A command the reader made from another (a word in braces written
        out) is not among the text's own, and runs where the one before it did."""
        if self.next < len(self.cut) and self.cut[self.next][0] == text:
            self.scope = self.cut[self.next][1]
            self.next += 1
        for outer, inner in zip(self.scope, self.scope[1:]):
            if inner not in self.known:
                self.known[inner] = Shell(self.known[outer].table)
        return self.known[self.scope[-1]]


def shell_of(wrapper):
    """The shell a wrapper's inner commands run in, or None where they are not judged: eval is
    handed its words after zsh has expanded them once, so what it runs is not the text written."""
    head = wrapper.split()[0] if wrapper else ""
    return head if head in sw.SHELLS else None


def _handed(text):
    """The string a wrapper command hands its shell, or None when it hands none as a string."""
    try:
        found = sw.wrapped(sw.command_rest(text)[0])
    except Exception:
        return None
    return found[1] if found else None


def refusal(command, shell=None):
    """(the rule's name, the sentence) for the first command of the call a rule refuses, else None."""
    if SPLITS.search(command):
        return None
    # names[d] is the shell running the commands d wrappers deep, and homes[d] the Shells of the
    # text they are written in; the Bash tool's own comes first.
    names = [shell or os.path.basename(os.environ.get("SHELL", "")) or "zsh"]
    homes = [Shells(command)]
    for _, text, wrapper, _, depth in sw.every_command(command):
        del names[depth + 1:]
        del homes[depth + 1:]
        if depth < len(names) and names[depth] == "zsh":
            home = homes[depth].of(text)
            words = words_of(text)
            at, sets = home.enter(words)
            for name, rule in RULES:
                said = rule(words, at, home.table)
                # A reading the shared reader does not vouch for may have cut the command where
                # no shell does, so nothing is refused on it.
                if said:
                    return None if sw.read_crudely(command) else (name, said)
            home.note(words, at, sets)
        if wrapper and wrapper not in ("direct", "source"):
            names.append(shell_of(wrapper))
            homes.append(Shells(_handed(text), "(" in command) if names[-1] == "zsh" else Shells())
    return None


def main():
    if sys.argv[1:] == ["--rules"]:
        say("".join(name + "\n" for name, _ in RULES), 0)
    if sw is None:
        say(os.path.join(HOOKS, "lib", "shell-words.py") + ", the reader of the command, could not be loaded"
            " (reinstall the hooks with claude-sync pull)", 4)
    raw = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    try:
        data = json.loads(raw)
    except ValueError:
        say("it could not read the hook payload (it is not JSON)", 4)
    # The one rule for a gate with its own reader (lib/push-scope.sh ps_payload_unread,
    # claude-config#2057): not an object, a tool input that is not an object, or a command that is not
    # text cannot be read as a call, so the wrapper's crude reading of every word in it decides.
    unread = "it could not read the hook payload as a call (JSON without the command as text where it belongs)"
    if not isinstance(data, dict):
        say(unread, 4)
    if data.get("tool_name") != "Bash":
        sys.exit(0)
    ti = data.get("tool_input")
    if ti is not None and not isinstance(ti, dict):
        say(unread, 4)
    command = (ti or {}).get("command")
    if command is not None and not isinstance(command, str):
        say(unread, 4)
    if not command:
        sys.exit(0)
    try:
        found = refusal(command)
    except Exception:
        say(os.path.join(HOOKS, "lib", "shell-words.py") + " could not read the command", 4)
    if found:
        say(found[0] if sys.argv[1:] == ["--name"] else found[1], 3)
    sys.exit(0)


if __name__ == "__main__":
    main()
