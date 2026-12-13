#!/usr/bin/env python3
"""clock-mix.py: find a shell suite that makes the same call twice in one case, once on a pinned
clock and once on the real one (claude-config#4987).

Usage:
  clock-mix.py --root <repo> < <paths>

<paths> is one path per line, relative to <repo> (the suite lists them with
payload/hooks/lib/repo-files.sh). Only shell suites, files named test-*.sh, are read.

The shape: a case runs a helper with a clock setting pinned (GH_ALLOWANCE_NOW=1796938000) and then
runs it again with no clock set, so the second run reads the real clock against what the first
wrote at the pinned one. It passes while the real date is within a day of the pin and fails from
the day it is not, with no commit to blame (#4985).

A finding is a call made in one case (a paragraph: lines with no blank line between them) both with
a clock setting pinned and without it, where:
  - the setting is an assignment in front of the call with NOW, CLOCK or TODAY as one whole part of
    its name, alone or between underscores;
  - its value is a FIXED moment: digits, arithmetic on fixed values, a date parsed from literal text
    (jq fromdateiso8601, date -d), or a variable every assignment of which in the file is one of
    those. A value read from the real clock (date +%s, time.time, a file's mtime) moves with it, so
    a call pinned to one is not a pin, and a value this cannot resolve is not judged;
  - the other call is the same text after its assignments, its output redirects left out, with that
    setting absent;
  - the setting is not assigned for the whole file on a line of its own, and the call is not a
    function of this file whose own body names the setting, since either way the call carries it.

Comment lines are skipped. Prints `<path>:<line>: <message>` for each finding, and on stderr how
many suites it read. Exit 0 with none, 1 with any, 2 when it cannot run.
"""
import argparse
import os
import re
import sys

# A clock setting has NOW, CLOCK or TODAY as one whole part of its name: alone, or between
# underscores (GH_ALLOWANCE_NOW, CLOCK_AT), never inside a word (UNKNOWN).
SEAM = re.compile(r'^(?:[A-Z][A-Z0-9]*_(?:[A-Z0-9]+_)*)?(NOW|CLOCK|TODAY)(?:_[A-Z0-9]+)*$')
NAME = re.compile(r'[A-Za-z_][A-Za-z0-9_]*')
WHOLE_LINE_ASSIGN = re.compile(
    r'^\s*(?:export\s+|local\s+|readonly\s+|declare\s+(?:-[a-zA-Z]+\s+)*)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$')
FUNC_DEF = re.compile(r'^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_-]*)\s*\(\s*\)\s*\{?')
# Words in front of a command that are not the command.
KEYWORDS = {'if', 'then', 'do', 'else', 'elif', 'while', 'until', '!', 'time', 'env', 'exec'}
# A date read with a date argument parses that argument; every other date reads the clock.
DATE_PARSES = re.compile(r'(?:^|[\s(`])date\b[^)`]*?(?:\s-d\b|\s--date\b|\s-r\b|\s-j\b)')
REAL_CLOCK = re.compile(
    r'(?:^|[\s(`|;])date\b|time\.time|datetime\.now|Date\.now|new Date\(\)'
    r'|getmtime|st_mtime|EPOCHSECONDS|EPOCHREALTIME|%\(%s\)T|(?:^|[\s(`])stat\b|\bnow\b\s*[|)]')


def skip_double(s, i):
    """From just inside a double quote to just past its close."""
    n = len(s)
    while i < n:
        c = s[i]
        if c == '\\':
            i += 2
            continue
        if c == '"':
            return i + 1
        if c == '$' and i + 1 < n and s[i + 1] in '({':
            i = skip_group(s, i + 1)
            continue
        if c == '`':
            j = s.find('`', i + 1)
            i = n if j < 0 else j + 1
            continue
        i += 1
    return n


def skip_group(s, i):
    """From an opening ( or { to just past the one that closes it."""
    opener = s[i]
    closer = ')' if opener == '(' else '}'
    depth = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == '\\':
            i += 2
            continue
        if c == "'" and opener == '(':
            j = s.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '"':
            i = skip_double(s, i + 1)
            continue
        if c == opener:
            depth += 1
        elif c == closer:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


