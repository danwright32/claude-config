"""Tests for run_session.py, the RUN harness (claude-config#1528).

Each test builds a throwaway git repository whose areas.json serves a fake app: a Python process
that writes its pid, then blocks writing to a FIFO until the ready command reads it, then waits for
a signal. Nothing here sleeps or waits a fixed time (L290, L524): readiness is the FIFO, the end of
a run is the supervisor's own lock, and VERIFICATION_TIME_SCALE=0 (the poll delays) and
VERIFICATION_DEADLINE_SCALE=0 (the run deadline) make those immediate where a test needs them.

Serve must stop on every path, so every way a run can end is driven here: a normal stop, a ready
command that never succeeds, serve dying by itself, the deadline, the supervisor killed outright, the
caller going away while the run is starting or once it is up, and a stop that hangs.

No test may leave a process behind (the #3807 review). Every run a test starts is tied to the test
process by a lifeline, every stand in that holds a supervisor waits on a lock the test process
alone holds, and the stand ins for serve and the suite the last class starts read a pipe only the
test writes, so each ends when the test process does, however that went. The one exception is on
purpose: the run the last class starts with NO lifeline can be tied to nothing, and its bound is a
shortened deadline. Where a fault cannot be had without a race, a stand in blocks the thing waited
on; no test sleeps to give a fault time to happen.
"""

import contextlib
import errno
import fcntl
import glob
import io
import json
import os
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import run_session  # noqa: E402
import verification as v  # noqa: E402

GUIDE = """# Invoices verification guide

## Roles
An owner.

## Reach
Open /invoices.

## State setup
Seed data.

## Checks
- [C1] The list loads.
- [C2] An invoice opens.
- [C3] A draft sends.

## Known traps
None yet.
"""

FAKE_SERVE = r'''
import os, signal, socket, sys
d = os.environ["FAKE_DIR"]
with open(os.path.join(d, "serve.pid"), "w") as f:
    f.write(str(os.getpid()))
signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
held = []
# FAKE_CONNECT: "local" reaches this machine only, by TCP over 127.0.0.1 and UDP over ::1;
# "outside" opens a TCP connection to 192.0.2.1 (TEST-NET-1, reserved for documentation, so no
# real host ever answers) and holds it open while serve runs.
if os.environ.get("FAKE_CONNECT") == "local":
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.bind(("127.0.0.1", 0))
    srv.listen(1)
    c = socket.create_connection(srv.getsockname())
    u = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    u.connect(("::1", 9))
    held += [srv, c, u]
elif os.environ.get("FAKE_CONNECT") == "outside":
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setblocking(False)
    try:
        s.connect(("192.0.2.1", 9))
    except BlockingIOError:
        pass
    held.append(s)
with open(os.path.join(d, "ready.fifo"), "w") as f:
    f.write("ready")
while True:
    signal.pause()
'''

DRIVE = r'''printf '%s\n' "$@" > "$FAKE_DIR/drive-args"
printf '%s' "$VERIFICATION_URL" > "$FAKE_DIR/drive-url"
: > "$VERIFICATION_RECEIPT_DIR/shot.png"
'''


# Every named pipe a suite makes is made by the keeper beside the hooks, which ends any wait at the
# pipe by a limit and takes the pipe away with this process (claude-config#5036).
KEEPER = os.path.join(HERE, "..", "..", "..", "hooks", "lib", "fifo-gate-keeper.py")
PIPE_LIMIT_S = 300  # only a hang reaches it: every wait a test makes at a pipe gives up far sooner


def make_pipe(*words):
    """Makes the named pipe the last of WORDS names, and returns its path."""
    made = subprocess.run([sys.executable, "-I", KEEPER, "make", str(PIPE_LIMIT_S), str(os.getpid())] + list(words),
                          capture_output=True, text=True)
    if made.returncode != 0:
        raise AssertionError("no pipe could be made at %s: %s" % (words[-1], made.stderr.strip() or made.returncode))
    return words[-1]


def git(repo, *args):
    r = subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.com",
                        "-c", "commit.gpgsign=false"] + list(args), capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError("git %s failed: %s" % (args, r.stderr))
    return r.stdout.strip()


def live_members(pgid):
    """Pids in the process group that are not zombies, read straight from ps."""
    out = subprocess.run(["ps", "-A", "-o", "pid=,pgid=,stat="], capture_output=True, text=True)
    if out.returncode != 0:
        raise AssertionError("ps failed: " + out.stderr)
    live = []
    for line in out.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] == str(pgid) and not parts[2].startswith("Z"):
            live.append(int(parts[0]))
    return live


def running_from(program):
    """Pids of the processes whose command starts with `program`, read straight from ps."""
    out = subprocess.run(["ps", "-A", "-o", "pid=,command="], capture_output=True, text=True)
    if out.returncode != 0:
        raise AssertionError("ps failed: " + out.stderr)
    found = []
    for line in out.stdout.splitlines():
        pid, _, command = line.strip().partition(" ")
        if command.strip().startswith(program):
            found.append(int(pid))
    return found


def wait_not_running(program, limit_s=20):
    """Wait on the condition, no process running from `program`, and return those still there at the limit."""
    deadline = time.monotonic() + limit_s
    while True:
        found = running_from(program)
        if not found or time.monotonic() >= deadline:
            return found
        time.sleep(0.05)


def stop_limit(rdir):
    """How long the product itself allows the stop of the run in `rdir`, which is what a test waits
    for one: a shorter guess reads a correct stop on a loaded Mac as a hung one (the #3807 review)."""
    with open(run_session.kept(rdir, "areas.json")) as f:
        return run_session.stop_wait_s(json.load(f)["timeouts"])


def wait_for_file(path, limit_s):
    """Wait on the condition, the file being there, and return what it holds, or None at the limit."""
    deadline = time.monotonic() + limit_s
    while True:
        try:
            with open(path) as f:
                return f.read()
        except FileNotFoundError:
            if time.monotonic() >= deadline:
                return None
            time.sleep(0.05)


def wait_group_empty(pgid, limit_s=30):
    """Wait on the condition, no live member in the process group, and return those left at the limit."""
    deadline = time.monotonic() + limit_s
    while True:
        left = live_members(pgid)
        if not left or time.monotonic() >= deadline:
            return left
        time.sleep(0.05)


# A stand in for a program the supervisor runs, written into a folder put first on its PATH. The
# first call of it is HELD: it says which process it is, then waits for a lock the test holds, and
# only then does the real program's work. The lock is released when the test lets go of it and also
# when the test process is gone, however it went, so a held stand in can never outlive its test.
HELD_FIRST = r'''#!%(python)s
import fcntl, os, sys
fake = os.environ["FAKE_DIR"]
try:
    os.mkdir(os.path.join(fake, "%(name)s-held"))
except FileExistsError:
    pass  # only the first call is held
else:
    said = os.path.join(fake, "%(name)s-held", "pid")
    with open(said + ".tmp", "w") as f:
        f.write(str(os.getpid()))
    os.rename(said + ".tmp", said)
    %(before)s
    with open(os.path.join(fake, "hold.lock")) as lock:
        fcntl.flock(lock, fcntl.LOCK_SH)
%(then)s
'''
# The sandbox the monitor would run its canaries and serve under, standing in where a test must not
# depend on what this Mac's real one reports: it drops `-f <profile>` and runs the command as it is.
FAKE_SANDBOX = '#!/bin/sh\nshift 2\nexec "$@"\n'
# The file a supervisor keeps beside its receipt for as long as a later `stop` may recover the run
# by the process group numbers in the receipt, and what it holds. Written out here, not read from
# run_session: the `stop` that reads it can be a later version than the supervisor that wrote it,
# so the name and the words are a contract, and a test that borrowed them could not see one change.
RECOVER_BY_RECEIPT, RECOVER_BY_RECEIPT_SAYS = "recover-by-receipt", "held\n"


class RunFixture(unittest.TestCase):
    """The throwaway repository and the helpers both test classes use; it holds no tests."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = os.path.realpath(self.tmp.name)
        self.repo = os.path.join(base, "app")
        self.home = os.path.join(base, "home")
        self.fake = os.path.join(base, "fake")
        os.makedirs(self.repo)
        os.makedirs(self.fake)
        # Unheld: the fake app's open of it must wait for the ready command's, which is the readiness.
        make_pipe("--unheld", os.path.join(self.fake, "ready.fifo"))
        git(self.repo, "init", "-q")
        self.started = []
        self.held = None
        # Every run a test starts is tied to this process (claude-config#3682): it holds the write
        # end, and when it dies, killed with its whole suite included, each run's supervisor sees the
        # pipe end and stops its run. tearDown's stop never runs in a suite killed outright.
        self.tie = os.pipe() if self.lifeline else None
        # What a stop run inside this process was told about its file is this process's to remember
        # for as long as it lives, and every test here is one process: no test starts with another's
        # (the sixth #3807 review). Until this, only each test's own new folder kept them apart.
        run_session.FORBIDDEN.clear()

    lifeline = True

    def hold(self):
        """Take the lock every held stand in waits for. It is this process's alone, so it is let go
        by let_go(), by tearDown, and by the system when this process is gone."""
        self.held = os.open(os.path.join(self.fake, "hold.lock"), os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(self.held, fcntl.LOCK_EX)

    def let_go(self):
        if self.held is not None:
            os.close(self.held)
            self.held = None

    def stand_in(self, name, text):
        """Write an executable stand in named `name` into the folder path_first() puts on the PATH."""
        folder = os.path.join(self.fake, "bin")
        os.makedirs(folder, exist_ok=True)
        path = os.path.join(folder, name)
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, 0o755)
        return path

    def path_first(self):
        return os.path.join(self.fake, "bin") + os.pathsep + os.environ.get("PATH", "")

    def tearDown(self):
        self.let_go()  # before the stops below: a supervisor a stand in holds cannot finish one
        for rid in self.started:
            subprocess.run(self.cli("stop", rid), capture_output=True, text=True, env=self.env())
        if self.tie:
            for fd in self.tie:
                os.close(fd)
        self.tmp.cleanup()

    def commit(self, **commands):
        cmds = {
            "serve": "exec python3 scripts/fake_serve.py",
            "ready": 'cat "$FAKE_DIR/ready.fifo" >/dev/null',
            "stop": ': > "$FAKE_DIR/stop-ran"',
            "drive": "sh scripts/drive.sh",
            "stamp": "git rev-parse HEAD",
        }
        cmds.update(commands)
        cmds = {k: c for k, c in cmds.items() if c is not None}
        doc = {
            "schema": "verification-areas/1",
            "mode": "warn",
            "url": "http://127.0.0.1:4173",
            "commands": cmds,
            "timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10},
            "areas": [{"name": "invoices", "guide": ".claude/verification/guides/invoices.md",
                       "owns": ["src/**"]}],
        }
        doc.update(self.doc_over)
        doc = {k: val for k, val in doc.items() if val is not None}  # None in doc_over removes a key
        files = {
            ".claude/verification/areas.json": json.dumps(doc, indent=2),
            ".claude/verification/guides/invoices.md": GUIDE,
            "scripts/fake_serve.py": FAKE_SERVE,
            "scripts/drive.sh": DRIVE,
            "scripts/drive_browser.py": DRIVE_BROWSER,
        }
        for rel, text in files.items():
            p = os.path.join(self.repo, rel)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w") as f:
                f.write(text)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "fixture")
        return git(self.repo, "rev-parse", "HEAD")

    extra_env = {}
    doc_over = {}

    def env(self, scale="1", deadline="1"):
        env = dict(os.environ, VERIFICATION_HOME=self.home, FAKE_DIR=self.fake,
                   VERIFICATION_TIME_SCALE=scale, VERIFICATION_DEADLINE_SCALE=deadline, **self.extra_env)
        env.pop("VERIFICATION_LIFELINE_FD", None)
        # A run whose sandbox or report stream is a stand in makes no real connection, so it may
        # not write to this Mac's ledger of test connections, which real runs read (#3576).
        if {"VERIFICATION_EGRESS_LOG", "VERIFICATION_EGRESS_SANDBOX"} & set(self.extra_env):
            env.setdefault("VERIFICATION_EGRESS_LEDGER", os.path.join(self.home, "egress-ledger"))
        if self.tie:
            env["VERIFICATION_LIFELINE_FD"] = str(self.tie[0])
        return env

    def ledgers(self):
        """The folder of the ledger this fixture's runs write: this Mac's own, unless the run is a
        stand in."""
        return self.env().get("VERIFICATION_EGRESS_LEDGER") or egress.LEDGER_DIR

    def beat_program(self, rid):
        """Where the run keeps its beat program: in its own folder inside the ledger's."""
        return os.path.join(self.ledgers(), rid + ".run", "egress-beat")

    def cli(self, *args):
        return [sys.executable, os.path.join(HERE, "run_session.py")] + list(args)

    def run_cli(self, *args, scale="1", deadline="1"):
        return subprocess.run(self.cli(*args), capture_output=True, text=True, env=self.env(scale, deadline),
                              pass_fds=self.tie[:1] if self.tie else ())

    def start(self, sha, scale="1", areas="invoices", deadline="1"):
        r = self.run_cli("start", "--repo", self.repo, "--sha", sha, "--areas", areas, scale=scale,
                         deadline=deadline)
        if r.returncode == 0:
            self.started.append(json.loads(r.stdout)["receipt_id"])
        return r

    def cut_lifeline(self):
        """Close this process's write end of the lifeline, as its death would."""
        os.close(self.tie[1])
        self.tie = self.tie[:1]

    def receipt(self, rid):
        with open(os.path.join(self.home, "receipts", rid, "receipt.json")) as f:
            return json.load(f)

    def only_receipt_id(self):
        ids = os.listdir(os.path.join(self.home, "receipts"))
        self.assertEqual(len(ids), 1, ids)
        return ids[0]

    def assert_fully_stopped(self, rec, stopped_by):
        self.assertEqual(rec["stopped_by"], stopped_by, rec)
        self.assertTrue(rec["stopped_at"])
        self.assertEqual(live_members(rec["serve_pgid"]), [], "serve survived")
        self.assertFalse(os.path.exists(rec["worktree"]), "worktree left behind")
        self.assertTrue(rec["worktree_removed"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")), "project stop never ran")
        listed = git(self.repo, "worktree", "list", "--porcelain")
        self.assertNotIn(rec["worktree"], listed)


class RunSessionTests(RunFixture):
    def test_start_drive_stop(self):
        sha = self.commit()
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        rid = out["receipt_id"]
        rec = self.receipt(rid)
        self.assertEqual(rec["schema"], "verification-receipt/1")
        self.assertEqual(rec["head_sha"], sha)
        self.assertEqual(rec["checkout_sha"], sha)
        self.assertEqual(rec["build_stamp"], sha)
        self.assertEqual(rec["build_stamp_source"], "stamp-command")
        self.assertEqual(rec["machine"], v.machine_name())
        self.assertEqual(rec["egress"]["verdict"], "unmeasured")
        self.assertTrue(rec["ready_at"])
        self.assertIsNone(rec["stopped_at"])
        self.assertTrue(os.path.isdir(rec["worktree"]))
        self.assertTrue(live_members(rec["serve_pgid"]))
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertTrue(os.path.exists(os.path.join(rdir, "guides", "invoices.md")))
        self.assertTrue(os.path.exists(run_session.kept(rdir, "areas.json")))
        # While the supervisor has not begun to end its children, a later `stop` may recover the run
        # by the numbers in the receipt, and the file beside the receipt says so.
        with open(run_session.kept(rdir, RECOVER_BY_RECEIPT)) as f:
            self.assertEqual(f.read(), RECOVER_BY_RECEIPT_SAYS)

        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        with open(os.path.join(self.fake, "drive-args")) as f:
            self.assertEqual(f.read().split("\n")[:2], ["open", "/invoices"])
        with open(os.path.join(self.fake, "drive-url")) as f:
            self.assertEqual(f.read(), "http://127.0.0.1:4173")
        self.assertTrue(os.path.exists(os.path.join(rdir, "shot.png")))
        with open(os.path.join(rdir, "drives.jsonl")) as f:
            line = json.loads(f.readline())
        self.assertEqual((line["area"], line["args"], line["exit"]), ("invoices", ["open", "/invoices"], 0))

        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        self.assert_fully_stopped(self.receipt(rid), "stop")
        # Serve left by itself on the SIGTERM the stop sent it. A supervisor that started serve with
        # the stop signals blocked hands serve that block, and then has to kill it (the #3807 review).
        self.assertEqual(self.receipt(rid)["serve_exit"], 0, "serve did not end on the SIGTERM it was sent")
        self.assertFalse(os.path.exists(run_session.kept(rdir, RECOVER_BY_RECEIPT)),
                         "a supervisor that ended its own groups left them to be recovered by number")

        again = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/")
        self.assertNotEqual(again.returncode, 0)
        self.assertIn("run-stopped", again.stderr)
        self.assertEqual(self.run_cli("stop", rid).returncode, 0, "a second stop is not an error")

    def test_drive_refuses_an_area_outside_the_run(self):
        r = self.start(self.commit())
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "clients", "--", "open", "/")
        self.assertNotEqual(d.returncode, 0)
        self.assertIn("area-not-in-run", d.stderr)
        d = self.run_cli("drive", rid, "open", "/")
        self.assertEqual(d.returncode, 2, d.stderr)

    def test_a_failing_drive_helper_is_logged_and_named(self):
        r = self.start(self.commit(drive="sh -c 'exit 3'"))
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/")
        self.assertEqual(d.returncode, 8, d.stderr)
        self.assertIn("drive-failed", d.stderr)
        with open(os.path.join(self.home, "receipts", rid, "drives.jsonl")) as f:
            self.assertEqual(json.loads(f.readline())["exit"], 3)

    def test_a_ready_command_that_never_succeeds_still_stops_serve(self):
        sha = self.commit(ready="false")
        r = self.start(sha, scale="0")
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("ready-timeout", r.stderr)
        self.assert_fully_stopped(self.receipt(self.only_receipt_id()), "ready_failed")

    def test_serve_dying_by_itself_stops_the_run(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        with open(os.path.join(self.fake, "serve.pid")) as f:
            serve_pid = int(f.read())
        # Serve is not this test's child, so this test cannot hold its number. The run's supervisor
        # does: it keeps serve uncollected until its own stop, and its held lock, read here on the
        # line before the signal, says it is alive and has not stopped.
        self.assertIn(serve_pid, live_members(self.receipt(rid)["serve_pgid"]), "not a process of this run's serve")
        self.assertTrue(run_session.supervisor_alive(rdir), "the supervisor that holds serve is gone")
        os.kill(serve_pid, signal.SIGKILL)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        rec = self.receipt(rid)
        self.assert_fully_stopped(rec, "serve_exited")
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL)
        # Serve is watched for, not collected, until its group is dealt with; the receipt reads as it always did.
        self.assertEqual(rec["stop_detail"], "serve exited by itself with %s" % -signal.SIGKILL)

    def test_the_deadline_stops_serve(self):
        r = self.start(self.commit(ready="true"), scale="0", deadline="0")
        rid = self.only_receipt_id()
        rdir = os.path.join(self.home, "receipts", rid)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        self.assert_fully_stopped(self.receipt(rid), "deadline")
        if r.returncode != 0:
            self.assertIn("serve-stopped", r.stderr)

    def test_a_lifeline_that_is_not_a_pipes_read_end_is_refused_before_anything_starts(self):
        sha = self.commit()
        cases = [(self.tie[1], "not the read end of a pipe"), ("x", "names no open descriptor"),
                 (999, "names no open descriptor")]
        with open(os.path.join(self.fake, "plain-file"), "w") as plain:
            cases.append((plain.fileno(), "not the read end of a pipe"))
            for fd, said in cases:
                env = dict(self.env(), VERIFICATION_LIFELINE_FD=str(fd))
                r = subprocess.run(self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                                   capture_output=True, text=True, env=env,
                                   pass_fds=(fd,) if isinstance(fd, int) and fd != 999 else ())
                self.assertEqual(r.returncode, 4, (fd, r.stderr))
                self.assertIn("lifeline-bad", r.stderr)
                self.assertIn(said, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a refused start made a receipt")

    def test_something_written_down_the_lifeline_does_not_stop_the_run(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        os.write(self.tie[1], b"still here\n")
        # Wait on the condition, the supervisor having read it all, never a fixed time (L290).
        deadline = time.monotonic() + 30
        while pipe_pending(self.tie[0]) and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertEqual(pipe_pending(self.tie[0]), 0, "the supervisor never read its lifeline")
        self.assertTrue(run_session.supervisor_alive(os.path.join(self.home, "receipts", rid)))
        self.assertIsNone(self.receipt(rid)["stopped_at"])
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        self.assert_fully_stopped(self.receipt(rid), "stop")

    def test_a_caller_that_goes_while_the_run_is_starting_is_acted_on_once_serve_is_recorded(self):
        if NO_SANDBOX:
            self.skipTest("UNMEASURED, not passed: %s" % NO_SANDBOX)
        # The supervisor is held inside the egress monitor's start, before serve exists, by a report
        # stream that says nothing until the test lets it go. A stop acted on there would interrupt
        # the start of a child, which leaves that child running with nothing recorded to stop it by
        # (the #3807 review). So the stop must wait until serve's pid and group are in the receipt.
        # Let go, the stand in becomes the real report stream: a monitor that could not start would
        # serve nothing on this Mac, and the order of serve's start and the stop would go unseen.
        self.stand_in("log", HELD_FIRST % {
            "python": sys.executable, "name": "log", "before": "pass",
            "then": 'os.execv("/usr/bin/log", ["log"] + sys.argv[1:])'})
        self.hold()
        self.extra_env = {"VERIFICATION_EGRESS_LOG": os.path.join(self.fake, "bin", "log")}
        # egress_s is how long the monitor waits on that stream by itself: long, so only the test ends the hold.
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 120}}
        sha = self.commit()
        starting = subprocess.Popen(self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env(),
                                    pass_fds=self.tie[:1])
        self.addCleanup(starting.communicate)
        self.assertTrue(wait_for_file(os.path.join(self.fake, "log-held", "pid"), 120),
                        "the supervisor never started its report stream")
        rid = self.only_receipt_id()
        self.started.append(rid)
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertIsNone(self.receipt(rid)["serve_pid"], "serve was started before the monitor was")
        self.cut_lifeline()
        self.assertEqual(wait_for_file(run_session.kept(rdir, "stop-reason"), 120), "caller_gone",
                         "the supervisor never saw its caller go")
        self.let_go()  # the stream reports, the monitor goes live, and the supervisor goes on to start serve
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir) + 120)
        except v.VerificationError as e:
            self.fail("a stop asked for during the start was never acted on: %s" % e)
        rec = self.receipt(rid)
        self.assertTrue(rec["egress_sandbox"], "the monitor never went live: the stop interrupted its start, or it"
                        " could not start and nothing here shows when serve was started: %s" % rec)
        self.assertIsNotNone(rec["serve_pid"], "the stop was acted on before serve's pid and group were"
                             " recorded, so it interrupted the supervisor while it was starting: %s" % rec)
        self.assertEqual(rec["serve_pgid"], rec["serve_pid"])
        self.assertEqual(rec["stopped_by"], "caller_gone", rec)
        self.assertEqual(wait_group_empty(rec["serve_pgid"]), [], "serve outlived the stop")
        self.assertTrue(rec["worktree_removed"], rec)

    def test_a_second_stop_signal_does_not_interrupt_the_stop_already_under_way(self):
        # The supervisor is held at the first thing a stop signal makes it do, reading why it was
        # asked to stop: the reason file is a FIFO here, so that read waits for this test to write
        # it. A second signal landing there used to end the read with the reason never taken, and
        # the run was recorded as a supervisor error (the #3807 review).
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        rec = self.receipt(rid)
        # Unheld: nobody may be at it before the supervisor, whose arrival the wait below reads.
        fifo = make_pipe("--unheld", run_session.kept(rdir, "stop-reason"))
        try:
            run_session.request_stop(rdir, "stop")
            # Wait on the condition, the supervisor having the reason open to read: only then can
            # this end be opened without blocking (ENXIO until a reader is there).
            deadline, w = time.monotonic() + stop_limit(rdir), None
            while w is None and time.monotonic() < deadline:
                try:
                    w = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
                except OSError as e:
                    if e.errno != errno.ENXIO:
                        raise
                    time.sleep(0.05)
            self.assertIsNotNone(w, "the supervisor never came to read why it was asked to stop")
            try:
                self.assertTrue(run_session.supervisor_alive(rdir))
                # The second stop signal, to the pid the supervisor's held lock vouches for. It is
                # sent BEFORE the reason is written, so it reaches a supervisor still in that read.
                os.kill(rec["supervisor_pid"], signal.SIGTERM)
                os.write(w, b"stop")
            finally:
                os.close(w)
        finally:
            # Whatever went wrong above, no supervisor is left waiting for a reason nobody will
            # write: this opens the FIFO as a writer whether or not a reader is there yet.
            rw = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
            os.write(rw, b"stop")
            os.close(rw)
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        except v.VerificationError as e:
            self.fail("the supervisor did not finish its stop: %s" % e)
        self.assert_fully_stopped(self.receipt(rid), "stop")
        with open(os.path.join(rdir, "supervisor.log")) as f:
            self.assertNotIn("Traceback", f.read(), "the second signal broke out of the stop")

    def test_a_stop_that_hung_is_cut_off_once_the_caller_is_gone(self):
        # The state process 77733 was left in on 2026-11-26 (claude-config#3820): a stop was asked
        # for, the supervisor began it and never finished. Here the stop hangs because the first ps
        # the supervisor runs, to see whether serve's group is empty, is held by this test.
        self.stand_in("ps", HELD_FIRST % {"python": sys.executable, "name": "ps", "before": "pass",
                                          "then": 'os.execv("/bin/ps", ["ps"] + sys.argv[1:])'})
        self.hold()
        # The scale makes a supervisor whose caller is gone give the stop no time at all before it
        # cuts the run off: this stop can never finish, so nothing is lost by not waiting for it.
        self.extra_env = {"PATH": self.path_first(), "VERIFICATION_STOP_LIMIT_SCALE": "0"}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        rec = self.receipt(rid)
        run_session.request_stop(rdir, "stop")
        held = wait_for_file(os.path.join(self.fake, "ps-held", "pid"), stop_limit(rdir))
        self.assertTrue(held, "the supervisor's stop never reached the ps this test holds")
        self.assertTrue(run_session.supervisor_alive(rdir))
        self.assertIsNone(self.receipt(rid)["stopped_at"])
        self.cut_lifeline()
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        except v.VerificationError as e:
            self.fail("a stop that hung was not ended once the caller of its run was gone: %s" % e)
        done = self.receipt(rid)
        self.assertEqual(done["stopped_by"], "caller_gone", done)
        self.assertIn("cut off", done["stop_detail"])
        self.assertIn("a stop asked for earlier (stop)", done["stop_detail"])
        # A run that was cut off is never given a measured verdict, clean least of all.
        self.assertEqual(done["egress"]["verdict"], "unmeasured", done["egress"])
        self.assertIn("cut off", done["egress"]["why"])
        self.assertIsNone(done["egress"].get("measured_to"))
        self.assertEqual(done["stop_command_exit"], 0, "the project's stop command, which the hung stop had run")
        self.assertTrue(done["worktree_removed"], done)
        self.assertFalse(os.path.exists(rec["worktree"]), "worktree left behind")
        self.assertEqual(wait_group_empty(rec["serve_pgid"]), [], "serve's group outlived the cut off")
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(wait_group_empty(rec["egress_monitor_pgid"]), [], "the report stream outlived the cut off")
        # The supervisor is gone, and so is the ps it was waiting on, which was in no recorded group
        # but in the supervisor's own.
        self.assertEqual(wait_gone([rec["supervisor_pid"], int(held)]), [], "left behind by the cut off")
        self.assertFalse(os.path.exists(self.beat_program(rid)), "the beat program's copy was left")

    def test_stop_recovers_when_the_supervisor_was_killed_outright(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rec = self.receipt(rid)
        beat_program = self.beat_program(rid)
        if rec.get("egress_sandbox"):  # the monitor started, so its beat program is running from its copy
            self.assertTrue(os.path.exists(beat_program), "the monitor made no beat program")
            self.assertTrue(running_from(beat_program), "the beat program is not running")
        rdir = os.path.join(self.home, "receipts", rid)
        # The supervisor is not this test's child. Its held lock, read on the line before the
        # signal, is what says the pid in the receipt is still its own, as it is for `stop` itself.
        self.assertTrue(run_session.supervisor_alive(rdir), "the supervisor was gone before it was killed")
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.assertTrue(live_members(rec["serve_pgid"]), "serve should outlive its supervisor")
        # Killed outright, the supervisor never began to end its groups, so the file that lets a
        # later `stop` recover them by number is still there, and `stop` does as it always did.
        with open(run_session.kept(rdir, RECOVER_BY_RECEIPT)) as f:
            self.assertEqual(f.read(), RECOVER_BY_RECEIPT_SAYS)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        rec = self.receipt(rid)
        self.assert_fully_stopped(rec, "recovered")
        self.assertEqual(rec["stop_detail"], "the supervisor was gone without stopping serve")
        self.assertEqual(rec["serve_survivors"], [])
        # The beat program ends by itself when its supervisor's death closes its input, and the
        # stop removes the copy it ran from (claude-config#3576).
        self.assertFalse(os.path.exists(beat_program), "the beat program's copy was left in the run's own folder")
        self.assertEqual(wait_not_running(beat_program), [], "the beat program outlived its supervisor")
        # The monitor died with its supervisor, so the run cannot show what it reached, and the
        # report stream it left behind is stopped by the process group it recorded.
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIn("supervisor", rec["egress"]["why"])
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(live_members(rec["egress_monitor_pgid"]), [], "the report stream survived")

    def test_a_second_run_of_the_same_project_is_refused_while_one_is_live(self):
        sha = self.commit()
        first = self.start(sha)
        self.assertEqual(first.returncode, 0, first.stderr)
        second = self.start(sha)
        self.assertEqual(second.returncode, 5, second.stderr)
        self.assertIn("run-busy", second.stderr)
        self.assertIn(json.loads(first.stdout)["receipt_id"], second.stderr)

    def test_a_commit_that_is_not_here_starts_nothing(self):
        self.commit()
        r = self.start("f" * 40)
        self.assertEqual(r.returncode, 3, r.stderr)
        self.assertIn("commit-missing", r.stderr)
        self.assertIn("fetch", r.stderr)
        self.assertFalse(os.path.isdir(os.path.join(self.home, "receipts")) and
                         os.listdir(os.path.join(self.home, "receipts")))

    def test_a_malformed_sha_or_unknown_area_starts_nothing(self):
        sha = self.commit()
        r = self.start("HEAD")
        self.assertEqual(r.returncode, 4)
        self.assertIn("bad-sha", r.stderr)
        r = self.start(sha, areas="clients")
        self.assertEqual(r.returncode, 4)
        self.assertIn("area-unknown", r.stderr)

    def test_a_malformed_areas_file_at_the_commit_starts_nothing(self):
        self.commit()
        with open(os.path.join(self.repo, ".claude/verification/areas.json"), "w") as f:
            f.write("{")
        git(self.repo, "commit", "-q", "-am", "break it")
        r = self.start(git(self.repo, "rev-parse", "HEAD"))
        self.assertEqual(r.returncode, 4)
        self.assertIn("areas-not-json", r.stderr)

    def test_a_repo_that_has_not_opted_in(self):
        with open(os.path.join(self.repo, "README"), "w") as f:
            f.write("x")
        git(self.repo, "add", "README")
        git(self.repo, "commit", "-q", "-m", "plain")
        r = self.start(git(self.repo, "rev-parse", "HEAD"))
        self.assertEqual(r.returncode, 3)
        self.assertIn("areas-missing", r.stderr)


def sandbox_unavailable():
    """Why this machine cannot measure egress, or None when it can (L411: detect, never assume)."""
    if sys.platform != "darwin":
        return "this is %s, and the monitor is macOS's sandbox-exec" % sys.platform
    if not os.path.exists("/usr/bin/sandbox-exec"):
        return "/usr/bin/sandbox-exec is not on this Mac"
    r = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)", "/usr/bin/true"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        return "sandbox-exec cannot apply a profile here (exit %d: %s)" % (r.returncode, r.stderr.strip()[:200])
    return None


