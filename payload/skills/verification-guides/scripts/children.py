"""Starts the processes a verification test leaves running past a call, so none outlives its suite.

Every test file in this folder that starts a process running past the call that started it does so
here (claude-config#5273), and test_children.py refuses one that does it any other way:

- start(test, argv, **popen_kwargs) starts the child leading a process group of its own and
  registers its stop as the test's cleanup, so the stop runs whether the test passed, failed or
  errored. started(argv, ...) is the same as a context manager, for code outside a test.
- The stop sends SIGTERM to the group, waits for it to empty up to a bounded limit on an injectable
  clock, sends SIGKILL to what is left, reaps the leader, keeps how it ended, and closes its pipes.
  A child is dropped once its leader is reaped and its group is seen empty, so its number, free for
  any new process from then on, is never used again; one whose group still has a member is kept
  for the end check.
- Each child leads a session of its own, so an interrupt from the terminal or a signal to the
  runner's group never reaches it, and unittest runs no cleanup on KeyboardInterrupt. So the first
  start installs handlers for SIGINT, SIGTERM and SIGHUP, and an atexit hook, that stop every child
  still held and then hand the signal on to whatever handled it before.
- adopt(p) holds a child the code under test started through a pass through a test patched in,
  so the end check and the handlers stop it though no test cleanup does.
- end_of_suite(), set as a test file's tearDownModule, fails that file's run when a group started
  or adopted here still has a live member, or a process whose command line carries mark() is still
  running, names each one's command, and stops what is surely the suite's, SIGTERM first.
- mark() is this suite's own word, naming the pid of the run that made it. A test that hands a
  command to the code under test (a serve, a stub) puts it on that command's argv, so a process the
  code under test starts is found by the same check. A suite started by this one inherits the mark
  through the environment, so what it starts is this suite's too.
- On import, a process carrying a mark whose run is gone (a run killed outright runs no end check)
  is named on stderr with its age. It is never stopped: it is another run's.

A plain subprocess.run that waits for a short command leaves no child running, and needs none of
this.
"""

import atexit
import contextlib
import os
import re
import shlex
import signal
import subprocess
import sys
import threading
import time
import uuid
import weakref

MARK_ENV = "VERIFICATION_TEST_CHILD_MARK"
MARK_RE = re.compile(r"vg-child-(\d+)-[0-9a-f]{16}")
STOP_LIMIT_S = 10   # how long a group has after SIGTERM before SIGKILL, and how long the end check waits
REAP_LIMIT_S = 10   # how long a leader may take to be reaped once SIGKILL is sent
POLL_S = 0.02
GROUP_KEYWORDS = ("start_new_session", "process_group", "preexec_fn")
STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def make_mark(pid=None):
    return "vg-child-%d-%s" % (os.getpid() if pid is None else pid, uuid.uuid4().hex[:16])


def runner_of(text):
    """The pid of the run a mark in `text` names, or None when it carries none."""
    m = MARK_RE.search(text)
    return int(m.group(1)) if m else None


def describe(argv):
    text = argv if isinstance(argv, str) else shlex.join(str(a) for a in argv)
    # Head and tail: a long command is usually a program text, and the words that tell two apart
    # come after it.
    return text if len(text) <= 240 else text[:100] + " ... " + text[-100:]


def table():
    """Every process ps shows, as (pid, pgid, zombie, elapsed, command), read in one call."""
    out = subprocess.run(["ps", "-A", "-ww", "-o", "pid=,pgid=,stat=,etime=,command="], capture_output=True,
                         env=dict(os.environ, LC_ALL="C"))
    if out.returncode != 0:
        raise AssertionError("ps failed, so no child could be checked: %s"
                             % out.stderr.decode(errors="replace").strip())
    rows = []
    for line in out.stdout.decode(errors="replace").splitlines():
        parts = line.split(None, 4)
        if len(parts) >= 4 and parts[0].isdigit() and parts[1].isdigit():
            rows.append((int(parts[0]), int(parts[1]), parts[2].startswith("Z"), parts[3],
                         parts[4] if len(parts) > 4 else ""))
    return rows


def signal_group(pgid, sig):
    try:
        os.killpg(pgid, sig)
    except (ProcessLookupError, PermissionError):
        pass  # the group is gone, or holds only zombies, which macOS refuses to signal


def close_pipes(p):
    for pipe in (p.stdin, p.stdout, p.stderr):
        if pipe is not None:
            try:
                pipe.close()
            except OSError:
                pass  # its reader is gone: there is nothing left to flush to


class Child:
    """One child a suite holds. status is how its leader ended, as wait() gives it, once reaped:
    None until then."""

    def __init__(self, said, p=None, pgid=None):
        self.p, self.said = p, said
        self.pgid = pgid  # None for an adopted child that leads no group: it is signalled by its pid alone
        self.gone = False  # leader reaped and group seen empty: the number is no longer this child's
        self.status = None

    def start(self, argv, popen_kwargs):
        self.p = subprocess.Popen(argv, start_new_session=True, **popen_kwargs)
        self.pgid = self.p.pid
        return self.p

    def reap(self, limit_s):
        """Wait up to limit_s for the leader to end, and keep how it ended."""
        self.status = self.p.wait(timeout=limit_s)
        return self.status

    def name(self):
        return ("process group %d" if self.pgid is not None else "pid %d") % self.p.pid


