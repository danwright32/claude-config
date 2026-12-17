"""Unit tests for kernel_log_measure.py (claude-config#5274), on any platform.

Nothing here makes a connection, starts `log stream` or loads the Mac. The stream is text written
here in the shape `log stream --style ndjson` wrote on macOS 27.2 on 2026-12-16: one JSON object a
line, the kernel's message under eventMessage and the kind of event under eventType, after a first
line that is no JSON at all. The messages are the kernel's own, copied from that Mac's log with the
pids and ports changed. No loss event could be read there (none in three days of its log), so the
one here carries only what the reader relies on, its eventType.
"""

import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import egress  # noqa: E402
import kernel_log_measure as klm  # noqa: E402
import kernel_readings as kr  # noqa: E402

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


LOADED = {"why": None, "workers": 18, "spawners": 9, "running": [29, 29], "average_1m": [21.5, 30.25]}
QUIET = {"udp": 0, "tcp": 0}


def fired(n):
    return {klm.BURST_PORT + i: 100.0 for i in range(1, n + 1)}


def arrived(n, at=100.5, skip=()):
    return {klm.BURST_PORT + i: at for i in range(1, n + 1) if i not in skip}


class TheDropVerdict(unittest.TestCase):
    def judge(self, fired_, arrived_, on_time=None, skipped=QUIET, losses=0, load=LOADED, unparsed=0):
        return klm.judge_drop(fired_, arrived_, set(arrived_) if on_time is None else on_time, skipped, losses, load,
                              unparsed)

    def test_every_line_there_under_load_with_nothing_skipped_is_no_drop(self):
        out = self.judge(fired(250), arrived(250))
        self.assertEqual((out["drop"], out["fired"], out["logged"], out["late"], out["missing"]),
                         (kr.DROP_NONE, 250, 250, 0, 0))
        self.assertEqual(out["slowest_s"], 0.5)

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
        self.assertIsNone(klm.recordable(kr.DROP_NONE))
        self.assertIsNone(klm.recordable(kr.DROP_SILENT))
        self.assertIn("nothing was measured", klm.recordable(kr.UNMEASURED))
        self.assertIn("limit", klm.recordable(kr.DROP_COUNTED))
        self.assertIsNotNone(klm.recordable("fine"))

    def test_a_line_that_came_after_the_readers_own_wait_is_late_and_not_dropped(self):
        there = arrived(250)
        on_time = set(there) - {klm.BURST_PORT + 3}
        out = self.judge(fired(250), there, on_time=on_time)
        self.assertEqual((out["drop"], out["late"], out["missing"]), (kr.DROP_NONE, 1, 0))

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

        there, on_time = klm.count(got, sent, settle_s=5.0, late_s=30.0, wait=wait)
        self.assertEqual(waits, [5.0, 30.0])
        self.assertEqual((sorted(there), sorted(on_time)), ([klm.BURST_PORT + 1, klm.BURST_PORT + 2], [klm.BURST_PORT + 1]))

    def test_no_longer_wait_when_every_line_came_in_time(self):
        got = lines(*[udp(klm.BURST_PORT + n) for n in (1, 2, 3)])
        waits = []
        there, on_time = klm.count(got, fired(3), settle_s=5.0, late_s=30.0,
                                   wait=lambda done, timeout: waits.append(timeout) or done())
        self.assertEqual((waits, len(there), len(on_time)), ([5.0], 3, 3))


