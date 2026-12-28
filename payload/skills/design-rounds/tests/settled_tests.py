#!/usr/bin/env python3
"""The checks behind test-make-settled.sh (claude-config#1364): chrome_frame.py, which draws a round
inside the product's captured chrome (no stand ins), and make-settled.py, which writes the settled
design the build is scored against. Every spec, chrome and builder is written here into a throwaway
folder. Where Chrome is on this machine, the settled file is opened in it and each frame's document
drawn, so the contract the web adapter relies on is read in a real browser, not only as text.
"""
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(HERE)
MAKE = os.path.join(SKILL, "make-settled.py")
CHECK = os.path.join(SKILL, "check-decision-map.py")
SCORE = os.path.join(SKILL, "score", "design_score.py")
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, SKILL)
sys.path.insert(0, os.path.join(SKILL, "score"))
import chrome_frame  # noqa: E402
import pngio  # noqa: E402

passed = failed = 0
html_unescape = html.unescape


def text_of(markup):
    """What a reader sees of a fragment of the page: its tags taken out and its entities read."""
    return html.unescape(re.sub(r"<[^>]+>", "", markup))


def check(name, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("FAIL: " + name)
        for line in str(detail).splitlines()[:30]:
            print("    " + line)


T = tempfile.mkdtemp(prefix="make-settled-test.")
CHROME_PAGE = """<!doctype html>
<html lang="en" class="app"><head><meta charset="utf-8"><title>Slate</title>
<style>header { height: 48px; background: #14213d; color: #fff; } main { padding: 16px; }</style>
</head><body class="shell"><header>Slate</header><nav>Bucket availability</nav><main id="main"><p>the old page</p></main></body></html>
"""
BUILDER = """function buildScreen(variant) {
  var h = document.createElement("h1");
  h.textContent = "Team capacity";
  var p = document.createElement("p");
  p.className = "day";
  p.textContent = variant.day + ": " + window.DESIGN_FIXTURE.open[variant.day] + " calls open </script> stays text";
  var box = document.createElement("div");
  box.append(h, p);
  return box;
}
"""


def write(name, text):
    p = os.path.join(T, name)
    with open(p, "w", encoding="utf-8") as fh:
        fh.write(text)
    return p


write("chrome.html", CHROME_PAGE)
write("builder.js", BUILDER)
write("screen.css", ".day { color: #3c98da; }\n")
write("fixture.json", json.dumps({"open": {"Tue": 42, "Wed": 17}}))
pngio.write_png(os.path.join(T, "window.png"), 40, 30, bytes([240, 240, 240, 255]) * 1200)

CHROME = {"captured": "chrome.html", "from": "http://localhost:3000/admin/team-capacity, an admin, 2026-10-19",
          "slot": "#main", "width": 1280}

# --- chrome_frame: what counts as captured chrome ---------------------------------------------------
for label, chrome, needle in [
    ("no chrome at all", None, "No stand ins"),
    ("a chrome with no captured file", {"from": "x", "slot": "#main", "width": 1280}, "captured"),
    ("a chrome that does not say where it came from", dict(CHROME, **{"from": ""}), "from"),
    ("a captured file that is not there", dict(CHROME, captured="gone.html"), "not there"),
    ("a slot that is not an id", dict(CHROME, slot="main"), "#<id>"),
    ("a slot the captured page does not hold", dict(CHROME, slot="#content"), "content"),
    ("a page with no width", {k: v for k, v in CHROME.items() if k != "width"}, "width"),
    ("a picture with no slot rectangle", {"captured": "window.png", "from": "Ovation, 2026-10-19", "slot": "#main"}, "[x, y, width, height]"),
    ("a picture slot past its edge", {"captured": "window.png", "from": "Ovation", "slot": [30, 0, 20, 10]}, "outside"),
]:
    try:
        chrome_frame.load_chrome(chrome, T)
        check("%s is refused" % label, False, "it was accepted")
    except chrome_frame.ChromeError as err:
        check("%s is refused, saying so" % label, needle in str(err), str(err))

page = chrome_frame.load_chrome(CHROME, T)
doc = chrome_frame.frame_document(page, BUILDER, ".day { color: #3c98da; }", {"day": "Tue"}, {"open": {"Tue": 42}})
check("a frame document is the captured page with the round's stylesheet in its head",
      doc.index(".day { color: #3c98da; }") < doc.index("</head>") and "<header>Slate</header>" in doc, doc[:400])
check("and the fixture, the builder and the variant in its body, in that order",
      doc.index("DESIGN_FIXTURE") < doc.index("function buildScreen") < doc.index('"day": "Tue"') < doc.index("</body>"), doc[-600:])
check("a closing script tag inside the builder cannot end its script early", "</script> stays" not in doc and "<\\/script> stays" in doc)
pic = chrome_frame.load_chrome({"captured": "window.png", "from": "Ovation, 2026-10-19", "slot": [4, 6, 30, 20]}, T)
pdoc = chrome_frame.frame_document(pic, BUILDER, "", {"day": "Tue"}, {"open": {"Tue": 42}})
check("a picture chrome draws the window as the background, the slot where it says",
      "data:image/png;base64," in pdoc and "left: 4px; top: 6px; width: 30px; height: 20px" in pdoc, pdoc[:500])


# --- make-settled ----------------------------------------------------------------------------------
NO_ROUND = "A fixture design, with no further direction to take it in"


def spec(**changes):
    s = {
        "title": "Team capacity",
        "chrome": CHROME, "builder": "builder.js", "styles": "screen.css", "fixture": "fixture.json",
        "frames": [{"id": "f1", "title": "Tuesday", "width": 1280, "variant": {"day": "Tue"}},
                   {"id": "f2", "title": "Wednesday, phone", "width": 390, "height": 844, "variant": {"day": "Wed"}}],
        "decisions": [
            {"id": "D1", "decision": "The page is called Team capacity", "why": "Sam's word for it",
             "requirement": "1", "frames": ["f1", "f2"], "check": "main h1 reads Team capacity"},
            {"id": "D2", "decision": "Open calls are sky", "requirement": "2", "verify": "picture", "frames": ["f1"]},
            {"id": "D3", "decision": "History kept for good", "noCode": "already built", "verify": "elsewhere",
             "provenBy": "scripts/test-history.ts"},
        ],
        "exceptions": [],
        "idioms": ["the hover state, which a picture cannot hold"],
        # A spec with no how far record is refused, so every spec here says it had no such round.
        "howFar": {"none": NO_ROUND},
    }
    for k, v in changes.items():
        if v is None:
            s.pop(k, None)
        else:
            s[k] = v
    return s


# The Chrome every block here opens: the separate build every hidden Chrome runs, from the one lookup
# (score/headless_chrome.py, claude-config#2191), never the Google Chrome Dan uses, whose hidden
# copies took his click on Chrome in the Dock. That lookup is held against stand in installs on its
# own in test-hidden-chrome.sh, so sharing it here does not leave it checking itself.
import headless_chrome  # noqa: E402
try:
    TEST_CHROME = headless_chrome.find()
    NO_CHROME_WHY = ""
except headless_chrome.NoHiddenChrome as _err:
    TEST_CHROME = None
    NO_CHROME_WHY = str(_err)[:300]
# ONE lookup for every block that opens a browser (claude-config#1452). The last block once kept a
# second, at the Mac path only, so on CI's Linux runner, where Chrome is google-chrome on PATH, its
# frames were never drawn and the suite said so as unmeasured on every run. Read from this file's own
# source, so a block that finds Chrome its own way again fails here rather than quietly sitting out.
with open(os.path.abspath(__file__), encoding="utf-8") as _fh:
    _own = _fh.read()
_lookups = len(re.findall(r'headless_chrome\.find\(', _own))
_others = sorted(set(re.findall(r'HEADLESS_DOM_CHROME=(\w+)', _own)) - {"TEST_CHROME"})
check("every block that opens a browser finds it through the one TEST_CHROME lookup",
      _lookups == 1 and not _others, "headless_chrome.find called %d times; HEADLESS_DOM_CHROME also set from %s" % (_lookups, _others))


def make(name, s, chrome=True):
    """make-settled.py on the spec, with DESIGN_ROUNDS_CHROME set to this machine's Chrome, or, given a
    path as chrome, to that path, or, given None, taken out so make-settled.py finds its own."""
    p = write(name + ".json", json.dumps(s))
    out = os.path.join(T, name + ".html")
    env = {k: v for k, v in os.environ.items() if k != "DESIGN_ROUNDS_CHROME"}
    if chrome is True and TEST_CHROME:
        env["DESIGN_ROUNDS_CHROME"] = TEST_CHROME
    elif isinstance(chrome, str):
        env["DESIGN_ROUNDS_CHROME"] = chrome
    proc = subprocess.run([sys.executable, MAKE, p, out], capture_output=True, text=True, env=env)
    return proc.returncode, proc.stdout + proc.stderr, out


usage = subprocess.run([sys.executable, MAKE], capture_output=True, text=True)
check("with no arguments it prints the spec's whole shape, exit 2",
      usage.returncode == 2 and '"decisions"' in usage.stderr and '"exceptions"' in usage.stderr, usage.stderr[:300])
rc, out, settled = make("settled", spec())
check("a full spec writes the settled design", rc == 0 and os.path.isfile(settled), out)
check("and says what it wrote", "SETTLED" in out and "frames=2 decisions=3 exceptions=0" in out, out)
src = open(settled, encoding="utf-8").read() if os.path.isfile(settled) else ""
rc2 = subprocess.run([sys.executable, CHECK, settled], capture_output=True, text=True)
check("its decision map holds by check-decision-map.py's own rule", rc2.returncode == 0, rc2.stdout)
fr = subprocess.run([sys.executable, SCORE, "frames", settled], capture_output=True, text=True)
check("the score reads its frames, with each one's width and height",
      fr.returncode == 0 and json.loads(fr.stdout)["frames"] == [{"id": "f1", "title": "Tuesday", "width": 1280},
                                                                   {"id": "f2", "title": "Wednesday, phone", "width": 390, "height": 844}],
      fr.stdout + fr.stderr)
check("it carries an exceptions block, empty, and says how a difference is settled",
      'id="design-exceptions"' in src and "None. A deliberate difference" in src, src[:200])
check("each decision is written so a check can be authored from it",
      "main h1 reads Team capacity" in src and "Checked on f1, f2" in src and "Proven by scripts/test-history.ts" in src)
check("it names where the chrome was captured", "an admin, 2026-10-19" in src)
check("it never carries the switcher's chooser", "dr-tabs" not in src and "picker" not in src)

for n, (label, s, needle) in enumerate([
    ("a stand in chrome (none named)", spec(chrome=None), "No stand ins"),
    ("no fixture", spec(fixture=None), "fixture"),
    ("a frame with no width", spec(frames=[{"id": "f1", "title": "x", "variant": {}}]), "width"),
    ("a frame with no variant", spec(frames=[{"id": "f1", "title": "x", "width": 1280}]), "variant"),
    ("a checked decision that says nothing of what is checked", spec(decisions=[
        {"id": "D1", "decision": "x", "requirement": "1", "frames": ["f1"]}]), "check"),
    ("a checked decision on no frame", spec(decisions=[
        {"id": "D1", "decision": "x", "requirement": "1", "check": "h1 reads x"}]), "frames"),
    ("a decision on a frame the design does not hold", spec(decisions=[
        {"id": "D1", "decision": "x", "requirement": "1", "frames": ["f9"], "check": "y"}]), "f9"),
    ("a decision with no owner", spec(decisions=[
        {"id": "D1", "decision": "x", "frames": ["f1"], "check": "y"}]), "UNMAPPED D1"),
    ("a decision with no id", spec(decisions=[{"decision": "x", "requirement": "1", "frames": ["f1"], "check": "y"}]), "no id"),
    ("two decisions sharing an id", spec(decisions=[
        {"id": "D1", "decision": "x", "requirement": "1", "frames": ["f1"], "check": "y"},
        {"id": "D1", "decision": "z", "requirement": "1", "frames": ["f1"], "check": "y"}]), "share the id D1"),
    ("an exception without Dan's words", spec(exceptions=[
        {"id": "X1", "decision": "D1", "date": "2026-10-19", "source": "u"}]), "words"),
]):
    rc, out, path = make("bad-%d" % n, s)
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)
rc, out, _ = make("with-exception", spec(exceptions=[
    {"id": "X1", "frame": "f1", "region": [0, 0, 100, 40], "words": "the clock can differ, it's live",
     "date": "2026-10-19", "source": "https://github.com/Acme-Corp/storefront/issues/3941#issuecomment-1"}]))
check("an exception in Dan's words is kept and shown", rc == 0 and "the clock can differ, it&#x27;s live" in open(
    os.path.join(T, "with-exception.html"), encoding="utf-8").read(), out)

# --- a design frozen from a settled one (claude-config#2942) -------------------------------------------
# A work repository, 2026-11-13: a new settled design froze its admin page from an earlier settled design
# whose header account button was excepted on every frame, was sealed with no exceptions, and the same
# exception had to be put to Dan again after its build was scored. Naming the source in "frozenFrom"
# makes make-settled.py list every exception of the source the new frames still show, and refuse until
# each is carried (with Dan's original words, date and place) or named in "notCarried".
HEADER = [1192, 12, 38, 38]
SOURCE_WORDS = "the account button shows whoever is signed in, leave it"
rc, out, frozen_src = make("frozen-source", spec(
    frames=[{"id": "f1", "title": "Tuesday", "width": 1280, "variant": {"day": "Tue"}},
            {"id": "f3", "title": "Tuesday again", "width": 1280, "variant": {"day": "Tue"}},
            {"id": "f2", "title": "Wednesday, phone", "width": 390, "height": 844, "variant": {"day": "Wed"}}],
    exceptions=[
        {"id": "X1", "frame": "f1", "region": HEADER, "words": SOURCE_WORDS, "date": "2026-10-27",
         "source": "https://example.invalid/issues/7#issuecomment-1"},
        {"id": "X4", "frame": "f3", "region": HEADER, "words": SOURCE_WORDS, "date": "2026-10-27",
         "source": "https://example.invalid/issues/7#issuecomment-1"},
        {"id": "X2", "frame": "f2", "region": [0, 0, 390, 40], "words": "the phone clock is live",
         "date": "2026-10-28", "source": "https://example.invalid/issues/7#issuecomment-2"},
        {"id": "X3", "decision": "D2", "words": "sky is close enough", "date": "2026-10-29",
         "source": "https://example.invalid/issues/7#issuecomment-3"}]))
check("the source of a frozen design is written", rc == 0, out)
GFRAMES = [{"id": "g1", "title": "Admin, Tuesday", "width": 1280, "variant": {"day": "Tue"}},
           {"id": "g2", "title": "Admin, Wednesday", "width": 1280, "variant": {"day": "Wed"}}]
GDECISIONS = [dict(d, frames=["g1", "g2"]) if d.get("frames") else d for d in spec()["decisions"]]


def frozen(**changes):
    return spec(**dict({"frozenFrom": "frozen-source.html", "frames": GFRAMES, "decisions": GDECISIONS}, **changes))


def carry(xid, fid, region=HEADER, **more):
    return dict({"id": "%s-%s" % (xid, fid), "frame": fid, "region": region, "carriedFrom": xid}, **more)


rc, out, path = make("frozen-unanswered", frozen())
check("a design frozen from a settled one, its source's exceptions unanswered, is refused, writing nothing",
      rc == 2 and not os.path.exists(path), out)
check("and the refusal lists each source exception the new frames still show, in Dan's words, with its date",
      "X1" in out and SOURCE_WORDS in out and "2026-10-27" in out and "X3" in out and "sky is close enough" in out, out)
check("naming the new frames each one fits and how to answer it",
      "g1" in out and "g2" in out and '"carriedFrom": "X1"' in out and "notCarried" in out, out)
check("and it says which source exceptions it left behind, and why",
      "X2" in out and "390" in out, out)
check("the same answer recorded on two source frames is one question, never asked twice",
      "with X4" in out and '"carriedFrom": "X4"' not in out, out)

rc, out, path = make("frozen-carried", frozen(exceptions=[carry("X1", "g1"), carry("X1", "g2")], notCarried=["X3"]))
check("carrying the header exception onto both new frames, and declining the other, writes the design",
      rc == 0 and "exceptions=2" in out, out)
fsrc = open(path, encoding="utf-8").read() if os.path.isfile(path) else ""
fm = re.search(r'id="design-exceptions">(.*?)</script>', fsrc, re.S)
fexc = json.loads(fm.group(1))["exceptions"] if fm else []
check("each carried exception keeps the source's words, date and where Dan said them, and names its source",
      len(fexc) == 2 and all(x.get("words") == SOURCE_WORDS and x.get("date") == "2026-10-27"
                             and x.get("source") == "https://example.invalid/issues/7#issuecomment-1"
                             and x.get("carriedFromDesign") == "frozen-source.html" for x in fexc), fexc)
check("and the page says each was carried, and from where",
      "carried from frozen-source.html X1" in text_of(fsrc), text_of(fsrc)[:1500])
gate = subprocess.run([sys.executable, SCORE, "frames", path], capture_output=True, text=True)
check("the score still reads the design a carried exception is in", gate.returncode == 0, gate.stdout + gate.stderr)

source2 = json.load(open(os.path.join(T, "frozen-source.json")))
source2["exceptions"] = source2["exceptions"] + [
    {"id": "X5", "frame": "f1", "region": HEADER, "words": "the badge counts live alerts", "date": "2026-11-02",
     "source": "https://example.invalid/issues/9#issuecomment-4"}]
