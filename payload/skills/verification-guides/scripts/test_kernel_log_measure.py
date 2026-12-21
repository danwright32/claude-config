"""Unit tests for kernel_log_measure.py (claude-config#5274), on any platform.

Nothing here makes a connection, starts `log stream` or loads the Mac. The stream is text written
here in the shape `log stream --style ndjson` wrote on macOS 27.2 on 2026-12-16: one JSON object a
line, the kernel's message under eventMessage and the kind of event under eventType, after a first
line that is no JSON at all. The messages are the kernel's own, copied from that Mac's log with the
pids and ports changed. No loss event could be read there (none in three days of its log), so the
one here carries only what the reader relies on, its eventType.
"""

import collections
import functools
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import unittest
import urllib.parse
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import kernel_log_measure as klm  # noqa: E402
import kernel_readings as kr  # noqa: E402
import children  # noqa: E402

tearDownModule = children.end_of_suite

ME = 2853  # the measuring process in these streams
HEADER = (b'Filtering the log data using "process == "kernel" AND (composedMessage BEGINSWITH "udp connect:" OR'
          b' composedMessage BEGINSWITH "tcp connect outgoing:")"\n')


def event(message, kind="logEvent", stamp="2026-12-16 23:12:20.199589-0500"):
    """One line of the stream, with the fields a kernel line carried."""
    return json.dumps({"timezoneName": "", "messageType": "Default", "eventType": kind, "source": None,
                       "subsystem": "com.apple.xnu.net.udp", "category": "", "processImagePath": "/kernel",
                       "senderImagePath": "/kernel", "processID": 0, "timestamp": stamp,
                       "eventMessage": message}).encode() + b"\n"


def udp(port, pid=ME, process="Python", local=52901, skipped=1468):
    return event("udp connect: [<IPv4-redacted>:%d<-><IPv4-redacted>:%d] interface:  (skipped: %d)\n"
                 "so_gencnt: 608428060 so_state: 0x0002 process: %s:%d bytes in/out: 0/0 pkts in/out: 0/0 error: 0"
                 " so_error: 0 svc/tc: 0 flow: 0xbbe3054f" % (local, port, skipped, process, pid))


def udp_closed(port, pid=ME, process="Python", local=52901, skipped=1468):
    return event("udp_connection_summary [<IPv4-redacted>:%d<-><IPv4-redacted>:%d] interface:  (skipped: %d)\n"
                 "so_gencnt: 608428060 so_state: 0x0002 process: %s:%d Duration: 0.000 sec Conn_Time: 0.000 sec"
                 " bytes in/out: 0/0 pkts in/out: 0/0 rxnospace pkts/bytes: 0/0 so_error: 0 svc/tc: 0 flow: 0xbbe3054f"
                 " flowctl: 0us (0x)" % (local, port, skipped, process, pid))


def tcp(port, pid=ME, process="Python", local=60861, interface="en0", skipped=23594):
    return event("tcp connect outgoing: [<IPv4-redacted>:%d<-><IPv4-redacted>:%d] interface: %s (skipped: %d)\n"
                 "so_gencnt: 608428061 t_state: SYN_SENT process: %s:%d SYN in/out: 0/1 bytes in/out: 0/0 pkts in/out:"
                 " 0/0 rtt: 0.0 ms rttvar: 250.0 ms base_rtt: 0 ms error: 0 so_error: 0 svc/tc: 0 flow: 0x9b3a2359"
                 % (local, port, interface, skipped, process, pid))


class Clock:
    def __init__(self):
        self.now, self.naps = 100.0, []

    def __call__(self):
        return self.now

    def sleep(self, s):
        self.naps.append(s)
        self.now += s


def lines(*raw, clock=None):
    got = klm.Lines(ME, clock=clock or Clock())
    for line in raw:
        got.feed(line)
    return got


class ReadingTheStream(unittest.TestCase):
    def test_a_connect_of_the_measuring_process_is_known_by_its_port(self):
        got = lines(HEADER, udp(17001), udp_closed(17001), udp(17002))
        self.assertEqual(sorted(got.mine), [17001, 17002])

    def test_another_process_on_the_same_port_is_not_the_measuring_process(self):
        got = lines(udp(17001, pid=999, process="otherbash"))
        self.assertEqual(got.mine, {})
        self.assertEqual([c["pid"] for c in got.to("udp", 17001)], [999])

    def test_a_line_is_timed_when_it_is_read_and_only_the_first_time(self):
        clock = Clock()
        got = klm.Lines(ME, clock=clock)
        got.feed(udp(17001))
        clock.now += 7
        got.feed(udp(17001))
        self.assertEqual(got.mine, {17001: 100.0})

    def test_the_highest_count_of_skipped_lines_is_kept_for_each_protocol(self):
        got = lines(udp(17001, skipped=1468), udp(17002, skipped=1471), tcp(80, skipped=23594))
        self.assertEqual(got.high, {"udp": 1471, "tcp": 23594})

    def test_a_loss_event_of_the_stream_is_counted_and_is_no_connection(self):
        got = lines(udp(17001), event("lost 12 unreliable messages", kind="lossEvent"))
        self.assertEqual((got.losses, sorted(got.mine)), (1, [17001]))

    def test_a_connection_line_in_a_shape_never_measured_is_counted_and_not_passed_over(self):
        got = lines(event("udp connect: something else entirely"))
        self.assertEqual((got.unparsed, got.mine), (1, {}))

    def test_what_is_no_json_and_what_is_no_connection_line_are_passed_over(self):
        got = lines(HEADER, b"\n", b"{not json\n", event("necp_process_defunct_list: abort nexus error (2) for pid 41887"),
                    json.dumps(["a", "list"]).encode() + b"\n")
        self.assertEqual((got.mine, got.unparsed, got.losses), ({}, 0, 0))

    def test_the_stream_is_asked_for_the_readers_own_lines_and_for_loss_events(self):
        said = klm.predicate()
        for prefix in egress.KERNEL_SAYS:
            self.assertIn('eventMessage BEGINSWITH "%s"' % prefix, said)
        self.assertIn('process == "kernel"', said)
        self.assertIn("eventType == lossEvent", said)


class FiringBursts(unittest.TestCase):
    def test_every_connection_goes_to_a_port_of_its_own_and_a_burst_does_not_wait_between_them(self):
        clock, made = Clock(), []
        fired = klm.fire_bursts(made.append, clock.sleep, clock, bursts=3, per_burst=4, gap_s=2.0)
        self.assertEqual(made, [klm.BURST_PORT + n for n in range(1, 13)])
        self.assertEqual(sorted(fired), made)
        self.assertEqual(clock.naps, [2.0, 2.0], "the wait is between bursts, never inside one or after the last")

    def test_a_connect_that_fails_is_not_counted_as_fired(self):
        def connect(port):
            if port == klm.BURST_PORT + 2:
                raise OSError("no route to host")

        clock = Clock()
        fired = klm.fire_bursts(connect, clock.sleep, clock, bursts=1, per_burst=3, gap_s=0)
        self.assertEqual(sorted(fired), [klm.BURST_PORT + 1, klm.BURST_PORT + 3])


class Attaching(unittest.TestCase):
    """Before anything is counted the stream must have shown one connection, on a clock set here."""

    def ticking(self):
        clock = Clock()

        def tick():
            clock.now += 1.0
            return clock.now
        return tick

    def test_connections_are_made_until_the_stream_shows_one(self):
        got, made = klm.Lines(ME, clock=Clock()), []

        def connect(port):
            made.append(port)
            if len(made) == 3:
                got.feed(udp(port))

        self.assertEqual(klm.attach(got, connect, clock=self.ticking(), timeout=60, retry=0), 3)
        self.assertEqual(made, [klm.ATTACH_PORT + 1, klm.ATTACH_PORT + 2, klm.ATTACH_PORT + 3])

    def test_a_stream_that_never_shows_one_is_refused_and_nothing_is_counted(self):
        got, made = klm.Lines(ME, clock=Clock()), []
        with self.assertRaises(egress.Unavailable) as refused:
            klm.attach(got, made.append, clock=self.ticking(), timeout=5, retry=0)
        self.assertIn("never shown to carry", str(refused.exception))
        self.assertTrue(made)

    def test_another_processes_connection_to_the_same_port_does_not_attach(self):
        got = klm.Lines(ME, clock=Clock())
        with self.assertRaises(egress.Unavailable):
            klm.attach(got, lambda port: got.feed(udp(port, pid=999)), clock=self.ticking(), timeout=3, retry=0)

    def test_a_stream_that_ended_is_not_waited_for(self):
        got, made = klm.Lines(ME, clock=Clock()), []
        got.end()
        with self.assertRaises(egress.Unavailable) as refused:
            klm.attach(got, made.append, clock=self.ticking(), timeout=600, retry=0)
        self.assertIn("ended", str(refused.exception))
        self.assertEqual(made, [])


LOADED = {"why": None, "workers": 18, "spawners": 9, "running": {"workers": [18, 18], "spawners": [9, 9]},
          "average_1m": [21.5, 30.25]}
QUIET = {"udp": 0, "tcp": 0}


def fired(n):
    return {klm.BURST_PORT + i: 100.0 for i in range(1, n + 1)}


