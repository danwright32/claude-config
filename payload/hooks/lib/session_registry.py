#!/usr/bin/env python3
"""Whether a Claude Code session on this Mac is still open, read from the session registry.

A record that cannot be read is never read as no session (L215): it answers "unknown", and every
caller keeps whatever it was about to give up.
"""
import glob
import hashlib
import json
import os
import re
import io
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import os_clock  # noqa: E402

DEAD_MS = 5 * 60_000  # the session registry's own rule for a session that has gone quiet
SESSION_ID = re.compile(r"^[A-Za-z0-9-]+$")


def num(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool)


def default_path():
    return os.environ.get("CLAUDE_SESSION_REGISTRY_DIR") or os.path.expanduser("~/.claude/state/sessions")


def processes_path(registry_path):
    set_to = os.environ.get("CLAUDE_PROCESS_SESSIONS_DIR")
    if set_to:
        return set_to
    state, name = os.path.split(os.path.abspath(registry_path))
    if name == "sessions" and os.path.basename(state) == "state":
        return os.path.join(os.path.dirname(state), "sessions")
    return os.path.expanduser("~/.claude/sessions")


PROCESS_RECORD = re.compile(r"^([1-9][0-9]*)\.json$")
PS_SECONDS = 10
START = re.compile(r"^[A-Z][a-z]{2} [A-Z][a-z]{2} [0-9]{1,2} [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$")


def start_of(text):
    words = " ".join(text.split()) if isinstance(text, str) else ""
    return words if START.match(words) else None


def is_running(pid):
    try:
        os.kill(pid, 0)
    except (ProcessLookupError, OverflowError):
        return False
    except OSError:
        return True
    return True


def start_said(pid, **zone):
    try:
        r = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], stdin=subprocess.DEVNULL, capture_output=True,
                           text=True, errors="replace", timeout=PS_SECONDS, env=dict(os.environ, LC_ALL="C", **zone))
    except (OSError, subprocess.SubprocessError):
        return None
    return start_of(r.stdout) if r.returncode == 0 else None


def started(pid):
    return start_said(pid, TZ="UTC0")


def written_before_start(record, pid):
    start = os_clock.lstart(start_said(pid) or "")
    if start is None:
        return False
    try:
        return os.stat(record).st_mtime < os_clock.on_wall(start)
    except (OSError, os_clock.Unread):
        return False


def session_named(record):
    try:
        with open(record, errors="replace") as fh:
            r = json.load(fh)
    except Exception:
        return None
    sid = r.get("sessionId") if isinstance(r, dict) else None
    return sid if isinstance(sid, str) and SESSION_ID.match(sid) else None


