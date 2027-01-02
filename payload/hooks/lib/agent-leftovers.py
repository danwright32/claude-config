#!/usr/bin/env python3
"""usage: agent-leftovers.py gate    hook payload on stdin; prints action, text, note, unspooled,
                                  held and accepted, each separated by the byte 0x1f. action:
                                  refuse | notice | none. text: what to show. note: what of it to
                                  spool once shown. unspooled: what to spool if it is not shown.
                                  held: the file that holds text until a hand back that showed it
                                  is accepted. accepted: how many were before this one; empty
                                  when showing text now is the last time
       agent-leftovers.py dir <session id>    prints that session's marker folder
       agent-leftovers.py ran <marker file>   prints the command that shell recorded; exit 1 and
                                              nothing when the marker holds none it can read
"""
import ctypes
import itertools
import json
import os
import re
import shlex
import subprocess
import sys
import time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import handbacks  # noqa: E402
import os_clock  # noqa: E402

STARTED = time.monotonic()
CHECK_SECONDS = 10
PS_SECONDS = 5
ANSWER_SECONDS = 3
MAX_REFUSALS = 2
SLACK = 2.0          # seconds either side of a call: a start time is whole seconds
MARK_BYTES = 262144  # a marker longer than this is read as holding no command: the parse is per character
TIE_CALLS = 5        # how many of the agent's latest calls are looked at for a shell that recorded one,
TIE_MARKS = 20       # and how many markers of each call's span, oldest first
PLAIN = re.compile(r'\A[A-Za-z0-9_-]{1,64}\Z')  # \Z, never $: $ also matches before a final line break
BUNDLE = re.compile(r'\A(/.*?\.app/Contents/)(MacOS/)?')
APP_NAMES = {'__CFBundleIdentifier', 'XPC_SERVICE_NAME'}
SESSION_NAME = 'CLAUDE_CODE_SESSION_ID'
APP_OPENING = 60
ISSUE = 'claude-config#3561'


def marks_root():
    """The folder holding every session's marker folder. bash-shell-mark.sh derives the same path
    in bash, and test-agent-leftovers.sh holds the two to one answer. Under a test suite it is never
    this Mac's real record: a suite that names no folder of its own gets one named for its run."""
    root = os.environ.get('AGENT_LEFTOVERS_ROOT')
    if not root:
        name = 'claude-shell-marks-%d' % os.getuid()
        run = re.sub(r'[^A-Za-z0-9_-]', '', os.environ.get('CLAUDE_SUITE_RUN_ID') or '')
        root = os.path.join((os.environ.get('TMPDIR') or '/tmp').rstrip('/'), name + ('-suite-' + run if run else ''))
    return root.rstrip('/')


def state_root():
    return os.path.join(os.path.expanduser('~'), '.claude', 'state', 'agent-leftovers')


def now():
    try:
        return float(os.environ['AGENT_LEFTOVERS_NOW'])
    except (KeyError, ValueError):
        return time.time()


class Unread(Exception):
    """The process table could not be read."""


def run_ps(args, none_is_empty=False):
    try:
        # A command line can hold any byte, so one that is not UTF-8 is replaced rather than
        # raising, which would turn a readable process table into "could not be read".
        r = subprocess.run(['ps'] + args, capture_output=True, text=True, errors='replace',
                           timeout=PS_SECONDS, env=dict(os.environ, LC_ALL='C'))
    except subprocess.TimeoutExpired:
        raise Unread('ps did not answer within %d seconds' % PS_SECONDS)
    except OSError as e:
        raise Unread('ps could not be started (%s)' % e)
    if none_is_empty and r.returncode == 1 and not r.stdout.strip() and not r.stderr.strip():
        return ''  # macOS ps exits 1 and prints nothing when none of the processes asked for is left
    if r.returncode != 0 and not r.stdout.strip():
        raise Unread('ps exited %d%s' % (r.returncode, ': ' + r.stderr.strip()[:200] if r.stderr.strip() else ''))
    return r.stdout


def parse_started(words):
    return os_clock.lstart(' '.join(words))


