"""Tests for run_session.py that run in this process against stand ins: a stop that cannot finish and
is cut off, the test connections around a drive call, the run deadline's value, and the Screenshots
section. Built on run_fixture.py, whose header says how a run a test starts is made and how it always
ends.
"""

import ast
import contextlib
import errno
import fcntl
import io
import json
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import run_session  # noqa: E402
import verification as v  # noqa: E402
from run_fixture import (  # noqa: E402
    DISK_FULL, FAKE_SANDBOX, LAST_LIST, RECOVER_BY_RECEIPT, RECOVER_BY_RECEIPT_SAYS, RunFixture, git,
    wait_group_empty,
)
import children  # noqa: E402

# Fails this suite when a child it started, or a stand in serve carrying its mark, outlives it.
tearDownModule = children.end_of_suite


TIED_CHILD = ("import signal, sys\n"
              "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n"
              "print('up', flush=True)\n"
              "sys.stdin.read()\n")


def start_times_unread():
    """Why a process's start time cannot be read on this machine, found by reading this process's,
    or None where it can."""
    try:
        run_session.process_started(os.getpid())
    except (OSError, ValueError) as e:
        return "UNMEASURED, not passed: a start time cannot be read on this machine (%s)" % e
    return None


# A test that ends real processes by their pinned start time can measure that only where a start
# time is read (egress.process_started); elsewhere it reports unmeasured rather than failing.
NEEDS_START_TIMES = unittest.skipIf(start_times_unread() is not None, start_times_unread())
# A start time as a run's record keeps one, and another, for a process given the same number later.
RECORDED_START, STRANGER_START = "1767225600.000001", "1767226200.000002"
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
    """Stands in for the egress monitor: asked for its verdict, it would call the run clean, and
    asked what the run started that is still there, it lists nothing."""

    proc = None

    def __init__(self):
        self.asked = 0

    def finish(self):
        self.asked += 1
        return {"verdict": "clean", "why": "nothing outside the allowed hosts was reached", "monitor": "a stand in"}

    def look(self):
        pass

    def still_running(self):
        return []


class MonitorThatSawStarted(MonitorThatSaysClean):
    def __init__(self, *started, first=None):
        super().__init__()
        self.started, self.looked = started, 0
        self.first, self.firsts = first, {}

    def look(self):
        self.looked += 1

    def first_start(self, pid):
        if self.first is not None:
            return self.first
        if self.firsts.get(pid) is None:
            self.firsts[pid] = run_session.process_started(pid)
        return self.firsts[pid]

    def still_running(self):
        return [({"pid": p.pid, "name": "a stand in", "started": self.first_start(p.pid)}, "run")
                for p in self.started]


class MonitorThatSeesOneMoreLater(MonitorThatSawStarted):
    """Lists only the first of `started` when first asked and all of them from then on: the rest
    started while the stop was ending the first."""

    listed = 0

    def still_running(self):
        self.listed += 1
        return super().still_running()[:1 if self.listed == 1 else None]


