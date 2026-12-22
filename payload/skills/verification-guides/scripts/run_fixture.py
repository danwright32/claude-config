"""The fixture and helpers the tests of run_session.py, the RUN harness (claude-config#1528), share.
It is not a test file, so its name must not start with test_: the test_run_session*.py files beside it
import it, and so does the SUITE stand in of test_run_session_lifecycle.py, in a child process.

Each test builds a throwaway git repository whose areas.json serves a fake app: a Python process
that writes its pid, then blocks writing to a FIFO until the ready command reads it, then waits for
a signal. Nothing here sleeps or waits a fixed time (L290, L524): readiness is the FIFO, the end of
a run is the supervisor's own lock, and VERIFICATION_TIME_SCALE=0 (the poll delays) and
VERIFICATION_DEADLINE_SCALE=0 (the run deadline) make those immediate where a test needs them.

Serve must stop on every path, so the tests built on this fixture drive every way a run can end: a
normal stop, a ready command that never succeeds, serve dying by itself, the deadline, the supervisor
killed outright, the caller going away while the run is starting or once it is up, and a stop that hangs.

No test may leave a process behind (the #3807 review). Every run a test starts is tied to the test
process by a lifeline, every stand in that holds a supervisor waits on a lock the test process
alone holds, and the stand ins for serve and the suite SuiteStoppedAsAGroupTests starts read a pipe
only the test writes, so each ends when the test process does, however that went. The one exception
is on purpose: the run SuiteStoppedAsAGroupTests starts with NO lifeline can be tied to nothing, and
its bound is a shortened deadline. Where a fault cannot be had without a race, a stand in blocks the
thing waited on; no test sleeps to give a fault time to happen.

A child a test built on this fixture starts goes through children.py, and the serve every run
starts carries the suite's mark (SERVE), so the tearDownModule each such test file sets,
children.end_of_suite, fails the file on either one left running.
"""

import errno
import fcntl
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import children  # noqa: E402
import egress  # noqa: E402
import run_session  # noqa: E402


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
import os, signal, socket, subprocess, sys
d = os.environ["FAKE_DIR"]
with open(os.path.join(d, "serve.pid"), "w") as f:
    f.write(str(os.getpid()))
signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
held = []
# FAKE_CONNECT: "local" reaches this machine only, by TCP over 127.0.0.1 and UDP over ::1;
# "outside" opens a TCP connection to 192.0.2.1 (TEST-NET-1, reserved for documentation, so no
# real host ever answers) and holds it open while serve runs. A refused connection ends serve before
# it is ready, so a measuring test fails on it; only with FAKE_REFUSED_OK set does serve say so in
# `outside-refused` and serve on, as an app whose call out failed does.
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
        s.connect((os.environ.get("FAKE_OUTSIDE", "192.0.2.1"), 9))
    except BlockingIOError:
        pass
    except PermissionError as e:
        if not os.environ.get("FAKE_REFUSED_OK"):
            raise
        with open(os.path.join(d, "outside-refused"), "w") as f:
            f.write(str(e))
    held.append(s)
if os.environ.get("FAKE_SERVE_LEAVES"):
    # A helper in a session of its own (FAKE_LEFT), there before serve says it is ready.
    subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "fake_left.py"),
                    "leave", "serve-left"])
if os.environ.get("FAKE_SERVE_KEEPS"):
    # The same helper started by serve itself, which outlives it only at a stop: it is in the
    # process table beside the process that started it for the whole run, with no test
    # connection to wait for. There before serve says it is ready.
    import time
    subprocess.Popen([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "fake_left.py"),
                      "stay", "serve-kept"], start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    while not os.path.exists(os.path.join(d, "serve-kept")):
        time.sleep(0.05)
with open(os.path.join(d, "ready.fifo"), "w") as f:
    f.write("ready")
while True:
    signal.pause()
