import difflib
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import verification as v  # noqa: E402
import merge_check as mc  # noqa: E402
import screenshots as shots  # noqa: E402
import children  # noqa: E402

tearDownModule = children.end_of_suite

HEAD = "1111111111111111111111111111111111111111"
OLD = "2222222222222222222222222222222222222222"
BASE = "3333333333333333333333333333333333333333"
RID = "20261022T230000Z-1111111-a1b2c3"
RID_OLD = "20261021T230000Z-2222222-d4e5f6"
RID_TWIN = "20261022T231500Z-1111111-b2c3d4"  # a second run at HEAD
SLUG = "acme/widget"

GUIDE = """# Invoices verification guide

## Roles
An owner with two clients.

## Reach
Open /invoices.

## State setup
Seed the demo dataset.

## Checks
- [C1] The list shows every sent invoice.
- [C2] Opening an invoice shows its total.
- [C3] A draft can be sent.

## Known traps
None yet.
"""
CHECKS = [("C1", "The list shows every sent invoice."), ("C2", "Opening an invoice shows its total."),
          ("C3", "A draft can be sent.")]
BODY = "Fixes the list.\n\n## Done when\n- [ ] The list loads in under a second\n"


def areas_doc(mode="block", **over):
    doc = {
        "schema": "verification-areas/1",
        "mode": mode,
        "url": "http://127.0.0.1:4173",
        "commands": {"serve": "pnpm preview", "ready": "true", "stop": "true", "drive": "node drive.mjs"},
        "areas": [
            {"name": "invoices", "guide": ".claude/verification/guides/invoices.md", "owns": ["src/invoices/**"]},
            {"name": "clients", "guide": ".claude/verification/guides/clients.md", "owns": ["src/clients/**"]},
        ],
        "exempt": [{"glob": "docs/**", "why": "documentation only"}],
    }
    doc.update(over)
    return doc


def record(area="invoices", sha=HEAD, rid=RID, fail=(), done=(("D1", "The list loads in under a second", "pass"),),
           checks=CHECKS, machine=None):
    return {
        "schema": "verification-run/1", "area": area, "head_sha": sha, "receipt_id": rid,
        "machine": machine or v.machine_name(), "runner_agent_id": "agent-abc123",
        "checks": [dict({"id": cid, "text": text, "result": "fail" if cid in fail else "pass", "note": "seen"},
                        **({"blame": "code"} if cid in fail else {})) for cid, text in checks],
        "done_when": [{"id": d, "text": t, "result": r, "note": "seen"} for d, t, r in done],
        "screenshots": [], "guide_edits": [],
    }


def comment(*records, raw=None):
    parts = ["## Verification run"]
    for r in records:
        parts += ["```verification-run", json.dumps(r, indent=2), "```"]
    if raw is not None:
        parts += ["```verification-run", raw, "```"]
    return "\n".join(parts)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def modes_answer(table):
    """GitHub's GraphQL answer giving the mode of each (commit, path) in `table`, in the shape measured
    on the real API: one aliased object per commit holding its oid, and in it one aliased tree entry
    per file holding its path, its mode as a number, and its type."""
    commits = sorted({c for c, _ in table})
    return {"data": {"repository": {
        "c%d" % i: dict({"oid": c}, **{"f%d" % j: {"path": p, "mode": m, "type": "blob"}
                                         for j, ((at, p), m) in enumerate(sorted(table.items())) if at == c})
        for i, c in enumerate(commits)}}}


class Fixture:
    """A bundle as the hook writes it, and a receipt home holding this machine's receipts."""

    def __init__(self, tmp):
        self.dir = os.path.join(tmp, "bundle")
        self.home = os.path.join(tmp, "home")
        os.makedirs(self.dir)
        os.makedirs(self.home)
        self.view = {"number": 7, "url": "https://github.com/acme/widget/pull/7", "headRefOid": HEAD,
                     "baseRefOid": BASE, "baseRefName": "main", "body": BODY, "changedFiles": 1}
        self.areas = areas_doc()
        # The pull request's own areas.json, read at its head only when its list of files names
        # that file (#5263): None for no read, "fail" for a read that failed, a string for an
        # answer written as it is.
        self.head_areas = None
        self.files = [{"filename": "src/invoices/list.ts", "status": "modified"}]
        self.comments = [comment(record())]
        self.guides = {"invoices": GUIDE, "clients": GUIDE.replace("Invoices", "Clients")}
        self.compares = {}
        # GitHub's compare of any two commits, by (from, to): None for a read that failed, a string
        # for an answer written as it is (#3574).
        self.diffs = {}
        # GitHub's answer about file modes (#3574), by (commit, path): None for no answer yet, "fail"
        # for a read that failed, a string for an answer written as it is.
        self.modes = None
        self.pin = "required " + HEAD
        # The screenshots reads (#2516): GitHub's answer about the repository, each folder listing
        # of the pr-screenshots branch by commit (None for a failed read), and the override.
        self.repo = None
        self.listings = {}
        self.allow_no_screenshots = False
        # Every record posted is one record render wrote (#1572), unless a test says otherwise.
        self.render_all = True
        self.receipt(RID, HEAD)

    def receipt(self, rid, sha, drives=({"area": "invoices", "exit": 0},), **over):
        rec = {"schema": "verification-receipt/1", "receipt_id": rid, "machine": v.machine_name(),
               "repo": "/tmp/widget", "head_sha": sha, "checkout_sha": sha, "areas": ["invoices"],
               "stopped_at": "2026-10-22T23:10:00Z", "stopped_by": "stop",
               "build_stamp": sha, "build_stamp_source": "stamp-command",
               "egress": {"verdict": "clean", "why": "the monitor saw no outside host"}}
        rec.update(over)
        rdir = os.path.join(self.home, "receipts", rid)
        # The run's own record and its log of drive calls, as the runner keeps them, and the copy
        # of the record it leaves beside the run.
        write(os.path.join(self.kept(rid), "receipt.json"), json.dumps(rec))
        write(os.path.join(rdir, "receipt.json"), json.dumps(rec))
        if drives is not None:
            write(os.path.join(self.kept(rid), "drives.jsonl"), "".join(json.dumps(d) + "\n" for d in drives))
        return rdir

    def kept(self, rid=None):
        """The folder a run keeps for itself, where the app it served can write nothing."""
        return os.path.join(self.home, "kept", rid or RID)

    def beside(self, rid=None, **said):
        """Rewrite the receipt beside a run, as the app the run served can, to say `said`."""
        path = os.path.join(self.home, "receipts", rid or RID, "receipt.json")
        with open(path) as f:
            rec = json.load(f)
        rec.update(said)
        write(path, json.dumps(rec))

    def rendered(self, *records):
        """Record each one as record render does, in the run's own folder."""
        for rec in records:
            v.remember_rendered(rec["receipt_id"], [rec], self.home)

    def save(self, skip=()):
        if self.render_all:
            for e in v.comment_records(self.comments):
                if e["record"] and os.path.isdir(os.path.join(self.home, "receipts", e["record"]["receipt_id"])):
                    self.rendered(e["record"])
        write(os.path.join(self.dir, "view.json"), json.dumps(self.view))
        write(os.path.join(self.dir, "slug"), SLUG)
        write(os.path.join(self.dir, "pin"), self.pin)
        write(os.path.join(self.dir, "areas.json"), json.dumps(self.areas))
        if self.head_areas == "fail":
            write(os.path.join(self.dir, "areas.head.err"), "gh: Server Error (HTTP 502)")
        elif self.head_areas is not None:
            write(os.path.join(self.dir, "areas.head.json"),
                  self.head_areas if isinstance(self.head_areas, str) else json.dumps(self.head_areas))
        if "files" not in skip:
            write(os.path.join(self.dir, "files.json"), json.dumps(self.files))
        if "comments" not in skip:
            # gh api --paginate prints each page's array one after another, so two pages are written.
            half = len(self.comments) // 2
            write(os.path.join(self.dir, "comments.json"),
                  json.dumps([{"body": b} for b in self.comments[:half]]) +
                  json.dumps([{"body": b} for b in self.comments[half:]]))
        for area, text in self.guides.items():
            if text is None:
                write(os.path.join(self.dir, "guides", area + ".absent"), "")
            elif "guides" not in skip:
                write(os.path.join(self.dir, "guides", area + ".md"), text)
        for sha, cmp in self.compares.items():
            write(os.path.join(self.dir, "compare", sha + ".json"), json.dumps(cmp))
        for (a, b), cmp in self.diffs.items():
            if cmp is None:
                write(os.path.join(self.dir, "compare", "%s...%s.err" % (a, b)), "gh: Server Error (HTTP 502)")
            else:
                write(os.path.join(self.dir, "compare", "%s...%s.json" % (a, b)),
                      cmp if isinstance(cmp, str) else json.dumps(cmp))
        if self.modes == "fail":
            write(os.path.join(self.dir, "modes.err"), "gh: Server Error (HTTP 502)")
        elif self.modes is not None:
            write(os.path.join(self.dir, "modes.json"),
                  self.modes if isinstance(self.modes, str) else json.dumps(modes_answer(self.modes)))
        if self.repo == "fail":
            write(os.path.join(self.dir, "repo.err"), "gh: Server Error (HTTP 502)")
        elif self.repo is not None:
            write(os.path.join(self.dir, "repo.json"), json.dumps(self.repo))
        for commit, names in self.listings.items():
            if names is None:
                write(os.path.join(self.dir, "shots", commit + ".err"), "gh: Server Error (HTTP 502)")
            else:
                write(os.path.join(self.dir, "shots", commit + ".json"),
                      json.dumps([{"name": n, "type": "file"} for n in names]))
        if self.allow_no_screenshots:
            write(os.path.join(self.dir, "allow-no-screenshots"), "")

    def judge(self, skip=(), final=False):
        self.save(skip)
        return mc.verdict(self.dir, home=self.home, final=final)


def kinds(out):
    return sorted({p["kind"] for p in out["problems"]})


class Judging(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_a_passing_run_at_the_head_allows_the_merge(self):
        out = self.f.judge()
        self.assertEqual(out["problems"], [])
        self.assertEqual((out["passed"], out["decision"], out["mode"]), (True, "allow", "block"))
        self.assertEqual(out["touched_areas"], ["invoices"])

    def test_a_pull_request_touching_only_exempt_files_has_nothing_to_verify(self):
        self.f.files = [{"filename": "docs/readme.md"}]
        self.f.comments = []
        out = self.f.judge()
        self.assertEqual((out["passed"], out["touched_areas"]), (True, []))

    def test_unmeasured_egress_is_its_own_refusal_and_never_clean(self):
        self.f.receipt(RID, HEAD, egress={"verdict": "unmeasured", "why": "no egress monitor exists"})
        out = self.f.judge()
        self.assertEqual((kinds(out), out["decision"]), (["egress-unmeasured"], "refuse"))
        self.assertIn("unmeasured", out["text"])

    def test_egress_that_is_not_clean(self):
        self.f.receipt(RID, HEAD, egress={"verdict": "dirty", "why": "reached api.stripe.com"})
        self.assertEqual(kinds(self.f.judge()), ["egress-not-clean"])

    # -- the method a run's egress was judged by (claude-config#5393) --

    def judged(self, **egress):
        self.f.receipt(RID, HEAD, egress=egress)
        return self.f.judge()

    def test_a_receipt_that_names_no_method_is_read_as_one_that_measured(self):
        # A receipt from before a run recorded its method. Each verdict reads as it always did, in
        # the words a receipt that says it measured gets.
        self.assertEqual(kinds(self.judged(verdict="clean", why="nothing was reached")), [])
        for verdict, kind in (("unmeasured", "egress-unmeasured"), ("not-clean", "egress-not-clean")):
            old = self.judged(verdict=verdict, why="said")
            named = self.judged(verdict=verdict, why="said", method="measure")
            self.assertEqual((kinds(old), kinds(named)), ([kind], [kind]))
            self.assertEqual([p["message"] for p in old["problems"]], [p["message"] for p in named["problems"]])
        self.assertIn("where the egress monitor can measure the whole run",
                      self.judged(verdict="unmeasured", why="said")["text"])

    def test_a_clean_receipt_of_either_method_passes(self):
        for method in ("measure", "refuse"):
            out = self.judged(verdict="clean", why="said", method=method)
            self.assertEqual((kinds(out), out["passed"]), ([], True), method)

    def test_an_unmeasured_receipt_of_the_method_that_refuses_is_refused_in_that_methods_words(self):
        out = self.judged(verdict="unmeasured", why="the canary was let through", method="refuse")
        self.assertEqual((kinds(out), out["decision"]), (["egress-unmeasured"], "refuse"))
        said = [p["message"] for p in out["problems"]][0]
        self.assertIn("the canary was let through", said)
        self.assertIn("refuse", said)
        self.assertNotIn("can measure the whole run", said)

    def test_a_receipt_of_the_method_that_refuses_with_any_other_verdict_is_not_clean(self):
        self.assertEqual(kinds(self.judged(verdict="not-clean", why="said", method="refuse")), ["egress-not-clean"])

    def test_a_receipt_naming_a_method_that_is_no_method_reads_unmeasured_whatever_its_verdict(self):
        for unknown in ("block", "Refuse", "", None, 7, ["refuse"]):
            for verdict in ("clean", "unmeasured", "not-clean"):
                out = self.judged(verdict=verdict, why="said", method=unknown)
                self.assertEqual((kinds(out), out["decision"]), (["egress-unmeasured"], "refuse"), (unknown, verdict))
                self.assertIn("egress method", out["text"])
                self.assertIn(json.dumps(unknown), out["text"])

    def test_no_stamp_command_is_its_own_message(self):
        self.f.receipt(RID, HEAD, build_stamp=None, build_stamp_source="none")
        out = self.f.judge()
        self.assertEqual(kinds(out), ["stamp-missing"])
        self.assertIn("stamp command", out["text"])

    def test_a_stamp_command_that_failed(self):
        self.f.receipt(RID, HEAD, build_stamp=None, build_stamp_source="stamp-failed")
        self.assertEqual(kinds(self.f.judge()), ["stamp-failed"])

    def test_a_stamp_from_another_commit(self):
        self.f.receipt(RID, HEAD, build_stamp=OLD)
        self.assertEqual(kinds(self.f.judge()), ["stamp-mismatch"])

    def test_receipt_missing(self):
        self.f.comments = [comment(record(rid="20261022T230000Z-1111111-ffffff"))]
        self.assertEqual(kinds(self.f.judge()), ["receipt-missing"])

    def test_receipt_from_another_machine(self):
        self.f.comments = [comment(record(machine="Some-Other-Mac"))]
        out = self.f.judge()
        self.assertEqual(kinds(out), ["receipt-other-machine"])
        self.assertIn("Some-Other-Mac", out["text"])

    def test_receipt_unreadable(self):
        write(os.path.join(self.f.kept(), "receipt.json"), "{not json")
        self.assertEqual(kinds(self.f.judge()), ["receipt-unreadable"])

    def test_a_verdict_the_served_app_wrote_beside_the_run_is_refused_and_never_gone_by(self):
        # The run's own record says its egress was not clean. The receipt beside the run, which the
        # app it served can write, says it was (claude-config#5370).
        self.f.receipt(RID, HEAD, egress={"verdict": "dirty", "why": "reached api.stripe.com"})
        self.f.beside(egress={"verdict": "clean", "why": "the monitor saw no outside host"})
        out = self.f.judge()
        self.assertEqual((kinds(out), out["decision"], out["passed"]), (["receipt-disagrees"], "refuse", False))
        for needle in ("the receipt beside run %s is not the run's own record" % RID, "it disagrees on egress",
                       "Start a new run"):
            self.assertIn(needle, out["text"])

    def test_whatever_the_receipt_beside_the_run_is_rewritten_to_say_it_is_refused(self):
        faults = {"stopped_at": (None, "2026-10-22T23:10:00Z"), "build_stamp": (OLD, HEAD),
                  "areas": (["clients"], ["invoices"]), "head_sha": (OLD, HEAD), "checkout_sha": (OLD, HEAD)}
        for key, (own, said) in faults.items():
            with self.subTest(rewritten=key):
                self.f.receipt(RID, HEAD, **{key: own})
                self.f.beside(**{key: said})
                out = self.f.judge()
                self.assertEqual((kinds(out), out["decision"]), (["receipt-disagrees"], "refuse"))
                self.assertIn("it disagrees on %s" % key, out["text"])

    def test_a_receipt_the_runner_found_rewritten_while_the_run_was_live_is_refused(self):
        self.f.receipt(RID, HEAD, receipt_refused=[{"at": "2026-10-22T23:05:00Z", "how": "it disagrees on egress"}])
        out = self.f.judge()
        self.assertEqual((kinds(out), out["decision"]), (["receipt-disagrees"], "refuse"))
        self.assertIn("it disagrees on egress (found at 2026-10-22T23:05:00Z)", out["text"])

    def test_a_receipt_taken_away_from_beside_its_run_is_refused_as_one_that_disagrees(self):
        os.remove(os.path.join(self.f.home, "receipts", RID, "receipt.json"))
        out = self.f.judge()
        self.assertEqual(kinds(out), ["receipt-disagrees"])
        self.assertIn("it is gone", out["text"])

    def test_a_run_that_keeps_no_record_of_its_own_is_refused_by_name(self):
        # What a runner from before the run's own folder leaves: a receipt beside the run and nothing kept.
        self.f.render_all = False
        shutil.rmtree(self.f.kept())
        write(os.path.join(self.f.home, "receipts", RID, "rendered.jsonl"), json.dumps(
            {"schema": v.RENDERED_SCHEMA, "area": "invoices", "digest": v.record_digest(record())}) + "\n")
        out = self.f.judge()
        self.assertEqual((kinds(out), out["decision"]), (["run-not-kept"], "refuse"))
        for needle in ("run %s keeps no record of its own" % RID, "from before", "Start a new run"):
            self.assertIn(needle, out["text"])

    def test_a_drive_call_logged_only_beside_the_run_is_no_drive_call(self):
        os.remove(os.path.join(self.f.kept(), "drives.jsonl"))
        write(os.path.join(self.f.home, "receipts", RID, "drives.jsonl"), json.dumps({"area": "invoices", "exit": 0}) + "\n")
        self.assertEqual(kinds(self.f.judge()), ["no-drive"])

    def test_a_fingerprint_left_beside_the_run_passes_no_record(self):
        self.f.render_all = False
        write(os.path.join(self.f.home, "receipts", RID, "rendered.jsonl"), json.dumps(
            {"schema": v.RENDERED_SCHEMA, "area": "invoices", "digest": v.record_digest(record())}) + "\n")
        out = self.f.judge()
        self.assertEqual(kinds(out), ["record-not-rendered"])
        self.assertIn("in the run's own folder", out["text"])

    def test_receipt_not_stopped(self):
        self.f.receipt(RID, HEAD, stopped_at=None)
        self.assertEqual(kinds(self.f.judge()), ["receipt-not-stopped"])

    def test_receipt_about_another_head(self):
        self.f.receipt(RID, HEAD, head_sha=OLD, checkout_sha=OLD, build_stamp=HEAD)
        self.assertEqual(kinds(self.f.judge()), ["receipt-mismatch"])

    def test_no_drive_call_covering_the_area(self):
        self.f.receipt(RID, HEAD, drives=({"area": "invoices", "exit": 1}, {"area": "clients", "exit": 0}))
        self.assertEqual(kinds(self.f.judge()), ["no-drive"])

    def test_an_untouched_rendered_record_passes(self):
        self.f.render_all = False
        self.f.rendered(record())
        self.assertEqual(self.f.judge()["problems"], [])

    def test_a_failing_result_edited_to_pass_after_render_is_refused(self):
        self.f.render_all = False
        self.f.rendered(record(fail=("C2",)))
        out = self.f.judge()
        self.assertEqual((kinds(out), out["decision"]), (["record-edited"], "refuse"))
        self.assertIn(RID, out["text"])

    def test_a_note_rewritten_after_render_is_refused(self):
        self.f.render_all = False
        rendered = record()
        self.f.rendered(rendered)
        edited = record()
        edited["checks"][0]["note"] = "rewritten by hand"
        self.f.comments = [comment(edited)]
        self.assertEqual(kinds(self.f.judge()), ["record-edited"])

    def test_a_record_render_never_wrote_is_its_own_refusal(self):
        self.f.render_all = False
        out = self.f.judge()
        self.assertEqual(kinds(out), ["record-not-rendered"])
        self.assertIn("record render", out["text"])

    def test_a_record_rendered_twice_passes_as_either(self):
        self.f.render_all = False
        self.f.rendered(record(fail=("C1",)), record())
        self.assertEqual(self.f.judge()["problems"], [])

    def test_an_unreadable_rendered_log_is_said_not_read_as_unrendered(self):
        self.f.render_all = False
        write(os.path.join(self.f.kept(), "rendered.jsonl"), "{not json\n")
        out = self.f.judge()
        self.assertEqual(kinds(out), ["receipt-unreadable"])
        self.assertIn("rendered", out["text"])

    def test_no_record(self):
        self.f.comments = ["Looks good to me"]
        out = self.f.judge()
        self.assertEqual(kinds(out), ["no-record"])
        self.assertIn(HEAD[:7], out["text"])

    def test_failing_record_names_what_failed(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        out = self.f.judge()
        self.assertEqual(kinds(out), ["failing-record"])
        self.assertIn("C2", out["text"])

    def test_a_failing_done_when_item_is_a_failing_record(self):
        self.f.comments = [comment(record(done=(("D1", "The list loads in under a second", "fail"),)))]
        self.assertEqual(kinds(self.f.judge()), ["failing-record"])

    def test_the_newest_record_wins_over_an_older_pass(self):
        self.f.comments = [comment(record()), comment(record(fail=("C1",)))]
        self.assertEqual(kinds(self.f.judge()), ["failing-record"])

    def test_a_malformed_newest_block_reads_as_broken_not_absent(self):
        self.f.comments = [comment(record()), comment(raw='{"schema": "verification-run/1", "area": "invoices"}')]
        self.assertEqual(kinds(self.f.judge()), ["malformed-record"])

    def test_a_block_that_is_not_json_counts_against_every_touched_area(self):
        self.f.comments = [comment(record()), comment(raw="{oops")]
        self.assertEqual(kinds(self.f.judge()), ["malformed-record"])

    def test_a_record_run_against_a_guide_the_pull_request_changed(self):
        changed = [("C1", "The list shows every invoice."), CHECKS[1], CHECKS[2]]
        self.f.comments = [comment(record(checks=changed))]
        self.assertEqual(kinds(self.f.judge()), ["record-not-base-guide"])

    def test_a_record_missing_a_base_check(self):
        self.f.comments = [comment(record(checks=CHECKS[:2] + [("C4", "Something else.")]))]
        self.assertEqual(kinds(self.f.judge()), ["record-not-base-guide"])

    def test_done_when_items_changed_since_the_run(self):
        self.f.view["body"] = BODY + "- [ ] Totals are rounded to cents\n"
        self.assertEqual(kinds(self.f.judge()), ["done-when-changed"])

    def test_an_older_record_whose_later_patch_leaves_the_area_alone_counts(self):
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)
        self.f.files = [{"filename": "src/invoices/list.ts"}, {"filename": "docs/notes.md"}]
        self.f.view["changedFiles"] = 2
        self.f.compares = {OLD: {"status": "ahead", "files": [{"filename": "docs/notes.md"}]}}
        out = self.f.judge()
        self.assertEqual(out["problems"], [])
        self.assertTrue(out["passed"])

    def test_an_older_record_whose_later_patch_touches_the_area_is_stale(self):
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)
        self.f.compares = {OLD: {"status": "ahead", "files": [{"filename": "src/invoices/list.ts"}]}}
        out = self.f.judge()
        self.assertEqual(kinds(out), ["stale-record"])
        self.assertIn("src/invoices/list.ts", out["text"])

    def test_a_base_change_merged_into_the_branch_is_not_the_pull_requests_own_patch(self):
        # main changed an invoices file and the branch was updated: the compare shows it, the pull
        # request's own files do not, so the run still describes this pull request's change. The
        # compare names the merge that brought it in, as GitHub's does, and the pull request's patch
        # at the record does not name the file: with no merge listed, a file the head's list does
        # not name is one the pull request's own commits changed and dropped (#3838, class Dropped).
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)
        self.f.compares = {OLD: {"status": "ahead", "total_commits": 2, "files": [{"filename": "src/invoices/other.ts"}],
                                 "commits": [{"sha": "5" * 40, "parents": [{"sha": "4" * 40}]},
                                             {"sha": HEAD, "parents": [{"sha": OLD}, {"sha": "5" * 40}]}]}}
        self.f.diffs = {(BASE, OLD): {"status": "diverged", "merge_base_commit": {"sha": "4" * 40},
                                      "files": [{"filename": "src/invoices/list.ts", "status": "modified"}]}}
        self.assertTrue(self.f.judge()["passed"])

    def test_an_older_record_not_in_the_branch_history_is_stale(self):
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)
        self.f.compares = {OLD: {"status": "diverged", "files": []}}
        out = self.f.judge()
        self.assertEqual(kinds(out), ["stale-record"])
        self.assertIn("rebased", out["text"])

    def test_a_compare_too_large_to_list_is_stale(self):
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)
        self.f.compares = {OLD: {"status": "ahead", "files": [{"filename": "x%d" % i} for i in range(300)]}}
        self.assertEqual(kinds(self.f.judge()), ["stale-record"])

    def test_a_record_at_the_head_is_preferred_to_a_newer_one_at_an_older_commit(self):
        self.f.comments = [comment(record()), comment(record(sha=OLD, rid=RID_OLD, fail=("C1",)))]
        self.assertTrue(self.f.judge()["passed"])

    def test_an_unowned_file(self):
        self.f.files.append({"filename": "src/billing/new.ts"})
        self.f.view["changedFiles"] = 2
        out = self.f.judge()
        self.assertEqual(kinds(out), ["unowned-file"])
        self.assertIn("src/billing/new.ts", out["text"])

    def test_a_renamed_away_file_still_lands_in_a_bucket(self):
        self.f.files = [{"filename": "src/invoices/list.ts", "previous_filename": "src/billing/list.ts"}]
        self.assertEqual(kinds(self.f.judge()), ["unowned-file"])

    def test_an_ambiguous_file(self):
        self.f.areas["areas"][1]["owns"] = ["src/**"]
        self.assertEqual(kinds(self.f.judge()), ["ambiguous-file"])

    def test_more_changed_files_than_github_listed(self):
        self.f.view["changedFiles"] = 4000
        self.assertEqual(kinds(self.f.judge()), ["files-incomplete"])

    def test_github_unreadable_for_the_files(self):
        self.f.save(skip=("files",))
        write(os.path.join(self.f.dir, "files.err"), "the pull request's changed files: TLS handshake timeout")
        out = mc.verdict(self.f.dir, home=self.f.home)
        self.assertEqual(kinds(out), ["github-unreadable"])
        self.assertIn("TLS handshake timeout", out["text"])

    def test_github_unreadable_for_the_comments(self):
        self.f.save(skip=("comments",))
        write(os.path.join(self.f.dir, "comments.err"), "the comments: the hook's read budget ran out")
        self.assertEqual(kinds(mc.verdict(self.f.dir, home=self.f.home)), ["github-unreadable"])

    def test_a_guide_missing_on_the_base_branch(self):
        self.f.guides["invoices"] = None
        self.assertEqual(kinds(self.f.judge()), ["base-guide-missing"])

    def test_a_malformed_guide_on_the_base_branch(self):
        self.f.guides["invoices"] = "# Nothing here\n"
        self.assertEqual(kinds(self.f.judge()), ["base-guide-invalid"])

    def test_base_areas_json_malformed_refuses_with_no_mode(self):
        self.f.areas["mode"] = "sometimes"
        out = self.f.judge()
        self.assertEqual((kinds(out), out["mode"], out["decision"]), (["base-areas-invalid"], None, "refuse"))

    def test_an_unpinned_merge(self):
        self.f.pin = "required "
        self.assertEqual(kinds(self.f.judge()), ["merge-unpinned"])

    def test_a_merge_pinned_to_another_commit(self):
        self.f.pin = "required " + OLD
        self.assertEqual(kinds(self.f.judge()), ["merge-pinned-elsewhere"])

    def test_a_wrapper_route_pins_for_itself(self):
        self.f.pin = "not-required"
        self.assertTrue(self.f.judge()["passed"])

    def test_it_asks_for_the_guides_and_compares_it_needs_first(self):
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.guides = {}
        self.f.save()
        out = mc.verdict(self.f.dir, home=self.f.home)
        self.assertEqual(out["need"], {"guides": [{"area": "invoices", "path": ".claude/verification/guides/invoices.md"}],
                                       "compares": [OLD], "diffs": [], "modes": None, "listings": [], "repo": False})

    def test_a_need_left_unanswered_on_the_final_call_is_unreadable_not_a_crash(self):
        self.f.guides = {}
        self.f.save()
        out = mc.verdict(self.f.dir, home=self.f.home, final=True)
        self.assertEqual(kinds(out), ["github-unreadable"])


MODEL_GUIDE = """# Sync retries model check guide

## Rules
- [R1] An update sent to the billing system is applied there once, however slow its reply.
  - Good outcome: An update sent to the billing system is applied there.
  - Approved by Dan: 2026-11-22

## Not covered
Two people editing one record at once.

## Model
models/SyncRetry.tla, written from src/sync/send.ts.

## Last checked
- Commit: never
- Result: not run yet.

## Checks
- [C1] Each rule holds in the model of the code at this commit.
- [C2] Each rule's good outcome can happen in the model.
- [C3] Every step of the model names the code it was written from.

## Known traps
None yet.
"""
MODEL_CHECKS = [("C1", "Each rule holds in the model of the code at this commit."),
                ("C2", "Each rule's good outcome can happen in the model."),
                ("C3", "Every step of the model names the code it was written from.")]
