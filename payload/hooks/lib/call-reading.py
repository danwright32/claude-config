#!/usr/bin/env python3
"""call-reading.py: one reading of a whole Bash call, and one table of what each program does with
each word of it (claude-config#5081, phase 1).

The payload write gate reads a call several times over, each reading a search of the raw text, and
the rows of its TEXT_KINDS each recognize one whole shape of call. This reads the call once: its
commands, their words and quotes, their redirections, and which command each heredoc is handed
to. One table (TABLE) then says, for each program it knows, which of its words are read, which
are written, which are only text and which are code. Text is whatever no program writes, runs or
is handed as a command.

The gate does not yet take its verdict from pieces() or verdict(): tools/payload-gate-replay.sh
--reading asks them what they would answer beside the gate. payload-write-gate.sh does load this
file, for find_words and added_writes: the writes a call's words do not show
(claude-config#5331), each handed to the gate as a word to judge beside what it reads itself, so
they can only add a refusal. It loads it only for a call that may hold one, since reading this
source costs each call that does, and only where WRITES_READING below is the number the gate
asks for. The suite test-payload-write-gate-call-reading.sh pins both.

  call-reading.py read     stdin: a command. Prints the reading as JSON.
  call-reading.py pieces   stdin: a command. Prints {"class", "why", "calls"} as JSON.

What callers can rely on:
- pieces() turns a call into the calls the gate is asked instead. A command the table proves
  only reads or only prints is left out. A write the reading finds is asked as a plain write of
  the same word, as typed, in the folder the shell runs it in. A command the table does not know,
  and an inline Python script, are kept as typed, so today's reading judges them.
- A command at the top of the call that sets a name (N=..., export, read, printf -v, set --) is
  carried into every call asked, as typed. A word naming a variable the call sets is read with
  the value written out where the call sets it once, at the top, to a value with nothing for the
  shell to work out, and the calls are then asked a second time with every word as typed. Only
  the plain forms $N and ${N} are written out, never one zsh or bash would change ($N:h, $N[1],
  ${N:-x}). A name set any other way (${N:=x}, a for loop, read, after eval or source) has no
  value here. Anywhere else a write through such a name is kept as typed.
- class "unread": a form this reading does not know. The caller keeps today's verdict for the
  whole call. Never a pass.
- class "partial": some command was kept as typed because the table does not know it.
- class "whole": every command was read, an inline Python script aside.
- verdict() refuses when the gate refuses any of those calls, and passes only when it passes all.
- find_words() and added_writes() name writes only, never a pass: a call or a find they cannot
  read adds nothing, or for a find the folders it searches, and the gate keeps what it had.
"""
import json
import re
import shlex
import sys


class Unread(Exception):
    """A form of the call this reading does not know. The whole call keeps today's verdict."""


class Unknown(Exception):
    """One command this reading does not know. That command is kept as typed."""


READ, WRITE, TEXT = "read", "write", "text"

# Names whose value changes what a later command is or where it writes. A call that sets one is
# unread, and a command one is set for is kept as typed.
DANGEROUS_NAMES = {"PATH", "CDPATH", "IFS", "HOME", "PWD", "OLDPWD", "ENV", "BASH_ENV", "ZDOTDIR",
                   "FPATH", "SHELLOPTS", "BASHOPTS", "GLOBIGNORE", "PS4", "PROMPT_COMMAND", "TMPDIR",
                   "PAGER", "MANPAGER", "LESSOPEN", "LESSCLOSE", "EDITOR", "VISUAL", "BROWSER",
                   "JQ_LIBRARY_PATH", "SHELL", "ZSH_VERSION", "BASH_VERSION"}
DANGEROUS_PREFIXES = ("GIT_", "PYTHON", "NODE_", "LD_", "DYLD_", "PERL", "RUBY", "GH_", "BASH_FUNC",
                      "CLAUDE", "SYNC_", "PAYLOAD_")
# A program named by its full path is the program of that name only in these folders.
SYSTEM_DIRS = {"/bin", "/usr/bin", "/usr/local/bin", "/opt/homebrew/bin", "/usr/sbin", "/sbin"}
ASSIGNMENT = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)\+?=")
REDIRECT = re.compile(r"(\d*)(<<<|<<-|<<|<>|<&|>>!|>>|>\||>!|>&|&>>|&>|<|>)")
WRITE_OPS = {">", ">>", ">|", ">!", ">>!", "&>", "&>>", "<>"}
UNKNOWN_SEPARATORS = (";;", ";&", ";|", "&|", "&!")
BREAKS = " \t\n;&|()<>"
END_WORDS = {"then", "elif", "else", "fi", "do", "done", "}", "esac"}
UNREAD_WORDS = {"case", "select", "function", "coproc", "repeat", "foreach"}


def danger(name):
    return name in DANGEROUS_NAMES or name.startswith(DANGEROUS_PREFIXES)


# ---------------------------------------------------------------------------------------------
# THE READING: commands, words, quotes, redirections and heredocs.

class Word:
    """One word as typed. literal is its value where the shell expands nothing in it, else None.
    subs are the command lists its substitutions run."""
    __slots__ = ("raw", "start", "end", "literal", "subs")

    def __init__(self, raw, start, end, literal, subs):
        self.raw, self.start, self.end, self.literal, self.subs = raw, start, end, literal, subs


class Heredoc:
    __slots__ = ("delim", "quoted", "strip", "opener", "body", "body_start", "body_end", "subs")

    def __init__(self, delim, quoted, strip, opener):
        self.delim, self.quoted, self.strip, self.opener = delim, quoted, strip, opener
        self.body, self.body_start, self.body_end, self.subs = "", -1, -1, []


class Redir:
    __slots__ = ("fd", "op", "target", "heredoc", "start", "end")

    def __init__(self, fd, op, target, heredoc, start, end):
        self.fd, self.op, self.target, self.heredoc, self.start, self.end = fd, op, target, heredoc, start, end


class Node:
    """kind: simple, subshell, group, if, while, for, cond, pipeline, andor, list."""
    def __init__(self, kind, src, start, **parts):
        self.kind, self.src, self.start, self.end = kind, src, start, start
        self.assigns, self.words, self.redirs, self.lists, self.items, self.ops = [], [], [], [], [], []
        self.__dict__.update(parts)


class Parser:
    def __init__(self, s):
        self.s, self.i, self.n = s, 0, len(s)
        self.pending = []
        self.heredocs = []

    # -- characters between tokens
    def blanks(self, newlines=False):
        s = self.s
        while self.i < self.n:
            c = s[self.i]
            if c in " \t":
                self.i += 1
            elif c == "\\" and self.i + 1 < self.n and s[self.i + 1] == "\n":
                self.i += 2
            elif c == "#":
                while self.i < self.n and s[self.i] != "\n":
                    self.i += 1
            elif c == "\n" and newlines:
                self.i += 1
                self.bodies()
            else:
                break

    def bodies(self):
        """The heredoc bodies opened on the line that just ended, read in order."""
        s = self.s
        while self.pending:
            h = self.pending.pop(0)
            h.body_start = pos = self.i
            while True:
                if pos > self.n:
                    raise Unread("a heredoc whose end line never comes")
                nl = s.find("\n", pos)
                line = s[pos:] if nl < 0 else s[pos:nl]
                if (line.lstrip("\t") if h.strip else line) == h.delim:
                    h.body = s[h.body_start:pos]
                    h.body_end = pos + len(line)
                    self.i = self.n if nl < 0 else nl + 1
                    break
                if nl < 0:
                    raise Unread("a heredoc whose end line never comes")
                pos = nl + 1
            if not h.quoted:
                h.subs = expansions_of(h.body)

    def word_here(self):
        """The plain text of the word at i, when it is one a reserved word could be, else None."""
        m = re.match(r"[A-Za-z_{}\[\]!(]+", self.s[self.i:])
        if not m:
            return None
        end = self.i + m.end()
        if end < self.n and self.s[end] not in BREAKS:
            return None
        return m.group(0)

    # -- words
    def word(self):
        s, start = self.s, self.i
        lit, plain, subs = [], True, []
        i = start
        if i < self.n and s[i] in "<>" and i + 1 < self.n and s[i + 1] == "(":
            self.i = i + 2
            subs.append(self.sub_list())
            i = self.i
            plain = False
        while i < self.n:
            c = s[i]
            if c in BREAKS:
                if c == "(":
                    raise Unread("a ( inside a word (a zsh glob qualifier, an array or a function)")
                break
            if c == "\\":
                if i + 1 >= self.n:
                    raise Unread("a backslash that ends the call")
                if s[i + 1] != "\n":
                    lit.append(s[i + 1])
                i += 2
            elif c == "'":
                j = s.find("'", i + 1)
                if j < 0:
                    raise Unread("a single quote that never closes")
                lit.append(s[i + 1:j])
                i = j + 1
            elif c == '"':
                i, ok = self.double(i + 1, lit, subs)
                plain = plain and ok
            elif c == "$":
                i, text = self.dollar(i, subs)
                if text is None:
                    plain = False
                else:
                    lit.append(text)
            elif c == "`":
                i = self.backquote(i, subs)
                plain = False
            elif c in "*?[":
                lit.append(c)
                plain = False
                i += 1
            elif c in "{}":
                lit.append(c)
                if c == "{" and "}" in s[i:i + 200]:
                    plain = False
                i += 1
            elif c == "~" and i == start:
                lit.append(c)
                plain = False
                i += 1
            elif c == "=" and i == start and i + 1 < self.n and re.match(r"[A-Za-z_]", s[i + 1]):
                lit.append(c)
                plain = False
                i += 1
            else:
                lit.append(c)
                i += 1
        self.i = i
        if i == start:
            return None
        return Word(s[start:i], start, i, "".join(lit) if plain else None, subs)

    def double(self, i, lit, subs):
        s, plain = self.s, True
        while True:
            if i >= self.n:
                raise Unread("a double quote that never closes")
            c = s[i]
            if c == '"':
                return i + 1, plain
            if c == "\\" and i + 1 < self.n and s[i + 1] in '$`"\\\n':
                if s[i + 1] != "\n":
                    lit.append(s[i + 1])
                i += 2
            elif c == "$":
                i, text = self.dollar(i, subs)
                if text is None:
                    plain = False
                else:
                    lit.append(text)
            elif c == "`":
                i = self.backquote(i, subs)
                plain = False
            else:
                lit.append(c)
                i += 1

    def dollar(self, i, subs):
        """(where the expansion ends, its literal text or None when the shell works it out)."""
        s = self.s
        nxt = s[i + 1] if i + 1 < self.n else ""
        if nxt == "(" and s[i + 2:i + 3] == "(":
            j = closing(s, i + 3, "(", ")", 2)
            if re.search(r"\$\((?!\()|`", s[i + 3:j]):
                raise Unread("a command substitution inside arithmetic")
            return j, None
        if nxt == "(":
            self.i = i + 2
            subs.append(self.sub_list())
            return self.i, None
        if nxt == "{":
            j = closing(s, i + 2, "{", "}", 1)
            if "$(" in s[i:j] or "`" in s[i:j]:
                raise Unread("a command substitution inside a parameter expansion")
            return j, None
        if nxt == "'":
            j, k, out = i + 2, i + 2, []
            while j < self.n and s[j] != "'":
                j += 2 if s[j] == "\\" else 1
            if j >= self.n:
                raise Unread("a $' quote that never closes")
            return j + 1, ansi(s[k:j])
        if nxt == '"':
            lit = []
            j, ok = self.double(i + 2, lit, subs)
            return j, "".join(lit) if ok else None
        m = re.match(r"[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!-]", s[i + 1:])
        if m:
            return i + 1 + m.end(), None
        return i + 1, "$"

    def backquote(self, i, subs):
        s, j, inner = self.s, i + 1, []
        while j < self.n and s[j] != "`":
            if s[j] == "\\" and j + 1 < self.n and s[j + 1] in "$`\\":
                inner.append(s[j + 1])
                j += 2
            else:
                inner.append(s[j])
                j += 1
        if j >= self.n:
            raise Unread("a backquote that never closes")
        p = Parser("".join(inner))
        node = p.whole()
        if p.heredocs:
            raise Unread("a heredoc inside backquotes")
        subs.append(node)
        return j + 1

    def sub_list(self):
        """The commands of a substitution, from i to its closing parenthesis."""
        node = self.list_of(ends=(")",))
        if self.i >= self.n or self.s[self.i] != ")":
            raise Unread("a substitution that never closes")
        if self.pending:
            raise Unread("a heredoc opened inside a substitution and read after it")
        self.i += 1
        return node

    # -- redirections
    def redirection(self):
        s, start = self.s, self.i
        if s[start] in "<>" and s[start + 1:start + 2] == "(":
            return None
        if s[start] == "{" and re.match(r"\{[A-Za-z_][A-Za-z0-9_]*\}[<>]", s[start:]):
            raise Unread("a redirection to a named descriptor")
        m = REDIRECT.match(s, start)
        if not m or (m.group(1) == "" and s[start] not in "<>&"):
            return None
        if s[start] == "&" and not m.group(2).startswith("&"):
            return None
        fd, op = m.group(1), m.group(2)
        self.i = m.end()
        self.blanks()
        if op in ("<<", "<<-"):
            w = self.word()
            if w is None:
                raise Unread("a heredoc with no end word")
            quoted = any(q in w.raw for q in "'\"\\")
            delim = unquoted(w.raw)
            if delim is None:
                raise Unread("a heredoc end word only the shell can work out")
            h = Heredoc(delim, quoted, op == "<<-", start)
            self.pending.append(h)
            self.heredocs.append(h)
            return Redir(fd, op, w, h, start, self.i)
        if op in ("<&", ">&") and re.match(r"(\d+|-)(?=[\s;&|()<>]|$)", s[self.i:]):
            m2 = re.match(r"\d+|-", s[self.i:])
            self.i += m2.end()
            return Redir(fd, op, None, None, start, self.i)
        w = self.word()
        if w is None:
            raise Unread("a redirection with no word after it")
        return Redir(fd, op, w, None, start, self.i)

    def redirections(self, node):
        while True:
            self.blanks()
            if self.i >= self.n:
                return
            r = self.redirection() if self.s[self.i] in "<>&0123456789{" else None
            if r is None:
                return
            node.redirs.append(r)
            node.end = self.i

    # -- grammar
    def whole(self):
        node = self.list_of(ends=())
        self.blanks(newlines=True)
        if self.i < self.n:
            raise Unread("text this reading could not place: %r" % self.s[self.i:self.i + 20])
        if self.pending:
            raise Unread("a heredoc whose body never comes")
        return node

    def at_end(self, ends):
        if self.i >= self.n:
            return True
        if self.s[self.i] == ")":
            if ")" in ends:
                return True
            raise Unread("a ) with nothing open")
        w = self.word_here()
        if w in END_WORDS:
            if w in ends:
                return True
            raise Unread("a reserved word out of place: " + w)
        return False

    def list_of(self, ends):
        node = Node("list", self.s, self.i)
        while True:
            self.blanks(newlines=True)
            if self.at_end(ends):
                break
            andor = self.andor()
            self.blanks()
            sep = None
            for u in UNKNOWN_SEPARATORS:
                if self.s.startswith(u, self.i):
                    raise Unread("a separator this reading does not know: " + u)
            if self.i < self.n and self.s[self.i] in ";&\n":
                sep = self.s[self.i]
                self.i += 1
                if sep == "\n":
                    self.bodies()
            node.items.append((andor, sep))
            node.end = andor.end
            if sep is None:
                self.blanks(newlines=True)
                if not self.at_end(ends):
                    raise Unread("two commands with no separator between them")
                break
        return node

    def andor(self):
        node = Node("andor", self.s, self.i)
        node.items.append(self.pipeline())
        while True:
            self.blanks()
            if self.s.startswith("&&", self.i) or self.s.startswith("||", self.i):
                node.ops.append(self.s[self.i:self.i + 2])
                self.i += 2
                self.blanks(newlines=True)
                node.items.append(self.pipeline())
            else:
                break
        node.start, node.end = node.items[0].start, node.items[-1].end
        return node

    def pipeline(self):
        self.blanks()
        node = Node("pipeline", self.s, self.i, bang=False)
        if self.word_here() == "!":
            node.bang = True
            self.i += 1
            self.blanks()
        node.items.append(self.command())
        while True:
            self.blanks()
            if self.s.startswith("||", self.i):
                break
            if self.s.startswith("|&", self.i) or (self.i < self.n and self.s[self.i] == "|"):
                self.i += 2 if self.s.startswith("|&", self.i) else 1
                self.blanks(newlines=True)
                node.items.append(self.command())
            else:
                break
        node.end = node.items[-1].end
        return node

    def expect(self, word):
        self.blanks(newlines=True)
        if self.word_here() != word:
            raise Unread("expected %s here" % word)
        self.i += len(word)

    def command(self):
        self.blanks()
        s, start = self.s, self.i
        if self.i >= self.n:
            raise Unread("a command missing after an operator")
        if s[self.i] == "(":
            if s.startswith("((", self.i):
                raise Unread("an arithmetic command")
            self.i += 1
            node = Node("subshell", s, start)
            node.lists.append(self.list_of(ends=(")",)))
            if self.i >= self.n or s[self.i] != ")":
                raise Unread("a subshell that never closes")
            self.i += 1
            node.end = self.i
            self.redirections(node)
            return node
        w = self.word_here()
        if w in ("time", "noglob", "nocorrect"):
            self.i += len(w)
            self.blanks()
            if w == "time" and s.startswith("-p", self.i):
                self.i += 2
            return self.command()
        if w == "{":
            self.i += 1
            node = Node("group", s, start)
            node.lists.append(self.list_of(ends=("}",)))
            self.expect("}")
            node.end = self.i
            self.redirections(node)
            return node
        if w == "if":
            self.i += 2
            node = Node("if", s, start)
            node.lists.append(self.list_of(ends=("then",)))
            self.expect("then")
            node.lists.append(self.list_of(ends=("elif", "else", "fi")))
            while True:
                self.blanks(newlines=True)
                k = self.word_here()
                if k == "elif":
                    self.i += 4
                    node.lists.append(self.list_of(ends=("then",)))
                    self.expect("then")
                    node.lists.append(self.list_of(ends=("elif", "else", "fi")))
                elif k == "else":
                    self.i += 4
                    node.lists.append(self.list_of(ends=("fi",)))
                elif k == "fi":
                    self.i += 2
                    break
                else:
                    raise Unread("an if that never ends")
            node.end = self.i
            self.redirections(node)
            return node
        if w in ("while", "until"):
            self.i += len(w)
            node = Node("while", s, start)
            node.lists.append(self.list_of(ends=("do",)))
            self.expect("do")
            node.lists.append(self.list_of(ends=("done",)))
            self.expect("done")
            node.end = self.i
            self.redirections(node)
            return node
        if w == "for":
            self.i += 3
            self.blanks()
            name = self.word()
            if name is None or name.literal is None or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name.literal):
                raise Unread("a for loop this reading does not know")
            node = Node("for", s, start, var=name.literal)
            self.blanks()
            if self.word_here() == "in":
                self.i += 2
                while True:
                    self.blanks()
                    if self.i >= self.n or s[self.i] in ";\n":
                        break
                    v = self.word()
                    if v is None:
                        raise Unread("a for loop this reading does not know")
                    node.words.append(v)
            self.blanks()
            if self.i < self.n and s[self.i] in ";\n":
                self.i += 1
                if s[self.i - 1] == "\n":
                    self.bodies()
            self.expect("do")
            node.lists.append(self.list_of(ends=("done",)))
            self.expect("done")
            node.end = self.i
            self.redirections(node)
            return node
        if w == "[[":
            self.i += 2
            node = Node("cond", s, start)
            while True:
                self.blanks()
                if self.i >= self.n:
                    raise Unread("a [[ that never closes")
                if s.startswith("]]", self.i) and (self.i + 2 >= self.n or s[self.i + 2] in BREAKS):
                    self.i += 2
                    break
                m = re.match(r"&&|\|\||[<>()!]", s[self.i:])
                if m:
                    self.i += m.end()
                    continue
                v = self.word()
                if v is None:
                    raise Unread("a [[ this reading does not know")
                node.words.append(v)
            node.end = self.i
            self.redirections(node)
            return node
        if w in UNREAD_WORDS or w in END_WORDS:
            raise Unread("a form this reading does not know: " + w)
        return self.simple()

    def simple(self):
        s = self.s
        node = Node("simple", s, self.i)
        while True:
            self.blanks()
            if self.i >= self.n or s[self.i] in ";|\n)":
                break
            if s[self.i] == "&" and not s.startswith("&>", self.i):
                break
            if s[self.i] == "(":
                raise Unread("a ( after a command name (a function definition)")
            r = self.redirection() if s[self.i] in "<>&0123456789{" else None
            if r is not None:
                node.redirs.append(r)
                node.end = self.i
                continue
            w = self.word()
            if w is None:
                raise Unread("text this reading could not place: %r" % s[self.i:self.i + 20])
            if not node.words and ASSIGNMENT.match(w.raw):
                node.assigns.append(w)
            else:
                node.words.append(w)
            node.end = self.i
            if len(node.words) == 1:
                k = self.i
                while k < self.n and s[k] in " \t":
                    k += 1
                if s.startswith("()", k) or s.startswith("( )", k):
                    raise Unread("a function definition")
        if not (node.words or node.assigns or node.redirs):
            raise Unread("an empty command")
        return node


