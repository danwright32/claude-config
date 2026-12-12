#!/usr/bin/env python3
"""Suites whose own shell waits at a named pipe with no limit (claude-config#5000).

A gate is a named pipe a suite holds one of its processes at until another lets it go. Opened the
plain way, an open waits for the other side with no limit, and on macOS bash 3.2 a signal arriving
during that open makes it fail rather than wait on, so the other side is left waiting for ever and
the suite runs to its wall clock deadline. lib/fifo-gate.sh opens every pipe without waiting and
bounds every wait by the hang ceiling. This finds a suite that goes around it.

WHAT IT JUDGES: each shell suite (test-*.sh) and each harness suites source (*-harness.sh), on the
lines lib/shell_code_lines.py reads as the file's own code. Only what the suite's OWN shell runs is
judged, since that is what holds the suite: text inside quotes (a `bash -c '...'` body, a stand in
passed as a string), a heredoc's body and a command sent to the background (a line ending in a
lone `&`) are left out. A `$( ... )` is judged, quotes around it or not: the suite waits for it.
  1. A redirection that waits for the other side (<, >, >>, >|, with or without a descriptor, an
     exec's included; not <>, which never waits) whose target is a pipe made in the same file: its
     last path part matches the last part of a path given to mkfifo or fifo_gate_make, where a $NAME
     or ${NAME} in the made path stands for any text, or the target is a variable assigned such a
     path (GATE="$WORKDIR/gate.$tag").
  2. A `read` with no -t from a descriptor the file opened on such a pipe (`exec 4<>"$W/report"`,
     then `read -r line <&4`), which waits as long as nobody writes.

WHAT IT CANNOT SEE, said so it is not taken for coverage (L400, L564): a pipe whose made path is a
variable alone (mkfifo "$LEDGER") gives no text to match; a pipe opened by a program rather than the
shell (cat "$fifo", a python open) is not a redirection; a pipe made in one file and opened in
another is not matched across them; a process the suite starts in the background and then waits
for with no limit, held at a plain open, is not followed (the suite's side of such a gate is what is
judged: held with <> it lets that open through at once). Python suites are not read.

Reads the paths to judge, relative to --root, one per line on stdin. Prints `<path>:<line>: <what>`
for each finding and exits 1 when there is any, 2 when a listed suite could not be read (a heredoc
the shared reader cannot vouch for counts as not read, named on stderr), 0 when there is none.
"""
import argparse
import io
import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_code_lines import read_lines, unsure_heredocs  # noqa: E402

JUDGED = re.compile(r'(^|/)(test-[^/]*|[^/]*-harness)\.sh$')
MAKER = re.compile(r'(?:^|[\s;&|({!\'"])(?:mkfifo|fifo_gate_make)\s+([^;&|)]*)')
WORD = re.compile(r'''"[^"]*"|'[^']*'|[^\s;&|)]+''')
VAR = re.compile(r'\$\{[A-Za-z_][A-Za-z0-9_]*\}|\$[A-Za-z_][A-Za-z0-9_]*|\$[0-9]')
ASSIGN = re.compile(r'''(?:^|[;&|({\s])([A-Za-z_][A-Za-z0-9_]*)=("[^"]*"|'[^']*'|[^\s;&|)]+)''')
ENDS = set(' \t;&|()<>')
REDIR_WORD = re.compile(r'\d*[<>]')


def unquote(w):
    return w.replace('"', '').replace("'", '')


def last_part(w):
    return unquote(w).rstrip('/').rsplit('/', 1)[-1]


def pattern_of(made):
    """The last part of a made path as a regex, or None when it is a variable alone."""
    part = last_part(made)
    pieces, at, literal = [], 0, False
    for m in VAR.finditer(part):
        if m.start() > at:
            pieces.append(re.escape(part[at:m.start()]))
            literal = True
        pieces.append('.*')
        at = m.end()
    if at < len(part):
        pieces.append(re.escape(part[at:]))
        literal = True
    return re.compile(''.join(pieces)) if literal else None


def own_code(line):
    """The line as its own shell reads it, as (kind, text) pieces in order, kind 'code' or
    'quoted'. A $( ... ) inside double quotes is code. Stops at a comment."""
    pieces, i, stack = [], 0, ['code']

    def put(kind, text):
        if pieces and pieces[-1][0] == kind:
            pieces[-1] = (kind, pieces[-1][1] + text)
        else:
            pieces.append((kind, text))
    while i < len(line):
        c, top = line[i], stack[-1]
        if top == 'single':
            put('quoted', c)
            if c == "'":
                stack.pop()
        elif top == 'double':
            if c == '\\':
                put('quoted', line[i:i + 2])
                i += 2
                continue
            if line.startswith('$(', i) and not line.startswith('$((', i):
                stack.append('sub')
                put('code', '$(')
                i += 2
                continue
            put('quoted', c)
            if c == '"':
                stack.pop()
        else:
            if c == '\\':
                put('code', line[i:i + 2])
                i += 2
                continue
            if c == '#' and (i == 0 or line[i - 1] in ' \t;&|('):
                break
            if c == "'":
                stack.append('single')
                put('quoted', c)
            elif c == '"':
                stack.append('double')
                put('quoted', c)
            elif top == 'sub' and c == ')':
                stack.pop()
                put('code', c)
            elif top == 'sub' and c == '(':
                stack.append('sub')
                put('code', c)
            else:
                put('code', c)
        i += 1
    return pieces


