import json
import os
import sys
import tempfile
import unittest
import unittest.mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import run_session  # noqa: E402

NOW = 1767225700.0
SUPERVISOR, SERVE = 100, 200


class Table:
    def __init__(self):
        self.procs = {1: (0, "launchd"), SUPERVISOR: (1, "python3"), SERVE: (SUPERVISOR, "sh")}
        self.starts = {1: "1767225000.000001", SUPERVISOR: "1767225600.000001", SERVE: "1767225601.000001"}
        self.unreadable, self.fails = set(), None

    def spawn(self, pid, parent, name="helper", started=None):
        self.procs[pid] = (parent, name)
        self.starts[pid] = started or "%d.000001" % (NOW - 10 + pid % 7)

    def exits(self, pid):
        self.procs.pop(pid)
        self.starts.pop(pid)
        for child, (parent, name) in list(self.procs.items()):
            if parent == pid:
                self.procs[child] = (1, name)

    def listing(self):
        if self.fails:
            raise OSError(self.fails)
        return dict(self.procs)

    def started(self, pid):
        if pid in self.unreadable:
            raise OSError("sysctl said no")
        return self.starts.get(pid)


class LineageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.rdir = os.path.join(self.tmp.name, "receipts", "20260101T000000Z-0000000-abcdef")
        os.makedirs(run_session.egress.kept_folder(self.rdir))
        self.table = Table()

    def lineage(self):
        return run_session.Lineage(self.rdir, table=self.table.listing, started=self.table.started,
                                   clock=lambda: NOW)

    def tied(self, lineage):
        return sorted((m["pid"], m["whose"]) for m in lineage.listed())

    def on_disk(self):
        with open(run_session.kept(self.rdir, run_session.LINEAGE)) as f:
            return json.load(f)

    def a_listed(self, pid, whose="run"):
        return ({"pid": pid, "process": "listed", "whose": whose}, self.table.starts[pid])

    def test_what_a_process_the_run_started_starts_is_tied_and_stays_tied_once_its_parent_has_gone(self):
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        self.table.spawn(300, SERVE)
        self.table.spawn(301, 300)
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run"), (300, "run"), (301, "run")])
        self.table.exits(300)
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run"), (301, "run")])
        self.assertEqual(sorted(m["pid"] for m in self.on_disk()["members"]), [SERVE, 301])

    def test_a_process_once_listed_by_its_mark_stays_tied_once_it_clears_its_environment(self):
        self.table.spawn(400, 1)
        lineage = self.lineage()
        lineage.grow([self.a_listed(400)])
        self.table.spawn(401, 400)
        lineage.grow([])
        self.assertEqual(self.tied(lineage), [(400, "run"), (401, "run")])

    def test_setups_late_helpers_are_tied_as_setups_through_the_record(self):
        self.table.spawn(500, SUPERVISOR, "sh")
        lineage = self.lineage()
        lineage.tie(500, "setup", "setup")
        self.table.spawn(501, 500)
        lineage.grow()
        self.table.exits(500)
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(501, "setup")])

    def test_nothing_is_tied_through_launchd_or_through_a_parent_above_the_runs_own_processes(self):
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        self.table.spawn(600, 1)
        self.table.spawn(601, SUPERVISOR, "log")
        self.table.spawn(602, 601)
        lineage.grow([({"pid": 1, "process": "launchd", "whose": "run"}, self.table.starts[1])])
        self.assertEqual(self.tied(lineage), [(SERVE, "run")])

    def test_a_number_another_process_holds_now_is_dropped_and_ties_nothing_below_it(self):
        self.table.spawn(700, SERVE)
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        lineage.grow()
        self.table.exits(700)
        self.table.spawn(700, 1, "stranger", started="%d.000002" % NOW)
        self.table.spawn(701, 700)
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run")])

    def test_a_child_that_started_after_the_listing_is_not_tied_by_the_number_it_had_in_it(self):
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        self.table.spawn(800, SERVE, started="%d.000001" % (NOW + 1))
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run")])

    def test_a_child_whose_start_cannot_be_read_is_not_tied_and_is_named_as_unread(self):
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        self.table.spawn(900, SERVE, "daemon")
        self.table.unreadable.add(900)
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run")])
        self.assertEqual([(e["pid"], e["process"]) for e in lineage.unread], [(900, "daemon")])
        self.assertIn("sysctl said no", lineage.unread[0]["why"])
        self.assertEqual([e["pid"] for e in self.on_disk()["unread"]], [900])

    def test_a_root_whose_start_cannot_be_read_is_named_as_unread_and_never_tied(self):
        self.table.spawn(950, SUPERVISOR, "sh")
        self.table.unreadable.add(950)
        lineage = self.lineage()
        lineage.tie(950, "setup", "setup")
        self.assertEqual(self.tied(lineage), [])
        self.assertEqual([e["pid"] for e in lineage.unread], [950])

    def test_a_listing_that_fails_keeps_the_last_good_record_and_says_so(self):
        self.table.spawn(1000, SERVE)
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        lineage.grow()
        self.table.fails = "ps could not list processes: a stand in"
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run"), (1000, "run")])
        self.assertIn("a stand in", lineage.failure())
        said = self.on_disk()
        self.assertEqual(sorted(m["pid"] for m in said["members"]), [SERVE, 1000])
        self.assertIn("a stand in", said["later"])
        self.table.fails = None
        lineage.grow()
        self.assertIsNone(lineage.failure())

    def test_a_later_process_reads_the_record_the_supervisor_kept(self):
        self.table.spawn(1100, SERVE)
        first = self.lineage()
        first.tie(SERVE, "run", "serve")
        first.grow()
        self.assertEqual(self.tied(self.lineage()), [(SERVE, "run"), (1100, "run")])

    def unreadable_record(self, text):
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            f.write(text)
        lineage = self.lineage()
        self.assertEqual(lineage.listed(), [])
        self.assertIn(run_session.LINEAGE, lineage.failure())

    def test_a_record_that_is_not_whole_ties_nothing_and_says_so(self):
        self.unreadable_record('{"members": [{"pid": 3')

    def test_a_record_naming_launchd_ties_nothing_and_says_so(self):
        self.unreadable_record(json.dumps({"members": [{"pid": 1, "process": "launchd", "whose": "run",
                                                         "started": self.table.starts[1]}]}))

    def test_a_record_naming_a_part_no_run_has_ties_nothing_and_says_so(self):
        self.unreadable_record(json.dumps({"members": [{"pid": SERVE, "process": "sh", "whose": "serve",
                                                         "started": self.table.starts[SERVE]}]}))

    def test_a_record_that_is_not_text_ties_nothing_and_says_so(self):
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "wb") as f:
            f.write(b'{"members": [], "at": "\xff"}')
        lineage = self.lineage()
        self.assertIn(run_session.LINEAGE, lineage.failure())

    def test_a_stop_whose_monitor_cannot_list_goes_by_the_record_and_takes_no_earlier_mark_unread(self):
        class MonitorThatCannotList:
            mark_unread = [{"pid": 4321, "process": "sleep", "why": "an earlier second's"}]

            def still_running(inner):
                raise run_session.egress.Unavailable("the process table could not be read: a stand in")

        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: lineage}):
            pinned, entries, unread, why, short, measured = run_session.list_started(self.rdir, MonitorThatCannotList())
        self.assertEqual((sorted(pinned), why, measured), ([SERVE], None, None))
        self.assertIn("a stand in", short)

    def test_a_record_with_no_process_the_run_started_lists_nothing_without_a_listing(self):
        self.table.fails = "a listing nobody needed"
        lineage = self.lineage()
        lineage.grow()
        self.assertEqual((lineage.listed(), lineage.failure()), ([], None))


if __name__ == "__main__":
    unittest.main()