def closing(s, i, open_, close, need):
    """Where the expansion that opened before i closes, past need closing characters."""
    depth = need
    while i < len(s):
        c = s[i]
        if c == "\\":
            i += 2
            continue
        if c == "'":
            j = s.find("'", i + 1)
            if j < 0:
                raise Unread("a single quote that never closes")
            i = j + 1
            continue
        if c == open_:
            depth += 1
        elif c == close:
            depth -= 1
            if (need == 1 and depth == 0) or (need == 2 and depth == 0):
                return i + 1
        i += 1
    raise Unread("an expansion that never closes")


def ansi(text):
    """The value of a $'...' body, or None where it holds an escape not decoded here (\\x2d,
    \\055, \\u, \\e, \\c and the rest): bash and zsh compute those, so the word is not plain."""
    out, i = [], 0
    simple = {"n": "\n", "t": "\t", "\\": "\\", "'": "'", '"': '"', "a": "\a", "r": "\r"}
    while i < len(text):
        if text[i] == "\\" and i + 1 < len(text):
            if text[i + 1] not in simple:
                return None
            out.append(simple[text[i + 1]])
            i += 2
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


# How a word is split, as shlex.split reads it. A caller that has lib/shell-words.py loaded puts its
# shlex_split here, which reads a long word in linear time where shlex.split takes time growing
# with the square of its length (claude-config#5301).
SHLEX_SPLIT = [shlex.split]


def unquoted(raw):
    if "$" in raw or "`" in raw:
        return None
    try:
        parts = SHLEX_SPLIT[0](raw)
    except ValueError:
        return None
    return parts[0] if len(parts) == 1 else None


def expansions_of(body):
    """The command lists an unquoted heredoc body runs: its substitutions."""
    subs, i, n = [], 0, len(body)
    while i < n:
        c = body[i]
        if c == "\\":
            i += 2
            continue
        if c == "`" or (c == "$" and body[i + 1:i + 2] in ("(", "{")):
            p = Parser(body)
            if c == "`":
                p.i = p.backquote(i, subs)
            else:
                p.i, _ = p.dollar(i, subs)
            if p.heredocs:
                raise Unread("a heredoc inside a substitution of a heredoc body")
            i = p.i
            continue
        i += 1
    return subs


def read_call(text):
    """The parsed call, or Unread."""
    p = Parser(text)
    node = p.whole()
    node.heredocs = p.heredocs
    return node


# ---------------------------------------------------------------------------------------------
# THE TABLE: what each program does with each word.

class Roles:
    def __init__(self, roles=(), code=False, extra=()):
        self.roles, self.code, self.extra = list(roles), code, list(extra)


def attached(word, prefix):
    if word.raw.startswith(prefix):
        return word.raw[len(prefix):]
    raise Unknown("an option written with quotes this reading does not take apart")


def options(args, flags="", valued=None, longs=(), long_valued=None, numeric=False, writes=False):
    """(positional words, [(raw, role)] of option values, option names used). An option the
    program's entry does not list makes the command unknown."""
    valued, long_valued = valued or {}, long_valued or {}
    pos, roles, used, ended, i = [], [], set(), False, 0
    while i < len(args):
        w = args[i]
        lit = w.literal
        if ended:
            pos.append(w)
            i += 1
            continue
        if lit is None:
            if writes:
                raise Unknown("a word only the shell can work out, where an option that writes may stand")
            pos.append(w)
            i += 1
            continue
        if lit == "--":
            ended = True
            i += 1
            continue
        if not lit.startswith("-") or lit == "-":
            pos.append(w)
            i += 1
            continue
        if numeric and re.fullmatch(r"-\d+", lit):
            roles.append((w.raw, TEXT))
            i += 1
            continue
        if lit.startswith("--"):
            name, eq, _ = lit.partition("=")
            if name in long_valued:
                used.add(name)
                if eq:
                    roles.append((attached(w, name + "="), long_valued[name]))
                else:
                    if i + 1 >= len(args):
                        raise Unknown("an option missing its value: " + name)
                    roles.append((args[i + 1].raw, long_valued[name]))
                    i += 1
            elif name in longs:
                used.add(name)
            else:
                raise Unknown("an option this reading does not know: " + name)
            i += 1
            continue
        j = 1
        while j < len(lit):
            ch = lit[j]
            if ch in valued:
                used.add(ch)
                if j + 1 < len(lit):
                    roles.append((attached(w, lit[:j + 1]), valued[ch]))
                else:
                    if i + 1 >= len(args):
                        raise Unknown("an option missing its value: -" + ch)
                    roles.append((args[i + 1].raw, valued[ch]))
                    i += 1
                break
            if ch in flags:
                used.add(ch)
                j += 1
                continue
            raise Unknown("an option this reading does not know: -" + ch)
        i += 1
    return pos, roles, used


def reader(flags="", valued=None, longs=(), long_valued=None, numeric=False, positional=READ, writes=False):
    def spec(args):
        pos, roles, _ = options(args, flags, valued, longs, long_valued, numeric, writes)
        return Roles(roles + [(w.raw, positional) for w in pos])
    return spec


def writer(flags="", valued=None, longs=(), long_valued=None):
    return reader(flags, valued, longs, long_valued, positional=WRITE, writes=True)


def text_only(args):
    return Roles([(w.raw, TEXT) for w in args])


GREP_LONGS = ("--color", "--colour", "--line-number", "--count", "--files-with-matches", "--recursive",
              "--ignore-case", "--invert-match", "--word-regexp", "--quiet", "--silent", "--no-messages",
              "--only-matching", "--extended-regexp", "--fixed-strings", "--perl-regexp", "--with-filename",
              "--no-filename", "--null", "--text", "--binary", "--line-buffered", "--files-without-match")
# An option whose value is optional (--color[=WHEN]) is listed only as a name: its value can only
# be attached with =, so the next word is never taken for it.
GREP_LONG_VALUED = {"--include": TEXT, "--exclude": TEXT, "--exclude-dir": TEXT, "--regexp": TEXT, "--file": READ, "--max-count": TEXT, "--context": TEXT,
                    "--after-context": TEXT, "--before-context": TEXT, "--label": TEXT, "--binary-files": TEXT}


