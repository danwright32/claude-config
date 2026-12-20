#!/usr/bin/env python3
"""Tests for the egress method a project names (`egress.method` in areas.json, claude-config#5393),
in whole runs: which monitor runs the project from `start` to `stop`, what the receipt says of it,
and what the merge check makes of that receipt.

What the fixture serve tries off this machine is 192.0.2.1, reserved for documentation, so no real
host is ever contacted. A test marked MEASURED needs macOS's sandbox; the others run anywhere.
"""
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import test_run_session_egress as whole_runs  # noqa: E402
from run_fixture import FAKE_SANDBOX, MEASURED, NO_SANDBOX, RunFixture  # noqa: E402


class MethodInWholeRuns(RunFixture):
    run_to_receipt = whole_runs.EgressTests.run_to_receipt
    merge_verdict = whole_runs.EgressTests.merge_verdict

    def started_and_stopped(self):
        """A run of the fixture, which reaches this machine only. Returns the egress field of its
        receipt once it is ready, and again once it is stopped."""
        self.extra_env = dict(self.extra_env, FAKE_CONNECT="local")
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        started = self.receipt(rid)["egress"]
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        return started, self.receipt(rid)["egress"]

    def test_a_project_that_names_no_method_is_measured_and_its_receipt_says_so_from_start_to_stop(self):
        started, stopped = self.started_and_stopped()
        self.assertEqual((started["verdict"], started["method"]), ("unmeasured", "measure"), started)
        self.assertEqual((stopped["method"], stopped["monitor"]), ("measure", egress.MONITOR), stopped)

    def test_a_project_that_says_refuse_has_a_receipt_that_says_refuse_from_start_to_stop(self):
        # Where the machine has no sandbox nothing can refuse, and the run is an unmeasured run of
        # the method that refuses, never one of the method that measures.
        self.doc_over = {"egress": {"method": "refuse"}}
        started, stopped = self.started_and_stopped()
        self.assertEqual((started["verdict"], started["method"]), ("unmeasured", "refuse"), started)
        self.assertEqual((stopped["method"], stopped["monitor"]), ("refuse", egress.REFUSING_MONITOR), stopped)
        self.assertIn(stopped["verdict"], ("unmeasured",) if NO_SANDBOX else ("unmeasured", "clean"), stopped)

    def a_run_whose_app_tries_to_leave_this_mac(self):
        """A whole run under refuse of a serve that tries 192.0.2.1 and serves on when refused, with
        one drive call. Returns the run's name, its commit and its receipt."""
        self.doc_over = {"egress": {"method": "refuse"}}
        self.extra_env = dict(self.extra_env, FAKE_REFUSED_OK="1")
        return self.run_to_receipt("outside")

    @MEASURED
    def test_under_refuse_a_served_app_is_refused_what_leaves_this_mac_and_the_block_is_proved_at_both_ends(self):
        rid, sha, rec = self.a_run_whose_app_tries_to_leave_this_mac()
        with open(os.path.join(self.fake, "outside-refused")) as f:
            self.assertIn("Operation not permitted", f.read())
        said = rec["egress"]
        self.assertEqual(said["method"], "refuse", said)
        self.assertEqual([(p["when"], p["proved"]) for p in said["proof"]], [("start", True), ("end", True)])
        # Serve and every drive call ran under the one profile file, and the receipt names it.
        self.assertEqual(rec["egress_sandbox"], rec["egress_drive_sandbox"])
        self.assertEqual(rec["egress_sandbox"][:2], ["/usr/bin/sandbox-exec", "-f"])
        # The merge check reads this run's real receipt by its verdict, in the words of its method.
        out = self.merge_verdict(rid, sha)
        if said["verdict"] == "clean":
            return self.assertEqual((out["problems"], out["decision"]), ([], "allow"))
        self.assertEqual(said["verdict"], "unmeasured", said)
        self.assertEqual(([p["kind"] for p in out["problems"]], out["decision"]), (["egress-unmeasured"], "refuse"))
        self.assertIn("egress.method (refuse)", out["problems"][0]["message"])

    # A supervisor's stop lists what the run started outside its process groups by the monitor's
    # reader of the process table, which the refusing monitor does not start. So every stop under
    # refuse finds the list unread and turns a block proved at both ends into unmeasured. This
    # test says what a run under refuse has to read once the stop can list them, and is expected
    # to fail until then (claude-config#5393).
    @MEASURED
    @unittest.expectedFailure
    def test_under_refuse_a_run_whose_block_was_proved_at_both_ends_reads_clean_and_may_merge(self):
        rid, sha, rec = self.a_run_whose_app_tries_to_leave_this_mac()
        self.assertEqual(rec["egress"]["verdict"], "clean", rec["egress"]["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_under_refuse_a_sandbox_that_refuses_nothing_serves_nothing_and_the_receipt_still_says_refuse(self):
        self.doc_over = {"egress": {"method": "refuse"}}
        self.extra_env = {"VERIFICATION_EGRESS_SANDBOX": self.stand_in("sandbox-exec", FAKE_SANDBOX)}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("egress-unavailable", r.stderr)
        self.assertIn("let through", r.stderr)
        rec = self.receipt(self.only_receipt_id())
        self.assertEqual((rec["stopped_by"], rec["serve_pid"]), ("egress_unavailable", None), rec)
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["method"]), ("unmeasured", "refuse"), rec["egress"])
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started under no block")

    def test_a_project_that_says_refuse_and_lists_an_outside_host_starts_nothing(self):
        self.doc_over = {"egress": {"method": "refuse", "allow": ["db.example.supabase.co"]}}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("areas-refuse-outside-host", r.stderr)
        self.assertIn("db.example.supabase.co", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a run was made for a file that is refused")


if __name__ == "__main__":
    unittest.main()
