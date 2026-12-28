"""Tests for children.py, and the scan that keeps every test here on it (claude-config#5273).

What these cases hold children.py to: a child a verification test starts leads a group of its
own, and is stopped however the test ends (a failure, an interrupt, a signal to the runner), since
a child in a group of its own is reached by no signal to the runner and would outlive the suite
unseen. The end of suite check fails a suite that left one alive. Every case below that proves a failure plants the failure
in a Registry of its own, so the real suite's check never sees it.

The scan at the end reads every test file in this folder and refuses a process started any other
way, with named exceptions that must each still be needed.
"""

import ast
import io
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import children  # noqa: E402

tearDownModule = children.end_of_suite

# Says it is up, then waits to be stopped. IGNORE_TERM makes it a child that only SIGKILL ends;
# GRANDCHILD gives it a child of its own in its group, which a stop of the leader alone would leave.
WAITER = r'''
import os, signal, subprocess, sys
if "IGNORE_TERM" in sys.argv:
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
if "GRANDCHILD" in sys.argv:
    kid = os.fork()
    if kid == 0:
        if "IGNORE_TERM" in sys.argv:
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
        while True:
            signal.pause()
    print(kid, flush=True)
print("up", flush=True)
while True:
    signal.pause()
'''

# A suite as small as one can be: one test that starts a WAITER through children, says its pid, and
# waits to be interrupted. It first sets the stop signals as a terminal hands them over, since a
# runner started with & passes SIGINT down ignored and nohup passes SIGHUP. With "CHAINED" it then
# sets a SIGHUP handler of its own, which must still run; with "IGNORE_HUP" it ignores SIGHUP, as
# under nohup. argv: the scripts folder, the WAITER program, then the words.
TINY_SUITE = r'''
import os, signal, subprocess, sys, unittest
sys.path.insert(0, sys.argv[1])
signal.signal(signal.SIGINT, signal.default_int_handler)
signal.signal(signal.SIGTERM, signal.SIG_DFL)
signal.signal(signal.SIGHUP, signal.SIG_IGN if "IGNORE_HUP" in sys.argv else signal.SIG_DFL)
if "CHAINED" in sys.argv:
    def mine(signum, frame):
        print("chained", flush=True)
        os._exit(0)
    signal.signal(signal.SIGHUP, mine)
import children

class T(unittest.TestCase):
    def test_it(self):
        p = children.start(self, [sys.executable, "-c", sys.argv[2]], stdout=subprocess.PIPE)
        self.assertEqual(p.stdout.readline().strip(), b"up")
        print(p.pid, flush=True)
        while True:
            signal.pause()

unittest.main(argv=[sys.argv[0]])
'''
INTERRUPT_LIMIT_S = 30  # how long an interrupted suite and its child are waited for: a limit, never a wait


def waiter(*words):
    return [sys.executable, "-c", WAITER] + list(words)


class NoCleanup:
    """A test that never runs its cleanups: the state a suite killed outright, or a child started
    by hand with no stop, leaves behind."""

    def __init__(self):
        self.dropped = []

    def addCleanup(self, fn, *args):
        self.dropped.append((fn, args))


class FakeClock:
    """A clock that moves only when the code under test sleeps, so a bounded wait is proven bounded
    without waiting for real (L524)."""

    def __init__(self):
        self.now, self.slept = 0.0, 0.0

    def clock(self):
        return self.now

    def sleep(self, s):
        self.now += s
        self.slept += s


def alive(pid):
    return any(row[0] == pid and not row[2] for row in children.table())


def wait_gone(pid, limit_s=INTERRUPT_LIMIT_S):
    """Wait on the condition, `pid` not alive, and return whether it went within the limit."""
    deadline = time.monotonic() + limit_s
    while alive(pid):
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.05)
    return True


def dead_pid():
    """A pid no process holds now: one this process started, saw end and reaped."""
    r = subprocess.run([sys.executable, "-c", "import os; print(os.getpid())"], capture_output=True, text=True)
    return int(r.stdout)


class ChildCase(unittest.TestCase):
    """The helpers the classes below use; it holds no tests."""

    def registry(self, **kw):
        kw.setdefault("mark", children.make_mark())
        r = children.Registry(**kw)
        self.addCleanup(self.backstop, r)
        return r

    def backstop(self, r):
        """Whatever a case below planted, ended by the group it started, never by a match on text."""
        for c in list(r.children):
            p = c.p
            if p.poll() is None:
                children.signal_group(p.pid, signal.SIGKILL)
                p.wait()
            for pipe in (p.stdin, p.stdout, p.stderr):
                if pipe is not None:
                    pipe.close()

    def up(self, p):
        self.assertEqual(p.stdout.readline().strip(), b"up")


