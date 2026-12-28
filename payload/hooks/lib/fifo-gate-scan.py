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
     path (GATE="$WORKDIR/gate.$tag"). A pipe made from a variable alone (fifo_gate_make "$LEDGER")
     is followed by that variable, from the line that makes it to the next line that removes it
     with rm, past which the name is a plain file's again.
  2. A `read` with no -t from a descriptor the file opened on such a pipe (`exec 4<>"$W/report"`,
     then `read -r line <&4`), which waits as long as nobody writes.

Those two rules read a suite's own shell and nothing else: a program handed the path, a script in
another file and text a child shell runs open a pipe unseen. So what bounds those is not a reading
of them but the pipe's keeper (claude-config#5036): lib/fifo-gate.sh puts one on every pipe it
makes, and it ends every wait at the pipe by the hang ceiling, whoever waits. What this scan does
for that is keep every pipe inside the helper:
  3. The word that makes a pipe, anywhere in a shell or Python file (by its extension, or by its
     first line where it has none) other than the helper's own files (HELPER below): as a command,
     in a comment, inside quotes, in a heredoc. No reading of the shell is involved, so there is
     no shape of use to miss. A pipe that has to be made without the helper is named in the list
     below, and passes only on a line that names it.
  4. `--unheld`, the helper's option for a pipe whose opens wait as a plain pipe's do until the
     keeper's limit, on any line the list does not name it for.

THE LIST, lib/fifo-gate-exceptions.tsv beside this file (--list names another): one pipe to a line,
`<kind><TAB><file><TAB><pipe><TAB><reason>`, where kind is raw (made without the helper) or unheld,
file is the path from --root, and pipe is what the line that makes the pipe hands the make: the
path's last part, or the whole argument as written (`$LEDGER`, `pipe + "." + end`). An entry answers
for that path and nothing else on the line, so its name in a comment, in a message or beside
another pipe excuses nothing, and a line that makes two pipes needs both named. For an unheld pipe
the paths are every argument after the option; for a raw one, the first argument of a call written
with parentheses or each path of a shell command. A line that holds the word with no path handed to
it (an assignment that keeps or replaces the call) passes only where an entry is a whole name in
the line's code, dots included, so `listdir` does not answer for `os.listdir`; a name in a comment
or inside quotes is not in the code. A line that gives the word or the option itself as its pipe is
no entry, since it would name every such line of the file. A line of the list that is not an entry
is a finding. So is an entry whose file is not there or has no line naming its pipe any longer, so
the list cannot outlive what it excuses.

