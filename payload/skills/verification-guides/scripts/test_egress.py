"""Unit tests for egress.py, the egress monitor (claude-config#1571), on any platform.

The end to end cases (a real sandbox, a real report stream, a real merge check) are in
test_run_session_egress.py, test_run_session_egress_drive.py and test_run_session_setup.py, and run only
on a Mac. These drive the monitor's reader and judgment with a
report stream written here, so the rules hold wherever the suite runs.
"""

import contextlib
import ctypes
import datetime
import errno
import io
import json
import os
import re
import shutil
import signal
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
import run_session  # noqa: E402
import verification as v  # noqa: E402
import children  # noqa: E402

sys.path.append(os.path.join(HERE, "..", "..", "..", "hooks", "lib"))
import wall_yardstick as wy  # noqa: E402

tearDownModule = children.end_of_suite

RID = "20261023T230000Z-1234567-abcdef"
# No monitor here makes a real connection, so none may write to this Mac's ledger of test connections,
# which real runs read (claude-config#3576): the suite keeps one of its own.
LEDGERS = tempfile.TemporaryDirectory()
os.environ["VERIFICATION_EGRESS_LEDGER"] = LEDGERS.name


WALL_CLOCKS = (("the same as the kernel's", 0.0), ("a year ahead of the kernel's", 365 * 86400.0),
               ("a day behind the kernel's", -86400.0))


def stamped(at):
    """A moment as `log stream` stamps a line, or no stamp at all for None."""
    if at is None:
        return {}
    return {"timestamp": datetime.datetime.fromtimestamp(at, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f+0000")}


def report(pid, port, tag, process="node", dupes=None, at=None):
    msg = "Sandbox: %s(%d) allow network-outbound remote:*:%d\n%s" % (process, pid, port, tag)
    if dupes:
        msg = "%d duplicate reports for %s" % (dupes, msg)
    return json.dumps(dict({"eventMessage": msg}, **stamped(at))).encode() + b"\n"


def refusal(pid, tag, process="chrome-headless-shell", port=443, dupes=None):
    """The kernel's line for a connection the sandbox refused, as macOS 26.6 writes it (measured for
    claude-config#3319): the word deny where a report says allow, and the message of the rule."""
    msg = "Sandbox: %s(%d) deny(1) network-outbound remote:*:%d\n%s" % (process, pid, port, tag)
    if dupes:
        msg = "%d duplicate reports for %s" % (dupes, msg)
    return json.dumps({"eventMessage": msg}).encode() + b"\n"


def canary_runs(**said):
    """A subprocess.run for rounds of canaries. Each of a round's three processes says what the kernel
    did with its connect, and is known here by the profile it was started under. The default is what
    a working sandbox does; a keyword changes one part's answer."""
    words = {"serve": "passed", "drive": "passed", "refusal": "refused"}
    words.update(said)

    def run(cmd, **kw):
        with open(cmd[2]) as f:
            text = f.read()
        part = "refusal" if '"^/"' in text else "drive" if "chrome-headless-shell" in text else "serve"
        return egress.subprocess.CompletedProcess(cmd, 0, "%s\n500\n" % words[part], "")
    return run


class FakeStream:
    def __init__(self, lines):
        self.stdout = io.BytesIO(b"".join(lines))
        self.pid = 0
        self.returncode = 0

    def poll(self):
        return 0


class ReaderAndJudgment(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
        # These rules are about the reports that arrive, so the Mac here reports everything it is
        # asked to: its one test connection was reported. WithheldReports covers the Mac that does not.
        fired(self.m, 1)
        self.m.beats[0]["seen"] = True

    def tearDown(self):
        self.tmp.cleanup()

    def read(self, lines, names):
        self.m.proc = FakeStream(lines)
        with mock.patch.object(self.m, "_name", side_effect=lambda pid, port: (names.get(pid, []), None, [])):
            self.m._read()

    def test_a_reused_canary_pid_never_hides_a_real_connection(self):
        # The canary exits at once and macOS hands its pid to serve, which then reaches an outside host.
        self.read([report(500, 9, self.m.canary_tag + "-1", process="Python"), report(500, 443, self.m.tag)],
                  {500: ["203.0.113.7"]})
        self.assertEqual(self.m.canaries_seen, {self.m.canary_tag + "-1"})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(d["address"], d["port"]) for d in out["destinations"]], [("203.0.113.7", 443)])

    def test_canary_reports_alone_are_clean(self):
        self.read([report(501, 9, self.m.canary_tag + "-1", process="Python")], {})
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["destinations"], out["unnamed"]), ("clean", [], []))

    def test_another_runs_reports_are_not_counted(self):
        self.read([report(502, 443, "vg-egress-20261023T230000Z-7654321-fedcba")], {502: ["203.0.113.8"]})
        self.assertEqual(self.m.judge()["verdict"], "clean")

    def test_duplicates_count_and_unnamed_is_never_clean(self):
        self.read([report(503, 443, self.m.tag), report(503, 443, self.m.tag, dupes=4)], {})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean")
        self.assertEqual(out["unnamed"], [{"process": "node", "port": 443, "reports": 5, "pids": [503],
                                           "name_error": None, "this_machine": []}])
        self.assertIn("node port 443 (5 reports): closed before it could be read", out["why"])

    def test_a_connection_lsof_failed_to_name_is_not_said_to_have_closed(self):
        # lsof is faked at subprocess.run, so _read names each report through the real _name: pid 600's
        # connection had closed (lsof exits 1 saying nothing), pid 601's lsof failed, and pid 602's
        # lsof timed out. One cause must never be reported as the other (L11, #1633).
        def lsof(cmd, **kw):
            pid = cmd[cmd.index("-p") + 1]
            if pid == "602":
                raise egress.subprocess.TimeoutExpired(cmd, 10)
            if pid == "601":
                return egress.subprocess.CompletedProcess(cmd, 2, "", "lsof: illegal option")
            return egress.subprocess.CompletedProcess(cmd, 1, "", "")

        self.m.proc = FakeStream([report(600, 443, self.m.tag), report(601, 443, self.m.tag),
                                  report(602, 80, self.m.tag, process="curl")])
        with mock.patch.object(egress.subprocess, "run", side_effect=lsof):
            self.m._read()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        by_pid = {u["pids"][0]: u for u in out["unnamed"]}
        self.assertEqual(sorted(by_pid), [600, 601, 602], out["unnamed"])
        self.assertIsNone(by_pid[600]["name_error"])
        self.assertEqual(by_pid[601]["name_error"], "lsof exited 2 reading pid 601: lsof: illegal option")
        self.assertIn("could not read the sockets of pid 602", by_pid[602]["name_error"])
        self.assertIn("node port 443 (1 report): closed before it could be read", out["why"])
        self.assertIn("node port 443 (1 report): lsof could not read it: lsof exited 2 reading pid 601:"
                      " lsof: illegal option", out["why"])
        self.assertIn("curl port 80 (1 report): lsof could not read it: lsof could not read the sockets of"
                      " pid 602", out["why"])
        self.assertEqual(out["why"].count("closed before"), 1, out["why"])

    def test_an_allowed_address_is_clean_and_says_which_host(self):
        self.m.allow = list(v.EGRESS_LOCAL_HOSTS) + ["203.0.113.9"]
        self.read([report(504, 5432, self.m.tag)], {504: ["203.0.113.9"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["destinations"][0]["allowed_as"], "203.0.113.9")

    def test_lsof_output_is_read_for_the_reported_port_only(self):
        out = ("p77\nf5\nn192.168.4.2:50000->203.0.113.1:443\nf6\nn127.0.0.1:50001->127.0.0.1:443\n"
               "f7\nn[2600::1]:50002->[2001:db8::5]:443\nf8\nn192.168.4.2:50003->203.0.113.2:80\n")
        self.assertEqual(egress.remote_addresses(out, 443), {"203.0.113.1", "2001:db8::5"})

    def test_a_monitor_that_never_started_finishes_unmeasured(self):
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured")
        self.assertIn("before the egress monitor had proved", out["why"])

    def a_reader_that_dies_after_a_whole_round(self, dies_on, names):
        """Read a stream that holds every line of a round of canaries and then this run's reports for
        pids 760 and 761, with the record refusing to take the report for pid `dies_on`: the reader
        stops there, and every line after it is never read. Returns that round's messages."""
        want = fire_rounds(self.m, 1)[0]
        real_event = self.m._event

        def full_disk(obj):
            if dies_on is not None and obj.get("pid") == dies_on:
                raise OSError(28, "No space left on device")
            return real_event(obj)

        self.m.proc = FakeStream([report(750, 9, want[0], process="Python"),
                                  report(751, 443, want[1], process="Python"),
                                  refusal(752, want[2], process="Python"),
                                  report(760, 5432, self.m.tag), report(761, 443, self.m.tag)])
        with mock.patch.object(self.m, "_event", side_effect=full_disk), \
                mock.patch.object(self.m, "_name", side_effect=lambda pid, port: (names[pid], None, [])):
            self.m._read()
        self.assertEqual(self.m.canaries_seen, set(want))  # the round was whole before the reader died
        return want

    def test_a_reader_that_dies_after_the_end_round_is_whole_never_reads_clean(self):
        # The reader stops on a line it cannot write into the record once every line of the round has
        # arrived. The line it stopped on was a connection to an allowed host; the one after it, off
        # this machine, is never read. So the reports that are in the record prove nothing.
        self.m.allow.append("203.0.113.9")
        self.a_reader_that_dies_after_a_whole_round(760, {760: ["203.0.113.9"], 761: ["203.0.113.7"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("the reader of the report stream stopped on an error", out["why"])
        self.assertIn("No space left on device", out["why"])
        self.assertIn("cannot be trusted", out["why"])
        self.assertIsNone(out["measured_to"])
        self.assertNotIn("203.0.113.7", json.dumps(out))  # the line the reader never reached

    def test_finish_reads_unmeasured_when_the_reader_died_after_the_end_round(self):
        # The same through finish, as a supervisor asks: the end round is whole, so only the
        # reader's own error can say the record is short.
        self.m.allow.append("203.0.113.9")
        self.a_reader_that_dies_after_a_whole_round(760, {760: ["203.0.113.9"], 761: ["203.0.113.7"]})
        self.m.started_at = v.utc_now()
        with mock.patch.object(self.m, "_last_beat"), mock.patch.object(self.m, "_canary_seen", return_value=True):
            out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("No space left on device", out["why"])

    def test_a_connection_seen_before_the_reader_died_is_still_not_clean_and_the_error_is_said(self):
        # What was seen is never downgraded by what was not: the report the reader stopped on is a
        # connection off this machine, and it is in the verdict with the reader's error beside it.
        self.a_reader_that_dies_after_a_whole_round(761, {760: ["203.0.113.7"], 761: ["203.0.113.8"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.7 port 5432", out["why"])
        self.assertIn("there may have been more", out["why"])
        self.assertIn("the reader of the report stream stopped on an error", out["why"])
        self.assertIn("No space left on device", out["why"])

    def test_a_reader_that_ended_without_an_error_changes_no_verdict(self):
        # The control: the same stream read to its end, with every line written into the record.
        self.m.allow.append("203.0.113.9")
        self.a_reader_that_dies_after_a_whole_round(None, {760: ["203.0.113.9"], 761: ["203.0.113.9"]})
        self.assertIsNone(self.m.reader_error)
        self.assertEqual(self.m.judge()["verdict"], "clean")

    def test_a_reader_still_running_with_no_error_changes_no_verdict(self):
        # Only a reader that stopped on an error makes the record short; one still running when the
        # verdict is made, with every report of the end round arrived, is judged on what arrived.
        self.m.allow.append("203.0.113.9")
        self.a_reader_that_dies_after_a_whole_round(None, {760: ["203.0.113.9"], 761: ["203.0.113.9"]})
        held = threading.Event()
        self.m.thread = threading.Thread(target=held.wait, daemon=True)
        self.m.thread.start()
        self.addCleanup(self.m.thread.join)
        self.addCleanup(held.set)
        self.assertEqual(self.m.judge()["verdict"], "clean")


def fired(m, n):
    """The monitor's own record of n test connections it had its beat program make, none reported yet."""
    m.beats = [{"beat": i, "port": 20000 + i, "at": "2026-11-24T23:00:%02dZ" % i, "t": 0.0, "seen": False}
               for i in range(1, n + 1)]


def beat_report(m, i):
    """The kernel's line for test connection i, in the format measured on 2026-11-24: the process is
    named for the beat program's file, the port names the connection, the tag is the beats' own."""
    return report(4242, 20000 + i, m.tag + "-beat", process="egress-beat")


def fire_rounds(m, n):
    """Have the monitor fire n rounds of canaries through its own _fire_canary, with a working sandbox
    stood in for, and return each round's messages: what the report stream must show for it."""
    with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
        return [m._fire_canary() for _ in range(n)]


def canary_lines(messages):
    """The kernel's line for each canary message: a refusal for the one the sandbox must refuse, a
    report for the others."""
    return [refusal(900 + i, msg, process="Python") if msg.endswith("-refused")
            else report(900 + i, 443 if msg.endswith("-drive") else 9, msg, process="Python")
            for i, msg in enumerate(messages)]


def reporting_mac(m):
    """A monitor on a Mac that reports everything it is asked to: its one test connection was made
    and reported. For the cases whose rule is about something else; WithheldReports covers the Mac
    that does not."""
    fired(m, 1)
    m.beats[0]["seen"] = True
    return m


def held(address, pid=900, process="keeper", port=443, protocol="tcp"):
    """One open internet socket as the listing taken at setup's end gives it (egress.open_sockets)."""
    return {"pid": pid, "process": process, "protocol": protocol, "address": address, "port": port}


def lsof_answers(by_pid):
    """A subprocess.run for lsof: each pid's open sockets as `lsof -F n` prints them, written here by
    hand, or exit 1 saying nothing for a pid that holds none (its connection had closed)."""
    def run(cmd, **kw):
        sockets = by_pid.get(int(cmd[cmd.index("-p") + 1]))
        if not sockets:
            return egress.subprocess.CompletedProcess(cmd, 1, "", "")
        out = "p1\n" + "".join("f%d\nn%s\n" % (3 + i, s) for i, s in enumerate(sockets))
        return egress.subprocess.CompletedProcess(cmd, 0, out, "")
    return run


class ConnectionsToThisMachine(unittest.TestCase):
    """A report for which lsof showed only a connection to this machine itself (#3700).

    A profile whose last rules are the refusal's two lines makes macOS 27.2 report a TCP connection
    to 127.0.0.1 or ::1, where macOS 26.6.2 writes nothing. The last line of the profile of drive
    calls prevents that report, and a Mac that writes one all the same is never excused. The report
    names a process and a port and never an address, for a connection to this machine too, so the
    monitor cannot tell it from a report for a connection off this machine that had already closed
    while the process held another one, to this machine, on the same port. So it stays unnamed and
    not clean, and the record says what lsof saw. A connection that had closed before lsof could
    read it keeps its own words. The same rule against a real sandbox is DriveTests in
    test_run_session_egress_drive.py."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = reporting_mac(egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30))

    def tearDown(self):
        self.tmp.cleanup()

    def read(self, lines, sockets):
        """Read a report stream through the real _name, with lsof's answers written by hand."""
        self.m.proc = FakeStream(lines)
        with mock.patch.object(egress.subprocess, "run", side_effect=lsof_answers(sockets)):
            self.m._read()

    def reports(self):
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            return [e for e in map(json.loads, f) if e.get("event") == "report"]

    def test_only_a_connection_to_this_machine_seen_is_kept_apart_and_is_not_clean(self):
        # What the work MacBook saw: the helper browser loading the test's own page, with the
        # connection held open long enough for lsof to read it.
        self.read([report(800, 59176, self.m.tag, process="chrome-headless-shell")],
                  {800: ["127.0.0.1:59572->127.0.0.1:59176"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual(out["destinations"], [])
        self.assertEqual(out["unnamed"], [{"process": "chrome-headless-shell", "port": 59176, "reports": 1,
                                           "pids": [800], "name_error": None, "this_machine": ["127.0.0.1"]}])
        self.assertIn("chrome-headless-shell port 59176 (1 report): the only connection the process held on that"
                      " port was to this machine (127.0.0.1)", out["why"])
        self.assertIn("does not say which connection", out["why"])
        self.assertNotIn("closed before it could be read", out["why"])
        self.assertEqual([(e["addresses"], e["this_machine"]) for e in self.reports()], [([], ["127.0.0.1"])])

    def test_the_same_over_ipv6(self):
        self.read([report(801, 59176, self.m.tag, process="chrome-headless-shell")],
                  {801: ["[::1]:59572->[::1]:59176"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(u["port"], u["this_machine"]) for u in out["unnamed"]], [(59176, ["::1"])])
        self.assertIn("was to this machine (::1)", out["why"])

    def test_a_connection_that_closed_before_it_could_be_read_reads_as_it_always_did(self):
        self.read([report(802, 443, self.m.tag)], {})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual(out["unnamed"], [{"process": "node", "port": 443, "reports": 1, "pids": [802],
                                           "name_error": None, "this_machine": []}])
        self.assertIn("node port 443 (1 report): closed before it could be read", out["why"])
        self.assertNotIn("to this machine (", out["why"])
        self.assertNotIn("this_machine", self.reports()[0])

    def test_the_two_are_never_one_entry(self):
        # The same program and the same port: one process was read holding a connection to this
        # machine, the other holding nothing. Neither is clean, and neither is told as the other.
        self.read([report(803, 443, self.m.tag), report(804, 443, self.m.tag)],
                  {803: ["127.0.0.1:50001->127.0.0.1:443"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual(sorted((u["pids"], u["this_machine"]) for u in out["unnamed"]),
                         [([803], ["127.0.0.1"]), ([804], [])])
        self.assertEqual(out["why"].count("closed before it could be read"), 1, out["why"])
        self.assertEqual(out["why"].count("was to this machine"), 1, out["why"])

    def test_a_process_holding_both_is_judged_by_the_address_off_this_machine(self):
        # A connection to this machine beside it excuses nothing: the outside address on that port
        # is named and judged as it always was.
        self.read([report(805, 443, self.m.tag)],
                  {805: ["127.0.0.1:50001->127.0.0.1:443", "192.168.4.2:50002->203.0.113.7:443"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(d["address"], d["port"], d["allowed"]) for d in out["destinations"]],
                         [("203.0.113.7", 443, False)])
        self.assertEqual(out["unnamed"], [])
        self.assertIn("203.0.113.7 port 443", out["why"])
        self.assertEqual([(e["addresses"], e["this_machine"]) for e in self.reports()],
                         [(["203.0.113.7"], ["127.0.0.1"])])

    def test_no_report_with_a_connection_to_this_machine_seen_ever_reads_clean(self):
        # Every shape of "the process held a connection to this machine on that port": alone, twice,
        # over both address families, and collapsed by the kernel into a count.
        for n, (sockets, dupes) in enumerate([
                (["127.0.0.1:50001->127.0.0.1:8080"], None),
                (["127.0.0.1:50001->127.0.0.1:8080", "127.0.0.1:50002->127.0.0.1:8080"], None),
                (["127.0.0.1:50001->127.0.0.1:8080", "[::1]:50002->[::1]:8080"], None),
                (["127.0.0.1:50001->127.0.0.1:8080"], 6)]):
            with self.subTest(sockets=sockets, dupes=dupes):
                m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID,
                                                 list(v.EGRESS_LOCAL_HOSTS), 30))
                m.proc = FakeStream([report(810 + n, 8080, m.tag, dupes=dupes)])
                with mock.patch.object(egress.subprocess, "run", side_effect=lsof_answers({810 + n: sockets})):
                    m._read()
                out = m.judge()
                self.assertEqual(out["verdict"], "not-clean", out)
                self.assertEqual([u["reports"] for u in out["unnamed"]], [dupes or 1])
                self.assertTrue(out["unnamed"][0]["this_machine"], out)

    def test_an_address_that_only_looks_local_is_an_address_off_this_machine(self):
        # A LAN address, a link local one, the unspecified address and a name: none is this machine,
        # each is named as a destination and judged against the allowed hosts.
        for n, (remote, named) in enumerate([
                ("192.168.1.20:8080", "192.168.1.20"), ("10.0.0.5:8080", "10.0.0.5"),
                ("169.254.10.1:8080", "169.254.10.1"), ("0.0.0.0:8080", "0.0.0.0"),
                ("localhost:8080", "localhost"), ("127.0.0.1.example.com:8080", "127.0.0.1.example.com"),
                ("[::]:8080", "::"), ("[fe80::1%en0]:8080", "fe80::1"), ("[fd00::1]:8080", "fd00::1")]):
            with self.subTest(remote=remote):
                lsof = "p1\nf3\nn192.168.4.2:50000->%s\n" % remote
                self.assertEqual(egress.this_machine_addresses(lsof, 8080), set())
                self.assertEqual(egress.remote_addresses(lsof, 8080), {named})
                m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID,
                                                 list(v.EGRESS_LOCAL_HOSTS), 30))
                m.proc = FakeStream([report(820 + n, 8080, m.tag)])
                with mock.patch.object(egress.subprocess, "run",
                                       side_effect=lsof_answers({820 + n: ["192.168.4.2:50000->" + remote]})):
                    m._read()
                out = m.judge()
                self.assertEqual(out["verdict"], "not-clean", out)
                self.assertEqual([(d["address"], d["allowed"]) for d in out["destinations"]], [(named, False)])
                self.assertEqual(out["unnamed"], [])

    def test_a_connection_to_this_machine_on_another_port_is_not_seen_for_this_one(self):
        self.read([report(830, 443, self.m.tag)], {830: ["127.0.0.1:50001->127.0.0.1:3000"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(u["port"], u["this_machine"]) for u in out["unnamed"]], [(443, [])])
        self.assertIn("node port 443 (1 report): closed before it could be read", out["why"])

    def test_lsof_output_is_read_for_this_machine_on_the_reported_port_only(self):
        out = ("p77\nf5\nn192.168.4.2:50000->203.0.113.1:443\nf6\nn127.0.0.1:50001->127.0.0.1:443\n"
               "f7\nn[::1]:50002->[::1]:443\nf8\nn127.0.0.1:50003->127.0.0.1:80\nf9\nn127.0.0.1:50004->127.9.9.9:443\n"
               "f10\nn*:443\nf11\nn127.0.0.1:443\n")
        self.assertEqual(egress.this_machine_addresses(out, 443), {"127.0.0.1", "::1", "127.9.9.9"})
        self.assertEqual(egress.this_machine_addresses(out, 80), {"127.0.0.1"})
        self.assertEqual(egress.this_machine_addresses(out, 8080), set())
        self.assertEqual(egress.remote_addresses(out, 443), {"203.0.113.1"})

    def test_a_failure_to_read_says_nothing_about_this_machine(self):
        def lsof(cmd, **kw):
            return egress.subprocess.CompletedProcess(cmd, 2, "p1\nf3\nn127.0.0.1:5->127.0.0.1:443\n",
                                                      "lsof: illegal option")
        self.m.proc = FakeStream([report(840, 443, self.m.tag)])
        with mock.patch.object(egress.subprocess, "run", side_effect=lsof):
            self.m._read()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(u["name_error"], u["this_machine"]) for u in out["unnamed"]],
                         [("lsof exited 2 reading pid 840: lsof: illegal option", [])])
        self.assertIn("lsof could not read it", out["why"])


REGISTRY = "203.0.113.9"  # the one host setup may reach in these tests, and the app may not
API = "203.0.113.50"  # the one host the app may reach, and setup may not


class OpenSockets(unittest.TestCase):
    """The listing of open internet sockets taken at setup's end (claude-config#5343): every TCP
    socket with a remote end in any state but LISTEN, and every UDP socket with one, of every
    process `lsof` can read, and a listing that cannot be trusted is no listing."""

    LISTING = "\n".join([
        "p100", "cnode", "f3", "PTCP", "n10.0.0.5:50001->203.0.113.9:443", "TST=ESTABLISHED", "TQR=0", "TQS=0",
        "f4", "PTCP", "n*:8080", "TST=LISTEN",
        "f5", "PTCP", "n10.0.0.5:50002->203.0.113.9:9", "TST=SYN_SENT",
        "f6", "PUDP", "n10.0.0.5:50003->203.0.113.10:53",
        "f7", "PUDP", "n*:5353",
        "f8", "PTCP", "n10.0.0.5:50004->198.51.100.7:443", "TST=CLOSED",
        "p200", "ccurl", "f3", "PTCP", "n[2001:db8::5]:50005->[2001:db8::9]:443", "TST=ESTABLISHED",
        "f4", "PTCP", "n[fe80::1%en0]:50006->[fe80::2%en0]:443", "TST=CLOSE_WAIT",
        "f5", "PTCP", "n[::ffff:10.0.0.5]:50007->[::ffff:203.0.113.9]:8443", "TST=ESTABLISHED",
        "f6", "PICMP", "n*:*"]) + "\n"

    def ran(self, returncode=0, stdout="", stderr=""):
        return lambda *a, **kw: subprocess.CompletedProcess(a, returncode, stdout, stderr)

    def test_every_socket_with_a_remote_end_is_listed_and_a_listening_or_unconnected_one_is_not(self):
        got = egress.open_sockets(run=self.ran(stdout=self.LISTING))
        self.assertEqual([(g["pid"], g["process"], g["protocol"], g["address"], g["port"]) for g in got], [
            (100, "node", "tcp", "203.0.113.9", 443), (100, "node", "tcp", "203.0.113.9", 9),
            (100, "node", "udp", "203.0.113.10", 53), (100, "node", "tcp", "198.51.100.7", 443),
            (200, "curl", "tcp", "2001:db8::9", 443), (200, "curl", "tcp", "fe80::2", 443),
            (200, "curl", "tcp", "203.0.113.9", 8443)])

    def test_lsof_is_asked_for_every_process_it_can_read_with_numbers_for_hosts_and_ports(self):
        asked = []

        def run(argv, **kw):
            asked.append((argv, kw.get("timeout")))
            return subprocess.CompletedProcess(argv, 0, "", "")
        egress.open_sockets(run=run)
        self.assertEqual(asked, [([egress.LSOF, "-n", "-P", "-i", "-F", "pcPnT"], egress.OPEN_SOCKETS_MAX_S)])

    def test_no_internet_socket_at_all_is_an_answer(self):
        self.assertEqual(egress.open_sockets(run=self.ran(returncode=1)), [])

    def test_a_listing_that_could_not_be_trusted_is_no_listing(self):
        def timed_out(argv, **kw):
            raise subprocess.TimeoutExpired(argv, kw["timeout"])

        def missing(argv, **kw):
            raise OSError("no such file")
        for run, why in ((timed_out, "timed out"), (missing, "no such file"),
                         (self.ran(returncode=2, stderr="lsof: bad option"), "lsof exited 2"),
                         (self.ran(returncode=1, stderr="lsof: no pwd entry"), "lsof exited 1"),
                         (self.ran(stdout="p100\ncnode\nf3\nPTCP\nn10.0.0.5:1->somewhere:443\nTST=ESTABLISHED\n"),
                          "somewhere"),
                         (self.ran(stdout="p100\ncnode\nf3\nPTCP\nn10.0.0.5:1->203.0.113.9:https\n"), "https"),
                         (self.ran(stdout="f3\nPTCP\nn10.0.0.5:1->203.0.113.9:443\n"), "before any process")):
            with self.subTest(why=why):
                with self.assertRaises(egress.Unavailable) as raised:
                    egress.open_sockets(run=run)
                self.assertIn(why, str(raised.exception))


class SetupStep(unittest.TestCase):
    """The project's setup command (claude-config#5343): it runs to its end before serve, under a
    profile tagged apart, and what it reaches is judged against egress.setup_allow, never against
    the app's egress.allow. The app is judged against egress.allow alone, as it was. The same rules
    against a real sandbox are SetupTests in test_run_session_setup.py."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.now = [1000.0]
        self.m = self.monitor(setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY])

    def monitor(self, **kw):
        m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID, list(v.EGRESS_LOCAL_HOSTS) + [API],
                                         30, **kw))
        m.clock = lambda: self.now[0]
        return m

    def read(self, lines, names, m=None):
        m = m or self.m
        m.proc = FakeStream(lines)
        with mock.patch.object(m, "_name", side_effect=lambda pid, port: (names.get(pid, []), None, [])):
            m._read()

    def set_up(self, lines=(), names=None, failure=None, m=None, still_open=()):
        """Setup runs from 1000 to 1010, and the stream's lines are read once it has ended.

        `still_open` stands in for the listing of open internet sockets taken at setup's end
        (egress.open_sockets): none, unless given, or an exception for a listing that failed."""
        m = m or self.m
        m.open_sockets = self.listing(still_open)
        m.setup_started(300)
        self.now[0] = 1010.0
        m.setup_ended(failure)
        self.read(list(lines), names or {}, m)
        return m

    def listing(self, still_open):
        def take():
            if isinstance(still_open, Exception):
                raise still_open
            return list(still_open)
        return take

    def both(self):
        """A monitor of a project whose setup may reach the registry and the app's own host."""
        return self.monitor(setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY, API])

    def placed(self, out):
        return [(d["address"], d["allowed"], d["by"], d["when"]) for d in out["destinations"]]

    # What decides setup's excuse: no connection to a host on setup's list alone may be open, held
    # by any process, when setup has ended and serve is about to start.

    def test_a_host_on_setups_list_alone_that_a_process_still_holds_a_connection_to_is_not_excused(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [REGISTRY]},
                          still_open=[held(REGISTRY, pid=900, process="keeper")]).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(REGISTRY, False, "setup", "open")]), out)
        holder = {"process": "keeper", "pid": 900, "port": 443, "protocol": "tcp"}
        self.assertEqual(out["destinations"][0]["held_by"], [holder])
        self.assertEqual(out["setup"]["open_connections"],
                         {"state": "taken", "why": None, "sockets": 1, "held": [dict(holder, address=REGISTRY)]})
        self.assertIn("still open when setup had ended", out["why"])
        self.assertIn("%s port 443 (node, 1 report), held by keeper (pid 900)" % REGISTRY, out["why"])
        self.assertNotIn("setup reached hosts outside egress.setup_allow", out["why"])

    def test_the_holder_is_whoever_holds_it_and_need_be_nothing_setup_started(self):
        # The report is of setup's own process, 300, and the socket is another program's.
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [REGISTRY]},
                          still_open=[held(REGISTRY, pid=77, process="some-other-program", port=8443, protocol="udp")]
                          ).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(REGISTRY, False, "setup", "open")]), out)
        self.assertIn("held by some-other-program (pid 77)", out["why"])

    def test_one_host_still_held_takes_setups_excuse_from_that_host_and_leaves_it_for_another(self):
        other = "203.0.113.10"
        m = self.monitor(setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY, other])
        out = self.set_up([report(300, 443, m.setup_tag, at=1005.0), report(301, 443, m.setup_tag, at=1006.0)],
                          {300: [REGISTRY], 301: [other]}, m=m, still_open=[held(REGISTRY)]).judge()
        self.assertEqual((out["verdict"], self.placed(out)),
                         ("not-clean", [(other, True, "setup", "during"), (REGISTRY, False, "setup", "open")]), out)

    def test_a_connection_still_open_to_a_host_on_both_lists_withdraws_nothing(self):
        m = self.both()
        out = self.set_up([report(300, 443, m.setup_tag, at=1005.0)], {300: [API]}, m=m,
                          still_open=[held(API)]).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("clean", [(API, True, "setup", "during")]), out)
        self.assertEqual((out["setup"]["open_connections"]["sockets"], out["setup"]["open_connections"]["held"]), (1, []))

    def test_a_connection_still_open_to_a_host_that_is_not_setups_withdraws_nothing(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [REGISTRY]},
                          still_open=[held(API), held("198.51.100.7"), held("example.invalid")]).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("clean", [(REGISTRY, True, "setup", "during")]), out)

    def test_a_listing_that_failed_excuses_nothing_of_setup_and_says_why(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [REGISTRY]},
                          still_open=egress.Unavailable("lsof did not answer within 10s")).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(REGISTRY, False, "setup", "unchecked")]), out)
        self.assertIn("lsof did not answer within 10s", out["why"])
        self.assertIn("setup reached hosts that are not on both egress.setup_allow and egress.allow", out["why"])
        self.assertEqual(out["setup"]["open_connections"],
                         {"state": "failed", "why": "lsof did not answer within 10s", "sockets": None, "held": []})

    def test_a_listing_that_failed_in_a_way_nobody_named_excuses_nothing_either(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [REGISTRY]},
                          still_open=RuntimeError("boom")).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(REGISTRY, False, "setup", "unchecked")]), out)
        self.assertIn("RuntimeError: boom", out["why"])

    def test_with_no_listing_a_host_the_app_may_reach_and_setup_may_not_is_still_not_clean(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [API]},
                          still_open=egress.Unavailable("lsof could not be run")).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(API, False, "setup", "unchecked")]), out)

    def test_with_no_listing_a_host_on_both_lists_is_excused_and_the_record_says_there_was_none(self):
        m = self.both()
        out = self.set_up([report(300, 443, m.setup_tag, at=1005.0)], {300: [API]}, m=m,
                          still_open=egress.Unavailable("lsof could not be run")).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("clean", [(API, True, "setup", "unchecked")]), out)
        self.assertIn("lsof could not be run", out["why"])

    def test_the_listing_is_taken_once_after_the_moment_of_setups_end_and_before_serve_can_start(self):
        m, said = self.m, []
        written = m._event
        m._event = lambda obj: (said.append(obj["event"]), written(obj))[1]
        m.open_sockets = lambda: said.append("listing taken") or []
        m.setup_started(300)
        self.now[0] = 1010.0
        m.setup_ended()
        self.assertEqual(said, ["setup-ended", "listing taken", "setup-open-connections"])

    def test_a_listing_whose_line_could_not_be_written_to_the_log_excuses_nothing_of_setup(self):
        # The listing itself was taken and held nothing, and only its own line fails to be written.
        m = self.m
        written = m._event

        def event(obj):
            if obj["event"] == "setup-open-connections":
                raise OSError("disk full")
            return written(obj)
        m._event = event
        out = self.set_up([report(300, 443, m.setup_tag, at=1005.0)], {300: [REGISTRY]}).judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(REGISTRY, False, "setup", "unchecked")]), out)
        self.assertEqual(out["setup"]["open_connections"]["state"], "failed", out)
        self.assertIn("could not be written to egress.jsonl: OSError: disk full", out["why"])
        self.assertEqual((out["setup"]["state"], out["setup"]["why"]), ("ended", None), out)

    def test_the_log_says_what_the_listing_held_and_names_no_address_that_is_not_setups_alone(self):
        m = self.set_up(still_open=[held(REGISTRY, pid=900), held("198.51.100.7", pid=901), held(API, pid=902)])
        with open(egress.shown(m.rdir, "egress.jsonl")) as f:
            text = f.read()
        (taken,) = [e for e in map(json.loads, text.splitlines()) if e.get("event") == "setup-open-connections"]
        self.assertEqual((taken["state"], taken["sockets"], taken["why"]), ("taken", 3, None))
        self.assertEqual(taken["held"], [{"process": "keeper", "pid": 900, "port": 443, "protocol": "tcp",
                                          "address": REGISTRY}])
        self.assertNotIn("198.51.100.7", text)

    def test_what_setup_reached_on_its_own_list_is_clean_and_the_record_says_it_was_setup(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [REGISTRY]}).judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["setup"]["open_connections"], {"state": "taken", "why": None, "sockets": 0, "held": []})
        self.assertEqual([(d["address"], d["port"], d["allowed"], d["by"], d["when"]) for d in out["destinations"]],
                         [(REGISTRY, 443, True, "setup", "during")])
        self.assertIn("%s port 443 (%s, by setup)" % (REGISTRY, REGISTRY), out["why"])
        self.assertEqual((out["setup"]["state"], out["setup"]["why"]), ("ended", None))
        self.assertEqual(out["setup"]["allowed_hosts"], list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY])
        self.assertEqual(out["allowed_hosts"], list(v.EGRESS_LOCAL_HOSTS) + [API])

    def test_the_moment_setup_ended_is_in_the_monitors_own_log(self):
        m = self.set_up()
        with open(egress.shown(m.rdir, "egress.jsonl")) as f:
            ended = [e for e in map(json.loads, f) if e.get("event") == "setup-ended"]
        self.assertEqual([(e["pid"], e["t"], e["failure"]) for e in ended], [(300, 1010.0, None)])

    def beating(self, reported):
        """A monitor whose beat program runs: each test connection asked for is recorded, and is
        reported at once where `reported`."""
        m = self.m
        m.beat_proc = object()

        def beat_now():
            m.beats.append({"beat": len(m.beats) + 1, "port": 20000, "at": "", "t": 0.0, "seen": reported})
        return m, mock.patch.object(m, "beat_now", side_effect=beat_now)

    def test_setups_end_is_taken_once_a_test_connection_made_after_setup_was_reported(self):
        m, beat = self.beating(reported=True)
        m.setup_started(300)
        with beat as asked:
            m.setup_ended()
        self.assertEqual(asked.call_count, 1)
        with open(egress.shown(m.rdir, "egress.jsonl")) as f:
            ended = [e for e in map(json.loads, f) if e.get("event") == "setup-ended"]
        self.assertEqual([e["settled"] for e in ended], ["a test connection made after setup was reported"])

    def test_setups_end_waits_no_longer_than_its_limit_for_a_report_that_never_comes(self):
        m, beat = self.beating(reported=False)
        m.setup_started(300)
        with beat, mock.patch.object(egress, "SETUP_SETTLE_S", 0.05):
            m.setup_ended()
        with open(egress.shown(m.rdir, "egress.jsonl")) as f:
            ended = [e for e in map(json.loads, f) if e.get("event") == "setup-ended"]
        self.assertEqual([e["settled"] for e in ended],
                         ["a test connection made after setup was not reported within 0.05s"])
        self.assertEqual(m.setup["failure"], None)

    def test_a_setup_whose_end_could_not_be_written_to_the_log_is_not_read_as_one_that_ended_well(self):
        self.m.setup_started(300)
        with mock.patch.object(self.m, "_event", side_effect=OSError("disk full")):
            self.m.setup_ended()
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["setup"]["state"]), ("unmeasured", "failed"), out)
        self.assertIn("disk full", out["why"])

    def test_a_setup_whose_end_alone_could_not_be_written_never_reads_clean_beside_a_whole_listing(self):
        # Setup reached only its own host and the listing was taken, held nothing and was written:
        # the line for setup's end is all that is missing.
        m = self.m
        written = m._event

        def event(obj):
            if obj["event"] == "setup-ended":
                raise OSError("disk full")
            return written(obj)
        m._event = event
        out = self.set_up([report(300, 443, m.setup_tag, at=1005.0)], {300: [REGISTRY]}).judge()
        self.assertEqual((out["verdict"], out["setup"]["state"]), ("unmeasured", "failed"), out)
        self.assertEqual(out["setup"]["open_connections"]["state"], "taken", out)
        self.assertIn("its end could not be written to egress.jsonl: OSError: disk full", out["why"])

    def test_the_app_reaching_the_host_setup_may_reach_is_not_clean_beside_a_setup_that_reached_it(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0), report(400, 443, self.m.tag, at=1020.0)],
                          {300: [REGISTRY], 400: [REGISTRY]}).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("serve or the drive helper reached hosts outside egress.allow: %s port 443" % REGISTRY, out["why"])
        self.assertNotIn("setup reached hosts outside", out["why"])
        self.assertEqual(sorted((d["address"], d["allowed"], d.get("by")) for d in out["destinations"]),
                         [(REGISTRY, False, None), (REGISTRY, True, "setup")])

    def test_the_app_is_judged_as_it_was_whether_or_not_the_project_sets_up(self):
        # One stream of the app's own reports, read by a monitor with a setup that ended and by one
        # of a project with none: the same verdict, the same destinations and the same words.
        lines = [report(400, 443, self.m.tag, at=1020.0), report(401, 443, self.m.tag, at=1021.0)]
        names = {400: [REGISTRY], 401: [API]}
        with_setup = self.set_up(lines, names).judge()
        plain = self.monitor()
        self.read(lines, names, plain)
        without = plain.judge()
        self.assertNotIn("setup", without)
        for key in ("verdict", "why", "destinations", "unnamed", "refused", "allowed_hosts"):
            self.assertEqual(with_setup[key], without[key], key)
        self.assertEqual(without["verdict"], "not-clean", without)

    def test_setup_reaching_a_host_outside_its_list_is_not_clean_and_the_record_says_it_was_setup(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: ["192.0.2.77"]}).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("setup reached hosts outside egress.setup_allow: 192.0.2.77 port 443", out["why"])
        self.assertNotIn("serve or the drive helper reached", out["why"])
        self.assertEqual([(d["address"], d["allowed"], d["by"], d["when"]) for d in out["destinations"]],
                         [("192.0.2.77", False, "setup", "during")])

    def test_the_apps_list_excuses_nothing_setup_reached(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: [API]}).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("setup reached hosts outside egress.setup_allow: %s port 443" % API, out["why"])

    def test_a_process_setup_left_running_is_judged_as_the_app_is_once_setup_has_ended(self):
        # The registry is on setup's list alone, so a connection to it after setup ended is the
        # app's to answer for, whatever profile the process that made it runs under.
        out = self.set_up([report(301, 443, self.m.setup_tag, at=1010.5)], {301: [REGISTRY]}).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("after setup had ended", out["why"])
        self.assertEqual([(d["allowed"], d["by"], d["when"]) for d in out["destinations"]], [(False, "setup", "after")])
        allowed = self.set_up([report(301, 443, self.m.setup_tag, at=1010.5)], {301: [API]}, m=self.monitor(
            setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY])).judge()
        self.assertEqual(allowed["verdict"], "clean", allowed)
        self.assertEqual([(d["allowed"], d["when"]) for d in allowed["destinations"]], [(True, "after")])

    def placed_with_the_wall_clock(self, ahead, at):
        self.now[0] = 1000.0
        m = self.monitor(setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY])
        m.clock = lambda: self.now[0] + ahead
        with mock.patch.dict(os.environ, {"OS_CLOCK_NOW": "1010.0"}):
            out = self.set_up([report(300, 443, m.setup_tag, at=at)], {300: [REGISTRY]}, m=m).judge()
        return [(d["by"], d["when"]) for d in out["destinations"]]

    def test_a_report_stamped_while_setup_ran_is_setups_whatever_the_wall_clock_reads(self):
        for words, ahead in WALL_CLOCKS:
            with self.subTest(wall_clock=words):
                self.assertEqual(self.placed_with_the_wall_clock(ahead, 1005.0), [("setup", "during")])

    def test_a_report_stamped_after_setup_ended_is_the_apps_whatever_the_wall_clock_reads(self):
        for words, ahead in WALL_CLOCKS:
            with self.subTest(wall_clock=words):
                self.assertEqual(self.placed_with_the_wall_clock(ahead, 1012.5), [("setup", "after")])

    def test_a_report_is_given_no_time_and_is_never_clean_where_the_systems_clock_cannot_be_read(self):
        self.now[0] = 1000.0
        m = self.monitor(setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY])
        with mock.patch.dict(os.environ, {"OS_CLOCK_NOW": "not a time"}):
            out = self.set_up([report(300, 443, m.setup_tag, at=1005.0)], {300: [REGISTRY]}, m=m).judge()
        self.assertEqual([(d["by"], d["when"]) for d in out["destinations"]], [("setup", "unknown")])
        self.assertEqual(out["verdict"], "not-clean", out)

    def test_a_connection_made_as_setup_ended_is_still_setups(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1010.0)], {300: [REGISTRY]}).judge()
        self.assertEqual((out["verdict"], [d["when"] for d in out["destinations"]]), ("clean", ["during"]), out)

    def test_a_report_under_setups_profile_with_no_time_to_read_is_never_clean(self):
        # It cannot be told from a connection made after setup ended, so setup's list excuses
        # nothing of it, and a host the app may reach does not make the run clean either.
        out = self.set_up([report(300, 443, self.m.setup_tag)], {300: [REGISTRY]}).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(d["allowed"], d["when"]) for d in out["destinations"]], [(False, "unknown")])
        other = self.set_up([report(300, 443, self.m.setup_tag)], {300: [API]}, m=self.monitor(
            setup_allow=list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY])).judge()
        self.assertEqual(other["verdict"], "unmeasured", other)
        self.assertIn("carried no time", other["why"])
        self.assertIsNone(other["measured_to"])

    def test_a_setup_that_failed_reads_unmeasured_and_says_why(self):
        out = self.set_up(failure="it exited with 1").judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("it exited with 1", out["why"])
        self.assertEqual((out["setup"]["state"], out["setup"]["why"]), ("failed", "it exited with 1"))
        self.assertIsNone(out["measured_to"])

    def test_what_a_failed_setup_reached_outside_its_list_is_still_not_clean(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)], {300: ["192.0.2.77"]},
                          failure="it did not finish within 600s").judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("192.0.2.77", out["why"])
        self.assertIn("there may have been more: setup (commands.setup) did not run to its end", out["why"])

    def test_a_setup_that_never_ended_reads_unmeasured(self):
        self.m.setup_started(300)
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual(out["setup"]["state"], "running")
        self.assertIn("never told that it had ended", out["why"])

    def test_a_project_that_sets_up_whose_setup_was_never_run_reads_unmeasured(self):
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["setup"]["state"]), ("unmeasured", "not-run"), out)
        self.assertIn("was never run", out["why"])

    def test_a_setup_connection_whose_address_was_never_read_is_never_clean(self):
        out = self.set_up([report(300, 443, self.m.setup_tag, at=1005.0)]).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(u["process"], u["port"], u["by"], u["when"]) for u in out["unnamed"]],
                         [("node", 443, "setup", "during")])
        self.assertIn("node port 443 (1 report, under setup's profile): closed before it could be read", out["why"])

    def test_a_refusal_under_setups_tag_is_never_clean(self):
        # Setup's profile refuses nothing, so a refusal under its tag is the sandbox doing what
        # nobody chose.
        out = self.set_up([refusal(300, self.m.setup_tag, process="node", port=443)]).judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(r["process"], r["mismatch"]) for r in out["refused"]], [("node", True)])

    def test_a_report_under_setups_tag_in_a_project_with_no_setup_is_never_clean(self):
        plain = self.monitor()
        self.read([report(300, 443, plain.setup_tag, at=1005.0)], {300: [API]}, plain)
        out = plain.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("no setup", out["why"])

    def test_setups_profile_is_serves_under_a_tag_of_its_own(self):
        self.assertEqual(self.m.setup_tag, self.m.tag + "-setup")
        serve, setup = egress.profile_text(self.m.tag, "/l"), egress.profile_text(self.m.setup_tag, "/l")
        self.assertEqual(setup, serve.replace('"%s"' % self.m.tag, '"%s"' % self.m.setup_tag))
        self.assertNotEqual(setup, serve)
        for tag in (self.m.attach_tag, self.m.canary_tag, self.m.drive_tag, self.m.beat_tag, self.m.refused_tag):
            self.assertFalse(self.m.setup_tag.startswith(tag), tag)


