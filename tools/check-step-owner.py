#!/usr/bin/env python3
"""check-step-owner.py: every surface that asks a session to pin a step reads the step owner helper (#4593).

    python3 tools/check-step-owner.py <payload dir>

A step belongs to the one open session whose manual steps card holds it, and mod-kit's
hooks/stepowner.ts is the one reader of which session that is. A surface that asks a session to put a
step on the card without reading it asks sessions the step does not belong to. A surface asks when a
line of code, not a comment, names the steps tool: its full name, "the steps tool" or "the manual
steps tool". A mod's name for it counts as well where the code puts it together, in a template, with
+ or in an element's text, from constants of the same file or of a file it imports.

Judged per mod: a mod whose hooks (its copies of mod-kit's files aside) hold such a line must read
the helper, which takes all three of: a hooks file importing a value from it (a type alone reads
nothing), a line calling a name so imported, and the helper's file where the import finds it (its
copy at hooks/mod-kit/stepowner.ts, or mod-kit's own hooks/stepowner.ts). A shell or python hook cannot read the record at all, so one
holding such a line is refused outright; its ask belongs in a mod.

Exit codes: 0 every surface that asks reads the helper (the count is printed, so a scan that matched
nothing is seen as such, and so is each line naming a tool by a value set only as the code runs,
which is not judged); 1 a surface asks without it, each named with its file and line; 2 the payload
has no mods folder to read, or a file in it could not be read, or a folder could not be listed, or a
tool's name is put together from a constant whose text cannot be read, each named with its line.
"""
import errno
import os
import re
import stat
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'lib'))
import ts_texts

FULL_NAME = 'mcp__manual-steps__steps'
UNTOLD = f'[{ts_texts.UNREAD}{ts_texts.RUNTIME}]'
SPELT = rf'[\w\-{ts_texts.UNREAD}{ts_texts.RUNTIME}]'
PARTLY_READ = re.compile(rf'(?<!{SPELT}){SPELT}*{UNTOLD}{SPELT}*')
CALLED_A_TOOL = re.compile(r"""[`'"*]{0,3} tool\b""", re.I)

ASK = re.compile(r"mcp__manual-steps__steps\b(?!_done)|\bthe (?:manual )?steps tool\b|\bmanual steps tool\b", re.I)
# An import from the helper, the names it brings in, and whether it brings in types alone.
IMPORT = re.compile(r"""import\s+(type\s+)?\{([^}]*)\}\s*from\s*['"`](?:\.{1,2}/)*(?:mod-kit/)?stepowner(?:\.ts)?['"`]""", re.S)
SOURCES = ('.ts', '.tsx')


