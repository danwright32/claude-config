#!/usr/bin/env python3
"""Tests for the egress monitor's second method (claude-config#3576 phase 2, #5393): a profile that
refuses every connection off this machine, proved by a canary at each end of the run.

Every monitor here is made by hand: a project's choice of the method (`egress.method` in
areas.json) is tested where it is read and where a run acts on it. The first classes stand in
for everything the monitor runs and so run anywhere; RealSandbox runs the real profile, the real
canary and the fixture serve under macOS's sandbox, and connects to nothing but this Mac and
addresses reserved for documentation (192.0.2.0/24, 2001:db8::/32).
"""
import json
import os
import select
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import verification as v  # noqa: E402
from run_fixture import FAKE_SERVE, MEASURED, wait_group_empty  # noqa: E402
from test_egress import FakeTable  # noqa: E402

RID = "20261219T230000Z-1234567-abcdef"
BEAT = "egress-beat"  # the name the kernel gives the canary's program in a line of the log
SERVE_LIMIT_S = 120  # how long the fixture serve is waited for: a limit on the condition, never a wait

OUTSIDE = list(egress.REFUSE_CANARY_OUTSIDE)
# The process table of the stand in tests: the supervisor, and a shell that was there before the run.
ME, SHELL, SERVE = 100, 160, 200
TABLE = {1: (0, 1, "launchd"), ME: (1, ME, "Python"), SHELL: (1, SHELL, "zsh")}
HERE_TOO = egress.REFUSE_CANARY_HERE


def said(target, how):
    """What the canary writes of one connect, as bash 3.2 wrote it on macOS 27.2 under the real
    profile and under one that refuses nothing."""
    words = {"refused": "Operation not permitted", "no-route": "No route to host",
             "closed": "Connection refused"}
    if how == "through":
        return "== %s 0\n" % target
    return "canary: connect: %s\ncanary: /dev/%s: %s\n== %s 1\n" % (words[how], target, words[how], target)


def canary(pid=700, **how):
    """One run of the canary: every connect off this machine refused and the one to this machine
    let through, unless a keyword says otherwise for a target by its place (o0 to o3, here). The
    canary stops at the first connect that succeeds, as the real one does."""
    err = ""
    for i, target in enumerate(OUTSIDE):
        what = how.get("o%d" % i, "refused")
        err += said(target, what)
        if what == "through":
            return subprocess.CompletedProcess([], 0, "%d\n" % pid, err)
    err += said(HERE_TOO, how.get("here", "through"))
    return subprocess.CompletedProcess([], 0, "%d\n" % pid, err)


def refusal(pid, tag, process="node", port=443, dupes=None, word="deny(1)"):
    msg = "Sandbox: %s(%d) %s network-outbound remote:*:%d\n%s" % (process, pid, word, port, tag)
    if dupes:
        msg = "%d duplicate reports for %s" % (dupes, msg)
    return json.dumps({"eventMessage": msg}).encode() + b"\n"


class Stream:
    """A stand in for the report stream. It shows `lines` at once, then `late` once `release` is
    set and it has not been stopped, and stays open until it is stopped, as `log stream` does."""

    def __init__(self, lines=(), late=()):
        self.lines, self.late = list(lines), list(late)
        self.release, self.stopped = threading.Event(), threading.Event()
        self.pid, self.returncode, self.stdin = 0, None, None
        self.stdout = self._shown()

    def _shown(self):
        for line in self.lines:
            yield line
        while not self.stopped.is_set():
            if self.release.wait(0.01):
                break
        time.sleep(0.05)  # a line that is on its way, not yet written
        if not self.stopped.is_set():
            for line in self.late:
                yield line
        self.stopped.wait(30)

    def poll(self):
        return self.returncode

    def wait(self, timeout=None):
        self.stopped.set()
        self.returncode = -15
        return self.returncode


