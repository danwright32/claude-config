#!/usr/bin/env python3
"""usage: agent-scratch.py gate    hook payload on stdin; prints action, text and note, each
                                separated by the byte 0x1f: refuse | notice | none
"""
import calendar
import datetime
import fcntl
import glob
import importlib.util
import itertools
import json
import os
import re
import shlex
import subprocess
import sys
import time
import zoneinfo

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import session_record  # noqa: E402

ANSWER_WAITS = session_record.WAITS + (1.0,)
MAX_REFUSALS = 2
SLACK = 2.0
STARTED = time.monotonic()
ALL_SECONDS = 25
BOUNDS = {'AGENT_SCRATCH_READ_SECONDS': 3, 'AGENT_SCRATCH_SECONDS': 6, 'AGENT_SCRATCH_DISK_SECONDS': 3,
          'AGENT_SCRATCH_SCAN_SECONDS': 2, 'AGENT_SCRATCH_LOCK_SECONDS': 1}
PLAIN = re.compile(r'\A[A-Za-z0-9_-]{1,64}\Z')
ISSUE = 'claude-config#4056'
ARCHIVE = re.compile(r'\.(tar|tar\.gz|tgz|zip|bundle)\Z')
HOOKS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NAME = r'[^/\s"\'\\;|&)<>$`*?\[\]{},:]+'
FILE_WRITERS = {'Write': 'file_path', 'Edit': 'file_path', 'MultiEdit': 'file_path', 'NotebookEdit': 'notebook_path'}
NEVER_RAN = re.compile(r'\A\W*(PreToolUse:\w+ hook|Permission (to|for) )')


def env_num(name, default):
    try:
        v = float(os.environ[name])
        return v if v >= 0 else default
    except (KeyError, ValueError):
        return default


def left(name):
    spent = env_num('AGENT_GATE_SPENT', 0) + time.monotonic() - STARTED
    return max(0, min(env_num(name, BOUNDS[name]), ALL_SECONDS - spent))


def now():
    return env_num('AGENT_SCRATCH_NOW', time.time())


def human(b):
    for unit, size in (('GB', 1 << 30), ('MB', 1 << 20)):
        if b >= size:
            return '%.1f %s' % (b / size, unit)
    return '%.1f KB' % (b / 1024.0)


def et(t):
    return datetime.datetime.fromtimestamp(t, zoneinfo.ZoneInfo('America/New_York')).strftime('%b %-d, %-I:%M %p ET')


def temp_roots():
    raw = os.environ.get('AGENT_SCRATCH_TMP')
    if raw is None:
        uid = os.getuid()
        raw = '/private/tmp/claude-%d:/tmp/claude-%d' % (uid, uid)
    seen, out = set(), []
    for r in raw.split(':'):
        if r and os.path.isdir(r) and os.path.realpath(r) not in seen:
            seen.add(os.path.realpath(r))
            out.append(r)
    return out


def own_transcript(payload, agent):
    own, parent = payload.get('agent_transcript_path'), payload.get('transcript_path')
    if isinstance(own, str) and os.path.isfile(own):
        return own
    if isinstance(parent, str) and parent.endswith('.jsonl'):
        folder = os.path.join(parent[:-len('.jsonl')], 'subagents')
        name = 'agent-%s.jsonl' % agent
        return min(glob.glob(os.path.join(glob.escape(folder), '**', name), recursive=True), default=os.path.join(folder, name))
    return ''


def agent_transcripts(transcript):
    folder = os.path.dirname(transcript)
    above = folder
    while os.path.basename(above) not in ('subagents', ''):
        above = os.path.dirname(above)
    if os.path.basename(above) == 'subagents':
        return glob.glob(os.path.join(glob.escape(above), '**', 'agent-*.jsonl'), recursive=True)
    return glob.glob(os.path.join(glob.escape(folder), '*.jsonl'))


def recorded_scratchpad(transcript, deadline):
    last = None
    try:
        with open(transcript, encoding='utf-8', errors='replace') as fh:
            for line in fh:
                if time.monotonic() > deadline:
                    return last, False
                if '"scratchpadDirectory"' not in line:
                    continue
                try:
                    told = json.loads(line)['attachment']
                    path = told['snapshot']['scratchpadDirectory'] if told['type'] == 'environment' else None
                except (ValueError, KeyError, TypeError):
                    continue
                if isinstance(path, str) and os.path.basename(path) == 'scratchpad':
                    last = path
    except OSError:
        return last, False
    return last, True


def find_scratchpad(session, transcript, deadline):
    roots = temp_roots()
    told, read = recorded_scratchpad(transcript, deadline)
    if told and any(os.path.realpath(told).startswith(os.path.realpath(r) + os.sep) for r in roots):
        return told, read
    for root in roots:
        for d in glob.glob(os.path.join(glob.escape(root), '*', session)):
            if os.path.isdir(d):
                return os.path.join(d, 'scratchpad'), read
    return None, read


def is_copy(d, names):
    return 'claude-sync' in names or '.git' in names or ('payload' in names and os.path.isdir(os.path.join(d, 'payload', 'hooks')))


def is_folder(entry):
    try:
        return entry.is_dir(follow_symlinks=False)
    except OSError:
        return False


