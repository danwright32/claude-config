"""Tests for children.py, and the scan that keeps every test here on it (claude-config#5273).

A verification test that starts a process running past the call used to stop it, if at all, by
hand, and two stand in serves outlived the suites that started them by days. children.py starts
each such child in a group of its own with a stop that runs however the test ends, and its end of
suite check fails a suite that left one alive. Every case below that proves a failure plants the
failure in a Registry of its own, so the real suite's check never sees it.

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
    return any(p == pid and not zombie for p, _, zombie, _ in children.table())


class ChildCase(unittest.TestCase):
    """The helpers both classes below use; it holds no tests."""

    def registry(self, **kw):
        r = children.Registry(mark="vg-child-test-" + os.urandom(6).hex(), **kw)
        self.addCleanup(self.backstop, r)
        return r

    def backstop(self, r):
        """Whatever a case below planted, ended by the group it started, never by a match on text."""
        for p, _ in r.children:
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
        self.assertEqual(r.members(p.pid), [])
        self.assertFalse(alive(kid))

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


LEAK_WAIT_S = 3 * children.POLL_S  # a few rounds of the check's wait, on the fake clock


class EndOfSuite(ChildCase):

    def test_a_suite_that_stopped_everything_passes(self):
        r = self.registry()
        p = r.start(NoCleanup(), waiter(), stdout=subprocess.PIPE)
        self.up(p)
        r.stop(p)
        r.end_of_suite()

    def test_a_leaked_group_fails_the_suite_naming_its_command_and_is_then_killed(self):
        fake = FakeClock()
        r = self.registry(clock=fake.clock, sleep=fake.sleep, stop_limit_s=LEAK_WAIT_S)
        p = r.start(NoCleanup(), waiter("LEAKED-ON-PURPOSE"), stdout=subprocess.PIPE)
        self.up(p)
        with self.assertRaises(AssertionError) as ctx:
            r.end_of_suite()
        said = str(ctx.exception)
        self.assertIn("process group %d" % p.pid, said)
        self.assertIn("LEAKED-ON-PURPOSE", said)
        self.assertGreaterEqual(fake.slept, LEAK_WAIT_S, "the check failed without waiting for a stop under way")
        self.assertEqual(p.wait(timeout=10), -signal.SIGKILL, "a child surely the suite's was left running")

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
        self.assertEqual(p.wait(timeout=10), -signal.SIGKILL)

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
        self.assertIn("not killed", str(ctx.exception))
        self.assertTrue(alive(kid))

    def test_the_mark_is_handed_to_what_the_suite_starts(self):
        self.assertEqual(os.environ[children.MARK_ENV], children.mark())


# -- the scan ------------------------------------------------------------------------------------

POPEN = "Popen"
RUN_LIKE = {"run", "call", "check_call", "check_output"}
FORKS = {"fork", "forkpty"}

# Each entry is (file, scope): scope is the function a finding is in, the name a module level line
# assigns, or "*" for the whole file. Every entry must still match a finding, or it is stale.
EXCEPTIONS = {
    ("test_egress.py", "*"):
        "pending #5273: another change to egress.py and test_egress.py is open, so this file's Popen sites"
        " move onto children.py once that merges",
    ("test_run_session.py", "REAL_POPEN"):
        "a pass through for run_session's own Popen while a test patches it: what it starts is the code"
        " under test's child, never the test's",
}


class Finder(ast.NodeVisitor):
    def __init__(self):
        self.found, self.scope, self.popen_names = [], ["<module>"], set()

    def say(self, node, what, scope=None):
        self.found.append((node.lineno, scope or self.scope[-1], what))

    def visit_FunctionDef(self, node):
        self.scope.append(node.name)
        self.generic_visit(node)
        self.scope.pop()

    visit_AsyncFunctionDef = visit_FunctionDef

    def visit_ImportFrom(self, node):
        for alias in node.names:
            if alias.name == POPEN:
                self.popen_names.add(alias.asname or alias.name)
                self.say(node, "imports Popen by name")
        self.generic_visit(node)

    def visit_Assign(self, node):
        if isinstance(node.value, ast.Attribute) and node.value.attr == POPEN:
            names = [t.id for t in node.targets if isinstance(t, ast.Name)]
            scope = names[0] if names and self.scope[-1] == "<module>" else None
            self.say(node, "keeps Popen under another name", scope)
        self.generic_visit(node)

    def visit_Call(self, node):
        f = node.func
        keywords = {k.arg for k in node.keywords}
        if isinstance(f, ast.Attribute) and f.attr == POPEN:
            self.say(node, "starts a process with Popen")
        elif isinstance(f, ast.Name) and f.id in self.popen_names:
            self.say(node, "starts a process with Popen")
        elif isinstance(f, ast.Attribute) and f.attr in RUN_LIKE and keywords & set(children.GROUP_KEYWORDS):
            self.say(node, "starts a process in a group of its own with subprocess.%s" % f.attr)
        elif (isinstance(f, ast.Attribute) and isinstance(f.value, ast.Name) and f.value.id == "os"
              and (f.attr in FORKS or f.attr.startswith("spawn") or f.attr.startswith("posix_spawn"))):
            self.say(node, "starts a process with os.%s" % f.attr)
        self.generic_visit(node)


def uses_children(tree):
    return any(isinstance(n, ast.Import) and any(a.name == "children" for a in n.names) for n in ast.walk(tree))


def ends_with_the_check(tree):
    """Whether the file sets tearDownModule to children.end_of_suite, or defines one that calls it."""
    def is_check(n):
        return (isinstance(n, ast.Attribute) and n.attr == "end_of_suite"
                and isinstance(n.value, ast.Name) and n.value.id == "children")
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "tearDownModule"
                                                for t in node.targets):
            return is_check(node.value)
        if isinstance(node, ast.FunctionDef) and node.name == "tearDownModule":
            return any(isinstance(n, ast.Call) and is_check(n.func) for n in ast.walk(node))
    return False


def scan(folder, exceptions):
    """Every way a test file in `folder` starts a process outside children.py. Returns the refusals,
    each a line naming file, line and what it does, and the exceptions no finding needed."""
    refusals, used = [], set()
    names = sorted(n for n in os.listdir(folder) if n.startswith("test_") and n.endswith(".py"))
    if not names:
        return ["no test file found in %s, so nothing was scanned" % folder], []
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
        if uses_children(tree) and not ends_with_the_check(tree):
            refusals.append("%s uses children but its tearDownModule is not children.end_of_suite, so a"
                            " child it leaves alive fails nothing" % name)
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


if __name__ == "__main__":
    unittest.main()
