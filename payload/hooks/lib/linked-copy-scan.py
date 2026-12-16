#!/usr/bin/env python3
"""Suites that copy their own folder, or anything in it, with a recursive cp that keeps links
(claude-config#5173).

A suite can be run from a folder whose entries are links to the real hooks folder: a folder of links
handed to run-all-tests.sh to run a few suites. Its own folder is then that folder of links, and BSD
cp -R (and -r, and -a) copies a link as a link. A suite that copies "$DIR/lib" and then writes a
stand in, or removes a file, in the copy does it to the real checkout. A copy that follows links
(cp -RL) holds files, whatever the folder was run from.

WHAT IT LOOKS FOR, in a suite file (a test-*.sh) or a harness a suite sources (a *harness*.sh): a
recursive cp (-R, -r or -a, called as cp, /bin/cp or /usr/bin/cp, its operands read across lines
continued with a backslash) that does not end up following links (of -H, -L and -P the last wins,
so -RLP keeps links), whose source is reached through the suite's own folder, or a
`find <folder> ... -exec cp -R {}` whose folder is. The suite's own folder is any variable the file
assigns from BASH_SOURCE or $0, and in a harness also DIR, which every suite sets to its folder
before sourcing one. A variable assigned a path under one of those (`HOOK="$DIR/x.sh"`,
`LIB="$(cd "$DIR/lib" && pwd)"`, `$(dirname "$HOOK")`, `${HOOK%/*}`, `${X:-$DIR/x.sh}`) is in it
too. A path through `..` leaves it: from a folder of links that is wherever the folder of links
sits, never the real checkout. A source that is not reached through the folder (a fixture the suite
built in its own temporary folder, or the checkout's root as the repository reports it) is not
judged, and neither is a
cp inside a quoted string, a comment or a heredoc's body (lib/shell_code_lines.py).

WHAT IT CANNOT SEE, being a scan of lines: a copy run through a variable (`CP="cp -R"; $CP ...`), a
source named by a loop variable, a copy made by rsync or ditto, and any file that is not a suite or
a harness, such as lib/placement-copy.sh, which copies from whatever folder its caller names.

Reads the paths to judge, relative to --root, one per line on stdin, and judges only the suite and
harness files among them. Prints `<path>:<line>: <source>: <text>` for each, and exits 1 when there
is any, or 2 when lib/shell-words.py cannot be loaded or a listed file cannot be read.
"""
import argparse
import io
import os
import re
import shlex
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import shell_code_lines  # noqa: E402

SUITE = re.compile(r'(^|/)test-[^/]*\.sh$')
HARNESS = re.compile(r'(^|/)[^/]*harness[^/]*\.sh$')
# `cp` as a command word, by its name or by /bin/cp or /usr/bin/cp.
CP_WORD = re.compile(r'(?:(?<![\w./$-])(?:/usr)?/bin/cp|(?<![\w./$-])cp)(?=\s)')
CP_RAW = re.compile(r'(?:(?<![\w./$\'"-])(?:/usr)?/bin/cp|(?<![\w./$\'"-])cp)\s+')
# The folder a `find ... -exec cp ... {}` walks, read from the same line.
FIND_WORD = re.compile(r'(?<![\w./$-])find\s+')
ASSIGN = re.compile(r'^\s*(?:(?:local|export|readonly|declare)\s+(?:-\w+\s+)?)?([A-Za-z_]\w*)=')
OWN_FOLDER = re.compile(r'BASH_SOURCE|\$\{?0\b')
# A path's leading variable, read through the ways the suites name a folder from it.
WRAPPED = [
    re.compile(r'^\$\{[A-Za-z_]\w*:?-(.*?)\}(.*)$'),
    re.compile(r'^\$\(\s*cd\s+(.*?)\s*&&\s*pwd(?:\s+-P)?\s*\)(.*)$'),
    re.compile(r'^\$\(\s*dirname\s+(.*?)\s*\)(.*)$'),
]
LEAD = re.compile(r'^\$\{?([A-Za-z_]\w*)(?:[%#][^}]*)?\}?(.*)$')


def unquote(word):
    try:
        return ''.join(shlex.split(word))
    except ValueError:
        return word.replace('"', '').replace("'", '')


def lead_var(path):
    """The variable a path starts from, once wrappers are read through, or None. A path through
    `..`, or one holding a command of its own, starts from nowhere this scan follows."""
    while True:
        for w in WRAPPED:
            m = w.match(path)
            if m:
                path = m.group(1).replace('"', '').replace("'", '') + m.group(2)
                break
        else:
            break
    m = LEAD.match(path)
    if not m:
        return None
    rest = m.group(2)
    if '$(' in rest or '`' in rest or re.search(r'(^|/)\.\.(/|$)', rest):
        return None
    return m.group(1)