def measure(sp, deadline, first=()):
    folders, bad, stopped, seen = {}, 0, False, set()
    try:
        entries = sorted(os.scandir(sp), key=lambda e: (e.name not in first, e.name))
    except OSError:
        return None, 1, False
    for entry in entries:
        name = entry.name
        top = os.path.join(sp, name)
        f = {'bytes': 0, 'copy': 0, 'archive': 0, 'newest': 0.0, 'loose': not is_folder(entry), 'partial': False, 'reached': not stopped}
        folders[name] = f
        if stopped:
            f['partial'] = True
            continue
        missed = []

        def unread(e):
            if not isinstance(e, FileNotFoundError):
                missed.append(e)

        try:
            st = os.lstat(top)
        except FileNotFoundError:
            del folders[name]
            continue
        except OSError:
            bad += 1
            f['partial'] = True
            continue
        f['newest'] = st.st_ctime
        if not os.path.isdir(top) or os.path.islink(top):
            f['loose'] = True
            f['bytes'] = st.st_blocks * 512
            if ARCHIVE.search(name):
                f['archive'] = f['bytes']
            continue
        copies = []
        for d, dirs, files in os.walk(top, onerror=unread):
            if time.monotonic() > deadline:
                stopped = f['partial'] = True
                break
            if is_copy(d, set(dirs) | set(files)):
                copies.append(d + os.sep)
            in_copy = any((d + os.sep).startswith(c) for c in copies)
            for n, counted in [(n, False) for n in dirs] + [(n, True) for n in files]:
                if time.monotonic() > deadline:
                    stopped = f['partial'] = True
                    break
                p = os.path.join(d, n)
                try:
                    s = os.lstat(p)
                except OSError as e:
                    unread(e)
                    continue
                f['newest'] = max(f['newest'], s.st_ctime)
                if counted:
                    if (s.st_dev, s.st_ino) in seen:
                        continue
                    seen.add((s.st_dev, s.st_ino))
                    b = s.st_blocks * 512
                    f['bytes'] += b
                    if in_copy:
                        f['copy'] += b
                    elif ARCHIVE.search(n):
                        f['archive'] += b
        if missed:
            bad += len(missed)
            f['partial'] = True
    return folders, bad, stopped


def stamp(s):
    m = re.match(r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)', s or '')
    return calendar.timegm(tuple(int(x) for x in m.groups()) + (0, 0, 0)) if m else None


def spellings(sp):
    out = {sp, os.path.normpath(sp), os.path.realpath(sp)}
    return out | {p[len('/private'):] for p in out if p.startswith('/private/tmp/')}


def folder_of(path, places):
    path = os.path.normpath(path)
    for sp in places:
        if path.startswith(sp + '/'):
            name = path[len(sp) + 1:].split('/')[0]
            return name if re.fullmatch(NAME, name) else None
    return None


def plain(raw):
    try:
        words = shlex.split(raw)
    except ValueError:
        return None
    return words[0] if len(words) == 1 and not re.search(r'[$`]|[<>]\(', raw) else None


def placed(raw, base):
    word = plain(raw)
    if word in (None, '', '-') or word.startswith('~') or (base is None and not word.startswith('/')):
        return None
    return os.path.join(base or '/', word)


def beneath(folder, raw):
    if not folder or (plain(raw) or '').startswith(('/', '~')):
        return raw
    return folder.rstrip('/') + '/' + raw


COPY_LONGS = ('recursive force interactive no-clobber verbose archive dereference no-dereference update no-target-directory '
              'parents preserve no-preserve remove-destination sparse reflink symbolic link one-file-system '
              'strip-trailing-slashes backup directory compare strip logical physical relative')
RSYNC_LONGS = ('archive verbose quiet compress recursive relative no-relative links no-links copy-links copy-unsafe-links '
               'safe-links hard-links perms no-perms chmod owner no-owner group no-group times no-times omit-dir-times '
               'devices specials acls xattrs executability delete delete-before delete-during delete-after delete-excluded '
               'force ignore-times size-only checksum update inplace append sparse whole-file no-whole-file existing '
               'ignore-existing ignore-errors remove-source-files numeric-ids partial progress stats human-readable '
               'itemize-changes one-file-system cvs-exclude prune-empty-dirs from0 protect-args dirs fuzzy backup '
               'dry-run list-only')
RSYNC_VALUED = ('exclude include filter exclude-from include-from files-from rsh rsync-path temp-dir compare-dest copy-dest '
                'link-dest backup-dir suffix max-size min-size timeout contimeout bwlimit port password-file log-file '
                'out-format info debug block-size max-delete modify-window compress-level usermap groupmap chown')
DITTO_LONGS = ('rsrc norsrc extattr noextattr qtn noqtn acl noacl nocache keepParent sequesterRsrc hfsCompression '
               'nohfsCompression preserveHFSCompression nopreserveHFSCompression persistRootless nopersistRootless '
               'password clone noclone')
TAR_FLAGS, TAR_VALUED = 'cxtruABhHJjLlmnopPqRSUvwZzka0OeyEi', 'bCfTXIs'
TAR_LONGS = ('create extract get list append update gzip gunzip ungzip bzip2 xz zstd lzma compress auto-compress verbose '
             'to-stdout keep-old-files overwrite preserve-permissions same-permissions same-owner no-same-owner '
             'no-same-permissions numeric-owner absolute-names dereference totals xattrs no-xattrs acls no-acls no-fflags '
             'no-mac-metadata one-file-system no-recursion wildcards anchored null sparse ignore-failed-read')
TAR_LONG_VALUED = ('file directory exclude exclude-from files-from strip-components transform format options '
                   'use-compress-program owner group mtime uid gid uname gname include newer sort mode pax-option')
