import os
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import egress  # noqa: E402
from egress_fixture import (  # noqa: E402
    WITHHELD, BROWSER, SAME_PORT_PL, STAND_IN, EgressRun,
)
from run_fixture import (  # noqa: E402
    MEASURED, SERVE,
)

tearDownModule = children.end_of_suite


class DriveTests(EgressRun):
    @MEASURED
    def test_the_drive_helper_is_measured_too(self):
        rid, sha, rec = self.run_to_receipt("local", drive_connect="192.0.2.2")
        egress = rec["egress"]
        if not egress["unnamed"] and not egress["destinations"]:
            # The drive helper's connection was never reported. Main read this run clean (the
            # failure #3576 was filed for); only a Mac that withheld may do it, and then the run is
            # not clean by the kernel's connection log where that was whole, and unmeasured where not.
            self.assertTrue(self.withheld(egress), egress)
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("Python", 9)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("port 9", egress["why"])
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])

    @MEASURED
    def test_a_drive_helpers_connection_whose_sandbox_report_never_arrived_is_found_in_the_kernels_log(self):
        # The helper's program connects and is gone at once: it is tied to the run by the harness
        # that started it, whose pid the ledger holds. A drive call's reports carry serve's tag.
        self.with_reports_dropped("serve")
        rid, sha, rec = self.run_to_receipt("local", drive_connect="192.0.2.2")
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if egress["kernel"]["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(k["process"], k["port"], k["protocol"]) for k in egress["kernel"]["unreported"]],
                         [("Python", 9, "udp")], egress)

    @STAND_IN
    def test_the_helper_browsers_udp_443_is_refused_and_recorded_and_the_run_is_clean(self):
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": self.udp(BROWSER, "198.51.100.1,443")})
        self.assertEqual(self.said(), ["198.51.100.1,443 failed: Operation not permitted"])
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if self.withheld(egress):
            self.assertIn(self.refused(egress), ([], [(BROWSER, 443, True)]), egress)
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertGreaterEqual(egress["refused"][0]["reports"], 1)
        self.assertIn("refused", egress["why"])
        written = self.events(rid, "refused", "report")
        self.assertEqual([(e["event"], e["process"], e["port"]) for e in written], [("refused", BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @STAND_IN
    def test_the_helper_browser_on_every_other_route_is_still_reported_and_not_clean(self):
        # The control: the same executable, off this machine, on every route but the refused one.
        # UDP one port over, UDP on another port, and TCP to port 443 itself, which is where a page
        # lands when HTTP/3 is refused. Each is let through and reported, the run is not clean, and
        # the refusal beside them is counted apart.
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": self.udp(
            BROWSER, "198.51.100.1,443", "198.51.100.1,9", "198.51.100.1,8443", "192.0.2.1,443,tcp")})
        self.assertEqual(self.said(), ["198.51.100.1,443 failed: Operation not permitted", "198.51.100.1,9 connected",
                                       "198.51.100.1,8443 connected", "192.0.2.1,443,tcp started"])
        egress = rec["egress"]
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(
                rid, sha, egress, [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)], [(BROWSER, 443, True)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)])
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertEqual(self.reported(rid), [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)])
        self.assertEqual([(e["process"], e["port"]) for e in self.events(rid, "refused")], [(BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @STAND_IN
    def test_another_program_in_a_drive_call_is_not_refused_and_is_reported_as_before(self):
        # Every route, the refused one included: under the profile of drive calls a program that is
        # not the helper browser is refused nothing, and nothing it does goes unreported. With one
        # line fewer in that profile its UDP connect to port 443 passed in silence (macOS 26.6.2).
        # Two programs, so the two connections to port 443 are two lines no count could merge.
        self.named_program("other-program")
        self.named_program("other-by-tcp")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp("other-program", "198.51.100.1,443", "198.51.100.1,9"),
            self.udp("other-by-tcp", "192.0.2.1,443,tcp", out="drive-out-tcp"))})
        self.assertEqual(self.said(), ["198.51.100.1,443 connected", "198.51.100.1,9 connected"])
        self.assertEqual(self.said("drive-out-tcp"), ["192.0.2.1,443,tcp started"])
        egress = rec["egress"]
        everything = [("other-by-tcp", 443), ("other-program", 9), ("other-program", 443)]
        self.assertEqual(self.events(rid, "refused"), [])
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, everything)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), everything)
        self.assertEqual(self.reported(rid), everything)
        self.assertEqual(egress["refused"], [])
        self.assertEqual(self.events(rid, "refused"), [])

    @STAND_IN
    def test_the_served_app_running_the_same_executable_is_not_refused(self):
        # The rule is in the drive profile only. Serve's tree runs an executable with the browser's
        # name, makes the same connection, and it is allowed and reported as it always was.
        self.named_program(BROWSER)
        serve = self.udp(BROWSER, "198.51.100.1,443", out="serve-out") + "; " + SERVE
        rid, sha, rec = self.run_to_receipt("local", commands={"serve": serve})
        self.assertEqual(self.said("serve-out"), ["198.51.100.1,443 connected"])
        egress = rec["egress"]
        self.assertEqual(egress["refused"], [])
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [(BROWSER, 443)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(self.left(egress), [(BROWSER, 443)])

    @STAND_IN
    def test_udp_to_port_443_on_this_machine_is_not_refused(self):
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt(
            "local", commands={"drive": self.udp(BROWSER, "127.0.0.1,443", "::1,443")})
        self.assertEqual(self.said(), ["127.0.0.1,443 connected", "::1,443 connected"])
        egress = rec["egress"]
        self.assertEqual((egress["refused"], egress["destinations"], egress["unnamed"]), ([], [], []))
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)

    @STAND_IN
    def test_a_drive_call_that_reaches_only_this_machine_by_tcp_and_udp_is_clean(self):
        # A drive helper that opens a page served on this machine connects to it by TCP. A profile
        # whose last rules are the refusal's two lines makes macOS 27.2 report every such
        # connection, by the helper browser's name and by any other, so the run is never clean
        # (claude-config#3700). The last line of the profile of drive calls is what this holds.
        self.named_program(BROWSER)
        self.named_program("other-program")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp(BROWSER, *self.TO_THIS_MACHINE),
            self.udp("other-program", *self.TO_THIS_MACHINE, out="drive-out-other"))})
        self.assert_let_through_to_this_machine(self.said())
        self.assert_let_through_to_this_machine(self.said("drive-out-other"))
        egress = rec["egress"]
        self.assertEqual(self.events(rid, "report", "refused"), [], egress)
        self.assertEqual((egress["refused"], egress["destinations"], egress["unnamed"]), ([], [], []), egress)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @STAND_IN
    def test_a_drive_call_is_left_alone_on_this_machine_and_still_reported_and_refused_off_it(self):
        # Both halves of the last line of the profile of drive calls, in one drive call, by the
        # helper browser's name and by another program. To this machine: let through, with no
        # report and no refusal written. Off this machine, on ports of their own: each still
        # reported, the helper browser's UDP connect to port 443 still refused and recorded, and
        # the run not clean. So the line that leaves this machine alone hides nothing that leaves.
        self.named_program(BROWSER)
        self.named_program("other-program")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp(BROWSER, *(self.TO_THIS_MACHINE + ("198.51.100.1,443", "198.51.100.1,9", "192.0.2.1,8443,tcp"))),
            self.udp("other-program", *(self.TO_THIS_MACHINE + ("198.51.100.1,443", "198.51.100.1,8443")),
                     out="drive-out-other"))})
        said, other = self.said(), self.said("drive-out-other")
        self.assert_let_through_to_this_machine(said)
        self.assert_let_through_to_this_machine(other)
        self.assertEqual(said[len(self.TO_THIS_MACHINE):], ["198.51.100.1,443 failed: Operation not permitted",
                                                           "198.51.100.1,9 connected", "192.0.2.1,8443,tcp started"])
        self.assertEqual(other[len(self.TO_THIS_MACHINE):], ["198.51.100.1,443 connected", "198.51.100.1,8443 connected"])
        egress = rec["egress"]
        # Nothing was written for a connection to this machine, as a report or as a refusal.
        written = self.events(rid, "report", "refused")
        self.assertEqual([e for e in written if e["port"] in self.THIS_MACHINE_PORTS], [], written)
        self.assertEqual([u for u in egress["unnamed"] if u["port"] in self.THIS_MACHINE_PORTS], [], egress)
        self.assertNotEqual(egress["verdict"], "clean", egress)
        everything = [(BROWSER, 9), (BROWSER, 8443), ("other-program", 443), ("other-program", 8443)]
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, everything,
                                                                         [(BROWSER, 443, True)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), everything)
        self.assertEqual(self.reported(rid), everything)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertEqual([(e["process"], e["port"]) for e in self.events(rid, "refused")], [(BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @STAND_IN
    def test_a_connection_that_closed_is_not_excused_by_one_to_this_machine_on_the_same_port(self):
        # Why a report is never read as local from what lsof shows (pull request 3570). One program
        # holds a TCP connection to this machine on a port and, on the same port, makes a UDP connect
        # off this machine that has closed before lsof runs. The report names the process and the
        # port, and all lsof can show for them is the connection to this machine. No connection to
        # this machine is reported (the last line of the profile of drive calls sees to that where
        # macOS 27.2 would report one), so the report is the one that left. The run is not clean,
        # and the record says what was seen.
        self.named_program("other-program")
        with open(os.path.join(self.fake, "same-port.pl"), "w") as f:
            f.write(SAME_PORT_PL)
        rid, sha, rec = self.run_to_receipt("local", commands={
            "drive": '"$FAKE_DIR/bin/other-program" "$FAKE_DIR/same-port.pl" > "$FAKE_DIR/drive-out"'})
        said = self.said()
        self.assertEqual(len(said), 2, said)
        port, left = said[0].split(" ", 1)
        port = int(port)
        self.assertEqual(left, "connected")
        egress = rec["egress"]
        self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual((egress["destinations"], egress["refused"]), ([], []), egress)
        if said[1] != "read":
            # The report never reached the record, which only a Mac that withheld it may do.
            self.assertTrue(self.withheld(egress), egress)
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("other-program", port)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(u["process"], u["port"], u["name_error"], u["this_machine"]) for u in egress["unnamed"]],
                         [("other-program", port, None, ["127.0.0.1"])], egress)
        self.assertIn("other-program port %d" % port, egress["why"])
        self.assertIn("was to this machine (127.0.0.1)", egress["why"])
        # The REPORT is never said to be for a connection that closed. The kernel's own line for
        # the UDP connect may be there too, and that one did close before it could be read.
        self.assertNotRegex(egress["why"], r"\(\d+ reports?\): closed before it could be read")
        seen = self.events(rid, "report")
        self.assertEqual({(e["process"], e["port"], tuple(e["addresses"]), tuple(e["this_machine"])) for e in seen},
                         {("other-program", port, (), ("127.0.0.1",))}, seen)
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    def test_a_real_helper_browser_launch_ends_clean_with_its_probe_refused_and_recorded(self):
        self.with_a_real_browser()
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "python3 scripts/drive_browser.py"})
        self.assertEqual(self.said(), ["page loaded"])
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        self.assertEqual(self.events(rid, "report"), [])
        if self.withheld(egress):
            # The record of the refusal is a line this Mac may not have written either.
            self.assertIn(self.refused(egress), ([], [(BROWSER, 443, True)]), egress)
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertGreaterEqual(len(self.events(rid, "refused")), 1)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def test_a_real_helper_browser_reaching_outside_by_tcp_is_still_not_clean(self):
        # The control with the real browser: a TCP connection to an address off this machine is
        # reported, named and not clean, whatever the refusal rule did to its probe.
        self.with_a_real_browser(goes="outside")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "python3 scripts/drive_browser.py"})
        egress = rec["egress"]
        named = [d for d in egress["destinations"] if d["address"] == "192.0.2.1"]
        if not named:
            # Only a Mac that withheld reports may fail to name it, and then the run is never clean.
            self.assertTrue(self.withheld(egress), (self.said(), egress))
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(
                rid, sha, egress, [(BROWSER, 8080)], [(BROWSER, 443, True)])
        self.assertEqual(self.said(), ["192.0.2.1 named"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(d["port"], d["processes"], d["allowed"]) for d in named], [(8080, [BROWSER], False)])
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("192.0.2.1", out["text"])


if __name__ == "__main__":
    unittest.main()