class MonitorThatSeesANewOneAtEveryList(MonitorThatSawStarted):
    """Lists one more process each time it is asked, made by `start` and kept in `all`: a run that
    goes on starting processes while a stop ends them."""

    def __init__(self, start):
        super().__init__()
        self.start, self.all = start, []

    def still_running(self):
        self.all.append(self.start())
        self.started = tuple(self.all)
        return super().still_running()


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

    def __init__(self, *args, **kwargs):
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
        p = children.start(self, [sys.executable, "-c", program], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        # Runs before the stop children.start registered: a stand in ignores SIGTERM and ends when
        # its input does, so it goes at once rather than at the stop's SIGKILL.
        self.addCleanup(p.stdin.close)
        self.assertEqual(p.stdout.readline(), b"up\n", "the stand in process did not start")
        return p

    def rdir_on_disk(self):
        return os.path.join(self.home, "receipts", "20260101T000000Z-0000000-abcdef")

    def a_run_on_disk(self, stop_command=None, serve_command=None, recoverable=False, egress_method=None, **over):
        """A receipt folder and the run's own folder as a supervisor leaves them in the middle of a
        run. Returns the receipt folder's path. `egress_method` is the egress.method the run's copy
        of areas.json names; with none it names no method, as a copy from before the setting.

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
            json.dump({"commands": commands,
                       "egress": dict({"allow": []}, **({"method": egress_method} if egress_method else {})),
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
            stack.enter_context(mock.patch.dict(run_session.LINEAGES, clear=True))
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
        timeouts = {"stop_s": 100, "egress_s": 30}
        longest = (100  # the project's stop command
                   + 100 + run_session.KILLED_WAIT_S  # serve, asked to end and then killed
                   + 100 + 100  # serve's group, asked and then killed
                   # what the run started outside its groups: asked, then each list of it killed
                   + 100 + run_session.COLLECT_S * run_session.LIST_TURNS
                   + run_session.COLLECT_S  # serve, collected last
                   + run_session.egress.finish_budget_s(30))  # the monitor settling
        self.assertGreaterEqual(run_session.stop_longest_s(timeouts), longest)
        self.assertGreater(run_session.stop_longest_s(timeouts), run_session.stop_wait_s(timeouts))

    def test_a_stop_waits_for_a_supervisor_as_long_as_a_stop_that_has_to_kill_a_helper_can_take(self):
        # A helper that ignores being asked takes stop_s more of a stop that is working. `stop` says
        # supervisor-hung once its wait is over, so the wait covers that stop.
        timeouts = {"stop_s": 100, "egress_s": 30}
        working = (100  # the project's stop command
                   + 100  # serve and its group, which end when asked
                   + 100 + run_session.COLLECT_S * run_session.LIST_TURNS  # the helper: asked, then killed
                   + run_session.egress.finish_budget_s(30))  # the monitor settling
        self.assertGreaterEqual(run_session.stop_wait_s(timeouts), working)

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

    def test_a_stop_after_a_supervisor_killed_outright_signals_each_group_whose_leader_is_the_one_recorded(self):
        # The control. A supervisor killed outright never began to end its groups, so the file beside
        # the receipt is still there and `stop` ends each recorded group whose leader is the process
        # that started when the record says: SIGKILL to setup's, which the record names only while
        # setup runs, SIGTERM to serve's and the stream's, and SIGKILL to one that has not gone. The
        # signals are recorded here, not sent.
        setup, serve, stream = self.child(), self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=setup.pid, setup_started=RECORDED_START,
                                  serve_pid=serve.pid, serve_pgid=serve.pid, serve_started=RECORDED_START,
                                  egress_monitor_pgid=stream.pid, egress_monitor_started=RECORDED_START)
        answers = {setup.pid: [[]], serve.pid: [[serve.pid], [], []], stream.pid: [[]]}  # serve outlives the SIGTERM

        def members(pgid):
            left = answers[pgid]
            return left.pop(0) if len(left) > 1 else left[0]

        with self.no_signal_reaches(setup.pid, serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, wait_gone=lambda pgid, limit_s: not members(pgid),
                                                         live_members=members,
                                                         process_started=lambda pid: RECORDED_START)
        self.assertEqual(asked, [("group", setup.pid, "SIGKILL"), ("group", serve.pid, "SIGTERM"),
                                 ("group", serve.pid, "SIGKILL"), ("group", stream.pid, "SIGTERM")])
        self.assertIsNone(raised)
        self.assertEqual((rec["stopped_by"], rec["egress"]["verdict"]), ("recovered", "unmeasured"), rec)
        self.assertEqual(rec["stop_detail"], "the supervisor was gone without stopping serve")
        self.assertEqual(rec["serve_survivors"], [])

    def test_a_recovering_stop_signals_no_group_whose_number_another_process_has_now(self):
        # Each number in the record is held by a process that started at another time: a stranger
        # the system gave the number to once the run's own process had gone (claude-config#5491).
        setup, serve, stream = self.child(), self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=setup.pid, setup_started=RECORDED_START,
                                  serve_pid=serve.pid, serve_pgid=serve.pid, serve_started=RECORDED_START,
                                  egress_monitor_pgid=stream.pid, egress_monitor_started=RECORDED_START)
        with self.no_signal_reaches(setup.pid, serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, process_started=lambda pid: STRANGER_START)
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        self.assertIn("setup's process group (%s)" % setup.pid, rec["stop_detail"])
        self.assertIn("another program's", rec["stop_detail"])
        self.assert_says_serve_unconfirmed(raised, serve.pid)
        self.assertEqual([p.poll() for p in (setup, serve, stream)], [None, None, None])

    def assert_says_group_unconfirmed(self, raised, rec, named):
        """`stop` refused by name: a group it did not signal still has something in it."""
        self.assertIsNotNone(raised, "stop returned 0 for a run whose group it did not signal and may still run")
        problems = dict(raised.problems)
        self.assertIn("group-unconfirmed", problems, raised)
        self.assertEqual(raised.code, 8, raised)
        self.assertIn(named, problems["group-unconfirmed"])
        self.assertIn(named, rec["stop_detail"])

    def test_a_recovering_stop_exits_8_naming_a_setup_group_it_did_not_signal_that_still_has_a_member(self):
        # A supervisor killed in the middle of setup, before serve was recorded: setup's leader
        # has gone and a member of its group has not, so nothing pins the number and nothing is
        # signalled, and what is left may be setup's.
        setup = self.child()
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=setup.pid, setup_started=RECORDED_START)
        with self.no_signal_reaches(setup.pid) as asked:
            rec, raised = self.stop_from_another_process(
                rdir, process_started=lambda pid: None,
                live_members=lambda pgid: [setup.pid] if pgid == setup.pid else [])
        self.assertEqual(asked, [])
        self.assert_says_group_unconfirmed(raised, rec, "setup's process group (%s)" % setup.pid)

    def test_a_recovering_stop_exits_8_naming_an_older_harnesss_setup_group_that_is_still_there(self):
        setup = self.child()
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=setup.pid)
        with self.no_signal_reaches(setup.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(asked, [])
        self.assert_says_group_unconfirmed(raised, rec, "setup's process group (%s)" % setup.pid)

    def test_a_recovering_stop_exits_8_naming_an_older_harnesss_report_stream_that_is_still_there(self):
        # A stream from a harness that recorded no start time outlives its supervisor, on a run
        # with nothing served.
        stream = self.child()
        rdir = self.a_run_on_disk(recoverable=True, egress_monitor_pgid=stream.pid)
        with self.no_signal_reaches(stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(asked, [])
        self.assert_says_group_unconfirmed(raised, rec, "the report stream's process group (%s)" % stream.pid)

    def test_a_recovering_stop_returns_0_for_a_setup_group_it_did_not_signal_that_is_empty(self):
        # The control: nothing is in a group under the number, so nothing of setup can be running.
        nobody = 4194303
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=nobody)
        with self.no_signal_reaches(nobody) as asked:
            rec, raised = self.stop_from_another_process(rdir, live_members=lambda pgid: [])
        self.assertEqual(asked, [])
        self.assertIsNone(raised)
        self.assertIn("setup's process group (%s)" % nobody, rec["stop_detail"])

    def test_a_recovering_stop_exits_8_where_what_is_under_a_refused_number_cannot_be_read(self):
        setup = self.child()
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=setup.pid)

        def unreadable(pgid):
            raise v.VerificationError(("ps-failed", "ps could not list processes: a stand in"))

        with self.no_signal_reaches(setup.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, live_members=unreadable)
        self.assertEqual(asked, [])
        self.assert_says_group_unconfirmed(raised, rec, "setup's process group (%s)" % setup.pid)

    def test_a_recovering_stop_signals_no_group_of_a_record_that_holds_no_start_time(self):
        # A run started by a harness that recorded no start times: nothing pins its numbers, so
        # none is signaled, and each is named as left unsignaled.
        setup, serve, stream = self.child(), self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, setup_pgid=setup.pid, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  egress_monitor_pgid=stream.pid)
        with self.no_signal_reaches(setup.pid, serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assert_recovered_without_a_signal(rec, asked, serve, stream)
        self.assertIn("setup's process group (%s)" % setup.pid, rec["stop_detail"])
        self.assertIn("holds no start time", rec["stop_detail"])
        self.assert_says_serve_unconfirmed(raised, serve.pid)

    def test_a_recovering_stop_kills_what_is_left_of_serves_group_once_its_leader_has_gone(self):
        # Serve's leader ends on the SIGTERM and a member of its group does not. While the group has
        # a member its number cannot be handed to a new process, so the SIGKILL still goes to it.
        serve = self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  serve_started=RECORDED_START)
        leader = [RECORDED_START]  # there for the first signal, and gone after it
        emptied = [False, True]
        with self.no_signal_reaches(serve.pid) as asked:
            rec, raised = self.stop_from_another_process(
                rdir, process_started=lambda pid: (leader.pop(0) if leader else None) if pid == serve.pid else None,
                wait_gone=lambda pgid, limit_s: emptied.pop(0), live_members=lambda pgid: [])
        self.assertEqual(asked, [("group", serve.pid, "SIGTERM"), ("group", serve.pid, "SIGKILL")])
        self.assertIsNone(raised)
        self.assertEqual(rec["serve_survivors"], [])

    @contextlib.contextmanager
    def supervisors_lock_held(self, rdir):
        """The supervisor's lock held, as by a supervisor that is up or a `stop` recovering its run."""
        with open(run_session.kept(rdir, run_session.SUPERVISOR_LOCK), "a") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            yield

    def test_a_stop_signals_no_supervisor_whose_number_another_process_has_now(self):
        # A recovering `stop` holds the supervisor's lock after the supervisor is gone, and its
        # number can be a stranger's by the time a second `stop` asks.
        other = self.child()
        rdir = self.a_run_on_disk(supervisor_pid=other.pid, supervisor_started=RECORDED_START)
        with self.supervisors_lock_held(rdir), self.no_signal_reaches(other.pid) as asked, \
                mock.patch.object(run_session, "process_started", lambda pid: STRANGER_START):
            run_session.request_stop(rdir, "stop")
        self.assertEqual(asked, [])

    def test_a_stop_refuses_by_name_to_signal_a_supervisor_its_record_holds_no_start_time_for(self):
        other = self.child()
        rdir = self.a_run_on_disk(supervisor_pid=other.pid)
        with self.supervisors_lock_held(rdir), self.no_signal_reaches(other.pid) as asked, \
                self.assertRaises(v.VerificationError) as raised:
            run_session.request_stop(rdir, "stop")
        self.assertEqual(asked, [])
        self.assertEqual((raised.exception.problems[0][0], raised.exception.code), ("supervisor-unconfirmed", 8))
        self.assertIn(str(other.pid), str(raised.exception))
        self.assertIn("holds no start time", str(raised.exception))
        # A current run records none too when the supervisor's own start could not be read.
        self.assertIn("could not be read", str(raised.exception))

    def test_a_stop_signals_the_supervisor_that_started_when_the_record_says(self):
        # The control.
        other = self.child()
        rdir = self.a_run_on_disk(supervisor_pid=other.pid, supervisor_started=RECORDED_START)
        with self.supervisors_lock_held(rdir), self.no_signal_reaches(other.pid) as asked, \
                mock.patch.object(run_session, "process_started", lambda pid: RECORDED_START):
            run_session.request_stop(rdir, "stop")
        self.assertEqual(asked, [("process", other.pid, "SIGTERM")])

    def recover_stream(self, started):
        """A run whose supervisor was killed outright, recovered by a later `stop`, its stream's start
        recorded as `started`. Returns what was asked to be signalled and the receipt."""
        serve, stream = self.child(), self.child()
        rdir = self.a_run_on_disk(recoverable=True, serve_pid=serve.pid, serve_pgid=serve.pid,
                                  serve_started=run_session.process_started(serve.pid),
                                  egress_monitor_pgid=stream.pid, egress_monitor_started=started(stream))
        answers = {serve.pid: [[]], stream.pid: [[]]}
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, wait_gone=lambda pgid, limit_s: True,
                                                         live_members=lambda pgid: answers[pgid][0])
        self.assertIsNone(raised)
        return [a for a in asked if a[1] == stream.pid], stream.pid, rec

    @NEEDS_START_TIMES
    def test_a_recovering_stop_signals_no_report_stream_whose_number_another_process_has_now(self):
        # A receipt with egress_monitor_started is from a run whose stream ends with its supervisor
        # (egress.STREAM_WATCHER), so by
        # the time a later `stop` recovers the run its number is free, and on this Mac a free number
        # is handed out again within minutes. The process under it here started at another time.
        sent, _, rec = self.recover_stream(lambda stream: "1.000001")
        self.assertEqual(sent, [], "a recovering stop signalled a number the report stream no longer has")
        self.assertEqual((rec["stopped_by"], rec["egress"]["verdict"]), ("recovered", "unmeasured"), rec)

    @NEEDS_START_TIMES
    def test_a_recovering_stop_still_ends_a_report_stream_that_started_when_its_receipt_says(self):
        # The control: the stream outlived its supervisor after all, so its number is still its own.
        sent, pid, rec = self.recover_stream(lambda stream: run_session.process_started(stream.pid))
        self.assertEqual(sent, [("group", pid, "SIGTERM")])
        self.assertEqual(rec["stopped_by"], "recovered", rec)

    @NEEDS_START_TIMES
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

    def test_a_stop_signals_nothing_for_a_run_with_no_such_file_in_its_own_folder(self):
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
                                  serve_started=RECORDED_START, egress_monitor_pgid=stream.pid,
                                  egress_monitor_started=RECORDED_START)
        monitor, left = MonitorHoldingAStream(rdir, stream), []
        with self.removal_refused(), self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec = run_session.do_stop(rdir, "stop", proc=serve, monitor=monitor, leave=lambda: left.append(True))
        self.assertIsNone(rec, "a supervisor that left recorded something")
        self.assertEqual((left, monitor.asked), ([True], 0))
        self.assert_left_with_nothing_ended(rdir, asked, serve, stream)
        # The supervisor is gone as if it had been killed outright: its groups are alive under their
        # own numbers, and a later `stop` ends them by the receipt, each while its leader started
        # when the record says. Recorded here, not sent, with a stand in saying each group went.
        with self.no_signal_reaches(serve.pid, stream.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir, wait_gone=lambda pgid, limit_s: True,
                                                         live_members=lambda pgid: [],
                                                         process_started=lambda pid: RECORDED_START)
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

    def test_a_setup_whose_process_group_outlives_the_kill_is_not_read_as_one_that_ended_well(self):
        rdir = self.a_run_on_disk()
        doc = {"commands": {"setup": "true"}, "timeouts": {"setup_s": 30}}
        # As the system answers for a group whose members are not this user's to signal: nothing
        # was sent, and a member is still there.
        with mock.patch.object(run_session, "signal_group", return_value=False), \
                mock.patch.object(run_session, "live_members", return_value=[4242]), \
                mock.patch.object(run_session, "COLLECT_S", 0.2):
            why = run_session.run_setup(rdir, run_session.read_receipt(rdir), doc, None, lambda: False)
        self.assertIn("had not gone", str(why))
        rec = run_session.read_receipt(rdir)
        self.assertEqual((rec["setup_exit"], rec["setup_left"], rec["setup_pgid"]), (0, True, None), rec)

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

    def supervise_with(self, Monitor, Refusing=None, egress_method=None):
        """A whole supervisor in this process, over a serve that exits at once, with `Monitor` as its
        egress monitor. Returns what happened, in order: each start of a process, and whatever the
        monitor adds. `Refusing` stands in for the monitor of the method that refuses, and
        `egress_method` is the method the run's copy of areas.json names."""
        rdir = self.a_run_on_disk(serve_command="exit 0", egress_method=egress_method)
        order = Monitor.order = []
        if Refusing is not None:
            Refusing.order = order

        class Popen(subprocess.Popen):
            def __init__(inner, *args, **kwargs):
                order.append("a process started")
                super().__init__(*args, **kwargs)

        r, w = os.pipe()
        self.addCleanup(os.close, r)
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.getsignal(s))
        with mock.patch.object(run_session.egress, "Monitor", Monitor), \
                mock.patch.object(run_session.egress, "RefusingMonitor",
                                  Refusing or run_session.egress.RefusingMonitor), \
                mock.patch.object(subprocess, "Popen", Popen):
            self.assertEqual(run_session.supervise(rdir, -1, w), 0)
        return rdir, order

    # -- the project's egress.method chooses the monitor (claude-config#5393) --

    def monitor_made_for(self, egress_method):
        """A whole supervisor over a run whose copy of areas.json names `egress_method`. Returns
        each monitor it made, as (which stand in, the arguments it was made with), the order of
        what happened, and the receipt."""
        made = []

        class Measuring(MonitorThatCannotStart):
            def __init__(inner, *args, **kwargs):
                made.append(("the one that measures", args, kwargs))
                super().__init__()

        class Refusing(MonitorThatCannotStart):
            def __init__(inner, *args, **kwargs):
                made.append(("the one that refuses", args, kwargs))
                super().__init__()

        rdir, order = self.supervise_with(Measuring, Refusing, egress_method=egress_method)
        return made, order, self.on_disk(rdir)

    def assert_made_as_a_monitor_is(self, made, rec):
        """The run's folder and name, the app's hosts and the limit: what either monitor is made with."""
        _, args, kwargs = made
        self.assertEqual((args[0], args[1:], kwargs),
                         (self.rdir_on_disk(), (rec["receipt_id"], [], 1),
                          {"setup_allow": None, "mark": rec.get("run_mark")}))

    def test_a_project_that_says_refuse_is_run_by_the_refusing_monitor_and_no_other(self):
        made, _, rec = self.monitor_made_for("refuse")
        self.assertEqual([which for which, _, _ in made], ["the one that refuses"])
        self.assert_made_as_a_monitor_is(made[0], rec)

    def test_a_project_that_says_measure_is_run_by_the_measuring_monitor_and_no_other(self):
        made, _, rec = self.monitor_made_for("measure")
        self.assertEqual([which for which, _, _ in made], ["the one that measures"])
        self.assert_made_as_a_monitor_is(made[0], rec)

    def test_a_project_that_names_no_method_is_run_by_the_measuring_monitor(self):
        made, _, rec = self.monitor_made_for(None)
        self.assertEqual([which for which, _, _ in made], ["the one that measures"])
        self.assert_made_as_a_monitor_is(made[0], rec)

    def test_a_copy_of_areas_json_naming_a_method_that_is_no_method_runs_nothing_of_the_project(self):
        # `start` refuses such a file, so only a copy changed after it was written names one. No
        # monitor is made, and so nothing of the project is run under none.
        made, _, rec = self.monitor_made_for("block")
        self.assertEqual((made, rec["serve_pid"], self.stops_ran()), ([], None, 0))
        self.assertEqual(rec["stopped_by"], run_session.NOT_MEASURABLE, rec)
        self.assertIn("'block'", rec["stop_detail"])
        self.assertEqual(rec["egress"]["verdict"], "unmeasured")

    def assert_unmeasured_under(self, rec, method, monitor):
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["method"], rec["egress"]["monitor"]),
                         ("unmeasured", method, monitor))

    def test_a_stop_with_no_monitor_records_the_method_the_run_was_started_under(self):
        rdir = self.a_run_on_disk(egress={"verdict": "unmeasured", "why": run_session.EGRESS_WHY, "method": "refuse"})
        self.assert_unmeasured_under(run_session.do_stop(rdir, "stop"), "refuse", run_session.egress.REFUSING_MONITOR)

    def test_a_stop_of_a_run_started_before_runs_recorded_a_method_records_the_one_that_measures(self):
        rec = run_session.do_stop(self.a_run_on_disk(), "stop")
        self.assert_unmeasured_under(rec, "measure", run_session.egress.MONITOR)

    def test_a_cut_off_records_the_method_the_run_was_started_under(self):
        rdir = self.a_run_on_disk(egress={"verdict": "unmeasured", "why": run_session.EGRESS_WHY, "method": "refuse"})
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished")
        self.assert_unmeasured_under(rec, "refuse", run_session.egress.REFUSING_MONITOR)

    def test_a_cut_off_of_a_run_started_before_runs_recorded_a_method_records_the_one_that_measures(self):
        rec = run_session.cut_off(self.a_run_on_disk(), "caller_gone", "its caller was gone and the stop had not finished")
        self.assert_unmeasured_under(rec, "measure", run_session.egress.MONITOR)

    def test_what_a_monitor_says_of_its_method_is_what_the_receipt_keeps(self):
        class Monitor(MonitorThatSaysClean):
            def finish(inner):
                return dict(super().finish(), method="refuse")

        rec = run_session.do_stop(self.a_run_on_disk(), "stop", monitor=Monitor())
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["method"]), ("clean", "refuse"))

    def test_a_test_connection_is_made_right_before_serve_is_started_and_right_after(self):
        # The heartbeat makes one about every second, and serve's first connections can all fall
        # between two of them (claude-config#3576). Serve is the first process a supervisor starts.
        class Stream:
            pid, returncode = 4194303, 0  # a stream already collected: the stop has nothing of it to end

        class Monitor(MonitorThatSaysClean):
            proc, profile, ledger = Stream(), "/dev/null", "/the/macs/ledger/of/this/run"
            drive_profile = "/dev/null"  # a supervisor records the profile of drive calls too (claude-config#3319)
            sandbox = self.stand_in("sandbox-exec", FAKE_SANDBOX)

            def __init__(inner, *args, **kwargs):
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
        # A drive call takes its ledger from the monitor's own word in the run's folder, never from the
        # receipt, so the receipt carries no ledger for anything to read.
        self.assertNotIn("egress_ledger", rec)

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

            def __init__(inner, *args, **kwargs):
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

    # -- what a run started outside its process groups is ended with it (claude-config#5444) --
    # Each stand in for such a process is in a session of its own, as `child` makes it.

    @NEEDS_START_TIMES
    def test_a_stop_ends_what_the_run_started_outside_its_groups_and_the_record_names_each(self):
        deaf, obedient = self.child(), self.child("print('up', flush=True)\nimport sys\nsys.stdin.read()\n")
        rdir = self.a_run_on_disk()
        monitor = MonitorThatSawStarted(deaf, obedient)
        rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        self.assertEqual(rec, self.on_disk(rdir))
        # Both had gone by the time the stop returned: the one that ends when asked, and the one
        # that ignores being asked, which was killed.
        self.assertEqual((obedient.poll(), deaf.poll()), (-signal.SIGTERM, -signal.SIGKILL))
        self.assertEqual(rec["also_ended"], [{"pid": p.pid, "process": "a stand in", "whose": "run"}
                                             for p in (deaf, obedient)], rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)
        self.assertGreaterEqual(monitor.looked, 1, "the stop took no look at the whole process table before it ended"
                                " anything, so what serve started last could be tied to nothing")
        self.assertEqual((monitor.asked, rec["egress"]["verdict"]), (1, "clean"), rec["egress"])
        self.assertIsNone(self.stop_from_another_process(rdir)[1])

    @NEEDS_START_TIMES
    def test_a_process_started_while_the_stop_was_ending_the_others_is_ended_and_named_too(self):
        first, later = self.child(), self.child()
        rdir = self.a_run_on_disk()
        monitor = MonitorThatSeesOneMoreLater(first, later)
        rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        self.assertEqual((first.poll(), later.poll()), (-signal.SIGKILL, -signal.SIGKILL),
                         "a process first listed after the stop's first list outlived the stop")
        self.assertEqual([e["pid"] for e in rec["also_ended"]], [first.pid, later.pid], rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)
        # The last thing the stop did was a list with nothing new in it.
        self.assertEqual(monitor.listed, 3)
        self.assertEqual(rec["egress"]["verdict"], "clean", rec["egress"])

    @NEEDS_START_TIMES
    def test_a_run_that_starts_a_new_process_at_every_list_ends_the_stop_unlisted_and_never_clean(self):
        monitor = MonitorThatSeesANewOneAtEveryList(self.child)
        rdir = self.a_run_on_disk()
        rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        started = monitor.all
        # Each list is followed by a kill that is waited for, and no list is made after the last.
        self.assertEqual(len(started), run_session.LIST_TURNS)
        self.assertEqual([p.poll() for p in started], [-signal.SIGKILL] * len(started))
        self.assertIsNone(rec["left_running"], "a list that never came to an end was recorded as a whole one")
        self.assertIn("a stand in (process %d)" % started[-1].pid, rec["left_running_unread"])
        self.assertEqual([e["pid"] for e in rec["also_ended"]], [p.pid for p in started], rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIn("a stand in (process %d)" % started[-1].pid, rec["egress"]["why"])
        # Nothing is known to be left, so the stop says nothing more than the record does.
        self.assertIsNone(self.stop_from_another_process(rdir)[1])

    # A process the stop knows it left running stays named in left_running, and `stop` exits 8,
    # whatever stops the list being a whole one afterwards.

    def assert_the_stop_names_as_left_running(self, rdir, rec, *left):
        self.assertEqual([e["pid"] for e in rec["left_running"]], [p.pid for p in left], rec)
        self.assertEqual([p.poll() for p in left], [None] * len(left))
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        rec, raised = self.stop_from_another_process(rdir)
        self.assertIsNotNone(raised, "a stop that left a process running said nothing of it")
        self.assertEqual(([kind for kind, _ in raised.problems], raised.code), (["left-running"], 8))
        for p in left:
            self.assertIn("a stand in (process %d)" % p.pid, raised.problems[0][1])

    @NEEDS_START_TIMES
    def test_a_process_left_running_is_still_named_when_the_next_list_cannot_be_made(self):
        left = self.child()

        class MonitorThatListsOnce(MonitorThatSawStarted):
            listed = 0

            def still_running(inner):
                inner.listed += 1
                if inner.listed > 1:
                    raise run_session.egress.Unavailable("the process table could not be read: a stand in")
                return super().still_running()

        rdir = self.a_run_on_disk()
        with mock.patch.object(run_session, "signal_started", lambda pid, started, sig: True), \
                mock.patch.object(run_session, "COLLECT_S", 0.2):
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatListsOnce(left))
        self.assertIn("the process table could not be read: a stand in", rec["left_running_unread"])
        self.assert_the_stop_names_as_left_running(rdir, rec, left)

    @NEEDS_START_TIMES
    def test_processes_left_running_are_still_named_when_the_run_starts_a_new_one_at_every_list(self):
        monitor = MonitorThatSeesANewOneAtEveryList(self.child)
        rdir = self.a_run_on_disk()
        with mock.patch.object(run_session, "signal_started", lambda pid, started, sig: True), \
                mock.patch.object(run_session, "COLLECT_S", 0.2):
            rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        self.assertIn("still starting processes", rec["left_running_unread"])
        self.assert_the_stop_names_as_left_running(rdir, rec, *monitor.all)

    @NEEDS_START_TIMES
    def test_a_process_left_running_is_still_named_when_what_is_new_in_the_next_list_cannot_be_read(self):
        left, later = self.child(), self.child()
        really = run_session.still_there

        def still_there(pinned):
            if later.pid in pinned:
                raise OSError(errno.EAGAIN, "ps could not be started: a stand in")
            return really(pinned)

        rdir = self.a_run_on_disk()
        with mock.patch.object(run_session, "signal_started", lambda pid, started, sig: True), \
                mock.patch.object(run_session, "still_there", still_there), \
                mock.patch.object(run_session, "COLLECT_S", 0.2):
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSeesOneMoreLater(left, later))
        self.assertIn("ps could not be started: a stand in", rec["left_running_unread"])
        self.assert_the_stop_names_as_left_running(rdir, rec, left)

    @NEEDS_START_TIMES
    def test_a_cut_off_ends_what_was_started_while_it_was_killing_the_others_too(self):
        first, later = self.child(), self.child()
        rdir = self.a_run_on_disk()
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished",
                                  monitor=MonitorThatSeesOneMoreLater(first, later))
        self.assertEqual((first.poll(), later.poll()), (-signal.SIGKILL, -signal.SIGKILL))
        self.assertEqual([e["pid"] for e in rec["also_ended"]], [first.pid, later.pid], rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)

    @NEEDS_START_TIMES
    def test_a_process_the_run_started_that_could_not_be_ended_is_named_and_the_run_never_reads_clean(self):
        left = self.child()
        rdir = self.a_run_on_disk()
        monitor = MonitorThatSawStarted(left)
        # As for a process no signal ends: each one is sent, and it is still there.
        with mock.patch.object(run_session, "signal_started", lambda pid, started, sig: True), \
                mock.patch.object(run_session, "COLLECT_S", 0.2):
            rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        self.assertIsNone(left.poll(), "the stand in for a process that cannot be ended was ended")
        self.assertEqual([(e["pid"], e["process"], e["whose"]) for e in rec["left_running"]],
                         [(left.pid, "a stand in", "run")], rec)
        self.assertIn("had not gone", rec["left_running"][0]["why"])
        self.assertEqual(rec["also_ended"], [], rec)
        self.assertEqual(monitor.asked, 1, "the stop did not go on to settle the monitor")
        self.assertEqual((rec["egress"]["verdict"], rec["egress"].get("measured_to")), ("unmeasured", None),
                         rec["egress"])
        self.assertIn("a stand in (process %d)" % left.pid, rec["egress"]["why"])
        rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(([kind for kind, _ in raised.problems], raised.code), (["left-running"], 8))
        self.assertIn("a stand in (process %d)" % left.pid, raised.problems[0][1])

    def test_a_verdict_that_is_not_clean_stands_beside_a_process_left_running(self):
        # What the monitor saw is never downgraded by what the stop could not end.
        class MonitorThatSawSomething(MonitorThatSawStarted):
            def finish(self):
                return {"verdict": "not-clean", "why": "a stand in that saw a connection", "monitor": "a stand in"}

        left = self.child()
        rdir = self.a_run_on_disk()
        with mock.patch.object(run_session, "signal_started", lambda pid, started, sig: True), \
                mock.patch.object(run_session, "COLLECT_S", 0.2):
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSawSomething(left))
        self.assertEqual([e["pid"] for e in rec["left_running"]], [left.pid], rec)
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["why"]),
                         ("not-clean", "a stand in that saw a connection"), rec["egress"])

    def test_a_stop_that_could_not_list_what_the_run_started_says_so_and_never_records_clean(self):
        class MonitorThatCannotList(MonitorThatSaysClean):
            def still_running(self):
                raise run_session.egress.Unavailable("the process table could not be read: a stand in")

        rdir = self.a_run_on_disk()
        monitor = MonitorThatCannotList()
        rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        self.assertIsNone(rec["left_running"], "a list that could not be made was recorded as an empty one")
        self.assertIn("the process table could not be read: a stand in", rec["left_running_unread"])
        self.assertEqual((monitor.asked, rec["egress"]["verdict"]), (1, "unmeasured"), rec["egress"])
        self.assertIn("the process table could not be read: a stand in", rec["egress"]["why"])
        # Nothing is known to be left, so the stop says nothing more than the record does.
        self.assertIsNone(self.stop_from_another_process(rdir)[1])

    @NEEDS_START_TIMES
    def test_a_number_that_another_process_has_by_now_is_not_signalled(self):
        stranger = self.child()
        rdir = self.a_run_on_disk()
        an_hour_before = "%d.%06d" % (int(float(run_session.process_started(stranger.pid))) - 3600, 0)
        monitor = MonitorThatSawStarted(stranger, first=an_hour_before)
        with self.no_signal_reaches(stranger.pid) as asked:
            rec = run_session.do_stop(rdir, "stop", monitor=monitor)
        self.assertEqual(asked, [], "a number was signalled that nothing pinned to a process of the run")
        self.assertEqual((rec["also_ended"], rec["left_running"], rec["left_running_unread"]), ([], [], None), rec)
        self.assertEqual(rec["egress"]["verdict"], "clean", rec["egress"])

    @NEEDS_START_TIMES
    def test_a_process_is_signalled_only_while_it_is_the_one_that_started_when_it_was_pinned(self):
        one = self.child()
        started = run_session.process_started(one.pid)
        earlier = "%d.%06d" % (int(float(started)) - 60, 0)
        self.assertFalse(run_session.signal_started(one.pid, earlier, signal.SIGKILL))
        self.assertIsNone(one.poll(), "a process was signalled through a number pinned to another")
        self.assertTrue(run_session.signal_started(one.pid, started, signal.SIGKILL))
        self.assertEqual(one.wait(timeout=IN_PROCESS_LIMIT_S), -signal.SIGKILL)

    @NEEDS_START_TIMES
    def test_a_process_that_exited_and_that_nobody_has_collected_is_not_one_left_running(self):
        gone = self.child()
        os.kill(gone.pid, signal.SIGKILL)  # this process's own child, not collected here
        self.assertTrue(run_session.exited(gone, IN_PROCESS_LIMIT_S))
        rdir = self.a_run_on_disk()
        rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSawStarted(gone))
        self.assertEqual((rec["also_ended"], rec["left_running"], rec["left_running_unread"]), ([], [], None), rec)

    @NEEDS_START_TIMES
    def test_a_cut_off_ends_what_the_run_started_outside_its_groups_too(self):
        serve, helper = self.child(), self.child()
        rdir = self.a_run_on_disk(serve_pid=serve.pid, serve_pgid=serve.pid)
        rec = run_session.cut_off(rdir, "caller_gone", "its caller was gone and the stop had not finished",
                                  proc=serve, monitor=MonitorThatSawStarted(helper))
        self.assertEqual(rec, self.on_disk(rdir))
        self.assertEqual(helper.poll(), -signal.SIGKILL, "a process the run started outlived the cut off")
        self.assertEqual([e["pid"] for e in rec["also_ended"]], [helper.pid], rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)

    @NEEDS_START_TIMES
    def test_a_cut_off_at_its_limit_still_ends_what_the_run_started_before_it_leaves(self):
        helper = self.child()
        rdir = self.a_run_on_disk()
        stuck, left = threading.Event(), threading.Event()
        self.addCleanup(stuck.set)
        # A cut off that hangs before it has ended anything, so only the limit's way out is left.
        with mock.patch.object(run_session, "cut_off", lambda *args, **kwargs: stuck.wait(IN_PROCESS_LIMIT_S)):
            cut = threading.Thread(target=run_session.cut_off_and_leave, daemon=True,
                                   args=(rdir, "caller_gone", "its caller was gone"),
                                   kwargs={"monitor": MonitorThatSawStarted(helper), "limit_s": 0.05,
                                           "leave": left.set})
            cut.start()
            self.assertTrue(left.wait(IN_PROCESS_LIMIT_S), "the cut off never left though its limit had passed")
            self.assertEqual(helper.wait(timeout=IN_PROCESS_LIMIT_S), -signal.SIGKILL)
            stuck.set()
            cut.join(IN_PROCESS_LIMIT_S)
        self.assertFalse(cut.is_alive())

    def test_a_stop_by_a_later_process_says_that_nothing_listed_what_the_run_started(self):
        # The supervisor was killed outright, and what watched the process table went with it.
        rdir = self.a_run_on_disk(recoverable=True)
        rec, raised = self.stop_from_another_process(rdir)
        self.assertIsNone(raised)
        self.assertEqual(rec["stopped_by"], "recovered", rec)
        self.assertIsNone(rec["left_running"], "a list nothing made was recorded as an empty one")
        self.assertIn("supervisor", rec["left_running_unread"])
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])

    def last_list(self, rdir, *entries, why=None):
        with open(run_session.kept(rdir, LAST_LIST), "w") as f:
            json.dump({"at": "2026-12-21T12:00:00Z", "why": why, "processes": None if why else [
                {"pid": p.pid, "process": "a stand in", "whose": whose, "started": started}
                for p, whose, started in entries]}, f)

    @NEEDS_START_TIMES
    def test_a_stop_by_a_later_process_ends_what_the_supervisors_last_list_named_and_names_each(self):
        deaf, obedient = self.child(), self.child("print('up', flush=True)\nimport sys\nsys.stdin.read()\n")
        rdir = self.a_run_on_disk(recoverable=True)
        self.last_list(rdir, (deaf, "run", run_session.process_started(deaf.pid)),
                       (obedient, "command", run_session.process_started(obedient.pid)))
        rec, raised = self.stop_from_another_process(rdir)
        self.assertIsNone(raised)
        self.assertEqual((obedient.poll(), deaf.poll()), (-signal.SIGTERM, -signal.SIGKILL))
        self.assertEqual(rec["stopped_by"], "recovered", rec)
        self.assertEqual(rec["also_ended"], [{"pid": deaf.pid, "process": "a stand in", "whose": "run"},
                                             {"pid": obedient.pid, "process": "a stand in", "whose": "command"}], rec)
        self.assertIsNone(rec["left_running"], "a list the supervisor made before it was gone was recorded as whole")
        self.assertIn("2026-12-21T12:00:00Z", rec["left_running_unread"])
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])

    @NEEDS_START_TIMES
    def test_a_stop_after_a_supervisor_that_had_begun_to_end_its_groups_still_ends_what_its_last_list_named(self):
        helper = self.child()
        rdir = self.a_run_on_disk()
        self.last_list(rdir, (helper, "run", run_session.process_started(helper.pid)))
        rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(helper.wait(timeout=30), -signal.SIGKILL)
        self.assertEqual(rec["also_ended"], [{"pid": helper.pid, "process": "a stand in", "whose": "run"}], rec)

    @NEEDS_START_TIMES
    def test_a_number_the_last_list_named_that_another_process_holds_now_is_not_signalled(self):
        helper = self.child()
        rdir = self.a_run_on_disk(recoverable=True)
        self.last_list(rdir, (helper, "run", STRANGER_START))
        with self.no_signal_reaches(helper.pid) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(asked, [])
        self.assertIsNone(helper.poll())
        self.assertEqual(rec["also_ended"], [], rec)
        self.assertIn("2026-12-21T12:00:00Z", rec["left_running_unread"])

    def test_a_stop_by_a_later_process_says_why_the_supervisor_could_not_list_what_the_run_started(self):
        rdir = self.a_run_on_disk(recoverable=True)
        self.last_list(rdir, why="the process table could not be read: a stand in")
        rec, raised = self.stop_from_another_process(rdir)
        self.assertIsNone(rec["left_running"], rec)
        self.assertIn("the process table could not be read: a stand in", rec["left_running_unread"])

    def unreadable_last_list(self, said):
        rdir = self.a_run_on_disk(recoverable=True)
        with open(run_session.kept(rdir, LAST_LIST), "w") as f:
            f.write(said)
        with self.no_signal_reaches(1, os.getpid()) as asked:
            rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(asked, [])
        self.assertIsNone(rec["left_running"], rec)
        self.assertIn(LAST_LIST, rec["left_running_unread"])

    def test_a_last_list_that_is_not_whole_ends_nothing_and_says_so(self):
        self.unreadable_last_list('{"processes": [{"pid": "1"}]')

    @NEEDS_START_TIMES
    def test_a_last_list_naming_launchd_ends_nothing_and_says_so(self):
        self.unreadable_last_list(json.dumps({"at": "2026-12-21T12:00:00Z", "why": None, "processes": [
            {"pid": 1, "process": "launchd", "whose": "run", "started": run_session.process_started(1)}]}))

    @NEEDS_START_TIMES
    def test_a_last_list_naming_a_part_no_run_has_ends_nothing_and_says_so(self):
        self.unreadable_last_list(json.dumps({"at": "2026-12-21T12:00:00Z", "why": None, "processes": [
            {"pid": os.getpid(), "process": "a stand in", "whose": "serve",
             "started": run_session.process_started(os.getpid())}]}))

    def test_a_later_list_that_cannot_be_made_keeps_the_last_good_one_and_says_so(self):
        rdir = self.a_run_on_disk(recoverable=True)
        me = os.getpid()
        seen = {"pid": me, "name": "a stand in", "started": run_session.process_started(me)}

        class Monitor:
            lists = [[(seen, "run")], run_session.egress.Unavailable("the process table could not be read: a stand in")]

            def still_running(inner):
                said = inner.lists.pop(0) if len(inner.lists) > 1 else inner.lists[0]
                if isinstance(said, Exception):
                    raise said
                return said

        class Done:
            turns = [False, False, False, True]

            def wait(inner, limit_s):
                return inner.turns.pop(0)

        with mock.patch.object(run_session, "say"):
            run_session.keep_list(rdir, Monitor(), Done())
        last = run_session.LastList(rdir)
        self.assertEqual([(rec["pid"], whose) for rec, whose in last.still_running()], [(me, "run")])
        self.assertIn("the process table could not be read: a stand in", last.partial)

    @NEEDS_START_TIMES
    def test_the_list_a_supervisor_keeps_carries_what_it_could_not_read_the_mark_of(self):
        rdir = self.a_run_on_disk(recoverable=True)
        unread = [{"pid": os.getpid(), "process": "sleep", "why": run_session.egress.MARK_HIDDEN_WHY}]

        class Monitor:
            def still_running(inner):
                inner.mark_unread = unread
                return []

        class Done:
            turns = [False, True]

            def wait(inner, limit_s):
                return inner.turns.pop(0)

        run_session.keep_list(rdir, Monitor(), Done())
        last = run_session.LastList(rdir)
        self.assertEqual(last.still_running(), [])
        self.assertEqual(last.mark_unread, [dict(unread[0], started=run_session.process_started(os.getpid()))])

    def test_a_stop_names_what_the_run_could_not_read_the_mark_of_and_leaves_it_running(self):
        unread = [{"pid": 4321, "process": "sleep", "why": run_session.egress.MARK_HIDDEN_WHY}]

        class MonitorThatCouldNotReadOne(MonitorThatSaysClean):
            def still_running(inner):
                inner.mark_unread = unread
                return []

        rdir = self.a_run_on_disk()
        with self.no_signal_reaches(4321) as asked:
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatCouldNotReadOne())
        self.assertEqual(asked, [])
        self.assertEqual(rec["mark_unread"], unread, rec)
        self.assertEqual(rec["egress"]["verdict"], "clean", rec["egress"])

    def lineage_on_disk(self, rdir, *entries):
        with open(run_session.kept(rdir, run_session.LINEAGE), "w") as f:
            json.dump({"members": [{"pid": p.pid, "process": "a stand in", "whose": whose, "started": started}
                                   for p, whose, started in entries], "unread": [], "at": None, "later": None}, f)

    @NEEDS_START_TIMES
    def test_a_stop_ends_what_the_record_of_parents_tied_once_the_monitor_no_longer_lists_it(self):
        helper = self.child()
        rdir = self.a_run_on_disk()
        self.lineage_on_disk(rdir, (helper, "run", run_session.process_started(helper.pid)))
        with mock.patch.dict(run_session.LINEAGES, clear=True):
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSaysClean())
        self.assertEqual(helper.wait(timeout=30), -signal.SIGKILL)
        self.assertEqual(rec["also_ended"], [{"pid": helper.pid, "process": "a stand in", "whose": "run"}], rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)

    @NEEDS_START_TIMES
    def test_a_stop_ends_what_a_listed_process_started_though_the_monitor_does_not_list_it(self):
        parent = self.child("import subprocess, sys\n"
                            "c = subprocess.Popen([sys.executable, '-c', 'import sys\\nsys.stdin.read()'],"
                            " stdin=subprocess.PIPE)\n"
                            "print('up', flush=True)\n"
                            "print(c.pid, flush=True)\n"
                            "sys.stdin.read()\n")
        grandchild = int(parent.stdout.readline())
        rdir = self.a_run_on_disk()
        with mock.patch.dict(run_session.LINEAGES, clear=True):
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSawStarted(parent))
        self.assertEqual(sorted(e["pid"] for e in rec["also_ended"]), sorted([parent.pid, grandchild]), rec)

    @NEEDS_START_TIMES
    def test_a_number_the_record_of_parents_named_that_another_process_holds_now_is_not_signalled(self):
        helper = self.child()
        rdir = self.a_run_on_disk()
        self.lineage_on_disk(rdir, (helper, "run", STRANGER_START))
        with mock.patch.dict(run_session.LINEAGES, clear=True), self.no_signal_reaches(helper.pid) as asked:
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatSaysClean())
        self.assertEqual(asked, [])
        self.assertIsNone(helper.poll())
        self.assertEqual(rec["also_ended"], [], rec)

    @NEEDS_START_TIMES
    def test_a_stop_by_a_later_process_ends_what_the_record_of_parents_tied(self):
        helper = self.child()
        rdir = self.a_run_on_disk(recoverable=True)
        self.lineage_on_disk(rdir, (helper, "setup", run_session.process_started(helper.pid)))
        rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(helper.wait(timeout=30), -signal.SIGKILL)
        self.assertEqual(rec["also_ended"], [{"pid": helper.pid, "process": "a stand in", "whose": "setup"}], rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])

    @NEEDS_START_TIMES
    def test_what_the_projects_stop_command_starts_in_a_stop_after_the_supervisor_is_ended_and_recorded(self):
        said = os.path.join(self.fake, "helper-pid")
        record = run_session.kept(self.rdir_on_disk(), run_session.LINEAGE)
        program = ("import json, os, subprocess, sys, time\n"
                   "h = subprocess.Popen([sys.executable, '-c', 'import time\\nwhile True: time.sleep(5)'],"
                   " start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,"
                   " stderr=subprocess.DEVNULL, close_fds=True)\n"
                   "open(sys.argv[1], 'w').write(str(h.pid))\n"
                   "end = time.monotonic() + 60\n"
                   "while time.monotonic() < end:\n"
                   "    try:\n"
                   "        if h.pid in [m['pid'] for m in json.load(open(sys.argv[2]))['members']]:\n"
                   "            break\n"
                   "    except (OSError, ValueError, KeyError, TypeError):\n"
                   "        pass\n"
                   "    time.sleep(0.02)\n")
        script = os.path.join(self.fake, "stop-starts-a-helper.py")
        with open(script, "w") as f:
            f.write(program)
        rdir = self.a_run_on_disk(stop_command="%s %s %s %s" % (sys.executable, script, said, record),
                                  recoverable=True)
        with mock.patch.object(run_session, "COMMAND_WALK_S", 0.05):
            rec, raised = self.stop_from_another_process(rdir)
        with open(said) as f:
            pid = int(f.read())
        started = run_session.process_started(pid)
        if started is not None:
            self.addCleanup(run_session.signal_started, pid, started, signal.SIGKILL)
        self.assertEqual(rec["stop_command_exit"], 0, rec)
        self.assertIsNone(run_session.process_started(pid), "what the project's stop command started outlived the stop")
        self.assertIn((pid, "command"), [(e["pid"], e["whose"]) for e in rec["also_ended"]], rec)

    def child_gone(self):
        p = self.child()
        p.stdin.close()
        p.wait(timeout=30)
        return p

    @NEEDS_START_TIMES
    def test_a_stop_by_a_later_process_names_only_what_it_could_not_read_the_mark_of_that_is_still_there(self):
        there, gone, stranger, unpinned = self.child(), self.child_gone(), self.child(), self.child_gone()
        rdir = self.a_run_on_disk(recoverable=True)
        unread = [{"pid": p.pid, "process": "sleep", "why": run_session.egress.MARK_HIDDEN_WHY, "started": started}
                  for p, started in ((there, run_session.process_started(there.pid)), (gone, RECORDED_START),
                                     (stranger, STRANGER_START))]
        unread.append({"pid": unpinned.pid, "process": "sleep", "why": run_session.NO_START % "a stand in"})
        with open(run_session.kept(rdir, LAST_LIST), "w") as f:
            json.dump({"at": "2026-12-21T12:00:00Z", "why": None, "processes": [], "mark_unread": unread}, f)
        rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual(rec["mark_unread"], unread[:1], rec)

    def test_the_list_a_supervisor_keeps_names_what_it_could_not_pin_for_a_later_stop(self):
        rdir = self.a_run_on_disk(recoverable=True)
        me = os.getpid()
        seen = {"pid": me, "name": "a stand in", "seen": time.time()}

        class Monitor:
            def still_running(inner):
                inner.mark_unread = []
                return [(seen, "run")]

        class Done:
            turns = [False, True]

            def wait(inner, limit_s):
                return inner.turns.pop(0)

        def unreadable(pid):
            raise OSError("sysctl said no")

        with mock.patch.object(run_session, "process_started", unreadable), \
                mock.patch.dict(run_session.LINEAGES, clear=True):
            run_session.keep_list(rdir, Monitor(), Done())
        rec, raised = self.stop_from_another_process(rdir)
        self.assertEqual([e["pid"] for e in rec["mark_unread"]], [me], rec)
        self.assertIn("sysctl said no", rec["mark_unread"][0]["why"])
        self.assertEqual(rec["also_ended"], [], rec)

    def a_stop_whose_own_listing_fails(self, *tied):
        stale = [{"pid": 4321, "process": "sleep", "why": run_session.egress.MARK_HIDDEN_WHY}]

        class MonitorThatCannotList(MonitorThatSaysClean):
            mark_unread = stale

            def still_running(inner):
                raise run_session.egress.Unavailable("the process table could not be read: a stand in")

        rdir = self.a_run_on_disk()
        self.lineage_on_disk(rdir, *tied)
        with mock.patch.dict(run_session.LINEAGES, clear=True):
            rec = run_session.do_stop(rdir, "stop", monitor=MonitorThatCannotList())
        self.assertIsNone(rec["mark_unread"], rec)
        self.assertIn("a stand in", rec["left_running_unread"])
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        return rec

    def test_a_stop_whose_own_listing_fails_records_no_earlier_mark_unread_as_measured(self):
        self.a_stop_whose_own_listing_fails()

    @NEEDS_START_TIMES
    def test_a_stop_whose_own_listing_fails_still_ends_what_the_record_of_parents_tied_and_says_so(self):
        helper = self.child()
        rec = self.a_stop_whose_own_listing_fails((helper, "run", run_session.process_started(helper.pid)))
        self.assertEqual(helper.wait(timeout=30), -signal.SIGKILL)
        self.assertEqual([e["pid"] for e in rec["also_ended"]], [helper.pid], rec)

    def setup_never_recorded(self, once_started=lambda pid: None, as_it_is_cut_off=lambda pid: None,
                             once_cut_off=lambda child: None):
        rdir = self.a_run_on_disk()
        ran = os.path.join(self.fake, "setup-ran")
        doc = {"commands": {"setup": 'echo ran > "%s"' % ran}, "timeouts": {"setup_s": 30}}
        held, really = [], run_session.update_receipt

        class Monitor(MonitorThatSaysClean):
            sandbox, setup_profile = self.stand_in("sandbox-exec", FAKE_SANDBOX), "/dev/null"

            def beat_now(inner):
                pass

            def setup_started(inner, pid):
                once_started(pid)

            def setup_ended(inner, why):
                pass

        def killed_before_the_record(rdir, first=False, **fields):
            if "setup_pid" in fields:
                raise OSError(errno.EIO, "the supervisor was killed here")
            return really(rdir, first, **fields)

        def signals_nothing(child, sig):
            held.append(child)
            self.addCleanup(child.wait)
            self.addCleanup(child.kill)
            as_it_is_cut_off(child.pid)
            return True

        with mock.patch.object(run_session, "update_receipt", killed_before_the_record), \
                mock.patch.object(run_session, "signal_own", signals_nothing), \
                self.assertRaises(OSError):
            run_session.run_setup(rdir, run_session.read_receipt(rdir), doc, Monitor(), lambda: False)
        once_cut_off(held[0])
        code = held[0].wait(timeout=IN_PROCESS_LIMIT_S)
        self.assertFalse(os.path.exists(ran), "setup ran its command though nothing recorded it")
        self.assertEqual(code, 125)

    def test_setup_does_not_run_its_command_when_the_supervisor_never_recorded_it(self):
        exit_seen = run_session.exit_seen_waitid if hasattr(os, "waitid") else run_session.exit_seen_ps

        def has_exited(pid):
            self.assertTrue(exit_seen(pid, IN_PROCESS_LIMIT_S), "setup had not exited as its supervisor was cut off")

        self.setup_never_recorded(as_it_is_cut_off=has_exited)

    def test_setup_that_outlives_the_supervisor_that_never_recorded_it_does_not_run_its_command(self):
        def pause(pid):
            os.kill(pid, signal.SIGSTOP)
            _, status = os.waitpid(pid, os.WUNTRACED)
            self.assertTrue(os.WIFSTOPPED(status), "setup ended before it could be paused")

        def still_there(child):
            self.assertIsNone(child.poll(), "setup ended before its supervisor was cut off")
            child.send_signal(signal.SIGCONT)

        self.setup_never_recorded(once_started=pause, once_cut_off=still_there)

    def test_setup_does_not_run_its_command_when_the_record_of_parents_could_not_name_it(self):
        rdir = self.a_run_on_disk()
        ran = os.path.join(self.fake, "setup-ran")
        doc = {"commands": {"setup": 'echo ran > "%s"' % ran}, "timeouts": {"setup_s": 30}}
        with mock.patch.object(run_session, "tie_root", return_value=False):
            why = run_session.run_setup(rdir, run_session.read_receipt(rdir), doc, None, lambda: False)
        self.assertFalse(os.path.exists(ran), "setup ran its command though the record of parents did not name it")
        self.assertIn("could not name it", str(why))

    @NEEDS_START_TIMES
    def test_a_cut_off_kills_what_the_monitor_listed_before_it_waits_on_the_record_of_parents(self):
        helper = self.child()
        rdir = self.a_run_on_disk()
        listing, release = threading.Event(), threading.Event()
        self.addCleanup(release.set)

        def hangs():
            listing.set()
            release.wait(60)
            return run_session.parent_table()

        lineage = run_session.Lineage(rdir, table=hangs)
        monitor = MonitorThatSawStarted(helper)
        with mock.patch.dict(run_session.LINEAGES, {rdir: lineage}):
            cut = threading.Thread(target=run_session.kill_started, args=(monitor, rdir), daemon=True)
            cut.start()
            self.assertTrue(listing.wait(30))
            try:
                code = helper.wait(timeout=30)
            except subprocess.TimeoutExpired:
                code = None
            release.set()
            cut.join(30)
        self.assertEqual(code, -signal.SIGKILL, "the cut off waited on the record of parents before killing")

    @NEEDS_START_TIMES
    def test_a_recovered_stop_names_both_the_old_list_and_a_record_of_parents_it_could_not_read(self):
        helper = self.child()
        rdir = self.a_run_on_disk(recoverable=True)
        self.last_list(rdir, (helper, "run", run_session.process_started(helper.pid)))
        with open(run_session.kept(rdir, run_session.LINEAGE), "w") as f:
            f.write('{"members": [{"pid": 3')
        rec, raised = self.stop_from_another_process(rdir)
        self.assertIn("2026-12-21T12:00:00Z", rec["left_running_unread"])
        self.assertIn(run_session.LINEAGE, rec["left_running_unread"])

    def test_a_look_at_the_whole_process_table_is_taken_before_setups_group_is_ended(self):
        # What setup started is tied to it by its parent, and what is first seen once its parent
        # was killed has launchd for one.
        rdir = self.a_run_on_disk()
        doc = {"commands": {"setup": "true"}, "timeouts": {"setup_s": 30}}
        order, really = [], run_session.signal_own

        class Monitor(MonitorThatSaysClean):
            sandbox, setup_profile = self.stand_in("sandbox-exec", FAKE_SANDBOX), "/dev/null"

            def beat_now(inner):
                pass

            def setup_started(inner, pid):
                pass

            def setup_ended(inner, why):
                pass

            def look(inner):
                order.append("a look")

        def signal_own(child, sig):
            order.append("its group ended")
            return really(child, sig)

        with mock.patch.object(run_session, "signal_own", signal_own):
            why = run_session.run_setup(rdir, run_session.read_receipt(rdir), doc, Monitor(), lambda: False)
        self.assertIsNone(why)
        self.assertEqual(order, ["a look", "its group ended"])


