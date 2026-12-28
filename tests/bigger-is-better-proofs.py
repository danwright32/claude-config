#!/usr/bin/env python3
"""The proofs behind tests/test-bigger-is-better-proofs.sh (claude-config#4185): each refusing path
of the bigger is better guard, run once in a real `claude -p` session.

    bigger-is-better-proofs.py WORK MODS CLAUDE PORT DEADLINE_S OFFER_JSON [PROOF...]

WORK is a folder outside every system temp folder, since the guard never refuses a change in a
repository under one. MODS holds a copy of each mod a session is given, by folder name. CLAUDE is
the Claude Code to run, PORT the stand in model's (tests/sleep-real-engine-model.py), OFFER_JSON a
file holding the input of an offer of two versions. With PROOF names, only those run, and a name
that is no proof's fails the run before any proof starts.

A session is headless, with a scratch home, its input and output as stream-json and its permission
questions sent to this script, which allows every call and answers a picker with the label the
proof names: the stand in for Dan's click. The model's calls are the proof's own list, sent as
PROBE-STEPS, so a run asks the same calls every time.

Prints `ok: NAME` or `FAIL: NAME (EVIDENCE)` for each check, and `UNMEASURED: NAME (WHY)` where a
session did not finish inside the deadline. Under each FAIL line it prints the guard's own records
in every home the proof made, and every lock left in its folders, so a failing run says why with
nothing else kept. With BIB_PROOFS_KEEP_FAILED naming a folder, each proof that failed or could not
be measured is also copied there whole, with FILES.txt listing all it held, less every file that
holds a secret, which LEFT-OUT.txt names. Exits 0 whatever the checks said: the caller counts.
Exits 2, with one FAIL line that names it, where a PROOF name is no proof's.
"""
import glob
import hashlib
import json
import os
import re
import selectors
import shutil
import signal
import subprocess
import sys
import time

WORK, MODS, CLAUDE, PORT, DEADLINE_S, OFFER_JSON = sys.argv[1:7]
ONLY = sys.argv[7:]
OFFER = json.load(open(OFFER_JSON))
GIT = shutil.which('git')
B = 'mcp__bigger-is-better__'
HELD = 'Held by the bigger is better guard'
# How long a first start is given to finish seeding its baseline.
SEED_S = 60
# Never handed to a session: this Mac's own session, its account, and the guard's own switches.
DROPPED = ('CLAUDECODE', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_SSE_PORT', 'CLAUDE_CODE_OAUTH_TOKEN', 'CLAUDE_CODE_SESSION_ID',
           'CLAUDE_BIGGER_IS_BETTER_DIR', 'CLAUDE_BIGGER_IS_BETTER_OFF', 'CLAUDE_CODE_PLUGIN_DIRS')
# Every Fixture the proof running now has made, which is what a failing check prints and keeps.
MADE = []
# The guard's own record files in a session's home, printed under a failing check.
GUARD_RECORDS = ('decisions.jsonl', 'events.jsonl', 'errors.jsonl')
# A failing check prints at most this many of each record file's last lines, each cut to RECORD_CHARS.
RECORD_LINES, RECORD_CHARS = 40, 1500
# Files kept from a failing proof are left out when they hold a secret: one of these by name, a
# token of a known shape, or the value of any variable of this run whose name says it is secret.
SECRET_FILES = ('.credentials.json', '.git-credentials', '.netrc')
TOKEN_SHAPES = re.compile(rb'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-ant-[A-Za-z0-9_-]{20,}'
                          rb'|xox[abeprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----')
SECRET_NAME = re.compile(r'TOKEN|SECRET|PASSW|KEY|CREDENTIAL|AUTH', re.I)
# A variable value shorter than this is too common a string to mark a file as holding it.
SECRET_MIN = 8


def say(line):
    print(line, flush=True)


def session_env(home, mods, more=None):
    """The environment one session is given: the caller's, less the names in DROPPED and every git
    variable, then the scratch home, the mods and the stand in model, then the proof's own `more`.
    A caller such as a push hook exports GIT_DIR and GIT_INDEX_FILE, and a session handed them runs
    its git, and its hooks' git, in the caller's repository."""
    e = {k: v for k, v in os.environ.items() if k not in DROPPED and not k.startswith('GIT_')}
    e.update(HOME=home, CLAUDE_CODE_PLUGIN_DIRS=':'.join(os.path.join(MODS, m) for m in mods),
             ANTHROPIC_BASE_URL=f'http://127.0.0.1:{PORT}', ANTHROPIC_API_KEY='test-key-not-real',
             CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC='1', DISABLE_AUTOUPDATER='1', SHELL='/bin/bash',
             # An agent runs in the foreground, so its calls come where the proof's list puts
             # them and its report is what the Agent call is answered.
             CLAUDE_CODE_DISABLE_BACKGROUND_TASKS='1')
    e.update(more or {})
    return e