class Refusals(unittest.TestCase):
    """The one connection the sandbox refuses (claude-config#3319): a UDP connect to port 443 off this
    machine by the helper browser a drive call starts. A refusal is written into the record, counted
    apart from a connection that left, and never hides one. The same rules against a real sandbox,
    and a real browser, are DriveTests in test_run_session_egress_drive.py."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = reporting_mac(egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30))
        # A case here that fails after a monitor really started must not leave its report stream
        # running, since nothing else ends it.
        self.addCleanup(self.m.stop_stream)
        self.refused_tag = self.m.tag + "-refused"

    def tearDown(self):
        self.tmp.cleanup()

    def read(self, lines, names=None):
        self.m.proc = FakeStream(lines)
        with mock.patch.object(self.m, "_name", side_effect=lambda pid, port: ((names or {}).get(pid, []), None, [])):
            self.m._read()

    def events(self, kind):
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            return [e for e in map(json.loads, f) if e.get("event") == kind]

    def test_a_refused_probe_is_recorded_and_counted_and_the_run_is_clean(self):
        self.read([refusal(700, self.refused_tag), refusal(701, self.refused_tag, dupes=2)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual((out["destinations"], out["unnamed"]), ([], []))
        self.assertEqual(out["refused"], [{"process": "chrome-headless-shell", "port": 443, "reports": 3,
                                           "pids": [700, 701], "by_the_rule": True, "mismatch": False}])
        self.assertIn("chrome-headless-shell UDP port 443 (3 reports)", out["why"])
        self.assertIn("refused", out["why"])
        written = self.events("refused")
        self.assertEqual([(e["pid"], e["process"], e["port"], e["count"]) for e in written],
                         [(700, "chrome-headless-shell", 443, 1), (701, "chrome-headless-shell", 443, 2)])
        self.assertEqual(self.events("report"), [], "a refusal must never be written as a connection that left")

    def test_a_run_with_no_refusal_says_so_with_an_empty_list(self):
        self.read([])
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["refused"]), ("clean", []))
        self.assertNotIn("refused", out["why"])

    def test_a_refusal_never_hides_a_connection_that_left(self):
        # The same browser, the same port: the probe was refused (UDP), and a TCP connection to port
        # 443 was reported and had closed before lsof read it. The second one left this machine.
        self.read([refusal(710, self.refused_tag),
                   report(710, 443, self.m.tag, process="chrome-headless-shell"),
                   report(710, 8443, self.m.tag, process="chrome-headless-shell")], {710: []})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(u["process"], u["port"], u["reports"]) for u in out["unnamed"]],
                         [("chrome-headless-shell", 443, 1), ("chrome-headless-shell", 8443, 1)])
        self.assertEqual([(r["port"], r["reports"]) for r in out["refused"]], [(443, 1)])
        self.assertIn("chrome-headless-shell port 443 (1 report): closed before it could be read", out["why"])
        self.assertEqual((len(self.events("refused")), len(self.events("report"))), (1, 2))

    def test_a_named_outside_connection_by_the_browser_is_still_not_clean(self):
        self.read([refusal(711, self.refused_tag), report(711, 8080, self.m.tag, process="chrome-headless-shell")],
                  {711: ["192.0.2.1"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(d["address"], d["port"]) for d in out["destinations"]], [("192.0.2.1", 8080)])

    def test_a_refusal_the_one_rule_could_not_have_produced_is_never_clean(self):
        # The profile holds one refusal, for one executable name and one port. A refusal carrying this
        # run's tag for anything else means the sandbox is refusing something nobody chose.
        for process, port in (("node", 443), ("chrome-headless-shell", 80)):
            with self.subTest(process=process, port=port):
                m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID,
                                                 list(v.EGRESS_LOCAL_HOSTS), 30))
                m.proc = FakeStream([refusal(720, m.tag + "-refused", process=process, port=port)])
                m._read()
                out = m.judge()
                self.assertEqual(out["verdict"], "not-clean", out)
                self.assertEqual([(r["process"], r["port"], r["by_the_rule"]) for r in out["refused"]],
                                 [(process, port, False)])
                self.assertIn("%s port %d (1 report)" % (process, port), out["why"])
                self.assertIn("could not have produced", out["why"])

    def test_another_runs_refusals_are_not_counted(self):
        self.read([refusal(730, "vg-egress-20261023T230000Z-7654321-fedcba-refused")])
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["refused"]), ("clean", []))

    # The kernel's own word (allow or deny) decides what a line is, never the message it carries.
    # What a compiled profile does cannot be read off its text, so a line whose word and message
    # disagree is the sandbox doing something nobody wrote. It is recorded by the kernel's word,
    # marked `mismatch`, and the run is never clean: dropping such a line would let a connection
    # that left read as clean.

    def test_a_connection_let_through_under_the_refusal_message_left_and_is_never_clean(self):
        # `allow` under the refused tag: the kernel says this connection LEFT this machine, whatever
        # the message says its rule does.
        self.read([report(740, 443, self.refused_tag, process="chrome-headless-shell")], {740: []})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual(out["refused"], [], "a connection the kernel let through is never a refusal")
        self.assertEqual([(u["process"], u["port"], u["reports"]) for u in out["unnamed"]],
                         [("chrome-headless-shell", 443, 1)])
        self.assertIn("let through", out["why"])
        self.assertIn("chrome-headless-shell port 443 (1 report)", out["why"])
        self.assertEqual([(e["pid"], e["port"], e.get("mismatch")) for e in self.events("report")],
                         [(740, 443, True)])
        self.assertEqual(self.events("refused"), [], "nor is it written into the record as one")

    def test_a_refusal_under_the_report_message_is_recorded_and_never_clean(self):
        # `deny` under the plain tag: nothing left, but no rule of either profile refuses under that
        # message, so what refused it is not known. The helper browser on port 443 is what the one
        # refusal names, so there only the message tells this line from the refusal that was chosen.
        for process, port in (("chrome-headless-shell", 443), ("node", 80)):
            with self.subTest(process=process, port=port):
                m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID,
                                                 list(v.EGRESS_LOCAL_HOSTS), 30))
                m.proc = FakeStream([refusal(741, m.tag, process=process, port=port)])
                m._read()
                out = m.judge()
                self.assertEqual(out["verdict"], "not-clean", out)
                self.assertEqual(out["refused"], [{"process": process, "port": port, "reports": 1, "pids": [741],
                                                   "by_the_rule": False, "mismatch": True}])
                self.assertEqual((out["destinations"], out["unnamed"]), ([], []),
                                 "a refusal is never counted as a connection that left")
                self.assertIn("reporting rule", out["why"])
                self.assertIn("%s port %d (1 report)" % (process, port), out["why"])
                with open(egress.shown(m.rdir, "egress.jsonl")) as f:
                    written = [json.loads(line) for line in f]
                self.assertEqual([(e["event"], e["pid"], e.get("mismatch")) for e in written], [("refused", 741, True)])

    def test_the_chosen_refusal_and_one_under_the_report_message_are_counted_apart(self):
        self.read([refusal(750, self.refused_tag), refusal(751, self.m.tag)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(r["pids"], r["by_the_rule"], r["mismatch"]) for r in out["refused"]],
                         [([750], True, False), ([751], False, True)])

    def test_the_kernels_word_decides_in_each_of_the_four_combinations(self):
        # One connection by the helper browser to port 443 at an address the project allows, so a
        # report of it is clean by itself: whatever is not clean below is so for the mismatch alone.
        for word, message, event, mismatch, verdict in (("allow", "report", "report", None, "clean"),
                                                        ("deny", "refused", "refused", None, "clean"),
                                                        ("allow", "refused", "report", True, "not-clean"),
                                                        ("deny", "report", "refused", True, "not-clean")):
            with self.subTest(word=word, message=message):
                m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID,
                                                 list(v.EGRESS_LOCAL_HOSTS) + ["192.0.2.1"], 30))
                tag = m.tag + ("-refused" if message == "refused" else "")
                line = (report(770, 443, tag, process="chrome-headless-shell") if word == "allow"
                        else refusal(770, tag))
                m.proc = FakeStream([line])
                with mock.patch.object(m, "_name", return_value=(["192.0.2.1"], None, [])):
                    m._read()
                out = m.judge()
                with open(egress.shown(m.rdir, "egress.jsonl")) as f:
                    written = [json.loads(line) for line in f]
                self.assertEqual([(e["event"], e.get("mismatch")) for e in written], [(event, mismatch)])
                self.assertEqual(out["verdict"], verdict, out)
                self.assertEqual((len(m.reports), len(m.refusals)), (1, 0) if word == "allow" else (0, 1))
                self.assertEqual([(d["address"], d["allowed"]) for d in out["destinations"]],
                                 [("192.0.2.1", True)] if word == "allow" else [])

    def test_a_canary_line_whose_word_and_message_disagree_proves_no_canary(self):
        # A canary proves a profile only by the line that profile is written to produce. The other
        # line under its tag leaves the round unfinished, which is `unmeasured`, as it always was.
        base = self.m.canary_tag + "-1"
        self.read([report(760, 443, base + "-self-refused", process="Python"),
                   refusal(761, base + "-drive", process="Python")])
        self.assertEqual(self.m.canaries_seen, set())
        self.assertEqual((self.m.reports, self.m.refusals), ([], []))
        self.read([refusal(760, base + "-self-refused", process="Python"),
                   report(761, 443, base + "-drive", process="Python")])
        self.assertEqual(self.m.canaries_seen, {base + "-self-refused", base + "-drive"})

    def test_only_drive_calls_get_the_rule_and_it_names_only_the_helper_browser(self):
        serve, drive = egress.profile_text("T"), egress.drive_profile_text("T")
        self.assertNotIn("deny network", serve)
        self.assertTrue(drive.startswith(serve), drive)
        self.assertEqual(drive[len(serve):].splitlines(), [
            '(deny network-outbound (require-all (process-path-regex "/chrome-headless-shell$")'
            ' (remote udp "*:443")) (with message "T-refused"))',
            '(allow network-outbound (require-all (process-path-regex "/chrome-headless-shell$")'
            ' (remote udp "localhost:443")))',
            '(allow network-outbound (remote ip "localhost:*"))'])

    def test_the_profile_of_drive_calls_ends_with_the_line_that_leaves_this_machine_alone(self):
        # A later rule wins, and a profile whose last rules are the refusal's two lines makes macOS
        # 27.2 report a drive call's every connection to this machine (claude-config#3700). So
        # serve's own line for this machine is said again, LAST, in the profile of drive calls.
        # Serve's profile says it once.
        local = '(allow network-outbound (remote ip "localhost:*"))'
        self.assertEqual(egress.drive_profile_text("T").splitlines()[-1], local)
        self.assertEqual(egress.drive_profile_text("T").count(local), 2)
        self.assertEqual(egress.profile_text("T").count(local), 1)
        # The canary that proves the profile of drive calls on every run runs under this exact text.
        drive_part = [part for part in egress.CANARY_PARTS if part[0] == "drive"]
        self.assertEqual([part[1] for part in drive_part], [egress.drive_profile_text])

    def test_the_refusal_canary_runs_under_the_rules_of_the_profile_of_drive_calls(self):
        # The canary that proves a refusal reaches the record must be refused under the rules a
        # drive call is refused under, or it proves another profile. Its text is the profile of
        # drive calls line for line, the last line included, but for whom the refusal names: the
        # canary itself, whatever program it runs as, where a drive call's names the helper browser.
        local = '(allow network-outbound (remote ip "localhost:*"))'
        canary, drive = egress.canary_profile_text("T"), egress.drive_profile_text("T")
        self.assertEqual(canary.splitlines()[-1], local)
        self.assertEqual(canary.count(local), 2)
        self.assertEqual(canary, drive.replace('(process-path-regex "/chrome-headless-shell$")',
                                               '(process-path-regex "^/")'))
        self.assertEqual(canary, egress.profile_text("T") + egress.refusal_rule("^/", "T") + local + "\n")
        refusal_part = [part for part in egress.CANARY_PARTS if part[0] == "refusal"]
        self.assertEqual([part[1] for part in refusal_part], [egress.canary_profile_text])

    # The ledger's folder is closed to everything a run's profiles hold (claude-config#5267): a line
    # there excuses a connection, so nothing serve or a drive call starts may write one.

    def ledger_rule(self, folder):
        return '(deny file-write* (subpath "%s"))' % folder

    def test_every_profile_refuses_writes_under_the_ledgers_folder_named_by_its_real_path(self):
        # A sandbox matches a path as resolved, so the rule names where the folder really is.
        real = os.path.join(os.path.realpath(self.tmp.name), "ledger")
        os.mkdir(real)
        os.symlink(real, os.path.join(self.tmp.name, "by-a-link"))
        kept = os.path.join(os.path.realpath(self.tmp.name), "home", "kept")
        with mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.tmp.name, "by-a-link"),
                             VERIFICATION_HOME=os.path.join(self.tmp.name, "home")):
            for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
                lines = text("T").splitlines()
                self.assertEqual(lines[:3], ["(version 1)", "(allow default)", self.ledger_rule(real)], text.__name__)
                # The ledger's folder, and where runs keep what is their own, closed to reads too (claude-config#5352).
                self.assertEqual([line for line in lines if "subpath" in line],
                                 [self.ledger_rule(real), self.ledger_rule(kept), '(deny file-read* (subpath "%s"))' % kept])
                closed = [line for line in lines if line.startswith("(deny file-")]
                self.assertEqual(len(closed), len(set(closed)), "a name on the way to both folders was refused twice")
                # Before every rule about connections, whose order decides what a profile reports.
                about = ["network" in line for line in lines[2:]]
                self.assertEqual(about, sorted(about), text.__name__)
                self.assertTrue(all(line.startswith("(deny file-") for line, network in zip(lines[2:], about) if not network))

    def kept_in_place(self, text):
        """The names a profile lets nothing rename, remove or replace."""
        return re.findall(r'^\(deny file-write\* \(literal "(.*)"\)\)$', text, re.M)

    def test_no_folder_above_the_ledgers_can_be_renamed_away_or_replaced(self):
        # With the folder alone refused, a program can rename the folder above it, put a symlink
        # there and write a run's file through it. So every name on the way is refused as a name:
        # it cannot be renamed, removed or replaced, and what is under it still can.
        top = os.path.realpath(self.tmp.name)
        folder = os.path.join(top, "home", "kept", "ledger")
        os.makedirs(folder)
        # Where runs keep what is their own is on the same way here, so it adds no name of its own.
        with mock.patch.dict(os.environ, VERIFICATION_HOME=os.path.join(top, "home")):
            kept = self.kept_in_place(egress.profile_text("T", folder))
        above = [os.path.join(top, "home", "kept"), os.path.join(top, "home"), top]
        while above[-1] != os.path.dirname(above[-1]):
            above.append(os.path.dirname(above[-1]))
        # The folder of receipt folders is kept in place too, as a name beside those (receipts_rule).
        self.assertEqual(sorted(kept), sorted(above[:-1] + [os.path.join(top, "home", "receipts")]),
                         "every folder above it, and never the root")
        self.assertNotIn(folder, kept, "the folder itself is refused with everything under it")

    def test_a_symlink_on_the_way_to_the_ledgers_folder_is_kept_in_place_with_the_way_to_what_it_names(self):
        # The monitor reaches the folder by the name it was given, so a symlink on that way is a
        # name whose swap would move the ledger, and so is every folder its target is reached by.
        top = os.path.realpath(self.tmp.name)
        os.makedirs(os.path.join(top, "disk", "deep", "ledger"))
        os.symlink("deep", os.path.join(top, "disk", "near"))  # a relative one
        os.symlink(os.path.join(top, "disk", "near"), os.path.join(top, "first"))  # to one more symlink
        text = egress.profile_text("T", os.path.join(top, "first", "ledger"))
        self.assertIn(self.ledger_rule(os.path.join(top, "disk", "deep", "ledger")) + "\n", text)
        kept = self.kept_in_place(text)
        for name in ("first", "disk", "disk/near", "disk/deep"):
            self.assertIn(os.path.join(top, name), kept)
        self.assertEqual(len(kept), len(set(kept)), "each name once")

    def test_symlinks_that_name_each_other_are_a_reason_and_never_a_profile_with_no_rule(self):
        top = os.path.realpath(self.tmp.name)
        os.symlink(os.path.join(top, "b"), os.path.join(top, "a"))
        os.symlink(os.path.join(top, "a"), os.path.join(top, "b"))
        with self.assertRaises(OSError):
            egress.profile_text("T", os.path.join(top, "a", "ledger"))

    def test_the_rule_names_the_folder_every_run_on_this_mac_writes_where_no_other_is_set(self):
        with mock.patch.dict(os.environ):
            os.environ.pop("VERIFICATION_EGRESS_LEDGER", None)
            self.assertIn(self.ledger_rule(os.path.realpath(egress.LEDGER_DIR)) + "\n", egress.profile_text("T"))
            self.assertEqual(os.path.dirname(egress.ledger_path(RID)), egress.LEDGER_DIR)

    def test_a_folder_named_with_a_quote_or_a_backslash_cannot_end_a_rule_early(self):
        top = os.path.realpath(self.tmp.name)
        text = egress.profile_text("T", os.path.join(top, 'ab"ove\\y', 'led"ger\\x'))
        self.assertIn('(deny file-write* (subpath "%s/ab\\"ove\\\\y/led\\"ger\\\\x"))\n' % top, text)
        self.assertIn('(deny file-write* (literal "%s/ab\\"ove\\\\y"))\n' % top, text)

    def test_every_profile_the_monitor_writes_names_its_own_ledgers_folder_which_is_there_by_then(self):
        # The folder is made before the first profile names it, so the path the rule names is the
        # real one, and it is the monitor's own whatever the environment says by then. Profiles are
        # written through os.open (write_kept), so that is the call watched, and the watch must see
        # every profile written or it is watching nothing.
        folder = os.path.join(self.tmp.name, "its-ledger")
        with mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=folder):
            m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
        rule = self.ledger_rule(os.path.realpath(folder)) + "\n"
        written, written_before, named_before = [], [], []
        real_open, real_rule = os.open, egress.ledger_rule

        def watched(path, flags, *a, **kw):
            if str(path).endswith(".sb") and flags & (os.O_WRONLY | os.O_RDWR):
                written.append(os.path.basename(path))
                if not os.path.isdir(folder):
                    written_before.append(os.path.basename(path))
            return real_open(path, flags, *a, **kw)

        def named(ledger=None):
            if not os.path.isdir(ledger or egress.ledger_folder()):
                named_before.append(ledger)
            return real_rule(ledger)

        def run(cmd, **kw):
            if cmd[-2:] == ["-c", egress.ATTACH_SAYING_PID]:
                return egress.subprocess.CompletedProcess(cmd, 0, "640\n", "")
            return canary_runs()(cmd, **kw)

        stream = FakeStream([])
        stream.poll = lambda: None  # still running, as the stream of a monitor that starts is
        with mock.patch.object(egress.sys, "platform", "darwin"), mock.patch.object(egress.os, "access", return_value=True), \
                mock.patch.object(egress, "resolve", return_value=({}, [])), \
                mock.patch.object(egress.os, "open", side_effect=watched), \
                mock.patch.object(egress, "ledger_rule", side_effect=named), \
                mock.patch.object(egress.subprocess, "Popen", return_value=stream), \
                mock.patch.object(m, "_attached", side_effect=lambda: bool(m._fire_attach())), \
                mock.patch.object(m.kernel, "start"), mock.patch.object(m, "_start_beats"), \
                mock.patch.object(m, "_canary_seen", side_effect=lambda: bool(m._fire_canary())), \
                mock.patch.object(m, "_start_heartbeat"), mock.patch.object(egress.subprocess, "run", side_effect=run):
            why = m.start()
        self.assertEqual(written_before, [], "written before the ledger's folder was made")
        self.assertEqual(named_before, [], "a profile named the ledger's folder before it was made")
        self.assertEqual(sorted(set(written)), ["egress-attach.sb", "egress-canary.sb", "egress-drive.sb", "egress.sb"],
                         "the watch did not see every profile written, so it is not watching the call that writes them")
        self.assertIsNone(why)
        for name in ("egress.sb", "egress-drive.sb", "egress-attach.sb", "egress-canary.sb"):
            with open(os.path.join(folder, RID + ".run", name)) as f:
                self.assertIn(rule, f.read(), name)

    def test_the_beat_programs_profile_refuses_writes_to_the_ledgers_folder_too(self):
        rule = self.ledger_rule(os.path.realpath(os.path.dirname(self.m.ledger))) + "\n"

        def made():
            with open(self.m.beat_program, "w") as f:
                f.write("stand in\n")
        with mock.patch.object(self.m, "_make_beat_program", side_effect=made), \
                mock.patch.object(self.m, "_beat_argv", return_value=["/bin/sh", "-c", 'read -r n; echo "$n 0"; read -r n']):
            self.m._start_beats()
        self.addCleanup(self.m._stop_beats)
        with open(self.m.beat_profile) as f:
            self.assertIn(rule, f.read())

    def test_the_monitor_writes_both_profiles_or_does_not_start(self):
        real_open = os.open

        def no_drive_profile(path, *a, **kw):
            if str(path).endswith("egress-drive.sb"):
                raise OSError(28, "No space left on device")
            return real_open(path, *a, **kw)

        # Popen stands in too: were the profile written after all, nothing real would be started.
        with mock.patch.object(egress.sys, "platform", "darwin"), \
                mock.patch.object(egress.os, "access", return_value=True), \
                mock.patch.object(egress.subprocess, "Popen", side_effect=OSError("no process is started here")), \
                mock.patch.object(egress.os, "open", side_effect=no_drive_profile):
            why = self.m.start()
        self.assertIn("No space left on device", why or "")
        out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("No space left on device", out["why"])

    def test_a_canary_the_sandbox_did_not_refuse_cannot_prove_the_monitor(self):
        # One canary tries the refused kind of connection under the rule aimed at itself. One that
        # got through means the sandbox here does not apply the rule, so the monitor must not start.
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs(refusal="passed")):
            with self.assertRaises(egress.Unavailable) as caught:
                self.m._fire_canary()
        self.assertIn("did not refuse", str(caught.exception))

    def test_a_drive_profile_that_refuses_another_program_cannot_prove_the_monitor(self):
        # One canary runs under the exact profile of drive calls as a program that is not the helper
        # browser. Refused there, the rule reaches further than the one executable it names.
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs(drive="refused")):
            with self.assertRaises(egress.Unavailable) as caught:
                self.m._fire_canary()
        self.assertIn("the profile of drive calls", str(caught.exception))
        self.assertIn("more would be refused", str(caught.exception))

    def a_round_missing(self, ending):
        """The verdict of a run whose every round of canaries arrives but for the message that ends so."""
        m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 0.3)
        fire = m._fire_canary

        def all_but_one():
            want = fire()
            self.assertEqual(len([w for w in want if w.endswith(ending)]), 1, want)
            m.canaries_seen.update(w for w in want if not w.endswith(ending))
            return want

        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()), \
                mock.patch.object(m, "_fire_canary", side_effect=all_but_one):
            self.assertFalse(m._canary_seen())
            m.started_at = v.utc_now()
            out = m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        return out["why"]

    def test_a_canary_whose_refusal_never_reaches_the_record_is_not_proof(self):
        why = self.a_round_missing("-self-refused")
        self.assertIn("the record of the connection the sandbox refused it", why)

    def test_a_canary_the_drive_profile_let_through_unreported_is_not_proof(self):
        # Measured on macOS 26.6.2: one line fewer in the profile and another program's UDP connect
        # to port 443 is let through with no report. Every run proves that did not happen to it.
        why = self.a_round_missing("-drive")
        self.assertIn("its report under the profile of drive calls", why)

    def test_a_round_whose_lines_arrive_after_the_next_was_fired_still_counts(self):
        # A round is whole only once all three of its lines have arrived, and a loaded Mac delivers
        # them late. A round fired by this wait is proof whenever it becomes whole, never thrown away for
        # the retry that followed it. (A round from an earlier wait never counts: CanaryIdentity.)
        m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 2)
        fire, fired = m._fire_canary, []

        def late():
            fired.append(fire())
            if len(fired) == 2:
                m.canaries_seen.update(fired[0])  # the first round's lines, arriving only now
            return fired[-1]

        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()), \
                mock.patch.object(egress, "CANARY_RETRY_S", 0.05), \
                mock.patch.object(m, "_fire_canary", side_effect=late):
            self.assertTrue(m._canary_seen())
        self.assertEqual(len(fired), 2)

    def test_a_whole_round_of_canaries_is_proof_and_none_of_it_is_the_runs(self):
        m = reporting_mac(egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 5))
        m.proc = FakeStream([report(750, 9, m.canary_tag + "-1", process="Python"),
                             report(751, 443, m.canary_tag + "-1-drive", process="Python"),
                             refusal(752, m.canary_tag + "-1-self-refused", process="Python")])
        m._read()
        m.stream_ended = False
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
            self.assertTrue(m._canary_seen())
        out = m.judge()
        self.assertEqual((out["verdict"], out["refused"], out["unnamed"]), ("clean", [], []))

    def test_a_refusal_that_cannot_be_written_into_the_record_is_unmeasured(self):
        real_event = self.m._event

        def full_disk(obj):
            if obj.get("event") == "refused":
                raise OSError(28, "No space left on device")
            return real_event(obj)

        self.m.proc = FakeStream([refusal(760, self.refused_tag)])
        with mock.patch.object(self.m, "_event", side_effect=full_disk):
            self.m._read()
            self.m.started_at = v.utc_now()
            with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
                out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("No space left on device", out["why"])


class WithheldReports(unittest.TestCase):
    """A Mac that does not write every sandbox report it is asked for can never read clean
    (claude-config#3576). Measured on macOS 26.6.2 on 2026-11-24: in each window of about a minute
    the kernel did not write 8 of the reports for programs not signed by Apple, so a serve that
    connected out a few times a minute went wholly unreported and the run read clean."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)

    def tearDown(self):
        self.tmp.cleanup()

    def read(self, lines, names=None):
        self.m.proc = FakeStream(lines)
        with mock.patch.object(self.m, "_name", side_effect=lambda pid, port: ((names or {}).get(pid, []), None, [])):
            self.m._read()

    def test_a_test_connection_never_reported_is_unmeasured(self):
        # The measured shape: ten made, the first eight never reported, the ninth and tenth reported.
        fired(self.m, 10)
        self.read([beat_report(self.m, 9), beat_report(self.m, 10)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("this Mac did not report every connection it was asked to report", out["why"])
        self.assertIn("8 of the 10 test connections", out["why"])
        self.assertIn("cannot be trusted", out["why"])
        self.assertEqual((out["beats"]["fired"], out["beats"]["reported"]), (10, 2), out)
        self.assertEqual([b["beat"] for b in out["beats"]["unreported"]], list(range(1, 9)), out)
        self.assertIsNone(out["measured_to"])

    def test_the_shape_measured_after_a_restart_is_unmeasured_too(self):
        # 11:24 PM ET, after the Mac was restarted: of twelve made, number 1 and then 9, 10 and 11
        # were never reported, with seven reported between them. No order is relied on.
        fired(self.m, 12)
        self.read([beat_report(self.m, i) for i in (2, 3, 4, 5, 6, 7, 8, 12)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("4 of the 12 test connections", out["why"])
        self.assertEqual([b["beat"] for b in out["beats"]["unreported"]], [1, 9, 10, 11], out)

    def test_a_mac_that_reports_every_test_connection_still_reads_clean(self):
        fired(self.m, 3)
        self.read([beat_report(self.m, i) for i in (1, 2, 3)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual((out["beats"]["fired"], out["beats"]["reported"], out["beats"]["unreported"]), (3, 3, []))

    # A canary is a round of three connections (CANARY_PARTS, claude-config#3319), each under a profile
    # and a message of its own, and every one of them is a report the monitor asked this Mac for. So
    # the count of canaries never seen is a count over all three of every round fired, never a
    # count of rounds: a round whose first connection was reported says nothing of the other two.

    def test_a_canary_never_seen_is_unmeasured_and_counted(self):
        # What main hid: nine canaries fired, only the ninth reported, and the run read clean.
        fired(self.m, 1)
        rounds = fire_rounds(self.m, 9)
        self.read([beat_report(self.m, 1)] + canary_lines(rounds[8]))
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("this Mac did not report every connection it was asked to report", out["why"])
        self.assertIn("24 of the 27 canary connections", out["why"])
        self.assertEqual(out["canaries"], {"rounds": 9, "fired": 27, "seen": 3,
                                           "unseen": {"serve": 8, "drive": 8, "refusal": 8}})

    def test_one_connection_of_an_earlier_round_never_seen_is_unmeasured(self):
        # The start of a run on a Mac that withholds: one line of the first round never comes, the
        # second round arrives whole and proves the stream live. Whichever of the three it was, the
        # run did not get every report it asked for, and it must not read clean.
        for part, ending, said in (("serve", "", "under serve's profile"),
                                   ("drive", "-drive", "under the profile of drive calls"),
                                   ("refusal", "-self-refused", "that the sandbox refused")):
            with self.subTest(part=part):
                m = reporting_mac(egress.Monitor(tempfile.mkdtemp(dir=self.tmp.name), RID,
                                                 list(v.EGRESS_LOCAL_HOSTS), 30))
                first, second = fire_rounds(m, 2)
                missing = m.canary_tag + "-1" + ending
                self.assertIn(missing, first)
                m.proc = FakeStream(canary_lines([msg for msg in first if msg != missing] + second))
                m._read()
                out = m.judge()
                self.assertEqual(out["verdict"], "unmeasured", out)
                self.assertIn("this Mac did not report every connection it was asked to report", out["why"])
                self.assertIn("1 of the 6 canary connections, 1 %s, never reported" % said, out["why"])
                self.assertEqual(out["canaries"], {"rounds": 2, "fired": 6, "seen": 5, "unseen": dict(
                    {"serve": 0, "drive": 0, "refusal": 0}, **{part: 1})})

    def test_rounds_that_all_arrived_whole_read_clean(self):
        fired(self.m, 1)
        first, second = fire_rounds(self.m, 2)
        self.read([beat_report(self.m, 1)] + canary_lines(first + second))
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["canaries"], {"rounds": 2, "fired": 6, "seen": 6,
                                           "unseen": {"serve": 0, "drive": 0, "refusal": 0}})

    def test_a_canary_line_for_a_connection_never_fired_is_not_counted_as_seen(self):
        # A line under a canary's tag that this monitor never fired (round 7 of a run that fired one)
        # must not stand in for one it did fire: two of the three came, and the receipt says two.
        fired(self.m, 1)
        (only,) = fire_rounds(self.m, 1)
        self.read([beat_report(self.m, 1), report(501, 9, self.m.canary_tag + "-7", process="Python")]
                  + canary_lines(only[:2]))
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual((out["canaries"]["fired"], out["canaries"]["seen"]), (3, 2), out)

    def test_each_canary_connection_is_recorded_as_fired_before_it_is_made(self):
        # So its report can never arrive ahead of the record, and a receipt's log names every
        # connection that was asked for, by the message the report stream must show for it.
        recorded_when_run, stand_in = [], canary_runs()

        def run(cmd, **kw):
            with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
                recorded_when_run.append([e["canary"] for e in map(json.loads, f) if e["event"] == "canary-fired"])
            return stand_in(cmd, **kw)

        with mock.patch.object(egress.subprocess, "run", side_effect=run):
            want = self.m._fire_canary()
        self.assertEqual(want, [self.m.canary_tag + "-1", self.m.canary_tag + "-1-drive",
                                self.m.canary_tag + "-1-self-refused"])
        self.assertEqual(recorded_when_run, [want[:1], want[:2], want[:3]])

    def test_settling_waits_for_a_late_canary_connection_of_any_part(self):
        # The end round's report under the profile of drive calls comes a fifth of a second after the
        # other two, with the stream still open: a line that is merely late must not read as withheld.
        reporting_mac(self.m)
        (only,) = fire_rounds(self.m, 1)
        late_one = only[1]

        def arrive():
            with self.m.cond:
                self.m.canaries_seen.add(late_one)
                self.m.cond.notify_all()

        with self.m.cond:
            self.m.canaries_seen.update(msg for msg in only if msg != late_one)
        late = threading.Timer(0.2, arrive)
        with mock.patch.object(egress, "SETTLE_S", 8):
            started = wy.begin("egress-late-canary")
            late.start()
            self.m._settle()
            with self.m.cond:
                came_first = late_one in self.m.canaries_seen
            ok, said = wy.within(started, 4, 8, "settling for a late canary connection")
        late.join()
        self.assertTrue(came_first, "settling returned before the late canary connection had come")
        self.assertTrue(ok, "settling went on after the late canary connection had come: " + said)
        self.assertEqual(self.m.judge()["verdict"], "clean")

    def test_a_refused_line_under_the_beats_tag_never_marks_a_test_connection_reported(self):
        # The report pattern matches a refusal too (claude-config#3319). The beat's profile refuses
        # nothing, so a refusal under its tag is no report of a test connection.
        fired(self.m, 1)
        self.read([refusal(4242, self.m.tag + "-beat", process="egress-beat", port=20001)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("1 of the 1 test connections", out["why"])
        self.assertEqual((out["refused"], out["unnamed"]), ([], []), "nor is it a connection by serve")

    def test_a_seen_outside_connection_stays_not_clean_when_reports_were_withheld(self):
        fired(self.m, 4)
        self.read([beat_report(self.m, 4), report(700, 443, self.m.tag)], {700: ["203.0.113.7"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.7 port 443", out["why"])
        self.assertIn("this Mac did not report every connection it was asked to report", out["why"])
        self.assertIn("there may have been more", out["why"])

    def test_an_unnamed_connection_stays_not_clean_when_reports_were_withheld(self):
        fired(self.m, 2)
        self.read([report(701, 9, self.m.tag, process="python3.14")])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("python3.14 port 9", out["why"])
        self.assertIn("2 of the 2 test connections", out["why"])

    def test_a_beat_program_that_could_not_be_made_is_unmeasured(self):
        self.m.beat_failure = "the copy of /bin/bash could not be signed ad hoc (codesign exit 1: no identity)"
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not check that this Mac reports every connection", out["why"])
        self.assertIn("codesign exit 1: no identity", out["why"])
        self.assertEqual(out["beats"]["failure"], self.m.beat_failure)

    def test_a_run_with_no_test_connection_at_all_is_unmeasured(self):
        # Nothing checked this Mac, so nothing says it reports everything (L98).
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("made no test connection", out["why"])

    def test_an_allowed_destination_does_not_make_a_withholding_mac_clean(self):
        self.m.allow = list(v.EGRESS_LOCAL_HOSTS) + ["203.0.113.9"]
        fired(self.m, 2)
        self.read([beat_report(self.m, 2), report(504, 5432, self.m.tag)], {504: ["203.0.113.9"]})
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([d["address"] for d in out["destinations"]], ["203.0.113.9"])

    def test_a_beat_report_is_never_counted_as_a_connection_by_serve(self):
        fired(self.m, 1)
        self.read([beat_report(self.m, 1)])
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["destinations"], out["unnamed"]), ("clean", [], []), out)

    def test_a_report_for_a_connection_the_monitor_never_made_proves_nothing(self):
        # Another run's beat, or a stray line on this run's beat tag: it must not mark one of ours seen.
        fired(self.m, 1)
        self.read([report(4242, 20001, "vg-egress-20261023T230000Z-7654321-fedcba-beat", process="egress-beat"),
                   beat_report(self.m, 7)])
        self.assertEqual(self.m.judge()["verdict"], "unmeasured")


SH_LOOP_OK = 'while read -r n; do echo "$n 0"; done'
SH_LOOP_REFUSED = 'while read -r n; do echo "$n 1"; done'


class BeatProgram(unittest.TestCase):
    """How the test connections are made: by one long lived program the monitor tells a port at a
    time. A /bin/sh loop stands in for the ad hoc signed copy of bash, so these run anywhere; the
    real copy, under the real sandbox, is EgressTests in test_run_session_egress.py."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)

    def tearDown(self):
        self.m._stop_beats()
        self.tmp.cleanup()

    def start(self, loop=SH_LOOP_OK):
        def made():
            with open(self.m.beat_program, "w") as f:
                f.write("stand in\n")

        with mock.patch.object(self.m, "_make_beat_program", side_effect=made), \
                mock.patch.object(self.m, "_beat_argv", return_value=["/bin/sh", "-c", loop]):
            self.m._start_beats()

    def test_each_connection_made_is_recorded_before_any_report_of_it(self):
        self.start()
        self.assertIsNone(self.m.beat_failure)
        self.m._beat()
        self.assertEqual([(b["beat"], b["port"], b["seen"]) for b in self.m.beats],
                         [(1, egress.BEAT_PORT + 1, False), (2, egress.BEAT_PORT + 2, False)])
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            events = [json.loads(line) for line in f]
        self.assertEqual([(e["event"], e["beat"]) for e in events], [("beat-fired", 1), ("beat-fired", 2)])

    def test_a_connection_the_program_could_not_make_is_a_failure_not_a_beat(self):
        self.start(SH_LOOP_REFUSED)
        self.assertIn("could not make its test connection", self.m.beat_failure or "")
        self.assertEqual(self.m.beats, [])
        self.assertEqual(self.m.judge()["verdict"], "unmeasured")

    def test_a_program_that_died_is_a_failure(self):
        self.start()
        self.m.beat_proc.kill()
        self.m.beat_proc.wait()
        with self.assertRaises(egress.Unavailable):
            self.m._beat()
        self.assertEqual(len(self.m.beats), 1, "a connection never made must not be counted as fired")

    # How the beat program ENDED is read too (the CI red on pull request 3593: its exit status was
    # waited for and thrown away). Each stand in below made its one test connection and had it
    # reported, so before the status was read every one of these runs read clean.

    def events(self):
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            return [json.loads(line) for line in f]

    def stopped_and_judged(self):
        """Report the one test connection made, stop the beat program and judge the run."""
        self.m._beat_reported(egress.BEAT_PORT + 1, 1)
        self.m._stop_beats()
        return self.m.judge()

    def test_a_program_that_ends_when_told_reads_clean_and_its_exit_is_recorded(self):
        self.start()
        out = self.stopped_and_judged()
        self.assertIsNone(self.m.beat_failure)
        self.assertEqual(out["verdict"], "clean", out)
        ended = [e for e in self.events() if e["event"] == "beat-ended"]
        self.assertEqual([(e["exit"], e["early"], e["killed"]) for e in ended], [(0, False, False)])

    def test_a_program_that_exits_non_zero_when_told_to_end_is_unmeasured(self):
        self.start(SH_LOOP_OK + "; exit 5")
        self.assertIsNone(self.m.beat_failure)
        out = self.stopped_and_judged()
        self.assertIn("exit 5", self.m.beat_failure or "")
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not check that this Mac reports every connection", out["why"])
        self.assertIn("exit 5", out["why"])
        self.assertEqual(out["beats"]["failure"], self.m.beat_failure)
        events = self.events()
        self.assertEqual([e["why"] for e in events if e["event"] == "beat-failed"], [self.m.beat_failure])
        self.assertEqual([(e["exit"], e["early"], e["killed"]) for e in events if e["event"] == "beat-ended"],
                         [(5, False, False)])

    def test_a_program_that_ended_by_itself_before_the_run_did_is_unmeasured(self):
        # It answered for its one test connection and then left, with a status of 0: nothing made a
        # test connection for the rest of the run, and no later one was asked for that would say so.
        self.start('read -r n; echo "$n 0"')
        proc = self.m.beat_proc
        if proc is not None:  # None when the start saw it gone already, which is the same failure
            proc.wait(timeout=20)
        out = self.stopped_and_judged()
        self.assertIn("ended by itself (exit 0)", self.m.beat_failure or "")
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not check that this Mac reports every connection", out["why"])

    def test_a_program_gone_right_after_its_first_connection_fails_the_start(self):
        real = self.m._beat

        def beat_and_wait():
            real()
            self.m.beat_proc.wait(timeout=20)

        with mock.patch.object(self.m, "_beat", side_effect=beat_and_wait):
            self.start('read -r n; echo "$n 0"; exit 4')
        self.assertIn("ended by itself (exit 4) right after its first test connection", self.m.beat_failure or "")
        self.assertIsNone(self.m.beat_proc)
        self.assertEqual(self.m.judge()["verdict"], "unmeasured")

    def test_a_program_that_dies_between_connections_names_its_exit_status(self):
        self.start('read -r n; echo "$n 0"; read -r n; exit 3')
        self.assertIsNone(self.m.beat_failure)
        with self.assertRaises(egress.Unavailable) as raised:
            self.m._beat()
        self.assertIn("exit 3", str(raised.exception))
        self.assertEqual(len(self.m.beats), 1, "a connection never made must not be counted as fired")

    def test_a_program_that_exits_at_once_is_a_failure_that_names_its_exit_status(self):
        self.start("exit 3")
        self.assertIn("exit 3", self.m.beat_failure or "")
        self.assertEqual(self.m.beats, [])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not check that this Mac reports every connection", out["why"])

    def test_a_program_that_will_not_end_is_killed_and_the_run_is_unmeasured(self):
        self.start(SH_LOOP_OK + "; exec sleep 600")
        proc = self.m.beat_proc
        with mock.patch.object(egress, "BEAT_STOP_S", 0.3):
            out = self.stopped_and_judged()
        self.assertEqual(proc.poll(), -egress.signal.SIGKILL, "the beat program was left running")
        self.assertIn("did not end within 0.3s of its input closing", self.m.beat_failure or "")
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not check that this Mac reports every connection", out["why"])

    def test_a_program_that_cannot_be_started_is_unmeasured(self):
        def made():
            with open(self.m.beat_program, "w") as f:
                f.write("stand in\n")

        with mock.patch.object(self.m, "_make_beat_program", side_effect=made), \
                mock.patch.object(self.m, "_beat_argv", return_value=["/nonexistent/egress-beat"]):
            self.m._start_beats()
        self.assertIn("the beat program could not be started", self.m.beat_failure or "")
        self.assertIsNone(self.m.beat_proc)
        self.assertEqual(self.m.beats, [])
        self.assertFalse(os.path.exists(self.m.beat_program), "a copy that is no use must not be left behind")
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not check that this Mac reports every connection", out["why"])

    def test_a_seen_outside_connection_stays_not_clean_when_the_program_ended_badly(self):
        self.start(SH_LOOP_OK + "; exit 5")
        self.m._beat_reported(egress.BEAT_PORT + 1, 1)
        self.m._stop_beats()
        self.m.proc = FakeStream([report(700, 443, self.m.tag)])
        with mock.patch.object(self.m, "_name", side_effect=lambda pid, port: (["203.0.113.7"], None, [])):
            self.m._read()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.7 port 443", out["why"])
        self.assertIn("there may have been more", out["why"])
        self.assertIn("exit 5", out["why"])

    def test_a_copy_that_cannot_be_signed_is_a_failure_and_never_raises(self):
        refused = egress.subprocess.CompletedProcess(["codesign"], 1, "", "egress-beat: no identity found")
        with mock.patch.object(egress.subprocess, "run", return_value=refused):
            self.m._start_beats()
        self.assertIn("could not be signed", self.m.beat_failure or "")
        self.assertIn("no identity found", self.m.beat_failure)
        self.assertIsNone(self.m.beat_proc)
        self.assertFalse(os.path.exists(self.m.beat_program), "a copy that is no use must not be left behind")

    def test_a_copy_still_signed_by_apple_is_refused(self):
        # Apple signed programs were never withheld, so a beat from one would prove nothing.
        def codesign(cmd, **kw):
            said = "Signature size=4442\nAuthority=Software Signing\n" if "--display" in cmd else ""
            return egress.subprocess.CompletedProcess(cmd, 0, "", said)

        with mock.patch.object(egress.subprocess, "run", side_effect=codesign):
            self.m._start_beats()
        self.assertIn("is not ad hoc signed", self.m.beat_failure or "")
        self.assertIsNone(self.m.beat_proc)

    def test_the_heartbeat_beats_until_stopped_and_leaves_nothing_behind(self):
        self.start()
        with mock.patch.object(egress, "BEAT_EVERY_S", 0.01):
            self.m._start_heartbeat()
            with self.m.cond:
                self.assertTrue(self.m.cond.wait_for(lambda: len(self.m.beats) >= 4, timeout=20))
            proc = self.m.beat_proc
            self.m._stop_beats()
        self.assertFalse(self.m.beat_thread.is_alive())
        self.assertIsNotNone(proc.poll(), "the beat program was left running")
        self.assertFalse(os.path.exists(self.m.beat_program))
        self.assertIsNone(self.m.beat_failure)

    def test_settling_waits_for_a_late_report_and_never_past_its_limit(self):
        self.start()
        started = wy.begin("egress-settle-limit")
        with self.m.cond:
            self.assertTrue(any(not b["seen"] for b in self.m.beats))
            for b in self.m.beats:
                b["t"] = time.monotonic()
        with mock.patch.object(egress, "SETTLE_S", 0.3):
            self.m._settle()
            waited, waited_said = wy.at_least(started, 0.3)
            ok, said = wy.within(started, 5, what="settling to its limit with a beat never reported")
            self.assertTrue(ok, said)
        self.assertTrue(waited, "settling ended before its limit, so its wait to the limit was never exercised: " + waited_said)
        # A second test connection whose report comes a fifth of a second late, with the stream
        # still open: the wait must last until it comes, and end then, not at its limit of 8 s.
        self.m._beat_reported(egress.BEAT_PORT + 1, 1)
        self.m._beat()
        late = threading.Timer(0.2, self.m._beat_reported, (egress.BEAT_PORT + 2, 1))
        with mock.patch.object(egress, "SETTLE_S", 8):
            started = wy.begin("egress-late-report")
            late.start()
            self.m._settle()
            came_first = all(b["seen"] for b in self.m.beats)
            ok, said = wy.within(started, 4, 8, "settling for a late report")
        late.join()
        self.assertTrue(came_first, "settling returned before the late report had come")
        self.assertTrue(ok, "settling went on after the late report had come: " + said)
        self.assertTrue(all(b["seen"] for b in self.m.beats))
        with mock.patch.object(egress, "SETTLE_S", 8):
            started = wy.begin("egress-nothing-to-wait-for")
            self.m._settle()  # everything is reported and the stream is open: nothing to wait for
            ok, said = wy.within(started, 4, 8, "settling with everything reported")
            self.assertTrue(ok, said)


class Attaching(unittest.TestCase):
    """The stream is shown to be attached by an Apple signed program, which was never withheld, before
    the first test connection: a report missed because the stream was not attached yet is not a Mac
    that withholds reports (measured: 1 of 27 starts lost its first canary that way)."""

    def test_attach_probes_are_fired_until_one_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 30)

            def fire():
                m.attach_fired += 1
                tag = "%s-%d" % (m.attach_tag, m.attach_fired)
                if m.attach_fired == 3:
                    m.attach_seen.add(tag)
                return tag

            with mock.patch.object(m, "_fire_attach", side_effect=fire), \
                    mock.patch.object(egress, "ATTACH_RETRY_S", 0.01):
                self.assertTrue(m._attached())
            self.assertEqual(m.attach_fired, 3)
            fired(m, 1)
            m.proc = FakeStream([beat_report(m, 1)])
            m._read()
            out = m.judge()
            # Unseen attach probes are counted in the receipt and are not a withheld report.
            self.assertEqual((out["verdict"], out["attach"]), ("clean", {"fired": 3, "seen": 1}), out)

    def test_a_stream_that_never_attaches_is_unavailable_and_says_so(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 0.2)
            ran = egress.subprocess.CompletedProcess(["attach"], 0, "", "")
            with mock.patch.object(egress.subprocess, "run", return_value=ran), \
                    mock.patch.object(egress, "ATTACH_RETRY_S", 0.01):
                self.assertFalse(m._attached())
            self.assertGreater(m.attach_fired, 1)

    def test_an_attach_report_is_read_by_its_own_tag(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
            m.proc = FakeStream([report(88, 9, m.tag + "-attach-1", process="bash")])
            m._read()
            self.assertEqual(m.attach_seen, {m.tag + "-attach-1"})
            self.assertEqual(m.reports, [])

    def test_a_refused_line_under_an_attach_tag_shows_nothing_attached(self):
        # The report pattern matches a refusal too (claude-config#3319). The attach canary's profile
        # refuses nothing, so only a report under its tag shows the stream attached.
        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
            m.proc = FakeStream([refusal(88, m.tag + "-attach-1", process="bash", port=9)])
            m._read()
            self.assertEqual(m.attach_seen, set())
            self.assertEqual((m.reports, m.refusals), ([], []))


class ExitStatuses(unittest.TestCase):
    """A tool that failed is a failure to read, never an answer (L184)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)

    def tearDown(self):
        self.tmp.cleanup()

    def lsof(self, code, out="", err=""):
        done = egress.subprocess.CompletedProcess(["lsof"], code, out, err)
        with mock.patch.object(egress.subprocess, "run", return_value=done):
            return self.m._name(77, 443)

    def test_lsof_finding_the_socket(self):
        self.assertEqual(self.lsof(0, "p77\nn10.0.0.2:5->203.0.113.1:443\n"), (["203.0.113.1"], None, []))

    def test_lsof_finding_a_connection_to_this_machine(self):
        self.assertEqual(self.lsof(0, "p77\nn127.0.0.1:5->127.0.0.1:443\nn[::1]:6->[::1]:443\n"),
                         ([], None, ["127.0.0.1", "::1"]))

    def test_lsof_finding_nothing_is_an_answer(self):
        self.assertEqual(self.lsof(1), ([], None, []))

    def test_lsof_failing_is_a_naming_error(self):
        names, why, here = self.lsof(1, err="lsof: WARNING: can't stat() vmhgfs file system")
        self.assertEqual((names, here), ([], []))
        self.assertIn("lsof exited 1", why)
        names, why, here = self.lsof(2, out="p77\nn127.0.0.1:5->127.0.0.1:443\n", err="lsof: illegal option")
        self.assertEqual((names, here), ([], []))
        self.assertIn("lsof exited 2", why)

    def test_a_stream_that_dies_right_after_the_start_canary_is_unavailable(self):
        class Died:
            stdout = io.BytesIO(b"")
            pid = 0
            returncode = 3

            def poll(self):
                return 3

        with mock.patch.object(egress.sys, "platform", "darwin"), \
                mock.patch.object(egress.os, "access", return_value=True), \
                mock.patch.object(egress.subprocess, "Popen", return_value=Died()), \
                mock.patch.object(self.m, "_attached", return_value=True), \
                mock.patch.object(self.m, "_start_beats"), \
                mock.patch.object(self.m, "_canary_seen", return_value=True):
            why = self.m.start()
        self.assertIn("exited with 3 right after the start canary", why or "")
        self.assertIsNone(self.m.started_at)
        self.assertEqual(self.m.finish()["verdict"], "unmeasured")


class CanaryIdentity(unittest.TestCase):
    def test_an_earlier_canarys_report_never_proves_a_later_one(self):
        # The start canary ran as pid 500 and was seen; macOS gives the end canary pid 500 again, and
        # no report of the end canary arrives. The end must not count as proved (the #1571 review).
        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 0.3)
            with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
                m.canaries_seen.update(m._fire_canary())  # the start canary's whole round, seen
                self.assertFalse(m._canary_seen())
            self.assertGreater(m.canaries_fired, 1)
            with open(m.canary_profile) as f:
                self.assertIn(m.canary_tag + "-%d" % m.canaries_fired, f.read())


class StopBudget(unittest.TestCase):
    def test_a_stop_waits_long_enough_to_settle_egress(self):
        # Waiting less than the egress monitor's own finish can take would report a supervisor that
        # is still settling egress as hung (the #1571 review).
        t = {"stop_s": 10, "egress_s": 30}
        self.assertGreaterEqual(run_session.stop_wait_s(t), 2 * 10 + egress.finish_budget_s(30))
        self.assertGreaterEqual(egress.finish_budget_s(30), 30 + egress.CANARY_RUN_MAX_S + 2 * egress.STREAM_STOP_S)

    def test_the_budget_covers_the_test_connections_at_the_end_of_a_run(self):
        # finish stops the heartbeat (which may be mid connection), makes one more, waits for late
        # reports and ends the beat program, all before the stream is stopped (claude-config#3576).
        beats = 2 * egress.BEAT_RUN_MAX_S + egress.SETTLE_S + egress.BEAT_STOP_S
        self.assertGreaterEqual(egress.finish_budget_s(30), 30 + egress.CANARY_RUN_MAX_S + 2 * egress.STREAM_STOP_S + beats)

    def test_the_budget_covers_a_whole_round_of_canaries_and_the_test_connections_together(self):
        # A finish can need both the three processes of a round and the test connections, so the
        # budget covers the two together.
        beats = 2 * egress.BEAT_RUN_MAX_S + egress.SETTLE_S + egress.BEAT_STOP_S
        self.assertEqual(len(egress.CANARY_PARTS), 3)
        self.assertGreaterEqual(egress.finish_budget_s(30),
                                30 + 3 * egress.CANARY_RUN_MAX_S + 2 * egress.STREAM_STOP_S + beats)

    def test_the_budget_covers_the_wait_for_reports_the_ledger_still_shows_outstanding(self):
        # After its own reports have settled, finish waits as long again for a drive call's or
        # another run's (claude-config#3576).
        beats = 2 * egress.BEAT_RUN_MAX_S + 1 + 2 * egress.SETTLE_S + egress.BEAT_STOP_S
        self.assertGreaterEqual(egress.BEAT_FINISH_S, beats)
        self.assertGreaterEqual(egress.finish_budget_s(30), 30 + egress.CANARY_RUN_MAX_S + 3 * egress.STREAM_STOP_S + beats)

    def test_the_budget_covers_the_wait_on_the_kernels_connection_log(self):
        # After its reports have settled, finish waits as long for the last test connection's line
        # in the kernel's log, and reads the kernel's settings and this Mac's IPv6 routes again once
        # the stream has ended (claude-config#5236).
        kernel = egress.SETTLE_S + egress.SYSCTL_MAX_S + egress.NETSTAT_MAX_S
        self.assertGreaterEqual(egress.KERNEL_FINISH_S, kernel)
        self.assertGreaterEqual(egress.finish_budget_s(30), 30 + 3 * egress.CANARY_RUN_MAX_S + 3 * egress.STREAM_STOP_S
                                + egress.BEAT_FINISH_S + kernel)

    def test_a_stopped_heartbeat_is_waited_for_through_its_test_connection_and_the_look_at_the_routes_after_it(self):
        # One turn of the heartbeat is a test connection and then a reading of this Mac's IPv6
        # routes, each with a limit of its own, and a stop can come at the start of one.
        turn = egress.BEAT_RUN_MAX_S + egress.NETSTAT_MAX_S
        waited = []

        class Heartbeat:
            def join(self, timeout=None):
                waited.append(timeout)

        with tempfile.TemporaryDirectory() as tmp:
            m = egress.Monitor(tmp, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
            m.beat_thread = Heartbeat()
            m._stop_heartbeat()
        self.assertEqual(len(waited), 1)
        self.assertGreater(waited[0], turn)
        # And the finish, which then makes one more test connection, has room for both.
        self.assertGreaterEqual(egress.BEAT_FINISH_S, turn + egress.BEAT_RUN_MAX_S + 2 * egress.SETTLE_S + egress.BEAT_STOP_S)

    def test_a_copy_of_areas_json_from_before_egress_s_still_has_a_budget(self):
        self.assertGreater(run_session.stop_wait_s({"stop_s": 10}), 2 * 10 + 30)


class FakeEnding:
    """A report stream whose ending the test sets: `early` is what poll() says before anything stops
    it, `status` how it ends once stopped, and `hangs` makes a timed wait run out."""

    def __init__(self, early=None, status=-15, hangs=False):
        self.pid, self.early, self.status, self.hangs = 4321, early, status, hangs

    def poll(self):
        return self.early

    def wait(self, timeout=None):
        if self.hangs and timeout is not None:
            raise egress.subprocess.TimeoutExpired("log", timeout)
        self.early = self.status
        return self.status


class StreamEnding(unittest.TestCase):
    """How the report stream ended is read and kept when it is stopped (claude-config#3663), and
    it changes nothing about the verdict."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)

    def tearDown(self):
        self.tmp.cleanup()

    def stop(self, stream):
        self.m.proc = stream
        with mock.patch.object(egress.os, "killpg") as killpg:
            self.m.stop_stream()
        return killpg

    def ended_events(self):
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            return [json.loads(line) for line in f if '"stream-ended"' in line]

    def test_a_stream_it_stops_is_read_as_it_ends(self):
        killpg = self.stop(FakeEnding(status=-15))
        self.assertEqual(self.m.stream_exit, {"exit": -15, "early": False, "killed": False})
        self.assertEqual(killpg.call_args_list, [mock.call(4321, egress.signal.SIGTERM)])
        self.assertEqual([(e["exit"], e["early"], e["killed"]) for e in self.ended_events()], [(-15, False, False)])

    def test_a_stream_that_had_ended_by_itself_is_kept_as_such(self):
        killpg = self.stop(FakeEnding(early=1))
        self.assertEqual(self.m.stream_exit, {"exit": 1, "early": True, "killed": False})
        killpg.assert_not_called()

    def test_a_stream_that_will_not_end_is_killed_and_read(self):
        stream = FakeEnding(status=-9, hangs=True)
        self.m.proc = stream
        with mock.patch.object(egress.os, "killpg") as killpg:
            with mock.patch.object(stream, "wait", side_effect=[egress.subprocess.TimeoutExpired("log", 1), -9]):
                self.m.stop_stream()
        self.assertEqual(self.m.stream_exit, {"exit": -9, "early": False, "killed": True})
        self.assertEqual(killpg.call_args_list[-1], mock.call(4321, egress.signal.SIGKILL))

    def test_a_second_stop_keeps_the_first_reading(self):
        stream = FakeEnding(status=-15)
        self.stop(stream)
        self.stop(stream)  # finish() stops the stream again in its finally
        self.assertEqual(self.m.stream_exit, {"exit": -15, "early": False, "killed": False})
        self.assertEqual(len(self.ended_events()), 1)

    def test_the_verdict_is_the_same_however_the_stream_ended(self):
        verdicts = []
        for stream in (FakeEnding(status=-15), FakeEnding(early=1), FakeEnding(early=0)):
            m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
            fired(m, 1)
            m.beats[0]["seen"] = True
            m.started_at = "2026-11-26T10:00:00Z"
            m.proc = stream
            with mock.patch.object(m, "_last_beat"), mock.patch.object(m, "_canary_seen", return_value=True), \
                    mock.patch.object(m, "_settle"), mock.patch.object(m, "_stop_beats"), \
                    mock.patch.object(egress.os, "killpg"), \
                    mock.patch.object(egress.v, "utc_now", return_value="2026-11-26T10:05:00Z"):
                verdicts.append(m.finish())  # the clock is set, so a second ticking over cannot differ
        self.assertEqual(verdicts[0]["verdict"], "clean")
        self.assertEqual(verdicts[1], verdicts[0])
        self.assertEqual(verdicts[2], verdicts[0])


OTHER = "20261023T230100Z-7654321-fedcba"


class Clock:
    """A clock the test sets: a nap moves it on and waits for nothing (L524)."""

    def __init__(self):
        self.at, self.naps, self.on_nap = egress.time.time(), 0, None

    def now(self):
        return self.at

    def nap(self, seconds):
        self.at += seconds
        self.naps += 1
        if self.on_nap:
            self.on_nap()


class TheMacsLedger(unittest.TestCase):
    """What a run cannot see from its own heartbeat (claude-config#3576): a report withheld beside a
    drive call, which another process makes, and one withheld from another run on this Mac, whose
    test connections draw on the same kernel limit. Each test connection is written to a ledger
    when it is made and again when its report arrives, and a run reads its own drive calls and
    every other run's lines there before it may read clean. The report stream, the drive helper's
    sandbox and the clock are all set here: nothing depends on what this Mac withholds."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        env = mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.tmp.name, "ledger"))
        env.start()
        self.addCleanup(env.stop)
        self.rdir = os.path.join(self.tmp.name, "receipts", "receipt")
        os.makedirs(self.rdir)
        self.m = egress.Monitor(self.rdir, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
        self.clock = Clock()
        self.m.clock, self.m.nap = self.clock.now, self.clock.nap
        self.m.measured_since = self.clock.at - 60
        fired(self.m, 1)
        self.m.beats[0]["seen"] = True  # this run's own heartbeat was reported in full
        self.ran = []
        self.folder = egress.run_folder(RID)
        os.makedirs(self.folder)
        with open(egress.beat_program_path(self.folder), "w") as f:  # stands in for the run's beat program
            f.write("stand in\n")
        os.chmod(egress.beat_program_path(self.folder), 0o700)

    def read(self, lines, names=None):
        self.m.proc = FakeStream(lines)
        with mock.patch.object(self.m, "_name", side_effect=lambda pid, port: ((names or {}).get(pid, []), None, [])):
            self.m._read()

    def helper(self, exit_status=0, said="", out=""):
        def run(argv, **kwargs):
            with open(argv[2]) as f:
                self.ran.append({"argv": argv, "profile": f.read(), "ledger": egress.ledger_read(self.m.ledger)})
            return egress.subprocess.CompletedProcess(argv, exit_status, out, said)
        return run

    def drive_beat(self, side, call="77-1", run=None):
        """One test connection beside a drive call, made as run_session's drive makes it, and its tag."""
        egress.drive_beat(RID, self.m.ledger, "/stand/in/sandbox-exec", call, side, run=run or self.helper())
        return "%s-drive-%s-%s" % (self.m.tag, call, side)

    def other_run(self, *lines, rid=OTHER):
        for key, event, ago in lines:
            egress.ledger_write(egress.ledger_path(rid), key, event, now=lambda: self.clock.at - ago)

    def beat_program(self, loop):
        """Start the monitor's beat program as a /bin/sh loop, as BeatProgram does, with no beat made yet."""
        def made():
            with open(self.m.beat_program, "w") as f:
                f.write("stand in\n")

        self.m.beats = []
        self.addCleanup(self.m._stop_beats)
        with mock.patch.object(self.m, "_make_beat_program", side_effect=made), \
                mock.patch.object(self.m, "_beat_argv", return_value=["/bin/sh", "-c", loop]):
            self.m._start_beats()

    def judged(self):
        self.m._read_ledgers()
        return self.m.judge()

    # -- a drive call ------------------------------------------------------------------------------

    def test_a_drive_test_connection_is_recorded_before_it_is_made_and_runs_the_beat_program(self):
        tag = self.drive_beat("before")
        (ran,) = self.ran
        self.assertEqual(ran["argv"][:2] + ran["argv"][3:],
                         ["/stand/in/sandbox-exec", "-f", egress.beat_program_path(self.folder), "-c", egress.ATTACH_SAYING_PID])
        self.assertEqual(os.path.dirname(ran["argv"][2]), self.folder, "its profile is kept beside the program it runs")
        self.assertTrue(egress.ATTACH_SAYING_PID.endswith(egress.ATTACH), "it makes the same connection the attach canary does")
        self.assertEqual(ran["profile"], egress.profile_text(tag))
        self.assertIn('(deny file-write* (subpath "%s"))\n' % os.path.realpath(os.path.dirname(self.m.ledger)), ran["profile"])
        self.assertIsNotNone(ran["ledger"]["drive-77-1-before"]["fired"], "it connected before it was recorded")
        self.assertFalse(os.path.exists(ran["argv"][2]), "the test connection's profile was left behind")

    def test_a_drive_test_connections_profile_names_the_folder_of_the_ledger_it_was_handed(self):
        # A drive call may run under another environment than the supervisor: the ledger it writes
        # is the one the receipt names, and that folder is the one its profile refuses writes to.
        with mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.tmp.name, "another-folder")):
            self.drive_beat("before")
        (ran,) = self.ran
        self.assertIn('(deny file-write* (subpath "%s"))\n' % os.path.realpath(os.path.dirname(self.m.ledger)), ran["profile"])
        self.assertNotIn("another-folder", ran["profile"])

    def ledger_lines(self):
        with open(self.m.ledger) as f:
            return [json.loads(line) for line in f]

    def test_a_drive_test_connection_says_which_process_made_it_in_a_line_that_counts_as_no_connection(self):
        # For the reader of the kernel's connection log, which knows a connection by its pid alone.
        self.drive_beat("before", run=self.helper(out="701\n"))
        said = [(e["k"], e["e"], e.get("pid")) for e in self.ledger_lines()]
        self.assertEqual(said, [("drive-77-1-before", "fired", None), ("drive-77-1-before-pid", "pid", 701)])
        self.assertEqual(list(egress.ledger_read(self.m.ledger)), ["drive-77-1-before"])
        self.read([])
        self.logged(0)
        self.assertEqual(self.judged()["ledger"]["drive_beats"]["fired"], 1)

    def test_a_drive_test_connection_whose_pid_could_not_be_written_is_still_one_that_was_made(self):
        write = egress.ledger_write

        def full(path, key, event, why=None, **kw):
            if key.endswith(egress.PID_SAID):
                raise OSError("no space left on device")
            return write(path, key, event, why, **kw)
        with mock.patch.object(egress, "ledger_write", side_effect=full):
            why = egress.drive_beat(RID, self.m.ledger, "/stand/in/sandbox-exec", "77-1", "before",
                                    run=self.helper(out="701\n"))
        self.assertIsNone(why)
        self.assertIsNone(egress.ledger_read(self.m.ledger)["drive-77-1-before"]["end"])

    def test_a_drive_test_connection_that_said_no_pid_writes_no_pid_line(self):
        self.drive_beat("before", run=self.helper(out="not a pid\n"))
        self.assertEqual([e["k"] for e in self.ledger_lines()], ["drive-77-1-before"])

    def logged(self, calls):
        """The harness's own log of the drive calls that ended, one line each, in the folder the runner keeps for the run (kept)."""
        os.makedirs(egress.kept_folder(self.rdir), exist_ok=True)
        with open(self.m.drives, "w") as f:
            f.write('{"area": "invoices", "exit": 0}\n' * calls)

    def test_drive_calls_whose_test_connections_were_all_reported_read_clean(self):
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat"),
                   report(901, 9, self.drive_beat("after"), process="egress-beat")])
        self.logged(1)
        out = self.judged()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["ledger"]["drive_beats"],
                         {"fired": 2, "reported": 2, "unmade": 0, "unclosed": 0, "failure": None})
        self.assertEqual((out["destinations"], out["unnamed"]), ([], []), "a test connection was read as the helper's")
        self.assertEqual(self.clock.naps, 0, "nothing was outstanding, and it waited all the same")

    def test_a_drive_test_connection_never_reported_is_unmeasured(self):
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat")])
        self.drive_beat("after")
        began = self.clock.at
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("this Mac did not report every connection it was asked to report", out["why"])
        self.assertIn("1 of the 2 test connections made around drive calls", out["why"])
        self.assertIn("cannot be trusted", out["why"])
        self.assertEqual((out["ledger"]["drive_beats"]["fired"], out["ledger"]["drive_beats"]["reported"]), (2, 1))
        # A report that is only late is waited for, on the clock, and never past SETTLE_S.
        self.assertGreaterEqual(self.clock.at - began, egress.SETTLE_S)
        self.assertLess(self.clock.at - began, egress.SETTLE_S + 1)

    def test_a_drive_report_that_is_only_late_is_waited_for(self):
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat")])
        late = report(901, 9, self.drive_beat("after"), process="egress-beat")
        self.clock.on_nap = lambda: self.clock.naps == 3 and self.read([late])
        out = self.judged()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(self.clock.naps, 3)

    def test_a_drive_call_with_no_test_connection_after_it_is_unmeasured(self):
        # The helper was still running when the run ended, or its harness was killed: nothing closes it.
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat")])
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("1 drive call had no test connection after it", out["why"])
        self.assertEqual(out["ledger"]["drive_beats"]["unclosed"], 1)

    def test_a_drive_call_the_harness_logged_that_left_no_test_connection_is_unmeasured(self):
        # Two calls ended and one wrote its test connections: the other's harness could not write here.
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat"),
                   report(901, 9, self.drive_beat("after"), process="egress-beat")])
        self.logged(2)
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("1 drive call had no test connection after it", out["why"])
        self.assertEqual(out["ledger"]["drive_beats"]["unclosed"], 1)
        self.assertEqual(self.clock.naps, 0, "there was no report to wait for")

    def test_a_logged_drive_call_with_only_its_first_test_connection_is_counted_once(self):
        # Its harness could not write the second: the call is in the log and half in the ledger.
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat")])
        self.logged(1)
        out = self.judged()
        self.assertEqual(out["ledger"]["drive_beats"]["unclosed"], 1)
        self.assertIn("1 drive call had no test connection after it", out["why"])

    def test_a_drive_test_connection_that_could_not_be_made_is_unmeasured(self):
        self.read([report(900, 9, self.drive_beat("before"), process="egress-beat")])
        self.drive_beat("after", run=self.helper(126, "egress-beat: cannot execute"))
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("a test connection around a drive call could not be made", out["why"])
        self.assertIn("exit 126: egress-beat: cannot execute", out["why"])
        self.assertEqual(out["ledger"]["drive_beats"]["unmade"], 1)
        self.assertEqual(self.clock.naps, 0, "a connection that was never made was waited for")

    def test_a_drive_test_connection_whose_program_cannot_run_is_unmeasured(self):
        def gone(argv, **kwargs):
            raise FileNotFoundError(2, "No such file or directory", argv[3])

        self.drive_beat("before", run=gone)
        self.assertIn("could not be made", self.judged()["why"])
        self.assertEqual(egress.ledger_read(self.m.ledger)["drive-77-1-before"]["end"], "unmade")

    def test_a_drive_test_connection_with_no_beat_program_to_run_is_not_tried(self):
        # The run's beat program is gone once its monitor's test connections have failed.
        os.unlink(egress.beat_program_path(self.folder))
        # And nothing beside the receipt stands in for it: serve and the drive helper write there.
        with open(os.path.join(self.rdir, "egress-beat"), "w") as f:
            f.write("#!/bin/sh\necho 4242\n")
        os.chmod(os.path.join(self.rdir, "egress-beat"), 0o700)
        self.drive_beat("before")
        self.assertEqual(self.ran, [], "it was run with no program to run")
        rec = egress.ledger_read(self.m.ledger)["drive-77-1-before"]
        self.assertEqual(rec["end"], "unmade")
        self.assertIn("is not there to run", rec["why"])

    def test_a_test_connection_that_ran_and_failed_may_have_connected(self):
        # Only one that never ran is taken back. One that ran and exited badly, or was cut off, may
        # have connected: the others on this Mac must count it unless its report arrives.
        self.drive_beat("before", run=self.helper(1, "connect: Network is unreachable"))
        self.assertEqual(egress.ledger_read(self.m.ledger)["drive-77-1-before"]["end"], "failed")

        def cut_off(argv, **kwargs):
            raise egress.subprocess.TimeoutExpired(argv, egress.BEAT_RUN_MAX_S)

        self.drive_beat("after", run=cut_off)
        self.assertEqual(egress.ledger_read(self.m.ledger)["drive-77-1-after"]["end"], "failed")
        out = self.judged()
        self.assertEqual((out["verdict"], out["ledger"]["drive_beats"]["unmade"]), ("unmeasured", 2), out)
        self.assertIn("could not be made", out["why"])

    def test_another_runs_failed_test_connection_counts_unless_its_report_arrived(self):
        self.other_run(("drive-1-1-before", "fired", 30), ("drive-1-1-before", "failed", 30),
                       ("drive-1-1-after", "fired", 20), ("drive-1-1-after", "seen", 20), ("drive-1-1-after", "failed", 20))
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual(out["ledger"]["other_runs"]["unreported"], 1)
        self.assertEqual(self.clock.naps, 0, "a connection that had failed was waited for")

    # -- another run on this Mac -------------------------------------------------------------------

    def test_another_runs_unreported_test_connection_during_this_run_is_unmeasured(self):
        # The other run's heartbeat and canary took withheld reports; this run's own were all reported.
        self.other_run(("beat-1", "fired", 30), ("beat-1", "seen", 30), ("beat-2", "fired", 29),
                       ("canary-1", "fired", 28))
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("this Mac did not report every connection it was asked to report", out["why"])
        self.assertIn("2 that other verification runs on this Mac made meanwhile never reported", out["why"])
        self.assertIn("the limit on reports is one for the whole Mac", out["why"])
        self.assertIn("cannot be trusted", out["why"])
        self.assertEqual(out["ledger"]["other_runs"], {"runs": 1, "unreported": 2, "from": [OTHER], "failure": None})
        self.assertEqual(self.clock.naps, 0, "reports long overdue were waited for again")

    def test_other_runs_whose_test_connections_were_all_reported_leave_this_run_clean(self):
        self.other_run(("beat-1", "fired", 30), ("beat-1", "seen", 30), ("beat-2", "fired", 20), ("beat-2", "unmade", 20))
        self.other_run(("canary-1", "fired", 10), ("canary-1", "seen", 10), rid="20261023T230200Z-1111111-aaaaaa")
        out = self.judged()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["ledger"]["other_runs"], {"runs": 2, "unreported": 0, "from": [], "failure": None})

    def test_another_runs_unreported_test_connection_outside_this_run_is_not_counted(self):
        # Both ways (L497): one made before this run began to measure, one after it had stopped.
        self.other_run(("beat-1", "fired", 61), ("beat-2", "fired", 30), ("beat-2", "seen", 30), ("beat-3", "fired", -1))
        out = self.judged()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["ledger"]["other_runs"]["unreported"], 0)

    def test_another_runs_late_report_is_waited_for(self):
        self.other_run(("beat-1", "fired", 0))
        self.clock.on_nap = lambda: self.clock.naps == 2 and self.other_run(("beat-1", "seen", 0))
        self.assertEqual(self.judged()["verdict"], "clean")

    def test_another_runs_record_that_cannot_be_read_is_unmeasured(self):
        os.makedirs(os.path.dirname(self.m.ledger), exist_ok=True)
        with open(egress.ledger_path(OTHER), "w") as f:
            f.write('{"k": "beat-1", "e": "fired", "t": "not a time"}\n')
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("the record another verification run on this Mac kept of its test connections could not be read",
                      out["why"])
        self.assertIn(egress.ledger_path(OTHER), out["ledger"]["other_runs"]["failure"])

    def test_a_record_last_written_before_this_run_began_is_not_read(self):
        os.makedirs(os.path.dirname(self.m.ledger), exist_ok=True)
        with open(egress.ledger_path(OTHER), "w") as f:
            f.write("not a record\n")
        os.utime(egress.ledger_path(OTHER), (self.m.measured_since - 60, self.m.measured_since - 60))
        self.assertEqual(self.judged()["verdict"], "clean")

    def test_a_seen_outside_connection_stays_not_clean_beside_another_runs_gap(self):
        self.other_run(("beat-1", "fired", 30))
        self.read([report(700, 443, self.m.tag)], {700: ["203.0.113.7"]})
        out = self.judged()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.7 port 443", out["why"])
        self.assertIn("there may have been more", out["why"])
        self.assertIn("other verification runs on this Mac", out["why"])

    # -- what this monitor writes for the others ---------------------------------------------------

    def test_the_monitor_records_each_test_connection_and_canary_it_makes_and_each_report(self):
        self.beat_program(SH_LOOP_OK)
        self.m._beat()
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
            serve, drive, own = self.m._fire_canary()
        # A round of canaries is three connections (claude-config#3319), each written under a key of
        # its own, and each marked only by the line its profile is written to produce.
        self.read([beat_report(self.m, 1), report(501, 9, serve, process="Python"),
                   report(502, 443, drive, process="Python"), refusal(503, own, process="Python")])
        recs = egress.ledger_read(self.m.ledger)
        self.assertEqual({k: r["end"] for k, r in recs.items()},
                         {"beat-1": "seen", "beat-2": None, "canary-1": "seen", "canary-1-drive": "seen",
                          "canary-1-self-refused": "seen"})
        self.assertEqual([r["fired"] for r in recs.values()], [self.clock.at] * 5)

    def test_a_canary_line_of_the_wrong_kind_is_not_written_to_the_ledger_as_its_report(self):
        # A refusal under the tag of a canary that must be let through, and a report under the tag
        # of the one that must be refused, prove nothing here, so no other run reads them as arrived.
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
            serve, drive, own = self.m._fire_canary()
        self.read([refusal(502, drive, process="Python"), report(503, 443, own, process="Python")])
        recs = egress.ledger_read(self.m.ledger)
        self.assertEqual({k: r["end"] for k, r in recs.items()},
                         {"canary-1": None, "canary-1-drive": None, "canary-1-self-refused": None})

    def test_a_canary_that_never_ran_is_taken_back_and_one_that_may_have_connected_is_not(self):
        # Left as fired, a canary that never ran would read to every other run as a report withheld.
        # One that ran and was cut off may have connected, so it stays: unmeasured is the safe error.
        cut_off = egress.subprocess.TimeoutExpired("sandbox-exec", egress.CANARY_RUN_MAX_S)
        for fault in (FileNotFoundError(2, "No such file or directory"), cut_off):
            with mock.patch.object(egress.subprocess, "run", side_effect=fault), self.assertRaises(egress.Unavailable):
                self.m._fire_canary()
        recs = egress.ledger_read(self.m.ledger)
        self.assertEqual({k: r["end"] for k, r in recs.items()}, {"canary-1": "unmade", "canary-2": None})

    def test_a_test_connection_the_beat_program_failed_at_is_recorded_as_failed(self):
        # It was told to connect and said it could not: the attempt may still have drawn a report.
        self.beat_program(SH_LOOP_REFUSED)
        self.assertEqual(egress.ledger_read(self.m.ledger)["beat-1"]["end"], "failed")

    def test_a_ledger_that_cannot_be_written_is_unmeasured(self):
        shutil.rmtree(os.path.join(self.tmp.name, "ledger"))
        with open(os.path.join(self.tmp.name, "ledger"), "w") as f:
            f.write("a file where the ledger's folder should be\n")
        self.m._ledger("beat-1", "fired")
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("the monitor could not record its test connections", out["why"])
        self.assertIn(self.m.ledger, out["ledger"]["failure"])

    def test_records_older_than_a_day_are_removed_and_newer_ones_kept(self):
        self.other_run(("beat-1", "fired", 0))
        self.other_run(("beat-1", "fired", 0), rid="20261022T230200Z-1111111-aaaaaa")
        old = egress.ledger_path("20261022T230200Z-1111111-aaaaaa")
        os.utime(old, (self.clock.at - egress.LEDGER_KEPT_S - 60, self.clock.at - egress.LEDGER_KEPT_S - 60))
        stray = os.path.join(os.path.dirname(old), "not-a-run.jsonl")  # as old, and no run's: never removed
        with open(stray, "w") as f:
            f.write("somebody else's file\n")
        os.utime(stray, (self.clock.at - egress.LEDGER_KEPT_S - 60, self.clock.at - egress.LEDGER_KEPT_S - 60))
        self.m._prune_ledgers()
        self.assertEqual(sorted(os.listdir(os.path.dirname(old))), [RID + ".run", OTHER + ".jsonl", "not-a-run.jsonl"])
        self.assertEqual(self.judged()["ledger"]["other_runs"]["failure"], None, "a file that is no run's was read")

    def aged(self, path):
        os.utime(path, (self.clock.at - egress.LEDGER_KEPT_S - 60, self.clock.at - egress.LEDGER_KEPT_S - 60))

    def test_a_runs_own_folder_is_removed_with_its_record_and_kept_while_that_is_written(self):
        # A run killed outright leaves its folder, and the beat program in it, for the next monitor.
        gone, never, strays = "20261022T230200Z-1111111-aaaaaa", "20261022T230300Z-2222222-bbbbbb", "not-a-run.run"
        for rid in (gone, OTHER, never):
            os.makedirs(egress.run_folder(rid))
            with open(egress.beat_program_path(egress.run_folder(rid)), "w") as f:
                f.write("stand in\n")
        os.makedirs(os.path.join(os.path.dirname(self.m.ledger), strays))
        self.other_run(("beat-1", "fired", 0))  # OTHER is still measuring
        self.other_run(("beat-1", "fired", 0), rid=gone)
        for path in (egress.ledger_path(gone), egress.run_folder(gone), egress.run_folder(OTHER), egress.run_folder(never),
                     os.path.join(os.path.dirname(self.m.ledger), strays), self.folder):
            self.aged(path)
        self.m._prune_ledgers()
        self.assertEqual(sorted(os.listdir(os.path.dirname(self.m.ledger))),
                         [RID + ".run", OTHER + ".jsonl", OTHER + ".run", strays])

    def test_a_runs_own_folder_made_within_the_day_is_kept_though_it_has_no_record_yet(self):
        # Another run that is starting: its folder is made before its first line is written.
        starting = "20261022T230300Z-2222222-bbbbbb"
        os.makedirs(egress.run_folder(starting))
        os.utime(egress.run_folder(starting), (self.clock.at - 60, self.clock.at - 60))
        self.m._prune_ledgers()
        self.assertTrue(os.path.isdir(egress.run_folder(starting)))

    def test_a_record_another_monitor_removed_first_does_not_end_the_removal_of_the_rest(self):
        old = [egress.ledger_path("20261022T23020%dZ-1111111-aaaaaa" % i) for i in (1, 2)]
        for path in old:
            egress.ledger_write(path, "beat-1", "fired")
            os.utime(path, (self.clock.at - egress.LEDGER_KEPT_S - 60, self.clock.at - egress.LEDGER_KEPT_S - 60))
        really_unlink = os.unlink

        def unlink(path):
            really_unlink(path)
            if path == old[0]:  # gone as this monitor reached for it, as when two start together
                raise FileNotFoundError(2, "No such file or directory", path)

        with mock.patch.object(egress.os, "unlink", unlink):
            self.m._prune_ledgers()
        self.assertEqual([p for p in old if os.path.exists(p)], [])

    def test_this_runs_own_record_that_cannot_be_read_back_is_unmeasured(self):
        # A time no clock gave: nothing may wait on it, and nothing in the file can be trusted.
        os.makedirs(os.path.dirname(self.m.ledger), exist_ok=True)
        with open(self.m.ledger, "w") as f:
            f.write('{"k": "drive-77-1-before", "e": "fired", "t": 1e999}\n')
        began = self.clock.at
        out = self.judged()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("could not read them back", out["why"])
        self.assertIn(self.m.ledger, out["ledger"]["failure"])
        self.assertLess(self.clock.at - began, egress.SETTLE_S + 1)

    def test_finish_reads_the_ledger_before_it_judges(self):
        self.other_run(("beat-1", "fired", 30))
        self.m.started_at = "2026-11-26T10:00:00Z"
        self.m.proc = FakeEnding()
        with mock.patch.object(self.m, "_last_beat"), mock.patch.object(self.m, "_canary_seen", return_value=True), \
                mock.patch.object(self.m, "_settle"), mock.patch.object(self.m, "_stop_beats"), \
                mock.patch.object(egress.os, "killpg"):
            out = self.m.finish()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual(out["ledger"]["other_runs"]["unreported"], 1)

    # -- a test connection asked for at a moment of the supervisor's choosing ------------------------

    def test_a_test_connection_can_be_asked_for_at_any_moment(self):
        self.beat_program(SH_LOOP_OK)
        self.m.beat_now()
        self.m.beat_now()
        self.assertEqual([b["beat"] for b in self.m.beats], [1, 2, 3])
        self.assertIsNone(self.m.beat_failure)

    def test_a_test_connection_asked_for_and_not_made_is_the_runs_reason_and_never_raises(self):
        with open(self.m.beat_program, "w") as f:
            f.write("stand in\n")
        self.m.beat_proc = children.start(self, ["/bin/sh", "-c", "exit 3"], stdin=subprocess.PIPE,
                                          stdout=subprocess.PIPE, bufsize=0)
        self.m.beat_proc.wait()
        self.m.beat_now()
        self.assertIn("the beat program", self.m.beat_failure or "")
        self.assertEqual(self.m.judge()["verdict"], "unmeasured")

    def test_a_monitor_whose_test_connections_already_failed_is_asked_for_no_more(self):
        self.m.beat_failure = "the copy of /bin/bash could not be signed ad hoc"
        self.m.beat_now()
        self.assertEqual(len(self.m.beats), 1)
        self.assertEqual(self.m.beat_failure, "the copy of /bin/bash could not be signed ad hoc")


class TheRunsOwnFolder(unittest.TestCase):
    """What a run's harness hands the sandbox and then trusts is kept where nothing under the run's
    profiles can write (claude-config#5267): every profile, the beat program and the word of what
    a drive call runs under, in a folder of the run's own inside the ledger's. The receipt folder
    is serve's and the drive helper's to write in, so nothing kept there is run or believed. The
    same against a real sandbox is LedgerClosedTests and EgressTests in test_run_session_egress.py."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        env = mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.tmp.name, "ledger"))
        env.start()
        self.addCleanup(env.stop)
        # The stream here is a stand in with no process, so nothing in a test may signal one.
        killpg = mock.patch.object(egress.os, "killpg")
        killpg.start()
        self.addCleanup(killpg.stop)
        self.rdir = os.path.join(self.tmp.name, "receipts", "receipt")
        os.makedirs(self.rdir)
        self.m = egress.Monitor(self.rdir, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
        self.addCleanup(self.m.stop_stream)
        self.folder = egress.run_folder(RID)

    def start(self, canary=True, opened=None):
        """Start the monitor with a stand in for everything it runs: one that goes live, unless its
        canary is never seen. `opened` stands in for os.open()."""
        def run(cmd, **kw):
            if cmd[-2:] == ["-c", egress.ATTACH_SAYING_PID]:
                return egress.subprocess.CompletedProcess(cmd, 0, "640\n", "")
            return canary_runs()(cmd, **kw)

        m, stream = self.m, FakeEnding()  # still running, as the stream of a monitor that starts is
        stream.stdout = io.BytesIO(b"")
        with mock.patch.object(egress.sys, "platform", "darwin"), mock.patch.object(egress.os, "access", return_value=True), \
                mock.patch.object(egress, "resolve", return_value=({}, [])), \
                mock.patch.object(egress.os, "open", side_effect=opened or os.open), \
                mock.patch.object(egress.subprocess, "Popen", return_value=stream), \
                mock.patch.object(m, "_attached", side_effect=lambda: bool(m._fire_attach())), \
                mock.patch.object(m.kernel, "start"), mock.patch.object(m, "_start_beats"), \
                mock.patch.object(m, "_canary_seen", side_effect=lambda: canary and bool(m._fire_canary())), \
                mock.patch.object(m, "_start_heartbeat"), mock.patch.object(egress.subprocess, "run", side_effect=run):
            return m.start()

    def test_the_runs_own_folder_is_inside_the_ledgers_which_every_profile_refuses_writes_under(self):
        ledgers = os.path.dirname(self.m.ledger)
        self.assertEqual(self.folder, os.path.join(ledgers, RID + ".run"))
        self.assertEqual(egress.run_folder(RID, self.m.ledger), self.folder)
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            self.assertIn('(deny file-write* (subpath "%s"))\n' % os.path.realpath(ledgers), text("T"))
        os.makedirs(self.folder)
        self.assertEqual(egress.ledger_files(ledgers), [], "a run's own folder was read as a run's file")

    def test_a_folder_is_named_for_a_receipt_id_and_nothing_else(self):
        # The harness removes a beat program by this name: it must never reach outside the ledger's folder.
        for rid in ("../receipts/x", "", "a/b", RID + "/..", None):
            with self.assertRaises(ValueError):
                egress.run_folder(rid)

    def test_every_profile_and_the_beat_program_are_kept_there_and_none_beside_the_receipt(self):
        m = self.m
        for path in (m.profile, m.drive_profile, m.canary_profile, m.attach_profile, m.beat_profile, m.beat_program):
            self.assertEqual(os.path.dirname(path), self.folder, path)
        self.assertIsNone(self.start())
        self.assertEqual(sorted(os.listdir(self.folder)),
                         ["drive.json", "egress-attach.sb", "egress-canary.sb", "egress-drive.sb", "egress.sb"])
        self.assertEqual([n for n in os.listdir(self.rdir) if n.endswith(".sb") or n == "egress-beat"], [])

    def test_a_monitor_that_is_live_says_what_its_drive_calls_run_under(self):
        self.assertIsNone(egress.drive_wrap(RID), "it said so before it was live")
        self.assertIsNone(self.start())
        self.assertEqual(egress.drive_wrap(RID),
                         {"sandbox": [self.m.sandbox, "-f", self.m.drive_profile], "ledger": self.m.ledger, "beats": True})

    def test_a_monitor_that_could_not_start_says_nothing_for_its_drive_calls(self):
        with mock.patch.object(egress.sys, "platform", "linux"):
            self.assertIn("sandbox-exec", self.m.start())
        self.assertIsNone(egress.drive_wrap(RID))

    def test_a_monitor_whose_canary_was_never_seen_says_nothing_for_its_drive_calls(self):
        self.assertIn("canary", self.start(canary=False))
        self.assertIsNone(egress.drive_wrap(RID))

    def test_a_monitor_that_cannot_say_what_its_drive_calls_run_under_does_not_start(self):
        # Without its word a drive call would run under no sandbox at all.
        really_open = os.open

        def full(path, *a, **kw):
            if "drive.json" in str(path):
                raise OSError(28, "No space left on device")
            return really_open(path, *a, **kw)

        why = self.start(opened=full)
        self.assertIn("No space left on device", why or "")
        self.assertIn("drive call", why)
        self.assertIsNone(egress.drive_wrap(RID))
        self.assertEqual(self.m.finish()["verdict"], "unmeasured")

    def test_a_word_that_cannot_be_read_is_an_error_and_never_no_word(self):
        # No word means no monitor and no sandbox for a drive call, so nothing unreadable may read as none.
        os.makedirs(self.folder)
        path = os.path.join(self.folder, "drive.json")
        for text in ("", "not json", "[]", '{"sandbox": null, "ledger": "x"}', '{"sandbox": ["a", "-f"], "ledger": "x"}',
                     '{"sandbox": ["a", "-f", "b"]}', '{"sandbox": ["a", "-f", 3], "ledger": "x"}'):
            with open(path, "w") as f:
                f.write(text)
            with self.assertRaises(ValueError, msg=text):
                egress.drive_wrap(RID)
        os.unlink(path)
        os.mkdir(path)
        with self.assertRaises(ValueError):
            egress.drive_wrap(RID)

    # Serve cannot write in the run's own folder, but the harness can, and it writes by name in the
    # receipt folder, where serve can put a symlink under any of those names.

    def test_a_receipt_written_through_a_symlink_serve_left_changes_nothing_a_drive_call_runs_under(self):
        self.assertIsNone(self.start())
        said = egress.drive_wrap(RID)
        word = os.path.join(self.folder, "drive.json")
        with open(os.path.join(self.rdir, "receipt.json"), "w") as f:
            json.dump({"sandbox": ["/usr/bin/env", "-f", "/serve/wrote/this.sb"], "ledger": "/serve/wrote/this"}, f)
        os.symlink(word, os.path.join(self.rdir, "receipt.json.tmp"))
        os.makedirs(egress.kept_folder(self.rdir))
        rec = run_session.update_receipt(self.rdir, first=True, ready_at="2026-10-23T23:00:05Z")
        self.assertEqual(egress.drive_wrap(RID), said)
        self.assertFalse(os.path.islink(os.path.join(self.rdir, "receipt.json")), "the receipt is the symlink serve left")
        with open(os.path.join(self.rdir, "receipt.json")) as f:
            self.assertEqual(json.load(f), rec, "the receipt was not written")
        self.assertEqual(rec["ready_at"], "2026-10-23T23:00:05Z")

    def test_what_a_drive_call_runs_under_can_be_written_by_nothing_once_it_is_said(self):
        # Whatever name the harness opens to write, in whatever folder, it cannot be one of these.
        self.assertIsNone(self.start())
        for name in ("drive.json", "egress-drive.sb"):
            path = os.path.join(self.folder, name)
            with open(path) as f:
                before = f.read()
            self.assertEqual(os.stat(path).st_mode & 0o777, 0o400, name)
            link = os.path.join(self.rdir, "serve-left-" + name)
            os.symlink(path, link)
            for how in ("w", "a"):
                with self.assertRaises(PermissionError, msg="%s opened to %s" % (name, how)):
                    open(link, how)
            with open(path) as f:
                self.assertEqual(f.read(), before)

    def test_a_monitor_started_again_for_the_same_run_says_its_word_again(self):
        self.assertIsNone(self.start())
        self.m.stop_stream()
        self.m = egress.Monitor(self.rdir, RID, list(v.EGRESS_LOCAL_HOSTS), 30)
        self.addCleanup(self.m.stop_stream)
        self.assertIsNone(self.start())
        self.assertEqual(egress.drive_wrap(RID), dict(sandbox=[self.m.sandbox, "-f", self.m.drive_profile], ledger=self.m.ledger, beats=True))

    def test_the_beat_program_is_removed_from_the_runs_own_folder(self):
        os.makedirs(self.folder)
        with open(self.m.beat_program, "w") as f:
            f.write("stand in\n")
        self.assertIsNone(egress.remove_beat_program(self.folder))
        self.assertEqual(os.listdir(self.folder), [])
        self.assertIsNone(egress.remove_beat_program(self.folder), "one already gone is no failure")


# Run before the watcher, so the kernel cannot say when the stream exits: every registration of a
# process to watch is refused, as it would be on a kernel without that filter.
NO_PROC_EVENTS = r'''
import select
_real = select.kqueue
class _KQ:
    def __init__(self):
        self.kq = _real()
    def control(self, changes, n, timeout=None):
        if changes and any(c.filter == select.KQ_FILTER_PROC for c in changes):
            raise OSError(22, "Invalid argument")
        return self.kq.control(changes, n, timeout)
    def __getattr__(self, name):  # close, fileno and the rest, which selectors uses
        return getattr(self.kq, name)
select.kqueue = _KQ
'''
# A stream that says it is up and then waits for a signal. Its input is the watcher's /dev/null,
# so it holds nothing of the test's: it ends when the watcher ends it, and the watcher ends it when
# the test's end of the watcher's input closes, however the test ended.
WAITS = "import signal\nprint('up', flush=True)\nsignal.pause()\n"
IGNORES_TERM = "import signal\nsignal.signal(signal.SIGTERM, signal.SIG_IGN)\nprint('up', flush=True)\nsignal.pause()\n"


@unittest.skipIf(sys.platform != "darwin", "UNMEASURED, not passed: the watcher waits with a kqueue, which is macOS's")
class StreamWatcher(unittest.TestCase):
    """egress.STREAM_WATCHER run as the monitor runs it, over a stand in for `log stream`
    (claude-config#5237). The test holds the write end of the watcher's input, as the supervisor
    does, and the watcher is its own uncollected child, so its group's number is the test's to signal."""

    def watch(self, stream_program=None, stop_s=30, argv=None, prelude=""):
        argv = argv or [sys.executable, "-c", stream_program]
        return children.start(self, [sys.executable, "-I", "-S", "-c", prelude + egress.STREAM_WATCHER, str(stop_s)]
                              + argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def up(self, p):
        self.assertEqual(p.stdout.readline(), b"up\n", "the stand in stream did not start")

    def ended(self, p):
        """How the watcher ended, waited for up to WATCHER_LIMIT_S."""
        try:
            return p.wait(timeout=WATCHER_LIMIT_S)
        except subprocess.TimeoutExpired:
            self.fail("the watcher had not ended %ss later" % WATCHER_LIMIT_S)

    def test_the_streams_exit_code_is_the_watchers(self):
        p = self.watch("import sys\nsys.exit(3)\n")
        self.assertEqual(self.ended(p), 3)

    def test_a_stream_ended_by_a_signal_to_the_group_ends_the_watcher_by_the_same_signal(self):
        p = self.watch(WAITS)
        self.up(p)
        os.killpg(p.pid, signal.SIGTERM)
        self.assertEqual(self.ended(p), -signal.SIGTERM)

    def test_the_supervisor_gone_ends_the_stream(self):
        p = self.watch(WAITS)
        self.up(p)
        p.stdin.close()  # as the supervisor's death closes it
        self.assertEqual(self.ended(p), -signal.SIGTERM)
        self.assertEqual(p.stdout.read(), b"", "the stream's output pipe was held open after it ended")

    def test_a_stream_that_cannot_start_gives_127_and_says_why(self):
        p = self.watch(argv=["/nonexistent/log", "stream"])
        self.assertEqual(self.ended(p), 127)
        self.assertIn(b"the report stream /nonexistent/log could not start", p.stdout.read())

    def test_a_stream_that_ignores_sigterm_is_killed_after_the_stop_time(self):
        p = self.watch(IGNORES_TERM, stop_s=0.5)
        self.up(p)
        asked = wy.begin("egress-stop-time")
        p.stdin.close()
        self.assertEqual(self.ended(p), -signal.SIGKILL)
        ok, said = wy.at_least(asked, 0.5)
        self.assertTrue(ok, "the stream was killed before its stop time: " + said)

    def test_where_the_kernel_cannot_report_the_streams_exit_the_watcher_still_sees_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            go = os.path.join(tmp, "go")
            # The stream waits for this file to appear, up to the watcher limit, so a test that fails
            # before making it leaves nothing waiting.
            p = self.watch("import os, sys, time\nprint('up', flush=True)\nend = time.monotonic() + %r\n"
                           "while not os.path.exists(%r) and time.monotonic() < end:\n    time.sleep(0.01)\n"
                           "sys.exit(5)\n" % (WATCHER_LIMIT_S, go), prelude=NO_PROC_EVENTS)
            self.up(p)
            with open(go, "w") as f:
                f.write("go")
            self.assertEqual(self.ended(p), 5)


WATCHER_LIMIT_S = 30  # how long a watcher is waited for: a limit on the condition, never a wait


# -- the kernel's own connection log (claude-config#5236) ------------------------------------------
#
# Every line below is in a shape macOS 27.2 writes, copied from the stream with only the numbers
# changed.

def kernel_connect(pid, port, process="node", protocol="udp", family=4, local=50000, interface="", skipped=1059,
                   socket=None, error=0):
    """The kernel's line for one outgoing connect."""
    ends = "[<IPv%d-redacted>:%d<-><IPv%d-redacted>:%d] interface: %s (skipped: %d)\nso_gencnt: %d " % (
        family, local, family, port, interface, skipped, socket or (581000000 + local))
    if protocol == "udp":
        return ("udp connect: " + ends + "so_state: 0x%04x process: %s:%d bytes in/out: 0/0 pkts in/out: 0/0 error: %d"
                " so_error: 0 svc/tc: 0 flow: 0x80ac9c19" % (0 if error else 2, process, pid, error))
    return ("tcp connect outgoing: " + ends + "t_state: SYN_SENT process: %s:%d SYN in/out: 0/1 bytes in/out: 0/0"
            " pkts in/out: 0/0 rtt: 0.0 ms rttvar: 250.0 ms base_rtt: 11 ms error: %d so_error: 0 svc/tc: 0"
            " flow: 0x99aef5a4" % (process, pid, error))


def kernel_summary(pid, port, sent, packets, process="node", protocol="udp", local=50000, interface="en0", skipped=1059,
                   socket=None):
    """The kernel's line for a connection that has closed, which carries what it sent."""
    ends = "[<IPv4-redacted>:%d<-><IPv4-redacted>:%d] interface: %s (skipped: %d)\nso_gencnt: %d " % (
        local, port, interface, skipped, socket or (581000000 + local))
    if protocol == "udp":
        return ("udp_connection_summary " + ends + "so_state: 0x0002 process: %s:%d Duration: 0.000 sec Conn_Time: 0.000"
                " sec bytes in/out: 0/%d pkts in/out: 0/%d rxnospace pkts/bytes: 0/0 so_error: 0 svc/tc: 0 flow: 0xbeced31f"
                " flowctl: 0us (0x)" % (process, pid, sent, packets))
    return ("tcp_connection_summary (tcp_drop:1281)" + ends + "t_state: CLOSED process: %s:%d Duration: 0.024 sec"
            " Conn_Time: 0.011 sec bytes in/out: 301/%d pkts in/out: 1/%d pkt rxmit: 0 ooo pkts: 0 dup bytes in: 0 ACKs"
            " delayed: 0 delayed ACKs sent: 0\nrtt: 11.000 ms rttvar: 4.125 ms base rtt: 11 ms so_error: 0 svc/tc: 0"
            " flow: 0xba5ae33a" % (process, pid, sent, packets))


def kline(message):
    return json.dumps({"eventMessage": message}).encode() + b"\n"


class KernelLines(unittest.TestCase):
    def test_a_udp_connect_names_the_process_its_pid_both_ports_and_the_interface(self):
        got = egress.kernel_line(kernel_connect(35658, 30777, process="otherbash", local=65446, socket=578678732))
        self.assertEqual(got, {"line": "connect", "protocol": "udp", "family": 4, "local_port": 65446, "port": 30777,
                               "interface": "", "skipped": 1059, "socket": 578678732, "process": "otherbash",
                               "pid": 35658, "error": 0})

    def test_a_tcp_connect_is_read_the_same_way(self):
        got = egress.kernel_line(kernel_connect(47992, 80, process="Python", protocol="tcp", local=56868,
                                                interface="en0", skipped=23594))
        self.assertEqual((got["line"], got["protocol"], got["pid"], got["port"], got["local_port"], got["interface"],
                          got["skipped"]), ("connect", "tcp", 47992, 80, 56868, "en0", 23594))

    def test_an_ipv6_line_is_read_like_an_ipv4_one(self):
        for protocol in ("udp", "tcp"):
            got = egress.kernel_line(kernel_connect(15238, 33006, protocol=protocol, family=6, interface="en0"))
            self.assertEqual((got["family"], got["pid"], got["port"]), (6, 15238, 33006), protocol)

    def test_a_summary_names_the_bytes_and_the_packets_sent(self):
        got = egress.kernel_line(kernel_summary(47992, 32003, 3, 1, local=65018, socket=581129928))
        self.assertEqual(got, {"line": "summary", "protocol": "udp", "socket": 581129928, "pid": 47992,
                               "interface": "en0", "skipped": 1059, "bytes_out": 3, "packets_out": 1})
        got = egress.kernel_line(kernel_summary(47992, 80, 19, 1, protocol="tcp", socket=581129944))
        self.assertEqual((got["protocol"], got["socket"], got["bytes_out"], got["packets_out"]),
                         ("tcp", 581129944, 19, 1))

    def test_a_process_name_with_spaces_or_a_colon_is_read_whole(self):
        for name in ("Google Chrome He", "odd:name", "2.1.348"):
            self.assertEqual(egress.kernel_line(kernel_connect(7, 443, process=name))["process"], name)

    def test_a_failed_connect_carries_its_error(self):
        got = egress.kernel_line(kernel_connect(47992, 0, family=6, local=0, error=65))
        self.assertEqual((got["error"], got["port"], got["family"]), (65, 0, 6))

    def test_a_connection_line_in_a_shape_never_measured_is_refused_and_not_skipped(self):
        # An address that is not redacted is a setting this reader was never measured under.
        odd = kernel_connect(7, 443).replace("<IPv4-redacted>", "192.0.2.1")
        with self.assertRaises(ValueError):
            egress.kernel_line(odd)
        with self.assertRaises(ValueError):
            egress.kernel_line("udp connect: something else entirely")

    def test_any_other_message_is_no_connection_line(self):
        for message in ("", "Sandbox: node(1) allow network-outbound remote:*:443\ntag",
                        "tcp connected: [<IPv4-redacted>:1<-><IPv4-redacted>:2] interface: en0 (skipped: 0)",
                        "tcp_connection_summary [<IPv4-redacted>:1<-><IPv4-redacted>:2] interface: en0 (skipped: 0)"):
            self.assertIsNone(egress.kernel_line(message), message)

    def test_the_one_stream_asks_for_the_sandbox_reports_of_this_run_and_the_kernels_connection_lines(self):
        said = egress.stream_predicate("vg-egress-x")
        self.assertIn('sender == "Sandbox" AND eventMessage CONTAINS "vg-egress-x"', said)
        for prefix in ("udp connect:", "tcp connect outgoing:", "udp_connection_summary", "tcp_connection_summary ("):
            self.assertIn('eventMessage BEGINSWITH "%s' % prefix, said)
        self.assertIn('process == "kernel"', said)


MEASURED_SETTINGS = {"net.inet.tcp.log.enable": 4193, "net.inet.udp.log.enable": 97,
                     "net.inet.tcp.log.rate_exceeded_total": 23594, "net.inet.udp.log.rate_exceeded_total": 1059}
for _p in ("tcp", "udp"):
    for _k in ("local_port_included", "remote_port_included", "local_port_excluded", "remote_port_excluded"):
        MEASURED_SETTINGS["net.inet.%s.log.%s" % (_p, _k)] = 0


class KernelSettings(unittest.TestCase):
    def test_the_settings_measured_on_macos_27_leave_no_gap(self):
        self.assertIsNone(egress.settings_gap(MEASURED_SETTINGS))

    def test_a_kernel_that_does_not_log_every_connect_cannot_stand_in(self):
        for name, value in (("net.inet.tcp.log.enable", 4192), ("net.inet.udp.log.enable", 96),
                            ("net.inet.udp.log.enable", 65), ("net.inet.tcp.log.enable", 4129)):
            why = egress.settings_gap(dict(MEASURED_SETTINGS, **{name: value}))
            self.assertIn(name, why or "")

    def test_a_kernel_that_also_logs_loopback_was_never_measured(self):
        self.assertIn("net.inet.udp.log.enable", egress.settings_gap(dict(MEASURED_SETTINGS, **{"net.inet.udp.log.enable": 113})))

    def test_a_port_filter_on_the_log_cannot_stand_in(self):
        why = egress.settings_gap(dict(MEASURED_SETTINGS, **{"net.inet.tcp.log.remote_port_excluded": 443}))
        self.assertIn("net.inet.tcp.log.remote_port_excluded", why)

    def test_the_settings_are_read_with_sysctl_and_a_missing_one_is_said(self):
        def run(cmd, **kw):
            self.assertEqual(cmd[0], egress.SYSCTL)
            out = "".join("%s: %d\n" % kv for kv in MEASURED_SETTINGS.items())
            return egress.subprocess.CompletedProcess(cmd, 0, out, "")
        self.assertEqual(egress.kernel_settings(run), MEASURED_SETTINGS)

        def short(cmd, **kw):
            return egress.subprocess.CompletedProcess(cmd, 1, "net.inet.tcp.log.enable: 4193\n", "unknown oid")
        with self.assertRaises(egress.Unavailable):
            egress.kernel_settings(short)


class Ipv6Routes(unittest.TestCase):
    """Which of a Mac's IPv6 routes lead beyond its own network, read from its routing table."""

    def beyond(self, *more):
        return egress.ipv6_routes_beyond(ROUTES_HOME + "".join(more))

    def test_a_mac_with_no_ipv6_beyond_its_network_has_no_such_route(self):
        # The default routes there are each tied to one tunnel interface, which no ordinary socket uses.
        self.assertEqual(self.beyond(), [])

    def test_another_networks_prefix_through_a_router_is_one_though_no_default_route_is_there(self):
        self.assertEqual(self.beyond(ROUTE_BY_A_ROUTER),
                         [{"destination": "fd00:9abc:def0:1::/64", "gateway": "fe80::f6aa:bbff:fecc:dd52%en0",
                           "flags": "UGc", "interface": "en0"}])

    def test_a_default_route_no_interface_is_tied_to_is_one(self):
        # The first line of the table above without the flag that ties it to its interface.
        found = self.beyond("default                                 fe80::%utun0                            UGcg                utun0\n")
        self.assertEqual([(r["destination"], r["interface"]) for r in found], [("default", "utun0")])

    def test_a_route_this_reader_cannot_place_counts_as_one(self):
        # A prefix that is neither this Mac's own network's nor through a gateway: placed nowhere,
        # it is taken to lead off the network, which costs a run its stand in and never a finding.
        found = self.beyond("2001:db8:77::/48                        link#15                                 US                    en0\n")
        self.assertEqual([r["destination"] for r in found], ["2001:db8:77::/48"])

    def test_a_route_onto_the_loopback_interface_leaves_nothing(self):
        # Not a line captured from a Mac: whatever is routed onto lo0 stays on this machine.
        self.assertEqual(self.beyond("2001:db8:77::/48                        ::1                                     UGRS                  lo0\n"), [])

    def test_a_table_with_no_ipv6_part_has_no_such_route(self):
        self.assertEqual(egress.ipv6_routes_beyond("Routing tables\n"), [])

    def test_a_table_in_another_shape_is_refused_and_never_read_as_no_route(self):
        for said in ("", "netstat: illegal option\n", "Routing tables\n\nInternet6:\ndefault fe80::1%en0 UGc en0\n",
                     "Routing tables\n\nInternet6:\nDestination Gateway Flags Netif Expire\ndefault fe80::1%en0\n"):
            with self.assertRaises(ValueError, msg=repr(said)):
                egress.ipv6_routes_beyond(said)

    def test_the_table_is_read_with_netstat_and_a_failure_to_read_it_is_said(self):
        ran = []

        def run(cmd, **kw):
            ran.append((cmd, kw.get("timeout")))
            return egress.subprocess.CompletedProcess(cmd, 0, ROUTES_HOME, "")
        self.assertEqual(egress.ipv6_route_table(run), ROUTES_HOME)
        self.assertEqual(ran, [(["/usr/sbin/netstat", "-rn", "-f", "inet6"], egress.NETSTAT_MAX_S)])

        def failed(cmd, **kw):
            return egress.subprocess.CompletedProcess(cmd, 1, "", "netstat: sysctl: net.route.0.0.dump estimate: nope")
        with self.assertRaisesRegex(egress.Unavailable, "exit 1.*nope"):
            egress.ipv6_route_table(failed)

        def hung(cmd, **kw):
            raise egress.subprocess.TimeoutExpired(cmd, kw["timeout"])
        with self.assertRaisesRegex(egress.Unavailable, "could not read this Mac's IPv6 routes"):
            egress.ipv6_route_table(hung)

    def test_the_real_table_of_this_mac_can_be_read(self):
        if sys.platform != "darwin":
            self.skipTest("UNMEASURED, not passed: netstat's IPv6 table is read here only on macOS")
        found = egress.ipv6_routes_beyond(egress.ipv6_route_table())
        self.assertIsInstance(found, list)
        for route in found:
            self.assertNotIn("I", route["flags"], route)
            self.assertNotEqual(route["interface"], "lo0", route)


class Ipv6GatewayRoute(unittest.TestCase):
    """Which routes beyond a Mac's network the kernel's connection log was measured through, and on
    which macOS version (claude-config#5445)."""

    def route(self, line=None):
        (found,) = egress.ipv6_routes_beyond(ROUTES_HOME + (ROUTE_BY_A_ROUTER if line is None else line))
        return found

    def test_the_lines_macos_27_2_wrote_for_a_tcp_and_a_udp_connect_through_the_gateway_route_read_as_ipv6_connects_on_en0(self):
        for protocol, line, port in (("tcp", GATEWAY_TCP6_LINE, 15204), ("udp", GATEWAY_UDP6_LINE, 15203)):
            got = egress.kernel_line(line)
            self.assertEqual((got["line"], got["protocol"], got["family"], got["port"], got["interface"], got["error"],
                              got["process"], got["pid"]),
                             ("connect", protocol, 6, port, "en0", 0, "Python", 65496))

    def test_on_macos_27_2_where_6_of_6_readings_had_both_lines_the_route_they_left_by_is_measured(self):
        self.assertEqual(self.route(), {"destination": "fd00:9abc:def0:1::/64", "gateway": "fe80::f6aa:bbff:fecc:dd52%en0",
                                        "flags": "UGc", "interface": "en0"})
        self.assertTrue(egress.ipv6_route_measured(self.route(), MACOS_MEASURED_THROUGH_A_GATEWAY))

    def test_on_every_other_macos_version_the_same_route_is_unmeasured(self):
        for macos in (MACOS_NOT_MEASURED_THROUGH_A_GATEWAY, "27.1", "27.2.1", "27.20", "27", "7.2", "28.0"):
            self.assertFalse(egress.ipv6_route_measured(self.route(), macos), macos)

    def test_where_the_macos_version_could_not_be_read_the_route_is_unmeasured(self):
        for macos in (None, "", 27.2, ["27.2"]):
            self.assertFalse(egress.ipv6_route_measured(self.route(), macos), repr(macos))

    def test_a_route_of_any_other_kind_is_unmeasured_on_macos_27_2(self):
        # None of these is a line captured from a Mac: each is the measured route with one thing
        # changed, or a route the tests above already hold.
        for line in ("default                                 fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "default                                 fe80::%utun0                            UGcg                utun0\n",
                     "::/0                                    fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "fd00:9abc:def0:1::/64                   fe80::f6aa:bbff:fecc:dd52%en5           UGc                   en5\n",
                     "fd00:9abc:def0:1::/64                   fe80::%utun4                            UGc                 utun4\n",
                     "fd00:9abc:def0:1::/64                   fe80::f6aa:bbff:fecc:dd52%en0           UGSc                  en0\n",
                     "fd00:9abc:def0:1::/64                   fe80::f6aa:bbff:fecc:dd52%en0           UGHc                  en0\n",
                     "fd00:9abc:def0:1::1                     fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     # A private prefix of another length, and one address written as a prefix.
                     "fd00:9abc:def0::/48                     fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "fd00:9abc:def0:1::/65                   fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "fd00::1/128                             fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     # A prefix of public addresses, of the measured length and of others.
                     "2001:db8:77:1::/64                      fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "2606:4700::/32                          fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "2000::/3                                fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     # A default route written as its two halves.
                     "::/1                                    fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     "8000::/1                                fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n",
                     # The measured prefix through a gateway that is not a link local address.
                     "fd00:9abc:def0:1::/64                   2001:db8::1                             UGc                   en0\n",
                     "fd00:9abc:def0:1::/64                   fd00:1234:5678:1::1                     UGc                   en0\n",
                     "fd00:9abc:def0:1::/64                   link#15                                 UGc                   en0\n",
                     "2001:db8:77::/48                        link#15                                 US                    en0\n"):
            with self.subTest(route=" ".join(line.split())):
                self.assertFalse(egress.ipv6_route_measured(self.route(line), MACOS_MEASURED_THROUGH_A_GATEWAY))


class FakeTable:
    """A process table written by hand: pid -> (parent, group, name), and the pids under no sandbox.
    The run's own processes are always under one; launchd never is. `starts` says when a process
    started, for a test that gives one number to two processes in turn: 0.0 for any it leaves out."""

    def __init__(self, procs, free=(1,)):
        self.procs, self.free, self.starts, self.marks = dict(procs), set(free), {}, {}
        self.responsibles = {}

    def pids(self):
        return set(self.procs)

    def mark(self, pid):
        return self.marks.get(pid) if pid in self.procs else None

    def responsible(self, pid):
        return self.responsibles.get(pid) if pid in self.procs else None

    def info(self, pid):
        return self.procs.get(pid)

    def started(self, pid):
        return self.starts.get(pid, 0.0) if pid in self.procs else None

    def unboxed(self, pid):
        return pid in self.procs and pid in self.free


# The Mac of these tests was measured: no line lost in bursts under load, and NSURLSession leaves a line.
MEASURED_READING = {"macos": "27.2", "gap": None, "nsurlsession": "line", "readings": ["a-mac 2026-12-16"]}
# A Mac's IPv6 routing table as `netstat -rn -f inet6` prints it on macOS 27.2, with only the
# addresses changed and the lines of all but one tunnel left out: a default route tied to each
# tunnel interface, this Mac's own addresses, the network it is on, its neighbors there, and each
# interface's link local and multicast routes. No ordinary socket leaves this Mac's network by it.
ROUTES_HOME = """Routing tables

Internet6:
Destination                             Gateway                                 Flags               Netif Expire
default                                 fe80::%utun0                            UGcIg               utun0
default                                 fe80::%utun1                            UGcIg               utun1
::1                                     ::1                                     UHL                   lo0
fd00:1234:5678:1::/64                   link#15                                 UC                    en0
fd00:1234:5678:1:e1:3333:4444:6f6a      link#15                                 UHLWI                 en0
fd00:1234:5678:1:893:5555:6666:25d7     2:0:5e:5e:41:97                         UHL                   lo0
fd00:1234:5678:1:1c1b:7777:8888:64dd    2:0:5e:41:e4:3                          UHLWI                 en0
fe80::%lo0/64                           fe80::1%lo0                             UcI                   lo0
fe80::1%lo0                             link#1                                  UHLI                  lo0
fe80::%en0/64                           link#15                                 UCI                   en0
fe80::1b:aaaa:bbbb:10f2%en0             2:0:5e:23:71:95                         UHLWI                 en0
fe80::832:cccc:dddd:293f%en0            2:0:5e:41:e4:3                          UHLWIi                en0
fe80::877:eeee:ffff:8008%en0            2:0:5e:5e:41:97                         UHLI                  lo0
fe80::%utun0/64                         fe80::fa84:1111:2222:d55d%utun0         UcI                 utun0
fe80::fa84:1111:2222:d55d%utun0         link#18                                 UHLI                  lo0
ff00::/8                                ::1                                     UmCI                  lo0
ff00::/8                                link#15                                 UmCI                  en0
ff00::/8                                fe80::fa84:1111:2222:d55d%utun0         UmCI                utun0
ff01::%lo0/32                           ::1                                     UmCI                  lo0
ff01::%en0/32                           link#15                                 UmCI                  en0
ff02::%lo0/32                           ::1                                     UmCI                  lo0
ff02::%en0/32                           link#15                                 UmCI                  en0
"""
# The one line of the same Mac's table that leads off its network: another network's prefix, reached
# through a router on en0. A connect to 2001:db8::1 has no route there, so asking about that one
# address read this Mac as having no IPv6 beyond its own network.
ROUTE_BY_A_ROUTER = "fd00:9abc:def0:1::/64                   fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n"
# What the kernel's connection log held on that Mac, macOS 27.2 (build 26B8125), of a TCP connect
# and a UDP connect to an unused address in that prefix, which no other route there covers
# (claude-config#5445). These are the lines of the first of six readings, as the stream gave them.
# All six had both lines, and none had a line for a TCP connect to an address with no route, made
# beside them. Only these two lines are as they were read: the route above is that Mac's with its
# addresses changed, and the log itself writes no address.
GATEWAY_TCP6_LINE = ("tcp connect outgoing: [<IPv6-redacted>:61081<-><IPv6-redacted>:15204] interface: en0 (skipped: 23796)\n"
                     "so_gencnt: 707253608 t_state: SYN_SENT process: Python:65496 SYN in/out: 0/1 bytes in/out: 0/0"
                     " pkts in/out: 0/0 rtt: 0.0 ms rttvar: 250.0 ms base_rtt: 0 ms error: 0 so_error: 0 svc/tc: 0"
                     " flow: 0xb0c7f08a")
GATEWAY_UDP6_LINE = ("udp connect: [<IPv6-redacted>:65189<-><IPv6-redacted>:15203] interface: en0 (skipped: 30439)\n"
                     "so_gencnt: 707253607 so_state: 0x0002 process: Python:65496 bytes in/out: 0/0 pkts in/out: 0/0"
                     " error: 0 so_error: 0 svc/tc: 0 flow: 0x8b686cc2")
MACOS_MEASURED_THROUGH_A_GATEWAY = "27.2"
MACOS_NOT_MEASURED_THROUGH_A_GATEWAY = "26.6.2"  # the other Mac's, which has no such reading
ME = 100  # the supervisor in these tables
SERVE = 200
BEATS = 4242  # the beat program
BASE = {1: (0, 1, "launchd"), ME: (1, ME, "Python"), 150: (1, 150, "Finder"), 160: (150, 160, "zsh")}


class KernelFixture(unittest.TestCase):
    """A monitor whose kernel log reader is reading, with a process table written by hand. The Mac
    here withheld sandbox reports unless a test says otherwise: ten test connections were made and
    only the last two were reported, which without the kernel log reads unmeasured."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        # A ledger of its own: these tests write drive calls into it, which every other test would read.
        env = mock.patch.dict(os.environ, VERIFICATION_EGRESS_LEDGER=os.path.join(self.tmp.name, "ledger"))
        env.start()
        self.addCleanup(env.stop)
        self.m = egress.Monitor(self.tmp.name, RID, list(self.allow), 30, **self.monitor_args)
        self.table = FakeTable(BASE)
        self.now = [1000.0]
        self.settings = dict(MEASURED_SETTINGS)
        self.routes6, self.routes_read = ROUTES_HOME, 0
        self.reading = dict(MEASURED_READING)
        self.names = {}
        self.exact = {}
        self.begin_reader()

    allow, monitor_args = v.EGRESS_LOCAL_HOSTS, {}
    wall_ahead = 0.0

    def wall(self):
        return self.now[0] + self.wall_ahead

    def begin_reader(self):
        """A reader that begins now, on this Mac as it stands, before the beat program and serve start."""
        self.table.procs = dict(BASE)
        self.k = self.m.kernel = egress.Kernel(self.m, table=self.table, settings=lambda: dict(self.settings),
                                               routes6=self.routes, clock=self.wall, me=ME,
                                               reading=lambda: dict(self.reading))
        self.k.begin()
        self.k.attached = True
        self.spawn(BEATS, ME, name="egress-beat")
        self.k.beats_by(BEATS)
        self.start_serve()

    def start_serve(self):
        self.spawn(SERVE, ME, name="sh")
        self.m.serve_started(SERVE)

    def routes(self):
        """This Mac's IPv6 routing table as it stands now, or the error reading it gave."""
        self.routes_read += 1
        if isinstance(self.routes6, Exception):
            raise self.routes6
        return self.routes6

    def spawn(self, pid, parent, group=None, name="node", free=False):
        """A process starts, and the reader's next look at the process table sees it."""
        self.table.procs[pid] = (parent, group or self.table.procs.get(parent, (0, parent))[1], name)
        self.table.starts[pid] = self.now[0]
        if free:
            self.table.free.add(pid)
        self.tick()

    def exits(self, *pids):
        for pid in pids:
            del self.table.procs[pid]
        self.tick()

    def tick(self):
        self.now[0] += 0.02
        self.k.procs.poll()

    def read(self, lines):
        """Read the stream's lines, sandbox reports and kernel lines alike, naming each connection
        from self.names: (pid, port) -> its addresses. A kernel line is named by its one socket
        where self.exact has it: (pid, local port) -> its addresses."""
        self.m.proc = FakeStream([line if isinstance(line, bytes) else kline(line) for line in lines])

        def exact(pid, local, port):
            return self.exact.get((pid, local), self.names.get((pid, port), [])), None, []
        with mock.patch.object(self.m, "_name", side_effect=lambda pid, port: (self.names.get((pid, port), []), None, [])), \
                mock.patch.object(self.m, "_name_exact", side_effect=exact):
            self.m._read()

    def withheld(self, made=10, reported=(9, 10), logged=None):
        """`made` test connections, the sandbox reports of `reported` and the kernel's lines of `logged`
        (all of them unless said)."""
        fired(self.m, made)
        return ([beat_report(self.m, i) for i in reported] +
                [kline(kernel_connect(BEATS, 20000 + i, process="egress-beat"))
                 for i in (range(1, made + 1) if logged is None else logged)])

    def judged(self, lines):
        self.read(lines)
        self.k.close()
        return self.m.judge()


class KernelTies(KernelFixture):
    """Which process a kernel line belongs to: the run's (serve's group and its descendants, and what
    a drive call started), the monitor's own, some other program's, or nobody this reader can name."""

    def tie(self, pid, when=None):
        return self.k.kind(self.k.procs.at(pid, self.now[0] if when is None else when))[0]

    def test_serve_and_its_children_and_grandchildren_are_the_runs(self):
        self.spawn(210, SERVE)
        self.spawn(211, 210)
        self.assertEqual([self.tie(p) for p in (SERVE, 210, 211)], ["run", "run", "run"])

    def test_a_process_in_serves_group_whose_parent_is_gone_is_the_runs(self):
        self.table.procs[230] = (1, SERVE, "node")  # first seen after its parent had exited
        self.tick()
        self.assertEqual(self.tie(230), "run")

    def test_a_process_that_was_there_before_the_run_is_not_the_runs(self):
        self.assertEqual(self.tie(150), "other")

    def test_a_child_of_a_process_that_was_there_before_the_run_is_not_the_runs(self):
        self.spawn(300, 160, name="curl")
        self.spawn(301, 300, name="git")
        self.assertEqual([self.tie(300), self.tie(301)], ["other", "other"])

    def test_the_monitors_own_children_are_its_own(self):
        self.spawn(500, ME, name="Python")  # a canary
        self.assertEqual([self.tie(500), self.tie(BEATS)], ["own", "own"])

    def test_what_a_drive_call_started_is_the_runs_and_its_test_connections_are_the_monitors(self):
        self.spawn(700, 160, name="Python")  # the drive harness, started from a shell that was there before
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired")
        self.spawn(701, 700, name="egress-beat")
        egress.ledger_write(self.m.ledger, "drive-700-1-before-pid", "pid", pid=701)
        self.spawn(702, 700, name="sh")  # the helper
        self.spawn(703, 702, name="chrome-headless-")
        self.assertEqual([self.tie(p) for p in (700, 701, 702, 703)], ["other", "own", "run", "run"])

    def drive_said(self, pid, key="drive-700-1-before"):
        egress.ledger_write(self.m.ledger, key, "fired", now=lambda: self.now[0])
        egress.ledger_write(self.m.ledger, key + "-pid", "pid", pid=pid, now=lambda: self.now[0])

    def test_a_drive_calls_test_connection_gone_before_it_was_seen_is_known_by_the_pid_it_said(self):
        # One short shell command: it has often exited before the process table is looked at.
        self.drive_said(701)
        out = self.judged(self.withheld() + [kernel_connect(701, 9, process="egress-beat")])
        self.assertEqual((out["verdict"], out["kernel"]["untied"], out["kernel"]["unreported"]), ("clean", [], []), out)

    def written(self):
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            return [(e["pid"], e["whose"]) for e in map(json.loads, f) if e.get("event") == "kernel"]

    def test_a_drive_calls_test_connection_read_before_it_said_its_pid_is_recorded_as_nobodys_yet_never_the_runs(self):
        # It says its pid only once it has ended, and until then its line reads like one by the
        # drive helper: a connect to the same port by a child of the same harness.
        self.spawn(700, 160, name="Python")  # the drive harness
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired", now=lambda: self.now[0])
        self.spawn(701, 700, name="egress-beat")
        self.read(self.withheld() + [kernel_connect(701, 9, process="egress-beat")])
        self.assertEqual(self.written(), [(701, None)])
        egress.ledger_write(self.m.ledger, "drive-700-1-before-pid", "pid", pid=701, now=lambda: self.now[0])
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["kernel"]["untied"], out["kernel"]["unreported"]), ("clean", [], []), out)

    def test_a_drive_helpers_connection_is_recorded_as_the_runs_when_it_is_read(self):
        self.spawn(700, 160, name="Python")
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired", now=lambda: self.now[0])
        self.spawn(702, 700, name="sh")
        self.spawn(703, 702, name="chrome-headless-")
        self.read(self.withheld() + [kernel_connect(702, 443, process="sh", protocol="tcp", local=51000),
                                     kernel_connect(703, 9, process="chrome-headless-", local=51001)])
        self.assertEqual(self.written(), [(702, "run"), (703, "run")])

    def test_a_canary_gone_before_it_was_seen_is_known_by_the_pid_it_said(self):
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
            self.m._fire_canary()  # each of its processes says 500
        out = self.judged(self.withheld() + [kernel_connect(500, 9, process="Python")])
        self.assertEqual((out["verdict"], out["kernel"]["untied"]), ("clean", []), out)

    def test_a_pid_the_monitors_own_program_said_long_before_excuses_no_later_process(self):
        # The pid came round again, to a process that was gone before it was seen.
        self.drive_said(701)
        self.now[0] += 120
        out = self.judged(self.withheld() + [kernel_connect(701, 9, process="curl")])
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([u["pid"] for u in out["kernel"]["untied"]], [701])

    def test_a_pid_the_monitors_own_program_said_long_before_is_the_runs_when_serve_starts_a_process_under_it(self):
        self.drive_said(701)
        self.now[0] += 120
        self.spawn(701, SERVE, name="curl")
        self.assertEqual(self.tie(701), "run")

    def test_a_short_lived_child_seen_before_it_exited_is_tied_to_the_run_by_its_parent(self):
        self.spawn(240, SERVE, name="curl")
        seen = self.now[0]
        self.exits(240)
        self.assertEqual(self.tie(240, when=seen), "run")

    def test_a_short_lived_child_whose_pid_was_gone_before_it_was_ever_seen_is_nobodys(self):
        self.assertIsNone(self.tie(250))

    def test_a_process_started_under_launchd_during_the_run_is_nobodys(self):
        # A job launchd started, or a child serve left behind before it was seen: the table cannot say.
        self.spawn(260, 1, group=260, name="node")
        self.spawn(261, 260)
        self.assertEqual([self.tie(260), self.tie(261)], [None, None])

    def another_run(self):
        """Another verification run on this Mac, started during this one from a shell that was there
        before it: the command that started it and its supervisor are under no sandbox, and its
        beat program and its serve are under ITS sandbox."""
        self.spawn(790, 160, group=790, name="Python", free=True)
        self.spawn(800, 790, group=800, name="Python", free=True)
        self.spawn(801, 800, group=801, name="egress-beat")
        self.spawn(802, 800, group=802, name="sh")
        self.spawn(803, 802, name="node")

    def test_what_a_program_under_no_sandbox_started_is_not_the_runs(self):
        # Everything this run starts has this run's supervisor, serve or a drive call above it.
        self.another_run()
        self.assertEqual([self.tie(p) for p in (801, 802, 803)], ["other", "other", "other"])

    def test_what_another_runs_supervisor_started_is_not_the_runs_once_that_supervisor_is_gone_either(self):
        # Its line of parents still leads to the shell that was there before this run.
        self.another_run()
        self.exits(790, 800)
        self.assertEqual([self.tie(p) for p in (801, 803)], ["other", "other"])

    def launchd_job(self):
        """A program launchd started during the run, as it does for whoever asks it to, serve
        included, and what that program started in its turn: none of them under a sandbox."""
        self.spawn(820, 1, group=820, name="sh", free=True)
        self.spawn(821, 820, name="sh", free=True)
        self.spawn(822, 821, name="curl", free=True)

    def test_what_a_program_launchd_started_during_the_run_has_started_is_nobodys_while_it_is_there_and_once_it_is_gone(self):
        # The program is alive under no sandbox, which would rule its children out as some other
        # program's. But serve can have launchd start it, so that rules out nothing below it.
        self.launchd_job()
        self.assertEqual([self.tie(p) for p in (820, 821, 822)], [None, None, None])
        self.exits(820, 821)
        self.assertEqual(self.tie(822), None)

    def test_a_line_by_what_a_program_launchd_started_during_the_run_has_started_is_kept(self):
        # `launchctl submit -- sh -c 'sleep 1; curl ...'`: the connection is the child's.
        self.launchd_job()
        out = self.judged(self.withheld() + [kernel_connect(821, 443, process="sh", protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([(u["process"], u["pid"], u["port"]) for u in out["kernel"]["untied"]], [("sh", 821, 443)])
        self.assertIn("launchd", out["kernel"]["untied"][0]["why"])
        self.assertEqual(out["kernel"]["others"], 0)

    def test_a_line_by_a_grandchild_of_a_program_launchd_started_is_kept_though_the_child_between_them_is_gone(self):
        self.launchd_job()
        self.exits(821)
        out = self.judged(self.withheld() + [kernel_connect(822, 443, process="curl", protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([(u["process"], u["pid"], u["port"]) for u in out["kernel"]["untied"]], [("curl", 822, 443)])
        self.assertIn("launchd", out["kernel"]["untied"][0]["why"])
        self.assertEqual(out["kernel"]["others"], 0)

    def test_another_runs_connections_do_not_stop_the_log_standing_in(self):
        self.another_run()
        out = self.judged(self.withheld() + [kernel_connect(801, 20001, process="egress-beat"),
                                             kernel_connect(803, 443, protocol="tcp", interface="en0")])
        self.assertEqual((out["verdict"], out["kernel"]["untied"], out["kernel"]["unreported"]), ("clean", [], []), out)

    def test_another_runs_short_programs_gone_before_they_were_seen_are_known_by_the_pid_its_ledger_holds(self):
        # Its canaries and the test connections around its drive calls are in this run's log too.
        self.read(self.withheld() + [kernel_connect(901, 9, process="egress-beat"), kernel_connect(902, 9, process="Python")])
        egress.ledger_write(egress.ledger_path(OTHER), "drive-77-1-before-pid", "pid", pid=901, now=lambda: self.now[0])
        egress.ledger_write(egress.ledger_path(OTHER), "canary-1-pid", "pid", pid=902, now=lambda: self.now[0])
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["kernel"]["untied"]), ("clean", []), out)

    def test_a_pid_another_runs_ledger_holds_from_long_before_excuses_no_later_process(self):
        egress.ledger_write(egress.ledger_path(OTHER), "drive-77-1-before-pid", "pid", pid=901, now=lambda: self.now[0] - 120)
        out = self.judged(self.withheld() + [kernel_connect(901, 9, process="curl")])
        self.assertEqual((out["verdict"], [u["pid"] for u in out["kernel"]["untied"]]), ("unmeasured", [901]), out)

    def test_a_ledger_no_run_has_written_since_before_this_run_began_is_not_read(self):
        # A day of other runs' files is kept there, and none of them can hold a pid of this run's time.
        # A third run's ledger written since is read beside it: a watch that sees that read is not
        # read is watching a call the reader does not use, so its silence about the old one says nothing.
        path, fresh = egress.ledger_path(OTHER), egress.ledger_path("20261023T230200Z-1111111-abcabc")
        egress.ledger_write(path, "drive-77-1-before-pid", "pid", pid=901, now=lambda: self.now[0])
        egress.ledger_write(fresh, "drive-78-1-before-pid", "pid", pid=902, now=lambda: self.now[0])
        os.utime(path, (self.k.started - 60, self.k.started - 60))
        read, real_open, real_os_open = [], io.open, os.open

        def opened(p, *a, **kw):
            read.append(os.path.basename(str(p)))
            return real_open(p, *a, **kw)

        def os_opened(p, *a, **kw):
            read.append(os.path.basename(str(p)))
            return real_os_open(p, *a, **kw)
        with mock.patch("builtins.open", side_effect=opened), mock.patch.object(egress.os, "open", side_effect=os_opened):
            self.k._others_said()
        self.assertIn(os.path.basename(fresh), read, "the watch saw no ledger read, so it is not watching the call that reads them")
        self.assertNotIn(os.path.basename(path), read, "it was read")
        self.assertEqual(list(self.k.elsewhere), [902])

    def test_another_runs_ledger_that_cannot_be_read_rules_nothing_out(self):
        os.makedirs(os.path.dirname(egress.ledger_path(OTHER)), exist_ok=True)
        with open(egress.ledger_path(OTHER), "w") as f:
            f.write("not a ledger line\n{\"k\": \"x-pid\", \"e\": \"pid\", \"pid\": \"901\", \"t\": 1}\n")
        out = self.judged(self.withheld() + [kernel_connect(901, 9, process="egress-beat")])
        self.assertEqual((out["verdict"], [u["pid"] for u in out["kernel"]["untied"]]), ("unmeasured", [901]), out)

    def test_a_canary_says_its_pid_in_the_ledger_for_the_other_runs_to_read(self):
        with mock.patch.object(egress.subprocess, "run", side_effect=canary_runs()):
            self.m._fire_canary()
        with open(self.m.ledger) as f:
            said = [(e["k"], e["pid"]) for e in map(json.loads, f) if e["e"] == "pid"]
        self.assertEqual(said, [("canary-1-pid", 500), ("canary-1-drive-pid", 500), ("canary-1-self-refused-pid", 500)])
        self.assertEqual(sorted(egress.ledger_read(self.m.ledger)),
                         ["canary-1", "canary-1-drive", "canary-1-self-refused"], "a pid line is no connection")

    def test_an_attach_canary_says_its_pid_to_this_run_and_to_the_others(self):
        ran = []

        def run(argv, **kw):
            ran.append(argv)
            return egress.subprocess.CompletedProcess(argv, 0, "640\n", "")
        with mock.patch.object(egress.subprocess, "run", side_effect=run):
            self.m._fire_attach()
        self.assertEqual(ran[0][-2:], ["-c", egress.ATTACH_SAYING_PID])
        with open(self.m.ledger) as f:
            self.assertEqual([(e["k"], e["e"], e["pid"]) for e in map(json.loads, f)], [("attach-1-pid", "pid", 640)])
        out = self.judged(self.withheld() + [kernel_connect(640, 9, process="bash")])
        self.assertEqual((out["verdict"], out["kernel"]["untied"]), ("clean", []), out)

    def test_a_pid_handed_to_a_new_process_is_tied_by_who_held_it_when_the_line_was_written(self):
        self.spawn(270, SERVE, name="curl")
        then = self.now[0]
        self.exits(270)
        self.now[0] += 120
        self.spawn(270, 160, name="git")
        self.assertEqual([self.tie(270, when=then), self.tie(270)], ["run", "other"])

    def test_a_line_by_a_process_alive_under_no_sandbox_is_never_kept(self):
        # Everything the run starts itself is under its sandbox, which no process can leave. This
        # one was started by a shell that was there before the run.
        self.spawn(260, 160, group=260, name="2.1.348", free=True)
        out = self.judged(self.withheld() + [kernel_connect(260, 443, process="2.1.348", protocol="tcp", interface="en0")])
        self.assertEqual((out["verdict"], out["kernel"]["untied"], out["kernel"]["others"]), ("clean", [], 1), out)

    def test_a_line_by_a_process_under_no_sandbox_whose_parent_was_never_seen_is_kept(self):
        # Being alive under no sandbox rules a process out only where its line of parents leads to
        # a process from before the run. This one's parent was gone before it was ever seen, and a
        # program launchd started for serve can be such a parent.
        self.spawn(260, 259, group=260, name="2.1.348", free=True)
        out = self.judged(self.withheld() + [kernel_connect(260, 443, process="2.1.348", protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([(u["process"], u["pid"], u["port"]) for u in out["kernel"]["untied"]], [("2.1.348", 260, 443)])
        self.assertIn("its parent was gone before it was ever seen", out["kernel"]["untied"][0]["why"])
        self.assertEqual(out["kernel"]["others"], 0)

    def test_a_child_of_a_process_under_no_sandbox_whose_own_parent_was_never_seen_is_nobodys(self):
        self.spawn(260, 259, group=260, name="sh", free=True)
        self.spawn(261, 260, name="curl")
        self.assertEqual(self.tie(261), None)

    def test_a_line_by_a_program_launchd_started_during_the_run_is_kept_though_it_is_under_no_sandbox(self):
        # launchd starts a program for whoever asks it to, serve included, and what it starts is
        # under no sandbox of the run's. So being free of one rules such a program out of nothing.
        self.spawn(260, 1, group=260, name="node", free=True)
        out = self.judged(self.withheld() + [kernel_connect(260, 443, protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([(u["process"], u["pid"], u["port"]) for u in out["kernel"]["untied"]], [("node", 260, 443)])
        self.assertIn("launchd", out["kernel"]["untied"][0]["why"])
        self.assertEqual(out["kernel"]["others"], 0)
        self.assertIn("node (pid 260) port 443", out["why"])

    def test_a_program_launchd_started_before_the_run_is_ruled_out_as_before(self):
        self.table.free.add(150)
        out = self.judged(self.withheld() + [kernel_connect(150, 443, process="Finder", protocol="tcp", interface="en0")])
        self.assertEqual((out["verdict"], out["kernel"]["untied"], out["kernel"]["others"]), ("clean", [], 1), out)

    def test_the_real_table_reads_this_process_and_says_it_is_under_no_sandbox(self):
        if sys.platform != "darwin":
            self.skipTest("libproc is macOS's")
        table = egress.ProcessTable()
        me = os.getpid()
        self.assertIn(me, table.pids())
        self.assertEqual(table.info(me)[0], os.getppid())
        self.assertEqual(table.info(me)[1], os.getpgrp())
        self.assertEqual(table.info(1)[2], "launchd")
        self.assertTrue(table.unboxed(1))
        with children.started(["/usr/bin/true"]) as gone:
            gone.wait(timeout=30)
        self.assertIsNone(table.info(gone.pid))
        self.assertFalse(table.unboxed(gone.pid), "a pid nobody holds must never read as under no sandbox")

    # What the run started that is still there, which a stop ends (claude-config#5444).

    def running(self):
        return sorted((rec["pid"], whose) for rec, whose in self.k.still_running())

    def test_what_serve_left_in_a_session_of_its_own_is_listed_as_the_runs_once_what_started_it_has_gone(self):
        self.spawn(210, SERVE)
        self.spawn(211, 210, group=211, name="daemon")
        self.exits(210, SERVE)
        self.assertEqual(self.running(), [(211, "run")])

    def test_what_a_drive_call_left_in_a_session_of_its_own_is_listed_as_the_runs(self):
        self.spawn(700, 160, name="Python")  # the drive harness
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired", now=lambda: self.now[0])
        self.spawn(702, 700, name="sh")  # the helper
        self.spawn(703, 702, group=703, name="chrome-headless-")
        self.exits(702, 700, SERVE)
        self.assertEqual(self.running(), [(703, "run")])

    def test_what_a_later_process_with_a_drive_harnesss_number_started_is_not_listed(self):
        # A harness ends with its drive call, and its number comes round again within minutes.
        self.spawn(700, 160, name="Python")
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired", now=lambda: self.now[0])
        self.exits(700, SERVE)
        self.now[0] += 600.0
        self.spawn(700, 160, name="zsh")
        self.spawn(705, 700, name="vim")
        self.assertEqual(self.running(), [])

    def test_a_later_process_with_serves_number_and_what_is_in_its_group_are_not_listed(self):
        self.exits(SERVE)
        self.now[0] += 600.0
        self.spawn(SERVE, 160, group=SERVE, name="zsh")
        self.spawn(215, SERVE, name="vim")
        self.assertEqual(self.running(), [])

    def test_serve_and_what_is_left_of_its_group_are_listed_while_they_are_still_there(self):
        self.spawn(210, SERVE)
        self.assertEqual(self.running(), [(SERVE, "run"), (210, "run")])

    def test_nothing_of_another_program_or_of_the_monitors_own_is_listed_as_started_by_the_run(self):
        self.spawn(300, 160, name="curl")  # started by a program that was there before the run
        self.spawn(500, ME, name="Python")  # a canary, or the project's stop command
        self.exits(SERVE)
        self.assertEqual(self.running(), [])

    def test_a_process_first_seen_after_what_started_it_had_gone_is_tied_to_no_run_and_is_not_listed(self):
        self.table.procs[260] = (1, 260, "daemon")  # launchd is its parent by the first look that finds it
        self.tick()
        self.exits(SERVE)
        self.assertEqual(self.running(), [])

    def test_a_process_of_the_run_that_has_gone_is_not_listed(self):
        self.spawn(211, SERVE, group=211, name="daemon")
        self.exits(211, SERVE)
        self.assertEqual(self.running(), [])

    def test_the_whole_table_is_looked_at_before_the_list_is_made(self):
        self.table.procs[212] = (SERVE, 212, "daemon")  # started since the last look
        self.assertEqual(self.running(), [(SERVE, "run"), (212, "run")])

    def test_a_look_at_the_whole_table_ties_what_is_there_to_its_parent_before_the_parent_goes(self):
        self.table.procs[212] = (SERVE, 212, "daemon")  # started since the last look
        self.m.look()
        del self.table.procs[SERVE]
        self.table.procs[212] = (1, 212, "daemon")
        self.assertEqual(self.running(), [(212, "run")])

    def test_a_process_table_that_cannot_be_read_gives_no_list(self):
        self.table.pids = mock.Mock(side_effect=OSError("libproc said no"))
        with self.assertRaises(egress.Unavailable) as said:
            self.m.still_running()
        self.assertIn("libproc said no", str(said.exception))


RUN_MARK = "5f0c9a2e" * 4

LATE_DAEMON = (
    "import os, sys\n"
    "if os.fork():\n"
    "    os._exit(0)\n"
    "os.setsid()\n"
    "if os.fork():\n"
    "    os._exit(0)\n"
    "os.chdir('/')\n"
    "print(os.getpid(), flush=True)\n"
    "sys.stdin.read()\n")


class KernelLateTies(KernelFixture):
    monitor_args = {"mark": RUN_MARK}

    def running(self):
        return sorted((rec["pid"], whose) for rec, whose in self.k.still_running())

    def orphan(self, pid, mark=None, parent=1):
        self.table.procs[pid] = (parent, pid, "daemon")
        self.table.starts[pid] = self.now[0]
        if mark is not None:
            self.table.marks[pid] = mark
        self.tick()

    def test_what_serve_setup_or_a_command_left_first_seen_after_its_starter_had_gone_is_listed_by_its_mark(self):
        self.orphan(260, RUN_MARK + ":run")
        self.orphan(261, RUN_MARK + ":setup")
        self.orphan(262, RUN_MARK + ":command")
        self.exits(SERVE)
        self.assertEqual(self.running(), [(260, "run"), (261, "setup"), (262, "command")])

    def test_a_process_whose_parent_was_gone_before_it_was_ever_seen_is_listed_by_its_mark(self):
        self.orphan(264, RUN_MARK + ":run", parent=259)
        self.exits(SERVE)
        self.assertEqual(self.running(), [(264, "run")])

    def test_what_such_a_process_started_in_its_turn_is_listed_by_the_mark_it_inherited(self):
        self.orphan(260, RUN_MARK + ":run")
        self.spawn(263, 260, group=263)
        self.table.marks[263] = RUN_MARK + ":run"
        self.exits(SERVE)
        self.assertEqual(self.running(), [(260, "run"), (263, "run")])

    def test_a_stranger_handed_the_runs_mark_by_a_program_from_before_the_run_is_not_listed(self):
        self.spawn(300, 160, name="zsh")
        self.table.marks[300] = RUN_MARK + ":run"
        self.spawn(301, 300, group=301)
        self.table.marks[301] = RUN_MARK + ":run"
        self.exits(SERVE)
        self.assertEqual(self.running(), [])

    def test_a_process_with_no_mark_another_runs_or_a_part_no_run_has_is_not_listed(self):
        self.orphan(270)
        self.orphan(271, "0" * 32 + ":run")
        self.orphan(272, RUN_MARK + ":serve")
        self.orphan(273, RUN_MARK)
        self.orphan(274, RUN_MARK + "0:run")
        self.exits(SERVE)
        self.assertEqual(self.running(), [])

    def test_a_mark_that_cannot_be_read_ties_nothing_and_the_list_is_still_made(self):
        self.table.mark = mock.Mock(side_effect=OSError("sysctl said no"))
        self.orphan(260, RUN_MARK + ":run")
        self.spawn(210, SERVE)
        self.assertEqual(self.running(), [(SERVE, "run"), (210, "run")])
        self.assertEqual([e["pid"] for e in self.k.mark_unread], [260])
        self.assertIn("sysctl said no", self.k.mark_unread[0]["why"])

    def test_an_environment_the_kernel_refuses_to_read_is_not_taken_for_one_with_no_mark(self):
        table = egress.ProcessTable.__new__(egress.ProcessTable)

        class Refusing:
            def sysctl(inner, *args):
                ctypes.set_errno(errno.EINVAL)
                return -1

        table.libc = Refusing()
        table.started = lambda pid: "1767225600.000001" if pid == 260 else None
        with self.assertRaises(OSError) as raised:
            table.mark(260)
        self.assertIn(os.strerror(errno.EINVAL), str(raised.exception))
        self.assertIsNone(table.mark(261), "a process that has gone was named as one whose mark could not be read")

    def test_a_list_that_cannot_be_made_leaves_no_earlier_mark_unread_standing(self):
        self.orphan(260, egress.MARK_HIDDEN)
        self.exits(SERVE)
        self.m.still_running()
        self.assertEqual([e["pid"] for e in self.m.mark_unread], [260])
        self.k.procs.failure = "the process table could not be read: a stand in"
        with self.assertRaises(egress.Unavailable):
            self.m.still_running()
        self.assertIsNone(self.k.mark_unread)
        self.assertIsNone(self.m.mark_unread)

    def test_a_process_the_kernel_shows_no_environment_for_is_not_listed_and_is_named_as_unread(self):
        self.orphan(260, egress.MARK_HIDDEN)
        self.orphan(261)
        self.exits(SERVE)
        self.assertEqual(self.running(), [])
        self.assertEqual(self.k.mark_unread, [{"pid": 260, "process": "daemon", "why": egress.MARK_HIDDEN_WHY}])

    def test_a_process_another_app_is_responsible_for_is_not_named_as_unread(self):
        self.table.responsibles.update({ME: 150, 260: 150, 261: 900})
        self.orphan(260, egress.MARK_HIDDEN)
        self.orphan(261, egress.MARK_HIDDEN)
        self.exits(SERVE)
        self.running()
        self.assertEqual([e["pid"] for e in self.k.mark_unread], [260])

    def test_the_monitor_hands_on_what_it_could_not_read_the_mark_of(self):
        self.assertIsNone(self.m.mark_unread)
        self.orphan(260, egress.MARK_HIDDEN)
        self.exits(SERVE)
        self.assertEqual(self.m.still_running(), [])
        self.assertEqual([e["pid"] for e in self.m.mark_unread], [260])

    def test_a_reader_told_no_mark_ties_nothing_by_one(self):
        self.m.mark = None
        self.orphan(260, RUN_MARK + ":run")
        self.exits(SERVE)
        self.assertEqual(self.running(), [])

    def test_what_a_project_command_run_by_start_left_is_listed_as_the_commands_once_the_command_has_gone(self):
        self.spawn(710, 160, name="sh")
        self.assertIsNone(egress.command_started(self.m.ledger, 710, now=lambda: self.now[0]))
        self.spawn(711, 710, group=711)
        self.exits(710, SERVE)
        self.assertEqual(self.running(), [(711, "command")])

    def test_what_the_stop_command_the_supervisor_runs_left_is_listed_as_the_commands(self):
        self.spawn(720, ME, name="sh")
        self.assertIsNone(egress.command_started(self.m.ledger, 720, now=lambda: self.now[0]))
        self.spawn(721, 720, group=721)
        self.spawn(722, 721)
        self.exits(720, SERVE)
        self.assertEqual(self.running(), [(721, "command"), (722, "command")])

    def test_a_later_process_with_a_commands_number_and_what_it_started_are_not_listed(self):
        self.spawn(710, 160, name="sh")
        egress.command_started(self.m.ledger, 710, now=lambda: self.now[0])
        self.exits(710, SERVE)
        self.now[0] += 600.0
        self.spawn(710, 160, name="zsh")
        self.spawn(715, 710, name="vim")
        self.assertEqual(self.running(), [])

    def test_a_command_whose_line_cannot_be_written_says_why(self):
        blocker = os.path.join(self.tmp.name, "a-file")
        with open(blocker, "w"):
            pass
        self.assertIn("could not be written", egress.command_started(os.path.join(blocker, "ledger"), 710))

    def test_the_real_table_reads_the_mark_of_a_process_whose_starter_has_gone(self):
        if sys.platform != "darwin":
            self.skipTest("libproc is macOS's")
        table = egress.ProcessTable()
        env = dict(os.environ, **{egress.RUN_MARK_ENV: RUN_MARK + ":run"})
        p = children.start(self, [sys.executable, "-c", LATE_DAEMON, children.mark()], env=env,
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(p.stdin.close)
        pid = int(p.stdout.readline())
        self.assertNotEqual(pid, p.pid)
        deadline = time.monotonic() + 30
        while (table.info(pid) or (None,))[0] != 1 and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(table.info(pid)[0], 1, "the fixture's daemon still has the process that started it")
        self.assertEqual(table.mark(pid), RUN_MARK + ":run")
        with self.assertRaises(OSError):
            table.mark(1)
        with children.started(["/usr/bin/true"]) as gone:
            gone.wait(timeout=30)
        self.assertIsNone(table.mark(gone.pid))

    def test_the_real_table_says_an_apple_signed_program_shows_no_environment(self):
        if sys.platform != "darwin":
            self.skipTest("libproc is macOS's")
        table = egress.ProcessTable()
        env = dict(os.environ, **{egress.RUN_MARK_ENV: RUN_MARK + ":run"})
        p = children.start(self, [sys.executable, "-c", LATE_SLEEP, children.mark()], env=env,
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        pid = int(p.stdout.readline())
        self.addCleanup(self.end_pid, pid)
        deadline = time.monotonic() + 30
        while (table.info(pid) or (None,))[0] != 1 and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertEqual(table.info(pid)[0], 1, "the fixture's sleep still has the process that started it")
        while table.info(pid)[2] != "sleep" and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertIs(table.mark(pid), egress.MARK_HIDDEN)
        self.assertEqual(table.responsible(pid), table.responsible(os.getpid()))
        self.assertIsNotNone(table.responsible(os.getpid()))

    @staticmethod
    def end_pid(pid):
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass


LATE_SLEEP = (
    "import os, sys\n"
    "if os.fork():\n"
    "    os._exit(0)\n"
    "os.setsid()\n"
    "if os.fork():\n"
    "    os._exit(0)\n"
    "print(os.getpid(), flush=True)\n"
    "os.execv('/bin/sleep', ['sleep', '60'])\n")


class KernelServeSeenTwice(KernelFixture):
    """A reader whose look at the whole table crossed serve's start: the table was listed just
    before serve existed and that list was recorded after the reader was told of serve, so the list
    marks serve gone. The next look, `late` after it, records serve a second time."""

    late = 0.1

    def start_serve(self):
        really = self.table.pids

        def listed_before_serve():
            listed = really()
            self.table.pids = really
            self.table.procs[SERVE] = (ME, SERVE, "sh")
            self.m.serve_started(SERVE)
            return listed

        self.table.pids = listed_before_serve
        self.tick()
        self.now[0] += self.late
        self.tick()
        self.assertEqual(len(self.k.procs.recs[SERVE]), 2, "the fixture no longer shows serve under two records")

    def running(self):
        return sorted((rec["pid"], whose) for rec, whose in self.k.still_running())

    def test_what_serve_started_is_listed_though_the_table_showed_serve_under_two_records(self):
        self.spawn(211, SERVE, group=211, name="daemon")
        self.exits(SERVE)
        self.assertEqual(self.running(), [(211, "run")])

    def test_serve_and_what_is_in_its_group_are_listed_though_the_table_showed_serve_under_two_records(self):
        self.spawn(212, 1, group=SERVE, name="node")  # what started it has gone, and it kept serve's group
        self.assertEqual(self.running(), [(SERVE, "run"), (212, "run")])

    def test_a_later_process_with_serves_number_is_still_not_listed(self):
        self.exits(SERVE)
        self.now[0] += 600.0
        self.spawn(SERVE, 160, group=SERVE, name="zsh")
        self.spawn(215, SERVE, name="vim")
        self.assertEqual(self.running(), [])


class KernelRule(KernelFixture):
    """When a run reads clean although sandbox reports were lost (claude-config#5236)."""

    def test_lost_sandbox_reports_read_clean_when_the_kernel_log_was_whole_and_shows_nothing_unreported(self):
        out = self.judged(self.withheld())
        self.assertEqual(out["verdict"], "clean", out)
        self.assertIn("8 of the 10 test connections", out["why"])
        self.assertIn("kernel's own connection log", out["why"])
        self.assertIn("UDP datagram sent without connecting", out["why"])
        self.assertTrue(out["kernel"]["stood_in"])
        self.assertIsNotNone(out["measured_to"])

    def test_without_the_kernel_log_lost_reports_are_unmeasured_as_they_always_were(self):
        self.m.kernel = egress.Kernel(self.m)  # never started
        fired(self.m, 10)
        self.read([beat_report(self.m, 9), beat_report(self.m, 10)])
        out = self.m.judge()
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("8 of the 10 test connections", out["why"])
        self.assertIn("kernel's connection log could not stand in", out["why"])
        self.assertFalse(out["kernel"]["stood_in"])

    def test_a_connection_the_sandbox_reported_is_judged_once_by_its_report(self):
        self.spawn(210, SERVE)
        self.m.allow, self.m.allowed_ips = self.m.allow + ["203.0.113.5"], {"203.0.113.5": "203.0.113.5"}
        self.names[(210, 443)] = ["203.0.113.5"]
        out = self.judged(self.withheld() + [report(210, 443, self.m.tag),
                                             kernel_connect(210, 443, protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "clean", out)
        self.assertEqual(out["kernel"]["unreported"], [])
        self.assertEqual([(d["address"], d["reports"]) for d in out["destinations"]], [("203.0.113.5", 1)])

    def test_a_connection_only_the_kernel_logged_to_an_outside_host_is_not_clean(self):
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.7"]
        out = self.judged(self.withheld() + [kernel_connect(210, 443, protocol="tcp", interface="en0", local=51000),
                                             kernel_summary(210, 443, 517, 4, protocol="tcp", local=51000)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("that no sandbox report named", out["why"])
        self.assertIn("203.0.113.7 port 443 (node)", out["why"])
        self.assertEqual(out["kernel"]["unreported"], [{
            "process": "node", "pid": 210, "port": 443, "protocol": "tcp", "family": 4, "interface": "en0",
            "addresses": ["203.0.113.7"], "outside": ["203.0.113.7"], "name_error": None, "bytes_out": 517,
            "packets_out": 4}])

    def test_a_connection_only_the_kernel_logged_whose_address_was_never_read_is_not_clean(self):
        self.spawn(210, SERVE)
        out = self.judged(self.withheld() + [kernel_connect(210, 53)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("node port 53 (UDP): closed before it could be read", out["why"])

    def test_a_connection_only_the_kernel_logged_to_an_allowed_host_is_clean_and_said(self):
        self.spawn(210, SERVE)
        self.m.allowed_ips = {"203.0.113.5": "api.example"}
        self.names[(210, 443)] = ["203.0.113.5"]
        with mock.patch.object(egress, "resolve", return_value=({"203.0.113.5": "api.example"}, [])):
            out = self.judged(self.withheld() + [kernel_connect(210, 443, protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "clean", out)
        self.assertIn("203.0.113.5 port 443 (api.example)", out["why"])
        self.assertEqual(out["kernel"]["unreported"][0]["outside"], [])

    def allowing(self, address="203.0.113.5", name="api.example"):
        self.m.allowed_ips = {address: name}
        return mock.patch.object(egress, "resolve", return_value=({address: name}, []))

    def test_a_report_for_something_else_on_the_same_process_and_port_never_covers_a_kernel_line_to_an_outside_host(self):
        # Serve sent a UDP datagram to an allowed host on port 443, which the sandbox reported and
        # the kernel never logs, and connected over TCP to 192.0.2.1 on port 443, whose report was
        # lost. One report and one kernel line for one process and port: a report says no protocol.
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.5"]
        self.exact[(210, 51000)] = ["192.0.2.1"]
        with self.allowing():
            out = self.judged(self.withheld() + [report(210, 443, self.m.tag),
                                                 kernel_connect(210, 443, protocol="tcp", interface="en0", local=51000)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("192.0.2.1 port 443 (node)", out["why"])
        self.assertFalse(out["kernel"]["stood_in"])
        self.assertEqual([k["outside"] for k in out["kernel"]["unreported"]], [["192.0.2.1"]])

    def test_the_same_is_not_clean_on_a_mac_that_reported_every_test_connection(self):
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.5"]
        self.exact[(210, 51000)] = ["192.0.2.1"]
        with self.allowing():
            out = self.judged(self.withheld(made=3, reported=(1, 2, 3)) + [
                report(210, 443, self.m.tag), kernel_connect(210, 443, protocol="tcp", interface="en0", local=51000)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("192.0.2.1 port 443 (node)", out["why"])

    def test_a_report_never_covers_a_kernel_line_whose_address_was_never_read(self):
        # The report named an allowed host. The logged connection had closed before it could be
        # named, and nothing shows the report was for it.
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.5"]
        self.exact[(210, 51000)] = []
        with self.allowing():
            out = self.judged(self.withheld() + [report(210, 443, self.m.tag),
                                                 kernel_connect(210, 443, protocol="tcp", interface="en0", local=51000)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("whose address was never read: node port 443 (TCP): closed before it could be read", out["why"])
        self.assertNotIn("sandbox never reported", out["why"], "nothing shows whether this connection was reported")

    def test_as_many_reports_as_kernel_lines_cover_none_of_them_when_no_address_was_read(self):
        self.spawn(210, SERVE)
        lines = [report(210, 443, self.m.tag), report(210, 443, self.m.tag),
                 kernel_connect(210, 443, protocol="tcp", local=51000), kernel_connect(210, 443, protocol="tcp", local=51001)]
        out = self.judged(self.withheld() + lines)
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual(len(out["kernel"]["unreported"]), 2)

    def test_one_report_that_named_an_address_covers_every_kernel_line_to_that_address(self):
        # Where each went is known and is among the reported destinations, judged there.
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.5"]
        lines = [report(210, 443, self.m.tag)] + [
            kernel_connect(210, 443, protocol="tcp", local=51000 + i) for i in range(3)]
        with self.allowing():
            out = self.judged(self.withheld() + lines)
        self.assertEqual((out["verdict"], out["kernel"]["unreported"]), ("clean", []), out)
        self.assertEqual([(d["address"], d["reports"]) for d in out["destinations"]], [("203.0.113.5", 1)])

    def test_a_kernel_line_to_an_allowed_address_no_report_named_is_said_beside_the_reported_ones(self):
        self.spawn(210, SERVE)
        self.m.allowed_ips = {"203.0.113.5": "api.example", "203.0.113.6": "cdn.example"}
        self.names[(210, 443)] = ["203.0.113.5"]
        self.exact[(210, 51000)] = ["203.0.113.6"]
        with mock.patch.object(egress, "resolve", return_value=(dict(self.m.allowed_ips), [])):
            out = self.judged(self.withheld() + [report(210, 443, self.m.tag),
                                                 kernel_connect(210, 443, protocol="tcp", interface="en0", local=51000)])
        self.assertEqual(out["verdict"], "clean", out)
        self.assertIn("that no sandbox report named, each to an allowed host: 203.0.113.6 port 443 (cdn.example)", out["why"])
        self.assertEqual([k["addresses"] for k in out["kernel"]["unreported"]], [["203.0.113.6"]])

    def test_a_finding_in_the_kernel_log_stands_when_every_sandbox_report_arrived(self):
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.7"]
        out = self.judged(self.withheld(made=3, reported=(1, 2, 3)) + [kernel_connect(210, 443, protocol="tcp")])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.7 port 443 (node)", out["why"])

    def test_a_finding_in_the_kernel_log_stands_when_the_log_cannot_stand_in(self):
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.7"]
        out = self.judged(self.withheld(logged=(1, 2)) + [kernel_connect(210, 443, protocol="tcp")])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("there may have been more", out["why"])

    def test_a_run_with_every_report_stays_clean_when_the_kernel_log_could_not_be_read(self):
        self.k.failure = "the process table could not be read"
        out = self.judged(self.withheld(made=3, reported=(1, 2, 3), logged=()))
        self.assertEqual(out["verdict"], "clean", out)
        self.assertFalse(out["kernel"]["stood_in"])

    # What stops the kernel log standing in: each is unmeasured, never clean.

    def unmeasured(self, out, *said):
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("kernel's connection log could not stand in", out["why"])
        for words in said:
            self.assertIn(words, out["why"])
        self.assertFalse(out["kernel"]["stood_in"])
        self.assertIsNone(out["measured_to"])

    def test_a_skipped_line_during_the_run_is_unmeasured_never_clean(self):
        lines = self.withheld()
        lines[-1] = kline(kernel_connect(BEATS, 20010, process="egress-beat", skipped=1062))
        out = self.judged(lines)
        self.unmeasured(out, "skipped 3 lines")
        self.assertEqual(out["kernel"]["skipped"], {"udp": 3, "tcp": 0})

    def test_lines_the_kernel_counted_as_skipped_by_the_end_of_the_run_are_unmeasured(self):
        # No line read carried the count: the kernel's own total had risen when the run ended.
        self.read(self.withheld())
        self.settings["net.inet.tcp.log.rate_exceeded_total"] += 40
        self.k.close()
        out = self.m.judge()
        self.unmeasured(out, "skipped 40 lines")
        self.assertEqual(out["kernel"]["skipped"], {"udp": 0, "tcp": 40})

    def test_a_count_of_skipped_lines_that_cannot_be_read_at_the_end_is_unmeasured(self):
        self.read(self.withheld())
        self.k.settings = mock.Mock(side_effect=egress.Unavailable("sysctl said nothing"))
        self.k.close()
        self.unmeasured(self.m.judge(), "sysctl said nothing")

    def test_a_setting_of_the_log_changed_during_the_run_is_unmeasured(self):
        self.read(self.withheld())
        self.settings["net.inet.udp.log.enable"] = 0
        self.k.close()
        self.unmeasured(self.m.judge(), "net.inet.udp.log.enable")

    def test_a_test_connection_missing_from_the_kernel_log_is_unmeasured(self):
        self.unmeasured(self.judged(self.withheld(logged=(1, 2, 3, 4, 5, 6, 7, 9, 10))),
                        "1 of the 10 test connections the monitor made is not in the kernel's connection log")

    def test_a_line_in_a_shape_never_measured_is_unmeasured(self):
        odd = kernel_connect(999, 443).replace("<IPv4-redacted>", "192.0.2.1")
        out = self.judged(self.withheld() + [odd])
        self.unmeasured(out, "in a shape this reader was never measured on")
        self.assertEqual(out["kernel"]["unparsed"], 1)

    def test_a_line_by_a_short_lived_child_whose_pid_was_gone_before_it_was_seen_is_unmeasured_never_clean(self):
        # The process made its connection and exited between two looks at the process table, so
        # nothing says whether serve started it.
        out = self.judged(self.withheld() + [kernel_connect(250, 443, process="curl", protocol="tcp", interface="en0")])
        self.unmeasured(out, "could not be tied to this run or ruled out", "curl (pid 250) port 443")
        self.assertEqual(out["kernel"]["untied"], [{"process": "curl", "pid": 250, "port": 443, "protocol": "tcp",
                                                    "why": "its process was gone before it was ever seen"}])

    def test_a_line_by_a_process_started_under_launchd_during_the_run_is_unmeasured(self):
        self.spawn(260, 1, group=260, name="node")
        out = self.judged(self.withheld() + [kernel_connect(260, 443, protocol="tcp")])
        self.unmeasured(out, "node (pid 260) port 443")

    def on_macos(self, version):
        """The same run on a Mac of another macOS version, with a reading of its own."""
        self.reading["macos"] = version
        self.begin_reader()

    def test_a_route_for_ipv6_off_this_network_is_unmeasured(self):
        # On a macOS version whose log was never measured for IPv6 through a gateway. This route
        # was there at the end of the run, for one network's prefix and not for every address.
        self.on_macos(MACOS_NOT_MEASURED_THROUGH_A_GATEWAY)
        self.read(self.withheld())
        self.routes6 = ROUTES_HOME + ROUTE_BY_A_ROUTER
        self.k.close()
        self.unmeasured(self.m.judge(), "IPv6", "fd00:9abc:def0:1::/64 through fe80::f6aa:bbff:fecc:dd52%en0 on en0")

    def test_a_route_for_ipv6_that_was_there_only_between_two_test_connections_is_unmeasured(self):
        self.on_macos(MACOS_NOT_MEASURED_THROUGH_A_GATEWAY)
        self.read(self.withheld())
        self.routes6 = ROUTES_HOME + ROUTE_BY_A_ROUTER
        self.k.round()
        self.routes6 = ROUTES_HOME
        self.k.round()
        self.k.close()
        self.unmeasured(self.m.judge(), "IPv6", "fd00:9abc:def0:1::/64")

    def test_on_macos_27_2_the_gateway_route_its_log_was_measured_through_lets_the_log_stand_in(self):
        # The route was there at the end of the run.
        self.assertEqual(self.reading["macos"], MACOS_MEASURED_THROUGH_A_GATEWAY)
        self.read(self.withheld())
        self.routes6 = ROUTES_HOME + ROUTE_BY_A_ROUTER
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertTrue(out["kernel"]["stood_in"])
        self.assertIsNone(out["kernel"]["why"])

    def test_on_macos_27_2_that_route_there_only_between_two_test_connections_lets_the_log_stand_in(self):
        self.read(self.withheld())
        self.routes6 = ROUTES_HOME + ROUTE_BY_A_ROUTER
        self.k.round()
        self.routes6 = ROUTES_HOME
        self.k.round()
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertTrue(out["kernel"]["stood_in"])

    def test_where_the_macos_version_could_not_be_read_that_route_is_unmeasured(self):
        self.on_macos(None)
        self.routes6 = ROUTES_HOME + ROUTE_BY_A_ROUTER
        self.unmeasured(self.judged(self.withheld()), "IPv6", "fd00:9abc:def0:1::/64")

    def test_where_the_reading_came_back_as_no_record_that_route_is_unmeasured_and_the_look_does_not_raise(self):
        for nothing in (None, ["a list"], MACOS_MEASURED_THROUGH_A_GATEWAY, {"gap": None}):
            k = self.m.kernel = egress.Kernel(self.m, table=self.table, settings=lambda: dict(self.settings),
                                              routes6=lambda: ROUTES_HOME + ROUTE_BY_A_ROUTER,
                                              clock=lambda: self.now[0], me=ME, reading=lambda: nothing)
            k.begin()
            self.assertIn("fd00:9abc:def0:1::/64 through", k.routed or "", repr(nothing))

    def test_on_macos_27_2_a_default_route_through_a_gateway_beside_the_measured_one_is_unmeasured(self):
        # Not a line captured from a Mac: the measured route's gateway, for every address.
        self.read(self.withheld())
        self.routes6 = (ROUTES_HOME + ROUTE_BY_A_ROUTER +
                        "default                                 fe80::f6aa:bbff:fecc:dd52%en0           UGc                   en0\n")
        self.k.close()
        out = self.m.judge()
        self.unmeasured(out, "IPv6", "default through fe80::f6aa:bbff:fecc:dd52%en0 on en0")
        self.assertNotIn("fd00:9abc:def0:1::/64", out["why"])

    def test_a_route_for_ipv6_there_from_the_start_stops_the_log_standing_in_and_its_findings_stand(self):
        # The reader still reads: what the log shows of the run is judged on every Mac.
        self.reading["macos"] = MACOS_NOT_MEASURED_THROUGH_A_GATEWAY
        self.routes6 = ROUTES_HOME + ROUTE_BY_A_ROUTER
        self.begin_reader()
        self.assertIsNotNone(self.k.procs, "the reader did not begin")
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.7"]
        out = self.judged(self.withheld() + [kernel_connect(210, 443, protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.7 port 443 (node)", out["why"])
        self.assertIn("IPv6", out["kernel"]["why"])
        self.assertFalse(out["kernel"]["stood_in"])

    def test_a_routing_table_that_could_not_be_read_at_one_look_is_unmeasured(self):
        self.read(self.withheld())
        self.routes6 = egress.Unavailable("/usr/sbin/netstat could not read this Mac's IPv6 routes: it timed out")
        self.k.round()
        self.routes6 = ROUTES_HOME
        self.k.close()
        self.unmeasured(self.m.judge(), "could not read this Mac's IPv6 routes: it timed out")

    def test_a_routing_table_in_a_shape_never_measured_is_unmeasured(self):
        self.read(self.withheld())
        self.routes6 = "Routing tables\n\nInternet6:\nDestination Gateway Flags Netif Expire\ndefault\n"
        self.k.close()
        self.unmeasured(self.m.judge(), "IPv6 routing table", "'default'")

    def test_the_routes_are_looked_at_when_the_reader_begins_at_each_round_and_at_the_end(self):
        self.assertEqual(self.routes_read, 1)
        self.k.round()
        self.k.round()
        self.assertEqual(self.routes_read, 3)
        out = self.judged(self.withheld())
        self.assertEqual(self.routes_read, 4)
        self.assertIsNone(out["kernel"]["why"])

    def test_the_heartbeat_has_the_routes_looked_at_after_each_test_connection(self):
        looks = []

        def beat():
            looks.append(self.routes_read)
            if len(looks) == 3:
                self.m.beat_stop.set()
        with mock.patch.object(self.m, "_beat", side_effect=beat), mock.patch.object(egress, "BEAT_EVERY_S", 0.001):
            self.m._heartbeat()
        self.assertEqual(looks, [1, 2, 3], "one look when the reader began, then one after each test connection")
        self.assertEqual(self.routes_read, 4)

    def test_a_reader_that_was_never_shown_to_read_the_kernel_log_is_unmeasured(self):
        self.k.attached = False
        self.unmeasured(self.judged(self.withheld()), "was never shown to carry the kernel's connection lines")

    def test_a_process_table_that_stopped_being_read_is_unmeasured(self):
        self.read(self.withheld())
        self.table.pids = mock.Mock(side_effect=OSError("libproc said no"))
        self.tick()
        self.k.close()
        self.unmeasured(self.m.judge(), "libproc said no")

    def test_more_lines_than_the_reader_keeps_is_unmeasured(self):
        self.spawn(260, 1, group=260, name="node")
        with mock.patch.object(egress, "KERNEL_KEPT", 3):
            out = self.judged(self.withheld() + [kernel_connect(260, 443, local=51000 + i) for i in range(5)])
        self.unmeasured(out, "more than 3")

    # What the kernel log never excuses.

    def test_a_drive_test_connection_that_never_said_its_pid_is_unmeasured(self):
        # Without its pid it cannot be told from a connection by the drive helper beside it.
        self.spawn(700, 160, name="Python")  # the drive harness
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired")
        self.spawn(701, 700, name="egress-beat")
        out = self.judged(self.withheld() + [kernel_connect(701, 9, process="egress-beat")])
        self.unmeasured(out, "did not say which process made it")
        self.assertEqual(out["kernel"]["unreported"], [])

    def test_a_drive_test_connection_that_was_never_made_has_no_pid_to_say(self):
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired")
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "unmade", "the beat program is not there")
        self.read(self.withheld())
        self.k.close()
        self.assertIsNone(self.k.gap())

    def drive_call_that_said_no_pid(self):
        """A drive call whose test connection never said which process made it: the harness, the
        test connection's program and the drive helper, which sh ran in its own place, so both are
        children of the harness. Returns the two programs' lines to the test connection's port."""
        self.spawn(700, 160, name="Python")  # the drive harness
        egress.ledger_write(self.m.ledger, "drive-700-1-before", "fired", now=lambda: self.now[0])
        self.spawn(701, 700, name="egress-beat")
        self.spawn(702, 700, name="perl")
        return [kernel_connect(701, 9, process="egress-beat", local=51001),
                kernel_connect(702, 9, process="perl", local=51002)]

    def test_a_drive_helpers_connect_to_the_test_port_on_another_host_is_a_finding_though_a_test_connection_said_no_pid(self):
        # The test connection goes to one address. A line that was read going anywhere else is not it.
        lines = self.drive_call_that_said_no_pid()
        self.exact[(702, 51002)] = ["203.0.113.9"]
        out = self.judged(self.withheld() + lines)
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.9 port 9 (perl)", out["why"])
        self.assertEqual([(k["pid"], k["outside"]) for k in out["kernel"]["unreported"]], [(702, ["203.0.113.9"])])

    def test_the_same_is_a_finding_when_every_report_arrived(self):
        lines = self.drive_call_that_said_no_pid()
        self.exact[(702, 51002)] = ["203.0.113.9"]
        out = self.judged(self.withheld(reported=range(1, 11)) + lines)
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("203.0.113.9 port 9 (perl)", out["why"])

    def test_a_connect_that_may_be_the_drive_helpers_or_the_unsaid_test_connection_is_unmeasured_though_every_report_arrived(self):
        # Both closed before they were read: nothing tells the helper's from the test connection's,
        # so neither is judged, and a run in which a connection went unjudged is never clean.
        lines = self.drive_call_that_said_no_pid()
        out = self.judged(self.withheld(reported=range(1, 11)) + lines)
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("cannot be told from", out["why"])
        self.assertIn("perl (pid 702)", out["why"])
        self.assertEqual([(u["pid"], u["addresses"]) for u in out["kernel"]["unjudged"]], [(701, []), (702, [])])
        self.assertEqual(out["kernel"]["unreported"], [])
        self.assertIsNone(out["measured_to"])

    def test_a_connect_to_the_test_connections_own_address_is_unjudged_too(self):
        lines = self.drive_call_that_said_no_pid()
        self.exact[(702, 51002)] = [egress.ATTACH_ADDRESS]
        out = self.judged(self.withheld(reported=range(1, 11)) + lines[1:])
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertEqual([(u["pid"], u["addresses"]) for u in out["kernel"]["unjudged"]], [(702, ["198.51.100.1"])])

    def test_a_test_connection_that_said_no_pid_and_left_no_line_changes_nothing_when_every_report_arrived(self):
        self.drive_call_that_said_no_pid()
        out = self.judged(self.withheld(reported=range(1, 11)))
        self.assertEqual((out["verdict"], out["kernel"]["unjudged"]), ("clean", []), out)

    def test_once_the_test_connection_said_its_pid_the_helpers_connect_to_its_port_is_judged_as_before(self):
        lines = self.drive_call_that_said_no_pid()
        egress.ledger_write(self.m.ledger, "drive-700-1-before-pid", "pid", pid=701, now=lambda: self.now[0])
        out = self.judged(self.withheld(reported=range(1, 11)) + lines)
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("perl port 9 (UDP): closed before it could be read", out["why"])
        self.assertEqual(out["kernel"]["unjudged"], [])

    def test_the_attach_canarys_command_is_made_from_the_port_and_the_address_the_reader_knows_it_by(self):
        with open(egress.__file__, errors="replace") as f:
            written = [line for line in f if line.startswith("ATTACH = ")]
        self.assertEqual(len(written), 1, written)
        self.assertIn("ATTACH_PORT", written[0], "the port is written twice, so one can change without the other")
        self.assertIn("ATTACH_ADDRESS", written[0])
        self.assertEqual(egress.ATTACH, "{ :; } 3<>/dev/udp/%s/%d" % (egress.ATTACH_ADDRESS, egress.ATTACH_PORT))

    def test_a_line_is_timed_by_the_kernels_own_stamp(self):
        # The process that held the pid when the kernel wrote the line, never when it was read.
        self.spawn(270, SERVE, name="curl")
        then = self.now[0]
        self.exits(270)
        self.now[0] += 120
        self.spawn(270, 160, name="make", free=True)
        stamp = datetime.datetime.fromtimestamp(then, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f%z")
        line = json.dumps({"eventMessage": kernel_connect(270, 443, process="curl", protocol="tcp"),
                           "timestamp": stamp}).encode() + b"\n"
        out = self.judged(self.withheld() + [line])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([k["process"] for k in out["kernel"]["unreported"]], ["curl"])

    def test_finish_waits_for_the_last_lines_and_reads_the_kernels_counts_once_the_stream_has_ended(self):
        # A line skipped at the very end is counted only by a reading taken after the last line.
        self.read(self.withheld())
        self.m.started_at = v.utc_now()
        order = []
        settle, close = self.k.settle, self.k.close
        with mock.patch.object(self.m, "_last_beat"), mock.patch.object(self.m, "_canary_seen", return_value=True), \
                mock.patch.object(self.m, "_settle"), mock.patch.object(self.m, "_stop_beats"), \
                mock.patch.object(self.m, "stop_stream", side_effect=lambda: order.append("the stream stopped")), \
                mock.patch.object(self.k, "settle", side_effect=lambda: order.append("settled") or settle()), \
                mock.patch.object(self.k, "close", side_effect=lambda: order.append("counts read") or close()):
            out = self.m.finish()
        self.assertEqual(order[:3], ["settled", "the stream stopped", "counts read"])
        self.assertEqual((out["verdict"], out["kernel"]["stood_in"]), ("clean", True), out)

    def test_the_kernel_reader_is_told_the_beat_programs_pid_before_its_first_test_connection(self):
        order = []
        beat = self.m._beat

        def made():
            os.makedirs(self.m.run_dir, exist_ok=True)  # the real one makes the run's own folder too
            with open(self.m.beat_program, "w") as f:
                f.write("stand in\n")
        self.addCleanup(self.m._stop_beats)
        with mock.patch.object(self.m, "_make_beat_program", side_effect=made), \
                mock.patch.object(self.m, "_beat_argv", return_value=["/bin/sh", "-c", SH_LOOP_OK]), \
                mock.patch.object(self.k, "beats_by", side_effect=lambda pid: order.append(("its pid", pid))), \
                mock.patch.object(self.k, "calibrate", side_effect=lambda: order.append("checked")), \
                mock.patch.object(self.m, "_beat", side_effect=lambda: order.append("a test connection") or beat()):
            self.m._start_beats()
        self.assertIsNone(self.m.beat_failure)
        self.assertEqual(order, [("its pid", self.m.beat_proc.pid), "a test connection", "checked"])

    def test_a_beat_program_that_failed_stays_unmeasured(self):
        self.m.beat_failure = "the beat program ended by itself (exit 1) before the run was over"
        out = self.judged(self.withheld())
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertFalse(out["kernel"]["stood_in"])

    def test_a_drive_call_with_no_test_connection_after_it_stays_unmeasured(self):
        self.read(self.withheld())
        self.k.close()
        self.m.ledger_found["drive"]["unclosed"] = 1
        self.assertEqual(self.m.judge()["verdict"], "unmeasured")

    def test_a_reader_that_stopped_on_an_error_stays_unmeasured(self):
        self.read(self.withheld())
        self.k.close()
        self.m.reader_error = "OSError: no space left"
        self.assertEqual(self.m.judge()["verdict"], "unmeasured")

    def test_a_run_with_no_test_connection_at_all_stays_unmeasured(self):
        out = self.judged([])
        self.assertEqual(out["verdict"], "unmeasured", out)

    # What is no connection off this machine.

    def test_a_tcp_connection_over_the_loopback_interface_stayed_on_this_machine(self):
        # This Mac's own LAN address: the sandbox never reports it and the kernel logs it on lo0.
        self.spawn(210, SERVE)
        out = self.judged(self.withheld() + [kernel_connect(210, 5173, protocol="tcp", interface="lo0"),
                                             kernel_connect(210, 5173, protocol="tcp", family=6, interface="lo0")])
        self.assertEqual((out["verdict"], out["kernel"]["this_machine"], out["kernel"]["unreported"]), ("clean", 2, []), out)

    def test_a_udp_connect_named_as_this_macs_own_address_stayed_on_this_machine(self):
        self.spawn(210, SERVE)
        self.m.proc = FakeStream(self.withheld() + [kline(kernel_connect(210, 33003, local=53367))])
        sockets = lsof_answers({210: ["192.168.1.20:53367->192.168.1.20:33003", "192.168.1.20:53368->203.0.113.7:33003"]})
        with mock.patch.object(egress.subprocess, "run", side_effect=sockets), \
                mock.patch.object(egress, "own_address", side_effect=lambda ip: str(ip) == "192.168.1.20"):
            self.m._read()
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["kernel"]["this_machine"], out["kernel"]["unreported"]), ("clean", 1, []), out)

    def test_a_kernel_line_is_named_by_the_socket_with_its_own_local_port(self):
        sockets = lsof_answers({210: ["192.168.1.20:53367->198.51.100.9:443", "192.168.1.20:53368->203.0.113.7:443",
                                      "[fddd::2]:53369->[fddd::dead:beef]:443"]})
        with mock.patch.object(egress.subprocess, "run", side_effect=sockets), \
                mock.patch.object(egress, "own_address", return_value=False):
            self.assertEqual(self.m._name_exact(210, 53368, 443), (["203.0.113.7"], None, []))
            self.assertEqual(self.m._name_exact(210, 53369, 443), (["fddd::dead:beef"], None, []))
            self.assertEqual(self.m._name_exact(210, 60000, 443), ([], None, []))

    def test_a_connect_the_kernel_turned_down_is_counted_and_is_no_connection(self):
        # No route to the host: the program was told so, and the line carries no port.
        self.spawn(210, SERVE)
        out = self.judged(self.withheld() + [kernel_connect(210, 0, family=6, local=0, error=65)])
        self.assertEqual((out["verdict"], out["kernel"]["failed"], out["kernel"]["unreported"]), ("clean", 1, []), out)

    # The record.

    def test_the_receipt_says_what_the_kernel_log_showed(self):
        self.spawn(300, 160, name="curl")
        out = self.judged(self.withheld() + [kernel_connect(300, 443, process="curl", protocol="tcp"),
                                             kernel_connect(150, 443, process="Finder", protocol="tcp")])
        k = out["kernel"]
        self.assertEqual((k["state"], k["why"], k["lines"], k["others"], k["test_connections"], k["skipped"]),
                         ("measured", None, 12, 2, {"made": 10, "logged": 10}, {"udp": 0, "tcp": 0}), k)

    def test_a_connection_that_may_be_the_runs_is_written_into_the_record(self):
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.7"]
        self.judged(self.withheld() + [kernel_connect(210, 443, protocol="tcp", interface="en0")])
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            events = [json.loads(line) for line in f]
        got = [e for e in events if e["event"] == "kernel"]
        self.assertEqual([(e["whose"], e["process"], e["pid"], e["port"], e["protocol"], e["addresses"]) for e in got],
                         [("run", "node", 210, 443, "tcp", ["203.0.113.7"])])

    def test_a_kernel_line_that_cannot_be_handled_never_stops_the_sandbox_reports_being_read(self):
        self.spawn(210, SERVE)
        self.names[(210, 443)] = ["203.0.113.7"]
        with mock.patch.object(self.k, "_connect", side_effect=RuntimeError("boom")):
            out = self.judged([kernel_connect(210, 443)] + self.withheld(made=2, reported=(1, 2)) +
                              [report(210, 443, self.m.tag)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("RuntimeError: boom", out["kernel"]["why"])

    def test_a_line_read_before_the_reader_was_shown_to_read_is_not_the_runs(self):
        self.k.attached = False
        self.spawn(210, SERVE)
        self.read([kernel_connect(210, 443)])
        self.assertEqual(self.k.kept, [])


SETUP = 180  # setup's own process in these tables, which leads its group


class KernelStampsWithTheWallClockApart:
    def test_a_line_is_timed_by_the_kernels_own_stamp_though_the_wall_clock_reads_another_time(self):
        self.spawn(270, SERVE, name="curl")
        then = self.now[0]
        self.exits(270)
        self.now[0] += 120
        self.spawn(270, 160, name="make", free=True)
        stamp = datetime.datetime.fromtimestamp(then, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f%z")
        line = json.dumps({"eventMessage": kernel_connect(270, 443, process="curl", protocol="tcp"),
                           "timestamp": stamp}).encode() + b"\n"
        with mock.patch.dict(os.environ, {"OS_CLOCK_NOW": "%.6f" % self.now[0]}):
            out = self.judged(self.withheld() + [line])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([k["process"] for k in out["kernel"]["unreported"]], ["curl"])

    def test_a_line_is_timed_as_read_now_where_the_systems_clock_cannot_be_read(self):
        self.spawn(270, SERVE, name="curl")
        stamp = datetime.datetime.fromtimestamp(self.now[0], datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f%z")
        line = json.dumps({"eventMessage": kernel_connect(270, 443, process="curl", protocol="tcp"),
                           "timestamp": stamp}).encode() + b"\n"
        with mock.patch.dict(os.environ, {"OS_CLOCK_NOW": "not a time"}):
            out = self.judged(self.withheld() + [line])
        self.assertNotIn("could not be handled", json.dumps(out))
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([k["process"] for k in out["kernel"]["unreported"]], ["curl"])


class KernelStampsWithTheWallClockAYearAhead(KernelStampsWithTheWallClockApart, KernelFixture):
    wall_ahead = 365 * 86400.0


class KernelStampsWithTheWallClockADayBehind(KernelStampsWithTheWallClockApart, KernelFixture):
    wall_ahead = -86400.0


class KernelSetup(KernelFixture):
    """Setup's connections in the kernel's connection log (claude-config#5343): tied to setup by its
    process, judged against setup's own hosts while setup ran, and as the app's once it had ended."""

    allow = tuple(v.EGRESS_LOCAL_HOSTS) + (API,)
    monitor_args = {"setup_allow": list(v.EGRESS_LOCAL_HOSTS) + [REGISTRY]}

    def begin_reader(self):
        """Setup starts before serve does, runs two processes, and has ended by the time serve starts."""
        self.table.procs = dict(BASE)
        self.k = self.m.kernel = egress.Kernel(self.m, table=self.table, settings=lambda: dict(self.settings),
                                               routes6=self.routes, clock=lambda: self.now[0], me=ME,
                                               reading=lambda: dict(MEASURED_READING))
        self.m.clock = lambda: self.now[0]
        self.k.begin()
        self.k.attached = True
        self.spawn(BEATS, ME, name="egress-beat")
        self.k.beats_by(BEATS)
        self.spawn(SETUP, ME, group=SETUP, name="sh")
        self.m.setup_started(SETUP)
        self.spawn(181, SETUP)
        # The listing of open internet sockets taken at setup's end: none, unless a test says.
        self.still_open = []
        self.m.open_sockets = self.listing

    def listing(self):
        if isinstance(self.still_open, Exception):
            raise self.still_open
        return list(self.still_open)

    def end_setup(self, left=()):
        """Setup's command ends, with everything it started but `left`, and serve starts."""
        self.exits(*[pid for pid in (SETUP, 181) if pid not in left])
        self.m.setup_ended()
        self.now[0] += 1.0
        self.spawn(SERVE, ME, name="sh")
        self.m.serve_started(SERVE)

    def tie(self, pid, when=None):
        return self.k.kind(self.k.procs.at(pid, self.now[0] if when is None else when))[0]

    def test_setup_and_what_it_started_are_setups_and_never_the_monitors_own(self):
        self.spawn(182, 181)
        self.table.procs[183] = (1, SETUP, "node")  # in setup's group, first seen after its parent had exited
        self.tick()
        self.assertEqual([self.tie(p) for p in (SETUP, 181, 182, 183)], ["setup"] * 4)
        self.assertEqual(self.tie(BEATS), "own")

    def test_serve_is_still_the_runs_beside_a_setup(self):
        self.end_setup()
        self.spawn(210, SERVE)
        self.assertEqual([self.tie(SERVE), self.tie(210)], ["run", "run"])

    def test_what_setup_left_in_a_session_of_its_own_is_listed_as_setups_long_after_setup_has_ended(self):
        self.spawn(182, 181, group=182, name="daemon")
        self.end_setup()
        self.now[0] += 600.0
        self.assertEqual(sorted((rec["pid"], whose) for rec, whose in self.m.still_running()),
                         [(182, "setup"), (SERVE, "run")])

    def connects(self, pid, port):
        return kernel_connect(pid, port, protocol="tcp", interface="en0")

    def setup_reaches(self, *more, names=(REGISTRY,)):
        """Setup's child reports a connection and the kernel logs it, then `more` lines."""
        self.names[(181, 443)] = list(names)
        self.read(self.withheld() + [report(181, 443, self.m.setup_tag, at=self.now[0]), self.connects(181, 443)]
                  + list(more))

    def placed(self, out):
        return [(d["address"], d["allowed"], d["when"]) for d in out["destinations"]]

    def test_a_setup_connection_in_the_log_is_judged_against_setups_list(self):
        self.setup_reaches()
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("clean", [(REGISTRY, True, "during")]), out)

    def test_a_log_that_was_not_whole_leaves_setup_its_excuse_where_nothing_was_left_open(self):
        # Every test connection is reported, so nothing asks the log to stand in, and the kernel
        # skipped a line. What decides setup's excuse is the listing of open connections alone.
        self.names[(181, 443)] = [REGISTRY]
        self.read(self.withheld(reported=range(1, 11)) + [
            report(181, 443, self.m.setup_tag, at=self.now[0]), self.connects(181, 443),
            kernel_connect(BEATS, 20011, process="egress-beat", skipped=1060)])
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["kernel"]["state"], "unmeasured", out)
        self.assertEqual((out["verdict"], self.placed(out)), ("clean", [(REGISTRY, True, "during")]), out)

    def test_a_setup_report_with_no_line_in_the_log_is_judged_against_setups_list(self):
        self.names[(181, 443)] = [REGISTRY]
        self.read(self.withheld(reported=range(1, 11)) + [report(181, 443, self.m.setup_tag, at=self.now[0])])
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("clean", [(REGISTRY, True, "during")]), out)

    def test_a_reported_connection_to_a_host_still_held_is_judged_once_as_the_apps_with_its_line(self):
        self.still_open = [held(REGISTRY, pid=181, process="node")]
        self.setup_reaches()
        self.end_setup(left=(181,))
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], self.placed(out)), ("not-clean", [(REGISTRY, False, "open")]), out)
        # The report names the line's address, so the line is no connection that no report named.
        self.assertEqual(out["kernel"]["unreported"], [], out)

    def test_a_connection_to_a_host_still_held_that_only_the_kernel_logged_is_judged_as_the_apps(self):
        self.still_open = [held(REGISTRY, pid=950, process="keeper")]
        self.names[(181, 443)] = [REGISTRY]
        self.read(self.withheld() + [self.connects(181, 443)])
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(k["outside"], k["by"], k["when"]) for k in out["kernel"]["unreported"]],
                         [([REGISTRY], "setup", "open")])
        self.assertIn("still open when setup had ended", out["why"])
        self.assertIn("held by keeper (pid 950)", out["why"])

    def test_with_no_listing_a_connection_only_the_kernel_logged_is_excused_by_neither_list_alone(self):
        self.still_open = egress.Unavailable("lsof did not answer within 10s")
        self.names[(181, 443)] = [REGISTRY]
        self.read(self.withheld() + [self.connects(181, 443)])
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(k["outside"], k["by"], k["when"]) for k in out["kernel"]["unreported"]],
                         [([REGISTRY], "setup", "unchecked")])
        self.assertIn("lsof did not answer within 10s", out["why"])

    def strangers_take_setups_and_serves_numbers(self):
        """Setup leaves a daemon in a session of its own (182), its command exits and is collected,
        and before the monitor is told setup is over its number goes to a stranger that leads a
        group of its own with a child in it. Then serve starts, exits, and its number goes to a
        second stranger. Returns the strangers' pids."""
        self.spawn(182, 181, group=182, name="daemon")
        self.exits(SETUP, 181)
        self.now[0] += 1.0
        self.spawn(SETUP, 160, group=SETUP, name="zsh")
        self.spawn(191, SETUP, name="vim")
        self.m.setup_ended()
        self.now[0] += 1.0
        self.spawn(SERVE, ME, name="sh")
        self.m.serve_started(SERVE)
        self.exits(SERVE)
        self.now[0] += 600.0
        self.spawn(SERVE, 160, group=SERVE, name="zsh")
        self.spawn(215, SERVE, name="vim")
        return (SETUP, 191, SERVE, 215)

    def test_a_stranger_given_setups_number_before_setup_was_over_is_not_listed_as_setups(self):
        strangers = self.strangers_take_setups_and_serves_numbers()
        listed = sorted((rec["pid"], whose) for rec, whose in self.m.still_running())
        self.assertEqual(listed, [(182, "setup")], "a process the run never started was tied to it: %s" % (strangers,))

    @contextlib.contextmanager
    def signals_by_table(self):
        """A stop's signals as they would land on this table: a signal to a pid ends the process
        there now and is recorded, and the start time a stop reads is the table's. Nothing is sent."""
        sent = []

        def kill(pid, sig):
            sent.append((pid, signal.Signals(sig).name))
            self.table.procs.pop(pid, None)

        def there(pinned):
            return [pid for pid, s in pinned.items() if pid in self.table.procs and self.table.started(pid) == s]

        with mock.patch.object(run_session, "process_started", self.table.started), \
                mock.patch.object(run_session, "still_there", there), \
                mock.patch.object(run_session.os, "kill", kill), \
                mock.patch.object(run_session.os, "killpg", lambda pgid, sig: sent.append(("group", pgid, sig))), \
                mock.patch.object(run_session, "nap", lambda s: None):
            yield sent

    def test_a_stop_ends_what_setup_left_and_signals_no_stranger_given_setups_or_serves_number(self):
        strangers = self.strangers_take_setups_and_serves_numbers()
        with self.signals_by_table() as sent:
            ended, left, unread, _ = run_session.end_started(self.tmp.name + "/stop", self.m, 0.0)
        self.assertEqual(sent, [(182, "SIGTERM")], "the stop signaled a process the run never started: %s"
                         % (strangers,))
        self.assertEqual(([e["pid"] for e in ended], left, unread), ([182], [], None))
        self.assertEqual([p for p in strangers if p in self.table.procs], list(strangers))

    def test_a_cut_off_kills_what_setup_left_and_signals_no_stranger_given_setups_or_serves_number(self):
        strangers = self.strangers_take_setups_and_serves_numbers()
        with self.signals_by_table() as sent:
            run_session.end_started(self.tmp.name + "/cut", self.m, 0.0, kill_only=True)
        self.assertEqual(sent, [(182, "SIGKILL")], "the cut off signaled a process the run never started: %s"
                         % (strangers,))
        self.assertEqual([p for p in strangers if p in self.table.procs], list(strangers))

    def test_a_supervisor_leaving_kills_what_setup_left_and_signals_no_stranger_given_its_numbers(self):
        strangers = self.strangers_take_setups_and_serves_numbers()
        with self.signals_by_table() as sent:
            run_session.kill_started(self.m)
        self.assertEqual(sent, [(182, "SIGKILL")], "a supervisor on its way out signaled a stranger: %s"
                         % (strangers,))

    def test_a_later_process_given_the_number_setup_had_is_not_setups(self):
        self.end_setup()
        self.now[0] += 100.0
        self.spawn(SETUP, ME, name="python3")  # as one of the monitor's own short programs would be
        self.spawn(191, SETUP, group=SETUP)
        self.tick()
        self.assertEqual([self.tie(SETUP), self.tie(191)], ["own", "own"])

    def test_a_connection_setup_made_that_only_the_kernel_logged_is_judged_against_setups_list(self):
        self.names[(181, 443)] = [REGISTRY]
        self.read(self.withheld() + [self.connects(181, 443)])
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "clean", out)
        self.assertTrue(out["kernel"]["stood_in"])
        self.assertEqual([(k["addresses"], k["outside"], k["by"], k["when"]) for k in out["kernel"]["unreported"]],
                         [([REGISTRY], [], "setup", "during")])
        self.assertIn("%s port 443 (%s, by setup)" % (REGISTRY, REGISTRY), out["why"])

    def test_a_connection_setup_made_outside_its_list_that_only_the_kernel_logged_is_not_clean(self):
        self.names[(181, 443)] = [API]
        self.read(self.withheld() + [self.connects(181, 443)])
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("connections by setup to hosts outside egress.setup_allow that no sandbox report named: %s port 443"
                      % API, out["why"])

    def test_the_app_reaching_setups_host_in_the_kernels_log_is_not_clean_as_before(self):
        self.end_setup()
        self.spawn(210, SERVE)
        self.names[(210, 443)] = [REGISTRY]
        out = self.judged(self.withheld() + [kernel_connect(210, 443, protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("connections by serve or the drive helper to hosts outside egress.allow that no sandbox report"
                      " named: %s port 443" % REGISTRY, out["why"])

    def test_a_process_setup_left_running_is_judged_as_the_app_is_in_the_kernels_log_too(self):
        self.end_setup(left=(181,))
        self.names[(181, 443)] = [REGISTRY]
        out = self.judged(self.withheld() + [kernel_connect(181, 443, protocol="tcp", interface="en0")])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertIn("after setup had ended", out["why"])
        self.assertEqual([(k["outside"], k["when"]) for k in out["kernel"]["unreported"]], [([REGISTRY], "after")])

    def test_a_report_made_while_setup_ran_covers_no_connection_the_same_process_made_after_it_ended(self):
        # One process, one port, the registry both times: the report is of the connection made
        # while setup ran, and the line the kernel wrote after setup ended is a connection no
        # report was read for.
        self.setup_reaches()
        self.end_setup(left=(181,))
        out = self.judged([kernel_connect(181, 443, protocol="tcp", interface="en0", local=51001)])
        self.assertEqual(out["verdict"], "not-clean", out)
        self.assertEqual([(k["outside"], k["when"]) for k in out["kernel"]["unreported"]], [([REGISTRY], "after")])

    def test_a_setup_connection_the_sandbox_reported_is_judged_once_by_its_report(self):
        self.setup_reaches()
        self.end_setup()
        self.k.close()
        out = self.m.judge()
        self.assertEqual((out["verdict"], out["kernel"]["unreported"]), ("clean", []), out)
        self.assertEqual([(d["address"], d["reports"], d["when"]) for d in out["destinations"]], [(REGISTRY, 1, "during")])

    def test_a_line_by_setup_is_recorded_as_setups_when_it_is_read(self):
        self.names[(181, 443)] = [REGISTRY]
        self.read([kernel_connect(181, 443, protocol="tcp", interface="en0")])
        with open(egress.shown(self.m.rdir, "egress.jsonl")) as f:
            self.assertEqual([(e["pid"], e["whose"]) for e in map(json.loads, f) if e.get("event") == "kernel"],
                             [(181, "setup")])


class KernelStarting(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.m = egress.Monitor(self.tmp.name, RID, list(v.EGRESS_LOCAL_HOSTS), 0.5)
        self.settings = dict(MEASURED_SETTINGS)
        self.made = []

    def kernel(self, connect, table=None, **kw):
        k = self.m.kernel = egress.Kernel(self.m, table=table or FakeTable(BASE), settings=lambda: dict(self.settings),
                                          routes6=lambda: ROUTES_HOME, me=ME, connect=connect,
                                          reading=lambda: dict(MEASURED_READING), **kw)
        self.addCleanup(k.close)
        return k

    def test_the_monitor_starts_its_one_stream_asking_for_the_kernels_lines_too(self):
        asked = []

        def popen(argv, **kw):
            asked.append(argv)
            raise OSError("as far as this case goes")
        self.m.sandbox = self.m.log = sys.executable  # programs that are there, and never run
        with mock.patch.object(egress.sys, "platform", "darwin"), mock.patch.object(egress, "resolve", return_value=({}, [])), \
                mock.patch.object(egress.subprocess, "Popen", side_effect=popen):
            self.assertIn("as far as this case goes", self.m.start())
        (argv,) = asked
        self.assertEqual(argv[-2:], ["--predicate", egress.stream_predicate(self.m.tag)])
        self.assertIn(egress.STREAM_WATCHER, argv, "the one stream is the one that ends with its supervisor")

    def test_the_kernel_reader_starts_once_the_stream_is_attached_and_before_the_first_test_connection(self):
        # Every test connection is looked for in the kernel's log, the first one included.
        order = []

        def step(name, result=None):
            return lambda *a, **kw: order.append(name) or result
        self.m.sandbox = self.m.log = sys.executable  # programs that are there, and never run
        with mock.patch.object(egress.sys, "platform", "darwin"), mock.patch.object(egress, "resolve", return_value=({}, [])), \
                mock.patch.object(egress.subprocess, "Popen", return_value=FakeStream([])), \
                mock.patch.object(self.m, "_attached", side_effect=step("attached", True)), \
                mock.patch.object(self.m.kernel, "start", side_effect=step("the kernel reader started")), \
                mock.patch.object(self.m, "_start_beats", side_effect=step("the first test connection")), \
                mock.patch.object(self.m, "_canary_seen", side_effect=step("the first canary", True)):
            self.m.start()
        self.assertEqual(order, ["attached", "the kernel reader started", "the first test connection", "the first canary"])

    def test_its_own_connections_are_made_until_the_stream_shows_one(self):
        def connect(port):
            self.made.append(port)
            if len(self.made) == 3:  # the stream attached in time for the third
                self.k.line(kernel_connect(ME, port, process="Python"))
        self.m.egress_s = 30  # a limit, never a wait: each connection is waited for ATTACH_RETRY_S at most
        self.k = self.kernel(connect)
        self.k.start()
        self.assertEqual((self.k.failure, self.k.attached, len(self.made)), (None, True, 3))
        self.assertEqual(len(set(self.made)), 3, "each of its connections goes to a port of its own")

    def test_a_stream_that_never_shows_the_kernels_lines_cannot_stand_in_and_the_run_goes_on(self):
        self.k = self.kernel(lambda port: None)
        self.k.start()
        self.assertFalse(self.k.attached)
        self.assertIn("showed none of the monitor's own", self.k.failure)
        self.assertEqual(self.k.field()["state"], "unmeasured")

    def test_settings_that_were_never_measured_cannot_stand_in(self):
        self.settings["net.inet.tcp.log.enable"] = 0
        self.k = self.kernel(lambda port: self.fail("no connection is made once the settings are known to be short"))
        self.k.start()
        self.assertIn("net.inet.tcp.log.enable", self.k.failure)

    def test_what_the_run_starts_is_still_watched_for_where_the_kernels_log_cannot_stand_in(self):
        # Ending what a run started rests on the process table alone (claude-config#5444).
        self.settings["net.inet.tcp.log.enable"] = 0
        table = FakeTable(BASE)
        self.k = self.kernel(lambda port: None, table=table)
        self.k.start()
        self.assertIn("net.inet.tcp.log.enable", self.k.failure)
        self.assertTrue(self.k.procs.thread.is_alive(), "nothing is looking at the process table")
        table.procs[SERVE] = (ME, SERVE, "sh")
        self.k.serve(SERVE)
        table.procs[211] = (SERVE, 211, "daemon")
        self.assertEqual(sorted((rec["pid"], whose) for rec, whose in self.k.still_running()),
                         [(SERVE, "run"), (211, "run")])

    def test_a_check_that_calls_launchd_sandboxed_cannot_be_relied_on(self):
        self.k = self.kernel(lambda port: None, table=FakeTable(BASE, free=()))
        self.k.start()
        self.assertIn("launchd", self.k.failure)

    def test_a_check_that_calls_the_beat_program_free_of_its_sandbox_cannot_be_relied_on(self):
        table = FakeTable({**BASE, BEATS: (ME, BEATS, "egress-beat")}, free=(1, BEATS))
        self.k = self.kernel(lambda port: self.k.line(kernel_connect(ME, port, process="Python")), table=table)
        self.k.start()
        self.k.beats_by(BEATS)
        self.k.calibrate()
        self.assertIn("beat program", self.k.failure)

    def test_a_process_table_that_cannot_be_read_cannot_stand_in(self):
        table = FakeTable(BASE)
        table.pids = mock.Mock(side_effect=OSError("libproc said no"))
        self.k = self.kernel(lambda port: None, table=table)
        self.k.start()
        self.assertIn("libproc said no", self.k.failure)

    def test_the_monitors_start_never_waits_on_or_fails_for_the_kernel_log(self):
        self.k = self.kernel(mock.Mock(side_effect=OSError("no socket")))
        self.k.start()  # never raises
        self.assertIn("no socket", self.k.failure)

    def test_settling_waits_for_a_late_line_of_a_test_connection_and_never_past_its_limit(self):
        self.k = self.kernel(lambda port: self.k.line(kernel_connect(ME, port, process="Python")))
        self.k.start()
        self.k.beats_by(BEATS)
        fired(self.m, 2)
        for b in self.m.beats:
            b["t"] = time.monotonic()
        self.k.line(kernel_connect(BEATS, 20001, process="egress-beat"))
        late = threading.Timer(0.2, lambda: self.k.line(kernel_connect(BEATS, 20002, process="egress-beat")))
        started = wy.begin("egress-kernel-late-line")
        late.start()
        self.addCleanup(late.cancel)
        with mock.patch.object(egress, "SETTLE_S", 30):
            self.k.settle()
        ok, said = wy.within(started, 10, 30, "settling for a late kernel line")
        self.assertTrue(ok, "settling waits on the line, never the whole limit: " + said)
        self.assertEqual(self.k.field()["test_connections"], {"made": 2, "logged": 2})
        started = wy.begin("egress-kernel-settle-limit")
        self.m.beats[0]["t"] = time.monotonic()
        fired_again = dict(self.m.beats[0], beat=3, port=20003, t=time.monotonic())
        self.m.beats.append(fired_again)
        with mock.patch.object(egress, "SETTLE_S", 0.2):
            self.k.settle()
        waited, waited_said = wy.at_least(started, 0.2)
        ok, said = wy.within(started, 5, what="settling for a kernel line to its limit")
        self.assertTrue(ok, said)
        self.assertTrue(waited, "settling ended before its limit, so its wait to the limit was never exercised: " + waited_said)
        self.assertEqual(self.k.field()["test_connections"], {"made": 3, "logged": 2})


class LinuxStartTimeTests(unittest.TestCase):
    """linux_process_started read from a /proc laid out in a folder, so it runs on any system."""

    def setUp(self):
        self.proc = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.proc)

    def mounted(self):
        os.mkdir(os.path.join(self.proc, "self"))
        with open(os.path.join(self.proc, "stat"), "w") as f:
            f.write("cpu  1 2 3\nbtime 1700000000\n")

    def test_a_pid_with_no_entry_under_a_mounted_proc_is_no_process(self):
        self.mounted()
        self.assertIsNone(egress.linux_process_started(4242, proc=self.proc))

    def test_a_proc_that_is_not_mounted_is_an_error_and_never_no_process(self):
        # No process would let a stop treat every recorded number as gone and signal nothing.
        with self.assertRaises(OSError):
            egress.linux_process_started(4242, proc=self.proc)

    def test_the_start_is_the_boot_time_plus_the_ticks_after_it(self):
        # The control, with a program name holding a space and a closing parenthesis.
        self.mounted()
        os.mkdir(os.path.join(self.proc, "42"))
        with open(os.path.join(self.proc, "42", "stat"), "w") as f:
            f.write("42 (a) b) S" + " 1" * 18 + " 12345 0 0\n")
        with mock.patch.object(egress.os, "sysconf", return_value=100):
            self.assertEqual(egress.linux_process_started(42, proc=self.proc), "1700000123.450000")


if __name__ == "__main__":
    unittest.main()
