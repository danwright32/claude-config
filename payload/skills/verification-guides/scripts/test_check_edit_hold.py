#!/usr/bin/env python3
import json
import os
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import test_merge_check as tm  # noqa: E402

tearDownModule = children.end_of_suite

CID, OLD = tm.CHECKS[0]
NEW = "The list shows every sent invoice, newest first."
EDIT = {"area": "invoices", "id": CID, "old": OLD, "new": NEW, "was": "fail"}
GUIDE_PATH = ".claude/verification/guides/invoices.md"


def failing(sha=tm.HEAD, result="pass", new=NEW):
    return dict(tm.record(sha=sha, rid=tm.RID if sha == tm.HEAD else tm.RID_OLD, fail=[CID]), guide_from=tm.BASE,
                proposed=[{"id": CID, "old": OLD, "new": new, "result": result if new else None,
                           "note": "newest is on top" if new else None}])


class AnEditedCheckTheAppNowFails(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.f = tm.Fixture(self.tmp.name)
        self.said()

    def said(self, sha=tm.HEAD, result="pass", new=NEW):
        self.f.comments = [tm.comment(failing(sha, result, new))]
        if sha != tm.HEAD:
            self.f.receipt(tm.RID_OLD, sha)
            self.f.areas["exempt"] = [{"glob": ".claude/**", "why": "the verification rules themselves"}]
            self.f.files = [{"filename": "src/invoices/list.ts"}, {"filename": GUIDE_PATH}]
            self.f.view["changedFiles"] = 2
            self.f.compares[sha] = {"status": "ahead", "files": [{"filename": GUIDE_PATH}]}

    def put(self, name, text):
        tm.write(os.path.join(self.f.dir, name), text)

    def answered(self, verdict, reason=""):
        self.put("approval.json", json.dumps({"verdict": verdict, "reason": reason}))

    def test_the_judge_asks_for_dans_answer_to_exactly_the_wording_that_failed(self):
        self.assertEqual(self.f.judge(), {"approval": {"edits": [EDIT]}})

    def test_until_he_approves_the_merge_is_held_in_either_mode_with_the_question_to_ask(self):
        self.answered("refuse", "Ask him this.")
        for mode in ("block", "warn"):
            with self.subTest(mode):
                self.f.areas["mode"] = mode
                out = self.f.judge(final=True)
                self.assertEqual((out["decision"], tm.kinds(out)), ("refuse", ["check-edit-unapproved"]))
                self.assertIn("Ask him this.", out["text"])

    def test_once_he_approves_the_merge_passes_and_says_he_did(self):
        self.answered("covered")
        for mode in ("block", "warn"):
            with self.subTest(mode):
                self.f.areas["mode"] = mode
                out = self.f.judge(final=True)
                self.assertEqual((out["decision"], out["passed"], tm.kinds(out)), ("allow", True, []))
                self.assertIn("Dan approved the new wording of invoices C1", out["text"])

    def test_he_is_never_asked_about_wording_the_app_fails_too(self):
        self.said(result="fail")
        out = self.f.judge()
        self.assertEqual(tm.kinds(out), ["failing-record"])
        self.assertIn("fails the new wording", out["problems"][0]["message"])

    def test_he_is_never_asked_about_a_check_taken_out(self):
        self.said(new=None)
        out = self.f.judge()
        self.assertEqual(tm.kinds(out), ["failing-record"])
        self.assertIn("takes C1 out", out["problems"][0]["message"])
        self.assertNotIn("Fix the app", out["problems"][0]["message"])

    def test_he_is_never_asked_while_another_check_fails(self):
        rec = failing()
        rec["checks"][1].update(result="fail", blame="code")
        done = failing()
        done["done_when"][0].update(result="fail")
        for what, record in (("another check", rec), ("a done when item", done)):
            for mode in ("block", "warn"):
                with self.subTest(what, mode=mode):
                    self.f.areas["mode"] = mode
                    self.f.comments = [tm.comment(record)]
                    out = self.f.judge()
                    self.assertEqual((out.get("decision"), tm.kinds(out)), ("refuse", ["check-edit-untried", "failing-record"]))

    def test_a_run_with_another_fault_is_no_run_to_ask_him_on_and_the_merge_is_held_for_a_new_one(self):
        self.f.receipt(tm.RID, tm.HEAD, egress={"verdict": "unmeasured", "why": "no monitor"})
        for mode in ("block", "warn"):
            with self.subTest(mode):
                self.f.areas["mode"] = mode
                out = self.f.judge()
                self.assertEqual((out["decision"], sorted(tm.kinds(out))),
                                 ("refuse", ["check-edit-untried", "egress-unmeasured"]))
                self.assertIn("run invoices again at %s" % tm.HEAD[:7], out["text"])

    def test_a_check_the_run_never_reached_is_said_as_that_and_never_as_one_the_app_fails(self):
        rec = failing()
        rec["checks"][0].update(result=tm.v.UNREACHED, blame=None)
        self.f.comments = [tm.comment(rec)]
        self.assertEqual(self.f.judge(), {"approval": {"edits": [dict(EDIT, was=tm.v.UNREACHED)]}})

    def test_he_is_not_asked_while_another_area_of_the_merge_needs_a_new_run(self):
        self.f.areas["mode"] = "warn"
        other = dict(failing(), area="clients")
        other["checks"] = [dict(c) for c in other["checks"]]
        other["checks"][1].update(result="fail", blame="code")
        self.f.files = [{"filename": "src/invoices/list.ts"}, {"filename": "src/clients/list.ts"}]
        self.f.view["changedFiles"] = 2
        self.f.comments = [tm.comment(failing()), tm.comment(other)]
        out = self.f.judge(final=True)
        self.assertNotIn("approval", out)
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("once nothing else holds this merge", out["text"])

    def test_he_is_not_asked_while_missing_pictures_refuse_the_merge(self):
        self.f.areas["mode"] = "warn"
        self.f.areas["areas"][0]["screens"] = [{"name": "list", "path": "/invoices", "seed": "made-up"}]
        self.f.areas["seeds"] = {"made-up": {"synthetic": True, "why": "invented"}}
        for shots, over, asks in (("warn", False, True), ("block", False, False), ("block", True, True)):
            with self.subTest(shots=shots, over=over):
                self.f.areas["screenshots"] = {"mode": shots}
                self.f.allow_no_screenshots = over
                out = self.f.judge(final=True) if not asks else self.f.judge()
                self.assertEqual("approval" in out, asks, out)
                if not asks:
                    self.assertEqual(out["decision"], "refuse")
                    self.assertIn("once nothing else holds this merge", out["text"])

    def test_the_step_that_mends_a_check_stands_beside_one_the_pull_request_rewrites(self):
        rec = failing(result="fail")
        rec["checks"][1].update(result="fail", blame="code")
        self.f.comments = [tm.comment(rec)]
        said = self.f.judge()["problems"][0]["message"]
        self.assertIn("fails the new wording of C1", said)
        self.assertIn("Fix the app", said)

    def test_new_wording_that_did_not_pass_either_still_names_the_step_that_mends_the_check(self):
        for result, blame, step in (("fail", "code", "Fix the app"), (tm.v.UNREACHED, None, "give the run a way to reach it")):
            with self.subTest(result):
                rec = failing(result=result)
                rec["checks"][0].update(result=result, blame=blame)
                self.f.comments = [tm.comment(rec)]
                self.assertIn(step, self.f.judge()["problems"][0]["message"])

    def test_wording_changed_after_the_run_is_run_again_before_he_is_asked(self):
        self.said(sha=tm.OLD)
        self.assertEqual(self.f.judge()["need"]["head_guides"],
                         [{"area": "invoices", "path": GUIDE_PATH}])
        self.put("head-guides/invoices.md", tm.GUIDE.replace(OLD, "Anything at all."))
        for mode in ("block", "warn"):
            with self.subTest(mode):
                self.f.areas["mode"] = mode
                out = self.f.judge()
                self.assertEqual((out["decision"], tm.kinds(out)), ("refuse", ["check-edit-untried"]))
        self.put("head-guides/invoices.md", tm.GUIDE.replace(OLD, NEW))
        self.assertEqual(self.f.judge(), {"approval": {"edits": [EDIT]}})

    def test_a_head_guide_github_did_not_give_refuses_in_either_mode(self):
        self.said(sha=tm.OLD)
        self.put("head-guides/invoices.err", "HTTP 502")
        for mode in ("block", "warn"):
            with self.subTest(mode):
                self.f.areas["mode"] = mode
                out = self.f.judge()
                self.assertEqual(out["decision"], "refuse")
                self.assertIn("github-unreadable", tm.kinds(out))


class WhatNeedSays(tm.Need):
    def test_a_check_only_dan_can_settle_asks_for_no_run_and_says_he_is_asked_at_the_merge(self):
        self.post(failing())
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"], out["passing_at_head"]), ("unverified", [], []))
        self.assertIn("Dan", out["say"])
        self.assertIn("in either mode", out["say"])
        self.assertNotIn("first settle", out["say"])

    def test_in_block_mode_with_something_else_owed_it_says_to_settle_that_before_the_merge_is_sent(self):
        self.post(failing())
        self.areas["mode"] = "block"
        self.files.append({"filename": "nobody/owns/this.ts", "status": "added"})
        out = self.need()
        self.assertEqual(out["held_areas"], ["invoices"])
        self.assertIn("nobody/owns/this.ts", out["say"])
        self.assertIn("first settle everything else", out["say"])

    def test_in_warn_mode_what_does_not_hold_the_merge_is_not_said_to_come_first(self):
        self.post(failing())
        self.areas["mode"] = "warn"
        self.files.append({"filename": "nobody/owns/this.ts", "status": "added"})
        out = self.need()
        self.assertEqual((out["mode"], out["held_areas"]), ("warn", ["invoices"]))
        self.assertIn("nobody/owns/this.ts", out["say"])
        self.assertNotIn("first settle everything else", out["say"])

    def test_pictures_that_refuse_the_merge_are_said_to_come_first_in_either_mode(self):
        self.post(failing())
        for mode in ("block", "warn"):
            for shots, first in (("block", True), ("warn", False)):
                with self.subTest(mode=mode, shots=shots):
                    self.areas = tm.with_screens(tm.areas_doc(mode=mode), shots_mode=shots)
                    out = self.need()
                    self.assertEqual(out["screenshots"], ["screenshots-missing"])
                    self.assertEqual(out["held_areas"], ["invoices"])
                    self.assertEqual("first put right the pictures" in out["say"], first, out["say"])

    def test_a_record_that_owes_pictures_is_said_to_come_first_as_a_record_and_not_as_the_body(self):
        self.post(dict(failing(), pictures={"due": 4, "owed": {
            "why": "The phone view never loaded.", "not_listed": [], "published": False}}))
        self.areas["screenshots"] = {"mode": "block"}
        out = self.need()
        self.assertEqual((out["screenshots"], out["held_areas"]), (["screenshots-owed"], ["invoices"]))
        self.assertIn("first post a run record that owes no pictures", out["say"])
        self.assertNotIn("the pictures its body must show", out["say"])

    def test_wording_changed_since_the_run_needs_a_run(self):
        self.f.receipt(tm.RID_OLD, tm.OLD)
        self.post(failing(sha=tm.OLD))
        self.areas["exempt"] = [{"glob": ".claude/**", "why": "the verification rules themselves"}]
        self.files.append({"filename": GUIDE_PATH, "status": "modified"})
        self.compares[tm.OLD] = {"status": "ahead", "files": [{"filename": GUIDE_PATH}]}
        read = self.gh

        def gh(args):
            if any(a.endswith("%s?ref=%s" % (GUIDE_PATH, tm.HEAD)) for a in args):
                return 0, tm.GUIDE.replace(OLD, "Anything at all."), ""
            return read(args)
        self.gh = gh
        self.assertEqual(self.need()["run_areas"], ["invoices"])


for name in [n for n in dir(tm.Need) if n.startswith("test_")]:
    setattr(WhatNeedSays, name, None)


if __name__ == "__main__":
    unittest.main()