def grep(args):
    pos, roles, used = options(args, "EFGPiyvwxclLoqsbHhnrRUzZaIJS", {"e": TEXT, "f": READ, "m": TEXT, "A": TEXT,
                               "B": TEXT, "C": TEXT, "d": TEXT, "D": TEXT}, GREP_LONGS, GREP_LONG_VALUED, numeric=True)
    if not ({"e", "f", "--regexp", "--file"} & used) and pos:
        roles.append((pos[0].raw, TEXT))
        pos = pos[1:]
    return Roles(roles + [(w.raw, READ) for w in pos])


RG_FLAGS = "inwvcloFSsuxHN.L"
RG_VALUED = {"e": TEXT, "f": READ, "g": TEXT, "t": TEXT, "T": TEXT, "m": TEXT, "A": TEXT, "B": TEXT, "C": TEXT, "M": TEXT}
RG_LONGS = ("--hidden", "--files", "--count", "--no-ignore", "--fixed-strings", "--line-number",
            "--files-with-matches", "--ignore-case", "--no-heading", "--json", "--multiline")
RG_LONG_VALUED = {"--glob": TEXT, "--type": TEXT, "--max-count": TEXT, "--context": TEXT,
                  "--max-columns": TEXT, "--regexp": TEXT}


def rg(args):
    pos, roles, used = options(args, RG_FLAGS, RG_VALUED, RG_LONGS, RG_LONG_VALUED, numeric=True)
    if not ({"e", "f", "--regexp"} & used) and pos and "--files" not in used:
        roles.append((pos[0].raw, TEXT))
        pos = pos[1:]
    return Roles(roles + [(w.raw, READ) for w in pos])


def sed_regex_end(script, i, delim):
    while i < len(script):
        c = script[i]
        if c == "\\":
            i += 2
            continue
        if c == "[" and delim != "[":
            j = i + 1
            if j < len(script) and script[j] == "^":
                j += 1
            if j < len(script) and script[j] == "]":
                j += 1
            k = script.find("]", j)
            if k < 0:
                raise Unknown("a sed bracket that never closes")
            i = k + 1
            continue
        if c == delim:
            return i + 1
        if c == "\n":
            break
        i += 1
    raise Unknown("a sed expression that never closes")


def sed_address(script, i):
    def one(i):
        if i < len(script) and script[i].isdigit():
            while i < len(script) and (script[i].isdigit() or script[i] == "~"):
                i += 1
        elif i < len(script) and script[i] == "$":
            i += 1
        elif i < len(script) and script[i] == "/":
            i = sed_regex_end(script, i + 1, "/")
            while i < len(script) and script[i] in "IM":
                i += 1
        elif i < len(script) and script[i] == "\\" and i + 1 < len(script):
            i = sed_regex_end(script, i + 2, script[i + 1])
        return i
    i = one(i)
    if i < len(script) and script[i] == ",":
        i += 1
        if i < len(script) and script[i] in "+~":
            i += 1
            while i < len(script) and script[i].isdigit():
                i += 1
        else:
            i = one(i)
    return i


def sed_reads_only(script):
    """Whether a sed script only edits the text it prints: no w, W, r, R or e command, and no s
    with a w or e flag. Anything it cannot take apart is not."""
    i, n = 0, len(script)
    while i < n:
        c = script[i]
        if c in " \t\n;":
            i += 1
            continue
        i = sed_address(script, i)
        while i < n and script[i] in " \t":
            i += 1
        if i < n and script[i] == "!":
            i += 1
            while i < n and script[i] in " \t":
                i += 1
        if i >= n:
            raise Unknown("a sed address with no command")
        c = script[i]
        if c in "{}pP=lqQdDnNgGhHxzF":
            i += 1
            while i < n and script[i].isdigit():
                i += 1
        elif c in "btT:":
            while i < n and script[i] not in ";\n":
                i += 1
        elif c in "aic":
            while i < n and script[i] != "\n":
                i += 2 if script[i] == "\\" else 1
        elif c in "sy":
            if i + 1 >= n or script[i + 1] in "\\\n":
                raise Unknown("a sed expression this reading does not take apart")
            d = script[i + 1]
            i = sed_regex_end(script, i + 2, d)
            i = sed_regex_end(script, i, d)
            if c == "s":
                while i < n and script[i] in "gpiImM0123456789":
                    i += 1
                if i < n and script[i] not in " \t\n;}":
                    raise Unknown("a sed s command whose flags may write or run: " + script[i])
        else:
            raise Unknown("a sed command that may read a file, write one or run one: " + c)
    return True


def sed(args):
    roles, scripts, files, in_place, i = [], [], [], False, 0
    ended = False
    while i < len(args):
        w, lit = args[i], args[i].literal
        if lit is None:
            # GNU sed reads an option after a file too, so such a word can be -i wherever it stands.
            if not ended:
                raise Unknown("a word only the shell can work out, where sed's -i may stand")
            files.append(w)
        elif ended or not lit.startswith("-") or lit == "-":
            files.append(w)
        elif lit == "--":
            ended = True
        elif lit in ("-i", "-I"):
            nxt = args[i + 1].literal if i + 1 < len(args) else None
            if nxt is not None and (nxt == "" or nxt.startswith(".")):
                i += 1
            else:
                raise Unknown("sed -i with no suffix word, which sed on macOS and GNU sed read apart")
            in_place = True
        elif re.fullmatch(r"-[iI].+", lit) or lit.startswith("--in-place"):
            in_place = True
        elif lit in ("-e", "--expression"):
            if i + 1 >= len(args) or args[i + 1].literal is None:
                raise Unknown("a sed script only the shell can work out")
            scripts.append(args[i + 1])
            i += 1
        elif lit.startswith("--expression="):
            scripts.append(Word(attached(w, "--expression="), 0, 0, lit[len("--expression="):], []))
        elif lit in ("-l", "--line-length"):
            i += 1
        elif lit.startswith("--line-length=") or lit in ("--quiet", "--silent", "--debug", "--posix",
                                                          "--null-data", "--separate", "--regexp-extended",
                                                          "--unbuffered", "--sandbox"):
            pass
        elif re.fullmatch(r"-[nErsuz]+", lit):
            pass
        else:
            raise Unknown("a sed option this reading does not know: " + lit)
        i += 1
    if not scripts:
        if not files:
            raise Unknown("sed with no script")
        scripts, files = [files[0]], files[1:]
    for w in scripts:
        if w.literal is None:
            raise Unknown("a sed script only the shell can work out")
        sed_reads_only(w.literal)
    return Roles([(w.raw, TEXT) for w in scripts] + [(w.raw, WRITE if in_place else READ) for w in files])


FIND_ONE = {"-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename", "-regex", "-iregex", "-type",
            "-maxdepth", "-mindepth", "-mtime", "-mmin", "-atime", "-amin", "-ctime", "-cmin", "-size", "-perm",
            "-user", "-group", "-uid", "-gid", "-links", "-inum", "-newer", "-samefile", "-xtype", "-lname",
            "-ilname", "-regextype"}
FIND_NONE = {"-print", "-print0", "-prune", "-empty", "-o", "-or", "-a", "-and", "-not", "!", "(", ")", "-depth",
             "-follow", "-xdev", "-mount", "-ls", "-true", "-false", "-quit", "-readable", "-writable",
             "-executable", "-nouser", "-nogroup", "-d", "-x", "-s", "-E", "-X"}


def find(args):
    roles, i = [], 0
    while i < len(args) and args[i].literal in ("-L", "-H", "-P", "-E", "-X", "-s", "-x", "-d"):
        i += 1
    while i < len(args) and not (args[i].literal or "x").startswith(("-", "(", "!", ")")):
        roles.append((args[i].raw, READ))
        i += 1
    while i < len(args):
        lit = args[i].literal
        if lit is None:
            raise Unknown("a find expression only the shell can work out")
        if lit in FIND_ONE:
            if i + 1 >= len(args):
                raise Unknown("a find test missing its value")
            roles.append((args[i + 1].raw, TEXT))
            i += 2
        elif lit in FIND_NONE:
            i += 1
        else:
            raise Unknown("a find action that may write or run: " + lit)
    return Roles(roles)


GIT_READS = {"status", "diff", "log", "show", "rev-parse", "rev-list", "ls-files", "ls-tree", "cat-file", "grep",
             "blame", "annotate", "describe", "merge-base", "shortlog", "for-each-ref", "show-ref", "name-rev",
             "check-ignore", "check-attr", "diff-tree", "diff-index", "diff-files", "whatchanged", "cherry",
             "range-diff", "count-objects", "var", "help", "version", "ls-remote", "show-branch"}
GIT_DENIED = ("--output", "--ext-diff", "--textconv", "--open-files-in-pager", "-O", "--exec", "--upload-pack",
              "--receive-pack")
# Options that are whole names of their own while also the start of one above.
GIT_EXACT = {"--text"}


def git(args):
    i = 0
    while i < len(args):
        lit = args[i].literal
        if lit is None:
            raise Unknown("a git word only the shell can work out before its subcommand")
        if lit in ("-C",):
            i += 2
        elif lit in ("--no-pager", "-P", "--no-optional-locks", "--literal-pathspecs", "--no-replace-objects",
                     "--bare") or lit.startswith(("--git-dir=", "--work-tree=")):
            i += 1
        elif lit.startswith("-"):
            raise Unknown("a git option this reading does not know: " + lit)
        else:
            break
    if i >= len(args):
        return Roles([(w.raw, TEXT) for w in args])
    sub, rest = args[i].literal, args[i + 1:]
    lits = [w.literal for w in rest]
    paths = lits.index("--") if "--" in lits else len(lits)
    if any(l is None for l in lits[:paths]):
        raise Unknown("a git word only the shell can work out, where an option that writes may stand")
    for l in lits[:paths]:
        name = l.partition("=")[0]
        # git takes a long option by any unique start of its name.
        if l.startswith(GIT_DENIED) or (len(name) >= 4 and name not in GIT_EXACT and
                                        any(d.startswith(name) for d in GIT_DENIED if d.startswith("--"))):
            raise Unknown("a git option that writes a file or runs a program")
    reads = sub in GIT_READS
    if sub == "config":
        reads = bool({"--get", "--get-all", "--get-regexp", "--list", "-l", "--show-origin", "--show-scope"} & set(lits))
    elif sub == "branch":
        reads = all(l is not None and l.startswith("-") and not l.startswith(("-d", "-D", "-m", "-M", "-c", "-C",
                    "--delete", "--move", "--copy", "--set-upstream", "-u", "--unset", "--edit"))
                    for l in lits) or "--list" in lits or "-l" in lits
    elif sub == "remote":
        reads = lits in ([], ["-v"]) or (lits[:1] == ["get-url"])
    elif sub == "worktree":
        reads = lits[:1] == ["list"]
    elif sub == "stash":
        reads = lits[:1] in (["list"], ["show"])
    elif sub == "tag":
        reads = "-l" in lits or "--list" in lits or not lits
    elif sub == "reflog":
        reads = lits[:1] in ([], ["show"])
    elif sub == "symbolic-ref":
        reads = len([l for l in lits if l is None or not l.startswith("-")]) <= 1
    if not reads:
        raise Unknown("a git subcommand that may write: %s" % sub)
    return Roles([(w.raw, TEXT) for w in args])


GH_READS = {"issue": {"view", "list", "comment", "create", "edit", "close", "reopen", "status"},
            "pr": {"view", "list", "diff", "checks", "comment", "create", "edit", "review", "status", "ready",
                   "close", "reopen"},
            "run": {"view", "list", "watch"}, "repo": {"view"}, "label": {"list"},
            "release": {"view", "list"}, "workflow": {"list", "view"}, "auth": {"status"}, "search": None,
            "api": None, "status": None}


def gh(args):
    lits = [w.literal for w in args]
    k = 0
    while k < len(lits) and lits[k] in ("-R", "--repo"):
        k += 2
    if k >= len(lits) or lits[k] not in GH_READS:
        raise Unknown("a gh command this reading does not know")
    group = lits[k]
    if GH_READS[group] is not None and (k + 1 >= len(lits) or lits[k + 1] not in GH_READS[group]):
        raise Unknown("a gh command this reading does not know")
    if any(l is not None and l.startswith(("--output", "-O")) for l in lits):
        raise Unknown("a gh option that writes a file")
    return Roles([(w.raw, TEXT) for w in args])


def dd(args):
    roles = []
    for w in args:
        lit = w.literal
        if lit is None:
            raise Unknown("a dd operand only the shell can work out")
        if lit.startswith("of="):
            roles.append((attached(w, "of="), WRITE))
        elif lit.startswith("if="):
            roles.append((attached(w, "if="), READ))
        elif re.fullmatch(r"(bs|ibs|obs|count|skip|seek|conv|status|iflag|oflag)=.*", lit):
            roles.append((w.raw, TEXT))
        else:
            raise Unknown("a dd operand this reading does not know")
    return Roles(roles)


def mode_then_writes(flags, long_valued=None):
    def spec(args):
        mode, rest = None, []
        for w in args:
            lit = w.literal
            if mode is None and lit is not None and re.fullmatch(r"[-+=][rwxXstugo,+=-]+", lit) and not re.fullmatch(r"-[" + flags + "]+", lit):
                mode = w
            else:
                rest.append(w)
        pos, roles, _ = options(rest, flags, None, (), long_valued, writes=True)
        if mode is None:
            if not pos:
                raise Unknown("a mode command with nothing to change")
            mode, pos = pos[0], pos[1:]
        return Roles(roles + [(mode.raw, TEXT)] + [(w.raw, WRITE) for w in pos])
    return spec


def basename_of(word):
    """The last part of a source path as a literal, or None where it cannot be read, or where the
    copy is of a folder's contents (a trailing slash, . or ..)."""
    lit = word.literal
    if lit is None:
        m = re.search(r"/([A-Za-z0-9._+@%-]+)$", word.raw)
        return m.group(1) if m and m.group(1) not in (".", "..") else None
    if lit.endswith("/") or lit in ("", ".", "..") or lit.endswith(("/.", "/..")):
        return None
    return lit.rsplit("/", 1)[-1]


