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
import test_run_session as runs  # noqa: E402
import verification as v  # noqa: E402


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
        p = subprocess.Popen([sys.executable, "-c", "import sys\nprint('up', flush=True)\nsys.stdin.read()\n"],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, start_new_session=True)

        def end():
            p.stdin.close()
            p.wait()
            p.stdout.close()
        self.addCleanup(end)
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
            self.leave("x" * (run_session.BESIDE_MAX + 1))
        for left, how in ((gone, "it is gone"), (lambda: self.leave("{"), "it is not JSON"),
                          (lambda: self.leave("[]"), "it is not a receipt"), (a_pipe, "it is not a file"),
                          (a_symlink, "it could not be opened as a file"), (too_much, "it is larger than any receipt")):
            with self.subTest(how=how):
                left()
                rec = run_session.update_receipt(self.rdir)
                self.assertIn(how, rec["receipt_refused"][-1]["how"])
                self.assertFalse(os.path.islink(self.copy))
                self.assertEqual(json.loads(self.read(self.copy)), rec)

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
            with self.subTest(name=name), self.assertRaises(ValueError):
                egress.shown(self.rdir, name)
        self.assertEqual(egress.shown(self.rdir, "guides", "invoices.md"), os.path.join(self.rdir, "guides", "invoices.md"))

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


class LeftUnderANameTests(unittest.TestCase):
    """What the harness adds to in the receipt folder is opened as a file and as nothing else
    (claude-config#5352): serve can leave a symlink or a pipe under any name there."""

    RID = "20260101T000000Z-0000000-abcdef"
    ADDED_TO = ("egress.jsonl", "egress-beat.err", "drives.jsonl", "serve.log", "supervisor.log")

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


@runs.MEASURED
class KeptClosedTests(unittest.TestCase):
    """What the rules for the runs' own folders do in a real sandbox (claude-config#5352): nothing
    under a run's profiles changes, reads or locks a file there, and the receipt folder beside it
    is written as under no sandbox. The folders are throwaway ones: some ways move those above."""

    PROFILES = (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text)

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.home = os.path.join(self.top, "home")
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
        self.assertEqual(self.tried(writes_only, runs.FORGE, self.file, self.out, "append"), {"append": "EPERM"})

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
                said = self.tried(self.profile(text), runs.FORGE, self.file, self.out, *runs.FORGE_WAYS)
                self.assertEqual(said, {way: "EPERM" for way in runs.FORGE_WAYS})
                self.assertEqual(self.kept(), "kept\n")
                self.assertEqual(os.listdir(self.folder), ["receipt.json"])
                self.assertEqual(sorted(os.listdir(self.home)), ["kept", "receipts"])
                self.assertFalse(os.path.islink(os.path.join(self.home, "kept")))

    def test_the_folder_of_runs_cannot_be_taken_away_and_another_put_in_its_place(self):
        for text in self.PROFILES:
            with self.subTest(profile=text.__name__):
                said = self.tried(self.profile(text), runs.FORGE, os.path.join(self.home, "kept", "a-run"), self.out,
                                  "above-away")
                self.assertEqual(said, {"above-away": "EPERM"})
                self.assertEqual(sorted(os.listdir(self.top)), ["home", "ledger", "out", "p.sb"])


# -- the guard: nothing in the receipt folder is read back -----------------------------------------
#
# One pass over each of the two files that hold the harness. The scan knows the receipt folder by
# the names the harness gives it: `rdir`, an attribute `.rdir`, and a call of `receipt_dir`. It
# cannot follow a path that was copied into another name, so it also refuses the copying itself.