'''

# What the fake project leaves running outside its process groups (claude-config#5444).
#   leave <name>  starts the helper below in a session of its own, and returns once the helper has
#                 said which process it is and the run's monitor has made one more test connection.
#                 The monitor makes about one a second and looks at the process table many times
#                 in between, so the helper was seen there while the process that started it still
#                 was: a helper first seen after that process had gone has launchd for its parent,
#                 and nothing ties it to a run.
#   stay <name>   the helper: says which process, group and session it is in FAKE_DIR/<name>, and
#                 stays.
# The helper ends when the test's folder is gone, which is the end of its test, and at a limit, so
# one that nothing ended does not outlive its test long.
FAKE_LEFT = r'''
import glob, os, subprocess, sys, time
d = os.environ["FAKE_DIR"]
what, name = sys.argv[1], sys.argv[2]
said = os.path.join(d, name)
STAY_LIMIT_S, SEEN_LIMIT_S = 300, 30

def beats():
    made = 0
    for path in glob.glob(os.path.join(os.environ["VERIFICATION_HOME"], "receipts", "*", "egress.jsonl")):
        try:
            with open(path, errors="replace") as f:
                made += sum(1 for line in f if '"event": "beat-fired"' in line)
        except OSError:
            pass
    return made

if what == "stay":
    with open(said + ".tmp", "w") as f:
        f.write("%d %d %d" % (os.getpid(), os.getpgid(0), os.getsid(0)))
    os.rename(said + ".tmp", said)
    deadline = time.monotonic() + STAY_LIMIT_S
    while os.path.isdir(d) and time.monotonic() < deadline:
        time.sleep(0.05)
    sys.exit(0)
