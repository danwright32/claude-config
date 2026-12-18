"""Tests for run_session.py, the RUN harness (claude-config#1528): a run started, driven and stopped,
and each way serve, the ready command, the supervisor and the caller can end one. Built on
run_fixture.py, whose header says how a run a test starts is made and how it always ends.
"""

import errno
import fcntl
import json
import os
import signal
import subprocess
import sys
import time
import unittest

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import run_session  # noqa: E402
import verification as v  # noqa: E402
from run_fixture import (  # noqa: E402
    FAKE_SANDBOX, HELD_FIRST, NO_SANDBOX, RECOVER_BY_RECEIPT, RECOVER_BY_RECEIPT_SAYS, RunFixture, git,
    live_members, make_pipe, running_from, stop_limit, wait_for_file, wait_gone, wait_group_empty,
    wait_not_running,
)


class RunSessionTests(RunFixture):
    def test_start_drive_stop(self):
        sha = self.commit()
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        rid = out["receipt_id"]
        rec = self.receipt(rid)
        self.assertEqual(rec["schema"], "verification-receipt/1")
        self.assertEqual(rec["head_sha"], sha)
        self.assertEqual(rec["checkout_sha"], sha)
        self.assertEqual(rec["build_stamp"], sha)
        self.assertEqual(rec["build_stamp_source"], "stamp-command")
        self.assertEqual(rec["machine"], v.machine_name())
        self.assertEqual(rec["egress"]["verdict"], "unmeasured")
        self.assertTrue(rec["ready_at"])
        self.assertIsNone(rec["stopped_at"])
        self.assertTrue(os.path.isdir(rec["worktree"]))
        self.assertTrue(live_members(rec["serve_pgid"]))
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertTrue(os.path.exists(os.path.join(rdir, "guides", "invoices.md")))
        self.assertTrue(os.path.exists(run_session.kept(rdir, "areas.json")))
        # While the supervisor has not begun to end its children, a later `stop` may recover the run
        # by the numbers in the receipt, and the file beside the receipt says so.
        with open(run_session.kept(rdir, RECOVER_BY_RECEIPT)) as f:
            self.assertEqual(f.read(), RECOVER_BY_RECEIPT_SAYS)

        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        with open(os.path.join(self.fake, "drive-args")) as f:
            self.assertEqual(f.read().split("\n")[:2], ["open", "/invoices"])
        with open(os.path.join(self.fake, "drive-url")) as f:
            self.assertEqual(f.read(), "http://127.0.0.1:4173")
        self.assertTrue(os.path.exists(os.path.join(rdir, "shot.png")))
        with open(os.path.join(rdir, "drives.jsonl")) as f:
            line = json.loads(f.readline())
        self.assertEqual((line["area"], line["args"], line["exit"]), ("invoices", ["open", "/invoices"], 0))

        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        self.assert_fully_stopped(self.receipt(rid), "stop")
        # Serve left by itself on the SIGTERM the stop sent it. A supervisor that started serve with
        # the stop signals blocked hands serve that block, and then has to kill it (the #3807 review).
        self.assertEqual(self.receipt(rid)["serve_exit"], 0, "serve did not end on the SIGTERM it was sent")
        self.assertFalse(os.path.exists(run_session.kept(rdir, RECOVER_BY_RECEIPT)),
                         "a supervisor that ended its own groups left them to be recovered by number")

        again = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/")
        self.assertNotEqual(again.returncode, 0)
        self.assertIn("run-stopped", again.stderr)
        self.assertEqual(self.run_cli("stop", rid).returncode, 0, "a second stop is not an error")

    def test_drive_refuses_an_area_outside_the_run(self):
        r = self.start(self.commit())
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "clients", "--", "open", "/")
        self.assertNotEqual(d.returncode, 0)
        self.assertIn("area-not-in-run", d.stderr)
        d = self.run_cli("drive", rid, "open", "/")
        self.assertEqual(d.returncode, 2, d.stderr)

    def test_a_failing_drive_helper_is_logged_and_named(self):
        r = self.start(self.commit(drive="sh -c 'exit 3'"))
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/")
        self.assertEqual(d.returncode, 8, d.stderr)
        self.assertIn("drive-failed", d.stderr)
        with open(os.path.join(self.home, "receipts", rid, "drives.jsonl")) as f:
            self.assertEqual(json.loads(f.readline())["exit"], 3)

    def test_a_ready_command_that_never_succeeds_still_stops_serve(self):
        sha = self.commit(ready="false")
        r = self.start(sha, scale="0")
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("ready-timeout", r.stderr)
        self.assert_fully_stopped(self.receipt(self.only_receipt_id()), "ready_failed")

    def test_serve_dying_by_itself_stops_the_run(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        with open(os.path.join(self.fake, "serve.pid")) as f:
            serve_pid = int(f.read())
        # Serve is not this test's child, so this test cannot hold its number. The run's supervisor
        # does: it keeps serve uncollected until its own stop, and its held lock, read here on the
        # line before the signal, says it is alive and has not stopped.
        self.assertIn(serve_pid, live_members(self.receipt(rid)["serve_pgid"]), "not a process of this run's serve")
        self.assertTrue(run_session.supervisor_alive(rdir), "the supervisor that holds serve is gone")
        os.kill(serve_pid, signal.SIGKILL)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        rec = self.receipt(rid)
        self.assert_fully_stopped(rec, "serve_exited")
        self.assertEqual(rec["serve_exit"], -signal.SIGKILL)
        # Serve is watched for, not collected, until its group is dealt with; the receipt reads as it always did.
        self.assertEqual(rec["stop_detail"], "serve exited by itself with %s" % -signal.SIGKILL)

    def test_the_deadline_stops_serve(self):
        r = self.start(self.commit(ready="true"), scale="0", deadline="0")
        rid = self.only_receipt_id()
        rdir = os.path.join(self.home, "receipts", rid)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        self.assert_fully_stopped(self.receipt(rid), "deadline")
        if r.returncode != 0:
            self.assertIn("serve-stopped", r.stderr)

    def test_a_lifeline_that_is_not_a_pipes_read_end_is_refused_before_anything_starts(self):
        sha = self.commit()
        cases = [(self.tie[1], "not the read end of a pipe"), ("x", "names no open descriptor"),
                 (999, "names no open descriptor")]
        with open(os.path.join(self.fake, "plain-file"), "w") as plain:
            cases.append((plain.fileno(), "not the read end of a pipe"))
            for fd, said in cases:
                env = dict(self.env(), VERIFICATION_LIFELINE_FD=str(fd))
                r = subprocess.run(self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                                   capture_output=True, text=True, env=env,
                                   pass_fds=(fd,) if isinstance(fd, int) and fd != 999 else ())
                self.assertEqual(r.returncode, 4, (fd, r.stderr))
                self.assertIn("lifeline-bad", r.stderr)
                self.assertIn(said, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a refused start made a receipt")

    def test_something_written_down_the_lifeline_does_not_stop_the_run(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        os.write(self.tie[1], b"still here\n")
        # Wait on the condition, the supervisor having read it all, never a fixed time (L290).
        deadline = time.monotonic() + 30
        while pipe_pending(self.tie[0]) and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertEqual(pipe_pending(self.tie[0]), 0, "the supervisor never read its lifeline")
        self.assertTrue(run_session.supervisor_alive(os.path.join(self.home, "receipts", rid)))
        self.assertIsNone(self.receipt(rid)["stopped_at"])
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        self.assert_fully_stopped(self.receipt(rid), "stop")

    def test_a_caller_that_goes_while_the_run_is_starting_is_acted_on_once_serve_is_recorded(self):
        if NO_SANDBOX:
            self.skipTest("UNMEASURED, not passed: %s" % NO_SANDBOX)
        # The supervisor is held inside the egress monitor's start, before serve exists, by a report
        # stream that says nothing until the test lets it go. A stop acted on there would interrupt
        # the start of a child, which leaves that child running with nothing recorded to stop it by
        # (the #3807 review). So the stop must wait until serve's pid and group are in the receipt.
        # Let go, the stand in becomes the real report stream: a monitor that could not start would
        # serve nothing on this Mac, and the order of serve's start and the stop would go unseen.
        self.stand_in("log", HELD_FIRST % {
            "python": sys.executable, "name": "log", "before": "pass",
            "then": 'os.execv("/usr/bin/log", ["log"] + sys.argv[1:])'})
        self.hold()
        self.extra_env = {"VERIFICATION_EGRESS_LOG": os.path.join(self.fake, "bin", "log")}
        # egress_s is how long the monitor waits on that stream by itself: long, so only the test ends the hold.
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 120}}
        sha = self.commit()
        starting = subprocess.Popen(self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env(),
                                    pass_fds=self.tie[:1])
        self.addCleanup(starting.communicate)
        self.assertTrue(wait_for_file(os.path.join(self.fake, "log-held", "pid"), 120),
                        "the supervisor never started its report stream")
        rid = self.only_receipt_id()
        self.started.append(rid)
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertIsNone(self.receipt(rid)["serve_pid"], "serve was started before the monitor was")
        self.cut_lifeline()
        self.assertEqual(wait_for_file(run_session.kept(rdir, "stop-reason"), 120), "caller_gone",
                         "the supervisor never saw its caller go")
        self.let_go()  # the stream reports, the monitor goes live, and the supervisor goes on to start serve
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir) + 120)
        except v.VerificationError as e:
            self.fail("a stop asked for during the start was never acted on: %s" % e)
        rec = self.receipt(rid)
        self.assertTrue(rec["egress_sandbox"], "the monitor never went live: the stop interrupted its start, or it"
                        " could not start and nothing here shows when serve was started: %s" % rec)
        self.assertIsNotNone(rec["serve_pid"], "the stop was acted on before serve's pid and group were"
                             " recorded, so it interrupted the supervisor while it was starting: %s" % rec)
        self.assertEqual(rec["serve_pgid"], rec["serve_pid"])
        self.assertEqual(rec["stopped_by"], "caller_gone", rec)
        self.assertEqual(wait_group_empty(rec["serve_pgid"]), [], "serve outlived the stop")
        self.assertTrue(rec["worktree_removed"], rec)

    def test_a_second_stop_signal_does_not_interrupt_the_stop_already_under_way(self):
        # The supervisor is held at the first thing a stop signal makes it do, reading why it was
        # asked to stop: the reason file is a FIFO here, so that read waits for this test to write
        # it. A second signal landing there used to end the read with the reason never taken, and
        # the run was recorded as a supervisor error (the #3807 review).
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        rec = self.receipt(rid)
        # Unheld: nobody may be at it before the supervisor, whose arrival the wait below reads.
        fifo = make_pipe("--unheld", run_session.kept(rdir, "stop-reason"))
        try:
            run_session.request_stop(rdir, "stop")
            # Wait on the condition, the supervisor having the reason open to read: only then can
            # this end be opened without blocking (ENXIO until a reader is there).
            deadline, w = time.monotonic() + stop_limit(rdir), None
            while w is None and time.monotonic() < deadline:
                try:
                    w = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
                except OSError as e:
                    if e.errno != errno.ENXIO:
                        raise
                    time.sleep(0.05)
            self.assertIsNotNone(w, "the supervisor never came to read why it was asked to stop")
            try:
                self.assertTrue(run_session.supervisor_alive(rdir))
                # The second stop signal, to the pid the supervisor's held lock vouches for. It is
                # sent BEFORE the reason is written, so it reaches a supervisor still in that read.
                os.kill(rec["supervisor_pid"], signal.SIGTERM)
                os.write(w, b"stop")
            finally:
                os.close(w)
        finally:
            # Whatever went wrong above, no supervisor is left waiting for a reason nobody will
            # write: this opens the FIFO as a writer whether or not a reader is there yet.
            rw = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
            os.write(rw, b"stop")
            os.close(rw)
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        except v.VerificationError as e:
            self.fail("the supervisor did not finish its stop: %s" % e)
        self.assert_fully_stopped(self.receipt(rid), "stop")
        with open(os.path.join(rdir, "supervisor.log")) as f:
            self.assertNotIn("Traceback", f.read(), "the second signal broke out of the stop")

    def test_a_stop_that_hung_is_cut_off_once_the_caller_is_gone(self):
        # The state process 77733 was left in on 2026-11-26 (claude-config#3820): a stop was asked
        # for, the supervisor began it and never finished. Here the stop hangs because the first ps
        # the supervisor runs, to see whether serve's group is empty, is held by this test.
        self.stand_in("ps", HELD_FIRST % {"python": sys.executable, "name": "ps", "before": "pass",
                                          "then": 'os.execv("/bin/ps", ["ps"] + sys.argv[1:])'})
        self.hold()
        # The scale makes a supervisor whose caller is gone give the stop no time at all before it
        # cuts the run off: this stop can never finish, so nothing is lost by not waiting for it.
        self.extra_env = {"PATH": self.path_first(), "VERIFICATION_STOP_LIMIT_SCALE": "0"}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        rec = self.receipt(rid)
        run_session.request_stop(rdir, "stop")
        held = wait_for_file(os.path.join(self.fake, "ps-held", "pid"), stop_limit(rdir))
        self.assertTrue(held, "the supervisor's stop never reached the ps this test holds")
        self.assertTrue(run_session.supervisor_alive(rdir))
        self.assertIsNone(self.receipt(rid)["stopped_at"])
        self.cut_lifeline()
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        except v.VerificationError as e:
            self.fail("a stop that hung was not ended once the caller of its run was gone: %s" % e)
        done = self.receipt(rid)
        self.assertEqual(done["stopped_by"], "caller_gone", done)
        self.assertIn("cut off", done["stop_detail"])
        self.assertIn("a stop asked for earlier (stop)", done["stop_detail"])
        # A run that was cut off is never given a measured verdict, clean least of all.
        self.assertEqual(done["egress"]["verdict"], "unmeasured", done["egress"])
        self.assertIn("cut off", done["egress"]["why"])
        self.assertIsNone(done["egress"].get("measured_to"))
        self.assertEqual(done["stop_command_exit"], 0, "the project's stop command, which the hung stop had run")
        self.assertTrue(done["worktree_removed"], done)
        self.assertFalse(os.path.exists(rec["worktree"]), "worktree left behind")
        self.assertEqual(wait_group_empty(rec["serve_pgid"]), [], "serve's group outlived the cut off")
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(wait_group_empty(rec["egress_monitor_pgid"]), [], "the report stream outlived the cut off")
        # The supervisor is gone, and so is the ps it was waiting on, which was in no recorded group
        # but in the supervisor's own.
        self.assertEqual(wait_gone([rec["supervisor_pid"], int(held)]), [], "left behind by the cut off")
        self.assertFalse(os.path.exists(self.beat_program(rid)), "the beat program's copy was left")

    def test_stop_recovers_when_the_supervisor_was_killed_outright(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rec = self.receipt(rid)
        beat_program = self.beat_program(rid)
        if rec.get("egress_sandbox"):  # the monitor started, so its beat program is running from its copy
            self.assertTrue(os.path.exists(beat_program), "the monitor made no beat program")
            self.assertTrue(running_from(beat_program), "the beat program is not running")
        rdir = os.path.join(self.home, "receipts", rid)
        # The supervisor is not this test's child. Its held lock, read on the line before the
        # signal, is what says the pid in the receipt is still its own, as it is for `stop` itself.
        self.assertTrue(run_session.supervisor_alive(rdir), "the supervisor was gone before it was killed")
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.assertTrue(live_members(rec["serve_pgid"]), "serve should outlive its supervisor")
        # Killed outright, the supervisor never began to end its groups, so the file that lets a
        # later `stop` recover them by number is still there, and `stop` does as it always did.
        with open(run_session.kept(rdir, RECOVER_BY_RECEIPT)) as f:
            self.assertEqual(f.read(), RECOVER_BY_RECEIPT_SAYS)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        rec = self.receipt(rid)
        self.assert_fully_stopped(rec, "recovered")
        self.assertEqual(rec["stop_detail"], "the supervisor was gone without stopping serve")
        self.assertEqual(rec["serve_survivors"], [])
        # The beat program ends by itself when its supervisor's death closes its input, and the
        # stop removes the copy it ran from (claude-config#3576).
        self.assertFalse(os.path.exists(beat_program), "the beat program's copy was left in the run's own folder")
        self.assertEqual(wait_not_running(beat_program), [], "the beat program outlived its supervisor")
        # The monitor died with its supervisor, so the run cannot show what it reached, and the
        # report stream it left behind is stopped by the process group it recorded.
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIn("supervisor", rec["egress"]["why"])
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(live_members(rec["egress_monitor_pgid"]), [], "the report stream survived")

    def test_a_second_run_of_the_same_project_is_refused_while_one_is_live(self):
        sha = self.commit()
        first = self.start(sha)
        self.assertEqual(first.returncode, 0, first.stderr)
        second = self.start(sha)
        self.assertEqual(second.returncode, 5, second.stderr)
        self.assertIn("run-busy", second.stderr)
        self.assertIn(json.loads(first.stdout)["receipt_id"], second.stderr)

    def test_a_commit_that_is_not_here_starts_nothing(self):
        self.commit()
        r = self.start("f" * 40)
        self.assertEqual(r.returncode, 3, r.stderr)
        self.assertIn("commit-missing", r.stderr)
        self.assertIn("fetch", r.stderr)
        self.assertFalse(os.path.isdir(os.path.join(self.home, "receipts")) and
                         os.listdir(os.path.join(self.home, "receipts")))

    def test_a_malformed_sha_or_unknown_area_starts_nothing(self):
        sha = self.commit()
        r = self.start("HEAD")
        self.assertEqual(r.returncode, 4)
        self.assertIn("bad-sha", r.stderr)
        r = self.start(sha, areas="clients")
        self.assertEqual(r.returncode, 4)
        self.assertIn("area-unknown", r.stderr)

    def test_a_malformed_areas_file_at_the_commit_starts_nothing(self):
        self.commit()
        with open(os.path.join(self.repo, ".claude/verification/areas.json"), "w") as f:
            f.write("{")
        git(self.repo, "commit", "-q", "-am", "break it")
        r = self.start(git(self.repo, "rev-parse", "HEAD"))
        self.assertEqual(r.returncode, 4)
        self.assertIn("areas-not-json", r.stderr)

    def test_a_repo_that_has_not_opted_in(self):
        with open(os.path.join(self.repo, "README"), "w") as f:
            f.write("x")
        git(self.repo, "add", "README")
        git(self.repo, "commit", "-q", "-m", "plain")
        r = self.start(git(self.repo, "rev-parse", "HEAD"))
        self.assertEqual(r.returncode, 3)
        self.assertIn("areas-missing", r.stderr)


def pipe_pending(fd):
    """How many bytes sit unread in the pipe whose read end is `fd`."""
    import struct
    import termios
    return struct.unpack("i", fcntl.ioctl(fd, termios.FIONREAD, b"\0\0\0\0"))[0]


if __name__ == "__main__":
    unittest.main()