SCANNED = ("run_session.py", "egress.py")
# What the harness leaves in the receipt folder whose end may be quoted in a message. Nothing is
# decided by what such a quote holds.
TAILS = ("serve.log", "supervisor.log", "egress-beat.err")
# The functions that may read something in the receipt folder, each with what its read is for.
READS = {
    "beside": "reads the receipt beside the run to compare it with the run's own record, or to quote it"
              " for a run that keeps none",
    "shown_tail": "quotes the end of a log in a message",
    "status": "prints the receipt for a reader",
}
# The calls that write what they are handed, by the place of the path among their arguments.
WRITES = {"os.open": 0, "os.unlink": 0, "os.makedirs": 0, "shutil.copyfile": 1, "write_whole": 0}
# Calls outside the harness that are handed the receipt folder itself, by the function that makes
# them, each with why it opens nothing there.
USES = {
    ("kept_folder", "os.path.normpath"): "works out where the run's own folder is",
    ("kept_folder", "os.path.dirname"): "works out where the run's own folder is",
    ("kept_folder", "os.path.basename"): "works out where the run's own folder is",
    ("run_id", "os.path.normpath"): "the run's id, for a message",
    ("worktree_path", "os.path.realpath"): "where start makes the worktree",
    ("shown", "os.path.join"): "the one place a path in the receipt folder is made",
    ("start", "subprocess.Popen"): "the supervisor's argument and its working folder",
    ("start", "json.dumps"): "tells the caller where the receipt folder is",
    ("supervise", "threading.Thread"): "hands the run to the lifeline's watcher",
    ("drive", "dict"): "tells the drive helper where to leave its pictures",
}
# The module's own tables that hold a receipt folder as a key, never as a path.
KEYED = ("FORBIDDEN", "LEFT", "STOP_COMMAND")
# The functions that say where a lock is: a lock is taken only on a file one of them names, in
# the folders no profile lets a served app open.
LOCKS = ("kept", "repo_lock")
# The skill's other files, as the harness imports them, and what of theirs the harness may call
# that reads a file, each with what it reads. Anything else of theirs that is not listed under
# NO_FILE fails here until it is put in one list or the other.
SIBLINGS = ("v", "shots", "kernel_readings")
ELSEWHERE = {
    "v.load_areas": "the project's areas.json: in the worktree as start makes it, before anything is served, or"
                    " the file the screenshots command is handed",
    "v.load_guide": "a guide in the worktree as start makes it, before anything is served",
    "v.load_receipt": "the receipt beside the run, printed by status for a reader",
    "shots.write_section": "the pictures a run's drive calls left, and the two receipts beside the runs, for the"
                           " pull request's Screenshots section",
    "kernel_readings.kernel_reading": "this Mac's own measurements of its kernel's connection log",
}
NO_FILE = ("v.fail", "v.utc_now", "v.receipt_dir", "v.VerificationError", "v.machine_name", "v.area_names",
           "v.parse_areas", "v.serves", "v.verification_home")