def arrived(n, at=100.5, skip=()):
    return {klm.BURST_PORT + i: at for i in range(1, n + 1) if i not in skip}


class TheDropVerdict(unittest.TestCase):
    def judge(self, fired_, arrived_, skipped=QUIET, losses=0, load=LOADED, unparsed=0, planned=250):
        return klm.judge_drop(fired_, arrived_, skipped, losses, load, unparsed, planned=planned)

    def test_every_line_there_under_load_with_nothing_skipped_is_no_drop(self):
        out = self.judge(fired(250), arrived(250))
        self.assertEqual((out["drop"], out["fired"], out["logged"], out["late"], out["missing"]),
                         (kr.DROP_NONE, 250, 250, 0, 0))
        self.assertEqual(out["slowest_s"], 0.5)

    # What is never "none", each with a verdict of its own.

    def test_fewer_connections_fired_than_planned_is_partial_however_many_were_logged(self):
        for n in (1, 249):
            out = self.judge(fired(n), arrived(n))
            self.assertEqual(out["drop"], kr.DROP_PARTIAL, n)
            self.assertIn("%d of the 250" % n, out["why"])

    def test_udp_lines_the_kernel_skipped_meanwhile_are_skipped_though_none_of_ours_is_missing(self):
        out = self.judge(fired(250), arrived(250), skipped={"udp": 3, "tcp": 0})
        self.assertEqual(out["drop"], kr.DROP_SKIPPED)
        self.assertIn("3 UDP", out["why"])
        self.assertNotIn("skipped no", out["why"])

    def test_tcp_lines_the_kernel_skipped_meanwhile_are_skipped_too(self):
        self.assertEqual(self.judge(fired(250), arrived(250), skipped={"udp": 0, "tcp": 1})["drop"], kr.DROP_SKIPPED)

    def test_a_stream_that_said_it_lost_messages_is_a_stream_loss_though_none_of_ours_is_missing(self):
        out = self.judge(fired(250), arrived(250), losses=2)
        self.assertEqual(out["drop"], kr.DROP_STREAM_LOSS)
        self.assertIn("2 times", out["why"])

    def test_a_line_that_came_later_than_the_monitors_end_of_run_wait_is_late(self):
        there = arrived(250)
        there[klm.BURST_PORT + 3] = 100.0 + egress.SETTLE_S + 0.5
        out = self.judge(fired(250), there)
        self.assertEqual((out["drop"], out["late"], out["missing"]), (kr.DROP_LATE, 1, 0))
        self.assertIn("1 of the 250", out["why"])

    def test_a_line_that_came_within_the_monitors_end_of_run_wait_is_not_late(self):
        there = arrived(250)
        there[klm.BURST_PORT + 3] = 100.0 + egress.SETTLE_S - 0.1
        out = self.judge(fired(250), there)
        self.assertEqual((out["drop"], out["late"]), (kr.DROP_NONE, 0))

    def test_a_missing_line_outweighs_every_one_of_those(self):
        late = arrived(249, skip=(7,))
        late[klm.BURST_PORT + 3] = 100.0 + egress.SETTLE_S + 9
        out = self.judge(fired(249), late, losses=1, planned=250)
        self.assertEqual(out["drop"], kr.DROP_SILENT)

    def test_no_two_of_those_together_read_as_none(self):
        late = arrived(250)
        late[klm.BURST_PORT + 3] = 100.0 + egress.SETTLE_S + 9
        for kw in ({"skipped": {"udp": 1, "tcp": 0}, "losses": 1}, {"losses": 1},
                   {"skipped": {"udp": 0, "tcp": 2}}):
            self.assertNotIn(self.judge(fired(250), late, **kw)["drop"], (kr.DROP_NONE, kr.UNMEASURED), kw)
        # And none of them is excused by the Mac not having been loaded.
        idle = dict(LOADED, why="it was not run in a load window")
        self.assertEqual(self.judge(fired(250), arrived(250), losses=1, load=idle)["drop"], kr.DROP_STREAM_LOSS)

    def test_a_line_missing_with_no_count_from_anybody_is_a_silent_drop(self):
        out = self.judge(fired(250), arrived(250, skip=(7, 8)))
        self.assertEqual((out["drop"], out["missing"]), (kr.DROP_SILENT, 2))
        self.assertIn("2 of the 250", out["why"])

    def test_a_line_missing_while_the_kernel_counted_skipped_lines_is_a_counted_drop(self):
        out = self.judge(fired(250), arrived(250, skip=(7, 8)), skipped={"udp": 5, "tcp": 0})
        self.assertEqual(out["drop"], kr.DROP_COUNTED)
        self.assertIn("kernel", out["why"])

    def test_more_lines_missing_than_the_kernel_counted_is_a_silent_drop(self):
        out = self.judge(fired(250), arrived(250, skip=(7, 8, 9)), skipped={"udp": 2, "tcp": 0})
        self.assertEqual(out["drop"], kr.DROP_SILENT)

    def test_a_count_of_skipped_tcp_lines_does_not_account_for_missing_udp_ones(self):
        out = self.judge(fired(250), arrived(250, skip=(7,)), skipped={"udp": 0, "tcp": 40})
        self.assertEqual(out["drop"], kr.DROP_SILENT)

    def test_a_line_missing_while_only_the_stream_said_it_lost_messages_is_still_a_silent_drop(self):
        # The monitor does not read the stream's word that it lost messages, so to it nobody said so.
        out = self.judge(fired(250), arrived(250, skip=(7,)), losses=1)
        self.assertEqual(out["drop"], kr.DROP_SILENT)
        self.assertIn("The stream said it lost messages 1 time", out["why"])

    def test_only_a_reading_that_showed_something_is_recorded(self):
        for shown in (kr.DROP_NONE, kr.DROP_SILENT, kr.DROP_STREAM_LOSS):
            self.assertIsNone(klm.recordable(shown), shown)
        self.assertIn("nothing was measured", klm.recordable(kr.UNMEASURED))
        self.assertIn("limit", klm.recordable(kr.DROP_COUNTED))
        for shown_nothing in (kr.DROP_PARTIAL, kr.DROP_SKIPPED, kr.DROP_LATE, "fine"):
            self.assertIsNotNone(klm.recordable(shown_nothing), shown_nothing)

    def test_nothing_fired_is_never_a_pass(self):
        out = self.judge({}, {})
        self.assertEqual(out["drop"], kr.UNMEASURED)
        self.assertIn("nothing to count", out["why"])

    def test_no_line_at_all_is_a_stream_that_was_not_reading_and_never_a_pass(self):
        out = self.judge(fired(250), {})
        self.assertEqual(out["drop"], kr.UNMEASURED)
        self.assertIn("none of the 250", out["why"])

    def test_a_measurement_under_no_load_is_unmeasured_whatever_arrived(self):
        out = self.judge(fired(250), arrived(250), load=dict(LOADED, why="it was not run in a load window"))
        self.assertEqual(out["drop"], kr.UNMEASURED)
        self.assertIn("not run in a load window", out["why"])
        self.assertEqual(out["logged"], 250, "what was counted is still said")

    def test_lines_missing_under_no_load_are_still_a_drop(self):
        # A drop needs no load to be one: only a clean reading rests on the load.
        out = self.judge(fired(250), arrived(250, skip=(1,)), load=dict(LOADED, why="it was not run in a load window"))
        self.assertEqual(out["drop"], kr.DROP_SILENT)

    def test_counts_of_skipped_lines_that_could_not_be_read_are_unmeasured(self):
        out = self.judge(fired(250), arrived(250), skipped=None)
        self.assertEqual(out["drop"], kr.UNMEASURED)

    def test_a_line_in_a_shape_never_measured_is_unmeasured(self):
        out = self.judge(fired(250), arrived(250), unparsed=1)
        self.assertEqual(out["drop"], kr.UNMEASURED)


class CountingWhatArrived(unittest.TestCase):
    def test_lines_are_waited_for_as_long_as_the_reader_waits_and_then_longer_before_one_is_called_missing(self):
        clock = Clock()
        got = klm.Lines(ME, clock=clock)
        sent = fired(3)
        got.feed(udp(klm.BURST_PORT + 1))
        waits = []

        def wait(done, timeout):
            waits.append(timeout)
            if len(waits) == 2:  # the second line comes only in the longer wait
                got.feed(udp(klm.BURST_PORT + 2))
            return done()

        there = klm.count(got, sent, settle_s=5.0, late_s=30.0, wait=wait)
        self.assertEqual(waits, [5.0, 30.0])
        self.assertEqual(sorted(there), [klm.BURST_PORT + 1, klm.BURST_PORT + 2])

    def test_no_longer_wait_when_every_line_came_in_time(self):
        got = lines(*[udp(klm.BURST_PORT + n) for n in (1, 2, 3)])
        waits = []
        there = klm.count(got, fired(3), settle_s=5.0, late_s=30.0,
                          wait=lambda done, timeout: waits.append(timeout) or done())
        self.assertEqual((waits, len(there)), ([5.0], 3))


