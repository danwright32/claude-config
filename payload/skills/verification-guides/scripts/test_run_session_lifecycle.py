"""Tests for how run_session.py starts and ends a run in the cases beside the plain one: its report
stream, a native project with no serve, a failure while start sets the run up, and a suite killed as a
process group. Built on run_fixture.py, whose header says how a run a test starts is made and how it
always ends.
"""

import contextlib
import errno
import fcntl
import io
import json
import os
import select
import shutil
import signal
import subprocess
import sys
import time
import unittest
from unittest import mock

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import run_session  # noqa: E402
import verification as v  # noqa: E402
from run_fixture import (  # noqa: E402
    DISK_FULL, FAKE_SANDBOX, HELD_FIRST, HERE, MEASURED, RECOVER_BY_RECEIPT, RunFixture, alive, git,
    live_members, stop_limit, wait_for_file, wait_gone,
)
import children  # noqa: E402

# Fails this suite when a child it started, or a stand in serve carrying its mark, outlives it.
tearDownModule = children.end_of_suite


# The real functions, taken before any test patches them, so an injected failure can let every
# other call through untouched.
REAL_GIT = run_session.git
REAL_UPDATE_RECEIPT = run_session.update_receipt
REAL_WRITE_WHOLE = run_session.write_whole
REAL_POPEN = subprocess.Popen
REAL_MAKEDIRS = os.makedirs


def fail_initial_receipt(rdir, **fields):
    if "schema" in fields:
        raise OSError(errno.ENOSPC, "No space left on device")
    return REAL_UPDATE_RECEIPT(rdir, **fields)


def fail_after_worktree_add(repo, *args, check=True):
    r = REAL_GIT(repo, *args, check=check)
    if args[:2] == ("worktree", "add"):
        raise OSError(errno.EIO, "Input/output error")
    return r


def fail_areas_copy(path, *args, **kwargs):
    if path.endswith(os.sep + "areas.json"):
        raise OSError(errno.ENOSPC, "No space left on device")
    return REAL_WRITE_WHOLE(path, *args, **kwargs)


def copy_partly(dest, *args, **kwargs):
    """The run's copy of its scripts, begun and then out of room."""
    os.mkdir(dest, 0o700)
    raise DISK_FULL


def fail_supervisor_launch(argv, *args, **kwargs):
    if "_supervise" in argv:
        raise OSError(errno.EAGAIN, "Resource temporarily unavailable")
    # What run_session starts through here no test cleanup stops, so the suite holds it: the end
    # check fails on it, and stops it, if a test leaves it running.
    return children.adopt(REAL_POPEN(argv, *args, **kwargs))


class PassThroughTests(unittest.TestCase):
    def test_a_child_started_through_the_pass_through_is_held_by_the_suite(self):
        p = fail_supervisor_launch(
            [sys.executable, "-c", "import time; time.sleep(30)", children.mark()])
        self.addCleanup(children.REGISTRY.stop, p)
        self.assertIn(p, [c.p for c in children.REGISTRY.children])


def fail_receipt_folder(path, *args, **kwargs):
    if os.path.basename(os.path.dirname(path)) == "receipts":
        raise OSError(errno.ENOSPC, "No space left on device")
    return REAL_MAKEDIRS(path, *args, **kwargs)


def identity(pid):
    """The process group and start time ps shows for `pid`, or None when no process has it."""
    out = subprocess.run(["ps", "-o", "pgid=,lstart=", "-p", str(pid)], capture_output=True, text=True,
                         env=dict(os.environ, LC_ALL="C"))
    return out.stdout.strip() or None


def lock_holders(path):
    """The pids holding `path` open, read with lsof: for supervisor.lock, the supervisor alone,
    since the file is opened non-inheritable and no child of the supervisor holds it."""
    out = subprocess.run(["lsof", "-t", path], capture_output=True, text=True)
    return [int(p) for p in out.stdout.split()]