rc, out, _ = make("frozen-source-two", source2)
check("a source with two different answers over one region is written", rc == 0, out)
rc, out, path = make("frozen-two-answers", frozen(frozenFrom="frozen-source-two.html",
                                                  exceptions=[carry("X1", "g1"), carry("X1", "g2")], notCarried=["X3"]))
check("carrying one answer over a region leaves another answer over that region still asked, naming it",
      rc == 2 and "X5" in out and "the badge counts live alerts" in out and not os.path.exists(path), out)

rc, out, path = make("frozen-partial", frozen(exceptions=[carry("X1", "g1")], notCarried=["X3"]))
check("an exception carried onto one new frame and not another it fits is refused, naming the other",
      rc == 2 and "g2" in out and not os.path.exists(path), out)
rc, out, _ = make("frozen-partial-declined", frozen(exceptions=[carry("X1", "g1")], notCarried=["X1", "X3"]))
check("unless the source exception is also named in notCarried", rc == 0 and "exceptions=1" in out, out)
rc, out, _ = make("frozen-declined", frozen(notCarried=["X1", "X3"]))
check("declining every source exception writes the design with none", rc == 0 and "exceptions=0" in out, out)

for n, (label, s, needle) in enumerate([
    ("a carried exception in other words than Dan's",
     frozen(exceptions=[carry("X1", "g1", words="close enough"), carry("X1", "g2")], notCarried=["X3"]), "keeps Dan's words"),
    ("a carried exception over another region",
     frozen(exceptions=[carry("X1", "g1", region=[0, 0, 40, 40]), carry("X1", "g2")], notCarried=["X3"]), "region"),
    ("a carried exception onto a frame of another width",
     frozen(exceptions=[carry("X1", "g1"), carry("X1", "g2"), carry("X2", "g1", region=[0, 0, 390, 40])],
            notCarried=["X3"]), "390 wide"),
    ("a carried exception the source does not hold",
     frozen(exceptions=[carry("X9", "g1")], notCarried=["X1", "X3"]), "X9"),
    ("a notCarried id the source does not hold", frozen(notCarried=["X1", "X3", "X8"]), "X8"),
    ("a decision exception carried onto a decision of that id saying something else",
     frozen(decisions=[dict(d, decision="Open calls are amber") if d["id"] == "D2" else d for d in GDECISIONS],
            exceptions=[carry("X1", "g1"), carry("X1", "g2"), {"id": "X3-c", "decision": "D2", "carriedFrom": "X3"}]),
     "Open calls are amber"),
    ("a carried exception with no frozenFrom", spec(exceptions=[carry("X1", "f1")]), "frozenFrom"),
    ("an exception claiming a source by hand",
     frozen(exceptions=[carry("X1", "g1"), carry("X1", "g2"),
                        {"id": "X9", "frame": "g1", "region": [0, 0, 10, 10], "words": "w", "date": "2026-11-01",
                         "source": "s", "carriedFromDesign": "frozen-source.html"}], notCarried=["X3"]), "carriedFromDesign"),
    ("a carried exception naming its frame as a list",
     frozen(exceptions=[carry("X1", ["g1"]), carry("X1", "g2")], notCarried=["X1", "X3"]), "write the frame's id as text"),
    ("an exception that is not an object, in a frozen design",
     frozen(exceptions=[None, carry("X1", "g1"), carry("X1", "g2")], notCarried=["X3"]), "exception 1 is not an object"),
    ("a frozenFrom that is not there", frozen(frozenFrom="gone.html", notCarried=["X1"]), "gone.html"),
    ("a frozenFrom that is not a settled design", frozen(frozenFrom="chrome.html", notCarried=["X1"]), "chrome.html"),
]):
    rc, out, path = make("frozen-bad-%d" % n, s)
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)
sm = re.search(r'id="design-frames">(.*?)</script>', src, re.S)
check("a design in one captured page names no chrome on its frames and keeps one template",
      sm is not None and '"chrome"' not in sm.group(1) and "DR_TEMPLATES" not in src and "DR_TEMPLATE = " in src,
      sm.group(1) if sm else src[-1500:])

# --- the seal the design round guard reads (claude-config#1524) ---------------------------------------
# Dan, 2026-10-23, on #1524: "Let it through". A settled design committed under docs/design passes the
# design round guard only while its text is exactly what make-settled.py sealed. The guard runs this
# check, `python3 -I design_file.py --sealed` with the text on its standard input, so it is run here in
# that same form, on make-settled.py's own output.
DESIGN_FILE = os.path.join(SKILL, "design_file.py")


def sealed_check(text, args=("--sealed",)):
    """design_file.py run as the design round guard runs it: its exit code and what it said."""
    data = text if isinstance(text, bytes) else text.encode("utf-8")
    p = subprocess.run(["python3", "-I", DESIGN_FILE] + list(args), input=data, capture_output=True)
    return p.returncode, (p.stdout + p.stderr).decode("utf-8", "replace")


rc, said = sealed_check(src)
check("make-settled.py's own output reads as a settled design, sealed as written", rc == 0, said)
check("and the seal is the file's one last line, after the page",
      src.endswith("\n") and src.rstrip("\n").splitlines()[-1].startswith("<!-- design-settled sha256:")
      and src.count("<!-- design-settled sha256:") == 1, src[-300:])
rc, said = sealed_check(src.rstrip("\n"))
check("a copy that lost its final newline is still the same design", rc == 0, said)
edited = src.replace("calls open", "calls waiting")
rc, said = sealed_check(edited)
check("the same file with one frame's drawing edited is not sealed, saying it changed",
      edited != src and rc == 1 and "changed since make-settled.py sealed it" in said, said)
retitled = src.replace("<h3>Tuesday ", "<h3>Tuesday, light ", 1)
rc, said = sealed_check(retitled)
check("nor with a frame's heading edited", retitled != src and rc == 1 and "changed since" in said, said)
unsealed = src[:src.rstrip("\n").rfind("\n") + 1]
rc, said = sealed_check(unsealed)
check("a settled design with no seal (one written before #1524) is not sealed, saying so",
      unsealed.endswith("</body></html>\n") and rc == 1 and "carries no seal" in said, said)
import design_file  # noqa: E402
blockless = design_file.seal(unsealed.replace('id="decision-map"', 'id="decision-mop"'))
rc, said = sealed_check(blockless)
check("a sealed page with no decision-map block is not a settled design", rc == 1 and "decision-map" in said, said)
rc, said = sealed_check(design_file.seal(unsealed.replace('id="design-frames"', 'id="design-framez"')))
check("nor one with no design-frames block", rc == 1 and "design-frames" in said, said)
check("sealing the page again gives the same file, so the seal is a function of the page alone",
      design_file.seal(unsealed) == src, src[-200:])
rc, said = sealed_check(src.encode("utf-8") + b"\xff")
check("text that is not UTF-8 is not sealed", rc == 1 and "UTF-8" in said, said)
# What the seal cannot prove: who sealed. A page edited and then sealed again with design_file.seal, as
# make-settled.py seals, passes. It proves the text is unchanged since sealing, which is the hand edit
# the guard holds, and says nothing about whether the edit was Dan's design.
rc, said = sealed_check(design_file.seal(edited[:edited.rstrip("\n").rfind("\n") + 1]))
check("an edited page sealed again passes, so the seal proves unchanged since sealing, not who sealed", rc == 0, said)
rc, said = sealed_check(src, args=())
check("run with no flag it says how it is run, exit 2", rc == 2 and "--sealed" in said, said)

# --- the how far to go round (claude-config#4183) ------------------------------------------------------
# A design has one round whose single variable is how far to go, and its choice is the pick the bigger
# is better guard keeps for the job. The settled design records which direction Dan chose and under
# which offer, or why it had no such round, and design_file.py --how-far is the one reader of that.
WARNS = "records no how far to go round"
rc, out, plain = make("how-far-absent", spec(howFar=None))
check("a spec that gives no how far to go round and no reason is refused, writing nothing, in words that say what to give",
      rc == 2 and not os.path.exists(plain) and '"howFar"' in out and '{"none": "<the reason>"}' in out
      and "refuses the first change" in out and "warning" not in out, out)
# A design settled before the how far round existed is still read. The saved page is what
# make-settled.py at 806b73606, which had no how far round, wrote for spec() with no record and these
# same files. It names no folder, clock or Chrome, so a page written now is compared with it exactly.
with open(os.path.join(HERE, "settled-before-how-far.html"), "rb") as _fh:
    BEFORE = _fh.read().decode("utf-8")
rc, said = sealed_check(BEFORE)
check("a design settled before the how far round existed still reads as a settled design, sealed as written", rc == 0, said)
rc, out, chosen = make("how-far-chosen", spec(howFar={"offer": "o-7f3", "chose": "ambitious"}))
chosen_src = open(chosen, encoding="utf-8").read() if os.path.isfile(chosen) else ""
check("a design that records the round is written with no warning", rc == 0 and "warning" not in out and WARNS not in out, out)
check("its page says which direction Dan chose and under which offer, in a block of its own",
      "Dan chose the ambitious direction" in text_of(chosen_src) and "o-7f3" in text_of(chosen_src)
      and chosen_src.count('id="how-far"') == 1, text_of(chosen_src)[:600])
_said = re.search(r'<p class="dr-meta">How far to go:.*?</p>\n', chosen_src)
_block = re.search(r'<script type="application/json" id="how-far">.*?</script>\n', chosen_src, re.S)
_unsealed = lambda t: t[:t.rstrip("\n").rfind("\n") + 1]  # noqa: E731
check("the record adds one sentence and one block to the page, and nothing else on it differs from a page without one",
      bool(_said and _block) and _unsealed(chosen_src) != _unsealed(BEFORE)
      and _unsealed(chosen_src).replace(_said.group(0), "").replace(_block.group(0), "") == _unsealed(BEFORE),
      "sentence: %r\nblock: %r" % (_said and _said.group(0), _block and _block.group(0)))
check("and still never carries the switcher's chooser", "picker" not in chosen_src and "dr-tabs" not in chosen_src)
rc, said = sealed_check(chosen_src)
check("a design carrying the record is sealed like any other", rc == 0, said)
rc, said = sealed_check(chosen_src, args=("--how-far",))
check("design_file.py --how-far gives the record of a sealed design, as one line of JSON",
      rc == 0 and said == '{"chose": "ambitious", "offer": "o-7f3"}\n', said)
rc, out, expected = make("how-far-expected", spec(howFar={"offer": "o-7f3", "chose": "expected"}))
rc2, said = sealed_check(open(expected, encoding="utf-8").read() if os.path.isfile(expected) else "", args=("--how-far",))
check("the expected direction is recorded the same way",
      rc == 0 and rc2 == 0 and json.loads(said) == {"offer": "o-7f3", "chose": "expected"}, out + said)
REASON = "One confirmation line, with no further direction to take it in"
rc, out, reasoned = make("how-far-none", spec(howFar={"none": REASON}))
reasoned_src = open(reasoned, encoding="utf-8").read() if os.path.isfile(reasoned) else ""
check("a design with no such round and a recorded reason is written with no warning, and shows the reason",
      rc == 0 and "warning" not in out and REASON in text_of(reasoned_src), out)
rc, said = sealed_check(reasoned_src, args=("--how-far",))
check("and --how-far gives the reason", rc == 0 and json.loads(said) == {"none": REASON}, said)
rc, said = sealed_check(BEFORE, args=("--how-far",))
check("--how-far on a design settled before the round existed, which has no record, says it has none, exit 1", rc == 1 and WARNS in said and "{" not in said, said)
rc, said = sealed_check(chosen_src.replace("calls open", "calls waiting"), args=("--how-far",))
check("--how-far reads no record from a design edited since it was sealed", rc == 1 and "not sealed" in said and "o-7f3" not in said, said)
swapped = chosen_src[:chosen_src.rstrip("\n").rfind("\n") + 1].replace('"chose": "ambitious"', '"chose": "further"')
rc, said = sealed_check(design_file.seal(swapped), args=("--how-far",))
check("--how-far refuses a record naming a direction that is neither, even sealed again",
      rc == 1 and "expected" in said and "ambitious" in said and '"further"' in said, said)
doubled = chosen_src[:chosen_src.rstrip("\n").rfind("\n") + 1].replace(
    "<script>", '<script type="application/json" id="how-far">{"none": "A second record of it"}</script>\n<script>', 1)
rc, said = sealed_check(design_file.seal(doubled), args=("--how-far",))
check("and a design carrying two records", rc == 1 and "2 how-far blocks" in said, said)
for n, (label, value, needle) in enumerate([
    ("a how far record that is a list", [], "object"),
    ("an empty how far record", {}, '"offer"'),
    ("one naming an offer and no direction", {"offer": "o-7f3"}, '"chose"'),
    ("one naming a direction that is neither", {"offer": "o-7f3", "chose": "bigger"}, "expected"),
    ("one whose offer is not an offer's id", {"offer": "the second one", "chose": "expected"}, "id"),
    ("one whose offer id ends in a newline", {"offer": "o-7f3\n", "chose": "expected"}, "id"),
    ("one naming a direction and no offer", {"chose": "expected"}, '"offer"'),
    ("a reason of one word", {"none": "none"}, "reason"),
    ("a reason that is blank", {"none": "   "}, "reason"),
    ("a reason beside a chosen direction", {"offer": "o-7f3", "chose": "expected", "none": REASON}, "keep one"),
    ("a field the record has no place for", {"offer": "o-7f3", "chose": "expected", "round": 2}, '"round"'),
]):
    rc, out, path = make("how-far-bad-%d" % n, spec(howFar=value))
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)

# --- a design whose frames were captured from different pages (claude-config#1474) -------------------
# Bidspoke's lead validation design (bidspoke#2590) had its panel captured in edit mode and its
# card in view mode, so it was split into two settled files. Each frame now names the captured page it
# is drawn in, from the spec's "chromes", so one file holds the whole design and one decision map.
write("view.html", """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Slate, view</title>
<style>header { height: 48px; background: #2d6a4f; color: #fff; }</style>
</head><body><header>Slate view mode</header><section id="card"><p>the view card</p></section></body></html>
""")
EDIT = dict(CHROME, name="edit")
VIEW = {"name": "view", "captured": "view.html", "from": "http://localhost:3000/leads/7, view mode, 2026-10-22",
        "slot": "#card", "width": 1280}
MULTI_FRAMES = [dict(spec()["frames"][0], chrome="edit"), dict(spec()["frames"][1], chrome="view")]


def multi(**changes):
    return spec(**dict(dict(chrome=None, chromes=[EDIT, VIEW], frames=MULTI_FRAMES), **changes))


rc, out, msettled = make("multi", multi())
check("a design whose frames name their own captured pages is written as one file", rc == 0 and os.path.isfile(msettled), out)
multi_src = open(msettled, encoding="utf-8").read() if os.path.isfile(msettled) else ""
mm = re.search(r'<script type="application/json" id="design-frames">(.*?)</script>', multi_src, re.S)
mframes = json.loads(mm.group(1)) if mm else {}
check("its frames block names the chrome each frame is drawn in, for the score, and no kind",
      [(f["id"], f.get("chrome")) for f in mframes.get("frames", [])] == [("f1", "edit"), ("f2", "view")]
      and "kind" not in mframes, mm.group(1) if mm else multi_src[-800:])
fr = subprocess.run([sys.executable, SCORE, "frames", msettled], capture_output=True, text=True)
check("the score reads each frame with the chrome it names",
      fr.returncode == 0 and [(f["id"], f["width"], f.get("chrome")) for f in json.loads(fr.stdout)["frames"]]
      == [("f1", 1280, "edit"), ("f2", 390, "view")], fr.stdout + fr.stderr)
rc2 = subprocess.run([sys.executable, CHECK, msettled], capture_output=True, text=True)
check("and its one decision map holds", rc2.returncode == 0, rc2.stdout + rc2.stderr)
check("both captured pages are carried, each once", multi_src.count("the old page") == 1 and multi_src.count("the view card") == 1,
      "old page %d, view card %d" % (multi_src.count("the old page"), multi_src.count("the view card")))
mbody = text_of(multi_src.split("<script", 1)[0])
check("the page names each captured page once, with where it was captured",
      mbody.count("an admin, 2026-10-19") == 1 and mbody.count("view mode, 2026-10-22") == 1, mbody[:1500])
check("and each frame's heading names the page it is drawn in",
      "f1, 1280 wide, in edit" in mbody and "f2, 390 wide, in view" in mbody, mbody[-900:])
