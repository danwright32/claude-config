"""Tests for verification.py, the one shared reader of every verification file (claude-config#1528).

The merge check of #1529 parses records, buckets files and reads guides through this same module,
so each refusal here is one that check inherits. Every refusal is seen on a fixture built to trip
it, and its kind is asserted, because distinct causes must stay distinct messages (L11).
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import verification as v  # noqa: E402

SHA = "0123456789abcdef0123456789abcdef01234567"
OTHER_SHA = "fedcba9876543210fedcba9876543210fedcba98"
RECEIPT_ID = "20261022T230000Z-0123456-a1b2c3"

GUIDE = """# Invoices verification guide

## Roles
An owner with two clients and one sent invoice.

## Reach
Open /invoices from the sidebar.

## State setup
Seed the demo dataset.

## Checks
- [C1] The list shows every sent invoice with its client name.
- [C2] Opening an invoice shows its line items and total.
- [C3] A draft can be sent and then reads as sent.

## Known traps
The list is cached for a minute after a send.
"""


def areas_doc(**over):
    doc = {
        "schema": "verification-areas/1",
        "mode": "warn",
        "url": "http://127.0.0.1:4173",
        "commands": {
            "serve": "pnpm preview --port 4173",
            "ready": "curl -fsS http://127.0.0.1:4173/ >/dev/null",
            "stop": "true",
            "drive": "node scripts/verify-drive.mjs",
        },
        "areas": [
            {"name": "invoices", "guide": ".claude/verification/guides/invoices.md",
             "owns": ["src/routes/invoices/**", "src/api/invoices.ts"]},
            {"name": "clients", "guide": ".claude/verification/guides/clients.md",
             "owns": ["src/routes/clients/**"]},
        ],
        "exempt": [{"glob": "docs/**", "why": "documentation only"}],
    }
    doc.update(over)
    return doc


def native_only_doc(**over):
    """areas.json for a native app (claude-config#2951): one area pictured by an offscreen test, one
    with no screens, and no url, serve or ready."""
    doc = areas_doc(**over)
    del doc["url"]
    del doc["commands"]["serve"]
    del doc["commands"]["ready"]
    doc.update(over)
    doc["commands"]["native_shot"] = "xcodebuild test -only-testing:\"$VERIFICATION_SHOT_TEST\""
    doc["seeds"] = {"demo": {"synthetic": True, "why": "made up for the fixture"}}
    doc["areas"][0]["screens"] = [{"name": "list", "test": "AppHostedTests/VerificationScreens",
                                   "frame": "invoice-list", "seed": "demo"}]
    return doc


def kinds_of(err):
    return sorted({p[0] for p in err.problems})


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


class AreasTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name
        write(os.path.join(self.root, ".claude/verification/guides/invoices.md"), GUIDE)
        write(os.path.join(self.root, ".claude/verification/guides/clients.md"), GUIDE)

    def tearDown(self):
        self.tmp.cleanup()

    def load(self, doc):
        return v.parse_areas(json.dumps(doc), root=self.root)

    def refused(self, doc_or_text, kind):
        text = doc_or_text if isinstance(doc_or_text, str) else json.dumps(doc_or_text)
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_areas(text, root=self.root)
        self.assertIn(kind, kinds_of(cm.exception), cm.exception.problems)
        return cm.exception

    def test_a_good_file_loads_with_defaults(self):
        areas = self.load(areas_doc())
        self.assertEqual([a["name"] for a in areas["areas"]], ["invoices", "clients"])
        self.assertEqual(areas["timeouts"]["max_run_s"], 3600)
        self.assertEqual(areas["mode"], "warn")

    def test_missing_file_is_its_own_cause(self):
        with self.assertRaises(v.VerificationError) as cm:
            v.load_areas(os.path.join(self.root, "nope.json"))
        self.assertEqual(kinds_of(cm.exception), ["areas-missing"])
        self.assertEqual(cm.exception.code, 3)

    def test_not_json(self):
        err = self.refused('{"schema": ', "areas-not-json")
        self.assertEqual(err.code, 4)

    def test_not_an_object(self):
        self.refused("[]", "areas-not-object")

    def test_unsupported_schema(self):
        self.refused(areas_doc(schema="verification-areas/2"), "areas-schema-unsupported")

    def test_missing_key_names_the_key(self):
        doc = areas_doc()
        del doc["commands"]
        err = self.refused(doc, "areas-missing-key")
        self.assertIn("commands", " ".join(m for _, m in err.problems))

    def test_each_command_is_required(self):
        for name in ("serve", "ready", "stop", "drive"):
            doc = areas_doc()
            del doc["commands"][name]
            err = self.refused(doc, "areas-missing-key")
            self.assertIn("commands." + name, " ".join(m for _, m in err.problems))

    def test_a_web_project_still_needs_its_url_and_says_so_as_before(self):
        doc = areas_doc()
        del doc["url"]
        err = self.refused(doc, "areas-missing-key")
        self.assertEqual(kinds_of(err), ["areas-missing-key"])
        self.assertIn("missing key: url", " ".join(m for _, m in err.problems))

    def test_an_all_native_project_runs_with_no_url_serve_or_ready(self):
        # claude-config#2951: a native app has nothing to serve, so the three are optional.
        # The second area declares no screens at all and so is neither web nor native.
        areas = self.load(native_only_doc())
        self.assertNotIn("url", areas)
        self.assertNotIn("serve", areas["commands"])
        self.assertNotIn("ready", areas["commands"])
        self.assertFalse(v.serves(areas))

    def test_an_all_native_project_may_still_serve_with_all_three(self):
        doc = native_only_doc(url="http://127.0.0.1:4173")
        doc["commands"].update(serve="python3 mock_api.py", ready="curl -fsS http://127.0.0.1:4173/")
        self.assertTrue(v.serves(self.load(doc)))

    def test_an_all_native_project_giving_only_some_of_the_three_is_refused_naming_the_rest(self):
        doc = native_only_doc()
        doc["commands"]["serve"] = "python3 mock_api.py"
        err = self.refused(doc, "areas-serve-incomplete")
        self.assertEqual(kinds_of(err), ["areas-serve-incomplete"])
        why = " ".join(m for _, m in err.problems)
        self.assertIn("url, commands.ready", why)
        self.assertNotIn("missing: url, commands.serve", why)

    def test_a_mixed_project_without_the_three_is_refused_naming_each_and_the_web_area(self):
        doc = native_only_doc()
        doc["areas"][1]["screens"] = [{"name": "list", "path": "/clients", "seed": "demo"}]
        err = self.refused(doc, "areas-web-needs-serve")
        self.assertEqual(kinds_of(err), ["areas-web-needs-serve"])
        why = " ".join(m for _, m in err.problems)
        self.assertIn("url, commands.serve, commands.ready", why)
        self.assertIn("clients", why)

    def test_a_mixed_project_missing_one_names_only_that_one(self):
        doc = native_only_doc(url="http://127.0.0.1:4173")
        doc["commands"]["serve"] = "pnpm preview"
        doc["areas"][1]["screens"] = [{"name": "list", "path": "/clients", "seed": "demo"}]
        err = self.refused(doc, "areas-web-needs-serve")
        why = " ".join(m for _, m in err.problems)
        self.assertIn("missing: commands.ready", why)
        self.assertNotIn("commands.serve,", why)

    def test_an_all_native_project_still_checks_what_it_does_give(self):
        self.refused(native_only_doc(url="https://example.com"), "areas-url-not-local")
        doc = native_only_doc()
        doc["commands"].update(serve="  ", ready="true")
        doc["url"] = "http://127.0.0.1:4173"
        self.refused(doc, "areas-empty-command")
        self.refused(native_only_doc(url=7), "areas-wrong-type")

    def test_missing_commands_is_said_once_not_again_for_serve_and_ready(self):
        for broken in (None, "pnpm preview"):
            doc = areas_doc()
            if broken is None:
                del doc["commands"]
            else:
                doc["commands"] = broken
            err = self.refused(doc, "areas-missing-key" if broken is None else "areas-wrong-type")
            self.assertNotIn("commands.serve", " ".join(m for _, m in err.problems), err.problems)

    def test_a_setting_given_as_null_is_the_wrong_type_not_also_missing(self):
        doc = areas_doc()
        doc["commands"]["serve"] = None
        err = self.refused(doc, "areas-wrong-type")
        self.assertEqual(kinds_of(err), ["areas-wrong-type"], err.problems)

    def test_stop_and_drive_stay_required_for_an_all_native_project(self):
        for name in ("stop", "drive"):
            doc = native_only_doc()
            del doc["commands"][name]
            err = self.refused(doc, "areas-missing-key")
            self.assertIn("commands." + name, " ".join(m for _, m in err.problems))

    def test_empty_command(self):
        doc = areas_doc()
        doc["commands"]["serve"] = "   "
        self.refused(doc, "areas-empty-command")

    def test_wrong_type(self):
        self.refused(areas_doc(areas={"invoices": {}}), "areas-wrong-type")

    def test_bad_mode(self):
        self.refused(areas_doc(mode="enforce"), "areas-bad-mode")

    def test_url_must_be_this_machine(self):
        self.refused(areas_doc(url="https://app.example.com"), "areas-url-not-local")
        self.load(areas_doc(url="http://localhost:3000/app"))

    def test_bad_area_name(self):
        doc = areas_doc()
        doc["areas"][0]["name"] = "Invoices Page"
        self.refused(doc, "areas-bad-area-name")

    def test_duplicate_area(self):
        doc = areas_doc()
        doc["areas"][1]["name"] = "invoices"
        self.refused(doc, "areas-duplicate-area")

    def test_area_with_no_owns(self):
        doc = areas_doc()
        doc["areas"][0]["owns"] = []
        self.refused(doc, "areas-no-owns")

    def test_bad_globs(self):
        for glob in ("/abs/**", "src/../x", "src/{a,b}.ts", "src/[ab].ts", "", "src/a**b"):
            doc = areas_doc()
            doc["areas"][0]["owns"] = [glob]
            self.refused(doc, "areas-bad-glob")

    def test_guide_path_shape(self):
        doc = areas_doc()
        doc["areas"][0]["guide"] = "../guides/invoices.md"
        self.refused(doc, "areas-bad-guide-path")

    def test_guide_must_exist(self):
        doc = areas_doc()
        doc["areas"][0]["guide"] = ".claude/verification/guides/missing.md"
        self.refused(doc, "areas-guide-missing")

    def test_exempt_needs_a_reason(self):
        self.refused(areas_doc(exempt=[{"glob": "docs/**"}]), "areas-exempt-no-why")

    def test_bad_timeout(self):
        self.refused(areas_doc(timeouts={"ready_s": 0}), "areas-bad-timeout")
        self.refused(areas_doc(timeouts={"ready_s": 600, "max_run_s": 300}), "areas-bad-timeout")

    def test_every_problem_is_reported_at_once(self):
        doc = areas_doc(mode="nope")
        doc["areas"][0]["owns"] = []
        err = self.refused(doc, "areas-bad-mode")
        self.assertIn("areas-no-owns", kinds_of(err))

    def test_unknown_keys_are_allowed_for_additive_versions(self):
        self.load(areas_doc(note="kept for later"))

    def test_egress_allows_only_this_machine_by_default(self):
        areas = self.load(areas_doc())
        self.assertEqual(areas["egress"]["allow"], ["127.0.0.1", "localhost", "::1"])
        self.assertEqual(areas["timeouts"]["egress_s"], 30)

    def test_egress_allow_adds_hosts_and_keeps_this_machine(self):
        areas = self.load(areas_doc(egress={"allow": ["db.example.supabase.co", "10.0.0.5", "localhost"]}))
        self.assertEqual(areas["egress"]["allow"],
                         ["127.0.0.1", "localhost", "::1", "db.example.supabase.co", "10.0.0.5"])

    def test_egress_allow_refuses_what_is_not_a_host(self):
        for bad in ("https://api.example.com", "api.example.com:443", "*.example.com", "", "two words",
                    "api.example.com/path"):
            self.refused(areas_doc(egress={"allow": [bad]}), "areas-bad-egress-host")
        self.refused(areas_doc(egress="localhost"), "areas-wrong-type")
        self.refused(areas_doc(egress={"allow": "api.example.com"}), "areas-wrong-type")
        self.refused(areas_doc(timeouts={"egress_s": 0}), "areas-bad-timeout")

    def with_setup(self, **over):
        doc = areas_doc(**over)
        doc["commands"]["setup"] = "pnpm install --frozen-lockfile"
        return doc

    def test_a_project_with_no_setup_has_no_setup_list_and_is_not_said_to_set_up(self):
        areas = self.load(areas_doc())
        self.assertFalse(v.sets_up(areas))
        self.assertNotIn("setup_allow", areas["egress"])
        self.assertEqual(areas["timeouts"]["setup_s"], 600)

    def test_setup_gets_a_list_of_its_own_that_starts_as_this_machine_alone(self):
        areas = self.load(self.with_setup())
        self.assertTrue(v.sets_up(areas))
        self.assertEqual(areas["egress"]["setup_allow"], ["127.0.0.1", "localhost", "::1"])
        self.assertEqual(areas["egress"]["allow"], ["127.0.0.1", "localhost", "::1"])

    def test_setup_allow_adds_to_setups_list_and_never_to_the_apps(self):
        areas = self.load(self.with_setup(egress={"allow": ["db.example.supabase.co"],
                                                  "setup_allow": ["registry.example.org", "localhost"]}))
        self.assertEqual(areas["egress"]["setup_allow"], ["127.0.0.1", "localhost", "::1", "registry.example.org"])
        self.assertEqual(areas["egress"]["allow"], ["127.0.0.1", "localhost", "::1", "db.example.supabase.co"])

    def test_setup_allow_takes_the_same_hosts_as_allow_and_refuses_the_same(self):
        for bad in ("https://registry.example.org", "registry.example.org:443", "*.example.org", "", "two words",
                    "registry.example.org/path", 7):
            err = self.refused(self.with_setup(egress={"setup_allow": [bad]}), "areas-bad-egress-host")
            self.assertIn("egress.setup_allow[0]", str(err))
        self.refused(self.with_setup(egress={"setup_allow": "registry.example.org"}), "areas-wrong-type")

    def test_a_setup_list_with_no_setup_command_is_refused_not_ignored(self):
        err = self.refused(areas_doc(egress={"setup_allow": ["registry.example.org"]}), "areas-setup-allow-no-setup")
        self.assertIn("commands.setup", str(err))

    def test_a_project_that_names_no_egress_method_measures(self):
        self.assertEqual(self.load(areas_doc())["egress"]["method"], "measure")
        self.assertEqual(self.load(areas_doc(egress={"allow": ["db.example.supabase.co"]}))["egress"]["method"],
                         "measure")

    def test_a_project_may_name_either_egress_method(self):
        self.assertEqual(self.load(areas_doc(egress={"method": "measure", "allow": ["db.example.supabase.co"]}))
                         ["egress"]["method"], "measure")
        self.assertEqual(self.load(areas_doc(egress={"method": "refuse"}))["egress"]["method"], "refuse")
        self.assertEqual(self.load(self.with_setup(egress={"method": "refuse"}))["egress"]["method"], "refuse")

    def test_an_egress_method_that_is_no_method_is_refused_by_name(self):
        for bad in ("block", "Refuse", "refuse ", "", None, 1, True, ["refuse"], {"refuse": True}):
            err = self.refused(areas_doc(egress={"method": bad}), "areas-bad-egress-method")
            self.assertIn("egress.method", str(err))
            self.assertIn("measure", str(err))
            self.assertIn("refuse", str(err))

    def test_refuse_with_a_listed_outside_host_is_refused_and_the_host_is_named(self):
        err = self.refused(areas_doc(egress={"method": "refuse", "allow": ["localhost", "db.example.supabase.co",
                                                                           "10.0.0.5"]}),
                           "areas-refuse-outside-host")
        said = "\n".join(p[1] for p in err.problems if p[0] == "areas-refuse-outside-host")
        self.assertIn("egress.allow", said)
        self.assertIn("db.example.supabase.co", said)
        self.assertIn("10.0.0.5", said)
        self.assertNotIn("localhost", said)

    def test_refuse_with_an_outside_host_for_setup_is_refused_and_the_host_is_named(self):
        err = self.refused(self.with_setup(egress={"method": "refuse", "setup_allow": ["registry.example.org"]}),
                           "areas-refuse-outside-host")
        said = "\n".join(p[1] for p in err.problems if p[0] == "areas-refuse-outside-host")
        self.assertIn("egress.setup_allow", said)
        self.assertIn("registry.example.org", said)

    def test_refuse_may_list_hosts_that_are_this_machine(self):
        areas = self.load(self.with_setup(egress={"method": "refuse", "allow": ["localhost", "127.0.0.2", "::1"],
                                                  "setup_allow": ["127.0.0.1"]}))
        self.assertEqual(areas["egress"]["method"], "refuse")
        self.assertEqual(areas["egress"]["allow"], ["127.0.0.1", "localhost", "::1", "127.0.0.2"])

    def test_a_method_that_is_no_method_is_not_also_judged_as_refuse(self):
        err = self.refused(areas_doc(egress={"method": "block", "allow": ["db.example.supabase.co"]}),
                           "areas-bad-egress-method")
        self.assertNotIn("areas-refuse-outside-host", kinds_of(err))

    def test_an_egress_field_says_its_method_and_one_from_before_the_setting_was_measured(self):
        self.assertEqual(v.egress_method({"verdict": "clean"}), "measure")
        self.assertEqual(v.egress_method({"verdict": "clean", "method": "measure"}), "measure")
        self.assertEqual(v.egress_method({"verdict": "clean", "method": "refuse"}), "refuse")
        for unknown in ("block", "Refuse", "", None, 1, True, ["refuse"], {"refuse": 1}):
            self.assertIsNone(v.egress_method({"verdict": "clean", "method": unknown}), unknown)

    def test_a_setup_command_is_a_command_like_any_other(self):
        doc = areas_doc()
        doc["commands"]["setup"] = "  "
        self.refused(doc, "areas-empty-command")
        doc["commands"]["setup"] = ["pnpm", "install"]
        self.refused(doc, "areas-wrong-type")

    def test_setup_with_nothing_to_serve_is_refused(self):
        doc = native_only_doc()
        doc["commands"]["setup"] = "swift package resolve"
        err = self.refused(doc, "areas-setup-no-serve")
        self.assertIn("commands.serve", str(err))

    def test_setups_time_limit_is_a_timeout_like_the_others(self):
        self.assertEqual(self.load(self.with_setup(timeouts={"setup_s": 45}))["timeouts"]["setup_s"], 45)
        self.refused(self.with_setup(timeouts={"setup_s": 0}), "areas-bad-timeout")
        self.refused(self.with_setup(timeouts={"setup_s": "long"}), "areas-bad-timeout")


class GlobAndBucketTests(unittest.TestCase):
    def setUp(self):
        self.areas = {
            "areas": [
                {"name": "invoices", "owns": ["src/routes/invoices/**", "src/api/*.ts"]},
                {"name": "clients", "owns": ["src/routes/clients/**", "src/api/clients.ts"]},
            ],
            "exempt": [{"glob": "**/*.md", "why": "docs"}],
        }

    def test_globs(self):
        m = v.glob_matches
        self.assertTrue(m("src/routes/invoices/**", "src/routes/invoices/a/b.ts"))
        self.assertTrue(m("src/routes/invoices/**", "src/routes/invoices/index.ts"))
        self.assertFalse(m("src/routes/invoices/**", "src/routes/invoicesX/index.ts"))
        self.assertTrue(m("src/api/*.ts", "src/api/x.ts"))
        self.assertFalse(m("src/api/*.ts", "src/api/deep/x.ts"))
        self.assertTrue(m("**/*.md", "README.md"))
        self.assertTrue(m("**/*.md", "a/b/c.md"))
        self.assertTrue(m("src/?.ts", "src/a.ts"))
        self.assertFalse(m("src/?.ts", "src/ab.ts"))
        self.assertFalse(m("src/a.ts", "src/a.tsx"))

    def test_every_file_lands_in_exactly_one_bucket(self):
        out = v.bucket(self.areas, ["src/routes/invoices/x.ts", "README.md", "src/api/x.ts"])
        self.assertEqual([f["bucket"] for f in out["files"]], ["area:invoices", "exempt", "area:invoices"])
        self.assertEqual(out["unowned"], [])
        self.assertEqual(out["ambiguous"], [])
        self.assertEqual(out["touched_areas"], ["invoices"])

    def test_unowned_and_ambiguous_are_named(self):
        out = v.bucket(self.areas, ["lib/x.ts", "src/api/clients.ts"])
        self.assertEqual(out["unowned"], ["lib/x.ts"])
        self.assertEqual(out["ambiguous"], [{"path": "src/api/clients.ts",
                                             "buckets": ["area:invoices", "area:clients"]}])
        self.assertIsNone(out["files"][0]["bucket"])


class GuideTests(unittest.TestCase):
    def test_template_shape_parses(self):
        g = v.parse_guide(GUIDE)
        self.assertEqual([c["id"] for c in g["checks"]], ["C1", "C2", "C3"])
        self.assertTrue(g["checks"][1]["text"].startswith("Opening an invoice"))

    def test_shipped_template_is_a_valid_shape_once_filled(self):
        with open(os.path.join(HERE, "..", "guide-template.md")) as f:
            tmpl = f.read()
        for heading in v.GUIDE_SECTIONS:
            self.assertIn("## " + heading, tmpl)

    def refused(self, text, kind):
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_guide(text)
        self.assertIn(kind, kinds_of(cm.exception), cm.exception.problems)

    def test_missing_section(self):
        self.refused(GUIDE.replace("## Known traps", "## Notes"), "guide-missing-section")

    def test_too_few_and_too_many_checks(self):
        two = GUIDE.replace("- [C3] A draft can be sent and then reads as sent.\n", "")
        self.refused(two, "guide-check-count")
        many = GUIDE.replace("- [C3] A draft can be sent and then reads as sent.\n",
                             "".join("- [C%d] Check %d holds.\n" % (i, i) for i in range(3, 8)))
        self.refused(many, "guide-check-count")

    def test_duplicate_and_malformed_check_ids(self):
        self.refused(GUIDE.replace("[C3]", "[C2]"), "guide-duplicate-check")
        self.refused(GUIDE.replace("- [C3] A draft", "- A draft"), "guide-bad-check-line")

    def test_a_by_hand_guide_says_its_kind(self):
        self.assertEqual(v.parse_guide(GUIDE)["kind"], "by-hand")


MODEL_GUIDE = """# Sync retries model check guide

## Rules
- [R1] An update sent to the billing system is applied there once, however slow its reply.
  - Good outcome: An update sent to the billing system is applied there.
  - Approved by Dan: 2026-11-22
- [R2] A retry never sends an update the billing system has already refused.
  - Good outcome: A refused update is reported to the person who sent it.
  - Approved by Dan: 2026-11-22

## Not covered
Two people editing one record at once, and the billing system losing an update it accepted.

## Model
models/SyncRetry.tla, written from src/sync/send.ts (sendUpdate, retryLater) and src/sync/queue.ts (drain).

## Last checked
- Commit: 0123456789abcdef0123456789abcdef01234567
- Result: both rules held over 4,210 states; the defect of 2026-11-20 fails R1 in 13 steps.

## Checks
- [C1] Each rule holds in the model of the code at this commit.
- [C2] Each rule's good outcome can happen in the model.
- [C3] Every step of the model names the code it was written from.

## Known traps
The model sends at most three retries; the code's limit is read from config.
"""


class ModelCheckGuideTests(unittest.TestCase):
    """A model check is one kind of guide (claude-config#3471), told apart by its sections the way a
    screen is told apart as web or native by its keys, and never both."""

    def refused(self, text, kind):
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_guide_of_either_kind(text)
        self.assertIn(kind, kinds_of(cm.exception), cm.exception.problems)

    def test_the_older_name_reads_by_hand_guides_only(self):
        """A caller written before model check guides existed asks `parse_guide` and judges what it
        is handed as a by hand guide. The sync can hold one file back, so such a caller can sit
        beside this file: it is refused a model check guide, as it always was, and told why."""
        self.assertEqual(v.parse_guide(GUIDE)["kind"], "by-hand")
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_guide(MODEL_GUIDE)
        self.assertEqual(kinds_of(cm.exception), ["guide-kind-not-asked-for"])
        self.assertIn("run the config sync", cm.exception.problems[0][1])
        self.assertEqual(v.parse_guide_of_either_kind(MODEL_GUIDE)["kind"], "model-check")
        self.assertEqual(v.parse_guide_of_either_kind(GUIDE)["kind"], "by-hand")

    def test_the_model_check_shape_parses(self):
        g = v.parse_guide_of_either_kind(MODEL_GUIDE)
        self.assertEqual(g["kind"], "model-check")
        self.assertEqual([c["id"] for c in g["checks"]], ["C1", "C2", "C3"])
        self.assertEqual([r["id"] for r in g["rules"]], ["R1", "R2"])
        self.assertEqual(g["rules"][0]["approved"], "2026-11-22")
        self.assertTrue(g["rules"][1]["good_outcome"].startswith("A refused update"))
        self.assertEqual(g["last_checked"]["commit"], SHA)

    def test_the_shipped_model_check_template_holds_every_section(self):
        with open(os.path.join(HERE, "..", "model-check-template.md")) as f:
            tmpl = f.read()
        for heading in v.MODEL_GUIDE_SECTIONS:
            self.assertIn("## " + heading, tmpl)
        # It must not spell the plan list's own line, which has one home (#3457).
        self.assertNotIn("Still possible:", tmpl)

    def test_mixed_sections_are_refused(self):
        self.refused(MODEL_GUIDE.replace("## Known traps", "## Roles\nAn owner.\n\n## Known traps"),
                     "guide-mixed-kinds")

    def test_the_mixed_kinds_refusal_says_what_to_change(self):
        """Its reader is often somebody whose by hand guide passed until a heading took on a
        meaning, so the message names which headings are which kind's and what to do to each."""
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_guide(GUIDE + "\n## Model\nAn invoice belongs to one client.\n")
        self.assertEqual(kinds_of(cm.exception), ["guide-mixed-kinds"])
        said = cm.exception.problems[0][1]
        for phrase in ("a by hand guide (Roles, Reach, State setup) and of a model check guide (Model)",
                       "a guide is one kind",
                       "Only a model check guide has Rules, Not covered, Model and Last checked",
                       "only a by hand guide has Roles, Reach and State setup",
                       "To keep this a by hand guide, rename or remove '## Model'",
                       "To keep it a model check guide (model-check-template.md), rename or remove"
                       " '## Roles', '## Reach' and '## State setup'"):
            self.assertIn(phrase, said)
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_guide(MODEL_GUIDE.replace("## Known traps", "## Reach\nNothing.\n\n## Known traps"))
        said = cm.exception.problems[0][1]
        self.assertIn("To keep this a by hand guide, rename or remove '## Rules', '## Not covered', '## Model'"
                      " and '## Last checked'", said)
        self.assertIn("rename or remove '## Reach'", said)

    def test_each_model_section_is_required(self):
        for s in ("Not covered", "Model", "Last checked", "Checks", "Known traps"):
            self.refused(MODEL_GUIDE.replace("## " + s + "\n", "## Other\n"), "guide-missing-section")

    def test_a_rule_without_dans_approval_is_refused(self):
        self.refused(MODEL_GUIDE.replace("  - Approved by Dan: 2026-11-22\n- [R2]", "- [R2]"),
                     "guide-rule-not-approved")
        self.refused(MODEL_GUIDE.replace("Approved by Dan: 2026-11-22\n- [R2]", "Approved by Dan: soon\n- [R2]"),
                     "guide-rule-not-approved")

    def test_a_rule_without_its_good_outcome_is_refused(self):
        self.refused(MODEL_GUIDE.replace("  - Good outcome: An update sent to the billing system is applied there.\n", ""),
                     "guide-rule-no-good-outcome")

    def test_rule_lines_are_numbered_once(self):
        self.refused(MODEL_GUIDE.replace("[R2]", "[R1]"), "guide-duplicate-rule")
        self.refused(MODEL_GUIDE.replace("- [R2] A retry", "- A retry"), "guide-bad-rule-line")
        no_rules = MODEL_GUIDE.split("## Rules\n")[0] + "## Rules\n\n## Not covered" + MODEL_GUIDE.split("## Not covered", 1)[1]
        self.refused(no_rules, "guide-no-rules")

    def test_empty_context_sections_are_refused(self):
        self.refused(MODEL_GUIDE.replace("Two people editing one record at once, and the billing system losing an update it accepted.\n", ""),
                     "guide-empty-section")

    def test_last_checked_needs_a_commit_or_never_and_a_result(self):
        self.refused(MODEL_GUIDE.replace("- Commit: " + SHA, "- Commit: abc123"), "guide-bad-last-checked")
        self.refused(MODEL_GUIDE.replace("- Result: both rules", "- Outcome: both rules"), "guide-bad-last-checked")
        never = v.parse_guide_of_either_kind(MODEL_GUIDE.replace("- Commit: " + SHA, "- Commit: never"))
        self.assertIsNone(never["last_checked"]["commit"])


class GuideStaleTests(unittest.TestCase):
    """`guide stale` reads the commit a model check guide was last checked against and says whether
    any file its area owns has changed since, so a change to those files reruns it (#3471)."""

    def git(self, *args):
        subprocess.run(["git", "-C", self.repo] + list(args), check=True, capture_output=True,
                       env=dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid",
                                GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid"))

    def write(self, rel, text):
        path = os.path.join(self.repo, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def head(self):
        return subprocess.run(["git", "-C", self.repo, "rev-parse", "HEAD"], check=True,
                              capture_output=True, text=True).stdout.strip()

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = self.tmp.name
        self.git("init", "-q")
        doc = areas_doc()
        doc["areas"].append({"name": "sync-retries", "guide": ".claude/verification/guides/sync-retries.md",
                             "owns": ["src/sync/**"]})
        self.write(".claude/verification/areas.json", json.dumps(doc))
        self.write("src/sync/send.ts", "export const a = 1\n")
        self.write("README.md", "x\n")
        self.write(".claude/verification/guides/sync-retries.md", MODEL_GUIDE)
        self.write(".claude/verification/guides/invoices.md", GUIDE)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "one")
        self.checked = self.head()
        self.write(".claude/verification/guides/sync-retries.md", MODEL_GUIDE.replace(SHA, self.checked))
        self.git("commit", "-q", "-a", "-m", "record the check")

    def tearDown(self):
        self.tmp.cleanup()

    def stale(self, area="sync-retries"):
        return subprocess.run([sys.executable, os.path.join(HERE, "verification.py"), "guide", "stale",
                               os.path.join(self.repo, ".claude/verification/areas.json"), area,
                               "--repo", self.repo], capture_output=True, text=True)

    def test_up_to_date_when_no_owned_file_changed(self):
        self.write("README.md", "y\n")
        self.git("commit", "-q", "-a", "-m", "not owned")
        r = self.stale()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], [])

    def test_a_change_to_an_owned_file_makes_it_stale(self):
        self.write("src/sync/send.ts", "export const a = 2\n")
        self.git("commit", "-q", "-a", "-m", "owned")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertIn("verification: guide-stale:", r.stderr)
        self.assertIn("src/sync/send.ts", r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/send.ts"])

    def test_an_owned_file_changed_and_not_committed_makes_it_stale(self):
        """The model was written from the commit; code on disk that differs from it is unchecked
        whether or not anybody has committed it yet."""
        self.write("src/sync/send.ts", "export const a = 2\n")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/send.ts"])
        self.git("add", "src/sync/send.ts")
        self.assertEqual(self.stale().returncode, 9)

    def test_a_new_owned_file_git_does_not_track_yet_makes_it_stale(self):
        self.write("src/sync/queue.ts", "export const b = 1\n")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/queue.ts"])
        self.git("add", "src/sync/queue.ts")
        r = self.stale()
        self.assertEqual((r.returncode, json.loads(r.stdout)["changed"]), (9, ["src/sync/queue.ts"]))

    def test_a_committed_change_is_stale_though_the_working_tree_copy_was_put_back(self):
        """What is pushed and merged is the commit, not the folder: a change committed since the
        check is unchecked even when the file on disk was set back to the checked content."""
        self.write("src/sync/send.ts", "export const a = 2\n")
        self.git("commit", "-q", "-a", "-m", "owned")
        self.write("src/sync/send.ts", "export const a = 1\n")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/send.ts"])

    def test_a_committed_change_is_stale_though_git_checkout_put_the_file_back(self):
        """`git checkout <commit> -- <path>` sets the file back on disk and in the index at once,
        so only the compare with HEAD still sees the commit that changed it."""
        self.write("src/sync/send.ts", "export const a = 2\n")
        self.git("commit", "-q", "-a", "-m", "owned")
        self.git("checkout", self.checked, "--", "src/sync/send.ts")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/send.ts"])

    def test_a_staged_change_is_stale_though_the_working_tree_copy_was_put_back(self):
        """The next commit holds what is staged, whatever the file on disk says."""
        self.write("src/sync/send.ts", "export const a = 2\n")
        self.git("add", "src/sync/send.ts")
        self.write("src/sync/send.ts", "export const a = 1\n")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/send.ts"])

    def test_an_owned_file_that_changed_in_two_ways_is_listed_once(self):
        """Taken out of the index and left on disk, it is both a staged removal and a new file."""
        self.git("rm", "-q", "--cached", "src/sync/send.ts")
        r = self.stale()
        self.assertEqual((r.returncode, json.loads(r.stdout)["changed"]), (9, ["src/sync/send.ts"]), r.stderr)

    def test_a_compare_git_could_not_make_is_refused_never_read_as_no_change(self):
        """An index git cannot read fails each compare that needs it, while the checkout and the
        checked commit are still found."""
        with open(os.path.join(self.repo, ".git", "index"), "wb") as f:
            f.write(b"not an index\n")
        r = self.stale()
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("verification: git-failed: git diff", r.stderr)
        self.assertEqual(r.stdout, "")

    def commit_a_path_that_is_not_utf8(self, path):
        """Through the index, since a file system may refuse such a name where git takes it. The
        working tree never holds the file."""
        blob = subprocess.run(["git", "-C", self.repo, "hash-object", "-w", "--stdin"], input=b"x\n", check=True,
                              capture_output=True).stdout.strip()
        subprocess.run([b"git", b"-C", os.fsencode(self.repo), b"update-index", b"--add", b"--cacheinfo",
                        b"100644," + blob + b"," + path], check=True, capture_output=True)
        self.git("commit", "-q", "-m", "a path that is not UTF-8")

    def test_an_owned_path_committed_since_the_check_that_the_working_tree_lacks_is_never_current(self):
        self.commit_a_path_that_is_not_utf8(b"src/sync/caf\xe9.ts")
        r = self.stale()
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertNotIn('"changed": []', r.stdout)

    def test_a_changed_path_that_is_not_utf8_is_refused_as_a_path_not_as_a_file(self):
        """The byte is in a name git printed, not in a file this reads, and the refusal says so and
        shows the name, inside the area or out of it."""
        for path in (b"src/sync/caf\xe9.ts", b"docs/caf\xe9.md"):
            with self.subTest(path=path):
                self.commit_a_path_that_is_not_utf8(path)
                r = self.stale()
                self.assertEqual(r.returncode, 4, r.stderr)
                self.assertIn("verification: path-not-utf8:", r.stderr)
                self.assertIn("caf\\xe9", r.stderr)
                self.assertNotIn("file-not-utf8", r.stderr)
                self.assertEqual(r.stdout, "")

    def test_uncommitted_work_outside_the_area_leaves_it_up_to_date(self):
        """A new file git ignores is in no commit, so no model was written from it: build output
        under an owned folder must not make the guide stale for ever on one machine."""
        self.write(".gitignore", "*.map\n")
        self.git("add", ".gitignore")
        self.git("commit", "-q", "-m", "ignore build output")
        self.write("src/sync/send.js.map", "{}\n")
        self.write("README.md", "y\n")
        self.write("docs/new.md", "z\n")
        r = self.stale()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], [])

    def test_a_file_moved_out_of_the_area_makes_it_stale(self):
        """git reads a move as a rename by default and names only the new path, which the area does
        not own; the old path, which it does, must still be listed."""
        os.makedirs(os.path.join(self.repo, "lib"), exist_ok=True)
        self.git("mv", "src/sync/send.ts", "lib/send.ts")
        self.git("commit", "-q", "-m", "moved out")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertEqual(json.loads(r.stdout)["changed"], ["src/sync/send.ts"])

    def test_never_checked_is_stale(self):
        self.write(".claude/verification/guides/sync-retries.md", MODEL_GUIDE.replace(SHA, "never"))
        self.git("commit", "-q", "-a", "-m", "reset")
        r = self.stale()
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertIn("never been checked", r.stderr)

    def test_a_commit_the_repository_lacks_is_named(self):
        self.write(".claude/verification/guides/sync-retries.md", MODEL_GUIDE.replace(SHA, OTHER_SHA))
        self.git("commit", "-q", "-a", "-m", "unknown")
        r = self.stale()
        self.assertEqual(r.returncode, 3, r.stderr)
        self.assertIn("verification: commit-missing:", r.stderr)

    def test_a_repo_that_is_not_a_git_checkout_is_named_as_that(self):
        """Not commit-missing: fetching the commit, which that refusal asks for, cannot help in a
        folder git does not read as a checkout."""
        with tempfile.TemporaryDirectory() as plain:
            for rel in (".claude/verification/areas.json", ".claude/verification/guides/sync-retries.md"):
                os.makedirs(os.path.dirname(os.path.join(plain, rel)), exist_ok=True)
                shutil.copyfile(os.path.join(self.repo, rel), os.path.join(plain, rel))
            # The ceiling keeps git from finding a checkout above the temp folder.
            r = subprocess.run([sys.executable, os.path.join(HERE, "verification.py"), "guide", "stale",
                                os.path.join(plain, ".claude/verification/areas.json"), "sync-retries", "--repo", plain],
                               capture_output=True, text=True,
                               env=dict(os.environ, GIT_CEILING_DIRECTORIES=os.path.dirname(os.path.realpath(plain))))
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("verification: repo-not-git:", r.stderr)
        self.assertIn("git does not read", r.stderr)
        self.assertIn("--repo", r.stderr)
        self.assertNotIn("commit-missing", r.stderr)
        self.assertEqual(r.stdout, "")

    def test_a_by_hand_guide_is_refused_by_name(self):
        r = self.stale("invoices")
        self.assertEqual(r.returncode, 4, r.stderr)
        self.assertIn("verification: guide-not-model-check:", r.stderr)