class Fixture:
    """One proof's scratch home and repository: main with one commit, pushed to an origin beside it."""

    def __init__(self, name, mods=('mod-kit', 'bigger-is-better'), root=WORK):
        self.name = name
        self.dir = os.path.join(root, name)
        shutil.rmtree(self.dir, ignore_errors=True)
        self.home, self.repo = os.path.join(self.dir, 'home'), os.path.join(self.dir, 'repo')
        os.makedirs(self.home)
        os.makedirs(self.repo)
        self.mods = mods
        MADE.append(self)
        self.git('init', '-q', '-b', 'main')
        self.write('app.txt', 'one\n')
        self.git('add', 'app.txt')
        self.git('commit', '-q', '-m', 'start')
        origin = os.path.join(self.dir, 'origin.git')
        subprocess.run([GIT, 'init', '-q', '--bare', '-b', 'main', origin], check=True, capture_output=True, env=self.git_env())
        self.git('remote', 'add', 'origin', origin)
        self.git('push', '-q', '-u', 'origin', 'main')

    def git_env(self):
        return {'HOME': self.home, 'PATH': os.environ['PATH'], 'GIT_CONFIG_NOSYSTEM': '1'}

    def git(self, *words, at=None, env=None):
        # Commits are dated by this runner's clock, which the sessions inherit, since git_env leaves
        # out the variables a shifted clock rides on (FAKETIME, LD_PRELOAD) and git alone would read
        # the real date (#5183). A date the proof sets itself wins.
        stamp = f'{int(time.time())} +0000'
        dated = {'GIT_AUTHOR_DATE': stamp, 'GIT_COMMITTER_DATE': stamp}
        done = subprocess.run([GIT, '-C', at or self.repo, '-c', 'user.name=proof', '-c', 'user.email=proof@example.com', *words],
                              capture_output=True, text=True, env={**self.git_env(), **dated, **(env or {})})
        if done.returncode != 0:
            raise RuntimeError(f'git {" ".join(words)} failed in {at or self.repo}: {done.stderr.strip()}')
        return done.stdout

    def write(self, rel, body, at=None):
        path = os.path.join(at or self.repo, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            f.write(body)

    def has(self, rel, at=None):
        return os.path.exists(os.path.join(at or self.repo, rel))

    def lines(self, name):
        path = os.path.join(self.home, '.claude-bigger-is-better', name)
        if not os.path.exists(path):
            return []
        return [json.loads(line) for line in open(path) if line.strip()]

    def events(self, kind=None):
        return [e for e in self.lines('events.jsonl') if kind is None or e.get('kind') == kind]

    def seed(self):
        """The first start in this home, run alone and kept open until its baseline line is written.
        While a Mac's baseline is being seeded the guard lets through a change held only for the lack
        of a pass, so a proof of a refusal starts after the seeding has finished, as on any day but a
        Mac's first."""
        self.session('seed', [{'tool': 'Read', 'input': {'file_path': os.path.join(self.repo, 'app.txt')}}], until=lambda: self.events('baseline'))
        if not self.events('baseline'):
            raise RuntimeError(f'the first start in {self.name} wrote no baseline line within {SEED_S}s: {kinds(self.events())}')

    def session(self, label, steps, answer=None, env=None, cwd=None, until=None):
        """One headless session playing `steps`. Returns its calls in order, each a dict of the tool,
        the input, the answer's text, whether the answer is an error, and the agent that made it.
        With `until`, the session is kept open after its last answer until `until()` is true, for at
        most SEED_S seconds."""
        out_path = os.path.join(self.dir, label + '.jsonl')
        e = session_env(self.home, self.mods, env)
        cmd = [CLAUDE,'-p', '--model', 'haiku', '--setting-sources', 'project', '--input-format', 'stream-json', '--output-format', 'stream-json',
               '--verbose', '--permission-prompt-tool', 'stdio', '--debug-file', os.path.join(self.dir, label + '.debug.log')]
        proc = subprocess.Popen(cmd, cwd=cwd or self.repo, env=e, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)

        def send(obj):
            try:
                proc.stdin.write((json.dumps(obj) + '\n').encode())
                proc.stdin.flush()
            except (BrokenPipeError, ValueError):
                pass

        send({'type': 'user', 'message': {'role': 'user', 'content': 'PROBE-STEPS: ' + json.dumps(steps)}})
        sel = selectors.DefaultSelector()
        sel.register(proc.stdout, selectors.EVENT_READ)
        end, buf, eof, got = time.monotonic() + float(DEADLINE_S), b'', False, []
        # What the session has been sent back so far, for an `until` that waits on a line it is shown.
        self.got = got
        held_until = None
        with open(out_path, 'wb') as out:
            while not eof and time.monotonic() < end:
                # Held open after its last answer, and still read, so a line shown in that time is received.
                if held_until is not None and (until is None or until() or time.monotonic() >= held_until):
                    held_until = None
                    try:
                        proc.stdin.close()
                    except BrokenPipeError:
                        pass
                for _key, _ in sel.select(timeout=0.1 if held_until is not None else 0.5):
                    chunk = os.read(proc.stdout.fileno(), 65536)
                    if not chunk:
                        eof = True
                        break
                    out.write(chunk)
                    buf += chunk
                    while b'\n' in buf:
                        line, buf = buf.split(b'\n', 1)
                        try:
                            msg = json.loads(line)
                        except ValueError:
                            continue
                        if not isinstance(msg, dict):
                            continue
                        got.append(msg)
                        if msg.get('type') == 'control_request' and (msg.get('request') or {}).get('subtype') == 'can_use_tool':
                            asked = msg['request']
                            given = dict(asked.get('input') or {})
                            if asked.get('tool_name') == 'AskUserQuestion' and answer is not None:
                                given['answers'] = {q.get('question'): answer for q in given.get('questions') or []}
                            send({'type': 'control_response', 'response': {'subtype': 'success', 'request_id': msg.get('request_id'), 'response': {'behavior': 'allow', 'updatedInput': given}}})
                        elif msg.get('type') == 'result':
                            held_until = time.monotonic() + SEED_S
        timed_out = not eof
        if timed_out:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        proc.wait()
        if timed_out:
            raise TimeoutError(f'the {label} session did not finish within {DEADLINE_S}s')
        uses, results = [], {}
        for msg in got:
            content = (msg.get('message') or {}).get('content') if msg.get('type') in ('assistant', 'user') else None
            for c in content if isinstance(content, list) else []:
                if not isinstance(c, dict):
                    continue
                if c.get('type') == 'tool_use':
                    uses.append({'id': c.get('id'), 'tool': c.get('name'), 'input': c.get('input'), 'agent': msg.get('parent_tool_use_id')})
                elif c.get('type') == 'tool_result':
                    body = c.get('content')
                    said = body if isinstance(body, str) else '\n'.join(x.get('text', '') for x in body or [] if isinstance(x, dict))
                    results[c.get('tool_use_id')] = (said, bool(c.get('is_error')))
        for u in uses:
            u['said'], u['error'] = results.get(u['id'], ('', False))
        self.shown = '\n'.join(json.dumps(m) for m in got if m.get('type') not in ('assistant', 'user'))
        if os.environ.get('BIB_PROOFS_SHOW'):
            for u in uses:
                say(f'  [{label}] {"agent " if u["agent"] else ""}{u["tool"]}{" ERROR" if u["error"] else ""}: {u["said"][:500]!r}')
            say(f'  [{label}] events: {[(x.get("kind"), x.get("why")) for x in self.events()]} errors: {len(self.lines("errors.jsonl"))}')
        return uses


CHECKS = []


def check(name, good, evidence=''):
    CHECKS.append(bool(good))
    say(f'ok: {name}' if good else f'FAIL: {name} ({str(evidence)[:600]})')
    if not good:
        show_guard_records()


def stamp(path):
    try:
        return time.strftime('%Y-%m-%dT%H:%M:%S', time.gmtime(os.lstat(path).st_mtime)) + 'Z'
    except OSError:
        return 'time unread'


def locks_in(top):
    """Every file or folder ending .lock under `top`, relative to it: one left behind after its
    session ended keeps every later writer out."""
    found = []
    for here, dirs, files in os.walk(top):
        for n in sorted(dirs + files):
            if n.endswith('.lock'):
                found.append(os.path.relpath(os.path.join(here, n), top) + ('/' if n in dirs else ''))
        dirs[:] = [d for d in dirs if not d.endswith('.lock')]
    return found


def show_guard_records():
    """Under a failing check, indented so the caller reads none of it as a result: each record file
    the guard wrote in every home this proof made, the ones it never wrote, and every lock left in
    the proof's folders."""
    for f in MADE:
        guard = os.path.join(f.home, '.claude-bigger-is-better')
        say(f'  the guard\'s records in {f.name}, at {guard}:')
        for name in GUARD_RECORDS:
            path = os.path.join(guard, name)
            if not os.path.exists(path):
                say(f'    {name} was not written')
                continue
            try:
                with open(path, errors='replace') as fh:
                    rows = [r.rstrip('\n') for r in fh if r.strip()]
            except OSError as err:
                say(f'    {name} could not be read ({err.strerror})')
                continue
            say(f'    {name}, {len(rows)} lines' + (f', the last {RECORD_LINES}:' if len(rows) > RECORD_LINES else ':'))
            for r in rows[-RECORD_LINES:]:
                say('      ' + r[:RECORD_CHARS])
        try:
            others = sorted(n for n in os.listdir(guard) if n not in GUARD_RECORDS) if os.path.isdir(guard) else []
        except OSError as err:
            others = [f'(its folder could not be listed: {err.strerror})']
        if others:
                say(f'    also in it: {", ".join(others)}')
        locks = locks_in(f.dir)
        say(f'    locks left in {f.name}: ' + ('; '.join(f'{lk} (changed {stamp(os.path.join(f.dir, lk))})' for lk in locks[:20]) if locks else 'none'))


def secret_values():
    return [v.encode() for k, v in os.environ.items() if SECRET_NAME.search(k) and len(v) >= SECRET_MIN]


def holds_secret(path, values):
    """Why the file at `path` must not be kept, or None. Only the kind of secret is said, never it."""
    if os.path.basename(path) in SECRET_FILES:
        return 'a credentials file by its name'
    with open(path, 'rb') as fh:
        body = fh.read()
    if TOKEN_SHAPES.search(body):
        return 'it holds a token of a known shape'
    if any(v in body for v in values):
        return 'it holds the value of a secret variable of this run'
    return None


def keep_failed(name):
    """Copy every folder this proof made into BIB_PROOFS_KEEP_FAILED/<name>, with FILES.txt listing
    all each held, folders included, since an empty one may not survive an upload, and LEFT-OUT.txt
    naming each file not copied and why."""
    keep = os.environ.get('BIB_PROOFS_KEEP_FAILED')
    if not keep or not MADE:
        return
    dest, n = os.path.join(keep, name), 1
    while os.path.exists(dest):
        n += 1
        dest = os.path.join(keep, f'{name}-{n}')
    values, listed, left, copied = secret_values(), [], [], 0
    for f in MADE:
        for here, dirs, files in os.walk(f.dir):
            rel_here = os.path.relpath(here, os.path.dirname(f.dir))
            os.makedirs(os.path.join(dest, rel_here), exist_ok=True)
            for d in sorted(dirs):
                path, rel = os.path.join(here, d), os.path.join(rel_here, d)
                listed.append(f'{rel}/ {stamp(path)}')
                if os.path.islink(path):
                    left.append(f'{rel}: a link to a folder, which is not followed')
            for fn in sorted(files):
                path, rel = os.path.join(here, fn), os.path.join(rel_here, fn)
                # A file gone or unreadable is never copied: it could not be checked for a secret.
                try:
                    listed.append(f'{rel} {os.lstat(path).st_size} {stamp(path)}')
                    why = 'not a regular file' if os.path.islink(path) or not os.path.isfile(path) else holds_secret(path, values)
                    if not why:
                        shutil.copy2(path, os.path.join(dest, rel))
                        copied += 1
                        continue
                except OSError as err:
                    why = f'could not be read ({err.strerror})'
                left.append(f'{rel}: {why}')
    with open(os.path.join(dest, 'FILES.txt'), 'w') as fh:
        fh.write('Every file and folder the proof left, with its size in bytes and when it last changed (UTC).\n' + '\n'.join(listed) + '\n')
    with open(os.path.join(dest, 'LEFT-OUT.txt'), 'w') as fh:
        fh.write('Not kept, each for the reason given.\n' + ''.join(line + '\n' for line in left))
    say(f'  kept for this failure: {dest}, {copied} files, {len(left)} left out (LEFT-OUT.txt says why)')


def run_proof(proof, name):
    """One proof, with the folders it makes kept when it failed a check or could not be measured."""
    del MADE[:]
    before = len(CHECKS) - sum(CHECKS)
    unmeasured = False
    try:
        proof()
    except TimeoutError as err:
        unmeasured = True
        say(f'UNMEASURED: {name} ({err})')
        show_guard_records()
    except Exception as err:  # a proof that could not run is a failure of the suite, said with its cause
        check(f'{name}: the proof ran to its end', False, f'{type(err).__name__}: {err}')
    if unmeasured or len(CHECKS) - sum(CHECKS) > before:
        try:
            keep_failed(name)
        except Exception as err:  # the failure is already said above; keeping it must not end the run
            say(f'  this failure could not be kept: {type(err).__name__}: {err}')


def write_step(path, body='two\n'):
    return {'tool': 'Write', 'input': {'file_path': path, 'content': body}}


def kinds(events):
    return [e.get('kind') for e in events]


# ---- The proofs ----

def hold_and_claim():
    """A first change with no pass is refused, and goes through once the offer is picked and claimed."""
    f = Fixture('hold-and-claim')
    f.git('checkout', '-q', '-b', '12-faster-report')
    f.seed()
    target = os.path.join(f.repo, 'new.txt')
    calls = f.session('one', [
        write_step(target),
        {'tool': B + 'offer', 'input': OFFER},
        {'tool': 'AskUserQuestion', 'input': '<<json 1:exactly this input:>>'},
        {'tool': B + 'claim', 'input': {'offer': '<<1:Offer (\\S+) is stored>>', 'path': f.repo}},
        write_step(target),
    ], answer='Bigger (Recommended)')
    said = [c['said'] for c in calls]
    check('hold and claim: the first change, with no pass, is refused and names the ways through',
          len(calls) == 5 and HELD in said[0] and 'has no pass' in said[0] and B + 'offer' in said[0], said[:1] or 'no call was made')
    held = f.events('held')
    check('hold and claim: one held line is written for the branch, saying no-pass',
          len(held) == 1 and held[0].get('why') == 'no-pass' and held[0].get('tool') == 'Write' and str(held[0].get('subject', '')).endswith('@12-faster-report'), f.events())
    check('hold and claim: after the pick and the claim the same change goes through',
          len(calls) == 5 and not calls[4]['error'] and HELD not in said[4] and f.has('new.txt'), said[1:])


EXEMPT = {'reason': 'small mechanical edit', 'why': 'fixing one typo in the app text', 'kindOfWork': 'upkeep', 'whatItIsFor': 'internal tool screen'}
PICK = [{'tool': B + 'offer', 'input': OFFER}, {'tool': 'AskUserQuestion', 'input': '<<json 0:exactly this input:>>'}]
OFFER_ID = '<<0:Offer (\\S+) is stored>>'


def agent_step(steps):
    return {'tool': 'Agent', 'input': {'description': 'Proof step', 'prompt': 'PROBE-STEPS: ' + json.dumps(steps), 'subagent_type': 'general-purpose'}}


def on_branch(name, branch='12-faster-report', seeded=True, **more):
    f = Fixture(name, **more)
    if branch != 'main':
        f.git('checkout', '-q', '-b', branch)
    if seeded:
        f.seed()
    return f


def worktree(f, folder, *how):
    path = os.path.join(f.dir, folder)
    f.git('worktree', 'add', '-q', *how, path)
    return path


def of(calls, tool, agent=None):
    """The calls of one tool, the main session's or (agent=True) an agent's."""
    return [c for c in calls if c['tool'] == tool and (agent is None or bool(c['agent']) == agent)]


def hold_and_exempt():
    """A first change with no pass is refused, and goes through once the job is declared exempt, with its line shown and kept."""
    f = on_branch('hold-and-exempt')
    target = os.path.join(f.repo, 'new.txt')
    calls = f.session('one', [write_step(target), {'tool': B + 'exempt', 'input': {**EXEMPT, 'path': f.repo}}, write_step(target)])
    said = [c['said'] for c in calls]
    line = 'No bigger version offered: small mechanical edit (fixing one typo in the app text)'
    check('hold and exempt: the first change is refused and names the exemption as a way through',
          len(calls) == 3 and HELD in said[0] and B + 'exempt' in said[0], said[:1])
    check('hold and exempt: the exemption line, with its reason, is in what the session is shown', line in f.shown, f.shown[-600:])
    kept = [d for d in f.lines('decisions.jsonl') if d.get('kind') == 'exempt']
    check('hold and exempt: the exemption is written to the decisions file with its reason',
          len(kept) == 1 and kept[0].get('reason') == EXEMPT['reason'] and kept[0].get('why') == EXEMPT['why'], f.lines('decisions.jsonl'))
    check('hold and exempt: after the exemption the same change goes through', len(calls) == 3 and not calls[2]['error'] and f.has('new.txt'), said[1:])


def exemption_crossing_its_bar():
    """A small mechanical edit that grows past its bar is written down as crossed, and is still let through."""
    f = on_branch('exemption-crossing')
    big = ''.join(f'line {n}\n' for n in range(40))
    calls = f.session('one', [{'tool': B + 'exempt', 'input': {**EXEMPT, 'path': f.repo}},
                             write_step(os.path.join(f.repo, 'big.txt'), big), write_step(os.path.join(f.repo, 'after.txt'))])
    crossed = f.events('exemption-crossed')
    check('an exemption crossing its bar: 40 new lines under a small mechanical edit write one exemption-crossed line',
          len(crossed) == 1 and crossed[0].get('reason') == EXEMPT['reason'], f.events())
    check('an exemption crossing its bar: the change that crossed it and the next one both go through, and nothing is held',
          len(calls) == 3 and not calls[1]['error'] and not calls[2]['error'] and f.has('big.txt') and f.has('after.txt') and not f.events('held'), [c['said'] for c in calls])


def away_release():
    """With nobody at the prompt the refusal names the release, and a released offer passes the version asked for."""
    f = on_branch('away-release')
    target = os.path.join(f.repo, 'new.txt')
    calls = f.session('one', [write_step(target), {'tool': B + 'offer', 'input': OFFER},
                             {'tool': B + 'release', 'input': {'offer': '<<1:Offer (\\S+) is stored>>', 'path': f.repo}}, write_step(target)])
    said = [c['said'] for c in calls]
    check('the away release: a headless session is told nobody is at the prompt and to release the offer',
          len(calls) == 4 and HELD in said[0] and 'Nobody is at the prompt' in said[0] and B + 'release' in said[0], said[:1])
    released = f.events('released') + [d for d in f.lines('decisions.jsonl') if d.get('kind') == 'released']
    check('the away release: the release is on record, saying the session is headless', len(released) >= 1 and 'headless' in json.dumps(released), f.events() + f.lines('decisions.jsonl'))
    check('the away release: after the release the same change goes through', len(calls) == 4 and not calls[3]['error'] and f.has('new.txt'), said[1:])


def builders_claim():
    """A dispatched builder's claim passes its change. A builder with no dispatch, and one that never
    claims, are refused and told to stop. A dispatch that names no issue is refused."""
    f = on_branch('builders-claim', 'main')
    one, two, three = worktree(f, 'wt-a1', '-b', 'worktree-agent-a1'), worktree(f, 'wt-a2', '-b', 'worktree-agent-a2'), worktree(f, 'wt-a3', '-b', 'worktree-agent-a3')
    calls = f.session('one', PICK + [
        {'tool': B + 'dispatch', 'input': {'offer': OFFER_ID, 'path': f.repo}},
        {'tool': B + 'dispatch', 'input': {'issue': 12, 'offer': OFFER_ID, 'path': f.repo}},
        agent_step([{'tool': B + 'claim', 'input': {'issue': 12, 'path': one}}, write_step(os.path.join(one, 'built.txt'))]),
        agent_step([{'tool': B + 'claim', 'input': {'issue': 99, 'path': two}}, write_step(os.path.join(two, 'built.txt'))]),
        agent_step([write_step(os.path.join(three, 'built.txt'))]),
    ], answer='Bigger (Recommended)')
    dispatches = of(calls, B + 'dispatch')
    check('a dispatch for an item with no issue is refused, saying to file an issue first',
          len(dispatches) == 2 and 'file an issue for the item first' in dispatches[0]['said'], [d['said'] for d in dispatches])
    claims, writes = of(calls, B + 'claim', agent=True), of(calls, 'Write', agent=True)
    check("the builder's claim: a dispatched builder's claim is taken and its first change goes through",
          len(claims) == 2 and len(writes) == 3 and not claims[0]['error'] and HELD not in writes[0]['said'] and f.has('built.txt', one), [c['said'] for c in claims + writes])
    check('a builder with no dispatch is told to stop and hand both versions back, and its change is refused',
          len(claims) == 2 and len(writes) == 3 and 'No dispatch is recorded' in claims[1]['said'] and 'Stop here and change no file' in claims[1]['said']
          and HELD in writes[1]['said'] and not f.has('built.txt', two), [c['said'] for c in claims[1:] + writes[1:2]])
    check('a builder whose brief names no picked version, so it never claims, is refused and told to build nothing',
          len(writes) == 3 and HELD in writes[2]['said'] and 'your brief names no picked version, build nothing' in writes[2]['said'] and not f.has('built.txt', three), [w['said'] for w in writes[2:]])
    refused = [e.get('why') for e in f.events('claim-refused')]
    held = [e for e in f.events('held') if e.get('agent')]
    check("the builder's claim: the refused claim and both refused changes are on record against the agents that made them",
          refused == ['no-dispatch'] and len(held) == 2, f.events())


def one_agent_two_items():
    """One agent investigates two items and hands back an offer for each. Dan picks on the first
    only: a builder of the first builds, and a builder of the second is refused."""
    f = on_branch('one-agent-two-items', 'main')
    one, two = worktree(f, 'wt-12', '-b', 'worktree-agent-a1'), worktree(f, 'wt-13', '-b', 'worktree-agent-a2')
    other = {**OFFER, 'subject': 'making the export page faster'}
    calls = f.session('one', [
        agent_step([{'tool': B + 'offer', 'input': OFFER}, {'tool': B + 'offer', 'input': other}, {'say': ['<<0:([\\s\\S]+)>>', '\n', '<<1:([\\s\\S]+)>>']}]),
        {'tool': 'AskUserQuestion', 'input': '<<json 0:exactly this input:>>'},
        {'tool': B + 'dispatch', 'input': {'issue': 12, 'offer': OFFER_ID, 'path': f.repo}},
        agent_step([{'tool': B + 'claim', 'input': {'issue': 12, 'path': one}}, write_step(os.path.join(one, 'built.txt'))]),
        agent_step([{'tool': B + 'claim', 'input': {'issue': 13, 'path': two}}, write_step(os.path.join(two, 'built.txt'))]),
    ], answer='Bigger (Recommended)')
    offers, claims, writes = of(calls, B + 'offer', agent=True), of(calls, B + 'claim', agent=True), of(calls, 'Write', agent=True)
    check('one agent, two items: the investigating agent stores an offer for each item and is told only the main session asks Dan',
          len(offers) == 2 and all('Only the main session asks Dan' in o['said'] for o in offers), [o['said'] for o in offers])
    check('one agent, two items: the pick on the first item passes the builder of that item',
          len(claims) == 2 and len(writes) == 2 and not claims[0]['error'] and HELD not in writes[0]['said'] and f.has('built.txt', one), [c['said'] for c in claims[:1] + writes[:1]])
    check('one agent, two items: that pick passes no builder of the second item, whose claim and change are refused',
          len(claims) == 2 and len(writes) == 2 and 'No dispatch is recorded' in claims[1]['said'] and HELD in writes[1]['said'] and not f.has('built.txt', two), [c['said'] for c in claims[1:] + writes[1:]])


def merge_hold():
    """A merge of a job built under a bigger pick, with no result recorded, is held before it runs."""
    f = on_branch('merge-hold')
    bins = os.path.join(f.dir, 'bin')
    os.makedirs(bins)
    asked = os.path.join(f.dir, 'gh-asked.txt')
    with open(os.path.join(bins, 'gh'), 'w') as gh:
        gh.write(GH_STAND_IN.replace('ASKED', asked))
    os.chmod(os.path.join(bins, 'gh'), 0o755)
    calls = f.session('one', PICK + [{'tool': B + 'claim', 'input': {'offer': OFFER_ID, 'path': f.repo}},
                                     {'tool': 'Bash', 'input': {'command': 'gh pr merge 5 --squash', 'description': 'Merge the pull request'}}],
                      answer='Bigger (Recommended)', env={'PATH': bins + ':' + os.environ['PATH']})
    merges = of(calls, 'Bash')
    asks = open(asked).read().split('\n') if os.path.exists(asked) else []
    check('the merge hold: the guard read the pull request from gh before the merge ran (the control)', any(a.startswith('pr view 5 ') for a in asks), asks)
    check('the merge hold: the merge of a job under a bigger pick with no result is refused by the guard, naming the result tool',
          len(merges) == 1 and 'The bigger is better guard is holding this merge' in merges[0]['said'] and B + 'result' in merges[0]['said'], [m['said'] for m in merges])
    check('the merge hold: the held merge never reached gh', len(merges) == 1 and not [a for a in asks if a.startswith('pr merge')], asks)


# gh, as far as the merge hold asks it: one open pull request, number 5, from the job's branch. It
# writes each call down, and a merge that reached it would be written down too.
GH_STAND_IN = '''#!/bin/sh
printf '%s\\n' "$*" >> 'ASKED'
case "$1 $2" in
  "pr view") echo '{"number":5,"state":"OPEN","headRefName":"12-faster-report","closingIssuesReferences":[],"additions":1,"deletions":0,"changedFiles":1,"files":[{"path":"new.txt","additions":1,"deletions":0,"changeType":"ADDED"}]}'; exit 0 ;;
  "pr list") echo '[]'; exit 0 ;;
esac
echo "gh stand in: nothing for: $*" >&2
exit 1
'''


def failure_line():
    """A call the guard cannot judge is let through, and the failure is said and written down."""
    f = on_branch('failure-line')
    bins = os.path.join(f.dir, 'bin')
    os.makedirs(bins)
    with open(os.path.join(bins, 'git'), 'w') as git:
        git.write('#!/bin/sh\necho "git stand in: broken on purpose" >&2\nexit 3\n')
    os.chmod(os.path.join(bins, 'git'), 0o755)
    calls = f.session('one', [write_step(os.path.join(f.repo, 'new.txt'))], env={'PATH': bins + ':' + os.environ['PATH']})
    check('the failure line: a change the guard cannot judge, its git broken, is let through',
          len(calls) == 1 and not calls[0]['error'] and HELD not in calls[0]['said'] and f.has('new.txt'), [c['said'] for c in calls])
    unjudged, errors = f.events('unjudged'), f.lines('errors.jsonl')
    check('the failure line: the failure is written to the events file as unjudged and to the errors file',
          len(unjudged) >= 1 and len(errors) >= 1, f.events() + errors)
    check('the failure line: the session is shown a line saying the guard failed', 'bigger is better guard' in f.shown and ('failed' in f.shown or 'could not' in f.shown), f.shown[-600:])


def slow_judgment():
    """A judgment whose git does not answer in time ends at the guard's own limit on a program, ahead
    of the time Claude Code gives a hook: the call is let through unjudged and the failure is said.
    So no live session here reaches a hook Claude Code cut, which tests/test-mod-guard-catch.sh and
    the mod's own tests hold."""
    f = on_branch('slow-judgment')
    bins = os.path.join(f.dir, 'bin')
    os.makedirs(bins)
    with open(os.path.join(bins, 'git'), 'w') as git:
        git.write(f'#!/bin/sh\nsleep 30\nexec {GIT} "$@"\n')
    os.chmod(os.path.join(bins, 'git'), 0o755)
    calls = f.session('one', [write_step(os.path.join(f.repo, 'new.txt'))], env={'PATH': bins + ':' + os.environ['PATH']})
    check('a slow judgment: with every git call slowed by 30 seconds the change is let through once the guard gives up on git at its own limit, and is not refused',
          len(calls) == 1 and not calls[0]['error'] and f.has('new.txt') and not f.events('held'), [c['said'] for c in calls])
    check('a slow judgment: the change is written down as unjudged and the failure is in the errors file',
          len(f.events('unjudged')) >= 1 and len(f.lines('errors.jsonl')) >= 1, f.events() + f.lines('errors.jsonl'))


def off_switch():
    """A session started with the off switch set refuses no first change, says so, and still writes what it would have held."""
    f = on_branch('off-switch')
    calls = f.session('one', [write_step(os.path.join(f.repo, 'new.txt'))], env={'CLAUDE_BIGGER_IS_BETTER_OFF': '1'})
    check('the off switch: with it set, a first change with no pass goes through', len(calls) == 1 and not calls[0]['error'] and f.has('new.txt'), [c['said'] for c in calls])
    check('the off switch: the session start writes a switched-off line and the watcher still writes what it would have held',
          len(f.events('switched-off')) == 1 and len(f.events('would-have-held')) == 1 and not f.events('held'), f.events())
    check('the off switch: the session is shown that the guard is switched off', 'is switched off for this session' in f.shown, f.shown[-600:])


# gh, as far as the baseline asks it: no open pull request, and one merged pull request, from the
# branch 15-merged-today. The question about merged pull requests hands each branch over as a field
# named b0, b1 and so on, and is answered under those names. It writes each call down.
GH_BASELINE_STAND_IN = r'''#!/bin/sh
printf '%s\n' "$*" >> 'ASKED'
case "$1 $2" in
  "pr list") echo '[]'; exit 0 ;;
  "api graphql")
    counts=''
    now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    for word in "$@"; do
      n=${word%%=*}; n=${n#b}
      case "$word" in
        b[0-9]*=15-merged-today) held="{\"totalCount\":1,\"nodes\":[{\"mergedAt\":\"$now\"}]}"; open=0 ;;
        b[0-9]*=16-merged-then-more) held='{"totalCount":2,"nodes":[{"mergedAt":"2020-01-01T00:00:00Z"}]}'; open=0 ;;
        b[0-9]*=17-opened-again) held="{\"totalCount\":1,\"nodes\":[{\"mergedAt\":\"$now\"}]}"; open=1 ;;
        b[0-9]*=*) held='{"totalCount":0,"nodes":[]}'; open=0 ;;
        *) continue ;;
      esac
      counts="$counts${counts:+,}\"b$n\":$held,\"o$n\":{\"totalCount\":$open}"
    done
    echo "{\"data\":{\"repository\":{$counts}}}"; exit 0 ;;
esac
echo "gh stand in: nothing for: $*" >&2
exit 1
'''


def baseline():
    """A job already under way at the guard's first start on a Mac gets a pass of its own kind, and its
    next change is not held. A branch whose tip was committed a month ago, with no pull request, gets
    none, and a change there is held. A branch committed to today whose pull request has merged gets
    none either, unless it was committed to after that merge or the question says a pull request of
    it is open, which the list of open ones left out."""
    f = on_branch('baseline', '3-old-idea', seeded=False)
    f.write('old.txt', 'left a month ago\n')
    f.git('add', 'old.txt')
    long_ago = f'{int(time.time()) - 30 * 86400} +0000'
    f.git('commit', '-q', '-m', 'work left a month ago', env={'GIT_AUTHOR_DATE': long_ago, 'GIT_COMMITTER_DATE': long_ago})
    f.git('checkout', '-q', '-b', '15-merged-today', 'main')
    f.write('finished.txt', 'merged by a squash\n')
    f.git('add', 'finished.txt')
    f.git('commit', '-q', '-m', 'work whose pull request has merged')
    for branch in ('16-merged-then-more', '17-opened-again'):
        f.git('checkout', '-q', '-b', branch, 'main')
        f.write(branch + '.txt', 'committed today\n')
        f.git('add', branch + '.txt')
        f.git('commit', '-q', '-m', 'work on ' + branch)
    f.git('checkout', '-q', '-b', '14-under-way', 'main')
    f.write('started.txt', 'begun before the guard\n')
    f.git('add', 'started.txt')
    f.git('commit', '-q', '-m', 'work begun before the guard')
    bins = os.path.join(f.dir, 'bin')
    os.makedirs(bins)
    asked = os.path.join(f.dir, 'gh-asked.txt')
    with open(os.path.join(bins, 'gh'), 'w') as gh:
        gh.write(GH_BASELINE_STAND_IN.replace('ASKED', asked))
    os.chmod(os.path.join(bins, 'gh'), 0o755)
    calls = f.session('one', [{'tool': 'Bash', 'input': {'command': 'sleep 2', 'description': 'Wait for the session start to finish'}}, write_step(os.path.join(f.repo, 'new.txt'))],
                      env={'PATH': bins + ':' + os.environ['PATH']})
    seeded = f.events('baseline')
    asks = open(asked).read().split('\n') if os.path.exists(asked) else []
    passed = sorted(d.get('subject', '').rsplit('@', 1)[-1] for d in f.lines('decisions.jsonl') if d.get('kind') == 'seeded')
    check('the baseline: the first start seeds a pass for each branch under way whose tip was committed in the last 14 days, counts the month old branch as one given none, and writes one line saying how many',
          len(seeded) == 1 and seeded[0].get('jobs') == 3 and seeded[0].get('old') == 1 and seeded[0].get('repositories') == 1, f.events())
    check('the baseline: a branch committed to after its pull request merged keeps its pass as new work, and so does one the question says has an open pull request though the list of open ones left it out',
          passed == ['14-under-way', '16-merged-then-more', '17-opened-again'], [passed, asks])
    check('the baseline: the session is shown the line saying the guard now refuses, how many jobs got a pass and how many older branches got none',
          'now refuses a first change that has no pass on this Mac' in f.shown and 'gave no pass to the 1 older branch' in f.shown, f.shown[-900:])
    merged_asks = [a for a in asks if a.startswith('api graphql ')]
    check('the baseline: a branch committed to today whose pull request has merged gets no pass: gh is asked once about the recent branches and not the month old one, the line counts one merged branch, and the session is shown it',
          len(seeded) == 1 and seeded[0].get('merged') == 1 and seeded[0].get('unlisted') == 0 and seeded[0].get('unchecked') == 0
          and len(merged_asks) == 1 and '=14-under-way ' in merged_asks[0] and '=15-merged-today ' in merged_asks[0] and '=3-old-idea ' not in merged_asks[0]
          and 'gave no pass to the 1 branch there whose pull request has merged and which has no commit since that merge' in f.shown, [seeded, asks, f.shown[-900:]])
    check('the baseline: a change on the branch under way is not held', len(calls) == 2 and not calls[1]['error'] and f.has('new.txt') and not f.events('held'), [c['said'] for c in calls])
    f.git('checkout', '-q', '3-old-idea')
    calls = f.session('two', [write_step(os.path.join(f.repo, 'again.txt'))])
    check('the baseline: a change on the month old branch, which got no pass, is held',
          len(calls) == 1 and HELD in calls[0]['said'] and not f.has('again.txt') and [e.get('why') for e in f.events('held')] == ['no-pass'], [c['said'] for c in calls])


def store_of(f):
    """The file a proof's home keeps the guard's store in, and what it holds."""
    found = glob.glob(os.path.join(f.home, '.claude', 'plugins', 'store', 'bigger-is-better_*.json'))
    if len(found) != 1:
        raise RuntimeError(f'the home of {f.name} keeps {len(found)} store files of the guard, not one')
    with open(found[0]) as kept:
        return found[0], json.load(kept)


def baseline_again():
    """A Mac whose record of the baseline names no rule, as a guard older than the rule's number left
    it, is seeded again at a later session start: the pass that baseline gave a month old branch is
    ended and a change there is then held, the pass on the branch under way stands and a change there
    goes through, and the record names the rule, so no start after that seeds the Mac again. The home
    is made that Mac by hand between two sessions: the store is a file, and no session is open."""
    f = on_branch('baseline-again', '3-old-idea', seeded=False)
    f.write('old.txt', 'left a month ago\n')
    f.git('add', 'old.txt')
    long_ago = f'{int(time.time()) - 30 * 86400} +0000'
    f.git('commit', '-q', '-m', 'work left a month ago', env={'GIT_AUTHOR_DATE': long_ago, 'GIT_COMMITTER_DATE': long_ago})
    f.git('checkout', '-q', '-b', '14-under-way', 'main')
    f.write('started.txt', 'begun before the guard\n')
    f.git('add', 'started.txt')
    f.git('commit', '-q', '-m', 'work begun before the guard')
    f.git('checkout', '-q', '3-old-idea')
    bins = os.path.join(f.dir, 'bin')
    os.makedirs(bins)
    with open(os.path.join(bins, 'gh'), 'w') as gh:
        gh.write(GH_BASELINE_STAND_IN.replace('ASKED', os.path.join(f.dir, 'gh-asked.txt')))
    os.chmod(os.path.join(bins, 'gh'), 0o755)
    env = {'PATH': bins + ':' + os.environ['PATH']}
    read = [{'tool': 'Read', 'input': {'file_path': os.path.join(f.repo, 'app.txt')}}]
    f.session('seed', read, env=env, until=lambda: f.events('baseline'))
    path, kept = store_of(f)
    record = kept.get('baseline:seeded') or {}
    given = {key: value for key, value in kept.items() if key.startswith('pass:') and value.get('kind') == 'predates-guard'}
    key, under_way = next(iter(given.items()), ('', {}))
    subject = under_way.get('subject', '')
    old = subject.rsplit('@', 1)[0] + '@3-old-idea'
    old_key = 'pass:' + hashlib.sha256(old.encode()).hexdigest()
    check('seeded again: the first start gave the branch under way the one pass, under the key the older pass is planted by, and its record names a rule (the control)',
          len(given) == 1 and subject.endswith('@14-under-way') and key == 'pass:' + hashlib.sha256(subject.encode()).hexdigest() and record.get('done') is True and isinstance(record.get('rule'), int),
          [sorted(given), record])
    # The Mac as an older guard left it: a pass for the month old branch too, and a record with no rule, taken twenty minutes ago.
    then = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(time.time() - 20 * 60))
    kept[old_key] = {**under_way, 'subject': old}
    kept['baseline:seeded'] = {'v': 1, 'at': then, 'session': record.get('session'), 'done': True, 'jobs': 2, 'repositories': 1}
    with open(path, 'w') as out:
        json.dump(kept, out)
    # Dan's line is said just after the events line is written, so the session is kept open until it has been shown.
    f.session('again', read, env=env, until=lambda: f.events('baseline-again') and any("seeded this Mac's baseline again" in json.dumps(m) for m in f.got))
    shown = f.shown
    again = f.events('baseline-again')
    now = store_of(f)[1]
    check('seeded again: a later start on a Mac whose record names no rule seeds it again under the rule the guard has now, and writes one line saying it ended one pass, kept one and gave none',
          len(again) == 1 and again[0].get('whole') is True and again[0].get('was') is None and again[0].get('rule') == record.get('rule')
          and [again[0].get(n) for n in ('ended', 'kept', 'added', 'unended', 'left', 'unread')] == [1, 1, 0, 0, 0, 0], kinds(f.events()) if not again else again)
    check('seeded again: the pass the baseline had given the month old branch is gone from the store and has its line, and the pass on the branch under way stands',
          old_key not in now and (now.get(key) or {}).get('kind') == 'predates-guard' and [(e.get('subject'), e.get('why'), e.get('pass')) for e in f.events('pass-ended')] == [(old, 'baseline-rule', 'predates-guard')],
          [old_key in now, now.get(key), f.events('pass-ended')])
    rec = now.get('baseline:seeded') or {}
    check('seeded again: the record of the baseline now names the rule and the one repository it read, and still the day the baseline was first seeded',
          rec.get('rule') == record.get('rule') and rec.get('done') is True and rec.get('at') == then and len(rec.get('read') or []) == 1 and rec.get('unread') == [] and (rec.get('again') or {}).get('done') is True, rec)
    check('seeded again: the session is shown the line saying the baseline was seeded again, that it ended the one pass this rule does not give and that the other stands',
          "seeded this Mac's baseline again, in 1 repository" in shown and 'It ended the 1 pass it had given there that this rule does not give' in shown and 'The 1 other pass it had given there stands.' in shown, shown[-1200:])
    calls = f.session('held', [write_step(os.path.join(f.repo, 'again.txt'))], env=env)
    check('seeded again: a change on the month old branch, whose pass was ended, is held',
          len(calls) == 1 and HELD in calls[0]['said'] and not f.has('again.txt') and [e.get('why') for e in f.events('held')] == ['no-pass'], [c['said'] for c in calls])
    f.git('checkout', '-q', '14-under-way')
    calls = f.session('kept', [write_step(os.path.join(f.repo, 'new.txt'))], env=env)
    check('seeded again: a change on the branch under way, whose pass stood, is not held', len(calls) == 1 and not calls[0]['error'] and f.has('new.txt') and len(f.events('held')) == 1, [c['said'] for c in calls])
    check('seeded again: neither start after it seeds the Mac again', len(f.events('baseline-again')) == 1 and len(f.events('baseline')) == 1 and len(f.events('pass-ended')) == 1, kinds(f.events()))


