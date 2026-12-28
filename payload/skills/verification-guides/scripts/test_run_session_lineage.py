import fcntl
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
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


class MonitorListingNothing:
    mark_unread = []

    def still_running(self):
        return []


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

    def test_a_process_the_record_pinned_is_not_also_named_as_one_nothing_pinned(self):
        table = self.table
        table.spawn(300, SERVE)

        class MonitorThatMissedAStart:
            mark_unread = []

            def still_running(inner):
                return [({"pid": 300, "name": "helper"}, "run")]

        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: lineage}), \
                unittest.mock.patch.object(run_session, "process_started", table.started):
            pinned, entries, unread = run_session.list_started(self.rdir, MonitorThatMissedAStart())[:3]
        self.assertEqual(pinned.get(300), table.starts[300])
        self.assertEqual(unread, [])

    def test_two_writers_of_one_record_keep_each_others_processes(self):
        self.table.spawn(500, SUPERVISOR, "sh")
        supervisor, start = self.lineage(), self.lineage()
        supervisor.tie(SERVE, "run", "serve")
        start.tie(500, "command", "ready")
        self.table.spawn(501, 500)
        supervisor.grow()
        self.assertEqual(self.tied(supervisor), [(SERVE, "run"), (500, "command"), (501, "command")])
        start.tie(500, "command", "ready")
        self.assertEqual(sorted(m["pid"] for m in self.on_disk()["members"]), [SERVE, 500, 501])

    def test_a_writer_waits_for_the_other_and_rereads_the_record_before_it_writes(self):
        self.table.spawn(500, SUPERVISOR, "sh")
        writer = self.lineage()
        lock = os.open(run_session.kept(self.rdir, run_session.LINEAGE_HELD), os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(lock, fcntl.LOCK_EX)
        t = threading.Thread(target=writer.tie, args=(500, "setup", "setup"), daemon=True)
        t.start()
        other = {"pid": SERVE, "process": "serve", "started": self.table.starts[SERVE], "whose": "run"}
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            json.dump({"members": [other], "unread": [], "at": None, "later": None}, f)
        fcntl.flock(lock, fcntl.LOCK_UN)
        os.close(lock)
        t.join(30)
        self.assertEqual(sorted(m["pid"] for m in self.on_disk()["members"]), [SERVE, 500])

    def test_a_root_that_could_not_be_pinned_stays_named_until_it_has_gone(self):
        self.table.spawn(950, SUPERVISOR, "sh")
        self.table.unreadable.add(950)
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        lineage.tie(950, "setup", "setup")
        lineage.grow()
        self.assertEqual([e["pid"] for e in lineage.unread], [950])
        self.table.unreadable.discard(950)
        self.table.exits(950)
        lineage.grow()
        self.assertEqual(lineage.unread, [])

    def test_an_unpinned_process_that_has_gone_or_whose_number_another_holds_is_no_longer_named(self):
        self.table.spawn(960, 1, "stranger", started="%d.000001" % (NOW - 1))
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            json.dump({"members": [], "at": None, "later": None, "unread": [
                {"pid": 960, "process": "daemon", "whose": "run", "why": "a stand in", "seen": NOW - 100},
                {"pid": 961, "process": "daemon", "whose": "run", "why": "a stand in", "seen": NOW - 100}]}, f)
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: self.lineage()}):
            unread = run_session.list_started(self.rdir, MonitorListingNothing())[2]
        self.assertEqual(unread, [])

    def test_a_listing_that_hangs_keeps_no_other_thread_from_the_record(self):
        listing, release = threading.Event(), threading.Event()
        self.addCleanup(release.set)

        def hangs():
            listing.set()
            release.wait(60)
            return dict(self.table.procs)

        lineage = run_session.Lineage(self.rdir, table=hangs, started=self.table.started, clock=lambda: NOW)
        lineage.tie(SERVE, "run", "serve")
        walk = threading.Thread(target=lineage.grow, daemon=True)
        walk.start()
        self.assertTrue(listing.wait(30))
        self.table.spawn(500, SUPERVISOR, "sh")
        tie = threading.Thread(target=lineage.tie, args=(500, "setup", "setup"), daemon=True)
        tie.start()
        tie.join(30)
        self.assertFalse(tie.is_alive(), "a hung listing kept another thread from the record")
        release.set()
        walk.join(30)

    def test_a_project_command_is_walked_at_once_and_again_once_it_has_ended(self):
        done, walks = threading.Event(), []

        class Counted:
            def grow(inner):
                walks.append(done.is_set())
                done.set()

        with unittest.mock.patch.object(run_session, "lineage_of", lambda rdir: Counted()), \
                unittest.mock.patch.object(run_session, "COMMAND_WALK_S", 3600):
            t = threading.Thread(target=run_session.keep_lineage, args=(self.rdir, done), daemon=True)
            t.start()
            t.join(30)
        self.assertFalse(t.is_alive())
        self.assertEqual(walks, [False, True])

    def test_a_process_tied_while_a_listing_is_taken_stays_tied(self):
        lineage = None

        def listing():
            before = dict(self.table.procs)
            self.table.spawn(500, SUPERVISOR, "sh")
            lineage.tie(500, "command", "stop")
            return before

        lineage = run_session.Lineage(self.rdir, table=listing, started=self.table.started, clock=lambda: NOW)
        lineage.tie(SERVE, "run", "serve")
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run"), (500, "command")])
        self.assertEqual(sorted(m["pid"] for m in self.on_disk()["members"]), [SERVE, 500])
        self.table.spawn(501, 500)
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run"), (500, "command"), (501, "command")])

    def test_a_root_named_unread_while_a_listing_is_taken_stays_named(self):
        lineage = None

        def listing():
            before = dict(self.table.procs)
            self.table.spawn(950, SUPERVISOR, "sh")
            self.table.unreadable.add(950)
            lineage.tie(950, "setup", "setup")
            return before

        lineage = run_session.Lineage(self.rdir, table=listing, started=self.table.started, clock=lambda: NOW)
        lineage.tie(SERVE, "run", "serve")
        lineage.grow()
        self.assertEqual([e["pid"] for e in lineage.unread], [950])
        self.assertEqual([e["pid"] for e in self.on_disk()["unread"]], [950])

    def test_a_child_that_started_while_the_listing_was_taken_is_not_tied_by_it(self):
        clock = [NOW]

        def listing():
            self.table.spawn(800, SERVE, started="%.6f" % (NOW + 0.5))
            clock[0] = NOW + 1
            return dict(self.table.procs)

        lineage = run_session.Lineage(self.rdir, table=listing, started=self.table.started, clock=lambda: clock[0])
        lineage.tie(SERVE, "run", "serve")
        lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run")])

    def test_a_project_command_returns_only_once_its_last_walk_is_done(self):
        walks = []

        class Slow:
            def tie(inner, pid, whose, process):
                return True

            def grow(inner):
                threading.Event().wait(0.2)
                walks.append(True)

        rec = {"worktree": self.tmp.name}
        with unittest.mock.patch.object(run_session, "lineage_of", lambda rdir: Slow()), \
                unittest.mock.patch.object(run_session.egress, "no_sandbox_here", return_value="a stand in"), \
                unittest.mock.patch.object(run_session, "tell_command", lambda *a: None):
            code, _ = run_session.run_project_command(self.rdir, rec, "true", 30)
            walked = len(walks)
        self.assertEqual(code, 0)
        self.assertGreaterEqual(walked, 2, "the command returned before its last walk was in the record")

    def test_a_listing_of_parents_or_of_processes_is_given_a_time_limit(self):
        asked = []

        def ps(args, **kw):
            asked.append(kw.get("timeout"))
            return subprocess.CompletedProcess(args, 0, stdout="1 0 Ss launchd\n", stderr="")

        with unittest.mock.patch.object(run_session.subprocess, "run", ps):
            run_session.parent_table()
            run_session.running_pids()
        self.assertEqual(asked, [run_session.PS_MAX_S, run_session.PS_MAX_S])

    def test_the_last_list_is_written_though_the_record_cannot_be_grown(self):
        listing, release, done = threading.Event(), threading.Event(), threading.Event()
        self.addCleanup(release.set)
        self.addCleanup(done.set)

        def hangs():
            listing.set()
            release.wait(60)
            return dict(self.table.procs)

        lineage = run_session.Lineage(self.rdir, table=hangs, started=self.table.started, clock=lambda: NOW)
        lineage.tie(SERVE, "run", "serve")
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: lineage}), \
                unittest.mock.patch.object(run_session, "LIST_WRITE_S", 0.01):
            keeper = threading.Thread(target=run_session.keep_list, args=(self.rdir, MonitorListingNothing(), done),
                                      daemon=True)
            keeper.start()
            self.assertTrue(listing.wait(30))
            written = os.path.exists(run_session.kept(self.rdir, run_session.LAST_LIST))
            done.set()
            release.set()
            keeper.join(30)
        self.assertTrue(written, "a listing that hung kept the last list from being written")

    def test_a_stop_whose_monitor_cannot_list_names_what_the_record_could_not_pin(self):
        class MonitorThatCannotList:
            def still_running(inner):
                raise run_session.egress.Unavailable("the process table could not be read: a stand in")

        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            json.dump({"members": [], "at": None, "later": None, "unread": [
                {"pid": SERVE, "process": "daemon", "whose": "run", "why": "a stand in", "seen": NOW}]}, f)
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: self.lineage()}):
            pinned, entries, unread, why, short, measured = run_session.list_started(self.rdir, MonitorThatCannotList())
        self.assertEqual((pinned, why), ({}, None))
        self.assertEqual([e["pid"] for e in unread], [SERVE])
        self.assertIn("a stand in", short)

    def test_a_tie_says_whether_the_record_on_disk_names_the_process(self):
        self.table.spawn(950, SUPERVISOR, "sh")
        self.table.unreadable.add(950)
        lineage = self.lineage()
        self.assertTrue(lineage.tie(SERVE, "run", "serve"))
        self.assertTrue(lineage.tie(950, "setup", "setup"))
        self.assertFalse(lineage.tie(4242, "setup", "setup"), "a process with no start time was said to be named")
        shutil.rmtree(run_session.egress.kept_folder(self.rdir))
        self.table.spawn(500, SUPERVISOR, "sh")
        with unittest.mock.patch.object(run_session, "say"):
            self.assertFalse(lineage.tie(500, "setup", "setup"), "a record that could not be written was said to name it")

    def test_tying_a_root_says_whether_the_record_names_it(self):
        class Refusing:
            def tie(inner, pid, whose, process):
                raise RuntimeError("a stand in")

        class Unwritten:
            def tie(inner, pid, whose, process):
                return False

        with unittest.mock.patch.object(run_session, "lineage_of", lambda rdir: Refusing()), \
                unittest.mock.patch.object(run_session, "say"):
            self.assertFalse(run_session.tie_root(self.rdir, 500, "setup", "setup"))
        with unittest.mock.patch.object(run_session, "lineage_of", lambda rdir: Unwritten()):
            self.assertFalse(run_session.tie_root(self.rdir, 500, "setup", "setup"))
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: self.lineage()}):
            self.assertTrue(run_session.tie_root(self.rdir, SERVE, "run", "serve"))

    def ps_of(self, slow):
        def ps(args, **kw):
            if slow[0] and "timeout" in kw:
                raise subprocess.TimeoutExpired(args, kw["timeout"])
            if slow[0]:
                return subprocess.CompletedProcess(args, 0, stdout="1 0 Ss launchd\n1 Ss\n", stderr="")
            if "ppid=" in " ".join(args):
                said = "".join("%d %d S %s\n" % (pid, parent, name) for pid, (parent, name) in self.table.procs.items())
            else:
                said = "".join("%d S\n" % pid for pid in self.table.procs)
            return subprocess.CompletedProcess(args, 0, stdout=said, stderr="")
        return ps

    def test_a_ps_that_runs_out_of_time_is_a_failed_walk_that_keeps_the_last_good_record(self):
        slow = [False]
        lineage = run_session.Lineage(self.rdir, started=self.table.started, clock=lambda: NOW)
        self.table.spawn(300, SERVE)
        with unittest.mock.patch.object(run_session.subprocess, "run", self.ps_of(slow)):
            lineage.tie(SERVE, "run", "serve")
            lineage.grow()
            slow[0] = True
            lineage.grow()
        self.assertEqual(self.tied(lineage), [(SERVE, "run"), (300, "run")])
        self.assertIn("TimeoutExpired", lineage.failure())
        said = self.on_disk()
        self.assertEqual(sorted(m["pid"] for m in said["members"]), [SERVE, 300])
        self.assertIn("TimeoutExpired", said["later"])

    def test_a_ps_that_runs_out_of_time_leaves_an_unpinned_process_named_and_says_so(self):
        entries = [{"pid": 4321, "process": "sleep", "why": "a stand in"}]
        with unittest.mock.patch.object(run_session.subprocess, "run", self.ps_of([True])):
            still = run_session.still_unread(entries)
        self.assertEqual([e["pid"] for e in still], [4321])
        self.assertIn("timed out", still[0]["why"])

    def test_an_unpinned_process_whose_number_a_later_process_holds_is_no_longer_named(self):
        me = os.getpid()
        started = run_session.os_clock.on_wall(float(run_session.process_started(me)))
        before = {"pid": me, "process": "sleep", "why": "a stand in", "seen": started - 100}
        after = {"pid": me, "process": "sleep", "why": "a stand in", "seen": started + 1}
        self.assertEqual(run_session.still_unread([before]), [])
        self.assertEqual(run_session.still_unread([after]), [after])

    def test_an_entry_whose_start_cannot_be_read_is_kept_with_when_it_was_written(self):
        with unittest.mock.patch.object(run_session, "process_started", side_effect=OSError("sysctl said no")), \
                unittest.mock.patch.object(run_session.time, "time", return_value=NOW):
            said = run_session.with_starts([{"pid": 4321, "process": "sleep", "why": "a stand in"}])
        self.assertEqual(said, [{"pid": 4321, "process": "sleep", "why": "a stand in", "seen": NOW}])

    def test_a_record_on_disk_that_cannot_be_read_is_never_written_over(self):
        garbage = '{"members": [{"pid": 3'
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            f.write(garbage)
        lineage = self.lineage()
        self.assertFalse(lineage.tie(SERVE, "run", "serve"))
        lineage.grow()
        with open(run_session.kept(self.rdir, run_session.LINEAGE)) as f:
            self.assertEqual(f.read(), garbage)
        self.assertIn(run_session.LINEAGE, lineage.failure())

    def test_a_record_the_other_writer_left_unreadable_is_kept_and_named_as_not_whole(self):
        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        garbage = '{"members": "not a list"}'
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            f.write(garbage)
        lineage.grow()
        with open(run_session.kept(self.rdir, run_session.LINEAGE)) as f:
            self.assertEqual(f.read(), garbage)
        self.assertIn(run_session.LINEAGE, lineage.failure())
        self.table.spawn(500, SUPERVISOR, "sh")
        other = {"pid": 500, "process": "ready", "started": self.table.starts[500], "whose": "command"}
        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            json.dump({"members": [other], "unread": [], "at": None, "later": None}, f)
        lineage.grow()
        self.assertIsNone(lineage.failure())
        self.assertEqual(sorted(m["pid"] for m in self.on_disk()["members"]), [SERVE, 500])

    def test_a_stop_whose_monitor_cannot_list_says_the_record_could_not_be_read_too(self):
        class MonitorThatCannotList:
            def still_running(inner):
                raise run_session.egress.Unavailable("the process table could not be read: a stand in")

        with open(run_session.kept(self.rdir, run_session.LINEAGE), "w") as f:
            f.write('{"members": [{"pid": 3')
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: self.lineage()}):
            said = run_session.list_started(self.rdir, MonitorThatCannotList())
        self.assertIsNone(said[0])
        self.assertIn("a stand in", said[3])
        self.assertIn(run_session.LINEAGE, said[3])

    def test_a_stop_whose_monitor_cannot_list_says_the_record_could_not_be_kept_too(self):
        class MonitorThatCannotList:
            def still_running(inner):
                raise run_session.egress.Unavailable("the process table could not be read: a stand in")

        lineage = self.lineage()
        lineage.tie(SERVE, "run", "serve")
        self.table.fails = "a listing that failed"
        with unittest.mock.patch.dict(run_session.LINEAGES, {self.rdir: lineage}):
            short = run_session.list_started(self.rdir, MonitorThatCannotList())[4]
        self.assertIn("a stand in", short)
        self.assertIn("a listing that failed", short)

    def test_a_record_with_no_process_the_run_started_lists_nothing_without_a_listing(self):
        self.table.fails = "a listing nobody needed"
        lineage = self.lineage()
        lineage.grow()
        self.assertEqual((lineage.listed(), lineage.failure()), ([], None))