class DoneWhenTests(unittest.TestCase):
    def test_items_are_numbered_in_order(self):
        body = "Intro\n\n## Done when\n- [ ] The list loads\n- [x] Sending works\n* Totals add up\n\n## Notes\n- not this\n"
        self.assertEqual(v.done_when_items(body), [
            {"id": "D1", "text": "The list loads"},
            {"id": "D2", "text": "Sending works"},
            {"id": "D3", "text": "Totals add up"},
        ])

    def test_no_section_is_no_items(self):
        self.assertEqual(v.done_when_items("Closes #1\n"), [])
        self.assertEqual(v.done_when_items(None), [])


def good_record(**over):
    rec = {
        "schema": "verification-run/1",
        "area": "invoices",
        "head_sha": SHA,
        "receipt_id": RECEIPT_ID,
        "machine": "test-mac",
        "runner_agent_id": "a68029cdc4459702f",
        "checks": [
            {"id": "C1", "text": "The list shows every sent invoice.", "result": "pass", "note": "saw 3 of 3"},
            {"id": "C2", "text": "Opening shows line items.", "result": "fail", "note": "total missing",
             "blame": "code"},
        ],
        "done_when": [{"id": "D1", "text": "The list loads", "result": "pass", "note": "loaded"}],
        "screenshots": ["C1-list.png"],
        "guide_edits": [],
    }
    rec.update(over)
    return rec