CURL_LONGS = ('silent show-error location fail fail-with-body compressed insecure get head include verbose remote-name '
              'remote-name-all remote-header-name create-dirs http1.1 http2 progress-bar no-progress-meter globoff parallel '
              'retry-all-errors retry-connrefused no-buffer disable ipv4 ipv6 basic digest anyauth')
CURL_VALUED = ('output output-dir header data data-raw data-binary data-urlencode data-ascii request url user user-agent '
               'max-time connect-timeout retry retry-delay retry-max-time write-out cookie cookie-jar form form-string proxy '
               'cacert cert key range referer upload-file dump-header config json limit-rate time-cond max-redirs resolve '
               'noproxy continue-at stderr')
WGET_LONGS = ('quiet no-verbose verbose continue timestamping no-check-certificate no-clobber recursive no-parent '
              'no-directories no-host-directories force-directories page-requisites convert-links mirror show-progress '
              'content-disposition server-response trust-server-names no-cache spider')
WGET_VALUED = ('output-document directory-prefix output-file append-output tries timeout wait user-agent header user password '
               'post-data post-file input-file accept reject level limit-rate progress cut-dirs max-redirect domains')
CLONE_LONGS = ('local no-local no-hardlinks shared no-checkout quiet verbose progress bare mirror dissociate single-branch '
               'no-single-branch tags no-tags recurse-submodules recursive shallow-submodules no-shallow-submodules '
               'remote-submodules no-remote-submodules sparse reject-shallow no-reject-shallow also-filter-submodules')
CLONE_VALUED = ('depth branch revision origin reference reference-if-able upload-pack template config shallow-since '
                'shallow-exclude separate-git-dir filter jobs server-option bundle-uri ref-format')


