"""Checks for jdiff.py and the page script read_lines.js (claude-config#1853).

Run by hooks/lib/skill-python-tests.py, which finds every test_*.py under payload/skills.

journey_v1.json is shaped on a real fetch-journey result (journey 298, version 111, read on
2026-10-28): one flat "flow" list holding lines (source, target, sourceHandle) and nodes (id, type,
data with friendlyId, layout fields, analyticsData whose counts move on every read). Every id, name
and address in it is invented. The exit names on the conditional node ("yes", "no") are invented
too: the journey read had no conditional node.
"""
import copy
import html
import html.parser
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(HERE)
JDIFF = os.path.join(SKILL, "jdiff.py")
PAGE_SCRIPT = os.path.join(SKILL, "read_lines.js")
CLICK_SCRIPT = os.path.join(SKILL, "click_point.js")
HARNESS = os.path.join(HERE, "page_harness.js")

with open(os.path.join(HERE, "journey_v1.json"), encoding="utf-8") as f:
    V1 = json.load(f)

N = {  # node number to its id in the fixture
    1: "a0000001-0000-4000-8000-000000000001",
    3: "a0000003-0000-4000-8000-000000000003",
    14: "a0000014-0000-4000-8000-000000000014",
    15: "a0000015-0000-4000-8000-000000000015",
    16: "a0000016-0000-4000-8000-000000000016",
}
EDITOR_URL = "https://app.regal.io/orchestration/journeys/" + V1["id"]