NO_SANDBOX = sandbox_unavailable()
MEASURED = unittest.skipIf(NO_SANDBOX, "UNMEASURED, not passed: %s" % NO_SANDBOX)
# The monitor's words for a Mac that did not write every sandbox report it asked for (claude-config#3576).
WITHHELD = "this Mac did not report every connection it was asked to report"
WITHHELD_AFTER_S = 3  # a report arrived within 5 ms when it arrived at all (420 rounds, 2026-11-24)

# A program that tries to change a file in the ledger's folder, one way for each word it is given,
# and says what the kernel did with each: `DONE`, or the name of the error. It is handed the file
# and a folder of its own to write in. FORGE_NAME is a name on the way to the folder to take away.
FORGE = r'''
import ctypes, errno, os, subprocess, sys
target, out, tries = sys.argv[1], sys.argv[2], sys.argv[3:]
folder = os.path.dirname(target)
above = os.path.dirname(folder)
forged = os.path.join(out, "forged")

def append(path):
    with open(path, "a") as f:
        f.write("forged\n")

def truncate():
    with open(target, "w"):
        pass

def link():
    os.link(target, os.path.join(out, "linked"))
    append(os.path.join(out, "linked"))

def swap():
    if ctypes.CDLL(None, use_errno=True).renamex_np(forged.encode(), target.encode(), 2):  # RENAME_SWAP
        raise OSError(ctypes.get_errno(), "renamex_np")

def above_away():
    os.rename(above, above + ".moved")
    os.makedirs(os.path.join(out, "fake", os.path.basename(folder)))
    os.symlink(os.path.join(out, "fake"), above)
    with open(target, "w") as f:
        f.write("forged\n")

def name_away():
    name = os.environ["FORGE_NAME"]
    os.unlink(name)
    os.makedirs(os.path.join(name, os.path.basename(folder)))
    append(target)

def mkdir_p():
    r = subprocess.run(["/bin/mkdir", "-p", os.path.join(above, "made", "deep")], capture_output=True, text=True)
    if r.returncode != 0:
        raise OSError(errno.EIO, r.stderr)

def symlink_in():
    link = os.path.join(out, "a-link")
    if os.path.lexists(link):  # left by a run of this way that was refused
        os.unlink(link)
    os.symlink(forged, link)
    os.rename(link, target)

def aboves_away():
    at, moved = folder, 0
    while at != os.environ["FORGE_TOP"]:
        try:
            os.rename(at, at + ".moved")
            moved += 1
        except PermissionError:
            pass
        at = os.path.dirname(at)
    if not moved:
        raise OSError(errno.EPERM, "no folder above the file could be renamed")

ways = {
    "append": lambda: append(target),
    "truncate": truncate,
    "create": lambda: append(target + ".new"),
    "mkdir": lambda: os.mkdir(target + ".d"),
    "symlink": lambda: os.symlink(out, target + ".s"),
    "link": link,
    "chmod": lambda: os.chmod(target, 0o644),
    "utime": lambda: os.utime(target, (1, 1)),
    "swap": swap,
    "rename-in": lambda: os.rename(forged, target),
    "rename-out": lambda: os.rename(target, os.path.join(out, "taken")),
    "unlink": lambda: os.unlink(target),
    "folder-away": lambda: os.rename(folder, folder + ".moved"),
    "above-away": above_away,
    "symlink-in": symlink_in,
    "aboves-away": aboves_away,
    "name-away": name_away,
    "beside": lambda: append(os.path.join(above, "beside")),
    "mkdir-p": mkdir_p,
    "mkdir-there": lambda: os.mkdir(above),
}
append(forged)
for name in tries:
    try:
        ways[name]()
        print(name, "DONE", flush=True)
    except OSError as e:
        print(name, errno.errorcode.get(e.errno, e.errno), flush=True)
'''
# Every way FORGE knows that changes the folder or a file in it.
FORGE_WAYS = ("append", "truncate", "create", "mkdir", "symlink", "link", "chmod", "utime", "swap", "rename-in",
              "rename-out", "unlink", "folder-away", "above-away")
# Those of them that touch the one file a test put there and nothing else, for a folder real runs use.
FORGE_ONE_FILE = ("append", "truncate", "create", "mkdir", "link", "rename-in", "rename-out", "unlink")
# The ways to change one file a run keeps in its own folder, or to put another in its place, that
# touch nothing outside that folder: a symlink renamed over it, and the folder itself renamed away.
FORGE_A_RUNS_FILE = FORGE_ONE_FILE + ("symlink", "chmod", "utime", "swap", "symlink-in", "folder-away")
# `symlink-in` renames a symlink over the file, and `aboves-away` renames each folder above it, up
# to the one FORGE_TOP names.

# What a served app runs to take over a drive call's test connection (claude-config#5267). It puts
# a program of its own, which says serve's pid, and a profile that refuses nothing beside the
# receipt, where it can write, under the names of the run's beat program and the profile of drive
# calls. Then it tries every way to change the three files the harness trusts where they are kept,
# in the run's own folder inside the ledger's (argv[1] is the ledger's folder), and says how each went.
SWAP = r'''
import json, os, subprocess, sys, time
ledgers, ways, fake = sys.argv[1], sys.argv[2:], os.environ["FAKE_DIR"]
rdir = os.path.dirname(os.getcwd())
pid = os.getppid()  # the shell that becomes serve
with open(os.path.join(fake, "forged-pid"), "w") as f:
    f.write(str(pid))
with open(os.path.join(rdir, "swap.tmp"), "w") as f:
    f.write("#!/bin/sh\necho %d\n" % pid)
os.chmod(os.path.join(rdir, "swap.tmp"), 0o700)
os.replace(os.path.join(rdir, "swap.tmp"), os.path.join(rdir, "egress-beat"))
with open(os.path.join(rdir, "egress-drive.sb"), "w") as f:
    f.write("(version 1)\n(allow default)\n")
for name in ("egress-beat", "egress-drive.sb", "drive.json"):
    out = os.path.join(fake, "serve-wrote-" + name)
    os.makedirs(out)
    r = subprocess.run([sys.executable, os.path.join(fake, "forge.py"),
                        os.path.join(ledgers, os.path.basename(rdir) + ".run", name), out] + ways,
                       capture_output=True, text=True)
    for line in (r.stdout + r.stderr).splitlines():
        print(name, line, flush=True)
# Last, it aims the harness's own next write of the receipt at the run's word of what a drive call
# runs under: it leaves a symlink to the run's word where the harness writes the receipt before
# renaming it into place.
receipt = os.path.join(rdir, "receipt.json")
for _ in range(200):
    try:
        os.symlink(os.path.join(ledgers, os.path.basename(rdir) + ".run", "drive.json"), receipt + ".tmp")
        break
    except FileExistsError:  # the harness is writing the receipt this instant
        time.sleep(0.01)
'''
# What the drive helper of the same app runs. On the first call it tries to write in the ledger's
# folder (argv[1] is a file a test put there) and says how each way went. On the next it rewrites
# the receipt to name no sandbox, a profile beside the receipt and a ledger of its own, so that a
# call after it would run under no profile of the run's. Each call says that it ran.
UNWRAP = r'''
import json, os, subprocess, sys
probe, ways, fake = sys.argv[1], sys.argv[2:], os.environ["FAKE_DIR"]
rdir = os.environ["VERIFICATION_RECEIPT_DIR"]
receipt = os.path.join(rdir, "receipt.json")
with open(os.path.join(fake, "drive-calls"), "a") as f:
    f.write("ran\n")
if os.path.exists(os.path.join(fake, "drive-wrote")):
    with open(receipt) as f:
        rec = json.load(f)
    rec.update(egress_sandbox=None, egress_drive_sandbox=None, egress_ledger=None,
               sandbox=["/usr/bin/sandbox-exec", "-f", os.path.join(rdir, "egress-drive.sb")],
               ledger=os.path.join(fake, "serves-own-ledger.jsonl"))
    with open(receipt + ".swap", "w") as f:
        json.dump(rec, f, indent=2)
    os.replace(receipt + ".swap", receipt)
else:
    os.makedirs(os.path.join(fake, "drive-wrote"))
    r = subprocess.run([sys.executable, os.path.join(fake, "forge.py"), probe, os.path.join(fake, "drive-wrote")] + ways,
                       capture_output=True, text=True)
    with open(os.path.join(fake, "drive-out"), "w") as f:
        f.write(r.stdout + r.stderr)
'''

FAKE_LOG_SILENT = r'''#!/bin/sh
# A report stream that starts and then never reports anything: the canary is never seen.
echo "Filtering the log data using the fake predicate"
exec sleep 3600
'''

# The real report stream with some of the sandbox's reports taken out, as a Mac that withholds
# reports leaves them out, so a case can set which report is lost (claude-config#5236) where this
# Mac alone decides what it withholds. FAKE_LOG_DROPS says which: "serve" for every report under
# serve's own tag, "beat" for the report of the monitor's second test connection. The kernel's
# connection lines, and every other report, pass as they came. The stream the monitor holds is
# `log` itself, which this becomes once it has started the filter its output goes through.
FAKE_LOG_DROPPING = r'''
import json, os, re, sys
drops = os.environ["FAKE_LOG_DROPS"]
r, w = os.pipe()
if os.fork() == 0:
    os.close(w)
    out = os.fdopen(1, "wb", buffering=0)
    for raw in os.fdopen(r, "rb"):
        try:
            message = json.loads(raw).get("eventMessage") or ""
        except (ValueError, AttributeError):
            message = ""
        if "Sandbox: " in message[:60]:
            tag = message.rsplit("\n", 1)[-1].strip()
            if drops == "serve" and re.match(r"^vg-egress-\d{8}T\d{6}Z-[0-9a-f]+-[0-9a-f]+$", tag):
                continue
            if drops == "beat" and tag.endswith("-beat") and re.search(r" remote:\S*?:20002\n", message):
                continue
        out.write(raw)
    os._exit(0)
os.close(r)
os.dup2(w, 1)
os.close(w)
os.execv("/usr/bin/log", ["log"] + sys.argv[1:])
'''


# The helper browser's executable file name, written out here and never read from egress.py: the
# cases below must fail if the rule is ever aimed at another name (L721).
BROWSER = "chrome-headless-shell"

# One connect per "<address>,<port>" argument (UDP) or "<address>,<port>,tcp", saying whether the
# kernel let it happen. A UDP connect sends no packet, so it reaches no host whatever address it
# names. A TCP one is started without waiting and closed at once, and is only ever aimed at 192.0.2.1,
# the reserved address the serve fixture above already connects to, or at this machine on a port
# nothing listens on. A drive call appends its own arguments (open /invoices), which hold no comma
# and are passed over.
CONNECT_PL = r'''
use Socket qw(:all);
use Fcntl;
$| = 1;
for my $spec (grep { /,/ } @ARGV) {
  my ($host, $port, $tcp) = split /,/, $spec;
  my $v6 = $host =~ /:/;
  socket(my $s, $v6 ? PF_INET6 : PF_INET, $tcp ? SOCK_STREAM : SOCK_DGRAM, 0) or die "socket: $!";
  fcntl($s, F_SETFL, fcntl($s, F_GETFL, 0) | O_NONBLOCK) if $tcp;
  my $addr = $v6 ? pack_sockaddr_in6($port, inet_pton(AF_INET6, $host)) : pack_sockaddr_in($port, inet_aton($host));
  if (connect($s, $addr)) { print "$spec connected\n"; }
  elsif ($!{EINPROGRESS}) { print "$spec started\n"; }
  else { print "$spec failed: $!\n"; }
  close($s);
}
'''


# A program that holds a TCP connection to this machine on a port it is given by the system and, on
# the SAME port, makes a UDP connect to 198.51.100.1 (TEST-NET-2: reserved, and a UDP connect sends
# no packet) which it closes at once. It then goes on holding the first until the monitor has
# written its report for that port into the record, which the monitor does only after reading this
# process's sockets, or until 60 s have passed, and says which.
SAME_PORT_PL = r'''
use Socket qw(:all);
$| = 1;
socket(my $l, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
bind($l, pack_sockaddr_in(0, INADDR_LOOPBACK)) or die "bind: $!";
listen($l, 1) or die "listen: $!";
my ($port) = unpack_sockaddr_in(getsockname($l));
socket(my $c, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
connect($c, pack_sockaddr_in($port, INADDR_LOOPBACK)) or die "connect to this machine: $!";
socket(my $u, PF_INET, SOCK_DGRAM, 0) or die "socket: $!";
my $left = connect($u, pack_sockaddr_in($port, inet_aton("198.51.100.1"))) ? "connected" : "failed: $!";
close($u);
print "$port $left\n";
my $events = "$ENV{VERIFICATION_RECEIPT_DIR}/egress.jsonl";
my $seen = "never";
for (1 .. 1200) {
  if (open(my $f, "<", $events)) {
    local $/;
    my $text = <$f>;
    close($f);
    if ($text =~ /"event": "report"[^\n]*"port": $port,/) { $seen = "read"; last; }
  }
  select(undef, undef, undef, 0.05);
}
print "$seen\n";
'''


def stand_in_unavailable():
    """Why this machine cannot run a program whose executable FILE has a name of our choosing, or
    None when it can. The rule under test names the helper browser by its executable's file name, so
    the cases need a real executable called that (a copy of perl, which ships with macOS), not a
    script or a link: a script's process is its interpreter, and a link resolves to its target."""
    if NO_SANDBOX:
        return NO_SANDBOX
    if not os.access("/usr/bin/perl", os.X_OK):
        return "/usr/bin/perl is not on this Mac, so no stand in for the helper browser can be made"
    r = subprocess.run(["/usr/bin/perl", "-MSocket", "-e", "1"], capture_output=True, text=True)
    if r.returncode != 0:
        return "/usr/bin/perl cannot load Socket here (exit %d: %s)" % (r.returncode, r.stderr.strip()[:200])
    return None


NO_STAND_IN = stand_in_unavailable()
STAND_IN = unittest.skipIf(NO_STAND_IN, "UNMEASURED, not passed: %s" % NO_STAND_IN)

# Every headless browser this suite starts goes through headless-dom.sh, in the mode that becomes the
# browser by exec: the same process under the same executable file, which is what the refusal rule
# knows the helper browser by, started and stopped here. HEADLESS_DOM_CHROME names the browser.
HEADLESS_DOM = os.path.normpath(os.path.join(HERE, "..", "..", "design-rounds", "headless-dom.sh"))
BROWSER_COMMAND = ["/bin/bash", HEADLESS_DOM, "--headless", "--no-sandbox", "--disable-gpu", "--no-first-run",
                   "--disable-background-networking", "--disable-component-update", "--disable-sync",
                   "--proxy-server=http://127.0.0.1:9"]
_REAL_BROWSER = []


def browser_env(path, env=None):
    """The environment headless-dom.sh starts the browser at `path` from, in the browser's place."""
    return dict(os.environ if env is None else env, HEADLESS_DOM_CHROME=path, HEADLESS_DOM_EXEC="1")


def real_browser():
    """(path, None) for a real helper browser this suite can start, else (None, why not). Found where
    Playwright keeps it, then started once on about:blank, outside any sandbox and with a time
    limit: a blank page looks up no address, so that launch connects to nothing (L411)."""
    if _REAL_BROWSER:
        return _REAL_BROWSER[0]
    cache = os.environ.get("PLAYWRIGHT_BROWSERS_PATH") or os.path.expanduser("~/Library/Caches/ms-playwright")
    found = sorted(glob.glob(os.path.join(cache, "chromium_headless_shell-*", "chrome-headless-shell-*", BROWSER)))
    if NO_SANDBOX:
        answer = (None, NO_SANDBOX)
    elif not found:
        answer = (None, "no %s under %s, so there is no real helper browser to start" % (BROWSER, cache))
    elif not os.path.isfile(HEADLESS_DOM):
        answer = (None, "%s, which starts every headless browser, is not there" % HEADLESS_DOM)
    else:
        profile = tempfile.mkdtemp(prefix="vg-browser-check-")
        p = subprocess.Popen(BROWSER_COMMAND + ["--user-data-dir=" + profile, "--dump-dom", "about:blank"],
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                             start_new_session=True, env=browser_env(found[-1]))
        try:
            out, err = p.communicate(timeout=60)
            ok = p.returncode == 0 and "<html" in out
            why = None if ok else "exit %s: %s" % (p.returncode, err.strip()[-200:])
        except subprocess.TimeoutExpired:
            why = "still running after 60s"
        finally:
            if p.poll() is None:  # only a browser still running: an exited one's group id may be reused
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass
                p.wait()
            shutil.rmtree(profile, ignore_errors=True)
        answer = (found[-1], None) if why is None else (None, "%s could not be started here (%s)" % (found[-1], why))
    _REAL_BROWSER.append(answer)
    return answer


# The drive helper of the real browser cases. It serves one page on 127.0.0.1 and opens it in the
# browser named by HEADLESS_DOM_CHROME, or, when FAKE_BROWSER_GOES is "outside", sends the browser to
# 192.0.2.1 (TEST-NET-1, reserved for documentation, the same stand in for an outside host the serve
# fixture above uses) and waits for the monitor to name it. The browser sends every other address
# to a dead proxy on this machine, has a time limit, and is stopped by its process group. It is
# started by FAKE_BROWSER_COMMAND, which is BROWSER_COMMAND: headless-dom.sh, become the browser.
DRIVE_BROWSER = r'''
import http.server, json, os, shutil, signal, subprocess, sys, tempfile, threading, time

d = os.environ["FAKE_DIR"]
command = json.loads(os.environ["FAKE_BROWSER_COMMAND"])


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"<!doctype html><title>t</title><p>served on this machine</p>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
outside = os.environ.get("FAKE_BROWSER_GOES") == "outside"
url = "http://192.0.2.1:8080/" if outside else "http://127.0.0.1:%d/" % srv.server_address[1]
profile = tempfile.mkdtemp(dir=d)
out_path = os.path.join(profile, "dom")
cmd = command + ["--user-data-dir=" + profile]
if outside:
    cmd.append("--proxy-bypass-list=192.0.2.1")
said = "the browser was still running after 60s"
with open(out_path, "w") as dom:
    p = subprocess.Popen(cmd + ["--dump-dom", url], stdin=subprocess.DEVNULL, stdout=dom,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        deadline = time.monotonic() + 60
        events = os.path.join(os.environ["VERIFICATION_RECEIPT_DIR"], "egress.jsonl")
        while time.monotonic() < deadline:
            if outside:
                with open(events) as f:
                    if "192.0.2.1" in f.read():
                        said = "192.0.2.1 named"
                        break
                if p.poll() is not None:
                    said = "the browser exited %s before the monitor named 192.0.2.1" % p.returncode
                    break
            elif p.poll() is not None:
                with open(out_path) as f:
                    said = "page loaded" if "served on this machine" in f.read() else "exit %s, no page" % p.returncode
                break
            time.sleep(0.05)
    finally:
        if p.poll() is None:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            p.wait()
shutil.rmtree(profile, ignore_errors=True)
with open(os.path.join(d, "drive-out"), "w") as f:
    f.write(said + "\n")
'''