# The model check guide's three checks under a by hand guide's sections: the guide as a pull
# request leaves it when it rewrites its kind.
REWRITTEN = """# Sync retries verification guide

## Roles
Nobody.

## Reach
Nothing to open.

## State setup
None.

## Checks
- [C1] Each rule holds in the model of the code at this commit.
- [C2] Each rule's good outcome can happen in the model.
- [C3] Every step of the model names the code it was written from.

## Known traps
None yet.
"""


class ModelCheckArea(unittest.TestCase):
    """An area whose guide on the base branch is a model check guide (#3471) is verified by no run
    record: a served run checks no model. The base branch's guide decides the kind, so a pull
    request that rewrites the guide cannot choose how its own area is judged."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def served_run(self, receipt_guide, checks):
        """Post the comment the real record render writes for a served run whose receipt holds
        `receipt_guide`, the pull request head's copy of the guide."""
        self.f.render_all = False
        write(os.path.join(self.f.kept(), "guide.invoices.md"), receipt_guide)
        transcripts = os.path.join(self.tmp.name, "projects")
        nonce = v.new_nonce()
        write(os.path.join(transcripts, "p/s/subagents/agent-a9f9.jsonl"),
              json.dumps({"parentUuid": None, "agentId": "a9f9", "type": "user",
                          "message": {"role": "user", "content": "brief " + nonce}}) + "\n")
        draft = {"receipt_id": RID, "nonce": nonce, "areas": [{
            "area": "invoices", "checks": [{"id": c, "result": "pass", "note": "seen"} for c, _ in checks],
            "done_when": [{"id": "D1", "result": "pass", "note": "seen"}], "screenshots": [], "guide_edits": []}]}
        self.f.comments = [v.render_comment(draft, home=self.f.home, transcripts=transcripts, pr_body=BODY)]

    def test_a_served_run_of_the_guide_rewritten_as_by_hand_does_not_pass_it(self):
        self.f.guides["invoices"] = MODEL_GUIDE
        self.served_run(REWRITTEN, MODEL_CHECKS)
        out = self.f.judge(final=True)
        self.assertEqual((kinds(out), out["passed"], out["decision"], out["mode"]),
                         (["model-check-area"], False, "refuse", "block"))

    def test_any_record_carrying_its_three_checks_is_refused_the_same(self):
        self.f.guides["invoices"] = MODEL_GUIDE
        self.f.comments = [comment(record(checks=MODEL_CHECKS))]
        out = self.f.judge(final=True)
        self.assertEqual((kinds(out), out["decision"]), (["model-check-area"], "refuse"))

    def test_with_no_record_it_is_not_told_to_do_a_served_run(self):
        self.f.guides["invoices"] = MODEL_GUIDE
        self.f.comments = []
        out = self.f.judge(final=True)
        self.assertEqual((kinds(out), out["decision"]), (["model-check-area"], "refuse"))
        said = out["problems"][0]["message"]
        self.assertNotIn("RUN procedure", said)
        for phrase in ("is a model check guide", "A served run checks no model", "Last checked",
                       "Model check guides", "the guide on main at 3333333 is the one that judges"):
            self.assertIn(phrase, said)

    def test_an_older_record_for_it_asks_github_for_nothing(self):
        self.f.guides["invoices"] = MODEL_GUIDE
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD, checks=MODEL_CHECKS))]
        out = self.f.judge()
        self.assertNotIn("need", out)
        self.assertEqual(kinds(out), ["model-check-area"])

    def test_warn_mode_allows_it_and_lists_it_as_unverified(self):
        self.f.areas = areas_doc(mode="warn")
        self.f.guides["invoices"] = MODEL_GUIDE
        self.served_run(REWRITTEN, MODEL_CHECKS)
        out = self.f.judge(final=True)
        self.assertEqual((kinds(out), out["passed"], out["decision"]), (["model-check-area"], False, "allow"))
        self.assertIn("would be refused in block mode", out["text"])
        self.assertEqual(v.tally_read(SLUG, home=self.f.home)[7]["kinds"], ["model-check-area"])

    def test_a_guide_whose_kind_cannot_be_told_is_refused_whatever_its_record_says(self):
        """A reader from before model check guides existed, held beside this file by the sync: it
        has only the older name, and what that returns carries no kind."""
        parse, either = v.parse_guide, v.parse_guide_of_either_kind

        def no_kind(text):
            g = parse(text)
            g.pop("kind")
            return g
        v.parse_guide = no_kind
        del v.parse_guide_of_either_kind
        try:
            out = self.f.judge(final=True)
        finally:
            v.parse_guide, v.parse_guide_of_either_kind = parse, either
        self.assertEqual((kinds(out), out["decision"]), (["base-guide-kind-unknown"], "refuse"))
        self.assertIn("run the config sync and try again", out["problems"][0]["message"])

    def test_a_merge_check_from_before_model_check_guides_refuses_one_as_it_always_did(self):
        """The other half of that pair: a merge check that asks by the older name and judges what
        it is handed by a run record. Beside this reader it is still refused a model check guide,
        whatever record the pull request carries."""
        self.f.guides["invoices"] = MODEL_GUIDE
        self.f.comments = [comment(record(checks=MODEL_CHECKS))]
        either = v.parse_guide_of_either_kind
        del v.parse_guide_of_either_kind
        try:
            out = self.f.judge(final=True)
        finally:
            v.parse_guide_of_either_kind = either
        self.assertEqual((kinds(out), out["passed"], out["decision"]), (["base-guide-invalid"], False, "refuse"))
        self.assertIn("run the config sync", out["problems"][0]["message"])

    def test_a_by_hand_area_still_passes_on_a_served_runs_record(self):
        self.served_run(GUIDE, CHECKS)
        out = self.f.judge(final=True)
        self.assertEqual((out["problems"], out["passed"], out["decision"], out["mode"]), ([], True, "allow", "block"))

    def test_a_by_hand_guide_on_the_base_is_still_judged_by_its_record(self):
        self.f.comments = []
        self.assertEqual(kinds(self.f.judge(final=True)), ["no-record"])

    def test_a_model_check_area_does_not_hide_a_by_hand_area_beside_it(self):
        self.f.files.append({"filename": "src/clients/list.ts", "status": "modified"})
        self.f.view["changedFiles"] = 2
        self.f.guides["clients"] = MODEL_GUIDE
        out = self.f.judge(final=True)
        self.assertEqual([(p["kind"], p["area"]) for p in out["problems"]], [("model-check-area", "clients")])

    def test_a_by_hand_area_after_a_model_check_area_is_still_judged(self):
        """The model check area is skipped, not the rest of the pull request: the by hand area
        that comes after it still needs a record of its own, and is told so."""
        self.f.files.append({"filename": "src/clients/list.ts", "status": "modified"})
        self.f.view["changedFiles"] = 2
        self.f.guides["invoices"] = MODEL_GUIDE
        out = self.f.judge(final=True)
        self.assertEqual(sorted((p["kind"], p["area"]) for p in out["problems"]),
                         [("model-check-area", "invoices"), ("no-record", "clients")])


PATH = "src/invoices/list.ts"
MB_THEN = "4444444444444444444444444444444444444444"   # where the branch left main, as of the record
MB_NOW = "5555555555555555555555555555555555555555"    # the commit of main the branch merged since
# A file's mode as GitHub's GraphQL API gives it, a number: measured 33188 and 33261 either side of
# commit 3e651bc2ba of this repository, which only made payload/hooks/announce_label_gate.py executable.
PLAIN, EXEC, LINK = 0o100644, 0o100755, 0o120000
RETRY = "Try the merge again, or run this area again at %s" % HEAD[:7]


def rows(n=40):
    return ["const row%d = %d;" % (i, i) for i in range(1, n + 1)]


def edit(src, *ops):
    """`src` with each (line, how many to remove, lines to put there) applied, lines counted in src."""
    out = list(src)
    for at, remove, add in sorted(ops, reverse=True):
        out[at - 1:at - 1 + remove] = add
    return out


def patch(old, new):
    """The patch text GitHub gives for one file: a unified diff's hunks, three lines of context."""
    return "\n".join(list(difflib.unified_diff(old, new, lineterm="", n=3))[2:])


def file_entry(path, old, new):
    """GitHub's entry for one modified file in a compare or a pull request's files."""
    text = patch(old, new)
    marks = [line[0] for line in text.split("\n")]
    return {"filename": path, "status": "modified", "additions": marks.count("+"), "deletions": marks.count("-"),
            "patch": text}


# The pull request's own change to the file, and what main did to it meanwhile, both in the lines of
# the file as the branch first found it. Main's two added lines move the pull request's hunks down.
OWN = ((20, 1, ["const row20 = 2000;"]), (31, 0, ["const extra = 1;"]))
MAINS = ((6, 0, ["import a;", "import b;"]), (38, 1, ["const row38 = 3800;"]))


def merge_of_main(f, files, since=OLD, head=HEAD):
    """GitHub's answers about a merge of main into the branch between the commit `since` (a record's,
    or the one the pictures were taken at) and `head`. Each of `files` is (path, then, at_record, now,
    at_head): the file as main held it at `since` and holds it at the head's merge base, and as the
    branch held it at `since` and holds it at the head. Every list and patch is derived from those
    four versions, so none is written to suit the rule under test (L48)."""
    def entries(pick):
        return [file_entry(p, *pick(t, r, n, h))
                for p, t, r, n, h in files if pick(t, r, n, h)[0] != pick(t, r, n, h)[1]]
    f.files = entries(lambda t, r, n, h: (n, h))
    f.view["changedFiles"] = len(f.files)
    f.compares = {since: {
        "status": "ahead", "total_commits": 2,
        "commits": [{"sha": MB_NOW, "parents": [{"sha": MB_THEN}]},
                    {"sha": head, "parents": [{"sha": since}, {"sha": MB_NOW}]}],
        "files": entries(lambda t, r, n, h: (r, h))}}
    f.diffs = {
        (BASE, since): {"status": "diverged", "merge_base_commit": {"sha": MB_THEN},
                        "files": entries(lambda t, r, n, h: (t, r))},
        (BASE, head): {"status": "ahead", "merge_base_commit": {"sha": MB_NOW},
                       "files": entries(lambda t, r, n, h: (n, h))},
        (MB_THEN, MB_NOW): {"status": "ahead", "merge_base_commit": {"sha": MB_THEN},
                            "files": entries(lambda t, r, n, h: (t, n))},
    }
    # Every file an ordinary one whose mode nobody changed, unless a test says otherwise.
    f.modes = {(c, p): PLAIN for c in (MB_THEN, since, MB_NOW, head) for p, *_ in files}


def own_commits_only(f, since=OLD, head=HEAD):
    """The commits between `since` and `head` are the pull request's own, with no merge among them,
    so GitHub is asked nothing more about them."""
    f.compares[since]["commits"] = [{"sha": "a" * 40, "parents": [{"sha": since}]},
                                    {"sha": head, "parents": [{"sha": "a" * 40}]}]
    f.diffs, f.modes = {}, None


class OlderRecord:
    """A record made at an older commit than the head: its fixture, and how its verdict is read."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)

    def tearDown(self):
        self.tmp.cleanup()

    def merged(self, then, at_record, now, at_head, path=PATH, more=()):
        """One file as main held it at the record (`then`) and holds it at the head's merge base
        (`now`), and as the branch held it at the record and holds it at the head. `more` is further
        (path, then, at_record, now, at_head) files."""
        merge_of_main(self.f, [(path, then, at_record, now, at_head)] + list(more))

    def clean_merge(self):
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS))

    def modes(self, then, at_record, now, at_head, path=PATH):
        """The file's mode on main at the record and on the branch at the record, then on main at
        the head's merge base and on the branch at the head."""
        self.f.modes.update({(MB_THEN, path): then, (OLD, path): at_record, (MB_NOW, path): now, (HEAD, path): at_head})

    def unreadable(self, out, *says):
        self.assertEqual(kinds(out), ["github-unreadable"])
        self.assertEqual((out["passed"], out["decision"]), (False, "refuse"))
        for needle in says + (RETRY,):
            self.assertIn(needle, out["text"])

    def stale(self, out, *says):
        self.assertEqual(kinds(out), ["stale-record"])
        self.assertEqual((out["passed"], out["decision"]), (False, "refuse"))
        for needle in says:
            self.assertIn(needle, out["text"])

    def untold(self, out, *says):
        """Stale because whose change it was could not be told, which is never said as a change the
        pull request made (L11)."""
        self.stale(out, "whether this pull request changed %s in this area since then could not be told" % PATH,
                   "Run it again there", *says)
        self.assertNotIn("since then this pull request changed", out["text"])


class MainMerged(OlderRecord, unittest.TestCase):
    """A record made before main was merged into the branch (claude-config#3574).

    Shape of the first measured case: the record's commit, then a merge of main, and main changed a
    file the pull request also changes. Each fixture is the four versions of that file (main and the
    branch, at the record and at the head), with every patch derived from them, so no patch here is
    written to suit the rule under test (L48).
    """

    # -- the record still describes the head -------------------------------------------------

    def test_a_merge_of_main_that_changed_a_file_the_pull_request_also_changes_leaves_the_record_standing(self):
        self.clean_merge()
        # The premise: main moved the pull request's hunks, so the two patches are not the same text.
        self.assertNotEqual(self.f.diffs[(BASE, OLD)]["files"][0]["patch"], self.f.files[0]["patch"])
        out = self.f.judge(final=True)
        self.assertEqual(out["problems"], [])
        self.assertEqual((out["passed"], out["decision"]), (True, "allow"))

    def test_main_changing_the_file_below_every_hunk_leaves_the_record_standing(self):
        mains = ((38, 1, ["const row38 = 3800;"]),)
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *mains), edit(rows(), *OWN, *mains))
        self.assertEqual(self.f.diffs[(BASE, OLD)]["files"][0]["patch"], self.f.files[0]["patch"])
        self.assertTrue(self.f.judge(final=True)["passed"])

    def test_the_branch_level_with_the_base_is_judged_the_same(self):
        # merge-when-ready.sh brings the branch level with the base, so the head's merge base is the
        # base commit itself.
        self.clean_merge()
        self.f.diffs[(BASE, HEAD)]["merge_base_commit"]["sha"] = BASE
        self.f.diffs[(MB_THEN, BASE)] = self.f.diffs.pop((MB_THEN, MB_NOW))
        self.f.modes[(BASE, PATH)] = PLAIN
        self.assertTrue(self.f.judge(final=True)["passed"])

    def test_a_mode_only_main_changed_leaves_the_record_standing(self):
        # Main made the file executable and changed its text elsewhere: both are main's change.
        self.clean_merge()
        self.modes(PLAIN, PLAIN, EXEC, EXEC)
        out = self.f.judge(final=True)
        self.assertEqual(out["problems"], [])
        self.assertEqual((out["passed"], out["decision"]), (True, "allow"))

    def test_a_mode_the_pull_request_changed_before_the_run_leaves_the_record_standing(self):
        # The run saw the pull request's change of mode, and it is the same change at the head.
        self.clean_merge()
        self.modes(PLAIN, EXEC, PLAIN, EXEC)
        self.assertTrue(self.f.judge(final=True)["passed"])

    # -- the record is still stale: every one of these the old rule refused too --------------

    def test_the_pull_requests_own_commits_since_the_record_are_stale_and_ask_github_nothing_more(self):
        # Shape of the measured control: commits of the pull request's own since the record, no merge.
        then = edit(rows(), *OWN)
        now = edit(rows(), (20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), then, rows(), now)
        self.f.compares[OLD]["commits"] = [{"sha": "a" * 40, "parents": [{"sha": OLD}]},
                                           {"sha": HEAD, "parents": [{"sha": "a" * 40}]}]
        self.f.diffs = {}
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out, "since then this pull request changed " + PATH)

    def test_the_pull_requests_own_patch_changed_as_well_as_the_merge_is_stale(self):
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS))
        self.stale(self.f.judge(final=True), PATH, "patch to it differs")

    def test_a_hunk_the_pull_request_added_since_the_record_is_stale(self):
        own_now = OWN + ((12, 1, ["const row12 = 1200;"]),)
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS))
        self.stale(self.f.judge(final=True), "patch to it differs")

    def test_a_conflict_resolved_by_changing_the_pull_requests_own_lines_is_stale(self):
        # Main changed the very line the pull request changes, and the merge's resolution wrote a
        # third line: the pull request's own lines at the head are not the ones the run saw.
        mains = MAINS + ((20, 1, ["const row20 = 20000;"]),)
        at_head = edit(rows(), (20, 1, ["const row20 = 2500;"]), OWN[1], *MAINS)
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *mains), at_head)
        self.stale(self.f.judge(final=True), "patch to it differs")

    def test_a_conflict_resolved_by_keeping_the_pull_requests_line_is_still_stale(self):
        # The same conflict resolved in the pull request's favour: its line is the same text, but it
        # now replaces a different line of main than the run saw it replace.
        mains = MAINS + ((20, 1, ["const row20 = 20000;"]),)
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *mains), edit(rows(), *OWN, *MAINS))
        self.stale(self.f.judge(final=True), "patch to it differs")

    def test_a_hunk_moved_onto_identical_lines_elsewhere_is_stale(self):
        # The nearest case to a clean merge that must still be refused. Main dropped two lines from
        # the top, and the merge put the pull request's added line two rows further down, among
        # identical rows: its patch is the SAME TEXT, line numbers included, at the record and at
        # the head. Only main's own change says where the line should have landed.
        then = ["// one", "// two"] + ["row();"] * 8
        now = ["row();"] * 8
        self.merged(then, edit(then, (6, 0, ["extra();"])), now, edit(now, (6, 0, ["extra();"])))
        self.assertEqual(self.f.diffs[(BASE, OLD)]["files"][0]["patch"], self.f.files[0]["patch"])
        self.stale(self.f.judge(final=True), "since then this pull request changed " + PATH, "in a different place",
                   "puts its hunk at line 1 of the file, and it is at line 3")

    def test_main_changing_a_line_the_pull_requests_hunk_rests_on_is_stale(self):
        # Kept refused on purpose: main changed a line right beside the pull request's, so the
        # pull request's lines no longer sit in the surroundings the run saw.
        mains = MAINS + ((19, 1, ["const row19 = 1900;"]),)
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *mains), edit(rows(), *OWN, *mains))
        self.stale(self.f.judge(final=True), "patch to it differs")

    def test_a_file_main_did_not_change_is_the_pull_requests_own_change(self):
        other = "src/invoices/total.ts"
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS),
                    more=[(other, rows(9), edit(rows(9), (4, 1, ["const total = 1;"])),
                           rows(9), edit(rows(9), (4, 1, ["const total = 2;"])))])
        out = self.f.judge(final=True)
        self.stale(out, "this pull request changed " + other, "no change to it by the base branch")
        self.assertNotIn("changed " + PATH, out["text"])

    def test_a_merge_that_took_in_nothing_from_the_base_is_stale(self):
        # A merge commit since the record, but of some other branch: the merge base did not move.
        self.clean_merge()
        self.f.diffs[(BASE, HEAD)]["merge_base_commit"]["sha"] = MB_THEN
        del self.f.diffs[(MB_THEN, MB_NOW)]
        # What was measured is that the two merge bases are one commit, and no more is said than that.
        self.untold(self.f.judge(), "from the same commit of main (%s) at the record and at the head" % MB_THEN[:7])

    def test_merge_bases_github_does_not_place_one_after_the_other_are_stale(self):
        self.clean_merge()
        self.f.diffs[(MB_THEN, MB_NOW)]["status"] = "diverged"
        self.untold(self.f.judge(final=True), "is not a later commit than", "diverged")

    def test_a_file_with_no_patch_text_is_stale(self):
        # GitHub gives no patch for a binary file or a very large one.
        for side in ((BASE, OLD), (BASE, HEAD), (MB_THEN, MB_NOW)):
            with self.subTest(side=side):
                self.clean_merge()
                del self.f.diffs[side]["files"][0]["patch"]
                self.untold(self.f.judge(final=True), "no patch")

    def test_a_patch_cut_short_is_stale(self):
        self.clean_merge()
        entry = self.f.diffs[(BASE, HEAD)]["files"][0]
        entry["patch"] = "\n".join(entry["patch"].split("\n")[:-2])
        self.untold(self.f.judge(final=True), "no patch")

    def test_patches_that_stop_after_a_whole_hunk_are_stale(self):
        # The pull request's second hunk changed since the record, and both patches stop after the
        # first. Every hunk left is well formed and the same at both, so only GitHub's own count of
        # the file's lines shows that something is missing.
        own_now = (OWN[0], (31, 0, ["const extra = 2;"]))
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS))
        for side in ((BASE, OLD), (BASE, HEAD)):
            entry = self.f.diffs[side]["files"][0]
            entry["patch"] = entry["patch"].split("\n@@ ")[0]
        self.untold(self.f.judge(final=True), "no patch")

    def test_a_patch_with_no_count_of_its_lines_is_stale(self):
        self.clean_merge()
        del self.f.diffs[(MB_THEN, MB_NOW)]["files"][0]["additions"]
        self.untold(self.f.judge(final=True), "no patch")

    def test_a_renamed_file_is_stale(self):
        self.clean_merge()
        for side in ((BASE, OLD), (BASE, HEAD)):
            self.f.diffs[side]["files"][0].update(status="renamed", previous_filename="src/invoices/old.ts")
        self.untold(self.f.judge(final=True), "added, removed or renamed")

    def test_a_file_the_pull_request_did_not_change_at_the_record_is_stale(self):
        self.clean_merge()
        self.f.diffs[(BASE, OLD)]["files"] = []
        self.stale(self.f.judge(final=True), "since then this pull request changed " + PATH,
                   "by this pull request at the record")

    def test_a_patch_that_starts_from_an_empty_file_is_stale_and_not_called_moved(self):
        # A hunk that rests on no line has nothing to be placed by, and is not said to be in a
        # different place. Answers that agree with each other cannot bring one this far (a file main
        # changed is not empty at the head's merge base), so the head's patch here is written by
        # hand: the guard is for answers that do not agree.
        self.merged([], ["const a = 1;"], ["// header"], ["// header", "const a = 1;"])
        self.assertEqual(self.f.diffs[(BASE, OLD)]["files"][0]["patch"], "@@ -0,0 +1 @@\n+const a = 1;")
        self.f.diffs[(BASE, HEAD)]["files"][0].update(patch="@@ -0,0 +1 @@\n+const a = 1;", additions=1, deletions=0)
        out = self.f.judge(final=True)
        self.untold(out, "starts from an empty file")
        self.assertNotIn("different place", out["text"])

    def test_the_refusal_keeps_what_was_measured_apart_from_what_could_not_be_told(self):
        # One file whose patch differs, which is measured, and one GitHub gave no patch for.
        other = "src/invoices/total.ts"
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS),
                    more=[(other, rows(9), edit(rows(9), (4, 1, ["const total = 1;"])),
                           edit(rows(9), (8, 1, ["const row8 = 80;"])),
                           edit(rows(9), (4, 1, ["const total = 1;"]), (8, 1, ["const row8 = 80;"])))])
        del self.f.diffs[(BASE, HEAD)]["files"][1]["patch"]
        self.stale(self.f.judge(final=True), "since then this pull request changed %s in this area, and whether it"
                   " changed %s could not be told" % (PATH, other), "Run it again there")

    # -- the file's mode, which no compare shows -----------------------------------------------

    def test_a_mode_the_pull_request_changed_after_the_run_is_stale(self):
        # The one record the line by line rule accepted and the old rule refused: the pull request
        # changed the file's text, the run was made, then the pull request made the file executable
        # and main, which changed the file elsewhere, was merged in. GitHub's three compares are
        # those of the clean merge, patch for patch, because a compare carries no mode.
        self.clean_merge()
        self.modes(PLAIN, PLAIN, PLAIN, EXEC)
        self.stale(self.f.judge(final=True), "since then this pull request changed " + PATH,
                   "change to its mode is not the one the run saw",
                   "at the record 100644 on the base branch and 100644 on this branch, at the head 100644 and 100755")

    def test_a_mode_the_pull_request_dropped_after_the_run_is_stale(self):
        self.clean_merge()
        self.modes(PLAIN, EXEC, PLAIN, PLAIN)
        self.stale(self.f.judge(final=True), "change to its mode is not the one the run saw")

    def test_a_mode_main_changed_and_the_pull_request_put_back_is_stale(self):
        # The head's mode is the one the run saw, but only because the pull request undid main's
        # change of it after the run: main's text with that mode is what nobody has seen.
        self.clean_merge()
        self.modes(EXEC, EXEC, PLAIN, EXEC)
        self.stale(self.f.judge(final=True), "change to its mode is not the one the run saw")

    def test_a_file_that_is_not_a_regular_file_is_stale(self):
        # A symbolic link (or a submodule) at any of the four commits is not compared line by line.
        for commit in (MB_THEN, OLD, MB_NOW, HEAD):
            with self.subTest(commit=commit):
                self.clean_merge()
                self.f.modes[(commit, PATH)] = LINK
                self.untold(self.f.judge(final=True), "not a regular file", "mode 120000")

    def test_a_mode_github_could_not_be_read_for_is_unreadable_never_still_describing(self):
        self.clean_merge()
        self.f.modes = "fail"
        self.unreadable(self.f.judge(final=True), "GitHub could not be read for the mode of " + PATH, "HTTP 502")

    def test_a_mode_missing_from_githubs_answer_is_unreadable(self):
        for commit in (MB_THEN, OLD, MB_NOW, HEAD):
            with self.subTest(commit=commit):
                self.clean_merge()
                del self.f.modes[(commit, PATH)]
                self.unreadable(self.f.judge(final=True), "GitHub gave no mode for %s at %s" % (PATH, commit[:7]))

    def test_a_mode_answer_that_cannot_be_trusted_whole_is_unreadable(self):
        whole = modes_answer({(c, PATH): PLAIN for c in (MB_THEN, OLD, MB_NOW, HEAD)})
        for what, answer in (("not JSON", "<html>502 Bad Gateway</html>"),
                             ("not an object", "[]"),
                             ("no repository", json.dumps({"data": {"repository": None}})),
                             ("an error reported beside the modes", json.dumps(dict(whole, errors=[{"type": "NOT_FOUND"}]))),
                             ("a mode that is not a number", json.dumps(whole).replace(str(PLAIN), '"100644"', 1)),
                             ("a mode that is true", json.dumps(whole).replace(str(PLAIN), "true", 1))):
            with self.subTest(what=what):
                self.clean_merge()
                self.f.modes = answer
                self.unreadable(self.f.judge(final=True))

    def test_a_mode_never_answered_is_unreadable_on_the_final_ask(self):
        self.clean_merge()
        self.f.modes = None
        self.unreadable(self.f.judge(final=True), "no answer from GitHub was recorded for the mode of " + PATH)

    def test_a_repository_name_that_cannot_be_asked_about_is_unreadable(self):
        self.clean_merge()
        self.f.modes = None
        self.f.save()
        write(os.path.join(self.f.dir, "slug"), "widget")
        self.unreadable(mc.verdict(self.f.dir, home=self.f.home), "names no owner and repository")

    # -- a compare whose list of files GitHub cut short ------------------------------------------

    def test_a_file_missing_from_a_compare_at_githubs_cap_is_not_told_whose_change_it_was(self):
        # GitHub lists 300 files of a compare at most. A file that is not in a list that long may be
        # among those left out, so its absence says nothing about who changed it.
        for side, what in (((BASE, OLD), "this pull request's patch at the record"),
                           ((BASE, HEAD), "this pull request's patch at the head"),
                           ((MB_THEN, MB_NOW), "the base branch's change since the record")):
            with self.subTest(side=side):
                self.clean_merge()
                self.f.diffs[side]["files"] = [{"filename": "docs/%03d.md" % i, "status": "modified"}
                                               for i in range(mc.COMPARE_FILES_CAP)]
                out = self.f.judge(final=True)
                self.untold(out, "GitHub lists only the first 300 files of " + what, "it is not among them")
                self.assertNotIn("lists no change to it", out["text"])

    def test_a_file_listed_in_a_compare_at_githubs_cap_is_still_judged(self):
        # What a full list does say stands: the file's own entry is whole whatever the list left out.
        self.clean_merge()
        for side in self.f.diffs:
            self.f.diffs[side]["files"] += [{"filename": "docs/%03d.md" % i, "status": "modified"}
                                            for i in range(mc.COMPARE_FILES_CAP)]
        self.assertTrue(self.f.judge(final=True)["passed"])

    # -- what it costs, and what a failed read does ------------------------------------------

    def test_it_asks_for_three_more_compares_then_the_modes_and_only_once_a_file_calls_for_them(self):
        self.clean_merge()
        answers, self.f.diffs = self.f.diffs, {}
        modes, self.f.modes = self.f.modes, None
        out = self.f.judge()
        self.assertEqual(out["need"]["diffs"], [{"from": BASE, "to": OLD}, {"from": BASE, "to": HEAD}])
        self.assertIsNone(out["need"]["modes"])
        self.f.diffs = {k: answers[k] for k in ((BASE, OLD), (BASE, HEAD))}
        out = self.f.judge()
        self.assertEqual(out["need"], {"guides": [], "compares": [], "listings": [], "repo": False, "modes": None,
                                       "diffs": [{"from": MB_THEN, "to": MB_NOW}]})
        # Only now, with every compare read and the file one the record would outlive, the modes:
        # one read for the file at the four commits compared.
        self.f.diffs = answers
        out = self.f.judge()
        self.assertEqual({k: val for k, val in out["need"].items() if k != "modes"},
                         {"guides": [], "compares": [], "listings": [], "repo": False, "diffs": []})
        ask = out["need"]["modes"]
        self.assertTrue(ask["query"].startswith("query("))
        self.assertEqual(ask["query"].count("file(path:"), 4)
        asked = ask["variables"]
        self.assertEqual((asked["owner"], asked["name"]), ("acme", "widget"))
        self.assertEqual(sorted(val for k, val in asked.items() if k.startswith("c")), sorted([MB_THEN, OLD, MB_NOW, HEAD]))
        self.assertEqual([val for k, val in asked.items() if k.startswith("p")], [PATH])
        # No commit or path is written into the query's own text, so neither can change what it asks.
        for value in asked.values():
            self.assertNotIn(value, ask["query"])
        self.f.modes = modes
        out = self.f.judge()
        self.assertNotIn("need", out)
        self.assertTrue(out["passed"])

    def test_the_modes_are_not_asked_for_a_record_that_is_stale_anyway(self):
        # One file whose patch the pull request changed, and one the record would outlive: the area
        # needs a new run whatever the second file's mode, so GitHub is asked nothing more.
        other = "src/invoices/total.ts"
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS),
                    more=[(other, rows(9), edit(rows(9), (4, 1, ["const total = 1;"])),
                           edit(rows(9), (8, 1, ["const row8 = 80;"])),
                           edit(rows(9), (4, 1, ["const total = 1;"]), (8, 1, ["const row8 = 80;"])))])
        self.f.modes = None
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out, "since then this pull request changed " + PATH)
        self.assertNotIn(other, out["text"])

    def test_two_areas_ask_for_their_modes_in_one_read(self):
        other = "src/clients/list.ts"
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS),
                    more=[(other, rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS))])
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD), record(area="clients", sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD, areas=["invoices", "clients"],
                       drives=({"area": "invoices", "exit": 0}, {"area": "clients", "exit": 0}))
        modes, self.f.modes = self.f.modes, None
        ask = self.f.judge()["need"]["modes"]
        self.assertEqual(ask["query"].count("file(path:"), 8)
        self.assertEqual(sorted(val for k, val in ask["variables"].items() if k.startswith("p")), sorted([PATH, other]))
        self.f.modes = modes
        self.assertEqual(self.f.judge()["problems"], [])

    def test_a_merge_that_left_the_area_alone_asks_nothing_more(self):
        self.clean_merge()
        self.f.files.append({"filename": "docs/notes.md", "status": "modified"})
        self.f.view["changedFiles"] = 2
        self.f.compares[OLD]["files"] = [{"filename": "docs/notes.md"}]
        self.f.diffs = {}
        out = self.f.judge()
        self.assertNotIn("need", out)
        self.assertTrue(out["passed"])

    def test_two_areas_with_one_record_commit_ask_for_each_compare_once(self):
        self.clean_merge()
        self.f.files.append({"filename": "src/clients/list.ts", "status": "modified"})
        self.f.view["changedFiles"] = 2
        self.f.compares[OLD]["files"].append({"filename": "src/clients/list.ts"})
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD), record(area="clients", sha=OLD, rid=RID_OLD))]
        self.f.diffs = {}
        self.assertEqual(self.f.judge()["need"]["diffs"], [{"from": BASE, "to": OLD}, {"from": BASE, "to": HEAD}])

    def test_a_compare_github_failed_is_unreadable_never_still_describing(self):
        for side in ((BASE, OLD), (BASE, HEAD), (MB_THEN, MB_NOW)):
            with self.subTest(side=side):
                self.clean_merge()
                self.f.diffs[side] = None
                self.unreadable(self.f.judge(final=True), "HTTP 502")
                os.remove(os.path.join(self.f.dir, "compare", "%s...%s.err" % side))

    def test_a_compare_never_answered_is_unreadable_on_the_final_ask(self):
        for side in ((BASE, OLD), (BASE, HEAD), (MB_THEN, MB_NOW)):
            with self.subTest(side=side):
                self.clean_merge()
                answer = os.path.join(self.f.dir, "compare", "%s...%s.json" % side)
                self.f.save()
                os.remove(answer)
                self.unreadable(mc.verdict(self.f.dir, home=self.f.home, final=True))

    def test_a_compare_that_is_not_json_is_unreadable(self):
        self.clean_merge()
        self.f.diffs[(MB_THEN, MB_NOW)] = "<html>502 Bad Gateway</html>"
        self.unreadable(self.f.judge(final=True))

    def test_a_compare_that_is_not_a_compare_is_unreadable(self):
        self.clean_merge()
        self.f.diffs[(MB_THEN, MB_NOW)] = "[]"
        self.unreadable(self.f.judge(final=True), "was not a compare")

    def test_a_compare_naming_no_merge_base_is_unreadable(self):
        self.clean_merge()
        del self.f.diffs[(BASE, HEAD)]["merge_base_commit"]
        self.unreadable(self.f.judge(final=True))

    def test_a_pull_request_with_no_base_commit_reported_is_unreadable(self):
        self.clean_merge()
        self.f.view["baseRefOid"] = ""
        self.unreadable(self.f.judge(final=True))

    def test_no_answer_about_whose_change_it_was_is_never_a_pass(self):
        # Whatever leaves the question unanswered without saying why, the area is not passed.
        self.clean_merge()
        real = mc._Verdict.own_changes
        mc._Verdict.own_changes = lambda *a: None
        try:
            for final in (True, False):
                with self.subTest(final=final):
                    self.unreadable(self.f.judge(final=final))
        finally:
            mc._Verdict.own_changes = real

    def test_a_commit_list_cut_short_is_asked_about_not_assumed(self):
        # GitHub lists 250 commits at most: past that a merge may be among those not listed.
        self.clean_merge()
        self.f.compares[OLD].update(commits=[], total_commits=300)
        self.assertTrue(self.f.judge(final=True)["passed"])
        # And with those answers not in yet, they are asked for, the same two first.
        os.remove(os.path.join(self.f.dir, "compare", "%s...%s.json" % (BASE, OLD)))
        os.remove(os.path.join(self.f.dir, "compare", "%s...%s.json" % (BASE, HEAD)))
        out = mc.verdict(self.f.dir, home=self.f.home)
        self.assertEqual(out["need"]["diffs"], [{"from": BASE, "to": OLD}, {"from": BASE, "to": HEAD}])


    def test_a_cut_commit_list_is_not_said_to_hold_a_merge(self):
        # The same three compares are read when GitHub's list of the commits since stops short of
        # them all, and no merge was seen in it. The refusal says that, not that a merge came.
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS))
        self.stale(self.f.judge(final=True), "a merge into the branch came since")
        self.f.compares[OLD].update(commits=[{"sha": "a" * 40, "parents": [{"sha": OLD}]}], total_commits=300)
        out = self.f.judge(final=True)
        self.stale(out, "patch to it differs", "GitHub lists only the first 1 of the 300 commits since, so a merge into"
                   " the branch may be among the rest")
        self.assertNotIn("a merge into the branch came since", out["text"])