def not_judged():
    """The three places the guard writes a change down and never refuses it: a reviewer's branch
    (one ending -throwaway, or any under review/), a repository under a system temp folder, and an
    agent in a linked worktree on no branch."""
    f = on_branch('throwaway-branch', 'probe-12-throwaway')
    calls = f.session('one', [write_step(os.path.join(f.repo, 'new.txt'))])
    check('a branch ending -throwaway: a change there goes through and is written down as not judged, a reviewer branch',
          len(calls) == 1 and f.has('new.txt') and [e.get('why') for e in f.events('not-judged')] == ['reviewer-branch'] and not f.events('held'), f.events())
    f.git('checkout', '-q', '-b', 'review/12-1-lab-clean')
    calls = f.session('two', [write_step(os.path.join(f.repo, 'lab.txt'))])
    check('a branch under review/ that does not end -throwaway: a change there goes through and is written down as not judged, a reviewer branch',
          len(calls) == 1 and f.has('lab.txt') and [(e.get('why'), e.get('subject', '').endswith('@review/12-1-lab-clean')) for e in f.events('not-judged')][1:] == [('reviewer-branch', True)]
          and not f.events('held'), f.events())
    temp = os.environ.get('BIB_PROOFS_TEMP')
    if temp:
        t = on_branch('temp-repository', root=temp)
        calls = t.session('one', [write_step(os.path.join(t.repo, 'new.txt'))])
        check('a repository under a system temp folder: a change there goes through and is written down as not judged, a scratch repository',
              len(calls) == 1 and t.has('new.txt') and [e.get('why') for e in t.events('not-judged')] == ['scratch-repository'] and not t.events('held'), t.events())
    else:
        say('UNMEASURED: a repository under a system temp folder (BIB_PROOFS_TEMP names no temp folder)')
    w = on_branch('worktree-on-no-branch', 'main')
    loose = worktree(w, 'wt-loose', '--detach')
    calls = w.session('one', [agent_step([write_step(os.path.join(loose, 'probe.txt'))])])
    check('an agent in a linked worktree on no branch: its change goes through and is written down as not judged',
          len(of(calls, 'Write', agent=True)) == 1 and w.has('probe.txt', loose) and [e.get('why') for e in w.events('not-judged')] == ['worktree-on-no-branch'] and not w.events('held'), w.events())