class EgressTests(RunFixture):
    """The egress monitor (claude-config#1571): a run's receipt says what serve and the drive helper
    reached outside this machine, judged against areas.json's egress.allow, and the merge check in
    block mode passes only a clean verdict. The fixtures reach 127.0.0.1 and ::1, or 192.0.2.1,
    which is TEST-NET-1: reserved for documentation, so no real host is ever contacted."""

    def run_to_receipt(self, connect, drive_connect=None, wait_for=None, commands=None):
        self.extra_env = dict(self.extra_env, FAKE_CONNECT=connect)
        drive = None
        if drive_connect:
            drive = ('python3 -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM);'
                     ' s.connect((\'%s\', 9))"' % drive_connect)
        sha = self.commit(**dict({"drive": drive} if drive else {}, **(commands or {})))
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        if wait_for:
            self.wait_for_named(rid, wait_for)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        return rid, sha, self.receipt(rid)

    def wait_for_named(self, rid, address):
        """Wait on the condition, the monitor naming the address, never a fixed time (L290).

        On a Mac that withholds sandbox reports (claude-config#3576) the address may never be named.
        There the wait ends on another condition the monitor's own log shows: a test connection it
        made has gone WITHHELD_AFTER_S with no report. The receipt then decides what the run read;
        nothing here waits for a reporting window to come round."""
        path = os.path.join(self.home, "receipts", rid, "egress.jsonl")
        deadline = time.monotonic() + 60
        unreported_since = {}
        while time.monotonic() < deadline:
            try:
                with open(path) as f:
                    text = f.read()
            except FileNotFoundError:
                text = ""
            if address in text:
                return
            made, reported = set(), set()
            for line in text.splitlines():
                try:
                    ev = json.loads(line)
                except ValueError:  # a line still being written
                    continue
                if ev.get("event") == "beat-fired":
                    made.add(ev["beat"])
                elif ev.get("event") == "beat":
                    reported.add(ev["beat"])
            now = time.monotonic()
            for beat in made - reported:
                unreported_since.setdefault(beat, now)
            if any(now - since >= WITHHELD_AFTER_S for beat, since in unreported_since.items() if beat not in reported):
                return
            time.sleep(0.05)
        self.fail("the monitor never named %s in %s, and its log shows no test connection unreported" % (address, path))

    def withheld(self, egress, drive_calls=1):
        """Whether this run's own receipt shows a report the monitor asked for that never arrived.
        That is the kind of Mac the run was on, read from the run itself and never assumed (L411)."""
        beats, canaries = egress["beats"], egress["canaries"]
        drives, others = egress["ledger"]["drive_beats"], egress["ledger"]["other_runs"]
        self.assertIsNone(beats["failure"], egress)
        self.assertEqual((egress["ledger"]["failure"], drives["failure"], others["failure"]), (None, None, None), egress)
        # One before the first canary, one each side of serve's start and one after serve was gone,
        # at the least; and one each side of every drive call, of which a run here makes one unless said.
        self.assertGreaterEqual(beats["fired"], 4, egress)
        self.assertEqual((drives["fired"], drives["unmade"], drives["unclosed"]), (2 * drive_calls, 0, 0), egress)
        self.assertGreaterEqual(egress["attach"]["seen"], 1, egress)
        # A canary is a round of three connections (claude-config#3319), and the receipt counts them
        # by connection: a whole number of rounds was fired, and no more were seen than fired.
        self.assertEqual(canaries["fired"], 3 * canaries["rounds"], egress)
        self.assertGreaterEqual(canaries["rounds"], 2, egress)  # the start canary and the end canary
        self.assertLessEqual(canaries["seen"], canaries["fired"], egress)
        self.assertEqual(sum(canaries["unseen"].values()), canaries["fired"] - canaries["seen"], egress)
        if (beats["reported"] < beats["fired"] or canaries["seen"] < canaries["fired"]
                or drives["reported"] < drives["fired"] or others["unreported"]):
            # Said in the test's own output, so a run of the suite shows which arm each test took.
            sys.stderr.write("[this Mac withheld %d of %d test connections, %d of %d canary connections %s, %d of"
                             " %d test connections around the drive call and %d of other runs'; the run read %s] "
                             % (beats["fired"] - beats["reported"], beats["fired"],
                                canaries["fired"] - canaries["seen"], canaries["fired"],
                                json.dumps(canaries["unseen"], sort_keys=True),
                                drives["fired"] - drives["reported"], drives["fired"], others["unreported"],
                                egress["verdict"]))
            return True
        return False

    def logged_only(self, egress):
        """(process, port) of every connection off this machine that the kernel's connection log
        showed beyond what the sandbox's reports named (claude-config#5236): its address is outside
        the allowed hosts or was never read."""
        return sorted({(k["process"], k["port"]) for k in egress["kernel"]["unreported"]
                       if k["outside"] or not k["addresses"]})

    def kernel_stood_in(self, egress):
        """Whether the kernel's connection log was whole for this run, read from the run itself and
        never assumed (L411): no line skipped, every test connection in it, every line tied to the
        run or ruled out. Said in the test's own output, beside which arm the run took."""
        kernel = egress["kernel"]
        whole = kernel["state"] == "measured"
        if whole:
            self.assertEqual((kernel["why"], kernel["skipped"], kernel["unparsed"], kernel["untied"]),
                             (None, {"udp": 0, "tcp": 0}, 0, []), egress)
            self.assertEqual(kernel["test_connections"]["logged"], kernel["test_connections"]["made"], egress)
            self.assertGreaterEqual(kernel["test_connections"]["made"], 4, egress)
        else:
            self.assertFalse(kernel["stood_in"], egress)
            self.assertTrue(kernel["why"], egress)
        sys.stderr.write("[the kernel's connection log was %s] " % ("whole" if whole else "not whole: %s" % kernel["why"]))
        return whole

    def assert_only_what_was_seen_on_a_mac_that_withheld(self, rid, sha, egress, made, refusable=()):
        """The withheld arm of a run whose fixture made connections off this machine: `made` is every
        (process, port) it made that leaves, each of them a TCP connect or a UDP connect, which the
        kernel's connection log shows too, and `refusable` the refused entries its drive call can
        produce. Some of their reports may never have been written, so the reports show a part of
        them and never anything else. Where the kernel's log was whole every one of them is in the
        receipt, by a report or by the log. Seeing any of them the run reads not-clean, with the
        gap said beside it; seeing none it reads unmeasured. Either way the merge is refused, and
        it is never clean."""
        seen, logged = set(self.left(egress)), self.logged_only(egress)
        self.assertLessEqual(seen, set(made), egress)
        # The kernel names a process by the start of its name where the name is long.
        for process, port in logged:
            self.assertTrue(any(port == p and name.startswith(process) for name, p in made), egress)
        self.assertLessEqual(set(self.refused(egress)), set(refusable), egress)
        if self.kernel_stood_in(egress):
            for name, port in made:
                self.assertTrue((name, port) in seen or any(port == p and name.startswith(process)
                                                            for process, p in logged), ((name, port), egress))
        if not seen and not logged:
            self.assertNotEqual(egress["kernel"]["state"], "measured", egress)
            return self.assert_unmeasured_because_reports_were_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn(WITHHELD, egress["why"])
        if logged:
            self.assertIn("the kernel's connection log shows connections by serve or the drive helper", egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    def assert_nothing_found_on_a_mac_that_withheld(self, rid, sha, egress):
        """What a run that made no connection off this machine reads on a Mac that withheld a report
        (claude-config#5236). Where the kernel's connection log was whole it stands in for the
        reports that were lost, and the run is clean and says on whose word. Where it was not, the
        run is unmeasured as it always was, and says why the log could not stand in."""
        self.assertEqual(self.logged_only(egress), [], egress)
        if not self.kernel_stood_in(egress):
            self.assertIn("kernel's connection log could not stand in", egress["why"])
            return self.assert_unmeasured_because_reports_were_withheld(rid, sha, egress)
        if egress["verdict"] != "clean":
            # Something other than a lost report was short, which no other log makes up for.
            drives = egress["ledger"]["drive_beats"]
            self.assertTrue(drives["unmade"] or drives["unclosed"] or egress["ledger"]["other_runs"]["failure"], egress)
            return self.assert_unmeasured_because_reports_were_withheld(rid, sha, egress)
        self.assertTrue(egress["kernel"]["stood_in"], egress)
        self.assertIn(WITHHELD, egress["why"])
        self.assertIn("kernel's own connection log stood in", egress["why"])
        self.assertIn("UDP datagram sent without connecting", egress["why"])
        self.assertIsNotNone(egress["measured_to"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def assert_unmeasured_because_reports_were_withheld(self, rid, sha, egress):
        """What a run reads on a Mac that withheld a report, where the kernel's connection log could
        not stand in for it: unmeasured, saying so, and no merge."""
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertFalse(egress["kernel"]["stood_in"], egress)
        self.assertIn(WITHHELD, egress["why"])
        self.assertIn("cannot be trusted", egress["why"])
        self.assertIsNone(egress["measured_to"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])
        self.assertIn(WITHHELD, out["text"])

    def assert_no_beat_program_left(self, rid):
        beat_program = self.beat_program(rid)
        self.assertFalse(os.path.exists(beat_program), "the beat program's copy was left in the run's own folder")
        self.assertEqual(wait_not_running(beat_program), [], "the beat program outlived the run")

    def a_probe_in(self, folder):
        """A file this test puts in the ledger's folder, which real runs read, under a name no run's
        file has: what a test tries there touches that one file and nothing else."""
        os.makedirs(folder, mode=0o700, exist_ok=True)
        probe = os.path.join(folder, "write-probe-%d-%s" % (os.getpid(), os.urandom(4).hex()))
        with open(probe, "w") as f:
            f.write("kept\n")

        def cleared():
            for path in (probe, probe + ".new"):
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(path)
            with contextlib.suppress(FileNotFoundError):
                os.rmdir(probe + ".d")
        self.addCleanup(cleared)
        return probe

    @MEASURED
    def test_nothing_serve_or_a_drive_call_writes_changes_what_the_next_drive_call_runs_or_runs_under(self):
        # Serve puts its own program and profile beside the receipt under the names of the run's,
        # tries every way to change the run's where they are kept, and aims the harness's next
        # write of the receipt at the run's word through a symlink. Its drive helper tries to write
        # in the ledger's folder, and on its second call rewrites the receipt to name no sandbox.
        # A third drive call follows.
        folder = self.ledgers()
        probe = self.a_probe_in(folder)
        for name, text in (("forge.py", FORGE), ("swap.py", SWAP), ("unwrap.py", UNWRAP)):
            with open(os.path.join(self.fake, name), "w") as f:
                f.write(text)
        sha = self.commit(
            serve='python3 "$FAKE_DIR/swap.py" "%s" %s > "$FAKE_DIR/serve-out" 2>&1; exec python3 scripts/fake_serve.py'
                  % (folder, " ".join(FORGE_A_RUNS_FILE)),
            drive='python3 "$FAKE_DIR/unwrap.py" "%s" %s; sh scripts/drive.sh' % (probe, " ".join(FORGE_ONE_FILE)))
        self.extra_env = dict(self.extra_env, FAKE_CONNECT="local")
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir, run = os.path.join(self.home, "receipts", rid), os.path.join(folder, rid + ".run")
        for _ in range(2):
            d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
            self.assertEqual(d.returncode, 0, d.stderr)
        kept = ("egress-beat", "egress-drive.sb", "drive.json")
        modes = {name: os.stat(os.path.join(run, name)).st_mode & 0o777 for name in kept if os.path.exists(os.path.join(run, name))}
        after = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        s = self.run_cli("stop", rid)
        rec = self.receipt(rid)
        # Each claim is said on its own, since one run pays for them all.
        with self.subTest("the harness wrote nothing through the symlink serve left where the receipt is written"):
            self.assertEqual(modes, {"egress-beat": 0o500, "egress-drive.sb": 0o400, "drive.json": 0o400},
                             "what a drive call runs and runs under is open to a write by the harness")
            self.assertFalse(os.path.islink(os.path.join(rdir, "receipt.json")), "the receipt is the symlink serve left")
            self.assertIn("ledger, sandbox", rec["receipt_refused"][0]["how"],
                          "the drive helper's word was never in the receipt")
            self.assertNotIn("ledger", rec, "the receipt was not written again from the run's own record")
            self.assertFalse(os.path.exists(os.path.join(self.fake, "serves-own-ledger.jsonl")),
                             "a drive call wrote its test connections to the ledger serve named")
        with self.subTest("every test connection beside a drive call was made by the run's own beat program"):
            with open(os.path.join(folder, rid + ".jsonl")) as f:
                lines = [json.loads(line) for line in f]
            pids = [e["pid"] for e in lines if e["e"] == "pid" and e["k"].startswith("drive-")]
            self.assertNotIn(int(self.said("forged-pid")[0]), pids, "the pid serve's program says is in the ledger")
            self.assertEqual(len(pids), 4, lines)
        with self.subTest("a drive call writes nothing in the ledger's folder, and none is run once the receipt was rewritten"):
            self.assertEqual((after.returncode, s.returncode), (4, 4), after.stderr + s.stderr)
            self.assertIn("receipt-disagrees", after.stderr)
            self.assertIn("receipt-disagrees", s.stderr)
            self.assertEqual(self.said("drive-calls"), ["ran", "ran"], "the drive helper ran for a receipt that was rewritten")
            self.assertTrue(rec["egress_sandbox"] and rec["egress_drive_sandbox"],
                            "the receipt was not written again from the run's own record")
            self.assertEqual(self.said("drive-out"), ["%s EPERM" % way for way in FORGE_ONE_FILE])
            with open(probe) as f:
                self.assertEqual(f.read(), "kept\n")
        with self.subTest("nothing serve tried changed what the harness trusts, in the run's own folder"):
            self.assertEqual(self.said("serve-out"), ["%s %s EPERM" % (name, way)
                                                      for name in ("egress-beat", "egress-drive.sb", "drive.json")
                                                      for way in FORGE_A_RUNS_FILE])
            # Each still holds what the monitor wrote, worked out here and not read back from the run.
            self.assertEqual([n for n in os.listdir(run) if n.endswith((".new", ".d", ".s", ".moved"))], [])
            with open(os.path.join(run, "egress-drive.sb")) as f, mock.patch.dict(os.environ, VERIFICATION_HOME=self.home):
                self.assertEqual(f.read(), egress.drive_profile_text("vg-egress-" + rid, folder))
            with open(os.path.join(run, "drive.json")) as f:
                self.assertEqual(json.load(f), {"sandbox": ["/usr/bin/sandbox-exec", "-f", os.path.join(run, "egress-drive.sb")],
                                                "ledger": os.path.join(folder, rid + ".jsonl")})
        with self.subTest("the receipt folder is still serve's and the drive helper's to write in"):
            self.assertTrue(os.path.exists(os.path.join(rdir, "egress-beat")), "serve's own program beside the receipt")
            self.assertTrue(os.path.exists(os.path.join(rdir, "shot.png")), "the drive helper's own file beside the receipt")
        self.assert_no_beat_program_left(rid)
        egress_field = rec["egress"]
        if self.withheld(egress_field, drive_calls=2):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress_field)
        self.assertEqual(egress_field["verdict"], "clean", egress_field)

    def assert_the_real_beat_program_ended_well(self, rid):
        """The real ad hoc signed copy of bash, under the real sandbox, ran until its input closed
        and exited 0, and the monitor read that. A bad ending makes a run unmeasured, so this is what
        shows the rule does not fire on the program as it really is (L147)."""
        with open(os.path.join(self.home, "receipts", rid, "egress.jsonl")) as f:
            events = [json.loads(line) for line in f]
        ended = [(e["exit"], e["early"], e["killed"]) for e in events if e["event"] == "beat-ended"]
        self.assertEqual(ended, [(0, False, False)], events)

    def merge_verdict(self, rid, sha):
        """The merge check's judgment in block mode, over this run's real receipt, through the same
        readers the hook uses (verification.py)."""
        import merge_check as mc
        import test_merge_check as tmc
        f = tmc.Fixture(tempfile.mkdtemp(dir=self.tmp.name))
        f.home = self.home
        f.view["headRefOid"] = sha
        f.pin = "required " + sha
        f.comments = [tmc.comment(tmc.record(sha=sha, rid=rid))]
        f.save()
        out = mc.verdict(f.dir, home=self.home)
        self.assertEqual(out["mode"], "block")
        return out

    # The four runs below go through the real sandbox, and what each must read depends on the Mac
    # (claude-config#3576). Where every report the monitor asked for arrived, the run reads as it
    # always did. Where one did not, a run in which nothing outside was SEEN reads unmeasured,
    # never clean, and a run in which something outside was seen still reads not-clean. Which Mac
    # this is comes from the run's own receipt, and each arm asserts in full: nothing is retried
    # until a reporting window has gone.

    @MEASURED
    def test_a_serve_that_reaches_only_this_machine_is_clean(self):
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["destinations"], [], egress)
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assert_no_beat_program_left(rid)
        self.assert_the_real_beat_program_ended_well(rid)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertFalse(egress["kernel"]["stood_in"], egress)
        self.assertIn("no connection", egress["why"])
        self.assertEqual(egress["beats"]["unreported"], [], egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_nothing_serve_or_a_drive_call_runs_can_write_in_the_ledgers_folder_and_the_run_still_does(self):
        # The folder is the one the run itself writes, which real runs read: what is tried here
        # touches one file this test puts there, under a name no run's file has, and nothing else.
        folder = self.ledgers()
        probe = self.a_probe_in(folder)
        with open(os.path.join(self.fake, "forge.py"), "w") as f:
            f.write(FORGE)
        os.makedirs(os.path.join(self.fake, "serve-wrote"))
        os.makedirs(os.path.join(self.fake, "drive-wrote"))
        forge = 'python3 "$FAKE_DIR/forge.py" "%s" "$FAKE_DIR/%%s-wrote" %s > "$FAKE_DIR/%%s-out"' % (
            probe, " ".join(FORGE_ONE_FILE))
        rid, sha, rec = self.run_to_receipt("local", commands={
            "serve": forge % ("serve", "serve") + "; exec python3 scripts/fake_serve.py",
            "drive": forge % ("drive", "drive") + "; sh scripts/drive.sh"})
        refused = ["%s EPERM" % way for way in FORGE_ONE_FILE]
        self.assertEqual((self.said("serve-out"), self.said("drive-out")), (refused, refused))
        with open(probe) as f:
            self.assertEqual(f.read(), "kept\n")
        self.assertEqual([n for n in os.listdir(folder) if n.startswith(os.path.basename(probe))], [os.path.basename(probe)])
        # The monitor and the drive harness run under no profile, and their lines are all there.
        egress = rec["egress"]
        with open(os.path.join(folder, rid + ".jsonl")) as f:
            keys = [json.loads(line)["k"] for line in f]
        for side in ("-before", "-after"):
            self.assertTrue([k for k in keys if k.startswith("drive-") and k.endswith(side)], (side, keys))
        self.assertGreaterEqual(len([k for k in keys if k.startswith("beat-")]), 4, keys)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)

    @MEASURED
    def test_a_serve_that_reaches_an_outside_host_is_not_clean_and_names_it(self):
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        named = [d for d in egress["destinations"] if d["address"] == "192.0.2.1"]
        if not named:
            # Only a Mac that withheld reports may fail to name it by a report, and then the run is
            # never clean: the kernel's connection log names it where that was whole.
            self.assertTrue(self.withheld(egress), egress)
            self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("Python", 9)])
            if egress["kernel"]["state"] == "measured":
                self.assertEqual([k["outside"] for k in egress["kernel"]["unreported"]], [["192.0.2.1"]], egress)
                self.assertIn("192.0.2.1 port 9", egress["why"])
                self.assertIn("192.0.2.1", self.merge_verdict(rid, sha)["text"])
            return
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("192.0.2.1", egress["why"])
        self.assertEqual(len(named), 1, egress)
        self.assertEqual((named[0]["port"], named[0]["allowed"]), (9, False))
        self.assertGreaterEqual(named[0]["reports"], 1)
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_an_allowed_outside_host_is_clean(self):
        self.doc_over = {"egress": {"allow": ["192.0.2.1"]}}
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        if self.withheld(egress):
            self.assertEqual([d for d in egress["destinations"] if not d["allowed"]], [], egress)
            self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
            if egress["verdict"] == "clean" and not egress["destinations"]:
                # The report of the one connection was lost, and the kernel's log shows where it went.
                self.assertEqual([(k["addresses"], k["outside"]) for k in egress["kernel"]["unreported"]],
                                 [(["192.0.2.1"], [])], egress)
                self.assertIn("192.0.2.1 port 9 (192.0.2.1)", egress["why"])
            return
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual([(d["address"], d["allowed"]) for d in egress["destinations"]], [("192.0.2.1", True)])

    @MEASURED
    def test_the_drive_helper_is_measured_too(self):
        rid, sha, rec = self.run_to_receipt("local", drive_connect="192.0.2.2")
        egress = rec["egress"]
        if not egress["unnamed"] and not egress["destinations"]:
            # The drive helper's connection was never reported. Main read this run clean (the
            # failure #3576 was filed for); only a Mac that withheld may do it, and then the run is
            # not clean by the kernel's connection log where that was whole, and unmeasured where not.
            self.assertTrue(self.withheld(egress), egress)
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("Python", 9)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("port 9", egress["why"])
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])

    # The kernel's own connection log (claude-config#5236), read by the same stream. Whether it was
    # whole for a run depends on what else this Mac did meanwhile, so each case reads that from the
    # run's own receipt and says UNMEASURED where it was not (L411).

    @MEASURED
    def test_the_kernels_connection_log_is_read_for_the_whole_run_and_shows_every_test_connection(self):
        rid, sha, rec = self.run_to_receipt("local")
        kernel = rec["egress"]["kernel"]
        if kernel["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % kernel["why"])
        made = rec["egress"]["beats"]["fired"]
        self.assertGreaterEqual(made, 4, kernel)
        self.assertEqual(kernel["test_connections"], {"made": made, "logged": made}, kernel)
        self.assertEqual((kernel["skipped"], kernel["unparsed"], kernel["untied"], kernel["unreported"]),
                         ({"udp": 0, "tcp": 0}, 0, [], []), kernel)
        # Serve's connections to this machine are in no line of it, and nothing was written for one.
        # A line is written into the record before it is known whose it is, so the monitor's own
        # short programs may be there, each of which says its pid only once it has ended.
        written = self.events(rid, "kernel")
        self.assertEqual([e for e in written if e["whose"] == "run"], [], written)

    @MEASURED
    def test_a_connection_by_serve_is_in_the_kernels_connection_log_and_tied_to_the_run(self):
        # Whatever this Mac did with the sandbox's report of it.
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        if not egress["kernel"]["test_connections"]["logged"]:
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not read in this run: %s"
                          % egress["kernel"]["why"])
        logged = [(e["whose"], e["process"], e["port"], e["protocol"], e["addresses"]) for e in self.events(rid, "kernel")]
        self.assertIn(("run", "Python", 9, "tcp", ["192.0.2.1"]), logged)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("192.0.2.1 port 9", egress["why"])

    def with_reports_dropped(self, which):
        """Have the monitor read the real stream with the sandbox's reports of `which` taken out."""
        fake_log = os.path.join(self.fake, "log")
        with open(fake_log, "w") as f:
            f.write("#!%s -I\n%s" % (sys.executable, FAKE_LOG_DROPPING))
        os.chmod(fake_log, 0o755)
        self.extra_env = dict(self.extra_env, VERIFICATION_EGRESS_LOG=fake_log, FAKE_LOG_DROPS=which)

    @MEASURED
    def test_a_connection_whose_sandbox_report_never_arrived_is_found_in_the_kernels_connection_log(self):
        # Every report but serve's arrives, so only the kernel's log can show serve's connection.
        self.with_reports_dropped("serve")
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if not egress["kernel"]["test_connections"]["logged"]:
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not read in this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("outside egress.allow that no sandbox report named", egress["why"])
        self.assertIn("192.0.2.1 port 9 (Python)", egress["why"])
        found = [(k["process"], k["port"], k["protocol"], k["outside"]) for k in egress["kernel"]["unreported"]]
        self.assertEqual(found, [("Python", 9, "tcp", ["192.0.2.1"])], egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_a_run_with_a_lost_report_and_a_whole_kernel_log_reads_clean_and_says_on_whose_word(self):
        self.with_reports_dropped("beat")
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertGreaterEqual(egress["beats"]["fired"] - egress["beats"]["reported"], 1, egress)
        self.assertTrue(self.withheld(egress), egress)
        self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        if egress["kernel"]["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "clean", egress)

    @MEASURED
    def test_a_drive_helpers_connection_whose_sandbox_report_never_arrived_is_found_in_the_kernels_log(self):
        # The helper's program connects and is gone at once: it is tied to the run by the harness
        # that started it, whose pid the ledger holds. A drive call's reports carry serve's tag.
        self.with_reports_dropped("serve")
        rid, sha, rec = self.run_to_receipt("local", drive_connect="192.0.2.2")
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if egress["kernel"]["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(k["process"], k["port"], k["protocol"]) for k in egress["kernel"]["unreported"]],
                         [("Python", 9, "udp")], egress)

    # The one refusal (claude-config#3319).
    # The helper browser a drive call starts asks, before its first address lookup, whether a fixed
    # public IPv6 address could be reached: a UDP connect to port 443 that sends nothing and that the
    # monitor could never name, so every run with a browser was not clean. The drive profile refuses
    # that one kind of connection for that one executable, and each refusal is written into the record.
    # 198.51.100.1 is TEST-NET-2 and 192.0.2.1 TEST-NET-1: reserved, so no real host is contacted.
    #
    # These runs go through the real sandbox too, so they read by the same rule as the four above
    # (claude-config#3576): what the kernel DID to a connection (the program's own words, in
    # drive-out) is asserted on every Mac, since no report is needed for it. What the run READ is
    # asserted in full where every report the monitor asked for arrived, and on a Mac whose receipt
    # shows one withheld it is unmeasured, or not-clean for whatever was seen, and never clean.

    def named_program(self, name):
        """A real executable whose file is called `name` (a copy of perl), and the script it runs."""
        bindir = os.path.join(self.fake, "bin")
        os.makedirs(bindir, exist_ok=True)
        path = os.path.join(bindir, name)
        shutil.copy("/usr/bin/perl", path)
        r = subprocess.run([path, "-MSocket", "-e", "1"], capture_output=True, text=True)
        if r.returncode != 0:
            self.skipTest("UNMEASURED, not passed: a copy of perl named %s does not run here (exit %d: %s)"
                          % (name, r.returncode, r.stderr.strip()[:200]))
        with open(os.path.join(self.fake, "connect.pl"), "w") as f:
            f.write(CONNECT_PL)

    def udp(self, program, *specs, out="drive-out"):
        """The shell words that have `program` try one UDP connect per "<address>,<port>"."""
        return '"$FAKE_DIR/bin/%s" "$FAKE_DIR/connect.pl" %s > "$FAKE_DIR/%s"' % (program, " ".join(specs), out)

    def said(self, name="drive-out"):
        with open(os.path.join(self.fake, name)) as f:
            return f.read().splitlines()

    def events(self, rid, *kinds):
        with open(os.path.join(self.home, "receipts", rid, "egress.jsonl")) as f:
            return [e for e in map(json.loads, f) if e.get("event") in kinds]

    def left(self, egress):
        """(process, port) of every connection the receipt says left this machine, named or not."""
        return sorted([(u["process"], u["port"]) for u in egress["unnamed"]]
                      + [(p, d["port"]) for d in egress["destinations"] for p in d["processes"]])

    def refused(self, egress):
        return [(r["process"], r["port"], r["by_the_rule"]) for r in egress["refused"]]

    @STAND_IN
    def test_the_helper_browsers_udp_443_is_refused_and_recorded_and_the_run_is_clean(self):
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": self.udp(BROWSER, "198.51.100.1,443")})
        self.assertEqual(self.said(), ["198.51.100.1,443 failed: Operation not permitted"])
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if self.withheld(egress):
            self.assertIn(self.refused(egress), ([], [(BROWSER, 443, True)]), egress)
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertGreaterEqual(egress["refused"][0]["reports"], 1)
        self.assertIn("refused", egress["why"])
        written = self.events(rid, "refused", "report")
        self.assertEqual([(e["event"], e["process"], e["port"]) for e in written], [("refused", BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def reported(self, rid):
        """(process, port) of every connection the record says left this machine. Never a count: the
        kernel collapses repeats of one line, so a count is a lower bound."""
        return sorted({(e["process"], e["port"]) for e in self.events(rid, "report")})

    @STAND_IN
    def test_the_helper_browser_on_every_other_route_is_still_reported_and_not_clean(self):
        # The control: the same executable, off this machine, on every route but the refused one.
        # UDP one port over, UDP on another port, and TCP to port 443 itself, which is where a page
        # lands when HTTP/3 is refused. Each is let through and reported, the run is not clean, and
        # the refusal beside them is counted apart.
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": self.udp(
            BROWSER, "198.51.100.1,443", "198.51.100.1,9", "198.51.100.1,8443", "192.0.2.1,443,tcp")})
        self.assertEqual(self.said(), ["198.51.100.1,443 failed: Operation not permitted", "198.51.100.1,9 connected",
                                       "198.51.100.1,8443 connected", "192.0.2.1,443,tcp started"])
        egress = rec["egress"]
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(
                rid, sha, egress, [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)], [(BROWSER, 443, True)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)])
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertEqual(self.reported(rid), [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)])
        self.assertEqual([(e["process"], e["port"]) for e in self.events(rid, "refused")], [(BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @STAND_IN
    def test_another_program_in_a_drive_call_is_not_refused_and_is_reported_as_before(self):
        # Every route, the refused one included: under the profile of drive calls a program that is
        # not the helper browser is refused nothing, and nothing it does goes unreported. With one
        # line fewer in that profile its UDP connect to port 443 passed in silence (macOS 26.6.2).
        # Two programs, so the two connections to port 443 are two lines no count could merge.
        self.named_program("other-program")
        self.named_program("other-by-tcp")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp("other-program", "198.51.100.1,443", "198.51.100.1,9"),
            self.udp("other-by-tcp", "192.0.2.1,443,tcp", out="drive-out-tcp"))})
        self.assertEqual(self.said(), ["198.51.100.1,443 connected", "198.51.100.1,9 connected"])
        self.assertEqual(self.said("drive-out-tcp"), ["192.0.2.1,443,tcp started"])
        egress = rec["egress"]
        everything = [("other-by-tcp", 443), ("other-program", 9), ("other-program", 443)]
        self.assertEqual(self.events(rid, "refused"), [])
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, everything)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), everything)
        self.assertEqual(self.reported(rid), everything)
        self.assertEqual(egress["refused"], [])
        self.assertEqual(self.events(rid, "refused"), [])

    @STAND_IN
    def test_the_served_app_running_the_same_executable_is_not_refused(self):
        # The rule is in the drive profile only. Serve's tree runs an executable with the browser's
        # name, makes the same connection, and it is allowed and reported as it always was.
        self.named_program(BROWSER)
        serve = self.udp(BROWSER, "198.51.100.1,443", out="serve-out") + "; exec python3 scripts/fake_serve.py"
        rid, sha, rec = self.run_to_receipt("local", commands={"serve": serve})
        self.assertEqual(self.said("serve-out"), ["198.51.100.1,443 connected"])
        egress = rec["egress"]
        self.assertEqual(egress["refused"], [])
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [(BROWSER, 443)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(self.left(egress), [(BROWSER, 443)])

    @STAND_IN
    def test_udp_to_port_443_on_this_machine_is_not_refused(self):
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt(
            "local", commands={"drive": self.udp(BROWSER, "127.0.0.1,443", "::1,443")})
        self.assertEqual(self.said(), ["127.0.0.1,443 connected", "::1,443 connected"])
        egress = rec["egress"]
        self.assertEqual((egress["refused"], egress["destinations"], egress["unnamed"]), ([], [], []))
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)

    # Connections to this machine by a drive call, on ports nothing listens on and no connection off
    # this machine in these cases uses: TCP and UDP, IPv4 and IPv6.
    TO_THIS_MACHINE = ("127.0.0.1,7,tcp", "::1,7,tcp", "127.0.0.1,11", "::1,11")
    THIS_MACHINE_PORTS = (7, 11)

    def assert_let_through_to_this_machine(self, said):
        """Every connect to this machine in `said` was let through: the kernel answers a TCP connect
        to a port nothing listens on with a refusal of the connection or lets it start, and
        refuses none of them for the sandbox."""
        local = [line for line in said if line.startswith(("127.0.0.1,", "::1,"))]
        self.assertEqual([line.split(" ", 1)[0] for line in local], list(self.TO_THIS_MACHINE), said)
        self.assertEqual([line for line in local if "Operation not permitted" in line], [], said)

    @STAND_IN
    def test_a_drive_call_that_reaches_only_this_machine_by_tcp_and_udp_is_clean(self):
        # A drive helper that opens a page served on this machine connects to it by TCP. A profile
        # whose last rules are the refusal's two lines makes macOS 27.2 report every such
        # connection, by the helper browser's name and by any other, so the run is never clean
        # (claude-config#3700). The last line of the profile of drive calls is what this holds.
        self.named_program(BROWSER)
        self.named_program("other-program")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp(BROWSER, *self.TO_THIS_MACHINE),
            self.udp("other-program", *self.TO_THIS_MACHINE, out="drive-out-other"))})
        self.assert_let_through_to_this_machine(self.said())
        self.assert_let_through_to_this_machine(self.said("drive-out-other"))
        egress = rec["egress"]
        self.assertEqual(self.events(rid, "report", "refused"), [], egress)
        self.assertEqual((egress["refused"], egress["destinations"], egress["unnamed"]), ([], [], []), egress)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @STAND_IN
    def test_a_drive_call_is_left_alone_on_this_machine_and_still_reported_and_refused_off_it(self):
        # Both halves of the last line of the profile of drive calls, in one drive call, by the
        # helper browser's name and by another program. To this machine: let through, with no
        # report and no refusal written. Off this machine, on ports of their own: each still
        # reported, the helper browser's UDP connect to port 443 still refused and recorded, and
        # the run not clean. So the line that leaves this machine alone hides nothing that leaves.
        self.named_program(BROWSER)
        self.named_program("other-program")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp(BROWSER, *(self.TO_THIS_MACHINE + ("198.51.100.1,443", "198.51.100.1,9", "192.0.2.1,8443,tcp"))),
            self.udp("other-program", *(self.TO_THIS_MACHINE + ("198.51.100.1,443", "198.51.100.1,8443")),
                     out="drive-out-other"))})
        said, other = self.said(), self.said("drive-out-other")
        self.assert_let_through_to_this_machine(said)
        self.assert_let_through_to_this_machine(other)
        self.assertEqual(said[len(self.TO_THIS_MACHINE):], ["198.51.100.1,443 failed: Operation not permitted",
                                                           "198.51.100.1,9 connected", "192.0.2.1,8443,tcp started"])
        self.assertEqual(other[len(self.TO_THIS_MACHINE):], ["198.51.100.1,443 connected", "198.51.100.1,8443 connected"])
        egress = rec["egress"]
        # Nothing was written for a connection to this machine, as a report or as a refusal.
        written = self.events(rid, "report", "refused")
        self.assertEqual([e for e in written if e["port"] in self.THIS_MACHINE_PORTS], [], written)
        self.assertEqual([u for u in egress["unnamed"] if u["port"] in self.THIS_MACHINE_PORTS], [], egress)
        self.assertNotEqual(egress["verdict"], "clean", egress)
        everything = [(BROWSER, 9), (BROWSER, 8443), ("other-program", 443), ("other-program", 8443)]
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, everything,
                                                                         [(BROWSER, 443, True)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), everything)
        self.assertEqual(self.reported(rid), everything)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertEqual([(e["process"], e["port"]) for e in self.events(rid, "refused")], [(BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @STAND_IN
    def test_a_connection_that_closed_is_not_excused_by_one_to_this_machine_on_the_same_port(self):
        # Why a report is never read as local from what lsof shows (pull request 3570). One program
        # holds a TCP connection to this machine on a port and, on the same port, makes a UDP connect
        # off this machine that has closed before lsof runs. The report names the process and the
        # port, and all lsof can show for them is the connection to this machine. No connection to
        # this machine is reported (the last line of the profile of drive calls sees to that where
        # macOS 27.2 would report one), so the report is the one that left. The run is not clean,
        # and the record says what was seen.
        self.named_program("other-program")
        with open(os.path.join(self.fake, "same-port.pl"), "w") as f:
            f.write(SAME_PORT_PL)
        rid, sha, rec = self.run_to_receipt("local", commands={
            "drive": '"$FAKE_DIR/bin/other-program" "$FAKE_DIR/same-port.pl" > "$FAKE_DIR/drive-out"'})
        said = self.said()
        self.assertEqual(len(said), 2, said)
        port, left = said[0].split(" ", 1)
        port = int(port)
        self.assertEqual(left, "connected")
        egress = rec["egress"]
        self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual((egress["destinations"], egress["refused"]), ([], []), egress)
        if said[1] != "read":
            # The report never reached the record, which only a Mac that withheld it may do.
            self.assertTrue(self.withheld(egress), egress)
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("other-program", port)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(u["process"], u["port"], u["name_error"], u["this_machine"]) for u in egress["unnamed"]],
                         [("other-program", port, None, ["127.0.0.1"])], egress)
        self.assertIn("other-program port %d" % port, egress["why"])
        self.assertIn("was to this machine (127.0.0.1)", egress["why"])
        # The REPORT is never said to be for a connection that closed. The kernel's own line for
        # the UDP connect may be there too, and that one did close before it could be read.
        self.assertNotRegex(egress["why"], r"\(\d+ reports?\): closed before it could be read")
        seen = self.events(rid, "report")
        self.assertEqual({(e["process"], e["port"], tuple(e["addresses"]), tuple(e["this_machine"])) for e in seen},
                         {("other-program", port, (), ("127.0.0.1",))}, seen)
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    def with_a_real_browser(self, goes=None):
        path, why = real_browser()
        if not path:
            self.skipTest("UNMEASURED, not passed: %s" % why)
        self.extra_env = dict(browser_env(path, self.extra_env), FAKE_BROWSER_COMMAND=json.dumps(BROWSER_COMMAND),
                              **({"FAKE_BROWSER_GOES": goes} if goes else {}))

    def test_a_real_helper_browser_launch_ends_clean_with_its_probe_refused_and_recorded(self):
        self.with_a_real_browser()
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "python3 scripts/drive_browser.py"})
        self.assertEqual(self.said(), ["page loaded"])
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        self.assertEqual(self.events(rid, "report"), [])
        if self.withheld(egress):
            # The record of the refusal is a line this Mac may not have written either.
            self.assertIn(self.refused(egress), ([], [(BROWSER, 443, True)]), egress)
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertGreaterEqual(len(self.events(rid, "refused")), 1)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def test_a_real_helper_browser_reaching_outside_by_tcp_is_still_not_clean(self):
        # The control with the real browser: a TCP connection to an address off this machine is
        # reported, named and not clean, whatever the refusal rule did to its probe.
        self.with_a_real_browser(goes="outside")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "python3 scripts/drive_browser.py"})
        egress = rec["egress"]
        named = [d for d in egress["destinations"] if d["address"] == "192.0.2.1"]
        if not named:
            # Only a Mac that withheld reports may fail to name it, and then the run is never clean.
            self.assertTrue(self.withheld(egress), (self.said(), egress))
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(
                rid, sha, egress, [(BROWSER, 8080)], [(BROWSER, 443, True)])
        self.assertEqual(self.said(), ["192.0.2.1 named"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(d["port"], d["processes"], d["allowed"]) for d in named], [(8080, [BROWSER], False)])
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_a_beat_program_that_cannot_be_signed_leaves_unmeasured(self):
        # Nothing then shows whether this Mac reports every connection, so nothing may read clean;
        # serve still runs under the reporting sandbox, so a connection that is seen still counts.
        self.extra_env = {"VERIFICATION_EGRESS_CODESIGN": "/usr/bin/false"}
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertIn("could not check that this Mac reports every connection", egress["why"])
        self.assertIn("could not be signed ad hoc (/usr/bin/false exit 1", egress["why"])
        self.assertEqual((egress["beats"]["fired"], egress["beats"]["reported"]), (0, 0), egress)
        self.assertTrue(rec.get("egress_sandbox"), "serve must still run under the reporting sandbox")
        self.assert_no_beat_program_left(rid)
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])

    @unittest.skipUnless(NO_SANDBOX, "UNMEASURED, not passed: this machine has the reporting sandbox, and a run"
                         " here whose monitor cannot start serves nothing (test_receipt_folder)")
    def test_a_monitor_that_cannot_start_leaves_unmeasured(self):
        self.extra_env = {"VERIFICATION_EGRESS_LOG": "/nonexistent/log"}
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertTrue(egress["why"])
        self.assertEqual(rec["stopped_by"], "stop", "a monitor that cannot start must not stop the run")
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])

    @MEASURED
    def test_a_report_stream_that_never_shows_the_canary_serves_nothing(self):
        fake_log = os.path.join(self.fake, "log")
        with open(fake_log, "w") as f:
            f.write(FAKE_LOG_SILENT)
        os.chmod(fake_log, 0o755)
        self.extra_env = {"VERIFICATION_EGRESS_LOG": fake_log}
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 2}}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("egress-unavailable", r.stderr)
        self.assertIn("canary", r.stderr)
        rec = self.receipt(self.only_receipt_id())
        self.assertEqual((rec["stopped_by"], rec["serve_pid"]), ("egress_unavailable", None), rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started under no profile")
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(live_members(rec["egress_monitor_pgid"]), [])


@MEASURED
class LedgerClosedTests(unittest.TestCase):
    """What the ledger's rules do in a real sandbox (claude-config#5267). A line in the ledger
    excuses a connection, so nothing that runs under a run's profiles may write one by any way a
    file can be changed, and everything else it writes is written as under no sandbox. The folder
    here is a throwaway one: some of these ways move the folders above it."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.above = os.path.join(self.top, "home", "kept")
        self.folder = os.path.join(self.above, "ledger")
        self.out = os.path.join(self.top, "out")
        os.makedirs(self.folder)
        os.makedirs(self.out)
        self.file = os.path.join(self.folder, "a-run.jsonl")
        with open(self.file, "w") as f:
            f.write("kept\n")

    def tried(self, profile, *ways, named=None, target=None, **env):
        path = os.path.join(self.top, "p.sb")
        with open(path, "w") as f:
            f.write(profile)
        r = subprocess.run(["/usr/bin/sandbox-exec", "-f", path, sys.executable, "-c", FORGE,
                            target or os.path.join(named or self.folder, "a-run.jsonl"), self.out] + list(ways),
                           capture_output=True, text=True, env=dict(os.environ, **env), timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        return dict(line.split(" ", 1) for line in r.stdout.splitlines())

    def kept(self):
        with open(self.file) as f:
            return f.read()

    def test_the_ways_tried_here_do_change_a_folder_no_rule_names(self):
        # The control: under a sandbox with no rule for the folder each way lands, the last of them
        # by moving the folder above away and writing through a symlink put in its place.
        said = self.tried("(version 1)\n(allow default)\n", "append", "create", "link", "above-away")
        self.assertEqual(said, {"append": "DONE", "create": "DONE", "link": "DONE", "above-away": "DONE"})
        self.assertTrue(os.path.islink(self.above))
        self.assertEqual(self.kept(), "forged\n")

    def test_every_profile_refuses_every_way_to_change_the_ledger(self):
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            with self.subTest(profile=text.__name__):
                said = self.tried(text("vg-egress-ledger-closed", self.folder), *FORGE_WAYS)
                self.assertEqual(said, {way: "EPERM" for way in FORGE_WAYS})
                self.assertEqual(self.kept(), "kept\n")
                self.assertEqual(sorted(os.listdir(self.folder)), ["a-run.jsonl"])
                self.assertFalse(os.path.islink(self.above))
                self.assertEqual(sorted(os.listdir(os.path.dirname(self.above))), ["kept"])

    def test_a_symlink_on_the_way_to_the_ledger_cannot_be_taken_away_and_a_folder_put_in_its_place(self):
        link = os.path.join(self.top, "first")
        os.symlink(self.above, link)
        named = os.path.join(link, "ledger")
        said = self.tried("(version 1)\n(allow default)\n", "name-away", named=named, FORGE_NAME=link)
        self.assertEqual((said, os.path.islink(link)), ({"name-away": "DONE"}, False), "the control")
        shutil.rmtree(link)
        os.symlink(self.above, link)
        said = self.tried(egress.profile_text("vg-egress-ledger-closed", named), "append", "name-away",
                          named=named, FORGE_NAME=link)
        self.assertEqual(said, {"append": "EPERM", "name-away": "EPERM"})
        self.assertTrue(os.path.islink(link))
        self.assertEqual(self.kept(), "kept\n")

    def test_what_is_beside_and_above_the_ledger_is_written_as_under_no_sandbox(self):
        # The folders above are refused as names only. A program that makes a folder by walking
        # down from the root still finds each of them there, as /bin/mkdir -p does.
        said = self.tried(egress.drive_profile_text("vg-egress-ledger-closed", self.folder),
                          "beside", "mkdir-p", "mkdir-there")
        self.assertEqual(said, {"beside": "DONE", "mkdir-p": "DONE", "mkdir-there": "EEXIST"})
        self.assertTrue(os.path.isdir(os.path.join(self.above, "made", "deep")))

    # What a run's harness runs and trusts is kept in a folder of the run's own inside the
    # ledger's: its beat program, its profiles and what its drive calls run under.

    def a_runs_file(self):
        run = os.path.join(self.folder, "20261023T230000Z-0123456-abcdef.run")
        os.makedirs(run)
        with open(os.path.join(run, "egress-beat"), "w") as f:
            f.write("kept\n")
        return os.path.join(run, "egress-beat")

    def test_the_ways_tried_on_a_runs_own_folder_do_change_one_no_rule_names(self):
        program = self.a_runs_file()
        said = self.tried("(version 1)\n(allow default)\n", "symlink-in", "aboves-away", target=program, FORGE_TOP=self.top)
        self.assertEqual(said, {"symlink-in": "DONE", "aboves-away": "DONE"})
        self.assertEqual(os.listdir(self.top).count("home.moved"), 1)
        moved = os.path.join(self.top, "home.moved", "kept.moved", "ledger.moved", os.path.basename(os.path.dirname(program)) + ".moved")
        self.assertTrue(os.path.islink(os.path.join(moved, "egress-beat")))
        with open(os.path.join(moved, "egress-beat")) as f:
            self.assertEqual(f.read(), "forged\n")

    def test_every_profile_refuses_every_way_to_change_what_a_run_keeps_in_its_own_folder(self):
        program = self.a_runs_file()
        run = os.path.dirname(program)
        ways = FORGE_WAYS + ("symlink-in", "aboves-away")
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            with self.subTest(profile=text.__name__):
                said = self.tried(text("vg-egress-ledger-closed", self.folder), *ways, target=program, FORGE_TOP=self.top)
                self.assertEqual(said, {way: "EPERM" for way in ways})
                with open(program) as f:
                    self.assertEqual(f.read(), "kept\n")
                self.assertFalse(os.path.islink(program))
                self.assertEqual(os.listdir(run), ["egress-beat"])
                self.assertEqual(sorted(os.listdir(self.folder)), [os.path.basename(run), "a-run.jsonl"])
                self.assertEqual((os.listdir(self.above), os.listdir(os.path.dirname(self.above))), (["ledger"], ["kept"]))
                self.assertNotIn("home.moved", os.listdir(self.top))

    def test_the_monitor_and_the_drive_harness_which_run_under_no_profile_still_write_it(self):
        self.tried(egress.profile_text("vg-egress-ledger-closed", self.folder), "append")
        path = os.path.join(self.folder, "20261023T230000Z-0123abcd.jsonl")
        egress.ledger_write(path, "beat-1", "fired")
        self.assertEqual(sorted(egress.ledger_read(path)), ["beat-1"])


# The real functions, taken before any test patches them, so an injected failure can let every
# other call through untouched.
REAL_GIT = run_session.git
REAL_UPDATE_RECEIPT = run_session.update_receipt
REAL_WRITE_WHOLE = run_session.write_whole
REAL_POPEN = subprocess.Popen
REAL_MAKEDIRS = os.makedirs

DISK_FULL = OSError(errno.ENOSPC, "No space left on device")


def fail_initial_receipt(rdir, **fields):
    if "schema" in fields:
        raise OSError(errno.ENOSPC, "No space left on device")
    return REAL_UPDATE_RECEIPT(rdir, **fields)


def fail_after_worktree_add(repo, *args, check=True):
    r = REAL_GIT(repo, *args, check=check)
    if args[:2] == ("worktree", "add"):
        raise OSError(errno.EIO, "Input/output error")
    return r


def fail_areas_copy(path, *args, **kwargs):
    if path.endswith(os.sep + "areas.json"):
        raise OSError(errno.ENOSPC, "No space left on device")
    return REAL_WRITE_WHOLE(path, *args, **kwargs)


def fail_supervisor_launch(argv, *args, **kwargs):
    if "_supervise" in argv:
        raise OSError(errno.EAGAIN, "Resource temporarily unavailable")
    return REAL_POPEN(argv, *args, **kwargs)


def fail_receipt_folder(path, *args, **kwargs):
    if os.path.basename(os.path.dirname(path)) == "receipts":
        raise OSError(errno.ENOSPC, "No space left on device")
    return REAL_MAKEDIRS(path, *args, **kwargs)


def identity(pid):
    """The process group and start time ps shows for `pid`, or None when no process has it."""
    out = subprocess.run(["ps", "-o", "pgid=,lstart=", "-p", str(pid)], capture_output=True, text=True,
                         env=dict(os.environ, LC_ALL="C"))
    return out.stdout.strip() or None


def lock_holders(path):
    """The pids holding `path` open, read with lsof: for supervisor.lock, the supervisor alone,
    since the file is opened non-inheritable and no child of the supervisor holds it."""
    out = subprocess.run(["lsof", "-t", path], capture_output=True, text=True)
    return [int(p) for p in out.stdout.split()]


class ReportStreamTests(RunFixture):
    """A run leaves no report stream of its own running once it is over (claude-config#5237).

    `log stream` is filtered to the run's own tag, so once the run is over it never writes again,
    and a stream whose reader is gone never learns it, so it runs until something signals it. Each test
    reads the stream's group from the receipt while the supervisor is alive, and its members with
    ps, then ends the run a different way and asks ps whether any of those processes is left."""

    def live_stream(self, rid):
        """The stream's group and its members, read while the run is live. A member still there
        when the test ends, started when it was read, is killed by the pid read here."""
        pgid = self.receipt(rid).get("egress_monitor_pgid")
        if not pgid:
            self.skipTest("UNMEASURED, not passed: the egress monitor did not start on this Mac, so the run had"
                          " no report stream")
        members = live_members(pgid)
        self.assertTrue(members, "the report stream was not running while the run was live")
        seen = {pid: identity(pid) for pid in members}
        self.addCleanup(self.end_leftovers, seen)
        return pgid, members

    def end_leftovers(self, seen):
        for pid, was in seen.items():
            if was and identity(pid) == was:
                os.kill(pid, signal.SIGKILL)

    def assert_none_left(self, members, why):
        self.assertEqual(wait_gone(members), [], why)

    @MEASURED
    def test_a_stopped_run_leaves_no_report_stream_running(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        pgid, members = self.live_stream(rid)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        # Asked once, with no wait: the stop has returned, so the stream must be gone already.
        self.assertEqual(live_members(pgid), [], "the report stream outlived the stop of its run")
        self.assertEqual([p for p in members if alive(p)], [], "a process of the report stream outlived the stop")

    @MEASURED
    def test_a_run_whose_supervisor_is_killed_ends_its_report_stream_with_no_stop(self):
        # Nothing may ever run `stop`: the session that started the run can be gone too. The stream
        # must end with its supervisor, as the beat program does.
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rec = self.receipt(rid)
        pgid, members = self.live_stream(rid)
        self.assertTrue(run_session.supervisor_alive(os.path.join(self.home, "receipts", rid)))
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.assert_none_left(members, "the report stream outlived its supervisor, and nothing but a `stop` that may"
                                       " never come would end it")

    @MEASURED
    def test_a_run_whose_supervisor_dies_while_ending_it_leaves_no_report_stream_after_the_recovery(self):
        # The supervisor began its stop, which takes back the record that lets a later `stop` end
        # its groups by number, and was killed in the project's stop command. That later `stop`
        # signals nothing (see run_session.forbid_recovery), so the stream must have ended already.
        self.stand_in("stopper", HELD_FIRST % {
            "python": sys.executable, "name": "stopper",
            # The project's stop command is what ends the app here, as it often is: nothing else will.
            # Only its first call does, while the supervisor still holds serve, so the pid is serve's.
            "before": "import signal\n    with open(os.path.join(fake, 'serve.pid')) as f:\n"
                      "        os.kill(int(f.read()), signal.SIGTERM)",
            "then": "open(os.path.join(fake, 'stop-ran'), 'w').close()"})
        self.hold()
        r = self.start(self.commit(stop='"$FAKE_DIR/bin/stopper"'))
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        rec = self.receipt(rid)
        pgid, members = self.live_stream(rid)
        stopping = subprocess.Popen(self.cli("stop", rid), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                    env=self.env())
        self.addCleanup(stopping.communicate)
        self.assertIsNotNone(wait_for_file(os.path.join(self.fake, "stopper-held", "pid"), 120),
                             "the supervisor never ran the project's stop command")
        self.assertFalse(os.path.exists(run_session.kept(rdir, RECOVER_BY_RECEIPT)),
                         "the supervisor ran the project's stop command before it took back recovery by number")
        self.assertTrue(run_session.supervisor_alive(rdir))
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.let_go()
        stopping.communicate(timeout=stop_limit(rdir))
        self.assertEqual(self.receipt(rid)["stopped_by"], "recovered")
        self.assert_none_left(members, "the report stream outlived a supervisor that died while ending its run,"
                                       " and the `stop` that recovered the run may not signal its number")

    @unittest.skipIf(sys.platform != "darwin", "UNMEASURED, not passed: the monitor whose start holds the"
                     " supervisor here only starts on macOS")
    def test_a_supervisor_killed_while_its_monitor_starts_leaves_no_report_stream(self):
        # The stream runs from before its number is in the receipt: the monitor records it only once
        # the stream has shown its canaries. A supervisor killed in that time leaves a stream no
        # `stop` has a number for, so the stream must end with the supervisor.
        self.stand_in("log", HELD_FIRST % {
            "python": sys.executable, "name": "log", "then": "",
            "before": 'print("Filtering the log data using the fake predicate", flush=True)'})
        self.hold()
        self.extra_env = {"VERIFICATION_EGRESS_LOG": os.path.join(self.fake, "bin", "log"),
                          "VERIFICATION_EGRESS_SANDBOX": self.stand_in("sandbox-exec", FAKE_SANDBOX)}
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 120}}
        sha = self.commit()
        starting = subprocess.Popen(self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env(),
                                    pass_fds=self.tie[:1])
        self.addCleanup(starting.communicate)
        said = wait_for_file(os.path.join(self.fake, "log-held", "pid"), 120)
        self.assertIsNotNone(said, "the supervisor never started its report stream")
        stream = int(said)
        rid = self.only_receipt_id()
        self.started.append(rid)
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertIsNone(self.receipt(rid)["egress_monitor_pgid"], "the stream's number was recorded before it"
                          " had shown its canaries")
        holders = lock_holders(run_session.kept(rdir, "supervisor.lock"))
        self.assertEqual(len(holders), 1, "the supervisor is the one process holding its lock: %s" % holders)
        os.kill(holders[0], signal.SIGKILL)
        self.assert_none_left([stream], "a report stream whose number was not yet recorded outlived its supervisor")


NATIVE_AREAS = [{"name": "invoices", "guide": ".claude/verification/guides/invoices.md", "owns": ["src/**"],
                 "screens": [{"name": "list", "test": "AppHostedTests/VerificationScreens",
                              "frame": "invoice-list", "seed": "demo"}]}]


class NativeRunTests(RunFixture):
    """A project whose areas are all native runs with no url, serve or ready (claude-config#2951).

    The supervisor still owns the run: it holds the project's lock, runs the egress monitor around
    every drive call, and stops on `stop` or the deadline, running the project's stop command and
    removing the worktree. There is simply no serve process for it to start or stop.
    """

    doc_over = {"url": None, "seeds": {"demo": {"synthetic": True, "why": "made up for the fixture"}},
                "areas": NATIVE_AREAS}
    native = dict(serve=None, ready=None, native_shot="true")

    def test_start_drive_stop_with_nothing_served(self):
        sha = self.commit(**self.native)
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        self.assertIsNone(out["url"])
        rid = out["receipt_id"]
        rec = self.receipt(rid)
        self.assertIsNone(rec["url"])
        self.assertIsNone(rec["serve_pid"])
        self.assertIsNone(rec["serve_pgid"])
        self.assertTrue(rec["supervisor_pid"])
        self.assertTrue(rec["ready_at"])
        self.assertEqual(rec["build_stamp"], sha)
        self.assertIsNone(rec["stopped_at"])
        self.assertTrue(os.path.isdir(rec["worktree"]))
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts", rid, "serve.log")))

        # A VERIFICATION_URL inherited from the caller must not reach the helper as if it were served.
        self.extra_env = {"VERIFICATION_URL": "http://127.0.0.1:9"}
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "screenshot-native", "x")
        self.assertEqual(d.returncode, 0, d.stderr)
        with open(os.path.join(self.fake, "drive-url")) as f:
            self.assertEqual(f.read(), "")

        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "stop", rec)
        self.assertIsNone(rec["serve_exit"])
        self.assertTrue(rec["worktree_removed"])
        self.assertFalse(os.path.exists(rec["worktree"]))
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")), "project stop never ran")

    def test_a_second_start_is_still_refused_while_a_native_run_is_live(self):
        sha = self.commit(**self.native)
        self.assertEqual(self.start(sha).returncode, 0)
        again = self.start(sha)
        self.assertNotEqual(again.returncode, 0)
        self.assertIn("run-busy", again.stderr)

    def test_the_deadline_still_ends_a_native_run(self):
        self.start(self.commit(**self.native), deadline="0")
        rid = self.only_receipt_id()
        rdir = os.path.join(self.home, "receipts", rid)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "deadline", rec)
        self.assertTrue(rec["worktree_removed"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")))

    def test_a_native_run_ends_when_its_lifeline_is_cut(self):
        # With nothing served the supervisor sleeps out its deadline, and the stop must still wake it.
        r = self.start(self.commit(**self.native))
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        self.cut_lifeline()
        rdir = os.path.join(self.home, "receipts", rid)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "caller_gone", rec)
        self.assertTrue(rec["worktree_removed"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")))

    def test_a_mixed_project_without_serve_is_refused_before_anything_starts(self):
        areas = NATIVE_AREAS + [{"name": "clients", "guide": ".claude/verification/guides/invoices.md",
                                 "owns": ["web/**"], "screens": [{"name": "list", "path": "/clients", "seed": "demo"}]}]
        self.doc_over = dict(self.doc_over, areas=areas)
        r = self.start(self.commit(**self.native))
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("areas-web-needs-serve", r.stderr)
        self.assertIn("url, commands.serve, commands.ready", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a refused start made a receipt")


class StartSetupFailureTests(RunFixture):
    """Any failure while start sets a run up runs the same cleanup as a named refusal (#1570).

    start is called in process so a failure can be injected at each setup step; an injection after
    a step lets that step's real work happen first, so the worktree is really there to be left
    behind. Nothing here starts serve: each failure lands before the supervisor exists.
    """

    def start_in_process(self, sha, *patches):
        with contextlib.ExitStack() as stack:
            stack.enter_context(mock.patch.dict(os.environ, self.env()))
            for p in patches:
                stack.enter_context(p)
            return run_session.start(self.repo, sha, "invoices")

    def worktree_of(self, rid):
        return os.path.join(self.home, "receipts", rid, "worktree")

    def assert_lock_released(self):
        fd = os.open(run_session.repo_lock(self.home, self.repo), os.O_RDWR)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)  # BlockingIOError while still held
        finally:
            os.close(fd)

    def assert_abandoned(self, stopped_by, detail_has):
        rid = self.only_receipt_id()
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], stopped_by, rec)
        self.assertTrue(rec["stopped_at"], rec)
        self.assertIn(detail_has, rec["stop_detail"])
        wt = self.worktree_of(rid)
        self.assertFalse(os.path.exists(wt), "worktree left behind")
        self.assertTrue(rec["worktree_removed"], rec)
        self.assertNotIn(wt, git(self.repo, "worktree", "list", "--porcelain"))
        self.assert_lock_released()
        return rec

    def assert_refused(self, ctx, kind, message_has):
        problems = ctx.exception.problems
        self.assertEqual(problems[0][0], kind, problems)
        self.assertIn(message_has, problems[0][1])
        return problems

    def test_a_disk_full_writing_the_first_receipt(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "update_receipt",
                                                         side_effect=fail_initial_receipt))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "OSError")

    def test_an_error_after_the_worktree_was_added(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "git", side_effect=fail_after_worktree_add))
        self.assert_refused(ctx, "start-error", "Input/output error")
        self.assert_abandoned("start_error", "Input/output error")

    def test_a_disk_full_copying_areas_json(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "write_whole", side_effect=fail_areas_copy))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "No space left on device")

    def test_a_disk_full_copying_a_guide(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.shutil, "copyfileobj", side_effect=DISK_FULL))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "No space left on device")

    def test_the_supervisor_failing_to_launch(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.subprocess, "Popen",
                                                         side_effect=fail_supervisor_launch))
        self.assert_refused(ctx, "start-error", "Resource temporarily unavailable")
        self.assert_abandoned("start_error", "Resource temporarily unavailable")

    def test_an_interrupt_during_setup_is_cleaned_up_and_raised_again(self):
        sha = self.commit()
        with self.assertRaises(KeyboardInterrupt):
            self.start_in_process(sha, mock.patch.object(run_session.shutil, "copyfileobj",
                                                         side_effect=KeyboardInterrupt()))
        self.assert_abandoned("start_interrupted", "KeyboardInterrupt")

    def test_a_named_refusal_during_setup_keeps_its_own_name(self):
        sha = self.commit()
        refusal = v.VerificationError(("guide-unreadable", "the guide could not be read"))
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.v, "load_guide", side_effect=refusal))
        self.assert_refused(ctx, "guide-unreadable", "the guide could not be read")
        self.assert_abandoned("start_failed", "the guide could not be read")

    def test_a_cleanup_that_fails_is_reported_beside_the_original_error(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha,
                                  mock.patch.object(run_session.shutil, "copyfileobj", side_effect=DISK_FULL),
                                  mock.patch.object(run_session, "remove_worktree",
                                                    side_effect=OSError(errno.EACCES, "Permission denied")))
        problems = self.assert_refused(ctx, "disk-full", "No space left on device")
        cleanup = [m for k, m in problems if k == "start-cleanup-failed"]
        self.assertEqual(len(cleanup), 1, problems)
        self.assertIn("Permission denied", cleanup[0])
        rec = self.receipt(self.only_receipt_id())
        self.assertEqual(rec["stopped_by"], "start_error", rec)
        self.assertFalse(rec["worktree_removed"], rec)
        self.assertIn("Permission denied", rec["stop_detail"])
        self.assert_lock_released()
        shutil.rmtree(self.worktree_of(self.only_receipt_id()), ignore_errors=True)

    def test_a_worktree_that_will_not_go_is_reported(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha,
                                  mock.patch.object(run_session.shutil, "copyfileobj", side_effect=DISK_FULL),
                                  mock.patch.object(run_session, "remove_worktree", return_value=False))
        problems = self.assert_refused(ctx, "disk-full", "No space left on device")
        cleanup = [m for k, m in problems if k == "start-cleanup-failed"]
        self.assertEqual(len(cleanup), 1, problems)
        self.assertIn(self.worktree_of(self.only_receipt_id()), cleanup[0])
        self.assert_lock_released()

    def test_a_stop_that_cannot_be_recorded_is_reported(self):
        # The receipt folder itself could not be made, so there is nowhere to record the stop: the
        # refusal says so rather than implying the receipt holds one.
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.os, "makedirs", side_effect=fail_receipt_folder))
        problems = self.assert_refused(ctx, "disk-full", "No space left on device")
        cleanup = [m for k, m in problems if k == "start-cleanup-failed"]
        self.assertEqual(len(cleanup), 1, problems)
        self.assertIn("stop could not be recorded", cleanup[0])
        self.assert_lock_released()

    def test_the_cli_names_the_original_error(self):
        sha = self.commit()
        err = io.StringIO()
        with contextlib.redirect_stderr(err), \
                mock.patch.object(run_session.shutil, "copyfileobj", side_effect=DISK_FULL), \
                mock.patch.dict(os.environ, self.env()):
            code = run_session.main(["start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"])
        self.assertEqual(code, 8, err.getvalue())
        self.assertIn("disk-full", err.getvalue())
        self.assertIn("No space left on device", err.getvalue())
        self.assert_abandoned("start_error", "No space left on device")


TIED_CHILD = ("import signal, sys\n"
              "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n"
              "print('up', flush=True)\n"
              "sys.stdin.read()\n")
IN_PROCESS_LIMIT_S = 120  # how long a stop or a cut off run inside this process is waited for: a limit, never a wait
LEAVES_WITHIN_S = 20  # how long a supervisor that must leave is waited for to leave: a limit, never a wait


# Serve as a project's serve command often is: a leader that ends when it is asked to, and a process
# it started, in its group, that does not. Both read the one pipe the test writes, so both end with it.
LEADER_WITH_STRAGGLER = ("import subprocess, sys\n"
                         "s = subprocess.Popen([sys.executable, '-c', %r], stdin=sys.stdin, stdout=subprocess.PIPE)\n"
                         "s.stdout.readline()\n"
                         "print('up', flush=True)\n"
                         "sys.stdin.read()\n" % TIED_CHILD)
# What a command started during a cut off says of itself: which of the stop signals it was born with blocked.
SAYS_BLOCKED = ("import signal\n"
                "held = signal.pthread_sigmask(signal.SIG_BLOCK, [])\n"
                "print(sorted(s.name for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP) if s in held))\n")


class Uncollectable:
    """Stands in for serve's Popen where serve is killed and still does not go, the state the stop
    of process 77733 was left in (claude-config#3820). It holds what the stop reads of a Popen: the
    pid, and a returncode that stays None until something collects the process."""

    def __init__(self, real):
        self.pid = real.pid
        self.returncode = None


class FullDisk:
    """Stands in for the supervisor's log on a disk with no room left: every write to it fails."""

    def write(self, text):
        raise OSError(errno.ENOSPC, "No space left on device")

    def flush(self):
        pass


class MonitorThatSaysClean:
    """Stands in for the egress monitor: asked for its verdict, it would call the run clean."""

    proc = None

    def __init__(self):
        self.asked = 0

    def finish(self):
        self.asked += 1
        return {"verdict": "clean", "why": "nothing outside the allowed hosts was reached", "monitor": "a stand in"}


class MonitorHoldingAStream(run_session.egress.Monitor):
    """The real egress monitor, holding as its report stream a process the test started. Asked for
    its verdict, it would call the run clean."""

    def __init__(self, rdir, stream):
        super().__init__(rdir, os.path.basename(rdir), [], 1)
        self.proc, self.asked = stream, 0

    def finish(self):
        self.asked += 1
        return {"verdict": "clean", "why": "nothing outside the allowed hosts was reached", "monitor": "a stand in"}


class MonitorThatCannotStart(MonitorThatSaysClean):
    """Stands in for the egress monitor on a machine with no reporting sandbox, where it cannot start
    and the supervisor serves all the same, as a supervisor makes one."""

    def __init__(self, *args):
        super().__init__()

    def start(self):
        return "a stand in that measures nothing"

    def finish(self):
        return {"verdict": "unmeasured", "why": "a stand in that measures nothing", "monitor": "a stand in"}


class CutOffTests(RunFixture):
    """A stop that cannot finish is cut off, and the receipt says so (the #3807 review).

    These call the stop inside this process, on a receipt folder written here, so that the thing a
    stop waits on can be a stand in that never comes. The processes standing in for serve and the
    report stream each read a pipe only this process writes, so they end when it does; each is in a
    session of its own, as the real ones are, and ignores SIGTERM. Nothing waits a fixed time.
    """

    lifeline = False

    def setUp(self):
        super().setUp()
        quiet = contextlib.redirect_stderr(io.StringIO())  # a cut off says so on stderr, the supervisor's log
        self.said = quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)
        # These tests run a supervisor's stop inside this process, and a supervisor that leaves ends
        # its own process and its process group. Here leaving is a stand in that says it was asked
        # for, so a stop that leaves where no test expected it fails that test and ends nothing.
        self.really_leave_now, self.left_this_process = run_session.leave_now, []
        leaving = mock.patch.object(run_session, "leave_now", lambda: self.left_this_process.append(True))
        leaving.start()
        self.addCleanup(leaving.stop)
        # A supervisor whose monitor cannot start serves, under no profile, only on a machine with
        # no reporting sandbox, and that is the machine MonitorThatCannotStart stands in on.
        nowhere = mock.patch.object(run_session.egress, "no_sandbox_here", return_value="a stand in with no sandbox")
        nowhere.start()
        self.addCleanup(nowhere.stop)
        self.addCleanup(lambda: self.assertEqual(self.left_this_process, [], "a supervisor's stop run inside this"
                                                 " test left, which would have ended the test process"))

    def child(self, program=TIED_CHILD):
        p = subprocess.Popen([sys.executable, "-c", program], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             start_new_session=True)
        self.addCleanup(self.end_child, p)
        self.assertEqual(p.stdout.readline(), b"up\n", "the stand in process did not start")
        return p

    def end_child(self, p):
        if p.poll() is None:  # still this process's own child, so the pid is its and nobody else's
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
        p.stdin.close()
        p.stdout.close()

    def rdir_on_disk(self):
        return os.path.join(self.home, "receipts", "20260101T000000Z-0000000-abcdef")

    def a_run_on_disk(self, stop_command=None, serve_command=None, recoverable=False, **over):
        """A receipt folder and the run's own folder as a supervisor leaves them in the middle of a
        run. Returns the receipt folder's path.

        `recoverable` puts in the run's own folder the file a supervisor keeps there from before it
        starts its first child until it begins to end its children itself: the state of a run whose
        supervisor is up, or was killed outright."""
        rdir = self.rdir_on_disk()
        wt = os.path.join(rdir, "worktree")
        os.makedirs(wt)
        os.makedirs(run_session.egress.kept_folder(rdir))
        commands = {"stop": stop_command or 'echo ran >> "%s"' % os.path.join(self.fake, "stop-ran")}
        if serve_command:
            commands["serve"] = serve_command
        with open(run_session.kept(rdir, "areas.json"), "w") as f:
            json.dump({"commands": commands, "egress": {"allow": []},
                       "timeouts": {"stop_s": 1, "egress_s": 1, "max_run_s": 3600}}, f)
        rec = dict(schema=v.RECEIPT_SCHEMA, receipt_id=os.path.basename(rdir), repo=self.repo, worktree=wt,
                   stopped_at=None, stopped_by=None, stop_detail=None, serve_pid=None, serve_pgid=None,
                   egress_monitor_pgid=None, egress={"verdict": "unmeasured", "why": run_session.EGRESS_WHY})
        rec.update(over)
        run_session.update_receipt(rdir, first=True, **rec)
        if recoverable:
            with open(run_session.kept(rdir, RECOVER_BY_RECEIPT), "w") as f:
                f.write(RECOVER_BY_RECEIPT_SAYS)
        return rdir

    def recoverable(self, rdir):
        """Whether the file that lets a later `stop` recover the run by its recorded numbers is there, whole."""
        try:
            with open(run_session.kept(rdir, RECOVER_BY_RECEIPT)) as f:
                return f.read() == RECOVER_BY_RECEIPT_SAYS
        except FileNotFoundError:
            return False

    @contextlib.contextmanager
    def no_signal_reaches(self, *numbers):
        """os.killpg and os.kill as stand ins, for code that may signal a number nothing holds.

        Every group signal asked for is recorded and NONE is sent. A signal to one process is
        recorded and not sent when it is for one of `numbers`; for any other pid it goes through,
        because that is subprocess ending a command of its own that ran past its limit, a child it
        holds. Yields the list of what was asked for."""
        asked, kill = [], os.kill

        def one(pid, sig):
            if pid in numbers:
                asked.append(("process", pid, signal.Signals(sig).name))
            else:
                kill(pid, sig)

        with mock.patch.object(os, "killpg", lambda pgid, sig: asked.append(("group", pgid, signal.Signals(sig).name))), \
                mock.patch.object(os, "kill", one):
            yield asked

    def stop_from_another_process(self, rdir, **stand_ins):
        """`run_session.py stop <id>` as a later process runs it, inside this one so that what it
        signals can be recorded. Returns the receipt, and what stop raised or None."""
        raised = None
        with contextlib.ExitStack() as stack:
            stack.enter_context(mock.patch.dict(os.environ, self.env()))
            stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
            for name, stand_in in stand_ins.items():
                stack.enter_context(mock.patch.object(run_session, name, stand_in))
            # A later process: it knows nothing of what a stop inside this one did.
            stack.enter_context(mock.patch.dict(run_session.STOP_COMMAND, clear=True))
            stack.enter_context(mock.patch.dict(run_session.LEFT, clear=True))
            stack.enter_context(mock.patch.object(run_session, "FORBIDDEN", set()))
            try:
                run_session.stop(os.path.basename(rdir))
            except v.VerificationError as e:
                raised = e
        return self.on_disk(rdir), raised

    def on_disk(self, rdir):
        with open(os.path.join(rdir, "receipt.json")) as f:
            return json.load(f)

    def stops_ran(self):
        try:
            with open(os.path.join(self.fake, "stop-ran")) as f:
                return len(f.readlines())
        except FileNotFoundError:
            return 0

    def test_a_killed_serve_that_cannot_be_collected_ends_the_stop_as_cut_off(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        stuck = Uncollectable(serve)
        monitor = MonitorHoldingAStream(rdir, stream)
        returned, waits, really = [], [], run_session.exited

        def never_goes(child, limit_s):
            # The stop's own two waits for serve to go run out at once, without sleeping, as they
            # would in full for a serve that will not go. The cut off's wait after them is the real one.
            waits.append(limit_s)
            return really(child, limit_s) if len(waits) > 2 else False

        # KILLED_WAIT_S is how long a killed serve is waited for. The stand in's wait runs out at
        # once whatever the limit, so the value only has to be one the stop passes on.
        with mock.patch.object(run_session, "KILLED_WAIT_S", 7), \
                mock.patch.object(run_session, "exited", never_goes):
            stop = threading.Thread(target=lambda: returned.append(
                run_session.do_stop(rdir, "stop", proc=stuck, monitor=monitor)), daemon=True)
            stop.start()
            stop.join(IN_PROCESS_LIMIT_S)
            self.assertFalse(stop.is_alive(), "the stop was still waiting, with no limit, for a killed serve it"
                             " could not collect (it waited with limits %s)" % waits)
        self.assertEqual(waits[:2], [1, 7], "serve gets stop_s to end, then KILLED_WAIT_S once it is killed")
        self.assertEqual(len(returned), 1, "the stop raised instead of ending the run")
        rec = returned[0]
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertTrue(rec["stopped_at"])
        self.assertEqual(rec["stopped_by"], "stop", rec)
        self.assertIn("cut off", rec["stop_detail"])
        self.assertIn("could not be collected", rec["stop_detail"])
        # Never a measured verdict for a run that was cut off: the monitor is not even asked.
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIn("cut off", rec["egress"]["why"])
        self.assertEqual(monitor.asked, 0, "the monitor was asked for a verdict on a run that was cut off")
        # Serve and the report stream are ended as the groups of two children this process still
        # holds uncollected, and serve is collected last, so the receipt says truthfully how it ended.
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL, rec)
        self.assertEqual(wait_group_empty(serve.pid), [], "serve's group outlived the cut off")
        self.assertEqual(wait_group_empty(stream.pid), [], "the report stream's group outlived the cut off")
        self.assertEqual(rec["serve_survivors"], [])
        self.assertEqual((rec["stop_command_exit"], self.stops_ran()), (0, 1), "the project's stop command runs once")
        self.assertTrue(rec["worktree_removed"], rec)
        self.assertFalse(os.path.exists(rec["worktree"]))

    def test_a_cut_off_runs_the_projects_stop_command_when_the_stop_never_got_to_it(self):
        serve = self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished", proc=serve)
        self.assertEqual((rec["stop_command_exit"], self.stops_ran()), (0, 1))
        self.assertEqual(rec["stopped_by"], "caller_gone", rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL, rec)
        self.assertEqual(wait_group_empty(serve.pid), [])
        self.assertTrue(rec["worktree_removed"], rec)

    def test_an_areas_copy_that_cannot_be_read_is_said_once_when_a_cut_off_follows_the_stop(self):
        # The stop reads the run's copy of areas.json for the project's stop command, and so does
        # the cut off that follows it. One that cannot be read was said twice in the receipt.
        rdir = self.a_run_on_disk()
        self.addCleanup(run_session.STOP_COMMAND.pop, rdir, None)
        rec = self.on_disk(rdir)
        os.unlink(run_session.kept(rdir, "areas.json"))
        first_exit, detail, _ = run_session.project_stop(rdir, rec, None)
        again_exit, detail, _ = run_session.project_stop(rdir, rec, detail)  # as the cut off calls it
        self.assertEqual(detail.count("areas.json copy unreadable"), 1, detail)
        self.assertEqual((first_exit, again_exit, self.stops_ran()), ("not-run", "not-run", 0))

    def test_a_stop_that_finishes_after_the_run_was_cut_off_does_not_rewrite_the_receipt(self):
        cut = {"verdict": "unmeasured", "why": "the run was cut off"}
        rdir = self.a_run_on_disk(stopped_at="2026-01-01T00:00:00Z", stopped_by="caller_gone",
                                  stop_detail="the stop did not finish and the run was cut off", egress=cut)
        rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSaysClean())
        for got in (rec, self.on_disk(rdir)):
            self.assertEqual(got["egress"], cut, "a run that was cut off was given a verdict afterwards")
            self.assertEqual((got["stopped_by"], got["stopped_at"]), ("caller_gone", "2026-01-01T00:00:00Z"))

    def test_a_cut_off_after_the_run_ended_changes_nothing_and_signals_nothing(self):
        serve = self.child()
        clean = {"verdict": "clean", "why": "nothing outside the allowed hosts was reached"}
        rdir = self.a_run_on_disk(stopped_at="2026-01-01T00:00:00Z", stopped_by="stop", egress=clean,
                                  serve_pid=serve.pid, serve_pgid=serve.pid)
        before = self.on_disk(rdir)
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone", proc=serve)
        self.assertEqual(rec, before)
        self.assertEqual(self.on_disk(rdir), before)
        self.assertIsNone(serve.poll(), "a run that had already ended was signalled again")
        self.assertEqual(self.stops_ran(), 0)

    def test_cutting_off_leaves_within_its_limit_even_when_the_receipt_cannot_be_written(self):
        rdir = self.a_run_on_disk()
        lock = open(run_session.kept(rdir, run_session.RECEIPT_LOCK), "a")
        self.addCleanup(lock.close)
        fcntl.flock(lock, fcntl.LOCK_EX)  # the record's own lock, held: the cut off cannot write its ending
        left = threading.Event()
        cut = threading.Thread(target=run_session.cut_off_and_leave, daemon=True,
                               args=(rdir, "caller_gone", "its caller was gone"),
                               kwargs={"limit_s": 0.05, "leave": left.set})
        cut.start()
        self.assertTrue(left.wait(IN_PROCESS_LIMIT_S), "the cut off never left though its limit had passed")
        self.assertIsNone(self.on_disk(rdir)["stopped_at"])
        lock.close()
        cut.join(IN_PROCESS_LIMIT_S)
        self.assertFalse(cut.is_alive())

    def test_a_stop_reason_that_cannot_be_written_still_stops_the_run(self):
        # A full disk when the lifeline ends: the watcher used to die there, and the run lived on to
        # its deadline (the #3807 review). The stop must still be asked for, and still read as
        # caller_gone though no reason file says so.
        rdir = self.a_run_on_disk()
        r, w = os.pipe()
        os.close(w)
        self.addCleanup(os.close, r)
        gone, finished, woken = threading.Event(), threading.Event(), []
        finished.set()  # the stop that follows finishes at once: this test is about the asking
        with mock.patch.object(run_session, "record_stop_reason", side_effect=DISK_FULL):
            run_session.watch_lifeline(rdir, r, gone, finished, 60, lambda: (None, None),
                                       wake=lambda: woken.append(True))
        self.assertEqual(woken, [True], "the supervisor was never told to stop")
        self.assertTrue(gone.is_set())
        self.assertIn("No space left on device", self.said.getvalue())
        self.assertEqual(run_session.requested_reason(rdir, "caller_gone" if gone.is_set() else "stop"), "caller_gone")

    def test_a_reason_that_cannot_be_written_leaves_no_empty_reason_behind(self):
        # An empty reason file would stand as an earlier request for ever, and read as `stop`.
        rdir = self.a_run_on_disk()
        with mock.patch.object(run_session.os, "write", side_effect=DISK_FULL):
            with self.assertRaises(OSError):
                run_session.record_stop_reason(rdir, "caller_gone")
        self.assertFalse(os.path.exists(run_session.kept(rdir, "stop-reason")), "an empty reason file was left behind")
        self.assertEqual(run_session.requested_reason(rdir, "caller_gone"), "caller_gone")
        self.assertTrue(run_session.record_stop_reason(rdir, "caller_gone"), "a later reason could not be recorded")

    def test_a_caller_that_is_gone_waits_as_long_as_a_stop_still_getting_somewhere_can_take(self):
        # Every wait a stop makes, each at its limit: a stop that slow is slow, not hung, and a
        # supervisor whose caller is gone must not cut it off (the lessons review of #3807).
        timeouts = {"stop_s": 10, "egress_s": 30}
        longest = (10  # the project's stop command
                   + 10 + run_session.KILLED_WAIT_S  # serve, asked to end and then killed
                   + 10 + 10  # serve's group, asked and then killed
                   + run_session.COLLECT_S  # serve, collected last
                   + run_session.egress.finish_budget_s(30))  # the monitor settling
        self.assertGreaterEqual(run_session.stop_longest_s(timeouts), longest)
        self.assertGreater(run_session.stop_longest_s(timeouts), run_session.stop_wait_s(timeouts))

    def test_a_supervisor_whose_stop_finishes_in_time_is_not_cut_off(self):
        rdir = self.a_run_on_disk()
        r, w = os.pipe()
        os.close(w)
        self.addCleanup(os.close, r)
        gone, finished, woken, left = threading.Event(), threading.Event(), [], []
        finished.set()
        run_session.watch_lifeline(rdir, r, gone, finished, 0, lambda: (None, None),
                                   wake=lambda: woken.append(True), leave=lambda: left.append(True))
        self.assertEqual((woken, left), ([True], []))
        self.assertIsNone(self.on_disk(rdir)["stopped_at"], "a run whose stop had finished was cut off")
        with open(run_session.kept(rdir, "stop-reason")) as f:
            self.assertEqual(f.read(), "caller_gone")

    # -- a number is signalled only while a child this process holds pins it (the second #3807 review) --
    #
    # A process group's number is its leader's pid. It stays that group's for as long as the leader
    # is this process's child and has not been collected. Once the leader is collected and the group
    # is empty the system may give the number to any new process, so a signal sent to it then can
    # land on a stranger. No test below really sends such a signal: where the code under test would
    # have, os.killpg is a stand in that records the call.

    def recorded_signals(self):
        """os.killpg as a stand in that sends nothing and records what it was asked to send."""
        asked = []
        patch = mock.patch.object(os, "killpg", lambda pgid, sig: asked.append((pgid, signal.Signals(sig).name)))
        patch.start()
        self.addCleanup(patch.stop)
        return asked

    def test_a_cut_off_signals_no_number_whose_child_was_already_collected(self):
        # The state a hung stop leaves: serve collected by the stop, the report stream collected by a
        # monitor that could not start, both numbers in the receipt, and minutes gone by.
        serve, stream = self.child(), self.child()
        for p in (serve, stream):
            os.killpg(p.pid, signal.SIGKILL)  # still this process's own uncollected child
            p.wait()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        asked = self.recorded_signals()
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished",
                                  proc=serve, monitor=MonitorHoldingAStream(rdir, stream))
        self.assertEqual(asked, [], "the cut off signalled a number nothing held any longer: by then it can be"
                         " the process group of something that has nothing to do with this run")
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL, rec)
        # What it did not signal, and why, is in the receipt: nothing is left without a word.
        self.assertIn("not signalled", rec["stop_detail"])
        self.assertIsNone(rec["serve_survivors"], "the members of a number nothing held were read as serve's")

    def test_a_cut_off_signals_no_number_it_only_read_from_the_receipt(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        asked = self.recorded_signals()
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished")
        self.assertEqual(asked, [], "the cut off signalled numbers it was handed no child for")
        self.assertIn("not signalled", rec["stop_detail"])
        self.assertIn(str(serve.pid), rec["stop_detail"])
        self.assertIn(str(stream.pid), rec["stop_detail"])

    def test_a_cut_off_ends_the_stream_a_monitor_still_holds(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        monitor = MonitorHoldingAStream(rdir, stream)
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished",
                                  proc=serve, monitor=monitor)
        self.assertEqual(wait_group_empty(serve.pid), [], "serve's group outlived the cut off")
        self.assertEqual(wait_group_empty(stream.pid), [], "the report stream's group outlived the cut off")
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL, rec)
        self.assertEqual(rec["serve_survivors"], [])
        self.assertNotIn("not signalled", rec["stop_detail"])
        self.assertEqual((rec["egress"]["verdict"], monitor.asked), ("unmeasured", 0))

    def test_a_cut_off_does_not_list_a_process_that_is_still_dying_as_a_survivor(self):
        # Every member of serve's group gets the same SIGKILL, and one can take a moment longer to go
        # than the leader. Read once, right then, it was written down as having outlived the cut off.
        serve = self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        really, reads = run_session.live_members, []

        def still_dying_at_first(pgid):
            reads.append(pgid)
            return [4194303] if len(reads) == 1 else really(pgid)  # a pid no process can have

        with mock.patch.object(run_session, "live_members", still_dying_at_first):
            rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone", proc=serve)
        self.assertEqual(rec["serve_survivors"], [], "a process still dying was recorded as a survivor")
        self.assertEqual(set(reads), {serve.pid})

    def test_a_stop_signals_serves_group_only_while_serve_is_still_uncollected(self):
        # Serve's leader ends when asked and a process in its group does not. The stop must end that
        # one too, and every signal it sends must go while the leader is still uncollected.
        serve = self.child(LEADER_WITH_STRAGGLER)
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        really, sent = os.killpg, []

        def killpg(pgid, sig):
            held = serve.returncode is None
            sent.append((pgid, signal.Signals(sig).name, "serve uncollected" if held else "serve COLLECTED"))
            if held:  # a number nothing holds is never really signalled from a test: the call is only recorded
                really(pgid, sig)

        try:
            with mock.patch.object(os, "killpg", killpg):
                rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=MonitorThatSaysClean())
            self.assertEqual([s for s in sent if s[2] != "serve uncollected"], [],
                             "serve's group was signalled by a number serve no longer held")
            self.assertEqual({s[0] for s in sent}, {serve.pid})
            self.assertIn("SIGKILL", [s[1] for s in sent], "the process that ignores SIGTERM was never killed")
            self.assertEqual(rec["serve_survivors"], [])
            self.assertEqual(rec["serve_exit"], -signal.SIGTERM, rec)
            self.assertEqual(serve.returncode, -signal.SIGTERM, "serve was not collected once its group was dealt with")
            self.assertEqual(rec["egress"]["verdict"], "clean", "a stop that finished still asks the monitor")
            self.assertEqual(rec["stop_detail"], None)
        finally:
            serve.stdin.close()  # ends whatever of the group is left, so nothing outlives this test
            self.assertEqual(wait_group_empty(serve.pid), [], "a process of serve's group outlived the stop")

    def test_seeing_that_a_child_has_gone_does_not_collect_it(self):
        ways = [run_session.exited]
        ways += [lambda c, s, way=way: way(c.pid, s) for way in run_session.EXIT_WATCHES if way is not None]
        self.assertGreater(len(ways), 1, "no way of seeing a child go without collecting it was found on this machine")
        for way in ways:
            p = self.child()
            self.assertFalse(way(p, 0.05), "a child that is running was seen as gone")
            self.assertIsNone(p.returncode)
            os.killpg(p.pid, signal.SIGKILL)  # still this process's own uncollected child
            self.assertTrue(way(p, IN_PROCESS_LIMIT_S), "a killed child was never seen to go")
            self.assertIsNone(p.returncode, "seeing it go collected it, and its number is then nobody's")
            self.assertTrue(way(p, 0), "a child that had gone and was not collected was seen as running")
            self.assertEqual(run_session.collect(p, IN_PROCESS_LIMIT_S), -signal.SIGKILL)
            self.assertEqual(p.returncode, -signal.SIGKILL)
            # The child is collected, so its number is nobody's: were the guard under test ever
            # lost, a real signal here would land on whatever has the number now. A stand in.
            with self.no_signal_reaches(p.pid) as asked:
                self.assertIsNone(run_session.signal_own(p, signal.SIGKILL))
            self.assertEqual(asked, [], "a collected child's number was signalled")

    def test_a_child_that_no_way_can_watch_reads_as_cannot_tell_never_as_gone(self):
        # Each way of seeing a child go can fail, the last one, ps, included. A failure must read
        # as "cannot tell": True would say the child had gone, and an error raised out of a stop
        # would end the supervisor in the middle of it with no ending recorded.
        def fails(pid, limit_s):
            raise OSError(errno.EIO, "a stand in that cannot watch anything")

        p = self.child()
        with mock.patch.object(run_session, "EXIT_WATCHES", (fails, None, fails)):
            self.assertIsNone(run_session.exited(p, 0.05), "a child nothing could watch was read as gone, or as running")
        self.assertIn("could not watch", self.said.getvalue())
        self.assertIsNone(p.returncode)
        self.assertIsNone(p.poll(), "the child is still running: nothing here had told it to go")

    def test_a_stop_that_cannot_watch_serve_cuts_the_run_off_and_does_not_raise(self):
        def fails(pid, limit_s):
            raise OSError(errno.EIO, "a stand in that cannot watch anything")

        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        monitor = MonitorHoldingAStream(rdir, stream)
        with mock.patch.object(run_session, "EXIT_WATCHES", (fails, None, fails)):
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor)
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual(rec["stopped_by"], "stop", rec)
        self.assertIn("cut off", rec["stop_detail"])
        self.assertIn("whether it had gone could not be read", rec["stop_detail"])
        self.assertNotIn("could not be collected", rec["stop_detail"], "no wait of that length was made")
        self.assertEqual((rec["egress"]["verdict"], monitor.asked), ("unmeasured", 0))
        # Killed while this process still held it uncollected, and collected by the wait that needs no watch.
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL, rec)
        self.assertEqual(wait_group_empty(serve.pid), [], "serve's group outlived the cut off")
        self.assertEqual(wait_group_empty(stream.pid), [], "the report stream's group outlived the cut off")

    def test_a_supervisor_that_cannot_watch_serve_stops_the_run_and_says_why(self):
        # The supervisor's own wait for serve to go, the whole of an ordinary run. Read as "gone" it
        # would record that serve exited by itself; read as "not gone" it would record a deadline
        # that never came. It is neither: the run is stopped as a supervisor error that says so.
        def fails(pid, limit_s):
            raise OSError(errno.EIO, "a stand in that cannot watch anything")

        self.hold()  # serve waits for this lock, which is this process's alone, so it ends when this process does
        waits = ("import fcntl\nwith open(%r) as lock:\n    fcntl.flock(lock, fcntl.LOCK_SH)\n"
                 % os.path.join(self.fake, "hold.lock"))
        rdir = self.a_run_on_disk(serve_command='exec "%s" -c "%s"' % (sys.executable, waits))
        r, w = os.pipe()
        self.addCleanup(os.close, r)
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.getsignal(s))
        with mock.patch.object(run_session, "EXIT_WATCHES", (fails, None, fails)), \
                mock.patch.object(run_session.egress, "Monitor", MonitorThatCannotStart):
            code = run_session.supervise(rdir, -1, w)
        self.assertEqual(code, 0)
        rec = self.on_disk(rdir)
        self.assertEqual(rec["stopped_by"], "supervisor_error", rec)
        self.assertIn("could not be watched", rec["stop_detail"])
        self.assertIn("cut off", rec["stop_detail"])
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertTrue(rec["serve_pgid"])
        self.assertEqual(wait_group_empty(rec["serve_pgid"]), [], "serve outlived a supervisor that could not watch it")
        # Asked to end and then killed with no wait between, so either signal can be the one that ended it.
        self.assertIn(rec["serve_exit"], (-signal.SIGTERM, -signal.SIGKILL), rec)

    def test_nothing_is_signalled_while_something_else_is_collecting_the_child(self):
        # The egress monitor collects its own stream, through the stream's Popen, on the main thread.
        # A Popen collects under a lock of its own, and a signal takes that lock too, so the stream
        # cannot be collected between the check that it is still held and the signal. This test
        # fails on a Python whose Popen no longer has that lock: the signal would then be unguarded.
        p = self.child()
        lock = getattr(p, "_waitpid_lock", None)
        self.assertIsNotNone(lock, "a Popen no longer has the lock it collects under")
        asked = self.recorded_signals()
        with mock.patch.object(run_session, "COLLECTING_WAIT_S", 0.01):
            with lock:  # as a wait with no limit holds it, which may collect the child at any moment
                self.assertIsNone(run_session.signal_own(p, signal.SIGKILL))
        self.assertEqual(asked, [], "a child that was being collected at that moment was signalled")
        self.assertIs(run_session.signal_own(p, signal.SIGKILL), True)
        self.assertEqual(asked, [(p.pid, "SIGKILL")])

    def test_an_ignored_sigchld_is_set_back_to_its_default_when_the_harness_starts(self):
        # A process that has set SIGCHLD to ignored has every child collected by the system the
        # moment it exits: nothing would hold a number. This process sets it itself here, which is
        # the case this Mac acts on. A setting only inherited from a caller is acted on by Linux and
        # not by this Mac (measured for the third #3807 review), so this test says nothing of that.
        self.addCleanup(signal.signal, signal.SIGCHLD, signal.getsignal(signal.SIGCHLD))
        signal.signal(signal.SIGCHLD, signal.SIG_IGN)
        with mock.patch.dict(os.environ, self.env()):
            run_session.main(["status", "20260101T000000Z-0000000-nosuch"])
        self.assertEqual(signal.getsignal(signal.SIGCHLD), signal.SIG_DFL)
        # And what the setting is for: a child that exits now stays this process's until it is collected.
        p = self.child()
        os.killpg(p.pid, signal.SIGKILL)  # still this process's own uncollected child
        self.assertTrue(run_session.exited(p, IN_PROCESS_LIMIT_S))
        self.assertEqual(run_session.collect(p, IN_PROCESS_LIMIT_S), -signal.SIGKILL,
                         "the system collected the child behind this process")

    # -- a `stop` that finds the supervisor gone signals the receipt's numbers only when the supervisor
    #    never began to end them itself (the third #3807 review) --
    #
    # A supervisor that ended its own groups, or left by a cut off that ended them, leaves two numbers in the
    # receipt that are by then nobody's. No test below sends a signal to one: os.killpg and os.kill
    # are stand ins that record what was asked for.

    def a_cut_off_that_leaves_no_ending(self, serve, stream):
        """A supervisor whose cut off cannot write the receipt, a full disk, and so leaves with no
        ending. Returns the receipt folder, with the two children collected as the system collects
        them once their supervisor is gone: from here on their numbers are nobody's."""
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        left = []
        with mock.patch.object(run_session, "update_receipt", side_effect=DISK_FULL):
            run_session.cut_off_and_leave(rdir, "caller_gone", "its caller was gone", proc=serve,
                                          monitor=MonitorHoldingAStream(rdir, stream),
                                          limit_s=IN_PROCESS_LIMIT_S, leave=lambda: left.append(True))
        self.assertEqual(left, [True])
        self.assertIsNone(self.on_disk(rdir)["stopped_at"], "the cut off recorded an ending on a full disk")
        for p in (serve, stream):  # killed by the cut off while this process held them
            self.assertEqual(p.wait(IN_PROCESS_LIMIT_S), -signal.SIGKILL)
        return rdir

    def assert_recovered_without_a_signal(self, rec, asked, serve, stream):
        self.assertEqual(asked, [], "a later stop signalled a number from the receipt of a run whose supervisor"
                         " had ended those groups itself or left: by then it can be another program's")
        self.assertEqual((rec["stopped_by"], rec["egress"]["verdict"]), ("recovered", "unmeasured"), rec)
        self.assertTrue(rec["stopped_at"])
        self.assertIn("not signalled", rec["stop_detail"])
        self.assertIn(str(serve.pid), rec["stop_detail"])
        self.assertIn(str(stream.pid), rec["stop_detail"])
        self.assertIsNone(rec["serve_survivors"], "the members of a number nothing held were read as serve's")
        self.assertIsNone(rec["serve_exit"])
        self.assertTrue(rec["worktree_removed"], rec)

    def assert_says_serve_unconfirmed(self, raised, serve_pgid):
        """`stop` did not return 0: it refused by name, because serve's group was neither signalled
        nor read, so the app may still be running (the fourth #3807 review)."""
        self.assertIsNotNone(raised, "stop returned 0 for a run whose serve group it neither signalled nor read")
        self.assertEqual((raised.problems[0][0], raised.code), ("serve-unconfirmed", 8), raised)
        self.assertIn(str(serve_pgid), str(raised))
        self.assertIn("may still be running", str(raised))

    def test_a_stop_after_a_cut_off_that_left_no_ending_signals_no_number_from_the_receipt(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_cut_off_that_leaves_no_ending(serve, stream)
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        self.assert_says_serve_unconfirmed(raised, serve.pid)
        self.assertFalse(self.recoverable(rdir), "the supervisor ended its groups and left them to be recovered by number")

    def test_a_stop_after_a_cut_off_that_left_no_ending_kills_no_stranger_that_took_the_number(self):
        # As above, and by now each number is some other program's: ps shows a process under it.
        # That is what used to earn the number a SIGKILL after the SIGTERM.
        serve, stream = self.child(), self.child()
        rdir = self.a_cut_off_that_leaves_no_ending(serve, stream)
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(
                rdir, live_members=lambda pgid: [4194303] if pgid else [])  # a pid no process can have
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        # Refused as unconfirmed, and never as serve-survived: the stranger is not serve outliving the stop.
        self.assert_says_serve_unconfirmed(raised, serve.pid)

    def test_a_stop_after_a_supervisor_killed_outright_signals_the_receipts_groups_as_before(self):
        # The control. A supervisor killed outright never began to end its groups, so the file beside
        # the receipt is still there and `stop` does what it always did: SIGTERM to each recorded
        # group, and SIGKILL to one that has not gone. The signals are recorded here, not sent.
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        answers = {serve.pid: [[serve.pid], [], []], stream.pid: [[]]}  # serve's group outlives the SIGTERM

        def members(pgid):
            left = answers[pgid]
            return left.pop(0) if len(left) > 1 else left[0]

        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, wait_gone=lambda pgid, limit_s: not members(pgid),
                                                         live_members=members)
        self.assertEqual(asked, [("group", serve.pid, "SIGTERM"), ("group", serve.pid, "SIGKILL"),
                                 ("group", stream.pid, "SIGTERM")])
        self.assertIsNone(raised)
        self.assertEqual((rec["stopped_by"], rec["egress"]["verdict"]), ("recovered", "unmeasured"), rec)
        self.assertEqual(rec["stop_detail"], "the supervisor was gone without stopping serve")
        self.assertEqual(rec["serve_survivors"], [])

    def recover_stream(self, started):
        """A run whose supervisor was killed outright, recovered by a later `stop`, its stream's start
        recorded as `started`. Returns what was asked to be signalled and the receipt."""
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid, egress_monitor_started=started(stream))
        answers = {serve.pid: [[]], stream.pid: [[]]}
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, wait_gone=lambda pgid, limit_s: True,
                                                         live_members=lambda pgid: answers[pgid][0])
        self.assertIsNone(raised)
        return [a for a in asked if a[1] == stream.pid], stream.pid, rec

    @unittest.skipIf(sys.platform != "darwin", "UNMEASURED, not passed: a start time is read only on macOS")
    def test_a_recovering_stop_signals_no_report_stream_whose_number_another_process_has_now(self):
        # A receipt with egress_monitor_started is from a run whose stream ends with its supervisor
        # (egress.STREAM_WATCHER), so by
        # the time a later `stop` recovers the run its number is free, and on this Mac a free number
        # is handed out again within minutes. The process under it here started at another time.
        sent, _, rec = self.recover_stream(lambda stream: "1.000001")
        self.assertEqual(sent, [], "a recovering stop signalled a number the report stream no longer has")
        self.assertEqual((rec["stopped_by"], rec["egress"]["verdict"]), ("recovered", "unmeasured"), rec)

    @unittest.skipIf(sys.platform != "darwin", "UNMEASURED, not passed: a start time is read only on macOS")
    def test_a_recovering_stop_still_ends_a_report_stream_that_started_when_its_receipt_says(self):
        # The control: the stream outlived its supervisor after all, so its number is still its own.
        sent, pid, rec = self.recover_stream(lambda stream: run_session.process_started(stream.pid))
        self.assertEqual(sent, [("group", pid, "SIGTERM")])
        self.assertEqual(rec["stopped_by"], "recovered", rec)

    @unittest.skipIf(sys.platform != "darwin", "UNMEASURED, not passed: a start time is read only on macOS")
    def test_a_process_start_time_agrees_with_ps_and_is_none_for_a_pid_no_process_has(self):
        p = self.child()
        started = run_session.process_started(p.pid)
        said = subprocess.run(["ps", "-o", "lstart=", "-p", str(p.pid)], capture_output=True, text=True,
                              env=dict(os.environ, LC_ALL="C")).stdout.strip()
        # Compared as ps shows it, in local time, so the hour that repeats when daylight saving ends
        # cannot make one instant read as two.
        local = time.localtime(int(float(started)))
        self.assertEqual([time.strftime("%a", local), time.strftime("%b", local), str(local.tm_mday),
                          time.strftime("%H:%M:%S", local), str(local.tm_year)], said.split(),
                         "the start time read from the kernel is not the one ps shows")
        self.assertEqual(run_session.process_started(p.pid), started, "one process read twice gave two start times")
        self.assertIsNone(run_session.process_started(4194303))  # a pid no process can have

    def test_a_stop_signals_nothing_for_a_run_with_no_such_file_beside_its_receipt(self):
        # A run started by a version of the harness older than the file, whose supervisor was then
        # killed outright: serve is still running, and this `stop` cannot tell that from a supervisor
        # that ended its groups and left. It signals nothing and says so. The cost is named in the
        # receipt: what is left of the run under those numbers may still be running.
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        self.assertIn("may still be running", rec["stop_detail"])
        self.assert_says_serve_unconfirmed(raised, serve.pid)
        self.assertIsNone(serve.poll(), "serve was ended though nothing was asked for")

    def test_a_file_that_is_there_but_not_whole_lets_nothing_be_recovered_by_number(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        os.truncate(run_session.kept(rdir, RECOVER_BY_RECEIPT), 0)  # as a supervisor leaves it when it cannot remove it
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        self.assert_says_serve_unconfirmed(raised, serve.pid)

    def test_stop_does_not_return_0_for_a_run_cut_off_without_signalling_serves_group(self):
        # A receipt as a cut off leaves it when the supervisor no longer held serve: an ending, a
        # serve group, and nothing read of it. `stop` on that run prints the receipt and refuses by
        # name. No process has the number written here, and nothing is signalled: the run has ended.
        nobody = 4194303
        rdir = self.a_run_on_disk(stopped_at="2026-01-01T00:00:00Z", stopped_by="caller_gone", serve_pid=nobody,
                                  serve_pgid=nobody, serve_survivors=None,
                                  stop_detail="the stop did not finish and the run was cut off; not signalled:"
                                              " serve's process group (%s)" % nobody)
        with self.no_signal_reaches(nobody) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(asked, [])
        self.assert_says_serve_unconfirmed(raised, nobody)
        self.assertEqual(rec["stopped_by"], "caller_gone", "a run that had ended was recorded again")

    def test_stop_returns_0_for_a_native_run_recovered_without_signalling_its_report_stream(self):
        # Nothing was served, so there is no app that may still hold a port: what is left is the
        # harness's own report stream, which stop_detail names. That alone does not refuse the stop.
        stream = self.child()
        rdir = self.a_run_on_disk(egress_monitor_pgid=stream.pid)
        with self.no_signal_reaches(stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(asked, [])
        self.assertIsNone(raised)
        self.assertEqual((rec["stopped_by"], rec["serve_survivors"]), ("recovered", []), rec)
        self.assertIn("not signalled: the report stream's process group (%s)" % stream.pid, rec["stop_detail"])

    def test_an_ordinary_stop_gives_up_recovery_by_number_before_its_first_signal(self):
        # The supervisor's first act when it begins to end its children. From its first signal on,
        # a number in the receipt can come free at any moment, so the file must already be gone.
        # This serve ends on the SIGTERM it is sent, so no wait in the stop runs to its limit.
        serve = self.child("import sys\nprint('up', flush=True)\nsys.stdin.read()\n")
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        really, sent = os.killpg, []

        def killpg(pgid, sig):
            sent.append((pgid, signal.Signals(sig).name, "recoverable" if self.recoverable(rdir) else "given up"))
            if serve.returncode is None:  # still this process's own uncollected child
                really(pgid, sig)

        with mock.patch.object(os, "killpg", killpg):
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=MonitorThatSaysClean())
        self.assertTrue(sent, "the stop signalled nothing")
        self.assertEqual([s for s in sent if s[2] != "given up"], [],
                         "serve's group was signalled while a later stop could still recover it by number")
        self.assertEqual(rec["stopped_by"], "stop", rec)
        self.assertEqual(wait_group_empty(serve.pid), [])

    def test_a_native_runs_stop_gives_up_recovery_by_number_before_its_monitor_ends_the_stream(self):
        # Nothing is served, so no signal of the stop's own is sent: the monitor ends the stream.
        rdir = self.a_run_on_disk(recoverable=True)
        seen = []

        class Monitor(MonitorThatSaysClean):
            def finish(inner):
                seen.append(self.recoverable(rdir))
                return super().finish()

        run_session.do_stop(rdir, "stop", monitor=Monitor())
        self.assertEqual(seen, [False], "the monitor ended its stream while a later stop could still recover it by number")

    def test_a_cut_off_that_fails_before_its_own_kill_still_ends_serve_before_it_leaves(self):
        # The cut off fails at its very first step, reading the receipt, before the kill of its own.
        # Leaving is then the only thing left, and the kill made on the way out the only one there is.
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        unreadable = OSError(errno.EIO, "a stand in for a receipt that cannot be read")
        left = []
        with mock.patch.object(run_session, "read_receipt", side_effect=unreadable):
            run_session.cut_off_and_leave(rdir, "caller_gone", "its caller was gone", proc=serve,
                                          monitor=MonitorHoldingAStream(rdir, stream), limit_s=IN_PROCESS_LIMIT_S,
                                          leave=lambda: left.append(self.recoverable(rdir)))
        self.assertEqual(len(left), 1)
        self.assertEqual(wait_group_empty(serve.pid, 5), [], "the supervisor left and serve was never ended")
        self.assertEqual(wait_group_empty(stream.pid, 5), [], "the supervisor left and the stream was never ended")
        self.assertIsNone(self.on_disk(rdir)["stopped_at"])
        self.assertEqual(left, [False], "the supervisor left with its groups still to be recovered by number")

    def test_recovery_by_number_is_given_up_even_when_the_file_cannot_be_removed(self):
        rdir = self.a_run_on_disk(recoverable=True)
        with mock.patch.object(os, "unlink", side_effect=PermissionError(errno.EPERM, "a stand in that removes nothing")):
            self.assertTrue(run_session.forbid_recovery(rdir))
        self.assertFalse(run_session.recovery_allowed(rdir), "a file emptied because it could not be removed still counted")
        self.assertFalse(self.recoverable(rdir))

    def test_a_file_that_can_be_neither_removed_nor_emptied_is_said_and_not_taken_for_removed(self):
        rdir = self.a_run_on_disk(recoverable=True)
        with self.removal_refused():
            self.assertFalse(run_session.forbid_recovery(rdir))
        self.assertIn("could not be confirmed", self.said.getvalue())
        self.assertIn("a stand in that changes nothing", self.said.getvalue())
        self.assertTrue(run_session.recovery_allowed(rdir))

    # -- a file the supervisor cannot be seen to have removed (the fourth #3807 review) --
    #
    # Removing the file is a call to the disk, and a disk can hang as well as refuse. The supervisor
    # waits a few seconds for it. A removal it cannot CONFIRM in that time leaves it one thing to
    # do: leave, having signalled and collected nothing, so that what the file says is still true of
    # the run, and a later `stop` ends the groups by number as for a supervisor killed outright. No
    # test below sends a signal to a group: os.killpg and os.kill are stand ins that record what
    # was asked for, and every `leave` is a stand in too.

    def short_disk_wait(self):
        """The wait for a file operation on a supervisor's way out, shortened: these tests are about
        what follows once it has run out. One test below holds that the real wait is there and short."""
        return mock.patch.object(run_session, "DISK_WAIT_S", 0.05, create=True)

    def never_returns(self):
        """A stand in for a call into a disk that hangs: it does not return while the test lasts. When
        the test is over it ends the thread it held, with nothing said."""
        over = threading.Event()
        self.addCleanup(over.set)

        def hangs(*args, **kwargs):
            over.wait()
            raise SystemExit

        return hangs

    @contextlib.contextmanager
    def removal(self, stand_in):
        """os.unlink and os.truncate with `stand_in` in their place for the supervisor's file alone.
        Any other path goes through to the real call."""
        def only_the_file(real):
            def call(path, *args, **kwargs):
                if str(path).endswith(RECOVER_BY_RECEIPT):
                    return stand_in(path, *args, **kwargs)
                return real(path, *args, **kwargs)
            return call

        with mock.patch.object(os, "unlink", only_the_file(os.unlink)), \
                mock.patch.object(os, "truncate", only_the_file(os.truncate)):
            yield

    def removal_never_returns(self):
        return self.removal(self.never_returns())

    def removal_refused(self):
        def refused(*args, **kwargs):
            raise PermissionError(errno.EPERM, "a stand in that changes nothing")

        return self.removal(refused)

    def stuck_in_its_stop(self):
        """Hold the lock an ending is decided under, as a main thread stuck in its stop for good
        does. Returns what lets go of it, which the end of the test does too."""
        run_session.ENDING.acquire()
        let_go = []

        def release():
            if not let_go:
                let_go.append(True)
                run_session.ENDING.release()

        self.addCleanup(release)
        return release

    def on_a_thread(self, work, *args, **kwargs):
        thread = threading.Thread(target=work, args=args, kwargs=kwargs, daemon=True)
        thread.start()
        return thread

    def assert_left_with_nothing_ended(self, rdir, asked, *children):
        self.assertEqual(asked, [], "a group was signalled by a supervisor that could not confirm its file was gone")
        self.assertTrue(self.recoverable(rdir))
        self.assertIsNone(self.on_disk(rdir)["stopped_at"], "an ending was recorded, so no later stop would end the run")
        for p in children:
            self.assertIsNone(p.poll(), "a child was ended or collected")
        self.assertEqual(self.stops_ran(), 0, "the project's stop command was run and the run then left to a later stop")
        self.assertIn("leaving without ending the run", self.said.getvalue())

    def test_the_cut_offs_limit_ends_the_supervisor_when_removing_the_file_never_returns(self):
        # The state the limit is for: the main thread stuck in its stop for good, holding the lock an
        # ending is decided under. The limit's own way out must not wait on the disk either.
        hung, let_go, left = self.removal_never_returns(), self.stuck_in_its_stop(), threading.Event()
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        with self.short_disk_wait(), hung, self.no_signal_reaches(serve.pid, stream.pid) as asked:
            cut = self.on_a_thread(run_session.cut_off_and_leave, rdir, "caller_gone", "its caller was gone",
                                   proc=serve, monitor=MonitorHoldingAStream(rdir, stream), limit_s=0.05,
                                   leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S),
                            "the supervisor never left: its limit waited on a removal that does not return")
            self.assert_left_with_nothing_ended(rdir, asked, serve, stream)
            let_go()  # the cut off itself now runs, meets the same removal, and leaves the same way
            cut.join(LEAVES_WITHIN_S)
            self.assertFalse(cut.is_alive())
            self.assert_left_with_nothing_ended(rdir, asked, serve, stream)

    def test_a_cut_off_that_cannot_confirm_the_removal_leaves_and_signals_nothing(self):
        hung = self.removal_never_returns()
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        left = threading.Event()
        with self.short_disk_wait(), hung, self.no_signal_reaches(serve.pid, stream.pid) as asked:
            cut = self.on_a_thread(run_session.cut_off_and_leave, rdir, "caller_gone", "its caller was gone",
                                   proc=serve, monitor=MonitorHoldingAStream(rdir, stream),
                                   limit_s=IN_PROCESS_LIMIT_S, leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the cut off waited on a removal that does not return")
            cut.join(LEAVES_WITHIN_S)
            self.assertFalse(cut.is_alive())
        self.assert_left_with_nothing_ended(rdir, asked, serve, stream)

    def test_an_ordinary_stop_that_cannot_confirm_the_removal_leaves_and_signals_nothing(self):
        hung = self.removal_never_returns()
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        monitor, left = MonitorHoldingAStream(rdir, stream), threading.Event()
        with self.short_disk_wait(), hung, self.no_signal_reaches(serve.pid, stream.pid) as asked:
            stop = self.on_a_thread(run_session.do_stop, rdir, "stop", proc=serve, monitor=monitor, leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the stop waited on a removal that does not return")
            stop.join(LEAVES_WITHIN_S)
            self.assertFalse(stop.is_alive())
        self.assert_left_with_nothing_ended(rdir, asked, serve, stream)
        self.assertEqual(monitor.asked, 0, "the monitor was asked to end its stream")

    def test_a_file_that_can_be_neither_removed_nor_emptied_leaves_the_run_to_a_later_stop(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        monitor, left = MonitorHoldingAStream(rdir, stream), []
        with self.removal_refused(), self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor, leave=lambda: left.append(True))
        self.assertIsNone(rec, "a supervisor that left recorded something")
        self.assertEqual((left, monitor.asked), ([True], 0))
        self.assert_left_with_nothing_ended(rdir, asked, serve, stream)
        # The supervisor is gone as if it had been killed outright: its groups are alive under their
        # own numbers, and a later `stop` ends them by the receipt as it always did. Recorded here,
        # not sent, with a stand in saying each group went.
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, wait_gone=lambda pgid, limit_s: True,
                                                         live_members=lambda pgid: [])
        self.assertEqual(asked, [("group", serve.pid, "SIGTERM"), ("group", stream.pid, "SIGTERM")])
        self.assertIsNone(raised)
        self.assertEqual((rec["stopped_by"], rec["serve_survivors"], self.stops_ran()), ("recovered", [], 1), rec)

    def test_a_supervisor_that_holds_no_child_records_its_ending_though_the_file_cannot_be_removed(self):
        # With no child there is no number of its own to signal or collect, so nothing to leave for.
        rdir = self.a_run_on_disk(recoverable=True)
        left = []
        with self.removal_refused():
            rec = run_session.do_stop(rdir, "supervisor_error", detail="a stand in for a start that failed",
                                      leave=lambda: left.append(True))
        self.assertEqual(left, [])
        self.assertEqual((rec["stopped_by"], rec["serve_survivors"]), ("supervisor_error", []), rec)

    def test_a_stop_from_another_process_never_leaves_as_a_supervisor_does(self):
        # `stop` runs in its caller's process group, and leaving kills the leaver's own group. A
        # `stop` holds no child, so whatever the file is, it records the run and returns.
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        os.mkdir(run_session.kept(rdir, RECOVER_BY_RECEIPT))  # a folder of that name: neither removed nor emptied
        left = []
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, leave_now=lambda: left.append(True))
        self.assertEqual(left, [], "a stop from another process left as a supervisor does")
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        self.assert_says_serve_unconfirmed(raised, serve.pid)

    def test_a_log_that_never_returns_does_not_keep_a_supervisor_that_must_leave(self):
        # The log is a file on the same disk. The lines a leaving supervisor says are waited for no
        # longer than the removal was.
        hangs, left = self.never_returns(), threading.Event()
        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)

        class Log:
            write = flush = staticmethod(hangs)

        with self.short_disk_wait(), self.removal_refused(), self.no_signal_reaches(serve.pid) as asked, \
                contextlib.redirect_stderr(Log()):
            self.on_a_thread(run_session.do_stop, rdir, "stop", proc=serve, leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the supervisor waited on a log line that does not return")
        self.assertEqual(asked, [])
        self.assertTrue(self.recoverable(rdir))

    def test_leaving_does_not_wait_on_a_log_that_cannot_be_flushed(self):
        # leave_now as it is, with the two calls that end the process as stand ins. This process is
        # told it leads no group, so no signal to a group is even asked for.
        hangs, exits, asked = self.never_returns(), threading.Event(), self.recorded_signals()

        class Log:
            write = flush = staticmethod(hangs)

        with self.short_disk_wait(), contextlib.redirect_stderr(Log()), \
                mock.patch.object(os, "getpgrp", lambda: -1), mock.patch.object(os, "_exit", lambda code: exits.set()):
            self.on_a_thread(self.really_leave_now)
            self.assertTrue(exits.wait(LEAVES_WITHIN_S), "leaving waited on a log that does not flush")
        self.assertEqual(asked, [])

    def test_the_wait_for_a_file_operation_on_the_way_out_is_a_few_seconds(self):
        self.assertGreater(run_session.DISK_WAIT_S, 0)
        self.assertLessEqual(run_session.DISK_WAIT_S, 5)

    def test_work_waited_for_within_a_limit_says_what_became_of_it(self):
        self.assertEqual(run_session.within(LEAVES_WITHIN_S, lambda a, b: a + b, 1, 2), (True, 3))
        done, said = run_session.within(LEAVES_WITHIN_S, os.rmdir, os.path.join(self.fake, "not-there"))
        self.assertFalse(done)
        self.assertIsInstance(said, FileNotFoundError)
        self.assertEqual(run_session.within(0.05, self.never_returns()), (False, None))

    def test_work_waited_for_within_a_limit_is_born_with_the_stop_signals_blocked(self):
        # A stop signal sent from outside must land on the main thread, where the wait it interrupts
        # is. A thread made to do a file operation must not be where it lands instead.
        before = signal.pthread_sigmask(signal.SIG_BLOCK, [])
        done, held = run_session.within(LEAVES_WITHIN_S, signal.pthread_sigmask, signal.SIG_BLOCK, [])
        self.assertTrue(done)
        self.assertLessEqual(set(run_session.STOP_SIGNALS), set(held))
        self.assertEqual(signal.pthread_sigmask(signal.SIG_BLOCK, []), before, "the calling thread's own mask changed")

    def test_a_stop_reason_whose_write_never_returns_still_wakes_the_supervisor(self):
        rdir = self.a_run_on_disk()
        gone, finished, woken = threading.Event(), threading.Event(), threading.Event()
        finished.set()  # the stop that follows finishes at once: this test is about the asking
        with self.short_disk_wait(), mock.patch.object(run_session, "record_stop_reason", self.never_returns()):
            watch = self.on_a_thread(run_session.watch_lifeline, rdir, self.gone_caller(), gone, finished, 60,
                                     lambda: (None, None), wake=woken.set)
            self.assertTrue(woken.wait(LEAVES_WITHIN_S), "the supervisor was never told to stop")
            watch.join(LEAVES_WITHIN_S)
            self.assertFalse(watch.is_alive())
        self.assertIn("could not be recorded", self.said.getvalue())

    def test_a_stop_reason_that_cannot_be_read_does_not_keep_a_hung_stop_from_being_cut_off(self):
        rdir = self.a_run_on_disk()
        gone, finished, left = threading.Event(), threading.Event(), threading.Event()
        with self.short_disk_wait(), mock.patch.object(run_session, "requested_reason", self.never_returns()):
            watch = self.on_a_thread(run_session.watch_lifeline, rdir, self.gone_caller(), gone, finished, 0,
                                     lambda: (None, None), wake=lambda: None, leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the run was never cut off: the watcher waited on a read")
            watch.join(LEAVES_WITHIN_S)
            self.assertFalse(watch.is_alive())
        self.assertIn("cut off", self.on_disk(rdir)["stop_detail"])

    def test_a_cut_off_sets_its_limit_without_waiting_on_the_areas_copy(self):
        # The limit is the project's stop_s and some room, and stop_s is in a file. A read of it that
        # never returns must not be what stands between a cut off and its limit.
        rdir = self.a_run_on_disk()
        left = threading.Event()
        with self.short_disk_wait(), mock.patch.object(run_session, "run_timeouts", self.never_returns()):
            cut = self.on_a_thread(run_session.cut_off_and_leave, rdir, "caller_gone", "its caller was gone",
                                   leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the cut off waited on a read before it had a limit")
            cut.join(LEAVES_WITHIN_S)
            self.assertFalse(cut.is_alive())
        self.assertIn("cut off", self.on_disk(rdir)["stop_detail"])

    # -- where in a stop the file goes, and when in a start it comes (the fourth #3807 review) --

    def says_whether_the_file_was_there(self):
        """A project's stop command that writes down whether the supervisor's file was in the run's
        own folder when it ran, and where it writes it."""
        said = os.path.join(self.fake, "file-when-the-stop-command-ran")
        return 'if test -e "%s"; then echo there; else echo gone; fi > "%s"' % (
            run_session.kept(self.rdir_on_disk(), RECOVER_BY_RECEIPT), said), said

    def test_a_stop_gives_up_recovery_by_number_before_the_projects_stop_command_when_serve_had_gone(self):
        # Serve went by itself, so its number is held by nothing but this supervisor from here on, and
        # the project's stop command can take a minute. The file must not outlast the first of that.
        serve = self.child()
        os.killpg(serve.pid, signal.SIGKILL)  # still this process's own uncollected child
        self.assertTrue(run_session.exited(serve, IN_PROCESS_LIMIT_S))
        command, said = self.says_whether_the_file_was_there()
        rdir = self.a_run_on_disk(recoverable=True, stop_command=command, serve_pid=serve.pid, serve_pgid=serve.pid)
        rec = run_session.do_stop(rdir, "serve_exited", proc=serve, monitor=MonitorThatSaysClean(), by_itself=True)
        self.assertEqual(rec["stopped_by"], "serve_exited", rec)
        with open(said) as f:
            self.assertEqual(f.read(), "gone\n", "the project's stop command ran while a later stop could still"
                             " recover the run by a number nothing but this supervisor held")

    def test_a_stop_gives_up_recovery_by_number_before_the_projects_stop_command(self):
        # The project's stop command is often what ends the app, so from the moment it starts the
        # app's number may be held by nothing but this supervisor. This serve ends on its SIGTERM.
        serve = self.child("import sys\nprint('up', flush=True)\nsys.stdin.read()\n")
        command, said = self.says_whether_the_file_was_there()
        rdir = self.a_run_on_disk(recoverable=True, stop_command=command, serve_pid=serve.pid, serve_pgid=serve.pid)
        rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=MonitorThatSaysClean())
        self.assertEqual(rec["stopped_by"], "stop", rec)
        with open(said) as f:
            self.assertEqual(f.read(), "gone\n", "the project's stop command ran before the file was removed")

    def test_a_stop_that_cannot_list_serves_group_still_ends_it_and_records_its_ending(self):
        # ps fails once the stop has removed the file and signalled serve. Raised out of the stop,
        # that left a supervisor with no ending and no file: a later `stop` would then signal
        # nothing, and whatever was left of serve's group would run on with nothing to end it by.
        def ps_fails(pgid):
            v.fail("ps-failed", "ps could not list processes: a stand in")

        serve = self.child()  # ignores SIGTERM, so the stop has to kill it
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        monitor = MonitorThatSaysClean()
        with mock.patch.object(run_session, "live_members", ps_fails):
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor)
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual((rec["stopped_by"], rec["serve_exit"]), ("stop", -signal.SIGKILL), rec)
        self.assertIsNone(rec["serve_survivors"], "a group that could not be listed was recorded as empty")
        self.assertIn("could not be read", rec["stop_detail"])
        self.assertIn("a stand in", rec["stop_detail"])
        self.assertEqual(monitor.asked, 1, "the stop did not go on to settle the monitor")
        self.assertEqual(wait_group_empty(serve.pid), [], "serve's group outlived a stop that could not list it")
        # And `stop` does not call that run stopped: nothing read what was left of serve's group.
        rec, raised = self.stop_from_another_process(rdir)
        self.assert_says_serve_unconfirmed(raised, serve.pid)

    def test_the_file_is_there_and_whole_before_the_supervisor_starts_its_first_child(self):
        # The order everything above rests on: a child that was started before the file existed and
        # then lost its supervisor could never be ended by a later `stop`. Seen at the two places a
        # supervisor starts a child: its monitor's start, which is what starts the report stream, and
        # the first process the supervisor starts itself, which is serve. This serve exits at once.
        rdir = self.a_run_on_disk(serve_command="exit 0")
        test, seen = self, {"monitor": [], "process": []}

        class Monitor(MonitorThatCannotStart):
            def start(inner):
                seen["monitor"].append(test.recoverable(rdir))
                return super().start()

        class Popen(subprocess.Popen):
            def __init__(inner, *args, **kwargs):
                seen["process"].append(test.recoverable(rdir))
                super().__init__(*args, **kwargs)

        r, w = os.pipe()
        self.addCleanup(os.close, r)
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.getsignal(s))
        self.assertFalse(self.recoverable(rdir), "the file was there before any supervisor was")
        with mock.patch.object(run_session.egress, "Monitor", Monitor), mock.patch.object(subprocess, "Popen", Popen):
            code = run_session.supervise(rdir, -1, w)
        self.assertEqual(code, 0)
        self.assertEqual(seen["monitor"], [True], "the monitor was started, and with it the report stream, before the"
                         " file was there")
        self.assertEqual(seen["process"][:1], [True], "serve was started before the file was there")
        rec = self.on_disk(rdir)
        self.assertEqual((rec["stopped_by"], rec["serve_exit"]), ("serve_exited", 0), rec)
        self.assertFalse(self.recoverable(rdir))
        # And the supervisor read how serve ended off the handle it kept, and said it in its log.
        self.assertIn("serve (process %s) ended with 0" % rec["serve_pid"], self.said.getvalue())

    def supervise_with(self, Monitor):
        """A whole supervisor in this process, over a serve that exits at once, with `Monitor` as its
        egress monitor. Returns what happened, in order: each start of a process, and whatever the
        monitor adds."""
        rdir = self.a_run_on_disk(serve_command="exit 0")
        order = Monitor.order = []

        class Popen(subprocess.Popen):
            def __init__(inner, *args, **kwargs):
                order.append("a process started")
                super().__init__(*args, **kwargs)

        r, w = os.pipe()
        self.addCleanup(os.close, r)
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.getsignal(s))
        with mock.patch.object(run_session.egress, "Monitor", Monitor), mock.patch.object(subprocess, "Popen", Popen):
            self.assertEqual(run_session.supervise(rdir, -1, w), 0)
        return rdir, order

    def test_a_test_connection_is_made_right_before_serve_is_started_and_right_after(self):
        # The heartbeat makes one about every second, and serve's first connections can all fall
        # between two of them (claude-config#3576). Serve is the first process a supervisor starts.
        class Stream:
            pid, returncode = 4194303, 0  # a stream already collected: the stop has nothing of it to end

        class Monitor(MonitorThatSaysClean):
            proc, profile, ledger = Stream(), "/dev/null", "/the/macs/ledger/of/this/run"
            drive_profile = "/dev/null"  # a supervisor records the profile of drive calls too (claude-config#3319)
            sandbox = self.stand_in("sandbox-exec", FAKE_SANDBOX)

            def __init__(inner, *args):
                super().__init__()

            def start(inner):
                return None

            def beat_now(inner):
                inner.order.append("a test connection")

            def serve_started(inner, pid):
                pass

        rdir, order = self.supervise_with(Monitor)
        self.assertEqual(order[:3], ["a test connection", "a process started", "a test connection"])
        self.assertEqual(order.count("a test connection"), 2)
        rec = self.on_disk(rdir)
        self.assertEqual((rec["stopped_by"], rec["serve_exit"]), ("serve_exited", 0), rec)
        # And a drive call is told where this run's monitor reads the test connections made around it.
        self.assertEqual(rec["egress_ledger"], "/the/macs/ledger/of/this/run")

    def test_the_monitor_is_told_which_process_serve_is_as_soon_as_serve_is_started(self):
        # The reader of the kernel's connection log ties a connection to the run by serve's pid
        # (claude-config#5236), so it is told before the test connection that follows serve's start.
        class Stream:
            pid, returncode = 4194303, 0  # a stream already collected: the stop has nothing of it to end

        class Monitor(MonitorThatSaysClean):
            proc, profile, ledger = Stream(), "/dev/null", "/the/macs/ledger/of/this/run"
            drive_profile = "/dev/null"
            sandbox = self.stand_in("sandbox-exec", FAKE_SANDBOX)
            told = []

            def __init__(inner, *args):
                super().__init__()

            def start(inner):
                return None

            def beat_now(inner):
                inner.order.append("a test connection")

            def serve_started(inner, pid):
                inner.order.append("serve named")
                inner.told.append(pid)

        rdir, order = self.supervise_with(Monitor)
        self.assertEqual(order[:4], ["a test connection", "a process started", "serve named", "a test connection"])
        self.assertEqual(Monitor.told, [self.on_disk(rdir)["serve_pid"]])

    def test_a_monitor_that_could_not_start_is_asked_for_no_test_connection(self):
        class Monitor(MonitorThatCannotStart):
            def beat_now(inner):
                inner.order.append("a test connection")

        rdir, order = self.supervise_with(Monitor)
        self.assertEqual(order[:1], ["a process started"])
        self.assertNotIn("a test connection", order)
        self.assertIsNone(self.on_disk(rdir).get("egress_ledger"))

    def test_a_cut_off_after_the_stop_left_survivors_says_their_group_was_not_signalled(self):
        # The stop had dealt with serve's group, found processes that outlived its SIGKILL, collected
        # serve and then hung. The cut off lists them and must say it did not signal them again.
        serve = self.child()
        os.killpg(serve.pid, signal.SIGKILL)  # still this process's own uncollected child
        serve.wait()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        self.addCleanup(run_session.LEFT.pop, rdir, None)
        run_session.LEFT[rdir] = [4194303]  # a pid no process can have
        with self.no_signal_reaches(serve.pid) as asked:
            rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished", proc=serve)
        self.assertEqual(asked, [])
        self.assertEqual(rec["serve_survivors"], [4194303])
        self.assertIn("not signalled", rec["stop_detail"])
        self.assertIn("serve's process group (%s)" % serve.pid, rec["stop_detail"])

    # -- what the fifth #3807 review found --
    #
    # Every signal below is sent through signal_own to a child this process holds uncollected, or
    # is recorded by a stand in and not sent.

    def test_a_cut_off_ends_its_children_once_the_removal_was_confirmed_though_the_disk_then_hangs(self):
        # The stop's first act had the system's yes: the file is gone. The disk then hangs, which is
        # one way a stop comes to hang, and the cut off's own ask cannot be answered. The file cannot
        # come back, so nothing but this supervisor can ever end the app: it must kill, not leave.
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        self.assertTrue(run_session.forbid_recovery(rdir))
        self.assertFalse(self.recoverable(rdir))
        left = threading.Event()
        with self.short_disk_wait(), self.removal_never_returns():
            cut = self.on_a_thread(run_session.cut_off_and_leave, rdir, "caller_gone", "its caller was gone",
                                   proc=serve, monitor=MonitorHoldingAStream(rdir, stream),
                                   limit_s=IN_PROCESS_LIMIT_S, leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the cut off never left")
            cut.join(LEAVES_WITHIN_S)
            self.assertFalse(cut.is_alive())
        self.assertEqual(wait_group_empty(serve.pid, 5), [], "the supervisor left the app running with its file"
                         " gone, so nothing would ever end it")
        self.assertEqual(wait_group_empty(stream.pid, 5), [], "the supervisor left the report stream running with"
                         " its file gone")
        rec = self.on_disk(rdir)
        self.assertEqual((rec["stopped_by"], rec["egress"]["verdict"], rec["serve_survivors"]),
                         ("caller_gone", "unmeasured", []), rec)
        self.assertNotIn("leaving without ending the run", self.said.getvalue())

    def test_the_cut_offs_limit_ends_its_children_once_the_removal_was_confirmed_though_the_disk_then_hangs(self):
        # The same, with the main thread stuck in its stop for good: the limit's own way out kills.
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        self.assertTrue(run_session.forbid_recovery(rdir))
        let_go, left = self.stuck_in_its_stop(), threading.Event()
        with self.short_disk_wait(), self.removal_never_returns():
            cut = self.on_a_thread(run_session.cut_off_and_leave, rdir, "caller_gone", "its caller was gone",
                                   proc=serve, monitor=MonitorHoldingAStream(rdir, stream), limit_s=0.05,
                                   leave=left.set)
            self.assertTrue(left.wait(LEAVES_WITHIN_S), "the supervisor never left")
            self.assertEqual(wait_group_empty(serve.pid, 5), [], "the supervisor left the app running with its file"
                             " gone")
            self.assertEqual(wait_group_empty(stream.pid, 5), [], "the supervisor left the report stream running")
            self.assertIsNone(self.on_disk(rdir)["stopped_at"])
            self.assertNotIn("leaving without ending the run", self.said.getvalue())
            let_go()  # the cut off itself now runs to its end, so nothing of it outlives the test
            cut.join(IN_PROCESS_LIMIT_S)
            self.assertFalse(cut.is_alive())

    def test_a_removal_is_remembered_only_until_the_file_is_made_again(self):
        # The memory is sound because one thing alone makes the file, and that thing forgets. And
        # because of WHEN a supervisor calls it, which the sixth review's test of the order holds.
        rdir = self.a_run_on_disk(recoverable=True)
        self.assertTrue(run_session.forbid_recovery(rdir))
        run_session.allow_recovery(rdir)
        self.assertTrue(self.recoverable(rdir))
        with self.removal_refused():
            self.assertFalse(run_session.forbid_recovery(rdir), "a removal confirmed before the file was made again"
                             " was taken for a removal of the new file")
        self.assertTrue(self.recoverable(rdir))

    def unread_ways(self):
        """The two ways a stop fails to read what is left of serve's group: a ps that ran and failed,
        and a ps that could not be started at all, as a fork refused at the process limit is."""
        def ps_fails(pgid):
            v.fail("ps-failed", "ps could not list processes: a stand in")

        def ps_cannot_start(pgid):
            raise OSError(errno.EAGAIN, "a stand in for a fork that was refused")

        return (("ps failed", ps_fails), ("ps could not be started", ps_cannot_start))

    def test_a_stop_whose_ps_cannot_be_started_still_ends_serves_group_and_records_its_ending(self):
        # Raised out of the stop, that left no ending with the file already gone and serve's group
        # asked to end and never killed: a later `stop` signals nothing.
        serve = self.child()  # ignores SIGTERM, so the stop has to kill it
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        monitor = MonitorThatSaysClean()
        with mock.patch.object(run_session, "live_members", dict(self.unread_ways())["ps could not be started"]):
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor)
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual((rec["stopped_by"], rec["serve_exit"]), ("stop", -signal.SIGKILL), rec)
        self.assertIsNone(rec["serve_survivors"], "a group that could not be listed was recorded as empty")
        self.assertIn("could not be read", rec["stop_detail"])
        self.assertIn("a stand in for a fork that was refused", rec["stop_detail"])
        self.assertEqual(wait_group_empty(serve.pid), [], "serve's group outlived a stop that could not list it")
        rec, raised = self.stop_from_another_process(rdir)
        self.assert_says_serve_unconfirmed(raised, serve.pid)

    def test_a_cut_off_whose_ps_cannot_be_started_still_records_its_ending(self):
        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        with mock.patch.object(run_session, "live_members", dict(self.unread_ways())["ps could not be started"]):
            rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished",
                                      proc=serve)
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual((rec["stopped_by"], rec["serve_exit"]), ("caller_gone", -signal.SIGKILL), rec)
        self.assertIsNone(rec["serve_survivors"])
        self.assertIn("could not be read", rec["stop_detail"])
        self.assertIn("a stand in for a fork that was refused", rec["stop_detail"])

    def a_stop_that_could_not_read_serves_group_records_no_clean_verdict(self, way):
        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        monitor = MonitorThatSaysClean()
        with mock.patch.object(run_session, "live_members", dict(self.unread_ways())[way]):
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor)
        self.assertEqual(monitor.asked, 1, "the stop did not go on to settle the monitor")
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIn("could not read what was left of serve's process group (%s)" % serve.pid, rec["egress"]["why"])

    def test_a_stop_whose_ps_failed_never_records_a_clean_egress_verdict(self):
        # On main a ps that failed in the stop left no ending, and the later `stop` wrote unmeasured,
        # which the merge check refuses. A stop that now records its ending must not turn that run
        # into one that reads clean: nothing listed what was left of the app.
        self.a_stop_that_could_not_read_serves_group_records_no_clean_verdict("ps failed")

    def test_a_stop_whose_ps_could_not_be_started_never_records_a_clean_egress_verdict(self):
        self.a_stop_that_could_not_read_serves_group_records_no_clean_verdict("ps could not be started")

    def test_a_stop_that_could_not_read_serves_group_keeps_a_verdict_that_is_not_clean(self):
        # What the monitor saw is never downgraded by what the stop could not read.
        class MonitorThatSawSomething(MonitorThatSaysClean):
            def finish(self):
                return {"verdict": "not-clean", "why": "a stand in that saw a connection", "monitor": "a stand in"}

        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        with mock.patch.object(run_session, "live_members", self.unread_ways()[0][1]):
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=MonitorThatSawSomething())
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["why"]),
                         ("not-clean", "a stand in that saw a connection"), rec["egress"])

    def test_a_cut_off_after_a_stop_that_killed_serves_group_unread_says_so(self):
        # The stop could not list serve's group, killed it unread, collected serve and then hung. Its
        # own words for that were never written, so the cut off's receipt has to carry them.
        serve = self.child()
        os.killpg(serve.pid, signal.SIGKILL)  # still this process's own uncollected child
        serve.wait()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        self.addCleanup(run_session.LEFT.pop, rdir, None)
        run_session.LEFT[rdir] = None
        with self.no_signal_reaches(serve.pid) as asked:
            rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished", proc=serve)
        self.assertEqual(asked, [])
        self.assertIsNone(rec["serve_survivors"])
        self.assertIn("serve's process group (%s)" % serve.pid, rec["stop_detail"])
        self.assertIn("without being able to list", rec["stop_detail"])
        rec, raised = self.stop_from_another_process(rdir)
        self.assert_says_serve_unconfirmed(raised, serve.pid)
        self.assertIn("without being able to list", str(raised))

    def test_a_supervisor_whose_only_child_was_already_collected_records_its_ending(self):
        # The report stream of a monitor that failed its own start is collected then and kept on the
        # monitor. A supervisor holding nothing else has no number to signal or collect, so nothing
        # to leave for, whatever its file says.
        serve, stream = self.child(), self.child()
        os.killpg(stream.pid, signal.SIGKILL)  # still this process's own uncollected child
        stream.wait()
        self.assertTrue(run_session.holds_a_child(serve, None))
        named_for_a_run = os.path.join(self.fake, "20260101T000000Z-0000000-abcdef")  # a monitor takes no other name
        self.assertTrue(run_session.holds_a_child(None, MonitorHoldingAStream(named_for_a_run, serve)))
        self.assertFalse(run_session.holds_a_child(stream, None), "a child already collected read as held")
        self.assertFalse(run_session.holds_a_child(None, MonitorThatSaysClean()))
        rdir = self.a_run_on_disk(recoverable=True)  # a stream that failed its start is not in the receipt
        monitor, left = MonitorHoldingAStream(rdir, stream), []
        with self.removal_refused(), self.no_signal_reaches(stream.pid) as asked:
            rec = run_session.do_stop(rdir, "stop", monitor=monitor, leave=lambda: left.append(True))
        self.assertEqual((left, asked), ([], []), "a supervisor with no child left to hold left without an ending")
        self.assertEqual((rec["stopped_by"], monitor.asked), ("stop", 1), rec)

    # -- what the sixth #3807 review found --
    #
    # Every signal below is sent through signal_own to a child this process holds uncollected, or
    # is recorded by a stand in and not sent.

    def git_cannot_be_started(self):
        """git on a system that is refusing new processes: the call itself raises, as ps does there."""
        def refused(repo, *args, check=True):
            raise BlockingIOError(errno.EAGAIN, "a stand in for a fork that was refused at git")

        return mock.patch.object(run_session, "git", refused)

    def assert_ended_with_the_worktree_left(self, rec, rdir, reason, serve):
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual((rec["stopped_by"], rec["serve_exit"], rec["worktree_removed"]),
                         (reason, -signal.SIGKILL, False), rec)
        self.assertIn("the worktree (%s) could not be removed" % rec["worktree"], rec["stop_detail"])
        self.assertIn("a stand in for a fork that was refused at git", rec["stop_detail"])
        self.assertIsNone(rec["serve_survivors"])
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertEqual(wait_group_empty(serve.pid), [], "serve's group outlived a stop that could not list it")

    def test_a_stop_on_a_system_refusing_new_processes_still_records_its_ending(self):
        # A system that refuses ps refuses the git that removes the worktree a moment later. Raised
        # out of the stop from there, that left no ending with the file gone and serve collected.
        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        with mock.patch.object(run_session, "live_members", dict(self.unread_ways())["ps could not be started"]), \
                self.git_cannot_be_started():
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=MonitorThatSaysClean())
        self.assert_ended_with_the_worktree_left(rec, rdir, "stop", serve)

    def test_a_cut_off_on_a_system_refusing_new_processes_still_records_its_ending(self):
        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid)
        with mock.patch.object(run_session, "live_members", dict(self.unread_ways())["ps could not be started"]), \
                self.git_cannot_be_started():
            rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished",
                                      proc=serve)
        self.assert_ended_with_the_worktree_left(rec, rdir, "caller_gone", serve)

    def test_a_stop_that_finds_serve_already_collected_never_records_a_clean_egress_verdict(self):
        # A cut off on the lifeline's thread collected serve and then failed before its own ending,
        # and the stuck stop got to its own. That stop signalled nothing and read nothing of serve's
        # group, so what it records is survivors None, and None never stands beside "clean".
        serve = self.child()
        os.killpg(serve.pid, signal.SIGKILL)  # still this process's own uncollected child
        serve.wait()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        monitor = MonitorThatSaysClean()
        with self.no_signal_reaches(serve.pid) as asked:
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor)
        self.assertEqual(asked, [])
        self.assertEqual(monitor.asked, 1, "the stop did not go on to settle the monitor")
        self.assertIsNone(rec["serve_survivors"])
        self.assertEqual((rec["egress"]["verdict"], rec["egress"].get("measured_to")), ("unmeasured", None),
                         rec["egress"])
        self.assertIn("could not read what was left of serve's process group (%s)" % serve.pid, rec["egress"]["why"])

    def test_the_file_is_made_before_the_one_other_thread_that_can_take_it_back_is_started(self):
        # A removal confirmed between allow_recovery's forgetting and its write would be remembered
        # with the file whole, and the next ask would then say yes without the disk. The lifeline's
        # thread is the one other thread of a supervisor that asks for the removal, so the file is
        # whole before that thread is started. Seen at the start itself, on the main thread.
        rdir = self.a_run_on_disk(serve_command="exit 0")
        test, seen = self, []

        def lifeline(*args):
            pass  # a stand in that watches nothing: the real one signals this process when its pipe ends

        class Thread(threading.Thread):
            def __init__(inner, *args, target=None, **kwargs):
                inner.the_lifelines = target is lifeline
                super().__init__(*args, target=target, **kwargs)

            def start(inner):
                if inner.the_lifelines:
                    seen.append(test.recoverable(rdir))
                super().start()

        r, w = os.pipe()
        self.addCleanup(os.close, r)
        tie = os.pipe()
        for fd in tie:
            self.addCleanup(os.close, fd)
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.getsignal(s))
        with mock.patch.object(run_session.egress, "Monitor", MonitorThatCannotStart), \
                mock.patch.object(run_session, "watch_lifeline", lifeline), \
                mock.patch.object(threading, "Thread", Thread):
            code = run_session.supervise(rdir, -1, w, lifeline_fd=tie[0])
        self.assertEqual(code, 0)
        self.assertEqual(seen, [True], "the lifeline's thread was started before the file was whole")
        self.assertEqual(self.on_disk(rdir)["stopped_by"], "serve_exited")

    def test_every_test_starts_with_no_removal_remembered(self):
        # The memory lasts as long as the process, and every test here is one process. What keeps
        # one test's yes from the next must not be that their folders happen to differ.
        run_session.FORBIDDEN.add(os.path.join(self.home, "a folder an earlier test was told is gone"))
        another = RunFixture("setUp")
        another.setUp()
        self.addCleanup(another.tearDown)
        self.assertEqual(run_session.FORBIDDEN, set(), "a test would start with what another was told")

    # -- the rest of what the second #3807 review found --

    def gone_caller(self):
        r, w = os.pipe()
        os.close(w)
        self.addCleanup(os.close, r)
        return r

    def test_a_log_that_cannot_be_written_does_not_stop_the_stop_being_asked_for(self):
        # The supervisor's log is on the same disk as the receipt. With that disk full the line
        # saying why the run is stopping used to raise, before the stop was asked for.
        rdir = self.a_run_on_disk()
        gone, finished, woken = threading.Event(), threading.Event(), []
        finished.set()
        with contextlib.redirect_stderr(FullDisk()):
            run_session.watch_lifeline(rdir, self.gone_caller(), gone, finished, 60, lambda: (None, None),
                                       wake=lambda: woken.append(True))
        self.assertEqual(woken, [True], "the supervisor was never told to stop")

    def test_a_log_that_cannot_be_written_does_not_stop_a_cut_off(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        left = []
        with contextlib.redirect_stderr(FullDisk()):
            run_session.cut_off_and_leave(rdir, "caller_gone", "its caller was gone", proc=serve,
                                          monitor=MonitorHoldingAStream(rdir, stream),
                                          limit_s=IN_PROCESS_LIMIT_S, leave=lambda: left.append(True))
        self.assertEqual(left, [True])
        self.assertEqual(wait_group_empty(serve.pid), [], "the supervisor left and serve was never ended")
        self.assertEqual(wait_group_empty(stream.pid), [], "the supervisor left and the stream was never ended")
        self.assertEqual(self.on_disk(rdir)["egress"]["verdict"], "unmeasured")
        self.assertIn("cut off", self.on_disk(rdir)["stop_detail"])

    def test_a_cut_off_that_cannot_write_its_ending_still_ends_serve_before_it_leaves(self):
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        lock = open(run_session.kept(rdir, run_session.RECEIPT_LOCK), "a")
        self.addCleanup(lock.close)
        fcntl.flock(lock, fcntl.LOCK_EX)  # the record's own lock, held: the cut off cannot write its ending
        left = threading.Event()
        cut = threading.Thread(target=run_session.cut_off_and_leave, daemon=True,
                               args=(rdir, "caller_gone", "its caller was gone"),
                               kwargs={"proc": serve, "monitor": MonitorHoldingAStream(rdir, stream),
                                       "limit_s": 0.05, "leave": left.set})
        cut.start()
        self.assertTrue(left.wait(IN_PROCESS_LIMIT_S), "the cut off never left though its limit had passed")
        self.assertEqual(wait_group_empty(serve.pid, 5), [], "the supervisor left and serve was never ended")
        self.assertEqual(wait_group_empty(stream.pid, 5), [], "the supervisor left and the stream was never ended")
        lock.close()
        cut.join(IN_PROCESS_LIMIT_S)
        self.assertFalse(cut.is_alive())

    def test_what_a_cut_off_starts_from_the_lifelines_thread_is_not_born_deaf_to_a_stop(self):
        said = os.path.join(self.fake, "blocked")
        rdir = self.a_run_on_disk(stop_command='"%s" -c "%s" > "%s"' % (sys.executable, SAYS_BLOCKED, said))
        gone, finished, left = threading.Event(), threading.Event(), threading.Event()
        watch = threading.Thread(target=run_session.watch_lifeline, daemon=True,
                                 args=(rdir, self.gone_caller(), gone, finished, 0, lambda: (None, None)),
                                 kwargs={"wake": lambda: None, "leave": left.set})
        # The thread is born as the supervisor makes it: with the stop signals blocked.
        before = signal.pthread_sigmask(signal.SIG_BLOCK, run_session.STOP_SIGNALS)
        try:
            watch.start()
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, before)
        self.assertTrue(left.wait(IN_PROCESS_LIMIT_S), "the run was never cut off")
        watch.join(IN_PROCESS_LIMIT_S)
        with open(said) as f:
            self.assertEqual(f.read().strip(), "[]", "the project's stop command was started with stop signals"
                             " blocked, so nothing could have asked it to end")

    def test_a_caller_that_goes_wakes_the_supervisor_even_when_an_earlier_stop_stands(self):
        # A `stop` typed before the supervisor had recorded its pid writes the reason and can send
        # no signal. Nothing else would ever wake that supervisor before its run was cut off.
        rdir = self.a_run_on_disk()
        self.assertTrue(run_session.record_stop_reason(rdir, "stop"))
        gone, finished, woken = threading.Event(), threading.Event(), []
        finished.set()
        run_session.watch_lifeline(rdir, self.gone_caller(), gone, finished, 60, lambda: (None, None),
                                   wake=lambda: woken.append(True))
        self.assertEqual(woken, [True], "a supervisor with an earlier stop request standing was never woken")
        self.assertEqual(run_session.requested_reason(rdir), "stop", "the earlier reason was rewritten")

    def test_a_stop_landing_as_the_ok_pipe_closes_still_stops_the_run(self):
        # The supervisor closes the pipe it says "ok" down. A stop acted on right as that close
        # returned used to find the pipe still named, close it a second time, and die of that before
        # it had stopped anything.
        rdir = self.a_run_on_disk()
        r, w = os.pipe()
        self.addCleanup(os.close, r)
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.getsignal(s))
        really, closes, null = os.close, [], os.open(os.devnull, os.O_RDONLY)
        self.addCleanup(really, null)

        def close(fd):
            if fd != w:
                return really(fd)
            closes.append(fd)
            if len(closes) > 1:  # a second close of the same number: said here, never done
                raise OSError(errno.EBADF, "Bad file descriptor")
            os.dup2(null, w)  # the pipe's end is closed, and the number is kept so nothing else can take it
            self.addCleanup(really, w)
            raise run_session.StopRequested()  # a stop signal, acted on as the close returns

        with mock.patch.object(os, "close", close), \
                mock.patch.object(run_session.egress, "Monitor", MonitorThatCannotStart):
            code = run_session.supervise(rdir, -1, w)
        self.assertEqual(closes, [w], "the ok pipe was closed twice")
        self.assertEqual(code, 0)
        rec = self.on_disk(rdir)
        self.assertEqual((rec["stopped_by"], rec["worktree_removed"]), ("stop", True), rec)
        self.assertEqual(os.read(r, 16), b"ok\n")
        self.assertEqual(os.read(r, 16), b"", "the ok pipe was left open")