# The load window's group of busy processes as `ps -A -ww -o pgid=,command=` printed it on macOS 27.2 on
# 2026-12-16, with 2 busy loops and 1 process launching loop: its leader, the watchdog and its sleep, the
# loops, and a program a launching loop had just started.
LEADER = ('bash -c \\012    lim=$1; n=$2; m=$3\\012    (sleep "$lim"; kill -KILL 0) &\\012    i=0; while [ "$i" -lt "$n" ];'
          ' do bash -c "while [ \\$SECONDS -lt $lim ]; do :; done" & i=$((i + 1)); done\\012    wait load-window-workers 20 2 1')
BUSY = "bash -c while [ $SECONDS -lt 20 ]; do :; done"
LAUNCHING = "bash -c while [ $SECONDS -lt 20 ]; do /usr/bin/true; done"
GROUP = [(24104, LEADER), (24104, LEADER), (24104, BUSY), (24104, "sleep 20"), (24104, BUSY), (24104, LAUNCHING),
         (24104, "(true)")]


class TheLoad(unittest.TestCase):
    def ps(self, table):
        def run(argv, **kw):
            self.assertEqual(argv[:1], [klm.PS])
            return type("R", (), {"returncode": 0, "stdout": "".join("%5d %s\n" % row for row in table), "stderr": ""})()
        return run

    def test_only_the_loops_of_the_load_windows_group_are_counted_and_never_its_helpers(self):
        self.assertEqual(klm.load_running("24104", self.ps(GROUP)), (2, 1))

    def test_a_group_whose_loops_have_all_died_is_no_load_however_many_helpers_are_left(self):
        helpers = [row for row in GROUP if row[1] not in (BUSY, LAUNCHING)] * 9
        self.assertEqual(klm.load_running("24104", self.ps(helpers)), (0, 0))

    def test_the_same_loops_in_another_group_are_somebody_elses(self):
        self.assertEqual(klm.load_running("24104", self.ps([(777, BUSY), (777, LAUNCHING), (24104, BUSY)])), (1, 0))

    def test_no_group_is_no_load(self):
        self.assertEqual(klm.load_running("", self.ps(GROUP)), (0, 0))
        self.assertEqual(klm.load_running(None, self.ps(GROUP)), (0, 0))

    def test_a_process_table_that_cannot_be_read_is_no_load_shown(self):
        def run(argv, **kw):
            raise OSError("ps is gone")
        self.assertEqual(klm.load_running("24104", run), (0, 0))

    def running(self, workers, spawners):
        return {"workers": list(workers), "spawners": list(spawners)}

    def test_load_that_ran_for_the_whole_of_the_bursts_is_load(self):
        self.assertIsNone(klm.load_gap(18, 9, self.running([18, 18], [9, 9]), 18))

    def test_a_run_outside_a_load_window_says_so(self):
        self.assertIn("load window", klm.load_gap(18, 9, self.running([0, 0], [0, 0]), 18))

    def test_load_that_ended_before_the_bursts_did_is_no_load(self):
        self.assertIn("before the bursts", klm.load_gap(18, 9, self.running([18, 0], [9, 0]), 18))

    def test_fewer_busy_loops_than_asked_for_is_no_load(self):
        self.assertIn("6 of the 18 busy", klm.load_gap(18, 9, self.running([18, 6], [9, 9]), 18))

    def test_fewer_launching_loops_than_asked_for_is_no_load(self):
        self.assertIn("2 of the 9", klm.load_gap(18, 9, self.running([18, 18], [2, 9]), 18))

    def test_less_load_than_the_command_asks_for_on_these_cores_is_not_under_load_though_all_of_it_ran(self):
        why = klm.load_gap(1, 0, self.running([1, 1], [0, 0]), 18)
        self.assertIn("lighter than the 18 busy loops and 9 launching loops", why)
        self.assertIn("not fired under load", why)
        self.assertIsNone(klm.load_gap(1, 1, self.running([1, 1], [1, 1]), 1), "all the load a one core Mac is asked for")

    def test_the_command_sizes_its_load_with_the_rule_the_readings_are_held_to(self):
        cores = os.cpu_count() or 1
        workers, spawners = kr.load_asked(cores)
        ran = []
        klm.main([], env={}, say=lambda s: None, find=lambda checkout: ("/repo/tools/load-window.sh", None),
                 execv=lambda path, argv: ran.append(argv))
        cut = ran[0].index("--")
        self.assertEqual(ran[0][4:cut][:4], ["--workers", str(workers), "--spawners", str(spawners)])

    def test_the_command_refuses_a_lighter_load_before_it_takes_the_window(self):
        cores = os.cpu_count() or 1
        workers, spawners = kr.load_asked(cores)
        for argv in (["--workers", str(workers - 1)], ["--spawners", str(spawners - 1)]):
            with tempfile.TemporaryFile("w+", errors="replace") as said:
                err, sys.stderr = sys.stderr, said
                try:
                    with self.assertRaises(SystemExit) as stop:
                        klm.main(argv, env={}, find=lambda checkout: self.fail("looked for a load window"),
                                 execv=lambda *a: self.fail("ran"))
                finally:
                    sys.stderr = err
                said.seek(0)
                self.assertEqual(stop.exception.code, klm.EXIT_USAGE, argv)
                self.assertIn("at least %d" % workers, said.read(), argv)

    def test_the_command_runs_itself_in_the_macs_one_load_window(self):
        argv = klm.window_argv("/repo/tools/load-window.sh", ["--label", "a-mac", "--record", "/repo"], workers=18,
                               spawners=9)
        self.assertEqual(argv[:2], ["/bin/bash", "/repo/tools/load-window.sh"])
        cut = argv.index("--")
        self.assertEqual(argv[2:cut][:6], ["--seconds", str(klm.WINDOW_S), "--workers", "18", "--spawners", "9"])
        self.assertEqual(argv[cut + 1:], [sys.executable, os.path.abspath(klm.__file__), "--label", "a-mac", "--record",
                                          "/repo"])
        self.assertLessEqual(klm.WINDOW_S, 180, "the window's own ceiling")

    def test_the_whole_measurement_fits_the_window(self):
        longest = (klm.ATTACH_S + klm.BURSTS * klm.BURST_GAP_S + egress.SETTLE_S + klm.LATE_S + 2 * egress.SYSCTL_MAX_S
                   + 2 * (klm.REQUEST_S + klm.REQUEST_SLACK_S + 2 * egress.SETTLE_S) + 3 * egress.STREAM_STOP_S)
        self.assertLess(longest, klm.WINDOW_S)

    def helper(self, tops):
        """A stand in for hooks/lib/checkout-root.sh: `tops` maps a payload folder to its checkout's
        top level, and any other folder is no checkout's payload."""
        asked = []

        def run(argv, **kw):
            self.assertEqual(argv[:2], ["/bin/bash", klm.CHECKOUT_ROOT])
            asked.append(argv[2])
            top = tops.get(argv[2])
            return type("R", (), {"returncode": 0 if top else 1, "stdout": "%s\n" % top if top else "",
                                  "stderr": "" if top else "checkout-root: %s is in no git repository\n" % argv[2]})()
        run.asked = asked
        return run

    def with_tool(self, top):
        os.makedirs(os.path.join(top, "tools"))
        with open(os.path.join(top, "tools", "load-window.sh"), "w", errors="replace") as f:
            f.write("#!/bin/bash\n")
        return os.path.join(top, "tools", "load-window.sh")

    def test_the_load_window_is_the_one_of_the_checkout_this_copy_is_in(self):
        top, why = klm.checkout_root()
        if top is None:
            self.skipTest("UNMEASURED, not passed: this copy of the command is in no checkout (%s), so its own"
                          " checkout's load window was not looked for" % why)
        self.assertEqual(klm.find_load_window(), (os.path.join(top, "tools", "load-window.sh"), None))

    def test_the_checkout_is_asked_of_the_shared_helper_and_never_found_by_counting_folders(self):
        with tempfile.TemporaryDirectory() as d:
            tool = self.with_tool(os.path.join(d, "repo"))
            run = self.helper({os.path.join(d, "repo", "payload"): os.path.join(d, "repo")})
            self.assertEqual(klm.find_load_window(payload=os.path.join(d, "repo", "payload"), run=run), (tool, None))
            self.assertEqual(run.asked, [os.path.join(d, "repo", "payload")])

    def test_an_installed_copy_has_no_load_window_and_says_why(self):
        with tempfile.TemporaryDirectory() as d:
            # A clone in the usual place is not guessed at: nobody named it.
            self.with_tool(os.path.join(d, "claude-config-sync"))
            tool, why = klm.find_load_window(payload=os.path.join(d, ".claude"), run=self.helper({}))
        self.assertIsNone(tool)
        self.assertIn("installed", why)
        self.assertIn("is in no git repository", why)

    def test_an_installed_copy_uses_the_load_window_of_the_checkout_it_records_into(self):
        with tempfile.TemporaryDirectory() as d:
            repo = os.path.join(d, "repo")
            tool = self.with_tool(repo)
            run = self.helper({os.path.join(repo, "payload"): repo})
            self.assertEqual(klm.find_load_window(checkout=repo, payload=os.path.join(d, ".claude"), run=run),
                             (tool, None))

    def test_a_folder_to_record_into_that_the_helper_refuses_lends_no_load_window(self):
        with tempfile.TemporaryDirectory() as d:
            self.with_tool(os.path.join(d, "other"))
            tool, why = klm.find_load_window(checkout=os.path.join(d, "other"), payload=os.path.join(d, ".claude"),
                                             run=self.helper({}))
        self.assertIsNone(tool)
        self.assertIn(os.path.join(d, "other", "payload"), why)

    def test_a_checkout_without_the_load_window_tool_has_none(self):
        with tempfile.TemporaryDirectory() as d:
            run = self.helper({os.path.join(d, "repo", "payload"): os.path.join(d, "repo")})
            tool, why = klm.find_load_window(payload=os.path.join(d, "repo", "payload"), run=run)
        self.assertIsNone(tool)
        self.assertIn("tools/load-window.sh", why)

    def test_a_helper_that_cannot_run_is_no_checkout_and_says_so(self):
        def run(argv, **kw):
            raise OSError("bash is gone")
        self.assertEqual(klm.checkout_root("/somewhere/payload", run=run)[0], None)
        self.assertIn("bash is gone", klm.checkout_root("/somewhere/payload", run=run)[1])

    def test_the_real_helper_says_a_folder_in_no_repository_is_no_checkout(self):
        with tempfile.TemporaryDirectory() as d:
            top, why = klm.checkout_root(d)
        self.assertIsNone(top)
        self.assertIn("checkout", why)

    def test_the_bursts_stay_under_the_kernels_own_limit_and_well_over_the_heartbeat(self):
        # A connect and its close are a line each, and the kernel writes at most 1,000 a minute.
        self.assertLessEqual(2 * klm.BURSTS * klm.PER_BURST, 600)
        self.assertGreaterEqual(klm.PER_BURST, 20 * (1 / egress.BEAT_EVERY_S))