_REGISTRIES = weakref.WeakSet()
_installed = False


def _stop_everything():
    for r in list(_REGISTRIES):
        r.stop_all()


def _on_signal(before, signum, frame):
    _stop_everything()
    if callable(before):
        before(signum, frame)
    else:
        signal.signal(signum, signal.SIG_DFL)
        os.kill(os.getpid(), signum)


def _install():
    """Stop every child still held when this process is interrupted, signalled or leaves. Signals
    can only be set from the main thread, so a start from another thread leaves it to the next."""
    global _installed
    if _installed or threading.current_thread() is not threading.main_thread():
        return
    _installed = True
    atexit.register(_stop_everything)
    for sig in STOP_SIGNALS:
        before = signal.getsignal(sig)
        if before is signal.SIG_IGN or before is None:
            # Ignored (a runner under nohup or &), it never stops the runner, so the cleanups and
            # the end check still stop the children; set outside Python, it is not this module's.
            continue
        signal.signal(sig, lambda signum, frame, before=before: _on_signal(before, signum, frame))


class Registry:
    """The children one suite started, and how it waits. A test of this module makes its own, so a
    leak it plants on purpose is never the real suite's."""

    def __init__(self, mark=None, clock=time.monotonic, sleep=time.sleep, stop_limit_s=STOP_LIMIT_S,
                 reap_limit_s=REAP_LIMIT_S, end_wait_s=None):
        self.mark = mark or os.environ.setdefault(MARK_ENV, make_mark())
        self.clock, self.sleep = clock, sleep
        self.stop_limit_s, self.reap_limit_s = stop_limit_s, reap_limit_s
        self.end_wait_s = stop_limit_s if end_wait_s is None else end_wait_s
        self.children = []
        _REGISTRIES.add(self)

    def spawn(self, argv, popen_kwargs):
        refused = sorted(set(GROUP_KEYWORDS) & set(popen_kwargs))
        if refused:
            raise ValueError("children starts every child in a group of its own; drop %s" % ", ".join(refused))
        _install()
        c = Child(describe(argv))
        c.start(argv, popen_kwargs)
        self.children.append(c)
        return c.p

    def adopt(self, p):
        """Hold a child the code under test started, through a pass through a test patched in, as
        this suite's to stop: no test cleanup stops it, so the end check and the handlers do. Its
        group is used only when it leads one; one in the test's own group is signalled by pid."""
        _install()
        try:
            pgid = p.pid if os.getpgid(p.pid) == p.pid else None
        except ProcessLookupError:
            pgid = None  # gone already, and reaped by whoever waited on it
        self.children.append(Child(describe(p.args), p, pgid))
        return p

    def start(self, test, argv, **popen_kwargs):
        """Start `argv` in a process group of its own, stopped as the test's cleanup however it ends."""
        p = self.spawn(argv, popen_kwargs)
        test.addCleanup(self.stop, p)
        return p

    @contextlib.contextmanager
    def started(self, argv, **popen_kwargs):
        p = self.spawn(argv, popen_kwargs)
        try:
            yield p
        finally:
            self.stop(p)

    def members(self, pgid, rows=None):
        return [row[0] for row in (table() if rows is None else rows) if row[1] == pgid and not row[2]]

    def live(self, c, rows=None):
        """The child's live pids: its group's members, or for one leading no group, itself."""
        if c.pgid is None:
            return [c.p.pid] if c.p.poll() is None else []
        return self.members(c.pgid, rows)

    def holds(self, c, rows=None):
        """Whether the child's group still has a live member. While the leader is unreaped its pid
        names this group and nothing else; once it is reaped, only ps can say who is left, and once
        ps has seen the group empty its number may go to a stranger, so it is never read again."""
        if c.gone:
            return False
        if c.p.poll() is None:
            return True
        if c.pgid is not None and self.members(c.pgid, rows):
            return True
        c.gone = True
        return False

    def signal(self, c, sig):
        if c.pgid is not None:
            signal_group(c.pgid, sig)
            return
        try:
            os.kill(c.p.pid, sig)  # an unreaped child of this process, so the pid is still its
        except (ProcessLookupError, PermissionError):
            pass

    def forget(self, c):
        if c.gone and c in self.children:
            self.children.remove(c)

    def stop(self, p):
        """Stop p's group and return how its leader ended."""
        c = next((c for c in self.children if c.p is p), None)
        if c is None:
            close_pipes(p)  # stopped already, or never started here
            return p.returncode
        self.stop_children([c])
        return c.status

    def stop_all(self):
        """Stop every child still held, all at once: an interrupt has no time for one wait each.
        Called from a signal handler, so a failure is said on stderr rather than raised."""
        try:
            self.stop_children(list(self.children))
        except Exception as e:  # noqa: BLE001
            print("children: a stop on the way out failed: %s" % e, file=sys.stderr)

    def stop_children(self, cs):
        try:
            holding = [c for c in cs if self.holds(c)]
            for c in holding:
                self.signal(c, signal.SIGTERM)
            end = self.clock() + self.stop_limit_s
            while any(self.holds(c) for c in holding) and self.clock() < end:
                self.sleep(POLL_S)
            for c in holding:
                if self.holds(c):
                    self.signal(c, signal.SIGKILL)
            for c in cs:
                try:
                    c.reap(self.reap_limit_s)
                except subprocess.TimeoutExpired:
                    raise AssertionError("a child was sent SIGKILL and still could not be reaped within %ss: %s"
                                         % (self.reap_limit_s, c.said))
                self.holds(c)
                self.forget(c)
        finally:
            for c in cs:
                close_pipes(c.p)

    def leftovers(self):
        """What this suite left alive, as (what, pids, why not stopped, child): None says the pids
        are surely this suite's, so they may be stopped; child is the record, or None for a process
        found by its mark."""
        rows = table()
        left = []
        for c in list(self.children):
            if self.holds(c, rows):
                left.append(("%s, started as: %s" % (c.name(), c.said), self.live(c, rows),
                             None if c.p.poll() is None
                             else "its leader was reaped, so the number may be a stranger's", c))
            else:
                self.forget(c)
        me = os.getpid()
        ours = runner_of(self.mark) == me
        for pid, _, zombie, _, command in rows:
            if self.mark in command and pid != me and not zombie:
                left.append(("pid %d, carrying this suite's mark: %s" % (pid, describe(command)), [pid],
                             None if ours else "its mark names run %s, not this one" % runner_of(self.mark), None))
        return left

    def end_of_suite(self):
        """Fail when anything this suite started is still alive, after a bounded wait for a stop
        already under way. What is surely this suite's is then stopped, SIGTERM first so a
        supervisor can end its own run, so a failed check does not also leave the leak running."""
        end = self.clock() + self.end_wait_s
        while True:
            left = self.leftovers()
            if not left or self.clock() >= end:
                break
            self.sleep(POLL_S)
        if not left:
            return
        try:
            self.stop_children([c for _, _, why_not, c in left if why_not is None and c is not None])
        finally:
            self.stop_pids([pid for _, pids, why_not, c in left if why_not is None and c is None for pid in pids])
        raise AssertionError("this suite left %d child process%s alive past its tests:\n%s" % (
            len(left), "" if len(left) == 1 else "es",
            "\n".join("  %s (pids %s)%s" % (what, pids, "" if why_not is None else ", not stopped: " + why_not)
                      for what, pids, why_not, _ in left)))

    def stop_pids(self, pids):
        """SIGTERM, a bounded wait, then SIGKILL, for processes found by this suite's own mark."""
        def send(pid, sig):
            try:
                os.kill(pid, sig)
            except (ProcessLookupError, PermissionError):
                pass
        if not pids:
            return
        for pid in pids:
            send(pid, signal.SIGTERM)
        end = self.clock() + self.stop_limit_s
        while True:
            left = {row[0] for row in table() if not row[2]} & set(pids)
            if not left or self.clock() >= end:
                break
            self.sleep(POLL_S)
        for pid in left:  # only those seen alive just now: a pid gone since may be a stranger's
            send(pid, signal.SIGKILL)