SCRIPTS = os.path.dirname(os.path.abspath(__file__))
# Every function in this folder's scripts that may send a signal itself, how many signal sites it
# holds, and why the number it signals is one nothing else can hold (claude-config#5491). A signal
# to a number read from a run's record, or from the monitor's record of the process table, goes
# through run_session.signal_pinned, signal_started or end_pinned_group, which send nothing unless
# the process under the number started when the record says.
MAY_SIGNAL = {
    ("run_session.py", "signal_group"): (1, "the primitive, called only by the functions below"),
    ("run_session.py", "signal_pinned"): (2, "the shared check: sends only after why_unpinned says nothing against it"),
    ("run_session.py", "end_pinned_group"): (1, "the shared check's SIGKILL, right after the pinned group was seen"
                                                " with a member, so its number cannot have been handed on"),
    ("run_session.py", "signal_own"): (1, "a child this process holds uncollected, which pins its number"),
    ("run_session.py", "leave_now"): (1, "this process's own group"),
    ("run_session.py", "wake_main"): (1, "this process's own main thread"),
    ("egress.py", "Monitor._end_beat_program"): (1, "the monitor's own child, after a timed out wait on it"),
    ("egress.py", "Monitor.stop_stream"): (2, "the monitor's own child, after a poll or a timed out wait on it"),
    ("pinned.py", "hand_off"): (1, "this process itself"),
    ("kernel_log_measure.py", "Stream.stop"): (1, "the measuring tool's own child, after a timed out wait on it"),
    ("shoot_native.py", "_group_alive"): (1, "signal 0, which sends nothing, to its own child's group"),
    ("shoot_native.py", "_stop_group"): (1, "its own child's group, read from no record"),
    ("children.py", "signal_group"): (1, "a test helper's primitive, for children a test holds"),
    ("children.py", "_on_signal"): (1, "this process itself"),
    ("children.py", "Registry.signal"): (2, "a child a test holds unreaped"),
    ("children.py", "Registry.stop_pids.send"): (1, "a test run's own leftovers, found by its own mark"),
}
SIGNALS = ("kill", "killpg")