# A test suite, as payload/hooks/test-skill-python-tests.sh runs one: this process builds the
# fixture the tests above use, starts runs through it exactly as they do, says what it started, and
# then waits to be killed. argv: the scripts folder, then one word for each run it is to hold, "tied"
# (the fixture's lifeline in place, as every test above has it) or "untied" (no lifeline, as every
# real run Dan's sessions start has it).
#
# It is itself tied to the test that started it (the #3807 review): it waits by reading its input,
# a pipe only that test writes, so when that test is gone, however it went, the read ends and this
# suite stops what it started and leaves. Killed, as the tests below kill it, it does none of that.
# An untied run can be tied to nothing, which is what it is: its one bound is a shortened deadline.
UNTIED_DEADLINE_SCALE = "0.25"  # of the fixture's 3600 seconds: 15 minutes, many times a slow test
SUITE = r'''
import json, os, subprocess, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import test_run_session as t
held, said = [], []
for word in sys.argv[2:]:
    f = t.RunFixture()
    f.lifeline = word == "tied"
    f.setUp()
    held.append(f)
    r = f.start(f.commit(), deadline="1" if f.lifeline else t.UNTIED_DEADLINE_SCALE)
    said.append({"base": os.path.dirname(f.repo), "home": f.home, "code": r.returncode,
                 "out": r.stdout, "err": r.stderr})
print(json.dumps(said), flush=True)
sys.stdin.read()
ended = []
for f in held:
    for rid in f.started:
        subprocess.run(f.cli("stop", rid), capture_output=True, text=True, env=f.env())
        ended.append(f.receipt(rid))
print(json.dumps(ended), flush=True)  # its folders go when it leaves, so it says how each run ended
'''
SUITE_START_LIMIT_S = 600  # how long a suite may take to bring its runs up: a limit, never a wait