def command_reader():
    spec = importlib.util.spec_from_file_location('call_reading', os.path.join(HOOKS, 'lib', 'call-reading.py'))
    cr = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cr)

    def writes(raws):
        return cr.Roles([(raw, cr.WRITE) for raw in raws])

    def parsed(args, flags='', valued='', longs='', long_valued=''):
        words = [cr.Word(w.raw, 0, 0, w.raw, []) if w.literal is None and w.raw.startswith('-') else w for w in args]
        return cr.options(words, flags, {c: c for c in valued}, ['--' + n for n in longs.split()],
                          {'--' + n: '--' + n for n in long_valued.split()})

    def given(got, *names):
        return [raw for raw, name in got if name in names and plain(raw) != '-']

    def local(raws):
        return [raw for raw in raws if not re.match(r'[^/]*:', plain(raw) or '')]

    def source_name(word, bare=False):
        source = re.sub(r'/\.git\Z', '', (plain(word.raw) or '').rstrip('/'))
        name = re.sub(r'\.(git|bundle)\Z', '', re.split('[/:]', source)[-1])
        return [] if name in ('', '.', '..', '~') else [shlex.quote(name + ('.git' if bare else ''))]

    def copier(flags, valued='', link=False, folders=False):
        def spec(args):
            pos, got, used = parsed(args, flags, 't' + valued, COPY_LONGS, 'target-directory suffix mode owner group')
            into = given(got, 't', '--target-directory')
            if folders and used & {'d', '--directory'}:
                return writes(w.raw for w in pos)
            if link and len(pos) == 1 and not into:
                return writes(source_name(pos[0]))
            return writes(into[-1:] or [w.raw for w in pos[-1:] if len(pos) > 1])
        return spec

    def rsync(args):
        pos, _, used = parsed(args, 'vqcabRudlLkKHpEXAogDtUNOJSnWxyzhPi0468CFmrIs', 'efBTM', RSYNC_LONGS, RSYNC_VALUED)
        return writes([] if used & {'n', '--dry-run', '--list-only'} else local(w.raw for w in pos[-1:] if len(pos) > 1))

    def ditto(args):
        pos, _, _ = parsed(args, 'vVXckxzjKNAHq', '', DITTO_LONGS, 'arch bom outBom lang zlibCompressionLevel')
        return writes(w.raw for w in pos[-1:] if len(pos) > 1)

    def tar(args):
        first, rest, got, used = (args[0].literal or '') if args else '', list(args), [], set()
        if re.fullmatch(r'[A-Za-z]+', first):
            if not set(first) <= set(TAR_FLAGS + TAR_VALUED) or len(rest) <= sum(c in TAR_VALUED for c in first):
                raise cr.Unknown('a tar option this reading does not know')
            rest, used = rest[1:], set(first)
            got = [(rest.pop(0).raw, c) for c in first if c in TAR_VALUED]
        _, more, also = parsed(rest, TAR_FLAGS, TAR_VALUED, TAR_LONGS, TAR_LONG_VALUED)
        got, used = got + more, used | also
        if used & {'c', 'r', 'u', '--create', '--append', '--update'}:
            return writes(local(given(got, 'f', '--file')))
        if not used & {'x', '--extract', '--get'} or used & {'O', '--to-stdout'}:
            return writes([])
        into = given(got, 'C', '--directory')
        return writes(into if len(into) == 1 else [] if into else ['.'])

    def curl(args):
        _, got, _ = parsed(args, '012346aBfgGiIjJkKlLMnNOpqRsSvVZ#', 'AbcCdDeEFhHmoPQrtTuUwxXyYz', CURL_LONGS, CURL_VALUED)
        into = given(got, '--output-dir')[-1:]
        return writes(beneath(into[0], './' + raw) if into else raw for raw in given(got, 'o', '--output'))

    def wget(args):
        _, got, used = parsed(args, 'bcdEFhHkKLmnNpqrSvVx46', 'aABDeIilOoPQRtTUwX', WGET_LONGS, WGET_VALUED)
        if '--spider' in used:
            return writes([])
        return writes(given(got, 'O', '--output-document') if used & {'O', '--output-document'}
                      else given(got, 'P', '--directory-prefix'))

    def unzip(args):
        pos, got, used = parsed(args, 'fuovnqajCLMXKDVWUx:^$/sltpZTzch0123456789', 'dP')
        if not pos or used & set('ltpZTzchv'):
            return writes([])
        return writes(given(got, 'd') or ([] if 'd' in used else ['.']))

    def mktemp(args):
        pos, got, used = parsed(args, 'dqu', 'pt', 'directory dry-run quiet', 'tmpdir suffix')
        if used & {'u', '--dry-run'} or any(w.literal == '--tmpdir' for w in args):
            return writes([])
        return writes(given(got, 'p', '--tmpdir') if used & {'p', '--tmpdir'} else [w.raw for w in pos])

    known = cr.TABLE['git']

    def git(args):
        rest, base = list(args), ''
        while len(rest) > 1 and rest[0].literal in ('-C', '-c'):
            if rest[0].literal == '-C':
                base = beneath(base, rest[1].raw)
            rest = rest[2:]
        verb, rest = (rest[0].literal, rest[1:]) if rest else ('', [])
        if verb == 'archive':
            _, got, _ = parsed(rest, 'vl0123456789', 'o', 'worktree-attributes list verbose',
                               'output format prefix remote exec add-file add-virtual-file mtime')
            out = given(got, 'o', '--output')
        elif verb == 'clone':
            pos, got, used = parsed(rest, 'lsnqv46', 'jobuc', CLONE_LONGS, CLONE_VALUED)
            out = given(got, '--separate-git-dir')
            if len(pos) == 1:
                out += source_name(pos[0], bool(used & {'--bare', '--mirror'}))
            elif len(pos) == 2:
                out.append(pos[1].raw)
        elif verb == 'worktree' and rest and rest[0].literal == 'add':
            pos, _, _ = parsed(rest[1:], 'fdq', 'bB', 'force detach checkout no-checkout guess-remote no-guess-remote '
                               'track no-track lock orphan quiet relative-paths no-relative-paths', 'reason')
            out = [w.raw for w in pos[:1]]
        elif verb == 'bundle' and rest and rest[0].literal == 'create':
            rest = rest[1:]
            while rest and re.fullmatch(r'-q|--quiet|--progress|--all-progress|--all-progress-implied|--version=\d+', rest[0].literal or ''):
                rest = rest[1:]
            out = [w.raw for w in rest[:1] if not w.raw.startswith('-')]
        else:
            return known(args)
        return writes(beneath(base, raw) for raw in out)

    cr.TABLE.update({
        'cp': copier('abcdfiHlLnNPpRrsSTuvXx'), 'mv': copier('bfhinSTuvxZ'), 'ln': copier('bdFfhiLnPrsSTvw', link=True),
        'install': copier('bcCdDpsSTvUM', 'mogfB', folders=True), 'rsync': rsync, 'ditto': ditto,
        'tar': tar, 'bsdtar': tar, 'gtar': tar, 'git': git, 'curl': curl, 'wget': wget, 'unzip': unzip, 'mktemp': mktemp,
    })
    for name in ('rm', 'rmdir', 'unlink', 'chmod', 'chown', 'chgrp'):
        cr.TABLE[name] = cr.text_only

    class Writes(cr.Added):
        def through(self, ctxs, raw, written_out, **more):
            if not more.get('loose') and more.get('program') not in ('find', 'rg'):
                self.emit(ctxs, 'set', word=raw)

        def emit(self, ctxs, form, **more):
            self.out.append((more['word'], [cds for cds, _ in ctxs]))

        def lst(self, node, ctxs, top=False, given=None):
            for andor, sep in node.items:
                cuts = [0, len(andor.items)]
                if sep != '&' and set(andor.ops) == {'&&'}:
                    cuts[1:1] = [k for k, p in enumerate(andor.items) if k and self.cd_of(p) is not None]
                earlier = []
                for a, b in zip(cuts, cuts[1:]):
                    earlier.append(ctxs)
                    part = cr.Node('andor', andor.src, andor.start, items=andor.items[a:b], ops=andor.ops[a:b - 1], end=andor.end)
                    ctxs = super().lst(cr.Node('list', node.src, node.start, items=[(part, sep)]), ctxs, top, given)
                if len(earlier) > 1:
                    ctxs = self.merged(ctxs, *earlier[1:])
            return ctxs

    def paths(command, cwd):
        try:
            walk = Writes(cr.read_call(command))
            walk.lst(walk.a.call, [((), False)], top=True)
        except Exception:
            return []
        out = []
        for word, ways in walk.out:
            ends = set()
            for cds in ways:
                at = cwd if isinstance(cwd, str) and cwd else None
                for d in cds:
                    at = placed(d, at)
                ends.add(placed(word, at))
            out += [p for p in ends if p and len(ends) == 1]
        return out

    return paths


class Told:
    def __init__(self):
        self.wrote, self.brief, self.first, self.why = set(), None, None, ''
        self.reports, self.unanswered = [], False