for n, (label, s, needle) in enumerate([
    ("a frame naming a chrome that does not exist", multi(frames=[MULTI_FRAMES[0], dict(MULTI_FRAMES[1], chrome="viw")]),
     'frame f2 names the chrome "viw", and the design\'s chromes are edit, view'),
    ("two chromes with the same name", multi(chromes=[EDIT, dict(VIEW, name="edit")]), "two chromes share the name edit"),
    ("a chrome with no name", multi(chromes=[EDIT, {k: v for k, v in VIEW.items() if k != "name"}]), "chrome 2 has no name"),
    ("a frame naming no chrome in a design of several", multi(frames=[MULTI_FRAMES[0], spec()["frames"][1]]),
     "frame f2 names no chrome"),
    ("a captured chrome nobody draws", multi(frames=[MULTI_FRAMES[0], dict(MULTI_FRAMES[1], chrome="edit")]),
     "the chrome view is drawn by no frame"),
    ("one chrome and several at once", multi(chrome=CHROME), "keep one"),
    ("several chromes beside a kind with no product page", multi(screen="email"), "keep one"),
    ("an empty list of chromes", multi(chromes=[]), '"chromes"'),
    ("a named chrome whose own capture is wrong", multi(chromes=[EDIT, dict(VIEW, slot="#gone")]), "chrome view: "),
    ("a frame naming a chrome in a design of one", spec(frames=[dict(spec()["frames"][0], chrome="edit"), spec()["frames"][1]]),
     'frame f1 names the chrome "edit", and the spec names one captured page'),
    ("a frame wider than its own chrome picture", multi(chromes=[EDIT, {"name": "view", "captured": "window.png", "from": "Ovation",
                                                                       "slot": [4, 6, 30, 20]}]),
     "frame f2 is 390 wide, and its chrome view is a picture 40 wide"),
]):
    rc, out, path = make("bad-multi-%d" % n, s)
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)
# The frames' pages are checked by chrome_frame.chrome_names, the code a round's options are checked by
# too (claude-config#1536), and a picture's width after it, said alike for a design of one page or several.
rc, out, path = make("bad-one-picture", spec(chrome={"captured": "window.png", "from": "Ovation", "slot": [4, 6, 30, 20]}))
check("a frame wider than the one chrome picture is refused in the words a design of several uses, writing nothing",
      rc == 2 and "frame f1 is 1280 wide, and its chrome is a picture 40 wide" in out and not os.path.exists(path), out)

# --- a design with no product page around it (claude-config#1393) ------------------------------------
# Dan, 2026-10-20, on #1393: "allow named kinds". An email, a document or a new product names its kind
# in "screen", as a round does, and every frame is drawn at its own width with nothing around it.
rc, out, nopage = make("nopage", spec(chrome=None, screen="email"))
check("a design declaring itself an email is written with no captured page", rc == 0 and os.path.isfile(nopage), out)
nsrc = open(nopage, encoding="utf-8").read() if os.path.isfile(nopage) else ""
check("it says what it is, plainly, where a design in chrome names its capture",
      "An email, with no product page around it." in nsrc and "inside the product's real chrome" not in nsrc, nsrc[:900])
fm = re.search(r'<script type="application/json" id="design-frames">(.*?)</script>', nsrc, re.S)
check("its frames block records the kind for the score", fm is not None and json.loads(fm.group(1)).get("kind") == "email",
      fm.group(1) if fm else nsrc[-800:])
check("its frames carry no captured page", "<header>Slate</header>" not in nsrc and "the old page" not in nsrc)
fr = subprocess.run([sys.executable, SCORE, "frames", nopage], capture_output=True, text=True)
check("the score reads its frames at their own sizes",
      fr.returncode == 0 and [(f["id"], f["width"], f.get("height")) for f in json.loads(fr.stdout)["frames"]]
      == [("f1", 1280, None), ("f2", 390, 844)], fr.stdout + fr.stderr)
rc2 = subprocess.run([sys.executable, CHECK, nopage], capture_output=True, text=True)
check("and its decision map holds", rc2.returncode == 0, rc2.stdout + rc2.stderr)
for kind, words in [("document", "A document, with no product page around it."),
                    ("new-product", "A new product, whose page does not exist yet.")]:
    rc, out, path = make("nopage-" + kind, spec(chrome=None, screen=kind))
    check("a design declaring itself %s is written and says so" % kind,
          rc == 0 and words in open(path, encoding="utf-8").read(), out)
for n, (label, s, needle) in enumerate([
    ("a kind that is not allowed", spec(chrome=None, screen="postcard"), "email, document, new-product, slack, terminal"),
    ("a kind beside a captured page", spec(screen="email"), "keep one"),
    ("no kind and no captured page", spec(chrome=None), "email, document, new-product"),
]):
    rc, out, path = make("bad-kind-%d" % n, s)
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)
nodoc = chrome_frame.frame_document(chrome_frame.no_page("email"), BUILDER, ".day { color: #3c98da; }",
                                    {"day": "Tue"}, {"open": {"Tue": 42}})
check("a no page frame document is the round's own drawing alone, its slot the body's first element",
      re.search(r"<body>\s*<div id=\"dr-slot\"></div>", nodoc) is not None and nodoc.index(".day {") < nodoc.index("</head>")
      and nodoc.index("function buildScreen") < nodoc.index("</body>"), nodoc[:600])
try:
    chrome_frame.no_page("postcard")
    check("an unknown kind is refused by the drawing too", False, "accepted")
except chrome_frame.ChromeError as err:
    check("an unknown kind is refused by the drawing too, naming the allowed ones", "email, document, new-product" in str(err), str(err))

# --- a design of a Slack message: a named kind, drawn by the shared drawing (claude-config#3971) ---
# Its rounds name "screen": "slack" and the project whose CLAUDE.md records the app that posts, so its
# settled design does too, and every frame carries the one drawing the rounds were drawn with.
os.makedirs(os.path.join(T, "harbor"))
write(os.path.join("harbor", "CLAUDE.md"), "# Harbor\n\n## Slack apps\n\n- Harbor Alerts\n")


def slack_spec(name, **variant_changes):
    """A Slack design of two frames, an alert and its recovery, each frame's variant saying what its
    message is and carrying the payload, as a round's tab does (claude-config#5091). variant_changes
    are laid over the named frame's variant, None taking a field out."""
    frames = [
        {"id": "f1", "title": "The alert", "width": 1000,
         "variant": {"kind": "alert", "urgent": False, "message": {"text": (
             "*The nightly export stopped at the copy step and 3 files were not written*\n"
             "<https://example.com/runs/41|View run 41>")}}},
        {"id": "f2", "title": "Its recovery", "width": 1000,
         "variant": {"kind": "recovery", "message": {"text": "*Recovered: the nightly export wrote all 40 files*"}}},
    ]
    for frame in frames:
        if frame["id"] == name:
            for k, v in variant_changes.items():
                if v is None:
                    frame["variant"].pop(k, None)
                else:
                    frame["variant"][k] = v
    return spec(chrome=None, screen="slack", project=os.path.join(T, "harbor"), frames=frames)


rc, out, slack_path = make("slack-design", slack_spec(None))
ssrc = open(slack_path, encoding="utf-8").read() if os.path.exists(slack_path) else ""
check("a design declaring itself a Slack message is written", rc == 0, out)
check("and says the kind and who it is sent as",
      "A Slack message, with no product page around it. Sent as Harbor Alerts" in html_unescape(ssrc), ssrc[:1500])
fm = re.search(r'<script type="application/json" id="design-frames">(.*?)</script>', ssrc, re.S)
check("its frames block records the kind for the score", fm is not None and json.loads(fm.group(1)).get("kind") == "slack",
      fm.group(1) if fm else ssrc[-800:])
check("its frames carry the shared drawing and the app, ahead of the builder",
      "var SlackMock = " in ssrc and "SlackMock.app = " in ssrc
      and ssrc.find("var SlackMock = ") < ssrc.find("SlackMock.app = ") < ssrc.rfind("function buildScreen"),
      "the drawing at %d, the app at %d, the builder at %d" % (
          ssrc.find("var SlackMock = "), ssrc.find("SlackMock.app = "), ssrc.rfind("function buildScreen")))
# The drawing draws only a text it was handed, so each frame carries the texts that were judged.
# The page carries each frame's document as a JSON string, so the line is read through one.
handed = re.search(r'SlackMock\.checked = (\[.*?\]);\\nObject\.freeze\(SlackMock\.checked\);\\nObject\.freeze\(SlackMock\);', ssrc)
check("its frames hand the drawing each frame's judged text, ahead of the builder, and no other",
      handed is not None
      and json.loads(json.loads('"%s"' % handed.group(1))) == [f["variant"]["message"]["text"] for f in slack_spec(None)["frames"]]
      and ssrc.find("SlackMock.app = ") < ssrc.find("SlackMock.checked = ") < ssrc.rfind("function buildScreen"),
      handed.group(0) if handed else "no SlackMock.checked line: the app at %d" % ssrc.find("SlackMock.app = "))
rc, out, path = make("slack-reply", slack_spec("f1", reply={"text": "The nightly export is back."}))
check("a Slack design with a frame carrying a second message beside its own is refused, naming the frame and the field",
      rc == 2 and "frame f1" in out and '"reply"' in out and not os.path.exists(path), out)
rc, out, path = make("slack-no-project", spec(chrome=None, screen="slack"))
check("a Slack design naming no project is refused, writing nothing",
      rc == 2 and '"project"' in out and not os.path.exists(path), out)
# Each frame's message passes the slack-alerts checker or nothing is written (claude-config#5091), by
# the one reading a round's tabs get (chrome_frame.slack_wording, held in full by test-slack-round.sh).
rc, out, path = make("slack-failing", slack_spec("f2", message={"text": "The nightly export is back."}))
check("a Slack design with a frame whose message fails the checker is refused, naming the frame and the rule",
      rc == 2 and "frame f2" in out and "recovery-opening" in out and "frame f1" not in out, out)
check("and nothing is written", not os.path.exists(path), path)
rc, out, path = make("slack-no-kind", slack_spec("f1", kind=None))
check("a Slack design with a frame that does not say what kind of post it is is refused, writing nothing",
      rc == 2 and "frame f1" in out and '"kind"' in out and not os.path.exists(path), out)
sdoc = chrome_frame.frame_document(chrome_frame.no_page("email"), BUILDER, "", {"day": "Tue"}, {"open": {"Tue": 42}})
check("a design of another kind carries no Slack drawing", "SlackMock" not in sdoc, sdoc[:400])

# --- a design drawn in the shared terminal, a Claude Code mod's screen (claude-config#1413) -----------
# The terminal is itself a mod's chrome, so a mod's settled design names it in "screen" as its rounds
# did, and each frame is drawn as the switcher draws the terminal: the shared screen's script and
# stylesheet ahead of the round's own, the terminal window alone at the size its builder gives it.
TERM_BUILDER = """function buildScreen(variant) {
  var T = Terminal;
  return T.screen({
    title: "claude-config",
    width: variant.width,
    transcript: [T.user("keep going")],
    band: [[T.amber(variant.lead), "  ", window.DESIGN_FIXTURE.room]]
  });
}
"""
write("term-builder.js", TERM_BUILDER)
write("term-fixture.json", json.dumps({"room": "5h 12%, week 30%"}))
TERM_FRAMES = [{"id": "t1", "title": "Laptop", "width": 640, "variant": {"width": 640, "lead": "Work has more room"}},
               {"id": "t2", "title": "Wide", "width": 820, "height": 420, "variant": {"width": 820, "lead": "Work has more room"}}]
TERM_DECISIONS = [{"id": "D1", "decision": "The band leads with Work has more room", "requirement": "1",
                   "frames": ["t1", "t2"], "check": "the band's first line starts Work has more room"}]


def term_spec(**changes):
    return spec(**dict(dict(chrome=None, screen="terminal", styles=None, builder="term-builder.js",
                            fixture="term-fixture.json", frames=TERM_FRAMES, decisions=TERM_DECISIONS,
                            idioms=None), **changes))


rc, out, term = make("terminal", term_spec())
tsrc = ""
if not TEST_CHROME:
    # Its windows are measured in Chrome before it is written (claude-config#1422), so with none here
    # the design is refused, and what it would have written is not checked.
    print("SUITE-PART-UNMEASURED no hidden Chrome (%s), so no terminal design was written and read" % NO_CHROME_WHY)
    check("with no Chrome here, a terminal design is refused, naming Chrome, writing nothing",
          rc == 2 and "Chrome" in out and not os.path.exists(term), out)
else:
    check("a design drawn in the shared terminal is written", rc == 0 and os.path.isfile(term), out)
    tsrc = open(term, encoding="utf-8").read() if os.path.isfile(term) else ""
    tm = re.search(r'<script type="application/json" id="design-frames">(.*?)</script>', tsrc, re.S)
    check("its frames block records the kind as terminal, for the score",
          tm is not None and json.loads(tm.group(1)).get("kind") == "terminal", tm.group(1) if tm else tsrc[-800:])
    check("it says it is the terminal, where a design in chrome names its capture",
          "The Claude Code terminal" in tsrc and "inside the product's real chrome" not in tsrc, tsrc[:900])
    fr = subprocess.run([sys.executable, SCORE, "frames", term], capture_output=True, text=True)
    check("the score reads its frames at their own sizes",
          fr.returncode == 0 and [(f["id"], f["width"], f.get("height")) for f in json.loads(fr.stdout)["frames"]]
          == [("t1", 640, None), ("t2", 820, 420)], fr.stdout + fr.stderr)
    rc2 = subprocess.run([sys.executable, CHECK, term], capture_output=True, text=True)
    check("and its decision map holds", rc2.returncode == 0, rc2.stdout + rc2.stderr)
try:
    tchrome = chrome_frame.shared_screen("terminal", TERM_BUILDER, "term-builder.js")
    tdoc = chrome_frame.frame_document(tchrome, TERM_BUILDER, ".term-band { margin: 0; }", {"width": 640}, {"room": "x"})
    check("a terminal frame document holds the shared terminal's script ahead of the round's builder, and its "
          "stylesheet ahead of the round's, in the head",
          # The round's own line, since the terminal's comments show a buildScreen of their own.
          tdoc.index("var Terminal") < tdoc.index("width: variant.width") and tdoc.index(".term-window") < tdoc.index(
              ".term-band { margin: 0; }") < tdoc.index("</head>"), tdoc[:600])
    check("and draws the terminal alone, its slot the body's first element, with no margin",
          re.search(r"<body>\s*<div id=\"dr-slot\"></div>", tdoc) is not None and "html, body { margin: 0; }" in tdoc, tdoc[:600])
except Exception as err:  # noqa: BLE001
    check("chrome_frame draws a terminal frame document", False, repr(err))
for n, (label, s, needle) in enumerate([
    ("the terminal beside a captured page", term_spec(chrome=CHROME), "keep one"),
    ("a builder declaring Terminal itself, which would replace the shared screen",
     term_spec(builder="term-own.js"), "declares Terminal at its top level"),
    ("a builder calling the terminal in a design drawn in captured chrome",
     spec(builder="term-builder.js", fixture="term-fixture.json"), '"screen": "terminal"'),
]):
    if n == 1:
        write("term-own.js", "var Terminal = {};\n" + TERM_BUILDER)
    rc, out, path = make("bad-term-%d" % n, s)
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)

# --- a terminal frame's declared width against the window it draws (claude-config#1422) -------------
# The frame entry declares its width, which the score draws and scores it at, and the builder gives
# Terminal.screen the window's width (820 when it names none). make-settled.py measures each window in
# Chrome and refuses a frame whose two widths differ, as a captured picture's width is held to its own.
TERM_DEFAULT = """function buildScreen(variant) {
  var T = Terminal;
  if (variant.boom) throw new Error("the band has no room data");
  return T.screen({ title: "claude-config", band: [[T.amber(variant.lead)]] });
}
"""
write("term-default.js", TERM_DEFAULT)


def wide(fid, declared, drawn=None, **more):
    """A terminal frame declared at one width whose builder draws the window at another (or, with drawn
    left out, at Terminal.screen's own 820 under term-default.js)."""
    variant = dict({"lead": "Work has more room"}, **({"width": drawn} if drawn is not None else {}), **more)
    return {"id": fid, "title": "Frame " + fid, "width": declared, "variant": variant}


def on_t1(**changes):
    """A terminal spec whose one decision shows on t1, so a spec of any frames holding t1 is whole."""
    return term_spec(**dict(dict(decisions=[dict(TERM_DECISIONS[0], frames=["t1"])]), **changes))


rc, out, path = make("width-none-chrome", term_spec(), chrome=os.path.join(T, "no-such-chrome"))
check("a terminal design with DESIGN_ROUNDS_CHROME naming no Chrome is refused, naming the variable and the "
      "path, writing nothing",
      rc == 2 and "DESIGN_ROUNDS_CHROME" in out and "no-such-chrome" in out and not os.path.exists(path), out)
rc, out, path = make("width-none-chrome-chrome", spec(), chrome=os.path.join(T, "no-such-chrome"))
check("a design in captured chrome is written with no Chrome, since only a terminal's windows are measured",
      rc == 0 and os.path.isfile(path), out)
# A Chrome that prints a page of its own, so what make-settled.py does with a measurement it cannot read is
# seen on every machine: a refusal saying so, never a traceback that leaves its half-written file behind.
for n, (label, body, needle) in enumerate([
    ("a measurement that is not JSON", '<pre id="DR-MEASURE">{"t1": {"width": 64</pre>', "could not be read"),
    ("no measurement at all", "<p>nothing measured</p>", "did not measure"),
]):
    fake = write("fake-chrome-%d" % n, "#!/bin/sh\nprintf '%%s\\n' '<html><body>%s</body></html>'\n" % body)
    os.chmod(fake, 0o755)
    rc, out, path = make("width-fake-%d" % n, on_t1(frames=[wide("t1", 640, 640)]), chrome=fake)
    check("Chrome giving %s is refused, saying so, writing nothing and leaving nothing behind" % label,
          rc == 2 and needle in out and "Traceback" not in out and not os.path.exists(path)
          and not [x for x in os.listdir(T) if x.startswith("tmp") and x.endswith(".html")], out)