def signal_sites(source, name):
    """(file, function, line) of each place in `source` that sends a signal or can be made to:
    a call of os.kill or os.killpg, any other use of them (an alias such as `k = os.killpg`, or
    getattr(os, "kill")), kill or killpg imported from os under any name, a call of anything named
    pthread_kill, and a call of any function named signal_group. `function` is dotted through the
    classes and functions it is in, or <module>.

    What this cannot see: a signal sent through a callable that reached the code by another way
    (an argument, an attribute of some other object), a `kill` command run as a program, a
    subprocess.Popen's own send_signal, kill or terminate, which act on a child object the code
    holds and not on a recorded number, and a program kept as text and run as a process of its own."""
    found = []

    def walk(node, where):
        for child in ast.iter_child_nodes(node):
            inner = where
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                inner = child.name if where == "<module>" else where + "." + child.name
            if isinstance(child, ast.Call):
                f = child.func
                called = f.attr if isinstance(f, ast.Attribute) else getattr(f, "id", None)
                bare = isinstance(f, ast.Name) and called in SIGNALS
                if bare or called in ("signal_group", "pthread_kill"):
                    found.append((name, where, child.lineno))
                elif (isinstance(f, ast.Name) and f.id == "getattr" and len(child.args) >= 2
                      and isinstance(child.args[0], ast.Name) and child.args[0].id == "os"
                      and isinstance(child.args[1], ast.Constant) and child.args[1].value in SIGNALS):
                    found.append((name, where, child.lineno))
            elif (isinstance(child, ast.Attribute) and child.attr in SIGNALS and isinstance(child.value, ast.Name)
                  and child.value.id == "os"):
                found.append((name, where, child.lineno))  # a call of it, or an alias made of it
            elif isinstance(child, ast.ImportFrom) and child.module == "os" and any(
                    a.name in SIGNALS or a.name == "*" for a in child.names):
                found.append((name, where, child.lineno))
            walk(child, inner)

    walk(ast.parse(source), "<module>")
    return found