class TheNSURLSessionVerdict(unittest.TestCase):
    def test_a_line_for_the_request_is_a_line(self):
        got = lines(tcp(16801), tcp(16802, pid=8133, process="nscurl"))
        verdict, why = klm.judge_request(got.to("tcp", 16802, but=ME), control=bool(got.to("tcp", 16801)), attempt=None)
        self.assertEqual(verdict, kr.NS_LINE)
        self.assertIn("nscurl", why)

    def test_no_line_where_a_plain_connect_to_the_same_address_left_one_is_no_line(self):
        got = lines(tcp(16801))
        verdict, why = klm.judge_request(got.to("tcp", 16802, but=ME), control=bool(got.to("tcp", 16801)), attempt=None)
        self.assertEqual(verdict, kr.NS_NO_LINE)

    def test_no_line_where_the_plain_connect_left_none_either_proves_nothing(self):
        verdict, why = klm.judge_request([], control=False, attempt=None)
        self.assertEqual(verdict, kr.UNMEASURED)
        self.assertIn("plain connect", why)

    def test_a_request_that_was_never_shown_to_be_made_proves_nothing(self):
        verdict, why = klm.judge_request([], control=True, attempt="nscurl is not on this Mac")
        self.assertEqual(verdict, kr.UNMEASURED)
        self.assertIn("nscurl is not on this Mac", why)

    def test_the_request_to_the_same_port_as_the_plain_connect_is_told_apart_by_its_process(self):
        got = lines(tcp(60963, interface="lo0"), tcp(60963, pid=8133, process="nscurl", local=60971, interface="lo0"))
        self.assertEqual([c["process"] for c in got.to("tcp", 60963, but=ME)], ["nscurl"])
        self.assertEqual(len(got.to("tcp", 60963)), 2)

    def test_a_request_that_timed_out_was_made_and_any_other_ending_was_not_shown_to_be(self):
        timed_out = ('Error Domain=NSURLErrorDomain Code=-1001 "The request timed out." UserInfo={NSErrorFailingURLKey='
                     "http://192.0.2.1:16802/x, _kCFStreamErrorDomainKey=4}")
        self.assertIsNone(klm.attempted(0, timed_out))
        self.assertIn("-1009", klm.attempted(0, 'Error Domain=NSURLErrorDomain Code=-1009 "The Internet connection'
                                                ' appears to be offline."'))
        self.assertIn("said nothing", klm.attempted(0, ""))


class ExitCodes(unittest.TestCase):
    def test_every_outcome_has_an_exit_of_its_own_and_only_one_is_zero(self):
        self.assertEqual(len(kr.DROPS), 8)
        requests = (kr.NS_LINE, kr.NS_NO_LINE, kr.UNMEASURED)
        codes = {(d, n): klm.exit_code(d, n) for d in kr.DROPS for n in requests}
        self.assertEqual(len(set(codes.values())), 24)
        self.assertEqual([k for k, code in codes.items() if code == 0], [(kr.DROP_NONE, kr.NS_LINE)])
        # The load window's own exits among them.
        for taken in (klm.EXIT_USAGE, klm.EXIT_NO_WINDOW, klm.EXIT_UNKNOWN, klm.EXIT_NOT_RECORDED, 75, 124, 1, 2):
            self.assertNotIn(taken, codes.values())

    def test_a_verdict_nobody_wrote_down_is_never_zero(self):
        self.assertNotEqual(klm.exit_code("fine", kr.NS_LINE), 0)
        self.assertNotEqual(klm.exit_code(kr.DROP_NONE, None), 0)


class TheRecord(unittest.TestCase):
    def reading(self, **kw):
        drop = klm.judge_drop(fired(250), arrived(250), QUIET, 0, LOADED, 0)
        base = dict(label="a-mac", macos="27.2", build="26B8125", date="2026-12-16", cores=18, load=LOADED, drop=drop,
                    skipped=QUIET, losses=0,
                    nsurlsession={"off_machine": kr.NS_NO_LINE, "this_mac": kr.NS_LINE, "why": "said"})
        base.update(kw)
        return klm.reading(**base)

    def test_a_reading_is_one_the_reader_accepts(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "readings.json")
            kr.write_reading(path, self.reading())
            got = kr.kernel_reading(path, "27.2")
        self.assertIsNone(got["gap"], got)
        self.assertEqual(got["nsurlsession"], kr.NS_NO_LINE)

    def test_a_reading_names_no_host_and_no_user(self):
        said = json.dumps(self.reading())
        for private in (os.uname().nodename, os.path.expanduser("~")):
            self.assertNotIn(private, said)


def no_watcher(d):
    """An environment in which it is settled that no change watcher runs: its pid file is not there."""
    return {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.path.join(d, "home"),
            "SYNC_WATCH_PID_FILE": os.path.join(d, "no-watcher.pid")}