if not TEST_CHROME:
    print("SUITE-PART-UNMEASURED no hidden Chrome (%s), so no terminal frame's window was measured" % NO_CHROME_WHY)
else:
    rc, out, path = make("width-off", on_t1(frames=[wide("t1", 640, 820)]))
    check("a terminal frame declared 640 wide whose window draws at 820 is refused, naming the frame, both "
          "widths and the fix, writing nothing",
          rc == 2 and "frame t1 is declared 640 wide" in out and "drawn 820 wide" in out
          and '"width": 820' in out and not os.path.exists(path), out)
    rc, out, path = make("width-on", on_t1(frames=[wide("t1", 640, 640)]))
    check("a terminal frame whose declared width is the width its window draws is written",
          rc == 0 and os.path.isfile(path), out)
    rc, out, path = make("width-default-on", on_t1(builder="term-default.js", frames=[wide("t1", 820)]))
    check("a builder naming no width draws the window at 820, so a frame declared 820 is written",
          rc == 0 and os.path.isfile(path), out)
    rc, out, path = make("width-default-off", on_t1(builder="term-default.js", frames=[wide("t1", 640)]))
    check("and a frame declared 640 over that builder is refused, naming 820 as the default it drew at",
          rc == 2 and "frame t1 is declared 640 wide" in out and "drawn 820 wide" in out
          and "820 when" in out and not os.path.exists(path), out)
    rc, out, path = make("width-both-off", on_t1(frames=[wide("t1", 640, 820), wide("t2", 820, 820),
                                                             wide("t3", 820, 700)]))
    check("every mismatched frame is named in the one refusal, and a matching one is not",
          rc == 2 and "frame t1 is declared 640 wide" in out and "frame t3 is declared 820 wide" in out
          and "drawn 700 wide" in out and "frame t2" not in out, out)
    write("term-bare.js", "function buildScreen(variant) { var p = document.createElement('p'); "
                          "p.textContent = Terminal.amber('x').textContent; return p; }\n")
    rc, out, path = make("width-nowindow", on_t1(builder="term-bare.js", frames=[wide("t1", 640)]))
    check("a frame whose builder draws no terminal window is refused, saying so, never as a width",
          rc == 2 and "frame t1 draws no terminal window" in out and not os.path.exists(path), out)
    rc, out, path = make("width-threw", on_t1(builder="term-default.js", frames=[wide("t1", 820, boom=True)]))
    check("a frame whose builder throws is refused with the builder's own words, never as a width",
          rc == 2 and "the band has no room data" in out and "frame t1" in out and not os.path.exists(path), out)
    # A screenShown that throws leaves the window drawn and measurable, and the frame still not the
    # design, since whatever it draws once shown is missing (claude-config#1539). Before, the throw was
    # kept where nothing read it, and the design was written.
    write("term-shown.js", TERM_DEFAULT + "function screenShown(variant) {\n"
          "  if (variant.late) throw new Error('the band was told too late');\n}\n")
    rc, out, path = make("width-shown-threw", on_t1(builder="term-shown.js", frames=[wide("t1", 820, late=True)]))
    check("a terminal frame whose builder's screenShown throws is refused with its own words, never written",
          rc == 2 and "the band was told too late" in out and "screenShown" in out and "frame t1" in out
          and not os.path.exists(path), out)
    rc, out, path = make("width-shown-ok", on_t1(builder="term-shown.js", frames=[wide("t1", 820)]))
    check("and the same builder whose screenShown does not throw is written", rc == 0 and os.path.isfile(path), out)

# --- the design's requirements and its opening paragraph (claude-config#1401) -------------------------
# Slate's Team capacity design, regenerated with make-settled, lost its Requirements list (which the
# decision map's numbers point at) and its intro, because the spec had nowhere to hold them.
import design_score  # noqa: E402

INTRO = "For Sam's team leads, settled over three rounds and approved by Dan on 2026-10-19."
REQS = [{"number": "1", "text": "Sam sees tomorrow's open calls by team."},
        {"number": "2", "text": "Open calls stand out from booked ones <b>at a glance</b>."},
        {"number": "6.4", "text": "History is kept for good."}]
rc, out, rpath = make("requirements", spec(intro=INTRO, requirements=REQS))
check("a spec with an intro and numbered requirements writes the settled design", rc == 0 and os.path.isfile(rpath), out)
rsrc = open(rpath, encoding="utf-8").read() if os.path.isfile(rpath) else ""
rbody = rsrc.split('<script type="application/json"')[0]
check("the intro is the page's opening paragraph, under its title and ahead of everything else",
      "<p>%s</p>" % html.escape(INTRO, quote=True) in rbody
      and rbody.index("<h1>") < rbody.index(html.escape(INTRO, quote=True)) < rbody.index("<h2>"), rbody[:900])
check("the requirements are listed under their own heading, ahead of the decisions that point at them",
      "<h2>Requirements</h2>" in rbody and rbody.index("<h2>Requirements</h2>") < rbody.index("<h2>Decisions</h2>"), rbody[:1500])
check("each requirement shows its own number, as the PRD numbers it, beside its sentence",
      all("<strong>%s</strong> %s" % (r["number"], html.escape(r["text"], quote=True)) in rbody for r in REQS), rbody[:1500])
check("a requirement's sentence is text, never markup", "<b>at a glance</b>" not in rsrc and "&lt;b&gt;at a glance" in rbody)
d1 = re.search(r'<li id="D1">.*?</li>', rbody, re.S)
# Dan, 2026-10-20, on claude-config#1429 (picker answer "Number linked to the list"): a decision shows
# its requirement's number as a link to the list, and the sentence is on the page once, in the list.
# This replaces #1401's "Requirement 1: the sentence" on every decision line.
check("a decision's owner is its requirement's number, linked to the list, with the sentence left to the list",
      d1 is not None and "Requirement 1. Checked on f1, f2" in text_of(d1.group(0))
      and "Sam sees" not in d1.group(0), d1.group(0) if d1 else rbody[:1500])
for r in REQS:
    check("requirement %s's sentence is on the page exactly once" % r["number"],
          rbody.count(html.escape(r["text"], quote=True)) == 1, rbody[:2000])
d3 = re.search(r'<li id="D3">.*?</li>', rbody, re.S)
rc, out, qpath = make("requirements-question", spec(requirements=[
    {"number": "1", "text": "Can Sam see tomorrow's open calls?"}, {"number": "2", "text": "Open calls stand out!"}]))
qsrc = open(qpath, encoding="utf-8").read() if os.path.isfile(qpath) else ""
qbody = qsrc.split('<script type="application/json"')[0]
check("a requirement ending in a question or exclamation mark is listed with its own mark, once",
      qbody.count("open calls?") == 1 and qbody.count("stand out!") == 1 and "?." not in qbody and "!." not in qbody,
      out + qbody[:1200])
check("and a decision with no code consequence still gives its reason", d3 is not None and "No code: already built." in d3.group(0),
      d3.group(0) if d3 else "")
rm = re.search(r'<script type="application/json" id="decision-map">(.*?)</script>', rsrc, re.S)
check("the decision map carries the requirements, so the file alone resolves every number",
      rm is not None and json.loads(rm.group(1)).get("requirements") == REQS, rm.group(1) if rm else rsrc[-800:])
rc2 = subprocess.run([sys.executable, CHECK, rpath], capture_output=True, text=True)
check("its decision map holds by check-decision-map.py's own rule", rc2.returncode == 0, rc2.stdout + rc2.stderr)
try:
    _raw, rdecisions, rframes, _x, _k = design_score.read_design(rpath)
    check("the score still reads its decisions and frames", [d["id"] for d in rdecisions] == ["D1", "D2", "D3"]
          and [f["id"] for f in rframes] == ["f1", "f2"], repr(rdecisions))
except design_score.Unreadable as err:
    check("the score still reads its decisions and frames", False, str(err))
check("it says nothing about missing sentences when the list is given", "without their sentences" not in out, out)

# Without the list, a decision's number is shown alone and the PRD holds the sentence: specs written
# before #1401 keep working, and the page says nothing it was not given.
rc, out, bare = make("no-requirements", spec())
bsrc = open(bare, encoding="utf-8").read() if os.path.isfile(bare) else ""
bm = re.search(r'<script type="application/json" id="decision-map">(.*?)</script>', bsrc, re.S)
check("a spec with no requirements still writes, showing each owner by number alone",
      rc == 0 and "Requirement 1. Checked on f1, f2" in bsrc and "<h2>Requirements</h2>" not in bsrc
      and bm is not None and "requirements" not in json.loads(bm.group(1)), out)
check("and says, without refusing, which numbers the page shows without their sentences",
      "Requirement 1, 2" in out and "without their sentences" in out, out)
check("a spec with no intro has no opening paragraph", "<h1>Team capacity</h1>\n<p class=\"dr-meta\">" in bsrc, bsrc[:600])

for n, (label, s, needle) in enumerate([
    ("a decision naming a requirement the list does not hold",
     spec(requirements=[{"number": "1", "text": "a"}]), "Requirement 2"),
    ("a requirement whose number is not text", spec(requirements=[{"number": 1, "text": "a"}]), "number"),
    ("a requirement with no sentence", spec(requirements=[{"number": "1", "text": " "}]), "sentence"),
    ("two requirements sharing a number",
     spec(requirements=[{"number": "1", "text": "a"}, {"number": "1", "text": "b"}, {"number": "2", "text": "c"}]),
     "share the number 1"),
    ("an empty requirements list", spec(requirements=[]), "requirements"),
    ("requirements that are not a list", spec(requirements={"1": "a"}), "requirements"),
    ("an intro that is not text", spec(intro=["a"]), "intro"),
    ("an intro with nothing in it", spec(intro="  "), "intro"),
]):
    rc, out, path = make("bad-req-%d" % n, s)
    check("%s is refused, writing nothing" % label, rc == 2 and needle in out and not os.path.exists(path), out)
rc, out, _ = make("bad-req-unlisted", spec(requirements=[{"number": "1", "text": "a"}]))
check("the refusal of an unlisted requirement names the decision that cites it", "D2" in out and "UNLISTED" in out, out)


# --- a decision's reason, its owner, and the page in both schemes (claude-config#1426, #1429) ----------
# The #1401 builder's screenshots read "Dan chose it in round 1 Requirement 6.1: ..." run together: the
# reason had no full stop before the muted owner. And the page had fixed light colours, though Dan reads
# it in both schemes.
def decision_text(src, did):
    m = re.search(r'<li id="%s">.*?</li>' % re.escape(did), src, re.S)
    return text_of(m.group(0)) if m else ""


check("a decision's reason ends its sentence before its owner begins, with a requirements list",
      "Sam's word for it. Requirement 1. Checked" in decision_text(rbody, "D1"), decision_text(rbody, "D1"))
check("and without one", "Sam's word for it. Requirement 1. Checked" in decision_text(bsrc, "D1"), decision_text(bsrc, "D1"))
rc, out, mpath = make("marks", spec(decisions=[
    {"id": "D1", "decision": "The page is called Team capacity.", "why": "Is it Sam's word?", "requirement": "1",
     "frames": ["f1"], "check": "main h1 reads Team capacity"},
    {"id": "D2", "decision": "Open calls are sky", "why": "They stand out.", "noCode": "drawn only", "verify": "picture"}]))
msrc = open(mpath, encoding="utf-8").read() if os.path.isfile(mpath) else ""
check("a reason or decision that already ends a sentence keeps its own mark, never doubled",
      "Team capacity. Is it Sam's word? Requirement 1." in decision_text(msrc, "D1")
      and "They stand out. No code: drawn only." in decision_text(msrc, "D2"), out + decision_text(msrc, "D1"))
check("and no decision line has two marks in a row",
      not re.search(r"[.?!]\.", decision_text(msrc, "D1") + decision_text(msrc, "D2")),
      decision_text(msrc, "D1") + " | " + decision_text(msrc, "D2"))
check("a page with no requirements list shows a decision's number alone, linking nowhere",
      "<a " not in re.search(r'<ol class="dr-decisions">.*?</ol>', bsrc, re.S).group(0), bsrc[:1500])


def anchors(src):
    """{number: id} for each listed requirement, and every id the page's markup holds."""
    body = src.split('<script type="application/json"')[0]
    listed = re.search(r'<ul class="dr-requirements">(.*?)</ul>', body, re.S)
    found = {}
    for rid, number in re.findall(r'<li id="([^"]+)"[^>]*><strong>(.*?)</strong>', listed.group(1) if listed else ""):
        found[html.unescape(number)] = rid
    return found, re.findall(r'\bid="([^"]+)"', body)


rfound, rids = anchors(rsrc)
check("each listed requirement carries an anchor", sorted(rfound) == sorted(r["number"] for r in REQS), repr(rfound))
for d in ("D1", "D2"):
    m = re.search(r'<li id="%s">.*?</li>' % d, rbody, re.S)
    link = re.search(r'<a href="#([^"]+)">Requirement ([^<]+)</a>', m.group(0)) if m else None
    check("decision %s links its requirement's number to that requirement's entry in the list" % d,
          link is not None and rfound.get(html.unescape(link.group(2))) == link.group(1), m.group(0) if m else rbody[:900])

# Numbers are text exactly as the PRD writes them, so anchors are derived to be safe in a fragment and
# unique on the page, whatever two numbers look like once their unsafe characters are replaced, and
# whatever a decision happens to be called.
ODD = [{"number": "6.4", "text": "Six point four"}, {"number": "6-4", "text": "Six dash four"},
       {"number": "6 4", "text": "Six space four"}, {"number": "R 1/2", "text": "R one of two"},
       {"number": "é1", "text": "Accented"}, {"number": "1", "text": "One"}]
ODD_DECISIONS = [{"id": "req-1", "decision": "Named like an anchor", "requirement": "1", "verify": "picture"}] + [
    {"id": "D%d" % n, "decision": "Cites %s" % r["number"], "requirement": r["number"], "verify": "picture"}
    for n, r in enumerate(ODD)]
rc, out, opath = make("odd-numbers", spec(requirements=ODD, decisions=ODD_DECISIONS))
osrc = open(opath, encoding="utf-8").read() if os.path.isfile(opath) else ""
ofound, oids = anchors(osrc)
check("a page whose requirement numbers clash once made safe is written", rc == 0 and len(ofound) == len(ODD), out + repr(ofound))
check("every requirement's anchor is safe in a fragment: a letter, then letters, digits, hyphens and underscores",
      all(re.match(r"^[A-Za-z][A-Za-z0-9_-]*$", a) for a in ofound.values()), repr(ofound))
check("and no two ids on the page are the same, a decision's included", len(oids) == len(set(oids)), repr(oids))
obody = osrc.split('<script type="application/json"')[0]
links = re.findall(r'<li id="([^"]+)">.*?<a href="#([^"]+)">Requirement ([^<]+)</a>', obody, re.S)
check("each decision's link lands on the entry for the number it names",
      len(links) == len(ODD_DECISIONS) and all(ofound.get(html.unescape(n)) == target for _d, target, n in links), repr(links))


def schemes(css):
    """The colour tokens the page defines for light (on :root) and for dark (under the media query)."""
    light = re.search(r"(?<![\w-]):root\s*\{([^}]*)\}", css)
    dark = re.search(r"@media\s*\(prefers-color-scheme:\s*dark\)\s*\{\s*:root\s*\{([^}]*)\}", css)
    read = lambda block: dict(re.findall(r"(--dr-[\w-]+):\s*(#[0-9A-Fa-f]{6})\s*;", block.group(1))) if block else {}  # noqa: E731
    return read(light), read(dark)


