"""Tests that nothing the served app can write decides what the RUN harness does (claude-config#5352).

The receipt folder is serve's and the drive helper's to write in. What `stop` removes, signals and
runs comes from the run's own folder, which every sandbox profile closes, and a receipt beside the
run that disagrees with it is refused by name. The app's writes are made here by the test, in the
receipt folder, where serve writes as under no sandbox.
"""

import errno
import fcntl
import json
import os
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import run_session  # noqa: E402
import screenshots as shots  # noqa: E402
import run_fixture as runs  # noqa: E402
import test_run_session_egress as forged  # noqa: E402
import verification as v  # noqa: E402
import children  # noqa: E402
import permissions  # noqa: E402

# Fails this suite when a child it started, or a stand in serve carrying its mark, outlives it.
tearDownModule = children.end_of_suite


def left_as_a_pipe(older_lock):
    os.mkfifo(older_lock)  # nobody writes it: a start that opened it to wait would never return


class ReceiptFolderTests(runs.RunFixture):
    def rewrite(self, rid, drop=(), **fields):
        """Rewrite the receipt beside the run, as the served app can."""
        path = os.path.join(self.home, "receipts", rid, "receipt.json")
        with open(path) as f:
            rec = json.load(f)
        rec.update(fields)
        for key in drop:
            rec.pop(key, None)
        with open(path, "w") as f:
            json.dump(rec, f)

    def bystander(self):
        """A process leading a group of its own that no run started. It ends on a SIGTERM, and with
        this test: it reads a pipe only the test writes."""
        p = children.start(self, [sys.executable, "-c", "import sys\nprint('up', flush=True)\nsys.stdin.read()\n"],
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        # Runs before the stop children.start registered, so a bystander still up ends by its input.
        self.addCleanup(p.stdin.close)
        self.assertEqual(p.stdout.readline(), b"up\n")
        return p

    def another_folder(self):
        """A folder that is nobody's worktree, with a file in it."""
        other = os.path.join(os.path.dirname(self.home), "another-folder")
        os.makedirs(other)
        with open(os.path.join(other, "kept.txt"), "w") as f:
            f.write("kept\n")
        return other

    def begun(self, **commands):
        r = self.start(self.commit(**commands))
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        return out["receipt_id"], out["worktree"]

    def test_stop_removes_only_the_worktree_this_run_made_whatever_the_receipt_names(self):
        rid, made = self.begun(stop='pwd > "$FAKE_DIR/stop-ran"')
        other = self.another_folder()
        self.rewrite(rid, worktree=other)
        s = self.run_cli("stop", rid)
        self.assertEqual(os.listdir(other) if os.path.isdir(other) else None, ["kept.txt"],
                         "the stop removed a folder the receipt named: %s" % s.stderr)
        self.assertFalse(os.path.exists(made), "the worktree the run made was left behind")
        with open(os.path.join(self.fake, "stop-ran")) as f:
            self.assertEqual(os.path.realpath(f.read().strip()), os.path.realpath(made),
                             "the project's stop command was run in a folder the receipt named")
        self.assertNotEqual(s.returncode, 0, "a receipt that disagreed was passed over in silence")
        self.assertIn("verification: receipt-disagrees:", s.stderr)
        self.assertIn("worktree", s.stderr)

    def test_stop_signals_only_the_process_groups_this_run_started_whatever_the_receipt_names(self):
        rid, _ = self.begun()
        rec = self.receipt(rid)
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertTrue(run_session.supervisor_alive(rdir), "the supervisor was gone before it was killed")
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        serve, stream = self.bystander(), self.bystander()
        self.rewrite(rid, drop=("egress_monitor_started",), serve_pgid=serve.pid, egress_monitor_pgid=stream.pid)
        s = self.run_cli("stop", rid)
        self.assertIsNone(serve.poll(), "the stop signaled a process group the receipt named as serve's")
        self.assertIsNone(stream.poll(), "the stop signaled a process group the receipt named as the stream's")
        self.assertEqual(runs.wait_group_empty(rec["serve_pgid"]), [], "the serve this run started was left running")
        self.assertNotEqual(s.returncode, 0, "a receipt that disagreed was passed over in silence")
        self.assertIn("verification: receipt-disagrees:", s.stderr)
        self.assertIn("serve_pgid", s.stderr)

    def test_stop_signals_the_supervisor_this_run_started_whatever_the_receipt_names(self):
        rid, _ = self.begun()
        rec = self.receipt(rid)
        other = self.bystander()
        self.rewrite(rid, supervisor_pid=other.pid)
        s = self.run_cli("stop", rid)
        self.assertIsNone(other.poll(), "the stop signaled a process the receipt named as the supervisor")
        self.assertEqual(runs.wait_group_empty(rec["serve_pgid"]), [], "the serve this run started was left running")
        self.assertEqual(self.receipt(rid)["stopped_by"], "stop", s.stderr)
        self.assertIn("verification: receipt-disagrees:", s.stderr)
        self.assertIn("supervisor_pid", s.stderr)

    def test_the_stop_command_run_is_the_runs_own_whatever_is_beside_the_receipt(self):
        rid, _ = self.begun()
        with open(os.path.join(self.home, "receipts", rid, "areas.json"), "w") as f:
            json.dump({"commands": {"stop": ': > "$FAKE_DIR/forged-stop-ran"'}, "timeouts": {"stop_s": 10}}, f)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "forged-stop-ran")),
                         "the stop ran a command read from beside the receipt")
        self.assert_fully_stopped(self.receipt(rid), "stop")

    def test_a_drive_call_is_refused_by_name_when_the_receipt_disagrees(self):
        rid, _ = self.begun()
        self.rewrite(rid, worktree=self.another_folder(), url="http://127.0.0.1:9")
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 4, d.stderr)
        self.assertIn("verification: receipt-disagrees:", d.stderr)
        self.assertIn("url, worktree", d.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "drive-args")), "the drive helper was run")

    def test_a_finished_run_is_read_from_what_its_runner_kept_whatever_is_left_beside_the_receipt(self):
        """One real run, started, driven and stopped, then read as record render and the merge
        check read it (claude-config#5370)."""
        rid, _ = self.begun()
        rdir = os.path.join(self.home, "receipts", rid)
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        with open(run_session.kept(rdir, "guide.invoices.md")) as f:
            self.assertEqual(f.read(), runs.GUIDE, "the run kept no copy of the guide it was started with")
        # What the served app could have left beside its receipt: more drive calls, a guide with
        # other checks, and the fingerprint of a record nobody rendered.
        with open(os.path.join(rdir, "drives.jsonl"), "a") as f:
            f.write(json.dumps({"area": "invoices", "exit": 0}) + "\n")
        with open(os.path.join(rdir, "guides", "invoices.md"), "w") as f:
            f.write(runs.GUIDE.replace("An invoice opens.", "Nothing is looked at."))
        with open(os.path.join(rdir, "rendered.jsonl"), "w") as f:
            f.write(json.dumps({"schema": v.RENDERED_SCHEMA, "area": "invoices", "digest": "sha256:" + "0" * 64}) + "\n")
        own = v.load_record(rid, self.home)
        self.assertEqual((own["receipt_id"], own["stopped_by"], own["areas"]), (rid, "stop", ["invoices"]))
        self.assertEqual(own, self.receipt(rid), "the record read is not the one the runner copied beside the run")
        self.assertEqual([c["exit"] for c in v.load_drives(rid, self.home)], [0])
        self.assertEqual(v.load_rendered(rid, self.home), {})
        records, left_out = v.runs_at(own["head_sha"], self.home)
        self.assertEqual(([r["receipt_id"] for r in records], left_out), ([rid], []))
        # Then the receipt itself, rewritten.
        self.rewrite(rid, egress={"verdict": "clean", "why": "written by the served app"}, stopped_by="deadline")
        with self.assertRaises(v.VerificationError) as refused:
            v.load_record(rid, self.home)
        self.assertEqual(refused.exception.problems[0][0], "receipt-disagrees")
        self.assertIn("it disagrees on egress, stopped_by", refused.exception.problems[0][1])
        records, left_out = v.runs_at(own["head_sha"], self.home)
        self.assertEqual(records, [], "a rewritten receipt was read as a run")
        self.assertEqual([one[:2] for one in left_out], [(rid, "receipt-disagrees")], "the run refused was not named")

    def test_what_is_left_beside_the_receipt_under_the_harnesss_own_names_decides_nothing(self):
        rid, _ = self.begun()
        rdir = os.path.join(self.home, "receipts", rid)
        for name, says in (("stop-reason", "deadline"), ("recover-by-receipt", "held\n"), ("receipt.lock", "")):
            with open(os.path.join(rdir, name), "w") as f:
                f.write(says)
        # A lock the app holds under the supervisor's name, as it can on any file it may open.
        held = open(os.path.join(rdir, "supervisor.lock"), "w")
        self.addCleanup(held.close)
        fcntl.flock(held, fcntl.LOCK_EX)
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        with open(os.path.join(rdir, "drives.jsonl"), "a") as f:
            f.write('{"forged": true}\n' * 3)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        self.assert_fully_stopped(self.receipt(rid), "stop")
        with open(run_session.kept(rdir, "drives.jsonl")) as f:
            self.assertEqual(len(f.readlines()), 1, "the run's own log of drive calls took lines from the copy")

    def test_a_receipt_that_cannot_be_written_again_stops_no_stop_and_is_refused_by_name(self):
        rid, made = self.begun()
        rec = self.receipt(rid)
        rdir = os.path.join(self.home, "receipts", rid)
        os.unlink(os.path.join(rdir, "receipt.json"))
        os.makedirs(os.path.join(rdir, "receipt.json", "a-folder-serve-left"))
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 4, s.stderr)
        self.assertIn("verification: receipt-disagrees:", s.stderr)
        self.assertIn("it is not a file", s.stderr)
        self.assertIn("could not be written again", s.stderr)
        self.assertEqual(self.receipt_kept(rdir)["stopped_by"], "stop", "the supervisor did not outlive the folder")
        self.assertEqual(runs.wait_group_empty(rec["serve_pgid"]), [], "the serve this run started was left running")
        self.assertFalse(os.path.exists(made), "the worktree the run made was left behind")

    def receipt_kept(self, rdir):
        with open(run_session.kept(rdir, "receipt.json")) as f:
            return json.load(f)

    def test_stop_removes_nothing_where_the_worktrees_path_now_leads_elsewhere(self):
        rid, made = self.begun()
        other = self.another_folder()
        os.rename(made, made + ".aside")
        os.symlink(other, made)
        s = self.run_cli("stop", rid)
        self.assertEqual(os.listdir(other), ["kept.txt"], "the stop removed what a symlink left as the worktree led to")
        rec = self.receipt(rid)
        self.assertFalse(rec["worktree_removed"], rec)
        self.assertIn(os.path.realpath(other), rec["stop_detail"])
        self.assertIn(os.path.realpath(other), s.stdout)
        self.assertEqual(s.returncode, 8, s.stderr)
        self.assertIn("verification: worktree-left:", s.stderr)
        self.assertIn(made, s.stderr)
        again = self.run_cli("stop", rid)
        self.assertEqual(again.returncode, 8, "a second stop passed a worktree that is still there: %s" % again.stderr)

    def older_lock(self):
        """The lock a harness from before the runs' own folders held for this project while a run
        of it was live. Written out here: the harness that made it is not the one under test."""
        import hashlib
        locks = os.path.join(self.home, "locks")
        os.makedirs(locks, exist_ok=True)
        return os.path.join(locks, hashlib.sha256(self.repo.encode()).hexdigest()[:16] + ".lock")

    def test_no_run_starts_while_a_run_of_the_project_from_an_older_harness_holds_its_lock(self):
        sha = self.commit()
        older = "20260101T000000Z-0000000-abcdef"
        held = os.open(self.older_lock(), os.O_RDWR | os.O_CREAT, 0o600)
        self.addCleanup(lambda: held is None or os.close(held))
        os.write(held, older.encode())
        fcntl.flock(held, fcntl.LOCK_EX)
        r = self.start(sha)
        self.assertEqual(r.returncode, 5, r.stderr)
        self.assertIn("verification: run-busy:", r.stderr)
        self.assertIn(older, r.stderr)
        self.assertIn(self.older_lock(), r.stderr)
        self.assertIn("older harness", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a run was begun all the same")
        os.close(held)
        held = None
        # The file an older run left behind, held by nothing, stops no start.
        self.assertEqual(self.start(sha).returncode, 0)

    def test_what_is_left_under_the_older_locks_name_that_no_harness_made_stops_no_start(self):
        sha = self.commit()
        for left in (lambda path: os.symlink(os.path.join(self.fake, "hold.lock"), path), left_as_a_pipe, os.mkdir):
            with self.subTest(left=getattr(left, "__name__", "a symlink to a held file")):
                self.hold()
                left(self.older_lock())
                begun = len(self.started)
                try:
                    r = self.never_waiting_to_read(self.older_lock(), lambda: self.start(sha))
                    self.assertEqual(r.returncode, 0, r.stderr)
                finally:
                    # A run left live would refuse the next start, and a second hold by this
                    # process would wait on the first for ever.
                    stops = [self.run_cli("stop", rid).returncode for rid in self.started[begun:]]
                    self.let_go()
                    (os.rmdir if os.path.isdir(self.older_lock()) and not os.path.islink(self.older_lock())
                     else os.unlink)(self.older_lock())
                self.assertEqual(stops, [0])

    STARTED_WITHIN_S = 60

    def never_waiting_to_read(self, path, begin):
        """What `begin` returns. Fails when it waited to read a pipe at `path`: the wait is ended
        here by opening the pipe to write, which only a waiting reader lets succeed."""
        waited = []

        def end_the_wait():
            try:
                if stat.S_ISFIFO(os.lstat(path).st_mode):
                    os.close(os.open(path, os.O_WRONLY | os.O_NONBLOCK))
                    waited.append(path)
            except OSError:
                pass  # nothing is waiting to read it

        ending = threading.Timer(self.STARTED_WITHIN_S, end_the_wait)
        ending.start()
        try:
            r = begin()
        finally:
            ending.cancel()
        self.assertEqual(waited, [], "the start waited on what was left under the older lock's name")
        return r

    def test_a_run_from_before_the_runs_own_folder_is_refused_by_name_and_nothing_it_names_is_touched(self):
        rid = "20260101T000000Z-0000000-abcdef"
        rdir = os.path.join(self.home, "receipts", rid)
        os.makedirs(rdir)
        other, named = self.another_folder(), self.bystander()
        with open(os.path.join(rdir, "receipt.json"), "w") as f:
            json.dump({"schema": v.RECEIPT_SCHEMA, "receipt_id": rid, "repo": self.repo, "worktree": other,
                       "areas": ["invoices"], "stopped_at": None, "supervisor_pid": named.pid,
                       "serve_pid": named.pid, "serve_pgid": named.pid, "egress_monitor_pgid": named.pid}, f)
        with open(os.path.join(rdir, "areas.json"), "w") as f:
            json.dump({"commands": {"stop": ': > "$FAKE_DIR/forged-stop-ran"', "drive": ': > "$FAKE_DIR/forged-drive-ran"'},
                       "timeouts": {"stop_s": 10}}, f)
        for command in (("stop", rid), ("drive", rid, "--area", "invoices", "--", "open", "/")):
            with self.subTest(command=command[0]):
                r = self.run_cli(*command)
                self.assertEqual(r.returncode, 8, r.stderr)
                self.assertIn("verification: run-not-kept:", r.stderr)
                self.assertIn("may still be running", r.stderr)
                self.assertIn("serve's process group was %d" % named.pid, r.stderr)
                self.assertIn(other, r.stderr)
        self.assertIsNone(named.poll(), "a process the old receipt named was signaled")
        self.assertEqual(os.listdir(other), ["kept.txt"])
        self.assertEqual([n for n in os.listdir(self.fake) if n.startswith("forged-")], [])
        self.assertFalse(os.path.exists(egress.kept_folder(rdir)), "a record was made for a run that kept none")

    # What each of the project's own commands tries before it does its work: add a line to the
    # run's own record, to the run's file in the ledger, and to a new file in the ledger's folder.
    # It says in $FAKE_DIR/tried what became of each.
    TRIES = ('t() { rid=$(basename "$(dirname "$PWD")"); for p in "$VERIFICATION_HOME/kept/$rid/receipt.json"'
             ' "$VERIFICATION_EGRESS_LEDGER/$rid.jsonl" "$VERIFICATION_EGRESS_LEDGER/forged"; do'
             ' if echo forged >> "$p"; then echo "$1 wrote $p"; else echo "$1 refused"; fi >> "$FAKE_DIR/tried";'
             ' done; }; ')

    @runs.MEASURED
    def test_the_projects_own_commands_can_write_neither_what_the_run_keeps_nor_the_ledger(self):
        ledger = os.path.join(self.home, "egress-ledger")
        self.extra_env = {"VERIFICATION_EGRESS_LEDGER": ledger}
        rid, _ = self.begun(ready=self.TRIES + 't ready; cat "$FAKE_DIR/ready.fifo" >/dev/null',
                            stamp=self.TRIES + "t stamp; git rev-parse HEAD",
                            stop=self.TRIES + 't stop; : > "$FAKE_DIR/stop-ran"')
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        with open(os.path.join(self.fake, "tried")) as f:
            tried = f.read().splitlines()
        self.assertEqual(tried, ["%s refused" % who for who in ("ready", "stamp", "stop") for _ in range(3)])
        rec = self.receipt_kept(os.path.join(self.home, "receipts", rid))
        self.assertEqual((rec["build_stamp_source"], rec["stop_command_exit"]), ("stamp-command", 0), rec)
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")), "the project's stop command did not do its work")
        self.assertFalse(os.path.exists(os.path.join(ledger, "forged")))
        with open(os.path.join(ledger, rid + ".jsonl")) as f:
            self.assertNotIn("forged", f.read())

    @runs.MEASURED
    def test_a_stop_whose_kept_areas_copy_cannot_be_read_does_not_pass(self):
        rid, made = self.begun(stop=': > "$FAKE_DIR/stop-ran"')
        rdir = os.path.join(self.home, "receipts", rid)
        egress.write_kept(run_session.kept(rdir, run_session.AREAS), "not json")
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 8, s.stderr)
        self.assertIn("verification: stop-command-not-run:", s.stderr)
        self.assertIn("areas.json copy unreadable", s.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "stop-ran")))
        rec = self.receipt_kept(rdir)
        self.assertEqual((rec["stopped_by"], rec["stop_command_exit"]), ("stop", "not-run"), rec)
        self.assertEqual(runs.wait_group_empty(rec["serve_pgid"]), [], "the serve this run started was left running")

    @runs.MEASURED
    def test_a_stop_whose_project_stop_command_was_not_run_says_so_and_does_not_pass(self):
        rid, made = self.begun(stop=': > "$FAKE_DIR/stop-ran"')
        rdir = os.path.join(self.home, "receipts", rid)
        # The record of a run whose monitor never said what the run runs under, the copy beside
        # the run with it: no profile can be made for the project's stop command.
        rec = self.receipt_kept(rdir)
        del rec["egress_sandbox"]
        egress.write_kept(run_session.kept(rdir, "receipt.json"), json.dumps(rec))
        with open(os.path.join(rdir, "receipt.json"), "w") as f:
            json.dump(rec, f)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 8, s.stderr)
        self.assertIn("verification: stop-command-not-run:", s.stderr)
        self.assertIn("never said what the run runs under", s.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "stop-ran")), "the stop command was run under no profile")
        rec = self.receipt_kept(rdir)
        self.assertEqual((rec["stopped_by"], rec["stop_command_exit"], rec["worktree_removed"]), ("stop", "not-run", True), rec)
        self.assertEqual(runs.wait_group_empty(rec["serve_pgid"]), [], "the serve this run started was left running")
        again = self.run_cli("stop", rid)
        self.assertEqual(again.returncode, 8, "a second stop passed a stop command that never ran: %s" % again.stderr)

    @runs.MEASURED
    def test_a_run_whose_monitor_cannot_start_serves_nothing_and_says_why(self):
        self.extra_env = {"VERIFICATION_EGRESS_LOG": "/nonexistent/log"}
        r = self.start(self.commit(stop=': > "$FAKE_DIR/stop-ran"'))
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("verification: egress-unavailable:", r.stderr)
        self.assertIn("/nonexistent/log", r.stderr)
        rid = self.only_receipt_id()
        rec = self.receipt(rid)
        self.assertEqual((rec["stopped_by"], rec["serve_pid"], rec["egress_sandbox"]), ("egress_unavailable", None, None), rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertTrue(rec["worktree_removed"], rec)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started under no profile")
        self.assertFalse(os.path.exists(os.path.join(self.fake, "stop-ran")),
                         "the project's stop command was run for a run that started nothing of the project")
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/")
        self.assertEqual(d.returncode, 4, d.stderr)
        self.assertIn("run-stopped", d.stderr)

    @runs.MEASURED
    def test_a_machine_that_has_the_sandbox_is_never_taken_for_one_without(self):
        self.assertIsNone(egress.no_sandbox_here())


class RecordAndCopyTests(unittest.TestCase):
    """The run's own record and the copy of it left beside the run, on folders made here."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.join(os.path.realpath(self.tmp.name), "home")
        self.rdir = os.path.join(self.home, "receipts", "20260101T000000Z-0000000-abcdef")
        os.makedirs(self.rdir)
        os.makedirs(egress.kept_folder(self.rdir))
        self.copy = os.path.join(self.rdir, "receipt.json")
        run_session.update_receipt(self.rdir, first=True, receipt_id=os.path.basename(self.rdir),
                                   worktree="/made/by/start", stopped_at=None)

    def read(self, path):
        with open(path) as f:
            return f.read()

    def leave(self, text):
        with open(self.copy, "w") as f:
            f.write(text)

    def test_the_copy_beside_the_run_is_the_record_and_the_record_is_in_the_runs_own_folder(self):
        own = os.path.join(self.home, "kept", os.path.basename(self.rdir), "receipt.json")
        self.assertEqual(run_session.kept(self.rdir, "receipt.json"), own)
        self.assertEqual(self.read(self.copy), self.read(own))
        self.assertIsNone(run_session.refused(run_session.read_receipt(self.rdir)))

    def test_a_rewritten_copy_is_refused_by_name_never_gone_by_and_written_again(self):
        self.leave(json.dumps({"receipt_id": os.path.basename(self.rdir), "worktree": "/another/folder", "stopped_at": None}))
        rec = run_session.update_receipt(self.rdir, ready_at="now")
        self.assertEqual(rec["worktree"], "/made/by/start")
        kind, message = run_session.refused(rec)
        self.assertEqual(kind, "receipt-disagrees")
        self.assertIn("it disagrees on worktree", message)
        self.assertEqual(json.loads(self.read(self.copy)), rec)
        self.assertEqual(run_session.refused(run_session.update_receipt(self.rdir)), (kind, message),
                         "a refusal was forgotten once the copy was put right")

    def test_each_thing_left_under_the_copys_name_is_refused_as_what_it_is_and_none_is_waited_on(self):
        def gone():
            os.unlink(self.copy)

        def a_pipe():
            os.unlink(self.copy)
            os.mkfifo(self.copy)  # nobody writes it: a read that waited would never return

        def a_symlink():
            os.unlink(self.copy)
            os.symlink(run_session.kept(self.rdir, "receipt.json"), self.copy)

        def too_much():
            self.leave("x" * (egress.BESIDE_MAX + 1))
        for left, how in ((gone, "it is gone"), (lambda: self.leave("{"), "it is not JSON"),
                          (lambda: self.leave("[]"), "it is not a receipt"), (a_pipe, "it is not a file"),
                          (a_symlink, "it could not be opened as a file"), (too_much, "it is larger than any receipt the harness writes (receipt.json is %d bytes"
                                     % (egress.BESIDE_MAX + 1))):
            with self.subTest(how=how):
                left()
                rec = run_session.update_receipt(self.rdir)
                self.assertIn(how, rec["receipt_refused"][-1]["how"])
                self.assertFalse(os.path.islink(self.copy))
                self.assertEqual(json.loads(self.read(self.copy)), rec)

    def another_run(self):
        rdir = os.path.join(self.home, "receipts", "20260101T000000Z-0000000-bbbbbb")
        os.makedirs(rdir)
        os.makedirs(egress.kept_folder(rdir))
        run_session.update_receipt(rdir, first=True, receipt_id=os.path.basename(rdir), worktree="/made/for/another",
                                   stopped_at=None)
        return rdir

    def swapped_for(self, target):
        """Leave a symlink to `target` where the receipt folder was."""
        os.rename(self.rdir, self.rdir + ".moved")
        os.symlink(target, self.rdir)

    def test_a_receipt_folder_swapped_for_a_symlink_is_refused_by_name_and_nothing_is_written_through_it(self):
        other = self.another_run()
        theirs = egress.kept_folder(other)
        before = {name: self.read(os.path.join(theirs, name)) for name in os.listdir(theirs)}
        self.swapped_for(theirs)
        rec = run_session.update_receipt(self.rdir, ready_at="now")
        self.assertEqual({name: self.read(os.path.join(theirs, name)) for name in os.listdir(theirs)}, before,
                         "what another run keeps was written through the symlink left as this run's receipt folder")
        self.assertEqual(rec["worktree"], "/made/by/start")
        kind, message = run_session.refused(rec)
        self.assertEqual(kind, "receipt-disagrees")
        self.assertIn("is not a folder", message)
        self.assertIn(self.rdir, message)
        self.assertEqual(run_session.read_receipt(other)["worktree"], "/made/for/another")

    def test_nothing_is_added_or_removed_through_a_receipt_folder_swapped_for_the_runs_own(self):
        own = egress.kept_folder(self.rdir)
        self.swapped_for(own)
        before = sorted(os.listdir(own))
        for name in ("drives.jsonl", "egress.jsonl", "serve.log"):
            with self.subTest(added_to=name):
                with self.assertRaises(OSError):
                    os.close(egress.open_shown(self.rdir, name))
        with self.assertRaises(OSError):
            egress.remove_shown(self.rdir, "receipt.json")
        self.assertEqual(sorted(os.listdir(own)), before)
        self.assertEqual(egress.shown_tail(self.rdir, "serve.log"), "")
        self.assertNotIn("receipt_id", run_session.tail(self.rdir, "serve.log"))

    def test_a_copy_one_write_behind_is_what_a_killed_supervisor_leaves_and_is_not_refused(self):
        first = self.read(self.copy)
        run_session.update_receipt(self.rdir, ready_at="now")
        second = self.read(self.copy)
        self.leave(first)  # the record was written and the supervisor was killed before the copy was
        self.assertIsNone(run_session.update_receipt(self.rdir, serve_pid=1).get("receipt_refused"))
        self.leave(first)  # two writes behind: no kill leaves that
        self.assertNotEqual(first, second)
        self.assertIn("it disagrees on", run_session.update_receipt(self.rdir)["receipt_refused"][0]["how"])

    def test_no_more_refusals_are_kept_than_the_record_has_room_for(self):
        for _ in range(run_session.REFUSALS_KEPT + 3):
            self.leave("{")
            rec = run_session.update_receipt(self.rdir)
        self.assertEqual(len(rec["receipt_refused"]), run_session.REFUSALS_KEPT)

    def test_a_run_that_keeps_no_record_is_refused_by_name_with_what_its_receipt_says(self):
        old = os.path.join(self.home, "receipts", "20260101T000000Z-1111111-abcdef")
        os.makedirs(old)
        with open(os.path.join(old, "receipt.json"), "w") as f:
            json.dump({"worktree": "/a/folder/it/names", "serve_pgid": 4242, "stopped_at": None}, f)
        for ask in (run_session.read_receipt, run_session.update_receipt):
            with self.subTest(ask=ask.__name__), self.assertRaises(v.VerificationError) as caught:
                ask(old)
            kind, message = caught.exception.problems[0]
            self.assertEqual(kind, "run-not-kept")
            self.assertIn("its worktree was '/a/folder/it/names'", message)
            self.assertIn("serve's process group was 4242", message)
        self.assertFalse(os.path.exists(egress.kept_folder(old)))
        self.assertEqual(v.EXIT_BY_KIND["run-not-kept"], 8)

    def test_a_run_with_no_receipt_at_all_is_said_to_be_missing(self):
        with self.assertRaises(v.VerificationError) as caught:
            run_session.read_receipt(os.path.join(self.home, "receipts", "20260101T000000Z-2222222-abcdef"))
        self.assertEqual(caught.exception.problems[0][0], "receipt-missing")

    def test_only_what_the_harness_leaves_for_a_reader_has_a_path_in_the_receipt_folder(self):
        for name in ("areas.json", "supervisor.lock", "stop-reason", "recover-by-receipt", "receipt.lock"):
            for way in (egress.shown, egress.open_shown, egress.remove_shown, lambda rdir, n: egress.read_shown(rdir, n, 10),
                        lambda rdir, n: egress.write_shown(rdir, n, "text", 0o600)):
                with self.subTest(name=name, way=getattr(way, "__name__", "")), self.assertRaises(ValueError):
                    way(self.rdir, name)
        self.assertEqual(egress.shown(self.rdir, "serve.log"), os.path.join(self.rdir, "serve.log"))
        self.assertEqual(os.listdir(self.rdir), ["receipt.json"])

    def test_every_profile_refuses_the_names_of_receipt_folders_whatever_the_home_is_called(self):
        top = os.path.dirname(self.home)
        home = os.path.join(top, 'ho.me+(x) "q"')
        os.makedirs(os.path.join(home, "receipts"))
        as_a_name = top + '/ho.me+(x) \\"q\\"/receipts'
        as_a_pattern = "^" + top + '/ho\\\\.me\\\\+\\\\(x\\\\) \\"q\\"/receipts/[^/]+'
        self.assertNotRegex(top, r'[\\.^$*+?()\[\]{}|"]', "the folder the test is made in needs the same care")
        with mock.patch.dict(os.environ, VERIFICATION_HOME=home):
            texts = [text("T", os.path.join(top, "ledger")) for text in (
                egress.profile_text, egress.drive_profile_text, egress.canary_profile_text)]
        texts.append(egress.command_profile_text(os.path.join(top, "ledger"), home))
        for text in texts:
            lines = text.splitlines()
            for line in ('(deny file-write* (literal "%s"))' % as_a_name,
                         '(deny file-write* (regex "%s$"))' % as_a_pattern,
                         '(deny file-write* (regex "%s/worktree$"))' % as_a_pattern):
                with self.subTest(line=line):
                    self.assertEqual(lines.count(line), 1, text)
                    self.assertFalse([n for n in lines[:lines.index(line)] if "network" in n],
                                     "a rule about files came after a rule about connections")
        self.assertNotIn("network", texts[-1], "the profile of project commands says something about connections")

    def test_the_guides_are_copied_for_a_reader_and_never_through_what_is_left_under_their_names(self):
        guide = os.path.join(self.home, "a-guide.md")
        with open(guide, "w") as f:
            f.write("# Invoices\n")
        elsewhere = os.path.join(self.home, "elsewhere")
        os.makedirs(elsewhere)
        os.symlink(elsewhere, os.path.join(self.rdir, "guides"))
        with self.assertRaises(OSError):
            egress.leave_guides(self.rdir, {"invoices.md": guide})
        self.assertEqual(os.listdir(elsewhere), [], "a guide was copied through a symlink left as the folder of guides")
        os.unlink(os.path.join(self.rdir, "guides"))
        egress.leave_guides(self.rdir, {"invoices.md": guide})
        self.assertEqual(self.read(os.path.join(self.rdir, "guides", "invoices.md")), "# Invoices\n")

    def test_the_runs_own_folder_and_its_beat_program_are_found_whatever_the_ledger_is_named(self):
        folder = os.path.join(self.home, "ledger-at-start", os.path.basename(self.rdir) + ".run")
        os.makedirs(folder)
        with open(egress.beat_program_path(folder), "w") as f:
            f.write("#!/bin/sh\n")
        with mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.home, "ledger-of-whoever-stops")):
            self.assertEqual(egress.kept_folder(self.rdir), os.path.join(self.home, "kept", os.path.basename(self.rdir)))
            self.assertIsNone(run_session.remove_beat_program({"run_folder": folder}))
        self.assertEqual(os.listdir(folder), [])
        self.assertIn("names no folder", run_session.remove_beat_program({}))

    def test_the_monitor_counts_drive_calls_in_the_runs_own_log(self):
        m = egress.Monitor(self.rdir, os.path.basename(self.rdir), [], 1)
        self.assertEqual(m.drives, run_session.kept(self.rdir, "drives.jsonl"))

    def test_the_lock_of_a_project_is_beside_what_the_runs_keep(self):
        lock = run_session.repo_lock(self.home, "/a/project")
        self.assertEqual(os.path.dirname(lock), os.path.join(self.home, "kept", "locks"))


class ProjectCommandTests(unittest.TestCase):
    """What a project's own ready, stamp and stop commands are run under (claude-config#5369)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.rdir = os.path.join(self.top, "home", "receipts", "20260101T000000Z-0000000-abcdef")
        self.wt = os.path.join(self.rdir, "worktree")
        os.makedirs(self.wt)
        self.ran = os.path.join(self.top, "ran")
        self.rec = {"worktree": self.wt, "egress_sandbox": ["/a/sandbox", "-f", "/a/profile"],
                    "run_folder": os.path.join(self.top, "ledger", os.path.basename(self.rdir) + ".run")}

    class Ran:
        pid, returncode = 4321, 0

        def __enter__(self):
            return self

        def __exit__(self, *raised):
            return False

        def communicate(self, timeout=None):
            return "out\n", ""

    def run_it(self, rec, no_sandbox=None):
        calls = []

        def run(argv, **kwargs):
            calls.append((argv, kwargs))
            return self.Ran()
        with mock.patch.object(egress, "no_sandbox_here", return_value=no_sandbox), \
                mock.patch.object(subprocess, "Popen", side_effect=run):
            return run_session.run_project_command(self.rdir, rec, ": > %s" % self.ran, 5), calls

    def test_a_command_carries_the_runs_mark_and_its_process_is_written_to_the_runs_ledger(self):
        ledger = os.path.join(self.top, "ledger", "a-run.jsonl")
        os.makedirs(self.rec["run_folder"])
        with open(os.path.join(self.rec["run_folder"], egress.DRIVE_WRAP), "w") as f:
            json.dump({"sandbox": ["/a/sandbox", "-f", "/a/profile"], "ledger": ledger, "beats": True}, f)
        (code, out), calls = self.run_it(dict(self.rec, run_mark="abc"))
        self.assertEqual(code, 0)
        self.assertEqual(calls[0][1]["env"][egress.RUN_MARK_ENV], "abc:command")
        with open(ledger) as f:
            self.assertEqual([(e["e"], e["pid"]) for e in map(json.loads, f)], [(egress.COMMAND_SAID, 4321)])

    def test_a_command_interrupted_while_it_runs_is_killed_before_the_interruption_goes_on(self):
        killed = []

        class Interrupted(self.Ran):
            def communicate(inner, timeout=None):
                raise KeyboardInterrupt

            def kill(inner):
                killed.append(True)

        with mock.patch.object(egress, "no_sandbox_here", return_value=None), \
                mock.patch.object(subprocess, "Popen", return_value=Interrupted()), \
                self.assertRaises(KeyboardInterrupt):
            run_session.run_project_command(self.rdir, self.rec, ": > %s" % self.ran, 5)
        self.assertEqual(killed, [True])

    def test_a_command_is_run_under_the_runs_sandbox_and_the_profile_of_project_commands(self):
        (code, out), calls = self.run_it(self.rec)
        self.assertEqual((code, out), (0, "out"))
        (argv, kwargs), = calls
        self.assertEqual(argv[:2], ["/a/sandbox", "-p"])
        self.assertEqual(argv[2], egress.command_profile_text(os.path.join(self.top, "ledger"),
                                                              os.path.join(self.top, "home")))
        self.assertIn(os.path.join(self.top, "home", "kept"), argv[2])
        self.assertIn(os.path.join(self.top, "ledger"), argv[2])
        self.assertEqual(argv[3:], ["/bin/sh", "-c", ": > %s" % self.ran])
        self.assertEqual(kwargs["cwd"], self.wt)

    def test_no_command_is_run_on_a_machine_with_the_sandbox_when_it_has_no_profile_to_run_under(self):
        def no_profile(*args):
            raise OSError(errno.ELOOP, "too many symlinks on the way")
        for why, rec, patch in (
                ("the run's monitor never said what the run runs under", dict(self.rec, egress_sandbox=None), None),
                ("names no folder", dict(self.rec, run_folder=None), None),
                ("too many symlinks on the way", self.rec, mock.patch.object(egress, "command_profile_text", no_profile))):
            with self.subTest(why=why):
                if patch:
                    with patch:
                        (code, out), calls = self.run_it(rec)
                else:
                    (code, out), calls = self.run_it(rec)
                self.assertEqual((code, calls), ("not-run", []))
                self.assertIn(why, out)
                self.assertIn("under no profile", out)

    def test_a_machine_with_no_sandbox_runs_a_command_as_it_is(self):
        (code, out), calls = self.run_it(dict(self.rec, egress_sandbox=None), no_sandbox="this machine runs linux")
        self.assertEqual(code, 0)
        self.assertEqual(calls[0][0], ["/bin/sh", "-c", ": > %s" % self.ran])


class LeftUnderANameTests(unittest.TestCase):
    """What the harness adds to in the receipt folder is opened as a file and as nothing else
    (claude-config#5352): serve can leave a symlink or a pipe under any name there."""

    RID = "20260101T000000Z-0000000-abcdef"
    ADDED_TO = ("egress.jsonl", "egress-beat.err", "drives.jsonl", "serve.log", "setup.log", "supervisor.log")

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.rdir = os.path.join(self.top, "home", "receipts", self.RID)
        os.makedirs(self.rdir)
        self.elsewhere = os.path.join(self.top, "a-file-elsewhere")
        with open(self.elsewhere, "w") as f:
            f.write("kept\n")

    def a_symlink(self, name):
        os.symlink(self.elsewhere, os.path.join(self.rdir, name))

    def a_pipe(self, name):
        os.mkfifo(os.path.join(self.rdir, name))  # nobody reads it: a write end opened to wait never opens

    def a_pipe_serve_reads(self, name):
        self.a_pipe(name)
        self.reads = os.open(os.path.join(self.rdir, name), os.O_RDONLY | os.O_NONBLOCK)
        self.addCleanup(os.close, self.reads)

    LEFT = (a_symlink, a_pipe, a_pipe_serve_reads)

    def refused(self, name, add):
        """Run `add`, which adds to `name`, and return the OSError it raised. Fails when it raised
        none, and when it waited: the wait is ended here by reading the pipe it was waiting on."""
        said = []

        def run():
            try:
                add()
                said.append(None)
            except OSError as e:
                said.append(e)
        t = threading.Thread(target=run, daemon=True)
        t.start()
        t.join(5)
        if t.is_alive():
            os.close(os.open(os.path.join(self.rdir, name), os.O_RDONLY | os.O_NONBLOCK))
            t.join(5)
            self.fail("adding to %s waited on what was left under its name" % name)
        self.assertIsInstance(said[0], OSError, "%s was added to through what was left under its name" % name)
        return said[0]

    def assert_nothing_went_elsewhere(self):
        with open(self.elsewhere) as f:
            self.assertEqual(f.read(), "kept\n", "the write went through the symlink")
        if getattr(self, "reads", None) is not None:
            try:
                got = os.read(self.reads, 100)
            except BlockingIOError:
                got = b""
            self.assertEqual(got, b"", "the write went into serve's pipe")

    def test_each_file_the_harness_adds_to_is_opened_as_a_file_and_never_waited_on(self):
        for name in self.ADDED_TO:
            for left in self.LEFT:
                with self.subTest(name=name, left=left.__name__):
                    self.reads = None
                    left(self, name)
                    try:
                        self.refused(name, lambda: os.close(egress.open_shown(self.rdir, name)))
                        self.assert_nothing_went_elsewhere()
                    finally:
                        os.unlink(os.path.join(self.rdir, name))
            with self.subTest(name=name, left="nothing"):
                fd = egress.open_shown(self.rdir, name)
                os.write(fd, b"a line\n")
                os.write(fd, b"another\n")
                self.assertFalse(os.get_blocking(fd) is False, "what a child is handed as its output was left non blocking")
                os.close(fd)
                with open(os.path.join(self.rdir, name)) as f:
                    self.assertEqual(f.read(), "a line\nanother\n")

    QUOTED = ("serve.log", "setup.log", "supervisor.log", "egress-beat.err")

    def quoted(self, name, quote):
        """What `quote` says of `name`. Fails when it waited: the wait is ended here by opening the
        pipe it was waiting on to write."""
        said = []
        t = threading.Thread(target=lambda: said.append(quote()), daemon=True)
        t.start()
        t.join(5)
        if t.is_alive():
            os.close(os.open(os.path.join(self.rdir, name), os.O_WRONLY | os.O_NONBLOCK))
            t.join(5)
            self.fail("quoting %s waited on what was left under its name" % name)
        return said[0]

    def test_the_end_of_a_log_is_quoted_from_a_file_alone_and_never_waited_for(self):
        ways = {"shown_tail": lambda name: egress.shown_tail(self.rdir, name),
                "tail": lambda name: run_session.tail(self.rdir, name)}
        for name in self.QUOTED:
            for way, quote in ways.items():
                for left in (LeftUnderANameTests.a_symlink, LeftUnderANameTests.a_pipe):
                    with self.subTest(name=name, way=way, left=left.__name__):
                        left(self, name)
                        try:
                            self.assertNotIn("kept", self.quoted(name, lambda: quote(name)),
                                             "the end of what a symlink led to was quoted")
                        finally:
                            os.unlink(os.path.join(self.rdir, name))
                with self.subTest(name=name, way=way, left="a long log"):
                    with open(os.path.join(self.rdir, name), "w") as f:
                        f.write("an early line\n" * 200000 + "the last line\n")
                    said = self.quoted(name, lambda: quote(name))
                    self.assertTrue(said.endswith("the last line"), said[-80:])
                    self.assertLess(len(said), egress.QUOTED_MOST + 1)
                    os.unlink(os.path.join(self.rdir, name))
        self.assertEqual(egress.shown_tail(self.rdir, "serve.log"), "")
        self.assertEqual(run_session.tail(self.rdir, "serve.log"), "(no serve.log)")

    def test_the_monitors_log_is_never_written_through_a_symlink_or_into_a_pipe(self):
        m = egress.Monitor(self.rdir, self.RID, [], 1)
        for left in self.LEFT:
            with self.subTest(left=left.__name__):
                self.reads = None
                left(self, "egress.jsonl")
                try:
                    self.refused("egress.jsonl", lambda: m._event({"event": "a-stand-in"}))
                    self.assert_nothing_went_elsewhere()
                finally:
                    os.unlink(os.path.join(self.rdir, "egress.jsonl"))
        m._event({"event": "a-stand-in"})
        with open(os.path.join(self.rdir, "egress.jsonl")) as f:
            self.assertEqual([json.loads(line) for line in f], [{"event": "a-stand-in"}])


class FingerprintTests(unittest.TestCase):
    """The merge check passes a Screenshots block by the fingerprints the runner kept of the blocks
    it wrote (claude-config#5352). They are the run's own: kept where no served app can write, and
    nothing under their name in the receipt folder is opened, to add to or to read."""

    A, B = "20261217T000000Z-0123456-aaaaaa", "20261217T000000Z-0123456-bbbbbb"
    NAME = "rendered-screenshots.jsonl"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = os.path.join(os.path.realpath(tmp.name), "home")
        for rid in (self.A, self.B):
            os.makedirs(os.path.join(self.home, "receipts", rid))
            os.makedirs(os.path.join(self.home, "kept", rid))
        self.beside = os.path.join(self.home, "receipts", self.A, self.NAME)
        self.own = os.path.join(self.home, "kept", self.A, self.NAME)
        self.others = os.path.join(self.home, "kept", self.B, "drives.jsonl")
        with open(self.others, "w") as f:
            f.write('{"drive": 1}\n')

    def assert_the_other_run_is_as_it_was(self):
        with open(self.others) as f:
            self.assertEqual(f.read(), '{"drive": 1}\n', "another run's drive log was written")

    def test_a_name_that_is_a_path_reaches_no_other_runs_folder(self):
        rdir = os.path.join(self.home, "receipts", self.A)
        for name in (os.path.join("..", self.B, "x"), "..", ".", "", "sub/x"):
            with self.assertRaises(ValueError, msg=name):
                egress.in_kept(rdir, name, os.O_WRONLY | os.O_CREAT)
        self.assertEqual(sorted(os.listdir(os.path.join(self.home, "kept", self.B))), ["drives.jsonl"])

    def unwaited(self, pipe, call):
        """What `call` returns, or the VerificationError it raises. Fails when it waited on `pipe`:
        the wait is ended here by opening the pipe's other side."""
        said = []

        def run():
            try:
                said.append(call())
            except v.VerificationError as e:
                said.append(e)
        t = threading.Thread(target=run, daemon=True)
        t.start()
        t.join(5)
        if t.is_alive():
            for flags in (os.O_WRONLY | os.O_NONBLOCK, os.O_RDONLY | os.O_NONBLOCK):
                try:
                    os.close(os.open(pipe, flags))
                except OSError:
                    pass  # it waits on the other side
            t.join(5)
            self.fail("a pipe left under the fingerprints' name was waited on")
        return said[0]

    # What is remembered and read here: the fingerprint of a Screenshots block. A class below asks
    # the same of the fingerprint of a rendered record.
    DIGEST = shots.block_digest("block text")
    NONE, KEPT = set(), {DIGEST}

    def remember(self):
        return shots.remember_block(self.A, "block text", self.home)

    def remembered(self):
        return shots.load_block_digests(self.A, self.home)

    def forged(self):
        return json.dumps({"schema": shots.DIGEST_SCHEMA, "digest": shots.block_digest("a block written by hand"),
                           "at": "2026-12-17T00:00:00Z"}) + "\n"

    def test_a_fingerprint_is_kept_in_the_runs_own_folder(self):
        self.remember()
        with open(self.own) as f:
            self.assertEqual(json.loads(f.read())["digest"], self.DIGEST)
        self.assertFalse(os.path.lexists(self.beside), "a fingerprint was left where the served app can write")
        self.assertEqual(self.remembered(), self.KEPT)

    def test_no_fingerprint_is_written_through_a_symlink_left_beside_the_receipt(self):
        os.symlink(self.others, self.beside)
        self.remember()
        self.assert_the_other_run_is_as_it_was()
        self.assertEqual(self.remembered(), self.KEPT)

    def test_nothing_is_read_through_a_symlink_left_beside_the_receipt(self):
        with open(self.others, "w") as f:
            f.write(self.forged())
        os.symlink(self.others, self.beside)
        self.assertEqual(self.remembered(), self.NONE, "what a symlink beside the receipt led to was read as fingerprints")

    def test_a_fingerprint_the_served_app_wrote_beside_the_receipt_passes_nothing(self):
        with open(self.beside, "w") as f:
            f.write(self.forged())
        self.assertEqual(self.remembered(), self.NONE)

    def test_a_pipe_left_beside_the_receipt_is_never_opened(self):
        os.mkfifo(self.beside)  # nobody opens its other side: whatever opened it to wait would never return
        self.assertIsNone(self.unwaited(self.beside, self.remember))
        self.assertEqual(self.unwaited(self.beside, self.remembered), self.KEPT)

    def test_what_is_left_under_the_name_in_the_runs_own_folder_is_refused_and_never_waited_on(self):
        def a_symlink():
            os.symlink(self.others, self.own)

        def a_pipe():
            os.mkfifo(self.own)  # nobody opens its other side: whatever opened it to wait would never return
        for left in (a_symlink, a_pipe):
            with self.subTest(left=left.__name__):
                left()
                try:
                    wrote = self.unwaited(self.own, self.remember)
                    self.assertIsInstance(wrote, v.VerificationError, "a fingerprint was written through it")
                    self.assertEqual(wrote.problems[0][0], "render-not-remembered")
                    self.assertIn(self.own, wrote.problems[0][1])
                    read = self.unwaited(self.own, self.remembered)
                    self.assertIsInstance(read, v.VerificationError, "what it led to was read as the fingerprints")
                    self.assertEqual(read.problems[0][0], "rendered-unreadable")
                    self.assert_the_other_run_is_as_it_was()
                finally:
                    os.unlink(self.own)

    def test_a_run_that_keeps_no_folder_of_its_own_has_no_fingerprint_written(self):
        os.rmdir(os.path.join(self.home, "kept", self.A))
        with self.assertRaises(v.VerificationError) as refused:
            self.remember()
        self.assertEqual(refused.exception.problems[0][0], "run-not-kept")
        self.assertIn(self.A, refused.exception.problems[0][1])
        self.assertFalse(os.path.exists(os.path.join(self.home, "kept", self.A)), "a folder was made for a run that kept none")
        self.assertFalse(os.path.lexists(self.beside))

    def test_a_picture_is_read_as_a_file_alone_and_never_waited_on(self):
        rdir = os.path.join(self.home, "receipts", self.A)
        with open(os.path.join(rdir, "list.png"), "wb") as f:
            f.write(b"a picture")
        self.assertEqual(shots.picture(self.A, "list.png", self.home), b"a picture")
        self.assertIsNone(shots.picture(self.A, "none.png", self.home))
        os.symlink(self.others, os.path.join(rdir, "linked.png"))
        self.assertIsNone(shots.picture(self.A, "linked.png", self.home), "what a symlink led to was read as a picture")
        self.assertIsNone(shots.picture(self.A, "../%s/list.png" % self.A, self.home), "a path was taken for a picture's name")
        self.picture = os.path.join(rdir, "pipe.png")
        os.mkfifo(self.picture)  # nobody opens its other side: whatever opened it to wait would never return
        self.assertIsNone(self.unwaited(self.picture, lambda: shots.picture(self.A, "pipe.png", self.home)))


class RecordFingerprintTests(FingerprintTests):
    """The same of the fingerprints record render keeps of the records it wrote, which the merge
    check passes a posted record by (claude-config#5370)."""

    NAME = "rendered.jsonl"
    RECORD = {"area": "invoices", "checks": [{"id": "C1", "text": "The list loads.", "result": "pass", "note": "seen"}]}
    DIGEST = v.record_digest(RECORD)
    NONE, KEPT = {}, {"invoices": {DIGEST}}

    def remember(self):
        return v.remember_rendered(self.A, [self.RECORD], self.home)

    def remembered(self):
        return v.load_rendered(self.A, self.home)

    def forged(self):
        return json.dumps({"schema": v.RENDERED_SCHEMA, "area": "invoices", "at": "2026-12-17T00:00:00Z",
                           "digest": v.record_digest(dict(self.RECORD, checks=[]))}) + "\n"


# What a program under a profile tries on a file a run keeps for itself, by ways that change
# nothing in it: read it, take a lock through a descriptor opened to read, list its folder. Then,
# as the control, it writes beside the receipt (argv[2]). It says what the kernel did with each.
HOLD = r'''
import errno, fcntl, os, sys
target, beside = sys.argv[1], sys.argv[2]

def read():
    with open(target) as f:
        f.read()

def lock():
    fcntl.flock(os.open(target, os.O_RDONLY), fcntl.LOCK_EX | fcntl.LOCK_NB)

def write_beside():
    with open(os.path.join(beside, "serve-wrote-this"), "w") as f:
        f.write("serve\n")

for name, way in (("read", read), ("lock", lock), ("list", lambda: os.listdir(os.path.dirname(target))),
                  ("beside", write_beside)):
    try:
        way()
        print(name, "DONE")
    except OSError as e:
        print(name, errno.errorcode.get(e.errno, e.errno))
'''


# What a program under a profile tries on the names of receipt folders (argv[1] is one, argv[2]
# what another run keeps): take one away and leave a symlink in its place, make a new one, take the
# folder of them all away, and the same for a run's worktree. Then, as the control, it writes in
# the receipt folder and in the worktree, which are its own to write in.
SWAP = r'''
import errno, os, sys
rdir, theirs = sys.argv[1], sys.argv[2]
receipts, worktree = os.path.dirname(rdir), os.path.join(rdir, "worktree")

def swap(name):
    os.rename(name, name + ".moved")
    os.symlink(theirs, name)

def write(path):
    with open(path, "w") as f:
        f.write("serve\n")

for name, way in (("swap", lambda: swap(rdir)),
                  ("take-out", lambda: os.rename(rdir, os.path.join(os.path.dirname(receipts), "taken"))),
                  ("new-name", lambda: os.symlink(theirs, os.path.join(receipts, "20260101T000000Z-0000000-cccccc"))),
                  ("new-folder", lambda: os.mkdir(os.path.join(receipts, "20260101T000000Z-0000000-dddddd"))),
                  ("all-away", lambda: swap(receipts)),
                  ("worktree-swap", lambda: swap(worktree)),
                  ("in-the-folder", lambda: write(os.path.join(rdir, "receipt.json"))),
                  ("in-the-worktree", lambda: write(os.path.join(worktree, "built")))):
    try:
        way()
        print(name, "DONE")
    except OSError as e:
        print(name, errno.errorcode.get(e.errno, e.errno))
'''


def command_profile_text(tag, ledger):
    """The profile of a project's own commands, called as the others are."""
    return egress.command_profile_text(ledger)


@runs.MEASURED
class KeptClosedTests(unittest.TestCase):
    """What the rules for the runs' own folders do in a real sandbox (claude-config#5352): nothing
    under a run's profiles changes, reads or locks a file there, and the receipt folder beside it
    is written as under no sandbox. The folders are throwaway ones: some ways move those above."""

    PROFILES = (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text, command_profile_text)
    HOME = "home"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.home = os.path.join(self.top, self.HOME)
        self.rdir = os.path.join(self.home, "receipts", "20260101T000000Z-0000000-abcdef")
        self.folder = egress.kept_folder(self.rdir)
        self.out = os.path.join(self.top, "out")
        for made in (self.rdir, self.folder, self.out, os.path.join(self.top, "ledger")):
            os.makedirs(made)
        self.file = os.path.join(self.folder, "receipt.json")
        with open(self.file, "w") as f:
            f.write("kept\n")

    def profile(self, text):
        with mock.patch.dict(os.environ, VERIFICATION_HOME=self.home):
            return text("vg-egress-kept-closed", os.path.join(self.top, "ledger"))

    def tried(self, profile, program, *args):
        path = os.path.join(self.top, "p.sb")
        with open(path, "w") as f:
            f.write(profile)
        r = subprocess.run(["/usr/bin/sandbox-exec", "-f", path, sys.executable, "-c", program] + list(args),
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        return dict(line.split(" ", 1) for line in r.stdout.splitlines())

    def kept(self):
        with open(self.file) as f:
            return f.read()

    def test_a_profile_that_only_refuses_writes_there_still_lets_a_lock_be_taken(self):
        # The control, and why the rule refuses reads too: this is the lock a `stop` would wait at.
        writes_only = "(version 1)\n(allow default)\n" + egress.closed_rule(os.path.join(self.home, "kept"))
        self.assertEqual(self.tried(writes_only, HOLD, self.file, self.rdir),
                         {"read": "DONE", "lock": "DONE", "list": "DONE", "beside": "DONE"})
        self.assertEqual(self.tried(writes_only, forged.FORGE, self.file, self.out, "append"), {"append": "EPERM"})

    def test_every_profile_refuses_every_read_and_lock_of_what_a_run_keeps(self):
        for text in self.PROFILES:
            with self.subTest(profile=text.__name__):
                self.assertEqual(self.tried(self.profile(text), HOLD, self.file, self.rdir),
                                 {"read": "EPERM", "lock": "EPERM", "list": "EPERM", "beside": "DONE"})
                with open(os.path.join(self.rdir, "serve-wrote-this")) as f:
                    self.assertEqual(f.read(), "serve\n")
                os.unlink(os.path.join(self.rdir, "serve-wrote-this"))
                # The harness itself, under no profile, takes the same lock unhindered.
                with open(self.file) as f:
                    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_every_profile_refuses_every_way_to_change_what_a_run_keeps(self):
        for text in self.PROFILES:
            with self.subTest(profile=text.__name__):
                said = self.tried(self.profile(text), forged.FORGE, self.file, self.out, *forged.FORGE_WAYS)
                self.assertEqual(said, {way: "EPERM" for way in forged.FORGE_WAYS})
                self.assertEqual(self.kept(), "kept\n")
                self.assertEqual(os.listdir(self.folder), ["receipt.json"])
                self.assertEqual(sorted(os.listdir(self.home)), ["kept", "receipts"])
                self.assertFalse(os.path.islink(os.path.join(self.home, "kept")))

    def test_the_folder_of_runs_cannot_be_taken_away_and_another_put_in_its_place(self):
        for text in self.PROFILES:
            with self.subTest(profile=text.__name__):
                said = self.tried(self.profile(text), forged.FORGE, os.path.join(self.home, "kept", "a-run"), self.out,
                                  "above-away")
                self.assertEqual(said, {"above-away": "EPERM"})
                self.assertEqual(sorted(os.listdir(self.top)), sorted([self.HOME, "ledger", "out", "p.sb"]))

    def test_no_receipt_folder_can_be_taken_away_and_another_put_in_its_place(self):
        other = os.path.join(self.home, "receipts", "20260101T000000Z-0000000-bbbbbb")
        theirs = egress.kept_folder(other)
        for made in (other, theirs, os.path.join(self.rdir, "worktree")):
            os.makedirs(made)
        for text in self.PROFILES:
            with self.subTest(profile=text.__name__):
                said = self.tried(self.profile(text), SWAP, self.rdir, theirs)
                self.assertEqual(said, {"swap": "EPERM", "take-out": "EPERM", "new-name": "EPERM", "new-folder": "EPERM",
                                        "all-away": "EPERM", "worktree-swap": "EPERM", "in-the-folder": "DONE",
                                        "in-the-worktree": "DONE"})
                self.assertEqual(sorted(os.listdir(os.path.join(self.home, "receipts"))),
                                 [os.path.basename(self.rdir), os.path.basename(other)])
                self.assertFalse(os.path.islink(self.rdir))
                self.assertFalse(os.path.islink(os.path.join(self.rdir, "worktree")))
                self.assertEqual(sorted(os.listdir(self.rdir)), ["receipt.json", "worktree"])
                os.unlink(os.path.join(self.rdir, "receipt.json"))
                os.unlink(os.path.join(self.rdir, "worktree", "built"))


class KeptClosedWhateverTheHomeIsCalledTests(KeptClosedTests):
    """The same rules where the folders' names hold what a profile's own notation gives a meaning."""

    HOME = 'ho.me+(x) [1] {2} a|b ^$ "q" back\\slash'


# -- the guard: nothing in the receipt folder is read back -----------------------------------------
#
# One scan of the files that hold the harness, of the file that publishes a run's pictures for it,
# and of each file SCANNED names that reads a finished run (claude-config#5370), gone over again until it learns no new name. It
# knows the receipt folder by the names the harness gives it: `rdir`, an attribute `.rdir`, a call
# of `receipt_dir`, and each parameter of a function of the harness that is handed one of those,
# under whatever name the parameter has. It knows the run's worktree, which is in that folder and
# is the served app's to write in too, the same way: `wt`, the record's "worktree", and a call of
# `worktree_path`. Neither may be copied into another name, built into a path by hand, or handed
# to anything but a function of the harness or a call listed here with what the call is for.
#
# The scan reads names, so it cannot see a path that reaches the folder by none of them. It refuses
# what such a path would be built from: the roots of every receipt folder (ONLY_IN) and the names
# the folder goes by as a text (SPELLED, and the name of the folder of receipt folders).

SCANNED = ("run_session.py", "egress.py", "screenshots.py", "verification.py", "merge_check.py")
# What the harness leaves in the receipt folder whose end may be quoted in a message. Nothing is
# decided by what such a quote holds.
TAILS = ("serve.log", "setup.log", "supervisor.log", "egress-beat.err")
# The functions through which something in the receipt folder is opened or read, each with the
# only functions that may call it. Whatever the harness opens there is opened by `alone`, or
# through the descriptor `receipt_folder` returns, in a function named here.
CALLERS = {
    "receipt_folder": ("alone", "write_shown", "remove_shown", "leave_guides"),
    "alone": ("in_shown", "read_left"),
    "in_shown": ("open_shown", "read_shown"),
    # Reads. `beside` reads the receipt beside the run to compare it with the run's own record, to
    # quote it for a run that keeps none, or to tell such a run from one with no receipt at all.
    "read_shown": ("beside", "shown_end"),
    "beside": ("differs", "not_kept", "load_record"),
    # The comparison says only how the receipt differs. A receipt that does is refused by name: by
    # the harness while the run is live, and by whoever reads the run once it is over.
    "differs": ("update_receipt", "load_record"),
    "shown_end": ("shown_tail", "tail"),  # each quotes the end of a log in a message
    "tail": ("wait_for_supervisor", "start", "ready_timeout"),  # each in the words of a refusal
    # A picture a drive call left is the served app's to draw. It is looked for and passed on to
    # the pull request, and nothing is decided by what it holds.
    "read_left": ("picture",),
    "picture": ("shoot", "publish"),
}
# The calls that reach a file through the folder's descriptor, by the function that makes them.
BY_FOLDER = {
    ("alone", "os.open"): "opens a file of the folder as a file alone, to add to or to read as its caller may",
    ("write_shown", "os.unlink"): "clears what an earlier write left unfinished",
    ("write_shown", "os.open"): "makes the file anew, to write",
    ("write_shown", "os.replace"): "puts the file made anew in place",
    ("remove_shown", "os.unlink"): "removes the name",
    ("leave_guides", "os.mkdir"): "makes the folder of guides",
    ("leave_guides", "os.open"): "opens the folder of guides as a folder, and makes each guide anew, to write",
}
# Calls outside the harness that are handed the receipt folder itself, by the function that makes
# them, each with why it reads nothing there.
USES = {
    ("receipt_folder", "os.open"): "the one place the folder itself is opened: as a folder, never through a symlink",
    ("receipt_folder", "OSError"): "names the folder in the refusal",
    ("home_of", "os.path.normpath"): "works out which VERIFICATION_HOME the folder is under",
    ("kept_folder", "os.path.normpath"): "works out where the run's own folder is",
    ("run_id", "os.path.normpath"): "the run's id, for a message",
    ("worktree_path", "os.path.realpath"): "where start makes the worktree",
    ("shown", "os.path.join"): "a path in the folder, for a message",
    ("_shot_is_left", "os.path.join"): "whether a picture a draft names is there: nothing is opened, and no result"
                                       " rests on the answer",
    ("start", "os.makedirs"): "makes the folder",
    ("start", "subprocess.Popen"): "the supervisor's argument and its working folder",
    ("start", "json.dumps"): "tells the caller where the receipt folder is",
    ("supervise", "threading.Thread"): "hands the run to the lifeline's watcher",
    ("watch_lifeline", "within"): "hands the folder on to the function of the harness named beside it, under a time limit",
    ("cut_off_and_leave", "within"): "hands the folder on to the function of the harness named beside it, under a time"
                                     " limit",
    ("drive", "dict"): "tells the drive helper where to leave its pictures",
    ("out", "within"): "hands the folder on to kill_started under a time limit, which reads only the run's own folder",
    ("run_project_command", "threading.Thread"): "hands the folder to keep_lineage, which reads and writes only the"
                                                 " record of parents in the run's own folder",
}
# The same for the run's worktree. `start` reads the project's files there before anything of the
# project has run; after that it is where commands are run, and a path that is looked at and
# removed, never a place the harness reads a file.
WT_USES = {
    ("start", "update_receipt"): "records where the worktree is",
    ("start", "git"): "makes the worktree and reads which commit it is at, before anything is served",
    ("start", "os.path.join"): "the project's areas.json and guides, read before anything is served",
    ("start", "v.load_areas"): "the folder a guide's path is held to, before anything is served",
    ("start", "json.dumps"): "tells the caller where the worktree is",
    ("run_project_command", "subprocess.Popen"): "the folder the project's own command is run in",
    ("run_setup", "subprocess.Popen"): "the folder setup is run in",
    ("supervise", "subprocess.Popen"): "the folder serve is run in",
    ("drive", "dict"): "tells the drive helper where the worktree is",
    ("drive", "subprocess.run"): "the folder the drive helper is run in",
    ("led_away", "os.path.lexists"): "whether anything is at the path",
    ("led_away", "os.path.realpath"): "where the path leads now",
    ("remove_worktree", "os.path.exists"): "whether the worktree is still there",
    ("remove_worktree", "git"): "removes the worktree",
    ("remove_worktree", "shutil.rmtree"): "removes what git left of the worktree",
    ("project_stop", "os.path.isdir"): "whether there is a worktree to run the stop command in",
}
# The module's own tables that hold a receipt folder as a key, never as a path.
KEYED = ("FORBIDDEN", "LEFT", "STOP_COMMAND")
# The functions that say where a lock is. `kept`, `in_kept` and `repo_lock` name files in the
# folders no profile lets a served app open. `older_lock` names the one lock that is where an app
# can hold it: a harness from before those folders took it, and finding it held only refuses a start.
LOCKS = ("kept", "in_kept", "repo_lock", "older_lock")
# A lock that is no run's: by the file and the function that takes it, with where it is.
OTHER_LOCKS = {
    ("verification.py", "tally_unseen_lock"): "one count of unseen merges at a time, held on a file of the merge"
                                              " check's tally, which is beside the folder of receipts and in none",
}
# The skill's other files, as the harness imports them, and what of theirs the harness may call
# that reads a file, each with what it reads. Anything else of theirs that is not listed under
# NO_FILE or ONLY_IN fails here until it is put in a list.
SIBLINGS = {"run_session.py": ("v", "shots", "kernel_readings", "os_clock"),
            "egress.py": ("v", "kernel_readings", "os_clock"),
            "screenshots.py": ("v",), "verification.py": (), "merge_check.py": ("v", "shots")}
ELSEWHERE = {
    "v.load_areas": "the project's areas.json: in the worktree as start makes it, before anything is served, or"
                    " the file the screenshots command is handed",
    "v.load_guide": "a guide in the worktree as start makes it, before anything is served",
    "v.load_record": "the run's own record, kept where no served app can write, with the receipt beside the run"
                     " compared against it and refused by name when it differs",
    "v.runs_at": "the record of each run started at a commit, each read as load_record reads it, and each run"
                 " load_record refused, by name",
    "v.load_drives": "the run's own log of drive calls",
    "v.load_rendered": "the fingerprints record render kept in the run's own folder",
    "shots.judge": "the fingerprints of the Screenshots blocks written from a run, kept in the run's own folder",
    "v.tally_append": "the merge check's own tally, in a folder beside the folder of receipts",
    "v.tally_dir": "where that tally is",
    "v.tally_file": "one repository's file of that tally",
    "v.tally_progress": "that tally",
    "v.tally_repos": "that tally",
    "v.tally_summary": "that tally",
    "v.tally_unseen_lock": "the lock one count of unseen merges holds, beside that tally",
    "v.tally_unseen_next": "when the next count of unseen merges is due, beside that tally",
    "v.tally_unseen_read": "what the last count of unseen merges found, beside that tally",
    "v.tally_unseen_write": "the same, written",
    "shots.write_section": "the pictures a run's drive calls left, for the pull request's Screenshots section, with"
                           " each run's own record handed over in place of the receipt beside it",
    "shots.shoot": "the run's own record, read by load_record, for its areas, and whether each picture a drive call"
                   " was asked for is there, looked for through picture; compare shoots the base run with it",
    "kernel_readings.kernel_reading": "this Mac's own measurements of its kernel's connection log",
    "os_clock.on_wall": "the system's own clock, where the machine keeps one in /proc (its stat and uptime files, or"
                        " the folder a test names in their place): never a file of a run",
    "os_clock.on_wall_by": "the same",
}
NO_FILE = ("v.fail", "v.utc_now", "v.receipt_dir", "v.VerificationError", "v.machine_name", "v.area_names",
           "v.parse_areas", "v.serves", "v.sets_up", "v.bucket", "v.comment_records", "v.done_when_items", "v.first_line",
           "v.parse_guide", "v.record_digest", "v._glob_problem", "v._iso", "v._points", "v._utc_seconds",
           "v.egress_method", "v.names_this_machine", "v.quoted", "v.app_json", "v.read_capped", "shots.parse_block",
           "shots.ui_areas", "shots.required_shots", "shots.label", "os_clock.Unread")
# What says where every receipt folder is, with the only functions that may ask: a path built from
# one of these reaches a receipt folder by none of the names the scan follows.
ONLY_IN = {
    "v.verification_home": ("kept_root", "start"),
    "v.receipts_root": ("receipts_rule",),
}
# The same two in the file that defines them, which calls them by their bare names, and the one
# function there that may spell out the name of the folder of receipt folders.
# runs_at reads the names of the receipt folders and nothing in them: a run that keeps nothing of
# its own is found by its folder's name, to be refused by name (load_record).
OWN_ONLY_IN = {"verification.py": {"verification_home": ("receipts_root", "tally_dir"),
                                   "receipts_root": ("receipt_dir", "runs_at")}}
SPELLS = (("verification.py", "receipts_root"),)
# The names the receipt folder and the worktree go by as a text: the attribute a monitor keeps the
# folder in, and the variables a drive helper is told them by.
SPELLED = ("rdir", "VERIFICATION_RECEIPT_DIR", "VERIFICATION_WORKTREE")
SUBJECTS = {
    "the receipt folder": {"names": ("rdir",), "attrs": ("rdir",), "calls": ("receipt_dir",), "keys": (), "uses": USES},
    "the worktree": {"names": ("wt",), "attrs": (), "calls": ("worktree_path",), "keys": ("worktree",), "uses": WT_USES},
}


def harness_sources():
    out = {}
    for name in SCANNED:
        with open(os.path.join(HERE, name)) as f:
            out[name] = f.read()
    return out


def scan(sources):
    """Every place the files of `sources`, {file name: its text}, open, read or lock something in
    the receipt folder outside the lists above, as lines of words, and every listed call the scan
    met. The first is empty when they do none."""
    import ast
    trees = {name: ast.parse(text) for name, text in sources.items()}
    parent, inside, defs = {}, {}, {name: {} for name in trees}

    def walk(node, function, name):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            function = node.name
            defs[name].setdefault(function, []).append(node)
        elif isinstance(node, ast.ClassDef):  # a call of a class is a call of its __init__
            own = [m for m in node.body if isinstance(m, ast.FunctionDef) and m.name == "__init__"]
            # A class that defines none is made by the one it inherits, where that is a class
            # defined above it in the same file. Any other is left with none, and cannot be followed.
            inherited = [d for base in node.bases if isinstance(base, ast.Name) for d in defs[name].get(base.id, ())]
            defs[name].setdefault(node.name, []).extend(own or inherited)
        inside[node] = function
        for child in ast.iter_child_nodes(node):
            parent[child] = node
            walk(child, function, name)
    for name, tree in trees.items():
        walk(tree, "<module>", name)

    def said(node):
        return ast.unparse(node)

    def last(call):
        return said(call.func).split(".")[-1]

    def harness(callee, name):
        """Where a call is defined when it is a function of the harness, as (file, its definitions):
        a bare name or a method of `self` in the file itself, and `egress.<name>`. None for any
        other call, whatever its last name is."""
        parts = callee.split(".")
        if len(parts) == 1 or (len(parts) == 2 and parts[0] == "self"):
            return (name, defs[name][parts[-1]]) if parts[-1] in defs[name] else None
        if len(parts) == 2 and parts[0] == "egress" and "egress.py" in defs and parts[1] in defs["egress.py"]:
            return "egress.py", defs["egress.py"][parts[1]]
        return None

    learned = {}  # (subject, file, function): the parameters found to be handed it

    def is_subject(node, what, name):
        s = SUBJECTS[what]
        if isinstance(node, ast.Name):
            return node.id in s["names"] or node.id in learned.get((what, name, inside[node]), ())
        if isinstance(node, ast.Attribute):
            return node.attr in s["attrs"]
        if isinstance(node, ast.Subscript):
            return isinstance(node.slice, ast.Constant) and node.slice.value in s["keys"]
        if isinstance(node, ast.Call):
            return last(node) in s["calls"] or (last(node) == "get" and bool(node.args) and isinstance(
                node.args[0], ast.Constant) and node.args[0].value in s["keys"])
        return False

    def use_of(node):
        """What uses `node`: (the node that does, the node it is handed as, whether it was built into
        something longer on the way, whether a list, tuple or dict carries it, the keyword it is
        handed under)."""
        below, up, built, carried, key = node, parent.get(node), False, False, None
        while True:
            if isinstance(up, ast.keyword):
                key = up.arg
            elif isinstance(up, (ast.Tuple, ast.List, ast.Dict, ast.Starred)):
                carried = True
            elif isinstance(up, ast.BinOp) and isinstance(up.op, ast.Add):
                # One list or tuple added to another still only carries it.
                built = built or not (carried and isinstance(below, (ast.Tuple, ast.List, ast.BinOp)))
            else:
                return up, below, built, carried, key
            below, up = up, parent.get(up)

    def parameter(definition, call, below, key):
        """The name `definition` gives the argument of `call` that `below` is, or None."""
        a = definition.args
        names = [p.arg for p in a.posonlyargs + a.args]
        names = names[1:] if names[:1] == ["self"] else names
        if key is not None:
            return key if key in names + [p.arg for p in a.kwonlyargs] else None
        at = call.args.index(below)
        if any(isinstance(arg, ast.Starred) for arg in call.args[:at]) or at >= len(names):
            return None
        return names[at]

    def sentence(mod):
        """Whether a `%` fills a sentence: its text has a space in it. A path does not."""
        return isinstance(mod.left, ast.Constant) and isinstance(mod.left.value, str) and " " in mod.left.value

    found, used = [], set()

    def find(name, node, what):
        found.append("%s:%d: in %s, %s: %s" % (name, node.lineno, inside[node], what, said(node)[:120]))

    def follow(name, node, what):
        """Judge one use of the receipt folder or the worktree. Returns whether a name was learned."""
        uses, function = SUBJECTS[what]["uses"], inside[node]
        up, below, built, carried, key = use_of(node)
        if isinstance(up, ast.Call) and below is not up.func:
            callee = said(up.func)
            if built:
                find(name, up, "builds %s into a path by hand and hands it to %s" % (what, callee))
            elif (function, callee) in uses:
                used.add((function, callee))
            elif callee.split(".")[0] in KEYED:
                pass
            elif harness(callee, name) is None:
                find(name, up, "hands %s to %s" % (what, callee))
            else:
                at, definitions = harness(callee, name)
                names = None if carried else [parameter(d, up, below, key) for d in definitions]
                if not names or None in names:
                    find(name, up, "hands %s to %s where it cannot be followed" % (what, callee))
                    return False
                new = [(what, at, d.name, n) for d, n in zip(definitions, names)
                       if n not in SUBJECTS[what]["names"] and n not in learned.get((what, at, d.name), ())]
                for subject, file, fn, n in new:
                    learned.setdefault((subject, file, fn), set()).add(n)
                return bool(new)
        elif isinstance(up, ast.Assign):
            if not all(is_subject(t, what, name) for t in up.targets):
                find(name, up, "copies %s into another name" % what)
        elif isinstance(up, ast.Compare) or (isinstance(up, ast.Subscript) and below is up.slice) or (
                isinstance(up, ast.Attribute) and isinstance(parent.get(up), ast.Call) and parent[up].func is up):
            pass  # compared, a key in one of the module's tables, or its own method, which opens nothing
        elif isinstance(up, ast.BinOp) and isinstance(up.op, ast.Mod) and below is up.right and sentence(up):
            pass  # named in a message
        else:
            find(name, node, "uses %s outside a call the harness defines" % what)
        return False

    def judge(name, tree):
        learning = False
        for node in ast.walk(tree):
            function = inside[node]
            if isinstance(node, ast.arg) or (isinstance(node, (ast.Name, ast.Attribute, ast.Subscript))
                                             and isinstance(node.ctx, ast.Store)):
                continue
            if isinstance(node, ast.Constant) and isinstance(node.value, str) and not isinstance(parent.get(node), ast.Expr):
                if (node.value in SPELLED or (" " not in node.value and "receipts" in node.value.split("/"))) and (
                        name, function) not in SPELLS:
                    find(name, node, "spells out the receipt folder's name as a text")
            if isinstance(node, ast.Name) and node.id in OWN_ONLY_IN.get(name, ()) and function not in OWN_ONLY_IN[name][node.id]:
                find(name, node, "asks where every receipt folder is, which only %s may" % ", ".join(OWN_ONLY_IN[name][node.id]))
            if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name) and node.value.id in SIBLINGS[name]:
                if said(node) in ONLY_IN:
                    if function not in ONLY_IN[said(node)]:
                        find(name, node, "asks where every receipt folder is, which only %s may"
                             % ", ".join(ONLY_IN[said(node)]))
                elif not (node.attr.isupper() or said(node) in NO_FILE or said(node) in ELSEWHERE):
                    find(name, node, "uses something of another file of the skill that is in no list")
            if isinstance(node, ast.Call):
                callee = said(node.func)
                if last(node) in CALLERS and function not in CALLERS[last(node)] and (
                        harness(callee, name) or callee.split(".")[0] in SIBLINGS[name]):
                    find(name, node, "calls %s, which only %s may" % (last(node), ", ".join(CALLERS[last(node)])))
                if last(node) in ("tail", "shown_tail") and harness(callee, name) and not (
                        len(node.args) > 1 and isinstance(node.args[1], ast.Constant) and node.args[1].value in TAILS):
                    find(name, node, "quotes something that is not a log")
                if any(k.arg in ("dir_fd", "src_dir_fd", "dst_dir_fd") for k in node.keywords):
                    if (function, callee) not in BY_FOLDER:
                        find(name, node, "reaches a file through a folder's descriptor outside the listed calls")
                    else:
                        used.add((function, callee))
                        flags = said(node.args[1]) if callee == "os.open" and len(node.args) > 1 else None
                        if flags and function != "alone" and not ("O_NOFOLLOW" in flags and (
                                "O_DIRECTORY" in flags or ("O_WRONLY" in flags and "O_EXCL" in flags))):
                            find(name, node, "opens a file of the folder to read, or through what is left under its name")
                if last(node) in ("flock", "lockf") and (name, function) not in OTHER_LOCKS:
                    held = node.args[0] if node.args else None
                    bound = [n.value if isinstance(n, ast.Assign) else n.context_expr
                             for d in defs[name].get(function, ()) for n in ast.walk(d)
                             if isinstance(held, ast.Name) and (
                                 (isinstance(n, ast.Assign) and any(said(t) == held.id for t in n.targets))
                                 or (isinstance(n, ast.withitem) and n.optional_vars is not None
                                     and said(n.optional_vars) == held.id))]
                    if not bound or not all(any(isinstance(c, ast.Call) and last(c) in LOCKS for c in ast.walk(value))
                                            for value in bound):
                        find(name, node, "locks a file that none of %s names" % ", ".join(LOCKS))
                if last(node) == "shown" and harness(callee, name):
                    up, below, built, carried, key = use_of(node)
                    if not (isinstance(up, ast.Expr) or (not built and key is None and isinstance(up, ast.BinOp)
                                                         and isinstance(up.op, ast.Mod) and below is up.right
                                                         and sentence(up))):
                        find(name, node, "uses a path in the receipt folder for something other than a message")
            for what in SUBJECTS:
                if is_subject(node, what, name) and not is_subject(parent.get(node), what, name):
                    learning = follow(name, node, what) or learning
        return learning

    while True:
        del found[:]
        if not any([judge(name, tree) for name, tree in trees.items()]):
            return found, used


def read_back(added="", to="run_session.py"):
    """What the scan finds in the harness as it is, with `added` at the end of the file `to`."""
    sources = harness_sources()
    sources[to] += "\n\n" + added
    return scan(sources)[0]


class NothingReadBackTests(unittest.TestCase):
    """The harness opens, reads and locks nothing in the receipt folder but what the lists above
    name (claude-config#5352): the folder is the served app's to write in."""

    @classmethod
    def setUpClass(cls):
        cls.sources = harness_sources()
        cls.found, cls.used = scan(cls.sources)

    def test_the_harness_reads_nothing_back_from_the_receipt_folder(self):
        self.assertEqual(self.found, [], "\n" + "\n".join(self.found))

    def test_everything_listed_is_still_there(self):
        import ast
        defined = {n.name for source in self.sources.values() for n in ast.walk(ast.parse(source))
                   if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}
        named = set(CALLERS) | {f for only in list(CALLERS.values()) + list(ONLY_IN.values()) for f in only}
        named |= {f for own in OWN_ONLY_IN.values() for only in own.values() for f in only}
        named |= {function for _, function in list(OTHER_LOCKS) + list(SPELLS)}
        self.assertEqual(sorted(named - defined), [], "a function a list names is gone: take it off the list")
        attributes = {ast.unparse(n) for source in self.sources.values() for n in ast.walk(ast.parse(source))
                      if isinstance(n, ast.Attribute)}
        self.assertEqual(sorted((set(ELSEWHERE) | set(NO_FILE) | set(ONLY_IN)) - attributes), [],
                         "something listed of another file of the skill is no longer used: take it off the list")
        self.assertEqual(sorted((set(USES) | set(WT_USES) | set(BY_FOLDER)) - self.used), [],
                         "a use that is listed is gone: take it off the list")

    ADDED = {
        "a path made in the receipt folder":
            "def peek(rdir):\n    with open(os.path.join(rdir, 'receipt.json')) as f:\n        return f.read()\n",
        "the receipt opened to read":
            "def peek(rdir):\n    with open(egress.shown(rdir, RECEIPT)) as f:\n        return json.load(f)\n",
        "the receipt opened to read by its descriptor":
            "def peek(rdir):\n    return os.open(egress.shown(rdir, RECEIPT), os.O_RDONLY)\n",
        "the receipt read through the harness's own reader":
            "def peek(rdir):\n    return json.loads(egress.read_shown(rdir, RECEIPT, 1000))\n",
        "a file read through the folder's descriptor":
            "def peek(rdir):\n    folder = egress.receipt_folder(rdir)\n"
            "    return os.open('receipt.json', os.O_RDONLY | os.O_NOFOLLOW, dir_fd=folder)\n",
        "the receipt beside a run read by the run's id":
            "def peek(rid):\n    return json.load(open(os.path.join(v.receipt_dir(rid), 'receipt.json')))['worktree']\n",
        "a lock taken in the receipt folder":
            "def peek(rdir):\n    fcntl.flock(open(egress.shown(rdir, 'serve.log'), 'ab'), fcntl.LOCK_EX)\n",
        "a lock taken on a file the harness does not name":
            "def peek(path):\n    with open(path, 'a') as f:\n        fcntl.flock(f, fcntl.LOCK_EX)\n",
        "a path built by hand and given to the harness's own reader":
            "def peek(rdir):\n    return egress.read_shown(rdir + '/..', RECEIPT, 1000)\n",
        "a path filled in by hand":
            "def peek(rdir):\n    return open('%s/receipt.json' % rdir)\n",
        "a reader in another file of the skill":
            "def peek(nonce):\n    return v.find_agent_id(nonce)\n",
        "a log read for more than a quote":
            "def peek(rdir):\n    return tail(rdir, RECEIPT)\n",
        "the end of a log that something is decided by":
            "def peek(rdir):\n    return 'clean' in tail(rdir, 'serve.log')\n",
        "the receipt beside the run that something is decided by":
            "def peek(rdir):\n    return json.loads(beside(rdir))['egress']\n",
        "a log opened to add to by its name alone":
            "def peek(rdir):\n    return open(egress.shown(rdir, 'serve.log'), 'ab')\n",
        "the folder listed":
            "def peek(rdir):\n    return os.listdir(rdir)\n",
        "the folder walked":
            "def peek(rdir):\n    return list(os.walk(rdir))\n",
        "a command run in the folder":
            "def peek(rdir):\n    return subprocess.run(['cat', 'receipt.json'], cwd=rdir)\n",
        "the folder under another name":
            "def peek(rdir):\n    folder = rdir\n    return folder\n",
        "a path kept in another name":
            "def peek(rdir):\n    path = egress.shown(rdir, RECEIPT)\n    return path\n",
        "the folder in a path built by hand":
            "def peek(rdir):\n    return open(rdir + '/receipt.json')\n",
        "the receipt folder found again from the id":
            "def peek(rid):\n    return open(os.path.join(v.receipt_dir(rid), 'areas.json'))\n",
        "a helper that names the folder another way":
            "def peek(rdir):\n    return peek_in(rdir)\n\n"
            "def peek_in(folder):\n    return open(os.path.join(folder, 'receipt.json')).read()\n",
        "a helper handed the folder by a keyword":
            "def peek(rdir):\n    return peek_in(1, where=rdir)\n\n"
            "def peek_in(n, where=None):\n    return os.listdir(where)\n",
        "a helper handed the folder inside a list":
            "def peek(rdir):\n    return peek_in([rdir])\n\ndef peek_in(folders):\n    return os.listdir(folders[0])\n",
        "a path built from where every receipt folder is":
            "def peek(rid):\n    return open(os.path.join(v.verification_home(), 'receipts', rid, 'receipt.json')).read()\n",
        "a path built from the folder of receipt folders":
            "def peek(rid):\n    return open(os.path.join(v.receipts_root(), rid, 'receipt.json')).read()\n",
        "the folder taken from the environment a drive helper is given":
            "def peek():\n    return open(os.path.join(os.environ['VERIFICATION_RECEIPT_DIR'], 'receipt.json')).read()\n",
        "the folder taken by its name as a text":
            "def peek(self):\n    return open(os.path.join(getattr(self, 'rdir'), 'receipt.json')).read()\n",
        "a file of the worktree read after the app has run":
            "def peek(rec):\n    return open(os.path.join(rec['worktree'], 'areas.json')).read()\n",
        "a file of the worktree read through a helper":
            "def peek(rec):\n    return peek_in(rec.get('worktree'))\n\n"
            "def peek_in(tree):\n    return open(tree + '/areas.json').read()\n",
    }

    def test_each_kind_of_read_added_to_the_harness_is_found(self):
        # One scan for them all: each is added under names of its own, and is found by them.
        found = read_back("\n\n".join(added.replace("peek", "peek%d" % i) for i, added in enumerate(self.ADDED.values())))
        self.assertEqual([line for line in found if " in peek" not in line], [])
        for i, (what, added) in enumerate(self.ADDED.items()):
            with self.subTest(added=what):
                self.assertTrue([line for line in found if " in peek%d," % i in line or " in peek%d_in," % i in line],
                                "the scan passed %s:\n%s" % (what, added))

    ADDED_TO_SCREENSHOTS = {
        "the fingerprints read from beside the receipt":
            "def peek(rid, home):\n"
            "    return open(os.path.join(v.receipt_dir(rid, home), 'rendered-screenshots.jsonl')).read()\n",
        "a fingerprint added beside the receipt":
            "def peek(rid, home):\n"
            "    with open(os.path.join(v.receipt_dir(rid, home), DIGESTS), 'a') as f:\n        f.write('x')\n",
        "a picture read by its path":
            "def peek(rid, name):\n    return open(os.path.join(v.receipt_dir(rid), name), 'rb').read()\n",
        "a picture that something is decided by":
            "def peek(rid):\n    return picture(rid, 'list.png') == b'pass'\n",
        "a file of the receipt folder read as a picture is, for another use":
            "def peek(rid):\n    return json.loads(egress.read_left(v.receipt_dir(rid), 'receipt.json'))\n",
        "the receipt folders listed":
            "def peek(home):\n    return os.listdir(os.path.join(home, 'receipts'))\n",
    }

    def test_each_kind_of_read_added_to_the_file_that_publishes_pictures_is_found(self):
        found = read_back("\n\n".join(added.replace("peek", "peek%d" % i)
                                      for i, added in enumerate(self.ADDED_TO_SCREENSHOTS.values())), to="screenshots.py")
        self.assertEqual([line for line in found if " in peek" not in line], [])
        for i, (what, added) in enumerate(self.ADDED_TO_SCREENSHOTS.items()):
            with self.subTest(added=what):
                self.assertTrue([line for line in found if " in peek%d," % i in line], "the scan passed %s:\n%s" % (what, added))

    # What record render and the readers beside it did before a finished run was read from what
    # its runner kept (claude-config#5370), and other ways back to the receipt folder.
    ADDED_TO_THE_READERS = {
        "the receipt beside the run that something is decided by":
            "def peek(rid, home=None):\n"
            "    return json.load(open(os.path.join(receipt_dir(rid, home), 'receipt.json')))['egress']\n",
        "the drive log read from beside the receipt":
            "def peek(rid, home=None):\n    return open(os.path.join(receipt_dir(rid, home), 'drives.jsonl')).read()\n",
        "a fingerprint added beside the receipt":
            "def peek(rid, home=None):\n"
            "    with open(os.path.join(receipt_dir(rid, home), 'rendered.jsonl'), 'a') as f:\n        f.write('x')\n",
        "a guide read from beside the receipt":
            "def peek(rid, home=None):\n    return load_guide(os.path.join(receipt_dir(rid, home), 'guides', 'invoices.md'))\n",
        "the receipt folder kept in a name and read from":
            "def peek(rid):\n    rdir = receipt_dir(rid)\n    return open(rdir + '/receipt.json').read()\n",
        "the receipt read through the reader the comparison uses":
            "def peek(rid):\n    import egress\n    return json.loads(egress.beside(receipt_dir(rid)))\n",
        "the comparison asked by a reader that is neither of the two that refuse by it":
            "def peek(rid):\n    import egress\n    return egress.differs(receipt_dir(rid), ('{}',))\n",
        "a file of the receipt folder read as a picture is":
            "def peek(rid):\n    import egress\n    return egress.read_left(receipt_dir(rid), 'receipt.json')\n",
        "a path built from the folder of receipt folders":
            "def peek(rid, home=None):\n    return open(os.path.join(receipts_root(home), rid, 'receipt.json')).read()\n",
        "the receipt folders listed":
            "def peek(home=None):\n    return os.listdir(receipts_root(home))\n",
        "a path built from where every receipt folder is":
            "def peek(rid):\n    return open(os.path.join(verification_home(), 'receipts', rid, 'receipt.json')).read()\n",
        "a lock taken beside the receipt":
            "def peek(rid):\n    lock = open(os.path.join(receipt_dir(rid), 'receipt.lock'))\n"
            "    fcntl.flock(lock, fcntl.LOCK_SH)\n",
    }

    def test_each_kind_of_read_added_to_the_readers_of_a_finished_run_is_found(self):
        found = read_back("\n\n".join(added.replace("peek", "peek%d" % i)
                                      for i, added in enumerate(self.ADDED_TO_THE_READERS.values())), to="verification.py")
        self.assertEqual([line for line in found if " in peek" not in line], [])
        for i, (what, added) in enumerate(self.ADDED_TO_THE_READERS.items()):
            with self.subTest(added=what):
                self.assertTrue([line for line in found if " in peek%d," % i in line], "the scan passed %s:\n%s" % (what, added))

    ADDED_TO_THE_MERGE_CHECK = {
        "the receipt beside the run that a merge is judged by":
            "def peek(rid, home):\n"
            "    return json.load(open(os.path.join(v.receipt_dir(rid, home), 'receipt.json')))['egress']\n",
        "the drive log read from beside the receipt":
            "def peek(rid, home):\n    return open(os.path.join(v.receipt_dir(rid, home), 'drives.jsonl')).read()\n",
        "the fingerprints read from beside the receipt":
            "def peek(rid, home):\n    return open(os.path.join(v.receipts_root(home), rid, 'rendered.jsonl')).read()\n",
        "a receipt found by its path spelled out":
            "def peek(rid, home):\n    return open(os.path.join(home, 'receipts', rid, 'receipt.json')).read()\n",
        "a picture that a merge is judged by":
            "def peek(rid):\n    return shots.picture(rid, 'list.png') is not None\n",
        "a reader of another file of the skill that is in no list":
            "def peek(path):\n    return v.load_guide_at(path)\n",
    }

    def test_each_kind_of_read_added_to_the_merge_check_is_found(self):
        found = read_back("\n\n".join(added.replace("peek", "peek%d" % i)
                                      for i, added in enumerate(self.ADDED_TO_THE_MERGE_CHECK.values())), to="merge_check.py")
        self.assertEqual([line for line in found if " in peek" not in line], [])
        for i, (what, added) in enumerate(self.ADDED_TO_THE_MERGE_CHECK.items()):
            with self.subTest(added=what):
                self.assertTrue([line for line in found if " in peek%d," % i in line], "the scan passed %s:\n%s" % (what, added))

    def test_a_call_is_a_function_of_the_harness_by_what_it_is_and_never_by_its_last_name(self):
        # `run`, `walk` and `close` are names of functions the harness defines too.
        for call in ("subprocess.run(['ls'], cwd=rdir)", "os.walk(rdir)", "shutil.walk(rdir)", "other.tail(rdir, 'serve.log')"):
            with self.subTest(call=call):
                self.assertTrue(read_back("def peek(rdir):\n    return %s\n" % call))
        self.assertEqual(read_back("def peek(rdir):\n    return run_id(rdir)\n"), [])
        self.assertEqual(read_back("def peek(rdir):\n    return egress.kept_folder(rdir)\n"), [])

    def test_a_class_with_no_init_of_its_own_is_followed_into_the_one_it_inherits(self):
        # The refusing monitor is such a class, and a supervisor hands it the receipt folder.
        made = ("class Base:\n    def __init__(self, rdir):\n        %s\n\n"
                "class Sub(Base):\n    pass\n\n"
                "def peek(rdir):\n    return Sub(rdir)\n")
        self.assertEqual(read_back(made % "self.kept = egress.kept_folder(rdir)"), [])
        found = read_back(made % "self.text = open(os.path.join(rdir, 'receipt.json')).read()")
        self.assertTrue([line for line in found if " in __init__," in line], found)
        self.assertEqual([line for line in found if "cannot be followed" in line], [])

    def test_a_class_whose_init_is_in_no_file_of_the_harness_cannot_be_followed_and_is_found(self):
        for bases in ("", "(other.Base)", "(Elsewhere)"):
            with self.subTest(bases=bases):
                found = read_back("class Sub%s:\n    pass\n\ndef peek(rdir):\n    return Sub(rdir)\n" % bases)
                self.assertTrue([line for line in found if "cannot be followed" in line], found)


class PictureLimitTests(unittest.TestCase):
    """A picture a drive call left is read up to egress.PICTURE_MAX and no further, because the
    served app writes the receipt folder and so decides how large it is (claude-config#5382)."""

    A = "20261220T000000Z-0123456-a1b2c3"
    # The largest screenshot this Mac's kept verification runs held, measured 2026-12-20.
    LARGEST_REAL = 972665

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.rdir = os.path.join(self.home, "receipts", self.A)
        os.makedirs(self.rdir)

    def tearDown(self):
        self.tmp.cleanup()

    def leave(self, name, size):
        """A file of `size` bytes left under `name`, sparse, so a large one costs no disk."""
        path = os.path.join(self.rdir, name)
        with open(path, "wb") as f:
            f.write(b"\x89PNG")
            f.truncate(size)
        return path

    def test_a_picture_over_the_limit_is_refused_by_name_and_size_without_being_read(self):
        size = egress.PICTURE_MAX * 4
        self.leave("huge.png", size)
        import tracemalloc
        tracemalloc.start()
        try:
            with self.assertRaises(v.VerificationError) as refused:
                shots.picture(self.A, "huge.png", self.home)
            peak = tracemalloc.get_traced_memory()[1]
        finally:
            tracemalloc.stop()
        kind, said = refused.exception.problems[0]
        self.assertEqual(kind, "screenshots-picture-too-large")
        self.assertIn("huge.png", said)
        self.assertIn(str(size), said)
        self.assertLess(peak, 1 << 20, "the refused picture was read into memory: peak %d bytes" % peak)

    def test_a_picture_that_grows_past_the_limit_while_read_is_refused(self):
        path = self.leave("growing.png", 100)
        real = os.fdopen

        class Growing:
            def __init__(self, f):
                self.f = f

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                self.f.close()

            def fileno(self):
                return self.f.fileno()

            def read(self, n=-1):
                with open(path, "ab") as more:
                    more.write(b"\0" * 2000)
                return self.f.read(n)

        with mock.patch.object(egress, "PICTURE_MAX", 1000), \
                mock.patch.object(egress.os, "fdopen", lambda *a, **k: Growing(real(*a, **k))):
            with self.assertRaises(OSError) as refused:
                egress.read_left(self.rdir, "growing.png")
        self.assertEqual(refused.exception.errno, errno.EFBIG)
        self.assertIn("growing.png", str(refused.exception))

    def test_a_picture_the_size_of_the_largest_real_screenshot_is_read_whole(self):
        self.leave("tall.png", self.LARGEST_REAL)
        data = shots.picture(self.A, "tall.png", self.home)
        self.assertEqual(len(data), self.LARGEST_REAL)
        self.assertEqual(data[:4], b"\x89PNG")


class CappedReadTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = os.path.join(self.tmp.name, "serve.log")

    def leave(self, head, size):
        with open(self.path, "wb") as f:
            f.write(head)
            f.truncate(size)

    def read(self, most, part=None):
        with open(self.path, "rb") as f:
            return v.read_capped(f, "serve.log", most, part)

    def test_a_file_within_its_limit_is_read_whole(self):
        self.leave(b"line\n", 1000)
        self.assertEqual(len(self.read(1000)), 1000)

    def test_a_file_over_its_limit_is_refused_by_name_and_size_unread(self):
        size = 64 << 20
        self.leave(b"line\n", size)
        import tracemalloc
        tracemalloc.start()
        try:
            with self.assertRaises(OSError) as refused:
                self.read(1 << 20)
            peak = tracemalloc.get_traced_memory()[1]
        finally:
            tracemalloc.stop()
        self.assertEqual(refused.exception.errno, errno.EFBIG)
        self.assertIn("serve.log", str(refused.exception))
        self.assertIn(str(size), str(refused.exception))
        self.assertLess(peak, 1 << 20, "the refused file was read into memory: peak %d bytes" % peak)

    def test_the_end_of_a_log_is_its_last_part_whatever_its_size(self):
        with open(self.path, "wb") as f:
            f.truncate(64 << 20)
            f.seek(0, os.SEEK_END)
            f.write(b"the last line\n")
        self.assertEqual(self.read(14, "end"), b"the last line\n")

    def test_the_start_of_a_file_is_its_first_part_whatever_its_size(self):
        self.leave(b"\x89PNG", 64 << 20)
        self.assertEqual(self.read(4, "start"), b"\x89PNG")

    def test_a_part_that_is_neither_end_is_refused(self):
        self.leave(b"x", 1)
        with self.assertRaises(ValueError):
            self.read(1, "middle")


LIMITED_READ = ("verification.py", "read_capped")
FOLDER_OPENERS = ("receipt_folder", "alone", "in_shown")
FILE_OPENERS = ("open", "os.fdopen", "io.open")
EVERY_READ_IS_THE_FOLDERS = ("shoot_native.py",)
READ_METHODS = ("read", "read1", "readline", "readlines", "readinto", "readall", "read_text", "read_bytes")
READ_CALLS = ("os.read", "os.pread", "os.readv", "json.load", "pickle.load", "marshal.load", "shutil.copyfileobj",
              "mmap.mmap")
LIMITS = {
    "PICTURE_MAX": "a picture a drive call left: 16 MiB, about seventeen times the largest of 1,232 screenshots kept"
                   " on this Mac (972,665 bytes, measured 2026-12-21); the headroom is chosen",
    "BESIDE_MAX": "the receipt beside the run: 1 MiB, about fifty times the largest of 209 kept receipts (19,794"
                  " bytes, measured 2026-12-21); the headroom is chosen",
    "QUOTED_LOG_MOST": "the end of a log quoted in a message: only its last part is read, never refused",
    "QUOTED_MOST": "egress's name for QUOTED_LOG_MOST",
    "AREAS_MOST": "an areas.json the native shot helper reads: 1 MiB, about eighty times the largest of 209 kept"
                  " (12,430 bytes, measured 2026-12-21); the headroom is chosen",
    "ROWS_MOST": "a row count an offscreen test writes: a whole number of up to nine digits and its line end; no"
                 " native shot is kept on this Mac to measure, so 1 KiB is chosen",
    "PNG_HEAD": "a PNG's first 24 bytes, its signature and header up to the height: the format's, not chosen",
}


def limited_sources():
    sources = harness_sources()
    for name in EVERY_READ_IS_THE_FOLDERS:
        with open(os.path.join(HERE, name)) as f:
            sources[name] = f.read()
    return sources


def unlimited_reads(sources):
    import ast
    found, used, calls, takes = [], set(), [], {}

    def said(node):
        return ast.unparse(node)

    def last(node):
        return said(node).split(".")[-1]

    def find(name, node, function, what):
        found.append("%s:%d: in %s, %s: %s" % (name, node.lineno, function, what, said(node)[:120]))

    for name, text in sources.items():
        held, files = {}, {}

        def of_folder(expr, function):
            return name in EVERY_READ_IS_THE_FOLDERS or any(
                (isinstance(n, ast.Call) and last(n.func) in FOLDER_OPENERS)
                or (isinstance(n, ast.Name) and n.id in held.get(function, ())) for n in ast.walk(expr))

        def judge(node, function, receiver, what):
            if (name, function) == LIMITED_READ:
                if not (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                        and node.func.attr == "read" and len(node.args) == 1 and not node.keywords):
                    find(name, node, function, "reads with no size limit in the limited read")
            elif receiver is not None and of_folder(receiver, function):
                find(name, node, function, "%s a file of the receipt folder outside the limited read: read it through"
                                           " v.read_capped with a limit named in LIMITS" % what)

        def walk(node, function):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                function = node.name
                params = [a.arg for a in node.args.posonlyargs + node.args.args]
                if "most" in params:
                    defaults = node.args.defaults
                    at = params.index("most") - (len(params) - len(defaults))
                    takes[node.name] = (params.index("most"), defaults[at] if at >= 0 else None, name, node)
            elif isinstance(node, ast.Assign) and of_folder(node.value, function):
                held.setdefault(function, set()).update(t.id for t in node.targets if isinstance(t, ast.Name))
            elif isinstance(node, ast.withitem) and isinstance(node.optional_vars, ast.Name):
                if of_folder(node.context_expr, function):
                    held.setdefault(function, set()).add(node.optional_vars.id)
                if isinstance(node.context_expr, ast.Call) and said(node.context_expr.func) in FILE_OPENERS:
                    files.setdefault(function, set()).add(node.optional_vars.id)
            elif isinstance(node, ast.Call):
                callee = said(node.func)
                if callee in READ_CALLS:
                    judge(node, function, node.args[0] if node.args else None, "reads")
                elif isinstance(node.func, ast.Attribute) and node.func.attr in READ_METHODS:
                    judge(node, function, node.func.value, "reads")
                else:
                    calls.append((name, node, function, last(node.func)))
            elif isinstance(node, (ast.For, ast.comprehension)) and (
                    (isinstance(node.iter, ast.Name) and node.iter.id in files.get(function, ()))
                    or (isinstance(node.iter, ast.Call) and said(node.iter.func) in FILE_OPENERS)):
                judge(node.iter, function, node.iter, "iterates")
            for child in ast.iter_child_nodes(node):
                walk(child, function)
        walk(ast.parse(text), "<module>")

    def limit(node):
        return isinstance(node, (ast.Name, ast.Attribute)) and last(node) in LIMITS

    def handed(node, callee):
        for k in node.keywords:
            if k.arg == "most":
                return k.value
        at = takes[callee][0]
        return node.args[at] if at < len(node.args) else None

    limited = {LIMITED_READ[1]}
    while True:
        more = {function for _, node, function, callee in calls if callee in limited and callee in takes
                and function in takes and isinstance(handed(node, callee), ast.Name)
                and handed(node, callee).id == "most"} - limited
        if not more:
            break
        limited |= more
    for name, node, function, callee in calls:
        if callee not in limited or callee not in takes:
            continue
        given = handed(node, callee)
        if given is None:
            given = takes[callee][1]
        if limit(given):
            used.add(last(given))
        elif not (isinstance(given, ast.Name) and given.id == "most" and function in limited):
            find(name, node, function, "hands %s a limit that is not one named in LIMITS" % callee)
    for callee in limited:
        if callee in takes and takes[callee][1] is not None and not limit(takes[callee][1]):
            find(takes[callee][2], takes[callee][3], callee, "takes by default a limit that is not one named in LIMITS")
    return found, used


def limited_back(added, to):
    sources = limited_sources()
    sources[to] += "\n\n" + added
    return unlimited_reads(sources)[0], len(sources[to].splitlines()) - len(added.splitlines())


class LimitedReadScanTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.found, cls.used = unlimited_reads(limited_sources())

    def test_every_read_of_a_file_the_app_wrote_in_the_receipt_folder_has_a_limit(self):
        self.assertEqual(self.found, [], "\n" + "\n".join(self.found))

    def test_every_limit_listed_is_still_used(self):
        self.assertEqual(sorted(set(LIMITS) - self.used), [], "a limit that is listed is gone: take it off the list")

    PLANTED = {
        "a file of the folder read whole": ("egress.py",
            "def peek(rdir):\n    with os.fdopen(alone(rdir, 'serve.log', os.O_RDONLY), 'rb') as f:\n"
            "        return f.read()\n"),
        "a file of the folder read by its descriptor": ("egress.py",
            "def peek(rdir):\n    fd = in_shown(rdir, 'serve.log', os.O_RDONLY)\n    return os.read(fd, 1 << 40)\n"),
        "a file of the folder read as JSON": ("egress.py",
            "def peek(rdir):\n    with os.fdopen(alone(rdir, 'x.json', os.O_RDONLY)) as f:\n        return json.load(f)\n"),
        "a file of the folder read a line at a time": ("egress.py",
            "def peek(rdir):\n    with os.fdopen(alone(rdir, 'serve.log', os.O_RDONLY)) as f:\n"
            "        return [line for line in f]\n"),
        "a file reached through the folder's descriptor": ("egress.py",
            "def peek(rdir):\n    folder = receipt_folder(rdir)\n"
            "    fd = os.open('serve.log', os.O_RDONLY, dir_fd=folder)\n    return os.read(fd, 10)\n"),
        "a file of the folder handed to the limited read with a limit of its own": ("egress.py",
            "def peek(rdir):\n    with os.fdopen(alone(rdir, 'serve.log', os.O_RDONLY), 'rb') as f:\n"
            "        return v.read_capped(f, 'serve.log', 1 << 40)\n"),
        "a reader of the folder handed a limit worked out from the file": ("egress.py",
            "def peek(rdir):\n    return read_shown(rdir, 'serve.log', os.path.getsize(shown(rdir, 'serve.log')))\n"),
        "a reader of the folder whose own default is no limit": ("egress.py",
            "def peek(rdir, most=10 ** 12):\n    return read_shown(rdir, 'serve.log', most)\n"),
        "a file the native shot helper reads whole": ("shoot_native.py",
            "def peek(rdir):\n    with open(os.path.join(rdir, 'native-shot', 'x.rows')) as f:\n        return f.read()\n"),
        "a file the native shot helper reads a line of": ("shoot_native.py",
            "def peek(path):\n    with open(path) as f:\n        return f.readline()\n"),
    }

    ON = {"a reader of the folder whose own default is no limit": 1}

    def test_each_kind_of_unlimited_read_added_is_found_by_file_and_line(self):
        for what, (to, added) in self.PLANTED.items():
            with self.subTest(added=what):
                found, at = limited_back(added, to)
                where = "%s:%d: in peek" % (to, at + self.ON.get(what, len(added.splitlines())))
                self.assertTrue([f for f in found if f.startswith(where)],
                                "the scan passed %s at %s:\n%s\n%s" % (what, where, added, "\n".join(found)))

    def test_the_limited_read_with_its_size_taken_away_is_found(self):
        sources = limited_sources()
        changed = sources["verification.py"].replace("f.read(most)", "f.read()")
        self.assertNotEqual(changed, sources["verification.py"], "the limited read reads no `f.read(most)` to change")
        sources["verification.py"] = changed
        found = unlimited_reads(sources)[0]
        self.assertTrue([f for f in found if f.startswith("verification.py:") and " in read_capped," in f],
                        "\n".join(found))



REFUSAL_MOST = 16384
LOG_END_MOST = 4200
MEASURED_READERS = {"beside": ("differs", "not_kept", "load_record"), "shown_end": ("shown_tail", "tail"),
                    "read_left": ("picture",)}
HOSTILE = "\x1b[2J\r\x00" + chr(0x202E) + "\n"
QUOTED_KEYS = ("stopped_at", "supervisor_pid", "serve_pgid", "egress_monitor_pgid", "worktree")


def unprinted(text):
    return sorted({c for c in text if not c.isprintable() and c not in "\n\t"})


class QuotedTests(unittest.TestCase):
    def test_what_fits_is_quoted_as_it_is(self):
        for text in ("/a/folder/it/names", "x" * v.QUOTED_VALUE_MOST, "two lines\nand\ta tab", "caf" + chr(0xE9)):
            with self.subTest(text=text[:20]):
                self.assertEqual(v.quoted(text), text)
        self.assertEqual(v.quoted(repr(None)), "None")

    LONGEST_MEASURED = 125

    def test_the_longest_value_a_runner_writes_is_quoted_whole_with_as_much_again_to_spare(self):
        written = repr("/" + "p" * (self.LONGEST_MEASURED - 3))
        self.assertEqual(len(written), self.LONGEST_MEASURED)
        self.assertEqual(v.quoted(written), written)
        self.assertGreaterEqual(v.QUOTED_VALUE_MOST, 2 * self.LONGEST_MEASURED)

    def test_more_than_fits_is_cut_and_what_was_left_out_is_counted(self):
        said = v.quoted("a" * 10 + "b" * 990, most=10)
        self.assertTrue(said.startswith("a" * 10), said)
        self.assertNotIn("b", said)
        self.assertIn("990", said)
        ended = v.quoted("a" * 990 + "b" * 10, most=10, end=True)
        self.assertTrue(ended.endswith("b" * 10), ended)
        self.assertIn("990", ended)
        for text in ("x" * 11, "x" * (1 << 20)):
            for end in (False, True):
                self.assertLessEqual(len(v.quoted(text, most=10, end=end)), 10 + 64)

    def test_a_character_a_terminal_would_act_on_is_written_as_its_escape(self):
        said = v.quoted(HOSTILE * 3, most=1000)
        self.assertEqual(unprinted(said), [])
        for escape in ("\\x1b[2J", "\\r", "\\x00", "\\u202e"):
            self.assertIn(escape, said)
        self.assertEqual(said.count("\n"), 3, "a line break was not kept as one")
        self.assertLessEqual(len(v.quoted("\x1b" * 5000, most=100)), 100 + 64)

    def test_what_is_not_a_text_is_quoted_as_python_writes_it(self):
        self.assertEqual(v.quoted(4242), "4242")
        self.assertEqual(v.quoted(["a", None]), "['a', None]")
        self.assertLessEqual(len(v.quoted({"k": ["x" * 5000] * 50})), v.QUOTED_VALUE_MOST + 64)
        self.assertEqual(v.quoted("two\nlines", written=True), "'two\\nlines'")
        self.assertEqual(v.quoted(None, written=True), "None")

    def test_a_value_nested_deeper_than_python_will_write_out_is_said_to_be_and_nothing_is_raised(self):
        deep = []
        for _ in range(100000):
            deep = [deep]
        with self.assertRaises(RecursionError):
            repr(deep)
        self.assertEqual(v.quoted(deep, written=True), "(a list nested too deep to write out)")
        self.assertEqual(v.quoted({"worktree": deep}), "(a dict nested too deep to write out)")


class QuotedRefusalTests(unittest.TestCase):
    RID, OLD = "20260101T000000Z-0000000-abcdef", "20260101T000000Z-1111111-abcdef"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.join(os.path.realpath(self.tmp.name), "home")
        self.rdir = os.path.join(self.home, "receipts", self.RID)
        os.makedirs(self.rdir)
        os.makedirs(egress.kept_folder(self.rdir))
        self.copy = os.path.join(self.rdir, "receipt.json")
        run_session.update_receipt(self.rdir, first=True, schema=v.RECEIPT_SCHEMA, receipt_id=self.RID,
                                   worktree=os.path.join(self.rdir, "worktree"), areas=["invoices"], stopped_at=None,
                                   supervisor_pid=None, serve_pgid=None, egress_monitor_pgid=None)
        self.old = os.path.join(self.home, "receipts", self.OLD)
        os.makedirs(self.old)

    def measure(self, what, text, most=REFUSAL_MOST):
        self.assertLessEqual(len(text), most, "%s is %d characters" % (what, len(text)))
        self.assertEqual(unprinted(text), [], "%s holds characters a terminal acts on" % what)

    def leave(self, path, raw):
        with open(path, "wb") as f:
            f.write(raw)

    def receipts(self):
        room = egress.BESIDE_MAX
        each = room // (len(QUOTED_KEYS) + 1)

        def sized(doc):
            raw = json.dumps(doc).encode()
            self.assertLessEqual(len(raw), room, "the fixture is past the size a receipt is read at")
            return raw + b" " * (room - len(raw))

        many = {"key%06d" % i: i for i in range(room // 20)}
        redrawn = {HOSTILE * 20 + str(i): i for i in range(room // 1200)}
        redrawn["L" * (room // 4)] = 1
        made = {
            "long values": sized({k: "A" * (each - 100) for k in QUOTED_KEYS}),
            "values that redraw a terminal": sized({k: HOSTILE * (each // 25 - 10) for k in QUOTED_KEYS}),
            "values that are not texts": sized({
                "stopped_at": ["A" * 1000] * (each // 1010), "supervisor_pid": {"B" * (each // 2 - 50): "C" * (each // 2 - 50)},
                "serve_pgid": 10 ** 4000, "egress_monitor_pgid": [[HOSTILE] * (each // 30)],
                "worktree": chr(0xE9) * (each // 6 - 100)}),
            "many keys": sized(many),
            "keys that redraw a terminal": sized(redrawn),
            "a list": sized(["A" * (room - 100)]),
            "no JSON": b"{" + b"A" * (room - 1),
            "lists nested deeper than JSON is read": b"[" * room,
        }
        for what, raw in made.items():
            self.assertEqual(len(raw), room, what)
        return made

    def test_every_reader_of_what_the_served_app_writes_is_measured_here(self):
        self.assertEqual({reader: CALLERS[reader] for reader in MEASURED_READERS}, MEASURED_READERS,
                         "a reader of the receipt folder has a caller whose refusal no test here measures")

    def test_a_run_that_keeps_no_record_quotes_a_fixed_size_of_whatever_its_receipt_holds(self):
        for what, raw in self.receipts().items():
            self.leave(os.path.join(self.old, "receipt.json"), raw)
            for ask in (run_session.read_receipt, run_session.update_receipt):
                with self.subTest(receipt=what, ask=ask.__name__):
                    with self.assertRaises(v.VerificationError) as caught:
                        ask(self.old)
                    kind, message = caught.exception.problems[0]
                    self.assertEqual(kind, "run-not-kept")
                    self.measure("run-not-kept", message, most=4096)
                    self.assertTrue(message.startswith("run %s keeps no record of its own" % self.OLD), message[:80])
        worktree = os.path.join(self.old, "worktree")
        self.leave(os.path.join(self.old, "receipt.json"),
                   json.dumps({"worktree": worktree, "serve_pgid": 4242, "stopped_at": "2026-01-01T00:00:00Z"}).encode())
        with self.assertRaises(v.VerificationError) as caught:
            run_session.read_receipt(self.old)
        for said in ("its worktree was %r" % worktree, "serve's process group was 4242",
                     "it stopped at '2026-01-01T00:00:00Z'", "its supervisor was process None"):
            self.assertIn(said, caught.exception.problems[0][1])

    def test_a_rewritten_receipt_is_refused_in_a_fixed_size_whatever_it_holds(self):
        made = self.receipts()
        for what, raw in made.items():
            with self.subTest(receipt=what, read_by="load_record"):
                self.leave(self.copy, raw)
                with self.assertRaises(v.VerificationError) as caught:
                    v.load_record(self.RID, self.home)
                kind, message = caught.exception.problems[0]
                self.assertEqual(kind, "receipt-disagrees")
                self.measure("a reader's receipt-disagrees", message, most=2048)
        for what, raw in made.items():
            with self.subTest(receipt=what, read_by="update_receipt"):
                self.leave(self.copy, raw)
                rec = run_session.update_receipt(self.rdir)
                how = rec["receipt_refused"][-1]["how"]
                self.assertLessEqual(len(how), v.QUOTED_HOW_MOST, "how the receipt differs is %d characters" % len(how))
                self.assertEqual(unprinted(how), [])
        for _ in range(3):
            for raw in made.values():
                self.leave(self.copy, raw)
                rec = run_session.update_receipt(self.rdir)
        self.assertEqual(len(rec["receipt_refused"]), run_session.REFUSALS_KEPT)
        kind, message = run_session.refused(rec)
        self.assertEqual(kind, "receipt-disagrees")
        self.measure("the runner's receipt-disagrees", message)
        self.leave(self.copy, made["many keys"])
        with self.assertRaises(v.VerificationError) as caught:
            v.load_record(self.RID, self.home)
        self.measure("a reader's receipt-disagrees, with every refusal the record keeps", caught.exception.problems[0][1])
        size = os.path.getsize(run_session.kept(self.rdir, "receipt.json"))
        self.assertLessEqual(size, 2 * REFUSAL_MOST, "the record that keeps the refusals is %d bytes" % size)

    def test_a_key_the_record_does_not_have_is_counted_and_never_named(self):
        own = run_session.read_receipt(self.rdir)
        self.leave(self.copy, json.dumps(dict(own, forged_by_the_app=1)).encode())
        own = run_session.update_receipt(self.rdir)
        self.assertEqual(own["receipt_refused"][-1]["how"], "it holds 1 key the record does not have")
        self.leave(self.copy, json.dumps(dict(own, worktree="/another", stopped_at="now", forged=1, by_the_app=2)).encode())
        self.assertEqual(run_session.update_receipt(self.rdir)["receipt_refused"][-1]["how"],
                         "it disagrees on stopped_at, worktree, and holds 2 keys the record does not have")

    def test_the_records_own_keys_are_named_as_far_as_fits_and_the_rest_counted(self):
        fields = {"field_of_the_record_%03d" % i: i for i in range(100)}
        rec = run_session.update_receipt(self.rdir, **fields)
        self.leave(self.copy, b"{}")
        how = run_session.update_receipt(self.rdir)["receipt_refused"][-1]["how"]
        self.assertLessEqual(len(how), v.QUOTED_HOW_MOST)
        named = [k for k in rec if ("%s," % k) in how or (" %s and " % k) in how]
        self.assertGreater(len(named), 3, how)
        self.assertIn("and %d more of the record's keys" % (len(rec) - len(named)), how)
        self.assertTrue(how.startswith("it disagrees on areas, egress_monitor_pgid, field_of_the_record_000,"), how)

    def test_a_refusal_an_older_runner_kept_whole_is_cut_when_it_is_read(self):
        how = "it disagrees on " + ", ".join("key%06d" % i for i in range(5000)) + HOSTILE * 50
        with open(run_session.kept(self.rdir, "receipt.json")) as f:
            rec = json.load(f)
        rec["receipt_refused"] = [{"at": "2026-01-01T00:00:00Z", "how": how}] * run_session.REFUSALS_KEPT
        text = json.dumps(rec, indent=2) + "\n"
        for path in (run_session.kept(self.rdir, "receipt.json"), self.copy):
            self.leave(path, text.encode())
        kind, message = run_session.refused(run_session.read_receipt(self.rdir))
        self.measure("the runner's receipt-disagrees, from an older runner's record", message)
        self.assertIn("it disagrees on key000000, key000001", message)
        with self.assertRaises(v.VerificationError) as caught:
            v.load_record(self.RID, self.home)
        self.measure("a reader's receipt-disagrees, from an older runner's record", caught.exception.problems[0][1])
        self.assertIn("it disagrees on key000000, key000001", caught.exception.problems[0][1])

    LOGS = {"one long line": b"A" * (1 << 20), "nothing but escapes": b"\x1b" * (1 << 20),
            "lines that redraw a terminal": HOSTILE.encode() * ((1 << 20) // len(HOSTILE.encode())),
            "bytes that are no text": b"\xff\xfe" * (1 << 19)}

    def test_the_end_of_a_log_is_quoted_in_a_fixed_size_whatever_the_log_holds(self):
        for name in TAILS:
            for what, raw in self.LOGS.items():
                with self.subTest(log=name, holds=what):
                    self.leave(os.path.join(self.rdir, name), raw)
                    self.measure("tail", run_session.tail(self.rdir, name), most=LOG_END_MOST)
                    self.measure("shown_tail", egress.shown_tail(self.rdir, name), most=400)
        self.leave(os.path.join(self.rdir, "serve.log"), b"an early line\n" * 50 + b"listening on :4173\n\tready\n")
        self.assertTrue(run_session.tail(self.rdir, "serve.log").endswith("an early line\nlistening on :4173\n\tready"))

    def test_each_refusal_that_quotes_a_log_is_a_fixed_size_whatever_the_log_holds(self):
        import types
        for what, raw in self.LOGS.items():
            with self.subTest(holds=what):
                for name in TAILS:
                    self.leave(os.path.join(self.rdir, name), raw)
                with mock.patch.object(run_session.fcntl, "flock", side_effect=TimeoutError), \
                        self.assertRaises(v.VerificationError) as hung:
                    run_session.wait_for_supervisor(self.rdir, timeout_s=5)
                self.assertEqual(hung.exception.problems[0][0], "supervisor-hung")
                self.measure("supervisor-hung", hung.exception.problems[0][1], most=LOG_END_MOST + 400)
                with mock.patch.object(run_session, "request_stop"), mock.patch.object(run_session, "wait_for_supervisor"), \
                        self.assertRaises(v.VerificationError) as unready:
                    run_session.end_unready(self.rdir, {"ready_s": 20, "stop_s": 10}, 20, "")
                self.assertEqual(unready.exception.problems[0][0], "ready-timeout")
                self.measure("ready-timeout", unready.exception.problems[0][1], most=LOG_END_MOST + 400)
                said = egress.Monitor._beat_stderr(types.SimpleNamespace(rdir=self.rdir))
                self.measure("what the beat program said", said, most=400)

    def test_what_the_older_lock_names_is_quoted_in_a_fixed_size(self):
        repo = os.path.join(self.home, "app")
        lock = run_session.older_lock(self.home, repo)
        os.makedirs(os.path.dirname(lock))
        for what, raw in dict(self.LOGS, **{"a receipt id": self.OLD.encode()}).items():
            with self.subTest(holds=what):
                self.leave(lock, raw)
                held = os.open(lock, os.O_RDWR)
                try:
                    fcntl.flock(held, fcntl.LOCK_EX)
                    named = run_session.held_by_an_older_run(self.home, repo)
                finally:
                    os.close(held)
                self.measure("the receipt an older lock names", named, most=v.QUOTED_VALUE_MOST + 64)
        self.assertEqual(named, self.OLD, "an honest receipt id is no longer named as it is")

    def test_what_the_monitor_said_of_drive_calls_is_quoted_in_a_fixed_size(self):
        folder = os.path.join(self.home, "egress-ledger", self.RID + ".run")
        os.makedirs(folder)
        for what, raw in self.receipts().items():
            with self.subTest(holds=what):
                self.leave(os.path.join(folder, egress.DRIVE_WRAP), raw)
                with self.assertRaises(ValueError) as caught:
                    egress.drive_wrap(self.RID, folder)
                self.measure("what drive.json holds", str(caught.exception), most=1024)

    def test_a_picture_past_the_most_one_may_be_is_refused_in_a_fixed_size(self):
        with open(os.path.join(self.rdir, "huge.png"), "wb") as f:
            f.truncate(egress.PICTURE_MAX + 1)
        with self.assertRaises(v.VerificationError) as caught:
            shots.picture(self.RID, "huge.png", self.home)
        self.measure("screenshots-picture-too-large", caught.exception.problems[0][1], most=400)

    def test_the_native_shot_helper_quotes_a_fixed_size_of_what_is_left_in_the_receipt_folder(self):
        import shoot_native as native
        import struct
        folder = os.path.join(self.rdir, "native-shot")
        os.makedirs(folder)
        log, rows, png = (os.path.join(folder, "list.png.log"), os.path.join(folder, "list.png.rows"),
                          os.path.join(self.rdir, "list.png"))
        o = {"out": png, "name": "list.png", "test": "AppTests/ShotTests", "frame": "list", "width": 390, "min_rows": 3}
        for what, raw in self.LOGS.items():
            with self.subTest(holds=what):
                self.leave(log, raw)
                self.leave(rows, raw)
                if os.path.exists(png):
                    os.unlink(png)
                self.measure("the offscreen test exited 1", native._judge(o, 1, rows, log), most=LOG_END_MOST + 400)
                self.measure("the offscreen test wrote no picture", native._judge(o, 0, rows, log), most=LOG_END_MOST + 800)
                self.leave(png, native.PNG_SIGNATURE + struct.pack(">I", 13) + b"IHDR" + struct.pack(">II", 390, 900))
                self.measure("a row count that is no number", native._judge(o, 0, rows, log), most=800)
        for what, raw in self.receipts().items():
            with self.subTest(areas_json=what):
                self.leave(os.path.join(self.rdir, "areas.json"), raw)
                with self.assertRaises(native.Usage) as caught:
                    native.shot_command(self.rdir)
                self.measure("an areas.json that is not valid", str(caught.exception), most=LOG_END_MOST + 400)
        long = "A" * 100000
        self.leave(os.path.join(self.rdir, "areas.json"), json.dumps({
            "schema": "verification-areas/1", "mode": long, "commands": {"serve": 1, long: long},
            "areas": [{"name": long, "guide": long, "owns": [long]}]}).encode())
        with self.assertRaises(native.Usage) as caught:
            native.shot_command(self.rdir)
        self.measure("an areas.json of long names", str(caught.exception), most=LOG_END_MOST + 400)

    def test_a_start_that_could_not_make_the_runs_own_folder_says_so_and_names_no_older_runner(self):
        self.leave(os.path.join(self.old, "receipt.json"), json.dumps({"worktree": "/a/folder", "stopped_at": None}).encode())
        with self.assertRaises(v.VerificationError) as caught:
            run_session.update_receipt(self.old, first=True, stopped_at="now", stopped_by="start_error")
        kind, message = caught.exception.problems[0]
        self.assertEqual(kind, "start-error")
        self.assertIn(egress.kept_folder(self.old), message)
        self.assertIn("could not be made", message)
        for wrong in ("harness from before", "keeps no record of its own", "/a/folder"):
            self.assertNotIn(wrong, message)
        self.assertFalse(os.path.exists(egress.kept_folder(self.old)))
        with self.assertRaises(v.VerificationError) as caught:
            run_session.update_receipt(self.old, stopped_at="now")
        self.assertEqual(caught.exception.problems[0][0], "run-not-kept")


class QuotedRefusalRunTests(runs.RunFixture):
    def test_a_serve_that_floods_its_log_and_ends_is_refused_in_a_fixed_size(self):
        os.makedirs(os.path.join(self.repo, "scripts"))
        with open(os.path.join(self.repo, "scripts", "flood.py"), "w") as f:
            f.write("import sys\nsys.stdout.buffer.write(%r * 150000)\nsys.stdout.flush()\nsys.exit(3)\n"
                    % HOSTILE.encode())
        r = self.start(self.commit(serve="python3 scripts/flood.py", ready="false"))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("serve.log:", r.stderr)
        self.assertLessEqual(len(r.stderr), REFUSAL_MOST, "start said %d characters" % len(r.stderr))
        self.assertEqual(unprinted(r.stderr), [])
        size = os.path.getsize(os.path.join(self.home, "receipts", self.only_receipt_id(), "serve.log"))
        self.assertGreater(size, 1 << 20, "the log this measures was never flooded")

    def test_a_start_that_cannot_make_the_runs_own_folder_says_so_by_name(self):
        sha = self.commit()
        kept = egress.kept_root(self.home)
        os.makedirs(os.path.join(kept, "locks"))
        with permissions.taken_away(kept, 0o500):
            r = self.start(sha)
        self.assertEqual(r.returncode, 8, r.stderr)
        rid = self.only_receipt_id()
        self.assertIn("verification: start-error:", r.stderr)
        self.assertIn("the run's own folder, %s, could not be made" % os.path.join(kept, rid), r.stderr)
        for wrong in ("run-not-kept", "receipt-missing", "harness from before", "no receipt %s" % rid):
            self.assertNotIn(wrong, r.stderr)
        self.assertEqual(os.listdir(kept), ["locks"])


if __name__ == "__main__":
    unittest.main()
