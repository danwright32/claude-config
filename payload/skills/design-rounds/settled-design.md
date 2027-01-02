# Design rounds: the deliverable

Part of [SKILL.md](SKILL.md), its section of the same name. What the score's two halves are is in
SKILL.md, under "Scoring the build against the settled design". The score's adapters, what a check
reads, the terminal adapter's capture and the headless shell, which this text calls below, are in
[scoring.md](scoring.md), and what closes a design's milestone is in [score-gate.md](score-gate.md).

The settled design is ONE self contained file committed in the repo: no build step, no
hosted URL, fonts and assets embedded so it renders identically with no network. It is
WRITTEN by `make-settled.py` from the round's own builder, the captured chrome and the
committed fixture, never assembled by hand from the switcher:

```bash
python3 ~/.claude/skills/design-rounds/make-settled.py settled.json <this session's scratchpad>/<name>.html
```

Where the design had its how far to go round, bind Dan's answer to the branch next, before anything
is written in the repository: load `mcp__bigger-is-better__design` with ToolSearch, then call it
with `design`, the file
make-settled.py just wrote, and `path`, the absolute path it is about to be copied to. The guard
reads the record from the sealed file, checks it against what Dan answered in the offer's own
dialog, and binds his pick to the branch as a claim does, so the build is not asked for two versions
again. It binds nothing, and says why, when the record and his answer disagree, when the offer was
not answered in this session, or when the file is not as make-settled.py wrote it.

then, as a command of its own:

```bash
cp <this session's scratchpad>/<name>.html docs/design/<name>.html
```