def contrast(a, b):
    def lum(h):
        c = [int(h[i:i + 2], 16) / 255.0 for i in (1, 3, 5)]
        c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    hi, lo = sorted((lum(a), lum(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


for label, page_src in (("a page with requirements", rsrc), ("a page without", bsrc)):
    css = re.search(r"<style>(.*?)</style>", page_src, re.S).group(1)
    light, dark = schemes(css)
    check("%s defines its colours as tokens on :root, and every one again for the dark scheme" % label,
          light and set(light) == set(dark), "light=%r dark=%r" % (light, dark))
    rules = re.sub(r"@media\s*\(prefers-color-scheme:\s*dark\)\s*\{\s*:root\s*\{[^}]*\}\s*\}", "",
                   re.sub(r"(?<![\w-]):root\s*\{[^}]*\}", "", css))
    check("%s uses no colour outside its tokens, so nothing stays light in the dark scheme" % label,
          not re.search(r"#[0-9A-Fa-f]{3,8}\b|rgb\(", rules) and "var(--dr-bg)" in rules, rules)
    for scheme, tokens in (("light", light), ("dark", dark)):
        # --dr-warn is the sentence said beside a frame whose builder threw (claude-config#1539).
        for fg, bg in (("--dr-text", "--dr-bg"), ("--dr-muted", "--dr-bg"), ("--dr-link", "--dr-bg"),
                       ("--dr-text", "--dr-target"), ("--dr-warn", "--dr-bg")):
            ratio = contrast(tokens[fg], tokens[bg]) if fg in tokens and bg in tokens else 0
            check("%s, %s: %s on %s reads at 4.5 to 1 or better" % (label, scheme, fg, bg), ratio >= 4.5,
                  "%.2f" % ratio)

# --- a frame whose builder throws, said beside it (claude-config#1539) --------------------------------
# Each frame of a settled design calls its builder's screenShown as it loads, and a throw there was kept
# as DR_FRAME.shownWhy, which nothing read, so the frame was drawn with no word of it; a throwing
# buildScreen was not said on the page either. The settled file now carries designFrameTrouble, the one
# reading of a frame's report, which its own page, the terminal measurement and the score all use.
write("told.js", """function buildScreen(variant) {
  if (variant.boom === "build") throw new Error("no open calls for " + variant.day);
  var box = document.createElement("div");
  var h = document.createElement("h1");
  h.textContent = "Team capacity";
  box.append(h);
  return box;
}
function screenShown(variant, element) {
  if (variant.boom === "shown") throw new Error("no partner list for " + variant.day);
  var p = document.createElement("p");
  p.className = "told";
  p.textContent = "told " + variant.day;
  element.append(p);
}
""")
TOLD_FRAMES = [{"id": "f1", "title": "Tuesday", "width": 640, "variant": {"day": "Tue"}},
               {"id": "f2", "title": "Wednesday", "width": 640, "variant": {"day": "Wed", "boom": "shown"}},
               {"id": "f3", "title": "Thursday", "width": 640, "variant": {"day": "Thu", "boom": "build"}}]
rc, out, told_path = make("told", spec(builder="told.js", frames=TOLD_FRAMES, decisions=[
    {"id": "D1", "decision": "The page is called Team capacity", "requirement": "1", "frames": ["f1"],
     "check": "main h1 reads Team capacity"}]))
told_src = open(told_path, encoding="utf-8").read() if os.path.isfile(told_path) else ""
check("a design whose frames' builders throw is still written, since only Chrome can see a throw", rc == 0, out)
check("the settled file gives designFrameTrouble, the one reading of a frame's report",
      "function designFrameTrouble(report)" in told_src, told_src[-2500:])

# --- in a real browser, where there is one ------------------------------------------------------------
# Found by the same lookup as every other block (claude-config#1452): TEST_CHROME, from the one
# headless_chrome lookup, the separate build on the Macs and on CI's Linux runner alike (#2191).
HEADLESS_DOM = os.path.join(SKILL, "headless-dom.sh")
if not TEST_CHROME:
    print("SUITE-PART-UNMEASURED no hidden Chrome (%s), so the settled file's frames were not drawn in a browser" % NO_CHROME_WHY)
else:
    probe = src.replace("</body></html>", """<script>
var out = [];
["f1", "f2"].forEach(function (id) {
  var d = new DOMParser().parseFromString(designFrameDocument(id), "text/html");
  out.push(id + "=" + (d.querySelector("#main") ? "slot" : "noslot"));
});
try { designFrameDocument("f9"); out.push("f9=drawn"); } catch (e) { out.push("f9=refused"); }
var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.join(","); document.body.append(pre);
</script></body></html>""")
    with open(os.path.join(T, "probe.html"), "w", encoding="utf-8") as fh:
        fh.write(probe)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--dump-dom",
                           "file://" + os.path.join(T, "probe.html")], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    check("in Chrome, designFrameDocument gives each frame's whole document and refuses an unknown one",
          proc.returncode == 0 and m and m.group(1) == "f1=slot,f2=slot,f9=refused", (m.group(1) if m else proc.stdout[-500:] + proc.stderr[-500:]))

    # A decision's requirement link, driven as a keyboard user drives it: it takes focus, its name read
    # alone says what it is, and following it puts focus on the requirement it names, so a screen reader
    # reads the sentence next (claude-config#1429). And the page's colours follow the scheme Chrome is
    # told to prefer, given explicitly because left alone it follows the Mac's own (#1426).
    lprobe = rsrc.replace("</body></html>", """<script>
var link = document.querySelector('.dr-decisions a[href^="#"]'), out = [];
link.focus();
out.push(document.activeElement === link ? "focused" : "unfocused", link.tabIndex, link.textContent);
window.addEventListener("hashchange", function () {
  var target = document.getElementById(link.getAttribute("href").slice(1));
  out.push(document.activeElement === target ? "landed" : "notlanded:" + document.activeElement.tagName,
           target && target.closest(".dr-requirements") ? "inlist" : "elsewhere");
  out.push(getComputedStyle(document.body).backgroundColor, getComputedStyle(document.body).color);
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.join("|"); document.body.append(pre);
}, {once: true});
link.click();
</script></body></html>""")
    with open(os.path.join(T, "lprobe.html"), "w", encoding="utf-8") as fh:
        fh.write(lprobe)
    seen = {}
    for scheme, setting in (("light", "1"), ("dark", "0")):
        proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                               "--blink-settings=preferredColorScheme=" + setting,
                               "--dump-dom", "file://" + os.path.join(T, "lprobe.html")], capture_output=True, text=True,
                              env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
        m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
        seen[scheme] = m.group(1).split("|") if m and proc.returncode == 0 else [
            "rc=%d" % proc.returncode, proc.stdout[-500:] + proc.stderr[-500:]]
    check("in Chrome, a decision's requirement link takes keyboard focus and is named by its own text",
          seen["light"][:3] == ["focused", "0", "Requirement 1"], repr(seen["light"]))
    check("and following it puts focus on that requirement in the list",
          seen["light"][3:5] == ["landed", "inlist"], repr(seen["light"]))
    light_bg, dark_bg = (seen[s][5] if len(seen[s]) > 6 else "" for s in ("light", "dark"))
    lum = lambda rgb: sum(int(x) for x in re.findall(r"\d+", rgb)[:3])  # noqa: E731
    check("in Chrome, the page is light when light is preferred and dark when dark is",
          light_bg and dark_bg and lum(light_bg) > 600 and lum(dark_bg) < 150, repr(seen))

    # The email design's frame drawn for real, as the web adapter draws it: a document of its own whose
    # body holds the round's drawing and nothing else (claude-config#1393).
    nprobe = nsrc.replace("</body></html>", """<script>
var f = document.createElement("iframe");
f.style.cssText = "width:390px;height:300px;border:0";
f.onload = function () {
  var d = f.contentDocument, slot = d.getElementById("dr-slot");
  var out = [d.body.firstElementChild === slot ? "bare" : "around", slot ? (slot.textContent.indexOf("Wed: 17 calls open") >= 0 ? "drawn" : slot.textContent.slice(0, 40)) : "noslot",
             String(d.body.getBoundingClientRect().left)];
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.join("|"); document.body.append(pre);
};
f.srcdoc = designFrameDocument("f2");
document.body.append(f);
</script></body></html>""")
    with open(os.path.join(T, "nprobe.html"), "w", encoding="utf-8") as fh:
        fh.write(nprobe)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                           "--dump-dom", "file://" + os.path.join(T, "nprobe.html")], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    check("in Chrome, an email frame is drawn from the fixture with nothing around it and no margin",
          proc.returncode == 0 and m and m.group(1) == "bare|drawn|0", (m.group(1) if m else proc.stdout[-500:] + proc.stderr[-500:]))

    # A design of several captured pages, each frame drawn for real as the web adapter draws it: in the
    # page it names, never another's, with the round drawn into that page's own slot (#1474).
    mprobe = multi_src.replace("</body></html>", """<script>
var out = [], left = 2;
[["f1", 1280, "main"], ["f2", 390, "card"]].forEach(function (t) {
  var f = document.createElement("iframe");
  f.style.cssText = "width:" + t[1] + "px;height:300px;border:0";
  f.onload = function () {
    var d = f.contentDocument, slot = d.getElementById(t[2]);
    out.push(t[0] + ":" + [d.querySelector("header") ? d.querySelector("header").textContent : "noheader",
             slot ? (slot.querySelector("h1") ? slot.querySelector(".day").textContent.slice(0, 15) : "notdrawn") : "noslot"].join("|"));
    if (--left === 0) {
      var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.sort().join(";"); document.body.append(pre);
    }
  };
  f.srcdoc = designFrameDocument(t[0]);
  document.body.append(f);
});
</script></body></html>""")
    with open(os.path.join(T, "mprobe.html"), "w", encoding="utf-8") as fh:
        fh.write(mprobe)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                           "--dump-dom", "file://" + os.path.join(T, "mprobe.html")], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    check("in Chrome, each frame of a design of several pages is drawn in the page it names, from the fixture",
          proc.returncode == 0 and m and m.group(1) == "f1:Slate|Tue: 42 calls o;f2:Slate view mode|Wed: 17 calls o",
          (m.group(1) if m else proc.stdout[-500:] + proc.stderr[-500:]))

    # Each terminal frame drawn for real, as the web adapter draws it: the dark terminal window alone,
    # from the fixture, at exactly the frame's width, at the top left with nothing around it (#1413).
    tprobe = tsrc.replace("</body></html>", """<script>
var out = [], left = 2;
[["t1", 640], ["t2", 820]].forEach(function (pair) {
  var f = document.createElement("iframe");
  f.style.cssText = "width:" + pair[1] + "px;height:500px;border:0";
  f.onload = function () {
    var d = f.contentDocument, slot = d.getElementById("dr-slot"), win = slot && slot.querySelector(".term-window");
    var r = win ? win.getBoundingClientRect() : null;
    out.push(pair[0] + ":" + [d.body.firstElementChild === slot ? "bare" : "around",
             win ? "window" : "nowindow", r ? r.width + "x" + r.left + "," + r.top : "-",
             win ? getComputedStyle(win).backgroundColor : "-",
             slot && slot.textContent.indexOf("Work has more room  5h 12%, week 30%") >= 0 ? "drawn" : "notdrawn"].join("|"));
    if (--left === 0) {
      var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.sort().join(";"); document.body.append(pre);
    }
  };
  f.srcdoc = designFrameDocument(pair[0]);
  document.body.append(f);
});
</script></body></html>""")
    with open(os.path.join(T, "tprobe.html"), "w", encoding="utf-8") as fh:
        fh.write(tprobe)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                           "--dump-dom", "file://" + os.path.join(T, "tprobe.html")], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    check("in Chrome, each terminal frame is the terminal window alone, drawn from the fixture at its own width",
          proc.returncode == 0 and m and m.group(1) == ("t1:bare|window|640x0,0|rgb(27, 27, 29)|drawn;"
                                                         "t2:bare|window|820x0,0|rgb(27, 27, 29)|drawn"),
          (m.group(1) if m else proc.stdout[-500:] + proc.stderr[-500:]))

    # The settled page itself, opened as a reader opens it: each frame's builder told it is shown, and a
    # frame whose builder or screenShown threw said right beside that frame, in the builder's own words,
    # and nothing said beside a frame drawn whole (claude-config#1539).
    sprobe = told_src.replace("</body></html>", """<script>
window.addEventListener("load", function () {
  var out = [];
  Array.prototype.forEach.call(document.querySelectorAll("iframe[data-frame]"), function (f) {
    var told = f.contentDocument && f.contentDocument.querySelector(".told");
    var note = f.previousElementSibling && f.previousElementSibling.classList.contains("dr-trouble") ? f.previousElementSibling.textContent : "none";
    out.push(f.dataset.frame + ":" + (told ? told.textContent : "-") + "|" + note);
  });
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.join(";"); document.body.append(pre);
});
</script></body></html>""")
    with open(os.path.join(T, "sprobe.html"), "w", encoding="utf-8") as fh:
        fh.write(sprobe)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                           "--dump-dom", "file://" + os.path.join(T, "sprobe.html")], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    seen = dict(part.split(":", 1) for part in html_unescape(m.group(1)).split(";")) if m and proc.returncode == 0 else {}
    check("in Chrome, a settled frame's builder is told it is shown, and nothing is said beside it",
          seen.get("f1") == "told Tue|none", repr(seen) or proc.stdout[-500:] + proc.stderr[-500:])
    check("a frame whose builder's screenShown throws is said beside that frame, in the builder's own words",
          seen.get("f2", "").startswith("-|") and "screenShown threw" in seen.get("f2", "")
          and "no partner list for Wed" in seen.get("f2", ""), repr(seen))
    check("a frame whose builder throws is said beside that frame too, as the builder throwing",
          seen.get("f3", "").startswith("-|") and "no open calls for Thu" in seen.get("f3", "")
          and "screenShown" not in seen.get("f3", ""), repr(seen))

    # capture-chrome.js, run in a page as Playwright's browser_evaluate would: the page's own rules
    # inlined, its scripts taken out, and a stylesheet it cannot read NAMED, never silently dropped.
    snippet = open(os.path.join(SKILL, "capture-chrome.js"), encoding="utf-8").read()
    write("linked.css", "nav { color: red; }\n")
    cap_page = """<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="linked.css">
<style>header { background: rgb(20, 33, 61); }</style></head>
<body><header>Slate</header><main id="main">x</main><script>window.APP_RAN = 1;</script>
<script>
var run = (%s);
run().then(function (doc) { var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = doc; document.body.append(pre); });
</script></body></html>""" % snippet
    write("capture-probe.html", cap_page)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                           "--dump-dom", "file://" + os.path.join(T, "capture-probe.html")], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    captured = html_unescape(m.group(1)) if m else ""
    check("capture-chrome.js gives a whole page with the page's own rules inlined",
          proc.returncode == 0 and captured.startswith("<!doctype html>") and "rgb(20, 33, 61)" in captured and 'id="main"' in captured,
          captured[:600] or proc.stdout[-600:] + proc.stderr[-300:])
    check("with every script taken out, so the chrome is drawn, never run", "APP_RAN" not in captured, captured[-400:])
    check("naming the stylesheet it could not read, rather than leaving it out silently",
          "NOT inlined" in captured and "linked.css" in captured, captured[:400])

    # A theme the page's boot script stamped on <html> is not kept in the captured chrome
    # (claude-config#2045). The chrome was pinned to whatever theme the capture ran in, while the build
    # follows the signed in person's stored theme, so the score's picture differed on every pixel for a
    # reason outside the slot. The page is served over HTTP here, as a product's is, so the capture can
    # read the markup the server sent and tell a stamped theme from a served one.
    import functools
    import http.server
    import threading

    class _Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass

    theme_server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(_Quiet, directory=T))
    threading.Thread(target=theme_server.serve_forever, daemon=True).start()
    theme_base = "http://127.0.0.1:%d/" % theme_server.server_address[1]

    def capture_of(name, html_tag, boot):
        """The capture of a page whose <html> is html_tag and whose head runs boot, as Playwright's
        browser_evaluate would take it once the page's own scripts have run."""
        write(name, """<!doctype html>%s<head><meta charset="utf-8"><script>%s</script>
<style>header { background: rgb(20, 33, 61); }</style></head>
<body><header>Larkspur</header><main id="main">x</main>
<script>
var run = (%s);
run({csp: ""}).then(function (doc) { var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = doc; document.body.append(pre); });
</script></body></html>""" % (html_tag, boot, snippet))
        url = theme_base + name if not name.startswith("file-") else "file://" + os.path.join(T, name)
        proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                               "--dump-dom", url], capture_output=True, text=True,
                              env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
        m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
        # A Chrome run that failed gives no capture at all, so every check on it fails with its output.
        doc = html_unescape(m.group(1)) if m and proc.returncode == 0 else ""
        # The element's own tag, past the first comment, which names <html> in its text.
        tag = re.search(r"<html\b[^>]*>", re.sub(r"<!--.*?-->", "", doc, flags=re.S))
        note = re.search(r"<!--(.*?)-->", doc, re.S)
        return doc, (tag.group(0) if tag else ""), (note.group(1) if note else ""), proc

    STAMP = ('document.documentElement.setAttribute("data-theme", "light");'
             'document.documentElement.classList.add("dark");'
             'document.documentElement.style.colorScheme = "dark";')
    doc, tag, note, proc = capture_of("theme-stamped.html", '<html lang="en" class="app">', STAMP)
    check("a theme the page's script stamped on <html> is taken out of the captured chrome",
          doc.startswith("<!doctype html>") and "data-theme" not in tag and "dark" not in tag
          and "color-scheme" not in tag and 'class="app"' in tag and 'lang="en"' in tag,
          tag or doc[:400] or proc.stdout[-600:] + proc.stderr[-300:])
    check("and the capture's first comment names the theme it took out",
          'data-theme="light"' in note and "dark" in note and "taken out" in note, note)

    doc, tag, note, proc = capture_of("theme-overridden.html", '<html lang="en" data-theme="light">',
                                      'document.documentElement.setAttribute("data-theme", "dark");')
    check("a theme the server sent and the script changed is put back as the server sent it",
          'data-theme="light"' in tag and "dark" not in tag, tag or proc.stdout[-600:] + proc.stderr[-300:])

    doc, tag, note, proc = capture_of("theme-served.html", '<html lang="en" data-theme="light" class="app">', "")
    check("a theme in the markup the server sent is kept, since the built page is served the same way",
          'data-theme="light"' in tag and 'class="app"' in tag, tag or proc.stdout[-600:] + proc.stderr[-300:])
    check("and the capture's first comment says the chrome is pinned to it, naming it",
          "pinned" in note and 'data-theme="light"' in note and "served" in note, note)

    doc, tag, note, proc = capture_of("file-theme-unknown.html", '<html lang="en">',
                                      'document.documentElement.setAttribute("data-theme", "light");')
    check("where the served markup cannot be read, the theme on <html> is kept",
          'data-theme="light"' in tag, tag or proc.stdout[-600:] + proc.stderr[-300:])
    check("and the first comment says a theme is pinned, names it, and why it could not tell where it came from",
          "pinned" in note and 'data-theme="light"' in note and "could not" in note, note)

    doc, tag, note, proc = capture_of("plain-page.html", '<html lang="en">', "")
    check("a page with no theme on <html> says nothing about a theme",
          "theme" not in note and "pinned" not in note and 'lang="en"' in tag, note + " | " + tag)

    # The Claude in Chrome route (claude-config#2774). Twice a session capturing a production admin
    # page in Dan's Chrome had the page POST a copy of itself to a receiver on 127.0.0.1; the page's
    # content security policy refused it and paged Dan. Given {saveAs}, the capture saves itself as a
    # download (a Blob through an anchor with a download attribute), sends nothing anywhere, and
    # answers with one short line rather than the whole document. The anchor's click is recorded
    # rather than followed, since a headless run has nowhere to save; every fetch, beacon and
    # XMLHttpRequest send that carries a body is recorded too, so a capture that posts is seen.
    write("save-probe.html", """<!doctype html><html lang="en"><head><meta charset="utf-8">
<style>header { background: rgb(20, 33, 61); }</style></head>
<body><header>Larkspur</header><main id="main">x</main>
<script>
var clicked = [], posted = [];
HTMLAnchorElement.prototype.click = function () {
  clicked.push({download: this.download, href: this.href, attached: document.body.contains(this)});
};
var realFetch = window.fetch;
window.fetch = function (url, init) {
  if (init && (init.body || (init.method && String(init.method).toUpperCase() !== "GET"))) posted.push("fetch " + url);
  return realFetch.apply(this, arguments);
};
navigator.sendBeacon = function (u) { posted.push("beacon " + u); return true; };
var realSend = XMLHttpRequest.prototype.send;
XMLHttpRequest.prototype.send = function (body) { if (body) posted.push("xhr"); return realSend.apply(this, arguments); };
var run = (%s);
var out = {};
run({saveAs: "chrome-probe.html", csp: ""}).then(function (said) {
  out.said = said;
  var c = clicked[0] || {};
  out.clicks = clicked.length; out.download = c.download || ""; out.href = (c.href || "").slice(0, 5); out.attached = !!c.attached;
  return c.href ? realFetch(c.href).then(function (r) { return r.text(); }) : "";
}).then(function (body) {
  out.saved = body;
  return run({saveAs: "../elsewhere.html"}).then(function () { out.bad = "accepted"; }, function (e) { out.bad = String(e && e.message || e); });
}).then(function () {
  out.posted = posted; out.clicksAfter = clicked.length;
}, function (e) { out.error = String(e && e.message || e); }).then(function () {
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = JSON.stringify(out); document.body.append(pre);
});
</script></body></html>""" % snippet)
    proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--virtual-time-budget=5000",
                           "--dump-dom", theme_base + "save-probe.html"], capture_output=True, text=True,
                          env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
    m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
    try:
        saved = json.loads(html_unescape(m.group(1))) if m and proc.returncode == 0 else {}
    except ValueError:
        saved = {}
    # An empty result shows Chrome's own output instead, since "{}" alone says nothing about why.
    shown = repr(saved)[:600] if saved else proc.stdout[-600:] + proc.stderr[-300:]
    check("#2774 given saveAs, the capture saves itself as one download of a Blob under that name",
          saved.get("clicks") == 1 and saved.get("download") == "chrome-probe.html" and saved.get("href") == "blob:"
          and saved.get("attached") is True, shown)
    check("#2774 and the file it saves is the whole captured page",
          saved.get("saved", "").startswith("<!doctype html>") and 'id="main"' in saved.get("saved", "")
          and "rgb(20, 33, 61)" in saved.get("saved", ""), shown)
    check("#2774 and it answers with one short line naming the file and its size, never the document",
          saved.get("said", "").startswith("saved chrome-probe.html to the Downloads folder")
          and str(len(saved.get("saved", "").encode("utf-8"))) + " bytes" in saved.get("said", "")
          and "<html" not in saved.get("said", ""), shown)
    check("#2774 and it sends nothing anywhere: no fetch, beacon or XMLHttpRequest carries a body",
          saved.get("posted") == [] and "error" not in saved, shown)
    check("#2774 a saveAs that is not a plain .html file name is refused, saving nothing",
          "saveAs" in saved.get("bad", "") and saved.get("bad") != "accepted" and saved.get("clicksAfter") == 1, shown)
    theme_server.shutdown()

    # The capture reads only what the page's content security policy lets it connect to
    # (claude-config#2894). It reads every font and image its stylesheets name, and the page's own
    # markup, with fetch(), which the policy's connect-src governs; a production page whose policy
    # does not list a font's host refused the read and reported the refusal, the way the loopback post
    # of #2774 paged Dan. Page script cannot read a policy the server sent by header (measured
    # 2026-11-17: no property of the page or its navigation entry carries it), so the caller passes
    # that header as csp, and the capture reads the page's meta policy itself. A policy not given means
    # nothing is read over the network at all. Every read and every refusal the page reports is
    # recorded here, so a capture that trips the policy is seen.
    import http.server as _hs

    class _Policed(_hs.SimpleHTTPRequestHandler):
        """Serves the suite's folder, with a Content-Security-Policy header on the pages named in
        HEADERS, as a production server sends one."""
        HEADERS = {}
        # /hold?<key> answers only once /release?<key> is asked for (or after 40 s). A probe page holds
        # its own load event open with one until its capture has finished, so Chrome dumps the page
        # when the capture is done, in real time. Virtual time cannot wait for it: it does not count a
        # body being read or a FileReader as work, so it raced past a capture of several fonts and
        # fired the probe's stall timer in 3 runs of 8 (measured 2026-11-17).
        HOLDS = {}

        def log_message(self, *args):
            pass

        def do_GET(self):
            route, _, key = self.path.partition("?")
            if route in ("/hold", "/release"):
                held = self.HOLDS.setdefault(key, threading.Event())
                if route == "/release":
                    held.set()
                else:
                    held.wait(40)
                self.send_response(204)
                self.end_headers()
                return
            _hs.SimpleHTTPRequestHandler.do_GET(self)

        def end_headers(self):
            policy = self.HEADERS.get(self.path.split("?")[0].lstrip("/"))
            if policy is not None:
                self.send_header("Content-Security-Policy", policy)
            # A font host lets any page read its fonts, as a real one does, so only the policy decides.
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Cache-Control", "no-store")
            _hs.SimpleHTTPRequestHandler.end_headers(self)

    policed = _hs.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(_Policed, directory=T))
    threading.Thread(target=policed.serve_forever, daemon=True).start()
    own = "http://127.0.0.1:%d/" % policed.server_address[1]
    # A second server on another port is another origin, as a font host is to a product's page. Not the
    # same server named localhost: a read from localhost left the capture unsettled in 1 run of 4
    # (measured 2026-11-17), while this one serves on the address it is reached by.
    font_host = _hs.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(_Policed, directory=T))
    threading.Thread(target=font_host.serve_forever, daemon=True).start()
    port = font_host.server_address[1]
    other = "http://127.0.0.1:%d/" % port
    for font in ("brand.woff2", "brand-bold.woff2"):
        with open(os.path.join(T, font), "wb") as fh:
            fh.write(b"wOF2 not a real font, only its bytes are read")
    with open(os.path.join(T, "mark.svg"), "w", encoding="utf-8") as fh:
        fh.write('<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><rect width="4" height="4"/></svg>')
    HEADER_POLICY = "default-src 'self' 'unsafe-inline'; img-src *; font-src *"

    def policed_page(name, head, runs):
        """A page whose stylesheet names two fonts on another origin and an image on its own. Loaded as
        name?run=N it runs the capture once, with runs[N] as its options, and records every fetch the
        capture calls and every refusal the page's policy reports. One capture per load. Its load event
        is held open by /hold until the capture has finished (see _Policed.HOLDS)."""
        return write(name, """<!doctype html><html lang="en"><head><meta charset="utf-8">%s
<style>@font-face { font-family: Brand; src: url("%sbrand.woff2"); } @font-face { font-family: Brand; font-weight: 700; src: url("%sbrand-bold.woff2"); }
header { background: url("mark.svg"); }</style></head>
<body><header>Larkspur</header><main id="main">x</main>
<script>
var holdKey = location.pathname.slice(1) + location.search;
// An iframe, never an image: the capture reads every image, and would wait on its own hold.
document.write('<iframe title="hold" src="/hold?' + holdKey + '"></iframe>');
var refused = [], fetched = [], said = false;
document.addEventListener("securitypolicyviolation", function (e) {
  if (e.blockedURI.indexOf("own-beacon") < 0) refused.push(e.violatedDirective + " " + e.blockedURI);
});
var realFetch = window.fetch;
// The page's own script trips its policy while the capture is reading an image that fails for another
// reason (it is not there), as a product's analytics can: that refusal is the page's, and must neither
// stop the capture's reads nor be named as the capture's.
window.fetch = function (url) {
  fetched.push(String(url));
  if (String(url).indexOf("gone.png") >= 0) realFetch("%sown-beacon").catch(function () {});
  return realFetch.apply(this, arguments);
};
var run = (%s);
var opts = (%s)[Number(new URLSearchParams(location.search).get("run"))];
// A run that never settles is reported as stalled, with what it had recorded, rather than leaving the
// probe out of the page and the checks to say nothing about why.
var say = function (r) {
  if (said) return; said = true;
  r.refused = refused.slice(); r.fetched = fetched.slice();
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = JSON.stringify(r); document.body.append(pre);
  realFetch("/release?" + holdKey);
};
setTimeout(function () { say({stalled: "the capture had not settled after 30 s"}); }, 30000);
run(opts).then(function (doc) { return {doc: doc}; }, function (e) { return {threw: String(e && e.message || e)}; })
  .then(function (r) { setTimeout(function () { say(r); }, 100); });
</script></body></html>""" % (head, other, other, other, snippet, json.dumps(runs)))

    def policed_run(name, n):
        """What the capture did on one load of a page policed_page wrote, and what to show when it failed."""
        proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox",
                               "--dump-dom", own + name + "?run=%d" % n], capture_output=True, text=True,
                              env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
        m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
        try:
            got = json.loads(html_unescape(m.group(1))) if m and proc.returncode == 0 else {}
        except ValueError:
            got = {}
        return got, (repr(got)[:900] if got else proc.stdout[-600:] + proc.stderr[-300:])

    def first_comment(doc):
        m = re.search(r"<!--(.*?)-->", doc or "", re.S)
        return m.group(1) if m else ""

    # A policy sent by header: the caller passes it, then passes none, then passes Playwright's
    # nothing, then passes one that is not the page's (the failure path: the page refuses a read).
    _Policed.HEADERS["policed-header.html"] = HEADER_POLICY
    policed_page("policed-header.html", '<style>.gone { background: url("gone.png"); }</style>',
                 [{"csp": HEADER_POLICY}, {}, None, {"csp": ""}, {"csp": 7}])
    (given, shown), (none, _), (bare, _), (wrong, _), (junk, _) = [policed_run("policed-header.html", n) for n in range(5)]
    note = first_comment(given.get("doc"))
    check("#2894 given the page's header policy, the capture reads nothing that policy refuses: no refusal is reported",
          given.get("refused") == [] and "doc" in given and not any(other in u for u in given.get("fetched", [])), shown)
    check("#2894 and it still reads what the policy allows: the page's own image and its served markup",
          "data:image/svg+xml" in given.get("doc", "") and own + "policed-header.html?run=0" in given.get("fetched", [])
          and "could not be read" not in note and "REFUSED" not in note and "refused" not in note
          and own + "gone.png (HTTP 404)" in note, note or shown)
    check("#2894 and it names the font it did not read, saying the page's policy does not allow connecting to it",
          "NOT inlined" in note and other + "brand.woff2" in note and "content security policy" in note
          and "does not allow" in note, note or shown)
    for label, r in (("given no csp", none), ("called with nothing, as Playwright calls it", bare)):
        n = first_comment(r.get("doc"))
        check("#2894 %s, the capture reads nothing over the network at all, so nothing can be refused" % label,
              r.get("fetched") == [] and r.get("refused") == [] and (r.get("doc") or "").startswith("<!doctype html>"),
              repr(r)[:600] or shown)
        check("#2894 %s, its first comment says the policy was not given and names what was not read" % label,
              "not given" in n and "csp" in n and other + "brand.woff2" in n and own + "mark.svg" in n, n or shown)
    wn = first_comment(wrong.get("doc"))
    check("#2894 given a policy that is not the page's, a read the page refuses is named in the first comment",
          len(wrong.get("refused", [])) >= 1 and "REFUSED" in wn and other + "brand.woff2" in wn, wn or repr(wrong)[:600])
    check("#2894 and the capture stops reading at the first refusal, so one wrong policy is one report, never one per asset",
          len(wrong.get("refused", [])) == 1, repr(wrong)[:600])
    check("#2894 a csp that is not text is refused before anything is read",
          "csp" in junk.get("threw", "") and junk.get("fetched") == [], repr(junk)[:600])

    # A policy in the page's own meta tag is read by the capture itself, whatever the caller passed.
    policed_page("policed-meta.html", """<meta http-equiv="Content-Security-Policy" content="connect-src 'self'">""",
                 [{"csp": ""}])
    r, shown = policed_run("policed-meta.html", 0)
    n = first_comment(r.get("doc"))
    check("#2894 a policy in the page's meta tag is obeyed too: its refused host is not read, and nothing is reported",
          r.get("refused") == [] and not any(other in u for u in r.get("fetched", [])) and other + "brand.woff2" in n
          and "data:image/svg+xml" in r.get("doc", ""), n or shown)

    # A policy that lists the font's host lets the capture read it: the rule follows the policy, it
    # does not simply refuse every other origin.
    _Policed.HEADERS["policed-allowed.html"] = "connect-src 'self' http://127.0.0.1:%d" % port
    policed_page("policed-allowed.html", "", [{"csp": "connect-src 'self' http://127.0.0.1:%d" % port}])
    r, shown = policed_run("policed-allowed.html", 0)
    check("#2894 a font on a host the policy lists is read and inlined, with nothing reported",
          r.get("refused") == [] and other + "brand.woff2" in r.get("fetched", [])
          and re.search(r'@font-face[^}]*url\("data:', r.get("doc", "")) is not None and other + "brand" not in r.get("doc", "")
          and "NOT inlined" not in first_comment(r.get("doc")), first_comment(r.get("doc")) or shown)

    os.makedirs(os.path.join(T, "css"), exist_ok=True)
    write("css/borders.css", """/* a comment holding a brace } and a quote " and </style> */
:root { --line: rgb(1, 2, 3); --other: rgb(9, 8, 7); --w: 3px; --tw-ring-inset: ; }
@layer reset, base;
#section { border: 1px solid var(--line); border-bottom: none; }
#tab { border: 0 solid var(--line); /* the underline } */ border-bottom-width: var(--w); }
#strong { border: var(--w) solid var(--line) !important; border-left-width: 0 !important; }
#pad { padding: var(--w); padding-left: 9px; }
#whole { border: var(--w) dashed var(--other); }
#pic { border: var(--w) solid var(--line); border-top-width: 1px; background: url("../mark.svg"); }
.twin { border: 2px solid var(--line); border-top-width: 5px; }
.twin { border: 4px dotted var(--other); border-top-width: 5px; }
.w-\\[\\"x\\{\\"\\] { border: var(--w) solid var(--line); border-right-style: dotted; }
#quoted::before { content: "} a: ; {"; border: var(--w) solid var(--line); border-right-width: 1px; }
@media screen { @supports (display: grid) { #media { border: var(--w) solid var(--line); border-left-width: 0; } } }
@media print { #media { border: 9px solid var(--other); border-left-width: 8px; } }
@layer base { #layer { border: var(--w) solid var(--line); border-left-width: 0; } }
#nest { color: rgb(4, 5, 6); & b { border: var(--w) solid var(--line); border-left-width: 0; } }
@keyframes drawn { from, to { border: var(--w) solid var(--line); border-left-width: 1px; } }
#moving { animation: drawn 1s infinite paused; }
#removed { border: var(--w) solid var(--line); border-left-width: 0; }
""")
    write("css/unclosed.css", "#section { border: var(--w) solid var(--line); border-left-width: 0")
    write("css/imported.css", "#imported { border: 3px solid rgb(1, 2, 3); border-left-width: 0; }\n")
    write("css/twins.css", ".twin { border: 2px solid var(--line); border-top-width: 5px; }\n"
                           ".twin { border: 4px dotted var(--other); border-top-width: 5px; }\n")
    BORDER_BODY = "".join(
        "<p %s><b>x</b></p>" % attr for attr in
        ['id="section"', 'id="tab"', 'id="strong"', 'id="pad"', 'id="whole"', 'id="pic"', 'id="twin" class="twin"',
         "id=\"escaped\" class='w-[\"x{\"]'", 'id="quoted"', 'id="media"', 'id="layer"', 'id="nest"', 'id="moving"',
         'id="removed"', 'id="imported"', 'id="inline"', 'id="added"', 'id="speedy"'])

    def border_run(name, head, script, options, body=BORDER_BODY, tag='<html lang="en">'):
        ids = re.findall(r'\bid="([a-z]+)"', tag + body)
        write(name, """<!doctype html>%s<head><meta charset="utf-8">%s</head><body>%s
<script>
var holdKey = location.pathname.slice(1);
document.write('<iframe title="hold" src="/hold?' + holdKey + '"></iframe>');
var refused = [], fetched = [], realFetch = window.fetch;
document.addEventListener("securitypolicyviolation", function (e) { refused.push(e.violatedDirective + " " + e.blockedURI); });
window.fetch = function (url) { fetched.push(String(url)); return realFetch.apply(this, arguments); };
var ids = %s;
function drawn(doc) {
  var out = {};
  ids.forEach(function (id) {
    var el = doc.getElementById(id);
    [["", el, null], [" b", el.querySelector("b"), null], ["::before", el, "::before"]].forEach(function (t) {
      var style = doc.defaultView.getComputedStyle(t[1], t[2]);
      [].forEach.call(style, function (p) {
        if (p !== "background-image" && /^(border|padding|background|outline|color|content|line-height|text-emphasis|-webkit-text-stroke)/.test(p)) out[id + t[0] + " " + p] = style.getPropertyValue(p);
      });
    });
  });
  return out;
}
var said = false;
function say(r) {
  if (said) return; said = true;
  r.fetched = fetched;
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = JSON.stringify(r); document.body.append(pre);
  realFetch("/release?" + holdKey);
}
setTimeout(function () { say({stalled: "the capture had not settled after 30 s"}); }, 30000);
var run = (%s);
window.addEventListener("DOMContentLoaded", function () {
  refused.length = 0;
  Promise.resolve((function () { %s })()).then(function () { return run(%s); }).then(function (doc) {
    setTimeout(function () {
      var byCapture = refused.slice(), frame = document.createElement("iframe");
      frame.onload = function () { say({doc: doc, refused: byCapture, live: drawn(document), captured: drawn(frame.contentDocument)}); };
      frame.srcdoc = doc.replace(/<iframe title="hold"[^>]*><\\/iframe>/, "");
      document.body.append(frame);
    }, 100);
  }).catch(function (e) { say({threw: String(e && e.stack || e)}); });
});
</script></body></html>""" % (tag, head, body, json.dumps(ids), snippet, script, json.dumps(options)))
        proc = subprocess.run(["bash", HEADLESS_DOM, "--headless", "--disable-gpu", "--no-sandbox", "--dump-dom", own + name],
                              capture_output=True, text=True,
                              env=dict(os.environ, HEADLESS_DOM_CHROME=TEST_CHROME, HEADLESS_DOM_DEADLINE="60"))
        m = re.search(r'<pre id="PROBE">(.*?)</pre>', proc.stdout, re.S)
        try:
            got = json.loads(html_unescape(m.group(1))) if m and proc.returncode == 0 else {}
        except ValueError:
            got = {}
        return got, (repr(got)[:900] if got else proc.stdout[-600:] + proc.stderr[-300:])

    def drawn_apart(got, *ids):
        live, capd = got.get("live", {}), got.get("captured", {})
        return ["%s: live %s, captured %s" % (k, live[k], capd.get(k)) for k in sorted(live)
                if live[k] != capd.get(k) and re.split(r"[ :]", k)[0] in ids]

    LINKED = '<link rel="stylesheet" href="css/borders.css">'
    got, shown = border_run("borders.html", '<style>@import url("css/imported.css"); '
                            '#inline { border: var(--w) solid var(--line); border-left-width: 0; }</style>'
                            + LINKED + "<style></style>", """
  var own = document.styleSheets[0], linked = document.styleSheets[1], empty = document.styleSheets[2];
  own.insertRule("#added { border: 2px solid rgb(7, 7, 7); }", own.cssRules.length);
  empty.insertRule("#speedy { border: 3px solid rgb(6, 6, 6); }", 0);
  linked.deleteRule([].findIndex.call(linked.cssRules, function (r) { return r.selectorText === "#removed"; }));
""", {"csp": ""})
    live = got.get("live", {})
    note = first_comment(got.get("doc"))
    WIDTHS = {"section": "1px", "strong": "3px", "pic": "1px", "twin": "5px", "escaped": "3px", "quoted::before": "3px",
              "media": "3px", "layer": "3px", "nest b": "3px", "moving": "3px", "imported": "3px", "inline": "3px",
              "added": "2px", "speedy": "3px", "removed": "0px"}
    seen_widths = {k: live.get(k + " border-top-width") for k in WIDTHS}
    check("#5754 the live page draws every border this compares, so an unstyled page cannot pass",
          seen_widths == WIDTHS and live.get("tab border-bottom-width") == "3px", repr(seen_widths) + "\n" + shown)
    for what, ids in (
            ("a section rule and a tab underline set through a variable, with one side set apart", ("section", "tab")),
            ("an important border, a padding and a border beside a picture, set through a variable", ("strong", "pad", "pic")),
            ("two rules the browser reads back as the same text, from two different variables", ("twin",)),
            ("an escaped class name and a string that both hold a brace", ("escaped", "quoted")),
            ("a border inside @media, @supports, @layer, a nested rule and @keyframes", ("media", "layer", "nest", "moving")),
            ("a border in the page's own <style> element", ("inline",)),
            ("what was kept before: a whole border, an imported stylesheet, rules a script added, and one it removed left out",
             ("whole", "imported", "added", "speedy", "removed"))):
        apart = drawn_apart(got, *ids)
        check("#5754 the capture draws the same as the live page: " + what, bool(live) and not apart, "\n".join(apart) or shown)
    check("#5754 a capture that kept every border names none, an empty custom property included",
          "every stylesheet, font and image inlined" in note and "NOT inlined" not in note, note or shown)
    check("#5754 the picture a repaired rule names is still inlined, read from the stylesheet's own folder",
          own + "mark.svg" in got.get("fetched", []) and "../mark.svg" not in got.get("doc", ""), shown)
    check("#5754 no comment from the stylesheet's source is carried into the capture",
          "a comment holding" not in got.get("doc", "a comment holding"), shown)

    got, shown = border_run("borders-by-script.html", LINKED + "<style></style>", """
  var linked = document.styleSheets[0], empty = document.styleSheets[1];
  empty.insertRule("#speedy { border: var(--w) solid var(--line); border-left-width: 0; }", 0);
  empty.insertRule("@media screen { #added { padding: var(--w); padding-left: 1px; } }", 1);
  [].find.call(linked.cssRules, function (r) { return r.selectorText === "#section"; }).style.borderLeftWidth = "7px";
""", {"csp": ""})
    note = first_comment(got.get("doc"))
    check("#5754 a rule a script wrote, still read back empty, is named in the first comment with its properties and why",
          "NOT inlined" in note and "#speedy" in note and "border-top-width" in note and "an inline stylesheet" in note
          and "@media screen #added" in note and "padding-top" in note and "#section" in note
          and own + "css/borders.css" in note and "source" in note, note or shown)
    check("#5754 and only the rules still empty are named, the rest of that stylesheet being kept",
          bool(got.get("live")) and "#tab" not in note and "#media" not in note and "--tw-ring-inset" not in note
          and not drawn_apart(got, "tab", "media", "twin"), note or shown)

    got, shown = border_run("borders-no-csp.html", LINKED, "", {})
    note = first_comment(got.get("doc"))
    check("#5754 given no csp, the stylesheet's source is not read, and each rule left empty is named with why",
          got.get("fetched") == [] and "#section" in note and "#tab" in note and "@keyframes drawn" in note
          and "border-top-width" in note and "no csp given" in note and "#whole" not in note, note or shown)

    got, shown = border_run("borders-twins.html", '<link rel="stylesheet" href="css/twins.css">',
                            "document.styleSheets[0].deleteRule(0);", {"csp": ""})
    note = first_comment(got.get("doc"))
    check("#5754 a rule that could be either of two source rules is named, never given the wrong one's border",
          ".twin" in note and "border-left-width" in note and "solid var(--line)" not in got.get("doc", "solid var(--line)"),
          note or shown)

    got, shown = border_run("borders-unclosed.html", '<link rel="stylesheet" href="css/unclosed.css">'
                            "<style>:root { --line: rgb(1, 2, 3); --w: 3px; } #tab { border: 5px solid; }</style>", "", {"csp": ""})
    note = first_comment(got.get("doc"))
    check("#5754 a source rule its file never closed is named, and never swallows the rules after it",
          "#section" in note and got.get("captured", {}).get("tab border-top-width") == "5px"
          and not drawn_apart(got, "tab"), note or shown)

    STRICT = "style-src 'self'; connect-src 'self'"
    _Policed.HEADERS["borders-strict.html"] = STRICT
    got, shown = border_run("borders-strict.html", LINKED, "", {"csp": STRICT})
    check("#5754 under a policy that allows no inline style, the repair is made and trips no refusal",
          "border: 1px solid var(--line)" in got.get("doc", "") and "NOT inlined" not in first_comment(got.get("doc"))
          and got.get("refused") == [], repr(got.get("refused")) + "\n" + shown)

    RELEASE_ONLY = "connect-src %srelease" % own
    _Policed.HEADERS["borders-refused.html"] = RELEASE_ONLY
    got, shown = border_run("borders-refused.html", LINKED, "", {"csp": RELEASE_ONLY})
    note = first_comment(got.get("doc"))
    check("#5754 where the policy does not allow reading the stylesheet's source, it is never read and its rules are named",
          got.get("fetched") == [] and got.get("refused") == [] and "#section" in note and "border-top-width" in note
          and "does not allow" in note, note or shown)

    def cells(*ids):
        return "".join('<p id="%s"><b>x</b></p>' % one for one in ids)

    def top_widths(got, *ids):
        return {one: got.get("live", {}).get(one + " border-top-width") for one in ids}

    def says_all_inlined(note):
        return "NOT inlined" not in note and "inlined" in note

    os.makedirs(os.path.join(T, "css", "deep"), exist_ok=True)
    write("css/outer.css", '@import url("deep/inner.css");\n#outer { border: 2px solid rgb(1, 2, 3); }\n')
    write("css/deep/inner.css", '#inner { border: var(--w) solid var(--line); border-left-width: 0; background: url("../../mark.svg"); }\n'
                                "#outer { border: 8px solid rgb(8, 8, 8); }\n")
    write("css/high.css", "#layered { border: 4px solid rgb(4, 4, 4); }\n")
    write("css/low.css", "#layered { border: 6px solid rgb(6, 6, 6); }\n")
    write("css/anon.css", "#anon { border: 7px solid rgb(7, 7, 7); }\n")
    write("css/print.css", "#printed { border: 9px solid rgb(9, 9, 9); }\n")
    write("css/screen.css", "#screened { border: 5px solid rgb(5, 5, 5); }\n")
    write("css/unmet.css", "#unmet { border: 9px solid rgb(9, 9, 9); }\n")
    write("css/muted.css", "#muted { border: 6px solid rgb(6, 6, 6); }\n")
    got, shown = border_run("styles-imported.html", """<style>:root { --line: rgb(1, 2, 3); --w: 3px; }
#printed, #unmet, #anon { border: 1px solid rgb(1, 1, 1); }</style>
<style>@layer low, high; @import url("css/outer.css"); @import url("css/high.css") layer(high);
@import url("css/low.css") layer(low); @import url("css/anon.css") layer; @import url("css/print.css") print;
@import url("css/screen.css") supports(display: grid) screen and (min-width: 10px);
@import url("css/unmet.css") supports(display: zork); @import url("css/muted.css");
#own { border: 2px solid rgb(2, 2, 2); }</style>""",
                            "[].forEach.call(document.styleSheets[1].cssRules, function (rule) { "
                            "if (/muted/.test(rule.href)) rule.styleSheet.disabled = true; });", {"csp": ""},
                            body=cells("outer", "inner", "layered", "anon", "printed", "screened", "unmet", "own", "muted"))
    note = first_comment(got.get("doc"))
    want = {"outer": "2px", "inner": "3px", "layered": "4px", "anon": "1px", "printed": "1px", "screened": "5px", "unmet": "1px",
            "own": "2px"}
    check("#5874 the live page draws what each import gives it, so an unstyled page cannot pass", top_widths(got, *want) == want,
          repr(top_widths(got, *want)) + "\n" + shown)
    for what, ids in (("an import in the page's second stylesheet, and one nested inside it", ("outer", "inner")),
                      ("imports into named layers and an unnamed one", ("layered", "anon")),
                      ("an import for screens, one for print and one whose supports() is not met", ("screened", "printed", "unmet")),
                      ("an imported stylesheet a script set disabled on, as this Chrome draws it", ("muted",)),
                      ("the importing stylesheet's own rules", ("own",))):
        apart = drawn_apart(got, *ids)
        check("#5874 the capture draws the same as the live page: " + what, bool(got.get("live")) and not apart,
              "\n".join(apart) or shown)
    check("#5874 no import is left in the copy, and a picture an imported stylesheet names is read from its own folder",
          "@import" not in got.get("doc", "@import") and own + "mark.svg" in got.get("fetched", [])
          and "../../mark.svg" not in got.get("doc", ""), note or shown)
    check("#5874 with every import copied, the note says every stylesheet is inlined and names nothing",
          "every stylesheet, font and image inlined" in note and "NOT inlined" not in note, note or shown)

    write("css/spaced.css", "@namespace svg url(http://www.w3.org/2000/svg);\n#spaced { border: 3px solid rgb(3, 3, 3); }\n")
    write("css/far.css", '@import url("farther.css") screen;\n#far { border: 3px solid rgb(3, 3, 3); background: url("../mark.svg"); }\n')
    write("css/farther.css", "#farther { border: 4px solid rgb(4, 4, 4); }\n")
    FAR = '<style>#own { color: rgb(2, 2, 2); }</style><style>@import url("%scss/far.css"); @import url("css/spaced.css");</style>' % other
    got, shown = border_run("styles-far.html", FAR, "", {"csp": ""}, body=cells("far", "farther", "spaced"))
    note = first_comment(got.get("doc"))
    check("#5874 an import from another origin, whose rules the page cannot read, is copied from its source where that can be read",
          top_widths(got, "far", "spaced") == {"far": "3px", "spaced": "3px"} and not drawn_apart(got, "far", "spaced")
          and other + "mark.svg" in got.get("fetched", []), "\n".join(drawn_apart(got, "far", "spaced")) or shown)
    check("#5874 and what that source imports in turn is named, never silently left out",
          top_widths(got, "farther") == {"farther": "4px"} and "NOT inlined" in note and "farther.css" in note
          and other + "css/far.css" in note, note or shown)
    check("#5874 a namespace an imported stylesheet declares is named, since the joined copy cannot hold it",
          "@namespace svg" in note and own + "css/spaced.css" in note, note or shown)
    got, shown = border_run("styles-far-no-csp.html", FAR, "", {}, body=cells("far", "farther", "spaced"))
    note = first_comment(got.get("doc"))
    check("#5874 given no csp, that import is not read and is named with why, while the page's own is still copied",
          got.get("fetched") == [] and "NOT inlined" in note and other + "css/far.css" in note and "no csp given" in note
          and bool(got.get("live")) and not drawn_apart(got, "spaced"), note or shown)

    write("css/off.css", "#linkoff { border: 9px solid rgb(9, 9, 9); }\n")
    write("css/alternate.css", "#alternate { border: 9px solid rgb(9, 9, 9); }\n")
    write("css/chosen.css", "#chosen { border: 5px solid rgb(5, 5, 5); }\n")
    got, shown = border_run("styles-off.html", """<style>p { border: 1px solid rgb(1, 1, 1); }</style>
<style>#styleoff { border: 9px solid rgb(9, 9, 9); }</style><link rel="stylesheet" href="css/off.css">
<link rel="stylesheet" href="%scss/print.css">
<style media="print">#printed { border: 9px solid rgb(9, 9, 9); }</style>
<style media="screen">#screened { border: 5px solid rgb(5, 5, 5); }</style>
<style title="Usual">#usual { border: 5px solid rgb(5, 5, 5); }</style>
<style title="Other">#other { border: 9px solid rgb(9, 9, 9); }</style>
<style title="Usual" media="print">#usual { border: 9px solid rgb(9, 9, 9); }</style>
<style title="Other" media="print">#usual { border: 8px solid rgb(8, 8, 8); }</style>
<link rel="alternate stylesheet" title="Spare" href="css/alternate.css">
<link rel="alternate stylesheet" title="Chosen" href="css/chosen.css">""" % other, """
  document.styleSheets[1].disabled = true; document.styleSheets[2].disabled = true; document.styleSheets[3].disabled = true;
  var chosen = document.querySelector('link[title="Chosen"]'); chosen.disabled = true; chosen.disabled = false;
  return new Promise(function (ready) {
    (function look() {
      var links = [].slice.call(document.querySelectorAll("link"));
      var on = getComputedStyle(document.getElementById("chosen")).borderTopWidth === "5px";
      if (on && links.every(function (link) { return link.sheet; })) ready(); else setTimeout(look, 20);
    })();
  });
""", {"csp": ""}, body=cells("styleoff", "linkoff", "printed", "screened", "usual", "other", "alternate", "chosen"))
    note = first_comment(got.get("doc"))
    want = {"styleoff": "1px", "linkoff": "1px", "printed": "1px", "screened": "5px", "usual": "5px", "other": "1px",
            "alternate": "1px", "chosen": "5px"}
    check("#5874 the live page draws with only the stylesheets it has on", top_widths(got, *want) == want,
          repr(top_widths(got, *want)) + "\n" + shown)
    for what, ids in (("stylesheets a script switched off", ("styleoff", "linkoff")),
                      ("a stylesheet for print beside one for screens", ("printed", "screened")),
                      ("a titled set that is not the one in use, and an alternate stylesheet", ("other", "alternate")),
                      ("the titled set in use, and an alternate a script switched on", ("usual", "chosen"))):
        apart = drawn_apart(got, *ids)
        check("#5874 the capture draws the same as the live page: " + what, bool(got.get("live")) and not apart,
              "\n".join(apart) or shown)
    check("#5874 the note names each stylesheet left out for being switched off, one it could not have read included",
          says_all_inlined(note) and "every stylesheet, font" not in note
          and all(part in note for part in (own + "css/off.css", other + "css/print.css", own + "css/alternate.css",
                                            "an inline stylesheet (", 'titled "Other"'))
          and "css/chosen.css" not in note, note or shown)
    check("#5874 a titled stylesheet in use whose media does not match this window is kept inside its media, and one not in use is not",
          re.search(r"@media print \{\s*#usual \{ border: 9px", got.get("doc", "")) is not None and 'titled "Usual"' not in note
          and "border: 8px" not in got.get("doc", "border: 8px"), note or shown)
    check("#5874 finding out which titled stylesheets are on leaves nothing behind in the copy",
          "capture-chrome-on" not in got.get("doc", "capture-chrome-on"), shown)

    ATTACHED = """
  var attach = function (text, options) { var made = new CSSStyleSheet(options || {}); made.replaceSync(text); return made; };
"""
    got, shown = border_run("styles-attached.html", "<style>p { border: 1px solid rgb(1, 1, 1); } #both { border: 2px solid rgb(2, 2, 2); }</style>",
                            ATTACHED + """
  var off = attach("#attachedoff { border: 9px solid rgb(9, 9, 9); }"); off.disabled = true;
  document.adoptedStyleSheets = [attach("#both, #attached { border: 4px solid rgb(4, 4, 4); } #attached { background: url(mark.svg); }"),
    attach("#attachedprint { border: 9px solid rgb(9, 9, 9); }", {media: "print"}), off];
""", {"csp": ""}, body=cells("both", "attached", "attachedprint", "attachedoff"))
    note = first_comment(got.get("doc"))
    want = {"both": "4px", "attached": "4px", "attachedprint": "1px", "attachedoff": "1px"}
    apart = drawn_apart(got, *want)
    check("#5874 the capture draws the same as the live page: stylesheets attached from script, after the page's own",
          top_widths(got, *want) == want and not apart, "\n".join(apart) or shown)
    check("#5874 a picture an attached stylesheet names is inlined, and one switched off is named as left out",
          own + "mark.svg" in got.get("fetched", []) and says_all_inlined(note) and "a stylesheet attached from script" in note,
          note or shown)
    got, shown = border_run("styles-shadow.html", "<style>:root { --line: rgb(1, 2, 3); }</style>", ATTACHED + """
  document.adoptedStyleSheets = [attach("#scripted { border: 1px solid var(--line); border-left-width: 0; }")];
  document.querySelectorAll("x-card").forEach(function (host) {
    var shade = host.attachShadow({mode: "open"}); shade.innerHTML = "<i>inside</i>";
    shade.adoptedStyleSheets = [attach("i { border: 2px solid red; }")];
  });
""", {"csp": ""}, body=cells("scripted") + "<x-card></x-card><x-card></x-card>")
    note = first_comment(got.get("doc"))
    check("#5874 what the copy cannot carry of a shadow root, its attached stylesheets included, is named",
          "NOT inlined" in note and "<x-card>" in note and "the open shadow root of" in note, note or shown)
    check("#5874 a rule in an attached stylesheet that reads back empty is named, there being no source to read",
          "#scripted" in note and "a stylesheet attached from script" in note and "border-top-width" in note, note or shown)

    SIDED = "border: 1px solid var(--line); border-bottom: none"
    FORMS = (
        ("served", "as the server sent it, no script touching it", ' style="%s"' % SIDED, ""),
        ("touched", "as the server sent it, a script then setting another property", ' style="%s"' % SIDED, 'el.style.color = "red";'),
        ("scripted", "a border and then one side set by a script", "",
         'el.style.border = "1px solid var(--line)"; el.style.borderBottom = "none";'),
        ("spelled", "both written by a script as cssText", "", 'el.style.cssText = "%s";' % SIDED),
        ("attribute", "both written by a script as the attribute", "", 'el.setAttribute("style", "%s");' % SIDED),
        ("important", "an important border and side set by a script", "",
         'el.style.setProperty("border", "1px solid var(--line)", "important"); el.style.setProperty("border-bottom", "none", "important");'),
        ("widths", "a width for every side set through a variable, then one side", ' style="border-style: solid"',
         'el.style.borderWidth = "var(--w)"; el.style.borderTopWidth = "1px";'),
        ("beside", "as the server sent it, beside a picture that is inlined into the attribute",
         ' style="background: url(mark.svg); %s"' % SIDED, ""),
        ("tinted", "as the server sent it, a picture beside a variable and then its color set apart",
         ' style="background: url(mark.svg) var(--tint); background-color: red"', ""),
        ("sized", "a font through a variable, then its weight, over a child of another size", "",
         'el.style.font = "var(--font)"; el.style.fontWeight = "700";'),
        ("dotted", "emphasis marks through a variable, then their style, over a child of another color", "",
         'el.style.textEmphasis = "var(--marks)"; el.style.textEmphasisStyle = "circle";'),
        ("stroked", "a text stroke through a variable, then its width, over a child of another color", "",
         'el.style.webkitTextStroke = "var(--stroke)"; el.style.webkitTextStrokeWidth = "2px";'),
        ("plain", "a border with no variable and then one side", "",
         'el.style.border = "1px solid rgb(5, 5, 5)"; el.style.borderBottom = "none";'),
        ("whole", "one whole border through a variable", "", 'el.style.border = "1px solid var(--line)";'),
        ("spread", "a padding and a margin through a variable, then one side", "",
         'el.style.padding = "var(--w)"; el.style.paddingTop = "9px"; el.style.margin = "var(--auto)"; el.style.marginTop = "5px";'),
    )
    got, shown = border_run("styles-inline.html",
                            "<style>:root { --line: rgb(1, 2, 3); --w: 3px; --auto: 0 auto; --tint: repeat-x; --font: 10px/2 monospace; --marks: dot; --stroke: 1px; } #sized b { font-size: 30px; } #dotted b, #stroked b { color: rgb(200, 0, 0); } p { border: 9px solid rgb(9, 9, 9); } "
                            "#important { border: 8px solid rgb(8, 8, 8) !important; }</style>",
                            "var el;\n" + "\n".join('el = document.getElementById("%s"); %s' % (one, run) for one, _, _, run in FORMS), {"csp": ""},
                            body="".join('<p id="%s"%s><b>x</b></p>' % (one, attr) for one, _, attr, _ in FORMS)
                            + '<p id="pictured" style="background: url(mark.svg)"><b>x</b></p>')
    note = first_comment(got.get("doc"))
    for one, what, _, _ in FORMS:
        apart = drawn_apart(got, one)
        check("#5874 a style attribute draws the same in the copy as on the live page: " + what,
              one + " border-top-width" in got.get("live", {}) and not apart, "\n".join(apart) or shown)
    spread = "".join(re.findall(r'<p id="spread"[^>]*>', got.get("doc", "")))
    check("#5874 a margin kept that way is kept as the page has it, never as the pixels it came to at this width",
          'margin: 5px auto 0px;">' in spread, spread or shown)
    check("#5874 the note says which values were written into style attributes as drawn, and on how many elements",
          says_all_inlined(note) and "style attribute of 11 elements hold" in note and "border-top-width" in note
          and "margin-right" in note, note or shown)
    check("#5874 a picture a style attribute names is inlined too, so the note's every image is so",
          own + "mark.svg" in got.get("fetched", []) and "url(mark.svg)" not in got.get("doc", "url(mark.svg)"), shown)
    tinted = "".join(re.findall(r'<p id="tinted"[^>]*>', got.get("doc", "")))
    check("#5874 so is one written beside a variable, where the browser reads the address back empty",
          "data:image/svg+xml" in tinted, tinted or shown)

    got, shown = border_run("styles-repeated.html", "<style>#one { background: url(mark.svg); }</style>", "", {"csp": ""},
                            body="".join('<p id="%s" style="background: url(%s)"><b>x</b></p>' % (one, name) for one, name in
                                         (("one", "mark.svg"), ("two", "mark.svg"), ("three", "lost.svg"), ("four", "lost.svg"))))
    note = first_comment(got.get("doc"))
    reads = {name: got.get("fetched", []).count(own + name) for name in ("mark.svg", "lost.svg")}
    check("#5874 a picture many elements name is read once, and one that cannot be read is named once",
          reads == {"mark.svg": 1, "lost.svg": 1} and note.count("lost.svg") == 1, repr(reads) + "\n" + (note or shown))

    got, shown = border_run("styles-root.html", "<style>:root { --line: rgb(1, 2, 3); }</style>",
                            'document.documentElement.style.colorScheme = "light";', {"csp": ""}, body=cells("under"),
                            tag='<html lang="en" id="root" style="%s">' % SIDED)
    apart = [line for line in drawn_apart(got, "root") if "color-scheme" not in line]
    check("#5874 a border on <html> itself outlasts a theme beside it being taken out of the copy",
          top_widths(got, "root") == {"root": "1px"} and not apart and "taken out" in first_comment(got.get("doc")),
          got.get("doc", shown)[:1500] + "\n" + "\n".join(apart))
    policed.shutdown()
    font_host.shutdown()