def comment_with(*objs, raw=None):
    parts = ["Some words first.\n"]
    for o in objs:
        parts.append("```verification-run\n" + json.dumps(o) + "\n```\n")
    if raw is not None:
        parts.append("```verification-run\n" + raw + "\n```\n")
    return "\n".join(parts)


class RecordParseTests(unittest.TestCase):
    def test_a_good_record_parses_and_its_verdict_is_derived(self):
        out = v.parse_comment(comment_with(good_record()))
        self.assertEqual(out["invalid"], [])
        self.assertEqual(len(out["records"]), 1)
        self.assertFalse(out["records"][0]["passed"])
        passing = good_record(checks=[good_record()["checks"][0]])
        self.assertTrue(v.parse_comment(comment_with(passing))["records"][0]["passed"])

    def test_no_block_is_its_own_cause(self):
        with self.assertRaises(v.VerificationError) as cm:
            v.parse_comment("just prose\n")
        self.assertEqual(kinds_of(cm.exception), ["record-none"])

    OWED = {"why": "stop exited 1, so no base run was taken", "not_listed": ["invoices__list__head__1440__dark.png"],
            "published": False}

    def test_a_record_from_before_pictures_were_counted_still_reads(self):
        rec = good_record()
        self.assertNotIn("pictures", rec)
        out = v.parse_comment(comment_with(rec))
        self.assertEqual(out["invalid"], [])
        self.assertNotIn("pictures", out["records"][0])

    def test_a_record_reads_with_what_it_says_of_its_pictures(self):
        for said in ({"due": 0, "owed": None}, {"due": 4, "owed": None}, {"due": 4, "owed": self.OWED},
                     {"due": 4, "owed": dict(self.OWED, not_listed=[], published=False)},
                     {"due": 4, "owed": self.OWED, "a later key": 1}):
            with self.subTest(pictures=said):
                out = v.parse_comment(comment_with(good_record(pictures=said)))
                self.assertEqual(out["invalid"], [])
                self.assertEqual(out["records"][0]["pictures"], said)

    def test_a_record_whose_pictures_do_not_read_is_malformed_and_never_one_that_owes_none(self):
        owed = self.OWED
        for bad in (None, 3, "owed", [], {}, {"due": 4}, {"owed": None}, {"due": -1, "owed": None},
                    {"due": "4", "owed": None}, {"due": True, "owed": None}, {"due": 4, "owed": "stop failed"},
                    {"due": 4, "owed": {}}, {"due": 4, "owed": False}, {"due": 0, "owed": owed},
                    {"due": 4, "owed": dict(owed, why="")}, {"due": 4, "owed": dict(owed, why="two\nlines")},
                    {"due": 4, "owed": dict(owed, why="x" * (v.NOTE_MAX + 1))},
                    {"due": 4, "owed": dict(owed, not_listed="a.png")}, {"due": 4, "owed": dict(owed, not_listed=["../a"])},
                    {"due": 4, "owed": dict(owed, not_listed=["a.png"] * 5)},
                    {"due": 4, "owed": dict(owed, published="no")}, {"due": 4, "owed": dict(owed, published=None)},
                    {"due": 4, "owed": dict(owed, not_listed=[], published=True)}):
            with self.subTest(pictures=bad):
                out = v.parse_comment(comment_with(good_record(pictures=bad)))
                self.assertEqual(out["records"], [])
                self.assertEqual([e[0] for e in out["invalid"][0]["errors"]], ["record-bad-pictures"])

    def test_malformed_json_is_reported_not_skipped(self):
        out = v.parse_comment(comment_with(good_record(), raw='{"schema": "verification-run/1",'))
        self.assertEqual(len(out["records"]), 1)
        self.assertEqual(out["invalid"][0]["errors"][0][0], "record-not-json")

    def test_each_malformation_has_its_kind(self):
        cases = [
            (good_record(schema="verification-run/2"), "record-schema-unsupported"),
            (good_record(head_sha="abc"), "record-bad-field"),
            (good_record(checks=[]), "record-no-checks"),
            (good_record(checks=[dict(good_record()["checks"][0], result="ok")]), "record-bad-result"),
            (good_record(checks=[dict(good_record()["checks"][0], note="two\nlines")]), "record-bad-note"),
            (good_record(checks=[dict(good_record()["checks"][0], note="")]), "record-bad-note"),
            (good_record(checks=[good_record()["checks"][0], good_record()["checks"][0]]), "record-duplicate-id"),
            (good_record(checks=[dict(good_record()["checks"][1], blame=None)]), "record-missing-blame"),
            (good_record(checks=[dict(good_record()["checks"][0], blame="code")]), "record-blame-on-pass"),
            (good_record(checks=[dict(good_record()["checks"][1], blame="guide")]), "record-guide-blame-without-edit"),
            (good_record(screenshots=["../x.png"]), "record-bad-screenshot"),
            (good_record(guide_edits=[{"check_id": "C9", "old": "a", "new": "b", "why": "c"}]), "record-bad-guide-edit"),
        ]
        rec = good_record()
        del rec["runner_agent_id"]
        cases.append((rec, "record-missing-key"))
        for obj, kind in cases:
            out = v.parse_comment(comment_with(obj))
            self.assertEqual(out["records"], [], kind)
            self.assertIn(kind, [k for k, _ in out["invalid"][0]["errors"]], (kind, out["invalid"]))

    def test_a_list_or_object_where_a_string_belongs_is_named_not_a_crash(self):
        c0 = good_record()["checks"][0]
        cases = [
            (good_record(checks=[dict(c0, id=["C1"])]), "record-bad-field"),
            (good_record(guide_edits=[{"check_id": ["C1"], "old": "a", "new": "b", "why": "c"}]), "record-bad-guide-edit"),
            (good_record(screenshots=[["x.png"]]), "record-bad-screenshot"),
            (good_record(area=["invoices"]), "record-bad-field"),
            (good_record(checks=[dict(c0, result=["pass"])]), "record-bad-result"),
            (good_record(checks=[dict(good_record()["checks"][1], blame=["code"])]), "record-missing-blame"),
            (good_record(checks=[dict(good_record()["checks"][1], id=["C2"], blame="guide")]), "record-bad-field"),
            (good_record(checks=[dict(good_record()["checks"][1], id={"x": 1}, blame="guide")]), "record-bad-field"),
        ]
        for obj, kind in cases:
            out = v.parse_comment(comment_with(obj))
            self.assertIn(kind, [k for k, _ in out["invalid"][0]["errors"]], (kind, out["invalid"]))

    def test_unknown_keys_are_allowed(self):
        out = v.parse_comment(comment_with(good_record(extra="later field")))
        self.assertEqual(out["invalid"], [])

    def test_a_record_from_another_sha_is_named(self):
        out = v.parse_comment(comment_with(good_record(head_sha=OTHER_SHA)), sha=SHA)
        self.assertFalse(out["records"][0]["sha_matches"])
        self.assertEqual(out["matching"], [])

    def test_several_records_in_one_comment(self):
        out = v.parse_comment(comment_with(good_record(), good_record(area="clients")), sha=SHA)
        self.assertEqual([r["area"] for r in out["matching"]], ["invoices", "clients"])


