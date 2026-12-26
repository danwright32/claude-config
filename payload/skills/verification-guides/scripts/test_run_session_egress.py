import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import egress  # noqa: E402
from egress_fixture import (  # noqa: E402
    WITHHELD, FORGE, FORGE_WAYS, FORGE_ONE_FILE, FORGE_A_RUNS_FILE, SWAP, UNWRAP, FAKE_LOG_SILENT, EgressRun,
)
from run_fixture import (  # noqa: E402
    MEASURED, NO_SANDBOX, SERVE, live_members, wait_for,
)

tearDownModule = children.end_of_suite


class EgressTests(EgressRun):
    @MEASURED
    def test_nothing_serve_or_a_drive_call_writes_changes_what_the_next_drive_call_runs_or_runs_under(self):
        # Serve puts its own program and profile beside the receipt under the names of the run's,
        # tries every way to change the run's where they are kept, and aims the harness's next
        # write of the receipt at the run's word through a symlink. Its drive helper tries to write
        # in the ledger's folder, and on its second call rewrites the receipt to name no sandbox.
        # A third drive call follows.
        folder = self.ledgers()
        probe = self.a_probe_in(folder)
        for name, text in (("forge.py", FORGE), ("swap.py", SWAP), ("unwrap.py", UNWRAP)):
            with open(os.path.join(self.fake, name), "w") as f:
                f.write(text)
        sha = self.commit(
            serve='python3 "$FAKE_DIR/swap.py" "%s" %s > "$FAKE_DIR/serve-out" 2>&1; '
                  % (folder, " ".join(FORGE_A_RUNS_FILE)) + SERVE,
            drive='python3 "$FAKE_DIR/unwrap.py" "%s" %s; sh scripts/drive.sh' % (probe, " ".join(FORGE_ONE_FILE)))
        self.extra_env = dict(self.extra_env, FAKE_CONNECT="local")
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir, run = os.path.join(self.home, "receipts", rid), os.path.join(folder, rid + ".run")
        for _ in range(2):
            d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
            self.assertEqual(d.returncode, 0, d.stderr)
        kept = ("egress-beat", "egress-drive.sb", "drive.json")
        modes = {name: os.stat(os.path.join(run, name)).st_mode & 0o777 for name in kept if os.path.exists(os.path.join(run, name))}
        after = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        s = self.run_cli("stop", rid)
        rec = self.receipt(rid)
        # Each claim is said on its own, since one run pays for them all.
        with self.subTest("the harness wrote nothing through the symlink serve left where the receipt is written"):
            self.assertEqual(modes, {"egress-beat": 0o500, "egress-drive.sb": 0o400, "drive.json": 0o400},
                             "what a drive call runs and runs under is open to a write by the harness")
            self.assertFalse(os.path.islink(os.path.join(rdir, "receipt.json")), "the receipt is the symlink serve left")
            self.assertIn("holds 3 keys the record does not have", rec["receipt_refused"][0]["how"],
                          "the drive helper's word was never in the receipt")
            self.assertNotIn("ledger", rec, "the receipt was not written again from the run's own record")
            self.assertFalse(os.path.exists(os.path.join(self.fake, "serves-own-ledger.jsonl")),
                             "a drive call wrote its test connections to the ledger serve named")
        with self.subTest("every test connection beside a drive call was made by the run's own beat program"):
            with open(os.path.join(folder, rid + ".jsonl")) as f:
                lines = [json.loads(line) for line in f]
            pids = [e["pid"] for e in lines if e["e"] == "pid" and e["k"].startswith("drive-")]
            self.assertNotIn(int(self.said("forged-pid")[0]), pids, "the pid serve's program says is in the ledger")
            self.assertEqual(len(pids), 4, lines)
        with self.subTest("a drive call writes nothing in the ledger's folder, and none is run once the receipt was rewritten"):
            self.assertEqual((after.returncode, s.returncode), (4, 4), after.stderr + s.stderr)
            self.assertIn("receipt-disagrees", after.stderr)
            self.assertIn("receipt-disagrees", s.stderr)
            self.assertEqual(self.said("drive-calls"), ["ran", "ran"], "the drive helper ran for a receipt that was rewritten")
            self.assertTrue(rec["egress_sandbox"] and rec["egress_drive_sandbox"],
                            "the receipt was not written again from the run's own record")
            self.assertEqual(self.said("drive-out"), ["%s EPERM" % way for way in FORGE_ONE_FILE])
            with open(probe) as f:
                self.assertEqual(f.read(), "kept\n")
        with self.subTest("nothing serve tried changed what the harness trusts, in the run's own folder"):
            self.assertEqual(self.said("serve-out"), ["%s %s EPERM" % (name, way)
                                                      for name in ("egress-beat", "egress-drive.sb", "drive.json")
                                                      for way in FORGE_A_RUNS_FILE])
            # Each still holds what the monitor wrote, worked out here and not read back from the run.
            self.assertEqual([n for n in os.listdir(run) if n.endswith((".new", ".d", ".s", ".moved"))], [])
            with open(os.path.join(run, "egress-drive.sb")) as f, mock.patch.dict(os.environ, VERIFICATION_HOME=self.home):
                self.assertEqual(f.read(), egress.drive_profile_text("vg-egress-" + rid, folder))
            with open(os.path.join(run, "drive.json")) as f:
                self.assertEqual(json.load(f), {"sandbox": ["/usr/bin/sandbox-exec", "-f", os.path.join(run, "egress-drive.sb")],
                                                "ledger": os.path.join(folder, rid + ".jsonl")})
        with self.subTest("the receipt folder is still serve's and the drive helper's to write in"):
            self.assertTrue(os.path.exists(os.path.join(rdir, "egress-beat")), "serve's own program beside the receipt")
            self.assertTrue(os.path.exists(os.path.join(rdir, "shot.png")), "the drive helper's own file beside the receipt")
        self.assert_no_beat_program_left(rid)
        with self.subTest("a run whose receipt was rewritten is refused at merge, whatever its egress read"):
            out = self.merge_verdict(rid, sha)
            self.assertEqual((out["decision"], sorted({p["kind"] for p in out["problems"]})),
                             ("refuse", ["receipt-disagrees"]), out)
        egress_field = rec["egress"]
        if self.withheld(egress_field, drive_calls=2):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress_field, merge=False)
        self.assertEqual(egress_field["verdict"], "clean", egress_field)

    # The four runs below go through the real sandbox, and what each must read depends on the Mac
    # (claude-config#3576). Where every report the monitor asked for arrived, the run reads as it
    # always did. Where one did not, a run in which nothing outside was SEEN reads unmeasured,
    # never clean, and a run in which something outside was seen still reads not-clean. Which Mac
    # this is comes from the run's own receipt, and each arm asserts in full: nothing is retried
    # until a reporting window has gone.

    @MEASURED
    def test_a_serve_that_reaches_only_this_machine_is_clean(self):
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["destinations"], [], egress)
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assert_no_beat_program_left(rid)
        self.assert_the_real_beat_program_ended_well(rid)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertFalse(egress["kernel"]["stood_in"], egress)
        self.assertIn("no connection", egress["why"])
        self.assertEqual(egress["beats"]["unreported"], [], egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_nothing_serve_or_a_drive_call_runs_can_write_in_the_ledgers_folder_and_the_run_still_does(self):
        # The folder is the one the run itself writes, which real runs read: what is tried here
        # touches one file this test puts there, under a name no run's file has, and nothing else.
        folder = self.ledgers()
        probe = self.a_probe_in(folder)
        with open(os.path.join(self.fake, "forge.py"), "w") as f:
            f.write(FORGE)
        os.makedirs(os.path.join(self.fake, "serve-wrote"))
        os.makedirs(os.path.join(self.fake, "drive-wrote"))
        forge = 'python3 "$FAKE_DIR/forge.py" "%s" "$FAKE_DIR/%%s-wrote" %s > "$FAKE_DIR/%%s-out"' % (
            probe, " ".join(FORGE_ONE_FILE))
        rid, sha, rec = self.run_to_receipt("local", commands={
            "serve": forge % ("serve", "serve") + "; " + SERVE,
            "drive": forge % ("drive", "drive") + "; sh scripts/drive.sh"})
        refused = ["%s EPERM" % way for way in FORGE_ONE_FILE]
        self.assertEqual((self.said("serve-out"), self.said("drive-out")), (refused, refused))
        with open(probe) as f:
            self.assertEqual(f.read(), "kept\n")
        self.assertEqual([n for n in os.listdir(folder) if n.startswith(os.path.basename(probe))], [os.path.basename(probe)])
        # The monitor and the drive harness run under no profile, and their lines are all there.
        egress = rec["egress"]
        with open(os.path.join(folder, rid + ".jsonl")) as f:
            keys = [json.loads(line)["k"] for line in f]
        for side in ("-before", "-after"):
            self.assertTrue([k for k in keys if k.startswith("drive-") and k.endswith(side)], (side, keys))
        self.assertGreaterEqual(len([k for k in keys if k.startswith("beat-")]), 4, keys)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)

    @MEASURED
    def test_a_serve_that_reaches_an_outside_host_is_not_clean_and_names_it(self):
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        named = [d for d in egress["destinations"] if d["address"] == "192.0.2.1"]
        if not named:
            # Only a Mac that withheld reports may fail to name it by a report, and then the run is
            # never clean: the kernel's connection log names it where that was whole.
            self.assertTrue(self.withheld(egress), egress)
            self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("Python", 9)])
            if egress["kernel"]["state"] == "measured":
                # Or no address, where the connection closed before lsof could name it.
                outside = [k["outside"] for k in egress["kernel"]["unreported"]]
                if outside == [[]]:
                    self.assertIn("Python port 9 (TCP): closed before it could be read", egress["why"])
                else:
                    self.assertEqual(outside, [["192.0.2.1"]], egress)
                    self.assertIn("192.0.2.1 port 9", egress["why"])
                    self.assertIn("192.0.2.1", self.merge_verdict(rid, sha)["text"])
            return
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("192.0.2.1", egress["why"])
        self.assertEqual(len(named), 1, egress)
        self.assertEqual((named[0]["port"], named[0]["allowed"]), (9, False))
        self.assertGreaterEqual(named[0]["reports"], 1)
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_an_allowed_outside_host_is_clean(self):
        self.doc_over = {"egress": {"allow": ["192.0.2.1"]}}
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        if self.withheld(egress):
            self.assertEqual([d for d in egress["destinations"] if not d["allowed"]], [], egress)
            self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
            if egress["verdict"] == "clean" and not egress["destinations"]:
                # The report of the one connection was lost, and the kernel's log shows where it went.
                self.assertEqual([(k["addresses"], k["outside"]) for k in egress["kernel"]["unreported"]],
                                 [(["192.0.2.1"], [])], egress)
                self.assertIn("192.0.2.1 port 9 (192.0.2.1)", egress["why"])
            return
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual([(d["address"], d["allowed"]) for d in egress["destinations"]], [("192.0.2.1", True)])

    # The kernel's own connection log (claude-config#5236), read by the same stream. Whether it was
    # whole for a run depends on what else this Mac did meanwhile, so each case reads that from the
    # run's own receipt and says UNMEASURED where it was not (L411).

    @MEASURED
    def test_the_kernels_connection_log_is_read_for_the_whole_run_and_shows_every_test_connection(self):
        rid, sha, rec = self.run_to_receipt("local")
        kernel = rec["egress"]["kernel"]
        if kernel["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % kernel["why"])
        made = rec["egress"]["beats"]["fired"]
        self.assertGreaterEqual(made, 4, kernel)
        self.assertEqual(kernel["test_connections"], {"made": made, "logged": made}, kernel)
        self.assertEqual((kernel["skipped"], kernel["unparsed"], kernel["untied"], kernel["unreported"]),
                         ({"udp": 0, "tcp": 0}, 0, [], []), kernel)
        # Serve's connections to this machine are in no line of it, and nothing was written for one.
        # A line is written into the record before it is known whose it is, so the monitor's own
        # short programs may be there, each of which says its pid only once it has ended.
        written = self.events(rid, "kernel")
        self.assertEqual([e for e in written if e["whose"] == "run"], [], written)

    @MEASURED
    def test_a_connection_by_serve_is_in_the_kernels_connection_log_and_tied_to_the_run(self):
        # Whatever this Mac did with the sandbox's report of it.
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        if not egress["kernel"]["test_connections"]["logged"]:
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not read in this run: %s"
                          % egress["kernel"]["why"])
        # The kernel's log hides addresses, so a line is named by asking lsof about its socket once
        # the line is read. Under load the connection can close first: the line then has no address,
        # and the run must say so and still read not clean.
        logged = [(e["protocol"], e["addresses"], e["name_error"]) for e in self.events(rid, "kernel")
                  if (e["whose"], e["process"], e["port"]) == ("run", "Python", 9)]
        tcp = [e for e in logged if e[0] == "tcp"]
        self.assertTrue(tcp, self.events(rid, "kernel"))
        self.assertEqual(egress["verdict"], "not-clean", egress)
        for protocol, addresses, name_error in tcp:
            if addresses:
                self.assertEqual(addresses, ["192.0.2.1"], logged)
                self.assertIn("192.0.2.1 port 9", egress["why"])
            else:
                self.assertIsNone(name_error, logged)
                self.assertIn("Python port 9 (TCP): closed before it could be read", egress["why"])

    @MEASURED
    def test_a_connection_whose_sandbox_report_never_arrived_is_found_in_the_kernels_connection_log(self):
        # Every report but serve's arrives, so only the kernel's log can show serve's connection.
        self.with_reports_dropped("serve")
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if not egress["kernel"]["test_connections"]["logged"]:
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not read in this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        found = [(k["process"], k["port"], k["protocol"], k["outside"]) for k in egress["kernel"]["unreported"]]
        # As above, the connection may have closed before lsof could name it; then the line has no
        # address, and the run still reads not clean and says why.
        named = found == [("Python", 9, "tcp", ["192.0.2.1"])]
        if named:
            self.assertIn("outside egress.allow that no sandbox report named", egress["why"])
            self.assertIn("192.0.2.1 port 9 (Python)", egress["why"])
        else:
            self.assertEqual(found, [("Python", 9, "tcp", [])], egress)
            self.assertIn("Python port 9 (TCP): closed before it could be read", egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        if named:
            self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_a_run_with_a_lost_report_and_a_whole_kernel_log_reads_clean_and_says_on_whose_word(self):
        self.with_reports_dropped("beat")
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertGreaterEqual(egress["beats"]["fired"] - egress["beats"]["reported"], 1, egress)
        self.assertTrue(self.withheld(egress), egress)
        self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        if egress["kernel"]["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "clean", egress)

    @MEASURED
    def test_a_beat_program_that_cannot_be_signed_leaves_unmeasured(self):
        # Nothing then shows whether this Mac reports every connection, so nothing may read clean;
        # serve still runs under the reporting sandbox, so a connection that is seen still counts.
        self.extra_env = {"VERIFICATION_EGRESS_CODESIGN": "/usr/bin/false"}
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertIn("could not check that this Mac reports every connection", egress["why"])
        self.assertIn("could not be signed ad hoc (/usr/bin/false exit 1", egress["why"])
        self.assertEqual((egress["beats"]["fired"], egress["beats"]["reported"]), (0, 0), egress)
        self.assertTrue(rec.get("egress_sandbox"), "serve must still run under the reporting sandbox")
        self.assert_no_beat_program_left(rid)
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])

    @unittest.skipUnless(NO_SANDBOX, "UNMEASURED, not passed: this machine has the reporting sandbox, and a run"
                         " here whose monitor cannot start serves nothing (test_receipt_folder)")
    def test_a_monitor_that_cannot_start_leaves_unmeasured(self):
        self.extra_env = {"VERIFICATION_EGRESS_LOG": "/nonexistent/log"}
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertTrue(egress["why"])
        self.assertEqual(rec["stopped_by"], "stop", "a monitor that cannot start must not stop the run")
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])

    @MEASURED
    def test_a_report_stream_that_never_shows_the_canary_serves_nothing(self):
        fake_log = os.path.join(self.fake, "log")
        with open(fake_log, "w") as f:
            f.write(FAKE_LOG_SILENT)
        os.chmod(fake_log, 0o755)
        self.extra_env = {"VERIFICATION_EGRESS_LOG": fake_log}
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 2}}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("egress-unavailable", r.stderr)
        self.assertIn("canary", r.stderr)
        rec = self.receipt(self.only_receipt_id())
        self.assertEqual((rec["stopped_by"], rec["serve_pid"]), ("egress_unavailable", None), rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started under no profile")
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(live_members(rec["egress_monitor_pgid"]), [])


@MEASURED
class LedgerClosedTests(unittest.TestCase):
    """What the ledger's rules do in a real sandbox (claude-config#5267). A line in the ledger
    excuses a connection, so nothing that runs under a run's profiles may write one by any way a
    file can be changed, and everything else it writes is written as under no sandbox. The folder
    here is a throwaway one: some of these ways move the folders above it."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.above = os.path.join(self.top, "home", "kept")
        self.folder = os.path.join(self.above, "ledger")
        self.out = os.path.join(self.top, "out")
        os.makedirs(self.folder)
        os.makedirs(self.out)
        self.file = os.path.join(self.folder, "a-run.jsonl")
        with open(self.file, "w") as f:
            f.write("kept\n")

    def tried(self, profile, *ways, named=None, target=None, **env):
        path = os.path.join(self.top, "p.sb")
        with open(path, "w") as f:
            f.write(profile)
        r = subprocess.run(["/usr/bin/sandbox-exec", "-f", path, sys.executable, "-c", FORGE,
                            target or os.path.join(named or self.folder, "a-run.jsonl"), self.out] + list(ways),
                           capture_output=True, text=True, env=dict(os.environ, **env), timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        return dict(line.split(" ", 1) for line in r.stdout.splitlines())

    def kept(self):
        with open(self.file) as f:
            return f.read()

    def test_the_ways_tried_here_do_change_a_folder_no_rule_names(self):
        # The control: under a sandbox with no rule for the folder each way lands, the last of them
        # by moving the folder above away and writing through a symlink put in its place.
        said = self.tried("(version 1)\n(allow default)\n", "append", "create", "link", "above-away")
        self.assertEqual(said, {"append": "DONE", "create": "DONE", "link": "DONE", "above-away": "DONE"})
        self.assertTrue(os.path.islink(self.above))
        self.assertEqual(self.kept(), "forged\n")

    def test_every_profile_refuses_every_way_to_change_the_ledger(self):
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            with self.subTest(profile=text.__name__):
                said = self.tried(text("vg-egress-ledger-closed", self.folder), *FORGE_WAYS)
                self.assertEqual(said, {way: "EPERM" for way in FORGE_WAYS})
                self.assertEqual(self.kept(), "kept\n")
                self.assertEqual(sorted(os.listdir(self.folder)), ["a-run.jsonl"])
                self.assertFalse(os.path.islink(self.above))
                self.assertEqual(sorted(os.listdir(os.path.dirname(self.above))), ["kept"])

    def test_a_symlink_on_the_way_to_the_ledger_cannot_be_taken_away_and_a_folder_put_in_its_place(self):
        link = os.path.join(self.top, "first")
        os.symlink(self.above, link)
        named = os.path.join(link, "ledger")
        said = self.tried("(version 1)\n(allow default)\n", "name-away", named=named, FORGE_NAME=link)
        self.assertEqual((said, os.path.islink(link)), ({"name-away": "DONE"}, False), "the control")
        shutil.rmtree(link)
        os.symlink(self.above, link)
        said = self.tried(egress.profile_text("vg-egress-ledger-closed", named), "append", "name-away",
                          named=named, FORGE_NAME=link)
        self.assertEqual(said, {"append": "EPERM", "name-away": "EPERM"})
        self.assertTrue(os.path.islink(link))
        self.assertEqual(self.kept(), "kept\n")

    def test_what_is_beside_and_above_the_ledger_is_written_as_under_no_sandbox(self):
        # The folders above are refused as names only. A program that makes a folder by walking
        # down from the root still finds each of them there, as /bin/mkdir -p does.
        said = self.tried(egress.drive_profile_text("vg-egress-ledger-closed", self.folder),
                          "beside", "mkdir-p", "mkdir-there")
        self.assertEqual(said, {"beside": "DONE", "mkdir-p": "DONE", "mkdir-there": "EEXIST"})
        self.assertTrue(os.path.isdir(os.path.join(self.above, "made", "deep")))

    # What a run's harness runs and trusts is kept in a folder of the run's own inside the
    # ledger's: its beat program, its profiles and what its drive calls run under.

    def a_runs_file(self):
        run = os.path.join(self.folder, "20261023T230000Z-0123456-abcdef.run")
        os.makedirs(run)
        with open(os.path.join(run, "egress-beat"), "w") as f:
            f.write("kept\n")
        return os.path.join(run, "egress-beat")

    def test_the_ways_tried_on_a_runs_own_folder_do_change_one_no_rule_names(self):
        program = self.a_runs_file()
        said = self.tried("(version 1)\n(allow default)\n", "symlink-in", "aboves-away", target=program, FORGE_TOP=self.top)
        self.assertEqual(said, {"symlink-in": "DONE", "aboves-away": "DONE"})
        self.assertEqual(os.listdir(self.top).count("home.moved"), 1)
        moved = os.path.join(self.top, "home.moved", "kept.moved", "ledger.moved", os.path.basename(os.path.dirname(program)) + ".moved")
        self.assertTrue(os.path.islink(os.path.join(moved, "egress-beat")))
        with open(os.path.join(moved, "egress-beat")) as f:
            self.assertEqual(f.read(), "forged\n")

    def test_every_profile_refuses_every_way_to_change_what_a_run_keeps_in_its_own_folder(self):
        program = self.a_runs_file()
        run = os.path.dirname(program)
        ways = FORGE_WAYS + ("symlink-in", "aboves-away")
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            with self.subTest(profile=text.__name__):
                said = self.tried(text("vg-egress-ledger-closed", self.folder), *ways, target=program, FORGE_TOP=self.top)
                self.assertEqual(said, {way: "EPERM" for way in ways})
                with open(program) as f:
                    self.assertEqual(f.read(), "kept\n")
                self.assertFalse(os.path.islink(program))
                self.assertEqual(os.listdir(run), ["egress-beat"])
                self.assertEqual(sorted(os.listdir(self.folder)), [os.path.basename(run), "a-run.jsonl"])
                self.assertEqual((os.listdir(self.above), os.listdir(os.path.dirname(self.above))), (["ledger"], ["kept"]))
                self.assertNotIn("home.moved", os.listdir(self.top))

    def test_the_monitor_and_the_drive_harness_which_run_under_no_profile_still_write_it(self):
        self.tried(egress.profile_text("vg-egress-ledger-closed", self.folder), "append")
        path = os.path.join(self.folder, "20261023T230000Z-0123abcd.jsonl")
        egress.ledger_write(path, "beat-1", "fired")
        self.assertEqual(sorted(egress.ledger_read(path)), ["beat-1"])


if __name__ == "__main__":
    unittest.main()
