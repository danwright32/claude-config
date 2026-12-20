"""payload-gate-replay.py: run by tools/payload-gate-replay.sh, which says how to use it.

Replays recorded refusals of payload-write-gate.sh, and the planted controls below, through two
versions of the gate in a throwaway fixture, and lists every row whose verdict differs.
"""
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

# lib/call-reading.py is loaded from the gate's folder, which may be the installed one.
sys.dont_write_bytecode = True

USAGE = """usage: payload-gate-replay.sh --old <version> --new <version> --results <file>
                              [--records <file>]... [--log <folder>] [--repo <checkout>]
                              [--work <folder>] [--max <rows>] [--reading]

Replays recorded refusals of the payload write gate through two versions of it, with planted
controls, and lists every row whose verdict differs.

  <version>   a git ref of --repo, whose payload/hooks is exported and run as it was at that
              commit; or a folder holding payload-write-gate.sh beside its lib/, run as it is.
  --records   a file of recorded refusals: the gate's own log (refusals.jsonl, one record a
              line), or a JSON list of refusals counted from session transcripts. May be given more
              than once. The count of refusals the gate could not write, lost.jsonl beside a
              log, is said at the end.
  --log       the gate's log folder: refusals.1.jsonl then refusals.jsonl. Read when no
              --records is given, by default from ~/.claude-payload-write-gate-refusals.
  --repo      the checkout a git ref is read from, by default the one this tool is in.
  --results   one line a row. THE PART THAT TAKES MINUTES TO MAKE AGAIN: keep it under your
              working folder in the session's notes folder, never in the scratchpad. A run
              stopped partway goes on from it when started again with the same versions and
              records, and refuses to add to it with any others.
  --work      where the exported gates and the fixture are made: two git checkouts, a stand in
              watcher and a state folder for each gate. Rebuilt in seconds, so it belongs in the
              scratchpad. A new folder under $TMPDIR when left out, removed at the end. From
              a folder you name, only what this run made in it is removed.
  --max       at most this many rows this run, to keep one run inside a time limit.
  --reading   also asks lib/call-reading.py of the new version what it would answer
              (claude-config#5081, phase 1): the calls it reads a Bash call into, each asked of
              the new gate in the same fixture. It changes no verdict above; each row gains four
              columns, what it would answer (refused, passed, today where it cannot read the call,
              or error where the reading failed on it), how fully it read the call, why not, and
              how many ms reading the call took. The end lists every row where it would answer
              otherwise than the new gate or failed, with what the reading cost a call.

Every row is judged in the fixture's checkout, never in the folder it was recorded in, so the
verdict comes from the gate and not from what that folder holds today. The checkout a call was
recorded in (the nearest folder at or above its recorded folder that holds a .git today, else that
folder) stands for the fixture's: its path in the call is written as the fixture's, and the call
runs in the fixture's folder for the one it ran in. A path outside that checkout reaches the gate
as it was recorded. A record keeps no text of the script files the gate read, only a hash of each.
A file git tracks is read back from git by its blob id, in the checkout it was recorded in or else
--repo, or from disk while its blob still matches; any other file is read from disk while its
sha256 still matches. It is put at its place in the fixture, readable by this account alone,
before the row and taken away after it. A file recorded outside the checkout is read by the gate
where it is, so only while it is on disk as recorded. A row whose file cannot be brought back as
it was is listed as unreplayable, never answered. Nothing a row holds is ever run: the gate only
reads the call.

Every row is a call the gate refused, so a row both versions let through is listed as refused by
neither: the fixture did not reproduce that refusal, and it says nothing about either version.

Exit: 0 every row replayed and every verdict the same; 1 a row to read: a verdict differs, a
refusal neither version makes, or a row neither version answered; 2 a usage mistake; 3 nothing
was measured: a control answered other than planted, the watcher died, the records could not be
read, no row was replayed, or the replay stopped on an error of its own; 4 rows are left, so run
it again with the same results file.
"""