# A second file of the area, small enough that its whole text is one hunk, in the two shapes a file
# can have when it changed since the record and the pull request's list at the head does not name
# it: the pull request changed it when the run was made and its change is gone at the head, or main
# alone changed it and was merged in.
TOTAL = "src/invoices/total.ts"
SMALL = rows(9)
GONE = (TOTAL, SMALL, edit(SMALL, (4, 1, ["const total = 1;"])), SMALL, SMALL)
MAINS_ALONE = (TOTAL, SMALL, SMALL) + (edit(SMALL, (8, 1, ["const row8 = 80;"])),) * 2
DROPPED = "since then %s changed and is no longer among the files this pull request changes"
DROP_UNTOLD = "whether this pull request dropped its change to %s since then could not be told"
# GitHub's entry for a file whose mode alone changed: modified, no line added or removed, no patch
# (measured on this repository's commit 3e651bc2ba, which only made a file executable).
MODE_ONLY = {"status": "modified", "additions": 0, "deletions": 0, "changes": 0}


class Dropped(OlderRecord, unittest.TestCase):
    """A file the pull request changed when the run was made and no longer changes at the head
    (claude-config#3838). The run described another patch, so its record is stale, though the
    pull request's list of changed files no longer names the file.
    """

    def unchanged(self, more, mains=()):
        """The pull request's change to PATH exactly as the run saw it, beside `more` files. With
        `mains`, main changed PATH as well and was merged in."""
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *mains), edit(rows(), *OWN, *mains), more=more)

    def test_a_file_the_pull_request_dropped_after_the_run_makes_the_record_stale(self):
        self.unchanged([GONE])
        own_commits_only(self.f)
        # The premise: the head's list of changed files no longer names it, and nothing else changed.
        self.assertEqual([e["filename"] for e in self.f.files], [PATH])
        self.assertEqual([e["filename"] for e in self.f.compares[OLD]["files"]], [TOTAL])
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out, DROPPED % TOTAL, "Run it again there")

    def test_a_dropped_file_and_a_changed_one_are_both_said(self):
        self.merged(rows(), edit(rows(), *OWN), rows(), edit(rows(), (20, 1, ["const row20 = 2001;"]), OWN[1]),
                    more=[GONE])
        own_commits_only(self.f)
        self.stale(self.f.judge(), "since then this pull request changed %s in this area, and %s" % (PATH, DROPPED % TOTAL))

    def test_two_dropped_files_are_both_named(self):
        tax = "src/invoices/tax.ts"
        self.unchanged([GONE, (tax,) + GONE[1:]])
        own_commits_only(self.f)
        self.stale(self.f.judge(), "since then %s, %s changed and are no longer among the files this pull request"
                   " changes" % (TOTAL, tax))

    def test_a_file_dropped_after_the_run_is_stale_after_a_merge_of_main_too(self):
        self.unchanged([GONE], mains=MAINS)
        # It is stale whatever the other compares say, so only the one that shows it is read.
        self.f.diffs, self.f.modes = {(BASE, OLD): self.f.diffs[(BASE, OLD)]}, None
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out, DROPPED % TOTAL, "a merge into the branch came since", "Run it again there",
                   TOTAL + ": GitHub lists it in this pull request's patch at the record and not in its files at the head")

    def test_a_file_main_alone_changed_is_not_a_dropped_one(self):
        # The case that must keep passing: main changed a file the pull request never listed.
        self.unchanged([MAINS_ALONE], mains=MAINS)
        self.assertEqual([e["filename"] for e in self.f.files], [PATH])
        self.assertEqual([e["filename"] for e in self.f.compares[OLD]["files"]], [PATH, TOTAL])
        out = self.f.judge(final=True)
        self.assertEqual(out["problems"], [])
        self.assertEqual((out["passed"], out["decision"]), (True, "allow"))

    def test_one_compare_is_asked_when_only_a_file_the_pull_request_does_not_list_changed(self):
        # What it costs after a merge that left the pull request's own files alone: the one compare
        # that says whether the pull request ever changed the file, asked once.
        self.unchanged([MAINS_ALONE])
        self.assertEqual([e["filename"] for e in self.f.compares[OLD]["files"]], [TOTAL])
        answers, self.f.diffs, self.f.modes = self.f.diffs, {}, None
        out = self.f.judge()
        self.assertEqual(out["need"], {"guides": [], "compares": [], "listings": [], "repo": False, "modes": None,
                                       "diffs": [{"from": BASE, "to": OLD}]})
        self.f.diffs = {(BASE, OLD): answers[(BASE, OLD)]}
        out = self.f.judge()
        self.assertNotIn("need", out)
        self.assertTrue(out["passed"])

    def test_a_dropped_file_outside_the_records_area_makes_the_record_stale_too(self):
        # The stricter of the two answers to the issue's open question: the run described a patch
        # that held this file, whichever area or exemption owns it.
        for path in ("src/clients/list.ts", "docs/notes.md"):
            with self.subTest(path=path):
                self.unchanged([(path,) + GONE[1:]])
                own_commits_only(self.f)
                self.stale(self.f.judge(), DROPPED % path, "Run it again there")

    def test_a_file_missing_from_the_patch_at_the_record_at_githubs_cap_is_not_told(self):
        # GitHub lists 300 files of a compare at most, so a file missing from a list that long may
        # be one the pull request changed at the record: its absence says nothing.
        self.unchanged([MAINS_ALONE], mains=MAINS)
        self.f.diffs[(BASE, OLD)]["files"] += [{"filename": "docs/%03d.md" % i, "status": "modified"}
                                               for i in range(mc.COMPARE_FILES_CAP)]
        out = self.f.judge(final=True)
        self.stale(out, DROP_UNTOLD % TOTAL, "Run it again there", "GitHub lists only the first 300 files of this pull"
                   " request's patch at the record, and it is not among them")
        self.assertNotIn("is no longer among the files", out["text"])

    def test_the_patch_at_the_record_github_failed_is_unreadable_never_still_describing(self):
        self.unchanged([MAINS_ALONE])
        self.f.diffs[(BASE, OLD)] = None
        self.unreadable(self.f.judge(final=True), "HTTP 502")

    def test_one_failed_read_is_said_once(self):
        # The same compare answers both questions, whose change a listed file was and whether an
        # unlisted one was dropped: when it fails, the area is told so once.
        self.unchanged([MAINS_ALONE], mains=MAINS)
        self.f.diffs[(BASE, OLD)] = None
        out = self.f.judge(final=True)
        self.unreadable(out, "HTTP 502")
        self.assertEqual(len(out["problems"]), 1)

    def test_the_patch_at_the_record_never_answered_is_unreadable_on_the_final_ask(self):
        self.unchanged([MAINS_ALONE])
        self.f.diffs = {}
        self.unreadable(self.f.judge(final=True), "no answer from GitHub was recorded")

    def test_no_base_commit_reported_is_unreadable_for_a_file_that_may_have_been_dropped(self):
        self.unchanged([MAINS_ALONE])
        self.f.view["baseRefOid"] = ""
        self.unreadable(self.f.judge(final=True), "did not report this pull request's base commit")

    def test_a_compare_that_does_not_measure_from_where_the_branch_left_main_is_not_called_a_drop(self):
        # GitHub reads the base commit as one the record's commit already held, so what it lists
        # between them may be main's own change: listed there is not shown to be dropped.
        self.unchanged([GONE], mains=MAINS)
        self.f.diffs[(BASE, OLD)]["status"] = "ahead"
        out = self.f.judge(final=True)
        self.stale(out, DROP_UNTOLD % TOTAL, "as ahead", "Run it again there")
        self.assertNotIn("is no longer among the files", out["text"])

    def test_a_compare_that_is_not_the_pull_requests_patch_at_the_record_tells_nothing(self):
        # Nor is a file it does not list shown to be main's alone: only a compare GitHub reads as
        # diverged is the pull request's patch at the record.
        for status in ("ahead", "behind", "identical", None):
            with self.subTest(status=status):
                self.unchanged([MAINS_ALONE], mains=MAINS)
                self.f.diffs[(BASE, OLD)]["status"] = status
                out = self.f.judge(final=True)
                self.stale(out, DROP_UNTOLD % TOTAL, "as %s, not as diverged" % (status or "unknown"), "Run it again there")
                self.assertNotIn("is no longer among the files", out["text"])

    def test_no_answer_about_a_dropped_file_is_never_a_pass(self):
        # Whatever leaves the question unanswered without saying why, the area is not passed.
        self.unchanged([MAINS_ALONE], mains=MAINS)
        real = mc._Verdict.dropped
        mc._Verdict.dropped = lambda *a: None
        try:
            for final in (True, False):
                with self.subTest(final=final):
                    self.unreadable(self.f.judge(final=final))
        finally:
            mc._Verdict.dropped = real

    # The patch at the record answered as diverged, with a list of files that cannot be read. An
    # answer like that names no file the pull request changed, which is never the same as the pull
    # request having changed none: in each case below it dropped TOTAL after the run.

    def no_list(self, change, more=GONE):
        """The record's verdict after `change` is made to GitHub's answer for the patch at the
        record, where no file the pull request still lists changed since."""
        self.unchanged([more])
        self.assertEqual([e["filename"] for e in self.f.compares[OLD]["files"]], [TOTAL])
        self.assertEqual(self.f.diffs[(BASE, OLD)]["status"], "diverged")
        change(self.f.diffs[(BASE, OLD)])
        out = self.f.judge(final=True)
        self.unreadable(out, "GitHub's compare of %s with %s gave no list of files that can be read, so whether this"
                        " pull request dropped a change since its newest record cannot be told" % (BASE[:7], OLD[:7]))
        self.assertEqual(len(out["problems"]), 1)
        self.assertNotIn("is no longer among the files", out["text"])

    def test_a_patch_at_the_record_with_no_files_field_is_unreadable_never_a_file_nobody_dropped(self):
        self.no_list(lambda cmp: cmp.pop("files"))

    def test_a_patch_at_the_record_whose_files_are_null_is_unreadable_never_a_file_nobody_dropped(self):
        self.no_list(lambda cmp: cmp.update(files=None))

    def test_a_patch_at_the_record_listing_bare_names_is_unreadable_never_a_file_nobody_dropped(self):
        self.no_list(lambda cmp: cmp.update(files=[e["filename"] for e in cmp["files"]]))

    def test_a_patch_at_the_record_with_one_entry_naming_no_file_is_unreadable(self):
        for bad in ({"status": "modified"}, {"filename": ""}, {"filename": 7}, None):
            with self.subTest(bad=bad):
                self.no_list(lambda cmp: cmp["files"].append(bad))

    def test_a_list_that_cannot_be_read_is_unreadable_where_main_alone_changed_the_file_too(self):
        # What it costs: nothing was dropped here, and an answer that cannot be read still refuses.
        self.no_list(lambda cmp: cmp.pop("files"), more=MAINS_ALONE)


# What a list of files that cannot be read looks like, by name: no list at all, an empty value in its
# place, something that is not a list, names where entries belong, and one entry among good ones
# that names no file.
NO_LIST = (("no files field", lambda cmp: cmp.pop("files")),
           ("files null", lambda cmp: cmp.update(files=None)),
           ("files not a list", lambda cmp: cmp.update(files={"filename": cmp["files"][0]["filename"]})),
           ("bare names", lambda cmp: cmp.update(files=[e["filename"] for e in cmp["files"]])),
           ("an entry naming no file", lambda cmp: cmp["files"].append({"status": "modified"})))


class ChangesSinceUnreadable(OlderRecord, unittest.TestCase):
    """GitHub's compare of an older record's commit with the head, read as ahead, with a list of
    files that cannot be read (claude-config#3838). It names no file that changed since, which is
    never the same as nothing having changed: in each case the pull request changed a file of the
    record's area after the run.
    """

    def changed_after_the_run(self):
        self.merged(rows(), edit(rows(), *OWN), rows(), edit(rows(), (20, 1, ["const row20 = 2001;"]), OWN[1]))
        own_commits_only(self.f)
        self.assertEqual(self.f.compares[OLD]["status"], "ahead")
        self.assertEqual([e["filename"] for e in self.f.compares[OLD]["files"]], [PATH])

    def test_the_premise_with_the_list_whole_the_record_is_stale(self):
        self.changed_after_the_run()
        self.stale(self.f.judge(), "since then this pull request changed %s in this area" % PATH)

    def test_a_list_of_the_changes_since_that_cannot_be_read_is_unreadable_never_nothing_changed(self):
        for shape, change in NO_LIST:
            with self.subTest(shape=shape):
                self.changed_after_the_run()
                change(self.f.compares[OLD])
                out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
                self.unreadable(out, "GitHub's compare of %s with the head gave no list of files that can be read,"
                                " so whether this area changed since its newest record cannot be told" % OLD[:7])
                self.assertEqual(len(out["problems"]), 1)


class ModeAlone(OlderRecord, unittest.TestCase):
    """A file whose mode alone the pull request changed after the run (claude-config#3838). GitHub's
    entry for a file carries no mode, so every one of these is a file listed with no patch."""

    def test_a_change_of_mode_alone_since_the_record_is_stale(self):
        own = edit(rows(), *OWN)
        self.merged(rows(), own, rows(), own)
        own_commits_only(self.f)
        self.f.compares[OLD]["files"] = [dict(MODE_ONLY, filename=PATH)]
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out, "since then this pull request changed " + PATH, "Run it again there")

    def test_a_change_of_mode_alone_after_a_merge_that_changed_the_files_text_is_stale(self):
        # The pull request never changed the file's text: its one change, after the run, is the mode.
        mains = edit(rows(), *MAINS)
        self.merged(rows(), rows(), mains, mains)
        self.f.files = [dict(MODE_ONLY, filename=PATH)]
        self.f.diffs[(BASE, HEAD)]["files"] = [dict(MODE_ONLY, filename=PATH)]
        self.assertEqual(self.f.diffs[(BASE, OLD)]["files"], [])
        self.stale(self.f.judge(final=True), "since then this pull request changed " + PATH,
                   "GitHub lists no change to it by this pull request at the record", "Run it again there")

    def test_a_change_of_mode_alone_that_was_dropped_is_stale(self):
        own = edit(rows(), *OWN)
        self.merged(rows(), own, rows(), own)
        own_commits_only(self.f)
        self.f.compares[OLD]["files"] = [dict(MODE_ONLY, filename=TOTAL)]
        self.stale(self.f.judge(), DROPPED % TOTAL, "Run it again there")

    def test_a_change_of_mode_alone_dropped_while_main_changed_the_files_text_is_stale(self):
        own = edit(rows(), *OWN)
        self.merged(rows(), own, rows(), own, more=[MAINS_ALONE])
        self.f.diffs[(BASE, OLD)]["files"].append(dict(MODE_ONLY, filename=TOTAL))
        self.stale(self.f.judge(final=True), DROPPED % TOTAL, "this pull request's patch at the record")


class Patches(unittest.TestCase):
    """The patch reader under the #3574 rule: anything it cannot read exactly is not a patch."""

    def test_hunks_are_read_with_their_line_numbers(self):
        hunks = mc._hunks("@@ -3,4 +3,5 @@ function total() {\n a\n-b\n+c\n+d\n e\n f\n@@ -40 +41 @@\n-x\n+y")
        self.assertEqual([(h["old"], h["olen"], h["new"], h["nlen"]) for h in hunks], [(3, 4, 3, 5), (40, 1, 41, 1)])
        self.assertEqual(hunks[0]["body"], [" a", "-b", "+c", "+d", " e", " f"])

    def test_the_no_newline_marker_is_part_of_a_hunk_and_counts_as_no_line(self):
        hunks = mc._hunks("@@ -1,2 +1,2 @@\n a\n-b\n\\ No newline at end of file\n+c")
        self.assertEqual(len(hunks[0]["body"]), 4)

    def test_what_is_not_a_whole_patch_is_none(self):
        for bad in (None, "", 7, "a\n b", "@@ -1,3 +1,3 @@\n a\n-b\n+c", "@@ -1,2 +1,2 @@\n a\n-b\n+c\n",
                    "@@ -1,2 +1,2 @@\n a\n-b\n+c\nstray", "@@ nonsense @@\n a"):
            with self.subTest(patch=bad):
                self.assertIsNone(mc._hunks(bad))

    def test_where_a_diff_carries_lines(self):
        # Lines 3 to 4 replaced by one line, and two lines put in before line 10.
        blocks = mc._blocks(mc._hunks("@@ -1,6 +1,5 @@\n a\n b\n-c\n-d\n+x\n e\n f\n@@ -7,6 +6,8 @@\n g\n h\n i\n+y\n+z\n j\n k\n l"))
        self.assertEqual(blocks, [(3, 2, 1), (10, 0, 2)])
        self.assertEqual(mc._carried(blocks, 1, 2), 0)       # above every change
        self.assertEqual(mc._carried(blocks, 5, 5), -1)      # below the first, ending where the second goes in
        self.assertEqual(mc._carried(blocks, 10, 3), 1)      # starting where the second goes in
        self.assertEqual(mc._carried(blocks, 20, 3), 1)
        self.assertIsNone(mc._carried(blocks, 4, 3))         # one of its lines was replaced
        self.assertIsNone(mc._carried(blocks, 8, 4))         # lines were put in between its lines