def read_back(source, name="<source>"):
    """Every place `source` opens, reads or locks something in the receipt folder outside the lists
    above, as lines of words. Empty when it does none."""
    import ast
    tree = ast.parse(source)
    parent, inside, functions = {}, {}, {}
    local = set()

    def walk(node, function):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            local.add(node.name)
            if not isinstance(node, ast.ClassDef):
                function = node.name
                functions[function] = node
        inside[node] = function
        for child in ast.iter_child_nodes(node):
            parent[child] = node
            walk(child, function)
    walk(tree, "<module>")
    local.update(LOCAL)

    def said(node):
        return ast.unparse(node)

    def is_folder(node):
        if isinstance(node, ast.Name):
            return node.id == "rdir"
        if isinstance(node, ast.Attribute):
            return node.attr == "rdir"
        return isinstance(node, ast.Call) and said(node.func).split(".")[-1] == "receipt_dir"

    def is_shown(node):
        return isinstance(node, ast.Call) and said(node.func).split(".")[-1] == "shown"

    def user(node):
        """The node that uses `node`, past the lists, tuples and dicts that only carry it."""
        below, up = node, parent.get(node)
        while isinstance(up, (ast.Tuple, ast.List, ast.Dict, ast.keyword, ast.Starred)) or (
                isinstance(up, ast.BinOp) and isinstance(up.op, ast.Add) and isinstance(below, (ast.Tuple, ast.List))):
            below, up = up, parent.get(up)
        return up

    found = []

    def find(node, what):
        found.append("%s:%d: in %s, %s: %s" % (name, node.lineno, inside[node], what, said(node)[:120]))

    for node in ast.walk(tree):
        if isinstance(node, ast.arg) or (isinstance(node, (ast.Name, ast.Attribute)) and isinstance(node.ctx, ast.Store)):
            continue
        if isinstance(node, ast.Call) and said(node.func).split(".")[-1] == "load_receipt" and inside[node] not in READS:
            find(node, "reads the receipt beside the run")
        if isinstance(node, ast.Call) and said(node.func).split(".")[-1] in ("flock", "lockf"):
            held = node.args[0] if node.args else None
            bound = [n.value if isinstance(n, ast.Assign) else n.context_expr
                     for n in ast.walk(functions[inside[node]]) if isinstance(held, ast.Name) and (
                (isinstance(n, ast.Assign) and any(said(t) == held.id for t in n.targets))
                or (isinstance(n, ast.withitem) and n.optional_vars is not None and said(n.optional_vars) == held.id))
                     ] if inside[node] in functions else []
            if not bound or not all(any(isinstance(c, ast.Call) and said(c.func).split(".")[-1] in LOCKS
                                        for c in ast.walk(value)) for value in bound):
                find(node, "locks a file that none of %s names" % ", ".join(LOCKS))
        if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name) and node.value.id in SIBLINGS:
            if not (node.attr.isupper() or said(node) in NO_FILE or said(node) in ELSEWHERE):
                find(node, "uses something of another file of the skill that is in neither list")
        if is_shown(node):
            up, direct = user(node), parent.get(node)
            leaf = node.args[1].value if len(node.args) > 1 and isinstance(node.args[1], ast.Constant) else None
            callee = said(up.func) if isinstance(up, ast.Call) else None
            short = callee.split(".")[-1] if callee else None
            if inside[node] in READS:
                continue
            if isinstance(up, ast.BinOp) and isinstance(up.op, ast.Mod):
                continue  # the path, quoted in a message
            if short in ("tail", "shown_tail") and direct is up:
                if leaf not in TAILS:
                    find(node, "quotes something that is not a log")
                continue
            writes = WRITES.get(callee, WRITES.get(short) if short == "write_whole" else None)
            if writes is None or direct is not up or up.args.index(node) != writes:
                find(node, "is used for something other than a write")
            elif callee == "os.open" and not ("O_WRONLY" in said(up.args[1]) and "O_RDWR" not in said(up.args[1])):
                find(node, "is opened to read")
            elif callee == "os.open" and not all(flag in said(up.args[1]) for flag in ("O_NOFOLLOW", "O_NONBLOCK", "O_EXCL")
                                                 if flag != "O_EXCL" or "O_APPEND" not in said(up.args[1])):
                find(node, "is opened to write through whatever is left under its name")
            continue
        if not is_folder(node) or is_folder(parent.get(node)):
            continue
        up = user(node)
        if isinstance(up, ast.Call) and node is not up.func:
            callee = said(up.func)
            if callee.split(".")[-1] in local or callee.split(".")[0] in KEYED or (inside[node], callee) in USES:
                continue
            find(up, "hands the receipt folder to %s" % callee)
        elif isinstance(up, ast.Assign):
            if not all(is_folder(t) for t in up.targets):
                find(up, "copies the receipt folder into another name")
        elif isinstance(up, (ast.Subscript, ast.Compare)) or (
                isinstance(up, ast.Attribute) and isinstance(parent.get(up), ast.Call) and parent[up].func is up):
            continue  # a key in one of the module's tables, or the folder's own method, which a str has none of
        else:
            find(node, "uses the receipt folder outside a call the harness defines")
    return found


LOCAL = set()


def harness_sources():
    out = {}
    for name in SCANNED:
        with open(os.path.join(HERE, name)) as f:
            out[name] = f.read()
    return out


def local_names():
    """Every function, method and class the scanned files define: a call to one of them that is
    handed the receipt folder only passes it on, and is scanned where it is defined."""
    import ast
    names = set()
    for source in harness_sources().values():
        names.update(n.name for n in ast.walk(ast.parse(source))
                     if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)))
    return names