def push_of_what_was_let_through():
    """What an agent built in a linked worktree on no branch is pushed by no session with no pass,
    on no branch or once put on one, and a worktree made again at its path pushes as one nothing
    was let through in."""
    f = on_branch('push-of-what-was-let-through', 'main')
    loose = worktree(f, 'wt-loose', '--detach')

    def push(what):
        return {'tool': 'Bash', 'input': {'command': f'git -C {loose} push origin {what}', 'description': 'Push the branch'}}

    def pushed():
        return f.git('ls-remote', '--heads', 'origin')

    calls = f.session('one', [agent_step([write_step(os.path.join(loose, 'probe.txt')), push('HEAD:refs/heads/quick-fix')])])
    pushes = of(calls, 'Bash', agent=True)
    held = f.events('held')
    check("a push of what was let through: an agent's push from the worktree on no branch it built in is refused, and nothing reaches the remote",
          f.has('probe.txt', loose) and len(pushes) == 1 and HELD in pushes[0]['said'] and 'this pushes from' in pushes[0]['said']
          and [(e.get('why'), e.get('built')) for e in held] == [('push-unpassed', True)] and 'quick-fix' not in pushed(), [c['said'] for c in calls] + f.events())
    f.git('add', 'probe.txt', at=loose)
    f.git('commit', '-q', '-m', 'probe', at=loose)
    f.git('switch', '-q', '-c', 'quick-fix', at=loose)
    calls = f.session('two', [push('quick-fix')])
    held = f.events('held')
    check('a push of what was let through: put on a branch, the same worktree is still refused its push, in another session',
          len(calls) == 1 and HELD in calls[0]['said'] and "where an agent's changes were let through with no pass" in calls[0]['said']
          and [(e.get('why'), e.get('built')) for e in held] == [('push-unpassed', True)] * 2 and 'quick-fix' not in pushed(), [c['said'] for c in calls] + held)
    f.git('worktree', 'remove', '--force', loose)
    f.git('worktree', 'add', '-q', '-b', 'side-job', loose)
    calls = f.session('three', [push('side-job')])
    check('a push of what was let through: a worktree made again at the same path, on a branch nothing was let through in, pushes with no pass',
          len(calls) == 1 and not calls[0]['error'] and HELD not in calls[0]['said'] and 'side-job' in pushed() and len(f.events('held')) == 2
          and not f.events('unjudged'), [c['said'] for c in calls] + f.events())