class TheCommand(unittest.TestCase):
    def test_a_usage_fault_has_its_own_exit(self):
        with self.assertRaises(SystemExit) as stop, open(os.devnull, "w", errors="replace") as quiet:
            err, sys.stderr = sys.stderr, quiet
            try:
                klm.main(["--no-such-flag"])
            finally:
                sys.stderr = err
        self.assertEqual(stop.exception.code, klm.EXIT_USAGE)

    def refused(self, argv):
        """The usage fault main ends on for `argv`, before anything is measured."""
        with tempfile.TemporaryFile("w+", errors="replace") as said:
            err, sys.stderr = sys.stderr, said
            try:
                with self.assertRaises(SystemExit) as stop:
                    klm.main(argv, env={}, find=lambda checkout: self.fail("looked for a load window"),
                             execv=lambda *a: self.fail("ran"))
            finally:
                sys.stderr = err
            said.seek(0)
            self.assertEqual(stop.exception.code, klm.EXIT_USAGE)
            return said.read()

    def checkout(self, root):
        """A folder that looks like a claude-config checkout."""
        os.makedirs(os.path.join(root, ".git"))
        os.makedirs(os.path.join(root, "payload", "skills", "verification-guides"))
        open(os.path.join(root, "claude-sync"), "w").close()
        return root

    def test_recording_needs_a_label_before_anything_is_measured(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertIn("--label", self.refused(["--record", self.checkout(os.path.join(d, "repo"))]))

    def test_recording_needs_to_be_told_which_checkout(self):
        self.refused(["--label", "a-mac", "--record"])

    def test_a_reading_is_recorded_into_a_checkout_for_a_pull_request(self):
        with tempfile.TemporaryDirectory() as d:
            repo = self.checkout(os.path.join(d, "repo"))
            plan = klm.record_target(repo, home=os.path.join(d, "home"), env=no_watcher(d))
            self.assertEqual(plan.file, os.path.join(os.path.realpath(repo), "payload", "skills", "verification-guides",
                                                     "kernel-log-readings.json"))
            self.assertIsNone(plan.origin, "nothing watches it, so it is written where it is")

    def test_the_installed_copy_is_never_written_whichever_way_it_is_named(self):
        # What is in ~/.claude is sent up by the sync, with no pull request for anybody to read.
        with tempfile.TemporaryDirectory() as d:
            home = os.path.join(d, "home")
            installed = self.checkout(os.path.join(home, ".claude"))
            os.symlink(installed, os.path.join(d, "a-link"))
            for named in (installed, os.path.join(installed, "skills"), os.path.join(d, "a-link"),
                          os.path.join(home, ".claude", "skills", "..")):
                with self.assertRaises(kr.Unreadable) as refused:
                    klm.record_target(named, home=home)
                self.assertIn("installed copy", str(refused.exception), named)

    def test_a_folder_that_is_no_checkout_is_never_written(self):
        with tempfile.TemporaryDirectory() as d:
            for named in (d, os.path.join(d, "no-such-folder")):
                with self.assertRaises(kr.Unreadable) as refused:
                    klm.record_target(named, home=os.path.join(d, "home"))
                self.assertIn("checkout", str(refused.exception))

    def test_a_record_target_that_would_be_refused_stops_the_command_before_it_measures(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertIn("checkout", self.refused(["--label", "a-mac", "--record", d]))

    def test_with_no_load_window_to_run_in_nothing_is_measured_and_the_exit_says_so(self):
        said = []
        code = klm.main(["--label", "a-mac"], env={}, say=said.append, execv=lambda *a: self.fail("ran"),
                        find=lambda checkout: (None, "this copy is installed: it is in no git repository"))
        self.assertEqual(code, klm.EXIT_NO_WINDOW)
        self.assertIn("load-window.sh", " ".join(said))
        self.assertIn("this copy is installed: it is in no git repository", " ".join(said))
        self.assertIn("--record", " ".join(said), "what to do about it")

    def test_outside_a_load_window_the_command_starts_itself_in_one(self):
        ran = []
        with tempfile.TemporaryDirectory() as d:
            repo = self.checkout(os.path.join(d, "repo"))
            asked = []
            klm.main(["--label", "a-mac", "--record", repo], env=no_watcher(d), say=lambda s: None,
                     find=lambda checkout: asked.append(checkout) or ("/repo/tools/load-window.sh", None),
                     execv=lambda path, argv: ran.append((path, argv)))
        self.assertEqual(asked, [repo], "the checkout to record into is offered for its load window")
        self.assertEqual(ran[0][0], "/bin/bash")
        self.assertEqual(ran[0][1][-4:], ["--label", "a-mac", "--record", repo])


class TheLibrarysAnswer(unittest.TestCase):
    """Anything from lib/sync-clone.sh but a known answer with its reason is a refusal."""

    def refused(self, run):
        with self.assertRaises(kr.Unreadable) as refused:
            klm.watched("/a/checkout", env={}, library="/a/sync-clone.sh", run=run)
        self.assertIn("could not tell", str(refused.exception))
        return str(refused.exception)

    def test_an_answer_that_is_neither_watched_nor_unwatched_is_refused(self):
        self.refused(lambda argv, **kw: subprocess.CompletedProcess(argv, 0, "maybe\nit is hard to say\n", ""))

    def test_an_answer_with_no_reason_is_refused(self):
        self.refused(lambda argv, **kw: subprocess.CompletedProcess(argv, 0, "unwatched\n", ""))

    def test_a_library_call_that_times_out_is_refused(self):
        def slow(argv, **kw):
            raise subprocess.TimeoutExpired(argv, 60)
        self.assertIn("could not be asked", self.refused(slow))

    def test_a_library_call_that_cannot_start_is_refused(self):
        def gone(argv, **kw):
            raise FileNotFoundError(2, "No such file or directory", "/bin/bash")
        self.assertIn("could not be asked", self.refused(gone))


class TheOriginUnsaid(unittest.TestCase):
    def test_a_token_in_the_origin_address_is_never_printed_in_any_form_git_writes_it(self):
        origin = "https://x-access-token:s3cret-value@example.invalid/o/r.git"
        said = klm.unsaid("fatal: unable to access '%s/': and 'https://x-access-token@example.invalid/' with"
                          " s3cret-value" % origin, origin)
        self.assertNotIn("s3cret-value", said)
        self.assertNotIn("x-access-token", said)
        self.assertIn("fatal: unable to access", said)

    def test_a_failure_on_an_ssh_origin_with_no_password_still_names_git(self):
        for origin in ("ssh://git@example.invalid/o/r.git", "git@example.invalid:o/r.git"):
            said = klm.unsaid("git clone %s exited 128: fatal: git could not read" % origin, origin)
            self.assertEqual(said, "git clone <its origin> exited 128: fatal: git could not read", origin)

    def test_a_token_standing_alone_in_an_https_user_name_is_hidden(self):
        origin = "https://tok3n-value@example.invalid/o/r.git"
        said = klm.unsaid("fatal: 'https://tok3n-value@example.invalid/' said no to tok3n-value", origin)
        self.assertNotIn("tok3n-value", said)

    def test_an_ssh_address_carrying_a_password_hides_its_user_name_and_password(self):
        origin = "ssh://deploy-me:pa55word@example.invalid/o/r.git"
        said = klm.unsaid("ssh://deploy-me@example.invalid refused deploy-me with pa55word", origin)
        self.assertNotIn("pa55word", said)
        self.assertNotIn("deploy-me", said)

    def test_a_user_name_is_hidden_in_every_address_that_is_not_ssh(self):
        for scheme in ("ftp", "ftps", "persistent-https", "git", "file", "HTTP"):
            origin = "%s://tok3n-value@example.invalid/o/r.git" % scheme
            said = klm.unsaid("could not reach tok3n-value", origin)
            self.assertNotIn("tok3n-value", said, scheme)

    def test_an_ssh_user_name_before_an_empty_password_is_hidden(self):
        origin = "ssh://tok3n-value:@example.invalid/o/r.git"
        self.assertNotIn("tok3n-value", klm.unsaid("refused tok3n-value", origin))

    def test_every_ssh_spelling_with_no_password_keeps_its_user_name(self):
        for scheme in ("ssh", "git+ssh", "ssh+git", "SSH"):
            origin = "%s://git@example.invalid/o/r.git" % scheme
            self.assertEqual(klm.unsaid("git exited 128", origin), "git exited 128", scheme)


# Everything a secret is built from here is invented, and none is a credential anywhere. A part is
# something a secret can hold between its plain letters, listed in each way an address can write it.
PARTS = (
    ("no more than a dash", ("-",)),
    ("a space", (" ", "%20")),
    ("a tab", ("\t", "%09")),
    ("a line end", ("\n", "%0A", "%0a")),
    ("two spaces", ("  ", "%20%20", " %20")),
    ("a run of white space", ("%20%09%0D%0A", " \t\r\n")),
    ("an at sign", ("@", "%40")),
    ("a colon", (":", "%3A", "%3a")),
    ("a slash", ("/", "%2F", "%2f")),
    ("a question mark and a hash", ("?#", "%3F%23")),
    ("an equals sign", ("=", "%3d")),
    ("a plus sign", ("+", "%2B")),
    ("a single quote", ("'", "%27")),
    ("a double quote", ('"', "%22")),
    ("a backslash", ("\\", "%5C")),
    ("an exclamation mark", ("!", "%21")),
    ("a percent sign that starts no escape", ("%", "%25")),
    ("an escape escaped again", ("%2540", "%252f")),
    ("a letter outside ASCII", ("\u00e4", "%C3%A4", "%c3%a4")),
    ("a byte that is no UTF-8", ("%FF", "%ff")),
    ("two bytes that are no UTF-8 character", ("%E4%B8",)),
    ("a control character", ("%01", "\x01")),
)
ESCAPE = re.compile("%[0-9A-Fa-f]{2}")
REFUSED = "git clone exited 128: fatal: unable to access the remote, which refused %s at the door"
# Where a message can name a secret: between words, first, last (where the white space at a
# message's end is lost), inside quotes, and with letters on both sides.
PLACES = ("the remote refused %s at the door", "%s was refused at the door", "fatal: the remote refused %s",
          "fatal: no password for '%s'", "remote: key%sid was refused")


def secrets():
    """(what the secret is built from, the secret as an address writes it): each way of writing each
    part between plain letters, the same at both ends of them, and each two parts together."""
    for what, ways in PARTS:
        for way in ways:
            yield "%s written %r" % (what, way), "fake" + way + "t0ken"
            yield "%s written %r, at both ends" % (what, way), way + "fake-t0ken" + way
    for first, (what, ways) in enumerate(PARTS):
        for second in range(first + 1, len(PARTS)):
            other, others = PARTS[second]
            one, two = ways[(first + second) % len(ways)], others[(first + second) % len(others)]
            yield "%s written %r and %s written %r" % (what, one, other, two), "fake" + one + "t0k" + two + "en"


def without(characters):
    return lambda secret: not any(c in secret for c in characters)


def anything(secret):
    return True


def no_port(secret):
    """What stands before the first unescaped / ? or # of a password must be no port number, or
    nothing tells the address from one with a host, a port and a path."""
    return not re.match("[0-9]*[/?#]", secret)


def as_it_is(secret):
    return secret


def as_ext_writes(secret):
    return secret.replace("%", "%%").replace(" ", "% ")


def stays_one_word(secret):
    """An ext:: command can hold this secret as it is, and that is not how ext:: writes it: git ends
    a word at a space, and reads a percent sign before one as part of the word."""
    return " " not in secret and not secret.endswith("%") and as_ext_writes(secret) != secret


URL_PLACES = (("as the password", "://fake-user:{}@example.invalid/o/r.git", no_port),
              ("as the user name beside a password", "://{}:fake-pa55@example.invalid/o/r.git", without(":/?#")),
              ("as the user name alone", "://{}@example.invalid/o/r.git", without(":/?#")))
EXT_PLACES = (("as the user name of an ssh word", "ssh {}@example.invalid %S o/r.git", without(":/")),
              ("as the password of an address word", "fake-helper https://fake-user:{}@example.invalid/o/r.git", no_port),
              ("as the value after a flag", "fake-helper --token {} example.invalid %S o/r.git", anything),
              ("as the value a flag is set to", "fake-helper --token={} example.invalid %S o/r.git", anything),
              ("as the value after a one letter flag", "fake-helper -t {} example.invalid %S o/r.git", anything),
              ("as the value joined to a one letter flag", "fake-helper -t{} example.invalid %S o/r.git", anything),
              ("as the password of an address a flag is set to",
               "fake-helper --url=https://fake-user:{}@example.invalid/o/r.git %S", no_port))


def addresses_carrying_a_secret():
    """(what the address is, the address with {} where the secret goes, whether that place can hold
    a secret as written, how the address writes the secret there, the places of a message that name
    it), for every address style and every place in it a secret is hidden from. A place cannot hold
    a secret whose unescaped characters would end the place early: a user name ends at a colon, and
    at a slash the address reads as any other with a path. Every address is named between the words
    of a message; the other places of PLACES are tried on the commonest address and on one that
    holds every secret."""
    between_words, elsewhere = PLACES[:1], PLACES[1:]
    for scheme in ("https", "http", "ssh", "git+ssh", "ssh+git"):
        for place, rest, holds in URL_PLACES:
            if "alone" not in place or scheme in ("https", "http"):  # a plain ssh user name is shown
                yield "%s, %s" % (scheme, place), scheme + rest, holds, as_it_is, between_words
    yield ("scp style, as the password", "fake-user:{}@example.invalid:o/r.git",
           lambda secret: "/" not in secret and not secret.startswith(":"), as_it_is, between_words)
    yield ("scp style, as the user name beside a password", "{}:fake-pa55@example.invalid:o/r.git", without(":/@"),
           as_it_is, between_words)
    for place, rest, holds in URL_PLACES:
        yield "https::, " + place, "https::https" + rest, holds, as_it_is, between_words
    yield ("https::, as the user name alone before no scheme", "https::{}@example.invalid/o/r.git", without(":/"),
           as_it_is, between_words)
    for place, rest, holds in EXT_PLACES:
        yield "ext::, " + place, "ext::" + rest, holds, as_ext_writes, between_words
        yield ("ext::, %s, its percent signs written as they are" % place, "ext::" + rest,
               lambda secret, holds=holds: holds(secret) and stays_one_word(secret), as_it_is, between_words)
    yield ("https, as the password, named in each other place of a message", "https" + URL_PLACES[0][1], no_port,
           as_it_is, elsewhere)
    yield ("ext::, as the value after a flag, named in each other place of a message", "ext::" + EXT_PLACES[2][1],
           anything, as_ext_writes, elsewhere)


def until_no_escape_is_left(raw):
    while urllib.parse.unquote_to_bytes(raw) != raw:
        raw = urllib.parse.unquote_to_bytes(raw)
    return raw


def as_git_quotes_a_path(raw):
    named = {7: "a", 8: "b", 9: "t", 10: "n", 11: "v", 12: "f", 13: "r", 34: '"', 92: "\\"}
    return "".join("\\" + named[b] if b in named else "\\%03o" % b if b < 32 or b > 126 else chr(b) for b in raw)


def escaped(raw):
    return "".join("%%%02X" % b for b in raw)


@functools.lru_cache(maxsize=None)
def spellings(secret, in_the_address=None):
    """{the secret spelled one way: what that way is}, for every spelling this suite builds: each
    of what the address writes, what an ext:: command is handed, that percent decoded once and
    decoded until no escape is left, written out in each way a program writes a string, each of
    those with its percent escapes as they came, in upper case and in lower case. One spelling
    reached two ways is one spelling."""
    values = (("as the address writes it", (in_the_address or secret).encode()),
              ("as the secret is", secret.encode()),
              ("percent decoded", urllib.parse.unquote_to_bytes(secret)),
              ("decoded until no escape is left", until_no_escape_is_left(secret.encode())))
    forms = {}
    for what, raw in values:
        text = raw.decode("utf-8", "replace")
        ways = (("as it is", text),
                ("reserved characters escaped", urllib.parse.quote(raw, safe="")),
                ("reserved characters escaped once a byte that is no UTF-8 was replaced", urllib.parse.quote(text, safe="")),
                ("every byte escaped", escaped(raw)),
                ("every second character escaped", "".join(c if i % 2 else escaped(c.encode()) for i, c in enumerate(text))),
                ("as a form writes it", urllib.parse.quote_plus(raw)),
                ("as git quotes a path", as_git_quotes_a_path(raw)),
                ("as Python writes a string", repr(text)[1:-1]),
                ("as git quotes for a shell", text.replace("'", "'\\''").replace("!", "'\\!'")),
                ("as Python quotes for a shell", text.replace("'", "'\"'\"'")))
        for how, form in ways:
            for case, cased in (("", form), (", escapes in upper case", ESCAPE.sub(lambda m: m.group(0).upper(), form)),
                                (", escapes in lower case", ESCAPE.sub(lambda m: m.group(0).lower(), form))):
                forms.setdefault(cased, "%s, %s%s" % (what, how, case))
    return forms


def squeezed(text):
    return "".join(text.split())


def messages_naming(secret, in_the_address, places):
    """(what the message is, the message, the message with the secret hidden), for each spelling of
    the secret in each of `places`, as a program wrote it and as record_reading reads git, with
    every run of white space made one space and none at either end."""
    for form, spelling in spellings(secret, in_the_address).items():
        for place in places:
            message = place % form
            for read, text in {message: "as written", " ".join(message.split()): "white space collapsed"}.items():
                yield "%s, in %r, %s" % (spelling, place, text), read, place % "<hidden>"


def every_case():
    """(the address style, what the secret is built from, the origin address, its messages)."""
    for built, secret in secrets():
        for style, address, holds, writes, places in addresses_carrying_a_secret():
            if holds(secret):
                written = writes(secret)
                yield style, built, address.replace("{}", written), list(messages_naming(secret, written, places))


# What #5534 found unsaid letting through, each as (the origin address, the message) the generator
# has to make of it: white space collapsed, the value of a flag of an ext:: command, and an
# unescaped @ in a scp style password.
NAMED_BY_THE_ISSUE = {("https://fake-user:fake%09t0ken@example.invalid/o/r.git",
                       "the remote refused fake t0ken at the door"),
                      ("ext::fake-helper --token fake-t0ken example.invalid %S o/r.git",
                       "the remote refused fake-t0ken at the door"),
                      ("fake-user:fake@t0ken@example.invalid:o/r.git", "the remote refused fake@t0ken at the door")}


# Names nothing an address here carries, in words that hold the letters of what they do carry.
ORDINARY = "git exited 128: fatal: the remote end hung up on 2 fakers and their t0kens"


def unsaid_each(messages, origin):
    """What unsaid makes of each of `messages`, asked once for them all: they go to it with a NUL
    between them, which no secret here holds and nothing unsaid looks for can match."""
    said = klm.unsaid("\0".join(messages), origin).split("\0")
    assert len(said) == len(messages), (len(said), len(messages))
    return said


class EverySpellingOfAnOriginsSecretUnsaid(unittest.TestCase):
    """Generated, by combining what a message can mix and never from a list of cases. A secret is
    built from PARTS (secrets), put into each place of each address style that can hold it
    (addresses_carrying_a_secret), and named by a failure message in each spelling (spellings), with
    the message's white space as written and collapsed (messages_naming).

    Each message must come back with nothing but the stand in where the secret was, and a message
    that names no secret (ORDINARY) must come back as it went.

    Not covered, because nothing tells the address from one that carries no secret: a user name
    holding an unescaped / ? or #, a password holding one after nothing or after only digits, a
    scp style password holding an unescaped slash or beginning with a colon (after `user::` git
    reads an address for a helper), a user name holding an unescaped colon, and a scp style user
    name holding an unescaped @ beside a password (the first @ ends it)."""

    def test_no_spelling_of_a_secret_survives_in_a_failure_message_on_any_address(self):
        ran, shown, styles, named, changed = 0, [], collections.Counter(), set(), []
        for style, built, origin, messages in every_case():
            said = unsaid_each([message for _, message, _ in messages] + [ORDINARY], origin)
            if sum(styles.values()) % 100 == 0:  # unsaid_each is held to what unsaid makes of each message alone
                alone = [klm.unsaid(message, origin) for _, message, _ in messages] + [klm.unsaid(ORDINARY, origin)]
                self.assertEqual(said, alone, origin)
            styles[style] += 1
            if said.pop() != ORDINARY:
                changed.append("%s, a secret with %s: %r" % (style, built, klm.unsaid(ORDINARY, origin)))
            for (what, message, hidden), left in zip(messages, said):
                ran += 1
                named.add((origin, message) if (origin, message) in NAMED_BY_THE_ISSUE else None)
                if squeezed(left) != squeezed(hidden):
                    shown.append("%s, a secret with %s, %s: %r" % (style, built, what, left))
        self.assertEqual(shown[:5], [], "%d of %d messages still show a secret" % (len(shown), ran))
        self.assertEqual(changed[:5], [], "%d of %d addresses hide words of a message that names no secret"
                         % (len(changed), sum(styles.values())))
        self.assertEqual((len(styles), sum(styles.values()), ran), (34, 9954, 195442))
        self.assertEqual(min(styles.values()), 211, "the address style fewest secrets fit: %s" % (styles.most_common()[-1],))
        self.assertEqual(named - {None}, NAMED_BY_THE_ISSUE)

    def test_a_secret_is_built_for_each_way_of_writing_each_part_and_for_each_two_parts_together(self):
        built = [what for what, _ in secrets()]
        ways = sum(len(ways) for _, ways in PARTS)
        self.assertEqual(len(built), 2 * ways + len(PARTS) * (len(PARTS) - 1) // 2)
        self.assertEqual(len(set(built)), len(built))
        self.assertEqual(len({secret for _, secret in secrets()}), len(built))
        for at, (one, _) in enumerate(PARTS):
            for two, _ in PARTS[at + 1:]:
                together = [what for what in built if what.startswith(one + " written") and " and %s written" % two in what]
                self.assertEqual(len(together), 1, (one, two))

    def test_a_secret_holding_white_space_is_hidden_from_a_message_whose_white_space_was_collapsed(self):
        for secret in ("fake%09t0ken%0Awith-both", "fake%20%20t0ken-two-spaces", "fake%0D%0At0ken-line-end"):
            origin = "https://fake-user:%s@example.invalid/o/r.git" % secret
            message = " ".join((REFUSED % urllib.parse.unquote(secret)).split())  # as record_reading reads git
            self.assertEqual(klm.unsaid(message, origin), REFUSED % "<hidden>", secret)

    def test_a_token_given_as_the_value_of_a_flag_of_an_ext_command_is_hidden(self):
        for flag in ("--token %s", "--token=%s", "-t %s", "-t%s"):
            origin = "ext::fake-helper %s example.invalid %%S o/r.git" % (flag % "fake-t0ken-flag")
            self.assertEqual(klm.unsaid(REFUSED % "fake-t0ken-flag", origin), REFUSED % "<hidden>", flag)

    def test_a_password_holding_an_unescaped_at_sign_is_hidden_in_a_scp_style_address(self):
        origin = "fake-user:fake@t0ken-raw@example.invalid:o/r.git"
        self.assertEqual(klm.unsaid(REFUSED % "fake@t0ken-raw", origin), REFUSED % "<hidden>")

    def test_a_word_that_only_holds_the_letters_of_a_short_secret_is_left_as_it_is(self):
        said = klm.unsaid("git exited 128: github.invalid and the digit 7 are legit, said 'git'",
                          "https://git:fake-t0ken-plain@example.invalid/o/r.git")
        self.assertEqual(said, "<hidden> exited 128: github.invalid and the digit 7 are legit, said '<hidden>'")

    def test_a_secret_is_hidden_inside_a_word_from_the_length_chosen_and_alone_at_any_length(self):
        long = "f4ke-t0ken-long"[:klm.WHOLE_WORD_UNDER]
        for secret, inside in ((long, "key<hidden>id"), (long[:-1], "key%sid" % long[:-1])):
            for origin in ("https://fake-user:%s@example.invalid/o/r.git" % secret, "https://%s@example.invalid/o/r.git" % secret,
                           "ext::fake-helper --token %s example.invalid" % secret):
                self.assertEqual(klm.unsaid("refused key%sid, then %s." % (secret, secret), origin),
                                 "refused %s, then <hidden>." % inside, origin)

    def test_a_short_secret_is_measured_as_it_reads_and_not_as_the_address_escapes_it(self):
        origin = "https://%67%69%74:fake-t0ken-plain@example.invalid/o/r.git"
        self.assertEqual(klm.unsaid("git and %67%69%74 were refused by github.invalid", origin),
                         "<hidden> and <hidden> were refused by github.invalid")

    def test_an_address_with_an_at_sign_in_its_path_carries_no_secret(self):
        for origin in ("https://example.invalid/o/r@v2.git", "https://example.invalid:8443/o/r@v2.git",
                       "https://[::1]:8443/o/r@v2.git", "https://example.invalid/@fake-org/r.git",
                       "ssh://git@example.invalid:22/o/r@v2.git", "git@example.invalid:r@v2.git",
                       "example.invalid:o/r@v2.git", "/srv/git/o/r@v2.git"):
            self.assertEqual(klm.carried(origin), [], origin)

    def test_the_mark_that_ends_the_flags_of_an_ext_command_is_no_flag_and_no_flags_value(self):
        self.assertEqual(klm.carried("ext::ssh -v -- example.invalid git-upload-pack o/r.git"), [])
        self.assertEqual(klm.carried("ext::fake-helper -- --token fake-t0ken-flag"), ["fake-t0ken-flag"] * 2)

    def test_the_spellings_built_for_a_secret_with_escapes_differ_from_one_another(self):
        forms = spellings("fake%40t0ken%2fwith%3Aescapes")
        self.assertEqual(forms["fake@t0ken/with:escapes"], "percent decoded, as it is")
        self.assertEqual(forms["fake%40t0ken%2Fwith%3Aescapes"], "as the address writes it, as it is, escapes in upper case")
        self.assertEqual(forms["fake%2540t0ken%252fwith%253Aescapes"],
                         "as the address writes it, reserved characters escaped")
        self.assertEqual(forms["%66a%6be%40t%30k%65n%2fw%69t%68:%65s%63a%70e%73"],
                         "percent decoded, every second character escaped, escapes in lower case")
        self.assertEqual(len(forms), 13, sorted(forms))

    def test_a_secret_no_program_writes_as_it_is_gets_a_spelling_from_each_way_of_writing_a_string(self):
        forms = spellings("fake%09'%FF!t0ken")
        for form in ("fake\\t'\\377!t0ken", "fake\\t'\ufffd!t0ken", "fake\t'\\''\ufffd'\\!'t0ken", "fake\t'\"'\"'\ufffd!t0ken",
                     "fake%09%27%FF%21t0ken", "fake%09%27%EF%BF%BD%21t0ken"):
            self.assertIn(form, forms)
        self.assertEqual(spellings("fake%2540t0ken")["fake@t0ken"], "decoded until no escape is left, as it is")
        self.assertEqual(spellings("fake t0ken")["fake+t0ken"], "as the address writes it, as a form writes it")
        self.assertEqual(spellings("fake%t0ken", "fake%%t0ken")["fake%%t0ken"], "as the address writes it, as it is")

    def test_a_plain_ssh_address_with_no_password_keeps_its_user_name_while_its_origin_is_hidden(self):
        for origin in ("ssh://git@example.invalid/o/r.git", "git+ssh://git@example.invalid/o/r.git",
                       "ssh+git://git@example.invalid/o/r.git", "git@example.invalid:o/r.git"):
            said = klm.unsaid("git clone %s exited 128: fatal: git could not read" % origin, origin)
            self.assertEqual(said, "git clone <its origin> exited 128: fatal: git could not read", origin)

    def test_a_user_name_with_an_escape_is_kept_in_a_plain_ssh_address_with_no_password(self):
        for origin in ("ssh://fake%2Duser@example.invalid/o/r.git", "fake%2Duser@example.invalid:o/r.git"):
            said = klm.unsaid("fake-user and fake%2Duser were refused", origin)
            self.assertEqual(said, "fake-user and fake%2Duser were refused", origin)

    def test_a_message_naming_nothing_the_origin_carries_is_left_as_it_is(self):
        for style, address, _, writes, _ in addresses_carrying_a_secret():
            origin = address.replace("{}", writes("fake%40t0ken%2Fwith%3Aescapes"))
            said = klm.unsaid("git exited 128: fatal: the remote end hung up", origin)
            self.assertEqual(said, "git exited 128: fatal: the remote end hung up", style)


READINGS ="payload/skills/verification-guides/kernel-log-readings.json"


def git(*args, env=None):
    r = subprocess.run(["git"] + list(args), env=env, capture_output=True, text=True, errors="replace",
                       stdin=subprocess.DEVNULL, timeout=60)
    if r.returncode:
        raise AssertionError("git %s exited %d: %s" % (" ".join(args), r.returncode, r.stderr))
    return r.stdout.strip()


class RecordingOnAWatchedMac(unittest.TestCase):
    """--record asks lib/sync-clone.sh, the library the payload write gate asks, whether the change
    watcher could write over the checkout. The watcher is faked through the library's own setting
    for its pid file, SYNC_WATCH_PID_FILE, and the repository's origin is a bare one on disk."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.d = os.path.realpath(tmp.name)
        home = os.path.join(self.d, "home")
        os.makedirs(home)
        self.env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "GIT_CONFIG_NOSYSTEM": "1",
                    "GIT_AUTHOR_NAME": "Reading Test", "GIT_AUTHOR_EMAIL": "reading@example.invalid",
                    "GIT_COMMITTER_NAME": "Reading Test", "GIT_COMMITTER_EMAIL": "reading@example.invalid",
                    "SYNC_WATCH_PID_FILE": os.path.join(self.d, "watch.pid")}
        seed = os.path.join(self.d, "seed")
        git("init", "-q", "-b", "main", seed, env=self.env)
        os.makedirs(os.path.join(seed, "payload", "skills", "verification-guides"))
        for name in ("claude-sync", os.path.join("payload", "skills", "verification-guides", "SKILL.md")):
            with open(os.path.join(seed, name), "w") as f:
                f.write("seed\n")
        git("-C", seed, "add", "-A", env=self.env)
        git("-C", seed, "commit", "-q", "-m", "seed", env=self.env)
        self.origin = os.path.join(self.d, "origin.git")
        git("clone", "-q", "--bare", seed, self.origin, env=self.env)
        self.checkout = os.path.join(self.d, "checkout")
        git("clone", "-q", self.origin, self.checkout, env=self.env)

    def watcher(self, *argv):
        """A process the library reads as a live change watcher: its command line holds claude-sync and
        watch. It ends by itself."""
        p = children.start(self, [sys.executable, "-c", "import time; time.sleep(60)"] + list(argv),
                           stdin=subprocess.DEVNULL)
        with open(self.env["SYNC_WATCH_PID_FILE"], "w") as f:
            f.write("%d\n" % p.pid)

    def record(self, plan, run=subprocess.run):
        said = []
        code = klm.record_reading(plan, TheRecord.reading(self), say=said.append, env=self.env, parent=self.d,
                                  run=run)
        return code, "\n".join(said)

    def clones(self, parent=None):
        parent = self.d if parent is None else parent
        if not os.path.isdir(parent):
            return []
        return [os.path.join(parent, n) for n in sorted(os.listdir(parent)) if n.startswith("a-mac-2026-12-16-")]

    def test_a_checkout_a_live_watcher_can_write_over_is_recorded_into_a_fresh_clone_committed_and_never_pushed(self):
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        plan = klm.record_target(self.checkout, env=self.env)
        self.assertEqual(plan.origin, self.origin, "a watched checkout is recorded into a fresh clone of its origin")
        code, said = self.record(plan)
        self.assertEqual(code, 0, said)
        self.assertEqual(len(self.clones()), 1, os.listdir(self.d))
        clone = self.clones()[0]
        branch = git("-C", clone, "symbolic-ref", "--short", "HEAD", env=self.env)
        self.assertIn("a-mac", branch)
        self.assertIn("2026-12-16", branch)
        self.assertEqual(git("-C", clone, "status", "--porcelain", env=self.env), "", "nothing is left uncommitted")
        self.assertEqual(git("-C", clone, "show", "--name-only", "--format=", "HEAD", env=self.env), READINGS)
        got = kr.kernel_reading(os.path.join(clone, READINGS), "27.2")
        self.assertIsNone(got["gap"], got)
        self.assertIn("Recorded as a-mac", said)
        self.assertIn(os.path.join(clone, READINGS), said)
        self.assertIn("git -C %s push -u origin %s" % (shlex.quote(clone), shlex.quote(branch)), said)
        self.assertEqual(git("--git-dir", self.origin, "branch", "--list", branch, env=self.env), "",
                         "the command never pushes")
        self.assertFalse(os.path.exists(os.path.join(self.checkout, READINGS)), "the watched checkout is never written")

    def test_the_clone_the_watcher_itself_runs_from_is_recorded_into_a_fresh_clone(self):
        # The watcher mirrors ~/.claude over payload/ of the clone it runs from.
        self.watcher(os.path.join(self.checkout, "claude-sync"), "watch")
        self.assertEqual(klm.record_target(self.checkout, env=self.env).origin, self.origin)

    @unittest.skipIf(os.geteuid() == 0, "root reads a file whatever its mode")
    def test_a_watcher_that_cannot_be_read_counts_as_one_that_may_be_live(self):
        with open(self.env["SYNC_WATCH_PID_FILE"], "w") as f:
            f.write("1\n")
        os.chmod(self.env["SYNC_WATCH_PID_FILE"], 0)
        plan = klm.record_target(self.checkout, env=self.env)
        self.assertEqual(plan.origin, self.origin)
        self.assertIn("could not be read", plan.why)

    def test_with_no_watcher_the_reading_is_written_into_the_checkout_named(self):
        plan = klm.record_target(self.checkout, env=self.env)
        self.assertIsNone(plan.origin)
        code, said = self.record(plan)
        self.assertEqual(code, 0, said)
        self.assertEqual(self.clones(), [])
        self.assertIsNone(kr.kernel_reading(os.path.join(self.checkout, READINGS), "27.2")["gap"])
        self.assertIn("Recorded as a-mac in %s" % os.path.join(self.checkout, READINGS), said)

    def test_a_linked_worktree_on_a_branch_of_its_own_is_written_where_it_is(self):
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        tree = os.path.join(self.d, "tree")
        git("-C", self.checkout, "worktree", "add", "-q", "-b", "a-reading", tree, env=self.env)
        self.assertIsNone(klm.record_target(tree, env=self.env).origin)

    def test_a_library_that_cannot_be_loaded_refuses_rather_than_reads_as_no_watcher(self):
        empty = os.path.join(self.d, "empty.sh")
        open(empty, "w").close()
        for library in (os.path.join(self.d, "no-such-library.sh"), empty):
            with self.assertRaises(kr.Unreadable) as refused:
                klm.record_target(self.checkout, env=self.env, library=library)
            self.assertIn("could not tell", str(refused.exception), library)
            self.assertIn(library, str(refused.exception))

    def test_a_watched_checkout_with_no_origin_to_clone_is_refused_before_anything_is_measured(self):
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        git("-C", self.checkout, "remote", "remove", "origin", env=self.env)
        with self.assertRaises(kr.Unreadable) as refused:
            klm.record_target(self.checkout, env=self.env)
        self.assertIn("origin", str(refused.exception))

    def test_a_clone_that_fails_says_so_and_reports_nothing_recorded(self):
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        plan = klm.record_target(self.checkout, env=self.env)
        os.rename(self.origin, self.origin + ".gone")
        code, said = self.record(plan)
        self.assertEqual(code, klm.EXIT_NOT_RECORDED, said)
        self.assertIn("NOT recorded: the step that makes a fresh clone", said)
        self.assertIn(self.checkout, said)
        self.assertNotIn(self.origin, said, "an origin address can hold a token, so it is never printed")
        self.assertNotIn("Recorded as", said)

    def test_a_checkout_that_became_watched_during_the_measurement_is_recorded_into_a_fresh_clone(self):
        plan = klm.record_target(self.checkout, env=self.env)
        self.assertIsNone(plan.origin)
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        code, said = self.record(plan)
        self.assertEqual(code, 0, said)
        self.assertEqual(len(self.clones()), 1, said)
        self.assertFalse(os.path.exists(os.path.join(self.checkout, READINGS)), "the now watched checkout is not written")

    def test_a_checkout_that_can_no_longer_be_asked_about_is_not_written(self):
        plan = klm.record_target(self.checkout, env=self.env)
        said = []
        code = klm.record_reading(plan, TheRecord.reading(self), say=said.append, env=self.env, parent=self.d,
                                  library=os.path.join(self.d, "no-such-library.sh"))
        self.assertEqual(code, klm.EXIT_NOT_RECORDED, said)
        self.assertIn("NOT recorded", "\n".join(said))
        self.assertFalse(os.path.exists(os.path.join(self.checkout, READINGS)))
        self.assertEqual(self.clones(), [])

    def test_a_commit_that_fails_says_so_and_reports_nothing_recorded(self):
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        plan = klm.record_target(self.checkout, env=self.env)

        def no_commit(argv, **kw):
            if "commit" in argv:
                return subprocess.CompletedProcess(argv, 1, "", "the commit was refused")
            return subprocess.run(argv, **kw)
        code, said = self.record(plan, run=no_commit)
        self.assertEqual(code, klm.EXIT_NOT_RECORDED, said)
        self.assertIn("NOT recorded: the step that commits", said)
        self.assertIn("the commit was refused", said)
        self.assertIn(self.clones()[0], said, "the clone is named, so it can be found")
        self.assertNotIn("Recorded as", said)

    def test_the_command_records_into_a_fresh_clone_when_its_checkout_is_watched(self):
        self.watcher(os.path.join(self.d, "elsewhere", "claude-sync"), "watch")
        env = dict(self.env, **{klm.WINDOW_ENV: "1"})
        load = {"running": {"workers": [1, 1], "spawners": [1, 1]}}
        said = []
        with mock.patch.object(klm, "measure", lambda args, env: (TheRecord.reading(self), load)), \
                mock.patch.object(klm, "report", lambda rec, load, say: None):
            code = klm.main(["--label", "a-mac", "--record", self.checkout], env=env, say=said.append,
                            find=lambda checkout: self.fail("looked for a load window"),
                            execv=lambda *a: self.fail("ran"))
        self.assertIn("Recorded as a-mac", "\n".join(said))
        # A folder of the home folder's own, which macOS's cleaning of the temporary folder never reaches.
        kept = os.path.join(self.env["HOME"], ".claude-kernel-readings")
        self.assertEqual(len(self.clones(kept)), 1, said)
        self.assertIn(self.clones(kept)[0], "\n".join(said))
        self.assertEqual(git("-C", self.clones(kept)[0], "status", "--porcelain", env=self.env), "")
        self.assertFalse(os.path.exists(os.path.join(self.checkout, READINGS)))
        self.assertEqual(code, klm.exit_code(kr.DROP_NONE, kr.NS_NO_LINE))


if __name__ == "__main__":
    unittest.main()
