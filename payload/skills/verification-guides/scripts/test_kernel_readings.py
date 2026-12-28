"""Unit tests for kernel_readings.py and for what the egress monitor does with a reading
(claude-config#5274), on any platform.

The readings are files written here. The monitor's cases run on test_egress.py's fixture, a monitor
whose kernel log reader reads a stream and a process table written by hand.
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
import kernel_readings as kr  # noqa: E402
import test_egress as te  # noqa: E402  (by its name, so its cases are not collected here a second time)


def record(label="a-mac", macos="27.2", drop=kr.DROP_NONE, off_machine=kr.NS_LINE, date="2026-12-16", fired=250,
           missing=0):
    """One record of the readings file, as kernel_log_measure.py writes it."""
    return {"label": label, "macos": macos, "build": "26B8125", "date": date, "cores": 18,
            "load": {"workers": 18, "spawners": 9, "running": {"workers": [18, 18], "spawners": [9, 9]},
                     "average_1m": [21.5, 30.25]},
            "bursts": {"bursts": 10, "per_burst": 25, "fired": fired, "logged": fired - missing, "late": 0,
                       "missing": missing, "slowest_s": 0.4},
            "skipped": {"udp": 0, "tcp": 0}, "stream_losses": 0, "drop": drop, "drop_why": "said",
            "nsurlsession": {"off_machine": off_machine, "this_mac": kr.NS_LINE, "why": "said"}}


def changed(base, **parts):
    """`base` with one part of it changed: changed(r, bursts={"late": 1}) changes only that count."""
    out = json.loads(json.dumps(base))
    for key, value in parts.items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key].update(value)
        else:
            out[key] = value
    return out


class Readings(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = os.path.join(self.tmp.name, "kernel-log-readings.json")

    def got(self, *records, macos="27.2"):
        with open(self.path, "w", errors="replace") as f:
            json.dump({"what": "said", "readings": list(records)}, f)
        return kr.kernel_reading(self.path, macos)

    def test_a_reading_of_this_macos_version_that_found_no_drop_lets_the_log_stand_in(self):
        self.assertEqual(self.got(record()), {"macos": "27.2", "gap": None, "nsurlsession": kr.NS_LINE,
                                              "readings": ["a-mac 2026-12-16"]})

    def test_no_readings_file_stands_in_for_nothing_and_names_the_command(self):
        got = kr.kernel_reading(self.path, "27.2")
        self.assertIn("could not be read", got["gap"])
        self.assertIn("kernel_log_measure.py", got["gap"])
        self.assertEqual(got["nsurlsession"], kr.UNMEASURED)

    def test_a_readings_file_that_is_not_what_the_command_writes_stands_in_for_nothing(self):
        for text in ("{not json", "[]", json.dumps({"readings": "none"}), json.dumps({"readings": [{"label": "a-mac"}]}),
                     json.dumps({"readings": [dict(record(), drop="fine")]}),
                     json.dumps({"readings": [dict(record(), nsurlsession="line")]}),
                     json.dumps({"readings": [dict(record(), bursts={"fired": "many"})]})):
            with open(self.path, "w", errors="replace") as f:
                f.write(text)
            self.assertIn("could not be read", kr.kernel_reading(self.path, "27.2")["gap"], text)

    def test_a_record_that_says_none_is_believed_only_when_its_own_counts_say_so_too(self):
        none = record()
        contradicted = {
            "nothing fired": changed(none, bursts={"fired": 0, "logged": 0}),
            "one fired of the 250 planned": changed(none, bursts={"fired": 1, "logged": 1}),
            "fewer logged than fired": changed(none, bursts={"logged": 249}),
            "one missing": changed(none, bursts={"missing": 1}),
            "one late": changed(none, bursts={"late": 1}),
            "no count of late lines": changed(none, bursts={"late": None}),
            "another plan of bursts": changed(none, bursts={"bursts": 1, "per_burst": 250}),
            "udp lines skipped": changed(none, skipped={"udp": 2}),
            "tcp lines skipped": changed(none, skipped={"tcp": 2}),
            "skipped lines never read": changed(none, skipped=None),
            "the stream lost messages": changed(none, stream_losses=1),
            "no count of stream losses": changed(none, stream_losses=None),
            "fewer busy loops than asked for": changed(none, load={"running": {"workers": [18, 6], "spawners": [9, 9]}}),
            "no load at all": changed(none, load={"running": {"workers": [0, 0], "spawners": [0, 0]}}),
            "no loops asked for": changed(none, load={"workers": 0, "spawners": 0,
                                                      "running": {"workers": [0, 0], "spawners": [0, 0]}}),
            "the load not said": changed(none, load=None),
        }
        for what, r in contradicted.items():
            got = self.got(r)
            self.assertIsNotNone(got["gap"], what)
            self.assertIn("could not be read", got["gap"], what)
        self.assertIsNone(self.got(none)["gap"])

    def light(self, workers, spawners, cores=18):
        """A record that says none, with every count clean, taken under `workers` busy loops and
        `spawners` launching loops, all of them running before the bursts and after."""
        return changed(record(), cores=cores, load={"workers": workers, "spawners": spawners,
                                                    "running": {"workers": [workers, workers],
                                                                "spawners": [spawners, spawners]}})

    def test_a_none_taken_under_less_load_than_the_command_asks_for_is_not_under_load(self):
        asked = kr.load_asked(18)
        self.assertEqual(asked, (18, 9))
        for workers, spawners in ((1, 0), (1, 1), (17, 9), (18, 8), (18, 0)):
            got = self.got(self.light(workers, spawners))
            self.assertIsNotNone(got["gap"], (workers, spawners))
            self.assertIn("lighter than the 18 busy loops and 9 launching loops", got["gap"], (workers, spawners))
            self.assertIn("not fired under load", got["gap"])

    def test_a_none_taken_under_the_load_the_command_asks_for_or_more_is_believed(self):
        for workers, spawners, cores in ((18, 9, 18), (24, 12, 18), (1, 1, 1), (8, 4, 8)):
            self.assertEqual((workers >= kr.load_asked(cores)[0], spawners >= kr.load_asked(cores)[1]), (True, True))
            self.assertIsNone(self.got(self.light(workers, spawners, cores))["gap"], (workers, spawners, cores))

    def test_a_none_that_does_not_say_its_cores_has_no_load_to_be_held_to(self):
        for cores in (None, 0, "18", True):
            got = self.got(self.light(18, 9, cores))
            self.assertIn("cores", got["gap"] or "", repr(cores))

    def test_the_reading_the_skill_ships_is_believed(self):
        mine = [r for r in kr.read_readings(kr.READINGS) if r["drop"] == kr.DROP_NONE]
        self.assertTrue(mine, "the skill ships a reading that found no drop")
        for r in mine:
            self.assertIsNone(kr.kernel_reading(kr.READINGS, r["macos"])["gap"], r["label"])
            self.assertGreaterEqual((r["load"]["workers"], r["load"]["spawners"]), kr.load_asked(r["cores"]))

    def test_a_record_of_any_other_verdict_is_read_whatever_its_counts(self):
        for drop in (kr.DROP_PARTIAL, kr.DROP_SKIPPED, kr.DROP_LATE, kr.UNMEASURED):
            got = self.got(changed(record(drop=drop), bursts={"fired": 3, "logged": 3, "late": 2},
                                   skipped={"udp": 4}))
            self.assertIn("measured whether", got["gap"], drop)

    def test_a_reading_that_showed_nothing_either_way_does_not_undo_one_that_found_no_drop(self):
        for drop in (kr.DROP_PARTIAL, kr.DROP_SKIPPED, kr.DROP_LATE, kr.UNMEASURED):
            self.assertIsNone(self.got(record(), record(label="another-mac", drop=drop))["gap"], drop)

    def test_a_reading_where_the_stream_said_it_lost_messages_stands_in_for_nothing(self):
        lost = changed(record(label="another-mac", drop=kr.DROP_STREAM_LOSS), stream_losses=2)
        for records in ((lost,), (record(), lost)):
            got = self.got(*records)
            self.assertIn("lost messages 2 times", got["gap"])
            self.assertIn("another-mac", got["gap"])

    def test_one_reading_covers_every_mac_on_its_macos_version_and_the_file_says_so(self):
        kr.write_reading(self.path, record(label="one-mac"))
        self.assertIsNone(kr.kernel_reading(self.path, "27.2")["gap"])  # asked by whichever Mac runs 27.2
        with open(self.path, errors="replace") as f:
            what = json.load(f)["what"]
        self.assertIn("every Mac on that macOS version", what)
        self.assertIn("new macOS version", what)

    def test_a_macos_version_nobody_measured_stands_in_for_nothing(self):
        got = self.got(record(macos="26.6.2"), macos="27.2")
        self.assertIn("never measured in bursts under load on macOS 27.2", got["gap"])
        self.assertIn("26.6.2", got["gap"])
        self.assertIn("kernel_log_measure.py", got["gap"])
        self.assertEqual(got["readings"], [])

    def test_a_later_patch_of_the_same_macos_is_another_version(self):
        self.assertIsNotNone(self.got(record(macos="27.2"), macos="27.2.1")["gap"])

    def test_an_empty_readings_file_says_there_are_none(self):
        self.assertIn("there are no readings", self.got()["gap"])

    def test_a_reading_that_found_lines_dropped_stands_in_for_nothing(self):
        for drop in (kr.DROP_SILENT, kr.DROP_COUNTED):
            got = self.got(record(drop=drop, missing=3))
            self.assertIn("3 of the 250", got["gap"], drop)
            self.assertIn("a-mac", got["gap"])

    def test_one_reading_with_a_drop_outweighs_another_without(self):
        got = self.got(record(), record(label="another-mac", drop=kr.DROP_SILENT, missing=1))
        self.assertIn("another-mac", got["gap"])
        self.assertEqual(got["readings"], ["a-mac 2026-12-16", "another-mac 2026-12-16"])

    def test_a_reading_that_measured_nothing_stands_in_for_nothing(self):
        got = self.got(record(drop=kr.UNMEASURED))
        self.assertIn("measured whether", got["gap"])
        self.assertIn("kernel_log_measure.py", got["gap"])

    def test_a_reading_that_measured_nothing_does_not_undo_one_that_found_no_drop(self):
        self.assertIsNone(self.got(record(), record(label="another-mac", drop=kr.UNMEASURED))["gap"])

    def test_a_machine_with_no_macos_version_stands_in_for_nothing(self):
        self.assertIn("macOS version", self.got(record(), macos="")["gap"])

    def test_one_reading_where_nsurlsession_left_no_line_decides_for_the_version(self):
        got = self.got(record(), record(label="another-mac", off_machine=kr.NS_NO_LINE))
        self.assertEqual(got["nsurlsession"], kr.NS_NO_LINE)

    def test_nsurlsession_is_unmeasured_until_a_reading_of_this_version_measured_it(self):
        self.assertEqual(self.got(record(off_machine=kr.UNMEASURED))["nsurlsession"], kr.UNMEASURED)
        self.assertEqual(self.got(record(macos="26.6.2"))["nsurlsession"], kr.UNMEASURED)
        self.assertEqual(self.got(record(), record(label="another-mac", off_machine=kr.UNMEASURED))["nsurlsession"],
                         kr.NS_LINE)

    def test_the_readings_the_skill_ships_are_what_the_command_writes(self):
        # Whatever they found: a file edited by hand into another shape would stop every stand in.
        for r in kr.read_readings(kr.READINGS):
            self.assertIn(r["drop"], kr.DROPS, r)
            self.assertNotIn(r["label"], (os.uname().nodename, os.uname().nodename.split(".")[0]))

    def test_the_readings_are_read_from_beside_the_skill(self):
        self.assertEqual(kr.READINGS, os.path.join(os.path.dirname(HERE), "kernel-log-readings.json"))

    def test_asking_never_raises(self):
        os.mkdir(self.path)  # a folder where the file should be
        self.assertIn("could not be read", kr.kernel_reading(self.path, "27.2")["gap"])


class WritingAReading(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = os.path.join(self.tmp.name, "kernel-log-readings.json")

    def test_the_first_reading_makes_the_file_and_says_what_it_is(self):
        kr.write_reading(self.path, record())
        with open(self.path, errors="replace") as f:
            doc = json.load(f)
        self.assertIn("kernel_log_measure.py", doc["what"])
        self.assertEqual(len(doc["readings"]), 1)

    def test_a_second_reading_of_the_same_mac_and_version_takes_the_place_of_the_first(self):
        kr.write_reading(self.path, record(date="2026-12-16"))
        kr.write_reading(self.path, record(label="another-mac"))
        kr.write_reading(self.path, record(date="2026-12-20"))
        kr.write_reading(self.path, record(macos="27.3"))
        self.assertEqual([(r["label"], r["macos"], r["date"]) for r in kr.read_readings(self.path)],
                         [("another-mac", "27.2", "2026-12-16"), ("a-mac", "27.2", "2026-12-20"),
                          ("a-mac", "27.3", "2026-12-16")])

    def test_a_readings_file_that_cannot_be_read_is_never_written_over(self):
        with open(self.path, "w", errors="replace") as f:
            f.write("{not json")
        with self.assertRaises(kr.Unreadable):
            kr.write_reading(self.path, record())
        with open(self.path, errors="replace") as f:
            self.assertEqual(f.read(), "{not json")

    def test_a_reading_that_found_lines_missing_is_not_written_over_by_one_that_found_none(self):
        kr.write_reading(self.path, record(drop=kr.DROP_SILENT, missing=2))
        for later in (kr.DROP_NONE, kr.UNMEASURED):
            with self.assertRaises(kr.Unreadable) as refused:
                kr.write_reading(self.path, record(drop=later, date="2026-12-20"))
            self.assertIn("by hand", str(refused.exception))
        self.assertEqual([(r["drop"], r["date"]) for r in kr.read_readings(self.path)], [(kr.DROP_SILENT, "2026-12-16")])
        # Another Mac's reading, and a later one of the same Mac that lost lines again, are written.
        kr.write_reading(self.path, record(label="another-mac"))
        kr.write_reading(self.path, record(drop=kr.DROP_SILENT, missing=5, date="2026-12-21"))
        self.assertEqual([(r["label"], r["drop"], r["date"]) for r in kr.read_readings(self.path)],
                         [("another-mac", kr.DROP_NONE, "2026-12-16"), ("a-mac", kr.DROP_SILENT, "2026-12-21")])

    def test_a_reading_where_the_stream_lost_messages_is_not_written_over_by_one_that_found_none(self):
        kr.write_reading(self.path, changed(record(drop=kr.DROP_STREAM_LOSS), stream_losses=1))
        with self.assertRaises(kr.Unreadable):
            kr.write_reading(self.path, record(date="2026-12-20"))
        self.assertEqual([r["drop"] for r in kr.read_readings(self.path)], [kr.DROP_STREAM_LOSS])

    def test_a_none_whose_counts_contradict_it_is_never_written(self):
        with self.assertRaises(kr.Unreadable):
            kr.write_reading(self.path, changed(record(), bursts={"fired": 1, "logged": 1}))
        self.assertFalse(os.path.exists(self.path))

    def test_a_reading_the_reader_would_refuse_is_never_written(self):
        with self.assertRaises(kr.Unreadable):
            kr.write_reading(self.path, dict(record(), drop="fine"))
        self.assertFalse(os.path.exists(self.path))

    def test_a_label_is_a_short_plain_name(self):
        for good in ("work-macbook", "mac2"):
            self.assertIsNone(kr.label_gap(good))
        for bad in ("", "Dans MacBook", "a", "x" * 40, "has.dot", None):
            self.assertIsNotNone(kr.label_gap(bad), bad)


class TheRule(te.KernelFixture):
    """What a reading does to a run that lost sandbox reports and whose kernel log was whole."""

    def test_the_receipt_says_which_reading_the_stand_in_rests_on(self):
        out = self.judged(self.withheld())
        self.assertEqual((out["verdict"], out["kernel"]["stood_in"]), ("clean", True), out)
        self.assertEqual(out["kernel"]["reading"], te.MEASURED_READING)
        self.assertNotIn("NSURLSession", out["why"])

    def no_stand_in_under(self, *records):
        path = os.path.join(self.tmp.name, "readings.json")
        with open(path, "w", errors="replace") as f:
            json.dump({"readings": list(records)}, f)
        self.k.measured = kr.kernel_reading(path, "27.2")
        out = self.judged(self.withheld())
        self.assertEqual(out["verdict"], "unmeasured", out)
        self.assertIn("kernel's connection log could not stand in", out["why"])
        self.assertFalse(out["kernel"]["stood_in"])
        self.assertEqual(out["kernel"]["state"], "unmeasured")
        return out

    def test_lost_reports_are_unmeasured_where_no_reading_shows_the_log_loses_no_line(self):
        out = self.no_stand_in_under(record(macos="26.6.2"))
        self.assertIn("never measured in bursts under load on macOS 27.2", out["why"])

    def test_lost_reports_are_unmeasured_where_a_reading_found_lines_dropped(self):
        out = self.no_stand_in_under(record(drop=kr.DROP_SILENT, missing=4))
        self.assertIn("4 of the 250", out["why"])

    def test_a_reading_that_could_not_be_consulted_stands_in_for_nothing(self):
        def broken():
            raise RuntimeError("no such reading")

        k = self.m.kernel = egress.Kernel(self.m, table=self.table, settings=lambda: dict(self.settings),
                                          routes6=lambda: te.ROUTES_HOME, clock=lambda: self.now[0], me=te.ME, reading=broken)
        k.begin()
        self.assertIn("no such reading", k.gap())
        self.assertIn("no such reading", k.field()["reading"]["gap"])

    def test_a_reading_that_came_back_as_nothing_stands_in_for_nothing(self):
        for nothing in (None, {}, {"macos": "27.2", "nsurlsession": kr.NS_LINE}, ["a list"], "none", {"gap": 0}):
            k = self.m.kernel = egress.Kernel(self.m, table=self.table, settings=lambda: dict(self.settings),
                                              routes6=lambda: te.ROUTES_HOME, clock=lambda: self.now[0], me=te.ME,
                                              reading=lambda: nothing)
            k.begin()
            self.assertIn("no reading of the kernel's connection log was consulted", k.gap() or "", repr(nothing))
            self.assertEqual(k.field()["state"], "unmeasured", repr(nothing))

    def test_lost_reports_are_unmeasured_where_the_reading_came_back_as_nothing(self):
        self.k.measured = None
        out = self.judged(self.withheld())
        self.assertEqual((out["verdict"], out["kernel"]["stood_in"]), ("unmeasured", False), out)
        self.assertIn("no reading of the kernel's connection log was consulted", out["why"])

    def test_a_reader_that_never_began_consulted_no_reading_and_stands_in_for_nothing(self):
        k = egress.Kernel(self.m, reading=lambda: self.fail("consulted"))
        self.assertIsNotNone(k.gap())
        self.assertIsNone(k.field()["reading"])

    def test_a_run_with_every_report_is_clean_whatever_the_reading(self):
        self.k.measured = kr.kernel_reading(os.path.join(self.tmp.name, "no-such-file.json"), "27.2")
        out = self.judged(self.withheld(reported=range(1, 11)))
        self.assertEqual((out["verdict"], out["kernel"]["stood_in"]), ("clean", False), out)

    def test_a_clean_reading_by_the_log_says_what_nsurlsession_leaves_out_of_it(self):
        self.k.measured = dict(te.MEASURED_READING, nsurlsession=kr.NS_NO_LINE)
        out = self.judged(self.withheld())
        self.assertEqual((out["verdict"], out["kernel"]["stood_in"]), ("clean", True), out)
        self.assertIn("NSURLSession", out["why"])
        self.assertIn("leaves no line", out["why"])
        self.assertIn("a-mac 2026-12-16", out["why"])

    def test_a_clean_reading_by_the_log_says_when_nsurlsession_was_never_measured(self):
        self.k.measured = dict(te.MEASURED_READING, nsurlsession=kr.UNMEASURED)
        out = self.judged(self.withheld())
        self.assertEqual((out["verdict"], out["kernel"]["stood_in"]), ("clean", True), out)
        self.assertIn("NSURLSession", out["why"])
        self.assertIn("never measured", out["why"])

    def test_a_monitor_reads_the_skills_own_readings_unless_told_otherwise(self):
        self.assertIs(egress.Kernel(self.m).reading, kr.kernel_reading)


if __name__ == "__main__":
    unittest.main()
