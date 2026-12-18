#!/usr/bin/env python3
"""Hooks that ask by hand whether a text holds a pair of braces the shells expand, instead of
asking lib/brace-pair.sh (claude-config#5178).

A gate that leaves on a command's text before any reader loads must read on when the text holds
such a pair, since the pair can make the word the gate looks for. Which text holds one, and what
a hook answers when it cannot ask, have to agree everywhere. lib/brace-pair.sh is the one copy of
the pair's pattern and of the function that asks it, and this finds the next hook that writes its
own (L613).

WHAT IT LOOKS FOR, in a shell file under payload/hooks/ (a .sh, or a file with no extension whose
first line runs a shell):
  - a line that names the pattern itself, BP_PAIR;
  - a line that defines a function whose name ends in holds_pair, other than the one line a hook
    loads the library by (the line is in lib/brace-pair.sh's header), with the hook's own name
    for its folder, and with or without lib/ in the path. That line asks whether the function is
    there once the file has loaded, and answers yes for every text with a brace that could open
    a pair when it is not. A load line that leaves the question out is found as a definition: a
    library cut short above its code loads cleanly and would leave the function undefined;
  - a file that asks bp_holds_pair and holds no such line, so that a missing library would read
    as no pair anywhere.
Comments, and a line inside a quoted string spanning lines, are not code and are not judged
(lib/shell_code_lines.py).

NOT READ: the suites (a test-*.sh); lib/brace-pair.sh, which is the copy; and anything outside
payload/hooks/.

stdin is the files to judge, one per line relative to --root, as lib/repo-files.sh lists them. Each
finding is printed as <file>:<line>: <text>. Exit 1 with findings, 0 with none, and 2 when no file
named could be judged or none of them asks the library, either of which would otherwise read as a
clean tree (L98).
"""
import argparse
import io
import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_code_lines import code_lines  # noqa: E402

HOOKS = 'payload/hooks/'
OWNERS = ('payload/hooks/lib/brace-pair.sh',)
SUITE = re.compile(r'(^|/)test-[^/]*$')
SHEBANG = re.compile(r'^#!.*\b(ba|z|k|da)?sh\b')

DEFINITION = re.compile(r'\bBP_PAIR\b')
DEFINES = re.compile(r'(?:^|[;&|{(]|\bfunction)\s*\w*holds_pair\s*\(\)')
FALLBACK = ('bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; '
            'case "$1" in *\'{\'[!\\"]*) return 0 ;; esac; '
            '[ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; '
            'case "$1" in *[\\\'\\\\]*) ;; \'{"\'*) return 1 ;; *\\"*) ;; *) return 1 ;; esac; }')
LOAD = re.compile(r'^\s*\{ \. "\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/(?:lib/)?brace-pair\.sh" 2>/dev/null '
                  r'&& declare -F bp_holds_pair >/dev/null; \} \|\| ' + re.escape(FALLBACK) + r'\s*$')
ASKS = re.compile(r'\bbp_holds_pair\b')


def is_shell(rel, text):
    if rel.endswith('.sh'):
        return True
    base = rel.rsplit('/', 1)[-1]
    return '.' not in base and bool(SHEBANG.match(text.split('\n', 1)[0]))


def judge(text):
    """(findings, asks): findings as (line number, text), asks true when the file asks the library."""
    found, loads, first_ask = [], False, None
    for n, line in code_lines(text):
        if LOAD.match(line):
            loads = True
            continue
        if DEFINITION.search(line) or DEFINES.search(line):
            found.append((n, line.strip()))
        elif ASKS.search(line) and first_ask is None:
            first_ask = (n, line.strip())
    if first_ask and not loads:
        found.append(first_ask)
    return found, bool(first_ask or loads)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    args = ap.parse_args()
    read = asking = 0
    found = []
    for rel in io.TextIOWrapper(sys.stdin.buffer, encoding='utf-8', errors='replace').read().split('\n'):
        rel = rel.strip()
        if not rel.startswith(HOOKS) or rel in OWNERS or SUITE.search(rel):
            continue
        try:
            with open(os.path.join(args.root, rel), encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError:
            continue
        if not is_shell(rel, text):
            continue
        read += 1
        lines, asks = judge(text)
        asking += 1 if asks else 0
        found.extend('%s:%d: %s' % (rel, n, t) for n, t in lines)
    if read == 0:
        sys.stderr.write('hand-rolled-brace-pair: none of the files named is a shell file under %s, '
                         'so nothing was judged.\n' % HOOKS)
        return 2
    if found:
        print('\n'.join(found))
        sys.stderr.write('hand-rolled-brace-pair: %d line(s) ask whether a text holds a pair of braces '
                         'by hand. Load lib/brace-pair.sh by its one line and ask bp_holds_pair instead, '
                         'so every hook reads on for the same texts (claude-config#5178).\n' % len(found))
        return 1
    if asking == 0:
        sys.stderr.write('hand-rolled-brace-pair: no file named asks lib/brace-pair.sh, so whether the '
                         'hooks ask it by its one line was not judged.\n')
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