def beside_other_guards():
    """With the area check, ask before saving and the design round guard loaded beside it, the
    guard's refusal is its own and the claim still clears it."""
    f = on_branch('beside-other-guards', mods=('mod-kit', 'session-registry', 'area-check', 'ask-before-saving', 'design-round-guard', 'bigger-is-better'))
    target = os.path.join(f.repo, 'new.txt')
    calls = f.session('one', [write_step(target), {'tool': B + 'offer', 'input': OFFER}, {'tool': 'AskUserQuestion', 'input': '<<json 1:exactly this input:>>'},
                             {'tool': B + 'claim', 'input': {'offer': '<<1:Offer (\\S+) is stored>>', 'path': f.repo}}, write_step(target)], answer='Bigger (Recommended)')
    log = open(os.path.join(f.dir, 'one.debug.log'), errors='replace').read()
    unseen = [m for m in f.mods if f'hooks module {m}@' not in log or 'loaded' not in log]
    check('a hold beside the other guards: all six mods were seen loading (the control)', not unseen, unseen)
    said = [c['said'] for c in calls]
    check('a hold beside the other guards: the first change is refused by the bigger is better guard', len(calls) == 5 and HELD in said[0], said[:1])
    check('a hold beside the other guards: after the pick and the claim the same change goes through', len(calls) == 5 and not calls[4]['error'] and f.has('new.txt'), said[1:])


