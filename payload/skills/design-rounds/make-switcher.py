#!/usr/bin/env python3
"""make-switcher.py: build one design round's switcher page.

    python3 make-switcher.py <spec.json> <out.html>

A design round shows several versions of ONE screen, differing in ONE variable,
and lets the person swap between them in place. This writes that page: the tabs,
the keyboard wiring, the readout that says what each option is testing, and a
stage the project's own builder draws the screen into.

It writes NOTHING when it refuses. A switcher with a dead frame, an option with
no reason next to it, or a key badge that is not wired to anything is worse than
no page at all, because each one looks finished.

The spec, with paths resolved against the spec file's own directory:

    {
      "title":       "Ovation, the rail",         the product and surface
      "round":       "Which colour carries it",   the question this round asks
      "asks":        "one or two sentences",      why the round exists (optional)
      "measurement": "72 checks, worst 4.83",     what was measured (optional)
      "builder":     "builder.js",                defines buildScreen(variant)
      "styles":      "screen.css",                optional, inlined
      "chrome":      {...},                       the product's captured chrome, required
                                                  unless "screen" names the shared one or a
                                                  kind with no product page around it
                   | "chromes": [{"name": "edit", ...what "chrome" takes...}, {"name": "view", ...}],
                                                  in place of "chrome", for a round whose options
                                                  belong to different captured pages: each option
                                                  names its own in "chrome" (claude-config#1536),
                                                  read and refused as a settled design's frames are
      "fixture":     "fixture.json",              optional, the data, as window.DESIGN_FIXTURE
      "screen":      "terminal",                  optional, a shared screen from screens/, or the
                                                  kind of a screen with no product page around it:
                                                  "email", "document", "new-product" or "slack"
      "width":       600,                         the width a kind is drawn at, with a kind only
      "project":     "/path/to/the/checkout",     with "slack" only: the project whose CLAUDE.md
                                                  records the app that posts (slack_app.py)
      "app":         "Harbor Alerts",             with "slack" only, where that project records
                                                  more than one app: the one that posts
      "record":      "slack-alerts-record.txt",   with "slack" only, where the project keeps a
                                                  record of what its alerts may do beyond the
                                                  standard: its path from the project's root
      "alertKeys":   ["export-stopped"],          with "record": every alert the project posts
      "variants": [
        {"key": "1", "name": "Espresso",
         "why": "what this option is testing",
         "measured": "the number behind it",      optional
         "chrome": "edit",                        with "chromes" only: the page it is drawn in
         "kind": "alert",                         with "slack" only: the kind of post, as the
                                                  slack-alerts skill names them
         "urgent": false,                         with "slack" only, on an alert and a reminder
         "alert": "export-stopped",               with "record" only: which alert this message is
         "names": ["Reconcile each signature"],   with "slack" only, where a list line shows a name
                                                  somebody typed (a step, a task, a file): each such
                                                  name, as the code was handed it and never words the
                                                  code wrote. A list line that is only one of them is
                                                  left out of the wording's length, and one the
                                                  message does not hold refuses the round
         "message": {"text": "..."}}              with "slack" only: the payload the code sends
      ]
    }

NO STAND INS (Dan, 2026-10-19). A round draws inside the product's REAL chrome, captured from
the product (chrome_frame.py says how, and capture-chrome.js does it), never a copy drawn by
hand: each option is then its own document, the captured page with the round drawn into its
slot, shown in an iframe at the width it was captured at, so its own media queries answer to
that width and nothing in the builder can collide with this page. buildScreen(variant) then
returns what goes in the slot. A spec naming no captured chrome is refused, unless it asks for
a shared screen (the terminal), which is itself the chrome and is drawn on this page, or names
one of the kinds below.

A SCREEN WITH NO PRODUCT PAGE AROUND IT (Dan, 2026-10-20, claude-config#1393: "allow named kinds"): an
email, a document (a PDF, an invoice export) or a new product whose page does not exist yet names its
kind in "screen" and the width it is drawn at in "width". Each option is then its own document holding
the round's drawing alone, at that width, and the page says the kind in one plain line. The kinds no_page_kinds()
lists and no other: an unknown kind is refused naming the allowed ones, and a kind named beside a captured chrome
is refused rather than either winning, since each says the other is wrong.

A MESSAGE CODE POSTS TO SLACK is a named kind (claude-config#3971), "screen":
"slack", and the one kind that ships its own drawing: screens/slack.js and slack.css go in each
option's document ahead of the round's builder, which hands SlackMock.channel the payload the code
sends and states nothing about how Slack looks. One tab per message or per wording. The sender is the
app that really posts, read from the CLAUDE.md of the checkout the spec names in "project"; a project
that records none gets a stand in, and the page says so. Each tab says what its message is ("kind", and
"urgent" on an alert and a reminder) and carries the payload in "message", one message to a tab, and
each is handed to check_alert.py of the slack-alerts skill before anything is written: its text, and
the words of its blocks and attachments (claude-config#5091, chrome_frame.slack_wording). A tab that
fails a rule is named with each rule it breaks, and the round is refused, as it is where a tab does
not say its kind, carries a second message, or the checker is not there. The drawing is handed the
texts that were judged and draws no other.

buildScreen(variant) receives the whole variant object and returns one element:
the entire screen, chrome included (the slot's content, with a captured chrome). Every option goes through that one function
with one field changed between them, which is what makes "everything else held
byte identical" structural rather than a promise.

A builder may also define screenShown(variant, element), which the page calls after
every switch (the first included) with the option on the stage and its element. Every
option is built once at load, so a global set in buildScreen holds the LAST option
built: a builder that redraws on a click redraws from what screenShown gave it, never
from such a global (claude-config#1206). With a captured chrome it is called inside the
option's own frame, with the element drawn in the slot, once that frame has loaded
(claude-config#1522). Each switch also keeps how far every scrolling
region was scrolled, matched by where each sits in the screen, so options are compared at the same place.

A "screen" puts one of the shared screens that ship beside this script, in screens/,
on the page ahead of the round's own builder and stylesheet. "terminal" is the dark
Claude Code terminal (title bar, transcript, the band above the prompt, the prompt
and the status line), so a round about a mod draws only the part being judged. Its
API is described at the top of screens/terminal.js.

Beside the page it writes <out>.picker.json, the options for the picker the round
closes with: one per tab, in the same order, labelled as the tab is and described
by what that option is testing. The tab and the picker entry are the same two
facts, so they are emitted from one list rather than retyped, which is the drift
this tool already exists to stop for the keyboard shortcuts.
"""