def unlisted_signals(sources):
    """Each place in `sources`, a text by file name, that signals from a function MAY_SIGNAL does
    not name, or from one that holds more signal sites than MAY_SIGNAL allows it."""
    said = []
    for name, text in sorted(sources.items()):
        by_function = {}
        for _, where, line in signal_sites(text, name):
            by_function.setdefault(where, []).append(line)
        for where, lines in sorted(by_function.items(), key=lambda item: item[1][0]):
            allowed = MAY_SIGNAL.get((name, where), (0, None))[0]
            if len(lines) > allowed:
                said.append("%s:%s, in %s" % (name, ",".join(map(str, lines)), where))
    return said


class SignalScanTests(unittest.TestCase):
    """No new signal in these scripts skips the start time check (claude-config#5491)."""

    def scripts(self):
        sources = {}
        for name in sorted(os.listdir(SCRIPTS)):
            if name.endswith(".py") and not name.startswith("test_"):
                with open(os.path.join(SCRIPTS, name)) as f:
                    sources[name] = f.read()
        return sources

    def test_every_signal_in_the_scripts_is_sent_from_a_function_listed_with_its_reason(self):
        self.assertEqual(unlisted_signals(self.scripts()), [],
                         "a signal is sent from a function MAY_SIGNAL does not name, or a listed function sends"
                         " more than it lists. A number read from a run's record must be signaled through"
                         " run_session.signal_pinned, signal_started or end_pinned_group, which check the process"
                         " under it is the one that started when the record says")

    def test_every_function_listed_as_sending_a_signal_sends_as_many_as_it_lists(self):
        sources = self.scripts()
        counts = {}
        for name, text in sources.items():
            for _, where, _ in signal_sites(text, name):
                counts[(name, where)] = counts.get((name, where), 0) + 1
        stale = sorted((key, counts.get(key, 0)) for key in MAY_SIGNAL if counts.get(key, 0) != MAY_SIGNAL[key][0])
        self.assertEqual(stale, [], "MAY_SIGNAL lists more signal sites for a function than it holds")

    def test_a_signal_to_a_recorded_number_that_skips_the_check_is_found(self):
        sources = self.scripts()
        sources["run_session.py"] += ("\n\ndef stop_by_record(rec):\n"
                                      "    os.killpg(rec['serve_pgid'], signal.SIGTERM)\n"
                                      "    signal_group(rec['setup_pgid'], signal.SIGKILL)\n")
        sources["egress.py"] += "\n\nfrom os import kill\nkill(RECORDED, 9)\n"
        self.assertEqual([site.split(", in ")[1] for site in unlisted_signals(sources)],
                         ["<module>", "stop_by_record"])

    def test_an_alias_of_a_signal_call_is_found(self):
        sources = self.scripts()
        sources["run_session.py"] += ("\n\ndef by_alias(rec):\n"
                                      "    k = os.killpg\n"
                                      "    k(rec['serve_pgid'], signal.SIGTERM)\n")
        sources["egress.py"] += "\n\nfrom os import killpg as kp\n"
        self.assertEqual([site.split(", in ")[1] for site in unlisted_signals(sources)], ["<module>", "by_alias"])

    def test_a_signal_to_a_thread_is_found(self):
        sources = self.scripts()
        sources["egress.py"] += "\n\ndef poke(rec):\n    signal.pthread_kill(rec['thread'], signal.SIGTERM)\n"
        self.assertEqual([site.split(", in ")[1] for site in unlisted_signals(sources)], ["poke"])

    def test_a_new_signal_inside_a_function_already_listed_is_found(self):
        sources = self.scripts()
        listed = "def signal_own(child, sig):\n"
        self.assertEqual(sources["run_session.py"].count(listed), 1)
        sources["run_session.py"] = sources["run_session.py"].replace(
            listed, listed + "    os.killpg(child.pid, sig)\n")
        self.assertEqual([site.split(", in ")[1] for site in unlisted_signals(sources)], ["signal_own"])