class ReportStreamTests(RunFixture):
    """A run leaves no report stream of its own running once it is over (claude-config#5237).

    `log stream` is filtered to the run's own tag, so once the run is over it never writes again,
    and a stream whose reader is gone never learns it, so it runs until something signals it. Each test
    reads the stream's group from the receipt while the supervisor is alive, and its members with
    ps, then ends the run a different way and asks ps whether any of those processes is left."""

    def live_stream(self, rid):
        """The stream's group and its members, read while the run is live. A member still there
        when the test ends, started when it was read, is killed by the pid read here."""
        pgid = self.receipt(rid).get("egress_monitor_pgid")
        if not pgid:
            self.skipTest("UNMEASURED, not passed: the egress monitor did not start on this Mac, so the run had"
                          " no report stream")
        members = live_members(pgid)
        self.assertTrue(members, "the report stream was not running while the run was live")
        seen = {pid: identity(pid) for pid in members}
        self.addCleanup(self.end_leftovers, seen)
        return pgid, members

    def end_leftovers(self, seen):
        for pid, was in seen.items():
            if was and identity(pid) == was:
                os.kill(pid, signal.SIGKILL)

    def assert_none_left(self, members, why):
        self.assertEqual(wait_gone(members), [], why)

    @MEASURED
    def test_a_stopped_run_leaves_no_report_stream_running(self):
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        pgid, members = self.live_stream(rid)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        # Asked once, with no wait: the stop has returned, so the stream must be gone already.
        self.assertEqual(live_members(pgid), [], "the report stream outlived the stop of its run")
        self.assertEqual([p for p in members if alive(p)], [], "a process of the report stream outlived the stop")

    @MEASURED
    def test_a_run_whose_supervisor_is_killed_ends_its_report_stream_with_no_stop(self):
        # Nothing may ever run `stop`: the session that started the run can be gone too. The stream
        # must end with its supervisor, as the beat program does.
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rec = self.receipt(rid)
        pgid, members = self.live_stream(rid)
        self.assertTrue(run_session.supervisor_alive(os.path.join(self.home, "receipts", rid)))
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.assert_none_left(members, "the report stream outlived its supervisor, and nothing but a `stop` that may"
                                       " never come would end it")

    @MEASURED
    def test_a_run_whose_supervisor_dies_while_ending_it_leaves_no_report_stream_after_the_recovery(self):
        # The supervisor began its stop, which takes back the record that lets a later `stop` end
        # its groups by number, and was killed in the project's stop command. That later `stop`
        # signals nothing (see run_session.forbid_recovery), so the stream must have ended already.
        self.stand_in("stopper", HELD_FIRST % {
            "python": sys.executable, "name": "stopper",
            # The project's stop command is what ends the app here, as it often is: nothing else will.
            # Only its first call does, while the supervisor still holds serve, so the pid is serve's.
            "before": "import signal\n    with open(os.path.join(fake, 'serve.pid')) as f:\n"
                      "        os.kill(int(f.read()), signal.SIGTERM)",
            "then": "open(os.path.join(fake, 'stop-ran'), 'w').close()"})
        self.hold()
        r = self.start(self.commit(stop='"$FAKE_DIR/bin/stopper"'))
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir = os.path.join(self.home, "receipts", rid)
        rec = self.receipt(rid)
        pgid, members = self.live_stream(rid)
        stopping = children.start(self, self.cli("stop", rid), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True, env=self.env())
        self.assertIsNotNone(wait_for_file(os.path.join(self.fake, "stopper-held", "pid"), 120),
                             "the supervisor never ran the project's stop command")
        self.assertFalse(os.path.exists(run_session.kept(rdir, RECOVER_BY_RECEIPT)),
                         "the supervisor ran the project's stop command before it took back recovery by number")
        self.assertTrue(run_session.supervisor_alive(rdir))
        os.kill(rec["supervisor_pid"], signal.SIGKILL)
        self.let_go()
        stopping.communicate(timeout=stop_limit(rdir))
        self.assertEqual(self.receipt(rid)["stopped_by"], "recovered")
        self.assert_none_left(members, "the report stream outlived a supervisor that died while ending its run,"
                                       " and the `stop` that recovered the run may not signal its number")

    @unittest.skipIf(sys.platform != "darwin", "UNMEASURED, not passed: the monitor whose start holds the"
                     " supervisor here only starts on macOS")
    def test_a_supervisor_killed_while_its_monitor_starts_leaves_no_report_stream(self):
        # The stream runs from before its number is in the receipt: the monitor records it only once
        # the stream has shown its canaries. A supervisor killed in that time leaves a stream no
        # `stop` has a number for, so the stream must end with the supervisor.
        self.stand_in("log", HELD_FIRST % {
            "python": sys.executable, "name": "log", "then": "",
            "before": 'print("Filtering the log data using the fake predicate", flush=True)'})
        self.hold()
        self.extra_env = {"VERIFICATION_EGRESS_LOG": os.path.join(self.fake, "bin", "log"),
                          "VERIFICATION_EGRESS_SANDBOX": self.stand_in("sandbox-exec", FAKE_SANDBOX)}
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 120}}
        sha = self.commit()
        children.start(self, self.cli("start", "--repo", self.repo, "--sha", sha, "--base", sha, "--areas", "invoices"),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env(),
                       pass_fds=self.tie[:1])
        said = wait_for_file(os.path.join(self.fake, "log-held", "pid"), 120)
        self.assertIsNotNone(said, "the supervisor never started its report stream")
        stream = int(said)
        rid = self.only_receipt_id()
        self.started.append(rid)
        rdir = os.path.join(self.home, "receipts", rid)
        self.assertIsNone(self.receipt(rid)["egress_monitor_pgid"], "the stream's number was recorded before it"
                          " had shown its canaries")
        holders = lock_holders(run_session.kept(rdir, "supervisor.lock"))
        self.assertEqual(len(holders), 1, "the supervisor is the one process holding its lock: %s" % holders)
        os.kill(holders[0], signal.SIGKILL)
        self.assert_none_left([stream], "a report stream whose number was not yet recorded outlived its supervisor")