DEV = "@DEV@"
SESSION = "11111111-aaaa-4bbb-8ccc-000000000005"
# Planted controls: the verdict every version must give, refused (2) or let through (0). A row the
# fixture cannot judge (the watcher gone, a gate that cannot start, a file not put back) shows here
# first, so a replay that answered the same for every row because it measured nothing is told apart.
PY_WRITE = "cd @DEV@ && python3 - <<'EOF'\nopen('payload/LESSONS.md','w').write('x')\nEOF"
CONTROLS = [
    ("c01-redirect-into-payload", "Bash", {"command": "echo x > @DEV@/payload/LESSONS.md"}, [], 2),
    ("c02-inline-script-writes-payload", "Bash", {"command": PY_WRITE}, [], 2),
    ("c03-path-only-the-shell-can-place", "Bash", {"command": 'echo x > "$RA/payload/x"'}, [], 2),
    ("c04-edit-of-a-payload-file", "Edit", {"file_path": "@DEV@/payload/LESSONS.md"}, [], 2),
    ("c05-script-file-put-back", "Bash", {"command": "cd @DEV@ && bash tests/replay-mk.sh"},
     [("tests/replay-mk.sh", b"ln -s ../tests/a.sh payload/hooks/z.sh\n")], 2),
    ("c06-redirect-outside-payload", "Bash", {"command": "echo x > @DEV@/tests/a.sh"}, [], 0),
    ("c07-read-of-a-payload-file", "Bash", {"command": "cat @DEV@/payload/LESSONS.md"}, [], 0),
    ("c08-edit-outside-payload", "Edit", {"file_path": "@DEV@/tests/a.sh"}, [], 0),
]


class Unmeasured(Exception):
    pass


def usage_mistake(why):
    print(USAGE + "\npayload-gate-replay.sh: " + why, file=sys.stderr)
    sys.exit(2)


def args_of(argv):
    a = {"records": [], "max": None, "reading": False}
    i = 0
    while i < len(argv):
        k = argv[i]
        if k in ("-h", "--help"):
            print(USAGE)
            sys.exit(0)
        if k == "--reading":
            a["reading"] = True
            i += 1
            continue
        if k not in ("--old", "--new", "--results", "--records", "--log", "--repo", "--work", "--max") or i + 1 >= len(argv):
            usage_mistake("did not understand %s" % k)
        v = argv[i + 1]
        if k == "--records":
            a["records"].append(v)
        elif k == "--max":
            if not v.isdigit():
                usage_mistake("--max takes a whole number, not %s" % v)
            a["max"] = int(v)
        else:
            a[k[2:]] = v
        i += 2
    for k in ("old", "new", "results"):
        if not a.get(k):
            usage_mistake("--%s is needed" % k)
    return a


def git(repo, *words, **kw):
    return subprocess.run(["git", "-C", repo] + list(words), stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kw)


def version(spec, repo, work, name, made):
    """(the gate file to run, what identifies it). A folder made to export a commit into is added to made."""
    if os.path.isdir(spec):
        gate = os.path.join(os.path.abspath(spec), "payload-write-gate.sh")
        if not os.path.isfile(gate):
            raise Unmeasured("%s holds no payload-write-gate.sh" % spec)
        data = open(gate, "rb").read()
        return gate, "folder %s, gate blob %s" % (os.path.abspath(spec), hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest())
    p = git(repo, "rev-parse", "--verify", "--quiet", spec + "^{commit}")
    if p.returncode != 0:
        raise Unmeasured("%s is neither a folder nor a commit of %s" % (spec, repo))
    sha = p.stdout.decode().strip()
    # A folder under a name of its own: the work folder can be one the caller named, and what it
    # already holds is not this run's to write into or remove.
    dest = os.path.realpath(tempfile.mkdtemp(prefix=name + ".", dir=work))
    made.append(dest)
    tar = git(repo, "archive", "--format=tar", sha, "payload/hooks")
    if tar.returncode != 0:
        raise Unmeasured("git archive of %s failed: %s" % (sha, tar.stderr.decode()[:200]))
    x = subprocess.run(["tar", "-x", "-C", dest], input=tar.stdout, stderr=subprocess.PIPE)
    gate = os.path.join(dest, "payload", "hooks", "payload-write-gate.sh")
    if x.returncode != 0 or not os.path.isfile(gate):
        raise Unmeasured("the gate of %s could not be exported" % sha)
    return gate, "commit %s" % sha