class CliTests(unittest.TestCase):
    def run_cli(self, *args, stdin=""):
        return subprocess.run([sys.executable, os.path.join(HERE, "verification.py")] + list(args),
                              input=stdin, capture_output=True, text=True,
                              env=dict(os.environ, VERIFICATION_HOME=tempfile.gettempdir()))

    def test_record_parse_exit_codes_are_distinct(self):
        ok = self.run_cli("record", "parse", "--sha", SHA, stdin=comment_with(good_record()))
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertEqual(json.loads(ok.stdout)["matching"][0]["area"], "invoices")
        none = self.run_cli("record", "parse", stdin="nothing\n")
        self.assertEqual(none.returncode, 3)
        self.assertIn("record-none", none.stderr)
        bad = self.run_cli("record", "parse", stdin=comment_with(raw="{"))
        self.assertEqual(bad.returncode, 4)
        self.assertIn("record-not-json", bad.stderr)
        other = self.run_cli("record", "parse", "--sha", SHA, stdin=comment_with(good_record(head_sha=OTHER_SHA)))
        self.assertEqual(other.returncode, 6)
        self.assertIn("record-other-sha", other.stderr)

    def test_stdin_that_is_not_utf8_is_refused_by_name(self):
        # claude-config#1923: stdin read as text raised under a UTF-8 locale and was read as
        # something else under C. A PR body or comment holding such a byte is refused by name.
        for args in (["done-when"], ["record", "parse"]):
            r = subprocess.run([sys.executable, os.path.join(HERE, "verification.py")] + args,
                               input=b"Closes #1\n- [ ] caf\xff loads\n", capture_output=True,
                               env=dict(os.environ, VERIFICATION_HOME=tempfile.gettempdir()))
            self.assertEqual(r.returncode, 4, r.stderr)
            self.assertIn(b"stdin-not-utf8", r.stderr)
            self.assertIn(b"offset 19", r.stderr)

    def test_a_file_that_is_not_utf8_is_refused_by_name(self):
        # claude-config#1923: an areas file holding such a byte raised and the run ended in a traceback.
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "areas.json")
            with open(p, "wb") as f:
                f.write(b'{"areas": [{"name": "caf\xff"}]}')
            r = self.run_cli("areas", "validate", p)
            self.assertEqual(r.returncode, 4, r.stderr)
            self.assertIn("file-not-utf8", r.stderr)

    def test_areas_validate_names_each_cause(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "areas.json")
            write(p, "{")
            r = self.run_cli("areas", "validate", p)
            self.assertEqual(r.returncode, 4)
            self.assertIn("areas-not-json", r.stderr)
            r = self.run_cli("areas", "validate", os.path.join(d, "none.json"))
            self.assertEqual(r.returncode, 3)
            self.assertIn("areas-missing", r.stderr)

    def test_bucket_exits_7_on_an_unowned_file(self):
        with tempfile.TemporaryDirectory() as d:
            write(os.path.join(d, ".claude/verification/guides/invoices.md"), GUIDE)
            write(os.path.join(d, ".claude/verification/guides/clients.md"), GUIDE)
            p = os.path.join(d, ".claude/verification/areas.json")
            write(p, json.dumps(areas_doc()))
            r = self.run_cli("bucket", p, stdin="src/routes/invoices/a.ts\ndocs/x.md\n")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(json.loads(r.stdout)["touched_areas"], ["invoices"])
            r = self.run_cli("bucket", p, stdin="lib/x.ts\n")
            self.assertEqual(r.returncode, 7)
            self.assertIn("bucket-unowned", r.stderr)

    def test_usage(self):
        self.assertEqual(self.run_cli().returncode, 2)
        self.assertEqual(self.run_cli("record", "frob").returncode, 2)