def read_table():
    stand_in = os.environ.get('AGENT_LEFTOVERS_PS')
    full = {}
    if stand_in is not None:
        try:
            with open(stand_in, encoding='utf-8', errors='replace') as f:
                text = f.read()
        except OSError as e:
            raise Unread('the process table could not be read (%s)' % e.strerror)
        rows = []
        for line in text.splitlines():
            w = line.split()
            if len(w) >= 8 and all(x.isdigit() for x in w[:3]):
                rows.append((int(w[0]), int(w[1]), int(w[2])))
                full[int(w[0])] = (parse_started(w[3:8]), ' '.join(w[8:]))
        detail = lambda pids: {p: full[p] for p in pids if p in full}
    else:
        rows = []
        for line in run_ps(['-axo', 'pid=,ppid=,pgid=']).splitlines():
            w = line.split()
            if len(w) == 3 and all(x.isdigit() for x in w):
                rows.append((int(w[0]), int(w[1]), int(w[2])))

        def detail(pids):
            out = {}
            text = run_ps(['-o', 'pid=,lstart=,command=', '-p', ','.join(str(p) for p in pids)], none_is_empty=True)
            try:
                ahead = os_clock.ahead(now())
            except os_clock.Unread as e:
                raise Unread(str(e))
            for line in text.splitlines():
                w = line.split()
                if len(w) >= 6 and w[0].isdigit():
                    started = parse_started(w[1:6])
                    out[int(w[0])] = (None if started is None else started + ahead, ' '.join(w[6:]))
            return out
    if not rows:
        raise Unread('the process table held no row that could be read')
    return rows, detail


def environ_names(pid):
    stand_in = os.environ.get('AGENT_LEFTOVERS_PS')
    try:
        if stand_in is not None:
            with open(stand_in + '.environ', encoding='utf-8', errors='replace') as f:
                words = json.load(f).get(str(pid), [])
        elif sys.platform == 'darwin':
            ctl_kern, kern_procargs2 = 1, 49
            size = ctypes.c_size_t(1 << 20)
            buf = ctypes.create_string_buffer(size.value)
            if ctypes.CDLL(None).sysctl((ctypes.c_int * 3)(ctl_kern, kern_procargs2, pid), 3, buf, ctypes.byref(size), None, 0) != 0:
                return None
            argc, rest = int.from_bytes(buf.raw[:4], sys.byteorder), buf.raw[4:size.value]
            after_path = rest.partition(b'\0')[2].lstrip(b'\0').split(b'\0')
            words = [os.fsdecode(w) for w in itertools.takewhile(bool, after_path[argc:])]
        else:
            with open('/proc/%d/environ' % pid, 'rb') as f:
                words = [os.fsdecode(w) for w in f.read().split(b'\0') if w]
    except (OSError, ValueError, AttributeError):
        return None
    return {w.partition('=')[0] for w in words} or None


def program_of(pid):
    stand_in = os.environ.get('AGENT_LEFTOVERS_PS')
    try:
        if stand_in is not None:
            with open(stand_in + '.programs', encoding='utf-8', errors='replace') as f:
                return json.load(f).get(str(pid))
        if sys.platform == 'darwin':
            path = ctypes.create_string_buffer(4096)
            size = ctypes.CDLL(None).proc_pidpath(pid, path, len(path))
            return os.fsdecode(path.raw[:size]) if size > 0 else None
        return os.readlink('/proc/%d/exe' % pid)
    except (OSError, ValueError, AttributeError):
        return None


def opened_by_the_system(rows):
    return [pid for pid, parent, pgid in rows if parent == 1 and pid == pgid]


def an_apps_own(members, facts, opened):
    for pid, started, _ in members:
        bundle = BUNDLE.match(program_of(pid) or '')
        if not bundle:
            return False
        names = environ_names(pid)
        if names is not None:
            if SESSION_NAME in names or not names & APP_NAMES:
                return False
            continue
        if bundle.group(2) or not any(
                0 <= started - facts[p][0] <= APP_OPENING and (program_of(p) or '').startswith(bundle.group(1) + 'MacOS/')
                for p in opened if p in facts and facts[p][0] is not None):
            return False
    return True


