#!/usr/bin/env python3
import fcntl
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import children
import run_session
import verification as v
from run_fixture import RunFixture, git

tearDownModule = children.end_of_suite


class RunsTakeTurns(RunFixture):
    def setUp(self):
        super().setUp()
        self.second = None

    def tearDown(self):
        if self.second is not None:
            children.REGISTRY.stop(self.second)
            self.started = sorted(os.listdir(os.path.join(self.home, "receipts")))
        super().tearDown()

    def worktree(self):
        path = os.path.join(os.path.dirname(self.repo), "second")
        git(self.repo, "worktree", "add", "-q", "--detach", path)
        return path

    def waiting(self, repo, sha):
        env = dict(self.env(), VERIFICATION_TIME_SCALE="0.02")
        self.second = children.start(
            self, self.cli("start", "--repo", repo, "--sha", sha, "--base", sha, "--areas", "invoices"), env=env,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, pass_fds=self.tie[:1])
        return self.second

    def test_a_run_from_another_worktree_waits_for_the_one_ahead_and_then_serves(self):
        sha = self.commit()
        first = json.loads(self.start(sha).stdout)["receipt_id"]
        second = self.waiting(self.worktree(), sha)
        said = second.stderr.readline()
        self.assertIn("waiting for", said)
        self.assertIn(first, said)
        self.assertEqual(os.listdir(os.path.join(self.home, "receipts")), [first])
        self.assertEqual(self.run_cli("stop", first).returncode, 0)
        out, err = second.communicate(timeout=60)
        self.assertEqual(second.returncode, 0, err)
        rid = json.loads(out)["receipt_id"]
        self.assertNotEqual(rid, first)

    def test_a_live_run_holding_its_own_checkouts_lock_alone_is_waited_for_from_every_worktree(self):
        sha = self.commit()
        second = self.worktree()
        locks = os.path.join(run_session.egress.kept_root(self.home), "locks")
        os.makedirs(locks)
        with open(os.path.join(locks, run_session.repo_key(os.path.realpath(self.repo)) + ".lock"), "w") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            held.write("run-before-the-install")
            held.flush()
            waiting = self.waiting(second, sha)
            self.assertIn("waiting for run run-before-the-install", waiting.stderr.readline())
        out, err = waiting.communicate(timeout=60)
        self.assertEqual(waiting.returncode, 0, err)
        self.assertIn("receipt_id", json.loads(out))

    def test_a_checkout_whose_git_folder_is_kept_elsewhere_never_waits_for_itself(self):
        self.commit()
        apart = os.path.join(os.path.dirname(self.repo), "apart")
        git(self.repo, "clone", "-q", "--separate-git-dir", apart + ".git", self.repo, apart)
        for repo in (apart, self.repo):
            with self.subTest(repo):
                os.close(run_session.take_turn(self.home, repo, 0, lambda: False))

    def test_a_start_whose_caller_is_gone_leaves_the_line_and_starts_no_run(self):
        sha = self.commit()
        first = json.loads(self.start(sha).stdout)["receipt_id"]
        kept, self.tie = self.tie, os.pipe()
        self.addCleanup(os.close, self.tie[0])
        waiting = self.waiting(self.worktree(), sha)
        self.assertIn(first, waiting.stderr.readline())
        os.close(self.tie[1])
        self.tie = kept
        _out, err = waiting.communicate(timeout=60)
        self.assertEqual(waiting.returncode, 5, err)
        self.assertIn("left by its caller", err)
        self.assertEqual(os.listdir(os.path.join(self.home, "receipts")), [first])

    def test_two_checkouts_of_one_project_have_one_lock_and_two_projects_have_two(self):
        self.commit()
        other = os.path.join(os.path.dirname(self.repo), "other")
        os.makedirs(other)
        git(other, "init", "-q")
        self.assertEqual(run_session.project_of(self.repo), run_session.project_of(self.worktree()))
        self.assertNotEqual(run_session.project_of(self.repo), run_session.project_of(other))

    def test_a_run_that_waited_its_limit_is_refused_naming_the_one_ahead(self):
        sha = self.commit()
        first = json.loads(self.start(sha).stdout)["receipt_id"]
        r = self.start(sha, scale="0")
        self.assertEqual(r.returncode, 5, r.stderr)
        self.assertIn("run-busy", r.stderr)
        self.assertIn(first, r.stderr.split("run-busy", 1)[1])
        self.assertIn("still waiting", r.stderr)
        self.assertEqual(os.listdir(os.path.join(self.home, "receipts")), [first])


