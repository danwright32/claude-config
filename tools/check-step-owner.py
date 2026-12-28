#!/usr/bin/env python3
"""check-step-owner.py: every surface that asks a session to pin a step reads the step owner helper (#4593).

    python3 tools/check-step-owner.py <payload dir>

A step belongs to the one open session whose manual steps card holds it, and mod-kit's
hooks/stepowner.ts is the one reader of which session that is. A surface that asks a session to put a
step on the card without reading it asks sessions the step does not belong to. A surface asks when a
line of code, not a comment, names the steps tool: its full name, "the steps tool" or "the manual
steps tool".

Judged per mod: a mod whose hooks (its copies of mod-kit's files aside) hold such a line must read
the helper, which takes all three of: a hooks file importing a value from it (a type alone reads
nothing), a line calling a name so imported, and the helper's file where the import finds it (its
copy at hooks/mod-kit/stepowner.ts, or mod-kit's own hooks/stepowner.ts). A shell or python hook cannot read the record at all, so one
holding such a line is refused outright; its ask belongs in a mod.

Exit codes: 0 every surface that asks reads the helper (the count is printed, so a scan that matched
nothing is seen as such); 1 a surface asks without it, each named with its file and line; 2 the
payload has no mods folder to read, or a file in it could not be read, or a folder could not be listed.
"""
import os
import re
import sys

ASK = re.compile(r"mcp__manual-steps__steps\b(?!_done)|\bthe (?:manual )?steps tool\b|\bmanual steps tool\b", re.I)
# An import from the helper, the names it brings in, and whether it brings in types alone.
IMPORT = re.compile(r"""import\s+(type\s+)?\{([^}]*)\}\s*from\s*['"`](?:\.{1,2}/)*(?:mod-kit/)?stepowner(?:\.ts)?['"`]""", re.S)
SOURCES = ('.ts', '.tsx')


def code_lines(path, hash_comments=False):
    """(line number, text) for each line of `path` that is not wholly a comment."""
    out = []
    in_block = False
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            lines = f.read().split('\n')
    except OSError as err:
        # A scan that could not run is not a surface found asking, so it keeps its own code.
        print(f'check-step-owner: {path} could not be read ({err}), so whether it asks for a card cannot be told. Nothing was passed.')
        sys.exit(2)
    for n, line in enumerate(lines, 1):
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


def mod_sources(mod_dir):
    hooks = os.path.join(mod_dir, 'hooks')
    for top, dirs, files in os.walk(hooks, onerror=unlistable):
        dirs[:] = sorted(d for d in dirs if not (top == hooks and d == 'mod-kit'))
        for name in sorted(files):
            if name.endswith(SOURCES):
                yield os.path.join(top, name)


def main():
    if len(sys.argv) != 2:
        print('usage: check-step-owner.py <payload dir>', file=sys.stderr)
        return 2
    payload = sys.argv[1]
    mods = os.path.join(payload, 'mods')
    if not os.path.isdir(mods):
        print(f'check-step-owner: {mods} is not a folder, so no surface could be read. Nothing was passed.')
        return 2
    asking = []
    refused = []
    for mod in sorted(os.listdir(mods)):
        mod_dir = os.path.join(mods, mod)
        if not os.path.isdir(mod_dir):
            continue
        asks = []
        names = []
        code = []
        for path in mod_sources(mod_dir):
            lines = code_lines(path)
            names += imported_values('\n'.join(t for _, t in lines))
            code += [t for _, t in lines if not t.lstrip().startswith('import ')]
            asks += [(path, n) for n, t in lines if ASK.search(t)]
        calls = any(re.search(r'\b' + re.escape(name) + r'\s*\(', t) for name in names for t in code)
        reads = calls and helper_file(mod_dir, mod)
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
    if refused:
        print('\n'.join(refused))
        print(f'check-step-owner: {len(refused)} line(s) ask a session to pin a step without the step owner helper.')
        return 1
    n = len(set(asking))
    print(f'check-step-owner: {n} {"surface asks" if n == 1 else "surfaces ask"} a session to pin a step, and every one reads the step owner helper.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
