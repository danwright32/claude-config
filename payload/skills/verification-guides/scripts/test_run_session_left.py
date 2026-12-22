"""Tests that a run ends what it started outside its process groups (claude-config#5444), against
this Mac's real sandbox and process table. They skip as UNMEASURED where the Mac cannot measure.
Built on run_fixture.py, whose header says how a run a test starts is made and how it always ends.

A build daemon leaves the process group and the session of whatever started it, so ending that
group does not reach it. Each case has the fake project leave such a helper (run_fixture.FAKE_LEFT)
from serve, from setup or from a drive call, and reads after `stop` whether it is still there.
"""

import json
import os
import signal
import sys
import unittest

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import run_session  # noqa: E402
from run_fixture import (  # noqa: E402
    LAST_LIST, MEASURED, SETUP_COMMAND, RunFixture, alive, wait_for, wait_for_file, wait_gone,
)
import children  # noqa: E402

# Fails this suite when a stand in serve carrying its mark outlives it.
tearDownModule = children.end_of_suite


class LeftRunningTests(RunFixture):
    def run_of(self, sha):
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)["receipt_id"]

    def helper(self, name, *groups):
        """The process the fake project left in a session of its own, which is in none of `groups`
        and is running now: a helper that had gone would show nothing about the stop."""
        said = wait_for_file(os.path.join(self.fake, name), 60)
        self.assertIsNotNone(said, "the fixture's helper never said which process it is")
        pid, group, session = map(int, said.split())
        for theirs in groups:
            self.assertNotIn(theirs, (group, session), "the fixture's helper stayed in a group the stop ends anyway")
        self.assertTrue(alive(pid), "the fixture's helper had gone before the stop")
        return pid

    def assert_ended_by_the_stop(self, rid, pid, whose):
        s = self.run_cli("stop", rid)
        self.assertFalse(alive(pid), "a process the run started in a session of its own outlived the stop")
        self.assertEqual(s.returncode, 0, s.stderr)
        rec = self.receipt(rid)
        self.assertEqual([(e["pid"], e["whose"]) for e in rec["also_ended"]], [(pid, whose)], rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)
        # Ending it is no reason of its own for the run to read anything but clean.
        for reason in (run_session.EGRESS_LEFT_RUNNING, run_session.EGRESS_UNLISTED):
            self.assertNotIn(reason.split(" (%s)")[0], rec["egress"]["why"], rec["egress"])
        return rec

    @MEASURED
    def test_a_helper_serve_left_in_a_session_of_its_own_is_gone_after_stop(self):
        self.extra_env = dict(self.extra_env, FAKE_SERVE_LEAVES="1")
        rid = self.run_of(self.commit())
        pid = self.helper("serve-left", self.receipt(rid)["serve_pgid"])
        rec = self.assert_ended_by_the_stop(rid, pid, "run")
        self.assertEqual(rec["serve_survivors"], [], rec)

    @MEASURED
    def test_a_helper_setup_left_in_a_session_of_its_own_runs_on_beside_serve_and_is_gone_after_stop(self):
        self.extra_env = dict(self.extra_env, FAKE_SETUP="stay")
        rid = self.run_of(self.commit(setup=SETUP_COMMAND))
        rec = self.receipt(rid)
        self.assertTrue(rec["serve_pid"], rec)
        # Every number a later `stop` may signal is pinned by when its process started (#5491).
        for who in ("supervisor", "serve"):
            self.assertEqual(rec[who + "_started"], run_session.process_started(rec[who + "_pid"]), (who, rec))
        self.assertEqual(rec["egress_monitor_started"], run_session.process_started(rec["egress_monitor_pgid"]), rec)
        self.assertRegex(rec["setup_started"] or "", r"^\d+\.\d{6}$", rec)
        pid = self.helper("setup-stayed", rec["setup_pid"], rec["serve_pgid"])
        self.assert_ended_by_the_stop(rid, pid, "setup")

    @MEASURED
    def test_a_helper_a_drive_call_left_in_a_session_of_its_own_is_gone_after_stop(self):
        rid = self.run_of(self.commit(drive="python3 scripts/fake_left.py leave drive-left"))
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        pid = self.helper("drive-left", self.receipt(rid)["serve_pgid"])
        self.assert_ended_by_the_stop(rid, pid, "run")

    @MEASURED
    def test_helpers_the_ready_stamp_and_stop_commands_left_in_sessions_of_their_own_are_gone_after_stop(self):
        rid = self.run_of(self.commit(
            ready='cat "$FAKE_DIR/ready.fifo" >/dev/null && python3 scripts/fake_left.py leave ready-left',
            stamp="python3 scripts/fake_left.py leave stamp-left >/dev/null && git rev-parse HEAD",
            stop='python3 scripts/fake_left.py leave stop-left; : > "$FAKE_DIR/stop-ran"'))
        serve = self.receipt(rid)["serve_pgid"]
        ready, stamp = self.helper("ready-left", serve), self.helper("stamp-left", serve)
        s = self.run_cli("stop", rid)
        said = wait_for_file(os.path.join(self.fake, "stop-left"), 1)
        self.assertIsNotNone(said, "the stop command's helper never said which process it is")
        stop = int(said.split()[0])
        self.assertEqual([p for p in (ready, stamp, stop) if alive(p)], [],
                         "a process a project command started in a session of its own outlived the stop")
        self.assertEqual(s.returncode, 0, s.stderr)
        rec = self.receipt(rid)
        self.assertEqual(sorted((e["pid"], e["whose"]) for e in rec["also_ended"]),
                         sorted((p, "command") for p in (ready, stamp, stop)), rec)
        self.assertEqual((rec["left_running"], rec["left_running_unread"]), ([], None), rec)

    @MEASURED
    def test_a_helper_serve_left_is_gone_after_a_stop_that_finds_its_supervisor_killed_outright(self):
        self.extra_env = dict(self.extra_env, FAKE_SERVE_LEAVES="1")
        rid = self.run_of(self.commit())
        rec = self.receipt(rid)
        pid = self.helper("serve-left", rec["serve_pgid"])
        rdir = os.path.join(self.home, "receipts", rid)

        def listed():
            try:
                with open(run_session.kept(rdir, LAST_LIST)) as f:
                    return pid in [e["pid"] for e in json.load(f)["processes"] or []]
            except (OSError, ValueError, KeyError, TypeError):
                return False
        self.assertTrue(wait_for(listed, 30), "the supervisor never wrote a list naming what serve left")
        self.assertTrue(run_session.supervisor_alive(rdir), "the supervisor was gone before it was killed")
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.assertEqual(wait_gone([rec["supervisor_pid"]]), [], "the supervisor outlived SIGKILL")
        s = self.run_cli("stop", rid)
        self.assertFalse(alive(pid), "a process the run started in a session of its own outlived the stop")
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "recovered", rec)
        self.assertEqual([(e["pid"], e["whose"]) for e in rec["also_ended"]], [(pid, "run")], rec)
        self.assertIsNone(rec["left_running"], rec)
        self.assertEqual(s.returncode, 0, s.stderr)


if __name__ == "__main__":
    unittest.main()
