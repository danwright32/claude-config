#!/usr/bin/env python3
"""The rule behind slack-drafts-only-gate.sh: no session sends or schedules a Slack message, it only
saves drafts (claude-config#2302).

Reads one PreToolUse payload on stdin and prints its verdict on stdout, first line one of:
  allow          the call goes through
  refuse         the lines after it are the reason, for the wrapper to put on stderr with exit 2
  unreadable     the payload is not a call this can read; the line after it says why, and the
                 wrapper decides from the raw text (fails closed on one naming a send route)

Two routes are judged:
  * A Slack MCP tool (any tool whose name holds "slack") whose own name, its last `__` segment, is a
    send or schedule tool. slack_send_message_draft is a different name and passes, as does every
    tool that reads Slack.
  * A Bash command that makes the request: curl or wget (and friends) aimed at a Slack posting
    endpoint, an inline script holding one, a script fed on stdin holding one, or a script file run
    by the command that holds one. A command that only MENTIONS an endpoint (a grep, an echo, a
    test) runs nothing that posts and passes. A shell script is read as commands, so one that only
    greps passes and one that curls is refused. A file a command names through a variable or a
    substitution whose value is certain (`python3 "$ROOT/tools/post.py"`, with ROOT set from
    BASH_SOURCE) is read as one named by a literal path is (claude-config#2678). A package script
    (`npm run digest`, pnpm, yarn,
    npm test) is followed through the nearest package.json, pre and post scripts included, and
    judged as the command line it runs, with the words after the script's name at its end
    (claude-config#3143). The local modules a JavaScript, TypeScript or Python script
    imports, from a file, inline code (`node -e`, `python3 -c`) or its input, are followed, each
    judged the same way (claude-config#2318); an import written in a JavaScript or TypeScript comment
    is an example, not one (claude-config#2397). The variable name projects keep a webhook in is a name
    and no address, so a JavaScript or TypeScript file that only declares it (an object literal's key
    set to null, undefined or a string that is no address anyone receives at, or a member of an
    interface or a type alias) is not one that posts, and a file that reads it still is
    (lib/data-names.py, claude-config#3050). A file a script is handed as data (shaped like data,
    after the script) is not read for an endpoint unless the script can send a request or run what it
    is handed (claude-config#2362), whether the script runs through its interpreter or by its own
    path with the interpreter its #! names (claude-config#2400), or is code given inline (python3 -c,
    node -e), which is judged as a script is (claude-config#2439). Which word holds inline code, and so
    which word is the script, is read from each program family's own options (OPTIONS), never one
    table for all of them (claude-config#2439). A script counts as able to send a
    request, run code or write a file unless it is seen to be unable to: a Python script imports only
    modules known to be unable to (PY_INERT), uses os only for the names that read (OS_READS,
    claude-config#3085) and uses no builtin that runs code; a JavaScript one
    imports only node builtins known to be unable to (JS_INERT) and names no global that sends or runs
    code and no fs method that writes; a shell script hands its arguments only to programs known to
    be unable to send or run code (SH_INERT), to its own functions, or to scripts seen unable to act
    (claude-config#2434). The one script let through is /nudge, at skills/nudge/nudge.py beside this
    hooks folder, by its real path; a copy anywhere else is refused like any other script that posts.
    And one call is let through unread: one that is the installed no network wrapper,
    no-network-run.sh beside this file by the same real path test, and the command it runs, and
    nothing else, with one `cd <folder> &&` in front at most, since what runs under it cannot reach
    the network while it runs there (lib/no-network-route.py; Dan, 2026-11-18, claude-config#3173).

Limits, stated so nobody reads more into a pass than it measured: a JavaScript import of a package or
through a path alias (`@/lib/x`), a Python module in the standard library or installed (whether
imported or run with `python3 -m`, whose local module is followed as an import is, claude-config#2827),
and an import of another language's files are
not followed, except that a runner from the standard library or installed (runpy, pdb, cProfile,
profile, trace, unittest, pytest) is read by the script, module or tests it runs (lib/program-runs.py,
claude-config#2844); a program run by bare name from the PATH is not read, pytest apart; a file run,
rather than sourced,
through a variable or a substitution whose value the gate cannot work out is not read
(claude-config#2678); a shell script's data reaching a
program through a pipe, code written into the shell script itself (a heredoc, a -c string), and a
shell script's writes are not counted as acting on a data file; a file written in the same command
is followed through the shell's own writes (a redirection, tee, a copy, a download), dd and an
archive that can be read, and is otherwise unreadable once a program names it (claude-config#2772),
so one written by a name the program builds at run time, or by a program the gate counts as never
writing (NON_WRITERS, GIT_READS in lib/program-writes.py), is read as it was on disk; a file tsc,
esbuild or bun build builds is read as the source it is built from (lib/program-runs.py,
claude-config#2844), and one any other compiler writes without naming it as it was on disk; a file a
git checkout, switch, hard reset, merge, pull, rebase, cherry pick, revert, stash, new linked worktree
or clone of a local repository writes is read as git holds it as well as on disk (claude-config#2827,
#2844), a pull's, and a remote branch's a fetch earlier in the command fetched, as that fetch brings
it where it answers within FETCH_TIMEOUT (else as last fetched), and the files a clone of a remote writes are unreadable, as a download's are; a build or git
command inside a script on disk, or in a package script, is not followed; a write to a path in a variable inside a
script on disk is not followed (claude-config#2721); and deliberate obfuscation (an endpoint
assembled from pieces, an import path built at run time) is not the threat this answers.
The threat is a session that means well choosing the quickest way to post.
"""
import ast
import bisect
import faulthandler
import fnmatch
import functools
import gc
import glob
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
import re
import shlex
import signal
import sys
import time
# Here and not where py_marker_read uses it: a module first imported in the middle of a judgement
# reads its own files to load, the judgement cache sees that read as one nobody recorded, and the
# judgement is never kept (lib/judgement-cache.py MODULES; claude-config#3255).
import tokenize
import warnings

# Loading lib/shell-words.py by path must leave no bytecode beside it in the installed lib/ (#2080).
sys.dont_write_bytecode = True
HERE = os.environ.get("GATE_DIR") or os.path.dirname(os.path.abspath(__file__))
ISSUE = "claude-config#2302"

# Refusing a file RUN by a path the gate cannot work out (Judge.unworked_path), OFF until Dan decides
# from the measurement of what it would newly refuse (claude-config#2683; Dan, 2026-11-10: "measure
# first"). A file SOURCED by one is refused whatever this says, since claude-config#2538 measured and
# rewrote what that newly refused (Dan, 2026-11-13: "Do all of it, switch on"). It only ever adds refusals, so the environment may
# switch it on anywhere (SLACK_GATE_UNWORKED_PATHS=refuse, as the measurement and the suite do), and
# nothing switches it off once this is True.
REFUSE_UNWORKED_PATHS = False


def unworked_paths_refused():
    return REFUSE_UNWORKED_PATHS or os.environ.get("SLACK_GATE_UNWORKED_PATHS") == "refuse"

# The endpoints and names that post: Slack's Web API methods that put a message in front of people,
# an incoming webhook's host, and the variable name projects keep a webhook in. That last one is a
# name and no address, so a JavaScript or TypeScript file that only declares it, reading nothing
# kept under it, is not one that posts (lib/data-names.py, claude-config#3050). The group called name
# is how that reading tells it from the addresses. It is written only here, inside the pattern: as a
# string of its own it would make this file one the gate refuses to run, its suites with it.
MARKER = re.compile(r"chat[._](postMessage|scheduleMessage|postEphemeral|meMessage)|hooks\.slack\.com|"
                    r"(?P<name>slack_webhook)", re.I)
# The plain word each alternative of MARKER opens on, lowered: marker_search looks only where one
# stands. An alternative added to MARKER needs its word here, and the held once suite, which spells
# every text MARKER matches out of the pattern, fails on one that opens on none of these.
MARKER_OPENS = ("chat", "hooks", "slack")
# The long s, which MARKER takes for an s and str.lower leaves as it is (marker_search).
LONG_S = chr(0x17F)


def marker_search(text):
    """MARKER.search(text), the same match or the same None, for a text the size of a script: the
    pattern is tried only where one of MARKER_OPENS stands in the text lowered, where MARKER.search
    tries it at every character (no word opens every alternative, so re has nothing to scan for).

    A match opens on characters MARKER takes for the letters of one of those words, and lowering
    turns each such character into its letter, so no match is passed over. Two texts are left to
    MARKER.search: one holding a long s, which MARKER takes for an s and lowering leaves as it is,
    and one that lowering makes longer, where a place in the lowered text is no longer the same
    place in the text (claude-config#4970)."""
    low = text.lower()
    if len(low) != len(text) or LONG_S in low:
        return MARKER.search(text)
    best = None
    for word in MARKER_OPENS:
        # Only a match that starts before the best so far can replace it.
        end = len(low) if best is None else best.start() + len(word) - 1
        at = low.find(word, 0, end)
        while at >= 0:
            hit = MARKER.match(text, at)
            if hit:
                best = hit
                break
            at = low.find(word, at + 1, end)
    return best


SEND_TOOLS = {"slack_send_message", "slack_schedule_message", "slack_post_message", "slack_reply_to_thread"}

SENDERS = {"curl", "wget", "http", "https", "xh", "httpie", "curlie"}
INTERPRETER = re.compile(r"^(python[0-9.]*|pypy[0-9.]*|node|nodejs|ruby|perl|php|deno|bun|tsx|ts-node|osascript)$")
SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
# The shells that run nothing of a script file given -n, which only parses it (claude-config#3155),
# and the option letters that may stand beside -n before the file: none takes a value, and with each
# the file still ran nothing (parses_only). Measured 2026-11-18 on bash 3.2.57, sh and zsh 5.9, with -x,
# -v, -e and -u each beside -n.
SH_PARSE_ONLY = {"bash", "sh", "zsh"}
SH_PARSE_LETTERS = frozenset("nxveu")
LAUNCHERS = {"npx", "bunx", "pnpx"}
# Options whose value is the next word, so it is never taken for the script.
VALUED = {"-m", "-W", "-X", "-r", "--require", "-I", "-i", "--import", "--loader", "-C", "--config", "-o"}
# Each program family's options (claude-config#2439), by the family of its name (family()): the words
# that hold code to run, the letters that end a short cluster holding it (perl -ne, python -Bc, bash
# -lc), and the options whose value is the next word. Inline code is in the command's own text, which
# is judged first, so finding it decides that the program runs no script file, and the word after it
# is the code whose imports are followed (claude-config#2318).
#
# One table for every program misread each one by another's options: -E holds code for perl, so
# python3 -E, ruby -E (an encoding) and bash -e (errexit) ran a script the gate never read, as did php
# -c (an ini file); and -I takes a value for ruby, so python3 -I swallowed -c and the file the code
# reads was taken for the script and refused. A code option a family lacks is the dangerous mistake
# (its script goes unread), so each family lists only its own. A valued option it lacks is not: the
# value is then taken for the script, and every word naming a file is read anyway (every_file), so
# every family but Python, whose options are fixed and few, keeps the shared VALUED, less -i where
# that family's -i takes no value (below). Python's table is
# relied on as complete by empty_slot (claude-config#2786): a script word it places that names no file
# lets the data files after it go unread as code, so a valued Python option missing here would let
# the file after its value run unread. Any other family's table is not relied on that way.
# -i takes no separate value in the shell, node, perl, ruby or php (claude-config#2893, #2978): bash -i
# is interactive, node -i opens the REPL, perl and ruby take an in place edit's suffix glued (-i.bak)
# or none, and php -i prints its configuration. Read as taking one, `perl -i -pe s/a/b/ post.sh` took
# -pe for its value and s/a/b/ for the script, `node -i -e CODE` took -e, and `php -i -r CODE` took
# -r, so the code was never read as code. deno and osascript keep the shared VALUED whole: what their
# -i takes is not measured, and a value read where there is none only has the next word read as a file.
OPTIONS = {
    "shell": ({"-c"}, "c", VALUED - {"-i"}),
    "py": ({"-c"}, "c", {"-W", "-X", "--check-hash-based-pycs"}),
    "js": ({"-e", "--eval", "-p", "--print"}, "ep", VALUED - {"-i"}),
    "deno": ({"eval"}, "", VALUED),
    "ruby": ({"-e"}, "e", VALUED - {"-i"}),
    "perl": ({"-e", "-E"}, "eE", VALUED - {"-i"}),
    "php": ({"-r", "-B", "-R", "-E"}, "", VALUED - {"-i"}),
    "osascript": ({"-e"}, "", VALUED),
}
# The options known to load nothing, by family, for the words after code given inline (every_file,
# claude-config#2691). node, perl and the rest go on reading their own options after the code, and
# which of those options load a file is not a list the gate can keep complete: three rounds of review
# of #2886 each found a loader it missed (--require=, --loader=, --experimental-loader), and each one
# missed was a pass. So there the value of ANY option, separate or glued with =, is read as code, and
# only an option matched here leaves the word after it as the code's argument. Each is measured to load
# nothing (node 22, 2026-11-13: a file after each landed in process.argv unrun; -- ends node's options;
# --input-type takes only module or commonjs) or is perl's own reading switches, which take no separate
# value (perl_acts reads the rest). A family not listed has none. Python and the shell are not read
# this way at all: Python stops at -c, and a shell given -c takes every word after the code as $0, $1
# and on (bash, sh, zsh, dash and ksh measured 2026-11-13), so every word there is the code's argument.
# Any other family (deno, php, osascript, whose option parsing after the code is not measured) is read
# as one that goes on reading options, which refuses more rather than less.
LOADS_NOTHING = {
    "js": re.compile(r"--|--no-warnings|--no-deprecation|--trace-warnings|--enable-source-maps|--input-type|"
                     r"--max-old-space-size|--stack-size"),
    "perl": re.compile(r"--|-[nlpaw0-9]+"),
}
# perl -e code is judged by a safe list (perl_unsafe, claude-config#2691, #2886). Twelve rounds of
# review of #2886 each found another spelling that sets @ARGV, the names perl's <> opens with the two
# argument open (where a name ending in | runs a command), or another way to run code, while the
# reading listed what acts: `@{ARGV}`, `${ARGV[0]}`, `*ARGV = [...]`, `@ ARGV`, `@$x`, `$ $x[0]`,
# `$x->[0]`, `$x->@*`, and more. So the reading is turned around: the code is taken to only read,
# match and print when every token in it is one this list knows, and anything else, named in the
# refusal, is taken to act. Known: the words in PERL_SAFE_WORDS; a variable named directly (`$x`,
# `@F`, `%h`, `$F[1]`, `$h{$k}`, `$#F`, and the punctuation variables in PERL_PUNCT_VARS), but never
# one named ARGV except the scalar `$ARGV` read as the current file's name, never %SIG, whose
# handlers are subs named by strings, and never one reached through a block, another variable, an
# arrow or a second subscript, which is how a name is computed at run time; sort, but never `sort
# $name LIST`, which calls the sub $name holds (#2912); numbers; strings, with any interpolation in
# them read the same way; m//, s/// without the e flag, tr/// and split's patterns, with no code block
# in them; and operators.
PERL_SAFE_WORDS = frozenset("""
print say printf sprintf chomp chop chr ord lc uc lcfirst ucfirst length substr index rindex join split
reverse sort keys values each defined exists delete scalar undef abs int sqrt hex oct rand time localtime
gmtime push pop shift unshift splice grep map quotemeta pos my our local
if unless else elsif while until for foreach and or not xor lt gt le ge eq ne cmp
next last redo exit die warn BEGIN END close eof STDIN STDOUT STDERR
""".split())
# The punctuation variables code may name: $. $, $/ $\ $; $& $" $! $@ $|, all read or set harmlessly.
PERL_PUNCT_VARS = set(".,/\\;&\"!@|")
PERL_NAME = re.compile(r"[A-Za-z_]\w*|\d+")
PERL_NUMBER = re.compile(r"0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?")
PERL_OPS = sorted("""<=> **= ||= &&= //= ... <<= >>= ** =~ !~ == != <= >= && || // .. ++ -- += -= *= /= .= %=
|= ^= << >> => + - * / % . = < > ! ~ ? : , ; | ^ \\""".split(), key=len, reverse=True)
PERL_INDEX = re.compile(r"\s*(?:-?\d+|\$[A-Za-z_]\w*)(?:\s*(?:,|\.\.)\s*(?:-?\d+|\$[A-Za-z_]\w*))*\s*")
PERL_CODE_BLOCK = re.compile(r"\(\?\??\{|\(\*\{")
PERL_QUOTES = {"q", "qq", "qw", "m", "s", "tr", "y", "qr"}
PERL_PAIRS = {"(": ")", "[": "]", "{": "}", "<": ">"}


def perl_delimited(code, i):
    """(the body between the delimiter at code[i] and its close, the index after the close), or None
    where it never closes. A bracket delimiter nests; a backslash escapes the next character."""
    open_, close = code[i], PERL_PAIRS.get(code[i], code[i])
    depth, j = 1, i + 1
    while j < len(code):
        c = code[j]
        if c == "\\":
            j += 2
            continue
        if c == close and open_ != close:
            depth -= 1
        elif c == open_ and open_ != close:
            depth += 1
        elif c == close:
            depth = 0
        if depth == 0:
            return code[i + 1:j], j + 1
        j += 1
    return None


def perl_code_block(pattern):
    """The code block in a perl pattern (`(?{`, `(??{`, `(*{`), as text, or None."""
    m = PERL_CODE_BLOCK.search(pattern)
    return m.group(0) if m else None


def perl_interpolated(text, regex=False):
    """What in text, a string perl interpolates (or a pattern, where regex), is off the safe list, or
    None. A variable in it is read as in code, with a subscript only of plain indexes."""
    block = perl_code_block(text) if regex else None
    if block:
        return block
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if c not in "$@" or i + 1 >= n:
            i += 1
            continue
        nxt = text[i + 1]
        if nxt in "{$" and not (c == "$" and nxt == "$" and (i + 2 >= n or not re.match(r"[\w{$]", text[i + 2]))):
            return c + nxt
        if c == "$" and nxt.isspace():
            return "$ "
        m = PERL_NAME.match(text, i + 1)
        if not m:
            i += 2 if nxt == "$" else 1
            continue
        name, j = m.group(0), m.end()
        if text.startswith("::", j) or re.match(r"'\w", text[j:j + 2]):
            return c + name + text[j:j + 2]
        if name.startswith("ARGV") and not (c == "$" and name == "ARGV" and text[j:j + 1] not in ("[", "{")):
            return c + name
        while j < n and text[j] in "[{" and not (regex and text[j] == "{" and re.match(r"\{\d", text[j:])):
            body = perl_delimited(text, j)
            if body is None or not (PERL_INDEX.fullmatch(body[0]) or (text[j] == "{" and re.fullmatch(r"\s*\w+\s*", body[0]))):
                return c + name + text[j]  # a pattern's [abc] after a variable too: perl may read it as one
            if any(v.startswith("$ARGV") for v in re.findall(r"\$\w+", body[0])):
                return "$ARGV"
            j = body[1]
            if j < n and text[j] in "[{":
                return c + name + "..." + text[j]
        if text.startswith("->", j):
            return "->"
        i = j
    return None


def perl_unsafe(code):
    """The first token of perl code that is not on the safe list, as text, or None when every token
    is (see the comment above PERL_SAFE_WORDS). Code the reading trips over is taken to act."""
    try:
        return _perl_unsafe(code)
    except (IndexError, AttributeError, TypeError):
        return "code this reading could not follow"


def _perl_unsafe(code):
    i, n = 0, len(code)
    term = True  # whether a term (an operand) is expected next, rather than an operator
    stack = []  # the open brackets: "sub" for a subscript, else the bracket
    last = []  # the significant tokens so far, for the words that depend on the ones before them
    closed = None  # what the last token closed: "sub", ")" or None

    def peek(k):
        while k < n and code[k] in " \t\r\n":
            k += 1
        return k

    while i < n:
        c = code[i]
        if c.isspace():
            i += 1
            continue
        if c == "#":
            j = code.find("\n", i)
            i = n if j < 0 else j
            continue
        was_closed, closed = closed, None
        if c in "$@%" and (c != "%" or term):
            j = i + 1
            if c == "$" and code[j:j + 1] == "#":
                m = PERL_NAME.match(code, j + 1)
                if not m or m.group(0).startswith("ARGV"):
                    return "$#" + code[j + 1:j + 2]
                i, term = m.end(), False
                last.append("$#" + m.group(0))
                continue
            nxt = code[j:j + 1]
            if nxt in ("{", "$") and not (c == "$" and nxt == "$" and not re.match(r"[\w{$\s]", code[j + 1:j + 2] or ";")):
                return c + nxt
            m = PERL_NAME.match(code, j)
            if m:
                name, j = m.group(0), m.end()
                if code.startswith("::", j) or re.match(r"'\w", code[j:j + 2]):
                    return c + name + code[j:j + 2]
                if name.startswith("ARGV") and not (c == "$" and name == "ARGV" and code[peek(j):peek(j) + 1] not in ("[", "{")):
                    return c + name
                if name == "SIG":
                    return c + name  # a handler named by a string, a sub called by name (#2912)
            elif c == "$" and nxt == "$":
                name, j = "$", j + 1
            elif c == "$" and nxt and nxt in PERL_PUNCT_VARS:
                name, j = nxt, j + 1
            elif c in "@%" and nxt in ("-", "+"):
                name, j = nxt, j + 1
            else:
                return c + (nxt if nxt and not nxt.isspace() else " ")
            k = peek(j)
            if code[k:k + 1] in ("[", "{") and name != "$":
                stack.append("sub")
                term, i = True, k + 1
            else:
                term, i = False, j
            last.append(c + name)
            continue
        if c == "&":
            if code.startswith("&&=", i) or code.startswith("&&", i) and not term or code.startswith("&=", i) and not term:
                op = "&&=" if code.startswith("&&=", i) else code[i:i + 2]
                term, i = True, i + len(op)
                last.append(op)
                continue
            return "&" + code[i + 1:i + 2]
        if c == "*" and term:
            return "*" + code[i + 1:i + 2]
        if c == "-" and code.startswith("->", i):
            return "->"
        if c == "`":
            return "`"
        if c == "/" and term:
            body = perl_delimited(code, i)
            if body is None:
                return "/"
            hit = perl_interpolated(body[0], regex=True)
            if hit:
                return hit
            i = body[1]
            while i < n and code[i].isalpha():
                i += 1
            term = False
            last.append("//")
            continue
        if c == "<" and term:
            m = re.match(r"<<>>|<(?:STDIN|ARGV)?>", code[i:])
            if not m:
                return code[i:i + 3]
            i += m.end()
            term = False
            last.append(m.group(0))
            continue
        if c in "\"'":
            body = perl_delimited(code, i)
            if body is None:
                return c
            if c == '"':
                hit = perl_interpolated(body[0])
                if hit:
                    return hit
            i, term = body[1], False
            last.append(c)
            continue
        if c.isdigit():
            m = PERL_NUMBER.match(code, i)
            i, term = m.end(), False
            last.append(m.group(0))
            continue
        if c.isalpha() or c == "_":
            m = re.compile(r"[A-Za-z_]\w*").match(code, i)
            word, j = m.group(0), m.end()
            if code.startswith("::", j) or re.match(r"'\w", code[j:j + 2]):
                return word + code[j:j + 2]
            k = peek(j)
            if code.startswith("=>", k) or (stack and stack[-1] == "sub" and code[k:k + 1] == "}"):
                i, term = j, False
                last.append(word)
                continue
            if word == "x" and not term:
                i, term = j + (1 if code[j:j + 1] == "=" else 0), True
                last.append("x")
                continue
            if word in PERL_QUOTES and (code[j:j + 1] and not re.match(r"[\w\s,;)\]}>=]", code[j]) or
                                        code[k:k + 1] in ("{", "(", "[", "<", "/") and k > j):
                d = j if not code[j].isspace() else k
                first = perl_delimited(code, d)
                if first is None:
                    return word + code[d]
                parts, end = [first[0]], first[1]
                if word in ("s", "tr", "y"):
                    if code[d] in PERL_PAIRS:
                        e = peek(end)
                        second = perl_delimited(code, e) if e < n else None
                    else:
                        second = perl_delimited(code, end - 1)
                    if second is None:
                        return word + code[d]
                    parts.append(second[0])
                    end = second[1]
                m2 = re.compile(r"[a-z]*").match(code, end)
                flags, end = m2.group(0), m2.end()
                if word == "s" and "e" in flags:
                    return "s///" + flags
                hit = None
                if word in ("m", "qr", "s"):
                    hit = perl_interpolated(parts[0], regex=True) if code[d] != "'" else perl_code_block(parts[0])
                if not hit and word == "s" and code[d] != "'":
                    hit = perl_interpolated(parts[1])
                if not hit and word == "qq":
                    hit = perl_interpolated(parts[0])
                if hit:
                    return hit
                i, term = end, False
                last.append(word)
                continue
            if word == "ARGV" and (last[-1:] in (["close"], ["eof"]) or last[-2:] in (["close", "("], ["eof", "("])):
                i, term = j, False
                last.append(word)
                continue
            if word not in PERL_SAFE_WORDS:
                return word
            if word == "sort":
                # `sort $name LIST` calls the sub $name names, a string chosen at run time (#2912):
                # a scalar straight after sort with a term, not an operator or comma, after it.
                k = peek(j)
                if code[k:k + 1] == "(":
                    k = peek(k + 1)  # sort($name LIST) is the same call
                v = PERL_NAME.match(code, k + 1) if code[k:k + 1] == "$" else None
                if v and re.match(r"\s*[$@%(\w'\"]", code[v.end():]) and \
                        not re.match(r"\s*(?:x|lt|gt|le|ge|eq|ne|cmp|and|or|xor)\b", code[v.end():]):
                    return f"sort ${v.group(0)}"
            i, term = j, True
            last.append(word)
            continue
        if c in "([{":
            if c == "(":
                stack.append("(")
            elif not term and was_closed == ")" and c == "[":
                stack.append("sub")
            elif not term and was_closed == "sub":
                return "][" if c == "[" else "]{"
            elif c == "[" and not term:
                return "["
            else:
                stack.append(c)
            i, term = i + 1, True
            last.append(c)
            continue
        if c in ")]}":
            top = stack.pop() if stack else None
            if top is None or (top != "sub" and PERL_PAIRS.get(top) != c):
                return c
            i += 1
            closed = "sub" if top == "sub" or c == "]" else ")" if c == ")" else None
            term = c == "}" and top != "sub"
            last.append(c)
            continue
        op = next((o for o in PERL_OPS if code.startswith(o, i)), None)
        if op is None:
            return c
        i += len(op)
        if op in ("++", "--"):
            continue  # postfix after a term, prefix before one: what is expected next is unchanged
        term = True
        last.append(op)
    return None


PERL_SWITCH = re.compile(r"-[nlpaw0-9eE]+|-F\S*|--")
PERL_CODE = re.compile(r"-[nlpaw0-9]*[eE]")


def perl_acts(words):
    """How perl -e code can act on the files it is handed, as acts() phrases it, or None where it is
    seen unable to (claude-config#2691). words are the command's words after perl. Every word after
    a switch ending in e or E is code, the second -e of `perl -e '...' -e '...'` as much as the first;
    any other switch beyond those that only read lines (a module by -M or -m, an in place edit by -i,
    -x, -d) counts as acting, as does an argument perl's <> would open as a command or for writing.
    The code, and a -F pattern, which perl compiles into the program as split's, act unless every
    token in them is on the safe list (perl_unsafe). A write counts even where acts() is asked only
    whether the code can run what it is handed (runs_only): the reading does not tell the two apart,
    so it refuses more rather than less."""
    codes, is_code = [], False
    for w in words:
        if is_code:
            codes.append(w)
        elif w.startswith("-F"):
            # A pattern in //, '' or "" is used as written; any other is put in single quotes.
            pattern = w[2:]
            hit = perl_unsafe(pattern) if pattern[:1] in ("/", "'", '"') else perl_code_block(pattern)
            if hit:
                return f"is run with the -F pattern {pattern!r}, which uses {hit!r}, off the list of perl read as only reading"
        elif w.startswith("-") and not PERL_SWITCH.fullmatch(w):
            return f"is run with perl's {w} switch, which can load a module or write a file"
        elif re.search(r"^\s*[|<>+&]|\|\s*$", w):
            return f"is handed {w!r}, which perl's <> opens as a command or for writing"
        is_code = not is_code and bool(PERL_CODE.fullmatch(w))
    for code in codes:
        hit = perl_unsafe(code)
        if hit:
            return (f"uses {hit!r}, which is not on the list of perl the gate reads as only reading, matching "
                    "and printing, so it may run a command, load code or write a file")
    return None


SHELL_EXT = (".sh", ".bash", ".zsh", ".command")
SHELL_BANG = re.compile(r"^#!\s*\S*?(?:/env\s+(?:-\S+\s+)*)?/?(?:\S*/)?(ba|z|da|k)?sh\b")
MAX_FILE = 2 * 1024 * 1024
# How long the gate judges one call before it stops and refuses, saying it ran out of time
# (claude-config#2432). Inside the 15 second timeout settings.hooks.json gives it: Claude Code kills a
# gate at its timeout and, with onFailure block, refuses the call with no reason of the gate's own,
# which read the same as a send. On 2026-11-07 the TO FILE THESE clear line was refused that way on
# every try on the work MacBook, while the gate read the session transcript as a script. The 4
# seconds left are for python3 to start and for the one file being read when the budget passes
# (MAX_FILE read as commands took 2.8 seconds under a profiler at a load average of 222,
# 2026-11-09); test-slack-drafts-only-gate.sh holds the budget to the registered timeout.
BUDGET_SECONDS = 11
# How long the reader runs at all before a watchdog ends it (claude-config#2571). The budget stops
# the walk by raising in it, which cannot happen while the reader is held inside one long call into
# C (measured on 2026-11-10 with Python 3.14: a sum over a long range is such a call, and a
# regular expression that backtracks is not), so a watchdog that needs nothing from the reader
# ends it a little later: still inside the 15 second timeout, with 2 seconds left for the wrapper
# to refuse the call as one it could not judge. test-slack-drafts-only-gate.sh holds it to that.
HARD_STOP_SECONDS = BUDGET_SECONDS + 2
PACKAGERS = {"npm", "pnpm", "yarn"}
NPM_RUN = {"run", "run-script", "rum", "urn"}
NPM_LIFECYCLE = {"test": "test", "t": "test", "tst": "test", "start": "start", "stop": "stop", "restart": "restart"}
PKG_DIR_OPTS = {"--prefix", "-C", "--dir", "--cwd"}
PKG_EXEC = {"exec", "x", "dlx"}
MAX_DEPTH = 3
# A JavaScript or TypeScript script's relative imports are followed (claude-config#2318): repo-digest's
# `npm run digest` runs src/digest.ts, which names no endpoint and imports src/slack.ts, which does.
JS_EXT = (".ts", ".tsx", ".mts", ".cts", ".js", ".jsx", ".mjs", ".cjs")
JS_RUNTIME = re.compile(r"^(node|nodejs|deno|bun|tsx|ts-node)$")
JS_BANG = re.compile(r"^#!.*\b(node|nodejs|deno|bun|tsx|ts-node)\b")
# The .js a TypeScript ESM file writes for its own sibling, which is a .ts on disk.
JS_TO_TS = {".js": (".ts", ".tsx"), ".mjs": (".mts",), ".cjs": (".cts",), ".jsx": (".tsx",)}
# Every way a module names another: import ... from 'x', export ... from 'x', import 'x', import('x'),
# require('x'), and process.getBuiltinModule('x'), which loads a builtin by its name with no require or
# import (claude-config#2476). Read from the code with its comments blanked (js_code): an import written
# in a comment is an example, and following it refused every suite importing a harness that shows one
# (#2397). And the test runners' own loaders (claude-config#3020): vi.importActual, jest.requireActual,
# vi.importMock, jest.requireMock, jest.createMockFromModule and jest.genMockFromModule each load the
# module they name, the original or the original read to build a mock of its shape, so a test file
# reaching a module that posts only through one of them passed unread. A TypeScript type argument may
# stand between the name and its call (`vi.importActual<typeof import("./x")>("./x")`).
JS_RUNNER_LOADS = (r"\b(?:importActual|requireActual|importMock|requireMock|createMockFromModule|genMockFromModule)"
                   r"(?:\s*<[^()'\"`]*(?:\([^()'\"`]*\)[^()'\"`]*)*>)?\s*\(")
IMPORT_SPEC = re.compile(r"""(?:\bfrom|\bimport\s*\(?|\brequire\s*\(|\bgetBuiltinModule\s*\(|"""
                         + JS_RUNNER_LOADS + r""")\s*(['"`])([^'"`\n]+)\1""")
# A type only import statement, up to its from: `import type { A, B as C }`, `import type A`,
# `import type * as ns` (claude-config#2526). The whole statement is erased before anything runs, so
# the module it names is never loaded. Measured 2026-11-10 (bun 1.3.11, node 22.22.2, deno, with and
# without verbatimModuleSyntax): a module that prints when loaded printed under none of them, and a
# missing one stopped none of them. Nothing wider is matched, each because it loads the module or is
# not seen unable to: `import { type A }` (node blanks the names and still loads the module,
# measured the same day), `import type from` and `import type, { A }` (a value named type),
# `import type A = require()`, `export type { A } from`.
_JS_NAME = r"[A-Za-z_$][\w$]*"
TYPE_ONLY_IMPORT = re.compile(r"(?<![\w$.])import\s+type\s+(?:\{[\w$\s,]*\}|(?!from\b)" + _JS_NAME +
                              r"|\*\s*as\s+" + _JS_NAME + r")\s*\Z")
# The declaration file such a statement may name without it being there.
DECLARATION_EXT = ".d.ts"
# What can stand before a / that opens a regex literal rather than divides: punctuation, or a keyword.
JS_REGEX_AFTER = set("(,=:[!&|?{};+-*%<>~^")
JS_REGEX_WORDS = {"return", "typeof", "case", "do", "else", "in", "instanceof", "new", "delete", "void",
                  "throw", "yield", "await", "of"}


RE_PATTERN_CALLS = frozenset({"compile", "search", "match", "fullmatch", "findall", "finditer", "sub", "subn",
                              "split"})


# One Python text is read once in a run (claude-config#3255). The suite of this gate runs the gate's
# own source as a program some sixty times, and each run read those 457,000 characters afresh: in
# one judgement of `bash payload/hooks/test-slack-drafts-only-gate.sh` the source was parsed 46
# times, walked whole 48 times (2.8 million nodes) and cut into tokens 12 times, 20 of the 26
# seconds a profiler gave that judgement (measured 2026-11-20), and the installed gate ran out of
# its 11 seconds on the command that starts its own suite. Every reading below depends on the text
# alone, so it is worked out the first time it is asked for and handed back after that. Nothing
# is skipped or shortened: the first reading is the whole one, and every later asker is given what
# it found. A tree and its nodes are shared, so no caller may change one.
# ONCE False holds nothing: every reading here is made afresh, as all of them were before #3255.
# Nothing sets it but the suite, in a copy of this file, where its counts and its cost limit are
# each seen to fail (L1). It only makes the gate slower: no verdict reads it.
ONCE = True
# How many characters of Python text have their readings held at once, the oldest dropped first: a
# tree is some twenty times its text, and one judgement of the gate's suite reads 27 texts, 600,000
# characters in all.
PY_HELD = 4 * 1024 * 1024
_PY_READ = {}  # {a Python text: {the name of a reading: what it found}}, oldest first
_PY_SIZE = [0]  # the characters of the texts in _PY_READ


def py_read(text, name, work):
    """work(), the reading of Python text called name, worked out once while the text is held."""
    if not ONCE:
        return work()
    held = _PY_READ.get(text)
    if held is None:
        while _PY_READ and _PY_SIZE[0] + len(text) > PY_HELD:
            oldest = next(iter(_PY_READ))
            _PY_SIZE[0] -= len(oldest)
            del _PY_READ[oldest]
        held = _PY_READ[text] = {}
        _PY_SIZE[0] += len(text)
    if name not in held:
        held[name] = work()
    return held[name]


def py_parse(text):
    """ast.parse(text) with Python's warnings about the text silenced: the one place the readings
    below parse Python, under a name of its own so a suite can count the parses (PHASES)."""
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        return ast.parse(text)


def py_tree(text):
    """The syntax tree of Python text, raising as ast.parse does for text this python3 cannot
    parse (SyntaxError, ValueError): the same error each time it is asked for."""
    def parsed():
        try:
            return py_parse(text), None
        except (SyntaxError, ValueError) as e:
            return None, e
    tree, error = py_read(text, "tree", parsed)
    if error is not None:
        raise error
    return tree


def py_nodes(text):
    """Every node of Python text's tree, in the order ast.walk gives them, raising as py_tree does."""
    tree = py_tree(text)
    return py_read(text, "nodes", lambda: tuple(ast.walk(tree)))


def py_import_names(node):
    """(level, module, names) for each module the import statement that is node names, as
    Judge.py_imports gives them; nothing for any other node."""
    if isinstance(node, ast.Import):
        return [(0, a.name, ()) for a in node.names]
    if isinstance(node, ast.ImportFrom):
        return [(node.level, node.module or "", tuple(a.name for a in node.names))]
    return []


def py_import_line(text, at):
    """What the line of Python text that starts at offset at imports, as py_import_names gives it,
    or None where Python cannot read that line (claude-config#3278). For text this python3 cannot
    parse as a whole, where each import statement is found by its first line (PY_IMPORT_LINE).

    The line is read as Python reads one: its own tokenizer gives the logical line (so a list in
    brackets over several lines, one carried on by a backslash and a comment after it are each
    read to the statement's real end), a semicolon outside brackets ends a statement, and each
    statement of the line that starts with import or from is parsed by itself. Cutting the list at
    its commas instead named `sys;` as a module of `import time,sys; ...`, and refused a one line
    timing helper on 2026-11-18. Every import statement of the line is read, not only the first:
    one that follows a semicolon runs too.

    None, and the caller reads the line as it did before, in each of these cases, which are every
    return None below:
      - the tokenizer cannot read the line to its end: a string that never closes (an error token
        on a python3 before 3.12), or anything it raises on (a bracket that never closes, a string
        that never closes on a later python3: TokenError, SyntaxError, ValueError);
      - a line it read is ended by a bare return (a \\r with no \\n after it), which the tokenizer
        numbers as a line of its own, so the places it gives are not places in this text;
      - a statement that starts with import or from is not one Python can parse, or parses to
        anything but one import statement;
      - the line's first statement starts with neither import nor from;
      - a statement of the line is empty (a semicolon with nothing before it);
      - any other statement of the line holds the word import (a compound statement after a
        semicolon, which the line's statements cannot be told apart in)."""
    lines, read = [], [at]

    def readline():
        # One line of the text at a time, from where it stands: a copy of the rest of the text for
        # each import line would cost the square of a long file's length.
        end = text.find("\n", read[0]) + 1 or len(text)
        lines.append(text[read[0]:end])
        read[0] = end
        return lines[-1]

    def offset(pos):
        return sum(len(line) for line in lines[:pos[0] - 1]) + pos[1]
    statements, cur, depth = [], [], 0
    try:
        for tok in tokenize.generate_tokens(readline):
            if tok.type in (tokenize.NEWLINE, tokenize.ENDMARKER):
                break
            if tok.type in (tokenize.NL, tokenize.COMMENT):
                continue
            if tok.type == tokenize.ERRORTOKEN and tok.string[:1] in ('"', "'"):
                return None  # a string that never closes, as a python3 before 3.12 reports one
            if tok.type == tokenize.OP and tok.string in ("(", "[", "{"):
                depth += 1
            elif tok.type == tokenize.OP and tok.string in (")", "]", "}"):
                depth -= 1
            elif tok.type == tokenize.OP and tok.string == ";" and depth == 0:
                statements.append(cur)
                cur = []
                continue
            cur.append(tok)
    except (tokenize.TokenError, SyntaxError, ValueError):
        return None
    if re.search(r"\r(?!\n)", "".join(lines)):
        return None  # a line ended by a bare return, which the tokenizer numbers as a line of its own
    if cur:
        statements.append(cur)
    out = []
    for k, toks in enumerate(statements):
        if toks and toks[0].type == tokenize.NAME and toks[0].string in ("import", "from"):
            try:
                body = py_parse("".join(lines)[offset(toks[0].start):offset(toks[-1].end)]).body
            except (SyntaxError, ValueError):
                return None
            if len(body) != 1 or not isinstance(body[0], (ast.Import, ast.ImportFrom)):
                return None
            out += py_import_names(body[0])
        elif not toks or k == 0 or any(t.type == tokenize.NAME and t.string == "import" for t in toks):
            return None
    return out


def py_marker(text, docs_read=False, held=None):
    """MARKER's first hit in Python text outside the pattern of a regular expression, or None
    (claude-config#2844). A re.compile whose pattern spells out an endpoint looks for it, as
    this gate's own rules do; it posts nothing, and naming it refused the script as one that posts
    (found by the #2847 builder on 2026-11-12, Dan chose to stop it). Only the pattern, the first
    argument (or pattern=) of re.<one of RE_PATTERN_CALLS>, written as a string literal, is left out:
    the replacement re.sub writes, a string built elsewhere and every other string are read as
    before. Text Python cannot parse is read whole, as before.

    Nor are comments, or a string that is a statement of its own, a docstring included: Python
    drops a comment and discards such a string, so naming an endpoint in either sends nothing
    (claude-config#2913: the gate's own docstrings were reworded around this). A docstring is still
    read where the text names __doc__ or getdoc, which hand it back to the code, and wherever
    docs_read says so: a module another file imports, which can read its docstrings back.

    held, a list, asks for names held only as data to be told apart too (claude-config#2913): see
    lib/data-names.py, whose marks() is the reading every caller but this one's own uses."""
    asked = (bool(docs_read), held is not None)
    sent, extra = py_read(text, ("marks",) + asked, lambda: py_marker_read(text, *asked))
    if extra:
        held.append(extra[0])
    return sent


def py_marker_read(text, docs_read, want_held):
    """py_marker's reading of one text: (what it returns, a tuple of the one thing it puts in held,
    empty where it puts nothing there)."""
    hit = marker_search(text)
    if not hit:
        return None, ()
    try:
        tree = py_tree(text)
    except (SyntaxError, ValueError):
        return hit, ()
    # Lines as ast numbers them: ended by \r\n, \r or \n only (str.splitlines also ends one at a form
    # feed, \x1c to \x1e, \x85 and U+2028/2029, which would shift every line after it).
    starts = [0] + [m.end() for m in re.finditer(r"\r\n|\r|\n", text)]

    def offset(line, col):  # ast's column is a UTF-8 byte offset into its line
        a = starts[line - 1]
        raw = text[a:starts[line] if line < len(starts) else len(text)].encode("utf-8", "surrogatepass")
        return a + len(raw[:col].decode("utf-8", "surrogatepass"))  # a lone surrogate keeps its place
    spans = []
    docs_read = docs_read or "__doc__" in text or "getdoc" in text
    for node in py_nodes(text):
        body = getattr(node, "body", None)
        if isinstance(body, list):
            for k, st in enumerate(body):
                if isinstance(st, ast.Expr) and isinstance(st.value, ast.Constant) and \
                        isinstance(st.value.value, (str, bytes)) and st.end_lineno and \
                        not (k == 0 and docs_read and isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef,
                                                                       ast.AsyncFunctionDef))):
                    spans.append((offset(st.lineno, st.col_offset), offset(st.end_lineno, st.end_col_offset)))
        if not (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                and isinstance(node.func.value, ast.Name) and node.func.value.id == "re"
                and node.func.attr in RE_PATTERN_CALLS):
            continue
        pat = node.args[0] if node.args else next((k.value for k in node.keywords if k.arg == "pattern"), None)
        if isinstance(pat, ast.Constant) and isinstance(pat.value, (str, bytes)) and pat.end_lineno:
            spans.append((offset(pat.lineno, pat.col_offset), offset(pat.end_lineno, pat.end_col_offset)))
    if "#" in text:
        try:
            # newline=None numbers lines on \r\n, \r and \n, as ast does; a token's column counts characters.
            for tok in tokenize.generate_tokens(io.StringIO(text, newline=None).readline):
                if tok.type == tokenize.COMMENT:
                    a = starts[tok.start[0] - 1] + tok.start[1]
                    spans.append((a, a + len(tok.string)))
        except (tokenize.TokenError, SyntaxError):
            pass  # comments left as they are: read as before
    # Where held is a list, a string held only as data (a list's element, a comparison's operand) is
    # left out too, and the first name found only in one is put in held (lib/data-names.py, #2913).
    data = _data_names.py_held_spans(tree, lambda n: (offset(n.lineno, n.col_offset),
                                                      offset(n.end_lineno, n.end_col_offset))) if want_held else []
    if not spans and not data:
        return hit, ()

    def blanked(cut):
        out, last = [], 0
        for a, b in sorted(cut):
            if a < last:
                continue
            out += [text[last:a], " " * (b - a)]
            last = b
        return marker_search("".join(out) + text[last:])
    sent = blanked(spans + data)
    return sent, ((blanked(spans),) if sent is None and data else ())


def js_code(text):
    """js_scan's code alone: the text with its comments blanked."""
    return js_scan(text)[0]


def js_scan(text):
    """(code, quoted): a JavaScript or TypeScript file's text with each // and /* */ comment blanked
    to spaces, its newlines kept, so an import shown in a comment is not read as one
    (claude-config#2397, first settled in #2368: a script is read by the code it runs,
    never a comment); and, for each index of the text, whether it lies inside a string literal or a
    template literal's text (its quotes included, the code inside each ${...} not), so an import
    written inside a string can be told from one written as code (claude-config#2484): 1 there, and 2
    inside a regex literal (claude-config#2844), which js_acts leaves out when it looks for what runs.

    Strings, template literals (with the code inside each ${...}) and regex literals are stepped
    over, so a // or /* inside one (a URL, a pattern) opens nothing. Every misreading is bounded on
    the side of reading more: a quote left open ends at its line, and a block comment that never
    closes is left as code, since node refuses that file and a /* misread from a pattern must not
    hide every import after it."""
    out = list(text)
    n = len(text)
    quoted = bytearray(n)
    i = 0
    if text.startswith("#!"):
        i = text.find("\n") if "\n" in text else n
    braces = []  # for each ${ entered, the { depth of its code, so its } returns to the template
    depth = 0
    last = ""  # the last code character that was not blank, or the word it ends, for regex or divide

    def blank(a, b):
        for k in range(a, b):
            if out[k] != "\n":
                out[k] = " "

    def template(k):
        """Step through a template literal's text from k; the index after its closing backtick, or the
        index of a ${ (its code is read as code), or n. Each index stepped over is marked quoted."""
        start = k
        while k < n:
            c = text[k]
            if c == "\\":
                k += 2
            elif c == "`":
                k += 1
                break
            elif c == "$" and text.startswith("${", k):
                quoted[start:k + 2] = b"\x01" * (k + 2 - start)
                return k + 2, True
            else:
                k += 1
        k = min(k, n)
        quoted[start:k] = b"\x01" * (k - start)
        return k, False

    while i < n:
        c = text[i]
        if c in " \t\r\n":
            i += 1
            continue
        if c == "/" and text.startswith("//", i):
            end = text.find("\n", i)
            end = n if end < 0 else end
            blank(i, end)
            i = end
            continue
        if c == "/" and text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end < 0:
                break  # never closed: left as code
            blank(i, end + 2)
            i = end + 2
            continue
        if c in "'\"":
            k = i + 1
            while k < n and text[k] not in (c, "\n"):
                k += 2 if text[k] == "\\" else 1
            end = min(k + 1, n)
            quoted[i:end] = b"\x01" * (end - i)
            i = k + 1
            last = c
            continue
        if c == "`":
            quoted[i] = 1
            i, entered = template(i + 1)
            if entered:
                braces.append(depth)
                depth += 1
                last = "{"
            else:
                last = "`"
            continue
        if c == "/" and (last == "" or last in JS_REGEX_AFTER or last in JS_REGEX_WORDS):
            k, klass = i + 1, False
            while k < n and text[k] != "\n":
                ch = text[k]
                if ch == "\\":
                    k += 2
                    continue
                if ch == "[":
                    klass = True
                elif ch == "]":
                    klass = False
                elif ch == "/" and not klass:
                    break
                k += 1
            if k < n and text[k] == "/":
                quoted[i:k + 1] = b"\x02" * (k + 1 - i)  # a regex literal: 2, apart from a string's 1
                i = k + 1
                last = "/regex"
                continue
            # No closing / on the line: a divide after all.
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if braces and depth == braces[-1]:
                braces.pop()
                i, entered = template(i + 1)
                if entered:
                    braces.append(depth)
                    depth += 1
                    last = "{"
                else:
                    last = "`"
                continue
        if c.isalnum() or c in "_$":
            k = i
            while k < n and (text[k].isalnum() or text[k] in "_$"):
                k += 1
            last = text[i:k]
            i = k
            continue
        last = c
        i += 1
    return "".join(out), quoted
# A Python script's imports are followed the same way: a script is Python by its .py, its #!, or a
# python interpreter running a file with no extension.
PY_RUNTIME = re.compile(r"^(python[0-9.]*|pypy[0-9.]*)$")
PY_BANG = re.compile(r"^#!.*\b(python[0-9.]*|pypy[0-9.]*)\b")
# A command line that may change which python a bare name runs, or where that python looks for
# modules, so the gate's own interpreter cannot stand in for it (found_nowhere, claude-config#2631):
# PATH, PYTHONHOME, PYTHONUSERBASE or a virtual environment set, a file sourced, an environment
# manager or eval run, or a shell function defined.
PY_ENV_CHANGE = re.compile(r"(^|[^A-Za-z0-9_])(PATH|PYTHONHOME|PYTHONUSERBASE|VIRTUAL_ENV|CONDA_PREFIX)\+?="
                           r"|(^|[\s;&|(`])(source|\.|activate|conda|pyenv|mamba|micromamba|eval|function)(\s|$)"
                           r"|\(\s*\)\s*\{")
# The entry a PYTHONPATH gains where an export of it is read in text the reader gave up on
# (Judge.exported_path, claude-config#3878): where Python looks from that entry on is not known. A
# path under /dev/null names no folder, so every reader of the list passes it over as a folder that
# is not there, and being an entry it stays through each copy made of the list. PY_PATH_DOUBT is
# how a refusal names such a path.
PY_PATH_UNREAD = "/dev/null/a PYTHONPATH exported in text this gate could not read"
PY_PATH_DOUBT = "a PYTHONPATH exported in text this gate could not read as commands for certain"
# Read when a file cannot be parsed as Python by this python3: each import statement's first line.
PY_IMPORT_LINE = re.compile(r"^[ \t]*(?:from[ \t]+(\.*[\w.]*)[ \t]+import[ \t]+\(?([^#\n)]*)|import[ \t]+([^#\n]+))",
                            re.M)
# The most modules one script's imports are read through, itself included. Measured 2026-11-06 over
# the 139 scripts in repo-digest's src/ and NurseDex's scripts/ and the 110 Python files in this
# payload: the largest reaches 11 (repo-digest's src/manage-repos.ts; src/digest.ts reaches 8,
# NurseDex's largest 5), and none imports a local file that could not be found.
# Past it the reading goes on only for a script inside a repository, while every module it reaches
# is inside that repository too (Judge.beyond, claude-config#2470): a lint run in a work repository
# reaches more, through its config and through the linter's own files under node_modules, and was
# refused whole though nothing in it posts. Each module past the limit is still read and judged as
# those before it are, and what bounds that reading is BUDGET_SECONDS, the one budget the whole call
# is held to (Dan, 2026-11-10); the readings behind that are in README "Slack: drafts only".
IMPORT_MAX_FILES = 300
# A file handed to a script is DATA, not code it runs, when it is shaped like data: an extension none
# of these interpreters runs, and no #! (claude-config#2362). A file with no extension is read as
# code, since a script is often written without one. The two refusals that asked for this were a
# session transcript (.jsonl) handed to issue-spool.sh clear and a saved gh listing (.json) handed to
# a node script; each named Slack's post method in text nobody runs.
CODE_EXT = SHELL_EXT + JS_EXT + (".ksh", ".py", ".pyw", ".rb", ".pl", ".pm", ".php", ".applescript", ".scpt",
                                 ".lua", ".tcl", ".r", ".jl", ".ps1")
# A redirection word that only WRITES, with its target in the next word: >, >>, >|, >&, &>, &>>, each
# with an optional descriptor number (claude-config#2771). Never <, <> or <&, whose target the program
# reads. A target glued to the operator is one word, which REDIRECT_WORD already passes over.
OUTPUT_REDIRECT = re.compile(r"\d*(?:>>|>\||>&|&>>?|>)\Z")
# What lets a script act on a data file as more than data: sending a request (whose address the file
# can hold), running code (which the file can be), or writing it somewhere that runs later.
#
# A Python script is judged by what cannot act (lessons review at 56b9d7f): a list of the ways to act
# missed urllib3, httplib2, smtplib, ftplib, asyncio streams and importlib's exec_module, and a list
# like that always misses the next one (L96). So a Python script counts as unable to act only when
# every module it imports from outside the script's own files is in PY_INERT, modules that cannot
# send, run code or write a file, and it uses none of PY_RUNS, PY_REACH or PY_WRITES (py_acts).
# Anything else counts as able to act. A dotted entry allows only that submodule: `import os.path`
# binds os, so os used for anything but os.path counts as acting. A package's entry is the package
# alone: each submodule is listed by its own dotted name or counts as acting, however it is imported
# (claude-config#3172: json.tool, admitted as part of json, writes the file its sys.argv names). The
# two submodules listed are the ones code here imports (skills/design-rounds/design_file.py imports
# html.parser, lib/local-allow-rules.py json.decoder) and session scripts name, each read on Python
# 3.14.4 and holding no way to send, run code or write.
PY_INERT = frozenset({
    # Three Dan chose on 2026-11-16 (claude-config#3103). Unlike the rest, io and gzip can write a file;
    # that writing is held as open() is (PY_OPENERS, PY_FILE_TOOLS), so they count only while it is unused.
    "ast", "gzip", "io",
    "__future__", "abc", "argparse", "array", "base64", "binascii", "bisect", "calendar", "cmath",
    "collections", "copy", "csv", "dataclasses", "datetime", "decimal", "difflib", "enum", "fnmatch",
    "fractions", "functools", "glob", "hashlib", "heapq", "html", "html.parser", "itertools", "json",
    "json.decoder", "math", "numbers", "os.path", "pathlib", "pprint", "random", "re", "shlex",
    "statistics", "string", "struct", "sys", "textwrap", "time", "typing", "unicodedata", "warnings",
    "zoneinfo"})
# Modules unable to send a request or run code unless the code names what turns that on: each module,
# with the pattern that names it (py_inert_unless, claude-config#2844).
PY_INERT_UNLESS = {"sqlite3": re.compile(r"load_extension")}
# Builtins that run code, start a program (help's pager) or reach a namespace the script never
# imported. Used at all, not only called, so `f = exec` counts too; re.compile, an attribute, does not.
PY_RUNS = frozenset({"exec", "eval", "compile", "execfile", "__import__", "breakpoint", "help", "getattr",
                     "setattr", "delattr", "vars", "globals", "locals", "__builtins__", "__loader__",
                     "__spec__"})
# Attributes (and imported names) that reach another module or a frame's namespace, change where
# Python finds modules, or evaluate a string as code: sys.modules, sys.path, a frame's f_globals,
# typing's forward references, and string.Formatter, which reads the attributes a string names
# ("{0.__globals__[os]}") and hands what it finds to get_field's caller or a subclass's format_field
# (claude-config#3119). And three that ran on Python 3.14.4 (claude-config#3151): bltns, the name enum
# binds builtins by (3.12 and later), which no reading by a module's own name sees (the code loaders
# suite walks every inert module for the next such name); sys.breakpointhook, which imports and calls
# whatever PYTHONBREAKPOINT names; and sys.remote_exec (3.14), which runs a file in a Python process,
# the script's own included. Any _private attribute and any dunder one counts too (py_acts).
PY_REACH = frozenset({"modules", "path_hooks", "meta_path", "path_importer_cache", "f_globals",
                      "f_builtins", "f_locals", "f_back", "gi_frame", "cr_frame", "ag_frame", "tb_frame",
                      "get_type_hints", "ForwardRef", "evaluate_forward_ref", "Formatter", "bltns",
                      "breakpointhook", "remote_exec"})
# The ones of those that evaluate a string as code, which a refusal says of them and no other.
PY_EVALS = frozenset({"get_type_hints", "ForwardRef", "evaluate_forward_ref"})
PY_DUNDER_OK = frozenset({"__init__", "__name__", "__doc__", "__qualname__"})
# Methods that write or move a file (pathlib's), beside open() and argparse.FileType with a mode
# that writes.
PY_WRITES = frozenset({"write_text", "write_bytes", "touch", "unlink", "rmdir", "rename", "symlink_to",
                       "hardlink_to", "link_to", "chmod", "mkdir"})
# What opens a file in the mode it is handed, in io and gzip (claude-config#3103): io.open and gzip.open
# (open() again), io.FileIO and gzip.GzipFile, each the file first and then the mode, read as open()'s
# is. One passed on rather than called, or imported under another name, is a mode the gate cannot read.
PY_OPENERS = frozenset({"open", "FileIO", "GzipFile"})
# What writes files whatever it is handed: gzip.main, gzip's command line, writes name.gz beside each
# file on sys.argv (or name without .gz, with -d).
PY_FILE_TOOLS = {"gzip": frozenset({"main"})}
# A JavaScript or TypeScript script is judged the same way (claude-config#2434): a hand list of ways to
# act (fetch, axios, child_process, ...) missed the request package, worker_threads and dns. So it
# counts as unable to act only when every module it imports from outside its own files is in JS_INERT
# (node builtins that cannot send, run code or write, `node:` prefix or not), and it names none of
# JS_RUNS (the globals that send or run code, and the routes from an object to Function or a loader),
# no require, process.getBuiltinModule or import() of a computed name, and neither of the first two named
# anywhere but in a call on a string (JS_DYNAMIC), and none of JS_WRITES. fs is here for
# reading, as pathlib is for Python, and its writing methods are JS_WRITES. Any package counts as
# able to act. JS_RUNS is read from the text, comments included, which can only refuse more; the
# imports, JS_DYNAMIC and JS_WRITES from the code with comments blanked (js_code), so an import shown
# in a comment is not one (claude-config#2397).
JS_INERT = frozenset({
    "assert", "assert/strict", "buffer", "console", "crypto", "events", "fs", "fs/promises", "os", "path",
    "path/posix", "path/win32", "perf_hooks", "querystring", "readline", "readline/promises", "stream",
    "stream/promises", "string_decoder", "timers", "timers/promises", "url", "util", "zlib"})
JS_RUNS = re.compile(r"\b(fetch|XMLHttpRequest|WebSocket|EventSource|sendBeacon|eval|Function|Worker|SharedWorker|"
                     r"importScripts|Deno|Bun|WebAssembly)\b|\.\s*(constructor|binding|_linkedBinding|dlopen|"
                     r"mainModule)\b")
# JS_ACTS's quoted module names, read in strings too (js_acts blanks strings for the rest).
JS_ACTS_MODULE = re.compile(r"""['"](node:)?(https?|net|tls|http2|dgram)['"]""")
# A test runner's loader handed a name that is not written out is one more of these (JS_RUNNER_LOADS,
# claude-config#3020).
JS_DYNAMIC = re.compile(r"""\b(require|getBuiltinModule)\b(?!\s*\(\s*['"`])|\bimport\s*\(\s*(?!['"`])|"""
                        + JS_RUNNER_LOADS + r"""\s*(?!['"`\s])""")
# What can run a string as code, so that import text inside a string is an import after all
# (claude-config#2484, signed off by Dan on 2026-11-09: import text in an ordinary string literal is not
# followed, a string handed to something that runs it as code still is). eval, Function and the routes
# to it (.constructor), vm and Module's compiler (and the module builtin, whose hooks rewrite source),
# a Worker (eval: true), Miniflare's script or modules source, a child process (node -e, a shell),
# a data: or blob: URL handed to import() or a Worker, a page evaluating code (puppeteer, playwright,
# jsdom's runScripts), Deno and Bun, the global object reached by a computed name (which reaches eval
# unnamed), plus a require or import() of a computed name (JS_DYNAMIC), which loads a data: URL as
# readily as a file. A string reaches a sink through a variable, a function or another module the gate
# cannot trace, so when any file the walk reaches names one, every string in the walk is followed
# (Judge.modules). For that the walk reads it from the code with its comments blanked (js_code), as
# JS_DYNAMIC is read, since a comment runs nothing (claude-config#4558). In a string it still counts,
# since a name in a string can reach what it names. setTimeout and setInterval are not here: node, deno and bun each refuse a string callback (measured 2026-11-09).
JS_SINK = re.compile(r"\b(eval|Function|Worker|SharedWorker|importScripts|ShadowRealm|vm|SourceTextModule|"
                     r"SyntheticModule|runInContext|runInNewContext|runInThisContext|compileFunction|_compile|"
                     r"Module|Miniflare|miniflare|child_process|execSync|execFile|execFileSync|spawn|spawnSync|"
                     r"execa|execaSync|execaNode|execaCommand|zx|shelljs|tinyexec|pty|Deno|Bun|createObjectURL|"
                     r"runScripts|Reflect)\b|['\"`](node:)?module['\"`]|"
                     r"\.\s*(constructor|binding|_linkedBinding|dlopen|mainModule|evaluate|evaluateHandle|"
                     r"evaluateOnNewDocument|addScriptTag|addInitScript|setContent)\b|"
                     r"\b(globalThis|global|self|window)\s*(\?\.\s*)?\[|\b(data|blob):(?:[A-Za-z]+/|['\"`,;])|"
                     r"\$\s*`")
SINK = object()  # what Judge.walk gives on reaching a file that names a JS_SINK


class InString(str):
    """An import's name as Judge.import_targets gives it, where the import was found as text inside
    a string: the name, with the line of its file the text is on, for a refusal to say so
    (Judge.in_string, claude-config#4558). It reads as the name everywhere else."""

    def __new__(cls, spec, line):
        self = super().__new__(cls, spec)
        self.line = line
        return self
# The hand list this replaced, still read from the code. Until 2026-11-12 a package's name (got, ky,
# axios) refused a script however it was used (measured 2026-11-07: 13 of 268 real scripts were refused
# only by one of these words); mod-kit's writes.ts names a variable got, which refused every script
# importing it, and Dan chose to stop that (#2844). A package is loaded only by an import or a
# require, which IMPORT_SPEC reads (none of them is in JS_INERT) and JS_DYNAMIC catches when its name
# is not written out, so the bare words are no longer read here.
JS_ACTS = re.compile(r"\b(fetch|XMLHttpRequest|WebSocket|"
                     r"https?\.(request|get)|child_process|execSync|execFileSync|spawnSync|execFile|spawn|"
                     r"eval|Function|vm|Deno\.(run|Command)|Bun\.(spawn|\$))\b|"
                     r"""\b(require|import)\s*\(\s*[^'"`\s)]|['"](node:)?(https?|net|tls|http2|dgram)['"]""")
# fs's methods that write, move or remove a file, or open one to (a stream or a handle). The short
# names a script may define for itself (link, open, rename: repo-digest's format.ts has a link()) count
# where called as a method (`fsp.rm(`, fs reached through a helper too), and called bare only in a
# script that imports fs (JS_FS), where `import { rm } from "fs/promises"` binds them.
JS_WRITES = re.compile(r"\b(writeFile|writeFileSync|appendFile|appendFileSync|createWriteStream|copyFile|"
                       r"copyFileSync|cpSync|renameSync|symlink|symlinkSync|linkSync|chmod|chmodSync|lchmod|"
                       r"lchmodSync|chown|chownSync|lchown|lchownSync|fchmod|fchmodSync|fchown|fchownSync|mkdirSync|"
                       r"mkdtemp|mkdtempSync|rmSync|rmdirSync|unlinkSync|truncateSync|ftruncate|ftruncateSync|"
                       r"utimes|utimesSync|lutimes|lutimesSync|futimes|futimesSync|openSync|writeSync|writev|"
                       r"writevSync)\b")
JS_WRITES_SHORT = re.compile(r"\b(cp|rename|link|mkdir|rm|rmdir|unlink|truncate|open)\s*\(")
JS_WRITES_METHOD = re.compile(r"\.\s*(cp|rename|link|mkdir|rm|rmdir|unlink|truncate|open)\s*\(")
JS_FS = {"fs", "fs/promises"}
# And a shell script (claude-config#2434): a command handed the script's arguments acts unless it is a
# function the script defines (its body is read as the script's own commands), a script the gate
# reads and sees cannot act (acts), code written into the script itself (a heredoc, -c) that is seen
# unable to act in the same way (sh_code_acts, claude-config#2446), or one of
# SH_INERT, builtins and programs that cannot send a request or run code with the words they are
# handed. A list of senders (SENDERS) missed every program off it, gh and nc among them. Unlike a
# Python or JavaScript script, a shell script's writes are not counted: every shell script that keeps
# state writes, with a redirection or by moving a file (issue-spool.sh clear moves each spool file into
# place), so the programs that only copy, move or remove a file (cp, mv, tee, ln, rm) are here too.
SH_INERT = frozenset({
    "[", "[[", ":", "basename", "case", "cat", "cd", "chmod", "cmp", "column", "comm", "cp", "cut", "date", "declare", "diff",
    "dirname", "du", "echo", "egrep", "exit", "export", "expr", "false", "fgrep", "file", "fold", "for", "getopts",
    "grep", "head", "hexdump", "jq", "kill", "ln", "local", "ls", "md5", "md5sum", "mkdir", "mktemp", "mv", "nl", "od",
    "paste", "popd", "printf",
    "pushd", "read", "readlink", "readonly", "realpath", "return", "rev", "rg", "rm", "rmdir", "seq", "set",
    "sha1sum", "sha256sum", "shasum", "shift", "sleep", "sort", "stat", "strings", "tac", "tail", "tee", "test",
    "touch", "tr",
    "true", "typeset", "uniq", "unset", "wait", "wc"})
# git, only for the subcommands that read a repository (issue-spool.sh finds a checkout's common dir
# with rev-parse), and with no option that names a program or setting to run or a file to write.
GIT_INERT = frozenset({"rev-parse", "log", "show", "status", "diff", "ls-files", "ls-tree", "symbolic-ref",
                       "cat-file", "for-each-ref", "merge-base", "rev-list", "describe", "name-rev"})
GIT_RUNS = ("-c", "--config-env", "--exec-path", "--output", "--ext-diff", "--textconv", "-O")
# find, except with -exec and its kind, and awk, unless its program can run a command (awk_runs).
AWKS = {"awk", "gawk", "mawk", "nawk"}

# The programs whose writes a later command in the same line can run (claude-config#2525): the file
# they make is read as its source, since it is not on disk yet when the gate reads the command. Each
# with the options that take a value (BSD's, the ones on these Macs, and GNU's -t and -S, which name a
# target directory and a suffix there), so an option's value is never read as a file. BSD install's
# -S is a flag (flush to disk), so the word after it is a file there. BSD install's -D destdir only
# trims the names a -M metalog records and does not move the file on macOS (man install; measured
# 2026-11-11, claude-config#2742), so a copy is recorded where its target names. It is recorded under
# the -D joined path too, only so that nothing the gate refused before #2742 passes. GNU's -D is a flag.
COPIERS = {"cp": "tS", "gcp": "tS", "mv": "tS", "gmv": "tS", "install": "BDfghlMmoTt", "ginstall": "gmoSt",
           "ln": "tS", "gln": "tS", "link": ""}
# Long options whose value may be the next word. GNU's --backup takes one only as --backup=CONTROL, so
# it is not here: the word after it is a file.
COPIER_LONG_VALUED = {"--target-directory", "--suffix", "--mode", "--owner", "--group"}
# Programs that remove a path or make a directory of it and write no text. Nothing is noted of what
# such a path holds, but in a text the reader gave up on it is touched from then on (note_touched).
ROUGH_REMAKERS = frozenset({"rm", "grm", "rmdir", "grmdir", "unlink", "gunlink", "mkdir", "gmkdir"})
MADE_DEPTH = 8  # how many copied directories deep a lookup follows (made_from)
# How many things one path may be held to hold (Judge.ways), and how many times one call is
# judged, once for each choice of them (Readings). Past either the path is one the gate could not
# read, so nothing is ever left unjudged by a count.
MAX_WAYS = 12
MAX_READINGS = 96
WAYS_PAST = "more writes than this gate reads one at a time, after text it could not read as commands for certain"
# An empty mapping nothing can be written to: what a note kept for a text the reader gave up on
# is with the switch off (Judge.plain). A class's own namespace is read through this type, and
# making it from one keeps the gate from importing a module for it.
NO_NOTES = type(type.__dict__)({})
WAY_LONG = ("writes that leave it longer than this gate reads of one file, after text it could not read as "
            "commands for certain")
# curl's options that write a file named by the next word (claude-config#2721), the long ones that
# leave the name to the server or a config file, those of them taking a value, and the short options
# that take one, so a value glued to a cluster (-sSo run.sh, -orun.sh) is read as curl reads it.
CURL_WRITES_LONG = {"--output", "--cookie-jar", "--dump-header", "--trace", "--trace-ascii", "--libcurl",
                    "--stderr", "--etag-save", "--hsts", "--alt-svc"}
CURL_REMOTE_LONG = {"--remote-name", "--remote-name-all", "--remote-header-name", "--output-dir", "--config"}
CURL_REMOTE_VALUED = {"--output-dir", "--config"}
CURL_VALUED = "EKCbcdDFPHhmoUQreXYytzTuAwx"
# An assignment to the variable %s (Judge.curl_defaults, claude-config#2893): where a command starts,
# past export, env and their kin with their options, and past other assignments.
CURLRC_NAMES = (".curlrc", "curlrc")
CURL_ASSIGN = (r"(?:^|[;&|(`{])\s*(?:(?:export|env|declare|typeset|local|readonly)\s+(?:-\S*\s+)*)?"
               r"""(?:[A-Za-z_]\w*=(?:"[^"]*"|'[^']*'|[^\s"'])*\s+)*%s=""")
# One printf conversion the gate works out exactly (claude-config#2721): flags, a width and a precision
# written as digits, and a string, %b, a character or an integer conversion.
PRINTF_SPEC = re.compile(r"%([-+ #0]*)(\d*)(?:\.(\d*))?([sbcdiuxXo%])")
# The escapes bash's, zsh's and sh's printf all read alike; \", \', \e and \x differ between them and
# /usr/bin/printf, so a format using one is not worked out.
PRINTF_ESCAPES = {"\\": "\\", "a": "\a", "b": "\b", "f": "\f", "n": "\n", "r": "\r", "t": "\t", "v": "\v"}


def unescape(s, i, b_style):
    """(the text the backslash escape at s[i] stands for, the index after it), or (None, i) for one
    the gate does not work out (\\u, \\U, an unknown letter), and ("STOP", i) for %b's \\c. The format's
    octal is \\NNN, one to three digits; %b's is \\0NNN, zero to three after the 0, as bash's printf
    reads them (measured against bash's, zsh's and sh's printf, claude-config#2721)."""
    if i + 1 >= len(s):
        return "\\", i + 1
    c = s[i + 1]
    if c in PRINTF_ESCAPES:
        return PRINTF_ESCAPES[c], i + 2
    if b_style and c == "c":
        return "STOP", i + 2
    m = (re.compile(r"0([0-7]{0,3})") if b_style else re.compile(r"([0-7]{1,3})")).match(s, i + 1)
    if m:
        return chr(int(m.group(1) or "0", 8) & 0xFF), m.end()
    return None, i


def printf_text(words):
    """printf_words, None where Python's own formatting refuses what it was given."""
    try:
        return printf_words(words)
    except (TypeError, ValueError, OverflowError):
        return None


def printf_words(words):
    """What printf prints given words (its arguments as values), or None where the gate does not work it
    out exactly: a word not known, an escape or conversion outside the ones read here. -v writes a
    variable and prints nothing. The format is used again while arguments are left, as printf does."""
    if any(w is None for w in words):
        return None
    words = list(words)
    if words[:1] == ["-v"]:
        return ""
    if words[:1] == ["--"]:
        words = words[1:]
    if not words:
        return None
    fmt, args, out = words[0], words[1:], []
    while True:
        used, i = False, 0
        while i < len(fmt):
            c = fmt[i]
            if c == "\\":
                text, i2 = unescape(fmt, i, False)
                if text is None or text == "STOP":
                    return None
                out.append(text)
                i = i2
                continue
            if c != "%":
                out.append(c)
                i += 1
                continue
            m = PRINTF_SPEC.match(fmt, i)
            if not m:
                return None
            flags, width, prec, conv = m.groups()
            i = m.end()
            if conv == "%":
                out.append("%")
                continue
            used = True
            a = args.pop(0) if args else None
            if conv == "b":
                if flags or width or prec is not None:
                    return None
                j, a = 0, a or ""
                while j < len(a):
                    if a[j] != "\\":
                        out.append(a[j])
                        j += 1
                        continue
                    text, j2 = unescape(a, j, True)
                    if text is None:
                        return None
                    if text == "STOP":
                        return "".join(out)
                    out.append(text)
                    j = j2
                continue
            spec = "%" + flags + width + ("." + prec if prec is not None else "")
            if len(width + (prec or "")) > 4:
                return None  # a width that pads past what the gate reads (MAX_FILE)
            if conv == "s":
                out.append((spec + "s") % (a or ""))
            elif conv == "c":
                out.append((spec + "s") % (a or "")[:1])
            else:
                if a is not None and not re.fullmatch(r"[+-]?\d+", a):
                    return None
                n = int(a or "0")
                if conv in "xXo" and n < 0:
                    return None
                out.append((spec + ("d" if conv in "iu" else conv)) % n)
        if not args or not used:
            return "".join(out)


def echo_text(words):
    """What echo prints given words, or None where it depends on which echo runs: a backslash (bash's
    builtin prints it, zsh's and sh's read it as an escape) or a first word starting with - (bash and
    zsh read -n, -e and -E as options, sh prints them; zsh ends its options at a lone -). Measured on
    this Mac's bash, zsh and sh, 2026-11-10."""
    if any(w is None for w in words):
        return None
    if (words and words[0].startswith("-")) or any("\\" in w for w in words):
        return None
    return " ".join(words) + "\n"
# The folders a program is taken from by the name it has there; anywhere else it is a script of its own.
SYSTEM_BIN = {"/bin", "/usr/bin", "/sbin", "/usr/sbin", "/usr/local/bin", "/opt/homebrew/bin"}
# A shell expansion of the arguments a script was handed: $1 to $9, $@, $*, and their braced forms.
POSITIONAL = r"\$\{?[1-9@*]"
# The same inside code given to a shell with -c, where $0 is the first word after the code.
POSITIONAL_ZERO = r"\$\{?[0-9@*]"
# Code a shell script writes inline and hands its arguments (python3 -c, a heredoc fed to python3 -,
# bash -c) is judged for what it does with them, and what a command pipes on from the file it was
# handed is followed to the command the pipe feeds (claude-config#2446). As for the script itself,
# writing a file is not counted in that code: issue-spool.sh's own heredocs import os and write, and
# its clear line is handed a transcript every turn. So inline Python may also import PY_FILES, and os
# for the names in OS_FILES alone (its file, path and environment calls: none starts a program).
#
# A script file, and code given inline, may use os too, for the names in OS_READS alone
# (claude-config#3085): the ones that read a file, a path or the environment, none of which starts
# a program, sends anything or writes a file. Before, os was no module the gate knew to be inert,
# so any script importing it and handed a file naming an endpoint (the rules file names one in its
# own Slack rule) was refused, whatever it did with os. Dan chose on 2026-11-16 to trust a program
# the gate reads end to end: py_acts reads every use of the name os is imported by, and any use
# that is not os.<one of these> (os.system, os.remove, os handed on or given another name) counts
# as acting, as before. OS_FILES is these and the names that write, so it can only hold more.
PY_FILES = frozenset({"errno", "io", "stat", "tempfile"})
OS_READS = frozenset({
    "DirEntry", "F_OK", "PathLike", "R_OK", "W_OK", "X_OK", "access", "altsep", "cpu_count", "curdir",
    "devnull", "environ", "environb", "error", "extsep", "fsdecode", "fsencode", "fspath", "fstat",
    "get_terminal_size", "getcwd", "getegid", "getenv", "geteuid", "getgid", "getloadavg", "getlogin",
    "getpid", "getppid", "getuid", "isatty", "linesep", "listdir", "lstat", "name", "pardir", "path",
    "pathsep", "readlink", "scandir", "sep", "stat", "stat_result", "strerror", "uname", "urandom", "walk"})
OS_FILES = OS_READS | frozenset({
    "O_APPEND", "O_CLOEXEC", "O_CREAT", "O_EXCL", "O_NOFOLLOW", "O_RDONLY", "O_RDWR", "O_TRUNC", "O_WRONLY",
    "chmod", "close", "fdopen", "fsync", "link", "makedirs", "mkdir", "open", "read", "remove", "rename",
    "replace", "rmdir", "symlink", "truncate", "umask", "unlink", "utime", "write"})
# What a pipe can feed that reads it in commands of its own: a loop, a block, an if, or read.
SH_BLOCK = re.compile(r"\s*(?:while|until|for|if|select|case|time|!|\{)(?=\s|$)|\s*(?:\S+=\S*\s+)*read(?=\s|$)")
# A pipe in a script's text, `||` apart.
SH_PIPE = re.compile(r"(?<!\|)\|(?!\|)")
# What a Python import's folder can be handed through: a shell variable in an argument, PYTHONPATH or
# an exported variable (claude-config#2449). A variable's value is known only where it is certain
# (sh_walk), mostly over the script's straight run of commands at its top; these mark where that stops: a
# compound command, a group, a subshell or a function opening, and every other way a name is bound.
SH_COMPOUND = re.compile(r"^(?:(?:if|then|elif|else|fi|do|done|while|until|for|select|case|esac|function|coproc|time|!)"
                         r"(?=[\s;&|()]|$)|[{}()]|\[\[)")
SH_FUNC_DEF = re.compile(r"^[A-Za-z_][\w:.-]*\s*\(\s*\)")
# A control operator, as Judge.sh_tokens reads one past the redirections.
SH_TOKEN_OP = re.compile(r"&&|\|\||;;|[;&|()]")
# The characters Judge.sh_word_end only steps over, outside double quotes and inside them: all but a
# backslash, a quote, a $ and (outside) white space (\s is exactly str.isspace) and an operator.
SH_WORD_PLAIN = re.compile(r"""[^\\'"$;&|<>()\s]*""")
SH_WORD_PLAIN_DQ = re.compile(r'[^\\"$]*')
# A character that makes a raw word other than its own value (Judge.sh_value).
SH_VALUE_SPECIAL = re.compile(r"[$`\\\"' \t*?\[\]{}~();&|<>]")
# What sh_strip_openers takes off a command's front, besides a function's own header (SH_FUNC_DEF).
SH_FUNCTION_KW = re.compile(r"function\s+[A-Za-z_][\w:.-]*(?:\s*\(\s*\))?")
SH_OPENER_KW = re.compile(r"(?:if|then|elif|else|do|while|until|time|!|\{)(?=[\s;&|]|$)")
# How Judge.sh_struct reads the front of a command: a keyword that carries a block on, one that opens
# an if or a loop, a for, select or case header, and a group's brace.
SH_STRUCT_CARRY = re.compile(r"(?:then|else|do|elif|!|time)(?=[\s;&|()]|$)\s*")
SH_STRUCT_OPEN = re.compile(r"(if|while|until)(?=[\s;&|()]|$)\s*")
SH_STRUCT_HEADED = re.compile(r"(?:for|select|case)(?=\s|$)")
SH_STRUCT_BRACE = re.compile(r"\{(?=\s|$)")
SH_STRUCT_FUNCTION = re.compile(r"function\s+[^\s(){}]+(?:\s*\(\s*\))?\s*")
SH_STRUCT_FUNC = re.compile(r"[A-Za-z_][\w:.-]*\s*\(\s*\)\s*")
SH_STRUCT_CLOSE = re.compile(r"(fi|done|esac|\})(?=[\s;&|<>)]|$)")
# printf binds a name only through -v (claude-config#2683): read like the others, every suite's
# closing `printf 'SUITE-RESULT passed=...'` bound SUITE, and a quoted `make-settled.py` bound py.
SH_BINDERS = (r"\b(?:read|for|select|local|declare|typeset|export|readonly|unset|getopts|mapfile|readarray|let)\b"
              r"[^\n;&|]*?(?<![\w$]){0}\b|\bprintf\b[^\n;&|]*?\s-v\s*['\"]?{0}\b|\$\{{{0}:?=")
# export and readonly with no = keep a name's value, so sh_binds does not count them as binding it.
SH_VALUE_KEPT = re.compile(r"(?:export|readonly)\b")
# What the walk asks of every command or word it reads, each compiled here once: asked through the
# re module's own functions, a pattern is looked up again among those it holds on every call, and
# every command of a script asks these again (claude-config#4970).
SH_EXPANDS = re.compile(r"[$`]")
SH_EXPANDS_OR_SLASH = re.compile(r"[$`/]")
SH_FUNCTION_NAMED = re.compile(r"function\s+[A-Za-z_][\w:.-]*")
SH_QUOTE_MARK = re.compile(r"""['"]""")
SH_PLAIN_NAME = re.compile(r"[A-Za-z_]\w*")
SH_ASSIGN_HEAD = re.compile(r"(?:export\s+)?([A-Za-z_]\w*)=")
SH_ARITH_ASSIGN = re.compile(r"\(\([^()]*\$\{?\w+\}?\s*(?:[-+*/%&|^]|<<|>>)?=(?!=)")
# The brackets every function written `name()` holds (sh_funcs_of).
SH_BRACKETS = re.compile(r"\(\s*\)")
# A run of word characters, as the lookarounds in SH_BINDERS and sh_bind_pattern see one.
SH_WORD_RUN = re.compile(r"\w+")
# The names already found to be a run of word characters (SH_WORD_RUN), for Judge.sh_binds_any.
SH_WORD_RUNS = set()
# Where a word cd can be spelled: the reader's cd_target joins continued lines and splits as shlex
# does, which takes out only quotes, backslashes and those line breaks, so cd as a word needs a c and
# a d with nothing else between them (load_reader, claude-config#2918).
SH_CD_SPELLED = re.compile(r"c[\\'\"\n]*d")
# A run of the characters a function name is mentioned between (sh_walk's called_after).
SH_FUNC_RUN = re.compile(r"[\w.:/-]+")


def sh_cut(text, spans):
    """text with each span [a, b) taken out, last first, each from what the one after it left. Where
    the spans are apart, that is one join of the pieces between them, rather than a copy of the whole
    text for each span (claude-config#2918); spans that touch each other or repeat are taken out one
    by one, as before."""
    order = sorted(spans, reverse=True)
    if all(0 <= a <= b for a, b in order) and all(order[k + 1][1] <= order[k][0] for k in range(len(order) - 1)):
        pieces, upto = [], 0
        for a, b in reversed(order):
            pieces.append(text[upto:a])
            upto = b
        pieces.append(text[upto:])
        return "".join(pieces)
    for a, b in order:
        text = text[:a] + text[b:]
    return text


def sh_cut_sorted(text, spans):
    """text with each span [a, b) taken out, in order of where each starts, and the pieces joined:
    the cut text Judge.sh_binds_outside stands in for."""
    pieces, upto = [], 0
    for a, b in sorted(spans):
        if a > upto:
            pieces.append(text[upto:a])
        upto = max(upto, b)
    return "".join(pieces) + text[upto:]


def sh_kept_parts(text, order):
    """The parts [p0, p1) of text that sh_cut_sorted(text, spans) keeps, in order, for spans already
    sorted (order): the pieces it joins."""
    kept, upto = [], 0
    for a, b in order:
        if a > upto:
            kept.append((upto, min(a, len(text))))
        upto = max(upto, b)
    if upto < len(text):
        kept.append((upto, len(text)))
    return kept


# The longest cut line Judge.sh_binds_outside reads by itself. Where every assignment on a line is
# quoted that reading finds nothing, and sh_binds over the cut text reads the same assignments again,
# each costing the line's length up to it, so a longer line is left to that reading alone.
SH_CUT_LINE_MOST = 500


def sh_cut_line(text, kept, at):
    """(where it starts in text, the line) of the line of the cut text (sh_cut_sorted) that holds
    offset at of text, from its pieces kept (sh_kept_parts), without its line breaks; None where the
    cut leaves at out."""
    i = bisect.bisect_right(kept, (at, len(text) + 1)) - 1
    if i < 0 or at >= kept[i][1]:
        return None
    back, j, b = [], i, at
    begin = kept[0][0]
    while j >= 0:
        r = text.rfind("\n", kept[j][0], b)
        if r >= 0:
            back.append(text[r + 1:b])
            begin = r + 1
            break
        back.append(text[kept[j][0]:b])
        begin = kept[j][0]
        j -= 1
        b = kept[j][1] if j >= 0 else b
    ahead, j, a = [], i, at
    while j < len(kept):
        r = text.find("\n", a, kept[j][1])
        if r >= 0:
            ahead.append(text[a:r])
            break
        ahead.append(text[a:kept[j][1]])
        j += 1
        a = kept[j][0] if j < len(kept) else a
    return begin, "".join(reversed(back)) + "".join(ahead)


def sh_words_in(text):
    """Every name sh_binds could find text binding: each run of word characters, and each one that
    follows a v, for printf -vNAME, the one form whose name has a word character before it."""
    words = set(SH_WORD_RUN.findall(text))
    return words | {w[1:] for w in words if w[:1] == "v"}


def sh_comment_at(text, at):
    """Whether offset at in shell text is on a line that is only a comment: its first character past
    the indent is a # (claude-config#2683)."""
    start = text.rfind("\n", 0, at) + 1
    return text[start:at + 1].lstrip(" \t").startswith("#")


# The builtins that take NAME=value as a quoted word and still bind it: export 'A=1' sets A.
SH_QUOTED_BINDER = re.compile(r"(?:^|[\s;&|(){}!`])(?:export|local|declare|typeset|readonly)\s[^;&|]*\Z")


# The characters that change sh_quote_open's reading outside quotes, and inside double quotes. Inside
# single quotes only the closing ' does.
SH_QUOTE_OR_ESCAPE = re.compile(r"[\\'\"]")
SH_DOUBLE_END_OR_ESCAPE = re.compile(r'[\\"]')


def sh_quote_open(text, at):
    """Where the quoted string holding offset at opens, read from the start of its line (the index
    of its ' or "), or -1 where at is in no quotes on its line. A string that began on an earlier
    line is not seen, so what it holds still counts as code. A backslash outside single quotes
    escapes the character after it. The reading jumps from one character that can change it to the
    next: read one character at a time in Python, a line of thousands was most of what sh_binds cost
    beyond its search there (#4816)."""
    i, q, open_at = text.rfind("\n", 0, at) + 1, None, -1
    while i < at:
        if q == "'":
            j = text.find("'", i, at)
            if j < 0:
                break
            q, open_at, i = None, -1, j + 1
            continue
        m = (SH_QUOTE_OR_ESCAPE if q is None else SH_DOUBLE_END_OR_ESCAPE).search(text, i, at)
        if not m:
            break
        j = m.start()
        c = text[j]
        if c == "\\":
            i = j + 2
            continue
        if q is None:
            q, open_at = c, j
        else:
            q, open_at = None, -1
        i = j + 1
    return open_at if q else -1


def sh_quoted_word_at(text, at):
    """Whether the name at offset at sits in a quoted string, so writing it binds nothing: the gate
    suite writes its fixture scripts with printf '%s\\n' 'DIR="$(cd ...)"' and keeps one in
    `local top='DIR=...'`, and a call to a function doing either was read as binding DIR, so nothing
    after it knew DIR (claude-config#2538). A quoted word handed to export, local, declare, typeset or
    readonly (export 'A=1') still binds, as does anything in a trap's string, which runs here."""
    q = sh_quote_open(text, at)
    if q < 0:
        return False
    start = text.rfind("\n", 0, at) + 1
    before = text[start:q]
    if re.search(r"(?:^|[\s;&|(){}!`])trap\b", before):
        return False
    if text[q - 1:q] not in (" ", "\t"):
        return True  # the quotes are inside a word, `top='DIR=...'`, which is no NAME=value of its own
    return not SH_QUOTED_BINDER.search(before)


# A case branch's pattern at the front of its first command: (a|b) or a|b), each alternative one word.
SH_CASE_PATTERN = re.compile(r"\A\s*\(?[^\s()|;&<>]+(?:\s*\|\s*[^\s()|;&<>]+)*\)\s*")
# What may stand in front of a command on its line, past which a word is still in command position:
# an assignment (IFS= read) or a redirection (<"$f" read), each as one word.
SH_LEAD_WORD = re.compile(r"""(?:(?<=[\s;&|(){}!`])|^)(?:[A-Za-z_]\w*(?:\[[^\]\n]*\])?\+?=|\d*(?:[<>]{1,2}|>&|<&)&?)"""
                          r"""(?:'[^'\n]*'|"[^"\n]*"|[^\s'"])*\Z""")
# The words after which the next word is a command.
SH_CMD_AFTER = re.compile(r"(?:^|[\s;&|(){}!`])(?:then|do|else|elif|if|while|until|time|command|builtin|exec|!)\Z")


def sh_command_at(text, start, at):
    """Whether the word at offset at, on the line starting at start, is in command position: nothing
    before it on the line but assignments and redirections, or after a separator (; & | ( ) { } ! a
    backquote, $( ) or a keyword that a command follows (claude-config#2683). A word inside a quoted
    sentence is in none of those places, unless the sentence holds one itself, which is read as a
    command: so a binding is never missed, only a sentence sometimes taken for one."""
    before = text[start:at]
    while True:
        before = before.rstrip(" \t")
        m = SH_LEAD_WORD.search(before)
        if not m or m.start() == len(before):
            break
        before = before[:m.start()]
    return not before or before[-1] in ";&|(){}!`" or bool(SH_CMD_AFTER.search(before))


# The three patterns Judge.sh_binds reads a name by, compiled once per name for the life of the run:
# NAME=, NAME+= and NAME[i]=; NAME inside (( )); and the builtins that bind a name. re keeps only 512
# compiled patterns, and one script can have thousands of names (claude-config#2569).
# NAME= starts with the name itself and checks the character before it from there (a lookbehind
# over [\w$]NAME, fixed width since the name is literal), which matches exactly what a leading
# (?<![\w$]) does. The order is the cost: re looks for a pattern's leading literal with a fast scan,
# but a pattern opening on a lookbehind is tried at every character, 16 ms a pass over claude-sync's
# 973,000, and sh_locals asks once per local (claude-config#2784).
# Each is compiled for a name only when a text could need it (claude-config#2918): the assign form only
# for a name that is not one run of word characters, since sh_assign_starts finds the rest with
# str.find; the arithmetic form only for a text holding "(("; the binders only for a line holding the
# name and one of SH_BINDER_WORDS. Compiling all three for each of the claude-sync suite's 1,000 names
# was a twentieth of judging it.
@functools.lru_cache(maxsize=None)
def sh_bind_pattern(kind, name):
    n = re.escape(name)
    if kind == "assign":
        return re.compile(n + r"(?<![\w$]" + n + r")(?:\[[^\]\n]*\])?\+?=")
    if kind == "arithmetic":
        return re.compile(r"\(\([^()]*(?<![\w$])" + n + r"\b")
    return re.compile(SH_BINDERS.format(n))


# The words a binder (SH_BINDERS) must hold, one of them in its match: a text or a line with none of
# them binds nothing that way.
SH_BINDER_WORDS = re.compile(r"read|for|select|local|declare|typeset|export|unset|getopts|mapfile|let|printf|\$\{")
# What sh_bind_pattern("assign") matches after the name, and a character before it that makes the name
# the end of a longer word.
SH_ASSIGN_TAIL = re.compile(r"(?:\[[^\]\n]*\])?\+?=")
SH_WORD_BEFORE = re.compile(r"[\w$]")


def sh_assign_starts(name, text, start=0, end=None):
    """Where sh_bind_pattern("assign", name).finditer(text) finds a match, in order, found with
    str.find and two patterns compiled once rather than one compiled for each name (claude-config#2918).
    A name that is not one run of word characters is left to that pattern. start and end, for a run
    of word characters only, look for the name only from start and wholly before end, the text around
    it still read as it is."""
    if not SH_WORD_RUN.fullmatch(name):
        if start or end is not None:
            raise ValueError("sh_assign_starts reads a part of a text only for a run of word characters")
        for m in sh_bind_pattern("assign", name).finditer(text):
            yield m.start()
        return
    width, at = len(name), text.find(name, start, end)
    while at >= 0:
        tail = None if at and SH_WORD_BEFORE.match(text, at - 1) else SH_ASSIGN_TAIL.match(text, at + width)
        if tail:
            yield at
            at = text.find(name, tail.end(), end)
        else:
            at = text.find(name, at + 1, end)


# Each place a run of word characters is assigned (NAME=, NAME+=, NAME[i]=) as sh_assign_starts reads
# one: the run whole, with no [\w$] before it, and the tail after it. \b with a lookahead and a
# backreference take the run, so re neither tries a lookbehind at every character nor gives the run
# back a character at a time where no tail follows.
SH_ASSIGN_RUN = re.compile(r"\b(?<!\$)(?=(\w+))\1(?=((?:\[[^\]\n]*\])?\+?=))")
# The first character of a name sh_walk counts among a text's assigned names.
SH_NAME_START = re.compile(r"[A-Za-z_]")


@functools.lru_cache(maxsize=None)
def sh_assigns_of(s):
    """(by name, names) for s, from one pass over it. by name: {run: ((where it starts, where its tail
    ends), ...)}, every place sh_assign_starts(run, s) could yield, in order, including one inside
    the brackets of another, which a scan for that run alone steps over (Judge.sh_binds_outside
    steps over them as it does). names: those of the runs that start with a letter or _, taken
    left to right with none inside the tail of the one before, as re.findall of one pattern for
    every assignment gives them, for sh_walk's allnames."""
    by_name, names, upto = {}, set(), 0
    for m in SH_ASSIGN_RUN.finditer(s):
        n, at, tail = m.group(1), m.start(), m.end(2)
        by_name.setdefault(n, []).append((at, tail))
        if at >= upto and SH_NAME_START.match(n):
            names.add(n)
            upto = tail
    return {n: tuple(v) for n, v in by_name.items()}, frozenset(names)


# A parenthesis, where the (( )) a name can be bound in (Judge.sh_binds) can reach no further.
SH_PAREN = re.compile(r"[()]")


@functools.lru_cache(maxsize=None)
def sh_could_bind(text):
    """The runs of word characters Judge.sh_binds could find text binding, and more besides: each
    one assigned (sh_assigns_of), each between a (( and the next parenthesis after it, and each word
    (sh_words_in) of a line holding one of SH_BINDER_WORDS. Every form sh_binds counts has its name
    in one of those places, so a run that is in none of them it finds unbound, and need not be asked."""
    could = set(sh_assigns_of(text)[0])
    at = text.find("((")
    while at >= 0:
        m = SH_PAREN.search(text, at + 2)
        could.update(SH_WORD_RUN.findall(text, at + 2, m.start() if m else len(text)))
        at = text.find("((", at + 1)
    end = -1
    for m in SH_BINDER_WORDS.finditer(text):
        if m.start() < end:
            continue  # a line already read
        start = text.rfind("\n", 0, m.start()) + 1
        end = text.find("\n", m.start())
        end = len(text) if end < 0 else end
        could |= sh_words_in(text[start:end])
    return frozenset(could)


@functools.lru_cache(maxsize=None)
def sh_eval_mention(names):
    """Where a command mentions any of names (the functions of a text that evaluate an argument) as a
    word of its own, for Judge.sh_eval_call: one pattern for the set, compiled once, matching where
    any one name's own pattern would, as the alternation is tried in full at each place (#2918)."""
    return re.compile(r"(?<![\w.:-])(?:" + "|".join(re.escape(f) for f in names) + r")(?![\w.:-])")


@functools.lru_cache(maxsize=None)
def sh_strip_openers_of(t):
    """Judge.sh_strip_openers, read afresh: a string for a string, so every caller can share it."""
    t = t.strip()
    while True:
        m = SH_FUNC_DEF.match(t) or SH_FUNCTION_KW.match(t) or SH_OPENER_KW.match(t)
        if not m or m.end() == 0:
            return t
        t = t[m.end():].lstrip()


@functools.lru_cache(maxsize=None)
def sh_funcs_of(s):
    """What Judge.sh_funcs finds in s, searched afresh: (the names written `name()`, the names
    written `function name`), each in the order found, as tuples every caller can share. The walk
    of a text's variables, the reading of a sed or git command's output (once for each such name)
    and the reading of the words after an unknown program each searched the whole text for them,
    six searches of the claude-sync suite's 1.8 MB where one serves (claude-config#3406)."""
    # Each pattern is tried at every character or line of a text, and each needs a piece of text of
    # its own: a pair of brackets, the word. A text without the piece is not searched for the
    # pattern, and most texts asked are one command (claude-config#4970).
    return (tuple(re.findall(r"(?m)^\s*(?:function\s+)?([A-Za-z_][\w:.-]*)\s*\(\s*\)", s)) if SH_BRACKETS.search(s) else (),
            tuple(re.findall(r"\bfunction\s+([A-Za-z_][\w:.-]*)", s)) if "function" in s else ())


@functools.lru_cache(maxsize=None)
def sh_runs_shopt(s):
    """Whether s holds the word shopt, which can change how a case's patterns match (Judge.sh_case),
    searched for once for each text: the walk of a text's variables asks, and the reading of its
    locals asked again, a second search of the whole text (claude-config#3406)."""
    return bool(re.search(r"\bshopt\b", s))


# The builtins after which a NAME=value in front of them outlives the command (POSIX special builtins,
# and those that bind names), so it is an assignment like any other.
SH_SPECIAL = frozenset({":", ".", "source", "break", "continue", "eval", "exec", "exit", "export", "readonly",
                        "return", "set", "shift", "trap", "unset", "times", "local", "declare", "typeset"})
# A parameter expansion: ${...} (its whole inside) or $NAME, $1, $@ and the other one character names.
SH_PARAM = re.compile(r"\$(?:\{([^{}]*)\}|([A-Za-z_]\w*|[0-9@*#?$!-]))")
# Where a redirection starts in a command's text, its target the word after it.
SH_REDIRECT = re.compile(r"\d*(?:<<-|<<<|<<|<>|>>|>&|<&|&>>|&>|>\||<|>)")
# Where the input of a program inside a process substitution comes from, when it is given no pipe or
# file of its own there, as a refusal words it (fed_pieces, fed_reason; claude-config#3213).
PROC_FEED = "what feeds the process substitution it is in"
# A command's name with a redirection glued to its end, `bash<post`, `'bash'<post`, `sh>out`: the
# name, quoted or not, up to the operator (Judge.judge_unglued, claude-config#3229). A process
# substitution glued there is a word of the command, and a name built from a variable is not read.
SH_GLUED_NAME = re.compile(r"""((?:[^\s'"\\<>&|;()`$]|\\.|'[^']*'|"(?:[^"\\$`]|\\.)*")+)(?=&>|[<>](?!\())""", re.S)
# Where a command's text has a file given as its input with no space before the file's name, `<post`
# or `0<post` (Judge.judge_unglued, claude-config#3229): not a heredoc, a here string, a descriptor
# copied, `<>` or a process substitution, whose glued forms are read where the input is.
SH_GLUED_INPUT = re.compile(r"(?<!<)<(?![<(&>\s])")
# The redirections that give a command its input (Judge.input_redirs).
SH_INPUT_OP = re.compile(r"0?(<<<|<<-|<<|<>|<&|<)")
# What a line must hold for any of its text to reach a command's input: a redirection of the input,
# a pipe, a process substitution, a coprocess, zsh's sysopen (which opens a file on a descriptor
# with no redirection at all), the name of a program found to type into the terminal of a program
# it started (zpty, screen), or the input copied from another descriptor with `0>&` (`0>&-` closes
# it and feeds nothing). A list of what was found, so any other program that types into a terminal
# is not read (Judge.nothing_fed).
SH_FEED_NAME = re.compile(r"\b(?:coproc|sysopen|zpty|screen)\b")
SH_MAY_FEED = re.compile(r"[<|]|>\(|" + SH_FEED_NAME.pattern + r"|(?<!\d)0>&(?!\s*-)")
# The quoting the shell takes out of a word: a quote, a backslash, a backslash and line break, and
# the `$` of `$'..'`. The list's names are looked for again without it, so `z''pty` counts as zpty.
# A name built from a variable, a substitution or an escape is not read (Judge.nothing_fed).
SH_WORD_QUOTING = re.compile(r"""\\\n|\$(?=['"])|['"\\]""")
# Words that make the shell read text a second time, which turns a quoted operator into a real
# one: `eval exec 0\>\&3` copies descriptor 3 onto the input, where `echo "exit 0">&2` alone
# copies nothing. A list of what was found, so any other such word is not read (Judge.nothing_fed).
SH_READS_AGAIN = re.compile(r"\b(?:eval|[gs]?alias(?:es)?|trap|source|functions|emulate)\b|(?<![^\s;&|({])\.(?=[ \t])")
# The programs whose output is exactly their words or the files they name (Judge.sh_prints).
SH_PRINTERS = frozenset({"printf", "gprintf", "echo", "gecho", "cat", "gcat"})
# A directory the resolver does not know (claude-config#2465): where a command runs when that is not
# certain, as inside a function, which runs wherever it is called from, or after a cd that can fail.
# It holds a $, so nothing takes it for a real path.
SH_UNKNOWN_DIR = "${unknown directory}"
# An assignment, as raw_words steps past it: plain, an append, or an array element.
SH_ASSIGN_LIKE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=")
# The builtins that cannot change a shell variable, the only commands a `local` value is taken across
# (claude-config#2465): any other command can be a function, and a function can set its caller's
# local. printf is one only without -v.
SH_KEEPS = frozenset({"[", "[[", "test", ":", "true", "false", "echo", "printf", "return", "exit", "cd", "pwd"})
# A parameter expansion the resolver works out: the name (BASH_SOURCE[0] too), then nothing, a
# default (:- or -), or a pattern removed from either end (% %% # ##).
# A positional parameter ($1, ${2}) is a name too: its value is known only inside a `bash -c` string
# whose arguments are (sh_positional, claude-config#2538), and var says None everywhere else.
SH_EXPANSION = re.compile(r"(BASH_SOURCE(?:\[0\])?|[A-Za-z_]\w*|[0-9]+)(?:(:?-)(.*)|(%%?|##?)(.*))?", re.S)


# The libraries this run loaded (LIBS), and the hash of the bytes each was run from (CODE), for the
# judgement cache's key and stand ins (lib/judgement-cache.py, claude-config#2918). Each is run from
# the very bytes hashed, so no edit can land between the two.
LIBS = []
CODE = {}


def load_lib(name, file, **asked):
    """The library run from its file, with each name in `asked` set on it before its code runs,
    which is how a library is asked for a reading in the loader's own call."""
    path = os.path.join(HERE, "lib", file)
    with open(path, "rb") as f:
        source = f.read()
    mod = importlib.util.module_from_spec(importlib.util.spec_from_file_location(name, path))
    vars(mod).update(asked)
    exec(compile(source, path, "exec"), vars(mod))
    CODE[file] = hashlib.sha256(source).hexdigest()
    LIBS.append(mod)
    return mod


@functools.lru_cache(maxsize=256)
def abs_dir(d):
    """os.path.abspath(d) for a folder written from the root, worked out once: such a folder is the
    same one whatever folder the gate itself runs in, and every command of a script asks for the
    folder it runs in (Judge.record), so a script's few folders are asked for again and again
    (claude-config#4970)."""
    return os.path.abspath(d)


@functools.lru_cache(maxsize=8)
def lines_of(text):
    """(text's lines, the offset each starts at), worked out once for the few texts a run reads
    commands' input from (Judge.fed): asked once per command that reads its input, it split
    claude-sync's 973,000 characters 123 times (claude-config#2784). Tuples, so no caller can change
    what the next one is given."""
    lines = tuple(text.split("\n"))
    starts, at = [], 0
    for ln in lines:
        starts.append(at)
        at += len(ln) + 1
    return lines, tuple(starts)


def remember_readings(mod):
    """Make the reader's commands() and command_rest() read each text once in this run, for every
    caller: what each gives depends on its arguments alone. commands() was asked for one (text,
    directory) by the line being judged, every_command's walk of it, the walk of its variables and the
    names a sourced file binds, 40 readings for the 11 files of the merge helper (claude-config#2576),
    and two whole readings of claude-sync's 973,000 characters for every claude-sync line, about a
    second each; command_rest() three times for each of its 14,000 commands (claude-config#2784).
    Only this run's own copy of the reader is changed. Each caller gets lists of its own. A text
    asked for from a second directory is not cut into commands again: the directory changes only
    where each command runs, which lib/walk-once.py's read_once writes in (claude-config#4328). A call
    asking for heredoc bodies, their spans or the runners passed is read afresh, and a text the
    reader cannot read raises as it did, every time it is asked for. So is one asking where the
    comments are (claude-config#3464).

    Every reading asks the reader which # it took for a comment without being sure the shell does,
    and which heredoc it cannot find the end of (its `unsure`, claude-config#3492), and one that
    names any is not used: UnsureComment, which main() refuses as a check it could not make. It is
    never kept, in this run or between runs."""
    plain, memo = mod.commands, {}

    def sure(s, cwd, **asked):
        marks = []
        try:
            return plain(s, cwd, unsure=marks, **asked)
        finally:
            # Whether the reading ended or gave up (Unreadable, which a # read as a comment can
            # cause by itself: it hides the ) or the quote that closes something).
            if marks:
                # Which kind of heredoc was named, for the reason alone: one whose opener line
                # ends in a backslash ("joined"), one whose marker holds a line break ("split"),
                # or one whose marker holds a dollar quote ("dollar", claude-config#3600).
                at, joins, doubts = marks[0][0], [], []
                opener = mod.heredoc_opener(s, at, joins=joins, doubts=doubts) if s.startswith("<<", at) else None
                raise UnsureComment(s, at, "joined" if joins else "split" if opener and "\n" in opener[0] else
                                    "dollar" if doubts else "")

    def read(s, cwd):
        where = []
        return sure(s, cwd, parts=where), where

    # A text read from several directories is cut into commands once (lib/walk-once.py).
    once = WALK_ONCE.read_once(read)

    def commands(s, cwd="", heredocs=None, parts=None, spans=None, comments=None):
        if heredocs is not None or spans is not None or comments is not None:
            return sure(s, cwd, heredocs=heredocs, parts=parts, spans=spans, comments=comments)
        key = (s, cwd)
        if key not in memo:
            # A large text's parse is kept between runs too, keyed on its contents, wherever the
            # judgement cache is on (PARSES, lib/judgement-cache.py's Parses, claude-config#2918).
            kept = PARSES[0]
            got = kept.get(s, cwd) if kept is not None else None
            if got is not None:
                # The reader did not run, so the home of each ~user it would have read is asked here,
                # through this run's os, which a judgement records (the parse's key holds them too).
                for name in sorted(_cache.tilde_names(s) or ()):
                    os.path.expanduser("~" + name)
            else:
                got = once(s, cwd)
                if kept is not None:
                    kept.put(s, cwd, got)
            memo[key] = got
        cmds, where = memo[key]
        if parts is not None:
            parts.extend(dict(p) for p in where)
        return list(cmds)

    plain_rest, rests = mod.command_rest, {}

    def command_rest(text, passed=None):
        if passed is not None:
            return plain_rest(text, passed)
        if text not in rests:
            rests[text] = plain_rest(text)  # (rest, assigns), two strings
        return rests[text]

    # cd_target(text) too, a reading of one command's words: asked of each command by the reader as it
    # cuts a text and again by the walk of its variables, 30,000 readings of claude-sync's commands for
    # one claude-sync line (claude-config#2918). A string or None, so every caller may share it.
    plain_cd, cds = mod.cd_target, {}

    def cd_target(text):
        if text not in cds:
            # Only a text holding a c and a d with nothing but quotes, backslashes and line breaks
            # between them can have cd for a word, and most commands hold none: the reader's split of
            # each into words, to find none was cd, was a tenth of judging the claude-sync suite
            # (claude-config#2918).
            cds[text] = plain_cd(text) if SH_CD_SPELLED.search(text) else None
        return cds[text]

    # first_word(s) too, the reader's shlex reading of a command's first word, which wrapped() and
    # past_runners() ask of every command and again of what follows each runner: 72,000 shlex
    # readings judging the claude-sync suite (claude-config#2918). A pair of strings, so shared.
    plain_first, firsts = mod.first_word, {}

    def first_word(s):
        got = firsts.get(s)
        if got is None:
            got = firsts[s] = plain_first(s)
        return got

    # every_command(s, cwd) too, the reader's walk of a whole text into the commands it runs, wrappers'
    # and fed shells' included: line() asks it of each text it judges, and a library sourced from many
    # places is judged, and was walked, once for each of them (claude-config#5387).
    # A list of tuples of strings and numbers, so each caller gets a list of its own. One asking for
    # the script files a command runs is read afresh, and so is a text the reader cannot read. A walk
    # is kept apart for inside the reader's as_typed(), where a word cut by quoting stays as typed.
    plain_every, everys = mod.every_command, {}

    def every_command(s, cwd="", scripts=None, feed=True):
        if scripts is not None:
            return plain_every(s, cwd, scripts, feed)
        key = (s, cwd, feed, bool(getattr(mod, "_AS_TYPED", 0)))
        got = everys.get(key)
        if got is None:
            got = everys[key] = tuple(plain_every(s, cwd, None, feed))
        return list(got)

    mod.commands, mod.command_rest, mod.cd_target, mod.first_word = commands, command_rest, cd_target, first_word
    mod.every_command = every_command


# The kept parses of large texts (lib/judgement-cache.py's Parses), set by main() only where the
# judgement cache is on for this call, so a gate imported by another program (a suite's shim) never
# uses them, its reader being possibly not the one the key names.
PARSES = [None]


def load_reader():
    # This gate judges builtin, noglob and the shell's other words in front of a command itself,
    # and refuses a program it does not know, so it asks the reader for them as the command's name
    # (claude-config#4526). Its own reading of what stands behind them is claude-config#4049.
    # A word that adds to a name (NAME+=value) is asked for as the command's name as well (the
    # reader's ADDS_NAME, claude-config#4873): what this gate refuses behind a program it does not
    # know, and its reading of a PYTHONPATH+= among a command's words (py_appended), rest on it.
    mod = load_lib("shell_words", "shell-words.py", MODIFIERS_NAME=True, ADDS_NAME=True)
    remember_readings(mod)
    return mod


# What a write to a path that cannot be worked out can name (claude-config#2785): Judge's base.
WrittenPaths = load_lib("written_paths", "written-paths.py").make(SH_PARAM, SH_UNKNOWN_DIR)
# The files any other program writes by name (claude-config#2772): note_program and its readers.
_program_writes = load_lib("program_writes", "program-writes.py")
ProgramWrites = _program_writes.make(INTERPRETER, SHELLS, AWKS, SENDERS)
# The files a runner or a compiler runs without the command naming them (claude-config#2844).
_program_runs = load_lib("program_runs", "program-runs.py")


def judged_by_name(name):
    """Whether judge_written reads a program by its own name: a shell, a launcher, a package manager,
    a sender, uv, an interpreter or pytest. A package run by a launcher is read as a package only
    where its name is none of these (package_run, #2865)."""
    return (name in SHELLS or name in LAUNCHERS or name in PACKAGERS or name in SENDERS or name == "uv"
            or bool(INTERPRETER.match(name)) or name in _program_runs.PYTESTS)


ProgramRuns = _program_runs.make(MARKER, judged_by_name, PKG_DIR_OPTS, MAX_DEPTH)
# Code a command loads without naming it: a PHP include, NODE_OPTIONS, a name perl's <> runs, a file
# with a NUL in its first line run by zsh or dash (claude-config#2912, #2977, #2978).
CodeLoaders = load_lib("code_loaders", "code-loaders.py").make(SHELL_BANG, CURL_ASSIGN, MARKER, SH_UNKNOWN_DIR, MAX_DEPTH,
                                                               unworked_paths_refused)
# An endpoint a program only compares or lists, told from one it sends to, and a cd built from $0
# (claude-config#2913).
_data_names = load_lib("data_names", "data-names.py")
DataNames = _data_names.make(MARKER, js_scan, py_marker, JS_SINK)
# Three shapes the walk of a script's variables follows: a for loop over words written out, NAME=value
# for one command in a function, and a function that evaluates its argument (claude-config#2912).
# It also reads text handed to eval, to a shell's -c or to such a function through a variable or a
# substitution (handed_text_reason, claude-config#3020), for which it is given SH_UNKNOWN_DIR.
ShWalkShapes = load_lib("sh_walk_shapes", "sh-walk-shapes.py").make(SH_SPECIAL, SH_PARAM, SH_UNKNOWN_DIR)
# The modules a test file replaces with a mock, whose imports are not followed (claude-config#2359).
_js_mocks = load_lib("js_mocks", "js-mocks.py")
# The names a Python script gives a module beyond the one it imports it by, and a module put where
# the gate does not follow it (claude-config#3102).
_py_aliases = load_lib("py_aliases", "py-aliases.py")
py_follow = _py_aliases.make(PY_INERT)
# The one route for a command this gate would refuse: run under the installed no network wrapper,
# and the real path test that route and /nudge are both let through by (claude-config#3173).
NoNetworkRoute = load_lib("no_network_route", "no-network-route.py").make(HERE)
# The words written after a program the gate does not know, judged as a command (claude-config#3277).
UnknownProgram = load_lib("unknown_program", "unknown-program.py").make(judged_by_name, SH_REDIRECT)
# The command zsh runs behind one of its short forms, judged as a command (claude-config#4663).
ZshShortForms = load_lib("zsh_short_forms", "zsh-short-forms.py").make()
# A file, a module or a command that code given to python3 names in its own text (claude-config#3397).
PyFileRuns = load_lib("py_file_runs", "py-file-runs.py").make(py_nodes, SH_UNKNOWN_DIR)
# A script's own $0 and $1..., from the command that runs it (claude-config#3395).
ScriptParams = load_lib("script_params", "script-params.py").make(SHELLS, SH_REDIRECT, SH_UNKNOWN_DIR)
# What a sed filter or a git show of one file prints, where that is known exactly (claude-config#3395).
ExactOutput = load_lib("exact_output", "exact-output.py").make(SH_UNKNOWN_DIR, SYSTEM_BIN)
# One walk of a script's variables for every directory it is read from (claude-config#4328).
WALK_ONCE = load_lib("walk_once", "walk-once.py")
WalkOnce = WALK_ONCE.make(MAX_DEPTH, SH_UNKNOWN_DIR)
# The cache of the calls this gate allowed (claude-config#2918).
_cache = load_lib("judgement_cache", "judgement-cache.py")
# The scheduling priority the gate judges at, raised so a busy Mac keeps it on a performance core
# (claude-config#2918). QOS[0] is (gate_qos's state, the line saying the level the kernel gave it), set
# by main; None until then.
gate_qos = load_lib("gate_qos", "gate-qos.py")
raise_qos = gate_qos.raise_qos
QOS = [(None, "")]


def draft_advice(where, opening="Save it as a draft instead"):
    return (f"{opening}: call slack_send_message_draft {where}, then tell Dan where the draft is "
            "(the channel, or the person for a direct message, and the thread) and that nothing was sent. "
            f"Sessions never send or schedule a Slack message (Dan, 2026-11-05: \"it should only ever save as "
            f"draft in slack, never send directly\"; {ISSUE}). If he asked you to post it, still save the draft "
            "and tell him it is waiting in Slack's Drafts.")


def judge_tool(tool, tool_input):
    last = tool.rsplit("__", 1)[-1].lower()
    if last not in SEND_TOOLS:
        return None
    inp = tool_input if isinstance(tool_input, dict) else {}
    channel = inp.get("channel_id") or inp.get("channel")
    thread = inp.get("thread_ts")
    where = "with the same channel"
    if isinstance(channel, str) and channel:
        where += f" (channel_id {channel})"
    if isinstance(thread, str) and thread:
        where += f" and the same thread (thread_ts {thread})"
    return f"REFUSED: {tool} sends a Slack message. " + draft_advice(where)


class OutOfTime(BaseException):
    """Raised by Judge.late once the budget has passed (from tick, at the points the walk looks at
    the clock, and from the budget's timer, on whatever line the walk is on, claude-config#2571),
    carrying what the walk was doing, as the phrase out_of_time() puts after "while". A
    BaseException, so the `except Exception` around a
    script read as commands (script_body) and every other one in the walk lets it through to main()
    rather than reading it as a script that could not be parsed."""

    def __init__(self, doing):
        super().__init__(doing)
        self.doing = doing


class NulPath(BaseException):
    """Raised by Judge.resolve for a word holding a NUL byte, which names no file it can work out:
    bash drops the byte, zsh keeps it inside the word, and every program reads it as the end of the
    name, while os.path raises on it (claude-config#2892: two real commands crashed the gate in
    lstat). A BaseException, as OutOfTime is, so no `except ValueError` in the walk reads it as a
    file that is not there; main() refuses the call as one it could not check."""

    def __init__(self, word):
        super().__init__(word)
        self.word = word


NUL_WHY = ("it names a path holding a NUL byte, which bash drops, zsh keeps inside the word and every program "
           "reads as the end of the name, so which file it is cannot be worked out (claude-config#2892)")
HANDED_WHY = ("it hands a shell behind `builtin` commands the reader cannot read before they run (another "
              "program's output, or commands deeper than the reader follows), so whether it posts cannot be "
              "checked. Write the commands into the command itself, or hand the shell the file by name with "
              "no `builtin` in front (claude-config#4507)")


def handed_unread(sw, cmd, cwd):
    """Whether cmd hands a shell behind `builtin` a text that is in no record of the reading (the
    reader's handed_unread()). The walk judges what every shell it sees is handed, and reads more
    of it than the reader does (a file `cat` copies, a script on disk), so its answer stands for
    those. It takes `builtin` for the command's name and sees no shell behind it, where the reader
    does (`builtin command sh`). A reading that fails, or a first word that cannot be told, is not
    one that found none (L11)."""
    try:
        for rest, _made in sw.handed_unread(cmd, cwd):
            name = sw.first_word(rest)[0]
            if name is None or name.split("/")[-1] == "builtin":
                return True
        return False
    except Exception:
        return True


class UnsureComment(BaseException):
    """Raised by this run's reader (remember_readings) for a text holding a # that the reader took for
    a comment where it cannot be told whether the shell does (lib/shell-words.py word_starts):
    right after a closing parenthesis whose kind is not known or that bash and zsh read
    differently, and inside backquotes. The shell may run the rest of that line, which the reading
    left out, so a post written there was allowed (claude-config#3464). Where every shell keeps the
    # inside its word (after an escaped space or separator, right after the ) of a substitution, on
    a line a backslash joined to a word) the reader reads the rest of the line as the shell does
    and names nothing, unless that reading then cannot be read to its end, when the # is named and
    this is raised all the same (claude-config#3481). A BaseException, as NulPath is, so nothing in
    the walk reads it as a text that merely could not be read; main() refuses the call as one it
    could not check.

    Raised too for a heredoc the reader names there, by its <<, as one whose end it cannot vouch
    for (claude-config#3492): an unquoted one the shells do not close at the first line that is
    its marker, because a backslash joins that line to the one before, or close in different
    places, or never close, where every shell runs the substitutions in the rest of the text as
    its body and the reading took that rest for commands. heredoc says which of the two, a # or a
    heredoc, was named. opener says what about the heredoc's opener had it named, for the reason
    given: "joined" where its line ends in a backslash, which every shell joins to the next line,
    so that the end marker is not the word that line shows, "split" where its quoted marker holds
    a line break, which no line of a body can be, "dollar" where its marker holds a dollar quote,
    which shells read differently (claude-config#3566, #3600), and "" otherwise (review of #3495)."""

    def __init__(self, text, at, opener=""):
        super().__init__(at)
        start = text.rfind("\n", 0, at) + 1
        end = text.find("\n", at)
        self.line = text[start:len(text) if end < 0 else end].strip()[:120]
        self.heredoc = text.startswith("<<", at)
        self.opener = opener
        # A text with no line break: the reader names a heredoc there for the one line, quoted or
        # not, since no shell gives it a body (claude-config#3492), so the reason says that.
        self.one_line = "\n" not in text


def comment_why(line):
    return ("it holds a # the gate cannot tell from a comment, in the line `%s`: a shell can read a # "
            "inside a word where a closing parenthesis or a backslash stands right before it, or inside "
            "backquotes, and then runs the rest of that line, which the gate could not read for certain. "
            "Write that # in quotes, or put the comment on a line of its own (claude-config#3464)" % line)


def heredoc_why(line, one_line=False, opener=""):
    if one_line:
        return ("it opens a heredoc on the one line `%s`, and the gate cannot tell whether the commands "
                "after it on that line are its body or commands: typed on one line, no shell gives the "
                "heredoc a body and every one of them runs. Put the heredoc's body and its end marker on "
                "lines of their own after the line that opens it (claude-config#3492)" % line)
    # What a shell that keeps an unquoted heredoc open does with the rest of the text.
    keeps = ("A shell that keeps the heredoc open takes the rest of the text for its body: it runs every "
             "$( ) there, in single quotes or not, and feeds the rest to the heredoc's command, which the "
             "gate could not read for certain.")
    if opener == "joined":
        return ("it opens a heredoc the gate cannot find the end of, in the line `%s`: that line ends in a "
                "backslash before the heredoc's end marker is whole, and a shell joins it to the next "
                "line, so the end marker is the word the two lines make, which that backslash does not "
                "quote. %s Write the << and its whole end marker on one line (claude-config#3492)"
                % (line, keeps))
    if opener == "split":
        return ("it opens a heredoc the gate cannot find the end of, in the line `%s`: its end marker is "
                "quoted and holds a line break, and no line of the text can be that marker, so some shells "
                "never end the heredoc where others end it at the lines that spell the marker. A shell "
                "that keeps the heredoc open feeds the rest of the text to the heredoc's command, which "
                "the gate could not read for certain. Write the end marker as one word on the line that "
                "opens the heredoc (claude-config#3492)" % line)
    if opener == "dollar":
        return ("it opens a heredoc the gate cannot find the end of, in the line `%s`: its end marker holds "
                "a dollar quote ($'...' or $\"...\"), which shells read differently, so the heredoc ends at "
                "one line in bash and zsh and at another, or at none, in dash and the shells that read as it "
                "does. A shell that keeps the heredoc open feeds the rest of the text to the heredoc's "
                "command, which the gate could not read for certain. Write the end marker in plain single "
                "quotes (<<'EOF'), which every shell reads alike (claude-config#3566)" % line)
    return ("it opens a heredoc the gate cannot find the end of, in the line `%s`: the end marker is not "
            "quoted, and it either never stands on a line of its own or stands right after a line that "
            "ends in a backslash, which a shell joins to the marker's line, so that the heredoc does not "
            "end there or ends there in some shells only. %s End the heredoc with its marker alone on a "
            "line that follows no backslash, or quote the marker (<<'EOF') where nothing in the body is "
            "to be expanded (claude-config#3492)" % (line, keeps))


def budget_clock():
    """(clock, budget): the clock the walk is timed by and the budget it is held to. Real seconds
    (BUDGET_SECONDS on time.monotonic), except under a test run (HOOK_TESTS_RUNNING=1, the rule the
    merge helper's seams follow, claude-config#2428), where SLACK_GATE_TICK_BUDGET, a whole number,
    makes the clock count the gate's steps and the budget that many steps (L524), so a suite decides
    a case by how much the gate reads rather than by the Mac's load. Outside a test run that setting
    is ignored, so it cannot loosen or tighten the installed gate."""
    ticks = os.environ.get("SLACK_GATE_TICK_BUDGET", "")
    if os.environ.get("HOOK_TESTS_RUNNING") == "1" and ticks.isdigit() and int(ticks) > 0:
        count = [0]

        def step():
            count[0] += 1
            return count[0]
        return step, int(ticks)
    return time.monotonic, BUDGET_SECONDS


class Readings:
    """Which of the things a path may hold each run of the judgement reads it as (Judge.reading,
    claude-config#3878). A path that text the reader gave up on touched may hold what a later write
    puts there or what it held before, and no shell ever holds one after the other, so the gate
    never reads the two as one text, where a held file with no newline at its end would take the
    text after it as its own words. main() judges the call once for each, after the judgement
    that keeps nothing of such a text has allowed it, and refuses it when any of those runs
    refuses. The first run reads every such path as the write written last leaves it.

    A run is told what to read at each choice it meets, in order (forced), reads the first at
    every choice after those, and keeps what it read with how many there were to read (taken).
    another() sets the next run: the last choice with one left moves on, the choices before it
    stay. unsteady is set when a run meets fewer to choose from than the run before it did at the
    same place, which a gate that reads a call the same way twice never does."""

    def __init__(self):
        self.forced, self.taken, self.runs, self.unsteady = [], [], 1, False

    def choose(self, count):
        at = len(self.taken)
        pick = self.forced[at] if at < len(self.forced) else 0
        if pick >= count:
            pick, self.unsteady = 0, True
        self.taken.append((pick, count))
        return pick

    def another(self):
        taken = self.taken
        while taken and taken[-1][0] + 1 >= taken[-1][1]:
            taken.pop()
        if not taken:
            return False
        self.forced = [pick for pick, _ in taken[:-1]] + [taken[-1][0] + 1]
        self.taken = []
        self.runs += 1
        return True


class Judge(WrittenPaths, ProgramWrites, ProgramRuns, CodeLoaders, DataNames, ShWalkShapes, NoNetworkRoute,
            UnknownProgram, ZshShortForms, PyFileRuns, ScriptParams, ExactOutput, WalkOnce):
    def __init__(self, sw, readings=None, plain=False):
        self.sw = sw
        self.plain = plain
        self.rough_met = False
        self.readings = readings or Readings()
        self.read_as = {}
        self.walk_start()  # the walks of scripts' variables, kept for every directory (#4328)
        # The walk's clock and budget (budget_clock), the moment it started, and the script whose
        # commands are being judged (None for the command line itself), for the refusal late()
        # raises, from tick() and from the budget's timer (claude-config#2432, #2571).
        self.clock, self.budget = budget_clock()
        self.started = self.clock()
        self.walking = None
        self.overran = None  # the OutOfTime the budget's timer raised, if it fired (interrupt)
        nudge = os.path.join(os.path.dirname(HERE), "skills", "nudge", "nudge.py")
        self.nudge = os.path.realpath(nudge) if os.path.isfile(nudge) else None
        self.no_network = self.installed_wrapper()  # no-network-run.sh beside this file (#3173)
        self.acting = set()  # the real path of each script acts() is judging, so a cycle ends
        self.unfollowed = []  # each thing the walk could not follow or read (unfollow)
        self.from_strings = []  # the words said of each import found as text inside a string (in_string)
        self.string_missing = []  # each refusal over such an import that names a module nothing finds
        self.named_only = []  # each refusal for a file that only names an endpoint (name_only, #3410)
        self.py_ran = 0  # commands judged so far whose program is a python (py_seen_started)
        self.unseen = []  # each refusal for code the gate could not tell the command runs (unseen_run, #3600)
        # (the reason, the mod's folder) of a refused `bun test` the call's own line runs in a mod's
        # folder, for the sentence that names the command to run instead (mod_tests_seen, #3356).
        self.mod_tests = None
        # (the script, how many of its modules are read) while walk() is reading past
        # IMPORT_MAX_FILES, for late() to say how far it got (claude-config#2470); else None.
        self.past = None
        # Where the Python a command starts looks for an absolute import beyond the script's folder
        # (claude-config#2358): the command's PYTHONPATH (its own assignment, one exported earlier in
        # the line, or the session's), its directory, and the interpreter it names. record() sets it
        # for each command and puts the previous one back after.
        self.exported = None
        # The session's own PYTHONPATH, read once here, as record() uses it for every command.
        self.session_pythonpath = os.environ.get("PYTHONPATH", "")
        self.py_cmd = {"path": self.py_path(self.session_pythonpath, os.getcwd()),
                       "cwd": os.getcwd(), "interp": None}
        # The shell variables of the text line() is reading (claude-config#2449), and the script file
        # it is, as its BASH_SOURCE names it, which script() hands to the line() it calls.
        self.shell = self.shell_scope("", "", None)
        self.next_script = None
        # Its $0: the word that ran a script, or for a sourced file the $0 of the text that sources it (#2913).
        self.next_zero = None
        # Whether the next text line() reads is a file on disk (a script, a package.json script)
        # rather than text this call wrote itself (claude-config#2721; note_unreadable).
        self.next_on_disk = False
        # The shell that reads the next text line() reads, by name (None where it cannot be told), which
        # a file that text sources is read by (reading_shell, claude-config#2977).
        self.next_program = None
        # Where the next text line() reads is a package script with the words after its name added to
        # its end (package, claude-config#3143): (where those words start, what hands them, the words),
        # else None.
        self.next_handed = None
        # The package scripts whose commands are being read, innermost last (script_own), and the
        # workspace runs being followed (package_selected), both in lib/program-runs.py (#3251).
        self.pkg_scripts, self.pkg_selecting = [], set()
        # Whether the directory the next text line() reads starts in is certain (claude-config#2465):
        # a script run or sourced from inside a function starts wherever that function was called.
        self.next_cwd_known = True
        self.known_memo = {}
        self.binds_memo = {}  # {a sourced file's text: {name: whether it binds it}}, for sh_bound_in
        self.bound_marks = {}  # {(that text, the directory): its commands sh_bound_in stops at}
        # Whether the command being judged is one sh_placed wrote out (claude-config#2678), and the
        # script files found clean under such a command, each by the way it was read, with what was
        # exported once it had been (script).
        self.placing = False
        self.clean = {}
        self.rest_memo = {}  # {a command's text: the reader's command_rest of it}, for rest_of
        self.words_memo = {}  # {a command's text from its name on: its words}, for words_of
        self.indirect_memo = {}  # {a command's text: sh_indirect's answer for it}
        self.tokens_memo = {}  # {a text: its sh_tokens, as a tuple}
        # {id of a walk's result: (that result, the starts of its uncertain spans in order, the furthest
        # end of the spans up to each)}, for sh_cwd_at
        self.cwd_spans = {}
        self.struct_memo = {}  # {(a text, the directory it is read from): sh_struct of it}, for sh_struct_of
        self.redir_memo = {}  # {a command's text: its words and redirections}, for redirections
        self.inserts_memo = {}  # {what py_inserts reads: the folders it adds, in order}
        self.placed_memo = {}  # {a command's words: whether sh_placed works them out}
        self.value_memo = {}  # {(a word, the directory it is read in, the script): its value and the names asked}, for sh_value
        # The files and directories an earlier command of this call writes (claude-config#2525), by
        # real path: {file: [(kind, the path or the text, its name for a refusal)]}, kind "file",
        # "text" or "unknown" (text that cannot be worked out, claude-config#2721), and {directory:
        # (the directory it is copied from, its name)}. note_writes fills
        # them in the order the commands run; made_from reads them.
        self.made = {}
        self.made_dirs = {}
        # Those two hold each path as the write written last leaves it. Where that write may not
        # have happened as it is written (note_set), what else the path may hold: {file: [the
        # pieces of each other text]} and {directory: [(another directory it may be a copy of, its
        # name)]}. Each is a text or a folder of its own, read alone and never after another
        # (ways). And the paths a text the reader gave up on has touched, or that have since
        # taken from one: by real path, and as patterns where the word naming one cannot be
        # worked out (touched, claude-config#3878). With the switch off (plain) each is empty and
        # cannot be written: a write that reached one would raise, and the call would be refused
        # as one the gate could not judge, never read by a note the switch was to keep out.
        self.made_also = NO_NOTES if plain else {}
        self.made_dirs_kept = NO_NOTES if plain else {}
        self.rough_touched = frozenset() if plain else set()
        self.rough_touched_pats = () if plain else []
        # [(a pattern, what wrote it)] for files written where the path cannot be worked out
        # (claude-config#2721): every path it matches is unreadable from then on.
        self.made_unknown = []
        # The same for files another program may write (kind "maybe", claude-config#2772, read in
        # lib/program-writes.py): [(a pattern, the program)], and [(code it was given, the program)],
        # which may write any file the code names.
        self.made_maybe = []
        self.made_code = []
        # The curl config files (CURLRC_NAMES) a command has just written by name, for record() to
        # read once that command's writes are noted, and whether a text assigns a variable placing
        # curl's default config, worked out once for each text (claude-config#2893).
        self.curlrc_noted = set()
        self.curl_assign_memo = {}
        # The git commands that write tracked files they do not name, each the ref its files are read
        # from (note_git in lib/program-writes.py, claude-config#2827).
        self.made_git = []
        # The compilers run earlier in this call, each the outputs it builds and their sources
        # (note_build in lib/program-runs.py, claude-config#2844).
        self.made_built = []
        self.building = set()  # the sources script() is reading as a build's output, so a cycle ends
        # The modules a script on disk wrote by words it could not work out and then imported, by
        # the key raw_module gives each, and their text (lib/program-writes.py, claude-config#2854).
        self.raw_modules = {}
        # The remotes a git fetch earlier in this call fetched, "*" for all (note_fetch, #2844).
        self.git_fetched = set()

    @staticmethod
    def shell_scope(text, cwd, script, cwd_known=True):
        """A fresh record of one text's variables: each NAME=value command read so far (pending, its
        text and directory), the names exported, the offset in the text of the command being read
        (at), whether the directory the text starts in is certain, and what sh_walk finds certain
        about its variables, worked out the first time one is asked for. For note_writes
        (claude-config#2721), which line() sets per command: whether the command being read is fed,
        through a pipe, exactly the output of the one before it (piped), whether it is one of the
        text's own rather than a wrapper's (outer), the last such command as (its offset, its text)
        (last_cmd) and what it printed (last_out); and, set once by line(), whether the text is a
        file on disk rather than one this call wrote (on_disk)."""
        return {"text": text, "cwd": cwd, "script": script, "pending": {}, "exported": set(), "at": None,
                "cwd_known": cwd_known, "known": None, "piped": False, "outer": True, "last_out": None,
                "last_cmd": None, "on_disk": False, "positional": None, "zero": None}

    @staticmethod
    def py_path(value, d):
        """The directories a PYTHONPATH value names, made absolute against d. An entry that is
        expanded at run time ($PYTHONPATH) is the session's own, added once at the end."""
        out = []
        for p in value.split(os.pathsep):
            if not p or "$" in p:
                continue
            p = os.path.expanduser(p)
            out.append(os.path.normpath(p if os.path.isabs(p) else os.path.join(d or os.getcwd(), p)))
        if "$" in value:
            out += Judge.py_path(os.environ.get("PYTHONPATH", "").replace("$", ""), d)
        return out

    def tick(self, reading=None):
        """One step of the walk: each command judged (record, no argument) and each file about to be
        read whole (its path). Raises OutOfTime once the budget has passed, so the gate refuses with
        its own reason inside its timeout rather than being killed at it, saying which file it was
        about to read, or whose commands it was judging."""
        if self.walk_frames and not self.walk_frames[-1]["inside"]:
            self.dir_reads += 1  # a step a walk of variables counts itself is not one made again (#4328)
        if self.clock() - self.started <= self.budget:
            return
        self.late(reading)

    # What tick raises once the budget has passed: OutOfTime, saying what the walk was doing.
    # Where the walk was reading a script's modules past IMPORT_MAX_FILES (self.past), it adds how
    # many it had read, so a lint run too large to read in time is told from a busy Mac.
    def late(self, reading=None):
        far = ""
        if self.past:
            start, count = self.past
            far = (f", having read {count} of the modules {start} imports (past {IMPORT_MAX_FILES} the gate "
                   f"reads on, inside a repository, for as long as its time lasts, claude-config#2470)")
        if reading is not None:
            raise OutOfTime(f"about to read {self.sized(reading)}{far}")
        if self.walking is not None:
            raise OutOfTime(f"judging the commands in {self.sized(self.walking)}{far}")
        raise OutOfTime(f"judging the command line itself{far}")

    # On the real clock, have the budget interrupt the walk wherever it is (claude-config#2571).
    # tick looks at the clock only between commands and before each file, so the work inside one
    # file's walk was never timed: on 2026-11-09 one script's walk took 41 s of processor time
    # (#2569), the budget passed unseen, and Claude Code killed the hook with no reason given. A
    # timer set for the moment the budget passes raises the same OutOfTime from whatever line the
    # walk is on, in every loop there is rather than in the ones somebody remembered to time. The
    # step clock a test run counts by is left as it was: it has no moment to set a timer for.
    def watch(self):
        if self.clock is time.monotonic and hasattr(signal, "setitimer"):
            signal.signal(signal.SIGALRM, self.interrupt)
            signal.setitimer(signal.ITIMER_REAL, max(self.budget - (self.clock() - self.started), 0.001))

    # The timer's handler. It keeps what it raises (self.overran) as well as raising it, because an
    # exception raised from a timer lands on whatever line is running, and that can be code that
    # discards it (a finaliser, a library's own handler), after which the walk would carry on from
    # a step that never finished and could answer that nothing posts. main() refuses on what is
    # kept here whatever the walk went on to answer, so a walk the budget interrupted is never
    # allowed.
    def interrupt(self, signum, frame):
        try:
            self.late()
        except OutOfTime as e:
            self.overran = e
            raise

    # The walk is over: the timer is taken off, so it cannot raise in what main() does next.
    def unwatch(self):
        if self.clock is time.monotonic and hasattr(signal, "setitimer"):
            signal.setitimer(signal.ITIMER_REAL, 0)

    def again(self):
        """A fresh judge for the next run of one call's judgement (Readings), on this one's clock
        and budget: the time is the call's, however many times it is judged. Nothing one run
        noted or worked out reaches the next but which reading comes next. The judge it gives
        keeps what a text given up on leaves (never plain), whichever kind this one is."""
        nxt = Judge(self.sw, self.readings)
        nxt.clock, nxt.budget, nxt.started, nxt.overran = self.clock, self.budget, self.started, self.overran
        if self.clock is time.monotonic and hasattr(signal, "setitimer"):
            signal.signal(signal.SIGALRM, nxt.interrupt)
        return nxt

    def one_of_several(self):
        """For a refusal found in a run that read some path as other than the write written last
        leaves it: words saying so, since the reason then names what that path may still hold."""
        if not any(pick for pick, _ in self.readings.taken):
            return ""
        return (" (read as one of the things a path may hold after text this gate could not read as commands "
                "for certain touched it; each is judged alone)")

    @staticmethod
    def sized(path):
        """A path with its size, for the refusal; the path alone when its size cannot be read."""
        try:
            return f"{path} ({os.path.getsize(path)} bytes)"
        except OSError:
            return path

    def out_of_time(self, doing):
        """The refusal for a walk that ran past its budget: it says the gate ran out of time, what it
        was doing (OutOfTime.doing), and that this is no finding that the call posts (L11)."""
        spent = (f"{BUDGET_SECONDS} seconds" if self.budget == BUDGET_SECONDS and self.clock is time.monotonic
                 else f"its budget of {self.budget} step{'' if self.budget == 1 else 's'}")
        # Run at a level it could not raise, a busy Mac had it on its slower cores (claude-config#2918).
        # Said only where a refusal or an unrisen level was measured; a level never read back is said
        # to be unknown, not unraised (L11).
        state, line = QOS[0]
        slow = ""
        if state == gate_qos.NOT_RAISED:
            slow = (f" It could not raise its scheduling priority ({line.removeprefix('qos: not raised: ')}), "
                    f"so a busy Mac may have run it on its slower cores.")
        elif state == gate_qos.UNREAD:
            slow = (" It asked for a higher scheduling priority and was not refused, but its priority could "
                    "not be read back, so whether a busy Mac ran it on its slower cores is not known.")
        return (f"BLOCKED: slack-drafts-only-gate.sh ran out of time judging this call: it stopped after "
                f"{spent}, inside the time limit Claude Code gives it, while {doing}.{slow} Whether this "
                f"command sends a Slack message was not checked, and this is not a finding that it does "
                f"(claude-config#2432). Run it again once the Mac is less busy. If it is refused the same "
                f"way again, the gate is reading more than it can judge in time (a large file with no "
                f"extension handed to a script is read as a script): say so to Dan. To put a message in "
                f"Slack, call slack_send_message_draft instead.")

    def resolve(self, word, d):
        if "\0" in word:
            raise NulPath(word)  # never handed to os.path, which raises on it (claude-config#2892)
        p = os.path.expanduser(word)
        if not os.path.isabs(p):
            self.dir_reads += 1  # the directory decides which file this is (lib/walk-once.py)
            p = os.path.join(d or os.getcwd(), p)
        return p

    # A file a command writes is read as what it is written from (claude-config#2525). `cp post.txt
    # run.sh && bash run.sh` runs a file that is not on disk when the gate reads the command, so it was
    # nothing there to run, and the copy of a script that posts went through. Each command that copies,
    # moves, links or installs a file, or writes one by a redirection, tee or a download, is noted
    # (claude-config#2721 added every writer but the copiers, by the text written: printf, echo, a
    # here-string, a pipe; text that cannot be worked out refuses the file when it runs, unread)
    # as it is passed (note_writes, from record), in the order the commands run, and every read of a
    # file after it (is_file, content) reads what it was made from. A file already on disk that a
    # write replaces is read as well, after the new text: the write can fail, and with `;` the old
    # file then runs, so reading only the new text would let a refused script through. The file keeps
    # its own name, so its extension and #! still say how it runs.

    def made_from(self, path, depth=0):
        """What an earlier command of this call wrote path from, as [(kind, path or text, name)], or
        None when nothing did. A file under a directory copied earlier is the same file under the
        directory it was copied from, followed MADE_DEPTH copies deep. Where the path may hold
        more than one thing (made_ways), this is the one this run of the judgement reads it as
        (reading), and one too long to read whole is one the gate could not read (way_long)."""
        found = self.made_ways(path, depth)
        if len(found) == 1:
            return found[0]
        real = os.path.realpath(path)
        way = found[self.reading(("file", real), found)]
        if self.way_long(real, way):
            way = list(way or []) + [("unknown", None, WAY_LONG)]
        return way

    def noted(self):
        """Whether an earlier command of this call wrote a file or copied a directory by name."""
        return bool(self.made or self.made_dirs or self.made_also or self.made_dirs_kept)

    def noted_files(self):
        """The real path of each file an earlier command of this call wrote by name, every write
        taken to have happened as it is written."""
        return list(self.made)

    def noted_beside(self):
        """The real path of each file noted only as one that may be there (made_also and no note
        of its own, a copy noted beside). No shell may ever have made it, so a reader may judge
        it with whatever it judges without it and never in the place of any of that."""
        return [real for real in self.made_also if real not in self.made]

    def made_ways(self, path, depth=0):
        """Each thing made_from can give for path, as it gives it, the write written last first:
        each of ways() with what a write to a path that could not be worked out may add to it."""
        if not (self.noted() or self.made_unknown or self.made_maybe or self.made_code or self.made_git):
            return [None]
        if "\0" in path and not (self.noted() or self.made_unknown):
            # Names no file. Only code a program was given is noted, and before #2772 this returned
            # above, so a path os.path refuses passes as it did; with a write noted it raises, and the
            # wrapper refuses, as before (a replay crash, 2026-11-12).
            return [None]
        real = os.path.realpath(path)
        # A file written where the path could not be worked out may be this one (claude-config#2721),
        # and so may one another program writes under a folder or names in its code (#2772).
        guessed = [("unknown", None, label) for pat, label in self.made_unknown
                   if fnmatch.fnmatchcase(real, pat) or fnmatch.fnmatchcase(path, pat)]
        if self.made_maybe or self.made_code:
            guessed += self.program_guesses(path, real)
        if self.made_git:
            guessed += self.git_guesses(real)
        known = [self.made_from_known(real, depth)] if self.plain else self.ways(real, depth)
        return [(list(found or []) + guessed) if guessed else found for found in known]

    def made_from_known(self, real, depth):
        """What real holds from the writes noted by name with the switch off (plain), every write
        taken to have happened as it is written: the file's own note, else the same file under
        the directory that the nearest copied directory above it was copied from. One thing,
        where ways() gives each thing the path may hold."""
        if real in self.made:
            return self.made[real]
        head = real
        while self.made_dirs and depth < MADE_DEPTH:
            parent = os.path.dirname(head)
            if parent == head:
                break
            if parent in self.made_dirs:
                src_dir, label = self.made_dirs[parent]
                rel = os.path.relpath(real, parent)
                src = os.path.join(src_dir, rel)
                found = list(self.made_from(src, depth + 1) or [])
                if os.path.isfile(src) and not any(p[1] == src for p in found):
                    found.append(("file", src, os.path.join(label, rel)))
                return found or None
            head = parent
        return None

    @staticmethod
    def same_way(a, b):
        """Whether two of the things a path may hold are the same one; nothing noted is one thing."""
        return (a or []) == (b or [])

    def ways(self, real, depth=0):
        """The one reader of the notes (made, made_dirs, made_also, made_dirs_kept): each thing
        real may hold from the writes noted by name, as pieces [(kind, path or text, name)], or
        None where that is nothing. Each is a file of its own, read alone and never after another:
        a shell holds one of them, and a file with no newline at its end, or one longer than the
        gate reads, read in front of the next would take it as its own words or hide it
        (claude-config#3878).

        First what the write written last leaves, with every write taken to have happened as it
        is written: the file's own note, else the same file under the directory that the nearest
        copied directory above it was copied from last. Then what else it may hold: the same file
        under each other directory one above it may be a copy of, and each other text noted for
        the file itself (made_also). Past MAX_WAYS of them the last is one the gate could not
        read."""
        found, others = [self.made[real]] if real in self.made else [None], []
        # first: True until the reading above is found, False once it is and a directory further
        # up is still read on, None where no directory above is read (the file has its own note).
        head, first = real, (None if real in self.made else True)
        while first is not None and (self.made_dirs or self.made_dirs_kept) and depth < MADE_DEPTH:
            parent = os.path.dirname(head)
            if parent == head:
                break
            head = parent
            cames = self.dir_ways(parent)
            if cames == [None]:
                continue
            rel, under = os.path.relpath(real, parent), []
            for came in cames:
                if came is not None:
                    under += self.under_ways(came, rel, depth)
            if cames[0] is not None and first:
                found, under = under[:1], under[1:]
            others += under
            if cames[0] is not None:
                # A directory above this one is read on only where this one may be no copy at
                # all (None among them), and then as one more thing the file may hold.
                first = False if None in cames else None
        for way in others + self.made_also.get(real, []):
            if not any(self.same_way(way, known) for known in found):
                found.append(way)
        if len(found) > MAX_WAYS:
            found = found[:MAX_WAYS - 1] + [[("unknown", None, WAYS_PAST)]]
        return found

    def under_ways(self, came, rel, depth):
        """ways() for the file rel under a directory copied from came, (a directory, its name):
        each thing the same file under that directory may hold, with the file on disk there."""
        src_dir, label = came
        src = os.path.join(src_dir, rel)
        out = []
        for way in self.made_ways(src, depth + 1):
            under = list(way or [])
            if os.path.isfile(src) and not any(p[1] == src for p in under):
                under.append(("file", src, os.path.join(label, rel)))
            out.append(under or None)
        return out

    def reading(self, key, found):
        """Which of found, the things a path may hold, this run of the judgement reads it as:
        the same one for as long as they are the same things, the first until Readings says
        another."""
        key = (key, repr(found))
        if key not in self.read_as:
            self.read_as[key] = self.readings.choose(len(found))
        return self.read_as[key]

    def way_long(self, real, way):
        """Whether way, one of several things real may hold, is longer than the gate reads of a
        file (MAX_FILE). Read to that length, whatever came after the cut would be judged by
        nothing, so it is one the gate could not read."""
        try:
            parts = self.parts_of(real, way, MAX_FILE + 1, None)
        except OSError:
            return False  # not there to read: content() raises the same to whoever reads it
        return sum(len(data) for _, data in parts) > MAX_FILE

    def dir_ways(self, real):
        """The one reader of the directory notes: each (directory, its name) real may be a copy
        of from the copies noted by name, None for no copy at all. First the copy written last
        (made_dirs), then each other it may be (made_dirs_kept). With the switch off (plain) the
        copy written last is the one thing it is."""
        found = [self.made_dirs.get(real)]
        if self.plain:
            return found
        for came in self.made_dirs_kept.get(real, ()):
            if came not in found:
                found.append(came)
        return found

    def dir_from(self, real):
        """(The directory, its name) this run reads real as copied from by an earlier command, or
        None: of dir_ways, the one this run of the judgement reads (reading)."""
        found = self.dir_ways(real)
        return found[self.reading(("dir", real), found)] if len(found) > 1 else found[0]

    def dir_noted(self, real):
        """Whether this run reads real as a directory an earlier command copied."""
        if None not in self.dir_ways(real):
            return True  # a copy whichever it is read as
        return self.dir_from(real) is not None

    def is_file(self, path):
        """Whether path is a file to read: on disk, or made by an earlier command of this call."""
        got = os.path.isfile(path) or bool(self.made_from(path)) or bool(self.made_built and self.built_from(path))
        if self.walk_frames:
            self.walk_note("files", (path, got))  # asked again before the walk is given again (#4328)
        return got

    @staticmethod
    def binary(data):
        """Whether bash refuses data as a script, "cannot execute binary file": a NUL in its first
        line, within the 80 bytes bash samples (bash's check_binary_file; measured 2026-11-14 with
        /bin/bash 3.2 and /bin/sh, both of which run a NUL on a later line with the byte dropped).
        A program (/usr/bin/true, /bin/bash) is binary from its first bytes (claude-config#2892)."""
        return b"\0" in data[:80].split(b"\n", 1)[0]

    def content(self, path, limit=MAX_FILE, part=None):
        """The bytes a read of path finds: what an earlier command of this call made it from, then the
        file on disk, if there is one, that the write replaces; the file on disk alone otherwise.
        Raises OSError as open() does for a file nothing made. part "text" leaves out each of those
        that is binary (Judge.binary), and "binary" gives only those, for script_body to read the
        rest as commands and search these for an endpoint (claude-config#2892)."""
        return b"".join(data for _, data in self.content_parts(path, limit, part))[:limit]

    def content_parts(self, path, limit=MAX_FILE, part=None):
        """content()'s bytes as the parts it joins, in order, each (what the part was made from as a
        refusal names it, its bytes): the name is None for the file as it is on disk, read alone,
        among what an earlier command made it from (code that names the file it writes) or after
        that, and for the newline put before it then. For
        line_place, which says which of them holds a line of the joined text (claude-config#3278)."""
        return self.parts_of(path, self.made_from(path), limit, part)

    def parts_of(self, path, pieces, limit, part):
        """content_parts for a path made from pieces, as made_from gives them."""

        def wanted(data):
            return part is None or (part == "binary") == self.binary(data)

        if not pieces:
            with open(path, "rb") as f:
                data = f.read(limit)
            return [(None, data if wanted(data) else b"")]
        real = os.path.realpath(path)
        made = []
        for kind, value, label in pieces:
            if kind in ("unknown", "maybe", "code"):
                continue  # nothing to read: script() refuses a file holding one (unread, code_names)
            if kind == "text":
                data = value.encode("utf-8", "replace")
                if wanted(data):
                    made.append((label, data))
                continue
            try:
                with open(value, "rb") as f:
                    data = f.read(limit)
            except OSError:
                continue  # unreadable to us is unreadable to the copy that would read it
            if wanted(data):
                # None for the file itself, where the code that writes it names it.
                made.append((None if os.path.realpath(value) == real else label, data))
        if os.path.isfile(real) and not any(p[0] == "file" and p[1] == real for p in pieces):
            try:
                with open(real, "rb") as f:
                    data = f.read(limit)
                if wanted(data):
                    made += [(None, b"\n"), (None, data)]
            except OSError:
                pass
        return made

    def line_place(self, ctx, at):
        """Where offset at of the script text in ctx is, as a refusal says it: "line N" of the file
        as it is on disk, or, where an earlier command of this call made the script from other files
        or text (content()), "line N of <what it is made from>, which the script is made from earlier
        in this command" (claude-config#3278). The text of such a script is everything it may hold,
        joined, so a line's number in the joined text is a line of no file: a call that edited a hook
        and claude-sync by one python3 heredoc and then ran the hook's suite was refused for line 80
        of the hook, which is line 80 of claude-sync. Only the words change, never what is refused.

        Lines are counted in bytes, where a newline is the same count as in the text read. The plain
        number in the joined text, as before, where the parts cannot be told apart: the script being
        read is not the one ctx holds the text of, or the line runs over two parts."""
        n = ctx["text"].count("\n", 0, at) + 1
        try:
            parts = self.content_parts(os.path.realpath(self.walking)) if ctx.get("script") and self.walking else []
        except (OSError, ValueError):
            parts = []
        if len(parts) < 2 or b"".join(data for _, data in parts)[:MAX_FILE].decode("utf-8", "replace") != ctx["text"]:
            return f"line {n}"
        first, ended = 1, True  # the line the part starts on, and whether the part before it ended its line
        for i, (label, data) in enumerate(parts):
            last, ends = first + data.count(b"\n"), data.endswith(b"\n")
            if data and first <= n <= last and (n < last or not ends):
                if (n == first and not ended) or (n == last and i < len(parts) - 1):
                    break  # a line that starts in one part and ends in another
                k = n - first + 1
                return f"line {k} of {label}, which the script is made from earlier in this command" if label \
                    else f"line {k} as it is on disk"
            if data:
                first, ended = last, ends
        return f"line {n}"

    def unread(self, path, with_maybe=True, skip=None):
        """For a file written earlier in this command with text that cannot be worked out
        (claude-config#2721), why it cannot be judged; None for any other file. with_maybe False
        leaves out a file a program only may have written (lib/program-writes.py), and skip one only
        the program it names may have written: a compiler naming the source it reads (#2844)."""
        names, maybe, found = [], [], False
        for kind, _, label in self.made_from(path) or ():
            if kind == "unknown":
                found = True
                # "" is a word of a script read as commands, not a command this call ran (#2793).
                if label and label not in names:
                    names.append(label)
            elif kind == "maybe" and with_maybe and label not in maybe and label != skip:
                maybe.append(label)
        # Each through unfollow: the gate could not read the file, which is no finding that it posts, so
        # main() says the check could not be made and leaves out the draft advice (#2922, #2910).
        if found and not names:
            return self.unfollow("is written earlier in this command, but what wrote it could not be told, so "
                                 "what it holds cannot be read, and whether it posts cannot be checked")
        if names:
            listed = names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]
            return self.unfollow(f"is written earlier in this command by {listed}, so what it holds cannot be "
                                 f"read, and whether it posts cannot be checked")
        if not maybe:
            return None
        # A program that names the file, or unpacks into its folder, may have written it (#2772).
        listed = maybe[0] if len(maybe) == 1 else ", ".join(maybe[:-1]) + " and " + maybe[-1]
        return self.unfollow(f"may be written earlier in this command by {listed}, in a way this gate does not "
                             f"follow, so what it holds cannot be read, and whether it posts cannot be checked")

    def made_note(self, path, word):
        """For a refusal: which files (or heredoc) word was made from, or None when it was not made."""
        names = []
        for kind, _, label in self.made_from(path) or ():
            if kind in ("unknown", "maybe"):
                continue
            if label and label not in names:
                names.append(label)
        if not names:
            return None
        listed = names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]
        holds = "that holds" if len(names) == 1 else "those hold"
        return f"{word} is made from {listed} earlier in this command, and was judged by what {holds}"

    def note_writes(self, d, text, whole):
        """Note the files this command writes, for a later command that runs one: cp, mv, install, ln
        and link (COPIERS) by their sources (claude-config#2525), and every file a redirection, tee or
        a download writes by the text written into it (claude-config#2721). That text is worked out
        where it can be exactly: printf and echo with literal words, cat of files, a heredoc or a
        here-string, and tee or cat fed by one of those through a pipe. Anything else, the output of
        any other program, a download, or a word built from a variable or a substitution the resolver
        cannot work out, is noted as unreadable, and a file that is run with an unreadable piece is
        refused (script). A path that cannot be worked out is noted as patterns (unknown_patterns, in
        lib/written-paths.py), and every file they can match is unreadable from there on.

        Also keeps what this command prints, for a tee or cat the next command of a pipeline feeds
        (shell "last_out"), from the commands the line reads itself, not a wrapper's."""
        args, redirs, odd = self.redirections(text)
        # A word with nothing for sh_value to work out is its own value, which most words are: asked
        # here, the call for it is not made for every word of every command (claude-config#5387).
        vals = [self.sh_value(a, d) if SH_VALUE_SPECIAL.search(a) else a for a in args]
        name = os.path.basename(vals[0]) if vals and vals[0] is not None else None
        while name in ("builtin", "command") and len(vals) > 1 and not (args[1].startswith("-")):
            args, vals = args[1:], vals[1:]
            name = os.path.basename(vals[0]) if vals[0] is not None else None
        stdin = self.stdin_of(d, text, whole, redirs)
        label = name or "a command"
        if name in ROUGH_REMAKERS and self.read_roughly():
            for a, v in zip(args[1:], vals[1:]):
                if v is None or not v.startswith("-"):
                    self.note_touched(a, v, d)
        if odd or name is None:
            out = None
        elif name in COPIERS:
            if any(v is None for v in vals):
                # Which word is the target, and what it is copied from, cannot be told: every word
                # naming a file may be either, so each is unreadable from here on. A word worked out
                # that cannot be the target is only copied from, which leaves it as it was (#2683).
                taken = []
                for i, (a, v) in enumerate(zip(args[1:], vals[1:]), 1):
                    if v is not None and not v.startswith("-") and not self.copy_target_may_be(name, args, vals, i):
                        taken.append((a, v))
                        continue
                    if v is None or not v.startswith("-"):
                        self.note_unreadable(a, v, d, f"{name}, from a word that cannot be worked out",
                                             copier=True)
                # Unless mv took it: in text the reader gave up on it may be gone now, as in
                # note_copy, and is touched after the targets are noted (claude-config#3878).
                if name in ("mv", "gmv") and taken and self.read_roughly():
                    for a, v in taken:
                        self.note_touched(a, v, d)
            else:
                self.note_copy(name, vals[1:], d)
            # Believed only of the system's own program (lib/exact-output.py, claude-config#3440).
            self.copy_believed(name, args, vals, d, text)
            out = []
        elif name in SH_PRINTERS:
            out = self.believed(self.sh_prints(name, args, vals, d, stdin), vals[0], name, text)
        elif name in ("tee", "gtee"):
            append = any(v and re.fullmatch(r"-[a-zA-Z]*a[a-zA-Z]*", v) for v in vals[1:]) or "--append" in vals[1:]
            stdin = self.believed(stdin, vals[0], name, text)
            for a, v in zip(args[1:], vals[1:]):
                if v is not None and (v == "-" or v.startswith("-")):
                    continue
                self.note_output(a, v, d, stdin, "tee", append)
            out = stdin
        else:
            for a, v in self.downloads(name, args, vals):
                self.note_unreadable(a, v, d, f"{name}, which downloads it")
            # Any other program, by the files it names or unpacks (lib/program-writes.py, #2772).
            out = self.note_program(name, args, vals, d, stdin)
            if out is None:
                # What a sed filter or a git show of one file prints, where that is known exactly
                # (lib/exact-output.py, claude-config#3395).
                out = self.exact_output(name, vals, d, stdin, text)
        if out is None:
            out = [("unknown", None, label)]
        files = []  # (raw target, its value, whether it takes the output, appending)
        for op, target in redirs:
            m = re.fullmatch(r"(\d*|&)(>>|>\||>&|>)", op)
            if not m or target is None:
                continue
            fd, kind = m.group(1), m.group(2)
            if kind == ">&" and (fd not in ("", "1") or re.fullmatch(r"\d+|-", self.sh_value(target, d) or "")):
                continue  # a descriptor copied (2>&1, >&2), not a file
            files.append((target, self.sh_value(target, d), fd in ("", "1", "&") or kind == ">&", kind == ">>"))
        # Of several redirections of the output, the shell writes it to the last; each earlier one
        # is only opened, emptied unless appended to (lessons review at 4949370: `> decoy > run.sh`).
        last = max((k for k, f in enumerate(files) if f[2]), default=None)
        for k, (target, v, takes, append) in enumerate(files):
            if k == last:
                if v is None and self.shell.get("on_disk"):
                    self.note_raw_write(target, out, append)  # a module it then imports (#2854)
                self.note_output(target, v, d, out, label, append, redirect=True)
            elif takes:
                self.note_output(target, v, d, [], label, append, redirect=True)
            else:
                self.note_unreadable(target, v, d, f"{label}'s errors", redirect=True)
        if last is not None:
            out = []
        if self.shell.get("outer", True):
            self.shell["last_out"] = out

    def sh_prints(self, name, args, vals, d, stdin):
        """What printf, echo or cat (SH_PRINTERS) prints, as pieces, or None where a word of it
        cannot be worked out, or for any other program: the text of literal words, the files cat
        names, and for cat with no file or with `-` what it reads on its input (stdin, None where
        that is not known). It notes nothing, so it is asked of the command being read
        (note_writes) and of one that feeds another through what is written around it (sh_printed
        in lib/sh-walk-shapes.py, claude-config#3229)."""
        if name in ("printf", "gprintf"):
            return self.text_piece(printf_text(vals[1:]), "printf's text")
        if name in ("echo", "gecho"):
            return self.text_piece(echo_text(vals[1:]), "echo's text")
        if name not in ("cat", "gcat"):
            return None
        operands = [(a, v) for a, v in zip(args[1:], vals[1:]) if v is None or v == "-" or not v.startswith("-")]
        out = []
        for a, v in operands or [("-", "-")]:
            if v == "-":
                if stdin is None:
                    return None
                out += stdin
            elif v is None:
                return None
            else:
                out += self.pieces_of(v, d)
        return out

    def written_redirs(self, text):
        """(the words, the redirections as (operator, target or None)) of one command's text read
        as it is written, past only the words that open a compound command. redirections() reads
        from the command's name on, so it is given none of the redirections written before the
        name (`< post.sh bash`, which the shell reads as `bash < post.sh`), none of a text that is
        only redirections (what follows a subshell's closing parenthesis), and none after exec,
        which the shared reader reads through to the command it runs (claude-config#3229)."""
        toks = self.sh_tokens(self.sh_strip_openers(text))
        words, redirs, k = [], [], 0
        while k < len(toks):
            kind, t = toks[k]
            if kind == "op" and SH_REDIRECT.fullmatch(t):
                target = toks[k + 1][1] if k + 1 < len(toks) and toks[k + 1][0] == "word" else None
                redirs.append((t, target))
                k += 2 if target is not None else 1
                continue
            if kind == "word":
                words.append(t)
            k += 1
        return words, redirs

    def input_redirs(self, text):
        """The redirections of one command's text that give it its input, as (operator, target),
        wherever in it they are written (written_redirs): `3< clean.sh` opens another descriptor,
        and leaves the input as it was (lessons review at c6111a2)."""
        return [(op, t) for op, t in self.written_redirs(text)[1] if SH_INPUT_OP.fullmatch(op)]

    def redirections(self, text):
        """(its words as written, its redirections as (operator, target or None), whether it holds an
        operator that is neither, such as a process substitution) for one command. Worked out once
        for each text, which is all it depends on, and each caller is given lists of its own: a
        suite repeats many of its commands word for word (claude-config#2918)."""
        got = self.redir_memo.get(text)
        if got is None:
            args, redirs, odd = self.redirections_read(text)
            got = self.redir_memo[text] = (tuple(args), tuple(redirs), odd)
        return list(got[0]), list(got[1]), got[2]

    def redirections_read(self, text):
        """redirections, read afresh."""
        rest, _ = self.sw.command_rest(text)
        toks = self.sh_tokens(self.sh_strip_openers(rest))
        args, redirs, odd, k = [], [], False, 0
        while k < len(toks):
            kind, t = toks[k]
            if kind == "op" and SH_REDIRECT.fullmatch(t):
                target = toks[k + 1][1] if k + 1 < len(toks) and toks[k + 1][0] == "word" else None
                redirs.append((t, target))
                k += 2 if target is not None else 1
                continue
            if kind == "op":
                odd = True  # a process substitution or the like: what it prints is not worked out
            else:
                args.append(t)
            k += 1
        return args, redirs, odd

    def sh_value(self, raw, d):
        """The value of one raw shell word as the command gets it, or None where it is not certain: a
        leading ~ is the session's HOME, and the rest is sh_word's reading."""
        if raw == "~" or raw.startswith("~/"):
            home = os.environ.get("HOME")
            if not home:
                return None
            raw = "'" + home.replace("'", "'\\''") + "'" + raw[1:]
        if not SH_VALUE_SPECIAL.search(raw):
            return raw
        cwd, script = self.sh_cwd(d), self.shell["script"]
        if "$(" in raw:
            # A substitution is worked out from the disk and the directory as well, so it is read afresh.
            v, splits = self.sh_word(raw, cwd, self.sh_source_var, script, False)
            return None if splits else v
        # Every other word's value is sh_word's reading of its text and of the variables it asks for,
        # in the order it asks: kept with what each name was, and used again only where each still is.
        # A text read again (a function body at each call, a file sourced from many places) asks the
        # same of the same words (claude-config#5387).
        key = (raw, cwd, script)
        kept = self.value_memo.get(key)
        if kept is not None:
            value, asked = kept
            for name, was in asked:
                if self.sh_source_var(name) != was:
                    break
            else:
                return value
        asked = []

        def var(name):
            got = self.sh_source_var(name)
            asked.append((name, got))
            return got
        v, splits = self.sh_word(raw, cwd, var, script, False)
        value = None if splits else v
        self.value_memo[key] = (value, tuple(asked))
        return value

    @staticmethod
    def text_piece(text, label):
        return None if text is None else [("text", text, label)]

    def stdin_of(self, d, text, whole, redirs, own=True):
        """What this command reads on its input, as pieces, or None where that is not known: a heredoc,
        a here-string or a file it is given, else what the command before it in a pipeline printed
        where line() found that certain (piped), else not known. own=False asks it of a command
        other than the one being read, whose pipe line() says nothing about (claude-config#3229)."""
        stdin = self.shell.get("last_out") if own and self.shell.get("piped") else None
        for op, target in redirs:
            kind = re.sub(r"^\d+", "", op)
            if kind == "<<<":
                v = self.sh_value(target, d) if target is not None else None
                # A here string of one file's text (`<<< "$(cat post.sh)"`, `<<< $(<post.sh)`) is
                # that file (claude-config#2887), read as text handed to eval is (text_of_file, #3020).
                found = self.text_of_file(target, d) if v is None else None
                stdin = found if found is not None else \
                    self.text_piece(None if v is None else v + "\n", "a here-string")
            elif kind in ("<<", "<<-"):
                body, is_body = self.fed(text, whole)
                quoted = target is not None and re.search(r"['\"\\]", target)
                if not is_body or (not quoted and re.search(r"[$`\\]", body)):
                    stdin = None  # a body the shell expands: not worked out here
                else:
                    stdin = [("text", body + "\n", "a heredoc")]
            elif kind in ("<", "<>"):
                v = self.sh_value(target, d) if target is not None else None
                stdin = None if v is None else self.pieces_of(v, d)
            elif kind == "<&":
                stdin = None
        return stdin

    def fed_pieces(self, d, text, whole):
        """What one command reads on its input, as stdin_of gives it, with an unreadable piece where
        that is not known; False where a heredoc feeds it, which the caller reads where the command
        is (fed), or where nothing does (no pipe before it, no file or here string given) and it is
        not inside a process substitution. Inside one with no pipe or file of its own it reads what
        feeds the substitution or the command around it, and the answer is one unreadable piece
        labelled PROC_FEED (claude-config#3213). Anywhere else with none of its own it reads what
        the text around it hands it, a pipe into the group, loop, subshell, substitution or string
        it is in, or a file that is given (held_input in lib/sh-walk-shapes.py, claude-config#3229):
        those pieces, read as its own would be."""
        # Only a redirection of the input itself (input_redirs).
        redirs = self.input_redirs(text)
        ins = [op.lstrip("0") for op, _ in redirs]
        fed = ins or self.shell.get("after_pipe")
        if any(op in ("<<", "<<-") for op in ins):
            return False
        if not fed:
            # Inside a process substitution with no pipe or file of its own it reads what feeds the
            # substitution, or the command around it, which is not worked out (claude-config#3213).
            if self.shell.get("in_proc"):
                return [("unknown", None, PROC_FEED)]
            held = self.held_input(whole)
            return False if held is None else held
        pieces = self.stdin_of(d, text, whole, redirs)
        return [("unknown", None, "")] if pieces is None else pieces

    def fed_reason(self, name, pieces, read_file, read_text, unread=None):
        """The reason what a program reads on its input posts, or None (claude-config#2887): each piece
        read as the same text handed by name is, a file by read_file(path, its word) and text by
        read_text(text). Code a program was given to write it names what it names, as script() reads
        it. A piece whose text cannot be worked out, what any program the gate does not read prints
        (a download, say) or a file it may have written, is refused: the gate cannot see what it holds.
        unread(where it came from) words that refusal for text read another way than on the input."""
        for kind, value, label in pieces:
            if kind == "file":
                reason = read_file(value, label or value)
            elif kind == "text":
                reason = read_text(value)
            elif kind == "code":
                hit = MARKER.search(value or "")
                reason = f"{name} reads {label}, which names {hit.group(0)}" if hit else None
            elif self.shell.get("on_disk") and label != PROC_FEED:
                # In a script on disk, what cannot be worked out is the assembled-from-pieces case
                # note_unreadable leaves alone; what such a script does with a file it is handed is
                # judged where it is handed one (sh_stdin_acts). Not what feeds a process
                # substitution, which no reading here follows, on disk or typed (claude-config#3213).
                continue
            elif unread:
                reason = self.unfollow(unread(f", which comes from {label}" if label else ""))
            else:
                came = f", which comes from {label}," if label else ""
                reason = self.unfollow(f"{name} reads its input{came} and what that holds cannot be read, so "
                                       "whether it posts cannot be checked. Hand it the file by name, or "
                                       "write the text into the command")
            if reason:
                return reason
        return None

    def input_code(self, name, d, text, whole, depth, shell_hint, lang):
        """The reason the code a shell or an interpreter reads on its input posts, or None
        (claude-config#2887): `cat post.sh | sh`, `cat x.py | python3`, `bash <<< "$(cat post.sh)"`
        each ran the file's text unread. A file is read as the script it is when handed by name, and
        text as the commands or code it is (a heredoc's, as before, where the command is)."""
        pieces = self.fed_pieces(d, text, whole)
        return None if pieces is False else self.pieces_reason(name, pieces, d, depth, shell_hint, lang)

    def input_script(self, name, d, text, whole, depth, lang, here, fed_by):
        """The reason the script an interpreter reads from its input posts, or None: the text that
        feeds it by the endpoint it names, a file or text fed to it as the code it is (input_code),
        and the imports of a heredoc's body, which for Python is read as code given by -c is
        (lib/py-file-runs.py, claude-config#3397). The one reading of an interpreter's input as its
        script: of one given no script at all, and of one that goes on to run its input after the
        script or the code it was given (python3 -i, node -i, perl -d; claude-config#3600)."""
        fed, is_body = self.fed(fed_by, whole)
        hit = MARKER.search(fed)
        if hit:
            return f"{name} runs a script from its input that names {hit.group(0)}"
        reason = self.input_code(name, d, text, whole, depth, False, lang)
        if reason:
            return reason
        reason = self.imports(f"the script {name} reads from its input", None, here, fed, lang) if lang else None
        if lang == "py" and is_body and not reason:
            reason = self.py_fed_runs(f"the code {name} reads from its input", fed, here, d, depth, fed_by)
        return reason

    def nothing_fed(self, text, whole, fed_by):
        """Whether nothing the line writes can reach this command's input (claude-config#3600):
        what is around it hands it no pipe or file (held_input), it is not after a pipe or inside
        a process substitution, and neither it nor the line it is in holds an input redirection,
        a pipe, a process substitution, a coprocess or anything else SH_MAY_FEED lists. The line is then
        not what a program that goes on to run its input is fed (fed), so an endpoint the line
        only mentions, in a comment or in another command, is no script that program runs. Any
        doubt answers no, and the line is read as what feeds it, as it was: so does a line of
        a script on disk, whose commands read what the command that runs the script is fed."""
        if self.sh_in_script() or self.shell.get("after_pipe") or self.shell.get("in_proc") \
                or self.held_input(whole) is not None:
            return False
        line = "\n".join((text, whole, fed_by))
        bare = SH_WORD_QUOTING.sub("", line)
        if SH_MAY_FEED.search(line) or SH_FEED_NAME.search(bare):
            return False
        # An operator that shows only with the quoting taken out is real where the shell joins a
        # backslash and line break, or where a word on the line makes it read the text again.
        return not (SH_MAY_FEED.search(bare)
                    and (SH_MAY_FEED.search(line.replace("\\\n", "")) or SH_READS_AGAIN.search(bare)))

    def pieces_reason(self, name, pieces, d, depth, shell_hint, lang, file_how="runs what it reads on its input",
                      text_how="runs commands from its input", unread=None):
        """The reason pieces of code name runs post, or None: input_code's reading, which text handed
        to eval or a shell's -c shares (handed_text_reason, claude-config#3020) with its own wording
        (file_how, text_how, and unread for a piece that cannot be read, as fed_reason takes it)."""
        def read_file(path, word):
            reason = self.script(path, d, depth, shell_hint, lang, f"the script {word}")
            return f"{name} {file_how}: {reason}" if reason else None

        def read_text(body):
            hit = MARKER.search(body)
            if shell_hint and depth < MAX_DEPTH:
                try:
                    inner = self.line(body, d, depth + 1, body)
                except self.sw.Unreadable:
                    inner = f"it names {hit.group(0)}" if hit else None
                return f"{name} {text_how}, one of which posts: {inner}" if inner else None
            if hit:
                return f"{name} runs a script from its input that names {hit.group(0)}" if unread is None else \
                    f"{name} {text_how}, which names {hit.group(0)}"
            here = os.path.abspath(d or os.getcwd())
            reason = self.imports(f"the script {name} reads from its input", None, here, body, lang) if lang else None
            if lang == "py" and not reason:
                # Code the command writes out and feeds python3 (a here string, echo into a pipe),
                # read as code given by -c is (lib/py-file-runs.py, claude-config#3397).
                reason = self.py_file_runs(f"the code {name} reads from its input", body, here, d, depth)
            return reason

        return self.fed_reason(name, pieces, read_file, read_text, unread)

    def split_here(self, name, operand, d, text, whole, depth, shell_hint, lang):
        """input_code for a here string the shared reader split into words (`sh <<< $(cat post.sh)`
        reads as the operand `post.sh)`), where the operand names no file: the program has no script
        there and reads the here string (claude-config#2887)."""
        if "<<<" not in text or self.is_file(self.resolve(operand, d)):
            return None
        return self.input_code(name, d, text, whole, depth, shell_hint, lang)

    def curl_config(self, name, words, d, text, whole):
        """The reason a config file curl reads (-K, --config) describes a post, or None
        (claude-config#2887): its lines are curl's options, so one naming a posting endpoint posts as
        the same words on the command line do. `-K -` reads it from the input."""
        configs, k = [], 1
        while k < len(words):
            w = words[k]
            k += 1
            if w == "--":
                break
            if w == "--config":
                configs.append(words[k] if k < len(words) else "")
                k += 1
            elif w.startswith("--config="):
                configs.append(w[len("--config="):])
            elif w.startswith("-") and not w.startswith("--"):
                # A cluster of short options: the first that takes a value takes the rest of the word,
                # or the next word (`-sK file`, `-Kfile`, `-d -K` sends the text -K).
                for i, c in enumerate(w[1:], 2):
                    if c in CURL_VALUED:
                        value = w[i:] or (words[k] if k < len(words) else "")
                        k += 0 if w[i:] else 1
                        if c == "K":
                            configs.append(value)
                        break
        # And the default config, which curl reads unless -q or --disable is its very first word
        # (curl compares them without case): one written there earlier makes a plain curl post
        # (claude-config#2893).
        if not (len(words) > 1 and words[1].lower() in ("-q", "--disable")):
            for path, var in self.curl_defaults(text, whole, d):
                if path is None:
                    return self.unfollow(f"{name} reads a default config file from where {var} points, which this "
                                         f"command sets to a value the gate cannot work out, so whether that file "
                                         f"names an endpoint cannot be checked. Make -q curl's first word to skip it")
                configs.append(path)

        def read_file(path, word):
            try:
                hit = MARKER.search(self.content(path).decode("utf-8", "replace"))
            except OSError:
                return None  # unreadable to us is unreadable to curl
            return f"{name} reads its request from the config file {word}, which names {hit.group(0)}" if hit else None

        def read_text(body):
            hit = MARKER.search(body)
            return f"{name} reads its request from its input, which names {hit.group(0)}" if hit else None

        for value in configs:
            if value == "-":
                body, is_body = self.fed(text, whole)
                pieces = [("text", body, "a heredoc")] if is_body else self.fed_pieces(d, text, whole)
                if pieces is False:
                    continue
            else:
                unread = self.unread(self.resolve(value, d)) if value else None
                if unread:
                    return f"{name} reads its request from the config file {value}, which {unread}"
                pieces = [("file", self.resolve(value, d), value)] if value and self.is_file(self.resolve(value, d)) else []
            reason = self.fed_reason(name, pieces, read_file, read_text)
            if reason:
                return reason
        return None

    def curl_defaults(self, text, whole, d):
        """The default config files curl may read for the command text, as (path, None), or a single
        (None, the variable) where a variable that places them is set by this command to a value the
        gate cannot work out (claude-config#2893). curl reads $CURL_HOME/.curlrc, then
        $XDG_CONFIG_HOME/curlrc, then ~/.curlrc, the first it finds; every one of those places is
        read here, each by both names and with ~/.config standing for an unset XDG_CONFIG_HOME,
        since reading one curl skips refuses only more. A variable the text sets, on the command
        itself or earlier, adds the places its value names, and never takes away the session's own,
        so an assignment misread still refuses only more. Only an assignment is read as one: at a
        command's start, past other assignments, export, env and the like (CURL_ASSIGN); a NAME=
        inside a string or a curl argument is not (`echo "CURL_HOME=$CURL_HOME"` was refused)."""
        home = os.environ.get("HOME") or os.path.expanduser("~")
        env = {"CURL_HOME": [os.environ.get("CURL_HOME")], "XDG_CONFIG_HOME": [os.environ.get("XDG_CONFIG_HOME")],
               "HOME": [home]}
        for var, values in env.items():
            set_here = re.search(CURL_ASSIGN % var, text, re.M)
            key = (var, whole or "")
            if key not in self.curl_assign_memo:
                self.curl_assign_memo[key] = re.search(CURL_ASSIGN % var, whole or "", re.M) is not None
            if set_here:
                value = self.sh_value(text[set_here.end():self.sh_word_end(text, set_here.end())], d)
            elif self.curl_assign_memo[key]:
                value = self.sh_var(var)
            else:
                continue
            if value is None:
                return [(None, var)]
            values.append(value)
        dirs = env["CURL_HOME"] + env["XDG_CONFIG_HOME"] + env["HOME"]
        dirs += [os.path.join(h, ".config") for h in env["HOME"] if h]
        out = []
        for folder in dirs:
            for base in CURLRC_NAMES:
                path = os.path.join(folder, base) if folder else None
                if path and (path, None) not in out:
                    out.append((path, None))
        return out

    def curlrc_written(self, by_code):
        """The reason a write the command just read makes leaves a config file curl reads by default
        naming an endpoint, or None (claude-config#2893): every later curl call without -q first
        would post there, and those calls name no endpoint for this gate to find. Read as the write
        leaves it: each curl config file written by name (note_file), and, where the command handed
        a program code that may write files it names (by_code), every default place curl reads one
        from. Asked only after a command that wrote one of those, never of every command: a scan per
        command of a long script's whole text was the cost of the first version."""
        places = set(self.curlrc_noted)
        self.curlrc_noted.clear()
        if by_code:
            places.update(p for p, _ in self.curl_defaults("", "", None) if p)
        for path in sorted(places):
            if not self.made_from(path):
                continue
            hit = MARKER.search(self.content(path).decode("utf-8", "replace"))
            named = hit.group(0) if hit else (self.code_names(path, MARKER) or (None, None))[1]
            if named:
                return (f"it writes {path}, a config file curl reads by default, naming {named}, so a later "
                        f"curl call that names no endpoint would post there")
        return None

    def note_output(self, raw, value, d, pieces, label, append=False, redirect=False):
        """A file written with pieces (None or an unreadable piece where the text is not known);
        redirect where raw is a redirection's target, which the shell does not split."""
        if value is None:
            self.note_unreadable(raw, None, d, label, redirect=redirect)
            return
        if value.startswith("/dev/") and value not in ("/dev/stdin",):
            return
        if pieces is None:
            pieces = [("unknown", None, label)]
        self.note_file(value, d, list(pieces), append)

    def note_unreadable(self, raw, value, d, label, redirect=False, copier=False):
        """A file whose text cannot be worked out: by its path, or by patterns every path it can be
        matches, where the path is not known either (lib/written-paths.py)."""
        if value is not None:
            if not value.startswith("/dev/"):
                self.note_file(value, d, [("unknown", None, label)], True)
            return
        # Only in text this call wrote itself. A script on disk writing to a path in a variable and
        # then running or sourcing another file is everyday code (lib/suite-deadline.sh writes its pid
        # to "$pidfile", then sources recorded-pid.sh), and a pattern there refused every suite that
        # sources it: 12 checks of the gate's own suite failed (measured 2026-11-10). A script on
        # disk is read by the gate before it runs, so building a post in one is the
        # assembled-from-pieces case the module docstring already puts outside what this gate answers.
        if self.shell.get("on_disk"):
            return
        for pat in self.unknown_patterns(raw, d, redirect, copier):
            self.made_unknown.append((pat, label))

    @staticmethod
    def downloads(name, args, vals):
        """(raw, value) for each file a download program writes, value None where it cannot be told."""
        out = []
        if name in ("curl", "curlie"):
            k, remote = 1, False
            while k < len(vals):
                v = vals[k] or ""
                nxt = (args[k + 1], vals[k + 1]) if k + 1 < len(vals) else (None, None)
                if v in CURL_WRITES_LONG:
                    if nxt[0] is not None:
                        out.append(nxt)
                    k += 2
                    continue
                if v in CURL_REMOTE_LONG:
                    remote = True
                    k += 2 if v in CURL_REMOTE_VALUED else 1
                    continue
                elif re.fullmatch(r"-[A-Za-z0-9#:]+", v) and not v.startswith("--"):
                    for j, c in enumerate(v[1:], 1):
                        if c in "OJ":
                            remote = True
                        if c in CURL_VALUED:
                            val = v[j + 1:]
                            if c == "K":
                                remote = True  # a config file can name the output
                            elif c in "ocD":
                                if val:
                                    out.append((val, val))
                                elif nxt[0] is not None:
                                    out.append(nxt)
                            if not val:
                                k += 1
                            break
                k += 1
            if remote:
                out.append(("*", None))  # named by the server or the address: matched by any name
        elif name in ("wget",):
            named = False
            for k, v in enumerate(vals[1:], 1):
                v = v or ""
                m = re.fullmatch(r"-O(.*)|--output-document(?:=(.*))?", v, re.S)
                if not m:
                    continue
                named = True
                val = m.group(1) if m.group(1) is not None else m.group(2)
                if val:
                    out.append((val, val) if val != "-" else (None, None))
                elif k + 1 < len(vals) and vals[k + 1] != "-":
                    out.append((args[k + 1], vals[k + 1]))
            if not named:
                out.append(("*", None))
        elif name in SENDERS:
            for k, v in enumerate(vals[1:], 1):
                if v in ("-o", "--output") and k + 1 < len(vals):
                    out.append((args[k + 1], vals[k + 1]))
                elif v in ("-d", "--download"):
                    out.append(("*", None))
        return [(a, v) for a, v in out if a is not None]

    def pieces_of(self, word, d):
        """What a file named word holds, as made_from gives it: what an earlier command made it from,
        then the file on disk."""
        path = os.path.realpath(self.resolve(word, d))
        made = list(self.made_from(path) or [])
        if os.path.isfile(path) and not any(p[1] == path for p in made):
            made.append(("file", path, word))
        return made

    def ways_of(self, word, d):
        """pieces_of for each thing the file named word may hold (made_ways), the write written
        last first, with none chosen: a copy leaves its target holding whichever its source held."""
        path = os.path.realpath(self.resolve(word, d))
        out = []
        for way in self.made_ways(path):
            made = list(way or [])
            if os.path.isfile(path) and not any(p[1] == path for p in made):
                made.append(("file", path, word))
            out.append(made)
        return out

    def note_file(self, target, d, pieces, append=False):
        if self.shell.get("on_disk"):
            pieces = [(k, v, "") if k == "unknown" else (k, v, lb) for k, v, lb in pieces]
        real = self.note_set(target, d, pieces=pieces, append=append)
        if os.path.basename(real) in CURLRC_NAMES:
            self.curlrc_noted.add(real)

    def note_set(self, target, d, pieces=None, came=None, sources=(), append=False, doubt=None, beside=False,
                 more=()):
        """The one place a note is set: what the file target holds (pieces), or the directory
        target was copied from (came). Returns target's real path.

        The write is always noted as the one written last (made, made_dirs), over the one before
        it. That is close to what a judge with the switch off notes and is not the same (a copy
        from a path it holds as unread is noted here and not there), so nothing relies on it:
        main() has such a judge refuse first. An append is what a shell makes it: what the file
        held, then the text added.

        What the target held is gone for certain only where the text being read is read whole
        and neither the target nor any of sources, the real paths a copy takes from, has been
        touched by a text the reader gave up on (touched). Anywhere else the write may not happen
        as it is written. In such a text it may be words a shell only prints. After one, the
        source or the target may be another thing than the gate holds it to be, a directory where
        it reads a file or a path that is gone, and a copy then fails whole and leaves the target
        as it was: `cp post.sh b`, a heredoc given up on holding `rm calm.sh` and `cp -R calmdir
        calm.sh`, then `cp -R calm.sh b; bash b` runs the post. So there the note also gains:
        each thing the target may have held before stays one more thing it may hold (made_also,
        made_dirs_kept, None there for a directory that was no copy before). Each is kept apart,
        and ways() reads them one at a time, never one after another. The target has then taken
        from something touched, so it is touched itself and whatever takes from it gains too.

        sources is given for a copy alone. A write of printed text empties its target before
        anything is read, so what the target held is gone whatever the text's source turns out
        to be, and only a touched target makes that note gain. more is each other thing a
        copy's source may hold (ways_of), which the target may then hold as well.

        beside is for a second reading of a copy already noted as it is written (a source that
        may be a file where the gate reads a directory, note_one), and doubt, a piece for a copy
        that may not write target (copied_onto), makes it one too: such a reading is only one
        more thing the target may hold, and never the write written last.

        In a text given up on, and with doubt, the file may also hold something the gate could
        not read, and every file under a directory copied there is unread (claude-config#3878).

        With the switch off (plain) none of that is kept: the write is noted as it is written,
        over the one before it, and that is all."""
        real = os.path.realpath(self.resolve(target, d))
        if self.plain:
            self.read_roughly()  # which says a text given up on was met (rough_met), and no more
            if came is not None:
                self.made_dirs[real] = came
            if pieces is not None:
                if append:
                    pieces = self.pieces_of(target, d) + pieces
                self.made[real] = pieces
            return real
        roughly = self.read_roughly() or list(doubt or [])
        gains = bool(roughly) or self.touched(real) or any(self.touched(s) for s in sources)
        beside = beside or doubt is not None
        if came is not None:
            kept = list(self.made_dirs_kept.get(real, ())) if gains else []
            if beside:
                kept.append(came)
            else:
                if gains:
                    kept.append(self.made_dirs.get(real))
                self.made_dirs[real] = came
            last = self.made_dirs.get(real)
            kept = [k for i, k in enumerate(kept) if k != last and k not in kept[:i]]
            self.made_dirs_kept.pop(real, None)
            if kept:
                self.made_dirs_kept[real] = kept
            if roughly:
                self.made_unknown.append((glob.escape(real.rstrip("/")) + "/*", roughly[0][2]))
        if pieces is not None:
            held = self.ways(real) if gains else []
            if beside:
                also = held[1:] + [pieces]
            else:
                if append:
                    pieces = self.pieces_of(target, d) + pieces
                self.made[real] = pieces
                also = held
            also += [list(way) for way in more]
            if roughly:
                also.append(roughly)
            last, kept = self.made.get(real), []
            for way in also:
                if not self.same_way(way, last) and not any(self.same_way(way, k) for k in kept):
                    kept.append(way)
            self.made_also.pop(real, None)
            if kept:
                self.made_also[real] = kept[:MAX_WAYS]
        if gains:
            self.rough_touched.add(real)
        return real

    def touched(self, real, under=True):
        """Whether a text the reader gave up on has touched real, or real has since taken from a
        path one touched (note_set): written, copied or moved onto, moved away, made or removed
        (note_touched), it or a path under it or above it, since a directory is another thing once
        anything under it is and a file is gone once a directory above it is. With under False a
        path under it does not count: whatever was done below a directory, it is one still.
        With the switch off (plain) no path is."""
        if self.plain:
            return False
        for t in self.rough_touched:
            if t == real or (under and t.startswith(real + os.sep)) or real.startswith(t + os.sep):
                return True
        return any(fnmatch.fnmatchcase(real, pat) for pat in self.rough_touched_pats)

    def note_touched(self, raw, value, d):
        """A path a text the reader gave up on removes, makes or moves away: nothing is noted of
        what it holds, and it is touched from then on (touched). Where the word cannot be worked
        out, or names a pattern, every path it can name is."""
        if value is not None and not re.search(r"[*?\[]", value):
            self.rough_touched.add(os.path.realpath(self.resolve(value, d)))
        else:
            self.rough_touched_pats += self.unknown_patterns(raw, d, copier=True)

    def is_dir(self, word, d):
        real = os.path.realpath(self.resolve(word, d))
        return os.path.isdir(real) or self.dir_noted(real)

    def dir_unsure(self, real):
        """Whether real, a directory to the gate, is a path a text the reader gave up on touched
        or one that took from such a path (note_set): itself, by a pattern that can name it, or
        through a directory above it. What made it a directory may be words a shell only prints,
        or it may have been removed and a file put there, so the path may be a file, and a copy
        to it or from it is noted both ways (claude-config#3878)."""
        return self.touched(real, under=False)

    def copied_onto(self):
        """The piece a path gains where a copy into it as a directory may be a copy onto it as a
        file (dir_unsure): which of the two a shell does cannot be told, so what the path holds
        from then on cannot be read."""
        return [("unknown", None, "" if self.shell.get("on_disk") else
                 "a copy to a path that only text this gate could not read as commands for certain makes a folder")]

    def copy_target_may_be(self, name, args, vals, i):
        """Whether args[i], a word worked out of a copy, link or move (COPIERS) another word of which
        is not, can be the file it writes (claude-config#2683). The target is the last word, or the
        value of -t: so args[i] can be it where every word after it can expand to nothing, or where
        the word before it is, or may be, an option taking the next word as its value. Any other word
        is only read (cp, ln, install) or taken away (mv), and what it holds is as it was."""
        if all(self.sh_may_vanish(w) for w in args[i + 1:]):
            return True
        if i < 2:
            return False  # the word before it is the program's name
        pv = vals[i - 1]
        if pv is None:
            return True  # it can be -t, or end in t
        if pv.startswith("--"):
            key, eq, _ = pv.partition("=")
            return key in COPIER_LONG_VALUED and not eq
        if pv.startswith("-") and len(pv) > 1:
            for j, c in enumerate(pv[1:], 1):
                if c in COPIERS[name]:
                    return j == len(pv) - 1
        return False

    @staticmethod
    def sh_may_vanish(raw):
        """Whether a shell word as written can expand to no word at all: "$@", "$*" or every element of
        an array, quoted or not, or an unquoted word that is only expansions, a substitution or a
        pattern (which nullglob can leave empty). A quoted word is one word, empty or not."""
        if re.search(r"\$\{?[@*]|\[[@*]\]\}", raw):
            return True
        if any(q in raw for q in "'\""):
            return False
        if "$(" in raw or "`" in raw or re.search(r"[*?\[]", raw):
            return True
        return re.sub(r"\$\{[^{}]*\}|\$(?:[A-Za-z_]\w*|[0-9#?$!-])", "", raw) == ""

    def note_copy(self, name, words, d):
        """note_writes for cp, mv, install, ln or link with its words after the name."""
        valued = COPIERS[name]
        linker = name in ("ln", "gln", "link")
        installer = name in ("install", "ginstall")
        ops, flags, target_dir, destdir, ended, k = [], set(), None, None, False, 0
        while k < len(words):
            w = words[k]
            nxt = words[k + 1] if k + 1 < len(words) else None
            k += 1
            if ended or w == "-" or not w.startswith("-"):
                ops.append(w)
                continue
            if w == "--":
                ended = True
                continue
            if w.startswith("--"):
                key, eq, val = w.partition("=")
                if key in COPIER_LONG_VALUED and not eq:
                    val, k = nxt or "", k + 1
                if key == "--target-directory":
                    target_dir = val
                flags.add({"--no-target-directory": "T", "--recursive": "R", "--archive": "R",
                           "--symbolic": "s", "--relative": "r", "--directory": "d"}.get(key, ""))
                continue
            for j, c in enumerate(w[1:], 1):
                if c in valued:
                    val = w[j + 1:]
                    if not val:
                        val, k = nxt or "", k + 1
                    if c == "t":
                        target_dir = val
                    elif c == "D" and name == "install":
                        destdir = val
                    break
                flags.add(c)
        if installer and "d" in flags:
            return  # install -d makes directories, and copies nothing
        recursive = not linker and bool(flags & {"R", "r", "a"})
        relative = linker and "r" in flags
        symbolic = "s" in flags
        no_dir = "T" in flags and not installer
        onto = False
        if target_dir is not None:
            srcs, dest, into = ops, target_dir, True
        elif len(ops) == 1 and linker:
            srcs, dest, into = ops, ".", True
        elif len(ops) < 2:
            return
        else:
            srcs, dest = ops[:-1], ops[-1]
            into = not no_dir and (len(srcs) > 1 or dest.endswith("/") or self.is_dir(dest, d))
            # Into a directory that may still be a file (dir_unsure): the copy may write that path.
            onto = into and len(srcs) == 1 and not dest.endswith("/") \
                and self.dir_unsure(os.path.realpath(self.resolve(dest, d)))
        for src in srcs:
            targets = [os.path.join(dest, os.path.basename(src.rstrip("/")) or src)] if into else [dest]
            if into and recursive and src.endswith("/") and len(srcs) == 1:
                targets.append(dest)  # BSD cp -R src/ copies what is in src; GNU copies src itself
            if destdir:  # also where the gate recorded it before #2742, so nothing refused then passes
                targets += [os.path.join(destdir, t.lstrip("/")) for t in targets]
            for target, doubt in [(t, None) for t in targets] + ([(dest, self.copied_onto())] if onto else []):
                # A symbolic link's own text is read from the directory the link is in.
                where = d
                if linker and symbolic and not relative and not os.path.isabs(os.path.expanduser(src)):
                    where = os.path.dirname(self.resolve(target, d))
                self.note_one(src, where, target, d, doubt)
            if name in ("mv", "gmv") and self.read_roughly():
                self.note_touched(src, src, d)  # after its targets are noted: it may be gone now

    def note_one(self, src, where, target, d, doubt=None):
        """One source copied to one target: a directory to every file under it, a file to its text.
        doubt is the piece the target gains where the copy may not write it (copied_onto): it is
        then noted as a write in a text the reader gave up on is, added to what the target held."""
        src_real = os.path.realpath(self.resolve(src, where))
        real = os.path.realpath(self.resolve(target, d))
        if src_real == real:
            return
        beside = False
        if os.path.isdir(src_real) or self.dir_noted(src_real):
            # Noted as a directory copied from this source even in a text given up on, so that a
            # later copy, move or run of it is followed to the source as in text read whole.
            self.note_set(target, d, came=(src_real, src.rstrip("/") or src), sources=[src_real], doubt=doubt)
            # A source that may be a file (dir_unsure) leaves a target that may be one too.
            if not self.dir_unsure(src_real):
                return
            beside = True
        # Each thing the source may hold is one the target may hold, the first as the copy is
        # written. A source that may hold nothing leaves the target as it was (note_set keeps that).
        found = self.ways_of(src, where)
        others = [way for way in found[1:] if way]
        if found[0]:
            self.note_set(target, d, pieces=found[0], sources=[src_real], doubt=doubt, beside=beside, more=others)
        elif others:
            self.note_set(target, d, pieces=others[0], sources=[src_real], doubt=doubt, beside=True, more=others[1:])

    def read_roughly(self):
        """The piece every write gains where the text being read could only be read by the crude cut
        (lib/shell-words.py crude_commands), else []. That cut lists whatever MAY be a command,
        words inside quotes included, which a shell only prints. Noted as any other write, such a
        pretend write would replace what the gate holds for the file: after `cp post.sh made.sh`,
        the line `echo 'a $(printf true > made.sh) b'`, in a script with a quote left open further
        down, would leave made.sh read as `true`, and `bash made.sh` after it allowed
        (claude-config#3837). So in such a text a write only ever adds: what the file held before
        is kept, and the file also holds something the gate could not read, which refuses a later
        run of it as one that could not be checked."""
        if not self.shell.get("crude"):
            return []
        if self.plain:
            # The one place the switch meets such a text: it is read as text read whole, and
            # the judge says it met one, so main() has the call judged again without the switch.
            self.rough_met = True
            return []
        return [("unknown", None, "" if self.shell.get("on_disk") else
                 "a command in text this gate could not read as commands for certain")]

    def script(self, word, d, depth, shell_hint, lang=None, label=None, sourced=False, built=None, maybe=True):
        """The reason a script file posts, or None. lang ("js" or "py") is the language of the
        program running it, taken for a file with no extension of its own. label names the file in
        the reason, "the script <word>" unless its role is otherwise (every_file, claude-config#2786).
        sourced is True for a file a source or . command reads, whose exports reach the commands
        after it. built names the program a build ran (the compiler, or a launcher in front of it),
        whose naming of this source is not a write (claude-config#2844). maybe False reads a file
        another program only may have written as it is on disk: one a package is handed (#2913).

        Under a command sh_placed wrote out (placing), a file found clean is not read again where it
        is read the same way: a suite runs one hook by a variable hundreds of times, and each of those
        is now a read of the hook and of everything it runs and sources (claude-config#2678). The same
        way is the file, whether it is sourced, the word, label and directory it is read by, the
        depth, the program, where the Python it starts looks for imports and what it is handed, and
        what the texts around the reading say of the programs it runs by name (exact_context in
        lib/exact-output.py: a function or an alias of a program's name, or PATH named).
        What a sourced file exports is kept with it and put back, since that reaches the commands
        after it. Nothing is kept while an earlier command of this call has written a file
        (made_from), since what a file reads as then depends on that write. Every reading under such
        a command is one the gate did not make before, so nothing it used to refuse goes through
        this."""
        label = label or f"the script {word}"
        path = self.resolve(word, d)
        # A file a compiler run earlier in this call builds is read as each source it is built from,
        # at the source's own place, so its imports resolve as the compiler's do (claude-config#2844),
        # and then as it is on disk, which the build replaces. built names the program the command ran
        # (the compiler, or the launcher in front of it, npx tsc), whose own naming of its input is not
        # a write (it writes only its outputs).
        for src, how, writer in self.built_from(path) if self.made_built else ():
            # Two builds of each other's output (esbuild a.js --outfile=b.js && esbuild b.js
            # --outfile=a.js) would read each other for ever: a file already being read as a source
            # is not read again inside that reading.
            key = os.path.realpath(src)
            if key in self.building:
                continue
            shown = os.path.relpath(src, d) if d and src.startswith(os.path.abspath(d) + os.sep) else src
            self.building.add(key)
            try:
                reason = self.script(src, d, depth, shell_hint, lang, f"{label} (which {how} builds from {shown})",
                                     built=writer)
            finally:
                self.building.discard(key)
            if reason:
                return reason
        unlisted = self.native_unlisted(path) if self.made_built else None
        if unlisted:
            return self.unfollow(f"{label} is built earlier in this command by {unlisted}, from more files than "
                                 "this gate reads, so it cannot see what that runs")
        if not self.is_file(path):
            return None  # nothing there to run
        unread = self.unread(path, with_maybe=maybe, skip=built)
        if unread:
            return f"{label} {unread}"
        edited = self.code_names(path, MARKER) if self.made_code else None
        if edited:
            return f"{label} is edited earlier in this command by {edited[0]}, whose code names {edited[1]}"
        real = os.path.realpath(path)
        if self.is_installed(real, self.nudge):
            return None  # /nudge, the one script let through (Dan, 2026-11-05), unless this call overwrote it
        key = None
        if self.placing and not (self.noted() or self.made_unknown or self.made_maybe
                                 or self.made_code or self.made_git or self.made_built):
            # A directory that is not there (a cd the reader kept as written, `cd "$WORK"`) is one
            # directory to this: no relative path is found under any of them.
            there = not d or os.path.isdir(d)
            py = dict(self.py_cmd, cwd=self.py_cmd["cwd"] if there else None)
            key = (real, sourced, word, label, d if there else None, depth, shell_hint, lang,
                   self.sh_cwd(d) != SH_UNKNOWN_DIR, repr(sorted(py.items())), repr(self.exported),
                   self.shell.get("program") if sourced else None,
                   self.script_reads_by(word, sourced, real),  # its $0, the words it is handed (#3395)
                   self.exact_context(), bool(self.read_roughly()))
            if key in self.clean:
                if sourced:
                    self.exported = self.clean[key]
                return None
        self.tick(path)
        walking, self.walking = self.walking, path
        names_before = len(self.held_names())
        try:
            reason = self.script_body(word, path, real, d, depth, shell_hint, lang, label, sourced)
        finally:
            self.walking = walking  # once read, back to the commands of the file that ran it
        # A reading that let a name through as data is not kept: read again, it notes the name again,
        # which every_file checks against the code run beside it (held_together, #2913).
        if key and not reason and len(self.held_names()) == names_before:
            self.clean[key] = self.exported
        note = self.made_note(path, word) if reason else None
        return f"{reason} ({note})" if note else reason

    def script_body(self, word, path, real, d, depth, shell_hint, lang, label, sourced=False):
        """script() for a file that is there and is not /nudge."""
        try:
            body = self.content(real).decode("utf-8", "replace")
        except OSError:
            return None  # unreadable to us is unreadable to the shell that would run it
        hit = marker_search(body)
        first = body.split("\n", 1)[0]
        is_shell = shell_hint or real.endswith(SHELL_EXT) or bool(SHELL_BANG.match(first))
        prog = self.reading_shell(shell_hint, sourced, first) if is_shell else None
        binary = self.content(real, part="binary") if is_shell and "\0" in body else b""
        if is_shell and depth < MAX_DEPTH and binary:
            # Only bash and ksh refuse a file with a NUL in its first line; zsh and dash run it, and
            # bash runs a file it sources up to its first NUL (nul_reading, claude-config#2977).
            reason = self.nul_reading(word, real, d, depth, label, prog, sourced)
            if reason is not False:
                return reason
        if is_shell and depth < MAX_DEPTH and "\0" in body:
            # A binary file, or what code naming one wrote (/usr/bin/true in a python3 heredoc's
            # string, read as a file the code may copy in, #2772), is no text bash runs as
            # commands: bash refuses it, and its bytes read as commands put a NUL in a word, which
            # crashed the gate (claude-config#2892). So each binary part is searched for an endpoint,
            # as any file run that is not a script is, and only the rest is read as commands. A NUL
            # left in that rest is past a first line: bash drops it and runs the word without it,
            # zsh keeps it, so the commands cannot be worked out.
            binary_hit = marker_search(binary.decode("utf-8", "replace"))
            if binary_hit:
                return f"{label} posts to Slack (it names {binary_hit.group(0)})"
            body = self.content(real, part="text").decode("utf-8", "replace")
            if "\0" in body:
                return self.unfollow(f"{label} holds a NUL byte after its first line, which bash drops and zsh "
                                     "keeps inside a word, so the commands it runs cannot be worked out "
                                     "(claude-config#2892)")
            hit = marker_search(body)
        if is_shell and depth < MAX_DEPTH:
            # Read as commands even with no endpoint in it: it can run another script that posts.
            # Only a text the reader itself says it cannot read (its Unreadable) is judged by what
            # it names. Any other error is a fault in this gate's own walk, which has judged
            # nothing, so it is left to end the reader, and the wrapper refuses the call as one it
            # could not judge (claude-config#2573: with sh_binds raising AttributeError, a script
            # naming no endpoint passed here whatever it went on to source).
            try:
                self.next_script = word  # its BASH_SOURCE, as written in the command (claude-config#2449)
                self.next_zero = self.shell.get("zero") if sourced else word  # and its $0 (#2913)
                # What finds its $0 and $1..., should a sourced path of it need them (#3395).
                self.next_ran = (real, None if sourced else word)
                self.next_on_disk = True
                self.next_cwd_known = self.sh_cwd(d) != SH_UNKNOWN_DIR
                self.next_program = prog  # what a file it sources is read by (claude-config#2977)
                inner = self.line(body, d, depth + 1, body)
            except self.sw.Unreadable:
                inner = f"it names {hit.group(0)} and could not be read as commands" if hit else None
            return f"{label} runs a command that posts: {inner}" if inner else None
        # A file php runs is PHP whatever it is called, and its includes are followed (#2978).
        kind = "php" if lang == "php" else self.language(real, first, lang)
        held = None
        if hit:
            # A regular expression's pattern names what it looks for (#2844); a name held only as data
            # is judged once the program around it is known (lib/data-names.py, #2913).
            hit, held = self.marks(body, kind)
        if hit:
            return f"{label} posts to Slack (it names {hit.group(0)})"
        if kind:
            # PHP finds an include from the folder it runs in first (php_includes).
            root = os.path.abspath(d or os.getcwd()) if kind == "php" else os.path.dirname(real)
            return self.imports(label, real, root, body, kind, (label, held.group(0)) if held else None)
        return None

    @staticmethod
    def language(path, first, lang):
        """"js" or "py" for a script whose imports are followed, by its extension, its #!, or, for a
        file with no extension, the program running it; None for anything else (a data file)."""
        ext = os.path.splitext(path)[1]
        if ext in JS_EXT or JS_BANG.match(first):
            return "js"
        if ext == ".py" or PY_BANG.match(first):
            return "py"
        return lang if not ext else None

    def imports(self, start, origin, root, body, kind, held=None):
        """The reason a script posts through a module it imports, or None (claude-config#2318).

        start names the script ("the script x.ts", "the code given to node -e"), origin is its file
        (None for inline code), root the directory it runs from, where Python finds its absolute
        imports. Each import is resolved as node and TypeScript, or Python, would, and each module
        found is judged as the script is, by the endpoint it names, then its own imports followed,
        each module read once however many import it, so a cycle ends. A package, a node builtin and
        a Python module in the standard library or installed are not ours to read. An import that
        names a local file the gate cannot find or read is refused, and so is a Python import placed
        nowhere (resolve_py, claude-config#2358),
        because node or Python may still find it (package.json exports, a path alias, a loader) and
        run what the gate never saw; so is a script reaching more than IMPORT_MAX_FILES modules, unless
        it and every module it reaches are inside one repository, where they are all read (beyond). An
        import whose path is assembled at run time (a template holding ${...}, importlib) is not
        followed: no file is named to read. Nor is a type only import statement of a file that is
        there, or of a declaration file that is not, which loads nothing whatever resolves it
        (erased_import, #2526, #2890).

        held, (where, name), is a name the script's own text holds only as data; a module may hold
        one too. Either is let through only where nothing the program reaches can send a request or
        run code (held_reach, lib/data-names.py, claude-config#2913)."""
        for why, via, target, found in self.modules(start, origin, root, body, kind):
            if why:
                return why
            # An imported module's docstrings are read: the code importing it can hand them back
            # (mod.__doc__), which the module's own text does not show (lessons review at 5abcf82).
            hit, data = self.marks(found, kind, docs_read=True)
            if hit:
                return f"{via} ({target}), which posts to Slack (it names {hit.group(0)})"
            held = held or ((f"{via} ({target})", data.group(0)) if data else None)
        return self.held_reach(start, origin, root, body, kind, held) if held else None

    def modules(self, start, origin, root, body, kind):
        """Each local module a script's imports reach, as (None, how it is reached, its file, its text),
        each once; or, where an import cannot be followed, (the reason, None, None, None) and no more.
        The one walk both imports() and acts() read, so the two cannot disagree about what is reached.

        A JavaScript walk first leaves out import text written inside a string literal, which nothing
        loads (claude-config#2484). Where any file it reaches can run a string as code (JS_SINK,
        JS_DYNAMIC), it starts again following every string, as every walk did before, and gives only
        the modules the first walk had not, so each is still given once. That second walk leaves out a
        string a test's matcher only compares (held, lib/data-names.py js_compared, claude-config#3146);
        where it left one out and a file it read names a way to change what a matcher does
        (JS_MATCHER_CHANGED), a third walk follows every string and gives what the second had not."""
        if kind != "js":
            yield from self.walk(start, origin, root, body, kind, True)
            return
        given = set()
        for item in self.walk(start, origin, root, body, kind, False):
            if item is SINK:
                break
            if item[2]:
                given.add(item[2])
            yield item
        else:
            return
        held = {"skipped": False, "changed": False}
        for item in self.walk(start, origin, root, body, kind, True, held):
            if item[2] in given:
                continue
            if item[0]:
                yield item
                return  # the walk could not go on, and says why
            given.add(item[2])
            yield item
        if not (held["skipped"] and held["changed"]):
            return
        for item in self.walk(start, origin, root, body, kind, True):
            if item[2] in given:
                continue
            yield item

    def walk(self, start, origin, root, body, kind, strings, held=None):
        """modules() with import text inside JavaScript strings followed or not (strings); not
        following them, it gives SINK, and stops, on reaching a file that can run a string as code.
        held, a dict, asks a walk following strings to leave out one a matcher only compares, and
        to note in it whether it did (skipped) and whether a file it read can change what a matcher
        does (changed)."""
        try:
            yield from self.walk_modules(start, origin, root, body, kind, strings, held)
        finally:
            self.past = None  # late() has already said how far the reading got, where it ran out

    @staticmethod
    def runs_strings(text):
        """Whether a JavaScript or TypeScript file's code names something that can run a string as
        code (JS_SINK, JS_DYNAMIC), read with its comments blanked: a word in a comment runs
        nothing (claude-config#4558)."""
        code = js_code(text)
        return bool(JS_SINK.search(code) or JS_DYNAMIC.search(code))

    def in_string(self, spec, path):
        """The words a refusal gains where the import it names was found as text inside a string
        (InString), with the line and the file it is in, path, None for code given inline
        (claude-config#4558); "" for an import written as code. Each is kept for string_note."""
        if not isinstance(spec, InString):
            return ""
        words = f" in a string (line {spec.line} of {path or 'that code'})"
        self.from_strings.append(words)
        return words

    def string_note(self, reason):
        """The sentence a refusal gains where an import it names was found in a string, saying why
        the gate read it as one. It is asked only once a call is refused and adds words to that
        refusal, so it moves no verdict."""
        if not any(words in reason for words in self.from_strings):
            return ""
        return (" An import said above to be in a string is text inside a string, not an import statement of "
                "that file: the gate follows it because something the command reaches can run a string as code, "
                "and it cannot see which strings that code is handed (claude-config#2484).")

    def walk_modules(self, start, origin, root, body, kind, strings, held=None):
        """walk()'s reading. Each module reached is kept with how it was reached (seen), so that past
        IMPORT_MAX_FILES the one found outside the repository can be named (beyond)."""
        seen = {origin: start} if origin else {}
        repo = None  # the script's repository, looked for on first passing the limit; False for none
        # A PHP script's own folder is where its includes are looked for after the folder PHP runs in,
        # root (php_includes); for the rest, root is that folder.
        queue = [(origin, os.path.dirname(origin) if kind == "php" and origin else root, body, start)]
        inserts = ([], [])  # the folders a sys.path change puts in front of the rest, and behind them
        top = True  # the code the command hands Python, before any module it imports
        while queue:
            cur, cur_dir, text, chain = queue.pop(0)
            # The import that is the starting code's first statement, which runs before anything else
            # in it (claude-config#2631); never one in a module reached, which runs after whatever
            # imported it.
            first = self.py_first_import(text) if kind == "py" and top else None
            top = False
            if kind == "py":
                self.py_inserts(text, cur, inserts)
            elif not strings and self.runs_strings(text):
                yield SINK
                return
            elif held is not None and not held["changed"] and _data_names.JS_MATCHER_CHANGED.search(text):
                held["changed"] = True
            for spec, targets in self.import_targets(text, kind, cur_dir, root, inserts, strings, cur is not None,
                                                             path=cur, held=held):
                via = f"{chain}, which imports {spec}{self.in_string(spec, cur)}"
                lead, first = first, None  # only the first import given can be that statement's
                if targets == "path":
                    yield self.unfollow(f"{via}, a path PHP works out only when it runs, so the gate cannot see "
                                        "what that runs (claude-config#2978)"), None, None, None
                    return
                if targets is False and lead is not None and spec == lead and self.found_nowhere(spec, root):
                    continue  # Python stops there with ImportError, before anything runs
                if targets is False and kind == "py" and not spec.startswith(".") and self.path_unread():
                    yield self.unfollow(f"{via}, a module Python looks for on {PY_PATH_DOUBT}, so the gate "
                                        "cannot tell which file that runs"), None, None, None
                    return
                if targets is False:
                    where = ("" if kind != "py" or spec.startswith(".") else
                             " beside the script, on its PYTHONPATH or sys.path, in the standard library or installed")
                    why = self.unfollow(f"{via}, a module the gate cannot find{where}, so it cannot see what that "
                                        "runs")
                    if isinstance(spec, InString):
                        self.string_missing.append(why)
                    yield why, None, None, None
                    return
                for target in targets:
                    written = self.raw_modules.get(target)  # a module the script wrote (#2854)
                    target = target if written is not None else os.path.realpath(target)
                    if target in seen:
                        continue
                    seen[target] = via
                    if len(seen) > IMPORT_MAX_FILES:
                        # Past the limit the walk reads on only inside the script's repository
                        # (claude-config#2470): on first passing it, every module reached so far is
                        # asked where it is, and after that each new one.
                        if repo is None:
                            repo = self.repository(origin or root) or False
                            asked = list(seen.items())
                        else:
                            asked = [(target, via)]
                        why = self.beyond(start, repo, asked)
                        if why:
                            yield self.unfollow(why), None, None, None
                            return
                        self.past = (start, len(seen) - (2 if origin else 1))
                    self.tick(target)
                    try:
                        if written is not None:
                            found = written
                        else:
                            with open(target, "rb") as f:
                                found = f.read(MAX_FILE).decode("utf-8", "replace")
                    except OSError:
                        yield self.unfollow(f"{via} ({target}), a module the gate cannot read, so it cannot "
                                            "see what that runs"), None, None, None
                        return
                    yield None, via, target, found
                    queue.append((target, os.path.dirname(target), found, f"{via} ({os.path.basename(target)})"))

    @staticmethod
    def repository(path):
        """The real path of the repository a file or folder is in: the nearest folder at or above its
        real path holding .git, as a folder with a HEAD or as the one line file git writes in a
        worktree or a submodule. None when it is in none."""
        cur = os.path.realpath(path)
        if not os.path.isdir(cur):
            cur = os.path.dirname(cur)
        while True:
            mark = os.path.join(cur, ".git")
            if os.path.isfile(os.path.join(mark, "HEAD")):
                return cur
            if os.path.isfile(mark):
                try:
                    with open(mark, "rb") as f:
                        if f.read(8) == b"gitdir: ":
                            return cur
                except OSError:
                    pass
            parent = os.path.dirname(cur)
            if parent == cur:
                return None
            cur = parent

    @staticmethod
    def beyond(start, repo, asked):
        """Why a script's modules are read no further than IMPORT_MAX_FILES, or None when they are
        (claude-config#2470; Dan, 2026-11-09: "Time budget past 300, repository files only").

        Past the limit the walk reads on, each module still read whole and judged by the endpoint it
        names, while every module is inside the repository the script is in (repo, False for a
        script in none), by its real path, so a link leading out of the repository is outside it
        and an installed package under its node_modules is inside (Dan, 2026-11-10). asked is the
        modules to place, each with how it was reached; the first outside is named. What bounds the
        reading past the limit is the walk's one budget (BUDGET_SECONDS), which refuses the call as
        not checked when it runs out."""
        lead = f"{start} imports more than {IMPORT_MAX_FILES} modules"
        if not repo:
            return (f"{lead} and is not inside a repository, the one place the gate reads past that many, so "
                    "it cannot see what the rest run")
        for target, via in asked:
            if target != repo and not target.startswith(repo.rstrip(os.sep) + os.sep):
                return (f"{lead}, and past that many the gate reads on only while every module is inside the "
                        f"repository at {repo}: {via} ({target}) is outside the repository, so the gate read "
                        "no further and cannot see what the rest run")
        return None

    def unfollow(self, why):
        """Record why something could not be followed or read (an import, a path that cannot be worked
        out, a file written earlier whose text cannot be read), for main() to say the check could not
        be made, keyed on this cause rather than on the words it is put in; and give it back. Every
        one is kept, so a later cause the verdict does not carry cannot hide the one it does (#2922)."""
        self.unfollowed.append(why)
        return why

    def name_only(self, why):
        """Record a refusal that is no post the gate found, and give it back: a file that only names
        an endpoint, handed to a script not seen to be unable to act on it (claude-config#3410).
        main() then says the check could not be made, keyed on this cause as it is on unfollow's.
        Kept apart from unfollowed, which the readings of a script's own words consult to decide
        what is refused: inside a script on disk they drop a reason found there (judge_unread_shapes,
        lib/unknown-program.py), and this refusal stands wherever it stood (Dan, 2026-11-21, #3218).
        Nothing reads this list but main(), so recording here changes no verdict."""
        self.named_only.append(why)
        return why

    def unseen_run(self, why):
        """Record a refusal for code that posts where the gate did not see the command run it,
        and give it back: a file PYTHONSTARTUP names, a module a PYTHONWARNINGS value names
        that stands only beside the command or in front of a program not seen to start a
        python3, either one in front of a python3 given -E or -I (py_env_loads in
        lib/py-file-runs.py, claude-config#3600), and a later match of a pattern handed to
        source, which the first match is handed and was not seen to run (sourced_pattern in
        lib/program-runs.py). main() then says the check could not be made. Kept apart from
        unfollowed as named_only is, and for its reason: nothing reads this list but main(), so
        recording here changes no verdict."""
        self.unseen.append(why)
        return why

    def import_targets(self, text, kind, cur_dir, root, inserts=((), ()), strings=True, tagged=False, path=None,
                       held=None):
        """(the import as written, the files it runs, or False when it names a local file not there,
        or a Python module placed nowhere), for each import in text; a package or a builtin gives an
        empty list. Without strings, a JavaScript import whose keyword sits inside a string literal
        or a template's text is left out (claude-config#2484). A type only import statement of a file
        that is there, or of a missing declaration file, is left out too (erased_import,
        claude-config#2526, #2890). A PHP include is read by php_includes, tagged for a file's text
        (claude-config#2978). An import written as code in a test file, path, of a module that file
        handed to vitest or jest replaces with a mock and a factory is left out (lib/js-mocks.py, #2359).
        With held (modules()'s), a walk following strings still leaves out one that is the whole
        argument of a matcher that only compares, on an expect() the file does not bind itself
        (lib/data-names.py js_compared and js_expect_own, claude-config#3146), and sets
        held["skipped"] so modules() can follow it after all where a file names a way to change what a
        matcher does. A from inside a string with no import or export word before it in a string of
        its statement is a sentence and is left out by every walk (lib/data-names.py js_from_worded,
        claude-config#4558), and an import found inside a string is given as an InString."""
        if kind == "php":
            yield from self.php_includes(text, cur_dir, root, tagged)
            return
        if kind == "js":
            code, quoted = js_scan(text)
            # A module a test file handed to vitest or jest replaces with a mock and a factory is never
            # loaded (lib/js-mocks.py, claude-config#2359, a loosening Dan signed off on 2026-11-15).
            mocked = _js_mocks.replaced(
                path, code, quoted, lambda s: self.resolve_import(s, cur_dir),
                lambda: JS_SINK.search(text) or JS_DYNAMIC.search(code) or _data_names.js_computed(text, js_scan)) \
                if getattr(self, "mock_runner", False) else set()
            own_expect = None  # js_expect_own, asked once the file holds a string a matcher may compare
            for m in IMPORT_SPEC.finditer(code):
                in_string = quoted[m.start()] == 1
                if not strings and in_string:
                    continue
                if in_string and m.group(0).startswith("from") and \
                        not _data_names.js_from_worded(text, code, quoted, m.start()):
                    continue  # a sentence: no import or export word comes before its from (#4558)
                if held is not None and _data_names.js_compared(text, code, quoted, m.start()):
                    own_expect = _data_names.js_expect_own(code, quoted) if own_expect is None else own_expect
                    if own_expect:
                        held["skipped"] = True
                        continue  # a matcher only compares it (#3146); modules() decides whether that holds
                spec = m.group(2)
                if "${" in spec:
                    continue
                target = self.resolve_import(spec, cur_dir)
                if target is not None and self.erased_import(code, m, target):
                    continue  # a type only import loads nothing (#2526, #2890)
                if target and target in mocked and not quoted[m.start()]:
                    continue  # the runner hands it the mock's object, never loading the file (#2359)
                if target is not None:
                    if in_string:
                        spec = InString(spec, text.count("\n", 0, m.start()) + 1)
                    yield spec, ([target] if target else False)
            return
        for level, module, names in self.py_imports(text):
            spec = "." * level + module + (f" import {', '.join(names)}" if level and not module else "")
            yield spec, self.resolve_py(level, module, names, cur_dir, root, inserts)

    @staticmethod
    def erased_import(code, m, target):
        """Whether m, an IMPORT_SPEC match in a JavaScript or TypeScript file's code, is the from of a
        type only import statement: an import that is erased whole, so no module is loaded for it,
        whether its file is there or not (measured for claude-config#2526). target is what
        resolve_import found for it. Everything from the statement's import to this from must be
        TYPE_ONLY_IMPORT, so a value import, a mixed one, `import { type A }`, a bare import, a
        require, an import() and a re-export of the same file are each still followed. A file that is
        there is not read for it (claude-config#2890: a test in a work repository was refused because
        its only route to a module that posts was `import type { T } from "./b.ts"`). A file that is
        not there is left out only where the path as written ends .d.ts (#2526); a missing module of
        any other name is refused as it was."""
        if not (m.group(0).startswith("from") and TYPE_ONLY_IMPORT.search(code, 0, m.start()) is not None):
            return False
        return bool(target) or m.group(2).split("?", 1)[0].endswith(DECLARATION_EXT)

    @staticmethod
    def py_imports(text):
        """(level, module, names) for each import statement in Python source, by its syntax tree.
        When this python3 cannot parse the text, each statement is found by its first line and that
        line read as Python reads one (py_import_line, claude-config#3278), or by its first line's
        words where Python cannot read the line either."""
        return list(py_read(text, "imports", lambda: Judge.py_imports_read(text)))

    @staticmethod
    def py_imports_read(text):
        """py_imports' reading of one text, as a tuple."""
        try:
            nodes = py_nodes(text)
        except (SyntaxError, ValueError):
            out = []
            for m in PY_IMPORT_LINE.finditer(text):
                read = py_import_line(text, m.start() + len(m.group(0)) - len(m.group(0).lstrip(" \t")))
                if read is not None:
                    out += read
                elif m.group(3) is not None:
                    out += [(0, a.split()[0], ()) for a in m.group(3).split(",") if a.split()]
                else:
                    dots = len(m.group(1)) - len(m.group(1).lstrip("."))
                    names = tuple(a.split()[0] for a in m.group(2).split(",") if a.split())
                    out.append((dots, m.group(1)[dots:], names))
            return tuple(out)
        out = []
        for node in nodes:
            out += py_import_names(node)
        return tuple(out)

    @staticmethod
    def py_first_import(text):
        """The module an absolute import that is text's first statement names first, as
        import_targets writes it (`import a, b` gives a, `from a.b import c` gives a.b), or None when
        the first statement is anything else or text does not parse (claude-config#2631)."""
        try:
            body = py_tree(text).body
        except (SyntaxError, ValueError):
            return None
        node = body[0] if body else None
        if isinstance(node, ast.Import):
            return node.names[0].name
        if isinstance(node, ast.ImportFrom) and not node.level and node.module:
            return node.module
        return None

    def found_nowhere(self, spec, root):
        """Whether Python cannot find the top level module spec names anywhere it would look, so a
        first statement importing it stops with ImportError before anything runs (claude-config#2631).
        Asked only of an import resolve_py already placed nowhere: not beside the script (root), on
        the command's PYTHONPATH, behind a sys.path change, in the standard library or installed.

        It holds only where the gate's own interpreter stands in for the one the command runs: the
        command is that interpreter typed plainly (py_cmd plain), and it is the same file, by real
        path, as this python. The gate's own import system is then asked (importlib.util.find_spec,
        which consults every finder a .pth file installed, without running the module), and every
        folder searched must be one the gate can list, since a module in a folder it cannot read
        may be one Python finds. Anything else is not known to be absent, and stays refused."""
        interp = self.py_cmd.get("interp")
        if not interp or not self.py_cmd.get("plain"):
            return False
        if self.path_unread():
            return False  # it may be in a folder of a PYTHONPATH the gate could not read (exported_path)
        path = self.resolve(interp, self.py_cmd["cwd"]) if "/" in interp else None
        # A bare name is the first on the PATH, as the shell finds it (shutil.which is not used:
        # importing shutil costs 4 ms on every call the gate reads). An empty or relative entry is
        # searched from wherever the command runs, so one met first leaves the interpreter unknown.
        for d in ([] if path else os.environ.get("PATH", "").split(os.pathsep)):
            if not os.path.isabs(d):
                return False
            p = os.path.join(d, interp)
            if os.path.isfile(p) and os.access(p, os.X_OK):
                path = p
                break
        if not path or os.path.realpath(path) != os.path.realpath(sys.executable):
            return False
        for d in [root] + list(self.py_cmd["path"]) + [p for p in sys.path if p]:
            if d and os.path.isdir(d):
                try:
                    os.listdir(d)
                except OSError:
                    return False
        try:
            return importlib.util.find_spec(spec.split(".")[0]) is None
        except Exception:
            return False

    def resolve_py(self, level, module, names, cur_dir, root, inserts=((), ())):
        """The local files a Python import runs (each package's __init__.py, the module, and any
        submodule it names), an empty list for the standard library or an installed package, or False
        for a relative import, or a local package's missing part, that names nothing there, and for an
        absolute import placed nowhere (claude-config#2358).

        An absolute import is looked for where Python looks, in its order: a folder a sys.path change
        puts in front, the script's own folder (root), the command's PYTHONPATH, then the standard
        library and installed packages (placed()), then a folder a sys.path change appends. Placed
        nowhere, it is refused, since Python may still find it (a path the gate cannot evaluate, a .pth
        file, a loader) and run what the gate never saw."""
        if level:
            base = cur_dir
            for _ in range(level - 1):
                base = os.path.dirname(base)
            found = self.resolve_in(base, level, module, names)
            return False if found is None else found
        if not module:
            return []
        for base in list(inserts[0]) + [root] + self.py_cmd["path"]:
            if base == PY_PATH_UNREAD and not self.plain:
                return False  # where Python looks from here on is not known (exported_path)
            found = self.raw_resolve(base, module) if isinstance(base, tuple) else self.resolve_in(base, 0, module, names)
            if found is not None:
                return found
        if self.placed(module.split(".")[0], root):
            return []
        for base in inserts[1]:
            found = self.raw_resolve(base, module) if isinstance(base, tuple) else self.resolve_in(base, 0, module, names)
            if found is not None:
                return found
        return False

    def raw_resolve(self, base, module):
        """resolve_in for a sys.path entry kept as the words written (("raw", word), py_inserts): the
        module a script on disk wrote there (raw_module, #2854), else None, as for a folder without it."""
        key = self.raw_module(base[1], module)
        return [key] if key else None

    def placed(self, top, root):
        """Whether a top level Python module is the standard library or an installed package: built
        in, named in this python's standard library list, or found (not imported) on its own sys.path
        past this hooks folder, in the site-packages of a virtual environment the command's
        interpreter belongs to (typed, or the #! of a script run by its path, claude-config#3144),
        the session's VIRTUAL_ENV, or the nearest .venv or venv folder above
        the script or the command's directory."""
        if top in sys.builtin_module_names or top in getattr(sys, "stdlib_module_names", ()):
            return True
        here = os.path.realpath(os.path.dirname(os.path.abspath(__file__)))
        dirs = [p for p in sys.path[1:] if p and os.path.realpath(p) != here]
        envs = []
        interp = self.py_cmd.get("interp")
        if interp and "/" in interp:
            envs.append(os.path.dirname(os.path.dirname(self.resolve(interp, self.py_cmd["cwd"]))))
        if os.environ.get("VIRTUAL_ENV"):
            envs.append(os.environ["VIRTUAL_ENV"])
        for start in (root, self.py_cmd["cwd"]):
            d = os.path.abspath(start) if start else None
            while d:
                for name in (".venv", "venv"):
                    if os.path.isfile(os.path.join(d, name, "pyvenv.cfg")):
                        envs.append(os.path.join(d, name))
                up = os.path.dirname(d)
                d = None if up == d else up
        for env in envs:
            dirs += sorted(glob.glob(os.path.join(env, "lib", "python*", "site-packages")))
        try:
            return importlib.machinery.PathFinder.find_spec(top, dirs) is not None
        except (ImportError, ValueError):
            return False

    def py_inserts(self, text, cur, inserts):
        """Add to inserts the folders text's sys.path changes name: sys.path.insert(n, x) in front,
        sys.path.append(x), sys.path.extend([...]) and site.addsitedir(x) behind. x is evaluated
        when it is a literal or built from __file__ (os.path.dirname, os.path.join, abspath, Path(...)
        .parent, / and the like), or from sys.argv[n] or os.environ where the command hands python a
        value py_args can work out (claude-config#2449); a relative result is relative to the command's
        directory, as Python takes it. A change the gate cannot evaluate adds nothing, and an import
        only it would place is then placed nowhere and refused."""
        # What the text adds depends on the text, its file, and the command's directory, arguments,
        # environment and words as written, and whether the script is on disk: worked out once for
        # each, since a script is judged again wherever it is sourced or its function called
        # (claude-config#5387). Each folder is then added as the reading adds it, where it is not
        # there already.
        cmd = self.py_cmd
        key = (text, cur, cmd["cwd"], tuple(cmd.get("argv") or ()), tuple(sorted((cmd.get("env") or {}).items())),
               tuple(cmd.get("argv_raw") or ()), bool(self.shell.get("on_disk")))
        try:
            made = self.inserts_memo.get(key)
        except TypeError:
            key = made = None
        if made is None:
            made = self.py_inserts_read(text, cur)
            if key is not None:
                self.inserts_memo[key] = made
        for side, p in made:
            if p not in inserts[side]:
                inserts[side].append(p)

    def py_inserts_read(self, text, cur):
        """py_inserts' reading of text: each folder it adds, as (0 for in front, 1 for behind, the
        folder), in the order the reading adds them."""
        out = []
        try:
            # The assignments and calls of text in the order they are written, found once for a text.
            nodes = py_read(text, "path changes", lambda: tuple(sorted(
                (n for n in py_nodes(text) if isinstance(n, (ast.Assign, ast.Call))),
                key=lambda n: (n.lineno, n.col_offset))))
            # Whether any of them changes sys.path at all, found once for a text: most code does not,
            # and then nothing it assigns matters.
            changes = py_read(text, "changes sys.path", lambda: any(
                isinstance(n, ast.Call) and (isinstance(n.func, ast.Attribute) and Judge.dotted(n.func.value) == "sys.path"
                                             or Judge.dotted(n.func) in ("site.addsitedir", "addsitedir"))
                for n in nodes))
        except (SyntaxError, ValueError):
            return ()
        if not changes:
            return ()
        cwd = self.py_cmd["cwd"]
        known = {}  # NAME = <path expression> assignments, as far as each has been read
        for node in nodes:
            if isinstance(node, ast.Assign):
                for t in node.targets:
                    if isinstance(t, ast.Name):
                        v = self.py_path_expr(node.value, cur, cwd, known)
                        if v is None:
                            known.pop(t.id, None)
                        else:
                            known[t.id] = v
                continue
            f, args = node.func, node.args
            name = self.dotted(f)
            if isinstance(f, ast.Attribute) and self.dotted(f.value) == "sys.path":
                if f.attr == "insert" and len(args) == 2:
                    where, exprs = 0, [args[1]]
                elif f.attr == "append" and args:
                    where, exprs = 1, [args[0]]
                elif f.attr == "extend" and args and isinstance(args[0], (ast.List, ast.Tuple)):
                    where, exprs = 1, list(args[0].elts)
                else:
                    continue
            elif name in ("site.addsitedir", "addsitedir") and args:
                where, exprs = 1, [args[0]]
            else:
                continue
            for e in exprs:
                p = self.py_path_expr(e, cur, cwd, known)
                if p:
                    p = os.path.normpath(p if os.path.isabs(p) else os.path.join(cwd, p))
                    out.append((where, p))
                elif self.shell.get("on_disk") and isinstance(e, ast.Subscript) and self.dotted(e.value) == "sys.argv" \
                        and isinstance(e.slice, ast.Constant) and type(e.slice.value) is int and e.slice.value > 0:
                    # sys.argv[n] the command hands as words py_args cannot work out: kept as written,
                    # in its place, for a module a script on disk wrote there by the same words
                    # (raw_module, #2854). Every other import is placed as before.
                    raws = self.py_cmd.get("argv_raw") or ()
                    raw = raws[e.slice.value] if e.slice.value < len(raws) else None
                    if raw:
                        out.append((where, ("raw", raw)))
        return tuple(out)

    @staticmethod
    def dotted(node):
        """a.b.c for a Name or an Attribute chain, else None."""
        out = []
        while isinstance(node, ast.Attribute):
            out.append(node.attr)
            node = node.value
        if isinstance(node, ast.Name):
            return ".".join([node.id] + out[::-1])
        return None

    def py_path_expr(self, e, cur, cwd, known=None):
        """The path a sys.path expression names, or None when it is not one this can evaluate. known
        holds the module's NAME = <path> assignments read so far (HERE = os.path.dirname(__file__))."""
        known = known if known is not None else {}
        ev = lambda n: self.py_path_expr(n, cur, cwd, known)  # noqa: E731
        whole = lambda p: os.path.normpath(os.path.join(cwd, os.path.expanduser(p)))  # noqa: E731
        if isinstance(e, ast.Constant) and isinstance(e.value, str):
            return e.value
        if isinstance(e, ast.Name):
            return cur if e.id == "__file__" else known.get(e.id)  # __file__ is None for inline code
        if isinstance(e, ast.BinOp) and isinstance(e.op, ast.Add):
            a, b = ev(e.left), ev(e.right)
            return a + b if a is not None and b is not None else None
        if isinstance(e, ast.Attribute) and e.attr == "parent":
            v = ev(e.value)
            return os.path.dirname(whole(v)) if v else None
        if (isinstance(e, ast.Subscript) and isinstance(e.value, ast.Attribute) and e.value.attr == "parents"
                and isinstance(e.slice, ast.Constant) and isinstance(e.slice.value, int) and e.slice.value >= 0):
            v = ev(e.value.value)  # Path(__file__).resolve().parents[1]
            if not v:
                return None
            v = whole(v)
            for _ in range(e.slice.value + 1):
                v = os.path.dirname(v)
            return v
        if isinstance(e, ast.Subscript) and isinstance(e.slice, ast.Constant):
            # sys.argv[n] and os.environ["X"]: what the command hands this python, where py_args could
            # work it out (claude-config#2449); None, so placed nowhere, where it could not.
            base, key = self.dotted(e.value), e.slice.value
            if base == "sys.argv" and isinstance(key, int) and not isinstance(key, bool) and key >= 0:
                argv = self.py_cmd.get("argv") or ()
                return argv[key] if key < len(argv) else None
            if base == "os.environ" and isinstance(key, str):
                return (self.py_cmd.get("env") or {}).get(key)
            return None
        if isinstance(e, ast.BinOp) and isinstance(e.op, ast.Div):
            a, b = ev(e.left), ev(e.right)
            return os.path.join(a, b) if a and b else None
        if not isinstance(e, ast.Call):
            return None
        method = e.func.attr if isinstance(e.func, ast.Attribute) else None
        last = (self.dotted(e.func) or "").rsplit(".", 1)[-1]
        vals = [ev(a) for a in e.args]
        if any(v is None for v in vals):
            return None
        if self.dotted(e.func) in ("os.environ.get", "os.getenv") and len(vals) == 1:
            return (self.py_cmd.get("env") or {}).get(vals[0])
        if method in ("resolve", "absolute", "expanduser") and not vals:
            v = ev(e.func.value)  # Path(...).resolve()
            return whole(v) if v else None
        if method == "joinpath":
            v = ev(e.func.value)
            return os.path.join(v, *vals) if v else None
        if last == "getcwd" and not vals:
            return cwd
        if not vals:
            return None
        if last == "join":
            return os.path.join(*vals)
        if last == "dirname":
            return os.path.dirname(vals[0])
        if last in ("abspath", "realpath", "normpath", "expanduser"):
            return whole(vals[0])
        if last in ("Path", "PurePath", "str", "fspath"):
            return vals[0]
        return None

    # A shell variable's value, for the folder a Python import is placed in (claude-config#2449).
    #
    # tests/test-mods.sh sets ROOT="$(cd "$DIR/.." && pwd)" at its top and runs
    # `python3 - "$ROOT/tools/lib" <<'PY'`, whose code does sys.path.insert(0, sys.argv[1]) and imports
    # ts_source. The gate refuses an import it cannot place (#2358), so it refused the whole suite
    # until it could work out what "$ROOT/tools/lib" holds. A value is worked out only where it is
    # certain what the variable holds when python starts (sh_walk), from the few forms the scripts
    # use: literals, quotes, other such variables, BASH_SOURCE, and $(pwd), $(dirname X) and
    # $(cd X && pwd). Anything else is None, and an entry built from None is placed nowhere, so the
    # import is refused as before: this only ever places more imports, each judged like any other.
    #
    # The same values work out the path a script sources, and a sourced path that cannot be worked
    # out is refused (claude-config#2465), so the resolver also reads the forms this repository's
    # scripts use: a `local` set in a function (lib/suite-deadline.sh's `local ... _sd_reader=...`),
    # ${X%/*} and ${X:-default}, and a name set more than once where the last set always runs (the
    # HOOK_DIR idiom: a case on BASH_SOURCE, then cd ... && pwd). A value is known only over the part
    # of the text where it is certain (sh_walk), so each command is looked up by where it is (at).

    def sh_note(self, text, words, assigns, d):
        """Note a command that only sets one variable (NAME=value, or export NAME=value): pending, for
        sh_source_var, and exported, for the environment py_args hands a python command."""
        lines = [a for a in assigns.split("\n") if a.strip()]
        if not words and len(lines) == 1:
            name, exported = lines[0].split("=", 1)[0], False
        elif words[:1] == ["export"] and len(words) == 2 and "=" in words[1] and not lines:
            name, exported = words[1].split("=", 1)[0], True
        else:
            return
        if not SH_PLAIN_NAME.fullmatch(name):
            return
        self.shell["pending"][name] = (text, d)
        if exported:
            self.shell["exported"].add(name)

    def sh_ctx_known(self):
        """sh_walk's result for the text being read, worked out the first time it is asked for."""
        ctx = self.shell
        if ctx["known"] is None:
            ctx["known"] = self.sh_known(ctx["text"], ctx["cwd"], ctx["script"], ctx["cwd_known"])
        return ctx["known"]

    def sh_var(self, name):
        """The value of a variable the text being read set, at the command being read, or None where
        it is not certain."""
        if self.shell["at"] is None:
            return None
        return self.sh_at(self.sh_ctx_known(), name, self.shell["at"])

    def sh_cwd(self, d):
        """d, the directory the command being read runs in, where that is certain; else
        SH_UNKNOWN_DIR. commands() follows every cd in the text, one in a branch or a function
        included, so it is certain only where sh_walk found it so (sh_cwd_at), and only where the
        text's own start was."""
        ctx = self.shell
        if not ctx["cwd_known"] or ctx["at"] is None or not self.sh_cwd_at(self.sh_ctx_known(), ctx["at"]):
            return SH_UNKNOWN_DIR
        return self.sh_dir(d)

    def sh_cwd_at(self, known, at):
        """Whether sh_walk found the directory certain at offset at: before where the walk ended, in no
        function body (which runs wherever it is called from), and past no cd that may have failed.
        The spans are put in order once for each walk's result, and at found among them by bisection:
        asked of every word of every command, a scan of claude-sync's 300 function bodies each time was
        a tenth of judging a claude-sync line (claude-config#2918)."""
        if at >= known["top"]:
            return False
        got = self.cwd_spans.get(id(known))
        if got is None or got[0] is not known:
            spans = sorted(known["lost"] + known["bodies"])
            reach, most = [], None
            for _, b in spans:
                most = b if most is None or b > most else most
                reach.append(most)
            got = self.cwd_spans[id(known)] = (known, [a for a, _ in spans], reach)
        _, starts, reach = got
        k = bisect.bisect_right(starts, at)
        return not (k and reach[k - 1] > at)

    @staticmethod
    def sh_dir(d):
        """d where it can be a directory a command is certain to run in, else SH_UNKNOWN_DIR: not one
        named by a variable or a substitution (commands() keeps cd "$X" as written), not `cd -`, and
        one that is there, since a cd into a folder that is not fails and the shell stays put."""
        if not d:
            return d  # the directory the text was started in
        if "$" in d or "`" in d or d == "-" or not os.path.isdir(d):
            return SH_UNKNOWN_DIR
        return d

    @staticmethod
    def sh_cd_works(d):
        """Whether a cd into d, as sh_walk's where() gives it, certainly works: d is a folder that is
        there and can be entered (claude-config#2910). Not the directory the text was started in,
        where no cd was read, and not one where() could not settle."""
        return bool(d) and d != SH_UNKNOWN_DIR and os.access(d, os.X_OK)

    @staticmethod
    def sh_at(known, name, at):
        """The value sh_walk found certain for name at offset at in its text, or None."""
        for a, b, v in known["regions"].get(name, ()):
            if a <= at < b:
                return v
        return None

    def sh_source_var(self, name):
        """sh_var for a sourced file's path, HOME taken from the session where the text never binds it,
        and $0, $1... from the arguments of the `bash -c` string being read (sh_positional)."""
        pos = self.shell.get("positional")
        if pos is None and name.isdigit():
            # A script's own, for the word of a source command alone (lib/script-params.py, #3395).
            pos = self.source_word_params()
        if pos is not None and name.isdigit():
            return pos[int(name)] if int(name) < len(pos) else None
        if name == "0":
            return self.shell.get("zero")  # a script's $0 is the word that ran it (#2913)
        return self.sh_home(name, self.shell["text"], self.sh_var(name))

    # What may stand in front of the shell in a `bash -c` command whose arguments are worked out: a
    # program that runs the shell with exactly the words after it. Anything else (xargs, find -exec,
    # parallel) adds or replaces the string's arguments, so they are not known.
    SH_POS_LAUNCHERS = {"env", "command", "exec", "nohup", "time"}

    def sh_positional(self, text, d):
        """The positional parameters ($0, $1, ...) the string of `bash -c '<string>' a0 a1 ...` sees,
        each worked out from the command's own place (None where it cannot be); None for any other
        form (claude-config#2538). The string must be single quoted, so its $1 is the string's own and
        not the outer shell's, and hold no loop or function before its last use of a positional, as
        inside one $1 can mean another value (one after every use changes none of them); a word that
        may split into several leaves it and every one after it unknown. A backslash newline is gone
        before the words are read (`bash -c \\` with the string on the next line)."""
        toks, raw = self.sh_tokens(self.sw.join_continuations(text).strip()), []
        i = 0
        while i < len(toks):
            kind, t = toks[i]
            if kind == "op":
                if not SH_REDIRECT.fullmatch(t):
                    break
                i += 2
                continue
            raw.append(t)
            i += 1
        k, env = 0, False
        while k < len(raw):
            if raw[k] in self.SH_POS_LAUNCHERS:
                env = raw[k] == "env"
            elif env and raw[k] == "-u" and k + 1 < len(raw):
                k += 1  # env -u NAME takes the name after it
            elif not (re.match(r"[A-Za-z_]\w*=", raw[k]) or (env and raw[k] == "-i")):
                break
            k += 1
        if k >= len(raw) or (raw[k] not in ('"$BASH"', "$BASH") and os.path.basename(raw[k].strip("'\"")) not in SHELLS):
            return None
        k += 1
        while k < len(raw) and re.fullmatch(r"-[A-Za-z]+", raw[k]) and "c" not in raw[k]:
            k += 1
        if k >= len(raw) or not re.fullmatch(r"-[A-Za-z]*c[A-Za-z]*", raw[k]) or k + 1 >= len(raw):
            return None
        code = raw[k + 1]
        if not (len(code) >= 2 and code[0] == code[-1] == "'" and "'" not in code[1:-1]):
            return None
        body = code[1:-1]
        loop = re.search(r"(?<![\w-])(for|while|until|select|function)(?![\w-])|\(\s*\)", body)
        if loop and re.search(r"\$(?:[0-9@*#]|\{[#!]?[0-9@*#])", body[loop.start():]):
            return None
        out = []
        for w in raw[k + 2:]:
            v, splits = self.sh_word(w, d, self.sh_var, self.shell["script"], False)
            if v is None or splits:
                out.append(None)
                break
            out.append(v)
        return out

    def sh_keeps_positional(self, text, d):
        """Whether a command of a `bash -c` string certainly leaves its positional parameters as they
        were: not shift or a set that can set them, and not a sourced file (which shares them, and
        may do either) unless that file is one sh_file_keeps_positional finds to keep them."""
        words = self.sw.command_words(self.sw.command_rest(text)[0])
        if not words:
            return True
        if words[0] == "shift":
            return False
        if words[0] == "set":
            # Only options (set -e, set -o pipefail) leave them; any operand or -- sets them.
            return all(re.fullmatch(r"[-+][A-Za-z]+", w) or words[j - 1] in ("-o", "+o")
                       for j, w in enumerate(words[1:], 1))
        if words[0] not in (".", "source"):
            return True
        wd = self.sh_cwd(d)
        v, bad = self.sh_source_word(text, wd, self.sh_source_var, self.shell["script"])
        if bad or v is None:
            return False
        return self.sh_file_keeps_positional(self.resolve(v, d), d, wd != SH_UNKNOWN_DIR, v, 0, set())

    # What can move a sourced file's caller's positional parameters with no shift or set in the
    # file's own text (claude-config#3474): eval, whose text is read nowhere here, and a dot command
    # or source, whose file is another text. A dot is one standing as a word of its own with a word
    # after it, in quotes or behind a backslash too, so `find . -name x` is one as well: each is
    # only a place to look at, and sh_file_keeps_positional says what the command there is.
    SH_POS_UNSEEN = re.compile(
        r"""(?<![\w-])(?:eval|source)(?![\w-])|(?<![^\s;&|()`])[\\'"$]*\.['"]*[ \t]+(?![;&|)])\S""")

    def sh_file_keeps_positional(self, path, cwd, cwd_known, word, depth, seen):
        """Whether a file read in with . or source certainly leaves its caller's positional
        parameters as they were: its text holds no shift and no set that can set them, and every
        eval and every read of another file in it is accounted for (claude-config#3474). An eval's
        text is not read here, and a second file is another text, so a file whose own words moved
        nothing was taken to keep them while the shell had moved on: `eval "$PREPARE"`, and
        `. lib/mover.sh` whose file is the one line shift, each read in before `. "$1/lib/x.sh"`,
        had the gate read one x.sh while bash and zsh read in another (measured 2026-11-24).

        One is accounted for inside a function's body, a subshell or a substitution, which have
        positional parameters of their own, or where it is a read of a file whose path is worked
        out from this file's own variables (sh_known; word is its BASH_SOURCE, cwd the directory
        it runs in) and which, followed the same way to its end, keeps them too. Anything else is
        not: an eval at the file's top level, a read behind `command` or in quotes, one whose path
        is not certain or names no file, a file past MAX_DEPTH, and a word the reader places in no
        command. A file read already from the same directory under the same name, further up or
        before, answered there for its own text; from another directory it is read again, as a
        relative path in it names another file there."""
        real = os.path.realpath(path)
        once = (real, cwd, cwd_known, word)
        if once in seen:
            return True
        if depth > MAX_DEPTH:
            return False
        seen.add(once)
        if depth:
            self.tick(path)
        try:
            text = self.content(real).decode("utf-8", "replace")
        except OSError:
            return False
        # Comments, which say "set" in prose, are left out: the ones the reader itself reads as
        # comments, and of those only one that starts the text or follows white space. A pattern
        # took every # after white space for one, quoted or not, so a quoted # before a shift on
        # its line hid the shift, and the string's $1 stayed where the shell had moved on
        # (claude-config#3464). A file the reader cannot read is not known to keep them.
        try:
            body = self.sw.uncommented(text, spaced=True)
        except self.sw.Unreadable:
            return False
        # shift, or a set with an operand or -- after any options (set -e -- x sets them too).
        if re.search(r"(?<![\w-])(shift|set(?:\s+[-+][A-Za-z]+)*\s+(?:--|[^-+\s]))", body):
            return False
        places = [m.start() for m in self.SH_POS_UNSEEN.finditer(body)]
        if not places:
            return True  # most files: nothing more is read or worked out for them
        if text == self.shell["text"]:
            return False  # the text being read, whose walk takes up that text's own $1 (#3395)
        try:
            cmds, parts = self.parsed(text, cwd)
        except self.sw.Unreadable:
            return False
        items = list(zip(cmds, parts))
        struct = self.sh_struct_of(text, cwd, items)
        known, followed = None, set()
        for at in places:
            # The command the word is in: the innermost, as a substitution's is inside another's.
            k = max((j for j, p in enumerate(parts) if p["start"] <= at < p["end"]),
                    key=lambda j: parts[j]["start"], default=None)
            if k is None:
                return False
            (d, t), p = items[k]
            if len(p["scope"]) > 1 or k in followed:
                continue
            if struct and struct[0][k] and any(struct[1][b]["kind"] == "func" for b in struct[0][k][0]):
                continue
            head = SH_CASE_PATTERN.sub("", self.sh_strip_openers(t), count=1)
            if self.sh_source_target(head) is None:
                return False
            if known is None:
                known = self.sh_known(text, cwd, word, cwd_known, depth)
            wd = self.sh_dir(d) if cwd_known and self.sh_cwd_at(known, p["start"]) else SH_UNKNOWN_DIR
            # Only what this file's own text makes certain: its $1 is the caller's, and its HOME may be.
            v, bad = self.sh_source_word(head, wd, lambda n, at=p["start"]: None if n[:1].isdigit() else
                                         self.sh_at(known, n, at), word)
            if bad or v is None or not self.is_file(self.resolve(v, d)):
                return False
            if not self.sh_file_keeps_positional(self.resolve(v, d), d, wd != SH_UNKNOWN_DIR, v, depth + 1, seen):
                return False
            followed.add(k)
        return True

    def sh_home(self, name, text, v):
        """v, or for HOME unknown in a text that never binds it, the session's HOME: the command runs
        with the session's HOME, and `. "$HOME/.cargo/env"` is common."""
        if v is None and name == "HOME" and not self.sh_binds("HOME", text):
            return os.environ.get("HOME") or None
        return v

    def sh_source_word(self, text, wd, var, script):
        """The path a source or . command reads, as its BASH_SOURCE will be: (word, False); (None, True)
        where it cannot be worked out; (None, False) for a command that is not one, or names nothing.
        wd is the directory it runs in, SH_UNKNOWN_DIR where that is not certain, and a relative path
        there cannot be worked out. A literal path is the word as written, ~ expanded where it is
        read; one built from a variable or a substitution is worked out with var (claude-config#2465)."""
        raw = self.sh_source_target(text)
        if raw is None:
            return None, False
        if re.search(r"[$`]", raw):
            v, splits = self.sh_word(raw, wd, var, script, False)
            if v is None or splits:
                return None, True
        else:
            words = self.words_of(self.rest_of(text)[0])
            if len(words) < 2:
                return None, False
            v = words[1]
        if not os.path.isabs(os.path.expanduser(v)):
            self.dir_reads += 1  # the directory decides whether it is worked out (lib/walk-once.py)
            if wd == SH_UNKNOWN_DIR:
                return None, True
        return v, False

    def sh_pythonpath(self, value, text, d):
        """A PYTHONPATH value with its variables worked out from the command's own text, where they can
        be; otherwise the value as it was, whose $ entries py_path leaves out."""
        if "$" not in value:
            return value
        m = re.search(r"(?<![\w$])PYTHONPATH=", text)
        if not m:
            return value
        end = self.sh_word_end(text, m.end())
        v = self.sh_word(text[m.end():end], d, self.sh_var, self.shell["script"], True)[0]
        return value if v is None else v

    # The commands of s read from cwd, and where each is in s: (commands, parts), as the reader's
    # commands() gives them, which load_reader has read each text once in a run (remember_readings).
    # Each caller gets lists of its own.
    def parsed(self, s, cwd):
        parts = []
        return self.sw.commands(s, cwd, parts=parts), parts

    # sh_known(s, cwd, script, cwd_known, depth), which every reader of a text's variables asks, is
    # sh_walk() worked out once for each text and kept for every directory the text is read from
    # where the walk never turned on its own (lib/walk-once.py, claude-config#4328).
    def sh_walk(self, s, cwd, script, cwd_known, depth):
        """What is certain about the variables in s: {"regions": {name: [(start, end, value)]}, "top",
        "lost", "bodies"}, each value certain for every command starting from start to before end.
        The directory a command runs in is certain before top, outside every span in lost, and
        outside every function body (bodies), which runs wherever its function is called from.

        The walk follows s in order, to top: the end of s, or the first command whose effect it
        cannot follow. A command at the top level is followed as it happens:
          - NAME=value (export NAME=value) sets NAME, worked out from what is known at that point;
          - `test || NAME=value` and `test && NAME=value` set it where the test ([ or test comparing
            known values) says it runs, and leave it unknown where nothing says (lib/suite-deadline.sh:
            `[ "$D" != "${BASH_SOURCE[0]}" ] || D=.`); any other command chained after && or ||
            leaves what it binds unknown;
          - a case on a known word whose branches only set names runs the branch its patterns pick
            (sh_case: the HOOK_DIR idiom);
          - any other compound command (if, a loop, a case, a { } group) is stepped over: every name
            bound inside it is unknown from where it starts, and what it sources or calls is followed
            as below;
          - a for loop over words written out, its name bound by nothing in it, has each path it
            sources worked out once for each word, and each file read (lib/sh-walk-shapes.py, #2912);
          - a function definition runs nothing, so it is stepped over; a call to a function of s
            leaves every name its body binds unknown (NAME=value in front of one of its commands
            binds nothing, #2912), and ends the walk where the body sources a file, binds a name
            through a variable, or calls a function of s that does. A function of s that evaluates
            its own argument is read as a sourced file's is (sh_evaluator, #2912);
          - a pipeline's commands and a backgrounded one run in shells of their own, as a subshell's
            do, and set nothing here (unless the script turns on lastpipe);
          - a sourced file whose path is worked out leaves every name it binds (it, or a file it
            sources, sh_bound_in) unknown from then on, since it can define a function that sets the
            name later; one whose path is not, eval, or a name bound through a variable (read "$n",
            printf -v "$n", declare -n...) ends the walk, and nothing known before lasts past it;
          - any other command that binds a name (read, for, unset, local...) leaves it unknown;
          - a cd that may not have run (chained, piped, or in a compound) leaves the directory unknown
            from then on, except that the commands joined to `cd X` by && run only where it worked,
            and `cd X || exit` and `cd X || { ...; exit; }` end the script where it did not; a cd
            joined by && alone to the commands before it (`mkdir -p o && cd X && ...`) is read as
            one at the start of its list is, since nothing after it runs unless it ran (#2913);
          - a cd that starts its list into a folder that is there and can be entered works, so a
            NAME=value joined straight to it by && is certain to run, and the commands after its
            chain run in that folder: Dan's decision of 2026-11-14 (claude-config#2910), reversing
            #2785's reading of `cd X && S=...` as an assignment that may be skipped. Joined to
            anything else, after a cd that may not run, or after one into a folder that is not
            there, the assignment may still be skipped.
        Inside a function body only a value that lasts to the end of s holds, as the body runs when
        the function is called. A value lasts to the end of s where nothing else in s binds the name
        (a NAME=value in front of a command that is not a special builtin or a function of s sets it
        for that command alone, so it does not count), nothing the walk did not follow binds a name
        through a variable, and no file sourced where the walk did not follow it (in a function body,
        or past top) binds it, those paths worked out from these same values. A `local` set in a
        function adds a value of its own (sh_locals)."""
        try:
            cmds, parts = self.parsed(s, cwd)
        except self.sw.Unreadable:  # a text the reader cannot read; any other error is a fault (#2573)
            return {"regions": {}, "top": 0, "lost": [], "bodies": []}
        items = list(zip(cmds, parts))
        # What lib/walk-once.py needs to give this walk again for another directory (#4328): the
        # commands it read, each reading of a sourced file it makes (walk_bound) and its evals as
        # the walk starts. frame is None for a walk nothing keeps.
        frame = self.walk_frames[-1] if self.walk_frames else None
        if frame is not None:
            frame["shape"] = ([t for _, t in cmds], parts)
        struct = self.sh_struct_of(s, cwd, items)
        rows, blocks = struct if struct else (None, None)
        allnames = set(sh_assigns_of(s)[1])
        funcs = self.sh_funcs(s)
        shopt = sh_runs_shopt(s)
        env, since, regions, spans, tainted, handled = {}, {}, {}, {}, set(), set()
        lost = [] if cwd_known else [(0, len(s))]
        bodies, fbody = [], {}
        for blk in blocks or ():
            if blk["kind"] == "func":
                o, c = blk["open"], blk["close"]
                bodies.append((items[o][1]["start"], items[c][1]["end"]))
                fbody.setdefault(blk["name"], []).append((o, c))

        def head_of(k):
            if rows and rows[k] is None:
                return ""  # a subshell's or a substitution's command, which no block test reads
            return rows[k][1] if rows else items[k][0][1].strip()

        def where(d, at):
            if at >= top or any(a <= at < b for a, b in lost + bodies):
                return SH_UNKNOWN_DIR
            return self.sh_dir(d)

        def strayed(at):
            """Whether the walk itself lost the directory at offset at, however certain the
            directory it started in was: where() less that, and less whether the folder is there."""
            return at >= top or any(a <= at < b for a, b in lost[0 if cwd_known else 1:] + bodies)

        def cd_works(d, at):
            self.dir_reads += 1  # the directory decides it (lib/walk-once.py)
            return self.sh_cd_works(where(d, at))

        def look(n):
            if n == "0":
                return self.script_zero(s)  # the script's own $0 (lib/script-params.py, #3395)
            return self.sh_home(n, s, env.get(n))

        def setv(n, v, at):
            if env.get(n) is not None:
                regions.setdefault(n, []).append((since[n], at, env[n]))
            env[n], since[n] = (None if n in tainted else v), at

        own, reached, evals = {}, {}, {}
        # A function of s that evaluates one of its own arguments (sh_evaluator) is read as one a
        # sourced file defines is: each call evaluates what it is handed, followed where that is
        # written out and refused where it is not, and its own eval binds nothing (#2912). Its for
        # loops over words written out are read once for each word (lib/sh-walk-shapes.py).
        self_evals = set()
        for blk in blocks or ():
            for k in range(blk["open"], blk["close"] + 1) if blk["kind"] == "func" else ():
                if len(items[k][1]["scope"]) == 1 and re.match(r"eval\s", self.sh_strip_openers(items[k][0][1])):
                    ev = self.sh_evaluator(s, items, struct, k)
                    if ev and ev[0] in fbody:
                        evals.setdefault(ev[0], set()).add(ev[1])
                        self_evals.add(k)
        if frame is not None:
            frame["evals"] = {f: set(v) for f, v in evals.items()}
        loops = self.sh_for_loops(s, items, blocks)
        allnames |= {lp[2] for lp in loops}  # so what a call or a sourced file binds is asked of them too
        # A loop whose name something in its body may set has values the walk cannot trust (spoiled),
        # and one a sourced path was worked out from (used): setting a used one ends the walk.
        spoiled, used = set(), set()

        def spoil(names, at):
            """Mark the loops around offset at whose name is among names spoiled: "dead" where a path
            was already worked out from one of them, else None."""
            hit = [lp for lp in loops if lp[4] <= at < lp[5] and lp[2] in names]
            spoiled.update(lp[0] for lp in hit)
            return "dead" if any(lp[0] in used for lp in hit) else None

        # What the body of the function of s named name does by itself: (the names it can bind,
        # whether it sources a file or binds a name through a variable, the functions of s it
        # calls). Worked out once for each function.
        def body_of(name):
            if name not in own:
                bound, more, callees = set(), False, []
                for o, c in fbody.get(name, ()):
                    body = s[items[o][1]["start"]:items[c][1]["end"]]
                    # NAME=value in front of one of its commands sets NAME for that command alone (#2912).
                    sets = self.sh_one_command_sets(
                        [head_of(k) for k in range(o, c + 1) if len(items[k][1]["scope"]) == 1], funcs)
                    bound |= {n for n in self.sh_binds_any(allnames, body) if self.sh_binds(n, body, sets.get(n, 0))}
                    for k in range(o, c + 1):
                        if len(items[k][1]["scope"]) > 1 or k in self_evals:
                            continue
                        h = head_of(k)
                        words = self.words_of(self.rest_of(h)[0])
                        if self.sh_source_target(h) is not None or self.sh_indirect(h) or \
                                self.sh_eval_unsafe(h, evals, items[k][0][0]):
                            more = True
                        elif words and words[0] in fbody:
                            callees.append(words[0])
                        for lit in self.sh_eval_call(h, evals) or ():
                            callees += [w[0] for w in (self.sw.command_words(self.sw.command_rest(x)[0])
                                                       for x in self.sh_lit_heads(lit, items[k][0][0]) or ())
                                        if w and w[0] in fbody]
                own[name] = (bound, more, callees)
            return own[name]

        def calls(name):
            """(the names a call to the function of s named name can bind, whether it can do more than
            that: source a file, bind a name through a variable, or call a function of s that does)."""
            # A call takes in every function it reaches, each once. Followed again down every path
            # of calls to it, a chain of functions that each call the next twice cost two to the
            # power of its length, and the merge helper's own functions were walked 2,430 times for
            # one judgement (claude-config#2576). What is reached is the same either way.
            if name not in reached:
                bound, more, todo, seen = set(), False, [name], set()
                while todo:
                    f = todo.pop()
                    if f in seen:
                        continue
                    seen.add(f)
                    b, m, callees = body_of(f)
                    bound, more = bound | b, more or m
                    todo += callees
                reached[name] = (bound, more)
            return reached[name]

        def effects(d, head, p, run, when=None):
            """Follow one command: None, or "stop" or "dead" where the walk ends at it ("dead": and
            nothing known lasts past it). run is True where it certainly runs, None where it may not;
            when is where what it changes is changed from (the end of the command, or the start of
            the compound holding it, which can run it more than once)."""
            w = p["end"] if when is None else when

            def here(n):  # $1... too, where the command is before anything that could change them (#3395)
                return self.script_param(n, s, p["start"]) if n.isdigit() else look(n)
            # The names of the for loops around it whose values the walk tries in turn (#2912): a
            # command that may set one spoils that loop (spoil), as a path built from it next is not
            # the word.
            own_names = {lp[2] for lp in loops if lp[4] <= p["start"] < lp[5]}
            a = self.sh_assignment(head)
            if a:
                if a[0] in own_names and spoil({a[0]}, p["start"]):
                    return "dead"
                spans.setdefault(a[0], []).append((p["start"], p["end"]))
                setv(a[0], self.sh_word(a[1], where(d, p["start"]), here, script, True)[0] if run else None, w)
                return None
            rest, _ = self.rest_of(head)
            words = self.words_of(rest)
            if self.sh_indirect(head):
                return "dead"
            # A call to a function a sourced file, or s itself (#2912), defined to evaluate its
            # argument here (hang_wait): what it evaluates is followed as though written in its place
            # (claude-config#2538).
            if self.sh_eval_unsafe(head, evals, d):
                return "dead"
            for lit in self.sh_eval_call(head, evals) or ():
                for h in self.sh_lit_heads(lit, d):
                    a = self.sh_assignment(h)
                    res = (spoil({a[0]}, p["start"]) or setv(a[0], None, w)) if a else effects(d, h, p, None, w)
                    if res:
                        return res
            wd = where(d, p["start"])
            v, bad = self.sh_source_word(head, wd, here, script)
            # Inside a for loop over words written out, the path is worked out once for each (#2912).
            usable = [lp for lp in loops if lp[0] not in spoiled]
            each = self.sh_source_each(head, wd, here, script, usable, p["start"]) if bad else None
            if bad and each is None:
                return "dead"
            if each is not None:
                used.update(lp[0] for lp in usable if lp[4] <= p["start"] < lp[5])
            if v is not None or each is not None:
                had = {f: set(ns) for f, ns in evals.items()}
                for word in [v] if each is None else each:
                    path = self.resolve(word, d)
                    if not self.is_file(path):
                        return "dead"
                    how = ("walk", next(k for k, it in enumerate(items) if it[1] is p), strayed(p["start"]))
                    for n in self.walk_bound(how, path, allnames, d, wd != SH_UNKNOWN_DIR, word, depth + 1, evals):
                        if n in own_names and spoil({n}, p["start"]):
                            return "dead"
                        tainted.add(n)
                        setv(n, None, w)
                if evals != had:
                    own.clear()  # what a function of s does depends on what it can call
                    reached.clear()
                return None
            named = [x for x in words if x in fbody] if words[:1] == ["trap"] else \
                words[:1] if words and words[0] in fbody else []
            for f in named:
                b, more = calls(f)
                if more:
                    return "stop"
                if b & own_names and spoil(b, p["start"]):
                    return "dead"
                for n in b:
                    setv(n, None, w)
            judged = rest if words and words[0] not in SH_SPECIAL and words[0] not in funcs else head
            for n in [n for n in env if n in judged and self.sh_binds(n, judged)]:
                setv(n, None, w)
            return None

        def compound(i, j):
            """Step over the compound command from items[i] to items[j]: None, "stop" or "dead"."""
            start = items[i][1]["start"]
            inner = [k for k in range(i, j + 1) if len(items[k][1]["scope"]) == 1
                     and not any(a <= items[k][1]["start"] < b for a, b in bodies)]
            if any(self.sw.cd_target(head_of(k)) is not None for k in inner if head_of(k)):
                lost.append((start, len(s)))
            for n in self.sh_binds_any(allnames | set(env), s[start:items[j][1]["end"]]):
                setv(n, None, start)
            for k in inner:
                if head_of(k):
                    handled.add(k)
                    res = effects(items[k][0][0], head_of(k), items[k][1], None, start)
                    if res:
                        return res
            return None

        top, whole, prev, test, chain, i = len(s), True, ";", None, None, 0
        # Whether the command being followed runs only where every command before it in its list
        # worked: it is joined to them by && alone (claude-config#2913). A cd reached that way is
        # followed as one at the start of the list is, so `mkdir -p x && cd X && bash suite.sh` runs
        # the suite in X, as `cd X && bash suite.sh` does.
        all_and = True
        # Whether the last command followed was a cd that starts its list, so it certainly runs
        # (lead_cd), and whether the chain being followed was opened by one (chain_lead). Such a cd
        # into a folder that is there works (sh_cd_works): Dan's decision of 2026-11-14 ("Make the
        # change", claude-config#2910), reversing #2785's reading of `cd X && S=...` as a cd that may
        # fail. So the assignment joined to it by && runs, and the commands after the chain run in X.
        lead_cd = chain_lead = False
        while i < len(items):
            (d, t), p = items[i]
            if len(p["scope"]) > 1:
                i += 1
                continue  # a subshell's or a substitution's: it sets nothing here
            head = head_of(i)
            if rows is None and (SH_COMPOUND.match(head) or SH_FUNC_DEF.match(head)):
                top = p["start"]
                break  # the keywords did not pair up, so where a compound ends is not known
            if rows and rows[i][0]:
                blk = blocks[rows[i][0][0]]
                j, res = blk["close"], None
                end = items[j][1]["end"]
                if chain and prev in ("&&", "||") and not (chain == "and" and prev == "&&"):
                    # Reached where the cd may have failed: unknown inside, and after it too unless
                    # it is `cd X || { ...; exit; }`.
                    guard = chain == "or" and prev == "||" and blk["kind"] == "group" and \
                        re.match(r"exit\b", head_of(j - 1) or "")
                    lost.append((p["start"], end if guard else len(s)))
                    chain = "done" if guard else None
                if blk["kind"] == "func":
                    pass  # it runs nothing until it is called
                elif blk["kind"] == "case" and prev not in ("&&", "||", "|", "&") and \
                        self.sh_case(s, items, i, look, setv, spans, lambda d2, at=p["start"]: where(d2, at),
                                     script, shopt, j + 1):
                    handled.update(range(i, j + 1))
                else:
                    res = compound(i, j)
                if res:
                    top, whole = p["start"], whole and res == "stop"
                    break
                if items[j][1]["how"] not in ("&&", "||"):
                    if chain == "and" and not (chain_lead and cd_works(d, p["start"])):
                        lost.append((end, len(s)))
                    chain = None
                i, prev, test, all_and, lead_cd = j + 1, items[j][1]["how"], None, False, False
                continue
            i += 1
            handled.add(i - 1)
            how, is_cd = p["how"], self.sw.cd_target(head) is not None
            if prev in ("|", "&") or how in ("|", "&"):
                if "lastpipe" in s:
                    top = p["start"]
                    break  # the last command of a pipeline may run in this shell
                if is_cd and how not in ("|", "&"):
                    lost.append((p["end"], len(s)))  # commands() moves to it, the shell does not
                prev, test, chain, all_and, lead_cd = how, None, None, False, False
                continue
            all_and = (all_and and prev == "&&") if prev in ("&&", "||") else True
            if prev in ("&&", "||"):
                if chain and not (chain == "and" and prev == "&&"):
                    if chain == "or" and prev == "||" and re.match(r"exit\b", head):
                        chain = "done"  # `cd X || exit 1`: past it, the cd worked
                    else:
                        lost.append((p["start"], len(s)))
                        chain = None
                a = self.sh_assignment(head)
                res = None
                if a:
                    runs = None if test is None else test == (prev == "&&")
                    if runs is None and prev == "&&" and lead_cd and cd_works(d, p["start"]):
                        runs = True  # `cd X && S=...`, X a folder that is there (#2910)
                    if runs is False:
                        spans.setdefault(a[0], []).append((p["start"], p["end"]))  # written, never run
                    else:
                        res = effects(d, head, p, runs)
                else:
                    if is_cd and all_and and how in ("&&", "||"):
                        # What is joined to it runs only where it and everything before it worked,
                        # or, after ||, ends the script where any of them did not (#2913).
                        chain, chain_lead = ("and" if how == "&&" else "or"), False
                    elif is_cd:
                        lost.append((p["end"], len(s)))  # a cd that may not run
                    res = effects(d, head, p, None)
                test, lead_cd = None, False
            else:
                lead_cd = chain_lead = is_cd and how == "&&"
                chain = ("and" if how == "&&" else "or") if is_cd and how in ("&&", "||") else None
                test = self.sh_test(head, where(d, p["start"]), look, script) if how in ("&&", "||") else None
                res = effects(d, head, p, True)
            if res:
                top, whole = p["end"], whole and res == "stop"
                break
            if how not in ("&&", "||"):
                if chain == "and" and not (chain_lead and cd_works(d, p["start"])):
                    lost.append((p["end"], len(s)))  # `cd X && a; b`: b runs whether or not the cd worked
                chain = None
            prev = how
        # NAME=value in front of a command (not a special builtin, nor a function of s, which runs
        # with it set) sets it for that command alone, so it is no second assignment:
        # `LIBDIR="$DIR/lib" python3 ...` beside `export LIBDIR=...`.
        temp = self.sh_one_command_sets([head_of(k) or items[k][0][1] for k in range(len(items))], funcs)
        final = {n: (since[n], v) for n, v in env.items() if v is not None}
        # What the walk did not follow: function bodies, and everything past top. A subshell's
        # commands set nothing here.
        # The eval of a function of s that evaluates its argument is judged at each call instead (#2912).
        unfollowed = [k for k in range(len(items))
                      if k not in handled and k not in self_evals and len(items[k][1]["scope"]) == 1]
        cand = set()
        if whole and not any(self.sh_indirect(head_of(k)) or
                             self.sh_eval_unsafe(head_of(k), evals, items[k][0][0]) for k in unfollowed):
            for n in final:
                if n not in tainted and not self.sh_binds(n, sh_cut(s, spans.get(n, ())), temp.get(n, 0)):
                    cand.add(n)

        sbodies = sorted(bodies)  # in order once, not once for each value carved (claude-config#2918)

        def carve(a, b):
            """[a, b) less every function body: a value the walk saw at one point, not to the end."""
            out = []
            for x, y in sbodies:
                if x >= b:
                    break  # in order of start, so every body after it starts past b too
                if y <= a:
                    continue
                if x > a:
                    out.append((a, x))
                a = max(a, y)
            return out + [(a, b)] if a < b else out

        mentions, after_memo, runs = {}, {}, {}

        def mentioned(f):
            """Where f is spelled in s as a whole word, no [\\w.:/-] either side. A function name is made
            of those characters, so each is a whole run of them, and one pass over s finds every
            function's, where a search of s for each function took a third of judging a claude-sync
            line (claude-config#2918). A name with any other character is searched for by itself."""
            if not SH_FUNC_RUN.fullmatch(f):
                return [m.start() for m in re.finditer(r"(?<![\w.:/-])" + re.escape(f) + r"(?![\w.:/-])", s)]
            if not runs:
                runs[None] = []
                for m in SH_FUNC_RUN.finditer(s):
                    if m.group(0) in fbody:
                        runs.setdefault(m.group(0), []).append(m.start())
            return runs.get(f, [])

        # Where each function's bodies are, and their text, worked out once: every lasting name asked
        # of every body, and every mention of a function, worked them out afresh (claude-config#2918).
        fspan = {f: [(items[o][1]["start"], items[c][1]["end"]) for o, c in fbody[f]] for f in fbody}

        def fspans(f):
            return fspan.get(f, [])

        ftexts = [(f, x, y, s[x:y]) for f in fbody for x, y in fspans(f)]

        def called_after(f, a, seen=()):
            """Whether every mention of the function of s named f, outside its own bodies, is past
            offset a, or inside the body of another function of which that holds: so its body, written
            above where a lasting value is set, only ever runs after it (pr-merge-quiz.sh's
            release_held reads HOOK_DIR, set further down; claude-config#2538). A mention is any word
            spelling the name, a message or a trap's string included, so one that may run it early
            keeps the body unknown."""
            if f in seen:
                return False
            if (f, a) in after_memo:
                return after_memo[f, a]
            if f not in mentions:
                own_f, found = fspans(f), []
                for at in mentioned(f):
                    if any(x <= at < y for x, y in own_f) or sh_comment_at(s, at):
                        continue
                    found.append((at, [g for g in fbody if g != f and any(x <= at < y for x, y in fspans(g))]))
                mentions[f] = found
            ok = all(all(called_after(g, a, seen + (f,)) for g in holders) if holders else at >= a
                     for at, holders in mentions[f])
            after_memo[f, a] = ok
            return ok

        # The files sourced where the walk did not follow, whose paths these values work out, must
        # bind none of the names that last; dropping one can change those paths, so this goes round
        # until it settles.
        while True:
            # The for loops the walk followed, whose values a sourced path is worked out from, and the
            # functions of s and of the files it sources that evaluate an argument, for the gate's
            # judging (#2912).
            known = {"regions": {}, "top": top, "lost": lost, "bodies": bodies,
                     "each": [lp for lp in loops if lp[5] <= top and lp[0] not in spoiled
                              and not any(a <= lp[4] < b for a, b in bodies)],
                     "evals": evals}
            for n, r in regions.items():
                for a, b, v in r:
                    known["regions"].setdefault(n, []).extend((x, y, v) for x, y in carve(a, b))
            for n, (a, v) in final.items():
                kept = [(a, len(s))] if n in cand else carve(a, top)
                if n in cand:
                    kept += [(x, y) for f, x, y, body in ftexts if y <= a and
                             ("$" + n in body or "${" + n in body) and called_after(f, a)]
                known["regions"].setdefault(n, []).extend((x, y, v) for x, y in kept)
            for n, r in self.sh_locals(s, items, struct, known, script).items():
                known["regions"].setdefault(n, []).extend(r)
            if not cand:
                return known
            bound = set()
            for k in unfollowed:
                (d, t), p = items[k]
                v, bad = self.sh_source_word(head_of(k), SH_UNKNOWN_DIR, lambda n, at=p["start"]: self.sh_home(
                    n, s, self.sh_at(known, n, at)), script)
                if v is None and not bad:
                    continue
                if bad or not self.is_file(self.resolve(v, d)):
                    bound = set(cand)
                    break
                # With evals, as the walk reads a file it follows: lib/hang-wait.sh evaluates a
                # condition in its caller's shell on purpose, which, read as any eval, bound every
                # name, so a script sourcing it anywhere the walk did not reach lost every value that
                # lasts (test-scanners-before-push.sh; claude-config#2538). Each call the script makes
                # to such a function then binds what its condition binds, or everything where the
                # condition cannot be read.
                bound |= self.walk_bound(("last", k), self.resolve(v, d), cand, d, False, v, depth + 1, evals)
            for k in unfollowed if evals and bound != cand else ():
                h, dk = head_of(k), items[k][0][0]
                if self.sh_eval_unsafe(h, evals, dk):
                    bound = set(cand)
                    break
                for lit in self.sh_eval_call(h, evals) or ():
                    bound |= {n for n in cand if self.sh_binds(n, lit)}
            if not bound & cand:
                return known
            cand -= bound

    def sh_assignment(self, head):
        """(name, raw value) for a command that only sets one name (NAME=value, export NAME=value)."""
        m = SH_ASSIGN_HEAD.match(head)
        if not m:
            return None
        end = self.sh_word_end(head, m.end())
        return None if head[end:].strip() else (m.group(1), head[m.end():end])

    @staticmethod
    def sh_funcs(s):
        """The names of the functions s defines, as a set of the caller's own, searched for once
        for each text (sh_funcs_of) and built as it always was, so it lists them in the same order."""
        plain, keyword = sh_funcs_of(s)
        return set(plain) | set(keyword)

    @staticmethod
    def sh_binds(name, text, allowed=0):
        """Whether text can bind name, beyond `allowed` NAME= forms that set it for one command alone:
        NAME=, NAME+=, NAME[i]=, ${NAME:=}, read, for, local, unset... NAME, or NAME inside (( )).
        export and readonly with no = keep the value, so they do not count. Text inside a quoted string
        binds nothing (sh_quoted_word_at: a NAME= or a builtin a fixture writes), unless the string is
        handed to export, local, declare, typeset or readonly, or is a trap's, and a quoted name handed
        to a builtin outside the quotes (`read -r "NAME"`) still binds it (#2538)."""
        # Every form below spells the name out, so text without it binds nothing. That, and patterns
        # compiled once per name (sh_bind_pattern), are what keep a script with thousands of names
        # inside the gate's time: asked per name per compound command, this ran 344,464 times
        # judging the merge helper and compiled a pattern 1,002,444 times (claude-config#2569).
        if name not in text:
            return False
        # A line that is only a comment binds nothing (claude-config#2683): `# the case reads HOOK for
        # its verdict` read as `read ... HOOK`. Only a whole line is taken as one, its first character
        # past the indent a #, which no command, word or expansion ($#, ${#x}) starts with.
        # Counted only until the count passes allowed, which settles it: sh_locals asks this of the
        # whole of claude-sync less the bodies around one local, 629 times for the claude-sync suite,
        # and counting every assignment there was 0.4 s of it (claude-config#2918).
        # No pattern is compiled for name where none is needed (claude-config#2918): an assignment is
        # found by str.find (sh_assign_starts), and each pattern below holds a piece of text of its own,
        # so a text without that piece is settled without one. That was 1,400 of the 2,300 patterns
        # compiled judging the claude-sync suite, 0.07 s, each also pushing out of the re module's
        # cache a pattern the rest of the gate asks it for.
        count = 0
        for at in sh_assign_starts(name, text):
            if not sh_comment_at(text, at) and not sh_quoted_word_at(text, at):
                count += 1
                if count > allowed:
                    return True
        if "((" in text and any(not sh_comment_at(text, m.start())
                                for m in sh_bind_pattern("arithmetic", name).finditer(text)):
            return True
        if not SH_BINDER_WORDS.search(text):
            return False
        # A binder never spans a line (no newline can sit inside one), so only the lines that hold the
        # name are read, each by its own bounds: a lookbehind and \b still see the text around them,
        # and the line break at the end reads as the end does. The same matches as one pass over the
        # whole text, without trying a keyword at every character of it (claude-config#2784).
        binders = None
        at = text.find(name)
        while at >= 0:
            start = text.rfind("\n", 0, at) + 1
            end = text.find("\n", at)
            end = len(text) if end < 0 else end
            pos = start if not text[start:end].lstrip(" \t").startswith("#") else end
            if not SH_BINDER_WORDS.search(text, pos, end):
                pos = end  # no binder's own word on this line
            while pos < end:
                binders = binders or sh_bind_pattern("binders", name)
                m = binders.search(text, pos, end)
                if not m:
                    break
                # A builtin binds only where it is the command (claude-config#2683): `check "and does
                # not declare itself unrunnable" "it printed SUITE-NOT-RUN"` read as `declare ...
                # SUITE`. A word in a sentence is not one; ${NAME:=} assigns wherever it expands.
                # A name that is itself a quoted word handed to the builtin, `read -r "NAME"` or
                # `printf -v "NAME"`, binds it (lessons review of #2538: they read as binding nothing, so
                # a stale value was believed); text a fixture writes, the builtin in the quotes too or
                # the name inside a longer quoted word (`local top='NAME=...'`), still binds nothing.
                nm = m.end() - len(name)
                # A quote opening at nm - 1 is first read from the character there, which settles
                # most names without reading the line (#4816).
                handed = text[nm - 1:nm] in ("'", '"') and text[nm - 2:nm - 1] in (" ", "\t") and \
                    sh_quote_open(text, nm) == nm - 1 and sh_quote_open(text, m.start() + 1) < 0
                if not SH_VALUE_KEPT.match(m.group(0)) and (m.group(0).startswith("$")
                                                             or (sh_command_at(text, start, m.start()) and
                                                                 (handed or not sh_quoted_word_at(text, nm)))):
                    return True
                pos = m.start() + 1
            at = text.find(name, end + 1)
        return False

    @staticmethod
    def sh_binds_any(names, text):
        """The names of names that text can bind (sh_binds, nothing allowed), asking sh_binds only of a
        name that is one of text's words (sh_words_in). Every form sh_binds matches has the name with no
        word character either side, except printf -vNAME, so any other name it cannot bind; asked of
        each of claude-sync's 1,100 names for each compound command and function body, the asking
        alone was a sixth of judging one claude-sync line (claude-config#2918). Of the names that are
        words, only those sh_could_bind finds a place for are asked."""
        words = sh_words_in(text)
        names = set(names)
        asked = names & sh_could_bind(text)
        # Which names are a run of word characters is asked once for each name, not again for every
        # text: each compound command asks it of every name of its script (#4328).
        for n in names - words - SH_WORD_RUNS:
            if SH_WORD_RUN.fullmatch(n):
                SH_WORD_RUNS.add(n)
            else:
                asked.add(n)
        return {n for n in asked if Judge.sh_binds(n, text)}

    def sh_binds_outside(self, name, s, spans):
        """sh_binds(name, cut), nothing allowed, where cut is s with each span [a, b) of spans taken out
        and the pieces joined, as sh_locals asks it of every local in s. An assignment sh_binds counts
        is read on its own line alone (the character before it, what follows it, a comment and its
        quotes all stop at the line's ends), so one in s on a line the cut keeps whole, both line
        breaks around it included, is on the same line of cut and settles it. Those are looked for
        in s, in the parts the cut keeps alone: a local's cut leaves out every other function body,
        and cutting s and reading it again for each of claude-sync's locals was most of judging its
        suite's locals (#4328). Where none is found, s is cut and asked as before.
        The assignments of name in s come from sh_assigns_of, found once for every name of s. A line
        from lo (the line break before it, or 0) to hi (the one after it, or the last character) lies
        whole in a part the cut keeps exactly when no span [a, b) has a <= hi and b > lo: a span with
        b > a covers a character of the line, and an empty one ends a part inside it. Read through
        the spans in order of start, with the furthest end up to each, that is one bisect a line.
        A line the cut does not keep whole, where an assignment of name starts in a part it keeps, is
        put together as cut has it (sh_cut_line) and its assignments read there as sh_binds reads
        them, so a local set twice on one line (`rc=0; run || rc=$?`) settles it without the reread.
        Only a cut line of at most SH_CUT_LINE_MOST characters is read so: where it finds nothing the
        reread reads the same assignments again, and on a long line that doubles the work of the
        reread alone."""
        if not SH_WORD_RUN.fullmatch(name) or any(not 0 <= a <= b for a, b in spans):
            return self.sh_binds(name, sh_cut_sorted(s, spans))
        order = reach = kept = None
        read = set()  # the cut lines already read, by where each starts in s
        found = set()  # the lines of s whose cut line is already found, by the line break before each
        upto = 0  # a scan for name alone steps over a match inside the tail of the one before it
        hi = -1
        for at, tail in sh_assigns_of(s)[0].get(name, ()):
            if at < upto:
                continue
            upto = tail
            if at > hi:  # each line's ends are found once for all its assignments, which come in order
                brk = s.rfind("\n", 0, at)
                lo = max(brk, 0)
                hi = s.find("\n", at)
                hi = hi if hi >= 0 else len(s) - 1
            if order is None:
                order, reach, top = sorted(spans), [], 0
                for _, b in order:
                    top = b if b > top else top
                    reach.append(top)
            k = bisect.bisect_left(order, (hi + 1,))  # the spans that start at or before hi
            if not (k and reach[k - 1] > lo):
                if not sh_comment_at(s, at) and not sh_quoted_word_at(s, at):
                    return True
                continue
            k = bisect.bisect_left(order, (at + 1,))
            if k and reach[k - 1] > at:
                continue  # the cut takes out where it starts, as it takes out the local's own
            if brk in found:
                continue  # one line of s lies on one line of cut
            if kept is None:
                kept = sh_kept_parts(s, order)
            line = sh_cut_line(s, kept, at)
            if line is None:
                continue
            found.add(brk)
            if line[0] in read:
                continue
            read.add(line[0])
            if len(line[1]) <= SH_CUT_LINE_MOST and \
                    any(not sh_comment_at(line[1], x) and not sh_quoted_word_at(line[1], x)
                        for x in sh_assign_starts(name, line[1])):
                return True
        return self.sh_binds(name, sh_cut_sorted(s, spans))

    def sh_indirect(self, text):
        """Whether a command can bind a name it does not spell out, so no name is certain past it: eval,
        a nameref (declare -n), a name handed through a variable to read, mapfile, getopts, unset,
        printf -v, let or declare, or $NAME = in (( )). Its words are read as written (sh_tokens), so
        a value such as $(( ... )) stays one word, and a name is one only with no $ or ` in it.
        Worked out once for each text: it depends on the text alone, and the walk asks it of the same
        command from several places, 16,000 times for one claude-sync line (claude-config#2918)."""
        got = self.indirect_memo.get(text)
        if got is None:
            got = self.indirect_memo[text] = self.sh_indirect_read(text)
        return got

    def sh_indirect_read(self, text):
        """sh_indirect, read afresh."""
        if SH_ARITH_ASSIGN.search(text):
            return True
        # A case branch's pattern comes with its first command (`unset) : ;;` read as unset ":"), and
        # a word closed by ) can open nothing but a pattern, so the command is read past it
        # (claude-config#2683: the gate suite's own ur_lose ended its walk at line 28).
        text = SH_CASE_PATTERN.sub("", text, count=1)
        toks = self.sh_tokens(self.rest_of(text)[0])
        words, k = [], 0
        while k < len(toks):
            kind, raw = toks[k]
            if kind == "op":
                k += 2 if SH_REDIRECT.fullmatch(raw) else 1  # a redirection and its target
                continue
            words.append(raw if SH_EXPANDS.search(raw) else SH_QUOTE_MARK.sub("", raw))
            k += 1
            if raw.endswith("=") and k < len(toks) and toks[k] == ("op", "("):
                # NAME=( ... ): the words inside are the array's values, not names (local -a q=("" x)
                # read "" as a name nobody could spell, claude-config#2465). With no ) it closes on
                # (sh_tokens can keep it inside a $(( )) word), the words are read as before, each
                # one judged as a name where the command binds names.
                close = next((i for i in range(k + 1, len(toks)) if toks[i] == ("op", ")")), None)
                if close is not None:
                    k = close + 1
        if not words:
            return False
        w0, args = words[0], words[1:]
        name = r"[A-Za-z_]\w*(?:\[[^\]$`]*\])?"
        if w0 == "eval":
            return True
        if w0 == "let":
            return any(SH_EXPANDS.search(a) for a in args)
        if w0 in ("declare", "typeset", "local", "export", "readonly"):
            if w0 in ("declare", "typeset") and any(re.fullmatch(r"-[A-Za-z]*[fFp][A-Za-z]*", a) for a in args):
                # declare -F, -f and -p only print what is defined, or (-fx) mark a function, and bind
                # no variable (claude-config#2683): `declare -F "$f" >/dev/null`, how a suite asks
                # whether a sourced file defined a function, ended the walk of every script after it.
                return False
            for a in args:
                if a[:1] in ("-", "+"):
                    # -n makes a nameref, except to export, where it takes the export off and keeps
                    # the value (test-claude-sync.sh's `export -n SUITE_FILTERED ...`, #2538).
                    if a[0] == "-" and "n" in a[1:] and w0 != "export":
                        return True
                    continue
                if not re.fullmatch(name, a.split("=", 1)[0]):
                    return True
            return False
        names = []
        if w0 in ("read", "mapfile", "readarray"):
            valued = "dinNptu" if w0 == "read" else "dnOsuCc"
            k = 0
            while k < len(args) and args[k].startswith("-") and args[k] != "-":
                letters, k = args[k][1:], k + 1
                for ci, ch in enumerate(letters):
                    if ch in valued or (ch == "a" and w0 == "read"):
                        value = letters[ci + 1:]
                        if not value:
                            value, k = (args[k] if k < len(args) else ""), k + 1
                        if ch == "a":
                            names.append(value)
                        break
            names += args[k:]
        elif w0 == "getopts":
            names = args[1:2]
        elif w0 == "unset":
            names = [a for a in args if not a.startswith("-")]
        elif w0 == "printf":
            for k, a in enumerate(args):
                if a == "-v":
                    names = args[k + 1:k + 2]
                    break
                if a.startswith("-v"):
                    names = [a[2:]]
                    break
                if not a.startswith("-"):
                    break
        return any(not re.fullmatch(name, a) for a in names)

    def sh_test(self, head, d, var, script):
        """True or False for a test whose outcome is certain ([ or test comparing known words with =,
        ==, != , -n, -z, or one word on its own; -f, -e or -d on a known path, answered from the disk
        as the gate reads the command, as every file it reads is; any of these after !), else None.
        A file test is the claude-sync idiom of a path kept where its file is and replaced where it is
        not (claude-config#2538); a relative path in a folder that is not certain has no answer."""
        toks = self.sh_tokens(head)
        if not toks or any(k == "op" for k, _ in toks):
            return None
        w = [r for _, r in toks]
        if w[0] == "[":
            if w[-1] != "]":
                return None
            w = w[1:-1]
        elif w[0] == "test":
            w = w[1:]
        else:
            return None
        vals = []
        for r in w:
            v, splits = self.sh_word(r, d, var, script, False)
            if v is None or splits:
                return None
            vals.append(v)
        negate = len(vals) > 1 and vals[0] == "!"
        if negate:
            vals = vals[1:]
        out = None
        if len(vals) == 3 and vals[1] in ("=", "==", "!="):
            out = (vals[0] == vals[2]) != (vals[1] == "!=")
        elif len(vals) == 2 and vals[0] in ("-n", "-z"):
            out = (vals[1] == "") == (vals[0] == "-z")
        elif len(vals) == 2 and vals[0] in ("-f", "-e", "-d") and vals[1]:
            path = os.path.expanduser(vals[1])
            if not os.path.isabs(path):
                self.dir_reads += 1  # the directory decides whether it has an answer (lib/walk-once.py)
                if d == SH_UNKNOWN_DIR or not d:
                    return None
            out = self.sh_path_test(vals[0], self.resolve(path, d))
        elif len(vals) == 1:
            out = vals[0] != ""
        return None if out is None else out != negate

    def sh_path_test(self, flag, path):
        """What `[ flag path ]` gives for -f, -e or -d, answered from the disk and from what an
        earlier command of the call makes. A walk of variables that asks keeps the answer, to ask
        again before it is given again for another directory (lib/walk-once.py)."""
        isfile, isdir = self.is_file(path), os.path.isdir(path) or self.dir_noted(os.path.realpath(path))
        # -e is any path that exists, a device, fifo or socket too (lessons review of #2538:
        # `[ -e /dev/null ] || P=other` read as replacing P, so the file really sourced went unread).
        out = isfile if flag == "-f" else isdir if flag == "-d" else (isfile or isdir or os.path.exists(path))
        if self.walk_frames:
            self.walk_note("tests", (flag, path, out))
        return out

    def sh_case(self, s, items, k, var, setv, spans, where, script, shopt, expect):
        """Follow the case at items[k] for sh_walk: True where it was followed, its esac the command
        before items[expect]; otherwise False, having changed nothing, for the walk to step over it
        as any other compound command. Each branch may only set names (NAME=value) and end in ;;. With the word known,
        the first branch with a pattern matching it runs, its names set in turn; with it unknown, every
        name any branch sets is unknown after it. A pattern is followed only in a plain form (letters,
        digits, / . _ - * ?), and holding a letter only where the script never runs shopt, which can
        change how a pattern matches (nocasematch, extglob)."""
        (d, t), p = items[k]
        head = t.strip()
        m = re.match(r"case\s+", head)
        if not m:
            return None
        wend = self.sh_word_end(head, m.end())
        if head[wend:].strip() != "in":
            return None
        word = self.sh_word(head[m.end():wend], where(d), var, script, True)[0]
        branches, opened, pos, j = [], False, p["end"], k + 1
        while j < len(items):
            (dj, tj), pj = items[j]
            if len(pj["scope"]) > 1:
                return None
            gap = s[pos:pj["start"]]
            while gap.strip():
                gap = gap.lstrip()
                if gap.startswith((";;&", ";&")):
                    return None  # a branch that runs on into the next
                if gap.startswith(";;"):
                    gap, opened = gap[2:], False
                    continue
                gm = re.match(r"\(?([^()]*)\)", gap)
                if not gm:
                    return None
                pats = [x.strip() for x in gm.group(1).split("|")]
                if any(not re.fullmatch(r"[A-Za-z0-9_./*?-]+", x) or (shopt and re.search(r"[A-Za-z]", x))
                       for x in pats):
                    return None
                branches.append((pats, []))
                gap, opened = gap[gm.end():], True
            hj = tj.strip()
            if hj == "esac":
                if pj["how"] in ("|", "&", "case"):
                    return None
                break
            a = self.sh_assignment(hj)
            if not a or not opened or pj["how"] not in (";", "#"):
                return None
            branches[-1][1].append((a, dj, pj))
            pos, j = pj["end"], j + 1
        else:
            return None
        if j + 1 != expect:
            return None
        chosen = ()
        if word is not None:
            chosen = next((b for pats, b in branches if any(fnmatch.fnmatchcase(word, x) for x in pats)), ())
        for _, b in branches:
            for (n, raw), dj, pj in b:
                spans.setdefault(n, []).append((pj["start"], pj["end"]))
                if word is None:
                    setv(n, None, pj["end"])
        for (n, raw), dj, pj in chosen:
            setv(n, self.sh_word(raw, where(dj), var, script, True)[0], pj["end"])
        return True

    def sh_struct_of(self, s, cwd, items):
        """sh_struct of s's commands read from cwd (items, as parsed gives them), worked out once for
        each text: the walk of its variables and the reading of what a script writes (raw_runs_once)
        each worked it out, a seventh of judging the claude-sync suite (claude-config#2918). Neither
        changes what it is given."""
        key = (s, cwd)
        if key not in self.struct_memo:
            self.struct_memo[key] = self.sh_struct(items, s)
        return self.struct_memo[key]

    @staticmethod
    def sh_struct(items, s=None):
        """The compound commands around each command, for sh_locals: (rows, blocks), a row for each of
        items, None for a subshell's or a substitution's command, else (the ids of the blocks it is
        inside, outermost first; its text with the keywords that open or carry on a block taken off),
        and each block {"kind": "func", "if", "loop", "case" or "group", "open" and "close": the indexes
        of the commands opening and closing it, and a function's "name"}. None where the keywords do not pair up, or a function
        body is not a group."""
        rows, blocks, stack, brace, idx = [], [], [], False, 0
        entered, last_end = set(), 0

        def push(kind):
            blocks.append({"kind": kind, "open": idx, "close": None})
            stack.append(len(blocks) - 1)

        for idx, ((d, t), p) in enumerate(items):
            if len(p["scope"]) > 1:
                # A subshell opened straight after a keyword (`{ ( ... ) && x; }`, `if ( ... ); then`):
                # the reader keeps the keyword in no command, so it is taken here from the text between
                # the last command and the subshell's (, or the group's closing brace pairs with
                # nothing and the whole structure is lost (ai-review-common.sh; claude-config#2538).
                # Only a command of that subshell itself can show what opened it: one inside a
                # substitution in it, read first, starts after `$(`, and taking that as the subshell
                # entered lost the `if` before `if (d="$(...)"; ...); then` (the gate suite's own,
                # claude-config#2538).
                sub, start = p["scope"][1], p["start"]
                if len(p["scope"]) > 2:
                    rows.append(None)
                    continue
                if s is not None:
                    # Its first command can start on the next line, `nap(){ (` then the body.
                    while start > 0 and s[start - 1] in " \t\n":
                        start -= 1
                if s is not None and sub not in entered and s[start - 1:start] == "(" and \
                        s[start - 2:start - 1] not in ("$", "<", ">", "="):
                    lead = re.split(r"[;&|\n]", s[last_end:start - 1])[-1].strip()
                    while lead:
                        # A function whose body opens on the subshell, `f(){ (` (test-merge-when-ready.sh):
                        # the block keeps its name, as no command of its own holds the header.
                        m = re.match(r"(?:function\s+([^\s(){}]+)(?:\s*\(\s*\))?|([A-Za-z_][\w:.-]*)\s*\(\s*\))"
                                     r"\s*\{(?=\s|$)\s*", lead)
                        if m and not brace:
                            push("func")
                            blocks[-1]["name"] = m.group(1) or m.group(2)
                            lead = lead[m.end():]
                            continue
                        m = re.match(r"(then|else|do|elif|!|time|if|while|until|\{)(?=\s|$)\s*", lead)
                        if not m:
                            break  # anything else (a case pattern's `x)`) is left as it was read
                        word, lead = m.group(1), lead[m.end():]
                        if word in ("if", "while", "until"):
                            push("if" if word == "if" else "loop")
                        elif word == "{":
                            if brace:
                                brace = False
                            else:
                                push("group")
                entered.add(sub)
                rows.append(None)
                continue
            last_end = max(last_end, p["end"])
            head, pending = t.strip(), brace
            while head:
                # Compiled once (SH_STRUCT_*): asked of every command of every text walked, 218,000
                # pattern lookups judging the claude-sync suite (claude-config#2918).
                m = SH_STRUCT_CARRY.match(head)
                if m:
                    head = head[m.end():]
                    continue
                m = SH_STRUCT_OPEN.match(head)
                if m:
                    push("if" if m.group(1) == "if" else "loop")
                    head = head[m.end():]
                    continue
                if SH_STRUCT_HEADED.match(head):
                    push("case" if head.startswith("case") else "loop")
                    head = ""  # its words are no command
                    break
                if SH_STRUCT_BRACE.match(head):
                    if brace:
                        brace = False  # the body of the function opened on the command before
                    else:
                        push("group")
                    head = head[1:].lstrip()
                    continue
                m = SH_STRUCT_FUNCTION.match(head) or SH_STRUCT_FUNC.match(head)
                if m:
                    if brace:
                        return None
                    push("func")
                    blocks[-1]["name"] = re.match(r"(?:function\s+)?([^\s(){}]+)", head).group(1)
                    head = head[m.end():]
                    if not head:
                        brace = True
                        break
                    if not re.match(r"\{(?=\s|$)", head):
                        return None  # f() ( ... ) or another body form: not followed
                    head = head[1:].lstrip()
                    continue
                # A body that is one subshell, `f(){ (` ... `) }` (test-merge-when-ready.sh's fake
                # sleep): the reader keeps it whole in this command, so the closing brace after it is
                # this command's too (claude-config#2538).
                m = re.match(r"\((?s:.*)\)(?=\s*(?:\}\s*)?$)", head) if stack and \
                    blocks[stack[-1]]["kind"] in ("func", "group") and blocks[stack[-1]]["open"] == idx else None
                if m:
                    head = head[m.end():].lstrip()
                    continue
                break
            if pending and brace:
                return None
            # A closing keyword, and any that follow it in the same command: `f(){ if x; then y; fi }`
            # closes the if and the function's body together (test-merged-prs.sh; claude-config#2538).
            m = SH_STRUCT_CLOSE.match(head)
            while m:
                want = {"fi": ("if",), "done": ("loop",), "esac": ("case",), "}": ("group", "func")}[m.group(1)]
                if not stack or blocks[stack[-1]]["kind"] not in want:
                    return None
                blocks[stack.pop()]["close"] = idx
                head, rest = "", head[m.end():]
                m = re.match(r"\s*(\})(?=[\s;&|<>)]|$)", rest) if m.group(1) != "}" else None
            rows.append((tuple(stack), head))
        return None if stack or brace else (rows, blocks)

    def sh_locals(self, s, items, struct, known, script):
        """The values `local NAME=value` gives in the function it is in, and a plain NAME=value in the
        function body, if branch or { } group it is in, as sh_walk regions (claude-config#2465:
        lib/suite-deadline.sh sources "$_sd_reader", a local; #2683: bug-bash/target-guard.sh runs
        "$egress", set two lines up in the same if branch). The command must be one of that block
        itself (in no deeper if, loop, case, group or chain, so it runs whenever the block does),
        NAME=value must appear once in it, and nothing else in s may bind NAME. Its value is worked
        out from what is known there, the directory unknown, since a function runs wherever it is
        called. It lasts until the block ends (for an if, its branch: the next elif or else), a loop
        or a function opens inside it, or a command that is not one of SH_KEEPS, a plain NAME=value,
        or a local of other names runs, since that can be a function setting it; that command's own
        words are still read with it, being worked out before it runs. Where s sources no file and
        binds no name through a variable (sh_sealed), nothing but s itself can bind NAME, and s
        binds it nowhere else, so any command may run between."""
        out = {}
        if struct is None:
            return out
        rows, blocks = struct
        sealed = None
        shopt = []  # whether s runs shopt, read once for all its locals: one search of claude-sync is 10 ms
        # Every function body's span and the names it could bind (sh_could_bind), found once, and the
        # bodies that can bind each name: a body that does not list the name cannot bind it, and for
        # each of claude-sync's locals every body was cut and asked afresh (claude-config#2918).
        bodies, binders = [], {}

        def func_bodies():
            if not bodies:
                for x in blocks:
                    if x["kind"] == "func":
                        a0, b0 = items[x["open"]][1]["start"], items[x["close"]][1]["end"]
                        bodies.append((a0, b0, sh_could_bind(s[a0:b0])))
                bodies.append(None)
            return bodies[:-1]

        for idx, ((d, t), p) in enumerate(items):
            if rows[idx] is None:
                continue
            stack, head = rows[idx]
            if not stack or blocks[stack[-1]]["kind"] not in ("func", "if", "group") or p["how"] in ("|", "&"):
                continue
            before = next((items[j][1]["how"] for j in range(idx - 1, -1, -1) if rows[j] is not None), ";")
            toks = self.sh_tokens(head)
            if before in ("&&", "||", "|", "&") or any(k == "op" for k, _ in toks):
                continue
            if toks[:1] == [("word", "local")]:
                if not any(blocks[x]["kind"] == "func" for x in stack):
                    continue  # a local outside every function is an error, and sets nothing
                # One in an if branch or a group inside the function lasts, as a plain NAME=value
                # does, until that branch ends (check-free-space.sh's `local here` in an else).
                words = [r for _, r in toks[1:]]
            else:
                a = self.sh_assignment(head)
                if not a:
                    continue
                words = [a[0] + "=" + a[1]]
            while words[:1] == ["-r"]:
                words = words[1:]
            if any(w[:1] in ("-", "+") for w in words):
                continue  # -a, -i, -n and the rest change what the value is
            here, end = {}, blocks[stack[-1]]["close"]
            for w in words:
                m = re.match(r"([A-Za-z_]\w*)=", w)
                if not m:
                    here[w] = None
                    continue
                n = m.group(1)
                v = self.sh_word(w[m.end():], SH_UNKNOWN_DIR, lambda x: here[x] if x in here else self.sh_home(
                    x, s, self.sh_at(known, x, p["start"])), script, True)[0]
                here[n] = v
                last, spans = idx, [(p["start"], p["end"])]
                if v is not None:
                    if not shopt:
                        shopt.append(sh_runs_shopt(s))
                    v, last, spans = self.sh_local_settles(s, items, rows, blocks, stack, idx, end, n, v, known,
                                                           script, here, shopt[0])
                if v is None or sum(1 for x in words if re.match(re.escape(n) + r"(?:=|$)", x)) > 1:
                    continue  # before the text without it is cut and read, which these do not need
                is_local = False
                if toks[:1] == [("word", "local")]:
                    # A local is this function's own: what another function binds by that name
                    # changes it only when called from here, so where one does, below, any call ends
                    # the value as though the text were not sealed (check-free-space.sh keeps a local
                    # `here` in two functions; claude-config#2538).
                    others = [(a0, b0) for a0, b0, _ in func_bodies() if not a0 <= p["start"] < b0]
                    if n not in binders:
                        binders[n] = [(a0, b0) for a0, b0, words in func_bodies()
                                      if n in words and self.sh_binds(n, s[a0:b0])]
                    is_local = any(not a0 <= p["start"] < b0 for a0, b0 in binders[n])
                    spans += others
                if self.sh_binds_outside(n, s, spans):
                    continue
                b = items[end][1]["start"]
                if sealed is None:
                    sealed = self.sh_sealed(items)
                for j in range(last + 1, end):
                    if rows[j] is None:
                        continue  # a subshell's or a substitution's, which cannot set it
                    stack_j, head_j = rows[j]
                    if stack_j[:len(stack)] != stack or \
                            any(blocks[x]["kind"] in ("loop", "func") for x in stack_j[len(stack):]) or \
                            (stack_j == stack and re.match(r"(?:elif|else)(?![\w-])", items[j][0][1].lstrip())):
                        b = items[j][1]["start"]
                        break
                    if (not sealed or is_local) and not self.sh_keeps(head_j) and \
                            not self.sh_sources_without(head_j, n, s, known, script, items[j][1]["start"]):
                        b = items[j][1]["start"] + 1
                        break
                out.setdefault(n, []).append((items[last][1]["end"], b, v))
        return out

    def sh_local_settles(self, s, items, rows, blocks, stack, idx, end, n, v, known, script, here, shopt):
        """(n's value, the index of the last command that settled it, the spans of s of every command
        that set it) after the NAME=value or local at items[idx], following the commands straight after it in
        the same block that only choose n's value: `[ test ] || n=value` (or &&) on a test the walk
        can answer (rtk-rewrite.sh's `[ "$d" != "${BASH_SOURCE[0]}" ] || d=.`), and a case on a known
        word whose branches only set names (check-free-space.sh's `local here="."` then
        `case "${BASH_SOURCE[0]}" in */*) here=... ;; esac`). Where one cannot be followed, n's value
        is None (claude-config#2538)."""
        spans, last, k = [(items[idx][1]["start"], items[idx][1]["end"])], idx, idx + 1
        at = items[idx][1]["start"]

        def look(x):
            if x == n:
                return v
            return here[x] if x in here else self.sh_home(x, s, self.sh_at(known, x, at))
        while v is not None and k < end and rows[k] is not None:
            stack_k, head_k = rows[k]
            how = items[k][1]["how"]
            if stack_k == stack and how in ("&&", "||") and k + 1 < end and rows[k + 1] is not None and \
                    rows[k + 1][0] == stack and items[k + 1][1]["how"] not in ("&&", "||", "|", "&"):
                a = self.sh_assignment(rows[k + 1][1])
                if not a or a[0] != n:
                    break
                t = self.sh_test(head_k, SH_UNKNOWN_DIR, look, script)
                if t is None:
                    return None, last, spans
                if t == (how == "&&"):
                    v = self.sh_word(a[1], SH_UNKNOWN_DIR, look, script, True)[0]
                spans.append((items[k][1]["start"], items[k + 1][1]["end"]))
                last, k = k + 1, k + 2
                continue
            blk = blocks[stack_k[-1]] if len(stack_k) == len(stack) + 1 and stack_k[:len(stack)] == stack else None
            if blk and blk["kind"] == "case" and blk["open"] == k:
                got = {}

                def setv(x, val, _at):
                    if x == n:
                        got["v"] = val
                if not self.sh_case(s, items, k, look, setv, {}, lambda _d: SH_UNKNOWN_DIR, script, shopt,
                                    blk["close"] + 1):
                    return None, last, spans
                v = got.get("v", v)
                spans.append((items[k][1]["start"], items[blk["close"]][1]["end"]))
                last, k = blk["close"], blk["close"] + 1
                continue
            if stack_k == stack and how not in ("&&", "||", "|", "&") and \
                    re.match(r"(?:local|declare|typeset)\s|[A-Za-z_]\w*=", head_k) and \
                    self.sh_keeps(head_k) and not self.sh_binds(n, head_k):
                k += 1  # another name declared or set between, which leaves n as it is
                continue
            break
        return v, last, spans

    def sh_sealed(self, items):
        """Whether no command of the text sources a file or binds a name it does not spell out
        (sh_indirect: eval, read "$n", printf -v "$n"...), a subshell's or a substitution's included,
        so only the text's own spelt out bindings can set a name (sh_locals, claude-config#2683)."""
        for (d, t), p in items:
            h = self.sh_strip_openers(t)
            if self.sh_source_target(h) is not None or self.sh_indirect(h):
                return False
        return True

    def sh_sources_without(self, head, n, s, known, script, at):
        """Whether head sources a file whose path is worked out (from what is known at offset at in s)
        and which binds n nowhere, a file it sources included (sh_bound_in), so a local n keeps its
        value past it (claude-config#2683: plan-council's post-discussion.sh sources catch-all.sh
        between its `local ensure=...` and the line that runs "$ensure"). A function the file defines
        that sets n can only set it when called, and a call is a command this does not let past."""
        if self.sh_source_target(head) is None:
            return False
        v, bad = self.sh_source_word(head, SH_UNKNOWN_DIR, lambda x: self.sh_home(x, s, self.sh_at(known, x, at)),
                                     script)
        if bad or v is None or not os.path.isabs(os.path.expanduser(v)):
            return False
        path = os.path.expanduser(v)
        if not self.is_file(path):
            return False
        return n not in self.walk_bound(("fixed",), path, {n}, SH_UNKNOWN_DIR, False, v, 1)

    def sh_keeps(self, head):
        """Whether a command certainly sets no shell variable but those it spells out: nothing, a
        plain NAME=value, a local or declare naming its names outright, or one of SH_KEEPS."""
        if not head:
            return True
        rest, _ = self.rest_of(head)
        words = self.words_of(rest)
        if not words:
            return True
        if words[0] in ("local", "declare", "typeset", "readonly", "export"):
            return not self.sh_indirect(head)
        if words[0] == "printf":
            return not any(w.startswith("-v") for w in words[1:])
        return words[0] in SH_KEEPS

    def sh_source_target(self, t):
        """The raw word a source or . command names, or None for any other command."""
        rest, _ = self.rest_of(t)
        rest = rest.lstrip()
        end = self.sh_word_end(rest, 0)
        if rest[:end] not in ("source", "."):
            return None
        start = len(rest) - len(rest[end:].lstrip())
        return rest[start:self.sh_word_end(rest, start)] or None

    @staticmethod
    def sh_strip_openers(t):
        """t with what opens or carries on a compound command taken off its front (a function's
        `name() {`, `function name {`, if, then, do, while, until, else, !, a brace), so the command
        it runs is the one judged: `f() { eval "$1=1"; }` on one line read as a call to f() and its
        eval went unseen (claude-config#2465). Worked out once for each text: it depends on the text
        alone, and the walk and the judging of each command ask it of the same commands, 65,000 times
        judging the claude-sync suite (claude-config#2918)."""
        return sh_strip_openers_of(t)

    def sh_evaluator(self, text, items, struct, k):
        """(name, n) where items[k] is `eval "$n"` directly in the body of the function name of text,
        which never shifts or sets its positionals, so what it evaluates is the n-th argument of each
        call (lib/hang-wait.sh's hang_wait and window_wait; claude-config#2538); else None."""
        m = re.fullmatch(r"""eval\s+(?:"\$\{?([1-9])\}?"|\$\{?([1-9])\}?)""", self.sh_strip_openers(items[k][0][1]))
        if not m or not struct:
            return None
        funcs = [b for b in struct[1] if b["kind"] == "func" and b["open"] <= k <= b["close"]]
        if not funcs:
            return None
        blk = max(funcs, key=lambda b: b["open"])
        body = text[items[blk["open"]][1]["start"]:items[blk["close"]][1]["end"]]
        if re.search(r"(?<![\w-])(?:shift|set)(?![\w-])", body):
            return None
        return blk["name"], int(m.group(1) or m.group(2))

    @staticmethod
    def sh_literal_word(raw):
        """The text a word stands for where it is written out whole ('...', "..." with nothing
        expanded in it, or a plain word), else None."""
        m = re.fullmatch(r"'([^']*)'", raw) or re.fullmatch(r'"([^"$`\\]*)"', raw) or \
            re.fullmatch(r"([^'\"$`\\\s*?\[{~]+)", raw)
        if m:
            return m.group(1)
        # In double quotes with every $, ` and " escaped, nothing is expanded either: \$ \` \" \\ stand
        # for the character, a backslash newline for nothing, and any other backslash for itself
        # (`check "x" "[ \"\${n:-0}\" -gt 30 ]"`, #2912).
        m = re.fullmatch(r'"((?:[^"$`\\]|\\.)*)"', raw, re.S)
        if not m:
            return None
        return re.sub(r"\\(.)", lambda e: "" if e.group(1) == "\n" else
                      e.group(1) if e.group(1) in "$`\"\\" else "\\" + e.group(1), m.group(1), flags=re.S)

    def sh_eval_call(self, head, evals, raw=False):
        """For a command mentioning a function of evals (name: the positions of the arguments it
        evaluates in the caller's shell): the texts it evaluates, where it is a plain call whose
        evaluated arguments are written out; False where it is anything else (an argument built from
        a variable, the name in a trap, or a word of its own handed to another command), as what it
        then evaluates cannot be read. None where it mentions none of them, or names one only inside
        a longer string another command is handed (a message, text printf writes to a file). With
        raw, a plain call's evaluated arguments as written, written out or not (claude-config#3020)."""
        # Every command of a text is asked this (sh_eval_text_reason), and a command can mention a
        # name only where it holds it, so one without any is passed over before any search, and the
        # rest searched by one pattern for the whole set of names (#2918).
        if not evals or not any(f in head for f in evals):
            return None
        mention = sh_eval_mention(tuple(sorted(evals)))
        if not mention.search(head):
            return None
        toks = self.sh_tokens(self.sw.command_rest(self.sh_strip_openers(head))[0])
        raws, k = [], 0
        while k < len(toks):
            kind, tok = toks[k]
            if kind == "op":
                k += 2 if SH_REDIRECT.fullmatch(tok) else 1
                continue
            raws.append(tok)
            k += 1
        if raws and raws[0] not in evals and raws[0] != "trap" and \
                not any(re.sub(r"""['"]""", "", w) in evals for w in raws):
            # Named only inside a longer string (a message, text printf writes to a file), which runs
            # nothing here: only trap runs a string in this shell without an eval of its own.
            return None
        if not raws or raws[0] not in evals:
            return False
        rest = " ".join(raws[1:])
        if mention.search(rest):
            return False
        handed = [raws[n] for n in sorted(evals[raws[0]]) if n < len(raws)]
        if raw:
            return handed
        lits = [self.sh_literal_word(w) for w in handed]
        return False if any(lit is None for lit in lits) else lits

    def sh_lit_heads(self, lit, cwd):
        """The commands a written out condition runs, each with its openers taken off, or None where
        one of them does what the walk cannot follow when evaluated in the caller's shell: moves the
        directory, sources a file, binds a name through a variable, defines a function, or changes the
        positionals or the shell's options."""
        try:
            cmds, parts = self.parsed(lit, cwd)
        except self.sw.Unreadable:
            return None
        heads = []
        for (d, t), p in zip(cmds, parts):
            if len(p["scope"]) > 1:
                continue  # a subshell's or a substitution's: it binds nothing in the caller
            h = self.sh_strip_openers(t)
            words = self.sw.command_words(self.sw.command_rest(h)[0]) if h else []
            if SH_FUNC_DEF.match(t.strip()) or re.match(r"\s*function\s", t) or \
                    self.sw.cd_target(h) is not None or self.sh_source_target(h) is not None or \
                    self.sh_indirect(h) or (words and words[0] in ("cd", "pushd", "popd", "set", "shift",
                                                                   "shopt", "alias", "unalias", "exec")):
                return None
            if h:
                heads.append(h)
        return heads

    def sh_eval_unsafe(self, head, evals, cwd):
        """Whether a command calls a function of evals in a way the walk cannot follow (sh_eval_call),
        or with a condition that does what sh_lit_heads refuses or itself calls one of them."""
        lits = self.sh_eval_call(head, evals)
        if lits is None:
            return False
        if lits is False:
            return True
        for lit in lits:
            heads = self.sh_lit_heads(lit, cwd)
            if heads is None or any(self.sh_eval_call(h, evals) is not None for h in heads):
                return True
        return False

    def sh_bound_stops(self, key, items):
        """For sh_bound_in: each command of items, in order, that can bind a name through a variable
        (k, True) or sources a file (k, False), a subshell's and a substitution's left out (h="$(eval
        ...)" binds nothing here). Which they are depends on the text and the directory it is read
        from alone (key), and they are few: asked of every command on every call, a library sourced
        by several scripts was searched whole each time (claude-config#4328). Found as far as the
        caller reads on and kept, so a command is asked about once, in the order it always was."""
        found = self.bound_marks.setdefault(key, [[], 0])  # [those found, how many commands were asked]
        i = 0
        while True:
            if i < len(found[0]):
                yield found[0][i]
                i += 1
                continue
            k = found[1]
            if k >= len(items):
                return
            (d, t), p = items[k]
            hit = None
            if len(p["scope"]) == 1:
                if self.sh_indirect(self.sh_strip_openers(t)):
                    hit = (k, True)
                elif self.sh_source_target(t) is not None:
                    hit = (k, False)
            found[1] = k + 1
            if hit:
                found[0].append(hit)

    def sh_bound_in(self, path, names, cwd, cwd_known, word, depth, seen, evals=None):
        """The names among names that a sourced file binds, anywhere in it (a function's body too, as
        it can be called later), or in a file it sources, whose path is worked out from the file's
        own variables (sh_known; word is its BASH_SOURCE, cwd the directory it runs in). All of them
        where it cannot be read, is past MAX_DEPTH, or binds a name through a variable (eval,
        read "$n"...). A file it sources whose path cannot be worked out is not followed: the gate
        refuses that file when it reads it (claude-config#2465), so what it binds is never relied on.

        Given evals (a dict the caller then polices calls with), a function whose body evaluates one
        of its own arguments (sh_evaluator) binds nothing by being defined: it is added to evals, and
        a call to it binds what the condition it is handed binds, so the caller judges each call
        (sh_eval_call). This file's own calls to one are judged here (claude-config#2538)."""
        frame = self.walk_frames[-1] if self.walk_frames else None
        if frame is not None:  # a walk being made keeps how deep its readings go (lib/walk-once.py)
            if not frame["inside"]:
                self.dir_reads += 1  # a reading the walk did not keep as a call it can make again
            elif not frame["fixed"]:
                frame["rel"] = max(frame["rel"], depth - frame["depth"])
        if not names and evals is None:
            return set()  # with evals, still read for the functions it defines that evaluate (#2912)
        real = os.path.realpath(path)
        if real in seen:
            return set()
        if depth > MAX_DEPTH:
            self.dir_reads += 1  # how deep the walk is decided this (lib/walk-once.py)
            return set(names)
        seen.add(real)
        self.tick(path)
        try:
            text = self.content(real).decode("utf-8", "replace")
        except OSError:
            return set(names)
        # One file is asked about by every script that sources it, and by each file between them,
        # with mostly the same names: lib/ai-review-common.sh was read whole 8 times judging the
        # merge helper. Whether a text binds a name depends on nothing else, so each answer is kept
        # for the run, by the text itself (claude-config#2576).
        # A name sh_could_bind does not list the text cannot bind (sh_binds_any), and most names a
        # file is asked about are not in it (claude-config#2918).
        told = self.binds_memo.setdefault(text, {})
        could = None
        for n in names:
            if n not in told:
                if could is None:
                    could = sh_could_bind(text)
                told[n] = (n in could or not SH_WORD_RUN.fullmatch(n)) and self.sh_binds(n, text)
        bound = {n for n in names if told[n]}
        try:
            cmds, parts = self.parsed(text, cwd)
        except self.sw.Unreadable:  # a text the reader cannot read; any other error is a fault (#2573)
            return set(names)
        known, items, struct = None, list(zip(cmds, parts)), None
        for k, indirect in self.sh_bound_stops((text, cwd), items):
            (d, t), p = items[k]
            if indirect:
                if evals is None:
                    return set(names)
                if struct is None:
                    struct = self.sh_struct(items, text) or False
                ev = self.sh_evaluator(text, items, struct, k)
                if ev is None:
                    return set(names)
                evals.setdefault(ev[0], set()).add(ev[1])
                continue
            if known is None:
                known = self.sh_known(text, cwd, word, cwd_known, depth)
            wd = self.sh_dir(d) if cwd_known and self.sh_cwd_at(known, p["start"]) else SH_UNKNOWN_DIR
            v, bad = self.sh_source_word(t, wd, lambda n, at=p["start"]: self.sh_home(
                n, text, self.sh_at(known, n, at)), word)
            if v is not None and self.is_file(self.resolve(v, d)):
                bound |= self.sh_bound_in(self.resolve(v, d), names, d, wd != SH_UNKNOWN_DIR, v, depth + 1, seen,
                                          evals)
        if evals and any(self.sh_eval_unsafe(self.sh_strip_openers(t), evals, d)
                         for (d, t), p in items if len(p["scope"]) == 1):
            return set(names)
        return bound

    def py_args(self, text, name, d):
        """(sys.argv, the variables in os.environ) for the python command text runs, as far as they are
        certain: an argv entry is None where it is not, and every entry after one that can become
        other than one word; argv itself is None where which word is the script is not certain."""
        words, k, toks = [], 0, self.sh_tokens(text)
        while k < len(toks):
            kind, raw = toks[k]
            if kind == "op":
                if not SH_REDIRECT.fullmatch(raw):
                    break
                k += 2
                continue
            words.append(raw)
            k += 1
        script = self.shell["script"]
        vals = [self.sh_word(w, d, self.sh_var, script, False) for w in words]
        at = next((i for i, (v, sp) in enumerate(vals) if v is not None and not sp and os.path.basename(v) == name), None)
        if at is None:
            return None, {}
        env = {n: self.sh_var(n) for n in self.shell["exported"]}
        for (v, sp), w in zip(vals[:at], words[:at]):
            m = re.match(r"([A-Za-z_]\w*)=", w)
            if m:
                env[m.group(1)] = self.sh_word(w[m.end():], d, self.sh_var, script, True)[0]
            elif v is None or v.startswith("-"):
                env = {}  # env -i, env -u and the like: what it leaves is not worked out here
        j, argv = at + 1, None
        while j < len(vals):
            v, sp = vals[j]
            if v is None or sp:
                return None, env
            if v == "--":
                j += 1
                if j >= len(vals) or vals[j][0] is None or vals[j][1]:
                    return None, env
                argv, j = [vals[j][0]], j + 1
                break
            if v == "-" or not v.startswith("-"):
                argv, j = [v], j + 1
                break
            if v.startswith("--"):
                j += 2 if v == "--check-hash-based-pycs" else 1
                continue
            letters, step = v[1:], 1
            for i, ch in enumerate(letters):
                if ch == "m":
                    return None, env
                if ch == "c":
                    argv, step = ["-c"], 1 if letters[i + 1:] else 2
                    break
                if ch in "WX":
                    step = 1 if letters[i + 1:] else 2
                    break
            j += step
            if argv:
                break
        if argv is None:
            return ([""] if j >= len(vals) else None), env
        # Each argument as written too, for a sys.path entry whose value is not known (#2854).
        raws = [None]
        for (v, sp), w in zip(vals[j:], words[j:]):
            if sp:
                break
            argv.append(v)
            raws.append(w)
        self.py_cmd["argv_raw"] = raws
        return argv, env

    def sh_tokens(self, s):
        """s's words and operators, as (kind, raw text), up to the first unquoted line break, read once
        for each text, as a list of the caller's own: judging the claude-sync suite asked for 50,000
        readings of 20,000 texts, 0.09 s of them repeats (claude-config#2918)."""
        got = self.tokens_memo.get(s)
        if got is None:
            got = self.tokens_memo[s] = tuple(self.sh_tokens_read(s))
        return list(got)

    def sh_tokens_read(self, s):
        """sh_tokens, read afresh."""
        out, i, n = [], 0, len(s)
        while i < n:
            c = s[i]
            if c == "\n":
                break
            if c == "\\" and s[i + 1:i + 2] in ("", "\n"):
                # A backslash newline joins the next line on, and one at the end is the command's own
                # continuation, cut off by the reader (claude-sync's `read ... < "$ans" \`, then
                # `&& ...`): no word, or it read as a name nobody could spell (claude-config#2538).
                i += 2
                continue
            if c.isspace():
                i += 1
                continue
            m = SH_REDIRECT.match(s, i)
            if m:
                out.append(("op", m.group(0)))
                i = m.end()
                continue
            # Matched where it stands, not on a copy of the rest of s for every token (#2918).
            m = SH_TOKEN_OP.match(s, i)
            if m:
                out.append(("op", m.group(0)))
                i = m.end()
                continue
            end = self.sh_word_end(s, i)
            out.append(("word", s[i:end]))
            i = max(end, i + 1)
        return out

    @staticmethod
    def sh_close(s, i):
        """The index of the ) closing the $( that ends just before i, or None."""
        dq, n = False, len(s)
        while i < n:
            c = s[i]
            if c == "\\":
                i += 2
                continue
            if c == "'" and not dq:
                j = s.find("'", i + 1)
                if j < 0:
                    return None
                i = j + 1
                continue
            if c == '"':
                dq = not dq
            elif s.startswith("$(", i):
                j = Judge.sh_close(s, i + 2)
                if j is None:
                    return None
                i = j
            elif c == ")" and not dq:
                return i
            elif c == "(" and not dq:
                return None  # a subshell or a case pattern inside: not a form worked out here
            i += 1
        return None

    def sh_word_end(self, s, i):
        """Where the shell word starting at i ends: at unquoted space or an operator."""
        dq, n = False, len(s)
        while i < n:
            # Past the characters that only carry the word on (SH_WORD_PLAIN): every word of every
            # command was stepped one character at a time, 175,000 words judging the claude-sync
            # suite (claude-config#2918).
            i = (SH_WORD_PLAIN_DQ if dq else SH_WORD_PLAIN).match(s, i).end()
            if i >= n:
                break
            c = s[i]
            if c == "\\":
                i += 2
                continue
            if c == "'" and not dq:
                j = s.find("'", i + 1)
                if j < 0:
                    return n
                i = j + 1
                continue
            if c == '"':
                dq = not dq
            elif s.startswith("$(", i):
                j = self.sh_close(s, i + 2)
                if j is None:
                    return n
                i = j
            elif s.startswith("${", i):
                j = self.sh_brace_close(s, i + 2)
                if j is None:
                    # One it cannot pair (an apostrophe inside "${x:-it's}" is no quote) ends at the
                    # first }, as every ${ } did before.
                    j = s.find("}", i)
                if j < 0:
                    return n
                i = j
            elif not dq and (c.isspace() or c in ";&|<>()"):
                return i
            i += 1
        return n

    @staticmethod
    def sh_brace_close(s, i):
        """The index of the } closing the ${ that ends just before i, or None. The text inside can
        hold quotes, a substitution and another ${ } of its own (claude-sync's
        `"${SYNC_SELF_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"`), so the first } is not
        always the one: taken as it was, the word ended inside the substitution and the rest read as
        words of their own, one of them a name nobody could spell (claude-config#2538)."""
        dq, n = False, len(s)
        while i < n:
            c = s[i]
            if c == "\\":
                i += 2
                continue
            if c == "'" and not dq:
                j = s.find("'", i + 1)
                if j < 0:
                    return None
                i = j + 1
                continue
            if c == '"':
                dq = not dq
            elif s.startswith("$(", i):
                j = Judge.sh_close(s, i + 2)
                if j is None:
                    return None
                i = j
            elif s.startswith("${", i):
                j = Judge.sh_brace_close(s, i + 2)
                if j is None:
                    return None
                i = j
            elif c == "}" and not dq:
                return i
            i += 1
        return None

    def sh_word(self, raw, d, var, script, assign):
        """(the value of one raw shell word, or None where it is not certain; whether it can become
        other than one word). assign is True for a NAME=value's value, which is not split or globbed."""
        out, i, n, dq = [], 0, len(raw), False
        unknown = splits = False
        while i < n:
            c = raw[i]
            if c == '"':
                dq = not dq
                i += 1
                continue
            if c == "'" and not dq:
                j = raw.find("'", i + 1)
                if j < 0:
                    return None, True
                out.append(raw[i + 1:j])
                i = j + 1
                continue
            if c in "\\`":
                return None, True
            if c == "$":
                if raw.startswith("$(", i) and not raw.startswith("$((", i):
                    j = self.sh_close(raw, i + 2)
                    if j is None:
                        return None, True
                    v, i = self.sh_subst(raw[i + 2:j], d, var, script), j + 1
                else:
                    m = SH_PARAM.match(raw, i)
                    if not m:
                        return None, True
                    p, i = m.group(1) if m.group(1) is not None else m.group(2), m.end()
                    if p in ("@", "*") or "[@]" in p or "[*]" in p or p.startswith(("!", "#")):
                        return None, True  # as many words as there are values
                    v = self.sh_param(p, d, var, script, dq)
                if v is None:
                    unknown = True
                    splits = splits or not (dq or assign)
                elif not (dq or assign) and (not v or re.search(r"[\s*?\[]", v)):
                    return None, True
                else:
                    out.append(v)
                continue
            if not dq and (c.isspace() or c in ";&|<>(){}*?[~"):
                return None, True
            out.append(c)
            i += 1
        if dq:
            return None, True
        return (None if unknown else "".join(out)), splits

    def sh_param(self, p, d, var, script, dq):
        """The value of the parameter expansion ${p} or $p, or None where it is not certain: a name,
        BASH_SOURCE[0], and (claude-config#2465) ${X:-default} and ${X-default}, and ${X%pat},
        ${X%%pat}, ${X#pat} and ${X##pat} with a plain pattern (letters, digits, / . _ - * ?), such as
        ${BASH_SOURCE[0]%/*}. Only a name whose value is known has a known expansion: one the text never
        set can come from the environment, set or not, so its default is never taken on trust."""
        m = SH_EXPANSION.fullmatch(p)
        if not m:
            return None
        base = script if m.group(1) in ("BASH_SOURCE", "BASH_SOURCE[0]") else var(m.group(1))
        if base is None:
            return None
        if m.group(2):
            if base or m.group(2) == "-":
                return base
            if dq and "'" in m.group(3):
                return None  # inside double quotes a single quote is only text, which sh_word would drop
            return self.sh_word(m.group(3), d, var, script, True)[0]
        if m.group(4):
            pat, n, op = m.group(5), len(base), m.group(4)
            if not re.fullmatch(r"[A-Za-z0-9_./*?-]+", pat):
                return None
            # Shortest or longest, from the end (%) or the start (#): the first cut that matches.
            cuts = range(n, -1, -1) if op in ("%", "##") else range(n + 1)
            for k in cuts:
                if fnmatch.fnmatchcase(base[k:] if op[0] == "%" else base[:k], pat):
                    return base[:k] if op[0] == "%" else base[k:]
        return base

    def sh_subst(self, body, d, var, script):
        """What $(body) prints, for $(pwd), $(dirname X) and $(cd X && pwd); None for anything else,
        and where cd would fail. The cd may clear CDPATH in front of it, take -P or -L, and send its
        own output anywhere (2>/dev/null, >/dev/null 2>&1), and pwd may send its errors away, which
        changes nothing printed: the disk-clean helpers' `CDPATH= cd -P "$D" 2>/dev/null && pwd -P`
        (claude-config#2538)."""
        if "\n" in body.strip():
            return None  # more than one line of commands: sh_tokens would read only the first
        toks = self.sh_tokens(body.strip())
        vals, redirects, cdpath = [], [], False
        i = 0
        while i < len(toks):
            k, t = toks[i]
            if k == "op" and SH_REDIRECT.fullmatch(t):
                # A redirection, and the word it takes unless it is a duplication onto a number.
                target = toks[i + 1][1] if i + 1 < len(toks) and toks[i + 1][0] == "word" else None
                if target is None:
                    return None
                redirects.append((len([v for v in vals if v == "&&"]), t, target))
                i += 2
                continue
            if k == "op":
                if t != "&&":
                    return None
                vals.append(t)
                i += 1
                continue
            if not vals and re.fullmatch(r"CDPATH=(?:''|\"\")?", t):
                cdpath = True  # CDPATH cleared for the cd, so a relative target is taken as written
                i += 1
                continue
            v, sp = self.sh_word(t, d, var, script, False)
            if v is None or sp:
                return None
            vals.append(v)
            i += 1
        # A redirection on the cd (before the &&) only moves what cd says; on pwd, only its errors
        # may go, as anything else changes or empties what it prints.
        for seg, op, target in redirects:
            if seg == 0 and vals[:1] == ["cd"]:
                continue
            if op in ("2>", "2>>"):
                continue
            return None
        if cdpath and vals[:1] != ["cd"]:
            return None
        if vals[:1] == ["cd"] and vals[1:2] in (["-P"], ["-L"]):
            physical = vals[1] == "-P"
            vals = [vals[0]] + vals[2:]
            if len(vals) in (4, 5) and vals[2:4] == ["&&", "pwd"] and vals[4:] in ([], ["-P"]):
                vals = vals[:4] + (["-P"] if physical else vals[4:])
            else:
                return None
        # Where the directory it runs in is not certain (claude-config#2465), what pwd prints, and
        # where a relative cd goes, are not either.
        here = None if self.sh_dir(d) == SH_UNKNOWN_DIR else os.path.abspath(d or os.getcwd())
        if vals in (["pwd"], ["pwd", "-P"]):
            self.dir_reads += 1  # the directory is the answer (lib/walk-once.py)
            return None if here is None else here if len(vals) == 1 else os.path.realpath(here)
        if len(vals) == 2 and vals[0] == "dirname":
            p = vals[1].rstrip("/")
            if not vals[1]:
                return "."
            if not p:
                return "/"
            return (p[:p.rfind("/")].rstrip("/") or "/") if "/" in p else "."
        if len(vals) in (4, 5) and vals[0] == "cd" and vals[2:4] == ["&&", "pwd"] and vals[4:] in ([], ["-P"]):
            target = vals[1]
            if not target or target.startswith("-") or (os.environ.get("CDPATH") and not cdpath
                                                         and not os.path.isabs(target)
                                                         and not target.startswith((".", "/"))):
                return None
            target = os.path.expanduser(target) if target.startswith("~") else target
            if not os.path.isabs(target):
                self.dir_reads += 1  # the directory decides where a relative cd goes (lib/walk-once.py)
            if here is None and not os.path.isabs(target):
                return None
            p = os.path.normpath(os.path.join(here or "/", target))
            if not os.path.isdir(p):
                return None
            return os.path.realpath(p) if vals[4:] else p
        return None

    @staticmethod
    def resolve_in(base, level, module, names):
        """resolve_py() under one folder: the files, or None when the import's first part is not
        there, or False for a part after it that is missing."""
        parts = [p for p in module.split(".") if p]
        found, d = [], base
        for i, part in enumerate(parts):
            p = os.path.join(d, part)
            if os.path.isfile(p + ".py"):
                found.append(p + ".py")
                return found  # a module: what follows its name is an attribute, not a file
            if os.path.isdir(p):
                if os.path.isfile(os.path.join(p, "__init__.py")):
                    found.append(os.path.join(p, "__init__.py"))
                d = p
                continue
            return False if (level or i) else None
        if level and not parts and os.path.isfile(os.path.join(d, "__init__.py")):
            found.append(os.path.join(d, "__init__.py"))
        for n in names:
            if n == "*":
                continue
            p = os.path.join(d, n)
            if os.path.isfile(p + ".py"):
                found.append(p + ".py")
            elif os.path.isfile(os.path.join(p, "__init__.py")):
                found.append(os.path.join(p, "__init__.py"))
            elif level and not parts and not os.path.isfile(os.path.join(d, "__init__.py")):
                return False  # `from . import n` with no module n and no package to hold it
        return found

    @staticmethod
    def resolve_import(spec, base):
        """The file a relative or absolute import names, False when none is there, or None for a
        package or a node builtin. Tried as node and TypeScript do: the path itself, with each
        extension, the .ts a .js names, a folder's package.json main, and a folder's index."""
        spec = spec.split("?", 1)[0]
        if spec.startswith("file://"):
            spec = spec[len("file://"):]
        if not (spec.startswith("./") or spec.startswith("../") or spec in (".", "..") or spec.startswith("/")):
            return None
        p = os.path.normpath(os.path.join(base, spec))
        stem, ext = os.path.splitext(p)
        tries = [p] + [p + e for e in JS_EXT + (".json",)] + [stem + e for e in JS_TO_TS.get(ext, ())]
        if os.path.isdir(p):
            try:
                with open(os.path.join(p, "package.json"), "rb") as f:
                    main = json.loads(f.read(MAX_FILE).decode("utf-8", "replace")).get("main")
                if isinstance(main, str) and main:
                    m = os.path.normpath(os.path.join(p, main))
                    tries += [m] + [m + e for e in JS_EXT] + [os.path.join(m, "index" + e) for e in JS_EXT]
            except (OSError, ValueError, AttributeError):
                pass
            tries += [os.path.join(p, "index" + e) for e in JS_EXT + (".json",)]
        for t in tries:
            if os.path.isfile(t):
                return t
        return False

    def line(self, s, cwd, depth, whole):
        """The reason a command line posts, or None. Its shell variables are its own: a script read
        here starts with none, and the caller's are back once it is read."""
        if "\0" in s:
            # Read as commands, a NUL is read three ways: bash drops it and runs the rest (`bash
            # po<NUL>st.sh` runs post.sh), zsh keeps it inside the word, and every program it reaches
            # ends the word there. So none of its words can be worked out, and before this the shared
            # reader's words reached os.path and crashed the gate (claude-config#2892). Unfollowed:
            # no finding that it posts. A file bash refuses as binary never gets here (script_body).
            self.next_script, self.next_cwd_known, self.next_on_disk, self.next_program = None, True, False, None
            self.next_zero = self.next_handed = self.next_ran = None
            return self.unfollow("it holds a NUL byte, which bash drops, zsh keeps inside a word and every "
                                 "program reads as the end of one, so what it runs cannot be worked out "
                                 "(claude-config#2892)")
        saved, self.shell = self.shell, self.shell_scope(s, cwd, self.next_script, self.next_cwd_known)
        self.shell["on_disk"] = self.next_on_disk
        self.shell["program"] = self.next_program
        self.shell["zero"], self.next_zero = self.next_zero, None
        self.shell["ran"], self.next_ran = self.next_ran, None
        self.shell["parent"] = saved  # the text that runs this one, whose output carries it (#2913)
        # A text that a command of a text the reader gave up on runs or sources may never be run,
        # where that command is quoted words, so its writes are noted as that text's own are
        # (read_roughly, claude-config#3878).
        self.shell["crude"] = bool(saved.get("crude"))
        self.next_script, self.next_cwd_known, self.next_on_disk, self.next_program = None, True, False, None
        handed, self.next_handed = self.next_handed, None
        try:
            # Where in s each command is, for sh_var (claude-config#2465): a variable's value is known
            # only over part of the text. every_command gives s's own commands in commands() order,
            # with a wrapper's commands after it at a depth of one or more; those take its place.
            try:
                parts = self.parsed(s, cwd)[1]
                starts = [p["start"] for p in parts]
            except self.sw.Unreadable:
                parts, starts = [], []  # read by the crude cut, so no command's place is known
                self.shell["crude"] = True  # and a write it lists may be quoted words (read_roughly)
            # The command of a package script that the words after the script's name land in: the one
            # they are written inside, as the shell reads text added to the end of a line, which a
            # command inside a substitution earlier in it is not (script_handed, claude-config#3143).
            # (where it starts, what hands the words, the words), else None.
            landed = max((p["start"] for p in parts if p["start"] <= handed[0] < p["end"]), default=None) \
                if handed else None
            self.shell["handed"] = (landed,) + tuple(handed[1:]) if landed is not None else None
            # Where each process substitution of s is, <( ), >( ) or zsh's =( ) (claude-config#3213):
            # the reader lists one with the substitutions of the command it is written in. A program
            # inside one that runs its input reads what feeds it, or what feeds the command around it
            # (`echo CODE | cat <(bash)` ran CODE in bash 3.2.57, measured 2026-11-18), which is not
            # worked out here, so that input is unread (fed_pieces). And what the one command inside
            # one prints is kept (proc_out), for a program handed it as the file it runs
            # (handed_procs in lib/sh-walk-shapes.py): None for one holding more than one command.
            procs = sorted({(a, b) for p in parts for a, b, _ in p["inner"] if s.startswith(("<(", ">(", "=("), a)})
            outermost = []
            for a, b in procs:
                if not outermost or a >= outermost[-1][1]:
                    outermost.append((a, b))
            proc_starts = [a for a, _ in outermost]
            proc_out = {}
            in_proc, home = False, None
            k = 0
            # The positional parameters a `bash -c '...' _ a b` string's own commands see, while they
            # are being read (claude-config#2538): (the -c record's depth, its values), or None.
            pos = None
            # Where the command being read is, for held_input (claude-config#3229): its place among
            # s's commands, or its wrapper's, and the wrappers it is inside, outermost first, each as
            # [its depth, its text, its directory, which of its string's commands is being read].
            wraps = []
            # The depth of a function body's first command whose string was read as its shell gets
            # it (headed_filled in lib/sh-walk-shapes.py, claude-config#3252), while the reader's
            # commands for that string, which that reading stands in for, are passed over.
            headed = None
            rough_text, rough_under = bool(self.shell.get("crude")), None
            # What a shell is handed on its input, or in a file s writes, is read by this walk (fed,
            # note_writes, script), with the rules of a script and not of a typed command. The walk
            # does not look behind `builtin`, so the reader gives what such a command is handed.
            for d, text, wrapper, why, wdepth in self.sw.every_command(s, cwd, feed="builtin"):
                if headed is not None:
                    if wdepth > headed:
                        continue
                    headed = None
                if rough_under is not None and wdepth <= rough_under:
                    rough_under = None
                self.shell["crude"] = rough_text or rough_under is not None
                d = self.settled_dir(d)  # a cd built from $0 or BASH_SOURCE, worked out (#2913)
                while wraps and wraps[-1][0] >= wdepth:
                    wraps.pop()
                if wraps:
                    wraps[-1][3] += 1
                place = k if not wdepth else k - 1
                self.shell["where"] = (place if 0 <= place < len(starts) else None, wraps)
                if not wdepth:
                    self.shell["at"] = starts[k] if k < len(starts) else None
                    k += 1
                    # Inside a process substitution, and so are the commands a wrapper in one runs,
                    # which come after it at a depth of one or more (claude-config#3213). home is the
                    # innermost one it is inside, and held what each one written in it prints.
                    here = self.shell["at"]
                    j = bisect.bisect_right(proc_starts, here) - 1 if procs and here is not None else -1
                    in_proc = j >= 0 and here < outermost[j][1]
                    home = max((p for p in procs if p[0] < here < p[1]), default=None) if in_proc else None
                    held = None
                    if procs and here is not None:
                        held = [(s[a:b], proc_out.get((a, b))) for a, b in sorted(
                            (a, b) for a, b, _ in parts[k - 1]["inner"] if s.startswith(("<(", "=("), a))]
                    self.shell["procs_here"] = held
                else:
                    self.shell["procs_here"] = None
                if pos and wdepth <= pos[0]:
                    pos = None  # past the string's commands
                self.shell["positional"] = pos[1] if pos and wdepth == pos[0] + 1 else None
                # Whether this command's input is exactly what the command before it printed, for
                # note_writes (claude-config#2721): True only where the text before it is that
                # command, written whole, then a pipe. Anything else, a group, subshell, loop or if
                # feeding the pipe, a pipe into a group, a substitution, a wrapper's command, no pipe
                # seen at all, is False, and its input is not known: three lessons reviews (8fe178b,
                # 4949370, cfe5824) each found a reading of the pipe that guessed a known input.
                at = self.shell["at"] if not wdepth else None
                prev = self.shell.get("last_cmd")
                fed = after_pipe = False
                if at is not None:
                    # s[:end] is s[:at].rstrip(), found by stepping back over the white space alone:
                    # cutting the whole text before every command costs a copy of it each time, 0.27
                    # seconds over claude-sync's 14,000 commands (claude-config#2784).
                    end = at
                    while end and s[end - 1].isspace():
                        end -= 1
                    # Whether any pipe feeds this command, known or not, for input_code (#2887).
                    after_pipe = s.endswith(("|", "|&"), 0, end) and not s.endswith("||", 0, end)
                    if after_pipe and prev is not None:
                        feeder = end - (2 if s.endswith("|&", 0, end) else 1)
                        fed = prev[0] < at and s[prev[0]:feeder].strip() == prev[1].strip()
                self.shell["piped"] = fed
                self.shell["after_pipe"] = after_pipe
                self.shell["in_proc"] = in_proc
                self.shell["outer"] = not wdepth
                # A call of a function that evaluates its argument in this shell: what it evaluates,
                # written out, is judged as a command line (#2912).
                reason = self.sh_eval_text_reason(text, d, depth) if not wdepth else None
                if reason:
                    return reason
                # A string the first command of a function's body hands a shell, read as that shell
                # gets it (#3252). Where that reading holds, the command is judged as it was before
                # the reader passed the header over, with no wrapper named.
                filled = self.headed_filled(d, text, wrapper, why, depth) if wrapper and not wdepth else None
                if filled:
                    return filled
                if filled is not None:
                    headed, wrapper = wdepth, ""
                reason = self.record(d, text, wrapper, why, depth, whole)
                if reason:
                    return reason
                if wrapper:
                    wraps.append([wdepth, text, d, -1])
                    if why == self.sw.WHY_QUOTE and rough_under is None:
                        rough_under = wdepth
                if not wdepth:
                    self.shell["last_cmd"] = (at, text) if at is not None else None
                    if home is not None:
                        # What the process substitution it is in prints, where it is the only command
                        # there: a second one, or one a wrapper runs, leaves that unknown (#3213).
                        proc_out[home] = self.shell.get("last_out") if home not in proc_out else None
                elif home is not None:
                    proc_out[home] = None
                if pos and wdepth == pos[0] + 1 and not self.sh_keeps_positional(text, d):
                    pos = (pos[0], [])  # shifted, set, or a sourced file that may do either
                if wrapper.endswith(" -c") and wrapper.split()[0] in SHELLS:
                    values = self.sh_positional(text, d)
                    pos = (wdepth, values) if values is not None else None
            return None
        finally:
            self.shell = saved

    def record(self, d, text, wrapper, why, depth, whole):
        """judge() for one command, with py_cmd set to where the Python it starts looks for imports:
        its own PYTHONPATH assignment (env's too), else one exported earlier in the line, else the
        session's (claude-config#2358). Put back afterwards, so a script read as commands inside it
        does not change what the rest of this command is judged with. Each command is one step of
        the walk's budget (tick)."""
        self.tick()
        # The first command of a function body on the opener's own line (`run() { bash post.sh; }`)
        # comes from the reader with the opener in front, which made `run()` its program, so the bash
        # it runs was never judged (claude-config#2832). It is judged from past the opener, as the
        # same command on a line of its own is.
        lead = text.lstrip()
        if SH_FUNC_DEF.match(lead) or SH_FUNCTION_NAMED.match(lead):
            body = self.sh_strip_openers(text)
            if body:
                text = body
        rest, assigns = self.rest_of(text)
        words = self.words_of(rest)
        self.sh_note(text, words, assigns, d)
        value = None
        for a in assigns.split("\n"):
            for w in self.words_of(a) if a.strip() else ():
                if w.startswith("PYTHONPATH="):
                    value = self.sh_pythonpath(w[len("PYTHONPATH="):], text, d)
        # An assignment the reader left among the words, behind one that adds to a variable
        # (py_appended in lib/py-file-runs.py, #3600); one adding to PYTHONPATH adds to the session's.
        # Where the command itself, or the text before it, gave the variable a value, the shell
        # adds to that one: it is kept as a second PYTHONPATH (also), which a PYTHONWARNINGS
        # module is looked for through as well (py_env_loads), so it can only refuse more.
        also = None
        for w in words[:self.py_appended(words)]:
            if w.startswith("PYTHONPATH="):
                value, also = self.sh_pythonpath(w[len("PYTHONPATH="):], text, d), None
            elif w.startswith("PYTHONPATH+="):
                held = also if also is not None else self.sh_var("PYTHONPATH") if value is None else value
                if held is not None:
                    also = self.sh_pythonpath(held + w[len("PYTHONPATH+="):], text, d)
                value = self.sh_pythonpath(self.session_pythonpath + w[len("PYTHONPATH+="):], text, d)
        if words and words[0] == "export":
            for w in words[1:]:
                if w.startswith("PYTHONPATH="):
                    named = self.py_path(self.sh_pythonpath(w[len("PYTHONPATH="):], text, d), d)
                    self.exported = self.exported_path(named)
        elif not words and value is not None:
            self.exported = self.exported_path(self.py_path(value, d))
        here = abs_dir(d) if d and d[0] == "/" else os.path.abspath(d or os.getcwd())
        if value is not None:
            path, raw = self.py_path(value, d), value
        elif self.exported is not None:
            path, raw = self.exported, self.sh_var("PYTHONPATH")
        else:
            raw = self.session_pythonpath
            path = self.py_path(raw, d)
        # An empty entry in PYTHONPATH is the folder the command runs in, which py_path leaves out
        # (py_only_beside in lib/py-file-runs.py, claude-config#3600).
        empty = bool(raw) and "" in raw.split(os.pathsep)
        # The word past its last slash, as os.path.basename gives it, without a call for each word.
        interp = next((w for w in words[:3] if PY_RUNTIME.match(w[w.rfind("/") + 1:])), None)
        self.py_ran += bool(interp)
        # plain: the interpreter is the command itself (run by name, or by its path, which the shell
        # words call a "direct" wrapper), as written, past only reserved words and assignments: not
        # one a runner command_rest reads past runs (sudo, env, exec), nor a wrapper's string (bash
        # -c, xargs), a package manager or a script read as commands; and the line changes nothing
        # about which python that is (found_nowhere, claude-config#2631).
        plain = False
        if interp and words[0] == interp and depth == 0 and wrapper in ("", "direct") and self.shell.get("outer"):
            typed = self.sw.command_words(text.lstrip().lstrip("("))
            while typed and (typed[0] in self.sw.RESERVED or SH_ASSIGN_LIKE.match(typed[0].lstrip("\"'"))):
                typed = typed[1:]
            plain = typed[:1] == [interp] and not PY_ENV_CHANGE.search(whole or "")
        saved, self.py_cmd = self.py_cmd, {"path": path, "cwd": here, "interp": interp, "plain": plain,
                                           "empty": empty}
        if also:
            self.py_cmd["also"] = {"path": self.py_path(also, d), "empty": "" in also.split(os.pathsep)}
        # An export read inside a script this command runs in its own shell ends with that shell; one
        # read inside a sourced script (`source`, `.`) really exports into the caller, so it is kept
        # (claude-config#2409).
        sourced = bool(words) and words[0] in ("source", ".")
        saved_exported = self.exported
        try:
            # The modules a NODE_OPTIONS it sets has node load, whatever it runs (#2912), and what a
            # PYTHONWARNINGS or PYTHONSTARTUP it sets has python3 load (lib/py-file-runs.py, #3600).
            # The line past this command, where a python3 a module exported before it reaches may
            # be started: from the last place the command is written, so none before it counts.
            # Worked out only where py_env_loads asks for it: the search and the copy are as long
            # as the whole text, so made for every command of a script they cost its length squared.
            def later():
                at = (whole or "").rfind(text.strip())
                return whole[at + len(text.strip()):] if at >= 0 and text.strip() else ""
            reason = self.node_options(text, d, depth) \
                or self.py_env_loads(text, d, depth, lambda: self.judge(d, text, wrapper, why, depth, whole), later) \
                or self.judge(d, text, wrapper, why, depth, whole)
            if not reason and wrapper and words[:1] == ["builtin"]:
                # The reader names the wrapper behind `builtin` (claude-config#4507), and the
                # readings above then take the command for that wrapper, which the walk does not
                # see behind `builtin`. Read with no wrapper named as well, the words after
                # `builtin` are judged as a command it may run. A second reading after the first,
                # so it can refuse a command the first let through and never the reverse.
                reason = self.judge(d, text, "", "", depth, whole)
            if not reason:
                codes = len(self.made_code)
                self.note_writes(d, text, whole)  # for a later command that runs what it wrote (#2525, #2721)
                if self.curlrc_noted or len(self.made_code) != codes:
                    # A curl config left naming an endpoint, for a later call judged alone (#2893).
                    reason = self.curlrc_written(len(self.made_code) != codes)
            return reason
        finally:
            self.py_cmd = saved
            if not sourced:
                self.exported = saved_exported

    def exported_path(self, named):
        """What an export of PYTHONPATH naming the folders named leaves exported. In a text the
        reader gave up on (read_roughly) the export may be words a shell only prints, or a real one
        whose value the crude cut split, so which folders are exported after it is not known
        (claude-config#3878): the path is PY_PATH_UNREAD alone, the entry at which a later Python's
        imports stop being placed (resolve_py). No folder is kept beside it, the ones exported
        before included: every reader of the path stops at that entry, so one would decide nothing."""
        return [PY_PATH_UNREAD] if self.read_roughly() else named

    def path_unread(self):
        """Whether the PYTHONPATH the Python being judged starts with holds the entry an export in
        a text given up on leaves (exported_path). With the switch off (plain) no export leaves
        one, so a folder of that very name on the path is the folder that is not there."""
        return not self.plain and PY_PATH_UNREAD in self.py_cmd["path"]

    def rest_of(self, text):
        """The shared reader's command_rest(text), worked out once for each text. What it gives
        depends on the text alone, and the walk of a script's variables, the names a command binds
        and the judging of each command all ask it of the same commands: 120,404 times judging the
        suite of the merge helper, a sixth of that walk's time (measured 2026-11-10, #2678)."""
        got = self.rest_memo.get(text)
        if got is None:
            got = self.rest_memo[text] = self.sw.command_rest(text)
        return got

    def words_of(self, rest):
        """The shared reader's command_words(rest), worked out once for each text, as a list of the
        caller's own."""
        got = self.words_memo.get(rest)
        if got is None:
            got = self.words_memo[rest] = tuple(self.sw.command_words(rest))
        return list(got)

    def judge(self, d, text, wrapper, why, depth, whole, fed_by=None):
        """The reason one command posts, or None: the command as it is written, and then, where a word
        of it holds a variable or a substitution whose value is certain, the same command with those
        words written out (sh_placed, claude-config#2678). `python3 "$ROOT/tools/post.py"` named no
        file as written, so a script run through a variable was never read, where the same file run
        by a literal path was. The second reading comes after the first and only where the first
        found nothing, so it can refuse a command the first let through and never the reverse.
        A command run under the installed no network wrapper is none of this gate's to read, and
        what it may have written is unread from there on (under_no_network in
        lib/no-network-route.py, claude-config#3173). fed_by is the command as the text wrote it
        where text is only the words after a program that may run them (judge_behind_unknown,
        claude-config#3277): what feeds those words is what feeds that command."""
        if self.under_no_network(text, depth):
            return None
        reason = (self.judge_written(d, text, wrapper, why, depth, whole, fed_by)
                  or self.judge_unglued(d, text, depth, whole))
        # And a shell, its code or its script named another way: $SHELL, /dev/stdin, a line read and
        # then run, xargs, \$( ) in a double quoted string (lib/sh-walk-shapes.py, claude-config#3251),
        # and a string whose outer shell fills something in inside its own single quotes (#3316).
        reason = reason or self.judge_unread_shapes(d, text, wrapper, depth, whole)
        # And the command zsh runs behind one of its short forms (`for x (1) curl ...`), which stands
        # in the text of the form's own command (lib/zsh-short-forms.py, #4663).
        reason = reason or self.judge_behind_form(d, text, depth, whole, fed_by or text)
        # And the words after a program the gate does not know, which may run them, read as the
        # command they spell (`op run -- node --test x.test.js`; lib/unknown-program.py, #3277).
        reason = reason or self.judge_behind_unknown(d, text, wrapper, depth, whole, fed_by or text)
        if reason:
            return self.mod_tests_seen(d, text, depth, reason)
        placed = self.sh_placed(text, d)
        if not placed:
            return None
        was, self.placing = self.placing, True
        try:
            return self.mod_tests_seen(d, text, depth,
                                       self.judge_written(d, placed, wrapper, why, depth, whole, fed_by or text))
        finally:
            self.placing = was

    def mod_tests_seen(self, d, text, depth, reason):
        """reason, as it was handed in: what judge() found for one command. On the way a refused
        `bun test` that the call's own line runs (depth 0) in a mod's folder is kept, with that
        folder, for mod_tests_note (claude-config#3356). A folder is a mod's where it, or a folder
        above it, holds .claude-plugin/plugin.json, and only where the directory the command runs in
        is certain (sh_cwd). Nothing here decides what is refused."""
        if not reason or depth != 0:
            return reason
        words = self.words_of(self.rest_of(text)[0])
        if len(words) < 2 or os.path.basename(words[0]) != "bun" or self.operands(words)[0] != "test":
            return reason
        wd = self.sh_cwd(d)
        if wd == SH_UNKNOWN_DIR:
            return reason
        folder = os.path.normpath(self.resolve(".", wd))
        while not os.path.isfile(os.path.join(folder, ".claude-plugin", "plugin.json")):
            parent = os.path.dirname(folder)
            if parent == folder:
                return reason
            folder = parent
        self.mod_tests = (reason, folder)
        return reason

    def mod_tests_note(self, reason):
        """The sentence a refusal gains where what the gate could not follow is a `bun test` typed in
        a mod's folder (mod_tests_seen): the command that runs that mod's tests, with the folder
        written out as it must be typed. "" for any other refusal. On 2026-11-20 a builder typed
        `bun test tests/rules.test.ts tests/register.test.ts` in a mod's folder, was refused for an
        import the gate could not find, and was told nothing of `claude plugin test`, which ran
        (claude-config#3356). main() adds it only to a refusal that is no finding of a post, so a
        test that posts is never pointed at a command this gate does not read."""
        if not self.mod_tests or self.mod_tests[0] not in reason:
            return ""
        folder = shlex.quote(self.mod_tests[1])
        return (" This is bun test typed in a mod's folder. Run that mod's tests with `claude plugin test "
                f"{folder}` instead: it runs every *.test.ts and *.test.tsx under that folder, and takes no "
                "file name and no filter (claude-config#3356).")

    def judge_unglued(self, d, text, depth, whole):
        """The reason a command with a redirection glued to its name, or a file glued to the < that
        gives it, posts, or None (claude-config#3229). The shell reads `bash<post`, `bash <post`
        and `bash 0<post` as bash given post on its input. The command's words are split on white
        space alone, so `bash<post` was the name of a program no rule knows, and `<post` a word
        naming no file: the file was read only as `bash < post`, where it is a word of its own
        (measured 2026-11-18 with a file written by a program the gate does not read: `bash < gen`
        refused, `bash <gen`, `bash 0<gen`, `bash<gen` and `python3<gen` passed). The command is
        judged again with a space each side of every redirection (sh_tokens), as the reader gives
        that text: a string a shell whose name was glued is handed (`bash>log -c '...'`) as a
        command line, since the reader gave its commands to nobody, and the rest by judge_written
        with what feeds it found by the words as written. Another reading after the first, so it
        can refuse a command the first let through and never the reverse."""
        rest = self.rest_of(text)[0]
        named = SH_GLUED_NAME.match(rest)
        if named and named.group(1).isdigit():
            named = None
        if not named and not SH_GLUED_INPUT.search(rest):
            return None
        toks = self.sh_tokens(rest)
        if all(kind == "word" or SH_REDIRECT.fullmatch(t) for kind, t in toks):
            spaced = " ".join(t for _, t in toks)
            if spaced.split() == rest.split():
                return None  # the < is inside a quoted word: nothing is glued
        elif named:
            spaced = named.group(1) + " " + rest[named.end(1):]  # a process substitution among its words
        else:
            return None
        wrapper, string, why = self.sw.wrapped(spaced) or ("", None, "")
        if named and string is not None and not why:
            if depth >= MAX_DEPTH:
                return self.unfollow(f"{named.group(1)} runs a string more than {MAX_DEPTH} deep, which is not read")
            inner = self.line(string, d, depth + 1, string)
            if inner:
                return f"{wrapper} runs a string, one of whose commands posts: {inner}"
        return self.judge_written(d, spaced, wrapper, why, depth, whole, text)

    def sh_placed(self, text, d):
        """One command's text with each word that holds a variable or a substitution written out,
        where its value is certain (sh_word, as a sourced file's path is worked out); None where no
        word is. A word whose value is not certain stays as written, so it names no file and is not
        read, as before: refusing it is the half of claude-config#2678 kept off until what it would
        refuse in this repository is measured. A source or . command has its own reading (judge)."""
        if "$" not in text and "`" not in text:
            return None
        rest = self.rest_of(text)[0].lstrip()
        if not SH_EXPANDS.search(rest):
            return None
        # Only a command judge_written reads files or addresses for: a program named through a
        # variable or by a path, a shell, an interpreter, a launcher, a package manager or a sender.
        # Every other command with a $ in it (echo, [, a suite's own check) is most of a script, and
        # working its words out would be the larger part of reading it. Asked of the first word
        # alone, before the rest is cut into words.
        # Worked out once for each command's words, as it depends on them alone: a text is judged again
        # wherever it is sourced or its function called (claude-config#5387).
        read = self.placed_memo.get(rest)
        if read is None:
            first = rest[:self.sh_word_end(rest, 0)]
            name = os.path.basename(first.strip("'\""))
            read = self.placed_memo[rest] = bool(first) and first not in ("source", ".") and bool(
                SH_EXPANDS_OR_SLASH.search(first) or judged_by_name(name))
        if not read:
            return None
        toks = self.sh_tokens(rest)
        if not toks or toks[0][0] != "word":
            return None
        wd, script = self.sh_cwd(d), self.shell["script"]
        out, changed = [], False
        for kind, raw in toks:
            if kind == "op" and not SH_REDIRECT.fullmatch(raw):
                break  # one command's words end at an operator that is not a redirection
            if kind == "word" and SH_EXPANDS.search(raw):
                v, splits = self.sh_word(raw, wd, self.sh_source_var, script, False)
                if v is not None and not splits and (wd != SH_UNKNOWN_DIR or os.path.isabs(os.path.expanduser(v))):
                    raw, changed = shlex.quote(v), True
            out.append(raw)
        return " ".join(out) if changed else None

    def judge_written(self, d, text, wrapper, why, depth, whole, fed_by=None):
        """judge() for the command as text gives it. fed_by is the command as the script wrote it
        where text is that command with its words written out (sh_placed): what feeds the command
        its input (fed) is found in the script by the words the script wrote."""
        sw = self.sw
        fed_by = fed_by or text
        rest, _ = self.rest_of(text)
        words = self.words_of(rest)
        if not words:
            return None
        name = os.path.basename(words[0])
        launcher, past = None, 0
        if name in LAUNCHERS or (name == "uv" and len(words) > 1 and words[1] == "run"):
            k = 2 if name == "uv" else 1
            launcher = name if name in LAUNCHERS else None
            while k < len(words) and words[k].startswith("-"):
                k += 1
            words, past = words[k:], k
            if not words:
                return None
            if launcher:
                words = [self.unversioned(words[0])] + words[1:]
            name = os.path.basename(words[0])
        # A process substitution handed to the program as the file it runs (claude-config#3213).
        reason = self.handed_procs(name, text, past, d, depth)
        if reason:
            return reason
        if name in PACKAGERS:
            # And the script in each workspace a selector chooses (package_selected, #3251).
            return self.package(name, words, d, depth) or self.package_selected(name, words, d, depth)
        if name == "bun" and words[1:2] == ["build"]:
            # A build runs nothing it is handed: what it builds is read where this call runs it
            # (note_build in lib/program-runs.py). Its entries were read as a script bun runs, which
            # refused building code that names an endpoint (Dan chose to stop that, 2026-11-12, #2844).
            return None
        if name in _program_runs.PYTESTS:
            # pytest run by its own name: the test files it collects (claude-config#2844).
            return self.py_runner(words[0], name, "pytest", words[1:], d, depth, os.path.abspath(d or os.getcwd()),
                                  module=False)
        hit = MARKER.search(text)
        if name in SENDERS:
            if hit:
                return f"{name} sends a request to {hit.group(0)}"
            if "$" in rest:
                hit = MARKER.search(whole)
                if hit:
                    return f"{name} sends a request whose address comes from a variable, and the command names {hit.group(0)}"
            # A config file curl is handed is the request it describes (claude-config#2887).
            return self.curl_config(name, words, d, text, whole) if name in ("curl", "curlie") else None
        if name == "eval" and why == sw.WHY_VARIABLE:
            # Text handed through a variable or a substitution, read where the gate can read it
            # (handed_text_reason in lib/sh-walk-shapes.py, claude-config#3020).
            reason = self.handed_text_reason("eval", self.raw_words(text)[1:], d, depth)
            if reason:
                return reason
        if name in SHELLS:
            if wrapper.endswith(" -c") and not why:
                return None  # its string's commands are the records after this one
            operand, inline, stdin = self.operands(words)
            if wrapper.endswith(" -c") and why == sw.WHY_VARIABLE:
                code = self.operands(self.raw_words(text) or words)[1]  # the code word as written (#3020)
                reason = self.handed_text_reason(f"{name} -c", [code[1]], d, depth) if code else None
                if reason:
                    return reason
            if inline or (wrapper.endswith(" -c") and why):
                return f"{name} -c runs a string naming {hit.group(0)}" if hit else None
            # The one reason the walker gives for a shell run on a file is that it runs the file
            # (WHY_FILE); any other (a variable, an unclosed quote, input read) is judged as before.
            if (not why or why.startswith(sw.WHY_FILE.split("%s")[0])) and "<(" not in text and ">(" not in text \
                    and self.parses_only(name, words):
                return None  # it parses the file and runs none of it (#3155); the rest of the line is judged apart
            # The shell by name, which decides how a file with a NUL in its first line is read (#2977).
            reason = self.every_file(words, d, depth, name)
            if reason:
                return reason
            if operand and operand != "-":
                # Read above with every other word naming a file; one whose path cannot be worked
                # out is unread, and refused with the switch on (claude-config#2683).
                return self.split_here(name, operand, d, text, whole, depth, name, None) or \
                    self.unworked_path(text, "operand", d, "runs")
            fed, is_body = self.fed(fed_by, whole)
            if is_body and not re.search(r"<<-?\s*['\"]", fed_by):
                # The outer shell takes the backslash off before \, $, ` and a line break in an
                # unquoted body, so `\$(curl ...)` there runs: read as the shell is handed it, as the
                # reader reads it (claude-config#4497).
                fed = sw.HEREDOC_LOOSE_ESCAPE.sub(lambda m: "" if m.group(1) == "\n" else m.group(1), fed)
            if is_body and depth < MAX_DEPTH:
                try:
                    self.next_program = name
                    inner = self.line(fed, d, depth + 1, fed)
                    return f"{name} runs commands from its input, one of which posts: {inner}" if inner else None
                except self.sw.Unreadable:  # as in script_body: any other error is a fault (#2573)
                    pass
            hit = MARKER.search(fed)
            if hit:
                return f"{name} reads commands from its input, which names {hit.group(0)}"
            return self.input_code(name, d, text, whole, depth, True, None)
        if INTERPRETER.match(name):
            if hit:
                return f"{name} runs code naming {hit.group(0)}"
            operand, inline, stdin = self.operands(words)
            lang = "js" if JS_RUNTIME.match(name) else "py" if PY_RUNTIME.match(name) else "php" if name == "php" else None
            here = os.path.abspath(d or os.getcwd())

            # What a program that goes on to run its input once what it was given ends (python3 -i,
            # node -i, perl -d) is fed, read as its script: nothing where nothing feeds it.
            def run_on():
                return None if self.nothing_fed(text, whole, fed_by) else \
                    self.input_script(name, d, text, whole, depth, lang, here, fed_by)

            if name == "perl":
                # A name perl's <> runs as a command, written out or from a glob (#2912).
                reason = self.perl_pipe_names(words, {inline[1]} if inline else set(), d, depth, text)
                if reason:
                    return reason
            if lang == "py":
                # What sys.argv and os.environ hold, for a sys.path change built from them (#2449).
                self.py_cmd["argv"], self.py_cmd["env"] = self.py_args(text, name, d)
                # And the command as python3 itself reads its options, where the table above places
                # what runs otherwise (py_own_reading in lib/py-file-runs.py, claude-config#3539):
                # judged first, and then as the table reads it below, so this can only refuse more.
                # Given -i it goes on to run its input, read as its script is (claude-config#3600).
                reason = self.py_own_reading(
                    name, words, text, here,
                    lambda again: self.judge_written(d, again, wrapper, why, depth, whole, fed_by), run_on)
                if reason:
                    return reason
            if inline:
                before, code, after = inline
                label = f"the code given to {name}"
                # A file named before the code is one the program loads first (node -r ./x.js,
                # ruby -r), so it is read as code (claude-config#2439).
                for w in before:
                    w = self.glued_value(w) or w  # --require=./x.js as -r ./x.js (#2887)
                    if not (w.startswith("-") or w.startswith("+")):
                        reason = self.script(w, d, depth, False, lang)
                        if reason:
                            return reason
                # The code imports from the directory it runs in (claude-config#2318).
                reason = self.imports(label, None, here, code, lang) if lang else None
                if lang == "py" and not reason:
                    # And a file, a module or a command the code names in its own text
                    # (lib/py-file-runs.py, claude-config#3397).
                    reason = self.py_inline_runs(label, code, here, d, depth, text, words)
                # php runs the code of each of -r, -B, -R and -E it is given (#2978).
                for more in self.php_codes(words) if lang == "php" and not reason else ():
                    reason = self.imports(label, None, here, more, lang)
                    if reason:
                        break
                # node given -i and perl given -d go on to run their input once the code ends
                # (input_after_code in lib/code-loaders.py, claude-config#3600).
                reason = reason or self.input_after_code(name, [w for w in words[1:] if w is not code], run_on)
                if reason:
                    return reason
                # The files after it are the code's arguments, never a script the program runs: each is
                # read as a script only where the code can run what it is handed, and its own text
                # judged as a data file's (#2439, claude-config#2691). perl -e code is read for what it
                # can do (perl_acts) rather than taken to act.
                given = (label, code, here)
                # node runs the LAST -e or -p it is given (measured 2026-11-13), and only the first is
                # read here, so where another code option follows, the files keep the reading they had
                # (any code shaped file read as code). perl_acts reads every -e; Python, and a shell
                # given -c, take a second -c as an argument (bash and zsh measured 2026-11-13). A code
                # option glued to its code (`--eval=...`) counts too: node runs it in place of the -e
                # before it (measured 2026-11-13, #2886 review).
                fam = self.family(name)
                code_words, letters, _ = OPTIONS.get(fam, (set(), "", VALUED))
                held = fam in ("py", "perl", "shell") or not any(
                    w.split("=", 1)[0] in code_words or (letters and re.fullmatch(rf"-[A-Za-z]{{1,4}}[{letters}]", w))
                    for w in after)
                if fam == "perl":
                    # The option holding the code; a word that is not one (a redirection moved the
                    # count) is kept as an unknown switch, so the code is taken to act.
                    opt = words[1 + len(before)] if len(words) > 1 + len(before) else ""
                    perl_words = before + [opt if PERL_CODE.fullmatch(opt) else "-?", code] + after
                    given += (lambda runs_only=False: perl_acts(perl_words),)
                return self.every_file([words[0]] + after, d, depth, False, lang, inline=given, held_code=held)
            module = self.py_module(words) if lang == "py" else None
            if module:
                return self.py_module_run(words[0], name, module, d, depth, here)
            fed, is_body = self.fed(fed_by, whole) if operand == "-" else (None, False)
            # A module python3 runs with -m is judged above. The word -m anywhere else is an argument
            # of the script or the code, or another option's value, and the files are read all the
            # same: read for no command holding the word, `python3 posts.py -m x` and `node post.js
            # -m x` ran a script nothing had read (claude-config#3539).
            if is_body:
                # Code fed in a heredoc (python3 - a.md b.md <<'EOF'): the files after - are its
                # arguments, judged as those of code given by -c are, against what that code can do
                # with them (claude-config#2786); the files before it are read as code, as before.
                at = words.index("-")
                reason = (self.every_file(words[:at], d, depth, False, lang)
                          or self.every_file([words[0]] + words[at + 1:], d, depth, False, lang,
                                             inline=(f"the code {name} reads from its input", fed, here),
                                             held_code=True))
                if reason:
                    return reason
            else:
                # An installed package's own command, run by its file, is the package: judged as
                # the package a launcher runs is, the files it is handed read and its own not
                # (own_command in lib/program-runs.py, claude-config#4558). The words before the
                # file are the runtime's, read as before.
                own = self.own_command(words, d) if lang == "js" else None
                if own:
                    before, handed, actor = own
                    reason = self.every_file(before, d, depth, False, lang) or \
                        self.every_file(handed, d, depth, False, actor=actor)
                else:
                    reason = self.every_file(words, d, depth, False, lang)
                if reason:
                    return reason
            if operand and operand != "-":
                # Read above, or unread where its path cannot be worked out (claude-config#2683).
                return self.split_here(name, operand, d, text, whole, depth, False, lang) or \
                    self.unworked_path(text, "operand", d, "runs")
            if stdin:
                return self.input_script(name, d, text, whole, depth, lang, here, fed_by)
            return None
        # A launcher handed `.` runs the package in the folder it is in, never the shell's builtin (#3083).
        if name in ("source", ".") and not (launcher and name == "."):
            if len(words) < 2:
                return None
            # After --, the next word is the file whatever it starts with: judged spelled without
            # the -- first (source_past_dashes in lib/program-runs.py, claude-config#3600), and
            # then as written below, as before, so this can only refuse more.
            reason = self.source_past_dashes(words, text, lambda again: self.judge_written(
                d, again, wrapper, why, depth, whole, fed_by))
            if reason:
                return reason
            # A file given by a pattern the shell fills in is each file the pattern matches
            # (sourced_pattern in lib/program-runs.py, claude-config#3600), read before the word as
            # written below, so this can only refuse more.
            reason = self.sourced_pattern(words, d, lambda found: self.script(found, d, depth, True, sourced=True))
            if reason:
                return reason
            # A path built from a variable or a substitution is worked out with the resolver (#2449)
            # and the file it names read (claude-config#2465): `. "$ROOT/lib/x.sh"` was never read, so a
            # sourced helper that posts passed. A literal path is read as it always was, ~ included. One
            # that still cannot be worked out is refused unread (claude-config#2538, on since
            # 2026-11-13, once the scripts it newly refused were read or rewritten).
            # Inside a for loop over words written out, each value's file is read (#2912).
            # Where that refuses it, the script's own $0 and $1... are taken up and it is read once
            # more (lib/script-params.py, claude-config#3395); unread is the refusal that is left.
            choices, unread = self.source_word_choices(text, d)
            # A loop over no words sources nothing: no choices, and nothing read (#2912).
            if choices and choices[0][1]:
                raw = self.sh_source_target(text)
                # A literal path whose directory is not certain is read where the command runs, as on main.
                # One built from what cannot be worked out is unread, and refused whatever the switch says
                # (claude-config#2683, on for a sourced file since #2538).
                if raw and not re.search(r"[$`]", raw):
                    return self.script(words[1], d, depth, True, sourced=True)
                return unread
            for v, _ in choices:
                reason = self.script(v, d, depth, True, sourced=True) if v is not None else None
                if reason:
                    return reason
            return None
        # In a package script, the program the words after the script's name land on, where the
        # script names it bare, is handed them as a launcher's package is (script_handed, #3143).
        # And any bare program of a package script is handed the words the script itself writes
        # after it (script_own in lib/program-runs.py, #3251).
        lands = None if launcher else (self.script_handed(words) or self.script_own(words))
        if launcher or lands:
            reason = self.package_run(lands[1], d, depth, lands[0]) if lands else \
                self.package_run(words, d, depth, launcher)
            if reason is not False:
                return reason
        if "/" in words[0]:
            if hit:
                return f"{words[0]} is run with {hit.group(0)} in its arguments"
            # Its arguments are read as they are for the interpreter its #! names, so `./post.mjs
            # msg.json` is judged as `node post.mjs msg.json` is (claude-config#2400): the script
            # first, then each file it is handed, the data files by what the script does with them.
            # A program with no #! (compiled, like a copy of cat or jq) is not a script the gate reads,
            # so the files it is handed stay unread, as for one run by bare name (lessons review at
            # b3c887d): reading them would refuse it over any file naming an endpoint.
            path = self.resolve(words[0], d)
            try:
                first = self.content(path, 512).split(b"\n", 1)[0].decode("utf-8", "replace")
            except OSError:
                first = ""
            shell = path.endswith(SHELL_EXT) or bool(SHELL_BANG.match(first))
            if not (shell or first.startswith("#!")):
                # Nothing there, or no script: a path it cannot work out is refused with the switch on.
                return self.script(words[0], d, depth, False) or self.unworked_path(text, 0, d, "runs")
            lang = "js" if JS_BANG.match(first) else "py" if PY_BANG.match(first) else self.php_lang(first)
            # The link a package manager puts in node_modules/.bin, run by its own path, is the
            # package's command, and is judged as node run on the package's own file is (own_link,
            # claude-config#4558). The path is the one whose first line was just read, so it is no
            # less certain than the script it was read as.
            own = self.own_link(words, d) if lang == "js" else None
            if own:
                return self.every_file(own[0], d, depth, False, actor=own[1]) or self.unworked_path(text, 0, d, "runs")
            # Run by its path, a Python script is started by the python its #! names, so what it runs
            # is judged as that python typed in the command is: its imports are placed in that
            # python's environment too (placed(), claude-config#3144: a tool Homebrew installs in a
            # virtual environment of its own was refused, the same package run with -m passed). Only
            # an absolute path to a Python runtime counts; env, a relative path or another program
            # leaves the command as it was. record() sets py_cmd afresh for each command, so a script
            # this one's commands run is placed by its own #!.
            bang = re.match(r"#!\s*(/\S+)", first) if lang == "py" else None
            saved = self.py_cmd
            if bang and PY_RUNTIME.match(os.path.basename(bang.group(1))):
                self.py_cmd = dict(saved, interp=bang.group(1))
            try:
                return self.every_file([words[0]] + words, d, depth, shell, lang) or self.unworked_path(text, 0, d, "runs")
            finally:
                self.py_cmd = saved
        # A program named by a variable alone (`$cmd`, `"$gh" pr view`) is left as it was: it is how a
        # function runs the command it is handed and a suite its stand in, and refusing it too newly
        # refused 261 more of this repository's 546 scripts on 2026-11-12 (claude-config#2683).
        return None

    def py_module(self, words):
        """(the module, the words after it) where a Python command runs a module with -m, or None
        (claude-config#2827). Its options are read as Python reads them, as py_args does: a word
        that is not an option, `-`, `--` or code given by -c ends them with no module, -W and -X take
        a value, glued or the next word, and -m takes the rest of its cluster (`-mjson.tool`) or the
        next word. A redirection is the shell's, never Python's (operands)."""
        k = 1
        while k < len(words):
            w = words[k]
            m = self.sw.REDIRECT_WORD.match(w)
            if m:
                k += 1 if m.group(1) else 2
                continue
            if w in ("-", "--") or not w.startswith("-"):
                return None
            if w.startswith("--"):
                k += 2 if w == "--check-hash-based-pycs" else 1
                continue
            letters, step = w[1:], 1
            for i, ch in enumerate(letters):
                if ch == "m":
                    if letters[i + 1:]:
                        return letters[i + 1:], words[k + 1:]
                    return (words[k + 1], words[k + 2:]) if k + 1 < len(words) else None
                if ch == "c":
                    return None
                if ch in "WX":
                    step = 1 if letters[i + 1:] else 2
                    break
            k += step
        return None

    def py_module_run(self, program, name, module, d, depth, here):
        """The reason a module a Python command runs with -m posts, or None (claude-config#2827).

        Before #2827 neither the module nor any file after it was read, so a local module that posts,
        or one that runs a file it is handed, passed. Python finds the module from the directory the
        command runs in (here), then its PYTHONPATH, the standard library and installed packages, as
        an import from code run there does, and runs it as the program (a package's __main__.py,
        after each package's __init__.py). So it is judged as code given by -c that imports it is:
        each local file it runs, and every local module those import, read for an endpoint (imports),
        and the files after it judged as that module's arguments (every_file, held): the module is
        certainly the program, as a script word held_slot places is, so a data file is read where the
        module can act on it and a code file where it can run what it is handed (handed_code).

        A module in the standard library or installed, or one found nowhere, is read by what it runs
        where it is a runner the gate knows (runpy, pdb, cProfile, profile, trace, unittest, pytest:
        py_runner in lib/program-runs.py, claude-config#2844). Any other is not read, and nor are the
        files after it, as for a program run by bare name from the PATH: whether py_compile or black
        runs what it is handed is not something the gate knows, and counting them all as running it
        refuses `python3 -m py_compile` on any file naming an endpoint, this gate's own source among
        them. A module named by a variable or a
        substitution is not read, as a script path that cannot be worked out is not."""
        mod, after = module
        if not re.fullmatch(r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*", mod):
            return None
        found = self.resolve_py(0, mod, ("__main__",), here, here)
        if found is False and self.path_unread():
            return self.unfollow(f"{name} -m {mod} runs a module Python looks for on {PY_PATH_DOUBT}, so the "
                                 "gate cannot tell which file that runs")
        if not found:
            # A runner from the standard library or installed is read by what it runs (#2844).
            return self.py_runner(program, name, mod, after, d, depth, here)
        label = f"{name} -m {mod}"
        main = os.path.basename(found[-1]) == "__main__.py"
        code = f"import {mod}.__main__" if main else f"import {mod}"
        reason = self.imports(label, None, here, code, "py")
        if reason:
            return reason
        return self.every_file([program] + after, d, depth, False, "py", inline=(label, code, here), held_code=True)

    def unworked_path(self, text, slot, d, verb):
        """For a sourced file always (#2538), and for a file run with the switch on (unworked_paths_refused,
        claude-config#2683), the reason for a file run or
        sourced (verb) by a path the gate cannot work out: the word in slot of the command as written
        ("operand", the program's script by its option table; or a position), where it is built from a
        variable or a substitution whose value is not certain. That file is never read, so one that
        posts could hide behind it. None for a file run with the switch off, for a word with no variable or
        substitution in it (read as written, as before), and for one whose value is worked out. Says
        which path, in which script and on which line, and what the gate could not follow, so whoever
        wrote the script can tell which line to make plain (the wording #2538's measurement used for a
        sourced path)."""
        # A file sourced by such a path is refused whatever the switch says (Dan, 2026-11-13: "Do all
        # of it, switch on", claude-config#2538): it runs in this shell, where nothing else reads it.
        # A file run by one stays behind the switch.
        if not unworked_paths_refused() and verb != "sources":
            return None
        words = self.raw_words(text)
        if slot == "operand":
            raw = self.operands(words)[0] if words else None
        else:
            raw = words[slot] if slot < len(words) else None
        if not raw or raw == "-" or not re.search(r"[$`]", raw):
            return None
        ctx = self.shell
        v, splits = self.sh_word(raw, self.sh_cwd(d), self.sh_source_var, ctx["script"], False)
        # A value worked out is a path only once its directory is too: a relative one where that is not
        # certain is as unread as an unknown one (#2538: `go() { local p="lib/x.sh"; . "$p"; }` passed).
        if v is not None and not splits and (os.path.isabs(os.path.expanduser(v)) or
                                             self.sh_cwd(d) != SH_UNKNOWN_DIR):
            return None
        at = ctx["at"]
        where = f"the script {ctx['script']}" if ctx["script"] else "this command"
        if at is not None and ctx["script"]:
            where += f", {self.line_place(ctx, at)},"
        names = [a or b for a, b in SH_PARAM.findall(raw)]
        unknown = sorted({n for n in (re.split(r"[^A-Za-z0-9_]", n)[0] for n in names)
                          if n and n != "BASH_SOURCE" and self.sh_source_var(n) is None})
        if re.search(r"\$\(|`", raw):
            why = "it is built from a command's output"
        elif unknown:
            why = ", ".join("$" + n for n in unknown) + (" is" if len(unknown) == 1 else " are") + " not certain there"
        elif self.sh_cwd(d) == SH_UNKNOWN_DIR:
            why = "the directory it runs in is not certain"
        else:
            why = None
        known = self.sh_ctx_known() if at is not None else None
        if why and known and at >= known["top"] and known["top"] < len(ctx["text"]):
            line = ctx["text"][ctx["text"].rfind("\n", 0, known["top"]) + 1:].split("\n", 1)[0].strip()[:120]
            why += f", since the gate stops following the script's variables at {self.line_place(ctx, known['top'])}: {line}"
        why = f" ({why})" if why else ""
        # Through unfollow, so main() says the check could not be made rather than claiming a post (L11).
        return self.unfollow(f"{where} {verb} {raw}, a path the gate cannot work out{why}, so the file it "
                             "names cannot be read. Write the path so it can be worked out: a literal path, "
                             "or one built from variables the script sets plainly before it")

    def raw_words(self, text):
        """One command's words as written, quotes and expansions kept, lined up with the words judge()
        reads: past any reserved word, and past a launcher and its options as judge() steps past them
        (claude-config#2683). A redirection is kept as a word of its own, as operands() expects."""
        rest = self.sw.join_continuations(self.sw.command_rest(text)[0])
        toks = self.sh_tokens(rest)
        if len(toks) > 1 and toks[1] == ("op", "(") and SH_ASSIGN_LIKE.fullmatch(toks[0][1]):
            return []  # an array assignment, `a=(x y)` or `a+=("$x")`: it runs nothing
        words = [t for kind, t in toks if kind == "word" or SH_REDIRECT.fullmatch(t)]
        # Past reserved words and assignments, quoted or not: the shared reader takes only a bare `A=x`
        # for one, so `A+=x`, `a[i]=x` and env's `"PATH=$X/bin"` would read as the program.
        while words and (words[0] in self.sw.RESERVED or SH_ASSIGN_LIKE.match(words[0].lstrip("\"'"))):
            words = words[1:]
        name = os.path.basename(words[0]) if words else ""
        if name in LAUNCHERS or (name == "uv" and len(words) > 1 and words[1] == "run"):
            k = 2 if name == "uv" else 1
            while k < len(words) and words[k].startswith("-"):
                k += 1
            words = words[k:]
        return words

    def every_file(self, words, d, depth, shell_hint, lang=None, inline=None, held_code=False, actor=None,
                   expanded=False):
        """The reason any word after the program that names a file posts, or None.

        Which word is the script depends on each program's own option table (python3 -I takes no
        value, ruby -I does), and a table that is wrong for one program hides the script behind an
        option. So every word naming a file is read, which can only refuse more (lessons review,
        2026-11-05, round 3).

        Except a file a script is handed as DATA (claude-config#2362): one after the first word naming
        a file (always read as code), shaped like data (data_shaped), is an argument a script reads,
        not code the program runs, so text in it naming an endpoint is not a send. Which of the files
        read as code is the script is the same option table question, so a data file is judged
        against EVERY one of them, wherever each stands (in `node --require ./a.js post.mjs msg.json`
        the script is post.mjs, not the first file; lessons review, 2026-11-07), and is still read when
        any of them can act on it as more than data (acts): sending a request, whose address the file
        can hold, or running code, which the file can be.

        And a file of any shape after the script word, where that word certainly names a file on disk
        (held_slot, claude-config#2797): it is the script's argument, read as a script, imports
        followed, only where a file read as code can run what it is handed (handed_code), and its own
        text judged as a data file's is. Where the script word is not certain, every file not shaped
        like data is read as code, as above.

        actor, (its label, what it can do), is a program the gate does not read that counts as able to
        act: a package a launcher runs (package_run, #2865). Every file it is handed is read as a data
        file, by its own text: what the package does with a file is not something the gate can tell,
        and before #2865 none of them was read at all.

        inline, (its label, its text, the directory it runs in[, how it is read for what it can do]),
        is code the program was given by an option (python3 -c), whose arguments the words are
        (claude-config#2439). It is judged as the first file read as code is, so a data file it is
        handed is read when it can act on it. The fourth member, where given, replaces acts_inline
        (perl_acts for perl -e, claude-config#2691). held_code says that code is certainly the program
        (a module python3 -m runs, claude-config#2827; code given by -c or -e, or read from a heredoc,
        claude-config#2691), so a code shaped file after it is handed to it, as after a held script
        word, and read as code only where the code can run what it is handed."""
        # A file pattern among the words is the files it matches (patterned in lib/program-runs.py,
        # #3251): the words are read as written, as before, and then again with each pattern
        # replaced by its matches, so the second reading can only refuse more.
        if not expanded:
            more, unread = self.patterned(words, d, bool(actor), bool(inline or actor))
            if unread:
                return unread
            if more != words:
                rest = (d, depth, shell_hint, lang, inline, held_code, actor, True)
                reason = self.every_file(words, *rest) or self.every_file(more, *rest)
                # And once more for each later match of a pattern after <, as the one file fed on
                # the input (fed_patterned in lib/program-runs.py, claude-config#3600).
                for fed in () if reason else self.fed_patterned(words, d, bool(actor), bool(inline or actor)):
                    reason = self.every_file(fed, *rest)
                    if reason:
                        break
                return reason
        # A word that starts with a dash and names a file, where the program reads no option of its
        # own, is that file (dash_named in lib/program-runs.py, claude-config#3600): the words are
        # read with ./ in front of each, and then as written below, so this can only refuse more.
        dashed = self.dash_named(words, d, bool(inline or actor))
        if dashed is not words:
            reason = self.every_file(dashed, d, depth, shell_hint, lang, inline, held_code, actor, expanded)
            if reason:
                prog = os.path.basename(words[0])
                where = (f"since every word {prog} is given here is an argument it is handed, whatever the word "
                         "starts with" if inline or actor else
                         f"which is what {prog} runs or is handed after --, a lone - or its script")
                return (f"{reason} (read with each word that starts with a dash and names a file as that file, "
                        f"{where}: claude-config#3600)")
        if lang == "py":
            # A folder Python is handed is the __main__.py in it, and an archive it runs is one the
            # gate does not open (py_run_words in lib/py-file-runs.py, claude-config#3441): the
            # words are read with each such folder replaced by that file, and then as written
            # below, as before, so this reading can only refuse more.
            swapped, unread = self.py_run_words(words, d, not (inline or actor))
            if unread:
                return unread
            if swapped != words:
                reason = self.every_file(swapped, d, depth, shell_hint, lang, inline, held_code, actor, expanded)
                if reason:
                    return reason
        code, data = [], []
        names_before = len(self.held_names())
        on_disk = {}  # each script read from a file, by its label: what it writes is not otherwise noted
        if inline:
            # A fourth member, where given, is how that code is read for what it can do (perl_acts).
            label, text, here = inline[:3]
            code.append((label, inline[3] if len(inline) > 3 else
                         lambda runs_only=False: self.acts_inline(text, here, lang, runs_only=runs_only)))
        if actor:
            code.append((actor[0], lambda runs_only=False: actor[1]))
        # The word the program runs as its script (operands), and whether it is certain to name no
        # file (empty_slot, claude-config#2786): a program whose script is not there runs nothing,
        # so a data file after that word is an argument, judged as data even with no script to act.
        slot = None if inline or actor else self.operands(words)[0]
        empty = self.empty_slot(words, d) if slot else None
        # And where the script word certainly names a file on disk (held_slot, claude-config#2797),
        # a code shaped file after it is the script's argument too: read as a script only where
        # something the program runs can run what it is handed (handed_code), and its own text
        # judged as any data file's is.
        held = self.held_slot(words, d) if slot and not empty else None
        past = False
        # held_code says the inline code is certainly the program, so every file after it is handed to
        # it, as after a held script word (a module python3 -m runs, claude-config#2827).
        after_held = bool(inline and held_code)
        prog = os.path.basename(words[0])
        # Except the value of an option after the code: node, ruby and perl go on reading their own
        # options past -e, so `node -e '...' -r ./x.js` loads x.js (measured with node, 2026-11-13,
        # claude-config#2691). Which options load a file is not known in full, so the value of any
        # option there, separate or glued with =, is read as code unless the option is one known to
        # load nothing (LOADS_NOTHING, #2886 review). Python stops at -c and -m, and a shell at -c's
        # code, and every word after the code is its argument; any family not measured is taken to
        # read options there.
        fam = self.family(prog)
        options_read = bool(inline) and fam not in ("py", "shell")
        safe = LOADS_NOTHING.get(fam)
        last = None
        # The word after a separate output redirection (`> out.txt`, `2>> log`, `&> out`, `>| out`)
        # is opened for writing by the shell before the program starts and is never handed to it, so
        # it is not read (claude-config#2771): reading it refused rerunning a suite whose earlier output
        # named an endpoint. A file fed with < or <> is the program's input and is still read, as is
        # every argument, and a file written here and run by a later command is judged there.
        written = False
        for w in words[1:]:
            # The option this word may be the value of: the word before it, where that is an option
            # whose value is not glued on (`--input-type=module ./x.js` hands x.js to the code).
            option = last if last and last[:1] in "-+" and not self.glued_option(last, any_option=True) else None
            last = w
            if written:
                written = False
                continue
            if empty and w == empty:
                past = True
                continue
            if self.sw.REDIRECT_WORD.match(w):
                written = bool(OUTPUT_REDIRECT.match(w))
                continue
            if w.startswith("-") or w.startswith("+"):
                # `--require=./x.js` is read as `--require ./x.js` (#2887), its option name included, so
                # a module node loads by it after the code is code, not the code's data (#2886 review).
                # After the code any option glued to a value is split, known or not, whether or not the
                # code is held (a second -e after it).
                glued = self.glued_option(w, any_option=options_read and bool(code))
                if glued is None:
                    continue
                option, w = glued
            path = self.resolve(w, d)
            if not self.is_file(path):
                continue
            # An option's value after the code is read as code whatever it is named: node runs
            # `-r ./x.txt` as CommonJS, so the data shortcut below must not take it (#2886 review).
            loaded = options_read and option is not None and not (safe and safe.fullmatch(option))
            if (code or past) and not loaded and (actor or self.data_shaped(path)):
                # A package counts as able to run what it is handed, so a file it is handed that says it
                # is JavaScript, TypeScript or Python is read as a script, its imports followed, as when
                # a node script runs it: `npx vitest run x.test.ts` and `./node_modules/.bin/vitest run
                # x.test.ts` read x.test.ts the same way (claude-config#2913).
                data.append((w, path, bool(actor) and self.own_language(path) in ("js", "py")))
                continue
            if after_held and code and not loaded:
                data.append((w, path, True))
                continue
            # A file read as code in the place of a script word that names no file is named by that
            # role, not called the script (claude-config#2786).
            label = None
            if not code and slot == "-":
                label = f"{w}, handed to the code {prog} reads from its input,"
            elif not code and slot and slot != w and not self.is_file(self.resolve(slot, d)):
                label = f"{w}, which {prog} may run as its script ({slot} names no file),"
            reason = self.script(w, d, depth, shell_hint, lang, label)
            if reason:
                return reason
            code.append((label or f"the script {w}",
                         lambda runs_only=False, path=path: self.acts(path, d, shell_hint, lang, runs_only)))
            on_disk[label or f"the script {w}"] = path
            after_held = after_held or w == held
        for w, path, handed in data:
            if handed:
                # One another program only may have written is read as it is on disk where a package is
                # handed it, as its own text always was (#2865's replay, #2913).
                reason = self.handed_code(w, d, depth, shell_hint, lang, code, maybe=not actor)
                if reason:
                    return reason
            self.tick(path)
            # A data file another program only MAY have written is read as it is on disk (#2772):
            # read as unreadable, every analysis handing a file it named to a script refused.
            unread = self.unread(path, with_maybe=False)
            if unread:
                what = f"{w}, which {unread}"
            else:
                try:
                    # Read whole, comments and docstrings included: a script handed it as data can
                    # read its text and post to an address it finds there (py_marker is only for
                    # a file run as Python, lessons review at d05bf8b). The webhook's name where a
                    # JavaScript or TypeScript file only declares it is no address to find (#3050).
                    hit = self.named_in(self.content(path).decode("utf-8", "replace"), self.own_language(path))
                except OSError:
                    continue  # unreadable to us is unreadable to the script that would read it
                if not hit:
                    continue
                what = f"{w}, which names {hit.group(0)}"
            for script_label, script_acts in code:
                # A file the gate cannot read (written earlier, by a download or a program) matters only
                # to a script that can send a request or run code: one that only writes files cannot
                # make it post (#2922). What such a script on disk may write, the files it is handed
                # and the ones its text names, is noted as written by it, so a later command running
                # one is refused as it would be after any write the gate cannot read (note_handed).
                # A file naming an endpoint is still read against a script that writes, as before.
                acts = script_acts(runs_only=True) if unread else script_acts()
                if acts:
                    reason = f"{script_label} {acts}, and is handed {what}"
                    # A file that names an endpoint is not a post found (#3410); unread() has
                    # already recorded one the gate could not read.
                    return reason if unread else self.name_only(reason)
                if unread and script_label in on_disk and script_acts():
                    self.note_handed(on_disk[script_label], words, d, script_label)
            # Data every script beside it only reads; none sends or runs what it is handed.
        # A name let through as data while reading these (held_reach) shares a process with every piece
        # of code here, a loader or a test runner included, any of which could send it (#2913).
        return self.held_together(names_before, code, lambda: (
            ([(inline[0], None, inline[2], inline[1], lang)] if inline else []) +
            [(label, path, os.path.dirname(os.path.realpath(path)), self.content(path).decode("utf-8", "replace"),
              self.own_language(path) or lang) for label, path in on_disk.items()]))

    def empty_slot(self, words, d):
        """The word the program certainly runs as its script when that word certainly names no file,
        else None (claude-config#2786). The program then fails to open it and runs nothing, so no
        file after it is run as code. Certain only where nothing else could be the script: the word
        stands in the slot by the family's option table, with no option before it the table does not
        know (only Python's table is complete; for any other family an option it lacks may take the
        word as its value, as bash --rcfile would, and the next file is the script); it is shaped
        like a script (CODE_EXT), not built from a variable or a pattern, and not on disk or written
        earlier in this command; and where it is relative, the directory it runs in is certain."""
        skipped = []
        slot = self.operands(words, skipped)[0]
        if not slot or slot == "-" or re.search(r"[$`*?\[{]", slot) or words.count(slot) != 1:
            return None
        if skipped and self.family(os.path.basename(words[0])) != "py":
            return None
        if os.path.splitext(slot)[1].lower() not in CODE_EXT:
            return None
        if not os.path.isabs(os.path.expanduser(slot)) and self.sh_dir(d) == SH_UNKNOWN_DIR:
            return None
        path = self.resolve(slot, d)
        if os.path.lexists(path) or self.is_file(path):
            return None
        return slot

    def held_slot(self, words, d):
        """The word the program certainly runs as its script when that word names a file on disk,
        else None (claude-config#2797). The program runs that file, and every file after it is an
        argument the file is handed, however it is shaped. Certain only where nothing else could be
        the script, as for empty_slot: the word stands in the slot by the family's option table with
        no option before it the table does not know (only Python's table is complete), it is not
        built from a variable or a pattern, and where it is relative, the directory it runs in is
        certain. A file a valued option names before it (node -r, --import) is read as code still."""
        skipped = []
        slot = self.operands(words, skipped)[0]
        if not slot or slot == "-" or re.search(r"[$`*?\[{]", slot) or words[1:].count(slot) != 1:
            return None  # a word written twice (node -r x.js x.js) leaves which one is the script open
        if skipped and self.family(os.path.basename(words[0])) != "py":
            return None
        if not os.path.isabs(os.path.expanduser(slot)) and self.sh_dir(d) == SH_UNKNOWN_DIR:
            return None
        return slot if self.is_file(self.resolve(slot, d)) else None

    def handed_code(self, w, d, depth, shell_hint, lang, code, maybe=True):
        """The reason a code shaped file handed to a script posts, or None (claude-config#2797). It is
        read as a script, its imports followed (#2318), only where something the program runs can
        run what it is handed (acts with runs_only: importing, requiring or executing it, or a module
        the gate does not know); a script that only reads or writes text cannot make it run. Its own
        text is judged afterwards as any data file's is.

        shell_hint says the program is a shell, which reads its own script as commands whatever the
        file is called. A file the script is handed is not the shell's script: one that says what it
        is, JavaScript, TypeScript or Python by its extension or its #!, is read as that, as it is
        when a node script is handed it (claude-config#2792: a test file handed to pnpm's shell
        launcher for vitest was read as commands, and `return b => // a comment` as a command writing
        a file named //). One that says nothing, or whose #! names a shell, is read as commands still.
        maybe is script()'s: False where a package is handed the file (#2913)."""
        for script_label, script_acts in code:
            runs = script_acts(runs_only=True)
            if not runs:
                continue
            # Handed to vitest or jest, a test file's mocks replace what it imports (lib/js-mocks.py, #2359).
            saved, self.mock_runner = getattr(self, "mock_runner", False), _js_mocks.runner(script_label)
            try:
                why = self.script(w, d, depth, shell_hint and not self.own_language(self.resolve(w, d)), lang, w,
                                  maybe=maybe)
            finally:
                self.mock_runner = saved
            return f"{script_label} {runs}, and is handed {why}" if why else None
        return None

    def note_handed(self, path, words, d, label):
        """Note what a script on disk that writes files may write once it is handed a file the gate
        cannot read (#2922): each file shaped word it is handed, and any file its text names (as code
        a program is given is noted, lib/program-writes.py, never followed), each unreadable from here
        on. Not inside a script on disk, whose own writes are outside what the gate follows."""
        if self.shell.get("on_disk"):
            return
        try:
            text = self.content(path).decode("utf-8", "replace")
        except OSError:
            text = ""
        self.made_code.append((text, label, d, False, (), text))
        for w in words[1:]:
            if not w.startswith("-") and not self.sw.REDIRECT_WORD.match(w):
                self.note_named(w, w, d, label)

    def own_language(self, path):
        """"js" or "py" where a file itself says what it is, by its extension or its #! (language with
        no program to go by), else None: a file with neither, one of another kind, one that cannot be
        read."""
        try:
            first = self.content(path, 512).split(b"\n", 1)[0].decode("utf-8", "replace")
        except OSError:
            first = ""
        return self.language(os.path.realpath(path), first, None)

    def data_shaped(self, path):
        """Whether a file is shaped like data rather than a script: an extension none of the programs
        this gate reads runs (CODE_EXT), and no #! line."""
        ext = os.path.splitext(path)[1].lower()
        if not ext or ext in CODE_EXT:
            return False
        try:
            return not self.content(path, 2).startswith(b"#!")
        except OSError:
            return True

    def acts(self, path, d, shell_hint, lang, runs_only=False):
        """How a script can act on a file it is handed as more than data, as a phrase ("sends a request
        (curl)", "runs the file it is handed (source)"), or None when it only reads what it is handed.

        Each language is judged by what cannot act, so anything not seen to be unable to counts as
        acting (claude-config#2434). A shell script acts when one of its commands sends a request,
        runs, sources or evals a file or command named by the arguments it was handed (or a variable
        set from them), or hands them to a program not seen to be unable to act (shell_acts). A
        JavaScript script acts unless it, and every local module it imports, is seen to be unable to
        (js_acts), and a Python script likewise (py_acts). A script of any other kind, one that
        cannot be read, and one whose imports cannot all be followed are taken to act: only a script
        seen to do none of it has its data files left unread. A script a shell script hands its
        arguments to is judged here the same way; one already being judged further up counts as
        judged there. runs_only asks only whether it can run what it is handed (handed_code): writing
        a file is not counted, in the script or the modules it imports (claude-config#2797)."""
        real = os.path.realpath(path)
        if real in self.acting:
            return None  # a script handing its arguments back to itself is judged where it began
        self.acting.add(real)
        try:
            return self.acts_on(real, d, shell_hint, lang, runs_only)
        finally:
            self.acting.discard(real)

    def acts_on(self, real, d, shell_hint, lang, runs_only=False):
        """acts() for a script at its real path, once the walk is known not to have come back to it."""
        self.tick(real)
        try:
            body = self.content(real).decode("utf-8", "replace")
        except OSError:
            return "could not be read to see what it does with its arguments"
        first = body.split("\n", 1)[0]
        if shell_hint or real.endswith(SHELL_EXT) or SHELL_BANG.match(first):
            return self.shell_acts(body, d)
        kind = self.language(real, first, lang)
        if kind not in ("py", "js"):  # PHP's includes are followed, but not read for what it does (#2978)
            return "is a kind of script the gate does not read for what it does with its arguments"
        return self.acts_body(body, real, os.path.dirname(real), kind, runs_only=runs_only)

    def acts_inline(self, text, here, lang, writes=True, env=None, runs_only=False):
        """acts() for code given inline (python3 -c), run from here (claude-config#2439). Code in a
        language whose imports the gate does not follow (perl -e, ruby -e) is taken to act, as a script
        file of that kind is. writes and env are acts_body's, for code a shell script writes."""
        if lang not in ("py", "js"):
            return "is code in a language the gate does not read for what it does with its arguments"
        return self.acts_body(text, None, here, lang, writes, env, runs_only)

    def acts_body(self, body, real, root, kind, writes=True, env=None, runs_only=False):
        """How a Python or JavaScript script's text (real its file, None for inline code; root where it
        runs from) can act on what it is handed, its local imports included, or None.

        writes is False for code a shell script writes inline (claude-config#2446), where writing a
        file is not counted, as it is not for the shell script itself. env, there, is the Python the
        script put in that command's environment ({NAME: its text}, sh_env_code): code the inline
        code runs with exec(os.environ["NAME"]) is read with it, as one text (py_env_code). runs_only
        leaves writing a file uncounted in the text and in every module it imports (acts)."""
        writes = writes and not runs_only
        ran = frozenset()
        if kind == "py" and env:
            body, ran = self.py_env_code(body, env)
        why = self.py_acts(body, real, root, writes, ran) if kind == "py" else self.js_acts(body, writes)
        if why:
            return why
        for why, _, target, found in self.modules("it", real, root, body, kind):
            if why:
                return f"imports a module the gate cannot follow ({why})"
            inner = (self.py_acts(found, target, root, not runs_only, imported=True) if kind == "py"
                     else self.js_acts(found, not runs_only))
            if inner:
                return f"imports {os.path.basename(target)}, which {inner}"
        return None

    @staticmethod
    def py_env_exec(node, os_names):
        """NAME where node is the call exec(os.environ["NAME"]), os under any name it was imported
        by (os_names), with nothing else handed to exec; else None."""
        if not (isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "exec"
                and len(node.args) == 1 and not node.keywords and isinstance(node.args[0], ast.Subscript)):
            return None
        sub = node.args[0]
        held = sub.value
        if not (isinstance(held, ast.Attribute) and held.attr == "environ" and isinstance(held.value, ast.Name)
                and held.value.id in os_names):
            return None
        key = sub.slice
        return key.value if isinstance(key, ast.Constant) and isinstance(key.value, str) else None

    @staticmethod
    def py_os_names(tree):
        """The names a Python text imports os by (`import os`, `import os as _os`)."""
        return {a.asname or "os" for node in ast.walk(tree) if isinstance(node, ast.Import)
                for a in node.names if a.name == "os"}

    def py_env_code(self, text, env):
        """(text with the code it runs from its environment in front of it, the NAMEs taken).

        Inline Python that runs exec(os.environ["NAME"]) runs, in its own namespace, whatever the
        shell script put in NAME. Where env holds that text (sh_env_code: a literal the script wrote),
        it is put in front, so the two are read as the one program they are: a name either imports
        is held to the same rules in both. It goes round, since the code taken can run more. A NAME
        env does not hold is left, and py_acts counts that exec as running code."""
        ran = set()
        for _ in range(len(env) + 1):
            try:
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore")
                    tree = ast.parse(text)
            except (SyntaxError, ValueError):
                break  # py_acts says it could not be parsed
            os_names = self.py_os_names(tree)
            found = {self.py_env_exec(node, os_names) for node in ast.walk(tree)}
            new = sorted(n for n in found - ran if n is not None and env.get(n) is not None)
            if not new:
                break
            text = "\n".join(env[n] for n in new) + "\n" + text
            ran.update(new)
        return text, frozenset(ran)

    @staticmethod
    def js_acts(text, writes=True):
        """acts() for one JavaScript or TypeScript file's text: how it can act on what it is handed, as
        a phrase, or None when it is seen unable to. It is unable to only when every module it imports
        that is not one of its own files is in JS_INERT (a type only import, which loads nothing, is
        not counted), and it names none of JS_RUNS, JS_DYNAMIC,
        JS_ACTS (the old hand list, so nothing it refused passes) or JS_WRITES. A local module it imports is not judged here: modules() reaches it and acts()
        judges it with this same reading, and one that is not there is refused there. writes is False
        for code a shell script writes inline, where JS_WRITES is not counted (claude-config#2446)."""
        code, quoted = js_scan(text)
        uses_fs = False
        for m in IMPORT_SPEC.finditer(code):
            if quoted[m.start()]:
                # The keyword is inside a string ('--files-from', ', '), which loads nothing; a string
                # run as code is JS_RUNS and JS_DYNAMIC's, below (claude-config#2844, as #2484 for the walk).
                continue
            if m.group(0).startswith("from") and TYPE_ONLY_IMPORT.search(code, 0, m.start()) is not None:
                # `import type { X } from "some-pkg"` is erased before anything runs, so it loads nothing
                # (as the walk reads it, erased_import, #2526, #2890); every other import of a package
                # the gate does not know, `import { type X }` among them, still counts as acting.
                continue
            spec = m.group(2)
            bare = spec.split("?", 1)[0]
            if "${" not in spec and (bare.startswith(("./", "../", "/", "file://")) or bare in (".", "..")):
                continue
            name = spec[5:] if spec.startswith("node:") else spec
            if "${" in spec or name not in JS_INERT:
                return f"imports a module the gate does not know to be unable to send a request, run code or write a file ({spec})"
            uses_fs = uses_fs or name in JS_FS
        # What runs is looked for in the code: a comment, a regex literal or a string naming eval or
        # fetch runs neither (mod-kit's code.ts lists /eval\s*\(/ and { seen: 'eval' } among what it
        # matches, which refused any script importing it, claude-config#2844). A string that is a
        # property's name in brackets is still read (globalThis['eval']), and so is a quoted module
        # name, as JS_ACTS reads one.
        parts, at = [], 0
        for r in re.finditer(rb"\x02+|\x01+", quoted):
            a, b = r.start(), r.end()
            before = code[max(0, a - 40):a].rstrip()
            if quoted[a] == 1 and before.endswith("[") and code[b:b + 40].lstrip().startswith("]") \
                    and re.search(r"[\w$)\]?.]$", before[:-1].rstrip()):
                continue  # obj['name'], obj?.['name']: a property access, not an array literal
            # A string keeps its quotes, so require('x') still reads as a written out name (JS_DYNAMIC).
            blank = " " * (b - a) if quoted[a] == 2 else re.sub(r"[^'\"`]", " ", code[a:b])
            parts += [code[at:a], blank]
            at = b
        acting = "".join(parts) + code[at:]
        hit = (JS_RUNS.search(acting) or JS_DYNAMIC.search(acting) or JS_ACTS.search(acting)
               or JS_ACTS_MODULE.search(code))
        if hit:
            return f"can send a request or run code ({hit.group(0).strip()})"
        # An fs method's name written as an object's key (`{ chmod: ... }`, as a table of programs has
        # it) writes nothing; every other use of it is still read (claude-config#2844).
        keyed = next((m for m in JS_WRITES.finditer(acting) if not re.match(r"\s*:(?!:)", acting[m.end():m.end() + 8])
                      or re.search(r"\?\s*$", acting[max(0, m.start() - 8):m.start()])), None)
        hit = writes and (keyed or JS_WRITES_METHOD.search(acting) or
                          (JS_WRITES_SHORT.search(acting) if uses_fs else None))
        if hit:
            return f"can write a file ({hit.group(0).strip(' (.')})"
        return None

    @staticmethod
    def py_inert_unless(module, text):
        """Whether module is one PY_INERT_UNLESS holds and text never names the one thing that lets it
        run code: sqlite3 cannot send a request or run code unless extension loading is turned on
        (enable_load_extension, load_extension, or SQL's load_extension()), and every spelling of that
        names load_extension. Dan chose this on 2026-11-12 (#2844), after a read only Lightroom
        catalog query handed a file sqlite3 wrote to code importing sqlite3 was refused."""
        return module in PY_INERT_UNLESS and not PY_INERT_UNLESS[module].search(text)

    @staticmethod
    def py_submodule(module, name):
        """Whether name is a submodule of the inert package module (`from json import tool`), asked of
        where Python finds module's files without importing anything (claude-config#3172). Only a
        package named without a dot is asked: finding a dotted one would import its parent. What
        cannot be answered counts as a submodule, so the import counts as acting."""
        if "." in module:
            return False
        try:
            spec = importlib.util.find_spec(module)
            where = spec.submodule_search_locations if spec else None
            return bool(where) and importlib.machinery.PathFinder.find_spec(name, list(where)) is not None
        except (ImportError, ValueError):
            return True

    def py_acts(self, text, cur, root, writes=True, ran=frozenset(), imported=False):
        """acts() for one Python file's text (cur its file, root the script's folder): how it can act
        on what it is handed, as a phrase, or None when it is seen unable to.

        writes is False for code a shell script writes inline (claude-config#2446): writing a file is
        not counted there, so PY_WRITES and open()'s mode are not read, PY_FILES may be imported, and
        os is held to OS_FILES where everywhere else it is held to OS_READS (claude-config#3085): each
        use of the name it is imported by must be os.<one of them>, and any other use (os.system, os
        passed on or given another name, and os.remove where writing counts) counts as acting. ran is
        the NAMEs whose code py_env_code put in front of text, so exec(os.environ[NAME]) for one of
        them is that code running, which is read here; any other exec counts as it always did.

        It is unable to only when every module it imports from outside the script's own files is in
        PY_INERT, and it uses no builtin in PY_RUNS, no attribute in PY_REACH (or any _private or
        dunder one bar PY_DUNDER_OK), no sys.path (by any name sys goes by, claude-config#3151), no
        PY_WRITES method, and no open() or FileType whose mode writes. A module given another name
        is read through that name as through the
        imported one, and a module put where the next use of it cannot be read counts as acting
        (py_follow, claude-config#3102). A local module it imports is not judged here: modules() reaches it and
        acts() judges it with this same reading, imported True, and an import placed nowhere is
        refused there. A chain from a value the gate does not follow (a call's result, a parameter)
        that reads os counts as acting, and so does os imported under another
        name where that name is read from outside (os_exposed, claude-config#3119). Text this
        python3 cannot parse counts as acting."""
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                tree = ast.parse(text)
        except SyntaxError as e:
            # What Python found, so the code is fixed rather than moved to a file (#2869: a backslash
            # inside an f-string's braces, which this Python reads as a line continuation). Only what
            # this Python reports: another version may read the code otherwise.
            where = (e.text or "").strip()[:120]
            return (f"could not be parsed to see what it imports (Python {sys.version_info[0]}.{sys.version_info[1]} "
                    f"reads it as a syntax error, {e.msg}" + (f", at: {where}" if where else "") + ")")
        except ValueError:
            return "could not be parsed to see what it imports"
        cur_dir = os.path.dirname(cur) if cur else root  # inline code has no file, and runs from root
        # Only this file's own sys.path changes: fewer folders in front can only leave an import to be
        # placed in the standard library, where it must then be inert, never the other way.
        inserts = ([], [])
        self.py_inserts(text, cur, inserts)

        nodes = list(ast.walk(tree))
        unknown = "a module the gate does not know to be unable to send a request or run code"
        bound = set()  # each name an import binds, whose attributes are another module's namespace
        restricted = set()  # (a, b) for `import a.b` where only a.b is inert, so a.<other> acts
        os_names = set()  # the names os is imported by, each use of which is held to os_may
        os_may = OS_READS if writes else OS_FILES
        local = set()  # the names bound by an import of the script's own, or of one placed nowhere
        stdlib = set(getattr(sys, "stdlib_module_names", ())) | set(sys.builtin_module_names)
        for node in nodes:
            if isinstance(node, ast.Import):
                for a in node.names:
                    top = a.name.split(".")[0]
                    bound.add(a.asname or top)
                    if self.resolve_py(0, a.name, (), cur_dir, root, inserts) != []:
                        local.add(a.asname or top)
                        continue  # local (followed by modules()) or placed nowhere (refused there)
                    # `import os.path` binds os as `import os` does, so it is held the same way.
                    if a.name == "os" or (a.name == "os.path" and not a.asname):
                        os_names.add(a.asname or "os")
                        continue
                    if not writes and a.name in PY_FILES:
                        continue
                    if self.py_inert_unless(a.name, text):
                        continue
                    if a.name not in PY_INERT:  # a submodule by its own name (claude-config#3172)
                        return f"imports {a.name}, {unknown}"
                    if not a.asname and top not in PY_INERT:
                        restricted.add((top, a.name.split(".")[1]))
            elif isinstance(node, ast.ImportFrom):
                names = tuple(a.name for a in node.names)
                bound.update(a.asname or a.name for a in node.names)
                for n in names:
                    if n in PY_RUNS or n in PY_REACH or n.startswith("_") or n == "*":
                        return f"imports {n} from {node.module or '.'}, which reaches past what the gate reads"
                module = node.module or ""
                if node.level or self.resolve_py(0, module, names, cur_dir, root, inserts) != []:
                    local.update(a.asname or a.name for a in node.names)
                    # A module of the script's own may hold os, as `import os` binds it there, so
                    # what is imported out of it as os is held to os's reads (claude-config#3119).
                    os_names.update(a.asname or a.name for a in node.names if a.name == "os")
                    continue
                if module == "sys" and "path" in names:
                    return "changes where Python finds modules (sys.path)"
                if module == "os" and all(n in os_may for n in names):
                    continue  # os's own calls by name: `from os import stat` is not the stat module
                if not (not writes and module in PY_FILES) and module not in PY_INERT and \
                        not all(f"{module}.{n}" in PY_INERT for n in names) and not self.py_inert_unless(module, text):
                    return f"imports {module}, {unknown}"
                # `from json import tool` is `import json.tool` (claude-config#3172).
                for n in names:
                    if module in PY_INERT and f"{module}.{n}" not in PY_INERT and self.py_submodule(module, n):
                        return f"imports {module}.{n}, {unknown}"
                # `from glob import os` is glob.os written as an import (claude-config#3102). sys
                # holds no module but sys.modules, and `from sys import platform` is a string. A
                # module inline code may import for its files (PY_FILES) is read here like any other.
                for n in names:
                    if module != "sys" and n in stdlib and n not in PY_INERT and f"{module}.{n}" not in PY_INERT:
                        return f"imports {n} from {module}, which reaches the {n} module through {module}"
        # A module's namespace holds the modules it imported (pathlib.os, os.path.os, json.codecs), so
        # an attribute chain from an imported name may not name a standard library module off the list.
        # A name such a module is bound to beyond its import is read the same way, and a module put
        # where the gate does not follow it is refused once everything else has been read
        # (lib/py-aliases.py, claude-config#3102).
        renamed, handed_on, as_sys = py_follow(nodes, local)
        bound |= renamed
        exposed = _py_aliases.os_exposed(nodes, imported)
        if exposed:
            return f"binds os as {exposed}, which another file or a class's reader reaches without the gate holding it to os's reads"
        called = {id(n.func) for n in nodes if isinstance(n, ast.Call)}
        cleared = set()  # id() of each restricted name used as a.<its inert submodule>
        for node in nodes:
            if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name) and \
                    (node.value.id, node.attr) in restricted:
                cleared.add(id(node.value))
        restricted_names = {top for top, _ in restricted}
        # Each use of os as os.<a name>, by the name used, and each exec that runs code already in this text.
        os_used = {id(n.value): n.attr for n in nodes if isinstance(n, ast.Attribute)
                   and isinstance(n.value, ast.Name) and n.value.id in os_names}
        os_ok = {i for i, attr in os_used.items() if attr in os_may}
        ran_here = {id(n.func) for n in nodes if ran and self.py_env_exec(n, os_names) in ran}
        unfollowed = None  # the first chain from a value the gate does not follow that names a module
        for node in nodes:
            if isinstance(node, ast.Name):
                if node.id in PY_RUNS and id(node) not in ran_here:
                    return f"can run code or reach past what the gate reads ({node.id})"
                if node.id in os_names and id(node) not in os_ok:
                    if not writes:
                        return f"uses {node.id} for more than its file, path and environment calls"
                    used = f"{node.id}.{os_used[id(node)]}" if id(node) in os_used else f"{node.id}, handed on or renamed"
                    return f"uses {node.id} for more than reading files, paths and the environment ({used})"
                if node.id in PY_REACH - {"modules"}:
                    # Only typing's names evaluate a string as code; the rest reach a namespace,
                    # a frame or a hook (claude-config#3172).
                    if node.id in PY_EVALS:
                        return f"can evaluate a string as code ({node.id})"
                    return f"reaches past what the gate reads ({node.id})"
                if node.id in restricted_names and id(node) not in cleared:
                    return f"uses {node.id} for more than {', '.join(sorted(f'{t}.{s}' for t, s in restricted))}"
                if writes and node.id == "open" and id(node) not in called:
                    return "can write a file (open, passed on rather than called)"
            elif isinstance(node, ast.Attribute):
                a = node.attr
                # sys.path by the name sys, by any other name sys goes by (`import sys as s`,
                # `q = sys`), and read off anything's attribute called sys: glob.sys, and
                # pathlib.PurePath("x").parser.sys from a value the gate does not follow
                # (claude-config#3151). A field called sys is still a field: only its path is read.
                if a == "path" and (
                        (isinstance(node.value, ast.Name) and (node.value.id == "sys" or node.value.id in as_sys))
                        or (isinstance(node.value, ast.Attribute) and node.value.attr == "sys")):
                    return "changes where Python finds modules (sys.path)"
                if a in PY_REACH or (a.startswith("_") and a not in PY_DUNDER_OK):
                    return f"reaches past what the gate reads ({a})"
                base = node.value
                while isinstance(base, ast.Attribute):
                    base = base.value
                # sys holds no module but sys.modules (refused above), and sys.platform is a string.
                # os.stat is os's own call, not the stat module: one of OS_FILES straight off os.
                if isinstance(base, ast.Name) and base.id in bound and base.id != "sys" and a in stdlib \
                        and a not in PY_INERT and (base.id, a) not in restricted \
                        and not (base.id in os_names and node.value is base and a in os_may):
                    return f"reaches the {a} module through {base.id}"
                # A chain from anything else (a call's result, a parameter, an instance, a
                # subscript) reaches whatever the value holds: pathlib.PurePath("x").parser is
                # os.path, whose os is os (claude-config#3119). Only os is read for here: what such
                # a value can hold is a class's attributes and the modules those hold (parser, then
                # os.path's own os, stat and genericpath, on Python 3.14.4), so os is reached by its
                # name, and a field named like another module (args.email, e.code, self.queue) is a
                # field (Dan's choice on PR #3161, 2026-11-17). Only read, not called: a module
                # cannot be called. Said after a module handed on, which is how such a value most
                # often came to hold one.
                if unfollowed is None and not (isinstance(base, ast.Name) and base.id in bound) and a == "os" \
                        and isinstance(node.ctx, ast.Load) and id(node) not in called:
                    unfollowed = f"reaches the {a} module through {ast.unparse(node.value)[:80]}, which the gate does not follow"
            elif isinstance(node, ast.Call) and writes:
                f = node.func
                name = f.id if isinstance(f, ast.Name) else f.attr if isinstance(f, ast.Attribute) else None
                if isinstance(f, ast.Attribute) and name in PY_WRITES:
                    return f"can write a file ({name})"
                if name == "FileType" or name in PY_OPENERS:
                    if any(k.arg is None for k in node.keywords) or any(isinstance(x, ast.Starred) for x in node.args):
                        return f"can write a file ({name} given its arguments unpacked)"
                    # FileType and a method of a value (Path(p).open(mode)) take the mode first; open() and
                    # PY_OPENERS called by name or off an imported module (io.open, gzip.GzipFile) take the
                    # file first (claude-config#3103).
                    base = f
                    while isinstance(base, ast.Attribute):
                        base = base.value
                    off_module = isinstance(f, ast.Attribute) and isinstance(base, ast.Name) and base.id in bound - local
                    at = 0 if name == "FileType" or (isinstance(f, ast.Attribute) and not off_module) else 1
                    mode = next((k.value for k in node.keywords if k.arg == "mode"),
                                node.args[at] if len(node.args) > at else None)
                    if mode is not None and not (isinstance(mode, ast.Constant) and isinstance(mode.value, str)
                                                 and not set(mode.value) & set("wax+")):
                        return f"can write a file ({name} with a mode that writes, or one the gate cannot read)"
        return (self.py_opener_unread(nodes, called, bound - local, renamed) if writes else None) or handed_on or unfollowed

    @staticmethod
    def py_opener_unread(nodes, called, modules, renamed):
        """How a Python script writes through io or gzip where its mode cannot be read, as a phrase, or
        None (claude-config#3103): one of PY_OPENERS off an imported module or a chain from one
        (io.open, gzip.GzipFile, gzip.io.open) named but not called, so handed on to be called with a mode the gate never sees; one imported
        out of io or gzip under another name, which the mode check cannot find by name; or one of
        PY_FILE_TOOLS (gzip.main), off the module by its own name, a name it is imported as, or a
        name it is bound to (renamed), or imported out of it."""
        tools = {}  # each name a module of PY_FILE_TOOLS goes by, to what it writes with
        openers = set()  # each of PY_OPENERS imported out of io or gzip by its own name
        for node in nodes:
            if isinstance(node, ast.Import):
                for a in node.names:
                    if a.name in PY_FILE_TOOLS:
                        tools[a.asname or a.name] = PY_FILE_TOOLS[a.name]
            elif isinstance(node, ast.ImportFrom) and not node.level and node.module in ("io", "gzip"):
                for a in node.names:
                    if a.name in PY_FILE_TOOLS.get(node.module, ()):
                        return f"can write a file ({node.module}.{a.name}, which writes the files on sys.argv)"
                    if a.name in PY_OPENERS and a.asname and a.asname != a.name:
                        return f"can write a file ({node.module}.{a.name} imported as {a.asname}, whose mode the gate cannot read)"
                    if a.name in PY_OPENERS:
                        openers.add(a.name)
        every_tool = frozenset().union(*PY_FILE_TOOLS.values())
        for node in nodes:
            if isinstance(node, ast.Name) and node.id in openers and id(node) not in called:
                return f"can write a file ({node.id}, passed on rather than called, with a mode the gate cannot read)"
            if not isinstance(node, ast.Attribute):
                continue
            base = node.value  # the chain's first name: gzip.io.open is read off gzip as io.open is off io
            while isinstance(base, ast.Attribute):
                base = base.value
            if not isinstance(base, ast.Name):
                continue
            # The chain's names, written out by hand: ast.unparse imports a module from the disk on its
            # first use, which the judgement cache counts as a read it did not record (#2918).
            parts, cur = [], node.value
            while isinstance(cur, ast.Attribute):
                parts.append(cur.attr)
                cur = cur.value
            owner = ".".join([base.id] + parts[::-1])
            if node.attr in every_tool and (
                    (isinstance(node.value, ast.Name) and node.value.id in tools)
                    or (isinstance(node.value, ast.Name) and node.value.id in renamed)
                    or (isinstance(node.value, ast.Attribute) and node.value.attr in PY_FILE_TOOLS)):
                return f"can write a file ({owner}.{node.attr}, which writes the files on sys.argv)"
            if base.id in modules and node.attr in PY_OPENERS and id(node) not in called:
                return f"can write a file ({owner}.{node.attr}, passed on rather than called, with a mode the gate cannot read)"
        return None

    def shell_acts(self, body, d, zero=False, depth=0, around=None):
        """acts() for a shell script's body: the first of its commands that sends a request, runs what
        the script was handed, or hands it to a program not seen to be unable to act, as a phrase, or
        None.

        Handed means a word after the program's name holds an expansion of the script's arguments or
        of a variable set from them, a redirection's included (`nc host 443 < "$1"`), or the command
        opens a heredoc the shell expands them into. Two more routes are followed (claude-config#2446):
          - code the script writes and hands its arguments, with -c, a heredoc or a here string, is
            judged for what it does with them (sh_code_acts): shell code by this same reading (zero is
            True for a -c string, where $0 is an argument too), Python and JavaScript by acts_inline
            with writing not counted;
          - what a command that passes sends down a pipe goes to the command the pipe feeds, which is
            then judged as fed it (sh_command_acts), on through each program that only filters it.
        Both need each command's place in the script (sh_flow). Where there is none (the reader could
        only cut the script crudely), a script that pipes what it was handed, or that uses it and
        opens a heredoc the shell may expand it into (sh_doc_expands), is refused as a place the gate cannot
        follow (claude-config#2641). What it still does not follow, so a
        pass is not read as more than it measured: what the script writes with a redirection or by
        moving a file (SH_INERT says why), a variable set by read from a pipe or a file, a pipe or a
        heredoc inside a string a wrapper runs (eval, bash -c with no arguments handed), and a file
        the script sources that sets again a variable holding Python it runs (sh_env_code).

        around is given where body is one function's body out of a longer text (lib/unknown-program.py,
        claude-config#3304): (the names of that text's functions, a question that gives how one of
        them acts on what it is handed, whether only words count). A command of body that hands what
        body was handed to one of them is then answered by that function's own body
        (sh_command_acts). Where only words count, a command that is only fed what body was handed,
        through a pipe, is passed over: the question is then what body does with it as the words
        of a command, and a pipe hands the next program text to read."""
        if depth > MAX_DEPTH:
            return "nests code deeper than the gate reads"
        defined = set(re.findall(r"(?:^|[\s;&|(){}])(?:function\s+)?([A-Za-z_][\w:.-]*)\s*\(\s*\)", body))
        defined |= set(re.findall(r"\bfunction\s+([A-Za-z_][\w:.-]*)", body))
        if around:
            defined |= around[0]
        names = {"OPTARG"} if "getopts" in body else set()
        while True:
            given = (POSITIONAL_ZERO if zero else POSITIONAL) + \
                (r"|\$\{?(?:" + "|".join(sorted(names)) + r")\b" if names else "")
            found = {m.group(1) for m in re.finditer(
                r"(?:^|[\s;&|(])(?:(?:local|readonly|export|declare|typeset)\s+(?:-\w+\s+)*)?([A-Za-z_]\w*)="
                r"[^\n;]*?(?:" + given + ")", body)}
            found |= {m.group(1) for m in re.finditer(
                r"\bfor\s+([A-Za-z_]\w*)\s*(?:;|\n|\s+do\b|\s+in\b[^\n;]*?(?:" + given + "))", body)}
            if found <= names:
                break
            names |= found
        handed = re.compile(given)
        try:
            records = self.sw.every_command(body, d, feed="builtin")
        except self.sw.Unreadable:  # as in script_body: any other error is a fault (#2573, #2593)
            return "could not be read as commands to see what it does with its arguments"
        flow = self.sh_flow(body, d, records)
        piped = set()  # the commands a pipe feeds what the script was handed (their index in records)
        for idx, (_, text, _, _, _) in enumerate(records):
            rest, assigns = self.rest_of(text)
            words = self.words_of(rest)
            if words and not words[0].strip():
                # A line continued with a backslash inside $(...) comes back with the newline as its
                # first word and its assignments still in front (issue-spool.sh's append), so it is
                # read again from its first real word.
                rest, more = self.rest_of(self.sw.rejoin([w for w in words if w.strip()]))
                words, assigns = self.words_of(rest), assigns + "\n" + more
            if not words:
                continue
            if re.match(r"[A-Za-z_]\w*(\[[^]]*\])?\+?=", words[0]):
                continue  # an assignment (list+=("$1") too), which runs nothing
            # The heredocs this command opens, and whether the shell expands what was handed into one.
            docs = self.sh_heredocs(flow, idx, body)
            fed = idx in piped
            takes = fed or any(handed.search(w) for w in words[1:])
            expands = any(not quoted and handed.search(code) for quoted, code in docs or ())
            cmd = {"words": words, "docs": docs, "fed": fed, "takes": takes, "expands": expands,
                   "known": flow is not None,
                   "block": bool(flow and idx in flow["part"] and SH_BLOCK.match(
                       body[flow["part"][idx]["start"]:flow["part"][idx]["end"]])),
                   "env": lambda assigns=assigns: self.sh_env_code(assigns, body, names)}
            why = self.sh_command_acts(cmd, handed, defined, d, depth, around)
            if why and not (around and around[2] and fed and not any(handed.search(w) for w in words)):
                # With around's third part, not where the body only pipes it to the command. The
                # command's own name counts with the words after it: `printf '%s' "$2" | $1` runs
                # the first word the body was handed.
                return why
            if not (takes or expands):
                continue
            # It passed, holding what was handed: whatever it pipes on goes to the next command.
            if flow is None:
                if SH_PIPE.search(body):
                    return "could not be read as commands to see where it pipes what it is handed"
                continue
            into = self.sh_piped_into(flow, idx)
            if into is not None:
                piped.add(into)
        if flow is None and handed.search(body) and self.sh_doc_expands(body):
            # No command has a place, so nothing says which heredoc feeds which command, and expands
            # was False for every one of them. The crude cut hands a heredoc's own lines back as
            # commands of the script, so `bash <<EOF` over `echo "$1"` read as a bash handed nothing
            # and an echo, and passed (claude-config#2641). Where the script uses what it was handed
            # and opens a heredoc the shell may expand it into, that is a place the gate cannot
            # follow, whatever the heredoc feeds: a shell, an interpreter, or a pipe on to one.
            return "could not be read as commands to see what a heredoc expands its arguments into"
        return None

    def sh_doc_expands(self, body):
        """Whether a script's text opens a heredoc the shell expands, which is one with no part of
        its marker quoted. Each opener is read by the shared reader (heredoc_openers), wherever a <<
        with a word after it is, a here string apart: in a text whose commands have no places
        nothing says which << sits in a string or in arithmetic, so one read as an opener by mistake
        errs toward refusing, and a marker starting with a digit is not missed."""
        return any(not quoted for _, _, _, quoted, _ in self.sw.heredoc_openers(body, marker_start=False))

    def sh_flow(self, body, d, records):
        """Where each command of a shell script's body is in it, for shell_acts: {"part": {its index
        in records: its part, as the reader's commands() gives it}, "heredocs": [(quoted, the text
        of the command up to the opener, body)]}. None where the reader could only cut the body
        crudely, so nothing says what a command pipes into or which heredoc feeds it. Only the
        script's own commands have a place: one inside a string a wrapper runs (deeper than 0 in
        records) has none."""
        heredocs, parts = [], []
        try:
            self.sw.commands(body, d, heredocs=heredocs, parts=parts)
        except self.sw.Unreadable:
            return None
        top = [i for i, r in enumerate(records) if r[4] == 0]
        if len(top) != len(parts):
            return None
        return {"part": dict(zip(top, parts)), "heredocs": heredocs}

    @staticmethod
    def sh_heredocs(flow, idx, body):
        """[(quoted, text)] for each heredoc the command at idx in records opens, [] for none, and
        None where its place is not known (sh_flow). A command written twice gets both bodies."""
        part = flow["part"].get(idx) if flow else None
        if part is None:
            return None
        out = []
        for start, _ in part["openers"]:
            before = body[part["start"]:start]
            out += [(quoted, text) for quoted, b, text in flow["heredocs"] if b == before]
        return out

    @staticmethod
    def sh_piped_into(flow, idx):
        """The index in records of the command the one at idx pipes into, or None: the command that
        starts soonest after it ends, a subshell's first command for `x | ( ... )`."""
        part = flow["part"].get(idx)
        if part is None or part["how"] != "|":
            return None
        after = [(q["start"], j) for j, q in flow["part"].items() if q["start"] >= part["end"]]
        return min(after)[1] if after else None

    def sh_env_code(self, assigns, body, names):
        """{NAME: text} for each NAME="$VAR" in front of a command where VAR holds Python the script
        wrote: set once in the script, to a single quoted literal (issue-spool.sh's
        ISSUE_SPOOL_SEEN_PY), bound no other way (sh_binds), and not set from what the script was
        handed (names). Inline code that runs exec(os.environ["NAME"]) is then read with that text
        (py_env_code); a NAME not here is code the gate cannot read."""
        out = {}
        for a in assigns.split("\n"):
            m = re.fullmatch(r"([A-Za-z_]\w*)=\$\{?([A-Za-z_]\w*)\}?", a.strip())
            if not m or m.group(2) in names:
                continue
            var = m.group(2)
            literal = re.findall(r"(?m)^[ \t]*" + re.escape(var) + r"='([^']*)'[ \t]*$", body)
            if len(literal) == 1 and not self.sh_binds(var, body, 1):
                out[m.group(1)] = literal[0]
        return out

    def sh_code_acts(self, code, name, d, zero, env, depth):
        """How code a shell script writes for the program name (with -c, a heredoc or a here string)
        acts on the arguments it is handed, as a phrase, or None: shell code by shell_acts, Python
        and JavaScript by acts_inline with writing not counted, any other language as acting."""
        if name in SHELLS:
            return self.shell_acts(code, d, zero, depth + 1)
        kind = "js" if JS_RUNTIME.match(name) else "py" if PY_RUNTIME.match(name) else None
        return self.acts_inline(code, d, kind, False, env())

    def sh_command_acts(self, cmd, handed, defined, d, depth, around=None):
        """How one command of a shell script acts on what the script was handed, as a phrase, or None.

        cmd is the command as shell_acts read it: its words, the heredocs it opens (docs, None where
        its place in the script is not known), whether a pipe feeds it what was handed (fed),
        whether it takes what was handed (takes: fed, or in a word), whether the shell expands what
        was handed into a heredoc it opens (expands: code, to a shell or an interpreter reading its
        input, and only text to any other program, as `done <<EOF` over a list of names is), whether
        the script's commands have places (known), whether it is the head of a loop or block
        (block), and env, which gives the Python its environment holds (sh_env_code)."""
        words, docs, fed = cmd["words"], cmd["docs"], cmd["fed"]
        lead = "pipes what it is handed into" if fed else "hands its arguments to"
        name = os.path.basename(words[0])
        if handed.search(words[0]):
            return f"runs a command named by its arguments ({words[0]})"
        if name in SENDERS:
            return f"sends a request ({name})"
        if name in ("source", ".", "eval"):
            if any(handed.search(w) for w in words[1:]):
                return f"runs the file it is handed ({name})"
            if fed and name != "eval":
                return f"runs what it is handed, through a pipe ({name})"
            return None
        if not cmd["takes"] and not (cmd["expands"] and (name in SHELLS or INTERPRETER.match(name))):
            return None
        if fed and cmd["block"]:
            # `cat "$1" | while read -r line; do eval "$line"; done`: the reads are commands of its own.
            return f"pipes what it is handed into a loop or block whose reads the gate does not follow ({name})"
        if "/" not in words[0] and (name[:-2] if name.endswith("()") else name) in defined:
            if fed:
                return f"pipes what it is handed into {name}, a function whose reads the gate does not follow"
            if around and name in around[0]:
                # A function of the text around this body, handed what the body was handed: its own
                # body answers (shell_acts's around).
                inner = around[1](name)
                return f"hands its arguments to {name}, a function that {inner}" if inner else None
            return None  # a definition, `show() { cat "$1"; }`, reads as a command named show()
        # A program is the tool its name says only by bare name or from a system folder: a local
        # ./grep or bin/cat is a script of its own, judged below by what it does.
        system = "/" not in words[0] or os.path.dirname(words[0]) in SYSTEM_BIN
        if system and name in SH_INERT:
            return None
        git = self.sw.git_read(words) if system and name == "git" else None
        if git and git[0] in GIT_INERT and not any(
                w in GIT_RUNS or w.startswith(GIT_RUNS) for w in git[1] + git[2]):
            return None
        if system and name == "find" and not set(words) & {"-exec", "-execdir", "-ok", "-okdir"}:
            return None  # find runs a program only through -exec and its kind
        if system and name in AWKS and not self.awk_runs(words):
            return None
        if name in SHELLS or INTERPRETER.match(name):
            operand, inline, stdin = self.operands(words)
            if inline:
                if any(handed.search(w) for w in inline[0]):
                    return f"loads a file it is handed before the code given to {name}"
                code = inline[1]
                if handed.search(code):
                    return f"runs code it is handed ({name})"
                if fed and name in SHELLS:
                    return f"pipes what it is handed into code given to {name}, whose reads the gate does not follow"
                # Code written into the script: judged for what it does with the arguments after it.
                inner = self.sh_code_acts(code, name, d, True, cmd["env"], depth)
                return f"{lead} code given to {name}, which {inner}" if inner else None
            if operand and handed.search(operand):
                return f"runs the file it is handed ({name})"
            if stdin and operand in (None, "-"):
                return self.sh_stdin_acts(cmd, name, handed, d, depth)
            if not operand or re.search(r"[$`]", operand):
                return (f"hands its arguments to {name} running a script or module the gate cannot "
                        f"read ({operand or ' '.join(words[1:3])})")
            path = self.resolve(operand, d)
            if not self.is_file(path):
                return f"hands its arguments to {name} running a script the gate cannot find ({operand})"
            kind = "js" if JS_RUNTIME.match(name) else "py" if re.match(r"(python|pypy)", name) else None
            inner = self.acts(path, d, name in SHELLS, kind)
            if inner:
                return f"hands its arguments to {os.path.basename(operand)}, which {inner}"
            if fed:
                return (f"pipes what it is handed into {os.path.basename(operand)}, whose reading of its "
                        f"input the gate does not follow")
            return None
        if name in ("done", "}", ")", "fi", "esac"):
            if around and not fed and self.handed_names_outputs(words, handed):
                return None  # `{ ...; } > "$dir/$1.sh"`: what was handed only names the file written
            return (f"feeds what it is handed to a loop or block whose reads the gate does not follow "
                    f"({name} {' '.join(words[1:3])})")
        if not system and not re.search(r"[$`]", words[0]):
            path = self.resolve(words[0], d)
            if self.is_file(path):
                inner = self.acts(path, d, False, None)
                if inner:
                    return f"hands its arguments to {words[0]}, which {inner}"
                if fed:
                    return f"pipes what it is handed into {words[0]}, whose reading of its input the gate does not follow"
                return None
        return (f"hands its arguments to a program the gate does not know to be unable to send a "
                f"request or run code ({name})")

    def sh_stdin_acts(self, cmd, name, handed, d, depth):
        """sh_command_acts for a shell or interpreter that runs the code on its input, as a phrase,
        or None: a here string or a heredoc the script wrote is judged as code handed the command's
        arguments (sh_code_acts); what a pipe feeds it, or a here string or heredoc the shell
        expands what was handed into, is code the script was handed; and with none of them the code
        comes from wherever the script's own input does, which nothing here can read."""
        words, docs = cmd["words"], cmd["docs"]
        strings = [words[k + 1] if w == "<<<" and k + 1 < len(words) else w[3:]
                   for k, w in enumerate(words) if w.startswith("<<<")]
        if any(handed.search(s) for s in strings):
            return f"runs code it is handed ({name}, a here string)"
        if docs is None:
            if not cmd["known"]:
                return f"could not be read as commands to see what code it feeds {name}"
            return None  # inside a string a wrapper runs: its heredoc is not followed, as before
        if any(not quoted and handed.search(code) for quoted, code in docs):
            return f"runs code it is handed ({name}, a heredoc that expands it)"
        if not docs and not strings:
            if cmd["fed"]:
                return f"runs what it is handed, through a pipe ({name})"
            return f"hands its arguments to {name} running code from its input, which the gate cannot read"
        for code in [code for _, code in docs] + strings:
            inner = self.sh_code_acts(code, name, d, False, cmd["env"], depth)
            if inner:
                return f"hands its arguments to code it feeds {name}, which {inner}"
        return None

    @staticmethod
    def awk_runs(words):
        """Whether an awk command can run a program: its program comes from a file (-f), or names
        system(), a pipe to or from a command (`print | "sh"`, `"cmd" | getline`, `|&`) or a gawk
        extension (@load, @include). A program written in the command is read; `||` is not a pipe."""
        k = 1
        while k < len(words):
            w = words[k]
            if w in ("-F", "-v"):
                k += 2
            elif w.startswith(("-f", "--file", "--exec", "-E", "-i", "--include", "-l", "--load")):
                return True
            elif w.startswith("-") and w != "-":
                k += 1
            else:
                break
        program = words[k] if k < len(words) else ""
        return bool(re.search(r"\bsystem\s*\(|(?<!\|)\|(?!\|)|@load|@include", program)) or not program

    def package(self, name, words, d, depth):
        """The reason `npm run <script>` (pnpm, yarn) posts, or None.

        A package script is followed the way a shell script is: the nearest package.json at or above
        the directory it runs in (or the one --prefix, -C, --dir or --cwd names) gives the script's
        command, and that command, with its pre and post scripts, is judged as a command line run
        from the package's folder. repo-digest's CLAUDE.md documents `npm run digest` as a local
        command that posts to Slack. `npm exec`, `npm x` and `pnpm dlx` run their words as npx does.

        The words after the script's name are the script's too (claude-config#3143): the package
        manager adds them, each quoted, to the end of the script's own command, never to its pre or
        post script. Before #3143 they were not read, so `npm run test:node -- tests/x.spec.js`,
        whose script is `playwright test`, passed with a spec whose imports reach code that posts,
        while `npx playwright test tests/x.spec.js` was refused. The command is judged as before
        without them and then again with them at its end (script_words), so nothing refused before
        passes now. In that second reading the program the words land on, where the script names it
        bare, is handed them as a launcher's package is (script_handed): the package manager puts
        node_modules/.bin in front of the PATH, so `playwright` there is the package npx would run.
        The words the script itself writes after that program are judged as before, so a script
        handed only an option gets the answer it gets handed nothing. Dan's decision, 2026-11-18:
        "Refuse both, then decide #3173".
        """
        k, where = 1, d
        while k < len(words) and words[k].startswith("-"):
            opt, eq, val = words[k].partition("=")
            if opt in PKG_DIR_OPTS:
                target = val if eq else (words[k + 1] if k + 1 < len(words) else "")
                where = self.resolve(target, d) if target else where
                k += 1 if eq else 2
                continue
            k += 1
        if k >= len(words):
            return None
        sub = words[k]
        if sub in PKG_EXEC:
            rest = [w for w in words[k + 1:] if w != "--"]
            while rest and rest[0].startswith("-"):
                rest = rest[1:]
            if not rest or depth >= MAX_DEPTH:
                return None
            rest = [self.unversioned(rest[0])] + rest[1:]
            reason = self.package_run(rest, where, depth, f"{name} {sub}")
            if reason is not False:
                return reason
            return self.record(where, " ".join(rest), "", "", depth + 1, " ".join(rest))
        if name == "npm" and sub not in NPM_RUN:
            script = NPM_LIFECYCLE.get(sub)
        else:
            if sub in NPM_RUN:
                k += 1
                while k < len(words) and words[k].startswith("-"):
                    k += 1
                if k >= len(words):
                    return None
            script = words[k]
        if not script:
            return None
        found = self.package_json(where)
        if not found:
            return None
        pkg_dir, body = found
        try:
            scripts = json.loads(body).get("scripts") or {}
            if not isinstance(scripts, dict):
                raise ValueError("scripts is not an object")
        except Exception:
            hit = MARKER.search(body)
            return f"{name} runs a script from a package.json it cannot read, which names {hit.group(0)}" if hit else None
        handed = self.script_words(name, words[k + 1:])
        for key in ("pre" + script, script, "post" + script):
            cmd = scripts.get(key)
            if not isinstance(cmd, str) or depth >= MAX_DEPTH:
                continue
            # The script's command as it is written, and then, for the script itself, with the words
            # after its name at its end (claude-config#3143).
            readings = [(cmd, None)]
            if handed and key == script:
                base = cmd.rstrip()
                readings.append((f"{base} {' '.join(shlex.quote(w) for w in handed)}",
                                 (len(base) + 1, f"the package script {key}", tuple(handed))))
            for text, lands in readings:
                self.pkg_scripts.append(key)  # script_own reads its bare programs as packages (#3251)
                try:
                    self.next_on_disk, self.next_handed = True, lands
                    inner = self.line(text, pkg_dir, depth + 1, text)
                except self.sw.Unreadable:  # as in script_body: any other error is a fault (#2573)
                    hit = MARKER.search(text)
                    inner = f"it names {hit.group(0)} and could not be read as commands" if hit else None
                finally:
                    self.next_handed = None
                    self.pkg_scripts.pop()
                if inner:
                    with_words = " with the words after its name" if lands else ""
                    return f"the package script {key}{with_words} runs a command that posts: {inner}"
        return None

    def script_words(self, name, after):
        """The words a package manager hands a script, from the words after the script's name
        (claude-config#3143). pnpm and yarn hand it every one of them, options included. npm keeps
        the options before a `--` for itself and hands on the other words before it and every word
        after it. The first `--` is the package manager's own. A redirection is the shell's, on the
        package manager's own output or input, and no word of the script's."""
        out, k, past = [], 0, False
        while k < len(after):
            w = after[k]
            m = self.sw.REDIRECT_WORD.match(w)
            if m:
                k += 1 if m.group(1) else 2  # its target glued to it, or the next word
                continue
            k += 1
            if w == "--" and not past:
                past = True
            elif past or name != "npm" or not w.startswith("-"):
                out.append(w)
        return out

    def script_handed(self, words):
        """(what hands them, the program and the words it is handed) where this command is the one
        of a package script that the words after the script's name land in and its program is named
        bare, else None (claude-config#3143). The package manager runs a script with
        node_modules/.bin in front of the PATH, so a bare name there is the package a launcher
        would run, and it is read as one handed those words (package_run): the files among them are
        opened, where a program run by a bare name from the PATH has none of its files read.

        Only the words after the script's name are read that way. The words the script itself
        writes after the program are judged as before, with or without words after the name, so a
        script handed only an option gets the answer it gets handed nothing (lessons review at
        f916b1b: reading the whole command refused `npm test -- --headed` over a file the script's
        own command names, which plain `npm test` passed). They are the last words of the command;
        where they are not, a comment or a reading the gate did not expect having moved them, every
        word of the command is read. Any other command of the script is judged as before."""
        lands = self.shell.get("handed")
        if not lands or lands[0] != self.shell.get("at") or "/" in words[0]:
            return None
        theirs = list(lands[2])
        return lands[1], [words[0]] + (theirs if words[-len(theirs):] == theirs else words[1:])

    @staticmethod
    def package_json(where):
        """(the folder, the text) of the nearest package.json at or above where, or None."""
        cur = os.path.abspath(where or os.getcwd())
        while True:
            path = os.path.join(cur, "package.json")
            if os.path.isfile(path):
                try:
                    with open(path, "rb") as f:
                        return cur, f.read(MAX_FILE).decode("utf-8", "replace")
                except OSError:
                    return None  # unreadable to us is unreadable to the package manager
            parent = os.path.dirname(cur)
            if parent == cur:
                return None
            cur = parent

    @staticmethod
    @functools.lru_cache(maxsize=1024)
    def fed(text, whole):
        """(what a command reading its input is fed, whether that is a heredoc body) for one record.

        A heredoc's body is not in the record's text, so it is cut from the whole line: the lines
        after the one holding this command, up to the delimiter. Otherwise the input comes from the
        pipeline the command sits in, so the line holding it is what feeds it. Where neither can be
        found, the whole line is, which can only refuse more, never less. The same command written
        twice in a script reads the same here, so every place it is written counts.

        Worked out once for each (text, whole): it depends on them alone, and judging the claude-sync
        suite asked it 285 times of 190, the repeats 0.08 s of searching the suite's 1.8 MB again
        (claude-config#2918).
        """
        lines, starts = lines_of(whole)
        key = text.strip()
        # The lines holding key, found by searching whole for it rather than each line in turn; one
        # holding a line break is in no line.
        ats, at = [], whole.find(key) if key and "\n" not in key else -1
        while at >= 0:
            i = bisect.bisect_right(starts, at) - 1
            ats.append(i)
            at = whole.find(key, starts[i + 1]) if i + 1 < len(starts) else -1
        if not ats:
            return whole, False
        m = re.search(r"<<-?\s*(['\"]?)([A-Za-z0-9_]+)\1", text)
        if not m:
            return "\n".join(lines[i] for i in ats), False
        bodies = []
        for at in ats:
            body = []
            for ln in lines[at + 1:]:
                if ln.strip() == m.group(2):
                    break
                body.append(ln)
            else:
                return whole, False  # a body never closed: read it all
            bodies.append("\n".join(body))
        return "\n".join(bodies), True

    @staticmethod
    def glued_option(w, any_option=False):
        """(the option, its value) for a long option that takes one, glued on with = (`--require=./x.js`),
        which the program reads as the same option with its value as the next word; None for any other
        word (claude-config#2887: node --require= and --import= loaded a module unread where -r did not).
        any_option takes any option word glued to a value, known or not (after inline code, #2886)."""
        name, eq, value = w.partition("=")
        if not (eq and value):
            return None
        known = name.startswith("--") and name in VALUED
        return (name, value) if known or (any_option and name[:1] in "-+" and len(name) > 1) else None

    @classmethod
    def glued_value(cls, w):
        """The value glued_option finds, or None."""
        glued = cls.glued_option(w)
        return glued[1] if glued else None

    @staticmethod
    def family(name):
        """The OPTIONS family of a shell or interpreter, by its name; None for any other program,
        which then has no option holding code, so every file it is handed is read."""
        if name in SHELLS:
            return "shell"
        if PY_RUNTIME.match(name):
            return "py"
        if name in ("deno", "ruby", "perl", "php", "osascript"):
            return name
        return "js" if JS_RUNTIME.match(name) else None

    def proc_runs(self, name):
        """How the program name runs a file it is handed, for a process substitution written where
        that file goes (handed_procs in lib/sh-walk-shapes.py, claude-config#3213): (which words,
        whether it is read as shell commands, the language it is read as), or None for a program
        that runs no file it is handed. The words are "script", the script word by the program's
        option table and every word before it; "first", the file source or . reads; or "config",
        the value of curl's -K or --config."""
        if name in SHELLS:
            return "script", True, None
        if INTERPRETER.match(name):
            return "script", False, "js" if JS_RUNTIME.match(name) else "py" if PY_RUNTIME.match(name) else \
                "php" if name == "php" else None
        if name in ("source", "."):
            return "first", True, None
        if name in ("curl", "curlie"):
            return "config", False, None
        return None

    def operands(self, words, skipped=None):
        """(the script operand or None, the inline code or None, whether it reads its input).

        skipped, a list when given, collects each option word passed over as taking no value
        (empty_slot asks whether the table could have misplaced the operand, claude-config#2786).

        The inline code, where the program is given code by one of its own options (OPTIONS), is
        (the words before that option, the code, the words after the code): the words before can
        name files the program loads first (node -r), and those after are the code's arguments.

        A redirection is the shell's, never the program's operand (`bash <<'EOF'` reads its input,
        it runs no file named <<EOF), except that a file fed on stdin with < is the script it reads.
        """
        inline_words, letters, valued = OPTIONS.get(self.family(os.path.basename(words[0])), (set(), "", VALUED))
        cluster = re.compile(rf"^-[A-Za-z]{{1,4}}[{letters}]$") if letters else None
        kept, from_file, k = words[:1], None, 1
        while k < len(words):
            m = self.sw.REDIRECT_WORD.match(words[k])  # the shared reader's, target glued or next
            if not m:
                kept.append(words[k])
                k += 1
                continue
            target = m.group(1) or (words[k + 1] if k + 1 < len(words) else "")
            if re.match(r"0?<(?![<>&])", words[k]) and target:  # the input only, never `3< f` (#2887)
                from_file = target
            k += 1 if m.group(1) else 2
        words = kept
        if from_file and len(words) == 1:
            return from_file, None, False
        k = 1
        inline = None
        while k < len(words):
            w = words[k]
            if w == "--":
                k += 1
                break
            if w == "-":
                return "-", None, True
            if w in inline_words or (cluster and cluster.match(w)):
                inline = (words[1:k], words[k + 1] if k + 1 < len(words) else "", words[k + 2:])
                break
            if w == "-m":
                return None, None, False  # a module: nothing on disk named here to read
            if w in valued:
                k += 2
                continue
            if w.startswith("-") or w.startswith("+"):
                if skipped is not None:
                    skipped.append(w)
                k += 1
                continue
            break
        if inline:
            return None, inline, False
        if k < len(words):
            return words[k], None, False
        return None, None, True

    def parses_only(self, name, words):
        """Whether a shell run as words parses its script file and runs none of it (claude-config#3155):
        bash, sh or zsh (SH_PARSE_ONLY) given -n before the file, with every option before it a run of
        SH_PARSE_LETTERS or --, and a file after them. Measured 2026-11-18: the file ran nothing so;
        it ran with -n after it (an argument), and with +n or +o noexec after -n, which turn it off
        again, so any + option, any other letter (-c, -o, -i, -s), a long option and input read from
        a pipe or a redirection are each judged as before, as is a line holding a process
        substitution (the caller's to ask), which stayed so when its commands came to be read apart
        as $( ) ones are (claude-config#3213), and a command reached through a variable (why, the
        caller's too). A file word holding an expansion,
        a quote or a pattern may become an option when it runs, and is judged as before. A
        redirection word is the shell's own."""
        if name not in SH_PARSE_ONLY:
            return False
        parsed, k = False, 1
        while k < len(words):
            w = words[k]
            m = self.sw.REDIRECT_WORD.match(w)
            if m:
                if re.match(r"0?<(?![<>&])", w):
                    return False  # a file fed on stdin is the script the shell reads
                k += 1 if m.group(1) else 2
                continue
            if w == "--":
                k += 1
                break
            if not re.fullmatch(r"-[A-Za-z]+", w):
                break
            if not set(w[1:]) <= SH_PARSE_LETTERS:
                return False
            parsed = parsed or "n" in w
            k += 1
        rest = [w for w in words[k:] if not self.sw.REDIRECT_WORD.match(w)]
        # The file word must be written out: one holding an expansion, a quote or a pattern can become
        # +n or another option when it runs (`bash -n $OPT posts.sh`), so it is judged as before.
        return parsed and bool(rest) and not rest[0].startswith(("-", "+")) \
            and not re.search(r"[$`'\"\\*?\[{~]", rest[0])


PHASES = ("load_reader", "Judge.line", "Judge.judge_written", "Judge.sh_walk", "Judge.note_writes",
          "Judge.script", "Judge.every_file", "Judge.acts", "Judge.py_acts", "Judge.shell_acts",
          "Judge.content", "Judge.sh_known", "Judge.sh_bound_in", "Judge.made_from", "Judge.curl_defaults",
          "sw.commands", "sw.every_command", "sw._records", "sw._quoting_off_all", "py_parse", "py_marker_read")


class PhaseTimes:
    def __init__(self, log):
        self.log = log
        self.started, self.cpu = time.perf_counter(), time.process_time()
        self.spent = {}  # name: [self seconds, outermost seconds, calls]
        self.stack = []  # for each timed call running, the seconds its timed callees took
        self.depth = {}  # name: how many calls of it are running
        self.steps = {}

    def wrap(self, name, fn):
        spent, stack, depth = self.spent.setdefault(name, [0.0, 0.0, 0]), self.stack, self.depth
        depth[name] = 0

        @functools.wraps(fn)
        def timed(*a, **k):
            depth[name] += 1
            stack.append(0.0)
            t = time.perf_counter()
            try:
                return fn(*a, **k)
            finally:
                took = time.perf_counter() - t
                inner = stack.pop()
                if stack:
                    stack[-1] += took
                spent[0] += took - inner
                depth[name] -= 1
                if not depth[name]:
                    spent[1] += took
                spent[2] += 1
        return timed

    def install(self):
        for name in PHASES:
            owner, _, attr = name.rpartition(".")
            if owner == "Judge":
                raw = vars(next(c for c in Judge.__mro__ if attr in vars(c)))[attr]
                if isinstance(raw, staticmethod):
                    setattr(Judge, attr, staticmethod(self.wrap(name, raw.__func__)))
                else:
                    setattr(Judge, attr, self.wrap(name, raw))
            elif not owner:
                globals()[attr] = self.wrap(name, globals()[attr])
        load = globals()["load_reader"]

        def load_timed():
            sw = load()
            for name in PHASES:
                if name.startswith("sw."):
                    setattr(sw, name[3:], self.wrap(name, getattr(sw, name[3:])))
            return sw
        globals()["load_reader"] = load_timed
        if budget_clock()[0] is not time.monotonic:
            self.count_steps()

    def count_steps(self):
        tick, steps = Judge.tick, self.steps

        @functools.wraps(tick)
        def counted(judge, reading=None):
            where = reading or judge.walking or "the command line"
            steps[where] = steps.get(where, 0) + 1
            return tick(judge, reading)
        Judge.tick = counted

    def write(self):
        rows = sorted(self.spent.items(), key=lambda kv: -kv[1][0])
        self.log.write("phases: %.3f s, %.3f s of processor time; %s\n" % (
            time.perf_counter() - self.started, time.process_time() - self.cpu,
            "; ".join("%s self %.3f in %.3f n %d" % (n, s, o, c) for n, (s, o, c) in rows if c)))
        for where, n in sorted(self.steps.items(), key=lambda kv: (-kv[1], kv[0])):
            self.log.write("steps\t%d\t%s\n" % (n, where.replace("\n", " ").replace("\t", " ")))
        self.log.close()


def phase_times():
    """The PhaseTimes this run keeps, installed, or None when SLACK_GATE_PHASE_LOG names no file. The
    file is opened here, before any judgement starts, so the cache's recording never sees it."""
    where = os.environ.get("SLACK_GATE_PHASE_LOG")
    if not where:
        return None
    try:
        log = open(where, "a", encoding="utf-8", errors="replace")
    except OSError:
        return None
    times = PhaseTimes(log)
    times.install()
    return times


# How long the judgement took on the clock its budget is held to, for a suite that records how close
# a real judgement comes to that budget (claude-config#4328). With SLACK_GATE_TIME_LOG naming a file,
# one line is appended once the verdict is printed: the seconds (or, under a test run's step clock,
# the steps) from the moment the walk's clock started, and the processor seconds of the whole
# process. Unlike the phase log nothing is wrapped, so the judgement costs what it costs unlogged.
# Opened before any judgement starts, so the cache's recording never sees it. Unset, nothing is kept.
JUDGE_CLOCK = [None]  # (the walk's clock, the moment it started), once a Judge is made


def time_log():
    where = os.environ.get("SLACK_GATE_TIME_LOG")
    if not where:
        return None
    try:
        return open(where, "a", encoding="utf-8", errors="replace")
    except OSError:
        return None


def write_time(log):
    """Runs after the verdict is printed, so a log that cannot be written must not fail the run: the
    wrapper would refuse a call the gate allowed as one it could not judge. The reading is lost, and
    the suite that set the log says so when it finds no reading there."""
    if JUDGE_CLOCK[0] is None:
        line = "no judgement was made: %.3f s of processor time\n" % time.process_time()
    else:
        clock, started = JUDGE_CLOCK[0]
        unit = "s of the budget clock" if clock is time.monotonic else "steps of the step clock"
        line = "judged in %.3f %s, %.3f s of processor time\n" % (clock() - started, unit, time.process_time())
    try:
        log.write(line)
        log.close()
    except OSError:
        try:
            log.close()
        except OSError:
            pass


def main():
    # First, so all of the judging runs on a performance core when the Mac is busy (claude-config#2918),
    # and traced, so a suite reads the level the kernel really gave it.
    QOS[0] = raise_qos()
    _cache.trace(QOS[0][1])
    # A lone surrogate from the payload, echoed in a reason, must not raise on the way out (#1944).
    sys.stdout.reconfigure(errors="replace")
    # The watchdog (HARD_STOP_SECONDS), on the real clock only: it prints where the reader was and
    # ends it with a failure, which the wrapper refuses as a call it could not judge.
    if budget_clock()[0] is time.monotonic:
        faulthandler.dump_traceback_later(HARD_STOP_SECONDS, exit=True)
    raw = sys.stdin.buffer.read().decode("utf-8", "replace")
    try:
        d = json.loads(raw)
    except Exception as e:
        print("unreadable\n" + type(e).__name__)
        return
    if not isinstance(d, dict):
        print("unreadable\nthe payload is not a JSON object")
        return
    tool = d.get("tool_name")
    if not isinstance(tool, str):
        print("unreadable\nthe payload has no tool name")
        return
    if tool.startswith("mcp__") and "slack" in tool.lower():
        reason = judge_tool(tool, d.get("tool_input"))
        print("refuse\n" + reason if reason else "allow")
        return
    if tool != "Bash":
        print("allow")
        return
    ti = d.get("tool_input")
    if not isinstance(ti, dict) or not isinstance(ti.get("command"), str):
        print("unreadable\nthe Bash call's command is not text")
        return
    cmd = ti["command"]
    cwd = d.get("cwd") if isinstance(d.get("cwd"), str) else ""
    sw = load_reader()
    # A call this gate allowed before, with every input it read unchanged, is allowed from the cache;
    # any other is judged with each disk read recorded, and kept only if allowed (claude-config#2918).
    kept, recorder = _cache.call(cmd, cwd, CODE, HERE, __file__, __name__ == "__main__"), None
    if kept and kept.hit():
        print("allow")
        return
    if kept:
        PARSES[0] = _cache.Parses(kept.dirpath, CODE["shell-words.py"])
        recorder = kept.record([globals(), vars(sw)] + [vars(m) for m in LIBS if m is not _cache])
    judge = Judge(sw, plain=True)
    JUDGE_CLOCK[0] = (judge.clock, judge.started)
    try:
        judge.watch()
        try:
            reason = judge.line(cmd, cwd, 0, cmd)
            if reason is None and handed_unread(sw, cmd, cwd):
                reason = judge.unfollow(HANDED_WHY)
            if not reason and judge.rough_met:
                judge = judge.again()
                reason = judge.line(cmd, cwd, 0, cmd)
                while not reason and judge.readings.another():
                    if judge.readings.runs > MAX_READINGS:
                        reason = judge.unfollow(
                            f"it writes or copies, after text this gate could not read as commands for certain, "
                            f"files that could then hold more than {MAX_READINGS} different sets of texts, more "
                            f"than the gate judges one at a time")
                        break
                    judge = judge.again()
                    reason = judge.line(cmd, cwd, 0, cmd)
                if not reason and judge.readings.unsteady:
                    reason = judge.unfollow("the gate read this command two ways in two readings of it, so "
                                            "neither can be relied on")
                elif reason:
                    reason += judge.one_of_several()
        except NulPath:
            reason = judge.unfollow(NUL_WHY)  # never kept: only an allowed judgement is
        except UnsureComment as e:
            reason = judge.unfollow(heredoc_why(e.line, e.one_line, e.opener) if e.heredoc else comment_why(e.line))
        finally:
            judge.unwatch()
        if judge.overran:
            raise judge.overran  # interrupted, and the walk answered all the same (Judge.interrupt)
    except OutOfTime as e:
        # A verdict of its own, refused like any other, so the wrapper can say what to do instead
        # for a merge (claude-config#2576).
        print("outoftime\n" + judge.out_of_time(e.doing))
        return
    if reason:
        # A reason carrying anything the walk could not follow or read (each recorded by unfollow
        # where it gives up: an import, a path it cannot work out, a file written earlier that it
        # cannot read; never matched by its wording) is not a post it found, so it says the check
        # could not be made rather than claiming a post (#2922).
        unfollowed = any(why in reason for why in judge.unfollowed)
        # Nor is a file that only names an endpoint, handed to a script the gate could not see to be
        # unable to act on it (name_only): it stays refused, and says what was measured (#3410).
        named_only = not unfollowed and any(why in reason for why in judge.named_only)
        # Nor is code that posts where the gate could not tell whether the command has it run
        # (unseen_run): it stays refused, and says so (claude-config#3600).
        unseen = not unfollowed and not named_only and any(why in reason for why in judge.unseen)
        lead = ("REFUSED: the gate could not check whether this command posts to Slack: "
                if unfollowed or named_only or unseen else "REFUSED: this command posts to Slack: ")
        if unseen:
            advice = ("This is not a finding that it posts: the code named above posts, and the gate did not "
                      "see this command run it. Take that code out of what the command sets or names, or, "
                      "if it must run as written, say so to Dan (claude-config#3600).")
        elif named_only:
            # The file may be a message's payload or a text that mentions the name, and the gate
            # cannot tell which, so both are answered: the draft rule, and where to go with neither.
            advice = ("This is not a finding that it posts: the file only names a Slack posting endpoint, and "
                      "the gate could not tell whether the script sends anything to it. If the command sends no "
                      "Slack message, there is no message to save as a draft: if it must run as written, say so "
                      "to Dan (claude-config#3410). "
                      + draft_advice("with the same channel and thread",
                                     "If it does send one, save that message as a draft instead"))
        elif unfollowed and not MARKER.search(cmd):
            # Nothing in the command names a posting endpoint, so it is no message, and telling the
            # session to save one as a draft only misleads it (claude-config#2631).
            advice = ("This is not a finding that it posts: the gate could not follow what it runs, and the "
                      "command names no Slack posting endpoint, so there is no message to save as a draft. "
                      "Change the command so the gate can see everything it runs, or, if it must run as "
                      "written, say so to Dan (claude-config#2631).")
            advice += judge.mod_tests_note(reason)  # claude plugin test, for bun test in a mod's folder (#3356)
        else:
            advice = draft_advice("with the same channel and thread")
        advice += judge.string_note(reason)  # an import the reason says was found in a string (#4558)
        # The no network wrapper, for a file's imports (#3173). A refusal over something the gate
        # could not follow names no route, but for one: text in a string that reads as an import
        # of a module nothing finds, which may be no import at all (claude-config#4558).
        if not unfollowed or any(why in reason for why in judge.string_missing):
            advice += judge.route_note(reason)
        print("refuse\n" + lead + reason + ". " + advice)
        if kept:
            _cache.trace("not stored: refused")
    else:
        if kept:
            kept.keep(recorder)
        print("allow")


if __name__ == "__main__":
    # One judgement is one short process that keeps nearly all it builds until it exits, so the cycle
    # collector walks the same objects over and over for little: off, judging the claude-sync suite
    # took about 4 percent less processor time and peaked about 37 MB higher (#4328).
    gc.disable()
    PHASE_TIMES = phase_times()
    TIME_LOG = time_log()
    main()
    if PHASE_TIMES:
        PHASE_TIMES.write()
    if TIME_LOG:
        write_time(TIME_LOG)