def under(target_raw, name):
    sep = "" if target_raw.endswith("/") else "/"
    return target_raw + sep + shlex.quote(name)


def copier(flags, valued, move=False, link=False):
    """cp, mv, ln and install: the last word is where they write, and a source is written there
    under its own name. A recursive copy or a move writes a whole tree there, judged as writing
    the one place under it the gate protects too."""
    def spec(args):
        pos, roles, used = options(args, flags, valued, (), {"--target-directory": WRITE}, writes=True)
        if "d" in used and not move and not link:
            return Roles(roles + [(w.raw, WRITE) for w in pos])
        target = None
        if "t" in used or "--target-directory" in used:
            target = [r for r in roles if r[1] == WRITE][-1][0]
            sources = pos
        else:
            if not pos:
                raise Unknown("a copy with nothing to copy")
            if len(pos) == 1:
                if not link:
                    raise Unknown("a copy with one word")
                sources, target = pos, "."
            else:
                sources, target = pos[:-1], pos[-1].raw
        recursive = move or bool({"r", "R", "a"} & used)
        out = [r for r in roles if r[1] != WRITE] + [(target, WRITE)]
        extra = []
        for w in sources:
            out.append((w.raw, WRITE if (move or link) else READ))
            name = basename_of(w)
            if name is None:
                raise Unknown("a copy of a folder's contents, or of a name only the shell can work out")
            extra.append(under(target, name))
            if recursive or name.lower() == "payload":
                extra.append(under(target, name) + "/payload/")
        return Roles(out, extra=extra)
    return spec


def mktemp(args):
    pos, roles, used = options(args, "dqu", {"p": WRITE, "t": TEXT}, (), {"--tmpdir": WRITE, "--suffix": TEXT},
                               writes=True)
    return Roles(roles + [(w.raw, WRITE) for w in pos])


def jq(args):
    pos, roles, used, i = [], [], set(), 0
    rest = list(args)
    out = []
    while i < len(rest):
        w, lit = rest[i], rest[i].literal
        if lit in ("--arg", "--argjson"):
            out += [(rest[i + 1].raw if i + 1 < len(rest) else "", TEXT), (rest[i + 2].raw if i + 2 < len(rest) else "", TEXT)]
            i += 3
            continue
        if lit in ("--slurpfile", "--rawfile"):
            out += [(rest[i + 1].raw if i + 1 < len(rest) else "", TEXT), (rest[i + 2].raw if i + 2 < len(rest) else "", READ)]
            i += 3
            continue
        if lit in ("--args", "--jsonargs"):
            out += [(x.raw, TEXT) for x in rest[i + 1:]]
            break
        pos.append(w)
        i += 1
    p2, roles, used = options(pos, "rcnesSjaCMR", {"f": READ, "L": TEXT}, ("--raw-output", "--compact-output",
                              "--null-input", "--slurp", "--sort-keys", "--exit-status", "--tab", "--join-output",
                              "--ascii-output", "--color-output", "--monochrome-output", "--raw-input"),
                              {"--indent": TEXT, "--from-file": READ})
    if not ({"f", "--from-file"} & used) and p2:
        out.append((p2[0].raw, TEXT))
        p2 = p2[1:]
    return Roles(out + roles + [(w.raw, READ) for w in p2])


def shell(args):
    """bash, sh, zsh and dash: only -n, which parses a file and runs none of it, is known."""
    pos, roles, used = options(args, "neuxv", {"o": TEXT})
    if "n" not in used:
        raise Unknown("a shell that runs a file, a string or its input")
    return Roles(roles + [(w.raw, READ) for w in pos])


def python(args):
    """An inline script is code: kept as typed, for today's reading of Python. A script file, a
    module or anything else is unknown."""
    i = 0
    while i < len(args):
        lit = args[i].literal
        if lit is None:
            raise Unknown("a python word only the shell can work out")
        if lit in ("-V", "--version"):
            return Roles([(w.raw, TEXT) for w in args])
        if lit in ("-X", "-W"):
            i += 2
            continue
        if lit == "-c":
            return Roles(code=True)
        if lit == "-":
            return Roles(code=True)
        if re.fullmatch(r"-[IBuEsSOqbP]+", lit):
            i += 1
            continue
        if lit.startswith("-"):
            raise Unknown("a python option this reading does not know: " + lit)
        raise Unknown("python running a file")
    return Roles(code=True)


def uniq(args):
    pos, roles, _ = options(args, "cdiuDz", {"f": TEXT, "s": TEXT, "w": TEXT}, writes=True)
    out = [(w.raw, READ) for w in pos[:1]] + [(w.raw, WRITE) for w in pos[1:]]
    return Roles(roles + out)


def xxd(args):
    pos, roles, _ = options(args, "abCEeiprsuv", {"c": TEXT, "g": TEXT, "l": TEXT, "s": TEXT, "o": TEXT}, writes=True)
    return Roles(roles + [(w.raw, READ) for w in pos[:1]] + [(w.raw, WRITE) for w in pos[1:]])


def date(args):
    pos, roles, _ = options(args, "ujnR", {"r": READ, "d": TEXT, "f": TEXT, "v": TEXT})
    return Roles(roles + [(w.raw, TEXT) for w in pos])


def printf(args):
    pos, roles, _ = options(args, "", {"v": TEXT})
    return Roles(roles + [(w.raw, TEXT) for w in pos])


def command_v(args):
    if args and args[0].literal in ("-v", "-V"):
        return text_only(args)
    raise Unknown("command running another command")


def assigner(args):
    for w in args:
        m = ASSIGNMENT.match(w.raw)
        if m and danger(m.group(1)):
            raise Unread("sets %s, which changes what later commands do" % m.group(1))
    return text_only(args)


def plain(*words):
    return {w: text_only for w in words}


LS_FLAGS = "@1AaBbCcdeFfGgHhikLlmnOoPpqRrSsTtUuvWwxy%,"
TABLE = {
    "cat": reader("benstuvAETl", longs=("--number", "--show-all", "--squeeze-blank")),
    "head": reader("qv", {"n": TEXT, "c": TEXT}, numeric=True),
    "tail": reader("qvfFr", {"n": TEXT, "c": TEXT, "b": TEXT}, numeric=True),
    "wc": reader("lcmwL"),
    "cut": reader("sn", {"b": TEXT, "c": TEXT, "f": TEXT, "d": TEXT}, ("--complement",), {"--output-delimiter": TEXT}),
    "grep": grep, "egrep": grep, "fgrep": grep, "rg": rg,
    "sed": sed,
    "sort": reader("bdfghiMnRrsuVczm", {"k": TEXT, "t": TEXT, "o": WRITE, "S": TEXT, "T": WRITE}, (),
                   {"--output": WRITE, "--key": TEXT, "--field-separator": TEXT}, writes=True),
    "tr": reader("cdsCu", positional=TEXT),
    # --unified and --color take their value only after =, so they are names alone here.
    "diff": reader("uqrNwbBiyacepstTEdHlPnv", {"U": TEXT, "C": TEXT, "x": TEXT, "X": READ, "I": TEXT, "S": TEXT,
                   "W": TEXT, "L": TEXT}, ("--brief", "--recursive", "--new-file", "--ignore-all-space", "--unified",
                   "--side-by-side", "--suppress-common-lines", "--text", "--strip-trailing-cr", "--report-identical-files",
                   "--color"),
                   {"--label": TEXT, "--exclude": TEXT, "--ignore-matching-lines": TEXT}),
    "cmp": reader("lsbv", {"i": TEXT, "n": TEXT}),
    "comm": reader("123i"), "paste": reader("s", {"d": TEXT}), "rev": reader(""), "column": reader("tx", {"s": TEXT, "c": TEXT}),
    "nl": reader("", {"b": TEXT, "s": TEXT, "v": TEXT, "w": TEXT, "n": TEXT, "i": TEXT}),
    "fold": reader("bs", {"w": TEXT}), "expand": reader("", {"t": TEXT}),
    "od": reader("bcdDfFhHiIlLoOsvxX", {"A": TEXT, "j": TEXT, "N": TEXT, "t": TEXT}),
    "hexdump": reader("bcCdovx", {"e": TEXT, "n": TEXT, "s": TEXT}),
    "strings": reader("a", {"n": TEXT}),
    "cksum": reader(""), "md5": reader("qrpt", {"s": TEXT}), "md5sum": reader("bctw"), "sha1sum": reader("bctw"),
    "sha256sum": reader("bctw"), "shasum": reader("bctwp0", {"a": TEXT}),
    "ls": reader(LS_FLAGS, longs=("--color", "--all", "--almost-all", "--long")),
    "stat": reader("LlnqrsxF", {"f": TEXT, "t": TEXT, "c": TEXT}, (), {"--format": TEXT, "--printf": TEXT}),
    "file": reader("bhiLNzI", {"m": READ, "f": READ}),
    "du": reader("achksxHLPgm", {"d": TEXT, "B": TEXT}),
    "realpath": reader("eLmPqsz", positional=READ), "readlink": reader("fnemqsvz"),
    "basename": reader("as", {"s": TEXT}, positional=TEXT), "dirname": reader("z", positional=TEXT),
    "find": find, "jq": jq, "git": git, "gh": gh,
    "date": date, "printf": printf, "command": command_v,
    "export": assigner, "local": assigner, "declare": assigner, "typeset": assigner, "readonly": assigner,
    "set": text_only,
    "mkdir": writer("pv", {"m": TEXT}),
    "touch": writer("acmhf", {"t": TEXT, "d": TEXT, "r": READ, "A": TEXT}),
    "rm": writer("rfRidvPWx"), "rmdir": writer("pv"), "unlink": writer(""),
    "tee": writer("aip"),
    "truncate": writer("co", {"s": TEXT, "r": READ}),
    "cp": copier("rRfpaPLHnivXcxlsuT", {"t": WRITE, "S": TEXT}),
    "mv": copier("fnivvhT", {"t": WRITE}, move=True),
    "ln": copier("sfnhviFLPrT", {"t": WRITE}, link=True),
    "install": copier("cCdpsvbSM", {"m": TEXT, "o": TEXT, "g": TEXT, "f": TEXT, "B": TEXT, "t": WRITE}),
    "chmod": mode_then_writes("RfvhHLP", {"--reference": READ}),
    "chown": mode_then_writes("RfvhHLPn"), "chgrp": mode_then_writes("RfvhHLPn"),
    "dd": dd, "mktemp": mktemp, "uniq": uniq, "xxd": xxd,
    "base64": reader("dDh", {"i": READ, "o": WRITE, "b": TEXT, "w": TEXT}, writes=True),
    "bash": shell, "sh": shell, "zsh": shell, "dash": shell,
    "python3": python, "python": python,
}
TABLE.update(plain("echo", "true", "false", ":", "pwd", "sleep", "wait", "exit", "return", "test", "which",
                   "type", "whence", "where", "whoami", "id", "uname", "groups", "tty", "uptime", "sw_vers",
                   "arch", "nproc", "getconf", "unset", "read", "printenv", "seq", "tput", "ps", "pgrep",
                   "break", "continue", "shift"))
TABLE["hostname"] = lambda args: text_only(args) if not args else (_ for _ in ()).throw(Unknown("hostname with a word sets it"))
# The stdin of these programs is code. A heredoc or a pipe handed to one is a script.
CODE_STDIN = {"bash", "sh", "zsh", "dash", "python3", "python", "node", "perl", "ruby", "osascript", "eval",
              "source", "."}
WRAPPERS = {"builtin", "exec", "nohup"}


# ---------------------------------------------------------------------------------------------
# THE CALLS THE GATE IS ASKED INSTEAD.

class Item:
    """kind cd, set, write or verbatim; andor is the and-or list it stands in at the top of the
    call. A cd with a why moves to a folder this reading could not work out."""
    def __init__(self, kind, text, andor=-1, sep=";", code=False, why=""):
        self.kind, self.text, self.andor, self.sep, self.code, self.why = kind, text, andor, sep, code, why
        self.typed = False


class Verbatim(Exception):
    """A command that has to be kept as typed, and the top level command holding it with it."""
    def __init__(self, why, code=False):
        Exception.__init__(self, why)
        self.why, self.code = why, code


def text_of(node, heredocs):
    """The node as typed, with the bodies of the heredocs it opens after it."""
    out = node.src[node.start:node.end]
    for h in heredocs:
        inside_open = node.start <= h.opener < node.end
        inside_body = node.start <= h.body_start < node.end
        if inside_open and not inside_body:
            out += "\n" + node.src[h.body_start:h.body_end]
        elif inside_body and not inside_open:
            raise Unread("a heredoc body inside a command that does not open it")
    return out


# A word's references to variables, the positional ones included.
VAR_REF = re.compile(r"\$\{?([A-Za-z_][A-Za-z0-9_]*|[0-9@*#])")
VAR_PLAIN = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))")
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
# Commands whose words name variables they set or unset.
SETTERS = {"read", "getopts", "mapfile", "readarray", "unset", "export", "local", "declare", "typeset", "readonly",
           "let", "vared", "integer", "float"}
POSITIONAL = [str(d) for d in range(10)] + ["@", "*", "#"]


def refs(raw, names):
    return set(VAR_REF.findall(raw)) & names