def backgrounded(pieces):
    code = ''.join(t if k == 'code' else 'Q' for k, t in pieces).rstrip()
    return code.endswith('&') and not code.endswith('&&') and not code.endswith('>&')


def redirections(pieces):
    """Each (operator, descriptor, target word) in the line's own code. A dup (<&N, >&N) comes back
    as the operator '<&' or '>&' with N as its target."""
    flat = ''.join(t for _, t in pieces)
    kinds = ''.join(('c' if k == 'code' else 'q') * len(t) for k, t in pieces)
    found, i = [], 0
    while i < len(flat):
        if kinds[i] != 'c' or flat[i] not in '<>':
            i += 1
            continue
        j = i
        while j < len(flat) and flat[j] in '<>|' and kinds[j] == 'c' and j - i < 3:
            j += 1
        op = flat[i:j]
        nxt = flat[j] if j < len(flat) else ''
        fd, k = '', i - 1
        while k >= 0 and flat[k].isdigit() and kinds[k] == 'c':
            fd = flat[k] + fd
            k -= 1
        if k >= 0 and (flat[k].isalnum() or flat[k] in '_$'):
            fd = ''
        i = j
        if op.startswith('<<') or nxt in ('(', '&'):
            m = re.match(r'&(\d+)', flat[j:]) if op in ('<', '>') else None
            if m:
                found.append((op + '&', fd, m.group(1)))
            continue
        if op not in ('<', '>', '>>', '>|', '<>'):
            continue
        while j < len(flat) and flat[j] in ' \t':
            j += 1
        start = j
        while j < len(flat) and not (kinds[j] == 'c' and flat[j] in ENDS):
            j += 1
        if j > start:
            found.append((op, fd, flat[start:j]))
        i = j
    return found


def judge(text):
    rows = [(n, line, kind) for n, line, kind, _bare, _ops in read_lines(text)]
    # Each made path's pattern, with the line it is made on: a name opened before that line names a
    # plain file (a suite may give a plain file and, later, a pipe the same name).
    pats = []
    for n, line, kind in rows:
        if kind == 'heredoc':
            continue
        for m in MAKER.finditer(line):
            for w in WORD.findall(m.group(1)):
                if w.startswith('-') or REDIR_WORD.match(w):
                    continue
                p = pattern_of(w)
                if p is not None:
                    pats.append((n, p))
    if not pats:
        return []
    aliases = {}
    for n, line, kind in rows:
        if kind == 'code':
            for m in ASSIGN.finditer(line):
                at = [mn for mn, p in pats if p.fullmatch(last_part(m.group(2)))]
                if at:
                    aliases.setdefault(m.group(1), min(at))

    def made(target, n):
        t = last_part(target)
        name = t[2:-1] if t.startswith('${') and t.endswith('}') else t[1:] if t.startswith('$') else ''
        if any(mn <= n and p.fullmatch(t) for mn, p in pats):
            return True
        return bool(name) and aliases.get(name, n + 1) <= n

    found, held = [], set()
    for n, line, kind in rows:
        if kind != 'code':
            continue
        pieces = own_code(line)
        if backgrounded(pieces):
            continue
        reds = redirections(pieces)
        for op, fd, target in reds:
            if op == '<>' and fd and made(target, n):
                held.add(fd)
        hit = None
        for op, fd, target in reds:
            if op in ('<', '>', '>>', '>|') and made(target, n):
                hit = "the suite's own shell opens a pipe it made with %s%s, which waits for the other side with no limit" % (fd, op)
                break
            if op == '<&' and target in held:
                words = ''.join(t for k, t in pieces if k == 'code')
                rd = re.search(r'(?:^|[\s;&|(!])read((?:\s+-[A-Za-z]+(?:\s+[^\s<>-]\S*)?)*)', words)
                if rd and not re.search(r'-[A-Za-z]*t', rd.group(1)):
                    hit = 'a read with no -t from descriptor %s, which the file holds on a pipe it made, waits as long as nobody writes' % target
                    break
        if hit:
            found.append((n, '%s; use lib/fifo-gate.sh: %s' % (hit, line.strip())))
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    args = ap.parse_args()
    any_found, unread = False, False
    for rel in io.TextIOWrapper(sys.stdin.buffer, encoding='utf-8', errors='replace').read().split('\n'):
        rel = rel.strip()
        if not rel or not JUDGED.search(rel):
            continue
        try:
            with open(os.path.join(args.root, rel), encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError as e:
            print('%s: could not be read, so it was not judged (%s)' % (rel, e), file=sys.stderr)
            unread = True
            continue
        # Past a heredoc the shared reader cannot vouch for, its lines are not what bash runs, so
        # the file is refused rather than judged on them and passed.
        unsure = unsure_heredocs(text)
        for n, why in unsure:
            print('%s:%d: could not be read for certain (%s), so it was not judged' % (rel, n, why), file=sys.stderr)
        if unsure:
            unread = True
            continue
        try:
            found = judge(text)
        except Exception as e:  # noqa: BLE001  any failure to read it is a file not judged, never a clean one
            print('%s: could not be read as shell, so it was not judged (%s: %s)' % (rel, type(e).__name__, e), file=sys.stderr)
            unread = True
            continue
        for n, t in found:
            any_found = True
            print('%s:%d: %s' % (rel, n, t))
    if any_found:
        return 1
    return 2 if unread else 0


if __name__ == '__main__':
    sys.exit(main())