class Profile(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.text = egress.refuse_all_profile_text("vg-egress-x", self.tmp.name)

    def test_every_remote_address_is_refused_under_the_refusals_message_and_this_machine_is_let_through_last(self):
        rules = [line for line in self.text.splitlines() if "network-outbound" in line]
        self.assertEqual(rules, ['(deny network-outbound (remote ip "*:*") (with message "vg-egress-x-refused"))',
                                 '(allow network-outbound (remote ip "localhost:*"))'])

    def test_nothing_in_it_asks_for_a_report_or_names_a_program(self):
        self.assertNotIn("with report", self.text)
        self.assertNotIn("process-path", self.text)

    def test_it_carries_the_rules_about_files_every_profile_carries_before_any_rule_about_connections(self):
        closed = egress.closed_text(self.tmp.name)
        self.assertTrue(closed)
        self.assertTrue(self.text.startswith("(version 1)\n(allow default)\n" + closed), self.text)

    def test_the_measuring_profiles_are_as_they_were(self):
        serve = egress.profile_text("vg-egress-x", self.tmp.name)
        self.assertIn('(allow network-outbound (remote ip "*:*") (with report) (with message "vg-egress-x"))', serve)
        self.assertNotIn("deny network-outbound", serve)
        self.assertIn("chrome-headless-shell", egress.drive_profile_text("vg-egress-x", self.tmp.name))


class CanaryReading(unittest.TestCase):
    """What one run of the canary proves, read from what it wrote. Its exit status is the same for
    every failed connect, so only its words tell a refusal from any other failure."""

    def read(self, done):
        return egress.refuse_canary_reading(done.returncode, done.stdout, done.stderr)

    def test_every_connect_off_this_machine_refused_and_this_machine_reached_is_the_proof(self):
        got = self.read(canary(pid=4321))
        self.assertIsNone(got["why"], got)
        self.assertEqual(got["pid"], 4321)
        self.assertEqual([(c["to"], c["outcome"]) for c in got["connects"]],
                         [(t, "refused") for t in OUTSIDE] + [(HERE_TOO, "reached")])

    def test_it_tries_udp_and_tcp_over_ipv4_and_ipv6_at_reserved_addresses_and_this_machine(self):
        self.assertEqual(OUTSIDE, ["udp/192.0.2.1/9", "udp/2001:db8::1/9", "tcp/192.0.2.1/9", "tcp/2001:db8::1/9"])
        self.assertEqual(HERE_TOO, "udp/127.0.0.1/9")

    def test_a_connect_off_this_machine_that_was_let_through_is_no_proof(self):
        for i, target in enumerate(OUTSIDE):
            got = self.read(canary(**{"o%d" % i: "through"}))
            self.assertIn("let through", got["why"] or "", target)
            self.assertIn(target, got["why"])

    def test_a_connect_that_failed_for_another_reason_is_no_proof(self):
        # IPv6 with no route fails with exit status 1 too, and nothing was refused.
        got = self.read(canary(o1="no-route"))
        self.assertIn("another reason", got["why"] or "")
        self.assertIn("No route to host", got["why"])
        self.assertIn(OUTSIDE[1], got["why"])

    def test_a_failed_connect_that_said_nothing_is_no_proof(self):
        done = canary()
        done.stderr = done.stderr.replace("canary: connect: Operation not permitted\n", "", 1)
        got = self.read(done)
        self.assertIn("another reason", got["why"] or "")

    def test_a_refused_connect_to_this_machine_is_no_proof(self):
        got = self.read(canary(here="refused"))
        self.assertIn("this machine", got["why"] or "")
        self.assertIn(HERE_TOO, got["why"])

    def test_a_connect_the_canary_said_nothing_of_is_no_proof(self):
        done = canary()
        done.stderr = done.stderr.replace("== %s 1\n" % OUTSIDE[2], "")
        got = self.read(done)
        self.assertIn("said nothing", got["why"] or "")
        self.assertIn(OUTSIDE[2], got["why"])

    def test_a_canary_that_exited_badly_is_no_proof(self):
        done = canary()
        done.returncode = 71
        done.stderr = "sandbox-exec: execvp() of 'egress-beat' failed: Operation not permitted\n"
        got = self.read(done)
        self.assertIn("exit 71", got["why"] or "")
        self.assertIn("execvp", got["why"])

    def test_a_canary_that_did_not_say_which_process_it_was_is_no_proof(self):
        done = canary()
        done.stdout = ""
        got = self.read(done)
        self.assertIn("which process", got["why"] or "")


class Refusing(unittest.TestCase):
    """The method with a stand in for everything it runs."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        env = mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.tmp.name, "ledger"),
                              VERIFICATION_HOME=self.tmp.name)
        env.start()
        self.addCleanup(env.stop)
        killpg = mock.patch.object(egress.os, "killpg")  # the stream is a stand in with no process
        killpg.start()
        self.addCleanup(killpg.stop)
        # No thread looks at the process table here: a test moves the table and looks itself.
        looks = mock.patch.object(egress.Processes, "start")
        looks.start()
        self.addCleanup(looks.stop)
        self.table, self.now = FakeTable(TABLE), [1000.0]
        self.rdir = os.path.join(self.tmp.name, "receipts", RID)
        os.makedirs(self.rdir)
        self.m = self.monitor()
        self.ran = []

    def monitor(self, allow=None, setup_allow=None):
        m = egress.RefusingMonitor(self.rdir, RID, list(v.EGRESS_LOCAL_HOSTS) if allow is None else allow, 30,
                                   setup_allow=setup_allow)
        m.kernel = egress.Kernel(m, table=self.table, clock=lambda: self.now[0], me=ME)
        m.settle_s = 0.0
        self.addCleanup(m.stop_stream)
        return m

    def go(self, m=None, proofs=(), stream=None, made=None, popen=None):
        """Start the monitor. `proofs` is what each run of the canary comes to, in order: a finished
        process, an exception to raise, or a function to call. Returns what start() returned."""
        m = m or self.m
        answers = list(proofs) or [canary(pid=700), canary(pid=701)]
        self.stream = stream or Stream()

        def make():
            os.makedirs(m.run_dir, exist_ok=True)
            with open(m.beat_program, "w") as f:
                f.write("stand in\n")

        def run(cmd, **kw):
            self.ran.append((cmd, kw))
            answer = answers.pop(0)
            if isinstance(answer, BaseException):
                raise answer
            if callable(answer):
                return answer()
            return answer

        patches = [mock.patch.object(egress.sys, "platform", "darwin"),
                   mock.patch.object(egress.os, "access", return_value=True),
                   mock.patch.object(egress.subprocess, "Popen", **(popen or {"return_value": self.stream})),
                   mock.patch.object(m, "_make_beat_program", side_effect=made or make),
                   mock.patch.object(egress.subprocess, "run", side_effect=run)]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        return m.start()

    def events(self):
        with open(egress.shown(self.rdir, "egress.jsonl")) as f:
            return [json.loads(line) for line in f]

    # -- the verdict rests on the canary ------------------------------------------------------------

    def test_a_block_proved_at_both_ends_reads_clean(self):
        self.assertIsNone(self.go())
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["method"], "refuse")
        self.assertEqual([(p["when"], p["proved"], p["pid"]) for p in out["proof"]],
                         [("start", True, 700), ("end", True, 701)])
        self.assertIn("refused", out["why"])
        self.assertIsNotNone(out["measured_from"])
        self.assertIsNotNone(out["measured_to"])

    def test_the_canary_is_the_runs_ad_hoc_signed_program_under_the_runs_own_profile_file(self):
        self.go()
        cmd, kw = self.ran[0]
        self.assertEqual(cmd[:4], [self.m.sandbox, "-f", self.m.profile, self.m.beat_program])
        self.assertEqual(cmd[4:6], ["-c", egress.REFUSE_CANARY])
        self.assertEqual(cmd[7:], OUTSIDE + [HERE_TOO])
        self.assertEqual(kw["env"].get("LC_ALL"), "C", "the refusal is known by its words, so they must not be translated")
        self.assertLessEqual(kw["timeout"], egress.CANARY_RUN_MAX_S)
        with open(self.m.profile) as f:
            self.assertEqual(f.read(), egress.refuse_all_profile_text(self.m.tag, self.m.ledger_dir))

    def test_serve_setup_and_drive_calls_all_run_under_the_one_profile(self):
        self.go()
        self.assertEqual((self.m.drive_profile, self.m.setup_profile), (self.m.profile, self.m.profile))
        self.assertEqual(egress.drive_wrap(RID)["sandbox"], [self.m.sandbox, "-f", self.m.profile])

    def test_a_start_canary_that_was_let_through_keeps_the_monitor_from_starting(self):
        why = self.go(proofs=[canary(o0="through")])
        self.assertIn("let through", why or "")
        self.assertIsNone(egress.drive_wrap(RID), "a monitor that is not live said what a drive call runs under")
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("let through", out["why"])
        self.assertEqual([(p["when"], p["proved"]) for p in out["proof"]], [("start", False)])

    def test_an_end_canary_that_was_let_through_is_unmeasured(self):
        self.assertIsNone(self.go(proofs=[canary(), canary(o2="through")]))
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("at the end of the run", out["why"])
        self.assertIn("let through", out["why"])

    def test_an_end_canary_that_failed_for_another_reason_is_unmeasured(self):
        self.go(proofs=[canary(), canary(o3="no-route")])
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("another reason", out["why"])

    def test_an_end_canary_that_could_not_reach_this_machine_is_unmeasured(self):
        self.go(proofs=[canary(), canary(here="refused")])
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("this machine", out["why"])

    def test_a_canary_that_could_not_run_is_unmeasured(self):
        for fault in (OSError(13, "Permission denied"), subprocess.TimeoutExpired(["canary"], 30)):
            m = self.monitor()
            self.go(m, proofs=[canary(), fault])
            out = m.finish()
            self.assertEqual(out["verdict"], "unmeasured", out)
            self.assertIn("could not run", out["why"])

    def test_a_canary_program_that_could_not_be_made_keeps_the_monitor_from_starting(self):
        def made():
            raise egress.Unavailable("the copy of /bin/bash could not be signed ad hoc")
        why = self.go(made=made)
        self.assertIn("could not be signed ad hoc", why or "")
        self.assertEqual(self.ran, [], "a canary was run with no program to run it as")
        self.assertEqual(self.m.finish()["verdict"], "unmeasured")

    def test_a_profile_that_could_not_be_written_keeps_the_monitor_from_starting(self):
        real_open = os.open

        def no_profile(path, *a, **kw):
            if str(path).endswith("egress.sb"):
                raise OSError(28, "No space left on device")
            return real_open(path, *a, **kw)
        with mock.patch.object(egress.os, "open", side_effect=no_profile):
            why = self.go()
        self.assertIn("No space left on device", why or "")
        self.assertEqual(self.m.finish()["verdict"], "unmeasured")

    def test_a_run_that_ended_before_the_block_was_proved_is_unmeasured(self):
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("before", out["why"])

    def test_a_machine_with_no_sandbox_is_unmeasured(self):
        with mock.patch.object(egress.sys, "platform", "linux"):
            why = self.m.start()
        self.assertIn("linux", why or "")
        self.assertEqual(self.m.finish()["verdict"], "unmeasured")

    def test_a_listed_host_off_this_machine_keeps_the_monitor_from_starting(self):
        # The sandbox cannot let one listed host through, so the method cannot honor the list.
        for lists in ({"allow": list(v.EGRESS_LOCAL_HOSTS) + ["api.example.com"]},
                      {"setup_allow": ["192.0.2.7"]}):
            m = self.monitor(**lists)
            why = self.go(m)
            self.assertIn("api.example.com" if "allow" in lists else "192.0.2.7", why or "", lists)
            self.assertIn("lets no listed host through", why)
            self.assertEqual(m.finish()["verdict"], "unmeasured")
        self.assertEqual(self.ran, [])

    def test_hosts_that_are_this_machine_may_be_listed(self):
        m = self.monitor(allow=["127.0.0.1", "localhost", "::1", "127.0.0.2"], setup_allow=["localhost"])
        self.assertIsNone(self.go(m))

    # -- what it does not start ---------------------------------------------------------------------

    def test_it_makes_no_test_connection_and_fires_no_measuring_canary(self):
        self.go()
        self.m.beat_now()
        self.m.serve_started(4000)
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual((self.m.beats, self.m.attach_fired, self.m.canaries_fired), ([], 0, 0))
        self.assertIsNone(self.m.beat_proc)
        self.assertIsNone(self.m.beat_thread)
        self.assertFalse(self.m.kernel.began)
        self.assertEqual(len(self.ran), 2, "only the two canaries of the block are run")

    # -- what a stop asks of it (claude-config#5444) -------------------------------------------------

    def spawn(self, pid, parent, group=None, name="node", free=False):
        """A process starts, and the monitor's next look at the process table sees it."""
        self.table.procs[pid] = (parent, group or self.table.procs.get(parent, (0, parent))[1], name)
        self.table.starts[pid] = self.now[0]
        if free:
            self.table.free.add(pid)
        self.now[0] += 0.02
        self.m.look()

    def exits(self, *pids):
        for pid in pids:
            del self.table.procs[pid]
        self.now[0] += 0.02
        self.m.look()

    def running(self):
        return sorted((rec["pid"], whose) for rec, whose in self.m.still_running())

    def serving(self):
        self.go()
        self.spawn(SERVE, ME, group=SERVE, name="sh")
        self.m.serve_started(SERVE)

    def test_the_stop_is_given_serve_and_what_it_left_in_a_session_of_its_own(self):
        self.serving()
        self.spawn(210, SERVE)
        self.spawn(211, 210, group=211, name="daemon")
        self.assertEqual(self.running(), [(SERVE, "run"), (210, "run"), (211, "run")])
        self.exits(210, SERVE)
        self.assertEqual(self.running(), [(211, "run")])

    def test_the_stop_is_given_what_setup_left_as_setups(self):
        self.go()
        self.spawn(250, ME, group=250, name="sh")
        self.m.setup_started(250)
        self.spawn(251, 250, group=251, name="daemon")
        self.exits(250)
        self.m.setup_ended()
        self.assertEqual(self.running(), [(251, "setup")])

    def test_a_later_process_with_setups_number_is_not_given_to_the_stop(self):
        # Setup's command is collected when setup is over, and its number comes round again.
        self.go()
        self.spawn(250, ME, group=250, name="sh")
        self.m.setup_started(250)
        self.exits(250)
        self.m.setup_ended()
        self.now[0] += 600.0
        self.spawn(250, SHELL, group=250, name="zsh")
        self.spawn(255, 250, name="vim")
        self.assertEqual(self.running(), [])

    def test_the_stop_is_given_what_a_drive_call_left_though_the_call_made_no_test_connection(self):
        self.serving()
        self.spawn(700, SHELL, group=700, name="Python", free=True)  # the drive harness
        self.assertIsNone(egress.drive_harness(self.m.ledger, "700-1", now=lambda: self.now[0]))
        self.spawn(702, 700, name="sh")  # the helper
        self.spawn(703, 702, group=703, name="chrome-headless-")
        self.exits(702, 700, SERVE)
        self.assertEqual(self.running(), [(703, "run")])
        self.assertEqual(egress.ledger_read(self.m.ledger), {}, "the line of a harness was read as a test connection")

    def test_a_process_nothing_of_the_run_started_is_not_given_to_the_stop(self):
        self.serving()
        self.spawn(800, SHELL, group=800, name="vim", free=True)
        self.spawn(801, 800, name="node")
        self.assertEqual(self.running(), [(SERVE, "run")])

    def test_the_process_table_is_first_read_before_anything_runs_under_the_block(self):
        read = []

        def first():
            read.append(self.m.kernel.procs is not None)
            return canary(pid=700)

        self.go(proofs=[first, canary(pid=701)])
        self.assertEqual(read, [True])

    def test_a_process_table_that_cannot_be_read_leaves_the_monitor_live_and_gives_the_stop_no_list(self):
        self.m.kernel = egress.Kernel(self.m, me=ME)
        with mock.patch.object(egress, "ProcessTable", side_effect=OSError("no libproc here")):
            self.assertIsNone(self.go())
        with self.assertRaises(egress.Unavailable) as caught:
            self.m.still_running()
        self.assertIn("no libproc here", str(caught.exception))
        self.assertEqual(self.m.finish()["verdict"], "clean", "the block's own verdict rests on the canary alone")

    def test_a_look_that_failed_mid_run_gives_the_stop_no_list(self):
        self.serving()
        with mock.patch.object(self.table, "pids", side_effect=OSError("libproc listed 0 processes")):
            self.m.look()
        with self.assertRaises(egress.Unavailable) as caught:
            self.m.still_running()
        self.assertIn("libproc listed 0 processes", str(caught.exception))

    def test_the_process_table_is_read_no_longer_once_the_run_is_over(self):
        self.go()
        self.m.finish()
        self.assertTrue(self.m.kernel.closed)
        self.assertTrue(self.m.kernel.procs.stop.is_set())

    def test_a_monitor_that_did_not_start_reads_the_process_table_no_longer(self):
        self.go(proofs=[canary(o0="through")])
        self.assertTrue(self.m.kernel.closed)
        self.assertTrue(self.m.kernel.procs.stop.is_set())

    # -- what a drive call is told -------------------------------------------------------------------

    def test_the_monitors_word_says_a_drive_call_makes_no_test_connection(self):
        self.go()
        self.assertIs(egress.drive_wrap(RID)["beats"], False)

    def test_the_measuring_monitors_word_is_as_it_was_and_its_drive_calls_make_them(self):
        m = egress.Monitor(self.rdir, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
        os.makedirs(m.run_dir)
        m._say_drive_wrap()
        with open(m.drive_wrap_path) as f:
            self.assertEqual(sorted(json.load(f)), ["ledger", "sandbox"])
        self.assertIs(egress.drive_wrap(RID)["beats"], True)

    def said_of_beats(self, **more):
        egress.write_kept(self.m.drive_wrap_path, json.dumps(
            dict({"sandbox": [self.m.sandbox, "-f", self.m.profile], "ledger": self.m.ledger}, **more)))
        return egress.drive_wrap(RID)

    def test_a_word_that_says_nothing_of_test_connections_is_one_whose_drive_calls_make_them(self):
        # The word of a run that started before a monitor said either way.
        self.go()
        self.assertIs(self.said_of_beats()["beats"], True)

    def test_a_word_that_does_not_say_yes_or_no_to_test_connections_is_refused(self):
        self.go()
        for odd in (None, 0, "no", []):
            with self.subTest(beats=odd), self.assertRaises(ValueError):
                self.said_of_beats(beats=odd)

    def test_the_line_of_a_drive_calls_harness_is_no_test_connection_to_any_reader(self):
        self.go()
        self.assertIsNone(egress.drive_harness(self.m.ledger, "700-1"))
        with open(self.m.ledger) as f:
            (line,) = [json.loads(line) for line in f]
        self.assertEqual((line["k"], line["e"]), ("drive-700-1-before", "harness"))
        self.assertEqual(egress.DRIVE_KEY.match(line["k"]).group(2), "700")
        self.assertEqual(egress.ledger_read(self.m.ledger), {})

    def test_a_harness_line_that_could_not_be_written_is_said(self):
        self.go()
        with mock.patch.object(egress, "ledger_write", side_effect=OSError(28, "No space left on device")):
            why = egress.drive_harness(self.m.ledger, "700-1")
        self.assertIn("No space left on device", why)

    def test_the_stream_asks_for_this_runs_sandbox_lines_and_no_line_of_the_kernels_connection_log(self):
        started = []

        def popen(argv, **kw):
            started.append(argv)
            return Stream()
        self.go(popen={"side_effect": popen})
        self.assertEqual(started[0][-2:], ["--predicate", 'sender == "Sandbox" AND eventMessage CONTAINS "%s"' % self.m.tag])
        self.assertNotIn("connect", started[0][-1])

    def test_the_record_is_made_before_the_reader_that_also_writes_it_is_started(self):
        # Two opens that each make the record at the same moment: macOS fails one of them
        # (2,238 of 3,000 pairs on macOS 27.2), and the reader writes a line for each refusal.
        there = []

        def popen(argv, **kw):
            there.append(os.path.exists(egress.shown(self.rdir, "egress.jsonl")))
            return Stream()
        self.go(popen={"side_effect": popen})
        self.assertEqual(there, [True])

    def test_a_stream_that_cannot_start_keeps_the_monitor_from_starting(self):
        why = self.go(popen={"side_effect": OSError("no such program")})
        self.assertIn("could not start", why or "")
        self.assertEqual(self.ran, [])

    def test_the_canary_program_is_removed_when_the_run_is_over(self):
        self.go()
        self.assertTrue(os.path.exists(self.m.beat_program))
        self.m.finish()
        self.assertFalse(os.path.exists(self.m.beat_program))

    # -- refusals are listed and decide nothing -------------------------------------------------------

    def canary_lines(self, pids=(700, 701), each=4):
        return [refusal(pid, self.m.refused_tag, process=BEAT, port=9, dupes=each if each > 1 else None)
                for pid in pids] if each else []

    def test_what_the_app_was_refused_is_listed_and_the_run_is_still_clean(self):
        lines = self.canary_lines() + [refusal(900, self.m.refused_tag), refusal(900, self.m.refused_tag, dupes=3),
                                       refusal(901, self.m.refused_tag, process="psql", port=5432)]
        self.go(stream=Stream(lines))
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["refused"], [
            {"process": "node", "port": 443, "reports": 4, "pids": [900], "by_the_rule": True, "mismatch": False},
            {"process": "psql", "port": 5432, "reports": 1, "pids": [901], "by_the_rule": True, "mismatch": False}])
        self.assertIn("node port 443 (4 reports)", out["why"])
        self.assertIn("psql port 5432 (1 report)", out["why"])
        self.assertEqual([e["event"] for e in self.events() if e["event"] == "refused"], ["refused"] * 5)

    def test_no_refusal_however_many_ever_reads_not_clean(self):
        lines = [refusal(900 + i, self.m.refused_tag, process="p%d" % i, port=1000 + i, dupes=50) for i in range(40)]
        self.go(stream=Stream(lines))
        self.assertEqual(self.m.finish()["verdict"], "clean")

    def test_the_canarys_own_refusal_lines_are_counted_apart_from_the_apps(self):
        self.go(stream=Stream(self.canary_lines()))
        out = self.m.finish()
        self.assertEqual(out["refused"], [])
        self.assertEqual(out["refusals"]["canary_lines"], {"fired": 8, "seen": 8})

    def test_a_missing_refusal_line_makes_the_list_unmeasured_and_never_says_nothing_was_refused(self):
        # The log withheld every line: the canary's own eight never arrived, and neither did serve's.
        self.go(stream=Stream([]))
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["refused"], [])
        self.assertEqual(out["refusals"]["state"], "unmeasured")
        self.assertEqual(out["refusals"]["canary_lines"], {"fired": 8, "seen": 0})
        self.assertIn("8 of the 8", out["refusals"]["why"])
        self.assertIn("is not measured", out["why"])
        for wrong in ("nothing was refused", "no connection was refused", "refused nothing", "no attempt"):
            self.assertNotIn(wrong, out["why"])

    def test_some_of_the_canarys_lines_missing_is_unmeasured_too(self):
        self.go(stream=Stream(self.canary_lines(pids=(700,), each=3) + [refusal(900, self.m.refused_tag)]))
        out = self.m.finish()
        self.assertEqual(out["refusals"]["state"], "unmeasured")
        self.assertEqual(out["refusals"]["canary_lines"], {"fired": 8, "seen": 3})
        self.assertEqual([(e["process"], e["reports"]) for e in out["refused"]], [("node", 1)])
        self.assertEqual(out["verdict"], "clean")

    def test_with_every_canary_line_read_the_list_is_what_the_log_carried_and_no_more(self):
        self.go(stream=Stream(self.canary_lines()))
        out = self.m.finish()
        self.assertEqual(out["refusals"]["state"], "as-logged")
        self.assertIn("is not a measurement that nothing was tried", out["why"])

    def test_a_line_from_a_reused_canary_pid_is_not_taken_for_the_canarys(self):
        # More lines than the canary's four connects, a port it never tries, and another program
        # under its pid: each is something else's attempt and stays in the list.
        lines = [refusal(700, self.m.refused_tag, process=BEAT, port=9, dupes=6),
                 refusal(700, self.m.refused_tag, process=BEAT, port=443),
                 refusal(701, self.m.refused_tag, process="node", port=9)]
        self.go(stream=Stream(lines))
        out = self.m.finish()
        self.assertEqual(out["refusals"]["canary_lines"], {"fired": 8, "seen": 4})
        self.assertEqual([(e["process"], e["port"], e["reports"]) for e in out["refused"]],
                         [(BEAT, 9, 2), (BEAT, 443, 1), ("node", 9, 1)])

    def test_a_line_on_its_way_at_the_end_is_waited_for_on_the_condition(self):
        stream = Stream([], late=self.canary_lines())

        def end():
            stream.release.set()
            return canary(pid=701)
        self.m.settle_s = 30.0
        self.go(proofs=[canary(pid=700), end], stream=stream)
        began = time.monotonic()
        out = self.m.finish()
        self.assertEqual(out["refusals"]["canary_lines"], {"fired": 8, "seen": 8})
        self.assertLess(time.monotonic() - began, 20, "the wait ran to its limit with every line read")

    def test_a_stream_that_ended_before_the_run_did_makes_the_list_unmeasured_and_the_run_still_clean(self):
        stream = Stream(self.canary_lines(pids=(700,)))
        stream.stopped.set()
        stream.release.set()
        stream.returncode = 1
        self.go(stream=stream)
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["refusals"]["state"], "unmeasured")
        self.assertIn("ended", out["refusals"]["why"])

    def test_a_reader_that_stopped_on_an_error_makes_the_list_unmeasured_and_the_run_still_clean(self):
        self.go(stream=Stream(self.canary_lines() + [refusal(900, self.m.refused_tag)]))
        with self.m.cond:
            self.m.cond.wait_for(lambda: len(self.m.refusals) == 3, timeout=10)
        self.m.reader_error = "OSError: [Errno 28] No space left on device"
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["refusals"]["state"], "unmeasured")
        self.assertIn("No space left on device", out["refusals"]["why"])

    def test_a_connection_the_log_says_was_let_through_is_unmeasured_and_never_clean(self):
        # No rule of this profile lets a connection off this machine through, so a line saying one
        # was is the block seen not to hold.
        lines = self.canary_lines() + [refusal(900, self.m.refused_tag, word="allow")]
        with mock.patch.object(self.m, "_name", return_value=(["203.0.113.7"], None, [])):
            self.go(stream=Stream(lines))
            with self.m.cond:
                self.m.cond.wait_for(lambda: self.m.reports, timeout=10)
            out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("let through", out["why"])
        self.assertIn("node port 443", out["why"])
        self.assertEqual([(e["process"], e["port"], e["addresses"]) for e in out["let_through"]],
                         [("node", 443, ["203.0.113.7"])])

    # -- setup ------------------------------------------------------------------------------------

    def test_a_setup_that_ran_to_its_end_under_the_block_reads_clean(self):
        m = self.monitor(setup_allow=[])
        self.go(m)
        m.setup_started(3000)
        m.setup_ended()
        out = m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual((out["setup"]["state"], out["setup"]["pid"]), ("ended", 3000))
        self.assertIn("setup", out["why"])

    def test_a_setup_that_failed_or_never_ran_is_unmeasured(self):
        for told, want in ((("started", "ended-badly"), "did not run to its end"), ((), "was never run"),
                           (("started",), "never told")):
            m = self.monitor(setup_allow=[])
            self.go(m)
            if "started" in told:
                m.setup_started(3000)
            if "ended-badly" in told:
                m.setup_ended("commands.setup exited 3")
            out = m.finish()
            self.assertEqual(out["verdict"], "unmeasured", out)
            self.assertIn(want, out["why"])

    def test_a_setup_that_exited_0_whose_end_could_not_be_written_never_reads_clean(self):
        m = self.monitor(setup_allow=[])
        self.go(m)
        written = m._event

        def event(obj):
            if obj["event"] == "setup-ended":
                raise OSError("disk full")
            return written(obj)
        m._event = event
        m.setup_started(3000)
        m.setup_ended()
        out = m.finish()
        self.assertEqual((out["verdict"], out["setup"]["state"]), ("unmeasured", "failed"), out)
        self.assertIn("its end could not be written to egress.jsonl: OSError: disk full", out["why"])

    def test_a_project_with_no_setup_has_no_setup_in_its_field(self):
        self.go()
        self.assertNotIn("setup", self.m.finish())

    # -- the record -------------------------------------------------------------------------------

    def test_each_canary_is_written_into_the_record_with_what_every_connect_came_to(self):
        self.go()
        self.m.finish()
        proofs = [e for e in self.events() if e["event"] == "refuse-canary"]
        self.assertEqual([(e["when"], e["proved"], e["pid"]) for e in proofs], [("start", True, 700), ("end", True, 701)])
        self.assertEqual([c["outcome"] for c in proofs[0]["connects"]], ["refused"] * 4 + ["reached"])

    def test_a_proof_that_could_not_be_written_into_the_record_is_unmeasured(self):
        self.go()
        with mock.patch.object(self.m, "_event", side_effect=OSError(28, "No space left on device")):
            out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("No space left on device", out["why"])

    def test_the_field_is_never_not_clean(self):
        seen = set()
        for proofs in ([canary(), canary()], [canary(o0="through")], [canary(), canary(o1="no-route")],
                       [canary(), OSError("gone")]):
            m = self.monitor()
            self.go(m, proofs=proofs, stream=Stream([refusal(900, m.refused_tag, dupes=9)]))
            seen.add(m.finish()["verdict"])
        self.assertEqual(seen, {"clean", "unmeasured"})


