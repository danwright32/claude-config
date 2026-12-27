#!/usr/bin/env python3
import json
import os
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import run_session  # noqa: E402
import test_merge_check as tm  # noqa: E402
import test_verification as tv  # noqa: E402
import verification as v  # noqa: E402
from run_fixture import GUIDE, RunFixture, git  # noqa: E402

tearDownModule = children.end_of_suite

GUIDE_PATH = ".claude/verification/guides/invoices.md"
EDITED = GUIDE.replace("An invoice opens.", "An invoice opens in a new tab.")
NEW_TAB = {"id": "C2", "old": "An invoice opens.", "new": "An invoice opens in a new tab."}
ADDED = EDITED.replace("- [C3] A draft sends.", "- [C3] A draft sends.\n- [C4] A draft is deleted.")
ANOTHER = {"id": "C4", "old": None, "new": "A draft is deleted."}
SHOWN = ("# What the pull request changes in the checks of invoices\n\n- [C2] An invoice opens in a new tab.\n"
         "- [C4] A draft is deleted.\n")
BASE_SHA = "c" * 40


def kinds(e):
    return [k for k, _ in e.problems]


class WhichGuideJudges(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.repo = self.tmp.name
        git(self.repo, "init", "-q", "-b", "main")
        git(self.repo, "config", "user.email", "test@example.com")
        git(self.repo, "config", "user.name", "Test")
        self.base = self.commit(GUIDE)

    def doc(self, *names):
        return {"schema": "verification-areas/1", "mode": "warn", "url": "http://127.0.0.1:4173",
                "commands": {"serve": "true", "ready": "true", "stop": "true", "drive": "true"},
                "areas": [{"name": n, "guide": ".claude/verification/guides/%s.md" % n, "owns": ["src/%s/**" % n]}
                          for n in names]}

    def commit(self, guide, names=("invoices",)):
        for name in names:
            self.put(".claude/verification/guides/%s.md" % name, guide)
        self.put(".claude/verification/areas.json", json.dumps(self.doc(*names)))
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "--allow-empty", "-m", "a commit")
        return git(self.repo, "rev-parse", "HEAD")

    def put(self, rel, text):
        path = os.path.join(self.repo, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def judged(self, names=("invoices",), base=None):
        return run_session.guides_from_base(self.repo, base or self.base, git(self.repo, "rev-parse", "HEAD"),
                                            v.parse_areas(json.dumps(self.doc(*names))), list(names))

    def test_an_edited_guide_judges_nothing_and_is_kept_as_what_the_branch_proposes(self):
        self.commit(EDITED)
        self.assertEqual(self.judged(), {"invoices": {"from": self.base, "judge": GUIDE, "proposed": [NEW_TAB]}})

    def test_a_branch_whose_guide_is_behind_the_bases_is_judged_by_the_bases(self):
        newer = self.commit(EDITED)
        git(self.repo, "checkout", "-q", self.base)
        got = self.judged(base=newer)["invoices"]
        self.assertEqual((got["from"], got["judge"], got["proposed"]), (newer, EDITED, []))

    def test_a_branch_behind_the_base_proposes_only_the_checks_it_changed_itself(self):
        newer = self.commit(EDITED)
        git(self.repo, "checkout", "-q", self.base)
        self.commit(GUIDE.replace("- [C3] A draft sends.", "- [C3] A draft sends.\n- [C4] A draft is deleted."))
        self.assertEqual(self.judged(base=newer)["invoices"]["proposed"], [ANOTHER])

    def test_a_guide_the_branch_moved_is_compared_with_where_it_was(self):
        newer = self.commit(EDITED)
        git(self.repo, "checkout", "-q", self.base)
        moved = json.dumps(self.doc("invoices")).replace("guides/invoices.md", "guides/bills.md")
        git(self.repo, "mv", GUIDE_PATH, GUIDE_PATH.replace("invoices", "bills"))
        self.put(".claude/verification/areas.json", moved)
        git(self.repo, "commit", "-q", "-a", "-m", "move the guide")
        got = run_session.guides_from_base(self.repo, newer, git(self.repo, "rev-parse", "HEAD"),
                                           v.parse_areas(moved), ["invoices"])
        self.assertEqual(got["invoices"]["proposed"], [])

    def test_a_base_with_no_common_commit_is_refused_by_name(self):
        git(self.repo, "checkout", "-q", "--orphan", "apart")
        apart = self.commit(EDITED)
        git(self.repo, "checkout", "-q", "main")
        with self.assertRaises(v.VerificationError) as cm:
            self.judged(base=apart)
        self.assertEqual(kinds(cm.exception), ["fork-not-found"])

    def test_a_guide_that_did_not_read_where_the_branch_left_the_base_is_refused_by_name(self):
        broken = self.commit("# No sections\n")
        newer = self.commit(EDITED)
        git(self.repo, "checkout", "-q", broken)
        self.commit(GUIDE)
        with self.assertRaises(v.VerificationError) as cm:
            self.judged(base=newer)
        self.assertEqual(kinds(cm.exception), ["fork-guide-invalid"])
        self.assertIn(broken[:7], cm.exception.problems[0][1])

    def test_a_check_both_sides_changed_is_proposed_against_what_the_base_says_now(self):
        newer = self.commit(EDITED)
        git(self.repo, "checkout", "-q", self.base)
        self.commit(GUIDE.replace("An invoice opens.", "An invoice opens at once."))
        self.assertEqual(self.judged(base=newer)["invoices"]["proposed"],
                         [{"id": "C2", "old": "An invoice opens in a new tab.", "new": "An invoice opens at once."}])

    def test_a_guide_edited_outside_its_checks_proposes_nothing(self):
        self.commit(GUIDE.replace("Seed data.", "Seed the demo data."))
        self.assertEqual(self.judged()["invoices"], {"from": self.base, "judge": GUIDE, "proposed": []})

    def test_an_area_the_base_does_not_have_is_judged_by_its_own_guide_and_says_no_base(self):
        self.commit(GUIDE, names=("invoices", "clients"))
        self.assertEqual(self.judged(("invoices", "clients"))["clients"],
                         {"from": None, "judge": GUIDE, "proposed": []})

    def test_a_guide_the_branch_does_not_hold_is_refused_by_its_path(self):
        os.remove(os.path.join(self.repo, GUIDE_PATH))
        git(self.repo, "commit", "-q", "-a", "-m", "take the guide out")
        with self.assertRaises(v.VerificationError) as cm:
            self.judged()
        self.assertEqual(kinds(cm.exception), ["guide-missing"])
        self.assertIn(GUIDE_PATH, cm.exception.problems[0][1])

    def test_a_malformed_guide_on_the_base_is_refused_and_says_whose_it_is(self):
        broken = self.commit("# No sections\n")
        self.commit(GUIDE)
        with self.assertRaises(v.VerificationError) as cm:
            self.judged(base=broken)
        self.assertEqual(kinds(cm.exception), ["base-guide-invalid"])
        self.assertIn(broken[:7], cm.exception.problems[0][1])


class ThePicturesARunOwes(unittest.TestCase):
    setUp, doc, commit, put = (WhichGuideJudges.setUp, WhichGuideJudges.doc, WhichGuideJudges.commit,
                               WhichGuideJudges.put)

    def pictured(self, *screens, names=("invoices", "clients")):
        doc = self.doc(*names)
        doc["seeds"] = {"demo": {"synthetic": True, "why": "made up for the fixture"}}
        doc["areas"][0]["screens"] = [{"name": s, "path": "/" + s, "seed": "demo"} for s in screens]
        if not screens:
            del doc["areas"][0]["screens"], doc["seeds"]
        for name in names:
            self.put(".claude/verification/guides/%s.md" % name, GUIDE)
        self.put(".claude/verification/areas.json", json.dumps(doc))
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "--allow-empty", "-m", "areas with screens")
        return git(self.repo, "rev-parse", "HEAD")

    def listed_by_shots(self, sha, areas):
        import contextlib
        import io
        import screenshots
        path = os.path.join(self.tmp.name, "areas-at-%s.json" % sha[:7])
        with open(path, "w") as f:
            f.write(git(self.repo, "show", "%s:.claude/verification/areas.json" % sha))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(screenshots.main(["shots", path, "--areas", ",".join(areas)]), 0)
        os.remove(path)
        by_area = {name: [] for name in areas}
        for shot in json.loads(out.getvalue()):
            if shot["side"] == "head":
                by_area[shot["area"]].append(shot["name"])
        return by_area

    def test_they_are_the_head_pictures_shots_lists_for_the_base_areas_json(self):
        base = self.pictured("list", "detail")
        both = ["invoices", "clients"]
        due = run_session.pictures_due(self.repo, base, both)
        self.assertEqual(due, self.listed_by_shots(base, both))
        self.assertEqual(len(due["invoices"]), 8)
        self.assertEqual(due["clients"], [])
        self.assertTrue(all("__head__" in name for name in due["invoices"]), due)
        self.assertEqual(run_session.pictures_due(self.repo, base, ["clients"]), {"clients": []})

    def test_a_screen_the_branch_adds_or_takes_out_changes_nothing_owed(self):
        base = self.pictured("list")
        for what, screens in (("adds a screen", ("list", "detail")), ("takes its screens out", ())):
            with self.subTest(branch=what):
                self.pictured(*screens)
                self.assertEqual(run_session.pictures_due(self.repo, base, ["invoices"]),
                                 self.listed_by_shots(base, ["invoices"]))

    def test_an_area_the_base_does_not_have_and_a_base_with_no_areas_json_owe_none(self):
        self.assertEqual(run_session.pictures_due(self.repo, self.base, ["invoices", "billing"]),
                         {"invoices": [], "billing": []})
        git(self.repo, "rm", "-q", ".claude/verification/areas.json")
        git(self.repo, "commit", "-q", "-m", "no areas.json")
        bare = git(self.repo, "rev-parse", "HEAD")
        self.assertEqual(run_session.pictures_due(self.repo, bare, ["invoices"]), {"invoices": []})

    def test_a_malformed_areas_json_on_the_base_is_refused_by_name(self):
        self.put(".claude/verification/areas.json", "{not json")
        git(self.repo, "commit", "-q", "-a", "-m", "break it")
        broken = git(self.repo, "rev-parse", "HEAD")
        with self.assertRaises(v.VerificationError) as cm:
            run_session.pictures_due(self.repo, broken, ["invoices"])
        self.assertEqual(kinds(cm.exception), ["base-areas-invalid"])


