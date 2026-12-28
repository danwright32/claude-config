---
name: regal-journey-edits
description: Write the page Dan or a teammate follows to hand edit Regal journeys (Pennie's Regal account), in the format Dan chose. Use whenever a change elsewhere (Slate, trypennie, Pipedream, Salesforce) needs nodes added, rewired or edited in live Regal journeys and a person, not Claude, will make the edits. Reads the journeys live and read only, then builds one page with one ticked row per node change. Also use when Dan has Claude make the edits in the Regal editor itself: a snapshot, a page script and jdiff.py check every line before Save as Live and every setting after.
---

# Regal journey edits

Dan makes Regal journey edits himself, from a page Claude writes. On 2026-10-27 he named the
format: the Slate Journey Edits page of 2026-09-23 ("this is the format I like for regal journey
edits"), and asked for every value to be copyable ("I should know exactly what to do and where to
put it with node IDs and copy/pasting"). This skill is that page, built by `build_page.py` from a
JSON spec, so the format is not rewritten, and drifted, for each change.

## The rules

1. **Read every journey live, read only, and record the version.** Use the Regal MCP's
   `fetch-journey` (large journeys come back as a saved file; read it with python, never paste it).
   Never call `update-journey`, `propose-journey-changes` or anything else that writes: Dan makes
   the edits, and a write from Claude is an edit nobody reviewed. Put the version read on each
   journey (`version`, `read`), so a card is never followed against a journey someone has changed
   since.
2. **Name every existing node by its number and its exact live name, everywhere.** In text, write
   `<<8>>` and let the builder render `node 8 "Agent Assigned?"` from the journey's `nodes` map,
   which holds each node's `type` and `label` exactly as Regal stores them (`""` when the node has
   no name, with a `detail` such as `5 seconds`). Never write a node's name by hand, never shorten
   it, and never merge two nodes into one label. Why: on 2026-10-27 a path strip drew a chip
   "3 No / 5", and Dan: "Node numbers can't change. why does the name of the 3 change". The builder
   refuses a reference to a node the map does not hold.
3. **Write wiring as sentences, one line move each.** "On the No exit of <<3>>, remove the line to
   <<8>> and draw it to <<new:Marcia call?>> instead." Name the exit (Yes or No) every time a node
   has two. No path strips, no From and To shorthand.
4. **Every value Dan types or pastes is `[[value]]`**, which draws it with its own Copy button:
   node names, property paths, `{{...}}` templates, emails, campaign numbers, event names. A value
   he only reads is `` `code` ``.
5. **A copied Update Contact node lists every row of its source**, each tagged Keep, Change, Add or
   Remove (`rows`), read from the live journey, never "about 28 rows". Why: a partial list makes him
   guess which rows the copy should keep.
6. **Every node change says what proves it afterwards.** `test` names something that really reaches
   Regal; when nothing can before go live, say it waits for real traffic. In Slate, a booking on an
   `is_test` bucket such as PARTNER never reaches Regal (`SUPPRESSED_RESPONSE` in
   `src/lib/webhooks/emit.ts`), so it is never a Regal test. `after` names the node the next real
   runs should reach once the journey is published, which is how a wrong line is caught.
7. **A journey that needs nothing still gets a card, in a no change group, with the trace that
   proves it.** Why: on 2026-10-27 three journeys a draft would have edited turned out, once traced
   in full, to be handled already by another path, and the edits would have broken them.
8. **Load `artifact-design` and `artifact-capabilities` before publishing.** The page declares
   `capabilities: {db: {}}`, so ticks save for everyone who opens it; it falls back to this
   browser's storage when the store is not served.
9. **In the same turn the page is published, pin a manual steps card** (`mcp__manual-steps__steps`),
   one step per journey: the journey's Regal link as `url`, the page's anchor for it
   (`<page url>#j<journey id>`) as `value`, and the node the runs should reach in its last action.
   Why: claude-config#1811, Dan had to ask for the card ("why did I have to ask you for that?").

## Build it

```bash
python3 ~/.claude/skills/regal-journey-edits/build_page.py spec.json page.html
```

Run it with no arguments for the marks it understands. It refuses, writing nothing and naming every
problem, a node with no number or no name, a reference to a node, copy or new node the spec does not
hold, an unknown tag or group, and any em or en dash. Keep the spec and the page in this session's
scratchpad. `tests/fixture.json` is a small working spec to start from.

### The spec

```json
{
  "title": "...", "subtitle": "one sentence", "storageKey": "unique-per-page",
  "legend": [{"term": "Marcia call?", "text": "..."}],
  "pattern": {"title": "The pattern, once", "steps": ["..."]},
  "notesTop": [{"id": "safe", "title": "Safe to build before go live", "body": ["text", {"list": ["..."]}]}],
  "groups": [{"key": "edit", "title": "Your edits", "tickable": true, "lead": "..."},
             {"key": "nochange", "title": "Traced, no change needed", "tickable": false}],
  "journeys": [{
    "id": 479, "name": "exact live name", "uuid": "...", "version": 25, "read": "27 Oct 2026",
    "trigger": "Slate Booking Created", "group": "edit",
    "nodes": {"8": {"type": "conditional", "label": "Agent Assigned?"},
              "5": {"type": "delay", "label": "", "detail": "5 seconds"}},
    "changes": [{
      "key": "a", "node": 8, "do": "Add before", "current": "the node's settings now",
      "title": "...", "why": "...",
      "new": [{"name": "Marcia call?", "type": "Conditional Match",
               "fields": [{"field": "Property", "value": "[[properties.slateGhostBooking]]"}]},
              {"copyOf": 96, "name": "Set Booking Details (Marcia)", "type": "Update Contact",
               "rows": [{"tag": "Change", "attr": "customProperties.ai_agent_eligible", "was": "FALSE", "value": "TRUE"}]}],
      "steps": ["On the No exit of <<3>>, remove the line to <<8>> and draw it to <<new:Marcia call?>> instead."],
      "skipped": "...", "test": "...", "after": "Each run reaches <<8>>."}]
  }],
  "notesBottom": [{"id": "questions", "title": "Questions still open", "body": [{"ol": ["..."]}]}]
}
```

Marks in any text: `<<8>>` a node of this journey, `<<479:8>>` a node of another journey on the
page, `<<new:Name>>` a node this change adds, `<<copy:97>>` this change's copy of node 97 (a copy
keeps its source's name in Regal, so it is named through its source), `[[value]]` copyable,
`` `text` `` code.

## Check every line landed

Every line a card moves has to be on the canvas, from the exit it names, before Save as Live, and a
crowded canvas makes a missed one easy to save. Why: in Slate's Marcia edits on 2026-10-28 a drag
that missed its handle panned the canvas on journey 481 instead of drawing the line, and only a
check of every line caught it before anything was saved.

**When a person makes the edits, the check is by eye.** Put it in the page's `pattern`, as the step
before Save as Live: check that every line the card names is drawn, from the exit it names. The
card's `after` then catches what the eye missed, once real runs go through.

**When Claude makes the edits in the Regal editor, the script check replaces the by-eye one**
(decided for claude-config#1853 on 2026-10-28): an eye skims a crowded canvas, a script reads every
line. Rule 1 still holds, since the editor is driven like a person and no Regal tool that writes is
called. Keep every file in this session's scratchpad.

1. **Snapshot the version being edited before touching it.** Read it with `fetch-journey` (or
   `fetch-journey-version` when the editor is open on an older version), save the result to a file,
   then:

   ```bash
   python3 ~/.claude/skills/regal-journey-edits/jdiff.py snap journey-481.json snap-481.json
   ```

   It never overwrites a snapshot, because the one taken before the edit is the only record of what
   the journey was.
2. **Prove the page script reads this canvas, before the first edit.** Fit the whole journey on
   screen (the fit view control), so every node is drawn. Run all of `read_lines.js` in the editor
   tab with the browser tools' JavaScript tool, with its last line, `})();`, changed to
   `})({part: 1});`. That is the compact read. Save the text it returns to a file exactly as it came.
   When it says `"parts"` is more than 1, run it again with `{part: 2}` and so on, changing nothing on
   the canvas in between, and give `jdiff.py` every part:

   ```bash
   python3 ~/.claude/skills/regal-journey-edits/jdiff.py diff snap-481.json canvas-481-before-1.json canvas-481-before-2.json
   ```

   It must say No differences. Anything else means the script is not reading this canvas, or the
   canvas has not drawn every node, and a check never seen to pass proves nothing: stop and tell Dan
   rather than edit on it.
3. **Before Save as Live, read the canvas again and diff it against the same snapshot.** The lines
   removed and added must be exactly the card's line moves, each from the exit the card names. A
   line listed as "exit not read from the canvas" leaves a node with more than one exit, and the
   page did not expose which: check that one line's exit on the canvas before saving. "Exits not
   read from the canvas, taken from the snapshot" names lines whose two ends were read and whose exit
   was not: check those exits on the canvas too.
4. **After Save as Live, read back the saved version and diff it** (`fetch-journey` again, saved to a
   new file, then `jdiff.py diff` against the snapshot). It lists every line and every node setting
   that changed; anything the card did not ask for is undone before real runs reach it. Moving a
   node on the canvas and Regal's live counts are not settings, so they are never listed.

### Clicking a node

**Never click the middle of a node without checking the point first.** Every line has a delete button
at its midpoint, and it can sit on top of a node. On 2026-12-17 a click on the middle of a node
deleted an unrelated line from another node's Yes exit, and only the diff before the save caught it.
Right before each click on a node, with the canvas still, run all of `click_point.js` in the editor
tab with its last line, `})();`, changed to `})("<the node's id>");`. It asks
`document.elementFromPoint` what is really under the point and answers one of two ways:

- `x` and `y`, a point where nothing covers the node and no button or connection handle is within 4
  pixels. It is measured in the page's own pixels, in a view `viewportWidth` by `viewportHeight`: when
  the screenshot you click on is another size, scale both numbers first. Click there and nowhere else.
- an `error`, when the node is off the screen or every point tried is covered. Do not click. Zoom in
  or move the canvas, then run it again.

Clicking is still never proof: the canvas read of step 3 is what shows no line was lost.

### The two reads

Both come from `read_lines.js`, which reads only and changes nothing on the page. The canvas is React
Flow: each line's two ends are in its label, and the exit it leaves from is not in the markup, so the
script takes it from React's own data on the element where the page exposes it.

- **Compact** (`{part: 1}`), the one to use. The Claude in Chrome JavaScript tool cuts a string at
  1,000 characters, a list at 100 entries and the whole answer at 51,200 characters, and blanks a
  string that looks like cookie or query text (`=` with `;` or `&`), a token or a key (read in the
  extension's own code, versions 1.0.122 and 1.0.124, on 2026-12-28). The compact read stays inside
  the size limits, and never carries a value past that blanking: a label like that is left out and
  marked so, which `jdiff.py` never counts as a difference, and a node id, line id or exit like that
  makes the read refuse without showing it. It lists each node once, with its whole
  id, and writes each line as the numbers of its two nodes and its exit, so no id is ever shortened.
  A journey of 130 nodes and 200 lines fits in one part. `jdiff.py` refuses it when a part is left
  out, two parts come from different reads, or a row was changed or dropped while saving (a
  slip in a node's label is not noticed, and the label is only used to name a new node).
- **Full** (the file run as it is), for a browser tool with no such limits. It hands back one long
  text, 40 KB and more on a large journey, which the Claude in Chrome tool cuts short.

`jdiff.py` exits 0 for no differences, 1 when it lists some, and 2 when a file could not be read or
is not what it should be (a missing file, a different journey, a line the page script could not
read). A 2 is never a clean result.

## Tests

`bash test-regal-journey-edits.sh` runs `tests/build_tests.py`: the fixture builds, every copyable
value gets a button, a node with no name or an unknown reference is refused, and no dash reaches the
page.

`tests/test_jdiff.py` runs with every skill's Python tests (the piece `hooks/lib/skill-python-tests-pieces.tsv` deals it to). It
checks `jdiff.py` against `tests/journey_v1.json`, shaped on a real fetch-journey result with every
id and name invented, and runs `read_lines.js` under node against `tests/canvas.html`, React Flow's
markup for the same journey: a line removed, a line added, a line moved between exits, a changed
setting, identical inputs exiting 0, and every unreadable input exiting 2. The compact read and
`click_point.js` run there behind a stand in for the browser tool's limits. The largest canvas on
record gave a full read of a little over 40 KB, so made up journeys stand for size: 130 nodes and 200
lines (a full read of 51 KB) in one part, and 400 nodes and 700 lines in three. As of 2026-12-28
neither has been run in the live editor.