class EachMethodSaysItsName(unittest.TestCase):
    """Every egress field names the method it was written under (claude-config#5393), by the names
    a project gives in areas.json, and the measuring monitor is otherwise made and judged as it was
    before the second method could be chosen."""

    def test_the_two_names_are_the_ones_a_project_may_give(self):
        self.assertEqual((egress.MEASURE, egress.REFUSE), ("measure", "refuse"))
        self.assertEqual(v.EGRESS_METHODS, (egress.MEASURE, egress.REFUSE))

    def test_the_measuring_monitor_says_measure_and_is_made_and_judged_as_before(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
            out = m.field("unmeasured", "said")
        self.assertEqual(out["method"], "measure")
        self.assertNotIn("proof", out)
        self.assertEqual(out["monitor"], "sandbox-exec reports read with log stream, named with lsof")
        self.assertNotEqual(m.profile, m.drive_profile)

    def test_the_refusing_monitor_says_refuse_before_it_has_started(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = egress.RefusingMonitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 30).field("unmeasured", "said")
        self.assertEqual((out["method"], out["monitor"]), ("refuse", egress.REFUSING_MONITOR))

    def test_a_field_no_monitor_wrote_names_the_method_and_the_monitor_of_that_method(self):
        self.assertEqual(egress.unmeasured("said"),
                         {"verdict": "unmeasured", "why": "said", "method": "measure", "monitor": egress.MONITOR})
        self.assertEqual(egress.unmeasured("said", "measure"), egress.unmeasured("said"))
        self.assertEqual(egress.unmeasured("said", "refuse"),
                         {"verdict": "unmeasured", "why": "said", "method": "refuse",
                          "monitor": egress.REFUSING_MONITOR})

    def test_a_field_written_for_a_method_that_is_no_method_keeps_the_name_and_claims_no_monitor(self):
        for unknown in ("block", None, ["refuse"]):
            self.assertEqual(egress.unmeasured("said", unknown),
                             {"verdict": "unmeasured", "why": "said", "method": unknown, "monitor": None})


@MEASURED
class RealSandbox(unittest.TestCase):
    """The real profile, the real canary (the ad hoc signed copy of bash) and the fixture serve,
    under macOS's sandbox. No verdict here waits on a line of the log, which this Mac may withhold."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        home = os.path.realpath(self.tmp.name)
        env = mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(home, "ledger"),
                              VERIFICATION_HOME=home)
        env.start()
        self.addCleanup(env.stop)
        self.rid = "20261219T230000Z-%07d-abcdef" % (os.getpid() % 10000000)
        self.rdir = os.path.join(home, "receipts", self.rid)
        os.makedirs(self.rdir)
        self.fake = os.path.join(home, "fake")
        os.makedirs(self.fake)
        self.m = egress.RefusingMonitor(self.rdir, self.rid, list(v.EGRESS_LOCAL_HOSTS), 60)
        self.addCleanup(self.m._end_beat_program)
        self.addCleanup(self.stream_closed)

    def stream_closed(self):
        self.m.stop_stream()
        if self.m.proc is not None:
            self.m.proc.stdout.close()

    def start_serve(self, connect, refused_ok=True):
        env = dict(os.environ, FAKE_DIR=self.fake, FAKE_CONNECT=connect)
        env.pop("FAKE_REFUSED_OK", None)
        if refused_ok:
            env["FAKE_REFUSED_OK"] = "1"
        return subprocess.Popen([self.m.sandbox, "-f", self.m.profile, sys.executable, "-c", FAKE_SERVE],
                                env=env, start_new_session=True, stdin=subprocess.DEVNULL, stderr=subprocess.PIPE)

    def serve(self, connect):
        """Run the fixture serve under the monitor's profile and wait until it says it is ready."""
        fifo = os.path.join(self.fake, "ready.fifo")
        os.mkfifo(fifo)
        ready = os.open(fifo, os.O_RDONLY | os.O_NONBLOCK)
        self.addCleanup(os.close, ready)
        proc = self.start_serve(connect)
        self.addCleanup(self.stop, proc)
        deadline = time.monotonic() + SERVE_LIMIT_S
        said_ready = b""
        while not said_ready and proc.poll() is None and time.monotonic() < deadline:
            if select.select([ready], [], [], 0.05)[0]:
                said_ready = os.read(ready, 16)
        if said_ready != b"ready":
            proc.kill()
            self.fail("the fixture serve never said it was ready (exit %s): %s"
                      % (proc.poll(), proc.communicate()[1].decode(errors="replace")[-600:]))
        return proc

    def stop(self, proc):
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGTERM)
            if wait_group_empty(proc.pid):
                os.killpg(proc.pid, signal.SIGKILL)
        proc.wait()
        proc.stderr.close()

    def test_a_served_app_is_refused_what_leaves_this_mac_survives_it_and_the_run_reads_clean(self):
        self.assertIsNone(self.m.start())
        proc = self.serve("outside")
        with open(os.path.join(self.fake, "outside-refused")) as f:
            self.assertIn("Operation not permitted", f.read())
        self.assertIsNone(proc.poll(), "the fixture serve did not survive the refused connect")
        self.stop(proc)
        out = self.m.finish()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual([(p["when"], p["proved"]) for p in out["proof"]], [("start", True), ("end", True)])
        self.assertEqual([c["outcome"] for c in out["proof"][0]["connects"]], ["refused"] * 4 + ["reached"])
        lines = out["refusals"]["canary_lines"]
        self.assertEqual(lines["fired"], 8)
        self.assertEqual(out["refusals"]["state"], "as-logged" if lines["seen"] == 8 else "unmeasured")
        self.assertFalse(os.path.exists(self.m.beat_program))

    def test_the_fixture_serve_dies_on_a_refused_connect_unless_a_test_asks_it_to_survive(self):
        # The measuring tests run the same serve and rely on a wrongly refused connect failing them.
        self.assertIsNone(self.m.start())
        proc = self.start_serve("outside", refused_ok=False)
        self.addCleanup(self.stop, proc)
        try:
            proc.wait(timeout=SERVE_LIMIT_S)
        except subprocess.TimeoutExpired:
            self.fail("the fixture serve survived a refused connect it was not asked to survive")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn(b"PermissionError", proc.stderr.read())
        self.assertFalse(os.path.exists(os.path.join(self.fake, "outside-refused")))

    def test_a_served_app_still_reaches_this_machine_and_a_local_socket(self):
        self.assertIsNone(self.m.start())
        proc = self.serve("local")  # TCP over 127.0.0.1 and UDP over ::1, or it is never ready
        self.assertFalse(os.path.exists(os.path.join(self.fake, "outside-refused")))
        path = os.path.join(self.fake, "s")
        listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(listener.close)
        listener.bind(path)
        listener.listen(1)
        r = subprocess.run([self.m.sandbox, "-f", self.m.profile, sys.executable, "-c",
                            "import socket, sys\ns = socket.socket(socket.AF_UNIX)\ns.connect(sys.argv[1])\nprint('reached')",
                            path], capture_output=True, text=True, timeout=SERVE_LIMIT_S)
        self.assertEqual((r.returncode, r.stdout.strip()), (0, "reached"), r.stderr)
        self.stop(proc)
        self.assertEqual(self.m.finish()["verdict"], "clean")

    def test_a_profile_that_refuses_nothing_is_never_proved(self):
        with mock.patch.object(egress, "refuse_all_profile_text",
                               side_effect=lambda tag, ledger=None: egress.command_profile_text(ledger)):
            why = self.m.start()
        self.assertIn("let through", why or "")
        self.assertIn("udp/192.0.2.1/9", why)
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertFalse(os.path.exists(self.m.beat_program))


if __name__ == "__main__":
    unittest.main()