def expand(raw, values):
    """The value of a word whose every part is literal or a variable in values, else None. A
    variable outside quotes is split and globbed by the shell, so one whose value would be is None."""
    out, i, n, dq = [], 0, len(raw), False
    while i < n:
        ch = raw[i]
        if ch == "$":
            m = VAR_PLAIN.match(raw, i)
            name = m and (m.group(1) or m.group(2))
            # zsh reads $N:h, $N:s/a/b/ and $N[1,3] as the value changed, so only the plain forms
            # are written out.
            if name not in values or raw[m.end():m.end() + 1] in (":", "["):
                return None
            v = values[name]
            if not dq and (v == "" or re.search(r"[\s*?\[]", v)):
                return None
            out.append(v)
            i = m.end()
        elif ch == "`":
            return None
        elif dq:
            if ch == '"':
                dq = False
                i += 1
            elif ch == "\\" and i + 1 < n and raw[i + 1] in '$`"\\\n':
                out.append(raw[i + 1] if raw[i + 1] != "\n" else "")
                i += 2
            else:
                out.append(ch)
                i += 1
        elif ch == "'":
            j = raw.find("'", i + 1)
            if j < 0:
                return None
            out.append(raw[i + 1:j])
            i = j + 1
        elif ch == '"':
            dq = True
            i += 1
        elif ch == "\\":
            if i + 1 >= n:
                return None
            out.append(raw[i + 1] if raw[i + 1] != "\n" else "")
            i += 2
        elif ch in "*?[{~":
            return None
        else:
            out.append(ch)
            i += 1
    return None if dq else "".join(out)


def walk(node, nested, visit):
    """visit(node, nested) for every command in node, substitutions and bodies included. nested
    is True inside a subshell, a substitution, a compound command or a pipe of several."""
    k = node.kind
    if k == "list":
        for andor, _ in node.items:
            walk(andor, nested, visit)
    elif k == "andor":
        for p in node.items:
            walk(p, nested, visit)
    elif k == "pipeline":
        for x in node.items:
            walk(x, nested or len(node.items) > 1, visit)
    else:
        visit(node, nested)
        for w in list(node.assigns) + list(node.words) + [r.target for r in node.redirs if r.target is not None]:
            for sub in w.subs:
                walk(sub, True, visit)
        for r in node.redirs:
            for sub in (r.heredoc.subs if r.heredoc is not None else []):
                walk(sub, True, visit)
        for lst in node.lists:
            walk(lst, True, visit)


# ${N=x}, ${N:=x} and zsh's ${N::=x} and ${(A)N=x} set N as they expand.
EXPANSION_SET = re.compile(r"\$\{(?:\([^)]*\))?[#^=~+]*([A-Za-z_][A-Za-z0-9_]*)(?:\[[^]]*\])?:{0,2}=")
ARITH = re.compile(r"\$\(\((.*?)\)\)|\$\[(.*?)\]", re.S)
# A name that stands for every name: the call runs code (eval, source) that may set any of them.
ANY = "*any*"


def expansion_sets(raw, lenient=False):
    """The names an expansion in this text sets. An arithmetic expansion that may assign leaves
    the call unread, since which name it sets is not read here."""
    for m in ARITH.finditer(raw):
        body = m.group(1) if m.group(1) is not None else m.group(2)
        if re.search(r"(?<![=!<>])=(?!=)|\+\+|--", body) and not lenient:
            raise Unread("an arithmetic expansion that may set a variable")
    return EXPANSION_SET.findall(raw)


def sets_of(node, nested, lenient=False):
    """[(name, how)] for the names this command sets: how is "bare" for an assignment standing
    alone at the top of the call, "prefix" for one set only for the command it stands before,
    "cmd" for a command that sets it (export, read, printf -v, set --, ${N:=x}), and "other"
    elsewhere. A danger name set any of these ways leaves the call unread. lenient: nothing
    leaves the call unread. A name set in a way this cannot read is counted where its name can
    be told and left out where it cannot, for a reader that only adds what it can prove."""
    def risky(name):
        return not lenient and danger(name)

    raws = [w.raw for w in list(node.assigns) + list(node.words)]
    raws += [r.target.raw for r in node.redirs if r.target is not None]
    raws += [r.heredoc.body for r in node.redirs if r.heredoc is not None and not r.heredoc.quoted]
    by_expansion = [name for raw in raws for name in expansion_sets(raw, lenient)]
    for name in by_expansion:
        if risky(name):
            raise Unread("sets %s, which changes what later commands do" % name)
    out = [(name, "other" if nested or node.kind != "simple" else "cmd") for name in by_expansion]
    if node.kind == "for":
        if risky(node.var):
            raise Unread("a for loop sets %s, which changes what later commands do" % node.var)
        return out + [(node.var, "other")]
    if node.kind != "simple":
        return out
    for a in node.assigns:
        name = ASSIGNMENT.match(a.raw).group(1)
        if node.words:
            out.append((name, "prefix"))
            continue
        if risky(name):
            raise Unread("sets %s, which changes what later commands do" % name)
        out.append((name, "other" if nested else "bare"))
    words = list(node.words)
    while words and words[0].literal in ("builtin", "command", "exec", "nohup", "noglob"):
        words = words[1:]
    if not words or words[0].literal is None:
        return out
    prog, args = words[0].literal.rpartition("/")[2], words[1:]
    named = []
    if prog in ("eval", "source", ".") and not lenient:
        out.append((ANY, "other"))
    if prog in SETTERS:
        for w in args:
            if w.literal is None:
                if not lenient:
                    raise Unread("%s sets a name only the shell can work out" % prog)
                m = ASSIGNMENT.match(w.raw)
                if m:
                    named.append(m.group(1))
                continue
            m = ASSIGNMENT.match(w.literal)
            if m:
                named.append(m.group(1))
            elif NAME.fullmatch(w.literal):
                named.append(w.literal)
    elif prog in ("printf", "print") and args:
        first = args[0].literal
        if first is None and prog == "printf" and not lenient:
            raise Unread("printf whose first word only the shell can work out, which may be -v")
        if first == "-v":
            if len(args) < 2 or args[1].literal is None:
                if lenient:
                    return out
                raise Unread("%s -v into a name only the shell can work out" % prog)
            named.append(args[1].literal)
        elif first is not None and first.startswith("-v"):
            named.append(first[2:])
    elif prog == "shift" or (prog == "set" and any(w.literal is None or not w.literal.startswith(("-", "+"))
                                                   for w in args)):
        named += POSITIONAL
    for name in named:
        if risky(name):
            raise Unread("sets %s, which changes what later commands do" % name)
    return out + [(name, "cmd" if not nested else "other") for name in named]


class Analysis:
    """With expand False, every word stays as typed, the settings carried beside it: the calls
    today's gate would be asked with the rest of the call taken away."""
    def __init__(self, call, expand=True, lenient=False):
        self.call, self.expand, self.expanded, self.lenient = call, expand, False, lenient
        self.heredocs = getattr(call, "heredocs", [])
        self.log = []
        # Every name the call sets, how many times, and which top level pipelines set one as a
        # command of their own, to carry into what the gate is asked.
        self.counts, self.carried, self.values = {}, set(), {}
        for andor, _ in call.items:
            for p in andor.items:
                found = []
                walk(p, False, lambda node, nested: found.extend(sets_of(node, nested, lenient)))
                for name, how in found:
                    self.counts[name] = self.counts.get(name, 0) + 1
                if any(how in ("bare", "cmd") for _, how in found):
                    self.carried.add(id(p))
        self.names = set(self.counts)

    def resolved(self, w):
        """The word with the value of each variable the call sets written out, where it can be."""
        if w is None or not self.expand or not refs(w.raw, self.names):
            return w
        v = expand(w.raw, self.values)
        if v is None:
            return w
        self.expanded = True
        return Word(shlex.quote(v), w.start, w.end, v, [])

    def remember(self, p, k, sep):
        """The value of each name p sets, where the call sets it once, at the top, unconditionally."""
        node = p.items[0]
        if k != 0 or sep == "&" or len(p.items) != 1 or p.bang or node.kind != "simple" or ANY in self.counts:
            return
        sets = list(node.assigns)
        if node.words:
            # export N=value and its kin set the name as a bare N=value does. A flag that
            # changes the value kept (a number, a letter case, a list, a name of a name) does not.
            if node.assigns or node.words[0].literal not in ("export", "declare", "typeset", "readonly", "local"):
                return
            sets = []
            for w in node.words[1:]:
                if (w.literal or "").startswith("-"):
                    if not re.match(r"-[xrg]+\Z", w.literal):
                        return
                elif ASSIGNMENT.match(w.raw):
                    sets.append(w)
        for a in sets:
            m = ASSIGNMENT.match(a.raw)
            name = m.group(1)
            if self.counts.get(name) != 1 or a.raw[:m.end()].endswith("+=") or "~" in a.raw:
                continue
            if a.literal is not None:
                self.values[name] = a.literal.partition("=")[2]
            else:
                # A value made of names set before it is kept with those written out.
                v = expand(a.raw[m.end():], self.values)
                if v is not None:
                    self.values[name] = v

    def cd_text(self, p):
        """(the cd as asked, why the folder it moves to is not known, or "")."""
        text = p.src[p.start:p.end]
        args = p.items[0].words[1:]
        if not self.expand or not any(refs(w.raw, self.names) for w in args):
            return text, ""
        vals = [expand(w.raw, self.values) for w in args]
        if any(v is None for v in vals):
            return text, "a cd into a folder the call sets to a value this reading cannot work out"
        self.expanded = True
        return "cd " + " ".join(shlex.quote(v) for v in vals), ""

    def program(self, words):
        """(the program's name, its words after it), past the wrappers that only run it."""
        while words:
            lit = words[0].literal
            if lit is None:
                raise Verbatim("a program named by a value only the shell can work out")
            name = lit
            if "/" in lit:
                head, _, name = lit.rpartition("/")
                if head not in SYSTEM_DIRS:
                    raise Verbatim("a file run by its path")
            if name in WRAPPERS:
                words = words[1:]
                continue
            if name == "env":
                rest = words[1:]
                while rest and rest[0].literal is not None and ASSIGNMENT.match(rest[0].literal):
                    if danger(ASSIGNMENT.match(rest[0].literal).group(1)):
                        raise Verbatim("env sets a name that changes what the command does")
                    rest = rest[1:]
                if rest and (rest[0].literal or "").startswith("-"):
                    raise Verbatim("env with an option this reading does not know")
                if not rest:
                    return "printenv", []
                words = rest
                continue
            if name == "timeout":
                rest = words[1:]
                while rest and (rest[0].literal or "").startswith("-"):
                    rest = rest[2:] if rest[0].literal in ("-s", "-k") else rest[1:]
                words = rest[1:]
                continue
            if name == "nice":
                rest = words[1:]
                if rest and rest[0].literal == "-n":
                    rest = rest[2:]
                words = rest
                continue
            if name == "command" and len(words) > 1 and words[1].literal not in ("-v", "-V"):
                words = words[1:]
                continue
            return name, words[1:]
        return None, []

    def subs(self, word_or_doc, ctx):
        items = []
        for sub in word_or_doc.subs:
            items += self.nested(sub, ctx, allow_cd=True)
        return items

    def simple(self, node, ctx, in_pipe):
        entry = {"program": None, "kind": "drop", "why": "", "words": [], "redirections": [], "heredocs": []}
        self.log.append(entry)
        items = []
        try:
            for a in node.assigns:
                name = ASSIGNMENT.match(a.raw).group(1)
                if danger(name):
                    if not node.words:
                        raise Unread("sets %s, which changes what later commands do" % name)
                    raise Verbatim("a command run with %s set" % name)
                items += self.subs(a, ctx)
            for r in node.redirs:
                entry["redirections"].append([r.fd + r.op, r.target.raw if r.target else ""])
                if r.heredoc is not None:
                    entry["heredocs"].append({"quoted": r.heredoc.quoted, "body": r.heredoc.body})
                    items += self.subs(r.heredoc, ctx)
                elif r.target is not None:
                    items += self.subs(r.target, ctx)
            words = [self.resolved(w) for w in node.words]
            name, args = self.program(words) if words else (None, [])
            entry["program"] = name
            if name is not None:
                spec = TABLE.get(name)
                if spec is None:
                    raise Verbatim("a program this reading does not know: " + name)
                try:
                    roles = spec(args)
                except Unknown as e:
                    raise Verbatim(str(e))
                entry["words"] = [[raw, role] for raw, role in roles.roles]
                for w in args:
                    items += self.subs(w, ctx)
                fed = any(r.heredoc is not None or r.op == "<<<" for r in node.redirs) or in_pipe
                if roles.code:
                    entry["kind"] = "code"
                    if in_pipe:
                        raise Verbatim("a script fed by a pipe")
                    raise Verbatim("an inline script, read by today's reading of Python", code=True)
                if fed and name in CODE_STDIN:
                    raise Verbatim("a script handed to %s on its input" % name)
                for raw, role in roles.roles:
                    if role == WRITE:
                        items.append(self.write_to(raw, "touch -- " + raw, ctx))
                for raw in roles.extra:
                    items.append(self.write_to(raw, "touch -- " + raw, ctx))
            for r in node.redirs:
                if r.target is not None and r.heredoc is None and (r.op in WRITE_OPS or (r.op == ">&")):
                    target = self.resolved(r.target)
                    if target.literal == "/dev/null":
                        continue
                    items.append(self.write_to(target.raw, ": %s%s %s" % (r.fd, r.op, target.raw), ctx))
            if any(i.kind == "write" for i in items):
                entry["kind"] = "write"
            return items
        except Verbatim as v:
            if entry["kind"] != "code":
                entry["kind"], entry["why"] = "unknown", v.why
            raise

    def write_to(self, raw, core, ctx):
        if self.expand and refs(raw, self.names):
            raise Verbatim("a write through a name the call sets, to a value this reading cannot work out")
        return self.write(core, ctx)

    def write(self, core, ctx):
        if not ctx:
            return Item("write", core)
        return Item("write", "(" + "".join("%s %s " % (t, "&&" if sep == "&&" else ";") for t, sep in ctx) + core + ")")

    def is_cd(self, pipeline):
        if len(pipeline.items) != 1 or pipeline.bang:
            return False
        node = pipeline.items[0]
        if node.kind != "simple" or not node.words or node.words[0].literal not in ("cd", "pushd", "popd"):
            return False
        if node.words[0].literal != "cd" or node.assigns or node.redirs:
            raise Unread("a change of folder this reading does not follow")
        args = node.words[1:]
        if args and args[0].literal in ("-P", "-L"):
            args = args[1:]
        if len(args) > 1 or (args and args[0].literal == "-"):
            raise Unread("a cd this reading does not follow")
        for w in args:
            if w.subs:
                raise Unread("a cd into a folder a command works out")
        return True

    def command(self, node, ctx, in_pipe):
        k = node.kind
        if k == "simple":
            return self.simple(node, ctx, in_pipe)
        items = []
        for w in node.words:
            items += self.subs(w, ctx)
        if k == "subshell":
            items += self.nested(node.lists[0], ctx, allow_cd=True)
        elif k in ("group", "if", "while", "for"):
            for lst in node.lists:
                items += self.nested(lst, ctx, allow_cd=False)
        for r in node.redirs:
            if r.heredoc is not None:
                items += self.subs(r.heredoc, ctx)
            elif r.target is not None:
                items += self.subs(r.target, ctx)
                if r.op in WRITE_OPS or r.op == ">&":
                    target = self.resolved(r.target)
                    if target.literal != "/dev/null":
                        items.append(self.write_to(target.raw, ": %s%s %s" % (r.fd, r.op, target.raw), ctx))
        return items

    def pipeline(self, p, ctx):
        items = []
        for node in p.items:
            items += self.command(node, ctx, in_pipe=len(p.items) > 1)
        return items

    def nested(self, lst, ctx, allow_cd):
        ctx = list(ctx)
        items = []
        for andor, sep in lst.items:
            for k, p in enumerate(andor.items):
                if self.is_cd(p):
                    after = andor.ops[k] if k < len(andor.ops) else None
                    if sep == "&":
                        raise Unread("a cd in a list run in the background, which moves only that list")
                    if not allow_cd or k != 0 or after not in (None, "&&"):
                        raise Unread("a cd that may not run, or that moves commands outside where it stands")
                    text, why = self.cd_text(p)
                    if why:
                        raise Verbatim(why)
                    ctx.append((text, after or ";"))
                    continue
                try:
                    items += self.pipeline(p, ctx)
                except Verbatim as v:
                    raise Verbatim(v.why)
        return items

    def top(self):
        """The items of the call in order. A command kept as typed may run what an earlier command
        wrote, so every write before one is kept as typed too, its heredoc body with it: asked as
        a plain write of its word, the body a later command runs would be lost."""
        groups = self.groups()
        out, typed_after = [], False
        for text, n, items in reversed(groups):
            if typed_after and any(it.kind == "write" for it in items):
                items = [Item("verbatim", text, n, why="a write kept as typed, since a command after it is")]
                items[0].typed = True
            if any(it.kind == "verbatim" for it in items):
                typed_after = True
            out = items + out
        return out

    def groups(self):
        """(the pipeline as typed, its and-or list, its items) for each pipeline at the top."""
        groups = []
        for n, (andor, sep) in enumerate(self.call.items):
            skip = set()
            for k, p in enumerate(andor.items):
                if k in skip:
                    continue
                if self.is_cd(p):
                    after = andor.ops[k] if k < len(andor.ops) else None
                    if sep == "&":
                        raise Unread("a cd in a list run in the background, which moves only that list")
                    if k != 0:
                        raise Unread("a cd that may not run")
                    text, why = self.cd_text(p)
                    if after == "||":
                        nxt = andor.items[k + 1]
                        words = nxt.items[0].words if nxt.items[0].kind == "simple" else []
                        if len(andor.items) != 2 or not words or words[0].literal not in ("exit", "return"):
                            raise Unread("a cd whose failure is not the end of the call")
                        whole = andor.src[andor.start:andor.end]
                        why = why or ("a cd into a folder the call sets" if text != p.src[p.start:p.end] else "")
                        groups.append(("", n, [Item("cd", whole, n, ";", why=why)]))
                        skip.add(k + 1)
                        continue
                    groups.append(("", n, [Item("cd", text, n, after or ";", why=why)]))
                    continue
                text = text_of(p, self.heredocs)
                try:
                    items = self.pipeline(p, [])
                    for it in items:
                        it.andor = n
                except Verbatim as v:
                    code = v.code and len(p.items) == 1
                    items = [Item("verbatim", text, n, code=code, why=v.why)]
                if id(p) in self.carried and not any(it.kind == "verbatim" for it in items):
                    items = [Item("set", text, n)] + items
                self.remember(p, k, sep)
                groups.append((text, n, items))
        return groups


