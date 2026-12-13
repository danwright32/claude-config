#!/usr/bin/env python3
"""Hooks whose first filter over the whole payload is a glob with two working stars (claude-config#4570).

A hook reads its payload whole (`payload="$(cat)"`) and most calls leave at its first filter, so that
filter runs on every call, on payloads that reach megabytes. A glob such as `*review*branch*` holds two
stars each followed by more pattern: bash tries the second star again from every place the first part
matches, and a payload naming the first word many times with no second word after it costs time in the
square of its size. One regular expression anchored with ^.* reads it once (NAMES_GH_PR in
review-before-pr-gate.sh, the filter in review-after-pr-nudge.sh).

WHAT IS JUDGED. A file is a hook here when a line at the file's own level (column 0) reads stdin whole
into a variable (`NAME="$(cat)"`, `NAME=$(cat)`, `NAME="$(cat 2>/dev/null || true)"` or
`NAME="$(ps_read_payload)"`), the first such line being the one that counts. Its first filter is the
first `case` or `[[ ... == ... ]]` (or `!=`) over that variable at the hook's own level (column 0, not
a function definition), which every call passes through, together with every such test between the
read and it, so a filter a one line function just above it holds is judged with it. A hook with no
such statement at its own level, whose every test of the payload sits in a branch or a function some
calls never reach, is not judged.

WHAT IS REPORTED. A pattern alternative holding two or more unquoted stars, outside a bracket
expression, that are each followed by more pattern: `*a*b*` and `*a*b` are, `*a*`, `*'a*b'*` and
`*[*]x*` are not.

WHAT IT DOES NOT SEE. A first filter written as a regular expression, one that calls a function
defined elsewhere or in a library, and a pattern held in a variable are not judged.

Usage: the files to read, relative to --root, one per line on stdin. Prints `path:line: pattern` for
each finding, a listed file it could not read among them, and exits 1 when any is found and 0 when
none is. With --judged it prints `path:line` for each filter statement it read in place of the
findings, so a caller can tell a clean tree from an unread one; a listed file it could not read is
still printed, and makes it exit 1.
"""
import argparse
import os
import re
import sys

# stdin read whole, by cat with no file named, or by lib/push-scope.sh's ps_read_payload.
READ = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*)="?\$\((?:cat(?:\s+-)?(?:\s+2>\s*/dev/null)?(?:\s*\|\|\s*true)?'
                  r'|ps_read_payload)\)"?\s*(?:#.*)?$')


FUNCTION = re.compile(r'^(?:function\s+)?[A-Za-z_][A-Za-z0-9_-]*\s*\(\s*\)')


def subject_res(var):
    v = r'"?\$(?:\{%s\}|%s(?![A-Za-z0-9_]))"?' % (var, var)
    case = re.compile(r'(?:^\s*|[;&|{(!]\s*|\b(?:then|do|else)\s+)case\s+%s\s+in(?![A-Za-z0-9_])' % v)
    test = re.compile(r'\[\[\s+(?:!\s+)?%s\s+(?:==|!=|=)\s+(.*?)\s+\]\]' % v)
    return case, test


def skip_quoted(text, i):
    """Index just past the quoted span opening at text[i]."""
    n = len(text)
    if text[i] == "'":
        e = text.find("'", i + 1)
        return n if e < 0 else e + 1
    j = i + 1
    while j < n and text[j] != '"':
        j += 2 if text[j] == '\\' else 1
    return j + 1


def working_stars(pattern):
    """How many unquoted stars outside a bracket expression have more pattern after them."""
    i, n, count, pending = 0, len(pattern), 0, False
    while i < n:
        c = pattern[i]
        if c == '*':
            pending = True  # a run of stars is one star
            i += 1
            continue
        if c in "'\"":
            e = skip_quoted(pattern, i)
            if e - i > 2 and pending:  # an empty quote matches nothing
                count, pending = count + 1, False
            i = e
            continue
        if pending:
            count, pending = count + 1, False
        if c == '\\':
            i += 2
        elif c == '[':
            j = i + 1
            if j < n and pattern[j] in '!^':
                j += 1
            if j < n and pattern[j] == ']':
                j += 1
            e = pattern.find(']', j)
            i = n if e < 0 else e + 1
        else:
            i += 1
    return count


def alternatives(text):
    """A case arm's pattern list split on unquoted |."""
    alts, start, i, n = [], 0, 0, len(text)
    while i < n:
        c = text[i]
        if c == '\\':
            i += 2
        elif c in "'\"":
            i = skip_quoted(text, i)
        elif c == '[':
            e = text.find(']', i + 2)
            i = i + 1 if e < 0 else e + 1
        elif c == '|':
            alts.append(text[start:i].strip())
            i += 1
            start = i
        else:
            i += 1
    alts.append(text[start:].strip())
    return [a for a in alts if a]