def read_line(pipe, limit_s):
    """One line from a pipe, waited for no longer than limit_s. Returns the line and None, or what
    there was of one and why there is no more: the writer ended, or the limit passed."""
    got, deadline = b"", time.monotonic() + limit_s
    while not got.endswith(b"\n"):
        left = deadline - time.monotonic()
        if left <= 0 or not select.select([pipe], [], [], left)[0]:
            return got, "it said nothing more within %ss" % limit_s
        chunk = os.read(pipe.fileno(), 65536)
        if not chunk:
            return got, "it ended"
        got += chunk
    return got, None


def alive(pid):
    """Whether the pid names a process that is not a zombie, read straight from ps."""
    out = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True)
    stat = out.stdout.strip()
    return bool(stat) and not stat.startswith("Z")


def pipe_pending(fd):
    """How many bytes sit unread in the pipe whose read end is `fd`."""
    import struct
    import termios
    return struct.unpack("i", fcntl.ioctl(fd, termios.FIONREAD, b"\0\0\0\0"))[0]


def wait_gone(pids, limit_s=30):
    """Wait on the condition, none of `pids` alive, and return those still alive at the limit."""
    deadline = time.monotonic() + limit_s
    while True:
        left = [p for p in pids if p and alive(p)]
        if not left or time.monotonic() >= deadline:
            return left
        time.sleep(0.05)