Its last line is a seal, the SHA-256 of everything above it (claude-config#1524). While the file is
exactly what make-settled.py wrote, the design round guard lets it be committed under `docs/design`
on any issue without asking Dan again, written with the Write tool, copied in whole by a cp alone, or
put back by a git checkout or restore alone. A script run handed the file (make-settled.py run
straight into `docs/design`, `check-decision-map.py` on it) runs, and the guard reads the file again
once it ran (claude-config#1593): unchanged or still sealed, it stands; otherwise, on an issue Dan
has not answered for, it is put back as it was and the call waits on him. The scratchpad and cp
route above goes through as before. Never edit the file by hand: an edit breaks the seal and is held as a look change. Change
`settled.json` and run make-settled.py again instead.

`settled.json` names the chrome, builder, styles and fixture as the rounds did, then every frame
(`id`, `title`, `width`, an optional fixed `height`, and the `variant` its builder is handed), every
decision, and Dan's exceptions; `make-settled.py` run with no arguments prints the shape. Two optional
fields carry what a PRD opens with (claude-config#1401): `"intro"`, the design's opening paragraph
(who it is for, how many rounds settled it, who approved it), shown under its title; and
`"requirements"`, the PRD's numbered requirements as `[{"number": "6.4", "text": "the sentence"}]`,
each number written as text exactly as the PRD numbers it. Given, the requirements are listed on the
page, each with an anchor, every decision's owner is `Requirement 6.4` linked to that entry, so the
sentence is on the page once (Dan, 2026-10-20, claude-config#1429), and the decision map carries the
list, so a decision naming a number it does not hold is refused, naming the number, by
`make-settled.py` and by `check-decision-map.py` (`UNLISTED`). Left out, a decision's number is shown
alone, the PRD holds its sentence, and `make-settled.py` says which numbers it showed without one.
A third records the how far to go round (claude-config#4183): `"howFar": {"offer": "<the offer's
id>", "chose": "expected"}`, or `"ambitious"`, written from what Dan answered and never from which
direction was recommended; or, for a design that had no such round, `"howFar": {"none": "<the
reason>"}`. The page says it in one sentence above the decisions and carries it in a block of its
own, which `design_file.py --how-far` prints. It is required: `make-settled.py` refuses a spec that
leaves it out or gives one that does not read, and writes nothing, since the bigger is better guard
refuses the first change of a job with no pass and a design with no record gives it no pick to bind
(claude-config#4185). A design settled before the round existed still reads, as one with no record.
The page follows the reader's light or dark scheme, and a decision's reason is its own sentence ahead
of its owner (claude-config#1426), so a settled file written before then changes when regenerated,
though nothing the score or `check-decision-map.py` reads does. The fixture
is the data the frames are drawn from, committed in the app's repository, and the built page renders
the same file in a development only preview, so both sides of the score draw the same data. Each
decision is written so its check can be authored from it: what it is, why, its owner (`requirement`
or `noCode`), how it is verified (`"verify": "check"`, the default, with `"check"`, the one sentence
the check asserts, and `"frames"`, every frame it shows on; or `"picture"`; or `"elsewhere"` with
`"provenBy"`). The file gives `designFrameDocument(<id>)`, each frame's whole document, which the
score's web adapter draws as a page of its own. Each frame calls its builder's `screenShown` once, as it
loads, and a frame whose builder or `screenShown` throws is not the design: the page says so right above
that frame, in the builder's own words, and the score reads the same words from the file's
`designFrameTrouble` and calls that frame no score (claude-config#1539). Only Chrome can see a throw, so
such a design is still written, except a terminal one, whose frames are drawn before writing and which is
refused. A design with no product page around it names its
kind in `"screen"` in place of `"chrome"`, as its rounds did: each frame is drawn alone at its own
width, the file says the kind where a design in chrome names its capture, and its `design-frames`
block carries `"kind"`, which the score records in its score file and says in its report, so a 100%
on an email is never read as a build drawn inside the product. A Claude Code mod's design names
`"screen": "terminal"`, as its rounds did: each frame is the shared terminal alone, drawn as the
switcher draws it, at the size its builder gives the window (`Terminal.screen`'s `width`, 820 when it
names none). Each frame is scored at the width it declares, so before writing anything make-settled.py
draws every frame in Chrome and measures its window, and refuses a frame whose declared width is not
the width its window draws, naming the frame, both widths and the fix (claude-config#1422). It is
measured rather than read from the builder, because a builder usually computes it (`width:
variant.width`). The Chrome is `DESIGN_ROUNDS_CHROME` when set, else the shared Playwright's headless
shell (below), found by `score/headless_chrome.py`, and a terminal design is refused, naming the
install command, where there is none. It is never the Google Chrome Dan uses: a hidden copy of that
checks in with macOS as `com.google.Chrome`, so a click on Chrome in the Dock can reach the test copy
instead of his own (claude-config#2191), and `headless-dom.sh` refuses it outright. The file says it is the terminal and its
`design-frames` block carries `"kind": "terminal"`. The score scores its decisions like any others,
and measures its pictures only from the terminal adapter's capture (below, claude-config#1414); from
any other capture it says the picture half is unmeasured, so it is no score. It refuses, writing nothing, a chrome
that was not captured, a kind that is not in `NO_PAGE_KINDS` or the terminal, or one named beside a chrome, a Slack design whose sender cannot be read, or with a frame whose message fails the `slack-alerts` checker, does not say its kind or cannot be judged, a frame with no width or variant, a terminal design with no Chrome to measure it in or whose measurement fails, a terminal frame whose window draws at another width, that draws no `Terminal.screen` window, or whose builder or its `screenShown` throws, a checked decision with no check sentence or no frame, a
decision on a frame the design does not hold, a decision with no owner, an intro that is not text, a
requirements list that is empty or out of shape, a decision naming a requirement the list does not
hold, an exception without Dan's words, a date and where he said them, and, for a design frozen from a
settled one, every refusal the paragraph on frozen designs below lists.

**A design whose frames were captured from different pages is still one file** (claude-config#1474).
Bidspoke's lead validation design had its panel captured in edit mode and its card in view mode, and
was split into two settled files, so its milestone compared two decision maps. Instead, list every
captured page in `"chromes"`, in place of `"chrome"`, each with a `"name"`, and have each frame name
the one it is drawn in:

```json
"chromes": [{"name": "edit", "captured": "edit.html", "from": "<URL, edit mode, panel open, date>", "slot": "#panel", "width": 1280},
            {"name": "view", "captured": "view.html", "from": "<URL, view mode, zoomed on a card, date>", "slot": "#card", "width": 1280}],
"frames": [{"id": "f1", "chrome": "edit", ...}, {"id": "f2", "chrome": "view", ...}]
```

Each page is carried once however many frames share it, `designFrameDocument(<id>)` gives each frame
in its own page, the file lists each page once with where it was captured, each frame's heading names
its page, and its `design-frames` block names it on each frame, which the score keeps on the frame's
row and says beside it ("f2 1280 wide in view"). The built page's fixture route draws each frame in
the matching mode. A spec with one `"chrome"` writes exactly the file it always did. Refused, writing
nothing: `"chromes"` beside `"chrome"` or a `"screen"`, an empty list, a page with no name, two pages
sharing a name, a page no frame is drawn in, a frame naming a page the list does not hold, a frame
naming none in a design of several, and a frame naming one in a design of one.

The checks themselves go beside the file as `<name>.checks.js`, one per checked decision, written
from those sentences (the score's adapters section below says what a check reads).

**Exceptions live in the file, in Dan's words.** When a difference between the build and the design
is one Dan means to keep, ask him with a picker whether to settle it with a new round or as an
exception. Only on his choice of an exception, add it to `settled.json`'s `exceptions`: the decision,
the frame or the region of a frame it covers, his words quoted exactly, the date, and where he said
them (the issue comment, or this session's link), then write the file again. The score skips it and
lists it every time; nothing else excuses a difference.

**A design frozen from a settled one names it, and answers its exceptions before sealing**
(claude-config#2942). When a new design's page is taken from an earlier settled design (its chrome,
header included), the differences Dan excepted there come with it. In a work repository on 2026-11-13
a design frozen that way was sealed with none, its frames scored 99.9% with every differing pixel in
the header region Dan had excepted on the source, and he was asked the same question again after the
build was scored. So name the source in `settled.json` as `"frozenFrom": "<path to its settled
file>"`. `make-settled.py` then refuses, writing nothing, until each of the source's exceptions that
still covers what the new frames show is answered, and its refusal lists each one in Dan's words with
its date, the new frames it fits (a region means the same place only in a frame of the same width, and
a decision exception fits only the same decision saying the same thing), and the entries that carry
it. Ask Dan once, one picker per exception, whether it carries across. On his yes, add the entries as
given (`{"id", "frame", "region", "carriedFrom": "<source id>"}`): the words, date and where he said
them are filled in from the source, never retyped, and the page says each was carried and from where.
On his no, list its id in `"notCarried"`; carried onto some frames only, list it there too. The same
answer recorded on several source frames is one question; another answer over the same region is
asked on its own. Exceptions covering nothing the new design shows are left behind, and it says which.
It also refuses a `"frozenFrom"` that is not text, not there or not a settled design, a carried
exception whose words, date, source or region are not the source's, that names a frame for a decision
exception or a decision for a frame one, or that goes onto a frame of another width or a decision of
that id saying something else, a `"notCarried"` that is not a list of ids, a `"carriedFrom"` or
`"notCarried"` naming an exception the source does not hold, or given with no `"frozenFrom"`, and an
exception giving `"carriedFromDesign"` itself, which only `make-settled.py` writes.

1. Its decision record lives inside it, each decision with its reason.
2. **Strip the switcher out of it.** The committed file is the design, not the chooser it
   came from. The options file the tool writes beside the page goes with the chooser:
   it is a working file for choosing with, never kept alongside the settled design. Ovation's was committed with all six candidates still in it and a README
   calling it "the agreed design", which was false: anyone opening it got a picker.
3. Name the parts that are idioms of the rendering medium rather than design decisions,
   so they get translated instead of copied. Ovation's README names the three web idioms
   in an HTML file standing in for a SwiftUI window.
4. Every decision with code consequences goes back into the PRD as numbered requirements,
   so the PRD stays the single alignment document.
5. **It carries a decision map, and the map is checked, not trusted** (claude-config#1290). On
   2026-10-17 a redesign settled 65 decisions and its PRD got 16 requirements; every
   requirement shipped and closed, and about 35 decisions nobody owned (the layout, most
   controls, whole sections of three tabs, four page states) shipped as the old screen while
   the milestone read as nearly done. So the settled file holds one block listing every
   decision in its record, each with the PRD requirement that owns it, or `noCode` and the
   reason it needs no code:

   ```html
   <script type="application/json" id="decision-map">
   {"decisions": [
     {"id": "D1", "decision": "The invoice list is one column", "requirement": "6.4"},
     {"id": "D2", "decision": "The heading reads Invoices", "noCode": "Copy only, already in the PRD"}
   ]}
   </script>
   ```

   Run `python3 ~/.claude/skills/design-rounds/check-decision-map.py <the settled file>`
   before calling the deliverable done. It refuses (exit 1) a decision with neither, or both,
   by name, and a decision naming a requirement the map's own `"requirements"` list does not
   hold, when the map carries one; a map it cannot read is exit 2, never a pass. Who reads the map next: the
   planner. `/plan-council`, `/plan-lite` and `/milestone` put the settled file's path in
   their plan as `"design"`, and `create-milestone.sh` runs the same check with the plan,
   filing nothing while a decision has no requirement or a requirement has no issue naming it
   as `Requirement <number>`. It then adds the milestone's last issue, "Match the settled
   design", which closes only when the build scores 100% on both halves (below), which finds
   drift on the decisions that did have owners.
