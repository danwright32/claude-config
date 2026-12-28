#!/usr/bin/env python3
"""The real git half of tests/test-design-round-merge-routes.sh (claude-config#3990).

A mod's test file cannot run a process, so the design round guard cannot ask real git from inside
`claude plugin test`. This runs the guard's engine test (routes-engine-test.ts) over and over
against a throwaway copy of the guard: each round the test prints every question the guard put to
git that had no recorded answer, this asks real git that question in the scenario's real
repository, and the next round hands the answer in. It stops when a round leaves no question
unanswered, so the verdict it reports was reached on real git's answers alone.

Only questions that change nothing are put to real git. One this file does not know as a read
stops the run there, with a message naming the question and exit 1: a guard that starts changing
a repository to judge a merge is a failure, never something to answer.

Usage: answer.py --mod <copy of the guard> --claude <claude> --scenarios <json> --out <json>
                 --home <folder>
`--home` is the throwaway HOME real git runs with, so none of this Mac's settings are read.
The scenarios file is a list of {"name", "repo", "command"}: `repo` is the real checkout the
command is judged in, standing where the guard's tests keep /w/slate.

Prints one line per scenario, `RESULT<tab>name<tab>T or H<tab>what the guard said`, T where the
guard let the command run and H where it held it, then `ROUNDS<tab>n`. Exit 0 when every scenario
has a verdict, 1 when the guard asked something this file does not know as a read, 2 when the
engine gave no result or questions were still open after the last round.
"""
import argparse
import json
import os
import subprocess
import sys

STAND = '/w/slate'
MAX_ROUNDS = 40
GRAFT_NAME = 'GIT_GRAFT_FILE'


def hermetic(home, extra):
    """git's environment for an answer: none of this Mac's settings, and what the question set."""
    env = {
        'PATH': os.environ.get('PATH', '/usr/bin:/bin'),
        'HOME': home,
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_TERMINAL_PROMPT': '0',
        'LC_ALL': 'C',
    }
    env.update(extra)
    return env


def is_read(sub, rest):
    """Whether a git question changes nothing, by its word and the options that could make it write."""
    if sub in ('merge-base', 'check-attr', 'rev-parse', 'for-each-ref', 'ls-tree', 'rev-list', 'cat-file', 'ls-files'):
        return True
    if sub in ('diff', 'log'):
        return not any(a.startswith('--output') for a in rest)
    if sub == 'config':
        words = [a for a in rest if a != '-z']
        return bool(words) and words[0] in ('--get', '--get-regexp')
    if sub == 'symbolic-ref':
        return len(rest) == 2 and rest[0] == '--short' and not rest[1].startswith('-')
    if sub == 'branch':
        return rest == ['--show-current']
    if sub == 'worktree':
        return rest == ['list', '--porcelain']
    return False


def ask_real(argv, repo, home):
    """Real git's answer to one question the guard put, in the scenario's repository."""
    words = list(argv)
    extra = {}
    if words and words[0] == '/usr/bin/env':
        words.pop(0)
        while words and '=' in words[0] and words[0] != 'git':
            name, value = words.pop(0).split('=', 1)
            if name != GRAFT_NAME:
                raise SystemExit(f'answer.py: the guard set {name} for git, which this suite does not know as part of a read: {argv}')
            extra[name] = value
    if not words or words[0] != 'git':
        raise SystemExit(f'answer.py: the guard ran something that is not git: {argv}')
    words.pop(0)
    lead = []
    while words and words[0].startswith('-'):
        if words[0] == '--no-replace-objects':
            lead.append(words.pop(0))
        elif words[0] == '-C' and len(words) > 1 and words[1] == STAND:
            lead += ['-C', repo]
            words = words[2:]
        else:
            raise SystemExit(f'answer.py: the guard gave git an option this suite does not know as part of a read: {argv}')
    if '-C' not in lead or not words or not is_read(words[0], words[1:]):
        raise SystemExit(f'answer.py: the guard asked git something this suite does not know as a read in the checkout: {argv}')
    done = subprocess.run(['git', *lead, *words], env=hermetic(home, extra), capture_output=True, timeout=30)
    text = lambda b: b.decode('utf-8', 'replace').replace(repo, STAND)
    return {'code': done.returncode, 'out': text(done.stdout), 'err': text(done.stderr)}


def tracked(repo, home):
    """The checkout's tracked files as the stand-in disk holds them, by their path under /w/slate."""
    listed = subprocess.run(['git', '-C', repo, 'ls-files', '-z'], env=hermetic(home, {}), capture_output=True, timeout=30, check=True)
    files = {}
    for rel in filter(None, listed.stdout.decode('utf-8').split('\0')):
        with open(os.path.join(repo, rel), encoding='utf-8') as f:
            files[f'{STAND}/{rel}'] = f.read()
    return files


def main():
    ap = argparse.ArgumentParser()
    for name in ('--mod', '--claude', '--scenarios', '--out', '--home'):
        ap.add_argument(name, required=True)
    args = ap.parse_args()
    with open(args.scenarios, encoding='utf-8') as f:
        scenarios = json.load(f)
    for s in scenarios:
        s['repo'] = os.path.realpath(s['repo'])
        s['files'] = tracked(s['repo'], args.home)
        s['says'] = {}
    said = os.path.join(args.mod, 'tests', 'zz-merge-routes-said.ts')
    results = {}
    for rounds in range(1, MAX_ROUNDS + 1):
        with open(said, 'w', encoding='utf-8') as f:
            rows = [{'name': s['name'], 'command': s['command'], 'files': s['files'], 'says': s['says']} for s in scenarios]
            f.write('// Written by tests/design-round-merge-routes/answer.py: what real git answered.\n')
            f.write('export const SCENARIOS: { name: string; command: string; files: Record<string, string>; says: Record<string, { code: number; out: string; err: string }> }[] = ')
            f.write(json.dumps(rows, indent=1))
            f.write('\n')
        try:
            ran = subprocess.run([args.claude, 'plugin', 'test', args.mod], capture_output=True, timeout=300)
        except subprocess.TimeoutExpired:
            print(f'answer.py: claude plugin test did not finish within 300 s in round {rounds}', file=sys.stderr)
            return 2
        output = (ran.stdout + ran.stderr).decode('utf-8', 'replace')
        results = {}
        for line in output.splitlines():
            if line.startswith('ROUTE-RESULT '):
                row = json.loads(line[len('ROUTE-RESULT '):])
                results[row['name']] = row
        missing = [s['name'] for s in scenarios if s['name'] not in results]
        if missing:
            print(f'answer.py: the engine gave no result for {missing} in round {rounds} (exit {ran.returncode}); it said:\n{output[-3000:]}', file=sys.stderr)
            return 2
        opened = 0
        for s in scenarios:
            for key in results[s['name']]['unanswered']:
                if key not in s['says']:
                    s['says'][key] = ask_real(json.loads(key), s['repo'], args.home)
                    opened += 1
        if opened == 0:
            break
    else:
        print(f'answer.py: the guard still had questions with no answer after {MAX_ROUNDS} rounds', file=sys.stderr)
        return 2
    with open(args.out, 'w', encoding='utf-8') as f:
        json.dump({'rounds': rounds, 'results': results, 'said': {s['name']: s['says'] for s in scenarios}}, f, indent=1)
    for s in scenarios:
        row = results[s['name']]
        print('RESULT\t{}\t{}\t{}'.format(s['name'], 'T' if row['ran'] else 'H', ' '.join(row['why'].split())))
    print(f'ROUNDS\t{rounds}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
