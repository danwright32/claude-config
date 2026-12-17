"""Starts the processes a verification test leaves running past a call, so none outlives its suite.

Every test file in this folder that starts a process running past the call that started it does so
here (claude-config#5273), and test_children.py refuses one that does it any other way:

- start(test, argv, **popen_kwargs) starts the child leading a process group of its own and
  registers its stop as the test's cleanup, so the stop runs whether the test passed, failed or
  errored. started(argv, ...) is the same as a context manager, for code outside a test.
- The stop sends SIGTERM to the group, waits for it to empty up to a bounded limit on an injectable
  clock, sends SIGKILL to what is left, reaps the leader and closes its pipes.
- end_of_suite(), set as a test file's tearDownModule, fails that file's run when a group started
  here still has a live member, or a process whose command line carries mark() is still running,
  and names each one's command.
- mark() is this suite's own word. A test that hands a command to the code under test (a serve, a
  stub) puts it on that command's argv, so a process the code under test starts is found by the
  same check. A suite started by this one inherits the mark through the environment, so what it
  starts is this suite's too.

A plain subprocess.run that waits for a short command leaves no child running, and needs none of
this.
"""

import contextlib
import os
import shlex
import signal
import subprocess
import time
import uuid

MARK_ENV = "VERIFICATION_TEST_CHILD_MARK"
STOP_LIMIT_S = 10   # how long a group has after SIGTERM before SIGKILL, and how long the end check waits
REAP_LIMIT_S = 10   # how long a leader may take to be reaped once SIGKILL is sent
POLL_S = 0.02
GROUP_KEYWORDS = ("start_new_session", "process_group", "preexec_fn")


def describe(argv):
    text = argv if isinstance(argv, str) else shlex.join(str(a) for a in argv)
    # Head and tail: a long command is usually a program text, and the words that tell two apart
    # come after it.
    return text if len(text) <= 240 else text[:100] + " ... " + text[-100:]


def table():
    """Every process ps shows, as (pid, pgid, zombie, command), read in one call."""
    out = subprocess.run(["ps", "-A", "-ww", "-o", "pid=,pgid=,stat=,command="], capture_output=True,
                         env=dict(os.environ, LC_ALL="C"))
    if out.returncode != 0:
        raise AssertionError("ps failed, so no child could be checked: %s"
                             % out.stderr.decode(errors="replace").strip())
    rows = []
    for line in out.stdout.decode(errors="replace").splitlines():
        parts = line.split(None, 3)
        if len(parts) >= 3 and parts[0].isdigit() and parts[1].isdigit():
            rows.append((int(parts[0]), int(parts[1]), parts[2].startswith("Z"), parts[3] if len(parts) > 3 else ""))
    return rows


def signal_group(pgid, sig):
    try:
        os.killpg(pgid, sig)
    except (ProcessLookupError, PermissionError):
        pass  # the group is gone, or holds only zombies, which macOS refuses to signal


class Registry:
    """The children one suite started, and how it waits. A test of this module makes its own, so a
    leak it plants on purpose is never the real suite's."""

    def __init__(self, mark=None, clock=time.monotonic, sleep=time.sleep, stop_limit_s=STOP_LIMIT_S,
                 reap_limit_s=REAP_LIMIT_S):
        self.mark = mark or os.environ.setdefault(MARK_ENV, "vg-child-" + uuid.uuid4().hex[:16])
        self.clock, self.sleep = clock, sleep
        self.stop_limit_s, self.reap_limit_s = stop_limit_s, reap_limit_s
        self.children = []  # (Popen, its command as a failure says it)

    def spawn(self, argv, popen_kwargs):
        refused = sorted(set(GROUP_KEYWORDS) & set(popen_kwargs))
        if refused:
            raise ValueError("children starts every child in a group of its own; drop %s" % ", ".join(refused))
        p = subprocess.Popen(argv, start_new_session=True, **popen_kwargs)
        self.children.append((p, describe(argv)))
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
        return [pid for pid, g, zombie, _ in (table() if rows is None else rows) if g == pgid and not zombie]

    def holds(self, p):
        """Whether the child's group still has a live member. While the leader is unreaped its pid
        names this group and nothing else; once it is reaped, only ps can say who is left, and a
        number with no member left is never signalled, since it may be given to a stranger."""
        return p.poll() is None or bool(self.members(p.pid))

    def wait_empty(self, p):
        end = self.clock() + self.stop_limit_s
        while self.holds(p):
            if self.clock() >= end:
                return False
            self.sleep(POLL_S)
        return True

    def stop(self, p):
        try:
            if self.holds(p):
                signal_group(p.pid, signal.SIGTERM)
                if not self.wait_empty(p):
                    signal_group(p.pid, signal.SIGKILL)
            try:
                p.wait(timeout=self.reap_limit_s)
            except subprocess.TimeoutExpired:
                raise AssertionError("a child was sent SIGKILL and still could not be reaped within %ss: %s"
                                     % (self.reap_limit_s, describe(p.args)))
        finally:
            for pipe in (p.stdin, p.stdout, p.stderr):
                if pipe is not None:
                    try:
                        pipe.close()
                    except OSError:
                        pass  # its reader is gone: there is nothing left to flush to

    def leftovers(self):
        """What this suite left alive, as (what, pids, certain): certain says the pids are surely
        this suite's, so they may be killed."""
        rows = table()
        left = []
        for p, said in self.children:
            live = self.members(p.pid, rows)
            if live:
                left.append(("process group %d, started as: %s" % (p.pid, said), live, p.poll() is None))
        me = os.getpid()
        for pid, _, zombie, command in rows:
            if self.mark in command and pid != me and not zombie:
                left.append(("pid %d, carrying this suite's mark: %s" % (pid, describe(command)), [pid], True))
        return left

    def end_of_suite(self):
        """Fail when anything this suite started is still alive, after a bounded wait for a stop
        already under way. What is surely this suite's is then killed, so a failed check does not
        also leave the leak running."""
        end = self.clock() + self.stop_limit_s
        while True:
            left = self.leftovers()
            if not left or self.clock() >= end:
                break
            self.sleep(POLL_S)
        if not left:
            return
        for _, pids, certain in left:
            for pid in pids if certain else ():
                try:
                    os.kill(pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass
        raise AssertionError("this suite left %d child process%s alive past its tests:\n%s" % (
            len(left), "" if len(left) == 1 else "es",
            "\n".join("  %s (pids %s)%s" % (what, pids, "" if certain else
                                            ", not killed: its leader was reaped, so the number may be a stranger's")
                      for what, pids, certain in left)))


REGISTRY = Registry()


def mark():
    return REGISTRY.mark


def start(test, argv, **popen_kwargs):
    return REGISTRY.start(test, argv, **popen_kwargs)


def started(argv, **popen_kwargs):
    return REGISTRY.started(argv, **popen_kwargs)


def end_of_suite():
    REGISTRY.end_of_suite()