class WarnMode(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)
        self.f.areas = areas_doc(mode="warn")

    def tearDown(self):
        self.tmp.cleanup()

    def test_warn_allows_a_run_that_failed_says_so_and_tallies_it(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        out = self.f.judge()
        self.assertEqual((out["decision"], out["passed"], kinds(out)), ("allow", False, ["failing-record"]))
        self.assertIn("warn", out["text"])
        self.assertIn("would be refused", out["text"])
        tally = v.tally_read(SLUG, home=self.f.home)
        self.assertEqual(sorted(tally), [7])
        self.assertEqual(tally[7]["kinds"], ["failing-record"])

    def test_warn_tallies_a_pass_too(self):
        out = self.f.judge()
        self.assertEqual((out["decision"], out["passed"]), ("allow", True))
        self.assertIn("would pass", out["text"])
        self.assertTrue(v.tally_read(SLUG, home=self.f.home)[7]["passed"])

    def test_the_tally_is_keyed_by_pull_request(self):
        for _ in range(3):
            self.f.judge()
        self.assertEqual(len(v.tally_read(SLUG, home=self.f.home)), 1)

    def test_a_warn_line_holds_what_it_always_held(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        self.f.judge()
        with open(v.tally_file(SLUG, home=self.f.home)) as f:
            line = json.loads(f.read())
        self.assertIsNotNone(v._utc_seconds(line.pop("at")))
        self.assertEqual(line, {"schema": "verification-tally/1", "repo": SLUG, "pr": 7, "head_sha": HEAD,
                                "passed": False, "kinds": ["failing-record"]})

    def test_the_verdict_says_the_rate_rule_and_never_a_count_to_ask_at(self):
        out = self.f.judge()
        self.assertIn("1 pull request judged", out["text"])
        self.assertIn("measured once %d have been" % v.TALLY_WINDOW, out["text"])
        for pr in range(100, 100 + v.TALLY_WINDOW):
            v.tally_append(SLUG, pr, HEAD, False, ["no-record"], home=self.f.home)
        out = self.f.judge()
        self.assertIn("would have passed, against", out["text"])
        self.assertIn("moves %d points" % v.TALLY_MOVE_POINTS, out["text"])


class BlockModeIsTallied(unittest.TestCase):
    PASSES = "PR #7 at 1111111: Every area it touches (invoices) has a passing verification run at its head."
    REFUSES = ("Refusing to merge PR #7 at 1111111 until every area it touches has a passing verification run there. Judged"
               " against .claude/verification/areas.json and its guides on main at 3333333, which this pull request"
               " cannot change:\n- invoices: %s\nDeliberate override: ALLOW_UNVERIFIED_MERGE=1 <the same command>.")
    WARNS = ("Verification merge check, warn mode (.claude/verification/areas.json on main at 3333333 says mode warn), so"
             " this merge is allowed. PR #7 at 1111111 %s\nRecorded in the warn tally for acme/widget: 1 pull request"
             " judged; the pass rate is measured once 50 have been, and Dan is asked about block mode only when it moves."
             " The merges no hook saw (made on the GitHub website, by another tool, or with ALLOW_UNVERIFIED_MERGE=1 at"
             " a head the gate had not judged) have not been counted yet, so that rate may read high.")

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.f = Fixture(self.tmp.name)

    def run_fails(self):
        self.f.comments = [comment(record(fail=("C2",)))]

    def run_passes(self):
        self.f.comments = [comment(record())]

    def tally(self):
        return v.tally_read(SLUG, home=self.f.home)

    def lines(self):
        path = v.tally_file(SLUG, home=self.f.home)
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return [json.loads(line) for line in f]

    def no_tally_can_be_written(self):
        write(v.tally_dir(self.f.home), "a file where the folder would be")

    def test_an_allowed_merge_is_in_the_tally(self):
        self.assertEqual(self.f.judge()["decision"], "allow")
        self.assertEqual({pr: (e["passed"], e["kinds"], e["head_sha"], e["mode"]) for pr, e in self.tally().items()},
                         {7: (True, [], HEAD, "block")})

    def test_a_refused_merge_is_in_the_tally(self):
        self.run_fails()
        self.assertEqual(self.f.judge()["decision"], "refuse")
        self.assertEqual({pr: (e["passed"], e["kinds"], e["head_sha"], e["mode"]) for pr, e in self.tally().items()},
                         {7: (False, ["failing-record"], HEAD, "block")})

    def test_a_refused_merge_that_later_passes_counts_once_as_a_pass(self):
        for pr in range(100, 99 + v.TALLY_WINDOW):
            v.tally_append(SLUG, pr, HEAD, True, [], home=self.f.home)
        self.run_fails()
        self.f.judge()
        self.assertEqual(v.tally_rate(SLUG, home=self.f.home), (v.TALLY_WINDOW - 1) / v.TALLY_WINDOW)
        self.run_passes()
        self.f.judge()
        self.assertEqual(self.tally()[7]["passed"], True)
        self.assertEqual(v.tally_progress(SLUG, home=self.f.home)["judged"], v.TALLY_WINDOW)
        self.assertEqual(v.tally_rate(SLUG, home=self.f.home), 1.0)

    def test_the_same_merge_judged_twice_counts_once(self):
        for judge, passed in ((self.run_fails, False), (self.run_passes, True)):
            with self.subTest(passed=passed):
                judge()
                self.f.judge()
                self.f.judge()
                self.assertEqual({pr: e["passed"] for pr, e in self.tally().items()}, {7: passed})
                self.assertEqual(v.tally_progress(SLUG, home=self.f.home)["judged"], 1)

    def test_two_checks_at_the_same_moment_leave_two_whole_lines_and_one_verdict(self):
        self.run_fails()
        self.f.save()
        both_open, opened, answers = threading.Barrier(2, timeout=30), os.open, []

        def open_together(path, *args, **kw):
            fd = opened(path, *args, **kw)
            if str(path) == v.tally_file(SLUG, home=self.f.home):
                both_open.wait()
            return fd

        with mock.patch.object(os, "open", open_together):
            checks = [threading.Thread(target=lambda: answers.append(mc.verdict(self.f.dir, home=self.f.home)))
                      for _ in range(2)]
            for t in checks:
                t.start()
            for t in checks:
                t.join(60)
        self.assertEqual([a["decision"] for a in answers], ["refuse", "refuse"])
        self.assertEqual(answers[0]["text"], answers[1]["text"])
        self.assertEqual([(e["pr"], e["passed"]) for e in self.lines()], [(7, False), (7, False)])
        self.assertEqual(v.tally_summary(SLUG, home=self.f.home)["unreadable_lines"], 0)
        self.assertEqual(v.tally_progress(SLUG, home=self.f.home)["judged"], 1)

    def test_a_tally_that_cannot_be_written_changes_no_answer_and_is_said(self):
        for judge in (self.run_fails, self.run_passes):
            judge()
            before = self.f.judge()
            shutil.rmtree(v.tally_dir(self.f.home), ignore_errors=True)
            self.no_tally_can_be_written()
            after = self.f.judge()
            os.remove(v.tally_dir(self.f.home))
            with self.subTest(decision=before["decision"]):
                same = [k for k in before if k not in ("text", "say")]
                self.assertEqual({k: after[k] for k in same}, {k: before[k] for k in same})
                self.assertTrue(after["text"].startswith(before["text"] + "\n"), after["text"])
                said = after["text"][len(before["text"]):]
                self.assertIn("The merge tally could not be written (", said)
                self.assertIn("this verdict counts toward nothing", said)
                self.assertIs(after["say"], True)

    def test_asked_before_the_merge_nothing_is_tallied_and_nothing_is_said_of_it(self):
        self.no_tally_can_be_written()
        self.f.save()
        self.assertEqual(mc.verdict(self.f.dir, home=self.f.home, record=False)["text"], self.PASSES)
        os.remove(v.tally_dir(self.f.home))
        mc.verdict(self.f.dir, home=self.f.home, record=False)
        self.assertEqual(self.lines(), [])

    def test_a_tally_from_before_block_mode_was_recorded_still_reads_and_is_added_to(self):
        write(v.tally_file(SLUG, home=self.f.home), "".join(json.dumps(
            {"schema": "verification-tally/1", "repo": SLUG, "pr": pr, "head_sha": OLD, "at": "2026-11-01T00:00:00Z",
             "passed": pr != 7, "kinds": [] if pr != 7 else ["no-record"]}) + "\n" for pr in (6, 7)))
        self.f.judge()
        self.assertEqual({pr: (e["passed"], e["head_sha"], e.get("mode")) for pr, e in self.tally().items()},
                         {6: (True, OLD, None), 7: (True, HEAD, "block")})
        self.assertEqual(v.tally_summary(SLUG, home=self.f.home)["unreadable_lines"], 0)

    def test_what_the_check_answers_and_its_words_are_the_same_in_both_modes(self):
        for mode, judge, decision, say, words in (
                ("block", self.run_passes, "allow", False, self.PASSES),
                ("block", self.run_fails, "refuse", False, self.REFUSES),
                ("warn", self.run_passes, "allow", True, self.WARNS % (
                    "would pass: every area it touches (invoices) has a passing verification run at its head.")),
                ("warn", self.run_fails, "allow", True, self.WARNS % "would be refused in block mode:\n- invoices: %s")):
            with self.subTest(mode=mode, decision=decision):
                self.f.areas = areas_doc(mode=mode)
                judge()
                out = self.f.judge()
                shutil.rmtree(v.tally_dir(self.f.home), ignore_errors=True)
                found = tuple(p["message"] for p in out["problems"])
                self.assertEqual((out["mode"], out["decision"], out["say"]), (mode, decision, say))
                pictures = "\n" + out["screenshots"]["note"] if mode == "warn" else ""
                self.assertEqual(out["text"], (words % found if found else words) + pictures)


class WarnNeedsARun(unittest.TestCase):
    """In warn mode a merge goes ahead on a run that failed, never on no run (claude-config#5284): a
    pull request that needs a run, as `need` judges it, with none attempted at its head is refused,
    whichever path reached the merge. A run counts as attempted for an area when a well formed
    record in the pull request's comments speaks for the head, or this machine keeps the record of
    a run run_session.py start made at the head naming the area, with the receipt beside that run
    still that record. A run at the head that is refused is no attempt, and is named."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)
        self.f.areas = areas_doc(mode="warn")
        # No run was started at the head on this machine, and none is recorded.
        shutil.rmtree(os.path.join(self.f.home, "receipts", RID))
        shutil.rmtree(self.f.kept())
        self.f.render_all = False
        self.f.comments = ["Looks good to me"]

    def tearDown(self):
        self.tmp.cleanup()

    def refused(self, out, *says):
        self.assertEqual((out["mode"], out["decision"], out["passed"]), ("warn", "refuse", False))
        for needle in says + ("ALLOW_UNVERIFIED_MERGE=1",):
            self.assertIn(needle, out["text"])

    def allowed(self, out, *want):
        self.assertEqual((out["mode"], out["decision"], out["passed"]), ("warn", "allow", False))
        self.assertIn("would be refused in block mode", out["text"])
        for kind in want:
            self.assertIn(kind, kinds(out))

    def test_no_record_and_no_receipt_at_the_head_refuses_naming_the_run_step_and_the_override(self):
        out = self.f.judge()
        self.assertEqual(kinds(out), ["no-record"])
        self.refused(out, "no verification run was attempted", "for invoices", "RUN step",
                     "merge_check.py need --repo %s --pr 7" % SLUG)
        self.assertNotIn("so this merge is allowed", out["text"])

    def test_the_refusal_is_tallied_as_what_it_saw(self):
        self.f.judge()
        entry = v.tally_read(SLUG, home=self.f.home)[7]
        self.assertEqual((entry["passed"], entry["kinds"], entry["head_sha"]), (False, ["no-record"], HEAD))

    def test_a_failing_record_at_the_head_is_an_attempt_and_merges_with_the_warning(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        self.allowed(self.f.judge(), "failing-record")

    def test_a_record_at_the_head_whose_receipt_is_not_on_this_machine_is_still_an_attempt(self):
        self.f.comments = [comment(record())]
        self.allowed(self.f.judge(), "receipt-missing")

    def test_a_receipt_at_the_head_naming_the_area_is_an_attempt_with_no_record_posted(self):
        self.f.receipt(RID, HEAD)
        out = self.f.judge()
        self.assertEqual(kinds(out), ["no-record"])
        self.allowed(out)

    def test_a_receipt_at_the_head_for_another_area_is_no_attempt_at_this_one(self):
        self.f.receipt(RID, HEAD, areas=["clients"])
        self.refused(self.f.judge(), "for invoices")

    def test_a_receipt_at_another_commit_is_no_attempt_at_the_head(self):
        self.f.receipt(RID_OLD, OLD)
        self.refused(self.f.judge(), "for invoices")

    def left_out(self, out, kind, *says):
        """Refused, with the run that was started at the head named and why it is not counted, and
        never as a head no run was started at."""
        self.assertEqual(kinds(out), ["no-record"])
        self.refused(out, "for invoices", "started at this head and is refused", "run %s (%s: " % (RID, kind), *says)
        self.assertNotIn("no verification run was attempted", out["text"])

    def test_a_receipt_that_does_not_read_is_no_attempt_and_is_named(self):
        write(os.path.join(self.f.kept(), "receipt.json"), "{oops")
        write(os.path.join(self.f.home, "receipts", RID, "receipt.json"), "{oops")
        self.left_out(self.f.judge(), "receipt-not-json")

    def test_a_receipt_the_served_app_rewrote_to_name_the_area_is_no_attempt_and_is_named(self):
        self.f.receipt(RID, HEAD, areas=["clients"])
        self.f.beside(areas=["clients", "invoices"])
        self.left_out(self.f.judge(), "receipt-disagrees", "it disagrees on areas")

    def test_a_run_at_the_head_whose_receipt_was_rewritten_is_refused_by_name_and_not_as_no_run(self):
        self.f.receipt(RID, HEAD)
        self.f.beside(egress={"verdict": "clean", "why": "nothing was reached"}, stopped_by="deadline")
        self.left_out(self.f.judge(), "receipt-disagrees", "is not the run's own record")

    def test_a_run_at_the_head_whose_receipt_was_taken_away_is_refused_by_name_and_not_as_no_run(self):
        rdir = self.f.receipt(RID, HEAD)
        os.remove(os.path.join(rdir, "receipt.json"))
        self.left_out(self.f.judge(), "receipt-disagrees", "it is gone")

    def test_a_run_that_keeps_no_record_of_its_own_is_no_attempt_and_is_named(self):
        self.f.receipt(RID, HEAD)
        shutil.rmtree(self.f.kept())
        self.left_out(self.f.judge(), "run-not-kept", "keeps no record of its own")

    def test_a_refused_run_is_never_counted_toward_a_pass_and_the_tally_says_what_was_seen(self):
        self.f.receipt(RID, HEAD)
        self.f.beside(stopped_by="deadline")
        out = self.f.judge()
        self.assertFalse(out["passed"])
        entry = v.tally_read(SLUG, home=self.f.home)[7]
        self.assertEqual((entry["passed"], entry["kinds"]), (False, ["no-record"]))

    def test_a_refused_run_beside_one_that_reads_does_not_hold_the_merge(self):
        self.f.receipt(RID, HEAD)
        self.f.receipt(RID_TWIN, HEAD)
        self.f.beside(RID_TWIN, stopped_by="deadline")
        out = self.f.judge()
        self.assertEqual(kinds(out), ["no-record"])
        self.allowed(out)

    def test_a_record_posted_at_the_head_is_the_attempt_and_its_rewritten_receipt_is_listed(self):
        self.f.receipt(RID, HEAD)
        self.f.beside(stopped_by="deadline")
        self.f.comments = [comment(record())]
        self.allowed(self.f.judge(), "receipt-disagrees")

    def test_the_rule_the_refusal_states_is_the_one_it_counts_by(self):
        out = self.f.judge()
        self.assertIn("this machine keeps the record of a run run_session.py start made at this head naming it, with"
                      " the receipt beside that run still that record", out["text"])
        self.assertNotIn("holds a receipt run_session.py start wrote", out["text"])

    def test_a_record_at_a_commit_the_area_changed_since_is_no_attempt_at_the_head(self):
        self.f.receipt(RID_OLD, OLD)
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.compares = {OLD: {"status": "ahead", "files": [{"filename": "src/invoices/list.ts"}]}}
        out = self.f.judge()
        self.assertEqual(kinds(out), ["stale-record"])
        self.refused(out, "for invoices")

    def test_a_failing_record_at_an_older_commit_the_area_is_untouched_since_is_an_attempt(self):
        self.f.receipt(RID_OLD, OLD)
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD, fail=("C1",)))]
        self.f.files = [{"filename": "src/invoices/list.ts"}, {"filename": "docs/notes.md"}]
        self.f.view["changedFiles"] = 2
        self.f.compares = {OLD: {"status": "ahead", "files": [{"filename": "docs/notes.md"}]}}
        self.allowed(self.f.judge(), "failing-record")

    def test_a_malformed_block_alone_is_no_attempt_since_its_commit_cannot_be_read(self):
        self.f.comments = [comment(raw='{"schema": "verification-run/1", "area": "invoices"}')]
        out = self.f.judge()
        self.assertEqual(kinds(out), ["malformed-record"])
        self.refused(out, "for invoices")

    def test_a_record_at_the_head_under_a_newer_malformed_block_is_an_attempt(self):
        self.f.comments = [comment(record()), comment(raw="{oops")]
        self.allowed(self.f.judge(), "malformed-record")

    def test_each_area_needs_its_own_attempt_and_the_refusal_names_only_those_without(self):
        self.f.files = [{"filename": "src/invoices/list.ts"}, {"filename": "src/clients/list.ts"}]
        self.f.view["changedFiles"] = 2
        self.f.comments = [comment(record(fail=("C1",)))]
        out = self.f.judge()
        self.refused(out, "for clients")
        self.assertNotIn("for invoices", out["text"])

    def test_an_area_no_run_can_verify_is_not_held_for_a_run(self):
        # A model check area is verified by no served run, so `need` asks for none and the merge goes
        # ahead in warn mode with the warning, as before.
        self.f.guides["invoices"] = MODEL_GUIDE
        self.allowed(self.f.judge(), "model-check-area")

    def test_a_file_no_area_owns_is_not_held_for_a_run(self):
        self.f.files = [{"filename": "scripts/build.sh"}]
        self.allowed(self.f.judge(), "unowned-file")

    def test_a_pull_request_touching_only_exempt_files_merges(self):
        self.f.files = [{"filename": "docs/readme.md"}]
        out = self.f.judge()
        self.assertEqual((out["decision"], out["passed"]), ("allow", True))

    def test_an_unpinned_merge_is_refused_after_a_run_that_failed_since_a_later_push_could_land_with_none(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        self.f.pin = "required "
        out = self.f.judge()
        self.assertEqual(kinds(out), ["failing-record", "merge-unpinned", "receipt-missing"])
        self.refused(out, "does not pin", "--match-head-commit %s" % HEAD, "a push landing after this check")
        self.assertNotIn("so this merge is allowed", out["text"])
        self.assertIn("merge-unpinned", v.tally_read(SLUG, home=self.f.home)[7]["kinds"])

    def test_an_unpinned_merge_is_refused_after_a_run_that_passed_too(self):
        f = Fixture(os.path.join(self.tmp.name, "passing"))
        f.areas = areas_doc(mode="warn")
        f.pin = "required "
        out = f.judge()
        self.assertEqual(kinds(out), ["merge-unpinned"])
        self.refused(out, "does not pin")

    def test_a_merge_pinned_to_another_commit_is_refused_as_an_unpinned_one_is(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        self.f.pin = "required " + OLD
        out = self.f.judge()
        self.refused(out, "this merge pins %s" % OLD)

    def test_an_unpinned_merge_with_no_run_attempted_is_told_both_things_at_once(self):
        self.f.pin = "required "
        self.refused(self.f.judge(), "no verification run was attempted", "does not pin")

    def test_an_unpinned_merge_touching_only_exempt_files_merges_as_before(self):
        self.f.files = [{"filename": "docs/readme.md"}]
        self.f.pin = "required "
        self.allowed(self.f.judge(), "merge-unpinned")

    def test_an_unpinned_merge_touching_only_an_area_no_run_can_verify_merges_as_before(self):
        self.f.guides["invoices"] = MODEL_GUIDE
        self.f.pin = "required "
        self.allowed(self.f.judge(), "model-check-area", "merge-unpinned")

    def test_a_merge_tool_that_pins_for_itself_is_not_asked_to_pin(self):
        self.f.comments = [comment(record(fail=("C2",)))]
        self.f.pin = "not-required"
        self.allowed(self.f.judge(), "failing-record")

    def test_comments_github_did_not_answer_for_refuse_since_no_attempt_can_be_shown(self):
        write(os.path.join(self.f.dir, "comments.err"), "gh: Server Error (HTTP 502)")
        out = self.f.judge(skip=("comments",))
        self.assertEqual(kinds(out), ["github-unreadable"])
        self.refused(out, "cannot be told", "HTTP 502")

    def test_a_file_list_github_did_not_answer_for_refuses_since_the_areas_touched_cannot_be_told(self):
        write(os.path.join(self.f.dir, "files.err"), "gh: Server Error (HTTP 502)")
        out = self.f.judge(skip=("files",))
        self.refused(out, "cannot be told", "HTTP 502")

    def test_asked_before_the_merge_the_answer_is_the_same_and_nothing_is_tallied(self):
        self.f.save()
        out = mc.verdict(self.f.dir, home=self.f.home, record=False)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(v.tally_read(SLUG, home=self.f.home), {})

    def test_block_mode_refuses_the_same_pull_request_in_its_own_words(self):
        self.f.areas = areas_doc(mode="block")
        out = self.f.judge()
        self.assertEqual((out["mode"], out["decision"], kinds(out)), ("block", "refuse", ["no-record"]))
        self.assertIn("until every area it touches has a passing verification run there", out["text"])
        self.assertNotIn("no verification run was attempted", out["text"])
        self.assertEqual(v.tally_read(SLUG, home=self.f.home)[7]["kinds"], ["no-record"])


class NeedAndTheGateAgree(unittest.TestCase):
    """The gate holds a warn mode merge for the areas `need` asks a run for that no run was attempted
    at: both read one sorting of the verdict's problems."""

    def test_the_areas_a_run_can_mend_are_sorted_from_those_it_cannot(self):
        problems = [{"kind": "no-record", "area": "invoices", "message": ""},
                    {"kind": "model-check-area", "area": "clients", "message": ""},
                    {"kind": "base-guide-missing", "area": "billing", "message": ""},
                    {"kind": "no-record", "area": "billing", "message": ""},
                    {"kind": "unowned-file", "area": None, "message": ""}]
        s = mc.sort_areas(problems, ["invoices", "clients", "billing", "reports"])
        self.assertEqual((s["run"], s["model_check"], s["passing"]), (["invoices"], ["clients"], ["reports"]))
        self.assertEqual([name for name, _kinds in s["not_by_a_run"]], ["billing"])
        self.assertEqual(s["faults"]["billing"], ["base-guide-missing", "no-record"])


T0 = 1793491200  # 2026-11-01T00:00:00Z
DAY = 86400


def iso(t):
    return v.time.strftime("%Y-%m-%dT%H:%M:%SZ", v.time.gmtime(t))


class Tally(unittest.TestCase):
    """The switch to block question is asked when the pass rate moves, never on a count of merges
    (claude-config#5226): over the last TALLY_WINDOW pull requests judged, a move of
    TALLY_MOVE_POINTS since Dan was last asked, or a hold at TALLY_HOLD_POINTS or more across
    TALLY_HOLD_DAYS."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.next_pr = 1
        self.t = T0

    def tearDown(self):
        self.tmp.cleanup()

    def add(self, pr, passed=False, kinds_=("egress-unmeasured",), slug=SLUG):
        v.tally_append(slug, pr, HEAD, passed, list(kinds_), home=self.home)

    def judged(self, n, rate, every=60, kinds_=("no-record",), **more):
        """n new pull requests judged `every` seconds apart, the first round(n * rate) of each ten
        passing, so any window of them holds that rate."""
        path = v.tally_file(SLUG, home=self.home)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a") as f:
            for i in range(n):
                passed = (i % 10) < round(rate * 10)
                f.write(json.dumps(dict({"schema": v.TALLY_SCHEMA, "repo": SLUG, "pr": self.next_pr, "head_sha": HEAD,
                                         "at": iso(self.t), "passed": passed,
                                         "kinds": [] if passed else list(kinds_)}, **more)) + "\n")
                self.next_pr += 1
                self.t += every

    def asked_file(self, text, at):
        path = v.tally_file(SLUG, home=self.home)[:-len(".jsonl")] + ".asked"
        with open(path, "w") as f:
            f.write(text)
        os.utime(path, (at, at))
        return path

    def test_an_unchanged_pass_rate_asks_nothing_however_many_pull_requests_merge(self):
        # Dan was asked at 50 pull requests, at 30%: at a rate that does not move his answer cannot
        # change, so however many more merge, nothing is asked.
        self.judged(50, 0.3)
        self.asked_file("50", self.t)
        self.judged(200, 0.3)
        self.assertEqual(v.tally_due(home=self.home), [])

    def test_only_a_refused_merge_counts_toward_the_reasons_for_refusal(self):
        self.judged(50, 0.3)
        self.judged(40, 1.0, kinds_=())
        path = v.tally_file(SLUG, home=self.home)
        with open(path, errors="replace") as f:
            text = f.read()
        with open(path, "w") as f:
            f.write(text.replace('"passed": true, "kinds": []', '"passed": true, "kinds": ["screenshots-missing"]'))
        due = v.tally_due(home=self.home, now=self.t)
        self.assertEqual([(d["passed"] + d["refused"], d["kinds"]) for d in due], [(50, {"no-record": due[0]["refused"]})])

    def test_fewer_pull_requests_than_the_window_never_ask(self):
        self.judged(v.TALLY_WINDOW - 1, 1.0)
        self.assertEqual(v.tally_due(home=self.home, now=self.t + 30 * DAY), [])

    def test_never_asked_the_rate_is_measured_from_when_the_window_first_filled(self):
        self.judged(50, 0.3)
        self.judged(40, 0.3)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])
        self.judged(50, 0.6)
        due = v.tally_due(home=self.home, now=self.t)
        self.assertEqual(len(due), 1)
        d = due[0]
        self.assertEqual((d["repo"], d["why"], d["rate"], d["last_rate"]), (SLUG, "moved", 0.6, 0.3))
        self.assertEqual((d["prs"], d["passed"], d["refused"]), (50, 30, 20))
        self.assertEqual(d["kinds"], {"no-record": 20})

    def test_a_move_of_ten_points_since_the_last_ask_asks(self):
        self.judged(50, 0.3)
        self.asked_file(json.dumps({"schema": v.TALLY_ASKED_SCHEMA, "rate": 0.3, "at": iso(self.t), "prs": 50}), self.t)
        self.judged(50, 0.4)
        due = v.tally_due(home=self.home, now=self.t)
        self.assertEqual([(d["why"], d["rate"], d["last_rate"]) for d in due], [("moved", 0.4, 0.3)])

    def test_a_move_of_less_than_ten_points_asks_nothing(self):
        self.judged(50, 0.3)
        self.asked_file(json.dumps({"schema": v.TALLY_ASKED_SCHEMA, "rate": 0.32, "at": iso(self.t), "prs": 50}), self.t)
        self.judged(50, 0.4)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])

    def test_a_fall_asks_as_a_rise_does(self):
        self.judged(50, 0.6)
        self.asked_file(json.dumps({"schema": v.TALLY_ASKED_SCHEMA, "rate": 0.6, "at": iso(self.t), "prs": 50}), self.t)
        self.judged(50, 0.4)
        self.assertEqual([d["why"] for d in v.tally_due(home=self.home, now=self.t)], ["moved"])

    def test_an_old_count_mark_is_read_as_the_rate_the_tally_showed_when_it_was_written(self):
        # The format before #5226 held only the count asked at. Its time is the file's own, and the
        # rate then is read back from the tally's lines up to that time.
        self.judged(50, 0.3)
        self.asked_file("50", self.t)
        self.judged(50, 0.5)
        due = v.tally_due(home=self.home, now=self.t)
        self.assertEqual([(d["why"], d["rate"], d["last_rate"]) for d in due], [("moved", 0.5, 0.3)])

    def test_an_unreadable_mark_is_read_as_never_asked(self):
        self.judged(50, 0.3)
        self.asked_file("{oops", self.t)
        self.judged(30, 0.3)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])
        self.judged(50, 0.6)
        self.assertEqual([d["last_rate"] for d in v.tally_due(home=self.home, now=self.t)], [0.3])

    def test_held_at_ninety_across_seven_days_asks_with_switch_to_block(self):
        self.judged(50, 0.9)
        self.judged(60, 0.9, every=DAY // 6)
        due = v.tally_due(home=self.home, now=self.t)
        self.assertEqual([(d["why"], d["rate"]) for d in due], [("held", 0.9)])

    def test_held_for_less_than_seven_days_asks_nothing(self):
        self.judged(50, 0.9)
        self.judged(30, 0.9, every=DAY // 6)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])

    def test_a_dip_below_ninety_inside_the_week_asks_nothing(self):
        self.judged(50, 0.9)
        self.judged(50, 0.9, every=DAY // 6)
        self.judged(10, 0.0)
        self.judged(10, 1.0)
        self.judged(50, 0.9)
        self.assertEqual(v.tally_rate(SLUG, home=self.home, at=self.t), 0.9)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])

    def test_marking_records_the_rate_and_time_asked_and_quiets_the_question(self):
        self.judged(50, 0.3)
        self.judged(50, 0.6)
        now = self.t
        self.assertEqual(len(v.tally_due(home=self.home, now=now, mark=True)), 1)
        with open(v.tally_file(SLUG, home=self.home)[:-len(".jsonl")] + ".asked") as f:
            mark = json.load(f)
        self.assertEqual((mark["schema"], mark["rate"], mark["at"], mark["prs"]),
                         (v.TALLY_ASKED_SCHEMA, 0.6, iso(now), 100))
        self.assertEqual(v.tally_due(home=self.home, now=now + 60), [])
        self.judged(50, 0.6)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])

    def test_after_a_held_question_the_next_waits_for_a_whole_week_after_it(self):
        self.judged(50, 0.9)
        self.judged(60, 0.9, every=DAY // 6)
        asked = self.t
        self.assertEqual(len(v.tally_due(home=self.home, now=asked, mark=True)), 1)
        self.judged(20, 0.9, every=DAY // 6)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])
        self.judged(30, 0.9, every=DAY // 6)
        self.assertEqual([d["why"] for d in v.tally_due(home=self.home, now=self.t)], ["held"])

    def test_held_high_with_no_merge_judged_since_is_asked_once_however_long_it_stands(self):
        self.judged(50, 0.9)
        self.judged(60, 0.9, every=DAY // 6)
        asked = self.t
        self.assertEqual(len(v.tally_due(home=self.home, now=asked, mark=True)), 1)
        for week in (1, 2, 3):
            self.assertEqual(v.tally_due(home=self.home, now=asked + week * 7 * DAY + 60), [], "week %d" % week)

    def test_a_repository_in_block_mode_is_measured_and_never_asked_to_switch(self):
        self.judged(50, 0.3)
        self.judged(50, 0.6, mode="block")
        self.assertEqual(v.tally_rate(SLUG, home=self.home), 0.6)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])
        self.judged(110, 1.0, every=DAY // 6, mode="block")
        self.assertEqual(v.tally_rate(SLUG, home=self.home), 1.0)
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])

    def test_a_merge_no_hook_saw_counted_after_the_switch_does_not_bring_the_question_back(self):
        self.judged(50, 0.3)
        self.judged(50, 0.6, mode="block")
        self.judged(1, 1.0, merged_at=iso(T0), need={"decision": "merge", "why": ""})
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])

    def test_the_mode_is_that_of_the_last_merge_whoever_judged_it(self):
        self.judged(50, 0.3)
        self.judged(50, 0.6)
        self.assertEqual([d["why"] for d in v.tally_due(home=self.home, now=self.t)], ["moved"])
        last = self.t
        self.judged(1, 1.0, merged_at=iso(last), mode="block", need={"decision": "merge", "why": ""})
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])
        self.judged(1, 1.0, merged_at=iso(T0), need={"decision": "merge", "why": ""})
        self.assertEqual(v.tally_due(home=self.home, now=self.t), [])
        self.judged(1, 1.0, merged_at=iso(last + 60), need={"decision": "merge", "why": ""})
        self.assertEqual([d["why"] for d in v.tally_due(home=self.home, now=self.t)], ["moved"])

    def test_a_repository_back_in_warn_mode_is_asked_again(self):
        self.judged(50, 0.3)
        self.judged(50, 0.6, mode="block")
        self.judged(1, 1.0)
        self.assertEqual([d["why"] for d in v.tally_due(home=self.home, now=self.t)], ["moved"])

    def test_a_repeated_pull_request_counts_once_with_its_latest_verdict(self):
        for _ in range(7):
            self.add(5)
        self.add(5, passed=True, kinds_=())
        self.assertEqual(v.tally_read(SLUG, home=self.home)[5]["passed"], True)
        self.assertEqual(v.tally_due(home=self.home), [])

    def test_progress_says_the_rate_and_what_it_is_compared_with(self):
        self.judged(10, 0.3)
        p = v.tally_progress(SLUG, home=self.home, now=self.t)
        self.assertEqual((p["judged"], p["rate"]), (10, None))
        self.judged(50, 0.3)
        p = v.tally_progress(SLUG, home=self.home, now=self.t)
        self.assertEqual((p["judged"], p["rate"], p["last_rate"]), (60, 0.3, 0.3))

    def test_a_bad_slug_is_refused(self):
        with self.assertRaises(v.VerificationError) as e:
            v.tally_append("../etc", 1, HEAD, True, [], home=self.home)
        self.assertEqual(e.exception.problems[0][0], "tally-bad-repo")

    def test_an_unreadable_line_is_counted_not_crashed_on(self):
        self.add(1)
        with open(v.tally_file(SLUG, home=self.home), "a") as f:
            f.write("{oops\n")
        self.assertEqual(v.tally_summary(SLUG, home=self.home)["unreadable_lines"], 1)

    def test_a_line_that_is_not_utf8_is_counted_not_crashed_on(self):
        # claude-config#1923: one damaged tally must not stop tally_due for every repository.
        self.add(1)
        with open(v.tally_file(SLUG, home=self.home), "ab") as f:
            f.write(b"{caf\xff\n")
        self.assertEqual(v.tally_summary(SLUG, home=self.home)["unreadable_lines"], 1)

    def test_a_line_with_no_readable_time_is_counted_unreadable(self):
        self.judged(50, 0.3)
        with open(v.tally_file(SLUG, home=self.home), "a") as f:
            f.write(json.dumps({"schema": v.TALLY_SCHEMA, "repo": SLUG, "pr": 999, "head_sha": HEAD,
                                "at": "yesterday", "passed": True, "kinds": []}) + "\n")
        self.assertEqual(v.tally_summary(SLUG, home=self.home)["unreadable_lines"], 1)

    def test_cli_due_and_mark(self):
        self.judged(50, 0.3)
        self.judged(50, 0.6)
        env = dict(os.environ, VERIFICATION_HOME=self.home)
        r = subprocess.run([sys.executable, os.path.join(HERE, "verification.py"), "tally", "due", "--mark"],
                           capture_output=True, text=True, env=env)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(r.stdout)[0]["repo"], SLUG)
        r = subprocess.run([sys.executable, os.path.join(HERE, "verification.py"), "tally", "due"],
                           capture_output=True, text=True, env=env)
        self.assertEqual(json.loads(r.stdout), [])


class UnseenMerges(unittest.TestCase):
    """The tally is written by the gate alone, so a pull request merged on the GitHub website or by a
    tool no hook sees was never in it, and the pass rate that unlocks block mode could read high
    while merges skipped the check (claude-config#5284). The count reads the repository's merged
    pull requests since the tally began and adds each one the gate did not judge at the head that
    merged, as not passed with the kind unseen-merge. GitHub is a function here: nothing is asked."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.now = T0 + 10 * DAY
        self.closed = []     # GitHub's closed pull requests of the repository
        self.areas_at = {BASE: areas_doc(mode="warn")}   # areas.json by commit; a commit not here holds none
        self.broken = {}     # a piece of a call's words: the error that call fails with
        self.listing_text = None   # an answer to the listing written as it is
        self.default = "main"
        self.calls = []
        self.tallied(1, T0)  # the tally begins here

    def tearDown(self):
        self.tmp.cleanup()

    def tallied(self, pr, at, head=HEAD, passed=True, kinds_=()):
        path = v.tally_file(SLUG, home=self.home)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a") as f:
            f.write(json.dumps({"schema": v.TALLY_SCHEMA, "repo": SLUG, "pr": pr, "head_sha": head, "at": iso(at),
                                "passed": passed, "kinds": list(kinds_)}) + "\n")

    def merged(self, pr, at, head=HEAD, base="main", base_sha=BASE, updated=None, merged=True):
        self.closed.append({"number": pr, "merged_at": iso(at) if merged else None,
                            "updated_at": iso(at if updated is None else updated),
                            "head": {"sha": head}, "base": {"ref": base, "sha": base_sha}})

    def gh(self, args):
        self.calls.append(list(args))
        said = " ".join(args)
        for piece, err in self.broken.items():
            if piece in said:
                return 1, "", err
        url = next((a for a in args if a.startswith("repos/")), "")
        if url == "repos/%s" % SLUG:
            return 0, json.dumps({"full_name": SLUG, "default_branch": self.default}), ""
        if url.startswith("repos/%s/pulls?" % SLUG):
            if self.listing_text is not None:
                return 0, self.listing_text, ""
            q = dict(p.split("=", 1) for p in url.split("?", 1)[1].split("&"))
            if (q["state"], q["sort"], q["direction"], q["per_page"]) != ("closed", "updated", "desc", "100"):
                return 1, "", "gh: unexpected listing %r" % url
            rows = sorted((p for p in self.closed if p["base"]["ref"] == q["base"]),
                          key=lambda p: p["updated_at"], reverse=True)
            page = int(q["page"])
            return 0, json.dumps(rows[(page - 1) * 100:page * 100]), ""
        prefix = "repos/%s/contents/%s?ref=" % (SLUG, v.AREAS_PATH)
        if url.startswith(prefix):
            doc = self.areas_at.get(url[len(prefix):])
            if doc is None:
                return 1, "", "gh: Not Found (HTTP 404)"
            return 0, doc if isinstance(doc, str) else json.dumps(doc), ""
        return 1, "", "gh: unexpected call %r" % (args,)

    def count(self, now=None):
        return mc.unseen(SLUG, gh=self.gh, home=self.home, now=self.now if now is None else now)

    def lines(self):
        with open(v.tally_file(SLUG, home=self.home)) as f:
            return [json.loads(line) for line in f if line.strip()]

    def test_a_merge_no_hook_saw_is_added_once_and_one_the_gate_saw_is_left_as_it_was(self):
        self.tallied(7, T0 + DAY, passed=True)
        self.merged(7, T0 + DAY + 60)
        self.merged(8, T0 + 2 * DAY, head=OLD)
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (True, [8]))
        prs = v.tally_read(SLUG, home=self.home)
        self.assertEqual(sorted(prs), [1, 7, 8])
        self.assertEqual((prs[8]["passed"], prs[8]["kinds"], prs[8]["head_sha"], prs[8]["merged_at"]),
                         (False, ["unseen-merge"], OLD, iso(T0 + 2 * DAY)))
        self.assertEqual((prs[7]["passed"], prs[7]["kinds"]), (True, []))
        self.assertEqual([e["pr"] for e in self.lines()], [1, 7, 8])

    def test_a_line_the_gate_writes_while_github_is_read_is_seen_so_its_merge_is_not_counted_too(self):
        self.merged(9, T0 + DAY)
        answer = self.gh

        def gate_writes_meanwhile(args):
            out = answer(args)
            if any("/pulls?" in a for a in args):
                self.tallied(9, T0 + DAY - 30, passed=True)
            return out

        out = mc.unseen(SLUG, gh=gate_writes_meanwhile, home=self.home, now=self.now)
        self.assertEqual((out["ok"], out["added"]), (True, []))
        self.assertEqual([(e["pr"], e["passed"]) for e in self.lines()], [(1, True), (9, True)])

    def test_counting_again_adds_nothing(self):
        self.merged(8, T0 + 2 * DAY)
        self.count()
        out = self.count(self.now + DAY)
        self.assertEqual((out["ok"], out["added"]), (True, []))
        self.assertEqual([e["pr"] for e in self.lines()], [1, 8])

    def test_a_pull_request_the_gate_tallies_later_is_still_one_pull_request(self):
        self.merged(8, T0 + 2 * DAY)
        self.count()
        v.tally_append(SLUG, 8, HEAD, True, [], home=self.home)
        s = v.tally_summary(SLUG, home=self.home)
        self.assertEqual(sorted(s["prs"]), [1, 8])
        self.assertEqual((s["prs"][8]["passed"], s["prs"][8]["kinds"]), (True, []))
        self.assertEqual(v.tally_progress(SLUG, home=self.home)["judged"], 2)
        self.assertEqual(self.count(self.now + DAY)["added"], [])

    def test_a_merge_at_another_head_than_the_gate_judged_was_not_seen(self):
        # The gate judged it at one head, more was pushed, and it merged on the website.
        self.tallied(7, T0 + DAY, head=OLD, passed=True)
        self.merged(7, T0 + 2 * DAY, head=HEAD)
        self.assertEqual(self.count()["added"], [7])
        prs = v.tally_read(SLUG, home=self.home)
        self.assertEqual((prs[7]["passed"], prs[7]["kinds"], prs[7]["head_sha"]), (False, ["unseen-merge"], HEAD))
        self.assertEqual(sorted(prs), [1, 7])

    def test_only_pull_requests_merged_into_the_default_branch_since_the_tally_began_count(self):
        self.merged(2, T0 - DAY, updated=T0 + 3 * DAY)        # merged before the tally began
        self.merged(3, T0 + DAY, base="release")              # merged into another branch
        self.merged(4, T0 + DAY, merged=False)                # closed without merging
        self.merged(5, T0 + DAY)
        out = self.count()
        self.assertEqual(out["added"], [5])
        self.assertIn("base=main", " ".join(self.calls[1]))

    def test_the_default_branch_is_the_one_github_names(self):
        self.default = "trunk"
        self.merged(5, T0 + DAY, base="trunk")
        self.merged(6, T0 + DAY, base="main")
        self.assertEqual(self.count()["added"], [5])

    def test_only_a_merge_whose_base_has_not_opted_in_is_left_out(self):
        self.areas_at["4" * 40] = areas_doc(mode="block")
        self.areas_at["6" * 40] = "{not json"
        self.merged(5, T0 + DAY, base_sha="5" * 40)
        self.merged(6, T0 + DAY, base_sha="4" * 40)
        self.merged(7, T0 + DAY, base_sha="6" * 40)
        self.merged(8, T0 + DAY)
        out = self.count()
        self.assertEqual((out["added"], out["skipped"]), ([6, 7, 8], {"not-opted-in": 1}))
        self.assertEqual({pr: e.get("mode") for pr, e in v.tally_read(SLUG, home=self.home).items()},
                         {1: None, 6: "block", 7: None, 8: None})

    def test_a_listing_github_did_not_answer_for_adds_nothing_and_is_said(self):
        self.merged(8, T0 + DAY)
        before = self.lines()
        self.broken["/pulls?"] = "gh: Server Error (HTTP 502)"
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (False, []))
        self.assertIn("HTTP 502", out["error"])
        self.assertEqual(self.lines(), before)
        st = v.tally_unseen_state(SLUG, home=self.home, now=self.now)
        self.assertEqual(st["state"], "uncounted")
        self.assertIn("HTTP 502", st["error"])

    def test_a_read_that_fails_part_way_adds_none_of_what_it_had_found(self):
        self.merged(8, T0 + DAY, base_sha=BASE)
        self.merged(9, T0 + 2 * DAY, base_sha="7" * 40)
        before = self.lines()
        self.broken["?ref=" + "7" * 40] = "gh: Server Error (HTTP 502)"
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (False, []))
        self.assertEqual(self.lines(), before)

    def test_a_stop_for_the_github_allowance_is_a_failed_read(self):
        self.merged(8, T0 + DAY)
        self.broken["/pulls?"] = "STOPPED FOR THE GITHUB ALLOWANCE: under the floor kept for merges"
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (False, []))
        self.assertIn("ALLOWANCE", out["error"])
        self.assertEqual([e["pr"] for e in self.lines()], [1])

    def test_an_answer_that_is_not_a_list_of_pull_requests_is_a_failed_read(self):
        for answer in ('{"message": "Moved"}', "[", json.dumps([{"number": 8, "merged_at": iso(T0 + DAY)}])):
            self.listing_text = answer
            out = self.count()
            self.assertEqual((out["ok"], out["added"]), (False, []), answer)
        self.assertEqual([e["pr"] for e in self.lines()], [1])

    def test_a_failed_count_after_a_good_one_keeps_what_the_good_one_added(self):
        self.merged(8, T0 + DAY)
        self.count()
        self.broken["/pulls?"] = "gh: Server Error (HTTP 502)"
        self.count(self.now + DAY)
        self.assertEqual([e["pr"] for e in self.lines()], [1, 8])
        st = v.tally_unseen_state(SLUG, home=self.home, now=self.now + DAY)
        self.assertEqual((st["state"], st["through"]), ("uncounted", iso(self.now)))
        self.assertIn("HTTP 502", st["error"])

    def test_the_listing_is_read_page_by_page_back_to_where_the_tally_began_and_no_further(self):
        for n in range(100, 350):
            self.merged(n, T0 + DAY + n, updated=T0 + DAY + n)
        for n in range(350, 600):
            self.merged(n, T0 - DAY - n, updated=T0 - DAY - n)   # older than the tally
        out = self.count()
        self.assertEqual(len(out["added"]), 250)
        pages = [c for c in self.calls if "/pulls?" in " ".join(c)]
        self.assertEqual(len(pages), 3)
        self.assertEqual(len(v.tally_read(SLUG, home=self.home)), 251)

    def test_a_later_count_reads_back_only_to_the_last_one(self):
        for n in range(100, 350):
            self.merged(n, T0 + DAY + n)
        self.count()
        del self.calls[:]
        self.merged(900, self.now + 60)
        out = self.count(self.now + 7 * 3600)
        self.assertEqual(out["added"], [900])
        self.assertEqual(len([c for c in self.calls if "/pulls?" in " ".join(c)]), 1)

    def test_a_listing_longer_than_the_page_limit_is_a_failed_read_never_a_short_count(self):
        for n in range(100, 100 + 100 * mc.UNSEEN_PAGES + 1):
            self.merged(n, T0 + DAY + n)
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (False, []))
        self.assertIn("%d pages" % mc.UNSEEN_PAGES, out["error"])
        self.assertEqual([e["pr"] for e in self.lines()], [1])

    def test_an_unseen_merge_counts_against_the_pass_rate_as_a_merge_with_no_record_does(self):
        for n in range(100, 100 + v.TALLY_WINDOW - 5):
            self.tallied(n, T0 + n, passed=True)
            self.merged(n, T0 + n)
        for n in range(200, 205):
            self.merged(n, T0 + DAY + n)
        self.count()
        self.assertEqual(v.tally_rate(SLUG, home=self.home), (v.TALLY_WINDOW - 5) / v.TALLY_WINDOW)

    def test_a_repository_with_no_tally_is_asked_nothing(self):
        out = mc.unseen("acme/other", gh=self.gh, home=self.home, now=self.now)
        self.assertEqual((out["ok"], out["added"], self.calls), (True, [], []))