def is_word(text, i, word):
    n = len(text)
    if not text.startswith(word, i):
        return False
    before = text[i - 1] if i else ' '
    after = text[i + len(word)] if i + len(word) < n else ' '
    return not (before.isalnum() or before == '_') and not (after.isalnum() or after == '_')


def case_arms(lines, start, var_case):
    """The arms of the case opened on lines[start], as (line number, pattern list), and the index
    of the line holding its esac."""
    text = '\n'.join(lines[start:])
    n = len(text)
    i = var_case.search(text).end()
    line_of = lambda k: start + text.count('\n', 0, k)
    arms, depth, at_arm = [], 0, True
    while i < n:
        if at_arm:
            while i < n and text[i] in ' \t\n':
                i += 1
            if i >= n:
                break
            if is_word(text, i, 'esac'):
                return arms, line_of(i)
            if text[i] == '#':
                e = text.find('\n', i)
                i = n if e < 0 else e
                continue
            if text[i] == '(':
                i += 1
            k = i
            while k < n and text[k] != ')':
                if text[k] == '\\':
                    k += 2
                elif text[k] in "'\"":
                    k = skip_quoted(text, k)
                elif text[k] == '[':
                    e = text.find(']', k + 2)
                    k = k + 1 if e < 0 or '\n' in text[k:e] else e + 1
                else:
                    k += 1
            arms.append((line_of(i) + 1, text[i:k]))
            i, at_arm = k + 1, False
            continue
        c = text[i]
        if c == '\\':
            i += 2
        elif c in "'\"":
            i = skip_quoted(text, i)
        elif c == '#' and text[i - 1] in ' \t\n;':
            e = text.find('\n', i)
            i = n if e < 0 else e
        elif is_word(text, i, 'case'):
            depth += 1
            i += 4
        elif is_word(text, i, 'esac'):
            if not depth:
                return arms, line_of(i)
            depth -= 1
            i += 4
        elif c == ';' and not depth and text.startswith(';;', i):
            i += 3 if text.startswith(';;&', i) else 2
            at_arm = True
        elif c == ';' and not depth and text.startswith(';&', i):
            i += 2
            at_arm = True
        else:
            i += 1
    return arms, len(lines) - 1


def judge(path, text):
    """(findings, judged) for one file."""
    lines = text.split('\n')
    var, read_at = None, 0
    for idx, line in enumerate(lines):
        m = READ.match(line)
        if m:
            var, read_at = m.group(1), idx
            break
    if var is None:
        return [], []
    var_case, var_test = subject_res(var)
    found, judged = [], []
    idx = read_at + 1
    while idx < len(lines):
        line = lines[idx]
        if line.lstrip().startswith('#'):
            idx += 1
            continue
        on_case = var_case.search(line)
        tests = list(var_test.finditer(line))
        if not on_case and not tests:
            idx += 1
            continue
        stmt = (idx + 1, [(idx + 1, t.group(1)) for t in tests])
        end = idx
        if on_case:
            arms, end = case_arms(lines, idx, var_case)
            for at, pats in arms:
                for alt in alternatives(pats):
                    stmt[1].append((at, alt))
        judged.append(stmt)
        if line[:1] not in (' ', '\t') and not FUNCTION.match(line):
            break
        idx = end + 1
    else:
        # No filter at the hook's own level: every test of the payload sits in a branch or a
        # function some calls never reach, so none is the filter every call passes.
        return [], []
    for _, pats in judged:
        for at, pat in pats:
            if working_stars(pat) >= 2:
                found.append('%s:%d: %s' % (path, at, pat))
    return found, ['%s:%d' % (path, s[0]) for s in judged]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    ap.add_argument('--judged', action='store_true')
    args = ap.parse_args()
    found, unread = [], []
    for rel in sys.stdin.buffer.read().decode('utf-8', 'replace').split('\n'):
        rel = rel.strip()
        if not rel.endswith('.sh') or os.path.basename(rel).startswith('test-'):
            continue
        try:
            with open(os.path.join(args.root, rel), encoding='utf-8', errors='replace') as fh:
                text = fh.read()
        except OSError as e:
            # A hook it cannot read is not a clean one, in either mode.
            unread.append('%s:0: could not be read (%s), so its first filter was not judged' % (rel, e.strerror or e))
            continue
        findings, judged = judge(rel, text)
        if args.judged:
            print('\n'.join(judged)) if judged else None
        found.extend(findings)
    shown = unread if args.judged else found + unread
    for f in shown:
        print(f)
    return 1 if shown else 0


if __name__ == '__main__':
    sys.exit(main())