class Turn(unittest.TestCase):
    def turn(self, free_after, limit=600, give_up=lambda: False, ahead=lambda tried: b"run-ahead"):
        tries, said = [], []
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)

        def flock(fd, how):
            tries.append(fd)
            if len(tries) <= free_after:
                raise BlockingIOError()

        with mock.patch.object(run_session.fcntl, "flock", flock), \
                mock.patch.object(run_session, "nap", lambda s: None), \
                mock.patch.object(run_session, "project_of", lambda repo: repo), \
                mock.patch.object(run_session, "checkouts", lambda repo: {repo}), \
                mock.patch.object(run_session, "take_place", lambda home, project: None), \
                mock.patch.object(run_session, "someone_ahead", lambda place: False), \
                mock.patch.object(run_session, "say", said.append), \
                mock.patch.object(run_session.os, "pread", lambda fd, n, at: ahead(len(tries))):
            try:
                os.close(run_session.take_turn(home.name, "/a/project", limit, give_up))
                return "taken", said
            except v.VerificationError as e:
                return e.problems, said

    def test_a_free_lock_is_taken_with_nothing_said(self):
        self.assertEqual(self.turn(0), ("taken", []))

    def test_a_wait_says_it_is_alive_at_least_once_a_minute(self):
        got, said = self.turn(600 // run_session.TURN_POLL_S)
        self.assertEqual(got, "taken")
        self.assertGreaterEqual(len(said), 10)
        self.assertTrue(all("run-ahead" in line for line in said))

    def test_each_run_that_goes_ahead_gets_the_whole_limit_of_its_own(self):
        most = 600 // run_session.TURN_POLL_S
        got, _said = self.turn(3 * most, ahead=lambda tried: b"run-%d" % ((tried - 1) // most))
        self.assertEqual(got, "taken")

    def test_one_run_that_holds_the_app_past_the_limit_still_ends_the_wait(self):
        got, _said = self.turn(3 * (600 // run_session.TURN_POLL_S))
        self.assertEqual(got[0][0], "run-busy")
        self.assertIn("waited 10 minutes", got[0][1])

    def test_the_limit_covers_a_run_that_is_slow_to_start_and_slow_to_stop(self):
        t = dict(v.TIMEOUT_DEFAULTS)
        self.assertGreaterEqual(run_session.run_longest_s(t), t["egress_s"] + t["setup_s"] + t["max_run_s"]
                                + run_session.stop_longest_s(t))

    def test_a_caller_told_to_stop_ends_the_wait(self):
        asked = iter([False, False, True])
        got, _said = self.turn(10 ** 6, give_up=lambda: next(asked))
        self.assertEqual(got[0][0], "run-busy")
        self.assertIn("told to stop", got[0][1])


class TheLine(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)

    def place(self):
        return run_session.take_place(self.home.name, "/a/project")

    def line(self):
        return os.path.dirname(run_session.repo_lock(self.home.name, "/a/project", "any"))

    def test_each_start_waits_for_the_ones_that_came_before_it_and_for_none_after(self):
        first, second, third = self.place(), self.place(), self.place()
        self.assertEqual([run_session.someone_ahead(p) for p in (first, second, third)], [False, True, True])
        run_session.leave_place(first)
        self.assertEqual([run_session.someone_ahead(p) for p in (second, third)], [False, True])
        run_session.leave_place(second)
        run_session.leave_place(third)
        self.assertEqual(os.listdir(self.line()), [])

    def test_a_start_that_died_in_line_holds_nobody_up(self):
        dead, mine = self.place(), self.place()
        os.close(dead[3])
        self.assertFalse(run_session.someone_ahead(mine))
        self.assertEqual(os.listdir(self.line()), [mine[2]])
        run_session.leave_place(mine)

    def test_a_free_app_is_left_to_the_start_that_was_waiting_first(self):
        first = self.place()
        with mock.patch.object(run_session, "nap", lambda s: None), mock.patch.object(run_session, "say", lambda s: None), \
                mock.patch.object(run_session, "project_of", lambda repo: repo), \
                mock.patch.object(run_session, "checkouts", lambda repo: {repo}):
            with self.assertRaises(v.VerificationError) as cm:
                run_session.take_turn(self.home.name, "/a/project", 600, lambda: False)
            self.assertEqual(cm.exception.problems[0][0], "run-busy")
            run_session.leave_place(first)
            os.close(run_session.take_turn(self.home.name, "/a/project", 600, lambda: False))


class CompareWaits(unittest.TestCase):
    def test_a_signal_while_the_base_run_waits_its_turn_ends_the_wait(self):
        def start(repo, sha, areas, scripts_of=None, base=None, give_up=lambda: False):
            self.assertFalse(give_up())
            os.kill(os.getpid(), run_session.signal.SIGTERM)
            for _ in range(500):
                if give_up():
                    v.fail("run-busy", "told to stop")
                time.sleep(0.01)
            self.fail("the wait never heard the signal")

        self.assertIs(threading.current_thread(), threading.main_thread())
        with mock.patch.object(run_session, "start", start):
            with self.assertRaises(v.VerificationError) as ctx:
                run_session.run_base("head", {"repo": "/a"}, "b" * 40, ["invoices"], {})
        self.assertEqual([k for k, _m in ctx.exception.problems], ["run-busy", "compare-signalled"])


if __name__ == "__main__":
    unittest.main()