def value_of(line, at):
    """The value an assignment gives, from `at` to the end of its word: a `$(...)` or `${...}` is
    read whole, quotes and all, so `DIR="$(cd "$(dirname "$0")" && pwd)"` is one value. Its quote
    characters are left out."""
    depth, quote, i = 0, '', at
    while i < len(line):
        c = line[i]
        if quote:
            if c == quote and not (quote == '"' and depth):
                quote = ''
            elif c == '$' and line[i + 1:i + 2] in '({' and quote == '"':
                depth += 1
                i += 1
            elif c in ')}' and depth:
                depth -= 1
        elif c in '"\'':
            quote = c
        elif c == '$' and line[i + 1:i + 2] in '({':
            depth += 1
            i += 1
        elif c in ')}' and depth:
            depth -= 1
        elif not depth and (c.isspace() or c in ';&|'):
            break
        i += 1
    return line[at:i].replace('"', '').replace("'", '')


def own_folder_vars(text, harness):
    assigned = {}
    body = shell_code_lines.heredoc_body_lines(text)
    for n, line, kind, _, _ in shell_code_lines.read_lines(text):
        if kind != 'code' or n in body:
            continue
        m = ASSIGN.match(line)
        if m:
            assigned.setdefault(m.group(1), set()).add(value_of(line, m.end()))
    own = {'DIR'} if harness else set()
    for name, values in assigned.items():
        if any(OWN_FOLDER.search(v) and '..' not in v for v in values):
            own.add(name)
    grew = True
    while grew:
        grew = False
        for name, values in assigned.items():
            if name not in own and any(lead_var(v) in own for v in values):
                own.add(name)
                grew = True
    return own


def operands(rest):
    """The words of one command, up to its end, with its redirections (`2>/dev/null`, `2>&1`,
    `> out`) left out, so a destination before one is still read as the destination."""
    lex = shlex.shlex(rest, posix=True, punctuation_chars=';&|<>')
    lex.whitespace_split = True
    words = []
    skip = False
    try:
        for tok in lex:
            if tok and set(tok) <= set(';&|<>'):
                if not set(tok) & set('<>'):
                    break
                if words and words[-1].isdigit():
                    words.pop()
                skip = True
                continue
            if skip:
                skip = False
                continue
            words.append(tok)
    except ValueError:
        words = [unquote(w) for w in re.split(r'[;&|<>]', rest)[0].split()]
    return words


def find_root(before):
    """The first folder a `find` in this text walks, or None."""
    m = None
    for m in FIND_WORD.finditer(before):
        pass
    if not m:
        return None
    for word in operands(before[m.end():]):
        if word not in ('-H', '-L', '-P', '-E', '-X', '-d', '-s', '-x'):
            return word
    return None


def judge(text, harness):
    own = own_folder_vars(text, harness)
    if not own:
        return []
    body = shell_code_lines.heredoc_body_lines(text)
    raw = text.split('\n')
    found = []
    for n, line, kind, bare, _ in shell_code_lines.read_lines(text):
        if kind != 'code' or n in body or not CP_WORD.search(bare):
            continue
        # A command continued with a trailing backslash is read whole, its operands included.
        whole, k = line, n
        while whole.rstrip().endswith('\\') and k < len(raw):
            whole = whole.rstrip()[:-1] + ' ' + raw[k]
            k += 1
        for m in CP_RAW.finditer(whole):
            words = operands(whole[m.end():])
            # Short options only: a long one (--force, --preserve=mode) spells no flag letters.
            flags = ''.join(w[1:] for w in words if re.match(r'^-[A-Za-z]+$', w))
            if not re.search(r'[Rra]', flags):
                continue
            # Of -H, -L and -P the last given wins, and -a carries -P where it stands.
            last = re.findall(r'[HLPa]', flags)
            if last and last[-1] == 'L':
                continue
            paths = [w for w in words if not w.startswith('-')]
            for source in paths[:-1]:
                if source == '{}':
                    root = find_root(whole[:m.start()])
                    if root and lead_var(root) in own:
                        found.append((n, 'find ' + root, line.strip()))
                elif lead_var(source) in own:
                    found.append((n, source, line.strip()))
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    args = ap.parse_args()
    if shell_code_lines.READER_ERROR is not None:
        print('linked-copy-scan: lib/shell-words.py could not be loaded (%s), so no suite was judged'
              % shell_code_lines.READER_ERROR)
        return 2
    any_found = False
    unreadable = False
    for rel in io.TextIOWrapper(sys.stdin.buffer, encoding='utf-8', errors='replace').read().split('\n'):
        rel = rel.strip()
        harness = bool(HARNESS.search(rel))
        if not rel or not (SUITE.search(rel) or harness):
            continue
        try:
            with open(os.path.join(args.root, rel), encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError as e:
            print('linked-copy-scan: %s could not be read (%s), so it was not judged' % (rel, e.strerror or e))
            unreadable = True
            continue
        for n, source, t in judge(text, harness):
            any_found = True
            print('%s:%d: %s: %s' % (rel, n, source, t))
    if unreadable:
        return 2
    return 1 if any_found else 0


if __name__ == '__main__':
    sys.exit(main())