NATIVE_AREAS = [{"name": "invoices", "guide": ".claude/verification/guides/invoices.md", "owns": ["src/**"],
                 "screens": [{"name": "list", "test": "AppHostedTests/VerificationScreens",
                              "frame": "invoice-list", "seed": "demo"}]}]


class NativeRunTests(RunFixture):
    """A project whose areas are all native runs with no url, serve or ready (claude-config#2951).

    The supervisor still owns the run: it holds the project's lock, runs the egress monitor around
    every drive call, and stops on `stop` or the deadline, running the project's stop command and
    removing the worktree. There is simply no serve process for it to start or stop.
    """

    doc_over = {"url": None, "seeds": {"demo": {"synthetic": True, "why": "made up for the fixture"}},
                "areas": NATIVE_AREAS}
    native = dict(serve=None, ready=None, native_shot="true")

    def test_start_drive_stop_with_nothing_served(self):
        sha = self.commit(**self.native)
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        self.assertIsNone(out["url"])
        rid = out["receipt_id"]
        rec = self.receipt(rid)
        self.assertIsNone(rec["url"])
        self.assertIsNone(rec["serve_pid"])
        self.assertIsNone(rec["serve_pgid"])
        self.assertTrue(rec["supervisor_pid"])
        self.assertTrue(rec["ready_at"])
        self.assertEqual(rec["build_stamp"], sha)
        self.assertIsNone(rec["stopped_at"])
        self.assertTrue(os.path.isdir(rec["worktree"]))
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts", rid, "serve.log")))

        # A VERIFICATION_URL inherited from the caller must not reach the helper as if it were served.
        self.extra_env = {"VERIFICATION_URL": "http://127.0.0.1:9"}
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "screenshot-native", "x")
        self.assertEqual(d.returncode, 0, d.stderr)
        with open(os.path.join(self.fake, "drive-url")) as f:
            self.assertEqual(f.read(), "")

        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "stop", rec)
        self.assertIsNone(rec["serve_exit"])
        self.assertTrue(rec["worktree_removed"])
        self.assertFalse(os.path.exists(rec["worktree"]))
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")), "project stop never ran")

    SHOT = ["screenshot-native", "AppHostedTests/VerificationScreens", "invoice-list", "1440", "dark",
            "invoices__list__head__1440__dark.png", "0"]
    DUE = ["invoices__list__head__%d__%s.png" % (w, t) for w in (1440, 1280) for t in ("light", "dark")]
    SHOT_STUB = r'''
import os, struct, sys, zlib
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
width = int(os.environ["VERIFICATION_SHOT_WIDTH"])
raw = b"".join(b"\x00" + b"\x7f" * (width * 3) for _ in range(2))
with open(os.environ["VERIFICATION_SHOT_FILE"], "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, 2, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
with open(os.path.join(os.environ["FAKE_DIR"], "shot-by"), "w") as f:
    f.write(sys.argv[1])
'''

    def native_shot_run(self):
        stub = os.path.join(self.repo, "scripts", "shot_stub.py")
        os.makedirs(os.path.dirname(stub), exist_ok=True)
        with open(stub, "w") as f:
            f.write(self.SHOT_STUB)
        sha = self.commit(**dict(self.native, native_shot="python3 scripts/shot_stub.py own",
                                 drive="%s %s" % (sys.executable, os.path.join(HERE, "shoot_native.py"))))
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        return rid, os.path.join(self.home, "receipts", rid)

    def shot_by(self):
        try:
            with open(os.path.join(self.fake, "shot-by")) as f:
                return f.read()
        except FileNotFoundError:
            return None

    def test_a_native_shot_runs_only_the_command_of_the_runs_own_areas_json(self):
        rid, rdir = self.native_shot_run()
        beside = os.path.join(rdir, "areas.json")
        self.assertFalse(os.path.exists(beside), "the fixture is not a run as claude-config#5389 left it")

        def left_by_the_served_app():
            with open(os.path.join(self.repo, v.AREAS_PATH)) as f:
                planted = json.load(f)
            planted["commands"]["native_shot"] = "python3 scripts/shot_stub.py planted"
            with open(beside, "w") as f:
                json.dump(planted, f)

        def named_by_the_caller():
            os.remove(beside)
            self.extra_env = {"VERIFICATION_NATIVE_SHOT": "python3 scripts/shot_stub.py inherited"}
        for what, arrange in (("no areas.json in the receipt folder", lambda: None),
                              ("an areas.json the served app left there", left_by_the_served_app),
                              ("a command the caller of drive names", named_by_the_caller)):
            with self.subTest(case=what):
                arrange()
                for left in (os.path.join(self.fake, "shot-by"), os.path.join(rdir, self.SHOT[5])):
                    if os.path.exists(left):
                        os.remove(left)
                d = self.run_cli("drive", rid, "--area", "invoices", "--", *self.SHOT)
                self.assertEqual(self.shot_by(), "own", d.stderr)
                self.assertEqual(d.returncode, 0, d.stderr)
                self.assertTrue(os.path.isfile(os.path.join(rdir, self.SHOT[5])), d.stderr)

    def render(self, rid, **area):
        import test_verification as tv
        transcripts = os.path.join(self.fake, "projects")
        nonce = "vg-" + "5" * 16
        tv.transcript(os.path.join(transcripts, "p/s/subagents/agent-a5632.jsonl"), "brief " + nonce, "a5632")
        body = os.path.join(self.fake, "body.md")
        with open(body, "w") as f:
            f.write("No done when list.\n")
        draft = {"receipt_id": rid, "nonce": nonce, "areas": [dict({
            "area": "invoices", "checks": [{"id": c, "result": "pass", "note": "seen"} for c in ("C1", "C2", "C3")],
            "done_when": [], "screenshots": [], "guide_edits": []}, **area)]}
        return subprocess.run([sys.executable, os.path.join(HERE, "verification.py"), "record", "render", "--pr-body", body],
                              input=json.dumps(draft), capture_output=True, text=True, errors="replace",
                              env=dict(self.env(), VERIFICATION_TRANSCRIPTS=transcripts))

    def test_a_run_whose_head_pictures_were_shot_and_never_published_cannot_post_a_record_that_reads_complete(self):
        rid, rdir = self.native_shot_run()
        self.assertEqual(v.load_record(rid, self.home)["pictures_due"], {"invoices": self.DUE})
        areas = os.path.join(self.repo, v.AREAS_PATH)
        listed = subprocess.run([sys.executable, os.path.join(HERE, "screenshots.py"), "shots", areas, "--areas", "invoices"],
                                capture_output=True, text=True, errors="replace", env=self.env())
        self.assertEqual([s["name"] for s in json.loads(listed.stdout) if s["side"] == "head"], self.DUE, listed.stderr)
        shot = subprocess.run([sys.executable, os.path.join(HERE, "screenshots.py"), "shoot", rid, "--side", "head",
                               "--areas-file", areas], capture_output=True, text=True, errors="replace", env=self.env())
        self.assertEqual(shot.returncode, 0, shot.stderr)
        self.assertEqual(self.run_cli("stop", rid).returncode, 0)

        left_out = self.render(rid)
        self.assertEqual(left_out.returncode, 4, left_out.stderr)
        self.assertEqual(left_out.stdout, "")
        for kind in ("render-pictures-left-out", "render-pictures-unpublished"):
            self.assertIn("verification: %s: " % kind, left_out.stderr)
        unpublished = self.render(rid, screenshots=self.DUE)
        self.assertEqual(unpublished.returncode, 4, unpublished.stderr)
        self.assertNotIn("render-pictures-left-out", unpublished.stderr)
        self.assertIn("verification: render-pictures-unpublished: ", unpublished.stderr)

        why = "stop exited 1, so no base run was taken"
        owed = self.render(rid, screenshots=self.DUE, pictures_owed=why)
        self.assertEqual(owed.returncode, 0, owed.stderr)
        self.assertIn("### invoices: 3 of 3 checks pass, pictures owed", owed.stdout)
        rec = v.parse_comment(owed.stdout)["records"][0]
        self.assertEqual(rec["pictures"], {"due": 4, "owed": {"why": why, "not_listed": [], "published": False}})

    def test_a_second_start_is_still_refused_while_a_native_run_is_live(self):
        sha = self.commit(**self.native)
        self.assertEqual(self.start(sha).returncode, 0)
        again = self.start(sha, scale="0")
        self.assertNotEqual(again.returncode, 0)
        self.assertIn("run-busy", again.stderr)

    def test_the_deadline_still_ends_a_native_run(self):
        self.start(self.commit(**self.native), deadline="0")
        rid = self.only_receipt_id()
        rdir = os.path.join(self.home, "receipts", rid)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "deadline", rec)
        self.assertTrue(rec["worktree_removed"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")))

    def test_a_native_run_ends_when_its_lifeline_is_cut(self):
        # With nothing served the supervisor sleeps out its deadline, and the stop must still wake it.
        r = self.start(self.commit(**self.native))
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        self.cut_lifeline()
        rdir = os.path.join(self.home, "receipts", rid)
        run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], "caller_gone", rec)
        self.assertTrue(rec["worktree_removed"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")))

    def test_a_mixed_project_without_serve_is_refused_before_anything_starts(self):
        areas = NATIVE_AREAS + [{"name": "clients", "guide": ".claude/verification/guides/invoices.md",
                                 "owns": ["web/**"], "screens": [{"name": "list", "path": "/clients", "seed": "demo"}]}]
        self.doc_over = dict(self.doc_over, areas=areas)
        r = self.start(self.commit(**self.native))
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("areas-web-needs-serve", r.stderr)
        self.assertIn("url, commands.serve, commands.ready", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.home, "receipts")), "a refused start made a receipt")


