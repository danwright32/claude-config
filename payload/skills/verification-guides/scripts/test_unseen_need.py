#!/usr/bin/env python3
import json
import os
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import merge_check as mc
import test_merge_check as t
import verification as v

DOCS = "docs/notes.md"
CODE = "src/invoices/list.ts"
NOWHERE = "nobody/owns/this.txt"


class UnseenNeed(unittest.TestCase):
    tearDown = t.UnseenMerges.tearDown
    tallied = t.UnseenMerges.tallied
    count = t.UnseenMerges.count
    lines = t.UnseenMerges.lines
    listed = t.UnseenMerges.merged
    listing = t.UnseenMerges.gh

    def setUp(self):
        t.UnseenMerges.setUp(self)
        self.areas_at = {t.BASE: t.areas_doc(mode="warn", exempt=[{"glob": "docs/**", "why": "documentation only"}])}
        self.files = {}
        self.head_now = {}
        self.asked = []
        self.comments = {}

    def merged(self, pr, at, touching, **over):
        self.files[pr] = touching
        self.listed(pr, at, **over)

    def gh(self, args):
        if args[:2] == ["pr", "view"]:
            pr = int(args[2])
            self.asked.append(pr)
            if "pr view %d" % pr in self.broken:
                return 1, "", self.broken["pr view %d" % pr]
            row = next(p for p in self.closed if p["number"] == pr)
            return 0, json.dumps({"number": pr, "url": "https://github.com/%s/pull/%d" % (t.SLUG, pr), "body": t.BODY,
                                  "headRefOid": self.head_now.get(pr, row["head"]["sha"]), "changedFiles": 1,
                                  "baseRefOid": row["base"]["sha"], "baseRefName": row["base"]["ref"]}), ""
        said = " ".join(args)
        for pr, path in self.files.items():
            if "repos/%s/pulls/%d/files" % (t.SLUG, pr) in said:
                return 0, json.dumps([{"filename": path, "status": "modified"}]), ""
            if "repos/%s/issues/%d/comments" % (t.SLUG, pr) in said:
                return 0, json.dumps(self.comments.get(pr, [])), ""
        if "/contents/.verification/" in said or "/contents/.claude/verification/guides/" in said:
            return 0, t.GUIDE, ""
        return self.listing(args)

    def latest(self, pr):
        return v.tally_read(t.SLUG, home=self.home)[pr]

    def old_line(self, pr, at, **over):
        with open(v.tally_file(t.SLUG, home=self.home), "a") as f:
            f.write(json.dumps(dict({"schema": v.TALLY_SCHEMA, "repo": t.SLUG, "pr": pr, "head_sha": t.HEAD,
                                     "at": t.iso(at), "passed": False, "kinds": ["unseen-merge"],
                                     "merged_at": t.iso(at)}, **over)) + "\n")

    def test_a_merge_that_needed_no_run_is_a_pass(self):
        self.merged(8, t.T0 + t.DAY, DOCS)
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (True, [8]))
        line = self.latest(8)
        self.assertEqual((line["passed"], line["kinds"], line["need"]["decision"]), (True, [], "merge"))
        self.assertIn("no verification run is needed", line["need"]["why"])

    def in_block_mode(self):
        self.areas_at[t.BASE]["mode"] = "block"

    def test_a_block_mode_merge_no_check_judged_is_counted_with_its_mode(self):
        self.in_block_mode()
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.merged(9, t.T0 + 2 * t.DAY, CODE)
        out = self.count()
        self.assertEqual((out["ok"], out["added"], out["skipped"]), (True, [8, 9], {}))
        self.assertEqual([(e["passed"], e["kinds"], e["need"]["decision"], e["mode"]) for e in map(self.latest, (8, 9))],
                         [(True, [], "merge", "block"), (False, ["no-record", "unseen-merge"], "run", "block")])

    def test_a_block_mode_merge_is_in_the_rate_after_a_switch_back_to_warn(self):
        self.in_block_mode()
        for n in range(200, 210):
            self.merged(n, t.T0 + n, CODE)
        self.count()
        for n in range(300, 300 + v.TALLY_WINDOW - 10):
            self.tallied(n, t.T0 + 11 * t.DAY + n, passed=True)
        self.assertEqual(v.tally_rate(t.SLUG, home=self.home), (v.TALLY_WINDOW - 10) / v.TALLY_WINDOW)

    def test_a_block_mode_merge_that_could_not_be_read_is_not_a_pass_and_keeps_its_mode_once_judged(self):
        self.in_block_mode()
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.broken["pr view 8"] = "gh: Server Error (HTTP 502)"
        self.count()
        line = self.latest(8)
        self.assertEqual((line["passed"], line["kinds"], line["need"]["decision"], line["mode"]),
                         (False, ["unseen-merge"], "unread", "block"))
        del self.broken["pr view 8"]
        self.assertEqual(self.count(self.now + t.DAY)["judged"], [8])
        self.assertEqual((self.latest(8)["passed"], self.latest(8)["mode"]), (True, "block"))

    def test_a_merge_whose_mode_cannot_be_read_is_not_a_pass_and_says_why(self):
        self.areas_at[t.BASE] = "{not json"
        self.merged(8, t.T0 + t.DAY, DOCS)
        out = self.count()
        self.assertEqual((out["added"], out["skipped"]), ([8], {}))
        line = self.latest(8)
        self.assertEqual((line["passed"], line["kinds"], line["need"]["decision"], line.get("mode")),
                         (False, ["unseen-merge"], "unread", None))
        self.assertIn("areas.json", line["need"]["why"])

    def test_a_run_record_counts_only_where_it_was_posted_before_the_merge(self):
        for posted, passed, decision in ((-60, True, "merge"), (60, False, "run")):
            with self.subTest(posted), tempfile.TemporaryDirectory() as tmp:
                f = t.Fixture(tmp)
                f.rendered(t.record())
                self.home, self.closed = f.home, []
                self.tallied(1, t.T0)
                self.merged(8, t.T0 + t.DAY, CODE)
                self.comments[8] = [{"body": t.comment(t.record()), "id": 1,
                                     "created_at": t.iso(t.T0 + t.DAY + posted), "user": {"login": "someone"}}]
                self.count()
                line = self.latest(8)
                self.assertEqual((line["passed"], line["need"]["decision"]), (passed, decision), line["need"])

    def test_a_comment_with_no_time_leaves_the_merge_unread(self):
        self.merged(8, t.T0 + t.DAY, CODE)
        self.comments[8] = [{"body": "hello", "id": 1}]
        self.count()
        line = self.latest(8)
        self.assertEqual((line["passed"], line["need"]["decision"]), (False, "unread"))

    def test_a_merge_that_needed_a_run_and_had_none_is_not_a_pass(self):
        self.merged(8, t.T0 + t.DAY, CODE)
        self.count()
        line = self.latest(8)
        self.assertEqual((line["passed"], line["kinds"], line["need"]["decision"]),
                         (False, ["no-record", "unseen-merge"], "run"))
        self.assertIn("invoices", line["need"]["why"])

    def test_a_merge_of_a_file_no_area_owns_is_not_a_pass(self):
        self.merged(8, t.T0 + t.DAY, NOWHERE)
        self.count()
        line = self.latest(8)
        self.assertEqual((line["passed"], line["kinds"], line["need"]["decision"]),
                         (False, ["unowned-file", "unseen-merge"], "unverified"))

    def test_a_merge_whose_need_could_not_be_read_is_not_a_pass_and_says_why(self):
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.merged(9, t.T0 + 2 * t.DAY, DOCS)
        self.broken["pr view 8"] = "gh: Server Error (HTTP 502)"
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (True, [8, 9]))
        line = self.latest(8)
        self.assertEqual((line["passed"], line["kinds"], line["need"]["decision"]), (False, ["unseen-merge"], "unread"))
        self.assertIn("HTTP 502", line["need"]["why"])
        self.assertEqual(self.latest(9)["passed"], True)

    def test_an_answer_that_is_not_text_leaves_the_merges_after_it_judged(self):
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.merged(9, t.T0 + 2 * t.DAY, DOCS)
        read = self.gh

        def gh(args):
            if args[:3] == ["pr", "view", "8"]:
                b"\xff".decode("utf-8")
            return read(args)
        self.gh = gh
        self.assertEqual(self.count()["ok"], True)
        self.assertEqual(self.latest(8)["need"]["decision"], "unread")
        self.assertIn("UnicodeDecodeError", self.latest(8)["need"]["why"])
        self.assertEqual(self.latest(9)["passed"], True)

    def test_an_answer_about_another_head_than_the_one_that_merged_is_no_answer(self):
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.head_now[8] = t.OLD
        self.count()
        line = self.latest(8)
        self.assertEqual((line["passed"], line["need"]["decision"]), (False, "unread"))
        self.assertIn(t.OLD[:7], line["need"]["why"])

    def test_the_need_is_the_one_the_gate_asks_and_no_second_rule(self):
        self.merged(8, t.T0 + t.DAY, CODE)
        real, given = mc.need, []

        def need(slug, number, **over):
            given.append((slug, number))
            return dict(real(slug, number, **over), decision="merge", say="said by need")

        mc.need = need
        try:
            self.count()
        finally:
            mc.need = real
        self.assertEqual(given, [(t.SLUG, 8)])
        self.assertEqual((self.latest(8)["passed"], self.latest(8)["need"]["why"]), (True, "said by need"))

    def test_a_need_that_could_not_be_read_is_asked_again_and_written_once(self):
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.broken["pr view 8"] = "gh: Server Error (HTTP 502)"
        self.count()
        before = len(self.lines())
        out = self.count(self.now + t.DAY)
        self.assertEqual((out["added"], out["judged"], len(self.lines())), ([], [], before))
        del self.broken["pr view 8"]
        out = self.count(self.now + 2 * t.DAY)
        self.assertEqual((out["added"], out["judged"]), ([], [8]))
        self.assertEqual(self.latest(8)["passed"], True)
        asked = len(self.asked)
        self.count(self.now + 3 * t.DAY)
        self.assertEqual(len(self.asked), asked)

    def test_merges_counted_before_any_was_judged_are_judged_and_their_lines_kept(self):
        self.old_line(8, t.T0 + t.DAY)
        self.old_line(9, t.T0 + 2 * t.DAY)
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.merged(9, t.T0 + 2 * t.DAY, CODE)
        before = self.lines()
        out = self.count()
        self.assertEqual((out["added"], out["judged"]), ([], [8, 9]))
        self.assertEqual(self.lines()[:len(before)], before)
        self.assertEqual((self.latest(8)["passed"], self.latest(9)["passed"]), (True, False))
        self.assertEqual(self.latest(8)["merged_at"], t.iso(t.T0 + t.DAY))

    def test_a_merge_the_gate_judged_is_never_judged_again(self):
        self.old_line(8, t.T0 + t.DAY)
        self.merged(8, t.T0 + t.DAY, DOCS)
        self.tallied(8, t.T0 + 2 * t.DAY, passed=False, kinds_=("no-record",))
        self.assertEqual(self.count()["judged"], [])
        self.assertEqual((self.latest(8)["kinds"], self.asked), (["no-record"], []))

    def test_judging_an_old_merge_again_leaves_it_where_it_stood_in_the_window(self):
        for n in range(200, 207):
            self.old_line(n, t.T0 + n)
            self.merged(n, t.T0 + n, CODE)
        for n in range(300, 300 + v.TALLY_WINDOW):
            self.tallied(n, t.T0 + t.DAY + n, passed=True)
        self.assertEqual(v.tally_rate(t.SLUG, home=self.home), 1.0)
        self.assertEqual(len(self.count()["judged"]), 7)
        self.assertEqual(v.tally_rate(t.SLUG, home=self.home), 1.0)

    def test_judging_old_merges_again_does_not_end_a_week_held_at_the_rate_that_asks(self):
        for n in range(200, 207):
            self.old_line(n, t.T0 + n)
            self.merged(n, t.T0 + n, CODE)
        for n in range(300, 300 + v.TALLY_WINDOW):
            self.tallied(n, t.T0 + t.DAY + n, passed=True)
        self.count()
        events = v.tally_summary(t.SLUG, home=self.home)["events"]
        self.assertTrue(v._held_since(events, t.T0 + 2 * t.DAY))

    def test_one_count_asks_about_a_bounded_number_and_leaves_the_rest_for_the_next(self):
        many = mc.UNSEEN_ASKS + 3
        for n in range(100, 100 + many):
            self.merged(n, t.T0 + t.DAY + n, DOCS)
        out = self.count()
        self.assertEqual((len(out["added"]), len(self.asked)), (many, mc.UNSEEN_ASKS))
        left = self.latest(100 + many - 1)
        self.assertEqual((left["passed"], left["need"]["decision"]), (False, "unread"))
        self.assertIn("next count", left["need"]["why"])
        self.assertEqual(len(self.count(self.now + t.DAY)["judged"]), 3)

    def test_merges_that_can_never_be_read_do_not_keep_the_others_from_being_judged(self):
        dead = mc.UNSEEN_ASKS + 2
        for n in range(100, 100 + dead + 3):
            self.old_line(n, t.T0 + n)
            self.merged(n, t.T0 + n, DOCS)
            if n < 100 + dead:
                self.broken["pr view %d" % n] = "gh: Not Found (HTTP 404)"
        for turn in range(12):
            self.count(self.now + turn * v.TALLY_UNSEEN_RETRY_S * 6)
        self.assertEqual([self.latest(n)["passed"] for n in range(100 + dead, 103 + dead)], [True] * 3)


if __name__ == "__main__":
    unittest.main()
