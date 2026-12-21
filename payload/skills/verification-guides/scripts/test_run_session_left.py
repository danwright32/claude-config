"""Tests that a run ends what it started outside its process groups (claude-config#5444), against
this Mac's real sandbox and process table. They skip as UNMEASURED where the Mac cannot measure.
Built on run_fixture.py, whose header says how a run a test starts is made and how it always ends.

A build daemon leaves the process group and the session of whatever started it, so ending that
group does not reach it. Each case has the fake project leave such a helper (run_fixture.FAKE_LEFT)
from serve, from setup or from a drive call, and reads after `stop` whether it is still there.
"""

import json
import os
import sys
import unittest

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import run_session  # noqa: E402
from run_fixture import MEASURED, SETUP_COMMAND, RunFixture, alive, wait_for_file  # noqa: E402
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


if __name__ == "__main__":
    unittest.main()