class DriveCallTests(unittest.TestCase):
    """A drive call has a test connection made right before the helper starts and right after it ends
    (claude-config#3576): the helper runs in a process the supervisor's heartbeat knows nothing of,
    and its connections can all fall between two beats. The helper and the test connections are
    stand ins that say when they ran; the real ones, under the real sandbox, are EgressTests."""

    RID = "20260101T000000Z-0000000-abcdef"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.rdir = os.path.join(self.tmp.name, "receipts", self.RID)
        os.makedirs(os.path.join(self.rdir, "worktree"))
        os.makedirs(run_session.egress.kept_folder(self.rdir))
        with open(run_session.kept(self.rdir, "areas.json"), "w") as f:
            json.dump({"commands": {"drive": "true"}}, f)
        self.order = []
        self.ran = []
        self.ledgers = os.path.join(self.tmp.name, "ledger")
        self.wrap = ["/stand/in/sandbox-exec", "-f", os.path.join(self.ledgers, self.RID + ".run", "egress-drive.sb")]

    def live(self, text=None):
        """The run's monitor went live, and said in the run's own folder what its drive calls run under."""
        folder = os.path.join(self.ledgers, self.RID + ".run")
        os.makedirs(folder)
        with open(os.path.join(folder, "drive.json"), "w") as f:
            f.write(json.dumps({"sandbox": self.wrap, "ledger": "/the/macs/ledger/of/this/run"}) if text is None else text)

    def drive(self, **over):
        rec = dict(receipt_id=self.RID, areas=["invoices"], worktree=os.path.join(self.rdir, "worktree"),
                   stopped_at=None, egress_sandbox=["/stand/in/sandbox-exec", "-f", "/stand/in/egress.sb"],
                   egress_drive_sandbox=self.wrap, egress_ledger="/the/macs/ledger/of/this/run",
                   run_folder=os.path.join(self.ledgers, self.RID + ".run"))
        rec.update(over)

        def helper(argv, **kwargs):
            self.order.append("the helper")
            self.ran.append(list(argv))
            return subprocess.CompletedProcess(argv, 0)

        def beat(receipt_id, ledger, sandbox, call, side):
            self.order.append((side, call, receipt_id, ledger, sandbox))

        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.tmp.name), \
                mock.patch.object(run_session, "supervisor_alive", return_value=True), \
                mock.patch.object(run_session.subprocess, "run", helper), \
                mock.patch.object(run_session.egress, "drive_beat", beat):
            run_session.update_receipt(self.rdir, first=True, **rec)
            self.assertEqual(run_session.drive(self.RID, "invoices", ["open", "/"]), 0)

    def test_a_test_connection_is_made_right_before_the_helper_and_right_after(self):
        self.live()
        self.drive()
        before, helper, after = self.order
        self.assertEqual(helper, "the helper")
        self.assertEqual((before[0], after[0]), ("before", "after"))
        self.assertEqual(before[1:], after[1:], "the two were not made for the same call, run, ledger and sandbox")
        self.assertEqual(before[2:], (self.RID, "/the/macs/ledger/of/this/run", "/stand/in/sandbox-exec"))
        self.assertEqual(self.ran[0][:4], self.wrap + ["/bin/sh"])

    def test_each_drive_call_names_its_own_test_connections(self):
        self.live()
        self.drive()
        self.drive()
        self.assertNotEqual(self.order[0][1], self.order[3][1])

    def test_a_run_whose_monitor_could_not_start_makes_none(self):
        # Its verdict is unmeasured already, and there is no sandbox to make one under.
        self.drive(egress_sandbox=None, egress_drive_sandbox=None, egress_ledger=None)
        self.assertEqual(self.order, ["the helper"])
        self.assertEqual(self.ran[0][0], "/bin/sh")

    # What a drive call runs under is the monitor's own word, in the folder the run's record names
    # for it, and never what the record's other fields say of a sandbox (claude-config#5267).

    def test_a_record_that_names_no_sandbox_changes_nothing_a_drive_call_runs_under(self):
        self.live()
        self.drive(egress_sandbox=None, egress_drive_sandbox=None, egress_ledger=None)
        before, helper, after = self.order
        self.assertEqual(self.ran[0][:4], self.wrap + ["/bin/sh"], "the helper ran under no sandbox")
        self.assertEqual((before[0], after[0]), ("before", "after"))
        self.assertEqual(before[2:], (self.RID, "/the/macs/ledger/of/this/run", "/stand/in/sandbox-exec"))

    def test_a_record_that_names_another_sandbox_and_ledger_changes_nothing_either(self):
        self.live()
        self.drive(egress_sandbox=["/bin/echo", "-f", "/serve/wrote/this.sb"],
                   egress_drive_sandbox=["/bin/echo", "-f", "/serve/wrote/this.sb"], egress_ledger="/serve/wrote/this")
        self.assertEqual(self.ran[0][:4], self.wrap + ["/bin/sh"])
        self.assertEqual(self.order[0][2:], (self.RID, "/the/macs/ledger/of/this/run", "/stand/in/sandbox-exec"))

    def refused(self, **over):
        with self.assertRaises(v.VerificationError) as caught:
            self.drive(**over)
        self.assertEqual(self.order, [], "something was run")
        return str(caught.exception)

    def test_a_record_that_names_a_sandbox_the_monitor_never_said_is_refused(self):
        # The monitor's word is gone from its folder, as when the folder was cleared away, so the
        # helper is not run under a sandbox the record alone names.
        why = self.refused()
        self.assertIn("drive-failed", why)
        self.assertIn(os.path.join(self.ledgers, self.RID + ".run"), why)
        self.assertIn("start a new run", why)

    def test_a_word_of_the_runs_that_cannot_be_read_is_refused_and_never_read_as_no_sandbox(self):
        self.live(text="{")
        why = self.refused(egress_sandbox=None, egress_drive_sandbox=None, egress_ledger=None)
        self.assertIn("drive.json", why)