def transcript(path, first_content, agent_id, later=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(json.dumps({"parentUuid": None, "agentId": agent_id, "type": "user",
                            "message": {"role": "user", "content": first_content}}) + "\n")
        if later:
            f.write(json.dumps({"parentUuid": "x", "type": "assistant",
                                "message": {"content": [{"type": "text", "text": later}]}}) + "\n")


def queued_line(uuid, parent, prompt="An answer the main session had queued", kind="queued_command"):
    # The shape Claude Code 2.1.351 writes ahead of a brief for each message the dispatching session
    # had queued: an attachment line, parented to the line before it.
    return {"parentUuid": parent, "isSidechain": True, "agentId": "lead01", "type": "attachment",
            "uuid": uuid, "attachment": {"type": kind, "prompt": prompt, "isMeta": True},
            "rendered": [{"content": prompt}], "renderedRole": "user"}


def user_line(uuid, parent, content, agent_id="lead01"):
    return {"parentUuid": parent, "isSidechain": True, "agentId": agent_id, "type": "user",
            "message": {"role": "user", "content": content}, "uuid": uuid}


def write_lines(path, lines):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        for line in lines:
            f.write(json.dumps(line) + "\n")


class WhoAmITests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name
        self.nonce = v.new_nonce()

    def tearDown(self):
        self.tmp.cleanup()

    def lead_path(self):
        return os.path.join(self.root, "proj/s1/subagents/agent-lead01.jsonl")

    def assert_not_found(self):
        with self.assertRaises(v.VerificationError) as cm:
            v.find_agent_id(self.nonce, self.root)
        self.assertEqual(kinds_of(cm.exception), ["agent-not-found"])

    def test_a_brief_behind_queued_command_lines_is_found(self):
        write_lines(self.lead_path(), [
            queued_line("u1", None), queued_line("u2", "u1"), queued_line("u3", "u2"),
            queued_line("u4", "u3"), user_line("u5", "u4", "Run brief. Nonce " + self.nonce),
            queued_line("u6", "u5", kind="deferred_tools_delta")])
        self.assertEqual(v.find_agent_id(self.nonce, self.root), "lead01")

    def test_a_brief_behind_one_queued_command_line_is_found(self):
        write_lines(self.lead_path(), [
            queued_line("u1", None),
            user_line("u2", "u1", [{"type": "text", "text": "brief " + self.nonce}])])
        self.assertEqual(v.find_agent_id(self.nonce, self.root), "lead01")

    def test_a_leading_attachment_that_is_not_a_queued_command_still_refuses(self):
        for lead in ([queued_line("u1", None, kind="deferred_tools_delta")],
                     [queued_line("u1", None), queued_line("u2", "u1", kind="hook_additional_context")],
                     [{"parentUuid": None, "type": "attachment", "uuid": "u1"}],
                     [{"parentUuid": None, "type": "system", "uuid": "u1",
                       "attachment": {"type": "queued_command"}}]):
            with self.subTest(lead=lead):
                last = lead[-1]["uuid"]
                write_lines(self.lead_path(), lead + [user_line("u9", last, "brief " + self.nonce)])
                self.assert_not_found()

    def test_a_broken_parent_chain_still_refuses(self):
        brief = "brief " + self.nonce
        for name, lines in (
                ("line 1 has a parent", [queued_line("u1", "u0"), user_line("u2", "u1", brief)]),
                ("a lead line skips its neighbor",
                 [queued_line("u1", None), queued_line("u2", None), user_line("u3", "u2", brief)]),
                ("the brief is parented to an earlier line",
                 [queued_line("u1", None), queued_line("u2", "u1"), user_line("u3", "u1", brief)]),
                ("the brief has no parent", [queued_line("u1", None), user_line("u2", None, brief)]),
                ("a lead line has no uuid",
                 [dict(queued_line("u1", None), uuid=None), user_line("u2", None, brief)]),
                ("a lead line is not JSON", None)):
            with self.subTest(name):
                if lines is None:
                    os.makedirs(os.path.dirname(self.lead_path()), exist_ok=True)
                    with open(self.lead_path(), "w") as f:
                        f.write(json.dumps(queued_line("u1", None)) + "\n{not json\n"
                                + json.dumps(user_line("u3", "u1", brief)) + "\n")
                else:
                    write_lines(self.lead_path(), lines)
                self.assert_not_found()

    def test_a_nonce_only_in_a_later_user_line_still_refuses(self):
        write_lines(self.lead_path(), [
            queued_line("u1", None), user_line("u2", "u1", "The brief, with no nonce"),
            user_line("u3", "u2", "A later message. Nonce " + self.nonce)])
        self.assert_not_found()
        write_lines(self.lead_path(), [
            user_line("u1", None, "The brief, with no nonce"),
            queued_line("u2", "u1"), user_line("u3", "u2", "A later message. Nonce " + self.nonce)])
        self.assert_not_found()

    def test_a_nonce_only_in_a_queued_command_line_still_refuses(self):
        write_lines(self.lead_path(), [
            queued_line("u1", None, prompt="queued " + self.nonce),
            user_line("u2", "u1", "The brief, with no nonce")])
        self.assert_not_found()

    def test_a_transcript_of_queued_command_lines_alone_still_refuses(self):
        write_lines(self.lead_path(), [queued_line("u1", None, prompt="queued " + self.nonce),
                                       queued_line("u2", "u1")])
        self.assert_not_found()

    def test_the_agent_whose_brief_holds_the_nonce(self):
        transcript(os.path.join(self.root, "proj/s1/subagents/agent-aaa111.jsonl"),
                   "Run brief. Nonce " + self.nonce, "aaa111")
        transcript(os.path.join(self.root, "proj/s1/subagents/agent-bbb222.jsonl"),
                   "Another brief", "bbb222", later="I dispatched " + self.nonce)
        self.assertEqual(v.find_agent_id(self.nonce, self.root), "aaa111")

    def test_an_unrelated_transcript_that_is_not_utf8_is_read_past(self):
        # claude-config#1923: another agent's transcript holding such a byte is not this agent's,
        # and must not stop the search for the one that is.
        transcript(os.path.join(self.root, "proj/s1/subagents/agent-aaa111.jsonl"),
                   "Run brief. Nonce " + self.nonce, "aaa111")
        bad = os.path.join(self.root, "proj/s1/subagents/agent-000bad.jsonl")
        with open(bad, "wb") as f:
            f.write(b'{"agentId": "000bad", "type": "user", "message": {"content": "caf\xff"}}\n')
        self.assertEqual(v.find_agent_id(self.nonce, self.root), "aaa111")

    def test_content_as_a_list_of_blocks(self):
        transcript(os.path.join(self.root, "proj/s1/subagents/agent-ccc333.jsonl"),
                   [{"type": "text", "text": "brief " + self.nonce}], "ccc333")
        self.assertEqual(v.find_agent_id(self.nonce, self.root), "ccc333")

    def test_not_found_and_ambiguous_are_distinct(self):
        with self.assertRaises(v.VerificationError) as cm:
            v.find_agent_id(self.nonce, self.root)
        self.assertEqual(kinds_of(cm.exception), ["agent-not-found"])
        transcript(os.path.join(self.root, "p/s/subagents/agent-a1.jsonl"), self.nonce, "a1")
        transcript(os.path.join(self.root, "p/s/subagents/agent-a2.jsonl"), self.nonce, "a2")
        with self.assertRaises(v.VerificationError) as cm:
            v.find_agent_id(self.nonce, self.root)
        self.assertEqual(kinds_of(cm.exception), ["agent-ambiguous"])

    def test_a_malformed_nonce_is_refused(self):
        with self.assertRaises(v.VerificationError) as cm:
            v.find_agent_id("x", self.root)
        self.assertEqual(kinds_of(cm.exception), ["agent-bad-nonce"])


def stopped_receipt(home, **over):
    rdir = os.path.join(home, "receipts", RECEIPT_ID)
    os.makedirs(os.path.join(rdir, "guides"), exist_ok=True)
    rec = {
        "schema": "verification-receipt/1",
        "receipt_id": RECEIPT_ID,
        "machine": v.machine_name(),
        "repo": "/w/app",
        "head_sha": SHA,
        "checkout_sha": SHA,
        "areas": ["invoices"],
        "url": "http://127.0.0.1:4173",
        "started_at": "2026-10-22T23:00:00Z",
        "ready_at": "2026-10-22T23:00:05Z",
        "stopped_at": "2026-10-22T23:10:00Z",
        "stopped_by": "stop",
        "build_stamp": None,
        "build_stamp_source": "none",
        "egress": {"verdict": "unmeasured", "why": "no egress monitor"},
    }
    rec.update(over)
    # What the runner keeps of the run where the app it served can write nothing: its record and its
    # copy of each guide. Beside the run it leaves a copy of each for a reader.
    write(os.path.join(kept_dir(home), "receipt.json"), json.dumps(rec))
    write(os.path.join(kept_dir(home), "guide.invoices.md"), GUIDE)
    write(os.path.join(rdir, "receipt.json"), json.dumps(rec))
    write(os.path.join(rdir, "guides", "invoices.md"), GUIDE)
    write(os.path.join(rdir, "C1-list.png"), "png")
    return rdir


def kept_dir(home):
    return os.path.join(home, "kept", RECEIPT_ID)


def rewrite_beside(home, **said):
    """Rewrite the receipt beside the run, as the app the run served can, to say `said`."""
    path = os.path.join(home, "receipts", RECEIPT_ID, "receipt.json")
    with open(path) as f:
        rec = json.load(f)
    rec.update(said)
    write(path, json.dumps(rec))


class RenderTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.transcripts = os.path.join(self.tmp.name, "projects")
        self.nonce = v.new_nonce()
        transcript(os.path.join(self.transcripts, "p/s/subagents/agent-a9f9.jsonl"), "brief " + self.nonce, "a9f9")
        self.body = "## Done when\n- The list loads\n"

    def tearDown(self):
        self.tmp.cleanup()

    def draft(self, **area_over):
        area = {
            "area": "invoices",
            "checks": [
                {"id": "C1", "result": "pass", "note": "saw `3` of 3 | all"},
                {"id": "C2", "result": "pass", "note": "items and total"},
                {"id": "C3", "result": "fail", "note": "still reads draft", "blame": "guide"},
            ],
            "done_when": [{"id": "D1", "result": "pass", "note": "loaded"}],
            "screenshots": ["C1-list.png"],
            "guide_edits": [{"check_id": "C3", "new": "A draft can be sent and reads as sent after a reload.",
                             "why": "the list is cached, so the old check failed on correct code"}],
        }
        area.update(area_over)
        return {"receipt_id": RECEIPT_ID, "nonce": self.nonce, "areas": [area]}

    def render(self, draft):
        return v.render_comment(draft, home=self.home, transcripts=self.transcripts, pr_body=self.body)

    def refused(self, draft, kind):
        with self.assertRaises(v.VerificationError) as cm:
            self.render(draft)
        self.assertIn(kind, kinds_of(cm.exception), cm.exception.problems)

    def test_render_fills_measured_fields_and_round_trips(self):
        stopped_receipt(self.home)
        body = self.render(self.draft())
        out = v.parse_comment(body, sha=SHA)
        self.assertEqual(out["invalid"], [])
        rec = out["matching"][0]
        self.assertEqual(rec["runner_agent_id"], "a9f9")
        self.assertEqual(rec["machine"], v.machine_name())
        self.assertEqual(rec["checks"][0]["text"], "The list shows every sent invoice with its client name.")
        self.assertEqual(rec["checks"][0]["note"], "saw `3` of 3 | all")
        self.assertEqual(rec["done_when"][0]["text"], "The list loads")
        self.assertEqual(rec["guide_edits"][0]["old"], "A draft can be sent and then reads as sent.")
        self.assertFalse(rec["passed"])
        self.assertIn("Old check", body)
        self.assertIn("Why", body)

    def test_render_remembers_what_it_rendered_in_the_runs_own_folder(self):
        rdir = stopped_receipt(self.home)
        rec = v.parse_comment(self.render(self.draft()), sha=SHA)["matching"][0]
        self.assertIn(v.record_digest(rec), v.load_rendered(RECEIPT_ID, self.home)[rec["area"]])
        with open(os.path.join(kept_dir(self.home), "rendered.jsonl")) as f:
            self.assertEqual(json.loads(f.read())["digest"], v.record_digest(rec))
        self.assertFalse(os.path.lexists(os.path.join(rdir, "rendered.jsonl")),
                         "a fingerprint was left where the served app can write")
        edited = dict(rec, checks=[dict(c, result="pass") for c in rec["checks"]])
        self.assertNotIn(v.record_digest(edited), v.load_rendered(RECEIPT_ID, self.home)[rec["area"]])

    def test_a_lone_surrogate_is_hashed_as_render_writes_it(self):
        # A note holding a lone \ud800 escape decodes to a lone surrogate. Render writes it as "?"
        # (stdout's errors="replace"), so the digest is taken over that same text: hashing the
        # surrogate itself made the stored digest disagree with the record read back (#1944).
        rec = {"area": "invoices", "checks": [{"text": "t", "result": "pass", "note": "cut \ud800 here"}]}
        printed = {"area": "invoices", "checks": [{"text": "t", "result": "pass", "note": "cut ? here"}]}
        self.assertEqual(v.record_digest(rec), v.record_digest(printed))

    def test_a_refused_render_remembers_nothing(self):
        stopped_receipt(self.home)
        d = self.draft()
        d["areas"][0]["checks"] = d["areas"][0]["checks"][:2]
        d["areas"][0]["guide_edits"] = []
        self.refused(d, "render-checks-mismatch")
        self.assertEqual(v.load_rendered(RECEIPT_ID, self.home), {})

    def test_render_refuses_when_it_cannot_remember(self):
        stopped_receipt(self.home)
        os.makedirs(os.path.join(kept_dir(self.home), "rendered.jsonl"))
        self.refused(self.draft(), "render-not-remembered")

    def test_a_receipt_the_served_app_rewrote_cannot_be_recorded_and_is_never_gone_by(self):
        # The run's own record says serve never stopped, another commit, another area. The receipt
        # beside the run, which the app it served can write, says what render asks for (claude-config#5370).
        for own, said in (({"stopped_at": None}, {"stopped_at": "2026-10-22T23:10:00Z"}),
                          ({"head_sha": OTHER_SHA}, {"head_sha": SHA}),
                          ({"areas": ["clients"]}, {"areas": ["invoices"]})):
            with self.subTest(rewritten=sorted(own)):
                stopped_receipt(self.home, **own)
                rewrite_beside(self.home, **said)
                with self.assertRaises(v.VerificationError) as cm:
                    self.render(self.draft())
                self.assertEqual(kinds_of(cm.exception), ["receipt-disagrees"])
                self.assertIn("it disagrees on %s" % sorted(own)[0], cm.exception.problems[0][1])
                self.assertEqual(v.load_rendered(RECEIPT_ID, self.home), {})

    def test_a_receipt_the_runner_found_rewritten_while_the_run_was_live_cannot_be_recorded(self):
        stopped_receipt(self.home, receipt_refused=[{"at": "2026-10-22T23:05:00Z", "how": "it disagrees on egress"}])
        with self.assertRaises(v.VerificationError) as cm:
            self.render(self.draft())
        self.assertEqual(kinds_of(cm.exception), ["receipt-disagrees"])
        self.assertIn("it disagrees on egress (found at 2026-10-22T23:05:00Z)", cm.exception.problems[0][1])

    def test_a_record_is_read_under_the_lock_its_runner_writes_it_under(self):
        # A runner writes the record, then the copy beside the run, under one lock. Read between
        # the two, a run still live would be taken for one whose receipt was rewritten.
        import fcntl
        import threading
        rdir = stopped_receipt(self.home, stopped_by="stop")
        with open(os.path.join(kept_dir(self.home), "receipt.lock"), "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            read, done = [], threading.Event()

            def reader():
                try:
                    read.append(v.load_record(RECEIPT_ID, self.home)["stopped_by"])
                except v.VerificationError as e:
                    read.append(e)
                done.set()
            threading.Thread(target=reader, daemon=True).start()
            done.wait(0.5)
            # The runner's write, half made and then whole, with the lock still held.
            with open(os.path.join(kept_dir(self.home), "receipt.json")) as f:
                rec = dict(json.load(f), stopped_by="deadline")
            write(os.path.join(kept_dir(self.home), "receipt.json"), json.dumps(rec))
            self.assertFalse(done.is_set(), "the record was read while its runner held it to write: %r" % read)
            write(os.path.join(rdir, "receipt.json"), json.dumps(rec))
            fcntl.flock(lock, fcntl.LOCK_UN)
        self.assertTrue(done.wait(30), "the record was never read once its lock was let go")
        self.assertEqual(read, ["deadline"])

    def test_a_run_that_keeps_no_record_of_its_own_cannot_be_recorded(self):
        stopped_receipt(self.home)
        shutil.rmtree(kept_dir(self.home))
        with self.assertRaises(v.VerificationError) as cm:
            self.render(self.draft())
        self.assertEqual(kinds_of(cm.exception), ["run-not-kept"])
        self.assertEqual(cm.exception.code, 8)
        self.assertFalse(os.path.exists(kept_dir(self.home)), "a folder was made for a run that kept none")

    def record_refused(self):
        with self.assertRaises(v.VerificationError) as cm:
            v.load_record(RECEIPT_ID, self.home)
        self.assertEqual(len(cm.exception.problems), 1)
        return cm.exception.problems[0]

    def test_a_refusal_noted_in_the_record_in_any_form_is_a_refusal(self):
        # The runner notes a refusal as a list of what it found, and goes by any value that is not
        # empty. So does a reader of the record.
        for noted in ("yes", {"how": "it disagrees on egress"}, ["it disagrees on egress"], [[]], 1):
            with self.subTest(noted=noted):
                stopped_receipt(self.home, receipt_refused=noted)
                kind, said = self.record_refused()
                self.assertEqual(kind, "receipt-disagrees")
                self.assertIn("its runner never writes", said)

    def test_a_record_with_no_refusal_noted_reads(self):
        # Null is what start writes, before any comparison was made.
        for over in ({}, {"receipt_refused": None}, {"receipt_refused": []}):
            with self.subTest(over=over):
                stopped_receipt(self.home, **over)
                self.assertEqual(v.load_record(RECEIPT_ID, self.home)["receipt_id"], RECEIPT_ID)

    def test_a_run_whose_own_folder_holds_no_record_is_told_that_and_not_that_its_runner_was_older(self):
        stopped_receipt(self.home)
        os.remove(os.path.join(kept_dir(self.home), "receipt.json"))
        kind, said = self.record_refused()
        self.assertEqual(kind, "run-not-kept")
        self.assertIn("keeps no record of its own", said)
        self.assertIn("its folder, %s, holds no receipt.json" % kept_dir(self.home), said)
        self.assertNotIn("from before", said)

    def test_a_run_with_neither_a_record_nor_a_receipt_is_told_which_of_its_folders_is_there(self):
        rdir = stopped_receipt(self.home)
        os.remove(os.path.join(kept_dir(self.home), "receipt.json"))
        os.remove(os.path.join(rdir, "receipt.json"))
        kind, said = self.record_refused()
        self.assertEqual(kind, "run-not-kept")
        self.assertIn("holds no receipt.json", said)
        self.assertIn("No receipt is beside it either", said)
        self.assertNotIn("can be rewritten", said)
        # With no folder of its own either, nothing on this machine is of that run.
        shutil.rmtree(kept_dir(self.home))
        self.assertEqual(self.record_refused()[0], "receipt-missing")

    def test_a_run_with_no_folder_of_its_own_is_told_that(self):
        stopped_receipt(self.home)
        shutil.rmtree(kept_dir(self.home))
        kind, said = self.record_refused()
        self.assertEqual(kind, "run-not-kept")
        self.assertIn("keeps no record of its own", said)
        self.assertIn("it has no folder at %s" % kept_dir(self.home), said)
        self.assertNotIn("holds no receipt.json", said)

    def test_a_file_of_the_run_that_cannot_be_opened_is_named_itself(self):
        # Each under its own name: a refusal naming the record for a fault in the lock sends a
        # person to the wrong file.
        for name in ("receipt.lock", "receipt.was.json", "receipt.json"):
            with self.subTest(name=name):
                stopped_receipt(self.home)
                path = os.path.join(kept_dir(self.home), name)
                if os.path.exists(path):
                    os.remove(path)
                os.symlink(os.path.join(self.tmp.name, "elsewhere"), path)
                kind, said = self.record_refused()
                os.remove(path)
                self.assertEqual(kind, "receipt-unreadable")
                self.assertIn(path, said)
                self.assertIn("could not be", said)
                for other in {"receipt.lock", "receipt.was.json", "receipt.json"} - {name}:
                    self.assertNotIn(os.path.join(kept_dir(self.home), other), said)

    def test_a_record_held_past_the_limit_is_refused_by_name_and_never_waited_on_for_good(self):
        import fcntl
        stopped_receipt(self.home)
        lock_path = os.path.join(kept_dir(self.home), "receipt.lock")
        now, slept = [100.0], []

        def sleep(s):
            slept.append(s)
            now[0] += s
            if sum(slept) > v.RECORD_HELD_WAIT_S + 5:
                raise AssertionError("the reader was still waiting on the lock well past its limit")
        with open(lock_path, "a") as lock, mock.patch.object(v, "_held_sleep", sleep), \
                mock.patch.object(v, "_held_clock", lambda: now[0]):
            fcntl.flock(lock, fcntl.LOCK_EX)
            kind, said = self.record_refused()
        self.assertEqual(kind, "record-held")
        self.assertIn(lock_path, said)
        self.assertIn("%g seconds" % v.RECORD_HELD_WAIT_S, said)
        self.assertGreaterEqual(sum(slept), v.RECORD_HELD_WAIT_S)
        self.assertLess(sum(slept), v.RECORD_HELD_WAIT_S + 1)
        self.assertEqual(v.VerificationError((kind, said)).code, 5)

    def test_a_record_held_for_the_length_of_a_write_is_waited_for_and_read(self):
        import fcntl
        stopped_receipt(self.home)
        lock = open(os.path.join(kept_dir(self.home), "receipt.lock"), "a")
        self.addCleanup(lock.close)
        fcntl.flock(lock, fcntl.LOCK_EX)
        polls = []

        def sleep(s):
            polls.append(s)
            if len(polls) == 3:
                fcntl.flock(lock, fcntl.LOCK_UN)
        with mock.patch.object(v, "_held_sleep", sleep):
            self.assertEqual(v.load_record(RECEIPT_ID, self.home)["receipt_id"], RECEIPT_ID)
        self.assertEqual(len(polls), 3)

    def test_the_checks_recorded_are_the_guides_the_runner_kept_whatever_is_beside_the_receipt(self):
        rdir = stopped_receipt(self.home)
        write(os.path.join(rdir, "guides", "invoices.md"), GUIDE.replace("every sent invoice", "nothing at all"))
        rec = v.parse_comment(self.render(self.draft()), sha=SHA)["matching"][0]
        self.assertEqual(rec["checks"][0]["text"], "The list shows every sent invoice with its client name.")

    def test_a_run_that_kept_no_copy_of_its_guide_cannot_be_recorded(self):
        stopped_receipt(self.home)
        os.remove(os.path.join(kept_dir(self.home), "guide.invoices.md"))
        with self.assertRaises(v.VerificationError) as cm:
            self.render(self.draft())
        self.assertEqual(kinds_of(cm.exception), ["run-not-kept"])
        self.assertIn("keeps no copy of the guide of invoices", cm.exception.problems[0][1])
        self.assertEqual(v.load_rendered(RECEIPT_ID, self.home), {})

    def test_a_running_receipt_cannot_be_recorded(self):
        stopped_receipt(self.home, stopped_at=None, stopped_by=None)
        self.refused(self.draft(), "render-receipt-not-stopped")

    def test_a_receipt_from_another_machine(self):
        stopped_receipt(self.home, machine="someone-else")
        self.refused(self.draft(), "render-other-machine")

    def test_a_missing_receipt(self):
        self.refused(self.draft(), "receipt-missing")

    def test_checks_must_match_the_guide(self):
        stopped_receipt(self.home)
        d = self.draft()
        d["areas"][0]["checks"] = d["areas"][0]["checks"][:2]
        d["areas"][0]["guide_edits"] = []
        self.refused(d, "render-checks-mismatch")

    def test_a_model_check_area_gets_no_run_record(self):
        """A served run never checked a model, so a record for a model check area would read as a
        checked one: render refuses it, and the merge check cannot be passed that way (#3471)."""
        stopped_receipt(self.home)
        write(os.path.join(kept_dir(self.home), "guide.invoices.md"), MODEL_GUIDE)
        self.refused(self.draft(guide_edits=[], checks=[
            {"id": "C1", "result": "pass", "note": "x"}, {"id": "C2", "result": "pass", "note": "x"},
            {"id": "C3", "result": "pass", "note": "x"}]), "render-model-check")

    def test_done_when_must_match_the_pr(self):
        stopped_receipt(self.home)
        self.refused(self.draft(done_when=[]), "render-done-when-mismatch")

    def test_an_entry_with_no_id_is_a_mismatch_not_a_crash(self):
        stopped_receipt(self.home)
        self.refused(self.draft(done_when=[{"result": "pass", "note": "x"}]), "render-done-when-mismatch")
        d = self.draft()
        d["areas"][0]["checks"][0] = {"result": "pass", "note": "x"}
        self.refused(d, "render-checks-mismatch")

    def test_a_guide_edit_naming_no_check_is_refused_not_a_crash(self):
        stopped_receipt(self.home)
        for bad in (["C3"], {"id": "C3"}, 3, None):
            d = self.draft(guide_edits=[{"check_id": bad, "new": "x", "why": "y"}])
            self.refused(d, "record-bad-guide-edit")

    def test_screenshot_must_exist_beside_the_receipt(self):
        stopped_receipt(self.home)
        self.refused(self.draft(screenshots=["C2-missing.png"]), "render-screenshot-missing")

    DUE = ["invoices__list__head__%d__%s.png" % (w, t) for w in (1440, 1280) for t in ("light", "dark")]
    WRITTEN = {"written": True, "kind": None, "detail": None, "repo": "o/app", "pr": 7, "base_receipt": "x"}
    REFUSED = {"written": False, "kind": "screenshots-missing-shot", "detail": "these pictures are not files"}

    def run_owing(self, section=None, shot=DUE, **over):
        said = {} if section is None else {"screenshots_section": section}
        rdir = stopped_receipt(self.home, pictures_due={"invoices": self.DUE}, **said, **over)
        for name in shot:
            write(os.path.join(rdir, name), "png")

    def record(self, body):
        out = v.parse_comment(body, sha=SHA)
        self.assertEqual(out["invalid"], [])
        return out["matching"][0]

    def problems(self, draft):
        with self.assertRaises(v.VerificationError) as cm:
            self.render(draft)
        return cm.exception.problems

    def test_a_draft_that_lists_none_of_the_pictures_its_area_owes_is_refused(self):
        self.run_owing(self.WRITTEN)
        for listed in ([], ["C1-list.png"], ["C1-list.png"] + self.DUE[:3]):
            with self.subTest(listed=len(listed)):
                found = self.problems(self.draft(screenshots=listed))
                self.assertEqual([k for k, _ in found], ["render-pictures-left-out"], found)
                said = found[0][1]
                for name in self.DUE:
                    self.assertEqual(name in said, name not in listed, said)
                self.assertIn("invoices", said)
                self.assertIn("pictures_owed", said)
        self.assertFalse(os.path.exists(os.path.join(kept_dir(self.home), "rendered.jsonl")),
                         "a refused draft left a fingerprint a record could pass by")

    def test_pictures_that_were_shot_and_never_published_are_refused(self):
        listed = ["C1-list.png"] + self.DUE
        for what, section, word in (("no write was tried", None, "run_session.py compare"),
                                    ("the write was refused", self.REFUSED, "screenshots-missing-shot")):
            with self.subTest(section=what):
                self.run_owing(section)
                found = self.problems(self.draft(screenshots=listed))
                self.assertEqual([k for k, _ in found], ["render-pictures-unpublished"], found)
                self.assertIn(word, found[0][1])
                self.assertIn("pictures_owed", found[0][1])

    def test_pictures_neither_listed_nor_published_are_refused_for_both(self):
        self.run_owing(None)
        found = self.problems(self.draft(screenshots=[]))
        self.assertEqual(sorted(k for k, _ in found), ["render-pictures-left-out", "render-pictures-unpublished"])

    def test_a_draft_that_says_why_pictures_are_owed_renders_a_record_that_says_so(self):
        why = "stop exited 1 on a Node module type warning, so no base run was taken"
        cases = (("shot and never published", None, self.DUE, ["C1-list.png"] + self.DUE, [], False),
                 ("published and not listed", self.WRITTEN, self.DUE, [], self.DUE, True),
                 ("neither", self.REFUSED, [], ["C1-list.png"], self.DUE, False))
        for what, section, shot, listed, not_listed, published in cases:
            with self.subTest(case=what):
                self.run_owing(section, shot=shot)
                body = self.render(self.draft(screenshots=listed, pictures_owed=why))
                rec = self.record(body)
                self.assertEqual(rec["pictures"], {"due": 4, "owed": {"why": why, "not_listed": not_listed,
                                                                      "published": published}})
                self.assertEqual(rec["screenshots"], listed)
                heading = next(l for l in body.splitlines() if l.startswith("### invoices"))
                self.assertIn("pictures owed", heading)
                self.assertIn(why, body.split("```verification-run")[0])

    def test_every_owed_picture_listed_and_published_renders_a_record_that_owes_none(self):
        self.run_owing(self.WRITTEN)
        body = self.render(self.draft(screenshots=["C1-list.png"] + self.DUE))
        self.assertEqual(self.record(body)["pictures"], {"due": 4, "owed": None})
        self.assertNotIn("owed", body.split("```verification-run")[0])

    def test_an_area_that_owes_no_pictures_renders_as_it_did(self):
        stopped_receipt(self.home, pictures_due={"invoices": []})
        body = self.render(self.draft(screenshots=[]))
        self.assertEqual(self.record(body)["pictures"], {"due": 0, "owed": None})
        self.assertNotIn("owed", body.split("```verification-run")[0])

    def test_pictures_owed_is_refused_where_nothing_is_owed(self):
        stopped_receipt(self.home, pictures_due={"invoices": []})
        self.refused(self.draft(pictures_owed="none were taken"), "render-pictures-not-owed")
        self.run_owing(self.WRITTEN)
        self.refused(self.draft(screenshots=["C1-list.png"] + self.DUE, pictures_owed="none were taken"),
                     "render-pictures-not-owed")

    def test_a_reason_pictures_are_owed_is_one_line_of_a_note_at_most(self):
        self.run_owing(None)
        for bad in ("", "   ", "two\nlines", "x" * (v.NOTE_MAX + 1), 3, ["why"], {"why": "x"}, True):
            with self.subTest(reason=bad):
                self.refused(self.draft(screenshots=["C1-list.png"] + self.DUE, pictures_owed=bad), "render-bad-draft")

    def test_a_run_whose_record_names_no_pictures_due_renders_a_record_that_says_nothing_of_them(self):
        stopped_receipt(self.home)
        self.assertNotIn("pictures", self.record(self.render(self.draft())))
        self.refused(self.draft(pictures_owed="none were taken"), "render-pictures-not-owed")

    def test_what_the_runs_record_says_of_its_pictures_is_refused_when_it_does_not_read(self):
        for bad in (None, 3, "x", [], {"clients": []}, {"invoices": None}, {"invoices": "a.png"},
                    {"invoices": ["../a.png"]}, {"invoices": [3]}, {"invoices": [self.DUE[0], self.DUE[0]]}):
            with self.subTest(pictures_due=bad):
                stopped_receipt(self.home, pictures_due=bad)
                self.refused(self.draft(), "render-pictures-unknown")
        for bad in (3, "yes", [], {"written": "yes"}, {"written": 1}, {"kind": None}):
            with self.subTest(screenshots_section=bad):
                self.run_owing(bad)
                found = self.problems(self.draft(screenshots=["C1-list.png"] + self.DUE))
                self.assertEqual([k for k, _ in found], ["render-pictures-unpublished"], found)

    def test_a_refusal_quotes_a_fixed_size_of_what_the_run_recorded_of_the_write(self):
        self.run_owing({"written": False, "kind": "k" * 5000, "detail": "d\x1b[2J" * 5000})
        said = self.problems(self.draft(screenshots=["C1-list.png"] + self.DUE))[0][1]
        self.assertLess(len(said), 1500)
        self.assertNotIn("\x1b", said)

    def test_area_must_be_one_the_run_served(self):
        stopped_receipt(self.home)
        self.refused(self.draft(area="clients"), "render-area-not-in-run")

    def test_guide_blame_needs_an_edit(self):
        stopped_receipt(self.home)
        self.refused(self.draft(guide_edits=[]), "record-guide-blame-without-edit")


WRONG_TYPES = [None, 3, 2.5, True, [], ["x"], {}, {"a": 1}, "", "x\ny"]


def field_paths(obj, prefix=()):
    yield prefix
    if isinstance(obj, dict):
        for k, val in obj.items():
            yield from field_paths(val, prefix + (k,))
    elif isinstance(obj, list):
        for i, val in enumerate(obj):
            yield from field_paths(val, prefix + (i,))


def with_value(obj, path, val):
    if not path:
        return val
    out = json.loads(json.dumps(obj))
    cur = out
    for p in path[:-1]:
        cur = cur[p]
    cur[path[-1]] = val
    return out


class WrongTypeSweepTests(unittest.TestCase):
    """Every field of a record, a draft and areas.json, given every wrong type, is a named refusal.

    The merge check reads what an agent wrote, so a list where a string belongs must be refused by
    kind, never crash the reader with a traceback that reads as the check being broken. Found one
    field at a time by three review rounds, so closed for the class here (L30).
    """

    def crashes(self, obj, call):
        found = []
        for path in list(field_paths(obj)):
            for bad in WRONG_TYPES:
                try:
                    call(with_value(obj, path, bad))
                except v.VerificationError:
                    pass
                except Exception as e:  # the defect this sweep exists to find, so it is recorded
                    found.append((path, bad, repr(e)))
        return found

    def test_records(self):
        rec = good_record()
        self.assertEqual(self.crashes(rec, lambda r: v.parse_comment(comment_with(r), sha=SHA)), [])

    def test_drafts(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, tr = os.path.join(tmp, "home"), os.path.join(tmp, "tr")
            nonce = v.new_nonce()
            transcript(os.path.join(tr, "p/s/subagents/agent-a1b2.jsonl"), "brief " + nonce, "a1b2")
            stopped_receipt(home)
            case = RenderTests("test_a_missing_receipt")
            case.nonce = nonce
            body = "## Done when\n- The list loads\n"
            found = self.crashes(case.draft(), lambda d: v.render_comment(d, home=home, transcripts=tr, pr_body=body))
            self.assertEqual(found, [])

    def test_records_that_say_pictures_are_owed(self):
        rec = good_record(pictures={"due": 4, "owed": RecordParseTests.OWED})
        self.assertEqual(self.crashes(rec, lambda r: v.parse_comment(comment_with(r), sha=SHA)), [])

    def test_drafts_and_records_of_a_run_that_owes_pictures(self):
        with tempfile.TemporaryDirectory() as tmp:
            home, tr = os.path.join(tmp, "home"), os.path.join(tmp, "tr")
            nonce = v.new_nonce()
            transcript(os.path.join(tr, "p/s/subagents/agent-a1b2.jsonl"), "brief " + nonce, "a1b2")
            case = RenderTests("test_a_missing_receipt")
            case.nonce = nonce
            body = "## Done when\n- The list loads\n"
            said = {"pictures_due": {"invoices": RenderTests.DUE}, "screenshots_section": RenderTests.REFUSED}
            stopped_receipt(home, **said)
            draft = case.draft(pictures_owed="stop exited 1, so no base run was taken")
            call = lambda d: v.render_comment(d, home=home, transcripts=tr, pr_body=body)  # noqa: E731
            self.assertIn("pictures owed", call(draft))
            self.assertEqual(self.crashes(draft, call), [])

            def with_record(rec):
                stopped_receipt(home, **(rec if isinstance(rec, dict) else {}))
                return call(draft)
            self.assertEqual(self.crashes(said, with_record), [])

    def test_areas(self):
        with tempfile.TemporaryDirectory() as root:
            for g in ("invoices", "clients"):
                write(os.path.join(root, ".claude/verification/guides/%s.md" % g), GUIDE)
            found = self.crashes(areas_doc(egress={"allow": ["db.example.com"]}),
                                 lambda d: v.parse_areas(json.dumps(d), root=root))
            self.assertEqual(found, [])


class TrailingNewlineTests(unittest.TestCase):
    """A Python `$` also matches just before a final newline, so a name such as "invoices\\n" passed
    a pattern ending in `$` and reached paths and file names with the newline in it
    (claude-config#2957)."""

    def test_no_module_pattern_ends_in_a_dollar(self):
        # Every script of the skill, not only this one: shoot_native.py and screenshots.py anchored
        # their file, folder and artifact names the same way.
        import importlib
        import re
        scripts = sorted(f[:-3] for f in os.listdir(HERE)
                         if f.endswith(".py") and not f.startswith("test_"))
        self.assertIn("shoot_native", scripts)
        loose = sorted("%s.%s" % (mod, name) for mod in scripts
                       for name, val in vars(importlib.import_module(mod)).items()
                       if isinstance(val, re.Pattern) and val.pattern.endswith("$")
                       and not val.pattern.endswith("\\$"))
        self.assertEqual(loose, [], "these patterns accept a trailing newline; end them with \\Z")
        self.assertFalse(v.glob_to_regex("src/*.ts").pattern.endswith("$"))

    def test_shot_folder_and_artifact_names_with_a_trailing_newline_are_refused(self):
        import screenshots
        import shoot_native
        for rx, good in ((shoot_native.FILE_RE, "rows-light.png"), (screenshots.FOLDER_RE, "pr-12/" + SHA),
                         (screenshots.ARTIFACT_RE, "https://claude.ai/artifact/abcdefgh12")):
            self.assertTrue(rx.match(good), (rx.pattern, good))
            self.assertIsNone(rx.match(good + "\n"), (rx.pattern, good))

    def test_names_with_a_trailing_newline_are_refused(self):
        for rx, good in ((v.AREA_NAME, "invoices"), (v.SHA_RE, SHA), (v.RECEIPT_ID_RE, RECEIPT_ID),
                         (v.AGENT_ID_RE, "agent-1"), (v.CHECK_ID_RE, "C1"), (v.DONE_ID_RE, "D1"),
                         (v.SHOT_RE, "list.png"), (v.NONCE_RE, "vg-0123456789abcdef"),
                         (v.LOCAL_URL, "http://127.0.0.1:4173"), (v.EGRESS_HOST, "api.example.com"),
                         (v.SLUG_RE, "owner/name")):
            self.assertTrue(rx.match(good), (rx.pattern, good))
            self.assertIsNone(rx.match(good + "\n"), (rx.pattern, good))

    def test_an_area_named_with_a_newline_is_refused(self):
        with tempfile.TemporaryDirectory() as root:
            write(os.path.join(root, ".claude/verification/guides/invoices.md"), GUIDE)
            write(os.path.join(root, ".claude/verification/guides/clients.md"), GUIDE)
            doc = areas_doc()
            doc["areas"][0]["name"] = "invoices\n"
            with self.assertRaises(v.VerificationError):
                v.parse_areas(json.dumps(doc), root=root)

    def test_a_glob_does_not_match_a_path_with_a_trailing_newline(self):
        self.assertTrue(v.glob_matches("src/a.ts", "src/a.ts"))
        self.assertFalse(v.glob_matches("src/a.ts", "src/a.ts\n"))
        self.assertFalse(v.glob_matches("src/**", "src/a.ts\n"))

    def test_a_tally_repository_with_a_trailing_newline_is_refused(self):
        with self.assertRaises(v.VerificationError):
            v.tally_file("owner/name\n", home="/nonexistent")


class SkillDocTests(unittest.TestCase):
    """The rules the RUN brief must carry, read from SKILL.md itself."""

    def setUp(self):
        with open(os.path.join(HERE, "..", "SKILL.md")) as f:
            self.text = f.read()

    def test_frontmatter(self):
        self.assertTrue(self.text.startswith("---\nname: verification-guides\n"))
        self.assertIn("\ndescription: ", self.text.split("\n---", 1)[0])

    def test_the_three_procedures(self):
        for heading in ("## CREATE", "## MAINTAIN", "## RUN"):
            self.assertIn(heading, self.text)

    def test_run_brief_carries_the_subagent_rules(self):
        for phrase in ("never call a Playwright tool", "payload/CLAUDE.md", "run_session.py drive",
                       "run_session.py stop", "detached worktree", "hand back"):
            self.assertIn(phrase, self.text)

    def test_the_runner_writes_the_screenshots_section_and_nobody_edits_the_body_by_hand(self):
        start = self.text.index("\n## RUN")
        run = " ".join(self.text[start:self.text.index("\n## ", start + 1)].split())
        # assertTrue throughout, so a failure names the phrase rather than printing the whole section.
        for phrase in ("run_session.py compare <head receipt id>", "--base-receipt", "screenshots_section",
                       "screenshots-body-not-written", "never any other part of the description", "base-is-head",
                       "base-run-kept"):
            self.assertTrue(phrase in run, "RUN does not say %r" % phrase)
        brief = " ".join(l[1:].strip() for l in self.text[start:].splitlines() if l.startswith(">"))
        for phrase in ("run_session.py compare <head receipt id> --base <base sha>", "base-run-kept",
                       "what it printed or its refusal word for word"):
            self.assertTrue(phrase in brief, "the runner's brief does not say %r, and the runner reads nothing else"
                            % phrase)
        for gone in ("--scripts-of", "--side base", "fetch origin"):
            self.assertFalse(gone in brief, "the runner's brief still has the base run done by hand: %r" % gone)
        for gone in ("gh pr edit", "screenshots.py render --manifest"):
            self.assertFalse(gone in run, "RUN still tells somebody to run %r by hand" % gone)

    def test_the_runners_brief_says_how_a_draft_answers_for_the_pictures_its_areas_owe(self):
        start = self.text.index("\n## RUN")
        brief = " ".join(l[1:].strip() for l in self.text[start:].splitlines() if l.startswith(">"))
        for phrase in ('"pictures_owed"', "every head picture step 5 shot", "render-pictures-left-out",
                       "render-pictures-unpublished"):
            self.assertTrue(phrase in brief, "the runner's brief does not say %r, and the runner reads nothing else"
                            % phrase)
        run = " ".join(self.text[start:self.text.index("\n## ", start + 1)].split())
        for phrase in ("pictures_due", "screenshots-owed", "VERIFICATION_NATIVE_SHOT",
                       "names every head picture in `screenshots`", "takes a new head run and a new record",
                       "a head picture it never took cannot be taken once it has stopped"):
            self.assertTrue(phrase in run, "RUN does not say %r" % phrase)

    def test_the_optional_serve_settings_and_their_refusals_are_documented(self):
        for phrase in ("areas-serve-incomplete", "areas-web-needs-serve", "every area is native"):
            self.assertIn(phrase, self.text)
        folder = os.path.join(HERE, "..")
        pages = sorted(name for name in os.listdir(folder) if name.endswith(".md"))
        self.assertIn("run-folders.md", pages)
        for name in pages:
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                self.assertNotIn("A run also still needs `url`, `serve` and `ready`", f.read(), name)

    def test_maintain_names_who_decides(self):
        self.assertIn("the runner, not the builder", self.text)
        self.assertIn("old check, the new check and why", self.text)

    def model_section(self):
        start = self.text.index("## Model check guides")
        nxt = self.text.find("\n## ", start + 1)
        return " ".join(self.text[start:nxt if nxt != -1 else len(self.text)].split())

    def test_the_model_check_steps_the_agent_is_held_to(self):
        """Each step #3471 lists, said in the skill where a session doing a model check reads it."""
        sec = self.model_section()
        for phrase in ("approved by Dan, one sentence at a time, before anything is modeled",
                       "what the rules leave out",
                       "written from the code",
                       "not to pass emptily",
                       "must fail first",
                       "broken on purpose",
                       "No rule is loosened",
                       "shortest failing path",
                       "plain words",
                       "model_tools.py check",
                       "could not run",
                       "AskUserQuestion",
                       "never picks for him",
                       "guide stale",
                       "Offered",
                       "MIT license"):
            self.assertIn(phrase, sec)

    def test_the_tools_text_says_what_the_recorded_checksum_proves(self):
        """The TLA+ project's release notes give no SHA-256, so no sentence may tell a session to
        copy one, and one a session computes from its own download must never read as a verified
        jar. What the releases do give differs from one release to the next, so the text says which
        releases were read and when, and never that every release gives the same."""
        sec = self.model_section()
        for phrase in ("a SHA-1 for the files of some releases", "a SHA-256 for none",
                       "GitHub shows a SHA-256 digest of its own", "read from GitHub on 2026-11-29",
                       "with its `sha256:` prefix left on", "proves nothing", "an asked step",
                       "Dan decides what to trust", "never write that into the record"):
            self.assertIn(phrase, sec)
        for gone in ("equals the published checksum", "checksum published beside that release",
                     "a SHA-1 for each release file", "no published value"):
            self.assertNotIn(gone, sec)

    def test_the_skill_says_how_the_merge_check_judges_a_model_check_area(self):
        text = " ".join(self.text.split())
        for phrase in ("refuses the area as `model-check-area`",
                       "whatever record the pull request carries",
                       "the guide on the base branch decides the kind"):
            self.assertIn(phrase, text)

    def test_no_page_of_the_skill_spells_the_plan_list(self):
        folder = os.path.join(HERE, "..")
        pages = sorted(name for name in os.listdir(folder) if name.endswith(".md"))
        self.assertIn("run-folders.md", pages)
        for name in pages:
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                page = f.read()
            self.assertNotIn("Still possible:", page, name)
            self.assertNotIn("Kept true by:", page, name)


if __name__ == "__main__":
    unittest.main()