def read(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            return f.read()
    except OSError as err:
        print(f'check-step-owner: {path} could not be read ({err}), so whether it asks for a card cannot be told. Nothing was passed.')
        sys.exit(2)


def could_name_the_tool(value):
    for m in PARTLY_READ.finditer(value):
        known = re.split(f'{UNTOLD}+', m.group())
        spelled = re.compile(r'[\w-]*'.join(re.escape(part) for part in known), re.I)
        if any('__' in part for part in known) and spelled.fullmatch(FULL_NAME):
            yield m
        elif CALLED_A_TOOL.match(value, m.end()) and (spelled.fullmatch(FULL_NAME) or spelled.fullmatch('steps')):
            yield m


def put_together(source):
    asks, untold, unjudged = set(), {}, {}
    for pieces in source.texts():
        starts, length = [], 0
        for piece in pieces:
            starts.append(length)
            length += len(piece.text)

        def piece_at(i):
            return max((at, n) for n, at in enumerate(starts) if at <= i and pieces[n].text)

        def line_at(i):
            at, n = piece_at(i)
            return source.line_of(pieces[n].at + (0 if pieces[n].source else i - at))

        value = ts_texts.value_of(pieces)
        asks.update(line_at(m.start()) for m in ASK.finditer(value))
        for m in could_name_the_tool(value):
            is_constant = ts_texts.UNREAD in m.group()
            i = value.index(ts_texts.UNREAD if is_constant else ts_texts.RUNTIME, m.start())
            named = ' '.join((pieces[piece_at(i)[1]].source or '').split())
            (untold if is_constant else unjudged).setdefault(line_at(i), named)
    return asks, untold, unjudged


def code_lines(path, hash_comments=False):
    """(line number, text) for each line of `path` that is not wholly a comment."""
    out = []
    in_block = False
    for n, line in enumerate(read(path).split('\n'), 1):
        s = line.strip()
        if hash_comments:
            if s.startswith('#'):
                continue
            out.append((n, line))
            continue
        if in_block:
            if '*/' in s:
                in_block = False
            continue
        if s.startswith('/*'):
            in_block = '*/' not in s
            continue
        if s.startswith('//') or s.startswith('*'):
            continue
        out.append((n, line))
    return out


def imported_values(text):
    """The names a file imports from the helper as values: a type imports nothing that runs."""
    names = []
    for m in IMPORT.finditer(text):
        if m.group(1):
            continue
        for part in m.group(2).split(','):
            part = part.strip()
            if not part or part.startswith('type '):
                continue
            names.append(part.split(' as ')[-1].strip())
    return names


def helper_file(mod_dir, mod):
    own = 'stepowner.ts' if mod == 'mod-kit' else os.path.join('mod-kit', 'stepowner.ts')
    return os.path.isfile(os.path.join(mod_dir, 'hooks', own))


def unlistable(err):
    # os.walk skips a folder it cannot list unless told; a skipped folder would pass unread.
    print(f'check-step-owner: {err.filename} could not be listed ({err.strerror}), so whether it asks for a card cannot be told. Nothing was passed.')
    sys.exit(2)


def is_folder(path):
    try:
        return stat.S_ISDIR(os.stat(path).st_mode)
    except OSError as err:
        if err.errno in (errno.ENOENT, errno.ELOOP):
            return False
        unlistable(err)


def mod_sources(mod_dir):
    hooks = os.path.join(mod_dir, 'hooks')
    for top, dirs, files in os.walk(hooks, onerror=unlistable):
        dirs[:] = sorted(d for d in dirs if not (top == hooks and d == 'mod-kit'))
        for name in sorted(files):
            if name.endswith(SOURCES):
                yield os.path.join(top, name)


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    payload = sys.argv[1]
    mods = os.path.join(payload, 'mods')
    if not os.path.isdir(mods):
        print(f'check-step-owner: {mods} is not a folder, so no surface could be read. Nothing was passed.')
        return 2
    asking = []
    refused = []
    untold = []
    unjudged = []
    reader = ts_texts.Reader(read)
    try:
        found = sorted(os.listdir(mods))
    except OSError as err:
        unlistable(err)
    for mod in found:
        mod_dir = os.path.join(mods, mod)
        if not is_folder(mod_dir):
            continue
        asks = []
        names = []
        code = []
        unread = []
        running = []
        for path in mod_sources(mod_dir):
            lines = code_lines(path)
            names += imported_values('\n'.join(t for _, t in lines))
            code += [t for _, t in lines if not t.lstrip().startswith('import ')]
            built, constants, values = put_together(reader.source(path))
            asks += [(path, n) for n in sorted(built | {n for n, t in lines if ASK.search(t)})]
            unread += [(path, n, name) for n, name in sorted(constants.items())]
            running += [(path, n, name) for n, name in sorted(values.items())]
        calls = any(re.search(r'\b' + re.escape(name) + r'\s*\(', t) for name in names for t in code)
        reads = calls and helper_file(mod_dir, mod)
        if not reads:
            untold += [f'{os.path.relpath(path, payload)}:{n}: what {name} holds cannot be told from the source, so whether this line asks a session to pin a step cannot be told. Write the tool\'s name out there, or give the constant a plain text.' for path, n, name in unread]
            unjudged += [f'{os.path.relpath(path, payload)}:{n}: names a tool by a value set only as the code runs ({name}), so it was not judged.' for path, n, name in running]
        if not asks:
            continue
        asking += sorted({p for p, _ in asks})
        if not reads:
            for path, n in asks:
                refused.append(f'{os.path.relpath(path, payload)}:{n}: asks a session to pin a step, and the {mod} mod reads no step owner helper (none of its hooks imports one and calls it, or it has no copy of the helper to import). Import holderOf or standsDown from its copy of mod-kit\'s hooks/stepowner.ts (cp payload/mods/mod-kit/hooks/stepowner.ts payload/mods/{mod}/hooks/mod-kit/stepowner.ts), call it, and stand down for a step another open session\'s card holds, as manual steps does.')
    hooks = os.path.join(payload, 'hooks')
    for top, dirs, files in os.walk(hooks, onerror=unlistable):
        dirs.sort()
        for name in sorted(files):
            if not name.endswith(('.sh', '.py')) or name.startswith('test-') or name.startswith('test_'):
                continue
            path = os.path.join(top, name)
            for n, t in code_lines(path, hash_comments=True):
                if ASK.search(t):
                    asking.append(path)
                    refused.append(f'{os.path.relpath(path, payload)}:{n}: a shell or python hook asks a session to pin a step, and it cannot read which open session\'s card holds it. Ask through a mod that reads mod-kit\'s hooks/stepowner.ts instead.')
    for line in refused + untold + unjudged:
        print(line)
    if refused:
        print(f'check-step-owner: {len(refused)} line(s) ask a session to pin a step without the step owner helper.')
        return 1
    if untold:
        print(f'check-step-owner: {len(untold)} line(s) name a tool by a constant whose text cannot be told. Nothing was passed.')
        return 2
    n = len(set(asking))
    print(f'check-step-owner: {n} {"surface asks" if n == 1 else "surfaces ask"} a session to pin a step, and every one reads the step owner helper.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
