import json
import os
import signal
import subprocess
import sys
import time
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import egress  # noqa: E402
from egress_fixture import (  # noqa: E402
    WITHHELD_AFTER_S, SETUP_NEVER_S, REGISTRY, EgressRun,
)
from run_fixture import (  # noqa: E402
    MEASURED, NO_SANDBOX, SETUP_COMMAND, live_members, wait_for, wait_for_file, wait_group_empty,
)

tearDownModule = children.end_of_suite


class SetupTests(EgressRun):
    """The project's setup command (claude-config#5343), in whole runs: it runs in the worktree to
    its end before serve is started, under a profile of its own, and what it reaches is judged
    against egress.setup_allow and never against the app's egress.allow, which judges serve and
    the drive helper exactly as it did. A setup that fails, is ended at its limit or is stopped
    starts no serve, and that run never reads clean."""


    def setUp(self):
        super().setUp()
        self.wait_until_nothing_holds(REGISTRY)

    def wait_until_nothing_holds(self, address, within=60):
        """Wait on the condition, up to a limit: no program this user runs holding a connection to
        `address`. A helper the test before left running holds one for a moment after its run is
        stopped, and the next run's listing at setup's end would find it. Where no listing can be
        read here (no lsof, as on a Linux runner), that listing cannot be read either, so a held
        connection cannot reach the next run and there is nothing to wait for."""
        deadline = time.monotonic() + within
        while True:
            try:
                sockets = egress.open_sockets()
            except egress.Unavailable:
                return
            holding = [(o["process"], o["pid"]) for o in sockets if o["address"] == address]
            if not holding:
                return
            if time.monotonic() >= deadline:
                self.fail("a connection to %s was still held %ss into this test, by %s" % (address, within, holding))
            time.sleep(0.1)

    def setting_up(self, how="", allow=(), setup_allow=None, **timeouts):
        """A project whose setup does `how` (FAKE_SETUP), with these two lists and timeouts."""
        self.extra_env = dict(self.extra_env, FAKE_SETUP=how, FAKE_SETUP_HOST=REGISTRY)
        lists = {"allow": list(allow)}
        if setup_allow is not None:
            lists["setup_allow"] = list(setup_allow)
        self.doc_over = {"egress": lists, "timeouts": dict({"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600,
                                                            "stop_s": 10}, **timeouts)}
        return {"setup": SETUP_COMMAND}

    def setup_ran(self):
        with open(os.path.join(self.fake, "setup-ran")) as f:
            return f.read().splitlines()

    def by_setup(self, egress):
        """(address, allowed, when) of each destination the receipt says setup reached."""
        return [(d["address"], d["allowed"], d["when"]) for d in egress["destinations"] if d.get("by") == "setup"]

    def by_the_app(self, egress):
        return [(d["address"], d["allowed"]) for d in egress["destinations"] if "by" not in d]

    def listing(self, egress):
        """What the receipt says of the listing of open connections taken at setup's end, which
        must have been taken in every run whose setup ended."""
        taken = egress["setup"]["open_connections"]
        self.assertEqual((taken["state"], taken["why"]), ("taken", None), egress)
        return taken

    def wait_for_the_app_to_be_named(self, rid, address):
        """Wait on the condition, the monitor naming the address for a connection that is not
        setup's (a report with no `by`, or a line of the kernel's log tied to the run), never a
        fixed time. Setup's own report of the same address is in the log already, so the address
        alone says nothing. Ends too once a test connection has gone WITHHELD_AFTER_S unreported,
        as wait_for_named does, and the receipt then decides what the run read."""
        path = os.path.join(self.home, "receipts", rid, "egress.jsonl")
        deadline = time.monotonic() + 60
        unreported_since = {}
        while time.monotonic() < deadline:
            made, reported = set(), set()
            with open(path) as f:
                for line in f:
                    try:
                        ev = json.loads(line)
                    except ValueError:  # a line still being written
                        continue
                    if address in (ev.get("addresses") or ()) and (
                            (ev.get("event") == "report" and "by" not in ev)
                            or (ev.get("event") == "kernel" and ev.get("whose") == "run")):
                        return
                    if ev.get("event") == "beat-fired":
                        made.add(ev["beat"])
                    elif ev.get("event") == "beat":
                        reported.add(ev["beat"])
            now = time.monotonic()
            for beat in made - reported:
                unreported_since.setdefault(beat, now)
            if any(now - since >= WITHHELD_AFTER_S for beat, since in unreported_since.items() if beat not in reported):
                return
            time.sleep(0.05)
        self.fail("the monitor never named %s for the app in %s" % (address, path))

    def refused_start(self, sha, kind="setup-failed"):
        """A start that setup ended: what it said, and the run's receipt."""
        r = self.start(sha)
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("verification: %s:" % kind, r.stderr)
        rec = self.receipt(self.only_receipt_id())
        return r, rec

    def assert_nothing_was_served(self, rec, stopped_by="setup_failed"):
        self.assertEqual((rec["stopped_by"], rec["serve_pid"], rec["serve_pgid"]), (stopped_by, None, None), rec)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started after a setup that"
                         " did not run to its end")
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIsNone(rec["egress"].get("measured_to"), rec["egress"])
        self.assertIsNone(rec["setup_pgid"], rec)
        self.assertEqual(live_members(rec["setup_pid"]), [], "setup's process group outlived the run")
        self.assertTrue(rec["worktree_removed"], rec)
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")), "the project's stop command never ran")

    @MEASURED
    def test_setup_runs_in_the_worktree_to_its_end_before_serve_and_one_that_reaches_nothing_is_clean(self):
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up())
        self.assertEqual(self.setup_ran(), [rec["worktree"], "before serve"])
        self.assertEqual((rec["setup_exit"], rec["setup_pgid"]), (0, None), rec)
        self.assertTrue(rec["setup_pid"] and rec["setup_pid"] != rec["serve_pid"], rec)
        with open(os.path.join(self.home, "receipts", rid, "setup.log")) as f:
            self.assertEqual(f.read(), "setup says: nothing to do\n")
        egress = rec["egress"]
        self.assertEqual((egress["setup"]["state"], egress["setup"]["why"]), ("ended", None), egress)
        self.assertEqual(egress["setup"]["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assertEqual(egress["destinations"], [], egress)
        if self.withheld(egress):
            return self.assertIn(egress["verdict"], ("clean", "unmeasured"), egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertIn("none from setup", egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_setup_reaching_a_host_on_its_own_list_is_clean_and_the_record_says_it_was_setup(self):
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("reach", setup_allow=[REGISTRY]))
        egress = rec["egress"]
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"], "setup's host joined the app's list")
        self.assertEqual(egress["setup"]["allowed_hosts"], ["127.0.0.1", "localhost", "::1", REGISTRY])
        self.assertEqual(self.by_the_app(egress), [], egress)
        if self.withheld(egress):
            self.assertLessEqual(set(self.by_setup(egress)), {(REGISTRY, True, "during")}, egress)
            self.assertEqual(self.listing(egress)["held"], [], egress)
            return self.assertIn(egress["verdict"], ("clean", "unmeasured"), egress)
        sys.stderr.write("[setup's reach was measured, with the kernel's connection log %s] " % egress["kernel"]["state"])
        self.assertEqual(self.by_setup(egress), [(REGISTRY, True, "during")], egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.listing(egress)["held"], [], egress)
        self.assertIn("%s port 9 (%s, by setup)" % (REGISTRY, REGISTRY), egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_the_app_reaching_the_host_setup_may_reach_is_not_clean_in_a_run_whose_setup_reached_it_too(self):
        # Setup and the app both connect out, to one host that is on setup's list alone.
        self.extra_env = dict(self.extra_env, FAKE_CONNECT="outside", FAKE_OUTSIDE=REGISTRY)
        sha = self.commit(**self.setting_up("reach", setup_allow=[REGISTRY]))
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        self.wait_for_the_app_to_be_named(rid, REGISTRY)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        egress = self.receipt(rid)["egress"]
        if self.by_the_app(egress) != [(REGISTRY, False)]:
            # Only a Mac that withheld the app's report may fail to name it by one, and the run is
            # then never clean: the kernel's log names it where that was whole.
            self.assertTrue(self.withheld(egress), egress)
            return self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("serve or the drive helper reached hosts outside egress.allow: %s port 9" % REGISTRY, egress["why"])
        self.assertNotIn("setup reached hosts", egress["why"])
        self.assertLessEqual(set(self.by_setup(egress)), {(REGISTRY, True, "during")}, egress)
        if not self.withheld(egress):
            self.assertEqual(self.by_setup(egress), [(REGISTRY, True, "during")], egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        self.assertIn(REGISTRY, out["text"])

    @MEASURED
    def test_setup_reaching_a_host_outside_its_list_is_not_clean_though_the_app_may_reach_that_host(self):
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("reach", allow=[REGISTRY]))
        egress = rec["egress"]
        self.assertEqual(self.by_the_app(egress), [], egress)
        if not self.by_setup(egress):
            self.assertTrue(self.withheld(egress), egress)
            return self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.by_setup(egress), [(REGISTRY, False, "during")], egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("setup reached hosts outside egress.setup_allow: %s port 9" % REGISTRY, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @MEASURED
    def test_a_process_setup_left_running_that_reaches_setups_host_once_serve_is_up_is_not_clean(self):
        rid, sha, rec = self.run_to_receipt("local", wait_for=REGISTRY,
                                            commands=self.setting_up("linger", setup_allow=[REGISTRY]))
        egress = rec["egress"]
        if not self.by_setup(egress):
            self.assertTrue(self.withheld(egress), egress)
            return self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.by_setup(egress), [(REGISTRY, False, "after")], egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("after setup had ended", egress["why"])

    @MEASURED
    def test_a_connection_setup_opened_and_kept_open_into_serves_window_is_not_excused_by_setups_hosts(self):
        # A helper setup started in a session of its own connects to setup's host while setup runs
        # and holds the connection until the run is stopped: the served app could send through it.
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("keep", setup_allow=[REGISTRY]))
        self.assertTrue(os.path.exists(os.path.join(self.fake, "setup-kept")), "the fixture's helper never connected")
        with open(os.path.join(self.fake, "setup-kept")) as f:
            helper, group, session = map(int, f.read().split())
        # The helper is no member of setup's process group, which the supervisor ended, nor of its
        # session: only looking at who holds a connection finds it.
        self.assertNotIn(rec["setup_pid"], (group, session), "the fixture's helper stayed in setup's group")
        egress = rec["egress"]
        self.assertNotEqual(egress["verdict"], "clean", egress)
        # Whatever reports this Mac withheld: the listing does not rest on them.
        self.assertEqual([(h["address"], h["pid"], h["port"], h["protocol"]) for h in self.listing(egress)["held"]],
                         [(REGISTRY, helper, 9, "tcp")], egress)
        if not self.by_setup(egress):
            self.assertTrue(self.withheld(egress), egress)
            sys.stderr.write("[the kept connection's report was withheld, so only the listing named its holder] ")
            return
        sys.stderr.write("[the kept connection was reported, and recorded as %s] "
                         % sorted({when for a, ok, when in self.by_setup(egress)}))
        self.assertEqual(self.by_setup(egress), [(REGISTRY, False, "open")], egress)
        self.assertEqual([[h["pid"] for h in d["held_by"]] for d in egress["destinations"] if d.get("by") == "setup"],
                         [[helper]], egress)
        self.assertIn("still open when setup had ended", egress["why"])
        self.assertIn("(pid %d)" % helper, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")

    @MEASURED
    def test_the_reports_of_a_burst_setup_made_right_before_it_ended_are_all_placed_before_its_end(self):
        # The kernel folds repeats into one line that it writes later than the connections, and a
        # line stamped after setup's end would be judged as the app's. Five bursts, the last of
        # them as setup ends, and no report of any may land after the end.
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("burst", setup_allow=[REGISTRY]))
        egress = rec["egress"]
        reports = [e for e in self.events(rid, "report") if e.get("by") == "setup"]
        whens = sorted({e["when"] for e in egress["destinations"] + egress["unnamed"] if e.get("by") == "setup"})
        ended = self.events(rid, "setup-ended")
        self.assertEqual(len(ended), 1, ended)
        self.assertEqual([e for e in reports if e["t"] is None], [], "a report under setup's tag carried no time")
        sys.stderr.write("[setup's bursts: %d lines for %d connections reported of 1000 made, placed %s, the last"
                         " stamped %s s before setup's end] "
                         % (len(reports), sum(e["count"] for e in reports), whens,
                            "%.6f" % (ended[0]["t"] - max(e["t"] for e in reports)) if reports else "no"))
        # By the monitor's own log, whatever the verdict made of the run, and then by the verdict.
        self.assertEqual([e for e in reports if e["t"] > ended[0]["t"]], [], "stamped after setup's end: %s" % ended)
        # None placed after setup's end, and none left open: each burst's sockets are closed.
        self.assertLessEqual(set(whens), {"during"}, egress)
        self.assertNotIn("after setup had ended", egress["why"])
        if not reports:
            # Not one of the bursts was reported, so this run shows nothing of where a report lands,
            # and a monitor that lost a thousand reports must not have read clean.
            self.assertNotEqual(egress["verdict"], "clean", egress)

    def test_a_setup_that_fails_starts_no_serve_and_the_run_reads_unmeasured(self):
        r, rec = self.refused_start(self.commit(**self.setting_up("fail")))
        self.assertIn("it exited with 3", r.stderr)
        self.assertIn("setup says: fail", r.stderr)  # the end of setup.log, quoted
        self.assert_nothing_was_served(rec)
        self.assertEqual(rec["setup_exit"], 3, rec)
        self.assertIn("it exited with 3", rec["stop_detail"])
        if not NO_SANDBOX:
            self.assertEqual(rec["egress"]["setup"]["state"], "failed", rec["egress"])
            self.assertIn("it exited with 3", rec["egress"]["why"])
        out = self.merge_verdict(rec["receipt_id"], rec["head_sha"])
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("egress-unmeasured", {p["kind"] for p in out["problems"]})

    def test_a_setup_that_never_ends_is_ended_at_its_limit_and_no_serve_is_started(self):
        r, rec = self.refused_start(self.commit(**self.setting_up("hang", setup_s=1)))
        self.assertIn("did not finish within 1s", r.stderr)
        self.assert_nothing_was_served(rec)
        self.assertIn("did not finish within 1s", rec["stop_detail"])
        if not NO_SANDBOX:
            self.assertEqual(rec["egress"]["setup"]["state"], "failed", rec["egress"])
            self.assertIn("did not finish within 1s", rec["egress"]["why"])

    def start_held_in_setup(self, **timeouts):
        """A `start` not waited for, of a run whose setup is held until this test lets go: the
        process, the run's receipt id and setup's pid, once setup has said it is running and the
        run's record names it."""
        self.hold()
        sha = self.commit(**self.setting_up("held", **timeouts))
        starting = children.start(self, self.cli("start", "--repo", self.repo, "--sha", sha, "--base", sha, "--areas", "invoices"),
                                  env=self.env(), pass_fds=self.tie[:1], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, errors="replace")
        said = wait_for_file(os.path.join(self.fake, "setup.pid"), 120)
        self.assertIsNotNone(said, "setup never started")
        setup_pid, rid = int(said), self.only_receipt_id()
        # Setup can say it runs before the supervisor has written its number into the run's record,
        # and a record read then names no setup at all.
        named = wait_for(lambda: self.receipt(rid).get("setup_pgid") == setup_pid, 120)
        self.assertTrue(named, "the run's record never named setup (process %d): %s" % (setup_pid, self.receipt(rid)))
        self.assert_held_setup_running(setup_pid)
        return starting, rid, setup_pid

    def test_the_caller_going_away_while_setup_runs_ends_setup_and_starts_no_serve(self):
        starting, rid, _ = self.start_held_in_setup()
        self.cut_lifeline()
        out, err = starting.communicate(timeout=300)
        self.assertNotEqual(starting.returncode, 0, out)
        rec = self.receipt(rid)
        self.assert_nothing_was_served(rec, stopped_by="caller_gone")
        if not NO_SANDBOX:
            self.assertIn("a stop was asked for while it was still running", rec["egress"]["why"])

    def test_a_stop_asked_for_while_setup_runs_ends_setup_and_starts_no_serve(self):
        # A limit far past every wait in this test, so only the stop can be what ends setup.
        starting, rid, _ = self.start_held_in_setup(setup_s=SETUP_NEVER_S)
        s = self.run_cli("stop", rid)
        out, err = starting.communicate(timeout=300)
        self.assertNotEqual(starting.returncode, 0, out)
        rec = self.receipt(rid)
        self.assert_nothing_was_served(rec, stopped_by="stop")
        self.assertEqual(s.returncode, 0, s.stderr)
        if not NO_SANDBOX:
            self.assertIn("a stop was asked for while it was still running", rec["egress"]["why"])

    def test_a_stop_after_the_supervisor_was_killed_while_setup_ran_ends_setup_and_reads_unmeasured(self):
        starting, rid, setup_pid = self.start_held_in_setup()
        before = self.receipt(rid)
        self.assertEqual((before["setup_pid"], before["setup_pgid"]), (setup_pid, setup_pid), before)
        os.kill(before["supervisor_pid"], signal.SIGKILL)
        out, err = starting.communicate(timeout=300)
        self.assertNotEqual(starting.returncode, 0, out)
        self.assert_held_setup_running(setup_pid)  # else the stop has nothing to end, and this run shows nothing
        s = self.run_cli("stop", rid)
        rec = self.receipt(rid)
        self.assertEqual((rec["stopped_by"], rec["serve_pid"]), ("recovered", None), (s.stderr, rec))
        self.assertEqual(live_members(setup_pid), [], "setup outlived the stop of its run")
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started")
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])

    def test_a_held_setup_that_ends_while_its_test_still_holds_it_is_named_with_why(self):
        starting, rid, setup_pid = self.start_held_in_setup()
        os.kill(setup_pid, signal.SIGTERM)  # the planted early end
        self.assertEqual(wait_group_empty(setup_pid), [], "the planted end did not end setup")
        out, err = starting.communicate(timeout=300)  # the run ends itself, its setup having failed
        self.assertNotEqual(starting.returncode, 0, out)
        said = "ended while its test still held it: signal %d" % signal.SIGTERM
        with self.assertRaisesRegex(AssertionError, said):
            self.assert_held_setup_running(setup_pid)
        # The same check tearDown makes, which fails a test that never looked.
        with self.assertRaisesRegex(AssertionError, said):
            self.let_go()

    def test_what_setup_leaves_running_in_its_own_group_is_ended_before_serve_is_started(self):
        r = self.start(self.commit(**self.setting_up("leave")))
        self.assertEqual(r.returncode, 0, r.stderr)
        rec = self.receipt(json.loads(r.stdout)["receipt_id"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "setup-left.pid")), "the fixture's setup left nothing")
        self.assertEqual(live_members(rec["setup_pid"]), [], "what setup left in its group was running beside serve")
        self.assertEqual((rec["setup_exit"], rec["setup_pgid"], rec["setup_left"]), (0, None, True), rec)
        self.assertTrue(rec["serve_pid"], rec)


if __name__ == "__main__":
    unittest.main()