class PinnedSignalTests(unittest.TestCase):
    """The one check every signal to a recorded number goes through (run_session.why_unpinned)."""

    def test_a_start_time_that_cannot_be_parsed_reads_as_unpinned_and_sends_nothing(self):
        sent = []

        def unparsable(pid):
            raise ValueError("invalid literal for int() with base 10: b'?'")  # as a /proc line read short gives

        with mock.patch.object(run_session, "process_started", unparsable), \
                mock.patch.object(run_session.os, "kill", lambda pid, sig: sent.append((pid, sig))), \
                mock.patch.object(run_session.os, "killpg", lambda pgid, sig: sent.append((pgid, sig))):
            why = run_session.signal_pinned(4194303, RECORDED_START, signal.SIGTERM)
            group_why = run_session.signal_pinned(4194303, RECORDED_START, signal.SIGTERM, group=True)
            pinned = run_session.pinned_start(4194303)
        self.assertEqual(sent, [])
        self.assertIn("could not be read", why)
        self.assertIn("could not be read", group_why)
        self.assertIsNone(pinned)


KERNEL_NOW = 1800000000.0
WALL_CLOCKS = (("the same as the kernel's", 0.0), ("a year ahead", 365 * 86400.0), ("a day behind", -86400.0))


class HandTable:
    def __init__(self):
        self.starts, self.unread, self.as_info_is_read = {}, set(), None

    def pids(self):
        return set(self.starts)

    def info(self, pid):
        info = (1, pid, "a stand in") if pid in self.starts else None
        if self.as_info_is_read is not None:
            self.as_info_is_read(self)
        return info

    def started(self, pid):
        if pid in self.unread:
            raise OSError(errno.EPERM, "a stand in for a start time that cannot be read")
        return self.starts.get(pid)


class WallClockApartFromTheKernelsTests(unittest.TestCase):
    def pinned_at(self, shift_s, between_looks=None, unread_at_first=False, as_first_seen=None):
        table = HandTable()
        procs = run_session.egress.Processes(table, clock=lambda: KERNEL_NOW + shift_s)
        procs.poll(first=True)
        first = "%d.%06d" % (KERNEL_NOW - 1, 250000)
        table.starts[4242] = first
        if unread_at_first:
            table.unread.add(4242)
        table.as_info_is_read = as_first_seen
        procs.poll()
        table.as_info_is_read = None
        table.unread.discard(4242)
        if between_looks is not None:
            between_looks(table)
        procs.poll()
        self.assertIsNone(procs.failure)

        class Monitor:
            def still_running(inner):
                return [(rec, "run") for rec in procs.living() if not rec["pre"]]

        with mock.patch.object(run_session, "process_started", table.started):
            return first, run_session.pin_started(Monitor())

    def test_a_process_the_run_started_is_pinned_whatever_the_wall_clock_reads(self):
        for words, shift_s in WALL_CLOCKS:
            with self.subTest(wall_clock=words):
                first, (pinned, entries, unread, why) = self.pinned_at(shift_s)
                self.assertEqual((pinned, unread, why), ({4242: first}, [], None),
                                 "a process the run started was disowned with the wall clock %s" % words)
                self.assertEqual(entries[4242]["whose"], "run")

    def test_a_number_another_process_has_by_now_is_not_pinned_whatever_the_wall_clock_reads(self):
        def number_comes_round(table):
            table.starts[4242] = "%d.%06d" % (KERNEL_NOW + 60, 0)

        for words, shift_s in WALL_CLOCKS:
            with self.subTest(wall_clock=words):
                _, (pinned, entries, unread, why) = self.pinned_at(shift_s, number_comes_round)
                self.assertEqual((pinned, entries, unread, why), ({}, {}, [], None),
                                 "a number another process has by now was pinned with the wall clock %s" % words)

    def test_a_number_whose_start_was_not_read_at_first_sight_is_named_and_never_pinned(self):
        for words, shift_s in WALL_CLOCKS:
            with self.subTest(wall_clock=words):
                _, (pinned, entries, unread, why) = self.pinned_at(shift_s, unread_at_first=True)
                self.assertEqual((pinned, entries, why), ({}, {}, None))
                self.assertEqual([(e["pid"], e["whose"]) for e in unread], [(4242, "run")])
                self.assertIn("first showed", unread[0]["why"])

    def test_a_number_that_changes_hands_as_its_record_is_made_is_named_and_never_pinned(self):
        def number_comes_round(table):
            table.starts[4242] = "%d.%06d" % (KERNEL_NOW, 40000)

        for words, shift_s in WALL_CLOCKS:
            with self.subTest(wall_clock=words):
                _, (pinned, entries, unread, why) = self.pinned_at(shift_s, as_first_seen=number_comes_round)
                self.assertEqual((pinned, entries, why), ({}, {}, None),
                                 "a record of one process pinned the start time of the next under its number,"
                                 " with the wall clock %s" % words)
                self.assertEqual([(e["pid"], e["whose"]) for e in unread], [(4242, "run")])

    def test_a_record_with_no_start_time_pins_nothing_and_a_gone_process_is_not_named(self):
        class Monitor:
            def still_running(inner):
                return [({"pid": 4242, "name": "a stand in", "seen": KERNEL_NOW}, "run"),
                        ({"pid": 4243, "name": "a stand in", "seen": KERNEL_NOW}, "run")]

        with mock.patch.object(run_session, "process_started", {4242: "1799999999.000000"}.get):
            pinned, entries, unread, why = run_session.pin_started(Monitor())
        self.assertEqual((pinned, entries, why), ({}, {}, None))
        self.assertEqual([e["pid"] for e in unread], [4242])


class UnreadyRunTests(unittest.TestCase):
    """How `start` ends a run whose ready command never succeeded (run_session.end_unready)."""

    T = {"ready_s": 5, "stop_s": 1}

    def test_a_stop_that_cannot_signal_the_supervisor_still_reports_the_ready_timeout(self):
        def refused(rdir, reason):
            v.fail("supervisor-unconfirmed", "the supervisor was not signalled")

        with mock.patch.object(run_session, "request_stop", refused), \
                mock.patch.object(run_session, "wait_for_supervisor", lambda rdir, timeout_s: None), \
                mock.patch.object(run_session, "tail", lambda rdir, name: "listening on 3000"), \
                self.assertRaises(v.VerificationError) as raised:
            run_session.end_unready("/nowhere", self.T, 3, "connection refused")
        kinds = [k for k, _ in raised.exception.problems]
        self.assertEqual(kinds, ["supervisor-unconfirmed", "ready-timeout"])
        self.assertEqual(raised.exception.code, 8)
        self.assertIn("listening on 3000", str(raised.exception))

    def test_a_stop_that_ends_the_run_reports_the_ready_timeout_alone(self):
        # The control.
        asked = []
        with mock.patch.object(run_session, "request_stop", lambda rdir, reason: asked.append(reason)), \
                mock.patch.object(run_session, "wait_for_supervisor", lambda rdir, timeout_s: None), \
                mock.patch.object(run_session, "tail", lambda rdir, name: "listening on 3000"), \
                self.assertRaises(v.VerificationError) as raised:
            run_session.end_unready("/nowhere", self.T, 3, "connection refused")
        self.assertEqual(asked, ["ready_failed"])
        self.assertEqual([k for k, _ in raised.exception.problems], ["ready-timeout"])
        self.assertIn("connection refused", str(raised.exception))


