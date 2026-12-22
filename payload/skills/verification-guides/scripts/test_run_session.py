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
    HELD_FIRST, NO_SANDBOX, RECOVER_BY_RECEIPT, RECOVER_BY_RECEIPT_SAYS, RunFixture, git,
    live_members, make_pipe, running_from, stop_limit, wait_for_file, wait_gone, wait_group_empty,
    wait_not_running,
)
import children  # noqa: E402

# Fails this suite when a child it started, or a stand in serve carrying its mark, outlives it.
tearDownModule = children.end_of_suite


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
        # by the numbers in the run's record, and the file in the run's own folder says so.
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
        children.start(self, self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env(),
                       pass_fds=self.tie[:1])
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


# The line of each entry script that hands a command naming a run to that run's own copy. The
# stand in for a later install below goes in right after it, so whatever runs past it is the new
# install, and a script with no such line is the new install from its first line.
HAND_OFF = "pinned.hand_off("
# What every script of the later install does once it runs: says so, and refuses.
INSTALLED_RAN = ("import os as _o, sys as _s; open(_o.path.join(_o.environ['FAKE_DIR'], 'installed-ran'), 'a')"
                 ".write(' '.join(_s.argv) + '\\n'); _s.exit('a script installed after the run started ran: '"
                 " + ' '.join(_s.argv))")


def skill_without_tests(source, dest):
    """Copy the skill folder at `source` to `dest` as an install lays it out, its tests left out."""
    import shutil
    shutil.copytree(source, dest, ignore=shutil.ignore_patterns("test*", "__pycache__"))


def install_a_later_version(skill):
    """Rewrite every script of the installed skill at `skill` as a config pull would install a later
    version: each one refuses as soon as anything past its hand off runs. The hand off itself
    (pinned.py) is kept, as every later version keeps it."""
    scripts = os.path.join(skill, "scripts")
    for name in sorted(os.listdir(scripts)):
        path = os.path.join(scripts, name)
        if not name.endswith(".py") or name == "pinned.py":
            continue
        with open(path) as f:
            lines = f.read().split("\n")
        at = [i for i, line in enumerate(lines) if HAND_OFF in line]
        if len(at) > 1:
            raise AssertionError("%s hands off in %d places" % (name, len(at)))
        if at:
            indent = lines[at[0]][:len(lines[at[0]]) - len(lines[at[0]].lstrip())]
            lines.insert(at[0] + 1, indent + INSTALLED_RAN)
        else:
            lines.insert(0, INSTALLED_RAN)
        with open(path + ".new", "w") as f:
            f.write("\n".join(lines))
        os.replace(path + ".new", path)
    with open(os.path.join(skill, "kernel-log-readings.json"), "w") as f:
        f.write("{ not what any version wrote")


