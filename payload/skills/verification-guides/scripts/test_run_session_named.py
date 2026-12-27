import ast
import json
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock as mock

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import children  # noqa: E402
import run_session  # noqa: E402

tearDownModule = children.end_of_suite

NOW = 1767225700.0
SERVE = 200
STARTS_A_PROGRAM = {
    "git": "git, for the harness",
    "live_members": "ps",
    "exit_seen_ps": "ps",
    "running_pids": "ps",
    "parent_table": "ps",
    "start_held": "every command of the project's, held until the run's record names it",
    "start": "the supervisor, which takes the run's lock before it starts anything",
}


def program_starts(source):
    found = {}

    def walk(node, where):
        for child in ast.iter_child_nodes(node):
            inner = child.name if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)) else where
            if isinstance(child, ast.Attribute) and isinstance(child.value, ast.Name) and (
                    (child.value.id == "subprocess" and child.attr in ("run", "Popen", "call", "check_call",
                                                                       "check_output"))
                    or (child.value.id == "os" and child.attr.startswith(("system", "popen", "spawn", "posix_spawn")))):
                found.setdefault(where, []).append(child.lineno)
            walk(child, inner)

    walk(ast.parse(source), "<module>")
    return found


class RunOnDisk(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.rdir = os.path.join(self.tmp.name, "receipts", "20260101T000000Z-0000000-abcdef")
        os.makedirs(run_session.egress.kept_folder(self.rdir))
        self.ran = os.path.join(self.tmp.name, "ran")
        self.command = 'echo ran > "%s"' % self.ran
        self.rec = {"worktree": self.tmp.name}

    def on_disk(self):
        with open(run_session.kept(self.rdir, run_session.LINEAGE)) as f:
            return json.load(f)

    def unnamed(self):
        return mock.patch.object(run_session, "tie_root", return_value=False)

    def no_sandbox(self):
        return mock.patch.object(run_session.egress, "no_sandbox_here", return_value="a stand in")

    def run_command(self, **kw):
        with self.no_sandbox(), mock.patch.object(run_session, "tell_command", lambda *a: None):
            return run_session.run_project_command(self.rdir, self.rec, self.command, 30, **kw)


class NamedBeforeItRunsTests(RunOnDisk):
    def test_every_program_the_runner_starts_for_a_project_goes_through_the_hold(self):
        with open(os.path.join(HERE, "run_session.py")) as f:
            found = program_starts(f.read())
        self.assertEqual(sorted(set(found) - set(STARTS_A_PROGRAM)), [],
                         "a program is started with nothing holding it until the run's record names it: %s" % found)
        self.assertEqual(sorted(set(STARTS_A_PROGRAM) - set(found)), [], "a listed start is no longer there")

    def test_a_command_whose_supervisor_is_killed_before_the_record_names_it_never_runs(self):
        holder = children.start(
            self, [sys.executable, "-c",
             "import sys, time\nsys.path.insert(0, %r)\nimport run_session\n"
             "gate = run_session.Gate()\n"
             "child = run_session.start_held(gate, [], 'serve', %r, start_new_session=True)\n"
             "print(child.pid, flush=True)\ntime.sleep(600)\n" % (HERE, self.command)],
            stdout=subprocess.PIPE, text=True)
        self.addCleanup(holder.stdout.close)
        pid = int(holder.stdout.readline())
        holder.send_signal(signal.SIGKILL)
        holder.wait(30)
        deadline = time.monotonic() + 30
        while pid in run_session.running_pids() and time.monotonic() < deadline:
            threading.Event().wait(0.05)
        self.assertNotIn(pid, run_session.running_pids(), "the held program outlived the supervisor that held it")
        self.assertFalse(os.path.exists(self.ran), "it ran though nothing recorded it")

    def test_serve_never_runs_when_the_supervisor_fails_before_it_is_named(self):
        told = []

        class Monitor:
            def serve_started(inner, pid):
                told.append(pid)

        gate = run_session.Gate()
        child = run_session.start_held(gate, [], "serve", self.command, start_new_session=True)
        with mock.patch.object(run_session, "update_receipt", side_effect=OSError("the supervisor failed here")), \
                self.assertRaises(OSError):
            run_session.name_serve(self.rdir, child, gate, Monitor())
        self.assertEqual(child.wait(30), 125)
        self.assertEqual(told, [child.pid])
        self.assertFalse(os.path.exists(self.ran))

    def test_serve_never_runs_when_the_record_of_parents_could_not_name_it(self):
        gate = run_session.Gate()
        child = run_session.start_held(gate, [], "serve", self.command, start_new_session=True)
        with mock.patch.object(run_session, "update_receipt"), self.unnamed(), \
                self.assertRaisesRegex(run_session.NotNamed, "serve was not run: .*could not name it"):
            run_session.name_serve(self.rdir, child, gate, None)
        self.assertEqual(child.wait(30), 125)
        self.assertFalse(os.path.exists(self.ran))

    def test_serve_runs_once_it_is_named_under_the_number_it_was_named_by(self):
        gate = run_session.Gate()
        child = run_session.start_held(gate, [], "serve", 'echo $$ > "%s"' % self.ran, start_new_session=True)
        with mock.patch.object(run_session, "update_receipt"):
            run_session.name_serve(self.rdir, child, gate, None)
        self.assertEqual(child.wait(30), 0)
        with open(self.ran) as f:
            self.assertEqual(int(f.read()), child.pid)
        self.assertEqual([m["pid"] for m in self.on_disk()["members"]], [child.pid])

    def test_a_project_command_does_nothing_before_the_record_names_it(self):
        early, really = [], run_session.tie_root

        def slow(*args):
            deadline = time.monotonic() + 1
            while not os.path.exists(self.ran) and time.monotonic() < deadline:
                threading.Event().wait(0.02)
            early.append(os.path.exists(self.ran))
            return really(*args)

        with mock.patch.object(run_session, "tie_root", slow):
            code, _ = self.run_command()
        self.assertEqual((code, early), (0, [False]))
        self.assertTrue(os.path.exists(self.ran))

    def test_a_ready_or_stamp_command_the_record_could_not_name_is_not_run_and_says_so(self):
        with self.unnamed():
            code, said = self.run_command()
        self.assertEqual(code, "not-run")
        self.assertIn("could not name it", said)
        self.assertFalse(os.path.exists(self.ran))

    def test_the_projects_stop_command_runs_though_the_record_could_not_name_it(self):
        run_session.STOP_COMMAND.pop(self.rdir, None)
        self.addCleanup(run_session.STOP_COMMAND.pop, self.rdir, None)
        with open(run_session.kept(self.rdir, run_session.AREAS), "w") as f:
            json.dump({"commands": {"stop": self.command}, "timeouts": {"stop_s": 30}}, f)
        with self.unnamed(), self.no_sandbox(), mock.patch.object(run_session, "led_away", return_value=None), \
                mock.patch.object(run_session, "tell_command", lambda *a: None):
            code, _, _ = run_session.project_stop(self.rdir, self.rec, None)
        self.assertEqual(code, 0)
        self.assertTrue(os.path.exists(self.ran), "a stop left what the project's stop command ends")

    def test_a_held_command_keeps_the_input_and_the_arguments_it_was_given(self):
        gate = run_session.Gate()
        child = run_session.start_held(gate, [], "drive", 'cat; echo "$2"', ("a", "b c"), stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, text=True)
        gate.release()
        out, _ = child.communicate("fed\n", timeout=30)
        self.assertEqual((child.returncode, out), (0, "fed\nb c\n"))

    def test_a_drive_helper_the_record_could_not_name_is_not_run_and_the_call_fails(self):
        with self.unnamed(), self.assertRaisesRegex(run_session.v.VerificationError, "could not name it"):
            run_session.run_drive_helper(self.rdir, [], self.command, (), cwd=self.tmp.name)
        self.assertFalse(os.path.exists(self.ran))

    def test_a_drive_call_whose_helper_was_never_run_is_closed_in_the_ledger(self):
        rid, sides = os.path.basename(self.rdir), []
        with open(run_session.kept(self.rdir, run_session.AREAS), "w") as f:
            json.dump({"commands": {"drive": self.command}}, f)
        rec = dict(self.rec, areas=["invoices"], run_mark="0" * 32)
        wrap = {"sandbox": ["/usr/bin/env"], "ledger": self.tmp.name, "beats": True}
        with self.unnamed(), mock.patch.object(run_session.v, "receipt_dir", return_value=self.rdir), \
                mock.patch.object(run_session, "update_receipt", return_value=rec), \
                mock.patch.object(run_session, "supervisor_alive", return_value=True), \
                mock.patch.object(run_session.egress, "drive_wrap", return_value=wrap), \
                mock.patch.object(run_session.egress, "drive_beat", side_effect=lambda *a: sides.append(a[-1])), \
                self.assertRaisesRegex(run_session.v.VerificationError, "could not name it"):
            run_session.drive(rid, "invoices", [])
        self.assertEqual(sides, ["before", "after"])
        self.assertFalse(os.path.exists(self.ran))

    def test_a_drive_helper_is_named_and_its_exit_comes_back(self):
        self.assertEqual(run_session.run_drive_helper(self.rdir, [], 'exit "$1"', ("7",), cwd=self.tmp.name), 7)
        self.assertEqual([m["whose"] for m in self.on_disk()["members"]], ["run"])


class TwoWritersTests(RunOnDisk):
    def setUp(self):
        super().setUp()
        self.fails = None
        self.during = lambda: None

    def listing(self):
        self.during()
        if self.fails:
            raise OSError(self.fails)
        return {1: (0, "launchd"), SERVE: (1, "sh"), 500: (1, "sh")}

    def writer(self):
        return run_session.Lineage(self.rdir, table=self.listing, started=lambda pid: "1767225601.000001",
                                   clock=lambda: NOW)

    def two(self):
        one, other = self.writer(), self.writer()
        one.tie(SERVE, "run", "serve")
        one.grow()
        return one, other

    def list_fails(self, writer):
        self.fails = "a stand in"
        writer.grow()
        self.fails = None

    def test_a_writer_that_never_failed_does_not_erase_the_failure_the_other_wrote(self):
        one, other = self.two()
        self.list_fails(other)
        one.tie(500, "command", "a project command")
        self.assertIn("a stand in", self.on_disk()["later"])
        self.assertIn("a stand in", one.failure())

    def test_a_walk_that_began_before_the_others_failure_does_not_clear_it(self):
        one, other = self.two()

        def meanwhile():
            self.during = lambda: None
            self.list_fails(other)

        self.during = meanwhile
        one.grow()
        self.assertIn("a stand in", self.on_disk()["later"])

    def test_a_failure_another_process_wrote_is_not_cleared_by_a_walk_from_before_it(self):
        fails = ("import sys; sys.dont_write_bytecode = True; sys.path.insert(0, sys.argv[1]); import run_session\n"
                 "def table(): raise OSError('a stand in')\n"
                 "run_session.Lineage(sys.argv[2], table=table, started=lambda pid: '1767225601.000001',"
                 " clock=lambda: %r).grow()\n" % NOW)
        for python in [sys.executable] + [p for p in ("/usr/bin/python3",) if os.path.exists(p)]:
            with self.subTest(python):
                run_session.write_whole(run_session.kept(self.rdir, run_session.LINEAGE), json.dumps(
                    {"members": [], "unread": []}) + "\n", 0o600)
                self.two()
                subprocess.run([python, "-c", fails, HERE, self.rdir], check=True, timeout=60)
                self.assertIn("a stand in", self.on_disk()["later"] or "")

    def test_a_walk_that_began_after_the_others_failure_clears_it_for_both(self):
        one, other = self.two()
        self.list_fails(other)
        one.grow()
        self.assertIsNone(self.on_disk()["later"])
        other.tie(500, "command", "a project command")
        self.assertIsNone(self.on_disk()["later"], "the writer that had failed wrote its old failure back")
        self.assertIsNone(other.failure())


class ReusedNumberTests(unittest.TestCase):
    ENTRY = {"pid": 4321, "process": "sleep", "why": "a stand in"}

    def starts(self, entries, started, listed_at=None):
        with mock.patch.object(run_session, "process_started", return_value="%f" % started), \
                mock.patch.object(run_session.os_clock, "on_wall_by", lambda at, clock: at):
            return run_session.with_starts(entries, listed_at)

    def test_an_entry_whose_number_a_later_process_holds_is_dropped_and_never_given_its_start(self):
        self.assertEqual(self.starts([dict(self.ENTRY, seen=NOW)], NOW + 60), [])
        self.assertEqual(self.starts([dict(self.ENTRY)], NOW + 60, listed_at=NOW), [])

    def test_an_entry_still_the_process_first_seen_is_given_its_start(self):
        for entry, listed_at in ((dict(self.ENTRY, seen=NOW), None), (dict(self.ENTRY), NOW)):
            said = self.starts([entry], NOW - 60, listed_at)
            self.assertEqual([float(e["started"]) for e in said], [NOW - 60])

    def test_an_entry_is_not_given_a_start_that_cannot_be_compared(self):
        with mock.patch.object(run_session, "process_started", return_value="1.0"), \
                mock.patch.object(run_session.os_clock, "on_wall_by", side_effect=run_session.os_clock.Unread("no")):
            self.assertEqual(run_session.with_starts([dict(self.ENTRY, seen=NOW)]), [dict(self.ENTRY, seen=NOW)])


class CountedWaitsTests(unittest.TestCase):
    TIMEOUTS = {"stop_s": 100, "egress_s": 30}

    def reads_at_most(self, kill_only):
        reads, listed = [], []

        class Clock:
            now = 0.0

        def ps():
            reads.append(True)
            Clock.now += run_session.PS_MAX_S
            return set(range(1, 10 ** 4))

        def list_started(rdir, monitor):
            ps()
            pid = 1000 + len(listed)
            listed.append(pid)
            return {pid: "1.0"}, {pid: {"pid": pid, "process": "helper", "whose": "run"}}, [], None, None, []

        def nap(seconds):
            Clock.now += seconds

        rdir = "a run that is only counted"
        self.addCleanup(run_session.ALSO_ENDED.pop, rdir, None)
        with mock.patch.object(run_session, "list_started", list_started), \
                mock.patch.object(run_session, "running_pids", ps), \
                mock.patch.object(run_session, "process_started", return_value="1.0"), \
                mock.patch.object(run_session, "signal_started", return_value=True), \
                mock.patch.object(run_session, "nap", nap), \
                mock.patch.object(run_session.time, "monotonic", lambda: Clock.now):
            run_session.end_started(rdir, None, self.TIMEOUTS["stop_s"], kill_only=kill_only)
        self.assertEqual(len(listed), run_session.LIST_TURNS)
        return Clock.now

    def test_the_budget_for_listing_covers_a_stop_whose_every_ps_takes_its_longest(self):
        took = self.reads_at_most(False)
        self.assertGreaterEqual(run_session.listing_s(self.TIMEOUTS["stop_s"]), took)
        self.assertGreaterEqual(run_session.listing_s(0), self.reads_at_most(True))

    def test_what_a_stop_waits_for_counts_the_last_walk_and_the_listing(self):
        t = self.TIMEOUTS
        counted = (t["stop_s"] * 2 + run_session.LAST_WALK_WAIT_S + run_session.listing_s(t["stop_s"])
                   + run_session.egress.finish_budget_s(30))
        self.assertGreaterEqual(run_session.stop_wait_s(t), counted)
        self.assertGreaterEqual(run_session.stop_longest_s(t),
                                counted + t["stop_s"] * 2 + run_session.KILLED_WAIT_S + run_session.COLLECT_S)

    def test_a_cut_off_is_given_the_time_its_own_waits_can_take(self):
        given = []

        class Timer:
            def __init__(inner, limit_s, out):
                given.append(limit_s)

            def start(inner):
                pass

            def cancel(inner):
                pass

        with mock.patch.object(run_session.threading, "Timer", Timer), \
                mock.patch.object(run_session, "run_timeouts", return_value=self.TIMEOUTS), \
                mock.patch.object(run_session, "cut_off"), \
                mock.patch.object(run_session, "end_held", return_value=True), \
                mock.patch.object(run_session, "kill_started"):
            run_session.cut_off_and_leave("a run", "caller_gone", "a stand in", leave=lambda: None)
        self.assertGreaterEqual(given[0], self.TIMEOUTS["stop_s"] + run_session.LAST_WALK_WAIT_S
                                + run_session.KILLED_WAIT_S + run_session.listing_s(0))


if __name__ == "__main__":
    unittest.main()