# --- a settled frame follows its page's height, as a round's option does (claude-config#1816) --------
# A settled frame was sized once, as it loaded, from its page root's scroll height, which never reads less
# than the frame it sits in, so a short page kept the 400px it started at; a root of h-full height (Slate's)
# reports the frame's own height whatever it holds; and a page that grew after a click stayed clipped. The
# switcher fixed all three for a round's options (#1795); a settled design now sizes its frames by the same
# code, chrome_frame.FRAME_FOLLOWS_PAGE, rather than a copy of it.
write("grow.js", """function buildScreen(variant) {
  var d = document.createElement("div");
  var b = document.createElement("button"); b.textContent = "More"; b.style.cssText = "display:block;height:30px;margin:0;font:inherit";
  var extra = document.createElement("div"); extra.style.cssText = "height:600px;background:#eee"; extra.hidden = true;
  b.addEventListener("click", function () { extra.hidden = !extra.hidden; });
  d.append(b, extra); return d;
}
""")
write("grow.html", """<!doctype html><html><head><meta charset="utf-8"><style>body { margin: 0; } header { height: 40px; }</style></head>
<body><header>Slate</header><main id="main"></main></body></html>
""")
write("hfull.html", """<!doctype html><html class="h-full"><head><meta charset="utf-8"><style>.h-full { height: 100%; } .min-h-screen { min-height: 100vh; } body { margin: 0; } header { height: 40px; }</style></head>
<body class="h-full min-h-screen"><header>Slate</header><main id="main"></main></body></html>
""")
write("loop.html", """<!doctype html><html><head><meta charset="utf-8"><style>body { margin: 0; } header { height: 60px; } main { min-height: 100vh; }</style></head>
<body><header>Slate</header><main id="main"></main></body></html>
""")
GROW_CHROMES = [{"name": name, "captured": name + ".html", "from": "the suite, a page that grows", "slot": "#main", "width": 640}
                for name in ("grow", "hfull", "loop")]
