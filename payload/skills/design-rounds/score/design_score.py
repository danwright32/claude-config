#!/usr/bin/env python3
"""design_score.py: score a built screen against its settled design (claude-config#1364).

    python3 design_score.py score <capture folder>     score a capture, write score.json, print it
    python3 design_score.py show <score.json>          print a score file, after checking it holds
    python3 design_score.py frames <settled design>    the frames it declares, as JSON, for an adapter
    python3 design_score.py post <score.json> --repo <owner/name> --pr <number>
                                                       post it on the pull request and on its
                                                       milestone's Match the settled design issue

Dan, 2026-10-19: "you'd know you're done not when all issues are completed but instead when the
match up score is equal to each other so the designs are exactly alike." A milestone built from a
settled design is done when BOTH halves of this score are 100%:

  decisions  every decision in the design's decision map that has an automated check passes it, on
             every frame it is checked on. The map is the denominator, never the checks: a decision
             with no check is UNCHECKED and counts as not met, so deleting a check cannot raise the
             score. A decision too visual for a check says "verify": "picture" in the map and rests
             on the picture half; one proven by some other test says "verify": "elsewhere" and
             "provenBy". Both are listed every time and left out of the count.
  pictures   every frame of the design, drawn at the frame's own width, beside the build drawing
             the same fixture data. A pixel matches when no channel (R, G, B, A) differs by more
             than TOLERANCE out of 255. Area only one side has counts as different, never as
             matching. A frame is 100% only when every compared pixel matches.

A deliberate difference reaches 100% only by a new design round, or by a named exception Dan
approves, recorded in the design file in his words, which the score then skips and lists every time.

THE CAPTURE is what a platform adapter (web: a Playwright screenshot of a fixture route; SwiftUI: a
snapshot test; terminal: a Claude Code mod's own band, from its committed fixture, drawn through the
shared terminal in the design's window, capture-terminal.mjs) leaves in a folder, so the comparing and
counting here are the same for all of them:

    capture.json
    {"format": "design-capture", "version": 1,
     "platform": "web" | "swiftui" | "terminal",
     "designFile": "/abs/path/docs/design/team-capacity.html",   (or relative to the folder)
     "build": "what was drawn: a URL, a test name",
     "commit": "<the build's git commit>", "dirty": false,      (uncommitted changes when drawn)
     "capturedAt": "<ISO time>",
     "reads": ["src/app/capacity/page.tsx", "src/styles/tokens.css"],   (only when the adapter made it)
     "frames": [{"id": "f1",
                 "designImage": "f1-design.png", "builtImage": "f1-built.png",
                 "builtError": "<why the build could not be drawn>",      (only when it could not)
                 "designError": "<what kept the design's own frame from being drawn whole>",
                                (only then: its builder or its screenShown threw, in the settled file's
                                own words from designFrameTrouble, claude-config#1539; no score)
                 "checks": [{"id": "D1", "ok": true, "detail": "", "threw": false}],
                 "designChecks": [...the same checks run on the design's frame...]}]}

"reads" is every file the build's preview pulls in (its components, styles and tokens, and whatever
else decides what it draws) with the capture's own inputs, each a path from the root of the
repository as git names it (claude-config#4474). It is kept on the score, and the close gate carries
the score to other code only where none of those files differs. So it is worked out by the app's own
tooling, never guessed, and by a command the adapter itself runs on the commit it draws, never read
from a file made earlier: a capture with none makes a score that counts only on the code it was
measured on, and one whose "reads" is not such a list is no score. "capturedAt", whole seconds in
UTC as the adapters write it, is what the gate orders scores by, and a score without it is never
carried.

"designChecks" is the positive control: a check the design itself fails is wrong, so the score
refuses to read it as the build's fault. An adapter that cannot run its checks on the design (a
SwiftUI test cannot run on an HTML frame) leaves it out, and the score says so.

THE DESIGN FILE carries three JSON blocks (<script type="application/json" id="...">):
  decision-map       {"decisions": [{"id", "decision", "requirement" | "noCode", "verify"?, "provenBy"?}]}
                     "requirements"?: [{"number", "text"}], the design's own (claude-config#1401),
                     held by check-decision-map.py and not read by the score
  design-frames      {"frames": [{"id": "f1", "title": "Tomorrow, light", "width": 1280, "height"?: 900}]}
                     no height: the full page, as tall as it draws
                     "chrome"?: "edit", on every frame or none, for a design whose frames were captured
                     from different pages (claude-config#1474): the page that frame is drawn in, kept on
                     its row and said beside it; designFrameDocument(<id>) draws each in its own already
                     "kind"?: "email" | "document" | "new-product" | "slack", for a design drawn with no product
                     page around it (claude-config#1393); recorded in the score and said in its report
                     | "terminal", for a Claude Code mod's screen drawn in the shared terminal
                     (claude-config#1413): its decisions are scored like any others, and its pictures
                     are measured only from a capture the terminal adapter made (#1414); from any other
                     capture its picture half is said to be unmeasured, so it is no score
  design-exceptions  {"exceptions": [{"id": "X1", "decision": "D7" | "frame": "f3", "region"?: [x, y, w, h],
                                      "words": "Dan's own words", "date": "YYYY-MM-DD",
                                      "source": "where he said it: an issue comment or session link"}]}
                     optional; the score prints how many it skipped every time, none included.
                     An exception naming a decision retires that decision's check: it is left out of
                     the count, and its failing (or throwing) on the build or on the design itself
                     fails nothing, since the rule it asserts is one Dan replaced. Every run of it is
                     still kept on its row ("retired") and printed, never dropped.

Exit codes, never read alike (L11): 0 matched (both halves 100%), 1 not matched yet, 2 no score: the
capture or design could not be read, a frame or picture is missing, a design frame is not drawn whole
(its builder or its screenShown threw), a check threw or fails on the design itself, an exception is
malformed, or nothing is left to measure. Unmeasured is never 100.
The score file is written in all three cases whenever the folder exists, with "verdict" saying which.
"""
import hashlib
import json
import math
import os
import re
import subprocess
import sys
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
# No __pycache__ beside the helpers: an app keeps a checked copy of this folder (vendor-score.py), and
# a folder the score itself wrote into would no longer match its manifest (claude-config#1385).
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))
import pngio  # noqa: E402
from design_file import FRAME_KINDS, SCREEN_KINDS, find_blocks, frame_kinds  # noqa: E402

