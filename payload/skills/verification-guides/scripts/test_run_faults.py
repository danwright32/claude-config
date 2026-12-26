#!/usr/bin/env python3
import os
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import test_check_edit_hold as hold  # noqa: E402
import test_merge_check as tm  # noqa: E402
import verification as v  # noqa: E402

tearDownModule = children.end_of_suite

C1, C2, C3 = (cid for cid, _ in tm.CHECKS[:3])
GUIDE_EDIT = {"check_id": C1, "old": tm.CHECKS[0][1], "new": "The list shows every sent invoice by date.",
              "why": "the control was renamed"}


def judged(done="pass", **results):
    rec = tm.record(done=(("D1", "The list loads in under a second", done),))
    for c in rec["checks"]:
        said = results.get(c["id"])
        if said == "unreached":
            c.update(result="unreached", note="no way to press the control")
        elif said:
            c.update(result="fail", blame=said, note="%s is wrong here" % said)
    if "guide" in results.values():
        rec["guide_edits"] = [dict(GUIDE_EDIT, check_id=cid) for cid, said in results.items() if said == "guide"]
    return rec


class WhatARecordMaySay(unittest.TestCase):

    def problems(self, rec):
        try:
            return v.validate_record(rec)["passed"]
        except v.VerificationError as e:
            return [k for k, _ in e.problems]

    def test_a_check_the_run_could_not_reach_is_a_result_of_its_own_and_never_a_pass(self):
        self.assertIs(self.problems(judged(C2="unreached")), False)

    def test_a_done_when_item_the_run_could_not_reach_is_never_a_pass(self):
        self.assertIs(self.problems(judged(done="unreached")), False)

    def test_an_unreached_check_blames_neither_the_app_nor_the_guide(self):
        for blame in v.BLAMES:
            with self.subTest(blame):
                rec = judged(C2="unreached")
                rec["checks"][1]["blame"] = blame
                self.assertEqual(self.problems(rec), ["record-blame-on-unreached"])

    def test_an_unreached_check_must_say_what_stopped_the_run(self):
        rec = judged(C2="unreached")
        rec["checks"][1]["note"] = ""
        self.assertEqual(self.problems(rec), ["record-bad-note"])

    def test_the_comment_says_a_check_was_not_reached_and_never_that_it_failed(self):
        row = next(line for line in v._render_area(v.validate_record(judged(C2="unreached")))
                   if line.startswith("| %s " % C2))
        self.assertIn("| not reached |", row)
        self.assertNotIn("fail", row)


class WhatTheMergeCheckCounts(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.f = tm.Fixture(self.tmp.name)

    def judge(self, mode="block", **results):
        self.f.areas["mode"] = mode
        self.f.comments = [tm.comment(judged(**results))]
        return self.f.judge()

    def test_each_cause_is_a_kind_of_its_own_and_each_refuses(self):
        for said, kind in ((dict(C1="code"), "failing-record"), (dict(C1="guide"), "guide-fault"),
                           (dict(C1="unreached"), "check-unreached"), (dict(done="fail"), "failing-record"),
                           (dict(done="unreached"), "check-unreached")):
            with self.subTest(said):
                out = self.judge(**said)
                self.assertEqual((out["decision"], out["passed"], tm.kinds(out)), ("refuse", False, [kind]))

    def test_one_record_with_all_three_names_each_check_under_its_own_cause(self):
        out = self.judge(C1="code", C2="guide", C3="unreached")
        said = {p["kind"]: p["message"] for p in out["problems"]}
        self.assertEqual(sorted(said), ["check-unreached", "failing-record", "guide-fault"])
        for kind, mine, others in (("failing-record", C1, (C2, C3)), ("guide-fault", C2, (C1, C3)),
                                   ("check-unreached", C3, (C1, C2))):
            with self.subTest(kind):
                self.assertIn(mine, said[kind])
                for other in others:
                    self.assertNotIn(other, said[kind])

    def test_each_cause_says_its_own_next_step(self):
        for said, step in ((dict(C1="code"), "Fix the app"), (dict(C1="guide"), "Fix the guide"),
                           (dict(C1="unreached"), "says nothing about the app")):
            with self.subTest(said):
                self.assertIn(step, self.judge(**said)["problems"][0]["message"])

    def test_the_tally_keeps_the_causes_apart_and_counts_none_as_a_pass(self):
        out = self.judge(mode="warn", C1="guide", C2="unreached")
        self.assertEqual((out["decision"], out["passed"]), ("allow", False))
        self.assertEqual(sorted(tm.kinds(out)), ["check-unreached", "guide-fault"])


class AnEditedCheckTheRunCouldNotReach(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.f = tm.Fixture(self.tmp.name)

    def said(self, new_result="pass", **second):
        rec = hold.failing(result=new_result)
        rec["checks"][0].update(result="unreached")
        rec["checks"][0].pop("blame", None)
        rec["checks"][1].update(second)
        self.f.comments = [tm.comment(rec)]
        return self.f.judge()

    def test_dan_is_asked_about_new_wording_the_app_meets(self):
        self.assertEqual(self.said(), {"approval": {"edits": [dict(hold.EDIT, was="unreached")]}})

    def test_he_is_never_asked_where_the_new_wording_was_not_reached_either(self):
        out = self.said(new_result="unreached")
        self.assertEqual(tm.kinds(out), ["check-unreached"])
        self.assertIn("could not reach the new wording", out["problems"][0]["message"])

    def test_he_is_never_asked_while_another_check_went_unreached(self):
        self.assertEqual(tm.kinds(self.said(result="unreached")), ["check-edit-untried", "check-unreached"])

    def test_two_edited_checks_of_different_causes_are_one_question(self):
        rec = hold.failing()
        other, new = tm.CHECKS[1], "Opening an invoice shows its lines."
        rec["checks"][1].update(result="unreached")
        rec["proposed"].append({"id": other[0], "old": other[1], "new": new, "result": "pass", "note": "seen"})
        self.f.comments = [tm.comment(rec)]
        asked = self.f.judge()["approval"]["edits"]
        self.assertEqual([e["id"] for e in asked], [hold.CID, other[0]])
        hold.AnEditedCheckTheAppNowFails.answered(_Put(self.f), "covered")
        self.assertEqual((self.f.judge(final=True)["passed"]), True)


class _Put:
    def __init__(self, f):
        self.f = f

    def put(self, name, text):
        tm.write(os.path.join(self.f.dir, name), text)


if __name__ == "__main__":
    unittest.main()