GROW_FRAMES = [{"id": "g", "title": "Grows", "width": 640, "chrome": "grow", "variant": {}},
               {"id": "h", "title": "Full height root", "width": 640, "chrome": "hfull", "variant": {}},
               {"id": "l", "title": "Window tall area", "width": 640, "chrome": "loop", "variant": {}},
               {"id": "x", "title": "Fixed", "width": 640, "height": 300, "chrome": "grow", "variant": {}}]
rc, out, grow_path = make("grow", spec(chrome=None, chromes=GROW_CHROMES, builder="grow.js", styles=None, frames=GROW_FRAMES,
                                       decisions=[{"id": "D1", "decision": "More opens the step", "requirement": "1",
                                                   "frames": ["g"], "check": "main button reads More"}]))
check("a design whose pages grow after a click is written", rc == 0 and os.path.isfile(grow_path), out)
# One sizing for both, never a copy (L613): the switcher and the settled page each take it from
# chrome_frame.py, so neither tool's own source writes a frame's sizing itself.
_copies = [name for name in ("make-switcher.py", "make-settled.py")
           if re.search(r"function drSize\(|function drWatch\(|scrollHeight \+ \"px\"", open(os.path.join(SKILL, name), encoding="utf-8").read())]
check("neither make-switcher.py nor make-settled.py sizes a frame with its own copy of the code", not _copies, repr(_copies))
check("the settled page carries the sizing chrome_frame.py gives the switcher",
      os.path.isfile(grow_path) and "function drSize(frame)" in open(grow_path, encoding="utf-8").read(), out)