# Out of 255 per channel. Measured in Slate's first trial of this score (#3934, 2026-10-19): with
# both sides drawn by the same Chrome, 8 absorbs rounding, while 24 let a blank white page match
# Slate's beige page (15 levels apart) at 97%.
TOLERANCE = 8
CAPTURE_FORMAT = "design-capture"
SCORE_FORMAT = "design-score"
VERSION = 1
VERIFY = ("check", "picture", "elsewhere")
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")

# The kinds of design whose pictures only one adapter can measure, and the platform that adapter writes
# into its capture. A terminal design is a Claude Code mod's screen (claude-config#1413): a picture of the
# real terminal differs from the design's drawing everywhere (font rendering, window chrome), so its
# build is pictured by the terminal adapter alone (capture-terminal.mjs, claude-config#1414), which draws
# the mod's own band through the same shared terminal as the design. A capture made any other way holds
# no picture of the build in that form, whatever images it carries, so its picture half is unmeasured,
# and unmeasured is never 100%.
PICTURES_ONLY_FROM = {"terminal": "terminal"}
ADAPTER_NAMES = {"web": "the web adapter (capture-web.mjs)", "swiftui": "the SwiftUI adapter",
                 "terminal": "the terminal adapter (capture-terminal.mjs)"}


def pictures_unmeasured(kind, platform):
    """Why a design of `kind` captured on `platform` has no picture half to measure, or None when it has."""
    wanted = PICTURES_ONLY_FROM.get(kind)
    if wanted is None or platform == wanted:
        return None
    return ("the picture half of a terminal design is unmeasured: it is measured only from a capture the terminal "
            "adapter (capture-terminal.mjs) makes, drawing the mod's own band through the shared terminal the "
            "design is drawn in (claude-config#1414), and this capture was made by %s, so no frame has a picture "
            "of the build in that form, and unmeasured is never 100%%"
            % ADAPTER_NAMES.get(platform, "an adapter naming the platform %s" % json.dumps(platform)))


# Said on every score of a terminal adapter's capture: its built window is the design's own terminal with
# the mod's band put in place of the design's, so nothing else in the window can differ.
TERMINAL_NOTE = ("only the band is the build's: each built window is the design's own terminal with the mod's "
                 "band, from its committed fixture, in place of the design's, so the title, transcript, prompt "
                 "and status line are the design's on both sides, and the build's checks read the band alone")