class StartSetupFailureTests(RunFixture):
    """Any failure while start sets a run up runs the same cleanup as a named refusal (#1570).

    start is called in process so a failure can be injected at each setup step; an injection after
    a step lets that step's real work happen first, so the worktree is really there to be left
    behind. Nothing here starts serve: each failure lands before the supervisor exists.
    """

    def start_in_process(self, sha, *patches):
        with contextlib.ExitStack() as stack:
            stack.enter_context(mock.patch.dict(os.environ, self.env()))
            for p in patches:
                stack.enter_context(p)
            return run_session.start(self.repo, sha, "invoices", base=sha)

    def worktree_of(self, rid):
        return os.path.join(self.home, "receipts", rid, "worktree")

    def assert_lock_released(self):
        fd = os.open(run_session.repo_lock(self.home, run_session.project_of(self.repo)), os.O_RDWR)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)  # BlockingIOError while still held
        finally:
            os.close(fd)

    def assert_abandoned(self, stopped_by, detail_has):
        rid = self.only_receipt_id()
        rec = self.receipt(rid)
        self.assertEqual(rec["stopped_by"], stopped_by, rec)
        self.assertTrue(rec["stopped_at"], rec)
        self.assertIn(detail_has, rec["stop_detail"])
        wt = self.worktree_of(rid)
        self.assertFalse(os.path.exists(wt), "worktree left behind")
        self.assertTrue(rec["worktree_removed"], rec)
        self.assertNotIn(wt, git(self.repo, "worktree", "list", "--porcelain"))
        self.assert_lock_released()
        return rec

    def assert_refused(self, ctx, kind, message_has):
        problems = ctx.exception.problems
        self.assertEqual(problems[0][0], kind, problems)
        self.assertIn(message_has, problems[0][1])
        return problems

    def test_a_disk_full_writing_the_first_receipt(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "update_receipt",
                                                         side_effect=fail_initial_receipt))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "OSError")

    def test_an_error_after_the_worktree_was_added(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "git", side_effect=fail_after_worktree_add))
        self.assert_refused(ctx, "start-error", "Input/output error")
        self.assert_abandoned("start_error", "Input/output error")

    def test_a_disk_full_copying_areas_json(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "write_whole", side_effect=fail_areas_copy))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "No space left on device")

    def test_a_disk_full_copying_a_guide(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.egress, "keep_guides", side_effect=DISK_FULL))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "No space left on device")

    def test_a_disk_full_copying_the_runs_own_scripts(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.pinned, "keep", side_effect=copy_partly))
        self.assert_refused(ctx, "disk-full", "No space left on device")
        self.assert_abandoned("start_error", "No space left on device")

    def test_the_supervisor_failing_to_launch(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.subprocess, "Popen",
                                                         side_effect=fail_supervisor_launch))
        self.assert_refused(ctx, "start-error", "Resource temporarily unavailable")
        self.assert_abandoned("start_error", "Resource temporarily unavailable")

    def test_an_interrupt_during_setup_is_cleaned_up_and_raised_again(self):
        sha = self.commit()
        with self.assertRaises(KeyboardInterrupt):
            self.start_in_process(sha, mock.patch.object(run_session.egress, "keep_guides",
                                                         side_effect=KeyboardInterrupt()))
        self.assert_abandoned("start_interrupted", "KeyboardInterrupt")

    def test_a_named_refusal_during_setup_keeps_its_own_name(self):
        sha = self.commit()
        refusal = v.VerificationError(("guide-unreadable", "the guide could not be read"))
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session, "guides_from_base", side_effect=refusal))
        self.assert_refused(ctx, "guide-unreadable", "the guide could not be read")
        rec = self.assert_abandoned("start_failed", "the guide could not be read")
        # A project that names no egress method was to be measured, and the receipt says so.
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["method"], rec["egress"]["monitor"]),
                         ("unmeasured", "measure", run_session.egress.MONITOR))

    def test_a_start_abandoned_under_the_method_that_refuses_says_so_in_its_receipt(self):
        self.doc_over = {"egress": {"method": "refuse"}}
        sha = self.commit()
        refusal = v.VerificationError(("guide-unreadable", "the guide could not be read"))
        with self.assertRaises(v.VerificationError):
            self.start_in_process(sha, mock.patch.object(run_session, "guides_from_base", side_effect=refusal))
        rec = self.assert_abandoned("start_failed", "the guide could not be read")
        self.assertEqual((rec["egress"]["verdict"], rec["egress"]["method"], rec["egress"]["monitor"]),
                         ("unmeasured", "refuse", run_session.egress.REFUSING_MONITOR))

    def test_a_cleanup_that_fails_is_reported_beside_the_original_error(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha,
                                  mock.patch.object(run_session.egress, "keep_guides", side_effect=DISK_FULL),
                                  mock.patch.object(run_session, "remove_worktree",
                                                    side_effect=OSError(errno.EACCES, "Permission denied")))
        problems = self.assert_refused(ctx, "disk-full", "No space left on device")
        cleanup = [m for k, m in problems if k == "start-cleanup-failed"]
        self.assertEqual(len(cleanup), 1, problems)
        self.assertIn("Permission denied", cleanup[0])
        rec = self.receipt(self.only_receipt_id())
        self.assertEqual(rec["stopped_by"], "start_error", rec)
        self.assertFalse(rec["worktree_removed"], rec)
        self.assertIn("Permission denied", rec["stop_detail"])
        self.assert_lock_released()
        shutil.rmtree(self.worktree_of(self.only_receipt_id()), ignore_errors=True)

    def test_a_worktree_that_will_not_go_is_reported(self):
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha,
                                  mock.patch.object(run_session.egress, "keep_guides", side_effect=DISK_FULL),
                                  mock.patch.object(run_session, "remove_worktree", return_value=False))
        problems = self.assert_refused(ctx, "disk-full", "No space left on device")
        cleanup = [m for k, m in problems if k == "start-cleanup-failed"]
        self.assertEqual(len(cleanup), 1, problems)
        self.assertIn(self.worktree_of(self.only_receipt_id()), cleanup[0])
        self.assert_lock_released()

    def test_a_stop_that_cannot_be_recorded_is_reported(self):
        # The receipt folder itself could not be made, so there is nowhere to record the stop: the
        # refusal says so rather than implying the receipt holds one.
        sha = self.commit()
        with self.assertRaises(v.VerificationError) as ctx:
            self.start_in_process(sha, mock.patch.object(run_session.os, "makedirs", side_effect=fail_receipt_folder))
        problems = self.assert_refused(ctx, "disk-full", "No space left on device")
        cleanup = [m for k, m in problems if k == "start-cleanup-failed"]
        self.assertEqual(len(cleanup), 1, problems)
        self.assertIn("stop could not be recorded", cleanup[0])
        self.assert_lock_released()

    def test_the_cli_names_the_original_error(self):
        sha = self.commit()
        err = io.StringIO()
        with contextlib.redirect_stderr(err), \
                mock.patch.object(run_session.egress, "keep_guides", side_effect=DISK_FULL), \
                mock.patch.dict(os.environ, self.env()):
            code = run_session.main(["start", "--repo", self.repo, "--sha", sha, "--base", sha, "--areas", "invoices"])
        self.assertEqual(code, 8, err.getvalue())
        self.assertIn("disk-full", err.getvalue())
        self.assertIn("No space left on device", err.getvalue())
        self.assert_abandoned("start_error", "No space left on device")


