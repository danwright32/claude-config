#!/usr/bin/env python3
"""Whether a Claude Code session on this Mac is still open, read from the session registry.

The session-registry mod keeps one record per session in ~/.claude/state/sessions (never synced),
stamps `lastSeen` every minute while the session's process runs, sets `closedAt` on a clean end, and
moves a record that ended over an hour ago to the archive. Its own rule, settled with Dan on
2026-10-03: a session is open while its record is not closed and was seen within five minutes. This
module is the one reading of that rule for the hooks, so the sleep queue (claude-config#842) and the
merge quiz's sweep of old holds (#1787) judge a session the same way (L261).

A record that cannot be read is never read as no session (L215): it answers "unknown", and every
caller keeps whatever it was about to give up.

As a command:

  ended NOW_MS SELF   reads session ids, one per line, on standard input, and prints those whose
                      session has ended (closed, silent past five minutes, or no longer in the
                      registry). It prints nothing at all when the registry cannot be read, or when
                      it does not show SELF, the session asking, as open: a registry that has lost
                      track of a session plainly running is no evidence that any other one ended.
                      The registry folder is CLAUDE_SESSION_REGISTRY_DIR when set, else
                      ~/.claude/state/sessions.

  claims NOW_MS SELF  reads claim short names (the first 12 hex digits of the SHA-256 of a session
                      id, as orchestrate/claim-issue.sh posts them), one per line, on standard
                      input, and prints one line for each: the short name, open, gone or unknown,
                      and why, separated by tabs. Every one is unknown when the registry cannot be
                      read or does not show SELF open, for the reason `ended` gives nothing then. A
                      short name no record in the registry hashes to is gone when a record in the
                      archive beside it (sessions-archive) does, and unknown when none does. The
                      reasons never name a session id.

  places NOW_MS       prints the working folders of every open session, one line each, as the
                      session id, a tab and an absolute path: the folder its record says it started
                      in, and the folder its transcript says it is in now, each also by its real
                      path where that differs. The record's folder alone is not enough: a session
                      that runs `cd` into a worktree carries that folder from one Bash call to the
                      next, and neither its record nor any process's working directory shows it
                      (claude-config#4516). Exits 1 with why on stderr, printing nothing, when the
                      registry, a record that may be live, or a transcript cannot be read, so a
                      caller removing folders keeps every one rather than read that as "nowhere".
                      The transcripts folder is CLAUDE_PROJECTS_DIR when set, else
                      ~/.claude/projects.
"""
import glob
import hashlib
import json
import os
import re
import io
import sys

DEAD_MS = 5 * 60_000  # the session registry's own rule for a session that has gone quiet
SESSION_ID = re.compile(r"^[A-Za-z0-9-]+$")


def num(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool)


def default_path():
    return os.environ.get("CLAUDE_SESSION_REGISTRY_DIR") or os.path.expanduser("~/.claude/state/sessions")


class Registry:
    """The registry read once per call. `missing` names a directory that cannot be read at all."""

    def __init__(self, path, now):
        self.path, self.now = path, now
        self.missing = None
        try:
            self.names = set(os.listdir(path))
        except OSError as e:
            self.names = set()
            self.missing = "the session registry %s could not be read (%s)" % (path, e.strerror or e)

    def session(self, sid):
        """('open' | 'gone' | 'unknown', why) for one session id."""
        if self.missing:
            return "unknown", self.missing
        if not SESSION_ID.match(sid or ""):
            return "unknown", "the claim names no session id this reader accepts"
        name = sid + ".json"
        if name not in self.names:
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
        if self.now - r["lastSeen"] > DEAD_MS:
            return "gone", "session %s has been silent for %d minutes" % (sid, (self.now - r["lastSeen"]) // 60_000)
        return "open", ""

    def open_records(self, self_id):
        """Every open session's record but this one's, and the names of records that may be live and cannot be read."""
        out, damaged = [], []
        if self.missing:
            return out, [self.missing]
        for name in sorted(self.names):
            if not name.endswith(".json") or name.startswith("."):
                continue
            path = os.path.join(self.path, name)
            try:
                with open(path, errors="replace") as fh:
                    r = json.load(fh)
                if not isinstance(r, dict) or not num(r.get("lastSeen")):
                    raise ValueError("shape")
            except Exception:
                # A damaged record changed in the last five minutes may be a live session's (the
                # registry's own prune keeps such a record for the same reason); an older one is not.
                try:
                    if self.now - os.stat(path).st_mtime * 1000 <= DEAD_MS:
                        damaged.append(name)
                except OSError:
                    pass
                continue
            # With no asker (self_id None) nothing is the asker's own, so a record naming no session
            # is kept for the caller to refuse rather than dropped as if it were this session's.
            if (self_id is not None and r.get("sessionId") == self_id) or r.get("closedAt") is not None or self.now - r["lastSeen"] > DEAD_MS:
                continue
            out.append(r)
        return out, damaged


def ended(registry, self_id, sids):
    """The ids among `sids` whose session has ended, or none at all when the registry cannot vouch for itself."""
    if registry.missing:
        return [], registry.missing
    state, why = registry.session(self_id)
    if state != "open":
        return [], "the session registry does not show this session (%s) open%s, so it is not believed about any other" % (self_id, ": " + why if why else "")
    return [s for s in sids if registry.session(s)[0] == "gone"], ""


def claims(registry, self_id, shorts):
    """[(short, state, why)] for each claim short name, judged by the session records it hashes to."""
    if registry.missing:
        return [(s, "unknown", registry.missing) for s in shorts]
    state, _ = registry.session(self_id)
    if state != "open":
        why = "the session registry does not show this session open, so it is not believed about any other"
        return [(s, "unknown", why) for s in shorts]
    ids = {}
    for name in registry.names:
        if name.endswith(".json") and not name.startswith("."):
            sid = name[: -len(".json")]
            ids.setdefault(hashlib.sha256(sid.encode("utf-8", errors="surrogatepass")).hexdigest()[:12], []).append(sid)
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
                archived.add(hashlib.sha256(name[: -len(".json")].encode("utf-8", errors="surrogatepass")).hexdigest()[:12])
    out = []
    for s in shorts:
        found = [(sid,) + registry.session(sid) for sid in ids.get(s, [])]
        if not found:
            if s in archived:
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
    records, damaged = registry.open_records(None)
    if damaged:
        return [], "%s in the session registry changed in the last five minutes and cannot be read, so a live session may be missing" % ", ".join(damaged)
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
        for s, st, why in claims(Registry(default_path(), now), argv[3], shorts):
            print("%s\t%s\t%s" % (s, st, why))
        return 0
    if len(argv) == 4 and argv[1] == "ended":
        try:
            now = int(argv[2])
        except ValueError:
            print("session_registry.py: NOW_MS must be a whole number of milliseconds, got %r" % argv[2], file=sys.stderr)
            return 2
        sids = [l.strip() for l in io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read().splitlines() if l.strip()]
        out, why = ended(Registry(default_path(), now), argv[3], sids)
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