class StartAndStop(ChildCase):

    def test_a_child_leads_a_process_group_of_its_own(self):
        r = self.registry()
        p = r.start(self, waiter(), stdout=subprocess.PIPE)
        self.up(p)
        self.assertEqual(os.getpgid(p.pid), p.pid)
        self.assertNotEqual(os.getpgid(p.pid), os.getpgrp())

    def test_a_group_keyword_is_refused_since_every_child_already_has_one(self):
        r = self.registry()
        for kw in children.GROUP_KEYWORDS:
            with self.assertRaises(ValueError):
                r.start(self, waiter(), **{kw: True})
        self.assertEqual(r.children, [])

    def test_the_stop_ends_the_whole_group_with_sigterm(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter("GRANDCHILD"), stdout=subprocess.PIPE)
        kid = int(p.stdout.readline())
        self.up(p)
        r.stop(p)
        self.assertEqual(p.returncode, -signal.SIGTERM)
        self.assertEqual(r.members(p.pid), [])
        self.assertFalse(alive(kid), "the stop ended the leader and left its child running")
        self.assertTrue(p.stdout.closed)

    def test_the_stop_reads_and_keeps_how_the_child_ended(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        c = r.children[0]
        self.assertIsNone(c.status)
        self.assertEqual(r.stop(p), -signal.SIGTERM)
        self.assertEqual(c.status, -signal.SIGTERM)

    def test_a_child_that_ended_by_itself_keeps_its_own_exit_status(self):
        r = self.registry()
        p = r.start(NoCleanup(), [sys.executable, "-c", "import sys; sys.exit(3)"])
        c = r.children[0]
        p.wait(timeout=INTERRUPT_LIMIT_S)
        self.assertEqual(r.stop(p), 3)
        self.assertEqual(c.status, 3)

    def test_a_group_that_ignores_sigterm_is_killed_once_the_limit_passes_on_the_clock(self):
        fake = FakeClock()
        r = self.registry(clock=fake.clock, sleep=fake.sleep, stop_limit_s=5)
        p = r.start(NoCleanup(), waiter("IGNORE_TERM", "GRANDCHILD"), stdout=subprocess.PIPE)
        kid = int(p.stdout.readline())
        self.up(p)
        r.stop(p)
        self.assertEqual(p.returncode, -signal.SIGKILL)
        self.assertGreaterEqual(fake.slept, 5, "SIGKILL was sent before the limit had passed")
        self.assertLess(fake.slept, 5 + 2 * children.POLL_S, "the wait ran on past its limit")
        # The stop reaps only the leader, so the grandchild may still be dying: wait on it.
        self.assertTrue(wait_gone(kid), "SIGKILL to the group left the grandchild running")
        self.assertEqual(r.members(p.pid), [])

    def test_a_child_the_test_already_reaped_is_not_signalled_again(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        os.killpg(p.pid, signal.SIGKILL)  # still this process's own uncollected child
        p.wait()
        sent = []
        really = children.signal_group
        children.signal_group = lambda pgid, sig: sent.append((pgid, sig))
        try:
            r.stop(p)
        finally:
            children.signal_group = really
        self.assertEqual(sent, [], "a stop signalled a group number nothing of the test's holds any more")

    def test_the_stop_runs_when_the_test_fails(self):
        r = self.registry()
        seen = {}

        class Failing(unittest.TestCase):
            def test_it(inner):
                p = r.start(inner, waiter(), stdout=subprocess.PIPE)
                inner.assertEqual(p.stdout.readline().strip(), b"up")
                seen["p"] = p
                inner.fail("planted")

        result = unittest.TextTestRunner(stream=io.StringIO()).run(
            unittest.defaultTestLoader.loadTestsFromTestCase(Failing))
        self.assertEqual(len(result.failures), 1, "the planted failure did not fail")
        p = seen["p"]
        self.assertIsNotNone(p.returncode, "the child was left running by a test that failed")
        self.assertEqual(r.members(p.pid), [])

    def test_the_context_manager_stops_the_child_when_its_block_raises(self):
        r = self.registry()
        with self.assertRaises(RuntimeError):
            with r.started(waiter(), stdout=subprocess.PIPE) as p:
                self.up(p)
                raise RuntimeError("planted")
        self.assertEqual(p.returncode, -signal.SIGTERM)


class Forgetting(ChildCase):
    """A child is dropped once its leader is reaped and its group is seen empty, so its pid, free
    for any new process from then on, is never looked up or signalled again. One whose group still
    has a member is kept for the end check."""

    def test_a_stopped_child_is_dropped_from_the_registry(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        r.stop(p)
        self.assertEqual(r.children, [])

    def test_a_second_stop_of_the_same_child_signals_nothing(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        r.stop(p)
        sent = []
        really = children.signal_group
        children.signal_group = lambda pgid, sig: sent.append((pgid, sig))
        try:
            r.stop(p)
        finally:
            children.signal_group = really
        self.assertEqual(sent, [])

    def test_a_stopped_childs_number_taken_by_a_stranger_does_not_fail_the_suite(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        r.stop(p)
        really = children.table
        children.table = lambda: really() + [(p.pid, p.pid, False, "00:01", "a stranger's process")]
        try:
            r.end_of_suite()
        finally:
            children.table = really

    def test_a_child_whose_group_outlived_its_stop_is_kept_for_the_end_check(self):
        fake = FakeClock()
        r = self.registry(clock=fake.clock, sleep=fake.sleep, stop_limit_s=LEAK_WAIT_S)
        p = r.start(NoCleanup(), waiter("GRANDCHILD"), stdout=subprocess.PIPE)
        kid = int(p.stdout.readline())
        self.up(p)
        self.addCleanup(os.kill, kid, signal.SIGKILL)  # the grandchild, by the pid it said
        os.kill(p.pid, signal.SIGKILL)
        p.wait()
        really = children.signal_group
        children.signal_group = lambda pgid, sig: None  # a stop that reaches nothing
        try:
            r.stop(p)
        finally:
            children.signal_group = really
        self.assertEqual([c.p for c in r.children], [p])


class Interrupted(ChildCase):
    """A suite interrupted from the terminal, or killed by a gate, still stops its children: each
    leads a session of its own, so the signal to the runner's group never reaches it. unittest skips
    a test's cleanups and tearDownModule on KeyboardInterrupt, so the stop has to come from children's
    own handlers. Each case runs a suite in a process of its own and interrupts it there."""

    def interrupt(self, sig, *words, first=None):
        suite = children.start(self, [sys.executable, "-c", TINY_SUITE, HERE, WAITER] + list(words),
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        line = suite.stdout.readline()
        self.assertTrue(line.strip().isdigit(), "the suite never said its child's pid: %r %r"
                        % (line, suite.stderr.read() if suite.poll() is not None else b""))
        kid = int(line)
        # The child leads its own group, so this reaches it only if nothing else did.
        self.addCleanup(lambda: alive(kid) and children.signal_group(kid, signal.SIGKILL))
        if first is not None:
            os.kill(suite.pid, first)
        os.kill(suite.pid, sig)
        suite.wait(timeout=INTERRUPT_LIMIT_S)
        self.assertTrue(wait_gone(kid), "the child outlived its suite, interrupted by %s" % signal.Signals(sig).name)
        return suite

    def test_a_suite_interrupted_from_the_terminal_stops_its_child(self):
        self.interrupt(signal.SIGINT)

    def test_a_suite_sent_sigterm_stops_its_child(self):
        self.assertEqual(self.interrupt(signal.SIGTERM).returncode, -signal.SIGTERM)

    def test_a_suite_sent_sighup_stops_its_child(self):
        self.assertEqual(self.interrupt(signal.SIGHUP).returncode, -signal.SIGHUP)

    def test_a_signal_the_suite_was_handed_ignored_stays_ignored(self):
        # An ignored hangup leaves the runner running, so its own cleanups still stop the child;
        # taken over, it would stop the child mid test and end a run started under nohup. SIGHUP
        # is handled before SIGTERM when both are pending, so a taken over one ends the suite.
        suite = self.interrupt(signal.SIGTERM, "IGNORE_HUP", first=signal.SIGHUP)
        self.assertEqual(suite.returncode, -signal.SIGTERM)

    def test_a_handler_already_set_still_runs_after_the_stop(self):
        suite = self.interrupt(signal.SIGHUP, "CHAINED")
        self.assertEqual(suite.returncode, 0)
        self.assertEqual(suite.stdout.read().strip(), b"chained")

    def test_a_suite_that_ends_without_its_cleanups_stops_its_child_on_the_way_out(self):
        r = subprocess.run([sys.executable, "-c",
                            "import subprocess, sys\nsys.path.insert(0, sys.argv[1])\nimport children\n"
                            "p = children.start(type('T', (), {'addCleanup': lambda *a: None})(),"
                            " [sys.executable, '-c', sys.argv[2]], stdout=subprocess.PIPE,"
                            " stderr=subprocess.DEVNULL)\n"
                            "p.stdout.readline()\nprint(p.pid)\n", HERE, WAITER],
                           capture_output=True, text=True, timeout=INTERRUPT_LIMIT_S)
        kid = int(r.stdout)
        self.addCleanup(lambda: alive(kid) and children.signal_group(kid, signal.SIGKILL))
        self.assertTrue(wait_gone(kid), "a child outlived the process that started it")


LEAK_WAIT_S = 3 * children.POLL_S  # a few rounds of the check's wait, on the fake clock


class EndOfSuite(ChildCase):

    def test_a_suite_that_stopped_everything_passes(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        r.stop(p)
        r.end_of_suite()

    def test_a_leaked_group_fails_the_suite_naming_its_command_and_is_then_stopped_with_sigterm_first(self):
        # SIGTERM first, as a supervisor needs it to end its own run: SIGKILL would orphan its serve.
        # The real clock, so the stop's own wait gives SIGTERM the time it takes; the wait for a stop
        # already under way is held short, since nothing here is stopping it.
        r = self.registry(end_wait_s=LEAK_WAIT_S)
        p = r.start(NoCleanup(), waiter("LEAKED-ON-PURPOSE"), stdout=subprocess.PIPE)
        self.up(p)
        with self.assertRaises(AssertionError) as ctx:
            r.end_of_suite()
        said = str(ctx.exception)
        self.assertIn("process group %d" % p.pid, said)
        self.assertIn("LEAKED-ON-PURPOSE", said)
        self.assertEqual(p.wait(timeout=10), -signal.SIGTERM, "a child surely the suite's was not stopped")

    def test_a_process_carrying_the_mark_fails_the_suite_though_it_was_never_started_here(self):
        # The state a stand in serve leaves: started by the code under test, its command carrying the mark.
        fake = FakeClock()
        planter = self.registry()
        r = children.Registry(mark=planter.mark, clock=fake.clock, sleep=fake.sleep, stop_limit_s=LEAK_WAIT_S)
        p = planter.start(NoCleanup(), waiter(planter.mark), stdout=subprocess.PIPE)
        self.up(p)
        with self.assertRaises(AssertionError) as ctx:
            r.end_of_suite()
        self.assertIn("pid %d, carrying this suite's mark" % p.pid, str(ctx.exception))
        self.assertGreaterEqual(fake.slept, LEAK_WAIT_S, "the check failed without waiting for a stop under way")
        self.assertIn(p.wait(timeout=10), (-signal.SIGTERM, -signal.SIGKILL))

    def test_a_marked_process_of_a_suite_whose_runner_is_another_is_named_and_not_killed(self):
        # A suite that inherited its mark from a live parent run has no say over that run's processes.
        fake = FakeClock()
        planter = self.registry(mark=children.make_mark(os.getppid()))
        r = children.Registry(mark=planter.mark, clock=fake.clock, sleep=fake.sleep, stop_limit_s=LEAK_WAIT_S)
        p = planter.start(NoCleanup(), waiter(planter.mark), stdout=subprocess.PIPE)
        self.up(p)
        with self.assertRaises(AssertionError) as ctx:
            r.end_of_suite()
        self.assertIn("not stopped", str(ctx.exception))
        self.assertIsNone(p.poll())

    def test_a_process_with_another_suites_mark_is_not_this_suites(self):
        other = self.registry()
        r = self.registry()
        p = other.start(NoCleanup(), waiter(other.mark), stdout=subprocess.PIPE)
        self.up(p)
        r.end_of_suite()
        self.assertIsNone(p.poll(), "a check killed a process that was not its suite's")

    def test_a_group_whose_leader_was_reaped_is_named_and_not_killed(self):
        fake = FakeClock()
        r = self.registry(clock=fake.clock, sleep=fake.sleep, stop_limit_s=LEAK_WAIT_S)
        p = r.start(NoCleanup(), waiter("GRANDCHILD"), stdout=subprocess.PIPE)
        kid = int(p.stdout.readline())
        self.up(p)
        os.kill(p.pid, signal.SIGKILL)
        p.wait()
        self.addCleanup(os.kill, kid, signal.SIGKILL)  # the grandchild, by the pid it said
        with self.assertRaises(AssertionError) as ctx:
            r.end_of_suite()
        self.assertIn("not stopped", str(ctx.exception))
        self.assertTrue(alive(kid))

    def test_the_mark_is_handed_to_what_the_suite_starts(self):
        self.assertEqual(os.environ[children.MARK_ENV], children.mark())

    def test_the_mark_names_the_run_that_made_it(self):
        self.assertEqual(children.runner_of(children.make_mark()), os.getpid())
        self.assertEqual(children.runner_of(children.make_mark(4242)), 4242)
        self.assertIsNone(children.runner_of("a command with no mark"))


class Adopted(ChildCase):
    """A process the code under test starts through a pass through a test patched in (a supervisor,
    started with a session of its own) is the suite's to stop, though no test started it."""

    def adopted(self, *words):
        planter = self.registry()
        p = planter.start(NoCleanup(), waiter(*words), stdout=subprocess.PIPE)
        self.up(p)
        r = self.registry(end_wait_s=LEAK_WAIT_S)
        self.assertIs(r.adopt(p), p)
        return r, p

    def test_an_adopted_child_left_running_fails_the_suite_and_is_stopped_with_sigterm(self):
        r, p = self.adopted("ADOPTED")
        with self.assertRaises(AssertionError) as ctx:
            r.end_of_suite()
        self.assertIn("process group %d" % p.pid, str(ctx.exception))
        self.assertIn("ADOPTED", str(ctx.exception))
        self.assertEqual(p.wait(timeout=10), -signal.SIGTERM)

    def test_an_adopted_child_that_ended_is_dropped(self):
        r, p = self.adopted()
        children.signal_group(p.pid, signal.SIGTERM)  # still this process's own uncollected child
        p.wait()
        r.end_of_suite()
        self.assertEqual(r.children, [])

    def test_an_adopted_child_in_the_tests_own_group_is_stopped_by_its_pid_never_its_group(self):
        planter = self.registry()
        p = planter.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        r = self.registry(end_wait_s=LEAK_WAIT_S)
        really_getpgid, really_signal = os.getpgid, children.signal_group
        sent = []
        os.getpgid = lambda pid: os.getpgrp()  # as a child started with no group of its own reads
        children.signal_group = lambda pgid, sig: sent.append((pgid, sig))
        try:
            r.adopt(p)
            with self.assertRaises(AssertionError) as ctx:
                r.end_of_suite()
        finally:
            os.getpgid, children.signal_group = really_getpgid, really_signal
        self.assertIn("pid %d, started as" % p.pid, str(ctx.exception))
        self.assertEqual(sent, [], "a group was signalled for a child that leads none, which is the test's own")
        self.assertEqual(p.wait(timeout=10), -signal.SIGTERM)


class Orphans(ChildCase):
    """A run killed outright runs no end check, so what it left carries a mark naming a runner that
    is gone. The next suite says so at its start, and never stops it: it is another run's."""

    def orphan(self):
        planter = self.registry(mark=children.make_mark(dead_pid()))
        p = planter.start(NoCleanup(), waiter(planter.mark), stdout=subprocess.PIPE)
        self.up(p)
        return p

    def test_a_marked_process_whose_runner_is_gone_is_an_orphan(self):
        p = self.orphan()
        self.assertIn(p.pid, [pid for pid, _, _ in children.orphans()])

    def test_a_marked_process_whose_runner_is_alive_is_not(self):
        p = self.registry().start(NoCleanup(), waiter(children.make_mark()), stdout=subprocess.PIPE)
        self.up(p)
        self.assertNotIn(p.pid, [pid for pid, _, _ in children.orphans()])

    def test_the_warning_names_its_pid_age_and_command_and_leaves_it_running(self):
        p = self.orphan()
        out = io.StringIO()
        children.warn_orphans(out)
        line = next(x for x in out.getvalue().splitlines() if "pid %d " % p.pid in x)
        self.assertIn("running for", line)
        self.assertIn("signal.pause", line)
        self.assertIsNone(p.poll(), "the warning stopped a process another run started")

    def test_a_suite_warns_at_its_start(self):
        p = self.orphan()
        env = {k: v for k, v in os.environ.items() if k != children.MARK_ENV}
        r = subprocess.run([sys.executable, "-c", "import sys\nsys.path.insert(0, sys.argv[1])\nimport children\n",
                            HERE], capture_output=True, text=True, env=env, timeout=INTERRUPT_LIMIT_S)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("pid %d " % p.pid, r.stderr)
        self.assertIsNone(p.poll())


# -- the scan ------------------------------------------------------------------------------------

RUN_LIKE = {"run", "call", "check_call", "check_output"}
WATCHED_MODULES = {"subprocess", "os", "pty", "asyncio", "multiprocessing"}
OS_STARTS = {"fork", "forkpty", "system", "popen"}

# Each entry is (file, scope): scope is the function a finding is in, the name a module level line
# assigns, or "*" for the whole file. Every entry must still match a finding, or it is stale.
EXCEPTIONS = {
    ("test_run_session_lifecycle.py", "REAL_POPEN"):
        "a pass through for run_session's own Popen while a test patches it: it starts the code under"
        " test's child, and hands it to children.adopt so the end check holds it",
    ("test_run_session_cutoff.py", "drive"):
        "the same pass through, for the helper a drive call starts",
}


def starts_a_process(dotted):
    """The short name of what `dotted` starts a process with, or None when it starts none."""
    parts = dotted.split(".")
    last, owner = parts[-1], parts[-2] if len(parts) > 1 else ""
    if last == "Popen":
        return "Popen"
    if last in ("create_subprocess_exec", "create_subprocess_shell"):
        return "asyncio." + last
    if owner == "os" and (last in OS_STARTS or last.startswith("spawn") or last.startswith("posix_spawn")):
        return "os." + last
    if owner == "pty" and last in ("spawn", "fork"):
        return "pty." + last
    if parts[0] == "multiprocessing" and last == "Process":
        return "multiprocessing.Process"
    return None


class Finder(ast.NodeVisitor):
    def __init__(self):
        self.found, self.scope, self.names = [], ["<module>"], {}

    def say(self, node, what, scope=None):
        self.found.append((node.lineno, scope or self.scope[-1], what))

    def resolve(self, node):
        """The dotted name a reference reaches through this file's imports. A bare name the file did
        not import is a local and reaches nothing; an attribute named Popen is one whatever it is on."""
        if isinstance(node, ast.Name):
            return self.names.get(node.id)
        if isinstance(node, ast.Attribute):
            return "%s.%s" % (self.resolve(node.value) or "?", node.attr)
        if isinstance(node, ast.Call):
            return self.resolve(node.func)
        return None

    def visit_FunctionDef(self, node):
        self.scope.append(node.name)
        self.generic_visit(node)
        self.scope.pop()

    visit_AsyncFunctionDef = visit_FunctionDef

    def visit_Import(self, node):
        for alias in node.names:
            if alias.asname:
                self.names[alias.asname] = alias.name
            else:
                root = alias.name.split(".")[0]
                self.names[root] = root

    def visit_ImportFrom(self, node):
        for alias in node.names:
            if alias.name == "*":
                if node.module in WATCHED_MODULES:
                    self.say(node, "imports everything from %s, Popen and its kin included" % node.module)
                continue
            dotted = "%s.%s" % (node.module, alias.name)
            self.names[alias.asname or alias.name] = dotted
            what = starts_a_process(dotted)
            if what:
                self.say(node, "imports %s by name" % what)

    def visit_ClassDef(self, node):
        # A subclass of Popen is a stand in a test patches over the code under test's own Popen; to
        # start one directly is a call of the subclass, which no scan of names can follow.
        for base in node.bases:
            if isinstance(base, (ast.Name, ast.Attribute)) and starts_a_process(self.resolve(base) or "") == "Popen":
                base.allowed = True
        self.generic_visit(node)

    def visit_Assign(self, node):
        what = starts_a_process(self.resolve(node.value) or "") if isinstance(node.value, (ast.Name, ast.Attribute)) else None
        if what:
            names = [t.id for t in node.targets if isinstance(t, ast.Name)]
            scope = names[0] if names and self.scope[-1] == "<module>" else None
            self.say(node, "keeps %s under another name" % what, scope)
            node.value.allowed = True
        self.generic_visit(node)

    def visit_Call(self, node):
        what = starts_a_process(self.resolve(node.func) or "")
        if what:
            self.say(node, "starts a process with %s" % what)
            node.func.allowed = True
        else:
            dotted = self.resolve(node.func) or ""
            parts = dotted.split(".")
            if (parts[-1] in RUN_LIKE and "subprocess" in parts
                    and {k.arg for k in node.keywords} & set(children.GROUP_KEYWORDS)):
                self.say(node, "starts a process in a group of its own with subprocess.%s" % parts[-1])
        self.generic_visit(node)

    def visit_Attribute(self, node):
        self.reference(node)
        if not getattr(node, "allowed", False) and not starts_a_process(self.resolve(node) or ""):
            self.generic_visit(node)

    def visit_Name(self, node):
        self.reference(node)

    def reference(self, node):
        if getattr(node, "allowed", False) or not isinstance(node.ctx, ast.Load):
            return
        what = starts_a_process(self.resolve(node) or "")
        if what:
            self.say(node, "passes %s as a value" % what)


def end_check_of(tree, finder):
    """Whether the file sets tearDownModule to children.end_of_suite, or defines one that calls it,
    under whatever name the file imported it by."""
    def is_check(n):
        return finder.resolve(n) == "children.end_of_suite"
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "tearDownModule"
                                                for t in node.targets):
            return is_check(node.value)
        if isinstance(node, ast.FunctionDef) and node.name == "tearDownModule":
            return any(isinstance(n, ast.Call) and is_check(n.func) for n in ast.walk(node))
    return False


def scan(folder, exceptions):
    """Every way a test file in `folder`, or a fixture module the tests share (named *_fixture.py),
    starts a process outside children.py. Returns the refusals, each a line naming file, line and
    what it does, and the exceptions no finding needed."""
    refusals, used = [], set()
    tests = sorted(n for n in os.listdir(folder) if n.startswith("test_") and n.endswith(".py"))
    if not tests:
        return ["no test file found in %s, so nothing was scanned" % folder], []
    fixtures = sorted(n for n in os.listdir(folder) if n.endswith("_fixture.py") and n not in tests)
    names = fixtures + tests
    fixtures_using = set()  # module names of the fixtures that import children
    for name in names:
        with open(os.path.join(folder, name), "rb") as f:
            tree = ast.parse(f.read(), filename=name)
        finder = Finder()
        finder.visit(tree)
        for line, scope, what in finder.found:
            key = next((k for k in ((name, scope), (name, "*")) if k in exceptions), None)
            if key:
                used.add(key)
            else:
                refusals.append("%s:%d (%s) %s; start it with children.start or children.started"
                                % (name, line, scope, what))
        modules = {v.split(".")[0] for v in finder.names.values()}
        if name in fixtures:
            # A fixture runs no suite of its own: each test file built on it holds the check.
            if "children" in modules:
                fixtures_using.add(name[:-3])
            continue
        built_on = sorted(modules & fixtures_using)
        if end_check_of(tree, finder):
            continue
        if "children" in modules:
            refusals.append("%s uses children but its tearDownModule is not children.end_of_suite, so a"
                            " child it leaves alive fails nothing" % name)
        elif built_on:
            refusals.append("%s builds on %s.py, which starts children through children.py, but its"
                            " tearDownModule is not children.end_of_suite, so a child it leaves alive fails"
                            " nothing" % (name, built_on[0]))
    stale = [k for k in exceptions if k not in used and k[0] in names]
    stale += [k for k in exceptions if k[0] not in names]
    return refusals, stale


PLANTED = '''
import os, subprocess
from subprocess import Popen
import children
ALIAS = subprocess.Popen

def test_a():
    subprocess.Popen(["true"])
    Popen(["true"])
    subprocess.run(["true"], start_new_session=True)
    os.fork()
    os.posix_spawn("/usr/bin/true", ["true"], {})
    subprocess.run(["true"])
    "subprocess.Popen(['inside', 'a', 'string'])"
'''

# Every other way in, one to a line from line 2, each a separate refusal.
PLANTED_MORE = '''from subprocess import *
from os import fork
import os as o
import pty, asyncio, multiprocessing, functools
o.fork()
fork()
o.spawnv(o.P_NOWAIT, "/usr/bin/true", ["true"])
o.system("sleep 60 &")
os_popen = o.popen("sleep 60 &")
pty.spawn(["true"])
asyncio.create_subprocess_exec("true")
asyncio.create_subprocess_shell("true")
multiprocessing.Process(target=print)
multiprocessing.get_context("spawn").Process(target=print)
functools.partial(o.popen, "true")
starters = {"p": __import__("subprocess").Popen}
'''


class Scan(unittest.TestCase):

    def plant(self, files):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        for name, text in files.items():
            with open(os.path.join(d.name, name), "w", encoding="utf-8") as f:
                f.write(text)
        return d.name

    def test_every_test_file_here_starts_its_children_through_the_helper(self):
        refusals, stale = scan(HERE, EXCEPTIONS)
        self.assertEqual(refusals, [], "\n".join(refusals))
        self.assertEqual(stale, [], "an exception no test file needs any more: %s" % stale)

    def test_a_planted_file_is_refused_at_every_way_it_starts_a_process(self):
        refusals, _ = scan(self.plant({"test_planted.py": PLANTED}), {})
        said = "\n".join(refusals)
        for line, what in ((3, "imports Popen by name"), (5, "keeps Popen under another name"),
                           (8, "starts a process with Popen"), (9, "starts a process with Popen"),
                           (10, "with subprocess.run"), (11, "os.fork"), (12, "os.posix_spawn")):
            self.assertIn("test_planted.py:%d" % line, said)
            self.assertIn(what, said)
        self.assertNotIn(":13 ", said, "a plain subprocess.run that waits was refused")
        self.assertNotIn(":14 ", said, "text inside a string was read as a call")
        self.assertIn("tearDownModule is not children.end_of_suite", said)
        self.assertEqual(len(refusals), 8, said)

    def test_every_other_way_in_is_refused_on_its_own_line(self):
        refusals, _ = scan(self.plant({"test_planted.py": PLANTED_MORE}), {})
        said = "\n".join(refusals)
        lines = sorted({int(r.split(":")[1].split(" ")[0]) for r in refusals})
        expected = [1, 2] + list(range(5, 17))
        self.assertEqual(lines, expected, said)
        for what in ("imports everything from subprocess", "imports os.fork by name", "with os.fork",
                     "os.spawnv", "os.system", "os.popen", "pty.spawn", "asyncio.create_subprocess_exec",
                     "asyncio.create_subprocess_shell", "multiprocessing.Process", "passes os.popen as a value",
                     "passes Popen as a value"):
            self.assertIn(what, said)

    def test_a_subclass_of_popen_and_a_local_named_popen_are_not_refused(self):
        text = ("import subprocess\nfrom unittest import mock\n\n"
                "def test_a():\n"
                "    class Popen(subprocess.Popen):\n        pass\n"
                "    with mock.patch.object(subprocess, 'Popen', Popen):\n        pass\n")
        self.assertEqual(scan(self.plant({"test_ok.py": text}), {}), ([], []))

    def test_a_named_exception_lets_its_finding_through_and_a_stale_one_fails(self):
        folder = self.plant({"test_planted.py": PLANTED.replace("import children\n", ""),
                             "test_clean.py": "import subprocess\nsubprocess.run(['true'])\n"})
        refusals, stale = scan(folder, {("test_planted.py", "*"): "planted", ("test_clean.py", "*"): "planted"})
        self.assertEqual(refusals, [])
        self.assertEqual(stale, [("test_clean.py", "*")])

    def test_an_exception_for_a_file_that_is_gone_is_stale(self):
        folder = self.plant({"test_clean.py": "x = 1\n"})
        self.assertEqual(scan(folder, {("test_gone.py", "*"): "planted"})[1], [("test_gone.py", "*")])

    def test_a_folder_with_no_test_file_is_a_refusal_not_a_pass(self):
        self.assertTrue(scan(self.plant({}), {})[0])

    def test_a_file_defining_tearDownModule_that_calls_the_check_passes(self):
        text = "import children\n\ndef tearDownModule():\n    children.end_of_suite()\n"
        self.assertEqual(scan(self.plant({"test_ok.py": text}), {}), ([], []))

    def test_a_file_importing_start_by_name_needs_the_check_too(self):
        refusals, _ = scan(self.plant({"test_a.py": "from children import start\n"}), {})
        self.assertEqual(len(refusals), 1, refusals)
        self.assertIn("tearDownModule is not children.end_of_suite", refusals[0])
        text = "from children import start, end_of_suite\ntearDownModule = end_of_suite\n"
        self.assertEqual(scan(self.plant({"test_b.py": text}), {}), ([], []))

    def test_a_fixture_module_the_tests_share_is_scanned_and_needs_no_check_of_its_own(self):
        refusals, _ = scan(self.plant({"run_fixture.py": "import children\nimport subprocess\nsubprocess.Popen(['true'])\n",
                                       "test_ok.py": "x = 1\n"}), {})
        self.assertEqual(len(refusals), 1, refusals)
        self.assertIn("run_fixture.py:3", refusals[0])

    def test_a_test_file_built_on_a_fixture_that_uses_children_needs_the_check(self):
        fixture = {"run_fixture.py": "import children\nSERVE = 'serve ' + children.mark()\n"}
        for text in ("from run_fixture import SERVE\n", "import run_fixture as runs\n"):
            refusals, _ = scan(self.plant(dict(fixture, **{"test_a.py": text})), {})
            self.assertEqual(len(refusals), 1, refusals)
            self.assertIn("test_a.py builds on run_fixture.py", refusals[0])
        text = "import children\nfrom run_fixture import SERVE\ntearDownModule = children.end_of_suite\n"
        self.assertEqual(scan(self.plant(dict(fixture, **{"test_b.py": text})), {}), ([], []))


if __name__ == "__main__":
    unittest.main()