# A test suite, as payload/hooks/test-skill-python-tests-4.sh runs one: this process builds the
# fixture of run_fixture.py, starts runs through it exactly as the tests do, says what it started, and
# then waits to be killed. argv: the scripts folder, then one word for each run it is to hold, "tied"
# (the fixture's lifeline in place, as every test above has it) or "untied" (no lifeline, as every
# real run Dan's sessions start has it).
#
# It is itself tied to the test that started it (the #3807 review): it waits by reading its input,
# a pipe only that test writes, so when that test is gone, however it went, the read ends and this
# suite stops what it started and leaves. Killed, as the tests below kill it, it does none of that.
# An untied run can be tied to nothing, which is what it is: its one bound is a shortened deadline.
SUITE = r'''
import json, os, subprocess, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import run_fixture as t
held, said = [], []
for word in sys.argv[2:]:
    f = t.RunFixture()
    f.lifeline = word == "tied"
    f.setUp()
    held.append(f)
    r = f.start(f.commit(), deadline="1" if f.lifeline else t.UNTIED_DEADLINE_SCALE)
    said.append({"base": os.path.dirname(f.repo), "home": f.home, "code": r.returncode,
                 "out": r.stdout, "err": r.stderr})
print(json.dumps(said), flush=True)
sys.stdin.read()
ended = []
for f in held:
    for rid in f.started:
        subprocess.run(f.cli("stop", rid), capture_output=True, text=True, env=f.env())
        ended.append(f.receipt(rid))
print(json.dumps(ended), flush=True)  # its folders go when it leaves, so it says how each run ended
'''
SUITE_START_LIMIT_S = 600  # how long a suite may take to bring its runs up: a limit, never a wait


