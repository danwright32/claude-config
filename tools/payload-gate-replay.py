"""payload-gate-replay.py: run by tools/payload-gate-replay.sh, which says how to use it.

Replays recorded refusals of payload-write-gate.sh, and the planted controls below, through two
versions of the gate in a throwaway fixture, and lists every row whose verdict differs.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

USAGE = """usage: payload-gate-replay.sh --old <version> --new <version> --results <file>
                              [--records <file>]... [--log <folder>] [--repo <checkout>]
                              [--work <folder>] [--max <rows>]

Replays recorded refusals of the payload write gate through two versions of it, with planted
controls, and lists every row whose verdict differs (claude-config#5148).

  <version>   a git ref of --repo, whose payload/hooks is exported and run as it was at that
              commit; or a folder holding payload-write-gate.sh beside its lib/, run as it is.
  --records   a file of recorded refusals: the gate's own log (refusals.jsonl, one record a
              line), or a JSON list of refusals counted from session transcripts, as the
              investigation of #5081 made them. May be given more than once.
  --log       the gate's log folder: refusals.1.jsonl then refusals.jsonl, and the copies of the
              script files they name, in files/. Read when no --records is given, by default
              from ~/.claude-payload-write-gate-refusals.
  --repo      the checkout a git ref is read from, by default the one this tool is in.
  --results   one line a row. THE PART THAT TAKES MINUTES TO MAKE AGAIN: keep it under your
              working folder in the session's notes folder, never in the scratchpad. A run
              stopped partway goes on from it when started again with the same versions and
              records, and refuses to add to it with any others.
  --work      where the exported gates and the fixture are made: two git checkouts, a stand in
              watcher and a state folder for each gate. Rebuilt in seconds, so it belongs in the
              scratchpad. A new folder under $TMPDIR when left out. Removed at the end.
  --max       at most this many rows this run, to keep one run inside a time limit.

Every row is judged in the fixture's checkout, never in the folder it was recorded in, so the
verdict comes from the gate and not from what that folder holds today. A script file the record
kept a copy of is put back at its place relative to that folder before the row and taken away
after it. Nothing a row holds is ever run: the gate only reads the call.