class Processes:
    def __init__(self, path, asker=None, stamped=()):
        self.running, self.ended, self.unread = {}, set(), None
        self._read(path)
        if self.unread is None:
            missing = [(asker, "is the one asking")] if asker is not None and asker not in self.running else [
                (sid, "the session registry saw within the last %d minutes" % (DEAD_MS // 60_000))
                for sid in sorted(set(stamped) - {asker} - set(self.running) - self.ended)]
            if missing:
                self.unread = "Claude Code's process records %s name no running process for session %s, which %s" % ((path,) + missing[0])

    def _read(self, path):
        try:
            names = sorted(os.listdir(path))
        except OSError as e:
            self.unread = "Claude Code's process records %s could not be read (%s)" % (path, e.strerror or e)
            return
        for name in names:
            m = PROCESS_RECORD.match(name)
            if not m:
                continue
            full = os.path.join(path, name)
            if not is_running(int(m.group(1))):
                self.ended.add(session_named(full))
                continue
            try:
                with open(full, errors="replace") as fh:
                    r = json.load(fh)
            except FileNotFoundError:
                continue
            except OSError as e:
                fault = "could not be opened (%s)" % (e.strerror or e)
            except Exception as e:
                fault = "is not JSON (%s)" % e
            else:
                sid = r.get("sessionId") if isinstance(r, dict) else None
                fault = None if isinstance(sid, str) and SESSION_ID.match(sid) else "holds no session id this reader accepts"
            if fault:
                if not written_before_start(full, int(m.group(1))):
                    self.unread = "the record of the running process %s names no session this reader can tell: %s %s" % (m.group(1), full, fault)
                continue
            recorded = start_of(r.get("procStart"))
            actual = started(int(m.group(1))) if recorded is not None else None
            if recorded is not None and actual is not None and recorded != actual:
                continue
            self.running[sid] = r

    def may_run(self, sid):
        return sid in self.running or self.unread is not None


class Registry:
    """The registry read once per call. `missing` names a directory that cannot be read at all."""

    def __init__(self, path, now, asker=None):
        self.path, self.now, self.asker = path, now, asker
        self.missing = None
        self._processes = None
        try:
            self.names = set(os.listdir(path))
        except OSError as e:
            self.names = set()
            self.missing = "the session registry %s could not be read (%s)" % (path, e.strerror or e)

    @property
    def processes(self):
        if self._processes is None:
            stamped = self.stamped()
            self._processes = Processes(processes_path(self.path), self.asker, stamped)
        return self._processes

    def stamped(self):
        out = []
        for name in self.names:
            if not name.endswith(".json") or name.startswith("."):
                continue
            try:
                with open(os.path.join(self.path, name), errors="replace") as fh:
                    r = json.load(fh)
            except Exception:
                continue
            if not isinstance(r, dict) or not num(r.get("lastSeen")) or r.get("closedAt") is not None:
                continue
            sid = r.get("sessionId")
            if self.now - r["lastSeen"] <= DEAD_MS and isinstance(sid, str) and SESSION_ID.match(sid):
                out.append(sid)
        return out

    def session(self, sid, by_stamp=False):
        if self.missing:
            return "unknown", self.missing
        if not SESSION_ID.match(sid or ""):
            return "unknown", "the claim names no session id this reader accepts"
        name = sid + ".json"
        if name not in self.names:
            if not by_stamp and sid in self.processes.running:
                return "open", ""
            if not by_stamp and self.processes.unread:
                return "unknown", "session %s is not in the session registry, and %s" % (sid, self.processes.unread)
            return "gone", "session %s is not in the session registry" % sid
        try:
            with open(os.path.join(self.path, name), errors="replace") as fh:
                r = json.load(fh)
        except Exception:
            return "unknown", "session %s has a registry record that cannot be read" % sid
        if not isinstance(r, dict) or not num(r.get("lastSeen")) or not (r.get("closedAt") is None or num(r.get("closedAt"))):
            return "unknown", "session %s has a registry record that cannot be read" % sid
        if r.get("closedAt") is not None:
            return "gone", "session %s has ended" % sid
        if self.now - r["lastSeen"] > DEAD_MS and (by_stamp or sid not in self.processes.running):
            silent = "session %s has been silent for %d minutes" % (sid, (self.now - r["lastSeen"]) // 60_000)
            if not by_stamp and self.processes.unread:
                return "unknown", "%s, and %s" % (silent, self.processes.unread)
            return "gone", silent
        return "open", ""

    def open_records(self, self_id):
        out, damaged = [], []
        if self.missing:
            return out, [self.missing], None
        for name in sorted(self.names):
            if not name.endswith(".json") or name.startswith("."):
                continue
            path = os.path.join(self.path, name)
            sid = name[: -len(".json")]
            try:
                with open(path, errors="replace") as fh:
                    r = json.load(fh)
                if not isinstance(r, dict) or not num(r.get("lastSeen")):
                    raise ValueError("shape")
            except Exception:
                try:
                    if self.now - os.stat(path).st_mtime * 1000 <= DEAD_MS or self.processes.may_run(sid):
                        damaged.append(name)
                except OSError:
                    pass
                continue
            if (self_id is not None and r.get("sessionId") == self_id) or r.get("closedAt") is not None:
                continue
            if self.now - r["lastSeen"] > DEAD_MS and not self.processes.may_run(sid):
                continue
            out.append(r)
        out += [r for sid, r in sorted(self.processes.running.items()) if sid + ".json" not in self.names and sid != self_id]
        unread = self.processes.unread
        return out, damaged, unread and "%s, so a running session the session registry does not list may be missing" % unread


def ended(registry, self_id, sids):
    if registry.missing:
        return [], registry.missing
    state, why = registry.session(self_id, by_stamp=True)
    if state != "open":
        return [], "the session registry does not show this session (%s) open%s, so it is not believed about any other" % (self_id, ": " + why if why else "")
    states = [(s, registry.session(s)[0]) for s in sids]
    is_any_untold = any(st == "unknown" for _, st in states)
    return [s for s, st in states if st == "gone"], (is_any_untold and registry.processes.unread) or ""


def short_name(sid):
    return hashlib.sha256(sid.encode("utf-8", errors="surrogatepass")).hexdigest()[:12]


def claims(registry, self_id, shorts):
    """[(short, state, why)] for each claim short name, judged by the session records it hashes to."""
    if registry.missing:
        return [(s, "unknown", registry.missing) for s in shorts]
    state, _ = registry.session(self_id, by_stamp=True)
    if state != "open":
        why = "the session registry does not show this session open, so it is not believed about any other"
        return [(s, "unknown", why) for s in shorts]
    ids = {}
    for name in registry.names:
        if name.endswith(".json") and not name.startswith("."):
            sid = name[: -len(".json")]
            ids.setdefault(short_name(sid), []).append(sid)
    for sid in registry.processes.running:
        if sid + ".json" not in registry.names:
            ids.setdefault(short_name(sid), []).append(sid)
    # The registry mod moves a record to sessions-archive/<day>/ an hour after its session ends and
    # keeps it for its KEEP_MS (mods/session-registry/hooks/register.ts), which must stay longer than
    # a claim counts, so a claim whose session ended has its record in one of the two. One found in
    # neither is unknown, never gone: it may be a running session the registry never recorded.
    archived = set()
    archive = os.path.join(os.path.dirname(os.path.normpath(registry.path)), "sessions-archive")
    try:
        days = os.listdir(archive)
    except OSError:
        days = []
    for day in days:
        try:
            names = os.listdir(os.path.join(archive, day))
        except OSError:
            continue
        for name in names:
            if name.endswith(".json") and not name.startswith("."):
                archived.add(short_name(name[: -len(".json")]))
    out = []
    for s in shorts:
        found = [(sid,) + registry.session(sid) for sid in ids.get(s, [])]
        if not found:
            if s in archived and registry.processes.unread:
                out.append((s, "unknown", "its record was archived, but %s" % registry.processes.unread))
            elif s in archived:
                out.append((s, "gone", "it ended and its record was archived"))
            else:
                out.append((s, "unknown", "it is not in the session registry or its archive"))
            continue
        # Two ids sharing a short name is all but impossible; when it happens, open wins, then unknown.
        for want in ("open", "unknown", "gone"):
            hit = [f for f in found if f[1] == want]
            if hit:
                sid, st, why = hit[0]
                out.append((s, st, why.replace("session %s" % sid, "it")))
                break
    return out


def projects_path():
    return os.environ.get("CLAUDE_PROJECTS_DIR") or os.path.expanduser("~/.claude/projects")


TAIL_STEP = 256 * 1024


def usable(place):
    """A place that can be matched against a folder and printed on one line."""
    return isinstance(place, str) and place.startswith("/") and "\n" not in place and "\t" not in place


def last_cwd(path):
    """The working folder of the last main thread entry of a transcript that records one, or None.

    Read backwards from the end, so a transcript of tens of megabytes costs its last few entries.
    Raises OSError when the file cannot be read."""
    with open(path, "rb") as fh:
        fh.seek(0, 2)
        pos = fh.tell()
        head = b""
        while pos > 0:
            step = min(TAIL_STEP, pos)
            pos -= step
            fh.seek(pos)
            lines = (fh.read(step) + head).split(b"\n")
            # The first piece may be the tail of a line that starts further back.
            head = lines.pop(0) if pos > 0 else b""
            for line in reversed(lines):
                try:
                    r = json.loads(line)
                except ValueError:
                    continue
                if isinstance(r, dict) and r.get("isSidechain") is not True and isinstance(r.get("cwd"), str):
                    return r["cwd"]
    return None


def transcript_of(record, projects):
    """The session's transcript: the path its record names, else where Claude Code keeps it, or None."""
    named = record.get("transcriptPath")
    if usable(named) and os.path.isfile(named):
        return named
    sid = record["sessionId"]
    own = os.path.join(projects, re.sub(r"[^A-Za-z0-9]", "-", record["cwd"]), sid + ".jsonl")
    if os.path.isfile(own):
        return own
    found = sorted(glob.glob(os.path.join(glob.escape(projects), "*", glob.escape(sid) + ".jsonl")))
    return found[-1] if found else None


def places(registry, projects):
    """[(session id, folder)] for every open session, and why when they cannot all be told."""
    if registry.missing:
        return [], registry.missing
    if not os.path.isdir(projects):
        return [], "the transcripts folder %s could not be read, so where a session has moved to cannot be told" % projects
    records, damaged, unread = registry.open_records(None)
    if damaged:
        return [], "%s in the session registry may be a live session's record and cannot be read, so a live session may be missing" % ", ".join(damaged)
    if unread:
        return [], unread
    out = []
    for r in records:
        sid, cwd = r.get("sessionId"), r.get("cwd")
        if not (isinstance(sid, str) and SESSION_ID.match(sid)):
            return [], "an open session's registry record names no session id this reader accepts"
        if not usable(cwd):
            return [], "session %s's registry record holds no folder this reader can use" % sid
        found = [cwd]
        # No transcript anywhere is a session that has sent nothing yet, and so has run no command
        # that could have moved it from where it started.
        t = transcript_of(r, projects)
        if t:
            try:
                now = last_cwd(t)
            except OSError as e:
                return [], "session %s's transcript %s could not be read (%s)" % (sid, t, e.strerror or e)
            if now is not None:
                if not usable(now):
                    return [], "session %s's transcript records a working folder this reader cannot use" % sid
                found.append(now)
        for p in found:
            for q in dict.fromkeys([p, os.path.realpath(p)]):
                out.append((sid, q))
    return out, ""


def main(argv):
    if len(argv) == 3 and argv[1] == "places":
        try:
            now = int(argv[2])
        except ValueError:
            print("session_registry.py: NOW_MS must be a whole number of milliseconds, got %r" % argv[2], file=sys.stderr)
            return 2
        out, why = places(Registry(default_path(), now), projects_path())
        if why:
            print(why, file=sys.stderr)
            return 1
        for sid, p in dict.fromkeys(out):
            print("%s\t%s" % (sid, p))
        return 0
    if len(argv) == 4 and argv[1] == "claims":
        try:
            now = int(argv[2])
        except ValueError:
            print("session_registry.py: NOW_MS must be a whole number of milliseconds, got %r" % argv[2], file=sys.stderr)
            return 2
        shorts = [l.strip() for l in io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read().splitlines() if l.strip()]
        for s, st, why in claims(Registry(default_path(), now, argv[3]), argv[3], shorts):
            print("%s\t%s\t%s" % (s, st, why))
        return 0
    if len(argv) == 4 and argv[1] == "ended":
        try:
            now = int(argv[2])
        except ValueError:
            print("session_registry.py: NOW_MS must be a whole number of milliseconds, got %r" % argv[2], file=sys.stderr)
            return 2
        sids = [l.strip() for l in io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read().splitlines() if l.strip()]
        out, why = ended(Registry(default_path(), now, argv[3]), argv[3], sids)
        if why:
            print("session_registry.py: %s" % why, file=sys.stderr)
        for s in out:
            print(s)
        return 0
    print("usage: session_registry.py ended|claims NOW_MS SELF  (session ids, or claim short names, on standard input), or places NOW_MS", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