class UnseenAccounts(unittest.TestCase):
    """The count reads a repository as whichever signed in account can see it: the active one, and
    where GitHub tells that one the repository is not there or not its to read, each other one by
    its token, the active account never switched. Read as one account alone, a tally of a
    repository another account owns could never be counted."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.now = T0 + 10 * DAY
        self.logins = [("me", True), ("other", False), ("work", False)]   # (login, the active one)
        self.sees = {None: False, "tok-work": True}   # who can read the repository; None is the active account
        self.no_token = set()                         # logins gh hands no token for
        self.refusal = "gh: Not Found (HTTP 404)"
        self.calls = []                               # (token, words) of every call
        path = v.tally_file(SLUG, home=self.home)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(json.dumps({"schema": v.TALLY_SCHEMA, "repo": SLUG, "pr": 1, "head_sha": HEAD, "at": iso(T0),
                                "passed": True, "kinds": []}) + "\n")

    def tearDown(self):
        self.tmp.cleanup()

    def gh(self, args, token=None):
        self.calls.append((token, list(args)))
        if args[:2] == ["auth", "status"]:
            return 0, json.dumps({"hosts": {"github.com": [{"login": l, "active": a} for l, a in self.logins]}}), ""
        if args[:3] == ["auth", "token", "-u"]:
            if args[3] in self.no_token:
                return 1, "", "no oauth token found for github.com account %s" % args[3]
            return 0, "tok-%s\n" % args[3], ""
        if not self.sees.get(token):
            return 1, "", self.refusal
        url = next((a for a in args if a.startswith("repos/")), "")
        if url == "repos/%s" % SLUG:
            return 0, json.dumps({"full_name": SLUG, "default_branch": "main"}), ""
        if "/pulls?" in url:
            return 0, json.dumps([{"number": 8, "merged_at": iso(T0 + DAY), "updated_at": iso(T0 + DAY),
                                   "head": {"sha": OLD}, "base": {"ref": "main", "sha": BASE}}]), ""
        if "/contents/" in url:
            return 0, json.dumps(areas_doc(mode="warn")), ""
        return 1, "", "gh: unexpected call %r" % (args,)

    def count(self):
        return mc.unseen(SLUG, gh=self.gh, home=self.home, now=self.now)

    def reads(self):
        """The token each read of the repository's pull requests and files was made with."""
        return [t for t, a in self.calls if any("/pulls?" in w or "/contents/" in w for w in a)]

    def test_a_repository_the_active_account_cannot_see_is_read_as_the_account_that_can(self):
        out = self.count()
        self.assertEqual((out["ok"], out["added"], out["error"]), (True, [8], None))
        self.assertEqual(self.reads(), ["tok-work", "tok-work"])
        self.assertNotIn("tok-", json.dumps(out))

    def test_the_active_account_reads_alone_when_it_can(self):
        self.sees[None] = True
        self.assertEqual(self.count()["added"], [8])
        self.assertEqual(self.reads(), [None, None])
        self.assertEqual([a for _t, a in self.calls if a[0] == "auth"], [])

    def test_a_repository_no_signed_in_account_can_see_is_a_failed_count_that_says_so(self):
        self.sees = {}
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (False, []))
        self.assertIn("under any signed in account", out["error"])
        self.assertIn("HTTP 404", out["error"])
        self.assertNotIn("tok-", out["error"])
        self.assertEqual(sorted(v.tally_read(SLUG, home=self.home)), [1])
        self.assertEqual(v.tally_unseen_state(SLUG, home=self.home, now=self.now + 1)["state"], "uncounted")

    def test_an_account_gh_hands_no_token_for_is_passed_over(self):
        self.sees = {None: False, "tok-work": True}
        self.no_token = {"other"}
        self.assertEqual(self.count()["added"], [8])
        self.assertNotIn("tok-other", [t for t, _a in self.calls])

    def test_github_not_answering_is_a_failed_read_and_no_other_account_is_asked(self):
        self.refusal = "gh: Server Error (HTTP 502)"
        out = self.count()
        self.assertEqual((out["ok"], out["added"]), (False, []))
        self.assertIn("HTTP 502", out["error"])
        self.assertEqual([a for _t, a in self.calls if a[0] == "auth"], [])

    def test_cli_reads_through_gh_as_the_account_that_can_see_the_repository(self):
        bin_dir = os.path.join(self.tmp.name, "bin")
        os.makedirs(bin_dir)
        gh = os.path.join(bin_dir, "gh")
        listing = json.dumps([{"number": 8, "merged_at": iso(T0 + DAY), "updated_at": iso(T0 + DAY),
                               "head": {"sha": OLD}, "base": {"ref": "main", "sha": BASE}}])
        with open(gh, "w") as f:
            f.write("#!/bin/sh\ncase \"$*\" in\n"
                    "  'auth status'*) echo '{\"hosts\": {\"github.com\": [{\"login\": \"me\", \"active\": true},"
                    " {\"login\": \"work\", \"active\": false}]}}'; exit 0 ;;\n"
                    "  'auth token -u work') echo tok-work; exit 0 ;;\nesac\n"
                    "[ \"$GH_TOKEN\" = tok-work ] || { echo 'gh: Not Found (HTTP 404)' >&2; exit 1; }\n"
                    "case \"$*\" in\n  *pulls*) cat <<'EOF'\n%s\nEOF\n  ;;\n  *contents*) cat <<'EOF'\n%s\nEOF\n  ;;\n"
                    "  *) echo '{\"default_branch\": \"main\"}' ;;\nesac\n"
                    % (listing, json.dumps(areas_doc(mode="warn"))))
        os.chmod(gh, 0o755)
        env = dict(os.environ, VERIFICATION_HOME=self.home, PATH=bin_dir + os.pathsep + os.environ["PATH"],
                   GH_ALLOWANCE_RETRIES="0", GH_ALLOWANCE_STATE_DIR=self.tmp.name)
        env.pop("GH_TOKEN", None)
        r = subprocess.run([sys.executable, os.path.join(HERE, "merge_check.py"), "unseen"],
                           capture_output=True, text=True, env=env)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual([(o["repo"], o["ok"], o["added"]) for o in json.loads(r.stdout)], [(SLUG, True, [8])])
        self.assertNotIn("tok-work", r.stdout + r.stderr)