def read_word(s, i):
    """The end of the shell word starting at s[i]: quotes, $( ), $(( )), ${ } and backticks kept whole."""
    n = len(s)
    while i < n:
        c = s[i]
        if c in ' \t;&|<>()':
            return i
        if c == '\\':
            i += 2
            continue
        if c == "'":
            j = s.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '"':
            i = skip_double(s, i + 1)
            continue
        if c == '`':
            j = s.find('`', i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '$' and i + 1 < n and s[i + 1] in '({':
            i = skip_group(s, i + 1)
            continue
        i += 1
    return i


def is_substitution(s, i):
    """True at a $( that opens a command substitution, not $(( arithmetic."""
    return s.startswith('$(', i) and not s.startswith('$((', i)


def commands(s):
    """Every simple command in one line of shell, those inside $( ) and backticks included."""
    out = []
    start = 0
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == '\\':
            i += 2
            continue
        if c == "'":
            j = s.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '"':
            j = i + 1
            while j < n and s[j] != '"':
                if s[j] == '\\':
                    j += 2
                elif is_substitution(s, j):
                    end = skip_group(s, j + 1)
                    out.extend(commands(s[j + 2:end - 1]))
                    j = end
                elif s[j] == '$' and j + 1 < n and s[j + 1] in '({':
                    j = skip_group(s, j + 1)
                elif s[j] == '`':
                    k = s.find('`', j + 1)
                    k = n if k < 0 else k
                    out.extend(commands(s[j + 1:k]))
                    j = k + 1
                else:
                    j += 1
            i = j + 1
            continue
        if is_substitution(s, i):
            end = skip_group(s, i + 1)
            out.extend(commands(s[i + 2:end - 1]))
            i = end
            continue
        if c == '$' and i + 1 < n and s[i + 1] in '({':
            i = skip_group(s, i + 1)
            continue
        if c == '`':
            j = s.find('`', i + 1)
            j = n if j < 0 else j
            out.extend(commands(s[i + 1:j]))
            i = j + 1
            continue
        # A redirect to or closing a descriptor (2>&1, >&2, <&-) or of both streams (&>) is part of
        # its call, not the end of it.
        if c == '&' and ((i > 0 and s[i - 1] in '<>' and i + 1 < n and (s[i + 1].isdigit() or s[i + 1] == '-'))
                         or (i + 1 < n and s[i + 1] == '>')):
            i += 1
            continue
        if c in ';&|(){}':
            out.append(s[start:i])
            start = i + 1
            i += 1
            continue
        if c == '#' and (i == 0 or s[i - 1] in ' \t'):
            out.append(s[start:i])
            start = n
            break
        i += 1
    if start < n:
        out.append(s[start:])
    return [t.strip() for t in out if t.strip()]


def split_call(cmd):
    """(the assignments in front of the call as {name: value}, the call's text after them)."""
    assigns = {}
    i = 0
    n = len(cmd)
    while i < n:
        while i < n and cmd[i] in ' \t':
            i += 1
        m = NAME.match(cmd, i)
        if m and m.end() < n and cmd[m.end()] == '=':
            end = read_word(cmd, m.end() + 1)
            assigns[m.group(0)] = cmd[m.end() + 1:end]
            i = end
            continue
        end = read_word(cmd, i)
        if end > i and cmd[i:end] in KEYWORDS:
            i = end
            continue
        break
    return assigns, cmd[i:].strip()


# A redirect at the start of a word: an optional descriptor, then the operator.
REDIRECT = re.compile(r'(?:[0-9]+)?(?:<<<|<<-|<<|>>|>&|<&|>\||<>|>|<)|&>>?')


def without_redirects(call):
    """The call's words with each output redirect and its target left out: where a call's output goes
    is not which call it is, so `price >/dev/null` and `price` are the same call. A redirect of input
    stays, since what a call reads is part of which call it is: `hook < "$A"` is not `hook < "$B"`."""
    words = []
    i = 0
    n = len(call)
    while i < n:
        if call[i] in ' \t':
            i += 1
            continue
        m = REDIRECT.match(call, i)
        if m and not m.group(0).lstrip('0123456789').startswith('<'):
            i = m.end()
            while i < n and call[i] in ' \t':
                i += 1
            i = max(read_word(call, i), i)
            continue
        if m:
            j = m.end()
            while j < n and call[j] in ' \t':
                j += 1
            end = max(read_word(call, j), j)
            words.append(m.group(0) + ' ' + call[j:end])
            i = end
            continue
        end = read_word(call, i)
        if end == i:
            end = i + 1
        words.append(call[i:end])
        i = end
    return ' '.join(words)


def unquote(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'':
        return v[1:-1]
    return v


def is_fixed(value, values, depth=0):
    """True when value names a fixed moment, resolved through the file's assignments."""
    v = unquote(value)
    if depth > 10 or not v:
        return False
    if re.fullmatch(r'[0-9]+', v):
        return True
    if REAL_CLOCK.search(DATE_PARSES.sub(' parsed', v)):
        return False
    refs = re.findall(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)', v)
    if v.startswith('$((') and v.endswith('))'):
        refs += re.findall(r'(?<![$\w{])([A-Za-z_][A-Za-z0-9_]*)', v[3:-2])
    elif v.startswith('$(') and (DATE_PARSES.search(v) or 'fromdateiso8601' in v):
        pass
    elif not re.fullmatch(r'\$\{?[A-Za-z_][A-Za-z0-9_]*\}?', v):
        return False
    for r in refs:
        if r not in values:
            return False
        if not all(is_fixed(a, values, depth + 1) for a in values[r]):
            return False
    return True


def logical_lines(text):
    """(first line number, text) for each line, a line ending in a backslash joined to the next."""
    out = []
    held, first = None, 0
    for no, line in enumerate(text.split('\n'), 1):
        if held is None:
            held, first = line, no
        else:
            held = held[:-1] + ' ' + line.lstrip()
        if held.endswith('\\') and not held.lstrip().startswith('#'):
            continue
        out.append((first, held))
        held = None
    if held is not None:
        out.append((first, held))
    return out


def scan_text(path, text):
    numbered = logical_lines(text)
    lines = [line for _, line in numbered]
    values = {}
    whole_file = set()
    bodies = {}
    open_func = None
    for line in lines:
        if line.lstrip().startswith('#'):
            continue
        m = WHOLE_LINE_ASSIGN.match(line)
        if m:
            name, rest = m.group(1), m.group(2)
            end = read_word(rest, 0)
            tail = rest[end:].strip()
            if not tail or tail[0] in '#;':
                values.setdefault(name, []).append(rest[:end])
                if SEAM.match(name):
                    whole_file.add(name)
        m = re.match(r'^\s*export\s+([A-Z][A-Z0-9_ ]*)\s*$', line)
        if m:
            whole_file.update(x for x in m.group(1).split() if SEAM.match(x))
        m = FUNC_DEF.match(line)
        if m:
            bodies[m.group(1)] = line
            open_func = None if line.rstrip().endswith('}') else m.group(1)
            continue
        if open_func:
            bodies[open_func] += '\n' + line
            if line.startswith('}'):
                open_func = None
    case = 0
    groups = {}
    for no, line in numbered:
        if not line.strip():
            case += 1
            continue
        if line.lstrip().startswith('#') or FUNC_DEF.match(line):
            continue
        for cmd in commands(line):
            assigns, call = split_call(cmd)
            call = re.sub(r'\s+', ' ', call)
            same = without_redirects(call)
            if not same:
                continue
            groups.setdefault((case, same), []).append((no, assigns, call))
    findings = []
    for (_, same), group in groups.items():
        body = bodies.get(same.split()[0], '')
        pinned = {}
        for no, assigns, _call in group:
            for name, value in assigns.items():
                if SEAM.match(name) and name not in whole_file and name not in body \
                        and name not in pinned and is_fixed(value, values):
                    pinned[name] = (no, value)
        for name, (at, value) in sorted(pinned.items()):
            for no, assigns, call in group:
                if name not in assigns:
                    findings.append((no, f'`{call}` runs on the real clock, and line {at} makes the same call with '
                                         f'{name}={value} in the same case. Once the real date moves off the pin the '
                                         f'two disagree (#4985), so set {name} here too.'))
    return [f'{path}:{no}: {msg}' for no, msg in sorted(findings)]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    args = ap.parse_args()
    if not os.path.isdir(args.root):
        print(f'clock-mix: {args.root} is not a folder, so nothing was read', file=sys.stderr)
        return 2
    out = []
    read = 0
    for rel in sys.stdin.read().split('\n'):
        rel = rel.strip()
        if not rel or not re.search(r'(^|/)test-[^/]*\.sh$', rel):
            continue
        path = os.path.join(args.root, rel)
        if not os.path.isfile(path):
            continue
        try:
            with open(path, encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError as e:
            print(f'clock-mix: {rel} could not be read ({e.strerror}), so the scan cannot vouch for it',
                  file=sys.stderr)
            return 2
        out.extend(scan_text(rel, text))
        read += 1
    print(f'clock-mix: read {read} shell suite(s)', file=sys.stderr)
    for line in out:
        print(line)
    return 1 if out else 0


if __name__ == '__main__':
    sys.exit(main())