class NothingReadBackTests(unittest.TestCase):
    """The harness opens, reads and locks nothing in the receipt folder but what the lists above
    name (claude-config#5352): the folder is the served app's to write in."""

    @classmethod
    def setUpClass(cls):
        LOCAL.clear()
        LOCAL.update(local_names())
        cls.sources = harness_sources()

    def test_the_harness_reads_nothing_back_from_the_receipt_folder(self):
        found = [line for name, source in self.sources.items() for line in read_back(source, name)]
        self.assertEqual(found, [], "\n" + "\n".join(found))

    def test_every_function_allowed_a_read_and_every_use_listed_is_still_there(self):
        import ast
        defined = local_names()
        self.assertEqual(sorted(set(READS) - defined), [], "a function allowed a read is gone: take it off the list")
        used = {ast.unparse(n) for source in self.sources.values() for n in ast.walk(ast.parse(source))
                if isinstance(n, ast.Attribute)}
        self.assertEqual(sorted((set(ELSEWHERE) | set(NO_FILE)) - used), [],
                         "something listed of another file of the skill is no longer used: take it off the list")
        calls = {(function, ast.unparse(n.func)) for source in self.sources.values()
                 for function, n in self.calls_by_function(ast.parse(source))}
        self.assertEqual(sorted(set(USES) - calls), [], "a use that is listed is gone: take it off the list")

    @staticmethod
    def calls_by_function(tree):
        import ast
        for fn in ast.walk(tree):
            if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
                for n in ast.walk(fn):
                    if isinstance(n, ast.Call):
                        yield fn.name, n

    ADDED = {
        "a path made in the receipt folder":
            "def peek(rdir):\n    with open(os.path.join(rdir, 'receipt.json')) as f:\n        return f.read()\n",
        "the receipt opened to read":
            "def peek(rdir):\n    with open(egress.shown(rdir, RECEIPT)) as f:\n        return json.load(f)\n",
        "the receipt opened to read by its descriptor":
            "def peek(rdir):\n    return os.open(egress.shown(rdir, RECEIPT), os.O_RDONLY)\n",
        "the reader of receipts":
            "def peek(rid):\n    return v.load_receipt(rid)['worktree']\n",
        "a lock taken in the receipt folder":
            "def peek(rdir):\n    fcntl.flock(open(egress.shown(rdir, 'serve.log'), 'ab'), fcntl.LOCK_EX)\n",
        "a lock taken on a file the harness does not name":
            "def peek(path):\n    with open(path, 'a') as f:\n        fcntl.flock(f, fcntl.LOCK_EX)\n",
        "a path built by hand and given to the harness's own reader":
            "def peek(rdir):\n    return tail(rdir + '/receipt.json')\n",
        "a reader in another file of the skill":
            "def peek(rid):\n    return v.load_drives(rid)\n",
        "a log read for more than a quote":
            "def peek(rdir):\n    return tail(egress.shown(rdir, RECEIPT))\n",
        "a log opened to add to by its name alone":
            "def peek(rdir):\n    return open(egress.shown(rdir, 'serve.log'), 'ab')\n",
        "a log opened to add to through a symlink or a pipe left there":
            "def peek(rdir):\n    return os.open(egress.shown(rdir, 'serve.log'), os.O_WRONLY | os.O_APPEND)\n",
        "the folder listed":
            "def peek(rdir):\n    return os.listdir(rdir)\n",
        "the folder under another name":
            "def peek(rdir):\n    folder = rdir\n    return folder\n",
        "a path kept in another name":
            "def peek(rdir):\n    path = egress.shown(rdir, RECEIPT)\n    return path\n",
        "the folder in a path built by hand":
            "def peek(rdir):\n    return open(rdir + '/receipt.json')\n",
        "the receipt folder found again from the id":
            "def peek(rid):\n    return open(os.path.join(v.receipt_dir(rid), 'areas.json'))\n",
    }

    def test_each_kind_of_read_added_to_the_harness_is_found(self):
        for what, added in self.ADDED.items():
            with self.subTest(added=what):
                found = read_back(self.sources["run_session.py"] + "\n\n" + added, "run_session.py")
                self.assertTrue(found, "the scan passed %s:\n%s" % (what, added))
                self.assertTrue(all("in peek" in line for line in found), found)


if __name__ == "__main__":
    unittest.main()