def join(items):
    out = []
    for k, it in enumerate(items):
        if k:
            prev = items[k - 1]
            out.append(" && " if prev.kind == "cd" and prev.sep == "&&" and prev.andor == it.andor else "\n")
        out.append(it.text)
    return "".join(out)


def assemble(items):
    codes = [it for it in items if it.kind == "verbatim" and it.code]
    others = [it for it in items if it.kind == "verbatim" and not it.code]
    if len(codes) == 1 and not others:
        c = items.index(codes[0])
        if not any(it.kind == "write" for it in items[:c]):
            rest = [it for it in items if it is not codes[0]]
            calls = [join([it for it in items[:c] if it.kind in ("cd", "set")] + [codes[0]])]
            if any(it.kind == "write" for it in rest):
                calls.append(join(rest))
            return calls
    if any(it.kind in ("write", "verbatim") for it in items):
        return [join(items)]
    return []


def pieces(text):
    """{"class": whole, partial or unread, "why", "calls", "commands"}: see the file's header."""
    try:
        call = read_call(text)
        a = Analysis(call)
        items = a.top()
        calls = assemble(items)
        # Where a value was written out, the writes are asked as typed as well, so the gate's own
        # answer to a path it cannot place still stands beside its answer to where the path lands.
        # The class is the less certain of the two readings.
        both = items
        if a.expanded:
            typed = Analysis(call, expand=False).top()
            calls += [c for c in assemble(typed) if c not in calls]
            both = items + typed
    except Unread as e:
        return {"class": "unread", "why": str(e), "calls": [], "commands": []}
    except RecursionError:
        return {"class": "unread", "why": "a call nested deeper than this reading goes", "calls": [], "commands": []}
    unknown = []
    for it in both:
        if ((it.kind == "verbatim" and not it.code and not it.typed) or (it.kind == "cd" and it.why)) \
                and it.why not in unknown:
            unknown.append(it.why)
    return {"class": "partial" if unknown else "whole", "why": "; ".join(unknown), "calls": calls,
            "commands": a.log}


def verdict(text, ask):
    """pieces(), with the gate's answer to each call: ask(command) is its exit code. "today"
    where the reading is unread, so the caller keeps the gate's own verdict."""
    p = pieces(text)
    if p["class"] == "unread":
        p.update(answers=[], verdict="today")
        return p
    answers = [ask(c) for c in p["calls"]]
    if any(a == 2 for a in answers):
        v = "refused"
    elif all(a == 0 for a in answers):
        v = "passed"
    else:
        v = "unanswered"
    p.update(answers=answers, verdict=v)
    return p


# ---------------------------------------------------------------------------------------------
# THE WRITES A CALL'S WORDS DO NOT SHOW (claude-config#5331).
#
# The payload write gate reads a write from the words of the command that makes it. Three kinds
# of write name the file somewhere else, and this part hands each to the gate as a word to judge
# beside what the gate reads itself, so it can only ever add a refusal:
#   find_words     a find that deletes, or runs a command not proven only to read: the folders
#                  it searches, since every file it matches is under one of them;
#   rg_words       a ripgrep search told to run a program not proven only to read on each file
#                  it opens: the folders it searches, for the same reason;
#   added_writes   "set": a write through a name the call sets once, at the top, to a plain
#                  value, as the word with the value written out;
#                  "patch": a file named by the diff a patch or a git apply is handed in the call.
# A diff whose text is not in the call (a file the call does not write, a pipe) names its files
# nowhere in it, so nothing is added for it: the gate names what it changed after the call
# (claude-config#3855).
# Every write comes with the folders the shell moved through to reach it, in order ("-" where
# that cannot be told), each a cd word as typed or with its value written out.

FOUND = "__found_by_find__"
# Which reading of these writes this file holds. The gate asks for the one it was written
# against and answers without this file where another, or none, is beside it.
WRITES_READING = 1
FIND_OPTIONS = ("-L", "-H", "-P", "-E", "-X", "-s", "-x", "-d")
FIND_RUNS = ("-exec", "-execdir", "-ok", "-okdir")
FIND_FILES = ("-fprint", "-fprint0", "-fls", "-fprintf")


def ran_writes(ran, asks=None):
    """(the words of its own a command find runs writes, whether it writes what find hands it).
    asks: the caller's own answer for a command the table does not know, given its text with
    FOUND where find puts a file, and whether that text is one command (True) or a string a
    shell runs (False): whether it writes a word that holds FOUND or a value. With no caller to
    ask, such a command is taken for one that writes what it is handed."""
    if not ran:
        return [], False
    lits = [w.literal for w in ran]
    if (lits[0] or "").rpartition("/")[2] in ("sh", "bash", "zsh", "dash") and lits[1:2] == ["-c"] \
            and len(ran) > 2 and ran[2].literal is not None:
        # A shell string is handed what find found as $1 and the rest. It writes nothing where
        # every command in it is one the table proves reads or prints; any other is the
        # caller's to judge, as it judges a command string.
        # find fills in braces inside the string as well, so they are the file there too.
        string = ran[2].literal.replace("{}", FOUND)
        inner = pieces(string)
        if inner["class"] == "whole" and not inner["calls"]:
            return [], False
        if inner["class"] == "unread" or asks is None:
            return [], True
        return [], bool(asks(string, False))
    # The braces may be written with backslashes or in quotes, which the shell takes off.
    text = " ".join(shlex.quote(w.literal.replace("{}", FOUND)) if w.literal is not None and "{}" in w.literal
                    else w.raw.replace("{}", FOUND) for w in ran)
    p = pieces(text)
    if p["class"] == "unread":
        return [], True
    if p["class"] != "whole" or any(c["kind"] in ("unknown", "code") for c in p["commands"]):
        return [], asks is None or bool(asks(text, True))
    words = [raw for c in p["commands"] for raw, role in c["words"] if role == WRITE]
    return [w for w in words if FOUND not in w], any(FOUND in w for w in words)


CUT = "\x00cut"


def find_writes(args, asks=None):
    """The words a find writes, from its words after its name: the folders it searches where it
    deletes or runs a command that writes what it finds, and each word such a command, or an
    action that prints to a file, writes by itself. No word for a find that only reads. A word
    left after the whole expression is no find the shell would run: it is a word put after the
    command by whoever reads it for xargs, so it is taken for a folder searched as well."""
    def bare(w):
        return not ((w.literal or "x").startswith(("-", "(", "!", ")", ",")) or w.literal in (";", "+"))

    i = 0
    while i < len(args) and args[i].literal in FIND_OPTIONS:
        i += 1
    if i < len(args) and args[i].literal == "--":
        i += 1
    roots = []
    while i < len(args) and bare(args[i]):
        roots.append(args[i].raw)
        i += 1
    out, below, first = [], False, i
    while i < len(args):
        lit = args[i].literal
        if lit in FIND_ONE:
            i += 2
        elif lit == "-delete":
            below = True
            i += 1
        elif lit in FIND_RUNS:
            j = i + 1
            # The shell takes quotes and backslashes off the braces, so find sees the same two
            # words however they are typed. A word read at its spaces keeps them as typed.
            while j < len(args) and args[j].literal != ";" and not (
                    args[j].literal == "+" and "{}" in (
                        args[j - 1].literal, re.sub(r"[\"'\\]", "", args[j - 1].raw))):
                j += 1
            if any(w.literal == CUT for w in args[i + 1:j]):
                # A cut inside a quoted word of this command: the whole command is read elsewhere.
                i = j + 1
                continue
            words, handed = ran_writes(args[i + 1:j], asks)
            if words and lit in ("-execdir", "-okdir"):
                # Run in the folder of each file found, so a word of its own lands under the search.
                words, handed = [], True
            out += words
            below = below or handed
            i = j + 1
        elif lit in FIND_FILES and i + 1 < len(args):
            out.append(args[i + 1].raw)
            i += 3 if lit == "-fprintf" else 2
        else:
            i += 1
    if not below:
        return out
    j = len(args)
    while j > first and bare(args[j - 1]):
        j -= 1
    left = args[j:] if j > first else []
    if left and not (args[j - 1].literal in FIND_NONE or args[j - 1].literal in ("-delete", ";", "+")):
        # The word before them takes a value, which the first of them is.
        left = left[1:]
    return (roots or ["."]) + [w.raw for w in left] + out


def find_words(text, asks=None):
    """find_writes for a find command given as text, its name first. Text this reading cannot
    read (a quote left open by a cut) is read word by word at its spaces, which sees an action
    wherever one may be. A command the find runs that holds the open quote is left out: a caller
    that cuts a command inside a quoted word reads the whole command as well."""
    midword = False
    if text.rstrip().endswith(" \\"):
        # A cut at the ";" that ends the command a find runs leaves the backslash before it.
        text = text.rstrip() + ";"
    elif text.endswith("\\") and not text.endswith("\\\\"):
        # A backslash left on the end of a word: the cut fell inside that word, at a character
        # the shell reads as part of it, so the word goes on past the text given here.
        text, midword = text[:-1], True
    try:
        call = read_call(text)
        andor, _ = call.items[0]
        node = andor.items[0].items[0]
        if len(call.items) != 1 or len(andor.items) != 1 or len(andor.items[0].items) != 1 or node.kind != "simple":
            raise Unread("more than one command")
        words = node.words
    except (Unread, RecursionError, IndexError):
        words = []
        for t in text.split():
            lit = None if t == "{}" else (";" if t == "\\;" else t.strip("\"'"))
            # A bracket that closes a list in brackets is left on its last word by such a cut.
            if lit and len(lit) > 1 and not lit.startswith("\\"):
                lit = lit.rstrip(")") or lit
            bare = re.sub(r"\\.", "", t)
            if bare.count("'") % 2 or bare.count('"') % 2:
                lit = CUT
            words.append(Word(t, 0, 0, lit, []))
    if midword and len(words) > 1:
        words = list(words[:-1]) + [Word(words[-1].raw, 0, 0, CUT, [])]
    return find_writes(words[1:], asks)


