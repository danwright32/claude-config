#!/usr/bin/env python3
"""shell-words.py: a command read the way the shell nests quotes and substitutions, the one reader
behind lib/push-scope.sh and lib/merge-target.sh (claude-config#788, #1017, #1040).

Written in python because the same scan in bash, a character at a time, took 55 seconds on a 26 KB
command (an issue body mentioning a merge), measured 2026-10-05; every merge gate runs it, and a
hook that slow is killed and the command goes unscreened.

  shell-words.py split      stdin: one segment
      prints its leading NAME=value assignments, one per line, value with one layer of outermost
      quotes removed, then a line holding only the 0x1f separator, then the command that follows.
  shell-words.py commands   stdin: a whole command, as typed or with each newline flattened to "; "
      every simple command the shell would run, each as "<dir>" 0x1f "<text>" 0x1e, where <dir>
      is the directory the cd commands before it have moved its shell to (empty for none). The
      reader behind lib/push-scope.sh's questions about a push (claude-config#1017); see commands().
  shell-words.py ways-untried ['<folder>']   stdin: a whole command
      `untried` where the command, read from that folder, holds more words that read two ways (a
      zsh `=(...)`, `<(...)` or `>(...)` inside a `${...}` word or as an assignment's value) than
      every reading of them is made for, so a reading of it was left out, else `tried`, exit 0
      either way (claude-config#5403); see every_command() and _read_the_other_ways().
  shell-words.py read       stdin: a whole command
      the commands reading with everything the hooks ask of each command beside it, so one python
      start answers them all (claude-config#1040). Each record is "<dir>" 0x1c "<text>" 0x1c
      "<its words, 0x1f between them>" 0x1c "<its git -C directory>" 0x1c "<1 when the text read
      on its own is exactly this one command, else 0>" 0x1c "<the command from its name on, past
      leading reserved words and assignments>" 0x1c "<those assignments, one per line>" 0x1c "<the
      gh or git subcommand it runs, tool_field: tool 0x1d sub 0x1d act 0x1d words, else git's name
      in capitals, capitals_field, else rtk's own subcommand, rtk_field, each in the same shape,
      or empty>" 0x1c "<the wrapper, `bash -c`, `eval` or
      `env -S`, when it hands a string to a shell or eval, with 0x1d and why after it when that string
      cannot be read; `direct` or `source` with 0x1d and why, for a script file run by its path or
      sourced, which hands no string (claude-config#1623); else empty>" 0x1c "<the place of its
      own name among its words, counted from 0, or empty when none can be given, name_place>"
      and, only for a command that has one, 0x1c "<the folder change it makes that the reading
      does not follow, folder_moves>" (claude-config#5300),
      0x1e, the commands a wrapper runs being records of their own right
      after it (claude-config#1478), and so are the commands of a heredoc a shell reads its commands
      from, after that shell's record, which keeps its reason (claude-config#4497), and those of
      every other text the line itself hands a shell or a script file it runs: a pipe from echo,
      printf, cat or tee, a group or a subshell, a here string, a process substitution, and a
      file the line writes and then runs or sources (claude-config#4507, see _Fed). Exit 3 as
      commands, and for such a text only the crude cut can read or one made as the line runs (a
      filter's output); see read(), read_crudely(), command_rest(), gh_path(), git_path(),
      rtk_field() and wrapped().
  shell-words.py read-lists <first record> <reading> bytes|characters [places ['<lengths>']]   stdin: a whole command
      the read reading, a list to a field in place of a record to a command (claude-config#5714).
  shell-words.py read-each <how many>   stdin: that many whole commands, each ended by 0x1e
      each command's read reading, in one python start. Printed first, ended by 0x1e, is one word
      for each command, a space between: x where its reading raised, else "<exit code>:<pieces>",
      the code the read mode would exit with for it and how many 0x1e its reading holds; the
      readings follow in order, each as read prints it. Exit 64 when how many is not a number,
      and 65, printing nothing, when the commands are not as many as said (one holds a 0x1e).
  shell-words.py bare-each <how many>   stdin: that many commands, each ended by 0x1e
      each command as the bare mode gives it, in one python start. Printed first, ended by 0x1e,
      is one word for each command, a space between: b, or x where baring it raised; the bared
      commands follow in order, each ended by 0x1e, the line breaks at its end left off. Exits
      64 and 65 as read-each.
  shell-words.py flatten   stdin: a hook payload, the JSON Claude Code sends
      its command as lib/push-scope.sh's segmented mode hands it to a hook: each backslash and line
      break the shell removes taken out, then each line break left written as "; ", then 0x1f and
      the payload's cwd. Exit 4, printing nothing, when the command holds no backslash and line
      break or the payload is not one this reads (claude-config#3470); see flattened().
  shell-words.py second     stdin: a hook payload
      what that flattened form still hides, as a text of its own in the same shape: each heredoc's
      body moved up to follow the command that opens it where a command stands after the opener
      on its line, and a wrapper's single quoted string and backquotes written as the shell that
      reads them reads them. Exit 4, printing nothing, when there is none (claude-config#3739);
      see second_reading(). Exit 5, with OPENER_LINE_LIMIT alone on standard error, when one
      line holds more commands after its openers than that many rounds of rewrites settle.
  shell-words.py tool       stdin: one command
      the gh or git subcommand it runs, as gh and git themselves find it past the options written in
      front (tool_field), else git's name in capitals (capitals_field, claude-config#5456), else
      rtk's own subcommand (rtk_field, claude-config#1468), or nothing when it runs none of them,
      exit 0 either way (claude-config#1188).
  shell-words.py words      stdin: one command
      its words as the shell reads them, quotes removed, joined by 0x1f, past any leading reserved
      word (then, do, else, ...), so the first word is the command's own; see command_words().
  shell-words.py gitdir     stdin: one command
      the directory its `git -C` options name, several composed as git composes them, or nothing
      when it is not git or names no -C, past reserved words, assignments, rtk, env and sudo; see
      git_dir().
  shell-words.py heredoc-markers   stdin: a whole file
      each heredoc it opens, read a line at a time as heredoc_openers reads one, printed as
      "<line number>" TAB "<end marker>", one per line, so a scan written in awk reads markers as
      this file does (claude-config#2080); see heredoc_openers().
  shell-words.py bare       stdin: one command
      the command with the contents of every $( ) and backquote substitution taken out, so a caller
      can ask what it runs itself rather than inside them (claude-config#1062); see bare().
  shell-words.py plain      stdin: a whole command
      the command with each word cut by quoting written plain, as the shells run it, so `g\\it`
      and `"g"it` each read git, for a hook that asks a command's text for a name before it asks
      a reading (claude-config#5179); see quoting_off().
  shell-words.py dollar-word '<word>' ['<the word in front of it>']   stdin: one command
      what the last word of the command that the words mode gives as <word> was typed as, each
      dollar quote in it read as the shells read it (`$30` of `--interval $'30'` is 30), or
      nothing where the command holds no dollar quote or no such word, for a hook that judges
      one flag's value (claude-config#5179); see dollar_words().
  shell-words.py data-set-aside '<path>[ <subcommand>]'...   stdin: a whole command
      the command with each declared call in it replaced by `:`, exit 0, or nothing, exit 1, when
      none stands in it. A declared call is a pipeline of the command itself that is exactly `bash
      <path> [<subcommand>] <words>`, or `<path> [<subcommand>] <words>` with the script run by its
      path (claude-config#1623), for one of the declared entries (path under ~/), with nothing in
      front but GH_TOKEN=$(gh auth token -u <login>) and nothing behind but 2>&1 and pipes into
      grep, head, tail or cut, git, gh and rtk only inside arguments quoted whole (claude-config
      #1574, #1610), standing beside the command's other pipelines (#1492). The reader
      check-wrapped-commands.sh asks before refusing a script file; see data_set_aside().

The context stack: " ' ` quotes, $( and ${ substitutions, and plain ( inside a substitution.
Inside a substitution quotes open afresh, so X="$(a "b c")" is one word.
"""
import bisect
import functools
import os
import posixpath
import re
import shlex
import _thread
import io
import json
import sys


def is_name(word):
    return bool(word) and (word[0].isalpha() or word[0] == "_") and all(ch.isalnum() or ch == "_" for ch in word)


def join_continuations(s):
    """s with every backslash newline the shell removes taken out: one outside single quotes is a line
    continuation, gone before the words are read, and inside single quotes it is two characters the
    shell keeps. shlex reads it as an escaped newline, a word of its own, so a command continued that
    way had a newline for its first word and its assignments left in front (claude-config#2447)."""
    if "\\\n" not in s:
        return s
    return _joined(s)


@functools.lru_cache(maxsize=4096)
def _joined(s):
    """join_continuations for a text holding a backslash newline, worked out once for each text: the
    Slack drafts gate asked for 165,000 joins of 35,000 texts judging the claude-sync suite, most of
    them commands continued over several lines, read a character at a time (claude-config#2918)."""
    out, i, n, quote = [], 0, len(s), ""
    while i < n:
        c = s[i]
        if quote == "'":
            if c == "'":
                quote = ""
            out.append(c)
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            if s[i + 1] == "\n":
                i += 2
                continue
            out.append(s[i:i + 2])
            i += 2
            continue
        if c == "'" and quote != '"':
            quote = "'"
        elif c == '"':
            quote = "" if quote == '"' else '"'
        out.append(c)
        i += 1
    return "".join(out)


# What shlex.split(text, posix=True) makes of a text holding no quote and no backslash: shlex then
# only ends a word at its whitespace, which is these four characters and no others.
SHLEX_PLAIN_WORD = re.compile(r"[^ \t\r\n]+")


def shell_split(text):
    """shlex.split(text, posix=True), raising as it does. Most commands hold no quote and no
    backslash, the only characters shlex reads as other than a word's own, and their words are the
    runs between its whitespace: found by one regular expression, where shlex reads one character
    at a time, and judging the claude-sync suite asked for 48,000 splits (claude-config#2918)."""
    if "'" in text or '"' in text or "\\" in text:
        return shlex_quoted_split(text)
    return SHLEX_PLAIN_WORD.findall(text)


# One piece of a word as shlex.split(posix=True) reads it: a run of plain characters, a single quoted
# string (all of it literal), a double quoted one (a backslash in it escapes only " and itself) or a
# backslash and the character after it; or the whitespace between words.
SHLEX_PIECE = re.compile(r"""([^ \t\r\n'"\\]+)|'([^']*)'|"((?:[^"\\]|\\[\s\S])*)"|\\([\s\S])|([ \t\r\n]+)""")
SHLEX_DQ_ESCAPE = re.compile(r'\\([\\"])')


def shlex_quoted_split(text):
    """shlex.split(text, posix=True), answering and raising as it does, for a text holding a quote or a
    backslash: read a piece at a time by SHLEX_PIECE, where shlex reads a character at a time through
    four method calls, the third of a judgement of the claude-sync suite in shell_split's 28,000 splits
    (claude-config#2918). A quote never closed or a backslash ending the text is left to shlex, so it
    raises what shlex raises."""
    return _quoted_split(text, None)


def split_as_written(text):
    if "'" not in text and '"' not in text and "\\" not in text:
        words = SHLEX_PLAIN_WORD.findall(text)
        return words, [len(w) for w in words]
    bare = []
    words = _quoted_split(text, bare)
    return words, bare if len(bare) == len(words) else None


def _quoted_split(text, bare):
    words, word, quoted, at, n = [], [], False, 0, len(text)
    match = SHLEX_PIECE.match
    while at < n:
        m = match(text, at)
        if m is None:
            if bare is not None:
                del bare[:]
            return shlex_split(text)
        at = m.end()
        plain, single, double, escaped, space = m.groups()
        if space is not None:
            if word or quoted:
                words.append("".join(word))
            word, quoted = [], False
        elif plain is not None:
            if bare is not None and not word:
                bare.append(len(plain))
            word.append(plain)
        else:
            if bare is not None and not word:
                bare.append(0)
            if escaped is not None:
                word.append(escaped)
            elif single is not None:
                word.append(single)
                quoted = True
            else:
                word.append(SHLEX_DQ_ESCAPE.sub(r"\1", double) if "\\" in double else double)
                quoted = True
    if word or quoted:
        words.append("".join(word))
    return words


SUBSCRIPTED_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\[")
SUBSCRIPTED_WORD = re.compile(r"(?:^|(?<=[\s;&|(){}!]))[A-Za-z_][A-Za-z0-9_]*\[")
CLOSER_BEFORE_WORDS = re.compile(r"(?:\s*(?:\}|fi|done|esac)(?=\s))+")
CLOSER_FIRST = re.compile(r"(?:(?:\}|fi|done|esac)[ \t]+)+(?![\s(])(?!always(?:\s|\Z))")
SCAN_OF_SUBSCRIPTS_PER_CHARACTER_READ = 4
_FURTHER = _thread._local()


class _past_subscripted_settings_and_closers:

    def __init__(self, further=True):
        self.further = further and not ADDS_NAME

    def __enter__(self):
        self.was = getattr(_FURTHER, "on", False)
        _FURTHER.on = self.further

    def __exit__(self, *raised):
        _FURTHER.on = self.was


def _subscript_end(text_and_one_more, at, n):
    probe, depth, i = text_and_one_more, 0, at
    while i < n:
        c = probe[i]
        if c == "\\":
            i += 2
        elif c in "'\"`(" or (c == "$" and probe[i + 1] in "'{"):
            i = _past(probe, i)
            if i > n:
                return -1
        elif c == "[":
            depth += 1
            i += 1
        elif c == "]":
            depth -= 1
            i += 1
            if not depth:
                return i
        else:
            i += 1
    return -1


def _subscripted_equals(s):
    m = SUBSCRIPTED_NAME.match(s)
    if not m:
        return -1
    end = _subscript_end(s + "\n", m.end() - 1, len(s))
    if end < 0:
        return -1
    if s.startswith("=", end):
        return end
    return end + 1 if s.startswith("+=", end) else -1


BAR_THAT_ENDS_A_REDIRECTION = re.compile(r">&?\|")


def _bar_ends_a_redirection(s, at):
    i = at - 2 if s[at - 1:at] == "&" else at - 1
    if i < 0 or s[i] != ">":
        return False
    escapes = 0
    while i > escapes and s[i - 1 - escapes] == "\\":
        escapes += 1
    return not escapes % 2


def _past_closer(s):
    m = CLOSER_FIRST.match(s)
    return s[m.end():] if m else s


def split(s, limit=None):
    """(the leading NAME=value assignments of s, the text after them); at most limit of them when
    limit is given, so past_redirects can read one redirection's target as one value.

    NAME+=value is one too, kept as written: the shell adds the value to what the name holds and
    runs the command after it all the same, so read as the command's name it hid that command
    from every reader (claude-config#4873). A caller that asked for such a word as the command's
    name (ADDS_NAME) gets the text from the first one on as the text after the assignments."""
    assigns = []
    s = join_continuations(s).lstrip()
    while limit is None or len(assigns) < limit:
        eq = s.find("=")
        adds = eq > 0 and s[eq - 1] == "+"
        if eq <= 0 or (adds and ADDS_NAME) or not is_name(s[:eq - 1] if adds else s[:eq]):
            eq = _subscripted_equals(s) if eq > 0 and getattr(_FURTHER, "on", False) else -1
            if eq < 0:
                break
        name, i, n, val, stack = s[:eq], eq + 1, len(s), [], []
        while i < n:
            c = s[i]
            nx = s[i + 1] if i + 1 < n else ""
            top = stack[-1] if stack else ""
            if top == "'":
                if c == "'":
                    stack.pop()
                    if stack:
                        val.append(c)
                else:
                    val.append(c)
                i += 1
                continue
            if c == "\\" and i + 1 < n:
                # Escaped: never opens, closes or ends anything. At the top level, or directly
                # inside the outermost double quote, the shell drops the backslash itself.
                val.append(nx if (not stack or stack == ['"']) else c + nx)
                i += 2
                continue
            if c == '"':
                if top == '"':
                    stack.pop()
                    if stack:
                        val.append(c)
                else:
                    if stack:
                        val.append(c)
                    stack.append(c)
            elif c == "'":
                if top == '"':
                    val.append(c)
                else:
                    if stack:
                        val.append(c)
                    stack.append(c)
            elif c == "`":
                if top == "`":
                    stack.pop()
                else:
                    stack.append(c)
                val.append(c)
            elif c == "$" and nx in ("(", "{"):
                stack.append(nx)
                val.append(c + nx)
                i += 2
                continue
            elif c == "(":
                if top != '"':
                    stack.append(c)
                val.append(c)
            elif c == ")":
                if top == "(":
                    stack.pop()
                val.append(c)
            elif c == "}":
                if top == "{":
                    stack.pop()
                val.append(c)
            elif c in " \t":
                if not stack:
                    break
                val.append(c)
            else:
                val.append(c)
            i += 1
        assigns.append(name + "=" + "".join(val))
        s = s[i:].lstrip()
    return assigns, s


# ---- commands: every simple command a whole command runs, and the directory it runs in ----
#
# Written for claude-config#1017. lib/push-scope.sh asked two questions of a command with two
# readers: which segments are commands (an inline scanner that knew quotes and heredocs but not
# comments, $'...' strings, or that quotes open afresh inside "$( )"), and where a cd moves to (a
# tokenizer that stopped at the first token it could not read and took the FIRST cd it met). So a cd
# after a heredoc holding an apostrophe was never seen, a cd in a heredoc body was, a first cd beat a
# later one, a cd in a subshell that had closed still counted, and a push verb sitting in a comment
# or a $'...' string read as a push. One reading answers both now.
#
# The frames: the top level, a subshell ( ), a command substitution $( ) and a backtick hold
# COMMANDS, and only in those does a separator end one, a heredoc open, or a # start a comment.
# Quotes, $'...', ${ }, $(( )) and a plain ( ) that is not a subshell (a function's, an array's) hold
# text. Each command frame keeps the directory its shell is in, copied from the shell that opened it,
# and dropped when it closes, which is the shell's own rule: a cd inside ( ) or $( ) ends with it.
#
# A process substitution, <( ), >( ) or zsh's =( ), holds commands too (claude-config#3213): the
# shell runs them, in a shell of their own, wherever it expands the word they are written in. Until
# then it was read as a plain ( ), so `cat <(bash post.sh)` gave no command for the bash and nothing
# that reads commands through here judged it. Measured 2026-11-18 (bash 3.2.57, zsh 5.9): <( and >(
# run anywhere outside quotes in a command's words, mid word and after an escaped backslash too, in
# an array's words, and in bash in the word of an unquoted ${NAME:-word}; =( runs only at the start
# of a word; inside quotes each is text. One read where the shell runs none (an escaped <, a test's
# comparison) only gives a command more than are there, the direction a gate needs.
RESERVED = {"!", "{", "if", "then", "else", "elif", "do", "while", "until", "time"}
# coproc starts the command after it beside the shell, in a shell of its own. Every caller has it
# passed over to reach that command's name, as the words above are, with `repeat` and its count
# and zsh's short forms (ZSH_PAST, claude-config#4597), since the shell runs the command behind
# them, and a gate that asks for a command by its name has to be given that name. A cd
# behind coproc moves no later command either way.
# A caller that judges these words itself asks for them as the command's name. The Slack drafts
# gate does, by the asking it makes for the modifiers (the comment on ZSH_MODIFIERS below): it
# judges what stands behind them with its own code (claude-config#4049).
# A caller asks in its own call, never through the environment: with --coproc=name as the first
# argument when this file is run (--coproc=past says the reading every caller gets out loud, and
# holds whatever else is asked; either is taken off the arguments here, as is --modifiers=name),
# or by setting COPROC_PAST = False on the module before its code runs when it is loaded
# (COPROC_PAST = True is --coproc=past). A variable would reach every program that loads this
# file from whatever a session's environment held, and a cached judgement is keyed on none it
# does not know.
# bash reads one word between coproc and a compound command as the coprocess's name
# (`coproc P { git push; }`), so that word is passed over too: the text from the name up to what
# opens the compound. Before a simple command the word is the command's own name.
STAYS_IN_SHELL = frozenset(RESERVED)
_ASKED = set()
while __name__ == "__main__" and sys.argv[1:2] and sys.argv[1] in ("--coproc=past", "--coproc=name", "--modifiers=name"):
    _ASKED.add(sys.argv.pop(1))
_MODIFIERS_NAMED = "--modifiers=name" in _ASKED or globals().get("MODIFIERS_NAME") is True
_COPROC_NAMED = "--coproc=name" in _ASKED or globals().get("COPROC_PAST") is False or _MODIFIERS_NAMED
if "--coproc=past" in _ASKED or globals().get("COPROC_PAST") is True or not _COPROC_NAMED:
    RESERVED.add("coproc")
# zsh's precommand modifiers (zshmisc, "Precommand Modifiers"). Each runs the command after it,
# and a session's commands run in zsh, so a reading that stops at one of these words takes the
# word for the command's name and never sees the command. Every such word belongs in this one
# tuple: a reading that needs the modifiers takes them from here, so that a word added here is
# read by all of them at once.
# Every caller has them passed over to reach the command's name, as command and exec always were
# (MODIFIERS_PAST, claude-config#4526): bash runs `builtin command git push` and zsh `noglob git
# push`, and read as a command named builtin or noglob the push was judged by no gate that asks
# for a command by its name. A caller that judges these words itself asks for them as the
# command's name, in its own call as coproc is asked for: --modifiers=name among the first
# arguments when this file is run, or MODIFIERS_NAME = True on the module before its code runs.
# The Slack drafts gate asks: it refuses a program it does not know, so passing a word over there
# would let through what it refuses today, and its own reading of these words is
# claude-config#4049. A caller that asks for the modifiers as names is answered with coproc,
# repeat and zsh's short forms as names too, because reading those needs the modifiers passed
# over; one told that coproc is passed over has the modifiers passed over whatever else it asks.
# ZSH_IN_SHELL names the modifiers that leave the command after them running in the shell itself,
# so a cd behind one moves the commands after it, and a cd behind any other moves none. Its words
# are written out because the tuple's order means nothing, and each must also be in
# ZSH_MODIFIERS. A word belongs in it only when zsh, handed `true; WORD cd /usr; pwd`, prints
# /usr.
ZSH_MODIFIERS = ("-", "builtin", "nocorrect", "noglob", "command", "exec")
ZSH_IN_SHELL = frozenset(("-", "builtin", "nocorrect", "noglob"))
ZSH_PAST = "coproc" in RESERVED
MODIFIERS_PAST = ZSH_PAST or not _MODIFIERS_NAMED
COPROC_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\s+(?=[{(]|\[\[|(?:if|while|until|for|case|select)(?:\s|$))")


COPROC_OPENS = {"{", "[[", "if", "while", "until", "for", "case", "select"}


def past_coproc_name(words, opener_next=False):
    """words without the name bash reads between a coproc and a compound command. A word is that
    name when it stands straight after coproc and before a word that opens a compound, or, with
    opener_next, as the last of the words a caller holds from before a compound's parenthesis."""
    if "coproc" not in RESERVED:
        return words
    kept = []
    for k, w in enumerate(words):
        named = k and words[k - 1] == "coproc" and w not in RESERVED and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", w)
        opens = opener_next if k + 1 == len(words) else words[k + 1] in COPROC_OPENS
        if not (named and opens):
            kept.append(w)
    return kept


COMMAND_FRAMES = {"top", "sub", "subst", "tick", "proc"}
# What may stand before the = of zsh's =( ), which is one only at the start of a word.
PROC_WORD_START = " \t\n;&|("
SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD = frozenset("<>")
ZSH_FILE_WORD_IN_AN_ASSIGNMENT = "=="
SUBSTITUTIONS_ZSH_READS_AS_COMMANDS = frozenset(("=", ZSH_FILE_WORD_IN_AN_ASSIGNMENT))
NO_SUBSTITUTION_READ_AS_COMMANDS = frozenset()
READINGS_A_SHELL_MAY_MAKE = (SUBSTITUTIONS_ZSH_READS_AS_COMMANDS, NO_SUBSTITUTION_READ_AS_COMMANDS)
WAYS_READ_AT_MOST = 32
CHARACTERS_READ_AGAIN_AT_MOST = 400000
READINGS_OF_A_LINE_ONE_WAY_TAKES = 4
MORE_WAYS_THAN_ARE_READ = "more"
PLACES_READ_INSIDE_ONE_ANOTHER = 5
# For each frame commands() reads as quoted text: (whether a character changes the reading there, a
# search for the next one that does). Single quotes end only at a quote. Double quotes end at a quote
# and hold a backslash, a $ (a substitution, an arithmetic or a parameter) and a backquote. An
# unquoted heredoc body holds the same but its quotes are only text (claude-config#2053, #2918).
QUOTED_STOPS = {
    "'": ("'".__eq__, re.compile(r"'").search),
    '"': (frozenset('"\\$`').__contains__, re.compile(r'["\\$`]').search),
    "hd": (frozenset("\\$`").__contains__, re.compile(r"[\\$`]").search),
}


def _stops(chars):
    """(whether a character is one of chars, a search for the next one), as a QUOTED_STOPS entry."""
    return frozenset(chars).__contains__, re.compile("[" + re.escape(chars) + "]").search


# Every other frame reads most of its characters the same way, as one more character of its text, and
# changes the reading only at these (commands()'s loop, branch by branch): in a frame holding commands,
# a backslash, a quote ($' and $" too, at the $), a $ form, a backquote, a # that may start a comment,
# a << or <<<, a separator (; & | and the line break, whose first character is the ; of the flattened
# form's "; ") and a parenthesis; in ${ } its } and a ( that may open a process substitution
# (claude-config#3213) as well as those it shares with quoted text; in $(( ))
# and a plain ( ) the parentheses, and a # in an array's. $'...' ends at its quote and holds backslash
# escapes. The reader goes straight to the next of them, as it does in quoted text: stepping one
# character at a time through commands was most of the reader's time judging the claude-sync suite,
# 2.8 million characters with claude-sync (claude-config#2918).
_HOLDS_TEXT = "\\'\"$`"
FRAME_STOPS = dict(QUOTED_STOPS, ansi=_stops("'\\"), param=_stops("}(" + _HOLDS_TEXT),
                   arith=_stops("()" + _HOLDS_TEXT), paren=_stops("#()" + _HOLDS_TEXT),
                   **{k: _stops("#<|&;()\n" + ("{}" if ZSH_PAST else "") + _HOLDS_TEXT) for k in COMMAND_FRAMES})
# A heredoc's opener up to its end marker word: <<, or <<- which strips leading tabs, and blanks.
HEREDOC_START = re.compile(r"<<(-?)[ \t]*")
# What ends the end marker word, as the shell reads a word.
HEREDOC_WORD_END = set(" \t\n;&|<>()")
# How an end marker word starts for a reader that follows no arithmetic: a letter or underscore,
# either one after a backslash, or a quote, $' and $" included. The limit mod-kit's hooks/commands.ts
# keeps for the same reason (claude-config#2073), so `$((1<<2))` opens no heredoc there or here.
MARKER_START = re.compile(r"""\\?[A-Za-z_]|\$?['"]""")
# What a backslash and the character after it stand for in a dollar quote ($'...') that is an end
# marker, where bash 3.2 and zsh 5.9, the shells a Bash call runs in, read it alike
# (claude-config#3566): the escapes named here, and a character from 2 to 126 written as one or two
# hex digits after an x or as one to three octal digits. Measured 2026-11-24 with texts that only
# print, each as a -c text, a file and an eval: every escape named here, and all 250 markers that
# spell a character from 2 to 126 as two hex digits or three octal ones. ksh 93u+ read the named
# escapes and the octal ones the same way but for the line break (it ends the body at the two lines
# the marker spells, the others at no line), and reads a third hex digit where the other two stop
# at two. Any other backslash stays as written, because the two do not agree on it: a letter that
# is no escape (bash keeps the backslash, zsh drops it), a u or a c, a $, an x with no digit, and
# the characters 0, 1 and 127 and those past it. lib/heredoc-markers.json holds one marker of each
# kind with the line every shell ends the body at.
ANSI_ESCAPES = {"\\": "\\", "'": "'", '"': '"', "?": "?", "a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b",
                "f": "\f", "n": "\n", "r": "\r", "t": "\t", "v": "\v"}
ANSI_ESCAPE = re.compile(r"\\(?:x([0-9A-Fa-f]{1,2})|([0-7]{1,3})|(.))", re.S)
# A word that sets a name, written NAME=value or NAME+=value: the shell runs the command behind
# either, so a reader that passes over the one passes over the other, as split() does.
#
# A caller whose verdicts rest on NAME+=value being read as the command's name asks for that
# reading, on the module before its code runs, as MODIFIERS_NAME is asked for (claude-config#4873):
# ADDS_NAME = True, and every such word is the command's name. The Slack drafts gate asks for it:
# read as a program it does not know, such a word has it refuse lines that pass with the word
# read as a setting.
ADDS_NAME = globals().get("ADDS_NAME")
if ADDS_NAME not in (None, True):
    raise ValueError("ADDS_NAME is asked for as True, not %r" % (ADDS_NAME,))
SETS_OR_ADDS = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\+?=")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=") if ADDS_NAME else SETS_OR_ADDS

# A case command's head up to its `in`, past any reserved words before it, and an esac ending one
# (claude-config#2074): a pattern after the `in`, or after a `;;` or `;&`, ends at a `)` that closes
# no subshell, and its `|` joins two patterns rather than piping.
_PREFIX = r"\s*(?:(?:" + "|".join(re.escape(w) for w in sorted(RESERVED)) + r")\s+)*"
CASE_HEAD = re.compile(_PREFIX + r"case\s+\S.*?\s+in(?=[\s(]|$)", re.S)
CASE_END = re.compile(_PREFIX + r"esac(?=[\s;&|()<>]|$)")
# The name in a function's header written `name()`, as bash 3.2.57 and zsh 5.9 take one: any word
# that holds none of the characters that end a word, quote one, open an expansion or make an
# assignment, and that does not open on the # of a comment (`m+`, `m@x`, `9m`, `a.b`). A narrower
# pattern leaves `m+() ( gh pr merge 7 )` a program named m+() that no gate reads
# (claude-config#5432). A brace is left out, as the header written with the keyword leaves it.
FUNC_NAME = r"[^\s;&|<>(){}$`\"'\\=#][^\s;&|<>(){}$`\"'\\=]*"
# A function's header, `name()` or `function name`, before the { of its body: a ( after that brace
# opens a subshell, the body of `f(){ (` ... `) }` (claude-config#2538).
FUNC_HEADER = re.compile(r"\s*(?:function\s+[^\s(){}]+(?:\s*\(\s*\))?|" + FUNC_NAME + r"\s*\(\s*\))(?=\s*\{)")
# What ends a command, as (how it ended, its width). Two characters are looked up before one, so
# && is never read as a backgrounding & and || never as a pipe.
SEPARATORS = {"&&": ("&&", 2), "||": ("||", 2), "|&": ("|", 2), ";;": (";", 2),
              "|": ("|", 1), ";": (";", 1), "\n": (";", 1)}


class Unreadable(Exception):
    """Something opened and never closed, so this reading cannot be trusted.

    at is where in the command the outermost quote still open at the end was opened, None when what
    is open is not a quote (a substitution, a group), so a caller can say which quote and where.
    """

    def __init__(self, at=None):
        super().__init__()
        self.at = at


def _ansi_escape(m):
    """What one backslash escape in a dollar quote stands for (ANSI_ESCAPES), or the escape as written."""
    if m.group(3) is not None:
        return ANSI_ESCAPES.get(m.group(3), m.group())
    value = int(m.group(1), 16) if m.group(1) else int(m.group(2), 8)
    return chr(value) if 2 <= value <= 126 else m.group()


def heredoc_opener(s, i, marker_start=False, joins=None, doubts=None, one_line=False):
    """The heredoc opened at s[i] ("<<"), as (marker, strip_tabs, quoted, end), or None.

    The marker is the word after the opener with its quotes removed, as the shell compares it with
    each body line; quoted says whether ANY part of it was quoted, by quotes or a backslash, whole
    (`'EOF'`, `"EOF"`, `\\EOF`) or in part (`E"OF"`, `E\\OF`, `$'EOF'`), because then the shell
    expands nothing in the body, and otherwise it expands it and runs every substitution in it
    (claude-config#2053). Measured on this Mac's bash and zsh, 2026-11-01. None when there is no word,
    or a quote in it never closes.

    A dollar quote in the word (`$'...'`) ends at the first quote no backslash escapes, and its
    escapes are read where bash and zsh read them alike (ANSI_ESCAPES, claude-config#3566): after
    `<<$'E\\\\F'`, two backslashes, the marker is E, one backslash and F, the line both end the
    body at, and after `<<$'p\\'6'` it is p'6. The text between the quotes was taken as written
    and the next quote for its end, so the first ended the body at the line with two backslashes,
    every command between those two lines read as body text while both shells ran it, and the
    second was no heredoc at all. That is one reading, for every caller, and it is not every
    shell's. dash knows no dollar quote: the $ is a character of its marker and the quote a plain
    one, so no marker that holds a dollar quote ends the body at the same line in all of bash 3.2,
    bash --posix, sh, dash, zsh, zsh emulating sh and ksh (measured 2026-11-24, each as a -c text,
    a file and an eval; lib/heredoc-markers.json holds the lines, and test-shell-words-heredoc.sh
    runs them against the shells of the machine it is on). bash and zsh differ too on an escape
    that is not in ANSI_ESCAPES, on a dollar double quote (`$"EOF"` is EOF to bash, the reading
    given here as it always was, and $EOF to zsh and dash) and on `$$'EOF'`. So doubts, a list, is
    given where the $ of each dollar quote in the word stands, single or double, and a caller that
    must not take one shell's reading for another's refuses on it: commands() names such a
    heredoc in `unsure` for the caller that asks.

    With marker_start, also None when the word does not start as a marker is written (MARKER_START),
    for a reader that follows neither arithmetic nor, in some, quotes (claude-config#2080).

    joins, a list, is given where each backslash that ends a line stands between the << and the
    end of the word, and the opener is then read as every shell reads it (claude-config#3492,
    review of #3495): such a backslash and its line break join the two lines, before the word, in
    it or inside its double quotes, so they are no part of the marker and quote nothing. After
    `<<E`, a backslash, a line break and `x` the marker is Ex, unquoted, where the reading
    without joins takes the backslash for one quoting the line break and the marker for a quoted
    one that holds it. Measured 2026-11-23 in bash 3.2, bash --posix, sh, dash, zsh and ksh, which
    agree but for a `-` on the line after `<<` and a backslash: bash, sh and dash read <<-
    there, zsh and ksh a marker that starts with the dash, as this does. Without joins the
    reading is the one it always was, for every caller that did not ask.

    With joins and one_line, s is one line of a longer file, and a backslash that is its LAST
    character, between the << and the end of the word, is a join too, to a line the caller was
    not handed (claude-config#3504): a reader given one line of a file at a time is given
    `cat <<E` and a backslash, and every shell joins that line to the next, so the marker is not
    the word this line shows. It is given to joins like any other, also where None is returned
    because no word was read before it (`cat <<` and a backslash). Read as a character of the
    marker, E and a backslash, unquoted, it made a marker no line of a body can be, so a reader
    waiting for that line took the rest of the file for the body. line_opener is this reading
    for such a caller. With joins, marker_start is asked of the word itself, past the joins
    before it.

    Without one_line the last character of s is the end of the text, and a backslash there joins
    nothing, with joins or without: it is a character of the marker, as it always was, and bash
    and zsh run the commands in front of it. commands() reads a whole text, so it does not say
    one_line. When it did take that backslash for a join, a text that ended in `<<E` and a
    backslash was a heredoc named in `unsure`, flattened() gave its plain form for it, and the
    push in front of the heredoc was no push to the push hooks (review of pull request 3797,
    where both shells were run). Double quotes that never close in s are None either way, as
    they always were, whatever s ends in.
    """
    m = HEREDOC_START.match(s, i)
    if not m or s.startswith("<<<", i):
        return None
    if marker_start and joins is None and not MARKER_START.match(s, m.end()):
        return None
    j, n = m.end(), len(s)
    found, dollars = [], []
    if joins is not None:
        # The joins and blanks between the << and its word.
        while j < n:
            if s.startswith("\\\n", j):
                found.append(j)
                j += 2
            elif s[j] in " \t":
                j += 1
            elif s[j] == "\\" and j == n - 1 and one_line:
                found.append(j)
                j += 1
            else:
                break
        if j == n and found and found[-1] == n - 1:
            joins.extend(found)
            return None
        if marker_start and not MARKER_START.match(s, j):
            return None
    start = j
    word, quoted = [], False
    while j < n and s[j] not in HEREDOC_WORD_END:
        c = s[j]
        if c == "\\" and joins is not None and s.startswith("\n", j + 1):
            found.append(j)
            j += 2
        elif c == "\\" and joins is not None and one_line and j == n - 1:
            found.append(j)
            j += 1
        elif c == "\\" and j + 1 < n:
            word.append(s[j + 1])
            quoted = True
            j += 2
        elif c == "$" and s.startswith("$'", j):
            dollars.append(j)
            j += 2
            k = j
            while k < n and s[k] != "'":
                k += 2 if s[k] == "\\" else 1
            if k >= n:
                return None
            word.append(ANSI_ESCAPE.sub(_ansi_escape, s[j:k]))
            quoted = True
            j = k + 1
        elif c == "'":
            j += 1
            k = s.find("'", j)
            if k < 0:
                return None
            word.append(s[j:k])
            quoted = True
            j = k + 1
        elif c == '"' or (c == "$" and s.startswith('$"', j)):
            if c == "$":
                dollars.append(j)
            j += 2 if c == "$" else 1
            k = j
            while k < n and s[k] != '"':
                k += 2 if s[k] == "\\" else 1
            if k >= n:
                return None
            if joins is None:
                word.append(re.sub(r'\\([\\"$`])', r"\1", s[j:k]))
            else:
                # Read a pair at a time, so a backslash that another one quotes joins nothing.
                for q in re.finditer(r'\\([\\"$`\n])|[^\\]+|\\', s[j:k]):
                    if q.group(1) == "\n":
                        found.append(j + q.start())
                    else:
                        word.append(q.group(1) or q.group())
            quoted = True
            j = k + 1
        else:
            word.append(c)
            j += 1
    if j == start:
        return None
    if joins is not None:
        joins.extend(found)
    if doubts is not None:
        doubts.extend(dollars)
    return "".join(word), m.group(1) == "-", quoted, j


def line_opener(line, i, marker_start=False, cut=None):
    """heredoc_opener(line, i) for a reader handed a file one line at a time, or None where the
    opener's line ends in a backslash before the end of its marker word (claude-config#3504).

    Every shell joins such a line to the next (bash 3.2, sh, dash, zsh and ksh, measured
    2026-11-23 and again 2026-11-26), so the marker is the joined word, most of which is on a line
    this caller was not handed: after `cat <<E`, a backslash, and a next line `x`, the body ends
    at the line Ex. Read from the one line the marker was E and a backslash, which no line is, so
    a reader waiting for it took everything after for the body and read no code there. No
    heredoc is given for it, so the lines after are read as code, as lib/shell_code_lines.py
    reads them (its unsure_heredocs names the heredoc): a scan that looks at a line no shell runs
    costs a second look, and one that skips a line a shell runs has missed what it was written
    to find. cut, a list, is given (i, len(line)) for it. A << with nothing but a backslash
    after it on its line is cut as well, whether the next line holds a marker or the rest of an
    arithmetic shift, since the line cannot say which.

    Handed a text that holds the next line, the opener is read as the shells read it, the two
    lines joined (heredoc_opener's joins), and nothing is cut unless the text itself ends at such
    a backslash.
    """
    joins = []
    op = heredoc_opener(line, i, marker_start=marker_start, joins=joins, one_line=True)
    if joins and joins[-1] == len(line) - 1:
        if cut is not None:
            cut.append((i, len(line)))
        return None
    return op


def heredoc_openers(line, marker_start=True, cut=None):
    """Each heredoc a line opens, read on its own without following its quotes, as (start, marker,
    strip_tabs, quoted, end), start at its << and the rest as heredoc_opener gives them.

    An opener whose line ends in a backslash before the end of its marker word is not given: its
    marker is not the word the line shows (line_opener, claude-config#3504). cut, a list, is
    given its (start, end of the line), for a caller that says so. Its word runs to the end of
    the line, so nothing follows it there. A << before double quotes that never close on the line
    is no opener and no cut, as it never was, whatever the line ends in, and the scan goes on
    past it: the scan follows no quotes, so that << is as often inside a string, and the opener
    after it is real (review of pull request 3797).

    For the whole tree scans that read a file a line at a time and need only where a heredoc's body
    begins and what ends it (claude-config#2080). Such a scan cannot tell a << in a string or in
    arithmetic from one opening a heredoc, so a word is taken only where it starts as a marker is
    written (marker_start): `$((1<<2))` and `grep -c '1<<2'` open nothing, and neither does the
    << of a here string. The cost is a heredoc whose marker starts with a digit, which bash accepts
    and no file here uses.

    With marker_start False every << with a word after it is taken, a here string still apart, for
    a reader that must not miss a heredoc and can afford to count one that is not there: a gate
    refusing a text it cannot follow (claude-config#2641). The text can then be a whole script,
    and is read as one: an opener is given as the shells read it, a backslash and line break in
    it joined (heredoc_opener's joins), the last character of the text is its end, where a
    backslash joins nothing, and nothing is cut. Beside those, every opener the reading without
    joins takes at a << the joined reading did not, which is what this gave before it joined
    anything: after `<<`, a backslash and a line break, the quoted words `'a <<E b'` are one
    marker read joined, and read unjoined the << inside them opens an unquoted heredoc. So a
    caller asking whether any heredoc of the text is unquoted is never told less than it was
    (review of pull request 3797).
    """
    def scan(read):
        out, i = [], 0
        while True:
            i = line.find("<<", i)
            if i < 0:
                return out
            if line.startswith("<<<", i):
                i += 3
                continue
            cuts = []
            op = read(i, cuts)
            if cuts:
                if cut is not None:
                    cut.extend(cuts)
                return out
            if op is None:
                i += 2
                continue
            out.append((i,) + op)
            i = op[3]

    if marker_start:
        return scan(lambda i, cuts: line_opener(line, i, marker_start=True, cut=cuts))
    joined = scan(lambda i, cuts: heredoc_opener(line, i, joins=[]))
    taken = {op[0] for op in joined}
    return sorted(joined + [op for op in scan(lambda i, cuts: heredoc_opener(line, i)) if op[0] not in taken])


# The second characters that make one operator with a first when a backslash and a line break
# stand between the two (split_operator, claude-config#3504): $( ${ and $', the )) that closes
# arithmetic, and what commands() reads as an operator between commands, which are the
# separators (&& || ;; ;& |&), the redirections (<< <& <> >> >& >| &>), a process substitution's
# <( >( and =(, and the (( of an arithmetic command or a $(( )).
SPLIT_SECOND_CHARS = {"$": "({'", ")": ")", "&": "&>", "|": "|&", ";": ";&", "<": "<(&>", ">": ">(&|",
                      "=": "(", "(": "("}


def _split(s, at):
    """(the two characters, where the second is) of the operator split at s[at], or None."""
    k = at + 1
    while s.startswith("\\", k):
        k += 1
    if k == at + 1 or not s.startswith("\n", k):
        return None
    k += 1
    while s.startswith("\\\n", k):
        k += 2
    first, second = s[at:at + 1], s[k:k + 1]
    if not first or not second or second not in SPLIT_SECOND_CHARS.get(first, ""):
        return None
    return first + second, k


def split_operator(s, at):
    """The operator that a backslash and a line break split at s[at], as its two characters, or
    "" where s[at] starts none (claude-config#3504).

    The shell takes a backslash and the line break after it out of a text before it reads words,
    so `$`, the pair and `(` is the `$(` of a command substitution: bash 3.2, sh and dash run its
    command wherever it stands, and zsh and ksh in some places and not in others (zsh outside
    double quotes, both in backquotes). A `<`, the pair and `<E` opens a heredoc in bash, sh and dash, where
    zsh and ksh give a syntax error; a `;`, the pair and `;` ends a case branch in those three.
    Measured 2026-11-26 with texts that only touch a file in a throwaway folder;
    test-shell-words-split-operators.sh runs each against the shells of the machine it is on. The
    shells do not agree, so no one reading of such a text is every shell's, and commands() names
    the operator in `unsure` for a caller that asks, where it stands live: this says only that
    the TEXT at s[at] has the shape, which is what tells such a name from a comment's or a
    heredoc's. More than one pair may stand between the two characters, and so may a line break
    after several backslashes, the form the pair takes inside backquotes, which read a
    backslash first themselves.
    """
    found = _split(s, at)
    return found[0] if found else ""


LEADING_WORDS_READ = 64
CUTS_A_COMMAND = re.compile(r"[;&|\n]")
MOVES_BOTH_SHELLS_BEHIND_A_SETTING = re.compile(r"(?:builtin[ \t]+)?cd(?=\s|\Z)")


def _past_leading(s, words):
    passed = []
    for _ in range(LEADING_WORDS_READ):
        s = s.lstrip()
        first = s.split(None, 1)[:1]
        if not first or first[0] not in words:
            break
        passed.append(first[0])
        s = s[len(first[0]):]
    return passed, s


def _behind_subscripted_settings(text):
    kept, s = _past_leading(text, STAYS_IN_SHELL)
    subscripted = cut_inside = False
    with _past_subscripted_settings_and_closers():
        for _ in range(LEADING_WORDS_READ):
            setting, after = split(s, 1)
            if not setting or not s.endswith(after):
                break
            if _subscripted_equals(s.lstrip()) < 0:
                kept.append(s[:len(s) - len(after)].strip())
            else:
                subscripted = True
                cut_inside = cut_inside or bool(CUTS_A_COMMAND.search(s, 0, len(s) - len(after)))
            s = after
    return (kept, s.lstrip(), cut_inside) if subscripted else None


REDIRECTION_IN_FRONT = re.compile(r"(\d*)(&>>?|>>&|>&|>>|<>|<<<|<<-?|<&|<|>)\|?(.*)\Z", re.S)
A_NAME_IN_THE_SHELLS_FOLDER = re.compile(r"[A-Za-z0-9_.+-]+\Z")
JOINS_OR_CLOSES_A_STANDARD_DESCRIPTOR = re.compile(r"[012-]\Z")
BASH_MOVES_OR_CLOSES_A_DESCRIPTOR_AT_A_DASH = re.compile(r"\A-|-\Z")
MOVES_A_STANDARD_DESCRIPTOR = re.compile(r"[012]-\Z")
BASH_SENDS_TO_A_FILE_WITH_A_JOIN_FROM = ("", "1")


REDIRECTION_BEHIND_A_CD = re.compile(r"\d*[<>]|&>")
A_NUMBER_ZSH_TAKES_FOR_A_WORD_AT_A_REDIRECTION = re.compile(r"\d\d+[<>]")


def _words_as_written(text):
    try:
        return split_as_written(text)
    except ValueError:
        return text.split(), None


def _redirects_a_descriptor_only_bash_reads(words, bare):
    for i, word in enumerate(words):
        number = A_NUMBER_ZSH_TAKES_FOR_A_WORD_AT_A_REDIRECTION.match(word)
        if number and (bare is None or bare[i] >= number.end()):
            return True
    return False


def _past_a_redirection_that_always_opens(words, bare, i):
    opens = REDIRECTION_IN_FRONT.match(words[i])
    if not opens or bare is None or bare[i] < opens.start(3):
        return None
    descriptor, operator, target = opens.groups()
    past = i + 1
    if not target:
        if past >= len(words):
            return None
        target, past = words[past], past + 1
    if operator in ("<&", ">&"):
        if JOINS_OR_CLOSES_A_STANDARD_DESCRIPTOR.match(target):
            return past, None
        if operator == "<&" or descriptor not in BASH_SENDS_TO_A_FILE_WITH_A_JOIN_FROM:
            return None
        if BASH_MOVES_OR_CLOSES_A_DESCRIPTOR_AT_A_DASH.search(target) and not MOVES_A_STANDARD_DESCRIPTOR.match(target):
            return None
    if operator == "<<<" or target == "/dev/null":
        return past, None
    if operator.startswith("<") and operator != "<>":
        return None
    if target in (".", "..") or target.isdigit() or not A_NAME_IN_THE_SHELLS_FOLDER.match(target):
        return None
    return past, target


def _rest_of_a_cd_always_opens(words, bare, start, at_folder, files_written):
    j = start
    while j < len(words):
        if j == at_folder or (j < at_folder and words[j].startswith("-")):
            j += 1
            continue
        opened = _past_a_redirection_that_always_opens(words, bare, j)
        if opened is None:
            return False
        j = opened[0]
        if opened[1] is not None:
            files_written.append(posixpath.normpath(opened[1]))
    return True


def _both_shells_run_a_cd_behind(typed):
    words, bare = _words_as_written(typed)
    if bare is None:
        return False
    met, i = [], 0
    while i < len(words) and words[i] != "cd":
        opened = _past_a_redirection_that_always_opens(words, bare, i)
        if opened is not None:
            met.append(">")
            i = opened[0]
            continue
        word = "=" if ASSIGNMENT.match(words[i]) else words[i]
        if word in STAYS_IN_SHELL:
            if bare[i] < len(word):
                return False
            if set(met) - STAYS_IN_SHELL or (word in ("!", "time") and (word in met or "!" in met)):
                return False
        elif word == "=":
            if "builtin" in met or bare[i] <= words[i].index("="):
                return False
        elif word != "builtin":
            return False
        met.append(word)
        i += 1
    return True


def cd_target(text):
    """The directory a simple command moves to when it is a cd, as the shell reads the word, or None.

    A bare cd goes home. Only a leading tilde is expanded later; a variable stays as written, so
    the caller refuses it rather than guessing what it holds. `cd>/dev/null <dir>` is a cd too
    (spaced, claude-config#3252).

    A descriptor is one digit in zsh and any number in bash, so a redirection with a longer one
    moves bash alone (claude-config#5132). Behind the word cd (`cd sub 10>o`, `cd 10>o sub`) this
    gives the folder bash enters, as it did before that issue: the gates outside this file ask
    this name, and each judges what is run in that folder. In front of the word cd (`10>o cd sub`)
    it gives none, as it did before. So a folder here is not one both shells enter, which is what
    _folder_both_shells_enter gives and this file's own reading asks, and None does not say that
    nothing moves, which is what _moves_a_shell says.
    """
    return _folder_of_a_cd(text, False)


def _folder_both_shells_enter(text):
    """The folder cd_target gives where bash and zsh both enter it, or None: none for a cd with a
    redirection whose descriptor is longer than one digit, which moves bash alone
    (claude-config#5132). Asked through cd_target, so an answer a gate keeps of that is used."""
    folder = cd_target(text)
    if folder is None:
        return None
    written = _words_of_a_cd(text)
    return None if written is None or _redirects_a_descriptor_only_bash_reads(written[1], written[2]) else folder


def _moves_a_shell(text):
    """Whether a simple command is a cd that moves bash or zsh: one cd_target gives a folder for,
    or one it gives none for only because a redirection in front of the cd has a descriptor longer
    than one digit, which moves bash to a folder no reading follows (claude-config#5132)."""
    return _folder_of_a_cd(text, True) is not None


def _words_of_a_cd(text):
    text = spaced(join_continuations(text))
    if "[" in text and not ADDS_NAME:
        behind = _behind_subscripted_settings(text)
        if behind is not None:
            if behind[2] or not MOVES_BOTH_SHELLS_BEHIND_A_SETTING.match(behind[1]):
                return None
            text = " ".join(behind[0] + [behind[1]])
    typed = text
    if ZSH_PAST:
        text = _zsh_in_shell(text)
    return (typed,) + tuple(_words_as_written(text))


def _folder_of_a_cd(text, with_a_descriptor_only_bash_reads_in_front):
    written = _words_of_a_cd(text)
    if written is None:
        return None
    typed, words, bare = written
    i, n = 0, len(words)
    files_written = []
    redirected = False
    while i < n:
        setting = ASSIGNMENT.match(words[i])
        if setting and (bare is None or bare[i] >= setting.end()):
            i += 1
            continue
        if (MODIFIERS_PAST and words[i] in ZSH_IN_SHELL) or (words[i] in STAYS_IN_SHELL and (bare is None or bare[i] >= len(words[i]))):
            i += 1
            continue
        opened = _past_a_redirection_that_always_opens(words, bare, i)
        if opened is None:
            break
        i, redirected = opened[0], True
        if opened[1] is not None:
            files_written.append(posixpath.normpath(opened[1]))
    if i >= n or words[i] != "cd":
        return None
    if not with_a_descriptor_only_bash_reads_in_front and _redirects_a_descriptor_only_bash_reads(
            words[:i], None if bare is None else bare[:i]):
        return None
    if redirected and not _both_shells_run_a_cd_behind(typed):
        return None
    i += 1
    behind_the_cd = i
    while i < n and words[i].startswith("-") and words[i] != "-":
        i += 1
        if words[i - 1] == "--":
            break
    while i < n:
        written = REDIRECTION_BEHIND_A_CD.match(words[i])
        if not written or (bare is not None and bare[i] < written.end()):
            break
        i += 2 if re.fullmatch(r"\d*[<>]+&?|&>>?", words[i]) else 1
    folder = words[i] if i < n else "~"
    if redirected and not _rest_of_a_cd_always_opens(words, bare, behind_the_cd, i, files_written):
        return None
    return None if posixpath.normpath(folder) in files_written else folder


def moved(cwd, old, target):
    """The (directory, OLDPWD) after `cd target` from cwd. An empty cwd is the session's directory.

    `cd -` with no earlier cd in the command goes to an OLDPWD this cannot know, so it stays "-" and
    the caller refuses it rather than judge somewhere else (L75).
    """
    if target == "-":
        return ("-" if old is None else old), cwd
    if target.startswith("~"):
        target = os.path.expanduser(target)
    if target.startswith("/") or not cwd:
        return target, cwd
    return os.path.join(cwd, target), cwd


# ---- where a comment starts: the one rule every reader here asks (claude-config#3464) ----
#
# The shell starts a comment at a # only where a WORD starts. commands() took any # after white
# space, a separator or a parenthesis for one, so it left out the rest of the line where the shell
# read the # inside a word and ran what followed: after a space, a ; or a parenthesis that a
# backslash escapes (`echo a\ #b; cmd`), right after the ) closing a $( ), a <( ) or a $(( )), which
# is still inside its word, and at the start of a line a backslash joined to a word. Measured
# 2026-11-22 against bash 3.2.57 and zsh 5.9 (test-shell-words-comment-start.sh runs the table
# against the shells of the machine it is on): 18 of 120 shapes ran a command the reader left out.
#
# The other mistake hides a command as well: a real comment read as text can open a quote at an
# apostrophe in it, and the string then holds the commands of the lines after. So a reader that
# cannot tell says so and never guesses either way: None from word_starts, and from commands() the
# line named in `unsure`, for a caller that asks. commands() does not change what it reads for a
# caller that does not ask: other gates read through it, and each must decide for itself what such
# a line means. A caller that asks for `unsure` is given the shell's own reading wherever
# word_starts answers False outside backquotes, the # as text and the rest of its line as the
# commands they are (claude-config#3481): there bash, bash --posix, sh, dash, zsh, zsh emulating sh
# and ksh all keep the # in its word, run as a -c text, a file and an eval, measured 2026-11-23
# with the lines the same shells do take for comments beside them. One rule, asked by every reader
# of comments here and by lib/script-params.py.
WORD_BREAKS = " \t\n;&|()"


def word_starts(s, i, breaks=WORD_BREAKS, closed=None, layered=False, ended=None):
    """Whether a word starts at s[i], so that a # there starts a comment: True, False where s[i] is
    inside a word, and None where that cannot be told. i is where a reader that follows the quoting
    is outside every quote, and s[i] is not itself escaped.

    A word starts at the start of s and after one of breaks that no backslash escapes. A backslash
    newline is gone before the shell reads words, so what stands before it decides. closed is
    (the index just past the last `)` the reader went by, what a word starting there would mean:
    True after one that ends a command (a subshell's, a case pattern's), False after one still
    inside its word (a substitution's), None where the shells differ or the reader does not know
    what it closed); with no closed, a `)` before s[i] cannot be told. layered says the text is
    inside backquotes, whose own reading of backslashes comes before the shell's, so a backslash
    before the break cannot be counted here.

    Everything this looks back at is either next to s[i] on its line, and so read in the state the
    caller vouches for at i, or on an earlier line it reaches over a backslash newline, and that
    backslash joins the lines only where it is live. One that ends a COMMENT, or the closing line
    of a heredoc, joins nothing, and the # that starts the next line starts a comment in every
    shell: walking back over it took that # for text, and an apostrophe in it then opened a string
    over the commands of the lines after (claude-config#3481; bash, bash --posix, sh, dash, zsh, zsh
    emulating sh and ksh, measured 2026-11-23). ended is what the reader knows of that:
    {the index of a line break: True where the line it ends is a comment the shell reads too or a
    heredoc's closing line, so a word starts after it whatever stands before it; None where the
    reader took a comment there and cannot tell whether the shell did}. A line break it does not
    hold ends a line of live text. With no ended the caller has no reading of the earlier lines, so
    an answer that rests on a joined line being live, "inside a word", is None: only True, which
    holds whether that backslash joined anything or not, is given past one."""
    walked = False
    while True:
        if i <= 0:
            return True
        p = s[i - 1]
        inside = None if walked and ended is None else False
        if p not in breaks:
            return inside
        k = i - 2
        while k >= 0 and s[k] == "\\":
            k -= 1
        slashes = i - 2 - k
        if slashes and layered:
            return None
        if slashes % 2:
            if p != "\n":
                return inside
            if ended is not None and i - 1 in ended:
                return ended[i - 1]
            i -= 2
            walked = True
            continue
        if p == ")":
            return closed[1] if closed and closed[0] == i else None
        return True


def uncommented(s, spaced=False):
    """s with every comment commands() reads blanked to spaces, each offset kept, for a caller that
    searches a text's code for a word (claude-config#3464): a # in a quoted string, an escaped one
    and one inside a word stay, with whatever follows them on the line. Raises Unreadable where
    commands() does.

    spaced=True blanks only a comment that starts s or follows white space, for a caller that used
    to take every such # for a comment and no other: what it kept then (a comment right after a ;
    or a parenthesis) it keeps now, so it only ever reads more than it did."""
    found = []
    commands(s, comments=found)
    out, at = [], 0
    for start, end in sorted(found):
        if spaced and start and not s[start - 1].isspace():
            continue
        if start >= at:
            out += [s[at:start], " " * (end - start)]
            at = end
    out.append(s[at:])
    return "".join(out)


def heredoc_close(s, j, word, strip_tabs, quoted, line_break="\n"):
    """Where the heredoc whose body starts at the line break at j closes, as (plain, shells, sure,
    bash, doubt, stray): the one reading of it, for the command reader (commands) and for the reader the
    tree scans read shell files through (lib/shell_code_lines.py), which kept a close rule of its
    own until claude-config#3592. plain, shells and bash are each the match of a closing line, from
    the line break before it to its end, or None for a heredoc that never closes (claude-config#3492).

    plain is the reading commands always gave: the first line that is the marker (after its tabs,
    for <<-), whatever stands before it. That is how every shell reads a QUOTED marker's body,
    which is text as written. An UNQUOTED marker's body the shell reads a line at a time with a
    line that ends in an odd count of backslashes joined to the next, so a marker on that next
    line is the tail of a longer line and closes nothing. Measured 2026-11-23 in bash 3.2, bash
    --posix, sh, dash, zsh, zsh emulating sh and ksh, as a -c text, a file and an eval
    (test-shell-words-heredoc.sh runs the table against the shells of the machine it is on):
    after one or three backslashes all seven keep the heredoc open, after two or four all seven
    close it, and with the marker on a line of its own later all seven close it there. Closed at
    the joined marker, the rest was read as commands, where a $( ) in single quotes is a word
    that runs nothing, while every shell ran it as part of the body.

    shells is where the shells close it, for a caller that asks which lines the reading is
    unsure of, and sure is whether plain is a reading to vouch for. It is not, and the caller
    that asks is told so and never left with a reading that lost a command silently, where:
      * the shells close it at a later line than plain (a joined marker, then the marker on a
        line of its own): shells is that line. All seven agree, but the lines between were
        commands to commands until then, so the heredoc is named all the same;
      * the shells differ, and shells is plain: a joined line that IS the marker once joined,
        with tabs let go wherever a <<- strips them in any shell (a line that is only a
        backslash and then the marker, a marker split over two lines, a marker line ending in a
        backslash before an empty line), which bash and zsh compare whole and close at where
        dash and ksh do not, each in its own cases; and a marker right after a line that starts
        as the marker does and ends in backslashes, where ksh keeps the first of those
        backslashes as text and so joins where the others do not and the reverse. Which shell
        does what, shape by shape, is lib/heredoc-closes.json, which test-shell-code-lines.sh
        runs against the shells of the machine it is on;
      * it never closes in the shells and plain closes it, at a joined marker: shells is
        None, whatever follows. Every shell reads the rest as the body and feeds it to the
        heredoc's command, where plain gave that rest as commands of its own and the body as
        the lines before the marker: python3 fed `# note`, a backslash, the marker and then
        an import was given the import, and ran it, in bash 3.2, bash --posix, sh, dash, zsh
        and ksh (measured 2026-11-23, review of #3495);
      * it never closes in the shells or in plain, and a $ or a backquote stands in the rest
        of the text: shells is None. Every shell reads that rest as the body and runs the
        substitutions in it, where commands takes the rest for commands, so that nothing
        after an unclosed heredoc is hidden. With neither character in the rest no shell
        runs anything from it, the commands plain reads there are only more than the shell
        runs, and a caller that reads what the command is fed takes the whole rest for it;
      * the marker holds a line break (a quoted one, `<<'E` and a backslash, then `x'` on
        the next line) and plain closes it at the lines that spell it: shells is plain. No
        line is that marker, so bash, sh and zsh never close the heredoc, while dash and ksh
        close it where plain does (measured the same day).
    A caller of commands that does not ask is given plain, the reading it always was (as for a #
    since claude-config#3481): other gates read through this, and one that must not miss a command
    asks. With a line_break of "; ", for a text with no line break at all, the "; " is read as
    one, for the flattened form the push hooks make, and that reading is kept. But as typed no
    shell gives a heredoc on one line a body: it runs every command after the << on the line
    (bash 3.2 and zsh, measured 2026-11-23: `cat <<E; echo RAN; E` printed RAN and then ran E),
    which that reading took for the body. So a heredoc it closes there, quoted or not, is not
    sure; one it never closes is read on as commands, as the shells run them.

    bash is where bash and zsh close it, each line of an unquoted body joined to the next by an
    odd count of backslashes before anything is compared with the marker, and under <<- the tabs
    taken off the front of the joined line (bash closes at a tab and a backslash followed by a tab
    and the marker where zsh does not, and this is bash's reading there). It is the line a reader
    of a whole file ends the heredoc at, since the lines after are then read as code, and it is
    looked for past the first closing line the shells do not read alike. doubt is where the first
    such closing line ends in s, or None where there is none before bash: the two cases under
    "the shells differ" above, and the end of the lines that spell a marker holding a line break,
    which bash never closes at (bash is None there) and dash or ksh do. stray, the sixth item, is
    whether no shell closes the heredoc and plain does, at a marker joined to the line before: the
    one heredoc a reader of a whole file ends at plain, taking both safe sides."""
    n = len(s)
    line_end = r"(?=\n|$)" if line_break == "\n" else r"(?=;|$)"
    tabs = "\t*" if strip_tabs else ""
    first = re.compile(re.escape(line_break) + tabs + re.escape(word) + line_end).search(s, j)
    if line_break != "\n":
        return first, first, first is None, first, None, False
    if line_break in word:
        return first, first, first is None, None, first.end() if first else None, False
    if quoted:
        return first, first, True, first, None, False

    def never():
        if first is None and s.find("$", j) < 0 and s.find("`", j) < 0:
            return first, first, True
        return first, None, False

    if s.find("\\" + line_break, j, first.end() if first else n) < 0:
        # No line of the body is joined to the next, which is nearly every heredoc there is.
        return ((first, first, True) if first else never()) + (first, None, False)
    # Every place a shell might close it: the marker, with any count of backslash line breaks
    # (and the tabs a <<- strips) before it, between its characters and after it.
    lb = re.escape(line_break)
    joins = r"(?:\\" + lb + tabs + ")*"
    chain = re.compile(lb + tabs + joins + "".join(re.escape(c) + joins for c in word) + line_end)
    width, pos = len(line_break), j
    # read is (plain, shells, sure), settled at the first closing line that settles it; the walk
    # goes on from there only to find where bash closes the heredoc.
    read = doubt = None
    while True:
        m = chain.search(s, pos)
        if not m:
            return (read or never()) + (None, doubt, first is not None)
        k = m.start() - 1
        while k >= j + width and s[k] == "\\":
            k -= 1
        slashes = m.start() - 1 - k
        joined = m.start() > j and slashes % 2 == 1
        if "\\" in s[m.start():m.end()]:
            if not joined:
                read = read or (first, first, False)  # the joined line is the marker: some shells close here
                doubt = m.end() if doubt is None else doubt
                whole = s[m.start() + width:m.end()].replace("\\" + line_break, "")
                if (whole.lstrip("\t") if strip_tabs else whole) == word:
                    return read + (m, doubt, False)
        else:
            if slashes:
                before = s[s.rfind(line_break, j, m.start()) + width:m.start()]
                core = (before.lstrip("\t") if strip_tabs else before).rstrip("\\")
                if core and word.startswith(core):
                    read = read or (first, first, False)  # ksh reads that line's first backslash as text
                    doubt = m.end() if doubt is None else doubt
            if not joined:
                if read is None:
                    same = first is not None and first.start() == m.start()
                    read = (first, first, True) if same else (first, m, False)
                return read + (m, doubt, False)
        pos = m.end()


def commands(s, cwd="", heredocs=None, parts=None, spans=None, comments=None, unsure=None, joined=None, lines=None, typed=False, reread=None, wholes=None, substitutions_read=None, nested=None):
    """Every simple command in s, in the order the shell finishes reading them, as (dir, text).

    reread, when a list, is given the text another shell may read differently from this one
    (claude-config#3739), for inner_typed(): ("'", start, end) for the text between each pair of
    single quotes, which a wrapper hands a shell as it is written, and ("`", i, width) for each
    run of backslashes and the line break after it inside backquotes that joins the next line
    for the shell reading the backquotes, s[i:i + width] being what to take out so that this
    reading makes the same words of what is left.

    typed says s is the command as typed even where it holds no line break, so a "; " in it is
    never read as one (claude-config#3739): a command of one line is otherwise taken for the
    flattened form, where the ; after a heredoc's opener starts the body.

    lines, when a list, is given what the reading as typed meets on a line that opens a heredoc,
    in the order it meets them (claude-config#3739), for opener_lines(): ("after", i, n) for each
    "; " at s[i] that separates two commands while n heredocs opened before it wait for their
    bodies, which is what the flattened form cannot tell from the line break that starts them;
    then, where that line ends, ("bodies", i, [(start, end), ...]) with one span for each waiting
    heredoc, in the order they were opened, from the line break before its body to the end of its
    closing line, or ("open", i, [at, ...]) where one of them never closes, with the << of each
    heredoc waiting there; and ("end", len(s), [at, ...]) with the << of each heredoc still
    waiting when the text ends, which no shell gives a body, for a text read to its end. Nothing
    is given for a text read as the flattened form.

    joined, when a list, is given the index of each backslash this reading goes past with a line
    break right after it where the shell takes the two for a join and removes them before it reads
    words (claude-config#3470): outside single quotes and $'...', outside comments, outside the
    text of a heredoc's body, its marker word and its closing line, and outside backquotes. One
    the reading cannot vouch for is left out, so it is a list of joins that are safe to make in
    the text and never the list of every join the shell makes.

    heredocs, when a list, is given one (quoted, before, body) for each heredoc body the reading
    skipped as text (claude-config#2050): quoted says the shell expands nothing in it (its end marker
    is quoted in any form, heredoc_opener), before is the text of the command that opened it up to
    the opener, and body is the text between the opener's line and its closing line. An unquoted
    body is given too, though the substitutions in it are also read as commands (#2053). A body
    that never closes is not skipped, so it is read as commands and given to nobody here.

    spans, when a list, is given one (opener, start, end) for each body heredocs is given, in the
    same order: opener is where its << is in s, the same start parts gives the opener, and s[start:end]
    is the body, from the line break that ends the opener's line to the start of its closing line
    (claude-config#2722), so a caller can tell which command a body is given to.

    comments and unsure, when lists, are given between them one (start, end) for each # the reading
    took for a comment, s[start] the # and end the line break the reading went on from
    (claude-config#3464): comments where the shell starts a comment there too (word_starts), unsure
    where which the shell does cannot be told. Where every shell reads the # inside a word and so
    RUNS the rest of that line, a caller that asks for unsure is given that line read as the shell
    reads it, the # as text (claude-config#3481), and should that reading not reach its end the #
    is named in unsure as it raises Unreadable. A caller that does not ask for unsure is given the
    commands it was always given, with every such line left out, and one that must not miss a
    command asks, and does not trust a reading that names any line.

    unsure is also given one (start, end) for each heredoc whose end the reading cannot vouch for
    (claude-config#3492, heredoc_close): s[start] the first < of its <<, end the line break that ends
    the line it opens on. The shell reads an unquoted heredoc's body with a line ending in a
    backslash joined to the next, so a marker on that next line closes nothing, where this reading
    closed it at the first line that is the marker. Named are the unquoted ones the shells close
    anywhere else, or in different places from one shell to another, or never where this reading
    closes them (every shell feeds the rest to the heredoc's command, where this reading gave it
    as commands), or never while a $ or a backquote stands in the rest of the text: every shell
    runs the substitutions in that rest as part of the body, where this reading takes the rest for
    commands and so reads a $( ) in single quotes there as a word that runs nothing. Named too,
    quoted or not, is one this reading closes in a text with no line break at all, the "; " read as
    one: as typed no shell gives it a body and every shell runs what this reading took for its
    body; one whose marker holds a line break, where this reading closes it; and one whose opener
    a backslash joins to the next line, which is named by its << to the end of its marker word
    (heredoc_opener). A caller that asks is given the shells' closing line where they agree on
    one; a caller that does not is given the reading it always was.

    Named the same way, by its << to the end of its marker word, is a heredoc whose marker holds a
    dollar quote, `$'...'` or `$"..."` (claude-config#3566, heredoc_opener's doubts): dash reads the
    $ as a character of the marker, and bash and zsh differ on some of what the quotes hold, so no
    such heredoc ends at one line in every shell. Its marker is read as bash and zsh read it where
    those two agree, for a caller that asks and one that does not alike.

    unsure is given as well one (start, end) for each operator that a backslash and a line break
    split (claude-config#3504, split_operator): s[start] its first character and s[end - 1] its
    second, with the pair, or several, between them. Named where the first character is live, no
    backslash before it, and the two make an operator where they stand: `$(` and `${` anywhere
    outside single quotes, `$'` where a quote can open, the `))` that closes arithmetic, and
    between commands the separators, the redirections, `<(`, `>(`, `=(` and `((`. bash, sh and
    dash join the two and read the operator, zsh and ksh only in places, so the substitution
    runs, or the heredoc opens, in some shells and not in others, and this reading, which goes
    past the pair and reads the two characters apart, is no shell's for certain. The reading is
    not changed, for a caller that asks or one that does not: a caller that must not miss a
    command asks, and refuses a text that names one. Inside backquotes the name is given too
    where several backslashes end the line, since the backquotes read a backslash first. For the
    same reason a dollar sign after one backslash is live there in bash and zsh, split or whole
    (measured in the review of pull request 3797), and is read here as an escaped one and not
    named: a fault older than this naming, which does not mend it.

    The text is the command as written, quotes and all, and a command substitution's text stays
    inside the command that holds it as well as being read as commands of its own, which come first.
    A process substitution's is read the same way (claude-config#3213).
    A subshell group is not part of the command around it. Heredoc bodies and comments are nobody's
    text, but the substitutions in the body of a heredoc whose end marker is unquoted are commands,
    since the shell expands that body and runs them (claude-config#2053); a quoted marker, in any
    form, keeps the whole body text (heredoc_opener). s may be the command as typed or with every
    newline flattened to "; " (how the push hooks read it). Which one is decided by whether s holds a newline at all: with one, only a newline is
    a line break, so in `cat <<EOF; git push` the "; " is the separator it is and the push is read
    (lessons review of #1017); with none, "; " is the line break that starts a heredoc body and ends
    a comment, because the flattened text cannot tell a newline from a separator there (main read
    it the same way). Raises Unreadable when anything is still open at the end.

    cwd is the directory s starts in, "" for the session's: a string a wrapper runs (wrapped) starts
    where the wrapper runs (claude-config#1478).

    parts, a list, is given one dict for each entry of the result, in the same order, saying where
    in s that command is and what is written directly in it (claude-config#2059): start and end, its
    text being s[start:end]; scope, the ids of the command frames enclosing it, outermost first and
    its own last (0 is s itself, and each subshell and substitution has an id of its own); inner, a
    (start, end, in_double_quotes) for each substitution written directly in it, start at its `$(`
    or opening backquote and end just past its closing one, a process substitution among them, its
    start at its `<(`, `>(` or `=(` (claude-config#3213); and openers, a (start, end) for each
    heredoc opener written directly in it, from its << to the end of its end marker word; and how,
    what ended it: ";" (a `;` or a line break), "&&", "||", "|" (a pipe, `|&` too), "&" (sent to
    the background), "#" (a comment), ")" (its subshell or substitution closing), "\\n" (the line
    a heredoc opens on), "case" (the text before a case pattern, its head, ended where the pattern starts) or "end".
    So a caller can read a command's text as one word for each substitution in it, whose own
    commands it is given separately, and know which shell each command
    runs in, a pipeline's members and a backgrounded command each running in one of their own
    (claude-config#2076).

    wholes, a list, is given (cwd, text, start, end, sure) for each command the reading started a
    second command inside of at a brace standing behind that command's name (claude-config#4597),
    inside a subscript or at the bar that ends a redirection (claude-config#5132):
    the command as typed, s[start:end], from its start to the separator that ends it, and
    whether the first such brace is a { every shell hands the command as a word
    (_word_in_every_shell), so that the cut there is no shell's reading. zsh ends a group at a } there and opens
    one at a { there inside a group, which is the reading the result holds; bash hands the
    command both as words, and zsh a { where no group is open, so the words behind the brace are
    that command's too. The result and parts are the same whether or not it is asked for, and a
    reading not asked for it keeps what it found for the record builder (_wholes_of).
    """
    n = len(s)
    line_break = "\n" if typed or "\n" in s else "; "
    out, pending = [], []
    kept = [] if wholes is None else wholes
    frames = [{"k": "top", "start": 0, "cwd": cwd, "old": None, "id": 0, "inner": [], "openers": []}]
    ids = [0]
    # The unquoted heredoc bodies being read, innermost last: each is also a frame, kind "hd", that
    # holds text the way a double quoted string does (its quotes are only text), from where its body
    # starts to "end", the start of its closing line, and then the reading goes on at "next".
    bodies = []
    # Where the last ) the reading went by ended, and what a # right after it is (word_starts): True
    # where the ) ended a command, False where it is still inside a word, None where that is not known.
    closed = [-1, None]
    # The line breaks a backslash before which joins nothing, for word_starts: where a comment this
    # reading took ends (True where the shell reads that comment too, None where that cannot be
    # told) and where a heredoc's closing line ends (True). Without it a # at the start of the line
    # after a comment that ended in a backslash was read as text (claude-config#3481).
    ended = {}
    # Each (start, end) the reading went on from where it used to leave the line out, for a caller
    # that asks for unsure (comment_end). A reading that then cannot be read to its end gives them
    # to unsure before it raises (unreadable).
    read_on = []
    # For naming an operator a backslash and a line break split (claude-config#3504): where the
    # character the last backslash escaped is, since that one starts no operator, and where the
    # single ) that closed a $(( )) or an arithmetic command ended, since a ) joined to it there
    # is the second of its )).
    escaped = arith_end = -1

    def unreadable(at=None):
        """The Unreadable to raise. A reading that went on past a # it used to take for a comment and
        then cannot be read to its end is not one to vouch for, so those # are named in unsure: a
        caller that judges an unreadable text by other means still refuses it (claude-config#3481)."""
        if unsure is not None:
            unsure.extend(read_on)
        return Unreadable(at)

    def comment_end(at, breaks):
        """Where the text this reading leaves out from the # at `at` ends, or None where that # is
        text: the character before it is none of breaks, or the caller asked for unsure and every
        shell reads the # inside a word (word_starts answers False, outside backquotes), where the
        reading goes on as the shell does (claude-config#3481). Otherwise the reading is the one it
        always was, the # a comment and the rest of its line nobody's text, and what it knows
        (claude-config#3464) is whether the shell agrees. Where it does (word_starts) the span is
        given to comments. Where it cannot be told (what the ) before it closed is not known or is
        read differently by bash and zsh; or the text is inside backquotes and either a backslash
        stands before the # there, which the backquotes read first, or a backquote stands after it on
        its line, where bash ends the backquotes, comment or not), it is given to unsure. A caller
        that asked for comments alone keeps the old reading everywhere, and a # the shell reads
        inside a word is then given to neither list."""
        if at and s[at - 1] not in breaks:
            return None
        j = s.find(line_break, at)
        end = n if j < 0 else j
        if comments is not None or unsure is not None:
            ticked = any(g["k"] == "tick" for g in frames)
            starts = word_starts(s, at, breaks, closed, ticked, ended)
            if starts is False and unsure is not None and not ticked:
                # Every shell keeps this # inside its word and runs the rest of the line (bash, sh,
                # dash, zsh and ksh, measured 2026-11-23), so a caller that asks which lines the
                # reading is unsure of is given the shell's reading here: the # is text
                # (claude-config#3481).
                read_on.append((at, end))
                return None
            sure = starts is True and not (ticked and "`" in s[at:end])
            given = comments if sure else unsure
            if given is not None:
                given.append((at, end))
            # A backslash at the end of this line is inside the comment and joins nothing, where
            # the shell reads the comment too. Where it may not (a # this reading is unsure of, or
            # one it leaves out for a caller that did not ask where the shell reads on), whether
            # the next line is joined cannot be told.
            ended[end] = True if sure else None
        return end

    def note_case(f, end):
        """Read the command so far, from f's start to end, for a case head or an esac (#2074).

        f["cases"] holds the case commands open in f, innermost last, each "pattern" while a pattern
        is being read and "body" after it; f["pat"] is where the pattern being read starts. A
        command is noted once, when it first shows either, so a later call on it changes nothing.
        """
        if f.get("noted") == f["start"]:
            return
        text = s[f["start"]:end]
        head = CASE_HEAD.match(text)
        if not head:
            # A function whose body opens on the case, `num(){ case "$1" in ''|*[!0-9]*) ...`
            # (tools/load-window.sh): read past its header, or the pattern's | was read as a pipe
            # (claude-config#2538).
            fh = FUNC_HEADER.match(text)
            head = CASE_HEAD.match(text, fh.end()) if fh else None
        if head:
            f.setdefault("cases", []).append("pattern")
            f["pat"] = f["start"] + head.end()
            f["noted"] = f["start"]
        elif CASE_END.match(text):
            if f.get("cases"):
                f["cases"].pop()
            f["noted"] = f["start"]

    def in_pattern(f, at):
        """Whether `at` is inside a case pattern in f, the command before it noted first."""
        note_case(f, at)
        return bool(f.get("cases")) and f["cases"][-1] == "pattern"

    def end_pattern(f, at):
        """A pattern ends at `at`: the case head before it is a command, and its branch starts after."""
        cut(f, max(f["start"], f.get("pat", f["start"])), "case")
        f["cases"][-1] = "body"
        f["start"] = at + 1

    def keep_whole(f, before, opening, settings=False):
        """A brace is about to start a command inside the one f holds: where it stands behind
        that command's name, behind its settings alone (`settings`), or where that cannot be
        read, the command as typed is kept for wholes from here to the separator that ends it,
        with whether the brace is a { every shell hands that command."""
        if "whole" not in f and (settings or _zsh_name_before(before) != ""):
            # A loop's or a test's own commands end at the { that opens its body in zsh (`while
            # a; b { cmd }`), and which command of the text is one of those is not followed
            # here, so a text that names such a head anywhere before the brace is not known.
            # Nor is a brace behind settings, which bash reads as the program's name.
            sure = opening and not settings and not ZSH_LIST_HEADS.search(s, 0, f["start"] + len(before))
            f["whole"] = (f["start"], f["cwd"], sure and _word_in_every_shell(before))

    subscripts_scanned, text_and_one_more = [0], []

    def keep_whole_where_a_subscript_holds(f, at):
        if not ZSH_PAST or ADDS_NAME or at < f.get("until", -1):
            return
        head, starts, further = s[f["start"]:at], f["start"], False
        opens = _subscript_opens(head) if "[" in head else -1
        if opens < 0 and "setting_ends" in f:
            head, starts, further = "_" + s[f["setting_ends"]:at], f["setting_ends"] - 1, True
            opens = _subscript_opens(head) if "[" in head else -1
        if opens < 0:
            return
        if not text_and_one_more:
            text_and_one_more.append(s + "\n")
        opens += starts
        end = _subscript_end(text_and_one_more[0], opens, n)
        subscripts_scanned[0] += (n if end < 0 else end) - opens
        if subscripts_scanned[0] > SCAN_OF_SUBSCRIPTS_PER_CHARACTER_READ * n + LONG_TEXT:
            raise unreadable()
        if end > at and (s.startswith("=", end) or s.startswith("+=", end)):
            f["until"] = f["setting_ends"] = end
            if not further:
                f.setdefault("typed_from", []).append((f["start"], f["cwd"]))

    def note_a_bar_that_ends_a_redirection(f, at):
        if at < f.get("until", -1) or not _bar_ends_a_redirection(s, at):
            return
        f.setdefault("bars", (f.get("typed_from", [(f["start"],)])[0][0], []))[1].append(at)
        if not ZSH_PAST:
            return
        f["until"] = at + 1
        f.pop("setting_ends", None)
        f.setdefault("typed_from", [(f["start"], f["cwd"])])

    def cut(f, end, how, at_brace=False):
        taken_out = nested is not None and f.get("deep", 0) > PLACES_READ_INSIDE_ONE_ANOTHER
        at_a_bar_of_its_own = how == "|" and f.get("bars", (0, [-1]))[1][-1] == end
        bars = None if at_a_bar_of_its_own else f.pop("bars", None)
        if not at_brace and "whole" in f:
            at, was_in, sure = f.pop("whole")
            if not taken_out and s[at:end].strip():
                kept.append((was_in, s[at:end], at, end, sure))
        if not at_brace and "typed_from" in f and end >= f["until"]:
            del f["until"]
            f.pop("setting_ends", None)
            for at, was_in in f.pop("typed_from"):
                typed = (was_in, s[at:end], at, end, False)
                if not taken_out and s[at:end].strip() and typed[:4] not in [whole[:4] for whole in kept[-1:]]:
                    kept.append(typed)
        note_case(f, end)
        text = s[f["start"]:end]
        if not text.strip():
            return
        if taken_out:
            text = _without(s, f["start"], end, nested)
        else:
            out.append((f["cwd"], text))
        if parts is not None and not taken_out:
            # The shells it runs in: every command frame open around it, or, once its own has closed
            # (close_commands), every one still open and then its own.
            chain = []
            for g in frames:
                if g is f:
                    break
                if g["k"] in COMMAND_FRAMES:
                    chain.append(g["id"])
            start = f["start"]
            parts.append({"start": start, "end": end, "scope": tuple(chain) + (f["id"],),
                          "inner": [x for x in f["inner"] if start <= x[0] and x[1] <= end],
                          "openers": [x for x in f["openers"] if start <= x[0] and x[1] <= end],
                          "how": how})
        if bars is not None:
            text = "".join(s[a:b] for a, b in zip([bars[0]] + [bar + 1 for bar in bars[1]], bars[1] + [end]))
        target = _folder_both_shells_enter(text)
        if target is not None and how not in ("|", "&"):
            f["cwd"], f["old"] = moved(f["cwd"], f["old"], target)

    def open_commands(kind, start, by_choice=False):
        at = next(j for j in range(len(frames) - 1, -1, -1) if frames[j]["k"] in COMMAND_FRAMES)
        parent = frames[at]
        ids[0] += 1
        frame = {"k": kind, "start": start, "cwd": parent["cwd"], "old": parent["old"], "id": ids[0],
                 "inner": [], "openers": [], "deep": parent.get("deep", 0) + by_choice,
                 "body": (start, parent["cwd"]) if by_choice else None,
                 # Where it opened, at its $( or backquote, or a process substitution's <(, >( or
                 # =(, and whether that is inside double quotes in the text of the command holding it.
                 "open": start - (1 if kind == "tick" else 2),
                 "dq": any(f["k"] == '"' for f in frames[at + 1:])}
        frames.append(frame)

    read_as_commands, substitutions_met = (
        (SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD, set()) if substitutions_read is None else substitutions_read)

    def substitution_opens(kind, at):
        substitutions_met.add(at)
        return kind in read_as_commands or at in read_as_commands

    def proc_opens(at):
        """Whether the ( at `at` opens a process substitution where the reading is outside quotes:
        after a < or a >, or after an = that starts a word (zsh's =( ), claude-config#3213)."""
        before = s[at - 1:at]
        return before in ("<", ">") or (before == "=" and (at == 1 or s[at - 2] in PROC_WORD_START))

    def close_commands(end):
        f = frames.pop()
        cut(f, end, ")")
        if (nested is not None and f["body"] is not None and f["deep"] % (PLACES_READ_INSIDE_ONE_ANOTHER + 1) == 0
                and s[f["body"][0]:end].strip()):
            inside = []
            while nested and nested[-1][0] >= f["body"][0]:
                inside.append(nested.pop())
            nested.append((f["body"][0], end, f["body"][1], inside[::-1]))
        closed[:] = end + 1, f["k"] == "sub"
        if f["k"] in ("subst", "tick", "proc"):
            parent = next(g for g in reversed(frames) if g["k"] in COMMAND_FRAMES)
            parent["inner"].append((f["open"], end + 1, f["dq"]))
        if f["k"] == "sub":
            frames[-1]["start"] = end + 1

    i = 0
    while i < n:
        if bodies and i >= bodies[-1]["end"]:
            # A body ends at its closing line whatever is open in it, as the shell finds the line
            # before it expands anything; a substitution or quote still open there runs nothing in
            # the shell, and is a reading this cannot trust.
            if frames[-1] is not bodies[-1]:
                raise unreadable()
            frames.pop()
            i = bodies.pop()["next"]
            continue
        c = s[i]
        f = frames[-1]
        k = f["k"]
        # Inside single quotes only the closing quote changes the reading, and inside double quotes
        # or an unquoted heredoc body only the characters QUOTED_STOPS names: the reader goes
        # straight to the next of them, or to where the heredoc body it is in ends, which the top of
        # this loop reads first, as it did stepping one character at a time (claude-config#2918). Every
        # other frame goes straight to the next character it reads as more than text (FRAME_STOPS).
        stops = FRAME_STOPS[k]
        if not stops[0](c):
            m = stops[1](s, i + 1)
            j = m.start() if m else n
            stop_at = bodies[-1]["end"] if bodies else n
            i = j if j < stop_at else stop_at
            continue
        nx = s[i + 1] if i + 1 < n else ""
        if k == "'":
            frames.pop()  # c is the closing quote: anything else was gone past above
            if reread is not None:
                reread.append(("'", f["at"] + 1, i))
            i += 1
            continue
        if k == "ansi":
            if c == "'":
                frames.pop()
            i += 2 if c == "\\" else 1
            continue
        if c == "\\":
            if joined is not None and nx == "\n":
                # A join the shell makes too, for flattened(): not one in the text of a heredoc's
                # body, which is nobody's command, nor inside backquotes, which read a backslash
                # first themselves.
                held = next(g["k"] for g in reversed(frames) if g["k"] == "hd" or g["k"] in COMMAND_FRAMES)
                if held != "hd" and not any(g["k"] == "tick" for g in frames):
                    joined.append(i)
            if reread is not None and any(g["k"] == "tick" for g in frames):
                # The shell around backquotes takes a backslash and the line break after it out
                # of their text, and the backquotes halve what is left of the run before the
                # shell inside reads it. So the next line joins this one after every run of
                # backslashes but a multiple of four, which leaves that shell whole backslashes
                # and a line break (bash 3.2.57 and zsh 5.9). Counted in fours, with one over
                # the pair goes; with two over the shell inside is left the pair and removes it,
                # so both backslashes go; with three over it is left one backslash, which
                # escapes the next line's first character, so the pair goes and one backslash
                # more, leaving this reading one to escape that character with.
                width = 2 if nx == "\n" else 3 if s.startswith("\\\n", i + 1) else 0
                if width:
                    over = (i + width - 1 - len(s[:i + width - 1].rstrip("\\"))) % 4
                    if width == 3 and over == 2:
                        reread.append(("`", i, 3))
                    elif width == 2 and over == 1:
                        reread.append(("`", i, 2))
                    elif width == 2 and over == 3:
                        reread.append(("`", i - 1, 3))
            if unsure is not None and i and escaped != i - 1 and nx in ("\n", "\\"):
                # An operator this backslash and the line break after it split: the shells do not
                # agree on whether the two characters either side are joined, so it is named
                # (split_operator, claude-config#3504). Backquotes read a backslash first, so
                # there the pair may be written with two backslashes, or more.
                split = _split(s, i - 1)
                if split and (nx == "\n" or any(g["k"] == "tick" for g in frames)):
                    first, second = split[0]
                    if first == "$":
                        live = second != "'" or k not in ('"', "hd")
                    elif first == ")":
                        live = arith_end == i
                    elif k in COMMAND_FRAMES:
                        live = True
                    else:
                        live = k in ("param", "paren") and first in "<>=" and second == "("
                    if live:
                        unsure.append((i - 1, split[1] + 1))
            if nx != "\n":
                escaped = i + 1
            i += 2
            continue
        if k == '"':
            if c == '"':
                frames.pop()
                i += 1
                continue
        elif k == "arith":
            if c == "(":
                f["depth"] += 1
                i += 1
                continue
            if c == ")":
                if f["depth"]:
                    f["depth"] -= 1
                    i += 1
                else:
                    frames.pop()
                    i += 2 if nx == ")" else 1
                    arith_end = -1 if nx == ")" else i
                    # $(( )) is inside its word; an arithmetic command's )) ends it.
                    closed[:] = i, bool(f.get("command"))
                continue
        elif k == "param":
            if c == "}":
                frames.pop()
                i += 1
                continue
            if c == "(":
                held = next(j for j in range(len(frames) - 1, -1, -1) if frames[j]["k"] in COMMAND_FRAMES)
                if (s[i - 1] in "<>=" and not any(g["k"] in ('"', "hd") for g in frames[held + 1:])
                        and substitution_opens(s[i - 1], i)):
                    open_commands("proc", i + 1, nested is not None)
                i += 1
                continue
        elif k == "paren":
            if c == "#" and f.get("array"):
                # A comment inside an array's ( ), as the shell reads one there too: an apostrophe in
                # it opened a quote that ran on past the array (tools/check-mod-shared-parts.sh's
                # PARTS, so no compound after it paired; claude-config#2683). It ends at the line
                # break, "; " in the flattened form, as a comment between commands does. Whether
                # the shell reads one there too is comment_end's to say (claude-config#3464).
                end = comment_end(i, " \t\n(")
                if end is not None:
                    i = end
                    continue
            if c == "(":
                if proc_opens(i):
                    open_commands("proc", i + 1)  # in an array's words (claude-config#3213)
                else:
                    frames.append({"k": "paren"})
                i += 1
                continue
            if c == ")":
                if frames.pop().get("pattern"):
                    end_pattern(frames[-1], i)
                    closed[:] = i + 1, True
                else:
                    # An array's, a function header's or any other plain ( ): bash reads a # right
                    # after an array's ) inside the word and zsh as a comment, so it is not known.
                    closed[:] = i + 1, None
                i += 1
                continue
        if k not in ('"', "hd"):
            if c == "'":
                frames.append({"k": "'", "at": i})
                i += 1
                continue
            if c == "$" and nx == "'":
                frames.append({"k": "ansi", "at": i})
                i += 2
                continue
            if c == '"':
                frames.append({"k": '"', "at": i})
                i += 1
                continue
        if s.startswith("$((", i):
            frames.append({"k": "arith", "depth": 0})
            i += 3
            continue
        if s.startswith("$(", i):
            open_commands("subst", i + 2)
            i += 2
            continue
        if s.startswith("${", i):
            frames.append({"k": "param"})
            i += 2
            continue
        if c == "`":
            if k == "tick":
                close_commands(i)
            else:
                open_commands("tick", i + 1)
            i += 1
            continue
        if k not in COMMAND_FRAMES:
            i += 1
            continue
        # Where commands begin and end: only here, in a frame that holds commands.
        if c == "#":
            # A comment, as this reading always took one. Where the shell reads the # inside a word
            # (after an escaped space, right after the ) of a substitution) it runs the rest of the
            # line, which comment_end has a caller that asks read too (claude-config#3464, #3481).
            end = comment_end(i, WORD_BREAKS)
            if end is not None:
                keep_whole_where_a_subscript_holds(f, i)
                cut(f, i, "#")
                i = end
                f["start"] = i
                continue
        if ZSH_PAST and c in "{}" and (i == f["start"] or s[i - 1] in " \t\n"):
            # zsh opens a group at a { behind a short form's head and ends one at the } that
            # closes it, in the middle of a command (`if [[ -n x ]] { true } else { gh pr merge 7
            # }`, `{ true } always { git push }`), so each of those braces starts a new command
            # there. The brace stays that command's first word: a reader that pairs braces counts
            # it. A { where a command starts or behind a function's header opens a group and is
            # left alone. A brace that is an argument of a command (`echo { gh pr merge 7 }`)
            # opens and closes nothing, and is read so only where that is known: with no group
            # open in this frame and behind a command's own name (_zsh_argument). Inside a group
            # every brace standing as a word starts a command, since a } glued to the word before
            # it ends a group in zsh and is not seen here. A { with its command glued to it
            # (`{ true } always {gh pr merge 7 }`) opens a group where zsh starts a command.
            # A { behind a command's settings (`A=1 {gh pr merge 7`, `env A=1 { cmd }`) starts no
            # command, in a group or out of one (_zsh_behind_settings): bash names the program
            # for it, and the settings stay on that record. It is counted as a group all the
            # same, so a later brace of the line standing as a word starts a command as inside
            # any group (`A=1 { true } always { gh pr merge 7 }`), with the command as typed kept
            # (f["behind"] is where the command that holds such a brace starts).
            # Where a while, an until, an if or an elif stands anywhere before it, the settings
            # may be, or may end, that word's test, behind which zsh opens the body at the brace
            # and runs it (`while A=1 { cmd }`, `while true; A=1 { cmd }`, measured with zsh
            # 5.9). Which command of a text is such a test is not followed here, so there the
            # brace starts a command as zsh has it and the command as typed is kept too, which
            # holds the settings on the program bash names for the brace.
            before = s[f["start"]:i]
            alone = i + 1 == n or s[i + 1] in " \t\n;&|)"
            if c == "{":
                behind = _zsh_behind_settings(before)
                if FUNC_BODY_OPENS.fullmatch(before) or all(
                        w in RESERVED for w in past_coproc_name(before.split(), True)):
                    f["groups"] = f.get("groups", 0) + 1
                elif behind and not ZSH_LIST_HEADS.search(s, 0, i):
                    f["groups"] = f.get("groups", 0) + 1
                    f["behind"], f["inside"] = f["start"], i + 1
                elif behind or (not _zsh_argument(before, f.get("groups", 0)) if alone
                                else _zsh_starts_command(before)):
                    f["groups"] = f.get("groups", 0) + 1
                    keep_whole(f, before, alone, behind or f.get("behind") == f["start"])
                    cut(f, i, ";", True)
                    f["start"] = i
            elif alone and f.get("groups", 0):
                f["groups"] -= 1
                if before.strip():
                    keep_whole(f, before, False, f.get("behind") == f["start"])
                    cut(f, i, ";", True)
                    f["start"] = i
        if s.startswith("<<<", i):
            i += 3
            continue
        if s.startswith("<<", i):
            # A caller that asks which lines the reading is unsure of is given the opener as the
            # shells read it where its line ends in a backslash, the two lines joined and the
            # marker the word they make, and the heredoc's name at once, by its << to the end of
            # that word: what follows was read as commands until now, and nothing read so is
            # dropped on the strength of the join (heredoc_opener, claude-config#3492). A caller
            # that does not ask is given the reading it always was.
            # The same caller is given the heredoc's name where its marker holds a dollar quote,
            # after which the seven shells never all end the body at one line (heredoc_opener's
            # doubts, claude-config#3566): the marker read here is bash's and zsh's wherever those
            # two agree, for every caller, and dash's nowhere.
            joins = None if unsure is None else []
            doubts = None if unsure is None else []
            opener = heredoc_opener(s, i, joins=joins, doubts=doubts)
            if opener:
                before = s[f["start"]:i]
                f["openers"].append((i, opener[3]))
                at = i
                word, strip_tabs, quoted, i = opener
                if joins or doubts:
                    unsure.append((at, i))
                pending.append((word, strip_tabs, quoted, before, at, bool(joins or doubts)))
            else:
                i += 2
            continue
        if lines is not None and pending and line_break == "\n" and s.startswith(FLAT_BREAK, i):
            # A separator the flattened form reads as the line break that starts the waiting
            # bodies (claude-config#3739). It is read here as the separator it is, just below.
            lines.append(("after", i, len(pending)))
        if pending and s.startswith(line_break, i):
            # The bodies start on the next line: find the closing line of each in turn. One that never
            # closes is not skipped, so nothing after it is hidden. Where the shells do not close an
            # unquoted one at the first line that is its marker, a caller that asks is given the
            # shells' closing line and the heredoc's name; one that does not is given the reading it
            # always was (heredoc_close, claude-config#3492).
            j, unquoted, skipped, where, closes = i, [], [], [], []
            for word, strip_tabs, quoted, before, at, named in pending:
                plain, shells, sure = heredoc_close(s, j, word, strip_tabs, quoted, line_break)[:3]
                m = plain if unsure is None else shells
                # One whose opener a backslash joined to the next line is named already.
                if not sure and unsure is not None and not named:
                    unsure.append((at, i))
                if not m:
                    j = None
                    break
                if not quoted:
                    unquoted.append((j, m.start()))
                body = s[j:m.start()]
                skipped.append((quoted, before, body[len(line_break):] if body.startswith(line_break) else body))
                where.append((at, j, m.start()))
                j = m.end()
                closes.append(j)  # the line break that ends this closing line
            if j is not None and heredocs is not None:
                heredocs.extend(skipped)
            if j is not None and spans is not None:
                spans.extend(where)
            if lines is not None and line_break == "\n":
                lines.append(("open", i, [at for _, _, _, _, at, _ in pending]) if j is None else
                             ("bodies", i, [(start, end) for (_, start, _), end in zip(where, closes)]))
            pending.clear()
            if j is not None:
                # A closing line is read as it is written, so a backslash that ends one (an end
                # marker written 'E\') joins nothing and a word starts on the next line.
                for close in closes:
                    ended[close] = True
                cut(f, i, "\n")
                f["start"] = i = j
                # Each unquoted body is read for its substitutions, the first first, and the reading
                # goes on after the last closing line.
                for start, end in reversed(unquoted):
                    body = {"k": "hd", "end": end, "next": i}
                    frames.append(body)
                    bodies.append(body)
                    i = start
                continue
        two = s[i:i + 2]
        if c == "|" and nx != "|" and in_pattern(f, i):
            i += 1  # a | between two case patterns is part of the pattern, never a pipe
            continue
        separator = SEPARATORS.get(two) or SEPARATORS.get(c)
        if separator:
            how, width = separator
            keep_whole_where_a_subscript_holds(f, i)
            if c == "|":
                note_a_bar_that_ends_a_redirection(f, i)
            cut(f, i, how)
            if two in (";;", ";&") and f.get("cases") and f["cases"][-1] == "body":
                f["cases"][-1] = "pattern"  # the branch ends, and the next pattern begins
            i += width
            f["start"] = i
            continue
        if c == "&":
            # &> and >& are redirects; a lone & sends the command before it to the background.
            if nx != ">" and not (i and s[i - 1] in "<>"):
                keep_whole_where_a_subscript_holds(f, i)
                cut(f, i, "&")
                f["start"] = i + 1
            i += 1
            continue
        if c == "(" and proc_opens(i):
            # A process substitution: its commands are commands of their own, and its text stays in
            # the command holding it, as a command substitution's does (claude-config#3213). Read
            # before a case pattern's ( is, since the shell expands one in a pattern too.
            open_commands("proc", i + 1)
            i += 1
            continue
        if c == "(" and in_pattern(f, i):
            # A pattern written (y) opens no subshell, and the ) closing that leading ( ends the
            # pattern. Any other ( in a pattern, an extglob's +( or @(, closes inside it, and the
            # pattern ends at the ) after.
            leading = not s[max(f["start"], f.get("pat", f["start"])):i].strip()
            frames.append({"k": "paren", "pattern": leading})
            i += 1
            continue
        if c == ")" and in_pattern(f, i):
            end_pattern(f, i)
            closed[:] = i + 1, True
            i += 1
            continue
        if c == "(":
            before = s[f["start"]:i]
            header = FUNC_HEADER.match(before)
            if header:
                before = before[header.end():]
            # A function whose body is a subshell, `f() ( git push )`: the ( after the header opens
            # the body, whose commands the shell runs on each call (claude-config#3252). The ( of
            # `function f ()` is the header's own.
            body = (not header and FUNC_BODY_OPENS.fullmatch(before)
                    and not (before.rstrip()[-1:] != ")" and EMPTY_PARENS.match(s, i)))
            if body and nx != "(" and _SUB_BODIED[0] is not None:
                _SUB_BODIED[0].append(before)
            # A body whose brace opens on a subshell, `f() { ( git push ); }`, leaves its header
            # on no record either: the record starts behind the (.
            if (header and nx != "(" and _SUB_BODIED[0] is not None
                    and all(w in RESERVED for w in before.split())):
                _SUB_BODIED[0].append(header.group(0))
            # Right behind a brace that stands behind settings (f["inside"] is where its group
            # begins), a ( opens a subshell as at the start of any group: no shell runs such a
            # line, and the commands in it go on being read. The command as typed is kept, so
            # the settings stay on a record.
            grouped = (not header and f.get("behind") == f["start"]
                       and all(w in RESERVED for w in past_coproc_name(s[f["inside"]:i].split(), True)))
            if grouped:
                keep_whole(f, before, False, True)
                cut(f, i, ";", True)
                f["start"] = i
            if body or grouped or (all(w in RESERVED for w in past_coproc_name(before.split(), True))
                                   and (not header or before.split())) or (
                                       ZSH_PAST and not header and nx != "(" and _zsh_opens_subshell(before)):
                if nx == "(":
                    frames.append({"k": "arith", "depth": 0, "command": True})
                    i += 2
                else:
                    open_commands("sub", i + 1)
                    i += 1
            else:
                if s[i - 2:i] == "==" and substitution_opens(ZSH_FILE_WORD_IN_AN_ASSIGNMENT, i):
                    open_commands("proc", i + 1, nested is not None)
                else:
                    frames.append({"k": "paren", "array": s[i - 1:i] == "="})
                i += 1
            continue
        if c == ")":
            if k in ("sub", "subst", "proc"):
                close_commands(i)
            else:
                closed[:] = i + 1, None  # one that closes nothing the reading opened
        i += 1
    if len(frames) > 1:
        raise unreadable(next((f["at"] for f in frames if "at" in f), None))
    if lines is not None and pending and line_break == "\n":
        lines.append(("end", n, [at for _, _, _, _, at, _ in pending]))
    cut(frames[0], n, "end")
    if kept is not wholes:
        _LAST_WHOLES[0] = ((s, cwd, typed), tuple(kept))
    if substitutions_read is None:
        _LAST_SUBSTITUTIONS_MET[0] = ((s, cwd, typed), frozenset(substitutions_met))
    return out


# What the last reading that was not asked for wholes found of them, and of which text: the
# record builder calls commands() by its name, which a caller may have put a function of its own
# in front of (one that remembers readings, one that asks for unsure), so it is handed nothing
# that function does not know, and reads the wholes of the text it just read from here. One
# entry, replaced whole, so a reader on another thread never pairs one text with another's.
_LAST_WHOLES = [(None, ())]
# The header of each function whose body is a subshell, `f() ( cmd )`, that a reading met while
# read() was listening, or None while it is not. The header is on no record, and only the reading
# knows it from the same words in a quoted string, a heredoc's body or a comment.
_SUB_BODIED = [None]
_LAST_SUBSTITUTIONS_MET = [(None, frozenset())]
_commands_read = commands
SUBSTITUTION_OPENS = re.compile(r"[<>=]\(")
LINE_JOIN_BEFORE_AN_OPENER = re.compile(r"\\\n[{(=]")
OPERATOR_SPLIT_BY_A_LINE_JOIN = re.compile(r"\$(?:\\\n)+\{|[<>=](?:\\\n)+\(|=(?:\\\n)+=\(")
LINE_JOIN = re.compile(r"(?<!\\)((?:\\\\)*)\\\n")
ESCAPED_DOLLAR_BEFORE_A_BRACE = "\\${"


def _without(s, start, end, taken_out):
    kept, at = [], end
    for body_start, body_end, _, _ in reversed(taken_out):
        if body_start < start:
            break
        kept.append(s[body_end:at])
        at = body_start
    kept.append(s[start:at])
    return "".join(reversed(kept))


def _each_read_alone(s, taken_out):
    texts, waiting = [], [(0, len(s), None, taken_out)]
    while waiting:
        start, end, cwd, inside = waiting.pop()
        texts.append((_without(s, start, end, inside), cwd))
        waiting.extend(reversed(inside))
    return texts


def _read_one_way(s, cwd, read_as_commands):
    parts, met = [], set()
    nested = [] if read_as_commands in READINGS_A_SHELL_MAY_MAKE else None
    try:
        cut = _commands_read(s, cwd, parts=parts, wholes=[], substitutions_read=(read_as_commands, met), nested=nested)
    except Unreadable:
        return None, met
    return list(zip(cut, parts)), met


def _substitutions_met(s, cwd):
    read, met = _LAST_SUBSTITUTIONS_MET[0]
    if read == (s, cwd, False):
        return met
    in_a_parameter_word = s.find("${")
    if (in_a_parameter_word < 0 or SUBSTITUTION_OPENS.search(s, in_a_parameter_word) is None) and "==(" not in s:
        return frozenset()
    return _read_one_way(s, cwd, SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD)[1]


def _as_a_string_read_again(s, cwd):
    if "\\" not in s:
        return None
    split = LINE_JOIN_BEFORE_AN_OPENER.search(s) is not None and OPERATOR_SPLIT_BY_A_LINE_JOIN.search(s) is not None
    joined = LINE_JOIN.sub(r"\1", s) if split else s
    escaping, at = [], joined.find(ESCAPED_DOLLAR_BEFORE_A_BRACE)
    while at >= 0:
        first = at
        while first and joined[first - 1] == "\\":
            first -= 1
        if (at - first) % 2 == 0:
            escaping.append(at)
        at = joined.find(ESCAPED_DOLLAR_BEFORE_A_BRACE, at + 1)
    plain = "".join(joined[a + 1:b] for a, b in zip([-1] + escaping, escaping + [len(joined)]))
    if len(plain) == len(s):
        return None
    words = (at - nth for nth, at in enumerate(escaping))
    if not split and not any(SUBSTITUTION_OPENS.search(plain, at, _past(plain, at)) for at in words):
        return None
    if not _read_one_way(plain, cwd, SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD)[1]:
        return None
    return plain


class _ReadAgain:
    __slots__ = ("ways", "characters", "another_way", "keeping", "kept", "left_ways_untried")

    def __init__(self):
        self.ways, self.characters = WAYS_READ_AT_MOST, CHARACTERS_READ_AGAIN_AT_MOST
        self.another_way, self.keeping, self.kept, self.left_ways_untried = 0, False, {}, False

    def affords(self, text, a_way):
        if not a_way:
            return True
        characters = READINGS_OF_A_LINE_ONE_WAY_TAKES * len(text)
        if self.characters < characters or not self.ways:
            return False
        self.characters -= characters
        self.ways -= 1
        return True

    def affords_the_commands(self, text, this_way):
        more = READINGS_OF_A_LINE_ONE_WAY_TAKES * (sum(len(command) for (_, command), _ in this_way) - len(text))
        if self.characters < more:
            return False
        self.characters -= max(more, 0)
        return True


_READING_AGAIN = _thread._local()


def _read_the_other_ways(s, cwd, met, first_is_read=True):
    lines = []
    plain = _as_a_string_read_again(s, cwd)
    if plain is not None:
        lines.append((plain, None))
    if not met:
        return lines
    again = getattr(_READING_AGAIN, "now", None) or _ReadAgain()
    read, waiting = None, list(reversed(READINGS_A_SHELL_MAY_MAKE))
    while waiting:
        opened = waiting.pop()
        a_way = opened not in READINGS_A_SHELL_MAY_MAKE
        afforded = again.affords(s, a_way)
        if afforded:
            if read is None:
                read = [_read_one_way(s, cwd, SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD)[0] if first_is_read else None]
            this_way, substitutions = _read_one_way(s, cwd, opened)
            afforded = not a_way or this_way is None or this_way in read or again.affords_the_commands(s, this_way)
        if not afforded:
            again.left_ways_untried = True
            if first_is_read:
                lines.append((s, MORE_WAYS_THAN_ARE_READ))
            break
        if opened is not SUBSTITUTIONS_ZSH_READS_AS_COMMANDS:
            last = max(opened, default=-1)
            waiting.extend(opened | {at} for at in sorted(substitutions, reverse=True) if at > last)
        if this_way not in read:
            read.append(this_way)
            lines.append((s, opened))
    return lines


def _wholes_of(s, cwd):
    """The wholes of commands(s, cwd), which the caller has just run: what that reading kept, or,
    where the function in front of commands() answered without a reading (a remembered answer),
    a reading of its own for a text that holds a brace, a subscripted word or a redirection that
    ends on a bar."""
    if not ZSH_PAST:
        return []
    read, kept = _LAST_WHOLES[0]
    if read == (s, cwd, False):
        return list(kept)
    found = []
    if "{" in s or "}" in s or SUBSCRIPTED_WORD.search(s) or BAR_THAT_ENDS_A_REDIRECTION.search(s):
        try:
            _commands_read(s, cwd, wholes=found)
        except Unreadable:
            return []
    return found


def command_words(text):
    """One command's words as the shell reads them, quotes removed, past any leading reserved word.

    `then git push` is git's command: the reserved words only open or continue a compound command,
    and a walker that took `then` or `do` for the command name saw no push in `if x; then git push;
    fi` (#1017). Looked past from RESERVED, the same list cd_target uses, so the two readings cannot
    disagree about which word is the command. A command shlex cannot read (an unbalanced quote) is
    split on whitespace instead, the reading that still lets a push be seen. A redirection glued to
    a word is a word of its own, as the shell reads it (spaced, claude-config#3252).
    """
    words = past_coproc_name(_cut_words(text))
    i = 0
    while i < len(words) and words[i] in RESERVED:
        i += 1
    return words[i:]


def _cut_words(text):
    """text cut into words as command_words cuts one command's, with no word passed over."""
    text = spaced(join_continuations(text))
    try:
        return shell_split(text)
    except ValueError:
        return text.split()


# One piece of a word as SHLEX_PIECE reads it, with a dollar quote in front of them: `$'` to the
# first quote no backslash escapes. A $ with a quote behind it is no plain character here.
DOLLAR_PIECE = re.compile(r"""\$'((?:[^'\\]|\\[\s\S])*)'|((?:[^ \t\r\n'"\\$]|\$(?!'))+)|'([^']*)'"""
                          r"""|"((?:[^"\\]|\\[\s\S])*)"|\\([\s\S])|([ \t\r\n]+)""")


def dollar_words(text):
    """One command's words cut twice, as (the words _cut_words gives, the same words with each
    dollar quote read as bash and zsh both read it); None where text holds no dollar quote, or
    where the two cuts do not give the same count of words.

    shlex knows no dollar quote. It cuts `$'30'` as a $ and a string, so the word is $30, which
    a reader of words takes for a variable. A caller that judges one flag's value asks here what
    the word in that place was typed as. An escape the two shells read apart stays as written
    (ANSI_ESCAPES), and a dollar quote inside a double quoted string is the string's own text,
    as it is to the shells."""
    if "$'" not in text:
        return None
    text = spaced(join_continuations(text))
    try:
        cut = shell_split(text)
    except ValueError:
        return None
    read, word, quoted, at, n = [], [], False, 0, len(text)
    while at < n:
        m = DOLLAR_PIECE.match(text, at)
        if m is None:
            return None
        at = m.end()
        dollar, plain, single, double, escaped, space = m.groups()
        if space is not None:
            if word or quoted:
                read.append("".join(word))
            word, quoted = [], False
        elif dollar is not None:
            word.append(ANSI_ESCAPE.sub(_ansi_escape, dollar))
            quoted = True
        elif plain is not None:
            word.append(plain)
        elif escaped is not None:
            word.append(escaped)
        elif single is not None:
            word.append(single)
            quoted = True
        else:
            word.append(SHLEX_DQ_ESCAPE.sub(r"\1", double) if "\\" in double else double)
            quoted = True
    if word or quoted:
        read.append("".join(word))
    return (cut, read) if len(cut) == len(read) else None


def name_place(words, rest):
    """Where one command's own name stands among its words, counted from 0 and given as text, or
    "" when no place can be given. words are command_words of its text and rest is the command
    from its own name on (command_rest), so the place is the one reading's of which word is the
    program. A caller asking what stands in front of the program (a setting, a runner and its
    options) reads it from here and never looks for the program's name among the words itself: an
    option's value or a folder of that name is such a word too (`sudo -u gh gh pr merge 7`), and
    lib/word-position-scan.py refuses a hook that looks.

    No place is given for a command that holds no name (settings alone), for one whose words from
    its name on are not the last of its words, and for a name with a ( or a { glued to it, which
    tool_read takes off before it reads the name: in each the word at the place would not be the
    program as written, so a caller refuses rather than reads it. Nor for a name behind a {
    that stands as a word behind a setting (`A=1 { gh pr merge 7 }`, `A=1 env { gh pr merge 7
    }`): bash and dash read that { as the program. A { with no setting before it is the one
    that opens a function's body (`f() { A=1 gh pr merge 7; }`), and takes no place away."""
    own = _cut_words(rest)
    at = len(words) - len(own)
    if not own or at < 0 or words[at:] != own or own[0][:1] in "({":
        return ""
    set_before = False
    for word in words[:at]:
        if word == "{" and set_before:
            return ""
        set_before = set_before or bool(ASSIGNMENT.match(word))
    return str(at)


def git_dir(rest):
    """The directory ONE command's `git -C` options move git to, or "" when it names none, from its
    text from its own name on (command_rest), read by git_path, the one reading of git: so `do git -C
    <wt> push` (#1017) and `env GIT_DIR=x git -C <wt> push` (#1188) both name <wt>.

    Several -C compose the way git composes them: each relative one is taken from the one before
    (claude-config#589). Only a leading tilde is expanded; a variable stays as written, so the caller
    refuses it.
    """
    found = git_read(command_words(rest))
    if not found:
        return ""
    front = found[1]
    where = ""
    k = 0
    while k < len(front):
        w = front[k]
        if w == "-C" and k + 1 < len(front):
            p = front[k + 1]
            p = os.path.expanduser(p) if p.startswith("~") else p
            where = p if (not where or p.startswith("/")) else os.path.join(where, p)
        k += 2 if w in GIT_VALUED else 1
    return where


def bare(s):
    """One command with the contents of every $( ) and backquote substitution taken out.

    What the command runs ITSELF, as against what it runs inside its substitutions (#1062).
    commands() lists `out=$(cd A && git push)` beside the push inside it, and a push recogniser
    that reads substitutions afresh says yes to both; the outer one is a container, and judging it
    puts the push in the outer shell's directory. `git push origin "$(git branch)"` is still a push
    with its substitution emptied, and stays one. Quotes and parentheses are read the way the
    shell nests them, quotes opening afresh inside a substitution. A substitution left open at the end
    cannot be read, so the command is returned whole, which keeps it counted (L42).
    """
    out, stack, i, n = [], [], 0, len(s)

    def inside():
        return any(k in ("$(", "`") for k in stack)

    while i < n:
        c = s[i]
        nx = s[i + 1] if i + 1 < n else ""
        top = stack[-1] if stack else ""
        if top == "'":
            if c == "'":
                stack.pop()
            if not inside():
                out.append(c)
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            if not inside():
                out.append(c + nx)
            i += 2
            continue
        if c == "$" and nx == "(":
            if not inside():
                out.append("$(")
            stack.append("$(")
            i += 2
            continue
        if c == "`":
            if top == "`":
                stack.pop()
                if not inside():
                    out.append(c)
            else:
                if not inside():
                    out.append(c)
                stack.append("`")
            i += 1
            continue
        if c == ")" and top == "$(":
            stack.pop()
            if not inside():
                out.append(c)
            i += 1
            continue
        if c == '"':
            if top == '"':
                stack.pop()
            else:
                stack.append(c)
        elif c == "'":
            if top != '"':
                stack.append(c)
        elif c == "(":
            if inside() and top != '"':
                stack.append(c)
        elif c == ")":
            if top == "(":
                stack.pop()
        if not inside():
            out.append(c)
        i += 1
    if stack:
        return s
    return "".join(out)


# Where a command written inside another starts or ends, for the crude cut (claude-config#3473): the
# opener of a command or process substitution or of a subshell, a closing parenthesis, and a
# backquote, which is both. Quotes and backslashes are not weighed: the cut is asked only where the
# text could not be read, so which of them is live is exactly what is not known.
CRUDE_EDGE = re.compile(r"\$\(|[<>=]\(|\(|\)|`")


def after_a_name(text, at):
    """Whether the `(` at text[at] is written straight after a name that is no reserved word.

    Such a parenthesis starts no command in any shell. Measured 2026-11-26, each text run by bash,
    zsh, dash and sh in an empty folder: `open(touch x)`, `f(touch x)`, `x=1(touch x)`,
    `$x(touch x)` and `cat = open(touch x).read()` made no file in any of them. After a word that
    only opens or continues a compound command it does: bash, dash and sh ran
    `if(touch x); then :; fi`, and the same glued to then, else, elif, do, while and until, and bash
    and sh after time. Those are RESERVED's words, the list the reader already looks past to reach a
    command, so that one list answers here too. A name is letters, digits and underscores, the only
    shapes measured: after a quote, a brace or a bracket the parenthesis is still taken to open.
    """
    i = at
    while i > 0 and text[i - 1].isascii() and (text[i - 1].isalnum() or text[i - 1] == "_"):
        i -= 1
    return i < at and text[i:at] not in RESERVED


def crude_inner(text):
    """The stretches of one piece of the crude cut that may be commands of their own
    (claude-config#3473): what follows each opener, closer or backquote, and what stands before a
    closer or a backquote. The cut left a `$( )`, a pair of backquotes, a `<( )` and a subshell
    whole, so `x=$(git push)` named no git command, and `(git push)` named the subcommand `push)`.

    What follows a `)` is listed too, because the `)` of a case pattern has its arm's command after
    it. The one stretch left out is the piece's start up to an opener: that is the head of the
    command the piece itself is, which its own record already hands on, and listing it would give a
    caller that counts commands the same one twice. Nothing blank is listed.

    A backquote is not told as opening or closing: the cut splits `` `cd x; git push` `` in two, so
    in a piece the first backquote may close what an earlier piece opened, and what stands before
    it is then a command. So the start of a piece up to a backquote is listed even where that
    backquote opens, `git push origin main `date``, and that command is given twice, once whole
    and once without the words from the backquote on. Twice is the safe side of not at all.

    A `(` written straight after a name is no edge (after_a_name): no shell starts a command there,
    and listing what follows it handed a gate `"$1"` out of a heredoc's `open("$1")` as a command
    the script runs, which it does not (L11). Only that `(` is passed over. Every `)` stays an
    edge, the one that closes it too, because the parenthesis may be glued to a name inside a quoted
    word, `x=$(git push origin "a(b")`, and the `)` after it then closes the substitution.
    """
    out, at, first = [], 0, True
    for m in CRUDE_EDGE.finditer(text):
        if m.group() == "(" and after_a_name(text, m.start()):
            continue
        part = text[at:m.start()]
        if part.strip() and (not first or m.group() in (")", "`")):
            out.append(part)
        at, first = m.end(), False
    if not first and text[at:].strip():
        out.append(text[at:])
    return out


# Where the crude cut cuts: every separator, quotes and all.
CRUDE_CUT = re.compile(r"&&|\|\||;|\||\n")


def crude_commands(s, cwd=""):
    """The reading used when commands() cannot be trusted: a cut at every separator, quotes and all,
    and after the pieces of that cut the commands that may be written inside one (crude_inner).

    It can only see MORE commands than are there, which is the direction a gate that must not miss a
    push needs (L42), and it keeps the cds in order, so the last one before a push still governs it.
    The pieces are the ones it always gave, each with the text and the directory it always had, and
    they come first, in the order they always had: a caller that reads the records in order and
    stops at the first one that settles its question reaches every piece it reached before, and
    reaches a command found inside one only where the pieces settled nothing. Put before the piece
    that holds them, as commands() gives a substitution's, they would be the first command of a
    text for a caller that asks how a text begins (lib/unknown-program.py's holds_command), and
    could turn its answer either way. Each is given in its piece's directory, and a cd among them
    moves nothing, so no caller is handed less, or anything in another place, than before
    (claude-config#3473).
    """
    out, found, old = [], [], None
    for text in CRUDE_CUT.split(s):
        if text.strip():
            found.extend((cwd, inner) for inner in crude_inner(text))
            out.append((cwd, text))
            target = _folder_both_shells_enter(text)
            if target is not None:
                cwd, old = moved(cwd, old, target)
    return out + found


def alone(text):
    """Whether `text`, read as a command of its own, is exactly the one command `text`.

    A caller that has read a whole command asks each of its commands questions of its own (is this
    one a push?), and every such question would read that text afresh. When the answer is this, the
    caller can answer from the reading it already holds, with no second python start. A text holding
    a substitution reads as more than one command, so it is never alone.
    """
    try:
        return (commands(text) == [("", text)] and not _substitutions_met(text, "")
                and _as_a_string_read_again(text, "") is None)
    except Unreadable:
        return False


def command_rest(text, passed=None):
    """(the command from its own name on, its leading assignments) for one command's text.

    Past the reserved words that only open or continue a compound command (RESERVED: then, do, {,
    !, time, ...) and then past leading NAME=value assignments, read by split(), which knows a value
    holding quotes, a substitution or spaces. A merge gate reading the first words of `then gh pr
    merge 7` saw `then` where gh should be, so a merge inside an if, a loop or a brace group was no
    merge to any of them (claude-config#1040). The text is kept as written, quotes and all, so a
    caller reads its arguments the way it always has, but for the space written before a
    redirection glued to a word (spaced, claude-config#3252).
    """
    return _command_rest(text, passed, True)


def _command_rest(text, passed, glue_read, headers=True, further=False):
    """command_rest, or with glue_read False the same reading without the space spaced() writes,
    for glued_script alone, which asks how a command read before claude-config#3252, or with
    headers False the same reading with no function's header passed over, for headed_string
    alone, which asks the same of a header. Kept apart from command_rest, whose two arguments are
    what a caller wrapping it passes on: the Slack drafts gate puts a wrapper of exactly that shape
    in its place to read each text once."""
    if bool(further) == getattr(_FURTHER, "on", False):
        return _command_rest_of_the_reading_set(text, passed, glue_read, headers)
    with _past_subscripted_settings_and_closers(further):
        return _command_rest_of_the_reading_set(text, passed, glue_read, headers)


def _command_rest_of_the_reading_set(text, passed, glue_read, headers):
    s = text.lstrip()
    # A subshell or group opening a command the crude cut left whole, `( cd x && git push )` or
    # `(git push)`, is not part of it (claude-config#439): an opener glued to the name is peeled off,
    # one standing alone is passed over. The commands reading never leaves one.
    while s.startswith("(") and not s.startswith("(("):
        s = s[1:].lstrip()
    if ZSH_PAST and getattr(_FURTHER, "on", False):
        s = _past_closer(s)

    def past_reserved(s):
        while True:
            m = re.match(r"(\S+)(\s+|$)", s)
            if not m or m.group(1) not in RESERVED:
                # A function's header stands before its body's first command as a reserved word
                # stands before a command, and the { after it is one (claude-config#3252).
                header = FUNC_HEAD.match(s) if headers else None
                if header:
                    s = s[header.end():]
                    continue
                past = _zsh_head(s) if ZSH_PAST else None
                if past is not None:
                    s = past
                    continue
                return s
            s = s[m.end():]
            if m.group(1) == "coproc":
                named = COPROC_NAME.match(s)
                if named and named.group(0).split()[0] not in RESERVED:
                    s = s[named.end():]
                    while s.startswith("(") and not s.startswith("(("):
                        s = s[1:].lstrip()
            # The shell's own time takes -p, and -- to end it, before the command it times
            # (claude-config#1478); /usr/bin/time by its path is a runner (RUNNERS).
            while m.group(1) == "time":
                m2 = re.match(r"(-p|--)(\s+|$)", s)
                if not m2:
                    break
                s = s[m2.end():]

    s = past_reserved(s)
    # A redirection glued to the name, to a runner or to a word after either is a word of its own
    # from here on (claude-config#3252).
    assigns, rest = past_head(spaced(s) if glue_read else s)
    rest, more = past_runners(rest, passed)
    assigns = assigns + more
    if ZSH_PAST:
        # Behind a modifier or a short form's head zsh reads a reserved word, another short form
        # or another modifier (`repeat 1 { gh pr merge 7 }`, `noglob time gh pr merge 7`).
        for _ in range(8):
            again = past_reserved(rest)
            if again == rest:
                break
            more, rest = past_head(again)
            assigns.extend(more)
            rest, more = past_runners(rest, passed)
            assigns.extend(more)
    return rest, "\n".join(assigns)


ZSH_LOOP_HEAD = re.compile(r"(?:(?:for|foreach|select)\s+(?:[A-Za-z_][A-Za-z0-9_]*\s+)*?[A-Za-z_][A-Za-z0-9_]*\s*(?=\()"
                           r"|for\s*(?=\(\())")
ZSH_CASE_PATTERN = re.compile(r"\(?[^\s()]+\)\s+")
# A function with no name, which zsh runs at once where it is written: `function { cmd }` and
# `function () { cmd }`, up to the brace that opens its body.
ZSH_ANONYMOUS = re.compile(r"function\s+(?:\(\s*\)\s*)?(?=\{)")


def _zsh_head(s):
    """s past one of zsh's short forms standing in front of a command, or None when s opens on
    none or nothing stands behind it: the head of a short loop (`for x (1 2) cmd`, `for ((;;))
    cmd`, `foreach x (1) cmd`, `select x (1) cmd`), a test in front of the command it guards
    (`if [[ -n x ]] cmd`, `while (( 1 )) cmd`), a function with no name (ZSH_ANONYMOUS), and a
    pattern of the case zsh writes with braces (`case x { x) cmd ;; }`, whose `x) cmd` is one
    command's text). zsh runs the command behind each (measured with zsh 5.9), and read from its
    first word that command was one named for, [[ or x)."""
    m = ZSH_LOOP_HEAD.match(s)
    if m or s.startswith("(("):
        rest = s[_past(s, m.end() if m else 0):].lstrip()
        return rest or None
    if s.startswith("[[") and s[2:3].isspace():
        rest = join_continuations(s[2:]).lstrip()
        for _ in range(64):
            word, after = first_word(rest)
            if word is None:
                return None
            raw = rest[:len(rest) - len(after)].strip()
            rest = after.lstrip()
            if raw == "]]":
                return rest or None
        return None
    m = ZSH_ANONYMOUS.match(s) or ZSH_CASE_PATTERN.match(s)
    if m:
        return s[m.end():] or None
    return None


# The words zsh reads words behind and then opens a group: the count of repeat, the word of case,
# the names of a function, the list of a loop, and the } and always of a group just closed.
ZSH_GROUP_HEADS = frozenset(("repeat", "case", "function", "for", "foreach", "select", "always", "}"))
# A word no command is named, written where a brace stands to ask command_rest what stands there.
ZSH_BRACE_STANDS = "zsh_brace_stands_here"
FUNC_PARENS_LAST = re.compile(r"\(\s*\)\s*\Z")


def _zsh_name_before(before):
    """The name of the command a word written after `before`, a command's text so far, would be
    handed to, as command_rest reads it with no function's header passed over: "" when the word
    would itself stand where a command starts, None when the text cannot be read or the word is
    taken as the value of an option of a runner in front (`xargs -I {} cmd`)."""
    try:
        rest = _command_rest(before + ZSH_BRACE_STANDS, None, True, False)[0]
    except (Unreadable, ValueError):
        return None
    name = rest.split(None, 1)[:1]
    if not name:
        return None
    return "" if name[0] == ZSH_BRACE_STANDS else name[0]


def _zsh_behind_settings(before):
    """True when a brace written after `before`, a command's text so far, stands where
    command_rest reads the command's own name with settings read in front of it: typed there
    (`A=1 {`), given by a runner (`env A=1 {`) or in front of a runner or a modifier (`A=1
    noglob {`). bash and dash run a program named for the brace and the word glued to it and
    hand it the settings, and bash expands `{a,b}` there into the program and its first word.
    zsh expands `{a,b}` the same way behind a runner or a modifier (`A=1 command {git,commit}`),
    gives a parse error where the brace stands right behind typed settings, and opens a body at
    the brace where the settings are, or end, the test of a while, an until or an if (measured
    with bash 3.2.57, zsh 5.9 and dash). Cut there with nothing kept, the settings are a
    command of their own that reaches no program, and the command behind the brace is judged
    without them. False where the text cannot be read."""
    try:
        rest, settings = _command_rest(before + ZSH_BRACE_STANDS, None, True, False)
    except (Unreadable, ValueError):
        return False
    return bool(settings) and rest.split(None, 1)[:1] == [ZSH_BRACE_STANDS]


def _zsh_argument(before, groups):
    """True when a { standing as a word after `before`, a command's text so far, is known to be a
    word that command is handed, so it opens no group: no group is open in the frame (`groups` is
    0), the text opens on a command's own name that zsh reads no group behind (ZSH_GROUP_HEADS),
    and no function's parentheses stand right before the brace (zsh reads `a b () { cmd }` as two
    functions). Anything else is read as zsh opening a group there."""
    if groups or FUNC_PARENS_LAST.search(before):
        return False
    words = before.split()
    while words and (words[0] in RESERVED or words[0] in ZSH_MODIFIERS):
        words = words[1:]
    if not words or words[0] in ZSH_GROUP_HEADS:
        return False
    name = _zsh_name_before(before)
    return bool(name) and name not in ZSH_GROUP_HEADS


# The words zsh reads a list of commands behind and then opens a group, wherever one is written.
ZSH_LIST_HEADS = re.compile(r"(?<![\w$-])(?:while|until|if|elif)(?![\w-])")


def _word_in_every_shell(before):
    """True when a { standing as a word after `before`, a command's text so far, is a word that
    command is handed in bash and in zsh whatever group is open: the text holds no } (one glued
    to a word ends a group in zsh, and what follows it is then no command's name), and past the
    { of any group it opens on a command's own name, which is no reserved word, no modifier
    and no word zsh reads a group behind, with no setting or runner in front of it. zsh reads a
    { as a word wherever one stands behind such a name, so a reading that starts a command
    there is no shell's. False says only that it is not known."""
    if "}" in before or FUNC_PARENS_LAST.search(before):
        return False
    words = before.split()
    while words and words[0] == "{":
        words = words[1:]
    if not words or words[0] in RESERVED or words[0] in ZSH_MODIFIERS or words[0] in ZSH_GROUP_HEADS:
        return False
    return _zsh_name_before(before) == words[0]


def _zsh_starts_command(before):
    """True when a word written after `before`, a command's text so far, stands where zsh starts
    a command: behind nothing but what command_rest passes over, once the } and `always` of a
    group just closed are taken off the front."""
    s = before.lstrip()
    if s.startswith("}"):
        s = s[1:].lstrip()
        if s.split(None, 1)[:1] == ["always"]:
            s = s[len("always"):]
    return _zsh_name_before(s) == ""


def _zsh_opens_subshell(before):
    """True when a ( written after `before`, a command's text so far, opens a subshell in zsh
    though words stand in front of it: behind `repeat` and its count and behind a short form's
    head zsh starts a command, and a group in parentheses is one (`repeat 3 ( cd x && cmd )`,
    `for x (1) ( cmd )`). Behind a modifier it opens none (`noglob ( cmd )` runs nothing), so no
    modifier is passed over here, and a ( glued to a word or behind a command's name is that
    command's."""
    try:
        return bool(before.strip()) and _zsh_in_shell(before + ZSH_BRACE_STANDS, ()) == ZSH_BRACE_STANDS
    except (Unreadable, ValueError):
        return False


def _zsh_opens_subshell_behind_closer(before):
    m = CLOSER_BEFORE_WORDS.match(before)
    if not m:
        return False
    rest = past_redirects(before[m.end():])
    return all(w in RESERVED for w in rest.split()) or _zsh_opens_subshell(rest)


def _subshell_behind_a_closer(rest):
    if ADDS_NAME or not ZSH_PAST or "(" not in rest:
        return None
    m = CLOSER_BEFORE_WORDS.match(rest)
    if not m:
        return None
    i, n = m.end(), len(rest)
    while i < n:
        c = rest[i]
        if c == "(":
            break
        if c == "\\":
            i += 2
        elif c == "$" and rest[i + 1:i + 2] == "(":
            i = _past(rest, i + 1)
        elif c in "'\"`$":
            i = _past(rest, i)
        else:
            i += 1
    if i >= n or rest[i + 1:i + 2] == "(" or rest[i - 1:i] in ("<", ">", "=") or not _zsh_opens_subshell_behind_closer(rest[:i]):
        return None
    return rest[i:]


_SUBSHELL_BEHIND = object()


def _subscript_opens(head):
    rest = _past_leading(head, RESERVED)[1]
    with _past_subscripted_settings_and_closers():
        rest = past_head(rest)[1]
    m = SUBSCRIPTED_NAME.match(rest)
    return len(head) - len(rest) + m.end() - 1 if m and head.endswith(rest) else -1


def _zsh_in_shell(text, modifiers=ZSH_IN_SHELL):
    """text past the words and short forms of zsh's that leave the command behind them running in
    the shell itself (`modifiers`, `repeat N`, a reserved word, a short form's head), so a caller
    asking whether a command is a cd is asked about `noglob cd x` and `for d (x) cd $d` too."""
    s = text.lstrip()
    for _ in range(16):
        word, after = first_word(s)
        if word is None:
            break
        if word in modifiers or s.split(None, 1)[0] in STAYS_IN_SHELL:
            s = after.lstrip()
        elif word == "repeat":
            past = past_word(after)
            if past is None:
                break
            s = past.lstrip()
        else:
            past = _zsh_head(s)
            if past is None:
                break
            s = past
    return s


# A redirection written in front of a command's name (claude-config#2235): its operator, with or
# without a descriptor number in front, at the start of the text as written, so a quoted `'>'` is a
# word and never one. Its target follows, glued to the operator or as the next word.
LEADING_REDIRECT = re.compile(r"\d*(?:<<<|<<-?|<>|<&|>>&\||>&\||>>\||>&|>>|>\||&>>?\|?|<|>)")
REDIRECT_OPERATOR_REJOIN_WRITES_BARE = re.compile(r"\d*(?:<<<|<<-?|<>|<&|>&|>>|>\||&>>?|<|>)")


def past_redirects(s):
    """s past the redirections written in front of its command's name (claude-config#2235).

    The shell takes every redirection out of a command before it finds the name, so `2>/dev/null log
    show` runs log. Read as the name, a target holding a slash was a script run by its path (`direct`)
    that check-wrapped-commands.sh refused beside git, gh or rtk, and `>/tmp/out git push` was a
    command named >/tmp/out, a push no gate saw. The target, glued or the next word, is read as one
    word by split(), which reads a value holding quotes and substitutions to its end, so `2>"a b"` and
    `>$(mktemp -d)/x` are each one target, read exactly as an assignment's value is."""
    while True:
        s = s.lstrip()
        m = LEADING_REDIRECT.match(s)
        if not m:
            return s
        _, s = split("_=" + s[m.end():].lstrip(), 1)


def past_head(s):
    """(the leading NAME=value assignments, the text after them) for s, past the redirections that
    may stand before, between and after them (`2>/dev/null A=1 gh`, `A=1 2>/dev/null gh`), as the
    shell reads both before the command's name (claude-config#2235)."""
    assigns = []
    while True:
        more, s = split(past_redirects(s))
        if not more:
            return assigns, s
        assigns.extend(more)


# ---- a redirection glued to the word before it (claude-config#3252) ------------------------------
# The shell ends a word at a redirection's operator, so `git>/dev/null push` runs git push with its
# output redirected, `git push>/dev/null` the same, and `env>/dev/null git push` runs env. Read by
# its whitespace, the first was a program named git>/dev/null, the second a subcommand named
# push>/dev/null and the third no runner, so no gate asking for a git push saw one in any of them.
# spaced() writes the space the shell reads there and changes nothing else: the words, the
# redirections and their order stay as written, so every reading after it (the name, a runner's
# options, the subcommand, a shell's -c string, a cd's directory) meets a spelling it always read.
# Quotes, an escaped operator, substitutions, ${ }, arithmetic and anything in parentheses are text.
# A descriptor number is the redirection's only as a word of its own (`2>x`; in `v2>x` the word is
# v2), and bash's {name}> stays whole. <( ) and >( ) are words, and so is zsh's numeric range
# <1-10>. A test's [[ a<b ]] and an arithmetic (( a<b )) compare and redirect nothing, so a command
# that opens on either is left as written.
GLUED_STOP = re.compile(r"""[\\'"$`<>(&]""")
# What may stand right before a redirection that is glued to nothing: a blank, or what ends a command.
OPERATOR_START = " \t\n;|&("
NUMERIC_RANGE = re.compile(r"<\d*-\d*>")
NAMED_DESCRIPTOR = re.compile(r"\{[A-Za-z_][A-Za-z0-9_]*\}")
DESCRIPTOR_TARGET = re.compile(r"[ \t]*(?:\d+|-)")
TEST_OPENS = re.compile(_PREFIX + r"(?:\[\[|\(\()")


def _past(s, i):
    """The index just past the quoted or bracketed piece that opens at s[i] (a quote, $' ', ${ }, a
    backquote or a parenthesis, a substitution's or any other), or len(s) when it never closes."""
    n, stack = len(s), []
    while i < n:
        c = s[i]
        top = stack[-1] if stack else ""
        if top == "'":
            j = s.find("'", i)
            if j < 0:
                return n
            stack.pop()
            i = j + 1
        elif top == "$'":
            if c == "\\":
                i += 2
                continue
            if c == "'":
                stack.pop()
            i += 1
        elif c == "\\":
            i += 2
            continue
        elif top == '"':
            if c == '"':
                stack.pop()
            elif c == "`":
                stack.append("`")
            elif c == "$" and s[i + 1:i + 2] in ("(", "{"):
                stack.append(s[i + 1])
                i += 1
            i += 1
        else:
            if c == "'":
                stack.append("'")
            elif c == '"':
                stack.append('"')
            elif c == "`":
                if top == "`":
                    stack.pop()
                else:
                    stack.append("`")
            elif c == "$" and s[i + 1:i + 2] == "'":
                stack.append("$'")
                i += 1
            elif c == "$" and s[i + 1:i + 2] == "{":
                stack.append("{")
                i += 1
            elif c == "(":
                stack.append("(")
            elif c == ")" and top == "(":
                stack.pop()
            elif c == "}" and top == "{":
                stack.pop()
            i += 1
        if not stack:
            return i
    return n


def spaced(text):
    """text with a space written before each redirection glued to the word before it, and text itself
    when it holds none (claude-config#3252). Most commands hold no < and no >, and are answered by
    looking for those two characters alone."""
    if "<" not in text and ">" not in text:
        return text
    return _spaced(text)


@functools.lru_cache(maxsize=4096)
def _spaced(s):
    cuts = [p for p, _, _ in _redirections(s) if p > 0 and s[p - 1] not in OPERATOR_START]
    if not cuts:
        return s
    out, at = [], 0
    for p in cuts:
        out.append(s[at:p])
        at = p
    out.append(s[at:])
    return " ".join(out)


@functools.lru_cache(maxsize=4096)
def _redirections(s):
    """Every redirection one command's text s holds outside quotes, in order, each as (where it
    starts, its descriptor included; where its operator ends, past the descriptor it copies when it
    names one, `2>&1`; whether that descriptor was its whole target). The one reading of where a
    redirection stands, for spaced(), which writes a space before one, and unredirected(), which
    takes each out with its target. An empty tuple for a command that opens on a test or an
    arithmetic."""
    if TEST_OPENS.match(s):
        return ()
    n, i, floor, found = len(s), 0, 0, []
    while i < n:
        m = GLUED_STOP.search(s, i)
        if not m:
            break
        i = m.start()
        c = s[i]
        nx = s[i + 1:i + 2]
        if c == "\\":
            i += 2
            continue
        if c in "'\"`(" or (c == "$" and nx in ("'", "{")):
            i = _past(s, i)
            continue
        if c == "$" or (c == "&" and nx != ">"):
            i += 1
            continue
        if c != "&" and nx == "(":
            i = _past(s, i + 1)  # <( ) or >( ): a word, whose text is its own
            continue
        if c == "<":
            r = NUMERIC_RANGE.match(s, i)
            if r:
                i = r.end()
                continue
        # The redirection starts at its descriptor when one is written as a word of its own.
        p = i
        if c != "&":
            j = i
            while j > floor and s[j - 1].isdigit():
                j -= 1
            if j < i and (j == 0 or s[j - 1] in OPERATOR_START):
                p = j
            elif s[i - 1:i] == "}":
                k = s.rfind("{", floor, i)
                if k >= 0 and NAMED_DESCRIPTOR.fullmatch(s, k, i) and (k == 0 or s[k - 1] in OPERATOR_START):
                    p = k
        op = LEADING_REDIRECT.match(s, i)
        i = op.end()
        whole = False
        if s[i - 1] == "&":
            # A descriptor it is copied from or to, `2>&1`, is its target and no word before the next.
            t = DESCRIPTOR_TARGET.match(s, i)
            if t:
                i, whole = t.end(), True
        found.append((p, i, whole))
        floor = i
    return tuple(found)


# ---- a redirection among a command's words (claude-config#3322) ----------------------------------
# The shell takes every redirection out of a command before the program sees its words, wherever it
# stands: `gh api >/dev/null -X DELETE <ref>` deletes the ref and `gh pr merge 2>/dev/null 7` merges
# pull request 7. The words were handed to each gate with the redirection among them, so a gate that
# took the first word that is no option for the endpoint read an endpoint named >/dev/null (the
# stacked branch delete gate let that delete run unasked), and one that took the first number for
# the pull request read pull request 2. Each reader stepped over a redirection itself or did not.
# unredirected() takes them out once, from the text, where a quoted `'>'` is still told from the
# operator, and tool_words() is the one place the words a gate reads of a gh or git command are made.
# A reader that judges where a command's output goes, or what its input is, reads the command's own
# words or text, which keep every redirection (lib/push-scope.sh ps__writes_out reads PS__R_WORDS;
# gh_issue_scan.py's pipelines() keeps each stage's redirections beside its words).
def unredirected(text):
    """(one command's text with every redirection taken out, those redirections as written).

    A redirection is its operator, the descriptor written against it, and its target: the descriptor
    it copies (`2>&1`, `<&-`), or else the next word, glued on or after blanks, read to its end as an
    assignment's value is, so `2>"a b"` and `>$(mktemp)/x` are each one. A heredoc's opener and a
    here string go with their word. Quotes, an escaped operator, a substitution, <( ) and >( ) are
    text and stay (_redirections). Most commands hold no < and no >, and are answered by looking for
    those two characters alone."""
    if "<" not in text and ">" not in text:
        return text, []
    s = join_continuations(text)
    spans = _redirections(s)
    if not spans:
        return text, []
    out, taken, at = [], [], 0
    for p, end, whole in spans:
        if p < at:
            continue  # written inside the target of the one before it, `>a<b`, and taken with it
        if not whole:
            tail = s[end:].lstrip(" \t")
            rest = split("_=" + tail, 1)[1] if tail else ""
            if not s.endswith(rest):
                return text, []  # not read to a place in the text: left as written, as it always was
            end = len(s) - len(rest)
        out.append(s[at:p])
        taken.append(s[p:end].strip())
        at = end
    out.append(s[at:])
    return " ".join(out), taken


def tool_words(rest):
    """The words of one command, from its text from its own name on (command_rest), as the program
    gets them: its redirections taken out (unredirected). What tool_read is given wherever the text
    is known, so the words a gate reads of a gh or git command hold no redirection
    (claude-config#3322)."""
    return command_words(unredirected(rest)[0])


# ---- a function's header in front of its body's first command (claude-config#3252) ---------------
# `f() { git push; }` is cut at the ; so its first command's text is `f() { git push`, and read from
# its first word that was a program named f(), so the first command of every function body was no
# git and no gh to any gate, while the second was read. zsh also takes any one command as a body,
# `f() git push`. command_rest passes the header over as it passes a reserved word over.
FUNC_HEAD = re.compile(r"(?:function\s+[^\s(){}]+(?:\s*\(\s*\))?|" + FUNC_NAME + r"\s*\(\s*\))\s*")
# A function's header and nothing after it, which is what stands before the ( of a body written as
# a subshell, `f() ( git push )`: the shell runs that body's commands on each call, and read as a
# plain ( ) they were one command named f() that no gate read (claude-config#3252).
FUNC_BODY_OPENS = re.compile(_PREFIX + FUNC_HEAD.pattern)
EMPTY_PARENS = re.compile(r"\(\s*\)")


# The words that only run the command after them, each with the short options that take a value and
# the long ones that take the next word (claude-config#1181). `env GH_TOKEN=x gh pr merge 7` and
# `sudo gh pr merge 7` were commands named env and sudo to every merge gate, so they merged unjudged,
# while the mods' one reader (mod-kit hooks/commands.ts, RUNNERS, whose option letters these are)
# read them as the merge; and that reader did not know rtk, which this one did. Both now read all
# three, and payload/mods/scope-modes/tests/api-merge-cases.ts holds them to it, route by route.
#
# The shell's own exec and command run the word after them too (`exec git push`, `command gh issue
# create`), and skill-audit.py's script scan read both before it moved onto this reading (#1188).
# `command -v gh` then reads as a gh command with no subcommand, which no gate asks about. The mods'
# reader does not list these two, so for them the gates see more than the overnight judge does.
RUNNERS = {
    "rtk": ("", set()),
    "exec": ("a", set()),
    "command": ("", set()),
    "env": ("CPSu", {"--chdir", "--split-string", "--unset"}),
    "sudo": ("CDghpRrTtUu", {"--chdir", "--chroot", "--close-from", "--command-timeout", "--group", "--host",
                             "--other-user", "--prompt", "--role", "--type", "--user"}),
    "nohup": ("", set()),
    "nice": ("n", {"--adjustment"}),
    "time": ("fo", {"--format", "--output"}),
    "timeout": ("sk", {"--signal", "--kill-after"}),
    "gtimeout": ("sk", {"--signal", "--kill-after"}),
    "caffeinate": ("tw", set()),
    "stdbuf": ("eio", {"--error", "--input", "--output"}),
    "doas": ("Cu", set()),
    "xargs": ("EIJLnPRSsad", {"--arg-file", "--delimiter", "--max-args", "--max-procs", "--max-chars",
                              "--process-slot-var"}),
}
# The launchers that run their arguments as a command were none of these, so `nohup git push`, `xargs
# git push` and `timeout 30 git push` were commands named nohup, xargs and timeout to every gate
# (claude-config#1478). Their option letters are the macOS and GNU versions' together: xargs -I, -J,
# -L, -n, -P, -E, -R, -S, -s (BSD) and -a, -d (GNU) take a value; nice -n; GNU time -f and -o;
# timeout -s and -k, then a duration (POSITIONALS); caffeinate -t and -w. rtk's `proxy` subcommand
# runs the words after it as they stand (rtk 0.31.0 `rtk proxy --help`: its options -v, -u,
# --skip-env and -h take no value), so past_runners reads through it.
#
# The words a runner takes after its options and before the command: timeout's duration. Each is
# one word as the shell cuts it (past_word), so a duration or a count written with blanks in it
# (`timeout $(( 60 )) cmd`, `repeat $[ 1 ] cmd`) is passed over whole. Cut at its first blank,
# the rest of such a word would be taken for the command's name, and the command behind it
# judged by nothing (claude-config#3772).
POSITIONALS = {"timeout": 1, "gtimeout": 1}
# What a $[ ] may not hold for its end to be told by counting its brackets.
BRACKET_UNTOLD = frozenset("'\"\\`(){}\n")
if MODIFIERS_PAST:
    # zsh's modifiers run the word after them as exec and command do, so each is passed over as
    # a runner is, its name read with its quotes off as zsh reads it (`"noglob" gh pr merge 7`
    # runs gh).
    for _word in ZSH_MODIFIERS:
        RUNNERS.setdefault(_word, ("", set()))
if ZSH_PAST:
    # `repeat N` runs the command after its count.
    RUNNERS["repeat"] = ("", set())
    POSITIONALS["repeat"] = 1
# rtk's subcommands that hand their words, joined by blanks, to `sh -c` (rtk 0.31.0, run on echo:
# `rtk err err x` answers "sh: err: command not found", and `rtk test 'echo a; echo b'` prints both).
# Read as a runner's, their words were a program named err, test or summary, so `rtk err ./ship.sh`
# and `rtk test git push` ran a script and a push no gate read (claude-config#3772). They are a
# wrapper's string instead (wrapped(), _rtk). So is the one word rtk's proxy cuts into a command at
# its blanks: `rtk proxy 'git push'` runs git push, where a runner's reading saw a program named
# "git push".
RTK_SHELL = {"err", "test", "summary"}


def _rtk_one_word(after):
    """Whether the command rtk proxy is handed, past its own options, begins with a word holding a
    blank, which rtk cuts into the command's words."""
    s = after
    while True:
        s = past_redirects(s)
        opt, after_opt = first_word(s)
        if opt is None:
            return False
        if not opt.startswith("-") or opt == "-":
            return any(ch.isspace() for ch in opt)
        s = after_opt
        if opt == "--":
            w, _ = first_word(past_redirects(s))
            return w is not None and any(ch.isspace() for ch in w)


def _rtk(rest):
    """wrapped() for a command that is rtk's own (past_runners left it standing): the string rtk err,
    test or summary hands sh, or the one word rtk proxy cuts into a command; None for any other."""
    try:
        words, bare = split_as_written(rest)
    except ValueError:
        raw = rest.split()
        return ("rtk", None, WHY_QUOTE) if any(w in RTK_SHELL or w == "proxy" for w in raw[1:]) else None
    return _read_both_ways(_rtk_words, words, bare)


def _rtk_words(words):
    k = 1
    # rtk's own options, passed over as past_runners passes them.
    while k < len(words) and words[k].startswith("-"):
        k += 1
        if words[k - 1] == "--":
            break
    if k >= len(words) or not (words[k] in RTK_SHELL or words[k] == "proxy"):
        return None
    sub = words[k]
    k += 1
    while k < len(words) and words[k].startswith("-") and words[k] != "-":
        k += 1
        if words[k - 1] == "--":
            break
    args = words[k:]
    if not args or (sub == "proxy" and not any(ch.isspace() for ch in args[0])):
        return None
    return ("rtk " + sub, " ".join(args), "")


class _TokenPieces:
    """The token a _LongWordLexer is reading, kept as its pieces. shlex adds one character at a
    time to a string it holds, which copies the whole token each time, so the time to read one word
    grows with the square of its length (claude-config#5301)."""
    __slots__ = ("pieces",)

    def __init__(self, pieces):
        self.pieces = pieces

    def __iadd__(self, more):
        self.pieces.append(more)
        return self

    def __bool__(self):
        return any(self.pieces)

    def __eq__(self, other):
        return "".join(self.pieces) == other

    __hash__ = None


class _LongWordLexer(shlex.shlex):
    """shlex.shlex reading each token in time linear in its length, and otherwise exactly as shlex
    does: its own read_token runs unchanged, on a token that grows by adding a piece rather than by
    copying the string. Whether every token, error and position agree is
    test-shell-words-long-word.sh's."""

    @property
    def token(self):
        return self._token

    @token.setter
    def token(self, value):
        self._token = value if value.__class__ is _TokenPieces else _TokenPieces([value] if value else [])

    def read_token(self):
        tok = shlex.shlex.read_token(self)
        return tok if tok is None else "".join(tok.pieces)


# Past this length a text is read by _LongWordLexer. Below it shlex's own copying costs less than
# the pieces do, so a command of ordinary length is read by shlex itself.
LONG_TEXT = 4096


def shlex_lexer(text, punctuation_chars=False):
    """shlex.shlex(text, posix=True, punctuation_chars=...), reading a long text in linear time."""
    return (_LongWordLexer if len(text) > LONG_TEXT else shlex.shlex)(
        text, posix=True, punctuation_chars=punctuation_chars)


def shlex_split(text):
    """shlex.split(text, posix=True), reading a long text in linear time."""
    lex = shlex_lexer(text)
    lex.whitespace_split = True
    lex.commenters = ""
    return list(lex)


def first_word(s):
    """(the first word of s with its quotes removed, the text after it as written), or (None, s)."""
    s = join_continuations(s).lstrip()
    if not s:
        return None, s
    lex = shlex_lexer(s)
    lex.whitespace_split = True
    lex.commenters = ""
    try:
        w = lex.get_token()
    except ValueError:
        return None, s
    if w is None:
        return None, s
    return w, s[lex.instream.tell():]


def past_word(s):
    """s from the end of its first word on, as the shell cuts that word: a quoted string, a
    substitution in either spelling, an arithmetic expansion in either spelling ($(( )), $[ ]), a
    ${ } and anything else in parentheses are each part of the word with the blanks they hold.
    None when where the word ends cannot be told: it opens something that never closes, or its
    $[ ] holds more than plain text and brackets of its own."""
    s = join_continuations(s).lstrip()
    end = _word_end(s, 0, s + "\n")
    return None if end is None else s[end:]


def _word_end(s, i, probe):
    """Where the word of s that starts at i ends, as past_word cuts it, or None when that cannot
    be told. probe is s and one character more: _past answers the length of its text both for a
    piece that closes on the last character and for one that never closes, so it reads a text
    one character longer. A caller reading every word of a long command keeps one probe, where
    past_word would copy what is left of the text for each word."""
    n = len(s)
    while i < n and not s[i].isspace():
        c, nx = s[i], s[i + 1:i + 2]
        if c == "\\":
            i += 2
        elif c == "$" and nx == "[":
            depth, i = 1, i + 2
            while depth:
                if i >= n or s[i] in BRACKET_UNTOLD:
                    return None
                depth += (s[i] == "[") - (s[i] == "]")
                i += 1
        elif c in "'\"`(" or (c == "$" and nx in ("'", "{")):
            i = _past(probe, i)
            if i > n:
                return None
        else:
            i += 1
    return min(i, n)


def past_runners(rest, passed=None, unread=None):
    """The command past any runner in front of it (RUNNERS: rtk, env, sudo, nohup, xargs, timeout and
    the rest, rtk proxy included), each with its options, and the NAME=value
    settings env or sudo gives it, which are the command's own assignments as much as a leading one.
    A runner whose command cannot be read from its words (env -S, which splits a string into one; a
    runner whose count or duration cannot be read to its end, past_word) is left as it stands, the
    command then being that runner's. When passed is a list, each runner passed over is appended to
    it as (its name, the text after its own options), for rtk_field. When unread is a list, the text
    from the count or duration a runner is left standing for is appended to it, for count_starts."""
    assigns = []
    for _ in range(8):
        w, after = first_word(rest)
        if w is None or w.split("/")[-1] not in RUNNERS:
            break
        values, longs = RUNNERS[w.split("/")[-1]]
        s = after
        while True:
            # A redirection among the runner's own options is the shell's, as one before its
            # command is: `env 2>/dev/null -u X gh pr merge 7` was a command named -u, and `timeout
            # 2>/dev/null 30 git push` took the redirection for the duration (claude-config#3252).
            s = past_redirects(s)
            opt, after_opt = first_word(s)
            if opt is None:
                return rest, assigns
            if w.split("/")[-1] == "repeat":
                # zsh reads no option of repeat's: the word after it is the count whatever it
                # starts with, so `repeat -1+2 cmd` runs cmd once.
                break
            if opt == "--":
                s = after_opt
                break
            if opt == "-":
                s = after_opt
                continue
            if opt.startswith("--"):
                if opt.split("=", 1)[0] == "--split-string":
                    return rest, assigns
                if "=" not in opt and opt in longs:
                    _, after_opt = first_word(after_opt)
                s = after_opt
                continue
            if opt.startswith("-") and len(opt) > 1:
                letters = opt[1:]
                if w.split("/")[-1] == "env" and "S" in letters:
                    return rest, assigns
                at = next((k for k, ch in enumerate(letters) if ch in values), None)
                # A value flag takes the rest of its word, or the next word when it ends the word.
                if at is not None and at == len(letters) - 1:
                    _, after_opt = first_word(after_opt)
                s = after_opt
                continue
            break
        name = w.split("/")[-1]
        for _ in range(POSITIONALS.get(name, 0)):
            at = past_redirects(s)
            s = past_word(at)
            if s is None:
                # Left standing as env -S is, and count_starts gives what may run behind it.
                if unread is not None:
                    unread.append(at)
                return rest, assigns
        if name == "rtk":
            sub_word, after_sub = first_word(past_redirects(s))
            if sub_word in RTK_SHELL or (sub_word == "proxy" and _rtk_one_word(after_sub)):
                # Handed to sh, or cut into words by rtk itself: the command is rtk's own, a
                # wrapper whose string wrapped() reads (_rtk).
                if passed is not None:
                    passed.append((name, past_redirects(s)))
                return rest, assigns
            if sub_word == "proxy":
                # rtk proxy runs the words after its own options as they stand. rtk is then not the
                # command's last runner, so `rtk proxy init` is a program named init, not rtk's.
                s = after_sub
                while True:
                    s = past_redirects(s)
                    opt, after_opt = first_word(s)
                    if opt is None or not opt.startswith("-") or opt == "-":
                        break
                    s = after_opt
                    if opt == "--":
                        break
                rest = s
                continue
        if passed is not None:
            passed.append((name, past_redirects(s)))
        more, s = past_head(s)
        assigns.extend(more)
        rest = s
    return rest, assigns


# ---- gh and git: which subcommand a command runs -----------------------------------------------
# The ONE reading of which gh or git subcommand a command runs (claude-config#1188). Every gate asks
# it: the merge gates through lib/merge-selector.py, the bash gates through lib/push-scope.sh
# (ps_runs_gh, ps_runs_git, and the push, commit and add questions built on them), the issue gates
# through gh_issue_scan.py, so a spelling one gate sees is seen by all. Each gate used to read the
# command by WORD POSITION, gh then pr then create as its first three words, git then a few options
# then push, each with its own idea of what may stand in front, and the copies disagreed: the merge
# gates read gh's flags in front of the subcommand (#1186) while the closing keyword check did not,
# and the push gates read rtk in front of git while nothing read env or sudo. test-gh-reader.sh fails
# on a hook that matches a gh or git subcommand by word position again.
#
# Both are read from the command's own name on: past reserved words (then, do, !), leading
# assignments and any rtk, env or sudo in front, by command_rest, the one reading of those. A
# subshell or group opener glued to the name, `(git push`, is the crude cut's and is not part of it.
#
# gh takes a subcommand's flags written IN FRONT of it: `gh -R o/x pr create`, `gh pr -R o/x create`,
# `gh -X PUT api repos/o/x/pulls/7/merge` (measured on gh 2.89.0, 2026-10-14). Its command library
# (cobra) finds the subcommand by passing over the flags first, then hands every flag, wherever it
# stood, to that subcommand. Cobra passes over a flag with no `=` in it as one that TAKES the next
# word, unless it is a flag it knows takes none, and at the head of a gh command those are only gh's
# own --help (-h) and --version (`gh help` lists no other flag of its own). A word of more than two
# characters after a single dash (`-Rowner/x`, `-XPUT`) carries its value. So `gh --squash pr merge 7`
# is a command named merge to gh, which it has none of, and it runs nothing (measured: `gh --web pr
# view 1` answers `unknown command "view"`).
GH_NO_VALUE = {"--help", "-h", "--version"}
# gh's other names for its commands (claude-config#2398), each read from the ALIASES section of the
# command's own help on gh 2.89.0 (`gh <group> --help`, `gh <group> <action> --help`, for every group
# and action `gh help` lists), and read here as the long form, so every gate asking gh_command or
# tool_field about `gh issue create` is asking about `gh issue new` too. `gh pr new` and `gh issue
# new` were read as (pr, new) and (issue, new), which no gate judged as a create, so text posted
# through them skipped the work names check and an issue filed through them skipped the milestone,
# priority and category check.
#
# GH_GROUP_ALIASES is every other name of a command group. GH_ACTION_ALIASES is every alias of an
# action that writes (create, delete, checkout), keyed by the group's long name. The aliases of list
# (`ls` in 17 groups) are left as written on purpose: list writes nothing, and a gate that reads list
# as a harmless read would pass `gh pr ls` where it now asks, which this change must never do. An alias
# a level further down (`gh repo autolink new`) is past the two words this reading names.
GH_GROUP_ALIASES = {
    "a11y": "accessibility", "cs": "codespace", "at": "attestation", "rs": "ruleset", "ext": "extension",
    "extensions": "extension", "agent": "agent-task", "agents": "agent-task", "agent-tasks": "agent-task",
}
GH_ACTION_ALIASES = {
    ("pr", "new"): "create", ("issue", "new"): "create", ("release", "new"): "create",
    ("gist", "new"): "create", ("repo", "new"): "create", ("secret", "remove"): "delete",
    ("variable", "remove"): "delete", ("pr", "co"): "checkout",
}


def gh_long_form(sub, act):
    """(sub, act) as gh's long names: a group alias and a write action's alias read as what gh runs
    for them (GH_GROUP_ALIASES, GH_ACTION_ALIASES); anything else unchanged."""
    sub = GH_GROUP_ALIASES.get(sub, sub)
    return sub, GH_ACTION_ALIASES.get((sub, act), act)


# git's own options in front of its subcommand that take the next word as their value (`git -C <dir>
# push`, `git -c k=v commit`); every other option there stands alone. The subcommand is the first
# word that is not an option (git.c handle_options).
GIT_VALUED = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--config-env", "--attr-source"}


def gh_path(words):
    """The words after `gh` as gh reads them: (sub, act, front, after). sub and act are the
    subcommand and its action as cobra finds them, by their long names (gh_long_form), empty when
    absent (`api` takes no action), front
    is the words written in front of the action, in order, for the subcommand to read as its own,
    and after is every word after the action (after `api` for gh api)."""
    path, front, redirections = [], [], []
    j, n = 0, len(words)
    while j < n:
        w = words[j]
        if w == "--":
            break
        if w.startswith("-") and len(w) > 1:
            front.append(w)
            takes = "=" not in w and w not in GH_NO_VALUE and (w.startswith("--") or len(w) == 2)
            if takes and j + 1 < n:
                front.append(words[j + 1])
                j += 1
            j += 1
            continue
        k = redirection_words(words, j)
        if k:
            redirections.extend(words[j:j + k])
            j += k
            continue
        w, glued = glued_cut(w)
        path.append(w)
        j += 1
        if glued:
            k = 0 if REDIRECT_WORD.match(glued).group(1) or j >= n else 1
            redirections.extend([glued] + words[j:j + k])
            j += k
        if len(path) == 2 or path[0] == "api":
            break
    sub, act = gh_long_form(path[0] if path else "", path[1] if len(path) > 1 else "")
    return sub, act, front, words[j:] + redirections


# Where a redirection glued to a word starts in it: its < or >, or the & of an &>.
GLUED_AT = re.compile(r"&(?=>)|[<>]")


def redirection_words(words, j):
    """How many of words from j on are one redirection, as shlex.split or shell_tokens leaves one:
    1 for an operator with its target (`2>/dev/null`), 2 for an operator whose target is the next
    word (`>` then `/dev/null`), 0 when words[j] is none (claude-config#3252)."""
    m = REDIRECT_WORD.match(words[j])
    if not m:
        return 0
    return 1 if m.group(1) or j + 1 >= len(words) else 2


def glued_cut(word):
    """(word, "") for a word holding no redirection, else (the word before the redirection glued to
    it, that redirection): `push>/dev/null` is push and >/dev/null (claude-config#3252). For the
    words a caller split itself, where the quotes are gone: no program, subcommand or action is
    named with a < or a > in it, so one read there is the shell's."""
    m = GLUED_AT.search(word, 1)
    return (word[:m.start()], word[m.start():]) if m else (word, "")


def git_path(words):
    """The words after `git` as git reads them: (sub, front, after). sub is the subcommand (empty
    when there is none), front git's own options before it, after every word after it.

    A redirection written before the subcommand is the shell's and no subcommand (claude-config
    #3252): `git 2>/dev/null push` and `git > /dev/null push` were subcommands named 2>/dev/null and
    >, so no push to any gate. Passed over, it is given with the words after the subcommand, where a
    redirection written last has always stood, and so is one glued to the subcommand."""
    j, n = 0, len(words)
    front, redirections = [], []
    while j < n:
        k = redirection_words(words, j)
        if k:
            redirections.extend(words[j:j + k])
            j += k
        elif words[j].startswith("-") and words[j] != "-":
            k = 2 if words[j] in GIT_VALUED else 1
            front.extend(words[j:j + k])
            j += k
        else:
            break
    if j >= n:
        return "", words[:n], []
    sub, glued = glued_cut(words[j])
    j += 1
    if glued:
        k = 0 if REDIRECT_WORD.match(glued).group(1) or j >= n else 1
        redirections = [glued] + words[j:j + k] + redirections
        j += k
    return sub, front, words[j:] + redirections


def tool_read(words):
    """For one command's words from its own name on (past reserved words, assignments and runners):
    ("gh", sub, act, front, after) for gh, ("git", sub, "", front, after) for git, by name or by
    path; None for any other command."""
    if not words:
        return None
    name = words[0].lstrip("({").split("/")[-1]
    if name == "gh":  # gh-reader: the one reading of which program a command runs
        return ("gh",) + gh_path(list(words[1:]))
    if name == "git":  # gh-reader: the one reading of which program a command runs
        sub, front, after = git_path(list(words[1:]))
        return ("git", sub, "", front, after)
    return None


def git_read(words):
    """tool_read's (sub, front, after) when the command is git; None otherwise."""
    found = tool_read(words)
    return found[1:2] + found[3:] if found and found[0] == "git" else None  # gh-reader: the one reading


def git_command(words):
    """tool_command's (sub, front, after) when the command is git; None otherwise."""
    found = tool_command(words)
    return found[1:2] + found[3:] if found and found[0] == "git" else None  # gh-reader: the one reading


def tool_command(words):
    """tool_read for one command's words as a caller split them, from its first word: past reserved
    words, leading assignments and any rtk, env or sudo in front, read by command_rest, so a caller
    with words of its own (gh_issue_scan.py, merge-selector.py, push-scope.sh's add reader) sees
    `rtk gh issue create` and `env GH_TOKEN=x gh pr merge` exactly as the bash gates do. A
    redirection shell_tokens marked (Redirection) is written back as one, so it is taken out with
    its target as the bash gates' is (tool_words, claude-config#3322); any other word that only
    looks like one is a word, as it always was."""
    text = rejoin(words)
    if not text:
        return None
    rest, _ = command_rest(text)
    return tool_read(tool_words(rest))


def command_settings(words):
    """The NAME=value settings one command's words give the program it runs, in the order written:
    those written before it and those env or sudo gives it, read by command_rest from the text
    tool_command reads, so what is a setting and where the program stands are one reading. A caller
    that looked for the program's name among its own words took a setting whose folder has that
    name, `GIT_WORK_TREE=/srv/repo/git git checkout`, for the program (claude-config#3947). Each is
    given as the caller's word was, and they are cut where command_rest joins them, at a line
    break, so a value holding one is cut there too."""
    text = rejoin(words)
    return [a for a in command_rest(text)[1].split("\n") if a] if text else []


def rejoin(words):
    """One command's words as a caller split them, written back as the shell would read the same
    words, or "" for none. A subshell or group opener glued to the first is the crude cut's and is
    dropped, but for the brace of a first word that is a brace expansion. The word read as the
    command's name is written with its braces bare where a shell may expand them, and then so is
    each word behind it that holds such braces, so the reading sees them (claude-config#5128). An
    assignment keeps its name outside the quotes, `NAME='a b'`, so command_rest still reads it as
    one: quoted whole, as shlex.join quotes it, `env GH_TOKEN="a b" gh issue create` read as a
    command named GH_TOKEN=a b (the lessons review of #1188)."""
    if not words:
        return ""
    first = words[0].lstrip("({")
    if not isinstance(words[0], Redirection) and _may_expand(words[0].lstrip("(")):
        # A brace expansion, never the crude cut's opener, so its brace stays on it.
        first = words[0].lstrip("(")
    words = ([first] if first else []) + list(words[1:])
    # A redirection's operator shell_tokens read outside quotes (Redirection) is written bare
    # wherever it stands, so the reading takes it out with its target (claude-config#3322). Any
    # other word is quoted, a `>` a caller's own split left among them included, since nothing says
    # whether that one was quoted as written.
    pieces = [str(w) if isinstance(w, Redirection) else
              w[:m.end()] + shlex.quote(w[m.end():]) if m else shlex.quote(w)
              for w, m in ((w, ASSIGNMENT.match(w)) for w in words)]
    # A redirection in front of the command's name (claude-config#2235) is written as one, its
    # operator bare, so command_rest passes over it: quoted, `2>/dev/null gh issue create` read as a
    # command named 2>/dev/null and no gate built on these words saw the create. A word is written
    # bare only while it is the word read as the command's name, so the words after the name, and a
    # `>` that is a runner's option value (`sudo -p '>' gh`), read exactly as they always did.
    starts, at = [], 0
    for p in pieces:
        starts.append(at)
        at += len(p) + 1
    for _ in words:
        text = " ".join(pieces)
        rest = command_rest(text)[0]
        k = starts.index(len(text) - len(rest)) if rest and len(text) - len(rest) in starts else None
        bare = _redirect_bare(words[k]) if k is not None else None
        if bare is None and k is not None:
            # A redirection glued to the name, `git>/dev/null` as shlex.split leaves it, is written
            # as the name and then the redirection, so command_rest reads the name (claude-config
            # #3252): quoted whole, it was a program of that name and no gate saw what it ran.
            name, glued = glued_cut(words[k])
            if name and glued:
                bare = shlex.quote(name) + " " + _redirect_bare(glued)
        if bare is None and k is not None and not isinstance(words[k], Redirection) and _may_expand(words[k]):
            # The shell expands braces in the name before the program holding these words runs
            # (`find . -exec {gh,pr} merge 7 \;`), and quoted whole the name was a program called
            # {gh,pr} that no gate asked about (claude-config#5128). Whether the braces were
            # quoted as written is not in the words, so they are read as the shell may.
            bare = _brace_bare(words[k])
            if bare == pieces[k]:
                # What the braces of the name make can be a runner, and the program is then a
                # later word, which the shell expands the same (`{env,-i} {gh,pr} merge 7`).
                # Which word that is cannot be told here, so each later word in braces is
                # written bare for the reading to expand or mark.
                pieces[k + 1:] = [_brace_bare(w) if not isinstance(w, Redirection) and _may_expand(w) else p
                                  for w, p in zip(words[k + 1:], pieces[k + 1:])]
                return " ".join(pieces)
        if bare is None or bare == pieces[k]:
            return text
        grew = len(bare) - len(pieces[k])
        pieces[k] = bare
        starts[k + 1:] = [s + grew for s in starts[k + 1:]]
    return " ".join(pieces)


def _redirect_bare(word):
    """word written as the redirection it is, its operator bare and its target quoted (a word as
    shlex.split leaves `2>/dev/null`, or the operator alone, as shell_tokens gives `2>`), or None when
    it is no redirection (claude-config#2235)."""
    m = REDIRECT_OPERATOR_REJOIN_WRITES_BARE.match(word)
    if not m:
        return None
    return word[:m.end()] + (shlex.quote(word[m.end():]) if m.end() < len(word) else "")


def shell_tokens(text, commenters="", partial=False):
    """text's words and operators as shlex's punctuation lexer cuts them, quotes removed, except that
    a descriptor number written against its redirection stays one token with it: `2>/dev/null` is
    `2>` and `/dev/null`, where `2 >/dev/null` is `2`, `>` and `/dev/null` (claude-config#2235).

    The lexer cuts both into the same three tokens, so a reader of them could not tell `2>/dev/null gh
    issue create`, a create, from `2 >/dev/null gh`, a command named 2. Whether the number ended at
    the operator or at a space is what the lexer holds back after it: the operator it read and pushed
    back, or nothing. A lexer keeping no such record reads every number before an operator as its
    descriptor, the reading that sees the command after it. Raises ValueError as shlex does.

    A redirection's operator written outside quotes is given as a Redirection (claude-config#3322),
    which is the same text and compares as it always did: the lexer cuts `>` and `'>'` into the same
    token, so a reader of the tokens could not tell the shell's redirection from a word, and
    tool_command could not take one out without taking a quoted message with it. Told apart by the
    text the lexer read for the token, which is the token itself only when nothing in it was quoted
    or escaped. A lexer that does not say how far it has read marks none, and every token is then
    the word it always was.

    commenters and partial are lib/merge-selector.py's, which read its tokens with a lexer of its own
    until #3322: a # starts a comment for it, and its walk stops at the first token the lexer cannot
    read and keeps the ones before it, where every other caller is given the ValueError."""
    lexer = shlex_lexer(text, punctuation_chars=True)
    lexer.whitespace_split = True
    lexer.commenters = commenters
    out, glue, at, bare_before = [], False, 0, False
    while True:
        try:
            tok = lexer.get_token()
        except ValueError:
            if partial:
                return out
            raise
        if tok is None:
            return out
        held = getattr(lexer, "_pushback_chars", None)
        bare = False
        if held is not None:
            try:
                end = lexer.instream.tell() - len(held)
            except (AttributeError, OSError, ValueError):
                end = None
            if end is not None:
                bare = text[at:end].strip() == tok
                at = end
        if glue and tok[:1] in ("<", ">"):
            joined = out[-1] + tok
            out[-1] = Redirection(joined) if bare and bare_before and LEADING_REDIRECT.fullmatch(joined) else joined
        else:
            out.append(Redirection(tok) if bare and LEADING_REDIRECT.fullmatch(tok) else tok)
        bare_before = bare
        glue = tok.isdigit() and (held is None or any(c in "<>" for c in held))


class Redirection(str):
    """A redirection's operator as shell_tokens read it outside quotes, the descriptor number
    written against it included (`>`, `2>`, `&>`, `<<<`). Its target is the token after it. The same
    text as the plain token, so a caller comparing or matching tokens reads what it always did; only
    rejoin asks which kind it is (claude-config#3322)."""
    __slots__ = ()


def wrapped_words(words):
    """wrapped() for one command's words as a caller split them (gh_issue_scan.py): past reserved
    words, assignments and runners, (wrapper, string, why) when it hands a string to a shell, eval or
    env -S, else None (claude-config#1478)."""
    text = rejoin(words)
    return wrapped(command_rest(text)[0]) if text else None


def gh_command(words):
    """tool_command's (sub, act, front, after) when the command is gh; None otherwise."""
    found = tool_command(words)
    return found[1:] if found and found[0] == "gh" else None  # gh-reader: the one reading


def tool_field(rest, passed=None):
    """One command's reading for lib/push-scope.sh, from its text from its own name on (command_rest):
    tool 0x1d sub 0x1d act 0x1d its words joined by 0x1f, or "" when it runs neither gh nor git. For
    git, act is why its subcommand cannot be placed, or empty where it can (git_unplaced, which
    reads the runners passed over in front of the command from passed). A gh
    command's words are the flags written in front then the words after the action, all the
    subcommand's own; a git command's are the words after its subcommand, git's own options in front
    being read by git_dir. No word is a redirection, wherever one was written (tool_words,
    claude-config#3322)."""
    found = tool_read(tool_words(rest))
    if found is None:
        return ""
    tool, sub, act, front, after = found
    words = front + after if tool == "gh" else after
    if tool == "git":  # gh-reader: the one reading of which program a command runs
        act = git_unplaced(rest, passed)
    return tool + "\x1d" + sub + "\x1d" + act + "\x1d" + "\x1f".join(words)


# ---- a git command whose subcommand cannot be placed (claude-config#5456) ------------------------
# git_path takes the first word behind git's own options for the subcommand, as git does, and a
# gate then asks whether that word is push. A word the shell makes as it runs is none the gates
# can ask that of: a brace range (`git pus{h..h}`), a substitution (`git $(echo push)`), a
# variable, a pattern. Neither is a plain word git's settings can make another name for push (`git
# -c alias.p=push p`), nor a word read where the subcommand is not: behind an option no reading
# knows, which may take the next word as its value, or behind a substitution written bare, whose
# output the shell cuts into words of its own (`git -C $(echo . push) origin x`). xargs adds
# words nothing reads, so behind it a git with no subcommand written, or a push, is not placed
# either. Such a command is marked in its field, where a gh command's action stands and git has
# none, and a merge gate refuses it by name (mt__git_unplaced in lib/merge-target.sh).

# The commands git ships, as `git --list-cmds=main,nohelpers` lists them. git runs its own
# command of a name before any alias of that name, so none of these is ever an alias. A name
# missing here is refused as one that may be.
GIT_OWN_COMMANDS = frozenset((
    "add am annotate apply archimport archive backfill bisect blame branch bugreport bundle cat-file "
    "check-attr check-ignore check-mailmap check-ref-format checkout checkout-index cherry "
    "cherry-pick clean clone column commit commit-graph commit-tree config count-objects credential "
    "credential-cache credential-netrc credential-osxkeychain credential-store cvsexportcommit "
    "cvsimport cvsserver daemon describe diagnose diff diff-files diff-index diff-pairs diff-tree "
    "difftool fast-export fast-import fetch fetch-pack filter-branch fmt-merge-msg for-each-ref "
    "for-each-repo format-patch fsck fsck-objects gc get-tar-commit-id grep hash-object help hook "
    "http-backend http-fetch http-push imap-send index-pack init init-db instaweb interpret-trailers "
    "log ls-files ls-remote ls-tree mailinfo mailsplit maintenance merge merge-base merge-file "
    "merge-index merge-octopus merge-one-file merge-ours merge-recursive merge-recursive-ours "
    "merge-recursive-theirs merge-resolve merge-subtree merge-tree mergetool mktag mktree "
    "multi-pack-index mv name-rev notes p4 pack-objects pack-redundant pack-refs patch-id pickaxe "
    "prune prune-packed pull push quiltimport range-diff read-tree rebase receive-pack reflog refs "
    "remote remote-ext remote-fd remote-ftp remote-ftps remote-http remote-https repack replace "
    "replay request-pull rerere reset restore rev-list rev-parse revert rm send-email send-pack "
    "shell shortlog show show-branch show-index show-ref sparse-checkout stage stash status "
    "stripspace submodule subtree switch symbolic-ref tag unpack-file unpack-objects update-index "
    "update-ref update-server-info upload-archive upload-pack var verify-commit verify-pack "
    "verify-tag version whatchanged worktree write-tree"
).split())
# git's own options in front of its subcommand that take no value.
GIT_FLAGS = frozenset((
    "--version -v --help -h --html-path --man-path --info-path -p --paginate -P --no-pager "
    "--no-replace-objects --no-lazy-fetch --no-optional-locks --no-advice --bare "
    "--literal-pathspecs --glob-pathspecs --noglob-pathspecs --icase-pathspecs"
).split())
# Those written with their value glued on.
GIT_GLUED = re.compile(r"--(?:git-dir|work-tree|namespace|exec-path|config-env|attr-source|list-cmds)=")
GIT_SUB_PLAIN = re.compile(r"[a-z][a-z0-9-]*\Z")
# A word that is all arguments of the function, or the script, it stands in: "$@", $*, $1, "${@:2}".
OWN_ARGUMENTS = re.compile(r"(?:\$[@*0-9]|\$\{[@*0-9][^{}$`]*\})+\Z")


def _runs_bare(word):
    """Whether a word as written holds a substitution outside quotes: $( ), a backquote, <( )
    or >( ). The shell cuts what one prints into words, so the word can be several, or none."""
    probe, i, n = word + "\n", 0, len(word)
    while i < n:
        c, nx = word[i], word[i + 1:i + 2]
        if c == "\\":
            i += 2
        elif c == "`" or (c in "$<>" and nx == "("):
            return True
        elif c in "'\"" or (c == "$" and nx in ("'", "{")):
            i = _past(probe, i)
        else:
            i += 1
    return False


def _plain_word(word):
    """One word as written with its quotes removed, or None where it is no one word."""
    try:
        cut = shell_split(word)
    except ValueError:
        return None
    return cut[0] if len(cut) == 1 else None


def git_in_capitals(rest):
    """Whether a command's own name is git written with a capital (GIT, Git): a file system that
    ignores capitals runs it as git, and no reading here reads it as git."""
    name = (first_word(rest)[0] or "").split("/")[-1]
    return name != "git" and name.lower() == "git"  # gh-reader: the one reading of which program a command runs


def git_unplaced(rest, passed=None):
    """Why the subcommand of one git command cannot be placed, from its text from its own name
    on (command_rest) and the runners passed over in front of it, or "" where it can:

      word    the subcommand is no plain word: the shell makes it as it runs
      own     the subcommand is the arguments of the function or script it stands in. A gate
              refuses it in a typed command and leaves it alone in a script file
      front   a word in front of the subcommand is a substitution written bare, or a word
              whose end cannot be told
      option  an option in front of the subcommand is none of git's that this reading knows
      alias   the subcommand is a plain word that is no command of git's own
      xargs   xargs hands git words nothing reads, and no subcommand is written or it is push

    The words are read as written, one at a time, to the subcommand and no further: a commit
    message behind it can hold a quote that never closes. A command whose braces the reading
    writes out, all of them (braced_command), is not judged as typed: the command made is read
    as a command of its own, and this is asked of that one (`git a{dd,dd} -A` is `git add -A`)."""
    s = join_continuations(unredirected(rest)[0])
    if "{" in s:
        made = braced_command("", rest)
        if made and made[0] is not None and not made[1]:
            return ""
    probe, n = s + "\n", len(s)
    behind_xargs = any(p[0].split("/")[-1] == "xargs" for p in passed or ())
    i = 0

    def word():
        nonlocal i
        while i < n and s[i].isspace():
            i += 1
        if i >= n:
            return ""
        end = _word_end(s, i, probe)
        if end is None:
            return None
        at, i = i, end
        return s[at:end]

    word()  # git's own name
    while True:
        w = word()
        if w is None:
            return "front"
        if w == "":
            return "xargs" if behind_xargs else ""
        plain = _plain_word(w)
        if plain is None or _runs_bare(w):
            # An option, or a value glued to one, stands in front; any other word stands where
            # the subcommand does.
            return "front" if w.startswith("-") else "word"
        if plain.startswith("-") and plain != "-":
            if plain in GIT_VALUED:
                value = word()
                if value is None or (value and _runs_bare(value)):
                    return "front"
                continue
            if plain in GIT_FLAGS or GIT_GLUED.match(plain):
                continue
            return "option"
        if OWN_ARGUMENTS.match(plain):
            return "own"
        if not GIT_SUB_PLAIN.match(plain):
            return "word"
        if plain not in GIT_OWN_COMMANDS:
            return "alias"
        return "xargs" if behind_xargs and plain == "push" else ""


def rtk_field(passed):
    """The reading of a command whose LAST runner is rtk, from the runners command_rest passed over:
    "rtk" 0x1d its subcommand 0x1d 0x1d the words after it joined by 0x1f, or "" (claude-config#1468).

    rtk is read as a runner because `rtk git push` runs git push, but `rtk init` runs a subcommand of
    rtk's own, and read as a runner it was a command named init, which nothing could tell from a bare
    init. It is asked only where tool_field found neither gh nor git, so a gate asking about those
    reads them exactly as before. rtk's own options in front of its subcommand (`rtk -v init`) were
    passed over with it, as rtk itself passes over them."""
    if not passed or passed[-1][0] != "rtk":
        return ""
    after = join_continuations(passed[-1][1])
    try:
        words = shell_split(after)
    except ValueError:
        words = after.split()
    if not words:
        return ""
    return "rtk\x1d" + words[0] + "\x1d\x1d" + "\x1f".join(words[1:])


def capitals_field(rest):
    """The reading of a command whose own name is git written with a capital (git_in_capitals):
    "capitals" 0x1d the name as typed 0x1d 0x1d, or "" (claude-config#5456). No reading here reads
    it as git, so no question about git answers for it, and the field is how a gate that refuses
    it by name knows it. It is asked only where tool_field found neither gh nor git, and before
    rtk_field: rtk runs the program its first word names, so `rtk GIT push` is this command too."""
    if not git_in_capitals(rest):
        return ""
    return "capitals\x1d" + (first_word(rest)[0] or "").split("/")[-1] + "\x1d\x1d"


def program_field(text):
    """(the command from its own name on, its assignments, its reading) for one command's text: the
    gh or git reading (tool_field), else git's name in capitals (capitals_field), else rtk's own
    subcommand (rtk_field), else ""."""
    passed = []
    rest, assigns = command_rest(text, passed)
    return rest, assigns, tool_field(rest, passed) or capitals_field(rest) or rtk_field(passed)


def _may_be_named_for_a_setting_or_a_closer(text):
    return not ADDS_NAME and bool(SUBSCRIPTED_WORD.search(text) or (ZSH_PAST and CLOSER_FIRST.match(text.lstrip(" \t\n("))))


def _command_behind_what_names_it(text, rest):
    if not _may_be_named_for_a_setting_or_a_closer(text):
        return None
    passed = []
    behind, assigns = _command_rest(text, passed, True, True, True)
    return (behind, assigns, passed) if behind.strip() and behind != rest else None


def _text_from_the_command_behind(text, rest):
    if not _may_be_named_for_a_setting_or_a_closer(text):
        return text
    behind = _command_behind_what_names_it(text, command_rest(text)[0])
    if behind is None or behind[0] != rest:
        return text
    written = text.lstrip(" \t\n(")
    if ZSH_PAST:
        written = _past_closer(written)
    settings = _behind_subscripted_settings(written)
    if settings is not None:
        written = " ".join(settings[0] + [settings[1]])
    passed = []
    if command_rest(written, passed)[0] == rest and [name for name, _ in passed] == [name for name, _ in behind[2]]:
        return written
    return rest


# ---- commands a wrapper runs: a shell's -c string, eval, env -S (claude-config#1478) ------------
# Every gate read only the commands in command position, so a command another program runs from a
# string was text to all of them: `bash -c 'git push --force'`, `eval "git push"`, `env -S 'git
# push'`. The string is a command line in its own right, so it is read as one, by commands(), in the
# directory the wrapper runs in, and its commands are records of the reading after the wrapper's own,
# recursively up to MAX_DEPTH. A wrapper whose string cannot be read is reported, naming it, so a
# gate refuses rather than passes what it cannot see (check-wrapped-commands.sh): a variable or a
# substitution where the string's command should be (`bash -c "$CMD"`), a quote that never closes, a
# shell reading its commands from its input (a pipe, a here string, a heredoc), wrapping past
# MAX_DEPTH, or an eval that changes directory, since eval runs in the shell around it and every
# directory read after it would be wrong. A mention (echo, a grep pattern, a commit message, a
# heredoc body no shell reads its commands from) is no command, so it is never a wrapper. A shell
# reading its commands from a heredoc is reported the same, and its body's commands are records
# all the same (claude-config#4497, below).
SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
# A shell's long options that take the next word as their value.
SHELL_VALUED = {"--rcfile", "--init-file"}
# A word that is a redirection, with its target attached (group 1) or in the next word.
REDIRECT_WORD = re.compile(r"\d*(?:<<<|<<-?|<>|<&|>&|>>|&>>?|<|>)(.*)\Z", re.S)
REDIRECT_WORD_TO_ITS_BAR = re.compile(r"\d*(?:<<<|<<-?|<>|<&|>>&\||>&\||>>\||>&|>>|>\||&>>?\|?|<|>)(.*)\Z", re.S)
MAX_DEPTH = 5
WHY_VARIABLE = "its command is a variable or a substitution, known only as it runs"
WHY_QUOTE = "it holds a quote that never closes"
WHY_INPUT = "it reads its commands from its input (a pipe, a here string, a heredoc or a file)"
WHY_DEEP = "it is wrapped more than %d deep" % MAX_DEPTH
WHY_EVAL_CD = "it changes directory in the shell around it, so where the commands after it run cannot be told"
WHY_FILE = "it runs the script file %s, whose commands are in the file, not the command"
WHY_EXECDIR = "it runs its command in the directory of each file it finds, which cannot be told"
WHY_UNENDED = "its %s command never ends with ; or {} +"
WHY_REDIRECTION_WORD = ("one of its quoted words opens on a redirection, and which of its words is the command "
                        "line it runs cannot be told")
WHY_BRACE = "its name is written with braces the shell expands, in a form that cannot be worked out before it runs"
WHY_BRACE_WORD = "one of its words is written with braces the shell expands, in a form that cannot be worked out before it runs"

# A script run by its path, or sourced, is a script file run by a shell (claude-config#1623):
# `./build.sh && git push` runs the file's commands as `bash ./build.sh && git push` does, and no gate
# reads the file either way. A command word holding a slash is run as that file, never looked up on
# PATH, so it is a path; the word alone says so, and no file is opened or even looked for, which keeps
# the reading the same for a file the command itself writes first, and costs nothing per command.
# Three kinds of path are no script file of their own. One named git, gh or rtk, which every gate
# reads by that name wherever it lives (`/opt/homebrew/bin/gh pr merge 7` is a merge to all of them).
# A shell, eval, env or an argument runner by its path, read as that program above. And a program in
# one of PROGRAM_DIRS, the directories the system and Homebrew install programs in, which run what the
# same name run bare runs, and a bare name was never read as a script. The path is normalised first,
# so `/usr/bin/../../tmp/x.sh` is in /tmp. `source` and `.` run a file's commands in the shell itself.
# The wrapper is named `direct` for a path and `source` for either spelling of the builtin; the reason
# is WHY_FILE, the one a shell running a script file gives, so the refusal, its record and the
# declared scripts (data_blanked) treat the two alike.
PROGRAM_DIRS = ("/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/System/",
                "/Library/Developer/CommandLineTools/", "/usr/local/bin/", "/usr/local/sbin/",
                "/opt/homebrew/bin/", "/opt/homebrew/sbin/")
READ_BY_NAME = {"git", "gh", "rtk"}


def _script_run(word, rest):
    """(wrapper, None, why) for a command whose own word runs a script file, by its path or by
    source or `.`, else None (claude-config#1623)."""
    rest = join_continuations(rest)
    if word in ("source", "."):
        try:
            operands = shell_split(rest)[1:]
        except ValueError:
            return ("source", None, WHY_QUOTE)
        if operands and operands[0] == "--":
            operands = operands[1:]
        return ("source", None, WHY_FILE % operands[0]) if operands else None
    if "/" not in word or word.split("/")[-1] in READ_BY_NAME:
        return None
    # An array assignment or append (`args+=(x/y)`, `a=(x/y)`) is no command, though split() leaves it,
    # and neither is a word whose name before its first slash holds = or : (a URL, `k=v/x`): the
    # guard's fast path (check-wrapped-commands.sh RUNS_FILE_WORD) passes those over too, so the two
    # agree on what a path is.
    if SETS_OR_ADDS.match(word) or any(ch in word.split("/")[0] for ch in "=:"):
        return None
    if word.startswith("/") and (os.path.normpath(word) + "/").startswith(PROGRAM_DIRS):
        return None
    return ("direct", None, WHY_FILE % word)


def count_starts(rest):
    """Each text the command may begin at behind a runner past_runners left standing because where
    its count or duration ends cannot be told: the text from each blank behind the count's first
    character on. None for any other command. Each is a text of its own to whoever reads it:
    joined into one, a quote the count holds pairs with a quote of the command, and the words
    between them are read as a string (claude-config#3772)."""
    unread = []
    past_runners(join_continuations(rest), None, unread)
    if not unread:
        return None
    return [s for s in (unread[0][m.end():] for m in re.finditer(r"\s+", unread[0])) if s]


def wrapped(rest):
    """(wrapper, string, why) for one command, from its own name on (command_rest), that runs a string
    as a command line, else None. wrapper names it (`bash -c`, `eval`, `env -S`, or the shell's name
    when it reads its input, `direct` or `source` for a script file run by its path or sourced, the
    runner's name for one whose count or duration cannot be read to its end);
    string is the command line it runs, None when there is none to read; why is "" when the string
    can be read, else the reason it cannot. A runner whose count cannot be read to its end has no
    string and the reason given for words that cannot be cut, with texts to read all the same:
    count_starts gives them."""
    rest = join_continuations(rest)
    name, _ = first_word(rest)
    if name is None:
        raw = rest.split(None, 1)
        name = raw[0].strip("'\"") if raw else ""
    word, name = name, name.split("/")[-1]
    if name == "rtk":
        return _rtk(rest)
    if name == "builtin":
        # Met by a caller that asks for builtin as the command's name (MODIFIERS_NAME); for every
        # other it is passed over before here wherever a word stands behind it. bash and zsh run
        # the builtin the next word names, so `builtin eval '...'` and `builtin command bash -c
        # '...'` hand the same string over as those words do without it (claude-config#4507).
        # The record keeps builtin as its first word.
        read, after = first_word(rest)
        if read is None:
            return (name, None, WHY_QUOTE)
        return wrapped(command_rest(after)[0]) if after.strip() else None
    if name in POSITIONALS and count_starts(rest) is not None:
        # No one string is what it runs: the command may begin at any word behind the count's
        # first, and each such text is read apart from the others (count_starts).
        return (name, None, WHY_QUOTE)
    if name not in SHELLS and name not in ("eval", "env") and name not in ARGUMENT_RUNNERS:
        return _script_run(word, rest)
    try:
        words, bare = split_as_written(rest)
    except ValueError:
        if name == "env" and "-S" not in rest and "--split-string" not in rest:
            return None
        return (name, None, WHY_QUOTE)
    if name == "eval":
        args = words[1:]
        if args and args[0] == "--":
            args = args[1:]
        return ("eval", " ".join(args), "") if args else None
    if name == "env":
        return _env_split_string(words)
    if name in ARGUMENT_RUNNERS:
        return _read_both_ways(ARGUMENT_RUNNERS[name], words, bare)
    return _either_reading(_shell_runs(name, _shell_use(words, bare, REDIRECT_WORD_TO_ITS_BAR)),
                           _shell_runs(name, _shell_use(words)))


def _shell_runs(name, use):
    if use is None:
        return None
    has_c, reads_input, operands, _ = use
    if has_c:
        return (name + " -c", operands[0], "") if operands else None
    if operands and not reads_input:
        # A script file: its commands are in the file, not the command, and no gate reads files.
        return (name, None, WHY_FILE % operands[0])
    return (name, None, WHY_INPUT)


def _past_redirections(words, bare, redirection):
    kept, k = [], 0
    while k < len(words):
        m = redirection.match(words[k]) if k else None
        if m and (bare is None or m.start(1) <= bare[k]):
            k += 1 if m.group(1) else 2
            continue
        kept.append(words[k])
        k += 1
    return kept


def _read_both_ways(reading, words, bare):
    as_written = _past_redirections(words, bare, REDIRECT_WORD_TO_ITS_BAR)
    found = reading(as_written)
    as_before = _past_redirections(words, None, REDIRECT_WORD)
    return found if as_before == as_written else _either_reading(found, reading(as_before))


def _either_reading(found, before):
    if before is None or before == found:
        return found
    if found is None:
        return before
    why = found[2] or before[2]
    if found[1] is None or before[1] is None or found[1] == before[1]:
        return (found[0], before[1] if found[1] is None else found[1], why)
    text, told_apart = _both_in_one_text(before[1], found[1])
    both = _TwoReadings(text)
    both.readings = (before[1], found[1])
    both.why = why
    return (found[0], both, why if told_apart else why or WHY_REDIRECTION_WORD)


class _TwoReadings(str):
    pass


LINE_AFTER = "shell_words_line_after"


def _both_in_one_text(before, found):
    alone = _cut_of(before)
    if alone is None:
        return before, False
    in_a_shell_of_its_own = "(\n" + before + "\n)"
    if _cut_of(in_a_shell_of_its_own + "\n" + LINE_AFTER) == alone + [("", LINE_AFTER)]:
        return in_a_shell_of_its_own + "\n" + found, True
    with_a_line_after = _cut_of(before + "\n" + LINE_AFTER)
    if with_a_line_after and with_a_line_after[:-1] == alone and with_a_line_after[-1][1] == LINE_AFTER:
        return before + "\n" + found, False
    return before, False


def _cut_of(text):
    if "<<" in text:
        return None
    headers, _SUB_BODIED[0] = _SUB_BODIED[0], None
    try:
        cut = _commands_read(text, wholes=[],
                             substitutions_read=(SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD, set()))
    except Unreadable:
        return None
    finally:
        _SUB_BODIED[0] = headers
    return [(d, t.strip()) for d, t in cut]


def _string_records(string, d, depth, scripts, fields, unheld, feed, own):
    inner, crude = [], False
    for one in getattr(string, "readings", (string,)):
        handed, handed_crude = _records(one, d, depth, scripts, fields, unheld, feed, own)
        inner.extend(handed)
        crude = crude or handed_crude
    return inner, crude


def _shell_use(words, bare=None, redirection=REDIRECT_WORD):
    """(has_c, reads_input, operands, asks_input) for a shell's words, its name first, or None for
    one that only prints its version or its help. has_c says it was given -c; reads_input that a
    redirection gives it an input or it was given -s; operands are its words that are no option and
    no redirection; asks_input that it was given -s, so its commands come from its input whatever
    its operands are."""
    has_c, reads_input, asks_input, operands, options = False, False, False, [], True
    k = 1
    while k < len(words):
        w = words[k]
        m = redirection.match(w)
        if m and bare is not None and has_c and not operands and m.start(1) > bare[k]:
            m = None
        if m:
            if w.lstrip("0123456789").startswith("<"):
                reads_input = True
            k += 1 if m.group(1) else 2
            continue
        if options and w in ("--", "-"):
            options = False
        elif options and w in ("--version", "--help"):
            return None
        elif options and w.startswith("--"):
            k += 1 if w not in SHELL_VALUED else 2
            continue
        elif options and w[:1] in ("-", "+") and len(w) > 1:
            letters = w[1:]
            if w[0] == "-" and "c" in letters:
                has_c = True
            if w[0] == "-" and "s" in letters:
                reads_input = asks_input = True
            k += 1 + letters.count("o") + letters.count("O")
            continue
        else:
            options = False
            operands.append(w)
        k += 1
    return has_c, reads_input, operands, asks_input


# ---- a heredoc a shell reads its commands from (claude-config#4497) ------------------------------
# `bash <<'EOF'`, a line holding a command, `EOF` runs that command, and so does the same heredoc
# given to `cat` with nothing else and piped to a shell. The body is in the command, so it is read:
# its commands are records after the shell's own, one wrapper deeper, as a -c string's are. The
# shell's record keeps WHY_INPUT, the reason it always had, so whoever refused a shell reading its
# input still does, and a gate that judges each command now judges the body's as well.
#
# Read: every heredoc the shell's own command opens on its standard input, and every one a `cat`
# or `cat -` holding no other word opens on its own while piped straight into the shell. Only where
# the shell takes its commands from its input: no -c, and no script file unless -s is given. Where
# more than one heredoc feeds it, bash reads the last and zsh reads them all one after another, and
# zsh reads a heredoc beside any other input redirection or pipe too (test-shell-words-heredoc-
# shell.sh runs each under both), so the bodies are read joined in order and the last alone as well.
#
# An unquoted body reaches the shell with the outer shell's work done on it. The backslashes the
# outer shell removes (before a backslash, a dollar sign, a backquote and a line break) are taken
# out here. What a variable or a substitution in it becomes is not known, so those are left as
# written, as they are in a -c string in double quotes. A body that cannot be read to its end is
# cut crudely, as any text is, and makes the whole reading a crude one, because the body is in no
# record's text for a caller to search.
#
# The other texts a line hands a shell (a here string, a pipe, a file the line writes) are read by
# _Fed. A text nobody can tell before it runs, such as a filter's output, leaves the shell's record
# with WHY_INPUT and nothing after it, and the reading says it may leave a command out.
HEREDOC_LOOSE_ESCAPE = re.compile(r"\\([\\$`\n])")


def _fed_bodies(s, part, spans, bodies, line_break):
    """The body of each heredoc one command opens on its standard input, in the order they are
    written, each as the command is handed it. part is the command's entry of commands()'s parts,
    and spans and bodies what the same reading gave for spans and heredocs."""
    out = []
    for at, _ in part["openers"]:
        j = at
        while j > part["start"] and s[j - 1].isdigit():
            j -= 1
        if j < at and (j == part["start"] or s[j - 1] in " \t\n") and int(s[j:at]) != 0:
            continue  # a heredoc on another descriptor
        for k, (opener, _, _) in enumerate(spans):
            if opener != at:
                continue
            quoted, _, body = bodies[k]
            if s.startswith("<<-", at):
                body = line_break.join(line.lstrip("\t") for line in body.split(line_break))
            if not quoted:
                body = HEREDOC_LOOSE_ESCAPE.sub(lambda m: "" if m.group(1) == "\n" else m.group(1), body)
            out.append(body)
    return out


# ---- the other ways a shell is handed its commands (claude-config#4507) --------------------------
# A shell runs whatever reaches it as its commands: a pipe from `echo` or `printf`, a here string,
# a heredoc that reaches it through `cat` or `tee`, a group or a subshell piped into it, a process
# substitution given as its script or its input, and a file an earlier command of the same line
# writes and it then runs, reads or is piped. So do `source` and `.`, and a file run by its path.
# Where that text is written in the command it is read: its commands are records after the shell's
# own, one wrapper deeper, the shell's record keeping its reason, as for a heredoc (#4497 above).
#
# Read as written: what `echo` prints of its words, `printf` of a format that is `%s`, `%s\n` or
# holds no `%`, `cat` of its input or of a file the line writes, `tee` of its input, a group's or
# a subshell's commands one after another, a here string's word. A variable or a substitution in
# such a text is left as written, as it is in a -c string in double quotes.
#
# Where a shell is handed commands this cannot tell (a pipe from any other program, `sed` over a
# heredoc, a file the line does not write, an `echo` holding a backslash, which shells print
# differently, a file appended to or written twice), the reading says so itself: it is a crude
# one, which every caller answers as a line it could not read, by the words the line holds. A
# shell handed nothing by the line (no pipe, no input redirection) reads the session's input, and
# nothing is said of it.
STDIN_FILES = frozenset(("/dev/stdin", "/dev/fd/0", "/proc/self/fd/0"))
FEED_REDIRECT = re.compile(r"(\d*|\{[A-Za-z_][A-Za-z0-9_]*\})(<<<|<<-?|<>|<&|>&|>>|>\||&>>?|<|>)[ \t]*(.*)\Z", re.S)
# The runners that leave the command behind them printing what it prints alone.
FEED_RUNNERS = frozenset(("command", "exec", "env", "nohup", "nice", "time", "stdbuf", "sudo", "doas", "caffeinate"))
ECHO_OPTION = re.compile(r"-[neE]+\Z")
PRINTF_EACH = re.compile(r"%s((?:\\n)?)\Z")
GROUP_OPENS = re.compile(r"\{(?:\s|\Z)")
# The first word of a command that opens, continues or closes a compound command.
COMPOUND_INSIDE = frozenset(("{", "if", "while", "until", "for", "case", "select", "do", "then", "else", "elif"))
COMPOUND_OPENS = frozenset(("{", "if", "while", "until", "for", "case", "select"))
COMPOUND_CLOSES = frozenset(("}", "fi", "done", "esac"))
PATH_UNTOLD = frozenset("$`~*?[")
_NOT_PIPED = object()
_NOT_WRITTEN = object()


class _Fed:
    """What one reading of a command line says of the text each of its commands is handed. s is
    the line, cut what commands() gave for it, and parts, spans and bodies what the same reading
    gave for parts, spans and heredocs. doubt turns True where a text a shell is handed could not
    be told, and stays True. made turns True where such a text is in a file the line itself writes
    before a command of it reads the file, so no reading of the file on disk holds it either; its
    caller sets it False before asking about each command."""

    def __init__(self, s, cut, parts, spans, bodies):
        self.s, self.cut, self.parts, self.spans, self.bodies = s, cut, parts, spans, bodies
        self.line_break = "\n" if "\n" in s else FLAT_BREAK
        self.doubt = False
        self.made = False
        self._stages = {}
        self._busy = set()

    def _stage(self, k):
        """(the runners in front of the command at parts[k], its words with no redirection, its
        redirections each as (descriptor, operator, target as written), whether a backslash
        stands in its words), or None where its words cannot be cut."""
        if k not in self._stages:
            p, passed, got = self.parts[k], [], None
            try:
                rest = command_rest(self.s[p["start"]:p["end"]], passed)[0]
                plain, taken = unredirected(rest)
                redirs = []
                for r in taken:
                    m = FEED_REDIRECT.match(r)
                    redirs.append((m.group(1), m.group(2), m.group(3).strip()) if m else ("", "?", r))
                words = shell_split(join_continuations(plain))
                while words[:1] == ["builtin"]:
                    words = words[1:]
                got = ([name for name, _ in passed], words, redirs, "\\" in plain)
            except ValueError:
                pass
            self._stages[k] = got
        return self._stages[k]

    def _path(self, k, word):
        """The file a word of the command at parts[k] names, for telling two names of one file."""
        try:
            cut = shell_split(word)
        except ValueError:
            return word
        if len(cut) != 1:
            return word
        name, d = cut[0], self.cut[k][0]
        if PATH_UNTOLD & set(name):
            return name
        if name.startswith("/") or not d:
            return os.path.normpath(name)
        return os.path.normpath(os.path.join(d, name))

    def _held(self, key, work):
        """work(), or None where the same question is already being answered further out."""
        if key in self._busy:
            return None
        self._busy.add(key)
        try:
            return work()
        finally:
            self._busy.discard(key)

    def output(self, k, writing=False):
        """Each text the command at parts[k] writes to its standard output, in order, or None
        where what it writes cannot be told. writing asks it of a command whose output a
        redirection sends to a file, for what that file then holds."""
        stage = self._stage(k)
        if stage is None:
            return None
        runners, words, redirs, escaped = stage
        if not words or any(name not in FEED_RUNNERS for name in runners):
            return None
        if not writing and any((op in (">", ">>", ">|", ">&") and desc in ("", "1")) or op in ("&>", "&>>")
                               for desc, op, _ in redirs):
            return None
        name, args = words[0].split("/")[-1], words[1:]
        if name == "echo":
            while args and ECHO_OPTION.match(args[0]):
                args = args[1:]
            if escaped or any("\\" in a for a in args):
                self.doubt = True
            return [" ".join(args) + "\n"]
        if name == "printf":
            if args[:1] == ["--"]:
                args = args[1:]
            if not args or args[0].startswith("-"):
                return None
            each = PRINTF_EACH.match(args[0])
            if each:
                end = "\n" if each.group(1) else ""
                return ["".join(a + end for a in args[1:]) or end]
            if "%" in args[0]:
                return None
            text = args[0].replace("\\n", "\n").replace("\\t", "\t")
            if "\\" in text:
                self.doubt = True
            return [text]
        if name == "tee":
            if any(a.startswith("-") and a not in ("-", "-a", "-i", "--append", "--ignore-interrupts") for a in args):
                return None
            return self._held(("in", k), lambda: self.input(k)) if self.handed(k) else None
        if name == "cat":
            if any(a.startswith("-") and a != "-" for a in args):
                return None
            files = [a for a in args if a != "-"]
            if not files:
                return self._held(("in", k), lambda: self.input(k)) if self.handed(k) else None
            out = []
            for f in files:
                text = self.written(k, f)
                if text is _NOT_WRITTEN or text is None:
                    return None
                out.append(text)
            return out
        return None

    def sequence(self, members):
        """What the commands at these parts, one list in one shell, write between them, as one
        text, or None where it cannot be told."""
        out = []
        for j in members:
            how = self.parts[j]["how"]
            if how == "|":
                continue  # a stage of a pipeline, read through the stage it ends at
            if how not in (";", "\n", "&&", ")", "end", "#"):
                return None
            got = self.output(j)
            if got is None:
                return None
            if len(got) > 1:
                self.doubt = True  # bash hands a command its last input and zsh every one
            out.extend(got)
        return "".join(t if t.endswith("\n") or not t else t + "\n" for t in out) if members else None

    def piped(self, k):
        """Each text piped into the command at parts[k], _NOT_PIPED where nothing is, or None
        where something is and what cannot be told."""
        p = self.parts[k]
        before = self.s[:p["start"]].rstrip()
        if before.endswith("|&"):
            before = before[:-2].rstrip()
        elif before.endswith("|") and not before.endswith("||"):
            before = before[:-1].rstrip()
        else:
            return _NOT_PIPED
        at = next((j for j in range(k - 1, -1, -1) if self.parts[j]["end"] <= p["start"]), None)
        if at is None:
            return None
        q = self.parts[at]
        if q["scope"] == p["scope"]:
            if q["how"] != "|":
                return None
            if self.s[q["start"]:q["end"]].strip() != "}":
                return self.output(at)
            # A group: its commands back to the { that opens it.
            depth, members = 1, []
            for j in range(at - 1, -1, -1):
                if self.parts[j]["scope"] != p["scope"]:
                    continue
                text = self.s[self.parts[j]["start"]:self.parts[j]["end"]].strip()
                members.insert(0, j)
                if text == "}":
                    depth += 1
                elif GROUP_OPENS.match(text):
                    depth -= 1
                    if not depth:
                        text = self.sequence(members)
                        return None if text is None else [text]
            return None
        if q["scope"][:-1] == p["scope"] and before.endswith(")"):
            # A subshell closed just before the pipe: the commands written directly in it.
            text = self.sequence([j for j in range(at + 1) if self.parts[j]["scope"] == q["scope"]])
            return None if text is None else [text]
        return None

    def substituted(self, k, span):
        """What the process substitution at span of the command at parts[k] writes, or None."""
        p = self.parts[k]
        text = self.sequence([j for j in range(k) if self.parts[j]["start"] >= span[0] + 2
                              and self.parts[j]["end"] <= span[1] - 1
                              and len(self.parts[j]["scope"]) == len(p["scope"]) + 1])
        return None if text is None else [text]

    def input(self, k):
        """Each text the command at parts[k] is handed on its standard input, in the order a
        shell that reads them all reads them: what is piped to it, then its own heredocs, here
        strings and input files as written. What cannot be told is left out, and doubt says so."""
        stage = self._stage(k)
        if stage is None:
            self.doubt = True
            return []
        p, texts = self.parts[k], []
        piped = self.piped(k)
        if piped is None:
            self.doubt = True
        elif piped is not _NOT_PIPED:
            texts.extend(piped)
        heredocs = iter(_fed_bodies(self.s, p, self.spans, self.bodies, self.line_break))
        for desc, op, target in stage[2]:
            if desc not in ("", "0") or op[:1] != "<":
                continue
            got = None
            if op in ("<<", "<<-"):
                got = next(heredocs, None)
            elif op == "<<<":
                try:
                    word = shell_split(target)
                except ValueError:
                    word = []
                got = word[0] if len(word) == 1 else None
            elif op == "<":
                span = next((x for x in p["inner"] if self.s[x[0]:x[1]] == target and target.startswith("<(")), None)
                if span is not None:
                    got = self.substituted(k, span)
                else:
                    got = self.written(k, target)
                    got = None if got is _NOT_WRITTEN else got
                if got is not None:
                    texts.extend(got if isinstance(got, list) else [got])
                    continue
            if got is None:
                self.doubt = True
            else:
                texts.append(got)
        return [t if t.endswith("\n") else t + "\n" for t in texts]

    def handed(self, k):
        """Whether the line itself hands the command at parts[k] an input: a pipe into it or an
        input redirection of its own."""
        stage = self._stage(k)
        return self.piped(k) is not _NOT_PIPED or (
            stage is not None and any(desc in ("", "0") and op[:1] == "<" for desc, op, _ in stage[2]))

    def enclosed(self, k):
        """Whether the command at parts[k] stands in a subshell, a substitution or a compound
        command, whose input it is then handed where the line hands it none of its own."""
        p, depth = self.parts[k], 0
        if len(p["scope"]) > 1:
            return True
        for j in range(k, -1, -1):
            if self.parts[j]["scope"] != p["scope"]:
                continue
            first = (self.s[self.parts[j]["start"]:self.parts[j]["end"]].split() or [""])[0]
            if j < k and first in COMPOUND_CLOSES:
                depth += 1
            elif first in COMPOUND_INSIDE:
                if not depth:
                    return True
                depth -= first in COMPOUND_OPENS
        return False

    def written(self, k, word):
        """What the file a word of the command at parts[k] names holds when that command runs,
        where an earlier command of the line writes it: the text, None where what it wrote cannot
        be told, or _NOT_WRITTEN where no command of the line is seen to write it."""
        want, found, writers = self._path(k, word), _NOT_WRITTEN, 0
        for j in range(k):
            stage = self._stage(j)
            if stage is None:
                continue
            _, words, redirs, _ = stage
            for desc, op, target in redirs:
                if ((op in (">", ">>", ">|") and desc in ("", "1")) or op in ("&>", "&>>")) and self._path(j, target) == want:
                    got = self._held(("out", j), lambda: self.output(j, True))
                    found = None if got is None or op.endswith(">>") else "".join(got)
                    writers += 1
            if words and words[0].split("/")[-1] == "tee" and any(
                    not a.startswith("-") and self._path(j, a) == want for a in words[1:]):
                got = self._held(("in", j), lambda: self.input(j))
                found = None if got is None or any(a in ("-a", "--append") for a in words[1:]) else "".join(got)
                writers += 1
        if writers > 1:
            self.doubt = True
        if found is None or writers > 1:
            self.made = True
        return found

    def scripts(self, k, wrapper, why):
        """Each text to read as the commands the command at parts[k] is handed some other way
        than as a string of its own: [] when the line hands it none it can read. wrapper and why
        are what wrapped() gave for it: a shell that reads its input or runs a script file, or
        `source` or `direct` for a file sourced or run by its path."""
        stage = self._stage(k)
        if stage is None:
            return []
        p, words, name = self.parts[k], stage[1], script_file(why)
        if wrapper in SHELLS:
            # Its own words with no redirection among them, so a process substitution it is
            # handed as its input is not taken for a script file's name.
            at = next((n for n, w in enumerate(words) if w.split("/")[-1] in SHELLS), None)
            use = _shell_use(words[at:]) if at is not None else None
            if use is None or use[0]:
                self.doubt = self.doubt or at is None
                return []
            # A script file beside an input of its own is handed that input as its data.
            name = use[2][0] if use[2] and not use[3] else None
            first = next((w for w in words[at + 1:] if w[:1] not in ("-", "+")), "")
            if first.startswith("<("):
                name = first
        if wrapper != "direct" and (name or "").startswith("<("):
            # A process substitution as the script: the first one that is no redirection's target.
            targets = set(target for _, _, target in stage[2])
            span = next((x for x in p["inner"] if self.s.startswith("<(", x[0]) and self.s[x[0]:x[1]] not in targets), None)
            got = self.substituted(k, span) if span is not None else None
            if got is None:
                self.doubt = True
            return got or []
        if name is not None and name not in STDIN_FILES:
            got = self.written(k, name)
            if got is None:
                self.doubt = True
            return [] if got is None or got is _NOT_WRITTEN else [got]
        if not self.handed(k):
            # Handed nothing by the line itself: whatever a compound command or a subshell
            # around it is handed, which is not followed.
            self.doubt = self.doubt or self.enclosed(k)
            return []
        fed = [t[:-1] for t in self.input(k)]
        if not fed:
            return []
        return [self.line_break.join(fed)] + ([fed[-1]] if len(fed) > 1 else [])


def _options(words, values, longs, k=1):
    """The index of the first word past a program's own options from k: a short option taking a value
    (a letter in values) takes the rest of its word or the next word, a long one in longs the next
    word unless written with =, and -- ends them."""
    while k < len(words):
        w = words[k]
        if w == "--":
            return k + 1
        if w.startswith("--"):
            k += 2 if ("=" not in w and w in longs) else 1
            continue
        if w.startswith("-") and len(w) > 1:
            letters = w[1:]
            at = next((j for j, ch in enumerate(letters) if ch in values), None)
            k += 2 if at is not None and at == len(letters) - 1 else 1
            continue
        return k
    return k


def _find_exec(words):
    """wrapped() for find: the commands its -exec, -execdir, -ok and -okdir run, each ending at ; or
    at {} +, as one command line; None when it runs none."""
    out, label, why, k = [], "find -exec", "", 1
    while k < len(words):
        w = words[k]
        if w in ("-exec", "-execdir", "-ok", "-okdir"):
            end = k + 1
            while end < len(words) and not (words[end] == ";" or (words[end] == "+" and words[end - 1] == "{}")):
                end += 1
            if w.endswith("dir"):
                label, why = "find " + w, WHY_EXECDIR
            if end >= len(words):
                return (label if why else "find " + w, None, why or WHY_UNENDED % w)
            out.append(rejoin(words[k + 1:end]))
            k = end + 1
            continue
        k += 1
    return (label, "; ".join(out), why) if out else None


def _watch(words):
    """wrapped() for watch: its words, run by sh -c joined by spaces, or as they stand under -x."""
    k = _options(words, "nq", {"--interval", "--equexit"})
    if k >= len(words):
        return None
    as_words = any(w in ("-x", "--exec") or (w.startswith("-") and not w.startswith("--") and "x" in w[1:])
                   for w in words[1:k])
    return ("watch", rejoin(words[k:]) if as_words else " ".join(words[k:]), "")


SCRIPT_VALUED_LONGS = {"--echo", "--log-in", "--log-out", "--log-io", "--log-timing", "--logging-format",
                       "--output-limit"}


def _script(words):
    """wrapped() for script: util-linux's -c string, or macOS's command after the file it writes."""
    k = 1
    while k < len(words):
        w = words[k]
        if w in ("-c", "--command"):
            return ("script", words[k + 1], "") if k + 1 < len(words) else None
        if w.startswith("--command="):
            return ("script", w.split("=", 1)[1], "")
        if w.startswith("-") and not w.startswith("--") and "c" in w[1:]:
            rest = w[w.index("c") + 1:]
            if rest:
                return ("script", rest, "")
            return ("script", words[k + 1], "") if k + 1 < len(words) else None
        if w == "--":
            k += 1
            break
        if w.startswith("--"):
            k += 2 if ("=" not in w and w in SCRIPT_VALUED_LONGS) else 1
            continue
        if w.startswith("-") and len(w) > 1:
            letters = w[1:]
            at = next((j for j, ch in enumerate(letters) if ch in "tEIOBTmo"), None)
            k += 2 if at is not None and at == len(letters) - 1 else 1
            continue
        break
    operands = words[k:]
    return ("script", rejoin(operands[1:]), "") if len(operands) > 1 else None


PARALLEL_VALUED_LONGS = {"--jobs", "--arg-file", "--sshlogin", "--delimiter", "--max-args", "--max-replace-args",
                         "--max-lines", "--max-chars", "--joblog", "--results", "--tmpdir", "--workdir", "--wd",
                         "--timeout", "--retries", "--halt", "--delay", "--memfree", "--load", "--env",
                         "--tagstring", "--colsep", "--basefile", "--return", "--sshloginfile", "--sqlandworker"}


def _parallel(words):
    """wrapped() for GNU parallel: its command before :::, run by a shell; with none, each argument
    after ::: is a command line of its own; with neither, it reads its commands from its input."""
    k = _options(words, "jaSIdEnNPLs", PARALLEL_VALUED_LONGS)
    seps = (":::", "::::", ":::+", "::::+")
    end = next((j for j in range(k, len(words)) if words[j] in seps), len(words))
    if end > k:
        return ("parallel", " ".join(words[k:end]), "")
    if end < len(words) and words[end] == ":::":
        args = [a for a in words[end + 1:] if a not in seps]
        return ("parallel", "; ".join(args), "") if args else None
    return ("parallel", None, WHY_INPUT)


# The programs that run a command line made of their own arguments (claude-config#1478), as the mods'
# reader (mod-kit hooks/commands.ts) reads find -exec.
ARGUMENT_RUNNERS = {"find": _find_exec, "watch": _watch, "script": _script, "parallel": _parallel}


def _env_split_string(words):
    """wrapped() for env: the string its -S (--split-string) splits into the command, else None."""
    values, longs = RUNNERS["env"]
    k = 1
    while k < len(words):
        w = words[k]
        if w in ("-S", "--split-string") or w.startswith("--split-string="):
            if "=" in w:
                value, after = w.split("=", 1)[1], words[k + 1:]
            else:
                value, after = (words[k + 1] if k + 1 < len(words) else ""), words[k + 2:]
            break
        if w.startswith("-") and not w.startswith("--") and len(w) > 1:
            letters = w[1:]
            at = next((j for j, ch in enumerate(letters) if ch in values), None)
            if at is not None and letters[at] == "S":
                value = letters[at + 1:] or (words[k + 1] if k + 1 < len(words) else "")
                after = words[k + 1 + (0 if letters[at + 1:] else 1):]
                break
            k += 2 if at is not None and at == len(letters) - 1 else 1
            continue
        if w.startswith("--"):
            k += 2 if ("=" not in w and w in longs) else 1
            continue
        if ASSIGNMENT.match(w):
            k += 1
            continue
        return None
    else:
        return None
    return ("env -S", " ".join([value] + [shlex.quote(a) for a in after]), "")


# ---- the commands in a script file a command runs (claude-config#2301) ---------------------------
# A script file's commands are in the file, so no gate could read them, and `bash ./wrapper.sh`
# holding `git add -A` passed the add scope guard with no git word in the command at all. A caller
# that asks for it (every_command's scripts list) has each script file a command runs read off disk,
# its commands records of their own right after the script's record, in the directory the script runs
# in, recursively up to MAX_DEPTH. The script's own record keeps its reason (WHY_FILE), so whatever a
# gate refused for an unreadable script it still refuses: reading only ever adds commands. A file that
# is not there, cannot be read, is larger than SCRIPT_MAX_BYTES, is named through a variable, or is
# run by its path with a #! line naming no shell (a python script) is left unread, as before.
#
# A compiled program is left unread too (claude-config#3299). One run by its path was decoded as text
# and cut into commands: 616 of them for /Applications/BBEdit.app/Contents/Helpers/bbedit_tool, a
# Mach-O file, measured 2026-11-19, so a guard's verdict could turn on bytes that happened to spell
# a command. No shell reads such a file as commands: the kernel runs it, or the shell refuses it. A
# file is called compiled (compiled) only where that was measured, on 2026-11-21 with zsh 5.9, bash
# 3.2, dash and ksh on macOS: its first four bytes are a Mach-O or ELF magic number, and a NUL byte
# follows among its first COMPILED_HEAD bytes with nothing a shell ends a word at before it, as every
# real header has (the CPU type, or the ELF class, byte order and version, then a zero). And only
# for a file run by its path or handed to bash (COMPILED_RUNNERS), which refuse it: zsh, dash and a
# sourcing shell run its lines as commands, and sh and ksh are another shell on another machine, so
# for those it is read as before. Every narrower look alike is still read, because a shell does run
# it, each one measured the same day: a NUL only after the first line, bytes that are not UTF-8, the
# magic number with no NUL (`\x7fELF;cmd` runs cmd under all four shells), and a NUL after a word
# has ended (`\x7fELF;cmd;\0`, which ksh runs by its path). Reading those can only add commands, so
# no guard passes anything for this that it refused before. compiled_program is the reader's answer:
# script_text asks it before reading any file as a script, and a guard that wants to judge a compiled
# program at a path its own way can ask it too; left alone, it is a program whose commands nobody
# reads, as a python script is.
SCRIPT_MAX_BYTES = 256 * 1024
COMPILED_MAGIC = (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xfe\xed\xfa\xce",
                  b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"\x7fELF")
COMPILED_HEAD = 16
COMPILED_RUNNERS = ("direct", "bash")
_WORD_ENDS = frozenset(b" \t\r\n;&|()<>")
_WHY_FILE_HEAD, _, _WHY_FILE_TAIL = WHY_FILE.partition("%s")


def compiled(head):
    """Whether a file's first bytes are a compiled program's header, one no shell reads as commands
    when the file is run by its path or handed to bash (claude-config#3299)."""
    head = bytes(head[:COMPILED_HEAD])
    if head[:4] not in COMPILED_MAGIC:
        return False
    nul = head.find(b"\0", 4)
    return nul != -1 and not any(b in _WORD_ENDS for b in head[4:nul])


def _script_path(path, d):
    """The full path a script file's name stands for, run in directory d, or None when it cannot be
    told: a variable in its name, or a relative name with no absolute directory to resolve it against."""
    if "$" in path or "`" in path:
        return None
    path = os.path.expanduser(path)
    if not os.path.isabs(path):
        if not os.path.isabs(d or ""):
            return None
        path = os.path.join(d, path)
    return os.path.normpath(path)


def compiled_program(path, d, wrapper):
    """The full path of the file path names, run by wrapper in directory d, when it is a compiled
    program that wrapper never reads as commands (compiled, COMPILED_RUNNERS), else None: no such
    file, one that cannot be read, a script, or a file handed to a shell that runs its lines. It
    reads only the file's first bytes, so a program too large to read as a script is still named.
    script_text asks this before it reads any file as a script, so it is the one place the answer
    is made; a guard that wants to judge a compiled program its own way asks it the same way."""
    full = _script_path(path, d)
    if full is None or wrapper not in COMPILED_RUNNERS:
        return None
    try:
        if not os.path.isfile(full):
            return None
        with open(full, "rb") as f:
            head = f.read(COMPILED_HEAD)
    except OSError:
        return None
    return full if compiled(head) else None


def script_file(why):
    """The script file a WHY_FILE reason names, as written, or None for any other reason."""
    if why.startswith(_WHY_FILE_HEAD) and why.endswith(_WHY_FILE_TAIL) \
            and len(why) > len(_WHY_FILE_HEAD) + len(_WHY_FILE_TAIL):
        return why[len(_WHY_FILE_HEAD):len(why) - len(_WHY_FILE_TAIL)]
    return None


def script_text(path, d, wrapper):
    """(full path, text) of the script file path names, run by wrapper in directory d, or None when it
    cannot be read: not there, unreadable, too large, a variable in its name, a relative name with no
    absolute directory to resolve it against, a file run by its path whose #! names no shell, or a
    compiled program its wrapper never reads as commands (compiled_program, claude-config#3299)."""
    if compiled_program(path, d, wrapper):
        return None
    path = _script_path(path, d)
    if path is None:
        return None
    try:
        if not os.path.isfile(path):
            return None
        with open(path, "rb") as f:
            data = f.read(SCRIPT_MAX_BYTES + 1)
    except OSError:
        return None
    if len(data) > SCRIPT_MAX_BYTES:
        return None
    text = data.decode("utf-8", "replace")
    if wrapper == "direct" and text.startswith("#!"):
        line = text.split("\n", 1)[0][2:].split()
        names = [w.split("/")[-1] for w in line[:2]]
        if not any(n in SHELLS for n in names):
            return None
    return path, text


def glued_script(text):
    """The reason one command was reported as a script file run by its path before claude-config
    #3252, when that came only of a redirection holding a slash glued to its name (`git>/dev/null
    status`, read as a file named git>/dev/null); "" for any other command.

    The shell runs the program, and every other reading here now says so. But check-wrapped-commands.sh
    refuses a script file beside git, gh or rtk, so it refused these, and a refusal is not dropped as
    a side effect of a fix to the reader: that is a decision of its own, left to Dan in #3252's pull
    request. Until it is made the command keeps the report it had, word for word, beside its true
    reading. Delete this function and its one call to stop reporting it.

    This answers for the first word alone: whether a redirection is glued to it and the old reading
    took the whole word for a script file. It does not ask whether the command is a script file by
    its true reading, and for one that is (`./build.sh>log`) it returns the old words, which name
    ./build.sh>log. Its one caller, _records, asks only when the true reading is no script file, so
    those words reach no guard; a second caller must ask the same way."""
    if "<" not in text and ">" not in text:
        return ""
    rest = _command_rest(text, None, False)[0]
    word, _ = first_word(rest)
    if not word or not glued_cut(word)[1]:
        return ""
    old = _script_run(word, rest)
    return old[2] if old and old[0] == "direct" else ""


def headed_string(text):
    """(the wrapper, its string) for one command that hands a shell or eval a string and is read
    as that only because a function's header is passed over (claude-config#3252), else None.

    `f() { bash -c "..."` is the first command of f's body. Before #3252 it was a program named
    f(), so its string's commands were given to no caller, and they are records of their own now.
    A caller that reads such a string another way than as written (the Slack drafts gate, which
    fills in what the outer shell fills in) asks here which commands those are, so that what it
    sets aside is only ever a reading nobody had before. None for a command with no header in
    front, for one whose string cannot be read, and for one that was a wrapper with the header
    left where it is (a function named as a wrapper is, `eval () { ...`, read before as eval's
    string): what was read before stays every caller's to read as it did."""
    if wrapped(_command_rest(text, None, True, False)[0]) is not None:
        return None
    found = wrapped(command_rest(text)[0])
    if found is None or found[1] is None or found[2]:
        return None
    return found[0], found[1]


# ---- a brace expansion in a command's words (claude-config#5128, #5178) -------------------------
# bash expands braces before every other expansion and before it looks for the command's name, so
# `{gh,pr} merge 7` runs gh with pr, merge and 7. zsh does the same wherever it reads the word as
# a word: behind a runner or a modifier, and where the word does not begin with the brace (bash
# 3.2.57 and zsh 5.9; at the start of a command zsh opens a group at a leading brace instead).
# Read as a program named `{gh,pr}`, such a command is one no gate asks about by its name. Both
# shells expand every other word of the command the same way, so `git push {--force,origin}
# main` is a force push, and `nice -n {5,gh} pr merge 7` runs gh, whose name stands where the
# reading takes a runner's option value.
#
# The expansion only rewrites the text, so the command the shell runs is the command as typed
# with the braces of its words written out, and that text is read as a command line of its own
# (_brace_records): its commands are records right after the one typed, which stays as it was,
# settings, runners and reserved words in front included. A name in braces is written out
# first and alone, since what it makes decides which word is the name (`{command,-p} {gh,pr}
# merge 7`). Behind a plain name every pair is written out in the one text, so a command holding
# many adds one command, not one for each. A runner the cut split off in front of the brace is
# put back in front of the command made (`command {-p,gh} pr merge 7`), and the command made is
# read again for braces of its own.
#
# Only a form every shell that expands it expands alike is written out: one pair of braces
# holding two or more words, with nothing but plain characters in them, in front and behind.
# For the word read as the command's name those are BRACE_PLAIN. For every other word they are
# BRACE_AROUND, which adds the characters a shell reads only after the braces are written out
# (a tilde, an =, and the * and ? of a pattern), so the text made means to each shell what the
# text typed does, and one of the words in the braces may be empty where the word has more to
# it than the braces (`notes.txt{,.bak}`; alone, bash drops the empty word and zsh keeps it).
# A sequence ({1..3}), braces inside braces, a second pair, and a quote, a backslash, a
# variable or a substitution anywhere in the word are not worked out, nor are an empty word, a
# pattern or an = in the name. For a name in such braces the command as typed is a record once
# more, with the wrapper BRACE and WHY_BRACE, so a caller that refuses what cannot be read
# refuses it: the braces can spell any program without the line holding its name
# (`{g..g}{h..h}`), which is why check-wrapped-commands.sh refuses that record whatever else
# the command names. Another word in such braces is marked the same with WHY_BRACE_WORD, but
# only where what it makes can change what a gate judges. In front of the name, among a
# runner's own words, it can become the program (`nice -n {1..5} ls` runs a program named 2),
# so it is always marked. Behind a name typed plain it is that program's argument and nothing
# else, so it is marked in three places (_braces_judged). One is a command that is gh, git or
# rtk's own, whose words the gates read (`git push --forc{e..e} origin main`). One is a command
# that runs what its own words make (HANDS_ON: a shell, eval, a sourced file, find, watch,
# script, parallel, a runner left standing as env -S is), where the braces can make the option
# that hands a command on or the program handed, with no word of the line naming either (`find
# . -exe{c..c} "$E"git push`, `env -Sgit push --forc{e..e}`, `sh -{c..c} "$X"`). The
# third is a cd. Behind any other program it is left as typed (`echo {1..3}`, `mkdir -p
# src/{a,b}/{1..3}`, `ls "$dir"/{a,b}`, `flock x.lock git push --forc{e..e}`): no gate reads
# those words typed plain either, and a mark there refuses ordinary commands for nothing. It
# is left as typed too where it begins with plain text no option begins with (BRACE_HEAD),
# which every word its braces make begins with, behind rtk's own or behind a git subcommand
# that only reads (GIT_READS): `git show HEAD~{0..2}`, `git diff main -- src/{a,b}/{x,y}.ts`.
# A word whose end cannot be told, once any heredoc body in it is read past, ends the reading
# of the words, so braces anywhere from it on are braces not written out, marked by the same
# rule. Where such a word stands in front of the name, the words are read from the name on,
# where the reading of the command found it, and braces between the two mark the command.
# What can be written out still is, beside the mark, for a gate that judges the command
# itself. A command the braces make a cd of is marked with WHY_EVAL_CD, and a cd whose own
# words hold braces with WHY_BRACE_WORD, since each moves the commands after it and the
# directories read for them were read without it (handed two directories, bash goes to the
# first and zsh to neither).
#
# Not every word of a command's text is one the shells expand. A setting typed in front of the
# command keeps its braces in both shells, and so does everything in front of the first runner.
# The target of a redirection is never handed to the program: bash refuses the command and zsh
# writes each file. No shell expands braces in a test or in the word of a case, and the words
# in the head of a loop are a list its body reads through a variable (BRACE_NO_WORDS). Braces in
# those places are left as typed and nothing is marked, and neither is a {} behind the name,
# which no shell expands with a comma beside it or without.
BRACE = "brace"
BRACE_PLAIN = r"[A-Za-z0-9_./:@%+-]"
BRACE_NAME = re.compile(r"(%s*)\{(%s+(?:,%s+)+)\}(%s*)\Z" % ((BRACE_PLAIN,) * 4))
BRACE_AROUND = r"[A-Za-z0-9_./:@%+=*?~-]"
BRACE_WORD = re.compile(r"(%s*)\{(%s*(?:,%s*)+)\}(%s*)\Z" % ((BRACE_AROUND,) * 4))
BRACE_NO_WORDS = frozenset(("[[", "case", "for", "select", "foreach"))
def _may_expand(text):
    """Whether a text, its quotes already off, holds a { with a comma or two dots somewhere
    behind it and a } behind those. Wider than what bash expands (`{a}b,c{d}` is no expansion to
    it), so a name bash leaves as typed can be marked, and none it expands goes unmarked. Each
    is looked for once, from where the one before it was found, so a long text of braces that
    make no such shape is read once and not once from each brace."""
    at = text.find("{")
    if at < 0:
        return False
    ends = [k + size for k, size in ((text.find(",", at), 1), (text.find("..", at), 2)) if k >= 0]
    return bool(ends) and text.find("}", min(ends)) >= 0


def _pair_may_expand(word):
    """Whether a word, its quoted pieces already taken out, holds braces a shell may expand: a {
    with a comma or two dots behind it at its own depth and a } behind those, at that depth too.
    That is how bash looks for the end of a pair, so a } with no comma yet in front of it closes
    nothing (`{a},}` is `a}` and an empty word to it). The comma of `{owner},{repo}` and the dots
    of `HEAD@{1}..HEAD@{0}` stand between two pairs with no } behind them at that depth, and
    neither shell expands those. Two dots with no comma make a sequence only between ends a
    sequence can have (_no_sequence), so `--pretty=format:{%h..%s}` holds none. Wider than the
    shells where it says yes; test-gh-reader.sh holds what it says no to against both shells.

    The word is read once. Every { still open that the same count of later { and } has gone
    by is one entry of levels, the last entry the ones at their own depth, and an entry says
    whether a comma stood at that depth for any of them, whether two dots did, and where the
    first of them is."""
    levels = []
    for b, c in enumerate(word):
        if c == "{":
            levels.append([False, False, b])
        elif not levels:
            continue
        elif c == "}":
            comma, dots, start = levels[-1]
            if comma or (dots and not _no_sequence(word[start + 1:b])):
                return True
            if len(levels) > 1:
                levels.pop()
        elif c == ",":
            levels[-1][0] = True
        elif word.startswith("..", b):
            levels[-1][1] = True
    return False


SEQUENCE_END_UNREAD = frozenset("$`{}\0")


def _no_sequence(inner):
    """Whether the text between two braces, which holds two dots, is surely no sequence. The
    ends of a sequence are whole numbers or one character each, in bash and in zsh, so it is
    none where one of its two ends is two or more characters that are all ASCII, with no
    digit among them and none whose value the reading does not know (a $, a backquote, a
    brace, or the NUL _bare_word leaves for a piece the shell does not read bare). Only a
    text whose two dots are its only dots is judged: more can part the ends in another place
    (zsh takes `{...a}` for the characters from a dot to a) or add a step."""
    if inner.count(".") != 2:
        return False
    for end in inner.split(".."):
        if len(end) >= 2 and all(ord(c) < 128 and not c.isdigit() and c not in SEQUENCE_END_UNREAD for c in end):
            return True
    return False


BODY_BLANKED = frozenset("'\"`()$\\{}")


def _bodies_blanked(text):
    """text with every quote, backquote, parenthesis, $, backslash and brace in the body of each
    heredoc the commands cut finds written as an x, so its length and every index stay. A body is
    text to the shell, and _past follows no heredoc, so an apostrophe in a commit message handed
    as `"$(cat <<'EOF' ... EOF)"` reads to it as a quote that never closes."""
    spans = []
    try:
        commands(text, spans=spans)
    except Unreadable:
        return text
    if not spans:
        return text
    out = list(text)
    for _at, start, end in spans:
        for k in range(start, min(end, len(out))):
            if out[k] in BODY_BLANKED:
                out[k] = "x"
    return "".join(out)


def _brace_bare(word):
    """A word that holds braces a shell may expand, written so a reading of it sees them: its
    braces, its commas and its BRACE_PLAIN characters bare, and every other run quoted."""
    out, run = [], []
    for c in word:
        if c in "{}," or re.match(BRACE_PLAIN, c):
            if run:
                out.append(shlex.quote("".join(run)))
                run = []
            out.append(c)
        else:
            run.append(c)
    if run:
        out.append(shlex.quote("".join(run)))
    return "".join(out)


def _bare_word(word):
    """One word with every piece the shell does not read bare (an escaped character, a quoted
    string, a substitution, a ${ }) replaced by one NUL, so a brace left in it is one the shell
    may expand."""
    probe, out, i, n = word + "\n", [], 0, len(word)
    while i < n:
        c, nx = word[i], word[i + 1:i + 2]
        if c == "\\":
            out.append("\0")
            i += 2
        elif c in "'\"`(" or (c == "$" and nx in ("'", "{")):
            out.append("\0")
            i = _past(probe, i)
        else:
            out.append(c)
            i += 1
    return "".join(out)


def braced_command(front, rest):
    """For a command as (what stands in front of its own name, the command from that name on,
    as command_rest gives it): (made, why, named, behind, headed), or None where no word of it
    holds braces a shell may expand. made is the command with the braces the reading models
    written out, or None where it models none of them. why is "" or the reason the braces of a
    word are not written out: WHY_BRACE for the word read as the name, which BRACE_NAME reads,
    and WHY_BRACE_WORD for any other, which BRACE_WORD reads. named says the name holds braces.
    behind says every word that gave the reason stands behind a name typed plain, where it can
    be that program's argument and nothing else. headed says each of those words begins with
    plain text no option begins with (BRACE_HEAD), which every word its braces make begins with
    too, so none of them is an option.

    A name in braces is written out alone, with everything else as typed: what it makes decides
    which word is the name, so the other words are read once the command made is read again.
    For a plain name the words read are every word behind it and every word behind the first
    runner in front of it, which the shells expand as that runner's own words (`nice -n {5,gh}
    pr merge 7`). What stands in front of the first runner, the target of a redirection, and
    the words of a command named in BRACE_NO_WORDS with no runner in front are left as typed."""
    body = join_continuations(rest)
    name = body.lstrip()
    if "{" in name:
        after = past_word(name)
        if after is None:
            # Where the word ends cannot be told, so neither can what its braces make.
            if _may_expand(name.split(None, 1)[0]):
                return None, WHY_BRACE, True, False, False
        else:
            word = name[:len(name) - len(after)]
            if _may_expand(_bare_word(word)):
                m = BRACE_NAME.match(word)
                if not m:
                    return None, WHY_BRACE, True, False, False
                made = " ".join(m.group(1) + w + m.group(3) for w in m.group(2).split(","))
                return front + made + after, "", True, False, False
    text = spaced(join_continuations(front)) + body
    if "{" not in text:
        return None
    name_at = len(text) - len(name)
    scan, n = text, len(text)
    probe = scan + "\n"
    out, kept, i = [], 0, 0
    armed = target = found = behind = blanked = False
    headed, why = True, ""
    while True:
        while i < n and text[i].isspace():
            i += 1
        if i >= n:
            break
        at, end = i, _word_end(scan, i, probe)
        if end is None and not blanked and "<<" in text:
            # The word may hold a heredoc, whose body is read past as the text it is.
            blanked, scan = True, _bodies_blanked(text)
            probe = scan + "\n"
            end = _word_end(scan, i, probe)
        if end is None and at < name_at and not armed:
            # The reading of the command found its name past this word, so the words from the
            # name on are read from there. What stands between cannot be cut into words, and
            # a runner among them would have its own words expanded, so braces there are ones
            # whose making cannot be told. With no name the command is settings and
            # redirections alone, which run no program whatever their braces make.
            if name and _may_expand(scan[at:name_at].replace("{}", "")):
                found, why, headed = True, why or WHY_BRACE_WORD, False
            armed, i = True, name_at
            continue
        if end is None:
            # Where the word ends cannot be told, so neither can where the words behind it
            # start, nor what any braces from here on make.
            if (armed or at > name_at) and _may_expand(scan[at:].replace("{}", "")):
                found, headed = True, False
                behind = at > name_at and (behind or not why)
                why = why or WHY_BRACE_WORD
            break
        word, i = scan[at:end], end
        if at < name_at and not armed:
            plain = first_word(word)[0]
            armed = word not in RESERVED and plain is not None and plain.split("/")[-1] in RUNNERS
            continue
        if at == name_at:
            if not armed and first_word(word)[0] in BRACE_NO_WORDS:
                break
            continue
        if target:
            target = False
            continue
        m = LEADING_REDIRECT.match(word)
        if m:
            # Its target is the rest of the word, or the next word where it stands alone.
            target = m.end() == len(word)
            continue
        # A comma or two dots between two pairs make no expansion, so the {} that find and
        # xargs fill in is none with a comma beside it (`sh -c 'echo {},{}'`), nor is a range
        # of two reflog entries (`HEAD@{1}..HEAD@{0}`).
        if "{" not in word or not _pair_may_expand(_bare_word(word)):
            continue
        found = True
        m = BRACE_WORD.match(word)
        words = m.group(2).split(",") if m else []
        if m and (m.group(1) or m.group(3) or "" not in words):
            out.append(text[kept:at])
            out.append(" ".join(m.group(1) + w + m.group(3) for w in words))
            kept = end
        else:
            # In front of the name the word can become the program; behind it, an argument.
            behind = at > name_at and (behind or not why)
            why = why or WHY_BRACE_WORD
            headed = headed and BRACE_HEAD.match(_bare_word(word)) is not None
    if not found:
        return None
    return ("".join(out) + text[kept:] if out else None), why, False, behind, headed


# The text a word begins with, in front of its first brace, where no word the braces make is an
# option: it begins as no option does, and holds nothing the shells read as more than text.
BRACE_HEAD = re.compile(r"[A-Za-z0-9_./][A-Za-z0-9_./:@%+~^-]*\{")
# The commands whose own words are a command they run, or name the file that holds one: a shell,
# eval, a sourced file, the programs wrapped() reads a command out of, and a runner left standing
# as the command's name (env -S, a count that cannot be read).
HANDS_ON = frozenset(SHELLS | set(ARGUMENT_RUNNERS) | set(RUNNERS) | {"eval", "builtin", "source", "."})
# git's subcommands that only read: the words behind one name revisions and paths.
GIT_READS = frozenset(("diff", "log", "ls-files", "show", "status"))


def _braces_judged(text, headed):
    """Whether what the braces of a word behind a command's plain name make can change what a
    gate judges, for braces no reading writes out. headed is braced_command's.

    They can where the command runs what its own words make (HANDS_ON): the braces can make
    the option that hands a command on, or the program handed, with no word of the line naming
    either (`find . -exe{c..c} "$E"git push`, `sh -{c..c} "$X"`). They can where the
    command is gh or git, or rtk's own (the one reading of which program a command runs), since
    the gates read those words. They cannot where each such word begins with plain text
    (headed) and the command is rtk's own or a git that only reads (GIT_READS), its subcommand
    typed in front of every brace and no --output among its words: the words made are no
    options, and what they name is read or listed. Behind any other program the words are that
    program's arguments, which no gate reads."""
    passed = []
    rest, _ = command_rest(text, passed)
    name = first_word(rest)[0]
    if name is None or name.lstrip("({").split("/")[-1] in HANDS_ON:
        return True
    words = tool_words(rest)
    if tool_read(words) is None:
        return bool(rtk_field(passed)) and not headed
    read = git_read(words)
    if read is None or not headed:
        return True
    sub, front, after = read
    return not (sub in GIT_READS and "--output" not in after and not any("{" in w for w in front))


def command_front(text, rest):
    """What stands in front of a command's own name, for a command's text and what command_rest
    gives of it, or None where that cannot be told. rest is the end of the text, as typed or
    with a glued redirection set apart (spaced)."""
    return next((x[:len(x) - len(rest)] for x in (text, spaced(text), spaced(join_continuations(text)))
                 if x.endswith(rest)), None)


def braces_written(s):
    """s with the braces of its commands written out as braced_command writes them, each command
    in its own place in the line, so what stands around it (a pipe, a redirection, the command
    before it) is read with what the shells make of it; None where no command of s holds braces
    the reading writes out, or s cannot be cut into its commands. For a reading that follows a
    line's commands in their places, which the records of a command made do not keep. A command
    that holds another one written out, in a substitution, is left as typed, and a command made
    can hold braces of its own, so a caller reads the answer again until there is none."""
    if "{" not in s:
        return None
    parts = []
    try:
        cut = commands(s, "", parts=parts)
    except Unreadable:
        return None
    out, first = s, len(s) + 1
    for (_d, text), part in sorted(zip(cut, parts), key=lambda pair: -pair[1]["start"]):
        start, end = part["start"], part["end"]
        if "{" not in text or end > first or s[start:end] != text:
            continue
        rest = command_rest(text)[0]
        front = command_front(text, rest)
        found = braced_command(front, rest) if front is not None else None
        if not found or found[0] is None or found[0] == text:
            continue
        out, first = out[:start] + found[0] + out[end:], start
    return None if out == s else out


def _brace_records(record, scripts, fields, unheld, feed, ahead=None, seen=None):
    """(records, crude) to add right after a record (dir, text, wrap, rest, assigns, field, depth)
    whose command holds a word with braces a shell may expand (braced_command): the commands of
    the command the shell makes of them, read in the directory and at the depth of the one
    typed, then, where a word's braces cannot be written out and can change what a gate judges
    (the comment above braced_command says where), what they make cannot be read or it is a cd,
    the command as typed once more with the wrapper BRACE and the reason.
    ([], False) for every other record. crude is what _records says of the text read.
    ahead() gives what the cut split off in front of the record's text, a runner standing before
    a brace (`command {-p,gh} pr merge 7`), which the command made is read behind, and whether
    that could not be told, which marks the command. seen, a set, holds each command made that
    has been read, so one the cut and the command as typed both make is read once."""
    d, t, _, rest, assigns, field, depth = record
    front = command_front(t, rest)
    if front is None:
        # What stands in front of the name cannot be told, so only the name on is read, and a
        # command the braces would make of it is one that cannot be put together.
        found = braced_command("", rest)
        if found is None:
            return [], False
        made, why, named, behind, headed = None, found[1] or (WHY_BRACE if found[2] else WHY_BRACE_WORD), found[2], False, False
    else:
        found = braced_command(front, rest)
        if found is None:
            return [], False
        made, why, named, behind, headed = found
    lead, unsure = ahead() if ahead else ("", False)
    # A word behind a name typed plain is that program's argument, whatever its braces make, so
    # it changes what a gate judges only where a gate reads that program's words or the program
    # runs them (_braces_judged), and what a later command is read against only where the
    # command is a cd. Elsewhere it is left as typed, as it was before any word but the name
    # was read.
    if why and behind and not (unsure or _moves_a_shell(t) or _braces_judged(lead + t, headed)):
        why = ""
        if made is None:
            return [], False
    more, crude = [], False
    if made is not None:
        string = lead + made
        # The command made is read again for braces of its own: what the cut split off in front
        # can hold some among a runner's options (`nice -n {5,x} {gh,pr} merge 7`). The commands
        # of a substitution in it are records of the line's own reading, expanded there, and are
        # not expanded again ("top").
        if seen is None or (d, string) not in seen:
            if seen is not None:
                seen.add((d, string))
            more, crude = _records(string, d, depth, scripts, fields, unheld, feed, braces="top")
        if crude or unsure:
            why = why or (WHY_BRACE if named else WHY_BRACE_WORD)
        elif _moves_a_shell(string):
            why = WHY_EVAL_CD if named else why or WHY_BRACE_WORD
    if why:
        more.append((d, t, BRACE + "\x1d" + why, rest, assigns, field, depth))
    return more, crude


def _behind_builtin(rest):
    """Whether a command, past its assignments, begins with the word `builtin`, or with a word
    that cannot be read."""
    name = first_word(rest)[0]
    return name is None or name.split("/")[-1] == "builtin"


def _typed_parts(cut, parts, wholes):
    """(cut, parts, where, heads) for reading what each command as typed is handed
    (claude-config#4597). cut and parts are the given ones with the commands each of wholes was
    cut into put back as the one command it was typed as, which stands where the last of them
    stood, behind every command inside it. where[j] is the place of wholes[j] in them, None for
    one that has none. heads[j] is the place in the given cut of a command no shell runs, the
    one the first cut of wholes[j] left at its start, and None where that cut may be a shell's
    reading or the whole has no place."""
    where, heads = [None] * len(wholes), [None] * len(wholes)
    if len(cut) != len(parts):
        return cut, parts, where, heads
    owner, pieces = {}, {}
    for j, (_, _, start, end, _) in enumerate(wholes):
        head = next((k for k, p in enumerate(parts) if p["start"] == start and p["end"] <= end), None)
        if head is None:
            continue
        found = [k for k, p in enumerate(parts)
                 if k >= head and p["scope"] == parts[head]["scope"] and start <= p["start"] and p["end"] <= end]
        if any(k in owner for k in found):
            continue
        pieces[j] = found
        for k in found:
            owner[k] = j
    typed_cut, typed = [], []
    for k, p in enumerate(parts):
        j = owner.get(k)
        if j is None:
            typed_cut.append(cut[k])
            typed.append(p)
        elif k == pieces[j][-1]:
            d, text, start, end, sure = wholes[j]
            cuts = [parts[x] for x in pieces[j]]
            where[j] = len(typed)
            typed_cut.append((d, text))
            typed.append({"start": start, "end": end, "scope": cuts[0]["scope"],
                          "inner": [x for q in cuts for x in q["inner"]],
                          "openers": [x for q in cuts for x in q["openers"]],
                          "how": cuts[-1]["how"]})
            if sure:
                heads[j] = pieces[j][0]
    return typed_cut, typed, where, heads


# ---- a word cut by quoting, given plain (claude-config#5179) --------------------------------------
# The shells take a quote and a backslash out of a word before they run it, so `g\it`, `"g"it`,
# `gi''t` and `pu'sh'` are git and push. The words reading (command_words) takes them out, but a
# record's text is the command as typed, and the hooks ask that text for a word before they ask
# the reading (`case "$seg" in *push*`), where a word cut by quoting is not found. So a line is
# read with each such word written plain.
#
# Only a word the shells read the same either way is rewritten: every piece of it is plain text, a
# quoted string or one escaped character, each made of nothing but what a program's name, a
# subcommand, a flag or a path is written with, or a backslash and a line break. A word quoted
# whole is left as typed: its text holds the word already. So is a word that would become
# something else unquoted: an empty word, a reserved word, a number (a descriptor in front of a
# redirection), a word that would read as an assignment (`"A"=b` is a command where `A=b` is none,
# and `SKIP_X="1"` written plain would be the `SKIP_X=1` a gate takes for its override, which it
# does not take the quoted one for), an element of a list an assignment holds (`NAME=(-c
# a="b")`, which is that assignment's value and no command's word until something expands the
# name), and the word after a heredoc's operator, whose quoting says how the body is read. A
# quoted string that holds anything else (a blank, a $, a glob) is passed over whole, so nothing
# inside it is rewritten, and a comment is left as typed. One word is rewritten that the shells
# do not read the same either way: a pattern behind `=~`, where `\.` is a dot and `.` any
# character. It is an argument, and no caller reads a pattern.
#
# A dollar quote (`$'git'`, `$'g\x69t'`) is a piece like the others once its escapes are decoded,
# and the word it makes is git to the shells, so it is written plain, a word that is one dollar
# quote whole included: a reading takes a word that starts with a $ for a program held in a
# variable. Only what bash and zsh decode alike is decoded (ANSI_ESCAPE), and the piece counts
# only where what it decodes to is made of a word's characters: `-t$'\t'` holds a tab and stays
# as typed, and so does an escape the two shells read apart. bash's `$"git"` is left as typed,
# since zsh reads it as a $ and a string.
# The dash stands last, where a character class reads it as a dash. Anything written after it
# would make a range of it: `,-=` takes in the ; and the <, and a word would run on past both.
_QUOTING_CHARS = r"A-Za-z0-9_./:@%+,-"
_QUOTING_PIECE = re.compile(r"([=" + _QUOTING_CHARS + r"]+)|'([" + _QUOTING_CHARS + r"]*)'|\"([" + _QUOTING_CHARS
                            + r"]*)\"|\\([" + _QUOTING_CHARS + r"])|(\\\n)|\$'((?:[^'\\]|\\.)*)'")
# The run of pieces _quoting_plain's walk reads from a place, in one match: the alternatives are
# tried in the same order at each piece, so it ends where that walk stops.
_QUOTING_PIECES = re.compile("(?:" + _QUOTING_PIECE.pattern + ")+")
_QUOTING_WORD = re.compile(r"[" + _QUOTING_CHARS + r"]*")
# What a text must hold for any word of it to be rewritten, wherever it stands: an escaped
# character or a joined line, a quoted piece with another piece of its word against it, or a
# dollar quote. A text that holds none is given back unread; one that holds it inside a quoted
# string is read.
_QUOTING_QUOTED = r"(?:'[" + _QUOTING_CHARS + r"]*'|\"[" + _QUOTING_CHARS + r"]*\")"
_QUOTING_MAYBE = re.compile(r"\\[\n" + _QUOTING_CHARS + r"]|[=" + _QUOTING_CHARS + r"]" + _QUOTING_QUOTED
                            + r"|" + _QUOTING_QUOTED + r"['\"=" + _QUOTING_CHARS + r"]|\$'")
_QUOTING_ENDS = ";|&()<>"
# Where _quoting_off_all next has something to read: a quote, a backslash, or a # that starts a
# comment, one at the start of the text or behind a blank or one of ;|&() (_QUOTING_COMMENT_AFTER),
# which the walk tells from a # inside a word itself. A pattern that asked that with a lookbehind
# could not be searched for by its first character, and took most of the walk's time
# (claude-config#5379).
_QUOTING_NEXT = re.compile(r"['\"\\#]")
_QUOTING_COMMENT_AFTER = ";|&()"
# What _quoting_off_all passes over in a word it leaves as typed, read in one step rather than a
# character at a time (claude-config#5379): plain characters, a $ that opens nothing, an escaped
# character, a closed single quoted string, and a closed ${ }, pair of backquotes or double quoted
# string, a $( ) inside the last too. Each is read as _past reads it, its contents one level deep
# (_quoting_frame) and anything deeper only _QUOTING_INNER, which holds nothing _past would open or
# close, so each ends where _past ends it. \s is the str.isspace() the walk ends a word on. Anything
# else stops it, and the walk reads that a character at a time as before.
_QUOTING_INNER = r"""(?:[^(){}'"`\\$]|\\[\s\S]|\$(?!['{(]))*"""
# A run of plain characters is read whole, the lookahead and the group it names taking it as one
# piece: read a character at a time it cost most of the walk's time, and read as a run that could be
# cut it would be cut every way before a string with no closer fails. Each group's name is new.
_QUOTING_RUNS = [0]


def _quoting_run(chars):
    _QUOTING_RUNS[0] += 1
    name = "run%d" % _QUOTING_RUNS[0]
    return "(?=(?P<" + name + ">" + chars + "+))(?P=" + name + ")"


# What _past reads inside a $( ), a ${ } or a pair of backquotes, one level deep: each holds plain
# characters, escaped ones, a $ that opens nothing new, closed single quoted strings, double quoted
# strings that open nothing, and a ( ), ${ } or pair of backquotes holding only _QUOTING_INNER. A
# frame closes only on its own closer, as _past's stack pops: a ) closes a ( and is plain in a ${ }
# or backquotes, a } closes a ${ } only, and a backquote closes backquotes, so a pair cannot nest.
_QUOTING_FLAT_DOUBLE = '"' + r"""(?:[^"\\`$]|\\[\s\S]|\$(?![({]))*""" + '"'


def _quoting_frame(plain, closer):
    nested = r"""\(""" + _QUOTING_INNER + r"""\)|\$\{""" + _QUOTING_INNER + r"""\}"""
    if closer != "`":
        nested += r"""|`""" + _QUOTING_INNER + r"""`"""
    return ("(?:" + _quoting_run(plain) + r"""|\\[\s\S]|\$(?!['{])|'[^']*'|""" + _QUOTING_FLAT_DOUBLE
            + "|" + nested + ")*")


_QUOTING_UNITS = (r"""\$(?!['{])|\\[\s\S]|'[^']*'|\$\{""" + _quoting_frame(r"""[^(}'"`\\$]""", "}")
                  + r"""\}|`""" + _quoting_frame(r"""[^('"`\\$]""", "`") + r"""`|"(?:"""
                  + _quoting_run(r"""[^"\\`$]""") + r"""|\\[\s\S]|\$(?![({])|\$\("""
                  + _quoting_frame(r"""[^()'"`\\$]""", ")") + r"""\)|\$\{""" + _quoting_frame(r"""[^(}'"`\\$]""", "}")
                  + r"""\}|`""" + _quoting_frame(r"""[^('"`\\$]""", "`") + r"""`)*""" + '"')
_QUOTING_SKIP_TEXT = r"""(?:[^\s;|&()<>\\'"`$]+|""" + _QUOTING_UNITS + ")+"
# Most of a long script _quoting_off_all reads in one match, from a place between two words to
# the first word it must ask about (claude-config#5379): the text up to the last blank or one of
# ;|&()<> before the next quote, backslash or #, which holds words with none of those and so none
# the walk reads; a comment, a # where the walk takes one to start; and a word the walk would pass
# whole in one _QUOTING_SKIP_TEXT step and leave as typed, as its pieces stop before its end, or it is one
# quoted string whole, or its pieces are only empty strings and joined lines, which _quoting_plain
# gives back as no word. Such a word must have a quote or backslash before any blank or separator:
# a word with only a # there is one the walk never starts on, and it reads the next quote after a
# blank as the start of another word, where this would read one string from a backquote on. Every
# run of plain characters is taken whole (the lookahead after it), so a word that fails to end
# where it should is given up in steps as many as its pieces, never in every way of cutting its
# runs. What the match passes holds no word the walk would rewrite, and the walk's own reading of
# it is kept for _quoting_listed, which reads it again only where it asks.
_QUOTING_SEP = r"\s;|&()<>"
_QUOTING_PIECES_ALL = (r"""(?:[=""" + _QUOTING_CHARS + r"""]+(?![=""" + _QUOTING_CHARS + r"""])|'["""
                       + _QUOTING_CHARS + r"""]*'|"[""" + _QUOTING_CHARS + r"""]*"|\\[""" + _QUOTING_CHARS
                       + r"""]|\\\n|\$'(?:[^'\\]|\\.)*')+(?![^""" + _QUOTING_SEP + r"""])""")
_QUOTING_STRETCH_TEXT = (
    r"""(?:[^'"\\#]*[""" + _QUOTING_SEP + r"""]|(?<![^\s;|&()])#[^\n]*|(?=[^\s;|&()<>'"\\]*['"\\])(?:(?!"""
    + _QUOTING_PIECES_ALL
    + r""")|(?=(?:'[""" + _QUOTING_CHARS + r"""]*'|"[""" + _QUOTING_CHARS + r"""]*"|(?:''|""|\\\n)+)(?![^"""
    + _QUOTING_SEP + r"""])))(?:[^\s;|&()<>\\'"`$]+(?![^\s;|&()<>\\'"`$])|""" + _QUOTING_UNITS + r""")+(?![^"""
    + _QUOTING_SEP + r"""]))*""")


@functools.lru_cache(maxsize=None)
def _quoting_patterns():
    """(_QUOTING_SKIP_TEXT, _QUOTING_STRETCH_TEXT) compiled, on first use: the two are long, and
    compiled where the file loads they would cost every start of the reader, which most texts never
    ask about (claude-config#5379)."""
    return re.compile(_QUOTING_SKIP_TEXT), re.compile(_QUOTING_STRETCH_TEXT)


_QUOTING_ASSIGNS = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\+?=")
# Where a list an assignment holds opens, `NAME=(` or `NAME+=(` where a word starts, or what
# closes one or says the text after it is no plain element: a parenthesis, so a substitution
# among the elements too, a backquote and every separator.
_QUOTING_LIST = re.compile(r"(?<![^\s;|&()<>])[A-Za-z_][A-Za-z0-9_]*\+?=\(|[()`;&|<>]")
_QUOTING_KEPT = frozenset(("!", "{", "}", "if", "then", "else", "elif", "fi", "do", "done", "while", "until", "for",
                           "case", "esac", "in", "select", "function", "time", "coproc"))


def _quoting_plain(s, i, n):
    """(the word of s that starts at i with its quoting taken out, where it ends), or None where
    that word is not one to rewrite."""
    j, out, kinds = i, [], 0
    while j < n:
        m = _QUOTING_PIECE.match(s, j)
        if m is None:
            break
        plain, single, double, escaped, _, dollar = m.groups()
        if plain is not None:
            out.append(plain)
        elif dollar is not None:
            dollar = ANSI_ESCAPE.sub(_ansi_escape, dollar)
            if _QUOTING_WORD.fullmatch(dollar) is None:
                return None
            kinds += 1
            out.append(dollar)
        else:
            kinds += 1
            out.append(next((x for x in (single, double, escaped) if x is not None), ""))
        j = m.end()
    if not kinds or (j < n and not s[j].isspace() and s[j] not in _QUOTING_ENDS):
        return None
    word = "".join(out)
    whole = kinds == 1 and len(out) == 1 and s[i] in "'\"" and s[j - 1] == s[i]
    if whole or not word or word in _QUOTING_KEPT or word.isdigit() or _QUOTING_ASSIGNS.match(word):
        return None
    if _AS_TYPED and not (kinds == 1 and len(out) == 1 and s[i] == "$"):
        return None
    return word, j


# How many as_typed() blocks are open. While one is, quoting_off rewrites one kind of word only.
_AS_TYPED = 0


class as_typed:
    """Inside a `with as_typed():` block every reading leaves each word as typed, at every
    depth, but a word that is one dollar quote whole (`$'git'`), which is still written plain:
    as typed, a reading takes it for a program held in a variable.

    For a caller with a test of its own that a word's quoting decides: written plain, `add"x"`
    is the word addx, and a test for add that held on the text as typed holds no longer. Such a
    caller reads the line both ways and refuses what either reading refuses, which never
    refuses less than the reading as typed did, but for the word in a dollar quote."""

    def __enter__(self):
        global _AS_TYPED
        _AS_TYPED += 1

    def __exit__(self, *raised):
        global _AS_TYPED
        _AS_TYPED -= 1
        return False


def quoting_off(s, cwd=""):
    """s with each word cut by quoting written plain, as the shells run it; s itself where it
    holds no such word.

    A heredoc's body is left as typed: it is what the command is fed, and a reader of that text
    (a body posted, a file written) is owed the text. A body a shell runs is read as a line of
    its own, with its own words written plain, and so is each command of a substitution in a
    body the shell expands. Where the line cannot be read, or what its reading gives does not
    add up, every word of it is written plain: the reading that misses no command.

    A line that opens a heredoc is read once for where its bodies are, by the plain reading
    with its parts, in cwd: the one reading a caller that keeps its readings can answer from
    what it kept, so a large script is cut into commands once for this and for the records.
    The words outside the bodies are then read as the one text they are to the shell, the
    bodies taken out of it: a quote that stands alone in a body (an apostrophe in a sentence)
    pairs with nothing after it, and a string that opens before a body closes after it.

    Inside as_typed() only a word that is one dollar quote whole is written plain: the reading
    of a caller that judges a line as typed too.
    """
    if ("\\" not in s and "'" not in s and '"' not in s) or _QUOTING_MAYBE.search(s) is None:
        return s
    if _AS_TYPED and "$'" not in s:
        return s
    key = (s, cwd, bool(_AS_TYPED), commands if "<<" in s else None)
    made = _QUOTING_MADE.get(key)
    if made is None:
        if len(_QUOTING_MADE) >= _QUOTING_MADE_MOST:
            _QUOTING_MADE.clear()
        made = _QUOTING_MADE[key] = _quoting_off_read(s, cwd)
    return made


# What quoting_off gave each text it read in this process, by (text, cwd, whether as_typed is open,
# and for a text with a heredoc the commands() in force): a gate reads the same script many times
# over, as each place that sources or runs it is judged, and the walk of a long one is most of what
# reading it costs (claude-config#5387). A text with a heredoc is cut into commands to find its
# bodies, and a gate that reads a line again with a commands() of its own that stops where the reader
# is unsure (lib/unsure-reading.py, for one) must have that one asked, not handed what
# the plain one made. A text that cannot be read raises every time it is asked for, and is never kept.
_QUOTING_MADE = {}
_QUOTING_MADE_MOST = 1024


def _quoting_off_read(s, cwd):
    """quoting_off of a text that may hold a word cut by quoting, read afresh."""
    if "<<" not in s:
        return _quoting_off_all(s)
    found = []
    try:
        commands(s, cwd, parts=found)
    except Unreadable:
        return _quoting_off_all(s)
    bodies = _quoting_bodies(s, found)
    mark = next((c for c in "\x00\x01\x02\x03" if c not in s), None)
    if not bodies or mark is None:
        return _quoting_off_all(s)
    # Each body stands for the moment as a line break and a mark no command line holds, so
    # the word in front of it ends where it ended and the words round it are read in one go.
    outside, at = [], 0
    for start, end, _ in bodies:
        outside.append(s[at:start])
        at = end
    outside.append(s[at:])
    flat = ("\n" + mark).join(outside)
    made = (_quoting_off_all(flat) if _QUOTING_MAYBE.search(flat) else flat).split(mark)
    if len(made) != len(outside) or any(not piece.endswith("\n") for piece in made[:-1]):
        return _quoting_off_all(s)
    out = []
    for piece, (start, end, runs) in zip(made, bodies):
        out.append(piece[:-1])
        for a, b in runs:
            out.append(s[start:a])
            out.append(quoting_off(s[a:b], cwd))
            start = b
        out.append(s[start:end])
    out.append(made[-1])
    return "".join(out)


def _quoting_bodies(s, parts):
    """Where the heredoc bodies of s are, in order, from the parts its reading gave: for each
    line break that starts bodies, (that line break, the end of the last closing line after
    it, where each command the shell runs as it expands those bodies is); None where the
    parts do not add up.

    A part is a command's own text with the substitutions inside it (its inner) taken out, and
    the parts leave between them the separators and the bodies. So bodies start at the first
    line break between two parts while an opener a part held waits, and each ends at its
    closing line, found as the reading finds it. One that never closes is no body here, as it
    is none to the reading, which reads on from its opener's line for commands. A command of
    a substitution in a body is a part of its own that lies inside the body.
    """
    n, own, opens, spans = len(s), [], [], []
    for p in parts:
        at, end = p["start"], p["end"]
        if not 0 <= at <= end <= n:
            return None
        spans.append((at, end))
        # Most parts hold no substitution and open no heredoc, and a long script has thousands of
        # parts (claude-config#5379).
        if p["inner"]:
            for inner in sorted(p["inner"]):
                if not at <= inner[0] <= inner[1] <= end:
                    return None
                if inner[0] > at:
                    own.append((at, inner[0]))
                at = inner[1]
        if end > at:
            own.append((at, end))
        if p["openers"]:
            opens.extend(o[0] for o in p["openers"])
    own.sort()
    opens.sort()
    spans.sort()
    bodies, at, k, waiting, passed = [], 0, 0, [], 0
    for start, end in own + [(n, n)]:
        if start < at:
            if end > at:
                return None
            continue
        line_break = s.find("\n", at, start) if waiting else -1
        if line_break >= 0:
            j = line_break
            for opened in waiting:
                opener = heredoc_opener(s, opened)
                if not opener:
                    return None
                closing = heredoc_close(s, j, opener[0], opener[1], opener[2])[0]
                if not closing:
                    j = None
                    break
                j = closing.end()
            waiting = []
            if j is not None:
                runs, covered = [], line_break
                # Bodies are found in order, so a span starting before this one's line break is
                # before every later one's too: each is passed once, not once for every body.
                while passed < len(spans) and spans[passed][0] < line_break:
                    passed += 1
                for q in range(passed, len(spans)):
                    a, b = spans[q]
                    if a >= j:
                        break
                    if a < covered:
                        continue
                    if b > j:
                        return None
                    runs.append((a, b))
                    covered = b
                bodies.append((line_break, j, runs))
                while k < len(opens) and opens[k] < j:
                    k += 1
                at = j
                if start < at:
                    if end > at:
                        return None
                    continue
        while k < len(opens) and opens[k] < end:
            waiting.append(opens[k])
            k += 1
        at = end
    return bodies


def _quoting_listed(s, gaps, listed, ends=None):
    for gap in reversed(gaps):
        for a, b in reversed(_quoting_stretch_gaps(s, gap[0], gap[1], ends) if len(gap) == 3 else (gap,)):
            last = None
            for last in _QUOTING_LIST.finditer(s, a, b):
                pass
            if last is not None:
                return last.end() - last.start() > 1
    return listed


def _quoting_stretch_gaps(s, start, end, ends=None):
    gaps, i, at, n = [], start, start, len(s)
    if ends is None:
        ends = _QuotingEnds(s)
    while True:
        m = _QUOTING_NEXT.search(s, at, end)
        if m is None:
            break
        p = m.start()
        if s[p] == "#":
            if p and not s[p - 1].isspace() and s[p - 1] not in _QUOTING_COMMENT_AFTER:
                at = p + 1
                continue
            j = s.find("\n", p)
            gaps.append((i, p))
            i = at = n if j < 0 else j
            continue
        w = p
        while w > i and not s[w - 1].isspace() and s[w - 1] not in _QUOTING_ENDS:
            w -= 1
        gaps.append((i, w))
        i = at = _quoting_word_end(s, w, n, ends)
    gaps.append((i, end))
    return gaps


# What leaves _past's stack as it is, for each kind of piece open on top of it, read in one step: a
# backslash and the character it escapes, and every character the piece does not open or close in.
# A ( ) or { } is read a character at a time, as _past reads it.
_QUOTING_PAST_FLAT = re.compile(r"""(?:[^'"`$(){}\\]|\$(?!['{])|\\[\s\S])+""")
_QUOTING_PAST_RUNS = {
    '"': re.compile(r"""(?:[^"`$\\]|\$(?![({])|\\[\s\S])+"""),
    "$'": re.compile(r"""(?:[^'\\]|\\[\s\S])+"""),
    "`": _QUOTING_PAST_FLAT, "(": _QUOTING_PAST_FLAT, "{": _QUOTING_PAST_FLAT,
}


def _quoting_past(s, i):
    """_past(s, i), what it gives always, with each run of characters that changes nothing open
    passed in one step: a word the walk cannot pass by _QUOTING_SKIP_TEXT can hold a long string, and
    one read from a quote that opens nothing (a closing quote taken for an opening one) runs to the
    end of the text (claude-config#5387)."""
    n, stack = len(s), []
    while i < n:
        top = stack[-1] if stack else ""
        if top and top != "'":
            run = _QUOTING_PAST_RUNS[top].match(s, i)
            if run is not None:
                i = run.end()
                if i >= n:
                    break
        c = s[i]
        if top == "'":
            j = s.find("'", i)
            if j < 0:
                return n
            stack.pop()
            i = j + 1
        elif top == "$'":
            if c == "\\":
                i += 2
                continue
            if c == "'":
                stack.pop()
            i += 1
        elif c == "\\":
            i += 2
            continue
        elif top == '"':
            if c == '"':
                stack.pop()
            elif c == "`":
                stack.append("`")
            elif c == "$" and s[i + 1:i + 2] in ("(", "{"):
                stack.append(s[i + 1])
                i += 1
            i += 1
        else:
            if c == "'":
                stack.append("'")
            elif c == '"':
                stack.append('"')
            elif c == "`":
                if top == "`":
                    stack.pop()
                else:
                    stack.append("`")
            elif c == "$" and s[i + 1:i + 2] == "'":
                stack.append("$'")
                i += 1
            elif c == "$" and s[i + 1:i + 2] == "{":
                stack.append("{")
                i += 1
            elif c == "(":
                stack.append("(")
            elif c == ")" and top == "(":
                stack.pop()
            elif c == "}" and top == "{":
                stack.pop()
            i += 1
        if not stack:
            return i
    return n


_QUOTING_STOPS = {"'": re.compile("'"), "$'": re.compile(r"['\\]"), '"': re.compile(r"""["`$\\]"""),
                  "`": re.compile(r"""['"`$()}\\]""")}
_QUOTING_STOPS_OF = {"'": "'", "$'": "$'", '"': '"', "`": "`", "(": "`", "{": "`"}
_QUOTING_BLOCK = 4096


class _QuotingEnds:
    def __init__(self, s):
        self.s = s
        self.probe = None
        self.whole = False
        self.stops = {}
        self.known = {mode: {} for mode in _QUOTING_STOPS_OF}

    def __call__(self, j):
        if self.probe is None:
            self.probe = self.s + "\n"
        if self.whole:
            return self.settled(j)
        k = _quoting_past(self.probe, j)
        if k >= len(self.probe):
            self.whole = True
        return k

    def _next_stop(self, mode, i):
        key = _QUOTING_STOPS_OF[mode]
        blocks = self.stops.get(key)
        if blocks is None:
            blocks = self.stops[key] = {}
        probe, n = self.probe, len(self.probe)
        b = i // _QUOTING_BLOCK
        while b * _QUOTING_BLOCK < n:
            stops = blocks.get(b)
            if stops is None:
                start = b * _QUOTING_BLOCK
                found = _QUOTING_STOPS[key].finditer(probe, start, start + _QUOTING_BLOCK)
                stops = blocks[b] = [m.start() for m in found]
            x = bisect.bisect_left(stops, i)
            if x < len(stops):
                return stops[x]
            b += 1
        return n

    def settled(self, j):
        if self.probe is None:
            self.probe = self.s + "\n"
        probe = self.probe
        n = len(probe)
        c, after = probe[j:j + 1], probe[j + 1:j + 2]
        if c and c in "'\"`":
            mode, i = c, j + 1
        elif c == "$" and after in ("'", "{"):
            mode, i = ("$'" if after == "'" else "{"), j + 2
        else:
            return _quoting_past(probe, j)
        frames, seen = [], []
        while True:
            e = self._next_stop(mode, i)
            known = self.known[mode]
            child = None
            if e >= n:
                end = n
            elif e in known:
                end = known[e]
            else:
                seen.append(e)
                c = probe[e]
                if c == "\\":
                    i = e + 2
                    continue
                end = None
                if mode in ("'", "$'"):
                    end = e + 1
                elif mode == '"':
                    if c == '"':
                        end = e + 1
                    elif c == "`":
                        child = ("`", e + 1)
                    elif probe[e + 1:e + 2] in ("(", "{"):
                        child = (probe[e + 1], e + 2)
                elif c == "`" and mode == "`":
                    end = e + 1
                elif c in "'\"`(":
                    child = (c, e + 1)
                elif c == "$":
                    after = probe[e + 1:e + 2]
                    if after in ("'", "{"):
                        child = ("$'" if after == "'" else "{", e + 2)
                elif (c == ")" and mode == "(") or (c == "}" and mode == "{"):
                    end = e + 1
                if child is not None:
                    frames.append((mode, seen))
                    (mode, i), seen = child, []
                    continue
                if end is None:
                    i = e + 1
                    continue
            for p in seen:
                known[p] = end
            if end >= n:
                for mode, seen in frames:
                    for p in seen:
                        self.known[mode][p] = n
                return n
            if not frames:
                return end
            mode, seen = frames.pop()
            i = end


def _quoting_word_end(s, j, n, ends):
    skip_one = _quoting_patterns()[0].match
    while j < n and not s[j].isspace() and s[j] not in _QUOTING_ENDS:
        skip = skip_one(s, j)
        if skip is not None:
            j = skip.end()
            continue
        ch = s[j]
        if ch == "\\":
            j += 2
        elif ch in "'\"`" or (ch == "$" and s[j + 1:j + 2] in ("'", "{")):
            if ends is None:
                ends = _QuotingEnds(s)
            k = ends(j)
            j = k if j < k <= n else j + 1
        else:
            j += 1
    return min(j, n)


def _quoting_off_all(s):
    out, i, n, ends = [], 0, len(s), _QuotingEnds(s)
    gaps, listed = [], False
    stretch = _quoting_patterns()[1].match
    kept = 0
    at = 0
    while i < n:
        if at == i:
            passed = stretch(s, i).end()
            if passed > i:
                gaps.append((i, passed, None))
                i = at = passed
                if i >= n:
                    break
        m = _QUOTING_NEXT.search(s, at)
        if m is None:
            break
        p = m.start()
        if s[p] == "#":
            if p and not s[p - 1].isspace() and s[p - 1] not in _QUOTING_COMMENT_AFTER:
                at = p + 1
                continue
            j = s.find("\n", p)
            j = n if j < 0 else j
            gaps.append((i, p))
            i = at = j
            continue
        w = p
        while w > i and not s[w - 1].isspace() and s[w - 1] not in _QUOTING_ENDS:
            w -= 1
        gaps.append((i, w))
        made, run = None, _QUOTING_PIECES.match(s, w)
        if run is not None and (run.end() == n or s[run.end()].isspace() or s[run.end()] in _QUOTING_ENDS):
            made = _quoting_plain(s, w, n)
        if made is not None:
            b = w
            while b > 0 and s[b - 1] in " \t":
                b -= 1
            if s[max(0, b - 2):b] == "<<" or s[max(0, b - 3):b] == "<<-":
                made = None
        if made is not None:
            listed = _quoting_listed(s, gaps, listed, ends)
            del gaps[:]
            if listed:
                made = None
        if made is not None:
            out.append(s[kept:w])
            out.append(made[0])
            kept = i = at = made[1]
            continue
        i = at = _quoting_word_end(s, w, n, ends)
    out.append(s[kept:])
    return "".join(out)


def _records(s, cwd, depth, scripts=None, fields=True, unheld=None, feed=True, braces=True, read_as_commands=None, on_record=None):
    """(records, crude) for a command line: each record (dir, text, wrap, rest, assigns, field, depth), a
    wrapper's commands right after it (claude-config#1478). wrap is "" for a command that is no
    wrapper, the wrapper's name (`bash -c`, `eval`, ...) for one whose string was read, and that name
    0x1d the reason for one whose string cannot be read; depth is how many wrappers it is inside; crude
    says s itself, or the body of a heredoc a shell in it reads its commands from, could only be read
    by the crude cut, or that such a body lies deeper than the reading follows, or that s hands a
    shell or a script file a text that cannot be told before it runs (a filter's output, a file
    written twice, an echo holding a backslash), or that the same is true of a string a wrapper in
    s hands a shell or eval. That body's commands follow the shell's record as a string's follow its
    wrapper's, the shell's record keeping its reason (claude-config#4497). scripts, a list, asks for the commands of each
    script file a command runs as well, right after its record, and is given (path, text) for each
    one read (claude-config#2301). fields=False leaves each field "" for a caller that reads none: it
    is a reading of each command's words, and every_command, which drops it, asked for all 14,000 of
    claude-sync's on every claude-sync line the Slack drafts gate judged (claude-config#2918).
    unheld, a list, is given (the command, past its assignments; whether the text is in a file the
    line writes before it) each time s hands a shell or a script file a text that is in no record:
    one made as the line runs, one deeper than the reading follows, or one only the crude cut can
    read. A quote that never closes in s itself adds none (handed_unread()). feed=False leaves
    out the commands of every text s hands a shell or a script file some other way than as a
    string, and what that says of crude, for a caller that reads those texts its own way.
    feed="builtin" leaves out all but the texts handed to a command whose first word is `builtin`,
    for a caller whose own reading does not look behind that word.
    A command holding a word with braces a shell expands, its name or any other, is followed by
    the commands of the command the shell makes of it, at its own depth, and by itself marked
    with the wrapper BRACE where that cannot be told (_brace_records). braces="top" does that
    only for the commands of s itself, never for those of a substitution in it, and braces=False
    for none:
    the reading of the text such a command makes, whose substitutions the line's own reading
    has expanded already. A word cut by quoting is read plain (quoting_off), so every record's
    text holds the word the shells run.
    A command the reading started a second command inside of (commands()'s wholes) is a record as
    typed too, after the others, so the words behind the cut are judged as that command's as well
    as the start of one of their own."""
    again = getattr(_READING_AGAIN, "now", None)
    if again is None:
        _READING_AGAIN.now = _ReadAgain()
        try:
            return _records_made(s, cwd, depth, scripts, fields, unheld, feed, braces, read_as_commands, on_record)[:2]
        finally:
            _READING_AGAIN.last_left_ways_untried = _READING_AGAIN.now.left_ways_untried
            _READING_AGAIN.now = None
    if read_as_commands is not None or not (again.keeping or again.another_way):
        return _records_made(s, cwd, depth, scripts, fields, unheld, feed, braces, read_as_commands, on_record)[:2]
    asked = (s, cwd, depth, fields, feed, braces, scripts is None, unheld is None)
    if on_record is not None:
        if asked not in again.kept:
            _records(s, cwd, depth, None if scripts is None else [], fields, None if unheld is None else [], feed, braces)
        return _kept_and_new(again.kept[asked], on_record, scripts, unheld)
    kept = again.kept.get(asked) if again.another_way else None
    if kept is not None:
        records, crude, scripts_read, left_unheld, _ = kept
        if scripts is not None:
            scripts.extend(scripts_read)
        if unheld is not None:
            unheld.extend(left_unheld)
        return list(records), crude
    scripts_before, unheld_before = len(scripts or ()), len(unheld or ())
    records, crude, starts = _records_made(s, cwd, depth, scripts, fields, unheld, feed, braces, read_as_commands, on_record)
    again.kept[asked] = (tuple(records), crude, tuple((scripts or ())[scripts_before:]), tuple((unheld or ())[unheld_before:]),
                         tuple((at, script - scripts_before) for at, script in starts))
    return records, crude


def _kept_and_new(kept, on_record, scripts, unheld):
    records, crude, scripts_read, left_unheld, starts = kept
    out = []
    for (at, script), (end, script_end) in zip(starts, starts[1:]):
        block = tuple(record[:3] + record[6:] for record in records[at:end])
        if block not in on_record:
            on_record.add(block)
            out.extend(records[at:end])
            if scripts is not None:
                scripts.extend(scripts_read[script:script_end])
    at, script = starts[-1]
    out.extend(records[at:])
    if scripts is not None:
        scripts.extend(scripts_read[script:])
    if unheld is not None:
        unheld.extend(left_unheld)
    return out, crude


def _records_made(s, cwd, depth, scripts, fields, unheld, feed, braces, read_as_commands, on_record):
    again = _READING_AGAIN.now
    if read_as_commands is None:
        s = quoting_off(s, cwd)

    def read_one_way(*asked, **given):
        if read_as_commands is MORE_WAYS_THAN_ARE_READ:
            raise Unreadable()
        return _commands_read(*asked, substitutions_read=(read_as_commands, set()), **given)

    reading = commands if read_as_commands is None else read_one_way
    read_alone, braces_in_a_substitution = [], False if braces == "top" else braces
    try:
        if read_as_commands is None:
            cut, crude = commands(s, cwd), False
            wholes = _wholes_of(s, cwd)
        else:
            wholes, taken_out = [], [] if read_as_commands in READINGS_A_SHELL_MAY_MAKE else None
            cut, crude = read_one_way(s, cwd, wholes=wholes, nested=taken_out), False
            if taken_out:
                (s, _), *read_alone = _each_read_alone(s, taken_out)
                wholes = []
                cut = read_one_way(s, cwd, wholes=wholes)
            if not ZSH_PAST:
                wholes = []
    except Unreadable:
        cut, crude, wholes = crude_commands(s, cwd), True, []
    other_readings = [] if read_as_commands is not None else _read_the_other_ways(s, cwd, _substitutions_met(s, cwd), not crude)
    if other_readings:
        again.keeping = True
    # What each command is handed, asked only of a line that hands a shell or a script file
    # something, and never of a line only the crude cut can read, which says so already. The
    # line is read plainly first and where each command is (with any heredoc bodies) only once
    # such a command is met, never for every text: a caller that keeps the plain reading of a
    # large text cannot answer one asking for bodies from it, so that one reads the whole text
    # afresh (claude-config#4497).
    fed, cut_whole = None, not crude
    out, held_back = [], {}
    if braces == "top" and "{" not in s:
        braces = False
    # Where each command of s is, read only once a word in braces asks: which commands are s's
    # own, and what the cut split off in front of a brace. None for a crude cut.
    placed, made_seen = [], set()

    def place():
        if not placed:
            found = []
            if cut_whole:
                try:
                    reading(s, cwd, parts=found)
                except Unreadable:
                    found = []
            placed.append(found if cut_whole and len(found) == len(cut) else None)
        return placed[0]

    def ahead(nth):
        """(what stands in front of command nth of the cut with no separator between, whether
        that cannot be told). A brace where a command starts behind a runner is cut from it
        (`command ` and `{-p,gh} pr merge 7`), and bash reads the runner and the words the
        braces make as one command. The crude cut makes no cut there."""
        if nth <= 0:
            return "", False
        spots = place()
        if spots is None:
            return "", cut_whole
        k = nth
        while k and spots[k - 1]["end"] == spots[k]["start"] and spots[k - 1]["scope"] == spots[k]["scope"]:
            k -= 1
        return s[spots[k]["start"]:spots[nth]["start"]], False

    blocks = []
    to_read = [(nth, d, t, None) for nth, (d, t) in
               list(enumerate(cut)) + [(-1 - j, whole[:2]) for j, whole in enumerate(wholes)]][::-1]
    while to_read:
        nth, d, t, behind = to_read.pop()
        if behind is not None and behind[0] is _SUBSHELL_BEHIND:
            if depth >= MAX_DEPTH:
                crude = True
            else:
                handed, handed_crude = _records(t, d, depth + 1, scripts, fields, unheld, feed, behind[1])
                out.extend(handed)
                crude = crude or handed_crude
            continue
        first_reading = behind is None
        if behind is None:
            blocks.append((len(out), len(scripts or ())))
            if fields:
                rest, assigns, field = program_field(t)
            else:
                (rest, assigns), field = command_rest(t), ""
            behind = _command_behind_what_names_it(t, rest)
            if behind is not None:
                to_read.append((nth, d, t, behind))
        else:
            rest, assigns, passed = behind
            field = (tool_field(rest, passed) or capitals_field(rest) or rtk_field(passed)) if fields else ""
        own = braces is True
        if braces == "top":
            spots = place()
            if spots is None:
                own = True
            elif nth >= 0:
                own = len(spots[nth]["scope"]) == 1
            else:
                at = wholes[-1 - nth][2]
                own = not any(len(p["scope"]) > 1 and p["start"] <= at < p["end"] for p in spots)
        opened = _subshell_behind_a_closer(rest) if first_reading else None
        if opened is not None:
            to_read.append((nth, d, opened, (_SUBSHELL_BEHIND, own)))
        braced = []
        if own and "{" in t:
            braced, left_out = _brace_records((d, t, "", rest, assigns, field, depth), scripts, fields, unheld,
                                              feed, lambda: ahead(nth), made_seen)
            crude = crude or left_out
        found = wrapped(rest)
        if found is not None and hasattr(found[1], "readings"):
            found = (found[0], found[1], found[1].why)
        if found is None or (found[1] is not None and not found[2]):
            kept = glued_script(t)
            if kept:
                # Refused before claude-config#3252 as a script file, and so still reported as one
                # (glued_script), with the commands of a string it hands a shell read after it.
                inner = []
                if found is not None and depth < MAX_DEPTH:
                    inner = _string_records(found[1], d, depth + 1, scripts, fields, None, feed, own)[0]
                out.append((d, t, "direct\x1d" + kept, rest, assigns, field, depth))
                out.extend(inner)
                out.extend(braced)
                continue
        if found is None:
            out.append((d, t, "", rest, assigns, field, depth))
            out.extend(braced)
            continue
        wrapper, string, why = found
        inner = []
        starts = count_starts(rest) if string is None and wrapper in POSITIONALS else None
        if starts is not None:
            # Each text the command may begin at is read as a command line of its own, by the
            # crude cut where it does not read alone, and the runner's record holds them as a
            # wrapper's holds its string's. A start inside a quoted word of the command never
            # reads alone, so one that does not marks nothing on the runner, and the reason
            # wrapped() gives its other callers is not the record's.
            why = "" if depth < MAX_DEPTH else WHY_DEEP
            for start in () if why else starts:
                inner.extend(_records(start, d, depth + 1, scripts, fields, feed=feed, braces=own)[0])
            for _, _, _, rest2, _, _, _ in inner:
                head, _ = first_word(rest2)
                if head and head[0] in "$`":
                    why = WHY_VARIABLE
                    break
        if string is None and scripts is not None and depth < MAX_DEPTH and script_file(why):
            found_script = script_text(script_file(why), d, wrapper)
            if found_script is not None:
                # Given in the order the records are, so the nth script whose commands follow its
                # record is the nth entry; one holding no command is taken back out.
                scripts.append(found_script)
                at = len(scripts) - 1
                # Its commands, never its reason: the script's record keeps WHY_FILE below.
                inner, _ = _records(found_script[1], d, depth + 1, scripts, fields, feed=feed, braces=own)
                if not inner:
                    del scripts[at]
        if string is None and cut_whole and (wrapper in SHELLS or wrapper in ("source", "direct")) \
                and (feed is True or (feed == "builtin" and _behind_builtin(rest))):
            # Its commands, never its reason: the record keeps the reason it has below. A text
            # only the crude cut can read is in no record's text, so the reading says so itself,
            # and says the same of a text deeper than it follows, which no record holds either,
            # and of commands the line hands over that cannot be told (claude-config#4507).
            if fed is None:
                parts, spans, bodies = [], [], []
                reading(s, cwd, heredocs=bodies, parts=parts, spans=spans)
                fed = _Fed(s, cut, parts, spans, bodies)
                typed_cut, typed_parts, typed_at, heads = _typed_parts(cut, parts, wholes)
                fed_typed = _Fed(s, typed_cut, typed_parts, spans, bodies)
            reader, k = (fed, nth) if nth >= 0 else (fed_typed, typed_at[-1 - nth])
            if k is not None:
                no_shell = nth >= 0 and nth in heads
                doubted = reader.doubt
                left_out, reader.made = False, False
                for script in reader.scripts(k, wrapper, why):
                    if depth >= MAX_DEPTH:
                        left_out = True
                        break
                    handed, handed_crude = _records(script, d, depth + 1, scripts, fields,
                                                    None if no_shell else unheld, feed, own)
                    inner.extend(handed)
                    left_out = left_out or handed_crude
                left_out = left_out or reader.doubt
                if no_shell:
                    if left_out:
                        held_back[nth] = (rest, reader.made)
                    left_out, reader.doubt = False, doubted
                elif nth < 0:
                    held_back.pop(heads[-1 - nth], None)
                crude = crude or left_out
                if left_out and unheld is not None:
                    unheld.append((rest, reader.made))
        if string is not None:
            if depth >= MAX_DEPTH:
                why = why or WHY_DEEP
            else:
                inner, inner_crude = _string_records(string, d, depth + 1, scripts, fields, unheld, feed, own)
                # The string's commands are the line's, so a reading of it that may leave one out
                # is one of the line that may.
                crude = crude or inner_crude
                if inner_crude:
                    why = why or WHY_QUOTE
                for _, t2, _, rest2, _, _, _ in inner:
                    if why:
                        break
                    head, _ = first_word(rest2)
                    if head and head[0] in "$`":
                        why = WHY_VARIABLE
                    elif wrapper == "eval" and _moves_a_shell(t2):
                        why = WHY_EVAL_CD
        out.append((d, t, wrapper + ("\x1d" + why if why else ""), rest, assigns, field, depth))
        out.extend(inner)
        out.extend(braced)
    blocks.append((len(out), len(scripts or ())))
    if on_record is not None or other_readings:
        scripts_met = list(scripts or ())
        cut_up = [(tuple(record[:3] + record[6:] for record in out[a:b]), out[a:b], scripts_met[sa:sb])
                  for (a, sa), (b, sb) in zip(blocks, blocks[1:])]
        if on_record is None:
            on_record = {block for block, _, _ in cut_up}
        else:
            out = []
            if scripts is not None:
                del scripts[blocks[0][1]:]
            for block, records, scripts_read in cut_up:
                if block not in on_record:
                    on_record.add(block)
                    out.extend(records)
                    if scripts is not None:
                        scripts.extend(scripts_read)
    if other_readings:
        again.another_way += 1
        try:
            for line, way in other_readings:
                unheld_this_way = unheld if unheld is None or way is None else []
                handed, handed_crude = _records(line, cwd, depth, scripts, fields, unheld_this_way, feed, braces, way,
                                                on_record)
                out.extend(handed)
                crude = crude or handed_crude
                if unheld_this_way is not unheld:
                    unheld.extend(entry for entry in unheld_this_way if entry not in unheld)
        finally:
            again.another_way -= 1
    for body, stood_in in read_alone:
        handed, handed_crude = _records(body, stood_in, depth, scripts, fields, unheld, feed, braces_in_a_substitution,
                                        read_as_commands, on_record)
        out.extend(handed)
        crude = crude or handed_crude
    for rest, made in held_back.values():
        crude = True
        if unheld is not None:
            unheld.append((rest, made))
    return out, crude, blocks


def every_command(s, cwd="", scripts=None, feed=True, ways_left_untried=None):
    """Every command s runs, as (dir, text, wrapper, why, depth): the commands reading (commands(), or the
    crude cut when it cannot be trusted) with the commands each wrapper runs right after it (wrapped,
    claude-config#1478). wrapper is "" for a command that is none; why is "" unless the wrapper's
    string cannot be read, and then says why; depth is how many wrappers the command is inside.
    scripts, a list, reads each script file a command runs too, its commands right after the script's
    record one wrapper deeper, and is given (path, text) for each file read (claude-config#2301); a
    relative script name is resolved only against an absolute cwd, so pass the session's directory.
    The commands of a text s hands a shell some other way than as a string (a pipe, a heredoc, a
    file s writes and then runs) follow that shell's record too (claude-config#4507). feed=False
    leaves those out, for a caller that reads what a shell is handed its own way and would judge
    a script's lines as commands typed on the line; feed="builtin" leaves out all but those of a
    command whose first word is `builtin`, for such a caller that does not look behind that word."""
    out, reading_around = [], getattr(_READING_AGAIN, "now", None)
    for d, t, wrap, rest, _, _, depth in _records(s, cwd, 0, scripts, fields=False, feed=feed)[0]:
        wrapper, _, why = wrap.partition("\x1d")
        out.append((d, _text_from_the_command_behind(t, rest), wrapper, why, depth))
    if ways_left_untried is not None:
        ways_left_untried.append(_READING_AGAIN.last_left_ways_untried if reading_around is None else reading_around.left_ways_untried)
    return out


def read_crudely(s, cwd=""):
    """Whether every_command(s) may leave out a command s runs: only the crude cut could read s, or
    s hands a shell commands made as the line runs, or commands deeper than the reader follows.
    every_command() gives its caller no word of that, so a caller that passes what it finds nothing
    in asks this beside it and judges such a command by the words it holds (claude-config#4507).
    read() says the same by its exit code."""
    return bool(_records(s, cwd, 0, None, fields=False)[1])


def handed_unread(s, cwd=""):
    """(command, made) for each command of s, past its assignments, that hands a shell, or a script
    file it runs, a text that is in no record: one made as the line runs (a filter's output), one
    deeper than the reader follows, or one only the crude cut can read. made says the line has by
    then written a file with a text that cannot be told and read it back (`sed ... > f.sh; bash
    f.sh`), so the file as it is on disk before the line runs is not what the shell is handed. []
    where s hands none. Narrower than read_crudely(), which is also true of a quote that never
    closes in s itself, where the crude cut still gives every command. Wider in one way: once
    one command of s is handed a text that cannot be told, every later command of s that runs a
    shell, a script file or a sourced file is given too, with made as it is for that command.
    For a gate that reads a
    shell's input or its script file its own way and asks only about what that reading cannot
    see (claude-config#4507)."""
    unheld = []
    _records(s, cwd, 0, None, False, unheld)
    return unheld


def read(s):
    """The commands reading, each record with its words, its git -C directory and whether it is alone.

    Everything lib/push-scope.sh and lib/merge-target.sh ask of one command, answered by one python
    start rather than one per command (claude-config#1040): ps_is_git_push asked python for the words
    of every command in the line, so a heredoc commit, forty short commands and a push started 44
    pythons in every push hook (measured 2026-10-12). The commands a wrapper runs are records of their
    own after it (claude-config#1478), and a wrapper that holds a string is never alone, since read on
    its own it is more than one command; a script run by its path or sourced (`direct`, `source`,
    claude-config#1623) holds none, so it can be alone as any plain command can.
    """
    rows, rc = _read_rows(s)
    return "".join("\x1c".join(row if row[-1] else row[:-1]) + "\x1e" for row in rows), rc


def _read_rows(s):
    _SUB_BODIED[0] = []
    try:
        records, crude = _records(s, "", 0)
    finally:
        headers, _SUB_BODIED[0] = _SUB_BODIED[0], None
    out = []
    # A function whose body is a subshell leaves its header on no record, so each one is named on
    # the first record: a caller asks whether a later command calls a function the command
    # defines, by its name. A text that could only be cut crudely had no reading to meet the
    # header, so the first is looked for in the text as written, where one in a quoted string is
    # found too.
    tail = []

    def commented(text):
        """Whether a command's text stands only in the comment a one line text ends on. Asked
        only of a command there is something to name on, so most commands are read once."""
        if not tail:
            tail.append(_comment_tail(s))
        text = text.strip()
        return tail[0] is not None and bool(text) and s.find(text) >= tail[0]

    bodied = []
    for h in headers:
        name = None if commented(h) else function_named(h)
        if name and name not in bodied:
            bodied.append(name)
    if not bodied and crude:
        written = FUNC_SUB_BODY.search(s)
        bodied = [_function_name(written.group(1))] if written else []
    for d, t, wrap, rest, assigns, field, _ in records:
        # A script run by its path or sourced holds no records of its own (claude-config#1623), so
        # it can be alone as any plain command can.
        container = wrap and wrap.partition("\x1d")[0] not in ("direct", "source")
        words = command_words(t)
        place = name_place(words, rest)
        fields = (d, t, "\x1f".join(words), git_dir(rest), "1" if not container and alone(t) else "0",
                  rest, assigns, field, wrap, place)
        moves = folder_moves(t, words, rest, wrap, place)
        if moves and commented(t):
            moves = ""
        if bodied and not out:
            moves = "\x1d".join(([moves] if moves else []) + ["F:" + name for name in bodied])
        out.append(fields + (moves,))
    return out, 3 if crude else 0


CUTS_A_LIST = re.compile("[\x00\x01\x1c\x1e\x7f]")
LIST_FIELDS = (0, 1, 2, 3, 5, 6, 7, 8, 9, 10)
LOSES_A_BREAK = frozenset((6, 7, 8))


LONGEST_FILED = 600
NO_DIGIT_OF_64 = re.compile(b"[^0-9a-zA-Z@_]")
DIGITS_OF_64 = {digit: k for k, digit in enumerate(b"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ@_")}


def filed_number(text):
    held = text.encode("utf-8", "replace")
    number = len(held)
    if number > 240:
        held = held[:120] + held[-120:]
    for i in range(0, len(held) + -len(held) % 60, 30):
        digits = NO_DIGIT_OF_64.sub(b"", held[i:i + 30]).ljust(30, b"0")
        for j in (0, 10, 20):
            ten = 0
            for digit in digits[j:j + 10]:
                ten = ten * 64 + DIGITS_OF_64[digit]
            number = (number * 1000003 + ten) % 2147483647
    return number


def _filed_by_length(kinds, size, by_number=frozenset()):
    places = {}
    for texts, start, odd in kinds:
        for k, text in enumerate(texts, start):
            places.setdefault(size(text) * 2 + odd, []).append((" %d" % k, text))
    out = []
    long_ones = []
    for at, held in places.items():
        whole = "".join(place for place, _ in held)
        if len(whole) <= LONGEST_FILED and at not in by_number:
            out += [str(at), whole]
            continue
        numbered = {}
        for place, text in held:
            numbered.setdefault(filed_number(text), []).append(place)
        long_ones += [(number, at & 1, "%d %d" % (at, number), "".join(some)) for number, some in numbered.items()]
    for _, _, where, some in sorted(long_ones):
        out += [where, some]
    return out


SETS_NAMES = ("export", "declare", "local", "readonly", "typeset")
ADDS_TO_A_NAME = re.compile(r"[^\W\d]\w*\+=")
CLOSES_A_BODY = re.compile(r"[^!-~]*\}")
OWN_WORDS = re.compile(r"\$\{?[@*]|\$\{?\d")
NAME_HELD = re.compile(r"\w+")
PROGRAM_MADE = re.compile(r'[ \t\n]*"?[$`]')
NAMES_A_CLIENT = re.compile(r"(?:\A|[ \t\n/])(?:curl|wget)(?:[ \t\n]|\Z)")
HOLDS_A_BLANK = re.compile(r"[ \t\n\r\f\v]")
RUNS_ALONE = frozenset(("curl", "wget", "npm"))
RUNS_THE_NEXT = frozenset(("bash", "sh", "zsh", "python", "python3", "eval", "source"))
RUNS_A_SCRIPT = frozenset(("run", "run-script"))
NAMED_PROGRAM = re.compile(r"\$\{?[^\W\d]")


def _made_subcommand(field):
    return field.startswith("git\x1d") and _made_as_run(field.split("\x1d", 2)[1])


def _about_names(row, _):
    return "F:" in row[10] or row[5].startswith("alias")


def _about_functions(row, known):
    if not known[1]:
        return False
    text, words, rest, field, wrap, moves = row[1], row[2], row[5], row[7], row[8], row[10]
    if "F:" in moves or "V:" in moves or CLOSES_A_BODY.match(text) or _made_subcommand(field):
        return True
    if not wrap and (not field or field.startswith("capitals\x1d")) and OWN_WORDS.search(words):
        return True
    front = text.rfind(rest) if rest else -1
    return "{" in (text if front < 0 else text[:front])


def _about_hidden(row, _):
    return (row[5].startswith("trap") and "push" in row[5]) or (row[7].startswith("git\x1d") and "{" in row[7])


def _about_pushes(row, _):
    return "push" in row[2] or "push" in row[6] or _made_subcommand(row[7])


def _about_unplaced(row, _):
    field, wrap = row[7], row[8]
    return ((field.startswith("git\x1d") and field.split("\x1d", 3)[2] != "") or field.startswith("capitals\x1d")
            or wrap.startswith(BRACE + "\x1d") or wrap.endswith("\x1d" + WHY_VARIABLE) or "trap" in row[5])


def _about_values(row, _):
    return bool(row[6]) or row[5].lstrip().startswith(SETS_NAMES) or ADDS_TO_A_NAME.match(row[5]) is not None


def _about_programs(row, known):
    programs = known[0]
    return bool(programs) and not programs.isdisjoint(NAME_HELD.findall(row[6] + "\x1f" + row[2]))


def _about_subcommands(row, _):
    return row[7].startswith("git\x1d")


def _about_requests(row, _):
    return row[7].startswith("gh\x1d")


def _program_is_made(row):
    return PROGRAM_MADE.match(row[5]) is not None


def _names_a_made_number(command):
    start = command.find("/pulls/") + len("/pulls/")
    end = command.rfind("/merge")
    return start >= len("/pulls/") and end > start and _made_as_run(command[start:end])


def _hands_words_on(words):
    words = words.split("\x1f")
    for k, word in enumerate(words):
        last = k + 1 == len(words)
        program = word.rsplit("/", 1)[-1]
        if program == "su" and not last:
            return True
        if k == 0 or HOLDS_A_BLANK.search(word):
            continue
        if "gh" in word or program in RUNS_ALONE:
            return True
        if not last and (program in RUNS_THE_NEXT or (program in RUNS_A_SCRIPT and words[k + 1] == "merge")):
            return True
    return False


def _names_filled_in(rows):
    names = set()
    for row in rows:
        if _program_is_made(row):
            names.update(NAME_HELD.findall(row[5].split(None, 1)[0]))
        if row[7].startswith("gh\x1d"):
            for word in row[7].split("\x1d", 3)[1:3]:
                if _made_as_run(word):
                    names.update(NAME_HELD.findall(word))
    return names


def _about_routes(row, known):
    if (_program_is_made(row) or row[7].startswith("gh\x1d") or NAMES_A_CLIENT.search(row[5])
            or _names_a_made_number(row[5]) or _hands_words_on(row[2])):
        return True
    if row[5] and not row[5].lstrip().startswith(SETS_NAMES):
        return False
    return bool(known[2]) and not known[2].isdisjoint(NAME_HELD.findall(row[6] + "\x1f" + row[2]))


PLACES_FOR = (_about_names, _about_functions, _about_hidden, _about_pushes, _about_unplaced, _about_values,
              _about_programs, _about_subcommands, _about_requests, _about_routes)


def _programs_named_by_a_variable(rows):
    names = set()
    for row in rows:
        words = row[2].split("\x1f")
        at = int(row[9]) if row[9].isdigit() else 0
        if at < len(words) and NAMED_PROGRAM.match(words[at]):
            names.update(NAME_HELD.findall(words[at]))
    return names


def places_of(rows, first):
    known = (_programs_named_by_a_variable(rows), any("F:" in row[10] for row in rows), _names_filled_in(rows))
    lists = [[k for k, row in enumerate(rows, first) if about(row, known)] for about in PLACES_FOR]
    return ([str(len(some)) for some in lists] + [str(sum(some)) for some in lists]
            + [" ".join(map(str, some)) for some in lists] + ["end"])


def read_lists(raw, first, reading, in_bytes, places=False, by_number=frozenset()):
    data = io.TextIOWrapper(io.BytesIO(raw), encoding="utf-8", errors="replace").read()
    rows, rc = _read_rows(data)
    if b"\r" in raw or data.encode("utf-8", "replace") != raw or any(CUTS_A_LIST.search(field) for row in rows for field in row):
        return "records\x1e" + "".join("\x1c".join(row if row[-1] else row[:-1]) + "\x1e" for row in rows) + "end", rc
    alone = [row for row in rows if row[4] == "1" and row[1] != data]
    size = (lambda text: len(text.encode("utf-8", "replace"))) if in_bytes else len
    columns = []
    for field in LIST_FIELDS:
        column = [row[field] for row in rows]
        column += [""] * len(alone) if field == 0 else [row[field] for row in alone]
        if field in LOSES_A_BREAK:
            column = [one[:-1] if one.endswith("\n") else one for one in column]
        columns.append(column + ["end"])
    filed = _filed_by_length((([row[1] for row in rows], first, 1), ([row[1] for row in alone], reading + 1, 0)), size, by_number)
    blocks = [["lists", str(len(rows)), str(len(alone)), str(len(filed))]]
    copies = [str(first + len(rows) + k) for k in range(len(alone))]
    columns.append(copies + ["0"] * len(alone) + ["1"] * len(alone) + filed + ["end"])
    if places:
        columns.append(places_of(rows, first))
    return "\x1c".join(["\x1e".join(block) for block in blocks + columns] + ["end"]), rc


# ---- a folder change the commands reading does not follow (claude-config#5300) -------------------
# commands() moves a shell's directory for a cd that shell runs itself (_folder_both_shells_enter)
# and for nothing else, so the directory a record carries says nothing of a command that changes folder any other
# way. The shells do not agree on where three of the other forms leave the shell (`command cd a`
# moves bash, sh and dash and not zsh; `chdir a` moves zsh and dash and is no command to bash or
# sh; `pushd a` moves bash, sh and zsh and is no command to dash: bash 3.2.57, zsh 5.9, sh and
# dash), so none is followed here. Each is NAMED, for a caller that must not place a command where
# the shell will not run it (lib/merge-target.sh mt__place). The directory each record carries is
# the same with or without a name, so no other caller reads a command differently.
SHELL_MOVES = ("pushd", "popd", "chdir")
# Runners that are programs. A cd handed to one is a program of its own, started and ended with
# the shell left where it was. A runner not listed is taken for a word of the shell, whose cd may
# move it.
RUNS_PROGRAM = frozenset(("caffeinate", "doas", "env", "gtimeout", "nice", "nohup", "rtk", "stdbuf", "sudo",
                          "timeout", "xargs"))
# What follows the name of a form that can change folder with nothing in the command saying
# whether it does or where to: the text it runs is made as the line runs, or is in no reading.
MAY_MOVE = ", which can change folder"
# A runner that starts its command in the folder one of its own options names: the option's
# letter and its long form.
RUNNER_FOLDER = {"env": ("C", "--chdir"), "sudo": ("D", "--chdir")}
# A function's header right before the ( of a body written as a subshell, `f() ( cmd )`, anywhere
# in the text of a command no reading could follow. The ( of `function f ()` is the header's own.
# It is looked for in the text as written, so a header inside a quoted string is found too: of
# such a command a caller reads one more function than it defines, never one fewer.
FUNC_SUB_BODY = re.compile(r"(?:^|[\s;&|({])(" + FUNC_HEAD.pattern + r")\((?!\(|\s*\))")


def _comment_tail(s):
    """Where the first comment of a one line text starts, or None for a text with a line break or
    with no comment. The reading ends such a comment at a `; `, which is how a flattened text
    writes a line break, and reads what follows as commands. A shell handed the line reads none of
    it, so read() names no folder change there: a merge behind such a `; ` is still read as a
    merge, and is placed as it was."""
    if "\n" in s or "#" not in s:
        return None
    found = []
    try:
        commands(s, comments=found)
    except Unreadable:
        return None
    return min(start for start, _ in found) if found else None


def _function_name(header):
    """A function's name from its header as written, `f()` or `function f`."""
    return re.sub(r"\s*\(\s*\)\s*$", "", re.sub(r"^function\s+", "", header.strip())).strip()


def function_named(text):
    """The name of the function whose definition one command's text opens (`f() { cmd`, `function f
    { cmd`, zsh's `f() cmd`), or None. The header is found where command_rest passes it over: behind
    the reserved words that only open or continue a compound command."""
    s = spaced(join_continuations(text)).lstrip()
    while True:
        m = re.match(r"(\S+)(\s+|$)", s)
        if m and m.group(1) in RESERVED:
            s = s[m.end():]
            continue
        header = FUNC_HEAD.match(s)
        if not header:
            return None
        return _function_name(header.group(0))


def _runner_folder(front):
    """The runner and option, `env -C`, that start a command in another folder, from the words in
    front of the command's own name, or None. A short option is found inside a cluster up to the
    first letter that takes a value, whose value the rest of the word is."""
    for at, word in enumerate(front):
        runner = word.split("/")[-1]
        if runner not in RUNNER_FOLDER:
            continue
        letter, long_form = RUNNER_FOLDER[runner]
        values = RUNNERS.get(runner, ("", set()))[0]
        for option in front[at + 1:]:
            if option == long_form or option.startswith(long_form + "="):
                return "%s %s" % (runner, long_form)
            if not option.startswith("-") or option.startswith("--"):
                continue
            for flag in option[1:]:
                if flag == letter:
                    return "%s -%s" % (runner, letter)
                if flag in values:
                    break
    return None


def _as_written(text):
    """A step of a command as it is written, for a sentence a person reads: each run of blanks and
    control characters one space, and no more than 60 characters."""
    said = " ".join("".join(c if c >= " " else " " for c in text).split())
    return said if len(said) <= 60 else said[:57] + "..."


def _name_made_as_run(rest):
    """The name a command opens on, as written, where it is made as the line runs: a variable or a
    substitution outside single quotes, in a word with no / written in it. Such a name can be
    pushd, a function or an alias. None for any other name: with a / written in the word it is a
    path, and what a path runs is a program, which moves no shell."""
    s = rest.lstrip()
    i, n, quoted, made, path = 0, len(s), False, False, False
    while i < n:
        c, nx = s[i], s[i + 1:i + 2]
        if not quoted and (c.isspace() or c in ";|&<>()"):
            break
        if c == "\\":
            i += 2
        elif c == '"':
            quoted = not quoted
            i += 1
        elif not quoted and (c == "'" or (c == "$" and nx == "'")):
            end = _past(s, i)
            path = path or "/" in s[i:end]
            i = end
        elif c == "`" or (c == "$" and nx == "{"):
            made = True
            i = _past(s, i)
        elif c == "$" and nx == "(":
            made = True
            i = _past(s, i + 1)
        elif c == "$" and re.match(r"[A-Za-z_0-9@*#?!$-]", nx):
            made = True
            i += 2
        else:
            path = path or c == "/"
            i += 1
    return s[:i] if made and not path else None


def _made_as_run(word):
    """Whether a word, its quotes off, holds a variable or a substitution: what it is made of is
    known only as the line runs."""
    return "$" in word or "`" in word


def _trap_sets(args):
    """Whether a trap's arguments set a command to run: an action, neither `-` nor empty, in front
    of what it is set for, or one word made as the line runs, which can be both. A trap that
    lists, or puts a signal back, sets none."""
    while args[:1] == ["--"]:
        args = args[1:]
    if not args or args[0] in ("-", "") or re.fullmatch(r"-[lp]+", args[0]):
        return False
    return len(args) > 1 or _made_as_run(args[0])


def folder_moves(text, words, rest, wrap, place):
    """What one command does to the folder commands run in that commands() does not follow, as
    marks with 0x1d between them, or "" for a command that does nothing of the kind:

      S:<form>  it moves the shell around it: pushd, popd, chdir, a cd that
                _folder_both_shells_enter gives no folder for (`command cd`, `cd sub 10>o`), an
                eval or a braced word that holds a cd
      M:<form>  it runs a text no reading holds, which may move the shell around it: a sourced
                file, an alias the command defines, a trap, an eval of a variable. The form is
                the command as written, what it is, and MAY_MOVE
      V:<form>  its own name is a variable or a substitution, which may move the shell as an M
                form does. The form is that name as written, what it is, and MAY_MOVE. A mark of
                its own, because the command a caller asks about can be this very one (`$GH pr
                merge 7`), which is no change of folder in front of itself
      R:<form>  a runner starts it in another folder: `env -C`, `env --chdir`, `sudo -D`, and a
                find that runs it in the folder of each file found (`find -execdir`)
      F:<name>  it opens the definition of a function, whose commands run in whatever folder each
                call is made from, which no reading here follows

    A cd the reading follows has no mark, and neither has the cd that opens a function's body,
    which the function's own mark covers: a caller finds either by the command's name. What a
    runner that is a program is handed (`sudo cd`, `timeout 60 "$TOOL"`) is a program too, and has
    no S, M or V mark. words, rest, wrap and place are the record's own: command_words of the
    text, the command from its name on, its wrapper field and name_place. With no place the words
    in front of the name cannot be told, so no runner is read from them and a cd is named alone."""
    found = []
    name = function_named(text)
    if name is not None:
        found.append("F:" + name)
    own = _cut_words(rest)
    head = own[0] if own else ""
    front = words[:int(place)] if place else []
    before = [w for w in front if w not in RESERVED and not ASSIGNMENT.match(w)]
    variable = _name_made_as_run(rest)
    if any(w.split("/")[-1] in RUNS_PROGRAM for w in before):
        pass
    elif head in SHELL_MOVES:
        found.append("S:" + head)
    elif head == "cd":
        if name is None and _folder_both_shells_enter(text) is None:
            found.append("S:" + " ".join(before + ["cd"]) if before else "S:a cd written a way no gate reads")
    elif head in ("source", "."):
        found.append("M:%s, a sourced file%s" % (_as_written(rest), MAY_MOVE))
    elif head == "alias" and any("=" in w or _made_as_run(w) for w in own[1:]):
        found.append("M:%s, an alias defined here%s" % (_as_written(rest), MAY_MOVE))
    elif head == "trap" and _trap_sets(own[1:]):
        found.append("M:%s, a trap%s" % (_as_written(rest), MAY_MOVE))
    elif variable is not None:
        found.append("V:%s, a command named by a variable%s" % (_as_written(variable), MAY_MOVE))
    wrapper, _, why = wrap.partition("\x1d")
    if why == WHY_EVAL_CD:
        found.append("S:%s holding a cd" % (wrapper if wrapper != BRACE else "a word in braces"))
    elif wrapper == "eval" and why == WHY_VARIABLE:
        found.append("M:%s, an eval of a variable%s" % (_as_written(rest), MAY_MOVE))
    elif why == WHY_EXECDIR:
        found.append("R:" + wrapper)
    runner = _runner_folder(front)
    if runner:
        found.append("R:" + runner)
    return "\x1d".join(found)


# ---- the flattened form the push hooks read (claude-config#3470) --------------------------------
# lib/push-scope.sh's segmented mode hands a hook the command with each line break written as "; ".
# It did that to a line break a backslash joins to the next line as well, so the backslash escaped
# the ; and the two lines were read as one command with a ; among its words: `echo ok &&`, a
# backslash, a line break and `git push` ran the push in bash and zsh and was no push to any hook
# reading that form, and neither was `git`, the same two characters and `push`. Measured
# 2026-11-25 against bash 3.2.57 through check-style-guide.sh and check-add-scope.sh.
FLAT_BREAK = "; "


def _named(text):
    """What a reading of a flattened text names, for flattened(): a count of (directory, program)
    for each command and of (directory, tool, subcommand) and (directory, tool, subcommand, action)
    for each git, gh or rtk command, or None where the text can only be read by the crude cut. A
    word that ends in a ; is what an unjoined backslash left behind, never a program's or a
    subcommand's name, so it names nothing."""
    records, crude = _records(text, "", 0)
    if crude:
        return None
    named = {}
    for d, _, _, rest, _, field, _ in records:
        word = first_word(rest)[0]
        keys = [(d, word)] if word and not word.endswith(";") else []
        tool, sub, act = (field.split("\x1d") + ["", ""])[:3] if field else ("", "", "")
        if sub and not sub.endswith(";"):
            keys.append((d, tool, sub))
            if act and not act.endswith(";"):
                keys.append((d, tool, sub, act))
        for key in keys:
            named[key] = named.get(key, 0) + 1
    return named


def _named_more(a, b):
    """The names counted more times in a than in b (_named), each with how many more. A plain
    dict and not collections.Counter: this file is loaded by the gate whose judgements
    lib/judgement-cache.py keeps, which lists every module the gate's libraries import, and a
    count of names is no reason to add one to that list."""
    return {k: n - b.get(k, 0) for k, n in a.items() if n > b.get(k, 0)}


def flattened(s):
    """s as the push hooks read it: each backslash and line break the shell removes taken out
    first, as the shell does before it reads words, then each line break left written as "; ".

    Which pairs the shell removes is commands()'s reading of the text as typed (its `joined`): one
    inside single quotes, in a comment or in the text of a heredoc's body stays, written as it
    always was. Where that reading cannot be vouched for (it cannot read the text to its end, or
    names a line it is unsure of) nothing is joined and the text is flattened as it always was.
    An operator a backslash and a line break split is named in `unsure` too and is no such doubt:
    the joined text holds it whole, so the text is joined as it was before those were named
    (split_operator, claude-config#3504).

    No hook may be handed fewer commands than before, so the joined text is given only where it
    names every command the plain flattening names, in the same directory (_named). The plain
    flattening names some the shell never runs: `sudo -u`, the two characters and `git push` gives
    the push to sudo as the user's name, and read unjoined it was a push. Where the joined text
    would lose one of those and name nothing new, the plain flattening is given, and where it
    would lose one and name another, both are given, the joined text first, so a hook reads every
    command either holds.

    What this text still hides is never written into it (claude-config#3739): it is a reading of
    its own, second_reading(), which a hook judges apart from this one.
    """
    plain = s.replace("\n", FLAT_BREAK)
    return _pairs_joined(s, plain)[1] if "\\\n" in s else plain


def second_reading(s):
    """What flattened(s) still hides from a hook, as a text of its own, or None where it hides
    nothing this can read (claude-config#3739). Two readings of the command as typed:
      * after a heredoc's opener, on its line. Written as "; " the line break that starts a
        body cannot be told from a ; after the opener: `cat <<EOF; git push`, the body and its
        closing line ran the push in bash and zsh, and the push was the body's first line to
        every hook reading the flattened form. So each body is moved up to follow the command
        that opens it (opener_lines);
      * in a string a wrapper hands a shell, and inside backquotes, which are read by a shell
        of their own: `bash -c 'git`, the pair and `push'` ran the push, and so did the same
        inside backquotes. So those are written as that shell reads them (inner_typed).

    THE TWO TEXTS ARE NEVER WRITTEN INTO ONE, because a gate reads the folder, the range and the
    repository of a push from the whole text it is handed, so a command either text holds would
    change how the gate reads the other's. flattened() holds nothing of this reading, a hook
    judges it alone, and this text is judged by a second run of the same hook that can only
    refuse (lib/push-scope.sh, ps_both_readings).

    The first of the rewritings (_reread) that names a command flattened(s) does not. Either
    text may be one only the crude cut reads: a quoted word that runs over the lines after an
    opener makes the flattened form one, and a line left open after a later opener makes the
    rewriting one, and the shell runs what each hides all the same. A hook reads such a text
    with the crude cut, as it reads any other text nothing can vouch for."""
    plain = s.replace("\n", FLAT_BREAK)
    typed, flat = _pairs_joined(s, plain) if "\\\n" in s else (s, plain)
    was = _held(flat)
    for other in _reread(typed):
        text = other.replace("\n", FLAT_BREAK)
        if _named_more(_held(text), was):
            return text
    return None


def _reread(typed):
    """The command as typed written as the shells that read it read it (claude-config#3739), for
    second_reading(): with its opener lines rewritten and its wrappers' strings and backquotes
    read as their shell reads them, and then with the opener lines alone, for where the first
    names nothing more. Nothing where neither changes the text."""
    out = []
    moved = opener_lines(typed) if "<<" in typed else None
    base = typed if moved is None else moved
    if ("\\\n" in base or "<<" in base) and ("'" in base or "`" in base):
        inner = inner_typed(base)
        if inner is not None:
            out.append(inner)
    if moved is not None:
        out.append(moved)
    return out


def _held(text):
    """A count of every command the reading of a flattened text gives a hook, a wrapper's
    commands with it, each as (directory, text, wrapper, depth), whether the whole text was read
    or the crude cut made the reading. Every field read mode prints is made from those four.
    The blanks in front of a command's text say where it stood, not what it is."""
    records, _ = _records(text, "", 0, fields=False)
    held = {}
    for d, t, wrap, _, _, _, depth in records:
        key = (d, t.lstrip(), wrap, depth)
        held[key] = held.get(key, 0) + 1
    return held


# What ends a word either side of a join, for _joined_at(), besides a blank: an operator or a
# quote. And a word ps_has_override reads as a skip word, where it stands as that pattern asks.
WORD_END = ";&|()<>'\"`"
SKIP_WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=1")


def _joined_at(text, at, end):
    """text with text[at:end] taken out, a backslash and line break (or, inside backquotes, the
    run commands() names) that the shell reading this part of the command removes.

    Except where that would put a skip word together (claude-config#3739). A hook honours
    NAME=1 wherever it stands in the text it is handed, after a blank or a separator and before
    a blank or the end, and a join made here could assemble one the command as typed never
    held: `bash -c 'true; SKIP_STYLE_`, the pair and `CHECK=1 true'`, beside a push the old text
    names, stood the style gate down. There the pair is not dropped but written after the word,
    which is then followed by a backslash and is no skip word to any hook, while the command
    behind it is still read with an assignment in front."""
    a = at
    while a and not text[a - 1].isspace() and text[a - 1] not in WORD_END:
        a -= 1
    b = end
    while b < len(text) and not text[b].isspace() and text[b] not in WORD_END:
        b += 1
    stands = (a == 0 or text[a - 1].isspace() or text[a - 1] in ";&|") and (b == len(text) or text[b].isspace())
    if stands and SKIP_WORD.fullmatch(text[a:at] + text[end:b]):
        return text[:at] + text[end:b] + text[at:end] + text[b:]
    return text[:at] + text[end:]


def _wrapper_strings(cut, depth=0, out=None):
    """The strings the wrappers among cut, a reading of a command as typed, hand on to be read as
    commands (wrapped), and the strings the wrappers in those hand on in turn."""
    out = set() if out is None else out
    for _, t in cut:
        found = wrapped(command_rest(t)[0])
        if found is None or found[1] is None or depth >= MAX_DEPTH:
            continue
        for string in (found[1],) + tuple(getattr(found[1], "readings", ())):
            if string in out:
                continue
            out.add(string)
            try:
                inner = commands(string, typed=True)
            except Unreadable:
                inner = crude_commands(string)
            _wrapper_strings(inner, depth + 1, out)
    return out


def inner_typed(s, depth=0):
    """s, the command as typed, with the text another shell reads written as that shell reads it
    (claude-config#3739), or None where that changes nothing:
      * a single quoted string that is the whole of what a wrapper hands on to be read as
        commands (`bash -c`, `eval`, `watch` and the rest of wrapped()), and stands in that
        wrapper's own command (_wrapper_spans), is written as _string_read() writes it. Any
        other single quoted string (an argument of `echo`, a commit message, though it hold
        the very text a wrapper beside it is handed) is read by no shell and is left as typed;
      * inside backquotes, each run of backslashes and line break that joins the next line for
        their shell is taken out (commands()'s `reread`).
    No join puts a skip word together (_joined_at). A text that cannot be read to its end has
    its backquotes rewritten as far as it was read, and the strings of the wrappers the crude
    cut finds."""
    found, parts = [], []
    try:
        cut = commands(s, parts=parts, reread=found, typed=True)
        held = [(p["start"], p["end"], [(x[0], x[1]) for x in p["inner"]], [c]) for c, p in zip(cut, parts)]
    except Unreadable:
        held = _crude_pieces(s)
    spans = _wrapper_spans(held) if any(kind == "'" for kind, _, _ in found) else ()
    text = s
    for kind, at, end in sorted(found, key=lambda e: e[1], reverse=True):
        if kind == "`":
            text = _joined_at(text, at, at + end)
        elif any(start <= at and end <= stop and text[at:end] in strings
                 and not any(a <= at and end <= b for a, b in inner) for start, stop, inner, strings in spans):
            text = text[:at] + _string_read(text[at:end], depth) + text[end:]
    return text if text != s else None


def _crude_pieces(s):
    """The pieces crude_commands() cuts s into, each as (start, end, [], commands): s[start:end]
    is the piece, and commands the piece and the commands that may be written inside it
    (crude_inner). For inner_typed(), which must know where in the text a command stands."""
    held, at = [], 0
    for m in list(CRUDE_CUT.finditer(s)) + [None]:
        end = len(s) if m is None else m.start()
        if s[at:end].strip():
            held.append((at, end, [], [("", s[at:end])] + [("", t) for t in crude_inner(s[at:end])]))
        at = end if m is None else m.end()
    return held


def _wrapper_spans(held):
    """(start, end, inner, strings) for each of held, the commands of a text as typed with where
    each stands, that hands a string on to be read as commands: strings is what it and the
    wrappers inside that string hand on (_wrapper_strings), and inner the stretches of
    s[start:end] that are substitutions, whose commands are among held themselves. A single
    quoted string is a wrapper's only where it stands in that wrapper's own command: the same
    text as an argument of `echo` beside it is read by no shell."""
    spans = []
    for start, end, inner, cut in held:
        strings = _wrapper_strings(cut)
        if strings:
            spans.append((start, end, inner, strings))
    return spans


def _string_read(s, depth):
    """s, a string a wrapper hands on to be read as commands, written so that its flattened form
    is read as the shell reading s reads it (claude-config#3739). Each backslash and line break
    that shell removes is taken out, and only those: which they are is that string's own reading
    (_joins), as it is for the text around it, so one that ends a comment or stands in a quoted
    heredoc's body stays. Taken out of there it made the next line part of the comment or of
    the body, and hid a command both shells run. Then the string's opener lines are rewritten
    (opener_lines), and its own backquotes and wrappers' strings (inner_typed)."""
    text = s
    if "\\\n" in text:
        for i in reversed(_joins(text)):
            text = _joined_at(text, i, i + 2)
    if "<<" in text:
        text = opener_lines(text) or text
    if depth < MAX_DEPTH and ("\\\n" in text or "<<" in text) and ("'" in text or "`" in text):
        text = inner_typed(text, depth + 1) or text
    return text


def _joins(s):
    """Where s, a command as typed, holds a backslash and line break the shell reading it removes
    (commands()'s `joined`), in order; nothing where that reading cannot be vouched for: it
    cannot read the text to its end, or names a line it is unsure of."""
    joined, unsure = [], []
    try:
        commands(s, unsure=unsure, joined=joined)
    except Unreadable:
        return []
    # An operator a backslash and a line break split is named in unsure, and is no doubt here: the
    # joined text holds it whole, as bash reads it, and _pairs_joined's checks keep every command
    # the plain flattening names beside it. Flattened plain, a `$`, the pair and `(git push)` is a
    # `$`, an escaped `;` and a parenthesis, which names no push (claude-config#3504).
    if [m for m in unsure if not split_operator(s, m[0])]:
        return []
    return sorted(set(joined))


def _pairs_joined(s, plain):
    """(typed, flat) for a text holding a backslash and a line break (claude-config#3470): flat is
    what flattened() gives, and typed is the text as typed
    that flat is the flattening of, s itself or s with each pair the shell removes taken out."""
    joined = _joins(s)
    if not joined:
        return s, plain
    kept, at = [], 0
    for i in joined:
        kept.append(s[at:i])
        at = i + 2
    kept.append(s[at:])
    typed = "".join(kept)
    joint = typed.replace("\n", FLAT_BREAK)
    was, now = _named(plain), _named(joint)
    if was is None or now is None:
        return s, plain
    if not _named_more(was, now):
        return typed, joint
    if not _named_more(now, was):
        return s, plain
    both = joint + FLAT_BREAK + plain
    held = _named(both)
    either = {k: max(was.get(k, 0), now.get(k, 0)) for k in set(was) | set(now)}
    return (typed, both) if held is not None and not _named_more(either, held) else (s, plain)


# How many rounds of rewrites opener_lines() makes of one text. One reading settles the first
# separator after an opener on every line that has one, so the count that matters is how many
# such separators one line holds, or how deep one such line sits inside another's body, never
# how many such lines there are.
OPENER_LINE_LIMIT = 64


class Unsettled(Exception):
    """opener_lines() made OPENER_LINE_LIMIT rounds of rewrites and the text still holds one to
    make. A text rewritten that far and no further still hides whatever stands after the next
    separator, so it is no reading to hand a hook, and no saying that nothing is hidden."""


def opener_lines(s):
    """s, the command as typed, written so that its flattened form is read as the shell reads s
    (claude-config#3739), or None where there is nothing to rewrite.

    The shell runs every command on the line that opens a heredoc and reads the body from the next
    line. These rewrites, the first on each such line at every reading until none is left:
      * a "; " between two commands after an opener, on a line whose heredocs all close: the
        bodies of the heredocs opened before it, closing lines and all, are moved up to follow the
        command that opens them, and what stood after the "; " follows on a line of its own. A
        ; and a line break separate two commands alike, so `cat <<EOF; git push`, the body and
        EOF is `cat <<EOF`, the body, EOF and then `git push`: the shape the flattened form has
        always been read right in;
      * a heredoc still waiting for its body where the text ends (a command of one line, or an
        opener on the last line): no shell gives it one, and every command after it on the line
        runs (bash 3.2 and zsh), where the flattened form
        took those commands for the body up to a word that is the marker. Its << or <<- is
        written <<<, a here string of the marker word, which opens nothing;
      * a line one of whose heredocs never closes on a line of its own: the shell feeds it the
        rest of the text and runs every command on the line, where the flattened form closed it
        at a marker word standing on that same line (`cat <<EOF; git push; EOF` and a line
        break, which is that command with nothing after it), and hid the commands between.
        Each << on the line is written <<< as above, so the rest of the text is read as
        commands, which is only more than the shell runs.
    A text that cannot be read to its end has its bodies moved as far as
    it was read, since the shell runs each line as it reads it, and no here string written, since
    the line the text ends on is one the shell never finishes reading; second_reading() gives the
    result to a hook only as a reading apart from the text it always had. Raises Unsettled for a
    text that still holds a rewrite to make after OPENER_LINE_LIMIT rounds of them.
    """
    text = s
    for made in range(OPENER_LINE_LIMIT + 1):
        met = []
        try:
            commands(text, lines=met, typed=True)
        except Unreadable:
            pass
        # One rewrite for each line: its first "after" and what the line ends in. Each is a
        # stretch of the text of its own, so all are made from one reading, last first; one that
        # starts inside a stretch already taken (a line read out of a body) waits for the next.
        edits, floor, k = [], 0, 0
        while k < len(met):
            kind, i, n = met[k]
            k += 1
            if kind != "after":
                continue
            while k < len(met) and met[k][0] == "after":
                k += 1
            if k == len(met):
                break
            ends = met[k]
            k += 1
            if ends[0] in ("end", "open"):
                group = [(at, at + (3 if text.startswith("<<-", at) else 2), "<<<") for at in sorted(ends[2])]
            else:
                start, end = ends[2][0][0], ends[2][n - 1][1]
                group = [(i, end, text[start:end] + "\n" + text[i + len(FLAT_BREAK):start])]
            if group and group[0][0] >= floor:
                edits.extend(group)
                floor = group[-1][1]
        if not edits:
            break
        if made == OPENER_LINE_LIMIT:
            raise Unsettled()
        for at, end, new in reversed(edits):
            text = text[:at] + new + text[end:]
    return text if text != s else None


def flattened_payload(text):
    """The command of a hook payload (the JSON Claude Code sends) as flattened() gives it, then
    0x1f and the payload's cwd, the shape lib/push-scope.sh's ps_parse_payload prints; or None
    where the command holds no backslash and line break, or the payload is not one this reads, so
    the caller flattens it as it always has. A 0x1f in the command is written as U+FFFD, as there
    (claude-config#2055)."""
    cmd, cwd = _payload_command(text)
    if cmd is None or "\\\n" not in cmd:
        return None
    return flattened(cmd).replace("\x1f", "\ufffd") + "\x1f" + (cwd or "")


def second_payload(text):
    """The command of a hook payload as second_reading() gives it, then 0x1f and the payload's
    cwd, the shape flattened_payload() prints; or None where there is no second reading, or the
    payload is not one this reads (claude-config#3739)."""
    cmd, cwd = _payload_command(text)
    if cmd is None or ("\\\n" not in cmd and "<<" not in cmd):
        return None
    second = second_reading(cmd)
    if second is None:
        return None
    return second.replace("\x1f", "\ufffd") + "\x1f" + (cwd or "")


def _payload_command(text):
    """(command, cwd) of a hook payload, the JSON Claude Code sends, or (None, None) where it is
    not one this reads: not a JSON object, its command not text, or its cwd neither text nor
    absent."""
    try:
        d = json.loads(text)
    except ValueError:
        return None, None
    if not isinstance(d, dict):
        return None, None
    ti, cwd = d.get("tool_input"), d.get("cwd")
    cmd = ti.get("command") if isinstance(ti, dict) else None
    if not isinstance(cmd, str) or not (cwd is None or cwd is False or isinstance(cwd, str)):
        return None, None
    return cmd, cwd


# A script whose arguments are data (claude-config#1574). `bash ./x.sh` cannot be read, since its
# commands are in the file, so check-wrapped-commands.sh refuses it beside any word git, gh or rtk,
# quoted argument text included. A few scripts, or subcommands of them, are known to run none of
# their arguments (issue-spool.sh's note hands each to python as a string; milestone-candidates.sh,
# #1610, only reads from GitHub), and the guard declares them; for one of them the words inside its
# arguments are data. data_blanked() reads that one shape and nothing else: the call, with only
# DATA_TOKEN_PREFIX in front and only 2>&1 and pipes into DATA_FILTERS behind, printed with every
# argument after the path (or subcommand) that is quoted whole replaced by '', so data_set_aside can
# look for git, gh and rtk in what is left of each pipeline of a command; None for any other shape,
# a pipeline that is then not set aside (claude-config#1492). Anything a shell would do more than split words and remove quotes ends the reading with
# None: another operator or redirection, a substitution or variable (a $ or a backtick, quoted or
# not), a backslash, a glob or brace outside quotes, a comment, any other assignment or an option
# before the script, a newline outside quotes, a quote that never closes.
DATA_UNQUOTED_REFUSED = set(";&|<>()$`\\*?[]{}!#\n")

# The one thing that may stand in front of a declared call (claude-config#1610): the account rule's
# GH_TOKEN=$(gh auth token -u <login>), which reads another account's repository without switching
# the shared one. The login is plain, as GitHub allows it (letters, digits, single hyphens inside, at
# most 39), so nothing else can ride in the substitution; any other assignment, a second one, the
# value quoted or the login written any other way is no match, and the reading ends with None.
DATA_TOKEN_PREFIX = re.compile(
    r"GH_TOKEN=\$\(gh auth token -u (?=[A-Za-z0-9-]{1,39}\))[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*\)[ \t]+")

# What may stand behind a declared call (claude-config#1610): its output piped into one of these,
# named as written, each of which only reads what it is given and prints it, and `2>&1` before the
# first pipe. sed is not among them, since its w writes a file and GNU sed's e runs a command, nor is
# awk (system()), tee (writes) or anything that runs its arguments (xargs, a shell).
DATA_FILTERS = ("grep", "head", "tail", "cut")


def _data_pipes(s):
    """s split at each | outside quotes, or None for || or |& or a quote never closed, so each piece
    can be read by _data_words on its own."""
    pieces, start, k, quote = [], 0, 0, ""
    while k < len(s):
        ch = s[k]
        if quote == "'":
            if ch == "'":
                quote = ""
        elif quote == '"':
            if ch == "\\":
                k += 1
            elif ch == '"':
                quote = ""
        elif ch in "'\"":
            quote = ch
        elif ch == "|":
            if s[k + 1:k + 2] in ("|", "&"):
                return None
            pieces.append(s[start:k])
            start = k + 1
        k += 1
    if quote:
        return None
    pieces.append(s[start:])
    return pieces


def _data_words(s):
    """(raw, value, quoted_whole) for each word of s, or None when s holds anything past plain words
    and quotes (DATA_UNQUOTED_REFUSED, a $ or backtick inside double quotes, a quote never closed)."""
    words, raw, value, quoted, unquoted, k = [], "", "", False, False, 0
    s = s.strip(" \t\n")
    while k < len(s):
        ch = s[k]
        if ch in " \t":
            if raw:
                words.append((raw, value, quoted and not unquoted))
                raw, value, quoted, unquoted = "", "", False, False
            k += 1
            continue
        if ch == "'":
            end = s.find("'", k + 1)
            if end < 0:
                return None
            raw += s[k:end + 1]; value += s[k + 1:end]; quoted = True
            k = end + 1
            continue
        if ch == '"':
            j, piece = k + 1, ""
            while j < len(s) and s[j] != '"':
                if s[j] in "$`":
                    return None
                if s[j] == "\\" and j + 1 < len(s) and s[j + 1] in '"\\\n':
                    piece += s[j + 1]; j += 2
                    continue
                piece += s[j]; j += 1
            if j >= len(s):
                return None
            raw += s[k:j + 1]; value += piece; quoted = True
            k = j + 1
            continue
        if ch in DATA_UNQUOTED_REFUSED:
            return None
        raw += ch; value += ch; unquoted = True
        k += 1
    if raw:
        words.append((raw, value, quoted and not unquoted))
    return words


def data_blanked(s, declared, home):
    """s with every argument quoted whole after a declared script (and its subcommand, when the entry
    names one) replaced by '', when s is exactly `bash <script> [<subcommand>] <arguments>`, or the same
    with the script run by its path and no bash (claude-config#1623), for one of declared ("<path>"
    or "<path> <subcommand>", the path under ~/), else None. The script is matched
    on its whole path, written ~/ or from home, so a script of the same name elsewhere is no match.
    Only DATA_TOKEN_PREFIX may stand in front, and it is left out of what is returned: it names gh
    itself, and what it runs, one plain `gh auth token`, is read as its own command by every gate.
    Behind the call only `2>&1` and pipes into DATA_FILTERS may stand, each filter's arguments read
    the same way, its quoted ones set aside as data."""
    s = s.strip(" \t\n")
    token = DATA_TOKEN_PREFIX.match(s)
    if token:
        s = s[token.end():]
    pieces = _data_pipes(s)
    if not pieces:
        return None
    s, filtered = re.sub(r"[ \t]2>&1[ \t]*$", "", pieces[0]), []
    for piece in pieces[1:]:
        fw = _data_words(piece)
        if not fw or fw[0][0] not in DATA_FILTERS:
            return None
        filtered.append(" ".join(["|", fw[0][0]] + ["''" if whole else r for r, _, whole in fw[1:]]))
    words = _data_words(s)
    if not words or not home.startswith("/"):
        return None
    # `bash <script>`, or the script run by its path (claude-config#1623): each declared script is a
    # bash script with its own bash shebang, so the two run it alike.
    at = 1 if words[0][0] == "bash" else 0
    if len(words) < at + 1:
        return None
    raw_path, path, _ = words[at]
    if raw_path.startswith("~/"):
        path = home.rstrip("/") + raw_path[1:]
    for entry in declared:
        script, _, sub = entry.partition(" ")
        if not script.startswith("~/") or " " in sub or path != home.rstrip("/") + script[1:]:
            continue
        fixed = at + (2 if sub else 1)
        if sub and (len(words) < at + 2 or words[at + 1][1] != sub):
            continue
        kept = [w[0] for w in words[:fixed]] + ["''" if whole else r for r, _, whole in words[fixed:]]
        return " ".join(kept + filtered)
    return None


def data_set_aside(s, declared, home, guarded):
    """s with every declared data call in it set aside (claude-config#1492), or None when it holds
    none. A declared call is a pipeline of the command itself, never inside a subshell, a
    substitution or a wrapper's string, that data_blanked reads in full (the call, only
    DATA_TOKEN_PREFIX in front, only 2>&1 and pipes into DATA_FILTERS behind) and whose blanked
    text names none of git, gh and rtk, by guarded, the guard's own test of that (its GUARDED_TEXT,
    handed in so the two can never disagree). Each is replaced by `:`, which runs nothing, so the guard can
    judge the rest of the command exactly as if the call were not there: a push, merge or issue
    command beside it is read by the gates as usual, and an unread wrapper beside it is refused as
    before. Pipelines are cut where the shell cuts them, at ;, &&, ||, & and a line break, so a
    declared call piped into anything but a filter is never one. None too when s cannot be read, or
    names BASH_ENV anywhere, since bash runs the file that names before any script it is given."""
    spans = data_call_spans(s, declared, home, guarded)
    if not spans:
        return None
    out, at = [], 0
    for start, end, _ in spans:
        out.append(s[at:start])
        out.append(" : ")
        at = end
    out.append(s[at:])
    return "".join(out)


def data_call_spans(s, declared, home, guarded):
    """(start, end, first_end) for each declared data call in s, in order, or None when s cannot be
    read or names BASH_ENV: s[start:end] is the call's whole pipeline, and s[start:first_end] its
    first command, the call itself, as commands() gives that command's text. Which pipelines these
    are is data_set_aside's to say, above; this is the one place it is decided, for a caller that
    judges each command of the line itself and so must not take the call out of the text
    (lib/temp-worktree.py, claude-config#3952)."""
    if "BASH_ENV" in s:
        return None
    parts = []
    try:
        commands(s, "", parts=parts)
    except Unreadable:
        return None
    top = [p for p in parts if p["scope"] == (0,)]
    found, k = [], 0
    while k < len(top):
        j = k
        while top[j]["how"] == "|" and j + 1 < len(top):
            j += 1
        start, first_end, end, how = top[k]["start"], top[k]["end"], top[j]["end"], top[j]["how"]
        k = j + 1
        # A pipeline that ends in a pipe has nothing after it to read, so it is no declared call.
        if how == "|":
            continue
        shown = data_blanked(s[start:end], declared, home)
        if shown is None or guarded.search(shown):
            continue
        found.append((start, end, first_end))
    return found


def main(argv):
    mode = argv[1] if len(argv) > 1 else ""
    if mode == "read-lists":
        try:
            first, reading, unit = int(argv[2]), int(argv[3]), argv[4]
        except (IndexError, ValueError):
            return 64
        if unit not in ("bytes", "characters"):
            return 64
        by_number = frozenset(int(at) for at in (argv[6] if len(argv) > 6 else "").split() if at.isdigit())
        text, rc = read_lists(sys.stdin.buffer.read(), first, reading, unit == "bytes", argv[5:6] == ["places"], by_number)
        sys.stdout.write(text)
        return rc
    data = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()
    if mode == "words":
        sys.stdout.write("\x1f".join(command_words(data)))
    elif mode == "gitdir":
        sys.stdout.write(git_dir(command_rest(data)[0]))
    elif mode == "tool":
        # One command's gh, git or rtk reading (program_field), for a command lib/push-scope.sh holds
        # no reading of. Exit 0 with nothing printed for a command that runs none of them, so any
        # other exit is a reader that failed, which the caller must not take for "runs none" (L42).
        sys.stdout.write(program_field(data)[2])
    elif mode == "bare":
        sys.stdout.write(bare(data))
    elif mode == "bare-each":
        # Several commands in one start, each given what the bare mode gives it alone. stdin is
        # the commands, each ended by 0x1e, and the argument after the mode is how many. Printed
        # first, ended by 0x1e, is one word for each command, a space between: b for one that
        # was bared, x for one whose baring raised. The bared commands follow in order, each
        # ended by 0x1e, with the line breaks at its end left off, as a command substitution
        # leaves them off what the bare mode prints. Exit 65, printing nothing, when the
        # commands are not as many as said: one of them holds a 0x1e, and no answer here could
        # be told from the next.
        try:
            said = int(argv[2])
        except (IndexError, ValueError):
            return 64
        texts = data.split("\x1e")
        if texts.pop() != "" or len(texts) != said:
            return 65
        bared = []
        for one in texts:
            try:
                bared.append(bare(one).rstrip("\n"))
            except Exception:
                bared.append(None)
        sys.stdout.write(" ".join("x" if b is None else "b" for b in bared) + "\x1e")
        sys.stdout.write("".join(b + "\x1e" for b in bared if b is not None))
    elif mode == "data-set-aside":
        # stdin is the command; each argument after the mode is one declared "<path>" or "<path>
        # <subcommand>" entry. Exit 1, printing nothing, when no declared call stands in it in its
        # declared shape (claude-config#1574, #1610, #1492). The test that text names git, gh or rtk
        # is the guard's, in DATA_GUARDED_RE; without one that compiles nothing is set aside.
        try:
            guarded = re.compile(os.environ["DATA_GUARDED_RE"])
        except (KeyError, re.error):
            return 1
        rest = data_set_aside(data, argv[2:], os.environ.get("HOME", ""), guarded)
        if rest is None:
            return 1
        sys.stdout.write(rest)
    elif mode == "ways-untried":
        ways_left_untried = []
        every_command(data, argv[2] if len(argv) > 2 else "", ways_left_untried=ways_left_untried)
        sys.stdout.write("untried" if ways_left_untried[0] else "tried")
    elif mode == "read":
        text, rc = read(data)
        sys.stdout.write(text)
        return rc
    elif mode == "read-each":
        # Several commands in one start, each given the reading the read mode gives it alone.
        # stdin is the commands, each ended by 0x1e, and the argument after the mode is how many.
        # Printed first, ended by 0x1e, is one word for each command, a space between: x for a
        # command whose reading raised, or else <exit code>:<pieces>, the code the read mode would
        # exit with and how many 0x1e its reading holds. The readings follow, one after another,
        # as the read mode prints each. The pieces are counted, never the records, because a word
        # of a reading can hold a 0x1e of its own, and the caller cuts at every one. Exit 65,
        # printing nothing, when the commands are not as many as said: one of them holds a 0x1e,
        # and no reading here could be told from the next.
        try:
            said = int(argv[2])
        except (IndexError, ValueError):
            return 64
        texts = data.split("\x1e")
        if texts.pop() != "" or len(texts) != said:
            return 65
        readings = []
        for one in texts:
            try:
                readings.append(read(one))
            except Exception:
                readings.append(None)
        sys.stdout.write(" ".join("x" if r is None else "%d:%d" % (r[1], r[0].count("\x1e")) for r in readings) + "\x1e")
        sys.stdout.write("".join(r[0] for r in readings if r is not None))
    elif mode in ("flatten", "second"):
        # Exit 4, printing nothing, where there is no join to make, so ps_parse_payload goes on to
        # the readers it always had; and for the second reading, where there is none. Exit 5,
        # with the limit alone on standard error, where the second reading was not settled within
        # it (Unsettled): that is neither a reading nor a saying that there is none.
        # Written once, whole, as UTF-8 whatever the locale, as they write.
        try:
            flat = flattened_payload(data) if mode == "flatten" else second_payload(data)
        except Unsettled:
            sys.stderr.write(str(OPENER_LINE_LIMIT))
            return 5
        if flat is None:
            return 4
        # This is the one mode that decodes JSON, and an escape in a payload can make a character
        # no encoding writes. Its bytes are made with "replace" just below, and stdout is told the
        # same, so nothing a later edit prints here by its text can raise on one
        # (test-python-bad-bytes.sh). No other mode's stdout is touched: this runs only here.
        sys.stdout.reconfigure(errors="replace")
        sys.stdout.flush()
        sys.stdout.buffer.write(flat.encode("utf-8", "replace"))
    elif mode == "commands":
        # Exit 3 says only the crude reading was possible; its records are printed all the same.
        data = quoting_off(data)
        try:
            records, rc = commands(data), 0
        except Unreadable:
            records, rc = crude_commands(data), 3
        sys.stdout.write("".join(d + "\x1f" + t + "\x1e" for d, t in records))
        return rc
    elif mode == "heredoc-markers":
        # Each heredoc the text opens, read a line at a time as heredoc_openers reads one, printed as
        # <line number>TAB<marker>, so a scan written in awk reads markers as this file does
        # (claude-config#2080). The marker is everything after the first tab, so one that holds a
        # tab (`$'E\tF'`) is whole. One that holds a line break (`$'E\nF'`) is given no row: no
        # line of a body can be it, a row for it would be cut in two, and with no row such a scan
        # reads the lines after it as code, never as a body with no end (claude-config#3566).
        # Nor is one whose line ends in a backslash before the end of its marker, which
        # heredoc_openers leaves out: the marker is the word the two lines make, and the row was
        # the word on the first with a backslash after it, a line no body holds (#3504).
        for n, line in enumerate(data.split("\n"), 1):
            for op in heredoc_openers(line):
                if "\n" not in op[1]:
                    sys.stdout.write("%d\t%s\n" % (n, op[1]))
    elif mode == "plain":
        # The line with each word cut by quoting written plain (quoting_off), for a hook that asks
        # a command's text for a name before it asks a reading.
        sys.stdout.write(quoting_off(data))
    elif mode == "dollar-word":
        # What a word of one command was typed as, where the cut gives it as argv[2] and the
        # command holds a dollar quote (dollar_words): the last such word, since a flag given
        # twice is read by its last. Nothing where there is none.
        # Behind argv[3] where that is given, a flag: another word can be cut the same.
        both = dollar_words(data)
        front = argv[3] if len(argv) > 3 else None
        places = [i for i, word in enumerate(both[0])
                  if word == argv[2] and (front is None or (i and both[0][i - 1] == front))] if both and len(argv) > 2 else []
        if places:
            sys.stdout.write(both[1][places[-1]])
    elif mode == "split":
        if data.endswith("\n"):
            data = data[:-1]
        assigns, rest = split(data)
        sys.stdout.write("".join(a + "\n" for a in assigns) + "\x1f\n" + rest)
    else:
        sys.stderr.write("usage: shell-words.py read|commands|split|words|gitdir|bare|plain|tool|heredoc-markers < text, ways-untried ['<folder>'] < text, read-lists <first record> <reading> bytes|characters [places ['<lengths>']] < text, read-each|bare-each <how many> < texts each ended by 0x1e, flatten|second < payload, dollar-word '<word>' ['<the word in front of it>'] < one command, or data-set-aside '<path>[ <subcommand>]'... < text\n")
        return 64
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