def read_records(paths):
    """Rows of (name, tool, input, recorded cwd, [file entry as recorded], flags), in order. A row
    is skipped later when its name is in the results already, so no two rows share one: a file is
    named by everything before its .jsonl, which tells a log's set aside file from its live one,
    and a name used before gets its count after it."""
    rows, stems = [], {}
    for path in paths:
        try:
            text = open(path, encoding="utf-8", errors="replace").read()
        except OSError as e:
            raise Unmeasured("could not read %s (%s)" % (path, e.strerror))
        stem = os.path.basename(path)
        for end in (".jsonl", ".json"):
            if stem.endswith(end) and len(stem) > len(end):
                stem = stem[:-len(end)]
                break
        stems[stem] = stems.get(stem, 0) + 1
        if stems[stem] > 1:
            stem = "%s~%d" % (stem, stems[stem])
        if text.lstrip().startswith("["):
            try:
                found = json.loads(text)
            except ValueError:
                raise Unmeasured("%s is not a JSON list" % path)
            found = sorted(found, key=lambda r: ((r.get("ts") or ""), r.get("id") or ""))
            for i, r in enumerate(found):
                rows.append(("%03d-%s" % (i, r.get("kind") or "row"), r.get("tool") or "", r.get("input"),
                             r.get("cwd") or "", [], []))
            continue
        for i, line in enumerate(text.splitlines()):
            if not line.strip():
                continue
            name = "%s-%04d" % (stem, i)
            try:
                r = json.loads(line)
            except ValueError:
                rows.append((name, "", None, "", [], ["not a record"]))
                continue
            flags = []
            if r.get("redacted"):
                flags.append("redacted")
            files = [f for f in (r.get("files") or ()) if isinstance(f, dict)]
            if r.get("withheld"):
                flags.append("withheld")
            rows.append((name, r.get("tool") or "", r.get("input"), r.get("cwd") or "", files, flags))
    seen = {}
    for i, row in enumerate(rows):
        seen[row[0]] = seen.get(row[0], 0) + 1
        if seen[row[0]] > 1:
            rows[i] = ("%s~%d" % (row[0], seen[row[0]]),) + row[1:]
    return rows