# WHAT A RIPGREP SEARCH WRITES (claude-config#5556). --pre names a program ripgrep runs on every
# file it searches, with the file as its one word, so a search with it writes wherever that
# program does: the folders it searches. The program is asked of the table as a command a find
# runs is, with no caller to ask, so only one proven to read (cat) writes nothing.
#
# Which words are the option is read as ripgrep reads them, and only as far as that is sure:
# after two dashes every word is a pattern or a place, and the word after an option that takes
# a value is that value, two dashes included. An option not listed here, or a word only the
# shell can work out (it may be an option, several words or none), ends that: from there on any
# word that is the option counts, and every word that is no option is taken for a place
# searched, with the folder the search runs in. The options --no-pre and --no-config are not
# read, so a search holding the option is judged by it wherever they stand.
#
# ripgrep reads options from the file RIPGREP_CONFIG_PATH names before those of the command. Its
# caller says what that file holds (RG_CONFIG): None for no file, its lines, or True for a file
# the caller has not read, which is taken to name a program.
RG_CONFIG = [None]
RG_PRE = re.compile(r"--pre(?![A-Za-z-])")
# An option name the shell puts together from a value, a substitution, braces or a pattern.
RG_ASSEMBLED = re.compile(r"-(?:[$`{*?\[]|-[^=]*[$`{*?\[])|\{.*-")
# The options a pattern is given by, after which no word of the command is one.
RG_PATTERN = ("e", "f", "--regexp", "--files")
RG_SEARCH_VALUED = dict(RG_LONG_VALUED, **{"--pre-glob": TEXT})


def hands_writes(program):
    """Whether a program run with a file as its one word may write that file. None is a program
    this reading cannot name."""
    if program is None:
        return True
    words, handed = ran_writes([Word(shlex.quote(program), 0, 0, program, []), Word(FOUND, 0, 0, FOUND, [])])
    return handed or bool(words)


def rg_named(word, after):
    """The program a word that is the option names: its own value, or the word after it. None
    where that cannot be told."""
    rest = word[len("--pre"):]
    if rest.startswith("="):
        return rest[1:]
    return after if not rest else None


def rg_writes(args, sure=True):
    """The words a ripgrep search writes, from its words after its name: the places it searches
    where it is told to run a program that may write the file it is handed, or the folder it
    runs in where it names none. No word for any other search. sure: the words are read as
    ripgrep reads them until one of them cannot be."""
    programs, places, named, i = [], [], False, 0
    while i < len(args):
        w = args[i]
        lit = w.literal
        nxt = args[i + 1] if i + 1 < len(args) else None
        i += 1
        if lit is None:
            sure = False
            bare = re.sub(r"[\"'\\]", "", w.raw)
            if "--pre" in bare or RG_ASSEMBLED.match(bare):
                programs.append(None)
            if not bare.startswith("-"):
                places.append(w.raw)
            continue
        if sure and lit == "--":
            places += [x.raw for x in args[i:]]
            break
        if RG_PRE.match(lit):
            programs.append(rg_named(lit, nxt.literal if nxt is not None else None))
            if lit == "--pre" and sure:
                if nxt is not None and nxt.literal is not None:
                    i += 1
                else:
                    sure = False
            continue
        if not lit.startswith("-") or lit == "-":
            places.append(w.raw)
            continue
        if not sure:
            continue
        takes = False
        if lit.startswith("--"):
            name, eq, _ = lit.partition("=")
            named = named or name in RG_PATTERN
            if name in RG_SEARCH_VALUED:
                takes = not eq
            elif name not in RG_LONGS or eq:
                sure = False
        else:
            for j in range(1, len(lit)):
                if lit[j] in RG_VALUED:
                    named = named or lit[j] in RG_PATTERN
                    takes = j + 1 == len(lit)
                    break
                if lit[j] not in RG_FLAGS:
                    sure = False
                    break
        if takes:
            # The next word is the value, whatever it holds. One only the shell can work out may
            # stand for no word at all, and the word after it would be taken instead.
            if nxt is not None and nxt.literal is not None:
                i += 1
            else:
                sure = False
    config = RG_CONFIG[0]
    if config is True:
        programs.append(None)
    else:
        for k, line in enumerate(config or ()):
            if RG_PRE.match(line):
                programs.append(rg_named(line, config[k + 1] if k + 1 < len(config) else None))
    if not any(hands_writes(p) for p in programs):
        return []
    if not sure:
        return places + ["."]
    return (places if named else places[1:]) or ["."]


def rg_words(text):
    """rg_writes for a ripgrep command given as text, its name first. Text this reading cannot
    read (a quote left open by a cut) is read word by word at its spaces, none of it for sure:
    a word with a quote left open, or one only the shell can work out, is no word it can name."""
    try:
        call = read_call(text)
        andor, _ = call.items[0]
        node = andor.items[0].items[0]
        if len(call.items) != 1 or len(andor.items) != 1 or len(andor.items[0].items) != 1 or node.kind != "simple":
            raise Unread("more than one command")
        words = node.words
    except (Unread, RecursionError, IndexError):
        words = []
        for t in text.split():
            bare = re.sub(r"\\.", "", t)
            cut = bare.count("'") % 2 or bare.count('"') % 2 or re.search(r"[$`{*?\[~]", t)
            words.append(Word(t, 0, 0, None if cut else re.sub(r"[\"'\\]", "", t), []))
        return rg_writes(words[1:], False)
    return rg_writes(words[1:])


def diff_paths(text, strip):
    """The files a diff names to write, each with STRIP leading folders taken off, or its last
    part alone where STRIP is None, which is how patch reads a name given no -p. A name is read
    from a pair of header lines only (--- then +++, or *** then ---), since a line a hunk takes
    away or adds can start the same way, and from the lines of a rename or a copy. A change
    with no hunk (a mode, an empty file) is named by its diff --git line alone, and patch takes
    a name from an Index: line; no line of a hunk starts as either does."""
    out = []

    def cut(name, n):
        name = name.split("\t")[0].strip()
        if len(name) > 1 and name[0] == name[-1] == '"':
            # git writes a name holding a byte it will not print in quotes, the byte in octal.
            name = re.sub(r"\\([0-7]{1,3}|.)", lambda m: chr(int(m.group(1), 8)) if m.group(1)[0] in "01234567"
                          else {"t": "\t", "n": "\n"}.get(m.group(1), m.group(1)), name[1:-1])
            name = name.encode("latin-1", "replace").decode("utf-8", "replace")
        if not name or name == "/dev/null":
            return ""
        if n is None:
            return name.rstrip("/").rpartition("/")[2]
        for _ in range(n):
            if "/" not in name:
                return ""
            name = name.split("/", 1)[1].lstrip("/")
        return name

    def keep(name, n):
        name = cut(name, n)
        if name and name not in out:
            out.append(name)

    lines = text.split("\n")
    for k, line in enumerate(lines):
        after = lines[k + 1] if k + 1 < len(lines) else ""
        if (line.startswith("--- ") and after.startswith("+++ ")) or \
                (line.startswith("*** ") and after.startswith("--- ") and not line.endswith(" ****")):
            keep(line[4:], strip)
            keep(after[4:], strip)
        m = re.match(r"(?:rename|copy) (?:from|to) (.+)", line)
        if m:
            # git writes these names with no a/ or b/ before them, so it takes one folder fewer off.
            keep(m.group(1), strip if not strip else strip - 1)
        if line.startswith("Index: "):
            keep(line[7:], strip)
        if line.startswith("diff --git "):
            # Both names are one file but in a rename, whose own lines name it. A name may hold
            # a space, so the line is cut at each one until both halves name the same file.
            rest = line[11:]
            for at in [i for i, c in enumerate(rest) if c == " "]:
                one, two = cut(rest[:at], strip), cut(rest[at + 1:], strip)
                if one and one == two:
                    keep(rest[:at], strip)
                    break
    return out


PATCH_VALUED = {"p": "strip", "d": "dir", "i": "input", "o": "out", "r": "out", "B": "", "D": "", "F": "", "V": "",
                "Y": "", "z": "", "g": ""}
PATCH_LONG = {"--strip": "strip", "--directory": "dir", "--input": "input", "--output": "out", "--reject-file": "out",
              "--prefix": "", "--basename-prefix": "", "--ifdef": "", "--fuzz": "", "--version-control": "",
              "--suffix": "", "--get": ""}


def patch_reads(args):
    """What the words of a patch command say: strip (None with no -p), dir, input, out (the files
    -o and -r name), pos (its file operands) and dry (a run that writes nothing). A folder or
    file is a shell word, as typed or quoted here."""
    got = {"strip": None, "dir": None, "input": None, "out": [], "pos": [], "dry": False}

    def take(key, word):
        if key == "strip":
            got["strip"] = int(word) if re.fullmatch(r"\d+", word) else None
        elif key == "out":
            got["out"].append(word)
        elif key:
            got[key] = word

    i, ended = 0, False
    while i < len(args):
        w = args[i]
        lit = w.literal
        i += 1
        if ended or lit is None or not lit.startswith("-") or lit == "-":
            got["pos"].append(w)
        elif lit == "--":
            ended = True
        elif lit.startswith("--"):
            name, eq, value = lit.partition("=")
            if name in ("--dry-run", "--check"):
                got["dry"] = True
            if name in PATCH_LONG:
                if eq:
                    take(PATCH_LONG[name], value if PATCH_LONG[name] == "strip" else shlex.quote(value))
                elif i < len(args):
                    take(PATCH_LONG[name], args[i].raw)
                    i += 1
        else:
            for j in range(1, len(lit)):
                if lit[j] == "C":
                    got["dry"] = True
                if lit[j] in PATCH_VALUED:
                    key, value = PATCH_VALUED[lit[j]], lit[j + 1:]
                    if value:
                        take(key, value if key == "strip" else shlex.quote(value))
                    elif i < len(args):
                        take(key, args[i].raw)
                        i += 1
                    break
    return got


GIT_APPLY_VALUED = ("--directory", "--exclude", "--include", "--whitespace", "--build-fake-ancestor")


# Which git subcommand a command runs is read in one place, lib/shell-words.py (git_command), the
# reading every gate asks (claude-config#1188), so the readings here ask it too. A caller that has
# that file loaded puts its git_command here. Otherwise the file beside this one is loaded the
# first time a git command is asked about.
GIT_COMMAND = [None]


class NoGitReading(Exception):
    """lib/shell-words.py could not be loaded, so which git subcommand a command runs is unknown.
    Raised for every git command asked about: an answer that named no write would read as a
    command that makes none."""


def git_read(name, args):
    """A git command by the shared reading: (sub, front, rest), sub its subcommand, front the
    Words of git's own options before it, rest the Words after it. None for any other program
    and for git with no subcommand. Raises NoGitReading where the shared reading cannot be
    loaded."""
    if "git" not in name:
        return None
    if GIT_COMMAND[0] is None:
        try:
            import importlib.util
            import os
            beside = os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py")
            # No cache is left beside the hooks, whatever the program that loaded this file set.
            sys.dont_write_bytecode = True
            spec = importlib.util.spec_from_file_location("shell_words", os.environ.get("PS_SHELL_WORDS") or beside)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            GIT_COMMAND[0] = module.git_command
        except Exception as e:
            GIT_COMMAND[0] = NoGitReading("%s: %s" % (type(e).__name__, e))
    if isinstance(GIT_COMMAND[0], NoGitReading):
        raise GIT_COMMAND[0]
    found = GIT_COMMAND[0]([name] + [w.literal if w.literal is not None else w.raw for w in args])
    if not found or not found[0]:
        return None
    # The words after the subcommand are the last ones, so the count of them places it.
    cut = len(args) - len(found[2])
    if cut < 1:
        return None
    return found[0], args[:cut - 1], args[cut:]


def git_apply_reads(name, args):
    """What the words of a git command say when it is git apply, else None: dirs (each -C before
    the subcommand), strip, prefix (--directory), files (the diffs it names) and writes (False
    for one that only checks or reports, or changes the index alone)."""
    found = git_read(name, args)
    if found is None or found[0] != "apply" or any(w.literal is None for w in found[1]):
        return None
    front, rest = found[1], found[2]
    i, dirs = 0, []
    while i < len(front):
        if front[i].literal in ("-C", "-c") and i + 1 < len(front):
            if front[i].literal == "-C":
                dirs.append(front[i + 1].raw)
            i += 2
        else:
            i += 1
    got = {"dirs": dirs, "strip": 1, "prefix": None, "files": [], "writes": True}
    lits = [w.literal for w in rest]
    k = 0
    while k < len(rest):
        lit = rest[k].literal
        k += 1
        if lit is None or not lit.startswith("-") or lit == "-":
            got["files"].append(rest[k - 1])
        elif re.fullmatch(r"-p\d+", lit):
            got["strip"] = int(lit[2:])
        elif lit.startswith("--directory="):
            got["prefix"] = lit.partition("=")[2]
        elif lit in GIT_APPLY_VALUED and k < len(rest):
            # Its value is the next word, which is no diff to read.
            if lit == "--directory":
                got["prefix"] = rest[k].literal if rest[k].literal is not None else rest[k].raw
            k += 1
        elif lit in ("--check", "--stat", "--numstat", "--summary", "--cached") and "--apply" not in lits:
            got["writes"] = False
    return got