def read_line(pipe, limit_s):
    """One line from a pipe, waited for no longer than limit_s. Returns the line and None, or what
    there was of one and why there is no more: the writer ended, or the limit passed."""
    got, deadline = b"", time.monotonic() + limit_s
    while not got.endswith(b"\n"):
        left = deadline - time.monotonic()
        if left <= 0 or not select.select([pipe], [], [], left)[0]:
            return got, "it said nothing more within %ss" % limit_s
        chunk = os.read(pipe.fileno(), 65536)
        if not chunk:
            return got, "it ended"
        got += chunk
    return got, None


class SuiteStoppedAsAGroupTests(unittest.TestCase):
    """A suite killed as a process group must not leave a run of its own behind (claude-config#3682).

    The supervisor starts in a session of its own, so a signal to the suite's group never reaches
    it. Every process here is stopped by a pid or receipt this test recorded, never by matching a
    command line (L1011), and nothing waits a fixed time (L290).
    """

    def start_suite(self, *ties):
        """Start a suite that holds one run for each word in `ties`. Returns the suite and, for each
        run in that order, its receipt folder and its receipt as it stood once the run was up."""
        suite = children.start(self, [sys.executable, "-B", "-c", SUITE, HERE] + list(ties), stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        # The suite prints once its runs are up, or dies saying why. The wait for that has a limit,
        # so a start that hangs fails this test and can never hang it (the #3807 review).
        line, why = read_line(suite.stdout, SUITE_START_LIMIT_S)
        if why:
            self.kill_suite(suite)
            self.fail("the suite did not say what it started (%s); it said: %r %s"
                      % (why, line, suite.stderr.read().decode(errors="replace")[-2000:]))
        runs = []
        for said in json.loads(line):
            self.addCleanup(shutil.rmtree, said["base"], True)
            self.assertEqual(said["code"], 0, said["err"])
            rid = json.loads(said["out"])["receipt_id"]
            rdir = os.path.join(said["home"], "receipts", rid)
            with open(os.path.join(rdir, "receipt.json")) as f:
                rec = json.load(f)
            self.addCleanup(self.stop_run, said["home"], rid, rec)
            self.assertTrue(run_session.supervisor_alive(rdir), "the run was not up when the suite said it was")
            runs.append((rdir, rec))
        return suite, runs

    def kill_suite(self, suite):
        """Stop the suite as a group, the way a cut short push gate does."""
        if suite.poll() is None:
            os.killpg(suite.pid, signal.SIGKILL)
        suite.wait()

    def stop_run(self, home, rid, rec):
        """Stop the run by its receipt (which signals only the supervisor whose lock is held), then
        confirm by the pids it recorded that nothing it started is left."""
        env = dict(os.environ, VERIFICATION_HOME=home, VERIFICATION_TIME_SCALE="1", VERIFICATION_DEADLINE_SCALE="1")
        env.pop("VERIFICATION_LIFELINE_FD", None)
        subprocess.run([sys.executable, os.path.join(HERE, "run_session.py"), "stop", rid],
                       capture_output=True, text=True, env=env)
        self.assertEqual(wait_gone([rec["supervisor_pid"], rec["serve_pid"]]), [], "the run's processes outlived its stop")
        for pgid in (rec["serve_pgid"], rec.get("egress_monitor_pgid")):
            if pgid:
                self.assertEqual(live_members(pgid), [], "process group %s outlived the stop" % pgid)

    def on_disk(self, rdir):
        with open(os.path.join(rdir, "receipt.json")) as f:
            return json.load(f)

    def assert_ended_by_its_lifeline(self, rdir, rec):
        try:
            run_session.wait_for_supervisor(rdir, timeout_s=stop_limit(rdir))
        except v.VerificationError as e:
            self.fail("the supervisor outlived the suite that started it: %s" % e)
        done = self.on_disk(rdir)
        self.assertEqual(done["stopped_by"], "caller_gone", done)
        self.assertEqual(wait_gone([rec["serve_pid"]]), [], "serve outlived the supervisor that stopped it")
        self.assertEqual(live_members(rec["serve_pgid"]), [], "serve's group outlived the stop")
        self.assertTrue(done["worktree_removed"], done)

    def test_a_run_ends_when_the_suite_that_started_it_is_stopped_as_a_group(self):
        suite, (run,) = self.start_suite("tied")
        self.kill_suite(suite)
        self.assert_ended_by_its_lifeline(*run)

    def test_a_run_with_no_lifeline_outlives_the_suite_that_started_it(self):
        # Every real run: start returns, and the run must keep serving for the drive and stop calls
        # that come in later processes, until stop, serve exiting or its deadline.
        #
        # Looking the moment the suite is dead proves nothing: a run wrongly tied to its caller would
        # still be in the middle of stopping, with every sign of life (the #3807 review). So the suite
        # holds a second run that IS tied, and this waits on the condition that one has ended by its
        # lifeline, receipt written. Both runs lost the suite in the same instant, and by the time
        # the tied one has finished a whole stop, an untied one that was going to react has: the
        # first thing a lifeline that ends does is record why.
        suite, (untied, tied) = self.start_suite("untied", "tied")
        self.kill_suite(suite)
        self.assert_ended_by_its_lifeline(*tied)
        rdir, rec = untied
        self.assertFalse(os.path.exists(run_session.kept(rdir, "stop-reason")),
                         "a run with no lifeline was asked to stop when its caller went")
        self.assertTrue(run_session.supervisor_alive(rdir), "a run with no lifeline ended with its caller")
        self.assertTrue(alive(rec["supervisor_pid"]))
        self.assertTrue(live_members(rec["serve_pgid"]), "serve ended with the caller of a run that has no lifeline")
        self.assertIsNone(self.on_disk(rdir)["stopped_at"])
        # And it is still a run in every way: a later process stops it, and the receipt says `stop` did.
        self.stop_run(os.path.dirname(os.path.dirname(rdir)), os.path.basename(rdir), rec)
        self.assertEqual(self.on_disk(rdir)["stopped_by"], "stop")

    def test_a_suite_whose_starter_is_gone_stops_the_run_it_held_and_leaves(self):
        # The suite is not killed here. Its starter going away, which is all the death of this test
        # would do to it, is its input ending: the untied run it holds would otherwise be left with
        # nothing but its deadline (the #3807 review).
        suite, ((rdir, rec),) = self.start_suite("untied")
        limit = stop_limit(rdir) + 60  # read now: the suite's folders go with it
        suite.stdin.close()
        line, why = read_line(suite.stdout, limit)
        self.assertIsNone(why, "the suite did not stop its run once the test that started it let go of it"
                          " (%s); it said: %r" % (why, line))
        (done,) = json.loads(line)
        self.assertEqual((done["receipt_id"], done["stopped_by"]), (rec["receipt_id"], "stop"), done)
        self.assertTrue(done["worktree_removed"], done)
        try:
            suite.wait(timeout=limit)
        except subprocess.TimeoutExpired:
            self.fail("the suite was still running after the test that started it let go of it")
        self.assertEqual(wait_gone([rec["supervisor_pid"], rec["serve_pid"]]), [], "left behind by the suite")
        self.assertEqual(live_members(rec["serve_pgid"]), [], "serve's group outlived the suite's stop")


if __name__ == "__main__":
    unittest.main()