# Diff picture colours: a differing pixel, area only one side has, and an excepted region.
RED = b"\xff\x00\x00\xff"
MAGENTA = b"\xff\x00\xff\xff"
EXCEPTED = b"\xb4\xd2\xf0\xff"
# A matching pixel is drawn faded toward white, so the differences stand out against the screen.
FADE = bytes(255 - (255 - v) // 4 for v in range(256))


class Unreadable(Exception):
    """Something the score cannot be computed without could not be read."""


def pct(fraction, whole):
    """100% only when whole; otherwise rounded DOWN to a tenth, so 99.99% never reads as 100%."""
    if whole:
        return "100%"
    return "%.1f%%" % (math.floor(fraction * 1000) / 10)


def _load_json(path, what):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return json.load(fh)
    except OSError as err:
        raise Unreadable("%s %s could not be read (%s)" % (what, path, err.strerror or err))
    except ValueError as err:
        raise Unreadable("%s %s is not JSON (%s)" % (what, path, err))


def read_design(path, frames_only=False):
    """The design's decision map, frames and exceptions, each checked for shape; with frames_only,
    the frames alone."""
    try:
        with open(path, "rb") as fh:
            raw = fh.read()
    except OSError as err:
        raise Unreadable("the design file %s could not be read (%s)" % (path, err.strerror or err))
    source = raw.decode("utf-8", errors="replace")
    blocks = find_blocks(source, ["decision-map", "design-frames", "design-exceptions"])

    def one(block_id, required):
        found = blocks[block_id]
        if not found:
            if required:
                raise Unreadable("the design file %s holds no <script type=\"application/json\" id=\"%s\"> block"
                                 % (path, block_id))
            return None
        if len(found) > 1:
            raise Unreadable("the design file %s holds %d %s blocks; keep one" % (path, len(found), block_id))
        try:
            return json.loads(found[0])
        except ValueError as err:
            raise Unreadable("the %s block in %s is not JSON (%s)" % (block_id, path, err))

    fblock = one("design-frames", True)
    frames = fblock.get("frames") if isinstance(fblock, dict) else None
    if not isinstance(frames, list) or not frames:
        raise Unreadable("the design-frames block in %s lists no frames" % path)
    fseen = set()
    for n, f in enumerate(frames, 1):
        fid = f.get("id") if isinstance(f, dict) else None
        if not isinstance(fid, str) or not fid.strip():
            raise Unreadable("frame %d in the design-frames block has no id" % n)
        if fid in fseen:
            raise Unreadable("two frames in the design-frames block share the id %s" % fid)
        fseen.add(fid)
        w = f.get("width")
        if not isinstance(w, int) or isinstance(w, bool) or w <= 0:
            raise Unreadable("frame %s in the design-frames block has no width in pixels" % fid)
        h = f.get("height")
        if h is not None and (not isinstance(h, int) or isinstance(h, bool) or h <= 0):
            raise Unreadable("frame %s in the design-frames block has a height that is not a number of pixels" % fid)
    # A design with no product page around it names its kind (claude-config#1393), and so does one drawn
    # in the shared terminal (claude-config#1413). Only the kinds Dan allowed are read, so a design naming
    # another is no score, never one scored as if it were allowed.
    kind = fblock.get("kind")
    if kind is not None and (not isinstance(kind, str) or kind not in FRAME_KINDS):
        raise Unreadable("the design-frames block in %s names the kind %s, and a design with no product page "
                         "around it, or drawn in a shared screen, is one of: %s"
                         % (path, json.dumps(kind), frame_kinds()))
    # A design whose frames were captured from different pages names, on each frame, the page it is drawn
    # in (claude-config#1474). Its designFrameDocument(<id>) already draws each frame in its own page; the
    # name is kept on the frame's row and said beside it. Every frame names one or none does, so a frame
    # left out is never read as drawn in a page somebody else's frame named.
    named = [f for f in frames if "chrome" in f]
    for f in named:
        if not isinstance(f["chrome"], str) or not f["chrome"].strip():
            raise Unreadable("frame %s in the design-frames block names its chrome as %s, and a chrome is named "
                             "by text" % (f["id"], json.dumps(f["chrome"])))
    if named and len(named) != len(frames):
        missing = [f["id"] for f in frames if "chrome" not in f]
        raise Unreadable("frame %s in the design-frames block names no chrome, and %s does, so it cannot be told "
                         "which captured page it is drawn in" % (", ".join(missing), named[0]["id"]))
    if named and kind is not None:
        raise Unreadable("the design-frames block in %s names the kind %s, which has no captured page, and its "
                         "frames name captured pages; a design is one or the other" % (path, json.dumps(kind)))

    # An adapter asks for the frames alone (`frames`), and a design whose map is still being written
    # can already be drawn.
    if frames_only:
        return raw, None, frames, None, kind

    dmap = one("decision-map", True)
    decisions = dmap.get("decisions") if isinstance(dmap, dict) else None
    if not isinstance(decisions, list) or not decisions:
        raise Unreadable("the decision-map block in %s lists no decisions" % path)
    seen = set()
    for n, d in enumerate(decisions, 1):
        did = d.get("id") if isinstance(d, dict) else None
        if not isinstance(did, str) or not did.strip():
            raise Unreadable("decision %d in the decision-map block has no id" % n)
        if did in seen:
            raise Unreadable("two decisions in the decision-map block share the id %s" % did)
        seen.add(did)

    eblock = one("design-exceptions", False)
    exceptions = []
    if eblock is not None:
        exceptions = eblock.get("exceptions") if isinstance(eblock, dict) else None
        if not isinstance(exceptions, list):
            raise Unreadable("the design-exceptions block in %s has no \"exceptions\" list" % path)
    return raw, decisions, frames, exceptions, kind


def check_exceptions(exceptions, decisions, frames):
    """Every exception names one decision or one frame that exists, and carries Dan's record."""
    ids = {d["id"] for d in decisions}
    sizes = {f["id"]: f for f in frames}
    problems = []
    seen = set()
    for n, x in enumerate(exceptions, 1):
        if not isinstance(x, dict):
            problems.append("exception %d is not an object" % n)
            continue
        xid = x.get("id") if isinstance(x.get("id"), str) and x.get("id").strip() else "#%d" % n
        if xid in seen:
            problems.append("exception %s: two exceptions share this id" % xid)
        seen.add(xid)
        for field in ("words", "date", "source"):
            v = x.get(field)
            if not isinstance(v, str) or not v.strip():
                problems.append("exception %s has no %s: an exception stands only on Dan's own words, dated, "
                                "with where he said them" % (xid, field))
        if isinstance(x.get("date"), str) and x.get("date").strip() and not DATE.match(x["date"]):
            problems.append("exception %s has the date %r; write it as YYYY-MM-DD" % (xid, x["date"]))
        has_d, has_f = "decision" in x, "frame" in x
        if has_d == has_f:
            problems.append("exception %s must name exactly one decision or one frame" % xid)
            continue
        named = x["decision"] if has_d else x["frame"]
        if not isinstance(named, str):
            problems.append("exception %s names its %s as %s; write the %s's id as text"
                            % (xid, "decision" if has_d else "frame", json.dumps(named)[:80],
                               "decision" if has_d else "frame"))
            continue
        if has_d:
            if x["decision"] not in ids:
                problems.append("exception %s names the decision %s, which the decision map does not hold"
                                % (xid, x["decision"]))
            if "region" in x:
                problems.append("exception %s gives a region, which only a frame exception can" % xid)
            continue
        if x["frame"] not in sizes:
            problems.append("exception %s names the frame %s, which the design does not declare" % (xid, x["frame"]))
            continue
        if "region" in x:
            r = x["region"]
            frame = sizes[x["frame"]]
            if (not isinstance(r, list) or len(r) != 4
                    or not all(isinstance(v, int) and not isinstance(v, bool) and v >= 0 for v in r)
                    or r[2] == 0 or r[3] == 0):
                problems.append("exception %s has a region that is not [x, y, width, height] in whole pixels" % xid)
            elif r[0] + r[2] > frame["width"] or ("height" in frame and r[1] + r[3] > frame["height"]):
                problems.append("exception %s has a region reaching outside its frame %s (%d wide)"
                                % (xid, x["frame"], frame["width"]))
    return problems


def compare(design, built, regions):
    """Matched and compared pixel counts, and the diff picture, for one frame.

    design and built are (width, height, rgba). regions are [x, y, w, h] left out of the count.
    """
    dw, dh, dpx = design
    bw, bh, bpx = built
    w, h = max(dw, bw), max(dh, bh)
    tol = TOLERANCE
    out = bytearray(w * h * 4)
    matched = compared = 0
    for y in range(h):
        spans = [(r[0], r[0] + r[2]) for r in regions if r[1] <= y < r[1] + r[3]]
        row_at = y * w * 4
        if not spans and dw == bw and y < dh and y < bh:
            drow = dpx[y * dw * 4:(y + 1) * dw * 4]
            brow = bpx[y * bw * 4:(y + 1) * bw * 4]
            if drow == brow:
                matched += dw
                compared += dw
                faded = bytearray(drow.translate(FADE))
                faded[3::4] = b"\xff" * dw
                out[row_at:row_at + dw * 4] = faded
                continue
        for x in range(w):
            k = row_at + x * 4
            if any(a <= x < b for a, b in spans):
                out[k:k + 4] = EXCEPTED
                continue
            compared += 1
            if x < dw and y < dh and x < bw and y < bh:
                i = (y * dw + x) * 4
                j = (y * bw + x) * 4
                if (abs(dpx[i] - bpx[j]) <= tol and abs(dpx[i + 1] - bpx[j + 1]) <= tol
                        and abs(dpx[i + 2] - bpx[j + 2]) <= tol and abs(dpx[i + 3] - bpx[j + 3]) <= tol):
                    matched += 1
                    out[k:k + 4] = bytes((FADE[dpx[i]], FADE[dpx[i + 1]], FADE[dpx[i + 2]], 255))
                else:
                    out[k:k + 4] = RED
            else:
                out[k:k + 4] = MAGENTA
    return matched, compared, (w, h, bytes(out))


def reads_problem(reads, named=os.path.basename):
    """What keeps a list of the files a build's preview reads from being used, or None for a list of
    paths from the repository's root. The score and the close gate both ask this one question, so
    the gate never carries a score on a list the score would have refused. `named` words a full path."""
    if not isinstance(reads, list):
        return "it is not a list"
    if not reads:
        return "it names no file"
    for path in reads:
        if isinstance(path, (dict, list)):
            return "it holds %s, which is not a path" % ("an object" if isinstance(path, dict) else "a list")
        if not isinstance(path, str) or not path:
            return "it holds %s, which is not a path" % json.dumps(path)[:80]
        if path.startswith("/"):
            return ("it holds the full path of %s, and each file is named by its path from the root of the repository "
                    "as git names it" % named(path)[:160])
        if any(part in ("", ".", "..") for part in path.split("/")):
            return ("it holds %s, which is not a path from the root of the repository as git names it"
                    % json.dumps(path)[:160])
    return None


def _git(directory, *args):
    try:
        proc = subprocess.run(["git", "-C", directory] + list(args), capture_output=True, text=True, timeout=20, errors="replace")
    except (OSError, subprocess.SubprocessError):
        return None
    return proc.stdout.strip() if proc.returncode == 0 else None


def _path_in_repository(path):
    if "\0" in path:
        return None
    folder = os.path.dirname(os.path.join(os.getcwd(), path))
    while not os.path.isdir(folder):
        folder = os.path.dirname(folder)
    top = _git(folder, "rev-parse", "--show-toplevel")
    if not top:
        return None
    inside = os.path.relpath(os.path.realpath(path), os.path.realpath(top))
    return None if inside.split(os.sep)[0] in (".", "..") else inside


def _named(path):
    return _path_in_repository(path) or os.path.basename(os.path.abspath(path))


def _by_name(path, err):
    return str(err).replace(path, _named(path))


def _read_picture(folder, name):
    path = os.path.join(folder, name)
    try:
        return pngio.read_png(path)
    except pngio.PngError as err:
        raise pngio.PngError(_by_name(path, err))


def score_capture(folder):
    """The score of the capture in `folder`, as the dict written to score.json."""
    s = {"format": SCORE_FORMAT, "version": VERSION, "verdict": "unmeasured", "unmeasured": [],
         "scoredAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "tolerance": TOLERANCE,
         "platform": None, "build": None, "commit": None, "dirty": None, "capturedAt": None,
         "design": None, "designFile": None, "designSha256": None, "kind": None, "reads": None,
         "decisions": {"met": 0, "of": 0, "rows": []}, "pictures": {"score": 0, "frames": []},
         "exceptions": [], "notes": []}
    no = s["unmeasured"]
    try:
        capture_file = os.path.join(folder, "capture.json")
        try:
            cap = _load_json(capture_file, "the capture")
        except Unreadable as err:
            raise Unreadable(_by_name(capture_file, err))
        if not isinstance(cap, dict) or cap.get("format") != CAPTURE_FORMAT:
            raise Unreadable("the capture %s is not a design capture (its \"format\" is not %s)"
                             % (_named(capture_file), CAPTURE_FORMAT))
        if cap.get("version") != VERSION:
            raise Unreadable("the capture is version %r, and this score reads version %d"
                             % (cap.get("version"), VERSION))
        for key in ("platform", "build", "commit", "dirty", "capturedAt"):
            s[key] = cap.get(key)
        if cap.get("reads") is not None:
            problem = reads_problem(cap["reads"], _named)
            if problem:
                raise Unreadable("the capture's \"reads\", the files the build's preview reads, cannot be used: %s"
                                 % problem)
            s["reads"] = cap["reads"]
        design_file = cap.get("designFile")
        if not isinstance(design_file, str) or not design_file:
            raise Unreadable("the capture names no \"designFile\"")
        if not os.path.isabs(design_file):
            design_file = os.path.abspath(os.path.join(folder, design_file))
        s["designFile"] = design_file
        try:
            raw, decisions, frames, exceptions, kind = read_design(design_file)
        except Unreadable as err:
            raise Unreadable(_by_name(design_file, err))
        s["kind"] = kind
        s["designSha256"] = hashlib.sha256(raw).hexdigest()
        s["design"] = _path_in_repository(design_file) or design_file
        cframes = cap.get("frames")
        if not isinstance(cframes, list):
            raise Unreadable("the capture has no \"frames\" list")
    except Unreadable as err:
        no.append(str(err))
        return s

    problems = check_exceptions(exceptions, decisions, frames)
    if problems:
        no.extend(problems)
        return s
    s["exceptions"] = exceptions
    excepted_decisions = {x["decision"]: x for x in exceptions if "decision" in x}
    excepted_frames = {x["frame"]: x for x in exceptions if "frame" in x and "region" not in x}
    regions = {}
    for x in exceptions:
        if "frame" in x and "region" in x:
            regions.setdefault(x["frame"], []).append(x["region"])

    declared = {f["id"]: f for f in frames}
    captured = {}
    for n, cf in enumerate(cframes, 1):
        fid = cf.get("id") if isinstance(cf, dict) else None
        if not isinstance(fid, str):
            no.append("captured frame %d has no id" % n)
            continue
        if fid not in declared:
            no.append("the capture holds the frame %s, which the design does not declare" % fid)
            continue
        if fid in captured:
            no.append("the capture holds the frame %s twice" % fid)
            continue
        captured[fid] = cf

    # --- decisions ---------------------------------------------------------------------------
    by_id = {d["id"]: d for d in decisions}
    results = {}   # decision id -> [(frame, ok, detail)]
    retired = {}   # decision id an exception names -> every run of its check, on both sides
    control_missing = []
    for fid, cf in captured.items():
        for side in ("checks", "designChecks"):
            if side not in cf:
                if side == "designChecks":
                    control_missing.append(fid)
                continue
            rows = cf[side]
            if not isinstance(rows, list):
                no.append("frame %s: its %s is not a list" % (fid, side))
                continue
            for r in rows:
                if not isinstance(r, dict) or not isinstance(r.get("id"), str) or not isinstance(r.get("ok"), bool):
                    no.append("frame %s: a %s entry is not {\"id\", \"ok\", \"detail\"}: %s"
                              % (fid, side, json.dumps(r)[:120]))
                    continue
                did = r["id"]
                where = "design" if side == "designChecks" else "built"
                if did not in by_id and r.get("threw"):
                    # The adapter's one entry for checks it could not load into the page at all (a
                    # page whose policy refused them, #1411): said as itself, never as the map and the
                    # checks disagreeing (L11).
                    no.append("frame %s: nothing was checked on the %s side: %s"
                              % (fid, where, str(r.get("detail") or "no detail")))
                    continue
                if did not in by_id:
                    no.append("frame %s: a check is for %s, which the decision map does not hold; the checks and "
                              "the map disagree about what was decided" % (fid, did))
                    continue
                detail = str(r.get("detail") or "")
                if did in excepted_decisions:
                    # An exception retires its decision's check: what it finds, on either side, can fail
                    # neither the build nor the design itself (the positive control below), since the
                    # rule it asserts is one Dan replaced. Every run is kept and reported as retired,
                    # never dropped, so a retired check still says what it saw.
                    retired.setdefault(did, []).append({"frame": fid, "side": "design" if side == "designChecks"
                                                        else "built", "ok": r["ok"], "threw": bool(r.get("threw")),
                                                        "detail": detail})
                    continue
                if r.get("threw"):
                    no.append("frame %s: the check for %s threw (%s) on the %s side, so it measured nothing"
                              % (fid, did, detail or "no detail", where))
                    continue
                if side == "designChecks":
                    if not r["ok"]:
                        no.append("frame %s: the design fails its own check for %s (%s), so the check is wrong, "
                                  "not the build" % (fid, did, detail or "no detail"))
                    continue
                results.setdefault(did, []).append((fid, r["ok"], detail))
    if control_missing:
        s["notes"].append("checks not run against the design on %s, so they have no positive control"
                          % ", ".join(sorted(control_missing)))

    for d in decisions:
        shown = d.get("frames")
        if shown is not None and (not isinstance(shown, list) or any(f not in declared for f in shown)):
            no.append("%s says it shows on the frames %s, and the design declares %s"
                      % (d["id"], json.dumps(shown), ", ".join(declared)))

    rows = []
    met = of = 0
    for d in decisions:
        did = d["id"]
        row = {"id": did, "decision": d.get("decision", ""), "frames": []}
        verify = d.get("verify", "check")
        if did in excepted_decisions:
            row["status"] = "excepted"
            row["exception"] = excepted_decisions[did].get("id")
            row["detail"] = "exception %s" % row["exception"]
            order = list(declared)
            row["retired"] = sorted(retired.get(did, []), key=lambda g: (g["side"] != "design", order.index(g["frame"])))
            row["frames"] = sorted({g["frame"] for g in row["retired"]}, key=order.index)
        elif verify not in VERIFY:
            no.append("%s says \"verify\": %r, and a decision is verified by one of %s"
                      % (did, verify, ", ".join(VERIFY)))
            row["status"] = "unreadable"
        elif verify == "elsewhere" and not (isinstance(d.get("provenBy"), str) and d["provenBy"].strip()):
            no.append("%s is marked as proven elsewhere but does not say where (\"provenBy\")" % did)
            row["status"] = "unreadable"
        elif verify != "check" and did in results:
            no.append("%s is marked \"verify\": \"%s\" and also has a check; say which one holds it" % (did, verify))
            row["status"] = "unreadable"
        elif verify == "picture":
            row["status"] = "picture"
        elif verify == "elsewhere":
            row["status"] = "elsewhere"
            row["detail"] = d["provenBy"].strip()
        else:
            of += 1
            got = results.get(did, [])
            row["frames"] = [g[0] for g in got]
            fails = [g for g in got if not g[1]]
            # The frames the map says it shows on, each needing its check (a frame Dan excepted aside),
            # so a check run on one frame never stands for the others (the settled design, #1364).
            unchecked_on = [f for f in (d.get("frames") or [])
                            if f not in row["frames"] and f not in excepted_frames]
            if not got:
                row["status"] = "unchecked"
                row["detail"] = "no check ran for it on any frame"
            elif unchecked_on:
                row["status"] = "unchecked"
                row["detail"] = "no check ran for it on %s, where the map says it shows" % ", ".join(unchecked_on)
            elif fails:
                row["status"] = "unmet"
                row["detail"] = "; ".join("%s: %s" % (g[0], g[2] or "failed") for g in fails)
            else:
                row["status"] = "met"
                met += 1
        rows.append(row)
    s["decisions"] = {"met": met, "of": of, "rows": rows}
    if of == 0 and not any(r["status"] == "unreadable" for r in rows):
        no.append("no decision is left to check (every one rests on the picture half, is proven elsewhere or "
                  "is excepted), so the decision half would measure nothing")

    # --- pictures ----------------------------------------------------------------------------
    pframes = []
    unmeasurable = pictures_unmeasured(kind, s["platform"])
    if s["platform"] == "terminal":
        if kind not in SCREEN_KINDS:
            # The terminal adapter draws the mod's band into the design's own terminal window, so a design
            # with no terminal window has nowhere it could have been drawn: said as itself (L11).
            no.append("the capture was made by the terminal adapter, which draws a mod's band in the shared "
                      "terminal, and this design is not drawn in the shared terminal (its design-frames block "
                      "names the kind %s, not \"terminal\")" % json.dumps(kind))
        else:
            s["notes"].append(TERMINAL_NOTE)
    for f in frames:
        fid = f["id"]
        pf = {"id": fid, "title": f.get("title", ""), "width": f["width"], "height": f.get("height"),
              "status": "unmeasured", "compared": 0, "matched": 0, "score": 0}
        if "chrome" in f:
            pf["chrome"] = f["chrome"]
        pframes.append(pf)
        if fid in excepted_frames:
            pf["status"] = "excepted"
            pf["detail"] = "exception %s" % excepted_frames[fid].get("id")
            continue
        if unmeasurable:
            # Said once below for the whole design, and never compared, whatever pictures the capture holds.
            continue
        cf = captured.get(fid)
        if cf is None:
            no.append("the design's frame %s has no picture in the capture" % fid)
            continue
        # The design's own frame not drawn whole, in the settled file's words (claude-config#1539): there is
        # nothing whole to hold the build to there, however alike the two pictures are.
        if cf.get("designError"):
            no.append("frame %s cannot be scored, since the design's own frame is not drawn whole: %s"
                      % (fid, cf["designError"]))
            continue
        if cf.get("builtError"):
            no.append("frame %s: the build could not be drawn (%s)" % (fid, cf["builtError"]))
            continue
        try:
            names = []
            for key in ("designImage", "builtImage"):
                name = cf.get(key)
                if not isinstance(name, str) or not name:
                    raise Unreadable("frame %s names no %s" % (fid, key))
                names.append(name)
            dimg = _read_picture(folder, names[0])
            bimg = _read_picture(folder, names[1])
        except (Unreadable, pngio.PngError) as err:
            no.append("frame %s: %s" % (fid, err))
            continue
        if dimg[0] != f["width"]:
            no.append("frame %s: the design's picture is %d wide, and the frame is declared %d wide, so it was not "
                      "drawn at the frame's own width" % (fid, dimg[0], f["width"]))
            continue
        if f.get("height") is not None and dimg[1] != f["height"]:
            no.append("frame %s: the design's picture is %d tall, and the frame is declared %d tall"
                      % (fid, dimg[1], f["height"]))
            continue
        if bimg[0] != dimg[0] and bimg[0] % dimg[0] == 0:
            s["notes"].append("frame %s: the build's picture is exactly %d times the frame's width; was it drawn at "
                              "a scale above 1?" % (fid, bimg[0] // dimg[0]))
        matched, compared, diff = compare(dimg, bimg, regions.get(fid, []))
        if compared == 0:
            no.append("frame %s: its exceptions leave no pixel to compare" % fid)
            continue
        diff_name = "%s-diff.png" % fid
        diff_file = os.path.join(folder, diff_name)
        try:
            pngio.write_png(diff_file, *diff)
        except (OSError, pngio.PngError) as err:
            why = (err.strerror or type(err).__name__) if isinstance(err, OSError) else _by_name(diff_file, err)
            s["notes"].append("frame %s: the diff picture %s could not be written (%s)" % (fid, _named(diff_file), why))
            diff_name = None
        pf.update({"status": "measured", "compared": compared, "matched": matched,
                   "score": matched / compared, "diff": diff_name,
                   "builtSize": [bimg[0], bimg[1]], "designSize": [dimg[0], dimg[1]]})
    measured = [p for p in pframes if p["status"] == "measured"]
    if unmeasurable and not all(p["status"] == "excepted" for p in pframes):
        no.append(unmeasurable)
    if all(p["status"] == "excepted" for p in pframes):
        no.append("every frame is excepted, so no frame is left to compare and the picture half measures nothing")
    whole = bool(measured) and all(p["matched"] == p["compared"] for p in measured)
    avg = sum(p["score"] for p in measured) / len(measured) if measured else 0
    s["pictures"] = {"score": 1 if whole else min(avg, math.nextafter(1, 0)), "frames": pframes}

    if not no:
        s["verdict"] = "matched" if (met == of and whole) else "not-matched"
    return s


def verify_score(s):
    """The verdict a score file's own rows give, and what in it cannot be read. A score file whose
    stored verdict this contradicts was not written by this score, or was edited after."""
    problems = []
    if not isinstance(s, dict) or s.get("format") != SCORE_FORMAT:
        return None, ["it is not a design score file"]
    if s.get("version") != VERSION:
        return None, ["it is version %r, and this reads version %d" % (s.get("version"), VERSION)]
    try:
        if s["unmeasured"]:
            return "unmeasured", []
        # A kind whose pictures this score measures only from one adapter's capture, read as measured
        # from another's, was not written by it.
        why = pictures_unmeasured(s.get("kind"), s.get("platform"))
        if why:
            return None, ["it scores a %s design as measured, and %s" % (s["kind"], why)]
        rows = s["decisions"]["rows"]
        counted = [r for r in rows if r["status"] in ("met", "unmet", "unchecked")]
        met = sum(1 for r in counted if r["status"] == "met")
        if met != s["decisions"]["met"] or len(counted) != s["decisions"]["of"]:
            problems.append("its decision counts (%s of %s) contradict its rows (%d of %d)"
                            % (s["decisions"]["met"], s["decisions"]["of"], met, len(counted)))
        frames = s["pictures"]["frames"]
        measured = [f for f in frames if f["status"] == "measured"]
        if any(f["status"] not in ("measured", "excepted") for f in frames):
            problems.append("it holds a frame that was neither measured nor excepted, yet lists nothing unmeasured")
        whole = bool(measured) and all(f["matched"] == f["compared"] and f["compared"] > 0 for f in measured)
        verdict = "matched" if (counted and met == len(counted) and whole) else "not-matched"
    except (KeyError, TypeError) as err:
        return None, ["it is missing %s" % err]
    if verdict != s.get("verdict"):
        problems.append("its rows give %s, which contradict its stored verdict %s" % (verdict, s.get("verdict")))
    return verdict, problems


def retired_lines(r):
    """A decision an exception names: retired by it, and every run of its retired check that did not pass,
    with a count of those that did, so a retired check still says what it saw (it can fail nothing)."""
    head = "    %s is retired by %s" % (r["id"], r.get("detail", ""))
    runs = r.get("retired")
    if not runs:
        # A score written before retired checks were kept, or a capture that ran no check for it.
        return [head + ("" if runs is None else ": no check ran for it")]
    passed = sum(1 for g in runs if g["ok"] and not g["threw"])
    lines = [head + ": its check can fail neither the design nor the build, and %s" % (
        "passed on every run (%d)" % passed if passed == len(runs) else "passed on %d of %d runs" % (passed, len(runs)))]
    for g in runs:
        if g["ok"] and not g["threw"]:
            continue
        where = "the design" if g["side"] == "design" else "the build"
        lines.append("      on %s %s: %s, %s" % (where, g["frame"], "threw" if g["threw"] else "failed",
                                               g["detail"] or "no detail"))
    return lines


def render(s):
    lines = []
    commit = s.get("commit")
    at = (" at %s" % commit[:7]) if isinstance(commit, str) and commit else " (no commit recorded)"
    lines.append("design-score: %s, %s, against %s%s" % (s.get("design") or s.get("designFile") or "(no design read)",
                                                          s.get("platform") or "unknown platform",
                                                          s.get("build") or "(no build named)", at))
    if s.get("dirty"):
        lines.append("  drawn from a checkout with uncommitted changes, so this score belongs to no commit")
    if s.get("kind") in FRAME_KINDS:
        line = FRAME_KINDS[s["kind"]]
        lines.append("  kind       %s" % (line[0].lower() + line[1:]))
    # Said either way, so a score that will not be carried reads differently from one that will.
    if not s["unmeasured"]:
        reads = s.get("reads")
        if isinstance(reads, list) and reads:
            lines.append("  reads      %d file%s the build's preview reads %s recorded, so this score carries to a later "
                         "commit that changes none of them" % (len(reads), "" if len(reads) == 1 else "s",
                                                                "is" if len(reads) == 1 else "are"))
        else:
            lines.append("  reads      no list of the files the build's preview reads was recorded, so this score counts "
                         "only on the code it was measured on")
    dec = s["decisions"]
    rows = dec["rows"]
    if rows:
        lines.append("  decisions  %d of %d met (%s)" % (dec["met"], dec["of"],
                                                      pct(dec["met"] / dec["of"] if dec["of"] else 0,
                                                          dec["of"] > 0 and dec["met"] == dec["of"])))
        for r in rows:
            if r["status"] == "unmet":
                lines.append("    UNMET %s %s: %s" % (r["id"], r["decision"], r.get("detail", "")))
            elif r["status"] == "unchecked":
                lines.append("    UNCHECKED %s %s: %s" % (r["id"], r["decision"], r.get("detail", "")))
            elif r["status"] == "picture":
                lines.append("    %s rests on the picture half: %s" % (r["id"], r["decision"]))
            elif r["status"] == "elsewhere":
                lines.append("    %s is proven elsewhere: %s" % (r["id"], r.get("detail", "")))
            elif r["status"] == "excepted":
                lines.extend(retired_lines(r))
    frames = s["pictures"]["frames"]
    measured = [f for f in frames if f["status"] == "measured"]
    if measured:
        whole = all(f["matched"] == f["compared"] for f in measured)
        lines.append("  pictures   %s of pixels match over %d frame%s" % (
            pct(s["pictures"]["score"], whole), len(measured), "" if len(measured) == 1 else "s"))
    for f in frames:
        # The captured page a frame is drawn in, for a design in several (claude-config#1474).
        page = " in %s" % f["chrome"] if f.get("chrome") else ""
        if f["status"] == "measured":
            lines.append("    %-4s %5d wide%s  picture %6s  (%d of %d pixels)%s" % (
                f["id"], f["width"], page, pct(f["score"], f["matched"] == f["compared"]), f["matched"], f["compared"],
                "  see %s" % f["diff"] if f.get("diff") and f["matched"] != f["compared"] else ""))
        elif f["status"] == "excepted":
            lines.append("    %-4s%s skipped by %s" % (f["id"], page, f.get("detail", "")))
    exc = s.get("exceptions") or []
    if exc:
        lines.append("  exceptions %d approved by Dan, skipped by this score:" % len(exc))
        for x in exc:
            target = ("decision %s" % x["decision"]) if "decision" in x else (
                "frame %s%s" % (x["frame"], (" region %s" % x["region"]) if "region" in x else ""))
            lines.append("    %s, %s, %s: \"%s\" (%s)" % (x.get("id"), target, x.get("date"), x.get("words"),
                                                        x.get("source")))
    elif not s["unmeasured"]:
        lines.append("  exceptions none recorded in the design")
    for note in s.get("notes") or []:
        lines.append("  note: %s" % note)
    for reason in s["unmeasured"]:
        lines.append("  NO SCORE: %s" % reason)
    verdict = s["verdict"]
    lines.append("  MATCHED: both halves are 100%" if verdict == "matched"
                 else "  not matched yet" if verdict == "not-matched" else "  could not score")
    return lines


EXIT = {"matched": 0, "not-matched": 1, "unmeasured": 2}


def main(argv):
    # A fault in the score itself is no score, exit 2: left to python it exits 1, which is the code
    # for "not matched yet" and would read as a measurement (lessons review of stage 1, L11).
    try:
        return _main(argv)
    except Exception as err:  # noqa: BLE001
        print("design-score: could not score: the score itself failed (%s: %s)" % (type(err).__name__, err))
        return 2


USAGE = ("usage: design_score.py score <capture folder> | show <score.json> | "
         "post <score.json> --repo <owner/name> --pr <number> | frames <settled design>")


def post(score_path, repo, pr):
    """Posts a score on pull request `pr` and on its milestone's "Match the settled design" issue,
    where the close gate reads it. Exit 0 posted on both, 1 posted on the pull request only (it is
    in no milestone, or the milestone holds no Match issue for this design), 2 nothing posted, or a
    comment GitHub refused."""
    import tempfile
    import score_github as sg
    try:
        s = _load_json(score_path, "the score file")
    except Unreadable as err:
        print("design-score post: nothing posted: %s" % err)
        return 2
    _verdict, problems = verify_score(s)
    if problems:
        print("design-score post: nothing posted: %s %s" % (score_path, "; ".join(problems)))
        return 2
    try:
        s = sg.posted_score(s)
    except sg.Unpostable as err:
        print("design-score post: nothing posted: %s" % err)
        return 2
    gh = sg.GitHub()
    try:
        view = json.loads(gh.call(["pr", "view", str(pr), "--repo", repo, "--json",
                                   "number,url,headRefOid,milestone"], repo))
    except (sg.GitHubError, ValueError) as err:
        print("design-score post: nothing posted: pull request %s in %s could not be read (%s)" % (pr, repo, err))
        return 2
    head = view.get("headRefOid") or ""

    def elsewhere(score):
        if score.get("commit") == head:
            return ""
        counts = ("it counts for closing on this head only if none of the %d files its preview reads differs there"
                  % len(score["reads"]) if score.get("reads") else "it does not count for closing on this head")
        return ("Measured at `%s`, which is not this pull request's head `%s`, so %s."
                % ((score.get("commit") or "no commit")[:7], head[:7], counts))

    notes = [elsewhere(s)]
    try:
        body = sg.score_comment(s, render(s), notes[0])
        if s.get("reads") and len(body.encode("utf-8", errors="replace")) > sg.COMMENT_MAX_BYTES:
            left_out = ("The list of the %d files the build's preview reads is left out: with it this comment would be "
                        "longer than GitHub takes, so this score counts only on the code it was measured on."
                        % len(s["reads"]))
            s = dict(s, reads=None)
            notes = [elsewhere(s), left_out]
            body = sg.score_comment(s, render(s), "\n\n".join(n for n in notes if n))
    except sg.Unpostable as err:
        print("design-score post: nothing posted: %s" % err)
        return 2
    fd, body_file = tempfile.mkstemp(suffix=".md")
    with os.fdopen(fd, "w", encoding="utf-8", errors="replace") as fh:
        fh.write(body)
    try:
        gh.call(["pr", "comment", str(pr), "--repo", repo, "--body-file", body_file], repo)
        print("design-score post: posted on %s" % view.get("url"))
        for note in notes:
            if note:
                print("design-score post: " + note)
        milestone = view.get("milestone") or {}
        if not milestone.get("number"):
            print("design-score post: NO MATCH ISSUE: pull request %s is in no milestone, so the score is on the "
                  "pull request only, where the close gate does not read it" % pr)
            return 1
        matches = sg.match_issues(gh, repo, milestone["number"], s.get("design"))
        if not matches:
            print("design-score post: NO MATCH ISSUE: milestone %s holds no Match the settled design issue for %s, "
                  "so the score is on the pull request only" % (milestone.get("title"), s.get("design")))
            return 1
        for issue in matches:
            gh.call(["issue", "comment", str(issue["number"]), "--repo", repo, "--body-file", body_file], repo)
            print("design-score post: posted on %s#%d, where the close gate reads it" % (repo, issue["number"]))
        return 0
    except sg.GitHubError as err:
        print("design-score post: posting failed: %s" % err)
        return 2
    finally:
        os.unlink(body_file)


def _main(argv):
    if len(argv) == 7 and argv[1] == "post" and argv[3] == "--repo" and argv[5] == "--pr":
        return post(argv[2], argv[4], argv[6])
    if len(argv) == 3 and argv[1] == "frames":
        # The frames a platform adapter draws, read by this one reader so the adapters and the score
        # never disagree about which frames a design has or how wide each is (claude-config#1364).
        try:
            _raw, _decisions, frames, _exceptions, _kind = read_design(argv[2], frames_only=True)
        except Unreadable as err:
            print("design-score: could not read the frames: %s" % err)
            return 2
        print(json.dumps({"frames": frames}))
        return 0
    if len(argv) != 3 or argv[1] not in ("score", "show"):
        print(__doc__.strip().split("\n\n")[0])
        print(USAGE)
        return 2
    if argv[1] == "score":
        folder = argv[2]
        s = score_capture(folder)
        if os.path.isdir(folder):
            with open(os.path.join(folder, "score.json"), "w", encoding="utf-8", errors="replace") as fh:
                json.dump(s, fh, indent=1)
        else:
            s["unmeasured"].append("the capture folder %s is not there" % _named(folder))
            s["verdict"] = "unmeasured"
        print("\n".join(render(s)))
        return EXIT[s["verdict"]]
    try:
        s = _load_json(argv[2], "the score file")
    except Unreadable as err:
        print("design-score: could not score: %s" % err)
        return 2
    verdict, problems = verify_score(s)
    if problems:
        print("design-score: could not score: %s %s" % (argv[2], "; ".join(problems)))
        return 2
    print("\n".join(render(s)))
    return EXIT[verdict]


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