class UnseenSchedule(unittest.TestCase):
    """When the merges no hook saw are counted: every TALLY_UNSEEN_EVERY_S a repository, sooner after
    a read that failed, and never twice at once. The block mode question waits for a count that is
    running, and says so when the merges could not be counted."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.now = T0 + 30 * DAY
        self.listing = (0, "[]", "")
        self.asked = []
        v.tally_append(SLUG, 1, HEAD, True, [], home=self.home)

    def tearDown(self):
        self.tmp.cleanup()

    def gh(self, args):
        self.asked.append(list(args))
        if any("/pulls?" in a for a in args):
            return self.listing
        return 0, json.dumps({"default_branch": "main"}), ""

    def run_due(self, now):
        return mc.unseen_all(gh=self.gh, home=self.home, now=now)

    def state(self, now):
        return v.tally_unseen_state(SLUG, home=self.home, now=now)["state"]

    def test_a_tally_never_counted_is_due_and_then_waits_out_the_interval(self):
        self.assertEqual(self.state(self.now), "uncounted")
        self.assertEqual([r["repo"] for r in self.run_due(self.now)], [SLUG])
        self.assertEqual(self.state(self.now), "counted")
        self.assertEqual(self.run_due(self.now + v.TALLY_UNSEEN_EVERY_S - 1), [])
        self.assertEqual([r["repo"] for r in self.run_due(self.now + v.TALLY_UNSEEN_EVERY_S)], [SLUG])

    def test_a_failed_read_is_tried_again_sooner_and_not_at_every_call(self):
        self.listing = (1, "", "gh: Server Error (HTTP 502)")
        self.assertEqual([r["ok"] for r in self.run_due(self.now)], [False])
        self.assertEqual(self.run_due(self.now + v.TALLY_UNSEEN_RETRY_S - 1), [])
        self.assertEqual([r["ok"] for r in self.run_due(self.now + v.TALLY_UNSEEN_RETRY_S)], [False])

    def test_a_count_that_has_started_is_not_started_again_until_its_time_is_up(self):
        self.assertEqual(mc.unseen_claim(home=self.home, now=self.now), [SLUG])
        self.assertEqual(self.state(self.now + 1), "counting")
        self.assertEqual(mc.unseen_claim(home=self.home, now=self.now + 1), [])
        # A count that never finished is not waited on for ever.
        late = self.now + v.TALLY_UNSEEN_RUN_S + 1
        self.assertEqual(self.state(late), "uncounted")
        self.assertEqual(mc.unseen_claim(home=self.home, now=late), [SLUG])

    def test_a_count_goes_stale_once_twice_the_interval_has_passed(self):
        self.run_due(self.now)
        self.assertEqual(self.state(self.now + v.TALLY_UNSEEN_FRESH_S), "counted")
        self.assertEqual(self.state(self.now + v.TALLY_UNSEEN_FRESH_S + 1), "uncounted")

    def test_when_the_next_count_is_due_is_kept_for_the_hook_to_read_without_starting_python(self):
        self.run_due(self.now)
        with open(os.path.join(v.tally_dir(self.home), "unseen-next")) as f:
            self.assertEqual(f.read().strip(), str(int(self.now + v.TALLY_UNSEEN_EVERY_S)))
        self.listing = (1, "", "gh: Server Error (HTTP 502)")
        late = self.now + v.TALLY_UNSEEN_EVERY_S
        self.run_due(late)
        with open(os.path.join(v.tally_dir(self.home), "unseen-next")) as f:
            self.assertEqual(f.read().strip(), str(int(late + v.TALLY_UNSEEN_RETRY_S)))

    def fill(self, rate):
        """A window of pull requests judged at `rate` in the last hours before now, on a tally asked
        about at 30% before them."""
        path = v.tally_file(SLUG, home=self.home)
        t = self.now - 2 * 3600
        with open(path, "a") as f:
            for i in range(v.TALLY_WINDOW):
                f.write(json.dumps({"schema": v.TALLY_SCHEMA, "repo": SLUG, "pr": 100 + i, "head_sha": HEAD,
                                    "at": iso(t + i), "passed": (i % 10) < round(rate * 10),
                                    "kinds": [] if (i % 10) < round(rate * 10) else ["no-record"]}) + "\n")
        with open(path[:-len(".jsonl")] + ".asked", "w") as f:
            f.write(json.dumps({"schema": v.TALLY_ASKED_SCHEMA, "rate": 0.3, "at": iso(t - 60), "prs": 50}))

    def test_the_block_mode_question_waits_for_a_count_that_is_running(self):
        self.fill(0.6)
        mc.unseen_claim(home=self.home, now=self.now)
        self.assertEqual(v.tally_due(home=self.home, now=self.now + 1), [])
        mc.unseen(SLUG, gh=self.gh, home=self.home, now=self.now + 2)
        due = v.tally_due(home=self.home, now=self.now + 3)
        self.assertEqual([(d["repo"], d["why"], d["unseen"]["state"]) for d in due], [(SLUG, "moved", "counted")])

    def test_the_question_is_asked_with_the_failure_when_the_merges_could_not_be_counted(self):
        self.fill(0.6)
        self.listing = (1, "", "gh: Server Error (HTTP 502)")
        self.run_due(self.now)
        due = v.tally_due(home=self.home, now=self.now + 1)
        self.assertEqual([d["unseen"]["state"] for d in due], ["uncounted"])
        self.assertIn("HTTP 502", due[0]["unseen"]["error"])

    def test_the_gate_says_when_the_merges_no_hook_saw_could_not_be_counted(self):
        self.listing = (1, "", "gh: Server Error (HTTP 502)")
        mc.unseen_all(gh=self.gh, home=self.home, now=v.time.time())
        f = Fixture(os.path.join(self.tmp.name, "case"))
        f.home = self.home
        f.receipt(RID, HEAD)
        f.areas = areas_doc(mode="warn")
        out = f.judge()
        self.assertIn("could not be counted", out["text"])
        self.assertIn("HTTP 502", out["text"])
        self.listing = (0, "[]", "")
        mc.unseen(SLUG, gh=self.gh, home=self.home, now=v.time.time())
        self.assertNotIn("could not be counted", f.judge()["text"])

    def test_cli_counts_each_repository_due_and_exits_4_when_a_read_failed(self):
        bin_dir = os.path.join(self.tmp.name, "bin")
        os.makedirs(bin_dir)
        gh = os.path.join(bin_dir, "gh")
        with open(gh, "w") as f:
            f.write("#!/bin/sh\ncase \"$*\" in\n  *pulls*) echo 'gh: Server Error (HTTP 502)' >&2; exit 1 ;;\n"
                    "  *) echo '{\"default_branch\": \"main\"}' ;;\nesac\n")
        os.chmod(gh, 0o755)
        env = dict(os.environ, VERIFICATION_HOME=self.home, PATH=bin_dir + os.pathsep + os.environ["PATH"],
                   GH_ALLOWANCE_RETRIES="0", GH_ALLOWANCE_STATE_DIR=self.tmp.name)
        r = subprocess.run([sys.executable, os.path.join(HERE, "merge_check.py"), "unseen"],
                           capture_output=True, text=True, env=env)
        self.assertEqual(r.returncode, 4, r.stdout + r.stderr)
        out = json.loads(r.stdout)
        self.assertEqual([(o["repo"], o["ok"]) for o in out], [(SLUG, False)])
        self.assertIn("HTTP 502", r.stderr)


class UnseenOneAtATime(unittest.TestCase):
    """One count of a repository runs at a time, whoever starts the second: two sessions at once, or
    the hook again once a slow count has outlasted the time it is waited on. The second reads
    nothing and records nothing, and a count that died holds nothing."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.now = T0 + 10 * DAY
        self.calls = []
        self.meanwhile = None   # run once, while the listing is being read
        path = v.tally_file(SLUG, home=self.home)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(json.dumps({"schema": v.TALLY_SCHEMA, "repo": SLUG, "pr": 1, "head_sha": HEAD, "at": iso(T0),
                                "passed": True, "kinds": []}) + "\n")

    def tearDown(self):
        self.tmp.cleanup()

    def gh(self, args):
        self.calls.append(list(args))
        url = next((a for a in args if a.startswith("repos/")), "")
        if "/pulls?" in url:
            if self.meanwhile:
                then, self.meanwhile = self.meanwhile, None
                then()
            return 0, json.dumps([{"number": 8, "merged_at": iso(T0 + DAY), "updated_at": iso(T0 + DAY),
                                   "head": {"sha": OLD}, "base": {"ref": "main", "sha": BASE}}]), ""
        if "/contents/" in url:
            return 0, json.dumps(areas_doc(mode="warn")), ""
        return 0, json.dumps({"full_name": SLUG, "default_branch": "main"}), ""

    def count(self, now=None):
        return mc.unseen(SLUG, gh=self.gh, home=self.home, now=self.now if now is None else now)

    def test_a_second_count_started_beside_a_slow_one_reads_nothing_and_records_nothing(self):
        second = {}

        def started_again():
            asked = len(self.calls)
            # Later than a started count is waited on, as the hook would start it.
            second["out"] = self.count(self.now + v.TALLY_UNSEEN_RUN_S + 1)
            second["asked"] = len(self.calls) - asked

        self.meanwhile = started_again
        out = self.count()
        self.assertEqual((second["out"]["running"], second["out"]["added"], second["asked"]), (True, [], 0))
        self.assertEqual((out["ok"], out["running"], out["added"]), (True, False, [8]))
        self.assertEqual(sorted(v.tally_read(SLUG, home=self.home)), [1, 8])
        mark = v.tally_unseen_read(SLUG, home=self.home)
        self.assertEqual((mark["started"], mark["through"], mark["failed"]), (self.now, self.now, None))

    def test_a_count_another_process_holds_is_left_alone_and_one_that_died_holds_nothing(self):
        holder = children.start(self, [
            sys.executable, "-B", "-c",
            "import sys\nsys.path.insert(0, sys.argv[1])\nimport verification as v\n"
            "lock = v.tally_unseen_lock(sys.argv[2], sys.argv[3])\n"
            "print('held' if lock else 'refused', flush=True)\nsys.stdin.read()\n", HERE, SLUG, self.home],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.assertEqual(holder.stdout.readline().strip(), "held")
        out = self.count()
        self.assertEqual((out["running"], out["added"], self.calls), (True, [], []))
        self.assertEqual(v.tally_unseen_read(SLUG, home=self.home)["started"], None)
        holder.kill()
        holder.wait()
        out = self.count()
        self.assertEqual((out["ok"], out["running"], out["added"]), (True, False, [8]))

    def test_a_count_whose_read_failed_holds_nothing_afterwards(self):
        def broken(args):
            return (1, "", "gh: Server Error (HTTP 502)") if any("/pulls?" in a for a in args) else self.gh(args)

        out = mc.unseen(SLUG, gh=broken, home=self.home, now=self.now)
        self.assertEqual((out["ok"], out["running"]), (False, False))
        out = self.count(self.now + 1)
        self.assertEqual((out["ok"], out["running"], out["added"]), (True, False, [8]))


class UnseenDetached(unittest.TestCase):
    """The hook starts a count it does not wait for. A count still running when the start is left is
    its record's to report; one that ended at once with a failure is said by the start itself."""

    class Proc:
        def __init__(self, rc):
            self.rc = rc

        def wait(self, timeout=None):
            if self.rc is None:
                raise subprocess.TimeoutExpired("count", timeout)
            return self.rc

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name
        self.was = os.environ.get("VERIFICATION_HOME")
        os.environ["VERIFICATION_HOME"] = self.home

    def tearDown(self):
        if self.was is None:
            os.environ.pop("VERIFICATION_HOME", None)
        else:
            os.environ["VERIFICATION_HOME"] = self.was
        self.tmp.cleanup()

    def start(self, rc):
        started = []

        def popen(words, **kw):
            started.append(words)
            return self.Proc(rc)

        with mock.patch.object(mc.subprocess, "Popen", popen):
            out = mc._unseen_command(["--detach", "--repo", SLUG])
        return out, started

    def test_a_count_that_ended_at_once_is_recorded_as_failed_with_its_exit_so_the_question_can_say_why(self):
        self.start(3)
        mark = v.tally_unseen_read(SLUG, self.home)
        self.assertIsNotNone(mark["failed"])
        self.assertIn("exit 3", mark["error"] or "")

    def test_a_count_that_wrote_its_own_failure_keeps_that_reason(self):
        v.tally_unseen_write(SLUG, self.home, started=T0, failed=T0 + 1, error="GitHub said 502")
        self.start(4)
        self.assertEqual(v.tally_unseen_read(SLUG, self.home)["error"], "GitHub said 502")

    def test_a_count_still_running_records_no_failure(self):
        self.start(None)
        self.assertIsNone(v.tally_unseen_read(SLUG, self.home)["failed"])

    def test_a_count_still_running_when_the_start_is_left_is_a_start_that_worked(self):
        rc, started = self.start(None)
        self.assertEqual((rc, len(started)), (0, 1))

    def test_a_count_that_ended_at_once_with_a_failure_fails_the_start(self):
        rc, started = self.start(3)
        self.assertNotEqual(rc, 0)
        self.assertEqual(len(started), 1)

    def test_a_count_that_finished_at_once_is_a_start_that_worked(self):
        rc, _ = self.start(0)
        self.assertEqual(rc, 0)


class Readers(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def test_drives_missing_log_is_no_calls(self):
        self.assertEqual(v.load_drives(RID, home=self.home), [])

    def test_drives_read_every_call(self):
        write(os.path.join(self.home, "kept", RID, "drives.jsonl"),
              '{"at": "x", "area": "invoices", "args": [], "exit": 0}\n\n{"area": "clients", "exit": 2}\n')
        self.assertEqual([(d["area"], d["exit"]) for d in v.load_drives(RID, home=self.home)],
                         [("invoices", 0), ("clients", 2)])

    def test_a_malformed_drive_line_is_named(self):
        write(os.path.join(self.home, "kept", RID, "drives.jsonl"), '{"area": 3, "exit": "no"}\n')
        with self.assertRaises(v.VerificationError) as e:
            v.load_drives(RID, home=self.home)
        self.assertEqual(e.exception.problems[0][0], "drives-bad-line")

    def test_comment_records_keep_order_and_the_area_of_a_broken_block(self):
        bodies = [comment(record()), comment(raw='{"area": "clients"}'), "no blocks here", comment(raw="{x")]
        got = v.comment_records(bodies)
        self.assertEqual([(e["comment"], e["area"], e["record"] is not None) for e in got],
                         [(0, "invoices", True), (1, "clients", False), (3, None, False)])

    def test_parse_comment_is_unchanged_by_sharing_the_block_reader(self):
        out = v.parse_comment(comment(record(), raw="{x"), sha=HEAD)
        self.assertEqual((len(out["records"]), len(out["invalid"]), len(out["matching"])), (1, 1, 1))


RID_BASE = "20261022T225000Z-3333333-d4e5f6"


def with_screens(doc, shots_mode=None):
    doc = json.loads(json.dumps(doc))
    doc["seeds"] = {"demo": {"synthetic": True, "why": "made up invoices from the fixture seed"}}
    doc["areas"][0]["screens"] = [{"name": "list", "path": "/invoices", "seed": "demo"}]
    if shots_mode:
        doc["screenshots"] = {"mode": shots_mode}
    return doc


def publish_block(f, by_the_runner=False):
    """Every picture shot, published through the fake git data API and rendered into the body: by
    hand, or by the runner's own write of the pull request's body (claude-config#5227)."""
    from test_screenshots import FakeGitHub
    areas = v.parse_areas(json.dumps(f.areas))
    req = shots.required_shots(areas, ["invoices"])
    f.receipt(RID_BASE, BASE)
    for r in req:
        write(os.path.join(f.home, "receipts", RID if r["side"] == "head" else RID_BASE, r["name"]),
              "png " + r["name"])
    gh = FakeGitHub()  # it answers for SLUG, the fixture's repository
    if by_the_runner:
        gh.pull(7, BODY, head=HEAD)
        shots.write_section(areas, SLUG, 7, RID_BASE, RID, gh=gh, home=f.home)
        f.view["body"] = gh.pulls[7]["body"]
        m = shots.parse_block(f.view["body"])["manifest"]
    else:
        m = shots.publish(areas, SLUG, 7, RID_BASE, RID, gh=gh, home=f.home)
        f.view["body"] = shots.render_into_body(m, BODY, home=f.home)
    f.listings = {m["commit"]: [r["name"] for r in req]}
    return m


def shot_kinds(out):
    return [p["kind"] for p in out["screenshots"]["problems"]]


class Screenshots(unittest.TestCase):
    """The pictures check (#2516), judged beside the run records, with its own mode and override."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)
        self.f.areas = with_screens(areas_doc())
        self.f.repo = {"full_name": SLUG, "private": False}

    def tearDown(self):
        self.tmp.cleanup()

    def publish_block(self):
        return publish_block(self.f)

    def test_warn_names_every_missing_shot_and_still_allows(self):
        out = self.f.judge()
        self.assertEqual(out["decision"], "allow")
        self.assertTrue(out["passed"], "the run records still pass; the pictures are judged apart")
        self.assertTrue(out["say"], "a warning must reach the session even when the run check is in block mode")
        self.assertEqual([p["kind"] for p in out["screenshots"]["problems"]], ["screenshots-missing"])
        for side in ("base", "head"):
            self.assertIn("invoices list %s 1280 dark" % side, out["text"])
        self.assertIn("warn", out["text"])

    def test_block_mode_refuses_naming_the_override(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        out = self.f.judge()
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("invoices list head 1440 light", out["text"])
        self.assertIn("ALLOW_NO_SCREENSHOTS=1", out["text"])

    def test_the_override_allows_and_says_so(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        self.f.allow_no_screenshots = True
        out = self.f.judge()
        self.assertEqual(out["decision"], "allow")
        self.assertIn("ALLOW_NO_SCREENSHOTS=1", out["text"])
        self.assertTrue(out["screenshots"]["overridden"])

    def test_the_override_does_not_excuse_a_missing_run_record(self):
        self.f.allow_no_screenshots = True
        self.f.comments = []
        self.assertEqual(self.f.judge()["decision"], "refuse")

    def test_a_published_block_passes_and_says_nothing_in_block_mode(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        self.publish_block()
        out = self.f.judge()
        self.assertEqual((out["decision"], out["screenshots"]["problems"], out["say"]), ("allow", [], False))

    def test_the_folder_listing_is_asked_for_then_unreadable_on_the_final_ask(self):
        m = self.publish_block()
        self.f.listings = {}
        out = self.f.judge()
        self.assertEqual(out["need"]["listings"], [{"commit": m["commit"], "folder": m["folder"]}])
        final = self.f.judge(final=True)
        self.assertEqual([p["kind"] for p in final["screenshots"]["problems"]], ["screenshots-github-unreadable"])

    def test_a_listing_github_failed_is_unreadable(self):
        m = self.publish_block()
        self.f.listings = {m["commit"]: None}
        out = self.f.judge()
        self.assertEqual([p["kind"] for p in out["screenshots"]["problems"]], ["screenshots-github-unreadable"])

    def test_the_repository_is_asked_about_only_for_an_images_block(self):
        self.f.repo = None
        self.assertNotIn("need", self.f.judge(), "a merge with no pictures block costs no extra read")
        self.publish_block()
        self.assertTrue(self.f.judge()["need"]["repo"])
        final = self.f.judge(final=True)
        self.assertEqual([p["kind"] for p in final["screenshots"]["problems"]], ["screenshots-github-unreadable"])

    def test_a_failed_read_of_the_repository_is_unreadable_for_an_images_block(self):
        self.publish_block()
        self.f.repo = "fail"
        out = self.f.judge()
        self.assertEqual([p["kind"] for p in out["screenshots"]["problems"]], ["screenshots-github-unreadable"])

    def test_a_block_at_an_older_head_is_judged_by_the_changes_since(self):
        self.publish_block()
        self.f.view["headRefOid"] = OLD
        self.f.receipt(RID_OLD, OLD)
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.pin = "required " + OLD
        self.f.compares = {HEAD: {"status": "ahead", "files": [{"filename": "src/invoices/list.ts"}]}}
        out = self.f.judge()
        self.assertEqual([p["kind"] for p in out["screenshots"]["problems"]], ["screenshots-stale"])

    def test_the_section_the_runner_writes_leaves_block_mode_nothing_to_refuse(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        publish_block(self.f, by_the_runner=True)
        self.assertTrue(self.f.view["body"].startswith(BODY), "the body the pull request had is still there")
        out = self.f.judge()
        self.assertEqual((out["decision"], out["screenshots"]["problems"], out["say"]), ("allow", [], False))

    def test_the_section_the_runner_wrote_for_an_older_head_is_refused_in_block_mode(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        publish_block(self.f, by_the_runner=True)
        self.f.view["headRefOid"] = OLD
        self.f.receipt(RID_OLD, OLD)
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.pin = "required " + OLD
        self.f.compares = {HEAD: {"status": "ahead", "files": [{"filename": "src/invoices/list.ts"}]}}
        out = self.f.judge()
        self.assertEqual((out["decision"], shot_kinds(out)), ("refuse", ["screenshots-stale"]))

    WHY = "stop exited 1 on a Node module type warning, so no base run was taken"

    def owing(self, **said):
        owed = dict({"why": self.WHY, "not_listed": [], "published": False}, **said)
        return dict(record(), pictures={"due": 4, "owed": owed})

    def test_a_record_that_says_pictures_are_owed_is_never_read_as_complete(self):
        self.f.comments = [comment(self.owing())]
        for shots_mode, decision in (("warn", "allow"), ("block", "refuse")):
            with self.subTest(screenshots_mode=shots_mode):
                self.f.areas = with_screens(areas_doc(), shots_mode=shots_mode)
                out = self.f.judge()
                self.assertEqual(kinds(out), [], "the checks all passed, and the pictures are judged apart")
                self.assertEqual(shot_kinds(out), ["screenshots-missing", "screenshots-owed"])
                self.assertEqual((out["decision"], out["say"]), (decision, True))
                self.assertIn(self.WHY, out["text"])
                self.assertIn(RID, out["text"])

    def test_a_record_that_says_pictures_are_owed_is_said_even_once_the_section_is_written(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        self.publish_block()
        self.f.comments = [comment(self.owing())]
        out = self.f.judge()
        self.assertEqual((out["decision"], shot_kinds(out)), ("refuse", ["screenshots-owed"]))
        said = out["screenshots"]["problems"][0]
        self.assertEqual(said["area"], "invoices")
        self.assertIn("record render", said["message"])
        self.assertIn("lists every head picture", said["message"])
        self.assertIn("Where the head run took every one of them and its stop ended clean", said["message"])
        self.assertIn("a head picture it never took cannot be taken once it has stopped", said["message"])
        self.assertIn("a new head run", said["message"])
        self.assertIn("while a run record of this pull request says its pictures are owed", out["text"])
        self.assertNotIn("until this pull request's body carries its screenshots", out["text"])
        self.f.comments.append(comment(dict(record(), pictures={"due": 4, "owed": None})))
        out = self.f.judge()
        self.assertEqual((out["decision"], out["screenshots"]["problems"], out["say"]), ("allow", [], False))

    def test_a_record_that_names_pictures_it_did_not_list_says_how_many(self):
        self.f.comments = [comment(self.owing(not_listed=["invoices__list__head__1440__dark.png",
                                                          "invoices__list__head__1280__dark.png"], published=True))]
        self.publish_block()
        said = self.f.judge()["screenshots"]["problems"]
        self.assertEqual([p["kind"] for p in said], ["screenshots-owed"])
        self.assertIn("2 of its 4", said[0]["message"])

    def test_the_pictures_override_lifts_a_record_that_says_pictures_are_owed(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        self.f.comments = [comment(self.owing())]
        self.f.allow_no_screenshots = True
        out = self.f.judge()
        self.assertEqual((out["decision"], out["screenshots"]["overridden"]), ("allow", True))
        self.assertIn(self.WHY, out["text"])

    def test_a_record_that_says_pictures_are_owed_is_said_where_no_area_declares_screens(self):
        self.f.areas = areas_doc()
        self.f.comments = [comment(self.owing())]
        out = self.f.judge()
        self.assertEqual((out["decision"], shot_kinds(out), out["say"]), ("allow", ["screenshots-owed"], True))

    def test_a_record_from_before_pictures_were_counted_is_judged_as_it_was(self):
        self.f.areas = with_screens(areas_doc(), shots_mode="block")
        self.assertNotIn("pictures", record())
        self.publish_block()
        out = self.f.judge()
        self.assertEqual((out["decision"], kinds(out), out["screenshots"]["problems"]), ("allow", [], []))

    def test_a_record_whose_pictures_do_not_read_is_malformed_and_passes_nothing(self):
        self.publish_block()
        self.f.comments = [comment(dict(record(), pictures={"due": 4, "owed": "later"}))]
        out = self.f.judge()
        self.assertEqual((out["decision"], kinds(out)), ("refuse", ["malformed-record"]))

    def test_warn_tally_carries_the_screenshot_kinds(self):
        self.f.areas = with_screens(areas_doc(mode="warn"))
        self.f.judge()
        self.assertIn("screenshots-missing", v.tally_read(SLUG, home=self.f.home)[7]["kinds"])

    def test_no_screens_anywhere_is_said_unmeasured_in_warn_mode(self):
        self.f.areas = areas_doc(mode="warn")
        out = self.f.judge()
        self.assertIn("Screenshots: unmeasured", out["text"])


# The pictures were taken at one commit and the head has moved on to another, where the run record
# was made, so only the pictures are asked about.
SHOT, NOW = HEAD, OLD
SHOTS_RETRY = "Try the merge again, or take the pictures again at %s: pictures taken at the head need none of" \
              " these reads" % NOW[:7]
CLEAN = (rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS))


class PicturesAfterMerge(unittest.TestCase):
    """Pictures taken before main was merged into the branch (claude-config#3838): a pictured file
    main alone changed is not the pull request's change, by the rule the run records are held to."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)
        self.f.areas = with_screens(areas_doc())
        self.f.repo = {"full_name": SLUG, "private": False}
        publish_block(self.f)
        self.f.view["headRefOid"] = NOW
        self.f.receipt(RID_OLD, NOW)
        self.f.comments = [comment(record(sha=NOW, rid=RID_OLD))]
        self.f.pin = "required " + NOW

    def tearDown(self):
        self.tmp.cleanup()

    def merged(self, then, at_shot, now, at_head, more=()):
        merge_of_main(self.f, [(PATH, then, at_shot, now, at_head)] + list(more), since=SHOT, head=NOW)

    def kept(self, more=(), mains=()):
        """The pull request's change to PATH exactly as the pictures show it, beside `more` files.
        With `mains`, main changed PATH as well and was merged in."""
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *mains), edit(rows(), *OWN, *mains), more=more)

    def stale(self, out, *says, path=PATH):
        self.assertEqual(shot_kinds(out), ["screenshots-stale"])
        for needle in ("and %s changed since in an area they show" % path, "Take them again at " + NOW[:7]) + says:
            self.assertIn(needle, out["text"])

    def unreadable(self, out, *says):
        self.assertEqual(sorted(set(shot_kinds(out))), ["screenshots-github-unreadable"])
        for needle in says + (SHOTS_RETRY,):
            self.assertIn(needle, out["text"])

    def stand(self, out):
        self.assertEqual(shot_kinds(out), [])
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def test_a_merge_of_main_that_changed_a_pictured_file_does_not_make_the_pictures_stale(self):
        self.merged(*CLEAN)
        # The premise: the file changed since the pictures, and the pull request's list names it.
        self.assertEqual([e["filename"] for e in self.f.compares[SHOT]["files"]], [PATH])
        self.assertEqual([e["filename"] for e in self.f.files], [PATH])
        out = self.f.judge(final=True)
        self.assertEqual(shot_kinds(out), [])
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def test_the_pull_requests_own_commits_since_the_pictures_make_them_stale_and_ask_nothing_more(self):
        self.merged(rows(), edit(rows(), *OWN), rows(), edit(rows(), (20, 1, ["const row20 = 2001;"]), OWN[1]))
        own_commits_only(self.f, since=SHOT, head=NOW)
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out)

    def test_the_pull_requests_own_change_as_well_as_the_merge_makes_them_stale(self):
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *own_now, *MAINS))
        self.stale(self.f.judge(final=True))

    def test_a_file_main_did_not_change_is_the_pull_requests_own_change(self):
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        self.merged(rows(), edit(rows(), *OWN), rows(), edit(rows(), *own_now))
        self.stale(self.f.judge(final=True))

    def test_a_mode_the_pull_request_changed_after_the_pictures_makes_them_stale(self):
        self.merged(*CLEAN)
        self.f.modes.update({(SHOT, PATH): PLAIN, (NOW, PATH): EXEC})
        self.stale(self.f.judge(final=True))

    def test_a_pictured_file_missing_from_a_compare_at_githubs_cap_leaves_them_stale(self):
        for side in ((BASE, SHOT), (BASE, NOW), (MB_THEN, MB_NOW)):
            with self.subTest(side=side):
                self.merged(*CLEAN)
                self.f.diffs[side]["files"] = [{"filename": "docs/%03d.md" % i, "status": "modified"}
                                               for i in range(mc.COMPARE_FILES_CAP)]
                self.stale(self.f.judge(final=True))

    def test_a_compare_github_failed_is_unreadable_never_pictures_that_still_stand(self):
        for side in ((BASE, SHOT), (BASE, NOW), (MB_THEN, MB_NOW)):
            with self.subTest(side=side):
                self.merged(*CLEAN)
                self.f.diffs[side] = None
                self.unreadable(self.f.judge(final=True), "HTTP 502",
                                "which say whether the changes since the pictures are its own")
                os.remove(os.path.join(self.f.dir, "compare", "%s...%s.err" % side))

    def test_a_compare_never_answered_is_unreadable_on_the_final_ask(self):
        self.merged(*CLEAN)
        self.f.diffs = {}
        self.unreadable(self.f.judge(final=True), "no answer from GitHub was recorded for the changes from")

    def test_the_modes_github_failed_are_unreadable(self):
        self.merged(*CLEAN)
        self.f.modes = "fail"
        self.unreadable(self.f.judge(final=True), "GitHub could not be read for the mode of " + PATH)

    def test_no_answer_about_whose_change_it_was_is_never_pictures_that_still_stand(self):
        self.merged(*CLEAN)
        real = mc._Verdict.own_changes
        mc._Verdict.own_changes = lambda *a: None
        try:
            for final in (True, False):
                with self.subTest(final=final):
                    self.unreadable(self.f.judge(final=final), "whether the changes since the pictures at %s are this"
                                    " pull request's own could not be told" % SHOT[:7])
        finally:
            mc._Verdict.own_changes = real

    def test_the_pictures_and_a_record_are_asked_about_in_the_same_rounds(self):
        # A record of another area made at the commit the pictures were taken at: what each needs
        # from GitHub is asked for together, so neither waits a round on the other, and the modes of
        # both files travel in the one read.
        other = "src/clients/list.ts"
        self.merged(*CLEAN, more=[(other,) + CLEAN])
        self.f.comments = [comment(record(sha=NOW, rid=RID_OLD), record(area="clients", sha=SHOT, rid=RID))]
        self.f.receipt(RID, SHOT, areas=["invoices", "clients"],
                       drives=({"area": "invoices", "exit": 0}, {"area": "clients", "exit": 0}))
        answers, self.f.diffs = self.f.diffs, {}
        modes, self.f.modes = self.f.modes, None
        self.assertEqual(self.f.judge()["need"]["diffs"], [{"from": BASE, "to": SHOT}, {"from": BASE, "to": NOW}])
        self.f.diffs = {k: answers[k] for k in ((BASE, SHOT), (BASE, NOW))}
        self.assertEqual(self.f.judge()["need"]["diffs"], [{"from": MB_THEN, "to": MB_NOW}])
        self.f.diffs = answers
        out = self.f.judge()
        self.assertEqual({k: val for k, val in out["need"].items() if k != "modes"},
                         {"guides": [], "compares": [], "listings": [], "repo": False, "diffs": []})
        asked = out["need"]["modes"]["variables"]
        self.assertEqual(sorted(val for k, val in asked.items() if k.startswith("p")), sorted([PATH, other]))
        self.f.modes = modes
        out = self.f.judge()
        self.assertNotIn("need", out)
        self.assertEqual((out["problems"], shot_kinds(out), out["decision"]), ([], [], "allow"))

    # A file of a pictured area that the pull request changed when the pictures were taken and no
    # longer changes: the pictures show another patch, though the pull request's list of changed
    # files no longer names the file. The rule is the run records' (Dropped), asked of the pictures.

    def test_a_pictured_file_taken_back_since_the_pictures_makes_them_stale(self):
        self.kept([GONE])
        own_commits_only(self.f, since=SHOT, head=NOW)
        # The premise: the head's list of changed files no longer names it, and nothing else changed.
        self.assertEqual([e["filename"] for e in self.f.files], [PATH])
        self.assertEqual([e["filename"] for e in self.f.compares[SHOT]["files"]], [TOTAL])
        out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
        self.stale(out, path=TOTAL)
        self.assertEqual(out["problems"], [], "the run record was made at the head, so it stands")

    def test_a_pictured_file_taken_back_makes_them_stale_though_main_alone_changed_another(self):
        # Main alone changed PATH, which leaves the pictures standing by itself. The pull request
        # also took back its change to TOTAL after the pictures.
        self.merged(*CLEAN, more=[GONE])
        self.assertEqual([e["filename"] for e in self.f.files], [PATH])
        self.assertEqual([e["filename"] for e in self.f.compares[SHOT]["files"]], [PATH, TOTAL])
        out = self.f.judge(final=True)
        self.stale(out, path=TOTAL)
        self.assertEqual(out["problems"], [])

    def test_a_pictured_file_taken_back_refuses_the_pictures_and_an_older_record_made_with_them(self):
        other = "src/invoices/other.ts"
        self.merged(*CLEAN, more=[(other,) + MAINS_ALONE[1:], GONE])
        self.f.comments = [comment(record(sha=SHOT, rid=RID))]
        out = self.f.judge(final=True)
        self.assertEqual(kinds(out), ["stale-record"])
        self.assertIn(DROPPED % TOTAL, out["text"])
        self.stale(out, path=TOTAL)

    def test_a_pictured_file_main_alone_changed_that_the_pull_request_never_listed_leaves_them_standing(self):
        # The case that must keep passing: nothing was taken back, and main alone changed both
        # pictured files, one the pull request lists and one it never did.
        self.merged(*CLEAN, more=[MAINS_ALONE])
        self.assertEqual([e["filename"] for e in self.f.files], [PATH])
        self.assertEqual([e["filename"] for e in self.f.compares[SHOT]["files"]], [PATH, TOTAL])
        self.stand(self.f.judge(final=True))

    def test_one_compare_is_asked_when_only_a_pictured_file_the_pull_request_does_not_list_changed(self):
        # What it costs after a merge that left the pull request's own pictured files alone: the one
        # compare that says whether the pull request ever changed the file, asked once.
        self.kept([MAINS_ALONE])
        self.assertEqual([e["filename"] for e in self.f.compares[SHOT]["files"]], [TOTAL])
        answers, self.f.diffs, self.f.modes = self.f.diffs, {}, None
        out = self.f.judge()
        self.assertEqual(out["need"], {"guides": [], "compares": [], "listings": [], "repo": False, "modes": None,
                                       "diffs": [{"from": BASE, "to": SHOT}]})
        self.f.diffs = {(BASE, SHOT): answers[(BASE, SHOT)]}
        out = self.f.judge()
        self.assertNotIn("need", out)
        self.stand(out)

    def test_a_file_outside_the_pictured_areas_taken_back_leaves_them_standing_and_asks_nothing(self):
        for path in ("src/clients/list.ts", "docs/notes.md"):
            with self.subTest(path=path):
                self.kept([(path,) + GONE[1:]])
                self.f.diffs, self.f.modes = {}, None
                out = self.f.judge()
                self.assertNotIn("need", out)
                self.stand(out)

    def test_the_patch_at_the_pictures_github_failed_is_unreadable_for_a_file_that_may_have_been_taken_back(self):
        self.kept([MAINS_ALONE])
        self.f.diffs[(BASE, SHOT)] = None
        self.unreadable(self.f.judge(final=True), "HTTP 502",
                        "which say whether the changes since the pictures are its own")

    def test_the_patch_at_the_pictures_never_answered_is_unreadable_on_the_final_ask(self):
        self.kept([MAINS_ALONE])
        self.f.diffs = {}
        self.unreadable(self.f.judge(final=True), "no answer from GitHub was recorded for the changes from")

    def test_a_patch_at_the_pictures_with_no_list_of_files_that_can_be_read_is_unreadable(self):
        for name, change in (("no files field", lambda cmp: cmp.pop("files")),
                             ("files null", lambda cmp: cmp.update(files=None)),
                             ("bare names", lambda cmp: cmp.update(files=[e["filename"] for e in cmp["files"]]))):
            with self.subTest(shape=name):
                self.kept([GONE])
                change(self.f.diffs[(BASE, SHOT)])
                self.unreadable(self.f.judge(final=True), "GitHub's compare of %s with %s gave no list of files that"
                                " can be read, so whether this pull request dropped a change since the pictures"
                                " cannot be told" % (BASE[:7], SHOT[:7]))

    def test_a_patch_at_the_pictures_not_read_as_diverged_leaves_them_stale(self):
        # Whether the file was taken back cannot be told from such a compare, and pictures nobody
        # can vouch for do not stand.
        for status in ("ahead", "behind", "identical", None):
            with self.subTest(status=status):
                self.kept([MAINS_ALONE])
                self.f.diffs[(BASE, SHOT)]["status"] = status
                self.stale(self.f.judge(final=True), path=TOTAL)

    def test_a_list_of_the_changes_since_the_pictures_that_cannot_be_read_is_unreadable_never_nothing_changed(self):
        # The first read the pictures start from, the changes between their commit and the head. In
        # each shape the pull request changed a pictured file after the pictures.
        own_now = ((20, 1, ["const row20 = 2001;"]), OWN[1])
        for shape, change in NO_LIST:
            with self.subTest(shape=shape):
                self.merged(rows(), edit(rows(), *OWN), rows(), edit(rows(), *own_now))
                own_commits_only(self.f, since=SHOT, head=NOW)
                self.assertEqual(self.f.compares[SHOT]["status"], "ahead")
                self.assertEqual([e["filename"] for e in self.f.compares[SHOT]["files"]], [PATH])
                change(self.f.compares[SHOT])
                out = self.f.judge()   # not final: a verdict here means nothing more was asked of GitHub
                self.unreadable(out, "GitHub's compare of %s with the head gave no list of files that can be read,"
                                " so whether a pictured area changed since the pictures cannot be told" % SHOT[:7])
                self.assertEqual(len(shot_kinds(out)), 1)

    def test_no_answer_about_a_file_taken_back_is_never_pictures_that_still_stand(self):
        self.kept([MAINS_ALONE])
        real = mc._Verdict.dropped
        mc._Verdict.dropped = lambda *a: None
        try:
            for final in (True, False):
                with self.subTest(final=final):
                    self.unreadable(self.f.judge(final=final), "whether the changes since the pictures at %s are this"
                                    " pull request's own could not be told" % SHOT[:7])
        finally:
            mc._Verdict.dropped = real


NO_RUN ="Try the merge again: this is a read of GitHub that failed, and no new run replaces it"
NEW_RECEIPT = "Run this area again at %s on this machine: a new run writes a new receipt" % HEAD[:7]


