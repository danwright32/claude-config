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
every command that turns splitting on (setopt shwordsplit, emulate sh, ${=G}). It never runs the command: beyond the text of the call it only
asks whether a word names a program on PATH.

RULES is the table: one row per reading, a name and the function that finds it. A row is given
one command of the call and what each variable was last set to earlier in the call, and returns the
sentence to refuse with, or None. A new reading is a new function and a new row, with a command a
session really ran in check-zsh-words-fixtures/refused.jsonl under the row's name.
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
NAME_AT = re.compile(NAME + r"|[0-9]")
# A word that is one variable and nothing else, outside quotes: $G or ${G}.
WHOLE = re.compile(r"\$(?:(%s)|\{(%s)\})\Z" % (NAME, NAME))
# A word setting a variable: its name, whether it adds, and the value as written, quotes kept.
SETS = re.compile(r"(%s)(\+?)=(.*)\Z" % NAME, re.S)
# Builtins whose arguments declare or set variables, and those that store what they read in them.
DECLARERS = {"local", "export", "typeset", "declare", "readonly", "integer", "float", "private"}
STORERS = {"read", "vared", "getopts", "unset", "for", "foreach", "select", "mapfile", "readarray"}
# A function header in front of the first command of its body: `f() {`, `f () {`, `function f {`.
FUNCTION_HEAD = re.compile(r"[^\s()]+\(\)\Z")
# Commands a value handed over as one word instead of several does no harm to: they print it, test
# it or read the words back out of it themselves.
ONE_WORD_IS_FINE = {"echo", "print", "printf", "[", "[[", "test", ":", "true", "false", "return", "exit",
                    "let", "eval", "case", "set", "shift"} | DECLARERS
# The command turns word splitting on somewhere, so an unquoted variable may be split after all.
SPLITS = re.compile(r"(?i)sh_?word_?split|\bemulate\s+(?:-\w+\s+)*(?:sh|bash|ksh)\b|\bset\s+-\w*y")
# A substitution whose output is one value by construction, so a loop over it runs once and is right.
ONE_VALUE = re.compile(r"\bhead\s+-(?:n\s*)?1\b|\btail\s+-(?:n\s*)?1\b|\bwc\s+-|\brev-parse\b|\bmerge-base\b|\bdate\b"
                       r"|\bbasename\b|\bdirname\b|\bpwd\b|\bmktemp\b|--count\b|\bwhoami\b|\bhostname\b")
# A word that reads as a file's name: it ends in a dot and an extension that starts with a letter.
FILE_NAME = re.compile(r"[^\s\0]*\.[A-Za-z][A-Za-z0-9]{0,5}\Z")
# Short options whose next word is their value, a message, a title or a pattern, not a file.
TAKES_A_VALUE = {"-m", "-t", "-e", "-c", "-b", "-F"}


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


def reading(text):
    """One command's text as (words, reads). words are its words as written, quotes kept, cut at
    whitespace outside quotes. reads are the variables zsh expands in it, each (name, where the
    name ends, whether it is written ${name}): those in single quotes, behind a backslash, or
    inside a substitution (whose commands the reader gives as commands of their own) are left out."""
    words, reads = [], []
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
                j = _past_braces(text, i + 1)
                if re.fullmatch(NAME, text[i + 2:j - 1]):
                    reads.append((text[i + 2:j - 1], j, True))
                i = j
            else:
                m = NAME_AT.match(text, i + 1)
                if m:
                    reads.append((m.group(0), m.end(), False))
                    i = m.end()
                else:
                    i += 1
        else:
            i += 1
    if start is not None:
        words.append(text[start:])
    return words, reads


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


def _shown(words):
    return " ".join(words).replace("\0", "$(...)")


def _array(name, words):
    return "%s=(%s)" % (name, _shown(words))


def unsplit_command(words, at, text, reads, table):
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