before = beats()
subprocess.Popen([sys.executable, os.path.abspath(__file__), "stay", name], start_new_session=True,
                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
deadline = time.monotonic() + SEEN_LIMIT_S
while time.monotonic() < deadline and not (os.path.exists(said) and beats() > before):
    time.sleep(0.05)
'''

# The fake project's setup command (claude-config#5343). It says where it ran and whether serve had
# started, then does what FAKE_SETUP names, a comma separated list:
#   reach   a TCP connection to FAKE_SETUP_HOST (192.0.2.9 unless said: TEST-NET-1, which no host
#           answers), held until the run's monitor has named it, as an install holds its own
#   burst   five short processes one after another, each making 200 UDP connects to that host,
#           which send no packet, and gone at once: the kernel folds such repeats into one line
#   leave   a child in setup's own process group that never ends
#   linger  a process in a session of its own that outlives setup, waits for serve to start, and
#           only then reaches the host
#   keep    a process in a session of its own that connects to the host while setup runs, says
#           which process, group and session it is, and holds the connection until the run stops
#   stay    a process in a session of its own that says which process it is, in setup-stayed, and
#           stays until something ends it (FAKE_LEFT)
#   held    waits for the lock the test holds (RunFixture.hold), having said which process it is
#   hang    never ends
#   fail    exits 3
# Every wait in it is on a condition and has a limit, so nothing it starts outlives its test long.
FAKE_SETUP = r'''
import fcntl, glob, os, signal, socket, subprocess, sys, time
d = os.environ["FAKE_DIR"]
how = [w for w in os.environ.get("FAKE_SETUP", "").split(",") if w]
host = os.environ.get("FAKE_SETUP_HOST", "192.0.2.9")
REACH_LIMIT_S, SERVE_LIMIT_S = 20, 120

def named(address):
    """Wait on the condition, up to a limit: the run's monitor naming the address in its log from
    both of its readers, the sandbox's report and the kernel's connection log. Each reads where a
    connection went while it is open, so one closed after the first alone leaves the other with
    a line it could never read."""
    deadline = time.monotonic() + REACH_LIMIT_S
    while time.monotonic() < deadline:
        seen = set()
        for path in glob.glob(os.path.join(os.environ["VERIFICATION_HOME"], "receipts", "*", "egress.jsonl")):
            try:
                with open(path, errors="replace") as f:
                    seen.update(reader for line in f if address in line for reader in ("report", "kernel")
                                if '"event": "%s"' % reader in line)
            except OSError:
                pass
        if seen == {"report", "kernel"}:
            return True
        time.sleep(0.05)
    return False

def reach(address):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setblocking(False)
    try:
        s.connect((address, 9))
    except BlockingIOError:
        pass
    named(address)
    s.close()

if sys.argv[1:2] == ["burst"]:
    for _ in range(200):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect((host, 9))
        s.close()
    sys.exit(0)
if sys.argv[1:2] == ["linger"]:
    deadline = time.monotonic() + SERVE_LIMIT_S
    while not os.path.exists(os.path.join(d, "serve.pid")) and time.monotonic() < deadline:
        time.sleep(0.05)
    if os.path.exists(os.path.join(d, "serve.pid")):
        reach(host)
    sys.exit(0)
if sys.argv[1:2] == ["keep"]:
    # Opens its connection while setup runs, says so, and holds it until the run is being stopped.
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setblocking(False)
    try:
        s.connect((host, 9))
    except BlockingIOError:
        pass
    named(host)
    with open(os.path.join(d, "setup-kept.tmp"), "w") as f:
        f.write("%d %d %d" % (os.getpid(), os.getpgid(0), os.getsid(0)))
    os.rename(os.path.join(d, "setup-kept.tmp"), os.path.join(d, "setup-kept"))
    deadline = time.monotonic() + SERVE_LIMIT_S
    while not os.path.exists(os.path.join(d, "stop-ran")) and time.monotonic() < deadline:
        time.sleep(0.05)
    sys.exit(0)
if sys.argv[1:2] == ["leave"]:
    signal.pause()

with open(os.path.join(d, "setup-ran"), "w") as f:
    f.write("%s\n%s\n" % (os.getcwd(), "serve had started" if os.path.exists(os.path.join(d, "serve.pid"))
                          else "before serve"))
print("setup says: %s" % (" ".join(how) or "nothing to do"), flush=True)
if "reach" in how:
    reach(host)
if "burst" in how:
    for _ in range(5):
        subprocess.run([sys.executable, __file__, "burst"])
if "leave" in how:
    left = subprocess.Popen([sys.executable, __file__, "leave"])
    with open(os.path.join(d, "setup-left.pid"), "w") as f:
        f.write(str(left.pid))
if "linger" in how:
    subprocess.Popen([sys.executable, __file__, "linger"], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
if "keep" in how:
    # A helper in a session of its own, which the end of setup's process group does not reach.
    subprocess.Popen([sys.executable, __file__, "keep"], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    deadline = time.monotonic() + REACH_LIMIT_S + 10
    while not os.path.exists(os.path.join(d, "setup-kept")) and time.monotonic() < deadline:
        time.sleep(0.05)
if "stay" in how:
    subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "fake_left.py"),
                    "leave", "setup-stayed"])
if "held" in how:
    # Says why it ended while held, in setup-ended, whenever that is something it can see: the
    # fixture fails a test whose held setup ended while the test still held it. Only a signal it
    # cannot catch (SIGKILL) or a crash ends it unsaid. Once let go it says nothing: the test's
    # folder is being taken away by then.
    def ended(why):
        with open(os.path.join(d, "setup-ended.tmp"), "w") as f:
            f.write(why)
        os.rename(os.path.join(d, "setup-ended.tmp"), os.path.join(d, "setup-ended"))

    def signaled(signum, frame):
        ended("signal %d" % signum)
        os._exit(128 + signum)

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGQUIT, signal.SIGPIPE, signal.SIGALRM,
                signal.SIGUSR1, signal.SIGUSR2):
        signal.signal(sig, signaled)
    said = os.path.join(d, "setup.pid")
    with open(said + ".tmp", "w") as f:
        f.write(str(os.getpid()))
    os.rename(said + ".tmp", said)
    try:
        with open(os.path.join(d, "hold.lock")) as lock:
            fcntl.flock(lock, fcntl.LOCK_SH)
    except BaseException as e:
        ended("%s: %s" % (type(e).__name__, e))
        raise
if "hang" in how:
    signal.pause()