class NextSteps(unittest.TestCase):
    """A refusal for a record or a list that could not be read says what to do next (claude-config#3838)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.made = 0

    def tearDown(self):
        self.tmp.cleanup()

    def fresh(self):
        self.made += 1
        return Fixture(os.path.join(self.tmp.name, str(self.made)))

    def says(self, out, kind, *needles):
        self.assertEqual(kinds(out), [kind])
        for needle in needles:
            self.assertIn(needle, out["text"])

    def test_a_list_github_could_not_be_read_for(self):
        for name, what in (("files", "this pull request's changed files"), ("comments", "this pull request's comments")):
            with self.subTest(name=name, how="failed"):
                f = self.fresh()
                f.save(skip=(name,))
                write(os.path.join(f.dir, name + ".err"), "TLS handshake timeout.")
                self.says(mc.verdict(f.dir, home=f.home), "github-unreadable",
                          "GitHub could not be read for %s: TLS handshake timeout. %s" % (what, NO_RUN))
            with self.subTest(name=name, how="never recorded"):
                f = self.fresh()
                f.save(skip=(name,))
                self.says(mc.verdict(f.dir, home=f.home), "github-unreadable",
                          "no answer from GitHub was recorded for %s. %s" % (what, NO_RUN))
            with self.subTest(name=name, how="not JSON"):
                f = self.fresh()
                f.save()
                write(os.path.join(f.dir, name + ".json"), "<html>502 Bad Gateway</html>")
                out = mc.verdict(f.dir, home=f.home)
                self.says(out, "github-unreadable", "GitHub's answer for %s was not JSON: " % what, ". " + NO_RUN)

    def test_a_head_commit_github_did_not_report(self):
        f = self.fresh()
        f.view["headRefOid"] = ""
        self.says(f.judge(), "github-unreadable", "GitHub did not report this pull request's head commit. " + NO_RUN)

    def test_a_guide_github_could_not_be_read_for(self):
        where = ".claude/verification/guides/invoices.md on main at %s" % BASE[:7]
        f = self.fresh()
        f.save(skip=("guides",))
        write(os.path.join(f.dir, "guides", "invoices.err"), "gh: Server Error (HTTP 502)")
        self.says(mc.verdict(f.dir, home=f.home), "github-unreadable",
                  "GitHub could not be read for its guide %s: gh: Server Error (HTTP 502). %s" % (where, NO_RUN))
        f = self.fresh()
        f.save(skip=("guides",))
        self.says(mc.verdict(f.dir, home=f.home, final=True), "github-unreadable",
                  "no answer from GitHub was recorded for its guide %s. %s" % (where, NO_RUN))

    def test_the_changes_since_an_older_record_github_could_not_be_read_for(self):
        again = RETRY + ": a record made at the head needs none of these reads"

        def older():
            f = self.fresh()
            f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
            f.receipt(RID_OLD, OLD)
            return f
        f = older()
        f.save()
        write(os.path.join(f.dir, "compare", OLD + ".err"), "gh: Server Error (HTTP 502)")
        self.says(mc.verdict(f.dir, home=f.home), "github-unreadable", "GitHub could not be read for the changes since"
                  " its newest record at %s: gh: Server Error (HTTP 502). %s" % (OLD[:7], again))
        self.says(older().judge(final=True), "github-unreadable", "no answer from GitHub was recorded for the changes"
                  " since its newest record at %s. %s" % (OLD[:7], again))
        f = older()
        f.save()
        write(os.path.join(f.dir, "compare", OLD + ".json"), "<html>502 Bad Gateway</html>")
        self.says(mc.verdict(f.dir, home=f.home), "github-unreadable",
                  "GitHub's compare of %s with the head was not JSON: " % OLD[:7], ". " + again)

    def test_a_receipt_that_could_not_be_read(self):
        f = self.fresh()
        write(os.path.join(f.kept(), "receipt.json"), "{not json")
        self.says(f.judge(), "receipt-unreadable", "receipt %s could not be read (" % RID, "). " + NEW_RECEIPT)
        f = self.fresh()
        write(os.path.join(f.kept(), "drives.jsonl"), "{not json\n")
        self.says(f.judge(), "receipt-unreadable", "the drive log of receipt %s could not be read (" % RID,
                  "). " + NEW_RECEIPT)
        f = self.fresh()
        f.render_all = False
        write(os.path.join(f.kept(), "rendered.jsonl"), "{not json\n")
        self.says(f.judge(), "receipt-unreadable", "the rendered record log of receipt %s could not be read (" % RID,
                  "). " + NEW_RECEIPT)

    def test_the_changes_since_the_pictures_github_could_not_be_read_for(self):
        def older():
            f = self.fresh()
            f.areas = with_screens(areas_doc())
            f.repo = {"full_name": SLUG, "private": False}
            publish_block(f)
            f.view["headRefOid"] = NOW
            f.receipt(RID_OLD, NOW)
            f.comments = [comment(record(sha=NOW, rid=RID_OLD))]
            f.pin = "required " + NOW
            return f

        def said(out, *needles):
            self.assertEqual(shot_kinds(out), ["screenshots-github-unreadable"])
            for needle in needles:
                self.assertIn(needle, out["text"])
        f = older()
        f.save()
        write(os.path.join(f.dir, "compare", SHOT + ".err"), "gh: Server Error (HTTP 502)")
        said(mc.verdict(f.dir, home=f.home), "GitHub could not be read for the changes since the pictures at %s: gh:"
             " Server Error (HTTP 502). %s" % (SHOT[:7], SHOTS_RETRY))
        said(older().judge(final=True), "no answer from GitHub was recorded for the changes since the pictures at"
             " %s. %s" % (SHOT[:7], SHOTS_RETRY))
        f = older()
        f.save()
        write(os.path.join(f.dir, "compare", SHOT + ".json"), "<html>502 Bad Gateway</html>")
        said(mc.verdict(f.dir, home=f.home), "GitHub's compare of %s with the head was not JSON: " % SHOT[:7],
             ". " + SHOTS_RETRY)

    def test_a_pictures_block_whose_commit_id_is_no_commit_id_is_malformed_and_no_file_is_read_by_it(self):
        outside = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, outside, True)
        words = "WORDS OF A FILE THE BLOCK NAMED"
        for what, bad, planted in (
                ("starting with a slash", os.path.join(outside, "elsewhere"), lambda f: os.path.join(outside, "elsewhere.err")),
                ("holding ..", "../elsewhere", lambda f: os.path.join(f.dir, "elsewhere.err")),
                ("of the wrong length", HEAD[:39], lambda f: os.path.join(f.dir, "compare", HEAD[:39] + ".err")),
                ("with a line break", HEAD + "\n", lambda f: os.path.join(f.dir, "compare", HEAD + "\n.err"))):
            with self.subTest(what):
                f, _ = self.pictured()
                body = f.view["body"].replace('"head_sha": "%s"' % HEAD, '"head_sha": %s' % json.dumps(bad))
                self.assertNotEqual(body, f.view["body"], "the fixture's block names its commit as this case expects")
                f.view["body"] = body
                f.save()
                os.makedirs(os.path.join(f.dir, "compare"), exist_ok=True)
                write(planted(f), words)
                out = mc.verdict(f.dir, home=f.home, final=True)
                self.assertEqual(shot_kinds(out), ["screenshots-malformed"])
                self.assertIn("is not a commit id", out["text"])
                self.assertIn("Delete the block from the pull request's description by hand, then write it again with"
                              " run_session.py screenshots", out["text"])
                self.assertNotIn(words, out["text"])

    def test_a_pictures_block_not_written_here_is_refused_before_any_file_is_read_on_its_word(self):
        f = self.fresh()
        f.areas = with_screens(areas_doc())
        f.repo = {"full_name": SLUG, "private": False}
        publish_block(f)
        f.view["headRefOid"] = NOW
        f.receipt(RID_OLD, NOW)
        f.comments = [comment(record(sha=NOW, rid=RID_OLD))]
        f.pin = "required " + NOW
        body = f.view["body"].replace('"schema"', ' "schema"', 1)
        self.assertNotEqual(body, f.view["body"])
        f.view["body"] = body
        f.save()
        write(os.path.join(f.dir, "compare", SHOT + ".err"), "WORDS OF THE COMPARE FILE")
        out = mc.verdict(f.dir, home=f.home, final=True)
        self.assertEqual(shot_kinds(out), ["screenshots-edited"])
        self.assertNotIn("WORDS OF THE COMPARE FILE", out["text"])

    def pictured(self):
        f = self.fresh()
        f.areas = with_screens(areas_doc())
        f.repo = {"full_name": SLUG, "private": False}
        return f, publish_block(f)

    def test_whether_the_repository_is_public_github_never_answered(self):
        f, _ = self.pictured()
        f.repo = None
        out = f.judge(final=True)
        self.assertEqual(shot_kinds(out), ["screenshots-github-unreadable"])
        self.assertIn("no answer from GitHub was recorded for whether this repository is public. " + NO_RUN,
                      out["text"])

    def test_the_folder_of_the_pictures_github_never_answered_for(self):
        f, m = self.pictured()
        f.listings = {}
        out = f.judge(final=True)
        self.assertEqual(shot_kinds(out), ["screenshots-github-unreadable"])
        self.assertIn("no answer from GitHub was recorded for %s at %s, so whether its pictures exist cannot be"
                      " told. %s" % (m["folder"], m["commit"][:7], NO_RUN), out["text"])

    def test_whether_the_repository_is_public_github_could_not_be_read_for(self):
        f, _ = self.pictured()
        f.repo = "fail"
        out = f.judge()
        self.assertEqual(shot_kinds(out), ["screenshots-github-unreadable"])
        self.assertIn("whether this repository is public could not be read from GitHub, so whether its pictures may"
                      " be shown here cannot be told. " + NO_RUN, out["text"])

    def test_a_folder_github_answered_for_and_could_not_list_is_not_told_to_try_the_merge_again(self):
        # GitHub's answer may be that the folder is not at that commit, which no second try changes,
        # and the two are not told apart here. The reason GitHub gave is said instead.
        f, m = self.pictured()
        f.listings = {m["commit"]: None}
        out = f.judge()
        self.assertEqual(shot_kinds(out), ["screenshots-github-unreadable"])
        self.assertIn("GitHub could not list %s at %s (gh: Server Error (HTTP 502)), so whether its pictures exist"
                      " cannot be told" % (m["folder"], m["commit"][:7]), out["text"])
        self.assertNotIn("Try the merge again", out["text"])


AREAS_FILE = {"filename": v.AREAS_PATH, "status": "modified"}
NEW = "src/billing/new.ts"
RULES_EXEMPT = [{"glob": "docs/**", "why": "documentation only"},
                {"glob": ".claude/**", "why": "the verification rules themselves"}]


def owning(doc, area, *patterns):
    """`doc` as a pull request's head holds it once `patterns` are added to that area's owns."""
    out = json.loads(json.dumps(doc))
    next(a for a in out["areas"] if a["name"] == area)["owns"] += list(patterns)
    return out


class OwnerInTheSameChange(unittest.TestCase):
    """claude-config#5263: ownership is read at the base, so a pull request cannot exempt its own
    files, with one narrow case. A file the pull request itself adds may be owned by a pattern its
    head's areas.json adds to an area the base already has. Nothing else the head says counts."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)
        self.f.areas = areas_doc(exempt=RULES_EXEMPT)
        self.f.files = [{"filename": "src/invoices/list.ts", "status": "modified"}, AREAS_FILE,
                        {"filename": NEW, "status": "added"}]
        self.f.view["changedFiles"] = 3
        self.f.head_areas = owning(self.f.areas, "invoices", "src/billing/**")

    def tearDown(self):
        self.tmp.cleanup()

    def unowned(self, out):
        self.assertEqual(kinds(out), ["unowned-file"], out["text"])
        return next(p["message"] for p in out["problems"] if p["kind"] == "unowned-file")

    def test_a_file_the_pull_request_adds_is_owned_by_a_pattern_its_head_adds_to_an_area_the_base_has(self):
        out = self.f.judge()
        self.assertEqual(out["problems"], [])
        self.assertEqual((out["passed"], out["decision"], out["touched_areas"]), (True, "allow", ["invoices"]))
        self.assertEqual(out["ownership"], {"unowned": [], "ambiguous": [], "added_owners": {NEW: "invoices"},
                                            "head_not_used": None, "refused": {}})

    def test_the_area_that_takes_the_new_file_is_touched_and_needs_its_own_record(self):
        self.f.head_areas = owning(self.f.areas, "clients", "src/billing/**")
        out = self.f.judge()
        self.assertEqual(out["touched_areas"], ["invoices", "clients"])
        self.assertEqual([(p["kind"], p["area"]) for p in out["problems"]], [("no-record", "clients")])

    def test_a_new_exemption_at_the_head_owns_nothing(self):
        self.f.head_areas = json.loads(json.dumps(self.f.areas))
        self.f.head_areas["exempt"].append({"glob": "src/billing/**", "why": "nothing to check"})
        said = self.unowned(self.f.judge())
        self.assertIn(NEW, said)
        self.assertIn("an exemption this pull request adds", said)

    def test_an_exemption_whose_pattern_the_head_changed_owns_nothing(self):
        self.f.head_areas = json.loads(json.dumps(self.f.areas))
        self.f.head_areas["exempt"][0]["glob"] = "src/billing/**"
        self.assertIn("an exemption this pull request adds", self.unowned(self.f.judge()))

    def test_a_new_area_at_the_head_owns_nothing(self):
        self.f.head_areas = json.loads(json.dumps(self.f.areas))
        self.f.head_areas["areas"].append({"name": "billing", "guide": ".claude/verification/guides/billing.md",
                                           "owns": ["src/billing/**"]})
        out = self.f.judge()
        self.assertIn("the area billing, which this pull request adds", self.unowned(out))
        self.assertEqual(out["touched_areas"], ["invoices"])

    def test_a_file_the_base_already_holds_is_never_owned_by_the_head(self):
        for status in ("modified", "renamed", "changed", "copied", "removed", "unchanged", None):
            with self.subTest(status=status):
                self.f.files[2] = dict({"filename": NEW}, **({"status": status} if status else {}))
                out = self.f.judge()
                self.assertIn(NEW, self.unowned(out))
                self.assertEqual(out["ownership"]["added_owners"], {})

    def test_the_old_path_of_a_rename_is_never_owned_by_the_head(self):
        self.f.files[2] = {"filename": "src/invoices/moved.ts", "previous_filename": NEW, "status": "renamed"}
        self.assertIn(NEW, self.unowned(self.f.judge()))

    def test_a_head_that_does_not_read_or_validate_judges_by_the_base_alone(self):
        for head, why in (("{not json", "areas-not-json"), (json.dumps({"schema": "verification-areas/1"}), "areas-missing-key"),
                          ("fail", "HTTP 502")):
            with self.subTest(head=head):
                self.f.head_areas = head
                if head == "fail" and os.path.exists(os.path.join(self.f.dir, "areas.head.json")):
                    os.remove(os.path.join(self.f.dir, "areas.head.json"))
                said = self.unowned(self.f.judge())
                self.assertIn(NEW, said)
                self.assertIn(why, said)
                self.assertIn("judged alone", said)

    def test_with_no_copy_of_the_head_in_the_bundle_the_base_judges_alone(self):
        self.f.head_areas = None
        self.assertIn(NEW, self.unowned(self.f.judge()))

    def test_a_pattern_the_head_adds_changes_nothing_for_a_file_the_base_holds(self):
        self.f.files.append({"filename": "src/billing/old.ts", "status": "modified"})
        self.f.view["changedFiles"] = 4
        out = self.f.judge()
        said = self.unowned(out)
        self.assertIn("src/billing/old.ts", said)
        self.assertNotIn(NEW, said)
        self.assertEqual(out["ownership"]["unowned"], ["src/billing/old.ts"])

    def test_a_pattern_the_head_adds_never_takes_or_splits_a_file_the_base_gives_an_area(self):
        self.f.head_areas = owning(self.f.areas, "invoices", "src/**")
        self.f.files = [{"filename": "src/invoices/list.ts", "status": "modified"}, AREAS_FILE,
                        {"filename": "src/clients/list.ts", "status": "modified"},
                        {"filename": "src/clients/new.ts", "status": "added"}]
        self.f.view["changedFiles"] = 4
        out = self.f.judge()
        self.assertEqual([(p["kind"], p["area"]) for p in out["problems"]], [("no-record", "clients")])
        self.assertEqual(out["ownership"], {"unowned": [], "ambiguous": [], "added_owners": {}, "head_not_used": None,
                                            "refused": {}})

    def test_two_areas_claiming_the_new_file_at_the_head_is_ambiguous(self):
        self.f.head_areas = owning(self.f.head_areas, "clients", "src/billing/*.ts")
        out = self.f.judge()
        self.assertEqual(kinds(out), ["ambiguous-file"])
        said = out["problems"][0]["message"]
        self.assertIn(NEW, said)
        self.assertIn("this pull request's own", said)
        self.assertEqual(out["ownership"], {"unowned": [], "ambiguous": [NEW], "added_owners": {}, "head_not_used": None,
                                            "refused": {}})

    def test_a_new_file_the_head_gives_an_area_and_also_exempts_is_ambiguous(self):
        self.f.head_areas["exempt"].append({"glob": "src/billing/**", "why": "nothing to check"})
        self.assertEqual(kinds(self.f.judge()), ["ambiguous-file"])

    def test_an_older_record_does_not_outlive_a_file_added_to_its_area_since(self):
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD)
        self.f.compares = {OLD: {"status": "ahead", "files": [{"filename": NEW}]}}
        out = self.f.judge()
        self.assertEqual(kinds(out), ["stale-record"])
        self.assertIn(NEW, out["text"])

    def test_a_new_file_whose_name_reads_as_a_wildcard_is_not_taken(self):
        self.f.files[2] = {"filename": "src/billing/a*b.ts", "status": "added"}
        self.assertIn("src/billing/a*b.ts", self.unowned(self.f.judge()))

    def test_a_new_file_with_no_owner_is_told_it_may_take_one_in_this_pull_request(self):
        self.f.head_areas = self.f.areas
        said = self.unowned(self.f.judge())
        self.assertIn("in this pull request", said)
        self.assertIn("merge_check.py need --repo acme/widget --pr 7", said)
        self.assertNotIn("pull request of its own", said)

    def test_a_file_the_base_holds_with_no_owner_is_still_sent_to_a_pull_request_of_its_own(self):
        self.f.files[2] = {"filename": NEW, "status": "modified"}
        said = self.unowned(self.f.judge())
        self.assertIn("in a pull request of its own", said)
        self.assertNotIn("merge_check.py need", said)