WALL_CLOCKS = (("the same as the kernel's", 0.0), ("a year ahead of the kernel's", 365 * 86400.0),
               ("a day behind the kernel's", -86400.0))


class WallClockApartFromTheKernelsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.runs = 0

    def a_run(self):
        self.runs += 1
        rdir = os.path.join(self.tmp.name, "receipts", "20260101T000000Z-%07x-abcdef" % self.runs)
        os.makedirs(run_session.egress.kept_folder(rdir))
        return rdir, Table()

    def kernel_at(self, moment):
        return unittest.mock.patch.dict(os.environ, {"OS_CLOCK_NOW": "%.6f" % moment})

    tied = LineageTests.tied

    def test_a_child_that_started_before_the_look_is_tied_whatever_the_wall_clock_reads(self):
        for words, ahead in WALL_CLOCKS:
            with self.subTest(wall_clock=words), self.kernel_at(NOW):
                rdir, table = self.a_run()
                lineage = run_session.Lineage(rdir, table=table.listing, started=table.started,
                                              clock=lambda: NOW + ahead)
                lineage.tie(SERVE, "run", "serve")
                table.spawn(300, SERVE)
                lineage.grow()
                self.assertEqual(self.tied(lineage), [(SERVE, "run"), (300, "run")])

    def test_a_child_that_started_while_the_listing_was_taken_is_not_tied_whatever_the_wall_clock_reads(self):
        for words, ahead in WALL_CLOCKS:
            with self.subTest(wall_clock=words), self.kernel_at(NOW):
                rdir, table = self.a_run()
                kernel = [NOW]

                def listing():
                    table.spawn(800, SERVE, started="%.6f" % (NOW + 0.5))
                    kernel[0] = NOW + 1
                    os.environ["OS_CLOCK_NOW"] = "%.6f" % kernel[0]
                    return dict(table.procs)

                lineage = run_session.Lineage(rdir, table=listing, started=table.started,
                                              clock=lambda: kernel[0] + ahead)
                lineage.tie(SERVE, "run", "serve")
                lineage.grow()
                self.assertEqual(self.tied(lineage), [(SERVE, "run")])

    def a_root_named_unread(self, ahead):
        rdir, table = self.a_run()
        lineage = run_session.Lineage(rdir, table=table.listing, started=table.started, clock=lambda: NOW + ahead)
        table.spawn(950, SUPERVISOR, "sh", started="%.6f" % (NOW - 5))
        table.unreadable.add(950)
        lineage.tie(SERVE, "run", "serve")
        lineage.tie(950, "setup", "setup")
        table.unreadable.discard(950)
        return table, lineage

    def test_a_root_named_unread_stays_named_while_its_process_is_there_whatever_the_wall_clock_reads(self):
        for words, ahead in WALL_CLOCKS:
            with self.subTest(wall_clock=words), self.kernel_at(NOW):
                table, lineage = self.a_root_named_unread(ahead)
                lineage.grow()
                self.assertEqual([u["pid"] for u in lineage.unread], [950])

    def test_a_root_named_unread_is_dropped_once_a_later_process_holds_its_number_whatever_the_wall_clock_reads(self):
        for words, ahead in WALL_CLOCKS:
            with self.subTest(wall_clock=words), self.kernel_at(NOW):
                table, lineage = self.a_root_named_unread(ahead)
                table.starts[950] = "%.6f" % (NOW + 30)
                lineage.grow()
                self.assertEqual(lineage.unread, [])

    def test_an_unpinned_process_at_a_later_stop_is_judged_on_the_kernels_clock_whatever_the_wall_clock_reads(self):
        me = os.getpid()
        for words, ahead in WALL_CLOCKS:
            wall = run_session.time.time()
            kernel = wall - ahead
            entry = {"pid": me, "process": "a stand in", "why": "a stand in", "seen": wall - 100}
            with self.subTest(wall_clock=words), self.kernel_at(kernel):
                with unittest.mock.patch.object(run_session, "process_started", lambda pid: "%.6f" % (kernel - 1000)):
                    self.assertEqual(run_session.still_unread([entry]), [entry], "the process it was is still there")
                with unittest.mock.patch.object(run_session, "process_started", lambda pid: "%.6f" % (kernel - 10)):
                    self.assertEqual(run_session.still_unread([entry]), [], "a later process holds the number")

    def kernel_unreadable(self):
        return unittest.mock.patch.dict(os.environ, {"OS_CLOCK_NOW": "not a time"})

    def test_a_child_is_named_and_never_tied_where_the_systems_clock_cannot_be_read(self):
        with self.kernel_unreadable():
            rdir, table = self.a_run()
            lineage = run_session.Lineage(rdir, table=table.listing, started=table.started, clock=lambda: NOW)
            lineage.tie(SERVE, "run", "serve")
            table.spawn(300, SERVE)
            lineage.grow()
            self.assertEqual(self.tied(lineage), [(SERVE, "run")])
            self.assertEqual([u["pid"] for u in lineage.unread], [300])

    def test_a_root_named_unread_stays_named_where_the_systems_clock_cannot_be_read(self):
        with self.kernel_at(NOW):
            table, lineage = self.a_root_named_unread(0.0)
        table.starts[950] = "%.6f" % (NOW + 30)
        with self.kernel_unreadable():
            lineage.grow()
            self.assertEqual([u["pid"] for u in lineage.unread], [950])

    def test_an_unpinned_process_at_a_later_stop_stays_named_where_the_systems_clock_cannot_be_read(self):
        wall = run_session.time.time()
        entry = {"pid": os.getpid(), "process": "a stand in", "why": "a stand in", "seen": wall - 100}
        with self.kernel_unreadable(), \
                unittest.mock.patch.object(run_session, "process_started", lambda pid: "%.6f" % (wall - 10)):
            self.assertEqual(run_session.still_unread([entry]), [entry])


if __name__ == "__main__":
    unittest.main()