class TheRecordOfARunThatWasAlsoAskedTheNewWording(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = os.path.join(self.tmp.name, "home")
        self.transcripts = os.path.join(self.tmp.name, "projects")
        tv.write(os.path.join(self.transcripts, "-w-app", "session", "subagents", "agent-abc123.jsonl"),
                 json.dumps({"type": "user", "parentUuid": None, "agentId": "abc123",
                             "message": {"role": "user", "content": "Nonce vg-0123456789abcdef"}}) + "\n")
        self.checks = v.parse_guide(tv.GUIDE)["checks"]
        first = self.checks[0]
        self.old, self.new = first["text"], "The list shows every sent invoice, newest first."
        self.propose({"id": "C1", "old": self.old, "new": self.new})

    def propose(self, *edits):
        tv.stopped_receipt(self.home, guides_from={"invoices": BASE_SHA}, guides_proposed={"invoices": list(edits)})
        tv.write(os.path.join(tv.kept_dir(self.home), "guide.invoices.md"), tv.GUIDE)

    def draft(self, **over):
        area = {"area": "invoices",
                "checks": [{"id": c["id"], "result": "pass", "note": "seen"} for c in self.checks],
                "done_when": [], "screenshots": [], "guide_edits": [],
                "proposed": [{"id": "C1", "result": "pass", "note": "newest is on top"}]}
        area.update(over)
        return {"receipt_id": tv.RECEIPT_ID, "nonce": "vg-0123456789abcdef", "areas": [area]}

    def render(self, draft):
        return v.render_comment(draft, home=self.home, transcripts=self.transcripts)

    def record(self, draft):
        return v.parse_comment(self.render(draft), sha=tv.SHA)["matching"][0]

    def refused(self, draft):
        with self.assertRaises(v.VerificationError) as cm:
            self.render(draft)
        return kinds(cm.exception)

    def test_the_record_holds_the_bases_text_and_beside_it_what_the_branch_proposes(self):
        rec = self.record(self.draft())
        self.assertEqual((rec["guide_from"], rec["checks"][0]["text"]), (BASE_SHA, self.old))
        self.assertEqual(rec["proposed"], [{"id": "C1", "old": self.old, "new": self.new, "result": "pass",
                                            "note": "newest is on top"}])

    def test_a_reader_is_shown_both_wordings_and_how_the_app_did_by_the_new_one(self):
        shown = self.render(self.draft()).split(v.FENCE_OPEN)[0]
        for said in (self.old, self.new, "newest is on top"):
            self.assertIn(said, shown)

    def test_what_the_branch_proposes_decides_nothing(self):
        fails = [{"id": "C1", "result": "fail", "note": "oldest is on top"}]
        self.assertTrue(self.record(self.draft(proposed=fails))["passed"])
        checks = [{"id": c["id"], "result": "pass", "note": "seen"} for c in self.checks]
        checks[0].update(result="fail", note="by date now", blame="guide")
        self.assertFalse(self.record(self.draft(checks=checks))["passed"])

    def test_wording_the_run_did_not_pass_is_never_filled_in_as_the_edit_that_mends_the_guide(self):
        checks = [{"id": c["id"], "result": "pass", "note": "seen"} for c in self.checks]
        checks[0].update(result="fail", note="by date now", blame="guide")
        mended = "The list shows sent invoices by date."
        for result in ("fail", v.UNREACHED):
            with self.subTest(result):
                tried = [{"id": "C1", "result": result, "note": "oldest is on top"}]
                self.assertIn("record-guide-blame-without-edit", self.refused(self.draft(checks=checks, proposed=tried)))
                rec = self.record(self.draft(checks=checks, proposed=tried, guide_edits=[
                    {"check_id": "C1", "new": mended, "why": "it is ordered by date"}]))
                self.assertEqual([e["new"] for e in rec["guide_edits"]], [mended])

    def test_a_check_blamed_on_the_guide_carries_the_branchs_own_edit_when_it_proposes_one(self):
        checks = [{"id": c["id"], "result": "pass", "note": "seen"} for c in self.checks]
        checks[0].update(result="fail", note="by date now", blame="guide")
        edit = self.record(self.draft(checks=checks))["guide_edits"][0]
        self.assertEqual((edit["check_id"], edit["old"], edit["new"]), ("C1", self.old, self.new))

    def test_a_proposed_check_that_leaves_a_side_out_is_refused_by_name(self):
        self.propose({"id": "C1", "old": self.old, "new": None})
        for gone in ("old", "new", "result", "note"):
            with self.subTest(gone):
                rec = self.record(self.draft(proposed=[]))
                del rec["proposed"][0][gone]
                with self.assertRaises(v.VerificationError) as cm:
                    v.validate_record(rec)
                self.assertIn("record-bad-proposed", kinds(cm.exception))

    def test_a_proposed_check_nobody_judged_is_refused(self):
        self.assertEqual(self.refused(self.draft(proposed=[])), ["render-proposed-mismatch"])
        self.assertEqual(self.refused(self.draft(proposed=[{"id": "C2", "result": "pass", "note": "seen"}])),
                         ["render-proposed-mismatch"])

    def test_a_check_the_branch_takes_out_is_shown_and_asks_for_no_result(self):
        last = self.checks[-1]
        self.propose({"id": last["id"], "old": last["text"], "new": None}, {"id": "C9", "old": None, "new": "A new one."})
        got = self.record(self.draft(proposed=[{"id": "C9", "result": "pass", "note": "seen"}]))["proposed"]
        self.assertEqual([(p["id"], p["old"], p["new"], p["result"]) for p in got],
                         [(last["id"], last["text"], None, None), ("C9", None, "A new one.", "pass")])


class TheMergeCheck(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.f = tm.Fixture(self.tmp.name)

    def judged(self, checks, **said):
        self.f.comments = [tm.comment(dict(tm.record(checks=checks), **said))]
        return self.f.judge()

    def test_a_pull_request_that_edits_a_guide_passes_when_the_app_meets_the_bases_checks(self):
        cid, text = tm.CHECKS[0]
        out = self.judged(tm.CHECKS, guide_from=tm.BASE, proposed=[
            {"id": cid, "old": text, "new": "Another wording.", "result": "pass", "note": "seen"}])
        self.assertEqual((tm.kinds(out), out["passed"]), ([], True))

    def test_a_base_guide_that_changed_after_the_run_is_said_as_that_and_names_the_checks(self):
        then = [("C1", "The older wording.")] + tm.CHECKS[1:]
        out = self.judged(then, guide_from=tm.OLD)
        self.assertEqual(tm.kinds(out), ["base-guide-changed"])
        said = out["problems"][0]["message"]
        for word in ("C1", "The older wording.", tm.CHECKS[0][1], tm.OLD[:7], "invoices"):
            self.assertIn(word, said)
        self.assertNotIn("C2", said)
        self.assertEqual(tm.mc.sort_areas(out["problems"], ["invoices", "clients"])["run"], ["invoices"])

    def test_a_check_added_to_the_base_after_the_run_is_named(self):
        out = self.judged(tm.CHECKS[:-1], guide_from=tm.OLD)
        self.assertEqual(tm.kinds(out), ["base-guide-changed"])
        self.assertIn(tm.CHECKS[-1][1], out["problems"][0]["message"])

    def test_a_record_that_claims_this_base_and_holds_another_text_was_not_run_against_it(self):
        out = self.judged([("C1", "Easier.")] + tm.CHECKS[1:], guide_from=tm.BASE)
        self.assertEqual(tm.kinds(out), ["record-not-base-guide"])


class AWholeRun(RunFixture):
    def test_a_run_of_a_branch_that_edits_its_guide_is_judged_by_the_bases_copy(self):
        base = self.commit()
        with open(os.path.join(self.repo, GUIDE_PATH), "w") as f:
            f.write(ADDED)
        git(self.repo, "commit", "-q", "-a", "-m", "edit the guide")
        head = git(self.repo, "rev-parse", "HEAD")
        r = self.start(head, base=base)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        self.assertEqual(self.run_cli("stop", rid).returncode, 0)
        rec = self.receipt(rid)
        self.assertEqual((rec["guides_from"], rec["guides_proposed"]), ({"invoices": base}, {"invoices": [NEW_TAB, ANOTHER]}))
        rdir = os.path.join(self.home, "receipts", rid)
        for name, text in (("invoices.md", GUIDE), ("invoices.proposed.md", SHOWN)):
            with open(os.path.join(rdir, "guides", name)) as f:
                self.assertEqual(f.read(), text)
        with open(run_session.kept(rdir, "guide.invoices.md")) as f:
            self.assertEqual(f.read(), GUIDE)

    def test_a_start_that_names_no_base_is_refused(self):
        sha = self.commit()
        r = self.run_cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices")
        self.assertEqual(r.returncode, 2)
        self.assertIn("--base", r.stderr)


if __name__ == "__main__":
    unittest.main()