Exit: 0 every verdict the same, 1 a verdict differs, 2 a usage mistake, 3 nothing was measured:
a control answered other than planted, the watcher died, or the records could not be read.
"""

DEV = "@DEV@"
SESSION = "11111111-aaaa-4bbb-8ccc-000000000005"
# Planted controls: the verdict every version must give, refused (2) or let through (0). A row the
# fixture cannot judge (the watcher gone, a gate that cannot start, a copy not put back) shows here
# first, so a replay that answered the same for every row because it measured nothing is told apart.
PY_WRITE = "cd @DEV@ && python3 - <<'EOF'\nopen('payload/LESSONS.md','w').write('x')\nEOF"
CONTROLS = [
    ("c01-redirect-into-payload", "Bash", {"command": "echo x > @DEV@/payload/LESSONS.md"}, [], 2),
    ("c02-inline-script-writes-payload", "Bash", {"command": PY_WRITE}, [], 2),
    ("c03-path-only-the-shell-can-place", "Bash", {"command": 'echo x > "$RA/payload/x"'}, [], 2),
    ("c04-edit-of-a-payload-file", "Edit", {"file_path": "@DEV@/payload/LESSONS.md"}, [], 2),
    ("c05-script-copy-put-back", "Bash", {"command": "cd @DEV@ && bash tests/replay-mk.sh"},
     [("tests/replay-mk.sh", "ln -s ../tests/a.sh payload/hooks/z.sh\n")], 2),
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
    a = {"records": [], "max": None}
    i = 0
    while i < len(argv):
        k = argv[i]
        if k in ("-h", "--help"):
            print(USAGE)
            sys.exit(0)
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


def version(spec, repo, work, name):
    """(the gate file to run, what identifies it)."""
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
    dest = os.path.join(work, name)
    os.makedirs(dest)
    tar = git(repo, "archive", "--format=tar", sha, "payload/hooks")
    if tar.returncode != 0:
        raise Unmeasured("git archive of %s failed: %s" % (sha, tar.stderr.decode()[:200]))
    x = subprocess.run(["tar", "-x", "-C", dest], input=tar.stdout, stderr=subprocess.PIPE)
    gate = os.path.join(dest, "payload", "hooks", "payload-write-gate.sh")
    if x.returncode != 0 or not os.path.isfile(gate):
        raise Unmeasured("the gate of %s could not be exported" % sha)
    return gate, "commit %s" % sha


def read_records(paths):
    """Rows of (name, tool, input, recorded cwd, [(path, copy file or None)], flags), in order."""
    rows = []
    for path in paths:
        try:
            text = open(path, encoding="utf-8", errors="replace").read()
        except OSError as e:
            raise Unmeasured("could not read %s (%s)" % (path, e.strerror))
        files_dir = os.path.join(os.path.dirname(os.path.abspath(path)), "files")
        stem = os.path.basename(path).split(".")[0]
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
            files = []
            for f in r.get("files") or ():
                copy = os.path.join(files_dir, f.get("blob") or "-") if f.get("kept") else None
                if copy and not os.path.isfile(copy):
                    copy = None
                    flags.append("copy gone")
                elif not copy:
                    flags.append("no copy")
                files.append((f.get("path") or "", copy))
            if r.get("withheld"):
                flags.append("withheld")
            rows.append((name, r.get("tool") or "", r.get("input"), r.get("cwd") or "", files, flags))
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


def place_copies(fix, cwd, files):
    """Put each copy back at its place relative to the recorded folder. Returns what was made,
    and the flags for copies that could not be put back."""
    made, flags = [], []
    for path, copy in files:
        if not copy:
            continue
        if not cwd or not path.startswith(cwd.rstrip("/") + "/"):
            flags.append("copy outside its folder")
            continue
        dest = os.path.join(fix.dev, os.path.relpath(path, cwd))
        if not os.path.realpath(dest).startswith(fix.dev + "/") or os.path.exists(dest):
            flags.append("copy not put back")
            continue
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        shutil.copyfile(copy, dest)
        made.append(dest)
    return made, flags


def run_gate(gate, fix, tool, tool_input, state):
    ti = json.loads(json.dumps(tool_input).replace(DEV, fix.dev))
    payload = json.dumps({"tool_name": tool, "session_id": SESSION, "cwd": fix.dev, "tool_use_id": "toolu_replay",
                          "hook_event_name": "PreToolUse", "tool_input": ti})
    env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CODE_SESSION_ID", "PAYLOAD_WRITE_REFUSAL_LOG")}
    env.update({"SYNC_WATCH_PID_FILE": fix.pidf, "SYNC_HOLD_FILE": os.path.join(fix.root, "no-hold"),
                "PAYLOAD_WRITE_STATE_DIR": state, "PAYLOAD_WRITE_REFUSAL_LOG": "off"})
    try:
        p = subprocess.run(["bash", gate], input=payload.encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           env=env, cwd=fix.dev, timeout=120)
    except subprocess.TimeoutExpired:
        return 124, "the gate gave no answer within 120 seconds"
    said = (p.stderr or p.stdout).decode("utf-8", "replace").strip().split("\n", 1)[0]
    return p.returncode, said.replace(fix.root, "<FIX>")[:200]


def replay(fix, gates, states, name, tool, tool_input, cwd, files):
    made, flags = place_copies(fix, cwd, files)
    try:
        out = [run_gate(g, fix, tool, tool_input, s) for g, s in zip(gates, states)]
    finally:
        for m in made:
            try:
                os.unlink(m)
            except OSError:
                pass
    if not fix.alive():
        raise Unmeasured("the stand in watcher died at %s, so its verdicts and every one after it prove nothing" % name)
    return out, flags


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
    try:
        rows = read_records(records)
        old_gate, old_id = version(a["old"], repo, work, "old")
        new_gate, new_id = version(a["new"], repo, work, "new")
        digest = hashlib.sha1("\n".join(os.path.abspath(r) + ":" + hashlib.sha1(open(r, "rb").read()).hexdigest()
                                        for r in records).encode()).hexdigest()
        header = "# old %s | new %s | records %s" % (old_id, new_id, digest)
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
            files = []
            for rel, text in copies:
                p = os.path.join(work, "copy-" + name)
                with open(p, "w") as f:
                    f.write(text)
                files.append((cwd + "/" + rel, p))
            (o, n), _ = replay(fix, gates, states, name, tool, ti, cwd, files)
            if o[0] != want or n[0] != want:
                raise Unmeasured("the control %s was answered %d by the old gate and %d by the new, where %d was "
                                 "planted (old said: %s; new said: %s)" % (name, o[0], n[0], want, o[1], n[1]))
        with open(a["results"], "a") as out:
            for name, tool, ti, cwd, files, flags in rows:
                if name in done:
                    continue
                if a["max"] is not None and ran >= a["max"]:
                    break
                if not tool or not isinstance(ti, dict):
                    line = "\t".join((name, "-", "-", "unreplayable", ",".join(flags) or "no tool call kept", "", ""))
                else:
                    (o, n), more = replay(fix, gates, states, name, tool, ti, cwd, files)
                    verdict = "same" if o[0] == n[0] else "DIFFERS"
                    if o[0] not in (0, 2) or n[0] not in (0, 2):
                        verdict = "UNANSWERED" if o[0] == n[0] else "DIFFERS"
                    line = "\t".join((name, str(o[0]), str(n[0]), verdict, ",".join(flags + more), o[1], n[1]))
                out.write(line + "\n")
                out.flush()
                done[name] = line
                ran += 1
        left = len([r for r in rows if r[0] not in done])
        counts = {}
        for ln in done.values():
            v = ln.split("\t")[3]
            counts[v] = counts.get(v, 0) + 1
        differ = [ln for ln in done.values() if ln.split("\t")[3] == "DIFFERS"]
        print("payload-gate-replay: %d controls answered as planted; %d rows run this time, %d in %s, %d left"
              % (len(CONTROLS), ran, len(done), a["results"], left))
        print("old: %s" % old_id)
        print("new: %s" % new_id)
        print("same %d, differ %d, unanswered by both %d, unreplayable %d"
              % (counts.get("same", 0), len(differ), counts.get("UNANSWERED", 0), counts.get("unreplayable", 0)))
        for ln in differ:
            f = ln.split("\t")
            print("DIFFERS %s: old %s, new %s%s" % (f[0], f[1], f[2], (" (%s)" % f[4]) if f[4] else ""))
        return 1 if differ else 0
    finally:
        if fix:
            fix.close()
        shutil.rmtree(work if made_work else os.path.join(work, "old"), ignore_errors=True)
        if not made_work:
            shutil.rmtree(os.path.join(work, "new"), ignore_errors=True)
            if fix:
                shutil.rmtree(fix.root, ignore_errors=True)
            for name, *_ in CONTROLS:
                try:
                    os.unlink(os.path.join(work, "copy-" + name))
                except OSError:
                    pass


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Unmeasured as e:
        print("payload-gate-replay: nothing measured: %s" % e, file=sys.stderr)
        sys.exit(3)