def rewritten(attachment):
    """The command a PreToolUse hook rewrote a call to, from the transcript's record of that hook's
    answer, or None. The shell is started with the rewritten command, never the one asked for."""
    if attachment.get('type') != 'hook_success' or attachment.get('hookEvent') != 'PreToolUse':
        return None
    try:
        command = json.loads(attachment.get('stdout') or '')['hookSpecificOutput']['updatedInput']['command']
    except (ValueError, KeyError, TypeError):
        return None
    return command if isinstance(command, str) and command else None


def bash_calls(path):
    """The agent's own Bash calls, or None if unreadable: [{'began', 'ended' or None, 'command' as
    the agent asked for it, 'commands': that and every form a hook rewrote it to}]."""
    def stamp(s):
        m = re.match(r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(\.\d+)?Z$', s or '')
        if not m:
            return None
        import calendar
        return calendar.timegm(tuple(int(x) for x in m.groups()[:6]) + (0, 0, 0)) + float(m.group(7) or 0)
    calls = {}
    rewrites = {}
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            for line in f:
                if '"tool_use' not in line and '"tool_result"' not in line and 'updatedInput' not in line:
                    continue
                try:
                    o = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(o, dict):
                    continue
                if isinstance(o.get('attachment'), dict):
                    command = rewritten(o['attachment'])
                    if command is not None and isinstance(o['attachment'].get('toolUseID'), str):
                        rewrites.setdefault(o['attachment']['toolUseID'], []).append(command)
                    continue
                if not isinstance(o.get('message'), dict):
                    continue
                content = o['message'].get('content')
                at = stamp(o.get('timestamp'))
                if not isinstance(content, list) or at is None:
                    continue
                for b in content:
                    if not isinstance(b, dict):
                        continue
                    if b.get('type') == 'tool_use' and b.get('name') == 'Bash' and isinstance(b.get('id'), str):
                        inp = b.get('input') if isinstance(b.get('input'), dict) else {}
                        calls[b['id']] = {'began': at, 'ended': None, 'command': str(inp.get('command') or '')}
                    elif b.get('type') == 'tool_result' and b.get('tool_use_id') in calls:
                        calls[b['tool_use_id']]['ended'] = at
    except OSError:
        return None
    for tool_id, call in calls.items():
        call['commands'] = [call['command']] + rewrites.get(tool_id, [])
    return list(calls.values())


def shell_command(path):
    """The command the shell that made this marker was started to run, or None when the marker
    holds none that can be read. Claude Code starts a Bash tool shell with one string: the
    snapshot, the env file's lines, some options, then `eval` and the command as ONE quoted word.
    So the command is the word after the last top level `eval`: an eval inside the command sits
    within that one word, and an env file line that uses eval comes before it."""
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            text = f.read(MARK_BYTES + 1)
    except OSError:
        return None
    if not text or len(text) > MARK_BYTES:
        return None
    try:
        words = shlex.split(text)
    except ValueError:
        return None
    at = [i for i, word in enumerate(words[:-1]) if word == 'eval']
    return (words[at[-1] + 1] or None) if at else None


class Marks:
    """This session's markers, each read no further than a question needs."""

    def __init__(self, folder):
        self.folder, self.made, self.commands, self.tied, self.listed = folder, None, {}, None, True

    def command(self, name):
        name = str(name)
        if name not in self.commands:
            self.commands[name] = shell_command(os.path.join(self.folder, name))
        return self.commands[name]

    def between(self, first, last):
        """The names of the markers made in that span, oldest first."""
        if self.made is None:
            self.made = []
            try:
                for entry in os.scandir(self.folder):
                    if entry.name.isdigit():
                        try:
                            self.made.append((entry.stat().st_mtime, entry.name))
                        except OSError:
                            continue  # gone since it was listed
            except OSError:
                self.listed = False
            self.made.sort()
        return [name for made, name in self.made if first <= made <= last]

    def started_with(self, command, first, last):
        """How many shells made in that span recorded that command, or None when the folder could
        not be listed, which is no count and never a count of none."""
        names = self.between(first, last)
        return sum(1 for name in names if self.command(name) == command) if self.listed else None

    def ties(self, calls, span):
        """Did any shell record a command of the agent's own while that call ran? The control for
        reading a recorded command the agent did not ask for as another agent's: where no command
        of the agent's can be matched to a shell at all, the match is what failed (the start
        string's shape changed, or the transcript's), and a mismatch then proves nothing."""
        if self.tied is None:
            self.tied = False
            for call in sorted(calls, key=lambda c: c['began'], reverse=True)[:TIE_CALLS]:
                if any(self.command(name) in call['commands'] for name in self.between(*span(call))[:TIE_MARKS]):
                    self.tied = True
                    break
        return self.tied


def et(t):
    try:
        from datetime import datetime
        from zoneinfo import ZoneInfo
        d = datetime.fromtimestamp(t, ZoneInfo('America/New_York'))
        return '%d:%02d:%02d %s ET on %s' % ((d.hour % 12) or 12, d.minute, d.second, 'AM' if d.hour < 12 else 'PM', d.strftime('%Y-%m-%d'))
    except Exception:
        return time.strftime('%H:%M:%S UTC on %Y-%m-%d', time.gmtime(t))


def short(s, n):
    s = ' '.join(str(s).split())
    return s if len(s) <= n else s[:n - 3] + '...'


def survey(session, transcript):
    """What the stopping agent left. Returns a dict:

    state     'ok', or why nothing could be told: 'unread', 'unrecorded', 'no-transcript'
    why       the reason in words, for a state other than 'ok'
    mine      [{pid, pgid, started, command, call}]  the agent's own leftovers
    unsure    [{pid, pgid, started, command, why}]  tied to the session and unplaced: nothing ties
              it to the agent or to another; why is a key of UNPLACED
    """
    out = {'state': 'ok', 'why': '', 'mine': [], 'unsure': []}
    try:
        rows, detail = read_table()
    except Unread as e:
        return dict(out, state='unread', why=str(e))
    folder = os.path.join(marks_root(), session)
    if not os.path.isdir(folder):
        return dict(out, state='unrecorded', why='its marker folder %s is not there' % folder)
    alive = {pid for pid, _, _ in rows}
    groups = {}
    for pid, _, pgid in rows:
        if pgid > 1 and pgid not in alive:
            groups.setdefault(pgid, []).append(pid)
    tied = {}
    for pgid in groups:
        try:
            tied[pgid] = os.stat(os.path.join(folder, str(pgid))).st_mtime
        except OSError:
            continue
    if not tied:
        return out
    try:
        opened = opened_by_the_system(rows)
        facts = detail([p for g in tied for p in groups[g]] + opened)
    except Unread as e:
        return dict(out, state='unread', why=str(e))
    calls = bash_calls(transcript) if transcript else None
    at = now()
    span = lambda c: (c['began'] - SLACK, (c['ended'] if c['ended'] is not None else at) + SLACK)
    marks = Marks(folder)
    for pgid, made in sorted(tied.items()):
        members = [(p,) + facts[p] for p in groups[pgid] if p in facts and facts[p][0] is not None]
        if not members:
            continue  # they ended between the two reads
        oldest = min(m[1] for m in members)
        if oldest < made - SLACK:
            continue  # older than the shell that made the marker: not that shell's
        rows_out = [{'pid': p, 'pgid': pgid, 'started': s, 'command': c} for p, s, c in sorted(members)]
        if calls is None:
            if an_apps_own(members, facts, opened):
                continue
            out['unsure'] += [dict(r, why='no-transcript') for r in rows_out]
            out['state'], out['why'] = 'no-transcript', 'the transcript of the agent (%s) could not be read' % (transcript or 'none named')
            continue
        running = [c for c in calls if span(c)[0] <= made <= span(c)[1]]
        if not running:
            continue  # no command of the agent's was running: another agent's, or this conversation's own
        ran = marks.command(pgid)
        own = [c for c in running if ran is not None and ran in c['commands']]
        if ran is None:
            why = 'no-command'
        elif not own:
            matched = marks.ties(calls, span)
            if not marks.listed:
                why = 'unlisted'
            elif matched:
                continue  # the shell recorded a command the agent did not ask for: another's, as above
            else:
                why = 'untied'
        else:
            # Every call of that command whose span runs into this one's is counted with it, and
            # the shells over all of their spans: the same command asked for twice running leaves
            # two shells a moment apart, and both are the agent's.
            chain = list(own)
            first, last = min(span(c)[0] for c in chain), max(span(c)[1] for c in chain)
            grew = True
            while grew:
                grew = False
                for c in calls:
                    if ran in c['commands'] and not any(c is x for x in chain) and span(c)[0] <= last and span(c)[1] >= first:
                        chain.append(c)
                        first, last = min(first, span(c)[0]), max(last, span(c)[1])
                        grew = True
            shells = marks.started_with(ran, first, last)
            if shells is None:
                why = 'unlisted'
            elif shells > len(chain):
                why = 'shared'
            elif oldest > max(span(c)[1] for c in own):
                why = 'late'
            else:
                out['mine'] += [dict(r, call=own[0]) for r in rows_out]
                continue
        if not an_apps_own(members, facts, opened):
            out['unsure'] += [dict(r, why=why) for r in rows_out]
    return out


# Why a process tied to the session could not be placed, each completing "... a shell this
# session's Bash tool started, and <why>". %s is the agent's id. The order is the order said in.
UNPLACED = {
    'no-transcript': 'the transcript of agent %s could not be read, so whether a command of its own started that shell could not be told',
    'no-command': 'that shell recorded no command the check could read (a shell started before commands were recorded, or a '
                  'group a time limit runner recorded), so whether the command of agent %s\'s running at the time or another '
                  'agent\'s started it could not be told',
    'unlisted': 'this session\'s marker folder could not be listed, so the other shells started while that command of agent '
                '%s\'s was running could not be read, and whose shell it was could not be told',
    'shared': 'more shells of this session were started with that same command at that time than agent %s made calls of it, '
              'so which shell was its own could not be told',
    'untied': 'that shell recorded a command the transcript of agent %s does not show, and none of agent %s\'s own commands '
              'could be matched to any shell this session recorded, so the match may not be working and whose shell it was '
              'could not be told',
    'late': 'that shell ran a command of agent %s\'s, but every process left in its group started after the command ended, '
            'so whether the group is still that command\'s or a later one given the same number could not be told',
}


def line_of(p):
    return 'pid %d, started %s: %s' % (p['pid'], et(p['started']), short(p['command'], 160))


def key(p):
    """What a process is settled by: its id AND its start, since an id is given out again, and a
    later process given a settled one's number has been neither named nor said."""
    return '%d@%d' % (p['pid'], int(p['started']))


def load_state(path):
    try:
        # Strict: a state file holding a byte that is not UTF-8 is not this reader's, and the
        # UnicodeDecodeError it raises is a ValueError, so it reads as no state at all.
        with open(path, encoding='utf-8', errors='strict') as f:
            s = json.load(f)
        if isinstance(s, dict):
            return {'refusals': int(s.get('refusals') or 0), 'settled': [str(x) for x in s.get('settled') or []]}
    except (OSError, ValueError, TypeError):
        pass
    return {'refusals': 0, 'settled': []}


def save_state(path, state):
    """True when kept. A state that cannot be kept must never turn into a refusal for ever."""
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        tmp = '%s.%d' % (path, os.getpid())
        # Strict: json.dump escapes everything outside ASCII, so nothing here can fail to encode.
        with open(tmp, 'w', encoding='utf-8', errors='strict') as f:
            json.dump(state, f)
        os.replace(tmp, path)
        return True
    except OSError:
        return False


def once(path):
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        os.close(os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600))
        return True
    except FileExistsError:
        return False
    except OSError:
        return True