class DriveCallTests(unittest.TestCase):
    """A drive call has a test connection made right before the helper starts and right after it ends
    (claude-config#3576): the helper runs in a process the supervisor's heartbeat knows nothing of,
    and its connections can all fall between two beats. The helper and the test connections are
    stand ins that say when they ran; the real ones, under the real sandbox, are EgressTests in
    test_run_session_egress.py."""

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
        self.harness_unwritten = None  # why a call could not say which process it runs in
        self.ledgers = os.path.join(self.tmp.name, "ledger")
        self.wrap = ["/stand/in/sandbox-exec", "-f", os.path.join(self.ledgers, self.RID + ".run", "egress-drive.sb")]

    def live(self, text=None, **more):
        """The run's monitor went live, and said in the run's own folder what its drive calls run under."""
        folder = os.path.join(self.ledgers, self.RID + ".run")
        os.makedirs(folder)
        said = dict({"sandbox": self.wrap, "ledger": "/the/macs/ledger/of/this/run"}, **more)
        with open(os.path.join(folder, "drive.json"), "w") as f:
            f.write(json.dumps(said) if text is None else text)

    def drive(self, **over):
        rec = dict(receipt_id=self.RID, areas=["invoices"], worktree=os.path.join(self.rdir, "worktree"),
                   stopped_at=None, egress_sandbox=["/stand/in/sandbox-exec", "-f", "/stand/in/egress.sb"],
                   egress_drive_sandbox=self.wrap, run_folder=os.path.join(self.ledgers, self.RID + ".run"))
        rec.update(over)

        popen = subprocess.Popen

        def helper(argv, *a, **kwargs):
            if run_session.HELD_START not in argv:
                return children.adopt(popen(argv, *a, **kwargs))
            self.order.append("the helper")
            self.ran.append(list(argv))
            return children.adopt(popen(argv[argv.index("/bin/sh"):], *a, **kwargs))

        def beat(receipt_id, ledger, sandbox, call, side):
            self.order.append((side, call, receipt_id, ledger, sandbox))

        def harness(ledger, call):
            if self.harness_unwritten:
                return self.harness_unwritten
            self.order.append(("harness", call, ledger))

        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.tmp.name), \
                mock.patch.object(run_session, "supervisor_alive", return_value=True), \
                mock.patch.object(run_session.subprocess, "Popen", helper), \
                mock.patch.object(run_session.egress, "drive_beat", beat), \
                mock.patch.object(run_session.egress, "drive_harness", harness):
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

    def test_a_run_whose_monitor_says_drive_calls_make_none_has_none_made_and_its_harness_said_instead(self):
        # The method that refuses rests no verdict on a report, and a test connection made beside
        # its drive call would be counted by every other run on this Mac (claude-config#5393).
        self.live(beats=False)
        self.drive()
        said, helper = self.order
        self.assertEqual((said[0], helper), ("harness", "the helper"), "it was not said before the helper started")
        self.assertEqual(said[1].split("-")[0], str(os.getpid()), "the call does not name the harness's own process")
        self.assertEqual(said[2], "/the/macs/ledger/of/this/run")
        self.assertEqual(self.ran[0][:4], self.wrap + ["/bin/sh"])

    def test_a_drive_call_that_cannot_say_which_process_it_runs_in_runs_no_helper(self):
        # Nothing else ties what the helper starts to the run, so a stop would leave it running
        # and the run would still read clean.
        self.live(beats=False)
        self.harness_unwritten = "/the/macs/ledger/of/this/run could not be written: No space left on device"
        why = self.refused()
        self.assertIn("drive-failed", why)
        self.assertIn("No space left on device", why)
        self.assertIn("start a new run", why)

    def test_a_run_whose_monitor_says_drive_calls_make_them_has_them_made(self):
        self.live(beats=True)
        self.drive()
        before, helper, after = self.order
        self.assertEqual((before[0], helper, after[0]), ("before", "the helper", "after"))

    def test_a_run_whose_monitor_could_not_start_makes_none(self):
        # Its verdict is unmeasured already, and there is no sandbox to make one under.
        self.drive(egress_sandbox=None, egress_drive_sandbox=None)
        self.assertEqual(self.order, ["the helper"])
        self.assertEqual(self.ran[0][0], "/bin/sh")

    # What a drive call runs under is the monitor's own word, in the folder the run's record names
    # for it, and never what the record's other fields say of a sandbox (claude-config#5267).

    def test_a_record_that_names_no_sandbox_changes_nothing_a_drive_call_runs_under(self):
        self.live()
        self.drive(egress_sandbox=None, egress_drive_sandbox=None)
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
        why = self.refused(egress_sandbox=None, egress_drive_sandbox=None)
        self.assertIn("drive.json", why)


class DeadlineValueTests(unittest.TestCase):
    """A run ends at its deadline, timeouts.max_run_s, so a hung run never holds a merge for ever. The
    deadline test in test_run_session.py proves a deadline stops the run and says so; these hold how long it is."""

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
        return v.load_record(self.ts.RID_H, self.home).get("screenshots_section")

    def keep_copies(self, shared):
        """Give the head run a copy of the scripts, and the base run either a share of it or a copy
        of its own."""
        import pinned
        head = pinned.copy_folder(self.ts.RID_H, self.home)
        os.makedirs(os.path.join(head, "scripts"))
        base = pinned.copy_folder(self.ts.RID_B, self.home)
        if shared:
            pinned.share(base, head)
        else:
            os.makedirs(os.path.join(base, "scripts"))

    def test_a_base_run_with_scripts_of_its_own_is_refused_and_nothing_is_written(self):
        self.keep_copies(shared=False)
        code, out, err = self.run_it()
        self.assertEqual((code, out), (6, ""))
        self.assertIn("verification: runs-not-one-version:", err)
        self.assertIn(self.ts.RID_B, err)
        self.assertIn("--scripts-of %s" % self.ts.RID_H, err)
        self.assertEqual((self.section()["written"], self.section()["kind"]), (False, "runs-not-one-version"))
        self.assertEqual(self.gh.pulls[7]["body"], "Fixes the list.\n")

    def test_a_base_run_sharing_the_head_runs_copy_is_written(self):
        self.keep_copies(shared=True)
        code, out, err = self.run_it()
        self.assertEqual((code, err), (0, ""))
        self.assertTrue(json.loads(out)["written"])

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

    def test_what_the_write_keeps_is_what_a_record_of_the_run_judges_its_pictures_by(self):
        due = [s["name"] for s in run_session.shots.required_shots(self.ts.areas_doc(), ["invoices"])
               if s["side"] == "head"]
        self.assertTrue(due)
        run_session.update_receipt(os.path.join(self.home, "receipts", self.ts.RID_H), pictures_due={"invoices": due})

        def judged():
            return v._pictures(v.load_record(self.ts.RID_H, self.home), self.ts.RID_H, "invoices", {"screenshots": due})
        pictures, wrong = judged()
        self.assertEqual((pictures, [kind for kind, _ in wrong]), (None, ["render-pictures-unpublished"]))
        self.assertIn("run_session.py compare was not run", wrong[0][1])
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        self.assertEqual(self.run_it()[0], 4)
        pictures, wrong = judged()
        self.assertEqual((pictures, [kind for kind, _ in wrong]), (None, ["render-pictures-unpublished"]))
        self.assertIn("screenshots-body-not-written", wrong[0][1])
        self.assertIn("HTTP 502", wrong[0][1])
        self.gh.edit_fails = None
        self.assertEqual(self.run_it()[0], 0)
        self.assertEqual(judged(), ({"due": len(due), "owed": None}, []))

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
        # The runner hands over the records it read itself, having compared each receipt with its
        # record while it held the record to write.
        with mock.patch.object(v, "load_record", side_effect=read):
            code, out, err = self.run_it()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(json.loads(out)["head_sha"], self.ts.HEAD)

    def test_a_private_link_is_passed_through(self):
        with open(self.areas_file, "w") as f:
            json.dump(self.ts.areas_raw(synthetic=False), f)
        code, out, _ = self.run_it("--link", self.ts.LINK)
        self.assertEqual((code, json.loads(out)["mode"]), (0, "link"))
        self.assertIn(self.ts.LINK, self.gh.pulls[7]["body"])

    def status(self):
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.home), contextlib.redirect_stdout(out), \
                contextlib.redirect_stderr(err):
            code = run_session.main(["status", self.ts.RID_H])
        return code, out.getvalue(), err.getvalue()

    def test_status_shows_what_came_of_the_write(self):
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        self.run_it()
        code, out, err = self.status()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(json.loads(out)["screenshots_section"]["kind"], "screenshots-body-not-written")

    def test_status_prints_the_runs_own_record_and_says_by_name_that_the_receipt_beside_it_is_not_that(self):
        self.rewrite(self.ts.RID_H, stopped_by="whatever the served app wrote", head_sha="f" * 40)
        code, out, err = self.status()
        self.assertEqual(code, 4)
        self.assertEqual((json.loads(out)["stopped_by"], json.loads(out)["head_sha"]), ("stop", self.ts.HEAD))
        self.assertNotIn("whatever the served app wrote", out)
        self.assertIn("verification: receipt-disagrees:", err)
        self.assertIn(self.ts.RID_H, err)

    def test_status_of_a_run_that_keeps_no_record_prints_nothing_as_its_record(self):
        import shutil
        shutil.rmtree(run_session.egress.kept_folder(os.path.join(self.home, "receipts", self.ts.RID_H)))
        code, out, err = self.status()
        self.assertEqual((code, out), (8, ""))
        self.assertIn("verification: run-not-kept:", err)