def unsplit_flags(words, at, text, reads, table):
    """Several flags kept in one string and handed to a command as one word."""
    if at >= len(words) or words[at] in ONE_WORD_IS_FINE:
        return None
    for word in words[at + 1:]:
        name = _named(word)
        got = table.get(name)
        if not got or not got.words:
            continue
        flags = [w for w in got.words if re.match(r"-{1,2}[A-Za-z]", w)]
        # One short flag and its value in one word is read by the command as the flag and its
        # value (head "-n 2" prints two lines), so only a long flag or a second flag is refused.
        if not (got.words[0].startswith("--") or len(flags) > 1) or got.words[0][:1] != "-":
            continue
        return ("this command hands $%s, which it set to \"%s\", to %s. zsh, which runs the Bash tool here, does "
                "not split an unquoted variable into words, so %s is given all of it as one argument and answers "
                "\"unknown flag\" or reads the rest as the first flag's value. Keep the flags in an array and pass "
                "it quoted: %s, then \"${%s[@]}\" in place of $%s; or write the flags out (claude-config#5334)"
                % (name, _shown(got.words), words[at], words[at], _array(name, got.words), name, name))
    return None


def unsplit_files(words, at, text, reads, table):
    """Several file names kept in one string and handed to a command as one word."""
    if at >= len(words) or words[at] in ONE_WORD_IS_FINE:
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
        before = words[i - 1]
        if before in TAKES_A_VALUE or (before.startswith("--") and "=" not in before):
            continue
        return ("this command hands $%s, which it set to \"%s\", to %s. zsh, which runs the Bash tool here, does "
                "not split an unquoted variable into words, so %s is given all of it as one argument and looks "
                "for one file of that whole name: it answers \"No such file\", or matches nothing and says so in "
                "silence. Keep the names in an array and pass it quoted: %s, then \"${%s[@]}\" in place of $%s; "
                "or write the names out (claude-config#5334)"
                % (name, _shown(got.words), words[at], words[at], _array(name, got.words), name, name))
    return None


def unsplit_loop(words, at, text, reads, table):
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


def _command_at(words):
    """Where the command's own name stands among its words as written: past a function header,
    reserved words, assignments and the modifiers zsh runs the command behind."""
    i = 0
    if words[:1] == ["function"] and len(words) > 1:
        i = 3 if words[2:3] == ["()"] else 2
    elif words and FUNCTION_HEAD.match(words[0]):
        i = 1
    elif words[1:2] == ["()"]:
        i = 2
    past = sw.RESERVED | set(sw.ZSH_MODIFIERS) | {"(", "{"}
    while i < len(words) and (words[i] in past or SETS.match(words[i])):
        i += 1
    return i


def _note(words, at, table):
    """Record in table what this command's words set each variable to."""
    head = words[at] if at < len(words) else ""
    setting = words[:at] + (words[at + 1:] if head in DECLARERS else [])
    for word in setting:
        m = SETS.match(word)
        if m:
            got = None if m.group(2) else held(m.group(3))
            if got:
                table[m.group(1)] = got
            else:
                table.pop(m.group(1), None)
    if head in STORERS:
        for word in words[at + 1:]:
            if word == "in":
                break
            table.pop(word.split("?", 1)[0], None)


def shell_of(wrapper):
    """The shell a wrapper's inner commands run in, or None where they are not judged: eval is
    handed its words after zsh has expanded them once, so what it runs is not the text written."""
    head = wrapper.split()[0] if wrapper else ""
    return head if head in sw.SHELLS else None


def refusal(command, shell=None):
    """(the rule's name, the sentence) for the first command of the call a rule refuses, else None."""
    if SPLITS.search(command):
        return None
    # shells[d] is the shell running the commands d wrappers deep, and tables[d] what each variable
    # was last set to there; the Bash tool's own comes first.
    shells = [shell or os.path.basename(os.environ.get("SHELL", "")) or "zsh"]
    tables = [{}]
    for _, text, wrapper, _, depth in sw.every_command(command):
        del shells[depth + 1:]
        del tables[depth + 1:]
        here = shells[depth] if depth < len(shells) else None
        table = tables[depth] if depth < len(tables) else {}
        if here == "zsh":
            words, reads = reading(text)
            at = _command_at(words)
            for name, rule in RULES:
                said = rule(words, at, text, reads, table)
                if said:
                    return name, said
            _note(words, at, table)
        if wrapper and wrapper not in ("direct", "source"):
            shells.append(shell_of(wrapper))
            tables.append({})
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