def not_yet_shown(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            text, unspooled, accepted = (f.read().split('\x1f') + ['', ''])[:3]
        return text, unspooled, int(accepted) if accepted.isdigit() else None
    except OSError:
        return '', '', None


def accepted_handbacks(transcript, wait):
    until = min(time.monotonic() + ANSWER_SECONDS, STARTED + CHECK_SECONDS)
    found = handbacks.read(transcript, until)
    if found and wait:
        found = handbacks.until_answered(found, lambda deadline: handbacks.read(transcript, deadline), until - time.monotonic())
    return len(found.reports) if found else None


def hold(path, text, unspooled, accepted):
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        tmp = '%s.%d' % (path, os.getpid())
        with open(tmp, 'w', encoding='utf-8', errors='replace') as f:
            f.write('\x1f'.join([text, unspooled, accepted]))
        os.replace(tmp, path)
        return path
    except OSError:
        return ''


def joined(*parts):
    return ' '.join(p for p in parts if p)


def gate(payload):
    agent = payload.get('agent_id')
    session = payload.get('session_id')
    if not isinstance(agent, str) or not agent:
        return ('none',)
    event = payload.get('hook_event_name')
    handback = event == 'PreToolUse' and payload.get('tool_name') == 'SubagentHandback'
    if not handback and event != 'SubagentStop':
        return ('none',)
    if not isinstance(session, str) or not PLAIN.match(session) or not PLAIN.match(agent):
        return 'notice', ('LEFTOVER PROCESS CHECK DID NOT RUN: the hook payload names no session or agent this check can read '
                          '(session %r, agent %r), so what the agent left running could not be told (%s).' % (session, agent, ISSUE)),
    transcript = payload.get('agent_transcript_path') or ''
    if not transcript and isinstance(payload.get('transcript_path'), str) and payload['transcript_path'].endswith('.jsonl'):
        transcript = '%s/subagents/agent-%s.jsonl' % (payload['transcript_path'][:-6], agent)
    found = survey(session, transcript)
    root = state_root()
    said_dir = os.path.join(root, 'said')
    state_path = os.path.join(root, 'agents', '%s.%s.json' % (session, agent))
    held_path = os.path.join(root, 'agents', '%s.%s.unsaid' % (session, agent))
    notes, acts = [], []

    if found['state'] == 'unread':
        if once(os.path.join(said_dir, '%s.unread' % session)):
            notes.append('LEFTOVER PROCESS CHECK COULD NOT TELL what agent %s left running: %s. This is said once a session; '
                         'every later agent of this session whose check fails the same way goes unchecked too (%s).' % (agent, found['why'], ISSUE))
    elif found['state'] == 'unrecorded':
        if once(os.path.join(said_dir, '%s.unrecorded' % session)):
            notes.append('LEFTOVER PROCESS CHECK COULD NOT TELL what agent %s left running: this session\'s Bash commands are not recorded (%s), '
                         'which is so for a session that started before hooks/bash-shell-mark.sh was installed. This is said once a session; '
                         'a new session records them (%s).' % (agent, found['why'], ISSUE))

    state = load_state(state_path)
    settled = set(state['settled'])
    mine = [p for p in found['mine'] if key(p) not in settled]

    action, text = 'none', ''
    if mine:
        tool_input = payload.get('tool_input') if isinstance(payload.get('tool_input'), dict) else {}
        report = str(tool_input.get('message') or '') if handback else ''
        named = {key(p) for p in mine if re.search(r'(?<![0-9])%d(?![0-9])' % p['pid'], report)}
        unnamed = [p for p in mine if key(p) not in named]
        settled |= named
        if handback and unnamed and state['refusals'] < MAX_REFUSALS:
            state['refusals'] += 1
            lines = []
            for p in unnamed:
                lines.append('  %s' % line_of(p))
                lines.append('    from your Bash command begun %s, matched to the command its shell recorded: %s'
                             % (et(p['call']['began']), short(p['call']['command'], 120)))
            text = ('REFUSED (agent-leftovers-gate.sh): %d process%s your commands started %s still running.\n%s\n'
                    'Stop each one you do not need by its process id (kill %d, then ps -p %d to see it has gone), or keep it and '
                    'name its process id in your report with why it stays. Then hand back again. Nothing was stopped for you, and '
                    'a report that still names none of them is let through on attempt %d and said to Dan (%s).'
                    % (len(unnamed), '' if len(unnamed) == 1 else 'es', 'is' if len(unnamed) == 1 else 'are', '\n'.join(lines),
                       unnamed[0]['pid'], unnamed[0]['pid'], MAX_REFUSALS + 1, ISSUE))
            action = 'refuse'
        elif unnamed:
            acts.append('LEFTOVER PROCESS CHECK: agent %s left %d process%s its commands started still running: %s. '
                         'Nothing was stopped. Stop each with kill and its process id once you have checked it is not needed (%s).'
                         % (agent, len(unnamed), '' if len(unnamed) == 1 else 'es', '; '.join(line_of(p) for p in unnamed), ISSUE))
            settled |= {key(p) for p in unnamed}

    if action == 'refuse' or settled != set(state['settled']):
        state['settled'] = sorted(settled)
        if not save_state(state_path, state) and action == 'refuse':
            action, text = 'none', ''
            acts.append('LEFTOVER PROCESS CHECK: agent %s left %d process%s its commands started still running (%s), and the check '
                         'could not keep count of its refusals under %s, so the hand back was let through. Nothing was stopped (%s).'
                         % (agent, len(mine), '' if len(mine) == 1 else 'es', '; '.join(line_of(p) for p in mine), root, ISSUE))
    if action == 'refuse':
        return action, text

    unsure = [p for p in found['unsure'] if key(p) not in settled and once(os.path.join(said_dir, '%s.unplaced.%s' % (session, key(p))))]
    for why in UNPLACED:
        some = [p for p in unsure if p['why'] == why]
        if some:
            one = len(some) == 1
            acts.append('LEFTOVER PROCESS CHECK: %d process%s still running could not be placed: %s. %s in a process group '
                         'numbered for a shell this session\'s Bash tool started, and %s. Nothing was stopped, and nothing shows '
                         'agent %s started %s. Stop one only once you have checked that no agent still running started it and '
                         'that it is not needed. This is said once in a session for each process (%s).'
                         % (len(some), '' if one else 'es', '; '.join(line_of(p) for p in some), 'It is' if one else 'Each is',
                            UNPLACED[why].replace('%s', agent), agent, 'it' if one else 'any of them', ISSUE))
    earlier, owed, before = not_yet_shown(held_path)
    fresh = joined(*acts, *notes)
    if not earlier and not fresh:
        return ('none',)
    accepted = accepted_handbacks(transcript, wait=bool(earlier) and not handback)
    if None not in (before, accepted) and accepted > before:
        earlier = owed = ''
    text = joined(earlier, fresh)
    if not text:
        return ('none',)
    unspooled = joined(owed, fresh)
    count = str(accepted) if handback and accepted is not None else ''
    return 'notice', text, joined(owed, *acts), unspooled, hold(held_path, text, unspooled, count), count


def main(argv):
    # A payload can carry an escaped lone surrogate that survives the parse into the answer's
    # text, and writing it out strictly would raise and lose the whole answer.
    sys.stdout.reconfigure(errors='replace')
    if len(argv) == 3 and argv[1] == 'dir' and PLAIN.match(argv[2]):
        print(os.path.join(marks_root(), argv[2]))
        return 0
    if len(argv) == 3 and argv[1] == 'ran':
        command = shell_command(argv[2])
        if command is None:
            return 1
        sys.stdout.write(command + '\n')
        return 0
    if len(argv) == 2 and argv[1] == 'gate':
        try:
            payload = json.loads(sys.stdin.buffer.read().decode('utf-8', 'replace'))
        except ValueError:
            return 3
        if not isinstance(payload, dict):
            return 3
        answer = gate(payload)
        sys.stdout.write('\x1f'.join(answer + ('',) * (6 - len(answer))))
        return 0
    sys.stderr.write(__doc__)
    return 64


if __name__ == '__main__':
    sys.exit(main(sys.argv))