WHAT IT CANNOT SEE, said so it is not taken for coverage (L400, L564): the word put together from
parts, as the suite testing this scan does to write its probes; a pipe made another way (os.mknod,
a program that makes one); a file that is neither shell nor Python (the mods' TypeScript). For rules
1 and 2: a pipe made in one file and opened in another is not matched across them, a pipe opened by
a program is not a redirection, and a process the suite starts in the background and then waits for
with no limit is not followed. The keeper bounds what those three leave.

Reads the paths to judge, relative to --root, one per line on stdin. Prints `<path>:<line>: <what>`
for each finding and exits 1 when there is any, 2 when a listed suite or the list could not be read
(a heredoc the shared reader cannot vouch for counts as not read, named on stderr), 0 when there is
none.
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
BARE = re.compile(r'\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))')
# The helper's own files, the one place the word that makes a pipe stands with no entry in the list.
HELPER = frozenset(('payload/hooks/lib/fifo-gate.sh', 'payload/hooks/lib/fifo-gate-keeper.py',
                    'payload/hooks/lib/fifo-gate-scan.py'))
SCRIPT = re.compile(r'\.(sh|bash|zsh|py)$')
SHEBANG = re.compile(r'#!.*\b(sh|bash|zsh|python[0-9.]*)\b')
MAKES = 'mkfifo'
UNHELD = '--unheld'
STRING = re.compile(r'''"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)\'''')
NAME = re.compile(r'[A-Za-z_][A-Za-z0-9_.]*')
KINDS = {
    'raw': (MAKES, 'the word that makes a pipe, outside lib/fifo-gate.sh, where nothing ends a wait at the pipe; '
                   'make it with fifo_gate_make, or name the pipe in %s with its reason (a comment and '
                   'quoted text count, so say it another way there)'),
    'unheld': (UNHELD, 'an unheld pipe that %s does not name with its reason'),
}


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
    pats, bare = [], []
    for n, line, kind in rows:
        if kind == 'heredoc':
            continue
        for m in MAKER.finditer(line):
            for w in WORD.findall(m.group(1)):
                if w.startswith('-') or REDIR_WORD.match(w):
                    continue
                p = pattern_of(w)
                b = BARE.fullmatch(unquote(w))
                if p is not None:
                    pats.append((n, p))
                elif b:
                    bare.append([b.group(1) or b.group(2), n, None])
    if not pats and not bare:
        return []
    # A pipe made from a variable alone stands until the next line that removes that variable's
    # path with rm. The line that makes it may remove the one before it first, so only a later line
    # ends it.
    for window in bare:
        gone = re.compile(r'(?:^|[\s;&|({])rm\s[^;&|]*\$\{?' + window[0] + r'\}?(?![A-Za-z0-9_])')
        window[2] = next((n for n, line, kind in rows if kind == 'code' and n > window[1] and gone.search(line)), None)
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
        if bool(name) and aliases.get(name, n + 1) <= n:
            return True
        b = BARE.fullmatch(unquote(target))
        alone = (b.group(1) or b.group(2)) if b else ''
        return any(v == alone and at <= n and (end is None or n < end) for v, at, end in bare)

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


def read_list(path):
    """The list's entries, and the numbers of its lines that are not one."""
    entries, bad = [], []
    with open(path, encoding='utf-8', errors='replace') as fh:
        for n, line in enumerate(fh.read().split('\n'), 1):
            if not line.strip() or line.lstrip().startswith('#'):
                continue
            parts = [p.strip() for p in line.split('\t')]
            # The word or the option given as the pipe would name every such line of the file.
            if len(parts) != 4 or parts[0] not in KINDS or not all(parts) or parts[2] in (MAKES, UNHELD):
                bad.append(n)
                continue
            entries.append({'n': n, 'kind': parts[0], 'file': parts[1], 'pipe': parts[2], 'used': False})
    return entries, bad


def shell_args(rest):
    """The words a shell command is handed, read from the text after it: each without its quotes,
    up to the first operator, redirection or comment outside quotes."""
    out, word, quote, started = [], '', '', False
    for ch in rest:
        if quote:
            if ch == quote:
                quote = ''
            else:
                word += ch
        elif ch in '"\'':
            quote, started = ch, True
        elif ch in ' \t':
            if started:
                out.append(word)
            word, started = '', False
        elif ch in ';&|)' or (ch == '#' and not started):
            break
        elif ch in '<>':
            # The digit before a redirection is its descriptor, not a word handed to the command.
            if word.isdigit():
                started = False
            break
        else:
            word, started = word + ch, True
    else:
        # A quote left open is text this reading cannot vouch for, so its word is not one.
        if quote:
            started = False
    if started:
        out.append(word)
    return out


def call_args(rest):
    """The arguments of a call written with parentheses, read from the text after the one that
    opens it: each top level argument's own text, up to the one that closes it or the line's end."""
    args, cur, depth, quote, escaped = [], '', 0, '', False
    for ch in rest:
        if quote:
            cur += ch
            if escaped:
                escaped = False
            elif ch == '\\':
                escaped = True
            elif ch == quote:
                quote = ''
        elif ch in '"\'':
            quote, cur = ch, cur + ch
        elif ch in '([{':
            depth, cur = depth + 1, cur + ch
        elif ch in ')]}':
            if depth == 0:
                break
            depth, cur = depth - 1, cur + ch
        elif ch == ',' and depth == 0:
            args.append(cur)
            cur = ''
        else:
            cur += ch
    args.append(cur)
    return [' '.join(a.split()) for a in args if a.strip()]


def names_of(arg, call):
    """What a made path may be listed as: its whole argument, or the last part of the path."""
    if not call:
        return {arg, arg.rstrip('/').rsplit('/', 1)[-1]} - {''}
    texts = [a or b for a, b in STRING.findall(arg)]
    return {arg} | ({texts[-1], texts[-1].rstrip('/').rsplit('/', 1)[-1]} - {''} if texts else set())


def code_names(line):
    """The names in a line's code: what stands in a comment or inside quotes is not one."""
    code, quote = '', ''
    for i, ch in enumerate(line):
        if quote:
            quote = '' if ch == quote else quote
            code += ' '
        elif ch in '"\'':
            quote, code = ch, code + ' '
        elif ch == '#' and (i == 0 or line[i - 1] in ' \t'):
            break
        else:
            code += ch
    return set(NAME.findall(code))


def made_by(line, kind):
    """What one line makes, for the list to name. The first answer is a list with one entry per
    place the line hands the option or the word a path: the ways each of those paths may be
    listed. The second is whether the line also holds the word with no path handed to it (an
    assignment, a comment), which only a name in the line's code can answer for."""
    token, groups, loose = KINDS[kind][0], [], False
    at = line.find(token)
    while at != -1:
        rest = line[at + len(token):]
        before = line[at - 1] if at else ''
        if kind == 'unheld':
            python = re.match(r'["\']\s*,', rest)
            paths = call_args(rest[python.end():]) if python else shell_args(rest)
            groups.append([names_of(p, bool(python)) for p in paths])
        elif rest[:1] == '(' and call_args(rest[1:]):
            groups.append([names_of(call_args(rest[1:])[0], True)])
        elif rest[:1] in (' ', '\t') and not (before.isalnum() or before in ('_', '.', '-')):
            paths, skip = [], False
            for w in shell_args(rest):
                if skip or w.startswith('-'):
                    skip = (w == '-m')
                    continue
                paths.append(names_of(w, False))
            if paths:
                groups.append(paths)
            else:
                loose = True
        else:
            loose = True
        at = line.find(token, at + len(token))
    return groups, loose


def words(rel, text, entries, list_name):
    """Each line of a file that makes a pipe outside the helper, or makes one unheld, and that the
    list's entries for that file do not name in full: every path the line makes, and the line
    itself where it holds the word with no path."""
    found, mine = [], [e for e in entries if e['file'] == rel]
    for n, line in enumerate(text.split('\n'), 1):
        for kind, (token, what) in sorted(KINDS.items()):
            if token not in line:
                continue
            listed = [e for e in mine if e['kind'] == kind]
            groups, loose = made_by(line, kind)
            named, whole = [], bool(groups) or loose
            for paths in groups:
                whole = whole and bool(paths)
                for names in paths:
                    by = [e for e in listed if e['pipe'] in names]
                    named, whole = named + by, whole and bool(by)
            if loose:
                by = [e for e in listed if e['pipe'] in code_names(line)]
                named, whole = named + by, whole and bool(by)
            if not whole:
                found.append((n, '%s: %s' % (what % list_name, line.strip())))
                continue
            for e in named:
                e['used'] = True
    return found


def is_script(root, rel):
    """Whether a file with no extension starts as a shell or Python script does."""
    try:
        with open(os.path.join(root, rel), 'rb') as fh:
            return bool(SHEBANG.match(fh.readline(200).decode('utf-8', 'replace')))
    except OSError:
        return False


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    ap.add_argument('--list', default=os.path.join(here, 'fifo-gate-exceptions.tsv'))
    args = ap.parse_args()
    any_found, unread, judged = False, False, set()
    list_name = os.path.relpath(os.path.abspath(args.list), os.path.abspath(args.root))
    if list_name.startswith('..'):
        list_name = args.list
    try:
        entries, bad = read_list(args.list)
    except OSError as e:
        print('%s: the list of pipes made without the helper could not be read, so nothing was judged (%s)' % (list_name, e), file=sys.stderr)
        return 2
    for n in bad:
        any_found = True
        print('%s:%d: is not an entry (a kind, raw or unheld, then the file, the pipe and the reason, a tab between each), so it passes nothing' % (list_name, n))
    for rel in io.TextIOWrapper(sys.stdin.buffer, encoding='utf-8', errors='replace').read().split('\n'):
        rel = rel.strip()
        suite = bool(rel) and bool(JUDGED.search(rel))
        named = suite or bool(SCRIPT.search(rel))
        if not rel or not (named or ('.' not in os.path.basename(rel) and is_script(args.root, rel))):
            continue
        try:
            with open(os.path.join(args.root, rel), encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError as e:
            print('%s: could not be read, so it was not judged (%s)' % (rel, e), file=sys.stderr)
            unread = True
            continue
        judged.add(rel)
        if rel not in HELPER:
            for n, t in words(rel, text, entries, list_name):
                any_found = True
                print('%s:%d: %s' % (rel, n, t))
        if not suite:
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
    # An entry that excuses nothing any longer is taken out rather than left to excuse the next
    # pipe given that name. One whose file was not among those read is left unjudged.
    for e in entries:
        if not e['used'] and (e['file'] in judged or not os.path.exists(os.path.join(args.root, e['file']))):
            any_found = True
            print('%s:%d: names a pipe (%s in %s) that no line there makes any longer; take the entry out' % (list_name, e['n'], e['pipe'], e['file']))
    if any_found:
        return 1
    return 2 if unread else 0


if __name__ == '__main__':
    sys.exit(main())