SAFE_VALUE = re.compile(r"[A-Za-z0-9_./@%+,:=-]+\Z")
# Programs whose every word is a place they write, and those that write their last word alone,
# by the plain rule the gate has for the same command typed out.
LOOSE_ALL = ("rm", "rmdir", "unlink", "touch", "mkdir", "tee", "truncate", "mv", "ln", "link")
LOOSE_LAST = ("cp", "install", "rsync", "ditto", "scp")
GIT_MOVES = ("checkout", "restore", "rm", "mv")
GIT_ELSEWHERE = ("-C", "--work-tree", "--git-dir")


def partly(raw, values):
    """A word with each name in values written out and its quotes taken off, for a word the
    shell alone can finish (a pattern, braces, another value beside the name): the part of it
    that is known says which folder it lands in. None where it holds no such name, or holds one
    in a form that changes its value, or hands one to a command: what that command answers is
    the path, and the name says nothing of where it lands."""
    out, i, n, quote, changed, depth, tick = [], 0, len(raw), "", False, 0, False
    while i < n:
        ch = raw[i]
        if quote == "'":
            if ch == "'":
                quote = ""
            else:
                out.append(ch)
            i += 1
        elif ch == "$" and raw[i + 1:i + 2] == "(":
            depth += 1
            out.append("$(")
            i += 2
        elif ch in "()" and depth:
            depth += 1 if ch == "(" else -1
            out.append(ch)
            i += 1
        elif ch == "`":
            tick = not tick
            out.append(ch)
            i += 1
        elif ch == "$":
            m = VAR_PLAIN.match(raw, i)
            name = m and (m.group(1) or m.group(2))
            if name in values:
                if depth or tick:
                    return None
                if raw[m.end():m.end() + 1] in (":", "[") or not SAFE_VALUE.match(values[name]):
                    return None
                out.append(values[name])
                changed = True
                i = m.end()
            else:
                out.append(ch)
                i += 1
        elif ch == "\\" and i + 1 < n and quote != "'":
            out.append(raw[i + 1])
            i += 2
        elif ch in "\"'" and (not quote or quote == ch):
            quote = "" if quote else ch
            i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out) if changed and not quote else None


def loose_writes(name, args):
    """The words a command the table could not read writes, by the plain rule: every word of a
    program that writes its words, the last word of a copy, the words of an edit in place, and
    the words of a git command that moves or removes its paths in the folder it runs in."""
    lits = [w.literal for w in args]
    pos = [w for w in args if not (w.literal if w.literal is not None else w.raw).startswith("-")]
    if name in LOOSE_LAST:
        at = [k for k, lit in enumerate(lits) if lit in ("-t", "--target-directory")]
        return args[at[0] + 1:at[0] + 2] if at else pos[-1:]
    if name in LOOSE_ALL:
        return pos
    if name in ("sed", "perl", "ruby") and any(lit is not None and re.match(r"-[A-Za-z]*i", lit) for lit in lits):
        return pos
    found = git_read(name, args)
    if found and found[0] in GIT_MOVES and not any(
            lit in GIT_ELSEWHERE or (lit or "").startswith(("--work-tree=", "--git-dir=")) for lit in lits):
        return [w for w in found[2] if w in pos]
    return []


class Added:
    """The walk behind added_writes. ctxs is every way the shell may have moved before a command:
    (the cd words in order, whether a value was written out in one of them)."""
    LIMIT = 8

    def __init__(self, call, asks=None):
        # Lenient: a name set in a way this cannot read is unknown by itself, and the names
        # beside it are still read, since this walk only adds writes it can prove.
        self.a = Analysis(call, lenient=True)
        self.asks = asks
        self.out, self.copied = [], {}

    def emit(self, ctxs, form, **more):
        for cds, _ in ctxs:
            w = dict(more, form=form, cds=list(cds))
            if w not in self.out:
                self.out.append(w)

    def through(self, ctxs, raw, written_out, **more):
        """A word a command writes, given to the gate where a value was written out in the word
        itself or in a cd before it. Any other word is one the gate reads as typed."""
        self.emit([c for c in ctxs if written_out or c[1]], "set", word=raw, **more)

    def merged(self, *groups):
        out = []
        for g in groups:
            out += [c for c in g if c not in out]
        return out if len(out) <= self.LIMIT else [(("-",), False)]

    def step(self, ctx, dest):
        cds, moved = ctx
        if isinstance(dest, str):
            return cds + (dest,), moved
        r = self.a.resolved(dest)
        return cds + (r.raw,), moved or r is not dest

    def cd_of(self, p):
        """Where a pipeline that is one cd, pushd or popd moves: a word, "~" for home, "-" where
        it cannot be told. None for any other pipeline."""
        if len(p.items) != 1 or p.items[0].kind != "simple":
            return None
        words = p.items[0].words
        if not words or words[0].literal not in ("cd", "pushd", "popd"):
            return None
        args = [w for w in words[1:] if w.literal not in ("-P", "-L", "-e", "-q", "--")]
        if words[0].literal == "popd" or len(args) > 1 or (not args and words[0].literal == "pushd"):
            return "-"
        return args[0] if args else "~"

    def lst(self, node, ctxs, top=False, given=None):
        """given: the text the commands of this list read as their input, where the group they
        are in is handed a heredoc."""
        for andor, sep in node.items:
            before = ctxs
            for k, p in enumerate(andor.items):
                dest = self.cd_of(p)
                if dest is None:
                    ctxs = self.pipeline(p, ctxs, given)
                else:
                    for w in p.items[0].words:
                        self.subs_of(w, ctxs)
                    moved = [self.step(c, dest) for c in ctxs]
                    # A cd that is not first in its list may not run, so both folders are kept.
                    ctxs = moved if k == 0 else self.merged(ctxs, moved)
                if top:
                    self.a.remember(p, k, sep)
            if sep == "&":
                ctxs = before
        return ctxs

    def subs_of(self, word, ctxs):
        for sub in word.subs:
            self.lst(sub, ctxs)

    def pipeline(self, p, ctxs, given=None):
        if len(p.items) == 1:
            return self.command(p.items[0], ctxs, False, given)
        after = ctxs
        for n, node in enumerate(p.items):
            # Each part of a pipe runs in a shell of its own, but for the last one in zsh.
            after = self.merged(ctxs, self.command(node, ctxs, n > 0, given))
            # A cat with no file of its own hands on the text it is handed, and nothing else does.
            given = self.handed(node, n > 0, given) if self.bare_cat(node) else None
            given = given if given and given[0] == "body" else None
        return after

    def bare_cat(self, node):
        if node.kind != "simple" or not node.words:
            return False
        try:
            name, args = self.a.program([self.a.resolved(w) for w in node.words])
        except Verbatim:
            return False
        return name == "cat" and all(w.literal == "-" for w in args)

    def command(self, node, ctxs, fed, given=None):
        for w in list(node.assigns) + list(node.words):
            self.subs_of(w, ctxs)
        for r in node.redirs:
            if r.heredoc is not None:
                for sub in r.heredoc.subs:
                    self.lst(sub, ctxs)
            elif r.target is not None:
                self.subs_of(r.target, ctxs)
        after = ctxs
        if node.kind == "simple":
            self.simple(node, ctxs, fed, given)
        else:
            # What a group is handed is the input of each command in it that is handed none.
            own = self.handed(node, fed, given)
            own = own if own and own[0] == "body" else None
            if node.kind == "subshell":
                self.lst(node.lists[0], ctxs, given=own)
            else:
                for inner in node.lists:
                    after = self.merged(after, self.lst(inner, after, given=own))
        for r in node.redirs:
            if r.target is None or r.heredoc is not None or not (r.op in WRITE_OPS or r.op == ">&"):
                continue
            t = self.a.resolved(r.target)
            if t.literal != "/dev/null" and not (r.op == ">&" and re.fullmatch(r"\d+|-", t.raw)):
                part = partly(t.raw, self.a.values) if t is r.target else None
                if part is not None:
                    self.through(ctxs, shlex.quote(part), True, redirect=True)
                else:
                    self.through(ctxs, t.raw, t is not r.target, redirect=True)
        return after

    def simple(self, node, ctxs, fed, given=None):
        if not node.words:
            return
        words = [self.a.resolved(w) for w in node.words]
        try:
            name, args = self.a.program(words)
        except Verbatim:
            return
        if name is None:
            return
        out_of = set(r.raw for w, r in zip(node.words, words) if r is not w)
        read = name in TABLE
        try:
            roles = TABLE[name](args).roles if name in TABLE and name != "find" else []
        except (Unknown, Unread):
            roles, read = [], False
        if not read:
            # A command the table could not read (a word with a pattern, braces or a value
            # beside the name, an option it does not know, a program it does not hold): each
            # word it writes by the plain rule, where a name was written out in it.
            for w in loose_writes(name, args):
                part = partly(w.raw, self.a.values) if w.raw not in out_of else None
                if w.raw in out_of or part is not None:
                    self.through(ctxs, w.raw if part is None else shlex.quote(part), True, program=name, loose=True)
        if name == "find":
            roles = [(w, WRITE) for w in find_writes(args, self.asks)]
        if name == "rg":
            roles = [(w, WRITE) for w in rg_writes(args)]
        typed = dict((r.raw, w.raw) for w, r in zip(node.words, words))
        for raw, role in roles:
            if role == WRITE and name in ("find", "rg") and ("$" in raw or "`" in raw):
                # A folder a find or a search searches under a value this reading cannot work
                # out is given as typed, for the caller to judge as it judges any such word.
                self.emit(ctxs, "set", word=raw, program=name, typed=raw)
            elif role == WRITE and name == "rg":
                # The option may be what was written out, and then no word typed shows the write.
                self.through(ctxs, raw, bool(out_of), program=name, typed=typed.get(raw, raw))
            elif role == WRITE and name == "find":
                self.through(ctxs, raw, raw in out_of, program=name, typed=typed.get(raw, raw))
            elif role == WRITE:
                self.through(ctxs, raw, raw in out_of, program=name)
        docs = [r.heredoc for r in node.redirs if r.heredoc is not None]
        if docs and name in ("cat", "tee"):
            # The file a heredoc is copied into holds that text when a later command reads it.
            outs = [r.target for r in node.redirs if r.heredoc is None and r.target is not None and r.op in WRITE_OPS]
            if name == "tee":
                outs += [w for w in args if not (w.literal or "-").startswith("-")]
            elif args:
                outs = []
            for t in outs:
                self.copied[t.raw] = docs[-1].body
        if name == "patch":
            got = patch_reads(args)
            if got["dry"]:
                return
            inner = [self.step(c, got["dir"]) for c in ctxs] if got["dir"] else ctxs
            for w in got["out"]:
                self.emit(inner, "patch", word=w)
            # Given the file to change by name, patch writes that file, a word the gate reads.
            if not got["pos"]:
                named = got["input"] not in (None, "-", "/dev/stdin", "/dev/fd/0")
                self.applied(inner, ("file", got["input"]) if named else self.handed(node, fed, given), got["strip"])
        else:
            got = git_apply_reads(name, args)
            if got is None or not got["writes"]:
                return
            inner = ctxs
            for d in got["dirs"]:
                inner = [self.step(c, d) for c in inner]
            files = [self.a.resolved(w) for w in got["files"]]
            for f in [(w.literal, w.raw) for w in files] or [("-", "-")]:
                source = self.handed(node, fed, given) if f[0] in ("-", "/dev/stdin", "/dev/fd/0") else ("file", f[1])
                self.applied(inner, source, got["strip"], tree=True, prefix=got["prefix"])

    def handed(self, node, fed, given=None):
        """What a command reads on its input: ("body", the text), ("file", its word), ("pipe", None)
        where the call cannot show it, or None where the call hands it nothing. given: the text
        the pipe before it, or the group it is in, hands it."""
        last = given if given is not None else (("pipe", None) if fed else None)
        for r in node.redirs:
            if r.heredoc is not None:
                last = ("body", r.heredoc.body)
            elif r.op == "<<<" and r.target is not None:
                last = ("body", r.target.literal + "\n") if r.target.literal is not None else ("pipe", None)
            elif r.op == "<" and r.target is not None and r.fd in ("", "0"):
                last = ("file", self.a.resolved(r.target).raw)
        return last

    def applied(self, ctxs, source, strip, tree=False, prefix=None):
        """The writes of a diff whose text is in the call: each file it names. tree: git applies
        it from the top of the work tree as well."""
        if source is None:
            return
        kind, value = source
        if kind == "file" and value in self.copied:
            kind, value = "body", self.copied[value]
        if kind != "body":
            return
        more = {"tree": True} if tree else {}
        for p in diff_paths(value, strip):
            self.emit(ctxs, "patch", word=shlex.quote(prefix.rstrip("/") + "/" + p if prefix else p), **more)


def added_writes(text, asks=None):
    """{"class": read or unread, "why", "writes"}: the writes of a call its words do not show the
    gate, as the header of this part says. unread is a form this reading does not know: it adds
    nothing, and the gate keeps the verdict it had."""
    try:
        call = read_call(text)
        walk_ = Added(call, asks)
        walk_.lst(call, [((), False)], top=True)
    except Unread as e:
        return {"class": "unread", "why": str(e), "writes": []}
    except RecursionError:
        return {"class": "unread", "why": "a call nested deeper than this reading goes", "writes": []}
    return {"class": "read", "why": "", "writes": walk_.out, "values": dict(walk_.a.values)}


def main(argv):
    if len(argv) != 2 or argv[1] not in ("read", "pieces"):
        print("usage: call-reading.py read|pieces < command", file=sys.stderr)
        return 64
    # A byte that is not UTF-8 becomes U+FFFD, so every ASCII word of the call reads as typed.
    text = sys.stdin.buffer.read().decode("utf-8", errors="replace")
    sys.stdout.reconfigure(errors="replace")
    p = pieces(text)
    if argv[1] == "pieces":
        p = {k: p[k] for k in ("class", "why", "calls")}
    print(json.dumps(p, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