class TheLoad(unittest.TestCase):
    def ps(self, groups):
        def run(argv, **kw):
            self.assertEqual(argv[:1], [klm.PS])
            return type("R", (), {"returncode": 0, "stdout": "".join("%6d\n" % g for g in groups), "stderr": ""})()
        return run

    def test_the_processes_of_the_load_windows_group_are_counted(self):
        self.assertEqual(klm.load_running("4000", self.ps([1, 4000, 4000, 77, 4000])), 3)

    def test_no_group_is_no_load(self):
        self.assertEqual(klm.load_running("", self.ps([1, 4000])), 0)
        self.assertEqual(klm.load_running(None, self.ps([1, 4000])), 0)

    def test_a_process_table_that_cannot_be_read_is_no_load_shown(self):
        def run(argv, **kw):
            raise OSError("ps is gone")
        self.assertEqual(klm.load_running("4000", run), 0)

    def test_load_that_ran_for_the_whole_of_the_bursts_is_load(self):
        self.assertIsNone(klm.load_gap(workers=18, spawners=9, running=[29, 28]))

    def test_a_run_outside_a_load_window_says_so(self):
        self.assertIn("load window", klm.load_gap(workers=18, spawners=9, running=[0, 0]))

    def test_load_that_ended_before_the_bursts_did_is_no_load(self):
        self.assertIn("before the bursts", klm.load_gap(workers=18, spawners=9, running=[29, 0]))

    def test_fewer_busy_processes_than_asked_for_is_no_load(self):
        self.assertIn("5 of the 27", klm.load_gap(workers=18, spawners=9, running=[5, 5]))

    def test_the_command_runs_itself_in_the_macs_one_load_window(self):
        argv = klm.window_argv("/repo/tools/load-window.sh", ["--label", "a-mac", "--record"], workers=18, spawners=9)
        self.assertEqual(argv[:2], ["/bin/bash", "/repo/tools/load-window.sh"])
        cut = argv.index("--")
        self.assertEqual(argv[2:cut][:6], ["--seconds", str(klm.WINDOW_S), "--workers", "18", "--spawners", "9"])
        self.assertEqual(argv[cut + 1:], [sys.executable, os.path.abspath(klm.__file__), "--label", "a-mac", "--record"])
        self.assertLessEqual(klm.WINDOW_S, 180, "the window's own ceiling")

    def test_the_whole_measurement_fits_the_window(self):
        longest = (klm.ATTACH_S + klm.BURSTS * klm.BURST_GAP_S + egress.SETTLE_S + klm.LATE_S + 2 * egress.SYSCTL_MAX_S
                   + 2 * (klm.REQUEST_S + klm.REQUEST_SLACK_S + 2 * egress.SETTLE_S) + 3 * egress.STREAM_STOP_S)
        self.assertLess(longest, klm.WINDOW_S)

    def test_the_load_window_is_found_beside_this_checkout_or_in_the_clone_the_sync_runs_from(self):
        with tempfile.TemporaryDirectory() as home:
            self.assertIsNone(klm.find_load_window(home=home, here=os.path.join(home, "x", "y", "z", "scripts")))
            tool = os.path.join(home, "claude-config-sync", "tools", "load-window.sh")
            os.makedirs(os.path.dirname(tool))
            with open(tool, "w", errors="replace") as f:
                f.write("#!/bin/bash\n")
            self.assertEqual(klm.find_load_window(home=home, here=os.path.join(home, "x", "y", "z", "scripts")), tool)
        # In a checkout, the checkout's own.
        self.assertEqual(klm.find_load_window(home="/nowhere"),
                         os.path.normpath(os.path.join(HERE, "..", "..", "..", "..", "tools", "load-window.sh")))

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
        drops = (kr.DROP_NONE, kr.DROP_COUNTED, kr.DROP_SILENT, kr.UNMEASURED)
        requests = (kr.NS_LINE, kr.NS_NO_LINE, kr.UNMEASURED)
        codes = {(d, n): klm.exit_code(d, n) for d in drops for n in requests}
        self.assertEqual(len(set(codes.values())), 12)
        self.assertEqual([k for k, code in codes.items() if code == 0], [(kr.DROP_NONE, kr.NS_LINE)])
        for taken in (klm.EXIT_USAGE, klm.EXIT_NO_WINDOW, 75, 124, 1):  # the load window's own exits among them
            self.assertNotIn(taken, codes.values())

    def test_a_verdict_nobody_wrote_down_is_never_zero(self):
        self.assertNotEqual(klm.exit_code("fine", kr.NS_LINE), 0)
        self.assertNotEqual(klm.exit_code(kr.DROP_NONE, None), 0)


class TheRecord(unittest.TestCase):
    def reading(self, **kw):
        drop = klm.judge_drop(fired(250), arrived(250), set(arrived(250)), QUIET, 0, LOADED, 0)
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


class TheCommand(unittest.TestCase):
    def test_a_usage_fault_has_its_own_exit(self):
        with self.assertRaises(SystemExit) as stop, open(os.devnull, "w", errors="replace") as quiet:
            err, sys.stderr = sys.stderr, quiet
            try:
                klm.main(["--no-such-flag"])
            finally:
                sys.stderr = err
        self.assertEqual(stop.exception.code, klm.EXIT_USAGE)

    def test_recording_needs_a_label_before_anything_is_measured(self):
        with self.assertRaises(SystemExit) as stop, open(os.devnull, "w", errors="replace") as quiet:
            err, sys.stderr = sys.stderr, quiet
            try:
                klm.main(["--record"])
            finally:
                sys.stderr = err
        self.assertEqual(stop.exception.code, klm.EXIT_USAGE)

    def test_with_no_load_window_to_run_in_nothing_is_measured_and_the_exit_says_so(self):
        said = []
        code = klm.main(["--label", "a-mac"], env={}, find=lambda: None, say=said.append,
                        execv=lambda *a: self.fail("ran"))
        self.assertEqual(code, klm.EXIT_NO_WINDOW)
        self.assertIn("load-window.sh", " ".join(said))

    def test_outside_a_load_window_the_command_starts_itself_in_one(self):
        ran = []
        klm.main(["--label", "a-mac", "--record"], env={}, find=lambda: "/repo/tools/load-window.sh", say=lambda s: None,
                 execv=lambda path, argv: ran.append((path, argv)))
        self.assertEqual(ran[0][0], "/bin/bash")
        self.assertEqual(ran[0][1][-3:], ["--label", "a-mac", "--record"])


if __name__ == "__main__":
    unittest.main()