class CompareTests(unittest.TestCase):

    def setUp(self):
        ScreenshotsSectionTests.setUp(self)
        self.origin = os.path.join(self.tmp.name, "origin")
        self.repo = os.path.join(self.tmp.name, "app")
        for made in (self.origin, self.repo):
            os.makedirs(made)
            git(made, "init", "-q")
        with open(os.path.join(self.origin, "a.txt"), "w") as f:
            f.write("base\n")
        git(self.origin, "add", "a.txt")
        git(self.origin, "commit", "-q", "-m", "base")
        self.base = git(self.origin, "rev-parse", "HEAD")
        git(self.repo, "remote", "add", "origin", self.origin)
        self.head_rdir = os.path.join(self.home, "receipts", self.ts.RID_H)
        run_session.update_receipt(self.head_rdir, repo=self.repo, worktree_removed=True)
        run_session.update_receipt(os.path.join(self.home, "receipts", self.ts.RID_B), worktree_removed=True)
        self.steps = []
        self.start_does = lambda: None
        self.shoot_does = lambda: []
        self.stop_does = lambda: 0

    section = ScreenshotsSectionTests.section

    def fake_start(self, repo, sha, areas_csv, scripts_of=None, base=None, give_up=None):
        self.judged_against = base
        self.steps.append(("start", repo, sha, areas_csv, scripts_of))
        self.start_does()
        return self.ts.RID_B

    def fake_shoot(self, rid, side, areas, *a, **k):
        self.steps.append(("shoot", rid, side))
        return self.shoot_does()

    def fake_stop(self, rid):
        self.steps.append(("stop", rid))
        return self.stop_does()

    def run_it(self, *how, areas_file=None):
        out, err = io.StringIO(), io.StringIO()
        argv = ["compare", self.ts.RID_H, "--areas-file", areas_file or self.areas_file, "--repo", self.ts.SLUG,
                "--pr", "7", *how]
        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.home), \
                mock.patch.object(run_session.shots, "_gh_exact", self.gh), \
                mock.patch.object(run_session, "start", self.fake_start), \
                mock.patch.object(run_session.shots, "shoot", self.fake_shoot), \
                mock.patch.object(run_session, "stop", self.fake_stop), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = run_session.main(argv)
        return code, out.getvalue(), err.getvalue()

    def rerun_line(self):
        return ("run_session.py compare %s --base-receipt %s --areas-file %s --repo %s --pr 7"
                % (self.ts.RID_H, self.ts.RID_B, self.areas_file, self.ts.SLUG))

    def assert_nothing_written(self):
        self.assertEqual(self.gh.pulls[7]["body"], "Fixes the list.\n")

    def test_the_base_is_run_by_the_head_runs_scripts_shot_and_stopped_then_the_section_is_written(self):
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.steps, [("start", self.repo, self.base, "invoices", self.ts.RID_H),
                                      ("shoot", self.ts.RID_B, "base"), ("stop", self.ts.RID_B)])
        self.assertEqual(self.judged_against, self.base)
        said = json.loads(out.strip().splitlines()[-1])
        self.assertEqual((said["written"], said["pr"]), (True, 7))
        self.assertEqual((self.section()["written"], self.section()["base_receipt"]), (True, self.ts.RID_B))
        self.assertIsNotNone(run_session.shots.parse_block(self.gh.pulls[7]["body"])["text"])

    def test_a_base_at_the_head_commit_is_refused_and_nothing_is_run(self):
        code, out, err = self.run_it("--base", self.ts.HEAD)
        self.assertEqual((code, out), (6, ""))
        self.assertIn("verification: base-is-head:", err)
        self.assertIn(self.ts.HEAD, err)
        self.assertEqual(self.steps, [])
        self.assertIsNone(self.section())
        self.assert_nothing_written()

    def test_a_head_run_still_going_is_refused_and_nothing_is_run(self):
        run_session.update_receipt(self.head_rdir, stopped_at=None, stopped_by=None)
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual((code, out), (5, ""))
        self.assertIn("verification: head-running:", err)
        self.assertIn("run_session.py stop %s" % self.ts.RID_H, err)
        self.assertEqual(self.steps, [])
        self.assert_nothing_written()

    def test_a_base_commit_not_in_the_checkout_is_fetched_before_the_run(self):
        self.assertNotEqual(subprocess.run(["git", "-C", self.repo, "cat-file", "-e", self.base + "^{commit}"],
                                           capture_output=True).returncode, 0)
        code, _, err = self.run_it("--base", self.base)
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(subprocess.run(["git", "-C", self.repo, "cat-file", "-e", self.base + "^{commit}"],
                                        capture_output=True).returncode, 0)

    def test_a_base_commit_that_cannot_be_fetched_is_refused_and_nothing_is_run(self):
        code, out, err = self.run_it("--base", "4" * 40)
        self.assertEqual((code, out), (3, ""))
        self.assertIn("verification: base-fetch-failed:", err)
        self.assertIn("4" * 40, err)
        self.assertEqual(self.steps, [])
        self.assert_nothing_written()

    def test_a_base_that_is_not_a_whole_sha_is_refused_and_nothing_is_run(self):
        code, _, err = self.run_it("--base", self.base[:7])
        self.assertEqual(code, 4)
        self.assertIn("verification: bad-sha:", err)
        self.assertEqual(self.steps, [])

    def test_areas_with_no_screens_are_refused_before_any_run(self):
        bare = os.path.join(self.tmp.name, "bare.json")
        with open(bare, "w") as f:
            json.dump(self.ts.areas_raw(screens=False), f)
        code, _, err = self.run_it("--base", self.base, areas_file=bare)
        self.assertEqual(code, 4)
        self.assertIn("verification: screenshots-no-screens:", err)
        self.assertEqual(self.steps, [])
        self.assert_nothing_written()

    def test_pictures_the_base_did_not_take_still_stop_it_and_nothing_is_written(self):
        missing = [s for s in run_session.shots.required_shots(self.ts.areas_doc(), ["invoices"])
                   if s["side"] == "base"][:1]
        self.shoot_does = lambda: missing
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual((code, out), (8, ""))
        self.assertIn("verification: drive-failed:", err)
        self.assertIn(run_session.shots.label(missing[0]), err)
        self.assertEqual(self.steps[-1], ("stop", self.ts.RID_B))
        self.assertNotIn("base-run-kept", err)
        self.assert_nothing_written()

    def test_a_shoot_that_is_refused_still_stops_the_base_and_both_are_said(self):
        def refused():
            raise v.VerificationError(("receipt-disagrees", "the receipt beside the run was rewritten"))
        self.shoot_does = refused
        self.stop_does = lambda: v.fail("serve-survived", "serve processes [4242] outlived the stop")
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual((code, out), (8, ""))
        self.assertEqual(self.steps[-1], ("stop", self.ts.RID_B))
        self.assertLess(err.index("serve-survived"), err.index("receipt-disagrees"))
        self.assert_nothing_written()

    def test_a_shoot_cut_short_still_stops_the_base(self):
        def interrupted():
            raise KeyboardInterrupt
        self.shoot_does = interrupted
        with self.assertRaises(KeyboardInterrupt):
            self.run_it("--base", self.base)
        self.assertEqual(self.steps[-1], ("stop", self.ts.RID_B))
        self.assert_nothing_written()

    def test_a_stop_that_refuses_is_said_and_nothing_is_written(self):
        self.stop_does = lambda: v.fail("serve-survived", "serve processes [4242] outlived the stop")
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual((code, out), (8, ""))
        self.assertIn("verification: serve-survived:", err)
        self.assertNotIn("base-run-kept", err)
        self.assertIsNone(self.section())
        self.assert_nothing_written()

    def test_a_write_that_fails_offers_a_rerun_from_the_kept_base_run_which_runs_nothing(self):
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        code, _, err = self.run_it("--base", self.base)
        self.assertEqual(code, 4)
        self.assertIn("verification: screenshots-body-not-written:", err)
        self.assertIn("verification: base-run-kept:", err)
        self.assertIn(self.rerun_line(), err)
        ran = list(self.steps)
        self.assertEqual(len(ran), 3)

        self.gh.edit_fails = None
        code, out, err = self.run_it("--base-receipt", self.ts.RID_B)
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.steps, ran, "the rerun ran the base again")
        self.assertTrue(json.loads(out)["written"])
        self.assertEqual((self.section()["written"], self.section()["base_receipt"]), (True, self.ts.RID_B))

    def test_a_rerun_whose_write_fails_again_is_said_without_a_second_offer(self):
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        code, _, err = self.run_it("--base-receipt", self.ts.RID_B)
        self.assertEqual(code, 4)
        self.assertIn("verification: screenshots-body-not-written:", err)
        self.assertNotIn("base-run-kept", err)
        self.assertEqual(self.steps, [])

    def test_a_rerun_from_a_base_run_at_the_head_commit_is_refused(self):
        run_session.update_receipt(os.path.join(self.home, "receipts", self.ts.RID_B), head_sha=self.ts.HEAD)
        code, out, err = self.run_it("--base-receipt", self.ts.RID_B)
        self.assertEqual((code, out), (6, ""))
        self.assertIn("verification: base-is-head:", err)
        self.assertEqual(self.steps, [])
        self.assert_nothing_written()

    def test_a_rerun_from_a_base_run_still_going_is_refused(self):
        run_session.update_receipt(os.path.join(self.home, "receipts", self.ts.RID_B), stopped_at=None,
                                   stopped_by=None)
        code, out, err = self.run_it("--base-receipt", self.ts.RID_B)
        self.assertEqual((code, out), (5, ""))
        self.assertIn("verification: base-running:", err)
        self.assertIn("run_session.py stop %s" % self.ts.RID_B, err)
        self.assert_nothing_written()

    def noted_signals(self):
        def note(signum, frame):
            self.noted.append(signum)
        self.noted = []
        for s in run_session.STOP_SIGNALS:
            self.addCleanup(signal.signal, s, signal.signal(s, note))
        return note

    def test_a_ctrl_c_while_the_base_starts_or_is_shot_stops_it_and_writes_nothing(self):
        note = self.noted_signals()
        for where in ("start", "shoot"):
            with self.subTest(where=where):
                self.steps = []
                interrupt = lambda: os.kill(os.getpid(), signal.SIGINT)
                self.start_does = interrupt if where == "start" else (lambda: None)
                self.shoot_does = (lambda: interrupt() or []) if where == "shoot" else (lambda: [])
                code, out, err = self.run_it("--base", self.base)
                self.assertEqual(self.steps[-1], ("stop", self.ts.RID_B))
                self.assertIn("verification: compare-signalled:", err)
                self.assert_nothing_written()
                self.assertIs(signal.getsignal(signal.SIGINT), note)
        self.assertEqual(self.noted, [])

    def test_a_head_run_whose_stop_did_not_end_clean_is_refused_and_nothing_is_run(self):
        for unclean, kind in (({"serve_survivors": [4242]}, "serve-survived"),
                              ({"serve_pgid": 4242, "serve_survivors": None}, "serve-unconfirmed"),
                              ({"left_running": [{"process": "daemon", "pid": 4243, "why": "still there"}]},
                               "left-running"),
                              ({"worktree_removed": False}, "worktree-left"),
                              ({"stop_command_exit": "not-run"}, "stop-command-not-run")):
            with self.subTest(kind=kind):
                clean = {"serve_survivors": None, "serve_pgid": None, "left_running": None, "worktree_removed": True,
                         "stop_command_exit": None}
                run_session.update_receipt(self.head_rdir, **dict(clean, **unclean))
                self.steps = []
                code, out, err = self.run_it("--base", self.base)
                self.assertEqual((code, out), (8, ""))
                self.assertIn("verification: head-stop-unclean:", err)
                self.assertIn("refused however often it is asked", err)
                self.assertIn("then start a new head run of the pull request", err)
                self.assertNotIn("before running this again", err)
                self.assertIn("verification: %s:" % kind, err)
                self.assertEqual(self.steps, [])
                self.assert_nothing_written()

    def test_a_signal_noted_before_the_base_stop_refuses_is_said_with_the_refusal(self):
        self.noted_signals()

        def stopping():
            os.kill(os.getpid(), signal.SIGTERM)
            v.fail("serve-survived", "serve processes [4242] outlived the stop")
        self.stop_does = stopping
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual(code, 8)
        self.assertIn("verification: serve-survived:", err)
        self.assertIn("verification: compare-signalled:", err)
        self.assert_nothing_written()

    def test_a_signal_noted_before_the_start_refuses_is_said_with_the_refusal(self):
        self.noted_signals()

        def starting():
            os.kill(os.getpid(), signal.SIGHUP)
            v.fail("ready-timeout", "the ready command never succeeded")
        self.start_does = starting
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual(code, 8)
        self.assertIn("verification: ready-timeout:", err)
        self.assertIn("verification: compare-signalled:", err)
        self.assertEqual(self.steps, [("start", self.repo, self.base, "invoices", self.ts.RID_H)])
        self.assert_nothing_written()

    def test_a_stop_signal_while_the_base_is_shot_stops_it_and_writes_nothing(self):
        note = self.noted_signals()
        for signum in (signal.SIGTERM, signal.SIGHUP):
            with self.subTest(signal=signum):
                self.steps = []

                def signalled(signum=signum):
                    os.kill(os.getpid(), signum)
                    return []
                self.shoot_does = signalled
                code, out, err = self.run_it("--base", self.base)
                self.assertEqual(self.steps[-1], ("stop", self.ts.RID_B))
                self.assertEqual(code, 4)
                self.assertIn("verification: compare-signalled:", err)
                self.assertIn(self.ts.RID_B, err)
                self.assert_nothing_written()
                self.assertIs(signal.getsignal(signum), note)
        self.assertEqual(self.noted, [])

    def test_a_stop_signal_while_the_base_starts_stops_it_once_started_and_shoots_nothing(self):
        note = self.noted_signals()
        self.start_does = lambda: os.kill(os.getpid(), signal.SIGHUP)
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual(self.steps, [("start", self.repo, self.base, "invoices", self.ts.RID_H),
                                      ("stop", self.ts.RID_B)])
        self.assertIn("verification: compare-signalled:", err)
        self.assert_nothing_written()
        self.assertIs(signal.getsignal(signal.SIGHUP), note)

    def test_a_stop_signal_while_the_base_stops_lets_the_stop_finish(self):
        note = self.noted_signals()

        def stopping():
            os.kill(os.getpid(), signal.SIGTERM)
            self.steps.append("stop finished")
            return 0
        self.stop_does = stopping
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual(self.steps[-2:], [("stop", self.ts.RID_B), "stop finished"])
        self.assertIn("verification: compare-signalled:", err)
        self.assert_nothing_written()
        self.assertIs(signal.getsignal(signal.SIGTERM), note)

    def test_the_base_runs_only_the_head_areas_the_base_has(self):
        run_session.update_receipt(self.head_rdir, areas=["invoices", "reports"])
        code, _, err = self.run_it("--base", self.base)
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.steps[0], ("start", self.repo, self.base, "invoices", self.ts.RID_H))

    def test_a_head_whose_areas_the_base_has_none_of_is_refused_before_any_run(self):
        run_session.update_receipt(self.head_rdir, areas=["reports"])
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual(out, "")
        self.assertIn("verification: base-areas-none:", err)
        self.assertIn("reports", err)
        self.assertEqual(self.steps, [])
        self.assert_nothing_written()

    def test_pictures_not_taken_and_a_stop_that_refuses_are_both_said(self):
        missing = [s for s in run_session.shots.required_shots(self.ts.areas_doc(), ["invoices"])
                   if s["side"] == "base"][:1]
        self.shoot_does = lambda: missing
        self.stop_does = lambda: v.fail("serve-survived", "serve processes [4242] outlived the stop")
        code, out, err = self.run_it("--base", self.base)
        self.assertEqual((code, out), (8, ""))
        self.assertIn("verification: drive-failed:", err)
        self.assertLess(err.index("serve-survived"), err.index("drive-failed"))
        self.assert_nothing_written()

    def test_the_rerun_line_quotes_what_the_caller_gave_it(self):
        import shlex
        spaced = os.path.join(self.tmp.name, "base areas $(x).json")
        with open(spaced, "w") as f:
            json.dump(self.ts.areas_raw(), f)
        self.gh.edit_fails = "gh: Bad Gateway (HTTP 502)"
        link = "https://claude.ai/code/artifact/0b9f7a2c-1111-4222-8333-444455556666"
        code, _, err = self.run_it("--base", self.base, "--link", link, areas_file=spaced)
        self.assertEqual(code, 4, err)
        self.assertIn("--areas-file %s --repo %s --pr 7 --link %s" % (shlex.quote(spaced), self.ts.SLUG, shlex.quote(link)),
                      err)

    def test_a_base_and_a_kept_base_run_together_or_neither_are_a_usage_error(self):
        for how in ((), ("--base", self.base, "--base-receipt", self.ts.RID_B)):
            with self.subTest(how=how), self.assertRaises(SystemExit) as e, \
                    contextlib.redirect_stderr(io.StringIO()):
                self.run_it(*how)
            self.assertEqual(e.exception.code, 2)
        self.assertEqual(self.steps, [])


if __name__ == "__main__":
    unittest.main()