def explain_falls_back():
    """Dan asks for the page in a session where no publish of it follows: the guard reads which
    tools that real session has, records what became of the page, and from then on takes only the
    picker that says the page was not shown, where his answer is recorded as given in the picker."""
    f = Fixture('explain-falls-back')
    one = f.session('one', PICK, answer='Explain in a page')
    after = [d for d in f.lines('decisions.jsonl') if d.get('kind') in ('explained', 'page-not-shown')]
    unread = [e for e in f.lines('errors.jsonl') if 'which tools this session has' in str(e.get('doing', ''))]
    check('explain falls back: the guard read the tools of the real session, and wrote one line for the page he asked for',
          len(one) == 2 and not one[1]['error'] and len(after) == 1 and not unread and 'picked' not in kinds(f.lines('decisions.jsonl')),
          [c['said'][:300] for c in one] + kinds(f.lines('decisions.jsonl')) + unread)
    if len(one) != 2 or len(after) != 1:
        return
    # Which of the two it was depends on the tools this build gives a headless session, so it is
    # printed, and both are held to the same rule: no publish came back, so the picker says so.
    no_tool = after[0]['kind'] == 'page-not-shown'
    say(f'  measured: a headless session on this build was answered {after[0]["kind"]}, route {after[0].get("route")!r}, why {after[0].get("why")!r}, and listed {after[0].get("listed")!r}')
    why = 'no-tool' if no_tool else 'no-publish'
    page = os.path.join(f.home, '.claude-bigger-is-better', 'pages')
    check('explain falls back: a page is written only where the session has a tool to publish it with',
          (not os.path.exists(page) or os.listdir(page) == []) if no_tool else len(os.listdir(page)) == 1, after)
    text = one[0]['said']
    plain = json.JSONDecoder().raw_decode(text[text.index('exactly this input:') + len('exactly this input:'):].lstrip())[0]
    two = f.session('two', [{'tool': 'AskUserQuestion', 'input': plain}, {'tool': 'AskUserQuestion', 'input': '<<json 0:exactly this input:>>'}], answer='As asked')
    check('explain falls back: the picker with no word of the page is refused, and the refusal hands over the one that says the page was not shown',
          len(two) == 2 and two[0]['error'] and 'Page not shown: ' in two[0]['said'] and 'Nothing was asked' in two[0]['said'], [c['said'][:400] for c in two])
    picked = [d for d in f.lines('decisions.jsonl') if d.get('kind') == 'picked']
    check('explain falls back: answered in that picker, his pick is recorded as shown in the picker, with why the page was not shown and the question he read',
          len(two) == 2 and not two[1]['error'] and len(picked) == 1 and picked[0].get('picked') == 'asked' and picked[0].get('shown') == 'picker' and picked[0].get('pageNotShown') == why
          and str(picked[0].get('question', '')).split('\n')[-1].startswith('Page not shown: ') and str(picked[0].get('question', '')).startswith(plain['questions'][0]['question'] + '\n'),
          picked or [c['said'][:400] for c in two])


PROOFS = [hold_and_claim, hold_and_exempt, exemption_crossing_its_bar, beside_other_guards, builders_claim, one_agent_two_items,
          merge_hold, away_release, failure_line, slow_judgment, off_switch, baseline, baseline_again, not_judged, push_of_what_was_let_through, explain_falls_back]


def main():
    names = [proof.__name__.replace('_', '-') for proof in PROOFS]
    unknown = [name for name in ONLY if name not in names]
    if unknown:
        # No proof runs: a run that left a misspelled one out would read as that proof passing.
        check(f'every proof named is one of the proofs: {", ".join(unknown)}', False, f'the proofs are {", ".join(names)}, and none ran')
        say(f'PROOFS passed={sum(CHECKS)} failed={len(CHECKS) - sum(CHECKS)}')
        sys.exit(2)
    for proof, name in zip(PROOFS, names):
        if ONLY and name not in ONLY:
            continue
        run_proof(proof, name)
    say(f'PROOFS passed={sum(CHECKS)} failed={len(CHECKS) - sum(CHECKS)}')


if __name__ == '__main__':
    main()