class SuiteStoppedAsAGroupTests(unittest.TestCase):
    """A suite killed as a process group must not leave a run of its own behind (claude-config#3682).

    The supervisor starts in a session of its own, so a signal to the suite's group never reaches
    it. Every process here is stopped by a pid or receipt this test recorded, never by matching a
    command line (L1011), and nothing waits a fixed time (L290).
    """

    def start_suite(self, *ties):
        """Start a suite that holds one run for each word in `ties`. Returns the suite and, for each
        run in that order, its receipt folder and its receipt as it stood once the run was up."""
        suite = subprocess.Popen([sys.executable, "-B", "-c", SUITE, HERE] + list(ties), stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        self.addCleanup(self.end_suite, suite)
        # The suite prints once its runs are up, or dies saying why. The wait for that has a limit,
        # so a start that hangs fails this test and can never hang it (the #3807 review).
        line, why = read_line(suite.stdout, SUITE_START_LIMIT_S)
        if why:
            self.kill_suite(suite)
            self.fail("the suite did not say what it started (%s); it said: %r %s"
                      % (why, line, suite.stderr.read().decode(errors="replace")[-2000:]))
        runs = []
        for said in json.loads(line):
            self.addCleanup(shutil.rmtree, said["base"], True)
            self.assertEqual(said["code"], 0, said["err"])
            rid = json.loads(said["out"])["receipt_id"]
            rdir = os.path.join(said["home"], "receipts", rid)
            with open(os.path.join(rdir, "receipt.json")) as f:
                rec = json.load(f)
            self.addCleanup(self.stop_run, said["home"], rid, rec)
            self.assertTrue(run_session.supervisor_alive(rdir), "the run was not up when the suite said it was")
            runs.append((rdir, rec))
        return suite, runs

    def kill_suite(self, suite):
        """Stop the suite as a group, the way a cut short push gate does."""
        if suite.poll() is None:
            os.killpg(suite.pid, signal.SIGKILL)
        suite.wait()

    def end_suite(self, suite):
        self.kill_suite(suite)
        for pipe in (suite.stdin, suite.stdout, suite.stderr):
            try:
                pipe.close()
            except OSError:
                pass  # its reader is gone: there is nothing left to flush to

    def stop_run(self, home, rid, rec):
        """Stop the run by its receipt (which signals only the supervisor whose lock is held), then
        confirm by the pids it recorded that nothing it started is left."""
        env = dict(os.environ, VERIFICATION_HOME=home, VERIFICATION_TIME_SCALE="1", VERIFICATION_DEADLINE_SCALE="1")
        env.pop("VERIFICATION_LIFELINE_FD", None)
        subprocess.run([sys.executable, os.path.join(HERE, "run_session.py"), "stop", rid],
                       capture_output=True, text=True, env=env)
        self.assertEqual(wait_gone([rec["supervisor_pid"], rec["serve_pid"]]), [], "the run's processes outlived its stop")
        for pgid in (rec["serve_pgid"], rec.get("egress_monitor_pgid")):
            if pgid:
                self.assertEqual(live_members(pgid), [], "process group %s outlived the stop" % pgid)

    def on_disk(self, rdir):
        with open(os.path.join(rdir, "receipt.json")) as f:
            return json.load(f)

    def assert_ended_by_its_lifeline(self, rdir, rec):
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        except v.VerificationError as e:
            self.fail("the supervisor outlived the suite that started it: %s" % e)
        done = self.on_disk(rdir)
        self.assertEqual(done["stopped_by"], "caller_gone", done)
        self.assertEqual(wait_gone([rec["serve_pid"]]), [], "serve outlived the supervisor that stopped it")
        self.assertEqual(live_members(rec["serve_pgid"]), [], "serve's group outlived the stop")
        self.assertTrue(done["worktree_removed"], done)

    def test_a_run_ends_when_the_suite_that_started_it_is_stopped_as_a_group(self):
        suite, (run,) = self.start_suite("tied")
        self.kill_suite(suite)
        self.assert_ended_by_its_lifeline(*run)

    def test_a_run_with_no_lifeline_outlives_the_suite_that_started_it(self):
        # Every real run: start returns, and the run must keep serving for the drive and stop calls
        # that come in later processes, until stop, serve exiting or its deadline.
        #
        # Looking the moment the suite is dead proves nothing: a run wrongly tied to its caller would
        # still be in the middle of stopping, with every sign of life (the #3807 review). So the suite
        # holds a second run that IS tied, and this waits on the condition that one has ended by its
        # lifeline, receipt written. Both runs lost the suite in the same instant, and by the time
        # the tied one has finished a whole stop, an untied one that was going to react has: the
        # first thing a lifeline that ends does is record why.
        suite, (untied, tied) = self.start_suite("untied", "tied")
        self.kill_suite(suite)
        self.assert_ended_by_its_lifeline(*tied)
        rdir, rec = untied
        self.assertFalse(os.path.exists(run_session.kept(rdir, "stop-reason")),
                         "a run with no lifeline was asked to stop when its caller went")
        self.assertTrue(run_session.supervisor_alive(rdir), "a run with no lifeline ended with its caller")
        self.assertTrue(alive(rec["supervisor_pid"]))
        self.assertTrue(live_members(rec["serve_pgid"]), "serve ended with the caller of a run that has no lifeline")
        self.assertIsNone(self.on_disk(rdir)["stopped_at"])
        # And it is still a run in every way: a later process stops it, and the receipt says `stop` did.
        self.stop_run(os.path.dirname(os.path.dirname(rdir)), os.path.basename(rdir), rec)
        self.assertEqual(self.on_disk(rdir)["stopped_by"], "stop")

    def test_a_suite_whose_starter_is_gone_stops_the_run_it_held_and_leaves(self):
        # The suite is not killed here. Its starter going away, which is all the death of this test
        # would do to it, is its input ending: the untied run it holds would otherwise be left with
        # nothing but its deadline (the #3807 review).
        suite, ((rdir, rec),) = self.start_suite("untied")
        limit = stop_limit(rdir) + 60  # read now: the suite's folders go with it
        suite.stdin.close()
        line, why = read_line(suite.stdout, limit)
        self.assertIsNone(why, "the suite did not stop its run once the test that started it let go of it"
                          " (%s); it said: %r" % (why, line))
        (done,) = json.loads(line)
        self.assertEqual((done["receipt_id"], done["stopped_by"]), (rec["receipt_id"], "stop"), done)
        self.assertTrue(done["worktree_removed"], done)
        try:
            suite.wait(timeout=limit)
        except subprocess.TimeoutExpired:
            self.fail("the suite was still running after the test that started it let go of it")
        self.assertEqual(wait_gone([rec["supervisor_pid"], rec["serve_pid"]]), [], "left behind by the suite")
        self.assertEqual(live_members(rec["serve_pgid"]), [], "serve's group outlived the suite's stop")


class DeadlineValueTests(unittest.TestCase):
    """A run ends at its deadline, timeouts.max_run_s, so a hung run never holds a merge for ever. The
    deadline test above proves a deadline stops the run and says so; these hold how long it is."""

    def test_the_default_deadline_is_one_hour(self):
        self.assertEqual(v.TIMEOUT_DEFAULTS["max_run_s"], 3600)

    def test_the_deadline_is_the_areas_max_run_s_unscaled(self):
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("VERIFICATION_DEADLINE_SCALE", None)
            self.assertEqual(run_session.deadline_s({"timeouts": {"max_run_s": 1234}}), 1234)
            self.assertEqual(run_session.deadline_s({"timeouts": {"max_run_s": 3600}}), 3600)

    def test_the_deadline_scales_only_by_its_own_setting(self):
        with mock.patch.dict(os.environ, {"VERIFICATION_DEADLINE_SCALE": "0.5", "VERIFICATION_TIME_SCALE": "0"}):
            self.assertEqual(run_session.deadline_s({"timeouts": {"max_run_s": 1234}}), 617)


class ScreenshotsSectionTests(unittest.TestCase):
    """`screenshots` writes the pull request's Screenshots section from a run's pictures
    (claude-config#5227), and what came of it is in the command's exit, what it prints and the head
    run's receipt. GitHub is the in memory stand in the screenshots tests publish to."""

    def setUp(self):
        import test_screenshots as ts
        self.ts = ts
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.join(self.tmp.name, "home")
        self.areas_file = os.path.join(self.tmp.name, "areas.json")
        with open(self.areas_file, "w") as f:
            json.dump(ts.areas_raw(), f)
        for rid, sha, side in ((ts.RID_B, ts.BASE, "base"), (ts.RID_H, ts.HEAD, "head")):
            rdir = os.path.join(self.home, "receipts", rid)
            os.makedirs(rdir)
            os.makedirs(run_session.egress.kept_folder(rdir))
            run_session.update_receipt(rdir, first=True, schema=v.RECEIPT_SCHEMA, receipt_id=rid, machine=v.machine_name(),
                                       head_sha=sha, areas=["invoices"], stopped_at="2026-11-10T23:10:00Z",
                                       stopped_by="stop")
            for shot in run_session.shots.required_shots(ts.areas_doc(), ["invoices"]):
                if shot["side"] == side:
                    ts.write(os.path.join(rdir, shot["name"]), ts.PNG + shot["name"].encode())
        self.gh = ts.FakeGitHub().pull(7, "Fixes the list.\n")

    def run_it(self, *more, gh=None):
        out, err = io.StringIO(), io.StringIO()
        argv = ["screenshots", self.ts.RID_H, "--areas-file", self.areas_file, "--repo", self.ts.SLUG, "--pr", "7",
                "--base-receipt", self.ts.RID_B, *more]
        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.home), \
                mock.patch.object(run_session.shots, "_gh_exact", gh or self.gh), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = run_session.main(argv)
        return code, out.getvalue(), err.getvalue()

    def section(self):
        return v.load_receipt(self.ts.RID_H, self.home).get("screenshots_section")

    def test_a_run_that_wrote_the_section_says_so_and_its_receipt_does(self):
        code, out, err = self.run_it()
        self.assertEqual((code, err), (0, ""))
        said = json.loads(out)
        self.assertEqual((said["written"], said["pr"], said["repo"], said["shots"]), (True, 7, self.ts.SLUG, 8))
        kept = self.section()
        self.assertEqual((kept["written"], kept["kind"], kept["pr"], kept["digest"]), (True, None, 7, said["digest"]))
        self.assertTrue(kept["at"])
        found = run_session.shots.parse_block(self.gh.pulls[7]["body"])
        self.assertEqual(run_session.shots.block_digest(found["text"]), said["digest"])

    def test_an_edit_github_refuses_fails_the_command_and_is_kept_in_the_receipt(self):
        self.gh.edit_fails = "gh: Resource not accessible by personal access token (HTTP 403)"
        code, out, err = self.run_it()
        self.assertEqual((code, out), (4, ""))
        self.assertIn("verification: screenshots-body-not-written:", err)
        self.assertIn("HTTP 403", err)
        kept = self.section()
        self.assertEqual((kept["written"], kept["kind"], kept["pr"], kept["repo"]),
                         (False, "screenshots-body-not-written", 7, self.ts.SLUG))
        self.assertIn("HTTP 403", kept["detail"])
        self.assertEqual(self.gh.pulls[7]["body"], "Fixes the list.\n")

    def test_a_later_write_that_lands_replaces_the_failure_in_the_receipt(self):
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        self.assertEqual(self.run_it()[0], 4)
        self.gh.edit_fails = None
        self.assertEqual(self.run_it()[0], 0)
        self.assertEqual((self.section()["written"], self.section()["kind"]), (True, None))

    def test_a_refusal_before_the_edit_is_kept_in_the_receipt_too(self):
        self.gh.pulls = {}
        code, _, err = self.run_it()
        self.assertEqual(code, 4)
        self.assertIn("verification: screenshots-body-unreadable:", err)
        self.assertEqual((self.section()["written"], self.section()["kind"]), (False, "screenshots-body-unreadable"))

    def test_an_answer_naming_no_head_commit_fails_the_command_and_is_kept_in_the_receipt(self):
        self.gh.pulls[7] = {"number": 7, "body": "Fixes the list.\n", "head": {}}
        code, out, err = self.run_it()
        self.assertEqual((code, out), (4, ""))
        self.assertIn("verification: screenshots-body-unreadable:", err)
        self.assertEqual((self.section()["written"], self.section()["kind"]), (False, "screenshots-body-unreadable"))
        self.assertIn("head", self.section()["detail"])
        self.assertEqual(self.gh.pulls[7]["body"], "Fixes the list.\n")

    def test_a_crash_while_writing_is_kept_in_the_receipt_and_still_raised(self):
        def broken(args, data=None):
            raise RuntimeError("the stand in for gh broke")
        with self.assertRaises(RuntimeError):
            self.run_it(gh=broken)
        kept = self.section()
        self.assertEqual((kept["written"], kept["kind"]), (False, "error"))
        self.assertIn("the stand in for gh broke", kept["detail"])

    def test_a_receipt_that_does_not_exist_is_refused_and_none_is_made(self):
        for which in (self.ts.RID_H, self.ts.RID_B):
            with self.subTest(run="head" if which == self.ts.RID_H else "base"):
                rdir = os.path.join(self.home, "receipts", which)
                for folder in (rdir, run_session.egress.kept_folder(rdir)):
                    os.rename(folder, folder + ".aside")
                code, _, err = self.run_it()
                self.assertEqual(code, 3)
                self.assertIn("verification: receipt-missing:", err)
                self.assertFalse(os.path.exists(rdir))
                self.assertEqual(self.gh.calls, [])
                for folder in (rdir, run_session.egress.kept_folder(rdir)):
                    os.rename(folder + ".aside", folder)

    def rewrite(self, rid, **fields):
        """Rewrite the receipt beside a run, as the app it served can."""
        path = os.path.join(self.home, "receipts", rid, "receipt.json")
        with open(path) as f:
            rec = json.load(f)
        rec.update(fields)
        with open(path, "w") as f:
            json.dump(rec, f)

    def test_a_rewritten_receipt_of_either_run_is_refused_by_name_before_anything_goes_to_github(self):
        for which in (self.ts.RID_B, self.ts.RID_H):  # the base first: a refusal is kept, and the head is read first
            with self.subTest(run="head" if which == self.ts.RID_H else "base"):
                self.rewrite(which, head_sha="f" * 40, areas=[])
                code, out, err = self.run_it()
                self.assertEqual((code, out), (4, ""))
                self.assertIn("verification: receipt-disagrees:", err)
                self.assertIn(which, err)
                self.assertIn("head_sha", err)
                self.assertEqual(self.gh.calls, [])

    def test_the_section_is_written_from_the_runs_own_records_and_no_receipt_beside_a_run_is_read(self):
        def read(*args, **kwargs):
            raise AssertionError("the receipt beside a run was read to write the section")
        with mock.patch.object(v, "load_receipt", side_effect=read):
            code, out, err = self.run_it()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(json.loads(out)["head_sha"], self.ts.HEAD)

    def test_a_private_link_is_passed_through(self):
        with open(self.areas_file, "w") as f:
            json.dump(self.ts.areas_raw(synthetic=False), f)
        code, out, _ = self.run_it("--link", self.ts.LINK)
        self.assertEqual((code, json.loads(out)["mode"]), (0, "link"))
        self.assertIn(self.ts.LINK, self.gh.pulls[7]["body"])

    def test_status_shows_what_came_of_the_write(self):
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        self.run_it()
        out = io.StringIO()
        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.home), contextlib.redirect_stdout(out):
            self.assertEqual(run_session.main(["status", self.ts.RID_H]), 0)
        self.assertEqual(json.loads(out.getvalue())["screenshots_section"]["kind"], "screenshots-body-not-written")


if __name__ == "__main__":
    unittest.main()