import json
import os
import re
import sys

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chrome_frame  # noqa: E402
from chrome_frame import top_level_names  # noqa: E402,F401  (the switcher's tests read it here)
from design_file import NO_PAGE_KINDS, no_page_kinds  # noqa: E402

KEY = re.compile(r"^[0-9a-z]$")



def fail(message):
    print("make-switcher: " + message, file=sys.stderr)
    sys.exit(2)


def read_file(path, what):
    if not os.path.isfile(path):
        fail("the %s file is not there: %s" % (what, path))
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError as err:
        fail("the %s file could not be read: %s (%s)" % (what, path, err))


def load_spec(path):
    if not os.path.isfile(path):
        fail("the spec is not there: %s" % path)
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return json.load(handle)
    except (ValueError, OSError) as err:
        fail("the spec could not be read as JSON: %s (%s)" % (path, err))


def check_variants(variants):
    if not isinstance(variants, list) or len(variants) < 2:
        fail("a switcher needs two options or more to compare, and this spec has %d"
             % (len(variants) if isinstance(variants, list) else 0))
    seen = {}
    for index, variant in enumerate(variants):
        if not isinstance(variant, dict):
            fail("option %d is not an object" % (index + 1))
        name = str(variant.get("name", "")).strip()
        if not name:
            fail("option %d has no name" % (index + 1))
        why = str(variant.get("why", "")).strip()
        if not why:
            fail('option "%s" has no "why", so nothing on the page would say what it is '
                 "testing. Every option carries its own reason." % name)
        key = str(variant.get("key", ""))
        if not KEY.match(key):
            fail('option "%s" has the key "%s", which cannot be a keyboard shortcut. '
                 "A key is one character, 0 to 9 or a to z, because the badge drawn on "
                 "the tab and the key the page listens for are the same character."
                 % (name, key))
        if key in seen:
            fail('the key "%s" is on two options, "%s" and "%s". Each option needs its own.'
                 % (key, seen[key], name))
        seen[key] = name


PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>__TITLE__</title>
<style>
  :root { color-scheme: light; }
  body { margin: 0; background: #F4F1ED; color: #1B1613; min-height: 100vh;
         font: 14px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
  /* The frame is the window, so a short screen leaves no dead ground under it: the
     stage takes whatever height is left over. */
  .dr-sameness { margin: 0 0 16px; padding: 10px 12px; border-radius: 6px;
         background: #FDECEA; color: #6B1A12; border: 1px solid #E4A9A1; font-weight: 600; }
  /* No ceiling on the width: the stage is the window's width less its gutters. A ceiling of 1180px
     drew the stage at 1132px in a 1900px window, so an option captured at 1280 was cut off at the
     right, where the control being judged sat (claude-config#1499). The text keeps its own measure. */
  .dr-frame { padding: 28px 24px 24px;
           box-sizing: border-box; min-height: 100vh;
           display: flex; flex-direction: column; }
  .dr-eyebrow { font-size: 12px; letter-spacing: .08em; text-transform: uppercase;
             color: #6E6259; margin: 0 0 6px; }
  .dr-round { font-size: 26px; line-height: 1.2; margin: 0 0 10px; font-weight: 600; }
  .dr-asks { margin: 0 0 6px; max-width: 62ch; color: #3D342E; }
  .dr-measurement { margin: 0 0 20px; max-width: 62ch; color: #6E6259; font-size: 13px; }
  .dr-tabs { display: flex; flex-wrap: wrap; gap: 8px; margin: 0 0 16px; }
  .dr-tab { display: inline-flex; align-items: center; gap: 8px; cursor: pointer;
         background: #FFFDFB; border: 1px solid #DAD1C8; border-radius: 7px;
         padding: 7px 12px; font: inherit; font-size: 13px; color: #1B1613; }
  .dr-tab:hover { border-color: #B9AC9F; }
  .dr-tab[aria-pressed="true"] { background: #1B1613; border-color: #1B1613; color: #FBFAF8; }
  .dr-tab .dr-badge { display: inline-grid; place-items: center; width: 17px; height: 17px;
                border-radius: 4px; background: #EDE7E1; color: #584D45; font-size: 11px;
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
  .dr-tab[aria-pressed="true"] .dr-badge { background: #453B34; color: #F6F3F0; }
  .dr-readout { border-left: 2px solid #D9D0C7; padding: 2px 0 2px 14px; margin: 0 0 20px;
             max-width: 68ch; }
  .dr-readout h2 { font-size: 15px; margin: 0 0 5px; font-weight: 600; }
  .dr-readout p { margin: 0 0 6px; color: #3D342E; }
  .dr-readout .dr-measured { color: #6E6259; font-size: 13px; margin: 0; }
  /* The stage is a canvas, not leftover background: it fills the rest of the window and
     says so, so the space around a small screen reads as room rather than as a void. */
  .dr-stage { flex: 1; display: flex; background: #E9E4DE;
           border: 1px solid #DDD5CD; border-radius: 10px; padding: 24px;
           box-sizing: border-box; overflow: auto; }
  /* Centred on the canvas, settled with Dan on 2026-09-07 against pinning it to the top:
     centred holds its position while options of different heights are switched between,
     which is the whole activity. Auto margins do the centring because, unlike
     align-items, they never cut off the top of a screen taller than the window. */
  /* `flex: none` because a flex item SHRINKS by default: a screen declaring a width
     wider than the stage was silently squeezed to the stage's width, which is half of
     how three options declaring 1100, 1440 and 1720 all rendered at the same size on
     2026-09-08. So a declared width is the width laid out, and a screen wider than the
     stage is scaled down whole with that width said, never squeezed (claude-config#1499). */
  .dr-stage > * { margin: auto; flex: none; }
  /* Each screen sits in a holder the page fits to the stage: a screen wider than the stage is scaled
     down whole, never cut off, and the line above the stage says by how much (claude-config#1499).
     The holder takes the scaled size; the screen inside keeps its own width, so an option's own
     document is still as wide as its page was captured, and its media queries answer to that. */
  .dr-scaled { display: flex; width: max-content; transform-origin: 0 0; }
  .dr-scaled > * { flex: none; }
  .dr-scale { margin: 0 0 8px; color: #6E6259; font-size: 13px; flex: none; }
  .dr-hint { margin: 22px 0 0; color: #7C7168; font-size: 12px; flex: none; }
</style>
<style>
__STYLES__
</style>
</head>
<body>
<div class="dr-frame">
  <p class="dr-eyebrow">__TITLE__</p>
  <h1 class="dr-round">__ROUND__</h1>__KIND__
  __ASKS__
  __MEASUREMENT__
  <div class="dr-tabs" id="dr-tabs"></div>
  <div class="dr-readout" id="dr-readout"></div>
  <p class="dr-scale" hidden></p>
  <div class="dr-stage" id="dr-stage"></div>
  <p class="dr-hint">Left and right arrows step through the options. The key on each tab jumps
  straight to it, unless the design on the stage wants that key for itself.</p>
</div>
<script>
__BUILDER__
</script>
<script>
/* Everything this page needs is INSIDE this scope, and nothing it declares reaches the
   page's top level.

   The builder is a second top level script in this same page, so a global here is a
   global the project can collide with. It did: on 2026-09-10 a project declaring var
   stage and var tabs and its own function el took over this page's tab strip and stage,
   show() threw on tabs.children at every press, and the stage kept whatever was already
   on it. Every option then drew the identical screen, which is exactly what a round whose
   options do not differ looks like, so nothing refused and the round read as a real
   finding about the design (claude-config#355).

   Same remedy as the chrome's CSS namespace, for the same reason: a project must not be
   able to reach this by accident. buildScreen is still read from the top level, because
   that is the one name this page and the builder agree on by contract. */
(function () {
  "use strict";

  var VARIANTS = __VARIANTS__;
  /* With a captured chrome every option is an iframe, and an iframe taken out of the page reloads
     when it is put back, losing its scroll and anything clicked open. So those options all stay in
     the stage, one shown at a time (claude-config#1364). */
  var KEEP_ALL = __KEEP_ALL__;

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  var frame = document.querySelector(".dr-frame");
  var tabs = document.getElementById("dr-tabs");
  var readout = document.getElementById("dr-readout");
  var stage = document.getElementById("dr-stage");
  var caption = document.querySelector(".dr-scale");
  var current = 0;
  var built = [];
  var hookSaid = false;
  var shown = null;
  /* The screen showing is fitted again whenever the window changes the stage's width or the screen
     changes its own size, as a captured page's frame does once it has loaded and is sized to its page. */
  var watch = typeof ResizeObserver === "function" ? new ResizeObserver(function () { fit(); }) : null;
  if (watch) watch.observe(stage);
  else window.addEventListener("resize", function () { fit(); });

  /* The holder a screen is drawn in, made the first time it is asked for: the holder sits on the stage
     and takes the screen's size as drawn, and the box inside it is the one scaled (claude-config#1499). */
  function holdOf(node) {
    var inner = node.parentNode;
    if (inner && inner.className === "dr-scaled") return inner.parentNode;
    var hold = el("div", "dr-fit");
    inner = el("div", "dr-scaled");
    inner.append(node);
    hold.append(inner);
    if (watch) watch.observe(inner);
    return hold;
  }

  /* The screen showing, drawn whole: at its own size when the stage has room for it, and otherwise
     scaled to the stage's width with its true width and the percentage said above the stage, so a
     scaled option can never be mistaken for one drawn at its own size. Never cut off, and never
     scrolled sideways, since the part cut off or scrolled away is so often the part being judged. */
  function fit() {
    if (!shown) return;
    var inner = shown.firstElementChild;
    var pad = getComputedStyle(stage);
    var room = stage.clientWidth - parseFloat(pad.paddingLeft) - parseFloat(pad.paddingRight);
    var wide = inner.offsetWidth;
    var scale = wide > room && room > 0 ? room / wide : 1;
    inner.style.transform = scale < 1 ? "scale(" + scale + ")" : "";
    shown.style.width = scale < 1 ? wide * scale + "px" : "";
    shown.style.height = scale < 1 ? inner.offsetHeight * scale + "px" : "";
    caption.textContent = scale < 1 ? "Shown at " + Math.floor(scale * 100) + "% of its true " + wide + "px width." : "";
    caption.hidden = scale === 1;
  }

  function show(index) {
    current = (index + VARIANTS.length) % VARIANTS.length;
    var variant = VARIANTS[current];
    Array.prototype.forEach.call(tabs.children, function (button, position) {
      button.setAttribute("aria-pressed", String(position === current));
    });
    var lines = [el("h2", null, variant.name), el("p", null, variant.why)];
    if (variant.measured) lines.push(el("p", "dr-measured", variant.measured));
    readout.replaceChildren.apply(readout, lines);
    /* The picture drawn at load, not a fresh one. See drawAll below: the builder is asked
       for each option exactly once, and the same element is moved onto the stage every
       time that option is chosen. The fallback covers the one case where drawAll could not
       finish, so a page whose builder threw is still usable rather than blank. */
    var incoming = built[current] || buildScreen(variant);
    shown = holdOf(incoming);
    var kept = [];
    if (KEEP_ALL) {
      built[current] = incoming;
      built.forEach(function (node, position) {
        if (!node) return;
        var hold = holdOf(node);
        if (hold.parentNode !== stage) stage.append(hold);
        hold.hidden = node.hidden = position !== current;
      });
    } else {
      var outgoing = stage.firstElementChild;
      kept = outgoing ? scrolled(outgoing) : [];
      stage.replaceChildren(shown);
    }
    /* A browser resets the scroll of an element taken out of the document, so every scrolling
       region came back at the top on a switch, and a round about anything below the fold could not
       be compared in place (claude-config#1206). The positions the outgoing screen was scrolled to
       are put on the incoming one's regions, matched by where each sits in the screen, so options
       are compared at the same place by default and no builder has to ask for it. */
    kept.forEach(function (at) {
      var region = nodeAt(shown, at.path);
      if (region) {
        region.scrollTop = at.top;
        region.scrollLeft = at.left;
      }
    });
    /* The builder is told which option is on the stage (claude-config#1206). Every option is built
       once at load, so a builder keeping one global redraw function ends up holding the LAST option
       built, and a click in the one showing redrew another off the stage. screenShown is read from
       the top level, as buildScreen is. One that throws leaves the screen looking finished while
       the redraw it asked for never happened, so the first throw is said on the page, as a
       throwing buildScreen is, and the switch itself goes on (lessons review of #1206). The third
       argument says a throw that comes later, for a builder told only once the option can be: a
       captured page's, inside an option's frame still loading (claude-config#1522). */
    if (typeof screenShown === "function") {
      try {
        screenShown(variant, incoming, hookThrew);
      } catch (err) {
        hookThrew(variant, err);
      }
    }
    fit();
  }

  function hookThrew(variant, err) {
    if (hookSaid) return;
    hookSaid = true;
    warn("The builder's screenShown threw when " + variant.name + " was shown: "
         + String(err && err.message ? err.message : err) + ". Whatever it redraws after a "
         + "switch did not happen, so the screen showing may not be this option's.");
  }

  /* Every element in a screen that is scrolled away from its start, each named by its path from
     the screen (the child index at every level). The path, not its order among the regions that
     overflow, is what matches one option's region to another's: every option is drawn by the one
     builder, while an option whose list is short has one fewer overflowing region, which would
     shift every later one onto the wrong partner (lessons review of #1206). */
  function scrolled(root) {
    var all = [root].concat(Array.prototype.slice.call(root.querySelectorAll("*")));
    return all.filter(function (node) {
      return node.scrollTop || node.scrollLeft;
    }).map(function (node) {
      return { path: pathOf(root, node), top: node.scrollTop, left: node.scrollLeft };
    });
  }
  function pathOf(root, node) {
    var path = [];
    for (var at = node; at !== root; at = at.parentElement) {
      path.unshift(Array.prototype.indexOf.call(at.parentElement.children, at));
    }
    return path;
  }
  function nodeAt(root, path) {
    var at = root;
    for (var i = 0; at && i < path.length; i++) at = at.children[path[i]];
    return at || null;
  }

  /* Draw every option once, keep the pictures, and say whether any two are the same.

     ONE call per option for the life of the page, which is fewer than this page used to
     make: show() rebuilt on every press, so walking back and forth redrew each option
     again and again. That matters for a builder that does anything besides return an
     element, such as touching the page itself or starting a fetch, because the extra work
     would happen far away from anything that would explain it (claude-config#357). The
     contract is that buildScreen is a function of its argument; this makes the cost of
     breaking it a fixed one rather than one that grows with how long somebody looks.

     What it gives up, and it is worth stating: a builder that reads the window size draws
     once and no longer refreshes on the next press. A design round is a comparison at one
     size, and the pictures staying identical between presses is the property being
     compared, so that is the right way round.

     The sameness answer falls out of the same pass. Two options rendering the same markup
     are either a collision between this page and the builder or a round whose options do
     not differ, and both are worth saying out loud rather than handing somebody a page
     that looks finished.

     A builder that THROWS is a third answer with its own sentence, because a check that
     could not run must never read as a check that passed. */
  function drawAll() {
    var seen = {};
    var clashes = [];
    for (var i = 0; i < VARIANTS.length; i++) {
      var node;
      try {
        node = buildScreen(VARIANTS[i]);
      } catch (err) {
        return { ran: false, why: String(err && err.message ? err.message : err) };
      }
      built[i] = node;
      var probe = document.createElement("div");
      probe.appendChild(node);
      var mark = probe.innerHTML;
      if (Object.prototype.hasOwnProperty.call(seen, mark)) {
        clashes.push(VARIANTS[seen[mark]].name + " and " + VARIANTS[i].name);
      } else {
        seen[mark] = i;
      }
    }
    return { ran: true, clashes: clashes };
  }

  function warn(text) {
    var strip = el("p", "dr-sameness", text);
    frame.insertBefore(strip, frame.firstChild);
  }

  var verdict = drawAll();
  if (!verdict.ran) {
    warn("Whether these options draw the same picture could not be checked, because the "
         + "builder threw when it was asked to draw one on its own: " + verdict.why
         + ". Read the options against each other yourself before reading anything into "
         + "this round.");
  } else if (verdict.clashes.length) {
    warn(verdict.clashes.join(", ") + " draw the same picture. That is what a round whose "
         + "options do not differ looks like, and it is also what it looks like when the "
         + "builder and this page collide over a name. Check the builder actually reads "
         + "its argument before reading anything into this round.");
  }

  VARIANTS.forEach(function (variant, index) {
    var button = el("button", "dr-tab");
    button.type = "button";
    button.setAttribute("aria-pressed", "false");
    button.append(el("span", "dr-badge", variant.key), el("span", null, variant.name));
    button.addEventListener("click", function () { show(index); });
    tabs.append(button);
  });

  /* The listener has to stay on the document: nothing on this page is focusable, so
     scoping it to the frame would stop the arrow keys working at all. What it does
     instead is YIELD, because the document is the last surface this page shares with the
     project and the project's screen is the thing being judged (claude-config#356, L452).

     Two ways to lose the key, and both are the project winning on purpose:

       the project CLAIMED it. Its own listener is registered first, because its script
         runs first, so it sees the key first. If it called preventDefault, that key is
         spoken for and this page must not also act on it.

       the key was typed INTO the design. A design carrying a text field would otherwise
         have every "1" and "2" jump tabs while somebody types in it, which is the key
         being stolen rather than shared (L596). */
  document.addEventListener("keydown", function (event) {
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (event.defaultPrevented) return;
    var target = event.target;
    if (target && (target.isContentEditable
        || /^(INPUT|TEXTAREA|SELECT|OPTION)$/.test(target.tagName || ""))) return;
    if (event.key === "ArrowRight") { show(current + 1); event.preventDefault(); return; }
    if (event.key === "ArrowLeft") { show(current - 1); event.preventDefault(); return; }
    for (var i = 0; i < VARIANTS.length; i++) {
      if (VARIANTS[i].key === event.key.toLowerCase()) { show(i); event.preventDefault(); return; }
    }
  });

  show(0);
})();
</script>
</body>
</html>
"""


def chrome_ids(page):
    """The names of the elements THIS PAGE owns, read out of the markup that defines them.

    Derived rather than listed, because a list that must mirror another source of truth
    drifts the moment somebody edits one of them, and the drift is silent: add a fourth
    element with an id and a hand written tuple simply would not mention it, so the refusal
    below would stop covering it while still reporting a clean build (L41, L452).

    Returns the bare names, without the dr- namespace, because that is the form a builder
    written against its own standalone page would use.
    """
    return tuple(sorted(set(re.findall(r'id="dr-([A-Za-z0-9_-]+)"', page))))


CHROME_IDS = chrome_ids(PAGE)


def load_screen(spec, builder, builder_name):
    """The shared screen's script and stylesheet, or two empty strings for a round with none, read by
    chrome_frame.load_screen, the one reader the settled design uses too (claude-config#1413), so a
    round and its settled design are drawn in the same terminal. Its refusals are this tool's."""
    try:
        return chrome_frame.load_screen(spec.get("screen"), builder, builder_name)
    except chrome_frame.ChromeError as err:
        fail(str(err))


def escape_text(value):
    return (str(value).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def picker_options(spec, variants):
    """The round's closing picker, derived from the same list the tabs are drawn from.

    The label is the tab's own name and the description is what the readout shows
    for that option, so the thing on screen and the thing being selected can never
    say different things. No none of these option is added: the picker's own free
    text answer is the escape hatch, and offering a refusal invites one when the
    round's job is a comparison.
    """
    round_text = str(spec.get("round", "Which of these")).strip().rstrip("?").strip()
    options = []
    for variant in variants:
        description = str(variant.get("why", "")).strip()
        measured = str(variant.get("measured", "")).strip()
        if measured:
            description = description + " " + measured
        options.append({"label": str(variant.get("name", "")).strip(),
                        "description": description})
    return {"round": round_text, "question": round_text + "?", "options": options}


# The one plain line a round with no product page around it carries (claude-config#1393), styled as the
# readout's sentences are. It names the kind and says nothing about the page itself (L604).
KIND_STYLE = ".dr-kind { margin: 0 0 6px; max-width: 62ch; color: #3D342E; font-weight: 600; }"


# What differs between captured pages (its document, width, height and slot) is written __PAGE:<WHAT>:<the
# option's key>__ where it is read. A round of one page has it read from DR_<WHAT>, exactly the text this
# builder always had, so its page is byte for byte as before; a round of several pages (claude-config#1536)
# has DR_<WHAT> hold each page's, by name, read through DR_PAGE_OF[key]. One builder for both (L370).
CHROME_BUILDER = (r"""/* Written by make-switcher.py for a round drawn in captured chrome (claude-config#1364): each option is
   the captured page with the round's builder drawing into its slot, in an iframe of its own. */
var DR_TEMPLATE = __TEMPLATE__;
var DR_OPTION_VARIANTS = __OPTIONS__;
var DR_WIDTH = __WIDTH__;
var DR_HEIGHT = __HEIGHT__;
var DR_SLOT = __SLOT__;__PAGE_OF__
var DR_SEEN = {};
function buildScreen(variant) {
  var frame = document.createElement("iframe");
  frame.title = variant.name;
  frame.setAttribute("data-dr-option", variant.key);
  /* No display set here: an inline display would beat the hidden attribute show() sets, and the stage
     lays its children out itself (lessons review of #1364). */
  frame.style.cssText = "border:0;background:#fff;width:" + __PAGE:WIDTH:variant.key__ + "px;height:" + (__PAGE:HEIGHT:variant.key__ || 480) + "px";
  frame.addEventListener("load", function () { drLoaded(frame, variant); });
  frame.srcdoc = __PAGE:TEMPLATE:variant.key__.split("\"__DR_VARIANT__\"").join(DR_OPTION_VARIANTS[variant.key]);
  return frame;
}
/* Every option's frame, once loaded: its height, whether its builder drew, and what it drew, so two
   options drawing the same thing are said, as the page says it for a round with no captured chrome. */
/* The page calls screenShown after every switch, as it does for any builder, with the frame shown. Two
   things happen to it. It is sized, since a frame hidden while it loaded has no layout and measures 0
   tall. And the round's own screenShown, inside the frame, is told this option is showing, with the
   element it drew in the slot (claude-config#1522). A throw there goes up to the page's banner. Sized
   after it is told, throw or not, so whatever the builder draws then is inside the frame. */
var DR_SAID = null;
function screenShown(_variant, frame, said) {  /* the page hands the option first; only its frame is needed here */
  DR_SAID = said;
  try { drTell(frame); } finally { drSize(frame); }
}
"""
    # How a frame is sized lives in chrome_frame.py, shared with a settled design's frames (claude-config#1816);
    # a frame is fixed when its page was given a height of its own.
    + chrome_frame.frame_follows_page('__PAGE:HEIGHT:frame.getAttribute("data-dr-option")__')
    + r"""/* Told only once its builder has run, through the frame's DR_FRAME.tell. Until then a frame shown is
   owed the call and its load makes it, so an option is told once each time it is shown, never while
   it is hidden. */
function drTell(frame) {
  var report = drReady(frame) && frame.contentWindow && frame.contentWindow.DR_FRAME;
  frame.drOwed = !frame.hidden && !(report && report.tell);
  if (report && report.tell) report.tell();
}
/* What an option draws, for telling two options apart. Its whole document, not only its slot: a round
   set on the page root (the theme, the spacing) or in a stylesheet the builder adds draws different
   pictures around identical slots, and the slot alone called them the same (claude-config#1512). So:
   the document's markup with its scripts left out, since they carry each option's own variant and
   always differ; what no markup holds, a canvas's pixels and a field's value; and the live rules of
   every stylesheet, which a builder can change without touching the markup. A rendered picture cannot
   be read from inside the page, so this is markup, and two documents alike in all of it draw alike. */
function drPicture(doc, key) {
  var copy = doc.documentElement.cloneNode(true);
  Array.prototype.forEach.call(copy.querySelectorAll("script"), function (s) { s.remove(); });
  var parts = [copy.outerHTML];
  Array.prototype.forEach.call(doc.querySelectorAll("canvas, input, textarea, select"), function (node) {
    /* One that cannot be read is never taken as alike, so it can never make two pictures the same. */
    try { parts.push(node.tagName === "CANVAS" ? node.toDataURL() : node.type === "checkbox" || node.type === "radio" ? String(node.checked) : node.value); } catch (err) { parts.push("unread in " + key); }
  });
  Array.prototype.slice.call(doc.styleSheets).concat(doc.adoptedStyleSheets || []).forEach(function (sheet) {
    var rules;
    try { rules = Array.prototype.map.call(sheet.cssRules, function (r) { return r.cssText; }).join("\n"); } catch (err) { rules = "unread in " + key; }
    parts.push((sheet.disabled ? "off " : "on ") + rules);
  });
  return parts.join("\n");
}
function drLoaded(frame, variant) {
  var doc = frame.contentDocument;
  var report = (frame.contentWindow && frame.contentWindow.DR_FRAME) || { built: false, why: "its frame never ran the builder" };
  drWatch(frame);
  /* An option shown while its frame was loading: the page's said is the banner its switch would have
     used. It is always set by then, since a frame loads only once the page's first switch puts it on
     the stage; the throw is left loud all the same if it is not. */
  try {
    if (frame.drOwed) {
      try { drTell(frame); } catch (err) { if (DR_SAID) DR_SAID(variant, err); else throw err; }
    }
  } finally {
    drSize(frame);
  }
  if (Object.prototype.hasOwnProperty.call(DR_SEEN, variant.key)) return;
  var slot = doc && doc.getElementById(__PAGE:SLOT:variant.key__);
  DR_SEEN[variant.key] = { name: variant.name, report: report, noSlot: !!report.noSlot || (report.built && !slot), drawn: report.built && slot ? drPicture(doc, variant.key) : null };
  if (Object.keys(DR_SEEN).length === Object.keys(DR_OPTION_VARIANTS).length) drVerdict();
}
function drVerdict() {
  var said = [];
  var marks = {};
  Object.keys(DR_SEEN).forEach(function (key) {
    var seen = DR_SEEN[key];
    if (seen.noSlot) {
      said.push(seen.name + " has nowhere to draw: its captured chrome holds no element #" + __PAGE:SLOT:key__ + ", so nothing of the round is on it. Capture the chrome again, or name its slot.");
      return;
    }
    if (!seen.report.built) {
      said.push("The builder threw when it drew " + seen.name + ": " + seen.report.why + ". __EMPTY__");
      return;
    }
    if (Object.prototype.hasOwnProperty.call(marks, seen.drawn)) {
      said.push(marks[seen.drawn] + " and " + seen.name + " draw the same picture. That is what a round whose options do not differ looks like. Check the builder actually reads its argument before reading anything into this round.");
    } else {
      marks[seen.drawn] = seen.name;
    }
  });
  var page = document.querySelector(".dr-frame");
  said.forEach(function (text) {
    var strip = document.createElement("p");
    strip.className = "dr-sameness";
    strip.textContent = text;
    page.insertBefore(strip, page.firstChild);
  });
}
/* A key pressed inside an option's frame comes here, so the arrows and jump keys work wherever the
   focus is; the frame already left alone a key the design took or one typed into a field. */
window.addEventListener("message", function (event) {
  if (event.data && typeof event.data.drKey === "string") {
    document.dispatchEvent(new KeyboardEvent("keydown", { key: event.data.drKey, bubbles: true }));
  }
});
""")


def main(argv):
    if len(argv) != 3:
        print(__doc__.split("\n\n")[1].strip().replace(
            "python3 make-switcher.py", "Usage: python3 make-switcher.py"), file=sys.stderr)
        return 2

    spec_path, out_path = argv[1], argv[2]
    spec = load_spec(spec_path)
    if not isinstance(spec, dict):
        fail("the spec must be an object: %s" % spec_path)

    base = os.path.dirname(os.path.abspath(spec_path))
    variants = spec.get("variants", [])
    check_variants(variants)

    builder_name = str(spec.get("builder", "")).strip()
    if not builder_name:
        fail('the spec names no "builder", so there would be nothing to draw the screen with')
    builder = read_file(os.path.join(base, builder_name), "builder")
    if "buildScreen" not in builder:
        fail("the builder %s does not define buildScreen, which is the one function the page "
             "calls for every option" % builder_name)

    # A builder that reaches for one of the page's OWN elements by its bare name.
    #
    # Ovation's design files are each a page in their own right, with their own stage, and
    # they carry a bootstrap line like document.getElementById("stage").replaceChildren(...).
    # Lift the script out as a builder and, before the ids were namespaced, that line found
    # the CHROME's stage and wrote into it, which show() then replaced: wasteful and silent,
    # and it survived. With the ids namespaced it finds nothing and throws part way through,
    # so whatever the file declares below that line never runs (claude-config#356).
    #
    # The namespace stays. What changes is that this is said HERE, where the person is
    # holding the spec and the builder, rather than left to throw at load with the cause
    # nowhere near the symptom. Same principle as the two refusals above.
    reached = [name for name in CHROME_IDS
               if ('getElementById("%s")' % name) in builder
               or ("getElementById('%s')" % name) in builder
               or ('querySelector("#%s")' % name) in builder
               or ("querySelector('#%s')" % name) in builder]
    if reached:
        fail("the builder %s reaches for an element called %s, which is this page's own and "
             "is now called dr-%s so that a project cannot take it by accident. A builder is "
             "handed one option and must RETURN the element to draw for it, rather than "
             "reach for somewhere to put it: whatever it returns is placed on the stage for "
             "it. If that line is the file's own bootstrap for running as a page on its own, "
             "it does not belong in the builder. This is a text match over the ways that "
             "lookup is usually written, so a builder that spells it some other way is not "
             "caught here and will simply find nothing when the page opens."
             % (builder_name, ", ".join(reached), reached[0]))

    # A round whose options belong to different captured pages lists them in "chromes", each option naming
    # its own in "chrome" (claude-config#1536), read and refused as a settled design's frames are (#1474).
    try:
        several = chrome_frame.several_chromes(spec, "options")
    except chrome_frame.ChromeError as err:
        fail(str(err))
    screen_script, screen_styles = load_screen(spec, builder, builder_name)
    asked = spec.get("screen")
    kind = asked.strip() if isinstance(asked, str) and asked.strip() in NO_PAGE_KINDS else None

    # No stand ins (claude-config#1364): a round draws in the product's captured chrome, or in a
    # shared screen that ships with this tool, which is itself the chrome, or, for one of the kinds of
    # screen with no product page around it that Dan allowed by name, alone (claude-config#1393).
    chrome = None
    chromes = None   # {name: chrome}, for a round drawn in several captured pages
    width = spec.get("width")
    if width is not None and not kind:
        fail('"width" is for a round with no product page around it (%s). A round in captured chrome is '
             "drawn at the width its page was captured at, the chrome's own \"width\", and the terminal at "
             "the width its builder gives it; take it out" % no_page_kinds())
    if kind:
        # Both named is refused rather than one winning: they contradict each other, and either choice
        # draws the round against the other's intent, bare when it belongs in the product (the stand in
        # this tool exists to refuse), or in a page an email never has.
        if spec.get("chrome") is not None:
            fail('the spec names the kind "%s", which has no product page around it, and a captured chrome '
                 "as well; keep one" % kind)
        if not isinstance(width, int) or isinstance(width, bool) or width <= 0:
            fail('the spec names the kind "%s", which has no product page around it to take a width from, so '
                 'give the width it is drawn at as "width": <pixels>' % kind)
        chrome = chrome_frame.no_page(kind)
        chrome["width"] = width
        if kind == "slack":
            # The one kind that ships its own drawing (claude-config#3971): it goes ahead of the builder
            # in each option's document, told who the project's own CLAUDE.md says posts.
            # And no wording is drawn for approval until it passes the checker of the Slack alert
            # standard: the drawing is handed the texts that passed and draws no other
            # (claude-config#5091).
            try:
                screen_script += chrome_frame.slack_sender(chrome, spec, base)
                screen_script += chrome_frame.slack_wording(
                    spec, base, [("tab %s" % json.dumps(v["name"]), v) for v in variants], "round")
            except chrome_frame.ChromeError as err:
                fail(str(err))
    elif screen_script:
        if spec.get("chrome") is not None:
            fail('the spec asks for the shared screen "%s", which is its chrome, and names a captured '
                 "chrome as well; keep one" % str(spec.get("screen")).strip())
    else:
        try:
            if several:
                chromes = chrome_frame.load_chromes(spec["chromes"], base)
            else:
                chrome = chrome_frame.load_chrome(spec.get("chrome"), base)
        except chrome_frame.ChromeError as err:
            fail(str(err))
    try:
        chrome_frame.chrome_names(
            [(json.dumps(v["name"]), v.get("chrome")) for v in variants], chromes, "option", "round",
            'the spec names one captured page, in "chrome", for every option' if chrome and chrome["kind"] != "none"
            else 'the round is drawn with no captured page ("screen": "%s")' % str(asked).strip())
    except chrome_frame.ChromeError as err:
        fail(str(err))
    fixture = None
    fixture_name = str(spec.get("fixture", "")).strip()
    if fixture_name:
        try:
            fixture = json.loads(read_file(os.path.join(base, fixture_name), "fixture"))
        except ValueError as err:
            fail("the fixture %s is not JSON (%s)" % (fixture_name, err))

    styles = ""
    styles_name = str(spec.get("styles", "")).strip()
    if styles_name:
        styles = read_file(os.path.join(base, styles_name), "styles")

    # The shared screen goes first in both blocks, as it does in a settled design's frames.
    builder, styles = chrome_frame.on_screen(screen_script, screen_styles, builder, styles)
    framed = chrome is not None or chromes is not None
    if framed:
        # The round's builder and stylesheet run inside each option's own document; this page gets
        # the small builder that draws those documents.
        def document(c):
            return chrome_frame.frame_document(c, builder, styles, "__DR_VARIANT__", fixture, told_by_page=True)

        def slot(c):
            return c["slot"] if c["kind"] == "html" else "dr-slot"
        options = {v["key"]: chrome_frame.script_text(json.dumps(v)) for v in variants}
        if chromes is None:
            values = {"TEMPLATE": chrome_frame.script_text(json.dumps(document(chrome))),
                      "WIDTH": str(chrome["width"]), "HEIGHT": str(chrome["height"] or 0),
                      "SLOT": json.dumps(slot(chrome)), "PAGE_OF": ""}
        else:
            # Each page's document once, however many options share it, and each option's page by its key.
            values = {"TEMPLATE": chrome_frame.script_text(json.dumps({n: document(c) for n, c in chromes.items()})),
                      "WIDTH": json.dumps({n: c["width"] for n, c in chromes.items()}),
                      "HEIGHT": json.dumps({n: c["height"] or 0 for n, c in chromes.items()}),
                      "SLOT": json.dumps({n: slot(c) for n, c in chromes.items()}),
                      "PAGE_OF": "\nvar DR_PAGE_OF = %s;" % chrome_frame.script_text(
                          json.dumps({v["key"]: v["chrome"] for v in variants}))}
        values["OPTIONS"] = chrome_frame.script_text(json.dumps(options))
        # Plain text inside a quoted string of the builder, so it holds no quote or backslash.
        values["EMPTY"] = ("That option is empty." if chrome is not None and chrome["kind"] == "none"
                           else "That option shows its captured chrome with nothing in it.")

        def fill(m):
            if m.group(1):
                return "DR_" + m.group(1) if chromes is None else "DR_%s[DR_PAGE_OF[%s]]" % (m.group(1), m.group(2))
            return values[m.group(3)]
        # One pass, so a value holding another placeholder's spelling is never replaced again.
        builder = re.sub(r"__(?:PAGE:([A-Z]+):(.*?)|(TEMPLATE|OPTIONS|WIDTH|HEIGHT|SLOT|EMPTY|PAGE_OF))__", fill,
                         CHROME_BUILDER)
        # The round's own stylesheet is in each option's document; this page keeps only the rule for the
        # line naming a kind, added only where there is one, so every other round's page is unchanged.
        styles = KIND_STYLE if chrome is not None and chrome["kind"] == "none" else ""

    asks = str(spec.get("asks", "")).strip()
    measurement = str(spec.get("measurement", "")).strip()

    page = PAGE
    page = page.replace("__TITLE__", escape_text(spec.get("title", "Design round")))
    page = page.replace("__ROUND__", escape_text(spec.get("round", "Which of these")))
    page = page.replace("__KIND__", '\n  <p class="dr-kind">%s</p>' % escape_text(chrome["line"])
                        if chrome and chrome["kind"] == "none" else "")
    page = page.replace("__ASKS__", '<p class="dr-asks">%s</p>' % escape_text(asks) if asks else "")
    page = page.replace("__MEASUREMENT__",
                        '<p class="dr-measurement">%s</p>' % escape_text(measurement)
                        if measurement else "")
    page = page.replace("__STYLES__", styles)
    page = page.replace("__BUILDER__", builder)
    page = page.replace("__KEEP_ALL__", "true" if framed else "false")
    page = page.replace("__VARIANTS__",
                        json.dumps(variants, indent=2).replace("</", "<\\/"))

    picker_path = os.path.splitext(out_path)[0] + ".picker.json"
    try:
        with open(out_path, "w", encoding="utf-8", errors="replace") as handle:
            handle.write(page)
        with open(picker_path, "w", encoding="utf-8", errors="replace") as handle:
            json.dump(picker_options(spec, variants), handle, indent=2)
            handle.write("\n")
    except OSError as err:
        fail("the page could not be written to %s (%s)" % (out_path, err))

    print("SWITCHER %s options=%d keys=%s"
          % (out_path, len(variants), ",".join(v["key"] for v in variants)))
    print("PICKER %s, one option per tab, ready for AskUserQuestion" % picker_path)
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