def text_of(content):
    if isinstance(content, str):
        return content
    return '\n'.join(b['text'] for b in content if isinstance(b, dict) and isinstance(b.get('text'), str)) if isinstance(content, list) else ''


def records(transcript, wanted):
    with open(transcript, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            if not wanted(line):
                continue
            try:
                o = json.loads(line)
            except ValueError:
                continue
            m, queued = (o.get('message'), o.get('attachment')) if isinstance(o, dict) else (None, None)
            if isinstance(m, dict):
                yield o, m.get('content')
            elif isinstance(queued, dict) and queued.get('type') == 'queued_command':
                yield o, queued.get('prompt')


def blocks(content, kind):
    return [b for b in content if isinstance(b, dict) and b.get('type') == kind] if isinstance(content, list) else []


def given_folder(brief, sp, places):
    named = set()
    for place in places:
        named.update(n.rstrip('.') for n in re.findall(r'(?<![\w.-])' + re.escape(place) + '/(' + NAME + r')/?(?=\.*(?:[\s"\'`),;:<>\]]|\Z))', brief))
    named = {n for n in named if os.path.isdir(os.path.join(sp, n)) or not os.path.exists(os.path.join(sp, n))}
    return named if len(named) == 1 else set()


def read_agent(transcript, sp, deadline):
    told, places, wrote, hands, paths = Told(), spellings(sp), {}, {}, None

    def wanted(line):
        if time.monotonic() > deadline:
            raise TimeoutError
        return ('"tool_use"' in line or (told.brief is None and '"user"' in line)
                or ('"tool_result"' in line and any(i in line for i in hands.keys() | wrote.keys())))

    try:
        for o, content in records(transcript, wanted):
            uses = blocks(content, 'tool_use')
            opening = told.brief is None and o.get('type') == 'user'
            if opening:
                told.brief = text_of(content)
            t = stamp(o.get('timestamp')) if uses or opening else None
            if t is not None:
                told.first = t if told.first is None else min(told.first, t)
            for b in uses:
                given, tool = b.get('input') if isinstance(b.get('input'), dict) else {}, b.get('name')
                if tool == 'SubagentHandback':
                    hands[str(b.get('id'))] = str(given.get('message') or '')
                    continue
                if tool in FILE_WRITERS:
                    made = [str(given.get(FILE_WRITERS[tool]) or '')]
                elif tool == 'Bash' and not told.why:
                    try:
                        paths = paths or command_reader()
                    except Exception as e:
                        told.why = 'lib/call-reading.py could not be loaded (%s)' % type(e).__name__
                        continue
                    made = paths(str(given.get('command') or ''), o.get('cwd'))
                else:
                    continue
                names = {folder_of(p, places) for p in made if p} - {None}
                if names:
                    wrote[str(b.get('id'))] = (tool, names)
            for b in blocks(content, 'tool_result'):
                i, failed = str(b.get('tool_use_id')), b.get('is_error') is True
                if i in hands:
                    report = hands.pop(i)
                    if not failed and re.search(r'"success"\s*:\s*true', text_of(b.get('content'))):
                        told.reports.append(report)
                elif i in wrote and failed and (wrote[i][0] != 'Bash' or NEVER_RAN.match(text_of(b.get('content')))):
                    del wrote[i]
    except OSError:
        return None
    for _, names in wrote.values():
        told.wrote |= names
    told.brief = given_folder(told.brief or '', sp, places)
    told.unanswered = bool(hands)
    return told


def answered(told, transcript, sp):
    bound = left('AGENT_SCRATCH_READ_SECONDS')
    deadline = time.monotonic() + bound
    turns = [wait for wait, spent in zip(ANSWER_WAITS, itertools.accumulate(ANSWER_WAITS)) if spent <= bound]

    def read_again(last):
        nonlocal told
        told = read_agent(transcript, sp, deadline) or told
        return not told.unanswered or time.monotonic() >= deadline

    if told.unanswered:
        session_record.waited(read_again, turns, time.sleep)
    return told


def used_by_others(transcript, sp, agent, stops, deadline, among):
    places, used = spellings(sp), set()
    pat = re.compile('(?:' + '|'.join(re.escape(p) for p in places) + ')/(' + NAME + ')')
    ways_in = {'scratchpad'} | {os.path.dirname(p) for p in places}
    asked = {s for n in among for s in (n, json.dumps(n)[1:-1])}
    went = False

    def in_time(line):
        nonlocal went
        if time.monotonic() > deadline:
            raise TimeoutError
        uses = '"tool_use"' in line
        went = went or (uses and any(w in line for w in ways_in))
        return (any(p in line for p in places) or (went and uses and '"Bash"' in line)) and any(n in line for n in asked)

    try:
        for path in agent_transcripts(transcript):
            other = re.sub(r'\Aagent-', '', os.path.basename(path)[:-len('.jsonl')])
            if other == agent or (other in stops and not worked_since(path, stops[other] + SLACK, deadline)):
                continue
            went = False
            for o, content in records(path, in_time):
                if o.get('type') != 'assistant':
                    used.update(n.rstrip('.') for n in pat.findall(text_of(content)))
                for b in blocks(content, 'tool_use'):
                    if b.get('name') == 'SubagentHandback':
                        continue
                    given = b.get('input') if isinstance(b.get('input'), dict) else {}
                    named = pat.findall(json.dumps(given, ensure_ascii=False) + '\n' + str(o.get('cwd') or ''))
                    if b.get('name') == 'Bash':
                        named += re.findall(NAME, str(given.get('command') or '').replace('=', ' '))
                    used.update(n.rstrip('.') for n in named)
    except OSError:
        return None
    return used


def worked_since(path, t, deadline):
    if os.stat(path).st_mtime <= t:
        return False

    def wanted(line):
        if time.monotonic() > deadline:
            raise TimeoutError
        return '"assistant"' in line or '"user"' in line or '"queued_command"' in line

    return any((stamp(o.get('timestamp')) or 0) > t for o, content in records(path, wanted)
               if o.get('type') == 'assistant' or text_of(content))


def named_in(report, name):
    before = r'(?<![\w-])scratchpad/' if name.isalpha() else r'(?<![\w.-])'
    return re.search(before + re.escape(name) + r'(?![\w-]|\.[\w-])', report) is not None


def disk_answer():
    check = os.environ.get('AGENT_SCRATCH_FREE_SPACE_CHECK') or os.path.join(HOOKS, 'check-free-space.sh')
    try:
        p = subprocess.run(['bash', check] if check.endswith('.sh') else [check], capture_output=True, text=True,
                           errors='replace', timeout=left('AGENT_SCRATCH_DISK_SECONDS'),
                           env=dict(os.environ, FREE_SPACE_TOP_SECONDS='0', FREE_SPACE_PS_SECONDS='0'))
    except (OSError, subprocess.TimeoutExpired) as e:
        return None, '', type(e).__name__
    said = (p.stdout.strip().splitlines() or [''])[0]
    return p.returncode, said, '' if p.returncode in (0, 3, 4, 5) else 'exit %d%s' % (p.returncode, ': ' + said if said else '')


UNREADABLE = (OSError, ValueError, TypeError, KeyError, IndexError, AttributeError)


def record_path(session):
    root = os.environ.get('AGENT_SCRATCH_STATE') or os.path.join(os.path.expanduser('~'), '.claude', 'state', 'agent-scratch')
    return os.path.join(root, session + '.json')


def recorded(path):
    try:
        with open(path, encoding='utf-8', errors='strict') as fh:
            d = json.load(fh)
    except FileNotFoundError:
        return {}, {}, {}, set()
    return ({str(k): float(v) for k, v in d['done'].items()}, {str(k): float(v) for k, v in d['stops'].items()},
            {str(k): (int(v[0]), None if v[1] is None else int(v[1])) for k, v in d['refusals'].items()}, set(str(x) for x in d['said']))


class State:
    def __init__(self, session):
        self.path = record_path(session)
        root = os.path.dirname(self.path)
        self.why, self.lock = '', None
        wait = left('AGENT_SCRATCH_LOCK_SECONDS')
        try:
            os.makedirs(root, mode=0o700, exist_ok=True)
            self.lock = open(self.path + '.lock', 'ab')
            end = time.monotonic() + wait
            while True:
                try:
                    fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    remaining = end - time.monotonic()
                    if remaining <= 0:
                        self.why = 'another agent\'s hand back or stop held this session\'s record (%s.lock) for longer than the %gs this check waits' % (self.path, wait)
                        break
                    time.sleep(min(0.02, remaining))
        except OSError as e:
            self.why = 'this session\'s record under %s could not be opened and locked (%s)' % (root, type(e).__name__)
        self.done, self.stops, self.refusals, self.said = {}, {}, {}, set()
        try:
            self.done, self.stops, self.refusals, self.said = recorded(self.path)
        except UNREADABLE as e:
            self.why = self.why or ('this session\'s record %s is there and could not be read (%s), so it was left as it is; '
                                    'moving it aside starts a new one' % (self.path, type(e).__name__))

    def __enter__(self):
        return self

    def has(self, kind, agent, name):
        return '%s:%s:%s' % (kind, agent, name) in self.said

    def mark(self, kind, agent, names):
        self.said.update('%s:%s:%s' % (kind, agent, n) for n in names)

    def __exit__(self, *exc):
        if self.lock is not None:
            self.lock.close()
            self.lock = None
        return False

    def save(self):
        if self.why or self.lock is None:
            return False
        tmp = '%s.%d' % (self.path, os.getpid())
        try:
            with open(tmp, 'w', encoding='utf-8', errors='strict') as fh:
                json.dump({'done': self.done, 'stops': self.stops, 'refusals': self.refusals, 'said': sorted(self.said)}, fh)
            os.replace(tmp, self.path)
            return True
        except OSError:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            return False


def not_reached(folders):
    return sum(not f['reached'] for f in folders.values())


def report_line(folders, finished, unknown_bytes, total, floor, disk, unsearched):
    rows = sorted(finished, key=lambda n: -folders[n]['bytes'])
    shown = ', '.join('%s %s (last written %s)' % (n, human(folders[n]['bytes']), et(folders[n]['newest'])) for n in rows[:10])
    more, loose = rows[10:], [f['bytes'] for f in folders.values() if f['loose']]
    count, past = len(folders) - len(loose), not_reached(folders)
    least = 'at least ' if floor else ''
    line = 'Scratchpad: %s%s in %d folder%s%s%s.' % (
        least, human(total), count, '' if count == 1 else 's',
        ' and %d loose file%s' % (len(loose), '' if len(loose) == 1 else 's') if loose else '',
        ' (%d of these %s not reached in the time allowed, so their sizes are not counted)' % (past, 'was' if past == 1 else 'were') if past else '')
    if rows:
        line += ' Finished folders holding it (nothing changed since their agent stopped, and no agent still at work names them): %s%s.' % (
            shown, '; and %d more holding %s' % (len(more), human(sum(folders[n]['bytes'] for n in more))) if more else '')
    elif unsearched:
        line += ' No folder is listed as finished, since it could not be told which folders agents still at work use.'
    else:
        line += ' No folder is known to be finished.'
    line += ' Folders not known to be finished hold %s%s.' % (least, human(unknown_bytes))
    if loose:
        line += ' Loose files hold %s%s.' % (least, human(sum(loose)))
    if disk:
        line += ' Disk: %s' % disk
    return line


def gate(payload):
    agent, session = payload.get('agent_id'), payload.get('session_id')
    event = payload.get('hook_event_name')
    handback = event == 'PreToolUse' and payload.get('tool_name') == 'SubagentHandback'
    if not isinstance(agent, str) or not agent or (not handback and event != 'SubagentStop'):
        return 'none', '', ''
    if not isinstance(session, str) or not PLAIN.match(session) or not PLAIN.match(agent):
        return 'notice', ('SCRATCHPAD CHECK COULD NOT MEASURE: the hook payload names no session or agent this check can read '
                          '(session %r, agent %r), so what the agent left in the scratchpad could not be told (%s).' % (session, agent, ISSUE)), ''
    transcript = own_transcript(payload, agent)
    until = time.monotonic() + left('AGENT_SCRATCH_READ_SECONDS')
    sp, read = find_scratchpad(session, transcript, until)
    if sp is None or (not read and not os.path.isdir(sp)):
        kind, why = ('unfound', 'no temp folder for session %s was found under %s' % (
            session, ', '.join(temp_roots()) or 'any temp folder (AGENT_SCRATCH_TMP names none that exists)')) if sp is None else (
            'unlooked', 'its transcript could not be read to its end, so where Claude Code put the scratchpad could not be told, '
                        'and there is none at %s' % sp)
        with State(session) as state:
            if kind in state.said:
                return 'none', '', ''
            state.said.add(kind)
            once = 'This is said once a session' if state.save() else 'That this was said could not be recorded, so it may be said again'
        return 'notice', ('SCRATCHPAD CHECK COULD NOT MEASURE what agent %s left: %s, so the scratchpad\'s size is not known. %s (%s).'
                          % (agent, why, once, ISSUE)), ''
    if not os.path.isdir(sp):
        return 'none', '', ''

    t = now()
    told = read_agent(transcript, sp, until) if transcript else None
    owned = told.wrote | told.brief if told else set()
    walk = left('AGENT_SCRATCH_SECONDS')
    folders, bad, stopped = measure(sp, time.monotonic() + walk, owned)
    notes = []
    if folders is None:
        return 'notice', ('SCRATCHPAD CHECK COULD NOT MEASURE what agent %s left: %s could not be listed (%s).' % (agent, sp, ISSUE)), ''
    floor, past = bool(bad or stopped), not_reached(folders)
    total = sum(f['bytes'] for f in folders.values())
    if stopped:
        notes.append('SCRATCHPAD CHECK stopped measuring %s at its time bound of %.1fs, so its size is at least %s%s (%s).'
                     % (sp, walk, human(total), ' and the %d entr%s past that point %s not measured' % (
                         (past, 'y', 'was') if past == 1 else (past, 'ies', 'were')) if past else '', ISSUE))
    if bad:
        notes.append('SCRATCHPAD CHECK: %d entr%s in %s could not be read, so its size is at least %s (%s).'
                     % (bad, 'y' if bad == 1 else 'ies', sp, human(total), ISSUE))

    if told is None:
        notes.append('SCRATCHPAD CHECK could not read the transcript of agent %s, so which scratch folders are its own could not be told (%s).' % (agent, ISSUE))
        mine = []
    else:
        if told.why:
            notes.append('SCRATCHPAD CHECK: %s, so a scratch folder agent %s wrote to only by a Bash command is not known to be its own (%s).' % (told.why, agent, ISSUE))
        since = (told.first if told.first is not None else t) - SLACK
        mine = sorted(n for n in owned if n in folders and (folders[n]['partial'] or folders[n]['newest'] >= since))

    limit = env_num('AGENT_SCRATCH_LIMIT_KB', 102400) * 1024
    heavy = [n for n in mine if folders[n]['bytes'] > limit]
    for n in mine:
        if folders[n]['partial'] and n not in heavy:
            notes.append('SCRATCHPAD CHECK: %s could not be read to its end, so whether this %s of agent %s is over the %s limit is not known (%s).'
                         % (os.path.join(sp, n), 'file' if folders[n]['loose'] else 'folder', agent, human(limit), ISSUE))
    unnamed, need_line, disk = [], False, ''
    reports = [] if handback or not heavy else answered(told, transcript, sp).reports
    if handback:
        ti = payload.get('tool_input') if isinstance(payload.get('tool_input'), dict) else {}
        report = str(ti.get('message') or '')
        unnamed = [n for n in heavy if not named_in(report, n)]
        over = total > env_num('AGENT_SCRATCH_LIST_KB', 2097152) * 1024
        rc, disk, unmeasured = disk_answer()
        if unmeasured:
            notes.append('SCRATCHPAD CHECK: the free space check gave no measurement (%s), so whether the disk is low is not known (%s).' % (unmeasured, ISSUE))
        need_line = (over or rc in (3, 4)) and not re.search(r'^[ \t]*Scratchpad:', report, re.M)

    def kinds(n):
        f = folders[n]
        other = f['bytes'] - f['copy'] - f['archive']
        return '%s, of it copies of the repository %s, archives %s and other files %s' % (
            human(f['bytes']), human(f['copy']), human(f['archive']), human(other))

    busy, among = set(), set(unnamed)
    if need_line or unnamed:
        try:
            done, stops = recorded(record_path(session))[:2]
        except UNREADABLE:
            done, stops = {}, {}
        among |= folders.keys() & done.keys()
        busy = used_by_others(transcript, sp, agent, stops, time.monotonic() + left('AGENT_SCRATCH_SCAN_SECONDS'), among) if transcript else None

    with State(session) as state:
        accepted = len(told.reports) if told else None
        refused, round_of = state.refusals.get(agent, (0, accepted))
        if accepted is None:
            accepted = round_of
        elif round_of is not None and accepted > round_of:
            refused = 0
        elif round_of is None and handback:
            state.refusals[agent] = (refused, accepted)
        finished = [n for n, f in folders.items() if busy is not None and n in among - busy and n in state.done and n not in mine
                    and not f['loose'] and not f['partial'] and f['newest'] <= state.done[n] + SLACK]
        unknown = sum(f['bytes'] for n, f in folders.items() if n not in finished and not f['loose'])
        if state.why:
            notes.append('SCRATCHPAD CHECK COULD NOT TELL what to ask of agent %s: %s, so nothing could be counted or recorded. '
                         'Its %s was let through, and its folders are not recorded as finished (%s).'
                         % (agent, state.why, 'hand back' if handback else 'stop', ISSUE))
        elif handback and (unnamed or need_line) and refused < MAX_REFUSALS:
            state.refusals[agent] = (refused + 1, accepted)
            state.mark('asked', agent, unnamed)
            if not state.save():
                notes.append('SCRATCHPAD CHECK could not keep count of its refusals under %s, so the hand back was let through (%s).' % (os.path.dirname(state.path), ISSUE))
            else:
                parts = ['REFUSED (agent-leftovers-gate.sh, %s): before this hand back goes through:' % ISSUE]
                if unnamed:
                    parts.append('Over the %s limit for what one agent leaves in the scratchpad:' % human(limit))
                    parts += ['  %s (%s) holds %s%s' % (os.path.join(sp, n), 'you wrote to it' if n in told.wrote else 'your brief names it', kinds(n),
                                                       '. Another agent still at work names it too, so remove only what you made in it' if busy and n in busy else '')
                              for n in unnamed]
                    parts.append('Remove what you made there and nothing needs any more (the copies of the repository and the '
                                 'archives go first), or keep the folder and name it in your report with why it stays. '
                                 'Check a folder is yours before removing anything in it.')
                if need_line:
                    parts.append('Put this line in your report as it stands, on a line of its own, so the orchestrating session reads it:')
                    parts.append(report_line(folders, finished, unknown, total, floor, disk, busy is None))
                parts.append('Then hand back again. Nothing was removed for you, and a report that still lacks it is let through on '
                             'attempt %d and spooled for the orchestrating session.' % (MAX_REFUSALS + 1))
                return 'refuse', '\n'.join(parts), ''

        acts = []
        if handback:
            for n in unnamed:
                if not state.has('left', agent, n):
                    acts.append('SCRATCHPAD CHECK: agent %s handed back leaving %s holding %s, and its report does not name it. '
                                'Nothing was removed (%s).' % (agent, os.path.join(sp, n), kinds(n), ISSUE))
            state.mark('left', agent, unnamed)
            if need_line:
                acts.append(report_line(folders, finished, unknown, total, floor, disk, busy is None))
        else:
            for n in heavy:
                if state.has('left', agent, n) or any(named_in(r, n) for r in reports):
                    continue
                acts.append('SCRATCHPAD CHECK: agent %s stopped leaving %s holding %s. A stop carries no report, and the agent\'s '
                            'transcript shows no accepted hand back naming the folder%s. Nothing was removed (%s).'
                            % (agent, os.path.join(sp, n), kinds(n),
                               ', only one refused over it' if state.has('asked', agent, n) else '', ISSUE))
                state.mark('left', agent, [n])
            state.stops[agent] = t
            for n in mine:
                if n in told.wrote and not folders[n]['loose'] and not folders[n]['partial']:
                    state.done[n] = t
        if not state.save() and not state.why and not any('could not keep count' in n for n in notes):
            notes.append('SCRATCHPAD CHECK could not write its record under %s, so the folders of agent %s are not recorded as finished, '
                         'nor is what this said, and a later stop may say a folder again (%s).'
                         % (os.path.dirname(state.path), agent, ISSUE))
    if acts or notes:
        return 'notice', ' '.join(acts + notes), ' '.join(acts)
    return 'none', '', ''


def main(argv):
    sys.stdout.reconfigure(errors='replace')
    if len(argv) == 2 and argv[1] == 'gate':
        try:
            payload = json.loads(sys.stdin.buffer.read().decode('utf-8', 'replace'))
        except ValueError:
            return 3
        if not isinstance(payload, dict):
            return 3
        sys.stdout.write('\x1f'.join(gate(payload)))
        return 0
    sys.stderr.write(__doc__)
    return 64


if __name__ == '__main__':
    sys.exit(main(sys.argv))