sys.exit(3 if "fail" in how else 0)
'''
SETUP_COMMAND = "exec python3 scripts/fake_setup.py"

# The serve command every run uses. The stand in serve is started by the code under test, never by
# a test, so it carries the suite's mark, and the end of suite check of each test file built on this
# fixture finds one left running.
SERVE = "exec python3 scripts/fake_serve.py " + children.mark()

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
                          capture_output=True, text=True, errors="replace")
    if made.returncode != 0:
        raise AssertionError("no pipe could be made at %s: %s" % (words[-1], made.stderr.strip() or made.returncode))
    return words[-1]


def git(repo, *args):
    r = subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.com",
                        "-c", "commit.gpgsign=false"] + list(args), capture_output=True, text=True,
                       errors="replace")
    if r.returncode != 0:
        raise AssertionError("git %s failed: %s" % (args, r.stderr))
    return r.stdout.strip()


def live_members(pgid):
    """Pids in the process group that are not zombies, read straight from ps."""
    out = subprocess.run(["ps", "-A", "-o", "pid=,pgid=,stat="], capture_output=True, text=True, errors="replace")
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
    out = subprocess.run(["ps", "-A", "-o", "pid=,command="], capture_output=True, text=True, errors="replace")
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
    with open(run_session.kept(rdir, "areas.json"), errors="replace") as f:
        return run_session.stop_wait_s(json.load(f)["timeouts"])


def wait_for_file(path, limit_s):
    """Wait on the condition, the file being there, and return what it holds, or None at the limit."""
    deadline = time.monotonic() + limit_s
    while True:
        try:
            with open(path, errors="replace") as f:
                return f.read()
        except FileNotFoundError:
            if time.monotonic() >= deadline:
                return None
            time.sleep(0.05)


def wait_for(condition, limit_s):
    """Wait on the condition, a call returning true, and return whether it held by the limit."""
    deadline = time.monotonic() + limit_s
    while not condition():
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.05)
    return True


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
# The file a supervisor keeps in the run's own folder for as long as a later `stop` may recover the
# run by the process group numbers in the run's record, and what it holds. Written out here, not read from
# run_session: the `stop` that reads it can be a later version than the supervisor that wrote it,
# so the name and the words are a contract, and a test that borrowed them could not see one change.
RECOVER_BY_RECEIPT, RECOVER_BY_RECEIPT_SAYS = "recover-by-receipt", "held\n"
LAST_LIST = "started.json"
# What a test is told when its held setup stand in ended while the test still held it.
HELD_SETUP_ENDED = "the held setup ended while its test still held it: %s"
HELD_SETUP_KILLED = ("it said nothing of why, which only an end it cannot see leaves: a signal it cannot catch,"
                     " such as SIGKILL, or a crash")


class RunFixture(unittest.TestCase):
    """The throwaway repository and the helpers the test classes built on it use; it holds no tests."""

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
        """Let go of the lock, and fail when a held setup said it ended while the lock was still held."""
        ended = self.release()
        if ended is not None:
            self.fail(HELD_SETUP_ENDED % ended)

    def release(self):
        """Let go of the lock, and return why a held setup said it ended while it was still held, or None."""
        if self.held is None:
            return None
        ended = self.held_setup_ended()
        os.close(self.held)
        self.held = None
        return ended

    def held_setup_ended(self):
        """Why the held setup stand in said it ended, or None while it has said nothing."""
        try:
            with open(os.path.join(self.fake, "setup-ended"), errors="replace") as f:
                return f.read()
        except FileNotFoundError:
            return None

    def assert_held_setup_running(self, pid):
        """Fail, naming why, when the held setup stand in, process `pid`, is gone."""
        if not live_members(pid):
            ended = self.held_setup_ended()
            self.fail("setup (process %d) is gone: %s"
                      % (pid, HELD_SETUP_KILLED if ended is None else HELD_SETUP_ENDED % ended))

    def stand_in(self, name, text):
        """Write an executable stand in named `name` into the folder path_first() puts on the PATH."""
        folder = os.path.join(self.fake, "bin")
        os.makedirs(folder, exist_ok=True)
        path = os.path.join(folder, name)
        with open(path, "w", errors="replace") as f:
            f.write(text)
        os.chmod(path, 0o755)
        return path

    def path_first(self):
        return os.path.join(self.fake, "bin") + os.pathsep + os.environ.get("PATH", "")

    def tearDown(self):
        ended = self.release()  # before the stops below: a supervisor a stand in holds cannot finish one
        for rid in self.started:
            r = subprocess.run(self.cli("stop", rid), capture_output=True, text=True, errors="replace",
                               env=self.env())
            if r.returncode != 0:  # the lifeline still ends the run with this process, so it is named, not failed
                print("tearDown: stop %s exited %d: %s" % (rid, r.returncode, r.stderr.strip()[-300:]), file=sys.stderr)
        if self.tie:
            for fd in self.tie:
                os.close(fd)
        self.tmp.cleanup()
        if ended is not None:
            self.fail(HELD_SETUP_ENDED % ended)

    def commit(self, **commands):
        cmds = {
            "serve": SERVE,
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
            "scripts/fake_setup.py": FAKE_SETUP,
            "scripts/fake_left.py": FAKE_LEFT,
            "scripts/drive.sh": DRIVE,
            "scripts/drive_browser.py": DRIVE_BROWSER,
        }
        for rel, text in files.items():
            p = os.path.join(self.repo, rel)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w", errors="replace") as f:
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
        return subprocess.run(self.cli(*args), capture_output=True, text=True, errors="replace",
                              env=self.env(scale, deadline),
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
        with open(os.path.join(self.home, "receipts", rid, "receipt.json"), errors="replace") as f:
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


def sandbox_unavailable():
    """Why this machine cannot measure egress, or None when it can (L411: detect, never assume)."""
    if sys.platform != "darwin":
        return "this is %s, and the monitor is macOS's sandbox-exec" % sys.platform
    if not os.path.exists("/usr/bin/sandbox-exec"):
        return "/usr/bin/sandbox-exec is not on this Mac"
    r = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)", "/usr/bin/true"],
                       capture_output=True, text=True, errors="replace")
    if r.returncode != 0:
        return "sandbox-exec cannot apply a profile here (exit %d: %s)" % (r.returncode, r.stderr.strip()[:200])
    return None


NO_SANDBOX = sandbox_unavailable()
MEASURED = unittest.skipIf(NO_SANDBOX, "UNMEASURED, not passed: %s" % NO_SANDBOX)


# The drive helper of the real browser cases. It serves one page on 127.0.0.1 and opens it in the
# browser named by HEADLESS_DOM_CHROME, or, when FAKE_BROWSER_GOES is "outside", sends the browser to
# 192.0.2.1 (TEST-NET-1, reserved for documentation, the same stand in for an outside host the serve
# fixture above uses) and waits for the monitor to name it. The browser sends every other address
# to a dead proxy on this machine, has a time limit, and is stopped by its process group. It is
# started by FAKE_BROWSER_COMMAND, which is BROWSER_COMMAND of test_run_session_egress.py:
# headless-dom.sh, become the browser.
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

DISK_FULL = OSError(errno.ENOSPC, "No space left on device")


# The share of the fixture's deadline an untied run of the SUITE stand in of
# test_run_session_lifecycle.py is given. The stand in imports this module in a child process and
# reads it from here.
UNTIED_DEADLINE_SCALE = "0.25"  # of the fixture's 3600 seconds: 15 minutes, many times a slow test


def alive(pid):
    """Whether the pid names a process that is not a zombie, read straight from ps."""
    out = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True, errors="replace")
    stat = out.stdout.strip()
    return out.returncode == 0 and bool(stat) and not stat.startswith("Z")  # ps exits 1 for no such pid


def wait_gone(pids, limit_s=30):
    """Wait on the condition, none of `pids` alive, and return those still alive at the limit."""
    deadline = time.monotonic() + limit_s
    while True:
        left = [p for p in pids if p and alive(p)]
        if not left or time.monotonic() >= deadline:
            return left
        time.sleep(0.05)