class RunKeepsItsOwnScriptsTests(RunFixture):
    """A config pull that installs new scripts while a run is going changes nothing for that run
    (claude-config#5419): `start` copies the skill into the run's own folder, and every later step
    that names the run is run by that copy."""

    def setUp(self):
        super().setUp()
        self.skill = os.path.join(os.path.dirname(self.home), "installed", "verification-guides")
        skill_without_tests(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), self.skill)
        self.installed = os.path.join(self.skill, "scripts")

    def cli(self, *args):
        return [sys.executable, os.path.join(self.installed, "run_session.py")] + list(args)

    def installed_cli(self, script, *args, data=None):
        return subprocess.run([sys.executable, os.path.join(self.installed, script)] + list(args),
                              input=data, capture_output=True, text=True, errors="replace", env=self.env(),
                              pass_fds=self.tie[:1] if self.tie else ())

    def runner_transcript(self, nonce):
        root = os.path.join(os.path.dirname(self.home), "transcripts")
        path = os.path.join(root, "proj", "s1", "subagents", "agent-runner01.jsonl")
        os.makedirs(os.path.dirname(path))
        with open(path, "w") as f:
            f.write(json.dumps({"parentUuid": None, "isSidechain": True, "agentId": "runner01", "type": "user",
                                "message": {"role": "user", "content": "Run brief. Nonce " + nonce},
                                "uuid": "u1"}) + "\n")
        return root

    def test_a_pull_mid_run_changes_nothing_for_the_run_already_going(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        install_a_later_version(self.skill)

        steps = [
            ("drive", self.installed_cli("run_session.py", "drive", rid, "--area", "invoices", "--", "open", "/")),
            ("status", self.installed_cli("run_session.py", "status", rid)),
            ("shoot", self.installed_cli("screenshots.py", "shoot", rid, "--side", "head", "--areas-file",
                                         os.path.join(self.repo, v.AREAS_PATH))),
            ("stop", self.installed_cli("run_session.py", "stop", rid)),
            ("receipt show", self.installed_cli("verification.py", "receipt", "show", rid)),
        ]
        for step, done in steps:
            self.assertEqual(done.returncode, 0, "%s: %s" % (step, done.stderr))
        self.assert_fully_stopped(self.receipt(rid), "stop")

        nonce = v.new_nonce()
        self.extra_env = dict(self.extra_env, VERIFICATION_TRANSCRIPTS=self.runner_transcript(nonce))
        body = os.path.join(self.fake, "body.md")
        with open(body, "w") as f:
            f.write("No done when list.\n")
        draft = {"receipt_id": rid, "nonce": nonce, "areas": [{
            "area": "invoices", "checks": [{"id": c, "result": "pass", "note": "seen"} for c in ("C1", "C2", "C3")],
            "done_when": [], "screenshots": [], "guide_edits": []}]}
        rendered = self.installed_cli("verification.py", "record", "render", "--pr-body", body, data=json.dumps(draft))
        self.assertEqual(rendered.returncode, 0, "render: %s" % rendered.stderr)
        self.assertIn("Receipt `%s`" % rid, rendered.stdout)
        for check in ("C1", "C2", "C3"):
            self.assertIn(check, rendered.stdout)

        ran = os.path.join(self.fake, "installed-ran")
        self.assertFalse(os.path.exists(ran), "the later install ran for the run: %s"
                         % (open(ran).read() if os.path.exists(ran) else ""))

    def test_the_supervisor_runs_from_the_runs_own_copy(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        out = subprocess.run(["ps", "-o", "command=", "-p", str(self.receipt(rid)["supervisor_pid"])],
                             capture_output=True, text=True, errors="replace")
        self.assertEqual(out.returncode, 0, out.stderr)
        own = os.path.join(self.home, "kept", rid, "skill", "scripts", "run_session.py")
        self.assertIn(own + " _supervise", out.stdout)

    def start_base(self, sha, head):
        r = self.installed_cli("run_session.py", "start", "--repo", self.repo, "--sha", sha, "--areas", "invoices",
                               "--scripts-of", head)
        if r.returncode == 0:
            self.started.append(json.loads(r.stdout)["receipt_id"])
        return r

    def test_a_base_run_started_after_a_pull_runs_wholly_by_the_head_runs_copy(self):
        import pinned
        sha = self.commit()
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        head = json.loads(r.stdout)["receipt_id"]
        stopped = self.installed_cli("run_session.py", "stop", head)
        self.assertEqual(stopped.returncode, 0, stopped.stderr)
        install_a_later_version(self.skill)

        r = self.start_base(sha, head)
        self.assertEqual(r.returncode, 0, r.stderr)
        base = json.loads(r.stdout)["receipt_id"]
        out = subprocess.run(["ps", "-o", "command=", "-p", str(self.receipt(base)["supervisor_pid"])],
                             capture_output=True, text=True, errors="replace")
        self.assertIn(os.path.join(self.home, "kept", base, "skill", "scripts", "run_session.py") + " _supervise",
                      out.stdout)
        steps = [
            ("drive", self.installed_cli("run_session.py", "drive", base, "--area", "invoices", "--", "open", "/")),
            ("shoot", self.installed_cli("screenshots.py", "shoot", base, "--side", "base", "--areas-file",
                                         os.path.join(self.repo, v.AREAS_PATH))),
            ("status", self.installed_cli("run_session.py", "status", base)),
            ("stop", self.installed_cli("run_session.py", "stop", base)),
        ]
        for step, done in steps:
            self.assertEqual(done.returncode, 0, "%s: %s" % (step, done.stderr))
        self.assert_fully_stopped(self.receipt(base), "stop")
        ran = os.path.join(self.fake, "installed-ran")
        self.assertFalse(os.path.exists(ran), "the later install ran for the base run: %s"
                         % (open(ran).read() if os.path.exists(ran) else ""))

        shared, own = pinned.copy_folder(base, self.home), pinned.copy_folder(head, self.home)
        self.assertTrue(os.path.islink(shared), "the base run made a copy of its own")
        self.assertTrue(os.path.samefile(shared, own))

    def test_a_base_run_of_a_head_that_keeps_no_copy_is_refused_and_nothing_is_started(self):
        sha = self.commit()
        r = self.start_base(sha, HandOffTests.RID)
        self.assertEqual(r.returncode, 3, r.stderr)
        self.assertIn("run-copy-missing", r.stderr)
        self.assertIn(HandOffTests.RID, r.stderr)
        # A base run started without --scripts-of keeps a copy of its own, which the screenshots
        # step refuses beside a head with none, so the way out is a new head run.
        self.assertIn("start the head run again", r.stderr)
        self.assertNotIn("without --scripts-of", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a run was started")
        r = self.start_base(sha, "../" + HandOffTests.RID)
        self.assertIn("receipt-bad-id", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a run was started")

    def test_a_base_run_of_a_head_whose_copy_lacks_the_script_is_refused_by_name(self):
        os.makedirs(os.path.join(self.home, "kept", HandOffTests.RID, "skill", "scripts"))
        r = self.start_base(self.commit(), HandOffTests.RID)
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("run-copy-incomplete", r.stderr)
        self.assertIn(HandOffTests.RID, r.stderr)
        self.assertIn("run_session.py", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a run was started")

    def test_compare_after_a_pull_runs_the_base_by_the_head_runs_copy_shoots_and_stops_it(self):
        import pinned
        self.doc_over = {"seeds": {"demo": {"synthetic": True, "why": "made up rows"}},
                         "areas": [{"name": "invoices", "guide": ".claude/verification/guides/invoices.md",
                                    "owns": ["src/**"],
                                    "screens": [{"name": "list", "path": "/invoices", "seed": "demo"}]}]}
        shoots = "sh -c 'test \"$1\" != screenshot || printf shot > \"$VERIFICATION_RECEIPT_DIR/$5\"' drive"
        base = self.commit(drive=shoots)
        os.makedirs(os.path.join(self.repo, "src"))
        with open(os.path.join(self.repo, "src", "list.txt"), "w") as f:
            f.write("the change\n")
        sha = self.commit(drive=shoots)
        areas = os.path.join(self.repo, v.AREAS_PATH)
        self.stand_in("gh", "#!/bin/sh\necho 'gh: a stand in, with no GitHub behind it' >&2\nexit 1\n")
        self.extra_env = dict(self.extra_env, PATH=self.path_first())

        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        head = json.loads(r.stdout)["receipt_id"]
        for step in (("screenshots.py", "shoot", head, "--side", "head", "--areas-file", areas),
                     ("run_session.py", "stop", head)):
            done = self.installed_cli(*step)
            self.assertEqual(done.returncode, 0, "%s: %s" % (step[1], done.stderr))
        install_a_later_version(self.skill)

        how = ("--areas-file", areas, "--repo", "o/r", "--pr", "7")
        r = self.installed_cli("run_session.py", "compare", head, "--base", base, *how)
        runs = sorted(os.listdir(os.path.join(self.home, "receipts")))
        self.started.extend(rid for rid in runs if rid != head)
        self.assertEqual(len(runs), 2, runs)
        rid = [one for one in runs if one != head][0]
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("verification: screenshots-body-unreadable:", r.stderr)
        self.assertIn("verification: base-run-kept:", r.stderr)
        self.assertIn("run_session.py compare %s --base-receipt %s --areas-file %s --repo o/r --pr 7"
                      % (head, rid, areas), r.stderr)

        ran = self.receipt(rid)
        self.assertEqual(ran["head_sha"], base)
        self.assert_fully_stopped(ran, "stop")
        self.assertTrue(os.path.islink(pinned.copy_folder(rid, self.home)), "the base run made a copy of its own")
        self.assertTrue(os.path.samefile(pinned.copy_folder(rid, self.home), pinned.copy_folder(head, self.home)))
        shots = [s["name"] for s in run_session.shots.required_shots(v.load_areas(areas), ["invoices"])
                 if s["side"] == "base"]
        self.assertTrue(shots)
        for name in shots:
            self.assertTrue(os.path.isfile(os.path.join(self.home, "receipts", rid, name)), name)

        again = self.installed_cli("run_session.py", "compare", head, "--base-receipt", rid, *how)
        self.assertEqual(again.returncode, 4, again.stderr)
        self.assertIn("verification: screenshots-body-unreadable:", again.stderr)
        self.assertNotIn("base-run-kept", again.stderr)
        self.assertEqual(sorted(os.listdir(os.path.join(self.home, "receipts"))), runs, "the rerun started a run")
        ran = os.path.join(self.fake, "installed-ran")
        self.assertFalse(os.path.exists(ran), "the later install ran for the comparison: %s"
                         % (open(ran).read() if os.path.exists(ran) else ""))


class HandOffTests(unittest.TestCase):
    """pinned.py's copy of the skill and its hand off, without a run (claude-config#5419)."""

    RID = "20261219T010203Z-abcdef0-123456"

    def setUp(self):
        import tempfile
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.realpath(self.tmp.name)
        self.skill = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    def test_the_copy_holds_the_whole_skill_but_its_tests_and_is_read_only(self):
        import pinned
        dest = os.path.join(self.home, "copy")
        scripts = pinned.keep(dest, source=self.skill)
        self.assertEqual(scripts, os.path.join(dest, "scripts"))
        want, got = set(), set()
        for root, folder, base in ((self.skill, want, True), (dest, got, False)):
            for at, dirs, files in os.walk(root):
                dirs[:] = [d for d in dirs if d != "__pycache__"]
                for name in files:
                    rel = os.path.relpath(os.path.join(at, name), root)
                    if base and any(part.startswith(("test", ".")) for part in rel.split(os.sep)):
                        continue
                    folder.add(rel)
        self.assertEqual(got, want)
        for rel in ("scripts/run_session.py", "scripts/pinned.py", "kernel-log-readings.json"):
            self.assertIn(rel, got)
        self.assertFalse([r for r in got if os.path.basename(r).startswith("test")], got)
        self.assertEqual(os.stat(os.path.join(scripts, "run_session.py")).st_mode & 0o777, 0o400)
        with self.assertRaises(FileExistsError):
            pinned.keep(dest, source=self.skill)

    def test_the_copy_is_in_the_runs_own_folder(self):
        import egress
        import pinned
        self.assertEqual(pinned.copy_folder(self.RID, self.home),
                         os.path.join(egress.kept_folder(v.receipt_dir(self.RID, self.home)), "skill"))
        self.assertIs(v.RECEIPT_ID_RE, pinned.RECEIPT_ID_RE)

    def test_the_run_a_command_names(self):
        import pinned
        rid = self.RID
        for words, want in (
                ([rid, "--area", "a", "--", "open", "/"], rid),
                ([rid, "--areas-file", "f", "--repo", "o/r", "--pr", "1", "--base-receipt", "b"], rid),
                (["--base-receipt", "b", "--pr", "1", rid], rid),
                (["--areas-file=f", rid], rid),
                (["--", rid], None),
                ([], None)):
            self.assertEqual(pinned.run_named(words), want, words)

    def hand_off(self, argv, commands, render=False, stdin=b"", options=None):
        """Call the hand off of an installed script beside no copy and return the program it ran,
        or None when it went on itself."""
        from unittest import mock
        import io
        import pinned
        entry = os.path.join(self.home, "installed", "run_session.py")
        os.makedirs(os.path.dirname(entry), exist_ok=True)
        open(entry, "w").close()
        ran = []
        fake_stdin = io.TextIOWrapper(io.BytesIO(stdin))
        with mock.patch.dict(os.environ, {"VERIFICATION_HOME": self.home}), \
                mock.patch.object(pinned.os, "execv", side_effect=lambda exe, args: ran.append(args[1])), \
                mock.patch.object(pinned.sys, "stdin", fake_stdin):
            pinned.hand_off(entry, argv, commands, render=render, options=options or {})
            left = pinned.stdin_bytes()
        return (ran[0] if ran else None), left

    def make_copy(self):
        copy = os.path.join(self.home, "kept", self.RID, "skill", "scripts", "run_session.py")
        os.makedirs(os.path.dirname(copy))
        open(copy, "w").close()
        return copy

    def test_a_command_naming_a_run_with_a_copy_is_run_by_the_copy(self):
        copy = self.make_copy()
        commands = (("stop",), ("screenshots",), ("receipt", "show"))
        for argv in (["stop", self.RID], ["screenshots", self.RID, "--areas-file", "f", "--base-receipt", "b"],
                     ["receipt", "show", self.RID]):
            self.assertEqual(self.hand_off(argv, commands)[0], copy, argv)

    def test_a_run_that_keeps_no_copy_and_other_commands_go_on_as_installed(self):
        self.assertEqual(self.hand_off(["stop", self.RID], (("stop",),)), (None, b""))
        self.make_copy()
        self.assertEqual(self.hand_off(["start", "--repo", "r"], (("stop",),)), (None, b""))
        self.assertEqual(self.hand_off(["stop", "not-a-receipt"], (("stop",),)), (None, b""))

    def test_a_render_with_no_copy_reads_the_draft_it_was_given(self):
        draft = json.dumps({"receipt_id": self.RID, "areas": []}).encode()
        self.assertEqual(self.hand_off(["record", "render", "--pr-body", "b"], (), render=True, stdin=draft),
                         (None, draft))

    def render_through_a_copy_that(self, does):
        """Run an installed entry whose render is handed to a run's copy doing `does`, and return the
        entry's own exit status as subprocess reports it."""
        import subprocess
        scripts = os.path.dirname(os.path.abspath(__file__))
        entry = os.path.join(self.home, "installed", "render_entry.py")
        os.makedirs(os.path.dirname(entry))
        with open(entry, "w") as f:
            f.write("import sys\nsys.path.insert(0, %r)\nimport pinned\n"
                    "pinned.hand_off(__file__, sys.argv[1:], (), render=True)\n" % scripts)
        copy = os.path.join(self.home, "kept", self.RID, "skill", "scripts", "render_entry.py")
        os.makedirs(os.path.dirname(copy))
        with open(copy, "w") as f:
            f.write("import os, signal, sys\nsys.stdin.buffer.read()\n" + does + "\n")
        draft = json.dumps({"receipt_id": self.RID}).encode()
        return subprocess.run([sys.executable, entry, "record", "render"], input=draft,
                              env=dict(os.environ, VERIFICATION_HOME=self.home), timeout=60).returncode

    def test_a_handed_off_render_killed_by_a_signal_ends_by_that_signal(self):
        self.assertEqual(self.render_through_a_copy_that("os.kill(os.getpid(), signal.SIGTERM)"), -signal.SIGTERM)

    def test_a_handed_off_render_passes_on_its_exit_code(self):
        self.assertEqual(self.render_through_a_copy_that("sys.exit(3)"), 3)

    def test_a_copy_that_fails_partway_leaves_no_copy(self):
        import pinned
        source = os.path.join(self.home, "source")
        os.makedirs(os.path.join(source, "scripts"))
        for name in ("a.py", "b.py", "c.py"):
            with open(os.path.join(source, "scripts", name), "w") as f:
                f.write("# %s\n" % name)
        unreadable = os.path.join(source, "scripts", "b.py")
        os.chmod(unreadable, 0)
        self.addCleanup(os.chmod, unreadable, 0o600)
        # Root, and any user allowed past file modes, reads the file anyway, so the copy cannot be
        # made to fail here and a red would not tell a fault from that.
        try:
            open(unreadable).close()
        except PermissionError:
            pass
        else:
            self.skipTest("UNMEASURED, not passed: this user (uid %d) reads a file with no read permission,"
                          " so no copy can be made to fail partway" % os.geteuid())
        dest = pinned.copy_folder(self.RID, self.home)
        os.makedirs(os.path.dirname(dest))
        with self.assertRaises(PermissionError):
            pinned.keep(dest, source=source)
        self.assertEqual(os.listdir(os.path.dirname(dest)), [], "a partial copy was left in the run's folder")

    def test_a_copy_without_the_script_asked_for_refuses_by_name(self):
        import io
        from contextlib import redirect_stderr
        os.makedirs(os.path.join(self.home, "kept", self.RID, "skill", "scripts"))
        err = io.StringIO()
        with redirect_stderr(err), self.assertRaises(SystemExit) as ctx:
            self.hand_off(["stop", self.RID], (("stop",),))
        self.assertEqual(ctx.exception.code, 8)
        self.assertIn("run-copy-incomplete", err.getvalue())
        self.assertIn(self.RID, err.getvalue())
        self.assertIn("run_session.py", err.getvalue())

    BASE = "20261219T020304Z-1234567-abcdef"

    def test_a_shared_copy_is_one_link_to_the_head_runs_copy_and_never_a_second_copy(self):
        import pinned
        copy = self.make_copy()
        dest = pinned.copy_folder(self.BASE, self.home)
        os.makedirs(os.path.dirname(dest))
        self.assertEqual(pinned.share(dest, pinned.copy_folder(self.RID, self.home)), os.path.join(dest, "scripts"))
        self.assertTrue(os.path.islink(dest))
        self.assertFalse(os.path.isabs(os.readlink(dest)), "a link that names the folder whole breaks if it moves")
        self.assertTrue(os.path.samefile(os.path.join(dest, "scripts", "run_session.py"), copy))
        with self.assertRaises(FileExistsError):
            pinned.share(dest, pinned.copy_folder(self.RID, self.home))

    def test_a_run_sharing_a_copy_that_is_gone_refuses_by_name(self):
        import io
        import pinned
        from contextlib import redirect_stderr
        dest = pinned.copy_folder(self.BASE, self.home)
        os.makedirs(os.path.dirname(dest))
        pinned.share(dest, pinned.copy_folder(self.RID, self.home))
        err = io.StringIO()
        with redirect_stderr(err), self.assertRaises(SystemExit) as ctx:
            self.hand_off(["stop", self.BASE], (("stop",),))
        self.assertEqual(ctx.exception.code, 8)
        self.assertIn("run-copy-incomplete", err.getvalue())
        self.assertIn(self.BASE, err.getvalue())

    def test_a_base_start_not_run_by_the_head_runs_copy_is_refused(self):
        from unittest import mock
        self.make_copy()
        with mock.patch.dict(os.environ, {"VERIFICATION_HOME": self.home}), \
                self.assertRaises(v.VerificationError) as ctx:
            run_session.running_copy_of(self.RID)
        kind, message = ctx.exception.problems[0]
        self.assertEqual(kind, "run-copy-not-used")
        self.assertEqual(ctx.exception.code, 3)
        self.assertIn("not by the copy run %s keeps" % self.RID, message)

    def test_a_start_naming_a_head_run_is_run_by_that_runs_copy(self):
        copy = self.make_copy()
        options = {"start": "--scripts-of"}
        for argv in (["start", "--repo", "r", "--sha", "s", "--areas", "a", "--scripts-of", self.RID],
                     ["start", "--scripts-of=%s" % self.RID, "--repo", "r"]):
            self.assertEqual(self.hand_off(argv, (("stop",),), options=options)[0], copy, argv)
        self.assertEqual(self.hand_off(["start", "--repo", "r"], (("stop",),), options=options), (None, b""))


# A stand in for a run's copy of an entry script: it says which script ran and with what, and exits 0.
COPY_SAYS = "import os, sys\nopen(os.environ['COPY_RAN'], 'a').write(os.path.basename(__file__) + ' ' + ' '.join(sys.argv[1:]) + '\\n')\n"


class EveryStepHandsOffTests(unittest.TestCase):
    """Each command of each entry script that names a run is handed to that run's copy: the script
    beside this test is run as installed, and the run's copy is a stand in that says it ran."""

    RID = HandOffTests.RID

    def setUp(self):
        import tempfile
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.realpath(self.tmp.name)
        copy = os.path.join(self.home, "kept", self.RID, "skill", "scripts")
        os.makedirs(copy)
        for name in ("run_session.py", "screenshots.py", "verification.py"):
            with open(os.path.join(copy, name), "w") as f:
                f.write(COPY_SAYS)
        self.said = os.path.join(self.home, "copy-ran")

    def test_each_command_naming_a_run_runs_the_runs_copy(self):
        here = os.path.dirname(os.path.abspath(__file__))
        rid, draft = self.RID, json.dumps({"receipt_id": self.RID})
        for script, argv, data in (
                ("run_session.py", ["drive", rid, "--area", "a", "--", "open", "/"], None),
                ("run_session.py", ["stop", rid], None),
                ("run_session.py", ["status", rid], None),
                ("run_session.py", ["screenshots", rid, "--areas-file", "f", "--repo", "o/r", "--pr", "1",
                                    "--base-receipt", rid], None),
                ("run_session.py", ["compare", rid, "--areas-file", "f", "--repo", "o/r", "--pr", "1",
                                    "--base", "0" * 40], None),
                ("run_session.py", ["start", "--repo", "r", "--sha", "s", "--areas", "a", "--scripts-of", rid], None),
                ("screenshots.py",["shoot", rid, "--side", "head", "--areas-file", "f"], None),
                ("verification.py", ["receipt", "show", rid], None),
                ("verification.py", ["record", "render", "--pr-body", "b"], draft)):
            if os.path.exists(self.said):
                os.unlink(self.said)
            r = subprocess.run([sys.executable, os.path.join(here, script)] + argv, input=data, text=True,
                               capture_output=True, errors="replace",
                               env=dict(os.environ, VERIFICATION_HOME=self.home, COPY_RAN=self.said))
            self.assertEqual(r.returncode, 0, "%s %s: %s" % (script, argv[0], r.stderr))
            with open(self.said) as f:
                self.assertEqual(f.read(), "%s %s\n" % (script, " ".join(argv)), (script, argv))


def pipe_pending(fd):
    """How many bytes sit unread in the pipe whose read end is `fd`."""
    import struct
    import termios
    return struct.unpack("i", fcntl.ioctl(fd, termios.FIONREAD, b"\0\0\0\0"))[0]


if __name__ == "__main__":
    unittest.main()