# Driven in a real Chrome through Playwright, never a --dump-dom run: headless Chrome under a virtual time
# budget draws almost no frames after load and none after a click, so no ResizeObserver is ever told
# (measured for #1795). Every wait is a count of drawn frames, never a time (L290).
write("grow-probe.mjs", """import { pathToFileURL } from "node:url";
const [capture, design] = process.argv.slice(2);
const { findPlaywright, launchChrome, loadPlaywright } = await import(pathToFileURL(capture).href);
let pw;
try { pw = loadPlaywright(findPlaywright({ repo: process.cwd() })); } catch (e) { console.log("NO-PLAYWRIGHT " + String(e.message || e).split("\\n")[0]); process.exit(0); }
const browser = await launchChrome(pw, "chrome", ["--disable-gpu"]);
try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
  const drawn = (n) => page.evaluate((n) => new Promise((done) => { let k = 0; (function tick() { if (++k >= n) done(); else requestAnimationFrame(tick); })(); }), n);
  const frame = (id) => 'iframe[data-frame="' + id + '"]';
  const height = (id) => page.evaluate((sel) => String(parseFloat(document.querySelector(sel).style.height)), frame(id));
  const fits = (id) => page.evaluate((sel) => { const f = document.querySelector(sel), d = f.contentDocument; return d.documentElement.scrollHeight <= f.clientHeight ? "fits" : "scrolls:" + d.documentElement.scrollHeight + ">" + f.clientHeight; }, frame(id));
  await page.goto(pathToFileURL(design).href);
  await page.waitForFunction(() => Array.prototype.every.call(document.querySelectorAll("iframe[data-frame]"), (f) => !!(f.contentWindow && f.contentWindow.DR_FRAME)), null, { timeout: 60000 });
  for (const id of ["g", "h", "x"]) {
    await page.locator(frame(id)).scrollIntoViewIfNeeded();
    await drawn(20);
    const out = [await height(id)];
    const button = page.frameLocator(frame(id)).locator("#main button");
    await button.click();
    await drawn(20);
    out.push(await height(id), await fits(id));
    await button.click();
    await drawn(20);
    out.push(await height(id));
    console.log("FRAMEGROW " + id + " " + out.join(","));
  }
  await page.locator(frame("l")).scrollIntoViewIfNeeded();
  await drawn(20);
  const first = await height("l");
  await drawn(60);
  console.log("FRAMEGROW l " + first + "," + await height("l"));
} finally {
  await browser.close();
}
""")
if not TEST_CHROME:
    print("SUITE-PART-UNMEASURED no hidden Chrome (%s), so a settled frame following its page's height was not measured" % NO_CHROME_WHY)
elif not shutil.which("node"):
    print("SUITE-PART-UNMEASURED node is not on PATH, so a settled frame following its page's height was not measured")
elif rc == 0:
    proc = subprocess.run(["node", os.path.join(T, "grow-probe.mjs"), os.path.join(SKILL, "score", "capture-web.mjs"), grow_path],
                          capture_output=True, text=True, cwd=T)
    grown = proc.stdout + proc.stderr
    if grown.startswith("NO-PLAYWRIGHT"):
        print("SUITE-PART-UNMEASURED no Playwright to drive Chrome with here (%s), so a settled frame following its page's height was not measured" % grown[:200].strip())
    elif proc.returncode != 0:
        # A probe that crashed (Chrome would not start, a click timed out) is a failure, said with its own
        # words, never a set of heights read as missing.
        check("the probe driving a settled design in Chrome ran to its end", False, "exit %d\n%s" % (proc.returncode, grown[-1500:]))
    else:
        said = dict(re.findall(r"^FRAMEGROW (\w+) (\S+)$", proc.stdout, re.M))
        # 40px of header and a 30px button, then 600px more, then back.
        check("a settled frame is as tall as its page, grows when a click reveals more, holding all of it, and shrinks back",
              said.get("g") == "70,670,fits,70", repr(said) + "\n" + grown[-1500:])
        check("a captured root and body of h-full height (and a min-h-screen body) report their content, so its settled frame follows it",
              said.get("h") == "70,670,fits,70", repr(said))
        # The 400px frame the page starts in and its 60px header, measured once, and then never again: a
        # frame that grew on each of its own resizes reads 60px taller on every frame drawn.
        check("a settled page whose height follows its frame's (min-height: 100vh under a header) settles, never growing on its own resize",
              said.get("l") == "460,460", repr(said))
        check("a settled frame given its own height keeps it, whatever its page does",
              said.get("x") == "300,300,scrolls:670>300,300", repr(said))

shutil.rmtree(T, ignore_errors=True)
print()
print("passed: %d, failed: %d" % (passed, failed))
print("SUITE-RESULT passed=%d failed=%d" % (passed, failed))
sys.exit(1 if failed else 0)
