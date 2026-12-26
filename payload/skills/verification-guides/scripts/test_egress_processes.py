#!/usr/bin/env python3
import os
import sys
import unittest
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import egress  # noqa: E402
import test_egress as base  # noqa: E402

tearDownModule = children.end_of_suite

SHELL = 160
LONG_S = 10 * 60.0


class ForgetsEndedProcesses(base.KernelFixture):
    def later(self, seconds):
        for _ in range(int(seconds // 10)):
            self.now[0] += 10.0
            self.k.procs.poll()

    def leaves_one_behind(self):
        self.spawn(210, base.SERVE, group=210)
        self.spawn(211, 210, group=211)
        self.spawn(212, 211, group=212, name="left-behind")
        self.exits(210, 211)

    def whose(self, pid):
        return [whose for rec, whose in self.k.still_running() if rec["pid"] == pid]

    def kept(self, pid):
        return len(self.k.procs.recs.get(pid, ()))

    def test_more_processes_than_the_limit_leave_the_run_its_list_of_what_it_started(self):
        self.leaves_one_behind()
        started, there = 0, dict(self.table.procs)
        while started <= egress.PROCESSES_KEPT:
            self.table.procs = dict(there)
            self.table.procs.update({1000 + (started + i) % 90000: (SHELL, SHELL, "cc") for i in range(1000)})
            started += 1000
            self.now[0] += 1.25
            self.k.procs.poll()
        self.table.procs = there
        self.tick()
        self.assertEqual(self.whose(212), ["run"])
        said = self.m.field("clean", None)["processes"]
        self.assertGreater(said["seen"], egress.PROCESSES_KEPT)
        self.assertLess(said["most_kept"], egress.PROCESSES_KEPT // 2)

    def test_what_the_run_left_behind_is_the_runs_long_after_its_parents_ended(self):
        self.leaves_one_behind()
        self.later(LONG_S)
        self.assertEqual(self.whose(212), ["run"])

    def test_a_connection_is_judged_the_runs_long_after_its_process_and_its_parents_ended(self):
        self.leaves_one_behind()
        self.names[(212, 443)] = ["203.0.113.9"]
        self.read(self.withheld() + [base.kernel_connect(212, 443)])
        self.exits(212)
        self.later(LONG_S)
        self.k.close()
        runs, untied, _ = self.k._sorted()
        self.assertEqual((list(runs), untied), ([(212, 443)], []))

    def test_a_line_read_soon_after_its_process_ended_is_the_runs_though_its_parents_ended_long_before(self):
        self.leaves_one_behind()
        self.later(LONG_S)
        ended = self.now[0]
        self.exits(212)
        self.later(60.0)
        self.assertEqual(self.k.kind(self.k.procs.at(212, ended)), ("run", None))

    def test_a_process_nothing_can_ask_about_is_forgotten_and_a_line_of_its_is_never_ruled_out(self):
        self.spawn(300, SHELL, group=300, name="curl")
        ended = self.now[0]
        self.exits(300)
        self.assertEqual(self.kept(300), 1)
        self.later(LONG_S)
        self.assertEqual(self.kept(300), 0)
        self.assertIsNone(self.k._whose(300, self.k.procs.at(300, ended), ended)[0])

    def test_what_is_in_serves_group_is_the_runs_long_after_serve_ended(self):
        self.table.procs[220] = (1, base.SERVE, "left-behind")
        self.tick()
        self.exits(base.SERVE)
        self.later(LONG_S)
        self.assertEqual(self.whose(220), ["run"])

    def test_ended_processes_are_forgotten_after_the_clock_is_set_back(self):
        self.spawn(301, SHELL, group=301, name="curl")
        self.exits(301)
        self.later(60.0)
        self.now[0] -= 5000.0
        self.spawn(300, SHELL, group=300, name="curl")
        self.exits(300)
        self.later(LONG_S)
        self.assertEqual((self.kept(300), self.kept(301)), (0, 0))

    def test_more_processes_at_once_than_can_be_kept_is_said_and_never_a_clean_list(self):
        with mock.patch.object(egress, "PROCESSES_KEPT", 50):
            self.table.procs.update({1000 + i: (SHELL, SHELL, "cc") for i in range(60)})
            self.tick()
            self.later(LONG_S)
            with self.assertRaisesRegex(egress.Unavailable, "more than 50 processes"):
                self.k.still_running()


class ReceiptSaysHowManyProcesses(base.KernelFixture):
    def test_a_refusing_monitors_receipt_says_it_too(self):
        refusing = egress.RefusingMonitor.__new__(egress.RefusingMonitor)
        refusing.__dict__.update(self.m.__dict__, proofs=[], refusals={})
        with mock.patch.object(egress.RefusingMonitor, "refused", return_value=[]), \
                mock.patch.object(egress.RefusingMonitor, "refusal_log", return_value={}):
            said = refusing.field("clean", None)["processes"]
        self.assertEqual(said, {"seen": self.k.procs.seen, "most_kept": self.k.procs.most})

    def test_a_table_that_opened_and_gave_no_process_says_none_and_never_a_count_of_nothing(self):
        self.k.procs.seen = self.k.procs.most = 0
        self.assertIsNone(self.m.field("unmeasured", "a stand in")["processes"])

    def test_a_run_whose_process_table_was_never_read_says_none(self):
        self.k.procs = None
        self.assertIsNone(self.m.field("unmeasured", "a stand in")["processes"])


if __name__ == "__main__":
    unittest.main()