def orphans(rows=None):
    """Processes carrying a mark whose run is gone, as (pid, elapsed, command)."""
    rows = table() if rows is None else rows
    live = {row[0] for row in rows if not row[2]}
    me = os.getpid()
    found = []
    for pid, _, zombie, elapsed, command in rows:
        if zombie or pid == me:
            continue
        if any(int(m.group(1)) not in live for m in MARK_RE.finditer(command)):
            found.append((pid, elapsed, command))
    return found


def warn_orphans(stream=None):
    stream = sys.stderr if stream is None else stream
    try:
        found = orphans()
    except AssertionError as e:
        print("children: could not look for processes an earlier run left: %s" % e, file=stream)
        return
    for pid, elapsed, command in found:
        print("children: pid %d has been running for %s, started by a test run that is gone, and is left"
              " running for whoever owns it: %s" % (pid, elapsed, describe(command)), file=stream)


REGISTRY = Registry()
warn_orphans()


def mark():
    return REGISTRY.mark


def start(test, argv, **popen_kwargs):
    return REGISTRY.start(test, argv, **popen_kwargs)


def started(argv, **popen_kwargs):
    return REGISTRY.started(argv, **popen_kwargs)


def adopt(p):
    return REGISTRY.adopt(p)


def end_of_suite():
    REGISTRY.end_of_suite()