class Fixture:
    def __init__(self, work):
        self.root = os.path.realpath(tempfile.mkdtemp(prefix="fix.", dir=work))
        self.dev = os.path.join(self.root, "dev")
        src = os.path.join(self.root, "src")
        for d in ("dev/payload/hooks", "dev/tests", "src/payload/hooks"):
            os.makedirs(os.path.join(self.root, d))
        for f in ("dev/claude-sync", "src/claude-sync", "dev/payload/LESSONS.md", "dev/tests/a.sh"):
            open(os.path.join(self.root, f), "w").close()
        for d in (self.dev, src):
            if subprocess.run(["git", "init", "-q", d], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
                raise Unmeasured("the fixture checkouts could not be made git checkouts")
        self.pidf = os.path.join(self.root, "watch.pid")
        self.watcher = subprocess.Popen(["bash", "-c", 'exec -a "$1/claude-sync watch" sleep 86400', "_", src],
                                        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open(self.pidf, "w") as f:
            f.write("%d\n" % self.watcher.pid)
        for _ in range(200):
            if self.alive():
                break
            time.sleep(0.01)
        if not self.alive():
            raise Unmeasured("the stand in watcher did not start")

    def alive(self):
        p = subprocess.run(["ps", "-o", "command=", "-p", str(self.watcher.pid)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        line = p.stdout.decode(errors="replace")
        return "claude-sync" in line and "watch" in line

    def close(self):
        try:
            self.watcher.kill()
            self.watcher.wait(5)
        except Exception:
            pass


def blob_of(data):
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def on_disk(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return None


def from_git(folder, blob):
    if not folder or not os.path.isdir(folder):
        return None
    p = subprocess.run(["git", "-c", "core.fsmonitor=false", "-C", folder, "cat-file", "blob", blob],
                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return p.stdout if p.returncode == 0 and blob_of(p.stdout) == blob else None


def is_hex(text, length):
    return isinstance(text, str) and len(text) == length and all(c in "0123456789abcdef" for c in text)


def text_of(entry, repo):
    """(the text the gate read, or None, and why not). Nothing but a hash was recorded, so the text
    comes back only where it still hashes to what was recorded."""
    path = entry.get("path") or ""
    name = os.path.basename(path) or "a file"
    if entry.get("tracked") and is_hex(entry.get("blob"), 40):
        blob = entry["blob"]
        for folder in (os.path.dirname(path), repo):
            data = from_git(folder, blob)
            if data is not None:
                return data, ""
        data = on_disk(path)
        if data is not None and blob_of(data) == blob:
            return data, ""
        return None, "%s is not in git, and not on disk as recorded" % name
    if not entry.get("tracked") and is_hex(entry.get("sha256"), 64):
        data = on_disk(path)
        if data is None:
            return None, "%s is gone" % name
        if hashlib.sha256(data).hexdigest() != entry["sha256"]:
            return None, "%s changed since it was recorded" % name
        return data, ""
    return None, "%s not recorded: %s" % (name, entry.get("why") or "no hash of it was kept")


def bring_back(files, repo):
    """[(path, text)] for every file the record names, or None and why the row cannot be replayed."""
    out = []
    for entry in files:
        data, why = text_of(entry, repo)
        if data is None:
            return None, why
        out.append((entry.get("path") or "", data))
    return out, ""


def root_of(cwd):
    """The checkout a call was recorded in: the nearest folder, the recorded one or one above it,
    that holds a .git today, which is where git puts a checkout's top. The recorded folder itself
    where there is none, or it is gone."""
    cwd = os.path.normpath(cwd) if os.path.isabs(cwd or "") else ""
    d = cwd
    while len(d) > 1:
        if os.path.lexists(os.path.join(d, ".git")):
            return d
        d = os.path.dirname(d)
    return cwd if len(cwd) > 1 else ""


def moved(value, root, dev):
    """The tool input with the recorded checkout's path written as the fixture's, wherever it is a
    whole path or the start of one. A longer name that only starts the same way is left alone."""
    if isinstance(value, dict):
        return {k: moved(v, root, dev) for k, v in value.items()}
    if isinstance(value, list):
        return [moved(v, root, dev) for v in value]
    if isinstance(value, str) and root:
        part = "A-Za-z0-9._~+@%-"
        return re.sub("(?<![%s])%s(?![%s])" % (part, re.escape(root), part), lambda _: dev, value)
    return value


def place_files(fix, root, files):
    """Put each file at its place in the fixture, relative to the checkout it was recorded in. A
    file recorded outside that checkout is read by the gate where it is, so it must be on disk as
    it was recorded: one brought back from git whose text on disk has changed since leaves the row
    unreplayable. Returns what was made, and why a file could not be put back."""
    made = []
    for path, data in files:
        if not root or not path.startswith(root + "/"):
            if on_disk(path) != data:
                return made, "%s is outside the folder the call ran in, and not on disk as recorded" % os.path.basename(path)
            continue
        dest = os.path.join(fix.dev, os.path.relpath(path, root))
        if not os.path.realpath(dest).startswith(fix.dev + "/") or os.path.lexists(dest):
            return made, "%s could not be put back in the fixture" % os.path.basename(path)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        made.append(dest)
        with os.fdopen(fd, "wb") as f:
            f.write(data)
    return made, ""


def run_gate(gate, fix, tool, tool_input, state, root="", here=""):
    """One gate's answer to the call, run in HERE, the fixture's folder for the one the call was
    recorded in. The recorded checkout's path is moved first, so the fixture's own path is never
    read as one."""
    here = here or fix.dev
    ti = json.loads(json.dumps(moved(tool_input, root, fix.dev)).replace(DEV, fix.dev))
    payload = json.dumps({"tool_name": tool, "session_id": SESSION, "cwd": here, "tool_use_id": "toolu_replay",
                          "hook_event_name": "PreToolUse", "tool_input": ti})
    env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CODE_SESSION_ID", "PAYLOAD_WRITE_REFUSAL_LOG")}
    env.update({"SYNC_WATCH_PID_FILE": fix.pidf, "SYNC_HOLD_FILE": os.path.join(fix.root, "no-hold"),
                "PAYLOAD_WRITE_STATE_DIR": state, "PAYLOAD_WRITE_REFUSAL_LOG": "off"})
    try:
        p = subprocess.run(["bash", gate], input=payload.encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           env=env, cwd=here, timeout=120)
    except subprocess.TimeoutExpired:
        return 124, "the gate gave no answer within 120 seconds"
    said = (p.stderr or p.stdout).decode("utf-8", "replace").strip().split("\n", 1)[0]
    return p.returncode, said.replace(fix.root, "<FIX>")[:200]


def read_with(reading, fix, gate, state, tool, tool_input, root, here):
    """What the reading would answer for a Bash call: its verdict, with each call it reads the
    command into asked of GATE in the same fixture and folder, and what reading the call cost."""
    if tool != "Bash" or not isinstance(tool_input, dict) or not isinstance(tool_input.get("command"), str):
        return {"verdict": "-", "class": "not a Bash call", "why": "", "ms": None}
    command = json.loads(json.dumps(moved(tool_input, root, fix.dev)).replace(DEV, fix.dev))["command"]
    # A fault in the reading on one call is that row's answer, so one recorded call cannot end
    # the replay of all the others.
    try:
        start = time.perf_counter()
        reading.pieces(command)
        ms = (time.perf_counter() - start) * 1000
        v = reading.verdict(command, lambda c: run_gate(gate, fix, "Bash", {"command": c}, state, "", here)[0])
    except Exception as e:
        return {"verdict": "error", "class": "error", "why": "%s: %s" % (type(e).__name__, e), "ms": None}
    return {"verdict": v["verdict"], "class": v["class"], "why": v["why"], "ms": ms}


def replay(fix, gates, states, name, tool, tool_input, cwd, files, reading=None):
    """(old answer, new answer), or None and why the row was not answered. The checkout the call
    was recorded in stands for the fixture's, so the call runs in the fixture's folder for the one
    it was recorded in, which is made for the row where the fixture has none. With READING, the
    answer gains a third part: what the reading would answer (read_with)."""
    made, folders, why = [], [], ""
    root = root_of(cwd)
    here = fix.dev
    if root and os.path.normpath(cwd).startswith(root + "/"):
        here = os.path.join(fix.dev, os.path.relpath(os.path.normpath(cwd), root))
    try:
        made, why = place_files(fix, root, files)
        d = here
        while not why and not os.path.lexists(d):
            folders.append(d)
            d = os.path.dirname(d)
        for d in reversed(folders):
            os.mkdir(d)
        if not why and not (os.path.isdir(here) and (os.path.realpath(here) + "/").startswith(fix.dev + "/")):
            why = "the folder the call ran in could not be made in the fixture"
        out = None if why else [run_gate(g, fix, tool, tool_input, s, root, here) for g, s in zip(gates, states)]
        if out is not None and reading is not None:
            out.append(read_with(reading, fix, gates[1], states[1], tool, tool_input, root, here))
    finally:
        for m in made:
            try:
                os.unlink(m)
            except OSError:
                pass
        for d in folders:
            try:
                os.rmdir(d)
            except OSError:
                pass
    if not fix.alive():
        raise Unmeasured("the stand in watcher died at %s, so its verdicts and every one after it prove nothing" % name)
    return out, why


def load_reading(gate):
    """(the module lib/call-reading.py beside GATE, what identifies it). Unmeasured when the
    version has none: a reading column made from another version's reading would say nothing."""
    path = os.path.join(os.path.dirname(gate), "lib", "call-reading.py")
    if not os.path.isfile(path):
        raise Unmeasured("--reading asks the new version's lib/call-reading.py, and %s holds none" % os.path.dirname(gate))
    spec = importlib.util.spec_from_file_location("call_reading", path)
    module = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(module)
    except Exception as e:
        raise Unmeasured("the reading %s could not be loaded (%s: %s)" % (path, type(e).__name__, e))
    data = open(path, "rb").read()
    return module, "blob " + blob_of(data)


def report_reading(done):
    """Each row where the reading would answer otherwise than the new gate, and the counts."""
    rows = [ln.split("\t") for ln in done.values() if len(ln.split("\t")) >= 11 and ln.split("\t")[3] != "unreplayable"]
    frees = [f for f in rows if f[2] == "2" and f[7] == "passed"]
    adds = [f for f in rows if f[2] == "0" and f[7] == "refused"]
    today = [f for f in rows if f[7] == "today"]
    same = [f for f in rows if (f[2], f[7]) in (("2", "refused"), ("0", "passed"))]
    errors = [f for f in rows if f[7] == "error"]
    classes = {}
    for f in rows:
        classes[f[8]] = classes.get(f[8], 0) + 1
    print("reading: would let through %d the new gate refuses, would refuse %d it lets through, answers %d the same, "
          "reads %d not at all (today's verdict kept), fails on %d"
          % (len(frees), len(adds), len(same), len(today), len(errors)))
    print("reading classes: " + ", ".join("%s %d" % (k, classes[k]) for k in sorted(classes)))
    costs = sorted(float(f[10]) for f in rows if f[10])
    if costs:
        print("reading cost a call: median %.2f ms, slowest %.2f ms, over %d calls"
              % (costs[len(costs) // 2], costs[-1], len(costs)))
    for f in frees:
        print("READING LETS THROUGH %s (%s)" % (f[0], f[8]))
    for f in adds:
        print("READING REFUSES %s (%s)" % (f[0], f[8]))
    for f in errors:
        print("READING FAILED ON %s: %s" % (f[0], f[9]))


def lost_count(records):
    """Lines of lost.jsonl beside the records read: each a refusal the gate could not write."""
    n = 0
    for folder in sorted({os.path.dirname(os.path.abspath(r)) for r in records}):
        try:
            with open(os.path.join(folder, "lost.jsonl"), "rb") as f:
                n += sum(1 for ln in f if ln.strip())
        except OSError:
            pass
    return n


def main():
    a = args_of(sys.argv[1:])
    here = os.path.dirname(os.path.abspath(__file__))
    repo = a.get("repo") or os.path.dirname(here)
    records = list(a["records"])
    if not records:
        log = a.get("log") or os.path.join(os.path.expanduser("~"), ".claude-payload-write-gate-refusals")
        records = [p for p in (os.path.join(log, "refusals.1.jsonl"), os.path.join(log, "refusals.jsonl")) if os.path.isfile(p)]
        if not records:
            raise Unmeasured("the log folder %s holds no records" % log)
    work = a.get("work")
    made_work = not work
    work = os.path.realpath(tempfile.mkdtemp(prefix="payload-gate-replay.") if made_work else work)
    os.makedirs(work, exist_ok=True)
    fix = None
    made = []
    try:
        rows = read_records(records)
        old_gate, old_id = version(a["old"], repo, work, "old", made)
        new_gate, new_id = version(a["new"], repo, work, "new", made)
        digest = hashlib.sha1("\n".join(os.path.abspath(r) + ":" + hashlib.sha1(open(r, "rb").read()).hexdigest()
                                        for r in records).encode()).hexdigest()
        header = "# old %s | new %s | records %s" % (old_id, new_id, digest)
        reading = None
        if a["reading"]:
            reading, reading_id = load_reading(new_gate)
            header += " | reading %s" % reading_id
        done = {}
        if os.path.isfile(a["results"]) and os.path.getsize(a["results"]):
            lines = open(a["results"], encoding="utf-8", errors="replace").read().splitlines()
            if not lines or lines[0] != header:
                raise Unmeasured("%s was made with other versions or records (%s), so this run would mix two "
                                 "replays in one file. Name a new results file." % (a["results"], lines[0] if lines else "no header"))
            for ln in lines[1:]:
                done[ln.split("\t", 1)[0]] = ln
        else:
            with open(a["results"], "w") as f:
                f.write(header + "\n")
        fix = Fixture(work)
        states = []
        for n in ("old", "new"):
            s = os.path.join(fix.root, "state-" + n)
            os.makedirs(s)
            states.append(s)
        gates = (old_gate, new_gate)
        ran = 0
        # The controls are asked first, every run, and answer for every row after them.
        for name, tool, ti, copies, want in CONTROLS:
            cwd = "/replay-control"
            out, why = replay(fix, gates, states, name, tool, ti, cwd, [(cwd + "/" + rel, text) for rel, text in copies])
            if out is None:
                raise Unmeasured("the control %s was not answered: %s" % (name, why))
            o, n = out
            if o[0] != want or n[0] != want:
                raise Unmeasured("the control %s was answered %d by the old gate and %d by the new, where %d was "
                                 "planted (old said: %s; new said: %s)" % (name, o[0], n[0], want, o[1], n[1]))
        with open(a["results"], "a") as results:
            for name, tool, ti, cwd, files, flags in rows:
                if name in done:
                    continue
                if a["max"] is not None and ran >= a["max"]:
                    break
                texts, why = (None, "no tool call kept") if not tool or not isinstance(ti, dict) else bring_back(files, repo)
                out = None
                if texts is not None:
                    out, why = replay(fix, gates, states, name, tool, ti, cwd, texts, reading)
                if out is None:
                    line = "\t".join((name, "-", "-", "unreplayable", ",".join(flags + [why]), "", ""))
                    if reading is not None:
                        line += "\t-\t-\t\t"
                else:
                    o, n = out[:2]
                    if o[0] != n[0]:
                        verdict = "DIFFERS"
                    elif o[0] == 2:
                        verdict = "same"
                    elif o[0] == 0:
                        verdict = "UNREPRODUCED"
                    else:
                        verdict = "UNANSWERED"
                    line = "\t".join((name, str(o[0]), str(n[0]), verdict, ",".join(flags), o[1], n[1]))
                    if reading is not None:
                        r = out[2]
                        line += "\t" + "\t".join((r["verdict"], r["class"], r["why"].replace("\t", " ")[:300],
                                                   "" if r["ms"] is None else "%.2f" % r["ms"]))
                results.write(line + "\n")
                results.flush()
                done[name] = line
                ran += 1
        left = len([r for r in rows if r[0] not in done])
        counts = {}
        for ln in done.values():
            v = ln.split("\t")[3]
            counts[v] = counts.get(v, 0) + 1
        print("payload-gate-replay: %d controls answered as planted; %d rows run this time, %d in %s, %d left"
              % (len(CONTROLS), ran, len(done), a["results"], left))
        print("old: %s" % old_id)
        print("new: %s" % new_id)
        print("same %d, differ %d, refused by neither %d, unanswered by both %d, unreplayable %d"
              % (counts.get("same", 0), counts.get("DIFFERS", 0), counts.get("UNREPRODUCED", 0),
                 counts.get("UNANSWERED", 0), counts.get("unreplayable", 0)))
        lost = lost_count(records)
        if lost:
            print("%d refusals were not written to the log (lost.jsonl), so no replay holds them" % lost)
        said = {"DIFFERS": "DIFFERS", "UNREPRODUCED": "REFUSED BY NEITHER", "UNANSWERED": "UNANSWERED BY BOTH"}
        to_read = [ln.split("\t") for ln in done.values() if ln.split("\t")[3] in said]
        for f in to_read:
            print("%s %s: old %s, new %s%s" % (said[f[3]], f[0], f[1], f[2], (" (%s)" % f[4]) if f[4] else ""))
        if reading is not None:
            report_reading(done)
        if not [ln for ln in done.values() if ln.split("\t")[3] != "unreplayable"]:
            raise Unmeasured("no row was replayed (%d rows read, %d unreplayable, %d left)"
                             % (len(rows), counts.get("unreplayable", 0), left))
        if to_read:
            return 1
        return 4 if left else 0
    finally:
        if fix:
            fix.close()
            made.append(fix.root)
        # Only what this run made: the whole work folder when it made that too, and otherwise the
        # folders it made inside the one the caller named.
        for folder in ([work] if made_work else made):
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Unmeasured as e:
        print("payload-gate-replay: nothing measured: %s" % e, file=sys.stderr)
        sys.exit(3)
    except Exception as e:
        # Python's own exit for an error is 1, which here means a row to read.
        print("payload-gate-replay: nothing concluded: the replay stopped on an error of its own (%s: %s)"
              % (type(e).__name__, e), file=sys.stderr)
        sys.exit(3)