def run(*args):
    p = subprocess.run([sys.executable, "-I", JDIFF, *args], capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout + p.stderr


def element(flow, **match):
    for e in flow:
        if all(e.get(k) == v for k, v in match.items()):
            return e
    raise AssertionError(f"fixture has no element matching {match}")


class HtmlToTree(html.parser.HTMLParser):
    """The fixture HTML as the JSON tree page_harness.js builds its document from."""
    VOID = {"path", "rect", "br", "img", "input"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = {"children": []}
        self.stack = [self.root]

    def handle_starttag(self, tag, attrs):
        node = {"tag": tag, "attrs": {k: (v if v is not None else "") for k, v in attrs}, "children": []}
        self.stack[-1]["children"].append(node)
        if tag not in self.VOID:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        self.stack[-1]["children"].append({"tag": tag, "attrs": dict(attrs), "children": []})

    def handle_endtag(self, tag):
        if tag in self.VOID:
            return
        if self.stack[-1].get("tag") != tag:
            raise AssertionError(f"fixture HTML is not well formed: </{tag}> closes <{self.stack[-1].get('tag')}>")
        self.stack.pop()

    def handle_data(self, data):
        self.stack[-1]["children"].append({"text": data})


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="jdiff-test-")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def write(self, name, obj):
        path = os.path.join(self.tmp, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write(obj if isinstance(obj, str) else json.dumps(obj))
        return path

    def snapshot(self, journey=None):
        src = self.write("fetch-v1.json", journey or V1)
        out = os.path.join(self.tmp, "snap.json")
        rc, text = run("snap", src, out)
        self.assertEqual(rc, 0, text)
        return out

    def canvas_from_flow(self, flow, url=EDITOR_URL, handles=True):
        """What read_lines.js returns for a canvas showing exactly this flow."""
        lines, nodes = [], []
        for e in flow:
            if "source" in e and "target" in e:
                line = {"edge": e["id"], "from": e["source"], "to": e["target"]}
                if handles:
                    line["handle"] = e.get("sourceHandle")
                lines.append(line)
            else:
                nodes.append({"id": e["id"], "label": e["type"]})
        return {"source": "react-flow canvas", "page": url, "lines": lines, "nodes": nodes,
                "unreadable": [], "handles": "read" if handles else "none"}

    def page_script(self, html_text, url=EDITOR_URL):
        if shutil.which("node") is None:
            self.fail("node is not on PATH, so the page script could not be run against its fixture DOM")
        parser = HtmlToTree()
        parser.feed(html_text)
        parser.close()
        tree = self.write("tree.json", parser.root["children"])
        args = ["node", HARNESS, tree, PAGE_SCRIPT] + ([url] if url else [])
        p = subprocess.run(args, capture_output=True, text=True, timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)


class Snap(Base):
    def test_snap_records_every_node_and_line(self):
        snap = json.load(open(self.snapshot(), encoding="utf-8"))
        self.assertEqual(snap["journey"]["friendlyId"], 900)
        self.assertEqual(snap["journey"]["version"], 4)
        self.assertEqual(sorted(n["number"] for n in snap["nodes"].values()), [1, 3, 14, 15, 16])
        self.assertEqual(len(snap["lines"]), 5)
        no_line = [l for l in snap["lines"] if l["from"] == N[3] and l["to"] == N[14]]
        self.assertEqual(no_line[0]["handle"], "no")
        # Settings keep what a person sets and drop what moves on its own.
        webhook = snap["nodes"][N[14]]["settings"]
        self.assertEqual(webhook["data"]["webhookUrl"], "https://example.invalid/tasks/update")
        self.assertNotIn("analyticsData", webhook["data"])
        self.assertNotIn("position", webhook)

    def test_snap_refuses_to_overwrite_a_snapshot(self):
        out = self.snapshot()
        before = open(out, encoding="utf-8").read()
        rc, text = run("snap", self.write("other.json", V1), out)
        self.assertEqual(rc, 2, text)
        self.assertEqual(open(out, encoding="utf-8").read(), before)

    def test_snap_reads_the_mcp_text_wrapper(self):
        wrapped = [{"type": "text", "text": json.dumps(V1)}]
        src = self.write("wrapped.json", wrapped)
        rc, text = run("snap", src, os.path.join(self.tmp, "s.json"))
        self.assertEqual(rc, 0, text)

    def test_snap_refuses_what_is_not_a_journey(self):
        for name, content in [("empty.json", ""), ("broken.json", "{\"flow\": ["),
                              ("noflow.json", {"id": "x", "version": 1}),
                              ("emptyflow.json", {"id": "x", "version": 1, "flow": []})]:
            rc, text = run("snap", self.write(name, content), os.path.join(self.tmp, name + ".snap"))
            self.assertEqual(rc, 2, f"{name}: {text}")
            self.assertFalse(os.path.exists(os.path.join(self.tmp, name + ".snap")), name)

    def test_snap_of_a_missing_file_is_an_error(self):
        rc, text = run("snap", os.path.join(self.tmp, "nope.json"), os.path.join(self.tmp, "s.json"))
        self.assertEqual(rc, 2, text)


class DiffSavedVersion(Base):
    def test_identical_versions_exit_0(self):
        snap = self.snapshot()
        rc, text = run("diff", snap, self.write("same.json", V1))
        self.assertEqual(rc, 0, text)
        self.assertIn("No differences", text)

    def test_a_clean_read_back_says_settings_were_compared_whatever_the_journey_is_called(self):
        named = copy.deepcopy(V1)
        named["name"] = "Leads from the canvas form"
        snap = self.snapshot(named)
        rc, text = run("diff", snap, self.write("same.json", named))
        self.assertEqual(rc, 0, text)
        self.assertIn("every line and every node setting matches", text)

    def test_counts_and_layout_moving_are_not_differences(self):
        snap = self.snapshot()
        later = copy.deepcopy(V1)
        later["version"] = 5
        for e in later["flow"]:
            if "position" in e:
                e["position"] = {"x": 0, "y": 0}
                e["positionAbsolute"] = {"x": 0, "y": 0}
                e["selected"] = True
            if "analyticsData" in e.get("data", {}):
                e["data"]["analyticsData"]["currentUserCount"] += 40
        rc, text = run("diff", snap, self.write("later.json", later))
        self.assertEqual(rc, 0, text)

    def test_a_moved_line_and_a_changed_setting_are_listed(self):
        snap = self.snapshot()
        later = copy.deepcopy(V1)
        later["version"] = 5
        moved = element(later["flow"], source=N[3], sourceHandle="no")
        moved["target"] = N[15]
        moved["id"] = "e0000099-0000-4000-8000-000000000099"
        element(later["flow"], id=N[14])["data"]["webhookUrl"] = "https://example.invalid/tasks/v2"
        rc, text = run("diff", snap, self.write("later.json", later))
        self.assertEqual(rc, 1, text)
        self.assertIn("Lines removed (1)", text)
        self.assertIn("Lines added (1)", text)
        self.assertIn('node 3 "Agent Assigned?", exit no, to node 14 "Update Tasks in Queue"', text)
        self.assertIn('node 3 "Agent Assigned?", exit no, to node 15', text)
        self.assertIn("data.webhookUrl", text)
        self.assertIn("https://example.invalid/tasks/v2", text)
        self.assertNotIn("position", text)
        self.assertNotIn("analyticsData", text)

    def test_a_line_moved_between_exits_is_listed(self):
        snap = self.snapshot()
        later = copy.deepcopy(V1)
        element(later["flow"], source=N[3], sourceHandle="no")["sourceHandle"] = "yes"
        rc, text = run("diff", snap, self.write("later.json", later))
        self.assertEqual(rc, 1, text)
        self.assertIn("exit no, to node 14", text)
        self.assertIn("exit yes, to node 14", text)

    def test_one_row_of_a_list_setting_changed_names_the_row(self):
        snap = self.snapshot()
        later = copy.deepcopy(V1)
        rows = element(later["flow"], id=N[16])["data"]["profileAttributesList"]
        rows["r2"]["profileAttrValue"] = "false"
        rc, text = run("diff", snap, self.write("later.json", later))
        self.assertEqual(rc, 1, text)
        # Regal keys these rows by random ids, so the row is also named by the attribute it sets.
        self.assertIn("data.profileAttributesList.r2 (customProperties.reassigned).profileAttrValue", text)

    def test_a_node_added_and_a_node_removed_are_listed(self):
        snap = self.snapshot()
        later = copy.deepcopy(V1)
        later["flow"] = [e for e in later["flow"] if e.get("id") != N[15] and e.get("target") != N[15]]
        later["flow"].append({"id": "a0000020-0000-4000-8000-000000000020", "type": "delay",
                              "data": {"friendlyId": 20, "days": "1", "delayType": "standard"},
                              "position": {"x": 1, "y": 1}})
        rc, text = run("diff", snap, self.write("later.json", later))
        self.assertEqual(rc, 1, text)
        self.assertIn("Nodes removed (1)", text)
        self.assertIn("node 15", text)
        self.assertIn("Nodes added (1)", text)
        self.assertIn("node 20", text)

    def test_a_different_journey_is_an_error_not_a_diff(self):
        snap = self.snapshot()
        other = copy.deepcopy(V1)
        other["id"] = "0a1b2c3d-0000-4000-8000-000000000901"
        rc, text = run("diff", snap, self.write("other.json", other))
        self.assertEqual(rc, 2, text)
        self.assertNotIn("No differences", text)


class DiffCanvas(Base):
    def test_a_canvas_matching_the_snapshot_exits_0(self):
        snap = self.snapshot()
        rc, text = run("diff", snap, self.write("canvas.json", self.canvas_from_flow(V1["flow"])))
        self.assertEqual(rc, 0, text)
        self.assertIn("No differences", text)

    def test_a_removed_line_is_listed_exactly(self):
        snap = self.snapshot()
        canvas = self.canvas_from_flow(V1["flow"])
        canvas["lines"] = [l for l in canvas["lines"] if not (l["from"] == N[14] and l["to"] == N[15])]
        rc, text = run("diff", snap, self.write("canvas.json", canvas))
        self.assertEqual(rc, 1, text)
        self.assertIn("Lines removed (1)", text)
        self.assertIn('node 14 "Update Tasks in Queue" to node 15', text)
        self.assertNotIn("Lines added", text)

    def test_an_added_line_without_a_readable_exit_says_so(self):
        snap = self.snapshot()
        canvas = self.canvas_from_flow(V1["flow"])
        canvas["lines"].append({"edge": "reactflow__edge-new", "from": N[3], "to": N[15]})
        canvas["handles"] = "some"
        rc, text = run("diff", snap, self.write("canvas.json", canvas))
        self.assertEqual(rc, 1, text)
        self.assertIn("Lines added (1)", text)
        self.assertIn('node 3 "Agent Assigned?", exit not read from the canvas, to node 15', text)
        self.assertNotIn("Lines removed", text)

    def test_a_line_whose_edge_the_snapshot_holds_takes_its_exit_from_the_snapshot(self):
        snap = self.snapshot()
        rc, text = run("diff", snap, self.write("canvas.json", self.canvas_from_flow(V1["flow"], handles=False)))
        self.assertEqual(rc, 0, text)

    def test_a_node_on_the_canvas_the_snapshot_lacks_is_named_by_its_label(self):
        snap = self.snapshot()
        canvas = self.canvas_from_flow(V1["flow"])
        canvas["nodes"].append({"id": "f0000001-0000-4000-8000-000000000001", "label": "Conditional Marcia call?"})
        canvas["lines"].append({"edge": "new1", "from": N[3], "to": "f0000001-0000-4000-8000-000000000001", "handle": "no"})
        rc, text = run("diff", snap, self.write("canvas.json", canvas))
        self.assertEqual(rc, 1, text)
        self.assertIn('new node "Conditional Marcia call?"', text)

    def test_unreadable_lines_are_an_error(self):
        snap = self.snapshot()
        canvas = self.canvas_from_flow(V1["flow"])
        canvas["unreadable"] = [{"edge": "x", "label": None}]
        rc, text = run("diff", snap, self.write("canvas.json", canvas))
        self.assertEqual(rc, 2, text)

    def test_a_page_script_error_is_an_error(self):
        snap = self.snapshot()
        rc, text = run("diff", snap, self.write("canvas.json", {"source": "react-flow canvas", "error": "no canvas"}))
        self.assertEqual(rc, 2, text)
        self.assertIn("no canvas", text)

    def test_a_canvas_of_another_journey_is_an_error(self):
        snap = self.snapshot()
        canvas = self.canvas_from_flow(V1["flow"], url="https://app.regal.io/orchestration/journeys/0a1b2c3d-0000-4000-8000-000000000901")
        rc, text = run("diff", snap, self.write("canvas.json", canvas))
        self.assertEqual(rc, 2, text)

    def test_unreadable_input_is_an_error_never_no_differences(self):
        snap = self.snapshot()
        for args in [(snap, os.path.join(self.tmp, "missing.json")),
                     (snap, self.write("empty.json", "")),
                     (snap, self.write("garbage.json", "not json")),
                     (snap, self.write("shape.json", {"hello": 1})),
                     (os.path.join(self.tmp, "missing-snap.json"), self.write("v1.json", V1)),
                     (self.write("not-a-snap.json", V1), self.write("v1b.json", V1))]:
            rc, text = run("diff", *args)
            self.assertEqual(rc, 2, f"{args}: {text}")
            self.assertNotIn("No differences", text)

    def test_no_arguments_is_an_error(self):
        rc, text = run()
        self.assertEqual(rc, 2, text)


class PageScript(Base):
    def setUp(self):
        super().setUp()
        with open(os.path.join(HERE, "canvas.html"), encoding="utf-8") as f:
            self.canvas_html = f.read()

    def test_reads_every_line_and_node_and_nothing_else(self):
        out = self.page_script(self.canvas_html)
        self.assertNotIn("error", out)
        pairs = sorted((l["from"], l["to"]) for l in out["lines"])
        want = sorted((e["source"], e["target"]) for e in V1["flow"] if "source" in e)
        self.assertEqual(pairs, want)
        self.assertEqual(sorted(n["id"] for n in out["nodes"]), sorted(N.values()))
        self.assertEqual(out["unreadable"], [])
        self.assertEqual(out["page"], EDITOR_URL)
        labels = {n["id"]: n["label"] for n in out["nodes"]}
        self.assertIn("Update Tasks in Queue", labels[N[14]])

    def test_reads_the_exit_when_the_page_exposes_it(self):
        out = self.page_script(self.canvas_html)
        by_pair = {(l["from"], l["to"]): l for l in out["lines"]}
        self.assertEqual(by_pair[(N[3], N[14])]["handle"], "no")
        self.assertIn("handle", by_pair[(N[1], N[3])])
        self.assertIsNone(by_pair[(N[1], N[3])]["handle"])
        self.assertNotIn("handle", by_pair[(N[3], N[16])])
        self.assertEqual(out["handles"], "some")

    def test_the_unchanged_canvas_diffs_clean_against_its_snapshot(self):
        snap = self.snapshot()
        canvas = self.write("canvas.json", self.page_script(self.canvas_html))
        rc, text = run("diff", snap, canvas)
        self.assertEqual(rc, 0, text)

    def test_a_line_dragged_to_the_wrong_node_is_caught(self):
        # The 2026-10-28 case: a drag that missed its handle. Here the line from 16 lands on 15.
        edited = self.canvas_html.replace(
            f'aria-label="Edge from {N[16]} to {N[14]}"', f'aria-label="Edge from {N[16]} to {N[15]}"')
        self.assertNotEqual(edited, self.canvas_html)
        snap = self.snapshot()
        rc, text = run("diff", snap, self.write("canvas.json", self.page_script(edited)))
        self.assertEqual(rc, 1, text)
        self.assertIn('node 16 "Set Booking Details" to node 14', text)
        self.assertIn('node 16 "Set Booking Details" to node 15', text)

    def test_a_line_with_no_readable_label_is_reported_not_skipped(self):
        edited = self.canvas_html.replace(f'aria-label="Edge from {N[14]} to {N[15]}"', "")
        out = self.page_script(edited)
        self.assertEqual(len(out["unreadable"]), 1)
        self.assertEqual(len(out["lines"]), 4)

    def test_a_page_with_no_canvas_is_an_error(self):
        out = self.page_script("<div class=\"app\"><p>Loading</p></div>")
        self.assertIn("error", out)


def uid(kind, i):
    return f"{kind}{i:07d}-0000-4000-8000-{i:012d}"


def made_up_journey(node_count, line_count):
    ids = [uid("b", i) for i in range(node_count)]
    flow = [{"id": n, "type": "conditional", "data": {"friendlyId": i, "conditionalName": f"Made up step number {i}, a question?"}}
            for i, n in enumerate(ids)]
    for k in range(line_count):
        src, exit_name, dst = ids[k // 2], ("yes", "no")[k % 2], ids[(k + 1) % node_count]
        flow.append({"id": f"{src}-{exit_name}-to-{dst}", "source": src, "target": dst, "sourceHandle": exit_name})
    return {"id": V1["id"], "version": 1, "friendlyId": 901, "name": "Made up journey", "flow": flow}


def canvas_of(journey, handles=True):
    edges, nodes = [], []
    for e in journey["flow"]:
        if "source" in e:
            fiber = f' data-fake-fiber-handle="{e["sourceHandle"]}"' if handles else ""
            edges.append(f'<g class="react-flow__edge" data-testid="rf__edge-{e["id"]}" '
                         f'aria-label="Edge from {e["source"]} to {e["target"]}"{fiber}></g>')
        else:
            nodes.append(f'<div class="react-flow__node" data-id="{e["id"]}">{e["data"]["conditionalName"]}</div>')
    return "<svg>" + "".join(edges) + "</svg>" + "".join(nodes)


class ToolRead(Base):
    def setUp(self):
        super().setUp()
        with open(os.path.join(HERE, "canvas.html"), encoding="utf-8") as f:
            self.canvas_html = f.read()

    def edited(self, old, new):
        self.assertEqual(self.canvas_html.count(old), 1, old)
        return self.canvas_html.replace(old, new)

    def tool(self, html_text, options, script=PAGE_SCRIPT, url=EDITOR_URL):
        with open(script, encoding="utf-8") as f:
            text = f.read()
        self.assertTrue(text.endswith("\n})();\n"), f"{script} does not end with the line the skill says to change")
        ready = self.write("ready.js", text[: -len("})();\n")] + "})(" + options + ");\n")
        parser = HtmlToTree()
        parser.feed(html_text)
        parser.close()
        tree = self.write("tree.json", parser.root["children"])
        p = subprocess.run(["node", HARNESS, tree, ready, url, "tool"], capture_output=True, text=True, timeout=60)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout

    def parts(self, html_text, **kw):
        texts = [self.tool(html_text, "{part: 1}", **kw)]
        first = self.compact(texts[0])
        texts += [self.tool(html_text, f"{{part: {n}}}", **kw) for n in range(2, first["parts"] + 1)]
        return texts

    def compact(self, text):
        try:
            obj = json.loads(text)
        except json.JSONDecodeError:
            obj = None
        self.assertIsInstance(obj, dict, f"no compact read came back: {text[:200]}")
        self.assertEqual(obj.get("format"), "compact 1", text[:200])
        return obj

    def diff(self, snap, texts):
        return run("diff", snap, *[self.write(f"part{i}.json", t) for i, t in enumerate(texts)])


class CompactRead(ToolRead):
    def test_the_full_read_is_byte_for_byte_what_it_was(self):
        parser = HtmlToTree()
        parser.feed(self.canvas_html)
        tree = self.write("tree.json", parser.root["children"])
        p = subprocess.run(["node", HARNESS, tree, PAGE_SCRIPT, EDITOR_URL], capture_output=True, timeout=60)
        with open(os.path.join(HERE, "canvas_full_read.json"), "rb") as f:
            self.assertEqual(p.stdout, f.read())

    def test_the_fixture_page_reads_compact_and_diffs_clean(self):
        texts = self.parts(self.canvas_html)
        self.assertEqual(len(texts), 1)
        self.assertLess(len(texts[0]), 1000)
        rc, text = self.diff(self.snapshot(), texts)
        self.assertEqual(rc, 0, text)
        self.assertIn("No differences", text)

    def test_a_moved_line_is_caught(self):
        html_text = self.edited(f'aria-label="Edge from {N[16]} to {N[14]}"', f'aria-label="Edge from {N[16]} to {N[15]}"')
        rc, text = self.diff(self.snapshot(), self.parts(html_text))
        self.assertEqual(rc, 1, text)
        self.assertIn('Lines removed (1):\n  node 16 "Set Booking Details" to node 14 "Update Tasks in Queue"', text)
        self.assertIn('Lines added (1):\n  node 16 "Set Booking Details" to node 15 (delay)', text)

    def test_a_deleted_line_is_caught(self):
        html_text = self.edited(f'aria-label="Edge from {N[14]} to {N[15]}"', "").replace(
            'class="react-flow__edge react-flow__edge-buttonedge" data-testid="rf__edge-e0000005', 'class="gone" data-testid="e0000005')
        rc, text = self.diff(self.snapshot(), self.parts(html_text))
        self.assertEqual(rc, 1, text)
        self.assertIn('Lines removed (1):\n  node 14 "Update Tasks in Queue" to node 15 (delay)', text)
        self.assertNotIn("Lines added", text)

    def test_an_added_line_is_caught(self):
        html_text = self.edited('<g class="react-flow__connection">',
                                f'<g class="react-flow__edge" data-testid="rf__edge-new" data-fake-fiber-handle="yes" '
                                f'aria-label="Edge from {N[3]} to {N[15]}"></g><g class="react-flow__connection">')
        rc, text = self.diff(self.snapshot(), self.parts(html_text))
        self.assertEqual(rc, 1, text)
        self.assertIn('Lines added (1):\n  node 3 "Agent Assigned?", exit yes, to node 15 (delay)', text)
        self.assertNotIn("Lines removed", text)

    def test_a_changed_exit_is_caught_though_the_line_keeps_its_id(self):
        html_text = self.edited('data-fake-fiber-handle="no"', 'data-fake-fiber-handle="yes"')
        rc, text = self.diff(self.snapshot(), self.parts(html_text))
        self.assertEqual(rc, 1, text)
        self.assertIn('Lines removed (1):\n  node 3 "Agent Assigned?", exit no, to node 14', text)
        self.assertIn('Lines added (1):\n  node 3 "Agent Assigned?", exit yes, to node 14', text)

    def test_an_exit_the_page_did_not_show_is_named_not_passed_as_checked(self):
        rc, text = self.diff(self.snapshot(), self.parts(self.canvas_html))
        self.assertEqual(rc, 0, text)
        self.assertIn("Exits not read from the canvas (1)", text)
        self.assertIn('node 3 "Agent Assigned?", exit yes, to node 16', text)
        self.assertNotIn("every line and every node on the canvas matches", text)

    def test_two_ids_that_share_their_first_characters_stay_two(self):
        twin = N[14][:-1] + "5"
        journey = json.loads(json.dumps(V1).replace(N[15], twin))
        html_text = self.canvas_html.replace(N[15], twin)
        snap = self.snapshot(journey)
        rc, text = self.diff(snap, self.parts(html_text))
        self.assertEqual(rc, 0, text)
        moved = html_text.replace(f'aria-label="Edge from {N[16]} to {N[14]}"', f'aria-label="Edge from {N[16]} to {twin}"')
        rc, text = self.diff(snap, self.parts(moved))
        self.assertEqual(rc, 1, text)
        self.assertIn('Lines added (1):\n  node 16 "Set Booking Details" to node 15 (delay)', text)

    def test_a_line_to_a_node_that_is_not_drawn_keeps_its_end(self):
        html_text = self.edited(f'<div class="react-flow__node react-flow__node-delay" data-id="{N[15]}"', '<div class="off"')
        rc, text = self.diff(self.snapshot(), self.parts(html_text))
        self.assertEqual(rc, 1, text)
        self.assertIn("Nodes in the snapshot not on the canvas (1)", text)
        self.assertNotIn("Lines ", text)

    def test_large_journeys_fit_the_tool_and_the_full_read_does_not(self):
        for node_count, line_count, handles in ((60, 90, True), (60, 90, False), (130, 200, True), (400, 700, False)):
            with self.subTest(nodes=node_count, lines=line_count, handles=handles):
                journey = made_up_journey(node_count, line_count)
                html_text = canvas_of(journey, handles)
                texts = self.parts(html_text)
                for t in texts:
                    self.assertNotRegex(t, r"TRUNCATED|BLOCKED")
                    self.assertLess(len(t), 25000)
                if node_count < 400:
                    self.assertEqual(len(texts), 1)
                else:
                    self.assertGreater(len(texts), 1)
                snap = os.path.join(self.tmp, f"snap-{node_count}-{handles}.json")
                rc, text = run("snap", self.write("made-up.json", journey), snap)
                self.assertEqual(rc, 0, text)
                rc, text = self.diff(snap, reversed(texts))
                self.assertEqual(rc, 0, text[:600])
                full = self.tool(html_text, "")
                self.assertIn("TRUNCATED", full)
                self.assertEqual(self.diff(snap, [full])[0], 2)

    def many_parts(self):
        journey = made_up_journey(400, 700)
        return self.snapshot(journey), self.parts(canvas_of(journey)), journey

    def test_a_part_left_out_is_refused_and_named(self):
        snap, texts, _ = self.many_parts()
        self.assertGreater(len(texts), 2)
        rc, text = self.diff(snap, texts[:1] + texts[2:])
        self.assertEqual(rc, 2, text)
        self.assertIn(f"part 2 of {len(texts)}", text)
        self.assertNotIn("No differences", text)

    def test_a_part_given_twice_is_refused(self):
        snap, texts, _ = self.many_parts()
        rc, text = self.diff(snap, texts + texts[:1])
        self.assertEqual(rc, 2, text)
        self.assertIn("part 1", text)

    def test_parts_of_two_reads_are_refused(self):
        snap, texts, journey = self.many_parts()
        first, second = journey["flow"][-1], journey["flow"][-2]
        first["target"], second["target"] = second["target"], first["target"]
        later = self.parts(canvas_of(journey))
        self.assertEqual(len(later), len(texts))
        rc, text = self.diff(snap, texts[:-1] + later[-1:])
        self.assertEqual(rc, 2, text)
        self.assertIn("different reads", text)

    def test_a_part_saved_with_a_row_changed_or_dropped_is_refused(self):
        snap = self.snapshot()
        good = self.compact(self.parts(self.canvas_html)[0])
        for name, old, new in (("a changed exit", "|:no", "|:yes"), ("a dropped row", "\nl|1|2|-", ""), ("a cut row", "|:no", "")):
            with self.subTest(name):
                rows = [r.replace(old, new) for r in good["rows"]]
                self.assertNotEqual(rows, good["rows"], good["rows"])
                rc, text = self.diff(snap, [json.dumps({**good, "rows": rows})])
                self.assertEqual(rc, 2, text)
                self.assertNotIn("No differences", text)
        for broken in ({**good, "rows": None}, {**good, "parts": 0}, {**good, "part": "1"}, {**good, "check": None}, {**good, "rows": [7]}):
            rc, text = self.diff(snap, [json.dumps(broken)])
            self.assertEqual(rc, 2, text)
            self.assertNotIn("Traceback", text)

    def test_a_label_the_tool_would_blank_is_left_out_and_is_no_difference(self):
        snap = self.snapshot()
        for label in ("pick a=made-up; b=2", "?a=made-up&b=2", "a=made-up " + "x" * 90 + ";", "abc.def.madeup", "abcdefMADEUP0123456789"):
            with self.subTest(label):
                html_text = self.edited("<div>Delay</div><div>7 days</div><span>15</span>", html.escape(label))
                texts = self.parts(html_text, url=EDITOR_URL + "?tab=1&view=2")
                self.assertNotIn("BLOCKED", texts[0])
                self.assertNotRegex(texts[0], "(?i)made-?up")
                self.assertIn("(left out: looks like ", texts[0])
                rc, text = self.diff(snap, texts)
                self.assertEqual(rc, 0, text)
        self.assertIn("(left out: looks like cookie or query text)", self.parts(self.edited("7 days", "a=1; b"))[0])

    def test_labels_that_only_together_look_like_a_query_all_come_through(self):
        html_text = self.edited("7 days", "Wait = 7").replace("Update Tasks in Queue", "R&amp;D; tasks 100% | x")
        texts = self.parts(html_text)
        self.assertNotIn("BLOCKED", texts[0])
        self.assertIn("Wait = 7", texts[0])
        self.assertIn("R&D; tasks", texts[0])
        rc, text = self.diff(self.snapshot(), texts)
        self.assertEqual(rc, 0, text)

    def test_an_id_or_an_exit_the_tool_would_blank_refuses_the_read_without_showing_it(self):
        snap = self.snapshot()
        bad = "a=made-up&amp;b=2"
        for name, html_text in (("node id", self.canvas_html.replace(N[15], bad)),
                                ("node id", self.canvas_html.replace(N[15], "abcdefMADEUP0123456789")),
                                ("exit", self.edited('data-fake-fiber-handle="no"', f'data-fake-fiber-handle="{bad}"')),
                                ("line id", self.edited("rf__edge-e0000005-0000-4000-8000-000000000005", f"rf__edge-{bad}"))):
            with self.subTest(name):
                text = self.tool(html_text, "{part: 1}")
                self.assertNotIn("BLOCKED", text)
                self.assertNotRegex(text, "(?i)made-?up")
                rc, said = self.diff(snap, [text])
                self.assertEqual(rc, 2, said)
                self.assertRegex(said, f"{name} on this canvas looks like (cookie or query text|encoded data or a key)")

    def test_unreadable_text_the_tool_would_blank_is_left_out(self):
        html_text = self.edited(f'aria-label="Edge from {N[14]} to {N[15]}"', 'aria-label="a=made-up; b=2"')
        text = self.tool(html_text, "{part: 1}")
        self.assertNotRegex(text, "BLOCKED|made-up")
        rc, said = self.diff(self.snapshot(), [text])
        self.assertEqual(rc, 2, said)
        self.assertIn("(left out: looks like cookie or query text)", said)
        self.assertIn("e0000005", said)

    def test_an_unreadable_label_cut_inside_an_emoji_is_still_reported(self):
        snap = self.snapshot()
        for lead in ("x", "xx"):
            with self.subTest(lead):
                html_text = self.edited(f'aria-label="Edge from {N[14]} to {N[15]}"', f'aria-label="{lead}{chr(0x1F600) * 150}"')
                text = self.tool(html_text, "{part: 1}")
                "".join(self.compact(text)["rows"]).encode("utf-8")
                rc, said = self.diff(snap, [text])
                self.assertEqual(rc, 2, said)
                self.assertIn("could not read", said)

    def test_an_id_with_an_emoji_comes_back_whole(self):
        odd = "node" + chr(0x1F600)
        journey = json.loads(json.dumps(V1).replace(N[15], odd))
        rc, text = self.diff(self.snapshot(journey), self.parts(self.canvas_html.replace(N[15], odd)))
        self.assertEqual(rc, 0, text)

    def test_ids_with_the_marks_the_rows_use_come_back_whole(self):
        odd = "a|b<c>%=é"
        journey = json.loads(json.dumps(V1).replace(N[15], odd))
        html_text = self.canvas_html.replace(N[15], html.escape(odd))
        rc, text = self.diff(self.snapshot(journey), self.parts(html_text))
        self.assertEqual(rc, 0, text)

    def test_a_line_it_cannot_read_is_an_error(self):
        html_text = self.edited(f'aria-label="Edge from {N[14]} to {N[15]}"', "")
        rc, text = self.diff(self.snapshot(), self.parts(html_text))
        self.assertEqual(rc, 2, text)
        self.assertIn("e0000005", text)

    def test_a_page_with_no_canvas_is_an_error(self):
        rc, text = self.diff(self.snapshot(), [self.tool("<p>Loading</p>", "{part: 1}")])
        self.assertEqual(rc, 2, text)
        self.assertIn("no React Flow canvas", text)

    def test_options_it_does_not_know_are_an_error(self):
        snap = self.snapshot()
        for options in ("{part: 2}", "{part: 0}", "{part: '1'}", "{compact: true}", "1", "null"):
            with self.subTest(options):
                rc, text = self.diff(snap, [self.tool(self.canvas_html, options)])
                self.assertEqual(rc, 2, text)
                self.assertRegex(text, r"there is no part 2|run the compact read as \{part: 1\}")

    def test_a_canvas_of_another_journey_is_an_error(self):
        texts = self.parts(self.canvas_html, url=EDITOR_URL[:-1] + "1")
        rc, text = self.diff(self.snapshot(), texts)
        self.assertEqual(rc, 2, text)

    def test_several_files_are_only_for_the_parts_of_a_compact_read(self):
        rc, text = self.diff(self.snapshot(), [json.dumps(V1), json.dumps(V1)])
        self.assertEqual(rc, 2, text)
        self.assertIn("parts", text)


class ClickPoint(ToolRead):
    def page(self, over="", node_rect="400,300,200,100", inside=""):
        return (f'<div class="react-flow__node" data-id="{N[14]}" data-fake-rect="{node_rect}"><span>Update Tasks</span>{inside}</div>'
                f'<div class="react-flow__node" data-id="{N[15]}" data-fake-rect="700,300,100,50">7 days</div>{over}')

    def click(self, html_text, node=N[14]):
        return json.loads(self.tool(html_text, json.dumps(node), script=CLICK_SCRIPT))

    def test_a_clear_node_gives_its_middle(self):
        out = self.click(self.page())
        self.assertEqual((out["x"], out["y"]), (500, 350), out)
        self.assertEqual((out["viewportWidth"], out["viewportHeight"]), (1000, 800))
        self.assertIn("Update Tasks", out["label"])

    def test_a_delete_button_over_the_middle_is_avoided(self):
        out = self.click(self.page('<button class="edgebutton" data-fake-layer="5" data-fake-rect="485,335,30,30">x</button>'))
        self.assertNotIn("error", out)
        self.assertTrue(400 < out["x"] < 600 and 300 < out["y"] < 400, out)
        self.assertFalse(480 < out["x"] < 520 and 330 < out["y"] < 370, out)

    def test_a_button_diagonally_beside_the_middle_is_avoided(self):
        for left, top in ((503, 353), (467, 353), (503, 317), (467, 317)):
            with self.subTest(left=left, top=top):
                out = self.click(self.page(f'<button data-fake-layer="5" data-fake-rect="{left},{top},30,30">x</button>'))
                self.assertNotIn("error", out)
                near = out["x"] + 4 >= left and out["x"] - 4 < left + 30 and out["y"] + 4 >= top and out["y"] - 4 < top + 30
                self.assertFalse(near, out)

    def test_a_cover_or_a_label_the_tool_would_blank_is_left_out_of_the_answer(self):
        for said in ("remove a=made-up", "abcdefMADEUP0123456789", "abc.def.madeup"):
            with self.subTest(said):
                cover = f'<button aria-label="{said}" data-fake-layer="5" data-fake-rect="390,290,220,120">x</button>'
                out = self.click(self.page(cover).replace("Update Tasks", said))
                self.assertIn("In the way: <button>", out["error"])
                self.assertNotRegex(json.dumps(out), "(?i)made-?up|BLOCKED")
                self.assertIn("left out", out["label"])
        out = self.click(self.page().replace("Update Tasks", "a=made-up"))
        self.assertEqual((out["x"], out["y"]), (500, 350))
        self.assertNotIn("made-up", out["label"])

    def test_a_control_inside_the_node_is_avoided(self):
        for inside in ('<button data-fake-rect="485,335,30,30">x</button>',
                       '<div class="react-flow__handle" data-fake-rect="485,335,30,30"></div>'):
            out = self.click(self.page(inside=inside))
            self.assertNotIn("error", out)
            self.assertFalse(480 < out["x"] < 520 and 330 < out["y"] < 370, out)

    def test_a_covered_node_gives_no_point_and_names_the_cover(self):
        out = self.click(self.page('<button class="edgebutton" data-fake-layer="5" data-fake-rect="390,290,220,120">x</button>'))
        self.assertNotIn("x", out)
        self.assertIn("edgebutton", out["error"])

    def test_a_node_off_the_screen_gives_no_point(self):
        out = self.click(self.page(node_rect="1200,300,200,100"))
        self.assertNotIn("x", out)
        self.assertIn("off the screen", out["error"])

    def test_an_unknown_node_or_none_gives_no_point(self):
        for node in ("nope", None, ""):
            out = self.click(self.page(), node)
            self.assertNotIn("x", out)
            self.assertIn("error", out)


if __name__ == "__main__":
    unittest.main()