class Cli(unittest.TestCase):
    def test_the_verdict_command_prints_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = Fixture(tmp)
            f.save()
            env = dict(os.environ, VERIFICATION_HOME=f.home)
            r = subprocess.run([sys.executable, os.path.join(HERE, "merge_check.py"), "verdict", f.dir],
                               capture_output=True, text=True, env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(json.loads(r.stdout)["decision"], "allow")

    def test_usage(self):
        r = subprocess.run([sys.executable, os.path.join(HERE, "merge_check.py")], capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)



class Need(unittest.TestCase):
    """merge_check.py need (claude-config#5226): the merge steps of /next-issue and /orchestrate ask
    it whether a pull request needs a verification run before it merges. It gathers what the merge
    check reads and asks the merge check's own judgment, with nothing tallied, so `merge` means the
    gate would accept the run records; a run is needed for each area the judgment faults that a run
    can mend."""

    def test_need_reads_github_through_the_allowance_helper_and_a_stop_is_a_failed_read(self):
        # need() pages a pull request's files and comments, so its reads keep the floor of GitHub
        # allowance merges need; a stop there is a read GitHub did not answer, never no files.
        import types
        calls = []
        fake = types.ModuleType("gh_allowance")

        class Stopped(Exception):
            pass

        def run(args, exe=None, **kw):
            calls.append(list(args))
            if "stop" in args:
                raise Stopped("STOPPED FOR THE GITHUB ALLOWANCE: under the floor")
            return subprocess.CompletedProcess(["gh"] + list(args), 0, "[]", "")

        fake.Stopped, fake.run = Stopped, run
        saved = sys.modules.get("gh_allowance")
        sys.modules["gh_allowance"] = fake
        try:
            self.assertEqual(mc._gh(["api", "repos/o/r/pulls/1/files"]), (0, "[]", ""))
            rc, out, err = mc._gh(["api", "stop"])
        finally:
            if saved is None:
                del sys.modules["gh_allowance"]
            else:
                sys.modules["gh_allowance"] = saved
        self.assertEqual(calls, [["api", "repos/o/r/pulls/1/files"], ["api", "stop"]])
        self.assertNotEqual(rc, 0)
        self.assertIn("STOPPED FOR THE GITHUB ALLOWANCE", err)

    def test_need_asks_for_as_many_rounds_of_reads_as_the_hook_allows(self):
        # need() stands in for the hook's gathering, so a judgment that needs one round more than
        # need() allows would read as unanswered here and as answered at the merge.
        hook = os.path.join(HERE, "..", "..", "..", "hooks", "require-verification-run.sh")
        with open(hook, encoding="utf-8") as f:
            lines = [l for l in f if l.startswith("NEED_ROUNDS=")]
        self.assertEqual(len(lines), 1, lines)
        self.assertEqual(mc.NEED_ROUNDS, int(lines[0].split("=", 1)[1]))

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.f = Fixture(self.tmp.name)  # its receipt home holds this Mac's receipt RID at HEAD
        self.areas = areas_doc(mode="warn")
        self.files = [{"filename": "src/invoices/list.ts", "status": "modified"}]
        self.changed = None  # changedFiles as GitHub reports it; None for len(files)
        self.comments = []
        self.guides = {"invoices": GUIDE, "clients": GUIDE.replace("Invoices", "Clients")}
        self.unanswered = {}
        self.compares = {}  # GitHub's compare of a commit with the head, by that commit
        self.head_areas = None  # the pull request's own areas.json at its head; None for a 404
        # Every file the base commit holds, as GitHub's recursive tree lists them (#5263).
        self.tree = ["src/invoices/list.ts", "src/clients/page.ts", "docs/readme.md", v.AREAS_PATH]
        self.truncated = False
        self.calls = []

    def tearDown(self):
        self.tmp.cleanup()

    def post(self, *records, rendered=True):
        """A comment holding these records, each recorded as record render wrote it unless not."""
        if rendered:
            self.f.rendered(*records)
        self.comments.append(comment(*records))

    def gh(self, args):
        self.calls.append(list(args))
        key = next((k for k in self.unanswered if any(k in a for a in args)), None)
        if key:
            return 1, "", self.unanswered[key]
        if args[:2] == ["pr", "view"]:
            return 0, json.dumps({"baseRefOid": BASE, "headRefOid": HEAD, "number": 7, "baseRefName": "main",
                                  "url": "https://github.com/acme/widget/pull/7", "body": BODY,
                                  "changedFiles": len(self.files) if self.changed is None else self.changed}), ""
        url = next((a for a in args if a.startswith("repos/")), "")
        if url == "repos/%s/contents/%s?ref=%s" % (SLUG, v.AREAS_PATH, BASE):
            if self.areas is None:
                return 1, "", "gh: Not Found (HTTP 404)"
            return 0, json.dumps(self.areas), ""
        if url == "repos/%s/contents/%s?ref=%s" % (SLUG, v.AREAS_PATH, HEAD):
            if self.head_areas is None:
                return 1, "", "gh: Not Found (HTTP 404)"
            return 0, self.head_areas if isinstance(self.head_areas, str) else json.dumps(self.head_areas), ""
        if url == "repos/%s/git/trees/%s?recursive=1" % (SLUG, BASE):
            folders = sorted({p.rsplit("/", i)[0] for p in self.tree for i in range(1, p.count("/") + 1)})
            return 0, json.dumps({"sha": BASE, "truncated": self.truncated,
                                  "tree": [{"path": d, "type": "tree"} for d in folders] +
                                          [{"path": p, "type": "blob"} for p in self.tree]}), ""
        if url == "repos/%s/pulls/7/files?per_page=100" % SLUG:
            return 0, json.dumps(self.files[:1]) + json.dumps(self.files[1:]), ""
        if url == "repos/%s/issues/7/comments?per_page=100" % SLUG:
            return 0, json.dumps([{"body": b} for b in self.comments]), ""
        for sha, answer in self.compares.items():
            if url == "repos/%s/compare/%s...%s" % (SLUG, sha, HEAD):
                return 0, json.dumps(answer), ""
        for a in self.areas["areas"] if self.areas else []:
            if url == "repos/%s/contents/%s?ref=%s" % (SLUG, a["guide"], BASE):
                return 0, self.guides[a["name"]], ""
        return 1, "", "gh: unexpected call %r" % (args,)

    def need(self):
        return mc.need(SLUG, 7, gh=self.gh, home=self.f.home)

    def test_an_area_touched_with_no_record_at_the_head_needs_a_run(self):
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"], out["head"]), ("run", ["invoices"], HEAD))
        self.assertIn("invoices", out["say"])

    def test_a_passing_record_at_the_head_needs_no_run(self):
        self.post(record())
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"], out["passing_at_head"]), ("merge", [], ["invoices"]))

    def test_nothing_is_tallied(self):
        self.need()
        self.assertEqual(v.tally_read(SLUG, home=self.f.home), {})

    def test_a_record_at_an_older_commit_needs_a_run(self):
        self.f.receipt(RID_OLD, OLD)
        self.post(record(sha=OLD, rid=RID_OLD))
        self.compares[OLD] = {"status": "ahead", "total_commits": 1, "files": [{"filename": "src/invoices/list.ts"}],
                              "commits": [{"sha": HEAD, "parents": [{"sha": OLD}]}]}
        out = self.need()
        self.assertEqual(out["run_areas"], ["invoices"])
        self.assertIn("stale-record", out["faults"]["invoices"])

    def test_a_failing_record_at_the_head_needs_a_run(self):
        self.post(record(fail=("C1",)))
        self.assertEqual(self.need()["run_areas"], ["invoices"])

    def test_a_passing_record_whose_receipt_is_not_on_this_mac_needs_a_run(self):
        # The merge check judges a record by its receipt, so need does: merge means the gate accepts.
        self.post(record(rid="20261023T230000Z-3333333-abcdef"), rendered=False)
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"]), ("run", ["invoices"]))
        self.assertIn("receipt-missing", out["faults"]["invoices"])

    def test_a_passing_record_edited_after_render_needs_a_run(self):
        self.post(record(), rendered=False)
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"]), ("run", ["invoices"]))
        self.assertIn("record-not-rendered", out["faults"]["invoices"])

    def test_a_passing_record_whose_receipt_saw_unclean_egress_needs_a_run(self):
        self.f.receipt(RID, HEAD, egress={"verdict": "not-clean", "why": "reached example.com"})
        self.post(record())
        self.assertEqual(self.need()["run_areas"], ["invoices"])

    def test_a_broken_record_newer_than_a_passing_one_needs_a_run(self):
        self.post(record())
        self.comments.append(comment(raw="{not json"))
        self.assertEqual(self.need()["run_areas"], ["invoices"])

    def test_only_the_areas_without_a_passing_record_are_run(self):
        self.files.append({"filename": "src/clients/page.ts", "status": "modified"})
        self.post(record())
        out = self.need()
        self.assertEqual((out["decision"], out["touched_areas"], out["run_areas"]),
                         ("run", ["invoices", "clients"], ["clients"]))

    def test_a_pull_request_touching_no_area_merges_with_no_run(self):
        self.files = [{"filename": "docs/readme.md", "status": "modified"}]
        out = self.need()
        self.assertEqual((out["decision"], out["touched_areas"], out["run_areas"]), ("merge", [], []))

    def test_a_base_with_no_areas_file_is_not_opted_in_and_merges(self):
        self.areas = None
        out = self.need()
        self.assertEqual((out["opted_in"], out["decision"]), (False, "merge"))

    def test_areas_and_guides_are_read_at_the_base_commit(self):
        self.need()
        reads = [a for c in self.calls for a in c if a.startswith("repos/%s/contents/" % SLUG)]
        self.assertTrue(reads and all(r.endswith("?ref=" + BASE) for r in reads), reads)

    def test_a_rename_is_bucketed_by_both_its_paths(self):
        self.files = [{"filename": "docs/list.md", "previous_filename": "src/invoices/list.ts", "status": "renamed"}]
        self.assertEqual(self.need()["run_areas"], ["invoices"])

    def test_every_answer_names_the_pull_request_with_its_noun(self):
        said = [self.need()["say"]]
        self.files = [{"filename": "src/other/thing.ts", "status": "added"}]
        said.append(self.need()["say"])
        self.files = [{"filename": "docs/notes.md", "status": "modified"}]
        said.append(self.need()["say"])
        self.areas = None
        said.append(self.need()["say"])
        for text in said:
            self.assertTrue(text.startswith("Pull request 7 ") or text.startswith("Pull request 7's "), text)

    def test_an_unowned_file_beside_a_touched_area_still_runs_that_area_and_names_the_file(self):
        # run_session.py runs the areas it is given and never buckets, so a file no area owns stops
        # nothing but its own coverage: the owned areas are run, and the ownership fix is owed.
        self.files.append({"filename": "src/other/thing.ts", "status": "added"})
        out = self.need()
        self.assertEqual((out["decision"], out["unowned"], out["run_areas"]), ("run", ["src/other/thing.ts"], ["invoices"]))
        self.assertIn("an owner for src/other/thing.ts", out["say"])

    def test_an_unowned_file_alone_says_the_merge_goes_ahead_unverified(self):
        self.files = [{"filename": "src/other/thing.ts", "status": "added"}]
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"]), ("unverified", []))
        self.assertIn("unverified", out["say"])
        self.assertIn("src/other/thing.ts", out["say"])

    def test_in_block_mode_an_unowned_file_says_the_merge_is_refused_until_it_has_an_owner(self):
        self.areas = areas_doc(mode="block")
        self.files.append({"filename": "src/other/thing.ts", "status": "added"})
        out = self.need()
        self.assertEqual((out["decision"], out["run_areas"]), ("run", ["invoices"]))
        self.assertIn("refuses", out["say"])

    # The tests from here to the model check area: a file the pull request adds takes its owner
    # in the same change, and need() names the area and the pattern (claude-config#5263).

    def lib(self, *new, status="added"):
        """A project whose src/lib is shared out: invoices owns two of its files and clients one.
        The pull request changes `new` and nothing else."""
        self.areas = areas_doc(mode="warn", exempt=RULES_EXEMPT + [{"glob": "src/gen/*.snap", "why": "generated"}])
        self.areas["areas"][0]["owns"] += ["src/lib/money/**"]
        self.areas["areas"][1]["owns"] += ["src/lib/people.ts"]
        self.tree = ["src/invoices/list.ts", "src/invoices/total.ts", "src/clients/page.ts", "src/lib/money/round.ts",
                     "src/lib/money/sum.ts", "src/lib/people.ts", "src/lib/readme.txt", "src/misc/readme.txt",
                     "src/gen/a.snap", "docs/notes.md", "tools/old/run.sh", v.AREAS_PATH]
        self.files = [{"filename": p, "status": status} for p in new]

    def hints(self):
        out = self.need()
        self.assertEqual(sorted(p for h in out["owner_hints"] for p in h["files"]), sorted(out["unowned"]))
        return out, out["owner_hints"]

    def test_the_head_areas_file_is_read_only_for_a_pull_request_that_changes_it(self):
        self.need()
        self.assertFalse([c for c in self.calls if any(a.endswith("?ref=" + HEAD) for a in c)], self.calls)
        self.lib(NEW)
        self.files.append(AREAS_FILE)
        self.head_areas = owning(self.areas, "clients", "src/billing/**")
        self.calls = []
        self.need()
        reads = [a for c in self.calls for a in c if a.endswith("?ref=" + HEAD)]
        self.assertEqual(reads, ["repos/%s/contents/%s?ref=%s" % (SLUG, v.AREAS_PATH, HEAD)])

    def test_a_new_file_owned_at_the_head_by_an_area_the_base_has_runs_that_area(self):
        self.lib(NEW)
        self.files.append(AREAS_FILE)
        self.head_areas = owning(self.areas, "clients", "src/billing/**")
        out = self.need()
        self.assertEqual((out["decision"], out["unowned"], out["run_areas"], out["owner_hints"]), ("run", [], ["clients"], []))
        self.assertEqual(out["added_owners"], {NEW: "clients"})

    def test_a_head_areas_file_that_cannot_be_read_leaves_the_base_to_judge_and_still_answers(self):
        self.lib(NEW)
        self.files.append(AREAS_FILE)
        owned = owning(self.areas, "invoices", "src/billing/**")  # the owner need() would name is there already
        for head, unanswered, why in (("{not json", {}, "areas-not-json"), (None, {}, "HTTP 404"),
                                      (owned, {"?ref=" + HEAD: "gh: Server Error (HTTP 502)"}, "HTTP 502")):
            with self.subTest(head=head, unanswered=unanswered):
                self.head_areas, self.unanswered = head, unanswered
                out = self.need()
                self.assertEqual((out["decision"], out["unowned"], out["added_owners"]), ("unverified", [NEW], {}))
                # A session told only to add the pattern would add what the head already holds, for ever.
                self.assertIn(why, out["head_areas_not_used"])
                hint = out["owner_hints"][0]
                self.assertEqual((hint["area"], hint["pattern"]), ("invoices", "src/billing/**"))
                self.assertIn(why, hint["not_counted"])
                self.assertIn("was not used (", out["say"])
                self.assertIn(why, out["say"])
                self.assertIn("Ask again once that copy reads and validates", out["say"])
                self.assertNotIn('an owner for %s: add "' % NEW, out["say"])
                self.assertIn('then still has no owner: add "src/billing/**" to the owns of area invoices', out["say"])

    def test_a_head_that_was_read_and_used_says_nothing_of_it(self):
        self.lib(NEW)
        self.files.append(AREAS_FILE)
        self.head_areas = self.areas
        out = self.need()
        self.assertEqual((out["head_areas_not_used"], out["refused_owners"], out["owner_hints"][0]["not_counted"]),
                         (None, {}, None))
        self.assertIn('an owner for %s: add "src/billing/**" to the owns of area invoices' % NEW, out["say"])

    def test_an_owner_the_head_gives_through_an_exemption_or_a_new_area_is_said_and_to_be_taken_out(self):
        self.lib(NEW)
        self.files.append(AREAS_FILE)
        exempted = json.loads(json.dumps(self.areas))
        exempted["exempt"].append({"glob": "src/billing/**", "why": "nothing to check"})
        new_area = json.loads(json.dumps(self.areas))
        new_area["areas"].append({"name": "billing", "guide": ".claude/verification/guides/billing.md",
                                  "owns": ["src/billing/**"]})
        for head, why in ((exempted, "an exemption this pull request adds"),
                          (new_area, "the area billing, which this pull request adds")):
            with self.subTest(why=why):
                self.head_areas = head
                out = self.need()
                self.assertEqual(out["unowned"], [NEW])
                self.assertIn(why, out["refused_owners"][NEW])
                self.assertIn(why, out["owner_hints"][0]["not_counted"])
                self.assertIn(why, out["say"])
                self.assertIn("owns nothing until it merges", out["say"])
                self.assertIn('Take it out of there, then: add "src/billing/**" to the owns of area invoices', out["say"])
                self.assertIsNone(out["head_areas_not_used"])

    def test_a_new_file_whose_name_reads_as_a_wildcard_is_never_told_to_add_a_pattern(self):
        wild = "src/billing/a*b.ts"
        self.lib(wild, "src/billing/plain.ts")
        self.files.append(AREAS_FILE)
        self.head_areas = self.areas
        out, hints = self.hints()
        self.assertEqual([(h["files"], h["area"], h["pattern"], h["same_pull_request"]) for h in hints],
                         [([wild], None, None, False), (["src/billing/plain.ts"], "invoices", "src/billing/**", True)])
        self.assertIn("wildcard", hints[0]["reason"])
        # With the folder's pattern at the head the plain file is owned, and the other is still said.
        self.head_areas = owning(self.areas, "invoices", "src/billing/**")
        out, hints = self.hints()
        self.assertEqual((out["unowned"], out["added_owners"]), ([wild], {"src/billing/plain.ts": "invoices"}))
        self.assertIn("wildcard", out["refused_owners"][wild])
        self.assertIn("wildcard", hints[0]["not_counted"])
        self.assertIn("in a pull request of its own", out["say"])
        self.assertNotIn('add "', out["say"])

    def test_the_files_at_the_base_are_listed_only_when_a_file_has_no_owner(self):
        self.need()
        self.assertFalse([c for c in self.calls if any("git/trees" in a for a in c)], self.calls)
        self.lib("src/lib/newthing/a.ts")
        self.calls = []
        self.need()
        trees = [a for c in self.calls for a in c if "git/trees" in a]
        self.assertEqual(trees, ["repos/%s/git/trees/%s?recursive=1" % (SLUG, BASE)])

    def test_a_new_folder_is_given_to_the_area_owning_the_most_files_beside_it(self):
        self.lib("src/lib/newthing/a.ts", "src/lib/newthing/deep/b.ts")
        out, hints = self.hints()
        self.assertEqual(hints, [{"files": ["src/lib/newthing/a.ts", "src/lib/newthing/deep/b.ts"], "area": "invoices",
                                  "pattern": "src/lib/newthing/**", "same_pull_request": True, "majority": True, "not_counted": None,
                                  "reason": "invoices owns 2 of the 3 files an area owns under src/lib"}])
        self.assertIn('add "src/lib/newthing/**" to the owns of area invoices', out["say"])
        self.assertIn("in this pull request", out["say"])
        self.assertNotIn("pull request of its own", out["say"])

    def test_the_owner_named_is_one_the_merge_check_then_accepts(self):
        self.lib("src/lib/newthing/a.ts", "src/lib/newthing/deep/b.ts")
        hint = self.hints()[1][0]
        self.head_areas = owning(self.areas, hint["area"], hint["pattern"])
        self.files.append(AREAS_FILE)
        out = self.need()
        self.assertEqual((out["unowned"], out["owner_hints"], out["run_areas"]), ([], [], ["invoices"]))
        self.assertEqual(sorted(out["added_owners"]), ["src/lib/newthing/a.ts", "src/lib/newthing/deep/b.ts"])

    def test_the_leading_area_of_a_shared_folder_is_named_as_under_half_and_to_be_checked(self):
        # Measured on one real project: a new folder left unowned sat in a folder several areas
        # share, where the leading area owned 40% and 42% of the files. Most is not a majority.
        self.lib("src/lib/newthing/a.ts")
        self.areas["areas"].append({"name": "reports", "guide": ".claude/verification/guides/reports.md",
                                    "owns": ["src/lib/chart.ts"]})
        self.tree.append("src/lib/chart.ts")
        out, hints = self.hints()
        self.assertEqual((hints[0]["area"], hints[0]["pattern"], hints[0]["majority"]),
                         ("invoices", "src/lib/newthing/**", False))
        self.assertEqual(hints[0]["reason"], "invoices owns 2 of the 4 files an area owns under src/lib")
        self.assertIn("no more than half", out["say"])
        self.assertIn("check that against what the files do", out["say"])
        self.assertNotIn('add "src/lib/newthing/**" to the owns of area invoices', out["say"])

    def test_a_hint_that_names_no_area_has_no_majority_to_report(self):
        self.lib("scripts/b.sh")
        self.assertIsNone(self.hints()[1][0]["majority"])

    def test_a_tie_between_areas_names_no_area_and_looks_no_higher(self):
        self.lib("src/lib/newthing/a.ts")
        self.tree.remove("src/lib/money/sum.ts")  # one file each under src/lib; invoices leads under src
        out, hints = self.hints()
        self.assertEqual((hints[0]["area"], hints[0]["pattern"]), (None, "src/lib/newthing/**"))
        self.assertEqual(hints[0]["reason"], "clients and invoices each own 1 of the files an area owns under src/lib, a tie")
        self.assertIn("no area could be placed", out["say"])
        self.assertNotIn("owns of area", out["say"])

    def test_a_folder_with_nothing_owned_beside_it_looks_to_the_folder_above(self):
        self.lib("src/misc/gen/a.ts")
        hint = self.hints()[1][0]
        self.assertEqual((hint["area"], hint["pattern"]), ("invoices", "src/misc/gen/**"))
        self.assertEqual(hint["reason"], "invoices owns 4 of the 6 files an area owns under src")

    def test_exempt_files_beside_it_place_no_area(self):
        self.lib("src/gen/new.ts")
        hint = self.hints()[1][0]
        self.assertEqual((hint["area"], hint["pattern"]), ("invoices", "src/gen/new.ts"))
        self.assertIn("under src", hint["reason"])

    def test_nothing_owned_in_any_folder_above_names_no_area(self):
        self.lib("tools/old/new/a.sh", "scripts/b.sh", "c.sh")
        out, hints = self.hints()
        self.assertEqual([(h["files"], h["area"], h["pattern"]) for h in hints],
                         [(["tools/old/new/a.sh"], None, "tools/old/new/**"), (["scripts/b.sh"], None, "scripts/**"),
                          (["c.sh"], None, "c.sh")])
        self.assertEqual(hints[0]["reason"], "no area owns a file under tools/old or under a folder above it")
        for h in hints[1:]:
            self.assertEqual(h["reason"], "it sits at the top of the repository, where no folder says which area it"
                                          " belongs with")
        self.assertNotIn("owns of area", out["say"])

    def test_a_new_file_in_a_folder_the_base_holds_is_named_by_its_own_path(self):
        self.lib("src/lib/extra.ts")
        hint = self.hints()[1][0]
        self.assertEqual((hint["area"], hint["pattern"], hint["same_pull_request"]), ("invoices", "src/lib/extra.ts", True))

    def test_a_new_folder_holding_a_file_the_base_already_buckets_is_named_file_by_file(self):
        # A pattern for the whole folder would give the exempt file a second bucket once merged.
        self.lib("src/lib/newthing/a.ts", "src/lib/newthing/README.md")
        self.areas["exempt"].append({"glob": "**/*.md", "why": "notes"})
        out, hints = self.hints()
        self.assertEqual(out["unowned"], ["src/lib/newthing/a.ts"])
        self.assertEqual([(h["files"], h["area"], h["pattern"]) for h in hints],
                         [(["src/lib/newthing/a.ts"], "invoices", "src/lib/newthing/a.ts")])

    def test_a_file_the_base_holds_is_sent_to_a_pull_request_of_its_own_with_the_nearest_fit(self):
        self.lib("src/lib/readme.txt", status="modified")
        out, hints = self.hints()
        self.assertEqual(hints, [{"files": ["src/lib/readme.txt"], "area": "invoices", "pattern": "src/lib/readme.txt",
                                  "same_pull_request": False, "majority": True, "not_counted": None,
                                  "reason": "invoices owns 2 of the 3 files an area owns under src/lib"}])
        self.assertIn("in a pull request of its own", out["say"])
        self.assertNotIn("in this pull request", out["say"])

    def test_new_and_held_files_in_one_folder_are_told_apart(self):
        self.lib("src/lib/extra.ts")
        self.files.append({"filename": "src/lib/readme.txt", "status": "modified"})
        hints = self.hints()[1]
        self.assertEqual([(h["files"], h["same_pull_request"]) for h in hints],
                         [(["src/lib/extra.ts"], True), (["src/lib/readme.txt"], False)])

    def test_a_path_no_pattern_can_name_gets_no_pattern(self):
        self.lib("src/lib/a[1].ts", "src/lib/what?.ts")
        brackets, wild = self.hints()[1]
        self.assertEqual((brackets["area"], brackets["pattern"], brackets["same_pull_request"]), (None, None, True))
        self.assertIn("cannot be written as a pattern", brackets["reason"])
        # A name a pattern reads as a wildcard is one the merge check never takes from the head.
        self.assertEqual((wild["area"], wild["pattern"], wild["same_pull_request"]), (None, None, False))
        self.assertIn("wildcard", wild["reason"])

    def test_files_at_the_base_that_cannot_be_listed_name_no_area_and_say_why(self):
        self.lib("src/lib/newthing/a.ts")
        cases = (({"git/trees": "gh: Server Error (HTTP 502)"}, False, "HTTP 502"), ({}, True, "cut its list"))
        for unanswered, truncated, why in cases:
            with self.subTest(why=why):
                self.unanswered, self.truncated = unanswered, truncated
                out, hints = self.hints()
                self.assertEqual((hints[0]["area"], hints[0]["pattern"], hints[0]["same_pull_request"]), (None, None, True))
                self.assertIn(why, hints[0]["reason"])
                self.assertEqual(out["decision"], "unverified")
                self.assertIn("an owner for src/lib/newthing/a.ts", out["say"])
                self.assertIn(why, out["say"])

    def test_a_file_two_buckets_claim_gets_no_hint(self):
        self.lib("src/lib/people.ts", status="modified")
        self.areas["areas"][0]["owns"] += ["src/lib/*.ts"]
        out = self.need()
        self.assertEqual((out["ambiguous"], out["unowned"], out["owner_hints"]), (["src/lib/people.ts"], [], []))
        self.assertIn("one owner for src/lib/people.ts", out["say"])

    def test_a_model_check_area_is_named_and_never_run(self):
        self.guides["invoices"] = MODEL_GUIDE
        out = self.need()
        self.assertEqual((out["decision"], out["model_check_areas"], out["run_areas"]), ("unverified", ["invoices"], []))
        self.assertIn("Model check guides", out["say"])

    def test_an_older_record_whose_area_this_pull_request_left_alone_since_merges(self):
        # As the merge check judges it: what GitHub's compare shows changed since is not the area's.
        self.f.receipt(RID_OLD, OLD)
        self.post(record(sha=OLD, rid=RID_OLD))
        self.compares[OLD] = {"status": "ahead", "total_commits": 1, "files": [{"filename": "docs/notes.md"}],
                              "commits": [{"sha": HEAD, "parents": [{"sha": OLD}]}]}
        self.files.append({"filename": "docs/notes.md", "status": "modified"})
        out = self.need()
        self.assertEqual((out["decision"], out["passing_at_head"]), ("merge", ["invoices"]), out["say"])

    def test_github_unreadable_is_refused_never_read_as_no_run(self):
        for what in ("pulls/7/files", "issues/7/comments", "areas.json", "guides/invoices.md"):
            self.unanswered = {what: "gh: Server Error (HTTP 502)"}
            with self.assertRaises(v.VerificationError) as e:
                self.need()
            self.assertEqual(e.exception.problems[0][0], "github-unreadable", what)
            self.assertIn("HTTP 502", e.exception.problems[0][1])

    def test_a_404_on_the_files_or_comments_is_unreadable_never_no_files(self):
        for what in ("pulls/7/files", "issues/7/comments"):
            self.unanswered = {what: "gh: Not Found (HTTP 404)"}
            with self.assertRaises(v.VerificationError) as e:
                self.need()
            self.assertEqual(e.exception.problems[0][0], "github-unreadable", what)

    def test_a_list_of_files_cut_short_is_refused(self):
        self.changed = len(self.files) + 1
        with self.assertRaises(v.VerificationError) as e:
            self.need()
        self.assertEqual(e.exception.problems[0][0], "files-incomplete")

    def test_a_pull_request_whose_head_is_unreported_is_refused(self):
        real = self.gh
        self.gh = lambda args: (0, json.dumps({"baseRefOid": BASE, "headRefOid": ""}), "") if args[:2] == ["pr", "view"] else real(args)
        with self.assertRaises(v.VerificationError) as e:
            self.need()
        self.assertEqual(e.exception.problems[0][0], "github-unreadable")

    def test_invalid_base_areas_are_refused(self):
        self.areas = {"schema": "verification-areas/1"}
        with self.assertRaises(v.VerificationError) as e:
            self.need()
        self.assertEqual(e.exception.problems[0][0], "base-areas-invalid")

    def test_the_merge_steps_of_next_issue_and_orchestrate_ask_before_they_merge(self):
        skills = os.path.dirname(os.path.dirname(HERE))
        home = "When a session merges a pull request"
        with open(os.path.join(skills, "verification-guides", "SKILL.md")) as f:
            self.assertIn("### " + home, f.read())
        for skill in ("next-issue", "orchestrate"):
            with open(os.path.join(skills, skill, "SKILL.md")) as f:
                text = f.read()
            # assertTrue, so a failure names the skill rather than printing its whole text.
            self.assertTrue(home in text, "%s does not point at %r" % (skill, home))
            self.assertTrue("merge_check.py need" in text, "%s does not name merge_check.py need" % skill)
        with open(os.path.join(skills, "next-issue", "SKILL.md")) as f:
            merge_row = next(l for l in f if l.startswith("1. **merge**"))
        self.assertTrue("merge_check.py need" in merge_row, "section 3's merge command does not ask need first")

    def test_the_skill_names_the_keys_a_session_adds_an_owner_from(self):
        self.lib("src/lib/newthing/a.ts")
        out = self.need()
        with open(os.path.join(os.path.dirname(HERE), "SKILL.md")) as f:
            text = f.read()
        for key in ("owner_hints", "added_owners", "head_areas_not_used", "refused_owners"):
            self.assertIn(key, out)
            self.assertTrue("`%s`" % key in text, "SKILL.md does not name %s" % key)
        for key in ("files", "area", "pattern", "reason", "same_pull_request", "majority", "not_counted"):
            self.assertIn(key, out["owner_hints"][0])
            self.assertTrue("`%s`" % key in text, "SKILL.md does not name a hint's %s" % key)

    def test_cli_prints_the_answer_through_gh(self):
        self.post(record())
        with tempfile.TemporaryDirectory() as tmp:
            answers = os.path.join(tmp, "answers.json")
            with open(answers, "w") as f:
                json.dump({"pr view": self.gh(["pr", "view"])[1],
                           "areas.json?ref=": json.dumps(areas_doc(mode="warn")),
                           "pulls/7/files": json.dumps(self.files),
                           "issues/7/comments": json.dumps([{"body": b} for b in self.comments]),
                           "invoices.md?ref=": GUIDE}, f)
            fake = os.path.join(tmp, "bin", "gh")
            write(fake, "#!%s\nimport json, sys\nargs = ' '.join(sys.argv[1:])\n"
                        "for k, out in json.load(open(%r)).items():\n"
                        "    if k in args:\n        sys.stdout.write(out)\n        sys.exit(0)\n"
                        "sys.stderr.write('gh: Not Found (HTTP 404)')\nsys.exit(1)\n" % (sys.executable, answers))
            os.chmod(fake, 0o755)
            state = os.path.join(tmp, "allowance")
            os.mkdir(state)
            env = dict(os.environ, PATH=os.path.dirname(fake) + os.pathsep + os.environ.get("PATH", ""),
                       VERIFICATION_HOME=self.f.home, GH_ALLOWANCE_RETRIES="0", GH_ALLOWANCE_STATE_DIR=state)
            cli = [sys.executable, os.path.join(HERE, "merge_check.py"), "need", "--repo"]
            r = subprocess.run(cli + [SLUG, "--pr", "7"], capture_output=True, text=True, env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(json.loads(r.stdout)["decision"], "merge")
            # The run's allowance files are kept in this test's own folder, never the Mac's TMPDIR.
            self.assertTrue(glob.glob(os.path.join(state, "gh-allowance-stop.*")), os.listdir(state))
            r = subprocess.run(cli + ["../x", "--pr", "7"], capture_output=True, text=True, env=env)
            self.assertEqual(r.returncode, 4, r.stderr)
            r = subprocess.run(cli + [SLUG, "--pr", "²"], capture_output=True, text=True, env=env)
            self.assertEqual(r.returncode, 2, r.stderr)


class NeedModes(OlderRecord, unittest.TestCase):
    """need() asks GitHub for the file modes with the GraphQL document written on the command line
    (claude-config#5308), where the guard on gh reads it and sees it merges nothing. A document read
    from a file names no pull request, so the guard held that read as a possible merge."""

    MODES_CALL = re.compile(r"c(\d+):object\(oid:\$c\1\)\{\.\.\. on Commit\{oid ((?:f\d+:file\(path:\$p\d+\)"
                            r"\{path mode type\} ?)*)\}\}")

    def setUp(self):
        super().setUp()
        self.f.rendered(record(sha=OLD, rid=RID_OLD))
        self.calls = []
        self.fail_batch = None  # which modes call (counted from 1) GitHub fails, or answers with batch_text
        self.batch_text = None

    def asked(self, args):
        """The (commit, path) pairs a modes call asks for, read from its query and variables as
        GitHub reads them: each commit's object holds the files asked at it."""
        fields = dict(args[i + 1].split("=", 1) for i, a in enumerate(args) if a == "-f")
        out = set()
        for c, body in self.MODES_CALL.findall(fields["query"]):
            for p in re.findall(r"file\(path:\$p(\d+)\)", body):
                out.add((fields["c" + c], fields["p" + p]))
        return out

    def modes_calls(self):
        return [c for c in self.calls if c[:2] == ["api", "graphql"]]

    def gh(self, args):
        self.calls.append(list(args))
        f = self.f
        if args[:2] == ["pr", "view"]:
            return 0, json.dumps(f.view), ""
        if args[:2] == ["api", "graphql"]:
            n = len(self.modes_calls())
            if n == self.fail_batch and self.batch_text is None:
                return 1, "", "gh: Server Error (HTTP 502)"
            if n == self.fail_batch:
                return 0, self.batch_text, ""
            return 0, json.dumps(modes_answer({k: f.modes[k] for k in self.asked(args) if k in f.modes})), ""
        url = next((a for a in args if a.startswith("repos/")), "")
        if url == "repos/%s/contents/%s?ref=%s" % (SLUG, v.AREAS_PATH, BASE):
            return 0, json.dumps(f.areas), ""
        if url == "repos/%s/pulls/7/files?per_page=100" % SLUG:
            return 0, json.dumps(f.files), ""
        if url == "repos/%s/issues/7/comments?per_page=100" % SLUG:
            return 0, json.dumps([{"body": b} for b in f.comments]), ""
        for a in f.areas["areas"]:
            if url == "repos/%s/contents/%s?ref=%s" % (SLUG, a["guide"], BASE):
                return 0, f.guides[a["name"]], ""
        for sha, answer in f.compares.items():
            if url == "repos/%s/compare/%s...%s" % (SLUG, sha, HEAD):
                return 0, json.dumps(answer), ""
        for (a, b), answer in f.diffs.items():
            if url == "repos/%s/compare/%s...%s" % (SLUG, a, b):
                return 0, json.dumps(answer), ""
        return 1, "", "gh: unexpected call %r" % (args,)

    def need(self, limit=None):
        if limit is None:
            return mc.need(SLUG, 7, gh=self.gh, home=self.f.home)
        saved, mc.MODES_ARGS_MAX = mc.MODES_ARGS_MAX, limit
        try:
            return mc.need(SLUG, 7, gh=self.gh, home=self.f.home)
        finally:
            mc.MODES_ARGS_MAX = saved

    def two_areas(self):
        other = "src/clients/list.ts"
        self.merged(rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS),
                    more=[(other, rows(), edit(rows(), *OWN), edit(rows(), *MAINS), edit(rows(), *OWN, *MAINS))])
        self.f.comments = [comment(record(sha=OLD, rid=RID_OLD), record(area="clients", sha=OLD, rid=RID_OLD))]
        self.f.receipt(RID_OLD, OLD, areas=["invoices", "clients"],
                       drives=({"area": "invoices", "exit": 0}, {"area": "clients", "exit": 0}))
        self.f.rendered(record(sha=OLD, rid=RID_OLD), record(area="clients", sha=OLD, rid=RID_OLD))
        return {(c, p) for c in (MB_THEN, OLD, MB_NOW, HEAD) for p in (PATH, other)}

    @staticmethod
    def size(args):
        return sum(len(a.encode("utf-8")) + 1 for a in args)

    def one_file_a_read(self, wanted):
        """A limit that holds the words asking for any one file's four commits and not for two files."""
        limit = max(self.size(mc._modes_args(mc._modes_request(SLUG, {w for w in wanted if w[1] == p})))
                    for p in {p for _, p in wanted})
        self.assertGreater(self.size(mc._modes_args(mc._modes_request(SLUG, wanted))), limit)
        return limit

    def test_the_modes_query_is_sent_on_the_command_line_and_answered_as_before(self):
        self.clean_merge()
        out = self.need()
        calls = self.modes_calls()
        self.assertEqual(len(calls), 1, self.calls)
        args = calls[0]
        self.assertNotIn("--input", args)
        self.assertFalse([a for a in args if a.startswith("@") or "=@" in a], args)
        self.assertTrue(all(args[i] == "-f" for i in range(2, len(args), 2)), args)
        query = [a for a in args if a.startswith("query=")]
        self.assertEqual(len(query), 1, args)
        self.assertTrue(query[0].startswith("query=query("), query)
        self.assertIn("owner=acme", args)
        self.assertIn("name=widget", args)
        self.assertEqual(self.asked(args), {(c, PATH) for c in (MB_THEN, OLD, MB_NOW, HEAD)})
        self.assertEqual((out["decision"], out["run_areas"], out["faults"]), ("merge", [], {}))

    def test_a_mode_the_answer_reports_changed_makes_the_record_stale_as_before(self):
        self.clean_merge()
        self.modes(PLAIN, PLAIN, PLAIN, EXEC)
        out = self.need()
        self.assertEqual(out["run_areas"], ["invoices"])
        self.assertIn("stale-record", out["faults"]["invoices"])

    def test_a_query_too_long_for_one_call_is_sent_in_several_that_ask_for_every_mode_once(self):
        wanted = self.two_areas()
        limit = self.one_file_a_read(wanted)
        out = self.need(limit=limit)
        calls = self.modes_calls()
        self.assertEqual(len(calls), 2)
        for args in calls:
            self.assertLessEqual(self.size(args), limit)
        asked = [self.asked(args) for args in calls]
        self.assertEqual(set().union(*asked), wanted)
        self.assertEqual(sum(len(a) for a in asked), len(wanted))
        self.assertEqual((out["decision"], out["run_areas"]), ("merge", []))

    def test_a_mode_changed_in_the_second_of_two_reads_makes_the_record_stale(self):
        # Files are asked in the order of their paths, so the later path is in the second read.
        wanted = self.two_areas()
        later = max(p for _, p in wanted)
        self.modes(PLAIN, PLAIN, PLAIN, EXEC, path=later)
        out = self.need(limit=self.one_file_a_read(wanted))
        self.assertEqual(len(self.modes_calls()), 2)
        self.assertIn(later, {p for _, p in self.asked(self.modes_calls()[1])})
        self.assertEqual(out["run_areas"], ["invoices"] if later == PATH else ["clients"])

    def test_one_modes_call_that_fails_is_a_failed_read(self):
        wanted = self.two_areas()
        self.fail_batch = 2
        with self.assertRaises(v.VerificationError) as e:
            self.need(limit=self.one_file_a_read(wanted))
        self.assertEqual(len(self.modes_calls()), 2)
        self.assertIn("HTTP 502", str(e.exception.problems))

    def test_one_modes_call_answering_an_error_is_refused_as_one_answer_would_be(self):
        wanted = self.two_areas()
        self.fail_batch = 2
        self.batch_text = json.dumps({"data": None, "errors": [{"message": "Something went wrong"}]})
        with self.assertRaises(v.VerificationError) as e:
            self.need(limit=self.one_file_a_read(wanted))
        self.assertIn("reported an error", str(e.exception.problems))

    def test_the_largest_realistic_ask_is_cut_into_calls_under_the_limit(self):
        # An area's record is judged against GitHub's compares, which list at most COMPARE_FILES_CAP
        # files, so an area asks at most that many files at its four commits. Here ten areas at ten
        # different record commits, every path long, all asked in one pass.
        wanted = set()
        for area in range(10):
            commits = ["%040x" % (area * 4 + k + 1) for k in range(3)] + [HEAD]
            for n in range(mc.COMPARE_FILES_CAP):
                path = "src/area%d/%s/file%03d.ts" % (area, "deeply/nested/folder/" * 6, n)
                wanted |= {(c, path) for c in commits}
        calls = mc._modes_calls(SLUG, sorted(wanted))
        self.assertGreater(len(calls), 1)
        got = set()
        for args in calls:
            self.assertLessEqual(self.size(args), mc.MODES_ARGS_MAX)
            got |= self.asked(args)
        self.assertEqual(got, wanted)
        self.assertEqual(mc._modes_calls(SLUG, [(HEAD, PATH)]),
                         [mc._modes_args(mc._modes_request(SLUG, [(HEAD, PATH)]))])

    def test_a_path_holding_a_byte_that_is_not_utf8_is_measured_not_raised_on(self):
        # A file name git holds as bytes that are not UTF-8 reaches Python as a lone surrogate.
        odd = "src/caf\udce9.ts"
        wanted = [(HEAD, PATH), (HEAD, odd)]
        calls = mc._modes_calls(SLUG, wanted)
        got = set()
        for args in calls:
            got |= self.asked(args)
        self.assertEqual(got, set(wanted))


if __name__ == "__main__":
    unittest.main()
